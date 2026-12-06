import AVFoundation
import CoreImage
import SwiftUI

enum CameraFilter: String, CaseIterable, Identifiable {
    case raw, ascii, vhs, pixel, night, duo
    var id: String { rawValue }
    var title: String { rawValue.uppercased() }
}

/// Live camera for the Mirror tab. Frames go through Core Image filters (or get turned into
/// ASCII text) on a background queue and are published as CGImage / String.
final class CameraController: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    @Published var status = AVCaptureDevice.authorizationStatus(for: .video)
    @Published var frame: CGImage?
    @Published var ascii = ""
    @Published var filter: CameraFilter = CameraFilter(rawValue: UserDefaults.standard.string(forKey: "cameraFilter") ?? "") ?? .raw {
        didSet {
            UserDefaults.standard.set(filter.rawValue, forKey: "cameraFilter")
            lock.lock(); activeFilter = filter; lock.unlock()
        }
    }

    static let asciiRamp = Array(" .:-=+*#%@")

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "notch.camera")
    private let ci = CIContext(options: [.cacheIntermediates: false])
    private let lock = NSLock()
    private var activeFilter: CameraFilter = .raw
    private var grid = (cols: 120, rows: 24)
    private var viewAspect: CGFloat = 2.5
    private var viewSize = CGSize(width: 536, height: 212)
    private var lastASCII: CFTimeInterval = 0
    private var configured = false

    // ASCII text style: 6 pt bold mono, 7 pt rows, magenta with a soft glow.
    private static let asciiFontSize: CGFloat = 6
    private static let asciiLine: CGFloat = 7
    private static let asciiFont = CTFontCreateWithName("Menlo-Bold" as CFString, asciiFontSize, nil)
    private static let asciiAdvance: CGFloat = {
        var glyph = CGGlyph(), ch: UniChar = 0x4D   // "M"
        CTFontGetGlyphsForCharacters(asciiFont, &ch, &glyph, 1)
        var adv = CGSize.zero
        CTFontGetAdvancesForGlyphs(asciiFont, .horizontal, &glyph, &adv, 1)
        return max(3, adv.width)
    }()
    private var debugTimer: Timer?
    private var debugImage: CIImage?

    override init() {
        super.init()
        activeFilter = filter
    }

    /// Size of the preview in points; sets the ASCII grid and crop aspect.
    func setViewSize(_ size: CGSize) {
        guard size.width > 20, size.height > 20 else { return }
        lock.lock()
        grid = (cols: max(20, Int((size.width - 12) / Self.asciiAdvance)),
                rows: max(6, Int((size.height - 8) / Self.asciiLine)))
        viewAspect = size.width / size.height
        viewSize = size
        lock.unlock()
    }

    /// Draws the ASCII frame at 2x (Retina) into a CGImage the size of the preview.
    private func renderASCII(_ text: String, size: CGSize) -> CGImage? {
        let scale: CGFloat = 2
        let w = Int(size.width * scale), h = Int(size.height * scale)
        guard w > 0, h > 0,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: scale, y: scale)

        let magenta = CGColor(srgbRed: 1, green: 0.212, blue: 0.788, alpha: 1)
        ctx.setShadow(offset: .zero, blur: 3, color: magenta.copy(alpha: 0.55))
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): Self.asciiFont,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): magenta,
        ]
        // Core Graphics origin is bottom-left, so the first text row goes at the top.
        var y = size.height - 4 - Self.asciiFontSize
        for row in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(row), attributes: attrs))
            ctx.textPosition = CGPoint(x: 6, y: y)
            CTLineDraw(line, ctx)
            y -= Self.asciiLine
        }
        return ctx.makeImage()
    }

    func start() {
        // Debug: run the filter pipeline on a still image instead of the camera.
        if let path = ProcessInfo.processInfo.environment["NOTCH_DEBUG_CAMERA_IMAGE"],
           let img = CIImage(contentsOf: URL(fileURLWithPath: path)) {
            status = .authorized
            debugImage = img
            debugTimer?.invalidate()
            let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in   // same rate as the real camera
                guard let self, let img = self.debugImage else { return }
                self.queue.async { self.process(img) }
            }
            RunLoop.main.add(t, forMode: .common)
            debugTimer = t
            return
        }
        switch status {
        case .authorized: run()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in
                DispatchQueue.main.async {
                    self.status = ok ? .authorized : .denied
                    if ok { self.run() }
                }
            }
        default: break
        }
    }

    func stop() {
        debugTimer?.invalidate()
        debugTimer = nil
        queue.async { if self.session.isRunning { self.session.stopRunning() } }
    }

    private func run() {
        queue.async {
            if !self.configured {
                self.session.beginConfiguration()
                self.session.sessionPreset = .vga640x480
                if let device = AVCaptureDevice.default(for: .video),
                   let input = try? AVCaptureDeviceInput(device: device),
                   self.session.canAddInput(input) {
                    self.session.addInput(input)
                }
                let output = AVCaptureVideoDataOutput()
                output.alwaysDiscardsLateVideoFrames = true
                output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
                output.setSampleBufferDelegate(self, queue: self.queue)
                if self.session.canAddOutput(output) { self.session.addOutput(output) }
                self.session.commitConfiguration()
                self.configured = true
            }
            if !self.session.isRunning { self.session.startRunning() }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        process(CIImage(cvPixelBuffer: pixels))
    }

    // MARK: processing (camera queue)

    private func process(_ input: CIImage) {
        lock.lock()
        let f = activeFilter, g = grid, aspect = viewAspect, size = viewSize
        lock.unlock()

        // Mirror like a selfie cam and move the origin back to zero.
        var img = input.oriented(.upMirrored)
        img = img.transformed(by: CGAffineTransform(translationX: -img.extent.minX, y: -img.extent.minY))

        if f == .ascii {
            // Throttle to ~20 fps; drawing text is heavier than a Core Image pass.
            let now = CACurrentMediaTime()
            guard now - lastASCII >= 0.05 else { return }
            lastASCII = now
            let text = asciiText(img, cols: g.cols, rows: g.rows, aspect: aspect)
            if let out = ProcessInfo.processInfo.environment["NOTCH_DEBUG_ASCII_OUT"] { try? text.write(toFile: out, atomically: true, encoding: .utf8) }
            // Draw the characters into an image here, off the main thread, so the UI never stalls.
            guard let cg = renderASCII(text, size: size) else { return }
            DispatchQueue.main.async { self.frame = cg }
            return
        }
        let out = apply(f, to: img).cropped(to: img.extent)
        guard let cg = ci.createCGImage(out, from: img.extent) else { return }
        DispatchQueue.main.async { self.frame = cg }
    }

    private func apply(_ f: CameraFilter, to img: CIImage) -> CIImage {
        let zero = CIVector(x: 0, y: 0, z: 0, w: 0)
        switch f {
        case .raw, .ascii:
            return img
        case .vhs:
            // Red channel nudged right, cyan (green+blue) nudged left, added back together.
            let shift = max(1, img.extent.width / 320)
            let red = img.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 1, y: 0, z: 0, w: 0), "inputGVector": zero, "inputBVector": zero,
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
                .transformed(by: CGAffineTransform(translationX: shift, y: 0))
            let cyan = img.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": zero, "inputGVector": CIVector(x: 0, y: 1, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 1, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
                .transformed(by: CGAffineTransform(translationX: -shift, y: 0))
            return cyan.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: red])
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.15, kCIInputContrastKey: 1.05])
        case .pixel:
            return img.applyingFilter("CIPixellate", parameters: [
                kCIInputScaleKey: max(6, img.extent.width / 60), kCIInputCenterKey: CIVector(x: 0, y: 0)])
                .applyingFilter("CIColorPosterize", parameters: ["inputLevels": 4])
        case .night:
            return img.applyingFilter("CIColorMonochrome", parameters: [
                kCIInputColorKey: CIColor(red: 0.25, green: 1.0, blue: 0.45), kCIInputIntensityKey: 1.0])
                .applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 0.7])
        case .duo:
            return img.applyingFilter("CIFalseColor", parameters: [
                "inputColor0": CIColor(red: 0.29, green: 0.02, blue: 0.22),
                "inputColor1": CIColor(red: 0.82, green: 1.0, blue: 1.0)])
        }
    }

    /// Crops to the preview's aspect, downsamples to the character grid and maps brightness to characters.
    private func asciiText(_ img: CIImage, cols: Int, rows: Int, aspect: CGFloat) -> String {
        let e = img.extent
        var crop = e
        if e.width / e.height > aspect {
            let w = e.height * aspect
            crop = CGRect(x: e.midX - w / 2, y: e.minY, width: w, height: e.height)
        } else {
            let h = e.width / aspect
            crop = CGRect(x: e.minX, y: e.midY - h / 2, width: e.width, height: h)
        }
        let cropped = img.cropped(to: crop).transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
        let sx = CGFloat(cols) / crop.width, sy = CGFloat(rows) / crop.height
        let small = cropped.applyingFilter("CILanczosScaleTransform", parameters: [
            kCIInputScaleKey: sy, kCIInputAspectRatioKey: sx / sy])
        // No contrast filter here: it pivots on mid-grey and crushed dim webcam frames to pure black.
        // Auto-levels below handles contrast instead.

        var px = [UInt8](repeating: 0, count: cols * rows * 4)
        ci.render(small, toBitmap: &px, rowBytes: cols * 4,
                  bounds: CGRect(x: 0, y: 0, width: cols, height: rows),
                  format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))

        // Brightness per cell.
        var lum = [Double](repeating: 0, count: cols * rows)
        for c in 0..<(cols * rows) {
            let i = c * 4
            lum[c] = (0.299 * Double(px[i]) + 0.587 * Double(px[i + 1]) + 0.114 * Double(px[i + 2])) / 255
        }
        // Auto-levels: stretch the 3rd..97th percentile to the full ramp, so a dim, flat webcam
        // image still uses every character instead of collapsing into spaces and dots.
        let sorted = lum.sorted()
        let lo = sorted[Int(Double(sorted.count - 1) * 0.03)]
        let hi = sorted[Int(Double(sorted.count - 1) * 0.97)]
        let span = max(0.08, hi - lo)

        let ramp = Self.asciiRamp
        var out = ""
        out.reserveCapacity((cols + 1) * rows)
        // render(toBitmap:) writes the top image row first (verified with a test pattern).
        for y in 0..<rows {
            for x in 0..<cols {
                let l = min(1, max(0, (lum[y * cols + x] - lo) / span))
                out.append(ramp[min(ramp.count - 1, Int(l * Double(ramp.count)))])
            }
            if y < rows - 1 { out.append("\n") }
        }
        return out
    }
}

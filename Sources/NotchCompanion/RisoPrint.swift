import AppKit
import CoreImage

/// Re-prints an image like a two-colour risograph: a blue halftone plate for the darks and a
/// fluoro-pink plate for the mid-tones at another screen angle, slightly off-register, on cream paper.
enum RisoPrint {
    private static let context = CIContext(options: [.cacheIntermediates: false])
    private static var cache: [String: NSImage] = [:]
    private static let lock = NSLock()

    private static func ci(_ hex: String) -> CIColor {
        var v: UInt64 = 0
        Scanner(string: String(hex.drop { $0 == "#" })).scanHexInt64(&v)
        return CIColor(red: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255, blue: CGFloat(v & 0xff) / 255)
    }
    private static let white = CIColor(red: 1, green: 1, blue: 1)

    /// `key` lets repeated calls for the same artwork reuse the result.
    static func make(from image: NSImage, key: String? = nil, theme: ThemeColors = ThemeColors.all[0], size: CGFloat = 180) -> NSImage? {
        let key = key.map { theme.id + "|" + $0 }
        if let key, let hit = lock.withLock({ cache[key] }) { return hit }
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }

        if !theme.shades.isEmpty {
            let out = dither(cg, side: Int(theme.dots), shades: theme.shades)
            if let key, let out { lock.withLock { cache[key] = out } }
            return out
        }
        let blueInk = ci(theme.plates[0]), pinkInk = ci(theme.plates[1]), paper = ci(theme.plates[2])

        // Square-crop the centre and scale to the working size.
        var img = CIImage(cgImage: cg)
        let e = img.extent
        let side = min(e.width, e.height)
        img = img.cropped(to: CGRect(x: e.midX - side / 2, y: e.midY - side / 2, width: side, height: side))
            .transformed(by: CGAffineTransform(translationX: -(e.midX - side / 2), y: -(e.midY - side / 2)))
            .transformed(by: CGAffineTransform(scaleX: size / side, y: size / side))
        let rect = CGRect(x: 0, y: 0, width: size, height: size)
        let center = CIVector(x: size / 2, y: size / 2)

        // Each plate is a grey "separation": darker grey = more ink.
        func separation(r: CGFloat, g: CGFloat, b: CGFloat) -> CIImage {
            let v = CIVector(x: r, y: g, z: b, w: 0)
            return img.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": v, "inputGVector": v, "inputBVector": v,
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
                .applyingFilter("CIColorClamp")
        }

        // Blue plate: darks and blues (reds and skin stay mostly blue-free).
        let blueDots = separation(r: 0.75, g: 0.55, b: 0.05)
            .applyingFilter("CIDotScreen", parameters: [
                kCIInputCenterKey: center, kCIInputAngleKey: 0.26, kCIInputWidthKey: 5.0, kCIInputSharpnessKey: 0.8])
            .cropped(to: rect)
        let bluePlate = blueDots.applyingFilter("CIFalseColor", parameters: ["inputColor0": blueInk, "inputColor1": white])

        // Pink plate: darks, reds and warm tones, at another screen angle and slightly off-register.
        let pinkDots = separation(r: 0.1, g: 0.55, b: 0.55)
            .applyingFilter("CIDotScreen", parameters: [
                kCIInputCenterKey: center, kCIInputAngleKey: 1.05, kCIInputWidthKey: 4.2, kCIInputSharpnessKey: 0.75])
            .cropped(to: rect)
        let pinkPlate = pinkDots.applyingFilter("CIFalseColor", parameters: ["inputColor0": pinkInk, "inputColor1": white])
            .transformed(by: CGAffineTransform(translationX: 2, y: -1.5))
            .composited(over: CIImage(color: white).cropped(to: rect))
            .cropped(to: rect)

        // Inks multiply where they overlap (blue over pink = riso purple), then onto paper.
        let paperImage = CIImage(color: paper).cropped(to: rect)
        let inks = bluePlate.applyingFilter("CIMultiplyBlendMode", parameters: [kCIInputBackgroundImageKey: pinkPlate])
        let printed = inks.applyingFilter("CIMultiplyBlendMode", parameters: [kCIInputBackgroundImageKey: paperImage])
            .cropped(to: rect)

        guard let out = context.createCGImage(printed, from: rect,
                                              format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else { return nil }
        let result = NSImage(cgImage: out, size: NSSize(width: size / 2, height: size / 2))
        if let key { lock.withLock { cache[key] = result } }
        return result
    }

    /// Atkinson dithering down to a few flat shades (dark to light): newspaper ink, or a tiny green screen.
    private static func dither(_ cg: CGImage, side n: Int, shades: [String]) -> NSImage? {
        var gray = [UInt8](repeating: 0, count: n * n)
        let drawn: Bool = gray.withUnsafeMutableBytes { buf in
            guard let c = CGContext(data: buf.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            c.interpolationQuality = .high
            let w = CGFloat(cg.width), h = CGFloat(cg.height), k = CGFloat(n) / min(w, h)
            c.draw(cg, in: CGRect(x: (CGFloat(n) - w * k) / 2, y: (CGFloat(n) - h * k) / 2, width: w * k, height: h * k))
            return true
        }
        guard drawn else { return nil }
        // Stretch the tones first, so dark or washed-out covers still read.
        let sorted = gray.sorted()
        let lo = Float(sorted[n * n / 50]), hi = max(lo + 40, Float(sorted[n * n - 1 - n * n / 50]))
        var v = gray.map { min(1, max(0, (Float($0) - lo) / (hi - lo))) }
        let steps = Float(shades.count - 1)
        let rgb = shades.map { ci($0) }
        var px = [UInt8](repeating: 255, count: n * n * 4)
        for y in 0..<n { for x in 0..<n {
            let i = y * n + x
            let level = min(steps, max(0, (v[i] * steps).rounded()))
            let err = (v[i] - level / steps) / 8
            for (dx, dy) in [(1, 0), (2, 0), (-1, 1), (0, 1), (1, 1), (0, 2)] where x + dx >= 0 && x + dx < n && y + dy < n {
                v[(y + dy) * n + x + dx] += err
            }
            let c = rgb[Int(level)]
            px[i * 4] = UInt8(c.red * 255); px[i * 4 + 1] = UInt8(c.green * 255); px[i * 4 + 2] = UInt8(c.blue * 255)
        } }
        // Enlarge by whole pixels so the dots stay crisp.
        let k = max(1, Int((288.0 / Double(n)).rounded())), m = n * k
        var big = [UInt8](repeating: 255, count: m * m * 4)
        for y in 0..<m { for x in 0..<m {
            let a = (y / k * n + x / k) * 4, b = (y * m + x) * 4
            big[b] = px[a]; big[b + 1] = px[a + 1]; big[b + 2] = px[a + 2]
        } }
        guard let provider = CGDataProvider(data: Data(big) as CFData),
              let out = CGImage(width: m, height: m, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: m * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        return NSImage(cgImage: out, size: NSSize(width: 90, height: 90))
    }
}

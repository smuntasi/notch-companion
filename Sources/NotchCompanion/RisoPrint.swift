import AppKit
import CoreImage

/// Re-prints an image like a two-colour risograph: a blue halftone plate for the darks and a
/// fluoro-pink plate for the mid-tones at another screen angle, slightly off-register, on cream paper.
enum RisoPrint {
    private static let context = CIContext(options: [.cacheIntermediates: false])
    private static var cache: [String: NSImage] = [:]
    private static let lock = NSLock()

    // Ink and paper colours (match Theme).
    private static let blueInk = CIColor(red: 0.149, green: 0.231, blue: 0.620)
    private static let pinkInk = CIColor(red: 0.980, green: 0.431, blue: 0.588)
    private static let paper = CIColor(red: 1.0, green: 0.961, blue: 0.875)
    private static let white = CIColor(red: 1, green: 1, blue: 1)

    /// `key` lets repeated calls for the same artwork reuse the result.
    static func make(from image: NSImage, key: String? = nil, size: CGFloat = 180) -> NSImage? {
        if let key, let hit = lock.withLock({ cache[key] }) { return hit }
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }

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
}

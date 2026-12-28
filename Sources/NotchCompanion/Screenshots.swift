import AppKit
import ImageIO
import SwiftUI

enum Screenshots {
    /// Where macOS saves screenshots: the user's custom location, or the Desktop.
    static var folder: URL? {
        if let custom = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"), !custom.isEmpty {
            let path = (custom as NSString).expandingTildeInPath
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
                return URL(fileURLWithPath: path)
            }
        }
        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
    }

    private static let extensions: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff", "mov", "mp4"]
    private static let namePrefixes = ["Screenshot", "Screen Shot", "Screen Recording", "CleanShot"]

    /// True for files macOS marked as screen captures (or named like one).
    static func isScreenshot(_ url: URL) -> Bool {
        guard extensions.contains(url.pathExtension.lowercased()) else { return false }
        let attr = "com.apple.metadata:kMDItemIsScreenCapture"
        if getxattr(url.path, attr, nil, 0, 0, 0) > 0 { return true }
        return namePrefixes.contains { url.lastPathComponent.hasPrefix($0) }
    }

    /// Small thumbnail without decoding the whole (often huge) image.
    static func thumbnail(_ url: URL, maxPixels: Int = 320) -> NSImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return NSWorkspace.shared.icon(forFile: url.path)   // e.g. screen recordings
        }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width / 2, height: cg.height / 2))
    }
}

/// A little paper polaroid of the screenshot.
struct PolaroidView: View {
    let image: NSImage?
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        VStack(spacing: 3) {
            ZStack {
                Color(hex: "#ecbbad")
                if let image { Image(nsImage: image).resizable().scaledToFill() }
            }
            .frame(width: 78, height: 50)
            .clipShape(RoundedRectangle(cornerRadius: 2))
            .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Theme.blue.opacity(0.4), lineWidth: 0.5))
            Text("on your shelf")
                .font(Theme.serif(9, italic: true))
                .foregroundColor(Theme.ink)
        }
        .padding(.top, 5).padding(.horizontal, 5).padding(.bottom, 4)
        .background(shape.fill(Theme.paper))
        .overlay(shape.strokeBorder(Theme.blue, lineWidth: 1))
        .background(shape.fill(Theme.shade).offset(x: Theme.shift, y: Theme.shift))
    }
}

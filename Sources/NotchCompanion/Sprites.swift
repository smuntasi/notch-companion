import AppKit
import SwiftUI

struct SpriteSheet {
    let frames: [CGImage]
    let fps: Double
    let size: Int
    var height: Int = 0
}

/// One of the pixel UI icons from sprites.json (`icons` section). 1 pt per source pixel by default.
struct PixelIcon: View {
    let name: String
    var scale: CGFloat = 1
    var body: some View {
        if let sheet = SpriteLibrary.shared.sheets["icon_" + name], let img = sheet.frames.first {
            Image(decorative: img, scale: 1)
                .resizable()
                .interpolation(.none)
                .frame(width: CGFloat(sheet.size) * scale, height: CGFloat(sheet.height) * scale)
        }
    }
}

/// Loads design/sprites.json (bundled as Contents/Resources/sprites.json) into CGImages.
final class SpriteLibrary {
    static let shared = SpriteLibrary()
    private(set) var sheets: [String: SpriteSheet] = [:]

    private init() {
        let candidates = [
            Bundle.main.url(forResource: "sprites", withExtension: "json"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("design/sprites.json"),
        ].compactMap { $0 }
        guard let url = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }),
              let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let paletteRaw = json["palette"] as? [String: Any],
              let sprites = json["sprites"] as? [String: [String: Any]] else {
            NSLog("NotchCompanion: could not load sprites.json")
            return
        }

        var palette: [Character: (UInt8, UInt8, UInt8)] = [:]
        for (key, value) in paletteRaw {
            guard let ch = key.first, let hex = value as? String else { continue }
            var s = hex; if s.hasPrefix("#") { s.removeFirst() }
            var v: UInt64 = 0
            Scanner(string: s).scanHexInt64(&v)
            palette[ch] = (UInt8((v >> 16) & 0xff), UInt8((v >> 8) & 0xff), UInt8(v & 0xff))
        }

        let icons = json["icons"] as? [String: [String: Any]] ?? [:]
        for (prefix, group) in [("", sprites), ("icon_", icons)] {
            for (name, sprite) in group {
                guard let w = sprite["w"] as? Int, let h = sprite["h"] as? Int,
                      let frames = sprite["frames"] as? [[String]] else { continue }
                let fps = sprite["fps"] as? Double ?? 4
                let images = frames.compactMap { Self.image(rows: $0, w: w, h: h, palette: palette) }
                sheets[prefix + name] = SpriteSheet(frames: images, fps: fps, size: w, height: h)
            }
        }
    }

    private static func image(rows: [String], w: Int, h: Int, palette: [Character: (UInt8, UInt8, UInt8)]) -> CGImage? {
        var px = [UInt8](repeating: 0, count: w * h * 4)
        for (y, row) in rows.prefix(h).enumerated() {
            for (x, ch) in row.prefix(w).enumerated() {
                guard let c = palette[ch] else { continue }
                let i = (y * w + x) * 4
                px[i] = c.0; px[i + 1] = c.1; px[i + 2] = c.2; px[i + 3] = 255
            }
        }
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let provider = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: cs, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    func frame(_ name: String, at date: Date, since start: Date? = nil, once: Bool = false) -> CGImage? {
        guard let sheet = sheets[name], !sheet.frames.isEmpty else { return nil }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return sheet.frames[0] }
        let t = date.timeIntervalSince(start ?? Date(timeIntervalSinceReferenceDate: 0))
        var i = Int(max(0, t) * sheet.fps)
        i = once ? min(i, sheet.frames.count - 1) : i % sheet.frames.count
        return sheet.frames[i]
    }
}

/// A crisp (nearest-neighbor) sprite image for one moment in time.
struct SpriteImage: View {
    let name: String
    let date: Date
    var start: Date? = nil
    var once = false
    let size: CGFloat

    var body: some View {
        if let img = SpriteLibrary.shared.frame(name, at: date, since: start, once: once) {
            Image(decorative: img, scale: 1)
                .resizable()
                .interpolation(.none)
                .frame(width: size, height: size)
        } else {
            Color.clear.frame(width: size, height: size)
        }
    }
}

/// Self-animating sprite.
struct SpriteView: View {
    let name: String
    let size: CGFloat
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { ctx in
            SpriteImage(name: name, date: ctx.date, size: size)
        }
    }
}

extension Mood {
    var miniSprite: String {
        switch self {
        case .idle: return "mini_idle"
        case .happy: return "mini_happy"
        case .sleepy: return "mini_sleepy"
        case .alarmed: return "mini_alarmed"
        }
    }
}

/// A sprite that hops, squashes and leans side to side on each beat while music plays.
struct DancingSprite: View {
    @EnvironmentObject var audio: AudioLevels
    let name: String
    let size: CGFloat
    var strength: CGFloat = 1

    var body: some View {
        // Full frame rate only while music plays; otherwise just enough for the sprite's own frames.
        TimelineView(.animation(minimumInterval: audio.isActive ? nil : 1.0 / 30.0)) { ctx in
            let p = audio.pulse(at: ctx.date) * strength
            SpriteImage(name: name, date: ctx.date, size: size)
                .dressed(name, size: size)
                .scaleEffect(x: 1 + 0.08 * p, y: 1 - 0.07 * p, anchor: .bottom)   // squash on the hit
                .rotationEffect(.degrees(Double(audio.lean * 9 * p)))
                .offset(y: -3 * p * (size / 18))                                   // little hop
        }
    }
}

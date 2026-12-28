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

/// A coat color for the avatar: light, main, dark and darkest body colors.
struct Coat: Identifiable {
    let id: String, name: String
    let ramp: [Character: String]?      // nil keeps the avatar's own colors

    init(_ id: String, _ name: String, _ l: String, _ r: String, _ d: String, _ v: String, extra: [Character: String] = [:]) {
        self.id = id; self.name = name; ramp = extra.merging(["L": l, "R": r, "D": d, "V": v]) { $1 }
    }
    private init() { id = "own"; name = "Original"; ramp = nil }

    static let all = [
        Coat(),
        Coat("red", "Red", "#ff4653", "#e0262f", "#a71939", "#651635"),
        Coat("gold", "Gold", "#ffe07a", "#f2b632", "#b97a1c", "#6d4214"),
        Coat("green", "Green", "#8fe388", "#3fb562", "#257a4b", "#154a36"),
        Coat("blue", "Blue", "#7cc4ff", "#3a86e8", "#2657a8", "#1a326b"),
        Coat("violet", "Violet", "#c29bff", "#8a55e0", "#5c35a3", "#371f69"),
        Coat("pink", "Pink", "#ffb3d2", "#f573a8", "#bf4480", "#73254f"),
        Coat("ink", "Ink", "#6c6f86", "#41435a", "#2a2b3e", "#181824"),
        // All black and white, cheeks and edge light included, to go with the Ticket theme.
        Coat("paper", "Black and white", "#ffffff", "#f2f0ea", "#cfccc4", "#141315",
             extra: ["B": "#141315", "P": "#cfccc4", "Y": "#ffffff", "C": "#dddad2", "W": "#ffffff", "N": "#141315", "T": "#8b8880"]),
    ]
}

/// The little one on the island. The spider lives in sprites.json, the others in avatars.json.
struct Avatar: Identifiable {
    let id: String, name: String
    fileprivate let palette: [Character: String]
    fileprivate let sprites: [String: [String: Any]]
}

/// Loads design/sprites.json and design/avatars.json (bundled in Contents/Resources) into CGImages.
final class SpriteLibrary {
    static let shared = SpriteLibrary()
    private(set) var avatars: [Avatar] = []
    /// What every sprite on screen is drawn with, unless a view asks for another one.
    var avatar = "spider", coat = "own"
    private(set) var sheets: [String: SpriteSheet] = [:]      // the pixel icons
    private var cache: [String: SpriteSheet] = [:]

    private init() {
        guard let json = Self.load("sprites"), let palette = json["palette"] as? [String: Any],
              let sprites = json["sprites"] as? [String: [String: Any]] else {
            NSLog("NotchCompanion: could not load sprites.json")
            return
        }
        let base = Self.colors(palette)
        avatars = [Avatar(id: "spider", name: "Spider", palette: base, sprites: sprites)]
        for (name, icon) in json["icons"] as? [String: [String: Any]] ?? [:] {
            sheets["icon_" + name] = Self.sheet(icon, palette: base)
        }
        guard let more = Self.load("avatars"), let shared = more["palette"] as? [String: Any] else { return }
        for a in more["avatars"] as? [[String: Any]] ?? [] {
            guard let id = a["id"] as? String, let name = a["name"] as? String, let ramp = a["ramp"] as? [String: Any],
                  let sprites = a["sprites"] as? [String: [String: Any]] else { continue }
            avatars.append(Avatar(id: id, name: name, palette: Self.colors(shared).merging(Self.colors(ramp)) { $1 }, sprites: sprites))
        }
    }

    private static func load(_ name: String) -> [String: Any]? {
        let url = Bundle.main.url(forResource: name, withExtension: "json")
            ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("design/\(name).json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private static func colors(_ raw: [String: Any]) -> [Character: String] {
        var out: [Character: String] = [:]
        for (key, value) in raw { if let ch = key.first, let hex = value as? String { out[ch] = hex } }
        return out
    }

    private static func sheet(_ sprite: [String: Any], palette: [Character: String]) -> SpriteSheet? {
        guard let w = sprite["w"] as? Int, let h = sprite["h"] as? Int,
              let frames = sprite["frames"] as? [[String]] else { return nil }
        let rgb = palette.mapValues { hex -> (UInt8, UInt8, UInt8) in
            var v: UInt64 = 0
            Scanner(string: String(hex.drop { $0 == "#" })).scanHexInt64(&v)
            return (UInt8((v >> 16) & 0xff), UInt8((v >> 8) & 0xff), UInt8(v & 0xff))
        }
        return SpriteSheet(frames: frames.compactMap { image(rows: $0, w: w, h: h, palette: rgb) },
                           fps: sprite["fps"] as? Double ?? 4, size: w, height: h)
    }

    /// Drawn the first time it is needed, then kept.
    private func sheet(_ name: String, avatar id: String, coat coatID: String) -> SpriteSheet? {
        let key = "\(id)|\(coatID)|\(name)"
        if let done = cache[key] { return done }
        guard let who = avatars.first(where: { $0.id == id }) ?? avatars.first, let raw = who.sprites[name] else { return nil }
        let ramp = Coat.all.first { $0.id == coatID }?.ramp ?? [:]
        let made = Self.sheet(raw, palette: who.palette.merging(ramp) { $1 })
        cache[key] = made
        return made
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

    func frame(_ name: String, at date: Date, since start: Date? = nil, once: Bool = false, avatar id: String? = nil, coat paint: String? = nil) -> CGImage? {
        guard let sheet = sheet(name, avatar: id ?? avatar, coat: paint ?? coat), !sheet.frames.isEmpty else { return nil }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return sheet.frames[0] }
        let t = date.timeIntervalSince(start ?? Date(timeIntervalSinceReferenceDate: 0))
        var i = Int(max(0, t) * sheet.fps)
        i = once ? min(i, sheet.frames.count - 1) : i % sheet.frames.count
        return sheet.frames[i]
    }
}

extension SpriteLibrary {
    /// How long each picture of a sprite stays up.
    func frameTime(_ name: String) -> TimeInterval { 1 / max(1, sheet(name, avatar: avatar, coat: coat)?.fps ?? 4) }
}

/// A crisp (nearest-neighbor) sprite image for one moment in time.
struct SpriteImage: View {
    let name: String
    let date: Date
    var start: Date? = nil
    var once = false
    var avatar: String? = nil
    var coat: String? = nil
    let size: CGFloat

    var body: some View {
        if let img = SpriteLibrary.shared.frame(name, at: date, since: start, once: once, avatar: avatar, coat: coat) {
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
        // Full frame rate only while music plays. Otherwise a plain layer swaps the pictures, because
        // every SwiftUI redraw lays out the whole window again.
        if audio.isActive {
            TimelineView(.animation) { ctx in pose(ctx.date) }
        } else {
            IdleSprite(name: name).frame(width: size, height: size).dressed(name, size: size)
        }
    }

    private func pose(_ date: Date) -> some View {
        let p = audio.pulse(at: date) * strength
        return SpriteImage(name: name, date: date, size: size)
            .dressed(name, size: size)
            .scaleEffect(x: 1 + 0.08 * p, y: 1 - 0.07 * p, anchor: .bottom)   // squash on the hit
            .rotationEffect(.degrees(Double(audio.lean * 9 * p)))
            .offset(y: -3 * p * (size / 18))                                   // little hop
    }
}

/// A looping sprite drawn by a bare layer instead of SwiftUI, cheap enough to run all day.
struct IdleSprite: NSViewRepresentable {
    let name: String

    func makeNSView(context: Context) -> LayerView { LayerView() }
    func updateNSView(_ view: LayerView, context: Context) { view.name = name; view.draw() }

    final class LayerView: NSView {
        var name = ""
        private var timer: Timer?

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layerContentsRedrawPolicy = .never
            layer?.magnificationFilter = .nearest
            layer?.contentsGravity = .resize
        }
        required init?(coder: NSCoder) { fatalError() }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            timer?.invalidate()
            timer = nil
            if window != nil { draw() }
        }

        /// Shows the picture for this moment, then waits for the next one.
        func draw() {
            timer?.invalidate()
            guard window != nil else { return }
            let step = SpriteLibrary.shared.frameTime(name)
            // Nothing to see while the notch is hidden for a video.
            if window?.isVisible == true, let img = SpriteLibrary.shared.frame(name, at: Date()) {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer?.contents = img
                CATransaction.commit()
            }
            let rest = step - Date().timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: step)
            let t = Timer(timeInterval: rest + 0.005, repeats: false) { [weak self] _ in self?.draw() }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }
}

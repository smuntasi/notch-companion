import AppKit
import AVFoundation
import SwiftUI

/// Everything about the charging light that can be picked in the settings.
struct ChargeLook: Equatable {
    enum Style: String, CaseIterable {
        case dot = "Dot", comet = "Comet", trail = "Trail", train = "Trio", twin = "Twin", dashes = "Dashes"
        case stardust = "Stardust", twist = "Twist", ripple = "Ripple", orbit = "Orbit", pixels = "Pixels", breathe = "Breathe"
        case pow = "Pow", krackle = "Krackle", focus = "Speed lines", halftone = "Halftone", brush = "Brush ink"
        case flame = "Flame", splash = "Splash", slash = "Slash", aura = "Power up", petals = "Petals", magical = "Magical"

        /// Groups in the settings menu.
        static let groups: [(name: String, styles: [Style])] = [
            ("Comic", [.pow, .krackle, .focus, .halftone, .brush]),
            ("Anime", [.flame, .splash, .slash, .aura, .petals, .magical]),
            ("Light", [.dot, .comet, .trail, .train, .twin, .dashes, .stardust, .twist, .ripple, .orbit, .pixels, .breathe]),
        ]
        /// Drawn like animation frames (ChargeArt.swift) instead of pure light.
        var isDrawn: Bool { Self.groups[0].styles.contains(self) || Self.groups[1].styles.contains(self) }

        var about: String {
            switch self {
            case .dot: return "a dot with a thin tail"
            case .comet: return "a big dot with a long tail"
            case .trail: return "the edge stays lit behind the dot"
            case .train: return "three dots in a row"
            case .twin: return "one up each side, meeting at the notch"
            case .dashes: return "a row of short dashes"
            case .stardust: return "leaves twinkling dust behind"
            case .twist: return "two strands wind around each other"
            case .ripple: return "rings spread out from the notch"
            case .orbit: return "the dot circles the notch"
            case .pixels: return "square pixels climb step by step"
            case .breathe: return "no dot, just a soft glow"
            case .pow: return "lands with a big comic ZAP!"
            case .krackle: return "crackling dots of cosmic energy"
            case .focus: return "manga lines rush at the notch"
            case .halftone: return "a wave of printed dots"
            case .brush: return "an ink stroke that ends in a splatter"
            case .flame: return "hand-drawn fire races up the edge"
            case .splash: return "a stream of water bursts at the notch"
            case .slash: return "three sword cuts under the notch"
            case .aura: return "the notch charges up like a hero"
            case .petals: return "petals blow in, then drift down"
            case .magical: return "ribbon, stars and sparkles"
            }
        }
    }
    enum Speed: String, CaseIterable {
        case slow = "Slow", normal = "Normal", quick = "Quick"
        /// Seconds from the port to the notch.
        var hit: Double { switch self { case .slow: return 1.7; case .normal: return 0.95; case .quick: return 0.6 } }
    }
    enum Paint: Equatable {
        case hue(Double), white, rainbow
    }

    var paint: Paint = .hue(ChargeLook.violet)
    var style: Style = .dot
    var speed: Speed = .normal
    /// File name in the sounds folder; empty means the `charge` file, if there is one.
    var sound = ""
    var volume = 0.55

    var hit: Double { speed.hit }
    var duration: Double { hit + 2.25 }

    static let violet = 0.7283
    static let swatches: [(name: String, paint: Paint)] = [
        ("Violet", .hue(violet)), ("Pink", .hue(0.92)), ("Red", .hue(0.99)), ("Orange", .hue(0.06)), ("Gold", .hue(0.125)),
        ("Lime", .hue(0.27)), ("Mint", .hue(0.43)), ("Cyan", .hue(0.52)), ("Blue", .hue(0.61)), ("White", .white), ("Rainbow", .rainbow),
    ]

    /// Outer glow, inner glow and the bright middle of the light.
    struct Ink { let glow, hot, core: Color }

    func ink(at t: Double) -> Ink {
        switch paint {
        case .white: return Ink(glow: Color(hex: "#a9b8e8"), hot: Color(hex: "#dfe6ff"), core: .white)
        case .hue(let h): return Self.ink(hue: h)
        case .rainbow: return Self.ink(hue: (Self.violet + t * 0.55).truncatingRemainder(dividingBy: 1))
        }
    }
    private static func ink(hue: Double) -> Ink {
        Ink(glow: Color(hue: hue, saturation: 0.83, brightness: 1), hot: Color(hue: hue, saturation: 0.52, brightness: 1),
            core: Color(hue: hue, saturation: 0.05, brightness: 1))
    }

    // MARK: saving

    private static let store = UserDefaults.standard

    static func load() -> ChargeLook {
        var look = ChargeLook()
        switch store.string(forKey: "chargePaint") {
        case "white": look.paint = .white
        case "rainbow": look.paint = .rainbow
        case let s?: if let h = Double(s), (0...1).contains(h) { look.paint = .hue(h) }
        case nil: break
        }
        look.style = store.string(forKey: "chargeStyle").flatMap(Style.init) ?? .dot
        look.speed = store.string(forKey: "chargeSpeed").flatMap(Speed.init) ?? .normal
        look.sound = store.string(forKey: "chargeSoundFile") ?? ""
        if store.object(forKey: "chargeVolume") != nil { look.volume = min(1, max(0, store.double(forKey: "chargeVolume"))) }
        return look
    }

    func save() {
        let s = Self.store
        switch paint {
        case .white: s.set("white", forKey: "chargePaint")
        case .rainbow: s.set("rainbow", forKey: "chargePaint")
        case .hue(let h): s.set(String(h), forKey: "chargePaint")
        }
        s.set(style.rawValue, forKey: "chargeStyle")
        s.set(speed.rawValue, forKey: "chargeSpeed")
        s.set(sound, forKey: "chargeSoundFile")
        s.set(volume, forKey: "chargeVolume")
    }
}

/// Your own charging sounds. Nothing ships with the app: drop m4a, mp3, wav or aiff files into
/// ~/Library/Application Support/NotchCompanion/sounds, or a single one named `charge` next to it.
enum ChargeSounds {
    private static let types = ["m4a", "mp3", "wav", "aiff"]
    private static var home: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("NotchCompanion")
    }
    static var folder: URL { home.appendingPathComponent("sounds") }

    private static func files(in dir: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { types.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
    private static var single: URL? {
        files(in: home).first { $0.deletingPathExtension().lastPathComponent == "charge" }
    }

    /// Names to choose from; "" is the single `charge` file.
    static func names() -> [String] {
        (single == nil ? [] : [""]) + files(in: folder).map(\.lastPathComponent)
    }
    static func title(_ name: String) -> String { name.isEmpty ? "My sound" : (name as NSString).deletingPathExtension }

    static func player(_ look: ChargeLook) -> AVAudioPlayer? {
        // Only ever a file listed in the folder, whatever the saved name says.
        let picked = look.sound.isEmpty ? nil : files(in: folder).first { $0.lastPathComponent == look.sound }
        guard let url = picked ?? single, let player = try? AVAudioPlayer(contentsOf: url) else { return nil }
        player.volume = Float(look.volume)
        player.prepareToPlay()
        return player
    }

    static func openFolder() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }
}

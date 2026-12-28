import SwiftUI

/// How a theme is made, beyond its colors: shapes, lettering, background and how covers are printed.
enum Skin { case riso, ticket, comic, handheld, blueprint, seventies, notebook }

struct ThemeColors: Identifiable {
    let id: String, name: String
    var skin = Skin.riso
    // Cards: paper, ink, the main print color (outlines, filled buttons) and an accent.
    var paper, tile, tileHover, ink, main, accent: Color
    var onMain = Color(hex: "#fff5df")
    // The sheet the cards lie on, and the selected tab there.
    var sheet, onSheet, tab, onTab: Color
    // On the black of the notch: small lit things, and the sticker behind the avatar.
    var spark, badge: Color
    /// The second print pass behind cards and buttons, and how far it slips.
    var shade: Color
    var shift: CGFloat = 2
    /// Outline of cards and of everything hanging under the notch.
    var edge: Color
    var line: CGFloat = 1
    /// Cover printing: two inks on paper, or dithered to these shades (dark to light).
    var plates: [String]
    var shades: [String] = []
    var dots: CGFloat = 72

    init(_ id: String, _ name: String, paper: String, tile: String, hover: String, ink: String, main: String, accent: String,
         _ more: (inout ThemeColors) -> Void = { _ in }) {
        self.id = id; self.name = name
        self.paper = Color(hex: paper); self.tile = Color(hex: tile); tileHover = Color(hex: hover)
        self.ink = Color(hex: ink); self.main = Color(hex: main); self.accent = Color(hex: accent)
        sheet = self.paper; onSheet = self.ink; tab = self.main; onTab = onMain
        spark = self.accent; badge = self.main; shade = self.accent; edge = self.main
        plates = [main, accent, paper]
        more(&self)
    }

    /// Whole looks, then color versions of the original.
    static let looks = [
        ThemeColors("riso", "Riso", paper: "#fff5df", tile: "#f7e9c8", hover: "#f2dfb6", ink: "#20265d", main: "#263b9e", accent: "#fa6e96"),
        ThemeColors("ticket", "Ticket", paper: "#f2f0ea", tile: "#f2f0ea", hover: "#e2dfd6", ink: "#141315", main: "#141315", accent: "#6f6c68") {
            $0.skin = .ticket
            $0.onMain = $0.paper
            $0.sheet = Color(hex: "#141315"); $0.onSheet = $0.paper; $0.tab = $0.paper; $0.onTab = $0.ink
            $0.spark = $0.paper; $0.badge = $0.paper; $0.edge = .clear; $0.shift = 0
            $0.shades = ["#141315", "#f2f0ea"]
        },
        ThemeColors("noir", "Ticket Noir", paper: "#141315", tile: "#141315", hover: "#2c2a2e", ink: "#f2f0ea", main: "#f2f0ea", accent: "#a8a49b") {
            $0.skin = .ticket
            $0.onMain = $0.paper
            $0.sheet = Color(hex: "#e9e6dd"); $0.onSheet = $0.paper; $0.tab = $0.paper; $0.onTab = $0.ink
            $0.spark = $0.ink; $0.badge = $0.ink; $0.edge = .clear; $0.shift = 0
            $0.shades = ["#141315", "#f2f0ea"]
        },
        ThemeColors("comic", "Comic", paper: "#ffffff", tile: "#ffffff", hover: "#fff3b8", ink: "#15131a", main: "#2458e6", accent: "#ea2f36") {
            $0.skin = .comic
            $0.onMain = .white; $0.onTab = .white
            $0.sheet = Color(hex: "#ffd53d"); $0.spark = $0.sheet; $0.badge = $0.sheet
            $0.edge = $0.ink; $0.line = 2; $0.shade = $0.ink; $0.shift = 3
        },
        ThemeColors("handheld", "Handheld", paper: "#c9d6a0", tile: "#c9d6a0", hover: "#b7c68c", ink: "#1d2b18", main: "#2f4a2a", accent: "#5f7f3c") {
            $0.skin = .handheld
            $0.onMain = $0.paper; $0.onTab = $0.paper
            $0.sheet = Color(hex: "#9db068"); $0.spark = Color(hex: "#b9d46a"); $0.badge = $0.sheet
            $0.shade = $0.main; $0.line = 2
            $0.shades = ["#1d2b18", "#3f5f33", "#7f9a52", "#c9d6a0"]; $0.dots = 48
        },
        ThemeColors("blueprint", "Blueprint", paper: "#1c4a94", tile: "#1c4a94", hover: "#2a5cae", ink: "#eef5ff", main: "#eef5ff", accent: "#ffd166") {
            $0.skin = .blueprint
            $0.onMain = $0.paper; $0.onTab = $0.paper
            $0.sheet = Color(hex: "#163e80"); $0.badge = $0.paper; $0.shift = 0
            $0.shades = ["#163e80", "#4f7fc6", "#eef5ff"]; $0.dots = 96
        },
        ThemeColors("seventies", "Seventies", paper: "#fbeed3", tile: "#fbeed3", hover: "#f3dfb6", ink: "#4a2413", main: "#b8461f", accent: "#e59a23") {
            $0.skin = .seventies
            $0.sheet = Color(hex: "#f3d9a4"); $0.plates = ["#7a2e14", "#e59a23", "#fbeed3"]
        },
        ThemeColors("notebook", "Notebook", paper: "#fffdf6", tile: "#fffdf6", hover: "#eef2fa", ink: "#1f3f94", main: "#2b55bd", accent: "#e0525e") {
            $0.skin = .notebook
            $0.onMain = $0.paper; $0.onTab = $0.paper; $0.badge = $0.paper
            $0.shade = Color(hex: "#1f3f94").opacity(0.14)
            $0.shades = ["#2b55bd", "#fffdf6"]; $0.dots = 96
        },
    ]
    static let colors = [
        ThemeColors("matcha", "Matcha", paper: "#f6f7e2", tile: "#e6ecc6", hover: "#dae3b2", ink: "#1f3b2a", main: "#2f6b45", accent: "#ff8f5e"),
        ThemeColors("grape", "Grape", paper: "#f8f1fb", tile: "#ebdff3", hover: "#e0d0ec", ink: "#351f55", main: "#5b35a0", accent: "#f0a830"),
        ThemeColors("ember", "Ember", paper: "#fff1e3", tile: "#fae0c6", hover: "#f4d2b0", ink: "#4a1f1a", main: "#a8372a", accent: "#f2a33a"),
        ThemeColors("tide", "Tide", paper: "#eef7f4", tile: "#d6ebe6", hover: "#c6e1db", ink: "#123c49", main: "#12677a", accent: "#ff7f6b"),
        ThemeColors("press", "Press", paper: "#f7f4ee", tile: "#e9e4d9", hover: "#ddd7c9", ink: "#1f1f22", main: "#2c2c31", accent: "#b9b1a0"),
        ThemeColors("night", "Night", paper: "#1b1d33", tile: "#262945", hover: "#313557", ink: "#f3ead6", main: "#5a64d8", accent: "#fa6e96") {
            $0.plates = ["#263b9e", "#fa6e96", "#fff5df"]     // inks need light paper
        },
    ]
    static let all = looks + colors
}

/// "Paper / Riso" by default; everything comes from the theme picked in the settings.
enum Theme {
    private(set) static var current = ThemeColors.all[0]
    static func use(_ id: String) { current = ThemeColors.all.first { $0.id == id } ?? ThemeColors.all[0] }

    static var skin: Skin { current.skin }
    static var paper: Color { current.paper }
    static var tile: Color { current.tile }
    static var tileHover: Color { current.tileHover }
    static var ink: Color { current.ink }
    static var inkSoft: Color { current.ink.opacity(0.62) }
    static var blue: Color { current.main }
    static var pink: Color { current.accent }
    static var onMain: Color { current.onMain }
    static var spark: Color { current.spark }
    static var shade: Color { current.shift == 0 ? .clear : current.shade }
    static var shift: CGFloat { current.shift }
    static var edge: Color { current.edge }
    static let red = Color(hex: "#d8333f")
    static let cream = Color(hex: "#fff5df")          // text on the black band
    static let thread = Color(hex: "#fff5df")
    // Names still used by the camera view.
    static var frame: Color { current.main }
    static var muted: Color { inkSoft }

    static func shape(_ radius: CGFloat, tear: CGFloat? = nil) -> SkinShape { SkinShape(skin: skin, radius: radius, tear: tear) }

    /// The theme's lettering. (Named after Georgia, the original.)
    static func serif(_ size: CGFloat, bold: Bool = false, italic: Bool = false) -> Font {
        font(skin, size, bold: bold, italic: italic)
    }

    static func font(_ skin: Skin, _ size: CGFloat, bold: Bool = false, italic: Bool = false) -> Font {
        func f(_ name: String, _ scale: CGFloat = 1) -> Font { .custom(name, size: size * scale) }
        let title = bold && !italic && size >= 14
        switch skin {
        case .riso: return f(bold ? (italic ? "Georgia-BoldItalic" : "Georgia-Bold") : (italic ? "Georgia-Italic" : "Georgia"))
        case .ticket:
            if title { return f(size >= 25 ? "Phosphate-Inline" : "Phosphate-Solid", size >= 25 ? 1.15 : 1) }
            if italic { return f("BradleyHandITCTT-Bold", 1.1) }
            return f(bold ? "AmericanTypewriter-Bold" : "AmericanTypewriter-Semibold", 0.96)
        case .comic: return f(title ? "MarkerFelt-Wide" : bold ? "ChalkboardSE-Bold" : "ChalkboardSE-Regular", title ? 1.05 : 0.96)
        case .handheld: return f(bold ? "Silom" : "Monaco", bold ? 0.94 : 0.86)
        case .blueprint: return f(bold ? "PTMono-Bold" : "PTMono-Regular", 0.92)
        case .seventies:
            if italic { return f("SignPainter-HouseScript", 1.25) }
            return f(bold ? "ArialRoundedMTBold" : "Rockwell-Regular", bold ? 0.94 : 1)
        case .notebook: return f(title ? "MarkerFelt-Wide" : bold ? "MarkerFelt-Thin" : "BradleyHandITCTT-Bold", title ? 1 : 1.08)
        }
    }
}

// MARK: - Shapes

/// The outline of cards, tabs and tags: rounded paper, a punched ticket or stepped pixels.
struct SkinShape: InsettableShape {
    var skin: Skin
    var radius: CGFloat
    var tear: CGFloat? = nil
    var inset: CGFloat = 0

    func inset(by amount: CGFloat) -> SkinShape { var s = self; s.inset += amount; return s }

    func path(in full: CGRect) -> Path {
        let r = full.insetBy(dx: inset, dy: inset)
        switch skin {
        case .riso, .seventies: return Path(roundedRect: r, cornerRadius: skin == .seventies ? min(radius * 1.35, r.height / 2) : radius, style: .continuous)
        case .comic: return Path(roundedRect: r, cornerRadius: min(radius, 7), style: .continuous)
        case .blueprint: return Path(roundedRect: r, cornerRadius: min(radius, 2))
        case .notebook: return Path(roundedRect: r, cornerRadius: min(radius, 5), style: .continuous)
        case .handheld:
            // Two pixel steps on every corner.
            let p: CGFloat = radius > 10 ? 3 : 2
            var out = Path(CGRect(x: r.minX + 2 * p, y: r.minY, width: r.width - 4 * p, height: r.height))
            out = out.union(Path(CGRect(x: r.minX + p, y: r.minY + p, width: r.width - 2 * p, height: r.height - 2 * p)))
            return out.union(Path(CGRect(x: r.minX, y: r.minY + 2 * p, width: r.width, height: r.height - 4 * p)))
        case .ticket:
            var holes = Path()
            func punch(_ x: CGFloat, _ y: CGFloat, _ d: CGFloat) { holes.addEllipse(in: CGRect(x: x - d / 2, y: y - d / 2, width: d, height: d)) }
            if r.height < 50 {
                // A small stub: one bite on each side.
                for x in [r.minX, r.maxX] { punch(x, r.midY, r.width < 60 ? 5 : min(9, r.height * 0.34)) }
                return Path(roundedRect: r, cornerRadius: 3).subtracting(holes)
            }
            let n = max(3, (r.height / 14).rounded()), pitch = r.height / n
            for i in 0...Int(n) { for x in [r.minX, r.maxX] { punch(x, r.minY + CGFloat(i) * pitch, 7) } }
            if let tear { for y in [r.minY, r.maxY] { punch(r.minX + tear, y, 12) } }
            return Path(r).subtracting(holes)
        }
    }
}

extension View {
    /// Paper in the theme's shape, with its outline and the slipped second print behind it.
    func printed(_ shape: SkinShape, fill: Color = Theme.paper, shift: CGFloat = 1) -> some View {
        background(shape.fill(fill))
            .overlay(shape.strokeBorder(Theme.edge, lineWidth: Theme.current.line))
            .background(shape.fill(Theme.shade).offset(x: Theme.shift * shift, y: Theme.shift * shift))
    }
}

/// Dotted tear line, like on the desk tickets.
struct TearLine: Shape {
    func path(in r: CGRect) -> Path { Path { $0.move(to: CGPoint(x: r.midX, y: r.minY)); $0.addLine(to: CGPoint(x: r.midX, y: r.maxY)) } }
    static let style = StrokeStyle(lineWidth: 1.8, lineCap: .round, dash: [0.1, 4.6])
}

/// Small things printed on a card: the ticket's tear line, tape, or drawing marks.
struct CardTrim: View {
    var tear: CGFloat?
    var body: some View {
        GeometryReader { geo in
            switch Theme.skin {
            case .ticket:
                if let tear {
                    TearLine().stroke(Theme.ink, style: TearLine.style)
                        .frame(width: 2, height: geo.size.height - 24).position(x: tear, y: geo.size.height / 2)
                }
            case .notebook:
                Rectangle().fill(Color(hex: "#f3d98b").opacity(0.75)).frame(width: 44, height: 11)
                    .rotationEffect(.degrees(-4)).position(x: geo.size.width * 0.7, y: 0)
            case .blueprint:
                // Registration crosses just outside the corners.
                Path { p in
                    for x in [0, geo.size.width] { for y in [0, geo.size.height] {
                        p.move(to: CGPoint(x: x - 4, y: y)); p.addLine(to: CGPoint(x: x + 4, y: y))
                        p.move(to: CGPoint(x: x, y: y - 4)); p.addLine(to: CGPoint(x: x, y: y + 4))
                    } }
                }
                .stroke(Theme.pink, lineWidth: 1)
            default: EmptyView()
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Background

/// What is printed on the sheet behind the cards.
struct SheetPrint: View {
    var theme = Theme.current
    var scale: CGFloat = 1

    var body: some View {
        ZStack {
            theme.sheet
            if theme.skin == .riso {
                DotGrid(spacing: 4, color: theme.main.opacity(0.13))
            } else {
                Canvas { c, size in
                    c.scaleBy(x: scale, y: scale)
                    draw(&c, CGSize(width: size.width / scale, height: size.height / scale))
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func draw(_ c: inout GraphicsContext, _ s: CGSize) {
        func line(_ a: CGPoint, _ b: CGPoint, _ color: Color, _ w: CGFloat = 1) {
            c.stroke(Path { $0.move(to: a); $0.addLine(to: b) }, with: .color(color), lineWidth: w)
        }
        switch theme.skin {
        case .riso: break
        case .ticket:
            // Little hand-inked stars.
            for i in 0..<Int(s.width * s.height / 3200) {
                let x = CGFloat((i * 137 + 31) % 997) / 997 * s.width, y = CGFloat((i * 311 + 90) % 991) / 991 * s.height
                let r: CGFloat = i % 4 == 0 ? 4 : 1.6
                var p = Path()
                p.move(to: CGPoint(x: x, y: y - r))
                for (dx, dy) in [(r, 0), (0, r), (-r, 0), (0, -r)] as [(CGFloat, CGFloat)] {
                    p.addQuadCurve(to: CGPoint(x: x + dx, y: y + dy), control: CGPoint(x: x, y: y))
                }
                c.fill(p, with: .color(theme.paper.opacity(i % 4 == 0 ? 0.55 : 0.35)))
            }
        case .comic:
            // Halftone that swells toward the bottom.
            var p = Path(), row = 0
            var y: CGFloat = 0
            while y < s.height + 8 {
                let r = 0.6 + 3.2 * pow(y / s.height, 1.4)
                var x: CGFloat = row % 2 == 0 ? 0 : 5
                while x < s.width + 5 { p.addEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)); x += 10 }
                y += 5; row += 1
            }
            c.fill(p, with: .color(Color(hex: "#ff9d2e").opacity(0.7)))
        case .handheld:
            var x: CGFloat = 0, y: CGFloat = 0
            while x < s.width { line(CGPoint(x: x, y: 0), CGPoint(x: x, y: s.height), theme.ink.opacity(0.07)); x += 3 }
            while y < s.height { line(CGPoint(x: 0, y: y), CGPoint(x: s.width, y: y), theme.ink.opacity(0.07)); y += 3 }
        case .blueprint:
            for (step, o) in [(8.0, 0.09), (40.0, 0.2)] as [(CGFloat, Double)] {
                var x: CGFloat = 0, y: CGFloat = 0
                while x < s.width { line(CGPoint(x: x, y: 0), CGPoint(x: x, y: s.height), theme.ink.opacity(o)); x += step }
                while y < s.height { line(CGPoint(x: 0, y: y), CGPoint(x: s.width, y: y), theme.ink.opacity(o)); y += step }
            }
        case .seventies:
            // Bands that run along the bottom and swing up the right side.
            for (i, hex) in ["#7a2e14", "#b8461f", "#e07a24", "#e9ae3c", "#2f8a80"].enumerated() {
                let o = CGFloat(i) * 3.8 + 2
                c.stroke(Path { p in
                    p.move(to: CGPoint(x: 0, y: s.height - o))
                    p.addLine(to: CGPoint(x: s.width - 50, y: s.height - o))
                    p.addQuadCurve(to: CGPoint(x: s.width - o, y: s.height - 50), control: CGPoint(x: s.width - o, y: s.height - o))
                    p.addLine(to: CGPoint(x: s.width - o, y: 0))
                }, with: .color(Color(hex: hex)), lineWidth: 4)
            }
        case .notebook:
            var y: CGFloat = 12
            while y < s.height { line(CGPoint(x: 0, y: y), CGPoint(x: s.width, y: y), theme.main.opacity(0.18)); y += 12 }
            line(CGPoint(x: 7, y: 0), CGPoint(x: 7, y: s.height), theme.accent.opacity(0.55))
        }
    }
}

/// A detail on the closed island, on the inner side of each wing.
struct WingTrim: View {
    let leading: Bool
    var theme = Theme.current
    var body: some View {
        HStack(spacing: 1.5) {
            switch theme.skin {
            case .ticket: TearLine().stroke(theme.spark.opacity(0.75), style: TearLine.style).frame(width: 2).padding(.vertical, 6)
            case .seventies:
                ForEach(leading ? ["#b8461f", "#e59a23", "#2f8a80"] : ["#2f8a80", "#e59a23", "#b8461f"], id: \.self) { Color(hex: $0).frame(width: 2) }
            case .comic:
                Canvas { c, s in
                    for col in 0..<3 {
                        let r = [2.0, 1.4, 0.8][leading ? 2 - col : col]
                        for row in 0..<8 {
                            c.fill(Path(ellipseIn: CGRect(x: Double(col) * 4 + 2 - r, y: Double(row) * 4.4 + (col % 2 == 0 ? 2 : 4.2) - r, width: 2 * r, height: 2 * r)), with: .color(theme.spark))
                        }
                    }
                }
                .frame(width: 12)
            case .notebook: theme.accent.frame(width: 1.5)
            case .blueprint: TearLine().stroke(theme.ink.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 2, 1, 2])).frame(width: 2)
            default: EmptyView()
            }
        }
        .frame(maxWidth: .infinity, alignment: leading ? .trailing : .leading)
        .allowsHitTesting(false)
    }
}

// MARK: - Barcode

/// Song progress on the ticket: played bars are solid, the rest are faint.
struct Barcode: View {
    var fraction: Double
    var body: some View {
        Canvas { c, size in
            let edge = size.width * min(1, max(0, fraction))
            let widths: [CGFloat] = [1.2, 2, 1.2, 3.2, 1.2, 1.2, 2, 3.2, 2, 1.2, 1.2], gaps: [CGFloat] = [1.4, 2.4, 1.4, 1.4, 2.4, 1.4, 1.4]
            var x: CGFloat = 0, i = 0
            while x < size.width {
                let bar = CGRect(x: x, y: 0, width: min(widths[i % widths.count], size.width - x), height: size.height)
                c.fill(Path(bar), with: .color(Theme.ink.opacity(0.22)))
                c.fill(Path(bar.intersection(CGRect(x: 0, y: 0, width: edge, height: size.height))), with: .color(Theme.ink))
                x += bar.width + gaps[i % gaps.count]; i += 1
            }
        }
    }
}

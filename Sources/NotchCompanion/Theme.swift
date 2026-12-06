import SwiftUI

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        let r, g, b, a: Double
        if s.count == 8 {
            r = Double((v >> 24) & 0xff) / 255; g = Double((v >> 16) & 0xff) / 255
            b = Double((v >> 8) & 0xff) / 255;  a = Double(v & 0xff) / 255
        } else {
            r = Double((v >> 16) & 0xff) / 255; g = Double((v >> 8) & 0xff) / 255
            b = Double(v & 0xff) / 255;         a = 1
        }
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }
}

/// "Paper / Riso" theme (design/options.html): warm paper, blue ink, and a fluoro-pink
/// second print pass that lands slightly off-register.
enum Theme {
    static let paper = Color(hex: "#fff5df")
    static let tile = Color(hex: "#f7e9c8")
    static let tileHover = Color(hex: "#f2dfb6")
    static let ink = Color(hex: "#20265d")
    static let inkSoft = Color(hex: "#20265d").opacity(0.62)
    static let blue = Color(hex: "#263b9e")
    static let pink = Color(hex: "#fa6e96")
    static let dot = Color(hex: "#263b9e").opacity(0.13)
    static let red = Color(hex: "#d8333f")
    static let cream = Color(hex: "#fff5df")          // text on the black band / blue fills
    static let thread = Color(hex: "#fff5df")
    // Names still used by the camera view.
    static let frame = Color(hex: "#263b9e")
    static let muted = Color(hex: "#20265d").opacity(0.62)

    static func serif(_ size: CGFloat, bold: Bool = false, italic: Bool = false) -> Font {
        let name = bold ? (italic ? "Georgia-BoldItalic" : "Georgia-Bold") : (italic ? "Georgia-Italic" : "Georgia")
        return .custom(name, size: size)
    }
}

enum Metrics {
    static let wing: CGFloat = 55
    static let flare: CGFloat = 8
    static let expandedWidth: CGFloat = 560
    static let expandedHeight: CGFloat = 200
    static let mirrorHeight: CGFloat = 300
    static let collapsedRadius: CGFloat = 12
    static let expandedRadius: CGFloat = 24
    static let headerHeight: CGFloat = 32
    static let tabHeight: CGFloat = 32
    static let windowPadding: CGFloat = 26
}

// MARK: - Paper building blocks

/// Small uppercase label ("NOW PLAYING").
struct Eyebrow: View {
    let text: String
    var color: Color = Theme.ink
    init(_ text: String, color: Color = Theme.ink) { self.text = text; self.color = color }
    var body: some View {
        Text(text.uppercased())
            .font(Theme.serif(9, bold: true))
            .tracking(0.9)
            .foregroundColor(color)
            .lineLimit(1)
    }
}

/// Riso tile: paper-coloured card, blue ink outline, hard pink offset "misprint" shadow.
struct RisoCard<Content: View>: View {
    var radius: CGFloat = 16
    var padding = EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12)
    var fill: Color = Theme.tile
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.blue, lineWidth: 1))
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Theme.pink).offset(x: 2, y: 2))
    }
}

/// Faint blue halftone dot grid printed on the paper.
struct DotGrid: View {
    var spacing: CGFloat = 4
    var body: some View {
        Canvas { c, size in
            var p = Path()
            var y: CGFloat = spacing / 2
            while y < size.height {
                var x: CGFloat = spacing / 2
                while x < size.width {
                    p.addEllipse(in: CGRect(x: x - 0.6, y: y - 0.6, width: 1.2, height: 1.2))
                    x += spacing
                }
                y += spacing
            }
            c.fill(p, with: .color(Theme.dot))
        }
        .allowsHitTesting(false)
    }
}

/// Round transport-style button: filled blue for the main action, plain ink otherwise.
struct InkButton: View {
    let icon: InkIcon.Kind
    var primary = false
    var size: CGFloat = 24
    var iconSize: CGFloat = 10
    var color: Color = Theme.ink
    let label: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            InkIcon(kind: icon, color: primary ? Theme.cream : color)
                .frame(width: iconSize, height: iconSize)
                .frame(width: size, height: size)
                .background(Circle().fill(primary ? Theme.blue : (hover ? color.opacity(0.12) : .clear)))
                .background(Circle().fill(primary ? Theme.pink : .clear).offset(x: 1.5, y: 1.5))
                .contentShape(Circle())
                .scaleEffect(hover ? 1.06 : 1)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: hover)
        .accessibilityLabel(label)
        .help(label)
    }
}

/// Simple ink-drawn vector icons (no emoji, no symbol fonts).
struct InkIcon: View {
    enum Kind { case play, pause, prev, next, power, close, pin, pinned, check, tray, file, note, bolt }
    let kind: Kind
    var color: Color = Theme.ink

    var body: some View {
        Canvas { c, s in
            let w = s.width, h = s.height
            let stroke = StrokeStyle(lineWidth: max(1.2, w / 9), lineCap: .round, lineJoin: .round)
            func tri(_ pts: [CGPoint]) -> Path { var p = Path(); p.addLines(pts); p.closeSubpath(); return p }
            switch kind {
            case .play:
                c.fill(tri([CGPoint(x: w * 0.2, y: 0), CGPoint(x: w, y: h / 2), CGPoint(x: w * 0.2, y: h)]), with: .color(color))
            case .pause:
                c.fill(Path(roundedRect: CGRect(x: w * 0.12, y: 0, width: w * 0.28, height: h), cornerRadius: 1), with: .color(color))
                c.fill(Path(roundedRect: CGRect(x: w * 0.6, y: 0, width: w * 0.28, height: h), cornerRadius: 1), with: .color(color))
            case .prev:
                c.fill(Path(roundedRect: CGRect(x: 0, y: 0, width: w * 0.18, height: h), cornerRadius: 1), with: .color(color))
                c.fill(tri([CGPoint(x: w, y: 0), CGPoint(x: w * 0.18, y: h / 2), CGPoint(x: w, y: h)]), with: .color(color))
            case .next:
                c.fill(tri([CGPoint(x: 0, y: 0), CGPoint(x: w * 0.82, y: h / 2), CGPoint(x: 0, y: h)]), with: .color(color))
                c.fill(Path(roundedRect: CGRect(x: w * 0.82, y: 0, width: w * 0.18, height: h), cornerRadius: 1), with: .color(color))
            case .power:
                var arc = Path()
                arc.addArc(center: CGPoint(x: w / 2, y: h * 0.56), radius: w * 0.4,
                           startAngle: .degrees(-55), endAngle: .degrees(235), clockwise: false)
                c.stroke(arc, with: .color(color), style: stroke)
                var line = Path(); line.move(to: CGPoint(x: w / 2, y: 0)); line.addLine(to: CGPoint(x: w / 2, y: h * 0.48))
                c.stroke(line, with: .color(color), style: stroke)
            case .close:
                var p = Path()
                p.move(to: CGPoint(x: w * 0.15, y: h * 0.15)); p.addLine(to: CGPoint(x: w * 0.85, y: h * 0.85))
                p.move(to: CGPoint(x: w * 0.85, y: h * 0.15)); p.addLine(to: CGPoint(x: w * 0.15, y: h * 0.85))
                c.stroke(p, with: .color(color), style: stroke)
            case .pin, .pinned:
                let head = CGRect(x: w * 0.22, y: 0, width: w * 0.56, height: h * 0.56)
                if kind == .pinned { c.fill(Path(ellipseIn: head), with: .color(color)) }
                c.stroke(Path(ellipseIn: head), with: .color(color), style: stroke)
                var p = Path(); p.move(to: CGPoint(x: w / 2, y: h * 0.56)); p.addLine(to: CGPoint(x: w / 2, y: h))
                c.stroke(p, with: .color(color), style: stroke)
            case .check:
                var p = Path()
                p.move(to: CGPoint(x: w * 0.08, y: h * 0.55)); p.addLine(to: CGPoint(x: w * 0.38, y: h * 0.85))
                p.addLine(to: CGPoint(x: w * 0.92, y: h * 0.18))
                c.stroke(p, with: .color(color), style: stroke)
            case .tray:
                var p = Path()
                p.move(to: CGPoint(x: w * 0.05, y: h * 0.55)); p.addLine(to: CGPoint(x: w * 0.05, y: h * 0.95))
                p.addLine(to: CGPoint(x: w * 0.95, y: h * 0.95)); p.addLine(to: CGPoint(x: w * 0.95, y: h * 0.55))
                p.move(to: CGPoint(x: w / 2, y: h * 0.05)); p.addLine(to: CGPoint(x: w / 2, y: h * 0.68))
                p.move(to: CGPoint(x: w * 0.3, y: h * 0.48)); p.addLine(to: CGPoint(x: w / 2, y: h * 0.68))
                p.addLine(to: CGPoint(x: w * 0.7, y: h * 0.48))
                c.stroke(p, with: .color(color), style: stroke)
            case .file:
                var p = Path()
                p.move(to: CGPoint(x: w * 0.15, y: 0)); p.addLine(to: CGPoint(x: w * 0.6, y: 0))
                p.addLine(to: CGPoint(x: w * 0.85, y: h * 0.25)); p.addLine(to: CGPoint(x: w * 0.85, y: h))
                p.addLine(to: CGPoint(x: w * 0.15, y: h)); p.closeSubpath()
                c.stroke(p, with: .color(color), style: stroke)
            case .note:
                var p = Path()
                for i in 0..<3 {
                    let y = h * (0.2 + 0.3 * CGFloat(i))
                    p.move(to: CGPoint(x: w * 0.1, y: y)); p.addLine(to: CGPoint(x: i == 2 ? w * 0.6 : w * 0.9, y: y))
                }
                c.stroke(p, with: .color(color), style: stroke)
            case .bolt:
                c.fill(tri([CGPoint(x: w * 0.6, y: 0), CGPoint(x: w * 0.12, y: h * 0.58), CGPoint(x: w * 0.46, y: h * 0.58),
                            CGPoint(x: w * 0.38, y: h), CGPoint(x: w * 0.88, y: h * 0.4), CGPoint(x: w * 0.54, y: h * 0.4)]),
                       with: .color(color))
            }
        }
    }
}

/// Outlined battery with a fill level.
struct InkBattery: View {
    let level: Int
    var color: Color = Theme.ink
    var low = false
    var body: some View {
        Canvas { c, s in
            let body = CGRect(x: 0.75, y: 0.75, width: s.width - 3.5, height: s.height - 1.5)
            let tint = low ? Theme.red : color
            c.stroke(Path(roundedRect: body, cornerRadius: 2), with: .color(tint), lineWidth: 1.2)
            c.fill(Path(roundedRect: CGRect(x: s.width - 2.2, y: s.height / 2 - 1.75, width: 2, height: 3.5), cornerRadius: 0.8),
                   with: .color(tint))
            let inner = body.insetBy(dx: 1.8, dy: 1.8)
            c.fill(Path(roundedRect: CGRect(x: inner.minX, y: inner.minY,
                                            width: inner.width * CGFloat(min(100, max(0, level))) / 100, height: inner.height),
                        cornerRadius: 1), with: .color(tint))
        }
        .frame(width: 19, height: 9)
    }
}

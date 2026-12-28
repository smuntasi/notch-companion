import SwiftUI

// The comic and anime charging styles. They are drawn, not lit: flat shapes in two or three tones
// with an ink outline, redrawn a few times a second like animation frames.

private func random(_ i: Int, _ salt: Int) -> Double {
    let v = sin(Double(i) * 127.1 + Double(salt) * 311.7) * 43758.5453
    return v - floor(v)
}
/// 0 -> 1 with a small overshoot.
private func pop(_ x: Double) -> Double {
    let p = clamp(x) - 1; return 1 + 2.7 * p * p * p + 1.7 * p * p
}
private func circle(_ p: CGPoint, _ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)) }

extension ChargeScene {
    private static let line = Color(hex: "#15121c")
    private static let chalk = Color(hex: "#fffaf0")

    private var center: CGPoint { CGPoint(x: notchRect.midX, y: notchRect.maxY) }
    /// +1 when the light comes from the left, -1 from the right.
    private var side: CGFloat { route.right ? -1 : 1 }

    func drawArt(_ c: inout GraphicsContext, t: Double) {
        let head = Self.travel(t / hit), after = t - hit
        let step = floor(t * 12) / 12          // drawn "on twos"
        switch look.style {
        case .pow: pow(&c, head, after, step)
        case .krackle: krackle(&c, t, after)
        case .focus: focus(&c, head, after, t)
        case .halftone: halftone(&c, head, after)
        case .brush: brush(&c, head, after, t)
        case .flame: flame(&c, head, after, step)
        case .splash: splash(&c, head, after, step)
        case .slash: slash(&c, head, after)
        case .aura: aura(&c, head, after, step)
        case .petals: petals(&c, t)
        case .magical: magical(&c, head, after, t)
        default: break
        }
    }

    // MARK: building blocks

    /// A shape lying on the edge of the screen between `a` and `b`, `height` points deep.
    private func bank(_ a: Double, _ b: Double, grow: CGFloat = 0, lean: Double = 0, _ height: (_ f: Double, _ u: Double) -> CGFloat) -> Path {
        let a = max(0, a), b = min(1, b)
        guard b > a else { return Path() }
        let n = max(8, Int((b - a) * 320))
        return Path { p in
            p.move(to: route.point(a, off: -8))
            for k in 0...n {
                let u = Double(k) / Double(n), f = a + (b - a) * u
                let h = height(f, u)
                p.addLine(to: route.point(max(0, f - lean * Double(h)), off: h + grow))
            }
            p.addLine(to: route.point(b, off: -8))
            for k in stride(from: n, through: 0, by: -1) { p.addLine(to: route.point(a + (b - a) * Double(k) / Double(n), off: -8)) }
            p.closeSubpath()
        }
    }

    /// Where the rim of the notch is at `s` (0 top left, 0.5 bottom middle, 1 top right), and which way is out.
    private func rim(_ s: Double) -> (p: CGPoint, out: CGVector) {
        let r = notchRect.insetBy(dx: plain ? 0 : Metrics.flare, dy: 0), k: CGFloat = 12
        let down = r.height - k, bend = k * 1.57, across = r.width - 2 * k, total = 2 * (down + bend) + across
        let half = s <= 0.5, d = CGFloat(half ? s : 1 - s) * total
        var p: CGPoint, o: CGVector
        if d < down { p = CGPoint(x: 0, y: d); o = CGVector(dx: -1, dy: 0.15) }
        else if d < down + bend {
            let a = (d - down) / bend * .pi / 2
            p = CGPoint(x: k - k * cos(a), y: down + k * sin(a)); o = CGVector(dx: -cos(a), dy: sin(a))
        } else {
            // Fan out a little along the bottom.
            let x = d - down - bend
            p = CGPoint(x: k + x, y: r.height); o = CGVector(dx: -0.55 * (1 - x / max(1, across / 2)), dy: 1)
        }
        let l = hypot(o.dx, o.dy); o.dx /= l; o.dy /= l
        return half ? (CGPoint(x: r.minX + p.x, y: p.y), o) : (CGPoint(x: r.maxX - p.x, y: p.y), CGVector(dx: -o.dx, dy: o.dy))
    }

    /// A shape growing out of the notch, `height` points deep.
    private func crown(grow: CGFloat = 0, lean: CGFloat = 0, _ height: (Double) -> CGFloat) -> Path {
        let n = 260
        return Path { p in
            p.move(to: CGPoint(x: notchRect.minX + 10, y: -10))
            for k in 0...n {
                let s = Double(k) / Double(n), r = rim(s), h = height(s) + grow
                let slip = lean * h * CGFloat(max(-1, min(1, (s - 0.5) * 6)))      // sideways, away from the middle
                p.addLine(to: CGPoint(x: r.p.x + r.out.dx * h + r.out.dy * slip, y: r.p.y + r.out.dy * h - abs(r.out.dx * slip)))
            }
            p.addLine(to: CGPoint(x: notchRect.maxX - 10, y: -10))
            p.closeSubpath()
        }
    }

    /// Outline, color, light and white-hot middle: the four flat tones everything is painted in.
    private func cel(_ c: inout GraphicsContext, _ shape: (_ scale: CGFloat, _ grow: CGFloat) -> Path, outline: CGFloat = 2.5) {
        if outline > 0 { c.stroke(shape(1, 0), with: .color(Self.line), style: StrokeStyle(lineWidth: outline * 2, lineJoin: .round)) }
        c.fill(shape(1, 0), with: .color(ink.glow))
        c.fill(shape(0.68, 0), with: .color(ink.hot))
        c.fill(shape(0.34, 0), with: .color(ink.core))
    }

    /// Pointed tongues with hollow sides; each has its own height.
    private func tongues(_ x: Double, _ seed: Int) -> Double {
        let i = Int(floor(x)), p = x - floor(x)
        return Foundation.pow(1 - abs(2 * p - 1), 1.5) * (0.45 + 0.55 * random(i, seed))
    }

    /// Fire: a few broad licks with smaller ones between them.
    private func licks(_ x: Double, _ seed: Int) -> Double {
        func lick(_ x: Double, _ seed: Int) -> Double {
            let i = Int(floor(x)), p = x - floor(x)
            return Foundation.pow(sin(.pi * p), 1.7) * (0.3 + 0.7 * random(i, seed))
        }
        return max(lick(x, seed), 0.55 * lick(x * 2.3 + 0.4, seed + 1))
    }

    private func star(_ p: CGPoint, _ r: CGFloat, thin: CGFloat = 0.12, turn: Double = 0) -> Path {
        Path { path in
            for k in 0..<8 {
                let a = Double(k) * .pi / 4 + turn, d = k % 2 == 0 ? r : r * thin
                let q = CGPoint(x: p.x + d * CGFloat(sin(a)), y: p.y - d * CGFloat(cos(a)))
                k == 0 ? path.move(to: q) : path.addLine(to: q)
            }
            path.closeSubpath()
        }
    }

    // MARK: comic

    private func pow(_ c: inout GraphicsContext, _ head: Double, _ after: Double, _ step: Double) {
        // A fat cartoon comet with cut-out speed lines.
        if head - 0.24 < 1 {
            let shape = { (k: CGFloat, g: CGFloat) in bank(head - 0.24 * Double(k), head, grow: g) { _, u in
                CGFloat(26 * Foundation.pow(u, 1.3) * sqrt(max(0, 1 - Foundation.pow(max(0, u - 0.9) / 0.1, 2)))) * k } }
            cel(&c, shape, outline: 3)
        }
        guard after > 0 else { return }
        let size = CGFloat(pop(after / 0.26)), mid = CGPoint(x: center.x, y: center.y + 74)
        let frame = Int(min(after, 0.9) * 7)
        func burst(_ rx: CGFloat, _ ry: CGFloat, _ salt: Int) -> Path {
            Path { p in
                for k in 0..<30 {
                    let a = Double(k) / 30 * 2 * .pi, far = k % 2 == 0
                    let d = CGFloat(far ? 0.86 + 0.26 * random(k + frame * 31, salt) : 0.62 + 0.05 * random(k, salt)) * size
                    let q = CGPoint(x: mid.x + rx * d * CGFloat(cos(a)), y: mid.y + ry * d * CGFloat(sin(a)))
                    k == 0 ? p.move(to: q) : p.addLine(to: q)
                }
                p.closeSubpath()
            }
        }
        let big = burst(190, 96, 1)
        c.fill(big.offsetBy(dx: 7, dy: 8), with: .color(Self.line))
        c.fill(big, with: .color(ink.glow))
        // Halftone shading along the lower half.
        var dots = c
        dots.clip(to: big)
        var screen = Path()
        for row in 0..<22 { for col in 0..<40 {
            let p = CGPoint(x: mid.x - 200 + CGFloat(col) * 10 + (row % 2 == 0 ? 0 : 5), y: mid.y - 90 + CGFloat(row) * 8.6)
            screen.addPath(circle(p, 0.8 + 3.6 * CGFloat(row) / 22))
        } }
        dots.fill(screen, with: .color(Self.line.opacity(0.28)))
        c.stroke(big, with: .color(Self.line), style: StrokeStyle(lineWidth: 5, lineJoin: .round))
        let inner = burst(142, 68, 2)
        c.fill(inner, with: .color(Self.chalk))
        c.stroke(inner, with: .color(Self.line), style: StrokeStyle(lineWidth: 3, lineJoin: .round))
        // The word, inked thick and filled.
        var word = c
        word.translateBy(x: mid.x, y: mid.y)
        word.rotate(by: .degrees(-7 + (frame % 2 == 0 ? 0.8 : -0.8)))
        word.scaleBy(x: max(0.01, size), y: max(0.01, size))
        func text(_ color: Color) -> Text { Text("ZAP!").font(.custom("MarkerFelt-Wide", size: 74)).foregroundColor(color) }
        for k in 0..<12 { let a = Double(k) / 12 * 2 * .pi; word.draw(text(Self.line), at: CGPoint(x: 5 * cos(a), y: 5 * sin(a))) }
        word.draw(text(Self.line), at: CGPoint(x: 6, y: 7))
        word.draw(text(ink.hot), at: .zero)
    }

    private func krackle(_ c: inout GraphicsContext, _ t: Double, _ after: Double) {
        // Black dots eat into a band of energy.
        let head = Self.travel(t / hit)
        let frame = Int(t * 9)
        func band(_ k: CGFloat) -> Path {
            bank(head - 0.30, head) { f, u in CGFloat(sin(.pi * min(1, u * 0.9 + 0.1)) * (26 + 9 * sin(f * 130 + Double(frame % 3)))) * k }
        }
        if head - 0.30 < 1 { c.fill(band(1), with: .color(ink.glow)); c.fill(band(0.7), with: .color(ink.hot)); c.fill(band(0.35), with: .color(ink.core)) }
        var dots: [(CGPoint, CGFloat)] = []
        for i in 0..<150 {
            let f = (Double(i) + random(i, 1)) / 150, d = head - f
            guard d > 0, d < 0.32 else { continue }
            let life = sin(.pi * d / 0.32), deep = random(i, 2)
            dots.append((route.point(f, off: CGFloat(10 + 34 * deep)), CGFloat(life * (3 + 9 * random(i, 3)) * (0.5 + deep * 0.7))))
        }
        if after > 0 {
            let open = CGFloat(pop(after / 0.35)) * CGFloat(1 - 0.35 * ramp(after, 0.6, 2.0))
            for (k, color) in [(CGFloat(1), ink.glow), (0.72, ink.hot), (0.42, ink.core)] {
                c.fill(crown { s in (74 + 10 * CGFloat(sin(s * 60 + Double(frame % 3) * 2))) * open * k }, with: .color(color))
            }
            for i in 0..<130 {
                let s = random(i, 5), deep = sqrt(random(i, 6)), r = rim(s)
                let h = (22 + 78 * CGFloat(deep)) * open, breathe = 0.75 + 0.25 * sin(after * 9 + Double(i))
                let size = CGFloat((3 + 10 * random(i, 7)) * (0.35 + deep * 0.75) * breathe) * min(1, open)
                dots.append((CGPoint(x: r.p.x + r.out.dx * h, y: r.p.y + r.out.dy * h), size))
            }
        }
        for (p, r) in dots where r > 0.5 { c.fill(circle(p, r + 1.6), with: .color(ink.hot)) }
        for (p, r) in dots where r > 0.5 { c.fill(circle(p, r), with: .color(Self.line)) }
    }

    private func focus(_ c: inout GraphicsContext, _ head: Double, _ after: Double, _ t: Double) {
        // Tapered streaks up the edge.
        for i in 0..<16 {
            let lag = random(i, 1) * 0.16, long = 0.12 + 0.16 * random(i, 2), off = CGFloat(2 + 27 * random(i, 3)), w = CGFloat(1.4 + 3.2 * random(i, 4))
            let b = min(1, head - lag), a = max(0, head - lag - long)
            guard b > a else { continue }
            let n = 14
            let streak = Path { p in
                for k in 0...n { let u = Double(k) / Double(n); let q = route.point(a + (b - a) * u, off: off + w * CGFloat(u)); k == 0 ? p.move(to: q) : p.addLine(to: q) }
                for k in stride(from: n, through: 0, by: -1) { let u = Double(k) / Double(n); p.addLine(to: route.point(a + (b - a) * u, off: off - w * CGFloat(u))) }
                p.closeSubpath()
            }
            c.fill(streak, with: .color([Self.line, ink.hot, Self.chalk][i % 3]))
        }
        guard after > 0, after < 1.7 else { return }
        // Focus lines: long wedges aimed at the notch, pulling back out as they fade.
        let frame = Int(after * 8), aim = CGPoint(x: center.x, y: center.y - 8), reach = hypot(size.width / 2, size.height) + 40
        let pull = ramp(after, 0.45, 1.7), arrive = ramp(after, 0, 0.12)
        for i in 0..<120 {
            let a = (Double(i) + random(i + frame * 7, 1)) / 120 * .pi
            let near = CGFloat(170 + 250 * random(i + frame * 7, 2) + 700 * pull + 500 * (1 - arrive))
            guard near < reach else { continue }
            let half = 0.0016 + 0.0065 * random(i + frame * 7, 3) * (1 - 0.6 * pull)
            func at(_ r: CGFloat, _ da: Double) -> CGPoint { CGPoint(x: aim.x + r * CGFloat(cos(a + da)), y: aim.y + r * CGFloat(sin(a + da)) * 0.9) }
            let wedge = Path { p in p.move(to: at(near, 0)); p.addLine(to: at(reach, half)); p.addLine(to: at(reach, -half)); p.closeSubpath() }
            c.fill(wedge, with: .color(i % 4 == 0 ? ink.hot : i % 4 == 1 ? Self.chalk : Self.line))
        }
    }

    private func halftone(_ c: inout GraphicsContext, _ head: Double, _ after: Double) {
        var shadow = Path(), dots = Path(), bright = Path()
        func add(_ p: CGPoint, _ r: CGFloat) {
            guard r > 0.5 else { return }
            shadow.addPath(circle(CGPoint(x: p.x + 2, y: p.y + 2), r)); dots.addPath(circle(p, r))
            if r > 4.6 { bright.addPath(circle(p, r - 3.4)) }
        }
        let columns = 118
        for i in 0..<columns {
            let f = (Double(i) + 0.5) / Double(columns), d = f - head
            guard d < 0.05, d > -0.3 else { continue }
            let near = d > 0 ? 1 - d / 0.05 : 1 + d / 0.3
            for row in 0..<7 {
                let shift = row % 2 == 0 ? 0 : 0.5 / Double(columns)
                add(route.point(f + shift, off: 4 + CGFloat(row) * 11.5), CGFloat(7.4 * near * (1 - Double(row) / 8)))
            }
        }
        if after > 0 {
            let front = 380 * (1 - Foundation.pow(1 - clamp(after / 1.3), 2)), stay = ramp(after, 0, 0.2) * (1 - ramp(after, 0.7, 2.0))
            for row in 0..<34 { for col in -34...34 {
                let p = CGPoint(x: center.x + CGFloat(col) * 13 + (row % 2 == 0 ? 0 : 6.5), y: notchRect.maxY - 20 + CGFloat(row) * 11.5)
                let dx = max(0, abs(p.x - center.x) - notchRect.width / 2), dy = max(0, p.y - notchRect.maxY)
                let d = Double(hypot(dx, dy))
                guard d < 400 else { continue }
                let wave = 7.5 * exp(-Foundation.pow((d - front) / 48, 2)) * (1 - d / 420)
                add(p, CGFloat(max(wave, 7 * stay * (1 - d / 120))))
            } }
        }
        c.fill(shadow, with: .color(Self.line)); c.fill(dots, with: .color(ink.hot)); c.fill(bright, with: .color(ink.core))
    }

    private func brush(_ c: inout GraphicsContext, _ head: Double, _ after: Double, _ t: Double) {
        let fade = 1 - ramp(after, 0.9, 1.9)
        c.opacity *= fade
        let b = min(1, head)
        // Pressure varies along the stroke and the bristles split toward the end.
        func pressure(_ f: Double) -> CGFloat {
            let lift = min(1, (b - f) / 0.03), press = 0.35 + 0.65 * sin(.pi * min(1, f * 0.75 + 0.18))
            return CGFloat((25 * press + 2.2 * sin(f * 47) + 1.3 * sin(f * 171)) * sqrt(max(0, lift)))
        }
        let stroke = bank(0, b) { f, _ in pressure(f) }
        c.stroke(stroke, with: .color(Self.chalk), style: StrokeStyle(lineWidth: 6, lineJoin: .round))
        var tint = Path(), blots = Path()
        if after > 0 {
            let size = CGFloat(pop(after / 0.22))
            blots.addPath(crown { s in CGFloat(9 + 7 * sin(s * 23) + 34 * Foundation.pow(tongues(s * 17 + 0.3, 3), 1.7)) * size })
            for i in 0..<44 {
                let s = random(i, 1), r = rim(s), d = (24 + 120 * CGFloat(Foundation.pow(random(i, 2), 1.6))) * size
                let p = CGPoint(x: r.p.x + r.out.dx * d, y: r.p.y + r.out.dy * d)
                let drop = circle(p, CGFloat(1.5 + 9 * Foundation.pow(random(i, 3), 3)) * min(1, size))
                blots.addPath(drop)
                if i % 4 == 0 { tint.addPath(drop) }
            }
            c.stroke(blots, with: .color(Self.chalk), style: StrokeStyle(lineWidth: 6, lineJoin: .round))
        }
        c.fill(stroke, with: .color(Self.line)); c.fill(blots, with: .color(Self.line)); c.fill(tint, with: .color(ink.glow))
        // Dry bristle marks, some in the picked color.
        for i in 0..<16 {
            let a = random(i, 8) * 0.8, off = CGFloat(3 + 16 * random(i, 9)), end = min(b, a + 0.10 + 0.2 * random(i, 10))
            guard end > a else { continue }
            let n = 20
            c.stroke(Path { p in for k in 0...n { let q = route.point(a + (end - a) * Double(k) / Double(n), off: off); k == 0 ? p.move(to: q) : p.addLine(to: q) } },
                     with: .color(i % 2 == 0 ? Self.chalk.opacity(0.8) : ink.glow), lineWidth: i % 2 == 0 ? 0.9 : 1.6)
        }
    }

    // MARK: anime

    private func flame(_ c: inout GraphicsContext, _ head: Double, _ after: Double, _ step: Double) {
        if head - 0.34 < 1 {
            cel(&c, { k, g in bank(head - 0.34, head, grow: g, lean: 0.00085) { f, u in
                let body = Foundation.pow(u, 0.8) * sqrt(max(0, 1 - Foundation.pow(max(0, u - 0.93) / 0.07, 2)))
                return CGFloat(body * (12 + 58 * licks(f * 17 + step * 3, 2))) * k
            } })
        }
        embers(&c, head, step)
        guard after > 0 else { return }
        let size = pop(after / 0.3) * (1 - 0.45 * ramp(after, 0.8, 2.0))
        cel(&c, { k, g in crown(grow: g, lean: 0.55) { s in
            let flow = s < 0.5 ? s : 1 - s         // both halves lick outward
            let flicker = 0.75 + 0.25 * sin(step * 17 + s * 9)
            return CGFloat((14 + 86 * licks(flow * 11 - step * 2.6 + (s < 0.5 ? 0 : 40), 4) * flicker) * size) * k
        } })
    }

    private func embers(_ c: inout GraphicsContext, _ head: Double, _ step: Double) {
        for i in 0..<26 {
            let f = random(i, 11), d = head - f
            guard d > 0, d < 0.42 else { continue }
            let p = route.point(f, off: CGFloat(26 + d * 170 * (0.4 + random(i, 12)))), r = CGFloat((1 - d / 0.42) * (2.5 + 5 * random(i, 13)))
            let drop = Path(ellipseIn: CGRect(x: p.x - r * 0.7, y: p.y - r - CGFloat(d * 60), width: r * 1.4, height: r * 2))
            c.stroke(drop, with: .color(Self.line), lineWidth: 3); c.fill(drop, with: .color(ink.hot))
        }
    }

    private func splash(_ c: inout GraphicsContext, _ head: Double, _ after: Double, _ step: Double) {
        if head - 0.42 < 1 {
            cel(&c, { k, g in bank(head - 0.42, head, grow: g) { f, u in
                let body: Double = min(1, u * 2.2) * sqrt(max(0, 1 - Foundation.pow(max(0, u - 0.95) / 0.05, 2)))
                let crest: Double = 12 * Foundation.pow(max(0, u - 0.7) / 0.3, 2)
                let chop: Double = 5 * sin(f * 60 - step * 20) + 3 * sin(f * 141 + step * 13)
                return CGFloat(body * (15 + crest + chop)) * k
            } })
        }
        // Drops flung off the stream, then off the notch.
        var drops: [(CGPoint, CGFloat, Double)] = []
        for i in 0..<22 {
            let f = random(i, 1), d = head - f
            guard d > 0, d < 0.3 else { continue }
            drops.append((route.point(f, off: CGFloat(22 + 150 * d * (0.5 + random(i, 2)))), CGFloat((1 - d / 0.3) * (2 + 4 * random(i, 3))), 0))
        }
        if after > 0 {
            let rise = after < 0.22 ? pop(after / 0.22) : max(0, 1 - ramp(after, 0.22, 1.0))
            if rise > 0.01 || after < 1 {
                cel(&c, { k, g in crown(grow: g) { s in
                    let x = s * 9 + 0.35 * sin(s * 19), i = floor(x), p = x - i
                    // Thin fingers on a thick wave.
                    let finger = 0.8 * Foundation.pow(sin(.pi * p), 5) * (0.35 + 0.65 * random(Int(i), 5)) + 0.26 * sin(.pi * p)
                    return CGFloat(8 * (1 - ramp(after, 0.8, 1.3)) + 104 * finger * rise) * k
                } })
            }
            for i in 0..<40 {
                let r = rim(0.12 + 0.76 * random(i, 6)), v = 60 + 640 * random(i, 7), age = after - 0.05 * random(i, 8)
                guard age > 0, age < 1.25 else { continue }
                let p = CGPoint(x: r.p.x + r.out.dx * CGFloat(v * age * (1 - 0.3 * age)) * 1.25, y: r.p.y + r.out.dy * CGFloat(v * age * 0.55) + CGFloat(420 * age * age))
                drops.append((p, CGFloat((1 - ramp(age, 0.7, 1.25)) * (3 + 6 * random(i, 9))), Double(atan2(r.out.dx * 1.25, 1 + CGFloat(age) * 2))))
            }
        }
        for (p, r, lean) in drops where r > 0.6 {
            // A teardrop pointing back where it came from.
            let drop = Path { q in
                q.move(to: CGPoint(x: 0, y: -r * 2.3))
                q.addQuadCurve(to: CGPoint(x: r, y: 0), control: CGPoint(x: r * 0.4, y: -r))
                q.addArc(center: .zero, radius: r, startAngle: .zero, endAngle: .degrees(180), clockwise: false)
                q.addQuadCurve(to: CGPoint(x: 0, y: -r * 2.3), control: CGPoint(x: -r * 0.4, y: -r))
            }.applying(CGAffineTransform(translationX: p.x, y: p.y).rotated(by: -lean))
            c.stroke(drop, with: .color(Self.line), style: StrokeStyle(lineWidth: 3.5, lineJoin: .round))
            c.fill(drop, with: .color(ink.hot))
            c.fill(circle(CGPoint(x: p.x - r * 0.3, y: p.y - r * 0.1), r * 0.35), with: .color(ink.core))
        }
    }

    private func slash(_ c: inout GraphicsContext, _ head: Double, _ after: Double) {
        if head - 0.4 < 1 {
            cel(&c, { k, g in bank(head - 0.4, head, grow: g) { _, u in CGFloat(12 * Foundation.pow(u, 2) * (1 - Foundation.pow(max(0, u - 0.9) / 0.1, 2))) * k } }, outline: 2)
        }
        let x = center.x, y = center.y, w = notchRect.width / 2 + 90
        // start, end, how far the blade bows, width, delay
        let cuts: [(CGPoint, CGPoint, CGFloat, CGFloat, Double)] = [
            (CGPoint(x: x - side * w, y: y + 12), CGPoint(x: x + side * (w + 30), y: y + 66), 92, 50, 0),
            (CGPoint(x: x + side * w, y: y + 22), CGPoint(x: x - side * (w + 10), y: y + 118), 70, 40, 0.20),
            (CGPoint(x: x - side * w * 0.55, y: y + 4), CGPoint(x: x + side * w * 0.5, y: y + 196), -58, 54, 0.42),
        ]
        for (from, to, bow, thick, delay) in cuts {
            let age = after - delay
            guard age > 0, age < 0.85 else { continue }
            let tip = 1 - Foundation.pow(1 - clamp(age / 0.16), 3), tail = Foundation.pow(clamp((age - 0.12) / 0.7), 1.4)
            guard tip > tail else { continue }
            let dx = to.x - from.x, dy = to.y - from.y, l = hypot(dx, dy), nx = -dy / l * side, ny = dx / l * side
            func blade(_ k: CGFloat, _ g: CGFloat) -> Path {
                Path { p in
                    let n = 40
                    func at(_ u: Double, _ o: CGFloat) -> CGPoint {
                        let b = bow * CGFloat(4 * u * (1 - u)) + o
                        return CGPoint(x: from.x + dx * CGFloat(u) + nx * b, y: from.y + dy * CGFloat(u) + ny * b)
                    }
                    for i in 0...n { let u = tail + (tip - tail) * Double(i) / Double(n); let q = at(u, 0); i == 0 ? p.move(to: q) : p.addLine(to: q) }
                    for i in stride(from: n, through: 0, by: -1) {
                        let v = Double(i) / Double(n), u = tail + (tip - tail) * v
                        p.addLine(to: at(u, -thick * k * CGFloat(sin(.pi * Foundation.pow(v, 1.5)) * (1 - tail))))
                    }
                    p.closeSubpath()
                }
            }
            cel(&c, blade)
            // Chips fly off the end of the cut.
            for i in 0..<8 {
                let a = atan2(dy, dx) + CGFloat(random(i, 3) - 0.5) * 1.5, d = CGFloat(age * (240 + 260 * random(i, 4))), r = CGFloat((1 - age / 0.85) * (4 + 7 * random(i, 5)))
                let p = CGPoint(x: to.x + cos(a) * d, y: to.y + sin(a) * d)
                let chip = star(p, r, thin: 0.3, turn: Double(i))
                c.stroke(chip, with: .color(Self.line), lineWidth: 3); c.fill(chip, with: .color(ink.core))
            }
        }
    }

    private func aura(_ c: inout GraphicsContext, _ head: Double, _ after: Double, _ step: Double) {
        let frame = Int(step * 12)
        if head - 0.2 < 1 {
            cel(&c, { k, g in bank(head - 0.2, head, grow: g) { f, u in
                CGFloat(u * (8 + 34 * tongues(f * 60, frame % 4))) * k * CGFloat(sqrt(max(0, 1 - Foundation.pow(max(0, u - 0.94) / 0.06, 2)))) } })
        }
        guard after > 0 else { return }
        // A surge, then a steady flicker of long spikes.
        let size = pop(after / 0.25) * (0.75 + 0.45 * exp(-after * 4) + 0.3 * exp(-Foundation.pow((after - 0.9) / 0.16, 2)))
        cel(&c, { k, g in crown(grow: g) { s in
            CGFloat((16 + 88 * tongues(s * 21 + 0.5, 20 + frame % 5) * (0.55 + 0.45 * sin(.pi * s))) * size) * k } }, outline: 3)
        // Energy gathers: short streaks and pebbles pulled up toward the notch.
        for i in 0..<34 {
            let cycle = (after * (0.9 + 0.7 * random(i, 1)) + random(i, 2)).truncatingRemainder(dividingBy: 1)
            let x = center.x + CGFloat(random(i, 3) - 0.5) * (notchRect.width + 260), y = center.y + CGFloat(300 - 230 * cycle)
            let show = CGFloat(sin(.pi * cycle)) * CGFloat(1 - ramp(after, 1.4, 2.1))
            if i % 3 == 0 {
                let r = (3 + 4 * CGFloat(random(i, 4))) * show
                let stone = Path(CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)).applying(CGAffineTransform(translationX: x, y: y).rotated(by: cycle * 3 + Double(i)))
                c.stroke(stone, with: .color(Self.line), style: StrokeStyle(lineWidth: 3, lineJoin: .round)); c.fill(stone, with: .color(ink.hot))
            } else {
                let h = (16 + 40 * CGFloat(random(i, 5))) * show, w = 2.2 * show
                let ray = Path { p in p.move(to: CGPoint(x: x, y: y - h)); p.addLine(to: CGPoint(x: x + w, y: y)); p.addLine(to: CGPoint(x: x, y: y + h * 0.4)); p.addLine(to: CGPoint(x: x - w, y: y)); p.closeSubpath() }
                c.stroke(ray, with: .color(Self.line), lineWidth: 2.5); c.fill(ray, with: .color(ink.core))
            }
        }
    }

    private func petals(_ c: inout GraphicsContext, _ t: Double) {
        for i in 0..<64 {
            let late = random(i, 1) * 0.38, own = t / hit - late * 1.1, f = Self.travel(own)
            guard own > 0 else { continue }
            let turn = t * (2.5 + 3 * random(i, 2)) * (i % 2 == 0 ? 1 : -1) + Double(i)
            var p: CGPoint, show = min(1, own * 8)
            if f < 1 {
                p = route.point(f, off: CGFloat(12 + 34 * random(i, 3) + 14 * sin(f * 17 + Double(i))))
            } else {
                // Blown across the notch, then drifting down.
                let age = t - hit * (1 + late * 1.1), blow = 1 - exp(-age * 2.4)
                let start = route.point(1, off: CGFloat(12 + 34 * random(i, 3) + 14 * sin(17 + Double(i))))
                p = CGPoint(x: start.x + side * CGFloat(blow * (30 + (Double(notchRect.width) + 170) * random(i, 4))) + CGFloat(16 * sin(age * 3 + Double(i)) * blow),
                            y: start.y + CGFloat(blow * (18 + 50 * random(i, 5)) + 62 * age * (0.5 + random(i, 6)) * blow))
                show *= 1 - ramp(age, 1.2, 2.1)
            }
            let r = CGFloat(6 + 7 * random(i, 7)) * CGFloat(show), flip = CGFloat(0.35 + 0.65 * abs(cos(turn * 0.8)))
            guard r > 0.8 else { continue }
            let place = CGAffineTransform(translationX: p.x, y: p.y).rotated(by: turn).scaledBy(x: flip, y: 1)
            let petal = Path { q in
                q.move(to: CGPoint(x: 0, y: r))
                q.addCurve(to: CGPoint(x: r * 0.35, y: -r), control1: CGPoint(x: r * 1.1, y: r * 0.3), control2: CGPoint(x: r * 0.95, y: -r * 0.7))
                q.addLine(to: CGPoint(x: 0, y: -r * 0.68))
                q.addLine(to: CGPoint(x: -r * 0.35, y: -r))
                q.addCurve(to: CGPoint(x: 0, y: r), control1: CGPoint(x: -r * 0.95, y: -r * 0.7), control2: CGPoint(x: -r * 1.1, y: r * 0.3))
            }
            let shape = petal.applying(place)
            c.stroke(shape, with: .color(Self.line), style: StrokeStyle(lineWidth: 2.4, lineJoin: .round))
            c.fill(shape, with: .color(i % 3 == 0 ? ink.core : ink.hot))
            c.stroke(Path { q in q.move(to: CGPoint(x: 0, y: r * 0.8)); q.addLine(to: CGPoint(x: 0, y: -r * 0.2)) }.applying(place), with: .color(ink.glow), lineWidth: 1.2)
        }
    }

    private func magical(_ c: inout GraphicsContext, _ head: Double, _ after: Double, _ t: Double) {
        // A ribbon that turns over as it flies.
        let a = max(0, head - 0.4), b = min(1, head)
        if b > a {
            let n = 90
            func edge(_ u: Double, _ s: Double) -> CGPoint {
                let f = a + (b - a) * u, thin = min(1, u * 3) * min(1, (1 - u) * 12)
                return route.point(f, off: 24 + CGFloat(13 * sin(f * 40 - t * 4) + s * 7 * thin * cos(f * 40 - t * 4 + 0.6)))
            }
            let ribbon = Path { p in
                for k in 0...n { let q = edge(Double(k) / Double(n), 1); k == 0 ? p.move(to: q) : p.addLine(to: q) }
                for k in stride(from: n, through: 0, by: -1) { p.addLine(to: edge(Double(k) / Double(n), -1)) }
                p.closeSubpath()
            }
            c.stroke(ribbon, with: .color(Self.line), style: StrokeStyle(lineWidth: 4, lineJoin: .round))
            c.fill(ribbon, with: .color(ink.hot)); c.stroke(ribbon, with: .color(ink.core), lineWidth: 1.4)
        }
        func gem(_ i: Int, _ p: CGPoint, _ r: CGFloat, _ turn: Double) {
            guard r > 0.8 else { return }
            let shape: Path
            switch i % 4 {
            case 0:
                // A heart.
                shape = Path { q in
                    q.move(to: CGPoint(x: 0, y: r))
                    q.addCurve(to: CGPoint(x: 0, y: -r * 0.45), control1: CGPoint(x: -r * 1.7, y: -r * 0.2), control2: CGPoint(x: -r * 0.8, y: -r * 1.4))
                    q.addCurve(to: CGPoint(x: 0, y: r), control1: CGPoint(x: r * 0.8, y: -r * 1.4), control2: CGPoint(x: r * 1.7, y: -r * 0.2))
                }.applying(CGAffineTransform(translationX: p.x, y: p.y).rotated(by: sin(turn) * 0.35))
            case 1:
                shape = Path { q in
                    for k in 0..<10 {
                        let an = Double(k) * .pi / 5 + turn * 0.4, d = k % 2 == 0 ? r * 1.2 : r * 0.55
                        let v = CGPoint(x: p.x + d * CGFloat(sin(an)), y: p.y - d * CGFloat(cos(an)))
                        k == 0 ? q.move(to: v) : q.addLine(to: v)
                    }
                    q.closeSubpath()
                }
            default: shape = star(p, r * 1.9, thin: 0.2)
            }
            c.stroke(shape, with: .color(Self.line), style: StrokeStyle(lineWidth: 3.6, lineJoin: .round))
            c.fill(shape, with: .color(i % 4 < 2 ? ink.hot : ink.core))
        }
        for i in 0..<30 {
            let f = (Double(i) + 0.5) / 30, d = head - f
            guard d > 0, d < 0.55 else { continue }
            gem(i, route.point(f, off: CGFloat(14 + 46 * random(i, 1) + 40 * d)), CGFloat(sin(.pi * Foundation.pow(d / 0.55, 0.6)) * (4 + 6 * random(i, 2))), t * 3 + Double(i))
        }
        guard after > 0 else { return }
        // Two rings open up, with charms riding on the outer one.
        let open = 1 - Foundation.pow(1 - clamp(after / 0.7), 3), fade = 1 - ramp(after, 1.1, 2.0)
        let mid = CGPoint(x: center.x, y: center.y - 6), rx = CGFloat(open) * (notchRect.width / 2 + 74), ry = CGFloat(open) * 116
        for (k, w) in [(CGFloat(1), 3.0), (0.86, 1.4)] {
            let ring = Path(ellipseIn: CGRect(x: mid.x - rx * k, y: mid.y - ry * k, width: rx * 2 * k, height: ry * 2 * k))
            c.stroke(ring, with: .color(Self.line.opacity(fade)), lineWidth: w + 3); c.stroke(ring, with: .color(ink.hot.opacity(fade)), lineWidth: w)
        }
        for i in 0..<16 {
            let an = Double(i) / 16 * 2 * .pi + after * 0.9, p = CGPoint(x: mid.x + rx * CGFloat(cos(an)), y: mid.y + ry * CGFloat(sin(an)))
            gem(i, p, CGFloat(pop((after - 0.02 * Double(i % 8)) / 0.35) * fade) * (i % 2 == 0 ? 11 : 7), after * 3 + Double(i))
        }
        // The big glint under the notch.
        let flash = CGFloat(pop(after / 0.3) * (1 - ramp(after, 0.5, 1.2)))
        if flash > 0.02 {
            let p = CGPoint(x: center.x, y: center.y + 30)
            for (r, color) in [(CGFloat(70), ink.hot), (52, ink.core)] { c.fill(star(p, r * flash, thin: 0.1, turn: 0), with: .color(color)) }
        }
    }
}

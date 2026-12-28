import AppKit
import AVFoundation
import IOKit
import IOKit.ps
import SwiftUI

// Plugging in the charger: a small bright line glides along the screen edge from the corner
// nearest the charging port to the notch, which lights up and glows.

// MARK: - Which side is the charger on?

enum ChargePort {
    /// True when the port that is supplying power is on the right edge of the MacBook.
    /// MagSafe and USB-C ports 1 and 2 are on the left; higher port numbers are on the right.
    static func isOnRight() -> Bool {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOPortFeaturePowerSource"), &iter) == KERN_SUCCESS else { return false }
        defer { IOObjectRelease(iter) }
        while case let service = IOIteratorNext(iter), service != 0 {
            defer { IOObjectRelease(service) }
            guard property(service, "WinningPowerSourceOption") != nil,
                  let name = property(service, "Description") as? String else { continue }
            return isRight(portDescription: name)
        }
        return false
    }

    /// "Port-USB-C@4/Power In/USB-PD" -> right side.
    static func isRight(portDescription: String) -> Bool {
        let port = portDescription.prefix { $0 != "/" }
        guard port.contains("USB-C"), let n = port.split(separator: "@").last.flatMap({ Int($0) }) else { return false }
        return n >= 3
    }

    private static func property(_ service: io_service_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
}

/// Calls back the moment the Mac switches between charger and battery.
final class PowerWatcher {
    var onChange: (() -> Void)?
    private var source: CFRunLoopSource?

    func start() {
        let me = Unmanaged.passUnretained(self).toOpaque()
        source = IOPSCreateLimitedPowerNotification({ ctx in
            guard let ctx else { return }
            Unmanaged<PowerWatcher>.fromOpaque(ctx).takeUnretainedValue().onChange?()
        }, me)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
    }

    deinit { if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) } }
}

// MARK: - Overlay window

/// Click-through window over the whole notch screen that exists only while the effect plays.
final class ChargeEffectController {
    private var window: NSPanel?
    private var end: DispatchWorkItem?
    private var sound: AVAudioPlayer?

    /// The sound is timed for the normal speed, where the light lands at 0.95 s: start it later or
    /// further in when the light is slower or faster, so the two still land together.
    @discardableResult
    private func startSound(_ look: ChargeLook) -> Bool {
        guard let sound else { return false }
        let shift = look.hit - ChargeLook.Speed.normal.hit
        if shift < 0 { sound.currentTime = -shift; return sound.play() }
        return sound.play(atTime: sound.deviceCurrentTime + shift)
    }

    /// Just the sound, for trying them out in the settings.
    func audition(_ look: ChargeLook) {
        sound = ChargeSounds.player(look)
        sound?.play()
    }

    func play(on screen: NSScreen, notch: NotchGeometry, below level: NSWindow.Level, fromRight: Bool,
              look: ChargeLook, plain: Bool = false, light: Bool = true, withSound: Bool = true) {
        stop()
        sound = withSound ? ChargeSounds.player(look) : nil   // before the window, so light and sound start together
        guard light else { sound?.play(); return }
        let w = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.hidesOnDeactivate = false
        w.isReleasedWhenClosed = false
        w.animationBehavior = .none
        w.level = NSWindow.Level(rawValue: level.rawValue - 1)   // the notch itself stays on top
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        w.contentView = NSHostingView(rootView: ChargeEffectView(start: Date(), notch: notch, fromRight: fromRight, look: look, calm: calm, plain: plain))
        w.setFrame(screen.frame, display: true)
        w.orderFrontRegardless()
        window = w
        if sound != nil { Log.write("charger effect: sound \(startSound(look) ? "playing" : "failed")") }
        let work = DispatchWorkItem { [weak self] in self?.stop() }
        end = work
        DispatchQueue.main.asyncAfter(deadline: .now() + look.duration + 0.1, execute: work)
    }

    func stop() {
        end?.cancel()
        window?.orderOut(nil)
        window?.contentView = nil
        window = nil
    }
}

struct ChargeEffectView: View {
    let start: Date
    let notch: NotchGeometry
    let fromRight: Bool
    let look: ChargeLook
    let calm: Bool
    var plain = false

    var body: some View {
        GeometryReader { geo in
            let scene = ChargeScene(size: geo.size, notch: notch, fromRight: fromRight, look: look, calm: calm, plain: plain)
            TimelineView(.animation(minimumInterval: 1.0 / 60)) { tl in
                Canvas { c, _ in scene.draw(&c, t: tl.date.timeIntervalSince(start)) }
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

// MARK: - Drawing

func clamp(_ x: Double) -> Double { min(1, max(0, x)) }
/// 0 -> 1 as t goes from a to b, with soft ends.
func ramp(_ t: Double, _ a: Double, _ b: Double) -> Double {
    let x = clamp((t - a) / (b - a)); return x * x * (3 - 2 * x)
}
/// The whole effect as a function of time. Geometry is worked out once; `draw` only lights it up.
struct ChargeScene {
    static let beats = [0.0, 0.8]      // swells of the island's glow, seconds after the hit

    let size: CGSize
    let look: ChargeLook
    let hit: Double            // when the line reaches the notch
    let duration: Double
    var ink: ChargeLook.Ink
    let calm: Bool
    /// Only the bare notch is showing, so the glow hugs that instead of the wider island.
    let plain: Bool
    let notchRect: CGRect
    private let edge: Path             // port -> notch
    private let farEdge: Path          // the same on the other side of the screen
    let route: Route           // points along `edge`, for things that sit on it

    init(size: CGSize, notch: NotchGeometry, fromRight: Bool, look: ChargeLook, calm: Bool, plain: Bool = false) {
        self.size = size
        self.look = look
        hit = look.hit
        duration = look.duration
        ink = look.ink(at: 0)
        self.calm = calm
        self.plain = plain
        let W = size.width, H = size.height
        let nw = plain ? notch.width : notch.collapsedWidth, flare = plain ? 0 : Metrics.flare
        let rect = CGRect(x: W / 2 - nw / 2 - flare, y: 0, width: nw + 2 * flare, height: notch.height)
        notchRect = rect

        // Up the side of the screen, round the corner, along the top to the notch.
        let inset: CGFloat = 3, r: CGFloat = 24
        func side(_ right: Bool) -> Path {
            func x(_ v: CGFloat) -> CGFloat { right ? W - v : v }
            return Path { p in
                p.move(to: CGPoint(x: x(inset), y: H))
                p.addLine(to: CGPoint(x: x(inset), y: inset + r))
                p.addQuadCurve(to: CGPoint(x: x(inset + r), y: inset), control: CGPoint(x: x(inset), y: inset))
                p.addLine(to: CGPoint(x: x(rect.minX + 6), y: inset))
            }
        }
        edge = side(fromRight)
        farEdge = side(!fromRight)
        route = Route(width: W, height: H, end: rect.minX + 6, inset: inset, radius: r, right: fromRight)
    }

    /// The edge again, as positions: 0 at the port, 1 at the notch.
    struct Route {
        let width, height, end, inset, radius: CGFloat
        let right: Bool

        /// The point at `f`, moved `off` points in from the edge of the screen.
        func point(_ f: Double, off: CGFloat = 0) -> CGPoint {
            let up = height - inset - radius, bend = radius * 1.62, across = end - inset - radius
            let d = CGFloat(clamp(f)) * (up + bend + across)
            var p: CGPoint, inward: CGVector
            if d < up {
                p = CGPoint(x: inset, y: height - d); inward = CGVector(dx: 1, dy: 0)
            } else if d < up + bend {
                let u = (d - up) / bend, v = 1 - u
                p = CGPoint(x: inset + radius * u * u, y: inset + radius * v * v)
                let l = max(0.001, hypot(u, v)); inward = CGVector(dx: v / l, dy: u / l)
            } else {
                p = CGPoint(x: inset + radius + d - up - bend, y: inset); inward = CGVector(dx: 0, dy: 1)
            }
            p.x += inward.dx * off; p.y += inward.dy * off
            return CGPoint(x: right ? width - p.x : p.x, y: p.y)
        }
    }

    func draw(_ c: inout GraphicsContext, t: Double) {
        var lit = self
        lit.ink = look.ink(at: t)          // changes over time for the rainbow
        lit.paint(&c, t: t)
    }

    private func paint(_ c: inout GraphicsContext, t: Double) {
        guard t >= 0, t < duration else { return }
        let after = calm ? t : t - hit
        let out = 1 - ramp(t, duration - 1.0, duration)

        // Dim the desktop a little so the light reads on white windows too.
        let dim = 0.22 * ramp(t, 0, 0.5) * out * (calm ? 0.5 : 1)
        c.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(hex: "#0b0618").opacity(dim)))

        c.blendMode = .screen   // additive blending would darken white windows underneath
        // Everything is drawn blurred first (wide, then tight) and crisp on top: that is the glow.
        for (radius, grow) in [(28.0, 10.0), (9.0, 4.0), (0.0, 1.0)] {
            var pass = c
            if radius > 0 { pass.addFilter(.blur(radius: radius)) }
            pass.drawLayer { layer in
                layer.blendMode = .screen
                if !calm { drawLine(&layer, t: t, out: out, grow: grow) }
                drawIsland(&layer, after: after, t: t, out: out, grow: grow)
            }
        }
        if look.style.isDrawn, !calm {
            c.blendMode = .normal
            c.drawLayer { layer in
                layer.opacity = out
                drawArt(&layer, t: t)
            }
        }
    }

    /// `grow` 1 is the crisp pass (violet with a white-hot core); above 1 is the bloom.
    private func light(_ c: inout GraphicsContext, _ path: Path, width: CGFloat, power: Double, grow: Double, cap: CGLineCap = .round) {
        guard power > 0.01 else { return }
        func s(_ w: CGFloat) -> StrokeStyle { StrokeStyle(lineWidth: w, lineCap: cap, lineJoin: .round) }
        if grow > 1 {
            c.stroke(path, with: .color((grow > 6 ? ink.glow : ink.hot).opacity(min(1, power))), style: s(width * grow))
        } else {
            c.stroke(path, with: .color(ink.hot.opacity(min(1, 0.8 * power))), style: s(width * 2.2))
            c.stroke(path, with: .color(ink.core.opacity(min(1, power))), style: s(width))
        }
    }

    private func orb(_ c: inout GraphicsContext, at p: CGPoint, radius: CGFloat, power: Double, squash: CGFloat = 1) {
        guard power > 0.01 else { return }
        let g = Gradient(stops: [
            .init(color: ink.core.opacity(min(1, power)), location: 0),
            .init(color: ink.hot.opacity(min(1, 0.65 * power)), location: 0.16),
            .init(color: ink.glow.opacity(min(1, 0.3 * power)), location: 0.45),
            .init(color: ink.glow.opacity(0), location: 1),
        ])
        var layer = c
        layer.translateBy(x: p.x, y: p.y)
        layer.scaleBy(x: 1, y: squash)
        layer.fill(Path(ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2)),
                   with: .radialGradient(g, center: .zero, startRadius: 0, endRadius: radius))
    }

    // MARK: the line

    private func drawLine(_ c: inout GraphicsContext, t: Double, out: Double, grow: Double) {
        let x = t / hit
        switch look.style {
        case .dot: glide(&c, x, tail: 0.20, grow: grow)
        case .comet: glide(&c, x, tail: 0.55, width: 1.9, grow: grow)
        case .train:
            for k in 0..<3 { glide(&c, x - 0.16 * Double(k), tail: 0.09, grow: grow) }
        case .trail:
            // The edge stays lit behind the dot and fades out with the island.
            let fade = out * (1 - 0.6 * ramp(t, hit, hit + 0.8))
            light(&c, edge.trimmedPath(from: 0, to: min(1, Self.travel(x))), width: 1.8, power: 0.75 * fade, grow: grow, cap: .butt)
            glide(&c, x, tail: 0.20, grow: grow)
        case .twin:
            glide(&c, x, tail: 0.20, grow: grow)
            glide(&c, x, tail: 0.20, grow: grow, along: farEdge)
        case .dashes: dashes(&c, x, grow: grow)
        case .stardust:
            glide(&c, x, tail: 0.10, grow: grow)
            dust(&c, t: t, grow: grow)
        case .twist: twist(&c, x, t: t, grow: grow)
        case .ripple:
            glide(&c, x, tail: 0.20, grow: grow)
            ripples(&c, after: t - hit, grow: grow)
        case .orbit:
            glide(&c, x, tail: 0.20, grow: grow)
            orbit(&c, after: t - hit, out: out, grow: grow)
        case .pixels: pixels(&c, x, grow: grow)
        case .breathe, .brush: break
        default: if grow > 1 { glide(&c, x, tail: 0.16, grow: grow) }     // just the glow under the drawing
        }
    }

    /// Seven short dashes, the front one brightest.
    private func dashes(_ c: inout GraphicsContext, _ x: Double, grow: Double) {
        let head = Self.travel(x)
        for k in 0..<7 {
            let front = head - Double(k) * 0.052
            guard front > 0, front - 0.028 < 1 else { continue }
            light(&c, edge.trimmedPath(from: max(0, front - 0.028), to: min(1, front)), width: 2.6, power: 1 - Double(k) * 0.13, grow: grow)
        }
    }

    /// Specks let go as the dot passes: they drift in from the edge, twinkle and go out.
    private func dust(_ c: inout GraphicsContext, t: Double, grow: Double) {
        let count = 80, life = 1.4
        for i in 0..<count {
            func random(_ salt: Double) -> Double { let v = sin(Double(i) * 127.1 + salt * 311.7) * 43758.5453; return v - floor(v) }
            let f = (Double(i) + random(1)) / Double(count)
            // When the dot was here: `travel`, backwards.
            var lo = 0.0, hi = 1.0
            for _ in 0..<12 { let m = (lo + hi) / 2; if Self.travel(m) < f { lo = m } else { hi = m } }
            let age = t - lo * hit
            guard age > 0, age < life else { continue }
            let drift = 1 - pow(1 - age / life, 2)
            var p = route.point(f, off: 2 + CGFloat(drift * (10 + 60 * random(2))))
            p.y += CGFloat(age * age * 9)
            let twinkle = 0.7 + 0.3 * sin(age * 13 + random(3) * 6.3)
            let power = ramp(age, 0, 0.08) * (1 - ramp(age, life * 0.35, life)) * twinkle
            let r = CGFloat(1.3 + 1.9 * random(4)) * CGFloat(grow > 1 ? 1 + grow * 0.22 : 1)
            var speck = Path()
            if grow == 1, i % 4 == 0 {
                // Some are tiny four-pointed stars.
                let s = r * 3
                speck.move(to: CGPoint(x: p.x, y: p.y - s))
                for q in [CGPoint(x: p.x + s, y: p.y), CGPoint(x: p.x, y: p.y + s), CGPoint(x: p.x - s, y: p.y), CGPoint(x: p.x, y: p.y - s)] {
                    speck.addQuadCurve(to: q, control: p)
                }
            } else {
                speck.addEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
            }
            c.fill(speck, with: .color((grow > 1 ? ink.hot : ink.core).opacity(power)))
        }
    }

    /// Two thin strands winding around each other along the edge.
    private func twist(_ c: inout GraphicsContext, _ x: Double, t: Double, grow: Double) {
        let head = Self.travel(x), tail = 0.34, layers = 10
        guard head > 0, head - tail < 1 else { return }
        for strand in [0.0, Double.pi] {
            func at(_ f: Double) -> CGPoint {
                let close = min(1, (1 - f) / 0.06)          // the strands join at the notch
                return route.point(f, off: 7 + CGFloat(6 * sin(f * 62 - t * 5 + strand) * max(0, close)))
            }
            for i in 0..<layers {
                let g = Double(i) / Double(layers), a = max(0, head - tail * (1 - g)), b = min(1, head)
                guard a < b else { continue }
                let n = max(2, Int((b - a) * 260))
                let path = Path { p in
                    p.move(to: at(a))
                    for k in 1...n { p.addLine(to: at(a + (b - a) * Double(k) / Double(n))) }
                }
                light(&c, path, width: 1.1 + 0.9 * CGFloat(g), power: 0.08 + 0.16 * g, grow: grow, cap: .butt)
            }
            if grow == 1, head <= 1 { orb(&c, at: at(head), radius: 26, power: 0.7) }
        }
    }

    /// Rings in the shape of the notch, spreading out and fading.
    private func ripples(_ c: inout GraphicsContext, after: Double, grow: Double) {
        for k in 0..<3 {
            let age = after - Double(k) * 0.26
            guard age > 0, age < 1.3 else { continue }
            let spread = CGFloat(150 * (1 - pow(1 - age / 1.3, 2.2)))
            let r = notchRect.insetBy(dx: -spread, dy: 0)
            let ring = Path(roundedRect: CGRect(x: r.minX, y: -60, width: r.width, height: 60 + notchRect.height + spread), cornerRadius: 14 + spread * 0.7)
            light(&c, ring, width: 1.8, power: (0.75 - 0.15 * Double(k)) * pow(1 - age / 1.3, 1.5), grow: grow)
        }
    }

    private static let turn = 0.85

    /// The dot sweeps around the notch and back before it settles.
    private func orbit(_ c: inout GraphicsContext, after: Double, out: Double, grow: Double) {
        let turn = Self.turn, turns = 2.0
        guard after > 0, after < turn * turns else { return }
        let r = notchRect.insetBy(dx: plain ? -3 : Metrics.flare - 3, dy: 0), h = notchRect.height + 3, k: CGFloat = 14
        let rim = Path { p in
            p.move(to: CGPoint(x: r.minX, y: 0))
            p.addLine(to: CGPoint(x: r.minX, y: h - k))
            p.addQuadCurve(to: CGPoint(x: r.minX + k, y: h), control: CGPoint(x: r.minX, y: h))
            p.addLine(to: CGPoint(x: r.maxX - k, y: h))
            p.addQuadCurve(to: CGPoint(x: r.maxX, y: h - k), control: CGPoint(x: r.maxX, y: h))
            p.addLine(to: CGPoint(x: r.maxX, y: 0))
        }
        // Out and back; mirrored when the light came from the right.
        func place(_ a: Double) -> Double {
            let s = 0.5 - 0.5 * cos(.pi * clamp(a / turn / turns) * turns)
            return route.right ? 1 - s : s
        }
        let fade = (1 - ramp(after, turn * turns - 0.25, turn * turns)) * out, now = place(after)
        for i in 0..<14 {
            let g = Double(i) / 14, then = place(after - 0.22 * (1 - g))
            light(&c, rim.trimmedPath(from: min(now, then), to: max(now, then)), width: 1.6 + 2.6 * CGFloat(g), power: (0.06 + 0.2 * g) * fade, grow: grow, cap: .butt)
        }
        if grow == 1, let p = rim.trimmedPath(from: 0, to: max(0.001, now)).currentPoint {
            orb(&c, at: p, radius: 80, power: fade)
            c.fill(Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)), with: .color(ink.core.opacity(fade)))
        }
    }

    /// Blocks that light up one after another, dimming in steps like an old screen.
    private func pixels(_ c: inout GraphicsContext, _ x: Double, grow: Double) {
        let count = 84, side: CGFloat = 8
        let head = Int(Self.travel(x) * Double(count))
        guard head > 0 else { return }
        for k in 0..<12 {
            let i = head - k
            guard i >= 0, i < count else { continue }
            let p = route.point((Double(i) + 0.5) / Double(count), off: side / 2 - 1)
            let power = k == 0 ? 1 : [0.85, 0.6, 0.38, 0.2][min(3, k / 3)]
            let s = grow > 1 ? side + CGFloat(grow) : side
            let block = Path(CGRect(x: (p.x - s / 2).rounded(), y: (p.y - s / 2).rounded(), width: s, height: s))
            c.fill(block, with: .color((k == 0 && grow == 1 ? ink.core : grow > 6 ? ink.glow : ink.hot).opacity(power)))
        }
    }

    /// How far along the edge the dot is. It carries on past the notch so the tail slides in after it.
    static func travel(_ x: Double) -> Double {
        x < 0 ? 0 : x < 1 ? x * x * (1.6 - 0.6 * x) : 1 + (x - 1) * 1.4
    }

    /// A small bright dot with a thin tail that fades to nothing, gliding along the edge.
    private func glide(_ c: inout GraphicsContext, _ x: Double, tail: Double, width: CGFloat = 1, grow: Double, along path: Path? = nil) {
        let edge = path ?? self.edge
        let head = Self.travel(x), layers = 30
        guard head > 0, head - tail < 1 else { return }
        // Layered strokes that all end at the head: the fade builds up smoothly, with no seams.
        for i in 0..<layers {
            let g = Double(i) / Double(layers)
            let a = max(0, head - tail * (1 - g))
            guard a < 1 else { continue }
            light(&c, edge.trimmedPath(from: a, to: min(1, head)), width: (0.8 + 2.0 * CGFloat(g)) * width, power: 0.03 + 0.13 * g, grow: grow, cap: .butt)
        }
        if grow == 1, head <= 1, let p = edge.trimmedPath(from: 0, to: head).currentPoint {
            orb(&c, at: p, radius: 46 * width, power: 0.8)
            let r = 3 * width
            c.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: .color(ink.core))
        }
    }

    // MARK: the island

    private func drawIsland(_ c: inout GraphicsContext, after: Double, t: Double, out: Double, grow: Double) {
        // Without a dot to wait for, the glow comes up slowly from the start.
        let dawn = look.style == .breathe && !calm ? 0.5 * ramp(t, 0, hit) : 0
        guard after > 0 || dawn > 0 else { return }
        let beat = Self.beats.reduce(0.0) { sum, start in
            let a = after - start
            return a > 0 ? sum + ramp(a, 0, 0.12) * exp(-a * 2.6) : sum
        }
        let power = (max(dawn, 0.5 * ramp(after, 0, 0.25)) + 0.8 * beat) * out
            * (look.style == .orbit && !calm ? 0.4 + 0.6 * ramp(after, Self.turn * 1.7, Self.turn * 2.1) : 1)   // leave room for the circling dot
        if grow == 1 {
            orb(&c, at: CGPoint(x: notchRect.midX, y: notchRect.midY), radius: notchRect.width * (0.95 + 0.35 * min(1, beat)),
                power: 0.85 * power, squash: 0.5)
        }
        let outline = NotchShape(flare: plain ? 0 : Metrics.flare, bottomRadius: Metrics.collapsedRadius).path(in: notchRect)
        light(&c, outline, width: 3 + 1.5 * CGFloat(min(1, beat)), power: 1.2 * power, grow: grow)
    }
}

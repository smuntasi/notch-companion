import SwiftUI

/// Paper props drawn on the spider for the current weather: umbrella, scarf, fan, rain and snow.
/// Drawn in a canvas twice the sprite's size, centred on it, so props can stick out past the sprite.
struct WeatherAccessory: View {
    let mood: WeatherMood
    let size: CGFloat
    let mini: Bool        // mini sprite is mostly head; the full sprite has a body below
    let date: Date

    var body: some View {
        Canvas { c, _ in
            let s = size
            let o = size / 2                  // canvas origin offset (sprite sits in the middle)
            let t = date.timeIntervalSinceReferenceDate
            let line = max(1, s / 22)
            func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: o + x * s, y: o + y * s) }

            let headTop: CGFloat = mini ? 0.08 : 0.04
            let neck: CGFloat = mini ? 0.97 : 0.68

            func umbrella(wobble: Double) {
                var ctx = c
                let pivot = P(0.74, headTop + 0.2)
                ctx.translateBy(x: pivot.x, y: pivot.y)
                ctx.rotate(by: .degrees(-14 + wobble))
                ctx.translateBy(x: -pivot.x, y: -pivot.y)
                // Canopy: half ellipse with a scalloped edge.
                // Held up and to the side so it never covers the eyes.
                let cx = o + 0.66 * s, top = o + (headTop - 0.36) * s
                let w = 0.78 * s, h = 0.3 * s
                var canopy = Path()
                canopy.move(to: CGPoint(x: cx - w / 2, y: top + h))
                canopy.addQuadCurve(to: CGPoint(x: cx + w / 2, y: top + h), control: CGPoint(x: cx, y: top - h * 0.9))
                let scallops = 3
                for i in (0..<scallops).reversed() {
                    let x0 = cx - w / 2 + w * CGFloat(i + 1) / CGFloat(scallops)
                    let x1 = cx - w / 2 + w * CGFloat(i) / CGFloat(scallops)
                    canopy.addQuadCurve(to: CGPoint(x: x1, y: top + h), control: CGPoint(x: (x0 + x1) / 2, y: top + h * 0.55))
                }
                canopy.closeSubpath()
                ctx.fill(canopy, with: .color(Theme.pink))
                ctx.stroke(canopy, with: .color(Theme.blue), lineWidth: line)
                // Handle with a little hook.
                var handle = Path()
                handle.move(to: CGPoint(x: cx, y: top + h))
                handle.addLine(to: CGPoint(x: cx, y: top + h + 0.24 * s))
                handle.addQuadCurve(to: CGPoint(x: cx + 0.1 * s, y: top + h + 0.24 * s),
                                    control: CGPoint(x: cx + 0.05 * s, y: top + h + 0.32 * s))
                ctx.stroke(handle, with: .color(Theme.blue), style: StrokeStyle(lineWidth: line, lineCap: .round))
            }

            func scarf() {
                let band = CGRect(x: o + 0.16 * s, y: o + (neck - 0.07) * s, width: 0.68 * s, height: 0.12 * s)
                c.fill(Path(roundedRect: band, cornerRadius: 0.05 * s), with: .color(Theme.pink))
                c.stroke(Path(roundedRect: band, cornerRadius: 0.05 * s), with: .color(Theme.blue), lineWidth: line)
                let sway = CGFloat(sin(t * 3)) * 0.03 * s
                let tail = CGRect(x: o + 0.6 * s + sway, y: band.maxY - 0.02 * s, width: 0.12 * s, height: 0.22 * s)
                c.fill(Path(roundedRect: tail, cornerRadius: 0.03 * s), with: .color(Theme.pink))
                c.stroke(Path(roundedRect: tail, cornerRadius: 0.03 * s), with: .color(Theme.blue), lineWidth: line)
                var stripes = Path()
                for k in 1...2 {
                    let y = tail.minY + tail.height * CGFloat(k) / 3
                    stripes.move(to: CGPoint(x: tail.minX, y: y)); stripes.addLine(to: CGPoint(x: tail.maxX, y: y))
                }
                c.stroke(stripes, with: .color(Theme.blue), lineWidth: line * 0.8)
            }

            func fan() {
                var ctx = c
                let pivot = P(0.92, mini ? 0.62 : 0.5)
                ctx.translateBy(x: pivot.x, y: pivot.y)
                ctx.rotate(by: .degrees(18 * sin(t * 18)))     // quick fanning
                var wedge = Path()
                wedge.move(to: .zero)
                wedge.addArc(center: .zero, radius: 0.34 * s, startAngle: .degrees(-150), endAngle: .degrees(-30), clockwise: false)
                wedge.closeSubpath()
                ctx.fill(wedge, with: .color(Theme.pink))
                ctx.stroke(wedge, with: .color(Theme.blue), lineWidth: line)
                var ribs = Path()
                for a in stride(from: -130.0, through: -50.0, by: 20.0) {
                    ribs.move(to: .zero)
                    ribs.addLine(to: CGPoint(x: cos(a * .pi / 180) * 0.32 * s, y: sin(a * .pi / 180) * 0.32 * s))
                }
                ctx.stroke(ribs, with: .color(Theme.blue), lineWidth: line * 0.7)
            }

            func sweat() {
                let bob = CGFloat(sin(t * 4)) * 0.02 * s
                let tip = P(0.2, headTop + 0.1)
                var drop = Path()
                drop.move(to: CGPoint(x: tip.x, y: tip.y + bob))
                drop.addQuadCurve(to: CGPoint(x: tip.x, y: tip.y + 0.2 * s + bob), control: CGPoint(x: tip.x + 0.14 * s, y: tip.y + 0.18 * s + bob))
                drop.addQuadCurve(to: CGPoint(x: tip.x, y: tip.y + bob), control: CGPoint(x: tip.x - 0.14 * s, y: tip.y + 0.18 * s + bob))
                c.fill(drop, with: .color(Color(hex: "#8ec5ff")))
                c.stroke(drop, with: .color(Theme.blue), lineWidth: line * 0.8)
            }

            func particles(snow: Bool) {
                guard !mini else { return }     // too small in the sticker
                for i in 0..<7 {
                    let seed = Double(i) * 1.37
                    let x = o + CGFloat((seed * 0.29).truncatingRemainder(dividingBy: 1.0)) * 2 * s - 0.5 * s + o * 0.0
                    let speed = snow ? 0.35 : 1.4
                    let phase = (t * speed + seed).truncatingRemainder(dividingBy: 1.0)
                    let y = CGFloat(phase) * 2 * s
                    if snow {
                        let drift = CGFloat(sin(t * 2 + seed)) * 0.06 * s
                        c.fill(Path(ellipseIn: CGRect(x: x + drift, y: y, width: 0.07 * s, height: 0.07 * s)), with: .color(.white))
                    } else {
                        var d = Path(); d.move(to: CGPoint(x: x, y: y)); d.addLine(to: CGPoint(x: x - 0.04 * s, y: y + 0.14 * s))
                        c.stroke(d, with: .color(Color(hex: "#8ec5ff").opacity(0.9)), style: StrokeStyle(lineWidth: line, lineCap: .round))
                    }
                }
            }

            switch mood {
            case .none: break
            case .rain: particles(snow: false); umbrella(wobble: 0)
            case .storm: particles(snow: false); umbrella(wobble: 7 * sin(t * 22) * (sin(t * 1.3) > 0.4 ? 1 : 0.25))
            case .snow: particles(snow: true); scarf()
            case .hot: fan(); sweat()
            case .cold: scarf()
            }
        }
        .frame(width: size * 2, height: size * 2)
        .allowsHitTesting(false)
    }
}

/// Puts the weather props on a sprite (skipped for the upside-down hanging frames).
struct WeatherDress: ViewModifier {
    @EnvironmentObject var state: CompanionState
    let sprite: String
    let size: CGFloat

    func body(content: Content) -> some View {
        content.overlay {
            if state.weatherMood != .none, !sprite.contains("hang") {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { ctx in
                    WeatherAccessory(mood: state.weatherMood, size: size, mini: sprite.hasPrefix("mini"), date: ctx.date)
                }
                .frame(width: size * 2, height: size * 2)
            }
        }
    }
}

extension View {
    func dressed(_ sprite: String, size: CGFloat) -> some View { modifier(WeatherDress(sprite: sprite, size: size)) }
}

import CoreAudio
import SwiftUI

// MARK: - Acts

/// Something the spider does below the collapsed notch: an idle swing, or a reaction.
enum ActKind: Equatable {
    case wander(traverse: Bool)
    case munch            // charger plugged in
    case hello(String)    // headphones connected
    case yawn(String)     // still up after midnight
    case lowBattery
    case weather(String)  // dressed for new weather
    case caught(String)   // caught a finished download (file name)
    case snapped          // caught a new screenshot (thumbnail lives in CompanionState.snapThumb)

    var isCatch: Bool {
        switch self { case .caught, .snapped: return true; default: return false }
    }
    var isSnap: Bool { if case .snapped = self { return true }; return false }
}

struct SpiderAct: Equatable {
    let kind: ActKind
    let start: Date

    static let drop: TimeInterval = 0.6
    static let climb: TimeInterval = 0.6
    static let swing: TimeInterval = 3.2
    static let web: TimeInterval = 0.3
    static let cross: TimeInterval = 0.95
    static let dangle: TimeInterval = 1.6
    static let react: TimeInterval = 3.0

    var middle: TimeInterval {
        switch kind {
        case .wander(let traverse): return Self.swing + (traverse ? Self.web + Self.cross + Self.dangle : 0)
        default: return Self.react
        }
    }
    var duration: TimeInterval { Self.drop + middle + Self.climb }
}

/// Where everything is at one instant of an act.
struct SpiderPose {
    var anchor: CGPoint          // where the thread is attached (under a wing)
    var rope: CGFloat            // thread length
    var angle: Double            // pendulum angle in degrees
    var body: CGPoint? = nil     // explicit body position (overrides the pendulum while crossing)
    var sprite: String
    var spriteStart: Date? = nil
    var spriteOnce = false
    var label: String? = nil
    var labelOpacity: Double = 0
    var web: (from: CGPoint, to: CGPoint)? = nil
    var boltProgress: Double? = nil   // 0...1 while the bolt flies into its mouth
}

private func easeOutBack(_ x: Double) -> Double {
    let c1 = 1.70158, c3 = c1 + 1
    return 1 + c3 * pow(x - 1, 3) + c1 * pow(x - 1, 2)
}
private func easeInOut(_ x: Double) -> Double { x < 0.5 ? 2 * x * x : 1 - pow(-2 * x + 2, 2) / 2 }
private func easeIn(_ x: Double) -> Double { x * x * x }

extension SpiderAct {
    static let ropeLength: CGFloat = 44

    func pose(at now: Date, left: CGPoint, right: CGPoint) -> SpiderPose {
        let t = now.timeIntervalSince(start)
        let L = Self.ropeLength
        let afterDrop = t - Self.drop
        let climbStart = Self.drop + middle

        // Drop out of the sticker.
        if t < Self.drop {
            let p = max(0, t / Self.drop)
            return SpiderPose(anchor: left, rope: L * CGFloat(easeOutBack(p)), angle: 0, sprite: "full_hang")
        }

        // Climb back up into the notch (from whichever side it ended on).
        if t >= climbStart {
            let p = min(1, (t - climbStart) / Self.climb)
            let endsRight: Bool = { if case .wander(true) = kind { return true }; return false }()
            return SpiderPose(anchor: endsRight ? right : left, rope: L * CGFloat(1 - easeIn(p)), angle: 0, sprite: "full_hang")
        }

        switch kind {
        case .wander(let traverse):
            if afterDrop < Self.swing {
                let damp = 1 - 0.35 * afterDrop / Self.swing
                return SpiderPose(anchor: left, rope: L, angle: 24 * damp * sin(2 * .pi * afterDrop / 1.7), sprite: "full_swing")
            }
            guard traverse else { return SpiderPose(anchor: left, rope: L, angle: 0, sprite: "full_hang") }
            let s = afterDrop - Self.swing
            let leftBody = CGPoint(x: left.x, y: left.y + L)
            let rightBody = CGPoint(x: right.x, y: right.y + L)
            if s < Self.web {
                // Shoot a web line across to the other wing.
                let p = s / Self.web
                let tip = CGPoint(x: leftBody.x + (right.x - leftBody.x) * p, y: leftBody.y + (right.y - leftBody.y) * p)
                return SpiderPose(anchor: left, rope: L, angle: -12, sprite: "full_shoot_web",
                                  spriteStart: start.addingTimeInterval(Self.drop + Self.swing), spriteOnce: true,
                                  web: (leftBody, tip))
            }
            if s < Self.web + Self.cross {
                // Swing across under the notch on the new line.
                let p = easeInOut((s - Self.web) / Self.cross)
                let x = leftBody.x + (rightBody.x - leftBody.x) * p
                let y = leftBody.y + 26 * sin(.pi * p)
                return SpiderPose(anchor: right, rope: L, angle: -28 + 56 * p, body: CGPoint(x: x, y: y), sprite: "full_swing")
            }
            // Dangle on the right side, settling.
            let d = s - Self.web - Self.cross
            return SpiderPose(anchor: right, rope: L, angle: 14 * exp(-d * 1.6) * sin(2 * .pi * d / 1.4), sprite: "full_hang")

        case .munch, .hello, .yawn, .lowBattery, .weather, .caught, .snapped:
            let sway = 6 * sin(2 * .pi * afterDrop / 2.2)
            let fadeIn = min(1, afterDrop / 0.25)
            let fadeOut = min(1, max(0, (Self.react - afterDrop) / 0.3))
            var pose = SpiderPose(anchor: left, rope: L, angle: sway, sprite: "full_happy",
                                  label: label, labelOpacity: fadeIn * fadeOut)
            switch kind {
            case .munch:
                pose.sprite = "full_happy"
                if afterDrop < 1.2 { pose.boltProgress = afterDrop / 1.1 }
            case .hello:
                pose.sprite = "full_wave"
            case .yawn:
                pose.sprite = "full_sleepy"
            case .lowBattery:
                pose.sprite = "full_alarmed"
            case .caught, .snapped:
                // Shoot a web first, then look pleased with the catch.
                if afterDrop < 0.33 {
                    pose.sprite = "full_shoot_web"
                    pose.spriteStart = start.addingTimeInterval(Self.drop)
                    pose.spriteOnce = true
                }
            default: break
            }
            return pose
        }
    }

    private var label: String? {
        switch kind {
        case .wander: return nil
        case .munch: return "nom. charging"
        case .hello(let name): return "hi, \(name)"
        case .yawn(let text): return text
        case .lowBattery: return "battery low!"
        case .weather(let text): return text
        case .caught(let name): return "caught \(Self.shortName(name)) · on your shelf"
        case .snapped: return "snapshot"
        }
    }

    /// Keeps long file names readable: "a-very-long-rep…port.pdf".
    static func shortName(_ name: String) -> String {
        guard name.count > 26 else { return name }
        return String(name.prefix(14)) + "…" + String(name.suffix(10))
    }
}

// MARK: - View

/// Draws the spider on its thread below the collapsed notch while an act is running.
struct SpiderRig: View {
    @EnvironmentObject var state: CompanionState
    @EnvironmentObject var audio: AudioLevels
    private let size: CGFloat = 32

    var body: some View {
        if let act = state.act, !state.expanded {
            GeometryReader { geo in
                let g = state.notch
                let cx = geo.size.width / 2
                // Anchors sit just inside the black wings so the thread looks attached.
                let left = CGPoint(x: cx - g.width / 2 - Metrics.wing / 2, y: g.height - 4)
                let right = CGPoint(x: cx + g.width / 2 + Metrics.wing / 2, y: g.height - 4)
                TimelineView(.animation) { ctx in
                    let pose = act.pose(at: ctx.date, left: left, right: right)
                    let rad = pose.angle * .pi / 180
                    let bodyTop = pose.body ?? CGPoint(x: pose.anchor.x - pose.rope * CGFloat(sin(rad)),
                                                       y: pose.anchor.y + pose.rope * CGFloat(cos(rad)))
                    ZStack(alignment: .topLeading) {
                        // Thread(s).
                        Path { p in
                            p.move(to: pose.anchor); p.addLine(to: bodyTop)
                            if let web = pose.web { p.move(to: web.from); p.addLine(to: web.to) }
                        }
                        .stroke(Theme.cream.opacity(0.9), lineWidth: 1)
                        .shadow(color: .black.opacity(0.5), radius: 0.5)

                        let beat = audio.pulse(at: ctx.date)
                        SpriteImage(name: pose.sprite, date: ctx.date, start: pose.spriteStart, once: pose.spriteOnce, size: size)
                            .dressed(pose.sprite, size: size)
                            .scaleEffect(x: 1 + 0.08 * beat, y: 1 - 0.06 * beat, anchor: .top)
                            .rotationEffect(.degrees(-pose.angle * 0.6 + Double(audio.lean * 8 * beat)), anchor: .top)
                            .position(x: bodyTop.x, y: bodyTop.y + size / 2)
                            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)

                        if let label = pose.label {
                            attachment(label: label, kind: act.kind, bodyTop: bodyTop, opacity: pose.labelOpacity, date: ctx.date)
                        }
                        if let b = pose.boltProgress, b < 1 {
                            // A pink bolt flies in from the lower left and gets eaten.
                            let from = CGPoint(x: bodyTop.x - 44, y: bodyTop.y + size + 18)
                            let to = CGPoint(x: bodyTop.x - 2, y: bodyTop.y + size * 0.6)
                            InkIcon(kind: .bolt, color: Theme.pink)
                                .frame(width: 10, height: 14)
                                .scaleEffect(1 - 0.7 * b)
                                .position(x: from.x + (to.x - from.x) * b, y: from.y + (to.y - from.y) * b)
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                }
            }
            .allowsHitTesting(false)
        }
    }

    /// What the spider holds out during a reaction: a paper tag, or the screenshot polaroid,
    /// on a web line for catches.
    @ViewBuilder
    private func attachment(label: String, kind: ActKind, bodyTop: CGPoint, opacity: Double, date: Date) -> some View {
        let gap: CGFloat = kind.isCatch ? 26 : 8
        let tagLeft = bodyTop.x + size / 2 + gap
        let midY = bodyTop.y + size / 2
        if kind.isCatch {
            Path { p in
                p.move(to: CGPoint(x: bodyTop.x + size * 0.35, y: midY))
                p.addLine(to: CGPoint(x: tagLeft + 1, y: midY))
            }
            .stroke(Theme.cream.opacity(0.9 * opacity), lineWidth: 1)
        }
        if kind.isSnap {
            let swing: Double = -5 + 3 * sin(date.timeIntervalSinceReferenceDate * 2.2)
            PolaroidView(image: state.snapThumb)
                .rotationEffect(.degrees(swing), anchor: .topLeading)
                .fixedSize()
                .frame(width: 140, height: 120, alignment: .topLeading)
                .position(x: tagLeft + 70, y: midY - 4 + 60)
                .opacity(opacity)
        } else {
            // Anchored by its left edge (its width depends on the text).
            PaperTag(text: label, icon: kind.isCatch ? .file : nil)
                .fixedSize()
                .frame(width: 420, alignment: .leading)
                .position(x: tagLeft + 210, y: midY)
                .opacity(opacity)
        }
    }

}

/// Little paper ticket with a pink misprint shadow.
struct PaperTag: View {
    let text: String
    var icon: InkIcon.Kind? = nil
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        HStack(spacing: 5) {
            if let icon { InkIcon(kind: icon, color: Theme.blue).frame(width: 8, height: 10) }
            Text(text)
                .font(Theme.serif(11, italic: true))
                .foregroundColor(Theme.ink)
        }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(shape.fill(Theme.paper))
            .overlay(shape.strokeBorder(Theme.blue, lineWidth: 1))
            .background(shape.fill(Theme.pink).offset(x: 1.5, y: 1.5))
    }
}

// MARK: - Headphones watcher

/// Calls back when the default audio output switches to a Bluetooth device (AirPods etc.).
final class OutputDeviceWatcher {
    var onBluetoothConnected: ((String) -> Void)?
    private var lastDevice: AudioDeviceID = 0

    func start() {
        lastDevice = currentDevice()
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, DispatchQueue.main) { [weak self] _, _ in
            self?.changed()
        }
    }

    private func changed() {
        let dev = currentDevice()
        guard dev != lastDevice else { return }
        lastDevice = dev
        guard isBluetooth(dev), let name = name(of: dev) else { return }
        onBluetoothConnected?(name)
    }

    private func currentDevice() -> AudioDeviceID {
        var dev = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev)
        return dev
    }

    private func isBluetooth(_ dev: AudioDeviceID) -> Bool {
        var type: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &type)
        return type == kAudioDeviceTransportTypeBluetooth || type == kAudioDeviceTransportTypeBluetoothLE
    }

    private func name(of dev: AudioDeviceID) -> String? {
        var cfName: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        let status = withUnsafeMutablePointer(to: &cfName) {
            AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, $0)
        }
        guard status == noErr, let name = cfName?.takeRetainedValue() else { return nil }
        return name as String
    }
}

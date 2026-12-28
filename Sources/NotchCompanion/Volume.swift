import ApplicationServices
import AppKit
import AudioToolbox
import CoreAudio
import SwiftUI

// MARK: - Watching the system volume

/// Calls back whenever the default output's volume or mute changes, from any source:
/// the volume keys, Control Center, AirPods, or another app.
final class VolumeWatcher {
    /// (volume 0...1, muted)
    var onChange: ((Float, Bool) -> Void)?

    private var device = AudioDeviceID(0)
    private var last: (volume: Float, muted: Bool)?
    private var listeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []

    func start() {
        var addr = Self.address(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, .main) { [weak self] _, _ in
            self?.attach()
        }
        attach()
    }

    /// Follows the default output device (speakers -> AirPods etc.).
    private func attach() {
        let dev = Self.defaultOutput()
        guard dev != device else { return }
        for (addr, block) in listeners {
            var a = addr
            AudioObjectRemovePropertyListenerBlock(device, &a, .main, block)
        }
        listeners.removeAll()
        device = dev
        // Switching devices changes the level too; that's not a volume press, so don't show it.
        last = read()

        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.changed() }
        let selectors: [(AudioObjectPropertySelector, AudioObjectPropertyElement)] = [
            (kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyElementMain),
            (kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyElementMain),
            (kAudioDevicePropertyVolumeScalar, 1),
            (kAudioDevicePropertyVolumeScalar, 2),
            (kAudioDevicePropertyMute, kAudioObjectPropertyElementMain),
        ]
        for (selector, element) in selectors {
            var addr = Self.address(selector, element: element)
            guard AudioObjectHasProperty(dev, &addr) else { continue }
            if AudioObjectAddPropertyListenerBlock(dev, &addr, .main, block) == noErr {
                listeners.append((addr, block))
            }
        }
    }

    private func changed() {
        guard let now = read() else { return }
        // Several properties fire for one press (main + each channel): report it once.
        if let last, abs(last.volume - now.volume) < 0.001, last.muted == now.muted { return }
        last = now
        onChange?(now.volume, now.muted)
    }

    func read() -> (volume: Float, muted: Bool)? {
        guard device != 0 else { return nil }
        var volume: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        var addr = Self.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        if AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &volume) != noErr {
            // Fallback: average the left/right channel volumes.
            var sum: Float32 = 0, count: Float32 = 0
            for channel: UInt32 in [1, 2] {
                var v: Float32 = 0
                var a = Self.address(kAudioDevicePropertyVolumeScalar, element: channel)
                size = UInt32(MemoryLayout<Float32>.size)
                if AudioObjectGetPropertyData(device, &a, 0, nil, &size, &v) == noErr { sum += v; count += 1 }
            }
            guard count > 0 else { return nil }
            volume = sum / count
        }
        var muted: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        var muteAddr = Self.address(kAudioDevicePropertyMute)
        AudioObjectGetPropertyData(device, &muteAddr, 0, nil, &size, &muted)
        return (volume, muted != 0)
    }

    /// True when the current output's volume can be set (HDMI and some USB outputs can't).
    var canSetVolume: Bool {
        guard device != 0 else { return false }
        var addr = Self.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(device, &addr, &settable) == noErr && settable.boolValue
    }

    /// Sets the volume (0...1). Turning it up also unmutes, like the system does.
    func setVolume(_ value: Float) {
        guard device != 0 else { return }
        var v = Float32(min(1, max(0, value)))
        var addr = Self.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        AudioObjectSetPropertyData(device, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &v)
        if v > 0, read()?.muted == true { setMuted(false) }
    }

    func setMuted(_ muted: Bool) {
        guard device != 0 else { return }
        var m: UInt32 = muted ? 1 : 0
        var addr = Self.address(kAudioDevicePropertyMute)
        AudioObjectSetPropertyData(device, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &m)
    }

    private static func defaultOutput() -> AudioDeviceID {
        var dev = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = address(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev)
        return dev
    }

    private static func address(_ selector: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput,
                                element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }
}

// MARK: - Taking over the volume keys

/// Catches the keyboard's volume keys so Apple's own volume popup never shows; the app sets
/// the volume itself and shows its ticket instead. Needs Accessibility permission.
/// Keys pass straight through to macOS whenever `shouldHandle` says no.
final class VolumeKeys {
    enum Key { case up, down, mute }
    /// Asked on every press and release; false lets macOS handle the key as usual.
    var shouldHandle: () -> Bool = { false }
    /// Called on key-down when we handle it.
    var perform: ((Key, _ fine: Bool) -> Void)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var trustTimer: Timer?

    /// `ask` shows the system's Accessibility prompt; then it waits for the switch to be turned on.
    func start(ask: Bool) {
        trustTimer?.invalidate()
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        if AXIsProcessTrustedWithOptions([prompt: ask] as CFDictionary) {
            install()
            return
        }
        Log.write("volume keys: waiting for Accessibility permission")
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] timer in
            guard AXIsProcessTrusted() else { return }
            timer.invalidate()
            self?.install()
        }
        RunLoop.main.add(t, forMode: .common)
        trustTimer = t
    }

    /// Gives the keys back to macOS.
    func stop() {
        trustTimer?.invalidate()
        trustTimer = nil
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
            CFMachPortInvalidate(tap)
        }
        tap = nil
        source = nil
    }

    private func install() {
        guard tap == nil else { return }
        let systemDefined = CGEventType(rawValue: 14)!   // NX_SYSDEFINED: media and volume keys
        let mask = CGEventMask(1) << CGEventMask(systemDefined.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let me = Unmanaged<VolumeKeys>.fromOpaque(refcon).takeUnretainedValue()
            return me.process(type: type, event: event)
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                           options: .defaultTap, eventsOfInterest: mask,
                                           callback: callback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            Log.write("volume keys: could not create event tap")
            return
        }
        tap = port
        source = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        Log.write("volume keys: taken over")
    }

    private func process(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard type.rawValue == 14, let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == 8 else {
            return Unmanaged.passUnretained(event)
        }
        let code = (ns.data1 & 0xFFFF0000) >> 16
        let down = ((ns.data1 & 0x0000FF00) >> 8) == 0xA
        let key: Key
        switch code {
        case 0: key = .up      // NX_KEYTYPE_SOUND_UP
        case 1: key = .down    // NX_KEYTYPE_SOUND_DOWN
        case 7: key = .mute    // NX_KEYTYPE_MUTE
        default: return Unmanaged.passUnretained(event)
        }
        guard shouldHandle() else { return Unmanaged.passUnretained(event) }   // let macOS do it
        if down {
            // Option-Shift gives quarter steps, as on stock macOS.
            let fine = ns.modifierFlags.contains(.option) && ns.modifierFlags.contains(.shift)
            perform?(key, fine)
        }
        return nil   // swallowed: no Apple popup
    }
}

// MARK: - The volume ticket

struct VolumeHUD: Equatable {
    var level: Float          // 0...1
    var muted: Bool
    let start: Date           // when it dropped down
    var lastChange: Date      // stays open while the keys keep coming

    static let drop: TimeInterval = 0.32
    static let hold: TimeInterval = 1.3
    static let fold: TimeInterval = 0.28
}

/// A small paper ticket under the notch: pixel speaker, 16 ink blocks, and the number.
struct VolumeHUDView: View {
    @EnvironmentObject var state: CompanionState
    private let segments = 16

    var body: some View {
        if let hud = state.volumeHUD, !state.expanded {
            GeometryReader { geo in
                TimelineView(.animation) { ctx in
                    let m = motion(hud, now: ctx.date)
                    ticket(hud)
                        .scaleEffect(x: 1, y: m.scaleY, anchor: .top)
                        .offset(y: m.dy)
                        .opacity(m.opacity)
                        .position(x: geo.size.width / 2, y: state.notch.height + 8 + 15)
                }
            }
            .allowsHitTesting(false)
        }
    }

    private func ticket(_ hud: VolumeHUD) -> some View {
        let shape = Theme.shape(11)
        let filled = hud.muted ? 0 : Int((hud.level * Float(segments)).rounded())
        return HStack(spacing: 8) {
            PixelSpeaker(level: hud.level, muted: hud.muted)
                .frame(width: 20, height: 14)
            HStack(spacing: 2) {
                ForEach(0..<segments, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(i < filled ? Theme.blue : Theme.blue.opacity(0.12))
                        .frame(width: 6, height: 12)
                        .background(
                            // Riso misregistration: a pink print offset behind the filled blocks.
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .fill(Theme.shade.opacity(i < filled && Theme.shift > 0 ? 1 : 0))
                                .offset(x: 1, y: 1)
                        )
                }
            }
            .animation(.spring(response: 0.22, dampingFraction: 0.8), value: filled)
            Text(hud.muted ? "muted" : "\(Int((hud.level * 100).rounded()))")
                .font(Theme.serif(hud.muted ? 10 : 12, bold: !hud.muted, italic: hud.muted))
                .foregroundColor(hud.muted ? Theme.pink : Theme.ink)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 26, alignment: .trailing)
        }
        .padding(.leading, 11).padding(.trailing, 10)
        .frame(height: 30)
        .fixedSize()
        .printed(shape)
    }

    /// Drop with a small bounce, hold while keys keep coming, then fold back into the notch.
    private func motion(_ hud: VolumeHUD, now: Date) -> (dy: CGFloat, scaleY: CGFloat, opacity: Double) {
        let t = now.timeIntervalSince(hud.start)
        if t < VolumeHUD.drop {
            let p = max(0, t / VolumeHUD.drop)
            let c1 = 1.70158, c3 = c1 + 1
            let back = 1 + c3 * pow(p - 1, 3) + c1 * pow(p - 1, 2)
            return (CGFloat(-26 * (1 - back)), 1, min(1, p * 3))
        }
        let since = now.timeIntervalSince(hud.lastChange)
        if since < VolumeHUD.hold { return (0, 1, 1) }
        let p = min(1, (since - VolumeHUD.hold) / VolumeHUD.fold)
        let ease = p * p
        return (CGFloat(-10 * ease), CGFloat(max(0.02, 1 - ease)), 1 - ease)
    }
}

/// Speaker drawn as pixel blocks in blue ink, with up to three sound waves (or a pink X when muted).
struct PixelSpeaker: View {
    let level: Float
    let muted: Bool

    var body: some View {
        Canvas { c, size in
            let u = size.height / 7   // one "pixel"
            func px(_ x: Int, _ y: Int, _ color: Color) {
                c.fill(Path(CGRect(x: CGFloat(x) * u, y: CGFloat(y) * u, width: u, height: u)), with: .color(color))
            }
            // Box + cone.
            for y in 2...4 { px(0, y, Theme.blue); px(1, y, Theme.blue) }
            for y in 1...5 { px(2, y, Theme.blue) }
            for y in 0...6 { px(3, y, Theme.blue) }
            if muted {
                for (x, y) in [(5, 1), (6, 2), (7, 3), (8, 4), (9, 5), (9, 1), (8, 2), (6, 4), (5, 5)] { px(x, y, Theme.pink) }
                return
            }
            let waves = level <= 0.01 ? 0 : level < 0.34 ? 1 : level < 0.67 ? 2 : 3
            if waves >= 1 { for y in 2...4 { px(5, y, Theme.blue) } }
            if waves >= 2 { px(6, 1, Theme.blue); px(7, 2, Theme.blue); px(7, 3, Theme.blue); px(7, 4, Theme.blue); px(6, 5, Theme.blue) }
            if waves >= 3 { px(8, 0, Theme.blue); px(9, 1, Theme.blue); for y in 2...4 { px(9, y, Theme.blue) }; px(9, 5, Theme.blue); px(8, 6, Theme.blue) }
        }
    }
}

import AppKit
import Accelerate
import CoreAudio

/// Seven visualizer bands (bass → treble), smoothed for display.
/// Listens to Spotify only (Core Audio process tap: audio, no screen) while Spotify is playing;
/// otherwise, or if the tap hears nothing, it falls back to a simulated spectrum.
final class AudioLevels: ObservableObject {
    enum CaptureStatus { case off, live, denied, failed }

    static let bandCount = 7

    @Published var bands: [CGFloat] = Array(repeating: 0, count: bandCount)
    @Published var isActive = false
    /// Increments on every detected beat (the spider leans the other way each time).
    @Published var beatCount = 0
    /// When the last beat landed; views turn this into a decaying "pulse".
    private(set) var lastBeat = Date.distantPast
    private var bassAverage: Float = 0
    /// Steady groove used when there's no live audio to listen to (about 112 BPM).
    private let fallbackBeat: TimeInterval = 60.0 / 112.0
    @Published var status: CaptureStatus = .off

    /// Set by CompanionState from Spotify/Music polling.
    var trackPlaying = false { didSet { if trackPlaying != oldValue { playingChanged() } } }
    /// False while the bars and the dancing can't be seen (plain or hidden notch): then nothing listens or ticks.
    var watched = true { didSet { if watched != oldValue { playingChanged() } } }
    var onActiveChange: ((Bool) -> Void)?

    private let tap = SpotifyTap()
    private var tapEnabled = true
    private var stopWork: DispatchWorkItem?
    private var retryAt = Date.distantPast
    private var smoothed = [Float](repeating: 0, count: bandCount)
    private var lastLoud = Date.distantPast
    private var lastSignal = Date.distantPast
    private var tapStarted = Date.distantPast
    private var lastTick = Date()
    private var timer: Timer?

    // simulation state
    private var simTargets = [Float](repeating: 0, count: bandCount)
    private var simNext = [Date](repeating: .distantPast, count: bandCount)

    private let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    /// Ticks only while there is something to move; `tick` stops it once the bars have settled.
    private func startTicking() {
        guard timer == nil else { return }
        lastTick = Date()
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func start() {
        if DebugHooks.env["NOTCH_NO_AUDIO_CAPTURE"] != nil { tapEnabled = false }
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Tap on while Spotify plays; off again after a short pause so nothing listens when idle.
    private func playingChanged() {
        stopWork?.cancel()
        startTicking()
        if trackPlaying && watched {
            startTapIfNeeded()
        } else {
            let work = DispatchWorkItem { [weak self] in self?.stopTap() }
            stopWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: work)
        }
    }

    private func startTapIfNeeded() {
        guard tapEnabled, !tap.isRunning, Date() >= retryAt else { return }
        guard #available(macOS 14.2, *) else { status = .failed; return }
        do {
            try tap.start()
            tapStarted = Date()
            lastSignal = .distantPast
            Log.write("audio: listening to Spotify")
        } catch {
            // Spotify may not have opened its audio yet; try again in a few seconds.
            retryAt = Date().addingTimeInterval(4)
            if status != .denied { status = .failed }
            Log.write("audio: spotify tap not ready (\(error.localizedDescription))")
        }
    }

    private func stopTap() {
        guard tap.isRunning else { return }
        tap.stop()
        status = .off
        Log.write("audio: stopped listening")
    }

    private func tick() {
        let now = Date()
        let dt = Float(min(0.1, now.timeIntervalSince(lastTick)))
        lastTick = now

        if trackPlaying && watched && !tap.isRunning { startTapIfNeeded() }

        var targets = [Float](repeating: 0, count: Self.bandCount)
        let active = trackPlaying

        var live = false
        if tap.isRunning {
            let (raw, heard) = tap.latest()
            if heard { lastSignal = now }
            live = now.timeIntervalSince(lastSignal) < 1.5
            if live {
                status = .live
            } else if trackPlaying, now.timeIntervalSince(tapStarted) > 6, now.timeIntervalSince(lastSignal) > 6, status != .denied {
                // Running but dead silent while Spotify plays: macOS is withholding audio (not allowed).
                status = .denied
                Log.write("audio: tap is silent while Spotify plays (permission off?) - using simulated bars")
            }
            if live {
                if (raw.max() ?? 0) > 0.08 { lastLoud = now }
                if active && now.timeIntervalSince(lastLoud) < 0.6 { targets = raw }
                // Beat = a bass hit clearly above the recent bass average.
                let bass = (raw[0] + raw[1]) / 2
                bassAverage = bassAverage * 0.94 + bass * 0.06
                if active, bass > max(0.3, bassAverage * 1.3), now.timeIntervalSince(lastBeat) > 0.28 { registerBeat(now) }
            }
        }
        if !live {
            if active { targets = simulatedTargets(now) }
            if active, now.timeIntervalSince(lastBeat) >= fallbackBeat { registerBeat(now) }
        }

        if reduceMotion {
            targets = active ? Array(repeating: 0.55, count: Self.bandCount) : targets.map { _ in 0 }
        }

        for i in 0..<Self.bandCount {
            let tau: Float = active ? (targets[i] > smoothed[i] ? 0.035 : 0.095) : 0.045
            smoothed[i] += (targets[i] - smoothed[i]) * (1 - exp(-dt / tau))
            if !active && smoothed[i] < 0.01 { smoothed[i] = 0 }
        }

        let next = smoothed.map { CGFloat($0) }
        if next != bands { bands = next }
        if active != isActive {
            isActive = active
            onActiveChange?(active)
        }
        if !watched || (!active && smoothed.allSatisfy { $0 == 0 }) {
            timer?.invalidate()
            timer = nil
        }
    }

    private func registerBeat(_ now: Date) {
        lastBeat = now
        beatCount &+= 1
    }

    /// 1 right on a beat, decaying to 0 over ~0.3 s; 0 when no music is playing.
    func pulse(at now: Date) -> CGFloat {
        guard isActive, !reduceMotion else { return 0 }
        return CGFloat(exp(-now.timeIntervalSince(lastBeat) / 0.13))
    }

    /// Alternates +1 / -1 each beat so the dance leans side to side.
    var lean: CGFloat { beatCount % 2 == 0 ? 1 : -1 }

    private func simulatedTargets(_ now: Date) -> [Float] {
        for i in 0..<Self.bandCount where now >= simNext[i] {
            let bassBias = 1 - Float(i) / Float(Self.bandCount) * 0.45
            simTargets[i] = Float.random(in: 0.15...1) * bassBias
            simNext[i] = now.addingTimeInterval(Double.random(in: 0.075...0.165))
        }
        return simTargets
    }
}

// MARK: - Spotify tap

/// Hears only Spotify's audio through a private Core Audio process tap (macOS 14.2+).
/// Needs "System Audio Recording Only" permission; no screen access is involved.
final class SpotifyTap {
    private let queue = DispatchQueue(label: "notch.audio.tap")
    private let lock = NSLock()
    private var bands = [Float](repeating: 0, count: AudioLevels.bandCount)
    private var heardAt = Date.distantPast
    private let analyzer = BandAnalyzer()

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var channels = 2
    private(set) var isRunning = false

    struct TapError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Latest band levels, and whether real (non-silent) sound arrived in the last moment.
    func latest() -> ([Float], Bool) {
        lock.lock(); defer { lock.unlock() }
        return (bands, Date().timeIntervalSince(heardAt) < 0.3)
    }

    @available(macOS 14.2, *)
    func start() throws {
        let processes = Self.spotifyProcessObjects()
        guard !processes.isEmpty else { throw TapError(message: "Spotify has no audio process yet") }

        let desc = CATapDescription(stereoMixdownOfProcesses: processes)
        desc.uuid = UUID()
        desc.isPrivate = true
        desc.muteBehavior = .unmuted
        desc.name = "Notch Companion"

        var newTap = AudioObjectID(kAudioObjectUnknown)
        var err = AudioHardwareCreateProcessTap(desc, &newTap)
        guard err == noErr else { throw TapError(message: "create tap failed (\(err))") }
        tapID = newTap

        // Tap format (usually 48 kHz float stereo).
        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        if AudioObjectGetPropertyData(tapID, &addr, 0, nil, &size, &asbd) == noErr {
            analyzer.sampleRate = Float(asbd.mSampleRate)
            channels = max(1, Int(asbd.mChannelsPerFrame))
        }

        // A private aggregate device that reads from the tap.
        let config: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Notch Companion Tap",
            kAudioAggregateDeviceUIDKey: "com.safwan.notchcompanion.tap." + UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: desc.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: true,
            ]],
        ]
        var agg = AudioObjectID(kAudioObjectUnknown)
        err = AudioHardwareCreateAggregateDevice(config as CFDictionary, &agg)
        guard err == noErr else { cleanup(); throw TapError(message: "create device failed (\(err))") }
        aggregateID = agg

        var proc: AudioDeviceIOProcID?
        err = AudioDeviceCreateIOProcIDWithBlock(&proc, aggregateID, queue) { [weak self] _, input, _, _, _ in
            self?.handle(input)
        }
        guard err == noErr, let proc else { cleanup(); throw TapError(message: "io proc failed (\(err))") }
        procID = proc

        err = AudioDeviceStart(aggregateID, proc)
        guard err == noErr else { cleanup(); throw TapError(message: "start failed (\(err))") }
        isRunning = true
    }

    func stop() {
        cleanup()
        lock.lock(); bands = Array(repeating: 0, count: AudioLevels.bandCount); lock.unlock()
    }

    private func cleanup() {
        if aggregateID != kAudioObjectUnknown, let procID {
            AudioDeviceStop(aggregateID, procID)
            AudioDeviceDestroyIOProcID(aggregateID, procID)
        }
        procID = nil
        if aggregateID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregateID) }
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        if tapID != kAudioObjectUnknown, #available(macOS 14.2, *) { AudioHardwareDestroyProcessTap(tapID) }
        tapID = AudioObjectID(kAudioObjectUnknown)
        isRunning = false
    }

    private func handle(_ input: UnsafePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard let first = buffers.first, let data = first.mData else { return }
        let perBuffer = max(1, Int(first.mNumberChannels))
        let frames = Int(first.mDataByteSize) / MemoryLayout<Float>.size / perBuffer
        guard frames > 0 else { return }

        var mono = [Float](repeating: 0, count: frames)
        if buffers.count > 1 {
            for buf in buffers {
                guard let d = buf.mData else { continue }
                vDSP_vadd(mono, 1, d.assumingMemoryBound(to: Float.self), 1, &mono, 1, vDSP_Length(frames))
            }
            var scale = 1 / Float(buffers.count)
            vDSP_vsmul(mono, 1, &scale, &mono, 1, vDSP_Length(frames))
        } else {
            let p = data.assumingMemoryBound(to: Float.self)
            for f in 0..<frames {
                var sum: Float = 0
                for c in 0..<perBuffer { sum += p[f * perBuffer + c] }
                mono[f] = sum / Float(perBuffer)
            }
        }

        var peak: Float = 0
        vDSP_maxmgv(mono, 1, &peak, vDSP_Length(frames))
        guard let levels = analyzer.push(mono) else { return }
        lock.lock()
        bands = levels
        if peak > 0.0005 { heardAt = Date() }
        lock.unlock()
    }

    /// Core Audio process objects that belong to Spotify (the app and its helpers).
    private static func spotifyProcessObjects() -> [AudioObjectID] {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.filter { bundleID(of: $0)?.hasPrefix("com.spotify.client") == true }
    }

    private static func bundleID(of object: AudioObjectID) -> String? {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyBundleID,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value) == noErr,
              let s = value?.takeRetainedValue() else { return nil }
        return s as String
    }
}

// MARK: - FFT

/// Turns a stream of mono samples into 7 log-spaced band levels (0...1).
final class BandAnalyzer {
    var sampleRate: Float = 48_000
    private let fftSize = 2048
    private lazy var log2n = vDSP_Length(log2(Float(fftSize)))
    private lazy var fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))
    private lazy var window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: fftSize, isHalfWindow: false)
    private var ring = [Float]()
    private var peak: Float = 0.5
    private var bands = [Float](repeating: 0, count: AudioLevels.bandCount)

    /// Band edges in Hz: bass on the left, treble on the right.
    private let edges: [Float] = [40, 110, 260, 600, 1_400, 3_200, 7_000, 14_000]

    func push(_ samples: [Float]) -> [Float]? {
        ring.append(contentsOf: samples)
        if ring.count > fftSize { ring.removeFirst(ring.count - fftSize) }
        guard ring.count == fftSize else { return nil }
        bands = analyze(ring)
        return bands
    }

    private func analyze(_ samples: [Float]) -> [Float] {
        guard let setup = fftSetup else { return bands }
        let n = fftSize
        let half = n / 2
        let windowed = vDSP.multiply(samples, window)
        var real = [Float](repeating: 0, count: half)
        var imag = [Float](repeating: 0, count: half)
        var mags = [Float](repeating: 0, count: half)

        real.withUnsafeMutableBufferPointer { rp in
            imag.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                windowed.withUnsafeBytes { wb in
                    vDSP_ctoz(wb.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(half))
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvabs(&split, 1, &mags, 1, vDSP_Length(half))
            }
        }

        let binHz = sampleRate / Float(n)
        var levels = [Float](repeating: 0, count: AudioLevels.bandCount)
        for b in 0..<AudioLevels.bandCount {
            let lo = max(1, Int(edges[b] / binHz))
            let hi = min(half - 1, max(lo + 1, Int(edges[b + 1] / binHz)))
            var sum: Float = 0
            for i in lo..<hi { sum += mags[i] }
            let avg = sum / Float(hi - lo) / Float(n)
            // dB with a gentle treble tilt (higher bands carry less energy).
            let db = 20 * log10(avg + 1e-9) + Float(b) * 3
            levels[b] = min(1, max(0, (db + 70) / 48))
        }

        // Adaptive gain so quiet and loud tracks both fill the bars.
        let loudest = levels.max() ?? 0
        peak = max(loudest, peak * 0.995, 0.35)
        return levels.map { min(1, pow($0 / peak, 1.6)) }
    }
}

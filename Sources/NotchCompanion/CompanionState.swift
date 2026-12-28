import AppKit
import SwiftUI

enum Tab: String, CaseIterable, Identifiable {
    case home = "Home", lyrics = "Lyrics", shelf = "Shelf", notes = "Notes", clips = "Clips", mirror = "Mirror", settings = "Settings"
    var id: String { rawValue }
    /// Tabs on the strip; Settings opens from the button in the header.
    static let strip = allCases.filter { $0 != .settings }
}

enum Mood {
    case idle, happy, sleepy, alarmed
    var label: String {
        switch self {
        case .idle: return "ONLINE"
        case .happy: return "VIBING"
        case .sleepy: return "ZZZ"
        case .alarmed: return "LOW POWER"
        }
    }
}

enum SettingsPage: String, CaseIterable { case theme = "Theme", look = "Character", charging = "Charging", island = "Island", system = "System" }

enum OneShotKind { case shootWeb, wave }
struct OneShot: Equatable {
    let kind: OneShotKind
    let start: Date
    var duration: TimeInterval { kind == .shootWeb ? 0.33 : 0.5 }
}

struct NotchGeometry: Equatable {
    var width: CGFloat = 185
    var height: CGFloat = 32

    init() {}
    init(width: CGFloat, height: CGFloat) { self.width = width; self.height = height }
    init(screen: NSScreen) {
        if screen.safeAreaInsets.top > 0,
           let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            width = screen.frame.width - left.width - right.width
            height = screen.safeAreaInsets.top
        } else {
            // No notch (external display): draw a fake one the height of the menu bar.
            width = 185
            height = max(24, screen.frame.maxY - screen.visibleFrame.maxY)
        }
    }
    var collapsedWidth: CGFloat { width + 2 * Metrics.wing }
}

final class CompanionState: ObservableObject {
    @Published var notch = NotchGeometry()
    @Published var expanded = false
    /// Expanded content appears once the resize is mostly done (spec: compact wings stay during the transition).
    @Published var showContent = false
    @Published var tab: Tab = .home {
        didSet { if tab == .mirror && oldValue != .mirror { trigger(.wave) } }
    }
    @Published var dragHover = false
    @Published var now = Date()
    @Published var battery = BatteryInfo.read()
    @Published var idleSeconds: TimeInterval = 0
    @Published var track: Track?
    @Published var playing = false
    @Published var playhead = Playhead()
    /// Current weather where you are (approximate) and what the spider wears for it.
    @Published var weather: WeatherNow?
    var weatherMood: WeatherMood { weatherOutfits ? weather?.mood ?? .none : .none }
    private let weatherService = WeatherService()
    private var downloadsWatcher: FolderWatcher?
    private var screenshotWatcher: FolderWatcher?
    /// Thumbnail of the last caught screenshot (shown on the spider's polaroid).
    @Published var snapThumb: NSImage?
    /// After the spider catches a download, opening the notch soon after goes straight to the Shelf.
    private var lastCatch: Date?
    private var lastWeatherTag: [WeatherMood: Date] = [:]

    /// Current album art and its riso reprint (Home cover and song card).
    @Published var originalArt: NSImage?
    @Published var risoArt: NSImage?
    private var artURL: URL?

    /// Paper ticket shown briefly when a new song starts.
    @Published var songCard: SongCard?
    /// Volume ticket under the notch while the volume is being changed.
    @Published var volumeHUD: VolumeHUD?
    private let volumeWatcher = VolumeWatcher()
    private let volumeKeys = VolumeKeys()
    private var volumeClear: DispatchWorkItem?
    private var lastTrackKey: String?
    private var cardClear: DispatchWorkItem?
    @Published var lyrics: Lyrics?
    @Published var lyricsStatus: LyricsStatus = .idle
    /// Lyric ribbon under the collapsed notch (toggle in the Lyrics tab).
    @Published var showRibbon = UserDefaults.standard.object(forKey: "showRibbon") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showRibbon, forKey: "showRibbon") }
    }

    // MARK: settings
    private static func setting(_ key: String, default fallback: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) == nil ? fallback : UserDefaults.standard.bool(forKey: key)
    }
    /// Nothing shows at the notch (no spider, bars, lyrics, cards or volume ticket) until the cursor goes up to it.
    @Published var hideUntilHover = setting("hideUntilHover", default: false) {
        didSet {
            UserDefaults.standard.set(hideUntilHover, forKey: "hideUntilHover")
            if hideUntilHover { act = nil; songCard = nil; volumeHUD = nil }
        }
    }
    @Published var showSongCards = setting("showSongCards", default: true) {
        didSet { UserDefaults.standard.set(showSongCards, forKey: "showSongCards") }
    }
    /// Show the paper ticket instead of Apple's volume popup. Needs Accessibility, so it is only asked for
    /// when this is switched on. Already on where that permission was given before the switch existed.
    @Published var volumeTicket = setting("volumeTicket", default: AXIsProcessTrusted()) {
        didSet {
            UserDefaults.standard.set(volumeTicket, forKey: "volumeTicket")
            if volumeTicket { volumeKeys.start(ask: true) } else { volumeKeys.stop(); volumeHUD = nil }
        }
    }
    /// Remember copied text and pictures. Off also stops looking at the clipboard at all.
    @Published var keepClips = setting("keepClips", default: true) {
        didSet {
            UserDefaults.standard.set(keepClips, forKey: "keepClips")
            lastPasteboardCount = NSPasteboard.general.changeCount   // nothing copied while it was off
        }
    }
    /// Forgets everything copied, on screen and in the search index.
    func clearClips() {
        clips = []
        onClipsCleared?()
    }
    @Published var chargeLight = setting("chargeLight", default: true) {
        didSet { UserDefaults.standard.set(chargeLight, forKey: "chargeLight") }
    }
    @Published var chargeSound = setting("chargeSound", default: true) {
        didSet { UserDefaults.standard.set(chargeSound, forKey: "chargeSound") }
    }
    /// The avatar dropping down on its thread: wandering, waving, eating the bolt.
    @Published var showActs = setting("showActs", default: true) {
        didSet { UserDefaults.standard.set(showActs, forKey: "showActs"); if !showActs { act = nil } }
    }
    @Published var weatherOutfits = setting("weatherOutfits", default: true) {
        didSet { UserDefaults.standard.set(weatherOutfits, forKey: "weatherOutfits") }
    }
    @Published var avatar = UserDefaults.standard.string(forKey: "avatar") ?? "spider" {
        didSet { SpriteLibrary.shared.avatar = avatar; UserDefaults.standard.set(avatar, forKey: "avatar") }
    }
    @Published var coat = UserDefaults.standard.string(forKey: "coat") ?? "own" {
        didSet { SpriteLibrary.shared.coat = coat; UserDefaults.standard.set(coat, forKey: "coat") }
    }
    @Published var theme = UserDefaults.standard.string(forKey: "theme") ?? "riso" {
        willSet { Theme.use(newValue) }
        didSet {
            UserDefaults.standard.set(theme, forKey: "theme")
            guard theme != oldValue, let art = originalArt, let url = artURL else { return }
            risoArt = RisoPrint.make(from: art, key: url.absoluteString, theme: Theme.current)   // reprint the cover
        }
    }
    @Published var chargeLook = ChargeLook.load() { didSet { chargeLook.save() } }
    @Published var settingsPage = SettingsPage.theme
    /// The light style dropdown: open or not, and the style the cursor rests on.
    @Published var styleMenu = false
    @Published var styleHover: ChargeLook.Style?
    var shownLook: ChargeLook {
        var look = chargeLook
        if let styleHover { look.style = styleHover }
        return look
    }
    /// Set by the app delegate: try the sound on its own.
    var onSoundAudition: (() -> Void)?
    /// The settings come back if the notch is reopened soon after trying the light.
    private var settingsUntil = Date.distantPast

    /// Close the notch so the light is in full view, then play it.
    func tryChargeLight() {
        settingsUntil = Date().addingTimeInterval(60)
        if !debugPinnedOpen { onCloseRequest?() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.onChargerConnected?() }
    }

    /// The closed notch should look like a plain notch right now.
    var isPlain: Bool { hideUntilHover && !expanded }
    /// Nothing may pop up below the closed notch: hidden for a video, or hidden by choice.
    private var isQuiet: Bool { isHidden || hideUntilHover }

    private var lyricsKey = ""
    private var lyricsTask: Task<Void, Never>?
    @Published var oneShot: OneShot?
    @Published var shelf: [ShelfItem] = []
    @Published var clips: [Clip] = []
    @Published var notes: String = UserDefaults.standard.string(forKey: "notes") ?? "" {
        didSet { scheduleNotesSave() }
    }
    @Published var notesSaved = true
    /// VHS tape counter shown on Now Playing; advances while music plays.
    @Published var tapeSeconds = 12 * 60 + 43
    /// Start of the VHS tear effect drawn during open/close.
    @Published var glitchStart: Date?

    /// The spider's current act below the collapsed notch (swinging, or a reaction).
    @Published var act: SpiderAct?
    /// Set by the app while the notch is hidden for fullscreen.
    var isHidden = false

    var debugPinnedOpen = false

    // MARK: quick capture
    /// True while the quick-capture card is open (keeps the notch open while you type).
    @Published var capturing = false
    /// Last few captures, newest first (shown under the field).
    @Published var recentCaptures: [String] = UserDefaults.standard.stringArray(forKey: "captures") ?? []
    /// Set by the app delegate so views can close the notch / open quick capture.
    var onCloseRequest: (() -> Void)?
    var onCaptureRequest: (() -> Void)?

    func saveCapture(_ text: String) {
        let sep = notes.isEmpty || notes.hasSuffix("\n") ? "" : "\n"
        notes += sep + "- " + text + "\n"
        recentCaptures = Array(([text] + recentCaptures).prefix(3))
        UserDefaults.standard.set(recentCaptures, forKey: "captures")
        trigger(.shootWeb)   // the spider webs it into your notes
    }

    func endCapture() {
        guard capturing else { return }
        capturing = false
        onCloseRequest?()
    }
    let audio = AudioLevels()
    private let outputWatcher = OutputDeviceWatcher()
    private var nextWander = Date().addingTimeInterval(8)
    private var lastYawn = Date.distantPast
    private var actClear: DispatchWorkItem?

    private var timers: [Timer] = []
    private var lastPasteboardCount = NSPasteboard.general.changeCount
    private var notesSaveWork: DispatchWorkItem?
    /// Search keeps its index in step through these.
    var onNotesSaved: ((String) -> Void)?
    var onTextCopied: ((String) -> Void)?
    var onClipsCleared: (() -> Void)?
    var onScreenshotCaught: ((URL) -> Void)?
    private var expandWork: DispatchWorkItem?

    static let sleepyAfter: TimeInterval = 120

    var mood: Mood {
        if battery.isLow || DebugHooks.env["NOTCH_DEBUG_LOWBATTERY"] != nil { return .alarmed }
        if idleSeconds > Self.sleepyAfter { return .sleepy }
        if playing { return .happy }
        return .idle
    }

    var lowBattery: Bool { mood == .alarmed }

    /// Lyric ribbon shows under the collapsed notch while a song with synced lyrics is playing.
    var ribbonVisible: Bool {
        showRibbon && !expanded && !isQuiet && act == nil && songCard == nil && volumeHUD == nil && lyrics != nil && (track?.isPlaying ?? false || playhead.playing)
    }

    /// The Mirror tab opens taller so the camera can show a whole face.
    var expandedHeight: CGFloat {
        if capturing { return 156 }   // the capture card is short
        switch tab {
        case .mirror: return Metrics.mirrorHeight
        case .settings: return Metrics.settingsHeight
        default: return Metrics.expandedHeight
        }
    }

    // MARK: lifecycle

    func start() {
        Theme.use(theme)
        SpriteLibrary.shared.avatar = avatar
        SpriteLibrary.shared.coat = coat
        loadShelf()
        audio.onActiveChange = { [weak self] active in self?.playing = active }
        audio.start()

        every(1) { [weak self] in
            guard let self else { return }
            // Each of these redraws the notch, so while it's closed only say when something visible changes.
            let now = Date(), idle = IdleClock.seconds()
            if self.expanded || !Calendar.current.isDate(now, equalTo: self.now, toGranularity: .minute) { self.now = now }
            if (idle > Self.sleepyAfter) != (self.idleSeconds > Self.sleepyAfter) || (idle < 120) != (self.idleSeconds < 120) {
                self.idleSeconds = idle
            }
            if self.playing { self.tapeSeconds += 1 }
            self.scheduleActs()
        }
        every(2) { [weak self] in self?.updateBattery() }
        powerWatcher.onChange = { [weak self] in self?.updateBattery() }   // react to the charger right away
        powerWatcher.start()
        // Ask every second while music plays or the notch is open, otherwise every five. Spotify and Music
        // also announce play, pause and new songs, so those still show right away.
        every(1) { [weak self] in
            guard let self else { return }
            self.trackAge += 1
            if self.audio.trackPlaying || self.expanded || self.trackAge >= 5 { self.refreshTrack() }
        }
        for name in ["com.spotify.client.PlaybackStateChanged", "com.apple.Music.playerInfo"] {
            DistributedNotificationCenter.default().addObserver(forName: .init(name), object: nil, queue: .main) { [weak self] _ in
                self?.refreshTrack()
            }
        }
        every(0.5) { [weak self] in self?.checkPasteboard() }
        refreshTrack()

        // Test runs (any NOTCH_DEBUG_* variable) skip the real late-night yawn unless it's the act being tested.
        let env = DebugHooks.env
        if env.keys.contains(where: { $0.hasPrefix("NOTCH_DEBUG") }) && env["NOTCH_DEBUG_ACT"] != "yawn" {
            lastYawn = .distantFuture
        }

        weatherService.onUpdate = { [weak self] w in self?.updateWeather(w) }
        weatherService.start()

        // Catch finished downloads. Debug: NOTCH_DEBUG_CATCH_DIR watches another folder instead.
        let downloads = env["NOTCH_DEBUG_CATCH_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        if let downloads {
            let watcher = FolderWatcher(url: downloads) { [weak self] file in self?.caught(file) }
            watcher.start()
            downloadsWatcher = watcher
        }

        // Catch new screenshots. Debug: NOTCH_DEBUG_SHOT_DIR watches another folder instead.
        let shots = env["NOTCH_DEBUG_SHOT_DIR"].map { URL(fileURLWithPath: $0) } ?? Screenshots.folder
        if let shots, shots.standardizedFileURL != downloads?.standardizedFileURL {
            let watcher = FolderWatcher(url: shots, instant: true) { [weak self] file in
                if Screenshots.isScreenshot(file) { self?.snapped(file) }   // ignore other Desktop files
            }
            watcher.start()
            screenshotWatcher = watcher
        }

        outputWatcher.onBluetoothConnected = { [weak self] name in self?.perform(.hello(name)) }
        outputWatcher.start()

        volumeWatcher.onChange = { [weak self] level, muted in self?.showVolume(level, muted: muted) }
        volumeWatcher.start()
        // Take over the volume keys so the notch ticket replaces Apple's popup. While the notch is
        // open, hidden for a show, or the output has no adjustable volume, macOS handles them as usual.
        volumeKeys.shouldHandle = { [weak self] in
            guard let self else { return false }
            return self.volumeTicket && !self.expanded && !self.isQuiet && self.volumeWatcher.canSetVolume
        }
        volumeKeys.perform = { [weak self] key, fine in self?.volumeKey(key, fine: fine) }
        if volumeTicket { volumeKeys.start(ask: false) }

        if env["NOTCH_DEBUG_CARD"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self else { return }
                self.nextWander = .distantFuture
                self.showSongCard(for: self.track ?? Track(app: "Spotify", title: "Easy Lover", artist: "Philip Bailey", isPlaying: true))
            }
        }

        if let page = env["NOTCH_DEBUG_PAGE"], let p = SettingsPage.allCases.first(where: { $0.rawValue.lowercased() == page }) { settingsPage = p }
        if env["NOTCH_DEBUG_MENU"] == "1" { styleMenu = true }
        // Debug: NOTCH_DEBUG_CHARGE=1 plays the charger effect shortly after launch.
        if env["NOTCH_DEBUG_CHARGE"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.chargerConnected() }
        }

        // Debug: NOTCH_DEBUG_ACT=swing|cross|munch|hello|yawn|low plays that act shortly after launch.
        if let debug = DebugHooks.env["NOTCH_DEBUG_ACT"] {
            let kind: ActKind? = [
                "swing": .wander(traverse: false), "cross": .wander(traverse: true), "munch": .munch,
                "hello": .hello("AirPods Pro"), "yawn": .yawn("it's 1:12 am. sleep?"), "low": .lowBattery,
            ][debug]
            if let kind { DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.perform(kind) } }
            nextWander = .distantFuture
        }
    }

    // MARK: volume

    func showVolume(_ level: Float, muted: Bool) {
        guard volumeTicket, !expanded, !isQuiet else { return }   // open notch / watching a show: stay out of the way
        let now = Date()
        if var hud = volumeHUD, now.timeIntervalSince(hud.lastChange) < VolumeHUD.hold + VolumeHUD.fold * 0.5 {
            hud.level = level; hud.muted = muted; hud.lastChange = now   // keys still coming: update in place
            volumeHUD = hud
        } else {
            volumeHUD = VolumeHUD(level: level, muted: muted, start: now, lastChange: now)
        }
        volumeClear?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.volumeHUD = nil }
        volumeClear = work
        DispatchQueue.main.asyncAfter(deadline: .now() + VolumeHUD.hold + VolumeHUD.fold + 0.05, execute: work)
    }

    private func volumeKey(_ key: VolumeKeys.Key, fine: Bool) {
        guard let now = volumeWatcher.read() else { return }
        let step: Float = fine ? 1 / 64 : 1 / 16
        switch key {
        case .up:
            // Snap to the step grid so 16 presses always go 0 -> 100.
            volumeWatcher.setVolume(((now.volume + step) / step).rounded() * step)
        case .down:
            volumeWatcher.setVolume(((now.volume - step) / step).rounded() * step)
        case .mute:
            volumeWatcher.setMuted(!now.muted)
        }
        // Show it even when nothing changed (already at 0 or 100), so the press gets feedback.
        if let after = volumeWatcher.read() { showVolume(after.volume, muted: after.muted) }
    }

    // MARK: spider acts

    /// Asks the app to show the notch over a fullscreen window for this many seconds.
    var onPeekRequest: ((TimeInterval) -> Void)?

    func perform(_ kind: ActKind, tries: Int = 0) {
        guard !hideUntilHover, showActs || kind.isCatch || kind.isSnap else { return }
        if isHidden {
            // Fullscreen: stay out of the way, except a screenshot or download pops in briefly.
            guard kind.isCatch || kind.isSnap, let peek = onPeekRequest else { return }
            peek(SpiderAct(kind: kind, start: Date()).duration + 0.4)
            guard !isHidden else { return }
        }
        if expanded {
            // Notch is open: catches wait (up to ~20 s) for it to close instead of getting lost.
            if (kind.isCatch || kind.isSnap), tries < 40 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.perform(kind, tries: tries + 1) }
            }
            return
        }
        if let card = songCard, !(kind.isCatch || kind.isSnap) {
            // A song card is showing: drop idle swings, hold reactions until it folds away.
            // (A fresh screenshot or download is more urgent, so it goes first.)
            if case .wander = kind { return }
            let wait = SongCard.duration - Date().timeIntervalSince(card.start) + 0.1
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0.1, wait)) { [weak self] in self?.perform(kind) }
            return
        }
        if kind.isCatch || kind.isSnap { songCard = nil }   // fold the ticket away for the catch
        if let current = act, Date().timeIntervalSince(current.start) < current.duration {
            // Reactions may interrupt an idle swing; otherwise wait for the current act.
            guard case .wander = current.kind, kind != current.kind else { return }
            if case .wander = kind { return }
        }
        let new = SpiderAct(kind: kind, start: Date())
        act = new
        actClear?.cancel()
        let work = DispatchWorkItem { [weak self] in if self?.act == new { self?.act = nil } }
        actClear = work
        DispatchQueue.main.asyncAfter(deadline: .now() + new.duration, execute: work)
    }

    /// A sleepy nudge after midnight. (Random idle swings below the notch were turned off
    /// on request; the spider only drops down to react to something.)
    private func scheduleActs() {
        let now = Date()
        let hour = Calendar.current.component(.hour, from: now)
        if hour < 5, idleSeconds < 120, now.timeIntervalSince(lastYawn) > 40 * 60 {
            lastYawn = now
            let f = DateFormatter(); f.dateFormat = "h:mm a"
            perform(.yawn("it's \(f.string(from: now).lowercased()). sleep?"))
        }
    }

    /// A download finished: put it on the Shelf and let the spider show it off.
    private func caught(_ file: URL) {
        // If screenshots are saved into Downloads, treat them as screenshots.
        if Screenshots.isScreenshot(file) { snapped(file); return }
        Log.write("caught a new download")
        addToShelf(file)
        lastCatch = Date()
        perform(.caught(file.lastPathComponent))
    }

    /// A new screenshot: put it on the Shelf and have the spider hold up a polaroid of it.
    private func snapped(_ file: URL) {
        Log.write("caught a new screenshot")
        onScreenshotCaught?(file)
        addToShelf(file)
        lastCatch = Date()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let thumb = Screenshots.thumbnail(file)
            DispatchQueue.main.async {
                self?.snapThumb = thumb
                self?.perform(.snapped)
            }
        }
    }

    /// A photo strip came out of the booth: shelf it, and the spider shows it off once the notch closes.
    func boothSaved(_ file: URL, image: CGImage) {
        Log.write("booth: saved strip \(file.lastPathComponent)")
        if DebugHooks.env["NOTCH_DEBUG_BOOTH_DIR"] == nil { addToShelf(file) }
        snapThumb = NSImage(cgImage: image, size: NSSize(width: image.width / 3, height: image.height / 3))
        perform(.snapped)
    }

    /// Store the weather; when the outfit changes, drop down and say so (at most every 3 hours per kind).
    private func updateWeather(_ w: WeatherNow) {
        let old = weatherMood
        weather = w
        let mood = w.mood
        guard mood != old, mood != .none, let tag = mood.tag else { return }
        if let last = lastWeatherTag[mood], Date().timeIntervalSince(last) < 3 * 3600 { return }
        lastWeatherTag[mood] = Date()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.perform(.weather(tag)) }
    }

    /// Set by the app delegate: plays the line of light gliding to the notch.
    var onChargerConnected: (() -> Void)?
    private let powerWatcher = PowerWatcher()

    /// Light shoots up to the notch, then the spider drops down to eat the bolt as it lands.
    private func chargerConnected() {
        guard !isHidden else { return }   // watching a video: stay out of the way
        guard chargeLight || chargeSound else { perform(.munch); return }
        onChargerConnected?()
        DispatchQueue.main.asyncAfter(deadline: .now() + chargeLook.hit) { [weak self] in
            guard let self, self.battery.onAC else { return }
            self.perform(.munch)
        }
    }

    private func updateBattery() {
        let old = battery
        let new = BatteryInfo.read()
        guard new != old else { return }
        battery = new
        guard new.hasBattery else { return }
        if new.onAC && !old.onAC { chargerConnected() }
        if !new.onAC && new.level <= 20 && (old.level > 20 || old.onAC) { perform(.lowBattery) }
    }

    private func every(_ interval: TimeInterval, _ block: @escaping () -> Void) {
        let t = Timer(timeInterval: interval, repeats: true) { _ in block() }
        t.tolerance = interval * 0.1   // lets macOS wake up once for several timers
        RunLoop.main.add(t, forMode: .common)
        timers.append(t)
    }

    /// Spring for the notch shell; slightly bouncy on open, settled on close.
    static let openSpring = Animation.spring(response: 0.36, dampingFraction: 0.78)
    static let closeSpring = Animation.spring(response: 0.3, dampingFraction: 0.95)
    static let tabSpring = Animation.spring(response: 0.32, dampingFraction: 0.86)

    func setExpanded(_ value: Bool) {
        expandWork?.cancel()
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if value {
            now = Date()
            refreshTrack()
            if tab == .settings && !debugPinnedOpen && Date() > settingsUntil { tab = .home }   // settings doesn't stick
            act = nil        // the spider climbs back in when the panel opens
            songCard = nil
            if let c = lastCatch, Date().timeIntervalSince(c) < 60 { tab = .shelf }
            lastCatch = nil
            if !reduce {
                // Short VHS tear on open only.
                let started = Date()
                glitchStart = started
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                    if self?.glitchStart == started { self?.glitchStart = nil }
                }
            }
            withAnimation(reduce ? nil : Self.openSpring) { expanded = true }
            // Contents start fading in while the shell is still growing.
            let work = DispatchWorkItem { [weak self] in
                withAnimation(reduce ? nil : .easeOut(duration: 0.22)) { self?.showContent = true }
            }
            expandWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + (reduce ? 0 : 0.07), execute: work)
        } else {
            withAnimation(reduce ? nil : .easeIn(duration: 0.09)) { showContent = false }
            withAnimation(reduce ? nil : Self.closeSpring) { expanded = false }
        }
    }

    func trigger(_ kind: OneShotKind) {
        oneShot = OneShot(kind: kind, start: Date())
    }

    // MARK: music

    /// Seconds since the player was last asked.
    private var trackAge = 0

    private func refreshTrack() {
        trackAge = 0
        MediaBridge.fetch { [weak self] t, position in
            guard let self else { return }
            if self.track != t { self.track = t }
            self.audio.trackPlaying = t?.isPlaying ?? false
            self.updatePlayhead(position: position, playing: t?.isPlaying ?? false)
            self.loadLyricsIfNeeded(for: t)
            self.announceIfNewSong(t)
            self.loadArtIfNeeded(t)
        }
    }

    /// Loads the cover and prints the riso version off the main thread.
    private func loadArtIfNeeded(_ t: Track?) {
        let url = t?.artworkURL
        guard url != artURL else { return }
        artURL = url
        guard let url else { originalArt = nil; risoArt = nil; return }
        let look = Theme.current
        Task { [weak self] in
            let (art, riso) = await Self.prepareArt(url, look)
            await MainActor.run {
                guard let self, self.artURL == url else { return }
                self.originalArt = art
                self.risoArt = riso
            }
        }
    }

    static func prepareArt(_ url: URL?, _ look: ThemeColors) async -> (NSImage?, NSImage?) {
        let art = await ArtLoader.load(url)
        guard let art, let url else { return (art, nil) }
        let riso = await Task.detached(priority: .userInitiated) {
            RisoPrint.make(from: art, key: url.absoluteString, theme: look)
        }.value
        return (art, riso)
    }

    /// Shows a song card when the track changes (not for the song already playing at launch).
    private func announceIfNewSong(_ t: Track?) {
        guard let t, !t.title.isEmpty else { return }
        let key = "\(t.title)|\(t.artist)"
        guard key != lastTrackKey else { return }
        let firstSeen = lastTrackKey == nil
        lastTrackKey = key
        guard !firstSeen, t.isPlaying else { return }
        showSongCard(for: t)
    }

    func showSongCard(for t: Track) {
        let key = "\(t.title)|\(t.artist)"
        let look = Theme.current
        Task { [weak self] in
            let (art, riso) = await Self.prepareArt(t.artworkURL, look)
            await MainActor.run {
                guard let self, self.lastTrackKey == key || self.lastTrackKey == nil,
                      self.showSongCards, !self.expanded, !self.isQuiet else { return }
                let card = SongCard(title: t.title, artist: t.artist, art: riso ?? art, start: Date())
                self.act = nil
                self.songCard = card
                self.cardClear?.cancel()
                let work = DispatchWorkItem { [weak self] in if self?.songCard == card { self?.songCard = nil } }
                self.cardClear = work
                DispatchQueue.main.asyncAfter(deadline: .now() + SongCard.duration, execute: work)
            }
        }
    }

    /// Keeps the extrapolated playhead smooth; only snaps on seeks, pauses or drift.
    private func updatePlayhead(position: Double, playing: Bool) {
        // Debug: NOTCH_DEBUG_LYRIC_LINE=n simulates playback starting just before lyric line n.
        if let n = DebugHooks.env["NOTCH_DEBUG_LYRIC_LINE"].flatMap(Int.init) {
            if let lines = lyrics?.lines, !playhead.playing, n < lines.count {
                playhead = Playhead(position: lines[n].start - 0.2, at: Date(), playing: true)
            }
            return
        }
        let now = Date()
        let predicted = playhead.time(at: now)
        if playing != playhead.playing || abs(predicted - position) > 0.3 {
            playhead = Playhead(position: position, at: now, playing: playing)
        }
    }

    private func loadLyricsIfNeeded(for track: Track?) {
        // Debug: NOTCH_DEBUG_LYRICS_FILE=<lrclib lyricsfile> uses local lyrics instead of fetching.
        if let path = DebugHooks.env["NOTCH_DEBUG_LYRICS_FILE"] {
            if lyrics == nil, let text = try? String(contentsOfFile: path, encoding: .utf8) {
                lyrics = LyricsService.parseLyricsFile(text)
                lyricsStatus = lyrics == nil ? .notFound : .found
            }
            return
        }
        guard let track, !track.title.isEmpty else {
            if lyricsKey != "" { lyricsKey = ""; lyrics = nil; lyricsStatus = .idle }
            return
        }
        let key = LyricsService.key(title: track.title, artist: track.artist, duration: track.duration)
        guard key != lyricsKey else { return }
        lyricsKey = key
        lyrics = nil
        lyricsStatus = .loading
        lyricsTask?.cancel()
        lyricsTask = Task { [weak self] in
            let (lyrics, status) = await LyricsService.load(title: track.title, artist: track.artist,
                                                           album: track.album, duration: track.duration)
            await MainActor.run {
                guard let self, self.lyricsKey == key else { return }
                self.lyrics = lyrics
                self.lyricsStatus = status
            }
        }
    }

    func media(_ cmd: String) {
        guard let app = track?.app else { return }
        MediaBridge.command(app, cmd)
        if cmd == "playpause", track != nil {
            track?.isPlaying.toggle()
            audio.trackPlaying = track?.isPlaying ?? false
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.refreshTrack() }
    }

    // MARK: clipboard

    private static let skippedTypes: Set<String> = [
        "org.nspasteboard.ConcealedType",   // password managers
        "org.nspasteboard.TransientType",
        "org.nspasteboard.AutoGeneratedType",
        "com.agilebits.onepassword",
    ]

    /// Copied text that looks like a credential: private keys, common API key/token prefixes,
    /// or a single long random-looking token. Such text is left out of clipboard history.
    static func looksLikeSecret(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.contains("-----BEGIN") && t.contains("PRIVATE KEY") { return true }
        let patterns = [
            #"\b(sk|pk|rk)[-_](live|test|proj|ant)?[-_]?[A-Za-z0-9_\-]{16,}"#,   // OpenAI / Stripe / Anthropic style
            #"\b(ghp|gho|ghu|ghs|ghr|github_pat)_[A-Za-z0-9_]{20,}"#,             // GitHub
            #"\bxox[abpors]-[A-Za-z0-9-]{10,}"#,                                   // Slack
            #"\bAKIA[0-9A-Z]{16}\b"#,                                             // AWS access key
            #"\bAIza[0-9A-Za-z_\-]{35}\b"#,                                      // Google API key
            #"\beyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}"#, // JWT
        ]
        if patterns.contains(where: { t.range(of: $0, options: .regularExpression) != nil }) { return true }
        // One long word mixing letters and digits with no spaces (generated passwords, raw tokens), not a link or path.
        if t.count >= 24, t.count <= 200, !t.contains(where: \.isWhitespace),
           !t.contains("/"), !t.contains("."),
           t.contains(where: \.isNumber), t.contains(where: \.isLetter),
           t.contains(where: \.isUppercase), t.contains(where: \.isLowercase) { return true }
        return false
    }

    private func checkPasteboard() {
        guard keepClips else { return }
        let pb = NSPasteboard.general
        guard pb.changeCount != lastPasteboardCount else { return }
        lastPasteboardCount = pb.changeCount
        let types = Set((pb.types ?? []).map(\.rawValue))
        guard types.isDisjoint(with: Self.skippedTypes) else { return }

        var clip: Clip?
        if let text = pb.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if clips.first?.text == text { return }
            if Self.looksLikeSecret(text) { return }   // never keep copied keys/tokens in history or on disk
            clip = Clip(text: text)
            onTextCopied?(text)
        } else if pb.canReadItem(withDataConformingToTypes: [NSPasteboard.PasteboardType.png.rawValue, NSPasteboard.PasteboardType.tiff.rawValue]),
                  let img = NSImage(pasteboard: pb) {
            clip = Clip(image: img)
        }
        guard let clip else { return }
        let pinned = clips.filter(\.pinned)
        let recent = clips.filter { !$0.pinned }
        clips = pinned + Array(([clip] + recent).prefix(8))
        trigger(.shootWeb)
    }

    func recopy(_ clip: Clip) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if let t = clip.text { pb.setString(t, forType: .string) }
        else if let img = clip.image { pb.writeObjects([img]) }
        lastPasteboardCount = pb.changeCount   // don't re-add our own copy
    }

    func togglePin(_ clip: Clip) {
        guard let i = clips.firstIndex(where: { $0.id == clip.id }) else { return }
        clips[i].pinned.toggle()
        clips = clips.filter(\.pinned) + clips.filter { !$0.pinned }
    }

    // MARK: shelf

    /// Newest first: a new file (or one dropped again) goes to the front.
    func addToShelf(_ url: URL) {
        shelf.removeAll { $0.url == url }
        shelf.insert(ShelfItem(url: url), at: 0)
        saveShelf()
        trigger(.shootWeb)
    }

    func removeFromShelf(_ item: ShelfItem) {
        shelf.removeAll { $0.url == item.url }
        saveShelf()
    }

    func clearShelf() { shelf.removeAll(); saveShelf() }

    private func saveShelf() {
        UserDefaults.standard.set(shelf.map(\.url.path), forKey: "shelf")
    }

    private func loadShelf() {
        let d = UserDefaults.standard
        var paths = d.stringArray(forKey: "shelf") ?? []
        // Older builds saved the shelf oldest first; flip it once.
        if !d.bool(forKey: "shelfNewestFirst") {
            paths.reverse()
            d.set(paths, forKey: "shelf")
            d.set(true, forKey: "shelfNewestFirst")
        }
        shelf = paths.map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
            .map { ShelfItem(url: $0) }
    }

    // MARK: notes

    private func scheduleNotesSave() {
        notesSaved = false
        notesSaveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            UserDefaults.standard.set(self.notes, forKey: "notes")
            self.notesSaved = true
            self.onNotesSaved?(self.notes)
        }
        notesSaveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }
}

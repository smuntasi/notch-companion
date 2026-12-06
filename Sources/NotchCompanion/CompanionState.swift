import AppKit
import SwiftUI

enum Tab: String, CaseIterable, Identifiable {
    case home = "Home", lyrics = "Lyrics", shelf = "Shelf", notes = "Notes", clips = "Clips", mirror = "Mirror"
    var id: String { rawValue }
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
    var weatherMood: WeatherMood { weather?.mood ?? .none }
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
    private var lastTrackKey: String?
    private var cardClear: DispatchWorkItem?
    @Published var lyrics: Lyrics?
    @Published var lyricsStatus: LyricsStatus = .idle
    /// Lyric ribbon under the collapsed notch (toggle in the Lyrics tab).
    @Published var showRibbon = UserDefaults.standard.object(forKey: "showRibbon") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showRibbon, forKey: "showRibbon") }
    }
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
    var onScreenshotCaught: ((URL) -> Void)?
    private var expandWork: DispatchWorkItem?

    static let sleepyAfter: TimeInterval = 120

    var mood: Mood {
        if battery.isLow || ProcessInfo.processInfo.environment["NOTCH_DEBUG_LOWBATTERY"] != nil { return .alarmed }
        if idleSeconds > Self.sleepyAfter { return .sleepy }
        if playing { return .happy }
        return .idle
    }

    var lowBattery: Bool { mood == .alarmed }

    /// Lyric ribbon shows under the collapsed notch while a song with synced lyrics is playing.
    var ribbonVisible: Bool {
        showRibbon && !expanded && !isHidden && act == nil && songCard == nil && lyrics != nil && (track?.isPlaying ?? false || playhead.playing)
    }

    /// The Mirror tab opens taller so the camera can show a whole face.
    var expandedHeight: CGFloat {
        if capturing { return 156 }   // the capture card is short
        return tab == .mirror ? Metrics.mirrorHeight : Metrics.expandedHeight
    }

    // MARK: lifecycle

    func start() {
        loadShelf()
        audio.onActiveChange = { [weak self] active in self?.playing = active }
        audio.start()

        every(1) { [weak self] in
            guard let self else { return }
            self.now = Date()
            self.idleSeconds = IdleClock.seconds()
            if self.playing { self.tapeSeconds += 1 }
            self.scheduleActs()
        }
        every(2) { [weak self] in self?.updateBattery() }
        every(1) { [weak self] in self?.refreshTrack() }
        every(0.5) { [weak self] in self?.checkPasteboard() }
        refreshTrack()

        // Test runs (any NOTCH_DEBUG_* variable) skip the real late-night yawn unless it's the act being tested.
        let env = ProcessInfo.processInfo.environment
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

        if env["NOTCH_DEBUG_CARD"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self else { return }
                self.nextWander = .distantFuture
                self.showSongCard(for: self.track ?? Track(app: "Spotify", title: "Easy Lover", artist: "Philip Bailey", isPlaying: true))
            }
        }

        // Debug: NOTCH_DEBUG_ACT=swing|cross|munch|hello|yawn|low plays that act shortly after launch.
        if let debug = ProcessInfo.processInfo.environment["NOTCH_DEBUG_ACT"] {
            let kind: ActKind? = [
                "swing": .wander(traverse: false), "cross": .wander(traverse: true), "munch": .munch,
                "hello": .hello("AirPods Pro"), "yawn": .yawn("it's 1:12 am. sleep?"), "low": .lowBattery,
            ][debug]
            if let kind { DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.perform(kind) } }
            nextWander = .distantFuture
        }
    }

    // MARK: spider acts

    /// Asks the app to show the notch over a fullscreen window for this many seconds.
    var onPeekRequest: ((TimeInterval) -> Void)?

    func perform(_ kind: ActKind, tries: Int = 0) {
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

    /// Idle swings every 25-50 s, and a sleepy nudge after midnight.
    private func scheduleActs() {
        let now = Date()
        if now >= nextWander {
            nextWander = now.addingTimeInterval(.random(in: 25...50))
            if mood != .sleepy && !ribbonVisible && songCard == nil { perform(.wander(traverse: Bool.random())) }
        }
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
        if ProcessInfo.processInfo.environment["NOTCH_DEBUG_BOOTH_DIR"] == nil { addToShelf(file) }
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

    private func updateBattery() {
        let old = battery
        let new = BatteryInfo.read()
        guard new != old else { return }
        battery = new
        guard new.hasBattery else { return }
        if new.onAC && !old.onAC { perform(.munch) }
        if !new.onAC && new.level <= 20 && (old.level > 20 || old.onAC) { perform(.lowBattery) }
    }

    private func every(_ interval: TimeInterval, _ block: @escaping () -> Void) {
        let t = Timer(timeInterval: interval, repeats: true) { _ in block() }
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

    private func refreshTrack() {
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
        Task { [weak self] in
            let (art, riso) = await Self.prepareArt(url)
            await MainActor.run {
                guard let self, self.artURL == url else { return }
                self.originalArt = art
                self.risoArt = riso
            }
        }
    }

    static func prepareArt(_ url: URL?) async -> (NSImage?, NSImage?) {
        let art = await ArtLoader.load(url)
        guard let art, let url else { return (art, nil) }
        let riso = await Task.detached(priority: .userInitiated) {
            RisoPrint.make(from: art, key: url.absoluteString)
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
        Task { [weak self] in
            let (art, riso) = await Self.prepareArt(t.artworkURL)
            await MainActor.run {
                guard let self, self.lastTrackKey == key || self.lastTrackKey == nil,
                      !self.expanded, !self.isHidden else { return }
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
        if let n = ProcessInfo.processInfo.environment["NOTCH_DEBUG_LYRIC_LINE"].flatMap(Int.init) {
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
        if let path = ProcessInfo.processInfo.environment["NOTCH_DEBUG_LYRICS_FILE"] {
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

    func addToShelf(_ url: URL) {
        guard !shelf.contains(where: { $0.url == url }) else { return }
        shelf.append(ShelfItem(url: url))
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
        let paths = UserDefaults.standard.stringArray(forKey: "shelf") ?? []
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

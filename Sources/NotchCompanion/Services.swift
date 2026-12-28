import ImageIO
import UniformTypeIdentifiers
import AppKit
import IOKit.ps

// MARK: - Battery

struct BatteryInfo: Equatable {
    var level: Int = 100
    var charging = false
    var onAC = true
    var hasBattery = false

    var isLow: Bool { hasBattery && level <= 20 && !onAC }
    var statusText: String {
        if !hasBattery { return "AC power" }
        if charging { return "Charging" }
        if onAC { return "Plugged in" }
        return "On battery"
    }

    static func read() -> BatteryInfo {
        guard let snap = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(snap)?.takeRetainedValue() as? [CFTypeRef] else {
            return BatteryInfo()
        }
        for source in list {
            guard let desc = IOPSGetPowerSourceDescription(snap, source)?.takeUnretainedValue() as? [String: Any],
                  (desc[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            let cur = desc[kIOPSCurrentCapacityKey] as? Int ?? 0
            let max = desc[kIOPSMaxCapacityKey] as? Int ?? 100
            return BatteryInfo(level: max > 0 ? Int((Double(cur) / Double(max) * 100).rounded()) : cur,
                               charging: desc[kIOPSIsChargingKey] as? Bool ?? false,
                               onAC: (desc[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue,
                               hasBattery: true)
        }
        return BatteryInfo()
    }
}

// MARK: - Idle time

enum IdleClock {
    static func seconds() -> TimeInterval {
        let types: [CGEventType] = [.mouseMoved, .keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel, .flagsChanged]
        return types.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 0
    }
}

// MARK: - Now playing (Spotify / Apple Music via AppleScript)

struct Track: Equatable {
    var app: String
    var title: String
    var artist: String
    var isPlaying: Bool
    var artworkURL: URL?
    var album: String = ""
    var duration: Double = 0      // seconds
    var id: String = ""
}

/// Where playback is: the reported position and when it was read, so views can extrapolate smoothly.
struct Playhead: Equatable {
    var position: Double = 0
    var at: Date = .distantPast
    var playing = false
    func time(at now: Date) -> Double { playing ? position + now.timeIntervalSince(at) : position }
}

enum MediaBridge {
    /// NSAppleScript is not thread-safe, so every script runs on this one serial queue.
    static let queue = DispatchQueue(label: "notch.media")
    /// Last AppleScript error number (read on `queue`), e.g. -1743 when Automation access is off.
    static var lastError: Int?
    private static var lastSummary = ""

    /// Compiled once each and reused (only on `queue`): compiling is the slow part, and macOS scans every new script.
    private static var compiled: [String: NSAppleScript] = [:]

    private static func run(_ source: String) -> String? {
        var err: NSDictionary?
        guard let script = compiled[source] ?? NSAppleScript(source: source) else { return nil }
        compiled[source] = script
        let out = script.executeAndReturnError(&err)
        if let err {
            // -1743 = not allowed to control the app (Automation permission), -600 = app not running.
            Log.write("AppleScript error \(err[NSAppleScript.errorNumber] ?? "?"): \(err[NSAppleScript.errorMessage] ?? "")")
            lastError = err[NSAppleScript.errorNumber] as? Int
            return nil
        }
        lastError = nil
        return out.stringValue
    }

    private static func isRunning(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    private static func query(app: String, artwork: Bool) -> (Track, Double)? {
        let art = artwork ? "& \"||\" & (artwork url of current track)" : ""
        let src = """
        tell application "\(app)"
            try
                set playerStatus to (player state as string)
                set songInfo to playerStatus & "||" & (name of current track) & "||" & (artist of current track)
                set songInfo to songInfo & "||" & (album of current track) & "||" & ((duration of current track) as string)
                set songInfo to songInfo & "||" & ((player position) as string) & "||" & ((id of current track) as string)
                return songInfo \(art)
            on error
                return ""
            end try
        end tell
        """
        guard let r = run(src), !r.isEmpty else { return nil }
        let parts = r.components(separatedBy: "||")
        guard parts.count >= 7 else { return nil }
        // Numbers come back in the user's locale ("12,5" in some regions).
        func num(_ s: String) -> Double { Double(s.replacingOccurrences(of: ",", with: ".")) ?? 0 }
        var duration = num(parts[4])
        if app == "Spotify" { duration /= 1000 }   // Spotify reports milliseconds, Music seconds
        let track = Track(app: app, title: parts[1], artist: parts[2],
                          isPlaying: parts[0] == "playing",
                          artworkURL: parts.count > 7 ? URL(string: parts[7]) : nil,
                          album: parts[3], duration: duration, id: parts[6])
        return (track, num(parts[5]))
    }

    /// Only talks to apps that are already running, so it never launches Spotify/Music.
    static func fetch(completion: @escaping (Track?, Double) -> Void) {
        queue.async {
            var found: [(Track, Double)] = []
            if isRunning("com.spotify.client"), let t = query(app: "Spotify", artwork: true) { found.append(t) }
            if isRunning("com.apple.Music"), let t = query(app: "Music", artwork: false) { found.append(t) }
            let pick = found.first(where: { $0.0.isPlaying }) ?? found.first
            let best = pick?.0
            let summary = "media: spotifyRunning=\(isRunning("com.spotify.client")) musicRunning=\(isRunning("com.apple.Music")) track=\(best.map { "\($0.app) \($0.isPlaying ? "playing" : "paused")" } ?? "none") err=\(lastError.map(String.init) ?? "none")"
            if summary != lastSummary { lastSummary = summary; Log.write(summary) }
            DispatchQueue.main.async { completion(best, pick?.1 ?? 0) }
        }
    }

    static func command(_ app: String, _ cmd: String) {
        queue.async { _ = run("tell application \"\(app)\" to \(cmd)") }
    }
}

// MARK: - Clipboard

struct Clip: Identifiable, Equatable {
    let id = UUID()
    var text: String?
    var image: NSImage?
    var date = Date()
    var pinned = false

    static func == (a: Clip, b: Clip) -> Bool { a.id == b.id && a.pinned == b.pinned }
}

// MARK: - Shelf

struct ShelfItem: Identifiable, Equatable {
    var id: URL { url }
    let url: URL
    var name: String { url.lastPathComponent }
    var sizeText: String {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
        if values?.isDirectory == true { return "Folder" }
        guard let size = values?.fileSize else { return "" }
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }
    var icon: NSImage { NSWorkspace.shared.icon(forFile: url.path) }
    var isImage: Bool { (UTType(filenameExtension: url.pathExtension)?.conforms(to: .image)) ?? false }
}

/// Shelf image previews, decoded off the main thread once and kept in memory.
enum ShelfThumbnails {
    private static let cache = NSCache<NSURL, NSImage>()

    static func cached(_ url: URL) -> NSImage? { cache.object(forKey: url as NSURL) }

    static func load(_ url: URL) async -> NSImage? {
        if let hit = cached(url) { return hit }
        let image = await Task.detached(priority: .utility) { () -> NSImage? in
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 240,
                kCGImageSourceCreateThumbnailWithTransform: true,
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }.value
        if let image { cache.setObject(image, forKey: url as NSURL) }
        return image
    }
}

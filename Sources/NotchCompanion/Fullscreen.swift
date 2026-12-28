import AppKit
import IOKit.pwr_mgt

// Private SkyLight calls (the same ones window managers use) to read the current Space's type.
// Space type 4 = a fullscreen Space: a fullscreen app, or fullscreen video in Safari/Chrome/etc.
@_silgen_name("CGSMainConnectionID") private func CGSMainConnectionID() -> Int32
@_silgen_name("CGSCopyManagedDisplaySpaces") private func CGSCopyManagedDisplaySpaces(_ cid: Int32) -> CFArray

enum FullscreenDetector {
    private static let fullscreenSpaceType = 4

    /// True when the Space currently showing on `screen` is a fullscreen Space.
    static func isFullscreen(on screen: NSScreen) -> Bool {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let cfUUID = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue(),
              let uuid = CFUUIDCreateString(nil, cfUUID) as String? else { return false }

        let displays = CGSCopyManagedDisplaySpaces(CGSMainConnectionID()) as? [[String: Any]] ?? []
        // With "Displays have separate Spaces" off, there is a single entry called "Main".
        let entry = displays.first { ($0["Display Identifier"] as? String)?.caseInsensitiveCompare(uuid) == .orderedSame }
            ?? displays.first { ($0["Display Identifier"] as? String) == "Main" }
        guard let current = entry?["Current Space"] as? [String: Any] else { return false }
        return (current["type"] as? Int) == fullscreenSpaceType
    }
}

/// Tells "watching something" apart from "working in a fullscreen app".
/// Video players and browsers hold a keep-the-display-awake power assertion while a video
/// plays (Chrome, Safari, IINA, VLC, QuickTime, TV all do); fullscreen editors and terminals don't.
enum VideoDetector {
    /// Apps that are always "watching" when fullscreen, even while paused.
    private static let playerBundleIDs: Set<String> = [
        "com.colliderli.iina", "org.videolan.vlc", "com.apple.QuickTimePlayerX", "com.apple.TV",
        "com.firecore.infuse", "io.mpv", "com.netflix.Netflix", "com.disney.disneyplus",
    ]
    private static let displayAssertionTypes: Set<String> = ["PreventUserIdleDisplaySleep", "NoDisplaySleepAssertion"]

    /// True when the frontmost app is a video player, or is holding a display-awake assertion
    /// (directly, through one of its helper processes, or through WebKit on its behalf).
    static func frontAppIsPlayingVideo() -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication else { return false }
        if let id = front.bundleIdentifier, playerBundleIDs.contains(id) { return true }

        return holdsDisplayAssertion(pid: front.processIdentifier, bundlePath: front.bundleURL?.path,
                                     webKitBrowser: isWebKitBrowser(front))
    }

    static func holdsDisplayAssertion(pid frontPID: Int32, bundlePath: String?, webKitBrowser: Bool) -> Bool {
        var cfAssertions: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&cfAssertions) == kIOReturnSuccess,
              let byProcess = cfAssertions?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return false }

        for (pidNumber, assertions) in byProcess {
            let ownerPID = pidNumber.int32Value
            for assertion in assertions {
                guard let type = assertion["AssertType"] as? String, displayAssertionTypes.contains(type) else { continue }
                if ownerPID == frontPID { return true }
                if let onBehalf = assertion["AssertionOnBehalfOfPID"] as? Int32, onBehalf == frontPID { return true }
                let ownerPath = executablePath(of: ownerPID)
                // Chrome/Edge/Arc helpers live inside the app bundle.
                if let bundlePath, let ownerPath, ownerPath.hasPrefix(bundlePath + "/") { return true }
                // Safari (and other WebKit apps) play media in a shared com.apple.WebKit.* process.
                if let ownerPath, ownerPath.contains("/com.apple.WebKit."), webKitBrowser { return true }
            }
        }
        return false
    }

    private static func isWebKitBrowser(_ app: NSRunningApplication) -> Bool {
        guard let id = app.bundleIdentifier else { return false }
        return id.hasPrefix("com.apple.Safari") || id == "com.kagi.kagimacOS" || id == "com.apple.TV"
    }

    private static func executablePath(of pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(cString: buffer) : nil
    }
}

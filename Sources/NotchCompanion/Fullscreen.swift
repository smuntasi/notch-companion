import AppKit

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

import Foundation

/// Tiny file logger: ~/Library/Logs/NotchCompanion.log (kept under ~200 KB).
enum Log {
    private static let queue = DispatchQueue(label: "notch.log")
    private static var permissionsSet = false   // only touched on `queue`
    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/NotchCompanion.log")

    static func write(_ message: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
        queue.async {
            if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
               (attrs[.size] as? Int ?? 0) > 200_000 {
                try? FileManager.default.removeItem(at: url)
            }
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(line.data(using: .utf8)!)
                try? handle.close()
            } else {
                try? line.write(to: url, atomically: true, encoding: .utf8)
                permissionsSet = false
            }
            if !permissionsSet {
                // Owner-only: the log can mention file and song names.
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                permissionsSet = true
            }
        }
    }
}

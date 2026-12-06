import Foundation

/// Watches a folder and reports files that newly appear once they've finished writing.
/// In-progress browser downloads (.crdownload, .part, Safari's .download bundles, ...) are ignored
/// until they're renamed to their final name.
final class FolderWatcher {
    let url: URL
    private let onNew: (URL) -> Void
    private var known: Set<String> = []
    private var source: DispatchSourceFileSystemObject?
    private var scanWork: DispatchWorkItem?
    private var pending: Set<String> = []
    /// Files that appear fully written in one step (macOS screenshots are renamed into place)
    /// are reported right away instead of waiting for their size to settle.
    private let instant: Bool

    static let inProgressExtensions: Set<String> = ["crdownload", "download", "part", "partial", "tmp", "opdownload", "downloading"]

    init(url: URL, instant: Bool = false, onNew: @escaping (URL) -> Void) {
        self.url = url
        self.instant = instant
        self.onNew = onNew
    }

    func start() {
        known = Set(listing())
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else {
            Log.write("watcher: can't open \(url.lastPathComponent) (permission?)")
            return
        }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .link], queue: .main)
        src.setEventHandler { [weak self] in self?.scheduleScan() }
        src.setCancelHandler { close(fd) }
        src.resume()
        source = src
        Log.write("watcher: watching \(url.lastPathComponent) (\(known.count) existing items)")
    }

    func stop() { source?.cancel(); source = nil }

    private func listing() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        return names.filter { name in
            !name.hasPrefix(".") && !Self.inProgressExtensions.contains((name as NSString).pathExtension.lowercased())
        }
    }

    /// Folder events come in bursts; wait for them to settle before diffing.
    private func scheduleScan() {
        scanWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.scan() }
        scanWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (instant ? 0.1 : 0.6), execute: work)
    }

    private func scan() {
        let now = Set(listing())
        let added = now.subtracting(known).subtracting(pending)
        known = now
        for name in added {
            if instant { onNew(url.appendingPathComponent(name)) } else { confirmFinished(name) }
        }
    }

    /// Reports a file only once its size has stopped changing.
    private func confirmFinished(_ name: String, lastSize: Int64 = -1, tries: Int = 0) {
        let fileURL = url.appendingPathComponent(name)
        pending.insert(name)
        let size = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? Int64) ?? nil
        guard let size else { pending.remove(name); return }   // vanished (renamed/removed)
        if size == lastSize || tries >= 20 {
            pending.remove(name)
            onNew(fileURL)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.confirmFinished(name, lastSize: size, tries: tries + 1)
        }
    }
}

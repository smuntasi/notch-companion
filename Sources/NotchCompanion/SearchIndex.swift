import Foundation
import SQLite3
import Vision
import ImageIO

/// What kind of thing a search result is. Order here is the order groups appear in.
enum SearchKind: String, CaseIterable, Identifiable {
    case screenshot, note, clip
    var id: String { rawValue }
    var title: String {
        switch self {
        case .screenshot: return "Screenshots"
        case .note: return "Notes"
        case .clip: return "Clips"
        }
    }
}

struct SearchItem: Identifiable, Equatable {
    let key: String
    let kind: SearchKind
    let title: String
    let body: String
    let subtitle: String
    let date: Date
    var id: String { key }
    /// The file behind a screenshot result.
    var fileURL: URL? { key.hasPrefix("shot:") ? URL(fileURLWithPath: String(key.dropFirst(5))) : nil }
}

/// Local full-text index (SQLite FTS5) in Application Support. Nothing leaves the Mac.
final class SearchIndex {
    static let shared = SearchIndex()

    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "notch.search.index")
    /// Text recognition runs here, so searching stays instant while screenshots are being read.
    private let ocrQueue = DispatchQueue(label: "notch.search.ocr", qos: .utility)
    private static let maxClips = 2000

    private init() {
        queue.sync { open() }
    }

    private func open() {
        let fm = FileManager.default
        let dir: URL
        if let debug = DebugHooks.env["NOTCH_DEBUG_SEARCH_DIR"] {
            dir = URL(fileURLWithPath: debug)
        } else {
            dir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("NotchCompanion")
        }
        // The index holds copied text and screenshot text, so keep it readable by this user only.
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        let path = dir.appendingPathComponent("search.sqlite").path
        guard sqlite3_open(path, &db) == SQLITE_OK else {
            Log.write("search: could not open index")
            return
        }
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        exec("""
            CREATE VIRTUAL TABLE IF NOT EXISTS docs USING fts5(
                key UNINDEXED, kind UNINDEXED, title, body, subtitle UNINDEXED, date UNINDEXED,
                tokenize = 'unicode61 remove_diacritics 2'
            );
            CREATE TABLE IF NOT EXISTS files (path TEXT PRIMARY KEY, mtime REAL);
            """)
    }

    // MARK: writing

    /// Replaces all notes with the current Notes text, one item per non-empty line.
    /// Lines that were already indexed keep their original date.
    func syncNotes(_ text: String) {
        queue.async { [self] in
            var known: [String: Double] = [:]
            query("SELECT key, date FROM docs WHERE kind = 'note'", []) { st in
                known[Self.text(st, 0)] = sqlite3_column_double(st, 1)
            }
            exec("BEGIN")
            run("DELETE FROM docs WHERE kind = 'note'", [])
            let now = Date().timeIntervalSince1970
            var seen = Set<String>()
            for raw in text.components(separatedBy: .newlines) {
                var line = raw.trimmingCharacters(in: .whitespaces)
                let jot = line.hasPrefix("- ")
                if jot { line = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces) }
                guard !line.isEmpty else { continue }
                let key = "note:" + line
                guard seen.insert(key).inserted else { continue }
                run("INSERT INTO docs (key, kind, title, body, subtitle, date) VALUES (?, 'note', ?, '', ?, ?)",
                    [key, line, jot ? "Quick jot" : "Note", known[key] ?? now])
            }
            exec("COMMIT")
        }
    }

    /// Adds a copied text; copying the same text again just moves it to the top.
    func addClip(_ text: String, date: Date = Date()) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count < 20_000 else { return }
        let firstLine = trimmed.components(separatedBy: .newlines).first ?? trimmed
        let title = String(firstLine.prefix(140))
        let isLink = trimmed.range(of: #"^(https?://|www\.)\S+$"#, options: .regularExpression) != nil
        queue.async { [self] in
            run("DELETE FROM docs WHERE kind = 'clip' AND body = ?", [trimmed])
            run("INSERT INTO docs (key, kind, title, body, subtitle, date) VALUES (?, 'clip', ?, ?, ?, ?)",
                ["clip:" + UUID().uuidString, title, trimmed, isLink ? "Copied link" : "Copied text", date.timeIntervalSince1970])
            run("""
                DELETE FROM docs WHERE rowid IN (
                    SELECT rowid FROM docs WHERE kind = 'clip' ORDER BY date DESC LIMIT -1 OFFSET ?)
                """, [Self.maxClips])
        }
    }

    /// Forgets every copied text and rewrites the file, so nothing of it is left on disk.
    func clearClips() {
        queue.async { [self] in
            exec("DELETE FROM docs WHERE kind = 'clip'")
            exec("INSERT INTO docs(docs) VALUES('optimize')")
            exec("VACUUM")
        }
    }

    // MARK: screenshots

    /// Reads every screenshot in the folder that's new or changed since last time (text via on-device OCR),
    /// and forgets ones that were deleted. Progress is reported on the main thread as (done, total).
    func scanScreenshots(in folder: URL, progress: @escaping (Int, Int) -> Void) {
        queue.async { [self] in
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            let shots = names.map { folder.appendingPathComponent($0) }.filter { Screenshots.isScreenshot($0) }
            var known: [String: Double] = [:]
            query("SELECT path, mtime FROM files", []) { known[Self.text($0, 0)] = sqlite3_column_double($0, 1) }

            // Drop rows for screenshots that are gone.
            let present = Set(shots.map(\.path))
            for path in known.keys where !present.contains(path) && path.hasPrefix(folder.path) {
                run("DELETE FROM docs WHERE key = ?", ["shot:" + path])
                run("DELETE FROM files WHERE path = ?", [path])
            }

            let todo = shots.filter { known[$0.path] != Self.mtime($0) }
                .sorted { Self.mtime($0) > Self.mtime($1) }       // newest first
            guard !todo.isEmpty else { return }
            Log.write("search: reading \(todo.count) screenshots")
            DispatchQueue.main.async { progress(0, todo.count) }
            ocrQueue.async { [self] in
                for (i, url) in todo.enumerated() {
                    let text = autoreleasepool { Self.recognizeText(url) }
                    queue.async { [self] in
                        storeShot(url, text: text)
                        DispatchQueue.main.async { progress(i + 1, todo.count) }
                    }
                }
                queue.async { Log.write("search: screenshots done") }
            }
        }
    }

    /// One new screenshot (from the watcher).
    func addScreenshot(_ url: URL) {
        ocrQueue.async { [self] in
            let text = autoreleasepool { Self.recognizeText(url) }
            queue.async { [self] in storeShot(url, text: text) }
        }
    }

    private func storeShot(_ url: URL, text: String) {
        let date = Self.created(url)
        let f = DateFormatter(); f.dateFormat = "MMM d 'at' h.mm a"
        let title = url.pathExtension.lowercased() == "mov" || url.pathExtension.lowercased() == "mp4"
            ? "Screen recording \(f.string(from: date))" : "Screenshot \(f.string(from: date))"
        let firstLine = text.components(separatedBy: .newlines).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let subtitle = firstLine.map { String($0.prefix(120)) } ?? "no text in this one"
        run("DELETE FROM docs WHERE key = ?", ["shot:" + url.path])
        run("INSERT INTO docs (key, kind, title, body, subtitle, date) VALUES (?, 'screenshot', ?, ?, ?, ?)",
            ["shot:" + url.path, title, text, subtitle, date.timeIntervalSince1970])
        run("INSERT OR REPLACE INTO files (path, mtime) VALUES (?, ?)", [url.path, Self.mtime(url)])
    }

    /// On-device text recognition (Vision); a downscaled copy keeps it quick on big Retina captures.
    static func recognizeText(_ url: URL) -> String {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 2400,
                kCGImageSourceCreateThumbnailWithTransform: true,
              ] as CFDictionary) else { return "" }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        do { try VNImageRequestHandler(cgImage: cg).perform([request]) } catch { return "" }
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return lines.joined(separator: "\n")
    }

    private static func mtime(_ url: URL) -> Double {
        ((try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date)?.timeIntervalSince1970 ?? 0
    }

    private static func created(_ url: URL) -> Date {
        ((try? FileManager.default.attributesOfItem(atPath: url.path)[.creationDate]) as? Date) ?? Date()
    }

    // MARK: reading

    /// Every word typed is a prefix match ("invo" finds "invoice"); results are best match first.
    func search(_ text: String, kinds: Set<SearchKind>, since: Date?, completion: @escaping ([SearchItem]) -> Void) {
        let tokens = Self.tokens(text)
        queue.async { [self] in
            var items: [SearchItem] = []
            if tokens.isEmpty {
                var sql = "SELECT key, kind, title, body, subtitle, date FROM docs WHERE 1"
                var args: [Any] = []
                appendFilters(&sql, &args, kinds: kinds, since: since)
                sql += " ORDER BY date DESC LIMIT 8"
                query(sql, args) { items.append(Self.item($0)) }
            } else {
                let match = tokens.map { "\"\($0)\"*" }.joined(separator: " ")
                var sql = "SELECT key, kind, title, body, subtitle, date FROM docs WHERE docs MATCH ?"
                var args: [Any] = [match]
                appendFilters(&sql, &args, kinds: kinds, since: since)
                sql += " ORDER BY rank LIMIT 80"
                query(sql, args) { items.append(Self.item($0)) }
            }
            DispatchQueue.main.async { completion(items) }
        }
    }

    func count(completion: @escaping (Int) -> Void) {
        queue.async { [self] in
            var n = 0
            query("SELECT count(*) FROM docs", []) { n = Int(sqlite3_column_int64($0, 0)) }
            DispatchQueue.main.async { completion(n) }
        }
    }

    /// Lowercased words without quotes, for both the FTS query and highlighting.
    static func tokens(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    private func appendFilters(_ sql: inout String, _ args: inout [Any], kinds: Set<SearchKind>, since: Date?) {
        if !kinds.isEmpty && kinds.count < SearchKind.allCases.count {
            sql += " AND kind IN (" + kinds.map { _ in "?" }.joined(separator: ",") + ")"
            args += kinds.map(\.rawValue)
        }
        if let since {
            sql += " AND date >= ?"
            args.append(since.timeIntervalSince1970)
        }
    }

    private static func item(_ st: OpaquePointer) -> SearchItem {
        SearchItem(key: text(st, 0), kind: SearchKind(rawValue: text(st, 1)) ?? .note,
                   title: text(st, 2), body: text(st, 3), subtitle: text(st, 4),
                   date: Date(timeIntervalSince1970: sqlite3_column_double(st, 5)))
    }

    // MARK: sqlite plumbing (always on `queue`)

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private static func text(_ st: OpaquePointer, _ i: Int32) -> String {
        guard let c = sqlite3_column_text(st, i) else { return "" }
        return String(cString: c)
    }

    private func exec(_ sql: String) {
        var err: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &err) != SQLITE_OK {
            Log.write("search: sql error \(err.map { String(cString: $0) } ?? "?")")
            sqlite3_free(err)
        }
    }

    private func prepare(_ sql: String, _ args: [Any]) -> OpaquePointer? {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else {
            Log.write("search: prepare failed \(String(cString: sqlite3_errmsg(db)))")
            return nil
        }
        for (i, a) in args.enumerated() {
            let idx = Int32(i + 1)
            switch a {
            case let s as String: sqlite3_bind_text(st, idx, s, -1, Self.transient)
            case let d as Double: sqlite3_bind_double(st, idx, d)
            case let n as Int: sqlite3_bind_int64(st, idx, Int64(n))
            default: sqlite3_bind_null(st, idx)
            }
        }
        return st
    }

    private func run(_ sql: String, _ args: [Any]) {
        guard let st = prepare(sql, args) else { return }
        if sqlite3_step(st) != SQLITE_DONE { Log.write("search: step failed \(String(cString: sqlite3_errmsg(db)))") }
        sqlite3_finalize(st)
    }

    private func query(_ sql: String, _ args: [Any], row: (OpaquePointer) -> Void) {
        guard let st = prepare(sql, args) else { return }
        while sqlite3_step(st) == SQLITE_ROW { row(st) }
        sqlite3_finalize(st)
    }
}

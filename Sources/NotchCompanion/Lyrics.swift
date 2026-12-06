import Foundation

// MARK: - Model

/// One timed piece of a word (LRCLIB word sync can split words into syllables: "e" + "nough").
struct LyricPiece: Equatable {
    let text: String
    let start: Double   // seconds
    let end: Double
}

/// A whole word made of one or more pieces; kept together when lines wrap.
struct LyricWord: Equatable {
    let pieces: [LyricPiece]
    var start: Double { pieces.first?.start ?? 0 }
    var end: Double { pieces.last?.end ?? 0 }
}

struct LyricLine: Equatable {
    let start: Double
    let end: Double
    let words: [LyricWord]
    var text: String { words.flatMap(\.pieces).map(\.text).joined().trimmingCharacters(in: .whitespaces) }
    var isBreak: Bool { text.isEmpty }
}

struct Lyrics: Equatable {
    let lines: [LyricLine]
    /// True when timings come from real word sync; false when estimated from line timing.
    let wordSynced: Bool

    /// Index of the line being sung at `t` (the last line that has started), or nil before the first line.
    func lineIndex(at t: Double) -> Int? {
        var lo = 0, hi = lines.count - 1, found: Int?
        while lo <= hi {
            let mid = (lo + hi) / 2
            if lines[mid].start <= t { found = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        return found
    }
}

enum LyricsStatus: Equatable { case idle, loading, found, plainOnly, instrumental, notFound }

// MARK: - LRCLIB

/// Fetches time-synced lyrics from LRCLIB (lrclib.net), a free open lyrics database.
/// Only the song's title, artist, album and length are sent.
enum LyricsService {
    private static let userAgent = "NotchCompanion/0.1 (open-source macOS notch app)"
    private static var cache: [String: (Lyrics?, LyricsStatus)] = [:]
    private static let cacheLock = NSLock()

    static func key(title: String, artist: String, duration: Double) -> String {
        "\(title.lowercased())|\(artist.lowercased())|\(Int(duration.rounded()))"
    }

    static func load(title: String, artist: String, album: String, duration: Double) async -> (Lyrics?, LyricsStatus) {
        let k = key(title: title, artist: artist, duration: duration)
        let cached = cacheLock.withLock { cache[k] }
        if let cached { return cached }

        let primaryArtist = artist.components(separatedBy: ",").first?.trimmingCharacters(in: .whitespaces) ?? artist
        var record = await get(title: title, artist: primaryArtist, album: album, duration: duration)
        if record == nil { record = await search(title: title, artist: primaryArtist, duration: duration) }

        let result: (Lyrics?, LyricsStatus)
        if let r = record {
            if r["instrumental"] as? Bool == true {
                result = (nil, .instrumental)
            } else if let file = r["lyricsfile"] as? String, let lyrics = parseLyricsFile(file), !lyrics.lines.isEmpty {
                result = (lyrics, .found)
            } else if let synced = r["syncedLyrics"] as? String, let lyrics = parseLRC(synced, duration: duration), !lyrics.lines.isEmpty {
                result = (lyrics, .found)
            } else if (r["plainLyrics"] as? String)?.isEmpty == false {
                result = (nil, .plainOnly)
            } else {
                result = (nil, .notFound)
            }
        } else {
            result = (nil, .notFound)
        }
        Log.write("lyrics: \(result.1) wordSynced=\(result.0?.wordSynced ?? false) lines=\(result.0?.lines.count ?? 0)")
        cacheLock.withLock { cache[k] = result }
        return result
    }

    private static func request(_ path: String, _ items: [URLQueryItem]) async -> Any? {
        var comps = URLComponents(string: "https://lrclib.net" + path)!
        comps.queryItems = items
        guard let url = comps.url else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    private static func get(title: String, artist: String, album: String, duration: Double) async -> [String: Any]? {
        var items = [URLQueryItem(name: "track_name", value: title), URLQueryItem(name: "artist_name", value: artist)]
        if !album.isEmpty { items.append(URLQueryItem(name: "album_name", value: album)) }
        if duration > 0 { items.append(URLQueryItem(name: "duration", value: String(Int(duration.rounded())))) }
        return await request("/api/get", items) as? [String: Any]
    }

    /// Fallback: search and pick the best match by length, preferring word-synced results.
    private static func search(title: String, artist: String, duration: Double) async -> [String: Any]? {
        guard let results = await request("/api/search", [URLQueryItem(name: "track_name", value: title),
                                                        URLQueryItem(name: "artist_name", value: artist)]) as? [[String: Any]] else { return nil }
        let candidates = results.filter { ($0["syncedLyrics"] as? String)?.isEmpty == false }
            .filter { duration <= 0 || abs((($0["duration"] as? Double) ?? 0) - duration) < 4 }
            .sorted { ($0["hasWordSync"] as? Bool ?? false) && !($1["hasWordSync"] as? Bool ?? false) }
        guard var best = candidates.first else { return nil }
        // Search results can omit the word-sync file; fetch the full record for it.
        if best["lyricsfile"] == nil, best["hasWordSync"] as? Bool == true, let id = best["id"] as? Int,
           let full = await request("/api/get/\(id)", []) as? [String: Any] {
            best = full
        }
        return best
    }

    // MARK: Word-synced "lyricsfile" (YAML subset)

    /// Parses LRCLIB's lyricsfile: lines with start_ms/end_ms and nested words with their own timing.
    static func parseLyricsFile(_ text: String) -> Lyrics? {
        var lines: [LyricLine] = []
        var lineStart = 0.0, lineEnd = 0.0
        var pieces: [(text: String, start: Double, end: Double)] = []
        var inWords = false
        var current: (text: String, start: Double, end: Double)?
        var sawLines = false
        var lineText = ""
        var anyWordTiming = false

        func flushPiece() { if let c = current { pieces.append(c); current = nil } }
        func flushLine() {
            flushPiece()
            guard sawLines else { return }
            if pieces.isEmpty {
                // Some lyricsfiles carry only line timing: estimate the words inside the line.
                let (words, sungEnd) = estimateWords(lineText, start: lineStart, next: lineEnd)
                lines.append(LyricLine(start: lineStart, end: words.isEmpty ? lineEnd : sungEnd, words: words))
            } else {
                anyWordTiming = true
                lines.append(LyricLine(start: lineStart, end: lineEnd, words: group(pieces)))
            }
            pieces = []
        }

        for raw in text.components(separatedBy: "\n") {
            let indent = raw.prefix(while: { $0 == " " }).count
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line == "lines:" { sawLines = true; continue }
            guard sawLines else { continue }
            if indent == 0, line.hasPrefix("- text:") {
                // New line.
                if !(lines.isEmpty && pieces.isEmpty && current == nil && lineEnd == 0) { flushLine() }
                inWords = false; lineStart = 0; lineEnd = 0
                lineText = unquote(String(line.dropFirst("- text:".count)))
            } else if indent == 2, line.hasPrefix("start_ms:") {
                lineStart = ms(line)
            } else if indent == 2, line.hasPrefix("end_ms:") {
                lineEnd = ms(line)
            } else if indent == 2, line == "words:" {
                inWords = true
            } else if inWords, line.hasPrefix("- text:") {
                flushPiece()
                current = (unquote(String(line.dropFirst("- text:".count))), 0, 0)
            } else if inWords, line.hasPrefix("start_ms:") {
                current?.start = ms(line)
            } else if inWords, line.hasPrefix("end_ms:") {
                current?.end = ms(line)
            }
        }
        flushLine()
        let cleaned = lines.filter { !$0.words.isEmpty || $0.end > $0.start }
        return cleaned.isEmpty ? nil : Lyrics(lines: cleaned, wordSynced: anyWordTiming)
    }

    private static func ms(_ line: String) -> Double {
        let v = line.split(separator: ":", maxSplits: 1).last.map { $0.trimmingCharacters(in: .whitespaces) } ?? "0"
        return (Double(v) ?? 0) / 1000
    }

    private static func unquote(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("\""), t.hasSuffix("\""), t.count >= 2 {
            return String(t.dropFirst().dropLast())
                .replacingOccurrences(of: "\\\"", with: "\"")
                .replacingOccurrences(of: "\\\\", with: "\\")
        }
        if t.hasPrefix("'"), t.hasSuffix("'"), t.count >= 2 {
            return String(t.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        return t
    }

    /// Joins syllable pieces into words: a word ends at a piece with trailing whitespace.
    private static func group(_ pieces: [(text: String, start: Double, end: Double)]) -> [LyricWord] {
        var words: [LyricWord] = []
        var buffer: [LyricPiece] = []
        for p in pieces {
            buffer.append(LyricPiece(text: p.text, start: p.start, end: max(p.end, p.start)))
            if p.text.last?.isWhitespace == true { words.append(LyricWord(pieces: buffer)); buffer = [] }
        }
        if !buffer.isEmpty { words.append(LyricWord(pieces: buffer)) }
        return words
    }

    // MARK: Line-synced LRC (fallback with estimated word timing)

    static func parseLRC(_ text: String, duration: Double) -> Lyrics? {
        var stamped: [(Double, String)] = []
        for raw in text.components(separatedBy: "\n") {
            var rest = Substring(raw)
            var times: [Double] = []
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                let parts = tag.split(separator: ":")
                if parts.count == 2, let m = Double(parts[0]), let s = Double(parts[1]) { times.append(m * 60 + s) }
                rest = rest[rest.index(after: close)...]
            }
            let words = rest.trimmingCharacters(in: .whitespaces)
            for t in times { stamped.append((t, words)) }
        }
        stamped.sort { $0.0 < $1.0 }
        guard !stamped.isEmpty else { return nil }

        var lines: [LyricLine] = []
        for (i, (start, text)) in stamped.enumerated() {
            let next = i + 1 < stamped.count ? stamped[i + 1].0 : (duration > 0 ? duration : start + 5)
            let (words, sungEnd) = estimateWords(text, start: start, next: next)
            lines.append(LyricLine(start: start, end: words.isEmpty ? next : sungEnd, words: words))
        }
        return Lyrics(lines: lines, wordSynced: false)
    }

    /// Spreads a line's words over the time it is likely sung, weighted by syllables.
    /// Returns no words for an empty line. `next` is when the following line starts.
    static func estimateWords(_ text: String, start: Double, next: Double) -> ([LyricWord], Double) {
        let tokens = text.split(separator: " ").map(String.init)
        guard !tokens.isEmpty else { return ([], next) }
        // How long the line is actually sung: fill most of the gap, but never drag
        // slow lines across an instrumental break.
        let gap = max(0.4, next - start)
        let sung = min(gap * 0.92, Double(tokens.count) * 0.62 + 0.5)
        let weights = tokens.map { Double(syllables($0)) + 0.35 }
        let total = weights.reduce(0, +)
        var t = start
        var words: [LyricWord] = []
        for (j, token) in tokens.enumerated() {
            let d = sung * weights[j] / total
            let piece = LyricPiece(text: token + (j < tokens.count - 1 ? " " : ""), start: t, end: t + d)
            words.append(LyricWord(pieces: [piece]))
            t += d
        }
        return (words, start + sung)
    }

    /// Rough syllable count: groups of vowels (works well enough for timing in most languages).
    private static func syllables(_ word: String) -> Int {
        let vowels = Set("aeiouyAEIOUY")
        var count = 0, inVowel = false
        for ch in word { let v = vowels.contains(ch); if v && !inVowel { count += 1 }; inVowel = v }
        return max(1, count)
    }
}

import Foundation

struct LyricWord {
    var text: String
    var at: Double, end: Double
    var isGlued = false            // no space before it, as in Chinese or Japanese
    var isAside = false            // sung in the background, written in brackets
}

struct LyricLine {
    enum Kind { case verse, chorus, wait, title, count }
    var words: [LyricWord]
    var kind = Kind.verse
    var appear = 0.0, leave = 0.0  // on screen from slightly before it's sung until it's over
    var startsChorus = false
    var number = 0
    var text: String {
        words.reduce("") { $0 + ($1.isGlued || $0.isEmpty ? "" : " ") + $1.text }
    }
    var at: Double { words.first?.at ?? 0 }
    var end: Double { words.last?.end ?? 0 }
}

/// Timed lyrics from lrclib.net. Only runs while the Lyrics switch is on, because it has to
/// send the song's title and artist. Nothing else is sent, and nothing is saved.
final class Lyrics {
    enum Status { case off, searching, found, none }
    private(set) var status = Status.off { didSet { if status != oldValue { onStatus?() } } }
    var onStatus: (() -> Void)?
    var onLine: ((LyricLine?) -> Void)?

    private let network: URLSession
    private(set) var lines: [LyricLine] = []
    private var shown = -1
    private var songID: String?

    init(network: URLSession) { self.network = network }

    func load(_ track: Track?) {
        guard track?.id != songID || track == nil else { return }
        clear()
        guard let track, !track.title.isEmpty, !track.artist.isEmpty else { return }
        songID = track.id
        status = .searching
        ask("get", track) { [weak self] found, hasWords in
            if found != nil { self?.finish(track, found) }
            if hasWords { return }
            // Someone else may have timed every word of the same recording.
            self?.ask("search", track) { more, hasWords in
                if found == nil || hasWords { self?.finish(track, more) }
            }
        }
    }

    func clear() {
        lines = []; songID = nil
        if shown != -1 { shown = -1; onLine?(nil) }
        status = .off
    }

    /// Call often with the song's position.
    func update(position: Double) {
        guard !lines.isEmpty else { return }
        var index = (lines.firstIndex { $0.appear > position } ?? lines.count) - 1
        if index >= 0, position > lines[index].leave { index = -1 }
        guard index != shown else { return }
        shown = index
        onLine?(index >= 0 ? lines[index] : nil)
    }

    private func finish(_ track: Track, _ found: [LyricLine]?) {
        guard songID == track.id else { return }
        lines = found ?? []
        shown = -1
        status = lines.isEmpty ? .none : .found
        log.notice("lyrics: \(self.lines.count) lines, \(self.lines.reduce(0) { $0 + $1.words.count }) words")
    }

    // MARK: Fetching

    private struct Entry: Decodable { var syncedLyrics: String?; var lyricsfile: String?; var hasWordSync: Bool?; var duration: Double? }

    private func ask(_ kind: String, _ track: Track, _ done: @escaping (_ lines: [LyricLine]?, _ hasWords: Bool) -> Void) {
        var url = URLComponents(string: "https://lrclib.net/api/\(kind)")!
        var query = [URLQueryItem(name: "artist_name", value: track.artist)]
        if kind == "get" {
            query += [.init(name: "track_name", value: track.title), .init(name: "duration", value: String(Int(track.duration.rounded())))]
        } else {
            query.append(.init(name: "track_name", value: Self.plainTitle(track.title)))
        }
        url.queryItems = query
        guard let address = url.url else { return done(nil, false) }
        network.dataTask(with: address) { data, response, _ in
            let ok = (response as? HTTPURLResponse)?.statusCode == 200
            let entries: [Entry] = !ok ? [] : data.flatMap { data in
                kind == "get" ? (try? JSONDecoder().decode(Entry.self, from: data)).map { [$0] } : try? JSONDecoder().decode([Entry].self, from: data)
            } ?? []
            // A different length is a different recording, and its timing would be wrong.
            let same = entries.filter { ($0.syncedLyrics?.isEmpty == false) && abs(($0.duration ?? 0) - track.duration) < 3 }
            let match = same.first { $0.hasWordSync == true } ?? same.first
            let lines = match.map { Self.lines(words: $0.hasWordSync == true ? $0.lyricsfile : nil, lines: $0.syncedLyrics ?? "", length: track.duration) }
            DispatchQueue.main.async { done(lines?.isEmpty == false ? lines : nil, match?.hasWordSync == true) }
        }.resume()
    }

    /// "Song - Remastered 2011" and "Song (feat. X)" are filed under plain "Song".
    static func plainTitle(_ title: String) -> String {
        var t = title
        if let r = t.range(of: " - ") { t = String(t[..<r.lowerBound]) }
        if let r = t.range(of: #"\s*[\(\[](feat|ft|with)[^\)\]]*[\)\]]"#, options: [.regularExpression, .caseInsensitive]) { t.removeSubrange(r) }
        return t
    }

    // MARK: Timing

    static func lines(words file: String?, lines text: String, length: Double) -> [LyricLine] {
        var lines = file.map(parseWords) ?? []
        if lines.isEmpty { lines = parseLines(text, length: length) }
        return arrange(lines, length: length)
    }

    /// The word-by-word file: a small, fixed subset of YAML.
    static func parseWords(_ file: String) -> [LyricLine] {
        var lines: [LyricLine] = [], ends: [Double] = []   // when each line is over, where the file says
        var inWords = false, hadSpace = true
        var text = "", from: Double?, to: Double?
        // A word's own end is often left out: then it lasts until the next one, filled in below.
        func finishWord() {
            defer { text = ""; from = nil; to = nil }
            guard let from, !lines.isEmpty else { return }
            let plain = text.trimmingCharacters(in: .whitespaces)
            if !plain.isEmpty {
                lines[lines.count - 1].words.append(LyricWord(text: plain, at: from, end: to ?? -1, isGlued: !hadSpace && text.first != " "))
            }
            hadSpace = text.last == " " || text.isEmpty
        }
        for row in file.split(whereSeparator: \.isNewline) {
            let isItem = row.hasPrefix("- "), isWord = row.hasPrefix("  - ")
            let body = row.drop { $0 == " " || $0 == "-" }
            guard let colon = body.firstIndex(of: ":") else { continue }
            let key = body[..<colon], value = body[body.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if isItem || isWord { finishWord() }
            if isItem { lines.append(LyricLine(words: [])); ends.append(-1); inWords = false; hadSpace = true }
            guard !lines.isEmpty else { continue }
            if key == "words" { inWords = true; continue }
            if !inWords {
                if key == "end_ms", let end = Double(value) { ends[ends.count - 1] = end / 1000 }
                continue
            }
            switch key {
            case "text": text = unquote(value)
            case "start_ms": from = Double(value).map { $0 / 1000 }
            case "end_ms": to = Double(value).map { $0 / 1000 }
            default: break
            }
        }
        finishWord()
        for i in lines.indices {
            for j in lines[i].words.indices {
                let word = lines[i].words[j], isLast = j == lines[i].words.count - 1
                var end = word.end
                if end < 0 { end = isLast ? (ends[i] > word.at ? min(ends[i], word.at + 3) : word.at + 0.5) : lines[i].words[j + 1].at }
                lines[i].words[j].end = max(end, word.at + 0.05)
            }
        }
        return lines.filter { !$0.words.isEmpty }
    }

    private static func unquote(_ s: String) -> String {
        guard s.count >= 2, let q = s.first, q == "\"" || q == "'", s.last == q else { return s }
        if q == "'" { return s.dropFirst().dropLast().replacingOccurrences(of: "''", with: "'") }
        return (try? JSONDecoder().decode([String].self, from: Data("[\(s)]".utf8)))?.first ?? String(s.dropFirst().dropLast())
    }

    /// Lines look like "[01:23.45] words", sometimes with several times in front. When each word
    /// starts is worked out from how long it takes to say.
    static func parseLines(_ text: String, length: Double) -> [LyricLine] {
        var rows: [(at: Double, text: String)] = []
        for row in text.split(whereSeparator: \.isNewline) {
            var rest = row[...], times: [Double] = []
            while rest.first == "[", let end = rest.firstIndex(of: "]") {
                let parts = rest[rest.index(after: rest.startIndex)..<end].split(separator: ":")
                if parts.count == 2, let m = Double(parts[0]), let s = Double(parts[1]) { times.append(m * 60 + s) }
                rest = rest[rest.index(after: end)...]
            }
            let words = rest.trimmingCharacters(in: .whitespaces)
            rows += times.map { ($0, words == "♪" ? "" : words) }
        }
        rows.sort { $0.at < $1.at }
        var lines: [LyricLine] = []
        for (i, row) in rows.enumerated() where !row.text.isEmpty {
            let room = max((i + 1 < rows.count ? rows[i + 1].at : max(length, row.at + 4)) - row.at, 0.3)
            var words = split(row.text)
            let weights = words.enumerated().map { syllables($1.text) + 0.5 + ($0 == words.count - 1 ? 5 : 0) }
            let total = weights.reduce(0, +), natural = total * 0.325
            // Words come quickly and the last one is held or followed by a breath. Measured against 8 songs
            // with true word times, this lands a typical word within about 0.2 s.
            let span = min(room, natural)
            var at = row.at
            for j in words.indices {
                let time = span * weights[j] / total
                words[j].at = at; words[j].end = at + time
                at += time
            }
            lines.append(LyricLine(words: words))
        }
        return lines
    }

    static func split(_ text: String) -> [LyricWord] {
        var words: [LyricWord] = []
        for piece in text.split(separator: " ") {
            let part = String(piece)
            guard part.unicodeScalars.contains(where: isDense) else { words.append(LyricWord(text: part, at: 0, end: 0)); continue }
            // Written without spaces: let the system find the words.
            var starts: [String.Index] = []
            part.enumerateSubstrings(in: part.startIndex..., options: [.byWords, .substringNotRequired]) { _, range, _, _ in starts.append(range.lowerBound) }
            if starts.isEmpty || starts[0] != part.startIndex { starts.insert(part.startIndex, at: 0) }
            for (i, start) in starts.enumerated() {
                let end = i + 1 < starts.count ? starts[i + 1] : part.endIndex
                words.append(LyricWord(text: String(part[start..<end]), at: 0, end: 0, isGlued: i > 0))
            }
        }
        return words
    }
    /// Chinese characters and Japanese kana.
    private static func isDense(_ c: Unicode.Scalar) -> Bool { (0x3040...0x30FF).contains(c.value) || (0x3400...0x9FFF).contains(c.value) || (0x20000...0x2FFFF).contains(c.value) }

    static func syllables(_ word: String) -> Double {
        var count = 0.0, wasVowel = false
        for c in word.lowercased() {
            if c.unicodeScalars.contains(where: { isDense($0) || (0xAC00...0xD7A3).contains($0.value) }) { count += 1; wasVowel = false; continue }
            let isVowel = "aeiouyàáâäãåèéêëìíîïòóôöõùúûüаеёиоуыэюя".contains(c)
            if isVowel, !wasVowel { count += 1 }
            wasVowel = isVowel
        }
        if count > 1, word.lowercased().hasSuffix("e") { count -= 0.7 }
        return max(count, 0.8)
    }

    /// Adds what the drawing needs: brackets, repeats, when to come and go, and a countdown through long gaps.
    static func arrange(_ lines: [LyricLine], length: Double) -> [LyricLine] {
        var lines = lines.sorted { $0.at < $1.at }
        func key(_ line: LyricLine) -> String { line.text.lowercased().filter { $0.isLetter || $0.isNumber } }
        var seen: [String: Int] = [:]
        lines.forEach { seen[key($0), default: 0] += 1 }
        // Repeated lines are the chorus. In songs where nearly everything repeats, only what repeats most counts,
        // or nothing would stand out.
        var needed = 2
        func share(_ n: Int) -> Double { Double(lines.filter { seen[key($0)]! >= n }.count) / Double(max(lines.count, 1)) }
        while share(needed) > 0.5, share(needed + 1) > 0.08 { needed += 1 }
        for i in lines.indices {
            if seen[key(lines[i])]! >= needed, lines[i].words.count > 1 { lines[i].kind = .chorus }
            var depth = 0
            for j in lines[i].words.indices {
                let word = lines[i].words[j].text
                if word.hasPrefix("(") { depth += 1 }
                lines[i].words[j].isAside = depth > 0
                if word.contains(")") { depth = 0 }
                let bare = word.filter { !"()[]{}".contains($0) }
                if !bare.isEmpty { lines[i].words[j].text = bare }
            }
        }
        var out: [LyricLine] = [], lastChorus = -99.0
        for (i, line) in lines.enumerated() {
            var line = line
            let before = i > 0 ? lines[i - 1].end : 0, gap = line.at - before
            if gap > 6 {                                   // three dots count the voice back in
                let step = min(gap / 5, 1)
                let dots = (0..<3).map { LyricWord(text: "●", at: line.at - step * Double(3 - $0), end: line.at - step * Double(2 - $0)) }
                out.append(LyricLine(words: dots, kind: .wait, appear: line.at - step * 3 - 0.4, leave: line.at - 0.12))
                line.appear = line.at - 0.12
            } else {
                line.appear = max(line.at - 0.55, min(before + 0.05, line.at - 0.06))
            }
            line.leave = line.end + 1.1
            if line.kind == .chorus, i == 0 || lines[i - 1].kind != .chorus, line.at - lastChorus > 12 {
                line.startsChorus = true
                lastChorus = line.at
            }
            out.append(line)
        }
        for i in out.indices { out[i].number = i }
        return out
    }
}

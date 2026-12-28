import Foundation

/// Rare finishes a song's cover can turn up in.
enum Foil: Int, CaseIterable {
    case none, holo, gold, diamond
    var name: String { "\(self)".capitalized }
    /// About one play in this many.
    var odds: Int { [1, 6, 25, 100][rawValue] }
    var points: Int { [0, 50, 200, 1000][rawValue] }
}

/// Keeps count: levels, day streaks, rare covers, and where each song drops.
/// One small file on this Mac. It holds Spotify's song IDs, not titles, and is never sent anywhere.
final class Score {
    struct Song: Codable {
        var plays = 0, best = 0, foil = 0
        var drops: [Double] = []
    }
    struct Book: Codable {
        var points = 0, level = 1, seconds = 0, drops = 0, best = 0, notes = 0
        var day = "", days = 0, today = 0
        var dry = 0                                        // plays since the last rare cover
        var songs: [String: Song] = [:]
    }
    enum Event: Equatable { case level(Int), day(Int) }

    private(set) var book = Book()
    var onEvent: ((Event) -> Void)?
    /// Swapped out in tests.
    var dice: () -> Double = { .random(in: 0..<1) }
    var now: () -> Date = Date.init

    private let file: URL
    private let queue = DispatchQueue(label: "drip.score", qos: .utility)
    private var isDirty = false

    init(folder: URL? = nil) {
        let home = folder ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(Bundle.main.bundleIdentifier ?? "local.drip.player")
        file = home.appendingPathComponent("score.json")
        guard let data = try? Data(contentsOf: file) else { return }
        if let saved = try? JSONDecoder().decode(Book.self, from: data) { book = saved } else {
            // Kept, not overwritten, in case it can be mended.
            log.error("score file couldn't be read")
            try? FileManager.default.moveItem(at: file, to: home.appendingPathComponent("score-unreadable-\(Int(Date().timeIntervalSince1970)).json"))
        }
    }

    // MARK: Levels

    /// Points to get through a level: two minutes of music at first, half an hour later on.
    static func needed(for level: Int) -> Int { min(120 + 60 * (level - 1), 1800) }
    static func rank(_ level: Int) -> String {
        switch level {
        case ..<5: return "Warming up"
        case ..<10: return "Front row"
        case ..<20: return "Raver"
        case ..<35: return "Headliner"
        case ..<60: return "Legend"
        default: return "Mythic"
        }
    }

    func award(_ points: Int) {
        guard points > 0 else { return }
        book.points += points
        isDirty = true
        while book.points >= Self.needed(for: book.level) {
            book.points -= Self.needed(for: book.level)
            book.level += 1
            onEvent?(.level(book.level))
        }
    }

    /// Call for every second of music.
    func listen() {
        book.seconds += 1
        let day = Self.name(of: now())
        if day != book.day {
            let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now()).map(Self.name) ?? ""
            book.days = book.day == yesterday ? book.days + 1 : 1
            book.day = day
            book.today = 0
        }
        book.today += 1
        if book.today == 5 { award(50 * min(book.days, 10)); onEvent?(.day(book.days)) }
        award(1)
        if book.seconds % 60 == 0 { save() }
    }
    private static func name(of day: Date) -> String {
        let d = Calendar.current.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", d.year ?? 0, d.month ?? 0, d.day ?? 0)
    }

    // MARK: Songs

    func song(_ id: String) -> Song { book.songs[id] ?? Song() }

    /// Once per play, a little way in. Returns a finish if the cover just turned up in a better one. Its points
    /// are for the caller to award, once the cover has had its moment.
    func play(_ id: String) -> Foil? {
        var song = song(id)
        song.plays += 1
        book.dry += 1
        isDirty = true
        let roll = dice()                                  // one that's overdue is given, which is what makes holo 1 in 6
        var won: Foil = roll < 0.01 ? .diamond : roll < 0.05 ? .gold : roll < 0.175 || book.dry >= 12 ? .holo : .none
        if won.rawValue <= song.foil { won = .none }       // a song never goes down
        if won != .none { song.foil = won.rawValue; book.dry = 0 }
        book.songs[id] = song
        trim()
        return won == .none ? nil : won
    }
    func count(of foil: Foil) -> Int { book.songs.values.reduce(0) { $0 + ($1.foil == foil.rawValue ? 1 : 0) } }

    /// A drop was heard. The same one lands within a second or two each time, so they're averaged.
    func dropped(at time: Double, in id: String) {
        book.drops += 1
        var song = song(id)
        if let i = song.drops.firstIndex(where: { abs($0 - time) < 3 }) { song.drops[i] += (time - song.drops[i]) * 0.4 }
        else if song.drops.count < 16 { song.drops.append(time); song.drops.sort() }
        book.songs[id] = song
        isDirty = true
    }

    /// A run of clicks on the beat is over. True if it's the longest yet.
    func finishRun(_ count: Int, in id: String?) -> Bool {
        if let id { var song = song(id); if count > song.best { song.best = count; book.songs[id] = song; isDirty = true } }
        guard count > book.best else { return false }
        book.best = count
        isDirty = true
        return true
    }
    func caughtNote() { book.notes += 1; isDirty = true }

    /// Thousands of songs heard once are only worth forgetting.
    private func trim() {
        guard book.songs.count > 4000 else { return }
        let dull = book.songs.filter { $0.value.plays < 2 && $0.value.foil == 0 && $0.value.drops.isEmpty && $0.value.best == 0 }.keys.prefix(1000)
        dull.forEach { book.songs[$0] = nil }
    }

    // MARK: Saving

    func save(andWait: Bool = false) {
        guard isDirty else { return }
        isDirty = false
        let book = book, file = file
        let work = {
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(book).write(to: file, options: .atomic)
            } catch { log.error("score wasn't saved: \(String(describing: error), privacy: .public)") }
        }
        andWait ? queue.sync(execute: work) : queue.async(execute: work)
    }
    /// Back to level 1. Where the drops are is kept, since that took listening to learn.
    func startOver() {
        var fresh = Book()
        fresh.songs = book.songs.compactMapValues { $0.drops.isEmpty ? nil : Song(drops: $0.drops) }
        book = fresh
        isDirty = true
        save()
    }
}

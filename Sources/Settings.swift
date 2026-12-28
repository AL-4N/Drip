import AppKit

enum Theme: Int, CaseIterable {
    case melt, record, water, pixels, ink, lava, shatter, glitch, kaleido, infinity, planet, city
    case swarm, warp, chrome, neon, rave, flip, cube, comic
    case jelly, slice, scatter, marbles, fluid, hole, strings, bricks, rain, torch, fur, plasma     // these answer to the pointer
    var name: String { "\(self)".capitalized }
    /// Lit scenes that need darkness around them.
    var isDark: Bool { [.lava, .glitch, .kaleido, .infinity, .planet, .city, .swarm, .warp, .chrome, .neon, .rave, .flip, .cube,
                         .slice, .scatter, .marbles, .hole, .strings, .bricks, .rain, .torch, .plasma].contains(self) }
    /// What to do with the ones you can play with. Nil for the ones to watch.
    var hint: String? {
        switch self {
        case .jelly: return "Poke the jelly"
        case .slice: return "Swipe to slice"
        case .scatter: return "Push through it"
        case .marbles: return "Knock them about"
        case .fluid: return "Stir the paint"
        case .hole: return "It follows you"
        case .strings: return "Strum across"
        case .bricks: return "Move the paddle"
        case .rain: return "Wipe the glass"
        case .torch: return "Aim the light"
        case .fur: return "Stroke the fur"
        case .plasma: return "Touch the glass"
        default: return nil
        }
    }
    // On lines of their own: Swift 5.9 gives two closures in one declaration the same name, and the second list came out as the first.
    static let playful = allCases.filter { $0.hint != nil }
    static let watched = allCases.filter { $0.hint == nil }
    /// Whose lettering and word tricks the lyrics borrow.
    var words: Theme {
        switch self {
        case .jelly, .fur: return .melt
        case .slice: return .shatter
        case .scatter: return .swarm
        case .marbles: return .chrome
        case .fluid: return .ink
        case .hole: return .warp
        case .strings: return .record
        case .bricks: return .pixels
        case .rain: return .water
        case .torch: return .city
        case .plasma: return .neon
        default: return self
        }
    }
}

/// How hard everything hits.
enum Hype: Int { case chill, big, max }

/// Everything the drawing needs to know, copied so it can cross to the drawing thread.
struct Look {
    enum Background: Int, CaseIterable { case auto, dark, light }
    var theme = Theme.melt
    // Sliders run 0...1 and start in the middle.
    var strength = 0.5, smoothness = 0.5, speed = 0.5, color = 0.5, glow = 0.5
    var background = Background.auto
    var hype = Hype.max
    var popsOut = true
    var showsText = true

    func isLight(for theme: Theme, _ palette: Palette) -> Bool {
        switch background {
        case .auto: return !theme.isDark && palette.suitsLight
        case .dark: return false
        case .light: return true
        }
    }
    func background(for theme: Theme, _ palette: Palette) -> SIMD3<Float> {
        palette.background(light: isLight(for: theme, palette))
    }
}

let settings = Settings()

/// Everything the sidebar can change. Saved as soon as it changes.
final class Settings {
    enum View: Int { case player, mini, full }

    var onChange: (() -> Void)?
    private let store: UserDefaults

    var look = Look() { didSet { saveLook(); onChange?() } }
    var staysOnTop = true { didSet { save(staysOnTop, "staysOnTop") } }
    var shuffles = false { didSet { save(shuffles, "shuffles") } }
    var switchesOnDrops = false { didSet { save(switchesOnDrops, "switchesOnDrops") } }
    /// With two or more of these, "New theme" only picks from them.
    var favorites: Set<Theme> = [] { didSet { save(favorites.map(\.rawValue).sorted(), "favorites") } }
    var pool: Set<Theme> { favorites.count > 1 ? favorites : Set(Theme.allCases) }
    /// Seconds to move the lyrics by. Above zero is later.
    var lyricShift = 0.0 { didSet { save(lyricShift, "lyricShift") } }
    /// Off until asked for: it sends each song's title and artist to lrclib.net.
    var lyrics = false { didSet { save(lyrics, "lyrics") } }
    var wallpaper = false { didSet { save(wallpaper, "wallpaper") } }
    var shortcut = true { didSet { save(shortcut, "shortcut") } }
    /// Light and sparks past the window's edges.
    var spills = true { didSet { save(spills, "spills") } }
    /// Half as many pictures a second while a game is in front.
    var easesInGames = true { didSet { save(easesInGames, "easesInGames") } }
    /// Levels, combos, rare covers and the golden note.
    var rewards = true { didSet { save(rewards, "rewards") } }
    /// Full screen is never remembered, so Drip can't open over everything.
    var view = View.player { didSet { save(view == .mini, "mini") } }

    init(store: UserDefaults = .standard) {
        self.store = store
        func number(_ key: String) -> Double { min(max(store.object(forKey: key) as? Double ?? 0.5, 0), 1) }
        func flag(_ key: String, _ normal: Bool) -> Bool { store.object(forKey: key) as? Bool ?? normal }
        look = Look(theme: Theme(rawValue: store.integer(forKey: "theme")) ?? .melt,
                    strength: number("strength"), smoothness: number("smoothness"), speed: number("speed"),
                    color: number("color"), glow: number("glow"),
                    background: Look.Background(rawValue: store.integer(forKey: "background")) ?? .auto,
                    hype: store.object(forKey: "hype").flatMap { ($0 as? Int).flatMap(Hype.init) } ?? .max, popsOut: flag("popsOut", true), showsText: flag("showsText", true))
        staysOnTop = flag("staysOnTop", true)
        shuffles = flag("shuffles", false)
        favorites = Set((store.array(forKey: "favorites") as? [Int] ?? []).compactMap(Theme.init))
        lyricShift = min(max(store.double(forKey: "lyricShift"), -1), 1)
        switchesOnDrops = flag("switchesOnDrops", shuffles)      // someone who likes a new theme every song will like this
        lyrics = flag("lyrics", false)
        wallpaper = flag("wallpaper", false)
        shortcut = flag("shortcut", true)
        spills = flag("spills", true)
        rewards = flag("rewards", true)
        easesInGames = flag("easesInGames", true)
        view = flag("mini", false) ? .mini : .player
    }

    func toggleFavorite(_ theme: Theme) {
        if favorites.remove(theme) == nil { favorites.insert(theme) }
    }

    /// Puts the look back. The chosen theme stays.
    func resetLook() {
        look = Look(theme: look.theme, showsText: look.showsText)
        shuffles = false
        switchesOnDrops = false
    }

    var frame: NSRect? {
        get { store.string(forKey: "frame").map(NSRectFromString) }
        set { if let newValue { store.set(NSStringFromRect(newValue), forKey: "frame") } }
    }
    var miniFrame: NSRect? {
        get { store.string(forKey: "miniFrame").map(NSRectFromString) }
        set { if let newValue { store.set(NSStringFromRect(newValue), forKey: "miniFrame") } }
    }

    private func saveLook() {
        store.set(look.theme.rawValue, forKey: "theme")
        store.set(look.background.rawValue, forKey: "background")
        for (key, value) in [("strength", look.strength), ("smoothness", look.smoothness), ("speed", look.speed), ("color", look.color), ("glow", look.glow)] {
            store.set(value, forKey: key)
        }
        store.set(look.hype.rawValue, forKey: "hype")
        store.set(look.popsOut, forKey: "popsOut")
        store.set(look.showsText, forKey: "showsText")
    }
    private func save(_ value: Any, _ key: String) { store.set(value, forKey: key); onChange?() }
}

import AppKit

/// Whether a game is in front, so Drip can leave it more of the computer.
enum Games {
    static var isInFront: Bool { NSWorkspace.shared.frontmostApplication.map(isGame) ?? false }

    /// Games that don't say so themselves.
    private static let known = ["com.roblox.robloxplayer", "com.mojang.", "net.minecraft", "com.moonsworth.lunar", "net.badlion", "com.blizzard.", "com.valvesoftware.", "com.riotgames.", "com.epicgames.", "sh.osu", "io.osk.tetrio"]
    private static var seen: [String: Bool] = [:]
    private static func isGame(_ app: NSRunningApplication) -> Bool {
        let id = app.bundleIdentifier ?? app.localizedName ?? ""
        if let known = seen[id] { return known }
        let category = app.bundleURL.flatMap { Bundle(url: $0)?.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String } ?? ""
        let place = app.executableURL?.path ?? ""
        let game = known.contains { id.lowercased().hasPrefix($0) } || category.contains("games") || place.contains("/steamapps/common/") || id.isEmpty && place.hasSuffix("/java")
        seen[id] = game
        return game
    }
}

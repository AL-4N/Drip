import AppKit

/// The slim bar: an animated square, the song, and buttons while the pointer is over it.
final class MiniFace: NSView {
    static let size = NSSize(width: 300, height: 64)
    var onExpand: (() -> Void)?
    var onOptions: (() -> Void)?
    var ink = NSColor.white { didSet { if ink != oldValue { recolor() } } }
    /// Takes the artist's place while there's a line to sing.
    var line: LyricLine? { didSet { if line?.number != oldValue?.number || (line == nil) != (oldValue == nil) { write() } } }

    private let spotify: Spotify
    private let title = Ticker(), below = Ticker()
    private let seek: SeekBar
    private let back = GlyphButton(.previous, "Previous song"), play = GlyphButton(.play, "Play"), forward = GlyphButton(.next, "Next song")
    private let options = GlyphButton(.options, "Options"), expand = GlyphButton(.player, "Back to the player")
    private var buttons: [GlyphButton] { [back, play, forward, options, expand] }
    private var isHovered = false

    init(spotify: Spotify) {
        self.spotify = spotify
        seek = SeekBar(spotify: spotify)
        super.init(frame: .zero)
        title.font = .systemFont(ofSize: 13, weight: .bold)
        below.font = .systemFont(ofSize: 11.5, weight: .medium)
        back.onPress = { spotify.previous() }
        play.onPress = { spotify.playPause() }
        forward.onPress = { spotify.next() }
        options.onPress = { [weak self] in self?.onOptions?() }
        expand.onPress = { [weak self] in self?.onExpand?() }
        seek.isEdge = true
        for view in [title, below, seek] as [NSView] { addSubview(view) }
        for button in buttons { button.isHidden = true; button.alphaValue = 0; button.weight = 0.46; addSubview(button) }
        play.weight = 0.56
        recolor()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }

    override func layout() {
        super.layout()
        let left: CGFloat = 76, right = bounds.width - 10, side: CGFloat = 27, edge = Ticker.edge
        // The song makes way for the buttons; a line being sung keeps its place underneath.
        let room = isHovered ? right - left - side * 5 - 2 : right - left - 4
        title.frame = NSRect(x: left - edge, y: 12, width: room + 2 * edge, height: 18)
        below.frame = NSRect(x: left - edge, y: 31, width: room + 2 * edge, height: 16)
        seek.frame = NSRect(x: 64, y: bounds.height - 10, width: bounds.width - 64, height: 18)
        for (i, button) in buttons.enumerated() {
            button.frame = NSRect(x: right - side * CGFloat(5 - i), y: 16, width: side, height: 27)
        }
    }

    func setHover(_ on: Bool) {
        isHovered = on
        buttons.forEach { $0.fade(on, over: 0.15) }
        needsLayout = true
    }
    func write() {
        let ready = spotify.status == .ready || spotify.status == .loading
        title.show(ready ? spotify.track?.title ?? "" : spotify.status.message)
        if ready, let line, line.kind != .wait { below.show(words: line.words) } else { below.show(ready ? spotify.track?.artist ?? "" : "") }
        title.glides = spotify.isPlaying
        below.glides = spotify.isPlaying
        seek.isHidden = !ready
        play.glyph = spotify.isPlaying ? .pause : .play
        play.setLabel(spotify.isPlaying ? "Pause" : "Play")
        seek.sync()
    }
    /// Lights up the words as they're sung.
    func follow(_ position: Double) {
        guard let words = line?.words, let i = words.lastIndex(where: { $0.at <= position }) else { return }
        below.reach(word: i, part: CGFloat((position + 0.1 - words[i].at) / max(words[i].end - words[i].at, 0.05)))
    }
    private func recolor() {
        title.ink = ink
        below.ink = ink.withAlphaComponent(0.8)
        seek.ink = ink
        buttons.forEach { $0.ink = ink }
    }
}

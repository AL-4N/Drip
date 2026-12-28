import AppKit

/// Text, buttons and position bar, drawn over the animation.
final class Face: NSView {
    let spotify: Spotify
    var onTheme: (() -> Void)?
    var onOptions: (() -> Void)?
    var onFull: (() -> Void)?
    var onMini: (() -> Void)?
    /// A click on the picture itself, in points from the top left, and the moment it was made.
    var onTap: ((NSPoint, Double) -> Void)?
    /// The button is being held down there, then let go.
    var onHold: ((NSPoint) -> Void)?
    var onRelease: (() -> Void)?
    /// Where the song drops, marked on the song bar.
    var marks: [Double] { get { seek.marks } set { seek.marks = newValue } }
    var ink = NSColor(white: 0.96, alpha: 1) { didSet { if ink != oldValue { recolor() } } }

    private let title = Ticker(), artist = Ticker(), times = NSTextField(labelWithString: "")
    private let seek: SeekBar
    private let back = GlyphButton(.previous, "Previous song"), play = GlyphButton(.play, "Play"), forward = GlyphButton(.next, "Next song")
    private let look = GlyphButton(.look, "Next theme"), more = GlyphButton(.options, "Options"), mini = GlyphButton(.mini, "Mini bar")
    private let expand: GlyphButton
    private let shuffle = GlyphButton(.shuffle, "Shuffle"), again = GlyphButton(.again, "Repeat")
    private let volume = Slider(label: "Volume")
    private let backGlass = Glass(), playGlass = Glass(), forwardGlass = Glass(), extras = Glass(), tools = Glass()
    private let isFull: Bool
    private let grip = Grip()
    private let empty: EmptyCard
    private let toast = Toast(), combo = ComboView()
    private var isBusy = false                             // clicking along, so the buttons keep out of the way
    private(set) var isHovered = false
    private var wasReady = true
    /// A theme to play with is on, so the buttons in the middle wait until the pointer settles near them.
    var isPlayful = false { didSet { if isPlayful != oldValue { isNear = false; showControls() } } }
    private var isNear = false, last: (spot: NSPoint, time: Double)?, settling: Timer?

    init(spotify: Spotify, isFull: Bool = false) {
        self.spotify = spotify
        self.isFull = isFull
        seek = SeekBar(spotify: spotify)
        empty = EmptyCard(spotify: spotify)
        expand = GlyphButton(isFull ? .shrink : .expand, isFull ? "Leave full screen" : "Full screen")
        super.init(frame: .zero)
        wantsLayer = true
        for label in [title, artist] { label.isCentred = isFull; addSubview(label) }
        times.alignment = .right
        times.alphaValue = 0
        times.setAccessibilityElement(false)
        addSubview(times)
        seek.onMove = { [weak self] in self?.tell($0) }

        back.onPress = { spotify.previous() }
        play.onPress = { spotify.playPause() }
        forward.onPress = { spotify.next() }
        look.onPress = { [weak self] in self?.onTheme?() }
        more.onPress = { [weak self] in self?.onOptions?() }
        expand.onPress = { [weak self] in self?.onFull?() }
        mini.onPress = { [weak self] in self?.onMini?() }
        shuffle.onPress = { spotify.toggleShuffle() }
        again.onPress = { spotify.toggleRepeat() }
        volume.marksMiddle = false
        volume.paper = .black
        volume.toolTip = "Volume"
        volume.onChange = { spotify.setVolume(Int(($0 * 100).rounded())) }
        for (glass, button) in [(backGlass, back), (playGlass, play), (forwardGlass, forward)] { glass.content.addSubview(button) }
        play.weight = 0.42; back.weight = 0.38; forward.weight = 0.38
        [shuffle, volume, again].forEach(extras.content.addSubview)
        (isFull ? [look, more, expand] : [mini, expand, look, more]).forEach(tools.content.addSubview)
        [seek, backGlass, playGlass, forwardGlass, extras, tools, grip, empty, combo, toast].forEach(addSubview)
        for view in [backGlass, playGlass, forwardGlass, extras, tools, grip] as [NSView] { view.alphaValue = 0; view.isHidden = true }
        empty.isHidden = true
        recolor()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // A click bursts, a drag moves the window, and holding still winds the picture up.
    private var press: NSEvent?, holding: Timer?, isHolding = false, lastTap = 0.0
    private func spot(_ event: NSEvent) -> NSPoint { convert(event.locationInWindow, from: nil) }
    override func mouseDown(with event: NSEvent) {
        press = event
        // In the middle of clicking along, the answer comes on the way down so it feels in time.
        if event.timestamp - lastTap < 1.6 { tap(event) }
        holding?.invalidate()
        holding = Timer.scheduledTimer(withTimeInterval: 0.32, repeats: false) { [weak self] _ in self?.startHolding() }
    }
    private func tap(_ event: NSEvent) {
        guard lastTap != event.timestamp else { return }
        lastTap = event.timestamp
        onTap?(spot(event), event.timestamp)
        tick()
    }
    private func startHolding() {
        guard let press else { return }
        isHolding = true
        onHold?(spot(press))
        setBusy(true)
        // Ticks under the finger, closer and closer together.
        var pause = 0.24
        func next() {
            holding = Timer.scheduledTimer(withTimeInterval: pause, repeats: false) { [weak self] _ in
                guard let self, isHolding else { return }
                tick()
                pause = max(pause * 0.86, 0.055)
                next()
            }
        }
        next()
    }
    private func stopHolding() {
        holding?.invalidate()
        holding = nil
        guard isHolding else { return }
        isHolding = false
        onRelease?()
        if !isCounting { setBusy(false) }
    }
    override func mouseDragged(with event: NSEvent) {
        if isHolding { onHold?(spot(event)); return }
        guard !isFull, let start = press else { return }
        let a = start.locationInWindow, b = event.locationInWindow
        guard hypot(a.x - b.x, a.y - b.y) > 3 else { return }
        press = nil
        holding?.invalidate()
        window?.performDrag(with: start)
    }
    override func mouseUp(with event: NSEvent) {
        guard let start = press else { return }
        press = nil
        if isHolding { stopHolding() } else { holding?.invalidate(); tap(start) }
    }

    // MARK: Clicking along

    private var isCounting = false
    /// A run of clicks on the beat. The buttons step aside from the second one on.
    func count(_ run: Int, lasts: Double) {
        isCounting = true
        combo.show(run, scale: min(max(k, 0.8), 2.4), lasts: lasts)
        if run >= 3 { setBusy(true) }
    }
    func stopCounting() {
        guard isCounting else { return }
        isCounting = false
        combo.hide()
        if !isHolding { setBusy(false) }
    }
    func shout(_ text: String, at point: NSPoint, _ color: NSColor) { shout(text, at: point, size: 17 * min(max(k, 0.85), 2.2), color: color, clearOf: combo.isHidden ? .zero : combo.frame) }
    private func setBusy(_ on: Bool) {
        guard on != isBusy else { return }
        isBusy = on
        showControls()
    }
    private var k: CGFloat { isFull ? min(bounds.width / Layout.width, bounds.height / Layout.height(text: settings.look.showsText)) : bounds.width / Layout.width }

    override func layout() {
        super.layout()
        let k = k, w = bounds.width, h = bounds.height
        title.font = .systemFont(ofSize: max(13, 17 * k), weight: .bold)
        artist.font = .systemFont(ofSize: max(11, 13 * k), weight: .medium)
        times.font = .monospacedDigitSystemFont(ofSize: max(10, 11.5 * k), weight: .medium)
        let pad = isFull ? max((w - 300 * k) / 2, 16 * k) : 16 * k, bar: CGFloat = 14, edge = Ticker.edge
        let titleH = ceil(title.font.ascender - title.font.descender) + 2, artistH = ceil(artist.font.ascender - artist.font.descender) + 2
        var y = h - 7 * k - bar
        seek.frame = NSRect(x: pad, y: y, width: w - 2 * pad, height: bar)
        y -= artistH + 2 * k
        let room = ceil(times.intrinsicContentSize.width) + 6, timeW = isHovered ? room + 2 : 0      // a little over, or the last digit loses its edge
        times.frame = NSRect(x: w - pad - room + 2, y: y + (artistH - times.intrinsicContentSize.height) / 2, width: room, height: times.intrinsicContentSize.height)
        artist.frame = NSRect(x: pad - edge, y: y, width: w - 2 * pad + 2 * edge - (isFull ? 0 : timeW), height: artistH)
        y -= titleH
        title.frame = NSRect(x: pad - edge, y: y, width: w - 2 * pad + 2 * edge, height: titleH)

        // Transport in the middle of the cover, extras under it, window tools in the corner.
        let b = min(max(k, 0.80), 1.4), middle = Layout.cover * k / 2 - 8 * b, big = 58 * b, small = 44 * b, gap = 12 * b
        playGlass.frame = NSRect(x: (w - big) / 2, y: middle - big / 2, width: big, height: big).integral
        backGlass.frame = NSRect(x: playGlass.frame.minX - gap - small, y: middle - small / 2, width: small, height: small).integral
        forwardGlass.frame = NSRect(x: playGlass.frame.maxX + gap, y: middle - small / 2, width: small, height: small).integral
        for (glass, button) in [(backGlass, back), (playGlass, play), (forwardGlass, forward)] {
            glass.radius = glass.frame.height / 2
            button.frame = NSRect(origin: .zero, size: glass.frame.size)
        }
        let low = 34 * b, wide = big + 2 * (small + gap)
        extras.frame = NSRect(x: (w - wide) / 2, y: playGlass.frame.maxY + 12 * b, width: wide, height: low).integral
        extras.radius = low / 2
        shuffle.frame = NSRect(x: 4 * b, y: 0, width: low, height: low)
        again.frame = NSRect(x: wide - low - 4 * b, y: 0, width: low, height: low)
        volume.frame = NSRect(x: low + 10 * b, y: 0, width: wide - 2 * low - 20 * b, height: low)
        let buttons = tools.content.subviews, side = 32 * b
        tools.frame = NSRect(x: w - 10 * b - side * CGFloat(buttons.count) - 6 * b, y: 10 * b, width: side * CGFloat(buttons.count) + 6 * b, height: side).integral
        tools.radius = side / 2
        for (i, button) in buttons.enumerated() { button.frame = NSRect(x: 3 * b + CGFloat(i) * side, y: 0, width: side, height: side) }
        grip.frame = NSRect(x: w - 24, y: h - 24, width: 24, height: 24)

        toast.ground = title.frame.minY
        toast.place(in: bounds, scale: b)
        combo.frame.origin = NSPoint(x: 8 * b, y: 6 * b)
        let card = empty.fit(width: min(w - 24, 280))
        empty.frame = NSRect(x: (w - card.width) / 2, y: (h - card.height) / 2, width: card.width, height: card.height).integral
    }

    func setHover(_ on: Bool) {
        isHovered = on
        spotify.isWatched = on
        let ready = spotify.status == .ready
        showControls()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            times.animator().alphaValue = on && ready ? 0.75 : 0
        }
        seek.sync()                                        // fills in the time
        needsLayout = true
    }
    /// Where the pointer is on the picture. Nil once it leaves.
    func follow(_ p: NSPoint?) {
        guard let p, isPlayful else { settling?.invalidate(); isNear = false; last = nil; return }
        let now = ProcessInfo.processInfo.systemUptime, fast = last.map { hypot(p.x - $0.spot.x, p.y - $0.spot.y) / max(now - $0.time, 0.001) } ?? 0
        last = (p, now)
        let room = -12 * min(max(k, 0.8), 1.4), zone = backGlass.frame.union(forwardGlass.frame).union(playGlass.frame).union(extras.frame).insetBy(dx: room, dy: room)
        guard zone.contains(p) else {
            settling?.invalidate()
            if isNear { isNear = false; showControls() }
            return
        }
        guard !isNear, settling?.isValid != true || fast > 240 else { return }
        settling?.invalidate()
        settling = Timer.scheduledTimer(withTimeInterval: 0.18, repeats: false) { [weak self] _ in
            guard let self, isPlayful, isHovered else { return }
            isNear = true
            showControls()
        }
    }
    private func showControls() {
        let on = isHovered && !isBusy, ready = spotify.status == .ready
        for glass in [backGlass, playGlass, forwardGlass, extras] { glass.fade(on && ready && (isNear || !isPlayful)) }
        tools.fade(on)
        if !isFull { grip.fade(on) }
    }
    /// A word or two about what a key or button just did.
    func say(_ text: String, _ symbol: String, lasts: Double = 1.3) { toast.show(text, symbol, in: bounds, low: isHovered, lasts: lasts) }
    private func tell(_ position: Double) {
        guard isHovered, let length = spotify.track?.duration, length > 0 else { return }
        times.stringValue = isFull ? "" : "\(clock(position)) / \(clock(length))"
    }

    func show(_ track: Track) {
        let labels = [title, artist]
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = title.text.isEmpty ? 0 : 0.25
            labels.forEach { $0.animator().alphaValue = 0 }
        }, completionHandler: { [weak self] in
            guard let self else { return }
            title.show(track.title)
            artist.show(track.artist)
            needsLayout = true
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.35
                labels.forEach { $0.animator().alphaValue = 1 }
            }
        })
    }

    func updateStatus() {
        play.glyph = spotify.isPlaying ? .pause : .play
        play.setLabel(spotify.isPlaying ? "Pause" : "Play")
        let ready = spotify.status == .ready || spotify.status == .loading, isShown = ready && settings.look.showsText
        empty.update()
        if empty.isHidden == !ready { empty.fade(!ready, over: 0.3); if !ready { empty.spring(from: 0.9) } }
        [title, artist, seek, times].forEach { $0.isHidden = !isShown }
        if !ready { [backGlass, playGlass, forwardGlass, extras].forEach { $0.fade(false) } }
        if ready, !wasReady, isHovered { setHover(true) }  // the pointer was already waiting here
        wasReady = ready
        title.glides = spotify.isPlaying
        artist.glides = spotify.isPlaying
        shuffle.isLit = spotify.shuffles
        again.isLit = spotify.repeats
        if !volume.isHeld { volume.value = Double(spotify.volume) / 100 }
        seek.sync()
        needsLayout = true
    }

    private func recolor() {
        title.ink = ink
        artist.ink = ink.withAlphaComponent(0.72)
        times.textColor = ink
        seek.ink = ink
        grip.ink = ink
    }
}

/// A small label that comes and goes by itself.
final class Toast: Flipped {
    private let glass = Glass(shade: 0.36), icon = Symbol(), label = NSTextField(labelWithString: "")
    private var turn = 0, scale: CGFloat = 1, isLow = false
    /// Where the picture ends. With the buttons out it sits just over this, or it would cover them.
    var ground: CGFloat = 0

    init() {
        super.init(frame: .zero)
        isHidden = true
        alphaValue = 0
        label.textColor = .white
        addSubview(glass)
        glass.content.addSubview(icon)
        glass.content.addSubview(label)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func place(in space: NSRect, scale: CGFloat) {
        self.scale = scale
        label.font = .systemFont(ofSize: 13 * scale, weight: .semibold)
        let text = label.intrinsicContentSize, tall = 32 * scale, side = 18 * scale
        let wide = min(ceil(text.width) + side + 32 * scale, space.width - 20)
        frame = NSRect(x: isLow ? (space.width - wide) / 2 : 12 * scale, y: isLow ? ground - tall - 8 * scale : 10 * scale, width: wide, height: tall).integral
        glass.frame = bounds
        glass.radius = tall / 2
        icon.frame = NSRect(x: 11 * scale, y: 0, width: side, height: tall)
        label.frame = NSRect(x: side + 17 * scale, y: (tall - text.height) / 2, width: wide - side - 26 * scale, height: text.height)
    }
    func show(_ text: String, _ symbol: String, in space: NSRect, low: Bool, lasts: Double) {
        turn += 1
        isLow = low
        let this = turn
        label.stringValue = text
        icon.show(symbol, size: 12 * scale)
        place(in: space, scale: scale)
        if alphaValue < 0.5 { spring(from: 0.8) }
        fade(true, over: 0.12)
        DispatchQueue.main.asyncAfter(deadline: .now() + lasts) { [weak self] in
            guard let self, turn == this else { return }
            fade(false, over: 0.35)
        }
    }
}

/// What shows when there's nothing to play yet, with the one thing that fixes it.
final class EmptyCard: Flipped {
    private let spotify: Spotify
    private let glass = Glass(shade: 0.38), icon = Symbol()
    private let heading = NSTextField(labelWithString: ""), detail = NSTextField(wrappingLabelWithString: "")
    private let button = PillButton("")

    init(spotify: Spotify) {
        self.spotify = spotify
        super.init(frame: .zero)
        wantsLayer = true
        glass.radius = 22
        addSubview(glass)
        heading.font = .systemFont(ofSize: 15, weight: .bold)
        heading.textColor = .white
        heading.alignment = .center
        detail.font = .systemFont(ofSize: 12, weight: .medium)
        detail.textColor = NSColor(white: 1, alpha: 0.78)
        detail.alignment = .center
        detail.isSelectable = false
        button.isProminent = true
        button.ink = .white
        button.paper = .black
        button.onPress = { [weak self] in self?.fix() }
        for view in [icon, heading, detail, button] as [NSView] { glass.content.addSubview(view) }
        update()
    }
    required init?(coder: NSCoder) { fatalError() }

    func update() {
        let new: (String, String, String, String?)
        switch spotify.status {
        case .needsPermission: new = ("lock.fill", "One switch to turn on", "macOS needs your OK before Drip can see what Spotify is playing. Turn on Spotify under Drip.", "Open settings")
        case .notRunning: new = ("music.note", "Spotify isn't open", "Open it and play a song to get started.", "Open Spotify")
        default: new = ("play.circle.fill", "Nothing playing", "Play a song in Spotify and Drip joins in.", nil)
        }
        icon.show(new.0, size: 26)
        heading.stringValue = new.1
        detail.stringValue = new.2
        button.isHidden = new.3 == nil
        if let name = new.3 { button.title = name }
        needsLayout = true
    }
    func fit(width: CGFloat) -> NSSize {
        detail.preferredMaxLayoutWidth = width - 32
        let text: CGFloat = 86 + ceil(detail.intrinsicContentSize.height), rest: CGFloat = button.isHidden ? 20 : 62
        return NSSize(width: width, height: text + rest)
    }
    override func layout() {
        super.layout()
        glass.frame = bounds
        let w = bounds.width
        icon.frame = NSRect(x: 0, y: 20, width: w, height: 32)
        heading.frame = NSRect(x: 8, y: 62, width: w - 16, height: 20)
        detail.preferredMaxLayoutWidth = w - 32
        let tall = ceil(detail.intrinsicContentSize.height)
        detail.frame = NSRect(x: 16, y: 86, width: w - 32, height: tall)
        button.frame = NSRect(x: (w - 140) / 2, y: 86 + tall + 14, width: 140, height: 32)
    }
    private func fix() {
        if spotify.status == .needsPermission { return openSettings("Privacy_Automation") }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Spotify.bundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }
}

extension Spotify.Status {
    var message: String {
        switch self {
        case .needsPermission: return "Drip can't see Spotify yet."
        case .notRunning: return "Spotify isn't open."
        default: return "Play something in Spotify."
        }
    }
}

func openSettings(_ pane: String) {
    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
}

/// Bottom-right corner handle. The window leaves out macOS's own edge resizing, which
/// would swallow clicks here. Resizes with the top-left corner staying put.
final class Grip: NSView {
    var ink = NSColor.white { didSet { needsDisplay = true } }
    private var start: (mouse: NSPoint, frame: NSRect)?

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirty: NSRect) {
        ink.withAlphaComponent(0.55).setStroke()
        let arc = NSBezierPath()   // follows the window's rounded corner
        arc.appendArc(withCenter: NSPoint(x: 7, y: 23), radius: 11, startAngle: 285, endAngle: 345)
        arc.lineWidth = 2
        arc.lineCapStyle = .round
        arc.stroke()
    }
    override func mouseDown(with event: NSEvent) {
        if let window { start = (NSEvent.mouseLocation, window.frame) }
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start, let panel = window as? Panel else { return }
        let mouse = NSEvent.mouseLocation
        let dx = mouse.x - start.mouse.x, dy = (start.mouse.y - mouse.y) * Layout.width / Layout.height(text: settings.look.showsText)
        panel.resize(toWidth: start.frame.width + (abs(dx) > abs(dy) ? dx : dy))
    }
    override func mouseUp(with event: NSEvent) { start = nil; (window as? Panel)?.onResized?() }
}

import AppKit

/// The drawer that slides out from behind the player.
final class Sidebar: QuietPanel {
    static let size = NSSize(width: 288, height: 466)
    private static let gap: CGFloat = 10

    private let content: SidebarView
    private weak var player: NSPanel?
    private var isInside = false        // over a full-screen player instead of beside a small one
    private(set) var isOpen = false
    private var onRight = true
    private var settle: Timer?

    init(player: NSPanel, stage: Stage, actions: SidebarView.Actions) {
        self.player = player
        content = SidebarView(stage: stage, actions: actions)
        super.init(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        title = "Drip options"
        contentView = content
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { close() } else { player?.keyDown(with: event) }
    }

    func attach(to window: NSPanel, inside: Bool) {
        player = window
        isInside = inside
        level = window.level
    }

    func toggle() { isOpen ? close() : open() }
    func refresh() { content.refresh() }
    func refreshScore() { content.refreshScore() }

    func open() {
        guard let player, !isOpen else { return }
        isOpen = true
        level = player.level
        content.isOpen = true
        content.findTheme()
        content.refresh()
        onRight = hasRoomOnRight
        let end = place()
        setFrame(end.offsetBy(dx: isInside ? 70 : onRight ? -70 : 70, dy: 0), display: true)
        alphaValue = 0
        player.addChildWindow(self, ordered: isInside ? .above : .below)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.28
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
            animator().setFrame(end, display: true)
            animator().alphaValue = 1
        }
    }

    override func close() { close(animated: true) }
    func close(animated: Bool) {
        guard isOpen else { return }
        isOpen = false
        let finish = { [weak self] in
            guard let self, !isOpen else { return }
            parent?.removeChildWindow(self)
            orderOut(nil)
            content.isOpen = false
        }
        guard animated else { return finish() }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            animator().setFrame(frame.offsetBy(dx: isInside ? 70 : onRight ? -70 : 70, dy: 0), display: true)
            animator().alphaValue = 0
        }, completionHandler: finish)
    }

    /// Stay beside the player, and change sides once a drag leaves no room.
    func follow(animated: Bool = false) {
        guard isOpen else { return }
        settle?.invalidate()
        settle = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in
            guard let self, isOpen else { return }
            onRight = hasRoomOnRight
            let end = place()
            guard end != frame else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                self.animator().setFrame(end, display: true)
            }
        }
        if !animated { setFrame(place(), display: true) }
    }

    private var hasRoomOnRight: Bool {
        guard let player = self.player, let screen = (player.screen ?? NSScreen.main)?.visibleFrame else { return true }
        return player.frame.maxX + Self.gap + Self.size.width <= screen.maxX
    }
    private func place() -> NSRect {
        guard let f = player?.frame else { return frame }
        if isInside { return NSRect(origin: NSPoint(x: f.maxX - Self.size.width - 28, y: f.midY - Self.size.height / 2), size: Self.size) }
        var y = f.maxY - Self.size.height
        if let screen = (player?.screen ?? NSScreen.main)?.visibleFrame {
            y = min(max(y, screen.minY + 4), screen.maxY - Self.size.height)
        }
        return NSRect(x: onRight ? f.maxX + Self.gap : f.minX - Self.gap - Self.size.width, y: y,
                      width: Self.size.width, height: Self.size.height)
    }
}

final class SidebarView: NSView {
    struct Actions {
        var resize: (CGFloat) -> Void
        var close: () -> Void
        var quit: () -> Void
        var width: () -> CGFloat
        var lyrics: () -> String
        var shortcutWorks: () -> Bool
        var score: () -> Score.Book
        var song: () -> Score.Song?
        var startOver: () -> Void
    }
    static let widths: [CGFloat] = [220, 300, 420, 560]

    /// The previews only run while they can be seen.
    var isOpen = false { didSet { if isOpen { login.isOn = LoginItem.isOn }; showTab() } }

    private let stage: Stage, gallery: Surface
    private let actions: Actions
    private let tabs = Choice(["Themes", "Look", "Player", "Score"])
    private let pages = Choice(["Play with", "Watch"], labels: ["Themes to play with", "Themes to watch"])
    private let closeButton = PillButton("✕", label: "Close options")
    private var tiles: [ThemeTile] = []
    private let rim = Rim(radius: 18)

    /// A tab of labelled controls with buttons along the bottom.
    private final class Page: NSView {
        struct Row { var label: NSTextField, note: NSTextField?, control: NSView, height: CGFloat }
        var rows: [Row] = [], buttons: [PillButton] = []
        var controls: [NSView] { rows.map(\.control) + buttons }
        override var isFlipped: Bool { true }

        private func text(_ string: String, size: CGFloat, weight: NSFont.Weight) -> NSTextField {
            let label = NSTextField(labelWithString: string)
            label.font = .systemFont(ofSize: size, weight: weight)
            label.setAccessibilityElement(false)
            label.lineBreakMode = .byTruncatingTail
            addSubview(label)
            return label
        }
        /// `reading` turns a slider's value into words, shown while it's being used.
        func row(_ title: String, _ control: NSView, _ height: CGFloat, note: String? = nil, reading: ((Double) -> String)? = nil) {
            addSubview(control)
            let label = text(title, size: 13, weight: .medium)
            rows.append(Row(label: label, note: note.map { text($0, size: 11, weight: .regular) }, control: control, height: height))
            guard let slider = control as? Slider, let reading else { return }
            slider.onAttention = { [weak self, weak slider, weak label] on in
                guard let slider, let label else { return }
                label.stringValue = on ? reading(slider.value) : title
                label.font = on ? .monospacedDigitSystemFont(ofSize: 13, weight: .medium) : .systemFont(ofSize: 13, weight: .medium)
                self?.needsLayout = true
            }
        }
        override func layout() {
            super.layout()
            let w = bounds.width
            var y: CGFloat = 0
            for row in rows {
                let size = row.control is Switch ? NSSize(width: 38, height: 22) : NSSize(width: 158, height: row.control is Slider ? 26 : 30)
                row.control.frame = NSRect(x: w - size.width, y: y + (34 - size.height) / 2, width: size.width, height: size.height)
                row.label.sizeToFit()
                row.label.frame.origin = NSPoint(x: -2, y: y + (34 - row.label.frame.height) / 2)
                row.note?.frame = NSRect(x: -2, y: y + 27, width: w + 2, height: 15)
                y += row.height
            }
            let each = (w - 10 * CGFloat(buttons.count - 1)) / CGFloat(max(buttons.count, 1))
            for (i, button) in buttons.enumerated() {
                button.frame = NSRect(x: CGFloat(i) * (each + 10), y: bounds.height - 46, width: each, height: 30)
            }
        }
    }
    private let looks = Page(), player = Page(), keys = KeyList(), scores = ScorePage()
    private var isShowingKeys = false
    private let strength = Slider(label: "Strength"), smoothness = Slider(label: "Smoothness"), speed = Slider(label: "Speed")
    private let color = Slider(label: "Color"), glow = Slider(label: "Glow")
    private let energy = Choice(["Chill", "Big", "Max"], labels: ["Chill energy", "Big energy", "Max energy"])
    private let background = Choice(["Auto", "Dark", "Light"])
    private let popOut = Switch(label: "Pop-out covers"), shuffle = Switch(label: "New theme every song"), drops = Switch(label: "New theme on drops")
    private let view = Choice(["Player", "Mini", "Full"], labels: ["Player", "Mini bar", "Full screen"])
    private let size = Choice(["S", "M", "L", "XL"], labels: ["Small", "Medium", "Large", "Extra large"])
    private let text = Switch(label: "Song name"), lyrics = Switch(label: "Lyrics"), wallpaper = Switch(label: "Live wallpaper")
    private let onTop = Switch(label: "Keep on top"), shortcut = Switch(label: "Show or hide with \(Shortcut.name)"), login = Switch(label: "Open at login"), eases = Switch(label: "Go easy during games")
    private let timing = Slider(label: "Lyric timing"), spills = Switch(label: "Glow past the edges")
    private let reset = PillButton("Reset look"), help = PillButton("Shortcuts"), quit = PillButton("Quit Drip")

    init(stage: Stage, actions: Actions) {
        self.stage = stage
        self.actions = actions
        gallery = stage.add(.gallery)
        super.init(frame: NSRect(origin: .zero, size: Sidebar.size))
        wantsLayer = true
        layer?.cornerRadius = 18
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true

        addSubview(gallery)
        for theme in Theme.playful + Theme.watched {
            let tile = ThemeTile(theme)
            tile.onPress = { settings.look.theme = theme }
            tile.onFavorite = { settings.toggleFavorite(theme) }
            tiles.append(tile)
            addSubview(tile)
        }
        for view in [looks, player, keys, scores, pages, tabs, closeButton] as [NSView] { addSubview(view) }
        pages.onChange = { [weak self] _ in self?.layTiles(); self?.showTab(sliding: true) }
        rim.autoresizingMask = [.width, .height]
        rim.frame = bounds
        addSubview(rim)

        let percent = { (v: Double) in "\(Int((v * 200).rounded()))%" }
        looks.row("Energy", energy, 42)
        for (name, slider) in [("Strength", strength), ("Smoothness", smoothness), ("Speed", speed), ("Color", color), ("Glow", glow)] { looks.row(name, slider, name == "Glow" ? 38 : 30, reading: percent) }
        looks.row("Background", background, 42)
        looks.row("Pop-out covers", popOut, 32); looks.row("New theme every song", shuffle, 32); looks.row("New theme on drops", drops, 48, note: " ")
        looks.buttons = [reset]
        looks.addSubview(reset)

        player.row("View", view, 36); player.row("Size", size, 38); player.row("Song name", text, 30)
        player.row("Lyrics", lyrics, 44, note: " ")
        player.row("Lyric timing", timing, 32) { v in
            let shift = (v - 0.5) * 2
            return abs(shift) < 0.05 ? "On time" : String(format: shift > 0 ? "%.1f s later" : "%.1f s sooner", abs(shift))
        }
        player.row("Glow past the edges", spills, 30); player.row("Live wallpaper", wallpaper, 30); player.row("Go easy during games", eases, 30)
        player.row("Keep on top", onTop, 30); player.row("Show or hide with \(Shortcut.name)", shortcut, 30); player.row("Open at login", login, 30)
        player.buttons = [help, quit]
        player.addSubview(help)
        player.addSubview(quit)

        tabs.selected = 0
        tabs.onChange = { [weak self] _ in self?.isShowingKeys = false; self?.showTab(sliding: true) }
        help.onPress = { [weak self] in self?.isShowingKeys = true; self?.showTab(sliding: true) }
        keys.back.onPress = { [weak self] in self?.isShowingKeys = false; self?.showTab(sliding: true) }
        timing.onChange = { settings.lyricShift = ($0 - 0.5) * 2 }
        closeButton.onPress = actions.close
        strength.onChange = { settings.look.strength = $0 }
        smoothness.onChange = { settings.look.smoothness = $0 }
        speed.onChange = { settings.look.speed = $0 }
        color.onChange = { settings.look.color = $0 }
        glow.onChange = { settings.look.glow = $0 }
        background.onChange = { settings.look.background = .init(rawValue: $0) ?? .auto }
        popOut.onChange = { settings.look.popsOut = $0 }
        shuffle.onChange = { settings.shuffles = $0 }
        drops.onChange = { settings.switchesOnDrops = $0 }
        energy.onChange = { settings.look.hype = .init(rawValue: $0) ?? .max }
        view.onChange = { settings.view = .init(rawValue: $0) ?? .player }
        size.onChange = { actions.resize(Self.widths[$0]) }
        text.onChange = { settings.look.showsText = $0 }
        lyrics.onChange = { settings.lyrics = $0 }
        wallpaper.onChange = { settings.wallpaper = $0 }
        spills.onChange = { settings.spills = $0 }
        eases.onChange = { settings.easesInGames = $0 }
        scores.rewards.onChange = { settings.rewards = $0 }
        scores.onStartOver = actions.startOver
        onTop.onChange = { settings.staysOnTop = $0 }
        shortcut.onChange = { settings.shortcut = $0 }
        login.onChange = { [weak self] in LoginItem.set($0); self?.login.isOn = LoginItem.isOn }
        reset.onPress = { settings.resetLook() }
        quit.onPress = actions.quit
        showTab()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    private func showTab(sliding: Bool = false) {
        let tab = tabs.selected ?? 0
        gallery.isHidden = tab != 0
        pages.isHidden = tab != 0
        tiles.forEach { $0.isHidden = tab != 0 || !shownThemes.contains($0.theme) }
        looks.isHidden = tab != 1
        player.isHidden = tab != 2 || isShowingKeys
        keys.isHidden = tab != 2 || !isShowingKeys
        scores.isHidden = tab != 3
        if tab == 3 { refreshScore() }
        gallery.isShown = isOpen && tab == 0
        guard sliding, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        for page in tab == 0 ? tiles.filter({ !$0.isHidden }) as [NSView] : [looks, player, keys, scores] where !page.isHidden {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.duration = 0.22
            page.wantsLayer = true
            page.layer?.add(fade, forKey: "appear")
        }
    }

    override func layout() {
        super.layout()
        let pad: CGFloat = 16, w = bounds.width - 2 * pad
        tabs.frame = NSRect(x: pad, y: 14, width: w - 38, height: 30)
        closeButton.frame = NSRect(x: bounds.width - pad - 30, y: 14, width: 30, height: 30)

        pages.frame = NSRect(x: pad, y: 54, width: w, height: 28)
        layTiles()
        for page in [looks, player, keys, scores] as [NSView] { page.frame = NSRect(x: pad, y: 54, width: w, height: bounds.height - 54) }
    }
    private var shownThemes: [Theme] { pages.selected == 1 ? Theme.watched : Theme.playful }
    private func layTiles() {
        let pad: CGFloat = 16, w = bounds.width - 2 * pad, top: CGFloat = 93, themes = shownThemes
        // Twelve get a bigger picture each than twenty.
        let across = themes.count > 12 ? 4 : 3, side: CGFloat = across == 4 ? 53 : 72, stepY: CGFloat = across == 4 ? 74 : 92.5, gapX = (w - CGFloat(across) * side) / CGFloat(across - 1)
        gallery.frame = NSRect(x: pad, y: top, width: w, height: 370)
        let spots = themes.indices.map { NSRect(x: CGFloat($0 % across) * (side + gapX), y: CGFloat($0 / across) * stepY, width: side, height: side) }
        stage.setTiles(spots, of: themes, on: gallery)
        for (theme, rect) in zip(themes, spots) {          // the outline sits just outside the preview
            tiles.first { $0.theme == theme }?.frame = NSRect(x: pad + rect.minX - 4, y: top + rect.minY - 4, width: side + 8, height: side + 8 + 13)
        }
    }
    /// Opens on the page the current theme is on.
    func findTheme() {
        pages.selected = settings.look.theme.hint == nil ? 1 : 0
        layTiles()
        showTab()
    }

    /// The numbers move while music plays, so they're read again every second they can be seen.
    func refreshScore() {
        guard isOpen, !scores.isHidden else { return }
        scores.book = actions.score()
        scores.song = actions.song()
    }

    /// Matches the controls to the settings, and the colours to the cover.
    func refresh() {
        let look = settings.look
        strength.value = look.strength; smoothness.value = look.smoothness; speed.value = look.speed
        color.value = look.color; glow.value = look.glow
        background.selected = look.background.rawValue
        popOut.isOn = look.popsOut; shuffle.isOn = settings.shuffles; drops.isOn = settings.switchesOnDrops; energy.selected = look.hype.rawValue
        view.selected = settings.view.rawValue
        size.selected = Self.widths.firstIndex(of: actions.width())
        if !timing.isHeld { timing.value = settings.lyricShift / 2 + 0.5 }
        text.isOn = look.showsText; lyrics.isOn = settings.lyrics; wallpaper.isOn = settings.wallpaper; spills.isOn = settings.spills; eases.isOn = settings.easesInGames; scores.rewards.isOn = settings.rewards
        refreshScore()
        onTop.isOn = settings.staysOnTop; shortcut.isOn = settings.shortcut && actions.shortcutWorks()
        player.rows.compactMap(\.note).first?.stringValue = actions.lyrics()
        let liked = settings.favorites.count
        looks.rows.compactMap(\.note).first?.stringValue = liked > 1 ? "Picks from your \(liked) favorites" : "Heart two or more themes to pick from those"
        tiles.forEach { $0.isOn = $0.theme == look.theme; $0.isFavorite = settings.favorites.contains($0.theme) }

        let light = look.isLight(for: look.theme, stage.palette)
        let ink = NSColor(white: light ? 0.07 : 0.96, alpha: 1)
        let c = look.background(for: look.theme, stage.palette) + SIMD3(repeating: light ? 0.03 : 0.035)
        let paper = NSColor(srgbRed: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1)
        keys.ink = ink; keys.back.ink = ink; keys.back.paper = paper
        scores.ink = ink
        for control in [scores.rewards, scores.again] as [Control] { control.ink = ink; control.paper = paper }
        for control in looks.controls + player.controls + [tabs, pages, closeButton] + tiles {
            if let choice = control as? Choice { choice.ink = ink; choice.paper = paper }
            if let control = control as? Control { control.ink = ink; control.paper = paper }
        }
        for row in looks.rows + player.rows {
            row.label.textColor = ink
            row.note?.textColor = ink.withAlphaComponent(0.72)
        }
        let fade = CABasicAnimation(keyPath: "backgroundColor")
        fade.fromValue = layer?.presentation()?.backgroundColor ?? layer?.backgroundColor
        fade.duration = 0.5
        layer?.backgroundColor = paper.cgColor
        if window?.isVisible == true { layer?.add(fade, forKey: "paper") }
    }
}

/// What each key does once Drip has been clicked.
final class KeyList: Flipped {
    var ink = NSColor.white { didSet { needsDisplay = true } }
    let back = PillButton("Back")
    private static let keys = [("Space", "Play or pause"), ("←  →", "Previous or next song"), ("↑  ↓", "Volume"), ("B", "Tap along to the beat"), ("D", "Back to the drop"), ("T", "Next theme"), ("H", "Heart this theme"),
                               ("L", "Lyrics"), ("M", "Mini bar"), ("F", "Full screen"), ("O", "Options")]

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(back)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityValue("Click Drip first, then: " + Self.keys.map { "\($0.0), \($0.1)" }.joined(separator: ". "))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() { super.layout(); back.frame = NSRect(x: 0, y: bounds.height - 46, width: bounds.width, height: 30) }
    override func draw(_ dirty: NSRect) {
        func write(_ text: String, _ x: CGFloat, _ y: CGFloat, _ weight: NSFont.Weight, _ alpha: CGFloat, centred: CGFloat? = nil) {
            let string = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: weight), .foregroundColor: ink.withAlphaComponent(alpha)]), size = string.size()
            string.draw(at: NSPoint(x: centred.map { x + ($0 - size.width) / 2 } ?? x, y: y - size.height / 2))
        }
        write("Click Drip, then press:", 0, 17, .medium, 0.72)
        for (i, (key, what)) in Self.keys.enumerated() {
            let y = 50 + CGFloat(i) * 29
            ink.withAlphaComponent(0.14).setFill()
            NSBezierPath(roundedRect: NSRect(x: 0, y: y - 12, width: 58, height: 24), xRadius: 7, yRadius: 7).fill()
            write(key, 0, y, .semibold, 1, centred: 58)
            write(what, 72, y, .medium, 1)
        }
    }
}

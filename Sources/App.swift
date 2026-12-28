import AppKit

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    let spotify = Spotify()
    private(set) var stage: Stage!
    private(set) var panel: Panel!, sidebar: Sidebar!
    private(set) var face: Face!, mini: MiniFace!
    private var surface: Surface!
    private(set) var full: FullScreen?, wallpaper: Wallpaper?
    private(set) var lyrics: Lyrics!
    private var shortcut: Shortcut!
    private var item: NSStatusItem!
    private var soundTimer: Timer?, lyricTimer: Timer?
    private var line: LyricLine?                           // the lyric being sung, even while a card covers it
    private var isShowingCard = false, isFirm = false, cardTurn = 0, waitingCards: [() -> Void] = []
    private(set) var score = Score()
    private var spill: Spill?
    private var run = 0, runTurn = 0, savedAt = 0          // clicks on the beat in a row, and when a miss was last let off
    private var heardFor = 0, untilStar = 40, countedDrop: Double?
    private var bag: [Theme] = [], upNext: Theme?, lastSwitch = Date.distantPast
    private var isPlayerShown = false, hasBackdrop = false
    private var hasSong = false, isStarting = true, shownText = settings.look.showsText
    private var shownView = Settings.View.player, viewBeforeFull = Settings.View.player
    private let network: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    func applicationDidFinishLaunching(_ note: Notification) {
        guard let stage = Stage(look: settings.look) else {
            let alert = NSAlert()
            alert.messageText = "Drip couldn't start its graphics."
            alert.runModal()
            return NSApp.terminate(nil)
        }
        self.stage = stage
        lyrics = Lyrics(network: network)
        lyrics.onLine = { [weak self] line in
            guard let self else { return }
            self.line = line
            mini.line = line
            // A lyric takes over from the title card; an empty moment doesn't, and nothing interrupts a countdown.
            if isShowingCard, isFirm || line == nil { return }
            isShowingCard = false
            stage.say(line)
        }
        stage.renderer.onDrop = { [weak self] in DispatchQueue.main.async { self?.dropped() } }
        stage.renderer.onWin = { [weak self] in DispatchQueue.main.async { self?.clearedWall() } }
        shortcut = Shortcut { [weak self] in self?.toggleWindow() }
        buildWindow()
        buildMenu()
        sidebar = Sidebar(player: panel, stage: stage, actions: .init(
            resize: { [weak self] in self?.pick(width: $0) },
            close: { [weak self] in self?.sidebar.close() },
            quit: { [weak self] in self?.quit() },
            width: { [weak self] in self?.shownView == .player ? self?.panel.frame.width ?? 0 : 0 },
            lyrics: { [weak self] in self?.lyricsNote ?? "" },
            shortcutWorks: { [weak self] in self?.shortcut.isOn == settings.shortcut },
            score: { [weak self] in self?.score.book ?? .init() },
            song: { [weak self] in self?.spotify.track.flatMap { self?.score.song($0.id) } },
            startOver: { [weak self] in self?.score.startOver(); self?.showFoil(); self?.sidebar.refresh() }))
        lyrics.onStatus = { [weak self] in self?.sidebar.refresh() }
        settings.onChange = { [weak self] in self?.applySettings() }
        applySettings()
        isStarting = false

        spotify.onTrack = { [weak self] in self?.load($0) }
        spotify.onChange = { [weak self] in
            guard let self else { return }
            self.stage.isPlaying = spotify.isPlaying
            // Something nice to look at until there's a song.
            if !hasSong, !hasBackdrop, spotify.status != .loading, spotify.status != .ready { hasBackdrop = true; stage.show(Cover(data: nil, name: "Drip.")); recolor() }
            updateStatus()
        }
        spotify.start()
        soundTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, spotify.isPlaying, self.stage.isSeen else { return }
            self.stage.sound.keepAlive()
            countSecond()
        }
        score.onEvent = { [weak self] in self?.reached($0) }
        for name in [NSApplication.didChangeScreenParametersNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.wallpaper?.fit() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.stage.wake(); self?.applySpill() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in self?.ease() }
    }
    /// Steps back for a game, unless the pointer is here.
    private func ease() { stage.isEased = settings.easesInGames && !face.isHovered && shownView != .full && isGameInFront() }
    /// Tests answer this themselves.
    var isGameInFront: () -> Bool = { Games.isInFront }

    // MARK: Windows

    private func buildWindow() {
        let root = Root(frame: NSRect(x: 0, y: 0, width: Layout.width, height: Layout.height(text: settings.look.showsText)))
        root.wantsLayer = true
        root.layer?.cornerRadius = 18
        root.layer?.cornerCurve = .continuous
        root.layer?.masksToBounds = true
        surface = stage.add(.player)
        face = makeFace()
        mini = MiniFace(spotify: spotify)
        mini.onExpand = { settings.view = .player }
        mini.onOptions = { [weak self] in self?.sidebar.toggle() }
        root.onHover = { [weak self] in self?.face.setHover($0); self?.mini.setHover($0); self?.ease(); if $0 { self?.giveHint() } }
        root.onPoint = { [weak self] in
            guard let self, shownView == .player else { return }
            face.follow($0)
            stage.point(at: $0, in: surface)
        }
        let rim = Rim(radius: 18)
        rim.frame = root.bounds
        rim.autoresizingMask = [.width, .height]
        for view in [surface, face, mini, rim] as [NSView] { root.addSubview(view) }

        panel = Panel("Drip", content: root, clear: true)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        if let frame = settings.frame, NSScreen.screens.contains(where: { $0.frame.intersects(frame) }) {
            panel.setFrame(frame, display: false)
        } else if !panel.setFrameUsingName("Drip", force: true), let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: screen.maxX - Layout.width - 24, y: screen.minY + 24))
        }
        panel.resize(toWidth: panel.frame.width)
        panel.delegate = self
        panel.onResized = { [weak self] in self?.stage.fitCover() }
        panel.onKey = { [weak self] in self?.press($0) ?? false }
        arrange()
        showPlayer()
    }

    private func makeFace(isFull: Bool = false) -> Face {
        let face = Face(spotify: spotify, isFull: isFull)
        face.onTheme = { [weak self] in self?.nextTheme() }
        face.onOptions = { [weak self] in self?.sidebar.toggle() }
        face.onFull = { [weak self] in self?.toggleFull() }
        face.onMini = { settings.view = .mini }
        face.onTap = { [weak self, weak face] point, when in
            guard let self, let face, let surface = isFull ? full?.surface : surface else { return }
            stage.tap(at: point, in: surface, when: when) { [weak self] in self?.landed($0, at: point, on: face) }
        }
        face.onHold = { [weak self] point in
            guard let self, let surface = isFull ? full?.surface : surface else { return }
            stage.hold(at: point, in: surface)
        }
        face.onRelease = { [weak self] in self?.stage.release() }
        return face
    }

    private func press(_ key: String) -> Bool {
        let face = shownFace
        switch key {
        case " ": spotify.playPause()
        case "\u{F702}": spotify.previous()
        case "\u{F703}": spotify.next()
        case "\u{F700}": changeVolume(by: 5)
        case "\u{F701}": changeVolume(by: -5)
        case "t": nextTheme()
        case "o": sidebar.toggle()
        case "f": toggleFull()
        case "m": settings.view = settings.view == .mini ? .player : .mini
        case "l": settings.lyrics.toggle(); say(settings.lyrics ? "Lyrics on" : "Lyrics off", "quote.bubble.fill")
        case "h":
            let theme = settings.look.theme
            settings.toggleFavorite(theme)
            say(theme.name, settings.favorites.contains(theme) ? "heart.fill" : "heart.slash")
        case "b": face.onTap?(NSPoint(x: face.bounds.midX, y: face.bounds.width * 0.5), ProcessInfo.processInfo.systemUptime)
        case "d": replayDrop()
        case "\u{1B}" where settings.view == .full: toggleFull()
        default: return false
        }
        return true
    }

    private func changeVolume(by step: Int) {
        spotify.setVolume(spotify.volume + step)
        updateStatus()
        say("\(spotify.volume)%", spotify.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
    }
    private var shownFace: Face { full?.face ?? face }
    private func say(_ text: String, _ symbol: String, lasts: Double = 1.3) { shownFace.say(text, symbol, lasts: lasts) }

    /// Lays the shared window out as the player or the slim bar.
    private func arrange() {
        guard let root = panel.contentView else { return }
        let isMini = shownView == .mini
        surface.autoresizingMask = isMini ? [] : [.width, .height]
        surface.frame = isMini ? NSRect(x: 0, y: 0, width: MiniFace.size.height, height: MiniFace.size.height) : root.bounds
        for view in [face, mini] as [NSView] {
            view.frame = root.bounds
            view.autoresizingMask = [.width, .height]
        }
        face.isHidden = isMini
        mini.isHidden = !isMini
        stage.setShape(isMini ? .square : .player, of: surface)
    }

    private func applyView() {
        let old = shownView, new = settings.view, spot = isStarting ? settings.miniFrame : nil
        guard old != new else { return }
        sidebar.close(animated: false)
        if old == .full { full?.close(); full = nil } else { save() }
        shownView = new
        if new == .full {
            viewBeforeFull = old
            let face = makeFace(isFull: true)
            face.ink = self.face.ink
            if let track = spotify.track { face.show(track) }
            face.marks = self.face.marks
            face.isPlayful = settings.look.theme.hint != nil
            let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens[0]
            let full = FullScreen(stage: stage, face: face, screen: screen)
            full.window.delegate = self
            full.window.onKey = { [weak self] in self?.press($0) ?? false }
            self.full = full
            sidebar.attach(to: full.window, inside: true)
            face.updateStatus()
            full.show()
            isPlayerShown = false
            panel.orderOut(nil)
            surface.isShown = false
        } else {
            sidebar.attach(to: panel, inside: false)
            if new == .mini {
                if panel.frame.size != MiniFace.size { panel.snap(to: MiniFace.size) }
                if let spot, NSScreen.screens.contains(where: { $0.frame.contains(spot) }) { panel.setFrame(spot, display: true) }
            } else if new == .player { panel.snap(toWidth: settings.frame?.width ?? Layout.width) }
            arrange()
            isPlayerShown = true
            panel.orderFrontRegardless()
            surface.isShown = true
            if !isStarting { appear() }
            panel.invalidateShadow()
        }
        endRun()
        applySpill()
        updateStatus()
        stage.fitCover()
    }
    private func toggleFull() { settings.view = settings.view == .full ? viewBeforeFull : .full }

    private func pick(width: CGFloat) {
        if settings.view != .player { settings.view = .player }
        panel.snap(toWidth: width)
        stage.fitCover()
    }

    private func save() {
        guard panel.isVisible else { return }
        if shownView == .player { settings.frame = panel.frame } else if shownView == .mini { settings.miniFrame = panel.frame }
    }
    func windowDidResize(_ note: Notification) {
        guard note.object as? NSWindow === panel else { return }
        panel.invalidateShadow()
        if shownView == .player { spill?.fit(panel) }
        sidebar?.follow()
        sidebar?.refresh()
        if panel.frame.size == MiniFace.size || shownView == .player { save() }
    }
    func windowDidMove(_ note: Notification) {
        guard note.object as? NSWindow === panel else { return }
        sidebar?.follow(animated: true)
        save()
    }
    func windowDidChangeOcclusionState(_ note: Notification) {
        guard let window = note.object as? NSWindow else { return }
        let isSeen = window.isVisible && window.occlusionState.contains(.visible)
        if window === panel { surface.isShown = isSeen }
        if window === full?.window { full?.surface.isShown = isSeen }
        if window === wallpaper?.window { wallpaper?.surface.isShown = isSeen }
        if window === spill?.window { spill?.surface.isShown = isSeen }
    }

    /// Opening Drip again while it's running brings the player back.
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showPlayer()
        return false
    }

    // MARK: Settings

    private func applySettings() {
        stage.look = settings.look
        let isPlayful = settings.look.theme.hint != nil
        face.isPlayful = isPlayful
        full?.face.isPlayful = isPlayful
        if shownTheme != settings.look.theme {
            shownTheme = settings.look.theme
            // After the theme's name has had its moment.
            if isPlayful { DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in if self?.shownFace.isHovered == true { self?.giveHint() } } }
        }
        panel.level = settings.staysOnTop ? .floating : .normal
        if shownView != .full { sidebar.level = panel.level }
        applyView()
        if shownText != settings.look.showsText {
            shownText = settings.look.showsText
            if shownView == .player { panel.snap(toWidth: panel.frame.width) }
            updateStatus()
        }
        shortcut.isOn = settings.shortcut
        if settings.wallpaper, wallpaper == nil {
            wallpaper = Wallpaper(stage: stage)
            wallpaper?.window.delegate = self
            wallpaper?.show()
        } else if !settings.wallpaper, let old = wallpaper {
            wallpaper = nil
            old.close()
        }
        if !settings.rewards || settings.look.hype == .chill { endRun() }
        showFoil()
        applySpill()
        applyLyrics()
        recolor()
        ease()
    }
    /// How to play with this theme, the first time the pointer meets it.
    private func giveHint() {
        let theme = settings.look.theme
        guard let hint = theme.hint, shownView != .mini, spotify.status == .ready, hinted.insert(theme).inserted else { return }
        say(hint, "hand.draw.fill", lasts: 2.4)
    }
    private var shownTheme: Theme?, hinted = Set<Theme>()

    /// The glow round the player comes and goes with it. Chill and Reduce Motion keep to the window.
    private func applySpill() {
        let wants = settings.spills && settings.look.hype != .chill && shownView == .player && isPlayerShown && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if wants, spill == nil {
            let new = Spill(stage: stage)
            new.window.delegate = self
            spill = new
            new.show(behind: panel, and: sidebar)
        } else if !wants, let old = spill {
            spill = nil
            old.close()
        }
        if let spill, spill.window.level != panel.level { spill.window.level = panel.level }
    }
    private func applyLyrics() {
        if settings.lyrics {
            if hasSong, lyrics.status == .off { lyrics.load(spotify.track) }
        } else {
            lyrics.clear()
        }
        guard lyricTimer == nil else { return }
        lyricTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self, spotify.isPlaying, stage.isSeen, hasSong else { return }
            let position = heard
            stage.sync(song: position)
            lookAhead(from: position)
            guard lyrics.status == .found else { return }
            lyrics.update(position: position)
            if shownView == .mini { mini.follow(position) }
        }
        lyricTimer?.tolerance = 0.02
    }
    /// Where the song is by ear: late on wireless headphones, and moved by the Lyric timing slider.
    private var heard: Double { spotify.position - stage.delay - settings.lyricShift }
    private var lyricsNote: String {
        switch lyrics.status {
        case _ where !settings.lyrics: return "Looks songs up by title and artist on lrclib.net"
        case .off, .searching: return "Looking for lyrics"
        case .found: return "Lyrics from lrclib.net"
        case .none: return "No timed lyrics for this song"
        }
    }
    private func recolor() {
        let light = settings.look.isLight(for: settings.look.theme, stage.palette)
        let ink = NSColor(white: light ? 0.07 : 0.96, alpha: 1), c = settings.look.background(for: settings.look.theme, stage.palette)
        face.ink = ink
        mini.ink = ink
        full?.face.ink = ink
        panel.contentView?.layer?.backgroundColor = CGColor(srgbRed: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1)
        sidebar.refresh()
    }
    private func updateStatus() {
        face.updateStatus()
        mini.write()
        full?.face.updateStatus()
    }
    // MARK: Cards

    /// Puts words up as big type for a moment, over the lyrics. Firm ones finish before anything else gets a turn.
    private func card(_ line: LyricLine, lasts: Double, isFirm firm: Bool) {
        cardTurn += 1
        let this = cardTurn
        isShowingCard = true
        isFirm = firm
        stage.sync(song: heard)
        stage.say(line)
        DispatchQueue.main.asyncAfter(deadline: .now() + lasts) { [weak self] in
            guard let self, cardTurn == this, isShowingCard else { return }
            isShowingCard = false
            isFirm = false
            if !waitingCards.isEmpty { return waitingCards.removeFirst()() }
            stage.say(self.line)
        }
    }
    private var canSlam: Bool { settings.look.hype != .chill && spotify.isPlaying && stage.isSeen }

    /// The song's name, slammed in word by word.
    private func announce(_ track: Track) {
        guard canSlam else { return }
        var words = Array(Lyrics.split(Lyrics.plainTitle(track.title)).prefix(8))
        words += Lyrics.split(track.artist).prefix(5).map { var w = $0; w.isAside = true; return w }
        guard !words.isEmpty else { return }
        slam(words, isFirm: false)
    }
    /// Big words, then small ones under them. Waits its turn behind another card.
    private func slam(_ big: String, _ small: String) {
        guard canSlam else { return }
        let words = Lyrics.split(big) + Lyrics.split(small).map { var w = $0; w.isAside = true; return w }
        let go = { [weak self] () -> Void in self?.slam(words, isFirm: true) }
        if isShowingCard, isFirm { waitingCards.append(go) } else { go() }
    }
    private func slam(_ given: [LyricWord], isFirm: Bool) {
        var words = given
        let start = heard + 0.35
        for i in words.indices { words[i].at = start + 0.13 * Double(i); words[i].end = words[i].at + 0.13 }
        words[words.count - 1].end = start + 2.6
        card(LyricLine(words: words, kind: .title), lasts: 3, isFirm: isFirm)
    }

    // MARK: Drops

    /// Watches for a drop this song is known to have, and counts it in on the beat.
    private func lookAhead(from position: Double) {
        guard let id = spotify.track?.id else { return }
        let ear = position + settings.lyricShift           // drops are kept by ear, without the lyric slider
        let next = score.song(id).drops.first { $0 > ear - 0.2 }
        stage.expect(dropAt: next.map { $0 - settings.lyricShift })
        guard let next, next != countedDrop, canSlam else { return }
        var beat = stage.beatLength > 0 ? stage.beatLength : 0.6
        while beat < 0.42 { beat *= 2 }
        let left = next - ear
        guard left < 3 * beat + 0.25, left > 2 * beat else { return }
        countedDrop = next
        let words = (0..<3).map { i -> LyricWord in
            let at = next - settings.lyricShift - Double(3 - i) * beat
            return LyricWord(text: "\(3 - i)", at: at, end: at + beat)
        }
        waitingCards = []
        card(LyricLine(words: words, kind: .count), lasts: left + 0.05, isFirm: true)
    }

    /// Goes back to just before the drop: the one that's just been, or the next one coming.
    private func replayDrop() {
        guard let id = spotify.track?.id, spotify.status == .ready else { return }
        let drops = score.song(id).drops, ear = heard + settings.lyricShift
        guard let goal = drops.last(where: { $0 < ear + 1 && ear - $0 < 45 }) ?? drops.first(where: { $0 > ear }) ?? drops.last else {
            return say("No drop found yet", "waveform")
        }
        countedDrop = nil
        spotify.seek(to: max(goal - SeekBar.runUp, 0))
        say("Here it comes", "arrow.counterclockwise")
    }
    private func showMarks() {
        let drops = spotify.track.map { score.song($0.id).drops } ?? []
        face.marks = drops
        full?.face.marks = drops
    }

    // MARK: Keeping score

    private var isCounting: Bool { settings.rewards && hasSong }

    /// Once for every second of music.
    private func countSecond() {
        guard isCounting, stage.sound.isHearing, let id = spotify.track?.id else { return }
        score.listen()
        heardFor += 1
        if heardFor == 12 {
            let won = score.play(id), plays = score.song(id).plays
            if let won {
                stage.setFoil(won, isNew: true)
                slam(won.name, "1 in \(won.odds)")
                say("\(won.name) cover", "sparkles")
                if won != .holo { stage.celebrate(won == .gold ? 5 : 9) }
                tick()
                score.award(won.points)
            } else if [10, 25, 50, 100, 250, 500].contains(plays) { say("Play \(plays) of this one", "music.note") }
        }
        // Now and then something worth catching goes by.
        untilStar -= 1
        if untilStar <= 0, shownView != .mini, settings.look.hype != .chill {
            untilStar = .random(in: 50...130)
            stage.sendStar()
        }
        sidebar.refreshScore()
    }
    private func reached(_ event: Score.Event) {
        switch event {
        case .level(let level):
            let isPromoted = Score.rank(level) != Score.rank(level - 1)
            slam("Level \(level)", isPromoted ? Score.rank(level) : "")
            stage.celebrate(6)
            tick()
        case .day(let days):
            if days > 1 { say("\(days) days in a row", "flame.fill") }
        }
    }

    /// What a click on the picture came to.
    private func landed(_ landing: Renderer.Landing, at point: NSPoint, on face: Face) {
        guard isCounting, settings.look.hype != .chill else { return }
        switch landing {
        case .plain: return
        case .caught:
            score.caughtNote()
            face.shout("+60", at: point, NSColor(srgbRed: 1, green: 0.84, blue: 0.38, alpha: 1))
            stage.celebrate(5)
            tick()
            score.award(60)
        case .perfect, .great:
            run += 1
            runTurn += 1
            let this = runTurn, lasts = max(stage.beatLength * 4.6, 2.2), isFever = run >= 16
            if run == 16 { stage.setFever(true); slam("Fever", "") }
            if [32, 64, 100, 150, 200].contains(run) { stage.celebrate(1); say("\(run) in a row", "flame.fill") }
            face.count(run, lasts: lasts)
            face.shout(landing == .perfect ? "PERFECT" : "GREAT", at: point, landing == .perfect ? ComboView.color(max(run, 8)) : .white)
            score.award((landing == .perfect ? 3 : 1) * (isFever ? 2 : 1))
            DispatchQueue.main.asyncAfter(deadline: .now() + lasts) { [weak self] in
                guard let self, runTurn == this else { return }
                endRun()
            }
        case .miss:
            if run >= 8, run - savedAt >= 8 {              // one slip in a while is let off
                savedAt = run
                return face.shout("SAVED", at: point, .white)
            }
            if run > 1 { face.shout("MISS", at: point, NSColor(white: 1, alpha: 0.7)) }
            endRun()
        }
    }
    /// Someone knocked out every brick.
    private func clearedWall() {
        slam("Wall down", "")
        stage.celebrate(6)
        tick()
        if isCounting { score.award(80) }
    }
    private func endRun() {
        guard run > 0 else { return }
        let was = run
        run = 0
        savedAt = 0
        runTurn += 1
        stage.setFever(false)
        face.stopCounting()
        full?.face.stopCounting()
        let isBest = score.finishRun(was, in: spotify.track?.id)
        if was >= 5 { say(isBest ? "New best: \(was)" : "\(was) in a row", isBest ? "trophy.fill" : "flame.fill") }
    }
    private func showFoil() {
        let foil = settings.rewards ? spotify.track.flatMap { Foil(rawValue: score.song($0.id).foil) } ?? .none : .none
        guard foil != shownFoil else { return }
        shownFoil = foil
        stage.setFoil(foil)
    }
    private var shownFoil = Foil.none

    /// Picks at random, but goes through all of them before any comes round again.
    private func surprise() {
        if upNext == nil || upNext == settings.look.theme || !settings.pool.contains(upNext!) { chooseNext() }
        if let upNext { settings.look.theme = upNext }
        lastSwitch = Date()
        chooseNext()
    }
    private func chooseNext() {
        let pool = settings.pool, now = settings.look.theme
        bag.removeAll { !pool.contains($0) || $0 == now }
        if bag.isEmpty { bag = pool.filter { $0 != now }.shuffled() }
        guard let new = bag.popLast() else { return }
        upNext = new
        stage.prepare(new)
    }
    private func dropped() {
        if let track = spotify.track, spotify.isPlaying, hasSong {
            let at = spotify.position - stage.delay
            if at > 2 { score.dropped(at: at, in: track.id); showMarks() }
            if isCounting { score.award(20) }
        }
        guard settings.switchesOnDrops, spotify.isPlaying, Date().timeIntervalSince(lastSwitch) > 20 else { return }
        surprise()
    }
    private func nextTheme() {
        settings.look.theme = Theme(rawValue: (settings.look.theme.rawValue + 1) % Theme.allCases.count)!
        say(settings.look.theme.name, "wand.and.stars")
    }

    private func load(_ track: Track) {
        endRun()
        heardFor = 0
        countedDrop = nil
        waitingCards = []
        line = nil
        score.save()
        if settings.lyrics { lyrics.load(track) }
        let finish = { [weak self] (cover: Cover) in
            guard let self, spotify.track?.id == track.id else { return }
            let isFirst = !hasSong
            hasSong = true
            face.show(track)
            full?.face.show(track)
            mini.write()
            stage.show(cover)
            showFoil()
            showMarks()
            if isFirst { chooseNext() }
            if settings.shuffles, !isFirst { surprise() } else { recolor() }
            announce(track)
        }
        guard let url = track.artwork, url.scheme == "https" else { return finish(Cover(data: nil, name: track.title)) }
        network.dataTask(with: url) { data, _, _ in
            let cover = Cover(data: data, name: track.title)
            DispatchQueue.main.async { finish(cover) }
        }.resume()
    }

    // MARK: Menu

    private func buildMenu() {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let icon = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let drop = NSBezierPath()
            drop.move(to: NSPoint(x: 9, y: 16.5))
            drop.curve(to: NSPoint(x: 4, y: 7), controlPoint1: NSPoint(x: 7.5, y: 13), controlPoint2: NSPoint(x: 4, y: 10))
            drop.curve(to: NSPoint(x: 14, y: 7), controlPoint1: NSPoint(x: 4, y: 0.3), controlPoint2: NSPoint(x: 14, y: 0.3))
            drop.curve(to: NSPoint(x: 9, y: 16.5), controlPoint1: NSPoint(x: 14, y: 10), controlPoint2: NSPoint(x: 10.5, y: 13))
            drop.fill()
            return true
        }
        icon.isTemplate = true
        item.button?.image = icon
        item.button?.setAccessibilityLabel("Drip")
        let bar = NSMenu(), context = NSMenu()
        bar.delegate = self
        context.delegate = self
        item.menu = bar
        face.menu = context
        mini.menu = context
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector?, on: Bool = false, tag: Int = 0, to parent: NSMenu? = nil) {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.state = on ? .on : .off
            entry.tag = tag
            (parent ?? menu).addItem(entry)
        }
        func submenu(_ title: String) -> NSMenu {
            let entry = NSMenuItem(title: title, action: nil, keyEquivalent: ""), sub = NSMenu()
            entry.submenu = sub
            menu.addItem(entry)
            return sub
        }
        add("Options", #selector(openOptions))
        add("Favorite \(settings.look.theme.name)", #selector(toggleFavorite), on: settings.favorites.contains(settings.look.theme))
        let themes = submenu("Theme")
        for page in [Theme.playful, Theme.watched] {
            themes.addItem(.sectionHeader(title: page == Theme.playful ? "Play with" : "Watch"))
            for theme in page { add(theme.name, #selector(pickTheme), on: theme == settings.look.theme, tag: theme.rawValue, to: themes) }
        }
        let views = submenu("View")
        for (name, view) in [("Player", Settings.View.player), ("Mini bar", .mini), ("Full screen", .full)] {
            add(name, #selector(pickView), on: settings.view == view, tag: view.rawValue, to: views)
        }
        let sizes = submenu("Size")
        for (name, width) in [("Small", 220), ("Medium", 300), ("Large", 420), ("Extra large", 560)] {
            add(name, #selector(pickSize), on: shownView == .player && Int(panel.frame.width) == width, tag: width, to: sizes)
        }
        if let id = spotify.track?.id, !score.song(id).drops.isEmpty { add("Back to the drop", #selector(goToDrop)) }
        menu.addItem(.separator())
        add(isPlayerShown || full != nil ? "Hide player" : "Show player", #selector(toggleWindow))
        add("Keep on top", #selector(toggleTop), on: settings.staysOnTop)
        add("Live wallpaper", #selector(toggleWallpaper), on: settings.wallpaper)
        menu.addItem(.separator())
        if stage.sound.isHearing {
            add("Moving to the music", nil)
        } else if spotify.isPlaying {
            add("Not hearing Spotify. Open sound access settings", #selector(openSound))
        }
        menu.addItem(.separator())
        add("Quit Drip", #selector(quit))
    }

    @objc private func goToDrop() { replayDrop() }
    @objc private func toggleFavorite() { settings.toggleFavorite(settings.look.theme) }
    @objc private func pickTheme(_ sender: NSMenuItem) { if let t = Theme(rawValue: sender.tag) { settings.look.theme = t } }
    @objc private func pickView(_ sender: NSMenuItem) { if let v = Settings.View(rawValue: sender.tag) { settings.view = v } }
    @objc private func pickSize(_ sender: NSMenuItem) { pick(width: CGFloat(sender.tag)) }
    @objc private func openOptions() { showPlayer(); sidebar.open() }
    @objc func toggleWindow() {
        if full != nil { toggleFull() }
        else if isPlayerShown { hidePlayer {} }
        else { showPlayer() }
    }
    private func showPlayer() {
        guard full == nil else { return full!.window.orderFrontRegardless() }
        guard !isPlayerShown else { return panel.orderFrontRegardless() }
        isPlayerShown = true
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        surface.isShown = true
        appear()
        if stage != nil, sidebar != nil { applySpill() }
    }
    /// The window fades up and settles into place.
    private func appear() {
        if panel.alphaValue > 0.5 { panel.alphaValue = 0.25 }
        panel.contentView?.spring(from: 0.93)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            panel.animator().alphaValue = 1
        }
    }
    private func hidePlayer(then done: @escaping () -> Void) {
        isPlayerShown = false
        sidebar.close(animated: false)
        applySpill()
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.16
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, !isPlayerShown else { return }
            panel.orderOut(nil)
            surface.isShown = false
            done()
        })
    }
    @objc private func toggleTop() { settings.staysOnTop.toggle() }
    @objc private func toggleWallpaper() { settings.wallpaper.toggle() }
    @objc private func openSound() { openSettings("Privacy_AudioCapture") }
    func applicationWillTerminate(_ note: Notification) { score.save(andWait: true) }
    @objc private func quit() {
        save()
        if isPlayerShown { hidePlayer { NSApp.terminate(nil) } } else { NSApp.terminate(nil) }
    }
}

import AppKit
import QuartzCore

/// Drawing happens on its own thread, so a busy screen never holds up clicks or dragging.
final class DrawingThread: Thread {
    private var loop: CFRunLoop!
    private let started = DispatchSemaphore(value: 0)

    override init() {
        super.init()
        name = "Drip drawing"
        qualityOfService = .userInteractive
        start()
        started.wait()
    }
    override func main() {
        loop = CFRunLoopGetCurrent()
        RunLoop.current.add(Port(), forMode: .default)     // keeps the loop alive with nothing to do
        started.signal()
        while !isCancelled { autoreleasepool { _ = RunLoop.current.run(mode: .default, before: .distantFuture) } }
    }
    func async(_ work: @escaping () -> Void) {
        CFRunLoopPerformBlock(loop, CFRunLoopMode.defaultMode.rawValue) { autoreleasepool(invoking: work) }
        CFRunLoopWakeUp(loop)
    }
}

/// Somewhere on screen the stage draws to.
final class Surface: NSView {
    enum Kind { case player, wallpaper, gallery, spill }
    let kind: Kind
    /// Shows the player itself, not something around it.
    var isPicture: Bool { kind == .player || kind == .wallpaper }
    /// Main thread: whether anyone can see this.
    var isShown = false { didSet { if isShown != oldValue { stage?.surfaceChanged(self) } } }
    fileprivate var hasWords = true                        // main thread: not in the little square

    // Drawing thread only
    fileprivate var canvas: Canvas?
    fileprivate var shape = Renderer.Shape.player
    fileprivate var wide: CGFloat = 1                      // the view's own width
    fileprivate var tiles: [CGRect] = [], themes: [Theme] = [], density: CGFloat = 1, canvasSize = SIMD2<Int>.zero
    fileprivate var isWaiting = false                      // hasn't been drawn since something changed
    fileprivate var restsUntil = 0.0                       // macOS had nowhere to draw it, so it's left alone for a moment

    private let metal = CAMetalLayer()
    fileprivate weak var stage: Stage?

    init(_ kind: Kind, stage: Stage) {
        self.kind = kind
        self.stage = stage
        super.init(frame: .zero)
        metal.device = stage.renderer.device
        metal.pixelFormat = .bgra8Unorm
        metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metal.framebufferOnly = false                      // a compute pass writes the picture directly
        metal.isOpaque = isPicture
        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize
    }
    required init?(coder: NSCoder) { fatalError() }
    override func makeBackingLayer() -> CALayer { metal }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() { super.layout(); fit() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); fit() }

    /// Pixels wide, for choosing how sharp the cover needs to be.
    var pixelScale: CGFloat { bounds.width > 0 ? min(metal.drawableSize.width / Layout.width, metal.drawableSize.height / Layout.height(text: false)) : 0 }

    private func fit() {
        var scale = window?.backingScaleFactor ?? 2
        if kind == .spill { scale = min(1, (500_000 / max(bounds.width * bounds.height, 1)).squareRoot()) }      // it's all soft light, so it needn't be sharp
        let size = CGSize(width: max(bounds.width * scale, 1).rounded(), height: max(bounds.height * scale, 1).rounded())
        metal.contentsScale = scale
        guard metal.drawableSize != size else { return }
        metal.drawableSize = size
        let wide = bounds.width
        stage?.onDrawing { [self] in self.wide = wide }
        stage?.wake()
    }

    /// Somewhere to draw the next picture. Drawing thread.
    fileprivate func nextDrawable(at now: Double) -> CAMetalDrawable? {
        guard now > restsUntil else { return nil }
        let next = metal.nextDrawable()
        // Only waits like this when nobody can see it
        if CACurrentMediaTime() - now > 0.2 { restsUntil = now + 2 }
        return next
    }
}

/// Connects music, settings and windows to the renderer. Call from the main thread.
final class Stage: NSObject {
    let sound = SoundTap()
    let renderer: Renderer
    private(set) var palette = Palette.idle
    private let thread = DrawingThread()
    private var surfaces: [Surface] = []

    // Drawing thread only
    private var running: [Surface] = []
    /// One clock for everything on screen. Each place used to have its own, and starting up the graphics chip for
    /// each of them separately cost more than working out the pictures.
    private var clock: CADisplayLink?, rate: Float = 0, ticks = 0, eased = false
    private var last = CACurrentMediaTime(), woken = 0.0
    private var listener: Listener?, listenerRate = 0.0, cursor = 0

    // The cover on show, kept so it can be decoded again at another size
    private var cover: Cover?, picture: Picture?, cutout: Cutout?, side = 0, turn = 0, hasLooked = false
    private var lineTurn = 0
    /// Seconds between beats, 0 while unsure.
    private(set) var beatLength = 0.0
    private var sentBeat: Float = 0                        // drawing thread

    init?(look: Look) {
        guard let resources = Bundle.main.resourceURL, let renderer = Renderer(look: look, resources: resources) else { return nil }
        self.renderer = renderer
        self.look = look
        super.init()
        renderer.onReady = { [weak self] in DispatchQueue.main.async { self?.wake() } }
    }

    func add(_ kind: Surface.Kind) -> Surface {
        let surface = Surface(kind, stage: self)
        surfaces.append(surface)
        return surface
    }
    func remove(_ surface: Surface) {
        surface.isShown = false
        surfaces.removeAll { $0 === surface }
    }

    // MARK: Changes

    var look: Look {
        didSet {
            let new = look
            thread.async { [renderer] in renderer.look = new }
            findSubject()
            wake()
        }
    }
    /// True while any of Drip can be seen.
    var isSeen: Bool { surfaces.contains(where: \.isShown) }
    var isPlaying = false {
        didSet {
            guard isPlaying != oldValue else { return }
            let new = isPlaying
            thread.async { [renderer] in renderer.isPlaying = new }
            wake()
        }
    }

    func show(_ cover: Cover) {
        turn += 1
        let this = turn, need = neededSide
        self.cover = cover
        picture = nil
        cutout = nil
        hasLooked = false
        side = need
        palette = cover.palette
        DispatchQueue.global(qos: .userInitiated).async { [weak self, renderer] in
            guard let picture = cover.picture(side: need, device: renderer.device, cutout: nil) else { return }
            DispatchQueue.main.async {
                guard let self, self.turn == this else { return }
                self.thread.async { renderer.show(picture); self.resetEar() }
                self.picture = picture
                self.wake()
                self.findSubject()
            }
        }
    }

    /// Works out what to lift off the cover, once per song and only if pop-out is on.
    private func findSubject() {
        guard look.popsOut, !hasLooked, picture != nil, let data = cover?.data else { return }
        hasLooked = true
        let this = turn
        Cutout.find(in: data) { [weak self] found in
            DispatchQueue.main.async {
                guard let self, self.turn == this, let found, let picture = self.picture else { return }
                self.cutout = found
                self.thread.async { picture.apply(found) }
                self.wake()
            }
        }
    }

    /// Puts a line up as big type. Setting it takes a few milliseconds, so it's done to one side.
    func say(_ line: LyricLine?) {
        lineTurn += 1
        let this = lineTurn, theme = look.theme, hype = isStill ? .chill : look.hype
        let scale = surfaces.filter { $0.isShown && $0.isPicture && $0.hasWords }.map(\.pixelScale).max() ?? 0
        guard let line, scale > 0 else {
            thread.async { [renderer] in renderer.say(nil) }
            return wake()
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self, renderer] in
            let verse = Verse(line, theme: theme, hype: hype, scale: min(max(scale, 0.7), 4), device: renderer.device)
            DispatchQueue.main.async {
                guard let self, self.lineTurn == this else { return }
                self.thread.async { renderer.say(verse) }
                self.wake()
            }
        }
    }

    /// Where the song has got to, as heard.
    var delay: Double { sound.delay }
    func sync(song position: Double) { thread.async { [renderer] in renderer.sync(song: position) } }

    /// The pointer over the picture, in that view's own points. Nil when it leaves.
    func point(at p: NSPoint?, in surface: Surface) {
        let isFirst = pointing == nil
        pointing = (p, surface)
        guard isFirst else { return }                      // a gaming mouse speaks up to a thousand times a second, a picture only needs the latest
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.008) { [self] in
            guard let (p, surface) = pointing else { return }
            pointing = nil
            let size = surface.bounds.size
            thread.async { [renderer] in renderer.point(at: p.map { Self.convert($0, size, surface.shape, renderer.look) }) }
            wake()
        }
    }
    private var pointing: (NSPoint?, Surface)?
    /// `when` is the click's own time, so being slow to get here doesn't count against it.
    func tap(at p: NSPoint, in surface: Surface, when: Double, _ done: @escaping (Renderer.Landing) -> Void) {
        let size = surface.bounds.size
        thread.async { [renderer] in
            let landing = renderer.tap(at: Self.convert(p, size, surface.shape, renderer.look), when: when)
            DispatchQueue.main.async { done(landing) }
        }
        wake()
    }
    /// Held down on the picture, and let go again.
    func hold(at p: NSPoint, in surface: Surface) {
        let size = surface.bounds.size
        thread.async { [renderer] in renderer.hold(at: Self.convert(p, size, surface.shape, renderer.look)) }
        wake()
    }
    func release() { thread.async { [renderer] in renderer.release() }; wake() }

    func setFever(_ on: Bool) { thread.async { [renderer] in renderer.isFever = on }; wake() }
    func celebrate(_ seconds: Double) { thread.async { [renderer] in renderer.celebrate(seconds) }; wake() }
    func setFoil(_ foil: Foil, isNew: Bool = false) { thread.async { [renderer] in renderer.setFoil(foil.rawValue, isNew: isNew) }; wake() }
    func sendStar() { thread.async { [renderer] in renderer.sendStar() } }
    /// When the next known drop is, in the same time as `sync`.
    func expect(dropAt time: Double?) { thread.async { [renderer] in renderer.expected = time } }

    private static func convert(_ p: NSPoint, _ size: NSSize, _ shape: Renderer.Shape, _ look: Look) -> SIMD2<Float> {
        let (points, crop) = Renderer.fit([Float(max(size.width, 1)), Float(max(size.height, 1))], shape: shape, text: shape == .player && look.showsText)
        return SIMD2<Float>(Float(p.x), Float(p.y)) / points + crop
    }

    /// Gets a theme ready ahead of time.
    func prepare(_ theme: Theme) {
        let samples = pixelScale < 1.25 ? 4 : 1
        thread.async { [renderer] in renderer.prepare(theme, samples: samples) }
    }
    private var pixelScale: CGFloat { surfaces.filter { $0.isShown && $0.isPicture }.map(\.pixelScale).max() ?? 1 }
    /// Someone who asked their Mac for less motion.
    private var isStill: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func setShape(_ shape: Renderer.Shape, of surface: Surface) { surface.hasWords = shape != .square; thread.async { surface.shape = shape }; wake() }
    func setTiles(_ tiles: [CGRect], of themes: [Theme], on surface: Surface) {
        let density = surface.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        thread.async { surface.tiles = tiles; surface.themes = themes; surface.density = density }
        if surface.isShown { wake() }                      // drawing stops while the music's paused
    }

    /// Decode the cover again after a resize if it's now too small, or wastefully large.
    func fitCover() {
        guard let cover, side != neededSide else { return }
        side = neededSide
        let this = turn, need = side, cutout = cutout
        DispatchQueue.global(qos: .userInitiated).async { [weak self, renderer] in
            guard let picture = cover.picture(side: need, device: renderer.device, cutout: cutout) else { return }
            DispatchQueue.main.async {
                guard let self, self.turn == this, self.side == need else { return }
                if picture.cutout == nil, let found = self.cutout { picture.apply(found) }
                self.picture = picture
                self.thread.async { renderer.replace(picture) }
                self.wake()
            }
        }
    }
    private var neededSide: Int {
        (surfaces.filter { $0.isShown && $0.isPicture }.map(\.pixelScale).max() ?? 1) <= 1.14 ? 320 : 640
    }

    // MARK: Running

    /// Half as many pictures a second, while something else needs the computer more.
    var isEased = false { didSet { if isEased != oldValue { wake() } } }

    fileprivate func onDrawing(_ work: @escaping () -> Void) { thread.async(work) }
    private weak var lead: Surface?                        // main thread: whose screen the clock keeps time with
    func wake() {
        let shown = surfaces.filter(\.isShown).sorted { $0.isPicture && !$1.isPicture }      // the glow is made from the player's picture, so that goes first
        let calm: Float = isStill ? 0.3 : 1, eases = isEased
        var new: CADisplayLink?
        if let first = shown.first, first !== lead { new = first.displayLink(target: self, selector: #selector(tick)) }
        lead = shown.first
        thread.async { [self] in
            renderer.calm = calm
            if running.isEmpty { last = CACurrentMediaTime() }
            for old in running where !shown.contains(old) { old.canvas = nil }
            shown.forEach { $0.isWaiting = true; $0.restsUntil = 0 }
            running = shown
            eased = eases
            woken = CACurrentMediaTime()
            if let new { clock?.invalidate(); clock = new; rate = 0; new.add(to: .current, forMode: .default) }
            pace()
            clock?.isPaused = running.isEmpty
        }
    }
    /// How often to draw a place. Glow and small previews are soft or tiny, and look the same at half the pace.
    private func pace(of surface: Surface) -> Float {
        if eased { return 30 }
        return surface.kind == .player || surface.kind == .spill && renderer.isWild ? 60 : 30
    }
    private func pace() {
        let new = running.map(pace).max() ?? 30
        if new != rate { rate = new; clock?.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: new, preferred: new) }
    }
    fileprivate func surfaceChanged(_ surface: Surface) {
        wake()
        fitCover()
        if surface.kind == .gallery, !surface.isShown { thread.async { [renderer] in renderer.closeGallery() } }
    }

    /// A new song has its own loudness and tempo.
    private func resetEar() { listener = nil }

    @objc private func tick(_ link: CADisplayLink) { autoreleasepool { draw() } }  // drawing thread
    private func draw() {
        let now = CACurrentMediaTime()
        guard !running.isEmpty else { clock?.isPaused = true; return }
        ticks += 1
        renderer.galleryThemes = running.first { $0.kind == .gallery }?.themes ?? []
        renderer.step(Float(max(now - last, 0.001)), hearing: hear(), at: now)
        last = now
        if abs(renderer.beatLength - sentBeat) > 0.008 {
            sentBeat = renderer.beatLength
            let new = Double(sentBeat)
            DispatchQueue.main.async { self.beatLength = new }
        }
        pace()
        guard let buffer = renderer.commands.makeCommandBuffer() else { return }
        var drawn = false
        for surface in running {
            // The glow and the previews take turns, so neither lands on top of the other
            guard pace(of: surface) == rate || (ticks % 2 == 0) == (surface.kind != .gallery) else { continue }
            if surface.kind == .spill, !running.contains(where: { $0.kind == .player && $0.canvas != nil }) { continue }
            guard let drawable = surface.nextDrawable(at: now) else { continue }
            draw(surface, on: drawable.texture, buffer)
            buffer.present(drawable)
            surface.isWaiting = false
            drawn = true
        }
        if drawn { buffer.commit() }

        // Nothing left to move: stop until something changes. Everything gets drawn once first, unless it can't be seen after all.
        if renderer.isIdle, now - woken > 0.5 || !running.contains(where: \.isWaiting) {
            clock?.isPaused = true
            running = []
        }
    }
    private func draw(_ surface: Surface, on out: MTLTexture, _ buffer: MTLCommandBuffer) {
        if surface.kind == .gallery {
            let d = surface.density
            let tiles = surface.tiles.map { CGRect(x: ($0.minX * d).rounded(), y: ($0.minY * d).rounded(), width: ($0.width * d).rounded(), height: ($0.height * d).rounded()) }
                .filter { Int($0.maxX) <= out.width && Int($0.maxY) <= out.height }
            renderer.drawGallery(into: out, tiles: tiles.count == surface.tiles.count ? tiles : [], themes: surface.themes, corner: 10 * Float(d), buffer: buffer)
        } else if surface.kind == .spill {
            guard let player = running.first(where: { $0.kind == .player && $0.canvas != nil })?.canvas else { return }
            renderer.drawSpill(into: out, canvas: player, corner: 18 * Float(out.width) / Float(max(surface.wide, 1)), buffer: buffer)
        } else {
            if surface.canvas == nil || surface.canvasSize != SIMD2(out.width, out.height) {
                surface.canvas = Canvas(outWidth: out.width, outHeight: out.height, device: renderer.device)
                surface.canvasSize = SIMD2(out.width, out.height)
            }
            if let canvas = surface.canvas { renderer.draw(into: out, canvas: canvas, shape: surface.shape, buffer: buffer) }
        }
    }

    private func hear() -> Hearing? {
        guard renderer.isPlaying, sound.isHearing else { return nil }
        let rate = sound.rate
        if listener == nil || listenerRate != rate {
            listener = Listener(rate: rate)
            listenerRate = rate
        }
        guard let listener else { return nil }
        sound.read(from: &cursor, hop: Listener.hop) { listener.feed($0) }
        return listener.take()
    }
}

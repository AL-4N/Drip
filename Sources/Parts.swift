import AppKit

class Flipped: NSView { override var isFlipped: Bool { true } }

/// One of Apple's own symbols as a flat shape. NSImageView would set up the graphics chip for this, at 50 MB a time.
final class Symbol: NSView {
    private(set) var name = ""
    private var size: CGFloat = 0
    private let shape = CALayer()
    var ink = NSColor.white { didSet { if ink != oldValue { layer?.backgroundColor = ink.cgColor } } }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = ink.cgColor
        layer?.mask = shape
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ new: String, size newSize: CGFloat, animated: Bool = false) {
        guard new != name || newSize != size else { return }
        let changed = new != name && !name.isEmpty
        name = new; size = newSize
        rasterize()
        guard animated, changed, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let pop = CASpringAnimation(keyPath: "transform.scale")
        pop.fromValue = 0.5; pop.toValue = 1
        pop.mass = 0.5; pop.stiffness = 380; pop.damping = 13
        pop.duration = pop.settlingDuration
        shape.add(pop, forKey: "pop")
    }
    override func layout() { super.layout(); place() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); rasterize() }

    private func rasterize() {
        let scale = window?.backingScaleFactor ?? 2
        guard size > 0, let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: .semibold)),
              let context = CGContext(data: nil, width: Int(ceil(image.size.width * scale)), height: Int(ceil(image.size.height * scale)), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        context.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        shape.contents = context.makeImage()
        shape.contentsScale = scale
        shape.bounds = CGRect(origin: .zero, size: CGSize(width: CGFloat(context.width) / scale, height: CGFloat(context.height) / scale))
        CATransaction.commit()
        place()
    }
    private func place() {                                 // on whole pixels, so edges stay crisp
        let scale = window?.backingScaleFactor ?? 2, s = shape.bounds.size
        CATransaction.begin(); CATransaction.setDisableActions(true)
        shape.position = CGPoint(x: (((bounds.width - s.width) / 2) * scale).rounded() / scale + s.width / 2, y: (((bounds.height - s.height) / 2) * scale).rounded() / scale + s.height / 2)
        CATransaction.commit()
    }
}

/// A pane of real macOS glass where there is some, and a frosted one on older versions.
/// The glass itself only exists while it can be seen.
final class Glass: Flipped {
    /// Put things here. It sits on top of the glass and fills it.
    let content = Flipped()
    var radius: CGFloat = 0 { didSet { if radius != oldValue { round() } } }
    private var pane: NSView?
    private let shade: CGFloat

    init(shade: CGFloat = 0.30) {
        self.shade = shade
        super.init(frame: .zero)
        appearance = NSAppearance(named: .darkAqua)
        addSubview(content)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); fillIn() }
    override func viewDidUnhide() { super.viewDidUnhide(); fillIn() }
    override func viewDidHide() { super.viewDidHide(); pane?.removeFromSuperview(); pane = nil }

    private func fillIn() {
        guard pane == nil, window != nil, !isHiddenOrHasHiddenAncestor else { return }
        let pane: NSView
        if let native = NSClassFromString("NSGlassEffectView") as? NSView.Type {
            pane = native.init(frame: .zero)
            pane.setValue(NSColor(white: 0, alpha: shade), forKey: "tintColor")
        } else {
            let frosted = NSVisualEffectView()
            frosted.material = .hudWindow
            frosted.blendingMode = .withinWindow
            frosted.state = .active
            frosted.wantsLayer = true
            frosted.layer?.masksToBounds = true
            pane = frosted
        }
        self.pane = pane
        addSubview(pane, positioned: .below, relativeTo: content)
        pane.frame = bounds
        round()
    }

    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with event: NSEvent) {}        // a near miss between two buttons does nothing
    override func mouseUp(with event: NSEvent) {}
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func layout() {
        super.layout()
        pane?.frame = bounds
        content.frame = bounds
        round()
    }
    private func round() {
        if pane is NSVisualEffectView { pane?.layer?.cornerRadius = radius } else { pane?.setValue(radius, forKey: "cornerRadius") }
    }
}

extension NSView {
    /// Fades in or out, and takes itself off the screen once it's gone, so nothing invisible costs anything.
    func fade(_ on: Bool, over time: Double = 0.18) {
        if on { isHidden = false }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = time
            animator().alphaValue = on ? 1 : 0
        }, completionHandler: { [weak self] in
            if let self, alphaValue < 0.01 { isHidden = true }
        })
    }
}

/// A button showing one of Apple's own symbols.
final class GlyphButton: NSView {
    enum Glyph: String {
        case play = "play.fill", pause = "pause.fill", next = "forward.fill", previous = "backward.fill"
        case look = "wand.and.stars", options = "slider.horizontal.3", shrink = "arrow.down.right.and.arrow.up.left"
        case expand = "arrow.up.left.and.arrow.down.right", mini = "rectangle.compress.vertical", player = "rectangle.expand.vertical"
        case shuffle = "shuffle", again = "repeat"
    }
    var glyph: Glyph { didSet { if glyph != oldValue { draw(animated: true) } } }
    /// For buttons that stay on. Off ones are dimmer.
    var isLit = true { didSet { if isLit != oldValue || !hasDrawn { recolor(); if stays { setAccessibilityValue(isLit ? "on" : "off") } } } }
    var ink = NSColor.white { didSet { recolor() } }
    /// Size of the symbol against the button's height.
    var weight: CGFloat = 0.40 { didSet { needsLayout = true } }
    var onPress: (() -> Void)?

    private let image = Symbol(), halo = CALayer()
    private var size: CGFloat = 0, hasDrawn = false
    private var isHot = false { didSet { recolor() } }
    private var stays: Bool { glyph == .shuffle || glyph == .again }

    init(_ glyph: Glyph, _ label: String) {
        self.glyph = glyph
        super.init(frame: .zero)
        wantsLayer = true
        halo.opacity = 0
        layer?.addSublayer(halo)
        addSubview(image)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setLabel(label)
    }
    required init?(coder: NSCoder) { fatalError() }
    func setLabel(_ text: String) { toolTip = text; setAccessibilityLabel(text) }

    override func layout() {
        super.layout()
        image.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let side = min(bounds.width, bounds.height) * 0.86
        halo.frame = CGRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2, width: side, height: side)
        halo.cornerRadius = side / 2
        CATransaction.commit()
        let new = (min(bounds.height, bounds.width) * weight).rounded()
        if new != size { size = new; draw(animated: false) }
    }
    private func draw(animated: Bool) {
        guard size > 0 else { return }
        image.show(glyph.rawValue, size: size, animated: animated)
        hasDrawn = true
        recolor()
    }
    private func recolor() {
        image.ink = ink.withAlphaComponent(isLit ? 1 : isHot ? 0.7 : 0.45)
        halo.backgroundColor = ink.withAlphaComponent(0.16).cgColor
        halo.opacity = isHot ? 1 : 0
    }

    override var mouseDownCanMoveWindow: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { isHot = true }
    override func mouseExited(with event: NSEvent) { isHot = false }
    override func viewDidHide() { isHot = false }
    override func mouseDown(with event: NSEvent) { spring(from: 1, to: 0.84) }
    override func mouseUp(with event: NSEvent) {
        spring(from: 0.78)
        if bounds.contains(convert(event.locationInWindow, from: nil)) { tick(); onPress?() }
    }
    override func accessibilityPerformPress() -> Bool { onPress?(); return true }
}

/// One line of text. When it's too long for its space it glides along and back. Given sung words, it
/// follows them: what's been sung is bright, what's coming is dim.
final class Ticker: Flipped {
    /// Room either side for the soft edges, so the first letter isn't faded at rest.
    static let edge: CGFloat = 8
    var font = NSFont.systemFont(ofSize: 13) { didSet { if font != oldValue { write() } } }
    var ink = NSColor.white { didSet { write() } }
    var isCentred = false { didSet { needsLayout = true } }
    /// Gliding stops while nothing's playing.
    var glides = true { didSet { if glides != oldValue { needsLayout = true } } }
    private(set) var text = ""
    private var marks: [CGFloat] = []                      // where each word starts, then where the line ends
    private var isSung = false

    private let dim = Strip(), bright = Strip(), cut = CALayer(), edges = CAGradientLayer()
    private var width: CGFloat = 0, offset: CGFloat = 0, glide = ""

    private final class Strip: Flipped {
        var string = NSAttributedString() { didSet { needsDisplay = true } }
        override func draw(_ dirty: NSRect) { string.draw(at: .zero) }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for strip in [dim, bright] {
            strip.wantsLayer = true
            strip.layerContentsRedrawPolicy = .onSetNeedsDisplay
            addSubview(strip)
        }
        cut.backgroundColor = .black
        cut.anchorPoint = .zero
        bright.layer?.mask = cut
        edges.startPoint = CGPoint(x: 0, y: 0.5)
        edges.endPoint = CGPoint(x: 1, y: 0.5)
        edges.colors = [CGColor.clear, CGColor.black, CGColor.black, CGColor.clear]
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var mouseDownCanMoveWindow: Bool { true }

    func show(_ new: String) {
        guard new != text || isSung else { return }
        text = new; marks = []; isSung = false
        write()
    }
    /// A line to follow, already split into words.
    func show(words: [LyricWord]) {
        text = ""
        isSung = true
        marks = []
        for word in words {
            if !text.isEmpty, !word.isGlued { text += " " }
            marks.append(measure(text))
            text += word.text
        }
        marks.append(measure(text))
        write()
        reach(word: 0, part: 0)
    }
    /// How far the singer has got.
    func reach(word: Int, part: CGFloat) {
        guard isSung, marks.count > 1 else { return }
        let i = min(max(word, 0), marks.count - 2), x = marks[i] + (marks[i + 1] - marks[i]) * min(max(part, 0), 1)
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.12)
        CATransaction.setAnimationTimingFunction(.init(name: .linear))
        cut.bounds = CGRect(x: 0, y: 0, width: x, height: bounds.height)
        CATransaction.commit()
        slide(to: x - room * 0.45, over: 0.4)
    }

    private func measure(_ s: String) -> CGFloat { s.isEmpty ? 0 : NSAttributedString(string: s, attributes: [.font: font]).size().width }
    private var room: CGFloat { max(bounds.width - 2 * Self.edge, 1) }
    private var spare: CGFloat { max(width - room, 0) }

    private func write() {
        width = ceil(measure(text)) + 1
        dim.string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: ink.withAlphaComponent(isSung ? ink.alphaComponent * 0.42 : ink.alphaComponent)])
        bright.string = isSung ? NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: ink]) : NSAttributedString()
        bright.isHidden = !isSung
        toolTip = spare > 1 ? text : nil
        setAccessibilityValue(text)
        glide = ""
        needsLayout = true
    }
    override func layout() {
        super.layout()
        let tall = ceil(font.ascender - font.descender + font.leading), left = isCentred && spare == 0 ? ((bounds.width - width) / 2).rounded() : Self.edge
        for strip in [dim, bright] { strip.frame = NSRect(x: left, y: ((bounds.height - tall) / 2).rounded(), width: width, height: tall + 2) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if spare > 1 {
            edges.frame = bounds
            let part = NSNumber(value: Double(Self.edge * 1.6 / max(bounds.width, 1)))
            edges.locations = [0, part, NSNumber(value: 1 - part.doubleValue), 1]
            layer?.mask = edges
        } else { layer?.mask = nil }
        CATransaction.commit()
        if !isSung { startGlide() }
    }
    private func slide(to goal: CGFloat, over time: Double) {
        let new = min(max(goal, 0), spare)
        guard abs(new - offset) > 2 || new == 0 && offset != 0 else { return }
        for strip in [dim, bright] {
            guard let layer = strip.layer else { continue }
            let move = CABasicAnimation(keyPath: "transform.translation.x")
            move.fromValue = -offset; move.toValue = -new
            move.duration = time
            move.timingFunction = .init(name: .easeInEaseOut)
            layer.transform = CATransform3DMakeTranslation(-new, 0, 0)
            layer.add(move, forKey: "glide")
        }
        offset = new
    }
    private func startGlide() {
        let canMove = glides && spare > 1 && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let new = "\(text)|\(Int(room))|\(canMove)"
        guard new != glide else { return }
        glide = new
        offset = 0
        for strip in [dim, bright] {
            strip.layer?.removeAnimation(forKey: "glide")
            strip.layer?.transform = CATransform3DIdentity
        }
        guard canMove, let layer = dim.layer else { return }
        let travel = Double(spare) / 26, wait = 2.6, whole = 2 * (travel + wait)
        let move = CAKeyframeAnimation(keyPath: "transform.translation.x")
        move.values = [0, 0, -spare, -spare, 0]
        move.keyTimes = [0, wait / whole, (wait + travel) / whole, (2 * wait + travel) / whole, 1].map { NSNumber(value: $0) }
        move.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 4)
        move.duration = whole
        move.repeatCount = .infinity
        layer.add(move, forKey: "glide")
    }
}

/// Where the song has got to. Core Animation moves it, so it's perfectly smooth and costs the app nothing.
final class SeekBar: NSView {
    var ink = NSColor.white { didSet { recolor() } }
    /// Thin and square along an edge, as in the slim bar.
    var isEdge = false { didSet { needsLayout = true } }
    /// Called every second, and while it's dragged, with the position to show.
    var onMove: ((Double) -> Void)?
    private(set) var isHeld = false

    private let spotify: Spotify
    private let track = CALayer(), fill = CALayer(), knob = CALayer()
    private var held = 0.0, isHot = false, timer: Timer?
    /// Where the song is known to drop, in seconds. Clicking one goes to just before it.
    var marks: [Double] = [] { didSet { if marks != oldValue { mark() } } }
    private var dots: [CALayer] = []
    static let runUp = 8.0
    private var plan: (part: Double, at: Double, isMoving: Bool)?   // what the bar has been told to do

    init(spotify: Spotify) {
        self.spotify = spotify
        super.init(frame: .zero)
        wantsLayer = true
        for part in [track, fill, knob] { part.anchorPoint = CGPoint(x: 0, y: 0.5); layer?.addSublayer(part) }
        knob.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        knob.bounds = CGRect(x: 0, y: 0, width: 12, height: 12)
        knob.cornerRadius = 6
        knob.opacity = 0
        knob.shadowOpacity = 0.35; knob.shadowRadius = 2; knob.shadowOffset = .zero
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel("Song position")
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, spotify.isPlaying, window?.isVisible == true, !isHiddenOrHasHiddenAncestor else { return }
            sync()
        }
        timer?.tolerance = 0.15
        recolor()
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { timer?.invalidate() }

    private var length: Double { spotify.track?.duration ?? 0 }
    override func accessibilityValue() -> Any? { "\(clock(spotify.position)) of \(clock(length))" }

    private func recolor() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        track.backgroundColor = ink.withAlphaComponent(0.2).cgColor
        fill.backgroundColor = ink.cgColor
        knob.backgroundColor = ink.cgColor
        dots.forEach { $0.backgroundColor = ink.cgColor }
        CATransaction.commit()
    }
    private func mark() {
        dots.forEach { $0.removeFromSuperlayer() }
        dots = marks.map { _ in
            let dot = CALayer()
            dot.bounds = CGRect(x: 0, y: 0, width: 4, height: 4)
            dot.cornerRadius = 2
            layer?.addSublayer(dot)
            return dot
        }
        recolor()
        placeMarks()
    }
    private func placeMarks() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (dot, at) in zip(dots, marks) {
            dot.isHidden = length <= 0 || at > length
            dot.position = CGPoint(x: min(max(bounds.width * at / max(length, 1), 2), bounds.width - 2), y: bounds.midY + 5)
        }
        CATransaction.commit()
    }
    override func layout() { super.layout(); plan = nil; shape(animated: false); placeMarks(); sync() }
    private var tall: CGFloat { isHot || isHeld ? 6 : isEdge ? 2 : 3 }

    private func shape(animated: Bool) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(animated ? 0.18 : 0)
        for bar in [track, fill] {
            bar.bounds.size.height = tall
            bar.cornerRadius = isEdge && !isHot ? 0 : tall / 2
            bar.position = CGPoint(x: 0, y: bounds.midY)
        }
        track.bounds.size.width = bounds.width
        knob.opacity = isHot || isHeld ? 1 : 0
        CATransaction.commit()
    }

    /// Checks the bar against the song, and only sets it off again if it has drifted.
    func sync() {
        let now = CACurrentMediaTime(), length = length, isMoving = spotify.isPlaying && !isHeld && length > 0
        let part = isHeld ? held : length > 0 ? spotify.position / length : 0
        onMove?(part * length)
        if let plan, plan.isMoving == isMoving, !isHeld {
            let expected = plan.part + (isMoving ? (now - plan.at) / length : 0)
            if abs(expected - part) * max(length, 1) < 0.35 { return }
        }
        plan = (part, now, isMoving)
        let wide = max(bounds.width * part, min(tall, bounds.width)), left = isMoving ? max(length * (1 - part), 0.01) : 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (layer, key, from, to) in [(fill, "bounds.size.width", wide, bounds.width), (knob, "position.x", min(max(wide, 6), bounds.width - 6), bounds.width - 6)] {
            layer.removeAnimation(forKey: "run")
            layer.setValue(from, forKeyPath: key)
            guard isMoving else { continue }
            let run = CABasicAnimation(keyPath: key)
            run.fromValue = from; run.toValue = to
            run.duration = left
            run.fillMode = .forwards
            run.isRemovedOnCompletion = false
            layer.add(run, forKey: "run")
        }
        knob.position.y = bounds.midY
        CATransaction.commit()
    }

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { isHot = true; shape(animated: true) }
    override func mouseExited(with event: NSEvent) { isHot = false; shape(animated: true) }
    private func hold(_ event: NSEvent) {
        held = min(max(convert(event.locationInWindow, from: nil).x / max(bounds.width, 1), 0), 1)
        isHeld = true
        plan = nil
        sync()
    }
    override func mouseDown(with event: NSEvent) { hold(event); shape(animated: true) }
    override func mouseDragged(with event: NSEvent) { hold(event) }
    override func mouseUp(with event: NSEvent) {
        hold(event)
        isHeld = false
        if length > 0 {
            let near = marks.first { abs($0 / length - held) * bounds.width < 5 }
            spotify.seek(to: near.map { max($0 - Self.runUp, 0) } ?? held * length)
            tick()
        }
        plan = nil
        shape(animated: true)
        sync()
    }
    private func nudge(_ by: Double) -> Bool { spotify.seek(to: min(max(spotify.position + by, 0), length)); plan = nil; sync(); return true }
    override func accessibilityPerformIncrement() -> Bool { nudge(10) }
    override func accessibilityPerformDecrement() -> Bool { nudge(-10) }
}

/// 1:07
func clock(_ seconds: Double) -> String {
    let s = Int(max(seconds, 0))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}

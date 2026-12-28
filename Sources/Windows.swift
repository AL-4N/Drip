import AppKit

/// Never takes the keyboard by itself. macOS gives a newly opened app's window the keyboard,
/// which would swallow keys meant for a game, so this refuses until it's clicked.
class QuietPanel: NSPanel {
    var isInvited = false
    override var canBecomeKey: Bool { isInvited }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown { isInvited = true }
        super.sendEvent(event)
    }
    override func resignKey() {
        super.resignKey()
        isInvited = false
    }
}

final class Panel: QuietPanel {
    static let widths: ClosedRange<CGFloat> = 220...640
    var onKey: ((String) -> Bool)?
    var onResized: (() -> Void)?
    override func keyDown(with event: NSEvent) {
        if onKey?(event.charactersIgnoringModifiers ?? "") != true { super.keyDown(with: event) }
    }

    init(_ name: String, content: NSView, clear: Bool) {
        super.init(contentRect: content.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        backgroundColor = clear ? .clear : .black
        isOpaque = !clear
        hasShadow = clear
        title = name
        contentView = content
    }

    private func size(forWidth width: CGFloat) -> NSSize {
        let w = min(max(width, Self.widths.lowerBound), Self.widths.upperBound).rounded()
        return NSSize(width: w, height: (w * Layout.height(text: settings.look.showsText) / Layout.width).rounded())
    }

    /// Follows the corner handle: the top-left stays put.
    func resize(toWidth width: CGFloat) {
        let s = size(forWidth: width)
        setFrame(NSRect(x: frame.minX, y: frame.maxY - s.height, width: s.width, height: s.height), display: true)
    }
    func snap(toWidth width: CGFloat) { snap(to: size(forWidth: width)) }

    /// For picked sizes: keeps whichever corner is nearest the screen's, so it can't grow off the edge.
    func snap(to s: NSSize) {
        var f = NSRect(origin: frame.origin, size: s)
        if let area = (screen ?? NSScreen.main)?.visibleFrame {
            if frame.midX > area.midX { f.origin.x = frame.maxX - s.width }
            if frame.midY > area.midY { f.origin.y = frame.maxY - s.height }
            f.origin.x = max(min(f.minX, area.maxX - s.width), area.minX)
            f.origin.y = max(min(f.minY, area.maxY - s.height), area.minY)
        }
        setFrame(f, display: true)
    }
}

/// A fine line of light round the inside edge, brightest along the top, as on a piece of glass.
final class Rim: NSView {
    private let light = CAGradientLayer(), line = CAShapeLayer()
    private let radius: CGFloat
    init(radius: CGFloat) {
        self.radius = radius
        super.init(frame: .zero)
        wantsLayer = true
        light.colors = [0.10, 0.10, 0.42].map { CGColor(gray: 1, alpha: $0) }
        light.locations = [0, 0.6, 1]
        line.fillColor = nil
        line.strokeColor = .black
        line.lineWidth = 1
        light.mask = line
        layer?.addSublayer(light)
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        light.frame = bounds
        line.frame = bounds
        line.path = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: radius - 0.5, cornerHeight: radius - 0.5, transform: nil)
        CATransaction.commit()
    }
}

/// Tracks hover even when another app is in front.
final class Root: NSView {
    var onHover: ((Bool) -> Void)?
    /// Where the pointer is, from the top left. Nil once it leaves.
    var onPoint: ((NSPoint?) -> Void)?
    /// Full screen: put the pointer and buttons away once the pointer rests.
    var hidesWhenStill = false
    private var rest: Timer?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false); onPoint?(nil) }
    override func mouseMoved(with event: NSEvent) {
        if let onPoint {
            let p = convert(event.locationInWindow, from: nil)
            onPoint(NSPoint(x: p.x, y: bounds.height - p.y))
        }
        guard hidesWhenStill else { return }
        if rest?.isValid != true { onHover?(true) }
        rest?.invalidate()
        rest = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: false) { [weak self] _ in
            guard let self, window?.isVisible == true else { return }
            onHover?(false)
            onPoint?(nil)
            NSCursor.setHiddenUntilMouseMoves(true)
        }
    }
}

/// Covers one screen, menu bar and Dock included.
final class FullScreen {
    let window: Panel, face: Face, surface: Surface
    private let stage: Stage
    private var awake: NSObjectProtocol?

    init(stage: Stage, face: Face, screen: NSScreen) {
        self.stage = stage
        self.face = face
        surface = stage.add(.player)
        let root = Root(frame: NSRect(origin: .zero, size: screen.frame.size))
        root.hidesWhenStill = true
        root.onHover = { [weak face] in face?.setHover($0) }
        root.onPoint = { [weak surface, weak stage, weak face] in
            face?.follow($0)
            if let surface { stage?.point(at: $0, in: surface) }
        }
        for view in [surface, face] as [NSView] {
            view.frame = root.bounds
            view.autoresizingMask = [.width, .height]
            root.addSubview(view)
        }
        window = Panel("Drip full screen", content: root, clear: false)
        window.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.setFrame(screen.frame, display: false)
    }
    func show() {
        window.isInvited = true                            // so Esc works straight away
        window.alphaValue = 0
        window.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.3
            window.animator().alphaValue = 1
        }
        surface.isShown = true
        awake = ProcessInfo.processInfo.beginActivity(options: .idleDisplaySleepDisabled, reason: "Full screen visuals")
    }
    func close() {
        if let awake { ProcessInfo.processInfo.endActivity(awake) }
        awake = nil
        window.orderOut(nil)
        stage.remove(surface)
        NSCursor.setHiddenUntilMouseMoves(false)
    }
}

/// A clear window round the player for the light and sparks that get out. Clicks pass straight through it.
final class Spill {
    let window: NSPanel, surface: Surface
    private let stage: Stage

    init(stage: Stage) {
        self.stage = stage
        surface = stage.add(.spill)
        window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.title = "Drip glow"
        window.setAccessibilityElement(false)
        window.contentView = surface
    }
    /// Goes behind the player, and behind the options too if they're open.
    func show(behind player: NSWindow, and options: NSWindow?) {
        window.level = player.level
        fit(player)
        window.alphaValue = 0
        player.addChildWindow(window, ordered: .below)
        if let options, options.isVisible { window.order(.below, relativeTo: options.windowNumber) }
        surface.isShown = true
        fade(to: 1, over: 0.4)
    }
    func fit(_ player: NSWindow) {
        let far = (CGFloat(Renderer.reach) * player.frame.width / Layout.width).rounded()
        window.setFrame(player.frame.insetBy(dx: -far, dy: -far), display: false)
    }
    func fade(to alpha: CGFloat, over time: Double) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = time
            window.animator().alphaValue = alpha
        }
    }
    func close() {
        window.parent?.removeChildWindow(window)
        window.orderOut(nil)
        stage.remove(surface)
    }
}

/// Behind the desktop icons, in front of the wallpaper. Clicks pass straight through.
final class Wallpaper {
    let window: NSWindow, surface: Surface
    private let stage: Stage

    init(stage: Stage) {
        self.stage = stage
        surface = stage.add(.wallpaper)
        window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) - 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.backgroundColor = .black
        window.title = "Drip wallpaper"
        window.contentView = surface
        stage.setShape(.desktop, of: surface)
        fit()
    }
    func fit() { if let screen = NSScreen.screens.first { window.setFrame(screen.frame, display: true) } }
    func show() {
        window.orderFrontRegardless()
        surface.isShown = true
    }
    func close() {
        window.orderOut(nil)
        stage.remove(surface)
    }
}

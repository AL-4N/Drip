import AppKit

/// Big lettering that can be thrown about.
final class Stamp: Flipped {
    var string = NSAttributedString() { didSet { needsDisplay = true } }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirty: NSRect) { string.draw(at: NSPoint(x: Self.room, y: Self.room)) }
    /// Space round the letters for their shadow.
    static let room: CGFloat = 8

    static func set(_ text: String, size: CGFloat, color: NSColor) -> NSAttributedString {
        let base = NSFont.systemFont(ofSize: size, weight: .black), round = base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor
        let font = NSFont(descriptor: round.withSymbolicTraits(round.symbolicTraits.union(.italic)), size: size) ?? base
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(white: 0, alpha: 0.75)
        shadow.shadowBlurRadius = 5
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        return NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .shadow: shadow])
    }
    func fit() -> NSSize {
        let s = string.size()
        return NSSize(width: ceil(s.width) + 2 * Self.room, height: ceil(s.height) + 2 * Self.room)
    }
}

/// How many clicks in a row have landed on the beat, and how long is left to land the next.
final class ComboView: Flipped {
    private let number = Stamp(), note = Stamp(), left = CALayer()
    private var scale: CGFloat = 1, turn = 0

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        isHidden = true
        alphaValue = 0
        left.anchorPoint = CGPoint(x: 0, y: 0.5)
        left.cornerRadius = 1.5
        layer?.addSublayer(left)
        addSubview(number)
        addSubview(note)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    static func color(_ count: Int) -> NSColor {
        switch count {
        case ..<8: return .white
        case ..<16: return NSColor(srgbRed: 1, green: 0.86, blue: 0.36, alpha: 1)
        case ..<32: return NSColor(srgbRed: 1, green: 0.52, blue: 0.38, alpha: 1)
        case ..<64: return NSColor(srgbRed: 1, green: 0.45, blue: 0.78, alpha: 1)
        default: return NSColor(srgbRed: 0.52, green: 0.90, blue: 1, alpha: 1)
        }
    }

    func show(_ count: Int, scale: CGFloat, lasts: Double) {
        turn += 1
        self.scale = scale
        let color = Self.color(count)
        number.string = Stamp.set("\(count)", size: 46 * scale, color: color)
        note.string = Stamp.set(count >= 16 ? "FEVER" : "ON BEAT", size: 12 * scale, color: color)
        let a = number.fit(), b = note.fit(), pad = Stamp.room
        number.frame = NSRect(x: 0, y: 0, width: a.width, height: a.height)
        note.frame = NSRect(x: 2 * scale, y: a.height - 2 * pad - 5 * scale, width: b.width, height: b.height)
        frame.size = NSSize(width: max(a.width, b.width) + 4, height: note.frame.maxY + 6)
        fade(true, over: 0.08)
        number.spring(from: 1.45)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        left.backgroundColor = color.cgColor
        left.position = CGPoint(x: pad + 2 * scale, y: note.frame.maxY - 3)
        left.bounds = CGRect(x: 0, y: 0, width: 56 * scale, height: 3)
        let run = CABasicAnimation(keyPath: "bounds.size.width")
        run.toValue = 0
        run.duration = lasts
        run.fillMode = .forwards
        run.isRemovedOnCompletion = false
        left.add(run, forKey: "run")
        CATransaction.commit()
    }
    func hide() { fade(false, over: 0.2) }
}

extension NSView {
    /// A word that jumps up from where you clicked and fades.
    func shout(_ text: String, at point: NSPoint, size: CGFloat, color: NSColor, clearOf taken: NSRect = .zero) {
        let stamp = Stamp()
        stamp.string = Stamp.set(text, size: size, color: color)
        let s = stamp.fit()
        stamp.frame = NSRect(x: min(max(point.x - s.width / 2, 0), max(bounds.width - s.width, 0)), y: max(point.y - s.height - size * 0.6, 0), width: s.width, height: s.height)
        if stamp.frame.offsetBy(dx: 0, dy: -size).union(stamp.frame).intersects(taken) { stamp.frame.origin.x = min(taken.maxX - Stamp.room, max(bounds.width - s.width, 0)) }
        addSubview(stamp)
        guard let layer = stamp.layer else { return stamp.removeFromSuperview() }
        let isStill = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak stamp] in stamp?.removeFromSuperview() }
        let rise = CABasicAnimation(keyPath: "transform.translation.y")
        rise.toValue = isStill ? 0 : -size * 1.9
        rise.timingFunction = .init(controlPoints: 0.1, 0.8, 0.3, 1)
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [1, 1, 0]
        fade.keyTimes = [0, 0.55, 1]
        for move in [rise, fade] as [CAAnimation] {
            move.duration = 0.62
            move.fillMode = .forwards
            move.isRemovedOnCompletion = false
            layer.add(move, forKey: nil)
        }
        CATransaction.commit()
    }
}

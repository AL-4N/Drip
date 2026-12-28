import AppKit

/// Level, streak, rare covers and records.
final class ScorePage: Flipped {
    var ink = NSColor.white { didSet { needsDisplay = true } }
    var book = Score.Book() { didSet { needsDisplay = true; describe() } }
    var song: Score.Song? { didSet { needsDisplay = true } }
    var onStartOver: (() -> Void)?
    let rewards = Switch(label: "Combos, levels, rare covers"), again = PillButton("Start over")
    private var isSure = false, turn = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(rewards)
        addSubview(again)
        // Wipes the level and the covers, so it asks first.
        again.onPress = { [weak self] in
            guard let self else { return }
            turn += 1
            let this = turn
            if isSure { settle(); onStartOver?(); return }
            isSure = true
            again.title = "Lose level and covers?"
            again.isProminent = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in if self?.turn == this { self?.settle() } }
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidHide() { super.viewDidHide(); settle() }
    private func settle() { isSure = false; again.title = "Start over"; again.isProminent = false }

    override func layout() {
        super.layout()
        rewards.frame = NSRect(x: bounds.width - 38, y: 326, width: 38, height: 22)
        again.frame = NSRect(x: 0, y: bounds.height - 46, width: bounds.width, height: 30)
    }
    private func describe() {
        setAccessibilityLabel("Level \(book.level), \(Score.rank(book.level)). \(book.days) days in a row. Longest run on the beat \(book.best).")
    }

    @discardableResult
    private func write(_ text: String, _ x: CGFloat, _ y: CGFloat, size: CGFloat, _ weight: NSFont.Weight, _ alpha: CGFloat = 1, color: NSColor? = nil, centred: Bool = false) -> CGFloat {
        let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: (color ?? ink).withAlphaComponent(alpha)]), s = string.size()
        string.draw(at: NSPoint(x: centred ? x - s.width / 2 : x, y: y - s.height / 2))
        return s.width
    }
    private func bar(_ rect: NSRect, _ part: CGFloat) {
        ink.withAlphaComponent(0.14).setFill()
        NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2).fill()
        ink.setFill()
        NSBezierPath(roundedRect: NSRect(x: rect.minX, y: rect.minY, width: max(rect.width * min(part, 1), rect.height), height: rect.height), xRadius: rect.height / 2, yRadius: rect.height / 2).fill()
    }

    override func draw(_ dirty: NSRect) {
        let w = bounds.width, need = Score.needed(for: book.level)

        // Level
        let ring = NSRect(x: 4, y: 6, width: 68, height: 68), middle = NSPoint(x: ring.midX, y: ring.midY)
        let whole = NSBezierPath(ovalIn: ring)
        whole.lineWidth = 6
        ink.withAlphaComponent(0.14).setStroke()
        whole.stroke()
        let part = NSBezierPath()
        part.appendArc(withCenter: middle, radius: 34, startAngle: -90, endAngle: -90 + 360 * CGFloat(book.points) / CGFloat(need), clockwise: false)
        part.lineWidth = 6
        part.lineCapStyle = .round
        ink.setStroke()
        part.stroke()
        write("\(book.level)", middle.x, middle.y, size: book.level > 99 ? 22 : 28, .bold, centred: true)
        write(Score.rank(book.level), 90, 22, size: 18, .bold)
        write("\(need - book.points) points to level \(book.level + 1)", 90, 43, size: 12, .medium, 0.72)
        write(book.days > 1 ? "\(book.days) days in a row" : "Day 1 of a streak", 90, 61, size: 12, .medium, 0.72)

        // Rare covers
        let gap: CGFloat = 8, each = (w - 2 * gap) / 3
        for (i, foil) in [Foil.holo, .gold, .diamond].enumerated() {
            let box = NSRect(x: CGFloat(i) * (each + gap), y: 92, width: each, height: 74), count = book.songs.values.reduce(0) { $0 + ($1.foil == foil.rawValue ? 1 : 0) }
            let shape = NSBezierPath(roundedRect: box, xRadius: 11, yRadius: 11), has = count > 0
            NSGraphicsContext.saveGraphicsState()
            if !has { NSGraphicsContext.current?.cgContext.setAlpha(0.32) }
            NSGradient(colors: Self.colors(foil))?.draw(in: shape, angle: 38)
            NSGraphicsContext.restoreGraphicsState()
            let dark = NSColor(white: 0.06, alpha: 1), color = has ? dark : ink
            write("\(count)", box.midX, box.minY + 25, size: 24, .bold, color: color, centred: true)
            write(foil.name, box.midX, box.minY + 47, size: 12, .bold, color: color, centred: true)
            write("1 in \(foil.odds)", box.midX, box.minY + 61, size: 10.5, .medium, has ? 0.8 : 0.72, color: color, centred: true)
        }

        // Records
        let hours = book.seconds >= 3600 ? "\(book.seconds / 3600) h \(book.seconds / 60 % 60) min" : "\(book.seconds / 60) min"
        for (i, (name, value)) in [("Longest run on the beat", "\(book.best)"), ("Drops felt", "\(book.drops)"), ("Golden notes caught", "\(book.notes)"), ("Music together", hours)].enumerated() {
            let y = 190 + CGFloat(i) * 24
            write(name, 0, y, size: 13, .medium)
            let wide = NSAttributedString(string: value, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .bold)]).size().width
            write(value, w - wide, y, size: 13, .bold)
        }
        ink.withAlphaComponent(0.12).setFill()
        NSRect(x: 0, y: 281, width: w, height: 1).fill()
        if let song {
            let drops = song.drops.isEmpty ? "no drops found yet" : song.drops.count == 1 ? "1 drop marked" : "\(song.drops.count) drops marked"
            write("This song: \(song.plays == 1 ? "1 play" : "\(song.plays) plays"), \(drops)", 0, 300, size: 12, .medium, 0.72)
        }
        write("Combos, levels, rare covers", 0, 337, size: 13, .medium)
    }
    static func colors(_ foil: Foil) -> [NSColor] {
        func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: 1) }
        switch foil {
        case .gold: return [c(0.80, 0.55, 0.16), c(1, 0.90, 0.56), c(0.90, 0.65, 0.22), c(1, 0.94, 0.68)]
        case .diamond: return [c(0.72, 0.90, 1), c(1, 1, 1), c(0.80, 0.84, 1), c(0.86, 1, 0.98)]
        default: return [c(1, 0.62, 0.78), c(1, 0.90, 0.58), c(0.58, 0.96, 0.78), c(0.56, 0.78, 1), c(0.86, 0.66, 1)]
        }
    }
}

import Accelerate
import AppKit
import Metal
import simd

/// One letter, or the soft shadow behind one word. Matches the struct in Overlay.metal.
struct Glyph {
    var spot: SIMD4<Float>         // middle x, y, width, height in player points
    var uv: SIMD4<Float>           // left, top, right, bottom in the picture of the words
    var word: SIMD4<Float>         // word's middle x, y, its number, its tilt
    var part: SIMD4<Float>         // place in the word, letters in the word, place in the line, random
    var kind: SIMD4<Float>         // 1 for a shadow, 1 for background vocals, seconds it's sung for, letters in the line
}

/// A line of lyrics set as big type and cut into letters the GPU can throw around.
final class Verse {
    enum Layout: Int { case poster, flow, solo, ring, orbit }

    let line: LyricLine, layout: Layout, theme: Theme
    let texture: MTLTexture, glyphs: MTLBuffer, letters: Int, shadows: Int
    let centre: SIMD2<Float>, tilt: Float, radius: Float
    let spots: [SIMD2<Float>]                              // middle of each word, for sparks
    private let arcs: [Float]                              // how far round the ring each word sits
    var starts: [Float]                                    // when each word is sung, then when the last one ends
    var turn: Float = 0
    var fired = 0

    // MARK: Style

    private struct Style { var font: (CGFloat) -> NSFont; var isUpper = true; var leading: CGFloat = 0.84; var kern: CGFloat = -0.01 }

    private static func style(_ theme: Theme) -> Style {
        func system(_ weight: NSFont.Weight, _ width: NSFont.Width = .standard, _ design: NSFontDescriptor.SystemDesign = .default, italic: Bool = false) -> (CGFloat) -> NSFont {
            { size in
                let base = NSFont.systemFont(ofSize: size, weight: weight, width: width)
                var d = base.fontDescriptor
                if design != .default { d = NSFont.systemFont(ofSize: size, weight: weight).fontDescriptor.withDesign(design) ?? d }
                if italic { d = d.withSymbolicTraits(d.symbolicTraits.union(.italic)) }
                return NSFont(descriptor: d, size: size) ?? base
            }
        }
        func named(_ name: String, _ backup: @escaping (CGFloat) -> NSFont) -> (CGFloat) -> NSFont { { NSFont(name: name, size: $0) ?? backup($0) } }
        switch theme {
        case .melt:     return Style(font: system(.black, .standard, .rounded), isUpper: false, leading: 0.94)
        case .record:   return Style(font: system(.black, .expanded))
        case .water:    return Style(font: system(.heavy, .standard, .rounded), isUpper: false, leading: 0.94)
        case .pixels:   return Style(font: system(.black, .standard, .monospaced))
        case .ink:      return Style(font: system(.black, .standard, .serif, italic: true), isUpper: false, leading: 0.94)
        case .lava:     return Style(font: system(.black, .standard, .rounded))
        case .shatter:  return Style(font: system(.black, .compressed))
        case .glitch:   return Style(font: system(.black, .condensed))
        case .kaleido:  return Style(font: system(.black, .standard, .serif))
        case .infinity: return Style(font: system(.black, .expanded))
        case .planet:   return Style(font: named("Futura-Bold", system(.black, .expanded)), leading: 0.88)
        case .city:     return Style(font: named("HelveticaNeue-CondensedBlack", system(.black, .condensed)))
        case .swarm:    return Style(font: system(.black, .standard, .rounded))
        case .warp:     return Style(font: system(.black, .expanded))
        case .chrome:   return Style(font: system(.black, .expanded))
        case .neon:     return Style(font: system(.bold, .standard, .rounded), isUpper: false, leading: 0.98, kern: 0.01)
        case .rave:     return Style(font: system(.black, .compressed))
        case .flip:     return Style(font: system(.black, .condensed), kern: 0.02)
        case .cube:     return Style(font: system(.black, .standard))
        case .comic:    return Style(font: named("ChalkboardSE-Bold", system(.black, .standard, .rounded)), leading: 0.92)
        default:        return style(theme.words)
        }
    }

    private static func pickLayout(_ line: LyricLine, _ theme: Theme, _ hype: Hype) -> Layout {
        if line.kind == .wait { return .flow }
        if line.kind == .title { return .poster }
        if line.kind == .count { return .solo }
        if hype == .chill { return .flow }
        let count = line.words.count, pace = (line.end - line.at) / Double(max(count, 1))
        if theme == .record, line.number % 3 != 2 { return .ring }
        if theme == .planet, line.number % 3 != 2 { return .orbit }
        let canSolo = pace > 0.2 && count > 1
        if theme == .infinity || theme == .warp { return canSolo && line.number % 4 != 3 ? .solo : .poster }
        if canSolo, line.kind == .chorus ? line.number % 3 == 1 : line.number % 7 == 5 { return .solo }
        return pace < 0.13 ? .flow : .poster
    }

    // MARK: Setting the type

    /// Draws the letters as plain shapes. The usual way keeps a picture of every letter at every size, and with
    /// lines set to fit, that soon adds up to 20 MB.
    private static func fill(_ line: CTLine, _ context: CGContext) {
        let origin = context.textPosition
        context.setFillColor(gray: 1, alpha: 1)
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let count = CTRunGetGlyphCount(run), names = CTRunGetAttributes(run) as NSDictionary
            guard count > 0, let font = names[kCTFontAttributeName] else { continue }
            var glyphs = [CGGlyph](repeating: 0, count: count), spots = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(), &glyphs)
            CTRunGetPositions(run, CFRange(), &spots)
            let isPicture = CTFontGetSymbolicTraits(font as! CTFont).contains(.traitColorGlyphs)
            if isPicture { context.textPosition = origin; CTRunDraw(run, context, CFRange()); continue }     // emoji have no outline
            for (glyph, spot) in zip(glyphs, spots) {
                var move = CGAffineTransform(translationX: origin.x + spot.x, y: origin.y + spot.y)
                if let shape = CTFontCreatePathForGlyph(font as! CTFont, glyph, &move) { context.addPath(shape) }
            }
            context.fillPath()
        }
    }

    private struct Word { var text: String; var line: CTLine; var width: CGFloat; var isWhole: Bool }

    init?(_ line: LyricLine, theme given: Theme, hype: Hype, scale: CGFloat, device: MTLDevice) {
        guard !line.words.isEmpty else { return nil }
        let theme = given.words
        self.line = line
        self.theme = theme
        layout = Self.pickLayout(line, theme, hype)
        let style = Self.style(theme), base: CGFloat = 100, font = style.font(base)
        let isBig = line.kind == .chorus || line.kind == .title || line.kind == .count || hype == .max && line.words.count <= 5
        let words: [Word] = line.words.map { word in
            let text = style.isUpper ? word.text.uppercased() : word.text
            let string = NSAttributedString(string: text, attributes: [.font: font, .kern: style.kern * base, .foregroundColor: NSColor.white])
            let set = CTLineCreateWithAttributedString(string)
            // Joined-up scripts can't be cut into letters.
            let isWhole = text.unicodeScalars.contains { (0x0590...0x0DFF).contains($0.value) }
            return Word(text: text, line: set, width: max(CTLineGetTypographicBounds(set, nil, nil, nil), 1), isWhole: isWhole)
        }
        let space = base * 0.29, readsLeft = line.words[0].text.unicodeScalars.contains { (0x0590...0x08FF).contains($0.value) }
        let small: CGFloat = 0.66
        func factor(_ i: Int) -> CGFloat { line.words[i].isAside ? small : 1 }
        func gap(_ i: Int) -> CGFloat { line.words[i].isGlued ? 0 : space }

        // Where every word goes: its middle and its type size.
        var size = [CGFloat](repeating: 0, count: words.count), middle = [CGPoint](repeating: .zero, count: words.count)
        let room: CGFloat = isBig ? 254 : 268
        var block = CGRect(x: 150, y: 160, width: 0, height: 0)
        var arc: [Float] = []
        switch layout {
        case .poster, .flow:
            let tall: CGFloat = line.kind == .title ? 176 : isBig ? 186 : hype == .chill ? 84 : 122
            let most: CGFloat = line.kind == .wait ? 26 : layout == .flow ? (hype == .chill ? 27 : 44) : isBig ? 104 : 74
            var best: (score: CGFloat, rows: [Range<Int>], sizes: [CGFloat]) = (-1, [], [])
            for count in 1...min(words.count, layout == .flow ? 4 : 5) {
                let rows = Self.rows(words.indices.map { words[$0].width * factor($0) + gap($0) }, count)
                let widths = rows.map { row in row.reduce(0) { $0 + words[$1].width * factor($1) + ($1 == row.lowerBound ? 0 : gap($1)) } }
                var sizes = widths.map { min(room * base / $0, most) }
                if layout == .flow { sizes = sizes.map { _ in sizes.min()! } }
                let height = sizes.reduce(0, +) * style.leading, shrink = min(1, tall / height)
                sizes = sizes.map { $0 * shrink }
                // Fill the space, but not with one word shouting and the rest whispering.
                let area = zip(sizes, widths).reduce(0) { $0 + $1.0 * $1.0 * $1.1 / base }
                let score = area * sqrt(sizes.min()! / sizes.max()!)
                if score > best.score { best = (score, rows, sizes) }
            }
            let height = best.sizes.reduce(0, +) * style.leading
            let foot: CGFloat = isBig ? 152 + height / 2 : 286
            var y = foot - height
            for (row, points) in zip(best.rows, best.sizes) {
                let k = points / base
                let width = row.reduce(0) { $0 + words[$1].width * factor($1) + ($1 == row.lowerBound ? 0 : gap($1)) } * k
                var x = 150 - width / 2
                for i in readsLeft ? Array(row.reversed()) : Array(row) {
                    if i != (readsLeft ? row.upperBound - 1 : row.lowerBound) { x += gap(i) * k }
                    let w = words[i].width * factor(i) * k
                    size[i] = points * factor(i)
                    middle[i] = CGPoint(x: x + w / 2, y: y + points * style.leading / 2)
                    x += w
                }
                y += points * style.leading
            }
            block = CGRect(x: 150, y: foot - height / 2, width: room, height: height)
        case .solo:
            for i in words.indices {
                size[i] = min(room * base / words[i].width, line.kind == .count ? 230 : 118) * factor(i)
                middle[i] = CGPoint(x: 150, y: 165)
            }
        case .ring, .orbit:
            let points: CGFloat = layout == .ring ? 34 : 38, k = points / base
            var x: CGFloat = 0
            for i in words.indices {
                let w = words[i].width * factor(i) * k
                if i > 0 { x += gap(i) * k * 1.3 }
                size[i] = points * factor(i)
                middle[i] = CGPoint(x: x + w / 2, y: 0)
                arc.append(Float(x + w / 2))
                x += w
            }
            block = CGRect(x: 150, y: layout == .ring ? 190 : 178, width: 0, height: 0)
        }
        centre = [Float(block.minX), Float(block.minY)]
        radius = layout == .ring ? 84 : layout == .orbit ? 128 : 0
        arcs = arc
        tilt = hype == .chill || layout != .poster || line.kind == .wait ? 0 : [0, -0.07, 0, 0.06, 0, -0.04][line.number % 6]
        turn = arc.first ?? 0
        starts = line.words.map { Float($0.at) } + [Float(line.end)]
        if radius > 0 {
            let circle = SIMD2<Float>(centre.x, layout == .orbit ? centre.y + 40 : centre.y - radius)
            spots = [SIMD2<Float>](repeating: circle, count: words.count)
        } else {
            spots = middle.map { SIMD2<Float>(Float($0.x), Float($0.y)) }
        }

        // Draw each word once, sharp in one channel and soft in the other.
        let sharp = scale < 1.5 ? scale * 2 : scale * 1.2
        let pad = 9.0 as CGFloat
        var atlasWidth = 0, x = 0, y = 0, tallest = 0
        var places: [CGRect] = []                          // in pixels, padding included
        let limit = 2048
        for i in words.indices {
            let k = size[i] / base
            let w = Int(ceil((words[i].width * k + 2 * pad) * sharp)), h = Int(ceil((size[i] * 1.24 + 2 * pad) * sharp))
            guard w <= limit * 2, h <= limit else { return nil }
            if x + w > max(limit, w) { x = 0; y += tallest; tallest = 0 }
            places.append(CGRect(x: x, y: y, width: w, height: h))
            x += w; tallest = max(tallest, h); atlasWidth = max(atlasWidth, x)
        }
        let W = max(atlasWidth, 4), H = max(y + tallest, 4)
        guard H <= 8192, let context = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W, space: CGColorSpaceCreateDeviceGray(),
                                                 bitmapInfo: CGImageAlphaInfo.none.rawValue), let pixels = context.data else { return nil }
        for i in words.indices {
            let k = size[i] / base * sharp, box = places[i]
            context.saveGState()
            // The baseline sits so capitals land in the middle of the box.
            let baseline = CGFloat(H) - box.midY - (style.isUpper ? font.capHeight : font.capHeight * 0.92) * k / 2
            context.translateBy(x: box.minX + pad * sharp, y: baseline)
            context.scaleBy(x: k, y: k)
            context.textPosition = .zero
            Self.fill(words[i].line, context)
            context.restoreGState()
        }
        var soft = [UInt8](repeating: 0, count: W * H), pairs = [UInt8](repeating: 0, count: W * H * 2)
        soft.withUnsafeMutableBytes { out in
            var from = vImage_Buffer(data: pixels, height: vImagePixelCount(H), width: vImagePixelCount(W), rowBytes: W)
            var to = vImage_Buffer(data: out.baseAddress!, height: vImagePixelCount(H), width: vImagePixelCount(W), rowBytes: W)
            let kernel = UInt32(max(Int(5.5 * sharp), 1) | 1)
            vImageTentConvolve_Planar8(&from, &to, nil, 0, 0, kernel, kernel, 0, vImage_Flags(kvImageEdgeExtend))
        }
        let ink = pixels.assumingMemoryBound(to: UInt8.self)
        for i in 0..<W * H { pairs[i * 2] = ink[i]; pairs[i * 2 + 1] = soft[i] }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg8Unorm, width: W, height: H, mipmapped: false)
        d.usage = .shaderRead
        d.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: d) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, W, H), mipmapLevel: 0, withBytes: pairs, bytesPerRow: W * 2)
        self.texture = texture

        // Cut the words into letters.
        var cut: [Glyph] = [], shade: [Glyph] = []
        let full = SIMD4<Float>(Float(W), Float(H), Float(W), Float(H))
        var place = 0
        for i in words.indices {
            let box = places[i], k = size[i] / base, held = Float(line.words[i].end - line.words[i].at)
            let random = Self.random(Double(i * 37 + line.number * 91) + 0.5)
            let lean: Float = theme == .comic && layout != .ring && layout != .orbit ? (random - 0.5) * 0.24 : 0
            let word = SIMD4<Float>(Float(middle[i].x), Float(middle[i].y), Float(i), lean), aside: Float = line.words[i].isAside ? 1 : 0
            func piece(_ from: CGFloat, _ to: CGFloat, _ part: SIMD4<Float>, isShadow: Bool) -> Glyph {   // from and to in points from the word's left
                let left = box.minX + (pad + from) * sharp, right = box.minX + (pad + to) * sharp
                let trim = isShadow ? 0 : pad * 0.4 * sharp
                let x = middle[i].x - words[i].width * k / 2 + (from + to) / 2, tall = (box.height - 2 * trim) / sharp
                let spot = SIMD4<Float>(Float(x), Float(middle[i].y), Float(to - from), Float(tall))
                let edges = SIMD4<Float>(Float(left), Float(box.minY + trim), Float(right), Float(box.maxY - trim))
                let kind = SIMD4<Float>(isShadow ? 1 : 0, aside, held, 0)
                return Glyph(spot: spot, uv: edges / full, word: word, part: part, kind: kind)
            }
            let wide = words[i].width * k
            var cuts: [CGFloat] = [0]
            if !words[i].isWhole {
                var index = words[i].text.startIndex
                while index < words[i].text.endIndex {
                    index = words[i].text.index(after: index)
                    let at = CTLineGetOffsetForStringIndex(words[i].line, index.utf16Offset(in: words[i].text), nil) * k
                    if at > cuts.last! + 0.01 { cuts.append(at) }
                }
            }
            if cuts.count < 2 { cuts = [0, wide] }
            cuts[cuts.count - 1] = wide
            let count = cuts.count - 1
            for j in 0..<count {
                let r = Self.random(Double(place) * 12.9898 + Double(line.number))
                cut.append(piece(j == 0 ? -2 : cuts[j], j == count - 1 ? wide + 2 : cuts[j + 1], [Float(j), Float(count), Float(place), r], isShadow: false))
                place += 1
            }
            shade.append(piece(-pad, wide + pad, [0, 1, Float(place), random], isShadow: true))
        }
        for i in cut.indices { cut[i].kind.w = Float(place) }
        letters = cut.count
        shadows = shade.count
        let all = shade + cut
        guard let buffer = device.makeBuffer(bytes: all, length: MemoryLayout<Glyph>.stride * all.count, options: .storageModeShared) else { return nil }
        glyphs = buffer
    }

    private static func random(_ seed: Double) -> Float { Float(abs(sin(seed) * 43758.5453).truncatingRemainder(dividingBy: 1)) }

    /// Splits words into rows of similar width, keeping their order.
    private static func rows(_ widths: [CGFloat], _ count: Int) -> [Range<Int>] {
        let n = widths.count
        var sums: [CGFloat] = [0]
        widths.forEach { sums.append(sums.last! + $0) }
        // worst[r][i]: the widest row when the first i words fill r rows
        var worst = [[CGFloat]](repeating: [CGFloat](repeating: .infinity, count: n + 1), count: count + 1)
        var from = [[Int]](repeating: [Int](repeating: 0, count: n + 1), count: count + 1)
        worst[0][0] = 0
        for r in 1...count {
            for i in r...max(n, r) where i <= n {
                for j in (r - 1)..<i {
                    let w = max(worst[r - 1][j], sums[i] - sums[j])
                    if w < worst[r][i] { worst[r][i] = w; from[r][i] = j }
                }
            }
        }
        var rows: [Range<Int>] = [], i = n
        for r in stride(from: count, to: 0, by: -1) { rows.insert(from[r][i]..<i, at: 0); i = from[r][i] }
        return rows.filter { !$0.isEmpty }
    }

    // MARK: Running

    /// Moves the ring round to the word being sung, and returns the words that have just begun.
    func step(song: Float, dt: Float) -> [Int] {
        var new: [Int] = []
        while fired < line.words.count, song >= starts[fired] { new.append(fired); fired += 1 }
        while fired > 0, song < starts[fired - 1] - 0.05 { fired -= 1 }                      // the song was wound back
        if !arcs.isEmpty {
            let i = max(fired - 1, 0), next = min(i + 1, arcs.count - 1)
            let part = min(max((song - starts[i]) / max(starts[i + 1] - starts[i], 0.05), 0), 1)
            let goal = arcs[i] + (arcs[next] - arcs[i]) * part * part * (3 - 2 * part)
            turn += (goal - turn) * (1 - exp(-dt / 0.09))
        }
        return new
    }
}

import MetalKit
import simd

/// Everything is laid out on a 300-point-wide player and scaled from there.
enum Layout {
    static let width: CGFloat = 300
    static let cover: CGFloat = 300
    static func height(text: Bool) -> CGFloat { text ? 466 : 392 }
}

/// Matches the struct in Themes.metal.
private struct Uniforms {
    var view: SIMD4<Float>, area: SIMD4<Float>
    var background: SIMD4<Float>, glowA: SIMD4<Float>, glowB: SIMD4<Float>
    var clock: SIMD4<Float>, sound: SIMD4<Float>, hits: SIMD4<Float>, change: SIMD4<Float>, extra: SIMD4<Float>
    var camera: SIMD4<Float>, show: SIMD4<Float>, pointer: SIMD4<Float>
    var ripples: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
    var play: SIMD4<Float>
}
/// Matches the struct in Toys.metal.
private struct Stir {
    var hand: SIMD4<Float>, push: SIMD4<Float>, clock: SIMD4<Float>, mood: SIMD4<Float>, sound: SIMD4<Float>
    var ripples: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
    var tintA: SIMD4<Float>, tintB: SIMD4<Float>, more: SIMD4<Float>
}
/// Working pictures for a theme whose moving parts live on the GPU. Each comes as a pair: one to read, one to write.
private struct Field {
    var pairs: [(MTLTexture, MTLTexture)], isFresh = true
    static let size = (240, 160)
    init?(_ theme: Theme, _ device: MTLDevice) {
        let formats: [MTLPixelFormat] = theme == .fluid ? [.rgba16Float, .rgba16Float, .rg16Float] : theme == .rain ? [.r16Float] : [.rgba16Float]
        func make(_ format: MTLPixelFormat) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: Self.size.0, height: Self.size.1, mipmapped: false)
            d.usage = [.shaderRead, .shaderWrite]
            d.storageMode = .private
            return device.makeTexture(descriptor: d)
        }
        pairs = []
        for format in formats { guard let a = make(format), let b = make(format) else { return nil }; pairs.append((a, b)) }
    }
}
/// The loose bits of Scatter.
private struct Bits {
    static let side = 60
    let bits: MTLBuffer, specks: MTLBuffer, bins: MTLBuffer
    var isFresh = true
    init?(_ device: MTLDevice) {
        guard let a = device.makeBuffer(length: Self.side * Self.side * 32, options: .storageModePrivate), let b = device.makeBuffer(length: Self.side * Self.side * 32, options: .storageModePrivate),
              let c = device.makeBuffer(length: Pieces.swarmBinCount * 4, options: .storageModePrivate) else { return nil }
        bits = a; specks = b; bins = c
    }
}

/// Match the structs in Overlay.metal.
private struct OverlayUniforms {
    var map: SIMD4<Float>, clock: SIMD4<Float>, style: SIMD4<Float>, beat: SIMD4<Float>, mood: SIMD4<Float>, centre: SIMD4<Float>
    var tint: SIMD4<Float>, tintB: SIMD4<Float>
}

/// Room for the small pieces and the grid that says which square of the picture they're in. Sizes match Overlay.metal.
private final class Pieces {
    static let limit = 4096, binCount = 24 * 36 * 132, swarmBinCount = 48 * 32 * 392, swarmSide = 110
    let pieces: MTLBuffer, bins: MTLBuffer
    init?(_ device: MTLDevice) {
        guard let p = device.makeBuffer(length: Self.limit * 96, options: .storageModePrivate), let b = device.makeBuffer(length: Self.binCount * 4, options: .storageModePrivate) else { return nil }
        pieces = p; bins = b
    }
}

/// Match the structs in Finish.metal.
private struct FinishUniforms {
    var out: SIMD4<Float>, glow: SIMD4<Float>, drift: SIMD4<Float>, tone: SIMD4<Float>, tint: SIMD4<Float>, mood: SIMD4<Float>
    var foil: SIMD4<Float>, hand: SIMD4<Float>
}
private struct SpillUniforms { var map: SIMD4<Float>, card: SIMD4<Float>, how: SIMD4<Float>, tint: SIMD4<Float>, tintB: SIMD4<Float> }

/// How a theme's light behaves after it's drawn: how much it glows, and where its trails go.
private struct Afterglow {
    var bloom: Float, trail: Float, fade: Float, zoom: Float = 0, rise: Float = 0, swirl: Float = 0
    static func of(_ theme: Theme) -> Afterglow {
        switch theme {
        case .melt:     return .init(bloom: 0.8, trail: 0.0, fade: 0.1)
        case .record:   return .init(bloom: 0.9, trail: 0.7, fade: 0.28, zoom: 0.35)
        case .water:    return .init(bloom: 0.8, trail: 0.3, fade: 0.25)
        case .pixels:   return .init(bloom: 0.9, trail: 0.5, fade: 0.22, rise: -70)
        case .ink:      return .init(bloom: 0.7, trail: 0.6, fade: 0.45, swirl: 26)
        case .lava:     return .init(bloom: 1.0, trail: 0.7, fade: 0.55, rise: 36, swirl: 20)
        case .shatter:  return .init(bloom: 1.0, trail: 0.6, fade: 0.25, zoom: 0.5)
        case .glitch:   return .init(bloom: 0.7, trail: 0.6, fade: 0.16)
        case .kaleido:  return .init(bloom: 0.9, trail: 0.8, fade: 0.40, zoom: 0.45)
        case .infinity: return .init(bloom: 0.9, trail: 0.8, fade: 0.32, zoom: 1.1)
        case .planet:   return .init(bloom: 1.2, trail: 0.6, fade: 0.45, swirl: 6)
        case .city:     return .init(bloom: 1.1, trail: 0.9, fade: 0.50, rise: 60, swirl: 5)
        case .swarm:    return .init(bloom: 0.9, trail: 0.9, fade: 0.30, zoom: 0.3, swirl: 12)
        case .warp:     return .init(bloom: 1.0, trail: 0.9, fade: 0.28, zoom: 1.6)
        case .chrome:   return .init(bloom: 0.8, trail: 0.4, fade: 0.25)
        case .neon:     return .init(bloom: 1.4, trail: 0.6, fade: 0.30, rise: 14)
        case .rave:     return .init(bloom: 1.2, trail: 0.7, fade: 0.22)
        case .flip:     return .init(bloom: 0.8, trail: 0.4, fade: 0.20)
        case .cube:     return .init(bloom: 1.0, trail: 0.7, fade: 0.30, zoom: 0.4)
        case .comic:    return .init(bloom: 0.5, trail: 0.0, fade: 0.10)
        case .jelly:    return .init(bloom: 0.8, trail: 0.2, fade: 0.15)
        case .slice:    return .init(bloom: 1.1, trail: 0.5, fade: 0.22)
        case .scatter:  return .init(bloom: 0.9, trail: 0.8, fade: 0.25)
        case .marbles:  return .init(bloom: 0.9, trail: 0.3, fade: 0.18)
        case .fluid:    return .init(bloom: 0.9, trail: 0.4, fade: 0.30)
        case .hole:     return .init(bloom: 1.2, trail: 0.6, fade: 0.25)
        case .strings:  return .init(bloom: 1.0, trail: 0.6, fade: 0.20)
        case .bricks:   return .init(bloom: 1.1, trail: 0.4, fade: 0.18)
        case .rain:     return .init(bloom: 0.9, trail: 0.2, fade: 0.20)
        case .torch:    return .init(bloom: 1.0, trail: 0.4, fade: 0.25)
        case .fur:      return .init(bloom: 0.6, trail: 0.0, fade: 0.10)
        case .plasma:   return .init(bloom: 1.3, trail: 0.5, fade: 0.16)
        }
    }
}

/// The working pictures for one place on screen.
final class Canvas {
    let width: Int, height: Int
    let scene: MTLTexture, light: MTLTexture
    var trail: MTLTexture, trailNext: MTLTexture
    let bloom: MTLTexture, bloomNext: MTLTexture
    let extra: MTLTexture                          // what words and sparks give off
    var isFresh = true
    var drawnAt = 0.0

    /// Very large windows are drawn a little smaller and scaled up; the difference doesn't show in motion.
    init?(outWidth: Int, outHeight: Int, device: MTLDevice) {
        let shrink = min(1, (1_500_000 / Double(outWidth * outHeight)).squareRoot())
        let width = max(Int(Double(outWidth) * shrink), 8), height = max(Int(Double(outHeight) * shrink), 8)
        self.width = width; self.height = height
        func make(_ part: Int) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg11b10Float, width: max(width / part, 4), height: max(height / part, 4), mipmapped: false)
            d.usage = [.shaderRead, .shaderWrite]
            d.storageMode = .private
            return device.makeTexture(descriptor: d)
        }
        guard let a = make(1), let b = make(1), let c = make(2), let d = make(2), let e = make(4), let f = make(4), let g = make(2) else { return nil }
        scene = a; light = b; trail = c; trailNext = d; bloom = e; bloomNext = f; extra = g
    }
}

/// Turns what's heard into motion, and motion into pictures. Knows nothing about windows, so it can draw off screen.
final class Renderer {
    enum Shape { case player, square, desktop }

    let device: MTLDevice
    let commands: MTLCommandQueue
    var look: Look { didSet { if look.theme != oldValue.theme { leaving = oldValue.theme; reveal = 0 } } }
    var isPlaying = false
    var calm: Float = 1                            // below 1 when the Mac asks for less motion
    /// The bass just came back in. Called on the drawing thread.
    var onDrop: (() -> Void)?

    private let themes: MTLLibrary, finishing: [String: MTLComputePipelineState], pieces: Pieces
    private var specks: MTLBuffer?, speckBins: MTLBuffer?    // only once Swarm has been on show
    private let empty: MTLTexture
    private struct Key: Hashable { var theme: Theme, samples: Int, direct: Bool }
    private var pipelines: [Key: MTLComputePipelineState] = [:]
    private let pipelineLock = NSLock()
    private var building = Set<Key>()
    var onReady: (() -> Void)?

    private var current: Picture?, next: Picture?, waiting: Picture?
    private var progress: Float = 1, pop: Float = 0
    private var leaving: Theme?, reveal: Float = 1
    private var background = Palette.idle.background(light: false)
    private var glowA = Palette.idle.glowA, glowB = Palette.idle.glowB, lift: Float = 1
    private var palette: Palette { (next ?? current)?.cover.palette ?? .idle }

    private var levels = [Float](repeating: 0, count: Hearing.bandCount)
    private var shapes = [SIMD4<Float>](repeating: .zero, count: Hearing.bandCount)  // x, radius, level, level in pitch order
    private let order = [7, 2, 10, 0, 5, 12, 3, 8, 1, 11, 4, 13, 6, 9]  // which band drives which drip
    private var total = 0.0, epoch = 0.0           // running time, and where the sparks' clock started
    private var clock = 0.0, spin: Float = 0, travel: Float = 0, dt: Float = 1 / 60
    private var flow: Float = 0                    // eases to 0 on pause, so motion winds down
    private var beat: Float = 0, kick: Float = 0, snare: Float = 0, hat: Float = 0, build: Float = 0, intensity: Float = 0.6
    private var swell: Float = 0                   // the beat as the glow outside the window follows it: slow to fall, so it never flickers
    private var sinceDrop: Float = 99
    private var dropSize: Float = 1                // below 1 for one set off by hand
    private var drop: Float { min(sinceDrop / 0.05, 1) * exp(-sinceDrop / 0.85) * dropSize }

    // Playing along
    /// How a click landed: just a click, against the beat, or on the golden note.
    enum Landing { case plain, perfect, great, miss, caught }
    private var beatPhase: Float = 0, beatSeen = -9.0, lastGood = -9.0, bias: Float = 0
    /// Seconds between beats, 0 while unsure.
    private(set) var beatLength: Float = 0
    /// A long run of clicks on the beat turns everything rainbow.
    var isFever = false
    private var feverUntil = 0.0, fever: Float = 0, isRainbow = false
    private var isHeld = false, charge: Float = 0
    private var star: (from: SIMD2<Float>, to: SIMD2<Float>, age: Float)?
    /// When this song's next drop is, if it's known from last time. In the same time as `sync`.
    var expected: Double?
    private var foil = 0, foilGoal = 0, foilShows: Float = 0, sweep: Float = 1, sweepsNext = false

    // The show: camera, turns on the beat, ripples, sparks
    private var hype: Float { [0, 0.55, 1][look.hype.rawValue] * calm }
    private var lean: Float = 0, leanSpeed: Float = 0, leanSide: Float = 1
    private var turns: Float = 0, sinceTurn: Float = 9, sinceKick: Float = 9
    private var songAge: Float = 99
    private let sparks: Sparks
    private var sparkTime: Float { Float(total - epoch) }
    private var ripples = [SIMD4<Float>](repeating: [0, 0, 99, 0], count: 4), nextRipple = 0   // x, y, age, strength
    private var pointer = SIMD2<Float>(150, 150), pointerGoal = SIMD2<Float>(150, 150), hover: Float = 0, isHovering = false
    private var streak: Float = 0

    // The themes to play with
    private let toys = Toys()
    private var fields: [Theme: Field] = [:], bits: Bits?
    private var hand = SIMD2<Float>(150, 120), handBefore = SIMD2<Float>(150, 120), handSpeed = SIMD2<Float>.zero, ghost: Float = 1, wasHovering = false
    private var taps: [SIMD2<Float>] = [], letGo: Float = 0
    private var gust = SIMD4<Float>.zero                   // since the fields last moved: kick, drop, let go, seconds
    private var loose: Float = 0, sinceStir: Float = 9
    /// The small previews on show. Set before each step, so the ones that just turned up have something to draw.
    var galleryThemes: [Theme] = []
    /// The brick wall is gone. Called on the drawing thread.
    var onWin: (() -> Void)? { get { toys.onWin } set { toys.onWin = newValue } }
    private var wide: Float = 0                    // room either side of the player in the widest window

    // Words
    private var verse: Verse?, oldVerse: Verse?, verseAge: Float = 9, oldAge: Float = 9
    private var song = 0.0

    init?(look: Look, resources: URL) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(maxCommandBufferCount: 4), let sparks = Sparks(device: device), let pieces = Pieces(device) else { return nil }
        let tiny = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg8Unorm, width: 1, height: 1, mipmapped: false)
        guard let empty = device.makeTexture(descriptor: tiny) else { return nil }
        empty.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: [UInt8](repeating: 0, count: 2), bytesPerRow: 2)
        self.device = device
        self.look = look
        self.sparks = sparks
        self.pieces = pieces
        self.empty = empty
        commands = queue
        do {
            func library(_ names: String...) throws -> MTLLibrary {
                let code = try names.map { try String(contentsOf: resources.appendingPathComponent("\($0).metal"), encoding: .utf8) }.joined(separator: "\n")
                return try device.makeLibrary(source: code, options: nil)
            }
            themes = try library("Themes", "Play")
            let finish = try library("Overlay", "Toys", "Finish")
            finishing = try Dictionary(uniqueKeysWithValues: ["gather", "blur", "trail", "finish", "wipe", "erase", "placeWords", "placeSparks", "placeSwarm", "overlayLight", "spill", "moveBits", "stir", "press", "even", "settleFlow", "comb", "mist"].map {
                ($0, try device.makeComputePipelineState(function: finish.makeFunction(name: $0)!))
            })
        } catch { log.error("drawing code failed: \(String(describing: error), privacy: .public)"); return nil }

        // Uneven spacing and widths, so Melt reads as liquid and not as an equaliser.
        let step = Float(Layout.width) / Float(Hearing.bandCount)
        for i in shapes.indices {
            let a = abs(sin(Float(i) * 12.9898) * 43758.547).truncatingRemainder(dividingBy: 1)
            let b = abs(sin(Float(i) * 78.233) * 12543.123).truncatingRemainder(dividingBy: 1)
            shapes[i] = [step * (Float(i) + 0.5) + (a - 0.5) * 5, 5.5 + b * 3.5, 0, 0]
        }
        guard pipeline(look.theme, samples: 4, direct: false, wait: true) != nil else { return nil }
    }

    // MARK: Changes

    func show(_ picture: Picture) {
        if progress < 1 { waiting = picture; return }
        next = picture
        progress = 0
        songAge = 0
        // A new song is a good moment to wind long-running clocks back: nobody can see them jump.
        if total - epoch > 1200 { epoch = total; sparks.clear() }
        if clock > 1200 { clock = 0 }
        sparks.colours = picture.cover.palette.party
        isRainbow = false
        if current != nil, hype > 0 {
            ripple(at: [150, 150], strength: 1)
            sparks.amount = hype
            sparks.burst(.streak, at: [150, 150], count: 50, speed: 180...620, size: 1.6...3, lasts: 0.5...1.0, white: 0.3, now: sparkTime)
            sparks.burst(.paper, at: [150, 150], count: 36, speed: 120...460, size: 2.6...4.6, lasts: 1.2...2.2, gravity: 260, now: sparkTime)
        }
    }

    /// Same cover, decoded again at another size.
    func replace(_ picture: Picture) {
        if progress >= 1 { current = picture } else if waiting != nil { waiting = picture } else { next = picture }
    }

    func say(_ words: Verse?) {
        guard verse != nil || words != nil else { return }
        if verse != nil { oldVerse = verse; oldAge = 0 }
        verse = words
        verseAge = 0
    }

    /// Keeps the words in step with Spotify, gliding over small differences.
    func sync(song position: Double) {
        let off = position - song
        song += abs(off) > 0.25 ? off : off * 0.2
    }

    /// The pointer, in player points. Nil once it's gone.
    func point(at p: SIMD2<Float>?) {
        isHovering = p != nil
        if let p { if hover < 0.02 { pointer = p }; pointerGoal = p }
    }

    /// A click on the picture. Quick clicks build on each other. `when` is the moment of the click itself.
    @discardableResult func tap(at p: SIMD2<Float>, when: Double = 0) -> Landing {
        if let star, simd_distance(place(of: star), p) < 42 {
            self.star = nil
            sparks.amount = max(calm, 0.3)
            let gold = SIMD3<Float>(1, 0.82, 0.32)
            ripple(at: p, strength: 1.5)
            for size in [60, 110, 170] as [Float] { sparks.add(.ring, at: p, moving: .zero, size: size, lasts: 0.4 + size / 400, colour: gold, now: sparkTime) }
            let before = sparks.colours
            sparks.colours = [gold, [1, 0.95, 0.7], [1, 0.66, 0.2]]
            sparks.burst(.glint, at: p, count: 26, speed: 60...420, size: 5...13, lasts: 0.5...1.1, now: sparkTime)
            sparks.burst(.streak, at: p, count: 46, speed: 180...640, size: 1.6...3, lasts: 0.4...0.9, now: sparkTime)
            sparks.colours = before
            return .caught
        }
        taps.append(p)
        let landing = judge(when)
        let isGood = landing == .perfect || landing == .great
        streak = min(streak + 1, 14)
        ripple(at: p, strength: 0.7 + 0.05 * streak)
        sparks.amount = max(calm, 0.3)
        let much = 1 + streak * 0.35
        sparks.burst(kind(of: look.theme), at: p, count: 9 * much, speed: 60...(200 + 25 * streak), size: 2...4.4, lasts: 0.5...1.1, gravity: 180, white: 0.15, now: sparkTime)
        sparks.burst(.streak, at: p, count: 8 * much, speed: 120...(320 + 30 * streak), size: 1.4...2.4, lasts: 0.3...0.6, white: 0.4, now: sparkTime)
        sparks.add(.ring, at: p, moving: .zero, size: 30 + 6 * streak, lasts: 0.5, colour: glowA, now: sparkTime)
        if isGood {                                        // on the beat: a second, bigger answer
            sparks.add(.ring, at: p, moving: .zero, size: landing == .perfect ? 120 : 80, lasts: 0.55, colour: simd_mix(glowB, SIMD3(repeating: 1), SIMD3(repeating: 0.4)), now: sparkTime)
            sparks.burst(.glint, at: p, count: landing == .perfect ? 7 : 3, speed: 40...240, size: 4...10, lasts: 0.3...0.7, now: sparkTime)
            kick = max(kick, 0.9 * calm)
            if fever > 0.5, landing == .perfect { sparks.cannons(9, wide: wide, now: sparkTime) }
        }
        return landing
    }

    /// Compares a click with the beat. Everyone taps a little early or late, so it learns by how much.
    private func judge(_ when: Double) -> Landing {
        guard isPlaying, beatLength > 0, when - beatSeen < 0.6, when > beatSeen - 0.6 else { return .plain }
        var off = beatPhase + Float(when - beatSeen) / beatLength
        off -= off.rounded()                               // -0.5...0.5 of a beat, below zero is early
        // Fast songs are often heard at half speed, so between slow beats is on the beat too, if it's close.
        let isBetween = beatLength > 0.6 && abs(off) > 0.25
        if isBetween { off -= off > 0 ? 0.5 : -0.5 }
        let raw = off * beatLength, late = raw - bias, isAgain = when - lastGood < Double(beatLength) * (beatLength > 0.6 ? 0.35 : 0.6)
        if abs(late) < (isBetween ? 0.07 : 0.095), !isAgain {
            bias = min(max(bias + (raw - bias) * 0.15, -0.08), 0.08)
            lastGood = when
            return abs(late) < 0.045 ? .perfect : .great
        }
        return !isBetween && abs(off) > 0.38 ? .plain : .miss            // halfway between two beats is fair, it just doesn't count
    }

    /// Held down: pulls everything in towards the pointer, more the longer it lasts.
    func hold(at p: SIMD2<Float>) { isHeld = true; pointer = p; pointerGoal = p; charge = max(charge, 0.02) }
    /// Lets go of what was gathered.
    func release() {
        guard isHeld else { return }
        isHeld = false
        let power = charge, p = pointer, now = sparkTime
        letGo = power
        guard power > 0.12 else { return }
        sparks.amount = max(hype, 0.4 * calm)
        ripple(at: p, strength: 0.8 + 1.4 * power)
        sparks.burst(.streak, at: p, count: 30 + 110 * power, speed: 180...(420 + 560 * power), size: 1.6...3.6, lasts: 0.4...1.2, drag: 2.2, white: 0.35, now: now)
        sparks.burst(kind(of: look.theme), at: p, count: 16 + 60 * power, speed: 90...(240 + 380 * power), size: 2.2...6, lasts: 0.8...1.8, gravity: 150, now: now)
        for i in 0..<Int(1 + 3 * power) { sparks.add(.ring, at: p, moving: .zero, size: 90 + 80 * Float(i), lasts: 0.5 + 0.16 * Float(i), colour: i % 2 == 0 ? glowA : glowB, now: now) }
        if power > 0.55 { sinceDrop = 0; dropSize = power * 0.85 }
        if power > 0.97 { sparks.cannons(60, wide: wide, now: now) }
    }

    /// Something good happened: paper, and a few seconds of rainbow.
    func celebrate(_ seconds: Double) {
        guard hype > 0 else { return }
        feverUntil = total + seconds
        sparks.amount = hype
        sparks.cannons(60, wide: wide, now: sparkTime)
        ripple(at: [150, 160], strength: 1.1)
    }
    /// Prints the cover on foil. `isNew` sweeps it on.
    func setFoil(_ kind: Int, isNew: Bool) {
        foilGoal = kind
        sweepsNext = isNew
    }

    /// Sends the golden note across. It drifts in from one side and out of the other.
    func sendStar() {
        guard star == nil, hype > 0 else { return }
        let way: Float = sparks.random() < 0.5 ? -1 : 1, y = sparks.random(70...215)
        star = ([150 - way * (215 + wide), y], [150 + way * (215 + wide), sparks.random(70...215)], 0)
    }
    private static let starLasts: Float = 6
    private func place(of star: (from: SIMD2<Float>, to: SIMD2<Float>, age: Float)) -> SIMD2<Float> {
        let part = star.age / Self.starLasts
        return simd_mix(star.from, star.to, SIMD2(repeating: part)) + SIMD2<Float>(0, 24 * sin(part * 12))
    }
    private func moveStar() {
        guard var now = star else { return }
        now.age += dt
        star = now.age < Self.starLasts ? now : nil
        let p = place(of: now), gold = SIMD3<Float>(1, 0.80, 0.30), pulse = 1 + 0.18 * sin(now.age * 9)
        sparks.add(.glint, at: p, moving: .zero, size: 34 * pulse, lasts: 0.09, colour: gold, now: sparkTime)
        sparks.add(.soft, at: p, moving: .zero, size: 13 * pulse, lasts: 0.09, colour: [1, 0.93, 0.62], now: sparkTime)
        sparks.amount = 1
        let before = sparks.colours
        sparks.colours = [gold, [1, 0.93, 0.62]]
        sparks.burst(.soft, at: p, count: 60 * dt, speed: 6...34, size: 1.4...3.4, lasts: 0.5...1.1, gravity: 26, now: sparkTime)
        if sparks.random() < dt * 2.4 { sparks.add(.ring, at: p, moving: .zero, size: 40, lasts: 0.6, colour: gold * 0.7, now: sparkTime) }
        sparks.colours = before
    }

    private func ripple(at p: SIMD2<Float>, strength: Float) {
        ripples[nextRipple] = [p.x, p.y, 0, strength]
        nextRipple = (nextRipple + 1) % ripples.count
    }

    /// The light outside the window is on the move quickly, or there's something to catch out there.
    var isWild: Bool { drop > 0.03 || fever > 0.3 || star != nil || charge > 0.02 }
    /// Nothing is moving and nothing will until something changes.
    var isIdle: Bool {
        !isPlaying && progress >= 1 && reveal >= 1 && flow < 0.002 && verseAge > 1 && oldVerse == nil && (levels.max() ?? 0) < 0.002 && beat < 0.01
            && simd_length(look.background(for: look.theme, palette) - background) < 0.002
            && abs(pop - popGoal) < 0.01 && sparks.until < sparkTime && isPointerAtRest && abs(lean) < 0.0005
            && !ripples.contains { $0.z < 1.6 && $0.w > 0 } && star == nil && charge < 0.01 && fever < 0.01 && sweep >= 1 && foil == foilGoal && abs(foilShows - (foil > 0 ? 1 : 0)) < 0.01
            && toys.isResting(look.theme) && sinceStir > (Self.stirred.contains(look.theme) ? look.theme == .rain ? 8.5 : 4 : 0)
    }
    private var isPointerAtRest: Bool { isHovering ? hover > 0.99 && simd_distance(pointer, pointerGoal) < 0.2 : hover < 0.01 }
    private var popGoal: Float { look.popsOut && current?.cutout != nil ? 1 : 0 }

    // MARK: Motion

    func step(_ elapsed: Float, hearing: Hearing?, at now: Double = 0) {
        dt = min(elapsed, 0.05)
        total += Double(elapsed)
        if isPlaying { song += Double(elapsed) }
        func ease(_ v: inout Float, _ to: Float, _ time: Float) { v += (to - v) * (1 - exp(-dt / time)) }
        let strength = Float(look.strength) * 2 * calm, smooth = Float(look.smoothness)
        let attack = 0.02 + 0.10 * smooth * smooth, release = 0.10 + 1.2 * smooth * smooth

        kick *= exp(-dt / 0.13); snare *= exp(-dt / 0.12); hat *= exp(-dt / 0.06); beat *= exp(-dt / 0.17)
        sinceDrop += dt; sinceTurn += dt; sinceKick += dt; songAge += dt
        if isPlaying, let h = hearing {
            let force = min(strength, 1.3)
            kick = max(kick, h.kick * force); snare = max(snare, h.snare * force); hat = max(hat, h.hat * force)
            beat = max(beat, max(h.pulse * 0.85, h.kick) * min(force, 1))
            if h.kick > 0 { sinceKick = 0 }
            if h.tempo > 0 { beatPhase = h.phase; beatLength = 60 / h.tempo; beatSeen = now } else if now - beatSeen > 4 { beatLength = 0 }
            if h.dropped { sinceDrop = 0; dropSize = 1; log.notice("drop"); onDrop?() }
            // A drop remembered from last time casts its shadow ahead.
            let left = Float((expected ?? -1) - song), foreseen = left > 0 && left < 6 ? pow(1 - left / 6, 1.4) * 0.85 : 0
            ease(&build, max(h.build, foreseen) * calm, 0.2)
            ease(&intensity, h.intensity, 0.5)
            if h.kick > 0.5 || h.dropped || sinceTurn > 2.2, sinceTurn > 0.46 { turns = (turns + 1).truncatingRemainder(dividingBy: 720); sinceTurn = 0 }
            throwSparks(h)
        } else {
            ease(&build, 0, 0.3)
            ease(&intensity, 0.6, 0.5)
            if isPlaying, sinceTurn > 1.6 { turns = (turns + 1).truncatingRemainder(dividingBy: 720); sinceTurn = 0 }
        }

        ease(&swell, beat, beat > swell ? 0.05 : 0.38)

        // The camera leans on snares, alternately left and right, and springs back.
        leanSpeed += (-lean * 190 - leanSpeed * 13) * dt
        lean += leanSpeed * dt
        for i in ripples.indices { ripples[i].z += dt }
        ease(&hover, isHovering ? 1 : 0, isHovering ? 0.12 : 0.3)
        pointer += (pointerGoal - pointer) * (1 - exp(-dt / 0.06))
        streak = max(streak - dt * 2.2, 0)
        if isHeld {
            charge = min(charge + dt / 1.5, 1)
            sparks.amount = max(hype, 0.4 * calm)
            sparks.gather((30 + 130 * charge) * dt, to: pointer, wide: wide, now: sparkTime)
        } else { charge = max(charge - dt / 0.10, 0) }
        moveStar()

        // Rare covers: the old foil goes with the old cover, a new one sweeps on.
        if foil != foilGoal { ease(&foilShows, 0, 0.12); if foilShows < 0.04 { foil = foilGoal; sweep = sweepsNext ? 0 : 1; if sweepsNext { foilShows = 1 } } }
        else { ease(&foilShows, foil > 0 ? 1 : 0, 0.4) }
        if sweep < 1 { sweep = min(sweep + dt / 1.1, 1) }

        // Quiet passages move less, a full chorus moves more, and a drop throws everything.
        let size = strength * (0.62 + 0.48 * intensity), surge = drop * 0.5 * calm
        for i in levels.indices {
            let p = Float(i), t = Float(clock)
            var goal: Float = 0
            if isPlaying, let h = hearing { goal = (0.08 + 0.92 * h.bands[order[i]]) * size + build * 0.14 * abs(sin(t * 23 + p * 1.7)) }
            // No sound to follow: a slow drift that doesn't pretend to be on the beat.
            else if isPlaying { goal = strength * (0.36 + 0.2 * sin(t * (0.5 + 0.07 * p) + p * 2.1) + 0.14 * sin(t * 0.9 + p * 4.7)) }
            goal = min(goal + surge, 1.2)
            ease(&levels[i], goal, goal > levels[i] ? attack : release)
            shapes[i].z = levels[i]
            shapes[order[i]].w = levels[i]
        }

        ease(&flow, isPlaying ? 1 : 0, 0.5)
        let pace = dt * flow * calm * Float(look.speed) * 2
        clock += Double(pace)
        spin = (spin + pace * 1.9 * (1 + 2.5 * drop + 0.8 * build)).truncatingRemainder(dividingBy: 2 * .pi * 64)   // whole turns, so no jump
        travel += pace * (0.35 + 1.1 * average(0..<14)) * (1 + 3.5 * drop + 1.2 * build)

        play(hearing)

        // Colours glide to wherever the cover, theme and settings put them.
        let glide = 1 - exp(-dt / 0.28)
        background += (look.background(for: look.theme, palette) - background) * glide
        ease(&fever, isFever || total < feverUntil ? 1 : 0, 0.35)
        let turn = Float((total * 0.22).truncatingRemainder(dividingBy: 1)), much = SIMD3<Float>(repeating: fever * 0.85)
        glowA += (simd_mix(palette.glowA, Self.rainbow(turn), much) - glowA) * glide
        glowB += (simd_mix(palette.glowB, Self.rainbow(turn + 0.35), much) - glowB) * glide
        if (fever > 0.3) != isRainbow { isRainbow.toggle(); sparks.colours = isRainbow ? (0..<8).map { Self.rainbow(Float($0) / 8) } : palette.party }
        lift += (palette.lift - lift) * glide
        ease(&pop, next == nil ? popGoal : 0, next == nil ? 0.35 : 0.12)

        // Words
        verseAge += dt; oldAge += dt
        if oldAge > 0.9 { oldVerse = nil }
        if let verse {
            for i in verse.step(song: Float(song), dt: dt) where hype > 0 && isPlaying && Float(song) - verse.starts[i] < 0.15 {
                let isLoud = verse.line.kind == .chorus || verse.line.kind == .count, at = verse.spots[i]
                sparks.amount = hype
                if i == 0, verse.line.startsChorus { sparks.cannons(34, wide: wide, now: sparkTime); ripple(at: [150, 170], strength: 0.8) }
                sparks.burst(kind(of: look.theme), at: at, count: isLoud ? 7 : 2.5, speed: 70...(isLoud ? 260 : 150), size: 1.6...3.2, lasts: 0.4...0.9, gravity: 90, now: sparkTime)
                if isLoud || verse.line.kind == .wait { sparks.add(.ring, at: at, moving: .zero, size: 46, lasts: 0.45, colour: glowA * 0.7, now: sparkTime) }
            }
        }

        if reveal < 1 { reveal = min(1, reveal + dt / 0.75); if reveal == 1 { leaving = nil } }
        if progress < 1 {
            progress = min(1, progress + dt / 1.3)
            if progress == 1 {
                current = next; next = nil
                if let picture = waiting { waiting = nil; show(picture) }
            }
        }
    }

    private static let stirred: Set<Theme> = [.scatter, .fluid, .fur, .rain]
    /// The themes on show that have moving parts.
    private var playing: Set<Theme> {
        if galleryThemes.isEmpty, leaving == nil { return look.theme.hint == nil ? [] : [look.theme] }      // nearly always
        var all = Set(galleryThemes)
        all.insert(look.theme)
        if let leaving { all.insert(leaving) }
        return all.filter { $0.hint != nil }
    }
    /// Moves the themes you can play with. With nobody there, a made-up hand dances over them in time.
    private func play(_ h: Hearing?) {
        let themes = playing
        defer { taps = []; letGo = 0 }
        guard !themes.isEmpty else { return toys.step([], main: look.theme, moment()) }
        handBefore = hand
        ghost = isHovering || isHeld ? 0 : min(ghost + dt / 0.9, 1)
        let t = Float(clock), wander = SIMD2<Float>(150 + 104 * sin(t * 1.15) + 26 * sin(t * 2.9 + 1), 150 + 84 * sin(t * 1.63 + 1.1) + 30 * cos(t * 3.4))
        if ghost == 0 {
            hand = pointer
            if !wasHovering { handBefore = hand }          // arriving isn't a swipe across the picture
        } else if isPlaying { hand += (wander - hand) * (1 - exp(-dt / 0.09)) * ghost }
        wasHovering = ghost == 0
        handSpeed = (hand - handBefore) / max(dt, 0.004)
        let fast = simd_length(handSpeed)
        if fast > 2600 { handSpeed *= 2600 / fast }
        toys.step(themes, main: look.theme, moment(h))

        let hit = (h?.kick ?? 0) > 0.3 && isPlaying ? (h?.kick ?? 0) * max(hype, 0.4 * calm) : 0
        gust = [max(gust.x, hit), isPlaying && h?.dropped == true ? calm : gust.y, max(gust.z, letGo), gust.w + dt]
        loose = max(loose - dt / 1.3, 0)
        if h?.dropped == true, isPlaying { loose = 1 }
        if letGo > 0.15 { loose = max(loose, letGo) }
        sinceStir = isPlaying || isHeld || (isHovering && fast > 8) || ripples.contains { $0.z < 1.2 && $0.w > 0 } ? 0 : sinceStir + dt
    }
    private func moment(_ h: Hearing? = nil) -> Play {
        let heard = isPlaying ? h : nil, much = max(hype, 0.4 * calm)
        return Play(dt: dt, time: Float(clock), hand: hand, before: handBefore, speed: handSpeed, touch: ghost == 0 ? 1 : 0, grip: ghost == 0 ? 1 : isPlaying ? 0.7 * ghost * much : 0,
                    charge: isHeld ? charge : 0, released: letGo, taps: taps, kick: (heard?.kick ?? 0) > 0.3 ? heard!.kick : 0, snare: (heard?.snare ?? 0) > 0.3 ? heard!.snare : 0,
                    isDrop: heard?.dropped ?? false, isTurn: sinceTurn == 0, beat: beat * flow, energy: intensity, bands: shapes.map(\.w), isPlaying: isPlaying, calm: much, floor: playFloor,
                    sparks: sparks, now: sparkTime, glow: glowA)
    }
    private var playFloor: Float { look.showsText ? 350 : 384 }

    /// Moves the parts that live on the GPU, once a frame however many windows are open.
    private func simulate(_ encoder: MTLComputeCommandEncoder) {
        let themes = playing.intersection(Self.stirred)
        for old in fields.keys where !themes.contains(old) { fields[old] = nil }
        if !themes.contains(.scatter) { bits = nil }
        guard gust.w > 0, !themes.isEmpty else { return }
        let ease = progress * progress * (3 - 2 * progress), held = isHeld ? max(charge, 0.02) : 0, grip: Float = ghost == 0 ? 1 : isPlaying ? 0.7 * ghost * max(hype, 0.4 * calm) : 0
        for theme in themes {
            var s = Stir(hand: SIMD4(lowHalf: hand, highHalf: handBefore), push: [handSpeed.x, handSpeed.y, grip, held], clock: [min(gust.w, 0.05), Float(clock), beat, gust.x],
                         mood: [gust.y, gust.z > 0.15 ? gust.z : 0, max(hype, 0.4 * calm), Float(Bits.side)], sound: [average(0..<4) * flow, average(5..<9) * flow, average(10..<14) * flow, next == nil ? 0 : ease],
                         ripples: (ripples[0], ripples[1], ripples[2], ripples[3]), tintA: SIMD4(glowA, 1), tintB: SIMD4(glowB, 1), more: [loose, 0, 0, 0])
            if theme == .scatter {
                if bits == nil { bits = Bits(device) }
                guard let own = bits else { continue }
                s.more.y = own.isFresh ? 1 : 0
                bits?.isFresh = false
                fill(encoder, own.bins, Pieces.swarmBinCount)
                encoder.setBuffer(own.bits, offset: 0, index: 0)
                encoder.setBuffer(own.specks, offset: 0, index: 2)
                encoder.setBytes(&s, length: MemoryLayout<Stir>.stride, index: 3)
                spread(encoder, "moveBits", Bits.side * Bits.side)
                continue
            }
            if fields[theme] == nil { fields[theme] = Field(theme, device) }
            guard var field = fields[theme] else { continue }
            s.more.y = field.isFresh ? 1 : 0
            field.isFresh = false
            encoder.setBytes(&s, length: MemoryLayout<Stir>.stride, index: 3)
            func run(_ name: String, _ inputs: [MTLTexture], _ outputs: [MTLTexture]) {
                encoder.setComputePipelineState(finishing[name]!)
                for (i, t) in inputs.enumerated() { encoder.setTexture(t, index: i) }
                for (i, t) in outputs.enumerated() { encoder.setTexture(t, index: 2 + i) }
                encoder.dispatchThreads(MTLSize(width: Field.size.0, height: Field.size.1, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            }
            func swap(_ i: Int) { field.pairs[i] = (field.pairs[i].1, field.pairs[i].0) }
            if theme == .fluid {
                run("stir", [field.pairs[0].0, field.pairs[1].0], [field.pairs[0].1, field.pairs[1].1]); swap(0); swap(1)
                run("press", [field.pairs[0].0, field.pairs[2].0], [field.pairs[2].1]); swap(2)
                for _ in 0..<14 { run("even", [field.pairs[2].0], [field.pairs[2].1]); swap(2) }
                run("settleFlow", [field.pairs[0].0, field.pairs[2].0], [field.pairs[0].1]); swap(0)
            } else { run(theme == .fur ? "comb" : "mist", [field.pairs[0].0], [field.pairs[0].1]); swap(0) }
            fields[theme] = field
        }
        gust = .zero
    }

    private static func rainbow(_ h: Float) -> SIMD3<Float> { SIMD3(0.5 + 0.5 * cos(2 * .pi * h), 0.5 + 0.5 * cos(2 * .pi * (h + 0.33)), 0.5 + 0.5 * cos(2 * .pi * (h + 0.67))) }
    private func average(_ range: Range<Int>) -> Float { range.reduce(0) { $0 + shapes[$1].w } / Float(range.count) }

    /// What each theme's sparks are made of.
    private func kind(of theme: Theme) -> Spark.Kind {
        switch theme {
        case .melt, .water, .lava, .chrome, .jelly, .marbles, .rain: return .bubble
        case .pixels, .city, .flip, .cube, .glitch, .scatter, .bricks: return .square
        case .shatter, .slice: return .shard
        case .ink, .fluid, .torch, .fur: return .soft
        case .kaleido, .planet: return .glint
        case .comic, .rave: return .paper
        case .record, .infinity, .swarm, .warp, .neon, .hole, .strings, .plasma: return .streak
        }
    }

    private func throwSparks(_ h: Hearing) {
        guard hype > 0 else { return }
        sparks.amount = hype
        let now = sparkTime, theme = look.theme, middle = SIMD2<Float>(150, 160), side = 150 + wide
        if h.dropped {
            sparks.cannons(75, wide: wide, now: now)
            sparks.burst(.streak, at: middle, count: 110, speed: 260...900, size: 1.6...3.4, lasts: 0.5...1.2, drag: 2.4, white: 0.35, now: now)
            sparks.burst(kind(of: theme), at: middle, count: 60, speed: 100...520, size: 2.4...6, lasts: 0.8...1.8, gravity: 140, now: now)
            for i in 0..<3 { sparks.add(.ring, at: middle, moving: .zero, size: 130 + 70 * Float(i), lasts: 0.55 + 0.18 * Float(i), colour: i == 1 ? glowB : glowA, now: now) }
            ripple(at: middle, strength: 1.7)
            leanSpeed += leanSide * 1.6 * hype
            return
        }
        if fever > 0.5, h.kick > 0.6 {                     // fever throws paper on every kick
            let from = SIMD2<Float>(150 + sparks.random(-1...1) * side, 300)
            sparks.burst(.paper, at: from, count: 8, speed: 160...480, size: 2.4...4.6, lasts: 1.0...2.0, gravity: 300, towards: (-1.5708, 1.2), now: now)
            for _ in 0..<3 { sparks.add(.glint, at: [150 + sparks.random(-1...1) * side, sparks.random(10...290)], moving: .zero, size: sparks.random(6...15), lasts: 0.35, colour: sparks.colour, now: now) }
        }
        if h.kick > 0.6 {
            // Each kick knocks something loose from where the theme moves most.
            switch theme {
            case .melt, .water, .pixels, .glitch, .swarm, .flip:
                for _ in 0..<2 { sparks.burst(kind(of: theme), at: [150 + sparks.random(-1...1) * side, 296], count: 2.2, speed: 50...190, size: 1.6...3.4, lasts: 0.6...1.2, gravity: 160, towards: (-1.5708, 1.8), now: now) }
            case .record: sparks.burst(.streak, at: [150, 190], count: 9, speed: 90...260, size: 1.4...2.2, lasts: 0.3...0.7, from: 118, now: now)
            case .planet, .lava, .chrome, .ink: sparks.burst(kind(of: theme), at: [150, 170], count: 6, speed: 40...150, size: 1.8...3.6, lasts: 0.8...1.6, from: 70, now: now)
            default: sparks.burst(kind(of: theme), at: middle, count: 7, speed: 130...380, size: 1.4...2.8, lasts: 0.4...0.9, now: now)
            }
        }
        if h.snare > 0.6 {
            leanSide = -leanSide
            leanSpeed += leanSide * 0.42 * hype * h.snare
            for _ in 0..<5 { sparks.burst(.streak, at: [150 + leanSide * side, sparks.random(20...280)], count: 1.6, speed: 160...460, size: 1.3...2.2, lasts: 0.3...0.6, towards: (leanSide > 0 ? Float.pi : 0, 0.5), white: 0.4, now: now) }
        }
        if h.hat > 0.5 { sparks.add(.glint, at: [150 + sparks.random(-0.95...0.95) * side, sparks.random(14...270)], moving: .zero, size: sparks.random(5...12) * hype, lasts: 0.28, colour: simd_mix(sparks.colour, SIMD3(repeating: 1), SIMD3(repeating: 0.5)), now: now) }
        if build > 0.15 { sparks.gather(build * 95 * dt, to: middle, wide: wide, now: now) }
    }

    // MARK: Drawing

    /// Where player points land on a picture of this size.
    static func fit(_ size: SIMD2<Float>, shape: Shape, text: Bool) -> (points: Float, crop: SIMD2<Float>) {
        let tall = shape == .square ? Float(Layout.width) : Float(Layout.height(text: text))
        let points = min(size.x / Float(Layout.width), size.y / tall)          // fit the player in, then let the scene run on past its sides
        return (points, [(Float(Layout.width) - size.x / points) / 2, shape == .square ? 48 : 0])
    }

    /// The full picture: theme, glow, trails, sparks, lyrics.
    func draw(into out: MTLTexture, canvas: Canvas, shape: Shape, buffer: MTLCommandBuffer) {
        let outSize = SIMD2(Float(out.width), Float(out.height)), size = SIMD2(Float(canvas.width), Float(canvas.height))
        let hasText = shape == .player && look.showsText
        let since = Float(min(max(total - canvas.drawnAt, 0.001), 0.1))
        canvas.drawnAt = total
        let (points, crop) = Self.fit(size, shape: shape, text: hasText), side = max(-crop.x, 0)
        wide = shape == .square ? 0 : side
        let view = SIMD4(points, crop.x, crop.y, 0), area = SIMD4(0, 0, size.x, size.y)
        let outPoints = points * outSize.x / size.x
        // A theme seen for the first time takes a moment to load. The old one carries on until then.
        let samples = points < 1.25 ? 4 : 1
        let isReady = leaving == nil || pipeline(look.theme, samples: Self.samples(look.theme, samples, false), direct: false, wait: false) != nil
        if !isReady { reveal = 0 }
        let shown = leaving == nil ? 1 : reveal * reveal * (3 - 2 * reveal)

        guard let encoder = buffer.makeComputeCommandEncoder() else { return }
        defer { encoder.endEncoding() }

        // 1. The theme
        simulate(encoder)
        if look.theme == .swarm || leaving == .swarm { placeSwarm(encoder, side: points < 1.25 ? 72 : Pieces.swarmSide) }
        encoder.setTexture(current?.texture, index: 0)
        encoder.setTexture(next?.texture, index: 1)
        encoder.setTexture(canvas.scene, index: 2)
        encoder.setTexture(canvas.light, index: 3)
        encoder.setBytes(shapes, length: MemoryLayout<SIMD4<Float>>.stride * shapes.count, index: 1)
        if let leaving { paint(leaving, background, view, area, reveal: 1, wide: side, samples: samples, direct: false, encoder) }
        if isReady { paint(look.theme, background, view, area, reveal: shown, wide: side, samples: samples, direct: false, encoder) }

        // 2. Words and sparks: where each piece is, and what it gives off
        let hasSparks = sparks.until > sparkTime, hasWords = shape != .square && (verse != nil || oldVerse != nil), hasPieces = hasSparks || hasWords
        let base = overlay(size: outSize, points: outPoints, crop: crop, hasText: hasText)
        var overlays = [oldVerse, verse].map { words in words.map { overlay(base, for: $0) } ?? base }
        if hasPieces {
            fill(encoder, pieces.bins, Pieces.binCount)
            var used = 0
            encoder.setBuffer(pieces.pieces, offset: 0, index: 2)
            if hasSparks {
                var o = base
                encoder.setBuffer(sparks.buffer, offset: 0, index: 0)
                encoder.setBytes(&o, length: MemoryLayout<OverlayUniforms>.stride, index: 3)
                spread(encoder, "placeSparks", Sparks.limit)
                used = Sparks.limit
            }
            if hasWords {
                if let oldVerse { place(oldVerse, &overlays[0], from: 0, &used, encoder) }
                if let verse { place(verse, &overlays[1], from: 2, &used, encoder) }
            }
            encoder.setBytes(&overlays, length: MemoryLayout<OverlayUniforms>.stride * 2, index: 0)
            encoder.setTexture(canvas.light, index: 2)
            setWords(encoder)
            encoder.setTexture(canvas.extra, index: 7)
            encoder.setComputePipelineState(finishing["overlayLight"]!)
            encoder.dispatchThreads(MTLSize(width: canvas.extra.width, height: canvas.extra.height, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        }
        let extra = hasPieces ? canvas.extra : empty        // a black dot when there's nothing

        // 3. Glow, trails and the lens
        let after = Afterglow.of(look.theme), glow = Float(look.glow) * 2, keep = canvas.isFresh ? 0 : exp(-since / after.fade)
        canvas.isFresh = false
        let pale: Float = look.isLight(for: look.theme, palette) ? 1 : 0, tension = max(build * hype, charge * 0.62 * max(calm, 0.3))
        var f = FinishUniforms(out: [outPoints, crop.x, crop.y, hasText ? 1 : 0],
                               glow: [after.bloom * glow, max(after.trail, hype * 0.3) * glow, keep, pale],
                               drift: [after.zoom * since * (0.4 + beat + 2 * drop), after.rise * since * points / size.y, after.swirl * since * points / size.y, Float(clock)],
                               tone: [Float(look.color) * 2, 1 - flow, outPoints < 1.6 && outSize == size ? 0.45 : 0, hasPieces ? 1 : 0], tint: SIMD4(glowA, kick),
                               mood: [hype * (0.35 * kick + 1.3 * drop) + charge * 0.5 * calm, tension, hype * drop, hype * (0.16 * intensity * beat + 0.5 * drop)],
                               foil: [Float(foil), foilShows, sweep, Float(total.truncatingRemainder(dividingBy: 600))],
                               hand: [hover * (pointer.x - 150) / 150 + 0.25 * sin(Float(total.truncatingRemainder(dividingBy: 1000)) * 0.6), hover * (pointer.y - 150) / 150, fever * max(hype, 0.4), 0])
        func run(_ name: String, _ textures: [MTLTexture], _ target: MTLTexture) {
            encoder.setComputePipelineState(finishing[name]!)
            for (i, t) in textures.enumerated() { encoder.setTexture(t, index: i) }
            encoder.setTexture(target, index: 7)
            encoder.setBytes(&f, length: MemoryLayout<FinishUniforms>.stride, index: 0)
            encoder.dispatchThreads(MTLSize(width: target.width, height: target.height, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        }
        run("gather", [canvas.light, extra], canvas.bloom)
        let reach = max(points * 6.5 / 4 * 0.5, 0.6)       // the blur is the same size on the player at any window size
        for way in [SIMD2<Float>(reach, 0), SIMD2<Float>(0, reach)] {
            var step = way / SIMD2(Float(canvas.bloom.width), Float(canvas.bloom.height))
            encoder.setBytes(&step, length: 8, index: 1)
            way.x > 0 ? run("blur", [canvas.bloom], canvas.bloomNext) : run("blur", [canvas.bloomNext], canvas.bloom)
        }
        run("trail", [canvas.trail, canvas.light, extra], canvas.trailNext)
        swap(&canvas.trail, &canvas.trailNext)
        encoder.setBuffer(pieces.bins, offset: 0, index: 1)
        encoder.setBuffer(pieces.pieces, offset: 0, index: 2)
        encoder.setBytes(&overlays, length: MemoryLayout<OverlayUniforms>.stride * 2, index: 3)
        setWords(encoder)
        run("finish", [canvas.scene, canvas.bloom, canvas.trail], out)
    }

    /// How far the light can reach past the player, in points.
    static let reach: Float = 110

    /// What gets out past the window's edges: light, and the sparks that fly that far. `canvas` is the player's own.
    func drawSpill(into out: MTLTexture, canvas: Canvas, corner: Float, buffer: MTLCommandBuffer) {
        guard let encoder = buffer.makeComputeCommandEncoder() else { return }
        defer { encoder.endEncoding() }
        let card = SIMD2<Float>(Float(Layout.width), Float(Layout.height(text: look.showsText))), whole = card + 2 * Self.reach
        let points = Float(out.width) / whole.x, hasSparks = sparks.until > sparkTime
        var o = overlay(size: whole * points, points: points, crop: SIMD2(repeating: -Self.reach), hasText: false)
        o.style.w = hasSparks ? 1 : 0
        if hasSparks {
            fill(encoder, pieces.bins, Pieces.binCount)
            encoder.setBuffer(pieces.pieces, offset: 0, index: 2)
            encoder.setBuffer(sparks.buffer, offset: 0, index: 0)
            encoder.setBytes(&o, length: MemoryLayout<OverlayUniforms>.stride, index: 3)
            spread(encoder, "placeSparks", Sparks.limit)
        }
        var s = SpillUniforms(map: o.map, card: [card.x, card.y, corner / points, min(Float(look.glow) * 2, 1.5) * (1 - 0.5 * build)],
                              how: [swell * (0.5 + 0.7 * intensity) * flow, drop * calm, fever, Float(total.truncatingRemainder(dividingBy: 600))], tint: SIMD4(glowA, 0), tintB: SIMD4(glowB, 0))
        encoder.setComputePipelineState(finishing["spill"]!)
        encoder.setTexture(canvas.bloom, index: 0)
        encoder.setTexture(out, index: 7)
        encoder.setBuffer(pieces.bins, offset: 0, index: 1)
        encoder.setBuffer(pieces.pieces, offset: 0, index: 2)
        encoder.setBytes(&o, length: MemoryLayout<OverlayUniforms>.stride, index: 3)
        encoder.setBytes(&s, length: MemoryLayout<SpillUniforms>.stride, index: 4)
        encoder.dispatchThreads(MTLSize(width: out.width, height: out.height, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
    }

    private func setWords(_ encoder: MTLComputeCommandEncoder) {
        encoder.setTexture(oldVerse?.texture ?? empty, index: 5)
        encoder.setTexture(verse?.texture ?? empty, index: 6)
    }
    private func spread(_ encoder: MTLComputeCommandEncoder, _ name: String, _ count: Int) {
        let state = finishing[name]!
        encoder.setComputePipelineState(state)
        encoder.dispatchThreads(MTLSize(width: count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: state.threadExecutionWidth, height: 1, depth: 1))
    }
    /// Empties a grid.
    private func fill(_ encoder: MTLComputeCommandEncoder, _ bins: MTLBuffer, _ count: Int) {
        encoder.setBuffer(bins, offset: 0, index: 1)
        spread(encoder, "wipe", count)
    }

    private func overlay(size: SIMD2<Float>, points: Float, crop: SIMD2<Float>, hasText: Bool) -> OverlayUniforms {
        OverlayUniforms(map: SIMD4(lowHalf: crop, highHalf: size / points), clock: [Float(song), sparkTime, -1, 0], style: .zero,
                        beat: [beat, kick, snare, drop * calm], mood: [hype, calm, 0, 0], centre: [0, 0, 0, hasText ? 1 : 0],
                        tint: SIMD4(glowA, average(0..<14)), tintB: SIMD4(glowB, points))
    }
    private func overlay(_ base: OverlayUniforms, for words: Verse) -> OverlayUniforms {
        let theme = words.theme, kind = words.line.kind
        var o = base
        o.clock.z = words === verse ? -1 : oldAge
        // Coming words show faintly so the line can be read ahead, except where they fly in one by one.
        let ghost: Float = words.layout == .solo ? 0 : kind == .wait || hype == 0 ? 1 : kind == .title || kind == .chorus || kind == .count ? 0 : 0.8
        let copies = hype == 0 ? 1 : [.city: 6, .cube: 5, .comic: 3, .glitch: 3, .kaleido: 6][theme] ?? 1
        o.style = [Float(theme.rawValue), Float(words.layout.rawValue), ghost, Float(copies)]
        o.mood.z = words.turn; o.mood.w = words.radius
        o.centre = [words.centre.x, words.centre.y, words.tilt, kind == .chorus || kind == .title || kind == .count ? 1 : 0]
        return o
    }

    /// Shadows first, then the letters. `from` says which of the two lines it is.
    private func place(_ words: Verse, _ o: inout OverlayUniforms, from line: UInt32, _ used: inout Int, _ encoder: MTLComputeCommandEncoder) {
        let copies = Int(o.style.w)
        encoder.setBuffer(words.glyphs, offset: 0, index: 0)
        encoder.setBytes(&o, length: MemoryLayout<OverlayUniforms>.stride, index: 3)
        encoder.setBytes(words.starts, length: 4 * words.starts.count, index: 4)
        encoder.setBytes(shapes, length: MemoryLayout<SIMD4<Float>>.stride * shapes.count, index: 5)
        for (count, first, times) in [(words.shadows, 0, 1), (words.letters, words.shadows, copies)] where used + count * times <= Pieces.limit {
            var counts = SIMD4<UInt32>(UInt32(count), UInt32(first), UInt32(used), line)
            encoder.setBytes(&counts, length: 16, index: 6)
            spread(encoder, "placeWords", count * times)
            used += count * times
        }
    }

    private func placeSwarm(_ encoder: MTLComputeCommandEncoder, side: Int) {
        if specks == nil {
            specks = device.makeBuffer(length: Pieces.swarmSide * Pieces.swarmSide * 32, options: .storageModePrivate)
            speckBins = device.makeBuffer(length: Pieces.swarmBinCount * 4, options: .storageModePrivate)
        }
        guard let specks, let speckBins else { return }
        fill(encoder, speckBins, Pieces.swarmBinCount)
        let ease = progress * progress * (3 - 2 * progress)
        var o = overlay(size: [1, 1], points: 1, crop: .zero, hasText: false), w = SIMD4<Float>(Float(side), next == nil ? 0 : ease, lift, 0)
        o.clock.y = Float(clock)
        encoder.setBuffer(specks, offset: 0, index: 0)
        encoder.setBytes(&w, length: 16, index: 2)
        encoder.setBytes(&o, length: MemoryLayout<OverlayUniforms>.stride, index: 3)
        encoder.setBytes(shapes, length: MemoryLayout<SIMD4<Float>>.stride * shapes.count, index: 5)
        encoder.setTexture(current?.texture, index: 0)
        encoder.setTexture(next?.texture, index: 1)
        spread(encoder, "placeSwarm", side * side)
    }

    /// Zoom, lean and shake.
    private var camera: SIMD4<Float> {
        let shake = drop * hype * 5, t = Float(total.truncatingRemainder(dividingBy: 100))
        let strain = charge * charge * 1.6 * calm            // trembles as it's wound up
        return [1 + 0.02 * kick * hype + 0.06 * build * hype + 0.05 * drop * hype + 0.05 * charge * calm + abs(lean) * 0.5, lean, (shake + strain) * sin(t * 61), (shake + strain) * cos(t * 53)]
    }

    /// A page of themes at once, small, for the sidebar. `tiles` are in pixels.
    func drawGallery(into out: MTLTexture, tiles: [CGRect], themes shown: [Theme], corner: Float, buffer: MTLCommandBuffer) {
        guard let encoder = buffer.makeComputeCommandEncoder() else { return }
        simulate(encoder)
        if shown.contains(.swarm) { placeSwarm(encoder, side: 40) }
        // The system hands back old pictures to draw on, and the last page's previews would show between these.
        encoder.setComputePipelineState(finishing["erase"]!)
        encoder.setTexture(out, index: 0)
        encoder.dispatchThreads(MTLSize(width: out.width, height: out.height, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        encoder.setTexture(current?.texture, index: 0)
        encoder.setTexture(next?.texture, index: 1)
        encoder.setTexture(out, index: 2)
        encoder.setBytes(shapes, length: MemoryLayout<SIMD4<Float>>.stride * shapes.count, index: 1)
        for (tile, theme) in zip(tiles, shown) {
            let scale = Float(tile.width) / Float(Layout.width)      // shows the square that moves the most
            paint(theme, look.background(for: theme, palette), [scale, 0, 48, corner / scale],
                  [Float(tile.minX), Float(tile.minY), Float(tile.width), Float(tile.height)], reveal: 1, wide: 0, samples: 1, direct: true, encoder)
        }
        encoder.endEncoding()
    }

    private func paint(_ theme: Theme, _ background: SIMD3<Float>, _ view: SIMD4<Float>, _ area: SIMD4<Float>, reveal: Float, wide: Float,
                       samples: Int, direct: Bool, _ encoder: MTLComputeCommandEncoder) {
        guard let state = pipeline(theme, samples: Self.samples(theme, direct ? 1 : samples, direct), direct: direct, wait: !direct) else { return }
        encoder.setBuffer((theme == .scatter ? bits?.specks : specks) ?? sparks.buffer, offset: 0, index: 2)
        encoder.setBuffer((theme == .scatter ? bits?.bins : speckBins) ?? sparks.buffer, offset: 0, index: 3)
        let parts = toys.cells(theme), field = fields[theme]
        encoder.setBytes(parts, length: 16 * min(parts.count, 256), index: 4)
        encoder.setTexture(field?.pairs[0].0 ?? empty, index: 4)
        encoder.setTexture(field.flatMap { $0.pairs.count > 1 ? $0.pairs[1].0 : nil } ?? empty, index: 5)
        let ease = progress * progress * (3 - 2 * progress)
        var u = Uniforms(view: view, area: area, background: SIMD4(background, 1), glowA: SIMD4(glowA, reveal < 1 ? arrival(of: theme) : 0), glowB: SIMD4(glowB, 1),
                         clock: [Float(clock), spin, travel, beat],
                         sound: [average(0..<4), average(5..<9), average(10..<14), average(0..<14)],
                         hits: [kick, snare, hat, build],
                         change: [next == nil ? 0 : ease, reveal, Float(look.color) * 2, theme.isDark || theme == .comic || theme == .fur ? lift : 1],
                         extra: [drop * calm, sinceDrop, wide, pop],
                         camera: direct ? [1, 0, 0, 0] : camera, show: [turns, sinceTurn, hype, songAge], pointer: [pointer.x, pointer.y, direct ? 0 : charge > 0 ? -charge * max(calm, 0.3) : hover * calm, sinceKick],
                         ripples: (ripples[0], ripples[1], ripples[2], ripples[3]), play: [playFloor, 0, 0, 0])
        encoder.setComputePipelineState(state)
        encoder.setBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.dispatchThreads(MTLSize(width: Int(area.z), height: Int(area.w), depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
    }

    /// The sidebar closed. Its small previews needed Swarm's working space.
    func closeGallery() { if look.theme != .swarm, leaving != .swarm { specks = nil; speckBins = nil } }
    /// Gets a theme ready in the background, so switching to it on a drop doesn't stutter.
    func prepare(_ theme: Theme, samples: Int) {
        _ = pipeline(theme, samples: Self.samples(theme, samples, false), direct: false, wait: false)
    }
    /// Each theme arrives in its own way. The numbers match `arrived` in Themes.metal.
    private func arrival(of theme: Theme) -> Float {
        guard calm == 1, look.hype != .chill else { return 6 }
        switch theme {
        case .melt, .water, .ink, .lava, .chrome, .jelly, .fluid, .rain: return 1
        case .pixels, .glitch, .city, .flip, .cube, .swarm, .scatter, .bricks: return 2
        case .shatter, .comic, .warp, .slice, .plasma: return 3
        case .neon, .rave, .infinity, .strings: return 4
        case .record, .planet, .hole: return 5
        case .kaleido, .marbles, .torch, .fur: return 0
        }
    }
    /// Hard edges need smoothing at any size. Swarm smooths its own.
    private static func samples(_ theme: Theme, _ usual: Int, _ direct: Bool) -> Int {
        theme == .swarm || direct ? 1 : [.city, .cube].contains(theme) ? 4 : usual
    }

    /// Each theme is compiled on its own, the first time it's needed.
    func pipeline(_ theme: Theme, samples: Int, direct: Bool, wait: Bool) -> MTLComputePipelineState? {
        let key = Key(theme: theme, samples: samples, direct: direct)
        pipelineLock.lock()
        let ready = pipelines[key], isNew = ready == nil && (wait || building.insert(key).inserted)
        pipelineLock.unlock()
        guard isNew else { return ready }
        let make = { [weak self] () -> MTLComputePipelineState? in
            guard let self else { return nil }
            let values = MTLFunctionConstantValues()
            var id = Int32(theme.rawValue), count = Int32(samples), isDirect = direct
            values.setConstantValue(&id, type: .int, index: 0)
            values.setConstantValue(&count, type: .int, index: 1)
            values.setConstantValue(&isDirect, type: .bool, index: 2)
            do {
                let state = try device.makeComputePipelineState(function: themes.makeFunction(name: "stage", constantValues: values))
                pipelineLock.lock(); pipelines[key] = state; pipelineLock.unlock()
                return state
            } catch { log.error("\(theme.name, privacy: .public) failed: \(String(describing: error), privacy: .public)"); return nil }
        }
        if wait { return make() }
        DispatchQueue.global(qos: .userInitiated).async { _ = make(); self.onReady?() }
        return nil
    }
}

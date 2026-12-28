import Metal
import simd

/// Matches the struct in Overlay.metal.
struct Spark {
    enum Kind: Float { case streak, paper, bubble, square, shard, glint, inward, ring, soft }
    var spot: SIMD4<Float>         // x, y, and speed each way (or, for inward ones, where they're going)
    var life: SIMD4<Float>         // born, lasts, size, kind
    var colour: SIMD4<Float>       // colour, pull of gravity
    var spin: SIMD4<Float>         // angle, spin, drag, random
}

/// Everything thrown around by the music. Each spark is written once when it's born;
/// the GPU works out where it has got to.
final class Sparks {
    static let limit = 1600
    let buffer: MTLBuffer
    var colours: [SIMD3<Float>] = [SIMD3(repeating: 1)]
    var amount: Float = 1                                  // how many to throw, from the Hype setting
    private(set) var until: Float = 0                      // when the last one dies
    private var next = 0
    private var seed: UInt64 = 0x9E37_79B9_7F4A_7C15

    init?(device: MTLDevice) {
        guard let b = device.makeBuffer(length: MemoryLayout<Spark>.stride * Self.limit, options: .storageModeShared) else { return nil }
        buffer = b
        clear()
    }
    func clear() { memset(buffer.contents(), 0, buffer.length); until = 0 }

    func random(_ range: ClosedRange<Float> = 0...1) -> Float {
        seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17
        return range.lowerBound + (range.upperBound - range.lowerBound) * Float(seed % 100_003) / 100_003
    }
    var colour: SIMD3<Float> { colours[Int(random() * 0.9999 * Float(colours.count))] }

    func add(_ kind: Spark.Kind, at p: SIMD2<Float>, moving v: SIMD2<Float>, size: Float, lasts: Float, gravity: Float = 0, drag: Float = 2, colour: SIMD3<Float>, now: Float) {
        let all = buffer.contents().bindMemory(to: Spark.self, capacity: Self.limit)
        all[next] = Spark(spot: SIMD4(lowHalf: p, highHalf: v), life: [now, lasts, size, kind.rawValue], colour: SIMD4(colour, gravity),
                          spin: [random(0...6.28), random(-7...7), drag, random()])
        next = (next + 1) % Self.limit
        until = max(until, now + lasts)
    }

    /// Thrown outward from a point. `towards` narrows it to a direction.
    func burst(_ kind: Spark.Kind, at p: SIMD2<Float>, count: Float, speed: ClosedRange<Float>, size: ClosedRange<Float>, lasts: ClosedRange<Float>,
               gravity: Float = 0, drag: Float = 2, towards: (angle: Float, spread: Float)? = nil, from reach: Float = 0, white: Float = 0, now: Float) {
        let want = count * amount, n = Int(want) + (random() < want - want.rounded(.down) ? 1 : 0)
        for _ in 0..<max(n, 0) {
            let a = towards.map { $0.angle + (random() - 0.5) * $0.spread } ?? random(0...6.2832), way = SIMD2<Float>(cos(a), sin(a))
            add(kind, at: p + way * reach * random(0.8...1.1), moving: way * random(speed), size: random(size), lasts: random(lasts), gravity: gravity, drag: drag,
                colour: random() < white ? SIMD3(repeating: 1) : colour, now: now)
        }
    }

    /// Paper from both bottom corners.
    func cannons(_ count: Float, wide: Float, now: Float) {
        for side in [Float(-1), 1] {
            let corner = SIMD2<Float>(150 + side * (150 + wide), 330)
            burst(.paper, at: corner, count: count, speed: 330...820, size: 2.6...5.2, lasts: 1.6...3.0, gravity: 330, drag: 1.7, towards: (-1.5708 - side * 0.42, 0.62), now: now)
            burst(.streak, at: corner, count: count * 0.4, speed: 400...900, size: 1.6...2.6, lasts: 0.4...0.9, gravity: 200, drag: 2.2, towards: (-1.5708 - side * 0.42, 0.7), white: 0.3, now: now)
        }
    }

    /// Drawn in to the middle while the song holds its breath.
    func gather(_ count: Float, to p: SIMD2<Float>, wide: Float, now: Float) {
        let want = count * amount, n = Int(want) + (random() < want - want.rounded(.down) ? 1 : 0)
        for _ in 0..<max(n, 0) {
            let a = random(0...6.2832), far = random(130...230) + wide * 0.5
            add(.inward, at: p + far * SIMD2(cos(a), sin(a)), moving: p, size: random(1.4...2.6), lasts: random(0.5...0.95), colour: colour, now: now)
        }
    }
}

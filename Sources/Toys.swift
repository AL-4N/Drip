import Metal
import simd

/// What the themes you can play with are told, once a frame. Places are in player points.
struct Play {
    var dt: Float, time: Float
    var hand: SIMD2<Float>, before: SIMD2<Float>           // the pointer, or a made-up one that dances when nobody's there
    var speed: SIMD2<Float>                                // of the hand, in points a second
    var touch: Float                                       // 1 with a real pointer over the picture
    var grip: Float                                        // how firmly the hand, real or not, takes hold of things
    var charge: Float, released: Float                     // held down, and how much was let go of just now
    var taps: [SIMD2<Float>]
    var kick: Float, snare: Float, isDrop: Bool, isTurn: Bool    // only in the frame they happen
    var beat: Float, energy: Float, bands: [Float]
    var isPlaying: Bool, calm: Float, floor: Float
    var isMain = true                                      // on the player, not just a small preview
    let sparks: Sparks, now: Float, glow: SIMD3<Float>
}

/// The moving parts of one theme. `cells` goes to the drawing code as it is.
protocol Toy: AnyObject {
    var cells: [SIMD4<Float>] { get }                      // 256 at most
    var isResting: Bool { get }
    func step(_ p: Play)
}

private func ease(_ v: inout Float, _ to: Float, _ time: Float, _ dt: Float) { v += (to - v) * (1 - exp(-dt / time)) }
private func unit(_ v: SIMD2<Float>) -> SIMD2<Float> { let n = simd_length(v); return n > 0.001 ? v / n : .zero }

// MARK: - Jelly

/// A sheet of springs. Each knot holds on to its place and its neighbours.
final class JellyToy: Toy {
    private static let n = 15, gap: Float = 300 / 14
    private var off = [SIMD2<Float>](repeating: .zero, count: 225), speed = [SIMD2<Float>](repeating: .zero, count: 225), pull = [SIMD2<Float>](repeating: .zero, count: 225)
    private(set) var isResting = true
    var cells: [SIMD4<Float>] {
        var all: [SIMD4<Float>] = []
        for i in stride(from: 0, to: 225, by: 2) { all.append(SIMD4(lowHalf: off[i], highHalf: i + 1 < 225 ? off[i + 1] : .zero)) }
        return all
    }

    func step(_ p: Play) {
        let n = Self.n, turns = max(Int((p.dt / 0.0085).rounded(.up)), 1), dt = p.dt / Float(turns)
        // Knocks that land all at once
        let kick = p.kick * p.calm * (p.isDrop ? 3 : 1) + (p.isDrop ? 2 * p.calm : 0)
        for i in 0..<n * n {
            let home = SIMD2(Float(i % n), Float(i / n)) * Self.gap, from = home - [150, 300]
            if kick > 0 { speed[i] += SIMD2(from.x * 1.5, -from.y * 0.85) * kick + SIMD2(from.y, 0) * p.snare * 0.4 }
            else if p.snare > 0 { speed[i].x += from.y * 0.55 * p.snare * p.calm * (Int(p.time) % 2 == 0 ? 1 : -1) }
            for tap in p.taps { let d = home - tap; speed[i] += unit(d) * 620 * exp(-simd_length_squared(d) / 4200) }
            if p.released > 0.1 { let d = home - p.hand; speed[i] += unit(d) * 900 * p.released * exp(-simd_length_squared(d) / 12000) }
        }
        var busy: Float = 0
        for _ in 0..<turns {
            for y in 0..<n { for x in 0..<n {
                let i = y * n + x, o = off[i]
                var f = -70 * o - 3.4 * speed[i]
                if x > 0 { f += 620 * (off[i - 1] - o) }
                if x < n - 1 { f += 620 * (off[i + 1] - o) }
                if y > 0 { f += 620 * (off[i - n] - o) }
                if y < n - 1 { f += 620 * (off[i + n] - o) }
                let home = SIMD2(Float(x), Float(y)) * Self.gap, d = home + o * 0.5 - p.hand, near = exp(-simd_length_squared(d) / 2600)
                f += (p.speed * 1.15 - speed[i]) * near * 13 * p.grip       // a finger dragged through takes the jelly with it
                f += unit(d) * near * 1500 * p.touch
                if p.charge > 0 { f -= d * 150 * p.charge * exp(-simd_length_squared(d) / 16000) }
                pull[i] = f
            } }
            for i in off.indices { speed[i] += pull[i] * dt; off[i] += speed[i] * dt; off[i] = simd_clamp(off[i], [-70, -70], [70, 70]) }
        }
        for i in off.indices { busy = max(busy, simd_length_squared(speed[i])) }
        isResting = busy < 1
    }
}

// MARK: - Slice

/// Cuts across the picture. The pieces slide apart, hang there, and snap shut.
final class SliceToy: Toy {
    private struct Cut { var middle: SIMD2<Float>, across: SIMD2<Float>, open: Float = 0, goal: Float, age: Float = 0, lasts: Float }
    private var cuts: [Cut] = []
    private var from: SIMD2<Float>?, since: Float = 0, pause: Float = 0, untouched: Float = 9, spent: SIMD2<Float>?
    var isResting: Bool { cuts.isEmpty }
    var cells: [SIMD4<Float>] {
        var all: [SIMD4<Float>] = [SIMD4(Float(cuts.count), 0, 0, 0)]
        for c in cuts { all.append(SIMD4(lowHalf: c.middle, highHalf: c.across)); all.append(SIMD4(c.open, exp(-c.age / 0.35), c.age, 0)) }
        return all
    }

    private func cut(_ middle: SIMD2<Float>, along way: SIMD2<Float>, goal: Float, lasts: Float, _ p: Play) {
        if cuts.count >= 8 { cuts.removeFirst() }
        let way = unit(way)
        cuts.append(Cut(middle: middle, across: [-way.y, way.x], goal: goal, lasts: lasts))
        guard p.isMain else { return }
        p.sparks.amount = max(p.calm, 0.3)
        for i in 0..<18 {
            let at = middle + way * (Float(i) - 8.5) * 17
            p.sparks.burst(.streak, at: at, count: 1.6, speed: 90...380, size: 1.3...2.6, lasts: 0.25...0.6, towards: (atan2(way.y, way.x), 0.9), white: 0.5, now: p.now)
        }
        p.sparks.burst(.shard, at: middle, count: 9, speed: 60...260, size: 2.4...5, lasts: 0.5...1.1, gravity: 260, now: p.now)
    }

    func step(_ p: Play) {
        pause -= p.dt
        untouched = p.touch > 0.5 && simd_length(p.speed) > 60 ? 0 : untouched + p.dt
        // A fast straight swipe cuts along its own path.
        if let way = spent, simd_length(p.speed) < 260 || simd_dot(way, unit(p.speed)) < 0.55 { spent = nil }     // slowed or turned, so the next is a new one
        if p.touch > 0.5, simd_length(p.speed) > 480, spent == nil {
            if from == nil { from = p.before; since = 0 }
            since += p.dt
            if let start = from, simd_distance(start, p.hand) > 85, pause <= 0 {
                if simd_dot(unit(p.hand - start), unit(p.speed)) > 0.80 { cut((start + p.hand) / 2, along: p.hand - start, goal: 17, lasts: 0.85, p); pause = 0.10; spent = unit(p.speed); from = nil } else { from = p.hand }
            } else if since > 0.5 { from = p.hand; since = 0 }
        } else { from = nil }
        let r = p.sparks
        if p.isDrop {
            let turn = r.random(0...3.14)
            for i in 0..<4 { let a = turn + Float(i) * 0.785; cut([150, 150], along: [cos(a), sin(a)], goal: 26 * p.calm, lasts: 1.0, p) }
        } else if p.isTurn, untouched > 1.4, p.isPlaying {
            let a = r.random(-0.9...0.9) + (r.random() < 0.3 ? 1.57 : 0)
            cut([r.random(80...220), r.random(80...215)], along: [cos(a), sin(a)], goal: (7 + 10 * p.energy) * p.calm, lasts: 0.55, p)
        }
        if p.released > 0.15 { for i in 0..<Int(2 + 4 * p.released) { let a = Float(i) * 3.14 / (2 + 4 * p.released) + 0.3; cut(p.hand, along: [cos(a), sin(a)], goal: 12 + 14 * p.released, lasts: 0.9, p) } }
        for i in cuts.indices {
            cuts[i].age += p.dt
            let isOpen = cuts[i].age < cuts[i].lasts
            ease(&cuts[i].open, isOpen ? cuts[i].goal : -0.6, isOpen ? 0.055 : 0.085, p.dt)
        }
        cuts.removeAll { $0.age > $0.lasts && $0.open <= 0.05 }
    }
}

// MARK: - Marbles

final class MarbleToy: Toy {
    private struct Ball { var at: SIMD2<Float>, speed: SIMD2<Float> = .zero, r: Float, turn = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), light: Float = 0 }
    private var balls: [Ball] = []
    private(set) var isResting = false
    private var still: Float = 0, quiet: Float = 0
    var cells: [SIMD4<Float>] {
        var all: [SIMD4<Float>] = [SIMD4(Float(balls.count), 0, 0, 0)]
        for b in balls { all.append(SIMD4(b.at.x, b.at.y, b.r, b.light)); all.append(b.turn.vector) }
        return all
    }

    func step(_ p: Play) {
        if balls.isEmpty {
            for i in 0..<42 {
                let big = i % 7 == 0 ? p.sparks.random(29...34) : i % 3 == 0 ? p.sparks.random(20...25) : p.sparks.random(12...17)
                balls.append(Ball(at: [p.sparks.random(35...265), p.sparks.random(-40...320)], r: big, turn: simd_quatf(angle: p.sparks.random(0...6), axis: simd_normalize([p.sparks.random(), 1, p.sparks.random()]))))
            }
        }
        for i in balls.indices {
            let level = p.bands[min(Int(max(balls[i].at.x, 0) / 300 * 14), 13)]
            // The floor under them jumps with the music, bass on the left.
            let above: Float = p.floor - balls[i].at.y - balls[i].r, low: Float = max(0, 1 - above / 190), hit: Float = p.kick * p.calm
            if hit > 0 {
                let jump: Float = (170 + 430 * level) * low * p.sparks.random(0.6...1.2)
                balls[i].speed.y -= hit * jump
                balls[i].speed.x += hit * p.sparks.random(-70...70)
            }
            if p.isDrop { balls[i].speed += SIMD2(p.sparks.random(-330...330), -p.sparks.random(520...900)) * p.calm }
            for tap in p.taps { let d = balls[i].at - tap; balls[i].speed += (unit(d) * 640 + SIMD2(0, -170)) * exp(-simd_length_squared(d) / 6500) }
            if p.released > 0.1 { let d = balls[i].at - p.hand; balls[i].speed += unit(d) * 1300 * p.released * exp(-simd_length_squared(d) / 26000) }
            ease(&balls[i].light, p.isPlaying ? level * level + 0.5 * p.beat * level : 0, 0.09, p.dt)
        }
        // Paused and left alone, the pile stops trembling and goes to sleep.
        let isStirred = p.isPlaying || p.charge > 0 || p.released > 0 || !p.taps.isEmpty || (p.touch > 0.05 && simd_length(p.speed) > 8)
        quiet = isStirred ? 0 : quiet + p.dt
        let drag: Float = 0.25 + 4 * max(quiet - 1.5, 0)
        let turns = max(Int((p.dt / 0.0045).rounded(.up)), 1), dt = p.dt / Float(turns), reach: Float = 21
        for step in 0..<turns {
            let hand = simd_mix(p.before, p.hand, SIMD2(repeating: Float(step + 1) / Float(turns)))
            for i in balls.indices {
                var b = balls[i]
                b.speed.y += (p.charge > 0 ? 160 : 940) * dt
                if p.charge > 0 {                          // drawn in, circling
                    let d = hand - b.at, round = SIMD2<Float>(-d.y, d.x), pull: SIMD2<Float> = (d * 26 + round * 9) * p.charge
                    b.speed += (pull - b.speed * 2.2) * dt
                }
                // Batting them about
                let d = b.at - hand, far = simd_length(d), gap = far - b.r - reach
                if gap < 0, p.grip > 0.3, p.charge == 0 {
                    let out = far > 0.1 ? d / far : SIMD2(0, -1)
                    b.at -= out * gap * 0.35 * p.grip
                    let toward = simd_dot(p.speed * 0.8 - b.speed, out)
                    if toward > 0 { b.speed += out * toward * 0.9 * p.grip }
                }
                b.speed *= max(1 - drag * dt, 0)
                let fast = simd_length(b.speed); if fast > 1500 { b.speed *= 1500 / fast }
                b.at += b.speed * dt
                if b.at.x < b.r + 3 { b.at.x = b.r + 3; b.speed.x = abs(b.speed.x) * 0.55 }
                if b.at.x > 297 - b.r { b.at.x = 297 - b.r; b.speed.x = -abs(b.speed.x) * 0.55 }
                if b.at.y > p.floor - b.r { b.at.y = p.floor - b.r; b.speed.y = -abs(b.speed.y) * 0.42; b.speed.x *= 1 - 2.2 * dt }
                if b.at.y < b.r - 90 { b.at.y = b.r - 90; b.speed.y = abs(b.speed.y) * 0.4 }
                balls[i] = b
            }
            for i in balls.indices { for j in (i + 1)..<max(balls.count, i + 1) {
                let d = balls[j].at - balls[i].at, room = balls[i].r + balls[j].r
                guard abs(d.x) < room, abs(d.y) < room else { continue }
                let far = simd_length(d); guard far < room, far > 0.01 else { continue }
                let out = d / far, a = balls[i].r * balls[i].r, b = balls[j].r * balls[j].r, share = b / (a + b), into = room - far
                balls[i].at -= out * into * share * 0.8; balls[j].at += out * into * (1 - share) * 0.8
                let closing = simd_dot(balls[j].speed - balls[i].speed, out)
                if closing < 0 { let push = out * closing * (closing < -40 ? 1.5 : 1); balls[i].speed += push * share; balls[j].speed -= push * (1 - share) }
            } }
        }
        var fastest: Float = 0
        for i in balls.indices {
            let v = balls[i].speed, fast = simd_length(v)
            fastest = max(fastest, fast)
            if fast > 6 { balls[i].turn = (simd_quatf(angle: fast * p.dt / balls[i].r, axis: [-v.y / fast, v.x / fast, 0]) * balls[i].turn).normalized }
        }
        still = fastest < 14 ? still + p.dt : 0
        isResting = still > 0.4 || quiet > 5
    }
}

// MARK: - Hole

final class HoleToy: Toy {
    private var at = SIMD2<Float>(150, 150), speed = SIMD2<Float>.zero, size: Float = 26, spin: Float = 0, flare: Float = 0, jets: Float = 0
    var isResting: Bool { simd_length(speed) < 1 && flare < 0.02 && jets < 0.02 }
    var cells: [SIMD4<Float>] { [[at.x, at.y, size, spin], [flare, jets, simd_length(speed) / 600, 0]] }

    func step(_ p: Play) {
        let goal = simd_clamp(p.hand, SIMD2<Float>(20, 20), SIMD2<Float>(280, 290)), pull: SIMD2<Float> = (goal - at) * 60
        speed += (pull - speed * 13) * p.dt
        at += speed * p.dt
        ease(&size, 25 + 7 * p.bands[1] + 5 * p.beat + 46 * p.charge, p.charge > 0 ? 0.25 : 0.12, p.dt)
        if p.released > 0.15 { flare = 1.6 * p.released + 0.4; jets = p.released }
        if p.isDrop { flare = 1.6 * p.calm; jets = p.calm }
        flare = max(flare, 0.65 * p.kick * p.calm)
        if !p.taps.isEmpty { flare = max(flare, 1); jets = max(jets, 0.7) }
        flare *= exp(-p.dt / 0.4); jets *= exp(-p.dt / 0.8)
        if p.isPlaying || p.touch > 0.1 { spin = (spin + p.dt * (1.3 + 2.2 * p.energy + 3 * flare + 5 * p.charge) * p.calm).truncatingRemainder(dividingBy: 2 * .pi) }
        if p.isMain, p.isPlaying, p.sparks.random() < p.dt * (7 + 30 * p.charge) {                // something falls in
            let a = p.sparks.random(0...6.28)
            p.sparks.amount = 1
            p.sparks.add(.inward, at: at + SIMD2(cos(a), sin(a)) * p.sparks.random(80...170), moving: at, size: p.sparks.random(1.4...2.8), lasts: 0.7, colour: p.sparks.colour, now: p.now)
        }
    }
}

// MARK: - Strings

final class StringToy: Toy {
    static let count = 36
    private var strings = [SIMD4<Float>](repeating: [0, 0, 150, 0], count: 36)       // swing, where in the swing, where it was plucked, heat
    private var next = 0
    var cells: [SIMD4<Float>] { strings }
    var isResting: Bool { !strings.contains { $0.x > 0.05 || $0.w > 0.02 } }

    private func pluck(_ i: Int, _ much: Float, at y: Float) {
        guard strings.indices.contains(i), much > strings[i].x * 0.6 else { return }
        strings[i] = [min(max(much, strings[i].x), 10), strings[i].x > 1 ? strings[i].y : 0, min(max(y, 30), 300), min(strings[i].w + much / 9, 1.3)]
    }
    func step(_ p: Play) {
        let wide: Float = 300 / Float(Self.count)
        // The hand crossing a string plucks it, harder the faster it goes.
        let a = p.before.x / wide - 0.5, b = p.hand.x / wide - 0.5
        if abs(a - b) > 0.0001, p.grip > 0.3, p.touch > 0.5 || p.isPlaying {
            let low = Int(min(a, b).rounded(.up)), high = Int(max(a, b).rounded(.down))
            if low <= high { for i in max(low, 0)...max(min(high, Self.count - 1), max(low, 0)) {
                pluck(i, (2.5 + min(abs(p.speed.x) / 95, 9)) * p.grip * max(p.calm, 0.4), at: p.hand.y)
                if p.isMain, p.touch > 0.5 { p.sparks.amount = 1; p.sparks.burst(.streak, at: [(Float(i) + 0.5) * wide, p.hand.y], count: 1.4, speed: 40...210, size: 1.2...2.2, lasts: 0.25...0.6, now: p.now) }
            } }
        }
        for tap in p.taps { let m = Int(tap.x / wide); for i in (m - 4)...(m + 4) { pluck(i, 12 - 2 * abs(Float(i - m)), at: tap.y) } }
        if p.released > 0.1 || p.isDrop { for i in 0..<Self.count { pluck(i, 13 * max(p.released, p.isDrop ? p.calm : 0), at: p.isDrop ? 150 : p.hand.y) } }
        // The band plays too: each part of the sound has its own strings, bass on the left.
        if p.kick > 0.3 { for i in 0..<9 { pluck(i, (2 + 6 * p.bands[i * 14 / Self.count]) * p.kick * p.calm, at: 190) } }
        if p.snare > 0.3 { for i in 26..<34 { pluck(i, (1.5 + 5 * p.bands[i * 14 / Self.count]) * p.snare * p.calm, at: 120) } }
        if p.isPlaying { next = (next + 7) % Self.count; let level = p.bands[next * 14 / Self.count]; if level > 0.62, next % 2 == 0 { pluck(next, level * 3.4 * p.calm, at: 60 + 200 * p.sparks.random()) } }
        if p.charge > 0 { for i in 0..<Self.count { let d = abs((Float(i) + 0.5) * wide - p.hand.x); pluck(i, 9 * p.charge * exp(-d / 60), at: p.hand.y) } }
        for i in strings.indices {
            let fast = 24 + 0.5 * Float(i)               // slow enough to see, and not a flicker
            strings[i].y = (strings[i].y + p.dt * fast).truncatingRemainder(dividingBy: 2 * .pi)
            strings[i].x *= exp(-p.dt * (2.6 + 0.04 * Float(i)))
            strings[i].w *= exp(-p.dt * 2.2)
            if strings[i].x < 0.03 { strings[i].x = 0 }
        }
    }
}

// MARK: - Bricks

/// A small ball game. Plays itself until a pointer takes the paddle.
final class BrickToy: Toy {
    static let columns = 10, rows = 8, brick = SIMD2<Float>(30, 27)
    private struct Ball { var at: SIMD2<Float>, way: SIMD2<Float>, wait: Float = 0 }
    private var balls: [Ball] = [], trail: [SIMD4<Float>] = [], paddle: Float = 150, shine: Float = 0, fire: Float = 0
    private var bricks = [Float](repeating: 0, count: 80)      // 0 there, above that seconds since it broke, below it on its way back
    private var played: Float = 0, streak = 0
    private(set) var isResting = false
    /// The whole wall is gone, and a person did it.
    var onWin: (() -> Void)?

    var cells: [SIMD4<Float>] {
        var all: [SIMD4<Float>] = [[paddle, 0, 33, shine], [Float(balls.count), fire, Float(trail.count), 0]]
        for i in 0..<3 { all.append(i < balls.count ? SIMD4(balls[i].at.x, balls[i].at.y, 5.5, 1) : .zero) }
        for i in stride(from: 0, to: 80, by: 4) { all.append(SIMD4(bricks[i], bricks[i + 1], bricks[i + 2], bricks[i + 3])) }
        return all + trail
    }
    private func isThere(_ p: SIMD2<Float>) -> Int? {
        let x = Int((p.x / Self.brick.x).rounded(.down)), y = Int((p.y / Self.brick.y).rounded(.down))
        guard (0..<Self.columns).contains(x), (0..<Self.rows).contains(y) else { return nil }
        let i = y * Self.columns + x
        return bricks[i] <= 0 && bricks[i] > -0.4 ? i : nil
    }
    private func smash(_ i: Int, _ p: Play) {
        bricks[i] = 0.001
        streak += 1
        guard p.isMain else { return }
        let at = (SIMD2(Float(i % Self.columns), Float(i / Self.columns)) + 0.5) * Self.brick
        p.sparks.amount = max(p.calm, 0.3)
        p.sparks.burst(.square, at: at, count: 7, speed: 50...240, size: 2.4...5.4, lasts: 0.5...1.1, gravity: 420, now: p.now)
        p.sparks.burst(.streak, at: at, count: 5, speed: 120...380, size: 1.4...2.4, lasts: 0.2...0.45, white: 0.5, now: p.now)
        if streak % 5 == 0 { p.sparks.add(.ring, at: at, moving: .zero, size: 70, lasts: 0.4, colour: p.glow, now: p.now) }
    }

    func step(_ p: Play) {
        let isMine = p.touch > 0.5, floor = p.floor - 22
        played = isMine ? played + p.dt : max(played - p.dt * 0.5, 0)
        if balls.isEmpty { balls = [Ball(at: [paddle, floor - 14], way: simd_normalize([0.4, -1]), wait: 0.3)] }
        for _ in p.taps where balls.count < 3 && isMine { balls.append(Ball(at: [paddle, floor - 14], way: simd_normalize([p.sparks.random(-0.6...0.6), -1]))) }
        if p.isDrop || p.released > 0.3 { fire = 3.5 }
        fire = max(fire - p.dt, 0)
        ease(&shine, 0, 0.16, p.dt)

        // The paddle
        if isMine { paddle = min(max(p.hand.x, 33), 267) } else if p.isPlaying, let low = balls.max(by: { $0.way.y * 400 + $0.at.y < $1.way.y * 400 + $1.at.y }) {
            // Where it will come down, allowing for bounces off the sides.
            let ahead: Float = low.way.y > 0.05 ? low.way.x / low.way.y * (floor - low.at.y) : 0
            let lap = (low.at.x + ahead) / 600, x: Float = 300 - abs((lap - lap.rounded(.down)) * 600 - 300)
            let goal = min(max(x + 15 * sin(p.time * 1.7), 33), 267), most = 620 * p.dt
            paddle += min(max(goal - paddle, -most), most)
        }
        let pace = p.isPlaying ? (215 + 150 * p.energy + 60 * p.beat) * max(p.calm, 0.5) : 0
        for i in balls.indices {
            if balls[i].wait > 0 { balls[i].wait -= p.isPlaying ? p.dt : 0; balls[i].at = [paddle, floor - 12]; continue }
            let turns = max(Int((pace * p.dt / 3).rounded(.up)), 1), go = pace * p.dt / Float(turns)
            for _ in 0..<turns {
                var b = balls[i]
                b.at.x += b.way.x * go
                if b.at.x < 6 { b.at.x = 6; b.way.x = abs(b.way.x) }; if b.at.x > 294 { b.at.x = 294; b.way.x = -abs(b.way.x) }
                if let hit = isThere(b.at + SIMD2(b.way.x > 0 ? 5 : -5, 0)) { smash(hit, p); if fire <= 0 { b.way.x = -b.way.x; b.at.x += b.way.x * go * 2 } }
                b.at.y += b.way.y * go
                if b.at.y < 6 { b.at.y = 6; b.way.y = abs(b.way.y) }
                if let hit = isThere(b.at + SIMD2(0, b.way.y > 0 ? 5 : -5)) { smash(hit, p); if fire <= 0 { b.way.y = -b.way.y; b.at.y += b.way.y * go * 2 } }
                if b.way.y > 0, b.at.y > floor - 9, b.at.y < floor + 8, abs(b.at.x - paddle) < 41 {
                    let side = (b.at.x - paddle) / 41
                    b.way = simd_normalize([side * 0.95 + p.sparks.random(-0.05...0.05), -1])
                    shine = 1; streak = 0
                    if p.isMain { p.sparks.amount = 1; p.sparks.burst(.streak, at: b.at, count: 6, speed: 60...220, size: 1.3...2.2, lasts: 0.2...0.5, towards: (-1.57, 1.9), now: p.now) }
                }
                if abs(b.way.y) < 0.22 { b.way = simd_normalize([b.way.x, b.way.y < 0 ? -0.3 : 0.3]) }     // never stuck going sideways
                balls[i] = b
            }
        }
        // A ball that's missed is gone if there's another, and otherwise comes back.
        if balls.count > 1 { balls.removeAll { $0.at.y > floor + 60 } }
        for i in balls.indices where balls[i].at.y > floor + 60 { balls[i] = Ball(at: [paddle, floor - 12], way: simd_normalize([p.sparks.random(-0.5...0.5), -1]), wait: 0.5) }

        if pace > 0 { for b in balls where b.wait <= 0 { trail.append([b.at.x, b.at.y, 1, 0]) } }
        for i in trail.indices { trail[i].z -= p.dt / 0.26 }
        trail.removeAll { $0.z <= 0 }
        if trail.count > 48 { trail.removeFirst(trail.count - 48) }

        // Left alone, bricks grow back so the cover stays whole. In a real game they stay gone until the wall is.
        var gone = 0
        for i in bricks.indices {
            if bricks[i] > 0 {
                bricks[i] += p.isPlaying || bricks[i] < 0.4 ? p.dt : 0
                if bricks[i] > 7, played <= 0 { bricks[i] = -1 } else { gone += 1 }
            } else if bricks[i] < 0 { bricks[i] = min(bricks[i] + p.dt / 0.5, 0) }
        }
        if gone >= 80 {
            for i in bricks.indices { bricks[i] = -1 - 0.09 * Float(i % 10 + i / 10) }
            if isMine, p.isMain { onWin?() }
        }
        isResting = !p.isPlaying && trail.isEmpty && !bricks.contains { $0 < 0 || ($0 > 0 && $0 < 0.4) } && shine < 0.02 && fire <= 0
    }
}

// MARK: - Torch

final class TorchToy: Toy {
    private var at = SIMD2<Float>(150, 120), power: Float = 1, flares: [SIMD4<Float>] = [], turn: Float = 0
    var isResting: Bool { flares.isEmpty && abs(power - 1) < 0.02 }
    var cells: [SIMD4<Float>] { [SIMD4(at.x, at.y, power, turn)] + flares + [SIMD4<Float>](repeating: .zero, count: 4 - flares.count) }

    func step(_ p: Play) {
        at += (p.hand - at) * (1 - exp(-p.dt / 0.05))
        power = max(power, 1 + 0.55 * p.kick * p.calm + (p.isDrop ? 1.4 * p.calm : 0))
        ease(&power, 1 + 1.3 * p.charge, 0.16, p.dt)
        if p.isPlaying { turn = (turn + p.dt * (0.5 + p.energy) * p.calm).truncatingRemainder(dividingBy: 2 * .pi) }
        // Each click leaves a light burning where it was.
        for tap in p.taps { if flares.count > 3 { flares.removeFirst() }; flares.append([tap.x, tap.y, 1, p.sparks.random()]) }
        if p.isDrop {
            flares = []
            for i in 0..<4 { let f = Float(i); flares.append(SIMD4(50 + 66 * f, p.sparks.random(50...250), 1, f / 4)) }
        }
        for i in flares.indices { flares[i].z -= p.dt / 4.5 }
        flares.removeAll { $0.z <= 0 }
        if p.isMain, p.touch > 0.5, simd_length(p.speed) > 120 { p.sparks.amount = 1; p.sparks.burst(.soft, at: p.hand, count: 22 * p.dt, speed: 6...40, size: 1.2...2.6, lasts: 0.5...1.1, gravity: -20, now: p.now) }
    }
}

// MARK: - Plasma

final class PlasmaToy: Toy {
    private var arcs = (0..<9).map { SIMD4<Float>(Float($0) * 0.698, Float($0) * 7.31, 0.5, 0) }      // angle, seed, strength, how far it's drawn to the hand
    private var touch: Float = 0, hand = SIMD2<Float>(150, 40), flash: Float = 0, time: Float = 0
    var isResting: Bool { flash < 0.02 }
    var cells: [SIMD4<Float>] { [[hand.x, hand.y, touch, flash], [time, 0, 0, 0]] + arcs }

    func step(_ p: Play) {
        hand += (p.hand - hand) * (1 - exp(-p.dt / 0.045))
        let d = hand - SIMD2(150, 150), near = simd_length(d) < 150
        ease(&touch, near && (p.touch > 0.5 || p.isPlaying) ? max(p.touch, 0.55 * p.grip) + 0.8 * p.charge : 0, 0.12, p.dt)
        flash = max(flash, p.kick * 0.5 * p.calm, p.isDrop ? 1.2 * p.calm : 0, p.released * 1.4, p.taps.isEmpty ? 0 : 0.9)
        flash *= exp(-p.dt / 0.28)
        if p.isPlaying || p.touch > 0.1 { time = (time + p.dt * (0.6 + 0.8 * p.energy) * max(p.calm, 0.4)).truncatingRemainder(dividingBy: 512) }
        let toward = atan2(d.y, d.x)
        for i in arcs.indices {
            let f = Float(i), level = p.bands[i * 14 / 9]
            arcs[i].x += p.dt * (0.34 * sin(time * 0.7 + f * 2.3) + 0.22 * sin(time * 1.9 + f * 5.1)) * p.calm
            var gap = (toward - arcs[i].x).truncatingRemainder(dividingBy: 2 * .pi); if gap > .pi { gap -= 2 * .pi }; if gap < -.pi { gap += 2 * .pi }
            let close = exp(-gap * gap * 1.3) * min(touch, 1)                       // the nearest few bend over to the hand
            arcs[i].x += gap * close * min(p.dt * 5, 1) * 0.7
            // and spread out again so they don't all bunch up
            for j in arcs.indices where j != i { var g = (arcs[i].x - arcs[j].x).truncatingRemainder(dividingBy: 2 * .pi); if g > .pi { g -= 2 * .pi }; if g < -.pi { g += 2 * .pi }; arcs[i].x += (g < 0 ? -1 : 1) * exp(-abs(g) * 5) * p.dt * 1.1 }
            arcs[i].x = arcs[i].x.truncatingRemainder(dividingBy: 2 * .pi)
            ease(&arcs[i].z, (p.isPlaying ? 0.25 + 0.95 * level : p.touch > 0.1 ? 0.45 : 0.22) + 0.9 * p.charge, 0.10, p.dt)
            ease(&arcs[i].w, close, 0.1, p.dt)
        }
    }
}

// MARK: - All of them

/// Keeps the moving parts of whichever play themes are on show, and nothing for the rest.
final class Toys {
    private var live: [Theme: Toy] = [:]
    var onWin: (() -> Void)?

    func step(_ themes: Set<Theme>, main: Theme, _ play: Play) {
        for old in live.keys where !themes.contains(old) { live[old] = nil }
        for theme in themes {
            if live[theme] == nil { live[theme] = make(theme) }
            guard let toy = live[theme] else { continue }
            var p = play
            p.isMain = theme == main
            if !p.isMain { p.touch = 0; p.charge = 0; p.released = 0; p.taps = [] }       // the small previews play by themselves
            toy.step(p)
        }
    }
    private func make(_ theme: Theme) -> Toy? {
        switch theme {
        case .jelly: return JellyToy()
        case .slice: return SliceToy()
        case .marbles: return MarbleToy()
        case .hole: return HoleToy()
        case .strings: return StringToy()
        case .bricks: let new = BrickToy(); new.onWin = { [weak self] in self?.onWin?() }; return new
        case .torch: return TorchToy()
        case .plasma: return PlasmaToy()
        default: return nil
        }
    }
    func cells(_ theme: Theme) -> [SIMD4<Float>] { live[theme]?.cells ?? [.zero] }
    func isResting(_ theme: Theme) -> Bool { live[theme]?.isResting ?? true }
}

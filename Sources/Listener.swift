import Accelerate
import Foundation

/// What the music is doing right now.
struct Hearing {
    static let bandCount = 14
    var bands = [Float](repeating: 0, count: bandCount)   // bass first, each 0...1
    var kick: Float = 0, snare: Float = 0, hat: Float = 0 // strength of a hit since the last look, else 0
    var pulse: Float = 0                                  // 1 on the beat, falling away after it
    var tempo: Float = 0                                  // beats a minute, 0 while unsure
    var phase: Float = 0                                  // how far through the beat, 0...1, while the tempo is known
    var intensity: Float = 0                              // quiet passage 0, full chorus 1
    var build: Float = 0                                  // tension while the bass is held back
    var dropped = false                                   // the bass just came crashing back
}

/// Turns samples into hits, tempo and song shape. Pure arithmetic, so it can be tested with any audio.
final class Listener {
    static let hop = 512
    private let rate: Float, hops: Float                  // hops per second
    private let small = FFT(log2: 10), large = FFT(log2: 11)
    private var recent = [Float](repeating: 0, count: 2048)
    private var last = [Float](repeating: 0, count: 512)

    private var kicks = Onset(gap: 0.17, floor: 0.10), snares = Onset(gap: 0.16, floor: 0.055), hats = Onset(gap: 0.075, floor: 0.045)
    private var peak = [Float](repeating: -40, count: Hearing.bandCount)
    private var floorLevel = [Float](repeating: -70, count: Hearing.bandCount)

    // Tempo: a few seconds of "how much just started", searched for the spacing that repeats.
    private var starts = [Float](repeating: 0, count: 560)
    private var count = 0
    private var period: Float = 0, rival: Float = 0, rivalVotes = 0
    private var phase: Float = 0, sureness: Float = 0

    // Song shape
    private var loud: Float = 0, loudest: Float = 0.001
    private var bass: Float = 0, bassPeak: Float = 0.0001
    private var top: Float = 0, topPeak: Float = 0.0001
    private var age: Float = 0, held: Float = 0, sinceDrop: Float = 99, sinceKick: Float = 99

    private var out = Hearing()

    init(rate: Double) {
        self.rate = Float(rate)
        hops = Float(rate) / Float(Self.hop)
    }

    /// Everything since the last call. `lead` is how far ahead to aim, to cover the time a frame takes to reach the screen.
    func take(lead: Float = 0.03) -> Hearing {
        var h = out
        out.kick = 0; out.snare = 0; out.hat = 0; out.dropped = false
        levels(&h)
        h.pulse = 0
        if period > 0, sureness > 0.12 {
            let into = (phase + (lead + 0.015) * hops / period).truncatingRemainder(dividingBy: 1) * period / hops   // seconds past the beat; 15 ms is how late a hit shows up here
            h.pulse = exp(-into / 0.16) * min((sureness - 0.12) * 4, 1)
            h.tempo = 60 * hops / period
            h.phase = (phase + 0.025 * hops / period).truncatingRemainder(dividingBy: 1)       // 15 ms to notice a hit, 10 ms waiting for a full block
        }
        return h
    }

    func feed(_ samples: UnsafeBufferPointer<Float>) {
        recent.removeFirst(samples.count)
        recent.append(contentsOf: samples)
        let dt = 1 / hops
        age += dt
        sinceDrop += dt

        // What got louder since the last block, in three ranges.
        let power = small.power(recent[1024...])
        let hz = rate / 1024
        func rise(_ from: Float, _ to: Float) -> (rise: Float, energy: Float) {
            let a = max(1, Int(from / hz)), b = min(511, Int(to / hz))
            var up: Float = 0, energy: Float = 0
            for k in a...b {
                let level = log10(1 + 4000 * power[k].squareRoot())
                up += max(level - last[k], 0)
                energy += power[k]
                last[k] = level
            }
            return (up / Float(b - a + 1), energy)
        }
        let low = rise(35, 160), mid = rise(1_300, 5_000), high = rise(7_000, 15_000)
        let k = kicks.hit(low.rise, dt), s = snares.hit(mid.rise, dt), t = hats.hit(high.rise, dt)
        out.kick = max(out.kick, k); out.snare = max(out.snare, s); out.hat = max(out.hat, t)

        follow(kicks.above + 0.7 * snares.above + 0.35 * hats.above)
        shape(low: low.energy.squareRoot(), high: (mid.energy + high.energy).squareRoot(), kick: k, dt)
    }

    // MARK: Tempo

    private func follow(_ start: Float) {
        starts[count % starts.count] = start
        count += 1
        if period > 0 { phase = (phase + 1 / period).truncatingRemainder(dividingBy: 1) }
        guard count > 280, count % 16 == 0 else { return }

        let n = min(count, starts.count), first = count - n
        var x = (0..<n).map { starts[(first + $0) % starts.count] }
        let mean = x.reduce(0, +) / Float(n)
        for i in x.indices { x[i] -= mean }
        func match(_ lag: Int) -> Float {
            guard lag < n else { return 0 }
            var sum: Float = 0
            x.withUnsafeBufferPointer { vDSP_dotpr($0.baseAddress!, 1, $0.baseAddress! + lag, 1, &sum, vDSP_Length(n - lag)) }
            return sum / Float(n - lag)
        }
        let whole = max(match(0), 1e-9)
        let shortest = Int(hops * 60 / 190), longest = Int(hops * 60 / 65)
        var best: Float = 0, bestLag = 0
        var scores = [Float](repeating: 0, count: longest + 2)
        for lag in shortest...longest + 1 {
            let bpm = 60 * hops / Float(lag), away = log2(bpm / 122) / 0.75
            scores[lag] = (match(lag) + 0.6 * match(lag * 2) + 0.3 * match(lag * 3)) / whole * exp(-0.5 * away * away)
        }
        for lag in shortest + 1...longest where scores[lag] > best && scores[lag] >= scores[lag - 1] && scores[lag] >= scores[lag + 1] {
            best = scores[lag]; bestLag = lag
        }
        guard bestLag > 0 else { sureness *= 0.9; return }
        let a = scores[bestLag - 1], b = scores[bestLag], c = scores[bestLag + 1]
        let bend = a - 2 * b + c
        let found = Float(bestLag) + (abs(bend) > 1e-6 ? 0.5 * (a - c) / bend : 0)
        sureness += (min(best / 1.4, 1) - sureness) * 0.25

        if period == 0 { period = found; phase = 0 }
        else if abs(found / period - 1) < 0.04 { period += (found - period) * 0.15; rivalVotes = 0 }
        else if abs(found / max(rival, 1) - 1) < 0.04 {
            rivalVotes += 1
            if rivalVotes >= 6 { period = found; rivalVotes = 0 }
        } else { rival = found; rivalVotes = 1 }

        // Slide the beat grid over the last few seconds to see where it lines up.
        var bestSum: Float = -1, bestOffset: Float = 0
        for offset in 0..<Int(period) {
            var sum: Float = 0, weight: Float = 1, at = Float(n - 1 - offset)
            while at >= 1 {
                let i = Int(at), f = at - Float(i)
                sum += weight * (x[i] * (1 - f) + (i + 1 < n ? x[i + 1] * f : 0))
                weight *= 0.93
                at -= period
            }
            if sum > bestSum { bestSum = sum; bestOffset = Float(offset) }
        }
        var error = bestOffset / period - phase
        error -= error.rounded()
        phase += error * (abs(error) > 0.2 ? 0.5 : 0.2)
        phase -= phase.rounded(.down)
    }

    // MARK: Song shape

    private func shape(low: Float, high: Float, kick: Float, _ dt: Float) {
        func ease(_ v: inout Float, _ to: Float, _ time: Float) { v += (to - v) * (1 - exp(-dt / time)) }
        ease(&bass, low, low > bass ? 0.02 : 0.30)
        ease(&top, high, 0.4)
        ease(&loud, low + high, 0.8)
        bassPeak = max(bass, bassPeak * exp(-dt / 60))
        topPeak = max(top, topPeak * exp(-dt / 60))
        loudest = max(loud, loudest * exp(-dt / 60))

        sinceKick = kick > 0 ? 0 : sinceKick + dt
        let bassShare = bass / bassPeak, topShare = top / topPeak
        ease(&out.intensity, min(max((loud / loudest - 0.15) / 0.65, 0), 1), 0.8)
        if bassShare < 0.32 { held += dt } else if bassShare < 0.6 { held = max(held - dt * 0.5, 0) }
        let isHeld = held > 1.6 && age > 6
        ease(&out.build, isHeld && topShare > 0.25 ? min(held / 7, 1) * min(topShare * 1.6, 1) : 0, isHeld ? 0.6 : 0.15)
        if isHeld, bassShare > 0.6, sinceKick < 0.2, sinceDrop > 6 {
            out.dropped = true
            sinceDrop = 0
            held = 0
        }
        if bassShare > 0.75 { held = 0 }
    }

    // MARK: Bands

    private func levels(_ h: inout Hearing) {
        let power = large.power(recent[...]), hz = rate / 2048, dt: Float = 1 / 60
        for band in 0..<Hearing.bandCount {
            func edge(_ b: Int) -> Float { 45 * pow(12_000 / 45, Float(b) / Float(Hearing.bandCount)) }
            let a = max(1, Int(edge(band) / hz)), b = min(1023, max(a + 1, Int(edge(band + 1) / hz)))
            var sum: Float = 0
            for k in a..<b { sum += power[k] }
            let db = max(10 * log10(sum / Float(b - a) + 1e-12), -100)
            // Each band adapts to the song, so quiet highs move as much as loud bass.
            peak[band] = max(db, peak[band] + (db - peak[band]) * (1 - exp(-dt / 7)))
            floorLevel[band] = min(db, floorLevel[band] + (db - floorLevel[band]) * (1 - exp(-dt / 7)))
            let range = max(peak[band] - floorLevel[band], 14)
            h.bands[band] = pow(min(max((db - (peak[band] - range)) / range, 0), 1), 1.7)
        }
    }
}

/// Fires when something starts, judged against how busy the last second was.
private struct Onset {
    let gap: Float, floor: Float
    var above: Float = 0
    private var mean: Float = 0, spread: Float = 0, biggest: Float = 0, since: Float = 1

    init(gap: Float, floor: Float) { self.gap = gap; self.floor = floor }

    mutating func hit(_ value: Float, _ dt: Float) -> Float {
        since += dt
        biggest = max(value, biggest * exp(-dt / 4))
        // Loud enough for now, and in the same league as the real hits lately.
        let line = max(mean + 1.9 * spread + floor, biggest * 0.5)
        above = max(value - mean, 0)
        var strength: Float = 0
        if value > line, since > gap {
            strength = min(0.55 + 0.45 * (value - line) / (line + 0.05), 1)
            since = 0
        }
        let blend = 1 - exp(-dt / 0.9)
        spread += (abs(value - mean) - spread) * blend
        mean += (value - mean) * blend
        return strength
    }
}

final class FFT {
    private let n: Int, log2: vDSP_Length, setup: FFTSetup
    private let window: [Float]
    private var real: [Float], imag: [Float], out: [Float], work: [Float]

    init(log2: Int) {
        n = 1 << log2
        self.log2 = vDSP_Length(log2)
        setup = vDSP_create_fftsetup(self.log2, FFTRadix(kFFTRadix2))!
        window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: n, isHalfWindow: false)
        real = .init(repeating: 0, count: n / 2); imag = real; out = real
        work = .init(repeating: 0, count: n)
    }
    deinit { vDSP_destroy_fftsetup(setup) }

    /// Power in each bin, scaled so size doesn't matter.
    func power(_ samples: ArraySlice<Float>) -> [Float] {
        vDSP.multiply(samples, window, result: &work)
        real.withUnsafeMutableBufferPointer { r in
            imag.withUnsafeMutableBufferPointer { i in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                work.withUnsafeBytes {
                    vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(n / 2))
                }
                vDSP_fft_zrip(setup, &split, 1, log2, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &out, 1, vDSP_Length(n / 2))
            }
        }
        var scale = 1 / Float(n * n)
        vDSP_vsmul(out, 1, &scale, &out, 1, vDSP_Length(n / 2))
        return out
    }
}

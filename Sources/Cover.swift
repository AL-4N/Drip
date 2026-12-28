import AppKit
import Metal
import simd

/// Colours taken from a cover.
struct Palette {
    var tint: SIMD3<Float>       // how far the cover leans from grey
    var suitsLight: Bool         // dark art stands out on a pale background
    var glowA: SIMD3<Float>, glowB: SIMD3<Float>
    var lift: Float = 1          // below 1 opens up the shadows of dark art
    var party: [SIMD3<Float>] = [[1, 0.85, 0.4], [0.6, 0.8, 1], [1, 0.6, 0.8]]   // the cover's own brightest colours, for sparks and paper
    static let idle = Palette(tint: .zero, suitsLight: false, glowA: [0.6, 0.65, 0.8], glowB: [0.8, 0.7, 0.6])

    func background(light: Bool) -> SIMD3<Float> {
        let color = SIMD3<Float>(repeating: light ? 0.88 : 0.07) + tint * (light ? 0.22 : 0.14)
        return color.clamped(lowerBound: .zero, upperBound: .one)
    }
}

/// Keeps the small compressed file and decodes only at the size on screen.
struct Cover {
    let data: Data?
    private let name: String
    private(set) var palette = Palette.idle

    init(data: Data?, name: String) {
        self.data = data
        self.name = name
        let n = 40
        var small = [UInt8](repeating: 0, count: n * n * 4)
        small.withUnsafeMutableBytes { draw(side: n, into: $0.baseAddress!, rowBytes: n * 4) }
        palette = Self.readPalette(small, n)
    }

    /// The picture, drawn straight into memory the GPU reads. The fourth channel says
    /// which pixels belong to the subject, once that's known.
    func picture(side: Int, device: MTLDevice, cutout: Cutout?) -> Picture? {
        let row = side * 4
        guard let buffer = device.makeBuffer(length: row * side, options: .storageModeShared) else { return nil }
        draw(side: side, into: buffer.contents(), rowBytes: row)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: side, height: side, mipmapped: false)
        d.storageMode = .shared
        d.usage = .shaderRead
        guard let texture = buffer.makeTexture(descriptor: d, offset: 0, bytesPerRow: row) else { return nil }
        let picture = Picture(cover: self, texture: texture, buffer: buffer, side: side)
        picture.apply(cutout)
        return picture
    }

    private func draw(side n: Int, into memory: UnsafeMutableRawPointer, rowBytes: Int) {
        autoreleasepool {
            guard let context = CGContext(
                data: memory, width: n, height: n, bitsPerComponent: 8, bytesPerRow: rowBytes,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ) else { return }
            let side = CGFloat(n)
            let options = [kCGImageSourceShouldCache: false] as CFDictionary
            if let data, let source = CGImageSourceCreateWithData(data as CFData, options),
               let image = CGImageSourceCreateImageAtIndex(source, 0, options) {
                let w = CGFloat(image.width), h = CGFloat(image.height), scale = side / min(w, h)
                context.interpolationQuality = .high
                context.setFillColor(.black)
                context.fill(CGRect(x: 0, y: 0, width: side, height: side))
                context.draw(image, in: CGRect(x: (side - w * scale) / 2, y: (side - h * scale) / 2,
                                               width: w * scale, height: h * scale))
            } else {
                // No artwork, as with local files: soft pools of colour picked from the title.
                let hue = CGFloat(name.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) % 360 }) / 360
                func color(_ shift: CGFloat, _ s: CGFloat, _ b: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
                    NSColor(hue: (hue + shift).truncatingRemainder(dividingBy: 1), saturation: s, brightness: b, alpha: alpha).cgColor
                }
                context.setFillColor(color(0, 0.75, 0.34))
                context.fill(CGRect(x: 0, y: 0, width: side, height: side))
                for (x, y, r, c, clear) in [(0.18, 0.86, 0.80, color(0.09, 0.62, 1), color(0.09, 0.62, 1, 0)), (0.90, 0.58, 0.62, color(0.86, 0.72, 0.95), color(0.86, 0.72, 0.95, 0)),
                                            (0.36, 0.10, 0.60, color(0.20, 0.55, 0.92), color(0.20, 0.55, 0.92, 0))] {
                    let at = CGPoint(x: side * x, y: side * y)
                    guard let pool = CGGradient(colorsSpace: context.colorSpace, colors: [c, clear] as CFArray, locations: [0, 1]) else { continue }
                    context.drawRadialGradient(pool, startCenter: at, startRadius: 0, endCenter: at, endRadius: side * r, options: [])
                }
            }
        }
    }

    private static func readPalette(_ data: [UInt8], _ side: Int) -> Palette {
        var tint = SIMD3<Float>(repeating: 0), weight: Float = 0
        var light: Float = 0, count: Float = 0
        var total: Float = 0
        var hues = [(sum: SIMD3<Float>, weight: Float)](repeating: (.zero, 0), count: 12)
        for i in 0..<side * side {
            let c = SIMD3<Float>(Float(data[i * 4 + 2]), Float(data[i * 4 + 1]), Float(data[i * 4])) / 255
            total += 0.299 * c.x + 0.587 * c.y + 0.114 * c.z
            let high = c.max(), vivid = high - c.min()
            tint += c * (vivid * vivid + 0.001)
            weight += vivid * vivid + 0.001
            if vivid > 0.08 {
                let h = high == c.x ? (c.y - c.z) / vivid : high == c.y ? 2 + (c.z - c.x) / vivid : 4 + (c.x - c.y) / vivid
                let bin = Int((h + 6) * 2) % 12
                hues[bin].sum += c * vivid * vivid
                hues[bin].weight += vivid * vivid
            }
            if i / side >= side * 3 / 4 {
                light += 0.299 * c.x + 0.587 * c.y + 0.114 * c.z
                count += 1
            }
        }
        tint /= weight
        let grey = SIMD3<Float>(repeating: (tint.x + tint.y + tint.z) / 3)

        // Two glow colours: the strongest hue, and the strongest one well away from it.
        func bright(_ bin: Int) -> SIMD3<Float>? {
            guard hues[bin].weight > 0.4 else { return nil }
            let c = hues[bin].sum / hues[bin].weight
            return simd_mix(c / max(c.max(), 0.01), SIMD3(repeating: 1), SIMD3(repeating: 0.12))
        }
        let ranked = hues.indices.sorted { hues[$0].weight > hues[$1].weight }
        let first = bright(ranked[0]) ?? [0.80, 0.84, 0.95]
        let far = ranked.dropFirst().first { bin in
            let gap = abs(bin - ranked[0])
            return min(gap, 12 - gap) >= 2 && hues[bin].weight > 0.4
        }
        let second = far.flatMap(bright) ?? simd_mix(first, [1, 0.92, 0.82], SIMD3(repeating: 0.6))
        let party = ranked.prefix(6).filter { hues[$0].weight > 0.25 }.compactMap { bin -> SIMD3<Float> in
            let c = hues[bin].sum / hues[bin].weight
            return c / max(c.max(), 0.01)
        } + [first, second, SIMD3(repeating: 1)]
        return Palette(tint: tint - grey, suitsLight: light / count < 0.42, glowA: first, glowB: second,
                       lift: min(max(Foundation.log(0.30) / Foundation.log(min(max(total / Float(side * side), 0.01), 0.9)), 0.5), 1),
                       party: party)
    }
}

/// A decoded cover, ready to draw.
final class Picture {
    let cover: Cover, texture: MTLTexture, side: Int
    private let buffer: MTLBuffer
    private(set) var cutout: Cutout?

    init(cover: Cover, texture: MTLTexture, buffer: MTLBuffer, side: Int) {
        self.cover = cover; self.texture = texture; self.buffer = buffer; self.side = side
    }
    func apply(_ cutout: Cutout?) {
        self.cutout = cutout
        let bytes = buffer.contents().assumingMemoryBound(to: UInt8.self), n = Cutout.side
        guard let mask = cutout?.mask else {
            for i in 0..<side * side { bytes[i * 4 + 3] = 0 }
            return
        }
        // Blended between mask pixels, so the outline stays smooth when it's enlarged.
        let step = Double(n) / Double(side)
        let spots: [(Int, Int, Int)] = (0..<side).map { i in
            let at: Double = max((Double(i) + 0.5) * step - 0.5, 0)
            let low: Int = min(Int(at), n - 1), part: Double = (at - Double(low)) * 256
            return (low, min(low + 1, n - 1), Int(part))
        }
        mask.withUnsafeBufferPointer { m in
            for y in 0..<side {
                let (y0, y1, fy) = spots[y]
                for x in 0..<side {
                    let (x0, x1, fx) = spots[x]
                    let a = Int(m[y0 * n + x0]), b = Int(m[y0 * n + x1]), c = Int(m[y1 * n + x0]), d = Int(m[y1 * n + x1])
                    let top: Int = a * (256 - fx) + b * fx
                    let bottom: Int = c * (256 - fx) + d * fx
                    let blend: Int = (top * (256 - fy) + bottom * fy) >> 16
                    bytes[(y * side + x) * 4 + 3] = UInt8(blend)
                }
            }
        }
    }
}

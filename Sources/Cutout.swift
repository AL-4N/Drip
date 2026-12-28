import AppKit
import Vision

/// Which part of a cover is the person or thing in front.
///
/// Finding it takes about 90 MB for a moment, so a second copy of Drip does the work and
/// quits. The player itself never holds that memory. Everything stays on this Mac.
struct Cutout {
    static let side = 320
    static let flag = "--cutout"
    let mask: [UInt8]

    static func find(in data: Data, _ done: @escaping (Cutout?) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            guard let program = Bundle.main.executableURL else { return done(nil) }
            let helper = Process(), input = Pipe(), output = Pipe()
            helper.executableURL = program
            helper.arguments = [flag]
            helper.standardInput = input
            helper.standardOutput = output
            helper.standardError = FileHandle.nullDevice
            do { try helper.run() } catch { return done(nil) }
            let limit = DispatchWorkItem { helper.terminate() }
            DispatchQueue.global().asyncAfter(deadline: .now() + 15, execute: limit)
            DispatchQueue.global(qos: .utility).async {
                try? input.fileHandleForWriting.write(contentsOf: data)
                try? input.fileHandleForWriting.close()
            }
            let bytes = (try? output.fileHandleForReading.readToEnd()) ?? Data()
            helper.waitUntilExit()
            limit.cancel()
            done(bytes.count == side * side ? Cutout(mask: [UInt8](bytes)) : nil)
        }
    }

    /// What the second copy runs: picture in, mask out. Writes nothing if nothing stands out.
    static func runHelper() {
        signal(SIGPIPE, SIG_IGN)
        guard let data = try? FileHandle.standardInput.readToEnd(), let mask = mask(for: data) else { return }
        try? FileHandle.standardOutput.write(contentsOf: Data(mask))
    }

    static func mask(for data: Data) -> [UInt8]? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let handler = VNImageRequestHandler(cgImage: image), request = VNGenerateForegroundInstanceMaskRequest()
        guard (try? handler.perform([request])) != nil, let found = request.results?.first,
              let pixels = try? found.generateScaledMaskForImage(forInstances: found.allInstances, from: handler) else { return nil }
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixels) else { return nil }
        let w = CVPixelBufferGetWidth(pixels), h = CVPixelBufferGetHeight(pixels), row = CVPixelBufferGetBytesPerRow(pixels)
        let crop = min(w, h), left = (w - crop) / 2, top = (h - crop) / 2
        var mask = [UInt8](repeating: 0, count: side * side), covered = 0
        for y in 0..<side {
            let line = base.advanced(by: (top + y * crop / side) * row).assumingMemoryBound(to: Float.self)
            for x in 0..<side {
                let v = min(max(line[left + x * crop / side], 0), 1)
                mask[y * side + x] = UInt8(v * 255)
                if v > 0.5 { covered += 1 }
            }
        }
        // A speck, or nearly the whole picture, wouldn't read as something in front.
        let share = Double(covered) / Double(side * side)
        return (0.03...0.72).contains(share) ? mask : nil
    }
}

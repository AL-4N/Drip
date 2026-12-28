import Accelerate
import AppKit
import CoreAudio

/// Listens to Spotify's own output (not the microphone) and keeps the last moment of it.
/// Nothing is stored beyond a fraction of a second.
final class SoundTap {
    private static let size = 32_768

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var deviceID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "drip.sound", qos: .userInteractive)
    // Separate from the callback queue: stopping waits for callbacks to finish.
    private let control = DispatchQueue(label: "drip.sound.control")

    private let lock = NSLock()
    private var ring = [Float](repeating: 0, count: size)
    private var written = 0                       // samples received so far
    private var lastSound = Date.distantPast
    private var sampleRate = 48_000.0
    private var lag = 0.0                         // how long sound takes to reach the ear

    private var attempts = 0
    private var nextAttempt = Date.distantPast
    private var wasHearing = false
    private var isConnecting = false

    /// True while sound is actually arriving, not just while the tap exists.
    var isHearing: Bool {
        lock.lock(); defer { lock.unlock() }
        return Date().timeIntervalSince(lastSound) < 1.5
    }
    /// How late sound reaches the ear, as with wireless headphones.
    var delay: Double { lock.lock(); defer { lock.unlock() }; return max(lag - 0.03, 0) }
    var rate: Double { lock.lock(); defer { lock.unlock() }; return sampleRate }

    /// Hands over everything new since `cursor`, in blocks of `hop` samples.
    /// Wireless headphones play late, so the picture is held back by the same amount.
    func read(from cursor: inout Int, hop: Int, _ body: (UnsafeBufferPointer<Float>) -> Void) {
        var block = [Float](repeating: 0, count: hop)
        while true {
            lock.lock()
            let ready = written - Int(max(lag - 0.03, 0) * sampleRate)
            if cursor > ready || cursor < ready - Self.size / 2 { cursor = max(ready - hop, 0) }   // first run, or fell behind
            guard ready - cursor >= hop else { lock.unlock(); return }
            let start = cursor % Self.size, first = min(hop, Self.size - start)
            block.withUnsafeMutableBufferPointer { to in
                ring.withUnsafeBufferPointer { from in
                    memcpy(to.baseAddress!, from.baseAddress! + start, first * 4)
                    if first < hop { memcpy(to.baseAddress! + first, from.baseAddress!, (hop - first) * 4) }      // round the end of the ring
                }
            }
            lock.unlock()
            cursor += hop
            block.withUnsafeBufferPointer(body)
        }
    }

    /// Call regularly while music plays. Connects, and reconnects if only silence
    /// arrives (which is what macOS delivers until access is allowed).
    func keepAlive() {
        let hearing = isHearing
        if hearing != wasHearing { log.notice("\(hearing ? "hearing Spotify" : "silence", privacy: .public)") }
        wasHearing = hearing
        let late = Self.outputLag()
        lock.lock(); lag = late; lock.unlock()
        if hearing { attempts = 0 }
        guard !hearing, !isConnecting, Date() > nextAttempt else { return }
        attempts += 1
        nextAttempt = Date().addingTimeInterval(min(5 * pow(2, Double(attempts - 1)), 60))
        isConnecting = true
        control.async {
            self.stop()
            self.connect()
            DispatchQueue.main.async { self.isConnecting = false }
        }
    }

    private func stop() {
        if let procID {
            AudioDeviceStop(deviceID, procID)
            AudioDeviceDestroyIOProcID(deviceID, procID)
        }
        procID = nil
        if deviceID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(deviceID) }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        deviceID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
    }

    private func connect() {
        let processes = Self.spotifyProcesses()
        guard !processes.isEmpty else { return log.notice("Spotify has no audio process yet") }

        let tap = CATapDescription(stereoMixdownOfProcesses: processes)
        tap.uuid = UUID()
        tap.isPrivate = true
        tap.muteBehavior = .unmuted
        var status = AudioHardwareCreateProcessTap(tap, &tapID)
        guard status == noErr else { return log.error("tap failed \(status)") }

        var format = AudioStreamBasicDescription()
        var bytes = UInt32(MemoryLayout.size(ofValue: format))
        var address = Self.address(kAudioTapPropertyFormat)
        if AudioObjectGetPropertyData(tapID, &address, 0, nil, &bytes, &format) == noErr, format.mSampleRate > 0 {
            lock.lock(); sampleRate = format.mSampleRate; lock.unlock()
        }

        let device: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Drip",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: tap.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: true,
            ]],
        ]
        status = AudioHardwareCreateAggregateDevice(device as CFDictionary, &deviceID)
        guard status == noErr else { return log.error("device failed \(status)") }

        status = AudioDeviceCreateIOProcIDWithBlock(&procID, deviceID, queue) { [weak self] _, input, _, _, _ in
            self?.receive(input)
        }
        guard status == noErr else { return log.error("callback failed \(status)") }
        status = AudioDeviceStart(deviceID, procID)
        log.notice("listening, status \(status), rate \(format.mSampleRate)")
    }

    private func receive(_ input: UnsafePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard let first = buffers.first, let data = first.mData, first.mNumberChannels > 0 else { return }
        let channels = Int(first.mNumberChannels)
        let samples = data.assumingMemoryBound(to: Float.self)
        let frames = Int(first.mDataByteSize) / 4 / channels
        guard frames > 0 else { return }
        var loudest: Float = 0
        vDSP_maxmgv(samples, 1, &loudest, vDSP_Length(frames * channels))
        lock.lock()
        for frame in 0..<frames {
            var sum: Float = 0
            for c in 0..<channels { sum += samples[frame * channels + c] }
            ring[(written + frame) % Self.size] = sum / Float(channels)
        }
        written += frames
        if loudest > 0.00002 { lastSound = Date() }
        lock.unlock()
    }

    // MARK: Core Audio lookups

    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        .init(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func number(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, output: Bool = false) -> UInt32 {
        var key = address(selector, output ? kAudioObjectPropertyScopeOutput : kAudioObjectPropertyScopeGlobal)
        var value: UInt32 = 0, size: UInt32 = 4
        return AudioObjectGetPropertyData(object, &key, 0, nil, &size, &value) == noErr ? value : 0
    }

    /// Seconds between macOS handing sound to the speakers and it being heard.
    private static func outputLag() -> Double {
        let device = number(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice)
        guard device != 0 else { return 0 }
        var key = address(kAudioDevicePropertyNominalSampleRate), rate = 0.0, size: UInt32 = 8
        guard AudioObjectGetPropertyData(device, &key, 0, nil, &size, &rate) == noErr, rate > 0 else { return 0 }
        let frames = number(device, kAudioDevicePropertyLatency, output: true)
            + number(device, kAudioDevicePropertySafetyOffset, output: true)
            + number(device, kAudioDevicePropertyBufferFrameSize, output: true)
        return min(Double(frames) / rate, 0.4)
    }

    private static func spotifyProcesses() -> [AudioObjectID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var list = address(kAudioHardwarePropertyProcessObjectList), bytes: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &list, 0, nil, &bytes) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(bytes) / 4)
        guard AudioObjectGetPropertyData(system, &list, 0, nil, &bytes, &ids) == noErr else { return [] }
        return ids.filter { id in
            var key = address(kAudioProcessPropertyBundleID)
            var name: Unmanaged<CFString>?
            var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(id, &key, 0, nil, &size, &name) == noErr,
                  let bundle = name?.takeRetainedValue() as String? else { return false }
            return bundle.hasPrefix(Spotify.bundleID)
        }
    }
}

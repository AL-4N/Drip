import AppKit
import os

let log = Logger(subsystem: "local.drip.player", category: "app")

struct Track: Equatable {
    var id: String
    var title: String
    var artist: String
    var artwork: URL?
    var duration: Double
}

/// Follows the Spotify desktop app with plain Apple events. No account login needed,
/// and no AppleScript engine to load.
final class Spotify {
    enum Status { case loading, notRunning, needsPermission, nothingPlaying, ready }
    static let bundleID = "com.spotify.client"

    private(set) var status = Status.loading
    private(set) var isPlaying = false
    private(set) var track: Track?
    private(set) var volume = 50, shuffles = false, repeats = false
    var onTrack: ((Track) -> Void)?
    var onChange: (() -> Void)?

    private var isSendingVolume = false
    private let queue = DispatchQueue(label: "drip.spotify")
    private var anchor = (position: 0.0, at: Date())
    private var timer: Timer?, looks = 0
    /// Someone's near the buttons, so volume, shuffle and repeat are worth keeping an eye on.
    var isWatched = false { didSet { if isWatched, !oldValue { looks = 0; refresh() } } }

    var position: Double {
        let p = anchor.position + (isPlaying ? Date().timeIntervalSince(anchor.at) : 0)
        return min(max(p, 0), track?.duration ?? 0)
    }

    func start() {
        // Spotify announces play, pause and skip. The timer catches seeks and restarts.
        DistributedNotificationCenter.default().addObserver(
            forName: .init("com.spotify.client.PlaybackStateChanged"), object: nil, queue: .main
        ) { [weak self] _ in self?.looks = 0; self?.refresh() }
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.refresh() }
        timer?.tolerance = 0.5
        refresh()
    }

    func playPause() { command("PlPs") }
    func next() { command("Next") }
    func previous() { command("Prev") }

    func seek(to seconds: Double) {
        anchor = (seconds, Date())
        set("pPos", NSAppleEventDescriptor(double: seconds))
    }
    func setVolume(_ percent: Int) {
        volume = min(max(percent, 0), 100)
        guard !isSendingVolume else { return }             // a drag moves faster than Spotify needs to hear about it
        isSendingVolume = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [self] in
            isSendingVolume = false
            set("pVol", NSAppleEventDescriptor(int32: Int32(volume)))
        }
    }
    func toggleShuffle() { shuffles.toggle(); onChange?(); set("pShu", NSAppleEventDescriptor(boolean: shuffles)) }
    func toggleRepeat() { repeats.toggle(); onChange?(); set("pRep", NSAppleEventDescriptor(boolean: repeats)) }

    private func set(_ name: String, _ value: NSAppleEventDescriptor) {
        perform { pid in
            let event = Self.event("core", "setd", pid)
            event.setParam(Self.property(name), forKeyword: Self.code("----"))
            event.setParam(value, forKeyword: Self.code("data"))
            _ = try Self.send(event)
        }
    }

    // MARK: Apple events

    private struct Failure: Error { var code: Int }

    private static func code(_ text: String) -> FourCharCode { text.utf8.reduce(0) { $0 << 8 | FourCharCode($1) } }

    private static func event(_ group: String, _ id: String, _ pid: pid_t) -> NSAppleEventDescriptor {
        NSAppleEventDescriptor(eventClass: code(group), eventID: code(id),
                               targetDescriptor: NSAppleEventDescriptor(processIdentifier: pid),
                               returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
    }

    /// "The property called X of (the app, or another property)."
    private static func property(_ name: String, of owner: NSAppleEventDescriptor = .null()) -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode: code("prop")), forKeyword: code("want"))
        record.setDescriptor(NSAppleEventDescriptor(enumCode: code("prop")), forKeyword: code("form"))
        record.setDescriptor(NSAppleEventDescriptor(typeCode: code(name)), forKeyword: code("seld"))
        record.setDescriptor(owner, forKeyword: code("from"))
        return record.coerce(toDescriptorType: code("obj ")) ?? record
    }

    private static func send(_ event: NSAppleEventDescriptor) throws -> NSAppleEventDescriptor {
        let reply: NSAppleEventDescriptor
        do { reply = try event.sendEvent(options: [.waitForReply, .canInteract], timeout: 60) }
        catch { throw Failure(code: (error as NSError).code) }
        if let error = reply.paramDescriptor(forKeyword: code("errn")), error.int32Value != 0 {
            throw Failure(code: Int(error.int32Value))
        }
        return reply
    }

    private static func get(_ name: String, ofTrack: Bool = false, _ pid: pid_t) throws -> NSAppleEventDescriptor {
        let event = event("core", "getd", pid)
        event.setParam(ofTrack ? property(name, of: property("pTrk")) : property(name), forKeyword: code("----"))
        guard let value = try send(event).paramDescriptor(forKeyword: code("----")) else { throw Failure(code: 0) }
        return value
    }

    // MARK: State

    private var pid: pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).first?.processIdentifier
    }

    private func command(_ id: String) { perform { _ = try Self.send(Self.event("spfy", id, $0)) } }

    private func perform(_ work: @escaping (pid_t) throws -> Void) {
        guard let pid else { return }
        queue.async { [weak self] in
            do { try autoreleasepool { try work(pid) } }
            catch { log.error("command failed: \(String(describing: error), privacy: .public)") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self?.looks = 0; self?.refresh() }
        }
    }

    private func refresh() {
        guard let pid else { return apply(.notRunning, playing: false) }
        // Each question is a message there and back that Spotify has to answer too, so the ones that hardly change are asked now and then.
        let known = track, asksAll = isWatched || looks % 5 == 0
        looks += 1
        queue.async { [weak self] in
            autoreleasepool {
                do {
                    let playing = try Self.get("pPlS", pid).enumCodeValue == Self.code("kPSP")
                    let id = try Self.get("ID  ", ofTrack: true, pid).stringValue ?? ""
                    guard !id.isEmpty else { throw Failure(code: 0) }
                    let position = try Self.get("pPos", pid).doubleValue
                    let now = Date()
                    let volume = asksAll ? (try? Self.get("pVol", pid).int32Value).map(Int.init) : nil
                    let shuffles = asksAll ? try? Self.get("pShu", pid).booleanValue : nil, repeats = asksAll ? try? Self.get("pRep", pid).booleanValue : nil
                    var track = known
                    if known?.id != id {
                        track = Track(id: id,
                                      title: try Self.get("pnam", ofTrack: true, pid).stringValue ?? "",
                                      artist: try Self.get("pArt", ofTrack: true, pid).stringValue ?? "",
                                      artwork: (try? Self.get("aUrl", ofTrack: true, pid).stringValue).flatMap { URL(string: $0) },
                                      duration: try Self.get("pDur", ofTrack: true, pid).doubleValue / 1000)
                    }
                    DispatchQueue.main.async {
                        guard let self, let track else { return }
                        let isNew = track.id != self.track?.id
                        self.anchor = (position, now)
                        self.track = track
                        let extras = (volume ?? self.volume, shuffles ?? self.shuffles, repeats ?? self.repeats)
                        let changed = extras != (self.volume, self.shuffles, self.repeats)
                        (self.volume, self.shuffles, self.repeats) = extras
                        self.apply(.ready, playing: playing)
                        if changed { self.onChange?() }
                        if isNew { self.onTrack?(track) }
                    }
                } catch {
                    let code = (error as? Failure)?.code
                    DispatchQueue.main.async {
                        self?.apply(code == -1743 ? .needsPermission : .nothingPlaying, playing: false)
                    }
                }
            }
        }
    }

    private func apply(_ status: Status, playing: Bool) {
        guard self.status != status || isPlaying != playing else { return }
        self.status = status
        isPlaying = playing
        onChange?()
    }
}

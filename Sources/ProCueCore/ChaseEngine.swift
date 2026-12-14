import Foundation

/// All calls are serialized by the owning controller. No clock extrapolation or autonomous retries.
public struct ChaseEngine {
    public enum Mode: String, Sendable { case idle, record, follow }
    public private(set) var mode: Mode = .idle
    public private(set) var currentFrame: Int?
    public private(set) var locked = false
    public private(set) var stopReason: String?
    private var lastAdvance: TimeInterval?
    private var stableFrames = 0
    private var fired = Set<UUID>()
    private var needsChase = false
    public let lossTimeout: TimeInterval = 0.25
    public init() {}
    public func hasFired(_ id: UUID) -> Bool { fired.contains(id) }

    public mutating func arm(_ mode: Mode) -> Bool {
        guard mode != .idle else { return false }
        self.mode = mode; stopReason = nil; fired.removeAll()
        needsChase = mode == .follow
        return true
    }
    public mutating func stop(_ reason: String? = nil) {
        mode = .idle; stopReason = reason; fired.removeAll(); needsChase = false
    }
    public mutating func reset(_ reason: String? = nil) {
        stop(reason); currentFrame = nil; locked = false; stableFrames = 0; lastAdvance = nil
    }
    /// Keep the operator's intent. On reacquisition restore only the cue in effect
    /// at the new position, then resume normal forward crossings.
    public mutating func suspend(_ reason: String) {
        currentFrame = nil; locked = false; stableFrames = 0; lastAdvance = nil
        stopReason = reason
        needsChase = mode == .follow
    }
    /// Refresh output against the next received frame without losing Follow intent.
    public mutating func requestChase() { if mode == .follow { needsChase = true } }
    public mutating func watchdog(now: TimeInterval) {
        guard let lastAdvance, now - lastAdvance >= lossTimeout else { return }
        suspend("Waiting for advancing timecode.")
    }
    public mutating func receive(frame: Int, now: TimeInterval, show: CueShow, bridgedLTCWords: Int = 0) -> [Cue] {
        watchdog(now: now)
        guard let previous = currentFrame else {
            currentFrame = frame; lastAdvance = now; stableFrames = 1
            return []
        }
        let delta = frame - previous
        if delta == 0 { return [] }
        currentFrame = frame; lastAdvance = now
        let verifiedGap = locked && mode == .follow && (1...2).contains(bridgedLTCWords)
            && delta == (bridgedLTCWords + 1) * show.rate.ltcFrameMultiplier
        guard (1...3).contains(delta) || verifiedGap else {
            suspend("Timecode position changed. Waiting for a stable forward signal.")
            currentFrame = frame; lastAdvance = now; stableFrames = 1
            return []
        }
        let wasLocked = locked
        stableFrames += 1; locked = stableFrames >= 3
        if locked { stopReason = nil }
        guard locked, mode == .follow else { return [] }
        if needsChase {
            needsChase = false
            fired.removeAll()
            guard let cue = show.cueAtOrBefore(frame: frame) else { return [] }
            fired.insert(cue.id)
            return [cue]
        }
        guard wasLocked else { return [] }
        // On the first real frame after a verified gap, skip intermediate
        // cues and avoid restarting a slide already playing before the gap.
        if verifiedGap {
            guard let cue = show.cueAtOrBefore(frame: frame),
                  show.playbackFrame(for: cue) > previous, fired.insert(cue.id).inserted else { return [] }
            return [cue]
        }
        let due = show.sortedCues.filter {
            let effective = show.playbackFrame(for: $0)
            return $0.enabled && !fired.contains($0.id) && effective > previous && effective <= frame
        }
        fired.formUnion(due.map(\.id))
        return due
    }
}

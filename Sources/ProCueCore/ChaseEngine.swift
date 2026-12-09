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
    public let lossTimeout: TimeInterval = 0.25
    public init() {}
    public func hasFired(_ id: UUID) -> Bool { fired.contains(id) }

    public mutating func arm(_ mode: Mode) -> Bool {
        guard mode != .idle else { return false }
        self.mode = mode; stopReason = nil; fired.removeAll()
        return true
    }
    public mutating func stop(_ reason: String? = nil) {
        mode = .idle; stopReason = reason; fired.removeAll()
    }
    public mutating func reset(_ reason: String? = nil) {
        stop(reason); currentFrame = nil; locked = false; stableFrames = 0; lastAdvance = nil
    }
    /// Keep the operator's intent and already-fired cues across pauses or seeks.
    /// Reacquisition establishes a new position; missed cues are never caught up.
    public mutating func suspend(_ reason: String) {
        currentFrame = nil; locked = false; stableFrames = 0; lastAdvance = nil
        stopReason = reason
    }
    public mutating func watchdog(now: TimeInterval) {
        guard let lastAdvance, now - lastAdvance >= lossTimeout else { return }
        suspend("Waiting for advancing timecode.")
    }
    public mutating func receive(frame: Int, now: TimeInterval, show: CueShow) -> [Cue] {
        watchdog(now: now)
        guard let previous = currentFrame else {
            currentFrame = frame; lastAdvance = now; stableFrames = 1
            return []
        }
        let delta = frame - previous
        if delta == 0 { return [] }
        currentFrame = frame; lastAdvance = now
        guard (1...3).contains(delta) else {
            suspend("Timecode position changed. Waiting for a stable forward signal.")
            currentFrame = frame; lastAdvance = now; stableFrames = 1
            return []
        }
        let wasLocked = locked
        stableFrames += 1; locked = stableFrames >= 3
        if locked { stopReason = nil }
        guard wasLocked, locked, mode == .follow else { return [] }
        let due = show.sortedCues.filter {
            let effective = $0.frame + show.playbackOffsetFrames
            return $0.enabled && !fired.contains($0.id) && effective > previous && effective <= frame
        }
        fired.formUnion(due.map(\.id))
        return due
    }
}

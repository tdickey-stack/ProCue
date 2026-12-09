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

    public mutating func arm(_ mode: Mode) -> Bool {
        guard locked, currentFrame != nil else { return false }
        self.mode = mode; stopReason = nil; fired.removeAll()
        return true
    }
    public mutating func stop(_ reason: String? = nil) {
        mode = .idle; stopReason = reason; fired.removeAll()
    }
    public mutating func reset(_ reason: String? = nil) {
        stop(reason); currentFrame = nil; locked = false; stableFrames = 0; lastAdvance = nil
    }
    public mutating func watchdog(now: TimeInterval) {
        guard let lastAdvance, now - lastAdvance >= lossTimeout else { return }
        reset("Timecode stopped or was lost. Restore timecode, then arm again.")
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
            locked = false; stableFrames = 1
            stop("Timecode jumped or reversed. Locate before the next cue, then arm again.")
            return []
        }
        stableFrames += 1; locked = stableFrames >= 3
        guard locked, mode == .follow else { return [] }
        let due = show.sortedCues.filter {
            let effective = $0.frame + show.playbackOffsetFrames
            return $0.enabled && !fired.contains($0.id) && effective > previous && effective <= frame
        }
        fired.formUnion(due.map(\.id))
        return due
    }
}

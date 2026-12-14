import Foundation

/// A playback cursor beside the real decoder. Only a locked, advancing LTC
/// frame can move the anchor or extend the deadline. Estimates never enter
/// the rate detector, lock acquisition, or recording path.
public struct LTCFreewheel {
    private struct Anchor {
        let frame: Int
        let time: TimeInterval
        let rate: FrameRate
        let duration: Int
        func position(at now: TimeInterval) -> Int {
            frame + Int((max(0, now - time) * rate.fps).rounded(.down))
        }
    }
    public enum Step {
        case idle
        case running(tenthsLeft: Int, cue: Cue?)
        case expired
    }

    private var anchor: Anchor?
    /// Also holds a small lead while the returning real clock catches up.
    public private(set) var cursor: Int?
    public private(set) var running = false
    public init() {}
    public mutating func reset() { self = Self() }

    /// A seek or frozen source is positive evidence against continuing the
    /// previous clock. Allow a few words of arrival jitter during relock.
    public func agrees(with frame: Int, at time: TimeInterval) -> Bool {
        guard let anchor else { return true }
        guard frame > anchor.frame else { return false }
        return abs(frame - anchor.position(at: time)) <= 3 * anchor.rate.ltcFrameMultiplier
    }

    /// On handoff, skip anything already crossed, including when the real
    /// clock is just behind the estimate. Normal chase handles actual seeks.
    public mutating func synchronize(frame: Int, at time: TimeInterval, show: CueShow,
                                     seconds: Int, receivedCues: [Cue]) -> [Cue] {
        guard seconds > 0 else { reset(); return receivedCues }
        let previous = cursor
        anchor = Anchor(frame: frame, time: time, rate: show.rate, duration: seconds)
        running = false
        cursor = nil
        guard let previous else { return receivedCues }
        if frame < previous { cursor = previous; return [] }
        guard let latest = show.cueAtOrBefore(frame: frame),
              show.playbackFrame(for: latest) > previous else { return [] }
        return [latest]
    }

    public mutating func advance(now: TimeInterval, show: CueShow) -> Step {
        guard let anchor else { return .idle }
        let remaining = anchor.time + Double(anchor.duration) - now
        guard remaining > 0, show.rate == anchor.rate else { reset(); return .expired }
        // Leave the next LTC word a half-word of scheduling tolerance. Start
        // from the last label's host time, so this grace never adds to the limit.
        guard now - anchor.time >= 1.5 / anchor.rate.ltcRate.fps else { return .idle }
        let frame = anchor.position(at: now)
        guard frame < show.rate.framesPerDay else { reset(); return .expired }
        running = true
        let previous = cursor ?? anchor.frame
        let tenths = Int((remaining * 10).rounded(.up))
        guard frame > previous else { return .running(tenthsLeft: tenths, cue: nil) }
        cursor = frame
        // A delayed timer tick must never play a backlog of stale cues.
        let latest = show.cueAtOrBefore(frame: frame)
        let due = latest.flatMap { show.playbackFrame(for: $0) > previous ? $0 : nil }
        return .running(tenthsLeft: tenths, cue: due)
    }
}

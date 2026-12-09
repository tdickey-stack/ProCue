import Foundation

/// A monotonic transport, independent of the UI timer and of wall-clock changes.
/// Pausing preserves fractional frames; locating always stops the clock.
public struct InternalTimecodeClock: Sendable {
    private var position = 0.0
    private var startedAt: Double?
    public var isRunning: Bool { startedAt != nil }

    public init() {}
    public mutating func start(now: Double) {
        guard startedAt == nil else { return }
        startedAt = now
    }
    public mutating func pause(now: Double, rate: FrameRate) {
        position = elapsedFrames(now: now, rate: rate)
        startedAt = nil
    }
    public mutating func locate(frame: Int, rate: FrameRate) {
        startedAt = nil
        position = Double(((frame % rate.framesPerDay) + rate.framesPerDay) % rate.framesPerDay)
    }
    public func frame(now: Double, rate: FrameRate) -> Int {
        Int(elapsedFrames(now: now, rate: rate).rounded(.down)) % rate.framesPerDay
    }
    private func elapsedFrames(now: Double, rate: FrameRate) -> Double {
        position + (startedAt.map { max(0, now - $0) * rate.fps } ?? 0)
    }
}

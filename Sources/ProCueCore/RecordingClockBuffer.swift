import Foundation

/// Keep decoded labels until the signal's rate is verified. Never extrapolate a
/// stopped clock or turn a wall-clock delay into a guessed timecode.
public struct RecordingClockSample: Equatable, Sendable {
    public enum Value: Equatable, Sendable {
        case internalFrame(Int, FrameRate)
        case ltc(hours: Int, minutes: Int, seconds: Int, frames: Int, drop: Bool)
    }
    public let hostTime: Double
    public let value: Value
    public init(hostTime: Double, value: Value) { self.hostTime = hostTime; self.value = value }
    public func frame(at rate: FrameRate) -> Int? {
        switch value {
        case let .internalFrame(frame, originalRate):
            return originalRate == rate && (0..<rate.framesPerDay).contains(frame) ? frame : nil
        case let .ltc(hours, minutes, seconds, frames, drop):
            guard drop == rate.isDrop else { return nil }
            return try? rate.frameNumberFromLTC(hours: hours, minutes: minutes, seconds: seconds, frames: frames)
        }
    }
}

public struct RecordingClockBuffer {
    public private(set) var segmentID = UUID()
    private var samples: [RecordingClockSample] = []
    private var wasDuplicateFrame = false
    public init() {}
    public mutating func reset() { samples.removeAll(); segmentID = UUID(); wasDuplicateFrame = false }

    /// Returns true for a new signal segment (including a seek). A rate is only
    /// supplied after measurement, so auto detection can retain the initial labels.
    @discardableResult public mutating func append(_ sample: RecordingClockSample, verifiedRate: FrameRate?) -> Bool {
        var startsSegment = samples.isEmpty
        var isDuplicateFrame = false
        if let last = samples.last {
            let gap = sample.hostTime - last.hostTime
            startsSegment = gap <= 0 || gap >= 0.25
            if let rate = verifiedRate, let previous = last.frame(at: rate), let current = sample.frame(at: rate) {
                isDuplicateFrame = current == previous
                if isDuplicateFrame { startsSegment = startsSegment || !wasDuplicateFrame }
                else if !(1...3).contains(current - previous) { startsSegment = true }
            }
        }
        if startsSegment { reset() }
        wasDuplicateFrame = isDuplicateFrame
        samples.append(sample)
        if samples.count > 512 { samples.removeFirst(samples.count - 512) }
        return startsSegment
    }

    /// Matches the most recently received decoded frame at the moment of the API
    /// event. A click without recent timecode has no reliable timestamp.
    public func sample(at hostTime: Double) -> RecordingClockSample? {
        guard let sample = samples.last(where: { $0.hostTime <= hostTime }), hostTime - sample.hostTime < 0.25 else { return nil }
        return sample
    }
    private func verifiedSamples(at rate: FrameRate) -> [(RecordingClockSample, Int)] {
        var result: [(RecordingClockSample, Int)] = []
        for sample in samples {
            guard let frame = sample.frame(at: rate) else { result.removeAll(); continue }
            if let previous = result.last, !(1...3).contains(frame - previous.1) { result.removeAll() }
            result.append((sample, frame))
        }
        return result
    }
    public func firstVerified(at rate: FrameRate) -> (sample: RecordingClockSample, frame: Int)? {
        guard let first = verifiedSamples(at: rate).first else { return nil }
        return (first.0, first.1)
    }
    public func resolve(_ sample: RecordingClockSample, at rate: FrameRate) -> Int? {
        verifiedSamples(at: rate).first { $0.0 == sample }?.1
    }
}

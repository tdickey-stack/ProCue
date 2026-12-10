import Foundation

public enum TimelineEditMode: String, CaseIterable, Identifiable, Sendable {
    case slip = "Slip", grid = "Grid"
    public var id: Self { self }
}

public enum NoteSubdivision: String, Codable, CaseIterable, Identifiable, Sendable {
    case bar, whole, half, quarter, eighth, sixteenth, thirtySecond, eighthTriplet, sixteenthTriplet
    public var id: Self { self }
    public var title: String {
        switch self {
        case .bar: "1 bar"
        case .whole: "1/1"
        case .half: "1/2"
        case .quarter: "1/4"
        case .eighth: "1/8"
        case .sixteenth: "1/16"
        case .thirtySecond: "1/32"
        case .eighthTriplet: "1/8 triplet"
        case .sixteenthTriplet: "1/16 triplet"
        }
    }
    public func quarterNotes(beatsPerBar: Int) -> Double {
        switch self {
        case .bar: Double(beatsPerBar)
        case .whole: 4
        case .half: 2
        case .quarter: 1
        case .eighth: 0.5
        case .sixteenth: 0.25
        case .thirtySecond: 0.125
        case .eighthTriplet: 1.0 / 3
        case .sixteenthTriplet: 1.0 / 6
        }
    }
}

public struct TimelineGridSettings: Codable, Equatable, Sendable {
    public var bpm: Double
    public var originFrame: Int
    /// Quarter-note beats per bar. BPM is always quarter notes per minute.
    public var beatsPerBar: Int
    public var subdivision: NoteSubdivision
    public init(bpm: Double = 120, originFrame: Int, beatsPerBar: Int = 4, subdivision: NoteSubdivision = .quarter) {
        self.bpm = bpm; self.originFrame = originFrame; self.beatsPerBar = beatsPerBar; self.subdivision = subdivision
    }
    public func validate(rate: FrameRate) throws {
        guard bpm.isFinite, (20...400).contains(bpm), (1...12).contains(beatsPerBar),
              (0..<rate.framesPerDay).contains(originFrame) else {
            throw ProCueError.api("Use a BPM from 20 to 400, 1–12 quarter-note beats per bar, and a valid Beat 1 timecode.")
        }
    }
    public func framesPerStep(rate: FrameRate) -> Double {
        rate.fps * 60 / bpm * subdivision.quarterNotes(beatsPerBar: beatsPerBar)
    }
    /// Calculate every grid point from the absolute musical origin, never by
    /// accumulating rounded frames. Fractional and drop-frame rates do not drift.
    public func frame(atStep step: Int, rate: FrameRate) -> Int {
        Int((Double(originFrame) + Double(step) * framesPerStep(rate: rate)).rounded())
    }
    public func snappedFrame(_ proposed: Int, rate: FrameRate, upperBound: Int) throws -> Int {
        try validate(rate: rate)
        let step = framesPerStep(rate: rate)
        let lower = Int(ceil(-Double(originFrame) / step))
        let upper = Int(floor(Double(upperBound - originFrame) / step))
        guard lower <= upper else { throw ProCueError.api("There is no grid point inside the timecode day.") }
        let index = Int((Double(proposed - originFrame) / step).rounded())
        return min(upperBound, max(0, frame(atStep: min(upper, max(lower, index)), rate: rate)))
    }
    public func nudgedFrame(_ frame: Int, direction: Int, rate: FrameRate, upperBound: Int) throws -> Int {
        try validate(rate: rate)
        let index = Double(frame - originFrame) / framesPerStep(rate: rate)
        // An off-grid cue moves to the next/previous line; an on-grid cue advances one step.
        var step = direction > 0 ? Int(floor(index)) : Int(ceil(index))
        while direction > 0 ? self.frame(atStep: step, rate: rate) <= frame : self.frame(atStep: step, rate: rate) >= frame {
            step += direction > 0 ? 1 : -1
        }
        let result = self.frame(atStep: step, rate: rate)
        guard (0...upperBound).contains(result) else { throw ProCueError.api("This move is outside the timecode day.") }
        return result
    }
}

extension SlideTarget {
    /// A playlist occurrence and its arrangement have an independent tempo/origin.
    public var timelineSongKey: String {
        [presentationID, arrangementID ?? "master", playlist?.playlistID ?? "library", playlist?.itemID ?? "library"]
            .map { $0.lowercased() }.joined(separator: "/")
    }
}

extension CueShow {
    public var lastEditableFrame: Int { rate.framesPerDay - 1 - max(0, playbackOffsetFrames) }
    public func timelineGrid(for target: SlideTarget) -> TimelineGridSettings {
        timelineGrids?[target.timelineSongKey] ?? TimelineGridSettings(originFrame: cues.filter {
            $0.target.timelineSongKey == target.timelineSongKey
        }.map(\.frame).min() ?? 0)
    }
    public func movingTimelineCue(_ original: Cue, to frame: Int, expectedRate: FrameRate) throws -> Self {
        guard rate == expectedRate, let index = cues.firstIndex(where: { $0.id == original.id }), cues[index] == original else {
            throw ProCueError.api("This cue changed while you were dragging. Select it again and retry.")
        }
        guard (0...lastEditableFrame).contains(frame) else { throw ProCueError.api("Keep the cue inside the 24-hour timecode day, including its playback offset.") }
        guard frame != original.frame else { return self }
        guard !original.enabled || !cues.contains(where: { $0.id != original.id && $0.enabled && $0.frame == frame }) else {
            throw ProCueError.api("Another enabled cue already uses this timecode. Choose a different frame.")
        }
        var result = self
        // Pin the initial Beat 1 before moving the first cue, even in Slip mode.
        if result.timelineGrids == nil { result.timelineGrids = [:] }
        result.timelineGrids?[original.target.timelineSongKey] = timelineGrid(for: original.target)
        result.cues[index].frame = frame
        try result.validate()
        return result
    }
}

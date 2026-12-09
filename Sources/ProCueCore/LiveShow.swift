import Foundation

extension CueShow {
    public func cueAtOrBefore(frame: Int) -> Cue? {
        sortedCues.last { $0.enabled && $0.frame + playbackOffsetFrames <= frame }
    }
    public func cueAfter(frame: Int) -> Cue? {
        sortedCues.first { $0.enabled && $0.frame + playbackOffsetFrames > frame }
    }

    /// A section ends after its last enabled cue. The current cue remains visible
    /// in its collapsed heading; the next section opens as it comes up.
    public func expandedSections(at frame: Int) -> Set<UUID> {
        let sections = cueSections
        let current = cueAtOrBefore(frame: frame), next = cueAfter(frame: frame)
        var result = Set<UUID>()
        if let current, let section = sections.first(where: { $0.cues.contains(where: { $0.id == current.id }) }),
           let last = section.cues.last(where: \.enabled), frame <= last.frame + playbackOffsetFrames {
            result.insert(section.id)
        }
        if let next, let section = sections.first(where: { $0.cues.contains(where: { $0.id == next.id }) }) {
            let untilNext = next.frame + playbackOffsetFrames - frame
            if result.isEmpty || untilNext <= Int((5 * rate.fps).rounded()) { result.insert(section.id) }
        }
        return result
    }

    public func nextCueCountdown(at frame: Int) -> String? {
        guard let next = cueAfter(frame: frame) else { return nil }
        // Duration uses real elapsed time, not SMPTE labels (especially for DF).
        let tenths = Int((Double(next.frame + playbackOffsetFrames - frame) / rate.fps * 10).rounded(.up))
        let seconds = tenths / 10
        if seconds >= 3600 { return String(format: "%02d:%02d:%02d.%d", seconds / 3600, seconds / 60 % 60, seconds % 60, tenths % 10) }
        return String(format: "%02d:%02d.%d", seconds / 60, seconds % 60, tenths % 10)
    }
}

public struct RecordingRange: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let song: String
    public let firstFrame: Int
    public let lastFrame: Int
    public let cueCount: Int
}

/// Snapshot at Record-arm time, so new cues from this take never conflict with
/// themselves. Approval preserves existing cues; nothing is overwritten.
public struct RecordingRangeGuard {
    private var ranges: [RecordingRange] = []
    private var approved = Set<UUID>()
    public init() {}
    public mutating func begin(show: CueShow) {
        approved.removeAll()
        ranges = show.cueSections.map {
            RecordingRange(id: $0.id, song: $0.name, firstFrame: $0.cues[0].frame,
                           lastFrame: $0.cues[$0.cues.count - 1].frame, cueCount: $0.cues.count)
        }
    }
    public mutating func approve(_ range: RecordingRange) { approved.insert(range.id) }
    public func conflict(at frame: Int, lookahead: Int = 0) -> RecordingRange? {
        ranges.first { !approved.contains($0.id) && frame <= $0.lastFrame && frame + lookahead >= $0.firstFrame }
    }
}

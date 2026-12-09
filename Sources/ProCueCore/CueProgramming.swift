import Foundation

public struct CueSection: Identifiable, Sendable {
    public var id: UUID { cues[0].id }
    public let presentationID: String
    public let name: String
    public var cues: [Cue]
}

extension CueShow {
    /// Consecutive presentation sections keep the show in chronological order,
    /// including when a song returns later in the show.
    public var cueSections: [CueSection] {
        var sections: [CueSection] = []
        for cue in sortedCues {
            if sections.last?.presentationID == cue.target.presentationID {
                sections[sections.count - 1].cues.append(cue)
            } else {
                sections.append(CueSection(presentationID: cue.target.presentationID,
                                           name: cue.target.presentationName, cues: [cue]))
            }
        }
        return sections
    }

    public func addingManualCue(label: String, timecode: String, target: SlideTarget) throws -> Self {
        let frame = try Timecode(timecode, rate: rate).frameNumber
        var result = self
        result.cues.append(Cue(label: label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              ? "Slide \(target.slideIndex + 1)" : label, frame: frame, target: target))
        try result.validate()
        return result
    }
}

/// ProPresenter reports our own commands on the same stream as operator clicks.
/// Consume only matching acknowledgements, once, within a short response window.
public struct RecordingEchoFilter {
    private struct Entry { let target: SlideTarget; let sentAt: TimeInterval }
    private var pending: [Entry] = []
    public init() {}
    public mutating func reset() { pending.removeAll() }
    public mutating func sent(_ target: SlideTarget, at now: TimeInterval) {
        pending.removeAll { now - $0.sentAt > 2 }
        pending.append(Entry(target: target, sentAt: now))
    }
    public mutating func consume(presentationID: String, slideIndex: Int, at now: TimeInterval) -> Bool {
        pending.removeAll { now - $0.sentAt > 2 }
        guard let index = pending.firstIndex(where: {
            $0.target.presentationID == presentationID && $0.target.slideIndex == slideIndex
        }) else { return false }
        // An acknowledgement of a later queued command supersedes earlier ones
        // when ProPresenter coalesces status updates.
        pending.removeFirst(index + 1)
        return true
    }
}

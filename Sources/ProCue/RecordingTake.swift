import Foundation
import ProCueCore

enum RecordingTakeKind: String, CaseIterable, Identifiable {
    case punchIn = "Punch In", newTake = "New Take", addCues = "Add Cues"
    var id: Self { self }
    var undoName: String { self == .addCues ? "Record Cues" : rawValue }
    var menuTitle: String {
        switch self {
        case .punchIn: "Punch In (replace section)"
        case .newTake: "New Take (replace song)"
        case .addCues: "Add Cues (keep existing)"
        }
    }
}

struct RecordingTakeSnapshot {
    let presentation: Presentation
    let show: CueShow
    var cues: [Cue] { show.cues.filter { $0.target.presentationID == presentation.id.uuid } }
}

struct RecordingTakeSession {
    let request: RecordingTakeSnapshot
    let kind: RecordingTakeKind
    let identity: RecordingSongIdentity
    let originalIDs: Set<UUID>
    var replacedSong = false
    private var segmentID: UUID?
    private var start = 0
    private var end = 0
    private var hasCapture = false
    private var lastFrame: Int?
    private var resumeAtCurrentFrame = false

    init(request: RecordingTakeSnapshot, kind: RecordingTakeKind) throws {
        guard let first = request.presentation.slides.first(where: \.enabled) else {
            throw ProCueError.api("The selected arrangement has no enabled slides.")
        }
        self.request = request; self.kind = kind
        identity = RecordingSongIdentity(try request.presentation.target(at: first.index))
        originalIDs = Set(request.cues.map(\.id))
    }
    mutating func advance(frame: Int, firstVerifiedFrame: Int, segmentID: UUID) throws {
        guard kind == .punchIn else { return }
        if let lastFrame, frame < lastFrame {
            throw ProCueError.api("Timecode moved backward. Punch In stopped; start another punch at the new position. Undo restores this punch.")
        }
        if self.segmentID != segmentID || resumeAtCurrentFrame {
            self.segmentID = segmentID; start = resumeAtCurrentFrame ? frame : firstVerifiedFrame; hasCapture = false
            resumeAtCurrentFrame = false
        }
        end = frame; lastFrame = frame
    }
    mutating func pauseForOverlap() { resumeAtCurrentFrame = true; hasCapture = false }
    mutating func markCapture() {
        hasCapture = true
        if kind == .newTake { replacedSong = true }
    }
    func removalIDs(includingNewCapture: Bool = false) -> Set<UUID> {
        if kind == .newTake { return replacedSong ? [] : originalIDs }
        guard kind == .punchIn, segmentID != nil, hasCapture || includingNewCapture else { return [] }
        return Set(request.cues.filter { (start...max(start, end)).contains($0.frame) }.map(\.id))
    }
}

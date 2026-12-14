import Foundation
import ProCueCore

enum RecordingTakeKind: String, CaseIterable, Identifiable {
    case addCues = "Add Cues", replaceSlides = "Replace Slides", overwriteSection = "Overwrite Section"
    var id: Self { self }
    var undoName: String { self == .addCues ? "Record Cues" : rawValue }
    var menuTitle: String {
        switch self {
        case .addCues: "Add Cues (keep existing)"
        case .replaceSlides: "Replace Slides (only slides you trigger)"
        case .overwriteSection: "Overwrite Section (including blank sections)"
        }
    }
    var detail: String {
        switch self {
        case .addCues: "Adds cues without replacing existing cues."
        case .replaceSlides: "Replaces previous cues for each slide you trigger. Untouched slides stay unchanged."
        case .overwriteSection: "Erases old cues between Record and Stop, even with no slide inputs. Timecode gaps are preserved."
        }
    }
}

struct RecordingTakeSnapshot {
    let presentation: Presentation
    let show: CueShow
    var identity: RecordingSongIdentity { RecordingSongIdentity(presentation) }
    var cues: [Cue] { show.cues.filter { RecordingSongIdentity($0.target) == identity } }
}

struct RecordingTakeSession {
    let request: RecordingTakeSnapshot
    let kind: RecordingTakeKind
    let identity: RecordingSongIdentity
    let originalIDs: Set<UUID>
    private let originalCues: [Cue]
    private var segmentID: UUID?
    private var start = 0
    private var end = 0
    private var lastFrame: Int?
    private var resumeAtCurrentFrame = false

    init(request: RecordingTakeSnapshot, kind: RecordingTakeKind) throws {
        guard request.presentation.slides.contains(where: \.enabled) else {
            throw ProCueError.api("The selected arrangement has no enabled slides.")
        }
        self.request = request; self.kind = kind; identity = request.identity
        originalCues = request.cues
        originalIDs = Set(originalCues.map(\.id))
    }
    mutating func advance(frame: Int, firstVerifiedFrame: Int, segmentID: UUID) throws {
        guard kind == .overwriteSection else { return }
        if let lastFrame, frame < lastFrame {
            throw ProCueError.api("Timecode moved backward. Overwrite Section stopped; start recording again at the new position. Undo restores this pass.")
        }
        if self.segmentID != segmentID || resumeAtCurrentFrame {
            self.segmentID = segmentID; start = resumeAtCurrentFrame ? frame : firstVerifiedFrame
            resumeAtCurrentFrame = false
        }
        end = frame; lastFrame = frame
    }
    mutating func pauseForOverlap() { resumeAtCurrentFrame = true }

    /// Only original cues inside the current verified segment are erased. Cues
    /// captured during this pass survive later clock ticks, and gaps are not swept.
    func sectionRemovalIDs() -> Set<UUID> {
        guard kind == .overwriteSection, segmentID != nil else { return [] }
        return Set(originalCues.filter { (start...max(start, end)).contains($0.frame) }.map(\.id))
    }
    /// Use slide position within the exact song/arrangement/playlist occurrence,
    /// never its old timecode. Include this pass's cues so the latest input wins.
    func slideRemovalIDs(for target: SlideTarget, in show: CueShow) -> Set<UUID> {
        guard kind == .replaceSlides, RecordingSongIdentity(target) == identity else { return [] }
        return Set(show.cues.filter {
            RecordingSongIdentity($0.target) == identity && $0.target.slideIndex == target.slideIndex
        }.map(\.id))
    }
}

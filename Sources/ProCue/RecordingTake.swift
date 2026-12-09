import SwiftUI
import ProCueCore

enum RecordingTakeKind: String, CaseIterable, Identifiable {
    case punchIn = "Punch In", newTake = "New Take", addCues = "Add Cues"
    var id: Self { self }
    var undoName: String { self == .addCues ? "Record Cues" : rawValue }
}

struct RecordingTakeRequest: Identifiable {
    let id = UUID()
    let presentation: Presentation
    let show: CueShow
    var cues: [Cue] { show.cues.filter { $0.target.presentationID == presentation.id.uuid } }
    var appearances: Int { show.cueSections.filter { $0.presentationID == presentation.id.uuid }.count }
}

struct RecordingTakeSession {
    let request: RecordingTakeRequest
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

    init(request: RecordingTakeRequest, kind: RecordingTakeKind) throws {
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

struct RecordingTakeSheet: View {
    @ObservedObject var model: AppModel
    let request: RecordingTakeRequest
    @State private var kind: RecordingTakeKind = .punchIn
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Record existing song").font(.title2.bold())
            Text(request.presentation.id.name).font(.headline).lineLimit(2)
            Text("\(request.cues.count) existing cues · \(request.presentation.arrangementName)")
                .font(.subheadline).foregroundStyle(.secondary)
            Picker("Recording behavior", selection: $kind) {
                ForEach(RecordingTakeKind.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            Group {
                switch kind {
                case .punchIn:
                    Text("Replace this song’s cues from where recording begins until you press Stop. Cues before and after that section stay in place.")
                    Text("The first new cue starts replacement. No opening slide is added automatically. Timecode gaps are preserved; a backward seek stops the punch.")
                case .newTake:
                    Text("Replace all \(request.cues.count) existing cues for this song with a fresh recording. Start the song from the beginning.")
                    Text("The old cues stay until the first valid new cue is captured.\(request.appearances > 1 ? " This includes all \(request.appearances) appearances of this song." : "") Disabled cues are included.")
                case .addCues:
                    Text("Keep the existing cues and add new ones alongside them. Both sets remain active during playback.")
                    Text("Use Punch In to correct a section without duplicate cues. Overlap protection still applies to Add Cues.")
                }
            }.font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text("Stop recording, then Undo to restore the previous cues.").font(.system(size: 11))
            HStack {
                Button("Cancel", role: .cancel) { model.pendingRecordingRequest = nil }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Arm \(kind.rawValue)") { model.confirmRecording(request, kind: kind) }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 430)
    }
}

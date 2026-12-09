import SwiftUI
import ProCueCore

struct SongTimecodeShift: Identifiable {
    var id: String { presentationID }
    let presentationID: String
    let name: String
    let cues: [Cue]
    let rate: FrameRate
    let sectionCount: Int
    var firstFrame: Int { cues.map(\.frame).min() ?? 0 }
}

extension AppModel {
    var canShiftSong: Bool { canDeleteSelection && selectedSongID != nil }
    func beginShiftingSong() {
        guard canShiftSong, let selectedSongID else { return }
        let cues = show.cues.filter { $0.target.presentationID == selectedSongID }
        guard let first = cues.first else { return }
        showingSetup = false
        shiftingSong = SongTimecodeShift(presentationID: selectedSongID, name: first.target.presentationName, cues: cues,
                                         rate: show.rate, sectionCount: show.cueSections.filter { $0.presentationID == selectedSongID }.count)
    }
    func shiftSong(_ request: SongTimecodeShift, from: String, to: String) throws {
        guard canEditShow else { throw ProCueError.api("Unlock the show and stop recording or following before shifting cues.") }
        guard show.rate == request.rate, show.cues.filter({ $0.target.presentationID == request.presentationID }) == request.cues else {
            throw ProCueError.api("This song’s cues changed. Close the dialog and select the song again.")
        }
        let candidate = try show.shiftingSong(request.presentationID, from: from, to: to)
        guard candidate != show else { return }
        performShowEdit("Shift Song Timecode") {
            show = candidate
            selectedCue = nil; selectedSongID = request.presentationID
            resetCueIndicators()
        }
        log("Shifted \(request.name) from \(from) to \(to).")
    }
}

struct SongTimecodeSheet: View {
    @ObservedObject var model: AppModel
    let request: SongTimecodeShift
    @Environment(\.dismiss) private var dismiss
    @State private var from: String
    @State private var to: String
    @State private var error: String?
    @FocusState private var toFocused: Bool
    init(model: AppModel, request: SongTimecodeShift) {
        self.model = model; self.request = request
        let first = Timecode(frameNumber: request.firstFrame, rate: request.rate).description
        _from = State(initialValue: first); _to = State(initialValue: first)
    }
    private var candidate: CueShow? { try? model.show.shiftingSong(request.presentationID, from: from, to: to) }
    private var movedCues: [Cue] { candidate?.sortedCues.filter { $0.target.presentationID == request.presentationID } ?? [] }
    private var overlappingSongs: [String] {
        guard let first = movedCues.first, let last = movedCues.last else { return [] }
        return Set(model.show.cues.filter {
            $0.target.presentationID != request.presentationID && (first.frame...last.frame).contains($0.frame)
        }.map { $0.target.presentationName }).sorted()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Shift Song Timecode").font(.title2.bold())
            Text(request.name).font(.headline)
            Text("Move all \(request.cues.count) cues together. Cue spacing, slides, and arrangements stay the same.")
                .font(.callout).foregroundStyle(.secondary)
            if request.sectionCount > 1 {
                Text("Includes all \(request.sectionCount) appearances of this presentation in the show.").font(.callout).foregroundStyle(.orange)
            }
            HStack {
                Text("Shift from").frame(width: 90, alignment: .leading)
                TextField("Old song start", text: $from).font(.system(.body, design: .monospaced)).accessibilityLabel("Old song start timecode")
                Text(request.rate.title).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Text("Shift to").frame(width: 90, alignment: .leading)
                TextField("New song start", text: $to).font(.system(.body, design: .monospaced)).focused($toFocused).accessibilityLabel("New song start timecode")
            }
            Text("Enter the song’s old and new start times. “Shift from” is prefilled with the first cue; change it if the song starts earlier.")
                .font(.callout).foregroundStyle(.secondary)
            if let first = movedCues.first, let last = movedCues.last {
                Text("New cue range: \(Timecode(frameNumber: first.frame, rate: request.rate).description) – \(Timecode(frameNumber: last.frame, rate: request.rate).description)")
                    .font(.system(.callout, design: .monospaced)).foregroundStyle(.mint)
            }
            if !overlappingSongs.isEmpty {
                Text("The new range overlaps cues from: \(overlappingSongs.joined(separator: ", ")).")
                    .font(.callout).foregroundStyle(.orange)
            }
            if let error { Text(error).font(.callout).foregroundStyle(.red) }
            HStack {
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Shift Cues") {
                    do { try model.shiftSong(request, from: from, to: to); dismiss() }
                    catch { self.error = error.localizedDescription }
                }.keyboardShortcut(.defaultAction).disabled(!model.canEditShow || from == to)
            }
        }.textFieldStyle(.roundedBorder).padding(26).frame(width: 560)
            .onAppear { toFocused = true }
    }
}

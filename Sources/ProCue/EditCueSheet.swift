import SwiftUI
import ProCueCore

extension AppModel {
    func beginEditingCue(_ id: UUID? = nil) {
        guard canEditShow, !showingManualCue,
              let cue = show.cues.first(where: { $0.id == (id ?? selectedCue) }) else { return }
        selectedCue = cue.id
        showingSetup = false
        editingCue = cue
    }

    func saveCueEdit(_ original: Cue, label: String, timecode: String, slideNumber: Int, enabled: Bool) throws {
        guard canEditShow else { throw ProCueError.api("Unlock the show and stop recording or following before editing cues.") }
        guard let index = show.cues.firstIndex(where: { $0.id == original.id }), show.cues[index] == original else {
            throw ProCueError.api("This cue changed or was removed. Close the editor and select it again.")
        }
        guard (1...100_000).contains(slideNumber) else { throw ProCueError.api("Enter a slide number starting at 1.") }
        var updated = original
        updated.label = label
        updated.frame = try Timecode(timecode, rate: show.rate).frameNumber
        updated.target.slideIndex = slideNumber - 1
        updated.enabled = enabled
        var candidate = show
        candidate.cues[index] = updated
        try candidate.validate()
        guard candidate != show else { return }
        performShowEdit("Edit Cue") { show = candidate }
    }
}

struct EditCueSheet: View {
    @ObservedObject var model: AppModel
    let cue: Cue
    @Environment(\.dismiss) private var dismiss
    @State private var label: String
    @State private var timecode: String
    @State private var slide: Int
    @State private var enabled: Bool
    @State private var error: String?
    @FocusState private var timeFocused: Bool

    init(model: AppModel, cue: Cue) {
        self.model = model; self.cue = cue
        _label = State(initialValue: cue.label)
        _timecode = State(initialValue: Timecode(frameNumber: cue.frame, rate: model.show.rate).description)
        _slide = State(initialValue: cue.target.slideIndex + 1)
        _enabled = State(initialValue: cue.enabled)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Edit Cue").font(.title2.bold())
            VStack(alignment: .leading, spacing: 4) {
                Text(cue.target.presentationName).font(.headline)
                Text(cue.target.arrangementName ?? "Master arrangement").font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Text("Timecode").frame(width: 85, alignment: .leading)
                TextField("HH:MM:SS:FF", text: $timecode)
                    .font(.system(.body, design: .monospaced)).focused($timeFocused).accessibilityLabel("Cue timecode")
                Text(model.show.rate.title).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Text("Slide").frame(width: 85, alignment: .leading)
                TextField("Slide number", value: $slide, format: .number).accessibilityLabel("Cue slide number")
                Text("Starts at 1").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Text("Label").frame(width: 85, alignment: .leading)
                TextField("Cue label", text: $label).accessibilityLabel("Cue label")
            }
            Toggle("Cue enabled", isOn: $enabled)
            Text("Changes take effect when you save. Editing does not trigger the slide.")
                .font(.callout).foregroundStyle(.secondary)
            if let error { Text(error).font(.callout).foregroundStyle(.red) }
            HStack {
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save Changes") {
                    do {
                        try model.saveCueEdit(cue, label: label, timecode: timecode, slideNumber: slide, enabled: enabled)
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }.keyboardShortcut(.defaultAction).disabled(!model.canEditShow)
            }
        }.textFieldStyle(.roundedBorder).padding(26).frame(width: 500)
            .onAppear { timeFocused = true }
    }
}

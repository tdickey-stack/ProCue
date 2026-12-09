import SwiftUI
import ProCueCore

struct ManualCueDestination: Identifiable {
    var target: SlideTarget
    var id: String { [target.presentationID, target.arrangementID ?? "", target.playlist?.playlistID ?? "", target.playlist?.itemID ?? ""].joined(separator: "/") }
    var title: String { "\(target.presentationName) · \(target.arrangementName ?? "Master")" }
}

extension AppModel {
    var manualCueDestinations: [ManualCueDestination] {
        var values: [ManualCueDestination] = []
        if let presentation, let slide = presentation.slides.first(where: \.enabled),
           let target = try? presentation.target(at: slide.index) {
            values.append(ManualCueDestination(target: target))
        }
        for cue in sortedCues {
            let destination = ManualCueDestination(target: cue.target)
            if !values.contains(where: { $0.id == destination.id }) { values.append(destination) }
        }
        return values
    }

    func addManualCue(timecode: String, label: String, slideNumber: Int, destination: ManualCueDestination) throws {
        guard canEditShow else { throw ProCueError.api("Unlock the show and stop recording or following before editing cues.") }
        guard (1...100_000).contains(slideNumber) else { throw ProCueError.api("Enter a slide number starting at 1.") }
        var target = destination.target
        target.slideIndex = slideNumber - 1
        var title = label
        if let presentation, presentation.id.uuid == target.presentationID,
           presentation.arrangementID == target.arrangementID, presentation.playlist == target.playlist {
            target = try presentation.target(at: target.slideIndex)
            if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { title = presentation.slides[target.slideIndex].title }
        }
        let candidate = try show.addingManualCue(label: title, timecode: timecode, target: target)
        performShowEdit("Add Cue") {
            show = candidate; selectedCue = candidate.cues.last?.id
            if let section = show.cueSections.first(where: { $0.cues.contains(where: { $0.id == selectedCue }) }) {
                collapsedCueSections.remove(section.id)
            }
        }
        log("Added manual cue at \(timecode) · \(target.presentationName), slide \(slideNumber).")
    }
}

struct ManualCueSheet: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var destinationID = ""
    @State private var timecode = ""
    @State private var label = ""
    @State private var slide = 1
    @State private var error: String?
    @FocusState private var timeFocused: Bool
    private var destination: ManualCueDestination? { model.manualCueDestinations.first { $0.id == destinationID } }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Add Manual Cue").font(.title2.bold())
            Text("Choose a song, slide, and timecode. Adding a cue does not trigger the slide.")
                .font(.callout).foregroundStyle(.secondary)
            if model.manualCueDestinations.isEmpty {
                Text("Connect ProPresenter and load a presentation first. Presentations already in this show are also available here.")
                    .foregroundStyle(.orange)
            } else {
                Picker("Presentation", selection: $destinationID) {
                    ForEach(model.manualCueDestinations) { Text($0.title).tag($0.id) }
                }
                HStack {
                    Text("Timecode").frame(width: 85, alignment: .leading)
                    TextField("HH:MM:SS:FF", text: $timecode).font(.system(.body, design: .monospaced)).focused($timeFocused)
                    Text(model.show.rate.title).font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Text("Slide").frame(width: 85, alignment: .leading)
                    TextField("Slide number", value: $slide, format: .number).accessibilityLabel("Manual cue slide number")
                    Text("Starts at 1").font(.caption).foregroundStyle(.secondary)
                }
                TextField("Label (optional)", text: $label)
                if let error { Text(error).font(.callout).foregroundStyle(.red) }
            }
            HStack {
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Add Cue") {
                    guard let destination else { return }
                    do {
                        try model.addManualCue(timecode: timecode, label: label, slideNumber: slide, destination: destination)
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }.keyboardShortcut(.defaultAction).disabled(destination == nil || !model.canEditShow)
            }
        }.textFieldStyle(.roundedBorder).padding(26).frame(width: 500)
            .onAppear {
                let selected = model.sortedCues.first { $0.id == model.selectedCue }
                destinationID = selected.map { ManualCueDestination(target: $0.target).id } ?? model.manualCueDestinations.first?.id ?? ""
                slide = (selected?.target.slideIndex ?? model.currentSlideIndex ?? 0) + 1
                timecode = Timecode(frameNumber: model.currentFrame ?? selected?.frame ?? 0, rate: model.show.rate).description
                timeFocused = true
            }
    }
}

struct GroupedCueList: View {
    @ObservedObject var model: AppModel
    var editing = false
    @FocusState private var listFocused: Bool
    private var sections: [CueSection] { model.show.cueSections }
    private func toggleSection(_ section: CueSection) {
        guard !model.followsCueList else { return }
        if !model.collapsedCueSections.insert(section.id).inserted { model.collapsedCueSections.remove(section.id) }
    }
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 5) {
                    ForEach(sections) { section in
                        VStack(spacing: 3) {
                            HStack(spacing: 0) {
                                Button { toggleSection(section) } label: {
                                    Image(systemName: model.sectionIsCollapsed(section) ? "chevron.right" : "chevron.down")
                                        .font(.system(size: 12)).frame(width: 32, height: 36).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                    .disabled(model.followsCueList)
                                    .help("Expand or collapse this song")
                                    .accessibilityLabel("\(model.sectionIsCollapsed(section) ? "Expand" : "Collapse") \(section.name)")
                                Button {
                                    if editing { model.selectSong(section.presentationID); listFocused = true }
                                    else { toggleSection(section) }
                                } label: {
                                    HStack(spacing: 9) {
                                        Image(systemName: "music.note.list").foregroundStyle(.mint)
                                        Text(section.name).fontWeight(.semibold).lineLimit(1)
                                        Text("\(section.cues.count) cues").foregroundStyle(.secondary)
                                        if let current = model.activeCue, section.cues.contains(where: { $0.id == current.id }) {
                                            Text("CURRENT · Slide \(current.target.slideIndex + 1)").font(.system(size: 10, weight: .bold)).foregroundStyle(.mint)
                                        }
                                        Spacer()
                                        if let first = section.cues.first {
                                            Text(Timecode(frameNumber: first.frame, rate: model.show.rate).description)
                                                .font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                                        }
                                    }.font(.system(size: 12)).padding(.vertical, 10).padding(.trailing, 10).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                    .help(editing ? "Select this song; use Delete Song to remove all its cues" : "Expand or collapse this song")
                                    .accessibilityLabel("\(editing ? "Select" : model.sectionIsCollapsed(section) ? "Expand" : "Collapse") song \(section.name), \(section.cues.count) cues")
                            }
                            .background(editing && model.selectedSongID == section.presentationID ? Color.purple.opacity(0.3) : Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                            .id(section.id.uuidString)
                            if !model.sectionIsCollapsed(section) {
                                ForEach(section.cues) { cue in
                                    Button { model.selectedCue = cue.id; if editing { listFocused = true } } label: {
                                        HStack(spacing: 10) {
                                            Image(systemName: cue.id == model.lastFired ? "checkmark.circle.fill" : cue.id == model.nextCue?.id ? "arrow.right.circle" : cue.enabled ? "circle.fill" : "circle")
                                                .font(.system(size: 10)).frame(width: 14).foregroundStyle(cue.id == model.nextCue?.id ? .mint : .secondary)
                                            Text(Timecode(frameNumber: cue.frame, rate: model.show.rate).description)
                                                .font(.system(size: 12, weight: .medium, design: .monospaced)).frame(width: 110, alignment: .leading)
                                            Text(cue.label).font(.system(size: 12)).lineLimit(1)
                                            Spacer(minLength: 5)
                                            Text("Slide \(cue.target.slideIndex + 1)").font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                                        }.padding(9).padding(.leading, 15)
                                            .background(cue.id == model.activeCue?.id ? Color.mint.opacity(0.18) : model.selectedCue == cue.id && editing ? Color.purple.opacity(0.22) : cue.id == model.nextCue?.id ? Color.mint.opacity(0.09) : Color.white.opacity(0.02), in: RoundedRectangle(cornerRadius: 6))
                                            .contentShape(Rectangle()).opacity(cue.enabled ? 1 : 0.45)
                                    }.buttonStyle(.plain).id(cue.id.uuidString + "/cue")
                                }
                            }
                        }
                    }
                }
            }
            .focusable(editing)
            .focused($listFocused)
            .onDeleteCommand { if editing { model.deleteSelected() } }
            .task(id: model.playbackScrollTarget) {
                guard let target = model.playbackScrollTarget else { return }
                // Let SwiftUI insert the newly expanded rows before positioning them.
                await Task.yield()
                guard !Task.isCancelled else { return }
                proxy.scrollTo(target, anchor: .center)
            }
            .onChange(of: model.selectedCue) { id in
                if !model.followsCueList, let id { proxy.scrollTo(id.uuidString + "/cue", anchor: model.mode == .record ? .bottom : .center) }
            }
        }
    }
}

import SwiftUI
import ProCueCore

struct CueTimelineView: View {
    @ObservedObject var model: AppModel
    @State private var songID: String?
    private var songs: [TimelineSong] { model.timelineSongs }
    private var song: TimelineSong? {
        songs.first { $0.id == songID } ?? songs.first { song in song.cues.contains { $0.id == model.selectedCue } }
            ?? songs.first { $0.target.presentationID == model.selectedSongID } ?? songs.first
    }
    var body: some View {
        VStack(spacing: 0) {
            header
            transport
            Divider()
            HStack(spacing: 0) {
                songBrowser
                Divider()
                if let song {
                    TimelineSongEditor(model: model, song: song).id(song.id)
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "timeline.selection").font(.system(size: 36)).foregroundStyle(.purple)
                        Text("Your cues, on a timeline").font(.title2.bold())
                        Text("Record a song or add cues, then drag their blocks to adjust timing.").foregroundStyle(.secondary)
                        Button("Add Cue…") { model.showingManualCue = true }.disabled(!model.canEditShow)
                        Button("Open Rehearsal Demo") { model.loadDemo() }.disabled(!model.canEditShow)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }.background(Color(red: 0.055, green: 0.065, blue: 0.085))
            .onChange(of: model.activeCue?.target.timelineSongKey) { key in
                if model.followsCueList, let key { songID = key }
            }
    }
    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "timeline.selection").font(.title2).foregroundStyle(.purple)
            VStack(alignment: .leading, spacing: 2) {
                Text("Timeline").font(.headline)
                Text(model.show.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button("Save…") { model.save() }
            ShowUndoButtons(model: model)
            ModeButtons(model: model)
            ShowLockButton(model: model)
            SetupButton(model: model)
        }.padding(16)
    }
    private var transport: some View {
        VStack(spacing: 8) {
            HStack(spacing: 16) {
                Text(model.clockText).font(.system(size: 25, weight: .medium, design: .monospaced))
                Text(model.transportLabel).font(.caption.bold()).monospacedDigit()
                    .foregroundStyle(model.isFreewheeling ? Color.yellow : .secondary)
                Spacer()
                RecordingControl(model: model)
                Button(model.followButtonTitle) { model.arm(.follow) }.disabled((!model.canFollow || model.isArmed) && model.mode != .follow)
                Button("Stop") { model.stop() }
                if model.usesInternalClock {
                    Button(model.clockRunning ? "Pause Clock" : "Start Clock") { model.toggleClock() }.disabled(model.operationBlocked)
                }
                TakeOverButton(model: model, compact: true)
            }
            HStack {
                OutputModeControl(model: model, compact: true).frame(maxWidth: 390)
                Spacer()
                if model.manualTakeoverActive || model.recordingOverlap != nil { LiveTransportNotice(model: model, compact: true) }
                else { Text(model.canEditShow ? "Drag to edit · Double-click for details · ⌘Z to undo" : "\(model.showLocked ? "Show locked" : "Record / Follow armed") · Timeline is read-only")
                        .font(.caption).foregroundStyle(.secondary) }
            }
        }.padding(.horizontal, 16).padding(.vertical, 10)
            .background(TransportBackground(dryRun: model.outputSuppressed))
    }
    private var songBrowser: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Text("SONGS").font(.caption.bold()).foregroundStyle(.secondary); Spacer(); CueListSortMenu(model: model) }
                .padding(.horizontal, 12).padding(.top, 14)
            ScrollView {
                LazyVStack(spacing: 5) {
                    ForEach(songs) { item in
                        Button {
                            songID = item.id
                            if !item.cues.contains(where: { $0.id == model.selectedCue }) { model.selectedCue = nil }
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(item.name).font(.system(size: 12, weight: .semibold)).lineLimit(2)
                                Text("\(item.cues.count) cues · \(item.target.arrangementName ?? "Master")").font(.system(size: 10)).foregroundStyle(.secondary)
                                if let first = item.cues.first { Text(Timecode(frameNumber: first.frame, rate: model.show.rate).description).font(.system(size: 10, design: .monospaced)).foregroundStyle(.mint) }
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
                                .background(song?.id == item.id ? Color.purple.opacity(0.3) : Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
                        }.buttonStyle(.plain).accessibilityLabel("Timeline song: \(item.name), \(item.cues.count) cues")
                    }
                }.padding(.horizontal, 8)
            }
            Button("Add Cue…") { model.showingManualCue = true }.disabled(!model.canEditShow).padding(12)
        }.frame(width: 235)
    }
}

private struct TimelineSongEditor: View {
    @ObservedObject var model: AppModel
    let song: TimelineSong
    @State private var bpm = "120"
    @State private var origin = "00:00:00:00"
    @State private var zoom = 50.0
    @State private var focusRequest = 0
    @State private var preview: String?
    @State private var error: String?
    private var grid: TimelineGridSettings { model.show.timelineGrid(for: song.target) }
    private var selectedCue: Cue? { song.cues.first { $0.id == model.selectedCue } }
    private var draftChanged: Bool { Double(bpm) != grid.bpm || origin != Timecode(frameNumber: grid.originFrame, rate: model.show.rate).description }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            title
            controls
            Divider()
            GeometryReader { geometry in
                VStack(spacing: 0) {
                    TimelineCanvas(song: song, grid: grid, rate: model.show.rate, mode: model.timelineEditMode,
                                   pointsPerSecond: zoom, canEdit: model.canEditShow, selected: model.selectedCue,
                                   currentFrame: model.hasPlaybackClock ? model.currentFrame : nil, upperBound: model.show.lastEditableFrame,
                                   focusRequest: focusRequest,
                                   onSelect: { model.selectedCue = $0 }, onEdit: { model.beginEditingCue($0) },
                                   onMove: move, onNudge: nudge, onPreview: { preview = $0 })
                    HStack(spacing: 10) {
                        Image(systemName: "minus.magnifyingglass")
                        Slider(value: $zoom, in: 5...500).frame(width: 155).accessibilityLabel("Timeline zoom")
                        Image(systemName: "plus.magnifyingglass")
                        Button("Fit Song") {
                            let first = min(grid.originFrame, song.cues.first?.frame ?? 0)
                            let last = max(grid.originFrame, song.cues.last?.frame ?? first)
                            zoom = min(500, max(5, (geometry.size.width - 40) / max(20, Double(last - first) / model.show.rate.fps + 8)))
                            focusRequest += 1
                        }
                        Button("Find Cue") { focusRequest += 1 }.disabled(selectedCue == nil)
                        Spacer()
                        Text(model.show.rate.title).font(.caption).foregroundStyle(.secondary)
                    }.controlSize(.small).padding(12)
                }
            }
            Divider()
            selectionDetails
        }
        .onAppear { restoreFields() }
        .onChange(of: grid) { _ in restoreFields() }
        .onChange(of: model.canEditShow) { if !$0 { preview = nil } }
    }
    private var title: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(song.name).font(.headline).lineLimit(1)
                Text("Each block’s left edge is its cue time. Block width is only a visual handle.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Picker("Edit mode", selection: $model.timelineEditMode) {
                ForEach(TimelineEditMode.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().frame(width: 150).accessibilityLabel("Timeline edit mode")
                .help("Slip moves freely by frame. Grid snaps the moved cue to the selected musical subdivision.")
        }.padding(16)
    }
    private var controls: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Text("BPM").font(.caption.bold())
                TextField("120", text: $bpm).frame(width: 60).accessibilityLabel("Song BPM").onSubmit(applyDraft)
                Text("Beat 1").font(.caption.bold())
                TextField("HH:MM:SS:FF", text: $origin).font(.system(.body, design: .monospaced)).frame(width: 115)
                    .accessibilityLabel("Grid Beat 1 timecode").onSubmit(applyDraft)
                Button("Set Grid", action: applyDraft).disabled(!draftChanged)
                Button("Use Selected Cue") {
                    guard let selectedCue else { return }; origin = Timecode(frameNumber: selectedCue.frame, rate: model.show.rate).description; applyDraft()
                }.disabled(selectedCue == nil).help("Set Beat 1 to the selected cue without moving any cues")
                Spacer(minLength: 0)
            }
            HStack(spacing: 10) {
                Picker("Grid", selection: Binding(get: { grid.subdivision }, set: { value in var next = grid; next.subdivision = value; saveGrid(next) })) {
                    ForEach(NoteSubdivision.allCases) { Text($0.title).tag($0) }
                }.frame(width: 175).accessibilityLabel("Grid note subdivision")
                Picker("Beats/bar", selection: Binding(get: { grid.beatsPerBar }, set: { value in var next = grid; next.beatsPerBar = value; saveGrid(next) })) {
                    ForEach(1...12, id: \.self) { Text("\($0)").tag($0) }
                }.frame(width: 135).accessibilityLabel("Quarter-note beats per bar")
                Text(model.timelineEditMode == .slip ? "SLIP · Free placement, one frame at a time" : "GRID · \(grid.subdivision.title) · \(grid.bpm.formatted()) BPM")
                    .font(.caption).foregroundStyle(model.timelineEditMode == .slip ? Color.secondary : Color.mint)
                Spacer(minLength: 0)
            }
            Text("BPM uses quarter-note beats. Beat 1 starts Bar 1; changing the grid does not move existing cues.")
                .font(.system(size: 10)).foregroundStyle(.secondary)
        }.textFieldStyle(.roundedBorder).controlSize(.small).padding(.horizontal, 16).padding(.bottom, 12).disabled(!model.canEditShow)
    }
    private var selectionDetails: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if let cue = selectedCue {
                    Text("Slide \(cue.target.slideIndex + 1)").font(.headline)
                    Text(Timecode(frameNumber: cue.frame, rate: model.show.rate).description).monospaced().foregroundStyle(.mint)
                    Text(cue.label.replacingOccurrences(of: "\n", with: " ")).font(.caption).lineLimit(1)
                    Spacer()
                    Button { nudge(-1) } label: { Image(systemName: "arrow.left") }.accessibilityLabel("Nudge cue earlier")
                    Button { nudge(1) } label: { Image(systemName: "arrow.right") }.accessibilityLabel("Nudge cue later")
                    Button("Edit Cue…") { model.beginEditingCue(cue.id) }
                    Button { model.deleteSelected() } label: { Image(systemName: "trash") }.accessibilityLabel("Delete selected timeline cue")
                } else { Text("Select a cue block to edit or nudge it.").font(.callout).foregroundStyle(.secondary); Spacer() }
            }.disabled(!model.canEditShow)
            Text(error ?? preview ?? (model.timelineEditMode == .slip ? "Drag freely · ← / → nudge one frame · Moving a cue never triggers a slide" : "Drag to snap · ← / → nudge one grid step · All positions resolve to valid timecode frames"))
                .font(.caption).foregroundStyle(error != nil ? .orange : .secondary).lineLimit(2)
        }.padding(14).frame(minHeight: 78, alignment: .topLeading)
    }
    private func restoreFields() { bpm = grid.bpm.formatted(.number.grouping(.never)); origin = Timecode(frameNumber: grid.originFrame, rate: model.show.rate).description }
    private func applyDraft() {
        do {
            guard let value = Double(bpm) else { throw ProCueError.api("Enter a BPM from 20 to 400.") }
            var next = grid; next.bpm = value; next.originFrame = try Timecode(origin, rate: model.show.rate).frameNumber
            try model.saveTimelineGrid(next, target: song.target); error = nil
        } catch { self.error = error.localizedDescription }
    }
    private func saveGrid(_ next: TimelineGridSettings) {
        do { try model.saveTimelineGrid(next, target: song.target); error = nil }
        catch { self.error = error.localizedDescription }
    }
    private func move(_ cue: Cue, _ frame: Int, _ rate: FrameRate) {
        do { try model.moveTimelineCue(cue, to: frame, rate: rate); error = nil }
        catch { self.error = error.localizedDescription }
    }
    private func nudge(_ direction: Int) {
        guard model.canEditShow, let cue = selectedCue else { return }
        do {
            let frame = model.timelineEditMode == .grid
                ? try grid.nudgedFrame(cue.frame, direction: direction, rate: model.show.rate, upperBound: model.show.lastEditableFrame)
                : cue.frame + direction
            try model.moveTimelineCue(cue, to: frame, rate: model.show.rate); error = nil
        } catch { self.error = error.localizedDescription }
    }
}

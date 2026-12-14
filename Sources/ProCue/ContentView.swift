import SwiftUI
import ProCueCore

private let accent = Color(red: 0.62, green: 0.56, blue: 1)
private let mint = Color(red: 0.32, green: 0.88, blue: 0.72)
private let panel = Color(red: 0.095, green: 0.105, blue: 0.135)

struct ContentView: View {
    @ObservedObject var model: AppModel
    @State private var showLog = false
    var body: some View {
        Group {
            if model.layout == .workspace { workspace }
            else if model.layout == .timeline { CueTimelineView(model: model) }
            else { ShowView(model: model) }
        }
        .sheet(isPresented: $model.showingManualCue) { ManualCueSheet(model: model) }
        .sheet(item: $model.editingCue) { cue in EditCueSheet(model: model, cue: cue) }
        .sheet(item: $model.shiftingSong) { request in SongTimecodeSheet(model: model, request: request) }
        .onChange(of: model.canEditShow) { allowed in
            if !allowed { model.editingCue = nil; model.shiftingSong = nil; model.pendingSongDeletion = nil }
        }
        .alert("Delete song cues?", isPresented: Binding(get: { model.pendingSongDeletion != nil }, set: { if !$0 { model.pendingSongDeletion = nil } }), presenting: model.pendingSongDeletion) { request in
            Button("Cancel", role: .cancel) { model.pendingSongDeletion = nil }
            Button("Delete \(request.cues.count) \(request.cues.count == 1 ? "Cue" : "Cues")", role: .destructive) { model.deleteSong(request) }
        } message: { request in Text(request.confirmationMessage) }
        .disabled(model.updateInProgress)
        .frame(minWidth: model.layout.minimumSize.width, minHeight: model.layout.minimumSize(showingCues: model.compactCueListVisible).height)
        .background(WindowPresentation(layout: model.layout, floating: model.alwaysOnTop, compactCueListVisible: model.compactCueListVisible, preferences: model.windowPreferences))
        .background(TextUndoObservation(model: model))
        .task {
            // Allow AppKit to attach the window and restore its frame before opening the checklist.
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            model.presentStartupSetup()
        }
        .alert("ProCue", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
    }
    private var workspace: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(alignment: .top, spacing: 0) {
                VStack(spacing: 12) {
                    clockPanel
                    HSplitView {
                        cueList.frame(minWidth: 440, maxWidth: .infinity)
                        if model.slideControlsVisible {
                            slidePanel.padding(.leading, 12)
                                .frame(minWidth: 270, idealWidth: 310, maxWidth: 440, maxHeight: .infinity, alignment: .top)
                        }
                    }
                    DisclosureGroup(isExpanded: $showLog) {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 5) {
                                ForEach(model.logs.prefix(100)) { entry in
                                    HStack(alignment: .top, spacing: 12) {
                                        Text(entry.time, style: .time).foregroundStyle(.secondary).frame(width: 85, alignment: .leading)
                                        Text(entry.message).textSelection(.enabled)
                                    }.font(.system(size: 11, design: .monospaced))
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.frame(height: 105).padding(.top, 8)
                    } label: {
                        HStack { Text("Activity").font(.system(size: 12, weight: .semibold)); Spacer(); Text(model.logs.first?.message ?? "Ready for rehearsal").lineLimit(1).font(.system(size: 11)).foregroundStyle(.secondary) }
                    }
                }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                if model.settingsVisible {
                    Divider()
                    inspector.frame(width: 295)
                }
            }
            Divider()
            footer
        }
        .background(Color(red: 0.055, green: 0.065, blue: 0.085))
        .tint(accent)
    }
    private var header: some View {
        ViewThatFits(in: .horizontal) {
            headerContents(showBrand: true)
            headerContents(showBrand: false)
        }.padding(.horizontal, 16).padding(.vertical, 12)
    }
    private func headerContents(showBrand: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "waveform.path").font(.system(size: 25, weight: .bold)).foregroundStyle(accent)
            if showBrand {
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text("ProCue").font(.system(size: 21, weight: .bold))
                    Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development")
                        .font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                }
                Text("TIMECODE · SLIDE CONTROL").font(.system(size: 8, weight: .bold)).tracking(1.6).foregroundStyle(.secondary)
            }.fixedSize()
            }
            Rectangle().fill(.white.opacity(0.12)).frame(width: 1, height: 30).padding(.horizontal, 4)
            VStack(alignment: .leading, spacing: 4) {
                TextField("Show name", text: Binding(get: { model.show.name }, set: model.renameShow))
                    .font(.system(size: 13, weight: .semibold)).textFieldStyle(.plain).disabled(!model.canEditShow)
                Text(model.showURL?.lastPathComponent ?? (model.dirty ? "Working copy · autosaved locally" : "New show"))
                    .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            }.frame(width: showBrand ? 160 : 130, alignment: .leading)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
            Button { model.newShow() } label: { Label("New", systemImage: "doc.badge.plus") }.disabled(!model.canEditShow).help("New Show")
            Button { model.openShow() } label: { Label("Open", systemImage: "folder") }.disabled(!model.canEditShow)
            Button { model.save() } label: { Label(model.dirty ? "Save…" : "Save", systemImage: "square.and.arrow.down") }
            ShowUndoButtons(model: model)
            Button("Demo") { model.loadDemo() }.disabled(!model.canEditShow).help("Open Rehearsal Demo")
            CheckForUpdatesButton(model: model, updater: model.updater, title: "Updates")
            ModeButtons(model: model)
            ShowLockButton(model: model)
            Button { model.settingsVisible.toggle() } label: { Image(systemName: "gearshape") }
                .tint(model.settingsVisible ? accent : .secondary)
                .help(model.settingsVisible ? "Hide Settings" : "Show Settings")
                .accessibilityLabel(model.settingsVisible ? "Hide Settings" : "Show Settings")
            }.fixedSize(horizontal: true, vertical: false)
        }.buttonStyle(.bordered).controlSize(.small).font(.system(size: 12))
    }
    private var clockPanel: some View {
        VStack(spacing: 12) {
            OutputModeControl(model: model, compact: true)
            HStack(spacing: 16) {
                Text(model.clockText)
                    .font(.system(size: 38, weight: .medium, design: .monospaced)).tracking(1)
                    .foregroundStyle(model.isFreewheeling ? Color.yellow : model.locked ? .white : .white.opacity(0.45))
                    .minimumScaleFactor(0.6).lineLimit(1)
                    .accessibilityLabel("Timecode \(model.clockText)")
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    HStack {
                        badge(model.timecodeHeading, color: model.isFreewheeling ? .yellow : model.usesInternalClock ? .orange : accent)
                        SetupButton(model: model)
                    }
                    HStack {
                        Circle().fill(model.locked ? mint : .orange).frame(width: 6, height: 6)
                        Text(model.timecodeState)
                            .font(.system(size: 10, weight: .bold)).tracking(1).monospacedDigit()
                            .foregroundStyle(model.isFreewheeling ? .yellow : model.locked ? mint : .secondary)
                        Text(model.show.rate.title).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).padding(.leading, 10)
                    }
                }
            }
            HStack(spacing: 10) {
                RecordingControl(model: model, large: true)
                Button { model.arm(.follow) } label: {
                    Label(model.followButtonTitle, systemImage: "play.fill").frame(width: 130, height: 26)
                }.tint(model.mode == .follow ? mint : accent).disabled((!model.canFollow || model.isArmed) && model.mode != .follow)
                Button { model.stop() } label: { Label("Stop", systemImage: "stop.fill").frame(width: 75, height: 26) }
                    .keyboardShortcut(.escape, modifiers: [])
                TakeOverButton(model: model)
                Spacer()
                if model.usesInternalClock {
                    Button { model.resetClock() } label: { Image(systemName: "arrow.counterclockwise") }.help("Reset clock to the selected start time; stops recording and playback").disabled(model.operationBlocked)
                    Button(model.clockRunning ? "Pause Clock" : "Start Clock") { model.toggleClock() }.disabled(model.operationBlocked)
                }
            }.buttonStyle(.borderedProminent).controlSize(.large)
            LiveTransportNotice(model: model)
            NextCueDisplay(model: model, compact: true)
        }.padding(16)
            .background { TransportBackground(dryRun: model.outputSuppressed, live: panel).clipShape(RoundedRectangle(cornerRadius: 12)) }
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(model.outputSuppressed ? Color.orange : .clear, lineWidth: 2).allowsHitTesting(false) }
    }
    private var cueList: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Cue list").font(.system(size: 15, weight: .semibold))
                Text("\(model.show.cues.count)").font(.system(size: 10, weight: .semibold)).padding(.horizontal, 7).padding(.vertical, 3).background(.white.opacity(0.08), in: Capsule())
                Spacer()
                CueListSortMenu(model: model)
                AutoFollowListToggle(model: model)
                SlideControlsToggle(model: model)
            }
            HStack(spacing: 8) {
                if model.selectedSongID != nil {
                    Button { model.beginShiftingSong() } label: { Label("Shift…", systemImage: "clock.arrow.2.circlepath") }
                        .disabled(!model.canShiftSong)
                }
                Button { model.showingManualCue = true } label: { Label("Add Cue", systemImage: "plus") }.disabled(!model.canEditShow)
                Button { model.beginEditingCue() } label: { Label("Edit", systemImage: "pencil") }.disabled(model.selectedCue == nil || !model.canEditShow).help("Edit selected cue")
                Spacer(minLength: 0)
                Button {
                    let ids = Set(model.cueListSections.map(\.id))
                    model.collapsedCueSections = ids.isSubset(of: model.collapsedCueSections) ? [] : ids
                } label: { Image(systemName: "list.bullet.indent") }.help("Collapse or expand all songs").disabled(model.show.cues.isEmpty || model.followsCueList)
                Button { model.deleteSelected() } label: {
                    Label(model.selectedSongID == nil ? "Delete" : "Delete Song…", systemImage: "trash")
                }.disabled(!model.canDeleteSelection).help(model.selectedSongID == nil ? "Delete selected cue" : "Delete all cues for the selected song")
            }
            if model.show.cues.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "list.bullet.rectangle").font(.system(size: 30)).foregroundStyle(accent.opacity(0.7))
                    Text("Your next rehearsal becomes the cue list.").font(.system(size: 14, weight: .medium))
                    Text("Connect ProPresenter and arm Record, or add a manual cue.\nSlide changes are grouped by song with their timecode.").font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("Try the rehearsal demo") { model.loadDemo() }.disabled(!model.canEditShow).padding(.top, 4)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).background(panel.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
            } else {
                GroupedCueList(model: model, editing: true)
            }
        }.padding(.trailing, model.slideControlsVisible ? 10 : 0).frame(minHeight: 180, maxHeight: .infinity)
    }
    private var slidePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Slide controls").font(.system(size: 15, weight: .semibold))
                Spacer()
                Button { model.loadFocused() } label: { Image(systemName: "arrow.clockwise") }
                    .help("Load Focused Presentation").accessibilityLabel("Load Focused Presentation")
                    .disabled(!model.connected || model.isArmed || model.operationBlocked || model.simulation)
            }
            if let presentation = model.presentation {
                VStack(alignment: .leading, spacing: 3) {
                    Text(presentation.id.name).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                    Text("\(presentation.arrangementName) · \(presentation.slides.count) slides")
                        .font(.system(size: 10)).foregroundStyle(mint)
                }
                SlideTransport(model: model, narrow: true)
                if model.recordingOverlap == nil {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], spacing: 8) {
                                ForEach(presentation.slides) { slide in
                                    Button { model.triggerSlide(slide) } label: {
                                        VStack(alignment: .leading, spacing: 8) {
                                            HStack {
                                                Text(String(format: "%02d", slide.index + 1)).foregroundStyle(accent)
                                                Spacer()
                                                Text(slide.group).lineLimit(1).foregroundStyle(.secondary)
                                            }.font(.system(size: 9, weight: .bold))
                                            Text(slide.title).font(.system(size: 12, weight: .medium)).lineLimit(3)
                                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                        }.padding(10).frame(height: 92)
                                            .background(model.currentSlideIndex == slide.index ? accent.opacity(0.22) : panel, in: RoundedRectangle(cornerRadius: 8))
                                    }.buttonStyle(.plain).disabled(!slide.enabled || !model.canNavigateSlides).id(slide.index)
                                }
                            }
                        }.onChange(of: model.currentSlideIndex) { index in
                            if let index { proxy.scrollTo(index, anchor: .center) }
                        }
                    }
                }
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "rectangle.on.rectangle").font(.system(size: 24))
                    Text("Select a presentation in ProPresenter, then load its slides.")
                        .font(.system(size: 12)).multilineTextAlignment(.center)
                    Button("Load Focused") { model.loadFocused() }
                        .disabled(!model.connected || model.isArmed || model.operationBlocked || model.simulation)
                }.foregroundStyle(.secondary).padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(panel.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }
    private var inspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 12) {
                    sectionLabel("01", "Timecode source")
                    if model.simulation {
                        Label("Rehearsal demo", systemImage: "testtube.2").foregroundStyle(.orange)
                        Text("Demo clock and slides. Live output is disabled.").font(.system(size: 11)).foregroundStyle(.secondary)
                        Button("Exit Rehearsal") { model.exitDemo() }
                    } else {
                        Picker("Source", selection: Binding(get: { model.timecodeSource }, set: { model.changeTimecodeSource($0) })) {
                            ForEach(TimecodeSource.allCases) { Text($0.rawValue).tag($0) }
                        }.labelsHidden().disabled(model.operationBlocked)
                    }
                    if !model.usesInternalClock {
                        Picker("Device", selection: $model.deviceUID) {
                            Text("Select audio input").tag("")
                            ForEach(model.devices) { Text($0.name).tag($0.uid) }
                        }.labelsHidden().disabled(model.inputRunning || model.isArmed || model.operationBlocked)
                        HStack {
                            Picker("Channel", selection: $model.channel) {
                                ForEach(0..<(model.selectedDevice?.channels ?? 1), id: \.self) { Text("\($0 + 1)").tag($0) }
                            }.disabled(model.inputRunning || model.isArmed || model.operationBlocked)
                            Button { model.refreshDevices() } label: { Image(systemName: "arrow.clockwise") }.disabled(model.inputRunning || model.operationBlocked).help("Refresh audio devices")
                        }
                        Picker("LTC rate", selection: Binding(get: { model.autoDetectRate }, set: { model.setAutoDetectRate($0) })) {
                            Text("Auto Detect").tag(true)
                            Text("Match Show Rate").tag(false)
                        }.disabled(model.inputRunning || model.isArmed || model.operationBlocked)
                        if let rate = model.detectedRate {
                            Text("Detected: \(rate.title) LTC").font(.system(size: 11, weight: .medium)).foregroundStyle(mint)
                        }
                        FreewheelSetting(model: model)
                    }
                    Picker("Show rate", selection: Binding(get: { model.show.rate }, set: { model.changeRate($0) })) {
                        ForEach(FrameRate.allCases) { Text($0.title).tag($0) }
                    }.disabled(!model.canChangeRate || (!model.usesInternalClock && model.autoDetectRate))
                    if !model.show.cues.isEmpty {
                        Text("Cue timing keeps this show’s rate fixed. Auto Detect verifies the source; it never retimes saved cues.").font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    if !model.usesInternalClock {
                        Text(model.autoDetectRate ? "Play steady LTC for about 2 seconds. Auto sets an empty show’s rate. For rates above 30 fps, choose Match Show Rate." : "The source must match this show’s rate. Allow about 2 seconds to verify the signal.")
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                        if model.show.rate.ltcFrameMultiplier == 2 {
                            Text("\(model.show.rate.title) uses \(model.show.rate.ltcRate.title) LTC, with two-frame input resolution.").font(.system(size: 10)).foregroundStyle(.orange)
                        }
                        HStack(spacing: 8) {
                            ProgressView(value: Double(min(model.peak, 1))).tint(model.peak > 0.97 ? .red : mint)
                            Text(model.peak > 0.0001 ? String(format: "%.0f dB", 20 * log10(model.peak)) : "−∞ dB")
                                .font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary).frame(width: 48)
                        }
                        Button(model.inputRunning ? "Stop Input" : "Start LTC Input") { model.inputRunning ? model.stopInput() : model.startInput() }.frame(maxWidth: .infinity).disabled(model.selectedDevice == nil || model.operationBlocked)
                        Text(model.sampleRate > 0 && model.inputRunning ? "\(Int(model.sampleRate)) Hz · Input only · No audio monitoring" : "Route Playback’s LTC to a dedicated Dante input channel.")
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                    } else if !model.simulation {
                        Text("Test your real show without an audio source. Record and follow cues using ProPresenter as usual.")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                        HStack {
                            TextField("Reset to HH:MM:SS:FF", text: $model.internalStartText)
                                .font(.system(size: 12, design: .monospaced)).textFieldStyle(.roundedBorder)
                                .accessibilityLabel("Internal clock reset time")
                                .onSubmit { model.locateInternalClock() }
                            Button("Set") { model.locateInternalClock() }.disabled(model.operationBlocked)
                        }
                        Button("5 Seconds Before First Cue") { model.locateBeforeFirstCue() }
                            .font(.system(size: 11)).disabled(model.sortedCues.first(where: \.enabled) == nil || model.operationBlocked)
                        Text("Start / Pause above. Set or Reset stops the clock and disarms cues. No LTC audio is transmitted.")
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                }
                Divider()
                VStack(alignment: .leading, spacing: 12) {
                    sectionLabel("02", "ProPresenter")
                    HStack(spacing: 6) { Circle().fill(model.connected ? mint : .gray).frame(width: 6, height: 6); Text(model.connection).font(.system(size: 11)).lineLimit(2) }
                    HStack {
                        Text("127.0.0.1 :").font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                        TextField("HTTP port", text: $model.port).textFieldStyle(.roundedBorder).disabled(model.connected || model.connecting)
                            .help("Use ProPresenter's main Network Port for its HTTP API.")
                    }
                    Button(model.connected ? "Disconnect" : model.connecting ? "Connecting…" : "Connect") { model.connected ? model.disconnect() : model.connect() }.disabled(model.connecting || model.simulation)
                    Text("Use Settings → Network → Port for the HTTP API. The separate TCP/IP port is not used by ProCue.").font(.system(size: 10)).foregroundStyle(.secondary)
                }
                Divider()
                VStack(alignment: .leading, spacing: 12) {
                    sectionLabel("03", "Recording & output")
                    Picker("Record using", selection: $model.recordSource) { ForEach(RecordSource.allCases) { Text($0.rawValue).tag($0) } }.labelsHidden().disabled(!model.canEditShow)
                    Toggle("Record starting slide", isOn: $model.recordStartingSlide).disabled(!model.canEditShow)
                    Text("Adds the selected arrangement’s first enabled slide at the first verified incoming timestamp, once per song per take. Does not trigger ProPresenter. Early slide changes are held while LTC locks.")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                    if model.recordSource.includesProPresenter {
                        Text(model.streamReady ? "Slide-change events connected. Repeated clicks on the same active slide may not produce an event." : "Connect ProPresenter to receive slide-change events.").font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    if model.recordSource.includesProCue {
                        Text("Use the large Back / Next buttons or ⌘← / ⌘→. Each press records the current timecode frame once LTC is locked. Both mode also records clicks in ProPresenter without duplicating your ProCue presses.").font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    Text("Dry run suppresses commands from ProCue. Clicks inside ProPresenter still control its output.").font(.system(size: 10)).foregroundStyle(.secondary)
                    HStack {
                        Text("Playback offset").font(.system(size: 11))
                        Spacer()
                        TextField("0", value: Binding(get: { model.show.playbackOffsetFrames }, set: model.setPlaybackOffset), format: .number).frame(width: 44).textFieldStyle(.roundedBorder)
                        Text("fr").font(.system(size: 10)).foregroundStyle(.secondary)
                    }.disabled(!model.canEditShow)
                    Text("Negative = earlier · Positive = later").font(.system(size: 10)).foregroundStyle(.secondary)
                    if model.show.zeroLimitedCueCount > 0 {
                        Text("\(model.show.zeroLimitedCueCount) opening cue(s) limited to 00:00:00:00. They run after LTC locks; firing earlier requires timecode pre-roll.")
                            .font(.system(size: 10)).foregroundStyle(.orange)
                    }
                }
            }.padding(20)
        }.background(panel.opacity(0.35))
    }
    private var footer: some View {
        HStack(spacing: 9) {
            Circle().fill(model.isFreewheeling ? .yellow : model.mode == .record ? .red : model.mode == .follow ? mint : .gray).frame(width: 6, height: 6)
            Text(model.transportLabel).font(.system(size: 10, weight: .bold)).tracking(0.8)
            Text(model.status).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
            Spacer()
            Text("ESC  STOP").font(.system(size: 9, weight: .semibold, design: .monospaced)).foregroundStyle(.secondary)
        }.padding(.horizontal, 24).padding(.vertical, 12)
    }
    private func badge(_ text: String, color: Color) -> some View {
        Text(text).font(.system(size: 9, weight: .bold)).tracking(1.4).foregroundStyle(color)
    }
    private func sectionLabel(_ number: String, _ title: String) -> some View {
        HStack(spacing: 9) { Text(number).font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundStyle(accent); Text(title).font(.system(size: 13, weight: .semibold)) }
    }
}

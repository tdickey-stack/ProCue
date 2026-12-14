import AppKit
import AVFoundation
import AudioBridge
import Combine
import ProCueCore

enum RecordSource: String, CaseIterable, Identifiable {
    case both = "Both"
    case proPresenter = "ProPresenter clicks"
    case proCue = "ProCue buttons"
    var id: String { rawValue }
    var includesProCue: Bool { self != .proPresenter }
    var includesProPresenter: Bool { self != .proCue }
}
enum TimecodeSource: String, CaseIterable, Identifiable {
    case externalLTC = "External LTC", internalClock = "Internal Clock"
    var id: String { rawValue }
}
struct LogEntry: Identifiable {
    let id = UUID()
    let time = Date()
    let message: String
}

@MainActor final class AppModel: ObservableObject {
    @Published var show = CueShow()
    @Published var showURL: URL?
    @Published var dirty = false
    @Published var devices: [AudioInputDevice] = []
    @Published var deviceUID = UserDefaults.standard.string(forKey: "audioDeviceUID") ?? ""
    @Published var channel = UserDefaults.standard.integer(forKey: "audioChannel")
    @Published var port = UserDefaults.standard.string(forKey: "apiPort") ?? ""
    @Published var inputRunning = false
    @Published private(set) var inputStarting = false
    @Published var peak: Float = 0
    @Published var sampleRate: Double = 0
    @Published var clockText = "--:--:--:--"
    @Published var locked = false
    @Published var mode: ChaseEngine.Mode = .idle
    @Published var currentFrame: Int?
    @Published var status = "Select an LTC input to begin."
    @Published var connection = "Disconnected"
    @Published var connected = false
    @Published var connecting = false
    @Published var streamReady = false
    @Published var presentation: Presentation?
    @Published var currentSlideIndex: Int?
    @Published var selectionReady = false
    let windowPreferences: WindowPreferences
    let cueListPreferences: CueListPreferences
    @Published var cueListSort: CueListSort = .playlist {
        didSet { cueListPreferences.sort = cueListSort }
    }
    @Published private(set) var cueListPlaylist: PresentationPlaylist?
    @Published private(set) var refreshingCueListPlaylist = false
    @Published private(set) var cueListPlaylistIsCurrent = false
    @Published private(set) var cueListPlaylistError: String?
    @Published var layout: DisplayLayout = .workspace {
        didSet { windowPreferences.layout = layout }
    }
    @Published var settingsVisible = true {
        didSet { windowPreferences.settingsVisible = settingsVisible }
    }
    @Published var slideControlsVisible = true {
        didSet { windowPreferences.slideControlsVisible = slideControlsVisible }
    }
    @Published var compactCueListVisible = false {
        didSet { windowPreferences.compactCueListVisible = compactCueListVisible }
    }
    @Published private(set) var recordingReceipt: RecordingReceipt?
    @Published private(set) var selectedRecordingMode: RecordingTakeKind = .addCues
    @Published private(set) var preparingRecording = false
    @Published var showingSetup = false
    private var presentedStartupSetup = false
    @Published var showingManualCue = false
    @Published var editingCue: Cue?
    @Published var shiftingSong: SongTimecodeShift?
    @Published var editHistory = ShowEditHistory()
    @Published var editingText = false
    @Published var textCanUndo = false
    @Published var textCanRedo = false
    @Published var collapsedCueSections = Set<UUID>()
    @Published var autoFollowCueList = true
    @Published var timelineEditMode: TimelineEditMode = .slip
    @Published private(set) var playbackFrame: Int?
    @Published private(set) var showLocked = false
    @Published private(set) var manualTakeoverActive = false
    @Published private(set) var recordingOverlap: RecordingRange?
    @Published var alwaysOnTop = UserDefaults.standard.bool(forKey: "alwaysOnTop") {
        didSet { UserDefaults.standard.set(alwaysOnTop, forKey: "alwaysOnTop") }
    }
    @Published var recordSource: RecordSource = .both
    @Published var recordStartingSlide = true
    @Published var dryRun = true
    @Published var simulation = false
    @Published var simulatedRunning = false
    @Published private(set) var timecodeSource: TimecodeSource = .externalLTC
    @Published private(set) var internalClockRunning = false
    @Published var internalStartText = "00:00:00:00"
    @Published private(set) var autoDetectRate = true
    @Published private(set) var detectedRate: FrameRate?
    @Published private(set) var freewheelSeconds: Int
    @Published private(set) var freewheelTenths: Int?
    private let preferences: UserDefaults
    @Published var selectedCue: UUID? {
        didSet { if selectedCue != nil { selectedSongID = nil } }
    }
    @Published var selectedSongID: String?
    @Published var pendingSongDeletion: SongDeletion?
    @Published var lastFired: UUID?
    @Published var logs: [LogEntry] = []
    @Published var errorMessage: String?
    @Published var busy = false
    @Published var updateInProgress = false
    @Published var automaticUpdateChecks: Bool {
        didSet { preferences.set(automaticUpdateChecks, forKey: "automaticUpdateChecks") }
    }
    @Published var persistenceError = false
    lazy var updater = UpdateController(model: self)
    var operationBlocked: Bool { busy || updateInProgress }
    var outputSuppressed: Bool { dryRun || simulation }
    var canChangeOutputMode: Bool { !isArmed && !simulation && !operationBlocked }
    var updateTransportIsStopped: Bool { !busy && !isArmed && !inputStarting && !inputRunning && !clockRunning }
    var canProbeForUpdates: Bool { automaticUpdateChecks && updateTransportIsStopped && !updateInProgress }

    func saveRecoveryForUpdate() throws {
        saveTask?.cancel()
        try show.save(to: recoveryURL)
    }

    private var engine = ChaseEngine()
    private var freewheel = LTCFreewheel()
    private var lastFollowLabel: Int?
    private var recordingEchoes = RecordingEchoFilter()
    private var recordingRanges = RecordingRangeGuard()
    private var recordingTake: RecordingTakeSession?
    private var recordingPreparationTask: Task<Void, Never>?
    private var recordingPreparationID: UUID?
    private let audio = pc_input_create()!
    private var timer: Timer?
    private var client: ProPresenterClient?
    private var streamTask: Task<Void, Never>?
    private var selectionTask: Task<Void, Never>?
    private var selectionFailure: String?
    private var healthTask: Task<Void, Never>?
    private var playlistPollTask: Task<Void, Never>?
    private var playlistRefreshTask: Task<Void, Never>?
    private var playlistReadID = UUID()
    private var outputTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    private var sessionID = UUID()
    private var transportID = UUID()
    private var recordingUndoID = UUID()
    private var recordingClock = RecordingClockBuffer()
    private var reviewedRecordingSegment: UUID?
    private var bufferedRecording: [BufferedRecordingAction] = []
    private var recordingStartTask: Task<Void, Never>?
    private var recordedStartingSongs = Set<RecordingSongIdentity>()
    private var lastStartupForDedup: (target: SlideTarget, segmentID: UUID)?
    private var lastPosition: SlideStatus.Position?
    private var pending: [(Cue, TimeInterval)] = []
    private var overruns: UInt32 = 0
    private var lastUITick = 0.0
    private var simulationStart = 0.0
    private var simulationBase = 0
    private var lastSimFrame: Int?
    private var rateSamples = 0
    private var rateDetector = LTCFrameRateDetector()
    private var internalClock = InternalTimecodeClock()
    private var lastInternalFrame: Int?
    private var lastLTCReceived: Double?
    private var activity: NSObjectProtocol?
    private let recoveryURL: URL
    private let ltcEvents: LTCEventLog

    init(recoveryDirectory: URL? = nil, preferences: UserDefaults = .standard) {
        self.preferences = preferences
        automaticUpdateChecks = preferences.object(forKey: "automaticUpdateChecks") as? Bool ?? true
        let savedDuration = preferences.object(forKey: "ltcFreewheelSeconds") as? Int ?? 3
        freewheelSeconds = (0...10).contains(savedDuration) ? savedDuration : 3
        let supportName = Bundle.main.object(forInfoDictionaryKey: "ProCueLocalPreview") as? Bool == true ? "ProCue Timeline Preview" : "ProCue"
        let support = recoveryDirectory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(supportName, isDirectory: true)
        recoveryURL = support.appendingPathComponent("Recovery.procue")
        ltcEvents = LTCEventLog(directory: support)
        windowPreferences = WindowPreferences(defaults: preferences)
        cueListPreferences = CueListPreferences(defaults: preferences)
        cueListSort = cueListPreferences.sort
        cueListPlaylist = cueListPreferences.playlist
        let initialLayout: DisplayLayout = supportName == "ProCue Timeline Preview" && preferences.object(forKey: "displayLayout") == nil ? .timeline : windowPreferences.layout
        layout = initialLayout; windowPreferences.layout = initialLayout
        settingsVisible = windowPreferences.settingsVisible
        slideControlsVisible = windowPreferences.slideControlsVisible
        compactCueListVisible = windowPreferences.compactCueListVisible
        do { try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true) }
        catch { errorMessage = "Cannot create the autosave folder: \(error.localizedDescription)"; persistenceError = true }
        if FileManager.default.fileExists(atPath: recoveryURL.path) {
            do { show = try CueShow.load(from: recoveryURL); dirty = true; status = "Recovered the last working show. Save a named copy before rehearsal." }
            catch { errorMessage = "Recovery file could not be loaded: \(error.localizedDescription)" }
        }
        refreshDevices()
        timer = Timer(timeInterval: 0.008, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer!, forMode: .common)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stopInput(reason: "Mac is sleeping. Restart timecode after wake.") }
        }
    }
    var selectedDevice: AudioInputDevice? { devices.first { $0.uid == deviceUID } }
    var setupConnectionReady: Bool { connected || simulation }
    var setupTimecodeReady: Bool { usesInternalClock || inputRunning }
    var setupStepsReady: Int { (setupConnectionReady ? 1 : 0) + (setupTimecodeReady ? 1 : 0) }
    func presentStartupSetup() {
        guard !presentedStartupSetup else { return }
        presentedStartupSetup = true
        showingSetup = true
    }
    var isArmed: Bool { mode != .idle }
    var sortedCues: [Cue] { show.sortedCues }
    var cueListSections: [CueSection] { show.displaySections(sort: cueListSort, playlist: cueListPlaylist) }
    // Include the section order so switching sort repositions the same active cue.
    var cueListScrollRevision: [UUID] { cueListSections.map(\.id) }
    var cueListPlaylistStatus: String {
        if refreshingCueListPlaylist { return "Reading ProPresenter playlist…" }
        if cueListPlaylist == nil { return "Using timecode order until a playlist is loaded." }
        if !connected || simulation { return "Using saved playlist order · offline" }
        if cueListPlaylistError != nil { return "Using saved order · playlist refresh unavailable" }
        return cueListPlaylistIsCurrent ? "Updates while stopped · Refresh anytime" : "Using saved playlist order"
    }
    var lastRecordedCue: Cue? { show.cues.first { $0.id == recordingReceipt?.cueID } }
    var recordingAwaitingVerification: Bool { mode == .record && !bufferedRecording.isEmpty && !locked }
    func clearRecordingFeedback() { recordingReceipt = nil }
    var nextCue: Cue? { show.cueAfter(frame: currentFrame ?? playbackFrame ?? -1) }
    var activeCue: Cue? { mode == .follow ? sortedCues.first(where: { $0.id == lastFired }) : nil }
    var nextCueCountdown: String { guard hasPlaybackClock, let currentFrame else { return "—" }; return show.nextCueCountdown(at: currentFrame) ?? "Done" }
    var canEditShow: Bool { !showLocked && !isArmed && !operationBlocked }
    var followsCueList: Bool { autoFollowCueList && mode == .follow }
    func resetCueIndicators() { lastFired = nil; playbackFrame = nil }
    func sectionIsCollapsed(_ section: CueSection) -> Bool {
        if followsCueList, let playbackFrame { return !show.expandedSections(at: playbackFrame, sections: cueListSections).contains(section.id) }
        return collapsedCueSections.contains(section.id)
    }
    var playbackScrollTarget: String? {
        guard followsCueList, let cue = activeCue ?? nextCue,
              let section = cueListSections.first(where: { $0.cues.contains(where: { $0.id == cue.id }) }) else { return nil }
        return sectionIsCollapsed(section) ? section.id.uuidString : cue.id.uuidString + "/cue"
    }
    var isFreewheeling: Bool { freewheelTenths != nil }
    var hasPlaybackClock: Bool { locked || isFreewheeling }
    var waitingForTimecode: Bool { isArmed && !hasPlaybackClock }
    var freewheelLabel: String? {
        freewheelTenths.map { "FREEWHEEL · \($0 / 10).\($0 % 10)s" }
    }
    func setFreewheelSeconds(_ seconds: Int) {
        guard !isArmed, !operationBlocked, (0...10).contains(seconds) else { return }
        freewheelSeconds = seconds
        preferences.set(seconds, forKey: "ltcFreewheelSeconds")
    }
    var recordingTakeKind: RecordingTakeKind { recordingTake?.kind ?? .addCues }
    var recordButtonTitle: String {
        if preparingRecording { return "Cancel Record" }
        if mode == .record { return "Stop Recording" }
        return selectedRecordingMode.rawValue
    }
    var compactRecordButtonTitle: String {
        if preparingRecording { return "Cancel" }
        if mode == .record { return "End Record" }
        switch selectedRecordingMode {
        case .addCues: return "Add Cues"
        case .replaceSlides: return "Replace\nSlides"
        case .overwriteSection: return "Overwrite\nSection"
        }
    }
    var canToggleRecording: Bool {
        if preparingRecording || mode == .record { return !updateInProgress }
        return mode == .idle && canRecord
    }
    var canSelectRecordingMode: Bool { canEditShow && !manualTakeoverActive }
    func setRecordingMode(_ kind: RecordingTakeKind) {
        guard canSelectRecordingMode else { return }
        selectedRecordingMode = kind
    }
    var followButtonTitle: String { mode == .follow ? (hasPlaybackClock ? "Following" : "Follow Armed") : "Arm Follow" }
    var transportLabel: String {
        if manualTakeoverActive { return "MANUAL CONTROL" }
        if recordingOverlap != nil { return "RECORD PAUSED" }
        if let freewheelLabel { return freewheelLabel }
        if waitingForTimecode { return "ARMED · WAITING" }
        if mode == .record { return recordingTakeKind.rawValue.uppercased() }
        return mode == .follow ? "FOLLOWING" : "IDLE"
    }
    private var sourceReadyToArm: Bool { usesInternalClock || inputRunning }
    var canRecord: Bool {
        sourceReadyToArm && !manualTakeoverActive && !showLocked && !operationBlocked && !persistenceError && (simulation || connected) &&
        (!recordStartingSlide || simulation || (selectionReady && presentation != nil)) &&
        (simulation || (recordSource.includesProPresenter ? streamReady : selectionReady && presentation != nil))
    }
    var canNavigateSlides: Bool {
        (simulation || (connected && selectionReady)) && !manualTakeoverActive && recordingOverlap == nil && !operationBlocked && mode != .follow &&
        (mode != .record || (recordSource.includesProCue && locked))
    }
    var nextSlide: PresentationSlide? { SlideNavigation.next(in: presentation?.slides ?? [], after: currentSlideIndex) }
    var previousSlide: PresentationSlide? { SlideNavigation.previous(in: presentation?.slides ?? [], before: currentSlideIndex) }
    var currentSlide: PresentationSlide? { presentation?.slides.first { $0.index == currentSlideIndex } }
    func nextSlideAction() { if canNavigateSlides, let slide = nextSlide { triggerSlide(slide) } }
    func previousSlideAction() { if canNavigateSlides, let slide = previousSlide { triggerSlide(slide) } }
    var canFollow: Bool { sourceReadyToArm && !manualTakeoverActive && !operationBlocked && show.cues.contains(where: \.enabled) && (dryRun || simulation || connected) }
    var usesInternalClock: Bool { simulation || timecodeSource == .internalClock }
    var clockRunning: Bool { simulation ? simulatedRunning : internalClockRunning }
    var timecodeHeading: String { isFreewheeling ? "ESTIMATED LTC" : simulation ? "REHEARSAL CLOCK" : usesInternalClock ? "INTERNAL CLOCK" : "INCOMING LTC" }
    var timecodeState: String {
        if let freewheelLabel { return freewheelLabel }
        if usesInternalClock { return clockRunning ? "INTERNAL RUNNING" : "CLOCK PAUSED" }
        return locked ? "LTC LOCKED" : inputRunning ? "WAITING FOR LTC" : "INPUT STOPPED"
    }
    var canChangeRate: Bool { !inputRunning && !clockRunning && canEditShow && show.cues.isEmpty && !simulation }

    func changeTimecodeSource(_ source: TimecodeSource) {
        guard !operationBlocked, !simulation, source != timecodeSource else { return }
        stopInput(reason: "Timecode source changed. Start the source, then arm again.")
        timecodeSource = source
        if source == .internalClock { locateInternalClock() }
    }
    func setAutoDetectRate(_ enabled: Bool) {
        guard !inputRunning, !isArmed, !operationBlocked else { return }
        autoDetectRate = enabled; rateDetector.reset(); detectedRate = nil
    }
    func toggleClock() {
        if simulation { toggleSimulation(); return }
        guard timecodeSource == .internalClock, !operationBlocked else { return }
        let now = pc_host_seconds()
        if internalClockRunning {
            internalClock.pause(now: now, rate: show.rate)
            clearRecordingSignal()
            suspendTimecode("Internal clock paused.")
            internalClockRunning = false; locked = false
            if let activity { ProcessInfo.processInfo.endActivity(activity); self.activity = nil }
        } else {
            lastInternalFrame = nil
            internalClock.start(now: now); internalClockRunning = true
            status = isArmed ? "Armed. Waiting for advancing timecode." : "Internal clock running. Ready to record or follow timecode."
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Running show timecode")
        }
        displayInternalPosition(now: now)
    }
    func resetClock() {
        if simulation { rewindSimulation() } else { locateInternalClock() }
    }
    func locateInternalClock() {
        guard timecodeSource == .internalClock, !simulation, !operationBlocked else { return }
        do {
            let tc = try Timecode(internalStartText, rate: show.rate)
            stopInput(reason: "Internal clock set to \(tc.description). Start the clock, then arm again.")
            internalClock.locate(frame: tc.frameNumber, rate: show.rate)
            lastInternalFrame = nil; internalStartText = tc.description
            displayInternalPosition(now: pc_host_seconds())
        } catch { fail(error) }
    }
    func locateBeforeFirstCue() {
        guard let first = sortedCues.first(where: \.enabled) else { return }
        let frame = max(0, show.playbackFrame(for: first) - Int((5 * show.rate.fps).rounded()))
        internalStartText = Timecode(frameNumber: frame, rate: show.rate).description
        locateInternalClock()
    }
    private func displayInternalPosition(now: Double) {
        currentFrame = internalClock.frame(now: now, rate: show.rate)
        clockText = Timecode(frameNumber: currentFrame!, rate: show.rate).description
    }

    func log(_ message: String) {
        logs.insert(LogEntry(message: message), at: 0)
        if logs.count > 250 { logs.removeLast(logs.count - 250) }
    }
    func fail(_ error: Error) { errorMessage = error.localizedDescription; log(error.localizedDescription) }
    var playbackDiagnostics: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development"
        let formatter = ISO8601DateFormatter()
        let activity = logs.reversed().map { "\(formatter.string(from: $0.time))  \($0.message)" }.joined(separator: "\n")
        return """
        ProCue \(version) playback diagnostics — \(formatter.string(from: Date()))
        Mode: \(mode.rawValue) | Timecode: \(clockText) | Locked: \(locked)
        Source: \(timecodeHeading) | Input running: \(inputRunning) | Internal clock running: \(clockRunning)
        Rate: \(show.rate.title) | Detected: \(detectedRate?.title ?? "none")
        Follow freewheel: \(freewheelSeconds) s | State: \(freewheelLabel ?? "inactive")
        Audio input: \(selectedDevice?.name ?? "none") | Channel: \(channel + 1) | Sample rate: \(sampleRate) Hz | Queue overruns: \(overruns)
        ProPresenter: \(connection) | Connected: \(connected) | Dry Run: \(outputSuppressed)
        Manual takeover: \(manualTakeoverActive) | Status: \(status)
        Error: \(errorMessage ?? "none")

        Recent external LTC events (includes previous sessions, UTC):
        \(ltcEvents.report)

        Recent activity (oldest first):
        \(activity)
        """
    }
    func copyPlaybackDiagnostics() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(playbackDiagnostics, forType: .string)
    }
    func refreshDevices() {
        devices = AudioInputDevice.available()
        if deviceUID.isEmpty, let first = devices.first { deviceUID = first.uid }
        if let device = selectedDevice, channel >= device.channels { channel = 0 }
    }
    func startInput() {
        guard timecodeSource == .externalLTC, !inputRunning, !simulation, !operationBlocked else { return }
        busy = true; inputStarting = true
        Task {
            defer { inputStarting = false }
            let allowed: Bool
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: allowed = true
            case .notDetermined: allowed = await AVCaptureDevice.requestAccess(for: .audio)
            default: allowed = false
            }
            busy = false
            guard allowed else { errorMessage = "Allow ProCue in System Settings → Privacy & Security → Microphone, then restart the input."; return }
            refreshDevices()
            guard let device = selectedDevice, (0..<device.channels).contains(channel) else {
                errorMessage = "The selected audio input is unavailable. Refresh devices and select an input channel."; return
            }
            let result = pc_input_start(audio, device.id, UInt32(channel), autoDetectRate ? 30 : show.rate.ltcRate.fps)
            guard result == 0 else { errorMessage = "CoreAudio could not open this input (OSStatus \(result)). Check that the device is online and the channel is available."; return }
            engine.reset(); rateSamples = 0; overruns = 0
            rateDetector.reset(); detectedRate = nil; lastLTCReceived = nil
            inputRunning = true; sampleRate = pc_input_sample_rate(audio)
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development"
            ltcEvents.record("ProCue \(version) · LTC input started at \(Int(sampleRate)) Hz, channel \(channel + 1), show \(show.rate.title).")
            UserDefaults.standard.set(deviceUID, forKey: "audioDeviceUID")
            UserDefaults.standard.set(channel, forKey: "audioChannel")
            status = "Listening for LTC on \(device.name), channel \(channel + 1)."
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Listening to external show timecode")
            log(status)
        }
    }
    func stopInput(reason: String = "LTC input stopped.") {
        stop(reason)
        if inputRunning { pc_input_stop(audio); ltcEvents.endInput() }
        inputRunning = false; peak = 0; engine.reset(); locked = false
        internalClock.pause(now: pc_host_seconds(), rate: show.rate); internalClockRunning = false
        rateDetector.reset(); detectedRate = nil; lastLTCReceived = nil
        simulatedRunning = false; clockText = "--:--:--:--"; currentFrame = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity); self.activity = nil }
    }
    func stop(_ reason: String = "Stopped. All pending cues cancelled.") {
        let wasFollowing = mode == .follow
        resetFreewheel("Transport stopped.")
        recordingPreparationID = nil
        recordingPreparationTask?.cancel(); recordingPreparationTask = nil
        if preparingRecording { preparingRecording = false; busy = false }
        cancelPendingOutput()
        clearRecordingSignal(); recordedStartingSongs.removeAll()
        recordingOverlap = nil
        recordingTake = nil
        engine.stop(reason); mode = .idle; status = reason
        log(wasFollowing ? "Follow stopped at \(clockText): \(reason)" : reason)
    }
    /// The shared Record control toggles a take without stopping the timecode
    /// source. Refresh selection before arming the already-selected mode.
    func requestRecording() {
        if preparingRecording { stop("Recording preparation cancelled. Timecode continues."); return }
        if mode == .record {
            stop("Recording stopped. Timecode continues; Undo restores this pass.")
            return
        }
        guard mode == .idle, canRecord else { return }
        recordingTake = nil
        let kind = selectedRecordingMode
        if let client, !simulation {
            busy = true; preparingRecording = true
            let preparationID = UUID(); recordingPreparationID = preparationID
            let token = transportID, session = sessionID, snapshot = show
            recordingPreparationTask = Task {
                defer {
                    if recordingPreparationID == preparationID {
                        busy = false; preparingRecording = false
                        recordingPreparationID = nil; recordingPreparationTask = nil
                    }
                }
                do {
                    let selected = try await client.focusedPresentation()
                    guard !Task.isCancelled, recordingPreparationID == preparationID,
                          token == transportID, session == sessionID, snapshot == show else { return }
                    busy = false; preparingRecording = false
                    recordingPreparationID = nil; recordingPreparationTask = nil
                    guard canRecord else { return }
                    if presentation?.hasSameSelection(as: selected) != true { currentSlideIndex = nil }
                    presentation = selected; selectionReady = true
                    prepareRecording(selected, kind: kind)
                } catch {
                    guard !Task.isCancelled, recordingPreparationID == preparationID,
                          token == transportID, session == sessionID else { return }
                    fail(error)
                }
            }
        } else if let presentation { prepareRecording(presentation, kind: kind) }
        else { arm(.record) }
    }
    private func prepareRecording(_ presentation: Presentation, kind: RecordingTakeKind) {
        let request = RecordingTakeSnapshot(presentation: presentation, show: show)
        do {
            recordingTake = kind == .addCues ? nil : try RecordingTakeSession(request: request, kind: kind)
            arm(.record)
            if mode != .record { recordingTake = nil }
        } catch { recordingTake = nil; fail(error) }
    }
    func restartAsReplaceSlides() {
        guard mode == .record, recordingOverlap != nil else { return }
        stop("Starting Replace Slides for the selected song at the current timecode.")
        setRecordingMode(.replaceSlides)
        requestRecording()
    }
    func arm(_ requested: ChaseEngine.Mode) {
        guard !isArmed else { stop(); return }
        guard !operationBlocked else { return }
        checkTimecodeFreshness()
        guard requested == .record ? canRecord : canFollow else { return }
        do { try show.validate() } catch { fail(error); return }
        if requested == .follow, !dryRun, !simulation, let client {
            busy = true
            status = "Checking cue targets in ProPresenter…"
            let token = transportID
            let snapshot = show
            Task {
                defer { busy = false }
                do {
                    let targets = snapshot.cues.filter(\.enabled).map(\.target)
                    for target in Set(targets) { try await client.validate(target) }
                    guard token == transportID, snapshot == show else { return }
                    finishArming(requested)
                } catch {
                    guard token == transportID else { return }
                    stop("Cue target check failed."); fail(error)
                }
            }
            return
        }
        finishArming(requested)
    }
    private func finishArming(_ requested: ChaseEngine.Mode) {
        checkTimecodeFreshness()
        guard sourceReadyToArm, !updateInProgress, !manualTakeoverActive,
              requested != .record || (!showLocked && !persistenceError && (simulation || connected)),
              requested != .follow || (dryRun || simulation || connected) else { return }
        guard engine.arm(requested) else { return }
        cancelPendingOutput(); lastFired = nil; mode = requested; playbackFrame = nil
        if requested == .record {
            recordingUndoID = UUID()
            clearRecordingFeedback()
            var protectedShow = show
            if let take = recordingTake { protectedShow.cues.removeAll { take.originalIDs.contains($0.id) } }
            recordingRanges.begin(show: protectedShow)
            if engine.locked, let frame = engine.currentFrame { reviewRecordingRange(at: frame) }
            clearRecordingSignal(); recordedStartingSongs.removeAll()
            if engine.locked, let frame = engine.currentFrame {
                trackRecordingClock(RecordingClockSample(hostTime: pc_host_seconds(), value: .internalFrame(frame, show.rate)), verifiedRate: show.rate)
                guard advanceOverwrite(at: frame) else { return }
                flushBufferedRecording()
            }
        }
        status = transportStatus
        log(status)
    }
    func setShowLocked(_ enabled: Bool) {
        guard !updateInProgress else { return }
        if enabled && mode == .record { stop("Recording stopped. Show locked.") }
        showLocked = enabled
        if enabled { showingManualCue = false; editingCue = nil; shiftingSong = nil; pendingSongDeletion = nil }
        log(enabled ? "Show locked. Cue editing and recording are disabled." : "Show unlocked.")
    }
    func renameShow(_ name: String) {
        guard canEditShow, show.name != name else { return }
        performShowEdit("Rename Show", groupingKey: "show-name") { show.name = name }
    }
    func setPlaybackOffset(_ value: Int) {
        guard canEditShow else { return }
        var candidate = show; candidate.playbackOffsetFrames = min(300, max(-300, value))
        do { try candidate.validate(); performShowEdit("Change Playback Offset", groupingKey: "playback-offset") { show = candidate } } catch { fail(error) }
    }
    func manualTakeover(bringProPresenterForward: Bool = true) {
        manualTakeoverActive = true
        stop("Manual takeover. ProCue automation stopped.")
        alwaysOnTop = false; showingManualCue = false; showingSetup = false; editingCue = nil; shiftingSong = nil; pendingSongDeletion = nil
        guard bringProPresenterForward else { return }
        // Drop the floating level immediately, before activating ProPresenter.
        for window in NSApp?.windows ?? [] { window.level = .normal }
        if let proPresenter = NSRunningApplication.runningApplications(withBundleIdentifier: "com.renewedvision.propresenter").first {
            proPresenter.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
        }
    }
    func enableAutomation() {
        guard manualTakeoverActive, !operationBlocked else { return }
        manualTakeoverActive = false
        guard canFollow else {
            manualTakeoverActive = true
            let reason: String
            if !sourceReadyToArm { reason = "Start LTC Input in Setup, then click Enable ProCue again. LTC does not need to be playing yet." }
            else if !show.cues.contains(where: \.enabled) { reason = "This show has no enabled cues to follow." }
            else { reason = "Connect ProPresenter in Setup, then click Enable ProCue again." }
            status = "Manual control remains active. \(reason)"
            errorMessage = "Could not resume Follow. \(reason)"
            log(status)
            return
        }
        stop("ProCue enabled. Arming Follow…")
        arm(.follow)
    }
    private func reviewRecordingRange(at frame: Int) {
        guard engine.mode == .record, recordingOverlap == nil else { return }
        if let conflict = recordingRanges.conflict(at: frame, lookahead: Int((3 * show.rate.fps).rounded())) {
            recordingOverlap = conflict
            if recordingTake != nil { recordingTake?.pauseForOverlap(); bufferedRecording.removeAll() }
            log("Recording paused before existing range: \(conflict.song). Choose Replace Slides, Add Alongside, or Stop.")
        }
    }
    func allowRecordingOverlap() {
        guard !showLocked, !manualTakeoverActive, engine.mode == .record, let overlap = recordingOverlap else { return }
        recordingRanges.approve(overlap); recordingOverlap = nil
        log("Additional take allowed for \(overlap.song). Existing cues preserved.")
        if let frame = engine.currentFrame { reviewRecordingRange(at: frame) }
        flushBufferedRecording()
    }
    private func cancelPendingOutput() {
        transportID = UUID(); outputTask?.cancel(); outputTask = nil; pending.removeAll()
        recordingEchoes.reset()
    }
    private func suspendTimecode(_ reason: String) {
        if engine.locked && !freewheel.running { cancelPendingOutput() }
        engine.suspend(reason)
    }
    private var followPosition: Int? {
        freewheel.cursor ?? (engine.locked ? engine.currentFrame : nil)
    }
    private func resetFreewheel(_ reason: String) {
        if freewheel.running {
            cancelPendingOutput()
            ltcEvents.record("Freewheel cancelled. \(reason)")
        }
        freewheel.reset()
        lastFollowLabel = nil
        if freewheelTenths != nil { freewheelTenths = nil }
    }
    private func advanceFreewheel(now: Double) {
        guard engine.mode == .follow, inputRunning, !usesInternalClock, !manualTakeoverActive else { return }
        switch freewheel.advance(now: now, show: show) {
        case .idle: break
        case let .running(tenths, cue):
            if freewheelTenths == nil {
                ltcEvents.record("Freewheel started. Limit \(freewheelSeconds) s from the last locked LTC frame.")
            }
            if freewheelTenths != tenths { freewheelTenths = tenths }
            if let cue { enqueue(cue, at: now) }
        case .expired:
            cancelPendingOutput()
            freewheelTenths = nil
            if engine.locked { engine.suspend("Freewheel expired. Waiting for LTC.") }
            ltcEvents.record("Freewheel ended at the time limit or midnight. Follow remains armed.")
            log("Freewheel ended. Cues paused until LTC locks again.")
        }
    }
    private func checkTimecodeFreshness(now: Double = pc_host_seconds()) {
        advanceFreewheel(now: now)
        let wasLocked = engine.locked
        let previous = engine.currentFrame
        engine.watchdog(now: now)
        if wasLocked && !engine.locked {
            if inputRunning {
                reportLTCLoss(at: previous, now: now, lastWord: lastLTCReceived, reason: "No advancing LTC for 250 ms.")
            }
            if !freewheel.running { cancelPendingOutput() }
            clearRecordingSignal()
        }
    }
    private func reportLTCLoss(at position: Int?, now: Double, lastWord: Double?, reason: String) {
        let timecode = position.map { Timecode(frameNumber: $0, rate: show.rate).description } ?? clockText
        let lastBuffer = pc_input_last_buffer_time(audio)
        let audioAge = lastBuffer > 0 ? "\(Int(max(0, now - lastBuffer) * 1000)) ms" : "unknown"
        let wordAge = lastWord.map { "\(Int(max(0, now - $0) * 1000)) ms" } ?? "unknown"
        let level = String(format: "%.4f", pc_input_peak(audio))
        ltcEvents.lost(at: now, details: "at \(timecode) (\(engine.mode.rawValue)). \(reason) Previous decoded word age \(wordAge), audio buffer age \(audioAge), peak \(level).")
    }
    private var transportStatus: String {
        if manualTakeoverActive { return "Manual takeover active. ProCue sends no cues. Enable ProCue to resume Follow automatically." }
        if freewheel.running { return "LTC interrupted. Follow is running on estimated timecode until LTC locks or the timer expires." }
        if recordingOverlap != nil { return "Recording paused: review the existing cue range before adding another take." }
        if engine.mode != .idle && !engine.locked {
            return "\(engine.mode == .record ? "Record" : "Follow") armed · \(engine.stopReason ?? "Waiting for timecode.")"
        }
        if engine.mode == .record {
            let source = recordSource == .both ? "ProPresenter clicks and ProCue buttons" : recordSource.rawValue.lowercased()
            if let take = recordingTake { return "\(take.kind.rawValue) · \(take.request.presentation.id.name) · \(source). Stop, then Undo to restore the previous cues." }
            return "Recording \(source)."
        }
        if engine.mode == .follow { return "Chasing timecode. On relock, restore the latest cue, then follow forward." }
        return engine.stopReason ?? status
    }
    func tick(now: Double = pc_host_seconds()) {
        let previousMode = engine.mode
        if simulation, simulatedRunning {
            let frame = simulationBase + Int((now - simulationStart) * show.rate.fps)
            if frame != lastSimFrame {
                lastSimFrame = frame
                trackRecordingClock(RecordingClockSample(hostTime: now, value: .internalFrame(frame % show.rate.framesPerDay, show.rate)), verifiedRate: show.rate)
                accept(frame: frame % show.rate.framesPerDay, at: now)
            }
        } else if internalClockRunning {
            let frame = internalClock.frame(now: now, rate: show.rate)
            if frame != lastInternalFrame {
                lastInternalFrame = frame
                trackRecordingClock(RecordingClockSample(hostTime: now, value: .internalFrame(frame, show.rate)), verifiedRate: show.rate)
                accept(frame: frame, at: now)
            }
        } else if inputRunning {
            if pc_input_error(audio) != 0 {
                stopInput(reason: "Audio input failed (OSStatus \(pc_input_error(audio))). Reconnect the device and restart input.")
                return
            }
            let drops = pc_input_overruns(audio)
            if drops != overruns {
                overruns = drops
                recoverInputDelay("Audio queue overflow.")
            }
            var frame = PCFrame()
            while pc_input_read(audio, &frame) != 0 {
                receiveLTCFrame(frame, now: now)
            }
        }
        checkTimecodeFreshness(now: now)
        if previousMode != .idle && engine.mode == .idle {
            stop(engine.stopReason ?? "Transport stopped.")
        }
        if now - lastUITick >= 1.0 / 30 {
            lastUITick = now
            let realLock = engine.locked && !freewheel.running
            if locked != realLock { locked = realLock }
            if mode != engine.mode { mode = engine.mode }
            let position = engine.mode == .follow ? followPosition : engine.currentFrame
            if engine.mode == .follow, let position, playbackFrame != position { playbackFrame = position }
            if (!usesInternalClock || clockRunning), currentFrame != position { currentFrame = position }
            if let frame = position {
                let text = Timecode(frameNumber: frame, rate: show.rate).description
                if clockText != text { clockText = text }
            }
            if inputRunning {
                let value = pc_input_peak(audio)
                if peak != value { peak = value }
            }
            let message = transportStatus
            if status != message { status = message }
        }
    }
    /// Shared by the audio input and deterministic decoder/integration checks.
    func receiveLTCFrame(_ frame: PCFrame, now: Double) {
        guard now - frame.hostSeconds < 0.15 else {
            recoverInputDelay("Timecode processing fell behind by \(Int((now - frame.hostSeconds) * 1000)) ms.", now: now); return
        }
        let wasLocked = engine.locked, previous = engine.currentFrame, previousWord = lastLTCReceived
        let previousGeneration = rateDetector.generation
        defer {
            if wasLocked && !engine.locked {
                var reason = engine.stopReason ?? "Waiting for LTC."
                if rateDetector.generation != previousGeneration { reason += " Decoder timing or format discontinuity." }
                if let fps = rateDetector.measuredFPS { reason += String(format: " Measured %.4f fps.", fps) }
                reportLTCLoss(at: previous, now: now, lastWord: previousWord, reason: reason)
            } else if !wasLocked && engine.locked, let position = engine.currentFrame {
                ltcEvents.locked(at: now, details: "at \(Timecode(frameNumber: position, rate: show.rate).description), \(show.rate.title).")
            }
        }
        let elapsed = lastLTCReceived.map { frame.hostSeconds - $0 }
        if let elapsed, elapsed >= engine.lossTimeout {
            rateDetector.reset(preservingRate: true); detectedRate = nil
        }
        lastLTCReceived = frame.hostSeconds
        guard frame.reverse == 0 else {
            resetFreewheel("Reverse LTC.")
            rateDetector.reset(); detectedRate = nil; clearRecordingSignal()
            suspendTimecode("Waiting for forward LTC."); return
        }
        let sample = RecordingClockSample(hostTime: frame.hostSeconds, value: .ltc(hours: Int(frame.hours), minutes: Int(frame.minutes),
            seconds: Int(frame.seconds), frames: Int(frame.frames), drop: frame.dropFrame != 0))
        if engine.mode == .follow {
            let label = sample.frame(at: show.rate)
            if let label, label != lastFollowLabel, freewheel.agrees(with: label, at: frame.hostSeconds) {
                lastFollowLabel = label
            } else {
                resetFreewheel("LTC stopped advancing, changed format or moved to another position.")
                lastFollowLabel = label
            }
        }
        var forwardWordDelta: Int?
        if engine.mode == .follow, engine.locked, let prior = engine.currentFrame,
           let elapsed, elapsed > 0, elapsed < engine.lossTimeout, rateDetector.rate == show.rate.ltcRate,
           let number = sample.frame(at: show.rate) {
            forwardWordDelta = (number - prior) / show.rate.ltcFrameMultiplier
        }
        let generation = rateDetector.generation
        let detected = rateDetector.observe(sampleStart: frame.sampleStart, sampleEnd: frame.sampleEnd,
                                            sampleRate: frame.sampleRate, dropFrame: frame.dropFrame != 0,
                                            forwardWordDelta: forwardWordDelta)
        if rateDetector.generation != generation { clearRecordingSignal() }
        if detectedRate != detected { detectedRate = detected }
        trackRecordingClock(sample, verifiedRate: detected == show.rate.ltcRate ? show.rate : nil)
        guard let detected else {
            rateSamples = 0; suspendTimecode("Verifying LTC rate… waiting for steady timecode."); return
        }
        // Erasing the last cue during an overwrite does not make an established
        // show eligible for a rate change (or clear this pass's undo history).
        if autoDetectRate, !showLocked, show.cues.isEmpty, !editHistory.containsCueTiming, recordingTake?.request.show.cues.isEmpty != false, show.rate != detected {
            suspendTimecode("Detected \(detected.title). Acquiring timecode…")
            clearShowHistory(); show.rate = detected; changed()
        }
        guard detected == show.rate.ltcRate, let number = sample.frame(at: show.rate) else {
            resetFreewheel("Incompatible LTC rate or label.")
            rateSamples = 0; clearRecordingSignal()
            suspendTimecode("Incoming LTC is \(detected.title); this show needs \(show.rate.ltcRate.title). Waiting for the matching rate."); return
        }
        rateSamples += 1
        if rateSamples >= 3 {
            accept(frame: number, at: frame.hostSeconds, bridgedLTCWords: rateDetector.bridgedWords)
            if rateDetector.bridgedWords > 0, engine.locked {
                ltcEvents.record("Follow kept lock at \(Timecode(frameNumber: number, rate: show.rate).description). Missing LTC words: \(rateDetector.bridgedWords). Audio timing matched the next label.")
            }
            if engine.locked, engine.mode == .idle, engine.stopReason?.hasPrefix("Verifying LTC") == true {
                engine.stop("LTC locked at \(detected.title). Ready to record or follow.")
            }
        }
    }
    /// Old audio is discarded. Follow retains operator intent and chases once
    /// fresh LTC is verified; it never sends cues from the discarded backlog.
    func recoverInputDelay(_ reason: String, now: Double = pc_host_seconds()) {
        resetFreewheel("Delayed audio input.")
        let following = engine.mode == .follow
        let hadSignal = engine.currentFrame != nil
        if engine.locked { reportLTCLoss(at: engine.currentFrame, now: now, lastWord: lastLTCReceived, reason: reason) }
        rateDetector.reset(preservingRate: following); detectedRate = nil; rateSamples = 0
        lastLTCReceived = nil; clearRecordingSignal(); cancelPendingOutput()
        if following {
            engine.suspend("\(reason) Follow remains armed; waiting for fresh LTC.")
            if hadSignal { log("\(reason) Discarded delayed LTC; Follow remains armed and will chase the current cue.") }
        } else { engine.reset("\(reason) Re-arm after the Mac recovers.") }
    }
    private func accept(frame: Int, at now: Double, bridgedLTCWords: Int = 0) {
        let wasLocked = engine.locked, previous = engine.currentFrame
        var cues = engine.receive(frame: frame, now: now, show: show, bridgedLTCWords: bridgedLTCWords)
        if wasLocked && !engine.locked {
            resetFreewheel("Timecode position changed.")
            cancelPendingOutput()
        }
        if engine.mode == .follow, inputRunning, !usesInternalClock, engine.locked, previous != frame {
            if freewheel.running {
                freewheelTenths = nil
                ltcEvents.record("Freewheel resynced at \(Timecode(frameNumber: frame, rate: show.rate).description).")
            }
            cues = freewheel.synchronize(frame: frame, at: now, show: show, seconds: freewheelSeconds, receivedCues: cues)
        }
        if engine.locked, engine.mode == .record {
            if reviewedRecordingSegment != recordingClock.segmentID,
               let first = recordingClock.firstVerified(at: show.rate)?.frame {
                reviewedRecordingSegment = recordingClock.segmentID
                reviewRecordingRange(at: first)
            }
            reviewRecordingRange(at: frame)
            guard advanceOverwrite(at: frame) else { return }
            flushBufferedRecording()
        }
        for cue in cues { enqueue(cue, at: now) }
    }

    func connect() {
        guard !connecting else { return }
        disconnect()
        guard let number = Int(port), (1...65535).contains(number) else { errorMessage = "Enter a port from 1 to 65535."; return }
        let newClient = ProPresenterClient(port: number)
        client = newClient; connecting = true; connection = "Connecting…"
        let token = sessionID
        Task {
            do {
                let version = try await newClient.version()
                guard token == sessionID else { return }
                connecting = false; connected = true; connection = version
                UserDefaults.standard.set(port, forKey: "apiPort")
                log("Connected to \(version) at 127.0.0.1:\(port).")
                startObservation(newClient, token: token)
                refreshCueListPlaylist()
                playlistPollTask = Task { [weak self] in
                    while !Task.isCancelled {
                        do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
                        guard let self, token == self.sessionID else { return }
                        // Keep the visual order steady during a take/performance.
                        // Operators can explicitly refresh in any transport mode.
                        if !self.isArmed { self.refreshCueListPlaylist() }
                    }
                }
                selectionTask = Task { [weak self] in
                    while !Task.isCancelled {
                        guard let self, token == self.sessionID else { return }
                        if !self.simulation && self.mode != .follow {
                            do {
                                let value = try await newClient.focusedPresentation()
                                guard !Task.isCancelled, token == self.sessionID else { return }
                                self.installPresentation(value)
                                self.selectionFailure = nil; if !self.selectionReady { self.selectionReady = true }
                            } catch {
                                guard !Task.isCancelled, token == self.sessionID else { return }
                                if self.selectionReady { self.selectionReady = false }
                                if self.mode == .record && self.recordSource == .proCue { self.stop("ProPresenter selection is unavailable. Reload before recording.") }
                                if self.selectionFailure != error.localizedDescription {
                                    self.selectionFailure = error.localizedDescription
                                    self.log(error.localizedDescription)
                                }
                            }
                        }
                        do { try await Task.sleep(nanoseconds: 500_000_000) } catch { return }
                    }
                }
                healthTask = Task { [weak self] in
                    while !Task.isCancelled {
                        do {
                            try await Task.sleep(nanoseconds: 2_000_000_000)
                            _ = try await newClient.version()
                        } catch {
                            guard !Task.isCancelled, let self, token == self.sessionID else { return }
                            self.connectionFailed(error); return
                        }
                    }
                }
            } catch {
                guard token == sessionID else { return }
                connectionFailed(error)
            }
        }
    }
    func manualCuePlaylist() async throws -> PresentationPlaylist {
        guard connected, let client, !simulation else { throw ProCueError.api("Connect ProPresenter to browse the selected playlist.") }
        let session = sessionID
        let request = UUID(); playlistReadID = request
        let value = try await client.focusedPlaylist()
        guard !Task.isCancelled, session == sessionID else { throw CancellationError() }
        if request == playlistReadID {
            if cueListPlaylist != value {
                cueListPlaylist = value
                cueListPreferences.playlist = value
            }
            cueListPlaylistIsCurrent = true; cueListPlaylistError = nil
        }
        return value
    }
    func refreshCueListPlaylist() {
        guard connected, !simulation, !refreshingCueListPlaylist else { return }
        refreshingCueListPlaylist = true
        let session = sessionID
        playlistRefreshTask = Task { [weak self] in
            guard let self else { return }
            defer { if session == self.sessionID { self.refreshingCueListPlaylist = false; self.playlistRefreshTask = nil } }
            do { _ = try await self.manualCuePlaylist() }
            catch {
                guard !Task.isCancelled, session == self.sessionID else { return }
                if self.cueListPlaylistError != error.localizedDescription { self.log("Playlist order: \(error.localizedDescription)") }
                self.cueListPlaylistError = error.localizedDescription
                self.cueListPlaylistIsCurrent = false
            }
        }
    }
    func manualCuePresentation(for target: SlideTarget) async throws -> Presentation {
        guard connected, let client, !simulation else { throw ProCueError.api("Connect ProPresenter to load this song's slides.") }
        let session = sessionID
        let value = try await client.resolvedPresentation(for: target)
        guard !Task.isCancelled, session == sessionID else { throw CancellationError() }
        return value
    }
    private func connectionFailed(_ error: Error) {
        disconnect(); connection = "Connection failed"; fail(error)
    }
    func disconnect() {
        if isArmed { stop("ProPresenter disconnected. Reconnect, then arm again.") }
        sessionID = UUID(); streamTask?.cancel(); healthTask?.cancel(); selectionTask?.cancel()
        playlistPollTask?.cancel(); playlistPollTask = nil
        playlistRefreshTask?.cancel(); playlistRefreshTask = nil
        refreshingCueListPlaylist = false; cueListPlaylistIsCurrent = false; cueListPlaylistError = nil
        selectionTask = nil; selectionReady = false
        streamTask = nil; healthTask = nil; client?.close(); client = nil
        connected = false; connecting = false; streamReady = false; lastPosition = nil
        connection = "Disconnected"
    }
    private func startObservation(_ client: ProPresenterClient, token: UUID) {
        streamTask = Task { [weak self] in
            do {
                try await client.observeSlides { [weak self] status in
                    await self?.observed(status, token: token)
                }
            } catch {
                guard !Task.isCancelled, let self, token == self.sessionID else { return }
                self.streamReady = false
                if self.mode == .record && self.recordSource.includesProPresenter { self.stop("Slide event stream disconnected. Reconnect to record again.") }
                self.log("Slide observation unavailable: \(error.localizedDescription)")
            }
        }
    }
    private func observed(_ value: SlideStatus, token: UUID) async {
        guard token == sessionID else { return }
        let wasReady = streamReady; streamReady = true
        let previous = lastPosition; lastPosition = value.presentation_index
        guard let position = value.presentation_index else { return }
        // Timestamp and classify before any asynchronous reads of the active arrangement.
        checkTimecodeFreshness()
        let now = pc_host_seconds()
        let echo = recordingEchoes.consume(presentationID: position.presentation_id.uuid, slideIndex: position.index, at: now)
        let sample = recordingClock.sample(at: now)
        let segmentID = recordingClock.segmentID
        let duringAcquisition = !engine.locked
        let takeID = recordingUndoID
        let recording = wasReady && position != previous && engine.mode == .record && sample != nil && recordingOverlap == nil &&
            recordSource.includesProPresenter && !simulation && !echo
        let recordingToken = transportID
        if echo { return }
        guard recording || (outputTask == nil && !simulation) else { return }
        guard let client else { return }
        do {
            let active = try await client.activePresentation()
            let latest = try await client.status()
            guard token == sessionID,
                  recording ? (takeID == recordingUndoID && engine.mode == .record && segmentID == recordingClock.segmentID) : recordingToken == transportID else { return }
            guard active.id.uuid == position.presentation_id.uuid, latest.presentation_index == position else {
                if recording { throw ProCueError.api("ProPresenter advanced before its arrangement could be verified. Recording stopped; retry this section.") }
                return
            }
            if let presentation, active.hasSameSelection(as: presentation) { currentSlideIndex = position.index }
            if recording, let sample {
                let target = try active.target(at: position.index)
                guard bufferedRecording.count < 128 else { stop("Too many slide changes are waiting for timecode verification. Re-arm after checking LTC."); return }
                bufferedRecording.append(BufferedRecordingAction(target: target, label: active.slides[position.index].title,
                    sample: sample, segmentID: segmentID, isStartingSlide: false, arrivedDuringAcquisition: duringAcquisition))
                if duringAcquisition { log("Holding slide \(position.index + 1) until LTC is verified.") }
                flushBufferedRecording()
            }
        } catch {
            guard token == sessionID, recording ? (takeID == recordingUndoID && engine.mode == .record) : recordingToken == transportID else { return }
            if recording { stop("Could not verify the recorded slide's arrangement."); fail(error) }
        }
    }
    private func installPresentation(_ value: Presentation) {
        guard presentation?.hasSameSelection(as: value) != true else { return }
        // Recording spans songs; each cue retains its own selected arrangement.
        presentation = value; currentSlideIndex = nil
        if let client, !simulation {
            let token = sessionID
            Task {
                guard let active = try? await client.activePresentation(),
                      let position = try? await client.status().presentation_index,
                      token == sessionID, currentSlideIndex == nil,
                      presentation?.hasSameSelection(as: value) == true,
                      active.hasSameSelection(as: value), position.presentation_id.uuid == value.id.uuid else { return }
                currentSlideIndex = position.index
            }
        }
        log("Loaded \(value.id.name) · \(value.arrangementName): \(value.slides.count) slides.")
    }
    func loadFocused() {
        guard let client, connected, !isArmed else { return }
        busy = true; let token = sessionID
        Task {
            defer { busy = false }
            do {
                let value = try await client.focusedPresentation()
                guard token == sessionID else { return }
                installPresentation(value); selectionReady = true
            } catch { fail(error) }
        }
    }
    func triggerSlide(_ slide: PresentationSlide) {
        guard canNavigateSlides, slide.enabled, let presentation,
              mode != .record || recordSource.includesProCue else { return }
        let target: SlideTarget
        do { target = try presentation.target(at: slide.index) } catch { fail(error); return }
        if mode == .record {
            guard capture(target: target, label: slide.title) else { return }
        }
        currentSlideIndex = slide.index
        let cue = Cue(label: slide.title, frame: engine.currentFrame ?? 0, target: target)
        enqueue(cue, at: pc_host_seconds())
    }
    private func clearRecordingSignal() {
        recordingStartTask?.cancel(); recordingStartTask = nil
        recordingClock.reset(); bufferedRecording.removeAll(); lastStartupForDedup = nil
        reviewedRecordingSegment = nil
    }
    private func trackRecordingClock(_ sample: RecordingClockSample, verifiedRate: FrameRate?) {
        guard engine.mode == .record else { return }
        let newSegment = recordingClock.append(sample, verifiedRate: verifiedRate)
        guard newSegment else { return }
        if !bufferedRecording.isEmpty { log("Discarded unverified recording events after a timecode interruption or seek.") }
        recordingStartTask?.cancel(); recordingStartTask = nil
        bufferedRecording.removeAll(); lastStartupForDedup = nil
        guard recordStartingSlide, recordingTakeKind == .addCues else { return }
        let segmentID = recordingClock.segmentID, takeID = recordingUndoID
        if let client, !simulation {
            // Selection polling can lag a song change. Snapshot the actual focused
            // arrangement now, then retain it even if the operator browses elsewhere.
            recordingStartTask = Task { [weak self] in
                guard let self else { return }
                do {
                    let selected = try await client.focusedPresentation()
                    guard !Task.isCancelled, self.engine.mode == .record, takeID == self.recordingUndoID,
                          segmentID == self.recordingClock.segmentID else { return }
                    self.recordingStartTask = nil
                    self.prepareStartingSlide(selected, sample: sample)
                    self.flushBufferedRecording()
                } catch {
                    guard !Task.isCancelled, self.engine.mode == .record, takeID == self.recordingUndoID,
                          segmentID == self.recordingClock.segmentID else { return }
                    self.recordingStartTask = nil
                    self.stop("Could not verify the starting slide. Reload the selected presentation and arm again."); self.fail(error)
                }
            }
        } else if let presentation { prepareStartingSlide(presentation, sample: sample) }
    }
    private func prepareStartingSlide(_ presentation: Presentation, sample: RecordingClockSample) {
        guard let first = presentation.slides.first(where: \.enabled), let target = try? presentation.target(at: first.index),
              !recordedStartingSongs.contains(RecordingSongIdentity(target)) else { return }
        bufferedRecording.insert(BufferedRecordingAction(target: target, label: first.title, sample: sample,
            segmentID: recordingClock.segmentID, isStartingSlide: true, arrivedDuringAcquisition: true), at: 0)
        log("Starting slide ready: \(presentation.id.name) · \(presentation.arrangementName). Waiting for verified timecode.")
    }
    private func flushBufferedRecording() {
        guard engine.mode == .record, engine.locked, recordingStartTask == nil, !bufferedRecording.isEmpty else { return }
        // Resolve labels only after rate and forward continuity are established.
        // Freeze the result before an overlap confirmation can pause recording.
        bufferedRecording = bufferedRecording.compactMap { action in
            guard action.segmentID == recordingClock.segmentID else { return nil }
            var resolved = action
            if resolved.frame == nil {
                resolved.frame = action.isStartingSlide ? recordingClock.firstVerified(at: show.rate)?.frame : recordingClock.resolve(action.sample, at: show.rate)
            }
            if resolved.frame == nil { log("Discarded a recording event outside the verified forward timecode segment."); return nil }
            return resolved
        }
        guard recordingOverlap == nil else { return }
        while let action = bufferedRecording.first, let frame = action.frame {
            // A first-slide click during startup confirms the automatic opening cue;
            // it must not schedule the opening slide's actions twice.
            if !action.isStartingSlide, action.arrivedDuringAcquisition,
               let initial = lastStartupForDedup, initial.segmentID == action.segmentID, initial.target == action.target {
                bufferedRecording.removeFirst(); continue
            }
            guard capture(target: action.target, label: action.label, frame: frame) else { return }
            bufferedRecording.removeFirst()
            if action.isStartingSlide {
                recordedStartingSongs.insert(RecordingSongIdentity(action.target))
                lastStartupForDedup = (action.target, action.segmentID)
                log("Recorded starting slide at \(Timecode(frameNumber: frame, rate: show.rate).description); no extra slide trigger was sent.")
            } else { lastStartupForDedup = nil }
        }
    }
    @discardableResult private func capture(target: SlideTarget, label: String, frame capturedFrame: Int? = nil) -> Bool {
        checkTimecodeFreshness()
        guard !showLocked, !manualTakeoverActive, engine.mode == .record, engine.locked,
              let frame = capturedFrame ?? engine.currentFrame else { return false }
        reviewRecordingRange(at: frame)
        guard recordingOverlap == nil else { return false }
        if let take = recordingTake, RecordingSongIdentity(target) != take.identity {
            stop("Recording stopped: the selected song or arrangement changed. Start another recording for the new song.")
            return false
        }
        guard advanceOverwrite(at: engine.currentFrame ?? frame) else { return false }
        let cue = Cue(label: label, frame: frame, target: target)
        let removed = recordingTake?.slideRemovalIDs(for: target, in: show) ?? []
        performShowEdit(recordingTakeKind.undoName, groupingKey: recordingUndoID.uuidString) {
            removeReplacedCues(removed)
            show.cues.append(cue); selectedCue = cue.id
            // An empty overwritten section may temporarily remove the last cue.
            // Restore its saved grid if this pass records another cue for the song.
            if show.timelineGrids?[target.timelineSongKey] == nil,
               let grid = recordingTake?.request.show.timelineGrids?[target.timelineSongKey] {
                if show.timelineGrids == nil { show.timelineGrids = [:] }
                show.timelineGrids?[target.timelineSongKey] = grid
            }
            if let section = cueListSections.first(where: { $0.cues.contains(where: { $0.id == cue.id }) }) { collapsedCueSections.remove(section.id) }
        }
        recordingReceipt = RecordingReceipt(cueID: cue.id, count: (recordingReceipt?.count ?? 0) + 1, capturedAt: Date())
        log("Recorded \(Timecode(frameNumber: frame, rate: show.rate).description) · \(label)")
        return true
    }
    /// Overwrite only the selected occurrence during verified, continuous input.
    /// Blank recorded sections erase old cues too; arming without LTC does not.
    private func advanceOverwrite(at frame: Int) -> Bool {
        guard recordingTakeKind == .overwriteSection, engine.mode == .record, engine.locked else { return true }
        guard recordingOverlap == nil, let first = recordingClock.firstVerified(at: show.rate)?.frame else { return true }
        do {
            try recordingTake?.advance(frame: frame, firstVerifiedFrame: first, segmentID: recordingClock.segmentID)
            let ids = recordingTake?.sectionRemovalIDs() ?? []
            if show.cues.contains(where: { ids.contains($0.id) }) {
                performShowEdit(RecordingTakeKind.overwriteSection.undoName, groupingKey: recordingUndoID.uuidString) { removeReplacedCues(ids) }
            }
            return true
        } catch { stop(error.localizedDescription); return false }
    }
    private func removeReplacedCues(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        show.cues.removeAll { ids.contains($0.id) }
        if let selectedCue, ids.contains(selectedCue) { self.selectedCue = nil }
        if let lastFired, ids.contains(lastFired) { self.lastFired = nil }
        collapsedCueSections.formIntersection(Set(cueListSections.map(\.id)))
    }
    private func enqueue(_ cue: Cue, at timestamp: TimeInterval) {
        guard !manualTakeoverActive else { return }
        if dryRun || simulation {
            lastFired = cue.id
            log("DRY RUN · \(cue.label) → slide \(cue.target.slideIndex + 1)")
            return
        }
        guard connected, let client else { stop("ProPresenter is not connected."); return }
        let following = engine.mode == .follow
        if following { pending = [(cue, timestamp)] }
        else {
            guard pending.count < 32 else { stop("Too many pending slide commands. Check cue spacing and the ProPresenter connection."); return }
            pending.append((cue, timestamp))
        }
        guard outputTask == nil else { return }
        let token = transportID
        outputTask = Task { [weak self] in
            guard let self else { return }
            while !self.pending.isEmpty, !Task.isCancelled, token == self.transportID {
                let (next, capturedAt) = self.pending.removeFirst()
                guard following || pc_host_seconds() - capturedAt < 0.15 else {
                    self.stop("A slide command fell behind by more than 150 ms. Re-arm after checking ProPresenter."); return
                }
                do {
                    if self.engine.mode == .record, self.recordSource.includesProPresenter,
                       self.lastPosition?.presentation_id.uuid != next.target.presentationID || self.lastPosition?.index != next.target.slideIndex {
                        self.recordingEchoes.sent(next.target, at: pc_host_seconds())
                    }
                    let permission: (@Sendable () async -> Bool)?
                    if following { permission = { [weak self] in await self?.canSendFollowCue(next, token: token) ?? false } }
                    else { permission = nil }
                    let sent = try await client.trigger(next.target,
                        preparationLimit: following ? .infinity : max(0, 0.15 - (pc_host_seconds() - capturedAt)),
                        timeout: following ? 2 : 0.4, shouldSend: permission)
                    guard !Task.isCancelled, token == self.transportID else { return }
                    guard sent else {
                        self.log("Skipped superseded cue · \(next.label). Follow continues at the current timecode.")
                        if self.pending.isEmpty { self.engine.requestChase() }
                        continue
                    }
                    self.lastFired = next.id
                    self.log("SENT · \(next.label) → slide \(next.target.slideIndex + 1)")
                } catch {
                    guard !Task.isCancelled, token == self.transportID else { return }
                    self.stop("Slide command failed. No retry was sent; verify the active slide before re-arming.")
                    self.fail(error); return
                }
            }
            if token == self.transportID { self.outputTask = nil }
        }
    }
    private func canSendFollowCue(_ cue: Cue, token: UUID) -> Bool {
        checkTimecodeFreshness()
        guard token == transportID, !manualTakeoverActive, engine.mode == .follow,
              let frame = followPosition else { return false }
        return show.cueAtOrBefore(frame: frame)?.id == cue.id
    }

    func changed() {
        dirty = true
        saveTask?.cancel()
        let snapshot = show, destination = recoveryURL
        saveTask = Task {
            do {
                try await Task.sleep(nanoseconds: 200_000_000)
                try snapshot.save(to: destination)
                persistenceError = false
            } catch is CancellationError { }
            catch { persistenceError = true; stop("Autosave failed. Save a copy before continuing."); fail(error) }
        }
    }
    func save(as saveAs: Bool = false) {
        var destination = showURL
        if saveAs || destination == nil {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.init(filenameExtension: "procue") ?? .json]
            panel.nameFieldStringValue = "\(show.name).procue"
            guard panel.runModal() == .OK else { return }
            destination = panel.url
        }
        guard let destination else { return }
        do { try show.save(to: destination); showURL = destination; dirty = false; persistenceError = false; log("Saved \(destination.lastPathComponent).") }
        catch { fail(error) }
    }
    private func confirmReplacement() -> Bool {
        guard dirty else { return true }
        let alert = NSAlert()
        alert.messageText = "Save this show before replacing it?"
        alert.informativeText = "Your recorded cues have changes that are not saved to a named show file."
        alert.addButton(withTitle: "Save"); alert.addButton(withTitle: "Cancel"); alert.addButton(withTitle: "Discard Changes")
        switch alert.runModal() {
        case .alertFirstButtonReturn: save(); return !dirty
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }
    func newShow() {
        guard canEditShow else { return }
        guard confirmReplacement() else { return }
        clearShowHistory(); shiftingSong = nil
        stopInput(); simulation = false; presentation = nil; currentSlideIndex = nil; selectionReady = false
        show = CueShow(); showURL = nil; selectedCue = nil; selectedSongID = nil; pendingSongDeletion = nil; playbackFrame = nil; collapsedCueSections.removeAll(); resetInternalPosition(); changed()
    }
    func openShow() {
        guard canEditShow else { return }
        guard confirmReplacement() else { return }
        let panel = NSOpenPanel(); panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.init(filenameExtension: "procue") ?? .json, .json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openShow(url)
    }
    func openShow(_ url: URL) {
        guard canEditShow else { return }
        do {
            let loaded = try CueShow.load(from: url)
            clearShowHistory(); shiftingSong = nil
            stopInput(); simulation = false; presentation = nil; currentSlideIndex = nil; selectionReady = false
            show = loaded; showURL = url; selectedCue = nil; selectedSongID = nil; pendingSongDeletion = nil; playbackFrame = nil; collapsedCueSections.removeAll(); resetInternalPosition(); changed(); dirty = false
            status = "Loaded \(show.name). Start your timecode source to rehearse."
        } catch { fail(error) }
    }
    func deleteSelected() {
        guard canDeleteSelection else { return }
        if selectedSongID != nil { requestSongDeletion(); return }
        guard canEditShow, let selectedCue else { return }
        performShowEdit("Delete Cue") {
            show.cues.removeAll { $0.id == selectedCue }; self.selectedCue = nil
        }
    }
    func updateCue(_ updated: Cue) {
        guard canEditShow, let index = show.cues.firstIndex(where: { $0.id == updated.id }) else { return }
        var candidate = show; candidate.cues[index] = updated
        do { try candidate.validate(); performShowEdit("Edit Cue") { show = candidate } } catch { fail(error) }
    }
    private func resetInternalPosition() {
        internalClock.locate(frame: 0, rate: show.rate)
        internalStartText = Timecode(frameNumber: 0, rate: show.rate).description
        if timecodeSource == .internalClock { displayInternalPosition(now: pc_host_seconds()) }
    }
    func changeRate(_ rate: FrameRate) {
        guard canChangeRate else { return }
        clearShowHistory()
        show.rate = rate; engine.reset(); locked = false; clockText = "--:--:--:--"; currentFrame = nil; changed()
        internalClock.locate(frame: 0, rate: rate)
        internalStartText = Timecode(frameNumber: 0, rate: rate).description
        if timecodeSource == .internalClock { displayInternalPosition(now: pc_host_seconds()) }
    }
    func loadDemo() {
        guard canEditShow else { return }
        guard confirmReplacement() else { return }
        clearShowHistory(); shiftingSong = nil
        stopInput(); simulation = true; dryRun = true; recordSource = .both; currentSlideIndex = nil; selectionReady = true
        let uuid = "773A1322-AF64-4A04-B471-71DA0D553489"
        let titles = ["Christmas at CrossPointe", "O come, all ye faithful", "Joyful and triumphant", "O come, let us adore Him"]
        let data: [String: Any] = ["id": ["uuid": uuid, "name": "Christmas rehearsal"], "groups": [["name": "Demo", "slides": titles.map { ["text": $0, "label": "", "enabled": true] as [String: Any] }]]]
        presentation = try? JSONDecoder().decode(Presentation.self, from: JSONSerialization.data(withJSONObject: data))
        show = CueShow(name: "Christmas rehearsal", cues: titles.enumerated().map { index, title in
            Cue(label: title, frame: 108_000 + index * 90, target: SlideTarget(presentationID: uuid, presentationName: "Christmas rehearsal", slideIndex: index))
        })
        showURL = nil; selectedCue = nil; selectedSongID = nil; pendingSongDeletion = nil; simulationBase = 107_700; changed()
        status = "Rehearsal mode: simulated timecode; all output is dry run. Start the clock, then Follow."
    }
    func toggleSimulation() {
        guard simulation else { return }
        if simulatedRunning { simulationBase = engine.currentFrame ?? simulationBase; clearRecordingSignal(); suspendTimecode("Rehearsal clock paused."); simulatedRunning = false; locked = false }
        else { simulationStart = pc_host_seconds(); lastSimFrame = nil; simulatedRunning = true }
    }
    func rewindSimulation() {
        stop("Rehearsal clock reset. Start the clock, then arm again.")
        engine.reset(); simulationBase = 107_700; simulationStart = pc_host_seconds(); lastSimFrame = nil
        locked = false; currentFrame = simulationBase
        clockText = Timecode(frameNumber: simulationBase, rate: show.rate).description
    }
    func exitDemo() {
        stopInput(); simulation = false; presentation = nil; currentSlideIndex = nil; selectionReady = false; status = "Rehearsal ended. Open your show and select an LTC input."
    }
    func setDryRun(_ enabled: Bool) {
        guard canChangeOutputMode else { return }
        stop(enabled ? "Dry run enabled. No slide commands will be sent." : "Live output enabled. ProCue will send slide commands.")
        dryRun = enabled
    }
    func shutdown() {
        stopInput(); disconnect(); timer?.invalidate(); saveTask?.cancel()
        ltcEvents.flush()
        do { try show.save(to: recoveryURL) } catch { NSLog("ProCue recovery save failed: %@", error.localizedDescription) }
        pc_input_destroy(audio)
    }
}

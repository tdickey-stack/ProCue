import AppKit
import SwiftUI
import ProCueCore

final class ProCueDelegate: NSObject, NSApplicationDelegate {
    var model: AppModel?
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        if model.isArmed {
            let alert = NSAlert(); alert.messageText = "Stop ProCue and quit?"
            alert.informativeText = "Recording or playback is armed. Quitting stops cue execution."
            alert.addButton(withTitle: "Stop and Quit"); alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        }
        model.shutdown(); return .terminateNow
    }
}

@main struct ProCueApp: App {
    @StateObject private var model = AppModel()
    @NSApplicationDelegateAdaptor(ProCueDelegate.self) private var delegate
    var body: some Scene {
        WindowGroup(Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "ProCue") {
            ContentView(model: model)
                .preferredColorScheme(.dark)
                .onAppear { delegate.model = model }
                .task(id: model.automaticUpdateChecks) {
                    if model.automaticUpdateChecks { await model.updater.monitorForUpdates() }
                }
        }
        .defaultSize(width: model.layout.initialSize.width, height: model.layout.initialSize.height)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .undoRedo) {
                Button(model.editingText ? "Undo" : model.undoTitle, action: model.undoCommand)
                    .keyboardShortcut("z").disabled(model.editingText ? !model.textCanUndo : !model.canUndoShowEdit)
                Button(model.editingText ? "Redo" : model.redoTitle, action: model.redoCommand)
                    .keyboardShortcut("z", modifiers: [.command, .shift]).disabled(model.editingText ? !model.textCanRedo : !model.canRedoShowEdit)
            }
            CommandGroup(after: .appInfo) {
                UpdateMenu(model: model, updater: model.updater)
                Divider()
            }
            CommandGroup(replacing: .newItem) {
                Button("New Show") { model.newShow() }.keyboardShortcut("n").disabled(!model.canEditShow)
                Button("Open Show…") { model.openShow() }.keyboardShortcut("o").disabled(!model.canEditShow)
                Divider()
                Button("Save Show") { model.save() }.keyboardShortcut("s")
                Button("Save Show As…") { model.save(as: true) }.keyboardShortcut("s", modifiers: [.command, .shift])
                Divider()
                Button("Add Manual Cue…") { model.showingManualCue = true }.keyboardShortcut("a", modifiers: [.command, .shift]).disabled(!model.canEditShow)
                Button("Edit Selected Cue…") { model.beginEditingCue() }.keyboardShortcut("e").disabled(model.selectedCue == nil || !model.canEditShow)
                Button("Shift Song Timecode…") { model.beginShiftingSong() }.disabled(!model.canShiftSong)
            }
            CommandMenu("Display") {
                Button("Edit Mode") { model.layout = .workspace }.keyboardShortcut("1")
                Button("Show Mode") { model.layout = .expanded }.keyboardShortcut("2")
                Button("Timeline Mode") { model.layout = .timeline }.keyboardShortcut("3")
                Toggle("Compact Show", isOn: Binding(get: { model.layout == .compact }, set: { model.layout = $0 ? .compact : .expanded }))
                Toggle("Compact Cue List", isOn: $model.compactCueListVisible)
                Toggle("Show Slide Controls", isOn: $model.slideControlsVisible)
                Toggle("Show Settings", isOn: $model.settingsVisible)
                Toggle("Lock Show", isOn: Binding(get: { model.showLocked }, set: model.setShowLocked))
                Toggle("Auto Follow Cue List", isOn: $model.autoFollowCueList)
                Menu("Cue List Order") { CueListSortOptions(model: model) }
                Divider()
                Toggle("Always on Top", isOn: $model.alwaysOnTop)
            }
            CommandMenu("Transport") {
                Button("Previous Slide") { model.previousSlideAction() }.keyboardShortcut(.leftArrow, modifiers: [.command]).disabled(!model.canNavigateSlides || model.previousSlide == nil)
                Button("Next Slide") { model.nextSlideAction() }.keyboardShortcut(.rightArrow, modifiers: [.command]).disabled(!model.canNavigateSlides || model.nextSlide == nil)
                Divider()
                Button(model.recordButtonTitle) { model.requestRecording() }.keyboardShortcut("r", modifiers: [.command, .shift]).disabled(!model.canToggleRecording)
                Picker("Recording Mode", selection: Binding(get: { model.selectedRecordingMode }, set: model.setRecordingMode)) {
                    ForEach(RecordingTakeKind.allCases) { Text($0.menuTitle).tag($0) }
                }.disabled(!model.canSelectRecordingMode)
                Button("Follow Timecode") { model.arm(.follow) }.keyboardShortcut("p", modifiers: [.command, .shift]).disabled(!model.canFollow || model.isArmed)
                Button(model.clockRunning ? "Pause Internal Clock" : "Start Internal Clock") { model.toggleClock() }.keyboardShortcut("t", modifiers: [.command, .shift]).disabled(!model.usesInternalClock || model.operationBlocked)
                Button("Reset Internal Clock") { model.resetClock() }.disabled(!model.usesInternalClock || model.operationBlocked)
                Button("Manual Takeover") { model.manualTakeover() }.keyboardShortcut(.escape, modifiers: [.command, .shift])
                Button("Enable ProCue") { model.enableAutomation() }.disabled(!model.manualTakeoverActive)
                Button("Stop All Cues") { model.stop() }.keyboardShortcut(.escape, modifiers: [])
            }
            CommandGroup(replacing: .help) {
                Button("Startup Setup…") { model.showingSetup = true }
                Button("Copy Playback Diagnostics") { model.copyPlaybackDiagnostics() }
                Button("Open Rehearsal Demo") { model.loadDemo() }.disabled(!model.canEditShow)
                Button("ProCue Setup Guide") {
                    if let url = Bundle.main.url(forResource: "Operator Guide", withExtension: "html") { NSWorkspace.shared.open(url) }
                }
            }
        }
    }
}

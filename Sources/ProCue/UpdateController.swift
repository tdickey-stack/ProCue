import AppKit
import Combine
import Sparkle

/// Sparkle owns download progress, signature validation, installation and relaunch UI.
/// ProCue permits only explicit checks while the operator's transport is stopped.
@MainActor final class UpdateController: NSObject, ObservableObject, SPUUpdaterDelegate {
    @Published private(set) var canCheckForUpdates = false
    private weak var model: AppModel?
    private var controller: SPUStandardUpdaterController!
    private var observations = Set<AnyCancellable>()

    init(model: AppModel) {
        self.model = model
        super.init()
        // Local experiments must never install or advertise a public release.
        guard Bundle.main.object(forInfoDictionaryKey: "ProCueLocalPreview") as? Bool != true else { return }
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
        controller.updater.publisher(for: \.canCheckForUpdates)
            .sink { [weak self] value in self?.canCheckForUpdates = value }.store(in: &observations)
        controller.updater.publisher(for: \.sessionInProgress)
            .sink { [weak self] value in self?.model?.updateInProgress = value }.store(in: &observations)
        controller.startUpdater()
    }

    func checkForUpdates() {
        guard canCheckForUpdates, let model else { return }
        guard model.updateTransportIsStopped else {
            model.errorMessage = "Stop recording/playback and pause the internal clock or stop LTC input before checking for updates."
            return
        }
        do {
            try model.saveRecoveryForUpdate()
            // Synchronous exclusion also covers the interval before Sparkle's KVO update.
            model.updateInProgress = true
            controller.checkForUpdates(nil)
        } catch { model.fail(error) }
    }

    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        guard updateCheck == .updates, let model, model.updateTransportIsStopped else {
            throw NSError(domain: "tv.crosspointe.ProCue.Updates", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "ProCue updates are checked manually while timecode and cue playback are stopped."])
        }
        try model.saveRecoveryForUpdate()
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        model?.updateInProgress = false
    }

    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        // applicationShouldTerminate also saves; keep the current show safe before relaunch.
        do { try model?.saveRecoveryForUpdate() }
        catch { model?.fail(error) }
    }
}

import SwiftUI

struct CheckForUpdatesButton: View {
    @ObservedObject var model: AppModel
    @ObservedObject var updater: UpdateController
    var title = "Check for Updates…"
    var body: some View {
        Button(title, action: updater.checkForUpdates)
            .disabled(!updater.canCheckForUpdates || !model.updateTransportIsStopped || model.updateInProgress)
            .help("Stop timecode and cues before updating ProCue")
    }
}

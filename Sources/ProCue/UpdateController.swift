import Combine
import Sparkle
import SwiftUI

/// The signed feed is the only source of version information. A failed check
/// leaves the last confirmed notice alone and retries sooner than a good check.
struct UpdateNotice {
    private(set) var version: String?
    private var nextCheck = Date.distantPast

    mutating func beginIfDue(at now: Date) -> Bool {
        guard now >= nextCheck else { return false }
        nextCheck = now.addingTimeInterval(15 * 60)
        return true
    }

    mutating func received(version: String?, at now: Date = Date()) {
        self.version = version
        nextCheck = now.addingTimeInterval(6 * 60 * 60)
    }
}

@MainActor final class UpdateController: NSObject, ObservableObject, SPUUpdaterDelegate {
    @Published private(set) var canCheckForUpdates = false
    @Published private var notice = UpdateNotice()
    private weak var model: AppModel?
    private var controller: SPUStandardUpdaterController?
    private var observations = Set<AnyCancellable>()

    init(model: AppModel) {
        self.model = model
        super.init()
        // Local experiments must never install or advertise a public release.
        guard Bundle.main.object(forInfoDictionaryKey: "ProCueLocalPreview") as? Bool != true,
              Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
        self.controller = controller
        controller.updater.publisher(for: \.canCheckForUpdates)
            .sink { [weak self] value in self?.canCheckForUpdates = value }.store(in: &observations)
        controller.startUpdater()
    }

    var availableVersion: String? { model?.automaticUpdateChecks == true ? notice.version : nil }
    var canReview: Bool {
        guard let model else { return false }
        return canCheckForUpdates && model.updateTransportIsStopped && !model.updateInProgress
    }

    /// A Sparkle information check has no UI, download or installation step.
    /// Never map sessionInProgress to the transport lock: it includes probes.
    func monitorForUpdates() async {
        guard let updater = controller?.updater else { return }
        while !Task.isCancelled {
            if model?.canProbeForUpdates == true, canCheckForUpdates, !updater.sessionInProgress,
               notice.beginIfDue(at: Date()) {
                updater.checkForUpdateInformation()
            }
            // Revisit deferred checks while idle without polling on the LTC timer.
            do { try await Task.sleep(nanoseconds: 60_000_000_000) }
            catch { return }
        }
    }

    func checkForUpdates() {
        guard let controller, canCheckForUpdates, let model, !model.updateInProgress,
              !controller.updater.sessionInProgress else { return }
        guard model.updateTransportIsStopped else {
            model.errorMessage = "Stop recording/playback and pause the internal clock or stop LTC input before checking for updates."
            return
        }
        do {
            try model.saveRecoveryForUpdate()
            model.showingSetup = false
            model.updateInProgress = true
            controller.checkForUpdates(nil)
        } catch { model.fail(error) }
    }

    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        if updateCheck == .updateInformation, model?.canProbeForUpdates == true { return }
        guard updateCheck == .updates, let model, model.updateInProgress, model.updateTransportIsStopped else {
            throw NSError(domain: "tv.crosspointe.ProCue.Updates", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Stop timecode and cue playback before updating ProCue."])
        }
        try model.saveRecoveryForUpdate()
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        notice.received(version: item.displayVersionString)
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        notice.received(version: nil)
    }

    func updater(_ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice,
                 forUpdate item: SUAppcastItem, state: SPUUserUpdateState) {
        if choice == .skip { notice.received(version: nil) }
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        if updateCheck == .updates { model?.updateInProgress = false }
    }

    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        do { try model?.saveRecoveryForUpdate() }
        catch { model?.fail(error) }
    }
}

struct UpdateMenu: View {
    @ObservedObject var model: AppModel
    @ObservedObject var updater: UpdateController
    var body: some View {
        Button(updater.availableVersion.map { "Update to ProCue \($0)…" } ?? "Check for Updates…",
               action: updater.checkForUpdates)
            .disabled(!updater.canReview)
        Toggle("Automatically Check for Updates", isOn: $model.automaticUpdateChecks)
    }
}

struct CheckForUpdatesButton: View {
    @ObservedObject var model: AppModel
    @ObservedObject var updater: UpdateController
    var onlyWhenAvailable = false

    var body: some View {
        if let version = updater.availableVersion {
            Button(action: updater.checkForUpdates) {
                Label("Update \(version)", systemImage: "arrow.down.circle.fill")
                    .font(.system(size: 11, weight: .semibold)).lineLimit(1)
                    .foregroundStyle(.black)
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    // System tints disappear when ProPresenter has focus.
                    .background(Color(red: 0.32, green: 0.88, blue: 0.72), in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .disabled(!updater.canReview)
            .opacity(updater.canReview ? 1 : 0.65)
            .accessibilityLabel("ProCue \(version) available. Review update")
            .help(model.updateTransportIsStopped ? "Review ProCue \(version) and release notes" : "Stop timecode and cues before updating ProCue")
        } else if !onlyWhenAvailable {
            Button("Updates", action: updater.checkForUpdates)
                .disabled(!updater.canReview)
                .help(model.updateTransportIsStopped ? "Check for Updates…" : "Stop timecode and cues before updating ProCue")
        }
    }
}

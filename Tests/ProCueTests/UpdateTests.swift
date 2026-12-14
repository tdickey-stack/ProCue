import Foundation
import Sparkle
import Testing
@testable import ProCue

struct UpdateNoticeTests {
    @Test func pollsAtLaunchThenEverySixHoursAndClearsAfterNoUpdateOrSkip() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var notice = UpdateNotice()
        #expect(notice.version == nil)
        expectTrue(notice.beginIfDue(at: now))
        expectFalse(notice.beginIfDue(at: now))
        notice.received(version: "0.8.4", at: now)
        #expect(notice.version == "0.8.4")
        expectFalse(notice.beginIfDue(at: now.addingTimeInterval(21_599)))
        expectTrue(notice.beginIfDue(at: now.addingTimeInterval(21_600)))
        notice.received(version: nil, at: now.addingTimeInterval(21_601))
        #expect(notice.version == nil)
        expectFalse(notice.beginIfDue(at: now.addingTimeInterval(21_602)))
    }

    @Test func offlineRetryDoesNotForgetAKnownUpdate() {
        var notice = UpdateNotice()
        let now = Date()
        notice.received(version: "0.9.0", at: now)
        let due = now.addingTimeInterval(21_600)
        expectTrue(notice.beginIfDue(at: due))
        // A network failure produces no validated version result.
        expectFalse(notice.beginIfDue(at: due.addingTimeInterval(899)))
        expectTrue(notice.beginIfDue(at: due.addingTimeInterval(900)))
        #expect(notice.version == "0.9.0")
    }
}

@MainActor struct UpdateTransportTests {
    @Test func optOutPersistsWithoutDisablingManualUpdates() throws {
        let suite = "ProCue.UpdateTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
        let first = AppModel(recoveryDirectory: directory, preferences: defaults)
        #expect(first.automaticUpdateChecks && first.canProbeForUpdates)
        first.automaticUpdateChecks = false
        first.shutdown()
        let reopened = AppModel(recoveryDirectory: directory, preferences: defaults)
        defer { reopened.shutdown() }
        #expect(!reopened.automaticUpdateChecks && !reopened.canProbeForUpdates)
        #expect(reopened.updateTransportIsStopped)
        reopened.automaticUpdateChecks = true
        #expect(reopened.canProbeForUpdates)
    }

    @Test func silentCheckNeverLocksTheTransportOrSavesRecovery() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaults = try #require(UserDefaults(suiteName: directory.lastPathComponent))
        let model = AppModel(recoveryDirectory: directory, preferences: defaults)
        defer {
            model.shutdown()
            defaults.removePersistentDomain(forName: directory.lastPathComponent)
            try? FileManager.default.removeItem(at: directory)
        }
        // Exercise the actual delegate gates without starting Sparkle or going online.
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: model.updater, userDriverDelegate: nil)
        let updater = controller.updater
        let delegate = model.updater
        try delegate.updater(updater, mayPerform: .updateInformation)
        #expect(!model.updateInProgress && !model.operationBlocked)
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("Recovery.procue").path))
        #expect(throws: Error.self) { try delegate.updater(updater, mayPerform: .updatesInBackground) }
        model.loadDemo()
        model.arm(.follow)
        #expect(model.isArmed && !model.canProbeForUpdates)
        delegate.updater(updater, didFinishUpdateCycleFor: .updateInformation, error: URLError(.notConnectedToInternet))
        #expect(model.isArmed && !model.operationBlocked && model.errorMessage == nil)
        #expect(throws: Error.self) { try delegate.updater(updater, mayPerform: .updateInformation) }
        model.stop()
        model.toggleSimulation()
        #expect(model.clockRunning && !model.canProbeForUpdates)
        model.toggleSimulation()
        model.mode = .record
        #expect(!model.canProbeForUpdates)
        model.mode = .idle
        model.inputRunning = true
        #expect(!model.canProbeForUpdates)
        model.inputRunning = false
        model.busy = true
        #expect(!model.canProbeForUpdates)
        model.busy = false
        #expect(model.canProbeForUpdates)
        model.updateInProgress = true
        #expect(!model.canProbeForUpdates && model.operationBlocked)
        try delegate.updater(updater, mayPerform: .updates)
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("Recovery.procue").path))
        delegate.updater(updater, didFinishUpdateCycleFor: .updateInformation, error: nil)
        #expect(model.updateInProgress)
        delegate.updater(updater, didFinishUpdateCycleFor: .updates, error: nil)
        #expect(model.canProbeForUpdates && !model.operationBlocked)
    }
}

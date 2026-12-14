import AppKit
import Testing
@testable import ProCue
@testable import ProCueCore

struct WindowPreferenceTests {
    @Test func layoutsKeepSeparateFramesAcrossNewPreferenceInstances() throws {
        let suite = "ProCue.WindowTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = WindowPreferences(defaults: defaults)
        #expect(store.layout == .workspace && store.settingsVisible && store.slideControlsVisible)
        let compact = NSRect(x: 965, y: 625, width: 370, height: 260)
        let drawer = NSRect(x: 965, y: 445, width: 370, height: 440)
        let edit = NSRect(x: 0, y: 30, width: 1320, height: 920)
        store.save(compact, for: .compact)
        store.save(drawer, for: .compact, showingCues: true)
        store.save(edit, for: .workspace)
        store.layout = .compact
        store.settingsVisible = false
        store.slideControlsVisible = false
        store.compactCueListVisible = true
        let reopened = WindowPreferences(defaults: try #require(UserDefaults(suiteName: suite)))
        #expect(reopened.layout == .compact && !reopened.settingsVisible && !reopened.slideControlsVisible)
        #expect(reopened.frame(for: .compact) == compact)
        #expect(reopened.compactCueListVisible && reopened.frame(for: .compact, showingCues: true) == drawer)
        #expect(reopened.frame(for: .workspace) == edit)
        #expect(reopened.frame(for: .expanded) == nil)
        defaults.set("Obsolete layout", forKey: "displayLayout")
        defaults.set([1, 2, -300, 0], forKey: "windowFrame.Compact Show")
        #expect(reopened.layout == .workspace && reopened.frame(for: .compact) == nil)
    }

    @Test func restoresOnTheOriginalScreenAndRecoversFromDisconnectedDisplays() {
        let primary = NSRect(x: 0, y: 40, width: 1440, height: 835)
        let secondary = NSRect(x: -1920, y: 40, width: 1920, height: 1015)
        let original = NSRect(x: -800, y: 500, width: 400, height: 278)
        let minimum = NSSize(width: 360, height: 258)
        #expect(WindowPreferences.fitted(original, minimum: minimum, screens: [primary, secondary]) == original)
        let moved = WindowPreferences.fitted(original, minimum: minimum, screens: [primary])
        #expect(primary.contains(moved) && moved.size == original.size)
        let tiny = WindowPreferences.fitted(NSRect(x: 1400, y: 850, width: 100, height: 100), minimum: minimum, screens: [primary])
        #expect(tiny.size == minimum && primary.contains(tiny))
        let oversized = WindowPreferences.fitted(NSRect(x: 0, y: 0, width: 3000, height: 2000), minimum: minimum, screens: [primary])
        #expect(oversized == primary)
        let smallScreen = NSRect(x: 0, y: 20, width: 1000, height: 700)
        let edit = WindowPreferences.fitted(original, minimum: NSSize(width: 1140, height: 828), screens: [smallScreen])
        #expect(edit.maxY == smallScreen.maxY) // Even a too-small display must keep the title bar reachable.
    }
}

@MainActor struct StartupModelTests {
    @Test func reopeningRestoresViewButRequiresDeliberateSessionSetup() throws {
        let suite = "ProCue.StartupTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
        let first = AppModel(recoveryDirectory: directory, preferences: defaults)
        defaults.set("Punch In", forKey: "recordingMode") // Ignore a mode saved by an older build.
        #expect(first.selectedRecordingMode == .addCues)
        first.setRecordingMode(.replaceSlides)
        #expect(first.selectedRecordingMode == .replaceSlides)
        first.layout = .compact; first.settingsVisible = false
        first.compactCueListVisible = true
        first.slideControlsVisible = false
        first.shutdown()
        let reopened = AppModel(recoveryDirectory: directory, preferences: defaults)
        defer { reopened.shutdown() }
        #expect(reopened.layout == .compact && !reopened.settingsVisible && !reopened.slideControlsVisible)
        #expect(reopened.compactCueListVisible)
        #expect(reopened.selectedRecordingMode == .addCues)
        #expect(!reopened.isArmed && !reopened.inputRunning && !reopened.connected && reopened.dryRun)
        #expect(reopened.setupStepsReady == 0)
        reopened.presentStartupSetup()
        #expect(reopened.showingSetup)
        reopened.showingSetup = false
        reopened.presentStartupSetup()
        #expect(!reopened.showingSetup) // Do not repeatedly interrupt after dismissal.
        reopened.connected = true
        reopened.inputRunning = true
        #expect(reopened.setupStepsReady == 2 && !reopened.locked) // Ready to arm before LTC arrives.
        reopened.inputRunning = false
        #expect(reopened.setupStepsReady == 1)
        reopened.changeTimecodeSource(.internalClock)
        #expect(reopened.setupStepsReady == 2 && !reopened.clockRunning && !reopened.isArmed)
        reopened.connected = false
        #expect(reopened.setupStepsReady == 1)
    }
}

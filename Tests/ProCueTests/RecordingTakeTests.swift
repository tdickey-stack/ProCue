import Foundation
import Testing
@testable import ProCue
@testable import ProCueCore

struct PunchWindowTests {
    @Test func punchKeepsOutsideCuesAndDoesNotEraseGapsOrUnrecordedSegments() throws {
        let presentation = try JSONDecoder().decode(Presentation.self, from: Data(#"{"id":{"uuid":"773A1322-AF64-4A04-B471-71DA0D553489","name":"Song"},"groups":[{"name":"Intro","slides":[{"text":"Start","label":"","enabled":true}]}]}"#.utf8))
        let target = try presentation.target(at: 0)
        let cues = [50, 100, 110, 150, 180, 200, 230, 300].map { Cue(label: "\($0)", frame: $0, target: target) }
        let request = RecordingTakeSnapshot(presentation: presentation, show: CueShow(cues: cues))
        var punch = try RecordingTakeSession(request: request, kind: .punchIn)
        let first = UUID()
        try punch.advance(frame: 120, firstVerifiedFrame: 100, segmentID: first)
        #expect(punch.removalIDs().isEmpty) // Arming and running without a click is harmless.
        #expect(punch.removalIDs(includingNewCapture: true) == Set(cues.filter { [100, 110].contains($0.frame) }.map(\.id)))
        punch.markCapture()
        try punch.advance(frame: 160, firstVerifiedFrame: 100, segmentID: first)
        #expect(punch.removalIDs() == Set(cues.filter { [100, 110, 150].contains($0.frame) }.map(\.id)))
        let resumed = UUID()
        try punch.advance(frame: 220, firstVerifiedFrame: 200, segmentID: resumed)
        #expect(punch.removalIDs().isEmpty)
        punch.markCapture()
        #expect(punch.removalIDs() == [cues.first { $0.frame == 200 }!.id]) // No sweep through the lost 160–200 interval.
        punch.pauseForOverlap()
        try punch.advance(frame: 280, firstVerifiedFrame: 200, segmentID: resumed)
        #expect(punch.removalIDs().isEmpty)
        punch.markCapture()
        #expect(punch.removalIDs().isEmpty) // The paused 220–280 interval is also preserved.
        #expect(throws: (any Error).self) { try punch.advance(frame: 100, firstVerifiedFrame: 100, segmentID: UUID()) }
    }
}

extension RecordingWorkflowTests {
    @Test func directPunchToggleKeepsClockRunningAcrossSeparateUndoablePunches() async throws {
        let port = try #require(ProcessInfo.processInfo.environment["PROCUE_TEST_RECORDING_PORT"].flatMap(Int.init))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let preferences = try #require(UserDefaults(suiteName: directory.lastPathComponent))
        defer { preferences.removePersistentDomain(forName: directory.lastPathComponent) }
        let model = AppModel(recoveryDirectory: directory, preferences: preferences); let fixture = ProPresenterClient(port: port)
        defer { model.shutdown(); fixture.close(); try? FileManager.default.removeItem(at: directory) }
        _ = try await fixture.request("/fixture/reset")
        model.port = String(port); model.connect()
        try await waitFor { model.selectionReady && model.streamReady }
        let presentation = try #require(model.presentation), target = try presentation.target(at: 0)
        let original = CueShow(cues: [0, 14, 30, 65, 90].map { Cue(label: "Old \($0)", frame: $0, target: target) })
        model.show = original; model.changeTimecodeSource(.internalClock); model.setRecordingMode(.punchIn)
        model.toggleClock(); try await waitFor { model.locked }
        model.requestRecording(); try await waitFor { model.mode == .record }
        #expect(model.recordButtonTitle == "Punch Out" && model.canToggleRecording && !model.canSelectRecordingMode)
        model.setRecordingMode(.newTake); #expect(model.selectedRecordingMode == .punchIn)
        try await fixture.trigger(presentation.target(at: 1)); try await waitFor { model.recordingReceipt?.count == 1 }
        try await waitFor { (model.currentFrame ?? 0) >= 20 }
        model.requestRecording()
        #expect(model.mode == .idle && model.clockRunning && model.recordButtonTitle == "Punch In")
        let firstPunch = model.show
        try await waitFor { (model.currentFrame ?? 0) >= 45 }
        model.requestRecording(); try await waitFor { model.mode == .record }
        try await fixture.trigger(presentation.target(at: 2)); try await waitFor { model.recordingReceipt?.count == 1 }
        try await waitFor { (model.currentFrame ?? 0) >= 70 }
        model.requestRecording()
        #expect(model.mode == .idle && model.clockRunning && model.locked)
        #expect(model.show.cues.filter { $0.label.hasPrefix("Old") }.map(\.frame) == [0, 30, 90])
        #expect(model.editHistory.undoEntries.count == 2)
        model.undoShowEdit(); #expect(model.show == firstPunch)
        model.undoShowEdit(); #expect(model.show == original)
    }

    @Test func punchReplacesOnlyRecordedSectionAndUndoesAsOneEdit() async throws {
        let port = try #require(ProcessInfo.processInfo.environment["PROCUE_TEST_RECORDING_PORT"].flatMap(Int.init))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let preferences = try #require(UserDefaults(suiteName: directory.lastPathComponent))
        defer { preferences.removePersistentDomain(forName: directory.lastPathComponent) }
        let model = AppModel(recoveryDirectory: directory, preferences: preferences); let fixture = ProPresenterClient(port: port)
        defer { model.shutdown(); fixture.close(); try? FileManager.default.removeItem(at: directory) }
        _ = try await fixture.request("/fixture/reset")
        model.port = String(port); model.connect()
        try await waitFor { model.selectionReady && model.streamReady }
        let presentation = try #require(model.presentation)
        let target = try presentation.target(at: 0)
        let original = CueShow(cues: [90, 105, 114, 125, 180].map { Cue(label: "Old \($0)", frame: $0, target: target) })
        model.show = original; model.changeTimecodeSource(.internalClock)
        model.internalStartText = "00:00:03:10"; model.locateInternalClock()
        model.setRecordingMode(.punchIn); model.requestRecording()
        try await waitFor { model.mode == .record }
        #expect(model.show == original && model.waitingForTimecode)
        model.toggleClock(); try await waitFor { model.locked }
        #expect(model.show == original && model.recordingReceipt == nil) // No automatic slide 1 in the middle of a song.
        try await fixture.trigger(presentation.target(at: 1))
        try await waitFor { model.recordingReceipt?.count == 1 }
        try await waitFor { (model.currentFrame ?? 0) >= 130 }
        model.toggleClock(); model.stop()
        let result = model.show
        #expect(result.cues.filter { $0.label.hasPrefix("Old") }.map(\.frame) == [90, 180])
        #expect(result.cues.filter { !$0.label.hasPrefix("Old") }.map(\.target.slideIndex) == [1])
        #expect(model.undoTitle == "Undo Punch In" && model.editHistory.undoEntries.count == 1)
        model.undoShowEdit(); #expect(model.show == original)
        model.redoShowEdit(); #expect(model.show == result)
    }

    @Test func newTakeWaitsForFirstCaptureAndPreservesOtherSongs() async throws {
        let port = try #require(ProcessInfo.processInfo.environment["PROCUE_TEST_RECORDING_PORT"].flatMap(Int.init))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let preferences = try #require(UserDefaults(suiteName: directory.lastPathComponent))
        defer { preferences.removePersistentDomain(forName: directory.lastPathComponent) }
        let model = AppModel(recoveryDirectory: directory, preferences: preferences); let fixture = ProPresenterClient(port: port)
        defer { model.shutdown(); fixture.close(); try? FileManager.default.removeItem(at: directory) }
        _ = try await fixture.request("/fixture/reset")
        model.port = String(port); model.connect()
        try await waitFor { model.selectionReady && model.streamReady }
        let presentation = try #require(model.presentation)
        let target = try presentation.target(at: 0)
        let other = Cue(label: "Other song", frame: 1800, target: SlideTarget(presentationID: "11111111-1111-4111-8111-111111111111", presentationName: "Other", slideIndex: 0))
        let original = CueShow(cues: [Cue(label: "Old first", frame: 0, target: target), Cue(label: "Old last", frame: 900, target: target), other])
        model.show = original; model.changeTimecodeSource(.internalClock)
        model.setRecordingMode(.newTake); model.requestRecording()
        try await waitFor { model.mode == .record }
        model.stop(); #expect(model.show == original && model.editHistory.undoEntries.isEmpty)
        model.setRecordingMode(.newTake); model.requestRecording()
        try await waitFor { model.mode == .record }
        model.toggleClock(); try await waitFor { model.recordingReceipt?.count == 1 }
        model.toggleClock(); model.stop()
        #expect(model.show.cues.count == 2 && model.show.cues.contains(other))
        #expect(!model.show.cues.contains { $0.label.hasPrefix("Old") })
        #expect(model.show.cues.last?.frame == 0 && model.show.cues.last?.target.slideIndex == 0)
        #expect(model.undoTitle == "Undo New Take")
        model.undoShowEdit(); #expect(model.show == original)
    }

    @Test func punchWithNoClicksPreservesCuesAndOtherSongsStillBlockOverlaps() async throws {
        let port = try #require(ProcessInfo.processInfo.environment["PROCUE_TEST_RECORDING_PORT"].flatMap(Int.init))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let preferences = try #require(UserDefaults(suiteName: directory.lastPathComponent))
        defer { preferences.removePersistentDomain(forName: directory.lastPathComponent) }
        let model = AppModel(recoveryDirectory: directory, preferences: preferences); let fixture = ProPresenterClient(port: port)
        defer { model.shutdown(); fixture.close(); try? FileManager.default.removeItem(at: directory) }
        _ = try await fixture.request("/fixture/reset")
        model.port = String(port); model.connect()
        try await waitFor { model.selectionReady && model.streamReady }
        let target = try #require(model.presentation).target(at: 0)
        let other = Cue(label: "Other song", frame: 300, target: SlideTarget(presentationID: "11111111-1111-4111-8111-111111111111", presentationName: "Other", slideIndex: 0))
        let original = CueShow(cues: [Cue(label: "Existing", frame: 0, target: target), other])
        model.show = original; model.changeTimecodeSource(.internalClock)
        model.setRecordingMode(.punchIn); model.requestRecording()
        try await waitFor { model.mode == .record }
        model.toggleClock(); try await waitFor { (model.currentFrame ?? 0) >= 5 }
        model.toggleClock(); model.stop()
        #expect(model.show == original && model.editHistory.undoEntries.isEmpty)
        model.internalStartText = "00:00:10:00"; model.locateInternalClock()
        model.setRecordingMode(.punchIn); model.requestRecording()
        try await waitFor { model.mode == .record }
        model.toggleClock(); try await waitFor { model.recordingOverlap != nil }
        #expect(model.recordingOverlap?.song == "Other" && model.show == original)
    }

    @Test func directRecordingRefreshesSelectionAndCancelsPendingPreparation() async throws {
        let port = try #require(ProcessInfo.processInfo.environment["PROCUE_TEST_RECORDING_PORT"].flatMap(Int.init))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let preferences = try #require(UserDefaults(suiteName: directory.lastPathComponent))
        defer { preferences.removePersistentDomain(forName: directory.lastPathComponent) }
        let model = AppModel(recoveryDirectory: directory, preferences: preferences); let fixture = ProPresenterClient(port: port)
        defer { model.shutdown(); fixture.close(); try? FileManager.default.removeItem(at: directory) }
        _ = try await fixture.request("/fixture/reset")
        model.port = String(port); model.connect()
        try await waitFor { model.selectionReady && model.streamReady }
        let cached = try #require(model.presentation)
        _ = try await fixture.request("/fixture/focus-second")
        let selected = try await fixture.focusedPresentation()
        let original = CueShow(cues: [Cue(label: "Old", frame: 0, target: try selected.target(at: 1))])
        model.show = original; model.presentation = cached; model.changeTimecodeSource(.internalClock)
        model.setRecordingMode(.punchIn)
        model.requestRecording()
        #expect(model.preparingRecording && model.canToggleRecording)
        model.requestRecording() // A second press cancels preparation instead of arming later.
        try await Task.sleep(nanoseconds: 150_000_000)
        #expect(!model.isArmed && !model.busy && !model.preparingRecording && model.show == original)
        model.requestRecording()
        model.show.name = "Changed while preparing"
        try await waitFor { !model.busy }
        #expect(!model.isArmed && model.show.cues == original.cues)
        model.show = original
        model.requestRecording(); try await waitFor { model.mode == .record }
        #expect(model.presentation?.id.uuid == selected.id.uuid && model.show == original)
        #expect(!model.preparingRecording && !model.busy && model.recordingTakeKind == .punchIn)
        model.requestRecording(); #expect(!model.isArmed && model.show == original)
    }
}

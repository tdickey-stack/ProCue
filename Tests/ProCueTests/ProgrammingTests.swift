import Foundation
import Testing
@testable import ProCueCore
@testable import ProCue

struct ProgrammingTests {
    let a = SlideTarget(presentationID: "773A1322-AF64-4A04-B471-71DA0D553489", presentationName: "Song A", slideIndex: 0)
    let b = SlideTarget(presentationID: "11111111-1111-4111-8111-111111111111", presentationName: "Song B", slideIndex: 1)

    @Test func followsAcrossSongGapsByRestoringOnlyTheLatestCue() {
        var engine = ChaseEngine()
        let show = CueShow(cues: [Cue(label: "A", frame: 105, target: a), Cue(label: "Missed", frame: 200, target: a), Cue(label: "B", frame: 305, target: b)])
        expectTrue(engine.arm(.follow))
        engine.watchdog(now: 30) // Can wait indefinitely before a source arrives.
        #expect(engine.mode == .follow)
        for frame in 100...104 { #expect(engine.receive(frame: frame, now: 30 + Double(frame - 100) / 30, show: show).isEmpty) }
        #expect(engine.receive(frame: 105, now: 30.17, show: show).map(\.label) == ["A"])
        engine.watchdog(now: 31)
        #expect(engine.mode == .follow && !engine.locked)
        let restored = (300...304).flatMap { engine.receive(frame: $0, now: 40 + Double($0 - 300) / 30, show: show) }
        #expect(restored.map(\.label) == ["Missed"])
        #expect(engine.receive(frame: 305, now: 40.17, show: show).map(\.label) == ["B"])
        // A backward seek establishes a new chase position; subsequent cues run again.
        let replay = (100...105).flatMap { engine.receive(frame: $0, now: 50 + Double($0 - 100) / 30, show: show) }
        #expect(replay.map(\.label) == ["A"])
        engine.stop()
        engine.watchdog(now: 60)
        for frame in 300...305 { #expect(engine.receive(frame: frame, now: 70 + Double(frame - 300) / 30, show: show).isEmpty) }
        #expect(engine.mode == .idle)
    }

    @Test func manualCuesValidateTimecodeAndPreserveTargetContext() throws {
        var target = a
        target.arrangementID = b.presentationID; target.arrangementName = "Christmas"
        let empty = CueShow(rate: .fps2997Drop)
        let show = try empty.addingManualCue(label: "", timecode: "00:01:00;02", target: target)
        #expect(show.cues.count == 1 && empty.cues.isEmpty)
        #expect(show.cues[0].target == target)
        #expect(show.cues[0].frame == 1800)
        #expect(show.cues[0].label == "Slide 1")
        expectThrows(try empty.addingManualCue(label: "Bad", timecode: "00:01:00;00", target: target))
        target.slideIndex = -1
        expectThrows(try empty.addingManualCue(label: "Bad", timecode: "00:00:00;00", target: target))
    }

    @Test func songGroupsKeepRepeatedSongsInTimeOrder() {
        let show = CueShow(cues: [Cue(label: "A2", frame: 20, target: a), Cue(label: "B", frame: 15, target: b), Cue(label: "A1", frame: 10, target: a)])
        #expect(show.cueSections.map(\.name) == ["Song A", "Song B", "Song A"])
        #expect(show.cueSections.flatMap(\.cues) == show.sortedCues)
        #expect(Set(show.cueSections.map(\.id)).count == 3)
    }

    @Test func recordingEchoesAreConsumedOnceAndExpire() {
        var echoes = RecordingEchoFilter()
        echoes.sent(a, at: 0)
        expectTrue(echoes.consume(presentationID: a.presentationID, slideIndex: a.slideIndex, at: 0.1))
        expectFalse(echoes.consume(presentationID: a.presentationID, slideIndex: a.slideIndex, at: 0.2))
        echoes.sent(a, at: 1)
        expectFalse(echoes.consume(presentationID: b.presentationID, slideIndex: b.slideIndex, at: 1.1))
        expectFalse(echoes.consume(presentationID: a.presentationID, slideIndex: a.slideIndex, at: 4))
    }
}

@Suite(.serialized) @MainActor struct RecordingWorkflowTests {
    func waitFor(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<150 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(condition(), "App did not reach the expected recording state")
    }

    @Test func bothRecordsButtonsAndExternalClicksOnceAcrossPauses() async throws {
        let port = try #require(ProcessInfo.processInfo.environment["PROCUE_TEST_RECORDING_PORT"].flatMap(Int.init))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = AppModel(recoveryDirectory: directory)
        let fixture = ProPresenterClient(port: port)
        defer { model.shutdown(); fixture.close(); try? FileManager.default.removeItem(at: directory) }
        _ = try await fixture.request("/fixture/reset")
        #expect(model.recordSource == .both)
        model.port = String(port); model.connect()
        try await waitFor { model.connected && model.streamReady && model.selectionReady }
        model.changeTimecodeSource(.internalClock)
        model.setDryRun(false)
        model.arm(.record)
        #expect(model.isArmed && model.waitingForTimecode)
        let presentation = try #require(model.presentation)
        try await fixture.trigger(presentation.target(at: 1)) // No timecode, no recorded cue.
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(model.show.cues.isEmpty)
        #expect(model.recordingReceipt == nil && model.lastRecordedCue == nil)
        model.toggleClock()
        try await waitFor { model.locked }
        model.triggerSlide(presentation.slides[2])
        try await Task.sleep(nanoseconds: 200_000_000)
        #expect(model.show.cues.map(\.target.slideIndex) == [0, 2]) // Opening cue plus one button press; echo not duplicated.
        #expect(model.recordingReceipt?.count == 2 && model.lastRecordedCue?.target.slideIndex == 2)
        try await fixture.trigger(presentation.target(at: 0))
        try await waitFor { model.show.cues.count == 3 }
        #expect(model.show.cues.map(\.target.slideIndex) == [0, 2, 0])
        model.toggleClock()
        #expect(model.isArmed && model.waitingForTimecode)
        try await fixture.trigger(presentation.target(at: 1))
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(model.show.cues.count == 3)
        #expect(model.recordingReceipt?.count == 3 && model.lastRecordedCue?.target.slideIndex == 0) // Paused clicks aren't capture confirmations.
        model.toggleClock()
        try await waitFor { model.locked }
        try await fixture.trigger(presentation.target(at: 2))
        try await waitFor { model.show.cues.count == 4 }
        model.stop()
        #expect(!model.isArmed)
        #expect(model.show.cues.map(\.target.slideIndex) == [0, 2, 0, 2])
        #expect(model.recordingReceipt?.count == 4 && model.lastRecordedCue?.id == model.show.cues.last?.id) // Remains visible after Stop.
        #expect(model.errorMessage == nil)
        let recorded = model.show
        #expect(model.editHistory.undoEntries.count == 1 && model.undoTitle == "Undo Record Cues")
        model.undoShowEdit(); #expect(model.show.cues.isEmpty)
        #expect(model.recordingReceipt == nil && model.lastRecordedCue == nil)
        model.redoShowEdit(); #expect(model.show == recorded)
    }

    @Test func followArmsBeforeClockStartsAndResumesAfterPause() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = AppModel(recoveryDirectory: directory)
        defer { model.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let target = SlideTarget(presentationID: "773A1322-AF64-4A04-B471-71DA0D553489", presentationName: "Test", slideIndex: 0)
        let first = Cue(label: "First", frame: 12, target: target)
        let next = Cue(label: "Next song", frame: 36, target: target)
        model.show = CueShow(cues: [first, next])
        model.changeTimecodeSource(.internalClock)
        model.arm(.follow)
        #expect(model.waitingForTimecode)
        model.toggleClock()
        try await waitFor { model.lastFired == first.id }
        model.toggleClock()
        #expect(model.mode == .follow && !model.locked)
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(model.lastFired == first.id && model.nextCue?.id == next.id)
        model.toggleClock()
        try await waitFor { model.lastFired == next.id }
        model.stop()
        #expect(!model.isArmed)
    }

    @Test func overlappingTakePausesBothSourcesUntilApprovedAndPreservesOriginals() async throws {
        let port = try #require(ProcessInfo.processInfo.environment["PROCUE_TEST_RECORDING_PORT"].flatMap(Int.init))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = AppModel(recoveryDirectory: directory)
        let fixture = ProPresenterClient(port: port)
        defer { model.shutdown(); fixture.close(); try? FileManager.default.removeItem(at: directory) }
        _ = try await fixture.request("/fixture/reset")
        model.port = String(port); model.connect()
        try await waitFor { model.connected && model.streamReady && model.selectionReady }
        let presentation = try #require(model.presentation)
        let original = try [Cue(label: "Original start", frame: 0, target: presentation.target(at: 0)),
                            Cue(label: "Original end", frame: 900, target: presentation.target(at: 2))]
        model.show = CueShow(cues: original)
        model.changeTimecodeSource(.internalClock); model.setDryRun(false)
        model.arm(.record); model.toggleClock()
        try await waitFor { model.locked && model.recordingOverlap != nil }
        #expect(model.mode == .record && !model.canNavigateSlides)
        model.triggerSlide(presentation.slides[1])
        try await fixture.trigger(presentation.target(at: 1))
        try await Task.sleep(nanoseconds: 120_000_000)
        #expect(model.show.cues == original)
        #expect(model.recordingReceipt == nil)
        model.allowRecordingOverlap()
        #expect(model.recordingOverlap == nil && model.canNavigateSlides)
        #expect(model.show.cues.count == 3 && model.show.cues[2].frame == 0) // Original opening timestamp survives approval.
        #expect(model.recordingReceipt?.count == 1 && model.lastRecordedCue?.frame == 0)
        model.triggerSlide(presentation.slides[2])
        try await waitFor { model.show.cues.count == 4 }
        try await Task.sleep(nanoseconds: 120_000_000)
        #expect(Array(model.show.cues.prefix(2)) == original && model.show.cues.count == 4)
        model.setShowLocked(true)
        #expect(!model.isArmed && model.recordingOverlap == nil)
        try await fixture.trigger(presentation.target(at: 0))
        try await Task.sleep(nanoseconds: 120_000_000)
        #expect(model.show.cues.count == 4)
    }
}

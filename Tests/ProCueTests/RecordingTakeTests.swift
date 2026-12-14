import Foundation
import Testing
import AudioBridge
@testable import ProCue
@testable import ProCueCore

struct RecordingReplacementTests {
    func presentation() throws -> Presentation {
        try JSONDecoder().decode(Presentation.self, from: Data(#"{"id":{"uuid":"773A1322-AF64-4A04-B471-71DA0D553489","name":"Song"},"groups":[{"name":"Verse","slides":[{"text":"First","label":"","enabled":true},{"text":"Second","label":"","enabled":true}]}]}"#.utf8))
    }
    @Test func overwriteErasesBlankSectionsButNotGapsPausedIntervalsOrNewCues() throws {
        let presentation = try presentation(), target = try presentation.target(at: 0)
        let cues = [50, 100, 110, 150, 180, 200, 230, 280, 300].map { Cue(label: "\($0)", frame: $0, target: target) }
        let original = CueShow(cues: cues)
        var take = try RecordingTakeSession(request: RecordingTakeSnapshot(presentation: presentation, show: original), kind: .overwriteSection)
        #expect(take.sectionRemovalIDs().isEmpty) // Arming without verified LTC never erases.
        let first = UUID()
        try take.advance(frame: 120, firstVerifiedFrame: 100, segmentID: first)
        #expect(take.sectionRemovalIDs() == Set(cues.filter { [100, 110].contains($0.frame) }.map(\.id)))
        try take.advance(frame: 160, firstVerifiedFrame: 100, segmentID: first)
        #expect(take.sectionRemovalIDs() == Set(cues.filter { [100, 110, 150].contains($0.frame) }.map(\.id)))
        let newCue = Cue(label: "New", frame: 125, target: target)
        #expect(!take.sectionRemovalIDs().contains(newCue.id))
        let resumed = UUID()
        try take.advance(frame: 220, firstVerifiedFrame: 200, segmentID: resumed)
        #expect(take.sectionRemovalIDs() == [cues.first { $0.frame == 200 }!.id])
        take.pauseForOverlap()
        try take.advance(frame: 280, firstVerifiedFrame: 200, segmentID: resumed)
        #expect(take.sectionRemovalIDs() == [cues.first { $0.frame == 280 }!.id])
        #expect(throws: (any Error).self) { try take.advance(frame: 100, firstVerifiedFrame: 100, segmentID: UUID()) }
    }
    @Test func replacementMatchesOnlyTheExactSlideContextAndLatestInputWins() throws {
        let base = try presentation()
        let playlist = PlaylistReference(playlistID: UUID().uuidString, itemID: UUID().uuidString)
        let presentation = try base.selecting(arrangementID: base.id.uuid, playlist: playlist)
        let target = try presentation.target(at: 0), untouched = try presentation.target(at: 1)
        var anotherItem = target; anotherItem.playlist = PlaylistReference(playlistID: playlist.playlistID, itemID: UUID().uuidString)
        var anotherPlaylist = target; anotherPlaylist.playlist = PlaylistReference(playlistID: UUID().uuidString, itemID: playlist.itemID)
        var anotherArrangement = target; anotherArrangement.arrangementID = UUID().uuidString
        var anotherSong = target; anotherSong.presentationID = UUID().uuidString
        var library = target; library.playlist = nil
        let old = Cue(label: "Old", frame: 300, target: target)
        var disabled = Cue(label: "Duplicate", frame: 900, target: target); disabled.enabled = false
        let preserved = [untouched, anotherItem, anotherPlaylist, anotherArrangement, anotherSong, library].map { Cue(label: "Keep", frame: 450, target: $0) }
        let show = CueShow(cues: [old, disabled] + preserved)
        let snapshot = RecordingTakeSnapshot(presentation: presentation, show: show)
        var take = try RecordingTakeSession(request: snapshot, kind: .replaceSlides)
        #expect(Set(snapshot.cues.map(\.id)) == [old.id, disabled.id, preserved[0].id])
        try take.advance(frame: 5000, firstVerifiedFrame: 0, segmentID: UUID())
        #expect(take.sectionRemovalIDs().isEmpty)
        var renamed = target; renamed.presentationName = "Renamed"; renamed.arrangementName = "Renamed arrangement"
        renamed.presentationID = renamed.presentationID.lowercased()
        #expect(take.slideRemovalIDs(for: renamed, in: show) == [old.id, disabled.id])
        let recorded = Cue(label: "New input", frame: 5000, target: target)
        let after = CueShow(cues: preserved + [recorded])
        #expect(take.slideRemovalIDs(for: target, in: after) == [recorded.id])
        #expect(take.slideRemovalIDs(for: anotherItem, in: after).isEmpty)
        let section = try RecordingTakeSession(request: snapshot, kind: .overwriteSection)
        #expect(section.originalIDs == [old.id, disabled.id, preserved[0].id])
    }
}

extension RecordingWorkflowTests {
    @Test func overwriteToggleKeepsClockRunningAcrossSeparateUndoablePasses() async throws {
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
        model.show = original; model.changeTimecodeSource(.internalClock); model.setRecordingMode(.overwriteSection)
        model.toggleClock(); try await waitFor { model.locked }
        model.requestRecording(); try await waitFor { model.mode == .record }
        #expect(model.recordButtonTitle == "Stop Recording" && model.canToggleRecording && !model.canSelectRecordingMode)
        model.setRecordingMode(.replaceSlides); #expect(model.selectedRecordingMode == .overwriteSection)
        try await fixture.trigger(presentation.target(at: 1)); try await waitFor { model.recordingReceipt?.count == 1 }
        try await waitFor { (model.currentFrame ?? 0) >= 20 }
        model.requestRecording()
        #expect(model.mode == .idle && model.clockRunning && model.recordButtonTitle == "Overwrite Section")
        let firstPass = model.show
        try await waitFor { (model.currentFrame ?? 0) >= 45 }
        model.requestRecording(); try await waitFor { model.mode == .record }
        try await fixture.trigger(presentation.target(at: 2)); try await waitFor { model.recordingReceipt?.count == 1 }
        try await waitFor { (model.currentFrame ?? 0) >= 70 }
        model.requestRecording()
        #expect(model.mode == .idle && model.clockRunning && model.locked)
        #expect(model.show.cues.filter { $0.label.hasPrefix("Old") }.map(\.frame) == [0, 30, 90])
        #expect(model.editHistory.undoEntries.count == 2)
        model.undoShowEdit(); #expect(model.show == firstPass)
        model.undoShowEdit(); #expect(model.show == original)
    }

    @Test func overwritePreservesNewInputsAndUndoesAsOneEdit() async throws {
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
        model.setRecordingMode(.overwriteSection); model.requestRecording()
        try await waitFor { model.mode == .record }
        #expect(model.show == original && model.waitingForTimecode)
        model.toggleClock(); try await waitFor { model.locked }
        #expect(model.recordingReceipt == nil) // No automatic slide 1 in replacement modes.
        try await fixture.trigger(presentation.target(at: 1))
        try await waitFor { model.recordingReceipt?.count == 1 }
        try await waitFor { (model.currentFrame ?? 0) >= 130 }
        model.toggleClock(); model.stop()
        let result = model.show
        #expect(result.cues.filter { $0.label.hasPrefix("Old") }.map(\.frame) == [90, 180])
        #expect(result.cues.filter { !$0.label.hasPrefix("Old") }.map(\.target.slideIndex) == [1])
        #expect(model.undoTitle == "Undo Overwrite Section" && model.editHistory.undoEntries.count == 1)
        model.undoShowEdit(); #expect(model.show == original)
        model.redoShowEdit(); #expect(model.show == result)
    }

    @Test func replaceSlidesRetimesOnlyTriggeredSlidesAndCombinesBothSources() async throws {
        let port = try #require(ProcessInfo.processInfo.environment["PROCUE_TEST_RECORDING_PORT"].flatMap(Int.init))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let preferences = try #require(UserDefaults(suiteName: directory.lastPathComponent))
        defer { preferences.removePersistentDomain(forName: directory.lastPathComponent) }
        let model = AppModel(recoveryDirectory: directory, preferences: preferences); let fixture = ProPresenterClient(port: port)
        defer { model.shutdown(); fixture.close(); try? FileManager.default.removeItem(at: directory) }
        _ = try await fixture.request("/fixture/reset")
        model.port = String(port); model.connect()
        try await waitFor { model.selectionReady && model.streamReady }
        let presentation = try #require(model.presentation), target = try presentation.target(at: 1)
        let untouched = Cue(label: "Untouched", frame: 0, target: try presentation.target(at: 0))
        let old = Cue(label: "Old", frame: 900, target: target)
        var duplicate = Cue(label: "Disabled duplicate", frame: 1000, target: target); duplicate.enabled = false
        let other = Cue(label: "Other song", frame: 1800, target: SlideTarget(presentationID: UUID().uuidString, presentationName: "Other", slideIndex: 1))
        let original = CueShow(cues: [untouched, old, duplicate, other])
        model.show = original; model.changeTimecodeSource(.internalClock); model.setDryRun(false)
        model.setRecordingMode(.replaceSlides); model.requestRecording()
        try await waitFor { model.mode == .record }
        model.stop(); #expect(model.show == original && model.editHistory.undoEntries.isEmpty)
        model.requestRecording(); try await waitFor { model.mode == .record }
        model.toggleClock(); try await waitFor { model.locked }
        #expect(model.show == original && model.recordingReceipt == nil)
        try await fixture.trigger(target) // Record a click received from ProPresenter.
        try await waitFor { model.recordingReceipt?.count == 1 }
        let firstInput = try #require(model.lastRecordedCue)
        #expect(firstInput.frame < old.frame && firstInput.target == target)
        #expect(Set(model.show.cues.map(\.id)) == [untouched.id, other.id, firstInput.id])
        try await waitFor { (model.currentFrame ?? 0) > firstInput.frame + 3 }
        model.triggerSlide(presentation.slides[1]) // Same slide again, now from ProCue.
        try await waitFor { model.recordingReceipt?.count == 2 }
        let lastInput = try #require(model.lastRecordedCue)
        #expect(lastInput.frame > firstInput.frame && lastInput.id != firstInput.id)
        model.toggleClock(); model.stop()
        let result = model.show
        #expect(Set(result.cues.map(\.id)) == [untouched.id, other.id, lastInput.id])
        #expect(model.undoTitle == "Undo Replace Slides" && model.editHistory.undoEntries.count == 1)
        model.undoShowEdit(); #expect(model.show == original)
        model.redoShowEdit(); #expect(model.show == result)
    }

    @Test func blankOverwriteDeletesOnlyTheRecordedIntervalAndCanBeUndone() async throws {
        let port = try #require(ProcessInfo.processInfo.environment["PROCUE_TEST_RECORDING_PORT"].flatMap(Int.init))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = AppModel(recoveryDirectory: directory); let fixture = ProPresenterClient(port: port)
        defer { model.shutdown(); fixture.close(); try? FileManager.default.removeItem(at: directory) }
        _ = try await fixture.request("/fixture/reset")
        model.port = String(port); model.connect()
        try await waitFor { model.selectionReady && model.streamReady }
        let target = try #require(model.presentation).target(at: 0)
        var cues = [90, 100, 115, 180].map { Cue(label: "Old \($0)", frame: $0, target: target) }
        cues[2].enabled = false
        let original = CueShow(cues: cues)
        model.show = original; model.changeTimecodeSource(.internalClock)
        model.internalStartText = "00:00:03:10"; model.locateInternalClock()
        model.setRecordingMode(.overwriteSection); model.requestRecording()
        try await waitFor { model.mode == .record }
        #expect(model.show == original && model.recordingReceipt == nil)
        model.toggleClock(); try await waitFor { (model.currentFrame ?? 0) >= 125 }
        model.toggleClock(); model.stop()
        #expect(model.show.cues.map(\.frame) == [90, 180] && model.recordingReceipt == nil)
        #expect(model.undoTitle == "Undo Overwrite Section" && model.editHistory.undoEntries.count == 1)
        let result = model.show
        model.undoShowEdit(); #expect(model.show == original)
        model.redoShowEdit(); #expect(model.show == result)
    }

    @Test func replaceWithNoClicksPreservesCuesAndOtherSongsStillBlockOverlaps() async throws {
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
        model.setRecordingMode(.replaceSlides); model.requestRecording()
        try await waitFor { model.mode == .record }
        model.toggleClock(); try await waitFor { (model.currentFrame ?? 0) >= 5 }
        model.toggleClock(); model.stop()
        #expect(model.show == original && model.editHistory.undoEntries.isEmpty)
        model.internalStartText = "00:00:10:00"; model.locateInternalClock()
        model.setRecordingMode(.replaceSlides); model.requestRecording()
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
        model.setRecordingMode(.overwriteSection)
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
        #expect(!model.preparingRecording && !model.busy && model.recordingTakeKind == .overwriteSection)
        model.requestRecording(); #expect(!model.isArmed && model.show == original)
    }
}

@MainActor struct RecordingOverwriteSignalTests {
    @Test func externalOverwritePreservesSkippedTimecodesAndDoesNotCaptureAnOpeningSlide() throws {
        for rate in [FrameRate.fps30, .fps2997Drop, .fps5994Drop] {
            let suite = UUID().uuidString, directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let preferences = try #require(UserDefaults(suiteName: suite))
            let model = AppModel(recoveryDirectory: directory, preferences: preferences)
            defer { model.shutdown(); preferences.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
            let presentation = try RecordingReplacementTests().presentation(), target = try presentation.target(at: 0)
            let multiplier = rate.ltcFrameMultiplier
            let original = CueShow(rate: rate, cues: [0, 65, 100, 150, 200, 210, 220].map { Cue(label: "Old \($0)", frame: $0 * multiplier, target: target) })
            model.show = original; model.presentation = presentation
            model.connected = true; model.streamReady = true; model.selectionReady = true; model.inputRunning = true
            model.setRecordingMode(.overwriteSection); model.requestRecording()
            #expect(model.isArmed && model.show == original)
            let origin = pc_host_seconds() - 72 / rate.ltcRate.fps
            for index in 0..<85 {
                // Continuous audio, but a timecode seek between labels 72 and 200.
                let frame = testLTCFrame(index: index, rate: rate, hostTime: origin + Double(index) / rate.ltcRate.fps,
                                         startFrame: index < 73 ? 0 : 127)
                model.receiveLTCFrame(frame, now: frame.hostSeconds)
                if index < 60 { #expect(model.show == original) } // No erasure during rate acquisition.
            }
            model.stop()
            #expect(model.show.cues.map(\.frame) == [100, 150, 220].map { $0 * multiplier })
            #expect(model.recordingReceipt == nil && model.editHistory.undoEntries.count == 1)
            model.undoShowEdit(); #expect(model.show == original)
        }
    }

    @Test func overwriteRetainsRateUndoAndGridAfterErasingTheLastCue() throws {
        for rate in [FrameRate.fps30, .fps5994Drop] {
            let suite = UUID().uuidString, directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let preferences = try #require(UserDefaults(suiteName: suite))
            let model = AppModel(recoveryDirectory: directory, preferences: preferences)
            defer { model.shutdown(); preferences.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
            let presentation = try RecordingReplacementTests().presentation(), target = try presentation.target(at: 0)
            var original = CueShow(rate: rate, cues: [Cue(label: "Old", frame: 0, target: target)])
            let grid = TimelineGridSettings(bpm: 99, originFrame: 0, subdivision: .eighthTriplet)
            original.timelineGrids = [target.timelineSongKey: grid]
            model.show = original; model.presentation = presentation
            model.connected = true; model.streamReady = true; model.selectionReady = true; model.inputRunning = true
            model.setRecordingMode(.overwriteSection); model.requestRecording()
            let origin = pc_host_seconds() - 72 / rate.ltcRate.fps
            for index in 0..<73 {
                let frame = testLTCFrame(index: index, rate: rate, hostTime: origin + Double(index) / rate.ltcRate.fps)
                model.receiveLTCFrame(frame, now: frame.hostSeconds)
            }
            #expect(model.show.cues.isEmpty && model.recordingReceipt == nil)
            #expect(model.show.rate == rate && model.mode == .record)
            // The synchronous sample loop bypasses the timer's published UI mirror.
            // capture() still independently checks the actual engine lock/freshness.
            model.locked = true
            model.triggerSlide(presentation.slides[0]); model.stop()
            #expect(model.show.cues.count == 1 && model.show.cues[0].frame == 72 * rate.ltcFrameMultiplier)
            #expect(model.show.timelineGrids?[target.timelineSongKey] == grid)
            #expect(model.editHistory.undoEntries.count == 1)
            model.undoShowEdit(); #expect(model.show == original)
        }
    }

    @Test func blankHighRateOverwriteKeepsUndoAvailableAfterRecordingStops() throws {
        let suite = UUID().uuidString, directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let preferences = try #require(UserDefaults(suiteName: suite))
        let model = AppModel(recoveryDirectory: directory, preferences: preferences)
        defer { model.shutdown(); preferences.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
        let presentation = try RecordingReplacementTests().presentation(), target = try presentation.target(at: 0)
        let rate = FrameRate.fps5994Drop
        let original = CueShow(rate: rate, cues: [Cue(label: "Old", frame: 0, target: target)])
        model.show = original; model.presentation = presentation
        model.connected = true; model.streamReady = true; model.selectionReady = true; model.inputRunning = true
        model.setRecordingMode(.overwriteSection); model.requestRecording()
        let origin = pc_host_seconds() - 80 / rate.ltcRate.fps
        for index in 0..<81 {
            let frame = testLTCFrame(index: index, rate: rate, hostTime: origin + Double(index) / rate.ltcRate.fps)
            model.receiveLTCFrame(frame, now: frame.hostSeconds)
            if index == 72 { model.stop() }
        }
        #expect(model.show.cues.isEmpty && model.show.rate == rate && model.canUndoShowEdit)
        model.undoShowEdit(); #expect(model.show == original)
        model.redoShowEdit()
        let later = testLTCFrame(index: 81, rate: rate, hostTime: origin + 81 / rate.ltcRate.fps)
        model.receiveLTCFrame(later, now: later.hostSeconds)
        #expect(model.show.cues.isEmpty && model.show.rate == rate && model.canUndoShowEdit)
    }

    @Test func mismatchedExternalRateCannotEraseCues() throws {
        let suite = UUID().uuidString, directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let preferences = try #require(UserDefaults(suiteName: suite))
        let model = AppModel(recoveryDirectory: directory, preferences: preferences)
        defer { model.shutdown(); preferences.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
        let presentation = try RecordingReplacementTests().presentation(), target = try presentation.target(at: 0)
        let original = CueShow(cues: [Cue(label: "Keep", frame: 0, target: target)])
        model.show = original; model.presentation = presentation
        model.connected = true; model.streamReady = true; model.selectionReady = true; model.inputRunning = true
        model.setRecordingMode(.overwriteSection); model.requestRecording()
        let origin = pc_host_seconds() - 72.0 / 25
        for index in 0..<73 {
            let frame = testLTCFrame(index: index, rate: .fps25, hostTime: origin + Double(index) / 25)
            model.receiveLTCFrame(frame, now: frame.hostSeconds)
        }
        #expect(model.isArmed && model.show == original && model.editHistory.undoEntries.isEmpty)
    }
}

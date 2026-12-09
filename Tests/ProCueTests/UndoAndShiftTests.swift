import Foundation
import Testing
@testable import ProCue
@testable import ProCueCore

struct SongTimecodeTests {
    let song = SlideTarget(presentationID: "773A1322-AF64-4A04-B471-71DA0D553489", presentationName: "Song A", slideIndex: 2,
                           arrangementID: "33333333-3333-4333-8333-333333333333", arrangementName: "CPXmas")
    let other = SlideTarget(presentationID: "11111111-1111-4111-8111-111111111111", presentationName: "Song B", slideIndex: 0)
    @Test func weeklySongShiftPreservesSpacingAndTargetsAtEveryFrameRate() throws {
        for rate in FrameRate.allCases {
            let old = try Timecode("03:00:00:00", rate: rate).frameNumber
            let new = try Timecode("01:00:00:00", rate: rate).frameNumber
            let cues = [Cue(label: "First after music starts", frame: old + 450, target: song),
                        Cue(label: "Disabled", frame: old + 912, target: song, enabled: false),
                        Cue(label: "Other song", frame: old + 1000, target: other),
                        Cue(label: "Repeated appearance", frame: old + 1500, target: song)]
            let original = CueShow(rate: rate, cues: cues)
            let shifted = try original.shiftingSong(song.presentationID, from: "03:00:00:00", to: "01:00:00:00")
            #expect(shifted.cues.map(\.frame) == [new + 450, new + 912, old + 1000, new + 1500])
            for (before, after) in zip(cues, shifted.cues) {
                #expect(before.id == after.id && before.target == after.target && before.enabled == after.enabled && before.label == after.label)
            }
            #expect(try shifted.shiftingSong(song.presentationID, from: "01:00:00:00", to: "03:00:00:00") == original)
        }
    }
    @Test func shiftsRejectInvalidDropLabelsMidnightOverflowAndPlaybackOffset() throws {
        let drop = CueShow(rate: .fps2997Drop, cues: [Cue(label: "Cue", frame: 1800, target: song)])
        #expect(throws: (any Error).self) { try drop.shiftingSong(song.presentationID, from: "00:00:00:00", to: "00:01:00:00") }
        let original = CueShow(cues: [Cue(label: "Cue", frame: 10, target: song), Cue(label: "Later", frame: 300, target: song)])
        #expect(throws: (any Error).self) { try original.shiftingSong(song.presentationID, from: "00:00:01:00", to: "00:00:00:00") }
        #expect(throws: (any Error).self) { try original.shiftingSong(song.presentationID, from: "00:00:00:00", to: "23:59:59:00") }
        var offset = original; offset.playbackOffsetFrames = -5
        let shiftedToZero = try offset.shiftingSong(song.presentationID, from: "00:00:00:10", to: "00:00:00:00")
        #expect(shiftedToZero.cues[0].frame == 0 && shiftedToZero.playbackFrame(for: shiftedToZero.cues[0]) == 0)
        #expect(original.cues.map(\.frame) == [10, 300])
    }
}

@MainActor struct UndoModelTests {
    let target = SlideTarget(presentationID: "773A1322-AF64-4A04-B471-71DA0D553489", presentationName: "Song A", slideIndex: 0)
    @Test func undoRedoRestoresExactSongThenCueAndNewEditsClearRedo() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = AppModel(recoveryDirectory: directory)
        defer { model.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let original = CueShow(cues: [Cue(label: "First", frame: 300, target: target), Cue(label: "Same time", frame: 300, target: target, enabled: false)])
        model.show = original; model.selectSong(target.presentationID)
        model.collapsedCueSections = Set(original.cueSections.map(\.id))
        model.deleteSelected(); model.deleteSong(try #require(model.pendingSongDeletion))
        #expect(model.show.cues.isEmpty && model.canUndoShowEdit && model.undoTitle == "Undo Delete Song")
        model.undoShowEdit()
        #expect(model.show == original && model.selectedSongID == target.presentationID && model.canRedoShowEdit)
        #expect(model.collapsedCueSections == Set(original.cueSections.map(\.id)))
        model.redoShowEdit(); #expect(model.show.cues.isEmpty)
        model.undoShowEdit()
        model.selectedCue = original.cues[0].id; model.deleteSelected()
        #expect(!model.canRedoShowEdit && model.show.cues == [original.cues[1]])
        model.undoShowEdit(); #expect(model.show == original && model.selectedCue == original.cues[0].id)
        try model.saveRecoveryForUpdate()
        #expect(try CueShow.load(from: directory.appendingPathComponent("Recovery.procue")) == original)
    }
    @Test func songShiftIsOneUndoableEditAndBlockedWhileLockedOrArmed() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = AppModel(recoveryDirectory: directory)
        defer { model.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let original = CueShow(cues: [Cue(label: "Verse", frame: 324450, target: target), Cue(label: "Chorus", frame: 325800, target: target)])
        model.show = original; model.selectSong(target.presentationID); model.beginShiftingSong()
        let request = try #require(model.shiftingSong)
        try model.shiftSong(request, from: "03:00:00:00", to: "01:00:00:00")
        model.shiftingSong = nil
        let shifted = model.show
        #expect(shifted.cues.map(\.frame) == [108450, 109800] && model.editHistory.undoEntries.count == 1)
        model.setShowLocked(true); model.undoShowEdit()
        #expect(!model.canUndoShowEdit && model.show == shifted)
        #expect(throws: (any Error).self) { try model.shiftSong(request, from: "03:00:00:00", to: "02:00:00:00") }
        model.setShowLocked(false); model.changeTimecodeSource(.internalClock); model.arm(.follow)
        model.undoShowEdit(); #expect(!model.canUndoShowEdit && model.show == shifted)
        model.stop(); model.undoShowEdit(); #expect(model.show == original)
        model.redoShowEdit(); #expect(model.show == shifted)
        #expect(throws: (any Error).self) { try model.shiftSong(request, from: "03:00:00:00", to: "02:00:00:00") }
        let otherURL = directory.appendingPathComponent("Other.procue")
        try CueShow().save(to: otherURL)
        model.openShow(otherURL)
        #expect(!model.canUndoShowEdit && !model.canRedoShowEdit)
    }
    @Test func historyIsBoundedAndKeepsEditsAcrossSaving() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = AppModel(recoveryDirectory: directory)
        defer { model.shutdown(); try? FileManager.default.removeItem(at: directory) }
        model.show = CueShow(cues: [Cue(label: "Cue", frame: 300, target: target)])
        for index in 0..<60 { var cue = model.show.cues[0]; cue.frame += 1; cue.label = "Cue \(index)"; model.updateCue(cue) }
        #expect(model.editHistory.undoEntries.count == 50)
        try model.saveRecoveryForUpdate()
        model.undoShowEdit(); #expect(model.show.cues[0].frame == 359)
    }
}

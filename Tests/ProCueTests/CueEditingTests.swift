import Foundation
import Testing
@testable import ProCue
@testable import ProCueCore

@MainActor struct CueEditingTests {
    @Test func modalEditsOnlyCommitOnSaveAndRespectShowLock() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = AppModel(recoveryDirectory: directory)
        defer { model.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let target = SlideTarget(presentationID: "773A1322-AF64-4A04-B471-71DA0D553489", presentationName: "Song", slideIndex: 0,
                                 arrangementID: "11111111-1111-4111-8111-111111111111", arrangementName: "Show arrangement")
        let cue = Cue(label: "Original", frame: 300, target: target)
        model.show = CueShow(cues: [cue])
        model.beginEditingCue(cue.id)
        #expect(model.editingCue == cue)
        model.editingCue = nil // Cancel discards the modal's local draft.
        #expect(model.show.cues == [cue] && !model.dirty)
        #expect(throws: (any Error).self) {
            try model.saveCueEdit(cue, label: "Invalid", timecode: "00:00:00:35", slideNumber: 2, enabled: true)
        }
        #expect(model.show.cues == [cue] && !model.dirty)
        try model.saveCueEdit(cue, label: "Updated", timecode: "00:00:12:15", slideNumber: 3, enabled: false)
        let saved = try #require(model.show.cues.first)
        #expect(saved.id == cue.id && saved.frame == 375 && saved.label == "Updated" && !saved.enabled)
        #expect(saved.target.slideIndex == 2 && saved.target.arrangementID == target.arrangementID)
        #expect(model.dirty)
        #expect(throws: (any Error).self) {
            try model.saveCueEdit(cue, label: "Stale draft", timecode: "00:00:10:00", slideNumber: 1, enabled: true)
        }
        model.beginEditingCue(cue.id)
        model.setShowLocked(true)
        #expect(model.editingCue == nil)
        #expect(throws: (any Error).self) {
            try model.saveCueEdit(saved, label: "Locked", timecode: "00:00:10:00", slideNumber: 1, enabled: true)
        }
        #expect(model.show.cues == [saved])
    }
}

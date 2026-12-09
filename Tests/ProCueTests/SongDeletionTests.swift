import Foundation
import Testing
@testable import ProCue
@testable import ProCueCore

@MainActor struct SongDeletionTests {
    let song = SlideTarget(presentationID: "773A1322-AF64-4A04-B471-71DA0D553489", presentationName: "Christmas Song", slideIndex: 0)
    // Matching names must not cause another presentation to be removed.
    let other = SlideTarget(presentationID: "11111111-1111-4111-8111-111111111111", presentationName: "Christmas Song", slideIndex: 1)
    var fixture: CueShow {
        CueShow(cues: [Cue(label: "A1", frame: 100, target: song), Cue(label: "A2", frame: 200, target: song, enabled: false),
                       Cue(label: "B1", frame: 300, target: other), Cue(label: "A return", frame: 400, target: song),
                       Cue(label: "B2", frame: 500, target: other)])
    }

    @Test func confirmedDeletionIncludesDisabledAndRepeatedSongCuesAndPersists() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = AppModel(recoveryDirectory: directory)
        defer { model.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let original = fixture
        model.show = original
        model.selectedCue = model.show.cues[0].id
        model.collapsedCueSections = Set(model.show.cueSections.map(\.id))
        model.selectSong(song.presentationID)
        #expect(model.selectedCue == nil && model.canDeleteSelection)
        model.deleteSelected()
        let request = try #require(model.pendingSongDeletion)
        #expect(request.cues.count == 3 && request.sectionCount == 2)
        #expect(model.show == original && !model.dirty) // The confirmation itself is read-only.
        let survivors = model.show.cues.filter { $0.target.presentationID == other.presentationID }
        model.deleteSong(request)
        #expect(model.show.cues == survivors && model.dirty)
        #expect(model.selectedSongID == nil && model.pendingSongDeletion == nil && !model.canDeleteSelection)
        #expect(model.collapsedCueSections.isSubset(of: Set(model.show.cueSections.map(\.id))))
        try model.saveRecoveryForUpdate()
        #expect(try CueShow.load(from: directory.appendingPathComponent("Recovery.procue")) == model.show)
    }

    @Test func cancelLeavesCuesUntouchedAndCueSelectionClearsSongSelection() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = AppModel(recoveryDirectory: directory)
        defer { model.shutdown(); try? FileManager.default.removeItem(at: directory) }
        model.show = fixture
        let original = model.show
        model.selectSong(song.presentationID); model.deleteSelected()
        #expect(model.pendingSongDeletion != nil)
        model.pendingSongDeletion = nil
        #expect(model.show == original && !model.dirty)
        let single = model.show.cues[0]
        model.selectedCue = single.id
        #expect(model.selectedSongID == nil)
        model.deleteSelected()
        #expect(model.show.cues == original.cues.filter { $0.id != single.id })
        #expect(model.pendingSongDeletion == nil)
    }

    @Test func lockedArmedAndChangedShowsRejectDeletion() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = AppModel(recoveryDirectory: directory)
        defer { model.shutdown(); try? FileManager.default.removeItem(at: directory) }
        model.show = fixture
        let original = model.show
        model.selectSong(song.presentationID); model.deleteSelected()
        let request = try #require(model.pendingSongDeletion)
        model.setShowLocked(true)
        model.deleteSelected(); model.deleteSong(request)
        #expect(model.show == original && model.pendingSongDeletion == nil && !model.canDeleteSelection)
        model.setShowLocked(false)
        model.changeTimecodeSource(.internalClock); model.arm(.follow)
        model.deleteSelected(); model.deleteSong(request)
        #expect(model.show == original && model.pendingSongDeletion == nil)
        model.stop()
        model.show.cues.append(Cue(label: "New cue", frame: 600, target: song))
        let changed = model.show
        model.deleteSong(request)
        #expect(model.show == changed && model.errorMessage?.contains("changed") == true)
    }
}

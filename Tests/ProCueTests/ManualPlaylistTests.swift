import Foundation
import Testing
@testable import ProCue
@testable import ProCueCore

@Suite(.serialized) @MainActor struct ManualPlaylistTests {
    @Test func playlistRefreshUpdatesDisplayOnlyAndRetainsSavedOrderOnFailure() async throws {
        let port = try #require(ProcessInfo.processInfo.environment["PROCUE_TEST_MANUAL_PLAYLIST_PORT"].flatMap(Int.init))
        let fixture = ProPresenterClient(port: port)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = UUID().uuidString
        let preferences = UserDefaults(suiteName: suite)!
        let oldPort = UserDefaults.standard.object(forKey: "apiPort")
        let model = AppModel(recoveryDirectory: directory, preferences: preferences)
        defer {
            model.shutdown(); fixture.close(); preferences.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
            UserDefaults.standard.set(oldPort, forKey: "apiPort")
        }
        _ = try await fixture.request("/fixture/reset")
        model.port = String(port); model.connect()
        for _ in 0..<200 {
            if model.connected && model.cueListPlaylist != nil && !model.refreshingCueListPlaylist { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let loaded = try #require(model.cueListPlaylist)
        #expect(model.cueListPlaylistIsCurrent)
        model.show = CueShow(cues: loaded.songs.enumerated().map { Cue(label: $0.element.name, frame: $0.offset * 30, target: $0.element.target) })
        let original = model.show
        model.changeTimecodeSource(.internalClock); model.arm(.follow)
        _ = try await fixture.request("/fixture/reverse-playlist")
        model.refreshCueListPlaylist()
        for _ in 0..<200 {
            if !model.refreshingCueListPlaylist { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(model.cueListSections.flatMap(\.cues).map(\.id) == original.cues.reversed().map(\.id))
        #expect(model.show == original && model.mode == .follow && model.errorMessage == nil)
        let cached = model.cueListPlaylist
        _ = try await fixture.request("/fixture/playlist-unavailable")
        model.refreshCueListPlaylist()
        for _ in 0..<200 {
            if !model.refreshingCueListPlaylist { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(model.cueListPlaylist == cached && model.cueListPlaylistError != nil && !model.cueListPlaylistIsCurrent)
        #expect(model.show == original && model.mode == .follow && model.errorMessage == nil)
        #expect(try JSONDecoder().decode([String].self, from: await fixture.request("/fixture/triggers")).isEmpty)
        model.disconnect()
        #expect(model.cueListPlaylist == cached && !model.refreshingCueListPlaylist)
    }

    @Test func unrecordedPlaylistSongLoadsSelectedArrangementWithoutTriggering() async throws {
        let port = try #require(ProcessInfo.processInfo.environment["PROCUE_TEST_MANUAL_PLAYLIST_PORT"].flatMap(Int.init))
        let fixture = ProPresenterClient(port: port)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = UUID().uuidString
        let preferences = UserDefaults(suiteName: suite)!
        let model = AppModel(recoveryDirectory: directory, preferences: preferences)
        defer { model.shutdown(); fixture.close(); preferences.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
        _ = try await fixture.request("/fixture/reset")
        let before = try await fixture.focusedPresentation()
        let playlist = try await fixture.focusedPlaylist()
        #expect(playlist.id.name == "Rehearsal playlist")
        #expect(playlist.songs.map(\.index) == [1, 2, 3]) // Headers, placeholders, media and announcements excluded.
        #expect(playlist.songs[0].presentationID == playlist.songs[2].presentationID)
        #expect(playlist.songs[0].id != playlist.songs[2].id && playlist.songs[0].arrangementID != playlist.songs[2].arrangementID)
        let song = playlist.songs[1]
        let loaded = try await fixture.resolvedPresentation(for: song.target)
        #expect(loaded.arrangementName == "CPXmas" && loaded.slides.filter(\.enabled).map(\.index) == [1, 3])
        #expect(model.show.cues.isEmpty)
        let destination = ManualCueDestination(target: song.target, presentation: loaded, playlistSong: song)
        #expect(throws: (any Error).self) { try model.addManualCue(timecode: "18:00:00:00", label: "", slideNumber: 1, destination: destination) }
        try model.addManualCue(timecode: "18:00:00:00", label: "", slideNumber: 4, destination: destination)
        let cue = try #require(model.show.cues.first)
        #expect(cue.label == "Opening" && cue.target.slideIndex == 3)
        #expect(cue.target.playlist == song.reference && cue.target.arrangementID == song.arrangementID)
        #expect(cue.frame == 18 * 60 * 60 * 30)
        model.undoShowEdit(); #expect(model.show.cues.isEmpty)
        model.redoShowEdit(); #expect(model.show.cues == [cue])
        #expect(try await fixture.focusedPresentation().hasSameSelection(as: before))
        #expect(try JSONDecoder().decode([String].self, from: await fixture.request("/fixture/triggers")).isEmpty)
        _ = try await fixture.request("/fixture/change-second-arrangement")
        await #expect(throws: (any Error).self) { try await fixture.resolvedPresentation(for: song.target) }
        _ = try await fixture.request("/fixture/remove-second")
        await #expect(throws: (any Error).self) { try await fixture.resolvedPresentation(for: song.target) }
        #expect(try await fixture.focusedPlaylist().songs.count == 2)
    }
}

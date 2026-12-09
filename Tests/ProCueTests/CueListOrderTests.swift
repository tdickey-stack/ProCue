import Foundation
import Testing
@testable import ProCueCore
@testable import ProCue

struct CueListOrderTests {
    let playlistID = "AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA"
    func song(_ name: String, index: Int, presentation: String? = nil) -> PlaylistSong {
        PlaylistSong(reference: PlaylistReference(playlistID: playlistID, itemID: UUID().uuidString), index: index,
                     name: name, presentationID: presentation ?? UUID().uuidString,
                     arrangementID: UUID().uuidString, arrangementName: "CPXmas")
    }
    func playlist(_ songs: [PlaylistSong]) -> PresentationPlaylist {
        PresentationPlaylist(id: PresentationIdentity(uuid: playlistID, name: "Christmas"), songs: songs)
    }

    @Test func playlistOrderKeepsNineEighteenTenWhilePlaybackRemainsChronological() throws {
        let songs = [song("A", index: 1), song("B", index: 3), song("C", index: 4)]
        let order = playlist(songs)
        for rate in FrameRate.allCases {
            let cues = try zip(songs, [9, 18, 10]).flatMap { song, hour in
                let start = try Timecode(String(format: "%02d:00:00:00", hour), rate: rate).frameNumber
                return [Cue(label: song.name + "1", frame: start, target: song.target),
                        Cue(label: song.name + "2", frame: start + 30, target: song.target)]
            }
            let show = CueShow(rate: rate, cues: cues.reversed())
            let original = show
            let visual = show.displaySections(sort: .playlist, playlist: order)
            #expect(visual.map(\.name) == ["A", "B", "C"])
            #expect(visual.flatMap(\.cues).map(\.label) == ["A1", "A2", "B1", "B2", "C1", "C2"])
            #expect(show.displaySections(sort: .timecode, playlist: order).map(\.name) == ["A", "C", "B"])
            #expect(show.displaySections(sort: .playlist, playlist: nil).map(\.name) == ["A", "C", "B"])
            var engine = ChaseEngine(); _ = engine.arm(.follow)
            for (index, cue) in [cues[0], cues[2], cues[4]].enumerated() {
                var sent: [Cue] = []
                for delta in 0...3 { sent += engine.receive(frame: cue.frame + delta, now: Double(index) + Double(delta) / rate.fps, show: show) }
                #expect(sent.map(\.id) == [cue.id])
                #expect(show.expandedSections(at: cue.frame + 3, sections: visual) == [cue.id])
                #expect(show.cueAtOrBefore(frame: cue.frame + 3)?.id == cue.id)
                #expect(show.cueAfter(frame: cue.frame + 3)?.label == String(cue.label.prefix(1)) + "2")
                #expect(engine.mode == .follow)
            }
            #expect(show == original)
        }
    }

    @Test func repeatedPlaylistItemsAreDistinctAndLegacyMatchesMustBeUnambiguous() {
        let first = song("Reprise", index: 0)
        let second = song("Reprise", index: 2, presentation: first.presentationID)
        let other = song("Other", index: 1)
        var legacy = first.target; legacy.playlist = nil; legacy.arrangementID = nil
        var unique = other.target; unique.playlist = nil
        let cues = [Cue(label: "Second", frame: 10, target: second.target),
                    Cue(label: "First", frame: 20, target: first.target),
                    Cue(label: "Unique legacy", frame: 30, target: unique),
                    Cue(label: "Ambiguous legacy", frame: 0, target: legacy, enabled: false)]
        let show = CueShow(cues: cues)
        let sections = show.displaySections(sort: .playlist, playlist: playlist([first, other, second]))
        #expect(sections.flatMap(\.cues).map(\.label) == ["First", "Unique legacy", "Second", "Ambiguous legacy"])
        #expect(Set(sections.flatMap(\.cues).map(\.id)) == Set(cues.map(\.id)))
        #expect(Set(sections.map(\.id)).count == sections.count)
        #expect(show.expandedSections(at: 10, sections: sections) == [cues[0].id, cues[1].id])
    }

    @Test func missingForeignAndReplacedItemsStayVisibleAtEnd() {
        let known = song("Known", index: 0)
        var removed = known.target; removed.playlist = PlaylistReference(playlistID: playlistID, itemID: UUID().uuidString)
        var foreign = known.target; foreign.playlist = PlaylistReference(playlistID: UUID().uuidString, itemID: known.id)
        var replaced = known.target; replaced.presentationID = UUID().uuidString
        let show = CueShow(cues: [Cue(label: "Removed", frame: 1, target: removed),
                                 Cue(label: "Foreign", frame: 2, target: foreign),
                                 Cue(label: "Replaced", frame: 3, target: replaced),
                                 Cue(label: "Known", frame: 4, target: known.target)])
        #expect(show.displaySections(sort: .playlist, playlist: playlist([known])).flatMap(\.cues).map(\.label) == ["Known", "Removed", "Foreign", "Replaced"])
        #expect(show.displaySections(sort: .playlist, playlist: playlist([])).flatMap(\.cues).map(\.label) == ["Removed", "Foreign", "Replaced", "Known"])
    }

    @Test @MainActor func savedOrderWorksOfflineAndSortDoesNotEditOrDisarmShow() throws {
        let suite = UUID().uuidString, directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
        let preferences = CueListPreferences(defaults: defaults)
        #expect(preferences.sort == .playlist)
        let a = song("A", index: 0), b = song("B", index: 1)
        preferences.playlist = playlist([a, b])
        let model = AppModel(recoveryDirectory: directory, preferences: defaults)
        model.show = CueShow(cues: [Cue(label: "B", frame: 30, target: b.target), Cue(label: "A", frame: 60, target: a.target)])
        let original = model.show
        #expect(model.cueListSections.map(\.name) == ["A", "B"] && model.cueListPlaylistStatus.contains("offline"))
        model.changeTimecodeSource(.internalClock); model.arm(.follow); model.setShowLocked(true)
        model.lastFired = original.cues[0].id
        let target = model.playbackScrollTarget
        let playlistRevision = model.cueListScrollRevision
        model.cueListSort = .timecode
        #expect(model.cueListSections.map(\.name) == ["B", "A"])
        #expect(model.cueListScrollRevision != playlistRevision && model.playbackScrollTarget == target)
        #expect(model.mode == .follow && model.showLocked && model.show == original && model.editHistory.undoEntries.isEmpty)
        model.shutdown()
        let reopened = AppModel(recoveryDirectory: directory, preferences: defaults)
        #expect(reopened.cueListSort == .timecode && reopened.cueListPlaylist == preferences.playlist)
        reopened.cueListSort = .playlist
        #expect(reopened.cueListSections.map(\.name) == ["A", "B"])
        reopened.shutdown()
        defaults.set(Data("invalid".utf8), forKey: "cueListPlaylist")
        defaults.set("unknown", forKey: "cueListSort")
        #expect(preferences.playlist == nil && preferences.sort == .playlist)
    }
}

import Foundation
import Testing
@testable import ProCueCore

struct ArrangementTests {
    let id = "773A1322-AF64-4A04-B471-71DA0D553489"
    let arrangement = "11111111-1111-4111-8111-111111111111"
    let playlist = "22222222-2222-4222-8222-222222222222"
    let item = "33333333-3333-4333-8333-333333333333"
    func fixture() throws -> Presentation {
        let json = #"{"id":{"uuid":"773A1322-AF64-4A04-B471-71DA0D553489","name":"Song"},"current_arrangement":"773A1322-AF64-4A04-B471-71DA0D553489","groups":[{"uuid":"A","name":"Verse","slides":[{"text":"One","label":"","enabled":true},{"text":"Disabled","label":"","enabled":false}]},{"uuid":"B","name":"Chorus","slides":[{"text":"Three","label":"","enabled":true}]}],"arrangements":[{"id":{"uuid":"773A1322-AF64-4A04-B471-71DA0D553489","name":"Master"},"groups":["A","B"]},{"id":{"uuid":"11111111-1111-4111-8111-111111111111","name":"Selected rehearsal"},"groups":["A","B","A"]}]}"#
        return try Presentation.decodeAPIResponse(Data(json.utf8))
    }
    @Test func repeatedGroupsKeepArrangementPositionsAndDisabledSlots() throws {
        let original = try fixture()
        let selected = try original.selecting(arrangementID: arrangement)
        expectEqual(original.slides.count, 3)
        expectEqual(selected.slides.map(\.text), ["One", "Disabled", "Three", "One", "Disabled"])
        expectEqual(selected.slides.map(\.index), [0, 1, 2, 3, 4])
        expectEqual(selected.arrangementName, "Selected rehearsal")
        expectEqual(try selected.target(at: 3).slideIndex, 3)
        expectThrows(try selected.target(at: 4))
        expectThrows(try original.selecting(arrangementID: UUID().uuidString))
    }
    @Test func activeAndDetailWhitespaceVariantsMatch() throws {
        let empty = #"{"id":{"uuid":"773A1322-AF64-4A04-B471-71DA0D553489","name":"Song"},"groups":[{"name":"Intro","slides":[{"text":"","label":"","enabled":true}]}]}"#
        let variant = empty.replacingOccurrences(of: #""text":"""#, with: #""text":"\r""#)
        let a = try Presentation.decodeAPIResponse(Data(empty.utf8))
        let b = try Presentation.decodeAPIResponse(Data(variant.utf8))
        expectTrue(a.hasSameSelection(as: b))
        expectEqual(b.slides[0].title, "Slide 1")
    }
    @Test func navigationSkipsDisabledSlidesWithoutWrapping() throws {
        let slides = try fixture().selecting(arrangementID: arrangement).slides
        expectEqual(SlideNavigation.next(in: slides, after: nil)?.index, 0)
        expectEqual(SlideNavigation.next(in: slides, after: 0)?.index, 2)
        expectEqual(SlideNavigation.next(in: slides, after: 2)?.index, 3)
        expectNil(SlideNavigation.next(in: slides, after: 3))
        expectEqual(SlideNavigation.previous(in: slides, before: 3)?.index, 2)
        expectEqual(SlideNavigation.previous(in: slides, before: 2)?.index, 0)
        expectNil(SlideNavigation.previous(in: slides, before: 0))
        expectNil(SlideNavigation.previous(in: slides, before: nil))
    }
    @Test func arrangementContextSurvivesSaveAndOldShowsStillLoad() throws {
        let selected = try fixture().selecting(arrangementID: arrangement, playlist: PlaylistReference(playlistID: playlist, itemID: item))
        let cue = Cue(label: "Repeat", frame: 100, target: try selected.target(at: 3))
        let show = CueShow(cues: [cue])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".procue")
        defer { try? FileManager.default.removeItem(at: url) }
        try show.save(to: url)
        expectEqual(try CueShow.load(from: url), show)
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(show)) as! [String: Any]
        json["schemaVersion"] = 1
        var cues = json["cues"] as! [[String: Any]]
        var target = cues[0]["target"] as! [String: Any]
        target.removeValue(forKey: "playlist"); target.removeValue(forKey: "arrangementID"); target.removeValue(forKey: "arrangementName")
        cues[0]["target"] = target; json["cues"] = cues
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        let migrated = try CueShow.load(from: url)
        expectEqual(migrated.schemaVersion, 2)
        expectNil(migrated.cues[0].target.playlist)
        expectEqual(migrated.cues[0].target.slideIndex, 3)
    }
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PROCUE_TEST_ARRANGEMENT_PORT"] != nil))
    func selectedPlaylistRoutingSurvivesReorderAndRejectsChangedTargets() async throws {
        let port = try requireValue(ProcessInfo.processInfo.environment["PROCUE_TEST_ARRANGEMENT_PORT"].flatMap(Int.init))
        let client = ProPresenterClient(port: port); defer { client.close() }
        _ = try await client.request("/fixture/reset")
        let selected = try await client.focusedPresentation()
        expectEqual(selected.arrangementID, arrangement)
        expectEqual(selected.slides.count, 5)
        let target = try selected.target(at: 3)
        try await client.validate(target)
        do { try await client.trigger(target, preparationLimit: 0); recordFailure("Expired preparation must not send a trigger") } catch { }
        try await client.trigger(target)
        _ = try await client.request("/fixture/reorder")
        try await client.trigger(target)
        let active = try await client.activePresentation()
        expectEqual(active.arrangementID, arrangement)
        expectEqual(try active.target(at: 3), target)
        _ = try await client.request("/fixture/legacy")
        let legacy = try await client.focusedPresentation()
        expectEqual(legacy.playlist, target.playlist)
        _ = try await client.request("/fixture/change-arrangement")
        do { try await client.trigger(target); recordFailure("Changed arrangements must stop output") } catch { }
        _ = try await client.request("/fixture/remove")
        do { try await client.trigger(target); recordFailure("Removed playlist items must stop output") } catch { }
        let routes = try JSONDecoder().decode([String].self, from: await client.request("/fixture/triggers"))
        expectEqual(routes, ["/v1/playlist/\(playlist)/1/3/trigger", "/v1/playlist/\(playlist)/6/3/trigger"])
    }
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PROCUE_REAL_API_PORT"] != nil))
    func readOnlyActualFocusedArrangement() async throws {
        let port = try requireValue(ProcessInfo.processInfo.environment["PROCUE_REAL_API_PORT"].flatMap(Int.init))
        let client = ProPresenterClient(port: port); defer { client.close() }
        let selected = try await client.focusedPresentation()
        let expectedCount = try requireValue(ProcessInfo.processInfo.environment["PROCUE_REAL_SELECTED_SLIDES"].flatMap(Int.init))
        expectEqual(selected.arrangementName, "CPXmas")
        expectEqual(selected.slides.count, expectedCount)
        expectEqual(selected.slides[14].text, selected.slides[1].text)
        expectTrue(selected.playlist != nil)
        try await client.validate(selected.target(at: 14))
        let active = try await client.activePresentation()
        let position = try requireValue(try await client.status().presentation_index)
        expectEqual(active.id.uuid, position.presentation_id.uuid)
        expectEqual(active.arrangementName, "CPXmas")
        let activeTarget = try active.target(at: position.index)
        let activeDetail = try await client.presentation(id: active.id.uuid).selecting(arrangementID: active.arrangementID, playlist: active.playlist)
        expectTrue(active.hasSameSelection(as: activeDetail))
        expectEqual(activeTarget.arrangementID, active.arrangementID)
        expectTrue(activeTarget.playlist != nil)
        try await client.validate(activeTarget)
    }
}

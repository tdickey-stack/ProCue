import Foundation
import Testing
import AudioBridge
@testable import ProCue
@testable import ProCueCore

@Suite(.serialized) @MainActor struct FollowRecoveryTests {
    func waitFor(_ condition: @MainActor () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(4)
        while !condition(), Date() < deadline { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(condition())
        if !condition() { throw ProCueError.api("Follow recovery condition timed out") }
    }

    @Test(arguments: [false, true]) func staleInputKeepsFollowArmedAndRestoresOnlyCurrentCue(overflow: Bool) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = UUID().uuidString
        let preferences = UserDefaults(suiteName: suite)!
        let model = AppModel(recoveryDirectory: directory, preferences: preferences)
        defer { model.shutdown(); preferences.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
        let target = SlideTarget(presentationID: "773A1322-AF64-4A04-B471-71DA0D553489", presentationName: "Song", slideIndex: 0)
        model.show = CueShow(cues: [0, 100, 200, 600, 680].map { Cue(label: "Cue \($0)", frame: $0, target: target) })
        model.inputRunning = true; model.arm(.follow)
        func feed(_ indexes: ClosedRange<Int>) {
            for index in indexes {
                let frame = testLTCFrame(index: index, rate: .fps30, hostTime: pc_host_seconds())
                model.receiveLTCFrame(frame, now: frame.hostSeconds)
            }
        }
        feed(0...75)
        #expect(model.lastFired == model.show.cues[0].id)
        // LTC continued while the main thread was delayed by 200 ms.
        let delayed = testLTCFrame(index: 76, rate: .fps30, hostTime: pc_host_seconds() - 0.2)
        if overflow { model.recoverInputDelay("Audio queue overflow.") }
        else { model.receiveLTCFrame(delayed, now: pc_host_seconds()) }
        feed(600...675)
        try await Task.sleep(nanoseconds: 20_000_000)
        #expect(model.mode == .follow && model.locked)
        #expect(model.lastFired == model.show.cues[3].id)
        feed(676...680)
        #expect(model.lastFired == model.show.cues[4].id)
        #expect(model.logs.filter { $0.message.hasPrefix("DRY RUN") }.map(\.message).reversed() == [
            "DRY RUN · Cue 0 → slide 1", "DRY RUN · Cue 600 → slide 1", "DRY RUN · Cue 680 → slide 1"
        ])
        model.stop(); let last = model.lastFired
        feed(681...700)
        #expect(model.mode == .idle && model.lastFired == last)
        #expect(model.playbackDiagnostics.contains("Follow stopped at"))
        #expect(model.playbackDiagnostics.contains("Follow remains armed"))
    }

    @Test func slowPreparationSkipsSupersededCuesWithoutDisarming() async throws {
        try await exerciseOutputStall(fixturePath: "/fixture/slow-preparation", expected: [2, 0])
    }
    @Test func slowResponseDoesNotResendTriggerOrReplayBacklog() async throws {
        try await exerciseOutputStall(fixturePath: "/fixture/slow-response", expected: [0, 2, 0])
    }
    @Test(arguments: ["stop", "takeover", "timecode loss", "API failure"])
    func interruptedPreparationCannotSendLateOutput(action: String) async throws {
        let port = try #require(ProcessInfo.processInfo.environment["PROCUE_TEST_FOLLOW_PORT"].flatMap(Int.init))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = UUID().uuidString, fixture = ProPresenterClient(port: port)
        let preferences = UserDefaults(suiteName: suite)!
        let model = AppModel(recoveryDirectory: directory, preferences: preferences)
        defer { model.shutdown(); fixture.close(); preferences.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
        _ = try await fixture.request("/fixture/reset")
        model.port = String(port); model.connect()
        try await waitFor { model.selectionReady && model.streamReady }
        model.show = try CueShow(cues: [Cue(label: "Opening", frame: 0, target: #require(model.presentation).target(at: 0))])
        model.changeTimecodeSource(.internalClock); model.setDryRun(false); model.arm(.follow)
        try await waitFor { model.mode == .follow }
        _ = try await fixture.request(action == "API failure" ? "/fixture/fail-trigger" : "/fixture/long-preparation")
        model.toggleClock()
        try await waitFor { (model.currentFrame ?? -1) >= 4 }
        if action == "stop" { model.stop() }
        if action == "takeover" { model.manualTakeover(bringProPresenterForward: false) }
        if action == "timecode loss" { model.toggleClock() }
        try await Task.sleep(nanoseconds: 700_000_000)
        let triggers = try JSONDecoder().decode([Int].self, from: await fixture.request("/fixture/triggers"))
        #expect(triggers == (action == "API failure" ? [0] : []))
        if action == "timecode loss" {
            #expect(model.mode == .follow && model.waitingForTimecode)
            _ = try await fixture.request("/fixture/normal-preparation")
            model.toggleClock()
            try await waitFor { model.lastFired == model.show.cues[0].id }
            #expect(model.mode == .follow && model.errorMessage == nil)
        } else {
            #expect(model.mode == .idle)
            if action == "API failure" { #expect(model.playbackDiagnostics.contains("HTTP 503")) }
        }
    }
    private func exerciseOutputStall(fixturePath: String, expected: [Int]) async throws {
        let port = try #require(ProcessInfo.processInfo.environment["PROCUE_TEST_FOLLOW_PORT"].flatMap(Int.init))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = UUID().uuidString
        let preferences = UserDefaults(suiteName: suite)!
        let model = AppModel(recoveryDirectory: directory, preferences: preferences)
        let fixture = ProPresenterClient(port: port)
        defer { model.shutdown(); fixture.close(); preferences.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
        _ = try await fixture.request("/fixture/reset")
        model.port = String(port); model.connect()
        try await waitFor { model.selectionReady && model.streamReady }
        let presentation = try #require(model.presentation)
        model.show = try CueShow(cues: [(0,0), (3,1), (6,2), (30,0)].map {
            Cue(label: "Cue \($0.0)", frame: $0.0, target: try presentation.target(at: $0.1))
        })
        model.changeTimecodeSource(.internalClock); model.setDryRun(false); model.arm(.follow)
        try await waitFor { model.mode == .follow }
        _ = try await fixture.request(fixturePath)
        model.toggleClock()
        try await waitFor { model.lastFired == model.show.cues[2].id || model.mode == .idle }
        #expect(model.mode == .follow && model.errorMessage == nil)
        _ = try await fixture.request("/fixture/normal-preparation")
        try await waitFor { model.lastFired == model.show.cues[3].id || model.mode == .idle }
        let triggers = try JSONDecoder().decode([Int].self, from: await fixture.request("/fixture/triggers"))
        #expect(triggers == expected)
        #expect(model.mode == .follow && model.clockRunning)
    }
}

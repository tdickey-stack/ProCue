import Foundation
import Testing
import AudioBridge
import CLTC
@testable import ProCue
@testable import ProCueCore

@Suite(.serialized) @MainActor struct FollowRecoveryTests {
    @Test(arguments: FrameRate.allCases)
    func isolatedMissingWordDoesNotInterruptFollow(rate: FrameRate) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = AppModel(recoveryDirectory: directory)
        defer { model.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let target = SlideTarget(presentationID: "773A1322-AF64-4A04-B471-71DA0D553489", presentationName: "Song", slideIndex: 0)
        let base = 1714 // The missing word is at the first drop-frame minute boundary.
        model.show = CueShow(rate: rate, cues: [0, 86, 94].map {
            Cue(label: "Cue \($0)", frame: (base + $0) * rate.ltcFrameMultiplier, target: target)
        })
        model.inputRunning = true
        model.arm(.follow)
        var firstRecovery: Int?
        let start = pc_host_seconds()
        // A second isolated gap well after the last cue must not retrigger it.
        for index in 0...195 where index != 86 && index != 165 && index != 166 {
            let stamp = start + Double(index) / rate.ltcRate.fps
            let word = testLTCFrame(index: index, rate: rate, hostTime: stamp, startFrame: base)
            model.receiveLTCFrame(word, now: stamp)
            if index == 85 { #expect(model.lastFired == model.show.cues[0].id) }
            if index >= 87, firstRecovery == nil, model.lastFired != model.show.cues[0].id {
                firstRecovery = index
            }
        }
        #expect(firstRecovery == 87)
        #expect(!model.playbackDiagnostics.contains("LTC lock lost"))
        #expect(model.playbackDiagnostics.contains("Missing LTC words: 2"))
        #expect(model.logs.filter { $0.message.hasPrefix("DRY RUN") }.map(\.message).reversed() == [
            "DRY RUN · Cue 0 → slide 1", "DRY RUN · Cue 86 → slide 1", "DRY RUN · Cue 94 → slide 1"
        ])
    }

    @Test(arguments: [FrameRate.fps2997, .fps2997Drop], [0, 48, 96, 480, 1602, 48_000])
    func followsDecodedAudioAfterBriefSilence(rate: FrameRate, silentSamples: Int) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = AppModel(recoveryDirectory: directory)
        defer { model.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let encoder = try #require(ltc_encoder_create(48_000, rate.fps, LTC_TV_525_60, 0))
        defer { ltc_encoder_free(encoder) }
        var raw = LTCFrame()
        ltc_encoder_get_frame(encoder, &raw)
        raw.dfbit = rate.isDrop ? 1 : 0
        ltc_encoder_set_frame(encoder, &raw)
        let input = try #require(pc_input_create())
        defer { pc_input_destroy(input) }
        #expect(pc_input_prepare_decoder(input, 48_000, 30) == 1)
        let target = SlideTarget(presentationID: "773A1322-AF64-4A04-B471-71DA0D553489", presentationName: "Song", slideIndex: 0)
        model.show = CueShow(rate: rate, cues: [0, 90, 104].map { Cue(label: "Cue \($0)", frame: $0, target: target) })
        model.inputRunning = true
        model.arm(.follow)
        let start = pc_host_seconds()
        var offset = 0, lastDecoded = -1, lost = 0
        for _ in 0..<220 {
            ltc_encoder_encode_frame(encoder)
            var bytes: UnsafeMutablePointer<UInt8>?
            let size = Int(ltc_encoder_get_bufferptr(encoder, &bytes, 1))
            let buffer = try #require(bytes)
            let gapStart = 144_144 + 500 // In the middle of word 90.
            var pcm: [Float] = (0..<size).map { i in
                (gapStart..<(gapStart + silentSamples)).contains(offset + i) ? 0 : (Float(buffer[i]) - 128) / 128 * 0.6
            }
            for position in stride(from: 0, to: size, by: 256) {
                pcm.withUnsafeMutableBufferPointer {
                    pc_input_feed(input, $0.baseAddress! + position, min(256, size - position))
                }
                var frame = PCFrame()
                while pc_input_read(input, &frame) == 1 {
                    // Replay the decoder's exact sample positions in virtual real time.
                    frame.hostSeconds = start + Double(frame.sampleEnd) / 48_000
                    let index = Int(frame.seconds) * 30 + Int(frame.frames)
                    if lastDecoded >= 0 { lost += index - lastDecoded - 1 }
                    lastDecoded = index
                    model.receiveLTCFrame(frame, now: frame.hostSeconds)
                    if index >= 89 && index < 104 {
                        #expect(model.lastFired == model.show.cues[index < 90 ? 0 : 1].id)
                    }
                }
                let endSample = offset + min(size, position + 256)
                model.tick(now: start + Double(endSample) / 48_000)
                if silentSamples == 48_000, (175_000..<176_000).contains(endSample) {
                    #expect(model.isFreewheeling && model.lastFired == model.show.cues[2].id)
                }
            }
            offset += size
            ltc_encoder_inc_timecode(encoder)
        }
        #expect(model.lastFired == model.show.cues[2].id)
        #expect(model.logs.filter { $0.message.hasPrefix("DRY RUN") }.count == 3)
        if silentSamples == 48_000 {
            #expect(lost >= 29 && model.locked && !model.isFreewheeling)
            #expect(model.playbackDiagnostics.contains("Freewheel resynced"))
            return
        }
        #expect(lost == (silentSamples == 0 ? 0 : silentSamples == 1602 ? 2 : 1))
        #expect(!model.playbackDiagnostics.contains("LTC lock lost"))
        #expect(model.playbackDiagnostics.contains("Missing LTC words: \(lost)") == (lost > 0))
    }

    @Test(arguments: ["longer gap", "seek", "wrong sample timing", "reverse", "changed format", "repeat gap", "timeout"])
    func inconsistentOrRepeatedGapsSuspendFollow(fault: String) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = AppModel(recoveryDirectory: directory)
        defer { model.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let target = SlideTarget(presentationID: "773A1322-AF64-4A04-B471-71DA0D553489", presentationName: "Song", slideIndex: 0)
        let rate = FrameRate.fps2997Drop
        model.show = CueShow(rate: rate, cues: [0, 86, 87, 90].map { Cue(label: "Cue \($0)", frame: $0, target: target) })
        model.inputRunning = true
        model.arm(.follow)
        let start = pc_host_seconds()
        func word(_ index: Int) -> PCFrame {
            testLTCFrame(index: index, rate: rate, hostTime: start + Double(index) / rate.fps)
        }
        for index in 0...85 { model.receiveLTCFrame(word(index), now: word(index).hostSeconds) }
        var next = word(87)
        switch fault {
        case "longer gap": next = word(89)
        case "seek": next.minutes = 8
        case "wrong sample timing": next.sampleStart += 200; next.sampleEnd += 200
        case "reverse": next.reverse = 1
        case "changed format": next.dropFrame = 0
        case "repeat gap":
            model.receiveLTCFrame(next, now: next.hostSeconds)
            #expect(model.lastFired == model.show.cues[2].id)
            #expect(model.logs.filter { $0.message.hasPrefix("DRY RUN") }.count == 2)
            next = word(90)
        case "timeout": next.hostSeconds += 0.3
        default: break
        }
        let prior = model.lastFired
        model.receiveLTCFrame(next, now: next.hostSeconds)
        #expect(model.lastFired == prior && model.mode == .follow)
        #expect(model.playbackDiagnostics.contains("LTC lock lost"))
    }

    @Test func signalHistorySurvivesRelaunchWithoutCueContent() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = AppModel(recoveryDirectory: directory)
        let target = SlideTarget(presentationID: "773A1322-AF64-4A04-B471-71DA0D553489", presentationName: "A private title", slideIndex: 0)
        model.show = CueShow(cues: [Cue(label: "A private lyric", frame: 0, target: target)])
        model.inputRunning = true
        model.arm(.follow)
        let start = pc_host_seconds()
        for index in 0...120 where index != 78 {
            let time = start + Double(index) / 30
            let word = testLTCFrame(index: index, rate: .fps30, hostTime: time)
            model.receiveLTCFrame(word, now: index == 82 ? time + 0.2 : time)
        }
        model.shutdown()
        let relaunched = AppModel(recoveryDirectory: directory)
        defer { relaunched.shutdown() }
        let report = relaunched.playbackDiagnostics
        #expect(report.contains("Missing LTC words: 1"))
        #expect(report.contains("processing fell behind"))
        #expect(report.contains("LTC lock restored"))
        #expect(!report.contains("A private"))
    }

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

    @Test func freewheelSendsLiveCuesAndCancelsLatePreparationAtExpiry() async throws {
        let port = try #require(ProcessInfo.processInfo.environment["PROCUE_TEST_FOLLOW_PORT"].flatMap(Int.init))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = UUID().uuidString, fixture = ProPresenterClient(port: port)
        let preferences = UserDefaults(suiteName: suite)!
        let model = AppModel(recoveryDirectory: directory, preferences: preferences)
        defer { model.shutdown(); fixture.close(); preferences.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
        _ = try await fixture.request("/fixture/reset")
        model.port = String(port); model.connect()
        try await waitFor { model.selectionReady && model.streamReady }
        let presentation = try #require(model.presentation)
        model.show = try CueShow(cues: [(0,0), (91,1), (103,2), (111,0)].map {
            Cue(label: "Cue \($0.0)", frame: $0.0, target: try presentation.target(at: $0.1))
        })
        model.setFreewheelSeconds(1)
        model.inputRunning = true
        model.setDryRun(false)
        model.arm(.follow)
        try await waitFor { model.mode == .follow }
        let last = pc_host_seconds()
        for index in 0...80 {
            let time = last + Double(index - 80) / 30
            model.receiveLTCFrame(testLTCFrame(index: index, rate: .fps30, hostTime: time), now: time)
        }
        try await waitFor { model.lastFired == model.show.cues[1].id }
        #expect(model.isFreewheeling && !model.locked)
        _ = try await fixture.request("/fixture/long-preparation")
        try await waitFor { model.waitingForTimecode }
        try await Task.sleep(nanoseconds: 500_000_000)
        let sent = try JSONDecoder().decode([Int].self, from: await fixture.request("/fixture/triggers"))
        #expect(sent == [0, 1])
        #expect(model.mode == .follow && model.errorMessage == nil)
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

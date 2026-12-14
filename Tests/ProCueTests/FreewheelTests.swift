import AudioBridge
import Foundation
import Testing
@testable import ProCue
@testable import ProCueCore

@MainActor struct FreewheelTests {
    private let target = SlideTarget(presentationID: "773A1322-AF64-4A04-B471-71DA0D553489", presentationName: "Song", slideIndex: 0)

    private func withModel(_ run: (AppModel, UserDefaults) throws -> Void) throws {
        let suite = "Freewheel.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let model = AppModel(recoveryDirectory: directory, preferences: defaults)
        defer {
            model.shutdown()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        try run(model, defaults)
    }

    /// The last locked word is index 80 at time 100. No wall-clock sleeps.
    private func feed(_ model: AppModel, _ indices: ClosedRange<Int>, origin: Int = 0, shift: Int = 0) {
        let rate = model.show.rate
        for i in indices {
            let time = 100 + Double(i - 80) / rate.ltcRate.fps
            let word = testLTCFrame(index: i, rate: rate, hostTime: time, startFrame: origin + shift)
            model.receiveLTCFrame(word, now: time)
            model.tick(now: time)
        }
    }

    private func follow(_ model: AppModel, rate: FrameRate = .fps30, frames: [Int], origin: Int = 0) {
        model.show = CueShow(rate: rate, cues: frames.map {
            Cue(label: "Cue \($0)", frame: $0 + origin * rate.ltcFrameMultiplier, target: target)
        })
        model.inputRunning = true
        model.arm(.follow)
        feed(model, 0...80, origin: origin)
        #expect(model.locked && model.mode == .follow)
    }

    private func triggers(_ model: AppModel) -> [String] {
        model.logs.reversed().map(\.message).filter { $0.hasPrefix("DRY RUN") }
    }

    @Test(arguments: FrameRate.allCases)
    func gapCrossesMinuteBoundaryThenExpiresAndWaitsForRealLTC(rate: FrameRate) throws {
        try withModel { model, _ in
            let m = rate.ltcFrameMultiplier
            let origin = rate.ltcRate.nominal * 60 - 85
            let last = 80 * m
            let firstAfterExpiry = last + Int(ceil(3 * rate.fps))
            follow(model, rate: rate, frames: [0, last + 4, last + 6 * m, firstAfterExpiry, firstAfterExpiry + 4], origin: origin)
            #expect(model.freewheelSeconds == 3)
            model.tick(now: 100.18)
            #expect(model.isFreewheeling && !model.waitingForTimecode && !model.locked)
            #expect(model.transportLabel.contains("FREEWHEEL") && model.nextCueCountdown != "—")
            model.tick(now: 100.51)
            let expected = (origin + 80) * m + Int(0.51 * rate.fps)
            #expect(model.currentFrame == expected && model.playbackFrame == expected)
            #expect(model.clockText == Timecode(frameNumber: expected, rate: rate).description)
            #expect(model.lastFired == model.show.cues[2].id)
            model.tick(now: 102.99)
            #expect(model.freewheelTenths == 1)
            model.tick(now: 103)
            let stoppedClock = model.clockText
            model.tick(now: 120)
            #expect(model.clockText == stoppedClock && model.mode == .follow && model.waitingForTimecode)
            #expect(!model.isFreewheeling && model.lastFired == model.show.cues[2].id)
            #expect(triggers(model).count == 3)
            feed(model, 700...730, origin: origin)
            #expect(model.mode == .follow && model.locked && model.lastFired == model.show.cues[4].id)
            #expect(triggers(model).count == 4)
        }
    }

    @Test(arguments: [FrameRate.fps30, .fps2997Drop, .fps2997, .fps5994Drop])
    func resyncDoesNotReplayTheActiveSlideAndRenewsTheLimit(rate: FrameRate) throws {
        try withModel { model, _ in
            let m = rate.ltcFrameMultiplier
            follow(model, rate: rate, frames: [0, 88 * m, 108 * m, 126 * m, 164 * m])
            model.tick(now: 100.4)
            #expect(model.lastFired == model.show.cues[1].id)
            model.tick(now: 100.95)
            #expect(model.lastFired == model.show.cues[2].id)
            feed(model, 110...140)
            #expect(!model.isFreewheeling && model.locked && model.playbackDiagnostics.contains("Freewheel resynced"))
            #expect(model.lastFired == model.show.cues[3].id && triggers(model).count == 4)
            model.tick(now: 103.4)
            #expect(model.isFreewheeling && model.lastFired == model.show.cues[4].id)
            #expect(triggers(model).count == 5)
        }
    }

    @Test(arguments: [0, 1, 5, 10])
    func durationIsSavedAndCannotBeExtendedByAnUnverifiedFrame(seconds: Int) throws {
        try withModel { model, defaults in
            model.setFreewheelSeconds(seconds)
            let anotherDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let reopened = AppModel(recoveryDirectory: anotherDirectory, preferences: defaults)
            defer { reopened.shutdown(); try? FileManager.default.removeItem(at: anotherDirectory) }
            #expect(reopened.freewheelSeconds == seconds)
            follow(model, frames: [0, 86, 1000])
            model.setFreewheelSeconds(4)
            #expect(model.freewheelSeconds == seconds)
            model.tick(now: 100.4)
            #expect(model.isFreewheeling == (seconds > 0))
            #expect(triggers(model).count == (seconds > 0 ? 2 : 1))
            if seconds > 0 {
                let index = 80 + seconds * 30 - 2
                feed(model, index...index)
                #expect(model.isFreewheeling)
                model.tick(now: 100 + Double(seconds))
            }
            #expect(model.waitingForTimecode && model.mode == .follow)
        }
    }

    @Test func lateTickAndSlightlyBehindRelockHonorOffsetsWithoutRepeats() throws {
        try withModel { model, _ in
            model.show = CueShow(cues: [0, 90, 95, 96, 115].map {
                Cue(label: "Cue \($0)", frame: $0, target: target, enabled: $0 != 96)
            })
            model.show.playbackOffsetFrames = -2
            model.inputRunning = true
            model.arm(.follow)
            feed(model, 0...80)
            model.tick(now: 100.48) // 94, with two enabled cues already due.
            #expect(model.lastFired == model.show.cues[2].id && triggers(model).count == 2)
            // The returning LTC is two frames behind the estimate. The cue
            // already triggered during freewheel must not fire again.
            feed(model, 95...120, shift: -2)
            #expect(model.locked && !model.isFreewheeling && triggers(model).count == 3)
            #expect(model.lastFired == model.show.cues[4].id)
        }
    }

    @Test func neverEstimatesAcrossMidnight() throws {
        try withModel { model, _ in
            follow(model, frames: [0, 88], origin: FrameRate.fps30.framesPerDay - 90)
            model.tick(now: 100.2)
            #expect(model.isFreewheeling)
            model.tick(now: 100.4)
            #expect(model.waitingForTimecode && model.mode == .follow && triggers(model).count == 1)
        }
    }

    @Test(arguments: ["stop", "takeover", "input stop", "reverse", "frozen", "seek", "format", "delay"])
    func interruptionCannotLeaveSyntheticOutputRunning(action: String) throws {
        try withModel { model, _ in
            follow(model, frames: [0, 105, 110, 200, 500])
            model.tick(now: 100.4)
            #expect(model.isFreewheeling)
            switch action {
            case "stop": model.stop()
            case "takeover": model.manualTakeover(bringProPresenterForward: false)
            case "input stop": model.stopInput()
            case "delay": model.recoverInputDelay("Audio queue overflow.", now: 100.5)
            default:
                var frame = testLTCFrame(index: 95, rate: .fps30, hostTime: 100.5)
                if action == "seek" { frame.minutes = 10 }
                if action == "reverse" { frame.reverse = 1 }
                if action == "format" { frame.dropFrame = 1 }
                if action == "frozen" { frame = testLTCFrame(index: 80, rate: .fps30, hostTime: 100.5) }
                model.receiveLTCFrame(frame, now: 100.5)
            }
            model.tick(now: 101.5)
            #expect(!model.isFreewheeling && triggers(model).count == 1)
            if action == "seek" {
                feed(model, 127...155, shift: 18_000)
                #expect(model.locked && model.lastFired == model.show.cues[4].id && triggers(model).count == 2)
            }
        }
    }

    @Test func noPredictionBeforeLockOrDuringRecording() throws {
        try withModel { model, _ in
            model.show = CueShow(cues: [Cue(label: "Opening", frame: 0, target: target)])
            model.inputRunning = true
            model.arm(.follow)
            feed(model, 0...15)
            model.tick(now: 100)
            #expect(model.waitingForTimecode && !model.isFreewheeling && triggers(model).isEmpty)
            model.stop()
            model.recordStartingSlide = false
            model.connected = true
            model.streamReady = true
            model.recordSource = .proPresenter
            model.show = CueShow()
            model.arm(.record)
            feed(model, 90...170)
            #expect(model.mode == .record && model.locked)
            model.tick(now: 103.6)
            #expect(model.mode == .record && model.waitingForTimecode && !model.isFreewheeling)
            #expect(model.show.cues.isEmpty)
        }
    }
}

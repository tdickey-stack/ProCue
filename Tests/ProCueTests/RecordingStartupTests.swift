import Foundation
import Testing
import AudioBridge
@testable import ProCue
@testable import ProCueCore

struct RecordingClockBufferTests {
    @Test func measurementRestartsIdentifyUnverifiedSamplesToDiscard() {
        var detector = LTCFrameRateDetector()
        _ = detector.observe(sampleStart: 0, sampleEnd: 1599, sampleRate: 48000, dropFrame: false)
        let stable = detector.generation
        _ = detector.observe(sampleStart: 1600, sampleEnd: 3199, sampleRate: 48000, dropFrame: false)
        #expect(detector.generation == stable)
        _ = detector.observe(sampleStart: 3200, sampleEnd: 5119, sampleRate: 48000, dropFrame: false) // 30 -> 25 fps
        #expect(detector.generation != stable && detector.rate == nil)
        let changed = detector.generation
        _ = detector.observe(sampleStart: 10000, sampleEnd: 11919, sampleRate: 48000, dropFrame: false)
        #expect(detector.generation != changed)
    }
    @Test func pendingClicksUseOriginalDecodedLabelsAcrossAllRates() throws {
        for rate in FrameRate.allCases {
            var buffer = RecordingClockBuffer()
            var click: RecordingClockSample?
            for index in 0..<75 {
                let label = Timecode(frameNumber: index, rate: rate.ltcRate)
                let sample = RecordingClockSample(hostTime: Double(index) / rate.ltcRate.fps,
                    value: .ltc(hours: label.hours, minutes: label.minutes, seconds: label.seconds, frames: label.frames, drop: rate.isDrop))
                buffer.append(sample, verifiedRate: nil)
                if index == 12 { click = buffer.sample(at: sample.hostTime + 0.001) }
            }
            #expect(buffer.firstVerified(at: rate)?.frame == 0)
            #expect(buffer.resolve(try #require(click), at: rate) == 12 * rate.ltcFrameMultiplier)
            #expect(buffer.sample(at: 100) == nil) // No timestamp from a stopped clock.
            let segment = buffer.segmentID
            buffer.append(RecordingClockSample(hostTime: 100, value: .internalFrame(1000, rate)), verifiedRate: rate)
            let originalClick = try #require(click)
            #expect(buffer.segmentID != segment && buffer.resolve(originalClick, at: rate) == nil)
        }
    }
    @Test func invalidLabelsDropFlagAndSeeksCannotBackdateAnOpeningCue() {
        var buffer = RecordingClockBuffer()
        for index in 0..<4 {
            buffer.append(RecordingClockSample(hostTime: Double(index) / 30,
                value: .ltc(hours: 0, minutes: 1, seconds: 0, frames: index, drop: true)), verifiedRate: nil)
        }
        #expect(buffer.firstVerified(at: .fps30) == nil)
        #expect(buffer.firstVerified(at: .fps2997Drop)?.frame == 1800) // Skipped DF labels 00/01 rejected.
        buffer.append(RecordingClockSample(hostTime: 0.14, value: .internalFrame(9000, .fps2997Drop)), verifiedRate: nil)
        #expect(buffer.firstVerified(at: .fps2997Drop)?.frame == 9000)
    }
}

@MainActor struct RecordingSafetyTests {
    @Test func mismatchedRateNeverCommitsStartingCueAndZeroOffsetIsUndoable() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = AppModel(recoveryDirectory: directory)
        defer { model.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let data = Data(#"{"id":{"uuid":"773A1322-AF64-4A04-B471-71DA0D553489","name":"Song"},"groups":[{"name":"Intro","slides":[{"text":"Start","label":"","enabled":true}]}]}"#.utf8)
        model.presentation = try JSONDecoder().decode(Presentation.self, from: data)
        model.connected = true; model.streamReady = true; model.selectionReady = true
        model.setAutoDetectRate(false); model.inputRunning = true; model.arm(.record)
        let origin = pc_host_seconds() - 2.6
        for index in 0..<66 {
            let frame = testLTCFrame(index: index, rate: .fps25, hostTime: origin + Double(index) / 25)
            model.receiveLTCFrame(frame, now: frame.hostSeconds)
        }
        #expect(model.show.cues.isEmpty && model.isArmed && model.show.rate == .fps30)
        model.stop()
        let target = try #require(model.presentation).target(at: 0)
        model.show = CueShow(cues: [Cue(label: "Start", frame: 0, target: target)])
        model.setPlaybackOffset(-3)
        #expect(model.show.playbackOffsetFrames == -3 && model.errorMessage == nil)
        model.undoShowEdit(); #expect(model.show.playbackOffsetFrames == 0)
        model.redoShowEdit(); #expect(model.show.playbackOffsetFrames == -3)
    }
}

struct ZeroOffsetTests {
    let target = SlideTarget(presentationID: "773A1322-AF64-4A04-B471-71DA0D553489", presentationName: "Song", slideIndex: 0)
    @Test func negativeOffsetsClampAtZeroAndSurviveSavingForEveryRate() throws {
        for rate in FrameRate.allCases {
            var show = CueShow(rate: rate, cues: [Cue(label: "Opening", frame: 0, target: target), Cue(label: "Verse", frame: 300, target: target)])
            show.playbackOffsetFrames = -3
            try show.validate()
            #expect(show.playbackFrame(for: show.cues[0]) == 0 && show.playbackFrame(for: show.cues[1]) == 297)
            #expect(show.zeroLimitedCueCount == 1 && show.cueAtOrBefore(frame: -1) == nil)
            #expect(show.cueAfter(frame: -1)?.label == "Opening" && show.cueAtOrBefore(frame: 0)?.label == "Opening")
            #expect(show.cueAfter(frame: 0)?.label == "Verse")
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: url) }
            try show.save(to: url); #expect(try CueShow.load(from: url) == show)
            var engine = ChaseEngine(); _ = engine.arm(.follow)
            let opening = (0...4).flatMap { engine.receive(frame: $0, now: Double($0) / rate.fps, show: show) }
            #expect(opening.map(\.label) == ["Opening"])
            let later = (5...300).flatMap { engine.receive(frame: $0, now: Double($0) / rate.fps, show: show) }
            #expect(later.map(\.label) == ["Verse"])
            show.cues[1].frame = rate.framesPerDay - 1; show.playbackOffsetFrames = 3
            #expect(throws: (any Error).self) { try show.validate() }
        }
    }
    @Test func multipleLimitedCuesStillChaseOnlyTheLatestAndCountdownUsesFloor() throws {
        var show = CueShow(cues: [Cue(label: "Opening", frame: 0, target: target), Cue(label: "Later opening", frame: 2, target: target), Cue(label: "Verse", frame: 300, target: target)])
        show.playbackOffsetFrames = -3; try show.validate()
        #expect(show.cueAtOrBefore(frame: 0)?.label == "Later opening")
        #expect(show.nextCueCountdown(at: 0) == "00:09.9")
        #expect(show.zeroLimitedCueCount == 2)
    }
}

extension RecordingWorkflowTests {
    /// The real audio-frame ingestion path, with steady sample positions and
    /// actual host timing, exercises the two-second detector and API event stream.
    @Test func externalStartupRecordsInitialSlideAndEarlyClicksAtOriginalTimes() async throws {
        for rate in [FrameRate.fps30, .fps2997Drop] {
            let port = try #require(ProcessInfo.processInfo.environment["PROCUE_TEST_RECORDING_PORT"].flatMap(Int.init))
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let model = AppModel(recoveryDirectory: directory)
            let fixture = ProPresenterClient(port: port)
            defer { model.shutdown(); fixture.close(); try? FileManager.default.removeItem(at: directory) }
            _ = try await fixture.request("/fixture/reset")
            model.port = String(port); model.connect()
            try await waitFor { model.streamReady && model.selectionReady && model.currentSlideIndex == 0 }
            let presentation = try #require(model.presentation)
            if rate.isDrop {
                try await fixture.trigger(presentation.target(at: 2))
                try await waitFor { model.currentSlideIndex == 2 }
            }
            model.setDryRun(false); model.inputRunning = true
            model.setPlaybackOffset(-3); model.arm(.record)
            #expect(model.recordStartingSlide && model.isArmed && model.waitingForTimecode)
            for index in 0..<72 {
                let frame = testLTCFrame(index: index, rate: rate, hostTime: pc_host_seconds())
                model.receiveLTCFrame(frame, now: frame.hostSeconds)
                if [5, 12, 30].contains(index) {
                    let slide = index == 5 ? 0 : index == 12 ? 1 : 2
                    try await fixture.trigger(presentation.target(at: slide))
                    try await waitFor { model.currentSlideIndex == slide }
                    #expect(model.show.cues.isEmpty) // Nothing committed before rate verification.
                    #expect(model.recordingReceipt == nil) // The compact monitor cannot claim these are captured yet.
                }
                try await Task.sleep(nanoseconds: UInt64(1_000_000_000 / rate.fps))
            }
            #expect(model.show.rate == rate && model.show.cues.map(\.frame) == [0, 12, 30])
            #expect(model.show.cues.map(\.target.slideIndex) == [0, 1, 2] && model.errorMessage == nil)
            #expect(model.recordingReceipt?.count == 3 && model.lastRecordedCue?.frame == 30)
            let triggers = try JSONDecoder().decode([Int].self, from: await fixture.request("/fixture/triggers"))
            #expect(triggers == (rate.isDrop ? [2, 0, 1, 2] : [0, 1, 2])) // Starting cue adds no output command.
            model.stop(); let recorded = model.show
            #expect(model.editHistory.undoEntries.filter { $0.name == "Record Cues" }.count == 1)
            model.undoShowEdit(); #expect(model.show.cues.isEmpty)
            model.redoShowEdit(); #expect(model.show == recorded)
        }
    }
    @Test func startingSlideCanBeDisabledAndManualFirstSlideStillRecords() async throws {
        let port = try #require(ProcessInfo.processInfo.environment["PROCUE_TEST_RECORDING_PORT"].flatMap(Int.init))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = AppModel(recoveryDirectory: directory); let fixture = ProPresenterClient(port: port)
        defer { model.shutdown(); fixture.close(); try? FileManager.default.removeItem(at: directory) }
        _ = try await fixture.request("/fixture/reset")
        model.port = String(port); model.connect()
        try await waitFor { model.streamReady && model.selectionReady }
        model.recordStartingSlide = false; model.changeTimecodeSource(.internalClock); model.arm(.record); model.toggleClock()
        try await waitFor { model.locked }
        #expect(model.show.cues.isEmpty)
        model.triggerSlide(try #require(model.presentation?.slides.first))
        #expect(model.show.cues.map(\.target.slideIndex) == [0])
    }
    @Test func freshSelectionUsesEnabledArrangementSlideAndDoesNotRepeatAfterDropout() async throws {
        let port = try #require(ProcessInfo.processInfo.environment["PROCUE_TEST_RECORDING_PORT"].flatMap(Int.init))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = AppModel(recoveryDirectory: directory); let fixture = ProPresenterClient(port: port)
        defer { model.shutdown(); fixture.close(); try? FileManager.default.removeItem(at: directory) }
        _ = try await fixture.request("/fixture/reset")
        model.port = String(port); model.connect()
        try await waitFor { model.streamReady && model.selectionReady }
        let old = try #require(model.presentation)
        model.changeTimecodeSource(.internalClock)
        _ = try await fixture.request("/fixture/focus-second")
        model.presentation = old // Deliberately reproduce stale selection polling.
        model.arm(.record); model.toggleClock()
        try await waitFor { model.show.cues.count == 1 }
        let opening = model.show.cues[0]
        #expect(opening.target.presentationName == "Next song" && opening.target.arrangementName == "CPXmas")
        #expect(opening.target.slideIndex == 1 && opening.frame == 0) // Skip disabled opening; selected arrangement retained.
        model.toggleClock(); try await Task.sleep(nanoseconds: 300_000_000)
        model.toggleClock(); try await waitFor { model.locked }
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(model.show.cues == [opening])
        model.toggleClock()
        _ = try await fixture.request("/fixture/focus-first")
        model.toggleClock(); try await waitFor { model.show.cues.count == 2 }
        #expect(model.show.cues[1].target.presentationID == old.id.uuid)
        let triggers = try JSONDecoder().decode([Int].self, from: await fixture.request("/fixture/triggers"))
        #expect(triggers.isEmpty && model.errorMessage == nil)
    }
    @Test func takeoverDiscardsUnverifiedStartingCueAndBufferedClicks() async throws {
        let port = try #require(ProcessInfo.processInfo.environment["PROCUE_TEST_RECORDING_PORT"].flatMap(Int.init))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = AppModel(recoveryDirectory: directory); let fixture = ProPresenterClient(port: port)
        defer { model.shutdown(); fixture.close(); try? FileManager.default.removeItem(at: directory) }
        _ = try await fixture.request("/fixture/reset")
        model.port = String(port); model.connect()
        try await waitFor { model.streamReady && model.selectionReady }
        let presentation = try #require(model.presentation)
        model.inputRunning = true; model.arm(.record)
        for index in 0..<72 {
            let frame = testLTCFrame(index: index, rate: .fps30, hostTime: pc_host_seconds())
            model.receiveLTCFrame(frame, now: frame.hostSeconds)
            if index == 12 {
                try await fixture.trigger(presentation.target(at: 1))
                try await waitFor { model.currentSlideIndex == 1 }
                model.manualTakeover(bringProPresenterForward: false)
            }
            try await Task.sleep(nanoseconds: 33_333_333)
        }
        #expect(model.show.cues.isEmpty && model.manualTakeoverActive && !model.isArmed)
    }
}

func testLTCFrame(index: Int, rate: FrameRate, hostTime: Double, startFrame: Int = 0) -> PCFrame {
    let tc = Timecode(frameNumber: startFrame + index, rate: rate.ltcRate)
    return PCFrame(hours: Int32(tc.hours), minutes: Int32(tc.minutes), seconds: Int32(tc.seconds), frames: Int32(tc.frames),
        dropFrame: rate.isDrop ? 1 : 0, reverse: 0, hostSeconds: hostTime, measuredFPS: rate.ltcRate.fps,
        sampleStart: Int64((Double(index) * 48000 / rate.ltcRate.fps).rounded()),
        sampleEnd: Int64((Double(index + 1) * 48000 / rate.ltcRate.fps).rounded()) - 1, sampleRate: 48000)
}

import Foundation
import Testing
@testable import ProCueCore
@testable import ProCue

struct LiveShowTests {
    let a = SlideTarget(presentationID: "773A1322-AF64-4A04-B471-71DA0D553489", presentationName: "Song A", slideIndex: 0)
    let b = SlideTarget(presentationID: "11111111-1111-4111-8111-111111111111", presentationName: "Song B", slideIndex: 1)

    @Test func followsNineThenEighteenThenTenWithoutRunningInterveningSongs() throws {
        for rate in FrameRate.allCases {
            func frame(_ hour: Int) throws -> Int { try Timecode(String(format: "%02d:00:00:00", hour), rate: rate).frameNumber }
            let show = try CueShow(rate: rate, cues: [9, 10, 18].flatMap { hour in
                [Cue(label: "\(hour) opening", frame: try frame(hour), target: a),
                 Cue(label: "\(hour) next", frame: try frame(hour) + 10, target: b)]
            })
            var engine = ChaseEngine(); _ = engine.arm(.follow)
            var sent: [String] = []
            for (position, hour) in [9, 18, 10].enumerated() {
                let start = try frame(hour)
                for offset in 0...12 {
                    sent += engine.receive(frame: start + offset, now: Double(position) + Double(offset) / rate.fps, show: show).map(\.label)
                }
                #expect(engine.mode == .follow && engine.locked)
            }
            #expect(sent == ["9 opening", "9 next", "18 opening", "18 next", "10 opening", "10 next"])
        }
    }

    @Test func userTimecodeLossExampleRestoresOneCueThenContinues() throws {
        for rate in [FrameRate.fps30, .fps2997Drop] {
            func frame(_ text: String) throws -> Int { try Timecode(text, rate: rate).frameNumber }
            let show = try CueShow(rate: rate, cues: [
                Cue(label: "Before loss", frame: frame("01:15:35:10"), target: a),
                Cue(label: "Missed 1", frame: frame("01:16:00:02"), target: a),
                Cue(label: "Missed 2", frame: frame("01:17:00:05"), target: a),
                Cue(label: "Restore", frame: frame("01:17:55:00"), target: b),
                Cue(label: "Next", frame: frame("01:18:16:00"), target: b)
            ])
            var engine = ChaseEngine(); _ = engine.arm(.follow)
            let start = try frame("01:15:35:08")
            let initial = (0...3).flatMap { engine.receive(frame: start + $0, now: Double($0) / rate.fps, show: show) }
            #expect(initial.map(\.label) == ["Before loss"])
            engine.watchdog(now: 2)
            #expect(engine.mode == .follow && !engine.locked)
            let resume = try frame("01:18:15:05")
            let restored = (0...3).flatMap { engine.receive(frame: resume + $0, now: 3 + Double($0) / rate.fps, show: show) }
            #expect(restored.map(\.label) == ["Restore"])
            let next = try frame("01:18:16:00")
            let following = ((resume + 4)...next).flatMap { engine.receive(frame: $0, now: 3 + Double($0 - resume) / rate.fps, show: show) }
            #expect(following.map(\.label) == ["Next"])
        }
    }

    @Test func chaseHonorsOffsetDisabledCuesAndSameTimeOrder() {
        var show = CueShow(cues: [Cue(label: "First", frame: 10, target: a), Cue(label: "Last", frame: 10, target: b), Cue(label: "Disabled", frame: 15, target: a, enabled: false)])
        show.playbackOffsetFrames = 5
        #expect(show.cueAtOrBefore(frame: 14) == nil)
        #expect(show.cueAtOrBefore(frame: 15)?.label == "Last")
        #expect(show.cueAtOrBefore(frame: 20)?.label == "Last")
    }

    @Test func autoSectionsAndCountdownTrackPlayback() {
        var show = CueShow(cues: [Cue(label: "A1", frame: 300, target: a), Cue(label: "A2", frame: 600, target: a), Cue(label: "B1", frame: 900, target: b), Cue(label: "B2", frame: 1200, target: b)])
        let sections = show.cueSections
        #expect(show.expandedSections(at: 0) == [sections[0].id])
        #expect(show.expandedSections(at: 450) == [sections[0].id])
        #expect(show.expandedSections(at: 601) == [sections[1].id])
        #expect(show.expandedSections(at: 901) == [sections[1].id])
        #expect(show.expandedSections(at: 1201).isEmpty)
        #expect(show.nextCueCountdown(at: 270) == "00:01.0")
        show.playbackOffsetFrames = 30
        #expect(show.nextCueCountdown(at: 270) == "00:02.0")
        #expect(show.nextCueCountdown(at: 1230) == nil)
        let fractional = CueShow(rate: .fps2997Drop, cues: [Cue(label: "A", frame: 300, target: a)])
        #expect(fractional.nextCueCountdown(at: 0) == "00:10.1")
    }

    @Test func duplicateRecordingGuardUsesOriginalRanges() {
        let show = CueShow(cues: [Cue(label: "A1", frame: 100, target: a), Cue(label: "A2", frame: 200, target: a), Cue(label: "B", frame: 300, target: b)])
        var guarder = RecordingRangeGuard(); guarder.begin(show: show)
        #expect(guarder.conflict(at: 99) == nil)
        #expect(guarder.conflict(at: 99, lookahead: 1)?.song == "Song A")
        let overlap = guarder.conflict(at: 150)!
        guarder.approve(overlap)
        #expect(guarder.conflict(at: 150) == nil)
        #expect(guarder.conflict(at: 300)?.song == "Song B")
        guarder.begin(show: show)
        #expect(guarder.conflict(at: 150) != nil)
    }

    @Test func knownLTCRateReacquiresUnderOneSecondButRejectsChangedRate() {
        for rate in FrameRate.ltcRates {
            var detector = LTCFrameRateDetector()
            let sampleRate = 48_000.0
            var sample: Int64 = 0
            func feed(_ rate: FrameRate, count: Int) -> FrameRate? {
                let start = sample
                var result: FrameRate?
                for n in 1...count {
                    let end = start + Int64((Double(n) * sampleRate / rate.fps).rounded())
                    result = detector.observe(sampleStart: sample, sampleEnd: end - 1, sampleRate: sampleRate, dropFrame: rate.isDrop)
                    sample = end
                }
                return result
            }
            #expect(feed(rate, count: 70) == rate)
            detector.reset(preservingRate: true); sample += 48_000 * 60
            #expect(feed(rate, count: 12) == rate)
            detector.reset(preservingRate: true); sample += 48_000
            let other: FrameRate = rate == .fps25 ? .fps30 : .fps25
            #expect(feed(other, count: 12) == nil)
            #expect(feed(other, count: 70) == other)
        }
    }
}

@MainActor struct LiveControlModelTests {
    @Test func lockGuardsEveryCueMutationAndManualTakeoverLatches() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = AppModel(recoveryDirectory: directory)
        let wasPinned = model.alwaysOnTop
        defer { model.alwaysOnTop = wasPinned; model.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let target = SlideTarget(presentationID: "773A1322-AF64-4A04-B471-71DA0D553489", presentationName: "Song", slideIndex: 0)
        model.show = CueShow(cues: [Cue(label: "Cue", frame: 300, target: target)])
        model.selectedCue = model.show.cues[0].id
        let original = model.show
        model.setShowLocked(true)
        model.deleteSelected(); model.renameShow("Changed"); model.setPlaybackOffset(10)
        var edit = original.cues[0]; edit.label = "Changed"
        model.updateCue(edit); model.newShow(); model.openShow(directory.appendingPathComponent("missing.procue"))
        expectThrows(try model.addManualCue(timecode: "00:00:01:00", label: "New", slideNumber: 1, destination: ManualCueDestination(target: target)))
        #expect(model.show == original && !model.canRecord && !model.canEditShow)
        model.changeTimecodeSource(.internalClock)
        #expect(model.canFollow)
        model.arm(.follow)
        model.alwaysOnTop = true
        model.manualTakeover(bringProPresenterForward: false)
        #expect(model.manualTakeoverActive && !model.isArmed && !model.alwaysOnTop)
        #expect(!model.canFollow && !model.canRecord && !model.canNavigateSlides)
        model.arm(.follow)
        #expect(!model.isArmed)
        model.enableAutomation()
        #expect(!model.manualTakeoverActive && model.mode == .follow && !model.alwaysOnTop)
        #expect(model.showLocked && model.show == original)
        model.stop()
        model.setShowLocked(false)
        #expect(model.canEditShow)
    }

    @Test func enablingAfterTakeoverArmsBeforeLTCAndExplainsMissingPrerequisites() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = AppModel(recoveryDirectory: directory)
        let wasPinned = model.alwaysOnTop
        defer { model.inputRunning = false; model.alwaysOnTop = wasPinned; model.shutdown(); try? FileManager.default.removeItem(at: directory) }
        model.show = CueShow(cues: [Cue(label: "Cue", frame: 300, target: SlideTarget(presentationID: "773A1322-AF64-4A04-B471-71DA0D553489", presentationName: "Song", slideIndex: 0))])
        model.manualTakeover(bringProPresenterForward: false)
        model.enableAutomation()
        #expect(model.manualTakeoverActive && !model.isArmed)
        #expect(model.errorMessage?.contains("Start LTC Input") == true)
        model.errorMessage = nil
        model.inputRunning = true
        model.enableAutomation()
        #expect(!model.manualTakeoverActive && model.mode == .follow && model.waitingForTimecode)
        #expect(!model.alwaysOnTop && model.errorMessage == nil)
        model.manualTakeover(bringProPresenterForward: false)
        model.dryRun = false
        model.enableAutomation()
        #expect(model.manualTakeoverActive && !model.isArmed)
        #expect(model.errorMessage?.contains("Connect ProPresenter") == true)
        model.dryRun = true
        model.show.cues = []
        model.enableAutomation()
        #expect(model.manualTakeoverActive && !model.isArmed)
        #expect(model.errorMessage?.contains("no enabled cues") == true)
    }
}

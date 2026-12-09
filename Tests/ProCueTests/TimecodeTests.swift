import Testing
import Foundation
@testable import ProCueCore

struct TimecodeTests {
    @Test func testDropFrameMinuteBoundaries() throws {
        expectEqual(try Timecode("00:00:59;29", rate: .fps2997Drop).frameNumber + 1,
                       try Timecode("00:01:00;02", rate: .fps2997Drop).frameNumber)
        expectEqual(try Timecode("00:09:59;29", rate: .fps2997Drop).frameNumber + 1,
                       try Timecode("00:10:00;00", rate: .fps2997Drop).frameNumber)
        expectEqual(try Timecode("01:00:00;00", rate: .fps2997Drop).frameNumber, 107_892)
        expectThrows(try Timecode("00:01:00;00", rate: .fps2997Drop))
        expectThrows(try Timecode("00:01:00;01", rate: .fps2997Drop))
    }
    @Test func testWholeDayRoundTripIncludingBothDropRates() throws {
        for rate in [FrameRate.fps30, .fps2997Drop, .fps5994Drop] {
            for frame in 0..<rate.framesPerDay {
                expectEqual(Timecode(frameNumber: frame, rate: rate).frameNumber, frame)
            }
        }
    }
    @Test func testAllRatesAtBoundaries() throws {
        for rate in FrameRate.allCases {
            for frame in [0, 1, rate.nominal - 1, rate.nominal, rate.framesPerDay - 1] {
                let tc = Timecode(frameNumber: frame, rate: rate)
                expectEqual(try Timecode(tc.description, rate: rate), tc)
            }
            expectEqual(Timecode(frameNumber: rate.framesPerDay, rate: rate).description, rate.isDrop ? "00:00:00;00" : "00:00:00:00")
        }
    }
    @Test func testInvalidLabels() {
        for label in ["24:00:00:00", "01:60:00:00", "01:00:60:00", "01:00:00:30", "1:2:3:4", "00:00:00:-1", "00:00::00:00"] {
            expectThrows(try Timecode(label, rate: .fps30))
        }
        expectThrows(try Timecode("01:00:00:24", rate: .fps24))
    }
}

struct ChaseEngineTests {
    let target = SlideTarget(presentationID: "773A1322-AF64-4A04-B471-71DA0D553489", presentationName: "Test", slideIndex: 0)
    func fixture() -> CueShow { CueShow(cues: [Cue(label: "One", frame: 105, target: target), Cue(label: "Two", frame: 107, target: target)]) }
    func lock(_ engine: inout ChaseEngine, show: CueShow) {
        for frame in 100...102 { _ = engine.receive(frame: frame, now: Double(frame - 100) / 30, show: show) }
    }
    @Test func testCanArmBeforeLockAndDoesNotFireOnArm() {
        var engine = ChaseEngine(); let show = fixture()
        expectTrue(engine.arm(.follow)); lock(&engine, show: show)
        expectTrue(engine.locked); expectTrue(engine.arm(.follow))
        expectTrue(engine.receive(frame: 102, now: 0.07, show: show).isEmpty)
        expectEqual(engine.receive(frame: 105, now: 0.16, show: show).map(\.label), ["One"])
        expectTrue(engine.receive(frame: 105, now: 0.17, show: show).isEmpty)
        expectEqual(engine.receive(frame: 107, now: 0.23, show: show).map(\.label), ["Two"])
    }
    @Test func testSeekAndReverseWaitWithoutCatchup() {
        for destination in [10, 300, 0] {
            var engine = ChaseEngine(); let show = fixture(); lock(&engine, show: show); _ = engine.arm(.follow)
            expectTrue(engine.receive(frame: destination, now: 0.1, show: show).isEmpty)
            expectEqual(engine.mode, .follow); expectFalse(engine.locked)
        }
    }
    @Test func testLossAndFrozenFramesStayArmed() {
        var engine = ChaseEngine(); let show = fixture(); lock(&engine, show: show); _ = engine.arm(.record)
        for instant in [0.1, 0.2, 0.3] { _ = engine.receive(frame: 102, now: instant, show: show) }
        engine.watchdog(now: 0.32)
        expectEqual(engine.mode, .record); expectFalse(engine.locked)
        _ = engine.receive(frame: 105, now: 0.4, show: show)
        expectEqual(engine.mode, .record)
    }
    @Test func testDisabledOffsetAndStableSameTimeOrder() {
        var engine = ChaseEngine()
        var show = CueShow(cues: [Cue(label: "A", frame: 107, target: target), Cue(label: "B", frame: 107, target: target), Cue(label: "Disabled", frame: 107, target: target, enabled: false)])
        show.playbackOffsetFrames = -2
        lock(&engine, show: show); _ = engine.arm(.follow)
        _ = engine.receive(frame: 103, now: 0.1, show: show)
        expectEqual(engine.receive(frame: 105, now: 0.16, show: show).map(\.label), ["A", "B"])
    }
    @Test func testRearmOnlyFiresFutureCues() {
        var engine = ChaseEngine(); let show = fixture(); lock(&engine, show: show); _ = engine.arm(.follow)
        _ = engine.receive(frame: 105, now: 0.16, show: show)
        engine.stop(); _ = engine.arm(.follow)
        expectEqual(engine.receive(frame: 107, now: 0.23, show: show).map(\.label), ["Two"])
    }
    @Test func testMidnightWaitsForLock() {
        var engine = ChaseEngine(); let show = fixture()
        for frame in (show.rate.framesPerDay - 3)..<show.rate.framesPerDay { _ = engine.receive(frame: frame, now: Double(frame - show.rate.framesPerDay + 3) / 30, show: show) }
        _ = engine.arm(.follow)
        expectTrue(engine.receive(frame: 0, now: 0.1, show: show).isEmpty)
        expectEqual(engine.mode, .follow)
        expectFalse(engine.locked)
    }
    @Test func testShowRoundtripAndValidation() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".procue")
        defer { try? FileManager.default.removeItem(at: url) }
        let show = fixture(); try show.save(to: url); expectEqual(try CueShow.load(from: url), show)
        var invalid = show; invalid.schemaVersion = 99; expectThrows(try invalid.validate())
        invalid = show; invalid.cues.append(invalid.cues[0]); expectThrows(try invalid.validate())
        invalid = show; invalid.playbackOffsetFrames = Int.min; expectThrows(try invalid.validate())
        invalid = show; invalid.cues[0].target.presentationID = "../../clear"; expectThrows(try invalid.validate())
    }
}

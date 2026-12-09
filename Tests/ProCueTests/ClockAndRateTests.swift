import Foundation
import Testing
@testable import ProCueCore

struct ClockAndRateTests {
    @Test func internalClockUsesElapsedTimeAtEveryRate() {
        for rate in FrameRate.allCases {
            var clock = InternalTimecodeClock()
            clock.locate(frame: rate.nominal * 3600, rate: rate)
            clock.start(now: 100)
            // Polling irregularly does not change elapsed time or accumulate timer error.
            for instant in [100.01, 100.17, 103.891, 3721.567] {
                let expected = (rate.nominal * 3600 + Int(((instant - 100) * rate.fps).rounded(.down))) % rate.framesPerDay
                expectEqual(clock.frame(now: instant, rate: rate), expected)
            }
            clock.start(now: 4000) // Already running: must not reset the epoch.
            expectEqual(clock.frame(now: 4100, rate: rate), (rate.nominal * 3600 + Int(4000 * rate.fps)) % rate.framesPerDay)
        }
    }
    @Test func pauseResumeLocateAndMidnight() {
        for rate in FrameRate.allCases {
            var clock = InternalTimecodeClock()
            clock.start(now: 0)
            clock.pause(now: 0.017, rate: rate)
            let paused = clock.frame(now: 0.017, rate: rate)
            expectEqual(clock.frame(now: 1000, rate: rate), paused)
            expectFalse(clock.isRunning)
            clock.start(now: 1000)
            expectEqual(clock.frame(now: 1000.1, rate: rate), Int(0.117 * rate.fps))
            clock.locate(frame: rate.framesPerDay - 1, rate: rate)
            expectFalse(clock.isRunning)
            clock.start(now: 2000)
            expectEqual(clock.frame(now: 2000 + 1.1 / rate.fps, rate: rate), 0)
        }
    }
    @Test func sixtyDropMinuteAndHourBoundaries() throws {
        expectEqual(try Timecode("00:00:59;59", rate: .fps5994Drop).frameNumber + 1,
                    try Timecode("00:01:00;04", rate: .fps5994Drop).frameNumber)
        expectEqual(try Timecode("00:09:59;59", rate: .fps5994Drop).frameNumber + 1,
                    try Timecode("00:10:00;00", rate: .fps5994Drop).frameNumber)
        expectEqual(try Timecode("01:00:00;00", rate: .fps5994Drop).frameNumber, 215_784)
        for frame in 0...3 { expectThrows(try Timecode(hours: 0, minutes: 1, seconds: 0, frames: frame, rate: .fps5994Drop)) }
    }
    @Test func highRatesMapPairedLTCWordsAcrossDropBoundaries() throws {
        for rate in FrameRate.allCases where rate.nominal > 30 {
            for n in [0, 1, 1797, 1798, 1799, 1800, 17981, 17982, rate.ltcRate.framesPerDay - 1] {
                let tc = Timecode(frameNumber: n, rate: rate.ltcRate)
                let mapped = try rate.frameNumberFromLTC(hours: tc.hours, minutes: tc.minutes, seconds: tc.seconds, frames: tc.frames)
                expectEqual(mapped, n * 2)
                let high = Timecode(frameNumber: mapped, rate: rate)
                expectEqual(high.hours, tc.hours); expectEqual(high.minutes, tc.minutes)
                expectEqual(high.seconds, tc.seconds); expectEqual(high.frames, tc.frames * 2)
            }
        }
    }
    @Test func internalClockDrivesCuesAtEveryRateWithoutCatchupAfterStall() {
        for rate in FrameRate.allCases {
            let target = SlideTarget(presentationID: "773A1322-AF64-4A04-B471-71DA0D553489", presentationName: "Test", slideIndex: 0)
            let show = CueShow(rate: rate, cues: [Cue(label: "First", frame: 5, target: target), Cue(label: "Later", frame: 10, target: target)])
            var clock = InternalTimecodeClock(); clock.start(now: 0)
            var engine = ChaseEngine()
            for frame in 0...3 { _ = engine.receive(frame: clock.frame(now: (Double(frame) + 0.1) / rate.fps, rate: rate), now: Double(frame) / rate.fps, show: show) }
            expectTrue(engine.arm(.follow))
            expectEqual(engine.receive(frame: clock.frame(now: 5.1 / rate.fps, rate: rate), now: 5 / rate.fps, show: show).map(\.label), ["First"])
            expectTrue(engine.receive(frame: clock.frame(now: 1, rate: rate), now: 1, show: show).isEmpty)
            expectEqual(engine.mode, .follow)
            expectFalse(engine.locked)
        }
    }
    @Test func detectionRejectsAmbiguityAndResetsOnDiscontinuities() {
        var detector = LTCFrameRateDetector()
        var sample: Int64 = 0
        func feed(_ fps: Double, drop: Bool = false, count: Int = 100) -> Set<FrameRate> {
            var detected = Set<FrameRate>()
            let start = sample
            for n in 1...count {
                let end = start + Int64((Double(n) * 48_000 / fps).rounded())
                if let rate = detector.observe(sampleStart: sample, sampleEnd: end - 1, sampleRate: 48_000, dropFrame: drop) { detected.insert(rate) }
                sample = end
            }
            return detected
        }
        expectEqual(feed(30), [.fps30])
        sample += 48000 // Silence or a missing word must discard previous confidence.
        expectTrue(feed(30, count: 30).isEmpty)
        expectEqual(feed(30), [.fps30])
        expectTrue(feed(30, drop: true, count: 100).isEmpty) // 30 fps with DF flag is inconsistent.
        detector.reset()
        expectTrue(feed((30 + 30_000.0 / 1001) / 2).isEmpty)
        detector.reset()
        expectEqual(feed(24), [.fps24])
        expectTrue(feed(25, count: 30).isEmpty)
        expectEqual(feed(25), [.fps25])
    }
    @Test func allRatesPersistInShowFiles() throws {
        for rate in FrameRate.allCases {
            let show = CueShow(rate: rate)
            let restored = try JSONDecoder().decode(CueShow.self, from: JSONEncoder().encode(show))
            try restored.validate()
            expectEqual(restored.rate, rate)
        }
    }
}

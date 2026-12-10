import Foundation
import Testing
@testable import ProCueCore
@testable import ProCue

struct TimelineGridTests {
    @Test func musicalGridUsesRealTimeWithoutAccumulatingRoundingError() throws {
        for rate in FrameRate.allCases {
            let origin = try Timecode("09:00:00:00", rate: rate).frameNumber
            for subdivision in NoteSubdivision.allCases {
                let grid = TimelineGridSettings(bpm: 123.45, originFrame: origin, subdivision: subdivision)
                for step in [-7, 0, 1, 39, 251, 1000] {
                    let frame = grid.frame(atStep: step, rate: rate)
                    let ideal = Double(origin) + Double(step) * 60 / 123.45 * subdivision.quarterNotes(beatsPerBar: 4) * rate.fps
                    #expect(abs(Double(frame) - ideal) <= 0.50001)
                    #expect(try grid.snappedFrame(frame, rate: rate, upperBound: rate.framesPerDay - 1) == frame)
                    #expect(try Timecode(Timecode(frameNumber: frame, rate: rate).description, rate: rate).frameNumber == frame)
                }
            }
        }
    }
    @Test func gridNudgesUseAdjacentLinesAndStayInsideTheDay() throws {
        let grid = TimelineGridSettings(bpm: 120, originFrame: 3)
        #expect(try grid.snappedFrame(25, rate: .fps30, upperBound: 100) == 18)
        #expect(try grid.snappedFrame(27, rate: .fps30, upperBound: 100) == 33)
        #expect(try grid.nudgedFrame(18, direction: 1, rate: .fps30, upperBound: 100) == 33)
        #expect(try grid.nudgedFrame(18, direction: -1, rate: .fps30, upperBound: 100) == 3)
        #expect(try grid.nudgedFrame(25, direction: -1, rate: .fps30, upperBound: 100) == 18)
        #expect(try grid.nudgedFrame(25, direction: 1, rate: .fps30, upperBound: 100) == 33)
        #expect(try grid.snappedFrame(-500, rate: .fps30, upperBound: 100) == 3)
        #expect(try grid.snappedFrame(500, rate: .fps30, upperBound: 100) == 93)
        #expect(throws: (any Error).self) { try grid.nudgedFrame(3, direction: -1, rate: .fps30, upperBound: 100) }
        #expect(throws: (any Error).self) { try grid.nudgedFrame(93, direction: 1, rate: .fps30, upperBound: 100) }
    }
    @Test func fractionalTripletsAndBarLengthAreAbsolute() throws {
        let grid = TimelineGridSettings(bpm: 137, originFrame: 100, subdivision: .eighthTriplet)
        #expect(grid.frame(atStep: 9000, rate: .fps2997Drop) == 100 + Int((3000.0 * 60 / 137 * FrameRate.fps2997Drop.fps).rounded()))
        let three = TimelineGridSettings(bpm: 120, originFrame: 0, beatsPerBar: 3, subdivision: .bar)
        #expect(three.frame(atStep: 2, rate: .fps30) == 90)
        for bpm in [Double.nan, .infinity, -1, 0, 19, 401] {
            #expect(throws: (any Error).self) { try TimelineGridSettings(bpm: bpm, originFrame: 0).validate(rate: .fps30) }
        }
        #expect(throws: (any Error).self) { try TimelineGridSettings(originFrame: -1).validate(rate: .fps30) }
        #expect(throws: (any Error).self) { try TimelineGridSettings(originFrame: 0, beatsPerBar: 0).validate(rate: .fps30) }
    }
}

@MainActor struct TimelineEditingTests {
    let target = SlideTarget(presentationID: "773A1322-AF64-4A04-B471-71DA0D553489", presentationName: "Song A", slideIndex: 1)
    func withModel(_ body: (AppModel, URL) throws -> Void) throws {
        let suite = UUID().uuidString, directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaults = UserDefaults(suiteName: suite)!
        let model = AppModel(recoveryDirectory: directory, preferences: defaults)
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
        try body(model, directory)
    }
    @Test func slipMovePinsOriginMovesOnlyOneCueAndUndoesAsOneEdit() throws {
        try withModel { model, _ in
            let first = Cue(label: "Opening", frame: 300, target: target)
            let second = Cue(label: "Verse", frame: 600, target: target)
            let original = CueShow(cues: [first, second]); model.show = original
            #expect(model.timelineEditMode == .slip)
            try model.moveTimelineCue(first, to: 333, rate: .fps30)
            #expect(model.show.cues.map(\.frame) == [333, 600])
            #expect(model.show.cues[0].target == first.target && model.show.cues[0].id == first.id)
            #expect(model.show.timelineGrid(for: target).originFrame == 300)
            #expect(model.editHistory.undoEntries.count == 1 && model.undoTitle == "Undo Move Cue")
            let moved = model.show
            model.undoShowEdit(); #expect(model.show == original)
            model.redoShowEdit(); #expect(model.show == moved)
            try model.moveTimelineCue(moved.cues[0], to: 630, rate: .fps30)
            #expect(model.show.sortedCues.map(\.id) == [second.id, first.id])
            #expect(model.show.timelineGrid(for: target).originFrame == 300)
        }
    }
    @Test func staleDragCollisionBoundariesAndTransportLocksRejectChanges() throws {
        try withModel { model, _ in
            let first = Cue(label: "A", frame: 10, target: target), second = Cue(label: "B", frame: 20, target: target)
            model.show = CueShow(cues: [first, second])
            let original = model.show
            for frame in [-1, 20, model.show.rate.framesPerDay] {
                #expect(throws: (any Error).self) { try model.moveTimelineCue(first, to: frame, rate: .fps30) }
                #expect(model.show == original)
            }
            model.setShowLocked(true)
            #expect(throws: (any Error).self) { try model.moveTimelineCue(first, to: 12, rate: .fps30) }
            model.setShowLocked(false); model.changeTimecodeSource(.internalClock); model.arm(.follow)
            #expect(throws: (any Error).self) { try model.moveTimelineCue(first, to: 12, rate: .fps30) }
            model.slideControlsVisible = false
            model.layout = .workspace
            model.slideControlsVisible = true
            model.layout = .timeline
            #expect(model.mode == .follow && model.show == original)
            model.stop(); try model.moveTimelineCue(first, to: 12, rate: .fps30)
            #expect(throws: (any Error).self) { try model.moveTimelineCue(first, to: 14, rate: .fps30) }
            #expect(throws: (any Error).self) { try model.moveTimelineCue(model.show.cues[0], to: 14, rate: .fps25) }
            model.show.playbackOffsetFrames = 10
            #expect(throws: (any Error).self) { try model.moveTimelineCue(model.show.cues[0], to: FrameRate.fps30.framesPerDay - 5, rate: .fps30) }
        }
    }
    @Test func perOccurrenceGridPersistsAndWholeSongShiftMovesBeatOne() throws {
        try withModel { model, directory in
            var reprise = target; reprise.arrangementID = UUID().uuidString
            model.show = CueShow(cues: [Cue(label: "A", frame: 324450, target: target), Cue(label: "Reprise", frame: 324600, target: reprise)])
            let a = TimelineGridSettings(bpm: 98.5, originFrame: 324000, beatsPerBar: 3, subdivision: .eighthTriplet)
            let b = TimelineGridSettings(bpm: 150, originFrame: 324300, subdivision: .sixteenth)
            try model.saveTimelineGrid(a, target: target); try model.saveTimelineGrid(b, target: reprise)
            #expect(model.timelineSongs.count == 2 && model.show.timelineGrid(for: target) == a && model.show.timelineGrid(for: reprise) == b)
            try model.saveRecoveryForUpdate()
            let restored = try CueShow.load(from: directory.appendingPathComponent("Recovery.procue"))
            #expect(restored == model.show)
            let shifted = try restored.shiftingSong(target.presentationID, from: "03:00:00:00", to: "01:00:00:00")
            #expect(shifted.timelineGrid(for: target).originFrame == 108000)
            #expect(shifted.timelineGrid(for: reprise).originFrame == 108300)
            #expect(shifted.timelineGrid(for: target).bpm == a.bpm)
            model.selectSong(target.presentationID); model.requestSongDeletion()
            model.deleteSong(try #require(model.pendingSongDeletion))
            #expect(model.show.timelineGrids == nil)
            model.undoShowEdit(); #expect(model.show == restored)
        }
    }
    @Test func oldFilesLoadAndSettingGridNeverQuantizesExistingCues() throws {
        try withModel { model, _ in
            let original = CueShow(cues: [Cue(label: "Off beat", frame: 311, target: target)])
            let oldJSON = try JSONEncoder().encode(original)
            #expect(!String(decoding: oldJSON, as: UTF8.self).contains("timelineGrids"))
            model.show = try JSONDecoder().decode(CueShow.self, from: oldJSON)
            try model.saveTimelineGrid(TimelineGridSettings(bpm: 80, originFrame: 0, subdivision: .sixteenth), target: target)
            #expect(model.show.cues == original.cues)
            model.undoShowEdit(); #expect(model.show == original)
        }
    }
}

import Foundation

extension CueShow {
    /// A constant frame delta preserves every cue's relative timing, including drop-frame rates.
    public func shiftingSong(_ presentationID: String, from oldStart: String, to newStart: String) throws -> CueShow {
        let from = try Timecode(oldStart, rate: rate).frameNumber
        let to = try Timecode(newStart, rate: rate).frameNumber
        let delta = to - from
        guard cues.contains(where: { $0.target.presentationID == presentationID }) else {
            throw ProCueError.api("This song has no cues to shift.")
        }
        var result = self
        let keys = Set(cues.filter { $0.target.presentationID == presentationID }.map { $0.target.timelineSongKey })
        for key in keys {
            if var grid = result.timelineGrids?[key] {
                grid.originFrame += delta
                guard (0..<rate.framesPerDay).contains(grid.originFrame) else {
                    throw ProCueError.api("This shift would move the song’s Beat 1 outside the timecode day. Adjust Beat 1 first.")
                }
                result.timelineGrids?[key] = grid
            }
        }
        for index in result.cues.indices where result.cues[index].target.presentationID == presentationID {
            let shifted = result.cues[index].frame + delta
            guard (0..<rate.framesPerDay).contains(shifted),
                  shifted + playbackOffsetFrames < rate.framesPerDay else {
                throw ProCueError.api("This shift would move a cue outside the 24-hour timecode day, including the playback offset. Choose a different start time.")
            }
            result.cues[index].frame = shifted
        }
        try result.validate()
        return result
    }
}

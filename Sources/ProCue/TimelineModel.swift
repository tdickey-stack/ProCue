import Foundation
import ProCueCore

struct TimelineSong: Identifiable {
    let id: String
    let name: String
    let target: SlideTarget
    var cues: [Cue]
}

extension AppModel {
    var timelineSongs: [TimelineSong] {
        var songs: [TimelineSong] = [], indices: [String: Int] = [:]
        for cue in cueListSections.flatMap(\.cues) {
            let key = cue.target.timelineSongKey
            if let index = indices[key] { songs[index].cues.append(cue) }
            else {
                indices[key] = songs.count
                songs.append(TimelineSong(id: key, name: cue.target.presentationName, target: cue.target, cues: [cue]))
            }
        }
        for index in songs.indices { songs[index].cues.sort { $0.frame < $1.frame } }
        return songs
    }
    func moveTimelineCue(_ original: Cue, to frame: Int, rate: FrameRate) throws {
        guard canEditShow else { throw ProCueError.api("Unlock the show and stop Record/Follow before moving cues.") }
        let candidate = try show.movingTimelineCue(original, to: frame, expectedRate: rate)
        guard candidate != show else { return }
        performShowEdit("Move Cue") {
            show = candidate; selectedCue = original.id; resetCueIndicators()
        }
        log("Moved cue to \(Timecode(frameNumber: frame, rate: show.rate).description) · \(original.label)")
    }
    func saveTimelineGrid(_ grid: TimelineGridSettings, target: SlideTarget) throws {
        guard canEditShow else { throw ProCueError.api("Unlock the show and stop Record/Follow before changing the song grid.") }
        guard show.cues.contains(where: { $0.target.timelineSongKey == target.timelineSongKey }) else { throw ProCueError.api("This song no longer has cues.") }
        try grid.validate(rate: show.rate)
        guard show.timelineGrids?[target.timelineSongKey] != grid else { return }
        performShowEdit("Change Song Grid") {
            if show.timelineGrids == nil { show.timelineGrids = [:] }
            show.timelineGrids?[target.timelineSongKey] = grid
        }
    }
}

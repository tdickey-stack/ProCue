import Foundation
import ProCueCore

struct BufferedRecordingAction {
    let target: SlideTarget
    let label: String
    let sample: RecordingClockSample
    let segmentID: UUID
    let isStartingSlide: Bool
    let arrivedDuringAcquisition: Bool
    var frame: Int?
}

/// One opening cue per selected presentation/arrangement/playlist item per take.
/// A short LTC dropout must not add a new opening cue to the middle of a song.
struct RecordingSongIdentity: Hashable {
    let presentationID: String
    let arrangementID: String?
    let playlist: PlaylistReference?
    init(_ target: SlideTarget) {
        presentationID = target.presentationID; arrangementID = target.arrangementID; playlist = target.playlist
    }
}

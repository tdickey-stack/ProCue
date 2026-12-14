import Foundation
import ProCueCore

/// Published only after a cue is committed to the show, never for an output echo
/// or a slide event that is still waiting for timecode verification.
struct RecordingReceipt {
    let cueID: UUID
    let count: Int
    let capturedAt: Date
}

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
        presentationID = target.presentationID.lowercased(); arrangementID = target.arrangementID?.lowercased()
        playlist = target.playlist.map { PlaylistReference(playlistID: $0.playlistID.lowercased(), itemID: $0.itemID.lowercased()) }
    }
    init(_ presentation: Presentation) {
        presentationID = presentation.id.uuid.lowercased(); arrangementID = presentation.arrangementID?.lowercased()
        playlist = presentation.playlist.map { PlaylistReference(playlistID: $0.playlistID.lowercased(), itemID: $0.itemID.lowercased()) }
    }
}

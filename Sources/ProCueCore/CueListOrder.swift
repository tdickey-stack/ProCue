import Foundation

public enum CueListSort: String, CaseIterable, Identifiable, Sendable {
    case playlist, timecode
    public var id: Self { self }
    public var title: String { self == .playlist ? "ProPresenter Playlist Order" : "Timecode Order" }
    public var shortTitle: String { self == .playlist ? "Playlist" : "Timecode" }
}

extension CueShow {
    /// A display-only projection. Playback, recording ranges, and saved cue
    /// timestamps always use the original chronological sequence.
    public func displaySections(sort: CueListSort, playlist: PresentationPlaylist?) -> [CueSection] {
        guard sort == .playlist, let playlist else { return cueSections }
        func referenceKey(_ ref: PlaylistReference) -> String {
            ref.playlistID.lowercased() + "/" + ref.itemID.lowercased()
        }
        let byReference = Dictionary(grouping: playlist.songs.indices, by: { referenceKey(playlist.songs[$0].reference) })
        let byPresentation = Dictionary(grouping: playlist.songs.indices, by: { playlist.songs[$0].presentationID.lowercased() })
        func rank(_ target: SlideTarget) -> Int? {
            let candidates: [Int]
            if let ref = target.playlist {
                // Never attach a removed item or an item from a different playlist
                // to another occurrence just because it uses the same presentation.
                candidates = (byReference[referenceKey(ref)] ?? []).filter {
                    playlist.songs[$0].presentationID.lowercased() == target.presentationID.lowercased()
                }
            } else {
                candidates = (byPresentation[target.presentationID.lowercased()] ?? []).filter {
                    target.arrangementID == nil || playlist.songs[$0].arrangementID.lowercased() == target.arrangementID?.lowercased()
                }
            }
            return candidates.count == 1 ? candidates[0] : nil
        }
        var sections: [(rank: Int?, section: CueSection)] = []
        for cue in sortedCues {
            let order = rank(cue.target)
            if let last = sections.last,
               last.section.presentationID == cue.target.presentationID, last.rank == order,
               (order != nil || (last.section.cues[0].target.playlist == cue.target.playlist &&
                                last.section.cues[0].target.arrangementID == cue.target.arrangementID)) {
                sections[sections.count - 1].section.cues.append(cue)
            } else {
                sections.append((order, CueSection(presentationID: cue.target.presentationID,
                                                  name: cue.target.presentationName, cues: [cue])))
            }
        }
        // Preserve chronological order within each occurrence and among unmatched
        // sections. Every cue remains visible, including disabled and legacy cues.
        return sections.enumerated().sorted {
            let a = $0.element.rank ?? Int.max, b = $1.element.rank ?? Int.max
            return a == b ? $0.offset < $1.offset : a < b
        }.map { $0.element.section }
    }
}

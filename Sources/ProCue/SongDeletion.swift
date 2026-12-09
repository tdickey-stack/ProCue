import Foundation
import ProCueCore

struct SongDeletion {
    let presentationID: String
    let name: String
    let cues: [Cue]
    let sectionCount: Int
    var confirmationMessage: String {
        var message = "Delete all \(cues.count) \(cues.count == 1 ? "cue" : "cues") for “\(name)” from this show?"
        if sectionCount > 1 { message += " This includes all \(sectionCount) appearances of this song in the cue list." }
        message += " Disabled cues are included. The presentation in ProPresenter will not be changed."
        return message
    }
}

extension AppModel {
    var canDeleteSelection: Bool {
        canEditShow && editingCue == nil && shiftingSong == nil && !showingManualCue && (selectedSongID.map { id in show.cues.contains { $0.target.presentationID == id } }
            ?? selectedCue.map { id in show.cues.contains { $0.id == id } } ?? false)
    }
    func selectSong(_ presentationID: String) {
        guard show.cues.contains(where: { $0.target.presentationID == presentationID }) else { return }
        selectedCue = nil
        selectedSongID = presentationID
    }
    func requestSongDeletion() {
        guard canDeleteSelection, let selectedSongID else { return }
        let cues = show.cues.filter { $0.target.presentationID == selectedSongID }
        guard let first = cues.first else { return }
        pendingSongDeletion = SongDeletion(presentationID: selectedSongID, name: first.target.presentationName,
                                           cues: cues, sectionCount: show.cueSections.filter { $0.presentationID == selectedSongID }.count)
    }
    func deleteSong(_ request: SongDeletion) {
        pendingSongDeletion = nil
        guard canEditShow else { return }
        // Delete only the exact set the operator reviewed, even if the show changed while the alert was open.
        guard show.cues.filter({ $0.target.presentationID == request.presentationID }) == request.cues else {
            errorMessage = "This song’s cues changed. Select the song and confirm deletion again."
            return
        }
        let ids = Set(request.cues.map(\.id))
        guard !ids.isEmpty else { return }
        performShowEdit("Delete Song") {
            show.cues.removeAll { ids.contains($0.id) }
            if selectedSongID == request.presentationID { selectedSongID = nil }
            if let selectedCue, ids.contains(selectedCue) { self.selectedCue = nil }
            if let lastFired, ids.contains(lastFired) { self.lastFired = nil }
            if let editingCue, ids.contains(editingCue.id) { self.editingCue = nil }
            collapsedCueSections.formIntersection(Set(show.cueSections.map(\.id)))
        }
        log("Deleted \(request.cues.count) cues for \(request.name).")
    }
}

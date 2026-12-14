import AppKit
import ProCueCore

struct ShowEditSnapshot {
    var show: CueShow
    var selectedCue: UUID?
    var selectedSongID: String?
    var collapsedSections: Set<UUID>
}

struct ShowEditHistory {
    struct Entry {
        let name: String
        let groupingKey: String?
        let before: ShowEditSnapshot
        var after: ShowEditSnapshot
    }
    var undoEntries: [Entry] = []
    var redoEntries: [Entry] = []
    /// An empty show may still have cue timing that Undo/Redo must restore.
    var containsCueTiming: Bool {
        (undoEntries + redoEntries).contains { !$0.before.show.cues.isEmpty || !$0.after.show.cues.isEmpty }
    }
    mutating func record(_ name: String, before: ShowEditSnapshot, after: ShowEditSnapshot, groupingKey: String?) {
        guard before.show != after.show else { return }
        if let groupingKey, redoEntries.isEmpty, let last = undoEntries.last,
           last.groupingKey == groupingKey, last.after.show == before.show {
            undoEntries[undoEntries.count - 1].after = after
        } else {
            undoEntries.append(Entry(name: name, groupingKey: groupingKey, before: before, after: after))
            if undoEntries.count > 50 { undoEntries.removeFirst(undoEntries.count - 50) }
        }
        redoEntries.removeAll()
    }
}

extension AppModel {
    var editSnapshot: ShowEditSnapshot {
        ShowEditSnapshot(show: show, selectedCue: selectedCue, selectedSongID: selectedSongID, collapsedSections: collapsedCueSections)
    }
    var canUseShowHistory: Bool {
        canEditShow && editingCue == nil && !showingManualCue && shiftingSong == nil && pendingSongDeletion == nil
    }
    var canUndoShowEdit: Bool { canUseShowHistory && editHistory.undoEntries.last?.after.show == show }
    var canRedoShowEdit: Bool { canUseShowHistory && editHistory.redoEntries.last?.before.show == show }
    var undoTitle: String { editHistory.undoEntries.last.map { "Undo \($0.name)" } ?? "Undo" }
    var redoTitle: String { editHistory.redoEntries.last.map { "Redo \($0.name)" } ?? "Redo" }

    /// All cue mutations use one transaction; recording coalesces into one entry per take.
    func performShowEdit(_ name: String, groupingKey: String? = nil, _ mutation: () -> Void) {
        let before = editSnapshot
        mutation()
        if let grids = show.timelineGrids {
            let songKeys = Set(show.cues.map { $0.target.timelineSongKey })
            let retained = grids.filter { songKeys.contains($0.key) }
            show.timelineGrids = retained.isEmpty ? nil : retained
        }
        editHistory.record(name, before: before, after: editSnapshot, groupingKey: groupingKey)
        changed()
    }
    func clearShowHistory() { editHistory = ShowEditHistory(); clearRecordingFeedback() }
    func undoShowEdit() {
        guard canUndoShowEdit, let entry = editHistory.undoEntries.popLast() else { return }
        restoreEdit(entry.before)
        editHistory.redoEntries.append(entry)
        log("Undid \(entry.name.lowercased()).")
    }
    func redoShowEdit() {
        guard canRedoShowEdit, let entry = editHistory.redoEntries.popLast() else { return }
        restoreEdit(entry.after)
        editHistory.undoEntries.append(entry)
        log("Redid \(entry.name.lowercased()).")
    }
    private func restoreEdit(_ snapshot: ShowEditSnapshot) {
        clearRecordingFeedback()
        show = snapshot.show
        selectedCue = snapshot.selectedCue
        selectedSongID = snapshot.selectedSongID
        collapsedCueSections = snapshot.collapsedSections
        resetCueIndicators()
        changed()
    }

    // Text fields retain native typing undo. Cue history is used when the operator leaves text editing.
    func undoCommand() {
        if let text = NSApp?.keyWindow?.firstResponder as? NSTextView, text.isEditable { text.undoManager?.undo() }
        else { undoShowEdit() }
    }
    func redoCommand() {
        if let text = NSApp?.keyWindow?.firstResponder as? NSTextView, text.isEditable { text.undoManager?.redo() }
        else { redoShowEdit() }
    }
}

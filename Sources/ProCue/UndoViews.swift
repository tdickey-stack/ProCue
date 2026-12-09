import AppKit
import SwiftUI

struct ShowUndoButtons: View {
    @ObservedObject var model: AppModel
    var body: some View {
        HStack(spacing: 3) {
            Button(action: model.undoShowEdit) { Image(systemName: "arrow.uturn.backward") }
                .disabled(!model.canUndoShowEdit).help(model.undoTitle + " · ⌘Z").accessibilityLabel(model.undoTitle)
            Button(action: model.redoShowEdit) { Image(systemName: "arrow.uturn.forward") }
                .disabled(!model.canRedoShowEdit).help(model.redoTitle + " · ⌘⇧Z").accessibilityLabel(model.redoTitle)
        }
    }
}

/// Keep the Edit menu in sync with the focused native text editor, without replacing its typing history.
struct TextUndoObservation: NSViewRepresentable {
    let model: AppModel
    func makeCoordinator() -> Coordinator { Coordinator(model: model) }
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) { context.coordinator.refresh() }
    final class Coordinator: NSObject {
        weak var model: AppModel?
        private var refreshPending = false
        init(model: AppModel) {
            self.model = model
            super.init()
            for name in [NSWindow.didUpdateNotification, NSText.didBeginEditingNotification, NSText.didEndEditingNotification,
                         NSText.didChangeNotification, .NSUndoManagerCheckpoint, .NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
                NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: name, object: nil)
            }
        }
        @objc func refresh() {
            // Reading canUndo/canRedo itself posts a checkpoint notification. Keep this
            // guard set through those reads so the observer cannot enqueue itself forever.
            guard !refreshPending else { return }
            refreshPending = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                defer { self.refreshPending = false }
                guard let model = self.model else { return }
                let text = NSApp.keyWindow?.firstResponder as? NSTextView
                let editing = text?.isEditable == true
                let undo = editing && text?.undoManager?.canUndo == true
                let redo = editing && text?.undoManager?.canRedo == true
                if model.editingText != editing { model.editingText = editing }
                if model.textCanUndo != undo { model.textCanUndo = undo }
                if model.textCanRedo != redo { model.textCanRedo = redo }
            }
        }
        deinit { NotificationCenter.default.removeObserver(self) }
    }
}

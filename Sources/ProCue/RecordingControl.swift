import SwiftUI

/// The same mode selector and in/out action in Edit, Show, and Compact Show.
struct RecordingControl: View {
    @ObservedObject var model: AppModel
    var compact = false
    var large = false
    private var active: Bool { model.mode == .record || model.preparingRecording }
    private var height: CGFloat { compact ? 24 : large ? 42 : 34 }
    var body: some View {
        HStack(spacing: 0) {
            Button { model.requestRecording() } label: {
                Label(compact ? model.compactRecordButtonTitle : model.recordButtonTitle,
                      systemImage: active ? "stop.fill" : "record.circle")
                    .font(.system(size: compact ? 11 : 13, weight: .semibold))
                    .frame(minWidth: compact ? 78 : 126, minHeight: height)
                    .padding(.horizontal, compact ? 4 : 8)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(!model.canToggleRecording)
                .accessibilityLabel(model.recordButtonTitle)
                .help(active ? "End recording without stopping timecode. ⌘⇧R" : "Start \(model.selectedRecordingMode.rawValue) at the current timecode. ⌘⇧R")
            Rectangle().fill(.white.opacity(0.16)).frame(width: 1, height: height - 10)
            Menu {
                Picker("Recording mode", selection: Binding(get: { model.selectedRecordingMode }, set: model.setRecordingMode)) {
                    ForEach(RecordingTakeKind.allCases) { Text($0.menuTitle).tag($0) }
                }.pickerStyle(.inline)
            } label: {
                Image(systemName: "chevron.down").font(.system(size: compact ? 9 : 11, weight: .semibold))
                    .frame(width: compact ? 20 : 25, height: height).contentShape(Rectangle())
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .disabled(!model.canSelectRecordingMode)
                .accessibilityLabel("Recording mode: \(model.selectedRecordingMode.rawValue)")
                .help("Choose Punch In, New Take, or Add Cues")
        }
        .foregroundStyle(model.canToggleRecording ? Color.white : .secondary)
        .background(active ? Color.red.opacity(0.8) : Color.red.opacity(0.18), in: RoundedRectangle(cornerRadius: compact ? 5 : 7))
        .overlay { RoundedRectangle(cornerRadius: compact ? 5 : 7).strokeBorder(Color.red.opacity(0.45), lineWidth: 1).allowsHitTesting(false) }
        .fixedSize()
    }
}

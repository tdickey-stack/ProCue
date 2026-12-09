import SwiftUI

/// A persistent color treatment, independent of LTC lock and transport state.
struct TransportBackground: View {
    let dryRun: Bool
    var live = Color(red: 0.055, green: 0.065, blue: 0.085)
    var body: some View {
        if dryRun {
            LinearGradient(colors: [Color(red: 0.50, green: 0.23, blue: 0.045),
                                    Color(red: 0.32, green: 0.12, blue: 0.025)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        } else { live }
    }
}

struct OutputModeControl: View {
    @ObservedObject var model: AppModel
    var compact = false
    private var suppressed: Bool { model.outputSuppressed }
    private var actionTitle: String {
        if model.simulation { return "Demo Only" }
        if model.isArmed { return "Stop to Change" }
        return suppressed ? "Go Live" : "Enable Dry Run"
    }
    private var detail: String {
        if model.simulation { return "The rehearsal demo never sends slide commands." }
        if model.isArmed { return "Stop cues before changing output mode." }
        return suppressed ? "ProCue is not sending slides to ProPresenter." : "ProCue can send slide commands to ProPresenter."
    }
    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Label(suppressed ? "DRY RUN · NO OUTPUT" : "LIVE OUTPUT", systemImage: suppressed ? "eye.slash.fill" : "bolt.fill")
                    .font(.system(size: compact ? 11 : 14, weight: .heavy))
                    .lineLimit(1).minimumScaleFactor(0.85)
                if !compact { Text(detail).font(.system(size: 11)).lineLimit(2) }
            }
            Spacer(minLength: 0)
            Button { model.setDryRun(!suppressed) } label: {
                Text(actionTitle).font(.system(size: compact ? 11 : 12, weight: .bold))
                    .padding(.horizontal, compact ? 10 : 14).padding(.vertical, compact ? 6 : 8)
                    .background(Color.black.opacity(suppressed ? 0.15 : 0.25), in: RoundedRectangle(cornerRadius: 6))
                    .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.35)) }
            }.buttonStyle(.plain).fixedSize()
                .disabled(!model.canChangeOutputMode)
                .accessibilityLabel(suppressed ? "Turn off Dry Run and enable live output" : "Enable Dry Run")
                .help(model.canChangeOutputMode ? (suppressed ? "Turn off Dry Run. Arm Follow to run your cues live." : "Block slide commands from ProCue.") : detail)
        }
        .padding(compact ? 8 : 10)
        .foregroundStyle(suppressed ? Color.black : Color.mint)
        .background(suppressed ? Color(red: 1, green: 0.62, blue: 0.20) : Color.mint.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .contain)
    }
}

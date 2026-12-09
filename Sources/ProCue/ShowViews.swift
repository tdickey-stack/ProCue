import AppKit
import SwiftUI
import ProCueCore

enum DisplayLayout: String, CaseIterable, Identifiable {
    case workspace = "Workspace", compact = "Compact Show", expanded = "Expanded Show"
    var id: String { rawValue }
    var minimumSize: NSSize {
        switch self {
        case .workspace: NSSize(width: 1140, height: 800)
        case .compact: NSSize(width: 360, height: 200)
        case .expanded: NSSize(width: 580, height: 460)
        }
    }
    var initialSize: NSSize {
        switch self {
        case .workspace: NSSize(width: 1320, height: 900)
        case .compact: NSSize(width: 410, height: 220)
        case .expanded: NSSize(width: 680, height: 570)
        }
    }
}

/// Applies to this window only; switching layouts leaves audio, transport, and the show model intact.
struct WindowPresentation: NSViewRepresentable {
    let layout: DisplayLayout
    let floating: Bool
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        let coordinator = context.coordinator
        DispatchQueue.main.async { [weak view] in
            guard let window = view?.window else { return }
            if coordinator.floating != floating {
                window.level = floating ? .floating : .normal
                window.collectionBehavior = floating ? [.canJoinAllSpaces, .fullScreenAuxiliary] : [.managed, .fullScreenPrimary]
                coordinator.floating = floating
            }
            guard coordinator.layout != layout else { return }
            if coordinator.layout == .workspace { coordinator.workspaceFrame = window.frame }
            let previousTop = window.frame.maxY
            window.contentMinSize = layout.minimumSize
            if layout == .workspace, let frame = coordinator.workspaceFrame {
                window.setFrame(frame, display: true)
            } else {
                window.setContentSize(layout.initialSize)
                var frame = window.frame
                frame.origin.y = previousTop - frame.height
                if let screen = window.screen?.visibleFrame {
                    frame.origin.x = max(screen.minX, min(frame.origin.x, screen.maxX - frame.width))
                    frame.origin.y = max(screen.minY, min(frame.origin.y, screen.maxY - frame.height))
                }
                window.setFrame(frame, display: true)
            }
            coordinator.layout = layout
        }
    }
    final class Coordinator {
        var layout: DisplayLayout?
        var floating: Bool?
        var workspaceFrame: NSRect?
    }
}

struct DisplayMenu: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Menu {
            Picker("Layout", selection: $model.layout) {
                ForEach(DisplayLayout.allCases) { Text($0.rawValue).tag($0) }
            }
            Divider()
            Toggle("Always on Top", isOn: $model.alwaysOnTop)
        } label: { Label("Display", systemImage: "rectangle.inset.filled") }
        .help("Choose a show layout or keep ProCue above other windows")
    }
}

struct SlideTransport: View {
    @ObservedObject var model: AppModel
    var body: some View {
        HStack(spacing: 12) {
            Button(action: model.previousSlideAction) {
                Label("Back", systemImage: "backward.end.fill")
                    .font(.system(size: 17, weight: .semibold)).frame(width: 100, height: 44)
            }.disabled(!model.canNavigateSlides || model.previousSlide == nil)
            VStack(alignment: .leading, spacing: 4) {
                Text(model.currentSlideIndex.map { "SLIDE \($0 + 1) OF \(model.presentation?.slides.count ?? 0)" } ?? "READY FOR FIRST SLIDE")
                    .font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundStyle(.secondary)
                Text(model.currentSlide?.title ?? model.nextSlide?.title ?? "Load a presentation")
                    .font(.system(size: 13, weight: .medium)).lineLimit(2)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button(action: model.nextSlideAction) {
                Label(model.currentSlideIndex == nil ? "Start" : "Next", systemImage: "forward.end.fill")
                    .font(.system(size: 20, weight: .bold)).frame(width: 145, height: 44)
            }.tint(Color(red: 0.62, green: 0.56, blue: 1))
                .disabled(!model.canNavigateSlides || model.nextSlide == nil)
        }.buttonStyle(.borderedProminent)
    }
}

struct ShowView: View {
    @ObservedObject var model: AppModel
    private var compact: Bool { model.layout == .compact }
    private var stateColor: Color { model.mode == .record ? .red : model.locked ? .mint : .orange }
    var body: some View {
        VStack(spacing: compact ? 8 : 15) {
            HStack(spacing: 8) {
                Circle().fill(stateColor).frame(width: 7, height: 7)
                Text(model.mode == .idle ? model.timecodeState : "\(model.mode.rawValue.uppercased()) · \(model.usesInternalClock ? "INTERNAL" : "LTC")")
                    .font(.system(size: 10, weight: .bold)).tracking(0.6)
                Spacer()
                Button { model.alwaysOnTop.toggle() } label: {
                    Image(systemName: model.alwaysOnTop ? "pin.fill" : "pin")
                }.help("Always on Top").accessibilityLabel(model.alwaysOnTop ? "Always on Top on" : "Always on Top off")
                    .tint(model.alwaysOnTop ? .mint : .secondary)
                DisplayMenu(model: model).labelStyle(.iconOnly)
            }.buttonStyle(.borderless)
            Text(model.clockText)
                .font(.system(size: compact ? 43 : 64, weight: .medium, design: .monospaced))
                .monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
                .foregroundStyle(model.locked ? .white : .white.opacity(0.4))
                .accessibilityLabel("Timecode \(model.clockText)")
            HStack {
                Text(model.show.rate.title)
                Spacer()
                Text(model.simulation ? "SIMULATED · DRY RUN" : model.dryRun ? "DRY RUN" : "LIVE OUTPUT")
                    .foregroundStyle(model.dryRun || model.simulation ? .orange : .mint)
                Circle().fill(model.connected || model.simulation ? .mint : .orange).frame(width: 6, height: 6)
            }.font(.system(size: 9, weight: .semibold, design: .monospaced)).foregroundStyle(.secondary)
            if compact {
                HStack {
                    nextCueLabel
                    Spacer(minLength: 8)
                    if model.usesInternalClock {
                        Button(model.clockRunning ? "Pause" : "Start Clock") { model.toggleClock() }.disabled(model.operationBlocked)
                    }
                    Button("Stop", action: { model.stop() }).keyboardShortcut(.escape, modifiers: [])
                        .tint(.red).buttonStyle(.bordered)
                }
                Text(model.status).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
            } else {
                HStack(spacing: 10) {
                    Button { model.arm(.record) } label: { Label("Record", systemImage: "record.circle") }
                        .disabled(!model.canRecord || model.isArmed).tint(.red)
                    Button { model.arm(.follow) } label: { Label("Follow Timecode", systemImage: "play.fill") }
                        .disabled(!model.canFollow || model.isArmed)
                    Button { model.stop() } label: { Label("Stop", systemImage: "stop.fill") }.keyboardShortcut(.escape, modifiers: [])
                    if model.usesInternalClock {
                        Button(model.clockRunning ? "Pause Clock" : "Start Clock") { model.toggleClock() }.disabled(model.operationBlocked)
                    }
                    Spacer()
                    Text("\(model.show.cues.count) cues").foregroundStyle(.secondary)
                }.buttonStyle(.bordered).controlSize(.large)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(model.presentation?.id.name ?? "ProPresenter slides").lineLimit(1)
                        Spacer()
                        Text(model.presentation?.arrangementName ?? "").foregroundStyle(.mint)
                    }.font(.system(size: 11, weight: .semibold))
                    SlideTransport(model: model)
                }
                Divider()
                cueList
                Text(model.status).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(compact ? 14 : 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(red: 0.055, green: 0.065, blue: 0.085))
    }
    private var nextCueLabel: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let next = model.nextCue {
                Text("NEXT  \(Timecode(frameNumber: next.frame + model.show.playbackOffsetFrames, rate: model.show.rate).description)")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundStyle(.mint)
                Text(next.label).font(.system(size: 11)).lineLimit(1)
            } else {
                Text(model.show.cues.isEmpty ? "No cues recorded" : "No upcoming cues").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }
    private var cueList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 4) {
                    if model.show.cues.isEmpty {
                        Text("Recorded cues will appear here.").foregroundStyle(.secondary).padding(.vertical, 30)
                    }
                    ForEach(model.sortedCues) { cue in
                        HStack(spacing: 10) {
                            Image(systemName: cue.id == model.lastFired ? "checkmark.circle.fill" : cue.id == model.nextCue?.id ? "arrow.right.circle.fill" : "circle")
                                .foregroundStyle(cue.id == model.nextCue?.id ? .mint : .secondary)
                            Text(Timecode(frameNumber: cue.frame, rate: model.show.rate).description)
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                            Text(cue.label).font(.system(size: 12)).lineLimit(1)
                            Spacer()
                            Text("\(cue.target.slideIndex + 1)").font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                        }.padding(9).background(cue.id == model.nextCue?.id ? Color.mint.opacity(0.1) : Color.white.opacity(0.025), in: RoundedRectangle(cornerRadius: 6))
                            .opacity(cue.enabled ? 1 : 0.4).id(cue.id)
                    }
                }
            }.onChange(of: model.nextCue?.id) { id in if let id { proxy.scrollTo(id, anchor: .center) } }
                .onChange(of: model.selectedCue) { id in if model.mode == .record, let id { proxy.scrollTo(id, anchor: .bottom) } }
        }.frame(maxHeight: .infinity)
    }
}

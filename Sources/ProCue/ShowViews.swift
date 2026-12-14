import AppKit
import SwiftUI
import ProCueCore

enum DisplayLayout: String, CaseIterable, Identifiable {
    case workspace = "Edit", compact = "Compact Show", expanded = "Expanded Show", timeline = "Timeline"
    var id: String { rawValue }
    var minimumSize: NSSize {
        switch self {
        case .workspace: NSSize(width: 1140, height: 800)
        case .timeline: NSSize(width: 1100, height: 650)
        case .compact: NSSize(width: 360, height: 230)
        case .expanded: NSSize(width: 690, height: 650)
        }
    }
    var initialSize: NSSize {
        switch self {
        case .workspace: NSSize(width: 1320, height: 900)
        case .timeline: NSSize(width: 1320, height: 780)
        case .compact: NSSize(width: 400, height: 250)
        case .expanded: NSSize(width: 780, height: 720)
        }
    }
    func minimumSize(showingCues: Bool) -> NSSize {
        NSSize(width: minimumSize.width, height: minimumSize.height + (self == .compact && showingCues ? 180 : 0))
    }
    func initialSize(showingCues: Bool) -> NSSize {
        NSSize(width: initialSize.width, height: initialSize.height + (self == .compact && showingCues ? 180 : 0))
    }
}

struct ModeButtons: View {
    @ObservedObject var model: AppModel
    var compact = false
    var body: some View {
        HStack(spacing: 3) {
            Button { model.layout = .workspace } label: { modeLabel("Edit", icon: "slider.horizontal.3", selected: model.layout == .workspace) }
                .help("Edit and program cues")
            if !compact {
                Button { model.layout = .timeline } label: { modeLabel("Timeline", icon: "timeline.selection", selected: model.layout == .timeline) }
                    .help("Edit cue timing on the timeline · ⌘3")
            }
            Button { model.layout = .expanded } label: { modeLabel("Show", icon: "play.rectangle", selected: model.layout == .expanded || model.layout == .compact) }
                .help("Show mode")
        }.buttonStyle(.plain)
    }
    private func modeLabel(_ title: String, icon: String, selected: Bool) -> some View {
        Label(title, systemImage: icon)
            .font(.system(size: compact ? 11 : 13, weight: .semibold))
            .fixedSize()
            .padding(.horizontal, compact ? 9 : 12).padding(.vertical, compact ? 5 : 7)
            .foregroundStyle(selected ? Color.white : Color.secondary)
            .background(selected ? Color(red: 0.38, green: 0.29, blue: 0.72) : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
    }
}

struct SlideControlsToggle: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Button { model.slideControlsVisible.toggle() } label: {
            Label(model.slideControlsVisible ? "Hide Slides" : "Show Slides", systemImage: "sidebar.right")
        }.controlSize(.small)
            .help("Show or hide slide controls to give the cue list more room")
            .accessibilityLabel(model.slideControlsVisible ? "Hide Slide Controls" : "Show Slide Controls")
    }
}

struct SlideTransport: View {
    @ObservedObject var model: AppModel
    var narrow = false
    var body: some View {
        Group {
            if narrow {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) { backButton; nextButton }
                    currentSlide
                }
            } else {
                HStack(spacing: 12) { backButton; currentSlide; nextButton }
            }
        }.buttonStyle(.borderedProminent)
    }
    private var backButton: some View {
        Button(action: model.previousSlideAction) {
            Label("Back", systemImage: "backward.end.fill")
                .font(.system(size: 17, weight: .semibold))
                .frame(width: narrow ? nil : 100, height: 44).frame(maxWidth: narrow ? .infinity : nil)
        }.disabled(!model.canNavigateSlides || model.previousSlide == nil)
    }
    private var nextButton: some View {
        Button(action: model.nextSlideAction) {
            Label(model.currentSlideIndex == nil ? "Start" : "Next", systemImage: "forward.end.fill")
                .font(.system(size: narrow ? 17 : 20, weight: .bold))
                .frame(width: narrow ? nil : 145, height: 44).frame(maxWidth: narrow ? .infinity : nil)
        }.tint(Color(red: 0.62, green: 0.56, blue: 1))
            .disabled(!model.canNavigateSlides || model.nextSlide == nil)
    }
    private var currentSlide: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(model.currentSlideIndex.map { "SLIDE \($0 + 1) OF \(model.presentation?.slides.count ?? 0)" } ?? "READY FOR FIRST SLIDE")
                .font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundStyle(.secondary)
            Text(model.currentSlide?.title ?? model.nextSlide?.title ?? "Load a presentation")
                .font(.system(size: 13, weight: .medium)).lineLimit(2)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ShowView: View {
    @ObservedObject var model: AppModel
    @State private var showingRecordingReview = false
    private var compact: Bool { model.layout == .compact }
    private var stateColor: Color { model.isFreewheeling ? .yellow : model.waitingForTimecode ? .orange : model.mode == .record ? .red : model.locked ? .mint : .orange }
    var body: some View {
        Group {
            if compact { compactBody }
            else { expandedBody }
        }
        .padding(compact ? 10 : 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(TransportBackground(dryRun: model.outputSuppressed))
    }
    private var header: some View {
        HStack(spacing: 8) {
            ModeButtons(model: model, compact: compact)
            ShowLockButton(model: model)
            Spacer()
            if !compact { SetupButton(model: model) }
            Button { model.layout = compact ? .expanded : .compact } label: {
                Label(compact ? "Expand" : "Compact", systemImage: compact ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left")
                    .font(.system(size: compact ? 11 : 13))
            }.help(compact ? "Expanded Show" : "Compact Show")
            Button { model.alwaysOnTop.toggle() } label: { Image(systemName: model.alwaysOnTop ? "pin.fill" : "pin") }
                .help("Always on Top").accessibilityLabel(model.alwaysOnTop ? "Always on Top on" : "Always on Top off")
                .tint(model.alwaysOnTop ? .mint : .secondary)
        }.buttonStyle(.borderless)
    }
    private var clock: some View {
        Text(model.clockText)
            .font(.system(size: compact ? 40 : 64, weight: .medium, design: .monospaced))
            .monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
            .foregroundStyle(model.isFreewheeling ? Color.yellow : model.locked ? .white : .white.opacity(model.outputSuppressed ? 0.75 : 0.4))
            .accessibilityLabel("Timecode \(model.clockText)")
    }
    private var statusStrip: some View {
        HStack(spacing: 7) {
            Circle().fill(stateColor).frame(width: 6, height: 6)
            Text(model.mode == .idle && !model.manualTakeoverActive ? model.timecodeState : model.transportLabel)
                .fontWeight(.bold).lineLimit(1).monospacedDigit().foregroundStyle(model.isFreewheeling ? Color.yellow : .primary)
            Spacer(minLength: 4)
            Text(model.show.rate.title)
            if compact {
                Button { model.compactCueListVisible.toggle() } label: {
                    HStack(spacing: 4) {
                        Text("Cues \(model.show.cues.count)")
                        Image(systemName: model.compactCueListVisible ? "chevron.up" : "chevron.down")
                    }
                }.buttonStyle(.plain).foregroundStyle(.white)
                    .accessibilityLabel(model.compactCueListVisible ? "Hide compact cue list" : "Show compact cue list")
                    .help("Expand the cue list without leaving Compact Show")
            }
            if compact { SetupButton(model: model, compact: true).buttonStyle(.plain) }
            else { Circle().fill(model.connected || model.simulation ? .mint : .orange).frame(width: 5, height: 5) }
        }.font(.system(size: compact ? 9 : 10)).help(model.status)
    }
    private var compactBody: some View {
        VStack(spacing: 6) {
            header
            OutputModeControl(model: model, compact: true)
            clock.frame(maxWidth: .infinity)
            statusStrip
            if model.mode == .record || (model.mode == .idle && model.lastRecordedCue != nil) {
                CompactRecordingFeedback(model: model)
            } else { NextCueDisplay(model: model, compact: true) }
            HStack(spacing: 6) {
                TakeOverButton(model: model, compact: true)
                Spacer(minLength: 0)
                if model.manualTakeoverActive {
                    Button("Enable ProCue") { model.enableAutomation() }
                        .disabled(model.operationBlocked).help("Resume Follow automatically at the current timecode")
                } else {
                    RecordingControl(model: model, compact: true)
                    if model.recordingOverlap != nil {
                        Button { showingRecordingReview = true } label: { Image(systemName: "exclamationmark.triangle.fill") }.tint(.orange)
                            .accessibilityLabel("Review Overlap").help("Review Overlap")
                            .popover(isPresented: $showingRecordingReview) { LiveTransportNotice(model: model, compact: true).padding(8).frame(width: 300) }
                            .onChange(of: model.recordingOverlap == nil) { resolved in if resolved { showingRecordingReview = false } }
                    } else {
                        Button { model.arm(.follow) } label: { Image(systemName: "play.fill") }
                            .disabled(!model.canFollow || model.isArmed)
                            .accessibilityLabel(model.followButtonTitle).help(model.followButtonTitle)
                    }
                }
                if model.usesInternalClock {
                    Button { model.toggleClock() } label: { Image(systemName: model.clockRunning ? "pause.circle" : "clock.badge.checkmark") }
                        .disabled(model.operationBlocked).accessibilityLabel(model.clockRunning ? "Pause Clock" : "Start Clock")
                        .help(model.clockRunning ? "Pause Clock" : "Start Clock")
                }
                Button("Stop", action: { model.stop() }).keyboardShortcut(.escape, modifiers: [])
            }.controlSize(.small).font(.system(size: 11))
            if model.compactCueListVisible {
                Divider()
                CompactCueList(model: model).frame(minHeight: 165, maxHeight: .infinity)
            }
        }
    }
    private var expandedBody: some View {
        VStack(spacing: 12) {
            header
            OutputModeControl(model: model)
            statusStrip
            clock
            HStack(spacing: 10) {
                RecordingControl(model: model)
                Button { model.arm(.follow) } label: { Label(model.followButtonTitle, systemImage: "play.fill") }
                    .disabled(!model.canFollow || model.isArmed)
                Button { model.stop() } label: { Label("Stop", systemImage: "stop.fill") }.keyboardShortcut(.escape, modifiers: [])
                TakeOverButton(model: model)
                if model.usesInternalClock {
                    Button(model.clockRunning ? "Pause Clock" : "Start Clock") { model.toggleClock() }.disabled(model.operationBlocked)
                }
                Spacer()
                Text("\(model.show.cues.count) cues").foregroundStyle(.secondary)
            }.buttonStyle(.bordered).controlSize(.large)
            LiveTransportNotice(model: model)
            if model.recordingOverlap == nil {
                NextCueDisplay(model: model)
                if model.slideControlsVisible {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(model.presentation?.id.name ?? "ProPresenter slides").lineLimit(1)
                        Spacer()
                        Text(model.presentation?.arrangementName ?? "").foregroundStyle(.mint)
                    }.font(.system(size: 11, weight: .semibold))
                    SlideTransport(model: model)
                }
                }
            }
            Divider()
            HStack { Text("Cue list").font(.headline); Spacer(); CueListSortMenu(model: model); AutoFollowListToggle(model: model); SlideControlsToggle(model: model) }
            GroupedCueList(model: model)
            Text(model.status).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(2)
        }
    }
}

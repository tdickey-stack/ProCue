import SwiftUI
import ProCueCore

struct ShowLockButton: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Button { model.setShowLocked(!model.showLocked) } label: {
            Image(systemName: model.showLocked ? "lock.fill" : "lock.open")
                .foregroundStyle(model.showLocked ? Color.orange : Color.secondary)
        }.help(model.showLocked ? "Unlock show editing" : "Lock show editing and recording")
            .accessibilityLabel(model.showLocked ? "Unlock Show" : "Lock Show")
    }
}

struct TakeOverButton: View {
    @ObservedObject var model: AppModel
    var compact = false
    var body: some View {
        Button { model.manualTakeover() } label: {
            Label("Take Over", systemImage: "hand.raised.fill")
                .font(.system(size: compact ? 11 : 12, weight: .bold))
                .padding(.horizontal, compact ? 8 : 12).padding(.vertical, compact ? 7 : 10)
                .foregroundStyle(.white)
                .background(Color(red: 0.65, green: 0.12, blue: 0.14), in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(.plain)
            .help("Cancel cues, disable Always on Top, and switch to ProPresenter. ⌘⇧Esc")
    }
}

struct LiveTransportNotice: View {
    @ObservedObject var model: AppModel
    var compact = false
    var body: some View {
        if model.manualTakeoverActive {
            HStack {
                Text("Manual control · Automation disabled").font(.system(size: compact ? 10 : 12, weight: .semibold))
                Spacer(minLength: 5)
                Button("Enable ProCue") { model.enableAutomation() }.controlSize(.small)
                    .disabled(model.operationBlocked).help("Resume Follow automatically at the current timecode")
            }.padding(9).background(Color.red.opacity(0.15), in: RoundedRectangle(cornerRadius: 7))
        } else if let overlap = model.recordingOverlap {
            VStack(alignment: .leading, spacing: 7) {
                Text("Recording paused · Existing cue range").font(.system(size: 12, weight: .bold)).foregroundStyle(.orange)
                Text("\(overlap.song): \(overlap.cueCount) cues, \(Timecode(frameNumber: overlap.firstFrame, rate: model.show.rate).description)–\(Timecode(frameNumber: overlap.lastFrame, rate: model.show.rate).description)")
                    .font(.system(size: 11)).lineLimit(compact ? 2 : 3)
                Text("Replace Slides updates only the slides you trigger. Overwrite Section erases old cues while recording, including blanks. Adding alongside keeps existing cues.").font(.system(size: 10)).foregroundStyle(.secondary)
                Button("Replace Slides in Selected Song") { model.restartAsReplaceSlides() }.controlSize(.small)
                HStack {
                    Button("Stop Recording") { model.stop() }
                    Button("Add Alongside") { model.allowRecordingOverlap() }
                }.controlSize(.small)
            }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 7))
        }
    }
}

struct NextCueDisplay: View {
    @ObservedObject var model: AppModel
    var compact = false
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text("NEXT IN").font(.system(size: compact ? 9 : 10, weight: .bold)).foregroundStyle(.secondary)
                Text(model.nextCueCountdown).font(.system(size: compact ? 18 : 24, weight: .semibold, design: .monospaced)).foregroundStyle(.mint)
                    .accessibilityLabel("Next cue in \(model.nextCueCountdown)")
                if let next = model.nextCue {
                    Text(next.label).font(.system(size: compact ? 10 : 12)).lineLimit(1)
                }
            }
            if let current = model.activeCue {
                Text("CURRENT · \(current.target.presentationName) · Slide \(current.target.slideIndex + 1) · \(current.label.replacingOccurrences(of: "\n", with: " "))")
                    .font(.system(size: compact ? 9 : 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
            } else if !model.hasPlaybackClock {
                Text("Waiting for timecode").font(.system(size: compact ? 9 : 11)).foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct AutoFollowListToggle: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Toggle("Auto Follow", isOn: $model.autoFollowCueList).toggleStyle(.button).controlSize(.small)
            .help("Automatically expand upcoming songs, collapse completed songs, and scroll with playback")
    }
}

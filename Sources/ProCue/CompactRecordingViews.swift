import SwiftUI
import ProCueCore

struct CompactRecordingFeedback: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Group {
            if let cue = model.lastRecordedCue, let receipt = model.recordingReceipt {
                TimelineView(.periodic(from: .now, by: 0.5)) { context in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Image(systemName: "checkmark.circle.fill")
                            Text("CAPTURED · \(receipt.count) THIS TAKE").fontWeight(.bold)
                            Spacer(minLength: 2)
                            Text(Timecode(frameNumber: cue.frame, rate: model.show.rate).description)
                                .monospaced().fontWeight(.semibold)
                        }.font(.system(size: 10)).foregroundStyle(.mint)
                        Text("\(cue.target.presentationName) · Slide \(cue.target.slideIndex + 1) · \(cue.label.replacingOccurrences(of: "\n", with: " "))")
                            .font(.system(size: 10)).lineLimit(1)
                    }.padding(6).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.mint.opacity(context.date.timeIntervalSince(receipt.capturedAt) < 2 ? 0.22 : 0.07), in: RoundedRectangle(cornerRadius: 6))
                }
                .help("Captured \(cue.target.presentationName), slide \(cue.target.slideIndex + 1), at \(Timecode(frameNumber: cue.frame, rate: model.show.rate).description): \(cue.label)")
                .accessibilityElement(children: .combine)
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.recordingOverlap != nil ? "RECORDING PAUSED · REVIEW OVERLAP" : model.recordingAwaitingVerification ? "VERIFYING LTC · CAPTURE PENDING" : model.locked ? (model.recordingTakeKind == .overwriteSection ? "OVERWRITING · BLANK SECTIONS ERASE CUES" : "READY TO CAPTURE") : "ARMED · WAITING FOR TIMECODE")
                        .font(.system(size: 10, weight: .bold)).foregroundStyle(.orange)
                    Text(model.presentation?.id.name ?? "Click slides in ProPresenter to record cues")
                        .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                }.padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// A monitor for the operator working in ProPresenter. Rows never trigger or
/// edit slides; the newest committed recording stays visible even out of order.
struct CompactCueList: View {
    @ObservedObject var model: AppModel
    private var scrollTarget: String? {
        if model.mode != .follow, let cue = model.lastRecordedCue { return cue.id.uuidString + "/cue" }
        return model.playbackScrollTarget
    }
    private var scrollRevision: String { model.cueListScrollRevision.map(\.uuidString).joined() + (scrollTarget ?? "") }
    private func toggle(_ section: CueSection) {
        guard !model.followsCueList else { return }
        if !model.collapsedCueSections.insert(section.id).inserted { model.collapsedCueSections.remove(section.id) }
    }
    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text("Cue list").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                CueListSortMenu(model: model)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 4) {
                        if model.show.cues.isEmpty {
                            Text("Recorded cues will appear here.\nArm Record, then click slides in ProPresenter.")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                        }
                        ForEach(model.cueListSections) { section in
                            Button { toggle(section) } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: model.sectionIsCollapsed(section) ? "chevron.right" : "chevron.down")
                                    Text(section.name).lineLimit(1).fontWeight(.semibold)
                                    Spacer(minLength: 2)
                                    Text("\(section.cues.count)").foregroundStyle(.secondary)
                                }.font(.system(size: 10)).padding(7).contentShape(Rectangle())
                                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
                            }.buttonStyle(.plain).disabled(model.followsCueList)
                                .accessibilityLabel("\(model.sectionIsCollapsed(section) ? "Expand" : "Collapse") \(section.name), \(section.cues.count) cues")
                                .id(section.id.uuidString)
                            if !model.sectionIsCollapsed(section) {
                                ForEach(section.cues) { cue in
                                    row(cue).id(cue.id.uuidString + "/cue")
                                }
                            }
                        }
                    }
                }
                .task(id: scrollRevision) {
                    guard let target = scrollTarget else { return }
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    proxy.scrollTo(target, anchor: model.mode == .record ? .bottom : .center)
                }
            }
        }
    }
    private func row(_ cue: Cue) -> some View {
        let recorded = model.mode != .follow && cue.id == model.lastRecordedCue?.id
        let active = cue.id == model.activeCue?.id
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Text(Timecode(frameNumber: cue.frame, rate: model.show.rate).description)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                if recorded { Text("CAPTURED").font(.system(size: 8, weight: .bold)).foregroundStyle(.mint) }
                else if active { Text("CURRENT").font(.system(size: 8, weight: .bold)).foregroundStyle(.mint) }
                Spacer(minLength: 2)
                Text("Slide \(cue.target.slideIndex + 1)").font(.system(size: 10)).foregroundStyle(.secondary)
            }
            Text(cue.label.replacingOccurrences(of: "\n", with: " ")).font(.system(size: 11)).lineLimit(1)
        }.padding(.horizontal, 8).padding(.vertical, 5)
            .background(recorded || active ? Color.mint.opacity(0.16) : Color.white.opacity(0.025), in: RoundedRectangle(cornerRadius: 5))
            .opacity(cue.enabled ? 1 : 0.45)
            .accessibilityElement(children: .combine)
            .help("\(cue.target.presentationName) · \(cue.label)")
    }
}

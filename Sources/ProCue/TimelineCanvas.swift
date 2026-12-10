import AppKit
import SwiftUI
import ProCueCore

/// Native scrolling keeps large timecode ranges cheap: only the visible ruler
/// and cue blocks are drawn. The drag is a preview until mouse-up.
struct TimelineCanvas: NSViewRepresentable {
    let song: TimelineSong
    let grid: TimelineGridSettings
    let rate: FrameRate
    let mode: TimelineEditMode
    let pointsPerSecond: Double
    let canEdit: Bool
    let selected: UUID?
    let currentFrame: Int?
    let upperBound: Int
    let focusRequest: Int
    let onSelect: (UUID) -> Void
    let onEdit: (UUID) -> Void
    let onMove: (Cue, Int, FrameRate) -> Void
    let onNudge: (Int) -> Void
    let onPreview: (String?) -> Void

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasHorizontalScroller = true; scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = false; scroll.drawsBackground = false
        let document = TimelineDocumentView()
        scroll.documentView = document
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? TimelineDocumentView else { return }
        let changedSong = view.song?.id != song.id
        let changedZoom = view.scale != pointsPerSecond
        let oldCenter = view.frameAt(x: scroll.contentView.bounds.midX)
        let oldStart = view.timelineStart
        let focus = view.focusRequest != focusRequest
        view.configure(self, viewport: scroll.contentSize)
        if changedSong || changedZoom || focus || oldStart != view.timelineStart {
            let target = changedSong ? song.cues.first?.frame : focus ? song.cues.first(where: { $0.id == selected })?.frame ?? song.cues.first?.frame : oldCenter
            if let target {
                let x = max(0, min(view.frame.width - scroll.contentSize.width, view.x(for: target) - (changedSong ? 45 : scroll.contentSize.width / 2)))
                scroll.contentView.scroll(to: NSPoint(x: x, y: 0)); scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
    }
}

private final class TimelineCueAccessibility: NSAccessibilityElement {
    var press: (() -> Void)?
    override func accessibilityPerformPress() -> Bool { press?(); return true }
}

final class TimelineDocumentView: NSView {
    var song: TimelineSong?
    private var grid = TimelineGridSettings(originFrame: 0)
    private var rate: FrameRate = .fps30
    private var editMode: TimelineEditMode = .slip
    private var canEdit = false
    private var selected: UUID?
    private var playhead: Int?
    private var upperBound = 0
    private var startFrame = 0
    var timelineStart: Int { startFrame }
    var scale = 50.0
    var focusRequest = 0
    private var onSelect: ((UUID) -> Void)?
    private var onEdit: ((UUID) -> Void)?
    private var onMove: ((Cue, Int, FrameRate) -> Void)?
    private var onNudge: ((Int) -> Void)?
    private var onPreview: ((String?) -> Void)?
    private struct Drag {
        let cue: Cue
        let rate: FrameRate
        let startX: CGFloat
        var frame: Int
        var moved = false
    }
    private var drag: Drag?
    private var blocks: [(cue: Cue, rect: NSRect)] = []
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    func configure(_ input: TimelineCanvas, viewport: NSSize) {
        if drag != nil, !input.canEdit || song?.id != input.song.id || rate != input.rate {
            drag = nil
            let callback = onPreview
            DispatchQueue.main.async { callback?(nil) }
        }
        song = input.song; grid = input.grid; rate = input.rate; editMode = input.mode
        canEdit = input.canEdit; selected = input.selected; playhead = input.currentFrame
        upperBound = input.upperBound; focusRequest = input.focusRequest
        onSelect = input.onSelect; onEdit = input.onEdit; onMove = input.onMove
        onNudge = input.onNudge; onPreview = input.onPreview
        if drag == nil {
            scale = input.pointsPerSecond
            startFrame = max(0, min(grid.originFrame, input.song.cues.first?.frame ?? 0) - Int(3 * rate.fps))
        }
        rebuildBlocks()
        let last = max(input.song.cues.last?.frame ?? startFrame, grid.originFrame)
        let end = min(upperBound, max(last + Int(5 * rate.fps), startFrame + Int(20 * rate.fps)))
        let height = max(viewport.height, (blocks.map { $0.rect.maxY }.max() ?? 180) + 70)
        setFrameSize(NSSize(width: max(viewport.width, x(for: end) + 30), height: height))
        needsDisplay = true
    }
    func x(for frame: Int) -> CGFloat { Double(frame - startFrame) / rate.fps * scale }
    func frameAt(x: CGFloat) -> Int { startFrame + Int((x / scale * rate.fps).rounded()) }

    private func rebuildBlocks() {
        guard let song else { blocks = []; return }
        var laneEnds: [CGFloat] = []
        blocks = song.cues.enumerated().map { index, cue in
            let next = index + 1 < song.cues.count ? x(for: song.cues[index + 1].frame) : x(for: cue.frame) + 170
            let left = x(for: cue.frame)
            let width = min(170, max(26, next - left - 4))
            let lane = laneEnds.firstIndex(where: { $0 + 3 <= left }) ?? laneEnds.count
            if lane == laneEnds.count { laneEnds.append(left + width) } else { laneEnds[lane] = left + width }
            return (cue, NSRect(x: left, y: 86 + CGFloat(lane) * 85, width: width, height: 72))
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedRed: 0.045, green: 0.055, blue: 0.075, alpha: 1).setFill(); dirtyRect.fill()
        let visible = visibleRect
        let top = NSRect(x: visible.minX, y: 0, width: visible.width, height: 54)
        NSColor(calibratedWhite: 0.12, alpha: 1).setFill(); top.fill()
        drawTimeRuler(visible)
        if editMode == .grid { drawGrid(visible) }
        for block in blocks where block.rect.intersects(visible) {
            drawBlock(block.cue, rect: block.rect, ghost: drag?.cue.id == block.cue.id && drag?.moved == true)
        }
        if let drag, drag.moved, let original = blocks.first(where: { $0.cue.id == drag.cue.id }) {
            var moved = drag.cue; moved.frame = drag.frame
            var rect = original.rect; rect.origin.x = x(for: drag.frame)
            drawBlock(moved, rect: rect, ghost: false)
            drawText(Timecode(frameNumber: drag.frame, rate: rate).description, at: NSPoint(x: rect.minX, y: rect.maxY + 8), color: .white, size: 12)
        }
        if let playhead, x(for: playhead) >= visible.minX, x(for: playhead) <= visible.maxX {
            strokeLine(x: x(for: playhead), from: 24, to: bounds.height, color: .systemMint, width: 2)
            drawText("LTC", at: NSPoint(x: x(for: playhead) + 5, y: 29), color: .systemMint, size: 10)
        }
        if blocks.isEmpty { drawText("This song has no cues.", at: NSPoint(x: visible.minX + 24, y: 100), color: .secondaryLabelColor, size: 14) }
    }
    private func drawTimeRuler(_ visible: NSRect) {
        let ideal = 110 / scale
        let seconds = [1.0 / rate.fps, 0.1, 0.25, 0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 1800, 3600].first(where: { $0 >= ideal }) ?? 3600
        let step = max(1, Int((seconds * rate.fps).rounded()))
        let first = max(0, frameAt(x: visible.minX) / step * step)
        let last = min(upperBound, frameAt(x: visible.maxX) + step)
        guard first <= last else { return }
        for frame in stride(from: first, through: last, by: step) {
            let at = x(for: frame)
            strokeLine(x: at, from: 22, to: bounds.height, color: .white.withAlphaComponent(0.08))
            drawText(Timecode(frameNumber: frame, rate: rate).description, at: NSPoint(x: at + 4, y: 5), color: .secondaryLabelColor, size: 10)
        }
    }
    private func drawGrid(_ visible: NSRect) {
        let step = grid.framesPerStep(rate: rate)
        let pixels = step / rate.fps * scale
        // Thinning affects drawing only. Snapping always uses the selected subdivision.
        let skip = max(1, Int(ceil(7 / pixels)))
        let lower = Int(floor(Double(frameAt(x: visible.minX) - grid.originFrame) / step)) / skip * skip
        let upper = Int(ceil(Double(frameAt(x: visible.maxX) - grid.originFrame) / step))
        if lower <= upper {
            for index in stride(from: lower, through: upper, by: skip) {
                let frame = grid.frame(atStep: index, rate: rate)
                if (0...upperBound).contains(frame) { strokeLine(x: x(for: frame), from: 54, to: bounds.height, color: .systemPurple.withAlphaComponent(0.22)) }
            }
        }
        let barFrames = rate.fps * 60 / grid.bpm * Double(grid.beatsPerBar)
        let barSkip = max(1, Int(ceil(65 / (barFrames / rate.fps * scale))))
        let first = Int(floor(Double(frameAt(x: visible.minX) - grid.originFrame) / barFrames)) / barSkip * barSkip
        let last = Int(ceil(Double(frameAt(x: visible.maxX) - grid.originFrame) / barFrames))
        guard first <= last else { return }
        for bar in stride(from: first, through: last, by: barSkip) {
            let frame = grid.originFrame + Int((Double(bar) * barFrames).rounded())
            guard (0...upperBound).contains(frame) else { continue }
            let at = x(for: frame)
            strokeLine(x: at, from: 28, to: bounds.height, color: .systemPurple.withAlphaComponent(0.5))
            drawText(bar >= 0 ? "Bar \(bar + 1)" : "Pre \(-bar)", at: NSPoint(x: at + 4, y: 32), color: .systemPurple, size: 10)
        }
    }
    private func drawBlock(_ cue: Cue, rect: NSRect, ghost: Bool) {
        let active = selected == cue.id
        let fill = cue.enabled ? NSColor(calibratedRed: 0.38, green: 0.29, blue: 0.68, alpha: ghost ? 0.15 : active ? 1 : 0.65) : NSColor.gray.withAlphaComponent(ghost ? 0.1 : 0.35)
        let shape = NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5)
        fill.setFill(); shape.fill()
        (active ? NSColor.systemMint : NSColor.white.withAlphaComponent(0.22)).setStroke()
        shape.lineWidth = active ? 2 : 1; shape.stroke()
        strokeLine(x: rect.minX + 1, from: rect.minY + 3, to: rect.maxY - 3, color: active ? .systemMint : .white.withAlphaComponent(0.65), width: 3)
        guard !ghost else { return }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: rect.insetBy(dx: 5, dy: 3)).addClip()
        drawText("\(cue.enabled ? "" : "OFF · ")Slide \(cue.target.slideIndex + 1)", at: NSPoint(x: rect.minX + 9, y: rect.minY + 7), color: .white, size: 11)
        drawText(cue.label.replacingOccurrences(of: "\n", with: " "), at: NSPoint(x: rect.minX + 9, y: rect.minY + 28), color: .white.withAlphaComponent(0.85), size: 11)
        drawText(Timecode(frameNumber: cue.frame, rate: rate).description, at: NSPoint(x: rect.minX + 9, y: rect.minY + 51), color: .white.withAlphaComponent(0.65), size: 9)
        NSGraphicsContext.restoreGraphicsState()
    }
    private func strokeLine(x: CGFloat, from: CGFloat, to: CGFloat, color: NSColor, width: CGFloat = 1) {
        color.setStroke(); let path = NSBezierPath(); path.move(to: NSPoint(x: x, y: from)); path.line(to: NSPoint(x: x, y: to)); path.lineWidth = width; path.stroke()
    }
    private func drawText(_ text: String, at: NSPoint, color: NSColor, size: CGFloat) {
        (text as NSString).draw(at: at, withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: size, weight: .medium), .foregroundColor: color])
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        guard let block = blocks.reversed().first(where: { $0.rect.contains(point) }) else { return }
        onSelect?(block.cue.id)
        if event.clickCount == 2 { if canEdit { onEdit?(block.cue.id) }; return }
        guard canEdit else { return }
        drag = Drag(cue: block.cue, rate: rate, startX: point.x, frame: block.cue.frame)
    }
    override func mouseDragged(with event: NSEvent) {
        guard canEdit, var value = drag else { cancelDrag(); return }
        autoscroll(with: event)
        let delta = convert(event.locationInWindow, from: nil).x - value.startX
        if abs(delta) < 3 && !value.moved { return }
        value.moved = true
        let proposed = min(upperBound, max(0, value.cue.frame + Int((delta / scale * rate.fps).rounded())))
        value.frame = editMode == .grid ? (try? grid.snappedFrame(proposed, rate: rate, upperBound: upperBound)) ?? proposed : proposed
        drag = value
        onPreview?("\(Timecode(frameNumber: value.cue.frame, rate: rate).description) → \(Timecode(frameNumber: value.frame, rate: rate).description) · Release to move · Esc cancels")
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        guard let value = drag else { return }
        drag = nil; onPreview?(nil); needsDisplay = true
        if canEdit && value.moved { onMove?(value.cue, value.frame, value.rate) }
    }
    private func cancelDrag() { guard drag != nil else { return }; drag = nil; onPreview?(nil); needsDisplay = true }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Give an active drag first refusal before the app-wide Escape/Stop command.
        if event.keyCode == 53, drag != nil { cancelDrag(); return true }
        return super.performKeyEquivalent(with: event)
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, drag != nil { cancelDrag(); return }
        if canEdit, event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            if event.keyCode == 123 { onNudge?(-1); return }
            if event.keyCode == 124 { onNudge?(1); return }
        }
        super.keyDown(with: event)
    }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityLabel() -> String? { "Cue timeline. Drag cue blocks to move them. Left and right arrows nudge the selected cue." }
    override func accessibilityChildren() -> [Any]? {
        blocks.map { block in
            let element = TimelineCueAccessibility()
            element.setAccessibilityElement(true)
            element.setAccessibilityRole(.button)
            element.setAccessibilityLabel("Slide \(block.cue.target.slideIndex + 1), \(block.cue.label), \(Timecode(frameNumber: block.cue.frame, rate: rate).description)\(block.cue.enabled ? "" : ", disabled")")
            element.setAccessibilityParent(self)
            if let window { element.setAccessibilityFrame(window.convertToScreen(convert(block.rect, to: nil))) }
            element.press = { [weak self] in self?.onSelect?(block.cue.id) }
            return element
        }
    }
}

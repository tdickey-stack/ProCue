import AppKit
import SwiftUI

/// Each layout keeps its own window frame. Layout changes never alter transport state.
struct WindowPreferences {
    let defaults: UserDefaults
    var layout: DisplayLayout {
        get { defaults.string(forKey: "displayLayout").flatMap(DisplayLayout.init(rawValue:)) ?? .workspace }
        nonmutating set { defaults.set(newValue.rawValue, forKey: "displayLayout") }
    }
    var settingsVisible: Bool {
        get { defaults.object(forKey: "settingsVisible") as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: "settingsVisible") }
    }
    var slideControlsVisible: Bool {
        get { defaults.object(forKey: "slideControlsVisible") as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: "slideControlsVisible") }
    }
    var compactCueListVisible: Bool {
        get { defaults.bool(forKey: "compactCueListVisible") }
        nonmutating set { defaults.set(newValue, forKey: "compactCueListVisible") }
    }
    private func frameKey(for layout: DisplayLayout, showingCues: Bool) -> String {
        "windowFrame.\(layout.rawValue)" + (layout == .compact && showingCues ? ".withCues" : "")
    }
    func frame(for layout: DisplayLayout, showingCues: Bool = false) -> NSRect? {
        guard let values = defaults.array(forKey: frameKey(for: layout, showingCues: showingCues)) as? [Double],
              values.count == 4, values.allSatisfy(\.isFinite), values[2] > 0, values[3] > 0 else { return nil }
        return NSRect(x: values[0], y: values[1], width: values[2], height: values[3])
    }
    func save(_ frame: NSRect, for layout: DisplayLayout, showingCues: Bool = false) {
        defaults.set([frame.origin.x, frame.origin.y, frame.width, frame.height], forKey: frameKey(for: layout, showingCues: showingCues))
    }

    /// Keep the title bar reachable if a display was removed or its resolution changed.
    static func fitted(_ frame: NSRect, minimum: NSSize, screens: [NSRect]) -> NSRect {
        guard let primary = screens.first else { return frame }
        let best = screens.max(by: { intersectionArea(frame, $0) < intersectionArea(frame, $1) }) ?? primary
        let screen = intersectionArea(frame, best) > 0 ? best : primary
        var result = frame
        result.size.width = max(minimum.width, min(frame.width, screen.width))
        result.size.height = max(minimum.height, min(frame.height, screen.height))
        result.origin.x = max(screen.minX, min(frame.minX, screen.maxX - result.width))
        result.origin.y = min(screen.maxY - result.height, max(screen.minY, frame.minY))
        return result
    }
    private static func intersectionArea(_ a: NSRect, _ b: NSRect) -> CGFloat {
        let rect = a.intersection(b)
        return rect.isNull ? 0 : rect.width * rect.height
    }
}

struct WindowPresentation: NSViewRepresentable {
    let layout: DisplayLayout
    let floating: Bool
    let compactCueListVisible: Bool
    let preferences: WindowPreferences
    func makeCoordinator() -> Coordinator { Coordinator(preferences: preferences) }
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        let coordinator = context.coordinator
        DispatchQueue.main.async { [weak view] in
            guard let window = view?.window, layout == preferences.layout,
                  compactCueListVisible == preferences.compactCueListVisible else { return }
            coordinator.attach(to: window)
            if coordinator.floating != floating {
                window.level = floating ? .floating : .normal
                window.collectionBehavior = floating ? [.canJoinAllSpaces, .fullScreenAuxiliary] : [.managed, .fullScreenPrimary]
                coordinator.floating = floating
            }
            let showingCues = layout == .compact && compactCueListVisible
            guard coordinator.layout != layout || coordinator.showingCues != showingCues else { return }
            let togglingDrawer = coordinator.layout == .compact && layout == .compact
            coordinator.layout = nil // Ignore resize notifications while restoring a different layout.
            // SwiftUI may raise the content minimum before this callback. Retain
            // the pre-toggle frame so opening the drawer adds its height once.
            let previousFrame = togglingDrawer ? (coordinator.lastFrame ?? window.frame) : window.frame
            window.contentMinSize = layout.minimumSize(showingCues: showingCues)
            let minimum = window.frameRect(forContentRect: NSRect(origin: .zero, size: window.contentMinSize)).size
            let saved = preferences.frame(for: layout, showingCues: showingCues)
            var frame = saved ?? window.frameRect(forContentRect: NSRect(origin: .zero, size: layout.initialSize(showingCues: showingCues)))
            if togglingDrawer {
                frame.size.width = previousFrame.width
                if saved == nil { frame.size.height = max(minimum.height, previousFrame.height + (showingCues ? 180 : -180)) }
            }
            if saved == nil || togglingDrawer {
                frame.origin = NSPoint(x: previousFrame.minX, y: previousFrame.maxY - frame.height)
            }
            let screens = NSScreen.screens.map(\.visibleFrame)
            window.setFrame(WindowPreferences.fitted(frame, minimum: minimum, screens: screens), display: true)
            coordinator.layout = layout
            coordinator.showingCues = showingCues
            coordinator.saveFrame()
        }
    }
    final class Coordinator: NSObject {
        let preferences: WindowPreferences
        weak var window: NSWindow?
        var layout: DisplayLayout?
        var floating: Bool?
        var showingCues = false
        var lastFrame: NSRect?
        init(preferences: WindowPreferences) { self.preferences = preferences }
        func attach(to window: NSWindow) {
            guard self.window !== window else { return }
            NotificationCenter.default.removeObserver(self)
            self.window = window
            for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.willCloseNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(saveFrame), name: name, object: window)
            }
            NotificationCenter.default.addObserver(self, selector: #selector(saveFrame), name: NSApplication.willTerminateNotification, object: nil)
        }
        @objc func saveFrame() {
            guard let window, let layout, layout == preferences.layout,
                  showingCues == (layout == .compact && preferences.compactCueListVisible),
                  !window.isMiniaturized, !window.styleMask.contains(.fullScreen) else { return }
            preferences.save(window.frame, for: layout, showingCues: showingCues)
            lastFrame = window.frame
        }
        deinit { NotificationCenter.default.removeObserver(self) }
    }
}

import AITrafficLightCore
import AppKit
import SwiftUI

struct LampBounds: PreferenceKey {
    static let defaultValue: [DrawerFilter: Anchor<CGRect>] = [:]

    static func reduce(value: inout [DrawerFilter: Anchor<CGRect>], nextValue: () -> [DrawerFilter: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, newer in newer })
    }
}

struct TaskHousingHover: ViewModifier {
    let onChange: (DrawerFilter?) -> Void

    func body(content: Content) -> some View {
        content.backgroundPreferenceValue(LampBounds.self) { anchors in
            GeometryReader { geometry in
                LampTrackingRegion(buttons: anchors.mapValues { geometry[$0] }, onChange: onChange)
                    .accessibilityHidden(true)
            }
        }
    }
}

private struct LampTrackingRegion: NSViewRepresentable {
    let buttons: [DrawerFilter: CGRect]
    let onChange: (DrawerFilter?) -> Void

    func makeNSView(context: Context) -> TrackingView {
        let view = TrackingView()
        view.addTrackingArea(NSTrackingArea(rect: .zero,
            options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: view, userInfo: nil))
        return view
    }

    func updateNSView(_ view: TrackingView, context: Context) {
        view.onChange = onChange
        view.updateButtons(buttons)
    }

    static func dismantleNSView(_ view: TrackingView, coordinator: ()) {
        view.stopMonitoring()
        view.onChange = nil
    }

    final class TrackingView: NSView {
        var onChange: ((DrawerFilter?) -> Void)?
        private var buttons: [DrawerFilter: CGRect] = [:]
        private var lastFilter: DrawerFilter?
        private var monitors: [Any] = []

        // Match GeometryProxy's top-left origin. This view only tracks and never claims clicks.
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { stopMonitoring(); return }
            guard monitors.isEmpty else { return }
            window.acceptsMouseMovedEvents = true
            // An inactive nonactivating panel can receive an entry without subsequent
            // mouseMoved events in its tracking view. Sample moves from either process.
            if let monitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] _ in
                self?.samplePointer()
            }) { monitors.append(monitor) }
            if let monitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] event in
                self?.samplePointer()
                return event
            }) { monitors.append(monitor) }
        }

        func stopMonitoring() {
            monitors.forEach(NSEvent.removeMonitor)
            monitors.removeAll()
            report(nil)
        }

        func updateButtons(_ rects: [DrawerFilter: CGRect]) {
            guard rects != buttons else { return }
            buttons = rects
            guard lastFilter != nil else { return }
            // Window or preset changes can reposition a lamp beneath a stationary pointer.
            DispatchQueue.main.async { [weak self] in
                guard let self, lastFilter != nil else { return }
                samplePointer()
            }
        }

        override func mouseEntered(with event: NSEvent) { samplePointer() }
        override func mouseExited(with event: NSEvent) { samplePointer() }

        private func samplePointer() {
            let screenPoint = NSEvent.mouseLocation
            guard let window, window.isVisible,
                  (window as? FloatingCapsulePanel)?.yieldsToMenu(at: screenPoint) != true,
                  NSMouseInRect(screenPoint, window.frame, false) else {
                report(nil)
                return
            }
            let point = convert(window.convertPoint(fromScreen: screenPoint), from: nil)
            guard NSMouseInRect(point, visibleRect, isFlipped) else {
                report(nil)
                return
            }
            report(buttons.first { $0.value.contains(point) }?.key ?? .all)
        }

        private func report(_ filter: DrawerFilter?) {
            guard lastFilter != filter else { return }
            lastFilter = filter
            onChange?(filter)
        }
    }
}

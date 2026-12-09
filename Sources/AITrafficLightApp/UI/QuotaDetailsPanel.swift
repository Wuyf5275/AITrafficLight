import AITrafficLightCore
import AppKit
import SwiftUI

/// A nonactivating, modeless readout. Outside clicks go directly to the window the user clicked.
struct QuotaDetailsPanel<Content: View>: NSViewRepresentable {
    let presentation: DetailInteraction.Presentation?
    let interaction: DetailInteraction
    let content: (_ width: CGFloat, _ maxHeight: CGFloat) -> Content

    final class Anchor: NSView {
        var onHover: ((Bool) -> Void)?

        func trackHover() {
            let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect],
                                      owner: self, userInfo: nil)
            addTrackingArea(area)
        }

        override func mouseEntered(with event: NSEvent) { onHover?(true) }
        override func mouseExited(with event: NSEvent) { onHover?(false) }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Anchor {
        let anchor = Anchor()
        anchor.onHover = { [weak interaction] inside in interaction?.hover(.quota, inside: inside) }
        anchor.trackHover()
        return anchor
    }
    func makeCoordinator() -> Presenter { Presenter() }

    func updateNSView(_ anchor: Anchor, context: Context) {
        switch presentation {
        case .preview(.quota):
            context.coordinator.show(content, from: anchor, pinned: false, interaction: interaction)
        case .pinned(.quota):
            context.coordinator.show(content, from: anchor, pinned: true, interaction: interaction)
        default: context.coordinator.close()
        }
    }

    static func dismantleNSView(_ nsView: Anchor, coordinator: Presenter) {
        nsView.onHover = nil
        coordinator.close()
    }

    @MainActor
    final class Presenter {
        private var panel: DrawerPanel?
        private var host: NSHostingController<Content>?
        private weak var trigger: NSView?
        private weak var panelHoverRegion: Anchor?
        private weak var interaction: DetailInteraction?
        private var isPinned = false
        private var eventMonitors: [Any] = []
        private var observations: [(NotificationCenter, NSObjectProtocol)] = []

        func show(_ content: (CGFloat, CGFloat) -> Content, from anchor: NSView, pinned: Bool, interaction: DetailInteraction) {
            guard let parent = anchor.window, parent.isVisible, let screen = parent.screen else {
                close()
                return
            }
            self.interaction = interaction
            trigger = anchor

            let source = parent.convertToScreen(anchor.convert(anchor.bounds, to: nil))
            let available = screen.visibleFrame.insetBy(dx: 8, dy: 6)
            let width = min(404, available.width)
            let belowEdge = min(source.minY - 6, available.maxY)
            let aboveEdge = max(source.maxY + 6, available.minY)
            let belowRoom = max(0, belowEdge - available.minY)
            let aboveRoom = max(0, available.maxY - aboveEdge)
            let maxHeight = min(550, max(belowRoom, aboveRoom))
            guard width > 0, maxHeight > 0 else { close(); return }

            let root = content(width, maxHeight)
            let host: NSHostingController<Content>
            if let current = self.host {
                host = current
                host.rootView = root
            } else {
                host = NSHostingController(rootView: root)
            }
            let measured = host.sizeThatFits(in: NSSize(width: width, height: maxHeight))
            // Leave room for text to settle onto pixel boundaries after the host is attached.
            let height = min(ceil(measured.height) + 3, maxHeight)
            let x = min(max(source.midX - width / 2, available.minX), available.maxX - width)
            let y = height <= belowRoom ? belowEdge - height : aboveEdge
            let frame = NSRect(x: x, y: y, width: width, height: height)
            let isOpening = self.panel == nil
            let panel = self.panel ?? DrawerPanel(contentRect: frame)
            if isOpening {
                self.panel = panel
                self.host = host
                // SwiftUI draws the same rounded HUD surface as the task drawer.
                let container = NSView(frame: NSRect(origin: .zero, size: frame.size))
                host.view.frame = container.bounds
                host.view.autoresizingMask = [.width, .height]
                container.addSubview(host.view)
                let region = Anchor(frame: container.bounds)
                region.autoresizingMask = [.width, .height]
                region.onHover = { [weak interaction] inside in interaction?.hoverPanel(for: .quota, inside: inside) }
                region.trackHover()
                container.addSubview(region)
                panelHoverRegion = region
                panel.contentView = container
                panel.onEscapePressed = { [weak self] in self?.dismissQuota() }
            }
            panel.level = NSWindow.Level(rawValue: parent.level.rawValue + 1)
            if panel.frame != frame || isOpening {
                panel.setFrame(frame, display: true)
                panel.invalidateShadow()
            }
            if isOpening {
                installMonitors(for: panel)
            }
            if pinned && !isPinned {
                panel.makeKeyAndOrderFront(nil)
            } else if isOpening {
                panel.orderFrontRegardless()
            }
            isPinned = pinned
        }

        private func installMonitors(for panel: NSWindow) {
            let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
            if let monitor = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in
                self?.dismissQuota()
            }) { eventMonitors.append(monitor) }
            if let monitor = NSEvent.addLocalMonitorForEvents(matching: clicks.union(.keyDown), handler: { [weak self] event in
                guard let self else { return event }
                if event.type == .keyDown {
                    if event.keyCode == 53 {
                        self.dismissQuota()
                        return nil
                    }
                } else if event.window !== self.panel && !self.isTriggerClick(event) {
                    self.dismissQuota()
                }
                return event
            }) { eventMonitors.append(monitor) }

            let workspace = NSWorkspace.shared.notificationCenter
            observe(NSWorkspace.activeSpaceDidChangeNotification, from: workspace)
            observe(NSWindow.didResignKeyNotification, from: .default, object: panel)
            let activation = workspace.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                   object: nil, queue: .main) { [weak self] note in
                if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                   app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                    MainActor.assumeIsolated { self?.dismissQuota() }
                }
            }
            observations.append((workspace, activation))
        }

        private func observe(_ name: Notification.Name, from center: NotificationCenter, object: Any? = nil) {
            let token = center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.dismissQuota() }
            }
            observations.append((center, token))
        }

        private func isTriggerClick(_ event: NSEvent) -> Bool {
            guard event.type == .leftMouseDown, let trigger, let window = trigger.window,
                  event.window === window else { return false }
            return trigger.bounds.contains(trigger.convert(event.locationInWindow, from: nil))
        }

        private func dismissQuota() {
            switch interaction?.presentation {
            case .preview(.quota), .pinned(.quota): interaction?.dismiss()
            default: break
            }
        }

        func close() {
            eventMonitors.forEach(NSEvent.removeMonitor)
            eventMonitors.removeAll()
            for (center, token) in observations { center.removeObserver(token) }
            observations.removeAll()
            panelHoverRegion?.onHover = nil
            panelHoverRegion = nil
            panel?.orderOut(nil)
            panel = nil
            host = nil
            interaction = nil
            trigger = nil
            isPinned = false
        }
    }
}

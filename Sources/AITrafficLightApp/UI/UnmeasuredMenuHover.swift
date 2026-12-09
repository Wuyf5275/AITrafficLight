import AppKit

/// Observe the unowned space between the notch wings.
@MainActor
final class NotchPointerMonitor {
    private var gap: CGRect?
    private var isInGap = false
    private var monitors: [Any] = []
    var onGapHoverChange: ((Bool) -> Void)?

    func trackGap(leftMenuArea: CGRect, rightMenuArea: CGRect) {
        // The inner edges of the two safe menu areas delimit the physical camera cutout,
        // including the black padding where a few points of each wing extend behind it.
        let bottom = max(leftMenuArea.minY, rightMenuArea.minY)
        let top = min(leftMenuArea.maxY, rightMenuArea.maxY)
        let next: CGRect? = leftMenuArea.maxX < rightMenuArea.minX && bottom < top
            ? CGRect(x: leftMenuArea.maxX, y: bottom, width: rightMenuArea.minX - leftMenuArea.maxX, height: top - bottom)
            : nil
        guard gap != next else { return }
        gap = next
        updateGap(at: NSEvent.mouseLocation, hovering: NSEvent.pressedMouseButtons == 0)
        updateMonitors()
    }

    func stop() {
        gap = nil
        updateGap(at: .zero, hovering: false)
        updateMonitors()
    }

    private func updateMonitors() {
        guard gap != nil else {
            monitors.forEach(NSEvent.removeMonitor)
            monitors.removeAll()
            return
        }
        guard monitors.isEmpty else { return }
        let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: moves, handler: { [weak self] event in
            self?.pointerMoved(event)
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: moves, handler: { [weak self] event in
            self?.pointerMoved(event)
            return event
        }) { monitors.append(local) }
    }

    private func pointerMoved(_ event: NSEvent) {
        let point = NSEvent.mouseLocation
        updateGap(at: point, hovering: event.type == .mouseMoved)
    }

    private func updateGap(at point: CGPoint, hovering: Bool) {
        // AppKit's unflipped hit test includes the top screen edge (Quartz y == 0).
        let inside = hovering && gap.map { NSMouseInRect(point, $0, false) } == true
        guard isInGap != inside else { return }
        isInGap = inside
        onGapHoverChange?(inside)
    }
}

import AppKit
import SwiftUI

final class FloatingCapsulePanel: NSPanel {
    var onDragMoved: ((NSPoint) -> Void)?
    var onDragEnded: ((NSPoint) -> Void)?
    var isDragEnabled: Bool = true

    private var dragStartMouseLocation: NSPoint?
    private var dragStartWindowOrigin: NSPoint?
    private var didDrag = false

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        becomesKeyOnlyIfNeeded = true
        appearance = NSAppearance(named: .darkAqua)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        guard isDragEnabled else {
            super.sendEvent(event)
            return
        }

        switch event.type {
        case .leftMouseDown:
            dragStartMouseLocation = NSEvent.mouseLocation
            dragStartWindowOrigin = frame.origin
            didDrag = false
            super.sendEvent(event)

        case .leftMouseDragged:
            guard let startMouse = dragStartMouseLocation,
                  let startOrigin = dragStartWindowOrigin else {
                super.sendEvent(event)
                return
            }
            let currentMouse = NSEvent.mouseLocation
            let dx = currentMouse.x - startMouse.x
            let dy = currentMouse.y - startMouse.y
            if !didDrag && hypot(dx, dy) >= 4.0 {
                didDrag = true
            }
            if didDrag {
                var newOrigin = NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy)
                newOrigin = clampOriginToScreen(newOrigin)
                setFrameOrigin(newOrigin)
                onDragMoved?(newOrigin)
                return
            }
            super.sendEvent(event)

        case .leftMouseUp:
            let wasDragging = didDrag
            dragStartMouseLocation = nil
            dragStartWindowOrigin = nil
            didDrag = false
            if wasDragging {
                onDragEnded?(frame.origin)
                return
            }
            super.sendEvent(event)

        default:
            super.sendEvent(event)
        }
    }

    func clampOriginToScreen(_ origin: NSPoint) -> NSPoint {
        let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? screen
            ?? NSScreen.main
        guard let visible = targetScreen?.visibleFrame else { return origin }
        let minX = visible.minX + 6
        let maxX = visible.maxX - frame.width - 6
        let minY = visible.minY + 6
        let maxY = visible.maxY - frame.height - 6
        return NSPoint(
            x: min(max(origin.x, minX), maxX),
            y: min(max(origin.y, minY), maxY)
        )
    }
}

final class DrawerPanel: NSPanel {
    var onEscapePressed: (() -> Void)?

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        appearance = NSAppearance(named: .darkAqua)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscapePressed?()
    }
}

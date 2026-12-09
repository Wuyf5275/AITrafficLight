import AppKit
import ApplicationServices

struct NotchMenuClearance: Equatable, Sendable {
    private let pid: pid_t
    private let horizontalOffset: CGFloat
    private let verticalOrigin: CGFloat
    private let strip: CGRect

    @MainActor
    init?(screen: NSScreen) {
        let workspace = NSWorkspace.shared
        guard let owner = workspace.menuBarOwningApplication ?? workspace.frontmostApplication,
              let display = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        else { return nil }

        pid = owner.processIdentifier
        let quartz = CGDisplayBounds(CGDirectDisplayID(display.uint32Value))
        horizontalOffset = screen.frame.minX - quartz.minX
        verticalOrigin = screen.frame.maxY + quartz.minY
        strip = CGRect(x: screen.frame.minX, y: screen.frame.maxY - screen.safeAreaInsets.top,
                       width: screen.frame.width, height: screen.safeAreaInsets.top)
    }

    /// Query on a worker queue. A nil result means that this display's application menus could not be measured.
    func occupiedMenuFrames() -> [CGRect]? {
        guard AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        var menuRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXMenuBarAttribute as CFString, &menuRef) == .success,
              let menuRef, CFGetTypeID(menuRef) == AXUIElementGetTypeID() else { return nil }
        let menu = menuRef as! AXUIElement
        AXUIElementSetMessagingTimeout(menu, 0.15)
        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(menu, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let items = childrenRef as? [AXUIElement] else { return nil }

        let attributes = [kAXPositionAttribute, kAXSizeAttribute] as CFArray
        var frames: [CGRect] = []
        for item in items {
            AXUIElementSetMessagingTimeout(item, 0.15)
            var attributesRef: CFArray?
            let status = AXUIElementCopyMultipleAttributeValues(item, attributes, [], &attributesRef)
            guard status == .success, let values = attributesRef as? [AXValue], values.count == 2 else { return nil }
            var point = CGPoint.zero
            var size = CGSize.zero
            guard AXValueGetValue(values[0], .cgPoint, &point), AXValueGetValue(values[1], .cgSize, &size) else { return nil }
            guard size.width > 0, size.height > 0 else { continue }
            // AX uses the Quartz global top-left origin, including on secondary displays.
            let frame = CGRect(x: horizontalOffset + point.x, y: verticalOrigin - point.y - size.height,
                               width: size.width, height: size.height)
            if frame.intersects(strip) { frames.append(frame) }
        }
        return frames.isEmpty ? nil : frames
    }
}

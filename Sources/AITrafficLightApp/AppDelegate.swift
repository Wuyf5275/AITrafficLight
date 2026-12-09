import AITrafficLightCore
import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let coordinator = MonitorCoordinator()
    private var capsulePanel: FloatingCapsulePanel!
    private var quotaPanel: FloatingCapsulePanel!
    private var drawerPanel: DrawerPanel!
    private var statusItem: NSStatusItem!
    private var drawerEventMonitors: [Any] = []
    private var menuRequest: NotchMenuClearance?
    private var menuProbe: Task<Void, Never>?
    private var measuredMenuItems: [CGRect]?
    private let notchPointer = NotchPointerMonitor()
    private var lastMenuCheck = Date.distantPast
    private var cancellables = Set<AnyCancellable>()

    private let positionDefaultsKey = "AITrafficLight.CapsuleOrigin"
    private let dockModeDefaultsKey = "AITrafficLight.DockMode"
    private let notchSideDefaultsKey = "AITrafficLight.NotchSide"
    private let launchAgentLabel = "com.aitrafficlight.app"

    private var floatingCapsuleHeight: CGFloat { (36 * coordinator.displaySize.scale).rounded() }
    private let notchOverlap: CGFloat = 14
    private let drawerWidth: CGFloat = 424

    private var notchScreenLevel: NSWindow.Level {
        NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
    }

    private var notchDrawerLevel: NSWindow.Level {
        NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        loadDockPreferences()
        setupCapsulePanel()
        setupQuotaPanel()
        setupDrawerPanel()
        setupStatusBar()
        bindCoordinator()
        observeScreenChanges()
        observeWorkspaceChanges()
        notchPointer.onGapHoverChange = { [weak self] inside in
            self?.coordinator.detailInteraction.hoverNotchGap(inside: inside)
        }

        applyCapsuleLayout()
        coordinator.start()
        showCapsulePanels()
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator.detailInteraction.dismiss()
        coordinator.stop()
        menuProbe?.cancel()
        notchPointer.stop()
        coordinator.detailInteraction.hoverTaskHousing(nil)
        capsulePanel.avoidBlockingMenuItems([])
        quotaPanel.avoidBlockingMenuItems([])
        removeDrawerEventMonitors()
    }

    private func loadDockPreferences() {
        let notchedScreen = findNotchScreen()
        coordinator.hasNotchScreen = (notchedScreen != nil)
        if let raw = UserDefaults.standard.string(forKey: notchSideDefaultsKey),
           let saved = NotchSide(rawValue: raw) {
            coordinator.notchSide = saved
        }
        if let raw = UserDefaults.standard.string(forKey: dockModeDefaultsKey),
           let saved = DockMode(rawValue: raw) {
            coordinator.dockMode = saved
        } else {
            coordinator.dockMode = (notchedScreen != nil) ? .notch : .floating
        }
    }

    private func saveDockMode(_ mode: DockMode) {
        UserDefaults.standard.set(mode.rawValue, forKey: dockModeDefaultsKey)
    }

    private func findNotchScreen() -> NSScreen? {
        NSScreen.screens.first { screen in
            screen.safeAreaInsets.top > 0 &&
            screen.auxiliaryTopLeftArea != nil &&
            screen.auxiliaryTopRightArea != nil
        }
    }

    private func setupCapsulePanel() {
        let rect = NSRect(origin: defaultTopLeftOrigin(), size: NSSize(width: 128, height: floatingCapsuleHeight))
        capsulePanel = FloatingCapsulePanel(contentRect: rect)

        let capsuleView = TrafficLightCapsuleView(coordinator: coordinator) { [weak self] filter in
            self?.coordinator.detailInteraction.click(.tasks(filter))
        }
        let hosting = NSHostingView(rootView: capsuleView)
        hosting.frame = NSRect(origin: .zero, size: rect.size)
        hosting.autoresizingMask = [.width, .height]
        capsulePanel.contentView = hosting

        capsulePanel.onDragMoved = { [weak self] _ in
            guard let self else { return }
            self.dismissUnlessDrawerPinned()
            if self.coordinator.isDrawerOpen { self.positionDrawerRelativeToCapsule() }
        }
        capsulePanel.onDragEnded = { [weak self] origin in
            self?.saveOrigin(origin)
        }
    }

    private func setupQuotaPanel() {
        quotaPanel = FloatingCapsulePanel(contentRect: capsulePanel.frame)
        quotaPanel.isDragEnabled = false
        quotaPanel.hasShadow = false
        quotaPanel.level = notchScreenLevel
        let hosting = NSHostingView(rootView: QuotaCapsuleView(coordinator: coordinator))
        hosting.autoresizingMask = [.width, .height]
        quotaPanel.contentView = hosting
    }

    private func showCapsulePanels() {
        let wasHidden = !capsulePanel.isVisible
        capsulePanel.orderFrontRegardless()
        if coordinator.isNotchActive {
            quotaPanel.orderFrontRegardless()
            if wasHidden { applyCapsuleLayout() }
        }
    }

    private func setupDrawerPanel() {
        let rect = NSRect(x: 0, y: 0, width: drawerWidth, height: 240)
        drawerPanel = DrawerPanel(contentRect: rect)

        let drawerView = TaskDrawerView(
            coordinator: coordinator,
            onToggleDockMode: { [weak self] in
                self?.toggleDockModeAction()
            },
            onToggleNotchSide: { [weak self] in
                guard let self else { return }
                self.selectNotchSide(self.coordinator.notchSide.opposite)
            },
            onResetPosition: { [weak self] in
                self?.resetToTopLeft()
            },
            onClose: { [weak self] in
                self?.dismissDrawer()
            }
        )
        let hosting = NSHostingView(rootView: drawerView)
        hosting.autoresizingMask = [.width, .height]
        drawerPanel.contentView = hosting
        drawerPanel.onEscapePressed = { [weak self] in
            self?.dismissDrawer()
        }
        NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification, object: drawerPanel)
            .sink { [weak self] _ in self?.dismissDrawer() }
            .store(in: &cancellables)
    }

    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        updateStatusBarIcon()

        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let toggleTitle = capsulePanel.isVisible ? "隐藏桌面悬浮红绿灯" : "显示桌面悬浮红绿灯"
        let toggleItem = NSMenuItem(title: toggleTitle, action: #selector(toggleCapsuleVisibility), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)

        let sizeMenu = NSMenu(title: "显示尺寸")
        for size in InstrumentSize.allCases {
            let item = NSMenuItem(title: size.title, action: #selector(selectDisplaySize(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = size.rawValue
            item.state = coordinator.displaySize == size ? .on : .off
            sizeMenu.addItem(item)
        }
        let sizeItem = NSMenuItem(title: sizeMenu.title, action: nil, keyEquivalent: "")
        sizeItem.submenu = sizeMenu
        menu.addItem(sizeItem)
        menu.addItem(.separator())

        if findNotchScreen() != nil {
            for side in NotchSide.allCases {
                let item = NSMenuItem(
                    title: "固定在刘海\(side.label)",
                    action: #selector(selectNotchSideAction(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = side.rawValue
                item.state = coordinator.dockMode == .notch && coordinator.notchSide == side ? .on : .off
                menu.addItem(item)
            }
        }

        let floatingItem = NSMenuItem(
            title: coordinator.dockMode == .floating ? "✓ 自由拖动悬浮" : "自由拖动悬浮",
            action: #selector(selectFloatingModeAction),
            keyEquivalent: ""
        )
        floatingItem.target = self
        menu.addItem(floatingItem)

        let resetItem = NSMenuItem(title: "重置悬浮位置到左上角", action: #selector(resetToTopLeftAction), keyEquivalent: "")
        resetItem.target = self
        menu.addItem(resetItem)

        menu.addItem(.separator())

        let greenCount = coordinator.greenCount
        let markAllItem = NSMenuItem(
            title: greenCount > 0 ? "全部已完成标为已读 (\(greenCount))" : "全部已完成标为已读",
            action: #selector(markAllGreenReadAction),
            keyEquivalent: ""
        )
        markAllItem.target = self
        markAllItem.isEnabled = greenCount > 0
        menu.addItem(markAllItem)

        let hookItem = NSMenuItem(
            title: coordinator.isClaudeHookInstalled ? "✓ 已启用 Claude Code 实时审批 Hook" : "启用 Claude Code 实时审批 Hook",
            action: #selector(toggleClaudeHookAction),
            keyEquivalent: ""
        )
        hookItem.target = self
        menu.addItem(hookItem)

        let axTrusted = CodexAccessibilityMonitor.isTrusted()
        let axItem = NSMenuItem(
            title: axTrusted ? "✓ 已开启 Codex 审批与云端检测" : "开启 Codex 审批与云端检测（需授权）",
            action: #selector(requestAccessibilityPermissionAction),
            keyEquivalent: ""
        )
        axItem.target = self
        axItem.isEnabled = !axTrusted
        menu.addItem(axItem)

        let autoStartEnabled = isLaunchAgentInstalled()
        let autoStartItem = NSMenuItem(
            title: autoStartEnabled ? "✓ 开机自动启动" : "开启开机自动启动",
            action: #selector(toggleLaunchAgentAction),
            keyEquivalent: ""
        )
        autoStartItem.target = self
        menu.addItem(autoStartItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 AITrafficLight", action: #selector(quitAction), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    private func bindCoordinator() {
        coordinator.didFinishTaskPoll = { [weak self] in
            guard let self, self.capsulePanel.isVisible, self.coordinator.isNotchActive,
                  self.coordinator.isAccessibilityTrusted || self.measuredMenuItems != nil,
                  let screen = self.findNotchScreen() else { return }
            // Menus can change in the same app even when the task list is unchanged.
            _ = self.menuItems(on: screen)
        }
        coordinator.$displaySize.dropFirst().removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.applyCapsuleLayout()
                if self.coordinator.isDrawerOpen { self.positionDrawerRelativeToCapsule() }
            }
            .store(in: &cancellables)

        coordinator.detailInteraction.$presentation
            .sink { [weak self] presentation in self?.updateDrawer(for: presentation) }
            .store(in: &cancellables)

        coordinator.$tasks
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.updateStatusBarIcon()
                if self.coordinator.isDrawerOpen {
                    self.positionDrawerRelativeToCapsule()
                }
            }
            .store(in: &cancellables)

        coordinator.$selectedFilter
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.coordinator.isDrawerOpen else { return }
                self.positionDrawerRelativeToCapsule()
            }
            .store(in: &cancellables)
    }

    private func observeScreenChanges() {
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.coordinator.detailInteraction.dismiss()
                self.applyCapsuleLayout()
                if self.coordinator.isDrawerOpen {
                    self.positionDrawerRelativeToCapsule()
                }
            }
            .store(in: &cancellables)
    }

    private func observeWorkspaceChanges() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        wsCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .merge(with: wsCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification))
            .receive(on: RunLoop.main)
            .sink { [weak self] notification in
                guard let self else { return }
                if notification.name == NSWorkspace.activeSpaceDidChangeNotification ||
                    (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                    self.coordinator.detailInteraction.dismiss()
                }
                self.applyCapsuleLayout()
                self.coordinator.refreshNow()
                if self.capsulePanel.isVisible {
                    self.showCapsulePanels()
                }
            }
            .store(in: &cancellables)
    }

    private func menuItems(on screen: NSScreen) -> [CGRect]? {
        let request = NotchMenuClearance(screen: screen)
        if request != menuRequest {
            menuProbe?.cancel()
            menuProbe = nil
            menuRequest = request
            measuredMenuItems = nil
            lastMenuCheck = .distantPast
        }
        if let request, menuProbe == nil, Date().timeIntervalSince(lastMenuCheck) >= 2 {
            lastMenuCheck = Date()
            menuProbe = Task { [weak self] in
                let frames = await Task.detached(priority: .utility) { request.occupiedMenuFrames() }.value
                guard !Task.isCancelled, let self, self.menuRequest == request else { return }
                self.menuProbe = nil
                if frames != self.measuredMenuItems {
                    self.measuredMenuItems = frames
                    self.applyCapsuleLayout()
                    if self.coordinator.isDrawerOpen { self.positionDrawerRelativeToCapsule() }
                }
            }
        }
        return measuredMenuItems
    }

    private func applyCapsuleLayout() {
        let notchScreen = findNotchScreen()
        if coordinator.hasNotchScreen != (notchScreen != nil) {
            coordinator.hasNotchScreen = (notchScreen != nil)
        }

        if coordinator.dockMode == .notch, let screen = notchScreen,
           let auxLeft = screen.auxiliaryTopLeftArea, let auxRight = screen.auxiliaryTopRightArea {
            let lightsOnLeft = coordinator.notchSide == .left
            let items = menuItems(on: screen)
            let size = coordinator.displaySize
            let (left, right) = NotchWingPlacement.pair(leftArea: auxLeft, rightArea: auxRight,
                                                        lightsOnLeft: lightsOnLeft, menuItems: items,
                                                        preferredWidth: size.preferredWidth, overlap: notchOverlap,
                                                        compactLightsThreshold: 78 * size.scale)
            let lights = lightsOnLeft ? left : right
            let quotas = lightsOnLeft ? right : left
            if coordinator.compactNotchLights != lights.compactLights {
                coordinator.compactNotchLights = lights.compactLights
            }

            capsulePanel.level = notchScreenLevel
            capsulePanel.hasShadow = false
            capsulePanel.isDragEnabled = false
            if capsulePanel.frame != lights.frame { capsulePanel.setFrame(lights.frame, display: true) }
            if quotaPanel.frame != quotas.frame { quotaPanel.setFrame(quotas.frame, display: true) }
            capsulePanel.avoidBlockingMenuItems(lights.overlappingMenuFrames)
            quotaPanel.avoidBlockingMenuItems(quotas.overlappingMenuFrames)
            if capsulePanel.isVisible && !quotaPanel.isVisible {
                quotaPanel.orderFrontRegardless()
            }

            if capsulePanel.isVisible && quotaPanel.isVisible {
                notchPointer.trackGap(leftMenuArea: auxLeft, rightMenuArea: auxRight)
            } else {
                notchPointer.stop()
            }
            drawerPanel.level = notchDrawerLevel
        } else {
            notchPointer.stop()
            capsulePanel.avoidBlockingMenuItems([])
            quotaPanel.avoidBlockingMenuItems([])
            if quotaPanel.isVisible { quotaPanel.orderOut(nil) }
            capsulePanel.level = .floating
            capsulePanel.hasShadow = true

            var frame = capsulePanel.frame
            let targetOrigin: NSPoint
            if !capsulePanel.isDragEnabled || frame.origin == .zero {
                targetOrigin = loadSavedOrigin() ?? defaultTopLeftOrigin()
            } else {
                targetOrigin = frame.origin
            }
            capsulePanel.isDragEnabled = true
            let size = NSSize(width: TrafficLightCapsuleView.floatingWidth(for: coordinator.displaySize),
                              height: floatingCapsuleHeight)
            frame = NSRect(origin: capsulePanel.clampOriginToScreen(targetOrigin, size: size), size: size)
            capsulePanel.setFrame(frame, display: true)

            drawerPanel.level = .floating
        }
    }

    private func updateDrawer(for presentation: DetailInteraction.Presentation?) {
        let filter: DrawerFilter
        let pinned: Bool
        switch presentation {
        case .preview(.tasks(let selection)):
            (filter, pinned) = (selection, false)
        case .pinned(.tasks(let selection)):
            (filter, pinned) = (selection, true)
        default:
            guard coordinator.isDrawerOpen else { return }
            coordinator.isDrawerOpen = false
            removeDrawerEventMonitors()
            drawerPanel.orderOut(nil)
            return
        }
        if coordinator.selectedFilter != filter { coordinator.selectedFilter = filter }
        let opening = !coordinator.isDrawerOpen
        if opening {
            coordinator.isDrawerOpen = true
            if (coordinator.lastUpdated ?? .distantPast).timeIntervalSinceNow < -1.5 {
                coordinator.refreshNow()
            }
        }
        positionDrawerRelativeToCapsule()
        if pinned {
            drawerPanel.makeKeyAndOrderFront(nil)
        } else if opening {
            drawerPanel.orderFrontRegardless()
        }
        if opening { installDrawerEventMonitors() }
    }

    private func dismissDrawer() {
        guard coordinator.isDrawerOpen else { return }
        coordinator.detailInteraction.dismiss()
    }

    private func dismissUnlessDrawerPinned() {
        if case .pinned(.tasks) = coordinator.detailInteraction.presentation { return }
        coordinator.detailInteraction.dismiss()
    }

    private func removeDrawerEventMonitors() {
        drawerEventMonitors.forEach(NSEvent.removeMonitor)
        drawerEventMonitors.removeAll()
    }

    private func installDrawerEventMonitors() {
        removeDrawerEventMonitors()
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] event in
            self?.handleDrawerEvent(event, isLocal: false)
        }) { drawerEventMonitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            self?.handleDrawerEvent(event, isLocal: true)
            return event
        }) { drawerEventMonitors.append(local) }
    }

    private func handleDrawerEvent(_ event: NSEvent, isLocal: Bool) {
        if event.type == .mouseMoved {
            // Previews stay non-key while the user reads or crosses the panel.
            let inside = NSMouseInRect(NSEvent.mouseLocation, drawerPanel.frame, false)
            coordinator.detailInteraction.hoverPanel(for: .tasks(coordinator.selectedFilter), inside: inside)
        } else if !isLocal || (event.window !== drawerPanel && event.window !== capsulePanel) {
            dismissDrawer()
        }
    }

    private func positionDrawerRelativeToCapsule() {
        let count = coordinator.filteredTasks.count
        let desiredHeight: CGFloat
        if count == 0 {
            desiredHeight = 228
        } else {
            desiredHeight = min(460, max(196, 98 + CGFloat(count) * 62))
        }

        let capsuleFrame = capsulePanel.frame
        let screen = capsulePanel.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var x: CGFloat
        if coordinator.isNotchActive, let notchScreen = findNotchScreen(),
           let auxLeft = notchScreen.auxiliaryTopLeftArea,
           let auxRight = notchScreen.auxiliaryTopRightArea {
            let notchCenterX = (auxLeft.maxX + auxRight.minX) * 0.5
            let sideOffset: CGFloat = coordinator.notchSide == .left ? -36 : 36
            x = notchCenterX - drawerWidth * 0.5 + sideOffset
        } else {
            x = capsuleFrame.minX
        }

        if x + drawerWidth > visible.maxX - 8 {
            x = visible.maxX - drawerWidth - 8
        }
        if x < visible.minX + 8 {
            x = visible.minX + 8
        }

        let gap: CGFloat = coordinator.isNotchActive ? 6 : 8
        var y = capsuleFrame.minY - gap - desiredHeight
        if y < visible.minY + 8 {
            y = min(visible.maxY - desiredHeight - 8, capsuleFrame.maxY + gap)
        }

        drawerPanel.setFrame(NSRect(x: x, y: y, width: drawerWidth, height: desiredHeight), display: true)
    }

    private func updateStatusBarIcon() {
        guard let button = statusItem?.button else { return }
        let image = NSImage(systemSymbolName: "trafficlight", accessibilityDescription: "AI 红绿灯")
            ?? NSImage(systemSymbolName: "circle.grid.3x3.fill", accessibilityDescription: "AI 红绿灯")
        image?.isTemplate = true
        button.image = image

        let alertCount = coordinator.redCount + coordinator.greenCount
        button.title = alertCount > 0 ? " \(alertCount)" : ""
    }

    private func defaultTopLeftOrigin() -> NSPoint {
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSPoint(x: visible.minX + 16, y: visible.maxY - floatingCapsuleHeight - 12)
    }

    private func saveOrigin(_ origin: NSPoint) {
        let dict: [String: Double] = ["x": origin.x, "y": origin.y]
        UserDefaults.standard.set(dict, forKey: positionDefaultsKey)
    }

    private func loadSavedOrigin() -> NSPoint? {
        guard let dict = UserDefaults.standard.dictionary(forKey: positionDefaultsKey),
              let x = dict["x"] as? Double,
              let y = dict["y"] as? Double else {
            return nil
        }
        let point = NSPoint(x: x, y: y)
        let onAnyScreen = NSScreen.screens.contains { $0.visibleFrame.insetBy(dx: -40, dy: -40).contains(point) }
        return onAnyScreen ? point : nil
    }

    private func resetToTopLeft() {
        dismissUnlessDrawerPinned()
        coordinator.dockMode = .floating
        saveDockMode(.floating)
        let origin = defaultTopLeftOrigin()
        saveOrigin(origin)
        applyCapsuleLayout()
        capsulePanel.setFrameOrigin(origin)
        if coordinator.isDrawerOpen {
            positionDrawerRelativeToCapsule()
        }
    }

    @objc private func toggleCapsuleVisibility() {
        if capsulePanel.isVisible {
            notchPointer.stop()
            coordinator.detailInteraction.hoverTaskHousing(nil)
            coordinator.detailInteraction.dismiss()
            quotaPanel.orderOut(nil)
            capsulePanel.orderOut(nil)
        } else {
            applyCapsuleLayout()
            showCapsulePanels()
        }
    }

    @objc private func selectDisplaySize(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let size = InstrumentSize(rawValue: raw) else { return }
        coordinator.displaySize = size
    }

    @objc private func selectNotchSideAction(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let side = NotchSide(rawValue: raw) else { return }
        selectNotchSide(side)
    }

    private func selectNotchSide(_ side: NotchSide) {
        guard findNotchScreen() != nil else { return }
        dismissUnlessDrawerPinned()
        coordinator.notchSide = side
        UserDefaults.standard.set(side.rawValue, forKey: notchSideDefaultsKey)
        coordinator.dockMode = .notch
        saveDockMode(.notch)
        applyCapsuleLayout()
        if coordinator.isDrawerOpen {
            positionDrawerRelativeToCapsule()
        }
    }

    @objc private func selectFloatingModeAction() {
        dismissUnlessDrawerPinned()
        coordinator.dockMode = .floating
        saveDockMode(.floating)
        applyCapsuleLayout()
        if coordinator.isDrawerOpen {
            positionDrawerRelativeToCapsule()
        }
    }

    private func toggleDockModeAction() {
        if coordinator.dockMode == .notch {
            selectFloatingModeAction()
        } else {
            selectNotchSide(coordinator.notchSide)
        }
    }

    @objc private func resetToTopLeftAction() {
        if !capsulePanel.isVisible {
            capsulePanel.orderFrontRegardless()
        }
        resetToTopLeft()
    }

    @objc private func markAllGreenReadAction() {
        coordinator.markAllGreenRead()
    }

    @objc private func toggleClaudeHookAction() {
        coordinator.toggleClaudeHook()
    }

    @objc private func requestAccessibilityPermissionAction() {
        coordinator.requestAccessibilityPermission()
    }

    @objc private func toggleLaunchAgentAction() {
        let plistURL = launchAgentURL()
        if isLaunchAgentInstalled() {
            try? FileManager.default.removeItem(at: plistURL)
        } else {
            installLaunchAgent(at: plistURL)
        }
    }

    @objc private func quitAction() {
        NSApp.terminate(nil)
    }

    private func launchAgentURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(launchAgentLabel).plist", isDirectory: false)
    }

    private func isLaunchAgentInstalled() -> Bool {
        FileManager.default.fileExists(atPath: launchAgentURL().path)
    }

    private func installLaunchAgent(at url: URL) {
        let execPath = Bundle.main.executablePath ?? ProcessInfo.processInfo.arguments[0]
        let plist: [String: Any] = [
            "Label": launchAgentLabel,
            "ProgramArguments": [execPath],
            "RunAtLoad": true,
            "KeepAlive": false
        ]
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
            try? data.write(to: url, options: .atomic)
        }
    }
}

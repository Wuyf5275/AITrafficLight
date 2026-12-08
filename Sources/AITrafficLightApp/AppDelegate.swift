import AITrafficLightCore
import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let coordinator = MonitorCoordinator()
    private var capsulePanel: FloatingCapsulePanel!
    private var drawerPanel: DrawerPanel!
    private var statusItem: NSStatusItem!
    private var globalClickMonitor: Any?
    private var hoverTransition: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    private let positionDefaultsKey = "AITrafficLight.CapsuleOrigin"
    private let dockModeDefaultsKey = "AITrafficLight.DockMode"
    private let launchAgentLabel = "com.aitrafficlight.app"

    private let floatingCapsuleHeight: CGFloat = 36
    private let notchOverlap: CGFloat = 14
    private let drawerWidth: CGFloat = 424
    private let summaryWidth: CGFloat = 320

    private var notchScreenLevel: NSWindow.Level {
        NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
    }

    private var notchDrawerLevel: NSWindow.Level {
        NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        loadDockModePreference()
        setupCapsulePanel()
        setupDrawerPanel()
        setupStatusBar()
        bindCoordinator()
        observeScreenChanges()
        observeWorkspaceChanges()

        applyCapsuleLayout()
        coordinator.start()
        capsulePanel.orderFrontRegardless()
        if CommandLine.arguments.contains("--preview") {
            togglePreview()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator.stop()
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
        }
    }

    private func loadDockModePreference() {
        let notchedScreen = findNotchScreen()
        coordinator.hasNotchScreen = (notchedScreen != nil)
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

        let capsuleView = TrafficLightCapsuleView(
            coordinator: coordinator,
            onTapLight: { [weak self] in self?.handleLightTapped(filter: $0) },
            onRedHover: { [weak self] in self?.handleRedHover($0) }
        )
        let hosting = NSHostingView(rootView: capsuleView)
        hosting.frame = NSRect(origin: .zero, size: rect.size)
        hosting.autoresizingMask = [.width, .height]
        capsulePanel.contentView = hosting

        capsulePanel.onDragMoved = { [weak self] _ in
            guard let self, self.coordinator.isDrawerOpen else { return }
            self.positionDrawerRelativeToCapsule()
        }
        capsulePanel.onDragEnded = { [weak self] origin in
            self?.saveOrigin(origin)
        }
    }

    private func setupDrawerPanel() {
        let rect = NSRect(x: 0, y: 0, width: drawerWidth, height: 240)
        drawerPanel = DrawerPanel(contentRect: rect)

        let drawerView = TaskDrawerView(
            coordinator: coordinator,
            onSummaryHover: { [weak self] in self?.handleRedHover($0) },
            onEndPreview: { [weak self] in self?.togglePreview() },
            onToggleDockMode: { [weak self] in
                self?.toggleDockModeAction()
            },
            onResetPosition: { [weak self] in
                self?.resetToTopLeft()
            },
            onClose: { [weak self] in
                self?.closeDrawer()
            }
        )
        let hosting = NSHostingView(rootView: drawerView)
        hosting.autoresizingMask = [.width, .height]
        drawerPanel.contentView = hosting
        drawerPanel.onEscapePressed = { [weak self] in
            self?.closeDrawer()
        }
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

        let previewItem = NSMenuItem(title: coordinator.isPreviewing ? "退出红绿灯预览" : "预览红绿灯",
                                     action: #selector(togglePreview), keyEquivalent: "")
        previewItem.target = self
        menu.addItem(previewItem)

        menu.addItem(.separator())

        let hasNotch = findNotchScreen() != nil
        let notchItem = NSMenuItem(
            title: coordinator.dockMode == .notch ? "✓ 固定在刘海屏" : "固定在刘海屏",
            action: #selector(selectNotchModeAction),
            keyEquivalent: ""
        )
        notchItem.target = self
        notchItem.isEnabled = hasNotch
        menu.addItem(notchItem)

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
            title: greenCount > 0 ? "将 \(greenCount) 项完成提醒标为已读" : "将完成提醒标为已读",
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
            title: axTrusted ? "✓ 已开启 Codex 云端辅助检测" : "开启 Codex 云端辅助检测（需授权）",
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
        coordinator.$liveTasks.combineLatest(coordinator.$previewTasks)
            .map { live, preview in preview ?? live }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.applyCapsuleLayout()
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
                self.coordinator.hasNotchScreen = (self.findNotchScreen() != nil)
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
            .sink { [weak self] _ in
                guard let self else { return }
                self.coordinator.refreshNow()
                if self.capsulePanel.isVisible {
                    self.capsulePanel.orderFrontRegardless()
                }
            }
            .store(in: &cancellables)
    }

    private func applyCapsuleLayout() {
        let notchScreen = findNotchScreen()
        coordinator.hasNotchScreen = (notchScreen != nil)

        if coordinator.dockMode == .notch, let screen = notchScreen, let auxRight = screen.auxiliaryTopRightArea {
            let notchHeight = max(28, screen.safeAreaInsets.top)
            let totalWidth = TrafficLightCapsuleView.requiredWidth(
                isNotch: true,
                red: coordinator.redCount,
                yellow: coordinator.yellowCount,
                green: coordinator.greenCount,
                notchOverlap: notchOverlap
            )
            let x = auxRight.minX - notchOverlap
            let y = screen.frame.maxY - notchHeight

            capsulePanel.level = notchScreenLevel
            capsulePanel.hasShadow = false
            capsulePanel.isDragEnabled = false
            capsulePanel.setFrame(NSRect(x: x, y: y, width: totalWidth, height: notchHeight), display: true)

            drawerPanel.level = notchDrawerLevel
        } else {
            let width = TrafficLightCapsuleView.requiredWidth(
                isNotch: false,
                red: coordinator.redCount,
                yellow: coordinator.yellowCount,
                green: coordinator.greenCount
            )
            capsulePanel.level = .floating
            capsulePanel.hasShadow = true
            capsulePanel.isDragEnabled = true

            var frame = capsulePanel.frame
            let targetOrigin: NSPoint
            if abs(frame.size.height - floatingCapsuleHeight) > 1 || frame.origin == .zero {
                targetOrigin = loadSavedOrigin() ?? defaultTopLeftOrigin()
            } else {
                targetOrigin = capsulePanel.clampOriginToScreen(frame.origin)
            }
            frame = NSRect(origin: targetOrigin, size: NSSize(width: width, height: floatingCapsuleHeight))
            capsulePanel.setFrame(frame, display: true)

            drawerPanel.level = .floating
        }
    }

    private func handleLightTapped(filter: DrawerFilter) {
        if coordinator.drawerPresentation == .taskList && coordinator.selectedFilter == filter {
            closeDrawer()
            return
        }
        coordinator.selectedFilter = filter
        openDrawer(.taskList)
    }

    private func handleRedHover(_ hovering: Bool) {
        hoverTransition?.cancel()
        guard coordinator.drawerPresentation != .taskList else { return }
        // Allow the pointer to cross the gap between the light and its summary.
        hoverTransition = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(hovering ? 220 : 300))
            guard !Task.isCancelled, let self, self.capsulePanel.isVisible else { return }
            if hovering && self.coordinator.drawerPresentation == .closed {
                self.openDrawer(.redSummary)
            } else if !hovering && self.coordinator.drawerPresentation == .redSummary {
                self.closeDrawer()
            }
        }
    }

    private func openDrawer(_ presentation: DrawerPresentation) {
        hoverTransition?.cancel()
        coordinator.drawerPresentation = presentation
        positionDrawerRelativeToCapsule()
        drawerPanel.orderFrontRegardless()
        installGlobalClickMonitor()
    }

    private func closeDrawer() {
        hoverTransition?.cancel()
        coordinator.drawerPresentation = .closed
        drawerPanel.orderOut(nil)
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }
    }

    private func installGlobalClickMonitor() {
        if globalClickMonitor != nil { return }
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.coordinator.isDrawerOpen else { return }
                let mouse = NSEvent.mouseLocation
                let inCapsule = self.capsulePanel.frame.contains(mouse)
                let inDrawer = self.drawerPanel.frame.contains(mouse)
                if !inCapsule && !inDrawer {
                    self.closeDrawer()
                }
            }
        }
    }

    private func positionDrawerRelativeToCapsule() {
        let count = coordinator.filteredTasks.count
        let isSummary = coordinator.drawerPresentation == .redSummary
        let width = isSummary ? summaryWidth : drawerWidth
        let desiredHeight: CGFloat
        if isSummary {
            desiredHeight = coordinator.redCount == 0 ? 52 : 86
        } else if count == 0 {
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
            x = isSummary ? capsuleFrame.minX : notchCenterX - width * 0.5 + 36
        } else {
            x = capsuleFrame.minX
        }

        if x + width > visible.maxX - 8 {
            x = visible.maxX - width - 8
        }
        if x < visible.minX + 8 {
            x = visible.minX + 8
        }

        let gap: CGFloat = coordinator.isNotchActive ? 6 : 8
        var y = capsuleFrame.minY - gap - desiredHeight
        if y < visible.minY + 8 {
            y = min(visible.maxY - desiredHeight - 8, capsuleFrame.maxY + gap)
        }

        drawerPanel.setFrame(NSRect(x: x, y: y, width: width, height: desiredHeight), display: true)
    }

    private func updateStatusBarIcon() {
        guard let button = statusItem?.button else { return }
        let image = NSImage(systemSymbolName: "trafficlight", accessibilityDescription: "AI 红绿灯")
            ?? NSImage(systemSymbolName: "circle.grid.3x3.fill", accessibilityDescription: "AI 红绿灯")
        image?.isTemplate = true
        button.image = image

        let alertCount = coordinator.redCount + coordinator.greenCount
        button.title = coordinator.isPreviewing ? " 预览" : (alertCount > 0 ? " \(alertCount)" : "")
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
            closeDrawer()
            capsulePanel.orderOut(nil)
        } else {
            applyCapsuleLayout()
            capsulePanel.orderFrontRegardless()
        }
    }

    @objc private func togglePreview() {
        coordinator.togglePreview()
        coordinator.selectedFilter = .all
        applyCapsuleLayout()
        updateStatusBarIcon()
        capsulePanel.orderFrontRegardless()
        openDrawer(.taskList)
    }

    @objc private func selectNotchModeAction() {
        guard findNotchScreen() != nil else { return }
        coordinator.dockMode = .notch
        saveDockMode(.notch)
        applyCapsuleLayout()
        if coordinator.isDrawerOpen {
            positionDrawerRelativeToCapsule()
        }
    }

    @objc private func selectFloatingModeAction() {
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
            selectNotchModeAction()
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

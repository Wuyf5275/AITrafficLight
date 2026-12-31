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
    private var cachedStatusBarImage: NSImage?
    private var lastStatusBarAlertCount: Int?
    private var globalClickMonitor: Any?
    private var cancellables = Set<AnyCancellable>()
    private var isCapturingScreenshot = false

    private let positionDefaultsKey = "AITrafficLight.CapsuleOrigin"
    private let dockModeDefaultsKey = "AITrafficLight.DockMode"
    private let notchSideDefaultsKey = "AITrafficLight.NotchSide"
    private let launchAgentLabel = "com.aitrafficlight.app"

    private let floatingCapsuleHeight: CGFloat = 36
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
        if let sideRaw = UserDefaults.standard.string(forKey: notchSideDefaultsKey),
           let savedSide = NotchSide(rawValue: sideRaw) {
            coordinator.notchSide = savedSide
        } else {
            coordinator.notchSide = .left
        }
    }

    private func saveDockMode(_ mode: DockMode) {
        UserDefaults.standard.set(mode.rawValue, forKey: dockModeDefaultsKey)
    }

    private func saveNotchSide(_ side: NotchSide) {
        UserDefaults.standard.set(side.rawValue, forKey: notchSideDefaultsKey)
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
            onTapLight: { [weak self] filter in
                self?.handleLightTapped(filter: filter)
            },
            onTapQuickSend: { [weak self] in
                self?.handleQuickSendTapped()
            }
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

        let drawerView = DrawerRootView(
            coordinator: coordinator,
            onOpenQuickSend: { [weak self] in
                self?.openQuickSend()
            },
            onSwitchToTasks: { [weak self] in
                self?.switchDrawerToTasks()
            },
            onCaptureScreenshot: { [weak self] in
                self?.captureScreenshotForQuickSend()
            },
            onSendQuickPrompt: { [weak self] in
                self?.handleQuickSendSubmit()
            },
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

        let quickSendItem = NSMenuItem(title: "新建快捷发送…", action: #selector(openQuickSendMenuAction), keyEquivalent: "n")
        quickSendItem.target = self
        menu.addItem(quickSendItem)

        let captureSendItem = NSMenuItem(title: "截图并快捷发送…", action: #selector(captureQuickSendMenuAction), keyEquivalent: "")
        captureSendItem.target = self
        menu.addItem(captureSendItem)

        menu.addItem(.separator())

        let hasNotch = findNotchScreen() != nil
        let notchLeftItem = NSMenuItem(
            title: (coordinator.dockMode == .notch && coordinator.notchSide == .left) ? "✓ 固定在刘海左侧" : "固定在刘海左侧",
            action: #selector(selectNotchLeftModeAction),
            keyEquivalent: ""
        )
        notchLeftItem.target = self
        notchLeftItem.isEnabled = hasNotch
        menu.addItem(notchLeftItem)

        let notchRightItem = NSMenuItem(
            title: (coordinator.dockMode == .notch && coordinator.notchSide == .right) ? "✓ 固定在刘海右侧" : "固定在刘海右侧",
            action: #selector(selectNotchRightModeAction),
            keyEquivalent: ""
        )
        notchRightItem.target = self
        notchRightItem.isEnabled = hasNotch
        menu.addItem(notchRightItem)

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
            title: axTrusted ? "✓ 已开启 AGY 跳转与 Codex 云端权限" : "开启 AGY 跳转与 Codex 云端权限（需授权）",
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
        coordinator.$tasks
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

        coordinator.$drawerMode
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.coordinator.isDrawerOpen else { return }
                self.positionDrawerRelativeToCapsule()
            }
            .store(in: &cancellables)

        coordinator.$quickSendAttachments
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.coordinator.isComposerOpen else { return }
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
                self.coordinator.refreshIfStale(minInterval: 0.8)
                if self.capsulePanel.isVisible {
                    self.capsulePanel.orderFrontRegardless()
                }
            }
            .store(in: &cancellables)
    }

    private func applyCapsuleLayout() {
        let notchScreen = findNotchScreen()
        let hasNotch = (notchScreen != nil)
        if coordinator.hasNotchScreen != hasNotch {
            coordinator.hasNotchScreen = hasNotch
        }

        if coordinator.dockMode == .notch,
           let screen = notchScreen,
           let auxLeft = screen.auxiliaryTopLeftArea,
           let auxRight = screen.auxiliaryTopRightArea {
            let notchHeight = max(28, screen.safeAreaInsets.top)
            let totalWidth = TrafficLightCapsuleView.requiredWidth(
                isNotch: true,
                red: coordinator.redCount,
                yellow: coordinator.yellowCount,
                green: coordinator.greenCount,
                notchOverlap: notchOverlap
            )
            let x: CGFloat
            if coordinator.notchSide == .left {
                x = auxLeft.maxX + notchOverlap - totalWidth
            } else {
                x = auxRight.minX - notchOverlap
            }
            let y = screen.frame.maxY - notchHeight
            let targetFrame = NSRect(x: x, y: y, width: totalWidth, height: notchHeight)

            if capsulePanel.level != notchScreenLevel {
                capsulePanel.level = notchScreenLevel
            }
            if capsulePanel.hasShadow {
                capsulePanel.hasShadow = false
            }
            if capsulePanel.isDragEnabled {
                capsulePanel.isDragEnabled = false
            }
            if !framesNearlyEqual(capsulePanel.frame, targetFrame) {
                capsulePanel.setFrame(targetFrame, display: true)
            }
            if drawerPanel.level != notchDrawerLevel {
                drawerPanel.level = notchDrawerLevel
            }
        } else {
            let width = TrafficLightCapsuleView.requiredWidth(
                isNotch: false,
                red: coordinator.redCount,
                yellow: coordinator.yellowCount,
                green: coordinator.greenCount
            )
            if capsulePanel.level != .floating {
                capsulePanel.level = .floating
            }
            if !capsulePanel.hasShadow {
                capsulePanel.hasShadow = true
            }
            if !capsulePanel.isDragEnabled {
                capsulePanel.isDragEnabled = true
            }

            var frame = capsulePanel.frame
            let targetOrigin: NSPoint
            if abs(frame.size.height - floatingCapsuleHeight) > 1 || frame.origin == .zero {
                targetOrigin = loadSavedOrigin() ?? defaultTopLeftOrigin()
            } else {
                targetOrigin = capsulePanel.clampOriginToScreen(frame.origin)
            }
            frame = NSRect(origin: targetOrigin, size: NSSize(width: width, height: floatingCapsuleHeight))
            if !framesNearlyEqual(capsulePanel.frame, frame) {
                capsulePanel.setFrame(frame, display: true)
            }
            if drawerPanel.level != .floating {
                drawerPanel.level = .floating
            }
        }
    }

    private func framesNearlyEqual(_ lhs: NSRect, _ rhs: NSRect) -> Bool {
        abs(lhs.origin.x - rhs.origin.x) < 0.5 &&
        abs(lhs.origin.y - rhs.origin.y) < 0.5 &&
        abs(lhs.size.width - rhs.size.width) < 0.5 &&
        abs(lhs.size.height - rhs.size.height) < 0.5
    }

    private func handleLightTapped(filter: DrawerFilter) {
        if coordinator.isDrawerOpen && coordinator.drawerMode == .tasks && coordinator.selectedFilter == filter {
            closeDrawer()
            return
        }
        coordinator.drawerMode = .tasks
        coordinator.selectedFilter = filter
        openDrawer(activateForTyping: false)
    }

    private func handleQuickSendTapped() {
        if coordinator.isComposerOpen {
            closeDrawer()
            return
        }
        openQuickSend()
    }

    private func openQuickSend() {
        if !capsulePanel.isVisible {
            applyCapsuleLayout()
            capsulePanel.orderFrontRegardless()
        }
        coordinator.drawerMode = .quickSend
        openDrawer(activateForTyping: true)
        coordinator.requestQuickSendFocus()
    }

    private func switchDrawerToTasks() {
        coordinator.drawerMode = .tasks
        drawerPanel.becomesKeyOnlyIfNeeded = true
        positionDrawerRelativeToCapsule()
    }

    private func handleQuickSendSubmit() {
        if coordinator.submitQuickSend() {
            closeDrawer()
        }
    }

    private func captureScreenshotForQuickSend() {
        guard !isCapturingScreenshot else { return }
        guard let targetURL = try? QuickSendAttachmentStore.makeScreenshotURL() else {
            coordinator.showQuickSendFeedback("无法创建截图目录")
            return
        }

        isCapturingScreenshot = true
        closeDrawer()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                proc.arguments = ["-i", "-x", targetURL.path]
                do {
                    try proc.run()
                    proc.waitUntilExit()
                } catch {
                    // Handled below via file existence check
                }

                let capturedSize = (try? FileManager.default.attributesOfItem(atPath: targetURL.path)[.size] as? NSNumber)?.intValue ?? 0
                let didCapture = capturedSize > 0
                if !didCapture {
                    try? FileManager.default.removeItem(at: targetURL)
                }

                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isCapturingScreenshot = false
                    if didCapture {
                        self.coordinator.addQuickSendAttachments([QuickSendAttachment(fileURL: targetURL)])
                    }
                    self.openQuickSend()
                }
            }
        }
    }

    private func openDrawer(activateForTyping: Bool) {
        coordinator.isDrawerOpen = true
        drawerPanel.becomesKeyOnlyIfNeeded = !activateForTyping
        positionDrawerRelativeToCapsule()
        if activateForTyping {
            NSApp.activate(ignoringOtherApps: true)
            drawerPanel.makeKeyAndOrderFront(nil)
        } else {
            drawerPanel.orderFrontRegardless()
        }
        installGlobalClickMonitor()
    }

    private func closeDrawer() {
        coordinator.isDrawerOpen = false
        drawerPanel.becomesKeyOnlyIfNeeded = true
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
                if self.coordinator.isComposerOpen,
                   let tv = self.drawerPanel.firstResponder as? NSTextView,
                   tv.hasMarkedText() {
                    return
                }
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
        let desiredHeight: CGFloat
        if coordinator.drawerMode == .quickSend {
            desiredHeight = coordinator.quickSendAttachments.isEmpty ? 192 : 262
        } else {
            let count = coordinator.filteredTasks.count
            if count == 0 {
                desiredHeight = 228
            } else {
                desiredHeight = min(460, max(196, 98 + CGFloat(count) * 62))
            }
        }

        let capsuleFrame = capsulePanel.frame
        let screen = capsulePanel.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var x: CGFloat
        if coordinator.isNotchActive, let notchScreen = findNotchScreen(),
           let auxLeft = notchScreen.auxiliaryTopLeftArea,
           let auxRight = notchScreen.auxiliaryTopRightArea {
            let notchCenterX = (auxLeft.maxX + auxRight.minX) * 0.5
            let sideOffset: CGFloat = (coordinator.notchSide == .left) ? -36 : 36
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
        if cachedStatusBarImage == nil {
            let image = NSImage(systemSymbolName: "trafficlight", accessibilityDescription: "AI 红绿灯")
                ?? NSImage(systemSymbolName: "circle.grid.3x3.fill", accessibilityDescription: "AI 红绿灯")
            image?.isTemplate = true
            cachedStatusBarImage = image
        }
        if button.image == nil {
            button.image = cachedStatusBarImage
        }

        let alertCount = coordinator.redCount + coordinator.greenCount
        if lastStatusBarAlertCount != alertCount {
            lastStatusBarAlertCount = alertCount
            button.title = alertCount > 0 ? " \(alertCount)" : ""
        }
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

    @objc private func selectNotchLeftModeAction() {
        guard findNotchScreen() != nil else { return }
        coordinator.dockMode = .notch
        coordinator.notchSide = .left
        saveDockMode(.notch)
        saveNotchSide(.left)
        applyCapsuleLayout()
        if coordinator.isDrawerOpen {
            positionDrawerRelativeToCapsule()
        }
    }

    @objc private func selectNotchRightModeAction() {
        guard findNotchScreen() != nil else { return }
        coordinator.dockMode = .notch
        coordinator.notchSide = .right
        saveDockMode(.notch)
        saveNotchSide(.right)
        applyCapsuleLayout()
        if coordinator.isDrawerOpen {
            positionDrawerRelativeToCapsule()
        }
    }

    private func selectNotchModeAction() {
        if coordinator.notchSide == .right {
            selectNotchRightModeAction()
        } else {
            selectNotchLeftModeAction()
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

    @objc private func openQuickSendMenuAction() {
        openQuickSend()
    }

    @objc private func captureQuickSendMenuAction() {
        captureScreenshotForQuickSend()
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

private struct DrawerRootView: View {
    @ObservedObject var coordinator: MonitorCoordinator
    let onOpenQuickSend: () -> Void
    let onSwitchToTasks: () -> Void
    let onCaptureScreenshot: () -> Void
    let onSendQuickPrompt: () -> Void
    let onToggleDockMode: () -> Void
    let onResetPosition: () -> Void
    let onClose: () -> Void

    var body: some View {
        Group {
            switch coordinator.drawerMode {
            case .tasks:
                TaskDrawerView(
                    coordinator: coordinator,
                    onOpenQuickSend: onOpenQuickSend,
                    onToggleDockMode: onToggleDockMode,
                    onResetPosition: onResetPosition,
                    onClose: onClose
                )
            case .quickSend:
                QuickSendView(
                    coordinator: coordinator,
                    onSwitchToTasks: onSwitchToTasks,
                    onCaptureScreenshot: onCaptureScreenshot,
                    onSend: onSendQuickPrompt,
                    onClose: onClose
                )
            }
        }
    }
}

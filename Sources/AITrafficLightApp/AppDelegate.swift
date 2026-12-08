import AITrafficLightCore
import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let coordinator = MonitorCoordinator()
    private var islandPanel: DynamicIslandPanel!
    private var perimeterOverlayPanel: PerimeterOverlayPanel!
    private var statusItem: NSStatusItem!
    private var globalClickMonitor: Any?
    private var cancellables = Set<AnyCancellable>()

    private var isPinnedOpen = false
    private var isTransitioningDrawer = false
    private var floatingAnchorTopCenter: NSPoint?
    private var hoverOpenWorkItem: DispatchWorkItem?
    private var hoverCloseWorkItem: DispatchWorkItem?
    private var collapseShrinkWorkItem: DispatchWorkItem?

    private let positionDefaultsKey = "AINotchIsland.FloatingTopCenter"
    private let dockModeDefaultsKey = "AINotchIsland.DockMode"
    private let launchAgentLabel = "com.ainotchisland.app"

    private var notchScreenLevel: NSWindow.Level {
        NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        refreshScreenNotchMetrics()
        loadDockModePreference()
        floatingAnchorTopCenter = loadSavedFloatingTopCenter() ?? defaultFloatingTopCenter()
        setupIslandPanel()
        setupPerimeterOverlayPanel()
        setupStatusBar()
        bindCoordinator()
        observeScreenChanges()
        observeWorkspaceChanges()

        applyPanelLayout(immediate: true)
        coordinator.start()
        coordinator.handleFrontmostAppChanged()
        islandPanel.orderFrontRegardless()
        syncPerimeterOverlay(display: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator.stop()
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
        }
    }

    // MARK: - Setup

    private func refreshScreenNotchMetrics() {
        if let screen = findNotchScreen(),
           let auxLeft = screen.auxiliaryTopLeftArea,
           let auxRight = screen.auxiliaryTopRightArea {
            coordinator.hasNotchScreen = true
            coordinator.notchPhysicalWidth = max(120, auxRight.minX - auxLeft.maxX)
            coordinator.notchHeight = max(28, screen.safeAreaInsets.top)
        } else {
            coordinator.hasNotchScreen = false
            coordinator.notchPhysicalWidth = 188
            coordinator.notchHeight = 32
        }
    }

    private func loadDockModePreference() {
        if let raw = UserDefaults.standard.string(forKey: dockModeDefaultsKey),
           let saved = DockMode(rawValue: raw) {
            if saved == .notch && !coordinator.hasNotchScreen {
                coordinator.dockMode = .topIsland
            } else {
                coordinator.dockMode = saved
            }
        } else {
            coordinator.dockMode = coordinator.hasNotchScreen ? .notch : .topIsland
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

    private func setupIslandPanel() {
        let initialFrame = compactPanelFrame()
        islandPanel = DynamicIslandPanel(contentRect: initialFrame)

        let islandView = DynamicIslandView(
            coordinator: coordinator,
            onTapExpand: { [weak self] filter in
                self?.handleTapExpand(filter: filter)
            },
            onHoverChanged: { [weak self] hovering in
                self?.handleHoverChanged(hovering)
            },
            onCycleDockMode: { [weak self] in
                self?.cycleDockModeAction()
            },
            onResetPosition: { [weak self] in
                self?.resetFloatingPosition()
            },
            onClose: { [weak self] in
                self?.closeIsland()
            }
        )
        let hosting = NSHostingView(rootView: islandView)
        hosting.frame = NSRect(origin: .zero, size: initialFrame.size)
        hosting.autoresizingMask = [.width, .height]
        islandPanel.contentView = hosting

        islandPanel.onDragMoved = { [weak self] _ in
            self?.syncPerimeterOverlay(display: true)
        }
        islandPanel.onDragEnded = { [weak self] origin in
            guard let self else { return }
            let frame = self.islandPanel.frame
            let topCenter = NSPoint(x: frame.midX, y: frame.maxY)
            self.floatingAnchorTopCenter = topCenter
            self.saveFloatingTopCenter(topCenter)
            self.syncPerimeterOverlay(display: true)
            _ = origin
        }
        islandPanel.onEscapePressed = { [weak self] in
            guard let self else { return }
            if self.coordinator.isPushSettingsOpen {
                self.coordinator.isPushSettingsOpen = false
            } else if self.coordinator.isUsagePopoverOpen {
                self.coordinator.isUsagePopoverOpen = false
            } else if self.coordinator.isPlatformPickerOpen {
                self.coordinator.isPlatformPickerOpen = false
            } else {
                self.closeIsland()
            }
        }
    }

    private func setupPerimeterOverlayPanel() {
        let overlayRect = perimeterOverlayFrame(for: islandPanel.frame)
        perimeterOverlayPanel = PerimeterOverlayPanel(contentRect: overlayRect)

        let overlayView = WhalePerimeterOverlayView(coordinator: coordinator)
        let hosting = NSHostingView(rootView: overlayView)
        hosting.frame = NSRect(origin: .zero, size: overlayRect.size)
        hosting.autoresizingMask = [.width, .height]
        perimeterOverlayPanel.contentView = hosting
    }

    private func perimeterOverlayFrame(for baseFrame: NSRect) -> NSRect {
        let side = IslandPerimeterMetrics.sideMargin
        let bottom = IslandPerimeterMetrics.bottomMargin
        return NSRect(
            x: baseFrame.minX - side,
            y: baseFrame.minY - bottom,
            width: baseFrame.width + side * 2,
            height: baseFrame.height + bottom
        )
    }

    private func syncPerimeterOverlay(display: Bool = true) {
        guard perimeterOverlayPanel != nil, islandPanel != nil else { return }
        // Only mount the click-through excursion overlay during `.working` (0% GPU/CPU when idle/attention/done!).
        // The instant `.attention` triggers, the overlay hides immediately and the pet snaps back into the left box.
        let shouldShow = (coordinator.activeMood == .working) && islandPanel.isVisible
        if shouldShow {
            perimeterOverlayPanel.level = NSWindow.Level(rawValue: islandPanel.level.rawValue + 1)
            let target = perimeterOverlayFrame(for: islandPanel.frame)
            if abs(perimeterOverlayPanel.frame.width - target.width) > 0.5
                || abs(perimeterOverlayPanel.frame.height - target.height) > 0.5
                || abs(perimeterOverlayPanel.frame.minX - target.minX) > 0.5
                || abs(perimeterOverlayPanel.frame.minY - target.minY) > 0.5 {
                perimeterOverlayPanel.setFrame(target, display: display)
            }
            perimeterOverlayPanel.orderFrontRegardless()
        } else {
            perimeterOverlayPanel.orderOut(nil)
        }
    }

    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        updateStatusBarIcon()

        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    // MARK: - Menu Bar

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let toggleTitle = islandPanel.isVisible ? "隐藏 AI 灵动岛" : "显示 AI 灵动岛"
        let toggleItem = NSMenuItem(title: toggleTitle, action: #selector(toggleIslandVisibility), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)

        let expandTitle = coordinator.isDrawerOpen ? "收起灵动岛面板" : "展开灵动岛面板"
        let expandItem = NSMenuItem(title: expandTitle, action: #selector(toggleExpandAction), keyEquivalent: "")
        expandItem.target = self
        menu.addItem(expandItem)

        menu.addItem(.separator())

        // 5-skin theme submenu
        let themeMenuItem = NSMenuItem(title: "切换皮肤：\(coordinator.theme.menuTitle)", action: nil, keyEquivalent: "")
        let themeSubmenu = NSMenu()
        for item in IslandTheme.allCases {
            let entry = NSMenuItem(
                title: coordinator.theme == item ? "✓ \(item.menuTitle)" : item.menuTitle,
                action: #selector(selectThemeMenuAction(_:)),
                keyEquivalent: ""
            )
            entry.target = self
            entry.representedObject = item.rawValue
            themeSubmenu.addItem(entry)
        }
        themeMenuItem.submenu = themeSubmenu
        menu.addItem(themeMenuItem)

        // Agent platform selection submenu (default: 全量)
        let platformTitle = "监控平台：\(coordinator.platformSummaryLabel)"
        let platformMenuItem = NSMenuItem(title: platformTitle, action: nil, keyEquivalent: "")
        let platformSubmenu = NSMenu()

        let allPlatformsItem = NSMenuItem(
            title: coordinator.isAllAppsEnabled ? "✓ 全量平台（全部监控）" : "全量平台（全部监控）",
            action: #selector(enableAllPlatformsMenuAction),
            keyEquivalent: ""
        )
        allPlatformsItem.target = self
        platformSubmenu.addItem(allPlatformsItem)

        let nonePlatformsItem = NSMenuItem(
            title: coordinator.enabledApps.isEmpty ? "✓ 全不选（暂停监控）" : "全不选（暂停监控）",
            action: #selector(disableAllPlatformsMenuAction),
            keyEquivalent: ""
        )
        nonePlatformsItem.target = self
        platformSubmenu.addItem(nonePlatformsItem)
        platformSubmenu.addItem(.separator())

        for app in AIApp.allCases {
            let enabled = coordinator.isAppEnabled(app)
            let entry = NSMenuItem(
                title: enabled ? "✓ \(app.selectorTitle)" : app.selectorTitle,
                action: #selector(togglePlatformMenuAction(_:)),
                keyEquivalent: ""
            )
            entry.target = self
            entry.representedObject = app.rawValue
            platformSubmenu.addItem(entry)
        }
        platformMenuItem.submenu = platformSubmenu
        menu.addItem(platformMenuItem)

        // Local usage & daily budget alert submenu
        let todayFormatted = UsageSnapshot.formatTokens(coordinator.usageSnapshot.todayTotalTokens)
        let budgetSummary: String
        if coordinator.dailyTokenBudget > 0, let ratio = coordinator.budgetUsageRatio {
            let pct = Int(round(ratio * 100.0))
            budgetSummary = "今日用量：\(todayFormatted)（预算 \(pct)%）"
        } else {
            budgetSummary = "今日用量：\(todayFormatted)"
        }
        let usageMenuItem = NSMenuItem(title: budgetSummary, action: nil, keyEquivalent: "")
        let usageSubmenu = NSMenu()
        let budgetPresets: [(Int, String)] = [
            (0, "关闭每日预算提醒（仅统计）"),
            (5_000_000, "每日提醒阈值：5M tokens"),
            (10_000_000, "每日提醒阈值：10M tokens"),
            (20_000_000, "每日提醒阈值：20M tokens"),
            (50_000_000, "每日提醒阈值：50M tokens")
        ]
        for (limit, label) in budgetPresets {
            let entry = NSMenuItem(
                title: coordinator.dailyTokenBudget == limit ? "✓ \(label)" : label,
                action: #selector(selectDailyBudgetMenuAction(_:)),
                keyEquivalent: ""
            )
            entry.target = self
            entry.tag = limit
            usageSubmenu.addItem(entry)
        }
        usageMenuItem.submenu = usageSubmenu
        menu.addItem(usageMenuItem)

        let activeTargetNames = coordinator.pushConfig.activeTargets.map { $0.channel.shortName }
        let pushTitle = coordinator.pushConfig.enabled && !activeTargetNames.isEmpty
            ? "手机/手表推送：已开启（\(activeTargetNames.joined(separator: " + "))）"
            : "手机/手表推送联动（Bark / 钉钉 / 飞书 / 企微）..."
        let pushMenuItem = NSMenuItem(title: pushTitle, action: #selector(openPushSettingsMenuAction), keyEquivalent: "")
        pushMenuItem.target = self
        menu.addItem(pushMenuItem)

        // Showcase animation preview submenu
        let previewLabel: String
        if let override = coordinator.previewMoodOverride {
            previewLabel = "试看动画效果：\(override.displayName)中"
        } else {
            previewLabel = "试看动画效果"
        }
        let previewMenuItem = NSMenuItem(title: previewLabel, action: nil, keyEquivalent: "")
        let previewSubmenu = NSMenu()
        let realItem = NSMenuItem(
            title: coordinator.previewMoodOverride == nil ? "✓ 真实实时监控" : "恢复真实实时监控",
            action: #selector(selectPreviewMoodAction(_:)),
            keyEquivalent: ""
        )
        realItem.target = self
        realItem.representedObject = "real"
        previewSubmenu.addItem(realItem)
        previewSubmenu.addItem(.separator())

        let previewMoods: [(IslandMood, String)] = [
            (.idle, "空闲打盹"),
            (.working, "进行中干活"),
            (.attention, "等你拍板提醒"),
            (.done, "已完成庆祝")
        ]
        for (mood, title) in previewMoods {
            let entry = NSMenuItem(
                title: coordinator.previewMoodOverride == mood ? "✓ \(title)" : title,
                action: #selector(selectPreviewMoodAction(_:)),
                keyEquivalent: ""
            )
            entry.target = self
            entry.representedObject = mood.rawValue
            previewSubmenu.addItem(entry)
        }
        previewMenuItem.submenu = previewSubmenu
        menu.addItem(previewMenuItem)

        menu.addItem(.separator())

        // Dock mode controls
        let hasNotch = findNotchScreen() != nil
        let notchItem = NSMenuItem(
            title: coordinator.dockMode == .notch ? "✓ 刘海屏融合模式" : "刘海屏融合模式",
            action: #selector(selectNotchModeAction),
            keyEquivalent: ""
        )
        notchItem.target = self
        notchItem.isEnabled = hasNotch
        menu.addItem(notchItem)

        let topIslandItem = NSMenuItem(
            title: coordinator.dockMode == .topIsland ? "✓ 屏幕顶部灵动岛" : "屏幕顶部灵动岛",
            action: #selector(selectTopIslandModeAction),
            keyEquivalent: ""
        )
        topIslandItem.target = self
        menu.addItem(topIslandItem)

        let floatingItem = NSMenuItem(
            title: coordinator.dockMode == .floating ? "✓ 自由拖动悬浮岛" : "自由拖动悬浮岛",
            action: #selector(selectFloatingModeAction),
            keyEquivalent: ""
        )
        floatingItem.target = self
        menu.addItem(floatingItem)

        let hoverItem = NSMenuItem(
            title: coordinator.hoverToExpand ? "✓ 鼠标滑入自动展开" : "鼠标滑入自动展开",
            action: #selector(toggleHoverExpandAction),
            keyEquivalent: ""
        )
        hoverItem.target = self
        menu.addItem(hoverItem)

        let autoReadItem = NSMenuItem(
            title: coordinator.autoReadGreen ? "✓ 看完自动消除绿色提醒" : "看完自动消除绿色提醒",
            action: #selector(toggleAutoReadGreenAction),
            keyEquivalent: ""
        )
        autoReadItem.target = self
        menu.addItem(autoReadItem)

        if coordinator.dockMode == .floating {
            let resetItem = NSMenuItem(title: "重置悬浮位置到顶部居中", action: #selector(resetFloatingPositionAction), keyEquivalent: "")
            resetItem.target = self
            menu.addItem(resetItem)
        }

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
            title: axTrusted ? "✓ 已开启辅助功能（精确跳转 & 云端检测）" : "开启辅助功能（精确跳转 & 云端检测）",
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

        let quitItem = NSMenuItem(title: "退出 AI 灵动岛", action: #selector(quitAction), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    // MARK: - Reactive Bindings

    private func bindCoordinator() {
        coordinator.$tasks
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.updateStatusBarIcon()
                self.applyPanelLayout(immediate: false)
            }
            .store(in: &cancellables)

        coordinator.$previewMoodOverride
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.updateStatusBarIcon()
                self.applyPanelLayout(immediate: false)
            }
            .store(in: &cancellables)

        coordinator.$selectedFilter
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.coordinator.isDrawerOpen else { return }
                self.applyPanelLayout(immediate: false)
            }
            .store(in: &cancellables)

        coordinator.$isPlatformPickerOpen
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.coordinator.isDrawerOpen else { return }
                self.applyPanelLayout(immediate: false)
            }
            .store(in: &cancellables)

        coordinator.$isUsagePopoverOpen
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.coordinator.isDrawerOpen else { return }
                self.applyPanelLayout(immediate: false)
            }
            .store(in: &cancellables)

        coordinator.$isPushSettingsOpen
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] open in
                guard let self, self.coordinator.isDrawerOpen else { return }
                self.applyPanelLayout(immediate: false)
                if open {
                    self.islandPanel.allowKeyWindow = true
                    NSApp.activate(ignoringOtherApps: true)
                    self.islandPanel.makeKeyAndOrderFront(nil)
                }
            }
            .store(in: &cancellables)

        coordinator.$theme
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.updateStatusBarIcon()
                self.syncPerimeterOverlay(display: true)
            }
            .store(in: &cancellables)
    }

    private func observeScreenChanges() {
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.refreshScreenNotchMetrics()
                if self.coordinator.dockMode == .notch && !self.coordinator.hasNotchScreen {
                    self.coordinator.dockMode = .topIsland
                }
                self.applyPanelLayout(immediate: true)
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
                self.coordinator.handleFrontmostAppChanged()
                self.coordinator.refreshNow()
                if self.islandPanel.isVisible {
                    self.islandPanel.orderFrontRegardless()
                    self.syncPerimeterOverlay(display: false)
                }
            }
            .store(in: &cancellables)
    }

    // MARK: - Dynamic Island Frame & Spring Choreography

    private func targetScreen() -> NSScreen? {
        if coordinator.isNotchActive, let notchScreen = findNotchScreen() {
            return notchScreen
        }
        return islandPanel?.screen ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func compactPanelFrame() -> NSRect {
        let compact = IslandMetrics.compactIslandSize(for: coordinator)

        if coordinator.isNotchActive,
           let screen = findNotchScreen(),
           let auxLeft = screen.auxiliaryTopLeftArea,
           let auxRight = screen.auxiliaryTopRightArea {
            let panelW = compact.width
            let panelH = compact.height + 6
            // Lock left/right wing edges directly to auxLeft.maxX and auxRight.minX with zero rounding drift
            let x = auxLeft.maxX - IslandMetrics.notchWingWidth - IslandMetrics.topEarCompact
            let y = screen.frame.maxY - panelH
            _ = auxRight
            return NSRect(x: x, y: y, width: panelW, height: panelH)
        }

        if coordinator.dockMode == .topIsland, let screen = targetScreen() {
            let panelW = compact.width + 8
            let panelH = compact.height + 8
            let x = round(screen.frame.midX - panelW * 0.5)
            let y = screen.frame.maxY - panelH
            return NSRect(x: x, y: y, width: panelW, height: panelH)
        }

        // Free floating pill
        let pad = IslandMetrics.floatingCompactPad
        let panelW = compact.width + pad * 2
        let panelH = compact.height + pad * 2
        let topCenter = currentFloatingTopCenter()
        let x = round(topCenter.x - panelW * 0.5)
        let y = round(topCenter.y - panelH)
        let clampedOrigin = clampRectOrigin(NSPoint(x: x, y: y), size: NSSize(width: panelW, height: panelH))
        return NSRect(origin: clampedOrigin, size: NSSize(width: panelW, height: panelH))
    }

    private func expandedPanelFrame() -> NSRect {
        let expanded = IslandMetrics.expandedIslandSize(for: coordinator)
        let hPad = IslandMetrics.expandedHorizontalPad
        let bPad = IslandMetrics.expandedBottomPad
        let topPad: CGFloat = coordinator.isFusedToTop ? 0 : 8
        let panelW = expanded.width + hPad * 2
        let panelH = expanded.height + bPad + topPad

        if coordinator.isNotchActive,
           let screen = findNotchScreen(),
           let auxLeft = screen.auxiliaryTopLeftArea,
           let auxRight = screen.auxiliaryTopRightArea {
            let notchCenterX = (auxLeft.maxX + auxRight.minX) * 0.5
            let x = round(notchCenterX - panelW * 0.5)
            let y = screen.frame.maxY - panelH
            return NSRect(x: x, y: y, width: panelW, height: panelH)
        }

        if coordinator.dockMode == .topIsland, let screen = targetScreen() {
            let x = round(screen.frame.midX - panelW * 0.5)
            let y = screen.frame.maxY - panelH
            return NSRect(x: x, y: y, width: panelW, height: panelH)
        }

        // Free floating expanded card anchored to pill's top-center
        let topCenter = currentFloatingTopCenter()
        let x = round(topCenter.x - panelW * 0.5)
        let y = round(topCenter.y - panelH)
        let clampedOrigin = clampRectOrigin(NSPoint(x: x, y: y), size: NSSize(width: panelW, height: panelH))
        return NSRect(origin: clampedOrigin, size: NSSize(width: panelW, height: panelH))
    }

    private func applyPanelLayout(immediate: Bool) {
        guard islandPanel != nil else { return }
        if !immediate && isTransitioningDrawer {
            return
        }
        refreshScreenNotchMetrics()

        islandPanel.level = coordinator.isFusedToTop ? notchScreenLevel : .floating
        islandPanel.isDragEnabled = (coordinator.dockMode == .floating && !coordinator.isDrawerOpen)
        islandPanel.allowKeyWindow = coordinator.isDrawerOpen

        let targetFrame = coordinator.isDrawerOpen ? expandedPanelFrame() : compactPanelFrame()
        if immediate || abs(islandPanel.frame.width - targetFrame.width) > 0.5 || abs(islandPanel.frame.height - targetFrame.height) > 0.5 || abs(islandPanel.frame.minX - targetFrame.minX) > 0.5 || abs(islandPanel.frame.minY - targetFrame.minY) > 0.5 {
            islandPanel.setFrame(targetFrame, display: true)
        }
        syncPerimeterOverlay(display: true)
    }

    private func handleTapExpand(filter: DrawerFilter) {
        hoverOpenWorkItem?.cancel()
        hoverCloseWorkItem?.cancel()

        if coordinator.isDrawerOpen && isPinnedOpen && coordinator.selectedFilter == filter {
            closeIsland()
            return
        }
        coordinator.selectedFilter = filter
        openIsland(pinned: true)
    }

    private func handleHoverChanged(_ hovering: Bool) {
        if hovering {
            hoverCloseWorkItem?.cancel()
            guard coordinator.hoverToExpand, !coordinator.isDrawerOpen else { return }
            hoverOpenWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, !self.coordinator.isDrawerOpen else { return }
                    self.openIsland(pinned: false)
                }
            }
            hoverOpenWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.26, execute: work)
        } else {
            hoverOpenWorkItem?.cancel()
            guard coordinator.isDrawerOpen,
                  !isPinnedOpen,
                  !coordinator.isPlatformPickerOpen,
                  !coordinator.isUsagePopoverOpen,
                  !coordinator.isPushSettingsOpen else { return }
            hoverCloseWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self,
                          self.coordinator.isDrawerOpen,
                          !self.isPinnedOpen,
                          !self.coordinator.isPlatformPickerOpen,
                          !self.coordinator.isUsagePopoverOpen,
                          !self.coordinator.isPushSettingsOpen else { return }
                    self.closeIsland()
                }
            }
            hoverCloseWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.36, execute: work)
        }
    }

    private func openIsland(pinned: Bool) {
        collapseShrinkWorkItem?.cancel()
        if pinned {
            isPinnedOpen = true
        }

        if !coordinator.isDrawerOpen {
            // 1. Expand invisible window canvas first so compact island stays pixel-locked at top-center
            isTransitioningDrawer = true
            let targetFrame = expandedPanelFrame()
            islandPanel.level = coordinator.isFusedToTop ? notchScreenLevel : .floating
            islandPanel.isDragEnabled = false
            islandPanel.allowKeyWindow = true
            islandPanel.setFrame(targetFrame, display: false)
            islandPanel.orderFrontRegardless()
            syncPerimeterOverlay(display: false)

            // 2. Trigger silky SwiftUI spring expansion on next tick
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.coordinator.isDrawerOpen = true
                self.isTransitioningDrawer = false
                self.installGlobalClickMonitor()
            }
        } else {
            isTransitioningDrawer = false
            applyPanelLayout(immediate: false)
        }
    }

    private func closeIsland() {
        hoverOpenWorkItem?.cancel()
        hoverCloseWorkItem?.cancel()
        collapseShrinkWorkItem?.cancel()
        isPinnedOpen = false

        guard coordinator.isDrawerOpen else { return }
        isTransitioningDrawer = true
        coordinator.isPlatformPickerOpen = false
        coordinator.isUsagePopoverOpen = false
        coordinator.isPushSettingsOpen = false
        coordinator.isDrawerOpen = false

        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }

        // Wait for spring collapse to finish before shrinking the NSPanel back to compact bounds
        let shrink = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isTransitioningDrawer = false
                guard !self.coordinator.isDrawerOpen else { return }
                self.islandPanel.allowKeyWindow = false
                self.islandPanel.isDragEnabled = (self.coordinator.dockMode == .floating)
                self.islandPanel.setFrame(self.compactPanelFrame(), display: true)
                self.syncPerimeterOverlay(display: true)
            }
        }
        collapseShrinkWorkItem = shrink
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.36, execute: shrink)
    }

    private func installGlobalClickMonitor() {
        if globalClickMonitor != nil { return }
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.coordinator.isDrawerOpen else { return }
                // Keep drawer open while configuring push settings so user can click DingTalk/Bark/Browser to copy Webhook URLs
                if self.coordinator.isPushSettingsOpen { return }
                let mouse = NSEvent.mouseLocation
                if !self.islandPanel.frame.contains(mouse) {
                    self.closeIsland()
                }
            }
        }
    }

    // MARK: - Floating Position Persistence

    private func defaultFloatingTopCenter() -> NSPoint {
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSPoint(x: round(visible.midX), y: visible.maxY - 6)
    }

    private func currentFloatingTopCenter() -> NSPoint {
        if let anchor = floatingAnchorTopCenter {
            return anchor
        }
        let resolved = loadSavedFloatingTopCenter() ?? defaultFloatingTopCenter()
        floatingAnchorTopCenter = resolved
        return resolved
    }

    private func saveFloatingTopCenter(_ point: NSPoint) {
        let dict: [String: Double] = ["x": point.x, "y": point.y]
        UserDefaults.standard.set(dict, forKey: positionDefaultsKey)
    }

    private func loadSavedFloatingTopCenter() -> NSPoint? {
        guard let dict = UserDefaults.standard.dictionary(forKey: positionDefaultsKey),
              let x = dict["x"] as? Double,
              let y = dict["y"] as? Double else {
            return nil
        }
        let point = NSPoint(x: x, y: y)
        let onAnyScreen = NSScreen.screens.contains { $0.visibleFrame.insetBy(dx: -60, dy: -60).contains(point) }
        return onAnyScreen ? point : nil
    }

    private func clampRectOrigin(_ origin: NSPoint, size: NSSize) -> NSPoint {
        let screen = targetScreen() ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return origin }
        let minX = visible.minX + 6
        let maxX = max(minX, visible.maxX - size.width - 6)
        let minY = visible.minY + 6
        let maxY = max(minY, visible.maxY - size.height - 4)
        return NSPoint(
            x: min(max(origin.x, minX), maxX),
            y: min(max(origin.y, minY), maxY)
        )
    }

    private func resetFloatingPosition() {
        let pt = defaultFloatingTopCenter()
        floatingAnchorTopCenter = pt
        saveFloatingTopCenter(pt)
        coordinator.dockMode = .floating
        saveDockMode(.floating)
        let compact = IslandMetrics.compactIslandSize(for: coordinator)
        let pad = IslandMetrics.floatingCompactPad
        let panelW = compact.width + pad * 2
        let panelH = compact.height + pad * 2
        let frame = NSRect(x: round(pt.x - panelW * 0.5), y: round(pt.y - panelH), width: panelW, height: panelH)
        if coordinator.isDrawerOpen {
            applyPanelLayout(immediate: true)
        } else {
            islandPanel.setFrame(frame, display: true)
            syncPerimeterOverlay(display: true)
        }
    }

    // MARK: - Status Bar Icon

    private func updateStatusBarIcon() {
        guard let button = statusItem?.button else { return }
        let symbol = coordinator.theme.symbolName
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "AI 灵动岛")
            ?? NSImage(systemSymbolName: "sparkles", accessibilityDescription: "AI 灵动岛")
        image?.isTemplate = true
        button.image = image

        let alertCount = coordinator.redCount + coordinator.greenCount
        button.title = alertCount > 0 ? " \(alertCount)" : ""
    }

    // MARK: - Actions

    @objc private func selectDailyBudgetMenuAction(_ sender: NSMenuItem) {
        coordinator.setDailyTokenBudget(sender.tag)
    }

    @objc private func openPushSettingsMenuAction() {
        if !islandPanel.isVisible {
            coordinator.isIslandVisible = true
            islandPanel.orderFrontRegardless()
            syncPerimeterOverlay(display: true)
        }
        openIsland(pinned: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self else { return }
            self.coordinator.isPlatformPickerOpen = false
            self.coordinator.isUsagePopoverOpen = false
            self.coordinator.isPushSettingsOpen = true
        }
    }

    @objc private func toggleIslandVisibility() {
        if islandPanel.isVisible {
            closeIsland()
            islandPanel.orderOut(nil)
            coordinator.isIslandVisible = false
            syncPerimeterOverlay(display: false)
        } else {
            coordinator.isIslandVisible = true
            applyPanelLayout(immediate: true)
            islandPanel.orderFrontRegardless()
            syncPerimeterOverlay(display: true)
        }
    }

    @objc private func toggleExpandAction() {
        if !islandPanel.isVisible {
            coordinator.isIslandVisible = true
            islandPanel.orderFrontRegardless()
            syncPerimeterOverlay(display: true)
        }
        if coordinator.isDrawerOpen {
            closeIsland()
        } else {
            openIsland(pinned: true)
        }
    }

    @objc private func selectThemeMenuAction(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let theme = IslandTheme(rawValue: raw) else { return }
        coordinator.selectTheme(theme)
    }

    @objc private func enableAllPlatformsMenuAction() {
        coordinator.enableAllApps()
    }

    @objc private func disableAllPlatformsMenuAction() {
        coordinator.setDisabledApps(Set(AIApp.allCases))
    }

    @objc private func togglePlatformMenuAction(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let app = AIApp(rawValue: raw) else { return }
        coordinator.toggleAppEnabled(app)
    }

    @objc private func selectPreviewMoodAction(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String else { return }
        if raw == "real" {
            coordinator.previewMoodOverride = nil
        } else if let mood = IslandMood(rawValue: raw) {
            coordinator.previewMoodOverride = mood
            if !islandPanel.isVisible {
                coordinator.isIslandVisible = true
                islandPanel.orderFrontRegardless()
                syncPerimeterOverlay(display: true)
            }
        }
    }

    @objc private func selectNotchModeAction() {
        guard findNotchScreen() != nil else { return }
        coordinator.dockMode = .notch
        saveDockMode(.notch)
        applyPanelLayout(immediate: true)
    }

    @objc private func selectTopIslandModeAction() {
        coordinator.dockMode = .topIsland
        saveDockMode(.topIsland)
        applyPanelLayout(immediate: true)
    }

    @objc private func selectFloatingModeAction() {
        coordinator.dockMode = .floating
        saveDockMode(.floating)
        applyPanelLayout(immediate: true)
    }

    private func cycleDockModeAction() {
        let modes: [DockMode] = coordinator.hasNotchScreen
            ? [.notch, .topIsland, .floating]
            : [.topIsland, .floating]
        let idx = modes.firstIndex(of: coordinator.dockMode) ?? 0
        let next = modes[(idx + 1) % modes.count]
        coordinator.dockMode = next
        saveDockMode(next)
        applyPanelLayout(immediate: true)
    }

    @objc private func toggleHoverExpandAction() {
        coordinator.setHoverToExpand(!coordinator.hoverToExpand)
    }

    @objc private func toggleAutoReadGreenAction() {
        coordinator.setAutoReadGreen(!coordinator.autoReadGreen)
    }

    @objc private func resetFloatingPositionAction() {
        if !islandPanel.isVisible {
            coordinator.isIslandVisible = true
            islandPanel.orderFrontRegardless()
        }
        resetFloatingPosition()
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

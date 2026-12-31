import AITrafficLightCore
import Combine
import Foundation

public enum DockMode: String, Codable, CaseIterable {
    case notch
    case floating
}

public enum NotchSide: String, Codable, CaseIterable {
    case left
    case right
}

public enum DrawerContentMode: Equatable {
    case tasks
    case quickSend
}

public enum DrawerFilter: String, CaseIterable, Identifiable {
    case all
    case red
    case green
    case yellow

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .all: return "全部"
        case .red: return "待处理"
        case .green: return "已完成"
        case .yellow: return "进行中"
        }
    }
}

@MainActor
public final class MonitorCoordinator: ObservableObject {
    @Published public private(set) var tasks: [TaskItem] = []
    @Published public var selectedFilter: DrawerFilter = .all
    @Published public var drawerMode: DrawerContentMode = .tasks
    @Published public var isDrawerOpen: Bool = false
    @Published public var quickSendTarget: AIApp = .antigravity
    @Published public var quickSendDraft: String = ""
    @Published public var quickSendAttachments: [QuickSendAttachment] = []
    @Published public var quickSendFocusNonce: Int = 0
    @Published public private(set) var quickSendFeedback: String?
    @Published public var isClaudeHookInstalled: Bool = false
    @Published public var isAccessibilityTrusted: Bool = CodexAccessibilityMonitor.isTrusted()
    @Published public var dockMode: DockMode = .notch
    @Published public var notchSide: NotchSide = .left
    @Published public var hasNotchScreen: Bool = false
    public private(set) var lastUpdated: Date?
    @Published public private(set) var jumpedTaskKey: String?
    @Published public private(set) var jumpBannerMessage: String?
    @Published public private(set) var claudeHookErrorMessage: String?

    private let stateStore: StateStore
    private let antigravityMonitor: AntigravityMonitor
    private let codexMonitor: CodexMonitor
    private let codexAXMonitor: CodexAccessibilityMonitor
    private let claudeMonitor: ClaudeMonitor
    private let workBuddyMonitor: WorkBuddyMonitor
    private let hookManager: ClaudeHookManager

    private let pollQueue = DispatchQueue(label: "com.aitrafficlight.poll", qos: .utility)
    private let quickSendTargetKey = "AITrafficLight.QuickSendTarget"
    private var pollTimer: DispatchSourceTimer?
    private var currentPollInterval: TimeInterval = 0
    private var activityToken: NSObjectProtocol?
    private var isPolling = false
    private var lastRefreshDispatchedAt: Date?

    public init(
        stateStore: StateStore = StateStore(),
        antigravityMonitor: AntigravityMonitor = AntigravityMonitor(),
        codexMonitor: CodexMonitor = CodexMonitor(),
        codexAXMonitor: CodexAccessibilityMonitor = CodexAccessibilityMonitor(),
        claudeMonitor: ClaudeMonitor = ClaudeMonitor(),
        workBuddyMonitor: WorkBuddyMonitor = WorkBuddyMonitor(),
        hookManager: ClaudeHookManager = ClaudeHookManager()
    ) {
        self.stateStore = stateStore
        self.antigravityMonitor = antigravityMonitor
        self.codexMonitor = codexMonitor
        self.codexAXMonitor = codexAXMonitor
        self.claudeMonitor = claudeMonitor
        self.workBuddyMonitor = workBuddyMonitor
        self.hookManager = hookManager
        self.isClaudeHookInstalled = hookManager.isInstalled()
        if let saved = UserDefaults.standard.string(forKey: quickSendTargetKey),
           let app = AIApp(rawValue: saved) {
            self.quickSendTarget = app
        }
    }

    public var redCount: Int { tasks.filter { $0.state == .red }.count }
    public var greenCount: Int { tasks.filter { $0.state == .green }.count }
    public var yellowCount: Int { tasks.filter { $0.state == .yellow }.count }
    public var isComposerOpen: Bool { isDrawerOpen && drawerMode == .quickSend }

    public var isNotchActive: Bool {
        dockMode == .notch && hasNotchScreen
    }

    public var filteredTasks: [TaskItem] {
        switch selectedFilter {
        case .all:
            return tasks
        case .red:
            return tasks.filter { $0.state == .red }
        case .green:
            return tasks.filter { $0.state == .green }
        case .yellow:
            return tasks.filter { $0.state == .yellow }
        }
    }

    public func start() {
        updatePowerAndCadence()
        refreshNow()
    }

    public func stop() {
        pollTimer?.cancel()
        pollTimer = nil
        currentPollInterval = 0
        if let token = activityToken {
            ProcessInfo.processInfo.endActivity(token)
            activityToken = nil
        }
    }

    /// Throttled refresh for high-frequency workspace activation / space switch events.
    public func refreshIfStale(minInterval: TimeInterval = 0.8) {
        if let last = lastRefreshDispatchedAt, Date().timeIntervalSince(last) < minInterval {
            return
        }
        refreshNow()
    }

    public func refreshNow() {
        guard !isPolling else { return }
        isPolling = true
        lastRefreshDispatchedAt = Date()
        let agy = antigravityMonitor
        let codex = codexMonitor
        let codexAX = codexAXMonitor
        let claude = claudeMonitor
        let workBuddy = workBuddyMonitor
        let store = stateStore

        pollQueue.async { [weak self] in
            let now = Date()
            var observed: [ObservedConversation] = []
            observed.append(contentsOf: agy.poll(now: now))
            let codexLocal = codex.poll(now: now)
            let codexMerged = codexAX.poll(existingCodexConversations: codexLocal, now: now)
            observed.append(contentsOf: codexMerged)
            observed.append(contentsOf: claude.poll(now: now))
            observed.append(contentsOf: workBuddy.poll(now: now))
            let reconciled = store.reconcile(observed: observed)
            let trusted = CodexAccessibilityMonitor.isTrusted()

            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.tasks != reconciled {
                    self.tasks = reconciled
                }
                if self.isAccessibilityTrusted != trusted {
                    self.isAccessibilityTrusted = trusted
                }
                if trusted && self.jumpBannerMessage != nil {
                    self.jumpBannerMessage = nil
                }
                self.lastUpdated = now
                self.isPolling = false
                self.updatePowerAndCadence()
            }
        }
    }

    private func updatePowerAndCadence() {
        let isActiveWork = isDrawerOpen || tasks.contains(where: { $0.state == .red || $0.state == .yellow })
        let desiredInterval: TimeInterval = isActiveWork ? 2.0 : 4.0
        let leewayMs: Int = isActiveWork ? 300 : 600

        if isActiveWork {
            if activityToken == nil {
                activityToken = ProcessInfo.processInfo.beginActivity(
                    options: [.userInitiatedAllowingIdleSystemSleep],
                    reason: "Monitor active AI desktop conversation states"
                )
            }
        } else if let token = activityToken {
            ProcessInfo.processInfo.endActivity(token)
            activityToken = nil
        }

        if pollTimer == nil || abs(currentPollInterval - desiredInterval) > 0.05 {
            pollTimer?.cancel()
            currentPollInterval = desiredInterval
            let timer = DispatchSource.makeTimerSource(queue: pollQueue)
            timer.schedule(
                deadline: .now() + desiredInterval,
                repeating: desiredInterval,
                leeway: .milliseconds(leewayMs)
            )
            timer.setEventHandler { [weak self] in
                Task { @MainActor [weak self] in
                    self?.refreshNow()
                }
            }
            pollTimer = timer
            timer.resume()
        }
    }

    @discardableResult
    public func jump(to task: TaskItem) -> Bool {
        let outcome = AppJumper.jump(to: task)
        switch outcome {
        case .jumped, .openedWorkspaceFolder:
            jumpBannerMessage = nil
            jumpedTaskKey = task.uniqueKey
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                if self?.jumpedTaskKey == task.uniqueKey {
                    self?.jumpedTaskKey = nil
                }
            }
            return true

        case .needsAccessibilityForAntigravity:
            isAccessibilityTrusted = false
            let msg = "未开辅助功能权限，仅切回 AGY 主窗口；请点「去授权」勾选 AITrafficLight"
            showJumpBanner(msg)
            return false

        case .missingWorkspaceForCLI:
            showJumpBanner("未找到该 CLI 任务对应的本地工作目录")
            return false
        }
    }

    private func showJumpBanner(_ message: String) {
        jumpBannerMessage = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 8.0) { [weak self] in
            if self?.jumpBannerMessage == message {
                self?.jumpBannerMessage = nil
            }
        }
    }

    public func markRead(_ task: TaskItem) {
        stateStore.markRead(task: task)
        tasks.removeAll { $0.uniqueKey == task.uniqueKey }
        refreshNow()
    }

    public func markAllGreenRead() {
        stateStore.markAllGreenRead(currentTasks: tasks)
        tasks.removeAll { $0.state == .green }
        refreshNow()
    }

    public func toggleClaudeHook() {
        claudeHookErrorMessage = nil
        do {
            if hookManager.isInstalled() {
                try hookManager.uninstall()
            } else {
                try hookManager.install()
            }
            isClaudeHookInstalled = hookManager.isInstalled()
        } catch {
            isClaudeHookInstalled = hookManager.isInstalled()
            let message = error.localizedDescription
            claudeHookErrorMessage = message
            DispatchQueue.main.asyncAfter(deadline: .now() + 8.0) { [weak self] in
                if self?.claudeHookErrorMessage == message {
                    self?.claudeHookErrorMessage = nil
                }
            }
        }
    }

    public func requestAccessibilityPermission() {
        CodexAccessibilityMonitor.requestPermissionPrompt()
        isAccessibilityTrusted = CodexAccessibilityMonitor.isTrusted()
    }

    public func setQuickSendTarget(_ app: AIApp) {
        quickSendTarget = app
        quickSendFeedback = nil
        UserDefaults.standard.set(app.rawValue, forKey: quickSendTargetKey)
    }

    public func requestQuickSendFocus() {
        quickSendFocusNonce &+= 1
    }

    public func addQuickSendAttachments(_ newItems: [QuickSendAttachment]) {
        guard !newItems.isEmpty else { return }
        quickSendAttachments.append(contentsOf: newItems)
        quickSendFeedback = nil
    }

    public func removeQuickSendAttachment(_ attachment: QuickSendAttachment) {
        quickSendAttachments.removeAll { $0.id == attachment.id }
    }

    public func clearQuickSendComposer() {
        quickSendDraft = ""
        quickSendAttachments.removeAll()
        quickSendFeedback = nil
    }

    public func showQuickSendFeedback(_ message: String) {
        quickSendFeedback = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) { [weak self] in
            if self?.quickSendFeedback == message {
                self?.quickSendFeedback = nil
            }
        }
    }

    @discardableResult
    public func submitQuickSend() -> Bool {
        let prompt = quickSendDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let attachments = quickSendAttachments
        guard !prompt.isEmpty || !attachments.isEmpty else { return false }

        let outcome = QuickSender.send(prompt: prompt, attachments: attachments, to: quickSendTarget)
        switch outcome {
        case .emptyPrompt:
            return false
        case .openedDeepLink(_, let copiedCount):
            quickSendDraft = ""
            quickSendAttachments.removeAll()
            quickSendFeedback = nil
            if copiedCount > 0 {
                showQuickSendFeedback("已附带 \(copiedCount) 张截图并同步到剪贴板")
            }
            return true
        case .copiedAndActivated(let app, let copiedCount):
            quickSendDraft = ""
            quickSendAttachments.removeAll()
            if copiedCount > 0 {
                showQuickSendFeedback("已复制 \(copiedCount) 张截图，请在 \(app.displayName) 中按 ⌘V 粘贴")
            } else {
                showQuickSendFeedback("已复制到剪贴板，请在 \(app.displayName) 中直接粘贴")
            }
            return true
        }
    }
}

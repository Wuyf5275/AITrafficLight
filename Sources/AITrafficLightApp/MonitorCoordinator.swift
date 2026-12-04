import AITrafficLightCore
import Combine
import Foundation

public enum DockMode: String, Codable, CaseIterable {
    case notch
    case topIsland
    case floating

    public var label: String {
        switch self {
        case .notch: return "刘海岛"
        case .topIsland: return "顶置岛"
        case .floating: return "悬浮岛"
        }
    }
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
    @Published public var isDrawerOpen: Bool = false
    @Published public var isClaudeHookInstalled: Bool = false
    @Published public var isAccessibilityTrusted: Bool = CodexAccessibilityMonitor.isTrusted()
    @Published public var dockMode: DockMode = .notch
    @Published public var hasNotchScreen: Bool = false
    @Published public var notchPhysicalWidth: CGFloat = 188
    @Published public var notchHeight: CGFloat = 34
    @Published public var theme: IslandTheme = .minimalCat
    @Published public var hoverToExpand: Bool = true
    @Published public var previewMoodOverride: IslandMood? = nil
    @Published public private(set) var pokeNonce: Int = 0
    @Published public private(set) var pokeToastText: String? = nil
    @Published public private(set) var lastUpdated: Date?
    @Published public private(set) var jumpedTaskKey: String?

    private let stateStore: StateStore
    private let antigravityMonitor: AntigravityMonitor
    private let codexMonitor: CodexMonitor
    private let codexAXMonitor: CodexAccessibilityMonitor
    private let claudeMonitor: ClaudeMonitor
    private let hookManager: ClaudeHookManager

    private let pollQueue = DispatchQueue(label: "com.ainotchisland.poll", qos: .utility)
    private var pollTimer: DispatchSourceTimer?
    private var activityToken: NSObjectProtocol?
    private var isPolling = false
    private var pokeClearTask: DispatchWorkItem?

    private static let themeDefaultsKey = "AINotchIsland.Theme"
    private static let hoverExpandDefaultsKey = "AINotchIsland.HoverExpand"

    public init(
        stateStore: StateStore = StateStore(),
        antigravityMonitor: AntigravityMonitor = AntigravityMonitor(),
        codexMonitor: CodexMonitor = CodexMonitor(),
        codexAXMonitor: CodexAccessibilityMonitor = CodexAccessibilityMonitor(),
        claudeMonitor: ClaudeMonitor = ClaudeMonitor(),
        hookManager: ClaudeHookManager = ClaudeHookManager()
    ) {
        self.stateStore = stateStore
        self.antigravityMonitor = antigravityMonitor
        self.codexMonitor = codexMonitor
        self.codexAXMonitor = codexAXMonitor
        self.claudeMonitor = claudeMonitor
        self.hookManager = hookManager
        self.isClaudeHookInstalled = hookManager.isInstalled()

        if let rawTheme = UserDefaults.standard.string(forKey: Self.themeDefaultsKey),
           let savedTheme = IslandTheme(rawValue: rawTheme) {
            self.theme = savedTheme
        }
        if UserDefaults.standard.object(forKey: Self.hoverExpandDefaultsKey) != nil {
            self.hoverToExpand = UserDefaults.standard.bool(forKey: Self.hoverExpandDefaultsKey)
        }
    }

    public var effectiveTasks: [TaskItem] {
        guard let previewMood = previewMoodOverride else {
            return tasks
        }
        return Self.previewTasks(for: previewMood)
    }

    public var redCount: Int { effectiveTasks.filter { $0.state == .red }.count }
    public var greenCount: Int { effectiveTasks.filter { $0.state == .green }.count }
    public var yellowCount: Int { effectiveTasks.filter { $0.state == .yellow }.count }

    public var activeMood: IslandMood {
        if let previewMoodOverride {
            return previewMoodOverride
        }
        return IslandMood.resolve(red: redCount, yellow: yellowCount, green: greenCount)
    }

    public var isNotchActive: Bool {
        dockMode == .notch && hasNotchScreen
    }

    public var isFusedToTop: Bool {
        isNotchActive || dockMode == .topIsland
    }

    public var filteredTasks: [TaskItem] {
        let source = effectiveTasks
        switch selectedFilter {
        case .all:
            return source
        case .red:
            return source.filter { $0.state == .red }
        case .green:
            return source.filter { $0.state == .green }
        case .yellow:
            return source.filter { $0.state == .yellow }
        }
    }

    public func selectTheme(_ newTheme: IslandTheme) {
        theme = newTheme
        UserDefaults.standard.set(newTheme.rawValue, forKey: Self.themeDefaultsKey)
    }

    public func setHoverToExpand(_ enabled: Bool) {
        hoverToExpand = enabled
        UserDefaults.standard.set(enabled, forKey: Self.hoverExpandDefaultsKey)
    }

    public func pokeCompanion() {
        pokeNonce += 1
        pokeToastText = theme.pokeMessage(count: pokeNonce)
        pokeClearTask?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.pokeToastText = nil
            }
        }
        pokeClearTask = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: work)
    }

    public func start() {
        if activityToken == nil {
            activityToken = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiatedAllowingIdleSystemSleep],
                reason: "Monitor AI desktop conversation states in real time"
            )
        }
        refreshNow()

        pollTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: pollQueue)
        timer.schedule(deadline: .now() + 1.5, repeating: 1.5, leeway: .milliseconds(250))
        timer.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                self?.refreshNow()
            }
        }
        pollTimer = timer
        timer.resume()
    }

    public func stop() {
        pollTimer?.cancel()
        pollTimer = nil
        if let token = activityToken {
            ProcessInfo.processInfo.endActivity(token)
            activityToken = nil
        }
    }

    public func refreshNow() {
        guard !isPolling else { return }
        isPolling = true
        let agy = antigravityMonitor
        let codex = codexMonitor
        let codexAX = codexAXMonitor
        let claude = claudeMonitor
        let store = stateStore

        pollQueue.async { [weak self] in
            let now = Date()
            var observed: [ObservedConversation] = []
            observed.append(contentsOf: agy.poll(now: now))
            let codexLocal = codex.poll(now: now)
            let codexMerged = codexAX.poll(existingCodexConversations: codexLocal, now: now)
            observed.append(contentsOf: codexMerged)
            observed.append(contentsOf: claude.poll(now: now))
            let reconciled = store.reconcile(observed: observed)
            let trusted = CodexAccessibilityMonitor.isTrusted()

            Task { @MainActor [weak self] in
                guard let self else { return }
                self.tasks = reconciled
                self.isAccessibilityTrusted = trusted
                self.lastUpdated = now
                self.isPolling = false
            }
        }
    }

    public func jump(to task: TaskItem) {
        guard previewMoodOverride == nil else {
            jumpedTaskKey = task.uniqueKey
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                if self?.jumpedTaskKey == task.uniqueKey { self?.jumpedTaskKey = nil }
            }
            return
        }
        AppJumper.jump(to: task)
        jumpedTaskKey = task.uniqueKey
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            if self?.jumpedTaskKey == task.uniqueKey {
                self?.jumpedTaskKey = nil
            }
        }
    }

    public func markRead(_ task: TaskItem) {
        if previewMoodOverride != nil {
            previewMoodOverride = nil
            return
        }
        stateStore.markRead(task: task)
        tasks.removeAll { $0.uniqueKey == task.uniqueKey }
        refreshNow()
    }

    public func markAllGreenRead() {
        if previewMoodOverride != nil {
            previewMoodOverride = nil
            return
        }
        stateStore.markAllGreenRead(currentTasks: tasks)
        tasks.removeAll { $0.state == .green }
        refreshNow()
    }

    public func toggleClaudeHook() {
        do {
            if hookManager.isInstalled() {
                try hookManager.uninstall()
            } else {
                try hookManager.install()
            }
            isClaudeHookInstalled = hookManager.isInstalled()
        } catch {
            isClaudeHookInstalled = hookManager.isInstalled()
        }
    }

    public func requestAccessibilityPermission() {
        CodexAccessibilityMonitor.requestPermissionPrompt()
        isAccessibilityTrusted = CodexAccessibilityMonitor.isTrusted()
    }

    public static func previewTasks(for mood: IslandMood) -> [TaskItem] {
        let now = Date()
        switch mood {
        case .idle:
            return []
        case .working:
            return [
                TaskItem(
                    uniqueKey: "preview:agy-1",
                    app: .antigravity,
                    conversationId: "preview-agy-1",
                    title: "灵动岛皮肤动效优化与编译打包",
                    subtitle: "正在思考与执行",
                    state: .yellow,
                    stateTimestamp: now.timeIntervalSince1970,
                    updatedAt: now.addingTimeInterval(-18),
                    projectName: "AINotchIsland"
                ),
                TaskItem(
                    uniqueKey: "preview:codex-1",
                    app: .codex,
                    conversationId: "preview-codex-1",
                    title: "梳理月度门店数据看板异常波动",
                    subtitle: "正在执行任务",
                    state: .yellow,
                    stateTimestamp: now.timeIntervalSince1970,
                    updatedAt: now.addingTimeInterval(-45),
                    projectName: "store-boss"
                )
            ]
        case .attention:
            return [
                TaskItem(
                    uniqueKey: "preview:claude-1",
                    app: .claude,
                    conversationId: "preview-claude-1",
                    title: "重构自动化发布脚本并更新配置",
                    subtitle: "等待权限审批 (Bash)",
                    state: .red,
                    stateTimestamp: now.timeIntervalSince1970,
                    updatedAt: now.addingTimeInterval(-8),
                    projectName: "deploy-kit"
                ),
                TaskItem(
                    uniqueKey: "preview:agy-2",
                    app: .antigravity,
                    conversationId: "preview-agy-2",
                    title: "设计首页数据卡片交互方案",
                    subtitle: "正在思考与执行",
                    state: .yellow,
                    stateTimestamp: now.timeIntervalSince1970,
                    updatedAt: now.addingTimeInterval(-25),
                    projectName: "store-boss"
                ),
                TaskItem(
                    uniqueKey: "preview:codex-2",
                    app: .codex,
                    conversationId: "preview-codex-2",
                    title: "整理本周工作复盘摘要",
                    subtitle: "已完成，待查看",
                    state: .green,
                    stateTimestamp: now.timeIntervalSince1970,
                    updatedAt: now.addingTimeInterval(-110),
                    projectName: "weekly-notes"
                )
            ]
        case .done:
            return [
                TaskItem(
                    uniqueKey: "preview:agy-3",
                    app: .antigravity,
                    conversationId: "preview-agy-3",
                    title: "生成新款灵动岛 5 套动画皮肤",
                    subtitle: "已完成，待查看",
                    state: .green,
                    stateTimestamp: now.timeIntervalSince1970,
                    updatedAt: now.addingTimeInterval(-20),
                    projectName: "AINotchIsland"
                ),
                TaskItem(
                    uniqueKey: "preview:claude-2",
                    app: .claude,
                    conversationId: "preview-claude-2",
                    title: "核对移动端页面适配细节",
                    subtitle: "已完成，待查看",
                    state: .green,
                    stateTimestamp: now.timeIntervalSince1970,
                    updatedAt: now.addingTimeInterval(-190),
                    projectName: "web-ui"
                )
            ]
        }
    }
}

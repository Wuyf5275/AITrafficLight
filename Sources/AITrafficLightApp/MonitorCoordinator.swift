import AITrafficLightCore
import Combine
import Foundation

public enum DockMode: String, Codable, CaseIterable {
    case notch
    case floating
}

enum NotchSide: String, CaseIterable {
    case left
    case right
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
    @Published var notchSide: NotchSide = .right
    @Published public var hasNotchScreen: Bool = false
    @Published public private(set) var lastUpdated: Date?
    @Published public private(set) var jumpedTaskKey: String?
    @Published public private(set) var claudeHookErrorMessage: String?

    private let stateStore: StateStore
    private let antigravityMonitor: AntigravityMonitor
    private let codexMonitor: CodexMonitor
    private let codexAXMonitor: CodexAccessibilityMonitor
    private let claudeMonitor: ClaudeMonitor
    private let workBuddyMonitor: WorkBuddyMonitor
    private let hookManager: ClaudeHookManager

    private let pollQueue = DispatchQueue(label: "com.aitrafficlight.poll", qos: .utility)
    private var pollTimer: DispatchSourceTimer?
    private var activityToken: NSObjectProtocol?
    private var isPolling = false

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
    }

    public var redCount: Int { tasks.filter { $0.state == .red }.count }
    public var greenCount: Int { tasks.filter { $0.state == .green }.count }
    public var yellowCount: Int { tasks.filter { $0.state == .yellow }.count }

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
                self.tasks = reconciled
                self.isAccessibilityTrusted = trusted
                self.lastUpdated = now
                self.isPolling = false
            }
        }
    }

    public func jump(to task: TaskItem) {
        AppJumper.jump(to: task)
        jumpedTaskKey = task.uniqueKey
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            if self?.jumpedTaskKey == task.uniqueKey {
                self?.jumpedTaskKey = nil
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
}

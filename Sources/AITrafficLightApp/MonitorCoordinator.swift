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

    var label: String { self == .left ? "左侧" : "右侧" }
    var opposite: Self { self == .left ? .right : .left }
}

@MainActor
public final class MonitorCoordinator: ObservableObject {
    let detailInteraction = DetailInteraction()
    @Published public private(set) var tasks: [TaskItem] = []
    @Published private(set) var codexQuotaState = QuotaDisplayState()
    @Published private(set) var antigravityQuotaState = QuotaDisplayState(retainLastSuccess: true)
    @Published private var quotaReadsInFlight: Set<AIApp> = []
    var isRefreshingQuota: Bool { !quotaReadsInFlight.isEmpty }
    var canRefreshQuota: Bool { quotaSession != nil && quotaReadsInFlight.count < 2 }
    var codexQuota: [QuotaWindow] { codexQuotaState.windows }
    var antigravityQuota: [QuotaWindow] { antigravityQuotaState.windows }
    @Published public var selectedFilter: DrawerFilter = .all
    @Published public var isDrawerOpen: Bool = false
    @Published public var isClaudeHookInstalled: Bool = false
    @Published public var isAccessibilityTrusted: Bool = CodexAccessibilityMonitor.isTrusted()
    @Published public var dockMode: DockMode = .notch
    @Published var displaySize: InstrumentSize = UserDefaults.standard.string(forKey: InstrumentSize.defaultsKey)
        .flatMap(InstrumentSize.init(rawValue:)) ?? .standard {
        didSet { UserDefaults.standard.set(displaySize.rawValue, forKey: InstrumentSize.defaultsKey) }
    }
    @Published var notchSide: NotchSide = .left
    @Published var compactNotchLights = false
    @Published public var hasNotchScreen: Bool = false
    public private(set) var lastUpdated: Date?
    var didFinishTaskPoll: (() -> Void)?
    @Published public private(set) var jumpedTaskKey: String?
    @Published public private(set) var claudeHookErrorMessage: String?

    private let stateStore: StateStore
    private let antigravityMonitor: AntigravityMonitor
    private let codexMonitor: CodexMonitor
    private let codexAXMonitor: CodexAccessibilityMonitor
    private let claudeMonitor: ClaudeMonitor
    private let hookManager: ClaudeHookManager

    private let pollQueue = DispatchQueue(label: "com.aitrafficlight.poll", qos: .utility)
    private var pollTimer: DispatchSourceTimer?
    private static let quotaPollInterval: TimeInterval = 180
    private static let firstQuotaRetry: TimeInterval = 15
    private var codexQuotaTimer: DispatchSourceTimer?
    private var antigravityQuotaTimer: Task<Void, Never>?
    private var antigravityRetryDelay = firstQuotaRetry
    private var quotaExpiry: Task<Void, Never>?
    private var quotaSession: UUID?
    private let codexQuotaQueue = DispatchQueue(label: "com.aitrafficlight.quota.codex", qos: .utility)
    private let antigravityQuotaQueue = DispatchQueue(label: "com.aitrafficlight.quota.antigravity", qos: .utility)
    private let codexQuotaReader = CodexQuotaReader()
    private let antigravityQuotaReader = AntigravityQuotaReader()
    private var activityToken: NSObjectProtocol?
    private var isPolling = false
    private var pollRevision: UInt = 0
    private var pollInterval: TimeInterval = 1.5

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
    }

    public var redCount: Int { tasks.filter { $0.state == .red }.count }
    public var greenCount: Int { tasks.filter { $0.state == .green }.count }
    public var yellowCount: Int { tasks.filter { $0.state == .yellow }.count }

    public var isNotchActive: Bool {
        dockMode == .notch && hasNotchScreen
    }

    var instrumentScale: CGFloat {
        isNotchActive && compactNotchLights ? min(displaySize.scale, 1) : displaySize.scale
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
        pollTimer?.cancel()
        pollInterval = 1.5
        let timer = DispatchSource.makeTimerSource(queue: pollQueue)
        timer.schedule(deadline: .now() + pollInterval, repeating: pollInterval, leeway: .milliseconds(250))
        timer.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                self?.refreshNow()
            }
        }
        pollTimer = timer
        timer.resume()
        refreshNow()
        startQuotaMonitoring()
    }

    private func startQuotaMonitoring() {
        stopQuotaMonitoring()
        let session = UUID()
        quotaSession = session
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + Self.quotaPollInterval, repeating: Self.quotaPollInterval, leeway: .seconds(3))
        timer.setEventHandler { [weak self] in
            guard self?.quotaSession == session else { return }
            self?.readCodexQuota(session: session)
        }
        codexQuotaTimer = timer
        timer.resume()
        retryQuota()
    }

    func retryQuota() {
        guard let session = quotaSession else { return }
        readCodexQuota(session: session)
        readAntigravityQuota(session: session)
    }

    private func readCodexQuota(session: UUID) {
        let reader = codexQuotaReader
        readQuota(.codex, on: codexQuotaQueue, session: session, read: { reader.reading() }) {
            $0.codexQuotaState.receive($1, now: $2)
        }
    }

    private func readAntigravityQuota(session: UUID) {
        antigravityQuotaTimer?.cancel()
        antigravityQuotaTimer = nil
        let reader = antigravityQuotaReader
        readQuota(.antigravity, on: antigravityQuotaQueue, session: session, read: { reader.reading() }) { coordinator, reading, now in
            coordinator.antigravityQuotaState.receive(reading, now: now)
            coordinator.scheduleAntigravityQuota(session: session)
        }
    }

    private func scheduleAntigravityQuota(session: UUID) {
        let delay: TimeInterval
        switch antigravityQuotaState.status {
        case .stale, .failed:
            delay = antigravityRetryDelay
            antigravityRetryDelay = min(delay * 2, Self.quotaPollInterval)
        default:
            delay = Self.quotaPollInterval
            antigravityRetryDelay = Self.firstQuotaRetry
        }
        antigravityQuotaTimer = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard let self, !Task.isCancelled, self.quotaSession == session else { return }
            self.readAntigravityQuota(session: session)
        }
    }

    private func readQuota(_ provider: AIApp, on queue: DispatchQueue, session: UUID,
                           read: @escaping @Sendable () -> QuotaReading,
                           publish: @escaping @MainActor (MonitorCoordinator, QuotaReading, Date) -> Void) {
        guard !quotaReadsInFlight.contains(provider) else { return }
        quotaReadsInFlight.insert(provider)
        queue.async { [weak self] in
            let reading = read()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.quotaSession == session else { return }
                publish(self, reading, Date())
                self.quotaReadsInFlight.remove(provider)
                self.scheduleQuotaExpiry()
            }
        }
    }

    private func scheduleQuotaExpiry() {
        quotaExpiry?.cancel()
        guard let session = quotaSession,
              let deadline = [codexQuotaState.nextExpiry, antigravityQuotaState.nextExpiry].compactMap({ $0 }).min()
        else { return }
        quotaExpiry = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow))) }
            catch { return }
            guard let self, self.quotaSession == session else { return }
            let now = Date()
            self.codexQuotaState.expire(at: now)
            let wasLive = self.antigravityQuotaState.status == .live
            self.antigravityQuotaState.expire(at: now)
            if wasLive && self.antigravityQuotaState.status == .stale {
                self.readAntigravityQuota(session: session)
            }
            self.scheduleQuotaExpiry()
        }
    }

    private func stopQuotaMonitoring() {
        quotaSession = nil
        codexQuotaTimer?.cancel()
        codexQuotaTimer = nil
        antigravityQuotaTimer?.cancel()
        antigravityQuotaTimer = nil
        antigravityRetryDelay = Self.firstQuotaRetry
        quotaExpiry?.cancel()
        quotaExpiry = nil
        quotaReadsInFlight.removeAll()
        codexQuotaState = QuotaDisplayState()
        antigravityQuotaState = QuotaDisplayState(retainLastSuccess: true)
    }

    public func stop() {
        stopQuotaMonitoring()
        pollTimer?.cancel()
        pollTimer = nil
        pollRevision &+= 1
        if let token = activityToken {
            ProcessInfo.processInfo.endActivity(token)
            activityToken = nil
        }
    }

    public func refreshNow() {
        guard !isPolling else { return }
        isPolling = true
        let revision = pollRevision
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
                self.isPolling = false
                // A pending scan must not restore a task that was just acknowledged.
                guard revision == self.pollRevision else {
                    if self.pollTimer != nil { self.refreshNow() }
                    return
                }
                let changed = self.tasks != reconciled
                if changed { self.tasks = reconciled }
                if self.isAccessibilityTrusted != trusted { self.isAccessibilityTrusted = trusted }
                self.lastUpdated = now
                self.didFinishTaskPoll?()
                let busy = changed || self.isDrawerOpen || reconciled.contains { $0.state != .green }
                let interval: TimeInterval = busy ? 1.5 : 6
                if self.pollInterval != interval {
                    self.pollInterval = interval
                    self.pollTimer?.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(250))
                }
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
        pollRevision &+= 1
        stateStore.markRead(task: task)
        tasks.removeAll { $0.uniqueKey == task.uniqueKey }
        refreshNow()
    }

    public func markAllGreenRead() {
        pollRevision &+= 1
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

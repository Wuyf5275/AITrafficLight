import Foundation

public final class StateStore: @unchecked Sendable {
    public let storageURL: URL
    private let lock = NSLock()
    private var state: PersistedState
    private var previouslyActiveKeys: Set<String> = []

    public static func defaultStorageURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("AITrafficLight", isDirectory: true)
            .appendingPathComponent("state.json", isDirectory: false)
    }

    public init(storageURL: URL = StateStore.defaultStorageURL(), initialNow: Date = Date()) {
        self.storageURL = storageURL
        if let data = try? Data(contentsOf: storageURL),
           let decoded = try? JSONDecoder().decode(PersistedState.self, from: data) {
            self.state = decoded
        } else {
            self.state = PersistedState(baselineTimestamp: initialNow.timeIntervalSince1970)
            saveLocked()
        }
    }

    public var currentPersistedState: PersistedState {
        lock.lock()
        defer { lock.unlock() }
        return state
    }

    public func reconcile(
        observed: [ObservedConversation],
        now: Date = Date(),
        redLightTimeout: TimeInterval = 0
    ) -> [TaskItem] {
        lock.lock()
        defer { lock.unlock() }

        var result: [TaskItem] = []
        result.reserveCapacity(observed.count)

        for item in observed {
            let key = item.uniqueKey
            switch item.rawStatus {
            case .needsInput(let reason, let stamp):
                if let receipt = state.timedOutWaitReceipts?[key], stamp <= receipt.requestStamp {
                    continue
                }
                let dismissedAt = state.dismissedRedStamps[key]
                if dismissedAt == nil || stamp > dismissedAt! + 1.0 {
                    previouslyActiveKeys.insert(key)
                    let timedOut = redLightTimeout > 0 && now.timeIntervalSince1970 - stamp >= redLightTimeout
                    let detail = reason.isEmpty ? item.subtitle : reason
                    result.append(TaskItem(
                        uniqueKey: key,
                        app: item.app,
                        conversationId: item.conversationId,
                        title: item.title,
                        subtitle: timedOut ? "等待超时 · \(detail)" : detail,
                        state: timedOut ? .green : .red,
                        stateTimestamp: stamp,
                        updatedAt: item.updatedAt,
                        projectName: item.projectName,
                        isTimedOutWaiting: timedOut
                    ))
                }

            case .running:
                previouslyActiveKeys.insert(key)
                result.append(TaskItem(
                    uniqueKey: key,
                    app: item.app,
                    conversationId: item.conversationId,
                    title: item.title,
                    subtitle: item.subtitle.isEmpty ? "正在运行中" : item.subtitle,
                    state: .yellow,
                    stateTimestamp: item.updatedAt.timeIntervalSince1970,
                    updatedAt: item.updatedAt,
                    projectName: item.projectName
                ))

            case .completed(let stamp):
                let isPostBaseline = stamp > state.baselineTimestamp
                let wasActiveInSession = previouslyActiveKeys.contains(key)
                let acknowledgedAt = state.acknowledgedCompletedStamps[key]
                let notYetAcknowledged = (acknowledgedAt == nil) || (stamp > acknowledgedAt! + 1.0)

                if (wasActiveInSession || isPostBaseline) && notYetAcknowledged {
                    result.append(TaskItem(
                        uniqueKey: key,
                        app: item.app,
                        conversationId: item.conversationId,
                        title: item.title,
                        subtitle: item.subtitle.isEmpty ? "已完成，待查看" : item.subtitle,
                        state: .green,
                        stateTimestamp: stamp,
                        updatedAt: item.updatedAt,
                        projectName: item.projectName
                    ))
                }

            case .idle:
                break
            }
        }

        result.sort { lhs, rhs in
            if lhs.state.priority != rhs.state.priority {
                return lhs.state.priority < rhs.state.priority
            }
            return lhs.updatedAt > rhs.updatedAt
        }
        return result
    }

    public func markRead(task: TaskItem, now: Date = Date()) {
        guard task.state != .yellow else { return }
        lock.lock()
        defer { lock.unlock() }

        markReadLocked(task: task, now: now)
        pruneOldStampsLocked(now: now)
        saveLocked()
    }

    public func markAllGreenRead(currentTasks: [TaskItem], now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }

        var changed = false
        for task in currentTasks where task.state == .green {
            markReadLocked(task: task, now: now)
            changed = true
        }
        if changed {
            pruneOldStampsLocked(now: now)
            saveLocked()
        }
    }

    private func markReadLocked(task: TaskItem, now: Date) {
        let ackStamp = max(task.stateTimestamp, now.timeIntervalSince1970)
        if task.isTimedOutWaiting {
            var receipts = state.timedOutWaitReceipts ?? [:]
            if receipts[task.uniqueKey].map({ $0.requestStamp <= task.stateTimestamp }) ?? true {
                receipts[task.uniqueKey] = .init(requestStamp: task.stateTimestamp, readAt: ackStamp)
                state.timedOutWaitReceipts = receipts
            }
        } else if task.state == .red {
            state.dismissedRedStamps[task.uniqueKey] = ackStamp
        } else {
            state.acknowledgedCompletedStamps[task.uniqueKey] = ackStamp
            previouslyActiveKeys.remove(task.uniqueKey)
        }
    }

    private func pruneOldStampsLocked(now: Date) {
        let cutoff = now.timeIntervalSince1970 - 30 * 24 * 3600
        state.acknowledgedCompletedStamps = state.acknowledgedCompletedStamps.filter { $0.value > cutoff }
        state.dismissedRedStamps = state.dismissedRedStamps.filter { $0.value > cutoff }
        state.timedOutWaitReceipts = state.timedOutWaitReceipts?.filter { $0.value.readAt > cutoff }
    }

    private func saveLocked() {
        let dir = storageURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: storageURL, options: .atomic)
        }
    }
}

import Foundation

public final class CodexMonitor: @unchecked Sendable {
    private struct RolloutCacheKey: Hashable {
        let path: String
        let stat: FileStat
    }

    private struct RolloutSummary: Sendable {
        let pendingInput: (reason: String, stamp: TimeInterval)?
        let lastApproval: (reason: String, stamp: TimeInterval)?
        let isActiveAfterEnd: Bool
        let completedStamp: TimeInterval?
        let fileMtime: TimeInterval
    }

    private struct RolloutCacheEntry {
        let summary: RolloutSummary
        var lastAccessTick: UInt64
    }

    private struct CachedThreadRow: Sendable {
        let id: String
        let title: String
        let updatedSeconds: TimeInterval
        let projectName: String?
        let rolloutPath: String
    }

    public let baseDirectory: URL
    private let sqliteReader: SQLiteReader
    private let tailReader: TailFileReader
    private let cacheLock = NSLock()
    private var lastSuccessfulResults: [ObservedConversation] = []
    private var lastSuccessfulAt: Date?
    private let cacheTTL: TimeInterval = 30.0

    private var cachedDBPath: String?
    private var cachedDBPathResolvedAt: Date?
    private var cachedDBFingerprint: SQLiteDatabaseFingerprint?
    private var cachedDBRows: [CachedThreadRow]?
    private var cachedDBFetchedAt: Date?
    private let dbFingerprintSafetyTTL: TimeInterval = 15.0

    private var rolloutCache: [RolloutCacheKey: RolloutCacheEntry] = [:]
    private var rolloutAccessCounter: UInt64 = 0
    private let maxCachedRollouts = 128

    public init(
        baseDirectory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex", isDirectory: true),
        sqliteReader: SQLiteReader = SQLiteReader(),
        tailReader: TailFileReader = TailFileReader()
    ) {
        self.baseDirectory = baseDirectory
        self.sqliteReader = sqliteReader
        self.tailReader = tailReader
    }

    public func poll(now: Date = Date()) -> [ObservedConversation] {
        guard let dbPath = resolveStateDatabasePath(now: now) else {
            return []
        }

        guard let threadRows = loadThreadRows(dbPath: dbPath, now: now) else {
            cacheLock.lock()
            let isFresh = lastSuccessfulAt.map { now.timeIntervalSince($0) <= cacheTTL } ?? false
            let cached = isFresh ? lastSuccessfulResults : []
            cacheLock.unlock()
            return cached
        }

        var results: [ObservedConversation] = []
        results.reserveCapacity(threadRows.count)

        for (index, row) in threadRows.enumerated() {
            let updatedAt = Date(timeIntervalSince1970: row.updatedSeconds)
            let isRecent = index < 20 || now.timeIntervalSince(updatedAt) < 24 * 3600

            var rawStatus: RawConversationStatus = .idle(stamp: row.updatedSeconds)
            var subtitle = ""

            if isRecent, !row.rolloutPath.isEmpty {
                let parsed = parseOrUseCachedRollout(
                    atPath: row.rolloutPath,
                    now: now,
                    fallbackUpdatedAt: row.updatedSeconds
                )
                rawStatus = parsed.status
                subtitle = parsed.subtitle
            }

            results.append(ObservedConversation(
                app: .codex,
                conversationId: row.id,
                title: row.title,
                subtitle: subtitle,
                rawStatus: rawStatus,
                updatedAt: updatedAt,
                projectName: row.projectName
            ))
        }

        cacheLock.lock()
        lastSuccessfulResults = results
        lastSuccessfulAt = now
        cacheLock.unlock()
        return results
    }

    private func loadThreadRows(dbPath: String, now: Date) -> [CachedThreadRow]? {
        let currentFP = sqliteReader.fingerprint(forDatabasePath: dbPath)
        cacheLock.lock()
        if let currentFP,
           let cachedFP = cachedDBFingerprint,
           cachedFP == currentFP,
           let cachedRows = cachedDBRows,
           let fetchedAt = cachedDBFetchedAt,
           now.timeIntervalSince(fetchedAt) < dbFingerprintSafetyTTL {
            cacheLock.unlock()
            return cachedRows
        }
        cacheLock.unlock()

        // `+archived = 0` prevents SQLite from choosing the low-selectivity `idx_threads_archived`
        // + TEMP B-TREE full table sort, forcing an O(LIMIT) walk on `idx_threads_updated_at` (~13x faster).
        let sql = """
        SELECT id,
               coalesce(nullif(name,''), nullif(title,''), preview, first_user_message) AS display_title,
               rollout_path,
               updated_at,
               updated_at_ms,
               cwd
        FROM threads
        WHERE +archived = 0
          AND (attached_thread_parent_id IS NULL OR attached_thread_parent_id = '')
          AND (thread_source IS NULL OR thread_source != 'subagent')
          AND source NOT LIKE '{"subagent"%'
        ORDER BY updated_at DESC
        LIMIT 35
        """
        guard let rows = sqliteReader.queryOptional(databasePath: dbPath, sql: sql) else {
            return nil
        }

        var parsedRows: [CachedThreadRow] = []
        parsedRows.reserveCapacity(rows.count)
        for row in rows {
            guard let id = row["id"]?.stringValue, !id.isEmpty else { continue }
            let rawTitle = row["display_title"]?.stringValue
            let title = DateParsing.cleanTitle(rawTitle, fallback: "Codex 对话")
            let updatedSeconds: TimeInterval
            if let ms = row["updated_at_ms"]?.doubleValue, ms > 0 {
                updatedSeconds = ms / 1000.0
            } else if let sec = row["updated_at"]?.doubleValue, sec > 0 {
                updatedSeconds = sec
            } else {
                updatedSeconds = now.timeIntervalSince1970
            }
            let cwd = row["cwd"]?.stringValue
            let projectName = cwd.flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0).lastPathComponent }
            let rolloutPath = row["rollout_path"]?.stringValue ?? ""
            parsedRows.append(CachedThreadRow(
                id: id,
                title: title,
                updatedSeconds: updatedSeconds,
                projectName: projectName,
                rolloutPath: rolloutPath
            ))
        }

        cacheLock.lock()
        cachedDBFingerprint = currentFP
        cachedDBRows = parsedRows
        cachedDBFetchedAt = now
        cacheLock.unlock()
        return parsedRows
    }

    private func parseOrUseCachedRollout(
        atPath rolloutPath: String,
        now: Date,
        fallbackUpdatedAt: TimeInterval
    ) -> (status: RawConversationStatus, subtitle: String) {
        guard let stat = TailFileReader.statFile(atPath: rolloutPath) else {
            return (.idle(stamp: fallbackUpdatedAt), "")
        }

        let cacheKey = RolloutCacheKey(path: rolloutPath, stat: stat)
        cacheLock.lock()
        if var entry = rolloutCache[cacheKey] {
            rolloutAccessCounter &+= 1
            entry.lastAccessTick = rolloutAccessCounter
            rolloutCache[cacheKey] = entry
            cacheLock.unlock()
            return Self.evaluateRolloutSummary(entry.summary, now: now, fallbackUpdatedAt: fallbackUpdatedAt)
        }
        cacheLock.unlock()

        let (lines, fileMtime) = tailReader.readTailLinesUntilMatch(
            atPath: rolloutPath,
            stat: stat,
            initialBytes: 65_536,
            maxBytes: 16_777_216,
            matchAnyOf: ["\"task_started\"", "\"task_complete\"", "\"turn_aborted\""]
        )
        let summary = Self.extractRolloutSummary(lines: lines, fileMtime: fileMtime ?? fallbackUpdatedAt)

        cacheLock.lock()
        rolloutAccessCounter &+= 1
        // Drop any older stat entries for this same path before inserting the fresh one
        if rolloutCache.count >= maxCachedRollouts {
            for existingKey in rolloutCache.keys where existingKey.path == rolloutPath {
                rolloutCache.removeValue(forKey: existingKey)
            }
            while rolloutCache.count >= maxCachedRollouts,
                  let victim = rolloutCache.min(by: { $0.value.lastAccessTick < $1.value.lastAccessTick }) {
                rolloutCache.removeValue(forKey: victim.key)
            }
        }
        rolloutCache[cacheKey] = RolloutCacheEntry(summary: summary, lastAccessTick: rolloutAccessCounter)
        cacheLock.unlock()

        return Self.evaluateRolloutSummary(summary, now: now, fallbackUpdatedAt: fallbackUpdatedAt)
    }

    private func resolveStateDatabasePath(now: Date) -> String? {
        cacheLock.lock()
        if let cached = cachedDBPath,
           let resolvedAt = cachedDBPathResolvedAt,
           now.timeIntervalSince(resolvedAt) < 30.0,
           TailFileReader.statFile(atPath: cached) != nil {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        guard let items = try? FileManager.default.contentsOfDirectory(atPath: baseDirectory.path) else {
            return nil
        }
        let candidates = items.filter { $0.hasPrefix("state_") && $0.hasSuffix(".sqlite") }
        let resolved: String?
        if candidates.isEmpty {
            let fallback = baseDirectory.appendingPathComponent("state_5.sqlite").path
            resolved = TailFileReader.statFile(atPath: fallback) != nil ? fallback : nil
        } else {
            let sorted = candidates.sorted { a, b in
                let numA = Int(a.replacingOccurrences(of: "state_", with: "").replacingOccurrences(of: ".sqlite", with: "")) ?? 0
                let numB = Int(b.replacingOccurrences(of: "state_", with: "").replacingOccurrences(of: ".sqlite", with: "")) ?? 0
                return numA > numB
            }
            resolved = baseDirectory.appendingPathComponent(sorted[0]).path
        }

        cacheLock.lock()
        cachedDBPath = resolved
        cachedDBPathResolvedAt = now
        cacheLock.unlock()
        return resolved
    }

    public static func parseRolloutTail(
        lines: [String],
        fileMtime: TimeInterval,
        now: Date = Date(),
        fallbackUpdatedAt: TimeInterval
    ) -> (status: RawConversationStatus, subtitle: String) {
        let summary = extractRolloutSummary(lines: lines, fileMtime: fileMtime)
        return evaluateRolloutSummary(summary, now: now, fallbackUpdatedAt: fallbackUpdatedAt)
    }

    private static func extractRolloutSummary(
        lines: [String],
        fileMtime: TimeInterval
    ) -> RolloutSummary {
        var lastTaskStartedIdx: Int?
        var lastTaskCompleteIdx: Int?
        var lastTaskCompleteTs: TimeInterval?
        var lastTurnAbortedIdx: Int?
        var lastApprovalEventIdx: Int?
        var lastApprovalReason: String?
        var lastApprovalTs: TimeInterval?
        var lastActiveWorkIdx: Int?

        var openUserInputCalls: [String: (idx: Int, reason: String, ts: TimeInterval)] = [:]
        var pendingAsyncUserInputs: [String: (idx: Int, reason: String, ts: TimeInterval)] = [:]

        // Fast backward skip: any verified `event_msg` with `task_complete` or `turn_aborted`
        // resets all pending input/approval trackers and dominates earlier lifecycle indices.
        // Starting forward parsing at the last verified terminal event is mathematically identical
        // to parsing from index 0, while skipping thousands of older lines in multi-MB rollouts.
        var startIndex = 0
        for revIdx in stride(from: lines.count - 1, through: 0, by: -1) {
            let line = lines[revIdx]
            guard TailFileReader.utf8Contains(line, asciiNeedle: "\"event_msg\""),
                  (TailFileReader.utf8Contains(line, asciiNeedle: "\"task_complete\"")
                   || TailFileReader.utf8Contains(line, asciiNeedle: "\"turn_aborted\"")),
                  let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  (obj["type"] as? String) == "event_msg",
                  let payload = obj["payload"] as? [String: Any],
                  let pType = payload["type"] as? String,
                  (pType == "task_complete" || pType == "turn_aborted") else {
                continue
            }
            startIndex = revIdx
            break
        }

        for idx in startIndex..<lines.count {
            let line = lines[idx]
            // Fast byte-level pre-filter: skip lines that are neither event_msg nor response_item
            // (e.g. session_meta, turn_context, compacted), and skip noisy token_count telemetry.
            let isEventMsg = TailFileReader.utf8Contains(line, asciiNeedle: "\"event_msg\"")
            let isResponseItem = !isEventMsg && TailFileReader.utf8Contains(line, asciiNeedle: "\"response_item\"")
            guard isEventMsg || isResponseItem else {
                continue
            }
            if isEventMsg && TailFileReader.utf8Contains(line, asciiNeedle: "\"token_count\"") {
                continue
            }

            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }
            let topType = (obj["type"] as? String) ?? ""
            let payload = obj["payload"] as? [String: Any]
            let payloadType = (payload?["type"] as? String) ?? ""

            @inline(__always)
            func parsedTimestamp() -> TimeInterval {
                DateParsing.parse(obj["timestamp"] as? String)?.timeIntervalSince1970 ?? fileMtime
            }

            if topType == "event_msg" {
                if payloadType == "task_started" {
                    lastTaskStartedIdx = idx
                } else if payloadType == "task_complete" {
                    lastTaskCompleteIdx = idx
                    lastTaskCompleteTs = parsedTimestamp()
                    openUserInputCalls.removeAll()
                    pendingAsyncUserInputs.removeAll()
                    lastApprovalEventIdx = nil
                } else if payloadType == "turn_aborted" {
                    lastTurnAbortedIdx = idx
                    openUserInputCalls.removeAll()
                    pendingAsyncUserInputs.removeAll()
                    lastApprovalEventIdx = nil
                } else if payloadType == "user_message" || payloadType == "user_input_response" {
                    openUserInputCalls.removeAll()
                    pendingAsyncUserInputs.removeAll()
                    lastApprovalEventIdx = nil
                } else {
                    let lowerType = payloadType.lowercased()
                    if lowerType.contains("approval") || lowerType.contains("elicitation") || lowerType.contains("user_input_request") || lowerType.contains("plan_approval") {
                        lastApprovalEventIdx = idx
                        lastApprovalReason = "等待你审批确认"
                        lastApprovalTs = parsedTimestamp()
                    }
                }
            } else if topType == "response_item", let payload {
                if payloadType == "function_call" || payloadType == "custom_tool_call" {
                    lastActiveWorkIdx = idx
                    let name = (payload["name"] as? String) ?? ""
                    if name == "request_user_input_async" {
                        let callId = (payload["call_id"] as? String) ?? "idx_\(idx)"
                        pendingAsyncUserInputs[callId] = (idx: idx, reason: "等待你选择/输入", ts: parsedTimestamp())
                    } else if name == "request_user_input" || name == "ask_user_question" || name == "request_permissions" {
                        let callId = (payload["call_id"] as? String) ?? "idx_\(idx)"
                        let reason = (name == "request_permissions") ? "等待你审批确认" : "等待你选择/输入"
                        openUserInputCalls[callId] = (idx: idx, reason: reason, ts: parsedTimestamp())
                    }
                } else if payloadType == "function_call_output" || payloadType == "custom_tool_call_output" {
                    lastActiveWorkIdx = idx
                    if (!openUserInputCalls.isEmpty || !pendingAsyncUserInputs.isEmpty),
                       let callId = payload["call_id"] as? String {
                        openUserInputCalls.removeValue(forKey: callId)
                        if pendingAsyncUserInputs[callId] != nil && !Self.isAcceptedAsyncAck(payload["output"]) {
                            pendingAsyncUserInputs.removeValue(forKey: callId)
                        }
                    }
                } else if payloadType == "reasoning" {
                    lastActiveWorkIdx = idx
                } else if payloadType == "message" {
                    let role = payload["role"] as? String
                    let phase = payload["phase"] as? String
                    if role == "user" {
                        openUserInputCalls.removeAll()
                        pendingAsyncUserInputs.removeAll()
                        lastApprovalEventIdx = nil
                    } else if phase == "commentary" {
                        lastActiveWorkIdx = idx
                    }
                }
            }
        }

        let maxEndIdx = max(lastTaskCompleteIdx ?? -1, lastTurnAbortedIdx ?? -1)

        var pendingInput: (reason: String, stamp: TimeInterval)?
        let allPendingInputs = Array(openUserInputCalls.values) + Array(pendingAsyncUserInputs.values)
        if let pendingCall = allPendingInputs.max(by: { $0.idx < $1.idx }), pendingCall.idx > maxEndIdx {
            pendingInput = (reason: pendingCall.reason, stamp: pendingCall.ts)
        }

        var lastApproval: (reason: String, stamp: TimeInterval)?
        if let approvalIdx = lastApprovalEventIdx, approvalIdx > maxEndIdx {
            lastApproval = (reason: lastApprovalReason ?? "等待你审批确认", stamp: lastApprovalTs ?? fileMtime)
        }

        let startIdx = lastTaskStartedIdx ?? -1
        let completeIdx = lastTaskCompleteIdx ?? -1
        let abortIdx = lastTurnAbortedIdx ?? -1
        let activeWorkIdx = lastActiveWorkIdx ?? -1
        let isActiveAfterEnd = (startIdx > completeIdx && startIdx > abortIdx) || (activeWorkIdx > completeIdx && activeWorkIdx > abortIdx)
        let completedStamp: TimeInterval? = (completeIdx >= 0 && completeIdx > abortIdx) ? (lastTaskCompleteTs ?? fileMtime) : nil

        return RolloutSummary(
            pendingInput: pendingInput,
            lastApproval: lastApproval,
            isActiveAfterEnd: isActiveAfterEnd,
            completedStamp: completedStamp,
            fileMtime: fileMtime
        )
    }

    private static func evaluateRolloutSummary(
        _ summary: RolloutSummary,
        now: Date,
        fallbackUpdatedAt: TimeInterval
    ) -> (status: RawConversationStatus, subtitle: String) {
        if let pending = summary.pendingInput {
            return (.needsInput(reason: pending.reason, stamp: pending.stamp), pending.reason)
        }
        if let approval = summary.lastApproval {
            return (.needsInput(reason: approval.reason, stamp: approval.stamp), approval.reason)
        }
        if summary.isActiveAfterEnd {
            let recentlyModified = now.timeIntervalSince1970 - summary.fileMtime <= 2 * 3600
            if recentlyModified {
                return (.running, "正在执行任务")
            } else {
                return (.idle(stamp: fallbackUpdatedAt), "")
            }
        }
        if let stamp = summary.completedStamp {
            if now.timeIntervalSince1970 - stamp < 3.0 {
                return (.running, "正在收尾")
            }
            return (.completed(stamp: stamp), "已完成，待查看")
        }
        return (.idle(stamp: fallbackUpdatedAt), "")
    }

    private static func isAcceptedAsyncAck(_ output: Any?) -> Bool {
        if let str = output as? String {
            let compact = str.replacingOccurrences(of: " ", with: "").lowercased()
            return compact.contains("\"accepted\":true")
        }
        if let dict = output as? [String: Any], let accepted = dict["accepted"] as? Bool {
            return accepted
        }
        return false
    }
}

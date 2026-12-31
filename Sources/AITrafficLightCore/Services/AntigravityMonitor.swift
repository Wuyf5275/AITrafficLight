import Foundation

public final class AntigravityMonitor: @unchecked Sendable {
    private struct TranscriptCacheKey: Hashable {
        let path: String
        let stat: FileStat
    }

    private enum CachedTranscriptKind: Sendable {
        case needsInput(reason: String)
        case runningIfFresh
        case none
    }

    private struct TranscriptCacheEntry {
        let kind: CachedTranscriptKind
        let fileMtime: TimeInterval
        var lastAccessTick: UInt64
    }

    private struct CachedConversationRow: Sendable {
        let conversationId: String
        let title: String
        let jumpTitle: String?
        let isCLI: Bool
        let workspaceURL: URL?
        let projectName: String?
        let dbStatus: String
        let isActiveInDB: Bool
        let modifiedDate: Date
        let directWaitingReason: String?
        let subagentWaiting: (reason: String, stamp: TimeInterval)?
        let transcriptPath: String
    }

    private struct CachedDBSnapshot {
        let fingerprint: SQLiteDatabaseFingerprint
        let rows: [CachedConversationRow]
        let fetchedAt: Date
    }

    public let baseDirectory: URL
    private let sqliteReader: SQLiteReader
    private let tailReader: TailFileReader
    private let cacheLock = NSLock()
    private var lastSuccessfulResults: [ObservedConversation] = []
    private var lastSuccessfulAt: Date?
    private var lastSubagentWaitingByRoot: [String: (reason: String, stamp: TimeInterval)] = [:]
    private var lastSubagentQueryAt: Date?
    private var cachedFirstPromptById: [String: String] = [:]
    private var resolvedTranscriptRootByDir: [String: URL] = [:]
    private var cachedDBSnapshot: CachedDBSnapshot?
    private var transcriptCache: [TranscriptCacheKey: TranscriptCacheEntry] = [:]
    private var transcriptAccessCounter: UInt64 = 0
    private let maxCachedTranscripts = 128
    private let cacheTTL: TimeInterval = 30.0
    private let dbFingerprintSafetyTTL: TimeInterval = 15.0

    public init(
        baseDirectory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/antigravity", isDirectory: true),
        sqliteReader: SQLiteReader = SQLiteReader(),
        tailReader: TailFileReader = TailFileReader()
    ) {
        self.baseDirectory = baseDirectory
        self.sqliteReader = sqliteReader
        self.tailReader = tailReader
    }

    public func poll(now: Date = Date()) -> [ObservedConversation] {
        let dbPath = baseDirectory.appendingPathComponent("conversation_summaries.db").path
        let currentFP = sqliteReader.fingerprint(forDatabasePath: dbPath)

        let cachedRows: [CachedConversationRow]

        cacheLock.lock()
        let snapshotHit: CachedDBSnapshot?
        if let currentFP,
           let snap = cachedDBSnapshot,
           snap.fingerprint == currentFP,
           now.timeIntervalSince(snap.fetchedAt) < dbFingerprintSafetyTTL {
            snapshotHit = snap
        } else {
            snapshotHit = nil
        }
        cacheLock.unlock()

        if let snapshotHit {
            cachedRows = snapshotHit.rows
        } else {
            let sqlFull = """
            SELECT conversation_id, title, preview, status, not_fully_idle, killed,
                   last_modified_time, last_user_input_time, parent_conversation_id, step_count,
                   raw_summary, workspace_uris, source, app_data_dir
            FROM conversation_summaries
            WHERE killed = 0 AND (parent_conversation_id IS NULL OR parent_conversation_id = '')
            ORDER BY last_modified_time DESC
            LIMIT 40
            """
            let sqlWithWorkspace = """
            SELECT conversation_id, title, preview, status, not_fully_idle, killed,
                   last_modified_time, last_user_input_time, parent_conversation_id, step_count,
                   raw_summary, workspace_uris
            FROM conversation_summaries
            WHERE killed = 0 AND (parent_conversation_id IS NULL OR parent_conversation_id = '')
            ORDER BY last_modified_time DESC
            LIMIT 40
            """
            let sqlLegacy = """
            SELECT conversation_id, title, preview, status, not_fully_idle, killed,
                   last_modified_time, last_user_input_time, parent_conversation_id, step_count,
                   raw_summary
            FROM conversation_summaries
            WHERE killed = 0 AND (parent_conversation_id IS NULL OR parent_conversation_id = '')
            ORDER BY last_modified_time DESC
            LIMIT 40
            """
            let queriedRows = sqliteReader.queryOptional(databasePath: dbPath, sql: sqlFull)
                ?? sqliteReader.queryOptional(databasePath: dbPath, sql: sqlWithWorkspace)
                ?? sqliteReader.queryOptional(databasePath: dbPath, sql: sqlLegacy)
            guard let freshRows = queriedRows else {
                cacheLock.lock()
                let isFresh = lastSuccessfulAt.map { now.timeIntervalSince($0) <= cacheTTL } ?? false
                let cached = isFresh ? lastSuccessfulResults : []
                cacheLock.unlock()
                return cached
            }

            let subagentSQL = """
            SELECT conversation_id, parent_conversation_id, last_modified_time, raw_summary
            FROM (
                SELECT conversation_id, parent_conversation_id, last_modified_time, raw_summary,
                       killed, status, not_fully_idle
                FROM conversation_summaries
                ORDER BY last_modified_time DESC
                LIMIT 200
            )
            WHERE killed = 0
              AND parent_conversation_id IS NOT NULL
              AND parent_conversation_id != ''
              AND (status IN ('CASCADE_RUN_STATUS_RUNNING', 'CASCADE_RUN_STATUS_BUSY') OR not_fully_idle != 0)
            LIMIT 50
            """
            var computedSubagentWaiting: [String: (reason: String, stamp: TimeInterval)] = [:]
            if let subagentRows = sqliteReader.queryOptional(databasePath: dbPath, sql: subagentSQL) {
                var parentByChild: [String: String] = [:]
                parentByChild.reserveCapacity(subagentRows.count)
                for subRow in subagentRows {
                    if let childId = subRow["conversation_id"]?.stringValue, !childId.isEmpty,
                       let parentId = subRow["parent_conversation_id"]?.stringValue, !parentId.isEmpty {
                        parentByChild[childId] = parentId
                    }
                }

                for subRow in subagentRows {
                    guard let parentId = subRow["parent_conversation_id"]?.stringValue, !parentId.isEmpty,
                          let reason = Self.waitingReasonFromRawSummary(subRow["raw_summary"]?.dataValue) else {
                        continue
                    }
                    var rootId = parentId
                    for _ in 0..<8 {
                        if let nextParent = parentByChild[rootId], !nextParent.isEmpty, nextParent != rootId {
                            rootId = nextParent
                        } else {
                            break
                        }
                    }
                    let subStamp = (DateParsing.parse(subRow["last_modified_time"]?.stringValue) ?? now).timeIntervalSince1970
                    if let existing = computedSubagentWaiting[rootId] {
                        if subStamp > existing.stamp {
                            computedSubagentWaiting[rootId] = (reason, subStamp)
                        }
                    } else {
                        computedSubagentWaiting[rootId] = (reason, subStamp)
                    }
                }
                cacheLock.lock()
                lastSubagentWaitingByRoot = computedSubagentWaiting
                lastSubagentQueryAt = now
                cacheLock.unlock()
            } else {
                cacheLock.lock()
                let isSubFresh = lastSubagentQueryAt.map { now.timeIntervalSince($0) <= cacheTTL } ?? false
                if isSubFresh {
                    computedSubagentWaiting = lastSubagentWaitingByRoot
                }
                cacheLock.unlock()
            }

            var builtRows: [CachedConversationRow] = []
            builtRows.reserveCapacity(freshRows.count)
            for row in freshRows {
                guard let conversationId = row["conversation_id"]?.stringValue, !conversationId.isEmpty else {
                    continue
                }
                let rawTitle = row["title"]?.stringValue
                let rawPreview = row["preview"]?.stringValue
                let source = row["source"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let appDataDir = row["app_data_dir"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let isCLI = (source == "CORTEX_TRAJECTORY_SOURCE_CLI" || appDataDir == "antigravity-cli")
                let dbTitle = DateParsing.cleanTitle(
                    (rawTitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) ? rawTitle : rawPreview,
                    fallback: isCLI ? "Antigravity CLI 任务" : "Antigravity 对话"
                )
                let transcriptRoot = resolveTranscriptRoot(appDataDir: appDataDir)
                let transcriptPath = transcriptRoot
                    .appendingPathComponent("brain", isDirectory: true)
                    .appendingPathComponent(conversationId, isDirectory: true)
                    .appendingPathComponent(".system_generated/logs/transcript.jsonl")
                    .path
                let title = resolveDisplayTitle(
                    conversationId: conversationId,
                    dbTitle: rawTitle,
                    dbPreview: rawPreview,
                    fallback: dbTitle,
                    transcriptPath: transcriptPath
                )
                let jumpTitle = (title == dbTitle) ? nil : dbTitle
                let workspaceURL = Self.extractWorkspaceURL(fromWorkspaceURIs: row["workspace_uris"]?.stringValue)
                let projectName = workspaceURL.flatMap { url -> String? in
                    let name = url.lastPathComponent
                    return (!name.isEmpty && name != "/") ? name : nil
                }
                let dbStatus = row["status"]?.stringValue ?? ""
                let notFullyIdle = (row["not_fully_idle"]?.int64Value ?? 0) != 0
                let modifiedDate = DateParsing.parse(row["last_modified_time"]?.stringValue) ?? now
                let isActiveInDB = (dbStatus == "CASCADE_RUN_STATUS_RUNNING" || dbStatus == "CASCADE_RUN_STATUS_BUSY" || notFullyIdle)
                let directWaitingReason = Self.waitingReasonFromRawSummary(row["raw_summary"]?.dataValue)

                builtRows.append(CachedConversationRow(
                    conversationId: conversationId,
                    title: title,
                    jumpTitle: jumpTitle,
                    isCLI: isCLI,
                    workspaceURL: workspaceURL,
                    projectName: projectName,
                    dbStatus: dbStatus,
                    isActiveInDB: isActiveInDB,
                    modifiedDate: modifiedDate,
                    directWaitingReason: directWaitingReason,
                    subagentWaiting: computedSubagentWaiting[conversationId],
                    transcriptPath: transcriptPath
                ))
            }

            cachedRows = builtRows
            if let currentFP {
                cacheLock.lock()
                cachedDBSnapshot = CachedDBSnapshot(
                    fingerprint: currentFP,
                    rows: builtRows,
                    fetchedAt: now
                )
                cacheLock.unlock()
            }
        }

        var results: [ObservedConversation] = []
        results.reserveCapacity(cachedRows.count)

        for row in cachedRows {
            let modifiedDate = row.modifiedDate
            let age = now.timeIntervalSince(modifiedDate)

            var resolvedStatus: RawConversationStatus
            var subtitle: String
            var effectiveUpdatedAt = modifiedDate

            if let directWaitingReason = row.directWaitingReason {
                resolvedStatus = .needsInput(reason: directWaitingReason, stamp: modifiedDate.timeIntervalSince1970)
                subtitle = directWaitingReason
            } else if let subWaiting = row.subagentWaiting {
                resolvedStatus = .needsInput(
                    reason: subWaiting.reason,
                    stamp: max(modifiedDate.timeIntervalSince1970, subWaiting.stamp)
                )
                subtitle = subWaiting.reason
                effectiveUpdatedAt = max(modifiedDate, Date(timeIntervalSince1970: subWaiting.stamp))
            } else if row.isActiveInDB || age <= 1800 {
                let (transcriptState, fileMtime) = cachedTranscriptState(atPath: row.transcriptPath, now: now)
                if let fileMtime {
                    effectiveUpdatedAt = max(modifiedDate, Date(timeIntervalSince1970: fileMtime))
                }

                switch transcriptState {
                case .needsInput(let reason):
                    resolvedStatus = .needsInput(reason: reason, stamp: effectiveUpdatedAt.timeIntervalSince1970)
                    subtitle = reason
                case .running:
                    resolvedStatus = .running
                    subtitle = "正在思考与执行"
                case .none:
                    if row.isActiveInDB {
                        resolvedStatus = .running
                        subtitle = "正在思考与执行"
                    } else if age < 3.0 {
                        resolvedStatus = .running
                        subtitle = "正在收尾"
                    } else {
                        resolvedStatus = .completed(stamp: modifiedDate.timeIntervalSince1970)
                        subtitle = "已完成，待查看"
                        effectiveUpdatedAt = modifiedDate
                    }
                }
            } else if row.dbStatus == "CASCADE_RUN_STATUS_IDLE" {
                resolvedStatus = .completed(stamp: modifiedDate.timeIntervalSince1970)
                subtitle = "已完成，待查看"
            } else {
                resolvedStatus = .idle(stamp: modifiedDate.timeIntervalSince1970)
                subtitle = ""
            }

            results.append(ObservedConversation(
                app: .antigravity,
                conversationId: row.conversationId,
                title: row.title,
                subtitle: subtitle,
                rawStatus: resolvedStatus,
                updatedAt: effectiveUpdatedAt,
                projectName: row.projectName,
                jumpTitle: row.jumpTitle,
                isCLI: row.isCLI,
                workspaceURL: row.workspaceURL
            ))
        }

        cacheLock.lock()
        lastSuccessfulResults = results
        lastSuccessfulAt = now
        cacheLock.unlock()
        return results
    }

    private func cachedTranscriptState(atPath transcriptPath: String, now: Date) -> (TranscriptState, TimeInterval?) {
        guard let stat = TailFileReader.statFile(atPath: transcriptPath) else {
            return (.none, nil)
        }
        let key = TranscriptCacheKey(path: transcriptPath, stat: stat)
        cacheLock.lock()
        if var entry = transcriptCache[key] {
            transcriptAccessCounter &+= 1
            entry.lastAccessTick = transcriptAccessCounter
            transcriptCache[key] = entry
            cacheLock.unlock()
            return (Self.evaluateTranscriptKind(entry.kind, fileMtime: entry.fileMtime, now: now), entry.fileMtime)
        }
        cacheLock.unlock()

        let (lines, fileMtime) = tailReader.readTailLines(atPath: transcriptPath, stat: stat)
        let effectiveMtime = fileMtime ?? stat.mtime
        let kind = Self.classifyTranscriptKind(lines: lines)

        cacheLock.lock()
        transcriptAccessCounter &+= 1
        if transcriptCache.count >= maxCachedTranscripts {
            for existingKey in transcriptCache.keys where existingKey.path == transcriptPath {
                transcriptCache.removeValue(forKey: existingKey)
            }
            while transcriptCache.count >= maxCachedTranscripts,
                  let victim = transcriptCache.min(by: { $0.value.lastAccessTick < $1.value.lastAccessTick }) {
                transcriptCache.removeValue(forKey: victim.key)
            }
        }
        transcriptCache[key] = TranscriptCacheEntry(
            kind: kind,
            fileMtime: effectiveMtime,
            lastAccessTick: transcriptAccessCounter
        )
        cacheLock.unlock()

        return (Self.evaluateTranscriptKind(kind, fileMtime: effectiveMtime, now: now), effectiveMtime)
    }

    public enum TranscriptState: Equatable {
        case needsInput(reason: String)
        case running
        case none
    }

    public static func detectWaitingInTranscript(lines: [String]) -> String? {
        if case .needsInput(let reason) = detectActiveOrWaitingInTranscript(lines: lines, fileMtime: nil, now: Date()) {
            return reason
        }
        return nil
    }

    public static func detectActiveOrWaitingInTranscript(
        lines: [String],
        fileMtime: TimeInterval? = nil,
        now: Date = Date()
    ) -> TranscriptState {
        let kind = classifyTranscriptKind(lines: lines)
        return evaluateTranscriptKind(kind, fileMtime: fileMtime, now: now)
    }

    private static func evaluateTranscriptKind(
        _ kind: CachedTranscriptKind,
        fileMtime: TimeInterval?,
        now: Date
    ) -> TranscriptState {
        switch kind {
        case .needsInput(let reason):
            return .needsInput(reason: reason)
        case .runningIfFresh:
            let freshFile = fileMtime.map { now.timeIntervalSince1970 - $0 <= 1800 } ?? true
            return freshFile ? .running : .none
        case .none:
            return .none
        }
    }

    private static func classifyTranscriptKind(lines: [String]) -> CachedTranscriptKind {
        guard !lines.isEmpty else { return .none }
        var parsedEntries: [[String: Any]] = []
        parsedEntries.reserveCapacity(min(lines.count, 12))

        for line in lines.suffix(12) {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }
            parsedEntries.append(obj)
        }
        guard let last = parsedEntries.last else { return .none }

        let lastStatus = ((last["status"] as? String) ?? "").uppercased()
        if lastStatus.contains("WAITING") || lastStatus.contains("APPROVAL") {
            return .needsInput(reason: "等待你审批确认")
        }

        let lastType = (last["type"] as? String) ?? ""
        if lastType == "PLANNER_RESPONSE", let toolCalls = last["tool_calls"] as? [[String: Any]], !toolCalls.isEmpty {
            for call in toolCalls {
                let name = (call["name"] as? String) ?? ""
                if name == "ask_question" {
                    return .needsInput(reason: "等待你选择/回答")
                }
                if Self.toolCallRequestsUserFeedback(call) {
                    return .needsInput(reason: "等待你确认计划")
                }
            }
            // Pending non-question tool calls mean the turn is still executing
            return .runningIfFresh
        }

        // If the last step is a tool-output GENERIC step right after a PLANNER_RESPONSE
        // that requested plan/user feedback (RequestFeedback/BlockedOnUser) with no USER_INPUT after it
        if lastType == "GENERIC", parsedEntries.count >= 2 {
            let prev = parsedEntries[parsedEntries.count - 2]
            if (prev["type"] as? String) == "PLANNER_RESPONSE",
               let toolCalls = prev["tool_calls"] as? [[String: Any]] {
                for call in toolCalls where Self.toolCallRequestsUserFeedback(call) {
                    return .needsInput(reason: "等待你确认计划")
                }
            }
        }

        if lastStatus == "RUNNING" {
            return .runningIfFresh
        }

        return .none
    }

    private static func toolCallRequestsUserFeedback(_ call: [String: Any]) -> Bool {
        let name = (call["name"] as? String) ?? ""
        guard ["write_file", "edit_file", "notify_user"].contains(name) else {
            return false
        }
        if let args = extractToolArgs(call) {
            if let req = args["RequestFeedback"] as? Bool, req { return true }
            if let blocked = args["BlockedOnUser"] as? Bool, blocked { return true }
            if let meta = args["ArtifactMetadata"] as? [String: Any],
               let req = meta["RequestFeedback"] as? Bool, req {
                return true
            }
        }
        return false
    }

    private static func extractToolArgs(_ call: [String: Any]) -> [String: Any]? {
        for key in ["arguments", "input", "args"] {
            if let dict = call[key] as? [String: Any] {
                return dict
            }
            if let str = call[key] as? String,
               let data = str.data(using: .utf8),
               let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                return dict
            }
        }
        return nil
    }

    /// Extracts raw payloads for `CascadeTrajectorySummary.waiting_steps` (protobuf field 8, wire type 2).
    public static func extractWaitingStepPayloads(from rawSummary: Data) -> [Data] {
        var payloads: [Data] = []
        var offset = 0
        let count = rawSummary.count

        func readVarint() -> UInt64? {
            var value: UInt64 = 0
            var shift: UInt64 = 0
            while offset < count {
                let byte = rawSummary[offset]
                offset += 1
                if shift >= 64 { return nil }
                value |= UInt64(byte & 0x7F) << shift
                if (byte & 0x80) == 0 {
                    return value
                }
                shift += 7
            }
            return nil
        }

        while offset < count {
            guard let tag = readVarint() else { break }
            let fieldNumber = Int(tag >> 3)
            let wireType = Int(tag & 0x07)
            guard fieldNumber > 0 else { break }

            switch wireType {
            case 0: // Varint
                guard readVarint() != nil else { return payloads }
            case 1: // 64-bit
                guard offset + 8 <= count else { return payloads }
                offset += 8
            case 2: // Length-delimited
                guard let lenU64 = readVarint(),
                      lenU64 <= UInt64(count - offset) else {
                    return payloads
                }
                let length = Int(lenU64)
                let slice = rawSummary.subdata(in: offset..<(offset + length))
                offset += length
                if fieldNumber == 8 && !slice.isEmpty {
                    payloads.append(slice)
                }
            case 5: // 32-bit
                guard offset + 4 <= count else { return payloads }
                offset += 4
            default:
                return payloads
            }
        }
        return payloads
    }

    /// Returns a localized waiting reason when `raw_summary` contains pending `waiting_steps` (field 8).
    public static func waitingReasonFromRawSummary(_ rawSummary: Data?) -> String? {
        guard let rawSummary, !rawSummary.isEmpty else { return nil }
        let payloads = extractWaitingStepPayloads(from: rawSummary)
        guard !payloads.isEmpty else { return nil }

        let combined = payloads
            .compactMap { String(data: $0, encoding: .utf8) ?? String(data: $0, encoding: .ascii) }
            .joined(separator: " ")
            .lowercased()

        if combined.contains("webview_browser") || combined.contains("browser_") {
            return "等待你审批浏览器操作"
        }
        if combined.contains("run_command") {
            return "等待你审批命令执行"
        }
        if combined.contains("ask_question") {
            return "等待你选择/回答"
        }
        if combined.contains("write_file") || combined.contains("edit_file") || combined.contains("replace_file") {
            return "等待你审批文件修改"
        }
        return "等待你审批操作"
    }

    private func resolveDisplayTitle(
        conversationId: String,
        dbTitle: String?,
        dbPreview: String?,
        fallback: String,
        transcriptPath: String
    ) -> String {
        let trimmedDBTitle = dbTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmedDBTitle.isEmpty && Self.containsCJK(trimmedDBTitle) {
            return DateParsing.cleanTitle(trimmedDBTitle, fallback: fallback)
        }

        let trimmedPreview = dbPreview?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmedDBTitle.isEmpty && !trimmedPreview.isEmpty && Self.containsCJK(trimmedPreview) {
            return DateParsing.cleanTitle(trimmedPreview, fallback: fallback)
        }

        let promptTitle = cachedOrExtractedFirstPrompt(
            conversationId: conversationId,
            transcriptPath: transcriptPath
        )
        if !promptTitle.isEmpty && (Self.containsCJK(promptTitle) || trimmedDBTitle.isEmpty) {
            return promptTitle
        }
        return fallback
    }

    private func cachedOrExtractedFirstPrompt(conversationId: String, transcriptPath: String) -> String {
        cacheLock.lock()
        if let cached = cachedFirstPromptById[conversationId] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        let headLines = tailReader.readHeadLines(atPath: transcriptPath, maxBytes: 24_576)
        let extracted = Self.extractFirstUserPrompt(from: headLines) ?? ""

        // Only cache when transcript exists (or we extracted text) so freshly created sessions
        // whose transcript hasn't flushed yet will be retried on the next poll.
        if !extracted.isEmpty || TailFileReader.statFile(atPath: transcriptPath) != nil {
            cacheLock.lock()
            if cachedFirstPromptById.count >= 256 {
                cachedFirstPromptById.removeAll(keepingCapacity: true)
            }
            cachedFirstPromptById[conversationId] = extracted
            cacheLock.unlock()
        }
        return extracted
    }

    public static func extractFirstUserPrompt(from lines: [String]) -> String? {
        for line in lines {
            guard TailFileReader.utf8Contains(line, asciiNeedle: "\"USER_INPUT\""),
                  let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  (obj["type"] as? String) == "USER_INPUT",
                  let rawContent = obj["content"] as? String else {
                continue
            }

            let extracted = unwrapUserRequest(rawContent)
            let cleaned = DateParsing.cleanTitle(extracted, fallback: "", maxLength: 44)
            if !cleaned.isEmpty {
                return cleaned
            }
        }
        return nil
    }

    public static func unwrapUserRequest(_ content: String) -> String {
        if let start = content.range(of: "<USER_REQUEST>"),
           let end = content.range(of: "</USER_REQUEST>", range: start.upperBound..<content.endIndex) {
            return String(content[start.upperBound..<end.lowerBound])
        }
        if let metaStart = content.range(of: "<ADDITIONAL_METADATA>") {
            return String(content[..<metaStart.lowerBound])
        }
        return content
    }

    public static func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x4E00...0x9FFF,   // CJK Unified Ideographs
                 0x3400...0x4DBF,   // CJK Extension A
                 0x20000...0x2A6DF, // CJK Extension B
                 0xF900...0xFAFF:   // CJK Compatibility Ideographs
                return true
            default:
                return false
            }
        }
    }

    private func resolveTranscriptRoot(appDataDir: String) -> URL {
        guard !appDataDir.isEmpty else { return baseDirectory }
        cacheLock.lock()
        if let cached = resolvedTranscriptRootByDir[appDataDir] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        let resolved: URL
        if appDataDir.hasPrefix("/") {
            let direct = URL(fileURLWithPath: appDataDir, isDirectory: true)
            if TailFileReader.statFile(atPath: direct.path) != nil {
                resolved = direct
            } else {
                resolved = baseDirectory
            }
        } else {
            let sibling = baseDirectory.deletingLastPathComponent().appendingPathComponent(appDataDir, isDirectory: true)
            resolved = TailFileReader.statFile(atPath: sibling.path) != nil ? sibling : baseDirectory
        }

        cacheLock.lock()
        if resolvedTranscriptRootByDir.count >= 64 {
            resolvedTranscriptRootByDir.removeAll(keepingCapacity: true)
        }
        resolvedTranscriptRootByDir[appDataDir] = resolved
        cacheLock.unlock()
        return resolved
    }

    public static func extractWorkspaceURL(fromWorkspaceURIs raw: String?) -> URL? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let data = raw.data(using: .utf8),
              let uris = try? JSONSerialization.jsonObject(with: data) as? [String] else {
            return nil
        }
        for uri in uris {
            let trimmed = uri.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if let url = URL(string: trimmed), url.isFileURL {
                return url
            }
            if trimmed.hasPrefix("/") {
                return URL(fileURLWithPath: trimmed, isDirectory: true)
            }
        }
        return nil
    }

    public static func extractProjectName(fromWorkspaceURIs raw: String?) -> String? {
        guard let url = extractWorkspaceURL(fromWorkspaceURIs: raw) else {
            return nil
        }
        let name = url.lastPathComponent
        return (!name.isEmpty && name != "/") ? name : nil
    }
}

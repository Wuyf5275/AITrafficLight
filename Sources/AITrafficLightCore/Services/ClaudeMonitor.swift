import Foundation

public struct ClaudeHookEvent: Codable, Equatable, Sendable {
    public let ts: TimeInterval
    public let event: String
    public let sessionId: String
    public let cwd: String?
    public let notificationType: String?
    public let toolName: String?

    enum CodingKeys: String, CodingKey {
        case ts
        case event
        case sessionId = "session_id"
        case cwd
        case notificationType = "notification_type"
        case toolName = "tool_name"
    }
}

public final class ClaudeMonitor: @unchecked Sendable {
    private struct SessionCacheKey: Hashable {
        let path: String
        let stat: FileStat
    }

    private struct SessionSummary: Sendable {
        let lastMeaningfulType: String?
        let lastSubtype: String?
        let lastStopReason: String?
        let lastToolNames: [String]
        let lastTs: TimeInterval
        let title: String?
        let fileMtime: TimeInterval
    }

    private struct SessionCacheEntry {
        let summary: SessionSummary
        var lastAccessTick: UInt64
    }

    public let claudeDirectory: URL
    public let hookEventsURL: URL
    private let tailReader: TailFileReader

    private let cacheLock = NSLock()
    private var sessionCache: [SessionCacheKey: SessionCacheEntry] = [:]
    private var sessionAccessCounter: UInt64 = 0
    private let maxCachedSessions = 128

    private var cachedHookStat: FileStat?
    private var cachedHookEvents: [ClaudeHookEvent] = []

    public init(
        claudeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude", isDirectory: true),
        hookEventsURL: URL = ClaudeHookManager.defaultHookEventsURL(),
        tailReader: TailFileReader = TailFileReader()
    ) {
        self.claudeDirectory = claudeDirectory
        self.hookEventsURL = hookEventsURL
        self.tailReader = tailReader
    }

    public func poll(now: Date = Date()) -> [ObservedConversation] {
        let hookMap = loadLatestHookEvents(now: now)
        let jsonlFiles = findRecentSessionFiles(limit: 30)

        var seenIds = Set<String>()
        var results: [ObservedConversation] = []
        results.reserveCapacity(jsonlFiles.count + hookMap.count)

        for file in jsonlFiles {
            let sessionId = file.url.deletingPathExtension().lastPathComponent
            seenIds.insert(sessionId)

            let fallbackProject = Self.prettyProjectName(folderName: file.projectFolderName)
            let (parsedStatus, parsedSubtitle, resolvedTitle, effectiveMtime) = parseOrUseCachedSession(
                atPath: file.url.path,
                fallbackMtime: file.mtime,
                now: now
            )
            let displayTitle = DateParsing.cleanTitle(resolvedTitle, fallback: fallbackProject ?? "Claude Code 对话")

            var finalStatus = parsedStatus
            var finalSubtitle = parsedSubtitle
            var finalUpdatedAt = Date(timeIntervalSince1970: effectiveMtime)

            if let hook = hookMap[sessionId], hook.ts >= effectiveMtime - 2.0 {
                let hookResolved = Self.statusFromHookEvent(hook)
                finalStatus = hookResolved.status
                finalSubtitle = hookResolved.subtitle
                finalUpdatedAt = Date(timeIntervalSince1970: max(effectiveMtime, hook.ts))
            }

            results.append(ObservedConversation(
                app: .claude,
                conversationId: sessionId,
                title: displayTitle,
                subtitle: finalSubtitle,
                rawStatus: finalStatus,
                updatedAt: finalUpdatedAt,
                projectName: fallbackProject
            ))
        }

        // Also include active hook sessions whose JSONL wasn't in the top 30 scan
        for (sessionId, hook) in hookMap where !seenIds.contains(sessionId) {
            let resolved = Self.statusFromHookEvent(hook)
            let project = hook.cwd.flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0).lastPathComponent }
            results.append(ObservedConversation(
                app: .claude,
                conversationId: sessionId,
                title: project ?? "Claude Code 对话",
                subtitle: resolved.subtitle,
                rawStatus: resolved.status,
                updatedAt: Date(timeIntervalSince1970: hook.ts),
                projectName: project
            ))
        }

        return results
    }

    private func parseOrUseCachedSession(
        atPath path: String,
        fallbackMtime: TimeInterval,
        now: Date
    ) -> (status: RawConversationStatus, subtitle: String, title: String?, effectiveMtime: TimeInterval) {
        guard let stat = TailFileReader.statFile(atPath: path) else {
            return (.idle(stamp: fallbackMtime), "", nil, fallbackMtime)
        }

        let key = SessionCacheKey(path: path, stat: stat)
        cacheLock.lock()
        if var entry = sessionCache[key] {
            sessionAccessCounter &+= 1
            entry.lastAccessTick = sessionAccessCounter
            sessionCache[key] = entry
            cacheLock.unlock()
            let evaluated = Self.evaluateSessionSummary(entry.summary, now: now)
            return (evaluated.status, evaluated.subtitle, entry.summary.title, entry.summary.fileMtime)
        }
        cacheLock.unlock()

        let (lines, mtime) = tailReader.readTailLines(atPath: path, stat: stat)
        let effectiveMtime = mtime ?? fallbackMtime
        var summary = Self.extractSessionSummary(lines: lines, fileMtime: effectiveMtime)
        if summary.title == nil {
            let headLines = tailReader.readHeadLines(atPath: path)
            let headTitle = Self.extractTitleFromLines(headLines)
            summary = SessionSummary(
                lastMeaningfulType: summary.lastMeaningfulType,
                lastSubtype: summary.lastSubtype,
                lastStopReason: summary.lastStopReason,
                lastToolNames: summary.lastToolNames,
                lastTs: summary.lastTs,
                title: headTitle,
                fileMtime: summary.fileMtime
            )
        }

        cacheLock.lock()
        sessionAccessCounter &+= 1
        if sessionCache.count >= maxCachedSessions {
            for existingKey in sessionCache.keys where existingKey.path == path {
                sessionCache.removeValue(forKey: existingKey)
            }
            while sessionCache.count >= maxCachedSessions,
                  let victim = sessionCache.min(by: { $0.value.lastAccessTick < $1.value.lastAccessTick }) {
                sessionCache.removeValue(forKey: victim.key)
            }
        }
        sessionCache[key] = SessionCacheEntry(summary: summary, lastAccessTick: sessionAccessCounter)
        cacheLock.unlock()

        let evaluated = Self.evaluateSessionSummary(summary, now: now)
        return (evaluated.status, evaluated.subtitle, summary.title, summary.fileMtime)
    }

    private struct SessionFileEntry {
        let url: URL
        let projectFolderName: String
        let mtime: TimeInterval
    }

    private func findRecentSessionFiles(limit: Int) -> [SessionFileEntry] {
        let projectsDir = claudeDirectory.appendingPathComponent("projects", isDirectory: true)
        guard let projectFolders = try? FileManager.default.contentsOfDirectory(
            at: projectsDir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var entries: [SessionFileEntry] = []
        for folder in projectFolders {
            guard let items = try? FileManager.default.contentsOfDirectory(
                at: folder,
                includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for item in items where item.pathExtension == "jsonl" {
                let values = try? item.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
                guard values?.isRegularFile == true else { continue }
                let mtime = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
                entries.append(SessionFileEntry(
                    url: item,
                    projectFolderName: folder.lastPathComponent,
                    mtime: mtime
                ))
            }
        }

        entries.sort { $0.mtime > $1.mtime }
        return Array(entries.prefix(limit))
    }

    private func loadLatestHookEvents(now: Date) -> [String: ClaudeHookEvent] {
        guard let stat = TailFileReader.statFile(atPath: hookEventsURL.path) else {
            return [:]
        }

        let events: [ClaudeHookEvent]
        cacheLock.lock()
        if let cachedStat = cachedHookStat, cachedStat == stat {
            events = cachedHookEvents
            cacheLock.unlock()
        } else {
            cacheLock.unlock()
            let (lines, _) = tailReader.readTailLines(atPath: hookEventsURL.path, stat: stat, maxBytes: 131_072)
            let decoder = JSONDecoder()
            var decoded: [ClaudeHookEvent] = []
            decoded.reserveCapacity(lines.count)
            for line in lines {
                guard let data = line.data(using: .utf8),
                      let ev = try? decoder.decode(ClaudeHookEvent.self, from: data),
                      !ev.sessionId.isEmpty else {
                    continue
                }
                if ev.event == "Notification" {
                    let nType = ev.notificationType ?? ""
                    guard nType == "permission_prompt" || nType == "elicitation_dialog" else {
                        continue
                    }
                }
                decoded.append(ev)
            }
            cacheLock.lock()
            cachedHookStat = stat
            cachedHookEvents = decoded
            cacheLock.unlock()
            events = decoded
        }

        guard !events.isEmpty else { return [:] }
        let cutoff = now.timeIntervalSince1970 - 24 * 3600
        var map: [String: ClaudeHookEvent] = [:]
        for ev in events where ev.ts >= cutoff {
            if let existing = map[ev.sessionId] {
                if ev.ts >= existing.ts {
                    map[ev.sessionId] = ev
                }
            } else {
                map[ev.sessionId] = ev
            }
        }
        return map
    }

    public static func statusFromHookEvent(_ hook: ClaudeHookEvent) -> (status: RawConversationStatus, subtitle: String) {
        switch hook.event {
        case "PermissionRequest":
            let tool = hook.toolName.flatMap { $0.isEmpty ? nil : " (\($0))" } ?? ""
            let reason = "等待权限审批\(tool)"
            return (.needsInput(reason: reason, stamp: hook.ts), reason)
        case "Notification":
            let nType = hook.notificationType ?? ""
            if nType == "permission_prompt" {
                let reason = "等待权限审批"
                return (.needsInput(reason: reason, stamp: hook.ts), reason)
            }
            if nType == "elicitation_dialog" {
                let reason = "等待你选择/输入"
                return (.needsInput(reason: reason, stamp: hook.ts), reason)
            }
            return (.idle(stamp: hook.ts), "")
        case "UserPromptSubmit", "PreToolUse", "PostToolUse":
            return (.running, "正在运行中")
        case "Stop":
            return (.completed(stamp: hook.ts), "已完成，待查看")
        case "SessionEnd":
            return (.idle(stamp: hook.ts), "")
        default:
            return (.idle(stamp: hook.ts), "")
        }
    }

    public static func parseSessionTail(
        lines: [String],
        fileMtime: TimeInterval,
        now: Date = Date()
    ) -> (status: RawConversationStatus, subtitle: String, title: String?) {
        let summary = extractSessionSummary(lines: lines, fileMtime: fileMtime)
        let evaluated = evaluateSessionSummary(summary, now: now)
        return (evaluated.status, evaluated.subtitle, summary.title)
    }

    private static func extractSessionSummary(
        lines: [String],
        fileMtime: TimeInterval
    ) -> SessionSummary {
        var title: String? = extractTitleFromLines(lines)
        var lastMeaningfulType: String?
        var lastSubtype: String?
        var lastStopReason: String?
        var lastToolNames: [String] = []
        var lastTs: TimeInterval = fileMtime

        for line in lines {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }
            let type = (obj["type"] as? String) ?? ""
            let subtype = obj["subtype"] as? String

            if let ts = DateParsing.parse(obj["timestamp"] as? String)?.timeIntervalSince1970 {
                lastTs = ts
            }

            if title == nil, type == "last-prompt", let lp = obj["lastPrompt"] as? String, !lp.isEmpty {
                title = lp
            }

            if type == "user" || type == "assistant" || type == "system" {
                lastMeaningfulType = type
                lastSubtype = subtype

                if type == "assistant", let msg = obj["message"] as? [String: Any] {
                    lastStopReason = msg["stop_reason"] as? String
                    var names: [String] = []
                    if let content = msg["content"] as? [[String: Any]] {
                        for item in content where (item["type"] as? String) == "tool_use" {
                            if let name = item["name"] as? String {
                                names.append(name)
                            }
                        }
                    }
                    lastToolNames = names
                } else {
                    lastStopReason = nil
                    lastToolNames = []
                }
            }
        }

        return SessionSummary(
            lastMeaningfulType: lastMeaningfulType,
            lastSubtype: lastSubtype,
            lastStopReason: lastStopReason,
            lastToolNames: lastToolNames,
            lastTs: lastTs,
            title: title,
            fileMtime: fileMtime
        )
    }

    private static func evaluateSessionSummary(
        _ summary: SessionSummary,
        now: Date
    ) -> (status: RawConversationStatus, subtitle: String) {
        if summary.lastMeaningfulType == "assistant" {
            if summary.lastToolNames.contains(where: { $0 == "AskUserQuestion" || $0 == "ExitPlanMode" }) {
                let reason = summary.lastToolNames.contains("ExitPlanMode") ? "等待你审批计划" : "等待你选择/回答"
                return (.needsInput(reason: reason, stamp: summary.lastTs), reason)
            }
            if summary.lastStopReason == "end_turn" || summary.lastStopReason == "stop_sequence" {
                return (.completed(stamp: summary.lastTs), "已完成，待查看")
            }
            if summary.lastStopReason == "tool_use" || summary.lastStopReason == nil {
                if now.timeIntervalSince1970 - summary.fileMtime <= 600 {
                    return (.running, "正在执行工具")
                }
                return (.idle(stamp: summary.lastTs), "")
            }
        }

        if summary.lastMeaningfulType == "system" && summary.lastSubtype == "stop_hook_summary" {
            return (.completed(stamp: summary.lastTs), "已完成，待查看")
        }

        if summary.lastMeaningfulType == "user" {
            if now.timeIntervalSince1970 - summary.fileMtime <= 600 {
                return (.running, "正在生成回复")
            }
        }

        return (.idle(stamp: summary.lastTs), "")
    }

    public static func extractTitleFromLines(_ lines: [String]) -> String? {
        var customTitle: String?
        var lastPrompt: String?
        var firstUserText: String?

        for line in lines {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }
            let type = (obj["type"] as? String) ?? ""
            if type == "custom-title" {
                if let t = (obj["customTitle"] as? String) ?? (obj["title"] as? String), !t.isEmpty {
                    customTitle = t
                }
            } else if type == "last-prompt" {
                if let p = obj["lastPrompt"] as? String, !p.isEmpty {
                    lastPrompt = p
                }
            } else if firstUserText == nil, type == "user", let msg = obj["message"] as? [String: Any] {
                if let text = msg["content"] as? String, !text.isEmpty {
                    firstUserText = text
                } else if let arr = msg["content"] as? [[String: Any]] {
                    for part in arr where (part["type"] as? String) == "text" {
                        if let t = part["text"] as? String, !t.isEmpty {
                            firstUserText = t
                            break
                        }
                    }
                }
            }
        }
        return customTitle ?? lastPrompt ?? firstUserText
    }

    private static func prettyProjectName(folderName: String) -> String? {
        let trimmed = folderName.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: "-", omittingEmptySubsequences: true)
        return parts.last.map(String.init)
    }
}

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
    public let claudeDirectory: URL
    public let hookEventsURL: URL
    private let tailReader: TailFileReader
    private let parsedSessions = ParsedLogCache<SessionEvidence>(limit: 64)
    private let parsedHooks = ParsedLogCache<[String: ClaudeHookEvent]>(limit: 1)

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

            let path = file.url.path
            let evidence = parsedSessions.read(path) { revision in
                let (lines, mtime) = tailReader.readTailLines(atPath: path, revision: revision, maxBytes: 65_536)
                guard let mtime else { return nil }
                var parsed = Self.parseSessionEvidence(lines: lines, fileMtime: mtime)
                if parsed.title == nil {
                    parsed.title = Self.extractTitleFromLines(tailReader.readHeadLines(atPath: path))
                }
                return parsed
            }
            let effectiveMtime = evidence?.fileMtime ?? file.mtime
            let parsed = evidence?.resolve(now: now) ?? (.idle(stamp: effectiveMtime), "", nil)

            let fallbackProject = Self.prettyProjectName(folderName: file.projectFolderName)
            let displayTitle = DateParsing.cleanTitle(parsed.title, fallback: fallbackProject ?? "Claude Code 对话")

            var finalStatus = parsed.status
            var finalSubtitle = parsed.subtitle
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
        let path = hookEventsURL.path
        let events = parsedHooks.read(path) { revision -> [String: ClaudeHookEvent]? in
            let (lines, mtime) = tailReader.readTailLines(atPath: path, revision: revision, maxBytes: 131_072)
            guard mtime != nil else { return nil }
            return Self.parseLatestHookEvents(lines)
        } ?? [:]
        let cutoff = now.timeIntervalSince1970 - 24 * 3600
        return events.filter { $0.value.ts >= cutoff }
    }

    private static func parseLatestHookEvents(_ lines: [String]) -> [String: ClaudeHookEvent] {
        let decoder = JSONDecoder()
        var map: [String: ClaudeHookEvent] = [:]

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
        parseSessionEvidence(lines: lines, fileMtime: fileMtime).resolve(now: now)
    }

    private struct SessionEvidence: Sendable {
        let status: RawConversationStatus
        let subtitle: String
        var title: String?
        let fileMtime: TimeInterval
        let lastTimestamp: TimeInterval

        func resolve(now: Date) -> (status: RawConversationStatus, subtitle: String, title: String?) {
            if case .running = status, now.timeIntervalSince1970 - fileMtime > 600 {
                return (.idle(stamp: lastTimestamp), "", title)
            }
            return (status, subtitle, title)
        }
    }

    private static func parseSessionEvidence(lines: [String], fileMtime: TimeInterval) -> SessionEvidence {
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

            if ["user", "assistant", "system"].contains(type) {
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

        func result(_ status: RawConversationStatus, _ subtitle: String) -> SessionEvidence {
            SessionEvidence(status: status, subtitle: subtitle, title: title,
                            fileMtime: fileMtime, lastTimestamp: lastTs)
        }

        if lastMeaningfulType == "assistant" {
            if lastToolNames.contains(where: { $0 == "AskUserQuestion" || $0 == "ExitPlanMode" }) {
                let reason = lastToolNames.contains("ExitPlanMode") ? "等待你审批计划" : "等待你选择/回答"
                return result(.needsInput(reason: reason, stamp: lastTs), reason)
            }
            if lastStopReason == "end_turn" || lastStopReason == "stop_sequence" {
                return result(.completed(stamp: lastTs), "已完成，待查看")
            }
            if lastStopReason == "tool_use" || lastStopReason == nil {
                return result(.running, "正在执行工具")
            }
        }

        if lastMeaningfulType == "system" && lastSubtype == "stop_hook_summary" {
            return result(.completed(stamp: lastTs), "已完成，待查看")
        }

        if lastMeaningfulType == "user" {
            return result(.running, "正在生成回复")
        }

        return result(.idle(stamp: lastTs), "")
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

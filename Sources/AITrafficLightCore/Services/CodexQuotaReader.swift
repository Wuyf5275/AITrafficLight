import Foundation

/// Reads the active Codex account's quota, with recent local conversation events as an offline fallback.
public struct CodexQuotaReader: Sendable {
    private let baseDirectory: URL
    private let tailReader = TailFileReader(maxCachedFiles: 16, maxCachedBytes: 2 * 1024 * 1024)
    private let maximumAge: TimeInterval = 24 * 3600

    public init(baseDirectory: URL? = nil) {
        let configuredHome = ProcessInfo.processInfo.environment["CODEX_HOME"]
        self.baseDirectory = baseDirectory
            ?? configuredHome.flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
    }

    public func read() -> [QuotaWindow] {
        switch reading().result {
        case .live(let windows), .local(let windows): return windows
        case .failed, .unavailable: return []
        }
    }

    public func reading() -> QuotaReading {
        let authFile = baseDirectory.appendingPathComponent("auth.json")
        let files = FileManager.default.fileExists(atPath: authFile.path) ? [authFile] :
            ["Library/Keychains/login.keychain-db", "Library/Keychains/login.keychain-db-wal"]
                .map { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent($0) } + [authFile]
        let before = QuotaAccountContext(files: files)
        let live = readAccountLimits()
        let after = QuotaAccountContext(files: files)
        guard before == after else { return QuotaReading(result: .failed, context: nil) }
        if let live { return QuotaReading(result: live, context: after) }
        let local = readLocalSnapshot(now: Date())
        // Rollouts can outlive a sign-in. Only use an observation newer than the current login marker.
        if let after, let observed = local.first?.observedAt, observed >= after.changedAt {
            return QuotaReading(result: .local(local), context: after)
        }
        return QuotaReading(result: .failed, context: after)
    }

    private func readAccountLimits() -> QuotaReading.Result? {
        let candidates = [
            "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
            "/Applications/Codex.app/Contents/Resources/codex",
            "/opt/homebrew/bin/codex", "/usr/local/bin/codex",
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/codex").path
        ]
        guard let path = candidates.first(where: FileManager.default.isExecutableFile(atPath:)) else { return nil }

        // These requests initialize the official local server and read quota without opening a thread.
        let requests = """
            {"id":1,"method":"initialize","params":{"clientInfo":{"name":"aitrafficlight","version":"1.0"},"capabilities":{}}}
            {"method":"initialized","params":{}}
            {"id":2,"method":"account/rateLimits/read","params":{}}

            """
        var environment = ProcessInfo.processInfo.environment
        environment["CODEX_HOME"] = baseDirectory.path
        let decoder = JSONDecoder()
        let response = QuotaCommand.output(
            from: URL(fileURLWithPath: path), arguments: ["app-server", "--stdio"], timeout: 12,
            input: Data(requests.utf8), environment: environment
        ) { line in
            (try? decoder.decode(ResponseID.self, from: line).id) == 2
        }
        guard let response else { return nil }
        if let windows = Self.accountWindows(from: response, now: Date()) { return .live(windows) }
        if let error = try? decoder.decode(AccountError.self, from: response).error,
           error.code == 401 || error.message.localizedCaseInsensitiveContains("not logged in") ||
            error.message.localizedCaseInsensitiveContains("authentication required") {
            return .unavailable
        }
        return nil
    }

    static func accountWindows(from response: Data, now: Date) -> [QuotaWindow]? {
        guard let reply = try? JSONDecoder().decode(AccountReply.self, from: response) else { return nil }
        let limits = reply.result.rateLimitsByLimitId?["codex"] ?? reply.result.rateLimits
        // A successful response without a quota window is authoritative, including after signing into a new plan.
        guard let limits, limits.limitId == nil || limits.limitId == "codex" else { return [] }
        return limits.windows(now: now, observedAt: now)
    }

    func readLocalSnapshot(now: Date) -> [QuotaWindow] {
        var newest: (timestamp: Date, windows: [QuotaWindow])?
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase

        for file in recentRollouts(since: now.addingTimeInterval(-maximumAge)) {
            // Rollout files are appended in order. An older unmodified file cannot improve this snapshot.
            if let newest, file.modified < newest.timestamp { continue }
            let (lines, _) = tailReader.readTailLinesUntilMatch(
                atPath: file.url.path,
                initialBytes: 65_536,
                maxBytes: 1_048_576,
                matchAnyOf: ["\"rate_limits\":{"]
            )
            for line in lines.reversed() where line.contains("\"rate_limits\"") {
                guard let event = try? decoder.decode(QuotaEvent.self, from: Data(line.utf8)),
                      event.type == "event_msg", event.payload.type == "token_count",
                      let limits = event.payload.rateLimits, limits.limitId == nil || limits.limitId == "codex",
                      let timestamp = DateParsing.parse(event.timestamp),
                      now.timeIntervalSince(timestamp) >= -60,
                      now.timeIntervalSince(timestamp) <= maximumAge else { continue }

                if newest.map({ timestamp > $0.timestamp }) ?? true {
                    newest = (timestamp, limits.windows(now: now, observedAt: timestamp))
                }
                break
            }
        }
        return newest?.windows ?? []
    }

    private func recentRollouts(since cutoff: Date) -> [(url: URL, modified: Date)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: baseDirectory, includingPropertiesForKeys: nil)) ?? []
        let db = files.filter { $0.lastPathComponent.hasPrefix("state_") && $0.pathExtension == "sqlite" }
            .max { $0.lastPathComponent.compare($1.lastPathComponent, options: .numeric) == .orderedAscending }
        var candidates: [URL] = []
        if let db {
            let rows = SQLiteReader().query(databasePath: db.path, sql: """
                SELECT rollout_path FROM threads WHERE updated_at >= \(Int(cutoff.timeIntervalSince1970))
                ORDER BY updated_at DESC LIMIT 16
                """)
            candidates = rows.compactMap { $0["rollout_path"]?.stringValue }.map { URL(fileURLWithPath: $0) }
        }
        if candidates.isEmpty {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy/MM/dd"
            let sessions = baseDirectory.appendingPathComponent("sessions")
            for day in Set([formatter.string(from: cutoff), formatter.string(from: Date())]) {
                let directory = sessions.appendingPathComponent(day)
                candidates += (try? FileManager.default.contentsOfDirectory(
                    at: directory, includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey]
                )) ?? []
            }
        }
        let recent: [(url: URL, modified: Date)] = candidates.compactMap { url in
            guard url.pathExtension == "jsonl",
                  let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
                  values.isRegularFile == true, let modified = values.contentModificationDate,
                  modified >= cutoff else { return nil }
            return (url, modified)
        }
        return Array(recent.sorted { $0.modified > $1.modified }.prefix(16))
    }
}

private struct ResponseID: Decodable { let id: Int }
private struct AccountError: Decodable {
    struct Detail: Decodable { let code: Int; let message: String }
    let error: Detail
}

private struct AccountReply: Decodable {
    let result: LimitsResult

    struct LimitsResult: Decodable {
        let rateLimits: QuotaEvent.Limits?
        let rateLimitsByLimitId: [String: QuotaEvent.Limits]?
    }
}

private struct QuotaEvent: Decodable {
    let type: String
    let timestamp: String
    let payload: Payload

    struct Payload: Decodable {
        let type: String
        let rateLimits: Limits?
    }

    struct Limits: Decodable {
        let limitId: String?
        let primary: Window?
        let secondary: Window?

        func windows(now: Date, observedAt: Date) -> [QuotaWindow] {
            [
                primary?.quotaWindow(fallback: "主额度", now: now, observedAt: observedAt),
                secondary?.quotaWindow(fallback: "次额度", now: now, observedAt: observedAt)
            ].compactMap { $0 }
        }
    }

    struct Window: Decodable {
        let usedPercent: Double
        let windowMinutes: Int?
        let windowDurationMins: Int?
        let resetsAt: Double?

        func quotaWindow(fallback: String, now: Date, observedAt: Date) -> QuotaWindow? {
            guard usedPercent.isFinite, (0...100).contains(usedPercent) else { return nil }
            let reset = resetsAt.map(Date.init(timeIntervalSince1970:))
            if let reset, reset <= now { return nil }
            var label = fallback
            if let minutes = windowDurationMins ?? windowMinutes, minutes > 0 {
                if minutes.isMultiple(of: 1440) { label = "\(minutes / 1440) 天" }
                else if minutes.isMultiple(of: 60) { label = "\(minutes / 60) 小时" }
                else { label = "\(minutes) 分钟" }
            }
            return QuotaWindow(label: label, usedPercent: usedPercent, resetsAt: reset, observedAt: observedAt)
        }
    }
}

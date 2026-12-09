import Foundation

/// Reads the active Antigravity CLI account's quota through its built-in usage command.
public struct AntigravityQuotaReader: Sendable {
    public init() {}

    public func read() -> [QuotaWindow] {
        if case .live(let windows) = reading().result { return windows }
        return []
    }

    public func reading() -> QuotaReading {
        let home = FileManager.default.homeDirectoryForCurrentUser
        // Track Google session/config changes. Writes by other apps to the shared login
        // keychain do not identify an Antigravity account change.
        let files = [".gemini/antigravity-cli/jetski_state.pbtxt", ".gemini/config/config.json"]
            .map { home.appendingPathComponent($0) }
        let before = QuotaAccountContext(files: files)
        let result = query(home: home)
        let after = QuotaAccountContext(files: files)
        guard before == after else { return QuotaReading(result: .failed, context: nil) }
        return QuotaReading(result: result, context: after)
    }

    private func query(home: URL) -> QuotaReading.Result {
        let candidates = [
            home.appendingPathComponent(".gemini/bin/agy"),
            home.appendingPathComponent(".local/bin/agy"),
            URL(fileURLWithPath: "/opt/homebrew/bin/agy"),
            URL(fileURLWithPath: "/usr/local/bin/agy")
        ]
        guard let cli = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) })
        else { return .failed }
        guard let versionData = QuotaCommand.output(from: cli, arguments: ["--version"], timeout: 3),
              let version = String(data: versionData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              version.range(of: #"^\d+\.\d+\.\d+$"#, options: .regularExpression) != nil else { return .failed }
        guard version.compare("1.5.15", options: .numeric) != .orderedAscending else { return .failed }

        // The dedicated subcommand arrived in 1.5.22. Earlier supported releases intercept
        // /usage locally in print mode and return a zero-turn command result.
        let arguments = version.compare("1.5.22", options: .numeric) == .orderedAscending
            ? ["-p", "/usage", "--output-format", "json", "--log-file", "/dev/null"]
            : ["usage", "--json"]
        guard let data = QuotaCommand.output(from: cli, arguments: arguments,
                                             acceptFailureOutput: Self.isSignedOut, timeout: 30) else { return .failed }
        if Self.isSignedOut(data) { return .unavailable }
        return Self.decodedWindows(from: data, now: Date()).map(QuotaReading.Result.live) ?? .failed
    }

    static func isSignedOut(_ data: Data) -> Bool {
        let signedOut = "You are not logged into Antigravity."
        if let text = String(data: data, encoding: .utf8), text.trimmingCharacters(in: .whitespacesAndNewlines) == signedOut {
            return true
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["status"] as? String != "SUCCESS" else { return false }
        let error = object["error"] as? [String: Any]
        return (object["response"] as? String) == signedOut || (error?["message"] as? String) == signedOut
    }

    static func windows(from data: Data, now: Date) -> [QuotaWindow] {
        decodedWindows(from: data, now: now) ?? []
    }

    static func decodedWindows(from data: Data, now: Date) -> [QuotaWindow]? {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let response = try? decoder.decode(UsageResponse.self, from: data),
              response.status == "SUCCESS", response.command.name == "usage",
              response.numTurns == 0 else { return nil }

        let groups = response.command.data.groups
        let windows: [QuotaWindow] = groups.flatMap { group in
            group.buckets.compactMap { bucket in
                guard let fraction = bucket.remainingFraction, (0...1).contains(fraction) else { return nil }
                // The CLI returns the Unix epoch for buckets with no published reset.
                let reset = DateParsing.parse(bucket.resetTime)
                if let reset, reset.timeIntervalSince1970 > 0, reset <= now { return nil }
                return QuotaWindow(label: bucket.label(in: group), usedPercent: (1 - fraction) * 100,
                                   resetsAt: reset.flatMap { $0 > now ? $0 : nil }, observedAt: now,
                                   isAntigravityGeminiWeekly: bucket.familyID == "gemini" && bucket.window == "weekly")
            }
        }
        // A malformed or already-expired set of buckets cannot supersede the last success.
        return windows.isEmpty && groups.contains(where: { !$0.buckets.isEmpty }) ? nil : windows
    }
}

private struct UsageResponse: Decodable {
    let status: String
    let numTurns: Int
    let command: Command

    struct Command: Decodable {
        let name: String
        let data: Groups
    }
    struct Groups: Decodable { let groups: [Group] }
    struct Group: Decodable {
        let name: String?
        let buckets: [QuotaBucket]
    }
}

private struct QuotaBucket: Decodable {
    let id: String
    let name: String?
    let window: String?
    let remainingFraction: Double?
    let resetTime: String?

    var familyID: Substring? { id.split(separator: "-").first }

    func label(in group: UsageResponse.Group) -> String {
        let family: String
        switch familyID {
        case "gemini": family = "Gemini"
        case "3p": family = "Claude/GPT"
        default: family = Self.displayName(group.name) ?? "模型组"
        }
        let period: String
        switch window {
        case "5h": period = "5 小时"
        case "weekly": period = "7 天"
        case "daily": period = "每日"
        case "monthly": period = "每月"
        default: period = Self.displayName(window) ?? Self.displayName(name) ?? Self.displayName(id) ?? "额度"
        }
        return "\(family) · \(period)"
    }

    private static func displayName(_ text: String?) -> String? {
        guard let value = text?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty,
              value.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return String(value.prefix(48))
    }
}

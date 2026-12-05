import Foundation

public final class ClaudeHookManager {
    public static let reporterScriptName = "claude-hook-reporter.sh"
    public static let eventsFileName = "claude-hook-events.jsonl"
    private static let hookEvents = [
        "UserPromptSubmit",
        "PermissionRequest",
        "Notification",
        "Stop",
        "SessionEnd"
    ]

    public let settingsURL: URL
    public let supportDirectory: URL

    public static func defaultSupportDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("AITrafficLight", isDirectory: true)
    }

    public static func defaultHookEventsURL() -> URL {
        defaultSupportDirectory().appendingPathComponent(eventsFileName, isDirectory: false)
    }

    public init(
        settingsURL: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json", isDirectory: false),
        supportDirectory: URL = ClaudeHookManager.defaultSupportDirectory()
    ) {
        self.settingsURL = settingsURL
        self.supportDirectory = supportDirectory
    }

    public var reporterScriptURL: URL {
        supportDirectory.appendingPathComponent(Self.reporterScriptName, isDirectory: false)
    }

    public var hookEventsURL: URL {
        supportDirectory.appendingPathComponent(Self.eventsFileName, isDirectory: false)
    }

    public var hookCommand: String {
        let escaped = reporterScriptURL.path.replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    public func isInstalled() -> Bool {
        guard let data = try? Data(contentsOf: settingsURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hooks = json["hooks"] as? [String: Any] else {
            return false
        }
        let marker = Self.reporterScriptName
        for eventName in Self.hookEvents {
            guard let groups = hooks[eventName] as? [[String: Any]] else { continue }
            for group in groups {
                guard let innerHooks = group["hooks"] as? [[String: Any]] else { continue }
                for item in innerHooks {
                    if let cmd = item["command"] as? String, cmd.contains(marker) {
                        return true
                    }
                }
            }
        }
        return false
    }

    public enum HookInstallError: LocalizedError {
        case invalidSettingsJSON(URL)

        public var errorDescription: String? {
            switch self {
            case .invalidSettingsJSON(let url):
                return "Existing Claude settings file at \(url.path) is not a valid JSON object; aborting install to avoid data loss."
            }
        }
    }

    public func install() throws {
        try FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        try writeReporterScript()

        var root: [String: Any] = [:]
        if FileManager.default.fileExists(atPath: settingsURL.path) {
            let data = try Data(contentsOf: settingsURL)
            let trimmed = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !trimmed.isEmpty {
                guard let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    throw HookInstallError.invalidSettingsJSON(settingsURL)
                }
                root = parsed
            }
        }

        var hooks = (root["hooks"] as? [String: Any]) ?? [:]
        let marker = Self.reporterScriptName

        for eventName in Self.hookEvents {
            var groups = (hooks[eventName] as? [[String: Any]]) ?? []
            let alreadyPresent = groups.contains { group in
                let inner = (group["hooks"] as? [[String: Any]]) ?? []
                return inner.contains { ($0["command"] as? String)?.contains(marker) == true }
            }
            if !alreadyPresent {
                let entry: [String: Any] = [
                    "hooks": [
                        [
                            "type": "command",
                            "command": hookCommand,
                            "timeout": 3
                        ]
                    ]
                ]
                groups.append(entry)
            }
            hooks[eventName] = groups
        }

        root["hooks"] = hooks
        try writeSettingsJSON(root)
    }

    public func uninstall() throws {
        guard let data = try? Data(contentsOf: settingsURL),
              var root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              var hooks = root["hooks"] as? [String: Any] else {
            return
        }

        let marker = Self.reporterScriptName
        for eventName in Array(hooks.keys) {
            guard var groups = hooks[eventName] as? [[String: Any]] else { continue }
            groups = groups.compactMap { group in
                guard var inner = group["hooks"] as? [[String: Any]] else { return group }
                inner.removeAll { ($0["command"] as? String)?.contains(marker) == true }
                if inner.isEmpty {
                    return nil
                }
                var updated = group
                updated["hooks"] = inner
                return updated
            }
            if groups.isEmpty {
                hooks.removeValue(forKey: eventName)
            } else {
                hooks[eventName] = groups
            }
        }

        if hooks.isEmpty {
            root.removeValue(forKey: "hooks")
        } else {
            root["hooks"] = hooks
        }
        try writeSettingsJSON(root)
    }

    private func writeReporterScript() throws {
        let eventsPath = hookEventsURL.path.replacingOccurrences(of: "'", with: "'\\''")
        let script = """
        #!/usr/bin/env bash
        set -u
        EVENTS_FILE='\(eventsPath)'
        mkdir -p "$(dirname "$EVENTS_FILE")"
        /usr/bin/python3 -c '
        import json, os, sys, time
        raw = sys.stdin.read()
        if not raw.strip():
            sys.exit(0)
        try:
            d = json.loads(raw)
        except Exception:
            sys.exit(0)
        out = {
            "ts": time.time(),
            "event": d.get("hook_event_name") or "",
            "session_id": d.get("session_id") or "",
            "cwd": d.get("cwd") or "",
            "notification_type": d.get("notification_type") or "",
            "tool_name": d.get("tool_name") or "",
        }
        if out["session_id"]:
            path = sys.argv[1]
            with open(path, "a", encoding="utf-8") as f:
                f.write(json.dumps(out, ensure_ascii=False) + "\\n")
            try:
                if os.path.getsize(path) > 262144:
                    with open(path, "r", encoding="utf-8", errors="ignore") as rf:
                        lines = rf.readlines()[-400:]
                    tmp = path + ".tmp"
                    with open(tmp, "w", encoding="utf-8") as wf:
                        wf.writelines(lines)
                    os.replace(tmp, path)
            except Exception:
                pass
        ' "$EVENTS_FILE" >/dev/null 2>&1 || true
        """
        try script.write(to: reporterScriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: reporterScriptURL.path)
    }

    private func writeSettingsJSON(_ root: [String: Any]) throws {
        let dir = settingsURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: settingsURL, options: .atomic)
    }
}

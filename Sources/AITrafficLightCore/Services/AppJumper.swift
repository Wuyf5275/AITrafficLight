import AppKit
import Foundation

public enum JumpOutcome: Equatable, Sendable {
    case jumped
    case openedWorkspaceFolder(URL)
    case missingWorkspaceForCLI
    case needsAccessibilityForAntigravity
}

public enum AppJumper {
    /// Returns the native deep-link URL when supported by the target desktop app.
    /// Antigravity and Codex Cloud (`ax:`) conversations use Accessibility sidebar navigation instead.
    public static func deepLinkURL(for task: TaskItem) -> URL? {
        let id = task.conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return nil }

        switch task.app {
        case .codex:
            if id.hasPrefix("ax:") {
                return nil
            }
            let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
            return URL(string: "codex://threads/\(encoded)")

        case .claude:
            if matchesRegex(id, pattern: #"^local_[A-Za-z0-9-]{1,64}$"#) {
                let encoded = urlQueryValue(id)
                let route = (task.state == .red)
                    ? "claude://code/needs-input?session=\(encoded)&source=desktop_action"
                    : "claude://code/continue?session=\(encoded)&source=desktop_action"
                return URL(string: route)
            }
            if matchesRegex(id, pattern: #"^(cse|session)_[A-Za-z0-9_-]+$"#) {
                let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
                return URL(string: "claude://code/\(encoded)")
            }
            if matchesRegex(id, pattern: #"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"#) {
                let encoded = urlQueryValue(id)
                return URL(string: "claude://resume?session=\(encoded)")
            }
            return URL(string: "claude://code/continue?session=last&source=desktop_action")

        case .workBuddy:
            let segmentCharacters = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
            guard let encoded = id.addingPercentEncoding(withAllowedCharacters: segmentCharacters) else { return nil }
            return URL(string: "workbuddy://chat/\(encoded)")

        case .antigravity:
            return nil
        }
    }

    /// Opens the target desktop app and navigates to the exact conversation.
    /// For Antigravity CLI sessions (`task.isCLI == true`), opens the session's workspace folder in Finder.
    /// Intentionally does NOT mark the task as read; the user marks read manually.
    @MainActor
    @discardableResult
    public static func jump(to task: TaskItem) -> JumpOutcome {
        switch task.app {
        case .codex:
            let running = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.openai.codex" })
            let alreadyActive = running?.isActive ?? false

            if task.conversationId.hasPrefix("ax:") {
                let targetTitle = String(task.conversationId.dropFirst(3))
                activateApp(runningApp: running, bundlePaths: ["/Applications/ChatGPT.app"])
                focusWithRetry(alreadyActive: alreadyActive) {
                    CodexAccessibilityMonitor.focusSidebarConversation(titled: targetTitle)
                }
                return .jumped
            }

            let opened = deepLinkURL(for: task).map { NSWorkspace.shared.open($0) } ?? false
            activateApp(runningApp: running, bundlePaths: ["/Applications/ChatGPT.app"])
            if !opened {
                focusWithRetry(alreadyActive: alreadyActive) {
                    CodexAccessibilityMonitor.focusSidebarConversation(titled: task.title)
                }
            }
            return .jumped

        case .claude:
            if let url = deepLinkURL(for: task) {
                _ = NSWorkspace.shared.open(url)
            }
            let running = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.anthropic.claudefordesktop" })
            activateApp(runningApp: running, bundlePaths: ["/Applications/Claude.app"])
            return .jumped

        case .workBuddy:
            if let url = deepLinkURL(for: task), NSWorkspace.shared.open(url) {
                return .jumped
            }
            let bundleID = "com.tencent.workbuddy.mac"
            let running = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundleID })
            let path = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)?.path ?? "/Applications/WorkBuddy.app"
            activateApp(runningApp: running, bundlePaths: [path])
            return .jumped

        case .antigravity:
            if task.isCLI {
                return openCLIWorkspace(for: task)
            }

            let running = AntigravityAccessibilityJumper.runningAntigravityApp()
            let alreadyActive = running?.isActive ?? false
            let trusted = AntigravityAccessibilityJumper.isTrusted()
            activateApp(runningApp: running, bundlePaths: ["/Applications/Antigravity.app", "/Applications/Antigravity IDE.app"])
            if !trusted {
                return .needsAccessibilityForAntigravity
            }
            AntigravityAccessibilityJumper.focusConversationAsync(
                pid: running?.processIdentifier,
                alreadyActive: alreadyActive,
                id: task.conversationId,
                title: task.jumpTitle ?? task.title
            )
            return .jumped
        }
    }

    @MainActor
    private static func openCLIWorkspace(for task: TaskItem) -> JumpOutcome {
        let workspaceURL = task.workspaceURL
        let brainDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/antigravity-cli/brain/\(task.conversationId)", isDirectory: true)
        let primaryURL = workspaceURL ?? brainDir

        // Always open asynchronously off the main thread without calling stat()/fileExists()
        // on TCC-protected folders (like ~/Documents) so the floating UI can never deadlock.
        DispatchQueue.global(qos: .userInitiated).async {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true

            if let workspaceURL {
                NSWorkspace.shared.open(workspaceURL, configuration: config) { _, error in
                    guard error != nil else { return }
                    if FileManager.default.fileExists(atPath: brainDir.path) {
                        NSWorkspace.shared.open(brainDir, configuration: config) { _, _ in }
                    }
                }
            } else if FileManager.default.fileExists(atPath: brainDir.path) {
                NSWorkspace.shared.open(brainDir, configuration: config) { _, _ in }
            }
        }

        return .openedWorkspaceFolder(primaryURL)
    }

    @MainActor
    private static func focusWithRetry(
        alreadyActive: Bool,
        action: @escaping @MainActor () -> Bool
    ) {
        let firstDelay: TimeInterval = alreadyActive ? 0.02 : 0.15
        let retryDelay: TimeInterval = alreadyActive ? 0.22 : 0.45
        DispatchQueue.main.asyncAfter(deadline: .now() + firstDelay) {
            if action() { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + (retryDelay - firstDelay)) {
                _ = action()
            }
        }
    }

    @MainActor
    private static func activateApp(runningApp: NSRunningApplication?, bundlePaths: [String]) {
        if let runningApp, runningApp.activate() {
            return
        }
        for path in bundlePaths where FileManager.default.fileExists(atPath: path) {
            let appURL = URL(fileURLWithPath: path)
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: appURL, configuration: config) { _, _ in }
            return
        }
    }

    private static func matchesRegex(_ value: String, pattern: String) -> Bool {
        value.range(of: pattern, options: .regularExpression) != nil
    }

    private static func urlQueryValue(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+#")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}

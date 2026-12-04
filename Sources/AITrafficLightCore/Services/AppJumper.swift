import AppKit
import Foundation

public enum AppJumper {
    /// Opens the target desktop app and navigates to the conversation where deep links are supported.
    /// Intentionally does NOT mark the task as read; the user marks read manually.
    @MainActor
    public static func jump(to task: TaskItem) {
        switch task.app {
        case .codex:
            if task.conversationId.hasPrefix("ax:") {
                let targetTitle = String(task.conversationId.dropFirst(3))
                activateApp(bundlePaths: ["/Applications/ChatGPT.app"])
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    _ = CodexAccessibilityMonitor.focusSidebarConversation(titled: targetTitle)
                }
                return
            }
            let encoded = task.conversationId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? task.conversationId
            if let url = URL(string: "codex://threads/\(encoded)"), NSWorkspace.shared.open(url) {
                activateApp(bundlePaths: ["/Applications/ChatGPT.app"])
                return
            }
            activateApp(bundlePaths: ["/Applications/ChatGPT.app"])

        case .claude:
            let encoded = task.conversationId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? task.conversationId
            let route = (task.state == .red || task.isTimedOutWaiting)
                ? "claude://code/needs-input?session=\(encoded)&source=desktop_action"
                : "claude://code/continue?session=\(encoded)&source=desktop_action"
            if let url = URL(string: route), NSWorkspace.shared.open(url) {
                activateApp(bundlePaths: ["/Applications/Claude.app"])
                return
            }
            activateApp(bundlePaths: ["/Applications/Claude.app"])

        case .antigravity:
            let encoded = task.conversationId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? task.conversationId
            if let url = URL(string: "antigravity://conversation/\(encoded)") {
                _ = NSWorkspace.shared.open(url)
            }
            activateApp(bundlePaths: ["/Applications/Antigravity.app", "/Applications/Antigravity IDE.app"])
        }
    }

    @MainActor
    private static func activateApp(bundlePaths: [String]) {
        for path in bundlePaths where FileManager.default.fileExists(atPath: path) {
            let appURL = URL(fileURLWithPath: path)
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: appURL, configuration: config) { _, _ in }
            return
        }
    }
}

import AITrafficLightCore
import AppKit
import Foundation

if CommandLine.arguments.contains("--dump-once") {
    let now = Date()
    let agy = AntigravityMonitor().poll(now: now)
    let codexLocal = CodexMonitor().poll(now: now)
    let codex = CodexAccessibilityMonitor().poll(existingCodexConversations: codexLocal, now: now)
    let claude = ClaudeMonitor().poll(now: now)
    let workBuddy = WorkBuddyMonitor().poll(now: now)

    let tempStoreURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("ainotchisland-dump-\(UUID().uuidString).json")
    let storeURL = StateStore.defaultStorageURL()
    let store = StateStore(storageURL: FileManager.default.fileExists(atPath: storeURL.path) ? storeURL : tempStoreURL,
                           initialNow: now.addingTimeInterval(-3600))
    let tasks = store.reconcile(observed: agy + codex + claude + workBuddy)
    try? FileManager.default.removeItem(at: tempStoreURL)

    print("=== Observed Raw Counts ===")
    print("Antigravity: \(agy.count), Codex: \(codex.count), Claude: \(claude.count), WorkBuddy: \(workBuddy.count)")
    print("=== Reconciled Island Tasks (\(tasks.count)) ===")
    for t in tasks.prefix(30) {
        print("[\(t.state.rawValue.uppercased())] [\(t.app.displayName)] \(t.title) | \(t.subtitle) | id=\(t.conversationId)")
    }
    exit(0)
}

if let idx = CommandLine.arguments.firstIndex(of: "--snapshot-preview") {
    let outPath = (idx + 1 < CommandLine.arguments.count)
        ? CommandLine.arguments[idx + 1]
        : "/tmp/ainotchisland-previews"
    MainActor.assumeIsolated {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        do {
            try SnapshotPreviewRenderer.renderAll(to: URL(fileURLWithPath: outPath, isDirectory: true))
            print("Rendered previews to \(outPath)")
            exit(0)
        } catch {
            fputs("Preview render error: \(error)\n", stderr)
            exit(1)
        }
    }
}

@MainActor
func startGUIApp() {
    if let bundleId = Bundle.main.bundleIdentifier {
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let existing = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
            .filter { $0.processIdentifier != currentPID && !$0.isTerminated }
        if !existing.isEmpty {
            exit(0)
        }
    }
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}

MainActor.assumeIsolated {
    startGUIApp()
}

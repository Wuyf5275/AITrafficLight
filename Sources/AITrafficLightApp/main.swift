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
        .appendingPathComponent("aitrafficlight-dump-\(UUID().uuidString).json")
    // Use an epoch baseline in --dump-once? Actually use normal StateStore if already exists, or 1h baseline for preview
    let storeURL = StateStore.defaultStorageURL()
    let store = StateStore(storageURL: FileManager.default.fileExists(atPath: storeURL.path) ? storeURL : tempStoreURL,
                           initialNow: now.addingTimeInterval(-3600))
    let tasks = store.reconcile(observed: agy + codex + claude + workBuddy)
    try? FileManager.default.removeItem(at: tempStoreURL)

    print("=== Observed Raw Counts ===")
    print("Antigravity: \(agy.count), Codex: \(codex.count), Claude: \(claude.count), WorkBuddy: \(workBuddy.count)")
    print("=== Reconciled Traffic Light Tasks (\(tasks.count)) ===")
    for t in tasks.prefix(30) {
        let proj = t.projectName.map { " [\($0)]" } ?? ""
        print("[\(t.state.rawValue.uppercased())] [\(t.displayTag)]\(proj) \(t.title) | \(t.subtitle) | id=\(t.conversationId)")
    }
    exit(0)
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

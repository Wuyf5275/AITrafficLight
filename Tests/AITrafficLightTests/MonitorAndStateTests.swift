import Foundation
import SQLite3
import Testing
@testable import AITrafficLightCore

struct MonitorAndStateTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aitl-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test
    func stateStoreBaselineAndManualMarkReadLifecycle() throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storeURL = tempDir.appendingPathComponent("state.json")
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let store = StateStore(storageURL: storeURL, initialNow: t0)

        // 1. Historical completed chat (before baseline) should NOT flood green
        let oldCompleted = ObservedConversation(
            app: .codex,
            conversationId: "old-1",
            title: "Old chat",
            subtitle: "",
            rawStatus: .completed(stamp: t0.timeIntervalSince1970 - 120),
            updatedAt: t0.addingTimeInterval(-120)
        )
        #expect(store.reconcile(observed: [oldCompleted]).isEmpty)

        // 2. Running conversation -> Yellow, then Completed -> Green
        let activeRunning = ObservedConversation(
            app: .antigravity,
            conversationId: "run-1",
            title: "Active chat",
            subtitle: "",
            rawStatus: .running,
            updatedAt: t0
        )
        let yellowTasks = store.reconcile(observed: [activeRunning])
        #expect(yellowTasks.count == 1)
        #expect(yellowTasks.first?.state == .yellow)

        let nowCompleted = ObservedConversation(
            app: .antigravity,
            conversationId: "run-1",
            title: "Active chat",
            subtitle: "",
            rawStatus: .completed(stamp: t0.timeIntervalSince1970 + 15),
            updatedAt: t0.addingTimeInterval(15)
        )
        let greenTasks = store.reconcile(observed: [nowCompleted])
        #expect(greenTasks.count == 1)
        #expect(greenTasks.first?.state == .green)

        // 3. Re-reconcile without markRead keeps Green visible (e.g. after jump)
        let stillGreen = store.reconcile(observed: [nowCompleted])
        #expect(stillGreen.count == 1)
        #expect(stillGreen.first?.state == .green)

        // 4. Reloading StateStore from disk preserves Green until explicitly marked read
        let reloadedStore = StateStore(storageURL: storeURL, initialNow: t0.addingTimeInterval(30))
        let persistedGreen = reloadedStore.reconcile(observed: [nowCompleted])
        #expect(persistedGreen.count == 1)
        #expect(persistedGreen.first?.state == .green)

        // 5. Explicit markRead clears Green
        reloadedStore.markRead(task: persistedGreen[0], now: t0.addingTimeInterval(40))
        #expect(reloadedStore.reconcile(observed: [nowCompleted]).isEmpty)

        // 6. New turn completed later triggers Green again
        let nextTurnCompleted = ObservedConversation(
            app: .antigravity,
            conversationId: "run-1",
            title: "Active chat",
            subtitle: "",
            rawStatus: .completed(stamp: t0.timeIntervalSince1970 + 90),
            updatedAt: t0.addingTimeInterval(90)
        )
        let greenAgain = reloadedStore.reconcile(observed: [nextTurnCompleted])
        #expect(greenAgain.count == 1)
        #expect(greenAgain.first?.state == .green)
    }

    @Test
    func stateStoreRedDismissalAndRetrigger() throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = StateStore(storageURL: tempDir.appendingPathComponent("state.json"), initialNow: Date(timeIntervalSince1970: 1000))
        let redObs = ObservedConversation(
            app: .claude,
            conversationId: "c-1",
            title: "Claude Permission",
            subtitle: "等待权限审批",
            rawStatus: .needsInput(reason: "等待权限审批", stamp: 1010),
            updatedAt: Date(timeIntervalSince1970: 1010)
        )
        let first = store.reconcile(observed: [redObs])
        #expect(first.first?.state == .red)

        store.markRead(task: first[0], now: Date(timeIntervalSince1970: 1012))
        #expect(store.reconcile(observed: [redObs]).isEmpty)

        let redObs2 = ObservedConversation(
            app: .claude,
            conversationId: "c-1",
            title: "Claude Permission",
            subtitle: "等待权限审批",
            rawStatus: .needsInput(reason: "等待权限审批", stamp: 1020),
            updatedAt: Date(timeIntervalSince1970: 1020)
        )
        #expect(store.reconcile(observed: [redObs2]).first?.state == .red)
    }

    @Test
    func antigravityTranscriptDetection() {
        let askLines = [
            #"{"step_index":9,"type":"GENERIC","status":"DONE"}"#,
            #"{"step_index":10,"type":"PLANNER_RESPONSE","status":"DONE","tool_calls":[{"name":"ask_question"}]}"#
        ]
        #expect(AntigravityMonitor.detectWaitingInTranscript(lines: askLines) == "等待你选择/回答")

        let doneLines = [
            #"{"step_index":10,"type":"PLANNER_RESPONSE","status":"DONE","tool_calls":[{"name":"ask_question"}]}"#,
            #"{"step_index":11,"type":"USER_INPUT","status":"DONE"}"#,
            #"{"step_index":12,"type":"PLANNER_RESPONSE","status":"DONE"}"#
        ]
        #expect(AntigravityMonitor.detectWaitingInTranscript(lines: doneLines) == nil)
    }

    @Test
    func codexRolloutTailParsing() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let recentMtime = now.timeIntervalSince1970 - 5

        let runningLines = [
            #"{"timestamp":"2026-12-04T05:00:00Z","type":"event_msg","payload":{"type":"task_started"}}"#,
            #"{"timestamp":"2026-12-04T05:00:02Z","type":"event_msg","payload":{"type":"item_completed"}}"#
        ]
        let r1 = CodexMonitor.parseRolloutTail(lines: runningLines, fileMtime: recentMtime, now: now, fallbackUpdatedAt: recentMtime)
        #expect(r1.status == .running)

        let waitingLines = [
            #"{"timestamp":"2026-12-04T05:00:00Z","type":"event_msg","payload":{"type":"task_started"}}"#,
            #"{"timestamp":"2026-12-04T05:00:03Z","type":"response_item","payload":{"type":"function_call","name":"request_user_input_async","call_id":"call_1"}}"#
        ]
        let r2 = CodexMonitor.parseRolloutTail(lines: waitingLines, fileMtime: recentMtime, now: now, fallbackUpdatedAt: recentMtime)
        if case .needsInput = r2.status {} else {
            Issue.record("Expected needsInput, got \(r2.status)")
        }

        let completedLines = [
            #"{"timestamp":"2026-12-04T05:00:00Z","type":"event_msg","payload":{"type":"task_started"}}"#,
            #"{"timestamp":"2026-12-04T05:00:10Z","type":"event_msg","payload":{"type":"task_complete"}}"#
        ]
        // Settled >= 3s -> completed
        let settledNow = DateParsing.parse("2026-12-04T05:00:15Z")!
        let r3 = CodexMonitor.parseRolloutTail(lines: completedLines, fileMtime: settledNow.timeIntervalSince1970 - 5, now: settledNow, fallbackUpdatedAt: recentMtime)
        if case .completed = r3.status {} else {
            Issue.record("Expected completed, got \(r3.status)")
        }

        // Within 3s settle window -> stays running
        let unsettledNow = DateParsing.parse("2026-12-04T05:00:11Z")!
        let r3Unsettled = CodexMonitor.parseRolloutTail(lines: completedLines, fileMtime: unsettledNow.timeIntervalSince1970 - 1, now: unsettledNow, fallbackUpdatedAt: recentMtime)
        #expect(r3Unsettled.status == .running)

        // Active work after task_complete -> stays running
        let postCompleteWork = completedLines + [
            #"{"timestamp":"2026-12-04T05:00:12Z","type":"response_item","payload":{"type":"function_call","name":"js","call_id":"call_2"}}"#
        ]
        let r3PostWork = CodexMonitor.parseRolloutTail(lines: postCompleteWork, fileMtime: settledNow.timeIntervalSince1970 - 3, now: settledNow, fallbackUpdatedAt: recentMtime)
        #expect(r3PostWork.status == .running)

        let abortedLines = [
            #"{"timestamp":"2026-12-04T05:00:00Z","type":"event_msg","payload":{"type":"task_started"}}"#,
            #"{"timestamp":"2026-12-04T05:00:10Z","type":"event_msg","payload":{"type":"turn_aborted"}}"#
        ]
        let r4 = CodexMonitor.parseRolloutTail(lines: abortedLines, fileMtime: recentMtime, now: now, fallbackUpdatedAt: recentMtime)
        if case .idle = r4.status {} else {
            Issue.record("Expected idle, got \(r4.status)")
        }
    }

    @Test
    func claudeSessionAndHookParsing() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let recentMtime = now.timeIntervalSince1970 - 10

        let askLines = [
            #"{"type":"custom-title","customTitle":"Fix Auth Flow"}"#,
            #"{"type":"assistant","timestamp":"2026-12-04T05:00:00Z","message":{"stop_reason":"tool_use","content":[{"type":"tool_use","name":"AskUserQuestion"}]}}"#
        ]
        let parsedAsk = ClaudeMonitor.parseSessionTail(lines: askLines, fileMtime: recentMtime, now: now)
        #expect(parsedAsk.title == "Fix Auth Flow")
        if case .needsInput = parsedAsk.status {} else {
            Issue.record("Expected needsInput, got \(parsedAsk.status)")
        }

        let doneLines = [
            #"{"type":"assistant","timestamp":"2026-12-04T05:00:00Z","message":{"stop_reason":"end_turn","content":[{"type":"text","text":"Done"}]}}"#,
            #"{"type":"system","subtype":"stop_hook_summary","timestamp":"2026-12-04T05:00:01Z"}"#
        ]
        let parsedDone = ClaudeMonitor.parseSessionTail(lines: doneLines, fileMtime: recentMtime, now: now)
        if case .completed = parsedDone.status {} else {
            Issue.record("Expected completed, got \(parsedDone.status)")
        }

        let hookPerm = ClaudeHookEvent(
            ts: recentMtime + 5,
            event: "PermissionRequest",
            sessionId: "s-1",
            cwd: "/tmp/proj",
            notificationType: nil,
            toolName: "Bash"
        )
        let resolvedHook = ClaudeMonitor.statusFromHookEvent(hookPerm)
        if case .needsInput(let reason, _) = resolvedHook.status {
            #expect(reason.contains("Bash"))
        } else {
            Issue.record("Expected needsInput from hook")
        }
    }

    @Test
    func claudeHookManagerPreservesExistingSettings() throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let settingsURL = tempDir.appendingPathComponent("settings.json")
        let initialJSON = """
        {
          "env": {
            "FOO": "bar"
          },
          "skipWorkflowUsageWarning": true
        }
        """
        try initialJSON.write(to: settingsURL, atomically: true, encoding: .utf8)

        let manager = ClaudeHookManager(settingsURL: settingsURL, supportDirectory: tempDir.appendingPathComponent("support"))
        #expect(!manager.isInstalled())

        try manager.install()
        #expect(manager.isInstalled())

        let dataAfterInstall = try Data(contentsOf: settingsURL)
        let objAfterInstall = try JSONSerialization.jsonObject(with: dataAfterInstall) as? [String: Any]
        #expect((objAfterInstall?["env"] as? [String: String])?["FOO"] == "bar")
        #expect(objAfterInstall?["skipWorkflowUsageWarning"] as? Bool == true)

        try manager.uninstall()
        #expect(!manager.isInstalled())
        let dataAfterUninstall = try Data(contentsOf: settingsURL)
        let objAfterUninstall = try JSONSerialization.jsonObject(with: dataAfterUninstall) as? [String: Any]
        #expect((objAfterUninstall?["env"] as? [String: String])?["FOO"] == "bar")
    }

    @Test
    func largeCodexRolloutExpandsPast64KBAndStaysRunning() throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let rolloutURL = tempDir.appendingPathComponent("large-rollout.jsonl")
        var content = #"{"timestamp":"2026-12-04T05:00:00Z","type":"event_msg","payload":{"type":"task_started"}}"# + "\n"
        content += #"{"timestamp":"2026-12-04T05:00:02Z","type":"response_item","payload":{"type":"message","role":"assistant","phase":"commentary","content":[{"type":"output_text","text":"Working"}]}}"# + "\n"
        let filler = String(repeating: "x", count: 4096)
        for i in 0..<30 {
            content += #"{"timestamp":"2026-12-04T05:01:00Z","type":"response_item","payload":{"type":"function_call","name":"js","call_id":"c_\#(i)"}}"# + "\n"
            content += #"{"timestamp":"2026-12-04T05:01:01Z","type":"response_item","payload":{"type":"function_call_output","call_id":"c_\#(i)","output":"\#(filler)"}}"# + "\n"
        }
        try content.write(to: rolloutURL, atomically: true, encoding: .utf8)

        let reader = TailFileReader()
        let (lines, mtime) = reader.readTailLinesUntilMatch(
            atPath: rolloutURL.path,
            initialBytes: 65_536,
            maxBytes: 16_777_216,
            matchAnyOf: ["\"task_started\"", "\"task_complete\"", "\"turn_aborted\""]
        )
        let now = Date(timeIntervalSince1970: (mtime ?? Date().timeIntervalSince1970) + 2)
        let parsed = CodexMonitor.parseRolloutTail(
            lines: lines,
            fileMtime: mtime ?? now.timeIntervalSince1970,
            now: now,
            fallbackUpdatedAt: now.timeIntervalSince1970
        )
        #expect(parsed.status == .running)
    }

    @Test
    func antigravityPendingToolCallStaysRunning() {
        let pendingToolLines = [
            #"{"step_index":15,"type":"PLANNER_RESPONSE","status":"DONE","tool_calls":[{"name":"run_command"}]}"#
        ]
        let state = AntigravityMonitor.detectActiveOrWaitingInTranscript(lines: pendingToolLines, fileMtime: nil, now: Date())
        #expect(state == .running)
    }

    @Test
    func stateStoreGreenToRunningShowsOnlyYellow() throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let store = StateStore(storageURL: tempDir.appendingPathComponent("state.json"), initialNow: t0)

        let completed = ObservedConversation(
            app: .codex,
            conversationId: "thread-1",
            title: "Thread 1",
            subtitle: "",
            rawStatus: .completed(stamp: t0.timeIntervalSince1970 + 10),
            updatedAt: t0.addingTimeInterval(10)
        )
        let greenOnly = store.reconcile(observed: [completed])
        #expect(greenOnly.count == 1)
        #expect(greenOnly[0].state == .green)

        let runningAgain = ObservedConversation(
            app: .codex,
            conversationId: "thread-1",
            title: "Thread 1",
            subtitle: "正在执行任务",
            rawStatus: .running,
            updatedAt: t0.addingTimeInterval(20)
        )
        let yellowOnly = store.reconcile(observed: [runningAgain])
        #expect(yellowOnly.count == 1)
        #expect(yellowOnly[0].state == .yellow)
    }

    @Test
    func codexAsyncUserInputStaysRedAfterAcceptedAckUntilUserReplies() {
        let now = DateParsing.parse("2026-12-04T06:00:20Z")!
        let mtime = now.timeIntervalSince1970 - 2

        let asyncPromptActive = [
            #"{"timestamp":"2026-12-04T06:00:00Z","type":"event_msg","payload":{"type":"task_started"}}"#,
            #"{"timestamp":"2026-12-04T06:00:02Z","type":"response_item","payload":{"type":"function_call","name":"request_user_input_async","call_id":"call_async_1"}}"#,
            #"{"timestamp":"2026-12-04T06:00:02Z","type":"response_item","payload":{"type":"function_call_output","call_id":"call_async_1","output":"{\"accepted\":true}"}}"#,
            #"{"timestamp":"2026-12-04T06:00:05Z","type":"response_item","payload":{"type":"function_call","name":"spawn_agent","call_id":"call_sub_1"}}"#
        ]
        let rRed = CodexMonitor.parseRolloutTail(lines: asyncPromptActive, fileMtime: mtime, now: now, fallbackUpdatedAt: mtime)
        if case .needsInput = rRed.status {} else {
            Issue.record("Expected needsInput after accepted ack, got \(rRed.status)")
        }

        let afterUserReply = asyncPromptActive + [
            #"{"timestamp":"2026-12-04T06:00:12Z","type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"Option 2"}]}}"#
        ]
        let rYellow = CodexMonitor.parseRolloutTail(lines: afterUserReply, fileMtime: mtime, now: now, fallbackUpdatedAt: mtime)
        #expect(rYellow.status == .running)

        let afterComplete = asyncPromptActive + [
            #"{"timestamp":"2026-12-04T06:00:15Z","type":"event_msg","payload":{"type":"task_complete"}}"#
        ]
        let rGreen = CodexMonitor.parseRolloutTail(lines: afterComplete, fileMtime: mtime, now: now, fallbackUpdatedAt: mtime)
        if case .completed = rGreen.status {} else {
            Issue.record("Expected completed after task_complete, got \(rGreen.status)")
        }
    }

    @Test
    func antigravityPlanFeedbackAndClaudeNotificationNeedInput() {
        let feedbackLines = [
            #"{"step_index":20,"type":"PLANNER_RESPONSE","status":"DONE","tool_calls":[{"name":"write_file","arguments":{"ArtifactMetadata":{"RequestFeedback":true}}}]}"#,
            #"{"step_index":21,"type":"GENERIC","status":"DONE"}"#
        ]
        let agyState = AntigravityMonitor.detectActiveOrWaitingInTranscript(lines: feedbackLines, fileMtime: nil, now: Date())
        #expect(agyState == .needsInput(reason: "等待你确认计划"))

        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let recentMtime = now.timeIntervalSince1970 - 5
        let exitPlanLines = [
            #"{"type":"assistant","timestamp":"2026-12-04T05:00:00Z","message":{"stop_reason":"tool_use","content":[{"type":"tool_use","name":"ExitPlanMode"}]}}"#
        ]
        let claudePlan = ClaudeMonitor.parseSessionTail(lines: exitPlanLines, fileMtime: recentMtime, now: now)
        if case .needsInput = claudePlan.status {} else {
            Issue.record("Expected needsInput for ExitPlanMode, got \(claudePlan.status)")
        }

        let hookElicit = ClaudeHookEvent(
            ts: recentMtime + 2,
            event: "Notification",
            sessionId: "s-2",
            cwd: "/tmp/proj",
            notificationType: "elicitation_dialog",
            toolName: nil
        )
        let resolvedElicit = ClaudeMonitor.statusFromHookEvent(hookElicit)
        if case .needsInput = resolvedElicit.status {} else {
            Issue.record("Expected needsInput for elicitation_dialog")
        }
    }

    @Test
    func codexAccessibilitySidebarClassificationAndCloudMerge() {
        #expect(CodexAccessibilityMonitor.classifySidebarLabels(["需要用户输入"]) == .needsInput(reason: "需要用户输入"))
        #expect(CodexAccessibilityMonitor.classifySidebarLabels(["等待审批"]) == .needsInput(reason: "等待审批"))
        #expect(CodexAccessibilityMonitor.classifySidebarLabels(["Needs user input"]) == .needsInput(reason: "Needs user input"))
        #expect(CodexAccessibilityMonitor.classifySidebarLabels(["正在运行"]) == .running)
        #expect(CodexAccessibilityMonitor.classifySidebarLabels(["其他无关文字"]) == .normal)

        let monitor = CodexAccessibilityMonitor()
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        let localIdle = ObservedConversation(
            app: .codex,
            conversationId: "local-123",
            title: "创建skill市场页面HTML原型",
            subtitle: "",
            rawStatus: .idle(stamp: now.timeIntervalSince1970 - 100),
            updatedAt: now.addingTimeInterval(-100)
        )

        let sidebar = [
            CodexAccessibilityMonitor.SidebarThreadSnapshot(
                title: "创建skill市场页面HTML原型",
                status: .needsInput(reason: "需要用户输入")
            ),
            CodexAccessibilityMonitor.SidebarThreadSnapshot(
                title: "介绍云端功能用途",
                status: .needsInput(reason: "需要用户输入")
            )
        ]

        let merged = monitor.merge(existingCodexConversations: [localIdle], sidebarSnapshots: sidebar, now: now)
        #expect(merged.count == 2)

        // Local thread upgraded to Red while preserving its real SQLite conversationId
        let upgradedLocal = merged.first { $0.conversationId == "local-123" }
        #expect(upgradedLocal != nil)
        if case .needsInput(let reason, _) = upgradedLocal?.rawStatus {
            #expect(reason == "需要用户输入")
        } else {
            Issue.record("Expected local thread upgraded to needsInput")
        }

        // Cloud thread emitted with ax: prefix and 云端 projectName
        let cloudItem = merged.first { $0.conversationId == "ax:介绍云端功能用途" }
        #expect(cloudItem != nil)
        #expect(cloudItem?.projectName == "云端")
        if case .needsInput = cloudItem?.rawStatus {} else {
            Issue.record("Expected cloud thread to be needsInput")
        }
    }

    @Test
    func appJumperDeepLinkRoutingForAllApps() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func makeTask(app: AIApp, id: String, title: String, state: TaskLightState) -> TaskItem {
            TaskItem(
                uniqueKey: "\(app.rawValue):\(id)",
                app: app,
                conversationId: id,
                title: title,
                subtitle: "",
                state: state,
                stateTimestamp: now.timeIntervalSince1970,
                updatedAt: now
            )
        }

        let codexLocal = makeTask(app: .codex, id: "01a23fa6-d5fa-7321-907b-95c5f4103238", title: "Codex Local", state: .green)
        #expect(AppJumper.deepLinkURL(for: codexLocal)?.absoluteString == "codex://threads/01a23fa6-d5fa-7321-907b-95c5f4103238")

        let codexCloud = makeTask(app: .codex, id: "ax:介绍云端功能用途", title: "介绍云端功能用途", state: .red)
        #expect(AppJumper.deepLinkURL(for: codexCloud) == nil)

        let claudeUUID = makeTask(app: .claude, id: "12345678-1234-1234-1234-1234567890ab", title: "Claude CLI", state: .green)
        #expect(AppJumper.deepLinkURL(for: claudeUUID)?.absoluteString == "claude://resume?session=12345678-1234-1234-1234-1234567890ab")

        let claudeLocalRed = makeTask(app: .claude, id: "local_abc-123", title: "Claude Desktop Red", state: .red)
        #expect(AppJumper.deepLinkURL(for: claudeLocalRed)?.absoluteString == "claude://code/needs-input?session=local_abc-123&source=desktop_action")

        let claudeLocalGreen = makeTask(app: .claude, id: "local_abc-123", title: "Claude Desktop Green", state: .green)
        #expect(AppJumper.deepLinkURL(for: claudeLocalGreen)?.absoluteString == "claude://code/continue?session=local_abc-123&source=desktop_action")

        let claudeSession = makeTask(app: .claude, id: "session_xyz_123", title: "Claude Session", state: .green)
        #expect(AppJumper.deepLinkURL(for: claudeSession)?.absoluteString == "claude://code/session_xyz_123")

        let claudeCse = makeTask(app: .claude, id: "cse_abc_789", title: "Claude CSE", state: .yellow)
        #expect(AppJumper.deepLinkURL(for: claudeCse)?.absoluteString == "claude://code/cse_abc_789")

        let antigravityTask = makeTask(app: .antigravity, id: "5db9a090-a7fb-46b9-9afe-500f2ac5e42b", title: "微信拆Tab修后复测", state: .green)
        #expect(AppJumper.deepLinkURL(for: antigravityTask) == nil)

        let workBuddy = makeTask(app: .workBuddy, id: "session-123", title: "WorkBuddy", state: .green)
        #expect(AppJumper.deepLinkURL(for: workBuddy)?.absoluteString == "workbuddy://chat/session-123")

        let workBuddyEscaped = makeTask(app: .workBuddy, id: "会话/1?#", title: "WorkBuddy", state: .red)
        #expect(AppJumper.deepLinkURL(for: workBuddyEscaped)?.absoluteString == "workbuddy://chat/%E4%BC%9A%E8%AF%9D%2F1%3F%23")
    }

    @Test
    func antigravityAndCodexAccessibilityMatching() {
        let targetId = "5db9a090-a7fb-46b9-9afe-500f2ac5e42b"
        #expect(AntigravityAccessibilityJumper.matchesConversationURL("https://127.0.0.1:61838/c/\(targetId)", conversationId: targetId))
        #expect(AntigravityAccessibilityJumper.matchesConversationURL("https://127.0.0.1:61838/c/\(targetId)/", conversationId: targetId))
        #expect(AntigravityAccessibilityJumper.matchesConversationURL("https://127.0.0.1:61838/c/\(targetId)?tab=1", conversationId: targetId))
        #expect(AntigravityAccessibilityJumper.matchesConversationURL("https://127.0.0.1:61838/c/\(targetId.uppercased())", conversationId: targetId))
        #expect(!AntigravityAccessibilityJumper.matchesConversationURL("https://127.0.0.1:61838/c/other-id", conversationId: targetId))
        #expect(!AntigravityAccessibilityJumper.matchesConversationURL("https://127.0.0.1:61838/?project=default-cli-project", conversationId: targetId))

        #expect(AntigravityAccessibilityJumper.titleMatches(candidate: "AI Chat Traffic Light Widget", target: "AI Chat Traffic Light Widget"))
        #expect(AntigravityAccessibilityJumper.titleMatches(candidate: "AI Chat Traffic Light Wid…", target: "AI Chat Traffic Light Widget"))
        #expect(!AntigravityAccessibilityJumper.titleMatches(candidate: "Short", target: "Short Extra"))

        #expect(AntigravityAccessibilityJumper.matchesSearchResultById(
            rowText: "Quarterly Architecture Roadmap demo-project \(targetId) 22m",
            childTexts: ["Quarterly Architecture Roadmap", "demo-project", targetId, "22m"],
            conversationId: targetId
        ))
        #expect(!AntigravityAccessibilityJumper.matchesSearchResultById(
            rowText: "Quarterly Architecture Roadmap demo-project 22m",
            childTexts: ["Quarterly Architecture Roadmap", "demo-project", "22m"],
            conversationId: targetId
        ))
        #expect(AntigravityAccessibilityJumper.matchesSearchResultByTitle(
            childTexts: ["Quarterly Architecture Roadmap", "demo-project", "22m"],
            fallbackText: "",
            title: "Quarterly Architecture Roadmap"
        ))
        // Body snippet mentioning the target title in another conversation must NOT match.
        #expect(!AntigravityAccessibilityJumper.matchesSearchResultByTitle(
            childTexts: ["Permission Troubleshooting", "workspace-a", "...mentioned Quarterly Architecture Roadmap ..."],
            fallbackText: "Permission Troubleshooting workspace-a ...Quarterly Architecture Roadmap...",
            title: "Quarterly Architecture Roadmap"
        ))

        #expect(CodexAccessibilityMonitor.titleMatches(candidate: "创建skill市场页面HTML原型", target: "创建skill市场页面HTML原型"))
        #expect(CodexAccessibilityMonitor.titleMatches(candidate: "创建skill市场页面HT…", target: "创建skill市场页面HTML原型"))
        #expect(!CodexAccessibilityMonitor.titleMatches(candidate: "ABC", target: "ABCDEFGH"))
    }

    @Test
    func sqliteReaderReadsWALDatabaseAfterWriterClosesWithoutShm() throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbPath = tempDir.appendingPathComponent("wal_test.db").path
        var db: OpaquePointer?
        let openRC = sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil)
        #expect(openRC == SQLITE_OK)
        guard let db else {
            Issue.record("Failed to create test SQLite DB")
            return
        }

        let setupSQL = """
        PRAGMA journal_mode = WAL;
        CREATE TABLE t (id TEXT);
        INSERT INTO t VALUES ('ok');
        PRAGMA wal_checkpoint(TRUNCATE);
        """
        let execRC = sqlite3_exec(db, setupSQL, nil, nil, nil)
        #expect(execRC == SQLITE_OK)
        let closeRC = sqlite3_close(db)
        #expect(closeRC == SQLITE_OK)

        // Ensure -shm and -wal are absent just like when Antigravity checkpoints & idles
        let shmPath = dbPath + "-shm"
        let walPath = dbPath + "-wal"
        try? FileManager.default.removeItem(atPath: shmPath)
        try? FileManager.default.removeItem(atPath: walPath)
        #expect(!FileManager.default.fileExists(atPath: shmPath))
        #expect(!FileManager.default.fileExists(atPath: walPath))

        let rows = SQLiteReader().queryOptional(databasePath: dbPath, sql: "SELECT id FROM t")
        #expect(rows?.count == 1)
        #expect(rows?.first?["id"]?.stringValue == "ok")
        #expect(!FileManager.default.fileExists(atPath: shmPath))
    }

    @Test
    func codexAccessibilityRetainsLastSnapshotsWhenWindowUnavailable() {
        let monitor = CodexAccessibilityMonitor()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)

        // Cloud task running at t0
        let runningSnap = [
            CodexAccessibilityMonitor.SidebarThreadSnapshot(title: "云端长任务", status: .running)
        ]
        _ = monitor.merge(existingCodexConversations: [], sidebarSnapshots: runningSnap, now: t0)

        // Leaves running at t0 + 10 -> starts 3s settle window, settles into .completed at t0 + 14
        let normalSnap = [
            CodexAccessibilityMonitor.SidebarThreadSnapshot(title: "云端长任务", status: .normal),
            CodexAccessibilityMonitor.SidebarThreadSnapshot(title: "云端待确认", status: .needsInput(reason: "需要用户输入"))
        ]
        _ = monitor.merge(existingCodexConversations: [], sidebarSnapshots: normalSnap, now: t0.addingTimeInterval(10))
        let firstCompleted = monitor.merge(existingCodexConversations: [], sidebarSnapshots: normalSnap, now: t0.addingTimeInterval(14))
        #expect(firstCompleted.count == 2)
        if case .completed = firstCompleted.first(where: { $0.title == "云端长任务" })?.rawStatus {} else {
            Issue.record("Expected Cloud task to become completed after 3s settle window")
        }

        // Later re-merging the cached snapshot (simulating Space switch where window isn't visible) keeps both states
        let cachedMerged = monitor.merge(existingCodexConversations: [], sidebarSnapshots: normalSnap, now: t0.addingTimeInterval(60))
        #expect(cachedMerged.count == 2)
        if case .completed = cachedMerged.first(where: { $0.title == "云端长任务" })?.rawStatus {} else {
            Issue.record("Expected Cloud completed state to persist across cached merges")
        }
        if case .needsInput = cachedMerged.first(where: { $0.title == "云端待确认" })?.rawStatus {} else {
            Issue.record("Expected Cloud needsInput state to persist across cached merges")
        }
    }

    @Test
    func antigravityRawSummaryWaitingStepsAndSubagentBubbling() throws {
        func makeProto(field8Text: String?) -> Data {
            var data = Data([0x0A, 0x04]) // field 1, string len 4
            data.append(contentsOf: "Test".utf8)
            data.append(contentsOf: [0x10, 0x03]) // field 2 = 3
            if let field8Text {
                let payload = Data(field8Text.utf8)
                data.append(0x42) // (8 << 3) | 2
                data.append(UInt8(payload.count))
                data.append(payload)
            }
            return data
        }

        let noWait = makeProto(field8Text: nil)
        let browserWait = makeProto(field8Text: "call_1 webview_browser zhihu.com")
        let cmdWait = makeProto(field8Text: "run_command ls -la")

        #expect(AntigravityMonitor.waitingReasonFromRawSummary(noWait) == nil)
        #expect(AntigravityMonitor.waitingReasonFromRawSummary(browserWait) == "等待你审批浏览器操作")
        #expect(AntigravityMonitor.waitingReasonFromRawSummary(cmdWait) == "等待你审批命令执行")

        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbPath = tempDir.appendingPathComponent("conversation_summaries.db").path
        var db: OpaquePointer?
        #expect(sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK)
        guard let db else {
            Issue.record("Failed to open test conversation_summaries.db")
            return
        }
        defer { sqlite3_close(db) }

        let createSQL = """
        CREATE TABLE conversation_summaries (
            conversation_id TEXT PRIMARY KEY,
            title TEXT,
            preview TEXT,
            status TEXT,
            not_fully_idle INTEGER,
            killed INTEGER,
            last_modified_time TEXT,
            last_user_input_time TEXT,
            parent_conversation_id TEXT,
            step_count INTEGER,
            raw_summary BLOB
        );
        """
        #expect(sqlite3_exec(db, createSQL, nil, nil, nil) == SQLITE_OK)

        let insertSQL = """
        INSERT INTO conversation_summaries
        (conversation_id, title, preview, status, not_fully_idle, killed, last_modified_time, last_user_input_time, parent_conversation_id, step_count, raw_summary)
        VALUES (?, ?, ?, ?, ?, 0, '2026-12-04T09:47:07Z', '2026-12-04T09:46:00Z', ?, 10, ?);
        """

        func insertRow(id: String, title: String, status: String, notFullyIdle: Int32, parent: String, blob: Data) {
            var stmt: OpaquePointer?
            #expect(sqlite3_prepare_v2(db, insertSQL, -1, &stmt, nil) == SQLITE_OK)
            guard let stmt else { return }
            defer { sqlite3_finalize(stmt) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            sqlite3_bind_text(stmt, 1, id, -1, transient)
            sqlite3_bind_text(stmt, 2, title, -1, transient)
            sqlite3_bind_text(stmt, 3, title, -1, transient)
            sqlite3_bind_text(stmt, 4, status, -1, transient)
            sqlite3_bind_int(stmt, 5, notFullyIdle)
            sqlite3_bind_text(stmt, 6, parent, -1, transient)
            _ = blob.withUnsafeBytes { rawBuf in
                sqlite3_bind_blob(stmt, 7, rawBuf.baseAddress, Int32(blob.count), transient)
            }
            #expect(sqlite3_step(stmt) == SQLITE_DONE)
        }

        // Top-level conversation looks IDLE+nfi=1 (no field 8), while active child subagent waits on webview_browser approval
        insertRow(id: "parent-conv", title: "老乡鸡小程序首页Tabbar优化复核", status: "CASCADE_RUN_STATUS_IDLE", notFullyIdle: 1, parent: "", blob: noWait)
        insertRow(id: "child-subagent", title: "", status: "CASCADE_RUN_STATUS_RUNNING", notFullyIdle: 1, parent: "parent-conv", blob: browserWait)

        let observed = AntigravityMonitor(baseDirectory: tempDir).poll(now: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(observed.count == 1)
        if case .needsInput(let reason, _) = observed.first?.rawStatus {
            #expect(reason == "等待你审批浏览器操作")
        } else {
            Issue.record("Expected parent conversation to bubble subagent approval as needsInput, got \(String(describing: observed.first?.rawStatus))")
        }
    }

    @Test
    func claudeHookManagerFailClosedOnMalformedJSONAndPreservesPermissions() throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let settingsURL = tempDir.appendingPathComponent("settings.json")
        let supportDir = tempDir.appendingPathComponent("support", isDirectory: true)
        let manager = ClaudeHookManager(settingsURL: settingsURL, supportDirectory: supportDir)

        // 1. Malformed JSON (comment + trailing comma): MUST throw invalidJSONFormat and leave file untouched
        let malformed = "{ // comment\n  \"permissions\": {\"deny\": [\"Read(.env)\"]},\n}\n"
        try malformed.write(to: settingsURL, atomically: true, encoding: .utf8)
        let malformedDataBefore = try Data(contentsOf: settingsURL)

        var threwInvalidJSON = false
        do {
            try manager.install()
        } catch let err as ClaudeHookError {
            threwInvalidJSON = (err == .invalidJSONFormat)
        }
        #expect(threwInvalidJSON)
        #expect(try Data(contentsOf: settingsURL) == malformedDataBefore)

        // 2. Non-object JSON or non-dictionary `hooks`: MUST throw and leave file untouched
        try "[\"not-an-object\"]".write(to: settingsURL, atomically: true, encoding: .utf8)
        let nonObjBefore = try Data(contentsOf: settingsURL)
        #expect(throws: ClaudeHookError.self) {
            try manager.install()
        }
        #expect(try Data(contentsOf: settingsURL) == nonObjBefore)

        try #"{"hooks": "invalid", "permissions": {"deny": ["Read(.env)"]}}"#.write(to: settingsURL, atomically: true, encoding: .utf8)
        let badHooksBefore = try Data(contentsOf: settingsURL)
        #expect(throws: ClaudeHookError.self) {
            try manager.install()
        }
        #expect(try Data(contentsOf: settingsURL) == badHooksBefore)

        // 3. Valid JSON with UTF-8 BOM + 0600 permissions: MUST succeed, preserve permissions & deny rules, and create 0600 backup
        let validJSON = """
        {
          "env": { "SECRET_KEY": "abc" },
          "permissions": { "deny": ["Read(.env)"] }
        }
        """
        var bomData = Data([0xEF, 0xBB, 0xBF])
        bomData.append(Data(validJSON.utf8))
        try bomData.write(to: settingsURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: settingsURL.path)

        try manager.install()
        #expect(manager.isInstalled())

        let permsAfterInstall = (try FileManager.default.attributesOfItem(atPath: settingsURL.path)[.posixPermissions] as? NSNumber)?.intValue
        #expect(permsAfterInstall == 0o600)

        let installedObj = try JSONSerialization.jsonObject(with: Data(contentsOf: settingsURL)) as? [String: Any]
        let permsObj = installedObj?["permissions"] as? [String: Any]
        #expect((permsObj?["deny"] as? [String]) == ["Read(.env)"])
        #expect((installedObj?["env"] as? [String: String])?["SECRET_KEY"] == "abc")

        // Backup created with 0600
        #expect(FileManager.default.fileExists(atPath: manager.backupSettingsURL.path))
        let backupPerms = (try FileManager.default.attributesOfItem(atPath: manager.backupSettingsURL.path)[.posixPermissions] as? NSNumber)?.intValue
        #expect(backupPerms == 0o600)

        // Uninstall also keeps 0600 and existing keys
        try manager.uninstall()
        #expect(!manager.isInstalled())
        let permsAfterUninstall = (try FileManager.default.attributesOfItem(atPath: settingsURL.path)[.posixPermissions] as? NSNumber)?.intValue
        #expect(permsAfterUninstall == 0o600)
        let uninstalledObj = try JSONSerialization.jsonObject(with: Data(contentsOf: settingsURL)) as? [String: Any]
        #expect(((uninstalledObj?["permissions"] as? [String: Any])?["deny"] as? [String]) == ["Read(.env)"])

        // 4. Non-existent settings.json defaults to 0600 on creation
        try FileManager.default.removeItem(at: settingsURL)
        try manager.install()
        let createdPerms = (try FileManager.default.attributesOfItem(atPath: settingsURL.path)[.posixPermissions] as? NSNumber)?.intValue
        #expect(createdPerms == 0o600)
    }

    @Test
    func tailFileReaderHandlesSplitMultibyteUTF8AndByteBoundedCache() throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Put Chinese UTF-8 lines before and after the seek boundary so seeking splits mid-rune
        let fileURL = tempDir.appendingPathComponent("utf8_split.jsonl")
        let header = String(repeating: "中", count: 80) + "\n"
        let tailLine = "中文测试标题不乱码\n"
        // Construct ~500 bytes where tail window of 64 bytes lands inside a 3-byte Chinese rune
        var body = String(repeating: "汉", count: 150) + "\n"
        body += tailLine
        try (header + body).write(to: fileURL, atomically: true, encoding: .utf8)

        // Tail read across mid-UTF8 cut must NOT corrupt tailLine into Latin-1 mojibake
        let smallReader = TailFileReader(maxCachedFiles: 4, maxCachedBytes: 2048)
        let (tailLines, _) = smallReader.readTailLines(atPath: fileURL.path, maxBytes: 40)
        #expect(tailLines.contains("中文测试标题不乱码"))

        // Head read where maxBytes splits a Chinese rune must keep prior intact Chinese lines
        let (headLines) = smallReader.readHeadLines(atPath: fileURL.path, maxBytes: 40)
        #expect(headLines.isEmpty || headLines.allSatisfy { !$0.contains("ä¸") })

        // Byte-bounded LRU cache must never exceed maxCachedBytes (2048)
        for idx in 0..<6 {
            let f = tempDir.appendingPathComponent("cache_\(idx).txt")
            try (String(repeating: "A", count: 800) + "\n").write(to: f, atomically: true, encoding: .utf8)
            _ = smallReader.readTailLines(atPath: f.path, maxBytes: 2048)
        }
        #expect(smallReader.currentCachedBytes <= 2048)
    }

    @Test
    func claudeHookManagerUsesIsolatedPythonChecksAllEventsAndCleansUpScript() throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let settingsURL = tempDir.appendingPathComponent("settings.json")
        let supportDir = tempDir.appendingPathComponent("support", isDirectory: true)
        let manager = ClaudeHookManager(settingsURL: settingsURL, supportDirectory: supportDir)

        try manager.install()
        #expect(manager.isInstalled())
        #expect(FileManager.default.fileExists(atPath: manager.reporterScriptURL.path))

        // Verify python3 -I -c isolated mode in generated script
        let scriptText = try String(contentsOf: manager.reporterScriptURL, encoding: .utf8)
        #expect(scriptText.contains("/usr/bin/python3 -I -c"))

        // Partial hook entry (missing PostToolUse / PermissionRequest) must report NOT installed
        let data = try Data(contentsOf: settingsURL)
        var obj = (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        var hooks = (obj["hooks"] as? [String: Any]) ?? [:]
        hooks.removeValue(forKey: "PostToolUse")
        obj["hooks"] = hooks
        try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted]).write(to: settingsURL)
        #expect(!manager.isInstalled())

        // Uninstall must clean up reporter script as well
        try manager.uninstall()
        #expect(!manager.isInstalled())
        #expect(!FileManager.default.fileExists(atPath: manager.reporterScriptURL.path))
    }

    @Test
    func claudeMonitorIgnoresIdlePromptAndGenericNotifications() throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // idle_prompt should NOT trigger Red
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let idleEv = ClaudeHookEvent(ts: now.timeIntervalSince1970, event: "Notification", sessionId: "s-idle", cwd: "/tmp/p", notificationType: "idle_prompt", toolName: nil)
        let idleStatus = ClaudeMonitor.statusFromHookEvent(idleEv)
        if case .idle = idleStatus.status {} else {
            Issue.record("Expected idle_prompt to resolve to idle, got \(idleStatus.status)")
        }

        // Generic Notification after Stop must NOT overwrite Stop (Green)
        let eventsURL = tempDir.appendingPathComponent("claude-hook-events.jsonl")
        let projectDir = tempDir.appendingPathComponent("projects/-tmp-p", isDirectory: true)
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
        let sessionURL = projectDir.appendingPathComponent("11111111-1111-1111-1111-111111111111.jsonl")
        try #"{"type":"assistant","timestamp":"2026-12-04T05:00:00Z","message":{"stop_reason":"end_turn","content":[{"type":"text","text":"Done"}]}}"#.appending("\n").write(to: sessionURL, atomically: true, encoding: .utf8)

        let stopTs = now.timeIntervalSince1970 - 5
        let notifTs = now.timeIntervalSince1970 - 2
        let hookLines = """
        {"ts":\(stopTs),"event":"Stop","session_id":"11111111-1111-1111-1111-111111111111","cwd":"/tmp/p","notification_type":"","tool_name":""}
        {"ts":\(notifTs),"event":"Notification","session_id":"11111111-1111-1111-1111-111111111111","cwd":"/tmp/p","notification_type":"idle_prompt","tool_name":""}
        """
        try (hookLines + "\n").write(to: eventsURL, atomically: true, encoding: .utf8)

        let observed = ClaudeMonitor(claudeDirectory: tempDir, hookEventsURL: eventsURL).poll(now: now)
        #expect(observed.count == 1)
        if case .completed = observed.first?.rawStatus {} else {
            Issue.record("Expected completed (Stop) to survive generic idle_prompt Notification, got \(String(describing: observed.first?.rawStatus))")
        }
    }

    @Test
    func stateStorePruningAdvancesBaselineToPreventResurrection() throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let storeURL = tempDir.appendingPathComponent("state.json")
        let store = StateStore(storageURL: storeURL, initialNow: t0)

        let oldStamp = t0.timeIntervalSince1970 + 100
        let obsOld = ObservedConversation(
            app: .codex,
            conversationId: "old-read",
            title: "Old Read",
            subtitle: "",
            rawStatus: .completed(stamp: oldStamp),
            updatedAt: Date(timeIntervalSince1970: oldStamp)
        )
        let initialTasks = store.reconcile(observed: [obsOld])
        #expect(initialTasks.count == 1)
        store.markRead(task: initialTasks[0], now: Date(timeIntervalSince1970: oldStamp + 10))

        // Trigger pruning 40 days later via another markRead -> old-read stamp is pruned,
        // and baselineTimestamp advances to (40 days - 30 days) = t0 + 10 days > oldStamp
        let fortyDaysLater = t0.addingTimeInterval(40 * 24 * 3600)
        let obsNew = ObservedConversation(
            app: .codex,
            conversationId: "new-read",
            title: "New Read",
            subtitle: "",
            rawStatus: .completed(stamp: fortyDaysLater.timeIntervalSince1970),
            updatedAt: fortyDaysLater
        )
        let newTasks = store.reconcile(observed: [obsOld, obsNew])
        #expect(newTasks.count == 1)
        store.markRead(task: newTasks[0], now: fortyDaysLater)

        // old-read MUST NOT resurrect as Green after its stamp was pruned!
        let afterPrune = store.reconcile(observed: [obsOld])
        #expect(afterPrune.isEmpty)
    }

    @Test
    func quickSenderBuildsEncodedDeepLinksForAllApps() {
        #expect(QuickSender.composeURL(for: .antigravity, prompt: "   \n  ") == nil)

        let agyURL = QuickSender.composeURL(for: .antigravity, prompt: "帮我查 A&B=1+2 #日志")
        #expect(agyURL != nil)
        #expect(agyURL?.scheme == "antigravity")
        #expect(agyURL?.host == "open")
        let agyQuery = URLComponents(url: agyURL!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(agyQuery.first(where: { $0.name == "prompt" })?.value == "帮我查 A&B=1+2 #日志")

        let agyWithPath = QuickSender.composeURL(
            for: .antigravity,
            prompt: "运行单测",
            workspacePath: "/Users/test/my project"
        )
        let agyPathQuery = URLComponents(url: agyWithPath!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(agyPathQuery.first(where: { $0.name == "path" })?.value == "/Users/test/my project")
        #expect(agyPathQuery.first(where: { $0.name == "prompt" })?.value == "运行单测")

        let codexURL = QuickSender.composeURL(for: .codex, prompt: "查找AI制作抖音视频经验分享")
        #expect(codexURL?.scheme == "codex")
        #expect(codexURL?.host == "threads")
        #expect(codexURL?.path == "/new")
        let codexQuery = URLComponents(url: codexURL!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(codexQuery.first(where: { $0.name == "prompt" })?.value == "查找AI制作抖音视频经验分享")

        let claudeURL = QuickSender.composeURL(for: .claude, prompt: "Refactor parser")
        #expect(claudeURL?.scheme == "claude")
        #expect(claudeURL?.host == "new")
        let claudeQuery = URLComponents(url: claudeURL!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(claudeQuery.first(where: { $0.name == "prompt" })?.value == "Refactor parser")
    }

    @Test
    func quickSenderAttachmentsAndStorePruning() throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        // Create an old screenshot (> 7 days) and ensure saving a new one prunes it
        let staleURL = tempDir.appendingPathComponent("shot-old.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: staleURL)
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-9 * 24 * 3600)],
            ofItemAtPath: staleURL.path
        )

        let saved = try QuickSendAttachmentStore.savePNGData(Data([0x89, 0x50, 0x4E, 0x47]), in: tempDir, now: now)
        #expect(FileManager.default.fileExists(atPath: saved.fileURL.path))
        #expect(!FileManager.default.fileExists(atPath: staleURL.path))

        // Image-only prompt for Antigravity embeds file path
        let agyOnly = QuickSender.composePromptText(prompt: "  ", attachments: [saved], for: .antigravity)
        #expect(agyOnly?.contains(saved.fileURL.path) == true)

        // Text + image for Codex embeds both
        let codexBoth = QuickSender.composePromptText(prompt: "看下这个报错", attachments: [saved], for: .codex)
        #expect(codexBoth?.contains("看下这个报错") == true)
        #expect(codexBoth?.contains(saved.fileURL.path) == true)

        // Claude keeps prompt clean (image delivered via pasteboard)
        let claudeBoth = QuickSender.composePromptText(prompt: "看下这个报错", attachments: [saved], for: .claude)
        #expect(claudeBoth == "看下这个报错")
        #expect(QuickSender.composePromptText(prompt: "", attachments: [saved], for: .claude) == "请查看截图")
    }

    @Test
    func antigravityPrefersChineseFirstUserPromptAndExtractsWorkspaceName() throws {
        let headLines = [
            #"{"step_index":0,"type":"USER_INPUT","status":"DONE","content":"<USER_REQUEST>\nChatGPT 的这个功能能否在 antigravity 上实现？\n</USER_REQUEST>\n<ADDITIONAL_METADATA>\nThe current local time is: 2026-12-17\n</ADDITIONAL_METADATA>"}"#
        ]
        #expect(AntigravityMonitor.extractFirstUserPrompt(from: headLines) == "ChatGPT 的这个功能能否在 antigravity 上实现？")
        #expect(AntigravityMonitor.containsCJK("中文标题"))
        #expect(!AntigravityMonitor.containsCJK("ChatGPT Feature On Antigravity"))
        #expect(AntigravityMonitor.extractProjectName(fromWorkspaceURIs: #"["file:///Users/test/workspace/multi-agent"]"#) == "multi-agent")
        #expect(AntigravityMonitor.extractProjectName(fromWorkspaceURIs: "[]") == nil)

        // End-to-end poll test: English DB title gets replaced by Chinese transcript prompt while preserving jumpTitle
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let convId = "conv-zh-test"
        let logsDir = tempDir
            .appendingPathComponent("brain/\(convId)/.system_generated/logs", isDirectory: true)
        try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)
        try (headLines[0] + "\n").write(
            to: logsDir.appendingPathComponent("transcript.jsonl"),
            atomically: true,
            encoding: .utf8
        )

        let dbPath = tempDir.appendingPathComponent("conversation_summaries.db").path
        var db: OpaquePointer?
        #expect(sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK)
        guard let db else { return }
        defer { sqlite3_close(db) }

        let sql = """
        CREATE TABLE conversation_summaries (
            conversation_id TEXT PRIMARY KEY,
            title TEXT,
            preview TEXT,
            status TEXT,
            not_fully_idle INTEGER,
            killed INTEGER,
            last_modified_time TEXT,
            last_user_input_time TEXT,
            parent_conversation_id TEXT,
            step_count INTEGER,
            raw_summary BLOB,
            workspace_uris TEXT
        );
        INSERT INTO conversation_summaries VALUES (
            '\(convId)',
            'ChatGPT Feature On Antigravity',
            'ChatGPT Feature On Antigravity',
            'CASCADE_RUN_STATUS_RUNNING',
            1, 0,
            '2026-12-17 12:58:06.000000+00:00',
            '2026-12-17 12:54:51.000000+00:00',
            '', 10, X'',
            '["file:///Users/test/workspace/multi-agent"]'
        );
        """
        #expect(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)

        let observed = AntigravityMonitor(baseDirectory: tempDir).poll(now: Date())
        #expect(observed.count == 1)
        #expect(observed.first?.title == "ChatGPT 的这个功能能否在 antigravity 上实现？")
        #expect(observed.first?.jumpTitle == "ChatGPT Feature On Antigravity")
        #expect(observed.first?.projectName == "multi-agent")
        #expect(observed.first?.isCLI == false)
    }

    @Test
    func antigravityMonitorDetectsCLISessionsAndResolvesSiblingTranscriptAndWorkspaceURL() throws {
        let rootDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let agyDir = rootDir.appendingPathComponent("antigravity", isDirectory: true)
        let cliDir = rootDir.appendingPathComponent("antigravity-cli", isDirectory: true)
        let convId = "cli-session-1"
        let cliLogsDir = cliDir.appendingPathComponent("brain/\(convId)/.system_generated/logs", isDirectory: true)
        try FileManager.default.createDirectory(at: agyDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: cliLogsDir, withIntermediateDirectories: true)

        let cliLine = #"{"step_index":0,"type":"USER_INPUT","status":"DONE","content":"<USER_REQUEST>\n# 挑战我的数字人格。只读当前工作目录\n</USER_REQUEST>"}"# + "\n"
        try cliLine.write(to: cliLogsDir.appendingPathComponent("transcript.jsonl"), atomically: true, encoding: .utf8)

        let dbPath = agyDir.appendingPathComponent("conversation_summaries.db").path
        var db: OpaquePointer?
        #expect(sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK)
        guard let db else { return }
        defer { sqlite3_close(db) }

        let sql = """
        CREATE TABLE conversation_summaries (
            conversation_id TEXT PRIMARY KEY,
            title TEXT,
            preview TEXT,
            status TEXT,
            not_fully_idle INTEGER,
            killed INTEGER,
            last_modified_time TEXT,
            last_user_input_time TEXT,
            parent_conversation_id TEXT,
            step_count INTEGER,
            raw_summary BLOB,
            workspace_uris TEXT,
            source TEXT,
            app_data_dir TEXT
        );
        INSERT INTO conversation_summaries VALUES (
            '\(convId)',
            '',
            '',
            'CASCADE_RUN_STATUS_IDLE',
            0, 0,
            '2026-12-18 14:10:00.000000+00:00',
            '2026-12-18 14:09:00.000000+00:00',
            '', 5, X'',
            '["file:///Users/test/03-%E6%95%B0%E5%AD%97%E4%BA%BA%E6%A0%BC%E6%8C%91%E6%88%98"]',
            'CORTEX_TRAJECTORY_SOURCE_CLI',
            'antigravity-cli'
        );
        """
        #expect(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)

        let observed = AntigravityMonitor(baseDirectory: agyDir).poll(now: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(observed.count == 1)
        let item = try #require(observed.first)
        #expect(item.isCLI == true)
        #expect(item.title == "# 挑战我的数字人格。只读当前工作目录")
        #expect(item.projectName == "03-数字人格挑战")
        #expect(item.workspaceURL?.path == "/Users/test/03-数字人格挑战")

        let store = StateStore(
            storageURL: rootDir.appendingPathComponent("state.json"),
            initialNow: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let reconciled = store.reconcile(observed: observed)
        #expect(reconciled.first?.displayTag == "AGY·CLI")
        #expect(reconciled.first?.workspaceURL?.path == "/Users/test/03-数字人格挑战")
    }

    @Test
    func fastDateParsingMatchesISO8601AcrossFormatsAndTimezones() throws {
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoBasic = ISO8601DateFormatter()
        isoBasic.formatOptions = [.withInternetDateTime]

        let cases: [(String, Date?)] = [
            ("2026-12-04T05:00:15Z", isoBasic.date(from: "2026-12-04T05:00:15Z")),
            ("2026-12-04T05:00:15.123Z", isoFrac.date(from: "2026-12-04T05:00:15.123Z")),
            ("2026-12-18 14:10:00.250000+08:00", isoFrac.date(from: "2026-12-18T14:10:00.250+08:00")),
            ("2024-02-29T23:59:59.5-05:30", isoFrac.date(from: "2024-02-29T23:59:59.500-05:30")),
            ("  1970-01-01T00:00:00Z  ", Date(timeIntervalSince1970: 0)),
            ("2026-12-31 03:44:50+00:00", isoBasic.date(from: "2026-12-31T03:44:50Z"))
        ]
        for (raw, expected) in cases {
            let actual = try #require(DateParsing.parse(raw), "Failed to parse \(raw)")
            let exp = try #require(expected)
            #expect(abs(actual.timeIntervalSince1970 - exp.timeIntervalSince1970) < 0.001, "Mismatch for \(raw)")
        }

        // Non-leap year Feb 29 must be rejected
        #expect(DateParsing.parse("2026-02-29T00:00:00Z") == nil)
        #expect(DateParsing.parse("") == nil)
    }

    @Test
    func codexMonitorRolloutCachePreservesDynamicSettlingWindowAndInvalidatesOnWrite() throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let baseNow = Date()
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let t0Str = iso.string(from: baseNow.addingTimeInterval(-10))
        let tCompleteStr = iso.string(from: baseNow)
        let tNextStartStr = iso.string(from: baseNow.addingTimeInterval(6))

        let rolloutURL = tempDir.appendingPathComponent("rollout-cache-test.jsonl")
        let initialContent = """
        {"timestamp":"\(t0Str)","type":"event_msg","payload":{"type":"task_started"}}
        {"timestamp":"\(tCompleteStr)","type":"event_msg","payload":{"type":"task_complete"}}
        """ + "\n"
        try initialContent.write(to: rolloutURL, atomically: true, encoding: .utf8)

        let dbPath = tempDir.appendingPathComponent("state_5.sqlite").path
        var db: OpaquePointer?
        #expect(sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK)
        guard let db else { return }
        defer { sqlite3_close(db) }

        let nowSec = baseNow.timeIntervalSince1970
        let sql = """
        CREATE TABLE threads (
            id TEXT PRIMARY KEY,
            name TEXT,
            title TEXT,
            preview TEXT,
            first_user_message TEXT,
            rollout_path TEXT,
            updated_at REAL,
            updated_at_ms REAL,
            cwd TEXT,
            archived INTEGER,
            attached_thread_parent_id TEXT,
            thread_source TEXT,
            source TEXT
        );
        INSERT INTO threads VALUES (
            'thread-cache-1', 'Cache Test', '', '', '',
            '\(rolloutURL.path)', \(nowSec), \(nowSec * 1000.0), '/tmp/demo',
            0, '', 'cli', 'cli'
        );
        """
        #expect(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)

        let monitor = CodexMonitor(baseDirectory: tempDir)

        // At t + 1s after task_complete, still settling -> .running ("正在收尾")
        let obs1 = monitor.poll(now: baseNow.addingTimeInterval(1.0))
        #expect(obs1.count == 1)
        #expect(obs1[0].rawStatus == .running)

        // At t + 5s after task_complete, file unchanged -> cache hit still evaluates .completed!
        let obs2 = monitor.poll(now: baseNow.addingTimeInterval(5.0))
        #expect(obs2.count == 1)
        if case .completed = obs2[0].rawStatus {
            // expected
        } else {
            Issue.record("Expected .completed from cached summary after 3s settle, got \(obs2[0].rawStatus)")
        }

        // Now append a new task_started to the rollout -> size changes -> cache invalidates -> .running
        let updatedContent = initialContent + #"{"timestamp":"\#(tNextStartStr)","type":"event_msg","payload":{"type":"task_started"}}"# + "\n"
        try updatedContent.write(to: rolloutURL, atomically: true, encoding: .utf8)
        let obs3 = monitor.poll(now: baseNow.addingTimeInterval(7.0))
        #expect(obs3.count == 1)
        #expect(obs3[0].rawStatus == .running)
    }
}

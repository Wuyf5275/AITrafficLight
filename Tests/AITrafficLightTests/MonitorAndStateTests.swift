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
    func tailFileReaderPreservesChineseUTF8AcrossMidCharBoundary() throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("utf8_chinese.jsonl")
        let chineseChunk = String(repeating: "中文对话标题测试", count: 40)
        var content = ""
        for i in 0..<25 {
            content += #"{"idx":\#(i),"text":"\#(chineseChunk)"}"# + "\n"
        }
        try content.write(to: fileURL, atomically: true, encoding: .utf8)

        let reader = TailFileReader()
        // Pick an intentionally awkward byte offset that slices mid-3-byte Chinese UTF-8 sequence
        let (tailLines, _) = reader.readTailLines(atPath: fileURL.path, maxBytes: 1001)
        #expect(!tailLines.isEmpty)
        #expect(tailLines.last?.contains("中文对话标题测试") == true)

        let headLines = reader.readHeadLines(atPath: fileURL.path, maxBytes: 1001)
        #expect(!headLines.isEmpty)
        #expect(headLines.first?.contains("中文对话标题测试") == true)
    }

    @Test
    func claudeHookManagerRefusesToOverwriteInvalidJSON() throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let settingsURL = tempDir.appendingPathComponent("settings.json")
        let brokenJSON = "{ \"env\": broken_unquoted_value"
        try brokenJSON.write(to: settingsURL, atomically: true, encoding: .utf8)

        let manager = ClaudeHookManager(settingsURL: settingsURL, supportDirectory: tempDir.appendingPathComponent("support"))
        var threw = false
        do {
            try manager.install()
        } catch {
            threw = true
        }
        #expect(threw)
        let after = try String(contentsOf: settingsURL, encoding: .utf8)
        #expect(after == brokenJSON)
    }

    @Test
    func staleClaudeRunningHookExpiresToIdle() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let staleHook = ClaudeHookEvent(
            ts: now.timeIntervalSince1970 - 900,
            event: "PreToolUse",
            sessionId: "crashed-session",
            cwd: "/tmp/proj",
            notificationType: nil,
            toolName: "Bash"
        )
        let resolved = ClaudeMonitor.statusFromHookEvent(staleHook, now: now)
        if case .idle = resolved.status {} else {
            Issue.record("Expected stale running hook (>600s) to expire to idle, got \(resolved.status)")
        }
    }

    @Test
    func stateStoreDeduplicatesDuplicateUniqueKeys() throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let t0 = Date(timeIntervalSince1970: 1_900_000_000)
        let store = StateStore(storageURL: tempDir.appendingPathComponent("state.json"), initialNow: t0)
        let dup1 = ObservedConversation(app: .codex, conversationId: "ax:重复标题", title: "重复标题", subtitle: "", rawStatus: .running, updatedAt: t0)
        let dup2 = ObservedConversation(app: .codex, conversationId: "ax:重复标题", title: "重复标题", subtitle: "需要输入", rawStatus: .needsInput(reason: "需要输入", stamp: t0.timeIntervalSince1970 + 1), updatedAt: t0.addingTimeInterval(1))
        let reconciled = store.reconcile(observed: [dup1, dup2])
        #expect(reconciled.count == 1)
        #expect(reconciled[0].state == .red)
    }

    @Test
    func antigravityMonitorExcludesWorkflowSubagentsWithEmptyParent() throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbPath = tempDir.appendingPathComponent("conversation_summaries.db").path
        var db: OpaquePointer?
        #expect(sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK)
        guard let db else { return }

        let setupSQL = """
        CREATE TABLE conversation_summaries (
            conversation_id TEXT PRIMARY KEY,
            title TEXT NOT NULL DEFAULT '',
            preview TEXT NOT NULL DEFAULT '',
            step_count INTEGER NOT NULL DEFAULT 0,
            last_modified_time DATETIME NOT NULL,
            status TEXT NOT NULL DEFAULT '',
            agent_name TEXT NOT NULL DEFAULT '',
            parent_conversation_id TEXT NOT NULL DEFAULT '',
            nesting_depth INTEGER NOT NULL DEFAULT 0,
            not_fully_idle NUMERIC NOT NULL DEFAULT 0,
            killed NUMERIC NOT NULL DEFAULT 0,
            last_user_input_time DATETIME NOT NULL DEFAULT ''
        );
        INSERT INTO conversation_summaries VALUES
            ('main-1', 'libtv 插件', '', 10, '2026-12-06 11:24:29+00:00', 'CASCADE_RUN_STATUS_IDLE', '', '', 0, 1, 0, ''),
            ('wf-sub-1', '', 'workflow prompt', 5, '2026-12-06 11:25:28+00:00', 'CASCADE_RUN_STATUS_RUNNING', 'self', '', 0, 1, 0, ''),
            ('child-1', '', 'subagent', 3, '2026-12-06 11:25:30+00:00', 'CASCADE_RUN_STATUS_RUNNING', 'browser', 'main-1', 1, 1, 0, '');
        """
        #expect(sqlite3_exec(db, setupSQL, nil, nil, nil) == SQLITE_OK)
        #expect(sqlite3_close(db) == SQLITE_OK)

        let monitor = AntigravityMonitor(baseDirectory: tempDir)
        let now = DateParsing.parse("2026-12-06T11:26:00Z")!
        let observed = monitor.poll(now: now)
        #expect(observed.count == 1)
        #expect(observed.first?.conversationId == "main-1")
        #expect(observed.first?.rawStatus == .running)
    }
}

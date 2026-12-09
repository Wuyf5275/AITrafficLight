import Foundation
import Testing
@testable import AITrafficLightCore

struct CodexSidebarApprovalTests {
    @Test func currentDesktopApprovalBadgesOverrideWorkingStatus() {
        for badge in ["待审批", "等待批准", "Awaiting approval", "Needs approval", "Needs input"] {
            #expect(CodexAccessibilityMonitor.classifySidebarLabels(["处理中", badge]) == .needsInput(reason: badge))
        }
        #expect(CodexAccessibilityMonitor.classifySidebarLabels(["处理中"]) == .running)
        #expect(CodexAccessibilityMonitor.classifySidebarLabels(["整理待审批清单"]) == .normal)
    }

    @Test func runningLocalChatCountsAsRedOnlyWhileSidebarApprovalIsPending() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let now = Date()
        let store = StateStore(storageURL: dir.appendingPathComponent("state.json"), initialNow: now)
        let monitor = CodexAccessibilityMonitor()
        let local = ObservedConversation(app: .codex, conversationId: "test-chat", title: "Test",
                                         subtitle: "", rawStatus: .running, updatedAt: now)

        func states(for labels: [String], at date: Date) -> [TaskLightState] {
            let snapshot = CodexAccessibilityMonitor.SidebarThreadSnapshot(
                title: local.title, status: CodexAccessibilityMonitor.classifySidebarLabels(labels)
            )
            return store.reconcile(observed: monitor.merge(existingCodexConversations: [local],
                                                            sidebarSnapshots: [snapshot], now: date)).map(\.state)
        }

        #expect(states(for: ["处理中", "待审批"], at: now) == [.red])
        #expect(states(for: ["等待批准"], at: now.addingTimeInterval(3)) == [.red])
        #expect(states(for: ["处理中"], at: now.addingTimeInterval(6)) == [.yellow])
    }
}

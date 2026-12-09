import Foundation
import SQLite3
import Testing
@testable import AITrafficLightCore

struct ParsedLogCacheTests {
    private let epoch = Date(timeIntervalSince1970: 1_700_000_000)

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func repeatedPollsParseOnceAndDetectRotationAndTruncation() throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("session.jsonl")
        let cache = ParsedLogCache<[String]>(limit: 4)
        let reader = TailFileReader()
        var parses = 0
        func read() -> [String]? {
            cache.read(file.path) { revision in
                parses += 1
                return reader.readTailLines(atPath: file.path, revision: revision, maxBytes: 4096).lines
            }
        }
        func write(_ text: String, atomically: Bool) throws {
            try text.write(to: file, atomically: atomically, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: epoch], ofItemAtPath: file.path)
        }
        try write("one\n", atomically: true)
        #expect(cache.read(file.path) { _ in nil } == nil)
        for _ in 0..<40 {
            #expect(read() == ["one"])
        }
        #expect(parses == 1)
        try write("two\n", atomically: true)
        #expect(read() == ["two"])
        try write("x\n", atomically: false)
        #expect(read() == ["x"])
        #expect(parses == 3)
    }

    @Test func codexSettlesAndExpiresAgainstCurrentTimeAcrossPolls() throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = dir.appendingPathComponent("rollout.jsonl")
        let database = dir.appendingPathComponent("state_5.sqlite")
        var db: OpaquePointer?
        try #require(sqlite3_open(database.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        let create = """
        CREATE TABLE threads (id, name, title, preview, first_user_message, rollout_path, updated_at,
                              updated_at_ms, cwd, archived, attached_thread_parent_id, thread_source, source);
        INSERT INTO threads (id, name, rollout_path, updated_at, archived, source)
        VALUES ('id', 'old title', '\(log.path.replacingOccurrences(of: "'", with: "''"))', 1700000000, 0, 'cli');
        """
        try #require(sqlite3_exec(db, create, nil, nil, nil) == SQLITE_OK)
        let monitor = CodexMonitor(baseDirectory: dir)
        func writeEvent(_ name: String) throws {
            let event = #"{"type":"event_msg","payload":{"type":"\#(name)"}}"#
            try event.write(to: log, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: epoch], ofItemAtPath: log.path)
        }
        try writeEvent("task_complete")
        #expect(monitor.poll(now: epoch.addingTimeInterval(2)).first?.rawStatus == .running)
        #expect(monitor.poll(now: epoch.addingTimeInterval(3)).first?.rawStatus == .completed(stamp: epoch.timeIntervalSince1970))
        try writeEvent("task_started")
        #expect(monitor.poll(now: epoch.addingTimeInterval(7200)).first?.rawStatus == .running)
        try #require(sqlite3_exec(db, "UPDATE threads SET name='new title', updated_at=1700000050", nil, nil, nil) == SQLITE_OK)
        let expired = try #require(monitor.poll(now: epoch.addingTimeInterval(7201)).first)
        #expect(expired.rawStatus == .idle(stamp: 1_700_000_050))
        #expect(expired.title == "new title")
    }

    @Test func claudeExpiresSessionAndHookWithoutChangesToLogs() throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let project = dir.appendingPathComponent("projects/project")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let log = project.appendingPathComponent("session.jsonl")
        let hooks = dir.appendingPathComponent("hooks.jsonl")
        try #"{"type":"user","message":{"content":"hello"}}"#.write(to: log, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: epoch], ofItemAtPath: log.path)
        let monitor = ClaudeMonitor(claudeDirectory: dir, hookEventsURL: hooks)
        #expect(monitor.poll(now: epoch.addingTimeInterval(600)).first?.rawStatus == .running)
        #expect(monitor.poll(now: epoch.addingTimeInterval(601)).first?.rawStatus == .idle(stamp: epoch.timeIntervalSince1970))
        try #"{"ts":1700000000,"event":"Stop","session_id":"session"}"#.write(to: hooks, atomically: true, encoding: .utf8)
        #expect(monitor.poll(now: epoch.addingTimeInterval(86400)).first?.rawStatus == .completed(stamp: epoch.timeIntervalSince1970))
        #expect(monitor.poll(now: epoch.addingTimeInterval(86401)).first?.rawStatus == .idle(stamp: epoch.timeIntervalSince1970))
    }
}

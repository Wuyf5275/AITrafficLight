import Foundation
import Testing
@testable import AITrafficLightCore

struct QuotaDisplayStateTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func window(_ label: String, resetIn: Double? = nil, observed: Date? = nil) -> QuotaWindow {
        QuotaWindow(label: label, usedPercent: 8, resetsAt: resetIn.map(now.addingTimeInterval),
                    observedAt: observed ?? now)
    }

    // Synthetic credential metadata. No tokens or user files are used.
    private func context() throws -> QuotaAccountContext {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data(UUID().uuidString.utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        return try #require(QuotaAccountContext(files: [file]))
    }

    @Test func temporaryErrorsPreserveTheOriginalObservationUntilExpiry() throws {
        var state = QuotaDisplayState()
        let account = try context()
        let short = window("5h", resetIn: 240)
        let long = window("7d")
        state.receive(QuotaReading(result: .live([short, long]), context: account), now: now)
        state.receive(QuotaReading(result: .failed, context: account), now: now.addingTimeInterval(180))
        #expect(state.status == .stale)
        #expect(state.windows == [short, long])
        #expect(state.observedAt == now)
        #expect(state.nextExpiry == now.addingTimeInterval(240))
        state.expire(at: now.addingTimeInterval(240))
        #expect(state.windows == [long])
        state.receive(QuotaReading(result: .failed, context: account), now: now.addingTimeInterval(899))
        #expect(state.nextExpiry == now.addingTimeInterval(900))
        state.expire(at: now.addingTimeInterval(900))
        #expect(state.status == .failed && state.windows.isEmpty)
    }

    @Test func changingOrUnknownAccountAndSignOutClearRetainedValues() throws {
        let account = try context()
        let replacement = try context()
        #expect(account != replacement)
        for reading in [QuotaReading(result: .failed, context: replacement),
                        QuotaReading(result: .failed, context: nil),
                        QuotaReading(result: .unavailable, context: account)] {
            var state = QuotaDisplayState()
            state.receive(QuotaReading(result: .live([window("7d")]), context: account), now: now)
            state.receive(reading, now: now.addingTimeInterval(1))
            #expect(state.windows.isEmpty)
            #expect(state.observedAt == nil)
        }
    }

    @Test func googleKeepsLastSuccessAcrossFailedRefreshesAndResets() throws {
        let account = try context()
        var state = QuotaDisplayState(retainLastSuccess: true)
        let short = window("5h", resetIn: 240)
        let long = window("7d", resetIn: 604800)
        state.receive(QuotaReading(result: .live([short, long]), context: account), now: now)
        #expect(state.nextExpiry == now.addingTimeInterval(240))
        state.expire(at: now.addingTimeInterval(240))
        #expect(state.status == .stale && state.nextExpiry == nil)
        for delay: Double in [241, 901, 604801] {
            let later = now.addingTimeInterval(delay)
            state.receive(QuotaReading(result: .failed, context: account), now: later)
            state.expire(at: later)
            #expect(state.status == .stale && state.windows == [short, long])
            #expect(state.observedAt == now && state.nextExpiry == nil)
        }
        let recovered = now.addingTimeInterval(604802)
        let updated = window("7d", observed: recovered)
        state.receive(QuotaReading(result: .live([updated]), context: account), now: recovered)
        #expect(state.status == .live && state.windows == [updated])
        #expect(state.observedAt == recovered)
        #expect(state.nextExpiry == recovered.addingTimeInterval(900))
    }

    @Test func googleDoesNotRetainAcrossSessionsOrAfterAuthoritativeEmpty() throws {
        let account = try context()
        let replacement = try context()
        for invalidation in [QuotaReading(result: .failed, context: replacement),
                             QuotaReading(result: .failed, context: nil),
                             QuotaReading(result: .unavailable, context: account),
                             QuotaReading(result: .live([]), context: account)] {
            var state = QuotaDisplayState(retainLastSuccess: true)
            state.receive(QuotaReading(result: .live([window("7d")]), context: account), now: now)
            state.receive(invalidation, now: now.addingTimeInterval(1))
            state.receive(QuotaReading(result: .failed, context: account), now: now.addingTimeInterval(2))
            #expect(state.windows.isEmpty && state.observedAt == nil && state.status == .failed)
        }
    }

    @Test func googleDistinguishesInvalidBucketsAndExplicitSignOutFromEmpty() {
        let invalid = Data(#"{"status":"SUCCESS","num_turns":0,"command":{"name":"usage","data":{"groups":[{"buckets":[{"id":"gemini-weekly","remaining_fraction":1.5}]}]}}}"#.utf8)
        #expect(AntigravityQuotaReader.decodedWindows(from: invalid, now: now) == nil)
        let signedOut = Data(#"{"status":"ERROR","response":"You are not logged into Antigravity."}"#.utf8)
        let timeout = Data(#"{"status":"ERROR","response":"deadline exceeded"}"#.utf8)
        #expect(AntigravityQuotaReader.isSignedOut(signedOut))
        #expect(!AntigravityQuotaReader.isSignedOut(timeout))
    }

    @Test func clearedLiveAccountCannotResurrectAnOldWindow() throws {
        let account = try context()
        var state = QuotaDisplayState()
        state.receive(QuotaReading(result: .live([window("7d")]), context: account), now: now)
        state.receive(QuotaReading(result: .live([]), context: account), now: now)
        #expect(state.status == .live && state.windows.isEmpty)
        let outdated = window("offline", observed: now.addingTimeInterval(-10))
        state.receive(QuotaReading(result: .local([outdated]), context: account), now: now.addingTimeInterval(3))
        #expect(state.status == .failed && state.windows.isEmpty)
        state.receive(QuotaReading(result: .failed, context: account), now: now)
        #expect(state.status == .failed && state.windows.isEmpty)
    }

    @Test func localCodexRecordKeepsItsSourceAndOriginalObservationTime() throws {
        let account = try context()
        var state = QuotaDisplayState()
        let earlier = now.addingTimeInterval(-600)
        let offline = window("offline", observed: earlier)
        state.receive(QuotaReading(result: .live([window("live")]), context: account), now: now)
        state.receive(QuotaReading(result: .local([offline]), context: account), now: now.addingTimeInterval(1))
        #expect(state.status == .stale && state.observedAt == now)
        state.receive(QuotaReading(result: .local([offline]), context: account), now: now.addingTimeInterval(901))
        #expect(state.status == .local && state.observedAt == earlier)
        #expect(state.nextExpiry == earlier.addingTimeInterval(86400))
        state.expire(at: earlier.addingTimeInterval(86400))
        #expect(state.windows.isEmpty)
    }

    @Test func successfulEmptyRepliesDifferFromFailures() {
        let agy = Data(#"{"status":"SUCCESS","num_turns":0,"command":{"name":"usage","data":{"groups":[]}}}"#.utf8)
        let codex = Data(#"{"result":{"rateLimits":null}}"#.utf8)
        let invalid = Data(#"{"error":{"code":401,"message":"not logged in"}}"#.utf8)
        #expect(AntigravityQuotaReader.decodedWindows(from: agy, now: now) == [])
        #expect(CodexQuotaReader.accountWindows(from: codex, now: now) == [])
        #expect(AntigravityQuotaReader.decodedWindows(from: invalid, now: now) == nil)
        #expect(CodexQuotaReader.accountWindows(from: invalid, now: now) == nil)
    }
}

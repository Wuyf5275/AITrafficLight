import Foundation
import Testing
@testable import AITrafficLightCore

struct QuotaWindowTests {
    @Test
    func quotaAlertsUseRemainingPercentAndKeepThresholdLabelsConsistent() {
        let cases: [(Double, QuotaLevel, String)] = [
            (0, .normal, "100%"), (8, .normal, "92%"), (69.6, .normal, ">30%"),
            (70.0.nextDown, .low, "30%"), (70, .low, "30%"), (70.1, .low, "30%"),
            (89.6, .low, ">10%"), (90.0.nextDown, .critical, "10%"), (90, .critical, "10%"),
            (91, .critical, "9%"), (99.9, .critical, "<1%"), (100, .critical, "0%")
        ]
        for (used, level, label) in cases {
            let window = QuotaWindow(label: "Quota", usedPercent: used, resetsAt: nil)
            #expect(window.level == level)
            #expect(window.remainingLabel == label)
        }
    }

    @Test
    func invalidReadingsStayUnknownAndCannotDisplaceAValidWindow() {
        let valid = QuotaWindow(label: "Weekly", usedPercent: 50, resetsAt: nil)
        for used in [Double.nan, .infinity, -.infinity, -1, 101] {
            let invalid = QuotaWindow(label: "Unknown", usedPercent: used, resetsAt: nil)
            #expect(invalid.level == .unknown)
            #expect(invalid.remainingLabel == "—")
            #expect(QuotaWindow.leastRemaining(in: [invalid, valid]) == valid)
            #expect(QuotaWindow.leastRemaining(in: [invalid]) == nil)
        }
    }

    @Test
    func remainingQuotaTracksUnusedPercentage() {
        for (used, remaining) in [(0.0, 100.0), (8, 92), (10, 90), (100, 0)] {
            let window = QuotaWindow(label: "Quota", usedPercent: used, resetsAt: nil)
            #expect(window.remainingPercent == remaining)
        }
        #expect(QuotaWindow.leastRemaining(in: []) == nil)
    }

    @Test
    func antigravityRetainsReportedRemainingFractions() {
        let json = """
            {"status":"SUCCESS","num_turns":0,"command":{"name":"usage","data":{"groups":[{"buckets":[
              {"id":"gemini-5h","window":"5h","remaining_fraction":0.92},
              {"id":"gemini-weekly","window":"weekly","remaining_fraction":0.90},
              {"id":"3p-weekly","window":"weekly"}
            ]}]}}}
            """
        let windows = AntigravityQuotaReader.windows(from: Data(json.utf8), now: Date())
        #expect(windows.map(\.remainingPercent) == [92, 90])
        #expect(QuotaWindow.leastRemaining(in: windows)?.label == "Gemini · 7 天")
    }

    @Test
    func antigravityMenuBarPrefersTheLowestValidGeminiWeeklyBucket() throws {
        let json = """
            {"status":"SUCCESS","num_turns":0,"command":{"name":"usage","data":{"groups":[{"buckets":[
              {"id":"gemini-5h","window":"5h","remaining_fraction":0.04},
              {"id":"3p-weekly","window":"weekly","remaining_fraction":0.10},
              {"id":"gemini-weekly","window":"weekly","remaining_fraction":0.84},
              {"id":"gemini-secondary","window":"weekly","remaining_fraction":0.60},
              {"id":"gemini-invalid","window":"weekly","remaining_fraction":-0.05}
            ]}]}}}
            """
        let windows = AntigravityQuotaReader.windows(from: Data(json.utf8), now: Date())
        let selected = try #require(QuotaWindow.menuBarWindow(in: windows, for: .antigravity))
        #expect(selected.isAntigravityGeminiWeekly)
        #expect(selected.remainingLabel == "60%")
        #expect(QuotaWindow.menuBarWindow(in: windows, for: .codex)?.remainingLabel == "4%")
    }

    @Test
    func missingOrInvalidGeminiWeeklyFallsBackToLowestRemaining() {
        let unavailable = QuotaWindow(label: "Weekly", usedPercent: .nan, resetsAt: nil,
                                      isAntigravityGeminiWeekly: true)
        let untagged = QuotaWindow(label: "Gemini · 7 天", usedPercent: 10, resetsAt: nil)
        let low = QuotaWindow(label: "Claude/GPT · 5 小时", usedPercent: 80, resetsAt: nil)
        #expect(QuotaWindow.menuBarWindow(in: [unavailable, untagged, low], for: .antigravity) == low)
        #expect(QuotaWindow.menuBarWindow(in: [unavailable], for: .antigravity) == nil)
    }

    @Test
    func codexConvertsReportedUsageToRemainingQuota() throws {
        let json = """
            {"result":{"rateLimits":{"limitId":"codex","primary":{"usedPercent":8,"windowDurationMins":300},
            "secondary":{"usedPercent":10,"windowDurationMins":10080}}}}
            """
        let windows = try #require(CodexQuotaReader.accountWindows(from: Data(json.utf8), now: Date()))
        #expect(windows.map(\.remainingPercent) == [92, 90])
        #expect(QuotaWindow.leastRemaining(in: windows)?.remainingPercent == 90)
    }
}

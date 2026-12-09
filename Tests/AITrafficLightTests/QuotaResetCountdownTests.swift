import Foundation
import Testing
@testable import AITrafficLightCore

struct QuotaResetCountdownTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func usesWholeDurationUnitsAtDayHourAndMinuteBoundaries() {
        let examples: [(TimeInterval, String)] = [
            (183_600, "2 天 3 小时后重置"), (86_400, "1 天后重置"),
            (86_399.9, "23 小时 59 分钟后重置"), (4_080, "1 小时 8 分钟后重置"),
            (3_600, "1 小时后重置"), (3_599.9, "59 分钟后重置"),
            (60, "1 分钟后重置"), (59.9, "不到 1 分钟后重置"), (0.1, "不到 1 分钟后重置")
        ]
        for (interval, label) in examples {
            #expect(QuotaResetCountdown.label(resetsAt: now.addingTimeInterval(interval), now: now) == label)
        }
    }

    @Test func distinguishesMissingAndElapsedDeadlines() {
        #expect(QuotaResetCountdown.label(resetsAt: nil, now: now) == "未提供重置时间")
        for reset in [now, now.addingTimeInterval(-60)] {
            #expect(QuotaResetCountdown.label(resetsAt: reset, now: now) == "已到重置时间")
        }
    }
}

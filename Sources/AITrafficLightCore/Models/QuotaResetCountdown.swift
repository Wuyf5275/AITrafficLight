import Foundation

public enum QuotaResetCountdown {
    public static func label(resetsAt: Date?, now: Date) -> String {
        guard let resetsAt else { return "未提供重置时间" }
        let seconds = resetsAt.timeIntervalSince(now)
        guard seconds.isFinite, seconds < Double(Int.max) else { return "未提供重置时间" }
        guard seconds > 0 else { return "已到重置时间" }
        guard seconds >= 60 else { return "不到 1 分钟后重置" }

        // Whole elapsed-duration units keep a 23 h 59 min window below one day,
        // including when the interval crosses midnight or a daylight-saving change.
        let minutes = Int(seconds / 60)
        let hours = minutes / 60
        if hours >= 24 {
            return units(hours / 24, "天", hours % 24, "小时") + "后重置"
        }
        if hours >= 1 {
            return units(hours, "小时", minutes % 60, "分钟") + "后重置"
        }
        return "\(minutes) 分钟后重置"
    }

    private static func units(_ larger: Int, _ largerUnit: String, _ smaller: Int, _ smallerUnit: String) -> String {
        let first = "\(larger) \(largerUnit)"
        return smaller == 0 ? first : "\(first) \(smaller) \(smallerUnit)"
    }
}

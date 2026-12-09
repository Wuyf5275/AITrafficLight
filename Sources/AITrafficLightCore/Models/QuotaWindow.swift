import Foundation

public enum QuotaLevel: Equatable, Sendable {
    case normal, low, critical, unknown
}

public struct QuotaWindow: Equatable, Sendable {
    private static let lowThreshold = 30.0
    private static let criticalThreshold = 10.0

    public let label: String
    public let usedPercent: Double
    public let resetsAt: Date?
    public let observedAt: Date?
    public let isAntigravityGeminiWeekly: Bool
    public var remainingPercent: Double { 100 - usedPercent }

    private var assessedPercent: Double? {
        guard (0...100).contains(usedPercent) else { return nil }
        let value = remainingPercent
        // Providers may convert a fraction to used percent before we subtract it from 100.
        for threshold in [Self.criticalThreshold, Self.lowThreshold] where abs(value - threshold) <= 2 * Double(100).ulp {
            return threshold
        }
        return value
    }

    public var level: QuotaLevel {
        guard let value = assessedPercent else { return .unknown }
        if value <= Self.criticalThreshold { return .critical }
        if value <= Self.lowThreshold { return .low }
        return .normal
    }

    public var remainingLabel: String {
        guard let value = assessedPercent else { return "—" }
        if value > 0 && value < 1 { return "<1%" }
        if value > 99 && value < 100 { return ">99%" }
        let whole = value.rounded()
        if value > whole && (whole == Self.lowThreshold || whole == Self.criticalThreshold) {
            return ">\(Int(whole))%"
        }
        return "\(Int(whole))%"
    }

    public init(label: String, usedPercent: Double, resetsAt: Date?, observedAt: Date? = nil,
                isAntigravityGeminiWeekly: Bool = false) {
        self.label = label
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
        self.observedAt = observedAt
        self.isAntigravityGeminiWeekly = isAntigravityGeminiWeekly
    }

    public static func mostUsed(in windows: [Self]) -> Self? {
        windows.lazy.filter { (0...100).contains($0.usedPercent) }.max { $0.usedPercent < $1.usedPercent }
    }

    public static func leastRemaining(in windows: [Self]) -> Self? {
        mostUsed(in: windows)
    }

    public static func menuBarWindow(in windows: [Self], for app: AIApp) -> Self? {
        if app == .antigravity, let weekly = leastRemaining(in: windows.filter(\.isAntigravityGeminiWeekly)) {
            return weekly
        }
        return leastRemaining(in: windows)
    }
}

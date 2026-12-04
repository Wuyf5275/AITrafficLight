import Foundation

public struct PersistedState: Codable, Equatable, Sendable {
    struct TimedOutWaitReceipt: Codable, Equatable, Sendable {
        let requestStamp: TimeInterval
        let readAt: TimeInterval
    }

    public var baselineTimestamp: TimeInterval
    public var acknowledgedCompletedStamps: [String: TimeInterval]
    public var dismissedRedStamps: [String: TimeInterval]
    var timedOutWaitReceipts: [String: TimedOutWaitReceipt]?

    public init(
        baselineTimestamp: TimeInterval = Date().timeIntervalSince1970,
        acknowledgedCompletedStamps: [String: TimeInterval] = [:],
        dismissedRedStamps: [String: TimeInterval] = [:]
    ) {
        self.baselineTimestamp = baselineTimestamp
        self.acknowledgedCompletedStamps = acknowledgedCompletedStamps
        self.dismissedRedStamps = dismissedRedStamps
    }
}

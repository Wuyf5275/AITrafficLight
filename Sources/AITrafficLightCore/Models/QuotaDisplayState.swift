import Foundation

/// File metadata only. A login change or credential rotation invalidates the previous reading.
public struct QuotaAccountContext: Equatable, Sendable {
    private struct Stamp: Equatable, Sendable {
        let inode: UInt64
        let size: UInt64
        let date: Date
    }
    private let stamps: [Stamp?]
    let changedAt: Date

    init?(files: [URL]) {
        stamps = files.map { url in
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let date = attributes[.modificationDate] as? Date else { return nil }
            return Stamp(inode: (attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0,
                         size: (attributes[.size] as? NSNumber)?.uint64Value ?? 0, date: date)
        }
        guard let lastChange = stamps.compactMap({ $0?.date }).max() else { return nil }
        changedAt = lastChange
    }
}

public struct QuotaReading: Sendable {
    enum Result: Sendable {
        case live([QuotaWindow]), local([QuotaWindow]), failed, unavailable
    }
    let result: Result
    let context: QuotaAccountContext?
}

public struct QuotaDisplayState: Equatable, Sendable {
    public enum Status: Equatable, Sendable { case pending, live, local, stale, failed, unavailable }
    public private(set) var windows: [QuotaWindow] = []
    public private(set) var status = Status.pending
    public private(set) var observedAt: Date?
    private var context: QuotaAccountContext?
    private var localRecordCutoff: Date?
    private let retainLastSuccess: Bool
    private static let retention: TimeInterval = 15 * 60
    private static let localLifetime: TimeInterval = 24 * 3600

    public init(retainLastSuccess: Bool = false) {
        self.retainLastSuccess = retainLastSuccess
    }

    public mutating func receive(_ reading: QuotaReading, now: Date) {
        let previousIsUsable = context != nil && context == reading.context && !windows.isEmpty
            && (retainLastSuccess || now.timeIntervalSince(observedAt ?? .distantPast) < Self.retention)
        if context != reading.context { localRecordCutoff = nil }
        context = reading.context
        switch reading.result {
        case .live(let values):
            localRecordCutoff = values.isEmpty ? now : nil
            windows = values
            observedAt = values.compactMap(\.observedAt).max() ?? now
            status = .live
        case .unavailable:
            localRecordCutoff = now
            clear(as: .unavailable)
        case .failed:
            if previousIsUsable { status = .stale } else { clear(as: .failed) }
        case .local(let values):
            let date = values.compactMap(\.observedAt).max()
            // An older rollout must not undo an authoritative empty reply or sign-out.
            if let localRecordCutoff, (date ?? .distantPast) <= localRecordCutoff {
                clear(as: .failed)
            } else if status != .local && previousIsUsable && (observedAt ?? .distantPast) >= (date ?? .distantPast) {
                status = .stale
            } else {
                windows = values
                observedAt = date
                status = .local
            }
        }
        expire(at: now)
    }

    public var nextExpiry: Date? {
        guard !windows.isEmpty else { return nil }
        if retainLastSuccess && status == .stale { return nil }
        var dates = windows.compactMap(\.resetsAt)
        if let observedAt {
            dates.append(observedAt.addingTimeInterval(status == .local ? Self.localLifetime : Self.retention))
        }
        return dates.min()
    }

    public mutating func expire(at now: Date) {
        guard !windows.isEmpty else { return }
        if retainLastSuccess && status != .local {
            // A missed refresh or a passed reset makes this a historical reading.
            // Keep the original windows and timestamp until this account answers again.
            if let deadline = nextExpiry, deadline <= now { status = .stale }
            return
        }
        let lifetime = status == .local ? Self.localLifetime : Self.retention
        windows.removeAll { ($0.resetsAt ?? .distantFuture) <= now }
        if windows.isEmpty || (observedAt?.addingTimeInterval(lifetime) ?? .distantPast) <= now {
            clear(as: .failed)
        }
    }

    private mutating func clear(as status: Status) {
        windows = []
        observedAt = nil
        self.status = status
    }
}

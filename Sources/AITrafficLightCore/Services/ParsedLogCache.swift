import Darwin
import Foundation

/// Include inode and change time: a replacement file may preserve both length and modification date.
struct LogFileRevision: Hashable, Sendable {
    let device: dev_t
    let inode: ino_t
    let size: UInt64
    private let modifiedSeconds: Int
    private let modifiedNanos: Int
    private let changedSeconds: Int
    private let changedNanos: Int

    var mtime: TimeInterval { Double(modifiedSeconds) + Double(modifiedNanos) / 1_000_000_000 }

    init?(path: String) {
        var info = stat()
        guard stat(path, &info) == 0, info.st_size >= 0 else { return nil }
        device = info.st_dev
        inode = info.st_ino
        size = UInt64(info.st_size)
        modifiedSeconds = info.st_mtimespec.tv_sec
        modifiedNanos = info.st_mtimespec.tv_nsec
        changedSeconds = info.st_ctimespec.tv_sec
        changedNanos = info.st_ctimespec.tv_nsec
    }
}

/// NSCache is thread-safe and can discard old sessions under memory pressure.
final class ParsedLogCache<Value: Sendable>: @unchecked Sendable {
    private final class Entry {
        let revision: LogFileRevision
        let value: Value
        init(_ revision: LogFileRevision, _ value: Value) {
            self.revision = revision
            self.value = value
        }
    }

    private let entries = NSCache<NSString, Entry>()

    init(limit: Int) { entries.countLimit = limit }

    func read(_ path: String, load: (LogFileRevision) -> Value?) -> Value? {
        guard let revision = LogFileRevision(path: path) else { return nil }
        let key = path as NSString
        if let entry = entries.object(forKey: key), entry.revision == revision { return entry.value }
        guard let value = load(revision) else { return nil }
        if LogFileRevision(path: path) == revision {
            entries.setObject(Entry(revision, value), forKey: key)
        }
        return value
    }
}

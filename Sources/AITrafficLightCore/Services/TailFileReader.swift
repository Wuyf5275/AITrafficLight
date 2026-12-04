import Foundation

public final class TailFileReader: @unchecked Sendable {
    private struct CacheKey: Hashable {
        let path: String
        let mtime: TimeInterval
        let size: UInt64
        let maxBytes: UInt64
    }

    private let lock = NSLock()
    private var cache: [CacheKey: [String]] = [:]
    private let maxCachedFiles = 200

    public init() {}

    public func readTailLines(atPath path: String, maxBytes: UInt64 = 65_536) -> (lines: [String], mtime: TimeInterval?) {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path) else {
            return ([], nil)
        }
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        return readTailLines(atPath: path, mtime: mtime, size: size, maxBytes: maxBytes)
    }

    /// Expands backward (`initialBytes` -> 4x -> ... -> `maxBytes`) only when none of `matchAnyOf`
    /// markers appear in the current chunk, ensuring lifecycle markers in multi-MB rollouts are found.
    public func readTailLinesUntilMatch(
        atPath path: String,
        initialBytes: UInt64 = 65_536,
        maxBytes: UInt64 = 16_777_216,
        matchAnyOf markers: [String]
    ) -> (lines: [String], mtime: TimeInterval?) {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path) else {
            return ([], nil)
        }
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0

        var window = initialBytes
        while true {
            let cappedWindow = min(window, maxBytes)
            let result = readTailLines(atPath: path, mtime: mtime, size: size, maxBytes: cappedWindow)
            if size <= cappedWindow || cappedWindow >= maxBytes || markers.isEmpty {
                return result
            }
            let matched = result.lines.contains { line in
                markers.contains { marker in line.contains(marker) }
            }
            if matched {
                return result
            }
            window = cappedWindow * 4
        }
    }

    private func readTailLines(atPath path: String, mtime: TimeInterval, size: UInt64, maxBytes: UInt64) -> (lines: [String], mtime: TimeInterval?) {
        let effectiveMaxBytes = min(maxBytes, max(size, 1))
        let key = CacheKey(path: path, mtime: mtime, size: size, maxBytes: effectiveMaxBytes)

        lock.lock()
        if let cached = cache[key] {
            lock.unlock()
            return (cached, mtime)
        }
        lock.unlock()

        guard let handle = FileHandle(forReadingAtPath: path) else {
            return ([], mtime)
        }
        defer { try? handle.close() }

        let offset: UInt64 = size > maxBytes ? (size - maxBytes) : 0
        if offset > 0 {
            do {
                try handle.seek(toOffset: offset)
            } catch {
                return ([], mtime)
            }
        }

        let data: Data
        do {
            data = try handle.readToEnd() ?? Data()
        } catch {
            return ([], mtime)
        }

        guard let rawText = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            return ([], mtime)
        }

        var lines = rawText.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        if offset > 0, !lines.isEmpty {
            // Drop potentially truncated partial first line after mid-file seek
            lines.removeFirst()
        }

        lock.lock()
        if cache.count >= maxCachedFiles {
            cache.removeAll(keepingCapacity: true)
        }
        cache[key] = lines
        lock.unlock()

        return (lines, mtime)
    }

    /// Reads the first few KB of a file for title/metadata fallback if needed.
    public func readHeadLines(atPath path: String, maxBytes: Int = 16_384) -> [String] {
        guard let handle = FileHandle(forReadingAtPath: path) else {
            return []
        }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: maxBytes)) ?? Data()
        guard let rawText = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            return []
        }
        var lines = rawText.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        if data.count == maxBytes, !lines.isEmpty {
            lines.removeLast()
        }
        return lines
    }
}

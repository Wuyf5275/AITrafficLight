import Foundation

public final class TailFileReader: @unchecked Sendable {
    private struct CacheKey: Hashable {
        let path: String
        let mtime: TimeInterval
        let size: UInt64
        let maxBytes: UInt64
        let isHead: Bool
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
        let key = CacheKey(path: path, mtime: mtime, size: size, maxBytes: effectiveMaxBytes, isHead: false)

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

        // Drop potentially truncated partial first line BEFORE UTF-8 decoding so a mid-multibyte-character
        // seek offset never corrupts valid UTF-8 characters in the rest of the chunk.
        let slice: Data
        if offset > 0 {
            if let firstNL = data.firstIndex(of: 0x0A) {
                let nextIdx = data.index(after: firstNL)
                slice = nextIdx < data.endIndex ? data[nextIdx...] : Data()
            } else {
                slice = Data()
            }
        } else {
            slice = data
        }

        let rawText = String(decoding: slice, as: UTF8.self)
        let lines = rawText.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)

        lock.lock()
        if cache.count >= maxCachedFiles {
            cache.removeAll(keepingCapacity: true)
        }
        cache[key] = lines
        lock.unlock()

        return (lines, mtime)
    }

    /// Reads the first few KB of a file for title/metadata fallback if needed (cached by path/mtime/size).
    public func readHeadLines(atPath path: String, maxBytes: Int = 16_384) -> [String] {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path) else {
            return []
        }
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        let cap = UInt64(max(1, maxBytes))
        let key = CacheKey(path: path, mtime: mtime, size: size, maxBytes: min(cap, max(size, 1)), isHead: true)

        lock.lock()
        if let cached = cache[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        guard let handle = FileHandle(forReadingAtPath: path) else {
            return []
        }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: maxBytes)) ?? Data()

        // Drop potentially truncated trailing line BEFORE UTF-8 decoding so a mid-character boundary
        // at byte `maxBytes` never turns earlier Chinese titles into mojibake.
        let slice: Data
        if data.count == maxBytes, size > cap {
            if let lastNL = data.lastIndex(of: 0x0A) {
                slice = data[..<lastNL]
            } else {
                slice = data
            }
        } else {
            slice = data
        }

        let rawText = String(decoding: slice, as: UTF8.self)
        let lines = rawText.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)

        lock.lock()
        if cache.count >= maxCachedFiles {
            cache.removeAll(keepingCapacity: true)
        }
        cache[key] = lines
        lock.unlock()

        return lines
    }
}

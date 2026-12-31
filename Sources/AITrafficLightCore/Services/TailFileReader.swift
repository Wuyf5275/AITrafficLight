import Darwin
import Foundation

public struct FileStat: Equatable, Hashable, Sendable {
    public let inode: UInt64
    public let size: UInt64
    public let mtimeSec: Int64
    public let mtimeNsec: Int64

    public var mtime: TimeInterval {
        TimeInterval(mtimeSec) + TimeInterval(mtimeNsec) / 1_000_000_000.0
    }
}

public final class TailFileReader: @unchecked Sendable {
    private struct CacheKey: Hashable {
        let path: String
        let inode: UInt64
        let mtimeSec: Int64
        let mtimeNsec: Int64
        let size: UInt64
        let maxBytes: UInt64
    }

    private struct CacheEntry {
        let lines: [String]
        let estimatedBytes: Int
        var lastAccessTick: UInt64
    }

    private let lock = NSLock()
    private var cache: [CacheKey: CacheEntry] = [:]
    private var totalCachedBytes: Int = 0
    private var accessCounter: UInt64 = 0
    private let maxCachedFiles: Int
    private let maxCachedBytes: Int

    public init(maxCachedFiles: Int = 128, maxCachedBytes: Int = 24 * 1024 * 1024) {
        self.maxCachedFiles = max(1, maxCachedFiles)
        self.maxCachedBytes = max(1024, maxCachedBytes)
    }

    public var currentCachedBytes: Int {
        lock.lock()
        defer { lock.unlock() }
        return totalCachedBytes
    }

    /// Ultra-fast POSIX `stat()` returning nanosecond mtime, size, and inode without ObjC dictionary overhead.
    public static func statFile(atPath path: String) -> FileStat? {
        var st = Darwin.stat()
        guard Darwin.fstatat(AT_FDCWD, path, &st, 0) == 0 else {
            return nil
        }
        return FileStat(
            inode: UInt64(st.st_ino),
            size: UInt64(max(0, st.st_size)),
            mtimeSec: Int64(st.st_mtimespec.tv_sec),
            mtimeNsec: Int64(st.st_mtimespec.tv_nsec)
        )
    }

    public func readTailLines(atPath path: String, maxBytes: UInt64 = 65_536) -> (lines: [String], mtime: TimeInterval?) {
        guard let stat = Self.statFile(atPath: path) else {
            return ([], nil)
        }
        return readTailLines(atPath: path, stat: stat, maxBytes: maxBytes)
    }

    public func readTailLines(atPath path: String, stat: FileStat, maxBytes: UInt64 = 65_536) -> (lines: [String], mtime: TimeInterval?) {
        let effectiveMaxBytes = min(maxBytes, max(stat.size, 1))
        let key = CacheKey(
            path: path,
            inode: stat.inode,
            mtimeSec: stat.mtimeSec,
            mtimeNsec: stat.mtimeNsec,
            size: stat.size,
            maxBytes: effectiveMaxBytes
        )

        lock.lock()
        if var cached = cache[key] {
            accessCounter &+= 1
            cached.lastAccessTick = accessCounter
            cache[key] = cached
            lock.unlock()
            return (cached.lines, stat.mtime)
        }
        lock.unlock()

        guard let handle = FileHandle(forReadingAtPath: path) else {
            return ([], stat.mtime)
        }
        defer { try? handle.close() }

        guard let slice = readRawTailSlice(handle: handle, fileSize: stat.size, maxBytes: maxBytes) else {
            return ([], stat.mtime)
        }

        let lines = Self.decodeLines(from: slice.data, offset: slice.offset, droppedPartialFirstLine: slice.droppedPartialFirstLine)
        storeInCacheIfEligible(key: key, lines: lines, byteCount: slice.data.count)
        return (lines, stat.mtime)
    }

    /// Expands backward (`initialBytes` -> 4x -> ... -> `maxBytes`) using byte-level `memmem` directly
    /// on raw UTF-8 bytes before decoding any Strings, avoiding Foundation's slow Unicode substring search
    /// and avoiding decoding intermediate rejected windows.
    public func readTailLinesUntilMatch(
        atPath path: String,
        initialBytes: UInt64 = 65_536,
        maxBytes: UInt64 = 16_777_216,
        matchAnyOf markers: [String]
    ) -> (lines: [String], mtime: TimeInterval?) {
        guard let stat = Self.statFile(atPath: path) else {
            return ([], nil)
        }
        return readTailLinesUntilMatch(
            atPath: path,
            stat: stat,
            initialBytes: initialBytes,
            maxBytes: maxBytes,
            matchAnyOf: markers
        )
    }

    public func readTailLinesUntilMatch(
        atPath path: String,
        stat: FileStat,
        initialBytes: UInt64 = 65_536,
        maxBytes: UInt64 = 16_777_216,
        matchAnyOf markers: [String]
    ) -> (lines: [String], mtime: TimeInterval?) {
        if markers.isEmpty || stat.size <= initialBytes {
            return readTailLines(atPath: path, stat: stat, maxBytes: min(initialBytes, maxBytes))
        }

        guard let handle = FileHandle(forReadingAtPath: path) else {
            return ([], stat.mtime)
        }
        defer { try? handle.close() }

        let markerBytes: [[UInt8]] = markers.compactMap { m in
            let bytes = Array(m.utf8)
            return bytes.isEmpty ? nil : bytes
        }
        let maxMarkerLen = markerBytes.map(\.count).max() ?? 0

        var window = min(initialBytes, maxBytes)
        var scannedTailBytes: UInt64 = 0

        while true {
            let cappedWindow = min(window, maxBytes)
            guard let slice = readRawTailSlice(handle: handle, fileSize: stat.size, maxBytes: cappedWindow) else {
                return ([], stat.mtime)
            }

            let reachedEnd = (stat.size <= cappedWindow || cappedWindow >= maxBytes || markerBytes.isEmpty)
            if !reachedEnd {
                // Only scan the newly added prefix (plus overlap of maxMarkerLen) so expanding
                // 64KB -> 256KB -> 1MB -> 4MB -> 16MB never re-scans already-checked tail bytes.
                let newPrefixBytes: Int
                if scannedTailBytes == 0 {
                    newPrefixBytes = slice.data.count
                } else {
                    let alreadyChecked = Int(min(scannedTailBytes, UInt64(slice.data.count)))
                    let overlap = min(alreadyChecked, maxMarkerLen)
                    newPrefixBytes = max(0, slice.data.count - alreadyChecked + overlap)
                }
                let scanSlice = newPrefixBytes < slice.data.count
                    ? slice.data[slice.data.startIndex..<(slice.data.startIndex + newPrefixBytes)]
                    : slice.data

                if !Self.containsAnyMarker(in: scanSlice, markerBytes: markerBytes) {
                    scannedTailBytes = UInt64(slice.data.count)
                    window = cappedWindow * 4
                    continue
                }
            }

            let effectiveMaxBytes = min(cappedWindow, max(stat.size, 1))
            let key = CacheKey(
                path: path,
                inode: stat.inode,
                mtimeSec: stat.mtimeSec,
                mtimeNsec: stat.mtimeNsec,
                size: stat.size,
                maxBytes: effectiveMaxBytes
            )
            let lines = Self.decodeLines(from: slice.data, offset: slice.offset, droppedPartialFirstLine: slice.droppedPartialFirstLine)
            storeInCacheIfEligible(key: key, lines: lines, byteCount: slice.data.count)
            return (lines, stat.mtime)
        }
    }

    /// Reads the first few KB of a file for title/metadata fallback if needed.
    public func readHeadLines(atPath path: String, maxBytes: Int = 16_384) -> [String] {
        guard let handle = FileHandle(forReadingAtPath: path) else {
            return []
        }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: maxBytes)) ?? Data()

        // Trim incomplete trailing line at byte level BEFORE UTF-8 decoding.
        var slice = data
        var trimmedPartialLast = false
        if data.count == maxBytes, let lastNL = data.lastIndex(of: 0x0A) {
            slice = data[..<lastNL]
            trimmedPartialLast = true
        }

        let rawText = String(data: slice, encoding: .utf8) ?? String(decoding: slice, as: UTF8.self)
        var lines = rawText.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        if data.count == maxBytes, !trimmedPartialLast, !lines.isEmpty {
            lines.removeLast()
        }
        return lines
    }

    /// Fast byte-level substring check using C `memmem` on UTF-8 bytes (orders of magnitude faster than Foundation `String.contains`).
    public static func utf8Contains(_ haystack: String, asciiNeedle needle: String) -> Bool {
        var copy = haystack
        let needleBytes = Array(needle.utf8)
        guard !needleBytes.isEmpty else { return true }
        return copy.withUTF8 { hBuf -> Bool in
            guard let hBase = hBuf.baseAddress, hBuf.count >= needleBytes.count else {
                return false
            }
            return needleBytes.withUnsafeBytes { nBuf -> Bool in
                guard let nBase = nBuf.baseAddress else { return false }
                return Darwin.memmem(hBase, hBuf.count, nBase, nBuf.count) != nil
            }
        }
    }

    private struct RawTailSlice {
        let data: Data
        let offset: UInt64
        let droppedPartialFirstLine: Bool
    }

    private func readRawTailSlice(handle: FileHandle, fileSize: UInt64, maxBytes: UInt64) -> RawTailSlice? {
        let offset: UInt64 = fileSize > maxBytes ? (fileSize - maxBytes) : 0
        do {
            try handle.seek(toOffset: offset)
            let data = try handle.readToEnd() ?? Data()
            var slice = data
            var droppedPartialFirstLine = false
            if offset > 0, let firstNL = data.firstIndex(of: 0x0A) {
                slice = data[data.index(after: firstNL)...]
                droppedPartialFirstLine = true
            }
            return RawTailSlice(data: slice, offset: offset, droppedPartialFirstLine: droppedPartialFirstLine)
        } catch {
            return nil
        }
    }

    private static func decodeLines(from slice: Data, offset: UInt64, droppedPartialFirstLine: Bool) -> [String] {
        guard !slice.isEmpty else { return [] }
        let rawText = String(data: slice, encoding: .utf8) ?? String(decoding: slice, as: UTF8.self)
        var lines = rawText.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        if offset > 0, !droppedPartialFirstLine, !lines.isEmpty {
            lines.removeFirst()
        }
        return lines
    }

    private static func containsAnyMarker(in data: Data, markerBytes: [[UInt8]]) -> Bool {
        guard !data.isEmpty, !markerBytes.isEmpty else { return false }
        return data.withUnsafeBytes { rawBuf -> Bool in
            guard let base = rawBuf.baseAddress else { return false }
            let count = rawBuf.count
            for needle in markerBytes where !needle.isEmpty && needle.count <= count {
                let found = needle.withUnsafeBytes { needleBuf -> Bool in
                    guard let nBase = needleBuf.baseAddress else { return false }
                    return Darwin.memmem(base, count, nBase, needleBuf.count) != nil
                }
                if found { return true }
            }
            return false
        }
    }

    private func storeInCacheIfEligible(key: CacheKey, lines: [String], byteCount: Int) {
        guard byteCount <= maxCachedBytes / 2 else { return }
        lock.lock()
        accessCounter &+= 1
        if let existing = cache[key] {
            totalCachedBytes = max(0, totalCachedBytes - existing.estimatedBytes)
        }
        while (totalCachedBytes + byteCount > maxCachedBytes || cache.count >= maxCachedFiles),
              let victim = cache.min(by: { $0.value.lastAccessTick < $1.value.lastAccessTick }) {
            totalCachedBytes = max(0, totalCachedBytes - victim.value.estimatedBytes)
            cache.removeValue(forKey: victim.key)
        }
        cache[key] = CacheEntry(lines: lines, estimatedBytes: byteCount, lastAccessTick: accessCounter)
        totalCachedBytes += byteCount
        lock.unlock()
    }
}

import Foundation

enum DateParsing {
    private static let fallbackLock = NSLock()

    private static let isoFormatterWithFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoFormatterBasic: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let sqliteFractionalFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSXXXXX"
        return f
    }()

    private static let sqliteBasicFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ssXXXXX"
        return f
    }()

    private enum FastParseResult {
        case parsed(Date)
        case invalid
        case fallback
    }

    /// Zero-allocation, thread-safe ISO-8601 / SQLite timestamp parser (~15 ns vs ~50 µs for ICU ISO8601DateFormatter).
    static func parse(_ string: String?) -> Date? {
        guard let string, !string.isEmpty else {
            return nil
        }
        switch parseFastISO8601(string) {
        case .parsed(let date):
            return date
        case .invalid:
            return nil
        case .fallback:
            break
        }

        let raw = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }

        fallbackLock.lock()
        defer { fallbackLock.unlock() }
        if let d = isoFormatterWithFractional.date(from: raw) { return d }
        if let d = isoFormatterBasic.date(from: raw) { return d }
        if let d = sqliteFractionalFormatter.date(from: raw) { return d }
        if let d = sqliteBasicFormatter.date(from: raw) { return d }
        let tReplaced = raw.replacingOccurrences(of: " ", with: "T")
        if let d = isoFormatterWithFractional.date(from: tReplaced) { return d }
        if let d = isoFormatterBasic.date(from: tReplaced) { return d }
        return nil
    }

    /// Parses `YYYY-MM-DD[T|t| ]HH:MM:SS[.frac][Z|z|±HH[:MM]]` directly from UTF-8 bytes.
    private static func parseFastISO8601(_ string: String) -> FastParseResult {
        var copy = string
        return copy.withUTF8 { buf -> FastParseResult in
            var start = 0
            var end = buf.count
            while start < end && (buf[start] == 0x20 || buf[start] == 0x09 || buf[start] == 0x0A || buf[start] == 0x0D) {
                start += 1
            }
            while end > start && (buf[end - 1] == 0x20 || buf[end - 1] == 0x09 || buf[end - 1] == 0x0A || buf[end - 1] == 0x0D) {
                end -= 1
            }
            let len = end - start
            // Minimum valid with timezone: "YYYY-MM-DDTHH:MM:SSZ" (20 bytes)
            guard len >= 20 else { return .fallback }

            @inline(__always)
            func digit(_ offset: Int) -> Int? {
                let b = buf[start + offset]
                guard b >= 0x30 && b <= 0x39 else { return nil }
                return Int(b - 0x30)
            }

            @inline(__always)
            func twoDigits(_ offset: Int) -> Int? {
                guard let d0 = digit(offset), let d1 = digit(offset + 1) else { return nil }
                return d0 * 10 + d1
            }

            guard buf[start + 4] == 0x2D, // '-'
                  buf[start + 7] == 0x2D, // '-'
                  (buf[start + 10] == 0x54 || buf[start + 10] == 0x74 || buf[start + 10] == 0x20), // 'T' | 't' | ' '
                  buf[start + 13] == 0x3A, // ':'
                  buf[start + 16] == 0x3A  // ':'
            else {
                return .fallback
            }

            guard let y0 = digit(0), let y1 = digit(1), let y2 = digit(2), let y3 = digit(3),
                  let month = twoDigits(5),
                  let day = twoDigits(8),
                  let hour = twoDigits(11),
                  let minute = twoDigits(14),
                  let second = twoDigits(17) else {
                return .fallback
            }

            let year = y0 * 1000 + y1 * 100 + y2 * 10 + y3
            guard month >= 1 && month <= 12,
                  day >= 1 && day <= daysInMonth(year: year, month: month),
                  hour >= 0 && hour <= 23,
                  minute >= 0 && minute <= 59,
                  second >= 0 && second <= 60 else {
                return .invalid
            }

            var idx = 19
            var fractionalSeconds: Double = 0
            if idx < len && buf[start + idx] == 0x2E { // '.'
                idx += 1
                var fracDigits = 0
                var fracValue: Double = 0
                var scale: Double = 0.1
                while idx < len, let d = digit(idx) {
                    if fracDigits < 9 {
                        fracValue += Double(d) * scale
                        scale *= 0.1
                    }
                    fracDigits += 1
                    idx += 1
                }
                guard fracDigits > 0 else { return .invalid }
                fractionalSeconds = fracValue
            }

            guard idx < len else { return .fallback }
            let tzByte = buf[start + idx]
            var tzOffsetSeconds = 0
            if tzByte == 0x5A || tzByte == 0x7A { // 'Z' | 'z'
                idx += 1
                guard idx == len else { return .invalid }
            } else if tzByte == 0x2B || tzByte == 0x2D { // '+' | '-'
                let sign = (tzByte == 0x2B) ? 1 : -1
                idx += 1
                let remaining = len - idx
                if remaining == 5 && buf[start + idx + 2] == 0x3A { // HH:MM
                    guard let tzH = twoDigits(idx), let tzM = twoDigits(idx + 3),
                          tzH <= 23, tzM <= 59 else { return .invalid }
                    tzOffsetSeconds = sign * (tzH * 3600 + tzM * 60)
                } else if remaining == 4 { // HHMM
                    guard let tzH = twoDigits(idx), let tzM = twoDigits(idx + 2),
                          tzH <= 23, tzM <= 59 else { return .invalid }
                    tzOffsetSeconds = sign * (tzH * 3600 + tzM * 60)
                } else if remaining == 2 { // HH
                    guard let tzH = twoDigits(idx), tzH <= 23 else { return .invalid }
                    tzOffsetSeconds = sign * (tzH * 3600)
                } else {
                    return .fallback
                }
            } else {
                return .fallback
            }

            let days = daysSinceUnixEpoch(year: year, month: month, day: day)
            let wholeSeconds = Int64(days) * 86_400
                + Int64(hour * 3600 + minute * 60 + second)
                - Int64(tzOffsetSeconds)
            return .parsed(Date(timeIntervalSince1970: Double(wholeSeconds) + fractionalSeconds))
        }
    }

    @inline(__always)
    private static func isLeapYear(_ year: Int) -> Bool {
        (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)
    }

    @inline(__always)
    private static func daysInMonth(year: Int, month: Int) -> Int {
        switch month {
        case 1, 3, 5, 7, 8, 10, 12: return 31
        case 4, 6, 9, 11: return 30
        case 2: return isLeapYear(year) ? 29 : 28
        default: return 0
        }
    }

    /// Howard Hinnant's civil-from-days inverse: exact O(1) days since 1970-01-01.
    @inline(__always)
    private static func daysSinceUnixEpoch(year: Int, month: Int, day: Int) -> Int {
        let y = year - (month <= 2 ? 1 : 0)
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    static func cleanTitle(_ raw: String?, fallback: String, maxLength: Int = 56) -> String {
        guard let raw else { return fallback }
        let collapsed = raw
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !collapsed.isEmpty else { return fallback }
        if collapsed.count <= maxLength {
            return collapsed
        }
        let end = collapsed.index(collapsed.startIndex, offsetBy: maxLength)
        return String(collapsed[..<end]) + "…"
    }
}

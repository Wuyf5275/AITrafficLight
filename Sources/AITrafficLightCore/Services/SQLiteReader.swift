import Foundation
import SQLite3

public enum SQLiteValue: Sendable, Equatable {
    case text(String)
    case integer(Int64)
    case double(Double)
    case null

    public var stringValue: String? {
        switch self {
        case .text(let value): return value
        case .integer(let value): return String(value)
        case .double(let value): return String(value)
        case .null: return nil
        }
    }

    public var int64Value: Int64? {
        switch self {
        case .integer(let value): return value
        case .double(let value): return Int64(value)
        case .text(let value): return Int64(value)
        case .null: return nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case .double(let value): return value
        case .integer(let value): return Double(value)
        case .text(let value): return Double(value)
        case .null: return nil
        }
    }
}

public final class SQLiteReader: @unchecked Sendable {
    public init() {}

    /// Opens a SQLite database in strict read-only mode and returns rows keyed by column name.
    /// Returns an empty array if the database does not exist or cannot be queried.
    public func query(databasePath: String, sql: String) -> [[String: SQLiteValue]] {
        guard FileManager.default.fileExists(atPath: databasePath) else {
            return []
        }

        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(databasePath, &db, flags, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return []
        }
        defer { sqlite3_close(db) }

        sqlite3_busy_timeout(db, 1000)
        _ = sqlite3_exec(db, "PRAGMA query_only = ON;", nil, nil, nil)

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return []
        }
        defer { sqlite3_finalize(stmt) }

        let columnCount = sqlite3_column_count(stmt)
        let columnNames: [String] = (0..<columnCount).map { idx in
            if let cName = sqlite3_column_name(stmt, idx) {
                return String(cString: cName)
            }
            return "col_\(idx)"
        }

        var rows: [[String: SQLiteValue]] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW {
                var row: [String: SQLiteValue] = [:]
                row.reserveCapacity(Int(columnCount))
                for idx in 0..<columnCount {
                    let name = columnNames[Int(idx)]
                    switch sqlite3_column_type(stmt, idx) {
                    case SQLITE_TEXT:
                        if let ptr = sqlite3_column_text(stmt, idx) {
                            row[name] = .text(String(cString: ptr))
                        } else {
                            row[name] = .null
                        }
                    case SQLITE_INTEGER:
                        row[name] = .integer(sqlite3_column_int64(stmt, idx))
                    case SQLITE_FLOAT:
                        row[name] = .double(sqlite3_column_double(stmt, idx))
                    default:
                        row[name] = .null
                    }
                }
                rows.append(row)
            } else {
                break
            }
        }
        return rows
    }
}

import Foundation
import SQLite3

/// 极薄的 SQLite 封装。只在 Store 的串行队列里使用。
final class Database {
    struct Failure: Error, CustomStringConvertible { let description: String }

    struct Row {
        fileprivate let stmt: OpaquePointer
        func int(_ i: Int32) -> Int { Int(sqlite3_column_int64(stmt, i)) }
        func int64(_ i: Int32) -> Int64 { sqlite3_column_int64(stmt, i) }
        func double(_ i: Int32) -> Double { sqlite3_column_double(stmt, i) }
        func text(_ i: Int32) -> String? { sqlite3_column_text(stmt, i).map { String(cString: $0) } }
        func data(_ i: Int32) -> Data? {
            guard sqlite3_column_type(stmt, i) != SQLITE_NULL else { return nil }
            guard let p = sqlite3_column_blob(stmt, i) else { return Data() }
            return Data(bytes: p, count: Int(sqlite3_column_bytes(stmt, i)))
        }
    }

    private var handle: OpaquePointer?
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(path: String) throws {
        guard sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            let message = lastError
            sqlite3_close_v2(handle)
            handle = nil      // deinit 不要再关一次
            throw Failure(description: "open: \(message)")
        }
        sqlite3_busy_timeout(handle, 2000)
    }

    deinit { sqlite3_close_v2(handle) }

    var lastError: String { handle.map { String(cString: sqlite3_errmsg($0)) } ?? "no handle" }
    var lastInsertID: Int64 { sqlite3_last_insert_rowid(handle) }
    var changes: Int { Int(sqlite3_changes(handle)) }

    func exec(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw Failure(description: lastError) }
    }

    func run(_ sql: String, _ args: [Any?] = []) throws {
        let stmt = try prepare(sql, args)
        defer { sqlite3_finalize(stmt) }
        var rc = sqlite3_step(stmt)
        while rc == SQLITE_ROW { rc = sqlite3_step(stmt) }
        guard rc == SQLITE_DONE else { throw Failure(description: lastError) }
    }

    func query<T>(_ sql: String, _ args: [Any?] = [], _ map: (Row) -> T) throws -> [T] {
        let stmt = try prepare(sql, args)
        defer { sqlite3_finalize(stmt) }
        var out: [T] = []
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW: out.append(map(Row(stmt: stmt)))
            case SQLITE_DONE: return out
            default: throw Failure(description: lastError)
            }
        }
    }

    func transaction(_ body: () throws -> Void) throws {
        try exec("BEGIN IMMEDIATE")
        do { try body(); try exec("COMMIT") } catch { try? exec("ROLLBACK"); throw error }
    }

    func releaseMemory() { sqlite3_db_release_memory(handle) }

    private func prepare(_ sql: String, _ args: [Any?]) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw Failure(description: lastError) }
        for (offset, arg) in args.enumerated() {
            let i = Int32(offset + 1)
            switch arg {
            case nil: sqlite3_bind_null(stmt, i)
            case let v as Int: sqlite3_bind_int64(stmt, i, Int64(v))
            case let v as Int64: sqlite3_bind_int64(stmt, i, v)
            case let v as Bool: sqlite3_bind_int64(stmt, i, v ? 1 : 0)
            case let v as Double: sqlite3_bind_double(stmt, i, v)
            case let v as String: sqlite3_bind_text(stmt, i, v, -1, Self.transient)
            case let v as Data:
                _ = v.withUnsafeBytes { raw in
                    raw.count == 0
                        ? sqlite3_bind_zeroblob(stmt, i, 0)
                        : sqlite3_bind_blob(stmt, i, raw.baseAddress, Int32(raw.count), Self.transient)
                }
            default: preconditionFailure("unsupported SQLite argument")
            }
        }
        return stmt
    }
}

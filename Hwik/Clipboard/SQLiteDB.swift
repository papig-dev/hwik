import Foundation
import SQLite3

/// 시스템 libsqlite3를 직접 쓰는 최소 래퍼(의존성 없음). 한 스레드(메인)에서만 쓴다.
final class SQLiteDB {
    enum Value {
        case int(Int64), double(Double), text(String), null
    }

    struct DBError: Error, CustomStringConvertible {
        let message: String
        var code: Int32 = SQLITE_ERROR
        var description: String { message }
        /// 파일이 망가졌거나 DB가 아님(옆으로 치우고 새로 만들 대상). 잠김·디스크 가득 참은 아님.
        var isCorrupt: Bool { code & 0xff == SQLITE_CORRUPT || code & 0xff == SQLITE_NOTADB }
    }

    struct Row {
        fileprivate let stmt: OpaquePointer
        func int(_ i: Int32) -> Int64 { sqlite3_column_int64(stmt, i) }
        func double(_ i: Int32) -> Double { sqlite3_column_double(stmt, i) }
        func isNull(_ i: Int32) -> Bool { sqlite3_column_type(stmt, i) == SQLITE_NULL }
        func text(_ i: Int32) -> String? {
            guard let c = sqlite3_column_text(stmt, i) else { return nil }
            // 길이로 읽는다(String(cString:)은 글 속 NUL에서 잘림)
            return String(decoding: UnsafeRawBufferPointer(start: c, count: Int(sqlite3_column_bytes(stmt, i))), as: UTF8.self)
        }
    }

    private var db: OpaquePointer?
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(path: String) throws {
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(path, &db, flags, nil)
        guard rc == SQLITE_OK else {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            sqlite3_close(db)
            db = nil
            throw DBError(message: msg, code: rc)
        }
        sqlite3_busy_timeout(db, 2000)      // 다른 프로세스(개발 빌드 등)가 잠깐 쥐고 있어도 바로 실패하지 않게
        try exec("PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA foreign_keys=ON;")
    }

    deinit { sqlite3_close(db) }

    func exec(_ sql: String) throws {
        var err: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &err)
        guard rc == SQLITE_OK else {
            let msg = err.map { String(cString: $0) } ?? "exec failed"
            sqlite3_free(err)
            throw DBError(message: msg, code: rc)
        }
    }

    @discardableResult
    func run(_ sql: String, _ args: [Value] = []) throws -> Int {
        let stmt = try prepare(sql, args)
        defer { sqlite3_finalize(stmt) }
        let rc = sqlite3_step(stmt)
        guard rc == SQLITE_DONE || rc == SQLITE_ROW else { throw lastError() }
        return Int(sqlite3_changes(db))
    }

    func query(_ sql: String, _ args: [Value] = [], _ each: (Row) -> Void) throws {
        let stmt = try prepare(sql, args)
        defer { sqlite3_finalize(stmt) }
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW { each(Row(stmt: stmt)) } else if rc == SQLITE_DONE { break } else { throw lastError() }
        }
    }

    var lastInsertID: Int64 { sqlite3_last_insert_rowid(db) }

    private func prepare(_ sql: String, _ args: [Value]) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw lastError() }
        for (i, a) in args.enumerated() {
            let idx = Int32(i + 1)
            switch a {
            case .int(let v): sqlite3_bind_int64(stmt, idx, v)
            case .double(let v): sqlite3_bind_double(stmt, idx, v)
            case .text(let v): sqlite3_bind_text(stmt, idx, v, Int32(v.utf8.count), Self.transient)   // 길이를 줘야 NUL 뒤도 저장
            case .null: sqlite3_bind_null(stmt, idx)
            }
        }
        return stmt
    }

    private func lastError() -> DBError {
        DBError(message: db.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown",
                code: db.map { sqlite3_extended_errcode($0) } ?? SQLITE_ERROR)
    }
}

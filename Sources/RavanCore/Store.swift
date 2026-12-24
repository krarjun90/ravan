import Foundation
import SQLite3

public struct StoreError: Error, CustomStringConvertible {
    public let description: String
}

public final class Store {
    private var db: OpaquePointer?
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    public init(path: String) throws {
        guard sqlite3_open(path, &db) == SQLITE_OK else { throw failure() }
        try run("CREATE TABLE IF NOT EXISTS questions (id INTEGER PRIMARY KEY AUTOINCREMENT, status TEXT NOT NULL, closed_at REAL, body TEXT NOT NULL)")
        try run("CREATE INDEX IF NOT EXISTS questions_closed ON questions (status, closed_at)")
    }

    deinit { sqlite3_close(db) }

    public func insert(_ question: Question) throws -> Question {
        try run("INSERT INTO questions (status, body) VALUES ('waiting', '')")
        var saved = question
        saved.id = Int(sqlite3_last_insert_rowid(db))
        try update(saved)
        return saved
    }

    public func update(_ question: Question) throws {
        let body = String(decoding: try encoder.encode(question), as: UTF8.self)
        try run("UPDATE questions SET status = ?, closed_at = ?, body = ? WHERE id = ?",
                [question.status.rawValue, question.closedAt?.timeIntervalSince1970, body, question.id])
    }

    public func find(_ id: Int) throws -> Question? {
        try rows("SELECT body FROM questions WHERE id = ?", [id]).first
    }

    public func waiting() throws -> [Question] {
        try rows("SELECT body FROM questions WHERE status = 'waiting' ORDER BY id DESC")
    }

    public func unread() throws -> [Question] {
        try rows("SELECT body FROM questions WHERE status != 'withdrawn' ORDER BY id").filter { $0.isRead != true }
    }

    public func history(page: Int) throws -> Page<Question> {
        var total = 0
        try run("SELECT count(*) FROM questions WHERE status != 'waiting'") { total = Int(sqlite3_column_int64($0, 0)) }
        let size = Page<Question>.size
        let index = min(max(0, page), max(0, (total - 1) / size))
        let items = try rows("SELECT body FROM questions WHERE status != 'waiting' ORDER BY closed_at DESC, id DESC LIMIT ? OFFSET ?", [size, index * size])
        return Page(items: items, index: index, total: total)
    }

    public func deleteClosed(before date: Date) throws {
        try run("DELETE FROM questions WHERE status != 'waiting' AND closed_at < ?", [date.timeIntervalSince1970])
    }

    private func rows(_ sql: String, _ values: [Any?] = []) throws -> [Question] {
        var found: [Question] = []
        try run(sql, values) { statement in
            found.append(try self.decoder.decode(Question.self, from: Data(String(cString: sqlite3_column_text(statement, 0)).utf8)))
        }
        return found
    }

    private func run(_ sql: String, _ values: [Any?] = [], row: (OpaquePointer) throws -> Void = { _ in }) throws {
        var prepared: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &prepared, nil) == SQLITE_OK, let statement = prepared else { throw failure() }
        defer { sqlite3_finalize(statement) }
        for (offset, value) in values.enumerated() {
            let position = Int32(offset + 1)
            switch value {
            case let value as Int: sqlite3_bind_int64(statement, position, Int64(value))
            case let value as Double: sqlite3_bind_double(statement, position, value)
            case let value as String: sqlite3_bind_text(statement, position, value, -1, Self.transient)
            default: sqlite3_bind_null(statement, position)
            }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: try row(statement)
            case SQLITE_DONE: return
            default: throw failure()
            }
        }
    }

    private func failure() -> StoreError {
        StoreError(description: db.map { String(cString: sqlite3_errmsg($0)) } ?? "cannot open the database")
    }
}

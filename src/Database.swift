import Foundation
import SQLite3

struct PlannerError: LocalizedError {
    let details: String
    init(_ details: String) { self.details = details }
    var errorDescription: String? { details }
}

struct PlannerChange {
    var tasks: [PlannerTask] = []
    var projects: [PlannerProject] = []
}

actor PlannerDatabase {
    let url: URL
    private var db: OpaquePointer?
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(url: URL) { self.url = url }
    deinit { sqlite3_close(db) }

    static func standardURL() -> URL {
        URL.applicationSupportDirectory.appending(path: "Poryadok", directoryHint: .isDirectory)
            .appending(path: "planner.sqlite3")
    }

    private func open() throws {
        guard db == nil else { return }
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        var connection: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(url.path, &connection, flags, nil) == SQLITE_OK else {
            let error = failure(connection)
            sqlite3_close(connection)
            throw error
        }
        db = connection
        sqlite3_busy_timeout(connection, 3_000)
        do {
            try execute("PRAGMA journal_mode = WAL")
            try execute("PRAGMA synchronous = FULL")
            try execute("CREATE TABLE IF NOT EXISTS tasks (id TEXT PRIMARY KEY NOT NULL, payload BLOB NOT NULL)")
            try execute("CREATE TABLE IF NOT EXISTS projects (id TEXT PRIMARY KEY NOT NULL, payload BLOB NOT NULL)")
        } catch {
            sqlite3_close(connection)
            db = nil
            throw error
        }
    }

    func load() throws -> PlannerSnapshot {
        try open()
        return try readTransaction {
            PlannerSnapshot(tasks: try read("SELECT payload FROM tasks"),
                            projects: try read("SELECT payload FROM projects"))
        }
    }

    func apply(_ change: PlannerChange) throws {
        try open()
        try execute("BEGIN IMMEDIATE")
        do {
            try upsert(change.projects, sql: """
                INSERT INTO projects(id, payload) VALUES (?, ?)
                ON CONFLICT(id) DO UPDATE SET payload=excluded.payload
                """)
            try upsert(change.tasks, sql: """
                INSERT INTO tasks(id, payload) VALUES (?, ?)
                ON CONFLICT(id) DO UPDATE SET payload=excluded.payload
                """)
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    func exportBackup(to destination: URL) throws {
        let snapshot = try load()
        try encoder.encode(snapshot).write(to: destination, options: .atomic)
    }

    private func readTransaction<T>(_ operation: () throws -> T) throws -> T {
        try execute("BEGIN")
        do {
            let result = try operation()
            try execute("COMMIT")
            return result
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func read<T: Decodable>(_ sql: String) throws -> [T] {
        try withStatement(sql) { statement in
            var values: [T] = []
            while true {
                let code = sqlite3_step(statement)
                if code == SQLITE_DONE { return values }
                try checked(code, expected: SQLITE_ROW)
                guard let payload = sqlite3_column_blob(statement, 0) else {
                    throw PlannerError("В базе найдена запись без данных.")
                }
                let length = Int(sqlite3_column_bytes(statement, 0))
                values.append(try decoder.decode(T.self, from: Data(bytes: payload, count: length)))
            }
        }
    }

    private func upsert<T: Encodable & Identifiable>(_ objects: [T], sql: String) throws where T.ID == String {
        guard !objects.isEmpty else { return }
        try withStatement(sql) { statement in
            for object in objects {
                let payload = try encoder.encode(object)
                guard let size = Int32(exactly: payload.count) else {
                    throw PlannerError("Запись слишком большая.")
                }
                try bind(object.id, to: statement)
                let result = payload.withUnsafeBytes {
                    sqlite3_bind_blob(statement, 2, $0.baseAddress, size, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                }
                try checked(result)
                try checked(sqlite3_step(statement), expected: SQLITE_DONE)
                sqlite3_reset(statement)
            }
        }
    }

    private func bind(_ id: String, to statement: OpaquePointer?) throws {
        try checked(sqlite3_bind_text(statement, 1, id, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)))
    }

    private func withStatement<T>(_ sql: String, _ operation: (OpaquePointer?) throws -> T) throws -> T {
        var statement: OpaquePointer?
        try checked(sqlite3_prepare_v2(db, sql, -1, &statement, nil))
        defer { sqlite3_finalize(statement) }
        return try operation(statement)
    }

    private func execute(_ sql: String) throws {
        try checked(sqlite3_exec(db, sql, nil, nil, nil))
    }

    private func checked(_ result: Int32, expected: Int32 = SQLITE_OK) throws {
        guard result == expected else { throw failure(db) }
    }

    private func failure(_ connection: OpaquePointer?) -> PlannerError {
        PlannerError("Ошибка SQLite. " + String(cString: sqlite3_errmsg(connection)))
    }
}

import Foundation
import SQLite3

/// 数据层基础：SQLite 封装 + Schema Version 管理 + 迁移/备份/恢复。
/// 职责边界：只有数据层能碰数据库；UI 与业务层经 Repository 访问（见 Repositories.swift）。
/// App Version 与 Schema Version 独立维护：App 升级不意味着结构一定变化。

enum DBValue {
    case text(String)
    case int(Int64)
    case double(Double)
    case null

    var stringValue: String? {
        switch self {
        case .text(let s): return s
        case .int(let i): return String(i)
        case .double(let d): return String(d)
        case .null: return nil
        }
    }
    var doubleValue: Double? {
        switch self {
        case .double(let d): return d
        case .int(let i): return Double(i)
        case .text(let s): return Double(s)
        case .null: return nil
        }
    }
    var intValue: Int64? {
        switch self {
        case .int(let i): return i
        case .text(let s): return Int64(s)
        case .double(let d): return Int64(d)
        case .null: return nil
        }
    }
}

enum DBError: Error, CustomStringConvertible {
    case openFailed(String)
    case execFailed(String, String)
    case migrationFailed(Int, String)
    case backupFailed(String)
    case integrityFailed(String)

    var description: String {
        switch self {
        case .openFailed(let m): return "打开数据库失败：\(m)"
        case .execFailed(let sql, let m): return "执行 SQL 失败：\(m)（\(sql.prefix(80))）"
        case .migrationFailed(let v, let m): return "迁移到 Schema v\(v) 失败：\(m)"
        case .backupFailed(let m): return "备份失败：\(m)"
        case .integrityFailed(let m): return "完整性检查失败：\(m)"
        }
    }
}

final class Database {
    let path: String
    private var handle: OpaquePointer?
    private let queue = DispatchQueue(label: "com.pudding.wuganfanyi.database")

    init(path: String) {
        self.path = path
    }

    deinit { close() }

    func open() throws {
        try queue.sync {
            if handle != nil { return }
            let dir = (path as NSString).deletingLastPathComponent
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            var db: OpaquePointer?
            let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
            guard sqlite3_open_v2(path, &db, flags, nil) == SQLITE_OK, let db else {
                let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
                if let db { sqlite3_close(db) }
                throw DBError.openFailed(msg)
            }
            handle = db
            try execLocked("PRAGMA journal_mode=WAL;")
            try execLocked("PRAGMA foreign_keys=ON;")
            try execLocked("PRAGMA busy_timeout=3000;")
        }
    }

    func close() {
        queue.sync {
            if let handle { sqlite3_close(handle) }
            handle = nil
        }
    }

    private func lastError() -> String {
        guard let handle else { return "database not open" }
        return String(cString: sqlite3_errmsg(handle))
    }

    private func execLocked(_ sql: String) throws {
        guard let handle else { throw DBError.openFailed("database not open") }
        var err: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(handle, sql, nil, nil, &err) == SQLITE_OK else {
            let msg = err.map { String(cString: $0) } ?? lastError()
            sqlite3_free(err)
            throw DBError.execFailed(sql, msg)
        }
    }

    /// 执行写语句，返回受影响行数。参数绑定防注入，禁止拼 SQL 传用户文本。
    @discardableResult
    func execute(_ sql: String, _ params: [DBValue] = []) throws -> Int {
        try queue.sync {
            guard let handle else { throw DBError.openFailed("database not open") }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw DBError.execFailed(sql, lastError())
            }
            defer { sqlite3_finalize(stmt) }
            bind(stmt, params)
            let rc = sqlite3_step(stmt)
            guard rc == SQLITE_DONE || rc == SQLITE_ROW else {
                throw DBError.execFailed(sql, lastError())
            }
            return Int(sqlite3_changes(handle))
        }
    }

    /// 查询，返回行字典数组。
    func query(_ sql: String, _ params: [DBValue] = []) throws -> [[String: DBValue]] {
        try queue.sync {
            guard let handle else { throw DBError.openFailed("database not open") }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw DBError.execFailed(sql, lastError())
            }
            defer { sqlite3_finalize(stmt) }
            bind(stmt, params)
            var rows: [[String: DBValue]] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                var row: [String: DBValue] = [:]
                let cols = sqlite3_column_count(stmt)
                for i in 0..<cols {
                    let name = String(cString: sqlite3_column_name(stmt, i))
                    switch sqlite3_column_type(stmt, i) {
                    case SQLITE_INTEGER:
                        row[name] = .int(sqlite3_column_int64(stmt, i))
                    case SQLITE_FLOAT:
                        row[name] = .double(sqlite3_column_double(stmt, i))
                    case SQLITE_NULL:
                        row[name] = .null
                    default:
                        if let c = sqlite3_column_text(stmt, i) {
                            row[name] = .text(String(cString: c))
                        } else {
                            row[name] = .null
                        }
                    }
                }
                rows.append(row)
            }
            return rows
        }
    }

    private func bind(_ stmt: OpaquePointer, _ params: [DBValue]) {
        for (idx, value) in params.enumerated() {
            let i = Int32(idx + 1)
            switch value {
            case .text(let s):
                sqlite3_bind_text(stmt, i, s, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            case .int(let v):
                sqlite3_bind_int64(stmt, i, v)
            case .double(let v):
                sqlite3_bind_double(stmt, i, v)
            case .null:
                sqlite3_bind_null(stmt, i)
            }
        }
    }

    func transaction(_ body: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE;")
        do {
            try body()
            try execute("COMMIT;")
        } catch {
            _ = try? execute("ROLLBACK;")
            throw error
        }
    }

    // MARK: Schema Version 与迁移

    func schemaVersion() throws -> Int {
        let rows = try query("PRAGMA user_version;")
        return Int(rows.first?["user_version"]?.intValue ?? 0)
    }

    /// 按版本顺序迁移。迁移前自动备份；任一步失败回滚事务并抛错，
    /// 调用方可 restore(backupPath) 恢复。已是最新版本则直接返回。
    @discardableResult
    func migrate(to target: Int, migrations: [Int: [String]]) throws -> String? {
        let current = try schemaVersion()
        guard current < target else { return nil }
        var backupPath: String?
        if current > 0 {
            // 迁移前：完整性检查 + 磁盘空间预检（≥库大小 2 倍 + 50MB），
            // 任一不过中止迁移并抛错，绝不在坏库/空间不足时硬迁。
            try integrityCheck()
            try checkDiskSpaceForMigration()
            backupPath = try backup()
            if let backupPath { try verifyBackup(at: backupPath) }
        }
        for version in (current + 1)...target {
            guard let statements = migrations[version] else {
                throw DBError.migrationFailed(version, "缺少迁移脚本")
            }
            do {
                try transaction {
                    for sql in statements { try execute(sql) }
                    try execute("PRAGMA user_version = \(version);")
                }
            } catch {
                throw DBError.migrationFailed(version, "\(error)")
            }
        }
        return backupPath
    }

    /// 磁盘空间预检：可用空间须 ≥ 数据库文件大小 2 倍 + 50MB。
    func checkDiskSpaceForMigration() throws {
        let fm = FileManager.default
        var dbSize: Int64 = 0
        if let attrs = try? fm.attributesOfItem(atPath: path),
           let size = attrs[.size] as? NSNumber {
            dbSize = size.int64Value
        }
        let dir = (path as NSString).deletingLastPathComponent
        var free = Int64.max
        if let attrs = try? fm.attributesOfFileSystem(forPath: dir),
           let size = attrs[.systemFreeSize] as? NSNumber {
            free = size.int64Value
        }
        let needed = dbSize * 2 + 50 * 1024 * 1024
        guard free >= needed else {
            throw DBError.backupFailed(
                "磁盘空间不足：迁移需约 \(needed / 1024 / 1024)MB，可用 \(free / 1024 / 1024)MB，已中止迁移")
        }
    }

    /// 备份校验：备份文件可打开且完整性 ok，才允许继续迁移。
    func verifyBackup(at backupPath: String) throws {
        let check = Database(path: backupPath)
        try check.open()
        defer { check.close() }
        try check.integrityCheck()
    }

    // MARK: 备份 / 恢复 / 完整性

    /// 在线备份到同目录 memory-backup-<时间戳>.db，返回路径。
    @discardableResult
    func backup(to destination: String? = nil) throws -> String {
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let dest = destination ?? ((path as NSString).deletingLastPathComponent
            + "/memory-backup-\(stamp).db")
        try queue.sync {
            guard let handle else { throw DBError.openFailed("database not open") }
            var destDB: OpaquePointer?
            guard sqlite3_open(dest, &destDB) == SQLITE_OK, let destDB else {
                throw DBError.backupFailed("无法创建备份文件")
            }
            defer { sqlite3_close(destDB) }
            guard let backup = sqlite3_backup_init(destDB, "main", handle, "main") else {
                throw DBError.backupFailed(String(cString: sqlite3_errmsg(destDB)))
            }
            let rc = sqlite3_backup_step(backup, -1)
            sqlite3_backup_finish(backup)
            guard rc == SQLITE_DONE else {
                throw DBError.backupFailed("backup step rc=\(rc)")
            }
        }
        return dest
    }

    /// 从备份恢复：关闭当前库、替换文件、重新打开并做完整性检查。
    func restore(from backupPath: String) throws {
        close()
        let fm = FileManager.default
        for suffix in ["", "-wal", "-shm"] {
            try? fm.removeItem(atPath: path + suffix)
        }
        try fm.copyItem(atPath: backupPath, toPath: path)
        try open()
        try integrityCheck()
    }

    func integrityCheck() throws {
        let rows = try query("PRAGMA integrity_check;")
        let result = rows.first?.values.first?.stringValue ?? ""
        guard result == "ok" else { throw DBError.integrityFailed(result) }
    }
}

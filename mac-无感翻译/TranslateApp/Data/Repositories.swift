import Foundation
import CryptoKit

/// 数据访问层：业务层与 UI 只经 Repository 访问数据，禁止 UI 直接访问数据库。
/// 本文件只依赖 Foundation，可独立编译测试。

private func now() -> Double { Date().timeIntervalSince1970 }
private func newID() -> String { UUID().uuidString }

// MARK: - 元数据与版本计数（缓存失效依据）

final class MetaRepository {
    private let db: Database
    init(_ db: Database) { self.db = db }

    func get(_ key: String) -> String? {
        (try? db.query("SELECT value FROM meta WHERE key = ?;", [.text(key)]))?
            .first?["value"]?.stringValue
    }

    func set(_ key: String, _ value: String) {
        _ = try? db.execute(
            "INSERT INTO meta(key, value) VALUES(?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;",
            [.text(key), .text(value)])
    }

    func version(_ key: String) -> Int64 { Int64(get(key) ?? "0") ?? 0 }

    @discardableResult
    func bumpVersion(_ key: String) -> Int64 {
        let next = version(key) + 1
        set(key, String(next))
        return next
    }
}

// MARK: - 词汇五层

struct LexiconEntry {
    let lexemeID: String
    let formID: String
    let posID: String
    let senseID: String
}

final class LexiconRepository {
    private let db: Database
    init(_ db: Database) { self.db = db }

    /// 按词形（+词性/词义/领域）取或建五层条目，返回稳定 ID。
    /// lemma 缺省用 form 本身；词形还原由翻译核心在 Phase 3 提供后传入。
    func entry(form: String, lemma: String? = nil, partOfSpeech: String = "",
               senseKey: String = "", domain: String = "") throws -> LexiconEntry {
        let lemmaValue = (lemma ?? form).lowercased()
        let formValue = form.lowercased()
        return try db.transactionReturning {
            _ = try db.execute(
                "INSERT OR IGNORE INTO lexemes(id, lemma, created_at) VALUES(?, ?, ?);",
                [.text(newID()), .text(lemmaValue), .double(now())])
            let lexemeID = try db.query("SELECT id FROM lexemes WHERE lemma = ?;",
                                        [.text(lemmaValue)]).first?["id"]?.stringValue ?? ""
            _ = try db.execute(
                """
                INSERT INTO word_forms(id, lexeme_id, form, first_seen_at, last_seen_at)
                VALUES(?, ?, ?, ?, ?)
                ON CONFLICT(lexeme_id, form) DO UPDATE SET last_seen_at = excluded.last_seen_at;
                """,
                [.text(newID()), .text(lexemeID), .text(formValue), .double(now()), .double(now())])
            let formID = try db.query(
                "SELECT id FROM word_forms WHERE lexeme_id = ? AND form = ?;",
                [.text(lexemeID), .text(formValue)]).first?["id"]?.stringValue ?? ""
            // Part of Speech 独立成层：code 解析为稳定 pos_id，未知 code 建新行
            _ = try db.execute(
                "INSERT OR IGNORE INTO parts_of_speech(id, code, name) VALUES(?, ?, '');",
                [.text(newID()), .text(partOfSpeech)])
            let posID = try db.query("SELECT id FROM parts_of_speech WHERE code = ?;",
                                     [.text(partOfSpeech)]).first?["id"]?.stringValue ?? "pos-empty"
            _ = try db.execute(
                """
                INSERT OR IGNORE INTO senses(id, form_id, pos_id, sense_key, domain)
                VALUES(?, ?, ?, ?, ?);
                """,
                [.text(newID()), .text(formID), .text(posID), .text(senseKey), .text(domain)])
            let senseID = try db.query(
                """
                SELECT id FROM senses
                WHERE form_id = ? AND pos_id = ? AND sense_key = ? AND domain = ?;
                """,
                [.text(formID), .text(posID), .text(senseKey), .text(domain)]
            ).first?["id"]?.stringValue ?? ""
            return LexiconEntry(lexemeID: lexemeID, formID: formID, posID: posID, senseID: senseID)
        }
    }

    /// 词形关联（如 test <-> testing），关联但不合并统计。
    func relate(formID: String, relatedFormID: String, relation: String) throws {
        _ = try db.execute(
            "INSERT OR IGNORE INTO word_form_relations(form_id, related_form_id, relation) VALUES(?, ?, ?);",
            [.text(formID), .text(relatedFormID), .text(relation)])
        _ = try db.execute(
            "INSERT OR IGNORE INTO word_form_relations(form_id, related_form_id, relation) VALUES(?, ?, ?);",
            [.text(relatedFormID), .text(formID), .text(relation)])
    }

    func recordContextInstance(senseID: String?, historyID: String?,
                               before: String, after: String, appName: String) throws {
        _ = try db.execute(
            """
            INSERT INTO context_instances(id, sense_id, history_id, before_text, after_text, app_name, created_at)
            VALUES(?, ?, ?, ?, ?, ?, ?);
            """,
            [.text(newID()),
             senseID.map(DBValue.text) ?? .null,
             historyID.map(DBValue.text) ?? .null,
             .text(before), .text(after), .text(appName), .double(now())])
    }
}

extension Database {
    func transactionReturning<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE;")
        do {
            let result = try body()
            try execute("COMMIT;")
            return result
        } catch {
            _ = try? execute("ROLLBACK;")
            throw error
        }
    }
}

// MARK: - 偏好 / 术语 / 纠错 / 记忆

struct GlossaryEntry {
    let id: String
    let term: String
    let translation: String
    let domain: String
    let priority: Int64
    let isAbbreviation: Bool
}

struct MemoryRecord {
    let id: String
    let kind: String
    let content: String
    let trustLevel: String // user_specified / user_confirmed / auto_inferred
    let confidence: Double
}

final class MemoryRepository {
    private let db: Database
    private let meta: MetaRepository
    init(_ db: Database, meta: MetaRepository) {
        self.db = db
        self.meta = meta
    }

    // 偏好（含隐私四开关：context_read/store/send、memory_distill，默认关由调用方约定）
    func preference(_ key: String) -> String? {
        (try? db.query("SELECT value FROM user_preferences WHERE key = ?;", [.text(key)]))?
            .first?["value"]?.stringValue
    }

    func setPreference(_ key: String, _ value: String, source: String = "user") throws {
        _ = try db.execute(
            """
            INSERT INTO user_preferences(key, value, source, updated_at) VALUES(?, ?, ?, ?)
            ON CONFLICT(key) DO UPDATE SET value = excluded.value,
                source = excluded.source, updated_at = excluded.updated_at;
            """,
            [.text(key), .text(value), .text(source), .double(now())])
    }

    func boolPreference(_ key: String, default defaultValue: Bool) -> Bool {
        guard let v = preference(key) else { return defaultValue }
        return v == "1" || v.lowercased() == "true"
    }

    // 术语：变更递增术语库版本，使相关翻译缓存失效
    func upsertGlossary(term: String, translation: String, domain: String = "",
                        note: String = "", priority: Int64 = 0,
                        isAbbreviation: Bool = false) throws {
        _ = try db.execute(
            """
            INSERT INTO glossary(id, term, translation, domain, note, priority,
                                 is_abbreviation, created_at, updated_at)
            VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(term, domain) DO UPDATE SET translation = excluded.translation,
                note = excluded.note, priority = excluded.priority,
                is_abbreviation = excluded.is_abbreviation, updated_at = excluded.updated_at;
            """,
            [.text(newID()), .text(term), .text(translation), .text(domain), .text(note),
             .int(priority), .int(isAbbreviation ? 1 : 0), .double(now()), .double(now())])
        meta.bumpVersion("glossary_version")
    }

    func glossary(term: String, domain: String = "") -> GlossaryEntry? {
        let rows = (try? db.query(
            "SELECT * FROM glossary WHERE term = ? AND domain = ?;",
            [.text(term), .text(domain)])) ?? []
        guard let r = rows.first else { return nil }
        return GlossaryEntry(
            id: r["id"]?.stringValue ?? "", term: r["term"]?.stringValue ?? "",
            translation: r["translation"]?.stringValue ?? "",
            domain: r["domain"]?.stringValue ?? "",
            priority: r["priority"]?.intValue ?? 0,
            isAbbreviation: (r["is_abbreviation"]?.intValue ?? 0) == 1)
    }

    func deleteGlossary(id: String) throws {
        _ = try db.execute("DELETE FROM glossary WHERE id = ?;", [.text(id)])
        meta.bumpVersion("glossary_version")
    }

    // 纠错：用户主动纠错，最高优先级
    func addCorrection(original: String, wrong: String, correct: String,
                       context: String = "") throws {
        _ = try db.execute(
            """
            INSERT INTO corrections(id, original, wrong_translation, correct_translation, context, created_at)
            VALUES(?, ?, ?, ?, ?, ?);
            """,
            [.text(newID()), .text(original), .text(wrong), .text(correct),
             .text(context), .double(now())])
        meta.bumpVersion("memory_version")
    }

    func correction(for original: String) -> String? {
        (try? db.query(
            "SELECT correct_translation FROM corrections WHERE original = ? ORDER BY created_at DESC LIMIT 1;",
            [.text(original)]))?.first?["correct_translation"]?.stringValue
    }

    // 长期记忆：三级可信度；自动推断不得覆盖用户指定（写入前由调用方/提炼规则保证，
    // 这里再兜底：同 kind+content 已有 user_specified 时拒绝 auto_inferred 覆盖）
    @discardableResult
    func addMemory(kind: String, content: String, trustLevel: String,
                   confidence: Double = 1, sourceRef: String = "") throws -> String {
        if trustLevel == "auto_inferred" {
            let existing = try db.query(
                "SELECT id FROM memory_records WHERE kind = ? AND content = ? AND trust_level = 'user_specified';",
                [.text(kind), .text(content)])
            if !existing.isEmpty { return existing.first?["id"]?.stringValue ?? "" }
        }
        let id = newID()
        _ = try db.execute(
            """
            INSERT INTO memory_records(id, kind, content, trust_level, confidence,
                                       source_ref, created_at, updated_at)
            VALUES(?, ?, ?, ?, ?, ?, ?, ?);
            """,
            [.text(id), .text(kind), .text(content), .text(trustLevel),
             .double(confidence), .text(sourceRef), .double(now()), .double(now())])
        meta.bumpVersion("memory_version")
        return id
    }

    func memories(kind: String? = nil) -> [MemoryRecord] {
        let rows: [[String: DBValue]]
        if let kind {
            rows = (try? db.query(
                "SELECT * FROM memory_records WHERE kind = ? ORDER BY updated_at DESC;",
                [.text(kind)])) ?? []
        } else {
            rows = (try? db.query(
                "SELECT * FROM memory_records ORDER BY updated_at DESC;")) ?? []
        }
        return rows.map {
            MemoryRecord(id: $0["id"]?.stringValue ?? "",
                         kind: $0["kind"]?.stringValue ?? "",
                         content: $0["content"]?.stringValue ?? "",
                         trustLevel: $0["trust_level"]?.stringValue ?? "",
                         confidence: $0["confidence"]?.doubleValue ?? 0)
        }
    }

    /// 删除一条记忆：删记录 + 递增记忆版本使缓存失效；Markdown 摘要由导出层重生成。
    /// 返回删除后是否确实无此记录（可验证）。
    @discardableResult
    func deleteMemory(id: String) throws -> Bool {
        _ = try db.execute("DELETE FROM memory_records WHERE id = ?;", [.text(id)])
        meta.bumpVersion("memory_version")
        let rows = try db.query("SELECT id FROM memory_records WHERE id = ?;", [.text(id)])
        return rows.isEmpty
    }

    // 记忆候选（V1 起存 memory_points，memory_candidates 已迁移删表）
    @discardableResult
    func addCandidate(kind: String, content: String, confidence: Double,
                      sourceEventIDs: [String]) throws -> String {
        let id = newID()
        let idsJSON = (try? JSONSerialization.data(withJSONObject: sourceEventIDs))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        _ = try db.execute(
            """
            INSERT INTO memory_points
            (memory_id, term_id, type, summary, evidence_event_ids, confidence,
             epistemic_status, status, created_at)
            VALUES(?, '', ?, ?, ?, ?, 'system_inference', 'pending', ?);
            """,
            [.text(id), .text("candidate:" + kind), .text(content),
             .text(idsJSON), .double(confidence), .double(now())])
        return id
    }

    /// 用户确认候选 -> 转为有效记忆（user_confirmed）。
    func confirmCandidate(id: String) throws {
        let rows = try db.query(
            "SELECT * FROM memory_points WHERE memory_id = ?;", [.text(id)])
        guard let r = rows.first else { return }
        let type = r["type"]?.stringValue ?? ""
        let kind = type.hasPrefix("candidate:")
            ? String(type.dropFirst("candidate:".count)) : type
        _ = try addMemory(kind: kind,
                          content: r["summary"]?.stringValue ?? "",
                          trustLevel: "user_confirmed",
                          confidence: 1,
                          sourceRef: "candidate:\(id)")
        _ = try db.execute(
            """
            UPDATE memory_points SET status = 'accepted',
                epistemic_status = 'user_confirmed' WHERE memory_id = ?;
            """,
            [.text(id)])
    }
}

// MARK: - 历史导入（旧 history.json 兼容）

final class HistoryRepository {
    private let db: Database
    private let meta: MetaRepository
    init(_ db: Database, meta: MetaRepository) {
        self.db = db
        self.meta = meta
    }

    /// 导入旧版 history.json。幂等：meta 标记 + content_hash 唯一约束双保险。
    /// 原文件保留不删。返回实际导入条数。
    @discardableResult
    func importLegacyJSON(at path: String) throws -> Int {
        if meta.get("legacy_history_imported") == "1" { return 0 }
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else {
            meta.set("legacy_history_imported", "1")
            return 0
        }
        var imported = 0
        try db.transaction {
            for item in array {
                let original = item["source"] as? String ?? item["original"] as? String ?? ""
                let translation = item["translation"] as? String ?? ""
                guard !original.isEmpty else { continue }
                let created = (item["timestamp"] as? Double)
                    ?? (item["date"] as? Double) ?? now()
                let hash = Self.contentHash(original + "|" + translation + "|\(created)")
                let changed = try db.execute(
                    """
                    INSERT OR IGNORE INTO translation_history
                    (id, content_hash, original, translation, source_lang, target_lang,
                     engine, favorite, created_at)
                    VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?);
                    """,
                    [.text(newID()), .text(hash), .text(original), .text(translation),
                     .text(item["sourceLang"] as? String ?? ""),
                     .text(item["targetLang"] as? String ?? ""),
                     .text(item["engine"] as? String ?? ""),
                     .int((item["favorite"] as? Bool) == true ? 1 : 0),
                     .double(created)])
                imported += changed
            }
        }
        meta.set("legacy_history_imported", "1")
        return imported
    }

    static func contentHash(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - 翻译缓存（八要素隔离）

struct CacheKeyParts {
    let original: String
    let sourceLang: String
    let targetLang: String
    let context: String
    let domain: String
    let mode: String
    let providerConfig: String
}

final class CacheRepository {
    private let db: Database
    private let meta: MetaRepository
    init(_ db: Database, meta: MetaRepository) {
        self.db = db
        self.meta = meta
    }

    func key(for parts: CacheKeyParts) -> String {
        let raw = [parts.original, parts.sourceLang, parts.targetLang, parts.context,
                   parts.domain, String(meta.version("glossary_version")),
                   String(meta.version("memory_version")), parts.mode,
                   parts.providerConfig].joined(separator: "\u{1F}")
        return HistoryRepository.contentHash(raw)
    }

    func get(_ parts: CacheKeyParts) -> String? {
        let k = key(for: parts)
        let rows = (try? db.query(
            "SELECT result FROM translation_cache WHERE cache_key = ?;", [.text(k)])) ?? []
        guard let result = rows.first?["result"]?.stringValue else { return nil }
        _ = try? db.execute(
            "UPDATE translation_cache SET last_used_at = ? WHERE cache_key = ?;",
            [.double(now()), .text(k)])
        return result
    }

    func put(_ parts: CacheKeyParts, result: String) {
        _ = try? db.execute(
            """
            INSERT INTO translation_cache(cache_key, original, result, created_at, last_used_at)
            VALUES(?, ?, ?, ?, ?)
            ON CONFLICT(cache_key) DO UPDATE SET result = excluded.result,
                last_used_at = excluded.last_used_at;
            """,
            [.text(key(for: parts)), .text(parts.original), .text(result),
             .double(now()), .double(now())])
    }

    func clearAll() {
        _ = try? db.execute("DELETE FROM translation_cache;")
    }
}

import Foundation
import CryptoKit

/// 记忆系统 V1 业务服务层（与 UI 解耦，后续 MCP 复用同一层，禁止重复实现查询逻辑）。
/// 范围：L0 事件（behavior_events）-> L1 term_state/term_contexts 聚合、
/// 五个本地业务查询接口、基础本地检索、隐私开关、删除/导出。
/// 不含：翻译注入、反馈、MCP、推送、同步、向量、FSRS（阶段二起）。
/// 推断均为弱信号：标签是候选（*_candidate），不判定用户能力。

// MARK: - 剪贴板隐私（V1 修复：默认关 + 一次性迁移 + 敏感 App 前置拦截）

/// 一次性隐私迁移：已有安装升级首启将 clipboardWatch 关掉并打标记，
/// 只执行一次，之后永不覆盖用户主动选择；不影响其他设置。
/// 返回 true 表示本次把原本开启的复制翻译关掉了（需提示用户）；
/// 新安装/原本已关只打标记不提示。
enum ClipboardPrivacyMigration {
    static let versionKey = "clipboardPrivacyMigrationVersion"
    static let currentVersion = 1
    @discardableResult
    static func runIfNeeded(defaults: UserDefaults = .standard) -> Bool {
        guard defaults.integer(forKey: versionKey) < currentVersion else { return false }
        let wasOn = defaults.object(forKey: "clipboardWatch") as? Bool ?? false
        defaults.set(false, forKey: "clipboardWatch")
        defaults.set(currentVersion, forKey: versionKey)
        return wasOn
    }
}

/// 复制翻译前置门（fail-closed 纯判定，可单测）。
/// 限制（如实说明）：NSPasteboard 不提供可靠的剪贴板写入者身份，
/// 来源只能用检测时刻的前台 App 近似，轮询延迟/快速切窗存在误判风险；
/// 因此识别失败、排除名单未加载、命中排除、本 App 自身，一律不触发自动翻译。
/// 本门不承诺绝对可靠的敏感 App 隔离。
enum ClipboardGate {
    static func allows(frontApp: String?, excludedApps: Set<String>?,
                       ownBundleID: String?) -> Bool {
        guard let excludedApps else { return false }        // 名单未加载：不翻
        guard let frontApp, !frontApp.isEmpty else { return false } // 识别失败：不翻
        if let ownBundleID, frontApp == ownBundleID { return false }
        return !excludedApps.contains(frontApp)
    }
}

// MARK: - 模型

struct TermState {
    var termID: String = ""
    var kind: String = "word"
    var lemma: String = ""
    var lang: String = ""
    var formID: String?
    var exposureCount: Int64 = 0
    var translateCount: Int64 = 0
    var requeryCount: Int64 = 0
    var playOriginalClick: Int64 = 0
    var playOriginalCompleted: Int64 = 0
    var playTranslationClick: Int64 = 0
    var playTranslationCompleted: Int64 = 0
    var autoPlayCount: Int64 = 0
    var saveCount: Int64 = 0
    var dismissCount: Int64 = 0
    var correctCount: Int64 = 0
    var distinctDays: Int64 = 0
    var distinctContexts: Int64 = 0
    var distinctApps: Int64 = 0
    var firstSeenAt: Date?
    var lastSeenAt: Date?
    var avgRequeryIntervalH: Double = 0
    var salience: Double = 0
    var difficulty: Double = 0
    var retention: Double = 0
    var confidence: Double = 0
    var tags: [String] = []
    var updatedAt: Date?
    /// 窗口内翻译次数（查询带时间窗时填充，否则等于累计）
    var windowTranslateCount: Int64 = 0

    var evidenceSummary: String {
        "翻译 \(translateCount) 次（再查 \(requeryCount)）、原文点击 \(playOriginalClick)、"
            + "译文点击 \(playTranslationClick)、\(distinctDays) 个独立天、"
            + "\(distinctContexts) 个上下文、\(distinctApps) 个 App"
    }
}

struct MemoryProfile {
    var windowDays: Int?
    var eventCount: Int64 = 0
    var translateCount: Int64 = 0
    var playOriginalClick: Int64 = 0
    var playTranslationClick: Int64 = 0
    var autoPlayCount: Int64 = 0
    var termCount: Int64 = 0
    var hardCandidateCount: Int64 = 0
    var dueCount: Int64 = 0
    var topSources: [(source: String, count: Int64)] = []
    var directionCounts: [String: Int64] = [:]
    var confidence: Double = 0
    var evidenceSummary: String = ""
    var lastUpdated: Date?
}

struct TermDetail {
    var state: TermState
    var contexts: [(app: String, count: Int64, lastSeenAt: Date?)] = []
    var recentEvents: [(action: String, source: String, at: Date)] = []
    var evidenceSummary: String { state.evidenceSummary }
    var confidence: Double { state.confidence }
    var lastUpdated: Date? { state.updatedAt }
}

struct DueReview {
    var state: TermState
    var nextReviewAt: Date
    var algorithm: String = "simple"
}

struct MemorySearchQuery {
    var text: String = ""
    var sourceLang: String = ""
    var targetLang: String = ""
    var windowDays: Int? = nil
    var minTranslateCount: Int64 = 0
    /// all / high_frequency / hard_candidate / new_candidate / due
    var status: String = "all"
    var limit: Int = 100
}

// MARK: - 隐私设置（采集 / 检索独立开关 + 敏感 App 排除）

final class MemorySettings {
    private let db: Database
    private(set) var collectEnabled = true
    private(set) var retrievalEnabled = true
    private(set) var excludedApps: Set<String> = []
    /// 排除名单变化回调（DataLayer 同步主线程快照，供剪贴板前置门读取）
    var onExcludedAppsChanged: ((Set<String>) -> Void)?

    init(_ db: Database) {
        self.db = db
        reload()
    }

    func reload() {
        let prefs = (try? db.query(
            "SELECT key, value FROM user_preferences WHERE key IN ('memory_collect_enabled','memory_retrieval_enabled');")) ?? []
        for row in prefs {
            let on = row["value"]?.stringValue == "1"
            switch row["key"]?.stringValue {
            case "memory_collect_enabled": collectEnabled = on
            case "memory_retrieval_enabled": retrievalEnabled = on
            default: break
            }
        }
        let apps = (try? db.query("SELECT app_context FROM excluded_apps;")) ?? []
        excludedApps = Set(apps.compactMap { $0["app_context"]?.stringValue })
        onExcludedAppsChanged?(excludedApps)
    }

    func setCollectEnabled(_ on: Bool) throws {
        collectEnabled = on
        try persist("memory_collect_enabled", on)
    }

    func setRetrievalEnabled(_ on: Bool) throws {
        retrievalEnabled = on
        try persist("memory_retrieval_enabled", on)
    }

    private func persist(_ key: String, _ on: Bool) throws {
        _ = try db.execute(
            """
            INSERT INTO user_preferences(key, value, source, updated_at)
            VALUES(?, ?, 'user', ?)
            ON CONFLICT(key) DO UPDATE SET value = excluded.value,
                updated_at = excluded.updated_at;
            """,
            [.text(key), .text(on ? "1" : "0"),
             .double(Date().timeIntervalSince1970)])
    }

    /// 采集门：关闭采集或来源 App 在排除名单时不写事件（采集端拦截）。
    func shouldCollect(appContext: String) -> Bool {
        collectEnabled && !excludedApps.contains(appContext)
    }
}

// MARK: - L1 聚合与记忆管理

final class MemoryService {
    private let db: Database
    private let meta: MetaRepository
    let settings: MemorySettings

    init(_ db: Database, meta: MetaRepository) {
        self.db = db
        self.meta = meta
        self.settings = MemorySettings(db)
    }

    static func hash(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// 词条键：词/短语按 lemma+lang；句子/段落按 sentence_hash+lang。
    static func termID(lemma: String, lang: String, category: String,
                       sentenceHash: String) -> String {
        if (category == "sentence" || category == "paragraph"), !sentenceHash.isEmpty {
            return "s:" + sentenceHash + "|" + lang
        }
        return lemma + "|" + lang
    }

    static func sentenceHash(for text: String) -> String {
        hash(StatisticsService.normalizedForm(text))
    }

    // MARK: 聚合

    /// 由 L0 全量重算全部词条（迁移后/校验用）。事件量本地规模可接受。
    func recomputeAllTerms() throws {
        let ids = (try db.query(
            "SELECT DISTINCT term_id FROM behavior_events WHERE term_id != '';"))
            .compactMap { $0["term_id"]?.stringValue }
        for id in ids { try recomputeTerm(id) }
        // 清理无事件残留的聚合行
        _ = try db.execute(
            """
            DELETE FROM term_state WHERE term_id NOT IN
                (SELECT DISTINCT term_id FROM behavior_events WHERE term_id != '');
            """)
        _ = try db.execute(
            """
            DELETE FROM term_contexts WHERE term_id NOT IN
                (SELECT DISTINCT term_id FROM behavior_events WHERE term_id != '');
            """)
    }

    /// 重算单个词条 L1 状态与上下文关系（增量路径：每事件后调用）。
    func recomputeTerm(_ termID: String, now: Date = Date()) throws {
        let rows = try db.query(
            """
            SELECT action, trigger, occurred_at, app_context, sentence_hash,
                   lemma, lang, form_id, category
            FROM behavior_events WHERE term_id = ? ORDER BY occurred_at ASC;
            """, [.text(termID)])
        guard !rows.isEmpty else {
            _ = try db.execute("DELETE FROM term_state WHERE term_id = ?;",
                               [.text(termID)])
            _ = try db.execute("DELETE FROM term_contexts WHERE term_id = ?;",
                               [.text(termID)])
            return
        }
        var st = TermState(termID: termID)
        var days = Set<Date>()
        var contexts: [String: (app: String, count: Int64, first: Double, last: Double)] = [:]
        var apps = Set<String>()
        var translateTimes: [Double] = []
        var crossDayRequeries = 0
        var lastTranslateDay: Date?
        var recentApps = Set<String>()
        var recentContexts = Set<String>()
        let cal = Calendar.current
        let weekAgo = now.addingTimeInterval(-7 * 24 * 3600).timeIntervalSince1970

        for row in rows {
            let action = row["action"]?.stringValue ?? ""
            let trigger = row["trigger"]?.stringValue ?? ""
            let at = row["occurred_at"]?.doubleValue ?? 0
            let app = row["app_context"]?.stringValue ?? ""
            let sentenceHash = row["sentence_hash"]?.stringValue ?? ""
            if st.lemma.isEmpty { st.lemma = row["lemma"]?.stringValue ?? "" }
            if st.lang.isEmpty { st.lang = row["lang"]?.stringValue ?? "" }
            if st.formID == nil { st.formID = row["form_id"]?.stringValue }
            if let cat = row["category"]?.stringValue, !cat.isEmpty { st.kind = cat }
            let day = cal.startOfDay(for: Date(timeIntervalSince1970: at))
            days.insert(day)
            if !app.isEmpty { apps.insert(app) }
            let contextHash = Self.hash(
                (sentenceHash.isEmpty ? st.lemma : sentenceHash) + "|" + app)
            var ctx = contexts[contextHash] ?? (app, 0, at, at)
            ctx.count += 1
            ctx.first = min(ctx.first, at)
            ctx.last = max(ctx.last, at)
            contexts[contextHash] = ctx
            if at >= weekAgo {
                if !app.isEmpty { recentApps.insert(app) }
                recentContexts.insert(contextHash)
            }
            switch action {
            case "translate":
                st.translateCount += 1
                translateTimes.append(at)
                if let last = lastTranslateDay, last != day { crossDayRequeries += 1 }
                lastTranslateDay = day
            case "play_original":
                if trigger == "auto" { st.autoPlayCount += 1 }
                else { st.playOriginalClick += 1 }
            case "play_translation":
                if trigger == "auto" { st.autoPlayCount += 1 }
                else { st.playTranslationClick += 1 }
            case "play_completed_original": st.playOriginalCompleted += 1
            case "play_completed_translation": st.playTranslationCompleted += 1
            case "save": st.saveCount += 1
            case "dismiss": st.dismissCount += 1
            case "correct": st.correctCount += 1
            default: break
            }
        }
        st.exposureCount = st.translateCount
        st.requeryCount = max(0, st.translateCount - 1)
        st.distinctDays = Int64(days.count)
        st.distinctContexts = Int64(contexts.count)
        st.distinctApps = Int64(apps.count)
        let firstAt = rows.first?["occurred_at"]?.doubleValue
        let lastAt = rows.last?["occurred_at"]?.doubleValue
        st.firstSeenAt = firstAt.map { Date(timeIntervalSince1970: $0) }
        st.lastSeenAt = lastAt.map { Date(timeIntervalSince1970: $0) }
        if translateTimes.count >= 2 {
            var total = 0.0
            for i in 1..<translateTimes.count {
                total += translateTimes[i] - translateTimes[i - 1]
            }
            st.avgRequeryIntervalH = total / Double(translateTimes.count - 1) / 3600
        }
        // 分数：启发式初始权重（规格 §5），弱信号、须真实数据校准，不作能力判定
        let daysSinceLast = max(0, now.timeIntervalSince1970 - (lastAt ?? now.timeIntervalSince1970)) / 86400
        let decay = exp(-daysSinceLast / 30)
        let saved = st.saveCount > st.dismissCount ? 1.0 : 0.0
        st.salience = clamp(0.30 * log1p(Double(st.requeryCount)) / log1p(10)
            + 0.20 * min(Double(st.distinctContexts), 5) / 5
            + 0.15 * min(Double(st.distinctApps), 3) / 3
            + 0.20 * saved + 0.15 * decay)
        let crossDayRate = Double(crossDayRequeries) / Double(max(1, st.translateCount))
        let intervalNorm = min(st.avgRequeryIntervalH, 720) / 720
        st.difficulty = clamp(0.35 * crossDayRate
            + 0.25 * min(Double(st.playOriginalCompleted), 5) / 5
            + 0.20 * (st.translateCount >= 2 ? (1 - intervalNorm) : 0))
        let stability = 1 + Double(st.distinctDays)
        st.retention = clamp(exp(-daysSinceLast / max(1, stability)))
        st.confidence = min(0.85, clamp(0.4 * min(Double(st.distinctDays), 5) / 5
            + 0.3 * min(Double(st.distinctContexts), 4) / 4
            + 0.3 * min(Double(rows.count), 10) / 10))
        var tags: [String] = []
        if recentApps.count >= 3 || recentContexts.count >= 5 {
            tags.append("high_frequency")
        }
        if crossDayRequeries >= 1,
           st.playOriginalCompleted + st.playTranslationCompleted >= 2
            || st.translateCount >= 3 {
            tags.append("hard_candidate")
        }
        if st.translateCount <= 2 && st.distinctDays <= 1 {
            tags.append("new_candidate")
        }
        if saved > 0 { tags.append("favorite") }
        st.tags = tags
        st.updatedAt = now

        let tagsJSON = (try? JSONSerialization.data(withJSONObject: tags))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        try db.transaction {
            _ = try db.execute(
                """
                INSERT INTO term_state
                (term_id, kind, lemma, lang, form_id, exposure_count,
                 translate_count, requery_count, play_original_click,
                 play_original_completed, play_translation_click,
                 play_translation_completed, auto_play_count, save_count,
                 dismiss_count, correct_count, distinct_days,
                 distinct_contexts, distinct_apps, first_seen_at,
                 last_seen_at, avg_requery_interval_h, salience, difficulty,
                 retention, confidence, tags, updated_at)
                VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?,
                       ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(term_id) DO UPDATE SET
                    kind = excluded.kind, lemma = excluded.lemma,
                    lang = excluded.lang, form_id = excluded.form_id,
                    exposure_count = excluded.exposure_count,
                    translate_count = excluded.translate_count,
                    requery_count = excluded.requery_count,
                    play_original_click = excluded.play_original_click,
                    play_original_completed = excluded.play_original_completed,
                    play_translation_click = excluded.play_translation_click,
                    play_translation_completed = excluded.play_translation_completed,
                    auto_play_count = excluded.auto_play_count,
                    save_count = excluded.save_count,
                    dismiss_count = excluded.dismiss_count,
                    correct_count = excluded.correct_count,
                    distinct_days = excluded.distinct_days,
                    distinct_contexts = excluded.distinct_contexts,
                    distinct_apps = excluded.distinct_apps,
                    first_seen_at = excluded.first_seen_at,
                    last_seen_at = excluded.last_seen_at,
                    avg_requery_interval_h = excluded.avg_requery_interval_h,
                    salience = excluded.salience,
                    difficulty = excluded.difficulty,
                    retention = excluded.retention,
                    confidence = excluded.confidence,
                    tags = excluded.tags, updated_at = excluded.updated_at;
                """,
                [.text(st.termID), .text(st.kind), .text(st.lemma),
                 .text(st.lang),
                 st.formID.map(DBValue.text) ?? .null,
                 .int(st.exposureCount), .int(st.translateCount),
                 .int(st.requeryCount), .int(st.playOriginalClick),
                 .int(st.playOriginalCompleted), .int(st.playTranslationClick),
                 .int(st.playTranslationCompleted), .int(st.autoPlayCount),
                 .int(st.saveCount), .int(st.dismissCount),
                 .int(st.correctCount), .int(st.distinctDays),
                 .int(st.distinctContexts), .int(st.distinctApps),
                 firstAt.map(DBValue.double) ?? .null,
                 lastAt.map(DBValue.double) ?? .null,
                 .double(st.avgRequeryIntervalH), .double(st.salience),
                 .double(st.difficulty), .double(st.retention),
                 .double(st.confidence), .text(tagsJSON),
                 .double(now.timeIntervalSince1970)])
            _ = try db.execute("DELETE FROM term_contexts WHERE term_id = ?;",
                               [.text(termID)])
            for (hash, ctx) in contexts {
                _ = try db.execute(
                    """
                    INSERT INTO term_contexts
                    (term_id, context_hash, app_context, count,
                     first_seen_at, last_seen_at)
                    VALUES(?, ?, ?, ?, ?, ?);
                    """,
                    [.text(termID), .text(hash), .text(ctx.app),
                     .int(ctx.count), .double(ctx.first), .double(ctx.last)])
            }
        }
    }

    private func clamp(_ v: Double) -> Double { min(1, max(0, v)) }

    // MARK: 删除 / 导出（用户可控，级联一致）

    /// 删除单个词条：L0 事件 + L1 状态/上下文 + 记忆点 + 复习 + 旧聚合，版本递增。
    func deleteTerm(_ termID: String) throws {
        let formID = (try? db.query(
            "SELECT form_id FROM term_state WHERE term_id = ?;",
            [.text(termID)]))?.first?["form_id"]?.stringValue
        try db.transaction {
            _ = try db.execute("DELETE FROM behavior_events WHERE term_id = ?;",
                               [.text(termID)])
            _ = try db.execute("DELETE FROM term_state WHERE term_id = ?;",
                               [.text(termID)])
            _ = try db.execute("DELETE FROM term_contexts WHERE term_id = ?;",
                               [.text(termID)])
            _ = try db.execute("DELETE FROM memory_points WHERE term_id = ?;",
                               [.text(termID)])
            _ = try db.execute("DELETE FROM review_schedule WHERE term_id = ?;",
                               [.text(termID)])
            if let formID {
                _ = try db.execute(
                    "DELETE FROM word_statistics WHERE form_id = ?;",
                    [.text(formID)])
                _ = try db.execute(
                    "DELETE FROM word_learning_status WHERE form_id = ?;",
                    [.text(formID)])
            }
            _ = try db.execute("DELETE FROM translation_cache;")
        }
        meta.bumpVersion("memory_version")
    }

    /// 删除历史：删 L0 事件与翻译历史，L1 聚合保留（匿名统计，规格 §11 矩阵）。
    func deleteHistory() throws {
        try db.transaction {
            _ = try db.execute("DELETE FROM behavior_events;")
            _ = try db.execute("DELETE FROM translation_history;")
        }
        meta.bumpVersion("memory_version")
    }

    /// 删除全部记忆：事件/L1/L2/历史/纠错/术语/长期记忆全清，隐私开关保留。
    func deleteAllMemory() throws {
        try db.transaction {
            for table in ["behavior_events", "term_state", "term_contexts",
                          "memory_points", "memory_records", "corrections",
                          "glossary", "translation_history", "word_statistics",
                          "word_learning_status", "review_schedule",
                          "translation_cache", "context_instances"] {
                _ = try db.execute("DELETE FROM \(table);")
            }
        }
        meta.bumpVersion("memory_version")
        meta.bumpVersion("glossary_version")
    }

    /// 加入敏感 App 排除：此后不采集，且删除该 App 已采集事件并重算受影响词条。
    func addExcludedApp(_ app: String) throws {
        let trimmed = app.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let affected = (try db.query(
            "SELECT DISTINCT term_id FROM behavior_events WHERE app_context = ? AND term_id != '';",
            [.text(trimmed)])).compactMap { $0["term_id"]?.stringValue }
        _ = try db.execute(
            "INSERT OR IGNORE INTO excluded_apps(app_context, created_at) VALUES(?, ?);",
            [.text(trimmed), .double(Date().timeIntervalSince1970)])
        _ = try db.execute(
            "DELETE FROM behavior_events WHERE app_context = ?;",
            [.text(trimmed)])
        settings.reload()
        for id in affected { try recomputeTerm(id) }
        meta.bumpVersion("memory_version")
    }

    func removeExcludedApp(_ app: String) throws {
        _ = try db.execute("DELETE FROM excluded_apps WHERE app_context = ?;",
                           [.text(app)])
        settings.reload()
    }

    /// 导出记忆 JSON（不含 context_text 原文上下文）。
    func exportJSON() throws -> Data {
        let terms = (try? db.query("SELECT * FROM term_state ORDER BY last_seen_at DESC;")) ?? []
        let events = (try? db.query(
            """
            SELECT id, request_id, source, action, term_id, surface, lemma,
                   lang, target_lang, app_context, trigger, result,
                   translation_text, occurred_at
            FROM behavior_events ORDER BY occurred_at ASC;
            """)) ?? []
        func rowsToDicts(_ rows: [[String: DBValue]]) -> [[String: Any]] {
            rows.map { row in
                var dict: [String: Any] = [:]
                for (k, v) in row {
                    switch v {
                    case .text(let s): dict[k] = s
                    case .int(let i): dict[k] = i
                    case .double(let d): dict[k] = d
                    case .null: dict[k] = NSNull()
                    }
                }
                return dict
            }
        }
        let payload: [String: Any] = [
            "exported_at": Date().timeIntervalSince1970,
            "schema_version": Schema.currentVersion,
            "term_state": rowsToDicts(terms),
            "events": rowsToDicts(events),
        ]
        return try JSONSerialization.data(withJSONObject: payload,
                                          options: [.prettyPrinted, .sortedKeys])
    }

    /// 回滚重放：导入此前导出的事件（append-only，request_id 幂等），重算 L1。
    @discardableResult
    func importEventsJSON(_ data: Data) throws -> Int {
        guard let payload = try JSONSerialization.jsonObject(with: data)
                as? [String: Any],
              let events = payload["events"] as? [[String: Any]] else { return 0 }
        var inserted = 0
        var affected = Set<String>()
        try db.transaction {
            for e in events {
                func s(_ k: String) -> String { e[k] as? String ?? "" }
                let at = (e["occurred_at"] as? Double) ?? 0
                let changed = try db.execute(
                    """
                    INSERT OR IGNORE INTO behavior_events
                    (id, type, text, occurred_at, recorded_at, entry,
                     source_lang, target_lang, category, trigger, request_id,
                     source, action, term_id, surface, lemma, lang,
                     app_context, translation_text, result)
                    VALUES(?, ?, ?, ?, ?, '', ?, ?, '', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                    """,
                    [.text(s("id").isEmpty ? UUID().uuidString : s("id")),
                     .text(s("action") == "translate" ? "query_word" : s("action")),
                     .text(s("surface")), .double(at),
                     .double(Date().timeIntervalSince1970),
                     .text(s("lang")), .text(s("target_lang")),
                     .text(s("trigger")),
                     .text(s("request_id").isEmpty ? s("id") : s("request_id")),
                     .text(s("source")), .text(s("action")),
                     .text(s("term_id")), .text(s("surface")),
                     .text(s("lemma")), .text(s("lang")),
                     .text(s("app_context")), .text(s("translation_text")),
                     .text(s("result"))])
                inserted += changed
                if changed > 0, !s("term_id").isEmpty {
                    affected.insert(s("term_id"))
                }
            }
        }
        for id in affected { try recomputeTerm(id) }
        return inserted
    }
}

// MARK: - 五个本地业务查询接口 + 本地检索（UI/MCP 共用服务层）

final class MemoryQueryService {
    private let db: Database
    private let settings: MemorySettings

    init(_ db: Database, settings: MemorySettings) {
        self.db = db
        self.settings = settings
    }

    private func windowStart(_ windowDays: Int?, now: Date) -> Double {
        guard let windowDays else { return 0 }
        return now.addingTimeInterval(-Double(windowDays) * 86400)
            .timeIntervalSince1970
    }

    private func state(from row: [String: DBValue]) -> TermState {
        var st = TermState()
        st.termID = row["term_id"]?.stringValue ?? ""
        st.kind = row["kind"]?.stringValue ?? "word"
        st.lemma = row["lemma"]?.stringValue ?? ""
        st.lang = row["lang"]?.stringValue ?? ""
        st.formID = row["form_id"]?.stringValue
        st.exposureCount = row["exposure_count"]?.intValue ?? 0
        st.translateCount = row["translate_count"]?.intValue ?? 0
        st.requeryCount = row["requery_count"]?.intValue ?? 0
        st.playOriginalClick = row["play_original_click"]?.intValue ?? 0
        st.playOriginalCompleted = row["play_original_completed"]?.intValue ?? 0
        st.playTranslationClick = row["play_translation_click"]?.intValue ?? 0
        st.playTranslationCompleted = row["play_translation_completed"]?.intValue ?? 0
        st.autoPlayCount = row["auto_play_count"]?.intValue ?? 0
        st.saveCount = row["save_count"]?.intValue ?? 0
        st.dismissCount = row["dismiss_count"]?.intValue ?? 0
        st.correctCount = row["correct_count"]?.intValue ?? 0
        st.distinctDays = row["distinct_days"]?.intValue ?? 0
        st.distinctContexts = row["distinct_contexts"]?.intValue ?? 0
        st.distinctApps = row["distinct_apps"]?.intValue ?? 0
        st.firstSeenAt = row["first_seen_at"]?.doubleValue
            .map { Date(timeIntervalSince1970: $0) }
        st.lastSeenAt = row["last_seen_at"]?.doubleValue
            .map { Date(timeIntervalSince1970: $0) }
        st.avgRequeryIntervalH = row["avg_requery_interval_h"]?.doubleValue ?? 0
        st.salience = row["salience"]?.doubleValue ?? 0
        st.difficulty = row["difficulty"]?.doubleValue ?? 0
        st.retention = row["retention"]?.doubleValue ?? 0
        st.confidence = row["confidence"]?.doubleValue ?? 0
        if let tagsText = row["tags"]?.stringValue,
           let data = tagsText.data(using: .utf8),
           let tags = try? JSONSerialization.jsonObject(with: data) as? [String] {
            st.tags = tags
        }
        st.updatedAt = row["updated_at"]?.doubleValue
            .map { Date(timeIntervalSince1970: $0) }
        st.windowTranslateCount = st.translateCount
        return st
    }

    private func allStates() -> [TermState] {
        ((try? db.query("SELECT * FROM term_state;")) ?? []).map { state(from: $0) }
    }

    private func windowTranslateCounts(start: Double) -> [String: Int64] {
        let rows = (try? db.query(
            """
            SELECT term_id, COUNT(*) AS c FROM behavior_events
            WHERE action = 'translate' AND occurred_at >= ? AND term_id != ''
            GROUP BY term_id;
            """, [.double(start)])) ?? []
        var result: [String: Int64] = [:]
        for row in rows {
            if let id = row["term_id"]?.stringValue {
                result[id] = row["c"]?.intValue ?? 0
            }
        }
        return result
    }

    /// 接口 1：画像概览（窗口 + 置信度，不永久固化）
    func profile(windowDays: Int? = 30, now: Date = Date()) -> MemoryProfile {
        var p = MemoryProfile(windowDays: windowDays)
        guard settings.retrievalEnabled else {
            p.evidenceSummary = "记忆检索已关闭"
            return p
        }
        let start = windowStart(windowDays, now: now)
        let rows = (try? db.query(
            """
            SELECT COUNT(*) AS total,
              SUM(CASE WHEN action = 'translate' THEN 1 ELSE 0 END) AS tr,
              SUM(CASE WHEN action = 'play_original' AND trigger = 'manual' THEN 1 ELSE 0 END) AS po,
              SUM(CASE WHEN action = 'play_translation' AND trigger = 'manual' THEN 1 ELSE 0 END) AS pt,
              SUM(CASE WHEN action IN ('play_original','play_translation') AND trigger = 'auto' THEN 1 ELSE 0 END) AS ap,
              MAX(occurred_at) AS last_at
            FROM behavior_events WHERE occurred_at >= ?;
            """, [.double(start)])) ?? []
        let r = rows.first
        p.eventCount = r?["total"]?.intValue ?? 0
        p.translateCount = r?["tr"]?.intValue ?? 0
        p.playOriginalClick = r?["po"]?.intValue ?? 0
        p.playTranslationClick = r?["pt"]?.intValue ?? 0
        p.autoPlayCount = r?["ap"]?.intValue ?? 0
        p.lastUpdated = r?["last_at"]?.doubleValue
            .map { Date(timeIntervalSince1970: $0) }
        let sourceRows = (try? db.query(
            """
            SELECT source, COUNT(*) AS c FROM behavior_events
            WHERE occurred_at >= ? AND source != ''
            GROUP BY source ORDER BY c DESC LIMIT 5;
            """, [.double(start)])) ?? []
        p.topSources = sourceRows.compactMap { row in
            guard let s = row["source"]?.stringValue else { return nil }
            return (s, row["c"]?.intValue ?? 0)
        }
        let dirRows = (try? db.query(
            """
            SELECT source_lang, target_lang, COUNT(*) AS c FROM behavior_events
            WHERE occurred_at >= ? AND action = 'translate'
              AND source_lang != '' AND target_lang != ''
            GROUP BY source_lang, target_lang;
            """, [.double(start)])) ?? []
        for row in dirRows {
            let key = "\(row["source_lang"]?.stringValue ?? "")->\(row["target_lang"]?.stringValue ?? "")"
            p.directionCounts[key] = row["c"]?.intValue ?? 0
        }
        let states = allStates()
        p.termCount = Int64(states.count)
        p.hardCandidateCount = Int64(states.filter {
            $0.tags.contains("hard_candidate")
        }.count)
        p.dueCount = Int64(dueReviews(limit: 1000, now: now).count)
        p.confidence = min(0.85, Double(p.eventCount) / 50 * 0.85)
        p.evidenceSummary = "窗口内事件 \(p.eventCount)、翻译 \(p.translateCount)、"
            + "词条 \(p.termCount)、难记候选 \(p.hardCandidateCount)、到期 \(p.dueCount)"
        return p
    }

    /// 接口 2：高频词（窗口内翻译次数 + 独立上下文门槛，冷启动防误判）
    func highFrequencyTerms(windowDays: Int? = 7, minContexts: Int64 = 1,
                            limit: Int = 50, now: Date = Date()) -> [TermState] {
        guard settings.retrievalEnabled else { return [] }
        let counts = windowTranslateCounts(start: windowStart(windowDays, now: now))
        return allStates()
            .compactMap { st -> TermState? in
                var copy = st
                copy.windowTranslateCount = counts[st.termID] ?? 0
                guard copy.windowTranslateCount > 0,
                      st.distinctContexts >= minContexts else { return nil }
                return copy
            }
            .sorted { $0.windowTranslateCount > $1.windowTranslateCount }
            .prefix(limit).map { $0 }
    }

    /// 接口 3：难记候选（弱信号标签 + difficulty 排序，非能力判定）
    func hardTerms(windowDays: Int? = 30, limit: Int = 50,
                   now: Date = Date()) -> [TermState] {
        guard settings.retrievalEnabled else { return [] }
        let start = windowStart(windowDays, now: now)
        return allStates()
            .filter {
                ($0.tags.contains("hard_candidate") || $0.difficulty >= 0.3)
                    && ($0.lastSeenAt?.timeIntervalSince1970 ?? 0) >= start
            }
            .sorted { $0.difficulty > $1.difficulty }
            .prefix(limit).map { $0 }
    }

    /// 接口 4：词条详情（状态 + 上下文分布 + 近期事件证据，不返上下文原文）
    func termDetail(termID: String) -> TermDetail? {
        guard settings.retrievalEnabled else { return nil }
        guard let row = (try? db.query(
            "SELECT * FROM term_state WHERE term_id = ?;",
            [.text(termID)]))?.first else { return nil }
        var detail = TermDetail(state: state(from: row))
        let ctxRows = (try? db.query(
            """
            SELECT app_context, count, last_seen_at FROM term_contexts
            WHERE term_id = ? ORDER BY count DESC LIMIT 20;
            """, [.text(termID)])) ?? []
        detail.contexts = ctxRows.map { r in
            (r["app_context"]?.stringValue ?? "",
             r["count"]?.intValue ?? 0,
             r["last_seen_at"]?.doubleValue.map { Date(timeIntervalSince1970: $0) })
        }
        let eventRows = (try? db.query(
            """
            SELECT action, source, occurred_at FROM behavior_events
            WHERE term_id = ? ORDER BY occurred_at DESC LIMIT 20;
            """, [.text(termID)])) ?? []
        detail.recentEvents = eventRows.compactMap { r in
            guard let at = r["occurred_at"]?.doubleValue else { return nil }
            return (r["action"]?.stringValue ?? "",
                    r["source"]?.stringValue ?? "",
                    Date(timeIntervalSince1970: at))
        }
        return detail
    }

    /// 接口 5：到期复习（V1 简单间隔 1/3/7/14 天，algorithm=simple；FSRS 阶段四）
    func dueReviews(limit: Int = 50, now: Date = Date()) -> [DueReview] {
        guard settings.retrievalEnabled else { return [] }
        return allStates()
            .compactMap { st -> DueReview? in
                guard st.translateCount >= 2 || st.distinctDays >= 2,
                      let last = st.lastSeenAt else { return nil }
                let intervalDays: Double
                switch st.translateCount {
                case ...1: intervalDays = 1
                case 2: intervalDays = 3
                case 3: intervalDays = 7
                default: intervalDays = 14
                }
                let next = last.addingTimeInterval(intervalDays * 86400)
                guard next <= now else { return nil }
                return DueReview(state: st, nextReviewAt: next)
            }
            .sorted { $0.nextReviewAt < $1.nextReviewAt }
            .prefix(limit).map { $0 }
    }

    /// 基础本地检索：词条文本 / 语言方向 / 时间窗口 / 频率 / 状态。
    func search(_ query: MemorySearchQuery, now: Date = Date()) -> [TermState] {
        guard settings.retrievalEnabled else { return [] }
        let counts = windowTranslateCounts(
            start: windowStart(query.windowDays, now: now))
        let dueIDs = Set(dueReviews(limit: 1000, now: now).map { $0.state.termID })
        // 语言方向过滤：窗口内存在该方向翻译事件的词条
        var directionIDs: Set<String>?
        if !query.sourceLang.isEmpty || !query.targetLang.isEmpty {
            let rows = (try? db.query(
                """
                SELECT DISTINCT term_id FROM behavior_events
                WHERE action = 'translate' AND occurred_at >= ?
                  AND (? = '' OR source_lang = ?)
                  AND (? = '' OR target_lang = ?);
                """,
                [.double(windowStart(query.windowDays, now: now)),
                 .text(query.sourceLang), .text(query.sourceLang),
                 .text(query.targetLang), .text(query.targetLang)])) ?? []
            directionIDs = Set(rows.compactMap { $0["term_id"]?.stringValue })
        }
        let needle = query.text.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return allStates()
            .compactMap { st -> TermState? in
                var copy = st
                copy.windowTranslateCount = query.windowDays == nil
                    ? st.translateCount : (counts[st.termID] ?? 0)
                if !needle.isEmpty, !st.lemma.contains(needle) { return nil }
                if copy.windowTranslateCount < max(1, query.minTranslateCount),
                   query.windowDays != nil || query.minTranslateCount > 0 {
                    // 带窗口时窗口内无翻译不返回；频率门槛按窗口计数
                    if copy.windowTranslateCount < query.minTranslateCount {
                        return nil
                    }
                    if query.windowDays != nil, copy.windowTranslateCount == 0 {
                        return nil
                    }
                }
                if let directionIDs, !directionIDs.contains(st.termID) {
                    return nil
                }
                switch query.status {
                case "all": break
                case "due":
                    if !dueIDs.contains(st.termID) { return nil }
                default:
                    if !st.tags.contains(query.status) { return nil }
                }
                return copy
            }
            .sorted {
                if $0.windowTranslateCount != $1.windowTranslateCount {
                    return $0.windowTranslateCount > $1.windowTranslateCount
                }
                return ($0.lastSeenAt ?? .distantPast)
                    > ($1.lastSeenAt ?? .distantPast)
            }
            .prefix(max(1, query.limit)).map { $0 }
    }
}

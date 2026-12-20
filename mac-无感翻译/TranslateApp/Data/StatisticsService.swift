import Foundation

/// Phase 3 统计闭环：所有翻译/朗读入口统一经此记录。
/// 原始事件 behavior_events 是唯一事实源；word_statistics 为可重算的派生聚合。
/// 写入走串行异步队列，不阻塞主线程；失败只记 lastError，绝不影响翻译主流程。

enum TextCategory: String, CaseIterable {
    case word, phrase, sentence, paragraph
    var eventType: BehaviorEventType {
        switch self {
        case .word: return .queryWord
        case .phrase: return .queryPhrase
        case .sentence: return .querySentence
        case .paragraph: return .queryParagraph
        }
    }
    var displayName: String {
        switch self {
        case .word: return "单词"
        case .phrase: return "短语"
        case .sentence: return "句子"
        case .paragraph: return "段落"
        }
    }
}

enum PlaybackKind: String {
    case original, translation
    var eventType: BehaviorEventType {
        self == .original ? .playOriginal : .playTranslation
    }
}

enum StatisticsRange: String, CaseIterable {
    case today, week, month, all
    var displayName: String {
        switch self {
        case .today: return "今日"
        case .week: return "本周"
        case .month: return "本月"
        case .all: return "累计"
        }
    }
    /// 本地时区范围起点；周以周一为始。累计返回 nil（不限）。
    func startDate(now: Date = Date(), calendar: Calendar = .current) -> Date? {
        switch self {
        case .all:
            return nil
        case .today:
            return calendar.startOfDay(for: now)
        case .month:
            return calendar.date(from: calendar.dateComponents([.year, .month], from: now))
        case .week:
            var cal = calendar
            cal.firstWeekday = 2 // 周一
            let comps = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now)
            return cal.date(from: comps)
        }
    }
}

struct PlayedWord {
    var text: String
    var count: Int64
}

struct StatisticsSummary {
    var translationCount: Int64 = 0
    var playOriginalCount: Int64 = 0
    var playTranslationCount: Int64 = 0
    var categoryCounts: [TextCategory: Int64] = [:]
    /// 语言方向分布，键如 "en->zh"（仅翻译事件）。
    var directionCounts: [String: Int64] = [:]
    /// 统计起始时间：首个真实事件时间；无事件为 nil。不伪造历史。
    /// 听过原文的词（词+次数，降序，随档位）
    var playedOriginalWords: [PlayedWord] = []
    /// 听过译文的词（词+次数，降序，随档位）
    var playedTranslationWords: [PlayedWord] = []
    var statisticsStartAt: Date?
    var isEmpty: Bool {
        translationCount == 0 && playOriginalCount == 0 && playTranslationCount == 0
    }
}

extension Notification.Name {
    /// 新统计事件写入后发出，统计页打开期间据此实时刷新
    static let statisticsDidChange = Notification.Name("com.pudding.wuganfanyi.statisticsDidChange")
}

final class StatisticsService {
    private let db: Database
    private let queue = DispatchQueue(label: "com.pudding.wuganfanyi.statistics")
    private(set) var lastError: String?

    init(_ db: Database) { self.db = db }

    // MARK: 分类与归一化

    /// 分类规则：段落=多句或>200字；句子=含句末标点或>=6词；
    /// 短语=2-5词或含空格短文本；单词=无空格且<=30字。
    /// 中文无空格：按字数分档（<=4 单词、<=12 短语、<=60 句子、其余段落），
    /// 含句末标点至少句子，多句为段落。
    static func classify(_ raw: String) -> TextCategory {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let sentenceEnders: Set<Character> = [".", "!", "?", "。", "！", "？", ";", "；"]
        let enderCount = text.filter { sentenceEnders.contains($0) }.count
        if text.count > 200 || enderCount >= 2 { return .paragraph }
        let words = text.split(whereSeparator: { $0.isWhitespace })
        let hasChinese = text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
        if hasChinese && words.count <= 1 {
            if enderCount >= 1 { return .sentence }
            switch text.count {
            case ...4: return .word
            case ...12: return .phrase
            case ...60: return .sentence
            default: return .paragraph
            }
        }
        if enderCount >= 1 || words.count >= 6 { return .sentence }
        if words.count >= 2 { return .phrase }
        return text.count <= 30 ? .word : .phrase
    }

    /// 归一化词形：去首尾空白、合并内部空白、小写。test/testing 不合并。
    static func normalizedForm(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .lowercased()
    }

    // MARK: 记录（异步入口，UI 调用）

    func recordTranslationSuccess(text: String, sourceLang: String,
                                  targetLang: String, entry: String) {
        queue.async { [weak self] in
            guard let self else { return }
            do {
                try self.recordTranslationSuccessSync(
                    text: text, sourceLang: sourceLang, targetLang: targetLang, entry: entry)
                NotificationCenter.default.post(name: .statisticsDidChange, object: nil)
            } catch { self.lastError = "\(error)" }
        }
    }

    func recordPlaybackSuccess(text: String, kind: PlaybackKind,
                               trigger: String, entry: String) {
        queue.async { [weak self] in
            guard let self else { return }
            do {
                try self.recordPlaybackSuccessSync(
                    text: text, kind: kind, trigger: trigger, entry: entry)
                NotificationCenter.default.post(name: .statisticsDidChange, object: nil)
            } catch { self.lastError = "\(error)" }
        }
    }

    /// 等待异步队列刷完（测试与退出前用）。
    func flushAndWait() { queue.sync {} }

    // MARK: 记录（同步核心，测试走真实入口函数）

    @discardableResult
    func recordTranslationSuccessSync(text: String, sourceLang: String,
                                      targetLang: String, entry: String,
                                      occurredAt: Date = Date()) throws -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let category = Self.classify(trimmed)
        let event = BehaviorEvent(
            type: category.eventType, text: trimmed, occurredAt: occurredAt,
            entry: entry, sourceLang: sourceLang, targetLang: targetLang,
            category: category.rawValue, trigger: "")
        return try writeEventWithForm(event)
    }

    @discardableResult
    func recordPlaybackSuccessSync(text: String, kind: PlaybackKind,
                                   trigger: String, entry: String,
                                   occurredAt: Date = Date()) throws -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let event = BehaviorEvent(
            type: kind.eventType, text: trimmed, occurredAt: occurredAt,
            entry: entry, sourceLang: "", targetLang: "",
            category: Self.classify(trimmed).rawValue, trigger: trigger)
        return try writeEventWithForm(event)
    }

    /// 解析/创建 lexeme+word_form（form_id 必填），同事务写事件并增量聚合。
    private func writeEventWithForm(_ event: BehaviorEvent) throws -> Bool {
        guard event.isValid else { return false }
        return try db.transactionReturning {
            let formID = try resolveFormID(for: event.text)
            let inserted = try db.execute(
                """
                INSERT OR IGNORE INTO behavior_events
                (id, type, text, form_id, sense_id, domain, source_app,
                 occurred_at, recorded_at, entry, source_lang, target_lang,
                 category, trigger)
                VALUES(?, ?, ?, ?, NULL, '', ?, ?, ?, ?, ?, ?, ?, ?);
                """,
                [.text(event.id), .text(event.type.rawValue), .text(event.text),
                 .text(formID), .text(event.sourceApp),
                 .double(event.occurredAt.timeIntervalSince1970),
                 .double(Date().timeIntervalSince1970),
                 .text(event.entry), .text(event.sourceLang),
                 .text(event.targetLang), .text(event.category),
                 .text(event.trigger)])
            guard inserted > 0 else { return false } // 同 ID 重复不重复计数
            try incrementAggregate(formID: formID, event: event)
            return true
        }
    }

    private func resolveFormID(for text: String) throws -> String {
        let form = Self.normalizedForm(text)
        let now = Date().timeIntervalSince1970
        _ = try db.execute(
            "INSERT OR IGNORE INTO lexemes(id, lemma, created_at) VALUES(?, ?, ?);",
            [.text(UUID().uuidString), .text(form), .double(now)])
        let lexemeID = try db.query("SELECT id FROM lexemes WHERE lemma = ?;",
                                    [.text(form)]).first?["id"]?.stringValue ?? ""
        _ = try db.execute(
            """
            INSERT INTO word_forms(id, lexeme_id, form, first_seen_at, last_seen_at)
            VALUES(?, ?, ?, ?, ?)
            ON CONFLICT(lexeme_id, form) DO UPDATE SET last_seen_at = excluded.last_seen_at;
            """,
            [.text(UUID().uuidString), .text(lexemeID), .text(form),
             .double(now), .double(now)])
        let formID = try db.query(
            "SELECT id FROM word_forms WHERE lexeme_id = ? AND form = ?;",
            [.text(lexemeID), .text(form)]).first?["id"]?.stringValue ?? ""
        // 词形关联不合并：testing/tested/tests 与已存在的 test 建立 inflection 关联
        for suffix in ["ing", "ed", "es", "s"] where form.hasSuffix(suffix) && form.count > suffix.count + 2 {
            let base = String(form.dropLast(suffix.count))
            if let baseID = try db.query(
                "SELECT id FROM word_forms WHERE form = ?;", [.text(base)]
            ).first?["id"]?.stringValue, baseID != formID {
                _ = try db.execute(
                    "INSERT OR IGNORE INTO word_form_relations(form_id, related_form_id, relation) VALUES(?, ?, 'inflection');",
                    [.text(formID), .text(baseID)])
                _ = try db.execute(
                    "INSERT OR IGNORE INTO word_form_relations(form_id, related_form_id, relation) VALUES(?, ?, 'inflection');",
                    [.text(baseID), .text(formID)])
            }
        }
        return formID
    }

    private func incrementAggregate(formID: String, event: BehaviorEvent) throws {
        let isQuery = event.type.isQuery
        let at = event.occurredAt.timeIntervalSince1970
        _ = try db.execute(
            """
            INSERT INTO word_statistics
            (form_id, query_count, play_original_count, play_translation_count,
             expand_count, example_count, copy_count, correction_count,
             first_query_at, last_query_at, updated_at)
            VALUES(?, ?, ?, ?, 0, 0, 0, 0, ?, ?, ?)
            ON CONFLICT(form_id) DO UPDATE SET
                query_count = query_count + excluded.query_count,
                play_original_count = play_original_count + excluded.play_original_count,
                play_translation_count = play_translation_count + excluded.play_translation_count,
                first_query_at = CASE
                    WHEN excluded.first_query_at IS NULL THEN first_query_at
                    WHEN first_query_at IS NULL THEN excluded.first_query_at
                    ELSE MIN(first_query_at, excluded.first_query_at) END,
                last_query_at = CASE
                    WHEN excluded.last_query_at IS NULL THEN last_query_at
                    WHEN last_query_at IS NULL THEN excluded.last_query_at
                    ELSE MAX(last_query_at, excluded.last_query_at) END,
                updated_at = excluded.updated_at;
            """,
            [.text(formID),
             .int(isQuery ? 1 : 0),
             .int(event.type == .playOriginal ? 1 : 0),
             .int(event.type == .playTranslation ? 1 : 0),
             isQuery ? .double(at) : .null,
             isQuery ? .double(at) : .null,
             .double(Date().timeIntervalSince1970)])
    }

    /// 聚合可由原始事件全量重算（与增量结果应一致）。
    func recomputeStatistics() throws {
        try EventCollector(db).recomputeStatistics()
    }

    // MARK: 查询

    func summary(range: StatisticsRange, now: Date = Date(),
                 calendar: Calendar = .current) -> StatisticsSummary {
        var result = StatisticsSummary()
        let start = range.startDate(now: now, calendar: calendar)
        let startValue = start?.timeIntervalSince1970 ?? 0
        let rows = (try? db.query(
            """
            SELECT
              SUM(CASE WHEN type IN ('query_word','query_phrase','query_sentence','query_paragraph') THEN 1 ELSE 0 END) AS q,
              SUM(CASE WHEN type = 'play_original' THEN 1 ELSE 0 END) AS po,
              SUM(CASE WHEN type = 'play_translation' THEN 1 ELSE 0 END) AS pt
            FROM behavior_events WHERE occurred_at >= ?;
            """, [.double(startValue)])) ?? []
        result.translationCount = rows.first?["q"]?.intValue ?? 0
        result.playOriginalCount = rows.first?["po"]?.intValue ?? 0
        result.playTranslationCount = rows.first?["pt"]?.intValue ?? 0

        let catRows = (try? db.query(
            """
            SELECT category, COUNT(*) AS c FROM behavior_events
            WHERE occurred_at >= ? AND type LIKE 'query_%' AND category != ''
            GROUP BY category;
            """, [.double(startValue)])) ?? []
        for row in catRows {
            if let cat = TextCategory(rawValue: row["category"]?.stringValue ?? "") {
                result.categoryCounts[cat] = row["c"]?.intValue ?? 0
            }
        }
        let dirRows = (try? db.query(
            """
            SELECT source_lang, target_lang, COUNT(*) AS c FROM behavior_events
            WHERE occurred_at >= ? AND type LIKE 'query_%'
              AND source_lang != '' AND target_lang != ''
            GROUP BY source_lang, target_lang;
            """, [.double(startValue)])) ?? []
        for row in dirRows {
            let key = "\(row["source_lang"]?.stringValue ?? "")->\(row["target_lang"]?.stringValue ?? "")"
            result.directionCounts[key] = row["c"]?.intValue ?? 0
        }
        result.playedOriginalWords = playedWords(type: "play_original", startValue: startValue)
        result.playedTranslationWords = playedWords(type: "play_translation", startValue: startValue)
        if let first = (try? db.query(
            "SELECT MIN(occurred_at) AS t FROM behavior_events;"))?.first?["t"]?.doubleValue {
            result.statisticsStartAt = Date(timeIntervalSince1970: first)
        }
        return result
    }

    /// 某类播放事件按词形聚合（事件写入时已关联 form_id），次数降序。
    private func playedWords(type: String, startValue: Double) -> [PlayedWord] {
        let rows = (try? db.query(
            """
            SELECT wf.form AS word, COUNT(*) AS c
            FROM behavior_events be
            JOIN word_forms wf ON wf.id = be.form_id
            WHERE be.occurred_at >= ? AND be.type = ?
            GROUP BY be.form_id, wf.form
            ORDER BY c DESC, MAX(be.occurred_at) DESC
            LIMIT 50;
            """, [.double(startValue), .text(type)])) ?? []
        return rows.compactMap { row in
            guard let word = row["word"]?.stringValue, !word.isEmpty else { return nil }
            return PlayedWord(text: word, count: row["c"]?.intValue ?? 0)
        }
    }
}

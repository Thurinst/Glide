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
    case today, week, month, last7Days, last30Days, last90Days, all
    var displayName: String {
        switch self {
        case .today: return "今日"
        case .week: return "本周"
        case .month: return "本月"
        case .last7Days: return "近7天"
        case .last30Days: return "近30天"
        case .last90Days: return "近90天"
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
        case .last7Days:
            return now.addingTimeInterval(-7 * 86400)
        case .last30Days:
            return now.addingTimeInterval(-30 * 86400)
        case .last90Days:
            return now.addingTimeInterval(-90 * 86400)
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
    /// 自动播放次数（单独记，不冒充手动点击）
    var autoPlayCount: Int64 = 0
    var categoryCounts: [TextCategory: Int64] = [:]
    /// 语言方向分布，键如 "en->zh"（仅翻译事件）。
    var directionCounts: [String: Int64] = [:]
    /// 统计起始时间：首个真实事件时间；无事件为 nil。不伪造历史。
    /// 听过原文的词（词+次数，降序，随档位；仅前
    /// StatisticsService.playedWordsDisplayLimit 个，统计页不全量展示历史）
    var playedOriginalWords: [PlayedWord] = []
    /// 当前时间窗口内听过原文的词条总数（distinct form），可大于展示数
    var playedOriginalTotal: Int64 = 0
    /// 听过译文的词（同上，仅前 N 个）
    var playedTranslationWords: [PlayedWord] = []
    /// 当前时间窗口内听过译文的词条总数（distinct form）
    var playedTranslationTotal: Int64 = 0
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
    /// 统计页每类「听过的词」最多展示个数；其余只报总数，
    /// 历史本体不在统计页全量罗列（越积越长且无分组价值）。
    static let playedWordsDisplayLimit = 20
    /// 单条展示文本上限（字符）：长句/段落截断省略，避免整句历史刷屏；
    /// 完整文本仍在历史/记忆面板可查，统计页只作概览。
    static let playedWordTextLimit = 60

    /// 主窗口自动/手动同文本去重窗（秒）。
    static let mainWindowDedupWindow: TimeInterval = 10
    /// 自动记录延迟确认窗（秒）：输入继续变化则中间态不入账。
    static let autoRecordConfirmDelay: TimeInterval = 2.5

    /// 一自动一手动才算同一次输入的重复计数。
    static func isAutoManualPair(_ a: String, _ b: String) -> Bool {
        (a == "auto" && b == "manual") || (a == "manual" && b == "auto")
    }

    /// 展示用截断：超限保留前 N 字符加省略号。
    static func truncatedPlayedWordText(_ text: String,
                                        maxCharacters: Int = playedWordTextLimit) -> String {
        guard text.count > maxCharacters else { return text }
        return String(text.prefix(maxCharacters)) + "…"
    }

    /// 列表标题：标注当前时间窗口与总数，截断时明示仅显示前 N。
    static func playedWordsTitle(_ name: String, range: StatisticsRange,
                                 shown: Int, total: Int64) -> String {
        if total > Int64(shown) {
            return "\(name)（\(range.displayName) · 共 \(total) 个，仅显示前 \(shown)）"
        }
        return "\(name)（\(range.displayName) · 共 \(total) 个）"
    }

    private let db: Database
    /// 隐私门（DataLayer 注入）：关闭采集/排除 App 时不写事件
    var settings: MemorySettings?
    /// L1 聚合回调（DataLayer 注入 MemoryService.recomputeTerm）
    var onTermEvent: ((String) throws -> Void)?
    /// 本次启动会话 ID（L0 session_id）
    let sessionID = UUID().uuidString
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
                                  targetLang: String, entry: String,
                                  translationText: String = "",
                                  engine: String = "", sourceApp: String = "",
                                  requestID: String = "", trigger: String = "manual") {
        queue.async { [weak self] in
            guard let self else { return }
            do {
                try self.recordTranslationSuccessSync(
                    text: text, sourceLang: sourceLang, targetLang: targetLang,
                    entry: entry, translationText: translationText,
                    engine: engine, sourceApp: sourceApp, requestID: requestID,
                    trigger: trigger)
                NotificationCenter.default.post(name: .statisticsDidChange, object: nil)
            } catch { self.lastError = "\(error)" }
        }
    }

    func recordPlaybackSuccess(text: String, kind: PlaybackKind,
                               trigger: String, entry: String,
                               sourceApp: String = "", lang: String = "") {
        queue.async { [weak self] in
            guard let self else { return }
            do {
                try self.recordPlaybackSuccessSync(
                    text: text, kind: kind, trigger: trigger, entry: entry,
                    sourceApp: sourceApp, lang: lang)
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
                                      occurredAt: Date = Date(),
                                      translationText: String = "",
                                      engine: String = "",
                                      sourceApp: String = "",
                                      requestID: String = "",
                                      trigger: String = "manual") throws -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if let settings, !settings.shouldCollect(appContext: sourceApp) {
            return false
        }
        let category = Self.classify(trimmed)
        let lemma = Self.normalizedForm(trimmed)
        // 主窗口短窗去重（口径 b）：同文本同方向同入口 10 秒内，
        // 自动与手动只计一次（先到者计，后到者不重复入账）；
        // 两次手动是主动重查、两次自动是中间态演进，均不在此拦截
        // （中间态由主窗口延迟确认防住，见 MainWindow pending 记录）。
        if entry == "main_window" || entry == "main_window_reverse" {
            let since = occurredAt.addingTimeInterval(-Self.mainWindowDedupWindow)
                .timeIntervalSince1970
            let prior = (try? db.query(
                """
                SELECT trigger FROM behavior_events
                WHERE entry = ? AND lemma = ? AND source_lang = ?
                  AND target_lang = ? AND occurred_at >= ?
                  AND type IN ('query_word','query_phrase',
                               'query_sentence','query_paragraph')
                ORDER BY occurred_at DESC LIMIT 1;
                """,
                [.text(entry), .text(lemma), .text(sourceLang),
                 .text(targetLang), .double(since)])) ?? []
            if let priorTrigger = prior.first?["trigger"]?.stringValue,
               Self.isAutoManualPair(priorTrigger, trigger) {
                return false
            }
        }
        let sentenceHash = MemoryService.sentenceHash(for: trimmed)
        let event = BehaviorEvent(
            id: requestID.isEmpty ? UUID().uuidString : requestID,
            type: category.eventType, text: trimmed, sourceApp: sourceApp,
            occurredAt: occurredAt,
            entry: entry, sourceLang: sourceLang, targetLang: targetLang,
            category: category.rawValue, trigger: trigger,
            requestID: requestID, sessionID: sessionID,
            windowID: entry == "main_window" || entry == "main_window_reverse"
                ? "main_window" : "popup",
            termID: MemoryService.termID(lemma: lemma, lang: sourceLang,
                                         category: category.rawValue,
                                         sentenceHash: sentenceHash),
            surface: trimmed, lemma: lemma, lang: sourceLang,
            sentenceHash: sentenceHash, appContext: sourceApp,
            translationText: translationText, engine: engine,
            result: "success")
        return try writeEventWithForm(event)
    }

    @discardableResult
    /// 朗读记录：manual=喇叭点击（点击即计），auto=自动播放（单独记不冒充点击）。
    func recordPlaybackSuccessSync(text: String, kind: PlaybackKind,
                                   trigger: String, entry: String,
                                   occurredAt: Date = Date(),
                                   sourceApp: String = "",
                                   lang: String = "") throws -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if let settings, !settings.shouldCollect(appContext: sourceApp) {
            return false
        }
        let category = Self.classify(trimmed)
        let lemma = Self.normalizedForm(trimmed)
        let sentenceHash = MemoryService.sentenceHash(for: trimmed)
        let event = BehaviorEvent(
            type: kind.eventType, text: trimmed, sourceApp: sourceApp,
            occurredAt: occurredAt,
            entry: entry, sourceLang: lang, targetLang: "",
            category: category.rawValue, trigger: trigger,
            sessionID: sessionID,
            windowID: entry.hasPrefix("main_window") ? "main_window" : "popup",
            termID: MemoryService.termID(lemma: lemma, lang: lang,
                                         category: category.rawValue,
                                         sentenceHash: sentenceHash),
            surface: trimmed, lemma: lemma, lang: lang,
            sentenceHash: sentenceHash, appContext: sourceApp,
            result: "success")
        return try writeEventWithForm(event)
    }

    /// 播放完成信号（额外学习信号，不替代点击计数）：didFinish 时记录。
    @discardableResult
    func recordPlaybackCompletedSync(text: String, kind: PlaybackKind,
                                     entry: String, durationMs: Int64,
                                     occurredAt: Date = Date(),
                                     sourceApp: String = "",
                                     lang: String = "") throws -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if let settings, !settings.shouldCollect(appContext: sourceApp) {
            return false
        }
        let category = Self.classify(trimmed)
        let lemma = Self.normalizedForm(trimmed)
        let sentenceHash = MemoryService.sentenceHash(for: trimmed)
        let event = BehaviorEvent(
            type: kind == .original ? .playOriginalCompleted
                                    : .playTranslationCompleted,
            text: trimmed, sourceApp: sourceApp, occurredAt: occurredAt,
            entry: entry, sourceLang: lang, targetLang: "",
            category: category.rawValue, trigger: "manual",
            sessionID: sessionID,
            windowID: entry.hasPrefix("main_window") ? "main_window" : "popup",
            termID: MemoryService.termID(lemma: lemma, lang: lang,
                                         category: category.rawValue,
                                         sentenceHash: sentenceHash),
            surface: trimmed, lemma: lemma, lang: lang,
            sentenceHash: sentenceHash, appContext: sourceApp,
            playDurationMs: durationMs, playCompleted: true,
            playThresholdMet: durationMs >= 2000, result: "success")
        return try writeEventWithForm(event)
    }

    func recordPlaybackCompleted(text: String, kind: PlaybackKind,
                                 entry: String, durationMs: Int64,
                                 sourceApp: String = "", lang: String = "") {
        queue.async { [weak self] in
            guard let self else { return }
            do {
                _ = try self.recordPlaybackCompletedSync(
                    text: text, kind: kind, entry: entry,
                    durationMs: durationMs, sourceApp: sourceApp, lang: lang)
                NotificationCenter.default.post(
                    name: .statisticsDidChange, object: nil)
            } catch { self.lastError = "\(error)" }
        }
    }

    /// 解析/创建 lexeme+word_form（form_id 必填），同事务写事件并增量聚合。
    private func writeEventWithForm(_ event: BehaviorEvent) throws -> Bool {
        guard event.isValid else { return false }
        let inserted: Bool = try db.transactionReturning {
            let formID = try resolveFormID(for: event.text)
            let changed = try db.execute(
                """
                INSERT OR IGNORE INTO behavior_events
                (id, type, text, form_id, sense_id, domain, source_app,
                 occurred_at, recorded_at, entry, source_lang, target_lang,
                 category, trigger, request_id, session_id, window_id,
                 source, action, term_id, surface, lemma, lang,
                 sentence_hash, app_context, play_duration_ms,
                 play_completed, play_threshold_met, translation_text,
                 engine, result)
                VALUES(?, ?, ?, ?, NULL, '', ?, ?, ?, ?, ?, ?, ?, ?,
                       ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                """,
                [.text(event.id), .text(event.type.rawValue), .text(event.text),
                 .text(formID), .text(event.sourceApp),
                 .double(event.occurredAt.timeIntervalSince1970),
                 .double(Date().timeIntervalSince1970),
                 .text(event.entry), .text(event.sourceLang),
                 .text(event.targetLang), .text(event.category),
                 .text(event.trigger), .text(event.requestID),
                 .text(event.sessionID), .text(event.windowID),
                 .text(event.source), .text(event.action),
                 .text(event.termID), .text(event.surface),
                 .text(event.lemma), .text(event.lang),
                 .text(event.sentenceHash), .text(event.appContext),
                 .int(event.playDurationMs),
                 .int(event.playCompleted ? 1 : 0),
                 .int(event.playThresholdMet ? 1 : 0),
                 .text(event.translationText), .text(event.engine),
                 .text(event.result)])
            // 同 request_id 重复执行（重试/重复回调）幂等，不重复计数；
            // 用户真实重复操作每次新 request_id，照常计数。
            guard changed > 0 else { return false }
            try incrementAggregate(formID: formID, event: event)
            return true
        }
        if inserted, !event.termID.isEmpty {
            // L1 聚合失败不回滚 L0 事实，记 lastError，可全量重算修复
            do { try onTermEvent?(event.termID) }
            catch { lastError = "L1聚合失败: \(error)" }
        }
        return inserted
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
             .int(event.type == .playOriginal && event.trigger == "manual" ? 1 : 0),
             .int(event.type == .playTranslation && event.trigger == "manual" ? 1 : 0),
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
              SUM(CASE WHEN type = 'play_original' AND trigger = 'manual' THEN 1 ELSE 0 END) AS po,
              SUM(CASE WHEN type = 'play_translation' AND trigger = 'manual' THEN 1 ELSE 0 END) AS pt,
              SUM(CASE WHEN type IN ('play_original','play_translation') AND trigger = 'auto' THEN 1 ELSE 0 END) AS ap
            FROM behavior_events WHERE occurred_at >= ?;
            """, [.double(startValue)])) ?? []
        result.translationCount = rows.first?["q"]?.intValue ?? 0
        result.playOriginalCount = rows.first?["po"]?.intValue ?? 0
        result.playTranslationCount = rows.first?["pt"]?.intValue ?? 0
        result.autoPlayCount = rows.first?["ap"]?.intValue ?? 0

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
        // 听过的词与上方计数共用同一时间窗口起点，随顶部档位同步过滤
        let original = playedWords(type: "play_original", startValue: startValue)
        result.playedOriginalWords = original.words
        result.playedOriginalTotal = original.total
        let translation = playedWords(type: "play_translation", startValue: startValue)
        result.playedTranslationWords = translation.words
        result.playedTranslationTotal = translation.total
        if let first = (try? db.query(
            "SELECT MIN(occurred_at) AS t FROM behavior_events;"))?.first?["t"]?.doubleValue {
            result.statisticsStartAt = Date(timeIntervalSince1970: first)
        }
        return result
    }

    /// 统计下钻明细（§4.10）：与四指标同一时间窗、同一事件表，
    /// 不新增计数口径。翻译=query 事件（原文/译文/入口/方向/时间）；
    /// 原文/译文朗读=手动点击按词聚合（次数+最近时间）；
    /// 自动朗读=trigger=auto 单独列表。限量返回，防长列表撑爆 UI。
    func drilldown(kind: StatisticsDrilldown, range: StatisticsRange,
                   limit: Int = 100, now: Date = Date(),
                   calendar: Calendar = .current) -> [DrilldownRow] {
        let startValue = range.startDate(now: now, calendar: calendar)?
            .timeIntervalSince1970 ?? 0
        let fmt = DateFormatter()
        fmt.dateFormat = "MM-dd HH:mm"
        func timeText(_ v: Double?) -> String {
            guard let v, v > 0 else { return "" }
            return fmt.string(from: Date(timeIntervalSince1970: v))
        }
        switch kind {
        case .translations:
            let rows = (try? db.query("""
                SELECT text, translation_text, entry, source_lang,
                       target_lang, occurred_at FROM behavior_events
                WHERE occurred_at >= ? AND type LIKE 'query_%'
                ORDER BY occurred_at DESC LIMIT \(limit);
                """, [.double(startValue)])) ?? []
            return rows.map { row in
                let text = row["text"]?.stringValue ?? ""
                let trans = row["translation_text"]?.stringValue ?? ""
                var parts: [String] = []
                if !trans.isEmpty {
                    parts.append(Self.truncatedPlayedWordText(trans))
                }
                let entry = row["entry"]?.stringValue ?? ""
                if !entry.isEmpty { parts.append(entry) }
                let dir = "\(row["source_lang"]?.stringValue ?? "")"
                    + "→\(row["target_lang"]?.stringValue ?? "")"
                if dir != "→" { parts.append(dir) }
                parts.append(timeText(row["occurred_at"]?.doubleValue))
                return DrilldownRow(
                    text: Self.truncatedPlayedWordText(text),
                    detail: parts.filter { !$0.isEmpty }
                        .joined(separator: " · "))
            }
        case .playOriginal, .playTranslation:
            let type = kind == .playOriginal
                ? "play_original" : "play_translation"
            let rows = (try? db.query("""
                SELECT wf.form AS word, COUNT(*) AS c,
                       MAX(be.occurred_at) AS last_at
                FROM behavior_events be
                JOIN word_forms wf ON wf.id = be.form_id
                WHERE be.occurred_at >= ? AND be.type = ?
                  AND be.trigger = 'manual'
                GROUP BY be.form_id, wf.form
                ORDER BY c DESC, last_at DESC LIMIT \(limit);
                """, [.double(startValue), .text(type)])) ?? []
            return rows.compactMap { row in
                guard let word = row["word"]?.stringValue,
                      !word.isEmpty else { return nil }
                return DrilldownRow(
                    text: Self.truncatedPlayedWordText(word),
                    detail: "\(row["c"]?.intValue ?? 0) 次 · 最近 "
                        + timeText(row["last_at"]?.doubleValue))
            }
        case .autoPlay:
            let rows = (try? db.query("""
                SELECT text, occurred_at FROM behavior_events
                WHERE occurred_at >= ?
                  AND type IN ('play_original','play_translation')
                  AND trigger = 'auto'
                ORDER BY occurred_at DESC LIMIT \(limit);
                """, [.double(startValue)])) ?? []
            return rows.map { row in
                DrilldownRow(
                    text: Self.truncatedPlayedWordText(
                        row["text"]?.stringValue ?? ""),
                    detail: timeText(row["occurred_at"]?.doubleValue))
            }
        }
    }

    /// 某类播放事件按词形聚合（事件写入时已关联 form_id），次数降序；
    /// 只取前 playedWordsDisplayLimit 个，并返回窗口内词条总数供标注。
    private func playedWords(type: String, startValue: Double)
        -> (words: [PlayedWord], total: Int64) {
        let total = (try? db.query(
            """
            SELECT COUNT(DISTINCT form_id) AS c FROM behavior_events
            WHERE occurred_at >= ? AND type = ? AND trigger = 'manual'
              AND form_id IS NOT NULL;
            """, [.double(startValue), .text(type)]))?.first?["c"]?.intValue ?? 0
        let rows = (try? db.query(
            """
            SELECT wf.form AS word, COUNT(*) AS c
            FROM behavior_events be
            JOIN word_forms wf ON wf.id = be.form_id
            WHERE be.occurred_at >= ? AND be.type = ? AND be.trigger = 'manual'
            GROUP BY be.form_id, wf.form
            ORDER BY c DESC, MAX(be.occurred_at) DESC
            LIMIT \(Self.playedWordsDisplayLimit);
            """, [.double(startValue), .text(type)])) ?? []
        let words = rows.compactMap { row -> PlayedWord? in
            guard let word = row["word"]?.stringValue, !word.isEmpty else { return nil }
            return PlayedWord(text: word, count: row["c"]?.intValue ?? 0)
        }
        return (words, total)
    }
}

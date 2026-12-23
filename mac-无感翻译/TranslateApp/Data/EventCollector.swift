import Foundation

/// 行为事件采集基础设施。
/// 规则：唯一 ID 去重、异步写入不阻塞划词主流程、失败重试、无效事件过滤、
/// 事件记录与统计聚合分离（聚合可重试、可由原始事件重算）。

enum BehaviorEventType: String, CaseIterable {
    case queryWord = "query_word"
    case queryPhrase = "query_phrase"
    case querySentence = "query_sentence"
    case queryParagraph = "query_paragraph"
    case playOriginal = "play_original"
    case playTranslation = "play_translation"
    case expandDetail = "expand_detail"
    case viewExample = "view_example"
    case favorite = "favorite"
    case unfavorite = "unfavorite"
    case copy = "copy"
    case correction = "correction"
    case detailOpen = "detail_open"
    case playOriginalCompleted = "play_original_completed"
    case playTranslationCompleted = "play_translation_completed"
    case dismiss = "dismiss"
    case reviewPass = "review_pass"
    case reviewFail = "review_fail"

    var isQuery: Bool {
        switch self {
        case .queryWord, .queryPhrase, .querySentence, .queryParagraph: return true
        default: return false
        }
    }
}

struct BehaviorEvent {
    let id: String
    let type: BehaviorEventType
    let text: String
    let formID: String?
    let senseID: String?
    let domain: String
    let sourceApp: String
    let occurredAt: Date
    // Phase 3 统计维度（v2 列，旧调用默认空，兼容）
    let entry: String
    let sourceLang: String
    let targetLang: String
    let category: String
    let trigger: String
    // V1 L0 补全字段（v3 列）
    let requestID: String
    let sessionID: String
    let windowID: String
    let source: String
    let action: String
    let termID: String
    let surface: String
    let lemma: String
    let lang: String
    let sentenceHash: String
    let appContext: String
    let playDurationMs: Int64
    let playCompleted: Bool
    let playThresholdMet: Bool
    let translationText: String
    let engine: String
    let result: String

    init(id: String = UUID().uuidString, type: BehaviorEventType, text: String = "",
         formID: String? = nil, senseID: String? = nil, domain: String = "",
         sourceApp: String = "", occurredAt: Date = Date(),
         entry: String = "", sourceLang: String = "", targetLang: String = "",
         category: String = "", trigger: String = "",
         requestID: String = "", sessionID: String = "", windowID: String = "",
         source: String = "", action: String = "", termID: String = "",
         surface: String = "", lemma: String = "", lang: String = "",
         sentenceHash: String = "", appContext: String = "",
         playDurationMs: Int64 = 0, playCompleted: Bool = false,
         playThresholdMet: Bool = false, translationText: String = "",
         engine: String = "", result: String = "") {
        self.id = id
        self.type = type
        self.text = text
        self.formID = formID
        self.senseID = senseID
        self.domain = domain
        self.sourceApp = sourceApp
        self.occurredAt = occurredAt
        self.entry = entry
        self.sourceLang = sourceLang
        self.targetLang = targetLang
        self.category = category
        self.trigger = trigger
        self.requestID = requestID.isEmpty ? id : requestID
        self.sessionID = sessionID
        self.windowID = windowID
        self.source = source.isEmpty ? Self.source(forEntry: entry) : source
        self.action = action.isEmpty ? Self.action(forType: type) : action
        self.termID = termID
        self.surface = surface.isEmpty ? text : surface
        self.lemma = lemma
        self.lang = lang.isEmpty ? sourceLang : lang
        self.sentenceHash = sentenceHash
        self.appContext = appContext.isEmpty ? sourceApp : appContext
        self.playDurationMs = playDurationMs
        self.playCompleted = playCompleted
        self.playThresholdMet = playThresholdMet
        self.translationText = translationText
        self.engine = engine
        self.result = result
    }

    /// 入口 entry -> V1 规范 source（五入口：selection/double_click/copy/screenshot/main_window）
    static func source(forEntry entry: String) -> String {
        switch entry {
        case "selection", "popup": return "selection"
        case "double_click": return "double_click"
        case "clipboard", "copy", "copy_auto", "copy_manual": return "copy"
        case "screenshot_ocr", "screenshot": return "screenshot"
        case "main_window", "main_window_reverse", "main_window_history": return "main_window"
        default: return entry
        }
    }

    static func action(forType type: BehaviorEventType) -> String {
        switch type {
        case .queryWord, .queryPhrase, .querySentence, .queryParagraph: return "translate"
        case .playOriginal: return "play_original"
        case .playTranslation: return "play_translation"
        case .playOriginalCompleted: return "play_completed_original"
        case .playTranslationCompleted: return "play_completed_translation"
        case .favorite: return "save"
        case .unfavorite, .dismiss: return "dismiss"
        case .copy: return "copy_result"
        case .correction: return "correct"
        case .expandDetail, .viewExample, .detailOpen: return "expand"
        case .reviewPass: return "review_pass"
        case .reviewFail: return "review_fail"
        }
    }

    /// 无效事件过滤：空 ID、未来时间（容忍 5 分钟时钟偏差）、查询类事件无文本。
    var isValid: Bool {
        if id.isEmpty { return false }
        if occurredAt.timeIntervalSinceNow > 300 { return false }
        switch type {
        case .queryWord, .queryPhrase, .querySentence, .queryParagraph:
            return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        default:
            return true
        }
    }
}

final class EventCollector {
    private let db: Database
    private let queue = DispatchQueue(label: "com.pudding.wuganfanyi.events")
    private var pending: [BehaviorEvent] = []
    private var flushing = false
    /// 测试与诊断用：最近一次落库失败原因。
    private(set) var lastError: String?

    init(_ db: Database) { self.db = db }

    /// 非阻塞上报：只入队，立即返回，绝不阻塞划词翻译主流程。
    func record(_ event: BehaviorEvent) {
        guard event.isValid else { return }
        queue.async { [weak self] in
            guard let self else { return }
            self.pending.append(event)
            self.flushLocked()
        }
    }

    /// 同步落库一批事件（测试与退出前刷盘用）。返回实际写入数（去重后）。
    @discardableResult
    func write(_ events: [BehaviorEvent]) throws -> Int {
        var inserted = 0
        let recordedAt = Date().timeIntervalSince1970
        try db.transaction {
            for e in events where e.isValid {
                inserted += try db.execute(
                    """
                    INSERT OR IGNORE INTO behavior_events
                    (id, type, text, form_id, sense_id, domain, source_app,
                     occurred_at, recorded_at, entry, source_lang, target_lang,
                     category, trigger, request_id, session_id, window_id,
                     source, action, term_id, surface, lemma, lang,
                     sentence_hash, app_context, play_duration_ms,
                     play_completed, play_threshold_met, translation_text,
                     engine, result)
                    VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?,
                           ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                    """,
                    [.text(e.id), .text(e.type.rawValue), .text(e.text),
                     e.formID.map(DBValue.text) ?? .null,
                     e.senseID.map(DBValue.text) ?? .null,
                     .text(e.domain), .text(e.sourceApp),
                     .double(e.occurredAt.timeIntervalSince1970),
                     .double(recordedAt), .text(e.entry), .text(e.sourceLang),
                     .text(e.targetLang), .text(e.category), .text(e.trigger),
                     .text(e.requestID), .text(e.sessionID), .text(e.windowID),
                     .text(e.source), .text(e.action), .text(e.termID),
                     .text(e.surface), .text(e.lemma), .text(e.lang),
                     .text(e.sentenceHash), .text(e.appContext),
                     .int(e.playDurationMs),
                     .int(e.playCompleted ? 1 : 0),
                     .int(e.playThresholdMet ? 1 : 0),
                     .text(e.translationText), .text(e.engine), .text(e.result)])
            }
        }
        return inserted
    }

    private func flushLocked(attempt: Int = 0) {
        guard !flushing, !pending.isEmpty else { return }
        flushing = true
        let batch = pending
        pending.removeAll()
        do {
            _ = try write(batch)
            lastError = nil
            flushing = false
            if !pending.isEmpty { flushLocked() }
        } catch {
            lastError = "\(error)"
            flushing = false
            // 失败重试：事件放回队首，退避后重试，最多 3 次；仍失败保留待下次上报时再试
            pending.insert(contentsOf: batch, at: 0)
            if attempt < 3 {
                let delay = pow(2.0, Double(attempt)) * 0.5
                queue.asyncAfter(deadline: .now() + delay) { [weak self] in
                    self?.flushLocked(attempt: attempt + 1)
                }
            }
        }
    }

    /// 等待队列刷完（测试用）。
    func flushAndWait(timeout: TimeInterval = 5) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let done = queue.sync { pending.isEmpty && !flushing }
            if done { return }
            Thread.sleep(forTimeInterval: 0.02)
        }
    }

    // MARK: 聚合（与记录分离，可重试、可重算）

    /// 由原始事件全量重算 word_statistics。聚合失败不影响事件本身。
    func recomputeStatistics() throws {
        try db.transaction {
            _ = try db.execute("DELETE FROM word_statistics;")
            _ = try db.execute(
                """
                INSERT INTO word_statistics
                (form_id, query_count, play_original_count, play_translation_count,
                 expand_count, example_count, copy_count, correction_count,
                 first_query_at, last_query_at, updated_at)
                SELECT form_id,
                    SUM(CASE WHEN type IN ('query_word','query_phrase','query_sentence','query_paragraph') THEN 1 ELSE 0 END),
                    SUM(CASE WHEN type = 'play_original' AND trigger = 'manual' THEN 1 ELSE 0 END),
                    SUM(CASE WHEN type = 'play_translation' AND trigger = 'manual' THEN 1 ELSE 0 END),
                    SUM(CASE WHEN type = 'expand_detail' THEN 1 ELSE 0 END),
                    SUM(CASE WHEN type = 'view_example' THEN 1 ELSE 0 END),
                    SUM(CASE WHEN type = 'copy' THEN 1 ELSE 0 END),
                    SUM(CASE WHEN type = 'correction' THEN 1 ELSE 0 END),
                    MIN(CASE WHEN type IN ('query_word','query_phrase','query_sentence','query_paragraph') THEN occurred_at END),
                    MAX(CASE WHEN type IN ('query_word','query_phrase','query_sentence','query_paragraph') THEN occurred_at END),
                    strftime('%s','now')
                FROM behavior_events
                WHERE form_id IS NOT NULL
                GROUP BY form_id;
                """)
        }
    }

    func eventCount(type: BehaviorEventType? = nil) -> Int64 {
        if let type {
            return (try? db.query("SELECT COUNT(*) AS c FROM behavior_events WHERE type = ?;",
                                  [.text(type.rawValue)]))?.first?["c"]?.intValue ?? 0
        }
        return (try? db.query("SELECT COUNT(*) AS c FROM behavior_events;"))?
            .first?["c"]?.intValue ?? 0
    }
}

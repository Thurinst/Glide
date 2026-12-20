import Foundation

/// SQLite Schema 定义。Schema Version 独立于 App Version。
/// 每次结构变更：currentVersion +1，新增 migrations[新版本]，禁止改已发布迁移。

enum Schema {
    static let currentVersion = 3

    static let migrations: [Int: [String]] = [
        1: v1,
        2: v2,
        3: v3,
    ]

    /// v2（Phase 3 统计闭环）：事件加入口/语言方向/分类/触发方式列，全部带默认值，
    /// 旧事件保留原样（新列为空），不伪造历史统计。
    private static let v2: [String] = [
        "ALTER TABLE behavior_events ADD COLUMN entry TEXT NOT NULL DEFAULT '';",
        "ALTER TABLE behavior_events ADD COLUMN source_lang TEXT NOT NULL DEFAULT '';",
        "ALTER TABLE behavior_events ADD COLUMN target_lang TEXT NOT NULL DEFAULT '';",
        "ALTER TABLE behavior_events ADD COLUMN category TEXT NOT NULL DEFAULT '';",
        "ALTER TABLE behavior_events ADD COLUMN trigger TEXT NOT NULL DEFAULT '';",
        "CREATE INDEX IF NOT EXISTS idx_events_category_time ON behavior_events(category, occurred_at);",
        "CREATE INDEX IF NOT EXISTS idx_events_entry_time ON behavior_events(entry, occurred_at);",
    ]

    /// v3（记忆系统 V1）：L0 事件补全字段 + L1 term_state/term_contexts +
    /// memory_points（承接 memory_candidates 后删旧表）+ 隐私排除表等。
    /// 旧事件只做可推导回填（source/action/surface/lemma/lang/app_context/request_id=id），
    /// 不伪造上下文与播放完成等未知事实（保持空/0）。
    private static let v3: [String] = [
        "ALTER TABLE behavior_events ADD COLUMN request_id TEXT NOT NULL DEFAULT '';",
        "ALTER TABLE behavior_events ADD COLUMN session_id TEXT NOT NULL DEFAULT '';",
        "ALTER TABLE behavior_events ADD COLUMN window_id TEXT NOT NULL DEFAULT '';",
        "ALTER TABLE behavior_events ADD COLUMN source TEXT NOT NULL DEFAULT '';",
        "ALTER TABLE behavior_events ADD COLUMN action TEXT NOT NULL DEFAULT '';",
        "ALTER TABLE behavior_events ADD COLUMN term_id TEXT NOT NULL DEFAULT '';",
        "ALTER TABLE behavior_events ADD COLUMN surface TEXT NOT NULL DEFAULT '';",
        "ALTER TABLE behavior_events ADD COLUMN lemma TEXT NOT NULL DEFAULT '';",
        "ALTER TABLE behavior_events ADD COLUMN lang TEXT NOT NULL DEFAULT '';",
        "ALTER TABLE behavior_events ADD COLUMN sentence_hash TEXT NOT NULL DEFAULT '';",
        "ALTER TABLE behavior_events ADD COLUMN context_text TEXT NOT NULL DEFAULT '';",
        "ALTER TABLE behavior_events ADD COLUMN app_context TEXT NOT NULL DEFAULT '';",
        "ALTER TABLE behavior_events ADD COLUMN play_duration_ms INTEGER NOT NULL DEFAULT 0;",
        "ALTER TABLE behavior_events ADD COLUMN play_completed INTEGER NOT NULL DEFAULT 0;",
        "ALTER TABLE behavior_events ADD COLUMN play_threshold_met INTEGER NOT NULL DEFAULT 0;",
        "ALTER TABLE behavior_events ADD COLUMN translation_text TEXT NOT NULL DEFAULT '';",
        "ALTER TABLE behavior_events ADD COLUMN engine TEXT NOT NULL DEFAULT '';",
        "ALTER TABLE behavior_events ADD COLUMN result TEXT NOT NULL DEFAULT '';",
        "ALTER TABLE behavior_events ADD COLUMN user_feedback TEXT NOT NULL DEFAULT '';",
        // 可推导回填：request_id 用事件 id（旧事件本就以 id 去重）
        "UPDATE behavior_events SET request_id = id WHERE request_id = '';",
        """
        UPDATE behavior_events SET source = CASE entry
            WHEN 'selection' THEN 'selection'
            WHEN 'double_click' THEN 'double_click'
            WHEN 'clipboard' THEN 'copy'
            WHEN 'copy' THEN 'copy'
            WHEN 'screenshot_ocr' THEN 'screenshot'
            WHEN 'screenshot' THEN 'screenshot'
            WHEN 'main_window' THEN 'main_window'
            WHEN 'main_window_reverse' THEN 'main_window'
            WHEN 'popup' THEN 'selection'
            ELSE entry END
        WHERE source = '';
        """,
        """
        UPDATE behavior_events SET action = CASE
            WHEN type LIKE 'query_%' THEN 'translate'
            WHEN type = 'play_original' THEN 'play_original'
            WHEN type = 'play_translation' THEN 'play_translation'
            WHEN type = 'favorite' THEN 'save'
            WHEN type = 'unfavorite' THEN 'dismiss'
            WHEN type = 'copy' THEN 'copy_result'
            WHEN type = 'correction' THEN 'correct'
            ELSE type END
        WHERE action = '';
        """,
        "UPDATE behavior_events SET surface = text WHERE surface = '';",
        "UPDATE behavior_events SET lemma = lower(trim(text)) WHERE lemma = '';",
        "UPDATE behavior_events SET lang = source_lang WHERE lang = '';",
        "UPDATE behavior_events SET app_context = source_app WHERE app_context = '';",
        "UPDATE behavior_events SET term_id = lower(trim(text)) || '|' || source_lang WHERE term_id = '';",
        // 查询/朗读事件本就在成功后记录，result 可推导；其余保持空不伪造
        "UPDATE behavior_events SET result = 'success' WHERE result = '' AND (type LIKE 'query_%' OR type LIKE 'play_%');",
        "CREATE UNIQUE INDEX IF NOT EXISTS idx_events_request ON behavior_events(request_id) WHERE request_id != '';",
        "CREATE INDEX IF NOT EXISTS idx_events_term_time ON behavior_events(term_id, occurred_at);",
        "CREATE INDEX IF NOT EXISTS idx_events_action_time ON behavior_events(action, occurred_at);",
        "CREATE INDEX IF NOT EXISTS idx_events_sentence ON behavior_events(sentence_hash);",
        "CREATE INDEX IF NOT EXISTS idx_events_app_time ON behavior_events(app_context, occurred_at);",
        "CREATE INDEX IF NOT EXISTS idx_events_source_time ON behavior_events(source, occurred_at);",
        // ---- L1 实体状态（由 L0 聚合，可全量重算）----
        """
        CREATE TABLE IF NOT EXISTS term_state (
            term_id TEXT PRIMARY KEY,
            kind TEXT NOT NULL DEFAULT 'word',
            lemma TEXT NOT NULL DEFAULT '',
            lang TEXT NOT NULL DEFAULT '',
            form_id TEXT,
            exposure_count INTEGER NOT NULL DEFAULT 0,
            translate_count INTEGER NOT NULL DEFAULT 0,
            requery_count INTEGER NOT NULL DEFAULT 0,
            play_original_click INTEGER NOT NULL DEFAULT 0,
            play_original_completed INTEGER NOT NULL DEFAULT 0,
            play_translation_click INTEGER NOT NULL DEFAULT 0,
            play_translation_completed INTEGER NOT NULL DEFAULT 0,
            auto_play_count INTEGER NOT NULL DEFAULT 0,
            save_count INTEGER NOT NULL DEFAULT 0,
            dismiss_count INTEGER NOT NULL DEFAULT 0,
            correct_count INTEGER NOT NULL DEFAULT 0,
            distinct_days INTEGER NOT NULL DEFAULT 0,
            distinct_contexts INTEGER NOT NULL DEFAULT 0,
            distinct_apps INTEGER NOT NULL DEFAULT 0,
            first_seen_at REAL,
            last_seen_at REAL,
            avg_requery_interval_h REAL NOT NULL DEFAULT 0,
            salience REAL NOT NULL DEFAULT 0,
            difficulty REAL NOT NULL DEFAULT 0,
            retention REAL NOT NULL DEFAULT 0,
            confidence REAL NOT NULL DEFAULT 0,
            tags TEXT NOT NULL DEFAULT '[]',
            updated_at REAL NOT NULL DEFAULT 0
        );
        """,
        "CREATE INDEX IF NOT EXISTS idx_term_state_lemma ON term_state(lemma, lang);",
        "CREATE INDEX IF NOT EXISTS idx_term_state_last ON term_state(last_seen_at);",
        """
        CREATE TABLE IF NOT EXISTS term_contexts (
            term_id TEXT NOT NULL,
            context_hash TEXT NOT NULL,
            app_context TEXT NOT NULL DEFAULT '',
            domain TEXT NOT NULL DEFAULT '',
            sense_id TEXT,
            count INTEGER NOT NULL DEFAULT 0,
            first_seen_at REAL NOT NULL DEFAULT 0,
            last_seen_at REAL NOT NULL DEFAULT 0,
            PRIMARY KEY (term_id, context_hash)
        );
        """,
        // ---- L2 记忆点（V1 只建表承接候选，提炼在阶段二）----
        """
        CREATE TABLE IF NOT EXISTS memory_points (
            memory_id TEXT PRIMARY KEY,
            term_id TEXT NOT NULL DEFAULT '',
            type TEXT NOT NULL DEFAULT '',
            summary TEXT NOT NULL DEFAULT '',
            evidence_event_ids TEXT NOT NULL DEFAULT '[]',
            confidence REAL NOT NULL DEFAULT 0,
            epistemic_status TEXT NOT NULL DEFAULT 'system_inference',
            trust_level TEXT NOT NULL DEFAULT '',
            scope TEXT NOT NULL DEFAULT 'global',
            domain_id TEXT NOT NULL DEFAULT '',
            status TEXT NOT NULL DEFAULT 'active',
            created_at REAL NOT NULL DEFAULT 0,
            last_reviewed_at REAL,
            next_review_at REAL
        );
        """,
        "CREATE INDEX IF NOT EXISTS idx_memory_points_term ON memory_points(term_id, status);",
        // memory_candidates 转入 memory_points 后删表，不双轨（B8 裁决）
        """
        INSERT OR IGNORE INTO memory_points
            (memory_id, term_id, type, summary, evidence_event_ids, confidence,
             epistemic_status, status, created_at)
        SELECT id, '', 'candidate:' || kind, content, source_event_ids, confidence,
               'system_inference',
               CASE WHEN status = 'accepted' THEN 'accepted' ELSE 'pending' END,
               created_at
        FROM memory_candidates;
        """,
        "DROP TABLE IF EXISTS memory_candidates;",
        """
        CREATE TABLE IF NOT EXISTS user_profile_snapshots (
            id TEXT PRIMARY KEY,
            window TEXT NOT NULL DEFAULT '',
            lang_level TEXT NOT NULL DEFAULT '',
            domains TEXT NOT NULL DEFAULT '[]',
            style TEXT NOT NULL DEFAULT '',
            speech_rate REAL NOT NULL DEFAULT 0,
            top_sources TEXT NOT NULL DEFAULT '[]',
            hard_types TEXT NOT NULL DEFAULT '[]',
            recent_topics TEXT NOT NULL DEFAULT '[]',
            confidence REAL NOT NULL DEFAULT 0,
            computed_at REAL NOT NULL DEFAULT 0,
            expires_at REAL NOT NULL DEFAULT 0
        );
        """,
        """
        CREATE TABLE IF NOT EXISTS review_schedule (
            term_id TEXT PRIMARY KEY,
            algorithm TEXT NOT NULL DEFAULT 'simple',
            next_review_at REAL NOT NULL DEFAULT 0,
            stability REAL NOT NULL DEFAULT 0,
            difficulty REAL NOT NULL DEFAULT 0,
            review_count INTEGER NOT NULL DEFAULT 0,
            fail_count INTEGER NOT NULL DEFAULT 0,
            updated_at REAL NOT NULL DEFAULT 0
        );
        """,
        """
        CREATE TABLE IF NOT EXISTS excluded_apps (
            app_context TEXT PRIMARY KEY,
            created_at REAL NOT NULL DEFAULT 0
        );
        """,
        // MCP 额度表随 schema 预建（阶段三启用，V1 不开放任何 MCP 服务）
        """
        CREATE TABLE IF NOT EXISTS client_quota (
            client_id TEXT NOT NULL,
            scope TEXT NOT NULL DEFAULT '',
            daily_limit INTEGER NOT NULL DEFAULT 0,
            used_today INTEGER NOT NULL DEFAULT 0,
            reset_at REAL NOT NULL DEFAULT 0,
            cost_cap_cny REAL NOT NULL DEFAULT 0,
            PRIMARY KEY (client_id, scope)
        );
        """,
    ]

    private static let v1: [String] = [
        // 元数据：术语库版本、个人记忆版本（缓存失效依据）、导入标记等
        """
        CREATE TABLE IF NOT EXISTS meta (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        );
        """,
        // ---- 词汇五层：Lexeme -> Word Form -> Sense(+POS) -> Context Instance ----
        """
        CREATE TABLE IF NOT EXISTS lexemes (
            id TEXT PRIMARY KEY,
            lemma TEXT NOT NULL,
            created_at REAL NOT NULL,
            UNIQUE(lemma)
        );
        """,
        """
        CREATE TABLE IF NOT EXISTS word_forms (
            id TEXT PRIMARY KEY,
            lexeme_id TEXT NOT NULL REFERENCES lexemes(id),
            form TEXT NOT NULL,
            first_seen_at REAL NOT NULL,
            last_seen_at REAL NOT NULL,
            UNIQUE(lexeme_id, form)
        );
        """,
        """
        CREATE TABLE IF NOT EXISTS parts_of_speech (
            id TEXT PRIMARY KEY,
            code TEXT NOT NULL UNIQUE,
            name TEXT NOT NULL DEFAULT ''
        );
        """,
        """
        INSERT OR IGNORE INTO parts_of_speech(id, code, name) VALUES
            ('pos-empty', '', '未标注'),
            ('pos-noun', 'noun', '名词'),
            ('pos-verb', 'verb', '动词'),
            ('pos-adjective', 'adjective', '形容词'),
            ('pos-adverb', 'adverb', '副词'),
            ('pos-pronoun', 'pronoun', '代词'),
            ('pos-preposition', 'preposition', '介词'),
            ('pos-conjunction', 'conjunction', '连词'),
            ('pos-interjection', 'interjection', '感叹词'),
            ('pos-determiner', 'determiner', '限定词'),
            ('pos-other', 'other', '其他');
        """,
        """
        CREATE TABLE IF NOT EXISTS senses (
            id TEXT PRIMARY KEY,
            form_id TEXT NOT NULL REFERENCES word_forms(id),
            pos_id TEXT NOT NULL REFERENCES parts_of_speech(id),
            sense_key TEXT NOT NULL DEFAULT '',
            domain TEXT NOT NULL DEFAULT '',
            gloss TEXT NOT NULL DEFAULT '',
            UNIQUE(form_id, pos_id, sense_key, domain)
        );
        """,
        """
        CREATE TABLE IF NOT EXISTS word_form_relations (
            form_id TEXT NOT NULL REFERENCES word_forms(id),
            related_form_id TEXT NOT NULL REFERENCES word_forms(id),
            relation TEXT NOT NULL,
            PRIMARY KEY (form_id, related_form_id, relation)
        );
        """,
        """
        CREATE TABLE IF NOT EXISTS context_instances (
            id TEXT PRIMARY KEY,
            sense_id TEXT REFERENCES senses(id),
            history_id TEXT,
            before_text TEXT NOT NULL DEFAULT '',
            after_text TEXT NOT NULL DEFAULT '',
            app_name TEXT NOT NULL DEFAULT '',
            created_at REAL NOT NULL
        );
        """,
        // ---- 行为事件：append-only 原始事实，唯一 ID 去重 ----
        """
        CREATE TABLE IF NOT EXISTS behavior_events (
            id TEXT PRIMARY KEY,
            type TEXT NOT NULL,
            text TEXT NOT NULL DEFAULT '',
            form_id TEXT REFERENCES word_forms(id),
            sense_id TEXT REFERENCES senses(id),
            domain TEXT NOT NULL DEFAULT '',
            source_app TEXT NOT NULL DEFAULT '',
            occurred_at REAL NOT NULL,
            recorded_at REAL NOT NULL
        );
        """,
        "CREATE INDEX IF NOT EXISTS idx_events_type_time ON behavior_events(type, occurred_at);",
        "CREATE INDEX IF NOT EXISTS idx_events_form ON behavior_events(form_id);",
        // ---- 派生统计：可由事件全量重算 ----
        """
        CREATE TABLE IF NOT EXISTS word_statistics (
            form_id TEXT PRIMARY KEY REFERENCES word_forms(id),
            query_count INTEGER NOT NULL DEFAULT 0,
            play_original_count INTEGER NOT NULL DEFAULT 0,
            play_translation_count INTEGER NOT NULL DEFAULT 0,
            expand_count INTEGER NOT NULL DEFAULT 0,
            example_count INTEGER NOT NULL DEFAULT 0,
            copy_count INTEGER NOT NULL DEFAULT 0,
            correction_count INTEGER NOT NULL DEFAULT 0,
            first_query_at REAL,
            last_query_at REAL,
            updated_at REAL NOT NULL
        );
        """,
        """
        CREATE TABLE IF NOT EXISTS word_learning_status (
            form_id TEXT PRIMARY KEY REFERENCES word_forms(id),
            status TEXT NOT NULL DEFAULT 'unseen',
            favorite INTEGER NOT NULL DEFAULT 0,
            updated_by TEXT NOT NULL DEFAULT 'system',
            updated_at REAL NOT NULL
        );
        """,
        // ---- 历史（承接旧 history.json 导入，content_hash 防重复导入）----
        """
        CREATE TABLE IF NOT EXISTS translation_history (
            id TEXT PRIMARY KEY,
            content_hash TEXT NOT NULL UNIQUE,
            original TEXT NOT NULL,
            translation TEXT NOT NULL,
            source_lang TEXT NOT NULL DEFAULT '',
            target_lang TEXT NOT NULL DEFAULT '',
            engine TEXT NOT NULL DEFAULT '',
            favorite INTEGER NOT NULL DEFAULT 0,
            created_at REAL NOT NULL
        );
        """,
        "CREATE INDEX IF NOT EXISTS idx_history_created ON translation_history(created_at);",
        // ---- 领域 / 术语 / 纠错 / 偏好 ----
        """
        CREATE TABLE IF NOT EXISTS domains (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL UNIQUE,
            is_custom INTEGER NOT NULL DEFAULT 0,
            enabled INTEGER NOT NULL DEFAULT 1
        );
        """,
        """
        CREATE TABLE IF NOT EXISTS glossary (
            id TEXT PRIMARY KEY,
            term TEXT NOT NULL,
            translation TEXT NOT NULL,
            domain TEXT NOT NULL DEFAULT '',
            note TEXT NOT NULL DEFAULT '',
            priority INTEGER NOT NULL DEFAULT 0,
            is_abbreviation INTEGER NOT NULL DEFAULT 0,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL,
            UNIQUE(term, domain)
        );
        """,
        """
        CREATE TABLE IF NOT EXISTS corrections (
            id TEXT PRIMARY KEY,
            original TEXT NOT NULL,
            wrong_translation TEXT NOT NULL DEFAULT '',
            correct_translation TEXT NOT NULL,
            context TEXT NOT NULL DEFAULT '',
            created_at REAL NOT NULL
        );
        """,
        """
        CREATE TABLE IF NOT EXISTS user_preferences (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL,
            source TEXT NOT NULL DEFAULT 'user',
            updated_at REAL NOT NULL
        );
        """,
        // ---- 记忆候选与长期记忆（可信度三级）----
        """
        CREATE TABLE IF NOT EXISTS memory_candidates (
            id TEXT PRIMARY KEY,
            kind TEXT NOT NULL,
            content TEXT NOT NULL,
            confidence REAL NOT NULL DEFAULT 0,
            source_event_ids TEXT NOT NULL DEFAULT '[]',
            status TEXT NOT NULL DEFAULT 'pending',
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL
        );
        """,
        """
        CREATE TABLE IF NOT EXISTS memory_records (
            id TEXT PRIMARY KEY,
            kind TEXT NOT NULL,
            content TEXT NOT NULL,
            trust_level TEXT NOT NULL,
            confidence REAL NOT NULL DEFAULT 1,
            source_ref TEXT NOT NULL DEFAULT '',
            history TEXT NOT NULL DEFAULT '[]',
            auto_update INTEGER NOT NULL DEFAULT 1,
            use_count INTEGER NOT NULL DEFAULT 0,
            created_at REAL NOT NULL,
            last_used_at REAL,
            updated_at REAL NOT NULL
        );
        """,
        "CREATE INDEX IF NOT EXISTS idx_memory_kind ON memory_records(kind);",
        // ---- 翻译缓存：Key 含八要素哈希，版本变更自然失效 ----
        """
        CREATE TABLE IF NOT EXISTS translation_cache (
            cache_key TEXT PRIMARY KEY,
            original TEXT NOT NULL,
            result TEXT NOT NULL,
            created_at REAL NOT NULL,
            last_used_at REAL NOT NULL
        );
        """,
    ]
}

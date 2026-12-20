import Foundation

/// SQLite Schema 定义。Schema Version 独立于 App Version。
/// 每次结构变更：currentVersion +1，新增 migrations[新版本]，禁止改已发布迁移。

enum Schema {
    static let currentVersion = 2

    static let migrations: [Int: [String]] = [
        1: v1,
        2: v2,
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

# 数据模型设计（Phase 1，2026-12-19）

存储：SQLite（结构化与高频检索）+ Markdown 摘要（可读导出）。
位置：~/Library/Application Support/无感翻译/TranslationMemory/
（memory.db + MEMORY.md / PROFILE.md / PREFERENCES.md / GLOSSARY.md /
CORRECTIONS.md / CONTEXTS.md + history/ 月度摘要）。
旧 history.json 首次启动导入 translation_history，原文件保留不删。

## 设计原则（行为统计是数据系统，不是计数器）

- behavior_events 是 append-only 原始事实表：只记真实发生的事件，不做推断、不改写。
- 所有统计（次数、频率、领域分布、学习状态信号）都由事件聚合派生，可重算、可溯源。
- 收藏状态与收藏事件分开：状态在 word_learning_status，事件在 behavior_events。
- 播放事件只在实际播放成功后写入，区分原文/译文、英/中。
- 单词维度按「词形 + 词性 + 词义」统计；test/testing 经 word_forms 关联不合并。
- 记忆候选与长期记忆分开：候选带置信度与来源事件引用，用户确认或达到规则后才提炼；
  用户纠错与明确偏好直接入长期记忆且最高优先级。

## 表结构（要点）

behavior_events：id, type（query_word/query_phrase/query_sentence/play_original/
play_translation/expand_detail/view_example/favorite/unfavorite/copy/correction/
detail_open）, word_id 可空, text, sense_id 可空, domain 可空, source_app 可空,
result_ref 可空, created_at。索引：created_at、type、word_id。

words：id, form（原始词形）, lemma（词典原形）, pos, sense_key, domain,
first_seen_at, last_seen_at。唯一键：form+pos+sense_key。
word_forms：word_id, related_word_id, relation（inflection/derived/synonym/antonym）。
word_statistics（派生缓存，可重算）：word_id, query_count, play_original_count,
play_translation_count, expand_count, example_count, copy_count, correction_count,
first_query_at, last_query_at, updated_at。
word_learning_status：word_id, status（unseen/first_seen/learning/mastered）,
favorite（0/1 当前状态）, updated_by（user/system/test）, updated_at。

translation_history：id, original, translation, source_lang, target_lang, engine,
context 可空（仅用户开启上下文采集时）, created_at。承接旧 JSON 导入。
translation_contexts：id, history_id, before_text, after_text, app_name, created_at
（隐私开关控制，默认不采集）。

glossary：id, term, translation, domain, note, priority, is_abbreviation,
created_at, updated_at。唯一键：term+domain（支持同名多义）。
corrections：id, original, wrong_translation 可空, correct_translation, context 可空,
created_at。用户纠错，最高优先级。
user_preferences：key, value, source（user/inferred）, updated_at。
memory_candidates：id, kind（preference/domain/term/learning）, content, confidence,
source_event_ids, status（pending/accepted/rejected）, created_at。
memory_records：id, kind, content, source（user/correction/inferred）, confidence,
auto_update（0/1）, use_count, created_at, last_used_at。
domains：id, name, is_custom, enabled。用户多选领域与自定义关键词。

## 迁移与备份

schema_version 表管理版本；每次迁移写迁移脚本并在 TEST_PLAN 补兼容用例；
导出为 zip（memory.db + Markdown 摘要 + glossary CSV）；导入校验版本后合并，
冲突以用户明确数据（纠错/术语/偏好）优先。删除记忆须真删并可验证。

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


## 工程约束补充（2026-12-19）

### 记忆可信度
memory_records 增加 trust_level（user_specified / user_confirmed / auto_inferred）、
confidence、source_ref、history（修改历史 JSON）；memory_candidates 达到置信度
或频率规则才可提炼为 auto_inferred 记忆；auto_inferred 永不覆盖 user_specified。
用户可关闭自动提炼（user_preferences: auto_memory_enabled）。

### 隐私授权
user_preferences 独立键：context_read_enabled（默认关）、context_store_enabled、
context_send_enabled、memory_distill_enabled。上下文实例仅在 read 开启时采集，
仅在 store 开启时落库，仅在 send 开启时可进入第三方请求。

### 删除一致性
删除记忆：删 memory_records 行 → 重生成 Markdown 摘要 → 清相关缓存 →
删检索索引条目 → 校验检索无命中。删除全部历史数据：另删 behavior_events、
word_statistics、translation_history、translation_contexts。导出/备份文件
不在删除范围内，UI 明确提示。

### 事件可靠性
behavior_events.id 为 UUID 唯一键，重复上报 INSERT OR IGNORE 去重；
occurred_at（发生时间）与 recorded_at（入库时间）分列；聚合任务独立运行、
失败可重试，word_statistics 可由事件全量重算；无效事件进日志不入统计。

### 缓存隔离
translation_cache：cache_key = hash(原文+语言方向+上下文+领域+术语库版本+
个人记忆版本+模式+Provider/模型配置)；glossary_version 与 memory_version
为单调递增计数，术语或记忆变更时递增，旧缓存自然失效。

### 词汇模型
lexemes（词条）→ word_forms（词形，含 test/testing 各自统计）→
senses（词义，含词性）→ context_instances（上下文实例，关联历史与事件）。
统计与记忆关联一律用稳定 ID（lexeme_id / form_id / sense_id）。

### 版本独立
schema_version 表独立于 App Version；迁移前备份 memory.db，
兼容性检查失败或迁移失败时回滚备份并提示。

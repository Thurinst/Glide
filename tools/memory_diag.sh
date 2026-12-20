#!/bin/bash
# 无感翻译记忆 V1 只读诊断：只 SELECT，sqlite3 -readonly 打开，不改库。
# 用法:
#   ./memory_diag.sh events [条数=20]        最近事件
#   ./memory_diag.sh term <lemma或term_id>   单词条 L1 明细 + 该词最近事件
#   ./memory_diag.sh counts                  各 source/action 计数 + 表行数
# 环境变量 MEMORY_DB 可覆盖库路径（默认 App 数据目录）。
set -euo pipefail
DB="${MEMORY_DB:-$HOME/Library/Application Support/无感翻译/TranslationMemory/memory.db}"
[ -f "$DB" ] || { echo "库不存在: $DB" >&2; exit 1; }
command -v sqlite3 >/dev/null || { echo "缺 sqlite3" >&2; exit 1; }
q() { sqlite3 -readonly -header -column "$DB" "$1"; }

case "${1:-events}" in
  events)
    N="${2:-20}"; case "$N" in *[!0-9]*) echo "条数须为数字" >&2; exit 1;; esac
    q "SELECT id AS event_id, request_id,
              datetime(occurred_at,'unixepoch','localtime') AS time,
              source, action, term_id, result, trigger, engine
       FROM behavior_events ORDER BY occurred_at DESC LIMIT $N;"
    ;;
  term)
    [ $# -ge 2 ] || { echo "用法: $0 term <lemma或term_id>" >&2; exit 1; }
    T=$(printf "%s" "$2" | sed "s/'/''/g")
    echo "== L1 term_state =="
    q "SELECT term_id, lemma, lang, exposure_count, translate_count, requery_count,
              play_original_click, play_original_completed,
              play_translation_click, play_translation_completed,
              auto_play_count, save_count, dismiss_count, correct_count,
              distinct_days, distinct_contexts, distinct_apps,
              datetime(first_seen_at,'unixepoch','localtime') AS first_seen,
              datetime(last_seen_at,'unixepoch','localtime') AS last_seen,
              avg_requery_interval_h, salience, difficulty, retention, confidence, tags
       FROM term_state WHERE lemma='$T' OR term_id='$T';"
    echo "== term_contexts（独立上下文）=="
    q "SELECT context_hash, app_context, domain, count,
              datetime(last_seen_at,'unixepoch','localtime') AS last_seen
       FROM term_contexts WHERE term_id IN
         (SELECT term_id FROM term_state WHERE lemma='$T' OR term_id='$T')
       ORDER BY last_seen_at DESC;"
    echo "== 该词最近 20 条事件（与 L1 对账）=="
    q "SELECT id AS event_id, request_id,
              datetime(occurred_at,'unixepoch','localtime') AS time,
              source, action, trigger, play_completed, result
       FROM behavior_events
       WHERE lemma='$T' OR term_id='$T'
       ORDER BY occurred_at DESC LIMIT 20;"
    ;;
  counts)
    echo "== source × action =="
    q "SELECT source, action, trigger, COUNT(*) AS n FROM behavior_events
       GROUP BY source, action, trigger ORDER BY source, action;"
    echo "== 表行数 =="
    q "SELECT 'behavior_events' t, COUNT(*) n FROM behavior_events
       UNION ALL SELECT 'term_state', COUNT(*) FROM term_state
       UNION ALL SELECT 'term_contexts', COUNT(*) FROM term_contexts
       UNION ALL SELECT 'translation_history', COUNT(*) FROM translation_history;"
    ;;
  *) echo "用法: $0 events [n] | term <lemma> | counts" >&2; exit 1;;
esac

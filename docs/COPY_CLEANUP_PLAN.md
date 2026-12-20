# 旧 copy 历史数据清理方案（只读评估）

> 状态：**只读评估，未删任何数据**。等用户批准方案后再执行。
> 评估方式：代码与数据结构核查（本机无用户真实库，实际条数须在用户 Mac 上用
> `tools/memory_diag.sh counts` 及本文 §7 只读 SQL 实测后填入对账表）。
> 背景：隐私修复前「复制翻译」默认开启，后台普通复制会触发翻译并写入
> history.json 与记忆事件；修复只阻止未来采集，存量需单独清理。

## 1. source=copy 数据分布（代码核查结论）

### 1.1 behavior_events（L0，SQLite memory.db）

- `source='copy'` 由 `entry IN ('clipboard','copy')` 映射（Schema v3 回填 +
  EventCollector.source(forEntry:)）。
- **混同警告**：`entry='copy'` 同时来自两个入口，无法区分：
  1. 后台剪贴板监听自动触发（main.swift checkClipboard，隐私问题本体）；
  2. 用户手动 ⌥D「翻译剪贴板/当前选中」（SelectionMonitor
     translateClipboardOrSelection，source:"copy"）——这是用户主动行为。
  两者事件字段无区别标记。按 source='copy' 全删会误删手动 ⌥D 记录；
  只能靠 app_context / 时间 / 文本内容人工甄别，或接受一并清理（须用户裁决）。
- copy 翻译的自动朗读事件（autoSpeak 开时）entry='copy'、
  action='play_translation'、trigger='auto'，同属待清理。
- 注意 `type='copy'` / `action='copy_result'` 是「复制译文」按钮事件类型，
  与入口 copy 无关（当前无生产写入点），清理条件不要误伤。

### 1.2 history.json（~/Library/Application Support/无感翻译/history.json）

- **无 entry/source 字段**（HistoryRecord 只有
  id/source(原文)/translation/engine/date/favorite/sourceLang/targetLang）。
- copy 入口与划词/双击/截图共用同一写入路径（main.swift translateText
  成功后 HistoryStore.add），且 add 按原文去重（同原文新记录覆盖旧记录）。
- 因此 history.json 中 copy 记录**不能凭自身字段识别**，只能与
  behavior_events 按「原文文本 + 时间邻近」交叉比对推定；同一原文曾被
  多入口翻译过的，归属不确定。
- favorite=true 的记录是用户主动收藏，默认保留（即使原文最初来自 copy）。
- 上限 500 条滚动淘汰，早期 copy 记录可能已被自然挤出。

### 1.3 translation_history（SQLite）

- 仅由旧 history.json 一次性导入（importLegacyJSON，meta 标记幂等），
  同样无来源字段，归属判定同 1.2。日常翻译不写此表。

### 1.4 L1 聚合（term_state / term_contexts / word_statistics）

- term_state、term_contexts 由 behavior_events 全量/增量重算
  （MemoryService.recomputeTerm / recomputeAllTerms），**混合聚合**：
  同一 term_id 的计数可能同时含 copy 与其他入口事件，聚合行本身
  不带来源拆分，无法直接扣减——必须删事件后重算。
- word_statistics 同理（EventCollector/StatisticsService
  recomputeStatistics 全量重算）。
- lexemes/word_forms 是词形字典（翻译成功时建），删 copy 事件后可能
  留下无事件引用的孤儿词形；无原文句子内容，敏感性低，可保留或随
  重算后清理孤儿（可选）。
- memory_points（L2）V1 未提炼，仅承接旧候选；evidence_event_ids
  若引用被删事件，须同步清理或置失效。review_schedule、
  user_profile_snapshots V1 基本无数据，执行前查行数确认。
- translation_cache 含原文→译文缓存，copy 文本可能在内；缓存无来源
  字段。deleteTerm/deleteAllMemory 已采用整表清空缓存的做法，
  本次建议同样整表清（缓存可再生，无用户数据损失）。

### 1.5 来源不明确、不能安全删除的数据

| 数据 | 原因 | 处置 |
|---|---|---|
| entry='' / source='' 的旧事件 | Phase 3 前无入口字段，v3 回填后仍为空 | 保留，不删 |
| history.json 无事件佐证的记录 | 无来源字段，比对无命中 | 保留 |
| 同原文多入口混合的 history 记录 | 去重覆盖，归属不确定 | 默认保留，用户逐条确认后可删 |
| favorite=true 记录 | 用户主动收藏 | 保留 |
| 手动 ⌥D 的 copy 事件 | 与自动 copy 混同（1.1） | 见 §2 裁决项 |

## 2. 清理范围与保留范围（待批准）

**拟清理**
1. behavior_events 中 source='copy' 的全部事件（含 auto 朗读事件）。
   ⚠️ 裁决项：这会一并删手动 ⌥D 记录。若不接受，备选为仅删
   app_context 命中敏感/排除 App 或用户指定时间段内的 copy 事件，
   其余逐条人工确认。
2. history.json 中与 copy 事件「原文相同 + 时间差 ≤ 60 秒」且
   favorite=false 的记录（高置信匹配）。
3. translation_history 中同规则匹配的记录。
4. translation_cache 整表清空（可再生）。
5. memory_points 中 evidence 仅引用被删事件的行（若有）。

**保留**
- 其他入口（selection/double_click/screenshot/main_window）全部事件与历史。
- 来源不明旧事件、无佐证 history 记录、收藏记录。
- glossary / corrections / user_preferences / excluded_apps 等用户显式数据。
- lexemes/word_forms 词形字典（可选清孤儿，默认保留）。

## 3. L1 重算

删事件后依次执行（均已有现成实现，无需新代码路径）：
1. `MemoryService.recomputeAllTerms()`：重算全部 term_state/term_contexts，
   并自动删除无事件残留的聚合行（纯 copy 词条随之消失，混合词条计数回落）。
2. `StatisticsService.recomputeStatistics()`：重算 word_statistics。
3. `meta.bumpVersion("memory_version")` 使缓存/导出失效；
   .md 记忆文件重新导出覆盖（删除同步，规格要求）。
4. 执行载体建议：App 内一次性维护动作或离线脚本二选一，批准后定；
   全程单事务，失败回滚。

**无法重算的数据**：deleteHistory 曾保留的 L1 聚合若其 L0 已删，
重算会将其清掉——这正是期望结果（无事件支撑的聚合不应保留敏感词条名）。
term_state.lemma 本身含原文词形，纯 copy 敏感词条靠重算删除；
若用户此前用过「删除历史」保留了 L1，须在本次一并核查
term_state 中无对应事件的行并清理。

## 4. 备份与恢复

执行前（App 退出状态下）：
1. 整目录备份 `~/Library/Application Support/无感翻译/`
   （含 history.json 与 TranslationMemory/memory.db*，注意 WAL 文件
   memory.db-wal/-shm 须一并复制，或先正常退出 App 使其 checkpoint）。
2. 或用现有 Database.backup() 在线备份 + verifyBackup 完整性校验；
   history.json 单独复制一份带时间戳副本。
3. 备份保留至用户验收通过后再由用户决定删除（备份本身含敏感原文，
   不得长期留存、不得外传）。

恢复：退出 App → 用备份覆盖数据目录 → 启动核对。恢复会回到清理前
状态（含 copy 数据），仅作误操作兜底。

## 5. 清理前后对账

执行前后各跑一遍 §7 只读 SQL，填表核对（预期差值 = 拟清理量）：

| 项 | 清理前 | 清理后 | 预期 |
|---|---|---|---|
| behavior_events 总数 | | | 减 copy 事件数 |
| source='copy' 事件 | | | 0 |
| 其他 source 事件 | | | 不变 |
| source='' 旧事件 | | | 不变 |
| history.json 条数 | | | 减高置信匹配数 |
| history 收藏数 | | | 不变 |
| term_state 行数 | | | 减纯 copy 词条数 |
| translation_cache | | | 0 |
| PRAGMA integrity_check | ok | ok | ok |

另抽查：任选 3 个混合词条，清理后 translate_count 应等于其非 copy
事件数（memory_diag.sh term 对账）。

## 6. 执行顺序（批准后）

1. 用户 Mac 上跑 §7 只读统计，确认实际分布与裁决项（§2⚠️）。
2. 备份（§4）并校验。
3. 单事务删事件/历史匹配项/缓存 → 重算 L1/统计 → bump version。
4. 重新导出 .md 记忆。
5. 对账（§5）+ 五入口冒烟 + P0 回归。
6. 报告结果，备份去留由用户决定。

## 7. 只读核查 SQL（用户 Mac 上执行，不改数据）

```bash
DB="$HOME/Library/Application Support/无感翻译/TranslationMemory/memory.db"
sqlite3 -readonly "$DB" "
SELECT source, action, trigger, COUNT(*) n FROM behavior_events
GROUP BY source, action, trigger ORDER BY source, action;"
sqlite3 -readonly "$DB" "
SELECT COUNT(*) copy_events,
       COUNT(DISTINCT term_id) copy_terms,
       MIN(datetime(occurred_at,'unixepoch','localtime')) first_copy,
       MAX(datetime(occurred_at,'unixepoch','localtime')) last_copy
FROM behavior_events WHERE source='copy';"
sqlite3 -readonly "$DB" "
SELECT app_context, COUNT(*) n FROM behavior_events
WHERE source='copy' GROUP BY app_context ORDER BY n DESC;"
sqlite3 -readonly "$DB" "
SELECT COUNT(*) unknown_source FROM behavior_events WHERE source='';"
sqlite3 -readonly "$DB" "
SELECT COUNT(*) orphan_term_state FROM term_state
WHERE term_id NOT IN (SELECT DISTINCT term_id FROM behavior_events
                      WHERE term_id != '');"
python3 -c "import json,pathlib; p=pathlib.Path.home()/'Library/Application Support/无感翻译/history.json'; r=json.loads(p.read_text()); print('history', len(r), 'favorites', sum(x.get('favorite',False) for x in r))"
```

## 8. 结论

- copy 事件在 L0 可精确识别（source='copy'），但与手动 ⌥D 混同，
  全删与否须用户裁决。
- history.json / translation_history 无来源字段，只能高置信匹配清理，
  不确定的一律保留，不擅自删。
- L1 混合聚合靠删后全量重算解决，现成实现齐备，无需改 Schema。
- 本评估未删除、未修改任何数据。

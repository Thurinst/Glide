# 无感翻译记忆系统 V2 设计规格（MEMORY_V2_DESIGN）— 唯一有效规格

状态：设计收口版，待用户明确批准第一阶段开发。整合 MEMORY_SYSTEM_DESIGN、MCP_DESIGN、用户四层记忆规格、10 项缺口、15 项审核、8 项收口意见；旧定义已合并修订入正文，无附录覆盖。只设计、未编码；P0 安全独立验收；未经批准不发布 2.3.0。

## 0. 已裁决口径（不再待拍板）
1. 朗读计数定版（用户原始需求不可改）：手动点原文喇叭 `click_original+1`、译文喇叭 `click_translation+1`，立即停止也保留；自动播放单独记 `auto_play` 不冒充点击；`completed_count`（完成/达阈值）仅额外学习信号，不得替代点击数。
2. MCP 传输：远程 Streamable HTTP 优先（云端 Agent 无法用 localhost/stdio），stdio 保留本地；同一核心服务双传输。协议能力与客户端实际能力严格区分（§12.3）。
3. 推断为弱信号（§4）；真实次数不被去重吞掉（§2.1）。

## 1. 总体架构
四层：L0 原始事件（事实）→ L1 实体状态（聚合）→ L2 记忆点（可解释摘要）→ L3 画像/偏好（窗口+置信度）。记忆反哺翻译（§9）；MCP 是权限受控投影+翻译服务+少量反馈（§12），不是记忆本体。现有 18 表复用：behavior_events→L0；lexemes/word_forms/parts_of_speech/senses/word_form_relations→L1 骨架；word_statistics/word_learning_status→L1 扩展；context_instances→语境；memory_candidates/memory_records→L2；user_preferences/domains/glossary/corrections→L3/术语/纠错；translation_history/cache/meta 沿用。

## 2. L0 原始事件日志
append-only、不可变（删除走 §7）。字段：event_id(UUID)、request_id（逻辑请求幂等键）、ts/recorded_at 双时间、session_id/window_id、source(selection/double_click/copy/screenshot/main_window/mcp:<client>)、action(translate/play_original/play_translation/retranslate/save/dismiss/correct/review_pass/review_fail/copy_result/expand)、term_id、surface/lemma/lang/target_lang、sentence_hash、context_text（本地、默认不外传、敏感 App 不采）、app_context、play_duration_ms/play_completed/play_threshold_met（≥80% 或 ≥2s 取小）、translation_text/engine、result(success/failed/cancelled)、user_feedback(JSON)、trigger(manual/auto)。
### 2.1 计数唯一口径表
| 计数 | 定义 | 去重 |
|---|---|---|
| 原始事件数 | L0 行数，事实 | 仅同 request_id 重复执行（网络重试/重复回调/异常重复写）幂等 |
| 主动翻译次数 | 每次用户主动触发成功翻译 +1；10 分钟内同词 5 次即 5 次 | 不去重 |
| 原文朗读点击 | 手动点原文喇叭 +1 | 不去重 |
| 译文朗读点击 | 手动点译文喇叭 +1 | 不去重 |
| 自动播放 | trigger=auto 播放次数 | 单独记，不入点击 |
| 播放完成 | 手动播放完成/达阈值 | 学习信号 |
| 学习有效样本 | 推断用加权样本，短时重复可降权 | 不改事实与真实次数 |
| 独立上下文数 | distinct context_hash | — |
自动刷新/重展示历史不产生新事件。

## 3. Schema（v3 迁移）
3.1 behavior_events 加列（带默认值不伪造历史）：request_id, session_id, window_id, source(entry 映射), action(type 映射), term_id, surface, lemma, sentence_hash, context_text, app_context(source_app 映射), play_duration_ms, play_completed, play_threshold_met, trigger, recorded_at, translation_text, result, user_feedback。索引 (term_id,ts),(action,ts),(sentence_hash),(request_id unique),(app_context,ts)。
3.2 L1 `term_state`：term_id PK, kind, lemma, lang, exposure/translate/play_original_click/play_original_completed/play_translation_click/play_translation_completed/requery/save/dismiss/correct 计数, distinct_days/contexts/apps, first/last_seen_at, avg_requery_interval_h, salience/difficulty/retention/confidence, tags(JSON), updated_at。词键 lemma+lang（sense 最小单位）；句键 sentence_hash+lang；OCR 归一化后哈希、原文留 surface。`term_contexts`(term_id,context_hash,app_context,domain,sense_id,count,first/last)。
3.3 L2 `memory_points`：memory_id, term_id, type, summary, evidence_event_ids, confidence, epistemic_status(observed_fact/system_inference/user_confirmed/user_correction), trust_level, scope(global|domain|context), domain_id, status(active/superseded/downgraded), created/last_reviewed/next_review_at。仅关键事件生成（首次/重复查询/跨天再查/收藏/纠错/复习失败）。
3.4 L3 `user_profile_snapshots`：window, lang_level, domains, style, speech_rate, top_sources, hard_types, recent_topics, confidence, computed/expires_at；显式偏好存 user_preferences 最高优先。
3.5 新增表：term_state, term_contexts, memory_points, user_profile_snapshots, review_schedule, mcp_audit_log, mcp_subscriptions, digest_queue, excluded_apps, sync_outbox, client_quota(client_id,scope,daily_limit,used_today,reset_at,cost_cap_cny)。memory_candidates 废弃：迁移时已有行转 memory_points(type=candidate,epistemic_status=system_inference)后删表，不双轨。
### 3.6 迁移与回滚实际机制
迁移前：完整性检查(PRAGMA integrity_check)+备份文件（带时间戳、校验 SHA）+磁盘空间预检（≥库大小 2 倍+50MB，不足中止并提示不迁移）。迁移在单事务内执行、记录 schema_version 与迁移日志；中断（崩溃/断电）靠事务回滚+启动时检测未完成标记自动恢复备份。数据库损坏：只读打开抢救导出、提示用户、用最近备份恢复并明示数据损失范围，不静默新建空库冒充。旧版本兼容：新列带默认值、旧版 App 打开新库只读降级并提示升级，不写坏数据。回滚：恢复 v2 备份后，迁移后新增事件从 L0 导出文件重放导入（append-only 可重放），新增数据不丢；回滚须用户确认并先导出。迁移失败 App 降级运行（翻译可用、记忆只读），不阻塞主流程。

## 4. 推断规则（弱信号，统一口径）
行为仅弱信号：反复查询≠不会、听原文≠发音困难、听译文≠理解困难、久未查≠已掌握、跨 App≠难度高、收藏≠认可译文、复制≠最终采用。每条记忆标 epistemic_status 四分；推断不伪装事实；证据不足保持 unknown 不打标签；标签带置信度与证据数。
弱信号组合（仅提高候选置信度，不直接判定）：跨天再查+多次听原文→候选「可能发音/记忆困难」；多次听译文+再译→候选「可能释义不确定」；7 天 ≥3 App 或 ≥5 句→「近期高发」（事实统计非能力推断）；久未查仅标「待观察」不标已掌握，已掌握须复习验证或用户标记；收藏/纠错→高关注（事实）；查完 ≤3s 忽略→误触降权（权重 0.1）。

## 5. 分数公式（启发式，须校准）
salience/difficulty/retention/confidence 为初始经验权重非科学结论：逐项定义业务含义、数据来源、权重依据、缺失中性处理、冷启动贝叶斯收缩、极端封顶、错误推断可纠正、以用户确认/纠正为标签回测校准、权重经真实反馈迭代。retention/difficulty 不等同 FSRS 参数；无真实复习数据不宣称掌握记忆能力，相关标签降级「待观察」。
记 D 独立天数、C 独立上下文、A 独立 App、R 再查、S 收藏、K 纠错、F 复习失败、w=exp(-Δt/30)：
salience=clamp(.30·log1p(R)/log1p(10)+.20·min(C,5)/5+.15·min(A,3)/3+.20·S+.15·w)；difficulty=clamp(.35·跨天再查率+.25·min(听原文completed,5)/5+.20·min(F,3)/3+.20·(1-间隔归一化))；retention=exp(-Δt/max(1,stability))；confidence=clamp(.4·min(D,5)/5+.3·min(C,4)/4+.3·证据归一化)，显式确认/纠正=1.0，纯推断封顶 0.85。衰减只降权不删。

## 6. 写入流程
先写 L0（异步、request_id 幂等、失败重试不阻塞翻译）→聚合 L1（增量+每日全量校验）→关键事件 L2→定期 L3。同词不同上下文保留关系；真实重复操作不去重（§2.1）。dedup_key=request_id 仅防同一逻辑请求重复写入（幂等），不合并用户主动翻译次数、不改事实计数。

## 7. 删除与匿名化
级联删 L0（或匿名化保留聚合须用户选）、L1、L2、复习、向量、缓存失效、memory_version 递增；MCP 下次拉取收 tombstone。二次确认，先提示导出。

## 8. 检索排序
结构化过滤+向量相似（第四阶段；此前词面/lemma 降级）+时间衰减+salience/confidence。优先 L1/L2 摘要，证据按需展开，默认不返 context 全文。

## 9. 记忆反哺翻译与完整调用链
请求→语言/上下文识别→词条语境检索→相关性排序→冲突处理→筛选→构建请求→模型翻译→结果校验→事件记录→记忆更新→反馈学习。评分=匹配×语境×领域×可信度×衰减；强约束（确认术语「必须」）/弱提示（「倾向」）/不注入；上限 8 条/600 字；缓存 Key 含 memory_version。AI 引擎提示词注入；Google/DeepL 不支持，仅确认术语译后替换（整词边界+领域匹配+冲突不替换，禁字符串替换冒充语境）。防污染：推断永不强约束、上下文优先、频率封顶、模型输出不回写为正确、纠正一票否决 superseded。检索超时/无命中降级现路径。
纠错机制：确认/纠正/否定/撤销/改领域/改语境/设全局/限领域，带 scope+domain_id（regression 汽车=回归测试、统计=回归分析不全局覆盖）；撤销恢复旧记忆并失效缓存。缓存一致性：纠正/改术语/删记忆/改偏好/改领域/撤销/置信度范围变化同事务递增 memory_version 并失效缓存；并发乐观校验冲突重试一次后报错。

## 10. 冲突与消歧
优先级：显式纠正>收藏/复习反馈>行为推断>模型自动。sense 为单位语境选义，选不准并列；同形异义 pos+sense_key 分开；OCR 低置信标 ocr_uncertain 不入高发，纠正后合并留证据链。记忆点同 term+type 合并证据，冲突降权 superseded 不删。

## 10.1 信任枚举统一映射
唯一枚举 epistemic_status：observed_fact/system_inference/user_confirmed/user_correction。旧 trust_level 映射：inferred→system_inference、adopted→observed_fact(adopted=true)、specified→user_confirmed；memories_used.source 同映射输出 confirmed/adopted/inferred 仅为展示别名。纠正=user_correction 最高。
纠正 scope 可计算定义：global=全部；domain=domain_id 相等；context=context_hash 相等（context_hash=hash(sentence_hash+app_context)，两者组合），匹配不到不生效。
## 11. 隐私与六开关
本地优先；敏感 App 黑名单作用于采集/存储/检索/注入/导出/MCP/第三方模型发送（采集端拦截）；剪贴板不自动读；OCR 本地、context 脱敏；原始上下文默认不外传。六独立开关：关闭采集/关闭检索/关闭注入/关闭 MCP/删除历史/删除记忆，互不替代。默认静默记录，digest 呈现价值，复习推送主动开启。OCR 默认（可改）：现用 Apple Vision VNRecognizeTextRequest 本地识别，截图不上传云端；识别后文本按翻译引擎发送，敏感 App 截图不采。六开关矩阵：关采集→不写新事件、已有记忆保留可查；关检索→翻译/MCP 不查记忆、统计保留；关注入→可检索展示但不进 prompt/MCP 翻译不注入；关 MCP→远程/stdio 全拒、本地不受影响；删历史→删 L0 与历史、L1 聚合保留匿名；删记忆→级联全删（§7）。

## 12. MCP 接口
传输远程 Streamable HTTP(HTTPS) 优先、stdio 本地保留；同一核心服务。翻译工具复用 App 统一业务逻辑，外部 Agent 不得自查记忆拼接。
Resources：memory://profile、vocab/stats?window=7d、vocab/hard?limit=50、vocab/due、context/recent（脱敏）。
Tools：translate_text(scope=translate；输入 text≤5000,source_lang?,target_lang?,context?,domain_hint?,idempotency_key 必填,client_id；输出 translation,detected_lang,engine,memories_used[{term,applied_translation,confidence,source}],quota,request_id；超时30s；来源 entry=mcp:<client> 与个人统计分离；消耗用户引擎额度，设置页每客户端日额度/费用上限，超限 QUOTA_EXCEEDED）、translate_with_context（合并为 context 参数，别名兼容）、lookup_term、query_memory、get_term_detail、get_high_frequency_terms、get_hard_terms、get_due_reviews、get_user_preferences(preferences.read)、record_feedback(feedback.write)、subscribe_memory_digest(subscription.write)。返回带 confidence/evidence_summary/last_updated/memory_version，默认不返原文上下文。
### 12.1 工程规范
分页 cursor+limit(20/100)；排序 sort；错误码 invalid_argument/unauthorized/forbidden/not_found/rate_limited/conflict/quota_exceeded/internal 统一结构；超时服务端10s（翻译30s）；重试仅幂等；record_feedback 幂等键防重复计数；限流 60/min 读、10/min 写；版本协商；JSON Schema 严格校验；审计日志不记原文；并发乐观锁 conflict。
### 12.2 权限与授权（协议≠客户端能力）
五 scope：translate/memory.read/feedback.write/preferences.read/subscription.write，逐客户端授权可撤销。`requires_user_approval` 只是返回标注，不是授权本身；服务端独立校验 token+scope，写操作须可验证授权（OAuth/短期 token/API key 绑定 scope+客户端），无有效授权一律拒绝。外部反馈默认待确认，不信 Agent 自称用户已确认，App 内确认后才升高可信。默认不开放全量历史/原始上下文/API Key/Keychain/数据库/删除清空/系统配置。安全：TLS1.2+、文件权限600、租户隔离、保留24月可调、导出删除自助、审批失败降级只读、不暴露本地 SQLite/无认证 HTTP、不强制付费服务器、隧道优先。
### 12.3 客户端能力状态（分别标记不混用）
| 客户端 | 状态 |
|---|---|
| ChatGPT | 文档支持远程 MCP（Streamable HTTP/SSE、OAuth、Secure MCP Tunnel、写默认确认；套餐口径官方页不一致）— 待实际验证，实施前直读官方页复核 |
| Claude Code | 文档支持 stdio+远程 HTTP（OAuth/header）— 待实际验证 |
| Muse | 远程 HTTP 架构适配；审批机制不假设 — 未验证 |
无一标记「实际验证通过」，验证后更新本表。

### 12.4 默认决策（可改，唯一开发者确认后生效）
1. 远程部署默认：Secure MCP Tunnel/等价隧道优先，不直曝本地端口、不强制自托管付费服务器；认证 OAuth 优先、短期 token/API key 兜底绑定 scope+client；MCP 进程与 App 解耦，MCP 宕机 App 本地翻译完全不受影响（独立进程、超时降级）。
2. Scope 唯一套：translate/memory.read/feedback.write/preferences.read/subscription.write；translate_text 归 translate。
3. 工具定版：translate_text(可选 context，translate_with_context 为废弃别名)、lookup_term(get_term_detail 别名)、query_memory、get_high_frequency_terms、get_hard_terms、get_due_reviews、get_user_preferences(get_translation_preferences 废弃别名)、record_feedback、subscribe_memory_digest。
4. 朗读计数已裁决见 §0.1。
5. OCR 本地 Vision 不上传（§11）。
6. MCP 事件写 L0 标 source=mcp:<client>，默认不入个人 L1/L2 学习统计，单独统计、设置可开关纳入。
补充：每工具 JSON Schema 随 V2 接口冻结附示例；evidence_summary ≤120 字、不含上下文原文、脱敏；跨天再查率=跨天再查次数/总查询，间隔归一化=min(avg_interval_h,720)/720；测试集每类≥20 例、用户标注预期；v3 迁移预计 <1 分钟（万级事件）、不停机、单事务无双写；translate_text 限流单独 30/min+日额度 client_quota；术语形态匹配整词边界+复数/时态/词性形态表、冲突不替换；A/B 词条分桶、每桶≥200 次查询或 4 周；首次授权 App 内弹窗列 scope、用户勾选批准、token 本地生成只显示一次。
## 13. 多端同步与成本
日均100事件≈36MB/年，context 截断500字；每日聚合；向量仅 L1/L2 千级（第四阶段）；冷热分层90天；离线 sync_outbox；事件 append-only 合并、状态重算、纠正时间戳优先；换设备加密导出/云同步（第五阶段）。

## 14. 用户可控界面
记忆面板：总览、词条详情证据、删除/纠正/标记已掌握、按 App 排除、六开关、导出、清空二次确认、推送开关、MCP 授权管理与调用日志。

## 15. 冷启动
前1–2周体验不降；高发需 D≥2 或 C≥3、难记需跨天再查；分数收缩、confidence 低不强注入；digest 满7天或事件≥50 首发。

## 16. 复习调度
V1/V2 get_due_reviews 用简单间隔规则（last_seen+1/3/7/14 天且跨天再查过）返回，标注 algorithm=simple；V3 起 FSRS 优先（不规则间隔更准）、SM-2 回退；next_review_at 由 FSRS 算；失败回写 review_fail、difficulty 上调、stability 减半、更新 L2；成功拉长。默认关。

## 17. Digest
digest+限频（默认周报）+用户同意；Agent 轮询优先，通知后置；订阅需授权。

## 18. 正式开发计划（唯一一套）
| 阶段 | 范围 | 依赖 | 验收 | 禁止提前 | 确认节点 |
|---|---|---|---|---|---|
| V1 | 事件日志+L1 状态+五 MCP 读接口(profile/high_frequency/hard_terms/term_detail/due_reviews)+记忆面板基础+删除/关闭；MCP 翻译工具不在 V1 | P0 验收、Schema v3 | §19 矩阵本地入口全过、质量测试集双指标 | MCP、向量、推送、同步 | 用户批准开工；完成停等验收 |
| 二 | 记忆提炼、领域偏好、冲突处理、管理界面、.md 记忆层（§26） | 一的事件质量 | 纠错 scope、面板六开关 | 远程 MCP、复习 | 阶段确认 |
| 三 | MCP 只读+翻译服务、受控反馈 | 一统一服务、二冲突规则、客户端验证 | §19 MCP 行、越权/幂等用例 | 主动推送、跨设备 | 阶段确认 |
| 四 | 高级学习、复习调度、向量、主动推送 | 真实复习数据 | FSRS 回写、digest 指标 | — | 阶段确认 |
| 五 | 远程同步跨设备 | 三鉴权与同步协议 | 冲突合并、换设备恢复 | — | 阶段确认 |

## 19. 真实业务链路验收矩阵（端到端，禁手工塞库/模拟事件冒充）
每入口真实操作后逐项核：事件写入、词条关联、词义关联、统计展示、朗读点击、重复查询、时间窗口归属。
| 入口 | 事件 | 词条 | 词义 | 统计 | 朗读 | 重复 | 窗口 |
|---|---|---|---|---|---|---|---|
| 划词 | source=selection | form 关联 | sense 可空标注 | 今日+1 | 点喇叭各+1 | 再查+1不去重 | 本地时区当日 |
| 双击 | double_click | 同上 | 同上 | +1 | 同上 | 同上 | 同上 |
| 复制 | copy | 同上 | 同上 | +1 | 同上 | 同上 | 同上 |
| 截图OCR | screenshot | OCR归一化关联 | 低置信标uncertain | +1 | 同上 | 同上 | 同上 |
| 主窗口 | main_window | 同上 | 同上 | +1 | 主窗口喇叭+1 | 同上 | 同上 |
| MCP | mcp:<client> | 同上 | 同上 | 外部统计分离 | 不适用 | 幂等键防重 | 同上 |
另：翻译质量测试集（汽车/IVI/软件/日常/同形异义/跨领域/纠正译法/OCR错误/无记忆/冲突/双向），每例记原文/上下文/无记忆/有记忆/检索/注入/预期/干扰/改善；预期命中率与干扰率双指标，不要求基线译错，注入证明≠质量提升。
基础用例：播放未完成不计 completed 但点击计 click；跨天再查；跨 App 高发；OCR 误识别；删除级联；MCP 越权；feedback 幂等；脱敏；冷启动不推；审批降级不落库。

## 20. 评估实验
基线先测、4周观察：重复查询率相对降15%、编辑率降10%、digest 打开≥30%、推送接受≥20%、复习完成≥40%、纠错率降、关闭比例<2%不升、MCP 成功≥99% P95<800ms。A/B 注入开/关对照，防污染组单看纠错率。

## 21. P0 交互安全独立验收
故障事实：连按 ⌥S 遮罩叠加失控；核心两条已真机验证（重复 ⌥S 无效、Esc 随时取消）。新增功能红线：不阻塞系统输入/主线程、不无限建窗口任务、不无限重试、无无法退出状态、可取消超时、异常安全降级、DB/MCP 故障不影响 Mac。P0 验收独立于新功能（清单见 P0 报告），不被掩盖。

## 22. 未验证清单
| 事项 | 验证方法 | 通过条件 | 失败降级 | 阻塞阶段 |
|---|---|---|---|---|
| ChatGPT 连接 | 官方文档+真机配置 | 工具可调用 | stdio/本地客户端先行 | 三 |
| Claude Code 连接 | 同上 | 同上 | 同上 | 三 |
| Muse 连接与审批 | 实际接入测试 | 读写与审批行为明确 | 只读+服务端授权 | 三 |
| 公式有效性 | 真实数据回测校准 | 标签与用户确认一致率达标 | 标签降级待观察 | 二（不阻塞一） |
| 翻译质量提升 | §19 测试集对照 | 命中率升且干扰率不升 | 关闭强约束仅弱提示 | 一验收 |
| FSRS 参数 | 真实复习数据拟合 | 完成率/保持率达标 | SM-2 回退 | 四 |
| 远程部署形态 | 隧道/中继评估 | 安全与成本可接受 | 仅本地 stdio | 三/五 |
| 向量检索收益 | A/B 对照 | 召回质量优于词面 | 词面降级 | 四 |

## 23. 代码差距（真实核查标注）
已实现：18表 v2、事件记录、统计、点击朗读计数、P0 交互安全。部分：form 关联（sense 多空）、候选表提炼未运转。仅设计：L1 聚合、L2/L3、检索注入、MCP、digest、复习。未验证：§22 全部。

## 24. 变更记录与冲突关闭清单
- 2026-12-21 初版（四层+10缺口）→ 15项审核修订（§21 附录）→ 本收口版合并入正文删除矛盾旧定义。
- 2026-12-21 增 .md 记忆层（§26，用户批准先行导出，提炼/注入仍阶段二）。
- 关闭：推断口径冲突（§4/5 已改弱信号）；分期双套（§18 唯一）；朗读口径（§0/2.1）；去重吞次数（§2.1）；MCP 缺翻译工具（§12）；requires_user_approval 误作授权（§12.2）；迁移仅恢复备份（§3.6）。
## 25. 待用户确认事项
1. 批准第一阶段开发（范围 §18 一）。2. 远程 MCP 部署形态偏好（隧道/自托管/后置）。3. 记忆面板与 digest 默认开关。确认后直接 V1 开发；MCP 翻译工具放 V2/V3（新 scope/额度/审计独立风险批）。未经确认不发布 2.3.0。本项目唯一开发者兼用户，默认方案标注可改、不等会议。

## 26. .md 记忆层（仿 Muse 记忆结构，用户 2026-12-21 批准先行落地导出）
数据库为唯一底账（L0 事件+L1 聚合），Markdown 为派生摘要，人能看、能给 Agent 当上下文；改 .md 不回写数据库（回写走纠错/确认入口，阶段二）。
- `MEMORY.md`（≈Muse MEMORY.md）：词条经历——概览、近7天高发、难记候选、到期复习、收藏、最近查过。
- `STYLE.md`（≈SOUL.md）：翻译品味——术语偏好（带领域 scope）、纠错记录、显式偏好；风格推断无证据不写。
- `PROFILE.md`（≈USER.md）：领域、窗口画像（7/30/90 天+置信度）、语言方向/常用入口；语言水平无证据不判定。
规则：内容只来自 L1/画像查询与 glossary/corrections/user_preferences/domains，不编造；无数据写空状态；推断标注弱信号；检索开关关闭时只生成说明、不导出词条。生成入口：记忆面板「导出 .md 记忆」，写入数据目录（TranslationMemory/，与 memory.db 同目录）并在 Finder 显示。阶段二在此基础上做：每日自动提炼刷新、纠错确认回写 STYLE、翻译注入读取术语/风格（§9）、冲突以最新纠正为准并保留证据。


> 路线更新（2026-12-22）：当前五阶段第 4 步 UI 修复；前三步 CI 通过、真机未完整验收；AI 辅助/MCP/同步不纳入 2.3.0。详见 `docs/PRODUCT_ROADMAP_2026-12-22.md`，停等用户确认。

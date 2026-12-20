# 无感翻译记忆系统 V2 设计规格（MEMORY_V2_DESIGN）

状态：设计规格，待用户确认后开发。整合 MEMORY_SYSTEM_DESIGN.md、MCP_DESIGN.md 与 2026-12-21 用户新规格及 10 项缺口补充。P0 安全规范全程适用；未经确认不发布 2.3.0。

## 0. 口径冲突与裁决（待用户拍板处标注）

| # | 冲突 | 既有口径 | 本规格 | 方案 |
|---|---|---|---|---|
| 1 | 朗读计数 | 用户 2026-12-21 00:16 定：按喇叭点击次数记，原文/译文分开，不管读完与否 | 播放完成或达到阈值才计数，自动播放/未播完/后台循环不算 | **双口径并存**：`click_count`（点击，统计页展示）与 `completed_count`（完成/达阈值，记忆推断用）分开记录、分开命名；**主口径待用户拍板**（建议：统计页点击、推断用完成） |
| 2 | MCP 传输 | stdio 优先 | 远程 Streamable HTTP 优先（云端 Agent 如 Muse 在 VM 中无法用 localhost/stdio） | **按本规格：远程优先**，stdio 保留本地客户端；同一核心服务双传输 |

## 1. 总体架构

记忆不是单词计数器/单词本。四层：L0 原始事件（事实）→ L1 实体状态（聚合）→ L2 记忆点（可解释摘要）→ L3 画像/偏好（带窗口与置信度）。记忆反哺翻译（§9），MCP 是权限受控的只读投影+少量反馈写入（§12），不是记忆本体。目标：改善翻译准确度、减少重复查询、复习省时、推送更少更准。

现有 18 表复用映射：behavior_events→L0 扩展；lexemes/word_forms/parts_of_speech/senses/word_form_relations→L1 词条骨架；word_statistics/word_learning_status→L1 状态扩展；context_instances→语境关系；memory_candidates/memory_records→L2；user_preferences/domains/glossary/corrections→L3 与术语/纠错；translation_history→历史来源；translation_cache/meta 不变。新增表见 §3.5。

## 2. L0 原始事件日志

append-only、不可变（用户删除走级联/匿名化，§7）。字段：

| 字段 | 说明 |
|---|---|
| event_id | UUID，唯一，去重键 |
| ts / recorded_at | 发生/落库时间（双时间） |
| session_id / window_id | 会话/窗口标识 |
| source | selection / double_click / copy / screenshot / main_window / mcp:<client> |
| action | translate / play_original / play_translation / retranslate / save / dismiss / correct / review_pass / review_fail / copy_result / expand |
| term_id | L1 实体 id（词或句） |
| surface / lemma / lang / target_lang | 表面形/词元/语言方向 |
| sentence_hash | 句子归一化哈希（句子实体键） |
| context_text | 上下文（本地存，默认不外传，敏感 App 不采） |
| app_context | 来源 App（bundle id+名称，可排除名单） |
| play_duration_ms / play_completed / play_threshold_met | 播放时长/完成/达阈值（≥80% 或 ≥2s 取小者，自动播放标记 trigger=auto 不计 completed） |
| translation_text / engine | 译文与引擎 |
| result | success / failed / cancelled |
| user_feedback | 纠正内容/收藏/忽略等（JSON） |
| trigger | manual / auto |
| dedup_key | 同词同句同上下文短窗去重键 |

计数规则：click 每次手动点喇叭记 click_count；completed 仅手动播放完成或达阈值记 completed_count；同句自动播放、未播完、后台循环不计 completed。

## 3. Schema

### 3.1 L0：behavior_events 扩展（Schema v3 迁移，全部带默认值不伪造历史）
新增列：session_id, window_id, source（复用 entry 迁移映射）, action（复用 type 映射）, term_id, surface, lemma, sentence_hash, context_text, app_context（复用 source_app）, play_duration_ms, play_completed, translation_text, result, user_feedback, dedup_key。索引：(term_id,ts)、(action,ts)、(sentence_hash)、(dedup_key)、(app_context,ts)。

### 3.2 L1：实体状态
- 词实体键：lemma+lang（senses 为词义最小单位，同形异义不合并，§10）；句实体键：sentence_hash+lang；OCR 归一化（去空格/标点、全半角、大小写、常见 OCR 混淆字符校正后哈希，原文保留 surface）。
- 新表 `term_state`：term_id PK, kind(word/sentence/phrase), lemma, lang, exposure_count, translate_count, play_original_click, play_original_completed, play_translation_click, play_translation_completed, requery_count, save_count, dismiss_count, correct_count, distinct_days, distinct_contexts, distinct_apps, first_seen_at, last_seen_at, avg_requery_interval_h, salience, difficulty, retention, confidence, tags(JSON), updated_at。
- 关系表 `term_contexts`：term_id, context_hash, app_context, domain, sense_id, count, first/last_seen；同词不同上下文保留关系。
- word_statistics/word_learning_status 迁移并入 term_state 后保留只读兼容一版。

### 3.3 L2：记忆点 `memory_points`
memory_id, term_id, type(pronunciation_difficulty/sense_uncertain/high_frequency/mastered/preference/correction/domain_term), summary, evidence_event_ids(JSON), confidence, trust_level(specified/adopted/inferred), status(active/superseded/downgraded), created_at, last_reviewed_at, next_review_at。只在关键事件生成：首次、重复查询、跨天再查、收藏、纠错、复习失败；不每听一次生成。

### 3.4 L3：画像 `user_profile_snapshots`
id, window(7d/30d/90d/all), lang_level, domains(JSON 权重), style(直译/意译/术语统一/保留英文), speech_rate, top_sources, hard_types, recent_topics, confidence, computed_at, expires_at。带窗口与置信度，过期重算，不永久固化。user_preferences 存用户显式设置（最高优先）。

### 3.5 新增表清单
term_state, term_contexts, memory_points（memory_records 迁移）, user_profile_snapshots, review_schedule（§16）, mcp_audit_log, mcp_subscriptions, digest_queue, excluded_apps, sync_outbox（§13）。

## 4. 推断规则

- 翻译后反复听原文（completed≥3）且跨天再查 → 发音/记忆困难（pronunciation_difficulty）。
- 听译文多次（completed≥3）且再次翻译 → 释义不确定/生词。
- 7 天内 ≥3 个 App 或 ≥5 个不同句子出现 → 近期高发。
- 查一次后 ≥30 天不再查且跨上下文自然出现（曝光无查询）→ 可能已掌握（置信度封顶 0.7，需复习验证）。
- 收藏/长听（completed 且时长≥句长 90%）/纠错 → 高关注。
- 查完 ≤3s 忽略/删除 → 误触降权（该次事件权重 0.1，不计入难度）。
- 标签：生词/难记/高发/已掌握/专业术语/发音困难/释义不确定，可多标签带置信度。

## 5. 四项分数公式（0–1，参数可调，冷启动收缩见 §15）

记：D=独立天数，C=独立上下文，A=独立 App，R=再查次数，S=收藏，K=纠错，F=复习失败，Δt=距最近天数，衰减 w=exp(-Δt/30)。

- salience = clamp(0.30·log1p(R)/log1p(10) + 0.20·min(C,5)/5 + 0.15·min(A,3)/3 + 0.20·S + 0.15·w)
- difficulty = clamp(0.35·跨天再查率 + 0.25·min(听原文completed,5)/5 + 0.20·min(F,3)/3 + 0.20·(1-平均再查间隔归一化))
- retention = exp(-Δt / max(1, stability))，stability 由复习成功次数与间隔增长（§16），失败减半。
- confidence = clamp(0.4·min(D,5)/5 + 0.3·min(C,4)/4 + 0.3·证据量归一化)；显式纠正/确认直接 1.0；纯推断封顶 0.85。
时间衰减只降权不删；分数每日批处理重算+关键事件增量更新。

## 6. 写入流程

行为先写 L0（异步队列、唯一 ID 去重、失败重试不阻塞翻译）→ 聚合 L1（增量+每日全量校验重算）→ 关键事件生成/更新 L2 → 定期（每日/每周）更新 L3。同词同句同上下文 10 分钟窗去重（dedup_key）；同词不同上下文保留 term_contexts 关系。遗忘指数衰减降权不物理删除。

## 7. 删除与匿名化

用户删除词条/清空记忆：级联删 L0 事件（或匿名化 context_text/translation_text 保留聚合计数须用户选）、L1、L2、复习计划、向量索引、缓存失效；MCP 订阅者下次拉取收到 tombstone 版本号。删除不可逆须二次确认；导出先行提示。

## 8. 检索排序

结构化过滤（lang/标签/窗口/领域）+ 向量相似（本地 embedding，V2 起；无向量时词面/lemma 匹配降级）+ 时间衰减 + salience/confidence 加权。优先返回 L1 状态与 L2 摘要，证据事件按需展开（默认不返 context_text 全文）。

## 9. 记忆反哺翻译（缺口1）

翻译前检索：按 lemma/sense/语境/领域召回，评分=匹配×语境相似×领域×可信度×衰减；阈值分强约束（用户确认术语，提示词「必须」）/弱提示（「倾向」）/不注入。注入上限 8 条/600 字，缓存 Key 带 memory_version。显式纠错优先：corrections 与 specified 记忆覆盖模型与推断。防污染：频率对数封顶、自动推断永不强约束、模型输出不回写为正确、纠正一票否决旧记忆 superseded、冲突并列交模型按语境判不选最高频。Google/DeepL 无提示词通道：仅确认术语译后确定性替换。检索超时/无命中降级现路径，不阻塞。

## 10. 冲突与消歧（缺口2）

优先级：显式纠正 > 收藏/复习反馈 > 行为推断 > 模型自动。多义：sense 为单位，语境（上下文词/domain/App）选义，选不准并列提示。同形异义：pos+sense_key 分开。OCR 误识别：归一化+置信度低时标 ocr_uncertain 不入高发统计，用户纠正后合并到正确词条并留证据链。记忆点合并：同 term+type 合并证据、置信度取加权，冲突旧点降权 superseded 不删，evidence_event_ids 全保留可追溯。

## 11. 隐私（生死线）

本地优先；敏感 App 黑名单（银行/密码/医疗等默认排除+用户增删）；剪贴板不自动读（仅用户触发翻译时）；截图 OCR 本地识别、context 脱敏（数字/邮箱/电话/证件号掩码）；原始上下文默认不传 MCP；一键关闭记忆/推送；删除级联；导出 JSON/CSV。默认静默记录，价值以周报/digest 呈现，复习推送用户主动开启。

## 12. MCP 接口（远程优先）

传输：Streamable HTTP（HTTPS）优先适配云端 Agent（Muse VM 经官方 MCP SDK 连接），stdio 保留本地。鉴权：Bearer/API key 最小 scope（read / feedback-write / subscribe-write 分开），凭证由客户端 Secure Credentials Store 保存，不经聊天传递；OAuth/短期 token 为远程正式方案。write 工具返回标注 `requires_user_approval: true` 适配 Sentinel 出站审批；审批失败降级为只读提示不重试轰炸。

Resources：memory://profile、memory://vocab/stats?window=7d、memory://vocab/hard?limit=50、memory://vocab/due、memory://context/recent（脱敏摘要）。
Tools（read）：query_memory(query,types,time_range,limit,cursor)、get_term_detail(term_id)、get_high_frequency_terms(window,min_contexts,limit,cursor)、get_hard_terms(window,limit,cursor)、get_user_preferences()、get_due_reviews(limit,cursor)。
Tools（write，需授权+requires_user_approval）：record_feedback(memory_id,feedback,idempotency_key)、subscribe_memory_digest(types,frequency,idempotency_key)。
所有返回带 confidence、evidence_summary、last_updated、memory_version；默认不返原始上下文全文，敏感脱敏。返回的不是单词列表，而是「最近在哪些场景、哪些词反复卡住、偏好什么译法」的可信画像。

### 12.1 MCP 工程规范（缺口3）
分页 cursor+limit（默认 20 上限 100）；排序参数 sort(salience/difficulty/recent) 默认 salience desc；错误码：invalid_argument/unauthorized/forbidden/not_found/rate_limited/conflict/internal，统一 {error:{code,message,retryable}}；超时服务端 10s、客户端建议 15s；重试仅幂等读与带 idempotency_key 的写，指数退避；record_feedback 幂等（同 key 同结果，重复提交不重复计数）；限流每 token 60/min 读、10/min 写；版本号 memory_version+schema_version+tool schema 版本协商；工具 schema JSON Schema 严格校验未知字段拒绝；read/write scope 分离；审计日志 mcp_audit_log（来源/工具/时间/结果，不记原文）；并发写乐观锁 version 冲突返回 conflict 由客户端重读。

### 12.2 安全合规（缺口4）
传输 TLS1.2+；存储 SQLite 加密可选（SQLCipher 评估，未签名阶段文件权限 600+FileVault 依赖明示）；租户隔离（单用户本地，远程按 token 绑用户 id，跨租户不可见）；保留周期 L0 默认 24 个月可调、到期匿名化；导出/删除自助；敏感 App 黑名单；剪贴板授权；OCR 本地优先；OAuth/短期 token/API key 最小 scope；Sentinel 审批失败降级只读。删除/清空永不经 MCP 开放。

## 13. 多端同步与成本（缺口5）

L0 日志量估算：日均 100 事件×1KB≈36MB/年，context 截断 500 字；聚合每日批处理+增量；向量仅 L1/L2（千级）本地小模型或延后云端须授权；冷热分层：90 天内热数据、更老事件压缩归档；离线队列 sync_outbox 断网排队；冲突合并：事件 append-only 天然合并，状态以事件重算为准，显式纠正带时间戳+来源优先；换设备：加密导出包/云同步（后续）导入重算。远程 MCP 服务部署形态（隧道/中继/自托管）实施前单独评估，不直曝本地端口。

## 14. 用户可控界面（缺口6）

记忆面板：总览（高发/难记/到期/画像）、词条详情（证据展开）、删除/纠正/标记已掌握、按 App 排除、关闭记忆、导出、清空（二次确认）、推送开关与频率、MCP 授权管理（查看/撤销 token 与调用日志）。

## 15. 冷启动（缺口7）

前 1–2 周：翻译体验不降（无记忆正常翻译）；高发需 D≥2 或 C≥3 才展示，难记需跨天再查才标；分数贝叶斯收缩向先验（证据少 confidence 低、不强约束注入）；digest 满 7 天或事件≥50 才首发；空状态文案说明「用得越多越懂你」不催促。

## 16. 复习调度（缺口9）

选型：FSRS（现代、参数可拟合、开源算法）优先，SM-2 为回退对照；理由：FSRS 对不规则复习间隔更准、stability/difficulty 与本系统 retention/difficulty 字段天然对应。next_review_at 由 FSRS 计算；复习失败回写 L0 review_fail、difficulty 上调、stability 减半、生成/更新 L2；成功 review_pass 拉长间隔。复习默认关，用户开启后 digest 提醒。

## 17. Digest 推送

不实时轰炸：digest+频率限制（默认周报，可选日）+用户同意。例：「今天 8 个跨场景高发词，3 个难记词到期」。Agent 轮询 digest 优先，通知后置。subscribe_memory_digest 需授权。

## 18. 分期

- V1：L0 事件日志+L1 状态+五读接口（profile/high_frequency/hard_terms/term_detail/due_reviews）+记忆面板基础+删除/关闭。
- V2：L2 记忆点摘要、L3 偏好、digest、record_feedback 写回、向量检索。
- V3：跨 Agent 订阅、领域画像、复习调度（FSRS）、多端同步。

## 19. 评估实验（缺口8）

指标/基线/阈值（上线前测基线，4 周观察）：重复查询率（同词 7 天再查占比）目标相对降 15%；翻译后编辑率降 10%；digest 打开率≥30%；推送接受率≥20%；复习完成率≥40%；纠错率下降；关闭记忆比例不升（<2%）；MCP 成功率≥99%、P95 延迟<800ms（远程）。A/B：记忆注入开/关对照（同用户分时或词条分桶），防污染组单独看纠错率。未达阈值不扩推送。

## 20. 验收用例（缺口10）

1. 播放未完成/自动播放/后台循环不计 completed，手动点击计 click。
2. 跨天再查生成难记标签与 L2；同日多次不误判。
3. 跨 App 高发：3 App 出现进 high_frequency，单 App 高频不进。
4. OCR 误识别标 uncertain、不污染高发，纠正后合并留证据。
5. 删除级联：L0/L1/L2/向量/复习全清，MCP 查不到。
6. MCP 越权：read token 调 write 返回 forbidden；无 token unauthorized。
7. feedback 幂等：同 idempotency_key 重发只记一次。
8. 脱敏：返回无 context 全文，数字/邮箱掩码。
9. 记忆注入对照：确认术语在有记忆时被采用、无记忆基线不采用；无关记忆不注入。
10. 冲突：显式纠正覆盖高频错误译法。
11. 冷启动：新装 3 天不推 digest、不标难记。
12. 审批降级：write 未批准返回 requires_user_approval 且不落库。

## 21. 审核修订（2026-12-21 用户 15 项意见，逐项落实）

状态更正：本节为设计修订，未编码。P0 故障事实更正：失控为连按 ⌥S 截图遮罩叠加（非 ⌥A），核心两条已真机验证（重复 ⌥S 无效、Esc 随时取消），P0 独立安全验收不被新功能掩盖（§21.14）。

### 21.1 MCP 翻译工具补回
新增 Tools：`translate_text`（scope=translate）、`translate_with_context`（与前者合并为可选 context 参数，保留别名兼容）、`lookup_term`、`record_feedback`、`get_translation_preferences`，与既有读工具并列。全部复用 App 统一翻译业务逻辑（同一 TranslationService 入口），外部 Agent 不得自行查记忆拼接。
- 输入 schema（translate_text）：{text:string必填≤5000字, source_lang?, target_lang?, context?, domain_hint?, idempotency_key:string必填, client_id}
- 输出：{translation, detected_lang, engine, memories_used:[{term,applied_translation,confidence,source:confirmed|adopted|inferred}], quota:{used_today,limit}, request_id}
- 错误结构统一 {code,message,retryable}；超时 30s、取消传 request_id、重试仅同 idempotency_key。
- 来源记录 entry=`mcp:<client>`，计入外部调用次数与个人统计分离。
- 额度：外部翻译消耗用户引擎额度（AI/DeepL 按其计费，Google 免费有 429 风险）；设置页设每客户端日额度与费用上限，超限返回 QUOTA_EXCEEDED 不静默降级。

### 21.2 真实次数与学习去重分离
四计数严格分离不混用：①原始事件计数（L0 行数，事实）；②用户主动翻译次数（每次主动触发 +1，10 分钟内同词 5 次即 5 次）；③学习推断有效样本数（可对短时重复降权，但不改事实）；④独立上下文数量。幂等去重仅限同一逻辑请求（同 idempotency_key 的网络重试/重复回调/异常重复写入）；自动刷新/重展示不产生新事件。

### 21.3 朗读计数定版口径
用户定版不可改：手动点原文喇叭 click_original+1、译文喇叭 click_translation+1，立即停止也保留；自动播放单独记 auto_play 不冒充点击；completed_count 仅额外学习信号，不得替代 click_count。§0 冲突1以此裁决关闭。

### 21.4 推断弱信号与四分
行为仅弱信号：反复查询≠不会、听原文≠发音困难、听译文≠理解困难、久未查≠已掌握、跨 App≠难度高、收藏≠认可译文、复制≠最终采用。每条记忆标注 epistemic_status：observed_fact / system_inference / user_confirmed / user_correction；推断不伪装事实，证据不足保持 unknown 不强行打标签，标签须带置信度与证据数。

### 21.5 翻译质量测试集
可重复执行测试集覆盖：汽车术语、IVI 测试、软件开发、日常英语、同形异义、跨领域同词、用户纠正译法、OCR 错误、无相关记忆、冲突记忆、中英双向。每例记录原文/上下文/无记忆结果/有记忆结果/检索记忆/实际注入/预期/是否错误干扰/是否改善。判定：不要求无记忆基线译错；以预期命中率与干扰率双指标验收，注入证明≠质量提升。

### 21.6 纠错机制与适用范围
支持确认/纠正/否定/撤销纠正/改领域/改语境/设全局规则/限特定领域。每条显式纠正带 scope（global|domain|context）与 domain_id；例 regression 汽车测试=回归测试、统计学=回归分析，领域纠正不全局覆盖。撤销恢复被取代记忆并触发缓存失效。

### 21.7 完整调用链与引擎降级
请求→语言/上下文识别→词条语境检索→相关性排序→冲突处理→筛选→构建请求→模型翻译→结果校验→事件记录→记忆更新→反馈学习。AI 引擎支持提示词注入；Google/DeepL 不支持，仅用户确认术语可译后替换且禁止简单字符串替换冒充语境理解（整词边界+领域匹配+冲突时不替换）。防污染：推断记忆永不强约束、上下文优先。缓存 Key 含 memory_version，新记忆自动失效旧缓存。

### 21.8 缓存与 memory_version 一致性
纠正/改术语/删记忆/改偏好/改领域/撤销/置信度或范围变化均在同一事务内递增 memory_version 并失效相关缓存；并发写以事务+版本号乐观校验，冲突重试一次后报错不静默覆盖。

### 21.9 MCP 客户端可行性（查证 2026-12-21，区分状态）
- ChatGPT：文档支持远程 MCP（Streamable HTTP/SSE、OAuth、无静态 header、Secure MCP Tunnel、写操作默认确认；套餐口径各官方页不一致）——状态：文档支持、待真机验证。来源为 OpenAI 官方文档的二手核查汇总，实施前须直读官方页复核。
- Claude Code：文档支持 stdio 与远程 HTTP（OAuth/header 鉴权）——文档支持、待验证。
- Muse（Meta 云端 VM）：远程 HTTP 架构适配；其审批机制不假设，写工具返回 requires_user_approval 由客户端决定——待验证。
- 不强制付费服务器；不暴露本地 SQLite/无认证 HTTP 到公网；隧道优先。

### 21.10 权限最小化
五 scope：translate / memory.read / feedback.write / preferences.read / subscription.write，逐客户端授权可撤销。默认不开放全量历史导出、原始上下文、API Key、Keychain、数据库、删除清空、系统配置。外部反馈默认待确认，不信 Agent 自称用户已确认，用户在 App 内确认后才升高可信。

### 21.11 隐私六种关闭区分
关闭采集/关闭检索/关闭注入/关闭 MCP/删除历史/删除记忆为六个独立开关与操作，互不替代。默认不返完整原始上下文。敏感 App 排除同时作用于采集、存储、检索、注入、导出、MCP 及第三方模型发送——采集端拦截，不只返回脱敏。

### 21.12 公式验证
salience/difficulty/retention/confidence 为启发式参数非科学结论：逐项定义业务含义、数据来源、权重依据（初始经验值）、缺失数据中性处理、冷启动收缩、置信度校准（以用户确认/纠正为标签回测）、极端值封顶、错误推断可纠正、权重经真实反馈迭代。retention/difficulty 不等同 FSRS 参数；无真实复习数据不宣称掌握用户记忆能力，相关标签降级为「待观察」。

### 21.13 五阶段范围重划
一：可靠事件、词条关联、记忆检索、翻译增强、基础反馈。二：记忆提炼、领域偏好、冲突处理、管理界面。三：MCP 只读+翻译服务、受控反馈。四：高级学习、复习调度、向量检索、主动推送。五：远程同步跨设备。依赖：二依赖一的事件质量；三依赖一的统一服务与二的冲突规则；四依赖真实复习数据；五依赖三的鉴权与同步协议。

### 21.14 P0 安全独立验收
新增功能遵守：不阻塞系统输入/主线程、不无限建窗口任务、不无限重试、无无法退出状态、可取消超时、异常安全降级、DB/MCP 故障不影响 Mac 操作。P0 验收独立于新功能，真机清单见 P0 报告。

### 21.15 代码差距与迁移回滚
已实现：18 表 Schema v2、事件记录、统计、点击朗读计数、P0 交互安全。部分实现：词条 form 关联（sense 多为空）、候选表存在但提炼未运转。仅设计：L1 状态聚合、L2/L3、检索注入、MCP、digest、复习。未验证：MCP 客户端连接、公式有效性、翻译质量提升。迁移：Schema v3 增表加列带默认值、迁移前备份、失败回滚至 v2 备份且 App 降级运行；回滚不删用户数据。

### 21.16 处理对照表
| # | 意见 | 处理 | 章节 |
|---|---|---|---|
|1|MCP 缺翻译工具|补 5 工具+schema+额度|21.1|
|2|真实次数与去重|四计数分离|21.2|
|3|朗读点击定版|裁决关闭冲突|21.3|
|4|过度推断|弱信号四分|21.4|
|5|质量测试集|双指标验收|21.5|
|6|纠错与范围|scope 机制|21.6|
|7|完整调用链|引擎降级矩阵|21.7|
|8|缓存一致性|memory_version 事务|21.8|
|9|客户端可行性|查证分状态|21.9|
|10|权限最小化|五 scope|21.10|
|11|隐私关闭区分|六开关|21.11|
|12|公式验证|校准说明|21.12|
|13|范围重划|五阶段依赖|21.13|
|14|P0 独立验收|事实更正+红线|21.14|
|15|提交要求|差距/迁移/对照表|21.15-16|

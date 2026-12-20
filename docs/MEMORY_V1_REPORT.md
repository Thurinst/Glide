# 记忆系统 V1 交付报告

范围依据：用户 2026-12-21 裁决批准 V1。未开发：远程/stdio MCP、主动推送、跨设备同步、向量检索、FSRS、翻译增强注入、基础反馈（阶段二/三/四）。未发布 2.3.0。

## 实际实现清单
- L0 事件日志：behavior_events v3 补全字段（request_id/session_id/window_id/source/action/term_id/surface/lemma/lang/sentence_hash/app_context/play_duration_ms/play_completed/play_threshold_met/translation_text/engine/result）；append-only，request_id 唯一索引幂等。
- 五入口统一事件链：划词 selection、双击 double_click（SelectionMonitor 区分拖拽/双击，含「译」按钮路径）、复制 copy（剪贴板监听+⌥D）、截图 screenshot、主窗口 main_window（含反向）；均记录译文、引擎、来源 App bundle id。
- 真实计数：每次主动翻译新 request_id 各计一次；同 request_id 重试/重复回调幂等不重复。原文/译文喇叭点击分别计数（manual），自动播放 trigger=auto 单独记不冒充点击，播放完成记 play_completed_* 学习信号不替代点击；朗读中再点同文本点击照记。
- 词条关联：lexeme/word_form 真实建立，term_id=lemma+lang（句子/段落 sentence_hash+lang），sense 不确定保持 NULL 不伪造；test/testing 关联不合并（既有）。
- L1 聚合：term_state + term_contexts，每事件后重算该词条，启动全量重算；曝光/翻译/再查/点击/完成/自动/收藏/忽略/纠错、独立天/上下文/App、首末时间、平均再查间隔、salience/difficulty/retention/confidence（启发式弱信号）、候选标签（high_frequency/hard_candidate/new_candidate/favorite）。
- 五个本地业务查询接口（MemoryQueryService，UI 解耦，后续 MCP 复用）：profile / highFrequencyTerms / hardTerms / termDetail / dueReviews（简单间隔 1/3/7/14 天，algorithm=simple）。均带 confidence/evidenceSummary/lastUpdated（词条类）。
- 基础本地检索：search 支持词条文本、语言方向、时间窗口（7/30/90/全部）、最低频率、状态（高发/难记候选/生词候选/到期）；记忆面板真实展示结果。
- 记忆面板（菜单「记忆面板」+主窗口「记忆」按钮）：检索过滤、高发/难记/到期/画像快捷、词条详情、采集/检索开关、敏感 App 排除、删除选中词条、导出 JSON、删除历史、清空全部记忆（二次确认，后台查询不阻塞主线程）。
- 隐私：关闭采集停写事件；关闭检索查询为空；敏感 App 排除在采集端拦截且删除其已采集事件并重算；导出不含 context_text；上下文原文默认不采集。
- 删除一致性：删词条级联 L0/L1/上下文/记忆点/复习/旧聚合/缓存并递增 memory_version；删历史保留 L1 聚合；清空全部记忆全清保留隐私开关。
- 统计修复：summary 点击数只算 manual、自动播放单列；新增近7/30/90天窗口（统计页可选）；playedWords 只算手动点击；word_statistics 聚合与重算口径同步。
- Schema v3 迁移：见下。
- P0：未改截图遮罩/热键/紧急取消路径；新增查询全后台+代次号，事件写入异步队列，DB 失败降级不影响翻译（DataLayer isReady 门）。

## 未实现及延期清单
- 阶段二：记忆提炼（L2 生成）、领域偏好、冲突处理、翻译增强注入、基础反馈/纠错入口、L3 画像快照生成（表已建）。
- 阶段三：MCP 协议服务（远程/stdio）、外部 Agent 接入、client_quota 启用（表已建）。
- 阶段四：FSRS 复习调度、向量检索、主动推送/digest。
- 阶段五：跨设备同步。
- 已知限制：sense 关联多数为空（无词义来源不伪造）；context_text 不采集（隐私默认关，无上下文捕获入口）；收藏/忽略事件无 UI 入口（字段与聚合就绪）；公式权重未校准，标签为候选弱信号；导入重放时句子类别降为 word（导出未带 category）。

## 数据库迁移及回滚说明
- v2→v3 单事务迁移；迁移前 integrity_check + 磁盘空间预检（≥库大小 2 倍+50MB，不足中止）+ 在线备份（memory-backup-<时间戳>.db）+ 备份完整性校验后才迁。
- 旧事件只回填可推导字段（source/action/surface/lemma/lang/app_context/term_id/request_id=id/result=success 仅查询朗读类），未知事实保持空/0 不伪造。
- memory_candidates 行转 memory_points（type=candidate:<kind>，epistemic_status=system_inference）后删旧表；候选 Repository 已改走 memory_points。
- 迁移失败：DataLayer 尝试恢复最近备份后重试；仍失败降级运行（翻译可用、记忆未就绪），不静默建空库。
- 回滚：恢复 v2 备份文件（Database.restore，含完整性检查）；迁移后新增数据先经面板导出 JSON，恢复后 MemoryService.importEventsJSON 重放（request_id 幂等，已存在不重复），再全量重算 L1。回滚须用户确认并先导出。
- 旧版 App 打开 v3 库：新列带默认值，旧代码读写旧列不受影响（未真机验证，列真机清单）。

## 测试结果及证据
- 本地 VM 无 swiftc，未能本地编译运行 Swift 测试；新增/更新 Tests/main.swift V1 测试组（五入口 source、重复 5 次、request_id 幂等、点击/自动/完成分离、跨天/到期、五接口、检索过滤、7/30/90 窗口、关采集/关检索、排除 App、导出无原文、删词条级联、重放幂等、删历史保留 L1、清空、v2→v3 回填/候选迁移/备份/完整性），须 CI（macos）实跑确认。
- SQL 已本地 sqlite3 实跑验证：v1→v2→v3 全迁移语句、回填结果（clipboard→copy 等）、候选迁移、删表、画像/方向/窗口查询语法。
- 代码测试通过 ≠ 真机验证通过；真机项见下。

## 真机验收清单（需用户手动）
1. 装开发包后划词/双击/复制/截图/主窗口各翻译一次，记忆面板检索到对应词条，来源分布含五入口。
2. 同词连翻 5 次，面板翻译次数 +5；原文/译文喇叭各点 2 次，点击数各 +2；开自动朗读翻译一次，自动播放 +1、点击不变；朗读中再点喇叭点击 +1。
3. 统计页今日/近7/30/90/全部数字与实际操作一致。
4. 面板按方向/窗口/频率/状态检索结果正确；高发/难记/到期/画像可打开。
5. 关采集后翻译，面板次数不变；关检索后检索为空；排除某 App 后该 App 划词不记录。
6. 删除选中词条后检索不到；导出 JSON 可打开且无上下文原文；清空前先导出。
7. P0 回归：连按 ⌥S 不叠暗、Esc 随时取消截图、⌥A 连按正常、紧急取消可用。
8. 旧数据升级：原历史/统计保留，重启后 Key 还在；数据库文件改名模拟故障时翻译仍可用（可选）。
9. 辅助功能权限：换二进制后可能需重新授权划词。

## 构建清单同步
build.sh、Tests/run_tests.sh、xcodeproj 均已加入 MemoryService.swift 与 MemoryPanelWindow.swift。test.yml 在远端（staging 无此文件），主 agent 推送后须核 CI 文件清单是否枚举 Swift 文件并同步。

# Wuglow 记忆系统差距分析（代码证据版）

> 核查日期：2026-12-22（更新版，取代 2026-12-21 版结论）。范围：`mac-无感翻译/TranslateApp/` 生产 Swift 代码（含总步骤 1 计数口径、2 记忆可教、3 记忆注入、4 UI 重构的本地代码）、`mac-无感翻译/Tests/main.swift`、`docs/MEMORY_V2_DESIGN.md` 及 Identity/Soul 设计稿。方法：静态追踪「UI/入口 → 服务 → Repository/SQL → Schema」调用链；未改生产代码/Schema/数据。
>
> **真机状态：上述步骤 1–4 代码真机未验。本文所有「已实现」均指代码层（生产入口可达、调用链闭环），不等于真机通过；CI/打包状态不在本文核查范围，不得据本文标真机通过。**

## 0. 判定口径

| 标注 | 含义 |
|---|---|
| **已实现（代码层）** | 生产入口可达，写入与读取/展示（或生效）闭环；真机未验 |
| **部分实现** | 生产可达但覆盖不全、语义打折，或只有一端接通（如 UI 有、生效无） |
| **未实现** | 仅 Schema / Repository / 测试 / 设计稿 / 注释存在，生产无调用者（下称「预留」） |
| **待决策** | 产品口径未定；与未实现/部分并列标注，不冒充已定方案 |

核心区分：**有表 ≠ 有记忆；有 Repository 方法 ≠ 生产接通；能导出 ≠ 能注入翻译；有设置 UI ≠ 设置已生效；本地规则候选 ≠ AI 辅助记忆。**

## 1. 结论先行（相对 2026-12-21 版的变化）

1. **「教」与「用」两端已在代码层接通（旧结论作废）**：一键纠错（弹窗/主窗口）、领域种子与纠错选领域、规则候选生成/确认/拒绝、记忆注入翻译（整词直达 + AI 提示词术语表 + Google/DeepL 占位符保护 + 缓存版本失效 +「为什么这样译」）均有生产调用链（§2、§3.3、§3.4）。
2. **Soul / Identity 已有 UI 与模型，但 Soul 偏好未生效**：侧边栏六页、Soul 核心原则（规则版本 1.0）+ 六项可调偏好、Identity 只读产品定义均已实现（代码层）；但六项偏好只存 UserDefaults 并预览，`TranslationService` 不读取——准确/流畅、正式/口语、「翻译时使用我的记忆」等开关当前不改变翻译行为（§3.5）。这是本版最重要的新差距：**UI 已实现 ≠ 规则已生效**。
3. **统计下钻、删除锁定、API 动态语音已实现（代码层）**：四指标可点下钻二级明细；删除入口统一红色 + 默认锁定 + 关于/身份页连点版本号 7 次解锁 + 原位置换确认；朗读引擎/音色按已添加 Key 动态出现（DeepSeek stella/tide，无 Key 整行不出现）（§2）。
4. **本地自动记忆已成体系，AI 辅助记忆为零**：本地记录/整理/统计/聚合/规则候选/确认拒绝/存储检索/删除导出/翻译应用大多已实现或部分实现；「可选 AI 辅助记忆」（用模型整理、归纳、提议记忆）除一处注释与测试键名外无任何生产代码——无开关、无授权告知、无整理服务、无建议确认流（§4.2）。不得把设计稿或 AI 翻译本身写成 AI 辅助记忆已实现。
5. **三开关现状：采集 ✓（默认开，有泄漏）、检索/应用 ✓（默认开，实际门是检索开关；Soul 页另有一个未接线的同义开关）、AI 辅助 ✗（不存在，默认关已定）**（§5）。
6. **仍缺**：记忆条目编辑/撤销、收藏打通 L1、领域独立选择与自定义、风格/画像注入、候选修改与过期/取代、双数据源（`history.json` vs SQLite）统一、MCP/向量/同步（§7、§8）。

## 2. 重点项总表

> 全部为代码层判定，真机未验。

| # | 项目 | 状态 | 生产证据（文件 · 类/方法） | 缺口 |
|---|---|---|---|---|
| 1 | L0 事件采集（翻译/朗读点击/自动播放/播放完成） | 已实现（代码层） | `main.swift translateText`、`MainWindow.doTranslateWithTrigger/doReverseTranslateWithTrigger` → `DataLayer.recordTranslationSuccess` → `StatisticsService.recordTranslationSuccessSync/writeEventWithForm`；`SpeechService.speak` → `DataLayer.recordPlaybackClick/recordPlaybackCompleted` | 失败/取消/复制结果/收藏/纠错/展开等动作无生产事件（§3.1） |
| 2 | 计数口径（步骤 1） | 已实现（代码层） | 主窗口自动延迟确认 2.5s + 手动取消待确认（`MainWindow.recordMainWindowSuccess/cancelPendingAutoRecord`）；同文本同方向 10 秒自动+手动只计一次（`StatisticsService.mainWindowDedupWindow/isAutoManualPair`）；trigger 真实落库、copy_auto/copy_manual 拆分（`main.swift:369,428`、`canPersist`） | 两次手动/两次自动不去重（口径如此）；request_id 幂等生产仍不传（§3.1） |
| 3 | L1 聚合 `term_state/term_contexts` | 已实现（代码层） | `DataLayer.bootstrap` 注入 `stats.onTermEvent=recomputeTerm` + 全量 `recomputeAllTerms`；`MemoryService.recomputeTerm` | `term_contexts.domain/sense_id` 恒空；分数为启发式弱信号 |
| 4 | 五查询接口 + 本地检索 | 已实现（代码层） | `MemoryQueryService.profile/highFrequencyTerms/hardTerms/termDetail/dueReviews/search`；`MemoryPanelWindowController.load/runSearch` 与 md 导出消费 | 仅词面/lemma 检索，无向量；`dueReviews` 现算不用 `review_schedule` |
| 5 | 统计页 + 下钻 | 已实现（代码层） | `StatisticsService.summary/drilldown(kind:range:)`；`StatisticsWindow` 四指标卡可点、二级明细表、时间窗分段；`UILogic.StatisticsDrilldown` 四类 | 明细限 100 行；不受检索开关约束（§5）；翻译明细数据源为 `behavior_events`（文案称与主窗口历史同源，实际是事件表） |
| 6 | 记忆面板（检索/详情/候选/开关/删除/导出） | 已实现（代码层） | `MemoryPanelWindowController`（侧边栏「我的记忆」页嵌入，`MainWindow.showPage`）；候选行 `refreshCandidates/confirmCandidate/rejectCandidate` | 无条目编辑、无术语/纠错列表管理、无领域管理（§7） |
| 7 | MEMORY/STYLE/PROFILE.md 导出 | 部分实现 | `MemoryPanelWindow.exportMarkdown` → `DataLayer.exportMemoryMarkdown` → `MemoryMarkdownExporter.render/write`；删除后自动重导出（`deleteSelectedTerm/deleteHistory/clearAllMemory`） | 手动/删除触发、单向派生、不回读；文案仍有「阶段二起注入/阶段二入口上线后」等过时表述（`MemoryMarkdown.swift:165,171,239`），与已注入现状不符 |
| 8 | **记忆注入翻译** | **已实现（代码层）** | `DataLayer.memoryContext(for:)`（检索开关门）→ `MemoryRepository.memoryContext` → `MemoryInjection.select/promptSection/protect/restore`；`TranslationService.translate(_:source:target:engine:)` 整词直达 `exactTranslation`、AI 提示词注入、Google/DeepL `traditionalTranslate` 占位符保护；缓存 `DataLayer.cachedTranslation/storeCachedTranslation`（键含 glossary/memory 版本）；解释 `TranslationService.memoryExplanation` → 弹窗「为什么这样译」/主窗口状态行 | 只注入 glossary+corrections（各取最近 500 条、命中上限 10）；风格/画像/Soul 偏好/`memory_records` 不注入；润色 `polish` 不注入；`use_count/last_used_at` 不维护、无 memories_used 落库（§3.4） |
| 9 | **纠错确认 UI** | **已实现（代码层）** | 弹窗铅笔按钮 `PopupWindow.teachCorrection`、主窗口「纠正译法」`MainWindow.teachCorrection` → 共用 `TeachUI.promptCorrection`（改译法+选领域）→ `DataLayer.teachCorrection` → `MemoryRepository.teachCorrection` 三写 `corrections+glossary+memory_records(user_specified)` | 三写为顺序调用、无事务包裹（注释称「同事务语义」，代码无 `transaction`）；纠错后无编辑/删除入口（§7） |
| 10 | 领域（种子/选择/隔离） | 部分实现 | 种子 9 个（通用/汽车 IVI/汽车电子/软件开发/医学/法律/金融/学术/日常口语）`MemoryRepository.domainSeeds/seedDomains`，`DataLayer.bootstrap` 幂等播种；纠错对话框领域下拉 + `currentDomain`（`user_preferences.teach_domain`）持久化；注入按当前领域>通用>其他领域整词才用（`MemoryInjection.select` rank 0/1/2、10/11/12） | 无独立领域选择页/当前领域常驻指示（只能在纠错时顺带改）；无自定义领域/停用 UI；候选生成领域恒为通用；`behavior_events.domain`、`term_contexts.domain` 生产恒 `''`，事件不带领域 |
| 11 | 译法（术语表生效） | 已实现（代码层） | 写入：纠错三写、候选确认写 glossary（`confirmCandidate`）；读取生效：注入链（#8）；面板展示最近 5 条已教译法（`refreshCandidates` 的 taughtText）；STYLE.md 展示 | 无术语列表管理 UI（增/改/删单条无入口，`deleteGlossary` 生产零调用）；`priority/is_abbreviation` 不参与注入排序 |
| 12 | 风格/显式偏好 | 部分实现 | `user_preferences` 生产键：采集/检索开关、`teach_domain`；Soul 六项偏好存 UserDefaults（`SoulPreferences.keys`，`soul_*`） | Soul 偏好不被翻译读取（#16）；通用偏好 `setPreference` 除上述外无生产写入；风格推断仍为占位文案（`MemoryMarkdown:213-214`） |
| 13 | 候选生成与状态机 | 部分实现 | 本地规则生成 `MemoryRepository.generateCandidates`（同词翻译≥3、跨≥2 天、同一译法≥2 且占比≥60%、无已教译法；单次≤5 条；启动与面板刷新时触发）；确认→glossary+`memory_records(user_confirmed)`+point 置 `accepted`；拒绝→`rejected/user_rejected` 永久忽略；面板确认/拒绝 UI | 仅 `term_translation` 一类；`evidence_event_ids` 写 `'[]'`（无证据链）；确认前不可修改译法/领域；无过期/取代/降级；无生成限频时间窗（靠已有候选去重）；L1 标签候选仍只是展示（§3.3） |
| 14 | 删除（词条/历史/全部/排除 App） | 部分实现 | `MemoryService.deleteTerm/deleteHistory/deleteAllMemory/addExcludedApp` + 删除后 md 同步；排除 App 删已有事件并重算 | 不清 `history.json` 等第二数据源；排除名单无移除 UI；范围缺口见 §7 |
| 15 | 删除锁定（防误操作） | 已实现（代码层） | `UILogic.DeleteLock/DeleteLockStore`（默认锁定、连点 7 次解锁、仅本次运行）；`DeleteGuardUI.GuardedDeleteButton/VersionTapView`（红色、锁定提示置换 2.4s、解锁后置换确认/取消 6s 超时）；记忆页三删除、主窗口历史删除/清空、设置/身份页版本号共用同一锁 | 是防误操作不是认证；解锁后本次运行内所有删除入口一并解锁；真机未验 |
| 16 | Soul | 部分实现（UI 已实现、生效未实现） | `SoulIdentityViews.SoulPageView`（核心原则+六项偏好+预览+恢复默认）；`UILogic.SoulRules`（version 1.0、8 条原则）、`SoulPreferences`；侧边栏「Wuglow 的灵魂」页 | 偏好只存 UserDefaults，`TranslationService/DataLayer/MemoryInjection` 均不读取 `soul_*`；含 `useMemory` 在内六项不改变翻译；无 SOUL.md 生成；原则中「关闭采集后不再写入」与 `history.json` 泄漏不一致（§5） |
| 17 | Identity | 已实现（代码层，展示层） | `SoulIdentityViews.IdentityPageView` + `UILogic.ProductIdentity`（名称/定位/使命/边界只读展示、检查更新/权限、版本号连点解锁入口）；侧边栏「产品身份」页 | 无 IDENTITY.md 生成；无首用引导（选领域、开关明示、空记忆说明） |
| 18 | API 动态语音 | 已实现（代码层） | `UILogic.SpeechProvider/SpeechEngineAvailability`（无 DeepSeek Key 只剩系统语音）；`SettingsView` 引擎/音色行按 `resolvedDeepSeekTTSKey` 动态显隐（专用 Key 或 AI 接口为 DeepSeek 时复用）；`SpeechService` DeepSeek TTS（stella/tide）+ 失败回退系统语音 + 中英文系统音色分开选 | 仅 DeepSeek 一家云语音；试听/回退/计数不重复等真机未验 |
| 19 | 采集开关 / 检索（应用）开关 | 部分实现 | `MemorySettings.setCollectEnabled/setRetrievalEnabled/shouldCollect`；面板复选框；检索开关同时门控五查询、md 导出、注入与缓存读写（`DataLayer.memoryContext/cachedTranslation/storeCachedTranslation`） | 边界泄漏见 §5；Soul 页 `useMemory` 为未接线的同义开关 |
| 20 | AI 辅助记忆 | **未实现** | 仅 `Repositories.swift:189` 注释提及 `memory_distill` 与 `Tests/main.swift` 隐私四键名测试；无生产开关/服务/UI | 全项缺口见 §4.2 |
| 21 | 修改记忆 / 撤销删除 | 未实现（待决策：回收站/撤销窗口） | 面板与主窗口无编辑控件；全仓无 undo 实现 | 只能删后重学；改译法只能再纠错一次（旧 corrections 行保留、靠最新优先） |
| 22 | MCP / digest / 向量 / FSRS / 同步 | 未实现 | `client_quota` 仅建表（Schema 注释明示预建）；`MemoryService.swift` 头注释明示不含 | 五查询接口是本地服务层，非 MCP 协议端点 |

## 3. 已实现部分的真实边界

### 3.1 L0 / L1 / 统计（步骤 1 后）

- **L0 `behavior_events`**（Schema v3，`Schema.swift`）：成功翻译（划词/双击/复制/截图/主窗口正反向）、朗读点击（manual）、自动播放（auto 分开记）、播放完成均生产写入；`source/action/term_id/surface/lemma/lang/sentence_hash/app_context/translation_text/engine/result/session_id/window_id/trigger` 有填充。恒空：`context_text`、`user_feedback` 不在 INSERT 列清单，`sense_id` 硬编码 `NULL`、`domain` 硬编码 `''`（`StatisticsService.writeEventWithForm`）——语境原文、词义关联、领域三件事 L0 未采集；`term_contexts` 上下文只是 hash 分布计数，不是语义语境。
- **动作覆盖不全**：`BehaviorEventType` 的 `favorite/unfavorite/copy/correction/expand_detail/view_example/detail_open/dismiss` 生产无一发出——收藏走 `HistoryStore.toggleFavorite`（JSON）、纠错走三写但不记事件、复制走剪贴板、关闭弹窗不记 dismiss。后果：`term_state.save_count/dismiss_count/correct_count` 生产恒 0，`favorite` 标签永不触发，MEMORY.md 收藏段与主窗口收藏是两套数据。
- **计数口径**：主窗口自动翻译延迟 2.5 秒确认入账（期间继续输入/手动翻译则中间态不入账），数据层 10 秒自动+手动短窗去重兜底；trigger 真实落库（manual/auto），copy 拆 `copy_auto`（监听）与主动入口。真实重复查询（两次手动）照常计数，符合定版口径。`request_id` 唯一索引已建但生产调用链不传，每次新 UUID——防重复回调幂等在生产路径未被使用。
- **播放完成阈值打折**：`play_threshold_met = durationMs >= 2000`，未实现「≥80% 或 ≥2s 取小」；中途停止无完成事件。朗读计数口径为喇叭点击（原文/译文独立、auto 单独），完成信号不替代点击。
- **L1**：每事件增量重算 + 启动全量重算；计数/独立天/上下文/App/首末次/间隔/salience/difficulty/retention/confidence/标签真实计算，confidence 上限 0.85、标签 `*_candidate` 弱信号口径成立。词形层只用 `lexemes/word_forms/word_form_relations`；`parts_of_speech/senses/context_instances` 预留。`word_statistics` 只写不读，`word_learning_status` 纯预留。
- **画像/复习是现算**：`MemoryQueryService.profile` 现场聚合，`user_profile_snapshots` 预留，语言水平/领域/风格节为占位文案；`dueReviews` 按次数套 1/3/7/14 天现算，`review_schedule` 预留，无复习动作 UI 与反馈事件。
- **统计下钻**：四指标（翻译/原文点击/译文点击/自动朗读）与明细同时间窗、同事件表（`StatisticsService.drilldown`），不新增计数口径；翻译明细限 100 行、长文本截断 60 字；原文/译文按词聚合次数+最近时间。统计页打开期间靠 `statisticsDidChange` 通知实时刷新。

### 3.2 `.md` 导出

手动导出 + 删除后自动重导出三文件到数据目录（原子写）；检索关闭时只写说明。边界：**单向派生**——改 `.md` 不回写、无导入解析；除删除外数据变化不自动刷新；STYLE/PROFILE 多处文案过时（仍写「阶段二」）且风格/语言水平为占位。数据库仍为唯一底账，md 是派生视图（§6.1）。

### 3.3 记忆可教（步骤 2）：纠错 / 领域 / 候选

- **纠错**：弹窗与主窗口均可纠正当前译法并选领域，保存即三写：`corrections`（context 列存领域名，通用为空）、`glossary`（UNIQUE(term,domain) upsert）、`memory_records(kind=term_translation, trust_level=user_specified)`；同时把所选领域设为当前领域。三写顺序执行、无事务，中途失败可能部分落库（版本递增已发生、缓存已失效，属可恢复不一致，但不是原子写入）。
- **领域**：9 个种子幂等播种（`domains` 表）；当前领域存 `user_preferences.teach_domain`，默认通用。缺口：没有独立的领域切换入口与当前领域常驻显示——用户想切领域只能去纠错对话框顺带改；无自定义领域、无停用；翻译事件不记录当时领域，无法按领域统计/复盘。
- **规则候选**：`generateCandidates` 在启动（`DataLayer.bootstrap`）与记忆面板刷新时运行，阈值见总表 #13，单次最多 5 条，已有 pending/accepted/rejected 的词条跳过（拒绝=永久忽略），已有 glossary/corrections 的词不提议。确认写入 glossary 生效 + `memory_records(user_confirmed)`，拒绝标 `rejected`。缺口：只有译法一类候选；`evidence_event_ids='[]'`，面板只显示「常译为 X，设为默认译法？」一句话，无次数/天数/占比等依据展示（confidence 存了但 UI 不展示）；确认前不能改译法或领域（只能先确认再纠错，或拒绝后手动纠错）；无过期/取代/降级，译法变了旧候选不会更新；生成时机靠启动/打开面板，无后台限频调度。
- **L1 标签候选**（`high_frequency/hard_candidate/new_candidate/favorite`）仍是统计标签：面板筛选与 MEMORY.md 真实消费，但用户不能确认/拒绝/忽略，与 `memory_points` 候选是两套概念。

### 3.4 记忆注入（步骤 3）

调用链：`TranslationService.translate` → `DataLayer.memoryContext(for:)`（未就绪或检索关返回空上下文，翻译照常）→ `MemoryRepository.memoryContext`（glossary/corrections 各取最近 500 条）→ `MemoryInjection.select`（整词边界匹配、纠错>术语、当前领域>通用>其他领域仅整词、同词只留最高优先级、上限 10 条）。

| 路径 | 行为 | 证据 |
|---|---|---|
| 整词命中 | 整段恰为已教词条时直接采用优先译法，不发网络（所有引擎） | `MemoryContext.exactTranslation`、`TranslationService.translate` 首行返回 |
| AI（OpenAI 兼容） | 系统提示词前置术语表段，明示语境优先于记忆、不机械替换 | `MemoryInjection.promptSection`、`openAITranslate` |
| Google / DeepL | 发送前命中词换占位符 `WUGLOWTERM<n>`，译后还原；占位符丢失时只做纠错错译→正译替换；残留占位符清理不展示 | `MemoryInjection.protect/restore`、`traditionalTranslate` |
| 缓存 | 八要素键含 domain + glossary/memory 版本，教新词/纠错/删记忆后旧缓存自动失效；检索关不读不写、采集关不写、原文>500 字不写 | `DataLayer.cachedTranslation/storeCachedTranslation`、`CacheRepository.key` |
| 解释 | 命中时一句话「为什么这样译」，弹窗 alternates 首行 / 主窗口状态行展示 | `MemoryContext.explanation`、`TranslationService.memoryExplanation` |
| 润色 | **不注入**：`polish` 仍为写死编辑提示词 | `TranslationService.polish` |

边界：注入对象只有 glossary+corrections 两表；`memory_records`（含用户指定/确认的文本记忆）、风格、画像、Soul 偏好均不注入——即「教了译法能用，教了偏好不能用」。匹配为词面整词/子串，无语义/词义消歧（靠提示词「语境优先」兜底，传统引擎无此兜底、占位符为硬替换）。注入不落库：无 memories_used 记录、`memory_records.use_count/last_used_at` 从不维护，事后无法复盘某次译文用了哪条记忆（解释为当场重算）。检索上限 500+500 条全量加载后内存匹配，规模大时无索引优化（本地规模可接受，非当前差距重点）。

### 3.5 UI 重构（步骤 4）：Soul / Identity / 删除锁定 / 动态语音

- **侧边栏六页**（翻译/统计/我的记忆/Wuglow 的灵魂/产品身份/设置，`UILogic.SidebarPage` + `MainWindow.showPage` 嵌入），统一线性图标；记忆/灵魂/身份为 AI 个性化分组。
- **Soul 页**：核心原则 8 条（规则版本 1.0）只读展示；六项偏好（准确优先/保留术语/显示其他译法/正式表达/必要时解释/使用我的记忆）复选框即时存 UserDefaults 并预览一句话策略，可恢复默认。**但翻译链路不读取这六项**：`TranslationService` 提示词仍写死（准确/术语口径与默认偏好恰好一致，改开关无效果）；`useMemory` 关掉后注入照常（实际门是记忆面板的检索开关）。文案「立即保存」属实，「当前策略」预览不等于已生效——这是名实差距，须在真机验收与对外文案中如实标注。
- **Identity 页**：名称/定位（Personal AI Translation Assistant）/使命/产品边界只读展示，含检查更新、权限检查、版本号连点解锁入口。无首用引导。
- **删除锁定**：所有删除入口（记忆页删词条/删历史/清空、主窗口历史删除/清空）统一 `GuardedDeleteButton`：红色、默认🔒、锁定点击原位置换提示 2.4 秒、解锁后原位置换「确认删除（红底）/取消」6 秒超时恢复、不弹模态；解锁为关于页（设置）或身份页连点版本号 7 次，仅本次运行有效、进程重启回锁定。排除 App 仍走模态确认（非删除入口，未纳入锁）。
- **动态语音**：设置页朗读引擎与 DeepSeek 音色行仅在有可用 DeepSeek Key（专用 Key，或 AI 接口为 DeepSeek 时复用 AI Key）时出现，无 Key 整行不出现不占位；选中引擎失效回退系统语音（`SpeechEngineAvailability.resolvedSelection`）；系统音色中英文分开选；DeepSeek 失败/无 Key/超长回退系统语音且不重复计数。

## 4. 本地自动记忆 vs 可选 AI 辅助记忆：差距矩阵

> 定义：**本地自动记忆** = 不联网、不用大模型，靠本地记录与确定性规则完成记录/整理/统计/候选/应用。**可选 AI 辅助记忆** = 用户显式开启后，把经最小化处理的数据交给模型做归纳/整理/提议，结果经用户确认才入记忆。两者与「AI 翻译」（用模型翻译当前文本）是三件事，互不替代。

### 4.1 本地自动记忆

| 环节 | 状态 | 证据 | 缺口 |
|---|---|---|---|
| 记录（L0 事件） | 已实现（代码层） | `StatisticsService.recordTranslationSuccessSync/recordPlaybackSuccessSync/recordPlaybackCompletedSync` → `behavior_events` | 收藏/纠错/复制/关闭等动作不记事件；`context_text/domain/sense_id` 恒空（§3.1） |
| 整理（词形归一/分类/去重） | 部分实现 | `StatisticsService.classify/normalizedForm/resolveFormID`（词/短语/句/段分类、词形关联）；主窗口短窗去重 | 无语义归并（同义词/多义词义项不整理）；`senses/context_instances` 预留 |
| 统计（计数/分布/下钻） | 已实现（代码层） | `StatisticsService.summary/drilldown`、统计页四指标+明细 | 不受检索开关约束；明细限 100 行 |
| 聚合（L1 状态/标签/画像现算） | 已实现（代码层） | `MemoryService.recomputeTerm/recomputeAllTerms`、`MemoryQueryService.profile` | 画像无快照表落库；风格/语言水平占位；标签不可处置 |
| 修改（改译法/改领域/改偏好） | 部分实现 | 改译法=再次纠错（upsert glossary + 新 corrections 行）；改当前领域=纠错对话框顺带选；Soul 偏好可改可恢复默认 | 无条目编辑 UI；旧 corrections 行不清理；Soul 偏好改了不生效；领域无管理 UI |
| 确认（候选确认/拒绝） | 已实现（代码层） | 面板确认/拒绝 → `confirmCandidate/rejectCandidate`；拒绝永久忽略 | 确认前不可修改；无依据展示（次数/占比）；无过期/取代 |
| 收藏 | 部分实现 | 主窗口历史收藏 `HistoryStore.toggleFavorite`（history.json） | 不写 L0/L1，记忆面板与 MEMORY.md 收藏段看不到；双数据源未打通 |
| 规则候选（本地生成） | 已实现（代码层） | `generateCandidates` 阈值规则（§3.3），未确认不注入 | 仅译法一类；`evidence_event_ids` 为空；无风格/领域/偏好类候选 |
| 存储（SQLite + 版本） | 已实现（代码层） | Schema v3、24 表；`meta` 双版本（memory/glossary）驱动缓存失效；迁移前备份+完整性检查（`DataLayer.bootstrap`） | `history.json` 第二数据源并存；多表预留（§8） |
| 检索（本地查询） | 已实现（代码层） | 五查询 + `search`（词面/窗口/方向/频率/标签过滤）；注入前术语匹配 | 无语义/向量检索；注入匹配全量加载 500+500 条 |
| 更新（增量重算/缓存失效） | 已实现（代码层） | 事件后增量 `recomputeTerm`；教/纠/删递增版本使缓存失效；删除后 md 重导出 | 除删除外 md 不自动刷新；候选不随新行为更新/过期 |
| 删除（词条/历史/全部/排除） | 部分实现 | `MemoryService.deleteTerm/deleteHistory/deleteAllMemory/addExcludedApp` + 删除锁定 UI | 不清 history.json/已导出文件/lexemes 等；排除无移除 UI；无撤销（§7） |
| 导出（JSON / .md） | 部分实现 | `exportJSON`（term_state+事件子集）；三份 md 派生导出 | JSON 不含 glossary/corrections/preferences/domains/points/records，不是完整备份；无导入 UI（`importEventsJSON` 预留） |
| 翻译应用（注入） | 已实现（代码层） | §3.4 全链（整词/AI 提示词/占位符/缓存/解释） | 只用 glossary+corrections；润色不注入；无使用记录落库 |

### 4.2 可选 AI 辅助记忆（预计多为未实现，逐项以代码证据为准）

核查方法：全仓 grep `ai assist/distill/整理记忆/辅助整理/脱敏/redact/预算/watermark` 等，生产代码仅命中 `Repositories.swift:189` 注释「隐私四开关：context_read/store/send、memory_distill，默认关由调用方约定」与 `Tests/main.swift` 对四个键名的 `boolPreference` 默认值测试。`openAIChat` 仅供翻译与润色调用，无记忆整理提示词、无结构化输出解析、无整理服务类。**以下逐项均为未实现，除非另注。**

| 环节 | 状态 | 证据 / 说明 |
|---|---|---|
| 开关（默认关已定） | 未实现 | 无设置项、无生产键读取；`memory_distill_enabled` 仅测试中读写，未被任何生产代码查询。默认关是已定口径，代码里连开关本身都不存在 |
| 首次授权告知（发什么/给谁/费用/可撤回） | 未实现 | 无授权页/弹窗/文案；现有告知仅覆盖翻译发送与复制翻译、DeepSeek TTS 发送 |
| 无模型降级（无 Key/模型不可用时本地记忆照常） | 未实现（无对象） | 本地记忆本身不依赖模型（事实成立），但无「AI 辅助不可用」的判定与提示逻辑；不得把本地独立运行写成降级机制已实现 |
| 增量触发（水位线/新事件阈值/手动触发） | 未实现 | 无 watermark/游标/触发器；`behavior_events` 无「已整理」标记列；候选生成是本地规则，与 AI 整理无关 |
| 进度 / 取消 / 重试 | 未实现 | 无整理任务模型、进度 UI、取消与重试逻辑 |
| 费用（估算/上限/用量记录） | 未实现 | 无 token 估算、费用上限、用量账本；`client_quota`（含 cost_cap_cny）是 MCP 预建表，无读写 |
| 建议来源 / 依据 / 置信度 | 未实现 | 无 AI 建议数据结构；本地候选的 confidence 为译法占比、且 `evidence_event_ids` 为空，不可冒充 AI 建议依据 |
| 确认 / 修改 / 拒绝（AI 建议处置） | 未实现 | 现有确认/拒绝只处置本地规则候选；无 AI 建议的修改后确认、批量处置、拒绝原因记录 |
| 整理记录（何时整理/用了什么数据/产出什么） | 未实现 | 无整理日志表/审计记录；`memory_records.history/source_ref` 字段存在但生产只写 `teach:correction`/`candidate:<id>` 两类来源 |
| 隐私最小化 / 脱敏 / 敏感排除 | 未实现 | 无发送前脱敏、字段白名单、敏感内容过滤；现有排除 App 只管本地采集与复制翻译前置门，不构成 AI 发送排除 |
| 删除清理（删记忆时清理 AI 派生数据/整理记录） | 未实现 | 无 AI 派生数据可删；现有删除不清 history.json 与已导出文件（§7），AI 上线前须一并定义 |
| 模型兼容（多服务商/结构化输出/失败回退） | 未实现 | 翻译侧 OpenAI 兼容通道可复用（`openAIChat`），但无记忆整理所需的 JSON schema 校验、模型能力判定、输出修复/丢弃策略 |

结论：AI 辅助记忆当前是**设计议题，不是已实现功能**；本地体系（§4.1）是它未来唯一的落点（建议入候选、确认后入 glossary/records），复用设计见 §6.2。

## 5. 三开关：现状与缺口

| 开关 | 状态 | 默认 | 实际门控范围（证据） | 缺口 |
|---|---|---|---|---|
| ① 采集（记录记忆）`memory_collect_enabled` | 部分实现 | 开 | 关则不写 L0/L1 事件（`MemorySettings.shouldCollect`，统计三入口均查）、不写翻译缓存（`storeCachedTranslation`）；排除 App 同门 | **泄漏**：不阻止 `history.json` 写入（划词受独立 `recordSelectionHistory` 控制、主窗口无条件写）；不阻止翻译请求发送（设计如此，文案已明示）；Soul 原则「关闭采集后不再写入相关记忆」与 history.json 实际行为不一致 |
| ② 检索/应用（翻译时使用记忆）`memory_retrieval_enabled` | 部分实现 | 开 | 关则五查询/search 返回空、md 导出只写说明、注入返回空上下文（恢复通用译法）、缓存不读不写（`DataLayer.memoryContext/cachedTranslation`） | **泄漏**：统计页与 JSON 导出不查此开关，关后仍可见全部计数并导出词条明细；**双开关同义**：Soul 页「翻译时使用我的记忆」`soul_use_memory` 未接线，与本开关可互相矛盾（Soul 关、检索开时照常注入） |
| ③ AI 辅助记忆 | 未实现（默认关已定） | 关（口径） | 无开关、无门控对象 | 全部缺口见 §4.2；上线时须与①②独立，不得复用检索开关冒充 |

三者关系（防混淆）：

- **关 AI 辅助 ≠ 关 AI 翻译**：AI 翻译是引擎选择（设置页引擎/Key），关辅助记忆不影响用模型翻译当前文本；反之不用 AI 引擎（Google/DeepL）时本地记忆注入照常（占位符保护）。
- **关 AI 辅助 ≠ 关本地记忆**：本地记录/候选/注入不依赖模型，辅助关时全部照常；辅助开也只是多一个建议来源，确认前不生效。
- **关采集 ≠ 关应用**：关采集停写新事件，已教译法仍可注入；**关检索/应用 ≠ 删记忆**：数据保留、翻译不用，重新打开即恢复。删除是独立动作（删除锁定保护），不由任何开关代替。
- 另有易混开关：复制翻译监听（默认关，`clipboardWatch`）、记录划词历史（`recordSelectionHistory`）、DeepSeek TTS 引擎选择——均不属于三开关，文案与验收须分开表述。

## 6. 架构复用与 AI 结果入现有体系（设计建议，不改 Schema）

### 6.1 现有体系（复用基线）

- **L0** `behavior_events`：行为事实源（翻译/朗读事件，含 trigger/入口/方向/译文）。**L1** `term_state/term_contexts`：由 L0 重算的词条聚合与弱信号标签。**L2** `memory_points`：候选/记忆点（pending/accepted/rejected，`epistemic_status` 区分推断/确认/拒绝）。**L3** 生效层：`glossary`（领域译法）+ `corrections`（用户指定，最高优先）+ `memory_records`（三级可信度文本记忆）+ `user_preferences`（开关/当前领域）+ `domains`（领域种子）。注入只读 L3 的 glossary/corrections；候选确认是 L2→L3 的唯一自动通道；纠错是用户直达 L3 的通道。
- **Markdown 派生**：MEMORY/STYLE/PROFILE 三文件由 L1 查询 + L3 直查派生，数据库为底账、md 单向不回写；删除后自动重导出。AI 辅助若产出画像/风格摘要，应作为派生内容进入 STYLE/PROFILE 的生成输入，而不是让 md 成为数据源。
- **版本与缓存**：`meta.memory_version/glossary_version` 递增使翻译缓存失效——AI 建议确认入 L3 时沿用同一机制即可，无需新失效通道。
- **可信度双轨**：`memory_points.epistemic_status`（system_inference/user_confirmed/user_rejected）与 `memory_records.trust_level`（user_specified/user_confirmed/auto_inferred）并存，无转换层；AI 建议应落在 system_inference/auto_inferred 一侧，确认后才升 user_confirmed，永不直达 user_specified。

### 6.2 AI 结果入现有体系需补的字段/状态/审计（仅设计建议，本文不改 Schema）

| 需求 | 现有落点 | 需补（建议） |
|---|---|---|
| 建议条目 | `memory_points`（type/summary/confidence/status） | type 扩 `ai:*` 命名空间（如 `ai:term_translation/ai:style/ai:domain`）；summary 结构化 JSON 含建议内容+修改前值 |
| 来源与依据 | `evidence_event_ids`（本地候选现写 `'[]'`） | AI 建议必填证据事件 ID 列表或聚合引用；本地候选也应回填，统一「无依据不展示」 |
| 模型与批次 | 无 | 建议记录模型标识、整理批次 ID、提示词/规则版本、生成时间——可先放 summary JSON 或 `source_ref` 约定，量大后再议加列 |
| 置信度语义 | `confidence` 单字段 | 区分规则占比与模型自报置信度（来源不同不可直接比较）；UI 展示须标注来源 |
| 状态机 | pending/accepted/rejected | 补 expired（过期）、superseded（被新建议/用户纠错取代）、modified-accepted（改后确认）语义；拒绝后同内容不再提议的去重键 |
| 审计 | `memory_records.history/source_ref`（未维护） | 整理日志：触发方式、数据范围（事件区间/条数）、发送字段清单、模型、token/费用、产出/确认/拒绝计数；删除记忆时同步清理 |
| 增量水位 | 无 | 已整理到的事件时间/ID 水位，存 `meta` 或 `user_preferences` 约定键；采集关/排除 App 的事件天然不在 L0，水位只覆盖已采集数据 |
| 隐私排除 | `excluded_apps`（本地采集门） | AI 发送范围须独立定义：字段白名单（默认不发 context_text/长句原文）、敏感词/App 排除、脱敏规则版本随审计记录 |

### 6.3 去重与冲突（现状 + AI 引入后的裁决）

现状裁决链（注入时）：当前语境 > corrections（用户指定）> glossary（用户确认，当前领域>通用>其他领域整词）> 通用知识；同词只留最高优先级一条（`MemoryInjection.select` rank）。候选生成侧去重：已有候选/已教译法/已纠错的词不提议，拒绝永久忽略。未裁决：同词多条 corrections 靠最新优先（旧行保留）；glossary 与 corrections 同词并存时注入取 corrections、面板展示 glossary，两处可能不一致；`memory_records` 与 glossary 内容重复（纠错三写）无一致性校验。

AI 建议引入后须守：① AI 建议与用户指定/确认冲突时不提议或明确标注冲突、永不自动覆盖；② 与已有 pending 候选同词同译法合并、异译法并列展示由用户选；③ 建议被拒绝后同内容（归一化后）不再提议，译法变化才可再提；④ 确认入 L3 后递增版本使缓存失效，旧建议标 superseded；⑤ 次数/占比只是证据，不等于偏好或掌握（沿用现有弱信号口径）。

### 6.4 价值证明指标（设计建议，非已实现埋点）

本地记忆是否「有用」不能只看条数。建议验收/运营指标（均需新增本地统计，当前无埋点）：注入命中率（命中记忆的翻译占比）、命中后纠错率（命中仍被纠正=记忆错误或语境不符）、整词直达次数、候选确认率/拒绝率、确认后 30 天内被注入次数、删除/关闭开关率（信任反指标）。AI 辅助另加：每批建议数、确认率、改后确认率、单条确认成本（token/费用）、整理后候选确认率相对本地规则的增量——增量不为正就不值得开。所有指标只本地聚合展示，不外发。

## 7. 删除 / 修改 / 撤销：剩余缺口

| 操作 | 状态 | 实际范围与缺口 |
|---|---|---|
| 删除选中词条 | 部分实现 | 删该 term 的事件/L1/points/复习/旧聚合 + 全清缓存 + 版本递增 + md 重导出。**不删**：`history.json` 同词记录、`translation_history`、lexemes/word_forms、`glossary/corrections/memory_records`（无 term 关联键）、已导出文件 |
| 删除历史 | 部分实现 | 删 `behavior_events + translation_history`，**保留 L1 聚合**（lemma 明文与计数仍在面板/md 可见，非匿名聚合）；history.json 不受影响 |
| 清空全部记忆 | 部分实现 | 清 13 表 + 双版本递增 + md 重导出。**不清**：history.json（收藏与历史仍在）、domains/user_preferences（含开关与当前领域）、excluded_apps、词形层、已导出文件。面板「清空全部记忆」名实仍有差 |
| 排除 App（增/移除） | 部分实现 | 增：写名单+删已有事件+重算+复制前置门 fail-closed。移除：`removeExcludedApp` 服务层存在，**无 UI**，用户无法在 App 内解除排除 |
| 修改记忆 | 未实现 | 无编辑 UI；`deleteGlossary/deleteCorrection/deleteMemory` 生产零调用；改译法靠再纠错，旧记录堆积 |
| 撤销删除 / 回收站 | 未实现（待决策） | 硬 DELETE + 删除锁定防误操作；`importEventsJSON` 无导入 UI 且导出不完整，不足以恢复 |
| 导出完整性 | 部分实现 | JSON 只含 term_state+事件子集；md 为派生摘要。两者都不是可恢复的完整记忆备份 |

双数据源仍是根源：新翻译同时写 `history.json`（上限 500、同原文去重）与 `behavior_events`，`translation_history` 只承接旧版导入；收藏/历史删除只动 JSON，记忆面板删除只动 SQLite，两边互不知晓。AI 辅助上线前须先定：整理数据范围是否含 history.json、删除语义是否覆盖双源与 AI 派生数据。

## 8. Schema 全表清单：预留 vs 生产接通

Schema v3（`Schema.currentVersion=3`），现存 24 表（v3 删 `memory_candidates`）。步骤 1–4 未改 Schema，变化在生产接通面：

| 表 | 生产写入 | 生产读取/生效 | 判定 |
|---|---|---|---|
| `behavior_events` | 翻译/朗读事件（含 trigger） | 统计/下钻/面板/画像/导出/L1/候选生成 | 已实现（字段与动作覆盖见 §3.1） |
| `term_state` / `term_contexts` | `recomputeTerm`（domain/sense 恒空） | 五查询/面板/md/候选生成 | 已实现 / 部分 |
| `memory_points` | 规则候选生成、确认/拒绝状态流转 | 面板待确认列表 | 已实现（代码层，§3.3 边界） |
| `domains` | 种子播种 | 纠错下拉、PROFILE.md | 部分（无管理 UI） |
| `glossary` | 纠错三写、候选确认 | 注入、面板已教展示、STYLE.md | 已实现（代码层） |
| `corrections` | 纠错三写（context 存领域） | 注入、STYLE.md | 已实现（代码层） |
| `user_preferences` | 采集/检索开关、teach_domain | 开关门、当前领域、STYLE.md | 部分 |
| `memory_records` | 纠错（user_specified）、候选确认（user_confirmed） | 无生产读取（不注入、不展示列表） | 部分（只写不读） |
| `translation_cache` | 翻译成功后写入（门控见 §3.4） | 翻译前读取 | 已实现（代码层） |
| `excluded_apps` | 面板添加 | 采集门/剪贴板门/面板展示 | 已实现（无移除 UI） |
| `meta` | 双版本/导入标记 | 缓存键、导入幂等 | 已实现（代码层） |
| `lexemes` / `word_forms` | `resolveFormID` | 统计听过词 join、L1 form_id | 已实现 |
| `word_form_relations` / `word_statistics` | 词形关联 / 增量聚合 | 无生产读取 | 部分（只写不读） |
| `translation_history` | 仅旧 JSON 导入 | 无（仅删除） | 部分（新数据走 history.json） |
| `user_profile_snapshots` / `review_schedule` / `client_quota` / `parts_of_speech` / `senses` / `context_instances` / `word_learning_status` | 无（种子/测试除外） | 无 | 预留 |

Repository 死代码（生产零调用者，仅测试）：`LexiconRepository.entry/relate/recordContextInstance`、`MemoryRepository.deleteGlossary/deleteCorrection/deleteMemory/memories/glossary(term:)/correction(for:)`、`EventCollector.record/write/recomputeStatistics/eventCount`、`MemoryService.removeExcludedApp/importEventsJSON`、`StatisticsService.recomputeStatistics/flushAndWait`。单测覆盖证明逻辑可运行，不证明产品接通。

## 9. 待用户决策清单

已定（不在此重议）：AI 辅助记忆默认关；推断候选未确认不生效；拒绝后永久忽略；朗读按喇叭点击计数；删除确认形态（红色/原位/确认弹窗，无锁）；动态语音无 Key 不出现。

待决策：

1. **AI 辅助触发与阈值**：手动触发还是增量自动（新事件达 N 条/间隔 T 天）；单批数据上限；整理频率与候选打扰上限。
2. **费用上限**：单批/每日 token 或金额上限、超限行为（停/降级本地）、费用展示粒度；用翻译同一 Key 还是独立 Key/模型。
3. **数据范围**：只用 L0/L1 聚合还是含原文/译文明细；是否含 history.json 收藏；长句/段落是否排除；字段白名单与脱敏规则。
4. **模型选择**：跟随翻译模型还是独立选择；无结构化输出能力的模型是否禁用辅助；本地模型（若有）是否优先。
5. **自动确认边界**：是否允许任何自动确认（如高置信度+低风险类型）；默认建议为全手动确认，自动确认须单独批准并可撤销。
6. **Soul 偏好生效方式**：六项偏好注入提示词的映射与强弱；`useMemory` 与检索开关合并为一还是保留双开关并同步；偏好与记忆冲突时谁优先。
7. **领域模型**：独立领域切换入口形态；自定义领域；事件是否记录当时领域；候选是否带领域提议。
8. **统一条目模型**：glossary/corrections/memory_points/memory_records 四套表达收敛方式；可信度双轨映射；编辑/删除单条入口。
9. **删除语义**：双数据源是否合并；删历史是否保留 lemma 聚合；撤销/回收站是否做；导出是否补全为可恢复备份；AI 派生数据删除范围。
10. **开关边界**：采集关是否连带停写 history.json；检索关是否覆盖统计页与 JSON 导出。
11. **收藏打通**：主窗口收藏是否写 save 事件进 L1（决定 MEMORY.md 收藏段与 favorite 标签去留）。
12. **候选演进**：过期/取代规则；确认前修改；依据展示（次数/天数/占比）；风格/领域类本地候选是否做。

> 本文只做现状核查与差距归纳，不含实施排期；AI 辅助记忆与 Soul 生效的实施方案待决策后另行设计。步骤 1–4 真机验收未完成前，本文「已实现（代码层）」不得转述为真机通过。


> 路线更新（2026-12-22）：当前五阶段第 4 步 UI 修复；前三步 CI 通过、真机未完整验收；AI 辅助/MCP/同步不纳入 2.3.0。详见 `docs/PRODUCT_ROADMAP_2026-12-22.md`，停等用户确认。


## 架构标准化证据附录（2026-12-22）

|职责|现有证据|结论|
|---|---|---|
|Runtime|DataLayer.swift: DataLayer/recordTranslationSuccess/memoryContext/teachCorrection|编排雏形，不另建|
|Core|MemoryService.swift: MemoryService/MemorySettings/MemoryQueryService；Repositories.swift: MemoryRepository|校验/生命周期需统一字段|
|Local Engine|EventCollector.record；MemoryService.recomputeAllTerms/deleteTerm；MemoryRepository.generateCandidates/confirmCandidate/rejectCandidate|已接通主体|
|Retrieval|MemoryInjection.swift: MemoryContext/MemoryInjection；DataLayer.memoryContext|结构化注入已接通，真机未完整验|
|AI Engine|无生产类/开关/队列|未实现，默认关设计|
|Schema|Schema.swift: behavior_events/term_state/memory_points/glossary/corrections/memory_candidates/user_preferences/domains/translation_cache|复用，不另建库；统一证据/失效字段有缺口|
|Soul/Identity|UILogic.swift: SoulRules/SoulPreferences/ProductIdentity；SoulIdentityViews.swift|独立页面，Soul 注入未完整|

规范文件：MEMORY_PRINCIPLES/DATA_SPEC/LIFECYCLE/LOCAL_MEMORY_ENGINE/AI_MEMORY_ENGINE/RETRIEVAL_SPEC/PRIVACY_SPEC/SOUL_IDENTITY_SPEC/EVALUATION。结论：与 MEMORY V2 无实质冲突；不重复数据库/Markdown，AI/MCP/同步/向量不纳入 2.3.0。

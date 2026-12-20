# 无感翻译 MCP 架构设计方案（待用户确认，未编码）

> 状态：架构评估与方案设计。P0 安全优先；不授权开发 MCP、不扩大 P0 范围、不发布 2.3.0。
> 定位：无感翻译是个人翻译引擎+个人翻译记忆中心；MCP 是其接口层，
> 让 ChatGPT/Muse/Claude/Cursor 等 Agent 共享同一引擎、同一记忆、同一术语与偏好。
> 前置依赖：个人记忆系统（docs/MEMORY_SYSTEM_DESIGN.md）先成立，MCP 才有可共享之物。

## 0. 可行性分析（基于现有代码盘点）

### 已具备的有利条件
- 数据层已是门面模式：DataLayer.shared 统一暴露 repositories/events/statistics，
  UI 不直连 SQL——业务层边界已存在，MCP 复用同一门面即可。
- SQLite 已开 WAL + busy_timeout=3000（Database.swift），多进程并发读/串行写
  的基础条件具备；事件 UUID 去重、异步串行写入、聚合可重算。
- behavior_events 已有 entry 来源字段（selection/screenshot_ocr/clipboard/
  main_window…），外部 Agent 来源标识可直接扩展（entry='mcp:<client>'）。
- TranslationService 已是统一入口（三引擎分发），记忆注入点已在记忆方案中定义
  （translate 增加 MemoryContext），MCP 与 App 共用同一调用链天然成立。
- Swift+AppKit 零第三方依赖：MCP 协议为 JSON-RPC 2.0，stdio 传输可用
  Foundation 自行实现，不必引入 SDK（保持零依赖原则；评估后若用官方 SDK
  需用户批准新增依赖）。

### 硬约束与风险（必须先说清）
1. **单例现状**：TranslationService/DataLayer/TranslateSettings/SpeechService
   均为 App 进程内单例，且 TranslateSettings 依赖 UserDefaults（App 域）、
   TranslationService 依赖 Keychain 读 Key。抽核心服务需把设置与密钥访问
   抽象为可注入依赖，不能简单把单例搬进 MCP 进程。
2. **Keychain 访问**：现 service=com.pudding.wuganfanyi、无 access group。
   独立 MCP 可执行文件是不同签名身份，默认读不到 App 的 Keychain 项
   （会弹授权或直接失败）。解法三选一（见 §4）：App Group/Keychain
   Sharing（需开发者账号签名与 entitlements，当前未签名分发做不到）、
   MCP 经 App 进程代理取 Key（App 必须运行）、或 MCP 不持有 Key
   只做记忆工具、翻译回 App 执行。**这是 stdio 独立进程方案的最大约束。**
3. **未签名分发**：当前 App 未签名、xattr 清隔离安装。MCP 可执行文件随包
   分发同样面临 Gatekeeper；客户端（Claude/Cursor）拉起子进程时若被拦截，
   表现为连接失败，排查成本高。正式签名/公证是 MCP 体验的前置条件之一。
4. **SQLite 多进程**：WAL 允许一写多读，但 App 与 MCP 同时写靠 busy_timeout
   排队；迁移（Schema 升级）必须单进程执行，需文件锁协调（见 §4.3），
   否则双进程同时迁移会损坏。数据库文件在 ~/Library/Application Support/
   无感翻译/TranslationMemory/memory.db，非沙盒 App 两进程均可访问。
5. **App 未运行**：stdio MCP 由客户端拉起，不依赖 App；但翻译需引擎 Key、
   设置需 UserDefaults——App 未运行/未配置时 MCP 必须明确降级（见 §4.4），
   不能静默失败或自建一套配置。
6. **P0 红线延续**：MCP 请求不得阻塞截图/快捷键/系统交互；MCP 进程崩溃
   不得影响 App；所有请求超时可取消（DEVELOPMENT_RULES 全程适用）。

结论：**可行，但顺序必须是记忆系统先落地（Phase 4），MCP 作为其接口层随后**；
先做 MCP 只会开放一个无记忆的翻译接口，违背产品定位。

## 1. 总体架构

```
外部 Agent ── MCP (stdio / Streamable HTTP)
           → MCP Server（协议层：JSON-RPC、工具路由、权限、限流、日志）
           → 统一核心服务 CoreService（翻译+记忆检索+学习，与 App 同一套）
           → TranslationService（三引擎）/ MemoryRetriever / EventCollector
           → SQLite（唯一事实源）+ Keychain（仅 App 侧持有）
本地 App UI ────────────────→ 同一 CoreService
```
- MCP 不绕过业务层直读 SQLite；所有读写经 CoreService。
- CoreService 从现有单例抽取：纯逻辑层（Foundation only，不依赖 AppKit），
  App 与 MCP 可执行文件共同链接同一批源文件（当前 build.sh 文件清单模式可延续）。

## 2. 传输方式

### 2.1 本地 stdio（第一阶段，优先）
- 独立可执行文件 `wuganfanyi-mcp` 随 App 包分发（Contents/MacOS/ 或
  Contents/Helpers/），客户端配置指向该路径，stdin/stdout JSON-RPC。
- stdout 只走协议，日志走 stderr/文件；进程随客户端启停，无常驻守护。
- 客户端识别：initialize 握手取 clientInfo.name 作为来源标识
  （mcp:claude-code / mcp:cursor / mcp:unknown），写入事件 entry 与调用日志。
- 异常隔离：MCP 进程崩溃只断该客户端连接，App 与系统不受影响；
  单请求超时（翻译 30s、查询 5s）返回结构化错误，不挂死连接。

### 2.2 远程 Streamable HTTP（后续扩展）
- 标准 MCP Streamable HTTP + HTTPS；优先 Secure MCP Tunnel 类方案，
  不直接把本地端口暴露公网。
- 认证：OAuth 或每 Agent 独立令牌（最小权限：read / translate / feedback
  分级）；令牌可撤销、过期；请求来源与调用日志可查；限流（每令牌 QPS/日配额）。
- 远程默认只读+翻译，反馈写入需更高权限档；破坏性操作永不远程开放。

## 3. MCP Tools 接口定义（第一阶段 7 个）

通用约定：参数 JSON Schema 严格校验；错误统一结构
`{code, message, retryable}`（code: invalid_params / not_found /
permission_denied / engine_unavailable / timeout / internal）；
所有返回带 `source: "wuganfanyi"` 与记忆使用说明字段（用了哪条、什么可信度）。

### 3.1 translate_text
- 入参：`text`(必填)、`source_lang`(auto 默认)、`target_lang`(必填或按偏好)、
  `context`(可选，前后文)、`domain_hint`(可选)、`engine`(可选，默认用户设置)。
- 行为：记忆检索→注入→翻译→记事件（entry=mcp:<client>）。
- 返回：`translation`、`detected_source_lang`、`engine_used`、
  `memories_used[]`（词条/译法/trust_level/是否强约束）、`terms[]`。

### 3.2 lookup_memory
- 入参：`term`(必填)、`source_lang`、`target_lang`、`context`(可选)。
- 返回：词条各 sense 的历史译法、频率、最近时间、领域、trust_level、
  用户确认译法标记；无记忆返回空结果而非错误。

### 3.3 search_memories
- 入参：`query`(必填)、`kind`(term/preference/domain/context/all)、`limit`(默认 10，上限 50)。
- 返回：匹配记忆列表（内容/可信度/来源事件数/更新时间）。语义检索为
  后续增强，第一阶段关键词+词形匹配，如实标注能力边界。

### 3.4 get_term_history
- 入参：`term`(必填)、`limit`(默认 20)。
- 返回：翻译次数、首次/最近时间、历史译文及各自次数、上下文摘要、
  收藏/纠正记录。上下文原文默认脱敏截断（隐私，见 §6）。

### 3.5 record_feedback（写权限，单独授权）
- 入参：`term`、`translation`、`feedback_type`(confirmed/corrected/adopted/rejected)、
  `context`(可选)、`domain`(可选)、`note`(可选)。
- 行为：按可信度规则入记忆（见 §5）：外部 Agent 转述的「用户确认」最高
  只到 user_adopted 级，除非经 App 内用户二次确认才升 user_specified——
  防外部模型冒充用户确认污染记忆。
- 返回：`recorded: true`、`trust_level_assigned`、`memory_id`。

### 3.6 search_glossary
- 入参：`query`(可选，空=列全部)、`domain`(可选)、`limit`。
- 返回：术语条目（原文/译文/领域/优先级/来源：用户确认或自动）。

### 3.7 get_translation_preferences
- 入参：无（或 `domain`）。
- 返回：稳定偏好（术语倾向/保留英文/简洁详细等）+ 显式设置中的
  非敏感项；**绝不返回 API Key、引擎密钥、账号信息**。

不提供：删除/清空记忆、改设置、读原始数据库、朗读/截图等系统交互工具。

## 4. 统一核心服务与进程模型

### 4.1 CoreService 抽取
- 从 TranslationService/DataLayer/TranslateSettings 抽纯逻辑：
  `CoreService.translate/lookup/search/feedback`，依赖注入
  （SettingsProvider、SecretProvider、Database 路径）。
- App 侧：SettingsProvider=UserDefaults，SecretProvider=Keychain。
- MCP 侧：SettingsProvider=只读同一 UserDefaults 域（suite 名需与 App
  bundle id 一致，独立进程可读）；SecretProvider 见 4.2。

### 4.2 Key 难题的三种解法（需用户拍板，草案推荐 A→C 演进）
- A. **App 代理模式**：MCP 进程只做协议与记忆查询；translate_text 经
  本地 IPC（Unix socket/XPC）转发给运行中的 App 执行（Key 不出 App）。
  App 未运行时 translate 返回 engine_unavailable 并提示打开 App；
  记忆类只读工具不受影响。安全最好，代价是翻译依赖 App 运行。
- B. Keychain Sharing：需开发者签名+entitlements，当前未签名做不到，
  列为正式签名后的目标形态。
- C. MCP 独立读 Keychain 同 service：会触发系统授权弹窗，用户点「始终允许」
  后可用；未签名二进制每次更新签名变化可能重复弹窗，体验与安全都打折。
- 草案：第一阶段 A（记忆工具独立可用、翻译走 App），签名后迁 B。

### 4.3 并发与锁
- SQLite WAL + busy_timeout 已有；写路径统一走 EventCollector 串行队列
  的等价实现（每进程内串行，跨进程靠 WAL 写锁排队，超时重试上限 3 次）。
- Schema 迁移：文件锁（flock）单进程执行，另一进程等待或只读降级；
  迁移前备份沿用现有逻辑。
- 缓存一致性：translation_cache 带 memory_version，跨进程靠版本号失效，
  不做进程间缓存同步。

### 4.4 App 未运行时的行为矩阵
| 工具 | App 运行 | App 未运行（方案 A） |
|---|---|---|
| translate_text | 正常 | engine_unavailable，提示打开 App |
| lookup/search/history/glossary/preferences | 正常 | 正常（直读 SQLite 只读） |
| record_feedback | 正常 | 正常写入事件，晋升管线下次 App 启动或 MCP 内后台执行 |

## 5. 跨 Agent 记忆共享与可信度
- 同一 SQLite、同一提炼管线、同一检索评分（记忆方案 §2/§3），
  Agent 差异只体现在事件 entry 来源标识与调用日志。
- 可信度分级（沿用记忆方案）：user_specified > user_adopted >
  auto_inferred > 未验证历史；外部来源额外封顶：
  - Agent 转述用户确认/纠正 → 最高 user_adopted，App 内确认后才升 specified；
  - Agent 自动推断/模型生成译文 → auto_inferred，永不强约束；
  - 单纯经 MCP 翻译成功 → 只记事件，不晋升（与本地一致）。
- 冲突：跨 Agent 译法冲突按记忆方案 §6 处理（语境优先、候选并列），
  来源不构成优先级（不因来自某 Agent 就更可信）。
- 学习闭环示例：ChatGPT 中确认术语 → record_feedback 入记忆 →
  Muse 调 translate_text 检索命中并在 memories_used 中说明。

## 6. 权限、认证与安全
- 本地 stdio：进程由本机客户端拉起，默认信任本机用户；设置中提供
  MCP 总开关与「允许外部反馈写入」开关（默认关反馈写，用户开才开）。
- 读/写分离：只读工具默认可用；record_feedback 单独授权；
  删除/清空永不经 MCP。
- 敏感面：API Key/Keychain 不出 App（方案 A）；偏好返回过滤敏感项；
  历史上下文脱敏截断；调用日志（时间/客户端/工具/耗时/结果码）本地可查。
- 远程 HTTP：令牌分级、可撤销、限流、超时、来源日志（§2.2）。
- 故障隔离：MCP 崩溃/超时不影响 App 与系统；请求不阻塞截图热键
  （独立进程天然隔离，App 代理模式下 IPC 异步+超时）。

## 7. 安装、升级与生命周期
- wuganfanyi-mcp 随 App 包分发同版本；设置页提供「复制 MCP 配置」
  （生成各客户端 JSON 片段，路径自动填当前 App 位置）。
- App 升级替换包时 MCP 二进制同步更新；已连接的旧 MCP 进程由客户端
  重启后用新版，不做热升级。
- App 退出：stdio MCP 不受影响（只读工具继续）；代理模式翻译降级报错。
- 版本协商：initialize 返回 serverInfo.version 与工具清单版本，
  工具参数只增不改（向后兼容），破坏性变更升大版本并在更新日志明示。

## 8. 与 Phase 3 统计及记忆系统的关系
- Phase 3 统计：MCP 翻译事件计入翻译次数但 entry 可区分，
  统计页可按来源过滤（本地/外部 Agent），不污染个人使用统计口径——
  草案默认统计页只算本地，外部单列。
- 记忆系统：MCP 是记忆的消费与反馈通道之一，不建第二套记忆；
  实施顺序 Phase 4 记忆（4a–4e）→ MCP 第一阶段（stdio 只读+翻译代理）
  → 反馈写入 → 远程 HTTP。
- 截图三模式与 MCP 无依赖，可独立排期。

## 9. 测试与验收方案
- 协议层：JSON-RPC 握手/工具发现/参数校验/错误结构自动化测试
  （本地脚本驱动 stdio，不依赖真实客户端）。
- 业务层：复用记忆 A–E 对照，经 MCP 入口重跑 B/C/D（证明跨入口记忆一致）。
- 跨 Agent 场景：客户端 A record_feedback → 客户端 B translate 命中，
  memories_used 可查；未授权反馈被拒；冒充确认封顶 user_adopted。
- 并发：App 与 MCP 同时翻译/写入，事件不丢不重、数据库完整性检查通过；
  双进程同时启动迁移只执行一次。
- 异常：App 未运行矩阵逐项验证；MCP 进程被杀客户端可重连；
  请求超时返回结构化错误；关 MCP 开关后连接拒绝。
- 安全：偏好/历史返回无 Key 与敏感信息；只读令牌调反馈被拒（远程阶段）。
- 真机：Claude/Cursor 至少各一客户端实连；模拟与真机分开标注。

## 10. 分期计划与风险
- M0 前置：Phase 4 记忆落地 + CoreService 抽取（App 行为不变回归）。
- M1 stdio 只读工具（lookup/search/history/glossary/preferences）。
- M2 translate_text（App 代理模式）+ 来源标识与统计分离。
- M3 record_feedback（授权开关+可信度封顶）+ 调用日志 UI。
- M4 远程 Streamable HTTP（隧道/认证/限流），单独安全评审后启动。
风险：Keychain 与未签名分发（§0 约束 2/3）是最大不确定性；
外部反馈污染靠封顶+App 二次确认防；协议演进靠版本协商；
范围蔓延靠「只做接口层、不建第二系统」红线与分期门禁。
每期独立提交+测试+真机清单，P0 规范全程适用，未经确认不发布。

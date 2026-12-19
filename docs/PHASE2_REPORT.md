# Phase 2 基础架构验收报告（2026-12-20，补充核查修正版）

状态：Phase 2 基础架构已完成，等待用户最终验收。未进入 Phase 3，未发布 2.3.0。
本版按用户补充核查要求修正：表数量、词汇五层定义、API Key 安全、
Xcode 工程同步、测试重新分类、实际代码证据。

## 1. 问题修复清单

| # | 问题 | 修复 |
|---|---|---|
| 1 | 报告称 16 表，实际列 17 个 | 核实 Schema.swift 原 DDL 为 17 张表，报告数字错误；补 POS 表后现为 18 张，见第 2 节 |
| 2 | 词性只是 Sense 文本字段，词形关联误作第五层 | 新增 parts_of_speech 独立表（预置稳定 ID），senses.pos_id 外键；五层恢复为 Lexeme / Word Form / Part of Speech / Sense / Context Instance，词形关联为辅助关系 |
| 3 | API Key 明文存 UserDefaults | 已实现 Keychain 迁移（见 4.3），并列为 Phase 3 前强制项的真机验证 |
| 4 | xcodeproj 未同步新文件 | pbxproj 补 Data 组 6 文件、libsqlite3、部署目标 15.0；CI 分别验证 build.sh 编译与 Xcode 工程构建，均通过 |
| 5 | 测试未分类、未测写成零未通过 | 第 5 节按已通过/未通过/尚未测试/暂缓重写，新增迁移失败、四隐私开关、缓存八要素、删除一致性等用例 |
| 6 | 缺实际代码证据 | 第 4 节逐项指明文件、类、方法与测试用例 |

## 2. 实际数据库 Schema（Schema v1，18 表）

meta、lexemes、word_forms、parts_of_speech、senses、word_form_relations、
context_instances、behavior_events、word_statistics、word_learning_status、
translation_history、domains、glossary、corrections、user_preferences、
memory_candidates、memory_records、translation_cache。
DDL 见 TranslateApp/Data/Schema.swift（CREATE TABLE 共 18 处）。

词汇五层存储方式：
- Lexeme：lexemes(id, lemma 唯一)
- Word Form：word_forms(id, lexeme_id FK, form)，test/testing 各自一行、各自统计
- Part of Speech：parts_of_speech(id, code 唯一, name)，预置 pos-noun/pos-verb 等稳定 ID，未知 code 自动建行
- Sense：senses(id, form_id FK, pos_id FK, sense_key, domain)，同词名词/动词、不同词义分行
- Context Instance：context_instances(id, sense_id FK, history_id, before/after, app_name)
- 辅助：word_form_relations 词形关联（关联不合并统计）

数据目录：~/Library/Application Support/无感翻译/TranslationMemory/memory.db。

## 3. 核心模块架构

```
UI（弹窗/主窗口/设置） ──不直连数据库──> DataLayer 门面
业务（翻译入口 main.swift） ──recordQuery──> EventCollector ──异步──> behavior_events
DataLayer ──> Lexicon/Memory/History/Cache Repository ──> Database（SQLite）
Database ──> Schema 迁移 / 备份 / 恢复 / 完整性检查
密钥：TranslateSettings ──> KeychainStore（Security.framework），旧值自动迁移
```

## 4. 实际代码证据

### 4.1 八要素缓存 Key
Repositories.swift `CacheRepository.key(for:)`：原文、源语言、目标语言、上下文、
领域、glossary_version、memory_version、模式、Provider 配置，以 \u{1F} 连接后
SHA256。术语变更 `MemoryRepository.upsertGlossary/deleteGlossary` 与记忆变更
`addMemory/deleteMemory/addCorrection` 递增版本计数，旧缓存自然失效。
测试：Tests/main.swift「cache isolated by original/direction/context/domain/mode/provider」
「cache invalidated by glossary/memory change」。

### 4.2 个人记忆删除
Repositories.swift `MemoryRepository.deleteMemory(id:)`：删 memory_records 行、
递增 memory_version 使相关缓存失效、回查确认无记录（可验证）。
Markdown 摘要与检索索引目前尚不存在（Phase 4 记忆中心/导出时生成），
因此本次删除不涉及二者——如实说明，不冒充已处理；Phase 4 实现时必须同步删除，
已列入前置任务。导出/备份文件不受删除影响，UI 提示随记忆中心一并做。
测试：「delete memory verifiable」「deleted memory not retrievable」
「cache invalidated after memory delete」。

### 4.3 API Key 安全迁移
Data/KeychainStore.swift：KeychainStore（SecItem 通用密码，service=com.pudding.wuganfanyi）、
SecretMigration.migrate（写入后回读一致才算成功）。
TranslationService.swift `TranslateSettings.secret/setSecret`：读时 Keychain 优先；
旧 UserDefaults 明文存在则迁移，成功才 removeObject 清旧值，失败保留旧值继续用；
写时 Keychain 失败回退旧存储。apiKey 与 deepLKey 均已切换。
测试（假存储）：「secret migrated」「existing keychain value not overwritten」
「failed migration keeps legacy」「empty legacy no-op」。真机 Keychain 行为尚未测试。

### 4.4 行为事件
EventCollector.swift：BehaviorEvent.id 为 UUID，write() 用 INSERT OR IGNORE
按主键去重（幂等）；record() 只入队异步落库不阻塞主流程；flushLocked 失败
退避重试 3 次、事件回队首不丢；isValid 过滤空文本/未来时间；
recomputeStatistics() 由原始事件全量重算 word_statistics，聚合与记录分离；
occurred_at 与 recorded_at 分列。
测试：「event dedupe by id」「invalid event filtered」「async event recorded」
「stats query/play original/play translation separate」。

### 4.5 迁移与备份调用路径
DataLayer.bootstrap() -> Database.open() -> migrate(to:migrations:)
（迁移前 backup() 在线备份，逐版本事务执行，PRAGMA user_version 记录）
-> integrityCheck() -> HistoryRepository.importLegacyJSON()。
迁移失败：bootstrap 捕获后 restore(最近备份) 再重试迁移；仍失败抛错，
DataLayer 保持未就绪、主流程降级运行，旧文件不删。
测试：「bad migration throws」「data intact after failed migration」
「schema version unchanged」「pre-migration backup exists」
「restore from pre-migration backup ok」「backup created」「restore rolls back」。

### 4.6 UI 边界
核查 TranslateApp/*.swift：UI 文件无 Database/sqlite3/SQL 引用；
仅 main.swift 两处经门面调用（DataLayer.shared.start()、
DataLayer.shared.recordQuery(text:)）。无绕过。

## 5. 测试结果（重新分类）

CI：.github/workflows/test.yml，macos-15。最新运行 Data Layer Tests #9
（提交 decd9cd）：数据层测试 58 项 PASS、ALL PASS；build.sh 等价 swiftc
编译 BUILD_OK；Xcode 工程 xcodebuild BUILD SUCCEEDED、XCODE_BUILD_OK。

### 已通过
- 数据层单元测试 58 项：五层模型与 POS 稳定 ID、事件去重/过滤/异步/聚合、
  术语与版本递增、纠错、可信度不覆盖、候选确认、删除一致性、
  四隐私开关默认关与独立性、缓存八要素隔离与失效、旧历史导入幂等、
  备份/恢复、迁移失败恢复、Key 迁移逻辑（假存储）、完整性检查。
- build.sh 编译路径（CI swiftc 全源码编译）。
- Xcode 工程构建（CI xcodebuild，scheme 无感翻译）。
- 本地 sqlite3 实跑 DDL：表、唯一约束、聚合计数。

### 未通过
- 无（本轮 CI 全绿；此前两轮失败为测试文件命名、Security 框架未链接、
  Data 组路径三处问题，均已修复并复验通过，记录在 CHANGE_HISTORY）。

### 尚未测试
- 真机运行：装 2.3.0 后划词/双击/历史/收藏/朗读/快捷键/自动更新回归。
- 真机 Keychain：旧 Key 迁移、清理、设置页读写、重装后读取。
- 真实升级迁移：带真实旧数据的多版本 Schema 升级（当前仅模拟坏迁移）。
- 事件采集对划词延迟的真机影响。

### 暂缓测试及原因
- Markdown 摘要/检索索引删除一致性：功能未实现（Phase 4），实现时补测。
- 上下文采集与发送授权的实际行为：采集功能未实现（Phase 3），
  本轮只测开关存储独立性。
- Windows/扩展：按决定暂停跟进。

## 6. 尚存风险

1. Keychain 迁移未经真机验证；未签名 App 的 Keychain 访问组行为需实测。
2. 查询事件粗分词/短语/句、未关联 form_id；精确分类在 Phase 3。
3. 聚合手动触发，未设定时任务；Phase 4 接入。
4. Schema v1 尚在开发期调整（本次加 POS 表）；2.3.0 发布后结构变更必须走迁移。
5. CI 日志页偶发不刷新误显示运行中，判断运行状态需刷新确认。

## 7. Phase 3 前置任务清单（强制）

1. 真机验证 Keychain 迁移（旧 Key 不丢、旧明文已清、设置页可改）。
2. 真机装 2.3.0 开发包回归现有功能（划词/历史/朗读/快捷键/更新）。
3. Phase 4 实现 Markdown/索引时，删除一致性同步覆盖并补测试（预登记）。
4. 上述通过后才进入 Phase 3 核心翻译；2.3.0 发布仍等实质成果与用户确认。

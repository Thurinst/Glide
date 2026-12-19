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
Data/KeychainStore.swift：KeychainStore（SecItem 通用密码，service=com.pudding.wuganfanyi）；
SecretReadResult 三态（found / notFound / failed(OSStatus)）严格区分
errSecItemNotFound 与其他读取错误；SecretMigration.save 返回 SaveResult 五态
（success / writeFailed / readbackMismatchRolledBack /
readbackMismatchRollbackFailed / readFailed）。
保存前先 readResult 明确旧凭据状态，读取失败直接中止（readFailed）、
旧凭据不被修改；写入后回读一致才成功，回读不一致尝试恢复原凭据并验证，
恢复失败明确报告。migrate 读取失败保留旧明文；迁移成功并回读验证后
才 removeObject 清旧明文。写入只走 Keychain，不回退明文存储。
apiKey/deepLKey 属性只读，写入统一走 saveAPIKey/saveDeepLKey 并处理结果。
测试：假存储覆盖迁移、保存、回滚、读取状态区分，CI 运行 #13 共 74 项 PASS
（见附录五）。真机 Keychain 行为尚未测试。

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

---

# 附录：最后一轮代码级验收核查（2026-12-20）

核查方法：实际 DDL 在 sqlite3 执行、源码 grep 证据、CI 运行记录。
静态检查与测试通过严格区分；未执行项标注尚未测试。

## A. Schema 核查（实测）

- Schema.swift DDL 实跑：**18 张表**：behavior_events、context_instances、
  corrections、domains、glossary、lexemes、memory_candidates、memory_records、
  meta、parts_of_speech、senses、translation_cache、translation_history、
  user_preferences、word_form_relations、word_forms、word_learning_status、
  word_statistics。integrity_check = ok。
- 索引 4 个：idx_events_type_time、idx_events_form、idx_history_created、idx_memory_kind
  （另有主键/唯一约束自动索引）。
- 五层独立实现（PRAGMA foreign_key_list 实测）：
  lexemes(id PK, lemma UNIQUE) <- word_forms(lexeme_id FK)；
  parts_of_speech(id PK, code UNIQUE，预置 11 行)；
  senses(form_id FK, pos_id FK, UNIQUE(form_id,pos_id,sense_key,domain))；
  context_instances(sense_id FK)。代码：Schema.swift v1 DDL；
  LexiconRepository.entry()（Repositories.swift）解析/建行并返回稳定 ID。
- 唯一约束：lexemes.lemma、word_forms(lexeme_id,form)、parts_of_speech.code、
  senses 复合、glossary(term,domain)、translation_history.content_hash、
  behavior_events.id 主键去重。

## B. Personal Memory 链路（代码位置）

- 写入：MemoryRepository.addMemory（Repositories.swift:239，三级 trust_level，
  auto_inferred 同 kind+content 已有 user_specified 时拒绝覆盖）；
  upsertGlossary:182、addCorrection:218（用户明确规则，递增版本计数）。
- 候选与确认：addCandidate:291（pending）-> confirmCandidate:308
  （转 user_confirmed 记忆 + 候选置 accepted）。
- 检索：memories(kind:):260、glossary(term:domain:)、correction(for:)。
- 删除：deleteMemory:282 删 SQLite 行 + 递增 memory_version 使缓存失效 + 回查验证。
  Markdown 摘要与检索索引：源码无实现（grep 仅注释提及），属 Phase 4，
  删除同步覆盖为 Phase 4 前置登记项——当前不冒充已处理。
- 事实源：SQLite 为唯一事实源；Markdown 尚未生成，设计上仅为派生摘要
  （docs/phase1/DATA_MODEL.md），不存在双写冲突。
- 事件：EventCollector.write() INSERT OR IGNORE 幂等；record() 异步入队；
  flushLocked 退避重试 3 次；recomputeStatistics() 全量重算；
  occurred_at/recorded_at 分列；isValid 过滤。

## C. Keychain 迁移调用路径

TranslateSettings.apiKey/deepLKey（TranslationService.swift）
-> secret(account:legacyKey:):66：KeychainStore.read 命中直接返回；
未命中读 UserDefaults 旧值 -> SecretMigration.migrate（KeychainStore.swift:57，
写入后回读一致才成功）-> 成功 removeObject 清旧值；失败保留旧值返回。
saveSecret 返回 SaveResult（success / writeFailed /
readbackMismatchRolledBack / readbackMismatchRollbackFailed / readFailed）：
保存前先以 readResult 明确旧凭据状态（found / notFound / failed），
读取失败拒绝覆盖；写入成功并回读一致后清旧明文；回读不一致尝试回滚，
回滚失败明确报告；不回退明文，SettingsView 按状态提示。
KeychainStore：SecItem 通用密码，service=com.pudding.wuganfanyi，
kSecAttrAccessibleAfterFirstUnlock；errSecItemNotFound 与其他 OSStatus 严格区分。
测试：假存储覆盖迁移、保存、回滚、读取状态区分（名称与结果见附录二至五）。
重启后读取、真机迁移与清理：**尚未测试**（需真机，Phase 3 强制前置）。

## D. 缓存八要素

CacheRepository.key(for:)（Repositories.swift）：[original, sourceLang, targetLang,
context, domain, glossary_version, memory_version, mode, providerConfig]
以 \u{1F} 连接 SHA256。逐项变异测试全部未命中旧缓存：
original/direction/context/domain/mode/provider 六项变异 +
glossary_version、memory_version 递增失效，均有对应 PASS 用例。

## E. 架构与工程（grep 证据）

- UI 绕过检查：TranslateApp/*.swift 无 Database/sqlite3/SQL 引用；
  仅 main.swift:32 DataLayer.shared.start()、main.swift:238 recordQuery。
- Xcode 工程：Data 六文件各有 PBXFileReference + PBXBuildFile（in Sources），
  Data 组位于 TranslateApp 组下，libsqlite3.tbd 已链接，部署目标 15.0。
- build.sh 含 Data 六文件与 -lsqlite3 -framework Security，与 Xcode 工程一致；
  不存在仅脚本有效、Xcode 无法编译的情况（CI 双路验证，见 F）。

## F. 测试与构建实际结果

CI .github/workflows/test.yml，macos-15，运行 #9（提交 decd9cd）：
- Run data layer tests：**58 PASS，ALL PASS**（Tests/main.swift，
  check 断言 61 处含失败分支，实际执行通过 58 项）
- Build Mac app (compile check)：BUILD_OK
- Build via Xcode project：BUILD SUCCEEDED，XCODE_BUILD_OK

通过 58 / 失败 0 / 尚未测试：真机回归、真机 Keychain、真实多版本升级迁移、
事件延迟真机影响 / 暂缓：Markdown 与索引删除（未实现）、上下文采集行为
（Phase 3）、Windows 与扩展（暂停跟进）。
重点项覆盖：迁移失败恢复 5 项、备份恢复 3 项、history 重复导入 2 项、
删除一致性 4 项、四隐私授权 7 项、缓存隔离及失效 10 项，均在 58 项内通过。

## G. 验收判断

代码级验收：**达到可验收状态**。架构、Schema、五层模型、事件、缓存、
Keychain 迁移逻辑、双路构建均有代码与测试证据。
进入 Phase 3 前必须解决（强制前置，未完成不得启动）：
1. 真机 Keychain 迁移验证（不丢 Key、旧明文已清、重启可读、设置页可改）。
2. 真机 2.3.0 开发包现有功能回归（划词/双击/历史/收藏/朗读/快捷键/更新）。
3. Phase 4 实现 Markdown/索引时删除一致性同步覆盖（预登记）。
未发布 2.3.0，未进入 Phase 3，等待用户验收确认。

---

# 附录二：Keychain 写入失败降级修复（2026-12-20，历史版本行为，后续见附录四、五）

阶段状态：Phase 2 代码级验收基本通过，等待真机验收；Phase 3 暂不启动；
2.3.0 暂不发布。

## 问题
原 TranslateSettings.setSecret 在 Keychain 写入失败时回退 UserDefaults 明文，
与 Keychain 安全设计目标冲突。

## 修复（最小改动，提交 e44da49）
- 正常写入：SecretMigration.save（KeychainStore.swift）只写 Keychain 并回读
  验证；TranslateSettings.saveSecret 成功后才清旧明文。
- 写入失败：返回 false，禁止静默回退明文；SettingsView.saveAll 弹
  「API Key 保存失败」提示，输入框恢复为原有凭据；Keychain 旧值与旧明文均不动。
- 旧 Key 迁移：仅迁移成功并回读一致后清理旧明文；迁移失败保留旧值继续可用，
  不因 Keychain 暂时不可用丢失原有 Key。
- 源码核查：已无任何把 API Key 写入 UserDefaults 的路径（grep 验证）。

## 新增测试与实际结果
Tests/main.swift 新增 5 项，CI 运行 #10（提交 e44da49）全部通过，
总测试 58 -> 63 项 PASS、ALL PASS，BUILD_OK 与 XCODE_BUILD_OK 均出现：
- PASS secret save ok
- PASS secret saved value readable
- PASS secret save failure reported
- PASS old credential kept after save failure
- PASS secret clear handled
新凭据不落明文：save() 只操作 SecretStore 接口，构造上无明文写入路径，
并经源码 grep 复核。

## 真机验收强制门槛（未完成前不关闭 Phase 2、不启动 Phase 3）
1. 旧 API Key 迁移、旧明文清理、重启后读取。
2. 设置页面修改和保存 API Key（含失败提示）。
3. 划词、双击、历史、收藏、朗读、快捷键、自动更新回归。
4. 真实旧版本数据升级迁移。

---

# 附录三：写入入口收口与报告一致性（2026-12-20，历史版本行为，后续见附录四、五）

- 旧描述清理：第 4.3 节与附录 C 的「失败回退旧存储/UserDefaults」已改与
  当前代码一致。全文搜索 fallback/回退/UserDefaults/setSecret 复核：
  剩余提及均为问题历史描述与「不回退」策略，无过时逻辑。
- 写入入口收口（提交 5a626a6）：apiKey/deepLKey 改只读属性，删除吞结果的
  setSecret；全项目 grep 无属性赋值写 Key 调用点；唯一写入入口
  TranslateSettings.saveAPIKey/saveDeepLKey -> saveSecret -> SecretMigration.save，
  均返回成功/失败，SettingsView.saveAll 处理失败并提示。
- 测试覆盖对应：写失败保留旧凭据「old credential kept after save failure」；
  新 Key 不入明文（save 只操作 SecretStore + 源码 grep 无明文写入路径）；
  回读不一致「readback mismatch save fails」；清除失败
  「clear failure not reported as success」「credential kept after clear failure」；
  迁移失败保留旧明文「failed migration keeps legacy」；
  入口失败结果由 save 返回 Bool 与 SettingsView 提示覆盖。
- 实际结果：CI 运行 #11（提交 5a626a6）66 项 PASS、ALL PASS，
  BUILD_OK 与 XCODE_BUILD_OK 均出现。
- 阶段状态不变：Phase 2 代码级验收基本通过、真机验收待完成（四项强制门槛）；
  Phase 3 不启动，2.3.0 不发布。不得宣称 Phase 2 完全验收通过。

---

# 附录四：回读验证失败的凭据保护（2026-12-20，历史版本行为，读取状态区分见附录五）

问题：原 save 先写后回读，回读不一致返回失败时原 Key 可能已被覆盖。
修复（提交 92df842）：SecretMigration.save 改四态结果，保存前保留原凭据，
回读不一致尝试恢复；迁移复用同一语义。失败严格区分，不再统一声称旧凭据保留：

| 状态 | 含义 | 原凭据 |
|---|---|---|
| success | 写入并回读一致 | 已更新为新 Key |
| writeFailed | Keychain 写入未成功 | 未被覆盖，保持不变 |
| readbackMismatchRolledBack | 写入后回读不一致，已恢复 | 恢复为原 Key |
| readbackMismatchRollbackFailed | 回读不一致且恢复失败 | 可能已被覆盖，明确报告，UI 提示重新填写 |

实现位置：KeychainStore.swift SecretMigration.save/SaveResult；
TranslationService.swift saveSecret/saveAPIKey/saveDeepLKey 返回 SaveResult；
SettingsView.saveAll 按状态分别提示。绝不先删后写，不回退明文。

新增测试（Tests/main.swift）与实际结果：CI 运行 #12（提交 92df842）
69 项 PASS、ALL PASS，BUILD_OK 与 XCODE_BUILD_OK 均出现：
- PASS readback mismatch rolled back
- PASS old credential restored after readback mismatch
- PASS rollback failure explicitly reported
（另有既有 readback mismatch save fails 更新为回滚语义断言。）

阶段状态不变：Phase 2 代码级验收基本通过、真机验收待完成；
四项真机门槛保留；Phase 3 不启动，2.3.0 不发布。

---

# 附录五：Keychain 读取状态区分（2026-12-20，当前实现）

问题：原 read 返回 String?，把 errSecItemNotFound 与其他 Keychain 错误都转 nil，
保存时可能把读取失败误判为无旧凭据。
修复（提交 1ef6fbe）：
- SecretReadResult 三态：found(String) / notFound / failed(OSStatus)；
  KeychainStore.readResult 严格区分 errSecItemNotFound 与其他状态。
- SecretMigration.save 保存前先 readResult：failed 直接返回 readFailed 终止，
  旧凭据不被修改；只有明确 notFound 才走无凭据回滚路径；
  已有凭据回读不一致尝试恢复，恢复失败返回 readbackMismatchRollbackFailed。
- migrate 读取失败保留旧明文，不当作不存在。
- SaveResult 现为五态：success / writeFailed / readbackMismatchRolledBack /
  readbackMismatchRollbackFailed / readFailed。SettingsView 按状态分别提示。
- 附录 C 过时描述已修正；附录二至四标记为历史版本行为。

新增测试与实际结果：CI 运行 #13（提交 1ef6fbe，
https://github.com/Thurinst/Glide/actions/runs/50525923079）
74 项 PASS、ALL PASS，BUILD_OK 与 XCODE_BUILD_OK 均出现：
- PASS save ok when credential not found
- PASS read failure refuses overwrite
- PASS old credential unmodified after read failure
- PASS no prior credential readback mismatch rolled back
- PASS empty state verified after rollback delete
（原凭据存在时回滚成功/失败用例见附录四，仍在 74 项内通过。）

仍未完成的真机验证（强制门槛）：旧 Key 迁移清理与重启读取；
设置页修改 Key 含失败提示；现有功能回归；真实旧数据升级迁移。
Phase 3 不启动，2.3.0 不发布，等待用户验收。

# Phase 2 基础架构验收报告（2026-12-20）

状态：已完成，等待用户验收确认。未自动进入 Phase 3。2.3.0 开发中，未发布。

## 1. 完成情况

| 交付项 | 状态 | 说明 |
|---|---|---|
| SQLite 基础架构与 Schema Version 管理 | 完成 | Database.swift，PRAGMA user_version，独立于 App Version |
| Phase 1 数据模型落地（词汇五层） | 完成 | Lexeme / Word Form / Sense(+词性) / Context Instance / 词形关联，稳定 ID |
| 个人记忆/术语/偏好/纠错存储接口 | 完成 | MemoryRepository，三级可信度，候选确认，删除可验证 |
| 行为事件采集基础设施 | 完成 | 唯一 ID 去重、异步写入、失败退避重试、无效过滤、聚合重算 |
| 数据迁移/备份/恢复/版本兼容 | 完成 | 迁移前自动备份，失败恢复最近备份，完整性检查 |
| 缓存基础架构（八要素隔离） | 完成 | CacheRepository，术语/记忆版本递增使旧缓存失效 |
| 数据访问层与业务层边界 | 完成 | UI/业务只经 DataLayer 门面与 Repository，不直连数据库 |
| 旧 history.json 兼容导入 | 完成 | 幂等导入，原文件保留 |
| 现有功能保护 | 完成 | 划词链路未改；数据层异步启动、失败降级；整包编译检查通过 |

未做（按边界）：完整 UI、翻译策略、记忆提炼逻辑、API Key 入 Keychain
（路线图 Phase 2 后段项，建议 Phase 3 前完成）、xcodeproj 新文件同步。

## 2. 实际数据库 Schema（Schema v1，16 表）

meta、lexemes、word_forms、senses、word_form_relations、context_instances、
behavior_events、word_statistics、word_learning_status、translation_history、
domains、glossary、corrections、user_preferences、memory_candidates、
memory_records、translation_cache。DDL 见 TranslateApp/Data/Schema.swift，
设计依据 docs/phase1/DATA_MODEL.md。

数据目录：~/Library/Application Support/无感翻译/TranslationMemory/memory.db
（备份 memory-backup-<时间戳>.db 同目录）。

## 3. 核心模块架构

```
UI（弹窗/主窗口/设置） ──只经门面──> DataLayer
业务（翻译入口） ──recordQuery──> EventCollector ──异步──> behavior_events
DataLayer ──> LexiconRepository / MemoryRepository / HistoryRepository / CacheRepository
Repository ──> Database（SQLite，串行队列，参数绑定）
Database ──> Schema 迁移 / 备份 / 恢复 / 完整性检查
聚合：EventCollector.recomputeStatistics() 由原始事件重算 word_statistics
```

新增文件：TranslateApp/Data/{Database,Schema,Repositories,EventCollector,DataLayer}.swift、
Tests/{main.swift,run_tests.sh}。修改：main.swift（启动初始化+查询事件）、
build.sh（数据层文件与 -lsqlite3）、Info.plist（2.3.0）、SettingsView.swift（设置分组）。

## 4. 数据迁移和备份验证

- 全新库：Schema v0 -> v1 建表，CI 测试 bootstrap 通过。
- 旧历史导入：history.json 导入 1 条、重复导入 0 条（幂等），原文件不删。
- 备份/恢复：备份文件生成；写入临时记忆后恢复，临时记忆消失；完整性检查 ok。
- 迁移失败路径：代码含自动备份与恢复最近备份逻辑；真实多版本迁移待 Schema v2 时实测。

## 5. 测试结果

- CI（macos-15，.github/workflows/test.yml）：数据层单元测试 28 项全 PASS
  （五层模型、去重、无效过滤、统计分离、异步采集、术语版本、纠错、
  可信度不覆盖、候选确认、删除可验证、隐私默认关、缓存隔离与失效、
  导入幂等、备份恢复、完整性），汇总 ALL PASS。
- 整包编译检查：全部 Swift 源码（含数据层）编译通过，BUILD_OK。
- 本地 Schema 验证：DDL 经 sqlite3 执行，16 表、唯一约束、聚合计数正确。
- 未通过项：无。真机运行验证（装 2.3.0 后划词/历史/朗读回归）待发布前执行。

## 6. 尚未解决的问题和风险

1. API Key 仍明文存 UserDefaults，Keychain 迁移未做（安全项，优先）。
2. xcodeproj 未同步新文件，以 build.sh 为准；用 Xcode 打开会缺文件引用。
3. 查询事件目前粗分词/短语/句，未关联 form_id；精确分类与词形还原在 Phase 3。
4. 事件聚合目前手动触发重算，未设定时聚合；Phase 4 记忆提炼时接入。
5. 多版本 Schema 迁移未经真实升级实测，v2 迁移时必须补测试。

## 7. 下一阶段实施建议（Phase 3 核心翻译，待确认）

1. 先补 API Key 入 Keychain 与 xcodeproj 同步（小步，半天内）。
2. 输入分类 + 结构化翻译结果 + 三模式，复用现有 TranslationService 拆分。
3. 上下文采集（默认关、四开关）与术语/纠错注入翻译，缓存接入主流程。
4. 每模块独立交付测试，2.3.0 在 Phase 3 有实质成果后发布并写清大更新。

# 变更历史

每次实际开发更新在此记录：日期、版本/提交、原因、内容、涉及文件、影响模块、
数据/配置变化、测试情况、已知问题、后续计划。禁止只写「优化体验」「修复问题」。

## 2026-12-19（文档，无代码发布）

- 原因：用户下发 Master Prompt 总开发指令，产品升级为 Personal AI Translation
  Assistant；第一轮只做 Phase 0+1。
- 内容：Phase 0 审查报告；PRD v1.0 需求基线；架构/模块/数据模型/路线图；
  总纲要点存档；建立 PROJECT_MEMORY 五件套。
- 决策：取消 2.2.1；下一版 2.3.0；只做 Mac 端、其他平台暂停保留接口；
  商业化目标；作者个人背景不入项目文档。
- 涉及文件：docs/、PROJECT_MEMORY/（本次新增）；本地 Mac 设置分组与版本号 2.3.0
  未随本次提交发布。
- 测试：文档审查，无代码变更；现有功能未动。
- 遗留：Phase 1 待用户审查确认；三件待确认事项见 DEVELOPMENT_STATUS.md。

## 2026-12-19（PRD v1.0 Final，文档）

- 原因：用户审查通过 PRD v1.0，补充七项工程约束后定稿。
- 内容：记忆可信度三级与确认机制、隐私授权四分（上下文默认关）、删除一致性、
  事件可靠性（唯一 ID 去重/聚合分离/可重算）、缓存隔离 Key、词汇五层模型、
  App 与 Schema 版本独立；同步 DATA_MODEL、ARCHITECTURE、TEST_PLAN（新增约束测试）。
- 涉及文件：docs/phase1/PRD.md、DATA_MODEL.md、ARCHITECTURE.md、TEST_PLAN.md。
- 测试：文档审查，无代码变更。
- 遗留：等待用户确认进入正式开发阶段（Phase 2）。

## 2026-12-20（Phase 2 基础架构，2.3.0 开发中，未发布）

- 原因：用户确认进入正式开发阶段，Phase 2 只做基础架构。
- 内容：新增 TranslateApp/Data/ 数据层（Database/Schema/Repositories/
  EventCollector/DataLayer）：SQLite + Schema Version 管理、迁移前自动备份
  与失败恢复、词汇五层模型、术语/纠错/偏好/记忆（三级可信度）存储接口、
  行为事件唯一 ID 去重/异步写入/失败重试/聚合重算、八要素缓存隔离、
  旧 history.json 幂等导入。main.swift 启动异步初始化数据层并记录查询事件，
  失败降级不影响划词主流程。build.sh 加入数据层文件与 -lsqlite3。
  新增 Tests/DataLayerTests.swift 与 run_tests.sh；CI 工作流 test.yml
  在 macOS 上跑数据层测试与整包编译检查。
- 涉及文件：mac-无感翻译/TranslateApp/Data/*.swift、Tests/*、main.swift、
  SettingsView.swift（设置分组）、build.sh、Info.plist（2.3.0）。
- 测试：Schema DDL 经 sqlite3 执行验证（16 表、去重、聚合、唯一约束、完整性）；
  Swift 单元测试与整包编译由 CI 验证（结果见 docs/PHASE2_REPORT.md）。
- 遗留：Phase 2 验收后暂停，等用户确认；API Key 入 Keychain 按路线图在
  Phase 2 后段/Phase 3 前处理；xcodeproj 未同步新文件（build.sh 为准）。

## 2026-12-20（Phase 2 补充核查修正，未发布）

- 原因：用户审阅报告后要求针对性核查，不推翻架构、不进 Phase 3。
- 修正：表数量核实为 17（报告误写 16），补 parts_of_speech 独立表后 18 表，
  senses.pos_id 外键，五层定义恢复；API Key 迁 Keychain（KeychainStore +
  SecretMigration，失败保留旧值）；xcodeproj 补 Data 组/libsqlite3/部署目标 15.0；
  测试扩至 58 项（迁移失败恢复、四隐私开关、缓存八要素、删除一致性、Key 迁移）。
- 测试：CI Data Layer Tests #9 全绿：58 PASS、BUILD_OK、XCODE_BUILD_OK。
  期间失败三处（测试文件命名、Security 未链接、Data 组路径）均已修复复验。
- 遗留：真机 Keychain 与真机回归未测，列 Phase 3 强制前置；等用户最终验收。

## 2026-12-20（Keychain 降级修复，未发布）

- 问题：setSecret 在 Keychain 写失败时回退 UserDefaults 明文。
- 修复：只写 Keychain 并回读验证；失败返回错误、UI 提示、保留原凭据，
  禁止明文回退（提交 e44da49）。新增 5 项测试，CI #10 共 63 PASS 双路构建通过。
- 状态：Phase 2 代码级验收基本通过，真机验收待完成；Phase 3 不启动，2.3.0 不发布。

## 2026-12-20（P0-2026-001 交互安全整改，未发布）

- 故障：2.3.0 开发包连按 ⌥A 后用户失去 Mac 控制权，退出 App 才恢复。P0 阻断级，
  Phase 3 其他开发暂停，2.3.0 禁止发布直至真机验收。
- 根因（已证实）：Carbon 热键无防重复/长按过滤 + toggle 无防抖 +
  activate(ignoringOtherApps:true) 反复强抢焦点；同类隐患：截图遮罩可叠加/残留
  （小框点击不撤罩）、弹窗 makeKey 抢键盘、监听器生命周期不完整、网络无超时。
- 修复：新增 InteractionSafety.swift（HotkeyGate/SingleFlightGate/
  ToggleStateMachine/SessionDeadline 纯逻辑）；截图单会话互斥+30s 遮罩超时+
  20s 识别超时+Esc 双路取消+紧急取消菜单；协作式激活；退出统一清理；请求超时。
- 测试：Tests 新增 P0 段 21 项 check（含 100 次连触发模拟）；Linux 无 swiftc
  未本地执行，等 CI 验证，不标记 PASS。报告 docs/P0_INCIDENT_2026-12-20.md，
  永久规范 docs/DEVELOPMENT_RULES.md（16 原则/等级/发布门禁/防复发闭环）。
- 状态：待真机专项验收，未经用户确认不宣布 P0 关闭、不发布。

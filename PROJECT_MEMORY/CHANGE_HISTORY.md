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

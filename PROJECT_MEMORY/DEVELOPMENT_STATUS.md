# 开发状态

更新：2026-12-19。

- 已发布：Mac 2.2.0（划词取词链路、三引擎与对照、双向翻译、润色、主窗口与历史收藏、
  截图/静默 OCR、快捷键、朗读、剪贴板监听、自动更新、缩略词保留与展开）。
- Phase 0 审查完成：docs/PHASE0_REVIEW_2026-12-19.md。
- Phase 1 设计完成：docs/phase1/（PRD v1.0 Final、ARCHITECTURE、MODULES、DATA_MODEL、ROADMAP）。
- 本地待随 2.3.0：Mac 设置分组优化、版本号置 2.3.0（未发布）。
- 取消：2.2.1。Windows/扩展暂停跟进，保留接口。
- 下一步：Phase 2 基础架构（SQLite 数据层 + 旧历史导入、AI Provider 抽离、
  API Key 入 Keychain、核心逻辑单测骨架），待需求基线确认后开始。
- 待确认：产品英文名用法、上下文采集默认关、项目文档入公开仓库范围。

## 2026-12-20 P0 整改状态

- P0-2026-001 已修复待真机验收（见 docs/P0_INCIDENT_2026-12-20.md §7 清单）；
  验收通过前不进 Phase 4、不发布 2.3.0、不建 Release。
- 开发规范 docs/DEVELOPMENT_RULES.md 生效：系统操作安全优先、发布门禁、
  测试质量红线；后续所有阶段遵守。

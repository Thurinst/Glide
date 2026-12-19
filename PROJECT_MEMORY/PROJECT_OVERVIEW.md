# 项目总览

无感翻译（Personal AI Translation Assistant）：越用越懂用户的个人智能翻译助手。
从即时划词翻译出发，用上下文理解、专业领域知识、长期记忆、行为学习和个性化反馈，
构建属于用户自己的翻译系统。核心宗旨：每一次翻译，都应该成为下一次理解用户的基础。

- 定位：商业化目标 + 开源公开展示；只做 Mac 端（Windows/扩展暂停、保留接口）。
- 当前已发布：Mac 2.2.0。下一正式版本 2.3.0（核心能力升级，取消 2.2.1）。
- 需求基线：docs/phase1/PRD.md（PRD v1.0）；总纲要点：docs/MASTER_PROMPT.md。
- 新 Agent 接手顺序：本文件 → ARCHITECTURE.md → MODULES.md →
  DEVELOPMENT_STATUS.md → CHANGE_HISTORY.md。
- 三套系统严格区分：产品 UI / App 个人记忆（用户数据）/ 项目开发记忆（本目录）。
  项目开发记录与 App 内用户个人记忆无任何从属关系。

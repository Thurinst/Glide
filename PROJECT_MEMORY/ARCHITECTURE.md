# 架构

详见 docs/phase1/ARCHITECTURE.md。要点：

- 四者分开：UI 展示层 / 翻译核心 / App 个人记忆 / 项目开发记忆（本目录）。
- 学习闭环：用户操作 → 原始行为事件（SQLite append-only）→ 统计聚合 →
  记忆候选 → 长期记忆 → 翻译时检索 → 改善结果 → 新事件。
  Markdown 只做长期记忆可读摘要与导出，不堆原始事件。
- 技术栈：Swift + AppKit，零第三方依赖，菜单栏 App，build.sh + swiftc，
  部署目标 macOS 15.0，未签名。不迁移 SwiftUI。
- 保留不重写：SelectionMonitor 取词链路、Updater 双通道、弹窗/主窗口/设计系统。
- 增量重构：TranslationService 拆翻译核心 + AI Provider；历史 JSON 迁 SQLite。

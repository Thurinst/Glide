# 无感翻译 Phase 0 项目审查报告（2026-12-19）

依据：用户 2026-12-19 23:24 下发的《项目总开发指令 Master Prompt》（要点存档见 docs/MASTER_PROMPT.md），
结合 2026-12-10 质量治理审计（docs/audit/ 七份文档）与截至今晚的实际发布状态。
本报告只做审查与路线图，不改代码。

## 1. 现状一句话

已发布版本 Mac 2.2.0（Release v2.2.0）；2.2.1 全平台统一版本号 + 界面优化已在本地完成，
推送审批被用户拒绝，尚未发布。产品当前是「划词翻译工具」，Master Prompt 要求升级为
「越用越懂用户的个人智能翻译助手」——差距主要在上下文理解、个人记忆、学习系统三块，
不在划词翻译本身。

## 2. 技术栈与结构（实际）

- Mac：Swift + AppKit，零第三方依赖，菜单栏 App（LSUIElement），13 个 Swift 文件，
  build.sh + swiftc 编译，部署目标 macOS 15.0，未签名。不是 SwiftUI，不建议为架构好看迁 SwiftUI。
- Windows：Python 纯标准库单文件（wuganfanyi.py，约 2000 行），PyInstaller 打包。
- 扩展：Chrome/Edge MV3，两份近乎复制的代码（仅 README 不同）。
- 发布：GitHub Actions workflow_dispatch 手动触发，Mac/Windows/扩展四产物；
  应用内自动更新（API + 网页备用通道）；版本号 2026-12-19 起全平台统一（2.2.1 起）。
- 数据：历史记录 JSON（~/Library/Application Support/无感翻译/history.json，上限 500，
  含收藏标记、源/目标语言、引擎）；设置与 API Key 明文存 UserDefaults。
  无 SQLite、无行为事件、无术语库、无个人记忆。

## 3. 已完成功能（对应 Master Prompt）

- 划词取词：AX 读取 + Cmd+C 兜底 + 复制核对（防选区错位）、拖拽/双击双开关、
  译按钮/自动弹窗、网址与文件名过滤、去重防抖。
- 翻译：Google 免费 / AI 大模型（OpenAI 兼容）/ DeepL 三引擎、多引擎对照、
  双向翻译、润色模式、缩略词保留与展开（AI 提示词规则）。
- 主窗口：历史列表 + 原文/译文工作台、搜索、收藏、CSV/Anki 导出。
- 系统集成：全局快捷键（可录制）、截图 OCR（ScreenCaptureKit）、静默 OCR、
  剪贴板监听、朗读（共享 SpeechService）、开机自启、应用内更新。
- 扩展：整页沉浸式双语翻译、划词弹窗、Alt+T/Alt+Q。
- 文档：审计七份（PROJECT_AUDIT / FEATURE_INVENTORY / ARCHITECTURE / BUG_REPORT /
  TEST_PLAN / UPDATE_DESIGN / CHANGELOG / RELEASE_PROCESS），在本地 docs/audit/，未入仓库。

## 4. 未完成 / 与 Master Prompt 的差距

| Master Prompt 要求 | 现状 | 差距等级 |
|---|---|---|
| 上下文理解（选区前后文、句子、领域） | 只翻译选中文本本身，无上下文采集 | 核心缺失 |
| 多义词结构化结果（词性/音标/CEFR/例句/搭配/词形） | 只有译文字符串；第二阶段「深度拆解」已规划未做 | 核心缺失 |
| 快速/标准/深度三模式 | 无 | 缺失 |
| 专业领域设置 + 术语库（增删改、导入导出、缩写多义） | 无；仅 AI 提示词有缩略词规则 | 核心缺失 |
| 个人长期记忆（行为事件、单词统计、学习状态、记忆提炼、Markdown+SQLite、管理 UI） | 只有历史 JSON + 收藏 | 核心缺失 |
| 学习辅助（生词本、单词卡、薄弱分析、快捷 AI 操作） | 收藏 + Anki 导出有雏形；第二阶段「学习仪表盘」已规划未做 | 部分 |
| 模块化架构（翻译核心/AI Provider/记忆/数据层独立） | TranslationService 已隔离引擎；无翻译核心层、无数据层抽象，UI 与业务有耦合（main.swift 兼调度） | 部分 |
| GitHub 仓库建设（README 展示、docs、模板、Topics、截图） | README 存在但偏开发说明；无 CONTRIBUTING/SECURITY/模板；审计文档未入仓 | 部分 |
| 自动化测试 | 零自动化测试，只有 TEST_PLAN 回归清单 + 发版 smoke test | 缺失 |
| 隐私控制（上下文采集开关、数据去向说明） | 无上下文采集故暂无风险；引入上下文时必须同步做 | 待建 |

## 5. 架构与风险

保留：SelectionMonitor 取词链路（多轮真机 Bug 修出来的，勿重写）、Updater 双通道、
DesignSystem + 主窗口/弹窗设计、SpeechService 单例、零依赖构建。
需重构（增量，不推翻）：TranslationService 拆出「翻译核心」（输入分类、策略、结构化结果）
与「AI Provider」（请求/解析/重试）；HistoryStore JSON 迁移到 SQLite 时保留导入兼容；
API Key 明文 UserDefaults → Keychain（第三阶段加固项，提升优先级，记忆系统上线前完成）。
风险：未签名导致权限脆弱（已用更新器 + 权限提示缓解，付费签名用户已明确不要）；
扩展两份复制代码改一处要改两处；Windows 单文件 2000 行，改 UI 需谨慎；
无测试时大改翻译核心易回归划词体验——先补核心逻辑单测再动。

## 6. 路线图（与既有分阶段计划合并）

既有计划：第二阶段=深度拆解 + 学习仪表盘；第三阶段=Keychain 等加固。
Master Prompt 的 Phase 0–9 与之兼容，合并后顺序：

1. Phase 1 设计：PRD + 架构 + 数据模型（SQLite 表：behavior_events / word_statistics /
   glossary / corrections / preferences / memory_records）+ 接口定义。先出文档，用户确认。
2. Phase 2 基础：数据层（SQLite + JSON 历史导入）、AI Provider 抽离、Keychain、
   核心逻辑单测骨架（版本号比较、语言检测、选区文本处理先行）。
3. Phase 3 翻译核心：输入分类、结构化结果、三模式、上下文采集（带隐私开关，默认关）、
   术语库匹配、领域设置。深度拆解在此落地。
4. Phase 4 个人记忆：行为事件采集（查询/播放成功/收藏/复制/纠错）、单词统计与词形关联、
   学习状态、记忆提炼与管理 UI、Markdown 摘要导出、导入导出。
5. Phase 5 学习辅助：生词本/单词卡/薄弱分析/快捷 AI 操作，学习仪表盘在此落地。
6. Phase 6 UI 完整建设：记忆中心、术语库、统计页与现有界面统一设计系统。
7. Phase 7 测试性能：回归清单执行记录、划词响应与内存实测。
8. Phase 8 GitHub 建设：README 重写、docs 入仓、模板、Topics、真实截图。
9. Phase 9 验收。

每阶段：先方案后代码、真机验证、更新项目记忆与 CHANGELOG、Release notes 写清版本与改动。

## 7. 待用户决定

1. 2.2.1（全平台统一 + 界面优化）本地已完成、推送被拒：重新推并发版，还是并入 Phase 1 后一起？
2. 产品名：仓库与 App 现为 Glide / 无感翻译，Master Prompt 英文名 Personal AI Translation Assistant
   用作定位副标题，还是改名？
3. 上下文采集默认关、用户手动开（隐私优先），是否同意？
4. 审计文档与项目记忆（PROJECT_MEMORY/）是否入公开仓库？
5. Windows 与扩展在新定位下是同步跟进，还是 Mac 先行、其余只保持可用？

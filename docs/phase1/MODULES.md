# 模块清单（Phase 1，2026-12-19）

现状文件 → 目标模块映射。原则：充分利用现有代码，不为重构而重构。

## 现有文件归属

| 文件 | 目标模块 | 处置 |
|---|---|---|
| mac/TranslateApp/main.swift | 应用层（生命周期/调度） | 保留，逐步瘦身：翻译决策移入翻译核心 |
| SelectionMonitor.swift | 系统集成·取词 | 保留不重写（多轮真机 Bug 修出） |
| HotkeyManager.swift | 系统集成·快捷键 | 保留 |
| ScreenshotOCR.swift | 系统集成·OCR | 保留 |
| SpeechService.swift | 系统集成·朗读 | 保留；播放成功回调接行为事件 |
| Updater.swift | 系统集成·更新 | 保留双通道 |
| PopupWindow.swift / PopButton.swift | UI·浮窗 | 保留，接入结构化结果展示 |
| MainWindow.swift | UI·主窗口 | 保留，接入详情/学习入口 |
| SettingsView.swift | UI·设置 | 保留分组结构，新增领域/术语/记忆入口 |
| DesignSystem.swift | UI·设计系统 | 保留并扩展新页面 |
| TranslationService.swift | 翻译核心 + AI Provider | 拆分：分类/策略/结构化结果入核心，三引擎实现平移为 Provider |
| HistoryStore.swift | 数据层 | JSON 迁 SQLite，保留导入兼容 |
| windows/wuganfanyi.py | Windows 单文件实现 | 保持可用，版本统一 |
| browser/edge 扩展 | 扩展实现 | 保持可用，版本统一；两份复制代码长期合并为一份构建 |

## 新增模块

| 模块 | 职责 | 输入 → 输出 |
|---|---|---|
| TranslationCore | 分类、语境、多义、匹配、策略、结构化结果 | 选中文本+上下文+记忆检索结果 → TranslationResult |
| AIProvider | 配置、Prompt、超时重试、解析统一、用量统计 | 结构化请求 → 统一响应 |
| PersonalMemory | 事件采集、统计、候选、提炼、检索、导入导出 | 行为事件 → 长期记忆；查询 → 相关记忆 |
| Glossary | 术语增删改、分类、优先级、缩写多义、导入导出 | 术语条目 → 匹配结果 |
| DataLayer | SQLite、Repository、迁移、缓存、备份 | 各模块经 Repository 访问 |
| BehaviorStats | 日/周/月/累计统计、薄弱分析 | 事件与单词统计 → 统计视图数据 |

## 接口约定

- UI 只依赖 TranslationCore 与各模块的只读视图模型，不直连数据库与 Provider。
- TranslationResult 为统一结构（词性/音标/释义/例句/搭配/词形/领域解释等字段可空），
  三模式共用，模式只决定展示深度。
- 行为事件由 UI 与系统集成在真实动作发生后上报 PersonalMemory，事件只记事实。
- 记忆检索在翻译核心选义前执行，结果带来源与置信度，可在详情页溯源。

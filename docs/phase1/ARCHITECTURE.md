# 无感翻译总体架构（Phase 1，2026-12-19）

## 1. 四个必须分开的东西

1. UI 展示层：只展示与交互，经接口取数据、交操作。不写 SQL、Prompt、业务规则。
2. 翻译核心：输入分类、语境分析、多义选义、术语/偏好匹配、策略选择、结构化结果。
   不依赖 UI，不依赖具体模型。
3. 个人记忆（App 内用户数据）：行为事件、统计、候选、长期记忆、检索。
   独立存储（SQLite + Markdown 摘要）、独立管理 UI。
4. 项目开发记忆（仓库文档）：PROJECT_MEMORY/，给未来 Agent 接手用。
   不属于 App 用户、不参与翻译、不记录查询行为。与个人记忆无任何数据通路。

## 2. 模块图

```mermaid
flowchart TB
  subgraph UI["UI 展示层（AppKit）"]
    Popup[划词浮窗] --- Main[主窗口] --- Detail[单词详情]
    History[历史/收藏] --- GlossaryUI[术语库] --- MemoryUI[记忆中心]
    Stats[行为统计] --- Settings[设置] --- About[关于]
  end
  subgraph Core["翻译核心 Translation Core"]
    Classify[输入分类] --> Context[语境分析] --> Sense[多义选义]
    Sense --> Match[术语/偏好匹配] --> Strategy[策略选择] --> Result[结构化结果]
  end
  subgraph Memory["个人记忆 Personal Memory"]
    Events[行为事件采集] --> Store[(SQLite 原始事件)]
    Store --> Analyze[统计分析与记忆候选]
    Analyze --> LongTerm[长期记忆提炼]
    LongTerm --> Retrieve[翻译时检索]
    LongTerm -.-> Md[Markdown 摘要导出]
  end
  subgraph Provider["AI Provider 层"]
    P1[Google 免费] --- P2[AI 大模型 OpenAI 兼容] --- P3[DeepL]
    Prompt[Prompt 管理] --- Retry[超时/重试/错误] --- Parse[响应解析统一]
  end
  subgraph Data["数据层"]
    Repo[Repository] --- Migrate[迁移] --- Cache[缓存] --- Backup[备份/导出]
  end
  subgraph System["系统集成"]
    Selection[划词监听/取词] --- Hotkey[全局快捷键] --- OCR[截图 OCR]
    Speech[朗读] --- Clipboard[剪贴板] --- Updater[自动更新]
  end
  UI --> Core
  Core --> Provider
  Core --> Retrieve
  UI --> Events
  Memory --> Data
  Core --> Data
  System --> UI
  System --> Core
```

## 3. 学习闭环（个人记忆的真正架构）

用户真实操作（查询/播放/收藏/纠错/复制/展开详情）
→ SQLite 原始行为事件（append-only，只记事实，不推断）
→ 统计分析与记忆候选（频率、偏好、领域分布、学习行为；候选带置信度与来源）
→ 个人长期记忆（提炼后的稳定偏好、专业知识、纠错规则；用户可审查修改删除）
→ 下一次翻译时按词/术语/领域检索相关记忆，注入翻译核心的选义与 Prompt
→ 翻译结果改善，并产生新的行为事件。闭环成立才算学习，不是计数器。

Markdown 的角色：长期记忆的可读摘要与导出（MEMORY/PROFILE/PREFERENCES/GLOSSARY/
CORRECTIONS/CONTEXTS），由 SQLite 提炼生成、也可人工编辑后回读；
高频检索与统计只走 SQLite，不把事件堆进 Markdown。

## 4. 数据流（一次划词翻译）

取词（SelectionMonitor，既有链路不重写）→ 翻译核心分类与语境分析
（上下文采集开关开时附带前后文，默认关）→ 记忆检索（术语/纠错/偏好）
→ 策略选择（快速/标准/深度；引擎选择）→ Provider 请求 → 结构化结果
→ UI 展示 → 行为事件落库（查询事件；后续播放/收藏/复制/纠错各自落事件）。

## 5. 复用现有代码的边界

保留不重写：SelectionMonitor、Updater、PopupWindow、PopButton、MainWindow、
DesignSystem、SpeechService、ScreenshotOCR、HotkeyManager。
增量重构：TranslationService 拆为翻译核心 + Provider 适配（现有三引擎实现平移）；
HistoryStore JSON → SQLite Repository（导入兼容旧 history.json）；
SettingsView 增加领域/术语/记忆入口（现有分组结构延续）。
新增：PersonalMemory 模块、Glossary 模块、行为事件采集、结构化结果模型与详情 UI。
Windows/扩展：保持现有实现，版本号统一；新功能 Mac 先行（待用户确认）。


## 工程约束补充（2026-12-19）

- 记忆可信度三级：用户明确指定 > 用户确认候选 > 系统自动推断；
  自动推断先候选、达规则才成记忆，永不覆盖用户指定；可关闭自动提炼。
- 隐私授权四分：读上下文 / 本地保存上下文 / 发送上下文给第三方 /
  行为数据提炼记忆，分别开关；上下文采集默认关；读上下文不等于可发送。
- 删除一致性：记忆删除同步处理 SQLite、Markdown、缓存与检索索引并可验证；
  区分删记忆与删全部历史数据。
- 事件可靠性：唯一 ID 去重、记录与聚合分离、聚合可重试可重算、
  发生/入库时间分列、无效事件过滤、异步不阻塞划词主流程。
- 缓存隔离：Key 含原文/方向/上下文/领域/术语库版本/记忆版本/模式/Provider 配置；
  术语或记忆变更使相关缓存失效。
- 词汇模型：Lexeme / Word Form / Part of Speech / Sense / Context Instance 分开，
  关联用稳定 ID。
- 版本独立：App Version 与 Schema Version 分开维护；迁移含备份、兼容检查、
  失败回滚。

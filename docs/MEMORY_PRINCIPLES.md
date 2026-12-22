# Memory Principles
## 目标架构与复用结论
```text
入口/UI -> Memory Runtime(编排/开关/降级) -> Memory Core(统一模型/校验/生命周期)
                                      -> Local Memory Engine(默认) -> SQLite(唯一事实源)
                                      -> AI Memory Engine(可选默认关) -> 候选 -> Core 校验
翻译 -> Memory Retrieval Engine -> 已确认 User Knowledge -> 统一 Translation Context
Markdown = SQLite 派生快照；统计 != 记忆；Soul/Identity 独立
```
名称是职责边界，不为名称重复建模块：现有 DataLayer/MemoryService/MemoryRepository/EventCollector/MemoryInjection 分别承接 Runtime/Core/Local/Retrieval 的雏形；AI Engine 尚不存在。User Knowledge 是已确认知识投影，不是新库。
## 原则
本地自动记忆为基础，离线无 Key 独立；AI 可选默认关，只产候选。来源优先级：用户指定 > 用户确认 > 代码规则推断 > AI 推断；置信度只排序/提示，不能越级。推断未确认不生效。用户可查看依据、确认、修改、拒绝、删除、导出、暂停。删除一致、缓存失效、失败不影响基础翻译。2.3.0 不含 AI 辅助/MCP/同步/向量库。后续：五阶段验收→验证本地记忆改善→决定 AI 范围→单独规划 MCP/同步。与 MEMORY V2 无实质冲突，复用 L0-L3 与现有表。

> 状态：2026-12-22 架构标准化设计，停等验收；不授权生产代码/Schema/数据变更，不启动 AI 辅助、MCP、同步、向量库，不发布 2.3.0。当前五阶段第 4 步 UI 修复，前三步 CI 通过、真机未完整验收。

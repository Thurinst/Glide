# Local Memory Engine
职责：事件采集与幂等、聚合、术语/义项、纠错确认、规则候选、校验、版本/删除/隐私、结构化检索、导出。离线、无 Key、关 AI 时完整可用。
现有证据：EventCollector.record；MemoryService.recomputeAllTerms/recomputeTerm/deleteTerm/deleteHistory/deleteAllMemory；MemoryRepository.generateCandidates/confirmCandidate/rejectCandidate/teachCorrection；MemoryInjection/DataLayer.memoryContext；Schema 的 behavior_events、term_state、glossary、corrections、memory_candidates 等。
边界：不做语义归纳冒充理解；次数只是证据。所有写入经 Core 校验与事务；删除同步缓存与 Markdown 派生视图。

> 状态：2026-12-22 架构标准化设计，停等验收；不授权生产代码/Schema/数据变更，不启动 AI 辅助、MCP、同步、向量库，不发布 2.3.0。当前五阶段第 4 步 UI 修复，前三步 CI 通过、真机未完整验收。

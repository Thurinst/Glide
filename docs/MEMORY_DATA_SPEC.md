# Memory Data Spec
## 统一记录字段
`id`(UUID/稳定ID)、`kind`、`content`、`domain/scenario`、`source_lang/target_lang`、`source_type`、`evidence_refs[]`、`confidence`(0-1)、`confirmation_status`、`lifecycle_state`、`created_at/updated_at/last_used_at`、`version`、`valid_from/valid_until/invalidated_at`、`supersedes_id`、`scope`、`privacy_class`。证据引用指向事件/纠错/批次，不复制敏感原文。
## 类型
事件 event（事实发生）、事实 fact（可核验聚合）、候选 candidate（推断待确认）、已确认 confirmed、语义记忆 semantic（术语关系/场景义项）、画像 profile（窗口弱信号）、偏好 preference（用户选择）。同一内容升级保留 id 谱系与版本，不覆盖历史证据。
## 来源与置信度
`user_specified > user_confirmed > local_rule_inferred > ai_inferred`。confidence 与 source_type 分开存、分开显示；高置信 AI 仍低于低置信用户确认。冲突先比 scope/当前语境，再比来源等级，再比更新时间/置信度。
## 现有映射
behavior_events=事件；term_state/word_statistics=事实聚合；memory_candidates=候选；glossary/corrections=已确认/指定；lexemes/word_forms/senses/domains=语义骨架；user_profile_snapshots=画像；user_preferences/SoulPreferences=偏好。缺口：统一 evidence_refs、last_used_at、失效/取代链、AI 来源批次字段未完整落地，实施须另批迁移。

> 状态：2026-12-22 架构标准化设计，停等验收；不授权生产代码/Schema/数据变更，不启动 AI 辅助、MCP、同步、向量库，不发布 2.3.0。当前五阶段第 4 步 UI 修复，前三步 CI 通过、真机未完整验收。

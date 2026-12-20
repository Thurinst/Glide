# V1 开工前最终设计核对（只核对，不编码）

核对对象：docs/MEMORY_V2_DESIGN.md（commit 9cd1f32，本地与 staging 一致，154 行全文已读）。

## 1. V1 范围与五阶段一致性 ⚠️ 两处需用户裁决
§18 唯一五阶段表。V1（阶段一）范围：事件日志+L1 状态+五 MCP 读接口+记忆面板基础+删除/关闭。
- **记忆检索/翻译增强/基础反馈不在 V1**：检索注入在 §9 设计、阶段二（提炼/冲突）与阶段三（MCP 翻译+受控反馈）落地。原因：先保证事件与 L1 数据质量，无数据时注入无从验证；但这与更早「第一阶段含检索/增强/基础反馈」的划分不同，属范围后移，**不静默缩减，特此明示待确认**。建议默认：V1 含本地检索只读验证（面板查词条），翻译注入与反馈放阶段二。
- ⚠️ §18 V1 写「五 MCP 读接口」但同行「禁止提前：MCP」，且阶段三才「MCP 只读+翻译」——自相矛盾。默认裁决建议：V1 只做本地数据层读接口（供面板），MCP 协议层整体阶段三；或 V1 含 stdio 只读 MCP。二选一待确认。

## 2. 9 个 MCP 工具清单（§12/§12.4 核对一致）
| 工具 | scope | 读写 | 授权 |
|---|---|---|---|
| translate_text（可选 context；translate_with_context 废弃别名） | translate | 写（计额度） | token+scope，阶段三 |
| lookup_term（get_term_detail 别名） | memory.read | 读 | token+scope |
| query_memory | memory.read | 读 | 同上 |
| get_high_frequency_terms | memory.read | 读 | 同上 |
| get_hard_terms | memory.read | 读 | 同上 |
| get_due_reviews | memory.read | 读 | 同上 |
| get_user_preferences（get_translation_preferences 废弃别名） | preferences.read | 读 | 同上 |
| record_feedback | feedback.write | 写（幂等、默认待确认） | 服务端校验，标注非授权 |
| subscribe_memory_digest | subscription.write | 写 | 同上 |
数量 9 与 §12.4.3 一致；§12 工具行另列别名名，正式工具以本表为准。V1 五读接口=profile/high_frequency/hard_terms/term_detail/due_reviews（§18），与上表读工具对应关系待 §1 裁决后冻结。

## 3. V1 验收矩阵
§19 六入口（划词/双击/复制/截图OCR/主窗口/MCP）×事件/词条/词义/统计/朗读点击/重复/时间窗，端到端真实操作禁手工塞库。V1 本地五入口全过为验收门；MCP 行随阶段三。朗读点击原文/译文各+1、重复再查不去重、本地时区窗口均在矩阵内。

## 4. V1 排除项（§18 禁止提前列）
远程 MCP 服务、主动推送/digest、跨设备同步、向量检索、FSRS 高级复习（V1 due 仅简单间隔 §16）、MCP 翻译工具（§25）。均无批准不开发。

## 5. B8+C 关闭证据（grep 核实，行号为当前文档）
B1 字段补齐 §3.1 行29（play_threshold_met/trigger/recorded_at 在列清单）；B2 信任枚举 §10.1 行63 映射表；B3 dedup 仅幂等 §6 行47；B4 due 简单间隔 §16 行102 algorithm=simple；B5 client_quota §3.5 行33；B6 context scope §10.1 行64 context_hash 定义；B7 六开关矩阵 §11 行66；B8 memory_candidates 废弃迁移 §3.5 行33。
C：JSON Schema 冻结 §12.4 补充行91；evidence ≤120字脱敏行91；公式可计算定义行91；测试集每类≥20行91+§19；迁移<1分钟不停机行91+§3.6；translate 限流30/min行91；术语形态匹配行91+§9；A/B 词条分桶行91+§20；首次授权 UI 行91；MCP 宕机解耦 §12.4.1 行85。
注：C 项多为一行式规格，JSON Schema 示例本身未附（写明随 V2 接口冻结），属已声明的后置，非遗漏。

## 6. 文档与未验证
路径 docs/MEMORY_V2_DESIGN.md，commit 9cd1f32；变更摘要：6 blocker 默认决策+B8 修正+C 补充入正文。未验证 §22 八项（客户端连接×3、公式、质量提升、FSRS、远程部署、向量），含方法/通过条件/降级/阻塞阶段；无一阻塞 V1 本地部分，质量提升阻塞阶段一验收结论。

## 结论
除 §1 两处范围裁决外，规格可开工。等用户批准 V1 并裁决：(a) 检索/注入/反馈后移是否认可；(b) V1 五读接口是本地数据层还是含 stdio MCP。

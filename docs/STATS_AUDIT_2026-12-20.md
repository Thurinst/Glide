# 翻译次数与播放次数统计专项核查（2026-12-20）

结论：**未完成。** 当前只有数据库字段、事件类型定义与手动聚合逻辑；
用户操作到统计结果的完整链路没有打通。不得宣称统计功能已实现。

## 逐项核查

### 1. 翻译查询次数：部分采集，未形成统计
- 采集入口仅一处：main.swift:238 `DataLayer.shared.recordQuery(text:)`
  （划词/弹窗路径）。主窗口输入翻译、历史重查不记录。
- 分类粗糙：DataLayer.swift:86-98 按空格与长度 60 粗分词/短语/句，
  不是语言学分类；同一单词多次查询会各写一条事件（可累计的原始事实在）。
- **致命缺口**：recordQuery 不写 form_id/sense_id（恒为 NULL）；
  聚合 SQL（EventCollector.swift:139-165）`WHERE form_id IS NOT NULL`，
  因此真实使用产生的事件全部被排除，word_statistics 永远为空。
- 词形/词性/词义区分：表结构有 lexemes/word_forms/parts_of_speech/senses，
  但查询时从不创建或关联这些行，无关联即无区分。

### 2. 播放次数：未采集
- 事件类型 play_original/play_translation 已定义（EventCollector.swift:11-12），
  word_statistics 有独立两列（Schema.swift:109-122），设计上不合并。
- 但全项目无任何播放事件写入：PopupWindow/MainWindow 的朗读按钮只调用
  SpeechService.speak，不记录事件。
- SpeechService 无 AVSpeechSynthesizerDelegate、无 didFinish 回调，
  无法判断实际播放成功；「失败不计数」无从实现。

### 3. 统计维度：字段有，查询无
- first_query_at/last_query_at/query_count/play 两列在表与聚合 SQL 中存在。
- 日/周/月统计：无任何按时间窗查询代码。
- UI 展示：无任何统计界面或数字展示位置。

### 4. 数据链路
- 独立事件：查询事件有 UUID 去重、异步写入、重试（EventCollector）。
- 精确关联：无（form_id/sense_id 恒空）。
- 自动更新：recomputeStatistics 在 App 内从不被调用，仅测试手动调用；
  无定时/事件后触发。
- 追溯：事件表保留原始事实，理论可追溯，但因无 form_id 无法按词追溯。
- 重启正确性：事件落 SQLite 可持久；但统计表为空，谈不上正确。

### 5. 测试证据
- Tests/main.swift:50-61 手工构造带 formID 的事件后手动 recompute，
  验证 play 两列分离（stats play original/translation separate，CI 通过）。
- 该测试绕过了真实采集入口，证明的是聚合 SQL，不是产品链路。

## 差距清单（实现需补齐，属 Phase 3/4/5 范围，本轮不做）
1. 查询时解析并关联 lexeme/form（词形归一、test/testing 关联不合并），
   词性/词义在翻译核心产出后关联 sense。
2. 主窗口、历史等所有查询入口统一记录。
3. SpeechService 增加播放完成回调，成功才写 play_original/play_translation，
   区分原文/译文与自动朗读。
4. 聚合自动触发（事件写入后增量或定时），并提供日/周/月/累计查询。
5. UI 展示（学习仪表盘，Phase 5）与按词详情追溯原始事件。
6. 端到端测试：模拟真实入口操作后断言统计数字，而非手工塞事件。

本轮只核查报告，未改核心架构，未启动 Phase 3，未发布 2.3.0。

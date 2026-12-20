# Phase 3 实施计划：统计完整闭环（方案设计，待用户确认）

授权边界：仅方案设计；确认后才编码。不发布 2.3.0、不创建 Release。
目标：解决统计审计六项差距（docs/STATS_AUDIT_2026-12-20.md、STATS_SPEC.md），
从数据模型、事件采集、聚合到 UI 形成闭环，不做零散修补。

## 1. 现状与根因（已核查）
- 查询事件仅划词路径预埋、翻译前记录、不写 form_id/sense_id；
  聚合 WHERE form_id IS NOT NULL 排除全部真实事件。
- 播放事件无人写入；SpeechService 无播放完成回调。
- 无时间窗查询、无 UI、无自动聚合触发。

## 2. 架构设计
统一统计服务 StatisticsService（Data 层），所有入口只调用它：
- recordTranslationSuccess(text, translation, sourceLang, targetLang, entry)
- recordPlaybackSuccess(text, kind: original/translation, trigger: manual/auto, entry)
UI 不直接写事件表；失败/取消/切换展示不调用。

入口清单：主窗口手动、主窗口反向、划词、双击、⌥D 快捷键、
截图 OCR、静默 OCR（识别后翻译成功才记）、剪贴板监听翻译。
每个入口在「成功生成结果」处调用，entry 字段区分来源。

## 3. 数据流
用户操作 -> 翻译成功 -> StatisticsService 分类（词/短语/句/段落）
-> 解析/创建 lexeme+word_form（归一化小写、test/testing 经
word_form_relations 关联不合并）-> sense 关联（有词性/词义信息时，
否则 sense_id 空但 form_id 必填）-> behavior_events 独立事件（UUID 去重）
-> 增量聚合 word_statistics -> UI 查询（日/周/月/累计）-> 下钻原始事件。

播放：SpeechService 增加 AVSpeechSynthesizerDelegate，
didFinish 时回调 StatisticsService；didCancel/失败不记。
原文/译文两列独立；自动朗读与手动点击以 trigger 区分。

## 4. 数据库变更（Schema v1 -> v2，安全迁移）
- behavior_events 新增列：entry TEXT、source_lang TEXT、target_lang TEXT、
  category TEXT（word/phrase/sentence/paragraph）、trigger TEXT。
  全部带默认值，旧事件可读。
- 迁移：沿用现有备份+事务+完整性检查；迁移失败回滚并保留 v1 库；
  App/Schema 版本独立。历史与配置不动。
- 索引：(category, occurred_at)、(entry, occurred_at) 支持维度查询。
- word_statistics 保留；新增按日聚合视图或查询时按 occurred_at 分组，
  不另建冗余表（数据量小，查询聚合足够；可追溯原始事件）。

## 5. 分类规则
- 单词：无空格且长度<=30 且以字母为主；短语：2-5 词或含空格短文本；
  句子：含句末标点或 6 词以上单句；段落：多句或长度>200。
  中文按字数与标点对应分档。规则写单测固定。
- 语言方向：实际检测方向入事件，不用界面选择冒充。

## 6. 自动聚合与 UI
- 事件写入后增量更新对应 form 的 word_statistics（同事务或队列串行），
  启动时全量重算校验一次（可重算、可追溯）。
- UI：主窗口新增「统计」页（原生 AppKit，沿用 DesignSystem）：
  今日/本周/本月/累计四档，查询次数、原文播放、译文播放三数分列；
  词/短语/句/段落分布；高频词列表可下钻看原始事件时间线。

## 7. 验收标准与测试证据
1. 各入口翻译成功各 +1，entry/方向/分类正确（端到端：走真实入口函数）。
2. 同词连翻 3 次 +3；失败/取消/切换展示不增加。
3. 原文播放成功 +1、译文 +1 两列独立；播放取消不增加。
4. 日/周/月/累计与原始事件手工核对一致；重启后不变。
5. test/testing 分开统计且可关联查询；词性/词义不同不错误合并。
6. 旧库 v1->v2 迁移后历史/Key/配置完好（真实旧数据副本测试）。
7. 专项补验：朗读双按钮、改 Key 保存、失败提示、重启 Key 持久化。
测试：数据层单测 + 入口级集成测试（真实调用链，非手工塞事件）+ CI 全绿
+ 开发包真机复验。禁止只用模拟事件冒充。

## 8. 风险评估
- 入口遗漏：以入口清单逐项勾验 + grep 翻译调用点复核。
- 重复计数：成功回调单点调用 + 事件 UUID；自动翻译防抖不重复记。
- 播放回调误记：仅 didFinish 且文本匹配当前播放才记。
- 迁移损坏：备份+事务+失败回滚；真机先备份再升级。
- 性能：事件量小，增量聚合 O(1)；UI 查询走索引。
- 范围：不引入第三方依赖；不改翻译引擎与界面布局（仅加统计页）。

## 9. 实施顺序（确认后）
A 数据层：Schema v2 + StatisticsService + 分类/关联 + 单测。
B 入口接入：逐入口成功点调用 + 播放回调 + 集成测试。
C UI 统计页 + 下钻。
D CI + 开发包真机验收（含专项补验），停等验收，不发布。

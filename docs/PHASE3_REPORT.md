# Phase 3 验收报告（2026-12-20）

状态：开发完成，CI 通过，待用户真机验收。未发布 2.3.0，未创建 Release。

## 需求与实现对应表
| 需求 | 实现 | 证据 |
|---|---|---|
| 所有入口成功翻译记录 | StatisticsService 统一入口；主窗口/反向/划词/截图成功处调用，翻译前记录已删 | main.swift、MainWindow.swift 成功分支；CI stats 用例 |
| form/sense 关联 | 归一化创建 lexeme+word_form，form_id 必填；testing 独立关联不合并 | stats events all have form_id、normalized form PASS |
| 原文/译文朗读独立、播放成功才记 | SpeechService didFinish 回调，取消不记，防重复，trigger 标识 | playback separate/trigger PASS；真机未验 |
| 词/短语/句/段落+语言方向 | 分类规则中英分档，事件存 category 与实际方向 | classify/direction PASS |
| 时间范围+自动聚合+UI | 日/周一始/月/累计本地时区；增量聚合可重算；统计窗口 | today/week/incremental equals recompute PASS |
| 可追溯防重复/失败计数 | 原始事件唯一事实源，UUID 去重，失败不调用记录 | repeats counted、empty/failed not counted PASS |
| 历史不伪造 | 旧事件新列为空，统计页标注起始时间 | migration v2 old event preserved PASS |
| 迁移安全回退 | v1->v2 备份+事务，失败回滚 | migration/bad migration/backup PASS |

## 测试实际结果
CI #22（提交 83222cd）：100 PASS、ALL PASS、BUILD_OK、XCODE_BUILD_OK。
https://github.com/Thurinst/Glide/actions/runs/50640772707
注：此前 #19/#20 编译失败（CI 文件清单、函数重载歧义）已修复，
测试本身当时亦 100 PASS。

## 真机验收清单（待用户）
1. 安装开发包，旧历史/Key 完好，数据库自动升级。
2. 主窗口翻译 hello，统计页今日翻译 +1；再翻一次 +1。
3. 划词翻译一次，+1；截图翻译一次，+1。
4. 朗读原文/译文各一次，对应列各 +1；中途打断不增加。
5. 统计页四档、分类、语言方向、空状态与起始时间说明。
6. 专项：改 Key 保存、失败提示、重启后 Key 持久化。

## 已知问题与未验证项
- 真机：统计窗口显示、朗读回调、真实旧库升级、专项四项——未验证，不标 PASS。
- 静默 OCR 只复制不翻译，不计数（符合口径）。
- sense 关联仅在有词性词义信息时，当前多数事件 sense_id 为空（form 关联完整）。


> 口径变更（2026-12-21 用户定）：朗读统计改按喇叭点击次数，点原文喇叭原文朗读+1、点译文喇叭译文朗读+1，不论播放完成/打断；自动朗读非点击不计。此前「播放成功才计数」作废。

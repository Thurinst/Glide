# V1 剪贴板隐私边界修复交付报告

> 2026-12-21。按用户裁决执行方案 B。未改 Schema、未触 P0 路径、未发布。
> 代码已同步 staging，未 push（等主 agent 推送后 CI 实跑）。

## 1. 修改前后调用链

**前**：`checkClipboard`（clipboardWatch 默认开）→ 读剪贴板文本 → `translateText(copy)`
→ 弹窗+发引擎 → 成功后写 history.json（不经采集门）+ 事件（excluded 只在此拦）。

**后**：
1. 启动（监听启动前）：`ClipboardPrivacyMigration.runIfNeeded()` 一次性迁移。
2. `checkClipboard`：开关关直接返回（不读文本）；changeCount 变化后、**读文本之前**
   过 `ClipboardGate` 前置门（前台 App 近似来源 × 排除名单快照，fail-closed），
   拦下即返回——不读文本、不弹窗、不发引擎、不创建 Task、不写任何持久化。
3. 放行才读文本，门处捕获的 frontApp 经 `sourceAppOverride` 传入，归属不漂移。
4. 异步回调写 history.json/记忆前 `canPersist` 复查（触发后才加入排除的第二道防线）；
   记录层 `shouldCollect` 原有采集门保留为第三道。

## 2. 文件变更清单（7 文件）

| 文件 | 改动 |
|---|---|
| `Data/MemoryService.swift` | 新增 `ClipboardPrivacyMigration`、`ClipboardGate` 纯逻辑；`MemorySettings.onExcludedAppsChanged` 回调 |
| `Data/DataLayer.swift` | `excludedAppsSnapshot`（nil=未加载）主线程同步，名单变化自动更新 |
| `TranslationService.swift` | `clipboardWatch` 默认 `?? true` → `?? false` |
| `main.swift` | 启动迁移+提示；前置门；sourceAppOverride；回调 canPersist 复查 |
| `SettingsView.swift` | 复制翻译文案明示发送引擎；新增两开关独立说明 hint |
| `MemoryPanelWindow.swift` | 排除确认文案：复制不自动翻译、手动仍可翻不采集、关采集不停止发送 |
| `Tests/main.swift` | 新增隐私组 17 项断言 |

未改：Schema、HotkeyManager、ScreenshotOCR、InteractionSafety、StatisticsService。

## 3. 迁移逻辑

- 标记键 `clipboardPrivacyMigrationVersion=1`（UserDefaults，非 Schema）。
- 首启：无标记 → 写 `clipboardWatch=false` + 打标记；原本为开才弹提示
  「复制翻译已关闭…可在设置重新开启；开启后文本会发送给引擎」。
- 新安装：默认值即关，迁移只打标记不弹窗。原本已关：不弹窗。
- 用户重新开启后：标记已存在，后续启动/升级永不覆盖。不动其他设置。

## 4. 敏感 App 前置拦截与持久化核查

门判定（任一成立即拦）：名单未加载（DataLayer 未就绪/DB 异常）、前台识别失败
（nil/空）、前台=本 App、命中 excluded_apps。

全持久化路径核查：copy 入口的写入只有三处——`HistoryStore.add`（history.json）、
`DataLayer.recordTranslationSuccess`（behavior_events→term_state/term_contexts）、
朗读 auto 事件。前置门拦下时 Task 不创建，三处均不发生；回调复查覆盖
「触发后加入排除」；`translation_history` 表仅旧 JSON 导入写入，copy 路径不写；
翻译缓存 copy 路径不写。手动入口（划词/双击/⌥D/截图/主窗口）不受门影响，
excluded 仍只拦其采集（既有口径）。

## 5. 技术限制（如实说明）

NSPasteboard 不提供可靠的剪贴板写入者身份，来源只能用检测时刻（1 秒轮询）
的前台 App 近似：敏感 App 复制后 1 秒内切到普通 App，可能误放行并发送；
反之可能误拦。识别不确定时已 fail-closed 放弃自动翻译，但**不承诺绝对可靠的
敏感 App 隔离**。代码注释、设置页 hint、本报告均已注明。根本解不存在
（macOS 无此 API）；前台切换时间线缓解方案留待后续评估，本次未做。

## 6. 测试证据

- 新增 17 项断言：新装默认关、迁移只一次/提示条件/保留其他设置/重开不覆盖、
  门六种判定、连续复制独立判定、两开关独立。
- 本地 VM 无 swiftc，未本地实跑；括号平衡与双树 diff 已核。须 CI macos 实跑确认
  （预期 160+17=177 PASS、BUILD_OK、XCODE_BUILD_OK）。

## 7. 真机验收步骤

1. 升级首启：弹「复制翻译已关闭」；设置里开关为关；普通复制无弹窗、无新事件
   （`tools/memory_diag.sh events`）、历史无新增。
2. 手动开启复制翻译，重启 App：仍开（迁移不覆盖）；普通 App 复制正常弹窗+记事件。
3. 记忆面板把某 App 加入排除，在其内复制：无弹窗、无事件、无历史；切普通 App 恢复。
4. 关记忆采集、开复制翻译：弹窗正常、无新事件（两开关独立）。
5. 快速切窗复制：记录实际行为，对照 §5 已知限制。
6. 五入口各翻一次正常；P0 回归：连按 ⌥S 不叠暗、Esc 取消、紧急取消、⌥A 连按。

完成后停 V1 验收，不进阶段二、不发布 2.3.0。

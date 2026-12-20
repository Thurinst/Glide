# V1 隐私边界修改评估（剪贴板默认关 + 敏感 App 前置拦截）

> 状态：**只评估，未改代码**。2026-12-21。等用户确认方案后再执行；执行后仍停 V1 验收，不进阶段二、不发布 2.3.0。

## 0. 结论先行

- 改动面小：3 个文件实质修改（`TranslationService.swift` 默认值、`main.swift` 前置门、`SettingsView.swift` 文案），`MemoryService.swift` 加一个只读查询接口。**不改 Schema**（见 §7）。
- 两个必须先说清的事实：
  1. **「已保存设置」无法区分真假**：现有设置页任一复选框变化都会 `saveAll()` 全量写入（SettingsView.swift:159,327-366），包括从未碰过「复制翻译」的用户——只要改过任何设置，`clipboardWatch=true` 就已被显式落盘。按裁决字面执行（有值保留、无值关），这批人升级后仍是开。见 §2 选项。
  2. **剪贴板没有来源 App API**：`NSPasteboard` 不提供写入者。只能用「检测到 changeCount 变化那一刻的前台 App」近似，轮询间隔 1 秒，用户复制后 1 秒内切走会误判。只能做到尽力识别 + 识别失败时 fail-closed（宁可不翻），不能承诺 100%。见 §3.3。

## 1. 涉及文件与调用链（现状）

### 1.1 复制翻译链

```
main.swift:363-389 startClipboardWatcher/checkClipboard（1s Timer 轮询）
  guard clipboardWatch（TranslationService.swift:140-143，默认 ?? true ← 问题源）
  changeCount 变化 → 读字符串（1–5000 字）→ 去重（lastClipboardHandled/lastTranslatedResult）
  → translateText(entry:"copy")（main.swift:294）
      sourceApp = 当前前台 bundleIdentifier（main.swift:295，此时才取，已晚于复制动作）
      popup.show → TranslationService.translateAllEngines / polish（文本已发送引擎）
      成功 → HistoryStore.add（recordSelectionHistory 开时，history.json）
           → DataLayer.recordTranslationSuccess → StatisticsService.recordTranslationSuccessSync
             → shouldCollect(appContext:) 拦截点（StatisticsService.swift:197）
               MemorySettings.shouldCollect = collectEnabled && !excludedApps.contains（MemoryService.swift:145）
```

即：excluded_apps 目前只在最后一环拦「写事件」，弹窗、引擎发送、history.json 都已发生。且 history.json 写入**连采集门都不经过**，只受 `recordSelectionHistory` 控制——敏感 App 的复制文本现在会进历史。

### 1.2 相关文件清单

| 文件 | 现状角色 | 本次是否改 |
|---|---|---|
| `TranslateApp/TranslationService.swift:140` | `clipboardWatch` 默认 `?? true` | 改默认值 |
| `TranslateApp/main.swift:363-389` | 轮询+触发；`translateText:294` 统一编排 | 加前置门 |
| `TranslateApp/SettingsView.swift:68,298,360` | 复选框文案/读写；saveAll 全量写 | 改文案+说明 |
| `TranslateApp/Data/MemoryService.swift:96-148,453-475` | MemorySettings（collect/retrieval/excludedApps）、add/removeExcludedApp | 加只读接口 |
| `TranslateApp/Data/StatisticsService.swift:197,231,262` | 三处 shouldCollect 采集门（翻译/朗读/完成） | 不改（保留为第二道防线） |
| `TranslateApp/Data/DataLayer.swift:41-92` | 异步 bootstrap，isReady 前 memoryService 为 nil | 见 §3.4 时序 |
| `TranslateApp/SelectionMonitor.swift:115` | ⌥D `translateClipboardOrSelection`，source="copy" | 见 §4 |
| `TranslateApp/MemoryPanelWindow.swift:290-323` | 排除 App 的 UI 入口（手输 bundle id） | 文案微调（可选） |
| `Tests/main.swift` | 现无 clipboardWatch/前置门测试 | 新增 |

## 2. 设置迁移方案

现状：`d.object(forKey:"clipboardWatch") as? Bool ?? true`，无 `register(defaults:)`。改动就是把 `?? true` 改 `?? false`，语义自动满足裁决 1/3/5：

- 新安装：无值 → false，默认关 ✓
- 未保存过设置的旧安装：无值 → false，按关 ✓
- 已保存：保留原值 ✓（字面）

**但 §0 事实 1 的坑**：saveAll 全量写使「保存过」≠「选过」。三个选项：

| 选项 | 做法 | 代价 |
|---|---|---|
| A 字面执行（推荐先行） | 只改默认值 | 改过任意设置的老用户仍默认开，靠设置页新说明让其自查 |
| B 一次性强制关+提示 | 升级首启若无迁移标记则写 false 并弹一次说明，用户可再开 | 违背「保留已保存」字面，但更贴隐私意图；需新增一个 UserDefaults 标记键 |
| C 区分真伪 | 不可能，历史数据无此信息 | — |

建议 A，但把事实告知用户由其拍板；若选 B，标记键 `clipboardWatchPrivacyMigrated`，只执行一次。

附带修正（防未来同类问题）：saveAll 改为只写变化项，或至少 clipboardWatch 只在该复选框自身变化时落盘。否则新用户改个引擎设置，又把「关」写成显式值——虽与默认一致无害，但再次污染「是否选过」的语义。建议本次一并做（小改）。

## 3. 敏感 App 前置拦截方案

### 3.1 门的位置

在 `checkClipboard()` 内、读剪贴板字符串**之前**（连文本都不读），顺序：

```
guard clipboardWatch else return            // 现有
guard changeCount 变化 else return          // 现有
let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
guard 前置门(front) else { 同步 changeCount; return }   // 新增：不读文本、不弹窗、不发引擎、不写任何记录
读字符串 → 去重 → translateText(entry:"copy", sourceApp: front)  // sourceApp 改为门处捕获值传入，不再在 translateText 内重取
```

`translateText` 增加可选参数 `sourceAppOverride`，copy 入口传入门处捕获的前台 App，避免弹窗/异步期间切窗导致记录归属漂移；其他入口不传、行为不变。

### 3.2 门的判定（fail-closed）

前置门 = 以下任一成立则拦截：

1. front 为 nil/空（识别失败）→ 拦。理由：自动触发场景无用户明确意图，宁可漏翻不可误发。代价：极少数前台识别失败时复制不翻，用户可手动 ⌥D。
2. front == 本 App bundle id → 拦（自己复制译文已有去重，此为兜底）。
3. front ∈ excludedApps → 拦。
4. excludedApps 尚未加载（DataLayer 未 ready）→ 拦，见 §3.4。

### 3.3 来源识别的固有限制（必须告知用户）

- 轮询 1 秒：复制发生在两次轮询之间，检测时前台可能已切换。场景：敏感 App 复制 → 1 秒内切到浏览器 → 门看到浏览器，放行，敏感文本被发送。反之亦然（误拦）。
- 缓解（可选，二期再议）：监听 `NSWorkspace.didActivateApplicationNotification` 记录前台切换时间线，检测到变化时用「changeCount 变化窗口内出现过的前台 App 集合」判定，集合中含 excluded 即拦。仍非精确（不知道复制确切时刻），但把误放行窗口压到最小。**本次建议先不上**，保持改动小；把限制写进设置说明。
- 根本解不存在：macOS 不提供剪贴板写入者。产品文案不得承诺「敏感 App 复制绝不外发」，只能说「在敏感 App 内复制时不自动翻译」。

### 3.4 时序：excludedApps 加载晚于监听启动

`DataLayer.start()` 异步 bootstrap（DataLayer.swift:41），`startClipboardWatcher()` 在启动流程同步执行。启动后最初一段时间（开库+迁移+recomputeAllTerms，可能数秒）`memoryService` 为 nil、excludedApps 未知。现状下这段时间复制翻译照常触发且事件因 isReady=false 静默不记（但文本已发送）。

方案：DataLayer 暴露 `excludedAppsSnapshot: Set<String>?`（nil=未加载），bootstrap 完成时赋值，add/removeExcludedApp 后同步更新；前置门见 nil 即拦（§3.2-4）。若 DB 损坏永远未 ready，复制翻译将永久不触发——这是 fail-closed 的必然结果，需在记忆面板已有 lastError 提示外，设置页说明里写明「记忆库异常时复制翻译暂停」。手动入口不受影响。

备选：excludedApps 镜像一份到 UserDefaults 供同步读。缺点是双写一致性；不推荐，snapshot 方案够用。

### 3.5 异步回调绕过

- 翻译 Task 回调（main.swift:310-355）只写结果与记录，记录层有 shouldCollect 第二道门；前置门拦下后根本不会创建 Task，无回调可绕。
- 触发后用户再把该 App 加入排除：进行中的翻译会完成并弹窗，记录被 shouldCollect 拦（settings.reload 已更新）。可接受；若要更严，回调写记录前复查 excluded——shouldCollect 已是复查。弹窗与已发送无法撤回，属既成事实，说明中注明。
- SelectionMonitor 模拟 Cmd+C 兜底期间 checkClipboard 已有 `isCopyingSelection` 同步计数跳过（main.swift:374），不会把兜底复制误判为用户复制；前置门加在其后不影响。
- 静默 OCR 写剪贴板（main.swift:93-95）会触发 changeCount：现状靠 lastClipboardHandled/lastTranslatedResult 去重并不完全覆盖（OCR 文本≠译文时可能触发一次复制翻译）。本次前置门不解决此既有问题，建议顺手在 onSilentText 里同步 lastClipboardChangeCount（一行，与 monitor.onClipboardSettled 同法）。列为可选小修，待确认。

## 4. 五个入口影响

| 入口 | entry 值 | 受前置门影响 | 说明 |
|---|---|---|---|
| 划词 | selection | 否 | 用户明确选中动作；excluded 只拦采集（现状保留）。若按「敏感 App 内任何翻译都不发」理解则需另行裁决——那会使排除名单变成翻译黑名单，与现 UI 文案「排除采集」不符，**不建议**，请用户确认口径 |
| 双击 | double_click | 否 | 同上 |
| 复制（自动监听） | copy | **是，本次目标** | 无明确意图的自动触发，前置拦截 |
| ⌥D 手动 | copy（SelectionMonitor:116） | 否（建议） | 用户按键明确意图；但 entry 与自动复制同名，统计无法区分。建议顺手拆 entry="copy_manual"，否则验收时「复制入口计数」混杂。改动一行+统计口径说明，待确认 |
| 截图 OCR | screenshot | 否 | 用户框选明确意图；sourceApp 为当时前台，采集门照旧 |
| 主窗口 | main_window | 否 | sourceApp=本 App，excluded 不命中 |

## 5. 并发与异常

- checkClipboard 在主线程 Timer 回调，前置门只读内存 Set 与 NSWorkspace，O(1)，不阻塞主线程、不碰 DB。
- excludedAppsSnapshot 跨线程：bootstrap 在 utility 队列赋值、主线程读取。需主线程赋值（DispatchQueue.main.async 回写）或加锁；方案用主线程回写，add/remove 本就在 UI 线程调用 MemoryService（面板），同步更新 snapshot 无竞态。
- Timer 生命周期不变：applicationWillTerminate 已 invalidate（main.swift:251）。关闭 clipboardWatch 时 Timer 仍每秒空转 guard 返回——现状如此，本次不改（可优化为开关变化时启停，非必须）。
- 异常：frontmostApplication 为 nil 已 fail-closed；excludedApps 含空字符串时 §3.2-1 已覆盖。

## 6. 设置页隐私说明（§三评估）

现状文案（SettingsView.swift:68）：「复制翻译：复制文字后自动翻译出悬浮窗（关掉则复制不翻译）」——未提发送引擎，未与记忆采集区分。记忆采集开关在记忆面板（MemoryPanelWindow.swift:290），不在设置页，两处无交叉说明。

建议文案（不新增控件，只改字+加一行小字说明）：

- 复选框：「复制翻译：复制文字后自动翻译（默认关；开启后复制的文本会发送给当前翻译引擎）」
- 其下小字：「与『记忆采集』相互独立：复制翻译决定是否监听复制并发送翻译请求；记忆采集（记忆面板内）决定翻译行为是否写入本地记忆。关闭记忆采集不会停止翻译请求发送。」
- 记忆面板采集开关旁加一句：「关闭后仍会正常翻译并发送文本给引擎，只是不写入本地记忆。敏感 App 排除：自动复制翻译不触发、行为不采集；手动划词/截图仍可翻译但不采集。」

开启时是否弹确认框：不建议每次弹（打扰），文案已明示；首次开启弹一次可作选项，待用户定。

## 7. Schema

**不需要改。** excluded_apps 表（Schema.swift:201）、user_preferences 均已存在；clipboardWatch 在 UserDefaults；snapshot 为内存态。选项 B 若采纳只加 UserDefaults 标记键，仍不动 Schema。

## 8. P0 路径影响

- 热键（HotkeyManager）、截图遮罩（ScreenshotOCR 单会话/Esc/超时）、紧急取消（emergencyCancel:231）、⌥A 防抖：**均不触碰**。
- 前置门在主线程同步 O(1) 判定，无窗口创建、无任务创建、无重试、无监听器增减。
- 唯一行为变化：copy 入口在门拦下时不弹窗——弹窗更少，不产生无法退出状态。
- 回归重点：连按 ⌥S 不叠暗、Esc 取消、⌥A 连按、紧急取消，照 V1 清单复跑一遍即可。

## 9. 测试用例（新增）

单元/逻辑（Tests/main.swift，需把门判定抽为纯函数 `ClipboardGate.decide(front:excluded:loaded:)` 才可测）：

1. 无保存值 → clipboardWatch == false；保存 true/false → 原值。
2. front ∈ excluded → 拦；front ∉ excluded → 放；front=nil/空 → 拦；loaded=false → 拦；front=本 App → 拦。
3. shouldCollect 第二道门原有行为不回归。

真机（验收时执行，用诊断脚本对账）：

4. 新装/清设置后普通复制：无弹窗，`memory_diag.sh events` 无新 copy 事件，历史无新增。
5. 开启复制翻译，普通 App 复制：弹窗+事件 source=copy 正常。
6. 把某 App 加入排除，在其内复制：无弹窗、无事件、无历史新增；切到普通 App 复制恢复。
7. 关闭记忆采集但开复制翻译：弹窗正常、无新事件（证明两开关独立）。
8. 启动后立即（数据层未就绪窗口）在排除 App 内复制：不触发。
9. 复制后 1 秒内快速切窗：记录实际行为，与 §3.3 限制对照（预期可能误判，属已知限制非缺陷）。
10. P0 回归四项（§8）。

## 10. 待用户确认事项

1. §2 选项 A（字面保留已保存值）还是 B（一次性强制关+提示）？
2. §4 口径：excluded 只拦自动复制+采集，手动划词/双击/截图/⌥D 在敏感 App 内仍可翻译（不采集）——是否认可？
3. ⌥D entry 拆为 copy_manual 是否本次做？
4. 静默 OCR 同步 changeCount 的一行小修是否本次做？
5. 首次开启复制翻译是否弹一次确认？

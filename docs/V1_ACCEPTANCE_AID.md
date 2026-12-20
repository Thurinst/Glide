# V1 真机验收辅助（只读诊断与说明）

> 只读：不改功能、不改 Schema。库路径：`~/Library/Application Support/无感翻译/TranslationMemory/memory.db`
> 诊断脚本：`tools/memory_diag.sh`（sqlite3 `-readonly` 打开，只 SELECT；已用样例库实测三模式输出）。

## 1. 最近事件只读查看

```bash
./tools/memory_diag.sh events 20     # event_id/request_id/时间/source/action/term_id/result/trigger/engine
./tools/memory_diag.sh counts        # source×action×trigger 计数 + 各表行数
```
等价 SQL：`SELECT id,request_id,datetime(occurred_at,'unixepoch','localtime'),source,action,term_id,result FROM behavior_events ORDER BY occurred_at DESC LIMIT 20;`

## 2. 单词条 L1 明细对账

```bash
./tools/memory_diag.sh term hello    # lemma 或完整 term_id（如 hello|en）均可
```
输出三段：`term_state` 全字段（主动翻译 translate_count、原文点击 play_original_click、译文点击 play_translation_click、自动播放 auto_play_count、完成数 *_completed、独立上下文 distinct_contexts、独立天/App、首末时间、四分数、tags）+ `term_contexts` 明细 + 该词最近 20 条事件，可逐项与 L1 对账（点击数应等于 action=play_* 且 trigger=manual 的事件数；自动播放 trigger=auto 单独计）。

## 3. 复制入口剪贴板监听机制（重要：与预期不符，如实说明）

**结论：默认开启时，后台普通复制会被采集。** 代码证据：

- `TranslateApp/main.swift:362-389` `startClipboardWatcher`：1 秒定时器轮询 `NSPasteboard.general.changeCount`；变化且文本 1–5000 字、非自己复制的译文、非刚处理过的同一段，即 `translateText(..., entry:"copy")` 弹悬浮窗翻译，成功后 `recordTranslationSuccess` 写 L0 事件（source=copy）并聚合 L1。
- 开关：设置「复制翻译：复制文字后自动翻译出悬浮窗」（`SettingsView.swift:68`），`clipboardWatch` **默认 true**（`TranslationService.swift:140-142`，无存值时开）。
- 例外不触发：模拟 Cmd+C 兜底进行中（`monitor.isCopyingSelection` 只同步计数）、自己复制出去的译文、同一段重复复制。
- 敏感 App 排除只在事件记录层拦截（excluded_apps），复制翻译本身仍会弹窗并把文本发给翻译引擎——排除不阻止复制入口触发。

验收建议：若要验「普通复制不采集」，须先在设置关掉「复制翻译」再复制，用 `memory_diag.sh events` 确认无 source=copy 新事件；默认状态下复制即翻译是既有产品行为（非 V1 新增），是否改默认关由用户裁决，本轮未改。

## 4. 删除历史后保留什么 / UI 告知

- 实现 `MemoryService.deleteHistory()`（`MemoryService.swift:429-437`）：事务内只删 `behavior_events`（L0）与 `translation_history`，递增 memory_version。**保留**：`term_state`/`term_contexts`（L1 聚合：词条、次数、分数、标签）、memory_points、glossary、corrections、word_statistics、excluded_apps 与隐私开关。注意：L1 保留后事件已删，L1 数字无法再与事件对账；且后续新事件触发该词重算时，聚合按现存事件重算，历史计数会被新口径覆盖——验收时留意。
- UI 已告知：记忆面板点「删除历史」弹二次确认（`MemoryPanelWindow.swift:346-347`）：标题「删除历史？」，正文「删除事件日志与翻译历史，词条聚合统计保留。」——与实现一致。
- 对照：「删除选中词条」删该词全部事件与统计；「清空全部记忆」全删（含 L1/术语/纠错），文案均已明示不可恢复。

## 5. 新图标集成证据

- 源资产：`mac-无感翻译/AppIcon.iconset/` 10 尺寸（浅色）、`AppIconDark.iconset/` 10 尺寸（深色）、`IconB64/*.b64` 10 个、`Assets.xcassets/AppIcon.appiconset/` 浅+深 20 图 + `Contents.json`（含 luminosity dark 条目）、`icon-1024.png`/`icon-1024-dark.png`。
- 构建路径：`build.sh:44-52` 由 iconset `iconutil -c icns` 生成 `Contents/Resources/AppIcon.icns`；Info.plist `CFBundleIconFile=AppIcon.icns`。深色适配靠资产目录（Xcode 构建路径 actool），build.sh 的 icns 为单文件浅色版、不随外观切换。
- 包内实证（CI #32 产物 `Glide-dev-2.3.0-v1.zip`，已下载核查）：`无感翻译.app/Contents/Resources/AppIcon.icns` 349,118 字节，含 ic04/ic05/ic07–ic14 共 10 个尺寸条目；抽出 ic10（1024）目视确认为新蓝青 G 图形（白底）。iconutil 会重编码 PNG，故包内图与 iconset 源图哈希不同，属正常。
- 自行复核：`unzip -l 桌面zip` 看 AppIcon.icns；或装机后看 Dock/应用程序图标。

## 6. 验收前备份与恢复

数据位置：`~/Library/Application Support/无感翻译/`（`TranslationMemory/memory.db` + 同目录自动备份 `memory-backup-*.db`；`history.json` 历史/收藏）。

备份（验收前，先退出 App 再复制，避免 WAL 未落盘）：
```bash
pkill -f 无感翻译.app; sleep 1
cp -R ~/Library/Application\ Support/无感翻译 ~/Desktop/无感翻译备份-$(date +%Y%m%d-%H%M)
```
或用面板「导出 JSON」（不含上下文原文，可重放导入，但不如整目录备份完整）。

恢复（退出 App 后整目录换回）：
```bash
pkill -f 无感翻译.app; sleep 1
mv ~/Library/Application\ Support/无感翻译 ~/Desktop/无感翻译-验收后留存
cp -R ~/Desktop/无感翻译备份-<时间> ~/Library/Application\ Support/无感翻译
open /Applications/无感翻译.app
```
注：迁移时 App 会自动备份并校验（`Database.swift:200-253`），失败自动从最近备份恢复一次；手动恢复用整目录法最可靠。Keychain 中的 API Key 不在该目录，备份/恢复不影响 Key。

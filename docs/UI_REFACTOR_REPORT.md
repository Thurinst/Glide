# UI 重构实施报告（总步骤 4，本地未 push）

> 状态：本地 + staging 同步完成，**未 push、未发布 2.3.0**（用户休息，审批待醒）。
> 本机无 swiftc，新增测试断言待 CI 实跑，**不标通过**；真机未验收。

## 做了什么

按原型与 `UI_DESIGN.md` §4.8–§4.12、`WUGLOW_UI_UX_SPEC.md`，
把独立小窗收进原生 macOS 侧边栏壳，只换表现层，复用现有业务层：

1. **侧边栏导航**（`MainWindow.swift` 壳 + `Data/UILogic.swift`）：
   翻译 / 统计 / AI 个性化（我的记忆·Wuglow 的灵魂·产品身份）/ 设置。
   统一 SF Symbols 线性图标、图标+文字同列对齐；窗口 <920pt 收为图标栏。
   翻译页保留原历史侧栏+工作台；统计/记忆/设置嵌入原控制器内容视图
   （同一数据源，切页刷新）；菜单「我的记忆/设置」改走主窗口对应页。
2. **列表滚动自适应**（§4.12）：历史表、记忆词条表、统计明细表、
   设置各 tab、灵魂/身份页均为内部滚动；窗口任意缩放内容伸缩，
   不无限撑长、不横滚。记忆空状态整页文案（无词条时）。
3. **删除锁定 7 次**（§4.8，`DeleteGuardUI.swift`）：
   红色字体、默认锁定带 🔒、锁定点击置换提示 2.4 秒、
   关于/身份页版本号连点 7 次解锁（仅本次运行）、
   解锁后置换「确认删除（红底）/取消」6 秒超时恢复。
   覆盖：记忆删词条/删历史/清空、历史删除/清空，共用同一锁无后门；
   删除后同步 .md 三文件。
4. **统计下钻**（§4.10，`StatisticsWindow.swift` +
   `StatisticsService.drilldown`）：四指标卡可点，二级明细同时间窗
   同事件表——翻译记录（原文/译文/入口/方向/时间）、
   原文/译文朗读词条（点击次数+最近时间，分开）、自动朗读单独列表；
   空状态文案；只陈述行为不推断掌握。
5. **API 动态语音**（§4.9，`SettingsView.swift` + 注册表逻辑）：
   未添加 DeepSeek Key（专用或 AI 接口复用）时朗读引擎与
   DeepSeek 音色整行不出现；添加后出现 stella/tide+试听；
   移除正在用的 Key 自动回退系统语音。Key 输入行保留（添加入口）。
6. **灵魂/身份页**（`SoulIdentityViews.swift`）：灵魂=核心原则
   （规则版本 1.0）+ 六项大白话偏好（保存+实时预览+恢复默认，
   不暴露 Prompt）；身份=只读产品定义+图标/版本连点+更新/权限。

## 新增/修改文件

- 新增：`TranslateApp/Data/UILogic.swift`（纯逻辑可单测）、
  `TranslateApp/DeleteGuardUI.swift`、`TranslateApp/SoulIdentityViews.swift`
- 修改：`MainWindow.swift`、`StatisticsWindow.swift`、
  `MemoryPanelWindow.swift`、`SettingsView.swift`、`main.swift`、
  `Data/StatisticsService.swift`（下钻查询）、`Tests/main.swift`、
  `build.sh`、`Tests/run_tests.sh`、`无感翻译.xcodeproj/project.pbxproj`
- 本地与 staging 两树 diff 一致（仅 staging 既有
  `TranslateApp/build.sh` 残留，非本次产生）。

## 测试

- `Tests/main.swift` 新增约 20 项断言：删除锁状态机、动态语音判定/
  回退、侧边栏分组/折叠/图标、Soul 偏好映射、下钻四类查询
  （含自动不冒充手动点击）。**待 CI 实跑，未标通过。**
- 本地静态检查：全部 Swift 文件括号平衡、删除入口无旧 selector 残留。

## 已知限制 / 待真机验收

1. Soul 偏好已保存+预览，尚未注入翻译提示词（属记忆可用深化，
   不在本步冒充已生效）；页面文案已如实说明。
2. 嵌入旧窗口根视图靠换父视图失效旧约束+统一钉边，布局需真机截图核：
   深浅色、窄窗图标栏、统计卡片、设置滚动、记忆表伸缩。
3. 删除置换在历史工具栏为紧凑样式，确认/取消尺寸需真机看。
4. P0 回归仍须真机：连按 ⌥S 不叠暗、Esc 随时取消、⌥A 连按。
5. 验收顺序建议：push 后 CI 全绿 → 开发包真机逐页截图 →
   删除锁全流程 → 统计四卡下钻 → 添加/移除 DeepSeek Key 看动态行。

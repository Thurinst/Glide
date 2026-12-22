# 总步骤 2「记忆可教」实施报告

日期：2026-12-21。范围：接通 glossary/corrections 确认纠错 UI、候选确认/拒绝、领域种子。未发布 2.3.0，未改 Schema（复用现有表），未碰 P0 路径，未删数据。记忆注入翻译为总步骤 3，本步只让用户能教、能确认。

## 做了什么

### 服务层（Repositories.swift / DataLayer.swift）
- 领域种子：通用、汽车 IVI、汽车电子、软件开发、医学、法律、金融、学术、日常口语，bootstrap 幂等播种；通用在 glossary 存空 domain。当前领域偏好 `teach_domain`，教词时记住选择。
- 一键纠错 `teachCorrection`：corrections + glossary（领域译法）+ memory_records(user_specified) 三处落库，版本递增使缓存失效；空原文/空译法拒绝写入。
- 候选生成 `generateCandidates`：同词翻译 ≥3 次、跨 ≥2 天、同一译法 ≥2 次且占比 ≥60%、尚无用户指定译法时生成 memory_points pending 候选；单次最多 5 条限频；已有 pending/accepted/rejected 跳过（拒绝=永久忽略）。bootstrap 与打开记忆面板时触发。
- 候选确认：`confirmCandidate` 对译法候选同时写 glossary 生效 + user_confirmed 记忆；拒绝 `rejectCandidate` 标 rejected 永不再提。未确认候选不生效，推断不覆盖指定。

### UI
- 共用纠错对话框 `TeachUI.promptCorrection`：改译法 + 选领域，保存即指定记忆。
- 划词弹窗新增铅笔按钮「纠正译法（记住）」，保存后弹窗译文即时更新并提示已记住。
- 主窗口操作行新增「纠正译法」按钮，保存后译文区更新 + 状态提示。
- 记忆面板新增待确认候选区：候选下拉 + 确认/拒绝按钮 + 已记住译法摘要；候选文案明示系统推断、确认才生效、拒绝不再提。

## 测试
- Tests/main.swift 新增 16 项：种子幂等、纠错三处落库、通用领域空键、空输入拒绝、候选生成/去重/已教跳过、确认写 glossary、拒绝永久忽略且不生效。
- 本地 VM 无 Swift 工具链，以 CI（单测+swiftc 编译+Xcode 构建）为验证，见推送后 Actions 结果。

## 已知边界
- 教的译法尚未注入翻译（总步骤 3），现在是「记得住、查得到」，下次翻译还不会自动优先。
- 候选领域暂为通用，领域归属靠用户纠错时选；按 App/上下文推断领域未做。
- 记忆面板仍是临时验收界面，正式 UI 重构为总步骤 4。

## CI 结果
- 首推 fd3638c CI #47 失败：Tests/main.swift:1127 try 优先级编译错误（日志不可见，靠给 run_tests.sh 加失败 annotation 定位，该改动保留）。
- 修复 42893bb 后 CI Success（2m52s，单测+swiftc 编译+Xcode 构建+开发包 artifact Glide-dev-2.3.0 811KB）：https://github.com/Thurinst/Wuglow/actions/runs/50845974475
- 真机未验收：弹窗/主窗口纠错对话框、记忆面板候选区待用户装包验证。

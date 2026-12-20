# 英文名评估报告（2026-12-21，只评估不改名）

## 背景
现英文名 Glide 已被多个同品类 Mac 项目占用（kendrekaran/glide、AaronStone1683/Glide 等，均为 Swift 原生 Mac 应用），且 Glide 为知名 no-code 平台（glideapps.com）。中文名「无感翻译」未搜到同名项目，保留。

## 候选与占用核查（web 搜索，2026-12-21）
| 候选 | 含义 | GitHub/macOS | App Store/Google | 商标初步 | 结论 |
|---|---|---|---|---|---|
| **Wugan** | 「无感」拼音 | 未搜到同名翻译/Mac 应用（近似 Wugniu 拼音工具、Wooask 无关） | 未搜到同名 | 未见软件类注册迹象（未做正式检索） | ✅ 推荐：独占性最好，与中文名同源 |
| **Linglide** | lingua+glide 造词 | 未搜到同名（Glidely 为不同名，已被采购/协作软件占用） | 未搜到同名 | 未见 | ✅ 备选：保留 glide 联想 |
| Translu | translucent+translate | 近似 Transl/Transly macOS 翻译工具 | Transluzu、Translucid 均在 App Store 翻译类 | 未见 | ⚠️ 近似名密集，易混淆 |
| Seamly | seamless | Seamly2D 开源软件、Seamly 对话平台（含翻译功能） | seamly.ai 占用 | 企业软件在用 | ❌ 已占用 |
| Serein | 法语「细雨」 | 多个 Mac 项目（Discord 客户端、个人助手、PDF 阅读器） | App Store 两款同名 | 未见 | ❌ 已占用 |

淘汰参考：Sotto（多个 Mac 翻译/听写应用）、Glossa（桌面翻译器+翻译管理平台）、Velora（多个 Mac 应用）、Lilt（翻译公司，USPTO 注册商标 5674861，翻译服务类）。

域名：本环境 DNS 为代理应答，无法可靠判断注册状态，选定后须在注册商实查 wugan.app / linglide.app 等。

## 名称冲突 vs 法律商标风险
- 名称冲突（搜索可见占用）≠ 商标侵权。初步搜索不能替代正式商标检索（中国商标局/USPTO/EUIPO 软件与翻译服务类）与律师意见。
- Wugan/Linglide 为造词/拼音，显著性较强，注册前景相对好；正式商用前建议做商标检索并考虑注册第 9/42 类。

## 改名影响分析（选定后实施）
- Bundle ID `com.pudding.wuganfanyi`：建议**不改**（改则辅助功能权限、Keychain、偏好、数据目录全部断裂）；只改显示名与英文品牌名。
- App 显示名：Info.plist CFBundleDisplayName、菜单/关于页文案、图标不变（G 图形可保留或微调）。
- 更新机制：Updater 查 GitHub 仓库 Release，仓库改名 GitHub 自动重定向，旧版更新不受影响；产物名 Glide-mac-<版本>.dmg 改新名需同步 release.yml 与 Updater 匹配规则，过渡期双名兼容。
- 安装脚本/CI：桌面脚本 zip 名、test.yml artifact 名、build.sh 打包名同步改。
- 配置文件：数据目录 `~/Library/Application Support/无感翻译/` 不改名，避免迁移；.md 记忆文件路径不变。
- 文档/仓库：README、docs 全文替换英文名；仓库 Thurinst/Glide 改名后旧链接重定向。
- 成本评估：纯品牌层改名约半天（含回归）；若连 Bundle ID 一起改则需数据迁移方案，不推荐。

## 推荐
首选 **Wugan**（与无感同源、独占、好读），备选 Linglide。等用户选定后实施，本报告不改任何代码。

## 决策（2026-12-21）
用户选定 **Wuglow**（无感 Wu+glow，未搜到同名项目/产品）。已实施品牌层改名：产物名 Wuglow-*、Updater 双名兼容、README 标题；Bundle ID/数据目录/中文名不变；仓库 Thurinst/Glide 改名待用户在 GitHub 操作，改后旧链接重定向、Updater URL 可再切换。

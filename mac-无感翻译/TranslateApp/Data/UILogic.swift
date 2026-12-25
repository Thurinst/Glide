import Foundation

/// UI 重构的纯逻辑层（Foundation only，可单测）：
/// 删除确认文案、朗读引擎按已添加 API 动态出现判定、
/// 统计下钻映射、侧边栏页面定义、Soul 可调偏好模型。
/// 表现层（AppKit）只渲染这里的状态，不另发明规则。

// MARK: 侧边栏导航

enum SidebarPage: String, CaseIterable {
    case translate, popup, screenshot, statistics, memory, soul, identity, settings, about
    /// 与原型一致的 9 页：主窗口/划词弹窗/截图翻译/使用统计/我的记忆/
    /// Wuglow 的灵魂/产品身份/设置/关于（机主定版按原 HTML 原型）

    var title: String {
        switch self {
        case .translate: return "主窗口"
        case .popup: return "划词弹窗"
        case .screenshot: return "截图翻译"
        case .statistics: return "使用统计"
        case .memory: return "我的记忆"
        case .soul: return "Wuglow 的灵魂"
        case .identity: return "产品身份"
        case .settings: return "设置"
        case .about: return "关于"
        }
    }

    /// SF Symbol（统一线性图标，同一粗细；逐个对应原型 SVG：
    /// 双向箭头 / 鼠标指针 / 取景框 / 柱状图 / 数据库 / 星芒 / 身份卡 / 滑杆 / 信息）
    var symbol: String {
        switch self {
        case .translate: return "arrow.left.arrow.right"
        case .popup: return "cursorarrow"
        case .screenshot: return "viewfinder"
        case .statistics: return "chart.bar"
        case .memory: return "cylinder.split.1x2"
        case .soul: return "sparkles"
        case .identity: return "person.text.rectangle"
        case .settings: return "slider.horizontal.3"
        case .about: return "info.circle"
        }
    }

    /// AI 个性化分组（记忆/灵魂/身份），侧边栏以分组标题呈现
    var isPersonalization: Bool {
        self == .memory || self == .soul || self == .identity
    }

    /// 窄窗侧边栏收为图标栏的宽度阈值（窗口宽小于此值只显图标）
    static let collapseWindowWidth: CGFloat = 920
    static let expandedWidth: CGFloat = 216
    /// 原型 @media(max-width:900px) 折叠图标栏宽 64（padding 12 + 行宽 40）
    static let collapsedWidth: CGFloat = 64

    static func sidebarWidth(windowWidth: CGFloat) -> CGFloat {
        windowWidth < collapseWindowWidth ? collapsedWidth : expandedWidth
    }
}

// MARK: 删除确认

/// 删除只用确认弹窗防误操作，不再显示锁、不要求连点版本号解锁。
enum DeleteConfirmation {
    static func message(for title: String) -> String {
        switch title {
        case "删除": return "确定删除这条历史记录吗？删除后无法恢复。"
        case "清空": return "确定清空全部历史记录吗？收藏的生词会保留。"
        case "删除选中词条": return "确定删除选中词条及其全部记录吗？删除后无法恢复。"
        case "删除历史": return "确定删除事件日志与翻译历史吗？词条聚合会保留。"
        case "清空全部记忆": return "确定清空全部记忆吗？删除后无法恢复。"
        default: return "确定执行「\(title)」吗？删除后无法恢复。"
        }
    }
}

// MARK: 朗读引擎按已添加 API 动态出现（UI_DESIGN §4.9，用户定版）

/// 语音服务商注册表：服务商 → Key 判定 → 引擎名 → 音色列表。
/// 没添加 Key 的服务商不出现在设置里（不显示、不占位、不灰置）；
/// 翻译专用、无语音能力的 API 不产生朗读选项。
enum SpeechProvider: String, CaseIterable {
    case system
    case deepseek

    var displayName: String {
        switch self {
        case .system: return "系统语音（离线免费）"
        case .deepseek: return "DeepSeek 语音（联网收费）"
        }
    }

    var voices: [(id: String, title: String)] {
        switch self {
        case .system: return [] // 系统音色按语言另列（中/英文下拉）
        case .deepseek:
            return [("stella", "stella（女声）"), ("tide", "tide（男声）")]
        }
    }
}

enum SpeechEngineAvailability {
    /// 当前可用的朗读引擎：系统语音恒有；DeepSeek 仅当已有可用 Key
    /// （专用 Key，或 AI 接口为 DeepSeek 时复用 AI Key，
    /// 与 TranslateSettings.resolvedDeepSeekTTSKey 口径一致）才出现。
    static func availableProviders(resolvedDeepSeekKey: String)
        -> [SpeechProvider] {
        resolvedDeepSeekKey.isEmpty ? [.system] : [.system, .deepseek]
    }

    /// 选中引擎在可用列表里不存在时回退系统语音
    /// （移除正在用的 Key 后不留指向不存在引擎的选中状态）。
    static func resolvedSelection(preferred: String,
                                  resolvedDeepSeekKey: String)
        -> SpeechProvider {
        let available = availableProviders(
            resolvedDeepSeekKey: resolvedDeepSeekKey)
        if let p = SpeechProvider(rawValue: preferred),
           available.contains(p) {
            return p
        }
        return .system
    }
}

// MARK: 统计下钻（UI_DESIGN §4.10，用户定版）

enum StatisticsDrilldown: String, CaseIterable {
    case translations
    case playOriginal
    case playTranslation
    case autoPlay

    var title: String {
        switch self {
        case .translations: return "翻译记录"
        case .playOriginal: return "听过原文的词"
        case .playTranslation: return "听过译文的词"
        case .autoPlay: return "自动朗读记录"
        }
    }

    var emptyText: String {
        switch self {
        case .translations: return "该时间窗内暂无翻译记录。"
        case .playOriginal: return "该时间窗内暂无原文朗读点击。"
        case .playTranslation: return "该时间窗内暂无译文朗读点击。"
        case .autoPlay: return "该时间窗内暂无自动朗读记录。"
        }
    }

    /// 明细数据源说明（同一数据源，不复制计数口径）
    var sourceNote: String {
        switch self {
        case .translations:
            return "与主窗口历史同一数据源，按当前时间窗筛选。"
        case .playOriginal, .playTranslation:
            return "按喇叭点击次数聚合，原文与译文分开；只陈述行为，不推断掌握程度。"
        case .autoPlay:
            return "自动朗读单独记录，不冒充手动点击。"
        }
    }
}

/// 下钻明细一行（词条/文本 · 次数或时间 · 附加信息）
struct DrilldownRow: Equatable {
    var text: String
    var detail: String
}

// MARK: Soul 可调偏好（大白话设置项 ↔ 底层规则映射）

/// Soul 规则版本（随版本更新，不因一次翻译行为自动修改）
enum SoulRules {
    static let version = "1.0"
    static let corePrinciples: [String] = [
        "忠实于原文，不随意改变原意",
        "准确性优先于表面流畅",
        "结合上下文判断词义，不把一个词固定成一个意思",
        "不确定时明确表达不确定性，不编造专业解释",
        "优先采用你确认过的译法，其次你的偏好，再参考领域记忆",
        "自动推断永不覆盖你明确的设置",
        "不把私人文本随意写入长期记忆",
        "关闭记忆采集后，不再写入相关记忆",
    ]
}

/// 用户可调的翻译偏好（易懂设置项；底层规则不暴露 Prompt 编辑）
struct SoulPreferences: Equatable {
    /// 准确优先（true）/ 流畅优先（false）
    var accuracyFirst = true
    /// 保留专业术语与缩写原文
    var keepTerminology = true
    /// 不确定时显示其他可能译法
    var showAlternatives = true
    /// 正式（true）/ 口语（false）
    var formalStyle = false
    /// 需要时补充解释
    var explainWhenNeeded = true
    /// 翻译时使用个人记忆
    var useMemory = true

    static let `default` = SoulPreferences()

    /// 与 UserDefaults/偏好表的键映射（稳定键名，不随文案改）
    static let keys: [String: String] = [
        "accuracyFirst": "soul_accuracy_first",
        "keepTerminology": "soul_keep_terminology",
        "showAlternatives": "soul_show_alternatives",
        "formalStyle": "soul_formal_style",
        "explainWhenNeeded": "soul_explain_when_needed",
        "useMemory": "soul_use_memory",
    ]

    func value(for field: String) -> Bool {
        switch field {
        case "accuracyFirst": return accuracyFirst
        case "keepTerminology": return keepTerminology
        case "showAlternatives": return showAlternatives
        case "formalStyle": return formalStyle
        case "explainWhenNeeded": return explainWhenNeeded
        case "useMemory": return useMemory
        default: return false
        }
    }

    mutating func setValue(_ value: Bool, for field: String) {
        switch field {
        case "accuracyFirst": accuracyFirst = value
        case "keepTerminology": keepTerminology = value
        case "showAlternatives": showAlternatives = value
        case "formalStyle": formalStyle = value
        case "explainWhenNeeded": explainWhenNeeded = value
        case "useMemory": useMemory = value
        default: break
        }
    }

    static var current: SoulPreferences {
        var p = SoulPreferences.default
        for (field,key) in keys where UserDefaults.standard.object(forKey:key) != nil {
            p.setValue(UserDefaults.standard.bool(forKey:key), for: field)
        }
        return p
    }
    /// 注入 AI 引擎系统提示（Google/DeepL 无提示词通道，不生效，界面如实说明）
    var promptSection: String {
        var r=["用户翻译偏好（灵魂规则）："]
        r.append(accuracyFirst ? "准确性优先，宁可生硬不改原意。" : "流畅优先，表达自然像母语。")
        if keepTerminology { r.append("保留专业术语与缩写原文或已确认译法。") }
        if showAlternatives { r.append("多义不确定时在译文后简短列出其他可能译法。") }
        r.append(formalStyle ? "使用正式表达。" : "使用自然口语表达。")
        if explainWhenNeeded { r.append("专业或易误解处补一句简短说明。") }
        return r.joined(separator:" ")
    }
    /// 一句话预览（设置页实时预览当前生效策略）
    var previewText: String {
        var parts: [String] = []
        parts.append(accuracyFirst ? "准确性优先" : "流畅优先")
        if keepTerminology { parts.append("保留专业术语") }
        if showAlternatives { parts.append("不确定时显示其他译法") }
        parts.append(formalStyle ? "正式表达" : "自然口语")
        if explainWhenNeeded { parts.append("必要时补充解释") }
        parts.append(useMemory ? "使用个人记忆" : "不使用个人记忆")
        return parts.joined(separator: " · ")
    }
}

/// Identity 产品定义（只读，随版本发布，不入用户数据库）
enum ProductIdentity {
    static let nameEN = "Wuglow"
    static let nameZH = "无感翻译"
    static let positioning = "Personal AI Translation Assistant"
    static let mission = "Translation that feels effortless."
    static let summary =
        "越用越懂你的个人 AI 翻译助手：翻译、记忆与偏好都在本地，"
        + "由你查看、确认与删除。"
}

// MARK: 记忆页任务流与长文本布局（纯逻辑，可单测）

enum MemoryFlow {
    static let steps = [
        "第一步：今日复习",
        "第二步：选词条看详情，加入今日复习",
    ]
    static let moreTitle = "更多 / 管理记忆"
    static let candidateDestination =
        "确认后会进入已记住的译法（默认译法），以后翻译优先使用；拒绝后不再提议。"
    static func candidateButtonTitle(status: String) -> String {
        switch status {
        case "pending": return "确认设为默认译法"
        case "accepted": return "已是默认译法"
        case "rejected": return "已拒绝，不再提议"
        default: return "暂无待确认候选"
        }
    }
    static func candidateStatusText(status: String) -> String {
        switch status {
        case "pending": return "系统已提议这个译法，确认后进入已记住的译法。"
        case "accepted": return "这个译法已确认，已在已记住的译法里生效。"
        case "rejected": return "你已拒绝这个提议，系统不会再提。"
        default: return "暂无待确认候选：同一译法多次出现后系统才会提议；你也可以点「纠正译法」直接指定。"
        }
    }
}

enum LongTextLayout {
    /// 表格/列表只显示截断文本，完整内容进详情区换行滚动。
    static func truncated(_ text: String, limit: Int = 80) -> String {
        let oneLine = text.replacingOccurrences(of: "\n", with: " ")
        guard oneLine.count > limit else { return oneLine }
        return String(oneLine.prefix(max(1, limit - 1))) + "…"
    }
    /// 内容区可用宽度：窗口宽减页面内边距，永不为负、不随文本变长。
    static func contentWidth(windowWidth: CGFloat, pageInset: CGFloat = 30) -> CGFloat {
        max(0, windowWidth - pageInset * 2)
    }
    /// 控件首选宽不得超过内容区（窄窗时收缩而不是撑窗）。
    static func flexibleWidth(preferred: CGFloat, available: CGFloat,
                              minimum: CGFloat = 120) -> CGFloat {
        min(preferred, max(minimum, available))
    }
}

// MARK: 划词弹窗（P1 豆包式升级）
enum PopupLogic {
    /// AI 引擎已配置 = 有 AI API Key；Google/DeepL 不硬凑解释与追问
    static func aiConfigured(apiKey: String) -> Bool {
        !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    static func showsFollowUp(apiKey: String) -> Bool { aiConfigured(apiKey: apiKey) }
    static func showsExplanation(showExplanation: Bool, apiKey: String) -> Bool {
        showExplanation && aiConfigured(apiKey: apiKey)
    }
    /// 未置顶默认点外关闭；置顶后点别处不消失
    static func shouldDismissOnOutsideClick(pinned: Bool) -> Bool { !pinned }
    static func followUpContext(original: String, translation: String,
                                explanation: String, question: String) -> String {
        var parts = ["原文：\(original)", "译文：\(translation)"]
        if !explanation.isEmpty { parts.append("解释：\(explanation)") }
        parts.append("问题：\(question)")
        return parts.joined(separator: "\n")
    }
}

// MARK: 钥匙串惰性读取（下一批）
enum SecretEditLogic {
    /// 非机密已配置判断：只看标记/旧明文存在性，不读钥匙串机密。
    /// 存量兜底：标记缺失（nil，升级前用户）默认按已配置处理，
    /// 不误显示「未配置」；首次成功读取/保存后补标记，
    /// 明确清除或确认不存在时写 false，此后按标记为准。
    static func isConfigured(flag: Bool?, legacyValue: String?) -> Bool {
        if !(legacyValue ?? "").isEmpty { return true }
        return flag ?? true
    }
    /// 只有用户输入过、或读回后改动过才保存；未读未改留空不清除原 Key。
    static func shouldSave(dirty: Bool, loadedValue: String?,
                           currentValue: String) -> Bool {
        dirty || (loadedValue != nil && loadedValue != currentValue)
    }
}

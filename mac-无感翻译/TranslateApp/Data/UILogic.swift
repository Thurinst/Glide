import Foundation

/// UI 重构的纯逻辑层（Foundation only，可单测）：
/// 删除防误操作状态机、朗读引擎按已添加 API 动态出现判定、
/// 统计下钻映射、侧边栏页面定义、Soul 可调偏好模型。
/// 表现层（AppKit）只渲染这里的状态，不另发明规则。

// MARK: 侧边栏导航

enum SidebarPage: String, CaseIterable {
    case translate, statistics, memory, soul, identity, settings

    var title: String {
        switch self {
        case .translate: return "翻译"
        case .statistics: return "统计"
        case .memory: return "我的记忆"
        case .soul: return "Wuglow 的灵魂"
        case .identity: return "产品身份"
        case .settings: return "设置"
        }
    }

    /// SF Symbol（统一线性图标，同一粗细；原型 SVG 的正式等价物）
    var symbol: String {
        switch self {
        case .translate: return "character.bubble"
        case .statistics: return "chart.bar"
        case .memory: return "cylinder.split.1x2"
        case .soul: return "sparkles"
        case .identity: return "person.text.rectangle"
        case .settings: return "gearshape"
        }
    }

    /// AI 个性化分组（记忆/灵魂/身份），侧边栏以分组标题呈现
    var isPersonalization: Bool {
        self == .memory || self == .soul || self == .identity
    }

    /// 窄窗侧边栏收为图标栏的宽度阈值（窗口宽小于此值只显图标）
    static let collapseWindowWidth: CGFloat = 920
    static let expandedWidth: CGFloat = 196
    static let collapsedWidth: CGFloat = 56

    static func sidebarWidth(windowWidth: CGFloat) -> CGFloat {
        windowWidth < collapseWindowWidth ? collapsedWidth : expandedWidth
    }
}

// MARK: 删除防误操作（UI_DESIGN §4.8，用户定版）

/// 删除锁：默认锁定；关于/身份页连点版本号 7 次解锁；
/// 仅本次运行有效（内存状态，不持久化）；防误操作，不是认证。
struct DeleteLock {
    static let requiredTaps = 7
    /// 置换确认无操作自动恢复秒数
    static let confirmTimeout: TimeInterval = 6
    /// 锁定提示置换显示秒数
    static let lockedHintDuration: TimeInterval = 2.4

    private(set) var isUnlocked = false
    private(set) var tapCount = 0

    enum TapResult: Equatable {
        case progress(remaining: Int)
        case unlocked
        case alreadyUnlocked
    }

    mutating func tapVersion() -> TapResult {
        if isUnlocked { return .alreadyUnlocked }
        tapCount += 1
        if tapCount >= Self.requiredTaps {
            isUnlocked = true
            tapCount = 0
            return .unlocked
        }
        return .progress(remaining: Self.requiredTaps - tapCount)
    }

    /// 退出/重锁（不持久化，进程重启天然回到锁定）
    mutating func relock() {
        isUnlocked = false
        tapCount = 0
    }

    var statusText: String {
        isUnlocked ? "删除功能已解锁（本次运行有效）"
                   : "删除功能已锁定：连点版本号 \(Self.requiredTaps) 次解锁"
    }
}

/// 全局共享删除锁（记忆页/设置页/历史/身份页共用同一状态，无后门）
final class DeleteLockStore {
    static let shared = DeleteLockStore()
    private(set) var lock = DeleteLock()
    static let didChangeNotification =
        Notification.Name("com.pudding.wuganfanyi.deleteLockDidChange")

    private init() {}

    var isUnlocked: Bool { lock.isUnlocked }

    @discardableResult
    func tapVersion() -> DeleteLock.TapResult {
        let result = lock.tapVersion()
        NotificationCenter.default.post(
            name: Self.didChangeNotification, object: nil)
        return result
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

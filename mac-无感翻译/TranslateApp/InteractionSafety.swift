import Foundation

/// P0-2026-001 交互安全纯逻辑（无 AppKit 依赖，可单元测试）。
/// 原则：系统操作权优先于翻译功能。所有高频入口先过闸门再执行，
/// 长按系统重复按键、快速连击不得堆积窗口/任务/监听器。

/// 快捷键闸门：同一动作在最小间隔内只接受一次。
/// Carbon 热键长按会以系统重复率连续触发 kEventHotKeyPressed，
/// 没有这道闸门时 toggle/截图会被连环触发、反复抢焦点。
struct HotkeyGate {
    /// 同一动作最小接受间隔（秒）。0.35s 足以吞掉长按重复与误连击，
    /// 又不影响人正常节奏的再次触发。
    let minimumInterval: TimeInterval
    private var lastAcceptedAt: [String: TimeInterval] = [:]
    private(set) var droppedCount = 0

    init(minimumInterval: TimeInterval = 0.35) {
        self.minimumInterval = minimumInterval
    }

    /// 返回 true 表示接受本次触发；false 表示间隔太短，丢弃（不排队、不补发）。
    mutating func shouldAccept(action: String, now: TimeInterval) -> Bool {
        if let last = lastAcceptedAt[action], now - last < minimumInterval {
            droppedCount += 1
            return false
        }
        lastAcceptedAt[action] = now
        return true
    }

    mutating func reset() {
        lastAcceptedAt.removeAll()
        droppedCount = 0
    }
}

/// 单任务互斥闸门：同一时间只允许一个持有者（如截图会话）。
/// 用递增 token 区分代次，旧任务迟到的 release 不得释放新任务的锁。
struct SingleFlightGate {
    private var activeToken: Int?
    private var nextToken = 0

    var isBusy: Bool { activeToken != nil }

    /// 成功返回 token（释放时必须带回）；已有任务在跑返回 nil，调用方直接放弃本次触发。
    mutating func acquire() -> Int? {
        guard activeToken == nil else { return nil }
        nextToken += 1
        activeToken = nextToken
        return nextToken
    }

    /// 只有当前持有者的 token 能释放；过期 token 的释放是空操作。
    mutating func release(token: Int) {
        if activeToken == token { activeToken = nil }
    }

    /// 紧急取消：无条件释放（Esc/超时/退出时用），旧 token 随之失效。
    mutating func forceRelease() {
        activeToken = nil
    }

    func isCurrent(token: Int) -> Bool { activeToken == token }
}

/// 主窗口 toggle 状态机：防抖 + 以窗口实际可见性为准同步。
/// 连按时 0.4s 内的后续触发全部忽略，避免 show/hide/activate 循环抢焦点；
/// 窗口被用户点关闭按钮等外部途径改变时，下一次 toggle 按实际状态走，不卡死。
struct ToggleStateMachine {
    enum Decision: Equatable {
        case show
        case hide
        case ignore // 防抖窗口内，什么都不做
    }

    let debounceInterval: TimeInterval
    private var lastTransitionAt: TimeInterval?

    init(debounceInterval: TimeInterval = 0.4) {
        self.debounceInterval = debounceInterval
    }

    mutating func decide(isVisible: Bool, now: TimeInterval) -> Decision {
        if let last = lastTransitionAt, now - last < debounceInterval {
            return .ignore
        }
        lastTransitionAt = now
        return isVisible ? .hide : .show
    }
}

/// 会话超时判定：截图遮罩等交互会话必须有上限，超时自动清理，
/// 绝不允许全屏遮罩无限期残留挡住用户操作。
struct SessionDeadline {
    let startedAt: TimeInterval
    let timeout: TimeInterval

    func isExpired(now: TimeInterval) -> Bool {
        now - startedAt >= timeout
    }
}

/// 翻译方向判定（纯逻辑，可单元测试）：自动识别时绝不出现中译中/英译英。
/// 规则：识别语言与目标相同则翻转目标；唯一例外是用户在主窗口明确
/// 把源与目标都选成识别语言——那是主动润色模式，保留同语言。
enum LanguageDirection {
    static func resolve(detected: String, preferredSource: String,
                        preferredTarget: String) -> (source: String, target: String, isPolish: Bool) {
        let detected = detected == "zh" ? "zh" : "en"
        let opposite = detected == "zh" ? "en" : "zh"
        func norm(_ v: String) -> String {
            if v == "zh" || v == "zh-CN" { return "zh" }
            if v == "en" { return "en" }
            return "auto"
        }
        let source = norm(preferredSource)
        var target = norm(preferredTarget)
        // 明确同语言润色：源、目标都由用户选定且与识别语言一致
        if source == detected, target == detected {
            return (detected, detected, true)
        }
        if target == "auto" || target == detected { target = opposite }
        return (detected, target, false)
    }
}

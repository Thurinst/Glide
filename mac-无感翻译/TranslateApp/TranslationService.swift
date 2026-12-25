import Foundation
import AppKit

// MARK: - 翻译引擎
enum TranslateEngine: String, CaseIterable {
    case googleFree = "googleFree"      // 免费，无需 Key，默认
    case openAI = "openAI"              // OpenAI / 兼容接口（ChatGPT、DeepSeek、通义、Gemini兼容等）
    case deepL = "deepL"                // DeepL API Free / Pro

    var displayName: String {
        switch self {
        case .googleFree: return "Google 免费机翻（无需 Key）"
        case .openAI: return "AI 大模型（OpenAI 兼容接口）"
        case .deepL: return "DeepL API"
        }
    }
}

enum TranslateError: LocalizedError {
    case emptyText
    case network(Error)
    case badResponse
    case apiError(String)
    case missingKey

    var errorDescription: String? {
        switch self {
        case .emptyText: return "没有要翻译的文本"
        case .network(let e): return "网络错误：\(e.localizedDescription)"
        case .badResponse: return "翻译服务返回异常"
        case .apiError(let s): return s
        case .missingKey: return "请先在设置里填写 API Key"
        }
    }
}

/// 设置，存在 UserDefaults，设置窗口和翻译服务共用
/// 无可变内存状态（全部走线程安全的 UserDefaults），可跨并发上下文使用
final class TranslateSettings: @unchecked Sendable {
    static let shared = TranslateSettings()
    private let d = UserDefaults.standard

    var engine: TranslateEngine {
        get { TranslateEngine(rawValue: d.string(forKey: "engine") ?? "") ?? .googleFree }
        set { d.set(newValue.rawValue, forKey: "engine") }
    }
    /// OpenAI 兼容：如 https://api.openai.com/v1 ，DeepSeek: https://api.deepseek.com/v1
    var apiBaseURL: String {
        get { d.string(forKey: "apiBaseURL") ?? "https://api.openai.com/v1" }
        set { d.set(newValue, forKey: "apiBaseURL") }
    }
    /// API Key 存 Keychain；旧版 UserDefaults 明文读取时自动迁移并清理，
    /// 迁移失败保留旧值继续可用，绝不因迁移丢 Key。
    /// 只读；写入必须走 saveAPIKey 并处理成功/失败结果，禁止属性赋值静默保存。
    var apiKey: String { secret(account: "apiKey", legacyKey: "apiKey") }
    /// 非机密「已配置」状态（UserDefaults）：仅供 UI 显示/判断入口，
    /// 打开设置页、弹窗时只读这个标记，绝不为显示状态读钥匙串机密。
    func isSecretConfigured(account: String, legacyKey: String) -> Bool {
        SecretEditLogic.isConfigured(
            flag: d.object(forKey: "secretConfigured_\(account)") as? Bool,
            legacyValue: d.string(forKey: legacyKey))
    }
    var hasAPIKeyConfigured: Bool {
        isSecretConfigured(account: "apiKey", legacyKey: "apiKey")
    }
    var hasDeepLKeyConfigured: Bool {
        isSecretConfigured(account: "deepLKey", legacyKey: "deepLKey")
    }
    var hasDeepSeekTTSKeyConfigured: Bool {
        isSecretConfigured(account: "deepSeekTTSKey", legacyKey: "deepSeekTTSKey")
            || (apiBaseURL.lowercased().contains("deepseek.com")
                && hasAPIKeyConfigured)
    }
    private func markSecretConfigured(account: String, configured: Bool) {
        d.set(configured, forKey: "secretConfigured_\(account)")
    }
    /// 用户明确点「显示/编辑」时才异步读钥匙串；被拒/取消静默降级
    /// （failed=true、值为空），不阻塞 UI、不自动重试弹窗。
    func loadSecretsForEditing(
        completion: @escaping @Sendable ([String: String], Bool) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            var values: [String: String] = [:]
            var failed = false
            for account in ["apiKey", "deepLKey", "deepSeekTTSKey"] {
                switch KeychainStore.shared.readResult(account: account) {
                case .found(let v):
                    values[account] = v
                    if !v.isEmpty { markSecretConfigured(account: account, configured: true) }
                case .notFound:
                    let legacy = d.string(forKey: account) ?? ""
                    values[account] = legacy
                    // 确认不存在才写 false，结束存量默认已配置兜底
                    markSecretConfigured(account: account,
                                         configured: !legacy.isEmpty)
                case .failed:
                    failed = true
                    values[account] = ""
                }
            }
            DispatchQueue.main.async { completion(values, failed) }
        }
    }
    var model: String {
        get { d.string(forKey: "model") ?? "gpt-4o-mini" }
        set { d.set(newValue, forKey: "model") }
    }
    /// 只读；写入必须走 saveDeepLKey 并处理成功/失败结果。
    var deepLKey: String { secret(account: "deepLKey", legacyKey: "deepLKey") }

    private func secret(account: String, legacyKey: String) -> String {
        if let v = KeychainStore.shared.read(account: account), !v.isEmpty {
            markSecretConfigured(account: account, configured: true)
            return v
        }
        let legacy = d.string(forKey: legacyKey)
        switch SecretMigration.migrate(account: account, legacyValue: legacy,
                                       store: KeychainStore.shared) {
        case .migrated, .alreadyInKeychain:
            d.removeObject(forKey: legacyKey)
            return KeychainStore.shared.read(account: account) ?? legacy ?? ""
        case .migrationFailedKeptLegacy:
            return legacy ?? ""
        case .empty:
            return ""
        }
    }

    /// 保存新 Key：只写 Keychain 并回读验证。失败返回 false 供 UI 提示；
    /// 不回退 UserDefaults 明文，不动原有可用凭据（Keychain 旧值与旧明文均保留）。
    @discardableResult
    func saveSecret(account: String, legacyKey: String,
                    value: String) -> SecretMigration.SaveResult {
        let result = SecretMigration.save(account: account, value: value,
                                          store: KeychainStore.shared)
        if result == .success {
            d.removeObject(forKey: legacyKey)
            markSecretConfigured(account: account,
                                 configured: !value.isEmpty)
        }
        return result
    }

    @discardableResult
    func saveAPIKey(_ value: String) -> SecretMigration.SaveResult {
        saveSecret(account: "apiKey", legacyKey: "apiKey", value: value)
    }

    @discardableResult
    func saveDeepLKey(_ value: String) -> SecretMigration.SaveResult {
        saveSecret(account: "deepLKey", legacyKey: "deepLKey", value: value)
    }
    var autoDetect: Bool {
        get { d.object(forKey: "autoDetect") as? Bool ?? true }
        set { d.set(newValue, forKey: "autoDetect") }
    }
    /// 固定目标语言，auto 时自动判断：含中文 -> 英文，否则 -> 中文
    var fixedTarget: String {
        get { d.string(forKey: "fixedTarget") ?? "auto" }
        set { d.set(newValue, forKey: "fixedTarget") }
    }
    var autoTranslateOnSelect: Bool {
        get { d.object(forKey: "autoTranslateOnSelect") as? Bool ?? true }
        set { d.set(newValue, forKey: "autoTranslateOnSelect") }
    }
    /// 拖拽划词选中时翻译（默认开，可单独关；受划词总开关控制）
    var dragSelectEnabled: Bool {
        get { d.object(forKey: "dragSelectEnabled") as? Bool ?? true }
        set { d.set(newValue, forKey: "dragSelectEnabled") }
    }
    /// 双击/三击选中时翻译（默认开，可单独关；受划词总开关控制）
    var doubleClickSelectEnabled: Bool {
        get { d.object(forKey: "doubleClickSelectEnabled") as? Bool ?? true }
        set { d.set(newValue, forKey: "doubleClickSelectEnabled") }
    }
    var showOriginal: Bool {
        get { d.object(forKey: "showOriginal") as? Bool ?? true }
        set { d.set(newValue, forKey: "showOriginal") }
    }
    /// 弹窗翻译+解释同屏（默认关；仅配置 AI 引擎时真正生成解释）
    var popupShowExplanation: Bool {
        get { d.object(forKey: "popupShowExplanation") as? Bool ?? false }
        set { d.set(newValue, forKey: "popupShowExplanation") }
    }
    // MARK: v2 新增
    var launchAtLogin: Bool {
        get { d.object(forKey: "launchAtLogin") as? Bool ?? false }
        set { d.set(newValue, forKey: "launchAtLogin") }
    }
    /// 翻译完成后自动朗读译文
    var autoSpeak: Bool {
        get { d.object(forKey: "autoSpeak") as? Bool ?? false }
        set { d.set(newValue, forKey: "autoSpeak") }
    }
    /// 朗读音色（AVSpeechSynthesisVoice identifier），中英文分开选；
    /// nil/空 = 系统默认。所选音色被卸载时朗读自动回退系统默认，不报错。
    var chineseVoiceID: String? {
        get { let v = d.string(forKey: "speechVoice_zh"); return (v?.isEmpty == false) ? v : nil }
        set { if let v = newValue, !v.isEmpty { d.set(v, forKey: "speechVoice_zh") }
              else { d.removeObject(forKey: "speechVoice_zh") } }
    }
    var englishVoiceID: String? {
        get { let v = d.string(forKey: "speechVoice_en"); return (v?.isEmpty == false) ? v : nil }
        set { if let v = newValue, !v.isEmpty { d.set(v, forKey: "speechVoice_en") }
              else { d.removeObject(forKey: "speechVoice_en") } }
    }
    /// 朗读引擎：system=macOS 系统语音（默认，离线免费）；
    /// deepseek=DeepSeek 官方 TTS（联网、按字符收费，文本发往 DeepSeek 服务器）。
    var speechEngine: String {
        get { d.string(forKey: "speechEngine") == "deepseek" ? "deepseek" : "system" }
        set { d.set(newValue == "deepseek" ? "deepseek" : "system", forKey: "speechEngine") }
    }
    /// DeepSeek TTS 音色：stella=女声（默认）/ tide=男声，中英文共用同一音色。
    var deepSeekVoice: String {
        get { d.string(forKey: "deepSeekVoice") == "tide" ? "tide" : "stella" }
        set { d.set(newValue == "tide" ? "tide" : "stella", forKey: "deepSeekVoice") }
    }
    /// DeepSeek TTS 专用 Key（Keychain）。只读；写入走 saveDeepSeekTTSKey。
    var deepSeekTTSKey: String { secret(account: "deepSeekTTSKey", legacyKey: "deepSeekTTSKey") }
    @discardableResult
    func saveDeepSeekTTSKey(_ value: String) -> SecretMigration.SaveResult {
        saveSecret(account: "deepSeekTTSKey", legacyKey: "deepSeekTTSKey", value: value)
    }
    /// TTS 实际使用的 Key：单独填了专用 Key 优先用它；没填且 AI 接口
    /// 本身就是 DeepSeek（apiBaseURL 含 deepseek.com）时复用 AI Key；
    /// 否则为空，朗读自动回退系统语音。
    var resolvedDeepSeekTTSKey: String {
        let dedicated = deepSeekTTSKey
        if !dedicated.isEmpty { return dedicated }
        if apiBaseURL.lowercased().contains("deepseek.com") { return apiKey }
        return ""
    }
    /// 剪贴板监听：复制文字后自动翻译出悬浮窗。
    /// 隐私默认关：新安装/未保存过一律 false；已有安装由
    /// ClipboardPrivacyMigration 一次性关闭，用户主动开启后才监听。
    var clipboardWatch: Bool {
        get { d.object(forKey: "clipboardWatch") as? Bool ?? false }
        set { d.set(newValue, forKey: "clipboardWatch") }
    }
    /// 划词后先浮小「译」图标，点一下才翻译；关掉则恢复选中即弹窗
    var showPopButton: Bool {
        get { d.object(forKey: "showPopButton") as? Bool ?? true }
        set { d.set(newValue, forKey: "showPopButton") }
    }
    /// 记录划词历史：每次划词翻译都保存到历史记录（默认开，可在设置里关）
    var recordSelectionHistory: Bool {
        get { d.object(forKey: "recordSelectionHistory") as? Bool ?? true }
        set { d.set(newValue, forKey: "recordSelectionHistory") }
    }
    /// 启动时自动检查更新：启动后延迟查一次 GitHub 最新 Release（默认开，可在设置 → 通用里关）
    /// 状态栏（菜单栏）是否在图标旁显示名称「无感翻译」（默认关，只显示图标）
    var showStatusBarName: Bool {
        get { d.object(forKey: "showStatusBarName") as? Bool ?? false }
        set { d.set(newValue, forKey: "showStatusBarName") }
    }
    var autoCheckForUpdates: Bool {
        get { d.object(forKey: "autoCheckForUpdates") as? Bool ?? true }
        set { d.set(newValue, forKey: "autoCheckForUpdates") }
    }
    /// 主窗口源语言：auto / zh / en
    var fixedSource: String {
        get { d.string(forKey: "fixedSource") ?? "auto" }
        set { d.set(newValue, forKey: "fixedSource") }
    }
    /// 多引擎对照：各引擎是否参与并行查询（Google 免费默认开）
    func isEngineEnabled(_ engine: TranslateEngine) -> Bool {
        d.object(forKey: "engineEnabled_\(engine.rawValue)") as? Bool ?? true
    }
    func setEngineEnabled(_ enabled: Bool, for engine: TranslateEngine) {
        d.set(enabled, forKey: "engineEnabled_\(engine.rawValue)")
    }
    // MARK: 快捷键：存 "keyCode,modifierRawValue"，如 "2,524288" = ⌥D
    func hotkey(for action: HotkeyAction) -> (keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        if let s = d.string(forKey: "hotkey_\(action.rawValue)") {
            let parts = s.split(separator: ",")
            if parts.count == 2, let code = UInt16(parts[0]), let raw = UInt(parts[1]) {
                return (code, NSEvent.ModifierFlags(rawValue: raw))
            }
        }
        return (action.defaultKeyCode, action.defaultModifiers)
    }
    func setHotkey(_ keyCode: UInt16, modifiers: NSEvent.ModifierFlags, for action: HotkeyAction) {
        d.set("\(keyCode),\(modifiers.rawValue)", forKey: "hotkey_\(action.rawValue)")
    }
    /// 快捷键显示，如 "⌥D"、"⌥⇧S"
    func hotkeyDescription(for action: HotkeyAction) -> String {
        let (code, mods) = hotkey(for: action)
        let keyNames: [UInt16: String] = [
            0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
            11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2",
            20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8",
            29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 36: "⏎", 37: "L",
            38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "N", 46: "M",
            47: ".", 49: "空格", 53: "Esc",
        ]
        var s = ""
        if mods.contains(.control) { s += "⌃" }
        if mods.contains(.option) { s += "⌥" }
        if mods.contains(.shift) { s += "⇧" }
        if mods.contains(.command) { s += "⌘" }
        s += keyNames[code] ?? "键\(code)"
        return s
    }
}

/// 无可变内存状态（全部走 UserDefaults / URLSession），可跨并发上下文使用
final class TranslationService: @unchecked Sendable {
    static let shared = TranslationService()
    private init() {}

    /// 弹窗/划词等自动识别入口的目标语言：固定目标与识别语言相同时
    /// 自动翻转，绝不中译中/英译英（润色只在主窗口明确选同语言时）。
    func targetLanguage(for text: String) -> String {
        let direction = LanguageDirection.resolve(
            detected: detectLanguage(of: text), preferredSource: "auto",
            preferredTarget: TranslateSettings.shared.fixedTarget)
        return direction.target == "zh" ? "zh-CN" : "en"
    }

    /// 语言检测：含中文 -> zh，否则 -> en
    func detectLanguage(of text: String) -> String {
        let hasChinese = text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
        return hasChinese ? "zh" : "en"
    }

    func translate(_ text: String) async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw TranslateError.emptyText }
        // 太长截断，避免免费接口报错；弹窗场景一般都是短句
        let input = String(trimmed.prefix(5000))
        // 自动识别入口：目标已由 targetLanguage 保证与原文不同语言，不走润色
        let target = targetLanguage(for: input)
        return try await translate(input, source: "auto", target: target, engine: TranslateSettings.shared.engine)
    }

    /// 「为什么这样译」：命中用户记忆时的一句话解释（UI 展示用）。
    func memoryExplanation(for text: String) -> String? {
        DataLayer.shared.memoryContext(for: text).explanation
    }

    /// 指定源/目标语言 + 指定引擎的翻译（多引擎对照和主窗口用）。
    /// source/target 取 "auto" / "zh" / "en"；Google 的 target 内部再转 zh-CN。
    /// 总步骤 3 记忆注入：整词命中已教译法直接采用；AI 提示词注入术语表；
    /// Google/DeepL 占位符保护优先译法；缓存键含 memory/glossary 版本，
    /// 教新词后旧缓存自动失效。记忆检索关/无命中时与旧行为一致。
    func translate(_ text: String, source: String, target: String, engine: TranslateEngine) async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw TranslateError.emptyText }
        let input = String(trimmed.prefix(5000))
        let ctx = DataLayer.shared.memoryContext(for: input)
        if let exact = ctx.exactTranslation { return exact }
        let provider = engine == .openAI
            ? TranslateSettings.shared.apiBaseURL + "|" + TranslateSettings.shared.model
            : engine.rawValue
        if let cached = DataLayer.shared.cachedTranslation(
            original: input, source: source, target: target,
            domain: ctx.domain, engine: engine.rawValue, provider: provider) {
            return cached
        }
        let result: String
        switch engine {
        case .googleFree:
            result = try await traditionalTranslate(input, ctx: ctx) {
                try await self.googleTranslate($0, source: source, target: target)
            }
        case .openAI:
            result = try await openAITranslate(input, source: source, target: target, ctx: ctx)
        case .deepL:
            result = try await traditionalTranslate(input, ctx: ctx) {
                try await self.deepLTranslate($0, source: source, target: target)
            }
        }
        DataLayer.shared.storeCachedTranslation(
            result, original: input, source: source, target: target,
            domain: ctx.domain, engine: engine.rawValue, provider: provider)
        return result
    }

    /// Google/DeepL 无提示通道：占位符保护命中词条，译后还原优先译法。
    private func traditionalTranslate(_ text: String, ctx: MemoryContext,
                                      _ run: (String) async throws -> String) async throws -> String {
        guard !ctx.hints.isEmpty else { return try await run(text) }
        let protected = MemoryInjection.protect(text: text, hints: ctx.hints)
        guard !protected.applied.isEmpty else { return try await run(text) }
        let raw = try await run(protected.text)
        return MemoryInjection.restore(translation: raw, applied: protected.applied)
    }

    /// 多引擎并行对照：同时跑 Google 免费 + DeepL（有 Key）+ AI 大模型（有 Key），
    /// 结果按主引擎优先排序返回。某个引擎失败不影响其他引擎。
    func translateAllEngines(_ text: String, source: String, target: String) async -> [(engine: TranslateEngine, result: Result<String, Error>)] {
        var engines: [TranslateEngine] = []
        let s = TranslateSettings.shared
        if s.isEngineEnabled(.googleFree) { engines.append(.googleFree) }
        if s.isEngineEnabled(.deepL), !s.deepLKey.isEmpty { engines.append(.deepL) }
        if s.isEngineEnabled(.openAI), !s.apiKey.isEmpty { engines.append(.openAI) }
        if engines.isEmpty { engines.append(.googleFree) }
        // 主引擎排第一
        engines.sort { (a: TranslateEngine, b: TranslateEngine) in
            if a == s.engine { return true }
            if b == s.engine { return false }
            return false
        }
        return await withTaskGroup(of: (TranslateEngine, Result<String, Error>).self) { group in
            for engine in engines {
                group.addTask { [engine] in
                    do {
                        let text = try await self.translate(text, source: source, target: target, engine: engine)
                        return (engine, .success(text))
                    } catch {
                        return (engine, .failure(error))
                    }
                }
            }
            var out: [(engine: TranslateEngine, result: Result<String, Error>)] = []
            for await item in group { out.append(item) }
            out.sort { (a: (engine: TranslateEngine, result: Result<String, Error>), b: (engine: TranslateEngine, result: Result<String, Error>)) in
                let ia = engines.firstIndex(of: a.engine) ?? Int.max
                let ib = engines.firstIndex(of: b.engine) ?? Int.max
                return ia < ib
            }
            return out
        }
    }

    /// 从并行结果里挑主结果：优先主引擎的成功结果，否则取第一个成功结果
    static func pickPrimary(from results: [(engine: TranslateEngine, result: Result<String, Error>)],
                            preferred: TranslateEngine) -> (engine: TranslateEngine, result: Result<String, Error>)? {
        for item in results where item.engine == preferred {
            if case .success = item.result { return item }
        }
        for item in results {
            if case .success = item.result { return item }
        }
        return results.first
    }

    /// AI 润色 / 语法纠错：源语言与目标语言相同时调用
    func polish(_ text: String) async throws -> String {
        let s = TranslateSettings.shared
        guard !s.apiKey.isEmpty else { throw TranslateError.missingKey }
        let lang = detectLanguage(of: text)
        let langName = lang == "zh" ? "Chinese" : "English"
        return try await openAIChat(
            system: "You are a professional editor. Proofread and polish the following \(langName) text: fix grammar, spelling and punctuation, improve fluency and style, but keep the original meaning and tone. Return ONLY the polished text, no explanation, no quotes.",
            user: text)
    }

    /// 弹窗解释：仅 AI 引擎，未配置 Key 直接抛 missingKey，不拿机翻硬凑
    func explain(original: String, translation: String) async throws -> String {
        guard PopupLogic.aiConfigured(apiKey: TranslateSettings.shared.apiKey) else {
            throw TranslateError.missingKey
        }
        return try await openAIChat(
            system: "你是翻译解释助手。用简体中文简要解释原文的含义、词义/语境与译法依据；多义时列常见义并指出此处取哪一义。不确定就明说，不编造。控制在 200 字内。",
            user: "原文：\(original)\n译文：\(translation)")
    }

    /// 弹窗继续提问：带原文/译文/解释上下文，仅 AI 引擎
    func askFollowUp(original: String, translation: String,
                     explanation: String, question: String) async throws -> String {
        guard PopupLogic.aiConfigured(apiKey: TranslateSettings.shared.apiKey) else {
            throw TranslateError.missingKey
        }
        return try await openAIChat(
            system: "你是翻译助手。结合给出的原文、译文与解释回答用户追问，用简体中文，简洁准确，不确定就明说。",
            user: PopupLogic.followUpContext(original: original,
                translation: translation, explanation: explanation,
                question: question))
    }

    /// OpenAI 兼容接口的通用 chat 调用（翻译和润色共用）
    private func openAIChat(system: String, user: String) async throws -> String {
        let s = TranslateSettings.shared
        guard !s.apiKey.isEmpty else { throw TranslateError.missingKey }
        let base = s.apiBaseURL.trimmingCharacters(in: .init(charactersIn: "/"))
        guard let url = URL(string: "\(base)/chat/completions") else { throw TranslateError.badResponse }
        struct Msg: Codable { let role: String; let content: String }
        struct Req: Codable { let model: String; let messages: [Msg]; let temperature: Double }
        struct Resp: Codable {
            struct Choice: Codable { struct M: Codable { let content: String }; let message: M }
            let choices: [Choice]
        }
        let body = Req(model: s.model, messages: [
            Msg(role: "system", content: system),
            Msg(role: "user", content: user),
        ], temperature: 0.2)
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 20 // 网络超时上限，失败不阻塞交互（P0-2026-001）
        req.setValue("Bearer \(s.apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
            let msg = String(data: data, encoding: .utf8) ?? ""
            throw TranslateError.apiError("API 返回 \(http.statusCode)：\(msg.prefix(300))")
        }
        let decoded = try JSONDecoder().decode(Resp.self, from: data)
        guard let out = decoded.choices.first?.message.content.trimmingCharacters(in: .whitespacesAndNewlines),
              !out.isEmpty else { throw TranslateError.badResponse }
        return out
    }

    // MARK: Google 免费（translate.googleapis.com，无需 Key）
    private func googleTranslate(_ text: String, source: String, target: String) async throws -> String {
        let tl = target == "en" ? "en" : "zh-CN"
        let sl = source == "auto" ? "auto" : (source == "en" ? "en" : "zh-CN")
        var comps = URLComponents(string: "https://translate.googleapis.com/translate_a/single")!
        comps.queryItems = [
            URLQueryItem(name: "client", value: "gtx"),
            URLQueryItem(name: "sl", value: sl),
            URLQueryItem(name: "tl", value: tl),
            URLQueryItem(name: "dt", value: "t"),
            URLQueryItem(name: "q", value: text),
        ]
        guard let url = comps.url else { throw TranslateError.badResponse }
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: req)
        // 返回是 JSON 数组：[[["译文","原文",...]],...]
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [Any],
              let sentences = json.first as? [[Any]] else {
            throw TranslateError.badResponse
        }
        let out = sentences.compactMap { $0.first as? String }.joined()
        guard !out.isEmpty else { throw TranslateError.badResponse }
        return out
    }

    // MARK: OpenAI 兼容接口
    private func openAITranslate(_ text: String, source: String, target: String,
                                 ctx: MemoryContext) async throws -> String {
        let targetName = target == "en" ? "English" : "Simplified Chinese"
        let sourceName = source == "auto" ? "auto-detected language" : (source == "en" ? "English" : "Chinese")
        let memorySection = MemoryInjection.promptSection(ctx)
        return try await openAIChat(
            system: SoulPreferences.current.promptSection + "\n" + (memorySection.isEmpty ? "" : memorySection + "\n")
                + "You are a professional translator. Translate the user text from \(sourceName) into \(targetName). Return ONLY the translation, no explanation, no quotes, no pinyin. Preserve line breaks and formatting. Keep acronyms, proper nouns, product and standard names, and code identifiers in their original form. If the entire input is a single acronym or abbreviation, do not translate it literally; return it in the form: ACRONYM (full form, brief meaning in \(targetName)). Prefer the technical or professional meaning of terms over everyday meanings.",
            user: text)
    }

    // MARK: DeepL
    private func deepLTranslate(_ text: String, source: String, target: String) async throws -> String {
        let s = TranslateSettings.shared
        guard !s.deepLKey.isEmpty else { throw TranslateError.missingKey }
        let tl = target == "en" ? "EN-US" : "ZH"
        // Free Key 以 :fx 结尾走 api-free，否则走 api
        let host = s.deepLKey.hasSuffix(":fx") ? "https://api-free.deepl.com" : "https://api.deepl.com"
        guard let url = URL(string: "\(host)/v2/translate") else { throw TranslateError.badResponse }
        var items = [
            URLQueryItem(name: "auth_key", value: s.deepLKey),
            URLQueryItem(name: "text", value: text),
            URLQueryItem(name: "target_lang", value: tl),
        ]
        if source != "auto" {
            items.append(URLQueryItem(name: "source_lang", value: source == "en" ? "EN" : "ZH"))
        }
        var comps = URLComponents()
        comps.queryItems = items
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = comps.percentEncodedQuery?.data(using: .utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
            throw TranslateError.apiError("DeepL 返回 \(http.statusCode)")
        }
        struct Resp: Codable { struct T: Codable { let text: String }; let translations: [T] }
        let decoded = try JSONDecoder().decode(Resp.self, from: data)
        guard let out = decoded.translations.first?.text else { throw TranslateError.badResponse }
        return out
    }
}

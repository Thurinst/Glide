import AVFoundation

/// 全局共享朗读器：整个 App 只用一个 AVSpeechSynthesizer。
/// 朗读统计按喇叭点击次数计（用户 2026-12-21 定）：手动点击即记录，
/// 不论播放完成/打断；自动朗读与预热非点击不计。
final class SpeechService: NSObject, AVSpeechSynthesizerDelegate {
    static let shared = SpeechService()

    private let synthesizer = AVSpeechSynthesizer()
    private var currentText: String?
    private var voiceCache: [String: AVSpeechSynthesisVoice] = [:]
    private var didPrewarm = false

    private struct PendingPlayback {
        let utterance: AVSpeechUtterance
        let text: String
        let kind: PlaybackKind
        let trigger: String
        let entry: String
        var counted = false
        let startedAt = Date()
        let lang: String
    }
    private var pending: PendingPlayback?

    private override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// 可选音色列表：按语言前缀（zh/en）过滤系统已安装语音，
    /// 高品质（premium/enhanced）在前，同品质按名称排序。设置页下拉用。
    static func availableVoices(languagePrefix: String) -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(languagePrefix) }
            .sorted {
                if $0.quality.rawValue != $1.quality.rawValue {
                    return $0.quality.rawValue > $1.quality.rawValue
                }
                return $0.name.localizedCompare($1.name) == .orderedAscending
            }
    }

    /// 音色下拉显示名：名称（语言代码 · 品质），如「婷婷（zh-CN · 增强）」
    static func voiceDisplayName(_ voice: AVSpeechSynthesisVoice) -> String {
        let quality: String
        switch voice.quality {
        case .premium: quality = " · 优质"
        case .enhanced: quality = " · 增强"
        default: quality = ""
        }
        return "\(voice.name)（\(voice.language)\(quality)）"
    }

    private func voice(for language: String) -> AVSpeechSynthesisVoice? {
        // 用户在设置里选的音色优先（中英文分开）；音色被卸载/语言不匹配时回退系统默认
        let preferredID = language.hasPrefix("zh")
            ? TranslateSettings.shared.chineseVoiceID
            : TranslateSettings.shared.englishVoiceID
        let cacheKey = language + "|" + (preferredID ?? "")
        if let cached = voiceCache[cacheKey] { return cached }
        var resolved: AVSpeechSynthesisVoice?
        if let id = preferredID,
           let v = AVSpeechSynthesisVoice(identifier: id),
           v.language.hasPrefix(language.hasPrefix("zh") ? "zh" : "en") {
            resolved = v
        } else {
            resolved = AVSpeechSynthesisVoice(language: language)
        }
        if let v = resolved { voiceCache[cacheKey] = v }
        return resolved
    }

    /// 设置页试听：用指定音色（nil=系统默认）读一句样例，不记任何统计
    func previewVoice(identifier: String?, language: String) {
        stop()
        let sample = language.hasPrefix("zh")
            ? "你好，这是中文朗读的音色试听。"
            : "Hello, this is a preview of the English voice."
        let utter = AVSpeechUtterance(string: sample)
        if let id = identifier, let v = AVSpeechSynthesisVoice(identifier: id) {
            utter.voice = v
        } else {
            utter.voice = AVSpeechSynthesisVoice(language: language)
        }
        utter.rate = 0.5
        currentText = sample // 防同文本喇叭误判；不设 pending，不计数
        synthesizer.speak(utter)
    }

    /// 朗读；trigger=manual（点喇叭）时点击即统计，auto 不计。kind 原文/译文独立。
    func speak(_ text: String, language: String,
               kind: PlaybackKind = .translation,
               trigger: String = "manual", entry: String = "unknown") {
        guard !text.isEmpty else { return }
        if synthesizer.isSpeaking, currentText == text {
            // 同文本朗读中再点喇叭：点击事实照记，不重启播放
            if trigger == "manual" {
                DataLayer.shared.recordPlaybackClick(
                    text: text, kind: kind, trigger: trigger, entry: entry,
                    lang: language.hasPrefix("zh") ? "zh" : "en")
            }
            return
        }
        stop()
        currentText = text
        let utter = AVSpeechUtterance(string: text)
        utter.voice = voice(for: language)
        utter.rate = 0.5
        let lang = language.hasPrefix("zh") ? "zh" : "en"
        pending = PendingPlayback(utterance: utter, text: text,
                                  kind: kind, trigger: trigger, entry: entry,
                                  lang: lang)
        synthesizer.speak(utter)
        // 点击计数：手动点喇叭即记一次；自动播放单独记 trigger=auto，不冒充点击
        if trigger == "manual" || trigger == "auto" {
            DataLayer.shared.recordPlaybackClick(
                text: text, kind: kind, trigger: trigger, entry: entry,
                lang: lang)
        }
    }

    func stop() {
        // 清待播放状态（计数已在点击时完成，打断不影响已记次数）
        pending = nil
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        currentText = nil
    }

    func prewarm() {
        guard !didPrewarm else { return }
        didPrewarm = true
        _ = voice(for: "en-US")
        _ = voice(for: "zh-CN")
        let utter = AVSpeechUtterance(string: "a")
        utter.voice = voice(for: "en-US")
        utter.rate = 0.5
        utter.volume = 0
        synthesizer.speak(utter) // 不设 pending，不计数
    }

    // MARK: AVSpeechSynthesizerDelegate

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                           didFinish utterance: AVSpeechUtterance) {
        // 点击计数已在点击时完成；完成只记学习信号，不重复计点击
        if let p = pending, p.utterance === utterance {
            if p.trigger == "manual" {
                DataLayer.shared.recordPlaybackCompleted(
                    text: p.text, kind: p.kind, entry: p.entry,
                    durationMs: Int64(Date().timeIntervalSince(p.startedAt) * 1000),
                    lang: p.lang)
            }
            pending = nil
        }
        if currentText == utterance.speechString { currentText = nil }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                           didCancel utterance: AVSpeechUtterance) {
        if pending?.utterance === utterance { pending = nil }
        if currentText == utterance.speechString { currentText = nil }
    }
}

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
    }
    private var pending: PendingPlayback?

    private override init() {
        super.init()
        synthesizer.delegate = self
    }

    private func voice(for language: String) -> AVSpeechSynthesisVoice? {
        if let cached = voiceCache[language] { return cached }
        guard let v = AVSpeechSynthesisVoice(language: language) else { return nil }
        voiceCache[language] = v
        return v
    }

    /// 朗读；trigger=manual（点喇叭）时点击即统计，auto 不计。kind 原文/译文独立。
    func speak(_ text: String, language: String,
               kind: PlaybackKind = .translation,
               trigger: String = "manual", entry: String = "unknown") {
        guard !text.isEmpty else { return }
        if synthesizer.isSpeaking, currentText == text { return }
        stop()
        currentText = text
        let utter = AVSpeechUtterance(string: text)
        utter.voice = voice(for: language)
        utter.rate = 0.5
        pending = PendingPlayback(utterance: utter, text: text,
                                  kind: kind, trigger: trigger, entry: entry)
        synthesizer.speak(utter)
        // 点击计数：手动点喇叭即记一次（同一次点击只走这里一次，防重复）
        if trigger == "manual" {
            DataLayer.shared.recordPlaybackClick(
                text: text, kind: kind, trigger: trigger, entry: entry)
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
        // 计数已在点击时完成，这里只清状态，不再记录（防重复计）
        if pending?.utterance === utterance { pending = nil }
        if currentText == utterance.speechString { currentText = nil }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                           didCancel utterance: AVSpeechUtterance) {
        if pending?.utterance === utterance { pending = nil }
        if currentText == utterance.speechString { currentText = nil }
    }
}

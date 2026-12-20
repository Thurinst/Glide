import AVFoundation

/// 全局共享朗读器：整个 App 只用一个 AVSpeechSynthesizer。
/// Phase 3：播放完成回调计数——didFinish 且与当前待计数 utterance 匹配才记录，
/// 取消/被打断/重复回调不计数；预热静音不计数。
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

    /// 朗读并在实际播放成功后统计。kind 原文/译文独立，trigger manual/auto。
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
    }

    func stop() {
        // 先清待计数：被打断的播放 didCancel 回来时无匹配，不计数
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
        guard var p = pending, p.utterance === utterance, !p.counted else { return }
        p.counted = true
        pending = nil
        currentText = nil
        DataLayer.shared.recordPlaybackSuccess(
            text: p.text, kind: p.kind, trigger: p.trigger, entry: p.entry)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                           didCancel utterance: AVSpeechUtterance) {
        if pending?.utterance === utterance { pending = nil }
        if currentText == utterance.speechString { currentText = nil }
    }
}

import AVFoundation

/// 全局共享朗读器：整个 App 只用一个 AVSpeechSynthesizer
/// - 之前弹窗、主流程、主窗口各有一个独立的 synthesizer，多个实例同时读会叠音、听起来像卡顿，而且一个实例的 stop 停不掉另一个实例的声音
/// - 现在所有朗读都走这里，同一时间只有一个声音；任何地方停都能把正在读的停掉
final class SpeechService {
    static let shared = SpeechService()

    private let synthesizer = AVSpeechSynthesizer()
    /// 正在读的句子：防重复触发用（重复点同一句就不重新起）
    private var currentText: String?
    /// 按语言缓存嗓音对象：AVSpeechSynthesisVoice(language:) 每次现取都可能触发系统加载高质量嗓音，缓存后每种语言只取一次
    private var voiceCache: [String: AVSpeechSynthesisVoice] = [:]
    private var didPrewarm = false

    private init() {}

    private func voice(for language: String) -> AVSpeechSynthesisVoice? {
        if let cached = voiceCache[language] { return cached }
        guard let v = AVSpeechSynthesisVoice(language: language) else { return nil }
        voiceCache[language] = v
        return v
    }

    /// 朗读一段文字
    /// - 正在读同一句话时重复点：什么都不做，不重新起
    /// - 正在读别的句子：先停掉再读新的
    /// - 没在说话时直接读：不要无条件先调 stopSpeaking，闲置时调 stop 可能让 synthesizer 状态错乱，导致新句子开头顿一下、卡一下
    func speak(_ text: String, language: String) {
        guard !text.isEmpty else { return }
        if synthesizer.isSpeaking, currentText == text {
            return
        }
        stop()
        currentText = text
        let utter = AVSpeechUtterance(string: text)
        utter.voice = voice(for: language)
        utter.rate = 0.5
        synthesizer.speak(utter)
    }

    /// 停掉正在读的声音（任何调用方都能停）
    /// - 只在真的在说话时才调 stopSpeaking；没在说话就不调，避免多余的 stop 扰乱 synthesizer 状态
    func stop() {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        currentText = nil
    }

    /// 启动时预热（只做一次）：先把中英两种嗓音对象取出来缓存，再静音读一个短音节，真正走一遍合成管线，
    /// 把嗓音数据提前加载好，避免用户第一次点朗读时现加载嗓音导致开头顿一下。音量为 0，不出声。
    func prewarm() {
        guard !didPrewarm else { return }
        didPrewarm = true
        _ = voice(for: "en-US")
        _ = voice(for: "zh-CN")
        let utter = AVSpeechUtterance(string: "a")
        utter.voice = voice(for: "en-US")
        utter.rate = 0.5
        utter.volume = 0
        synthesizer.speak(utter)
    }
}

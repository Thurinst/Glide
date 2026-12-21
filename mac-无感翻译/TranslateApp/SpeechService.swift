import AVFoundation

/// 全局共享朗读器：系统语音（AVSpeechSynthesizer）与 DeepSeek 官方 TTS 二选一。
/// 朗读统计按喇叭点击次数计（用户 2026-12-21 定）：手动点击即记录，
/// 不论播放完成/打断；自动朗读与预热/试听非点击不计。
/// 计数口径与引擎无关：DeepSeek 请求失败回退系统语音时不重复计数，
/// 播放完成只记学习信号（recordPlaybackCompleted），不重复计点击。
final class SpeechService: NSObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    static let shared = SpeechService()

    private let synthesizer = AVSpeechSynthesizer()
    private var currentText: String?
    private var voiceCache: [String: AVSpeechSynthesisVoice] = [:]
    private var didPrewarm = false
    // DeepSeek TTS：下载中的请求与正在播放的音频；generation 防过期结果串话
    private var ttsTask: URLSessionDataTask?
    private var audioPlayer: AVAudioPlayer?
    private var generation = 0

    private struct PendingPlayback {
        let utterance: AVSpeechUtterance? // 系统语音才有；DeepSeek 为 nil
        let text: String
        let kind: PlaybackKind
        let trigger: String
        let entry: String
        var startedAt = Date() // 实际开始播放时刻（DeepSeek 下载完成后重置）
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

    /// 设置页试听（系统音色）：用指定音色（nil=系统默认）读一句样例，不记任何统计
    func previewVoice(identifier: String?, language: String) {
        stop()
        let sample = language.hasPrefix("zh")
            ? "你好，这是中文朗读的音色试听。"
            : "Hello, this is a preview of the English voice."
        currentText = sample // 防同文本喇叭误判；不设 pending，不计数
        speakWithSystemVoice(sample, language: language, voiceIdentifier: identifier)
    }

    /// 设置页试听（DeepSeek 音色 stella/tide）：不记任何统计；
    /// 无 Key/请求失败时回退系统语音试听，不静默无声。
    func previewDeepSeekVoice(_ voiceID: String) {
        stop()
        let sample = "你好，这是 DeepSeek 语音试听。Hello, this is a DeepSeek voice preview."
        currentText = sample
        let gen = generation
        fetchDeepSeekAudio(text: sample, voiceID: voiceID) { [weak self] data in
            guard let self, self.generation == gen else { return }
            if let data, self.playAudio(data) {
                return
            }
            self.speakWithSystemVoice(sample, language: "zh-CN", voiceIdentifier: nil)
        }
    }

    /// 朗读；trigger=manual（点喇叭）时点击即统计，auto 单独记 trigger=auto。
    /// kind 原文/译文独立。引擎按设置：DeepSeek 失败/无 Key/超长自动回退系统语音，
    /// 回退不重复计数（计数只在入口记一次）。
    func speak(_ text: String, language: String,
               kind: PlaybackKind = .translation,
               trigger: String = "manual", entry: String = "unknown") {
        guard !text.isEmpty else { return }
        let lang = language.hasPrefix("zh") ? "zh" : "en"
        let isBusy = synthesizer.isSpeaking || (audioPlayer?.isPlaying ?? false) || ttsTask != nil
        if isBusy, currentText == text {
            // 同文本朗读/下载中再点喇叭：点击事实照记，不重启播放
            if trigger == "manual" {
                DataLayer.shared.recordPlaybackClick(
                    text: text, kind: kind, trigger: trigger, entry: entry, lang: lang)
            }
            return
        }
        stop()
        currentText = text
        // 点击计数：手动点喇叭即记一次；自动播放单独记 trigger=auto，不冒充点击
        if trigger == "manual" || trigger == "auto" {
            DataLayer.shared.recordPlaybackClick(
                text: text, kind: kind, trigger: trigger, entry: entry, lang: lang)
        }
        let settings = TranslateSettings.shared
        // 超长文本不走 DeepSeek（接口上限 10000 计费字符且按字收费、延迟大），直接系统语音
        if settings.speechEngine == "deepseek", text.count <= 2000,
           !settings.resolvedDeepSeekTTSKey.isEmpty {
            pending = PendingPlayback(utterance: nil, text: text,
                                      kind: kind, trigger: trigger, entry: entry, lang: lang)
            let gen = generation
            fetchDeepSeekAudio(text: text, voiceID: settings.deepSeekVoice) { [weak self] data in
                guard let self, self.generation == gen else { return }
                if let data, self.playAudio(data) {
                    self.pending?.startedAt = Date()
                    return
                }
                // 失败回退系统语音：计数已在入口记过，这里只补播放与完成信号
                self.pending = nil
                self.speakWithSystemVoice(text, language: language, voiceIdentifier: nil,
                                          kind: kind, trigger: trigger, entry: entry)
            }
        } else {
            speakWithSystemVoice(text, language: language, voiceIdentifier: nil,
                                 kind: kind, trigger: trigger, entry: entry)
        }
    }

    /// 系统语音播放本体。kind/trigger/entry 为 nil 时是试听，不设 pending、不记完成信号；
    /// 正常朗读时设 pending 以便完成时记学习信号。点击计数不在这里记（入口已记）。
    private func speakWithSystemVoice(_ text: String, language: String,
                                      voiceIdentifier: String?,
                                      kind: PlaybackKind? = nil,
                                      trigger: String? = nil, entry: String? = nil) {
        let utter = AVSpeechUtterance(string: text)
        if let id = voiceIdentifier, let v = AVSpeechSynthesisVoice(identifier: id) {
            utter.voice = v
        } else {
            utter.voice = voice(for: language)
        }
        utter.rate = 0.5
        if let kind, let trigger, let entry {
            pending = PendingPlayback(utterance: utter, text: text,
                                      kind: kind, trigger: trigger, entry: entry,
                                      lang: language.hasPrefix("zh") ? "zh" : "en")
        }
        synthesizer.speak(utter)
    }

    /// DeepSeek 官方 TTS：POST /v1/tools/tts，voice_id=stella/tide，返回 WAV。
    /// 完成回调在主线程；任何失败（无 Key/网络/非 200/空数据）回调 nil 由调用方回退。
    private func fetchDeepSeekAudio(text: String, voiceID: String,
                                    completion: @escaping (Data?) -> Void) {
        let key = TranslateSettings.shared.resolvedDeepSeekTTSKey
        guard !key.isEmpty,
              let url = URL(string: "https://api.deepseek.com/v1/tools/tts") else {
            completion(nil)
            return
        }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = ["text": text,
                                   "voice_id": voiceID == "tide" ? "tide" : "stella",
                                   "format": "wav"]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        var task: URLSessionDataTask!
        task = URLSession.shared.dataTask(with: req) { [weak self] data, response, _ in
            DispatchQueue.main.async {
                if self?.ttsTask === task { self?.ttsTask = nil }
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                // 只接受 200 且像 WAV（RIFF 头）的数据，错误 JSON 不当音频播
                if status == 200, let data, data.count > 44,
                   data.prefix(4) == Data("RIFF".utf8) {
                    completion(data)
                } else {
                    completion(nil)
                }
            }
        }
        ttsTask = task
        task.resume()
    }

    /// 播放 DeepSeek 返回的 WAV；解码/播放失败返回 false 由调用方回退系统语音
    private func playAudio(_ data: Data) -> Bool {
        do {
            let player = try AVAudioPlayer(data: data)
            player.delegate = self
            guard player.prepareToPlay(), player.play() else { return false }
            audioPlayer = player
            return true
        } catch {
            return false
        }
    }

    func stop() {
        // 清待播放状态（计数已在点击时完成，打断不影响已记次数）；
        // generation 递增使在途 DeepSeek 请求结果作废，Esc/关闭立即生效
        generation += 1
        pending = nil
        ttsTask?.cancel()
        ttsTask = nil
        audioPlayer?.stop()
        audioPlayer = nil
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
            recordCompleted(p)
            pending = nil
        }
        if currentText == utterance.speechString { currentText = nil }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                           didCancel utterance: AVSpeechUtterance) {
        if pending?.utterance === utterance { pending = nil }
        if currentText == utterance.speechString { currentText = nil }
    }

    // MARK: AVAudioPlayerDelegate（DeepSeek 音频）

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        if flag, let p = pending, p.utterance == nil {
            recordCompleted(p)
        }
        if pending?.utterance == nil { pending = nil }
        audioPlayer = nil
        currentText = nil
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        // 解码中途出错：按未完成处理，不记完成信号（点击计数已记，不回滚）
        if pending?.utterance == nil { pending = nil }
        audioPlayer = nil
        currentText = nil
    }

    private func recordCompleted(_ p: PendingPlayback) {
        if p.trigger == "manual" {
            DataLayer.shared.recordPlaybackCompleted(
                text: p.text, kind: p.kind, entry: p.entry,
                durationMs: Int64(Date().timeIntervalSince(p.startedAt) * 1000),
                lang: p.lang)
        }
    }
}

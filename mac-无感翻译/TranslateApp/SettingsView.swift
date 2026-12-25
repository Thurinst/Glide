import AppKit
import ServiceManagement

/// 快捷键录制按钮：点一下进入录制，再按任意组合键即保存（Esc 取消）
private final class HotkeyRecordButton: NSButton {
    var hotkeyAction: HotkeyAction = .selection
    private var monitor: Any?
    private var recording = false

    func configure(action: HotkeyAction) {
        hotkeyAction = action
        target = self
        self.action = #selector(startRecording)
        bezelStyle = .rounded
        updateTitle()
    }

    func updateTitle() {
        title = TranslateSettings.shared.hotkeyDescription(for: hotkeyAction)
    }

    @objc private func startRecording() {
        if recording { cancelRecording(); return }
        recording = true
        title = "按下快捷键…（Esc 取消）"
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self else { return event }
            if event.keyCode == 53 { // Esc
                self.cancelRecording()
                return nil
            }
            // 纯修饰键（Cmd/Shift/Option/Ctrl/Fn）不算快捷键
            let ignored: Set<UInt16> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]
            if ignored.contains(event.keyCode) { return nil }
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            TranslateSettings.shared.setHotkey(event.keyCode, modifiers: mods, for: self.hotkeyAction)
            HotkeyManager.shared.reload()
            self.stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        recording = false
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        updateTitle()
    }

    private func cancelRecording() {
        recording = false
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        updateTitle()
    }
}

/// 设置窗口：Apple HIG 风格，分四个标签页：通用 / 翻译服务 / 快捷键 / 关于
final class SettingsWindowController: NSWindowController, NSTextFieldDelegate {
    // MARK: 通用
    private let launchCheck = NSSwitch()
    private let autoUpdateCheck = NSSwitch()
    private let statusBarNameCheck = NSSwitch()
    private let autoCheck = NSSwitch()
    private let dragSelectCheck = NSSwitch()
    private let doubleClickSelectCheck = NSSwitch()
    private let popButtonCheck = NSSwitch()
    private let recordHistoryCheck = NSSwitch()
    private let clipboardWatchCheck = NSSwitch()
    private let autoSpeakCheck = NSSwitch()
    // 朗读音色：中英文分开选，第一项「系统默认」（identifier=nil），其余与 popup 顺序一一对应
    private let chineseVoicePopup = NSPopUpButton()
    private let englishVoicePopup = NSPopUpButton()
    private var chineseVoiceIDs: [String?] = [nil]
    private var englishVoiceIDs: [String?] = [nil]
    // 朗读引擎：系统语音 / DeepSeek 官方 TTS（stella 女声 / tide 男声）
    private let speechEnginePopup = NSPopUpButton()
    private let deepSeekVoicePopup = NSPopUpButton()
    private let deepSeekKeyField = NSSecureTextField(string: "")
    private let showOriginalCheck = NSSwitch()
    private let popupExplainCheck = NSSwitch()
    private let clipboardCheck = NSSwitch()

    // MARK: 翻译服务
    private let enginePopup = NSPopUpButton()
    private let googleCheck = NSSwitch()
    private let deepLCheck = NSSwitch()
    private let aiCheck = NSSwitch()
    private let apiBaseField = NSTextField(string: "")
    private let apiKeyField = NSSecureTextField(string: "")
    private let modelField = NSTextField(string: "")
    private let deepLKeyField = NSSecureTextField(string: "")
    private let targetPopup = NSPopUpButton()

    // MARK: 快捷键
    private var hotkeyButtons: [HotkeyRecordButton] = []
    // 本地记忆三开关：采集/检索真实生效；AI 辅助规划中，禁用不伪装
    private let memoryCollectSwitch = NSSwitch()
    private let memoryRetrievalSwitch = NSSwitch()
    private let aiAssistSwitch = NSSwitch()
    private var rootView: NSView?
    // 钥匙串惰性读取（下一批）：打开/构建设置页不读机密，字段先空着；
    // 只有用户输入（dirty）或点「显示/编辑」异步读回后改动才保存，
    // 留空保持原 Key 不变，绝不因未读而把已存 Key 清掉。
    private var dirtySecrets: Set<String> = []
    private var loadedSecrets: [String: String] = [:]
    private let revealSecretsBtn = NSButton(
        title: "显示/编辑已保存的 Key（需钥匙串授权）", target: nil, action: nil)
    private let secretStatusLabel = NSTextField(labelWithString: "")
    // 朗读动态行（§4.9）：没添加 DeepSeek Key 时整行不出现
    private var speechEngineRow: NSView?
    private var deepSeekVoiceRow: NSView?
    private var deepSeekHintLabel: NSTextField?
    /// 嵌入侧边栏壳时取内容视图（独立窗口仍可用）
    var embeddableContentView: NSView? { rootView }
    func refresh() { loadValues() }

    convenience init() {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 720),
                           styleMask: [.titled, .closable], backing: .buffered, defer: false)
        win.title = "无感翻译 — 设置"
        win.center()
        self.init(window: win)
        buildUI()
        loadValues()
    }

    // MARK: UI 搭建

    private func sectionHeader(_ title: String) -> NSView {
        let label = DesignSystem.truncatingLabel(
            title, font: .systemFont(ofSize: 13, weight: .semibold))
        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        let stack = NSStackView(views: [label, divider])
        stack.orientation = .vertical
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        divider.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        return stack
    }

    private func hint(_ s: String) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.font = .systemFont(ofSize: 11)
        l.textColor = .secondaryLabelColor
        l.lineBreakMode = .byWordWrapping
        l.usesSingleLineMode = false
        l.cell?.wraps = true
        l.maximumNumberOfLines = 0
        // 宽度由 tab 内容区决定（钉满 stack），长说明自动换行不撑窗
        l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }

    private func row(_ title: String, _ view: NSView) -> NSView {
        let label = DesignSystem.wrappingLabel(
            title, font: .systemFont(ofSize: 13))
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let r = NSStackView(views: [label, view])
        r.orientation = .horizontal
        r.spacing = 8
        r.alignment = .centerY
        r.translatesAutoresizingMaskIntoConstraints = false
        return r
    }

    private func tabView(label: String, views: [NSView]) -> NSTabViewItem {
        // 每页内部滚动：内容再长也不撑爆窗口，任意缩放自适应（§4.12）
        let container = NSView()
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        let scroll = NSScrollView()
        DesignSystem.configureScrollView(scroll, bottomInset: 24)
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let doc = DesignSystem.FlippedDocumentView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(stack)
        scroll.documentView = doc
        container.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: container.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            stack.topAnchor.constraint(equalTo: doc.topAnchor, constant: 18),
            stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -24),
            stack.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -24),
            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            doc.heightAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.heightAnchor),
        ])
        // 说明文字宽度钉满内容区；所有控件可压缩，长说明/长选项只能换行或收缩
        DesignSystem.preventIntrinsicStretch(stack)
        // 防竖向压缩：doc 按内容全高生长，滚到底底部说明不贴边被切
        stack.setContentCompressionResistancePriority(.defaultHigh, for: .vertical)
        for view in views {
            view.setContentCompressionResistancePriority(.defaultHigh, for: .vertical)
        }
        for view in views {
            // 原型卡片内行项目满宽左对齐；短内容也不靠左下漂移
            if view is NSTextField || view is NSStackView {
                view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            }
        }
        let item = NSTabViewItem(identifier: label)
        item.label = label
        item.view = container
        return item
    }

    /// 原型 .set-row：左标题+说明，右控件（开关/下拉），满宽伸缩
    private func setRow(_ title: String, _ desc: String,
                        _ control: NSView) -> NSView {
        let t = DesignSystem.truncatingLabel(
            title, font: .systemFont(ofSize: 13.5, weight: .semibold),
            color: DesignSystem.protoText)
        var texts: [NSView] = [t]
        if !desc.isEmpty { texts.append(DesignSystem.mutedTextLabel(desc)) }
        let stack = DesignSystem.vStack(texts, spacing: 2)
        control.translatesAutoresizingMaskIntoConstraints = false
        let r = NSStackView(views: [stack, control])
        r.orientation = .horizontal
        r.alignment = .centerY
        r.spacing = 16
        r.translatesAutoresizingMaskIntoConstraints = false
        return r
    }

    private func settingsCard(_ title: String, badge: String? = nil,
                              planned: Bool = false,
                              _ views: [NSView]) -> NSView {
        var head: [NSView] = [DesignSystem.cardTitle(title)]
        if let badge {
            head.append(DesignSystem.badge(badge, planned: planned))
        }
        let headRow = NSStackView(views: head)
        headRow.orientation = .horizontal
        headRow.alignment = .centerY
        headRow.spacing = 8
        headRow.translatesAutoresizingMaskIntoConstraints = false
        return DesignSystem.card(
            DesignSystem.vStack([headRow] + views, spacing: 12))
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }

        for check in [launchCheck, autoUpdateCheck, statusBarNameCheck,
                      autoCheck, dragSelectCheck, doubleClickSelectCheck,
                      popButtonCheck, recordHistoryCheck, clipboardWatchCheck,
                      autoSpeakCheck, showOriginalCheck, popupExplainCheck,
                      clipboardCheck] {
            check.target = self
            check.action = #selector(saveAll)
        }
        memoryCollectSwitch.target = self
        memoryCollectSwitch.action = #selector(toggleMemoryCollect)
        memoryRetrievalSwitch.target = self
        memoryRetrievalSwitch.action = #selector(toggleMemoryRetrieval)
        aiAssistSwitch.isEnabled = false
        aiAssistSwitch.state = .off

        func fillVoicePopup(_ popup: NSPopUpButton, prefix: String) -> [String?] {
            popup.removeAllItems()
            popup.addItem(withTitle: "系统默认")
            var ids: [String?] = [nil]
            for voice in SpeechService.availableVoices(languagePrefix: prefix) {
                popup.addItem(withTitle: SpeechService.voiceDisplayName(voice))
                ids.append(voice.identifier)
            }
            popup.target = self
            popup.action = #selector(saveAll)
            DesignSystem.flexibleWidth(popup, preferred: 300)
            return ids
        }
        chineseVoiceIDs = fillVoicePopup(chineseVoicePopup, prefix: "zh")
        englishVoiceIDs = fillVoicePopup(englishVoicePopup, prefix: "en")
        let chinesePreviewBtn = NSButton(
            title: "试听", target: self, action: #selector(previewChineseVoice))
        chinesePreviewBtn.bezelStyle = .rounded
        let englishPreviewBtn = NSButton(
            title: "试听", target: self, action: #selector(previewEnglishVoice))
        englishPreviewBtn.bezelStyle = .rounded
        speechEnginePopup.addItems(
            withTitles: ["系统语音（离线免费）", "DeepSeek 语音（联网收费）"])
        speechEnginePopup.target = self
        speechEnginePopup.action = #selector(saveAll)
        DesignSystem.flexibleWidth(speechEnginePopup, preferred: 300)
        deepSeekVoicePopup.addItems(withTitles: ["stella（女声）", "tide（男声）"])
        deepSeekVoicePopup.target = self
        deepSeekVoicePopup.action = #selector(saveAll)
        DesignSystem.flexibleWidth(deepSeekVoicePopup, preferred: 300)
        let deepSeekPreviewBtn = NSButton(
            title: "试听", target: self, action: #selector(previewDeepSeekVoice))
        deepSeekPreviewBtn.bezelStyle = .rounded
        DesignSystem.flexibleWidth(deepSeekKeyField, preferred: 300)
        func voiceRow(_ title: String, _ popup: NSPopUpButton,
                      _ preview: NSView) -> NSView {
            let label = DesignSystem.wrappingLabel(
                title, font: .systemFont(ofSize: 13))
            popup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            preview.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let r = NSStackView(views: [label, popup, preview])
            r.orientation = .horizontal
            r.spacing = 8
            r.alignment = .centerY
            r.translatesAutoresizingMaskIntoConstraints = false
            return r
        }
        speechEngineRow = voiceRow("朗读引擎：", speechEnginePopup, NSView())
        deepSeekVoiceRow = voiceRow("DeepSeek 音色：", deepSeekVoicePopup,
                                    deepSeekPreviewBtn)
        deepSeekHintLabel = hint(
            "DeepSeek 语音为官方 TTS（stella 女声 / tide 男声，中英文共用），"
            + "联网按字符收费，朗读文本会发送给 DeepSeek。Key 可留空：AI 接口本身"
            + "是 DeepSeek 时自动复用 AI Key；单独填写则优先用这里的（存 Keychain）。"
            + "无 Key 或请求失败时自动回退系统语音。")

        // ---- 翻译服务控件 ----
        enginePopup.addItems(
            withTitles: TranslateEngine.allCases.map { $0.displayName })
        enginePopup.target = self
        enginePopup.action = #selector(engineChanged)
        for check in [googleCheck, deepLCheck, aiCheck] {
            check.target = self
            check.action = #selector(engineChanged)
        }
        DesignSystem.flexibleWidth(apiBaseField, preferred: 340)
        DesignSystem.flexibleWidth(apiKeyField, preferred: 340)
        DesignSystem.flexibleWidth(modelField, preferred: 200)
        DesignSystem.flexibleWidth(deepLKeyField, preferred: 340)
        for f in [apiKeyField, deepLKeyField, deepSeekKeyField] {
            f.delegate = self
        }
        revealSecretsBtn.bezelStyle = .rounded
        revealSecretsBtn.target = self
        revealSecretsBtn.action = #selector(revealSecrets)
        secretStatusLabel.font = .systemFont(ofSize: 12)
        secretStatusLabel.textColor = .secondaryLabelColor
        secretStatusLabel.lineBreakMode = .byWordWrapping
        secretStatusLabel.maximumNumberOfLines = 0
        secretStatusLabel.setContentCompressionResistancePriority(
            .defaultLow, for: .horizontal)
        targetPopup.addItems(withTitles: [
            "自动（有中文→英文，否则→中文）", "固定译成中文", "固定译成英文"])
        targetPopup.target = self
        targetPopup.action = #selector(saveAll)

        // ---- 快捷键 ----
        var hotkeyViews: [NSView] = [
            hint("点一下按钮，再按你想要的组合键即可修改，立即生效。"
                 + "全局快捷键不需要辅助功能权限。")]
        for action in HotkeyAction.allCases {
            let button = HotkeyRecordButton()
            button.configure(action: action)
            hotkeyButtons.append(button)
            hotkeyViews.append(setRow(action.title, "", button))
        }

        // ---- 卡片分组（原型 set-row）----
        let cards: [NSView] = [
            settingsCard("启动与行为", [
                setRow("开机自启", "", launchCheck),
                setRow("启动时自动检查更新", "", autoUpdateCheck),
                setRow("在状态栏显示名称",
                       "图标旁显示「无感翻译」；状态栏菜单里也可勾选，两处同步",
                       statusBarNameCheck),
            ]),
            settingsCard("划词触发", [
                setRow("划词翻译总开关",
                       "关掉则拖拽和双击选中都不翻译", autoCheck),
                setRow("拖拽划词选中时翻译",
                       "关掉则拖拽选中不翻译", dragSelectCheck),
                setRow("双击选中时翻译",
                       "双击/三击选词也出「译」图标；关掉则双击选中不翻译",
                       doubleClickSelectCheck),
                setRow("点击「译」图标才翻译",
                       "划词后只显示小「译」图标，点一下才翻译；关掉则划词自动弹翻译",
                       popButtonCheck),
                setRow("复制翻译（默认关）",
                       "监听普通复制并自动翻译；开启后复制的文本会发送给当前翻译引擎。"
                       + "敏感 App 排除名单内的 App 中复制不自动翻译；"
                       + "来源靠前台 App 近似判断，快速切窗可能误判。",
                       clipboardWatchCheck),
                setRow("记录划词历史",
                       "每次划词翻译都保存到历史记录", recordHistoryCheck),
                setRow("弹窗里同时显示原文", "", showOriginalCheck),
                setRow("弹窗里翻译+解释同时呈现",
                       "需配置 AI 引擎；Google/DeepL 机翻不生成解释，"
                       + "弹窗里也可点「解释」临时开关。",
                       popupExplainCheck),
                setRow("Cmd+C 兜底",
                       "辅助功能读不到时用 Cmd+C 兜底核对选区（推荐开）",
                       clipboardCheck),
                hint("划词翻译需要系统权限：系统设置 → 隐私与安全性 → "
                     + "辅助功能，添加「无感翻译」并允许。"),
            ]),
            settingsCard("翻译服务（API）", [
                row("主翻译引擎：", enginePopup),
                hint("主引擎的结果显示在悬浮窗最上方；其他已填 Key 的引擎会并行"
                     + "查询，结果对照显示在下方。朗读引擎与音色按已添加的 API "
                     + "动态出现：没添加的 API 不显示、不占位、不灰置。"),
                setRow("Google 免费机翻", "无需 Key", googleCheck),
                setRow("DeepL API", "", deepLCheck),
                row("DeepL Key：", deepLKeyField),
                hint("DeepL Free Key 以 :fx 结尾，自动走免费接口。"),
                setRow("AI 大模型", "OpenAI 兼容接口", aiCheck),
                row("AI 接口地址：", apiBaseField),
                hint("OpenAI: https://api.openai.com/v1  "
                     + "DeepSeek: https://api.deepseek.com/v1  "
                     + "通义: https://dashscope.aliyuncs.com/compatible-mode/v1"),
                row("AI API Key：", apiKeyField),
                row("AI 模型：", modelField),
                hint("如 gpt-4o-mini、deepseek-chat、qwen-plus。自动识别时不会"
                     + "中译中/英译英：原文与目标同语言会自动翻转方向。"),
                row("目标语言：", targetPopup),
                revealSecretsBtn,
                secretStatusLabel,
                hint("打开设置页不会读取钥匙串：Key 输入框留空表示保持原 Key "
                     + "不变，输入新值才替换；点上方按钮才会向钥匙串请求读取。"),
            ]),
            settingsCard("朗读", [
                setRow("翻译完成后自动朗读译文",
                       "自动朗读单独统计，不冒充手动点击", autoSpeakCheck),
                speechEngineRow!,
                voiceRow("中文朗读音色：", chineseVoicePopup, chinesePreviewBtn),
                voiceRow("英文朗读音色：", englishVoicePopup, englishPreviewBtn),
                hint("系统音色来自 macOS 已安装的系统语音；更多音色在 系统设置 → "
                     + "辅助功能 → 朗读内容 下载后回到这里选。"),
                deepSeekVoiceRow!,
                row("DeepSeek Key（添加后出现 DeepSeek 朗读）：",
                    deepSeekKeyField),
                deepSeekHintLabel!,
            ]),
            settingsCard("本地自动记忆", badge: "运行中 · 默认开", [
                DesignSystem.bodyText(
                    "基础记忆由本机代码按规则整理查询、朗读与纠错，离线可用、"
                    + "不依赖 AI、不联网、数据不离机。不开 AI 也有完整本地记忆；"
                    + "AI 辅助只是可选的整理增强。"),
                setRow("记忆采集",
                       "决定翻译/朗读/纠错行为是否写入本地记忆。关闭：不再记录"
                       + "新行为，已有记忆保留，翻译照常发送与返回"
                       + "（关采集 ≠ 不发送翻译请求）。",
                       memoryCollectSwitch),
                setRow("记忆检索与应用",
                       "决定已有记忆是否被检索并用于选义、提示与导出。关闭："
                       + "记忆仍保存在本地，但不参与翻译。",
                       memoryRetrievalSwitch),
                setRow("AI 辅助记忆",
                       "规划中，尚未实现，默认关。关 AI 辅助 ≠ 关 AI 翻译；"
                       + "关 AI 辅助 ≠ 关本地记忆。",
                       aiAssistSwitch),
                hint("三开关彼此独立。删除数据在记忆页原位进行，点击弹确认弹窗。"),
            ]),
            settingsCard("快捷键", hotkeyViews),
        ]

        let saveBtn = NSButton(
            title: "保存 Key 与服务设置", target: self,
            action: #selector(saveAll))
        saveBtn.bezelStyle = .rounded
        saveBtn.keyEquivalent = "\r"
        let saveSpacer = NSView()
        saveSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let buttonRow = NSStackView(views: [saveSpacer, saveBtn])
        buttonRow.orientation = .horizontal
        buttonRow.translatesAutoresizingMaskIntoConstraints = false

        let pageTitle = DesignSystem.pageHeader("设置", badge: "已实现")
        let pageDesc = DesignSystem.pageDescription(
            "分组清晰、长说明自动换行；隐私开关彼此独立，关采集不等于不发送。"
            + "开关与快捷键改完立即生效；Key、接口地址、模型需点右下按钮保存。")

        // 整页内滚：内距 30，卡片满宽伸缩，长说明换行不贴边
        let stack = NSStackView(views: [pageTitle, pageDesc] + cards
                                + [buttonRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.setCustomSpacing(4, after: pageTitle)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let scroll = NSScrollView()
        DesignSystem.configureScrollView(scroll, bottomInset: 24)
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let doc = DesignSystem.FlippedDocumentView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(stack)
        scroll.documentView = doc
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(scroll)
        content.addSubview(container)
        NSLayoutConstraint.activate([
            container.topAnchor.constraint(equalTo: content.topAnchor),
            container.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            container.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            scroll.topAnchor.constraint(equalTo: container.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            stack.topAnchor.constraint(equalTo: doc.topAnchor, constant: 26),
            stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 30),
            stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -30),
            stack.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -24),
            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            doc.heightAnchor.constraint(
                greaterThanOrEqualTo: scroll.contentView.heightAnchor),
        ])
        for view in stack.arrangedSubviews {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        DesignSystem.preventIntrinsicStretch(stack)
        rootView = container
    }

    @objc private func toggleMemoryCollect() {
        let on = memoryCollectSwitch.state == .on
        DispatchQueue.global(qos: .utility).async {
            try? DataLayer.shared.memoryService?.settings.setCollectEnabled(on)
        }
    }

    @objc private func toggleMemoryRetrieval() {
        let on = memoryRetrievalSwitch.state == .on
        DispatchQueue.global(qos: .utility).async {
            try? DataLayer.shared.memoryService?.settings.setRetrievalEnabled(on)
        }
    }

    // MARK: 读写

    private func loadValues() {
        let s = TranslateSettings.shared
        enginePopup.selectItem(at: TranslateEngine.allCases.firstIndex(of: s.engine) ?? 0)
        apiBaseField.stringValue = s.apiBaseURL
        updateSecretPlaceholders()
        modelField.stringValue = s.model
        targetPopup.selectItem(at: s.fixedTarget == "auto" ? 0 : (s.fixedTarget == "zh-CN" ? 1 : 2))
        launchCheck.state = s.launchAtLogin ? .on : .off
        autoUpdateCheck.state = s.autoCheckForUpdates ? .on : .off
        statusBarNameCheck.state = s.showStatusBarName ? .on : .off
        autoCheck.state = s.autoTranslateOnSelect ? .on : .off
        dragSelectCheck.state = s.dragSelectEnabled ? .on : .off
        doubleClickSelectCheck.state = s.doubleClickSelectEnabled ? .on : .off
        popButtonCheck.state = s.showPopButton ? .on : .off
        recordHistoryCheck.state = s.recordSelectionHistory ? .on : .off
        clipboardWatchCheck.state = s.clipboardWatch ? .on : .off
        autoSpeakCheck.state = s.autoSpeak ? .on : .off
        showOriginalCheck.state = s.showOriginal ? .on : .off
        popupExplainCheck.state = s.popupShowExplanation ? .on : .off
        clipboardCheck.state = (UserDefaults.standard.object(forKey: "clipboardFallback") as? Bool ?? true) ? .on : .off
        // 所选音色已卸载时下拉回落「系统默认」显示（偏好值保留，朗读时自动回退）
        chineseVoicePopup.selectItem(at: chineseVoiceIDs.firstIndex(of: s.chineseVoiceID) ?? 0)
        englishVoicePopup.selectItem(at: englishVoiceIDs.firstIndex(of: s.englishVoiceID) ?? 0)
        speechEnginePopup.selectItem(at: s.speechEngine == "deepseek" ? 1 : 0)
        deepSeekVoicePopup.selectItem(at: s.deepSeekVoice == "tide" ? 1 : 0)
        googleCheck.state = s.isEngineEnabled(.googleFree) ? .on : .off
        deepLCheck.state = s.isEngineEnabled(.deepL) ? .on : .off
        aiCheck.state = s.isEngineEnabled(.openAI) ? .on : .off
        for b in hotkeyButtons { b.updateTitle() }
        if let settings = DataLayer.shared.memoryService?.settings {
            memoryCollectSwitch.state = settings.collectEnabled ? .on : .off
            memoryRetrievalSwitch.state = settings.retrievalEnabled ? .on : .off
        }
        updateFieldVisibility()
    }

    private func updateFieldVisibility() {
        apiBaseField.isEnabled = aiCheck.state == .on
        apiKeyField.isEnabled = aiCheck.state == .on
        modelField.isEnabled = aiCheck.state == .on
        deepLKeyField.isEnabled = deepLCheck.state == .on
        // §4.9 动态语音：没添加 DeepSeek Key（专用或 AI 复用）时，
        // 朗读引擎与 DeepSeek 音色整行不出现、不占位；
        // 添加后自动出现；移除正在用的 Key 自动回退系统语音。
        // 只看非机密已配置标记，不为显示状态读钥匙串
        let providers = SpeechEngineAvailability.availableProviders(
            resolvedDeepSeekKey: TranslateSettings.shared
                .hasDeepSeekTTSKeyConfigured ? "configured" : "")
        let hasDeepSeek = providers.contains(.deepseek)
        speechEngineRow?.isHidden = !hasDeepSeek
        deepSeekVoiceRow?.isHidden = !hasDeepSeek
        deepSeekHintLabel?.isHidden = !hasDeepSeek
        if hasDeepSeek {
            let titles = providers.map(\.displayName)
            if speechEnginePopup.itemTitles != titles {
                let selected = TranslateSettings.shared.speechEngine
                speechEnginePopup.removeAllItems()
                speechEnginePopup.addItems(withTitles: titles)
                speechEnginePopup.selectItem(
                    at: selected == "deepseek" ? 1 : 0)
            }
        } else if TranslateSettings.shared.speechEngine == "deepseek" {
            TranslateSettings.shared.speechEngine = "system"
            speechEnginePopup.selectItem(at: 0)
        }
        let useDeepSeek = hasDeepSeek
            && speechEnginePopup.indexOfSelectedItem == 1
        chineseVoicePopup.isEnabled = !useDeepSeek
        englishVoicePopup.isEnabled = !useDeepSeek
        deepSeekVoicePopup.isEnabled = useDeepSeek
        deepSeekKeyField.isEnabled = true
    }

    @objc private func engineChanged() { updateFieldVisibility(); saveAll() }

    @objc private func checkPermission() {
        let ok = SelectionMonitor.checkAccessibilityPermission()
        let alert = NSAlert()
        alert.messageText = ok ? "辅助功能权限已开启 ✓" : "请在 系统设置 → 隐私与安全性 → 辅助功能 里勾选本 App"
        alert.runModal()
    }

    @objc private func checkForUpdates() { AppUpdater.shared.checkForUpdates() }

    @objc private func previewChineseVoice() {
        saveAll()
        SpeechService.shared.previewVoice(identifier: TranslateSettings.shared.chineseVoiceID,
                                          language: "zh-CN")
    }

    @objc private func previewEnglishVoice() {
        saveAll()
        SpeechService.shared.previewVoice(identifier: TranslateSettings.shared.englishVoiceID,
                                          language: "en-US")
    }

    @objc private func previewDeepSeekVoice() {
        saveAll()
        SpeechService.shared.previewDeepSeekVoice(TranslateSettings.shared.deepSeekVoice)
    }

    @objc private func saveAll() {
        let s = TranslateSettings.shared
        s.engine = TranslateEngine.allCases[enginePopup.indexOfSelectedItem]
        s.apiBaseURL = apiBaseField.stringValue.trimmingCharacters(in: .whitespaces)
        let apiKeyResult = saveSecretIfEdited(
            account: "apiKey", field: apiKeyField) { s.saveAPIKey($0) }
        s.model = modelField.stringValue.trimmingCharacters(in: .whitespaces)
        let deepLKeyResult = saveSecretIfEdited(
            account: "deepLKey", field: deepLKeyField) { s.saveDeepLKey($0) }
        let deepSeekKeyResult = saveSecretIfEdited(
            account: "deepSeekTTSKey", field: deepSeekKeyField) {
            s.saveDeepSeekTTSKey($0) }
        let results = [apiKeyResult, deepLKeyResult, deepSeekKeyResult]
        if results.contains(where: { $0 != .success }) {
            // 保存失败：不落明文、不回读钥匙串（避免再次弹窗），
            // 输入框保留用户刚输入的值，按失败类型如实提示
            let alert = NSAlert()
            alert.messageText = "API Key 保存失败"
            if results.contains(.readbackMismatchRollbackFailed) {
                alert.informativeText = "Keychain 回读验证失败且恢复原 Key 失败，原 Key 可能已被覆盖。请重新填写并保存。"
            } else if results.contains(.readFailed) {
                alert.informativeText = "无法读取 macOS Keychain 中原有 Key，已取消保存以免覆盖。请稍后重试。"
            } else if results.contains(.readbackMismatchRolledBack) {
                alert.informativeText = "Keychain 回读验证失败，新 Key 未保存，已恢复原有 Key。请稍后重试。"
            } else {
                alert.informativeText = "无法写入 macOS Keychain，新 Key 未保存，原有 Key 保持不变。请稍后重试。"
            }
            alert.runModal()
        }
        s.fixedTarget = targetPopup.indexOfSelectedItem == 0 ? "auto" : (targetPopup.indexOfSelectedItem == 1 ? "zh-CN" : "en")
        s.launchAtLogin = launchCheck.state == .on
        s.autoCheckForUpdates = autoUpdateCheck.state == .on
        s.showStatusBarName = statusBarNameCheck.state == .on
        NotificationCenter.default.post(name: Notification.Name("showStatusBarNameChanged"), object: nil)
        s.autoTranslateOnSelect = autoCheck.state == .on
        s.dragSelectEnabled = dragSelectCheck.state == .on
        s.doubleClickSelectEnabled = doubleClickSelectCheck.state == .on
        s.showPopButton = popButtonCheck.state == .on
        s.recordSelectionHistory = recordHistoryCheck.state == .on
        s.clipboardWatch = clipboardWatchCheck.state == .on
        s.autoSpeak = autoSpeakCheck.state == .on
        let zhIdx = chineseVoicePopup.indexOfSelectedItem
        if chineseVoiceIDs.indices.contains(zhIdx) { s.chineseVoiceID = chineseVoiceIDs[zhIdx] }
        let enIdx = englishVoicePopup.indexOfSelectedItem
        if englishVoiceIDs.indices.contains(enIdx) { s.englishVoiceID = englishVoiceIDs[enIdx] }
        s.speechEngine = (speechEngineRow?.isHidden == false
            && speechEnginePopup.indexOfSelectedItem == 1)
            ? "deepseek" : "system"
        s.deepSeekVoice = deepSeekVoicePopup.indexOfSelectedItem == 1 ? "tide" : "stella"
        s.showOriginal = showOriginalCheck.state == .on
        s.popupShowExplanation = popupExplainCheck.state == .on
        s.setEngineEnabled(googleCheck.state == .on, for: .googleFree)
        s.setEngineEnabled(deepLCheck.state == .on, for: .deepL)
        s.setEngineEnabled(aiCheck.state == .on, for: .openAI)
        UserDefaults.standard.set(clipboardCheck.state == .on, forKey: "clipboardFallback")
        updateFieldVisibility()
        applyLaunchAtLogin()
    }

    // MARK: 钥匙串惰性读取（下一批）

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField else { return }
        if field === apiKeyField { dirtySecrets.insert("apiKey") }
        if field === deepLKeyField { dirtySecrets.insert("deepLKey") }
        if field === deepSeekKeyField { dirtySecrets.insert("deepSeekTTSKey") }
    }

    private func updateSecretPlaceholders() {
        let s = TranslateSettings.shared
        func ph(_ configured: Bool) -> String {
            configured ? "已配置（留空保持不变，输入新值替换）"
                       : "未配置，输入 Key"
        }
        apiKeyField.placeholderString = ph(s.hasAPIKeyConfigured)
        deepLKeyField.placeholderString = ph(s.hasDeepLKeyConfigured)
        deepSeekKeyField.placeholderString = ph(
            s.isSecretConfigured(account: "deepSeekTTSKey",
                                 legacyKey: "deepSeekTTSKey"))
    }

    /// 只有用户输入过、或读回后改动过的字段才写钥匙串；
    /// 未读未改一律跳过，留空绝不清除已存 Key。
    private func saveSecretIfEdited(
        account: String, field: NSSecureTextField,
        save: (String) -> SecretMigration.SaveResult
    ) -> SecretMigration.SaveResult {
        let value = field.stringValue.trimmingCharacters(in: .whitespaces)
        let edited = SecretEditLogic.shouldSave(
            dirty: dirtySecrets.contains(account),
            loadedValue: loadedSecrets[account], currentValue: value)
        guard edited else { return .success }
        let result = save(value)
        if result == .success {
            dirtySecrets.remove(account)
            loadedSecrets[account] = value
            updateSecretPlaceholders()
        }
        return result
    }

    /// 用户明确点击才异步读钥匙串；被拒/取消静默降级，不重试弹窗。
    @objc private func revealSecrets() {
        revealSecretsBtn.isEnabled = false
        secretStatusLabel.stringValue = "正在读取钥匙串…"
        TranslateSettings.shared.loadSecretsForEditing { [weak self] values, failed in
            guard let self else { return }
            self.revealSecretsBtn.isEnabled = true
            if failed {
                self.secretStatusLabel.stringValue =
                    "钥匙串读取被拒绝或已取消，已静默降级：设置页可正常使用，留空保持原 Key 不变；需要时再点一次，或在弹窗里输入登录钥匙串密码并点「始终允许」。"
                return
            }
            self.loadedSecrets = values
            self.apiKeyField.stringValue = values["apiKey"] ?? ""
            self.deepLKeyField.stringValue = values["deepLKey"] ?? ""
            self.deepSeekKeyField.stringValue = values["deepSeekTTSKey"] ?? ""
            self.dirtySecrets.removeAll()
            self.secretStatusLabel.stringValue =
                "已读回保存的 Key，可直接编辑；改动后点保存生效，清空并保存则删除该 Key。"
            self.updateSecretPlaceholders()
            self.updateFieldVisibility()
        }
    }

    /// 开机自启：macOS 13+ SMAppService；未签名/临时签名可能注册失败，失败只忽略
    private func applyLaunchAtLogin() {
        if #available(macOS 13, *) {
            do {
                if TranslateSettings.shared.launchAtLogin {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                // 忽略：通常是临时签名导致无法注册，不影响主功能
            }
        }
    }
}

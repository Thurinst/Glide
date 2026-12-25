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
    private let launchCheck = NSButton(checkboxWithTitle: "开机自启", target: nil, action: nil)
    private let autoUpdateCheck = NSButton(checkboxWithTitle: "启动时自动检查更新", target: nil, action: nil)
    private let statusBarNameCheck = NSButton(checkboxWithTitle: "在状态栏显示名称（图标旁显示「无感翻译」）", target: nil, action: nil)
    private let autoCheck = NSButton(checkboxWithTitle: "划词翻译总开关（关掉则拖拽和双击选中都不翻译）", target: nil, action: nil)
    private let dragSelectCheck = NSButton(checkboxWithTitle: "拖拽划词选中时翻译（关掉则拖拽选中不翻译）", target: nil, action: nil)
    private let doubleClickSelectCheck = NSButton(checkboxWithTitle: "双击选中时翻译：双击/三击选词也出「译」图标（关掉则双击选中不翻译）", target: nil, action: nil)
    private let popButtonCheck = NSButton(checkboxWithTitle: "点击「译」图标才翻译：划词后只显示小「译」图标，点一下才翻译（关掉则划词自动弹翻译）", target: nil, action: nil)
    private let recordHistoryCheck = NSButton(checkboxWithTitle: "记录划词历史：每次划词翻译都保存到历史记录", target: nil, action: nil)
    private let clipboardWatchCheck = NSButton(checkboxWithTitle: "复制翻译：监听普通复制并自动翻译（默认关；开启后复制的文本会发送给当前翻译引擎）", target: nil, action: nil)
    private let autoSpeakCheck = NSButton(checkboxWithTitle: "翻译完成后自动朗读译文", target: nil, action: nil)
    // 朗读音色：中英文分开选，第一项「系统默认」（identifier=nil），其余与 popup 顺序一一对应
    private let chineseVoicePopup = NSPopUpButton()
    private let englishVoicePopup = NSPopUpButton()
    private var chineseVoiceIDs: [String?] = [nil]
    private var englishVoiceIDs: [String?] = [nil]
    // 朗读引擎：系统语音 / DeepSeek 官方 TTS（stella 女声 / tide 男声）
    private let speechEnginePopup = NSPopUpButton()
    private let deepSeekVoicePopup = NSPopUpButton()
    private let deepSeekKeyField = NSSecureTextField(string: "")
    private let showOriginalCheck = NSButton(checkboxWithTitle: "弹窗里同时显示原文", target: nil, action: nil)
    private let popupExplainCheck = NSButton(checkboxWithTitle: "弹窗里翻译+解释同时呈现（需配置 AI 引擎）", target: nil, action: nil)
    private let clipboardCheck = NSButton(checkboxWithTitle: "辅助功能读不到时，用 Cmd+C 兜底（推荐开）", target: nil, action: nil)

    // MARK: 翻译服务
    private let enginePopup = NSPopUpButton()
    private let googleCheck = NSButton(checkboxWithTitle: "Google 免费机翻（无需 Key）", target: nil, action: nil)
    private let deepLCheck = NSButton(checkboxWithTitle: "DeepL API", target: nil, action: nil)
    private let aiCheck = NSButton(checkboxWithTitle: "AI 大模型（OpenAI 兼容接口）", target: nil, action: nil)
    private let apiBaseField = NSTextField(string: "")
    private let apiKeyField = NSSecureTextField(string: "")
    private let modelField = NSTextField(string: "")
    private let deepLKeyField = NSSecureTextField(string: "")
    private let targetPopup = NSPopUpButton()

    // MARK: 快捷键
    private var hotkeyButtons: [HotkeyRecordButton] = []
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

    private func buildUI() {
        guard let content = window?.contentView else { return }

        // ---- 通用 ----
        for check in [launchCheck, autoUpdateCheck, statusBarNameCheck, autoCheck, dragSelectCheck, doubleClickSelectCheck, popButtonCheck, recordHistoryCheck, clipboardWatchCheck, autoSpeakCheck, showOriginalCheck, popupExplainCheck, clipboardCheck] {
            check.target = self
            check.action = #selector(saveAll)
        }
        // 拖拽/双击是总开关的子项，缩进一层表示从属关系
        func indented(_ view: NSView) -> NSView {
            let spacer = NSView()
            spacer.widthAnchor.constraint(equalToConstant: 18).isActive = true
            let r = NSStackView(views: [spacer, view])
            r.orientation = .horizontal
            r.spacing = 0
            r.alignment = .centerY
            return r
        }
        // 音色下拉：系统默认 + 系统已安装的中/英文语音（高品质在前）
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
        let chinesePreviewBtn = NSButton(title: "试听", target: self, action: #selector(previewChineseVoice))
        chinesePreviewBtn.bezelStyle = .rounded
        let englishPreviewBtn = NSButton(title: "试听", target: self, action: #selector(previewEnglishVoice))
        englishPreviewBtn.bezelStyle = .rounded
        speechEnginePopup.addItems(withTitles: ["系统语音（离线免费）", "DeepSeek 语音（联网收费）"])
        speechEnginePopup.target = self
        speechEnginePopup.action = #selector(saveAll)
        DesignSystem.flexibleWidth(speechEnginePopup, preferred: 300)
        deepSeekVoicePopup.addItems(withTitles: ["stella（女声）", "tide（男声）"])
        deepSeekVoicePopup.target = self
        deepSeekVoicePopup.action = #selector(saveAll)
        DesignSystem.flexibleWidth(deepSeekVoicePopup, preferred: 300)
        let deepSeekPreviewBtn = NSButton(title: "试听", target: self, action: #selector(previewDeepSeekVoice))
        deepSeekPreviewBtn.bezelStyle = .rounded
        DesignSystem.flexibleWidth(deepSeekKeyField, preferred: 300)
        func voiceRow(_ title: String, _ popup: NSPopUpButton, _ preview: NSView) -> NSView {
            let label = DesignSystem.wrappingLabel(
                title, font: .systemFont(ofSize: 13))
            popup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            preview.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let r = NSStackView(views: [label, popup, preview])
            r.orientation = .horizontal
            r.spacing = 8
            r.alignment = .centerY
            return r
        }
        speechEngineRow = voiceRow("朗读引擎：", speechEnginePopup, NSView())
        deepSeekVoiceRow = voiceRow("DeepSeek 音色：", deepSeekVoicePopup,
                                    deepSeekPreviewBtn)
        deepSeekHintLabel = hint("DeepSeek 语音为官方 TTS（stella 女声 / tide 男声，中英文共用），联网按字符收费，朗读文本会发送给 DeepSeek。Key 可留空：AI 接口本身是 DeepSeek 时自动复用 AI Key；单独填写则优先用这里的（存 Keychain）。无 Key 或请求失败时自动回退系统语音。")
        let generalTab = tabView(label: "通用", views: [
            sectionHeader("启动与行为"),
            launchCheck,
            autoUpdateCheck,
            statusBarNameCheck,
            sectionHeader("划词触发"),
            autoCheck,
            indented(dragSelectCheck),
            indented(doubleClickSelectCheck),
            popButtonCheck,
            clipboardWatchCheck,
            hint("「复制翻译」与「记忆采集」相互独立：复制翻译决定是否监听复制并发送翻译请求；记忆采集（记忆面板内）决定翻译行为是否写入本地记忆。关闭记忆采集不会停止翻译请求发送。敏感 App 排除名单内的 App 中复制不自动翻译；来源靠前台 App 近似判断，快速切窗可能误判。"),
            recordHistoryCheck,
            sectionHeader("显示与发音"),
            autoSpeakCheck,
            speechEngineRow!,
            voiceRow("中文朗读音色：", chineseVoicePopup, chinesePreviewBtn),
            voiceRow("英文朗读音色：", englishVoicePopup, englishPreviewBtn),
            hint("系统音色来自 macOS 已安装的系统语音；想要更多/更好听的音色，在 系统设置 → 辅助功能 → 朗读内容 里下载后回到这里选。选「系统默认」则跟随系统语音设置。"),
            deepSeekVoiceRow!,
            row("DeepSeek Key（添加后出现 DeepSeek 朗读）：", deepSeekKeyField),
            deepSeekHintLabel!,
            showOriginalCheck,
            popupExplainCheck,
            hint("解释与底部「继续提问」只在已配置 AI 引擎（填了 AI API Key）时出现；Google/DeepL 机翻不生成解释。弹窗里也可点「解释」临时开关。"),
            clipboardCheck,
            hint("划词翻译需要系统权限：系统设置 → 隐私与安全性 → 系统与应用保护覆盖，添加「无感翻译」并设为「始终允许」。"),
        ])

        // ---- 翻译服务 ----
        enginePopup.addItems(withTitles: TranslateEngine.allCases.map { $0.displayName })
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
        for f in [apiKeyField, deepLKeyField, deepSeekKeyField] { f.delegate = self }
        revealSecretsBtn.bezelStyle = .rounded
        revealSecretsBtn.target = self
        revealSecretsBtn.action = #selector(revealSecrets)
        secretStatusLabel.font = .systemFont(ofSize: 12)
        secretStatusLabel.textColor = .secondaryLabelColor
        secretStatusLabel.lineBreakMode = .byWordWrapping
        secretStatusLabel.maximumNumberOfLines = 0
        targetPopup.addItems(withTitles: ["自动（有中文→英文，否则→中文）", "固定译成中文", "固定译成英文"])
        targetPopup.target = self
        targetPopup.action = #selector(saveAll)
        let serviceTab = tabView(label: "翻译服务", views: [
            sectionHeader("主引擎"),
            row("主翻译引擎：", enginePopup),
            hint("主引擎的结果显示在悬浮窗最上方；其他已填 Key 的引擎会并行查询，结果对照显示在下方。"),
            sectionHeader("参与对照的引擎"),
            googleCheck,
            deepLCheck,
            row("DeepL Key：", deepLKeyField),
            hint("DeepL Free Key 以 :fx 结尾，自动走免费接口。"),
            aiCheck,
            row("AI 接口地址：", apiBaseField),
            hint("OpenAI: https://api.openai.com/v1  DeepSeek: https://api.deepseek.com/v1  通义: https://dashscope.aliyuncs.com/compatible-mode/v1"),
            row("AI API Key：", apiKeyField),
            row("AI 模型：", modelField),
            hint("如 gpt-4o-mini、deepseek-chat、qwen-plus。自动识别时不会中译中/英译英：原文与目标同语言会自动翻转方向；只有在主窗口明确把源和目标选成同一种语言时才走 AI 润色。"),
            sectionHeader("目标语言"),
            row("目标语言：", targetPopup),
            sectionHeader("已保存的 Key"),
            revealSecretsBtn,
            secretStatusLabel,
            hint("打开设置页不会读取钥匙串：Key 输入框留空表示保持原 Key 不变，输入新值才替换；点上方按钮才会向钥匙串请求读取。开发包为 adhoc 签名，新构建首次真正使用 Key 时 macOS 可能要求输入一次登录钥匙串密码并点「始终允许」，之后同一构建不再弹；拒绝也不会卡住设置页，只是该次读不到 Key。"),
        ])

        // ---- 快捷键 ----
        var hotkeyViews: [NSView] = [sectionHeader("全局快捷键"), hint("点一下按钮，再按你想要的组合键即可修改，立即生效。全局快捷键不需要辅助功能权限。")]
        for action in HotkeyAction.allCases {
            let button = HotkeyRecordButton()
            button.configure(action: action)
            hotkeyButtons.append(button)
            hotkeyViews.append(row(action.title + "：", button))
        }
        let hotkeyTab = tabView(label: "快捷键", views: hotkeyViews)

        // ---- 关于 ----
        // 图标 + 品牌名 + 版本号在一块：左图标，右名称/版本/作者
        let iconView = NSImageView(image: NSApp.applicationIconImage)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.widthAnchor.constraint(equalToConstant: 72).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 72).isActive = true
        let nameLabel = DesignSystem.truncatingLabel(
            "无感翻译 Wuglow", font: .systemFont(ofSize: 20, weight: .semibold))
        let shortVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "未知"
        let buildVersion = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        let versionText = (buildVersion.isEmpty || buildVersion == shortVersion)
            ? "版本 \(shortVersion)" : "版本 \(shortVersion)（\(buildVersion)）"
        _ = versionText
        // 版本号只读展示
        let versionLabel = VersionLabelView()
        let authorLabel = DesignSystem.truncatingLabel(
            "作者：Pudding", font: .systemFont(ofSize: 13),
            color: .secondaryLabelColor)
        let aboutTextStack = NSStackView(views: [nameLabel, versionLabel, authorLabel])
        aboutTextStack.orientation = .vertical
        aboutTextStack.alignment = .leading
        aboutTextStack.spacing = 4
        let aboutHeader = NSStackView(views: [iconView, aboutTextStack])
        aboutHeader.orientation = .horizontal
        aboutHeader.alignment = .centerY
        aboutHeader.spacing = 16
        let permBtn = NSButton(title: "检查辅助功能权限…", target: self, action: #selector(checkPermission))
        permBtn.bezelStyle = .rounded
        let updateBtn = NSButton(title: "检查更新…", target: self, action: #selector(checkForUpdates))
        updateBtn.bezelStyle = .rounded
        let aboutTab = tabView(label: "关于", views: [
            sectionHeader("关于"),
            aboutHeader,
            hint("菜单栏划词翻译：选中文字自动翻译，截图 OCR 离线识别，历史记录与生词本一键导出 Anki。"),
            permBtn,
            updateBtn,
        ])

        let tabView = NSTabView()
        tabView.addTabViewItem(generalTab)
        tabView.addTabViewItem(serviceTab)
        tabView.addTabViewItem(hotkeyTab) // 关于已合并到侧栏「关于」页，设置内不再重复
        tabView.translatesAutoresizingMaskIntoConstraints = false

        let saveBtn = NSButton(title: "保存 Key 与服务设置", target: self, action: #selector(saveAll))
        saveBtn.bezelStyle = .rounded
        saveBtn.keyEquivalent = "\r"
        let saveSpacer = NSView()
        saveSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let buttonRow = NSStackView(views: [saveSpacer, saveBtn])
        buttonRow.orientation = .horizontal
        buttonRow.translatesAutoresizingMaskIntoConstraints = false

        let pageTitle = DesignSystem.pageHeader("设置", badge: "已实现")
        let pageDesc = DesignSystem.pageDescription("开关与快捷键改完立即生效并自动保存；只有 Key、接口地址、模型等文本框需点右下按钮保存。")
        let root = NSStackView(views: [pageTitle, pageDesc, tabView, buttonRow])
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 12
        root.setCustomSpacing(4, after: pageTitle)
        root.setCustomSpacing(16, after: pageDesc)
        tabView.setContentHuggingPriority(.defaultLow, for: .vertical)
        root.translatesAutoresizingMaskIntoConstraints = false
        // 容器包裹：嵌入侧边栏换父视图后，根 stack 对旧 content 的边距约束会失效
        // 导致整页贴边（p2d 实测右边距 -1~-7px）。边距改钉在容器内部，
        // 换父视图只搬容器，左右 30pt 内边距始终保留。
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(root)
        content.addSubview(container)
        NSLayoutConstraint.activate([
            container.topAnchor.constraint(equalTo: content.topAnchor),
            container.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            container.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            root.topAnchor.constraint(equalTo: container.topAnchor, constant: 26),
            root.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 30),
            root.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -30),
            root.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -16),
            tabView.widthAnchor.constraint(equalTo: root.widthAnchor),
            pageDesc.widthAnchor.constraint(equalTo: root.widthAnchor),
            buttonRow.widthAnchor.constraint(equalTo: root.widthAnchor),
        ])
        rootView = container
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

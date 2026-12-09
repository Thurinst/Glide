import AppKit
import AVFoundation
import UniformTypeIdentifiers

/// 不拦截鼠标点击的标签：点击会透传给下层的输入框（用于输入区 / 输出区左上角的小标签和 placeholder）
private final class PassthroughLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// 主窗口：输入翻译工作台。
/// 左侧历史记录（搜索 / 收藏 / 删除 / 导出），右侧原文输入 + 源/目标语言切换 + 译文区 + 其他引擎对照。
/// 源语言与目标语言相同时自动走 AI 润色模式（需填 AI Key）。
final class MainWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSControlTextEditingDelegate, NSSearchFieldDelegate, NSTextViewDelegate {

    private let inputView = NSTextView()
    private let outputView = NSTextView()
    private let sourcePopup = NSPopUpButton()
    private let targetPopup = NSPopUpButton()
    private let translateButton = NSButton(title: "翻译", target: nil, action: nil)
    private let statusLabel = NSTextField(labelWithString: "")
    private let alternatesLabel = NSTextField(labelWithString: "")
    private let polishHintLabel = NSTextField(labelWithString: "")
    private let historyTable = NSTableView()
    private let searchField = NSSearchField()
    private let historyCountLabel = NSTextField(labelWithString: "")
    private let inputPlaceholderLabel = PassthroughLabel(labelWithString: "输入要翻译的文字…")
    private let outputPlaceholderLabel = PassthroughLabel(labelWithString: "输入译文，会自动翻回原文…")
    private var filtered: [HistoryRecord] = []
    private var task: Task<Void, Never>?
    private let synthesizer = AVSpeechSynthesizer()
    private var autoTranslateTimer: Timer?
    private var reverseTranslateTimer: Timer?
    private var suppressAutoTranslate = false
    private var suppressReverseAutoTranslate = false

    /// 历史记录时间格式，如 12-08 23:25
    private static let historyTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()

    convenience init() {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 640),
                           styleMask: [.titled, .closable, .miniaturizable, .resizable],
                           backing: .buffered, defer: false)
        win.title = "无感翻译"
        win.minSize = NSSize(width: 800, height: 520)
        win.center()
        self.init(window: win)
        buildUI()
        reloadHistory()
        updatePolishHint()
        updateInputPlaceholder()
        updateOutputPlaceholder()
    }

    deinit {
        autoTranslateTimer?.invalidate()
        reverseTranslateTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: UI

    private func buildUI() {
        guard let content = window?.contentView else { return }

        // ---- 左侧：历史记录 ----
        let historyTitleLabel = NSTextField(labelWithString: "历史记录")
        historyTitleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        historyTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        historyCountLabel.font = .systemFont(ofSize: 11)
        historyCountLabel.textColor = .secondaryLabelColor
        historyCountLabel.translatesAutoresizingMaskIntoConstraints = false
        let historyTitleRow = NSStackView(views: [historyTitleLabel, historyCountLabel])
        historyTitleRow.orientation = .horizontal
        historyTitleRow.alignment = .centerY
        historyTitleRow.distribution = .equalSpacing
        historyTitleRow.translatesAutoresizingMaskIntoConstraints = false

        searchField.placeholderString = "搜索历史记录…"
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false

        historyTable.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("HistoryColumn")))
        historyTable.headerView = nil
        historyTable.rowHeight = 56
        historyTable.intercellSpacing = NSSize(width: 0, height: 4)
        historyTable.delegate = self
        historyTable.dataSource = self
        historyTable.target = self
        historyTable.doubleAction = #selector(historyDoubleClicked)
        let tableScroll = NSScrollView()
        tableScroll.documentView = historyTable
        tableScroll.hasVerticalScroller = true
        tableScroll.borderType = .noBorder
        tableScroll.drawsBackground = false
        tableScroll.translatesAutoresizingMaskIntoConstraints = false

        // 按钮区改成两行，避免 7 个按钮挤在一行被裁切
        let favButton = NSButton(title: "★ 收藏", target: self, action: #selector(toggleFavoriteSelected))
        favButton.bezelStyle = .rounded
        favButton.controlSize = .small
        let delButton = NSButton(title: "删除", target: self, action: #selector(deleteSelected))
        delButton.bezelStyle = .rounded
        delButton.controlSize = .small
        let clearHistoryButton = NSButton(title: "清空", target: self, action: #selector(clearHistory))
        clearHistoryButton.bezelStyle = .rounded
        clearHistoryButton.controlSize = .small
        let historyButtonsRow1 = NSStackView(views: [favButton, delButton, clearHistoryButton])
        historyButtonsRow1.orientation = .horizontal
        historyButtonsRow1.distribution = .fillEqually
        historyButtonsRow1.spacing = 6
        historyButtonsRow1.translatesAutoresizingMaskIntoConstraints = false

        let exportPopup = NSPopUpButton()
        exportPopup.pullsDown = true
        exportPopup.addItem(withTitle: "导出")
        exportPopup.addItem(withTitle: "导出 CSV")
        exportPopup.addItem(withTitle: "导出 Anki")
        exportPopup.target = self
        exportPopup.action = #selector(exportMenuChosen(_:))
        exportPopup.controlSize = .small
        exportPopup.translatesAutoresizingMaskIntoConstraints = false
        let speakHistoryButton = NSButton(title: "朗读", target: self, action: #selector(speakSelectedHistory))
        speakHistoryButton.bezelStyle = .rounded
        speakHistoryButton.controlSize = .small
        let copyHistoryButton = NSButton(title: "复制", target: self, action: #selector(copySelectedHistory))
        copyHistoryButton.bezelStyle = .rounded
        copyHistoryButton.controlSize = .small
        let historyButtonsRow2 = NSStackView(views: [exportPopup, speakHistoryButton, copyHistoryButton])
        historyButtonsRow2.orientation = .horizontal
        historyButtonsRow2.distribution = .fillEqually
        historyButtonsRow2.spacing = 6
        historyButtonsRow2.translatesAutoresizingMaskIntoConstraints = false

        let historyButtons = NSStackView(views: [historyButtonsRow1, historyButtonsRow2])
        historyButtons.orientation = .vertical
        historyButtons.spacing = 6
        historyButtons.translatesAutoresizingMaskIntoConstraints = false

        let historyStack = NSStackView(views: [historyTitleRow, searchField, tableScroll, historyButtons])
        historyStack.orientation = .vertical
        historyStack.alignment = .leading
        historyStack.spacing = 8
        historyStack.translatesAutoresizingMaskIntoConstraints = false

        // ---- 右侧：翻译工作台 ----
        sourcePopup.addItems(withTitles: ["自动检测", "中文", "英文"])
        let savedSource = TranslateSettings.shared.fixedSource
        sourcePopup.selectItem(at: savedSource == "zh" ? 1 : (savedSource == "en" ? 2 : 0))
        sourcePopup.target = self
        sourcePopup.action = #selector(languageChanged)
        targetPopup.addItems(withTitles: ["中文", "英文"])
        targetPopup.selectItem(at: 0)
        targetPopup.target = self
        targetPopup.action = #selector(languageChanged)
        let swapButton = NSButton(title: "⇄", target: self, action: #selector(swapLanguages))
        swapButton.bezelStyle = .circular
        swapButton.toolTip = "互换源语言和目标语言"
        swapButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            swapButton.widthAnchor.constraint(equalToConstant: 28),
            swapButton.heightAnchor.constraint(equalToConstant: 28),
        ])

        let langRow = NSStackView(views: [sourcePopup, swapButton, targetPopup])
        langRow.orientation = .horizontal
        langRow.alignment = .centerY
        langRow.spacing = 8
        langRow.translatesAutoresizingMaskIntoConstraints = false

        // 输入区：圆角边框 + 左上角“原文”小标签 + placeholder
        inputView.font = .systemFont(ofSize: 14)
        inputView.isRichText = false
        inputView.allowsUndo = true
        inputView.delegate = self
        inputView.textContainerInset = NSSize(width: 8, height: 26)
        // 关键：NSTextView() 默认是 0 尺寸，必须配成可随滚动视图伸缩，否则文字画不出来、也点不进去
        inputView.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
        inputView.isVerticallyResizable = true
        inputView.isHorizontallyResizable = false
        inputView.autoresizingMask = [.width]
        inputView.textContainer?.widthTracksTextView = true
        inputView.minSize = NSSize(width: 0, height: 0)
        inputView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        inputView.drawsBackground = true
        inputView.backgroundColor = .controlBackgroundColor
        let inputScroll = NSScrollView()
        inputScroll.documentView = inputView
        inputScroll.hasVerticalScroller = true
        inputScroll.borderType = .noBorder
        inputScroll.backgroundColor = .controlBackgroundColor
        inputScroll.drawsBackground = true
        inputScroll.wantsLayer = true
        inputScroll.layer?.cornerRadius = 8
        inputScroll.layer?.borderWidth = 1
        inputScroll.layer?.borderColor = NSColor.separatorColor.cgColor
        inputScroll.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        inputScroll.layer?.masksToBounds = true
        inputScroll.translatesAutoresizingMaskIntoConstraints = false
        let inputCaption = PassthroughLabel(labelWithString: "原文")
        inputCaption.font = .systemFont(ofSize: 11)
        inputCaption.textColor = .secondaryLabelColor
        inputCaption.translatesAutoresizingMaskIntoConstraints = false
        inputScroll.addSubview(inputCaption)
        NSLayoutConstraint.activate([
            inputCaption.topAnchor.constraint(equalTo: inputScroll.topAnchor, constant: 8),
            inputCaption.leadingAnchor.constraint(equalTo: inputScroll.leadingAnchor, constant: 12),
        ])
        inputPlaceholderLabel.font = .systemFont(ofSize: 14)
        inputPlaceholderLabel.textColor = .placeholderTextColor
        inputPlaceholderLabel.translatesAutoresizingMaskIntoConstraints = false
        inputScroll.addSubview(inputPlaceholderLabel)
        NSLayoutConstraint.activate([
            inputPlaceholderLabel.topAnchor.constraint(equalTo: inputScroll.topAnchor, constant: 26),
            inputPlaceholderLabel.leadingAnchor.constraint(equalTo: inputScroll.leadingAnchor, constant: 13),
        ])

        // 输出区：圆角边框 + 左上角“译文”小标签；译文框也可以输入，会反向翻回原文
        outputView.font = .systemFont(ofSize: 14)
        outputView.isRichText = false
        outputView.isEditable = true
        outputView.isSelectable = true
        outputView.delegate = self
        outputView.textContainerInset = NSSize(width: 8, height: 26)
        // 关键：NSTextView() 默认是 0 尺寸，必须配成可随滚动视图伸缩，否则文字画不出来、也点不进去
        outputView.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
        outputView.isVerticallyResizable = true
        outputView.isHorizontallyResizable = false
        outputView.autoresizingMask = [.width]
        outputView.textContainer?.widthTracksTextView = true
        outputView.minSize = NSSize(width: 0, height: 0)
        outputView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        outputView.drawsBackground = true
        outputView.backgroundColor = .controlBackgroundColor
        let outputScroll = NSScrollView()
        outputScroll.documentView = outputView
        outputScroll.hasVerticalScroller = true
        outputScroll.borderType = .noBorder
        outputScroll.backgroundColor = .controlBackgroundColor
        outputScroll.drawsBackground = true
        outputScroll.wantsLayer = true
        outputScroll.layer?.cornerRadius = 8
        outputScroll.layer?.borderWidth = 1
        outputScroll.layer?.borderColor = NSColor.separatorColor.cgColor
        outputScroll.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        outputScroll.layer?.masksToBounds = true
        outputScroll.translatesAutoresizingMaskIntoConstraints = false
        let outputCaption = PassthroughLabel(labelWithString: "译文")
        outputCaption.font = .systemFont(ofSize: 11)
        outputCaption.textColor = .secondaryLabelColor
        outputCaption.translatesAutoresizingMaskIntoConstraints = false
        outputScroll.addSubview(outputCaption)
        NSLayoutConstraint.activate([
            outputCaption.topAnchor.constraint(equalTo: outputScroll.topAnchor, constant: 8),
            outputCaption.leadingAnchor.constraint(equalTo: outputScroll.leadingAnchor, constant: 12),
        ])
        outputPlaceholderLabel.font = .systemFont(ofSize: 14)
        outputPlaceholderLabel.textColor = .placeholderTextColor
        outputPlaceholderLabel.translatesAutoresizingMaskIntoConstraints = false
        outputScroll.addSubview(outputPlaceholderLabel)
        NSLayoutConstraint.activate([
            outputPlaceholderLabel.topAnchor.constraint(equalTo: outputScroll.topAnchor, constant: 26),
            outputPlaceholderLabel.leadingAnchor.constraint(equalTo: outputScroll.leadingAnchor, constant: 13),
        ])

        polishHintLabel.font = .systemFont(ofSize: 11)
        polishHintLabel.textColor = .controlAccentColor
        polishHintLabel.translatesAutoresizingMaskIntoConstraints = false

        alternatesLabel.font = .systemFont(ofSize: 12)
        alternatesLabel.textColor = .secondaryLabelColor
        alternatesLabel.lineBreakMode = .byWordWrapping
        alternatesLabel.usesSingleLineMode = false
        alternatesLabel.cell?.wraps = true
        alternatesLabel.translatesAutoresizingMaskIntoConstraints = false

        // 翻译主按钮：accent 底色 + 白字
        translateButton.bezelStyle = .rounded
        translateButton.controlSize = .large
        translateButton.bezelColor = .controlAccentColor
        translateButton.contentTintColor = .white
        translateButton.target = self
        translateButton.action = #selector(doTranslate)
        translateButton.keyEquivalent = "\r"
        let copyButton = NSButton(title: "复制译文", target: self, action: #selector(copyOutput))
        copyButton.bezelStyle = .rounded
        let speakSourceButton = NSButton(title: "朗读原文", target: self, action: #selector(speakSource))
        speakSourceButton.bezelStyle = .rounded
        let speakButton = NSButton(title: "朗读译文", target: self, action: #selector(speakOutput))
        speakButton.bezelStyle = .rounded
        let actionRow = NSStackView(views: [translateButton, copyButton, speakSourceButton, speakButton])
        actionRow.orientation = .horizontal
        actionRow.alignment = .centerY
        actionRow.spacing = 8
        actionRow.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .tertiaryLabelColor
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        let mainStack = NSStackView(views: [langRow, polishHintLabel, inputScroll, outputScroll, alternatesLabel, actionRow, statusLabel])
        mainStack.orientation = .vertical
        mainStack.alignment = .leading
        mainStack.spacing = 8
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        mainStack.setCustomSpacing(2, after: langRow)
        mainStack.setCustomSpacing(4, after: inputScroll)
        mainStack.setCustomSpacing(4, after: outputScroll)

        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false

        let root = NSStackView(views: [historyStack, divider, mainStack])
        root.orientation = .horizontal
        root.spacing = 12
        root.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            root.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
            historyStack.widthAnchor.constraint(equalToConstant: 320),
            historyStack.topAnchor.constraint(equalTo: root.topAnchor),
            historyStack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),
            divider.heightAnchor.constraint(equalTo: root.heightAnchor),
            mainStack.topAnchor.constraint(equalTo: root.topAnchor),
            mainStack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            inputScroll.heightAnchor.constraint(equalToConstant: 150),
            outputScroll.heightAnchor.constraint(equalToConstant: 150),
        ])

        // 历史记录变化（划词新增 / 清空 / 收藏 / 删除）后实时刷新列表
        NotificationCenter.default.addObserver(self, selector: #selector(historyStoreDidChange), name: HistoryStore.didChangeNotification, object: nil)
    }

    // MARK: 语言

    private func selectedSource() -> String {
        switch sourcePopup.indexOfSelectedItem {
        case 1: return "zh"
        case 2: return "en"
        default: return "auto"
        }
    }

    private func selectedTarget() -> String {
        targetPopup.indexOfSelectedItem == 1 ? "en" : "zh"
    }

    @objc private func languageChanged() {
        TranslateSettings.shared.fixedSource = selectedSource()
        updatePolishHint()
    }

    private func updatePolishHint() {
        let src = selectedSource()
        let dst = selectedTarget()
        let isPolish = src != "auto" && src == dst
        polishHintLabel.stringValue = isPolish ? "润色模式：源语言与目标语言相同，将使用 AI 大模型润色 / 纠错（需在设置里填 AI Key）" : ""
        translateButton.title = isPolish ? "润色" : "翻译"
    }

    @objc private func swapLanguages() {
        let oldSource = sourcePopup.indexOfSelectedItem   // 0 自动，1 中文，2 英文
        let oldTarget = targetPopup.indexOfSelectedItem   // 0 中文，1 英文
        let newTarget = oldSource == 0 ? (oldTarget == 0 ? 1 : 0) : (oldSource == 1 ? 0 : 1)
        let newSource = oldTarget == 0 ? 1 : 2
        sourcePopup.selectItem(at: newSource)
        targetPopup.selectItem(at: newTarget)
        updatePolishHint()
    }

    // MARK: 翻译

    @objc private func doTranslate() {
        let text = inputView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let source = selectedSource()
        let target = selectedTarget()
        let resolvedSource = source == "auto" ? TranslationService.shared.detectLanguage(of: text) : source
        let isPolish = resolvedSource == target

        translateButton.isEnabled = false
        statusLabel.stringValue = isPolish ? "正在润色…" : "正在翻译…"
        alternatesLabel.stringValue = ""
        task?.cancel()
        task = Task { [weak self] in
            guard let self = self else { return }
            let results: [(engine: TranslateEngine, result: Result<String, Error>)]
            if isPolish {
                do {
                    let polished = try await TranslationService.shared.polish(text)
                    results = [(.openAI, .success(polished))]
                } catch {
                    results = [(.openAI, .failure(error))]
                }
            } else {
                results = await TranslationService.shared.translateAllEngines(text, source: source, target: target)
            }
            if Task.isCancelled { return }
            await MainActor.run {
                self.translateButton.isEnabled = true
                let primary = TranslationService.pickPrimary(from: results, preferred: TranslateSettings.shared.engine)
                guard let primary = primary else {
                    self.statusLabel.stringValue = "没有可用的翻译引擎"
                    return
                }
                switch primary.result {
                case .success(let translated):
                    self.setOutputTextProgrammatically(translated)
                    self.statusLabel.stringValue = isPolish ? "润色完成（AI 大模型）" : "翻译完成（\(primary.engine.displayName)）"
                    HistoryStore.shared.add(source: text, translation: translated, engine: isPolish ? "AI 润色" : primary.engine.displayName, sourceLang: resolvedSource, targetLang: target)
                    self.reloadHistory()
                    let alternates = results.filter { $0.engine != primary.engine }.compactMap { item -> String? in
                        if case .success(let value) = item.result { return "\(item.engine.displayName)：\(value)" }
                        return nil
                    }
                    self.alternatesLabel.stringValue = alternates.joined(separator: "\n")
                    if TranslateSettings.shared.autoSpeak { self.speakOutput() }
                case .failure(let error):
                    self.setOutputTextProgrammatically("")
                    self.statusLabel.stringValue = "翻译失败：\(error.localizedDescription)"
                }
            }
        }
    }

    /// 反向翻译：用户在译文框里输入文字，翻回原文框（源语言方向）
    @objc private func doReverseTranslate() {
        let text = outputView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        // 译文框的语言就是目标语言；翻回的方向是源语言；源语言是“自动检测”时按译文实测语言取反
        let source = selectedTarget()
        let detected = TranslationService.shared.detectLanguage(of: text)
        let target: String
        if selectedSource() == "auto" {
            target = detected == "zh" ? "en" : "zh"
        } else {
            target = selectedSource()
        }
        guard source != target else { return }

        statusLabel.stringValue = "正在反向翻译…"
        task?.cancel()
        task = Task { [weak self] in
            guard let self = self else { return }
            let results = await TranslationService.shared.translateAllEngines(text, source: source, target: target)
            if Task.isCancelled { return }
            await MainActor.run {
                let primary = TranslationService.pickPrimary(from: results, preferred: TranslateSettings.shared.engine)
                guard let primary = primary else {
                    self.statusLabel.stringValue = "没有可用的翻译引擎"
                    return
                }
                switch primary.result {
                case .success(let translated):
                    self.setInputTextProgrammatically(translated)
                    self.statusLabel.stringValue = "反向翻译完成（\(primary.engine.displayName)）"
                case .failure(let error):
                    self.statusLabel.stringValue = "反向翻译失败：\(error.localizedDescription)"
                }
            }
        }
    }

    @objc private func copyOutput() {
        guard !outputView.string.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(outputView.string, forType: .string)
        statusLabel.stringValue = "已复制译文"
    }

    @objc private func speakOutput() {
        guard !outputView.string.isEmpty else { return }
        synthesizer.stopSpeaking(at: .immediate)
        let utter = AVSpeechUtterance(string: outputView.string)
        utter.voice = AVSpeechSynthesisVoice(language: selectedTarget() == "en" ? "en-US" : "zh-CN")
        utter.rate = 0.5
        synthesizer.speak(utter)
    }

    /// 朗读原文输入框里的文字；源语言是自动检测时按内容是否含中文判断发音
    @objc private func speakSource() {
        guard !inputView.string.isEmpty else { return }
        synthesizer.stopSpeaking(at: .immediate)
        let utter = AVSpeechUtterance(string: inputView.string)
        let lang: String
        switch selectedSource() {
        case "en": lang = "en-US"
        case "zh": lang = "zh-CN"
        default:
            let hasChinese = inputView.string.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
            lang = hasChinese ? "zh-CN" : "en-US"
        }
        utter.voice = AVSpeechSynthesisVoice(language: lang)
        utter.rate = 0.5
        synthesizer.speak(utter)
    }

    /// 供 AppDelegate 调用：从外部打开主窗口并填入待翻译文本
    func openWithText(_ text: String) {
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        setInputTextProgrammatically(text)
        doTranslate()
    }

    // MARK: 输入框 placeholder 与自动翻译

    /// 输入框为空时显示 placeholder，有文字时隐藏
    private func updateInputPlaceholder() {
        inputPlaceholderLabel.isHidden = !inputView.string.isEmpty
    }

    /// 译文框为空时显示 placeholder，有文字时隐藏
    private func updateOutputPlaceholder() {
        outputPlaceholderLabel.isHidden = !outputView.string.isEmpty
    }

    /// 程序设置输入框文字（点历史记录 / 外部打开 / 反向翻译结果）时走这里：不触发正向自动翻译
    private func setInputTextProgrammatically(_ text: String) {
        suppressAutoTranslate = true
        inputView.string = text
        suppressAutoTranslate = false
        autoTranslateTimer?.invalidate()
        autoTranslateTimer = nil
        updateInputPlaceholder()
        inputView.scrollToBeginningOfDocument(nil)
        inputView.needsDisplay = true
    }

    /// 程序设置译文框文字（正向翻译结果 / 点历史记录）时走这里：不触发反向自动翻译
    private func setOutputTextProgrammatically(_ text: String) {
        suppressReverseAutoTranslate = true
        outputView.string = text
        suppressReverseAutoTranslate = false
        reverseTranslateTimer?.invalidate()
        reverseTranslateTimer = nil
        updateOutputPlaceholder()
        outputView.scrollToBeginningOfDocument(nil)
        outputView.needsDisplay = true
    }

    /// 用户停下输入 0.8 秒后自动翻译
    private func scheduleAutoTranslate() {
        autoTranslateTimer?.invalidate()
        autoTranslateTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: false) { [weak self] _ in
            self?.doTranslate()
        }
    }

    /// 用户在译文框停下输入 0.8 秒后反向翻译回原文框
    private func scheduleReverseAutoTranslate() {
        reverseTranslateTimer?.invalidate()
        reverseTranslateTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: false) { [weak self] _ in
            self?.doReverseTranslate()
        }
    }

    /// NSTextViewDelegate：区分两个框的真实键盘输入，程序设置文字时不触发自动翻译
    func textDidChange(_ notification: Notification) {
        guard let textView = notification.object as? NSTextView else { return }
        if textView === inputView {
            updateInputPlaceholder()
            guard !suppressAutoTranslate else { return }
            scheduleAutoTranslate()
        } else if textView === outputView {
            updateOutputPlaceholder()
            guard !suppressReverseAutoTranslate else { return }
            scheduleReverseAutoTranslate()
        }
    }

    // MARK: 历史记录

    func reloadHistory() {
        filtered = HistoryStore.shared.search(searchField.stringValue)
        historyTable.reloadData()
        historyCountLabel.stringValue = filtered.isEmpty ? "" : "共 \(filtered.count) 条"
    }

    /// HistoryStore 变化（划词新增 / 清空 / 收藏 / 删除）时实时刷新列表
    @objc private func historyStoreDidChange() {
        if Thread.isMainThread {
            reloadHistory()
        } else {
            DispatchQueue.main.async { [weak self] in self?.reloadHistory() }
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { filtered.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cellID = NSUserInterfaceItemIdentifier("HistoryCell")
        var cell = tableView.makeView(withIdentifier: cellID, owner: self) as? NSTableCellView
        if cell == nil {
            cell = NSTableCellView()
            cell?.identifier = cellID
            let tf = NSTextField(labelWithString: "")
            tf.font = .systemFont(ofSize: 14, weight: .semibold)
            tf.lineBreakMode = .byTruncatingTail
            tf.translatesAutoresizingMaskIntoConstraints = false
            let sub = NSTextField(labelWithString: "")
            sub.font = .systemFont(ofSize: 11)
            sub.textColor = .secondaryLabelColor
            sub.lineBreakMode = .byTruncatingTail
            sub.translatesAutoresizingMaskIntoConstraints = false
            sub.identifier = NSUserInterfaceItemIdentifier("HistorySubtitle")
            cell?.addSubview(tf)
            cell?.addSubview(sub)
            cell?.textField = tf
            NSLayoutConstraint.activate([
                tf.leadingAnchor.constraint(equalTo: cell!.leadingAnchor, constant: 4),
                tf.trailingAnchor.constraint(equalTo: cell!.trailingAnchor, constant: -4),
                tf.topAnchor.constraint(equalTo: cell!.topAnchor, constant: 8),
                sub.leadingAnchor.constraint(equalTo: cell!.leadingAnchor, constant: 4),
                sub.trailingAnchor.constraint(equalTo: cell!.trailingAnchor, constant: -4),
                sub.topAnchor.constraint(equalTo: tf.bottomAnchor, constant: 4),
                sub.bottomAnchor.constraint(lessThanOrEqualTo: cell!.bottomAnchor, constant: -8),
            ])
        }
        let record = filtered[row]
        cell?.textField?.stringValue = (record.favorite ? "★ " : "") + record.source.replacingOccurrences(of: "\n", with: " ")
        let preview = record.translation.replacingOccurrences(of: "\n", with: " ")
        var parts: [String] = [preview]
        if !record.languageLabel.isEmpty { parts.append(record.languageLabel) }
        parts.append(record.engine)
        parts.append(Self.historyTimeFormatter.string(from: record.date))
        if let sub = cell?.subviews.first(where: { $0.identifier?.rawValue == "HistorySubtitle" }) as? NSTextField {
            sub.stringValue = parts.joined(separator: " · ")
        }
        cell?.toolTip = record.source
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = historyTable.selectedRow
        guard row >= 0, row < filtered.count else { return }
        loadRecordIntoWorkbench(filtered[row])
    }

    /// 双击历史记录也载入工作台（单击选中没触发时兜底）
    @objc private func historyDoubleClicked() {
        let row = historyTable.clickedRow
        guard row >= 0, row < filtered.count else { return }
        loadRecordIntoWorkbench(filtered[row])
    }

    /// 把一条历史记录载入右侧工作台：原文、译文、语言、状态都同步；保证在主线程执行
    private func loadRecordIntoWorkbench(_ record: HistoryRecord) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.loadRecordIntoWorkbench(record) }
            return
        }
        setInputTextProgrammatically(record.source)
        setOutputTextProgrammatically(record.translation)
        alternatesLabel.stringValue = ""
        if record.sourceLang == "zh" {
            sourcePopup.selectItem(at: 1)
        } else if record.sourceLang == "en" {
            sourcePopup.selectItem(at: 2)
        } else {
            sourcePopup.selectItem(at: 0)
        }
        if record.targetLang == "en" {
            targetPopup.selectItem(at: 1)
        } else if record.targetLang == "zh" {
            targetPopup.selectItem(at: 0)
        }
        TranslateSettings.shared.fixedSource = selectedSource()
        updatePolishHint()
        if record.languageLabel.isEmpty {
            statusLabel.stringValue = "来自历史记录（\(record.engine)）"
        } else {
            statusLabel.stringValue = "来自历史记录（\(record.languageLabel)，\(record.engine)）"
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        reloadHistory()
    }

    @objc private func toggleFavoriteSelected() {
        let row = historyTable.selectedRow
        guard row >= 0, row < filtered.count else { return }
        HistoryStore.shared.toggleFavorite(id: filtered[row].id)
        reloadHistory()
    }

    @objc private func deleteSelected() {
        let row = historyTable.selectedRow
        guard row >= 0, row < filtered.count else { return }
        HistoryStore.shared.delete(id: filtered[row].id)
        reloadHistory()
    }

    /// 清空全部历史记录（收藏的生词保留）；先弹确认框，点“清空”才执行
    @objc private func clearHistory() {
        guard !HistoryStore.shared.records.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = "清空历史记录？"
        alert.informativeText = "将删除全部历史记录，此操作不可恢复。收藏的生词会保留。"
        alert.addButton(withTitle: "清空")
        alert.addButton(withTitle: "取消")
        alert.alertStyle = .warning
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        HistoryStore.shared.clearKeepingFavorites()
        reloadHistory()
        statusLabel.stringValue = "已清空历史记录（收藏的生词已保留）"
    }

    /// 导出弹出菜单（pull-down）：第 0 项是标题“导出”，1 是 CSV，2 是 Anki
    @objc private func exportMenuChosen(_ sender: NSPopUpButton) {
        switch sender.indexOfSelectedItem {
        case 1: exportCSV()
        case 2: exportAnki()
        default: break
        }
    }

    /// 朗读当前选中的历史记录的译文；没有选中时什么都不做
    @objc private func speakSelectedHistory() {
        let row = historyTable.selectedRow
        guard row >= 0, row < filtered.count else { return }
        let record = filtered[row]
        guard !record.translation.isEmpty else { return }
        synthesizer.stopSpeaking(at: .immediate)
        let utter = AVSpeechUtterance(string: record.translation)
        let lang: String
        if record.targetLang == "en" {
            lang = "en-US"
        } else if record.targetLang == "zh" {
            lang = "zh-CN"
        } else {
            // 旧记录没有语言字段：按译文是否含中文判断
            let hasChinese = record.translation.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
            lang = hasChinese ? "zh-CN" : "en-US"
        }
        utter.voice = AVSpeechSynthesisVoice(language: lang)
        utter.rate = 0.5
        synthesizer.speak(utter)
    }

    /// 复制当前选中的历史记录的译文；没有选中时什么都不做
    @objc private func copySelectedHistory() {
        let row = historyTable.selectedRow
        guard row >= 0, row < filtered.count else { return }
        let record = filtered[row]
        guard !record.translation.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(record.translation, forType: .string)
        statusLabel.stringValue = "已复制译文"
    }

    // MARK: 导出

    private func exportText(_ text: String, suggestedName: String, fileType: UTType) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedName
        panel.allowedContentTypes = [fileType]
        panel.beginSheetModal(for: window!) { response in
            guard response == .OK, let url = panel.url else { return }
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    @objc private func exportCSV() {
        exportText(HistoryStore.shared.exportCSV(), suggestedName: "无感翻译-历史记录.csv", fileType: .commaSeparatedText)
    }

    @objc private func exportAnki() {
        exportText(HistoryStore.shared.exportAnki(), suggestedName: "无感翻译-生词本.txt", fileType: .plainText)
    }
}

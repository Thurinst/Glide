import AppKit
import AVFoundation
import UniformTypeIdentifiers

/// 不拦截鼠标点击的标签：点击会透传给下层的输入框（用于输入区 / 输出区左上角的小标签和 placeholder）
private final class PassthroughLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// 主窗口：输入翻译工作台。按 DesignSystem 重做（Apple 原生 + Things 3 / Linear 的克制精致风格）。
/// 左侧历史记录（搜索 / 收藏 / 删除 / 导出），右侧原文输入 + 源/目标语言切换 + 译文区 + 其他引擎对照。
/// 源语言与目标语言相同时自动走 AI 润色模式（需填 AI Key）。
/// 视觉原则：文字是主角，不用圆角卡片；全窗口只有一个主操作（翻译按钮），其余都是安静的次要操作；
/// 侧边栏用浅色底分区，工作台是编辑器风格（文字直接落在窗口底色上，标签在上、细分隔线分区）。
/// 历史栏拖动分隔条：左右拖动调整历史/翻译面板宽度
private final class SplitterView: NSView {
    var onDrag: ((CGFloat) -> Void)?
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override func mouseDragged(with event: NSEvent) { onDrag?(event.deltaX) }
    override func mouseUp(with event: NSEvent) {
        UserDefaults.standard.set(Double(frame.origin.x), forKey: "historyPanelWidth")
    }
}
final class MainWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSControlTextEditingDelegate, NSSearchFieldDelegate, NSTextViewDelegate {

    private let inputView = NSTextView()
    private let outputView = NSTextView()
    private let sourcePopup = NSPopUpButton()
    private let targetPopup = NSPopUpButton()
    private let statusLabel = DesignSystem.statusLabel()
    private let alternatesLabel = NSTextField(labelWithString: "")
    private let alternatesTitleLabel = DesignSystem.sectionLabel("其他引擎")
    private let polishHintLabel = NSTextField(labelWithString: "")
    private let historyTable = NSTableView()
    private let searchField = NSSearchField()
    private let historyCountLabel = NSTextField(labelWithString: "")
    private let inputPlaceholderLabel = PassthroughLabel(labelWithString: "输入要翻译的文字…")
    private let outputPlaceholderLabel = PassthroughLabel(labelWithString: "输入译文，会自动翻回原文…")
    /// 主操作按钮（全窗口唯一的主操作），buildUI 里用 DesignSystem.primaryButton 生成
    private var translateButton: NSButton!
    private lazy var historyWidthConstraint: NSLayoutConstraint = {
        let saved = UserDefaults.standard.double(forKey: "historyPanelWidth")
        let w = saved >= 200 && saved <= 440 ? saved : 300 // 默认历史更宽，译文不留大片空白
        return NSLayoutConstraint(item: NSView(), attribute: .width, relatedBy: .equal, toItem: nil, attribute: .notAnAttribute, multiplier: 1, constant: w)
    }()
    /// 次要操作按钮（提为属性，供禁用态管理）
    private var copyButton: NSButton!
    private var speakSourceButton: NSButton!
    private var speakButton: NSButton!
    private var teachButton: NSButton!
    /// 历史记录底部工具栏图标按钮（提为属性，供禁用态管理）
    private var historyFavButton: NSButton!
    private var historySpeakButton: NSButton!
    private var historyCopyButton: NSButton!
    private var historyDeleteButton: GuardedDeleteButton!
    private var historyExportButton: NSButton!
    private var historyClearButton: GuardedDeleteButton!
    /// 加载指示：翻译进行中才显示，平时隐藏
    private let translateSpinner = NSProgressIndicator()
    /// 历史空状态占位（图标 + 标题 + 副标题），覆盖在列表区中央，无记录时显示
    private let historyEmptyIcon = NSImageView()
    private let historyEmptyTitleLabel = NSTextField(labelWithString: "")
    private let historyEmptySubtitleLabel = NSTextField(labelWithString: "")
    private let historyEmptyView = NSStackView()
    private var filtered: [HistoryRecord] = []
    private var task: Task<Void, Never>?
    private var autoTranslateTimer: Timer?
    private var reverseTranslateTimer: Timer?
    /// 自动翻译记录延迟确认：继续输入即取消，中间态不入账（口径修复）
    private var pendingAutoRecordTimers: [String: Timer] = [:]
    private var suppressAutoTranslate = false
    private var suppressReverseAutoTranslate = false
    /// 翻译进行中标志：updateActionButtonStates 靠它决定翻译按钮是否可用
    private var isTranslating = false
    private var statisticsWC: StatisticsWindowController?
    private var memoryWC: MemoryPanelWindowController?
    private var settingsWC: SettingsWindowController?
    // 侧边栏壳（UI 重构）：导航 + 页面容器，翻译页为原历史+工作台
    private var currentPage: SidebarPage = .translate
    private var pageContainer = NSView()
    private var translatePage = NSView()
    private var navButtons: [SidebarPage: NSButton] = [:]
    private var navLabels: [NSTextField] = []
    private var navSidebarWidth: NSLayoutConstraint?
    private var embeddedPages: [SidebarPage: NSView] = [:]

    /// 历史记录时间格式，如 12-08 23:25
    private static let historyTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()

    convenience init() {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 724),
                           styleMask: [.titled, .closable, .miniaturizable, .resizable],
                           backing: .buffered, defer: false)
        win.title = "无感翻译"
        win.minSize = NSSize(width: 760, height: 520)
        win.center()
        self.init(window: win)
        buildUI()
        reloadHistory()
        updatePolishHint()
        updateInputPlaceholder()
        updateOutputPlaceholder()
        updateActionButtonStates()
    }

    deinit {
        task?.cancel()
        autoTranslateTimer?.invalidate()
        reverseTranslateTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: UI

    private func buildUI() {
        guard let content = window?.contentView else { return }

        // ---- 左侧：历史记录（侧边栏，全高，浅色底，与主区分区，不用卡片）----
        let sidebarView = DesignSystem.DynamicColorView()
        sidebarView.wantsLayer = true
        sidebarView.dynamicBackground = DesignSystem.sidebarBackground
        sidebarView.translatesAutoresizingMaskIntoConstraints = false

        let historyTitleLabel = DesignSystem.sidebarTitle("历史记录")
        historyCountLabel.font = DesignSystem.statusFont
        historyCountLabel.textColor = DesignSystem.secondaryText
        historyCountLabel.lineBreakMode = .byTruncatingTail
        historyCountLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        historyCountLabel.translatesAutoresizingMaskIntoConstraints = false
        let historyTitleRow = NSStackView(views: [historyTitleLabel, historyCountLabel])
        historyTitleRow.orientation = .horizontal
        historyTitleRow.alignment = .centerY
        historyTitleRow.distribution = .equalSpacing
        historyTitleRow.translatesAutoresizingMaskIntoConstraints = false

        searchField.placeholderString = "搜索历史记录…"
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false

        let historyColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("HistoryColumn"))
        historyColumn.width = 160; historyColumn.minWidth = 80; historyColumn.maxWidth = 10000
        historyTable.addTableColumn(historyColumn)
        DesignSystem.configureTable(historyTable)
        historyTable.headerView = nil
        historyTable.rowHeight = DesignSystem.historyRowHeight
        historyTable.intercellSpacing = NSSize(width: 0, height: 4)
        historyTable.selectionHighlightStyle = .sourceList
        historyTable.style = .sourceList
        historyTable.backgroundColor = .clear
        historyTable.delegate = self
        historyTable.dataSource = self
        historyTable.target = self
        historyTable.doubleAction = #selector(historyDoubleClicked)
        let tableScroll = NSScrollView()
        tableScroll.documentView = historyTable
        DesignSystem.configureScrollView(tableScroll, bottomInset: 20)
        tableScroll.borderType = .noBorder
        tableScroll.drawsBackground = false
        tableScroll.translatesAutoresizingMaskIntoConstraints = false

        // 历史空状态：图标 + 标题 + 副标题，居中覆盖在列表区；有记录时隐藏
        historyEmptyIcon.image = NSImage(systemSymbolName: "clock", accessibilityDescription: "暂无记录")
        historyEmptyIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 28, weight: .regular)
        historyEmptyIcon.contentTintColor = DesignSystem.tertiaryText
        historyEmptyIcon.translatesAutoresizingMaskIntoConstraints = false
        historyEmptyTitleLabel.font = DesignSystem.emptyTitleFont
        historyEmptyTitleLabel.textColor = DesignSystem.text
        historyEmptyTitleLabel.alignment = .center
        historyEmptyTitleLabel.lineBreakMode = .byWordWrapping
        historyEmptyTitleLabel.usesSingleLineMode = false
        historyEmptyTitleLabel.cell?.wraps = true
        historyEmptyTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        historyEmptyTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        historyEmptySubtitleLabel.font = DesignSystem.emptySubtitleFont
        historyEmptySubtitleLabel.textColor = DesignSystem.secondaryText
        historyEmptySubtitleLabel.alignment = .center
        historyEmptySubtitleLabel.lineBreakMode = .byWordWrapping
        historyEmptySubtitleLabel.usesSingleLineMode = false
        historyEmptySubtitleLabel.cell?.wraps = true
        historyEmptySubtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        historyEmptySubtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        historyEmptyView.orientation = .vertical
        historyEmptyView.alignment = .centerX
        historyEmptyView.spacing = DesignSystem.space4
        historyEmptyView.translatesAutoresizingMaskIntoConstraints = false
        historyEmptyView.isHidden = true
        historyEmptyView.addArrangedSubview(historyEmptyIcon)
        historyEmptyView.addArrangedSubview(historyEmptyTitleLabel)
        historyEmptyView.addArrangedSubview(historyEmptySubtitleLabel)
        historyEmptyView.setCustomSpacing(DesignSystem.space8, after: historyEmptyIcon)

        // 历史底部工具栏：一排图文按钮（图标在上、文字在下，Finder / Mail 工具栏的做法），
        // 只靠图标认不出来，文字标签让每个操作一眼能认；tooltip 保留；
        // 无选中 / 无记录时对应按钮禁用（系统自动把图标和文字一起灰化）
        historyFavButton = DesignSystem.labeledIconButton(symbol: "star", title: "收藏", tooltip: "收藏", target: self, action: #selector(toggleFavoriteSelected))
        historySpeakButton = DesignSystem.labeledIconButton(symbol: "speaker.wave.2", title: "朗读", tooltip: "朗读", target: self, action: #selector(speakSelectedHistory))
        historyCopyButton = DesignSystem.labeledIconButton(symbol: "doc.on.doc", title: "复制", tooltip: "复制", target: self, action: #selector(copySelectedHistory))
        historyDeleteButton = GuardedDeleteButton(title: "删除", symbol: "trash", compact: true)
        historyDeleteButton.onConfirm = { [weak self] in self?.deleteSelected() }
        historyDeleteButton.onStateHint = { [weak self] hint in
            self?.setStatus(hint, isError: true)
        }
        historyExportButton = DesignSystem.labeledIconButton(symbol: "square.and.arrow.up", title: "导出", tooltip: "导出", target: self, action: #selector(showExportMenu(_:)))
        historyClearButton = GuardedDeleteButton(title: "清空", symbol: "xmark.circle", compact: true)
        historyClearButton.onConfirm = { [weak self] in self?.clearHistory() }
        historyClearButton.onStateHint = { [weak self] hint in
            self?.setStatus(hint, isError: true)
        }
        // 两行三列：单行六个按钮在 202pt 历史列里每个仅约 30pt、间距 2pt，
        // 图标与文字挤成一团；两行后每钮约 60pt，间距与底部留白都舒展。
        let historyToolbarRow1 = NSStackView(views: [historyFavButton, historySpeakButton, historyCopyButton])
        let historyToolbarRow2 = NSStackView(views: [historyDeleteButton, historyExportButton, historyClearButton])
        for row in [historyToolbarRow1, historyToolbarRow2] {
            row.orientation = .horizontal
            row.alignment = .centerY
            row.distribution = .fillEqually
            row.spacing = DesignSystem.space12
            row.translatesAutoresizingMaskIntoConstraints = false
        }
        let historyToolbar = NSStackView(views: [historyToolbarRow1, historyToolbarRow2])
        historyToolbar.orientation = .vertical
        historyToolbar.alignment = .leading
        historyToolbar.spacing = DesignSystem.space8
        historyToolbar.translatesAutoresizingMaskIntoConstraints = false

        let historyStack = NSStackView(views: [historyTitleRow, searchField, tableScroll, historyToolbar])
        historyStack.orientation = .vertical
        historyStack.alignment = .leading
        historyStack.spacing = DesignSystem.space8
        historyStack.translatesAutoresizingMaskIntoConstraints = false
        historyStack.setCustomSpacing(DesignSystem.space12, after: historyTitleRow)
        historyStack.setCustomSpacing(DesignSystem.space16, after: tableScroll)
        sidebarView.addSubview(historyStack)
        sidebarView.addSubview(historyEmptyView)
        NSLayoutConstraint.activate([
            historyStack.topAnchor.constraint(equalTo: sidebarView.topAnchor, constant: 14),
            historyStack.leadingAnchor.constraint(equalTo: sidebarView.leadingAnchor, constant: 14),
            historyStack.trailingAnchor.constraint(equalTo: sidebarView.trailingAnchor, constant: -14),
            historyStack.bottomAnchor.constraint(equalTo: sidebarView.bottomAnchor, constant: -20),
            historyTitleRow.widthAnchor.constraint(equalTo: historyStack.widthAnchor),
            searchField.widthAnchor.constraint(equalTo: historyStack.widthAnchor),
            tableScroll.widthAnchor.constraint(equalTo: historyStack.widthAnchor),
            historyToolbar.widthAnchor.constraint(equalTo: historyStack.widthAnchor),
            historyToolbarRow1.widthAnchor.constraint(equalTo: historyToolbar.widthAnchor),
            historyToolbarRow2.widthAnchor.constraint(equalTo: historyToolbar.widthAnchor),
            historyEmptyView.centerXAnchor.constraint(equalTo: tableScroll.centerXAnchor),
            historyEmptyView.centerYAnchor.constraint(equalTo: tableScroll.centerYAnchor),
            historyEmptyView.widthAnchor.constraint(lessThanOrEqualTo: tableScroll.widthAnchor, constant: -DesignSystem.space16),
            historyEmptyTitleLabel.widthAnchor.constraint(equalTo: historyEmptyView.widthAnchor),
            historyEmptySubtitleLabel.widthAnchor.constraint(equalTo: historyEmptyView.widthAnchor),
        ])
        // 列表区伸缩：历史列表撑满侧边栏剩余高度
        tableScroll.setContentHuggingPriority(.defaultLow, for: .vertical)

        // ---- 右侧：翻译工作台（编辑器风格：文字是主角，不用卡片）----
        sourcePopup.addItems(withTitles: ["自动检测", "中文", "英文"])
        let savedSource = TranslateSettings.shared.fixedSource
        sourcePopup.selectItem(at: savedSource == "zh" ? 1 : (savedSource == "en" ? 2 : 0))
        sourcePopup.target = self
        sourcePopup.action = #selector(languageChanged)
        targetPopup.addItems(withTitles: ["中文", "英文"])
        targetPopup.selectItem(at: 0)
        targetPopup.target = self
        targetPopup.action = #selector(languageChanged)
        let swapButton = DesignSystem.iconButton(symbol: "arrow.left.arrow.right", tooltip: "互换源语言和目标语言", target: self, action: #selector(swapLanguages))

        let statisticsButton = DesignSystem.secondaryButton(title: "统计", symbol: "chart.bar", target: self, action: #selector(openStatistics))
        let memoryButton = DesignSystem.secondaryButton(title: "记忆", symbol: "brain", target: self, action: #selector(openMemoryPanel))
        let langSpacer = NSView()
        langSpacer.translatesAutoresizingMaskIntoConstraints = false
        langSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let langRow = NSStackView(views: [sourcePopup, swapButton, targetPopup, langSpacer, memoryButton, statisticsButton])
        langRow.orientation = .horizontal
        langRow.alignment = .centerY
        langRow.spacing = DesignSystem.space8
        langRow.translatesAutoresizingMaskIntoConstraints = false

        // 原文区：字段标签在上方；输入区用 1pt 分隔线边框 + 8pt 圆角 + 文本底色圈出来，
        // 让可编辑区域一眼能认（之前文字直接落底色上，看不出哪里是输入框）；不加投影、不加渐变
        let inputCaption = DesignSystem.sectionLabel("原文")
        inputView.font = DesignSystem.inputFont
        inputView.isRichText = false
        inputView.allowsUndo = true
        inputView.delegate = self
        inputView.textContainerInset = NSSize(width: 12, height: 8)
        // 关键：NSTextView() 默认是 0 尺寸，必须配成可随滚动视图伸缩，否则文字画不出来、也点不进去
        DesignSystem.configureWrappingTextView(inputView)
        inputView.drawsBackground = false
        inputView.backgroundColor = .clear
        let inputScroll = DesignSystem.DynamicScrollView()
        inputScroll.documentView = inputView
        DesignSystem.configureScrollView(inputScroll, bottomInset: 12)
        inputScroll.borderType = .noBorder
        inputScroll.backgroundColor = .clear
        inputScroll.drawsBackground = false
        DesignSystem.styleFieldScrollView(inputScroll)
        inputScroll.translatesAutoresizingMaskIntoConstraints = false
        inputPlaceholderLabel.font = DesignSystem.inputFont
        inputPlaceholderLabel.textColor = DesignSystem.placeholderText
        inputPlaceholderLabel.translatesAutoresizingMaskIntoConstraints = false
        inputScroll.addSubview(inputPlaceholderLabel)
        NSLayoutConstraint.activate([
            inputPlaceholderLabel.topAnchor.constraint(equalTo: inputScroll.topAnchor, constant: 8),
            inputPlaceholderLabel.leadingAnchor.constraint(equalTo: inputScroll.leadingAnchor, constant: 12),
            inputPlaceholderLabel.trailingAnchor.constraint(lessThanOrEqualTo: inputScroll.trailingAnchor, constant: -12),
        ])
        inputPlaceholderLabel.lineBreakMode = .byTruncatingTail
        inputPlaceholderLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        // 原文与译文之间的细分隔线（分区，不用卡片边框）
        let fieldDivider = NSBox()
        fieldDivider.boxType = .separator
        fieldDivider.translatesAutoresizingMaskIntoConstraints = false

        // 译文区：同原文区的做法；译文字号比原文大一号，是视觉主角；译文框也可以输入，会反向翻回原文
        let outputCaption = DesignSystem.sectionLabel("译文")
        outputView.font = DesignSystem.outputFont
        outputView.isRichText = false
        outputView.isEditable = true
        outputView.isSelectable = true
        outputView.delegate = self
        outputView.textContainerInset = NSSize(width: 12, height: 8)
        // 关键：NSTextView() 默认是 0 尺寸，必须配成可随滚动视图伸缩，否则文字画不出来、也点不进去
        DesignSystem.configureWrappingTextView(outputView)
        outputView.drawsBackground = false
        outputView.backgroundColor = .clear
        let outputScroll = DesignSystem.DynamicScrollView()
        outputScroll.documentView = outputView
        DesignSystem.configureScrollView(outputScroll, bottomInset: 12)
        outputScroll.borderType = .noBorder
        outputScroll.backgroundColor = .clear
        outputScroll.drawsBackground = false
        DesignSystem.styleFieldScrollView(outputScroll)
        outputScroll.translatesAutoresizingMaskIntoConstraints = false
        outputPlaceholderLabel.font = DesignSystem.outputFont
        outputPlaceholderLabel.textColor = DesignSystem.placeholderText
        outputPlaceholderLabel.translatesAutoresizingMaskIntoConstraints = false
        outputScroll.addSubview(outputPlaceholderLabel)
        NSLayoutConstraint.activate([
            outputPlaceholderLabel.topAnchor.constraint(equalTo: outputScroll.topAnchor, constant: 8),
            outputPlaceholderLabel.leadingAnchor.constraint(equalTo: outputScroll.leadingAnchor, constant: 12),
            outputPlaceholderLabel.trailingAnchor.constraint(lessThanOrEqualTo: outputScroll.trailingAnchor, constant: -12),
        ])
        outputPlaceholderLabel.lineBreakMode = .byTruncatingTail
        outputPlaceholderLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        polishHintLabel.font = DesignSystem.hintFont
        polishHintLabel.textColor = DesignSystem.accent
        polishHintLabel.lineBreakMode = .byWordWrapping
        polishHintLabel.usesSingleLineMode = false
        polishHintLabel.cell?.wraps = true
        polishHintLabel.maximumNumberOfLines = 0
        polishHintLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        polishHintLabel.translatesAutoresizingMaskIntoConstraints = false

        // 多引擎对照区：平时整个区隐藏，有内容时才出现（小标签 + 11pt 次要色文字）
        alternatesTitleLabel.isHidden = true
        alternatesLabel.font = DesignSystem.historySubtitleFont
        alternatesLabel.textColor = DesignSystem.secondaryText
        alternatesLabel.lineBreakMode = .byWordWrapping
        alternatesLabel.usesSingleLineMode = false
        alternatesLabel.cell?.wraps = true
        alternatesLabel.maximumNumberOfLines = 0
        alternatesLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        alternatesLabel.isHidden = true
        alternatesLabel.translatesAutoresizingMaskIntoConstraints = false

        // 操作行：主操作（翻译，accent 底）在左，次要操作（复制 / 朗读原文 / 朗读译文）在右；
        // 全窗口只有一个主操作，其余都是安静的无边框文字按钮
        translateButton = DesignSystem.primaryButton(title: "翻译", target: self, action: #selector(doTranslate))
        translateButton.keyEquivalent = "\r"
        copyButton = DesignSystem.secondaryButton(title: "复制译文", symbol: "doc.on.doc", target: self, action: #selector(copyOutput))
        speakSourceButton = DesignSystem.secondaryButton(title: "朗读原文", symbol: "speaker.wave.1.fill", target: self, action: #selector(speakSource))
        speakButton = DesignSystem.secondaryButton(title: "朗读译文", symbol: "speaker.wave.2.fill", target: self, action: #selector(speakOutput))
        teachButton = DesignSystem.secondaryButton(title: "纠正译法", symbol: "pencil", target: self, action: #selector(teachCorrection))
        let actionSpacer = NSView()
        actionSpacer.translatesAutoresizingMaskIntoConstraints = false
        actionSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        translateButton.title = "重新翻译"
        translateButton.toolTip = "输入停顿或按回车会自动翻译；此按钮仅在自动翻译失败时手动重试，不是必经步骤"
        let autoHint = DesignSystem.wrappingLabel("输入停顿或按回车自动翻译", font: DesignSystem.hintFont, color: DesignSystem.secondaryText)
        let sourceActionRow = NSStackView(views: [speakSourceButton, actionSpacer, autoHint, translateButton])
        sourceActionRow.orientation = .horizontal; sourceActionRow.alignment = .centerY
        sourceActionRow.spacing = DesignSystem.space12; sourceActionRow.translatesAutoresizingMaskIntoConstraints = false
        let actionRow = NSStackView(views: [speakButton, copyButton, teachButton])
        actionRow.orientation = .horizontal
        actionRow.alignment = .centerY
        actionRow.spacing = DesignSystem.space12
        actionRow.translatesAutoresizingMaskIntoConstraints = false

        // 状态行：加载指示（翻译进行中才显示）+ 状态文字（错误时变红）
        translateSpinner.style = .spinning
        translateSpinner.controlSize = .small
        translateSpinner.translatesAutoresizingMaskIntoConstraints = false
        translateSpinner.isDisplayedWhenStopped = false
        let statusRow = NSStackView(views: [translateSpinner, statusLabel])
        statusRow.orientation = .horizontal
        statusRow.alignment = .centerY
        statusRow.spacing = DesignSystem.space4
        statusRow.translatesAutoresizingMaskIntoConstraints = false

        let mainStack = NSStackView(views: [langRow, polishHintLabel, inputCaption, inputScroll, sourceActionRow, fieldDivider, outputCaption, outputScroll, alternatesTitleLabel, alternatesLabel, actionRow, statusRow])
        mainStack.orientation = .vertical
        mainStack.alignment = .leading
        mainStack.spacing = DesignSystem.space8
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        mainStack.setCustomSpacing(DesignSystem.space4, after: langRow)
        mainStack.setCustomSpacing(DesignSystem.space4, after: polishHintLabel)
        mainStack.setCustomSpacing(DesignSystem.space4, after: inputCaption)
        mainStack.setCustomSpacing(DesignSystem.space12, after: inputScroll)
        mainStack.setCustomSpacing(DesignSystem.space12, after: fieldDivider)
        mainStack.setCustomSpacing(DesignSystem.space4, after: outputCaption)
        mainStack.setCustomSpacing(DesignSystem.space8, after: outputScroll)
        mainStack.setCustomSpacing(DesignSystem.space4, after: alternatesTitleLabel)
        mainStack.setCustomSpacing(DesignSystem.space12, after: alternatesLabel)
        mainStack.setCustomSpacing(DesignSystem.space8, after: actionRow)

        // 翻译页：历史侧栏 + 分隔线 + 工作台（原布局整体保留）
        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        translatePage.translatesAutoresizingMaskIntoConstraints = false
        translatePage.addSubview(sidebarView)
        translatePage.addSubview(divider)
        translatePage.addSubview(mainStack)
        historyWidthConstraint = sidebarView.widthAnchor.constraint(equalToConstant: historyWidthConstraint.constant)
        let splitter = SplitterView()
        splitter.translatesAutoresizingMaskIntoConstraints = false
        splitter.onDrag = { [weak self] dx in
            guard let self else { return }
            self.historyWidthConstraint.constant = min(440, max(200, self.historyWidthConstraint.constant + dx))
        }
        translatePage.addSubview(splitter)
        NSLayoutConstraint.activate([
            splitter.topAnchor.constraint(equalTo: translatePage.topAnchor),
            splitter.bottomAnchor.constraint(equalTo: translatePage.bottomAnchor),
            splitter.leadingAnchor.constraint(equalTo: sidebarView.trailingAnchor, constant: -4),
            splitter.widthAnchor.constraint(equalToConstant: 9),
        ])
        NSLayoutConstraint.activate([
            sidebarView.topAnchor.constraint(equalTo: translatePage.topAnchor),
            sidebarView.leadingAnchor.constraint(equalTo: translatePage.leadingAnchor),
            sidebarView.bottomAnchor.constraint(equalTo: translatePage.bottomAnchor),
            historyWidthConstraint,
            divider.topAnchor.constraint(equalTo: translatePage.topAnchor),
            divider.bottomAnchor.constraint(equalTo: translatePage.bottomAnchor),
            divider.leadingAnchor.constraint(equalTo: sidebarView.trailingAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),
            mainStack.topAnchor.constraint(equalTo: translatePage.topAnchor, constant: 26),
            mainStack.leadingAnchor.constraint(equalTo: divider.trailingAnchor, constant: 30),
            mainStack.trailingAnchor.constraint(equalTo: translatePage.trailingAnchor, constant: -30),
            mainStack.bottomAnchor.constraint(equalTo: translatePage.bottomAnchor, constant: -DesignSystem.space16),
            // 全宽元素：输入/输出区、分隔线、对照文字、操作行、状态行撑满工作台宽度
            langRow.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            polishHintLabel.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            inputScroll.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            outputScroll.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            fieldDivider.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            alternatesLabel.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            actionRow.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            sourceActionRow.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            statusRow.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            // 原文区固定高，译文区撑满剩余空间（译文是主角）
            inputScroll.heightAnchor.constraint(equalToConstant: DesignSystem.inputHeight),
            outputScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: DesignSystem.outputMinHeight),
        ])
        outputScroll.setContentHuggingPriority(.defaultLow, for: .vertical)

        buildShell(content: content)

        // 历史记录变化（划词新增 / 清空 / 收藏 / 删除）后实时刷新列表
        NotificationCenter.default.addObserver(self, selector: #selector(historyStoreDidChange), name: HistoryStore.didChangeNotification, object: nil)
    }

    @objc private func openStatistics() { showPage(.statistics) }

    @objc private func openMemoryPanel() { showPage(.memory) }

    /// 供 AppDelegate 菜单调用：打开主窗口并切到指定页
    func openPage(_ page: SidebarPage) {
        showWindow(nil)
        NSApp.activate() // 协作式激活，不强抢焦点（P0-2026-001）
        showPage(page)
    }

    // MARK: 侧边栏壳

    private func buildShell(content: NSView) {
        let nav = DesignSystem.DynamicColorView()
        nav.wantsLayer = true
        nav.dynamicBackground = DesignSystem.sidebarBackground
        nav.onAppearanceChange = { [weak self] in
            self?.updateNavSelection()
        }
        nav.translatesAutoresizingMaskIntoConstraints = false

        let brandIcon = NSImageView(image: NSApp.applicationIconImage)
        brandIcon.imageScaling = .scaleProportionallyUpOrDown
        brandIcon.translatesAutoresizingMaskIntoConstraints = false
        brandIcon.widthAnchor.constraint(equalToConstant: 28).isActive = true
        brandIcon.heightAnchor.constraint(equalToConstant: 28).isActive = true
        let brandLabel = DesignSystem.truncatingLabel(
            "无感翻译", font: .systemFont(ofSize: 15, weight: .semibold))
        navLabels.append(brandLabel)
        let brandRow = NSStackView(views: [brandIcon, brandLabel])
        brandRow.orientation = .horizontal
        brandRow.alignment = .centerY
        brandRow.spacing = DesignSystem.space8
        brandRow.translatesAutoresizingMaskIntoConstraints = false

        var navViews: [NSView] = []
        // 原型导航分组：翻译 / 统计 / AI 个性化 / 设置
        let groupOf: [SidebarPage: String] = [.translate: "翻译", .statistics: "统计", .memory: "AI 个性化", .settings: "设置"]
        for page in SidebarPage.allCases {
            if let g = groupOf[page] {
                let group = DesignSystem.truncatingLabel(
                    g, font: .systemFont(ofSize: 11, weight: .bold),
                    color: DesignSystem.tertiaryText)
                navLabels.append(group)
                navViews.append(group)
            }
            let button = NSButton(title: page.title, target: self,
                                  action: #selector(navTapped(_:)))
            button.identifier =
                NSUserInterfaceItemIdentifier(page.rawValue)
            button.image = NSImage(systemSymbolName: page.symbol,
                                   accessibilityDescription: page.title)
            button.imagePosition = .imageLeading
            button.isBordered = false
            button.alignment = .left
            button.font = DesignSystem.secondaryButtonFont
            button.toolTip = page.title
            button.translatesAutoresizingMaskIntoConstraints = false
            button.heightAnchor.constraint(
                equalToConstant: 36).isActive = true
            navButtons[page] = button
            navViews.append(button)
        }
        let navStack = NSStackView(views: navViews)
        navStack.orientation = .vertical
        navStack.alignment = .leading
        navStack.spacing = 2
        navStack.translatesAutoresizingMaskIntoConstraints = false
        nav.addSubview(navStack)
        for view in navViews where view is NSButton {
            view.widthAnchor.constraint(
                equalTo: navStack.widthAnchor).isActive = true
        }

        let navDivider = NSBox()
        navDivider.boxType = .separator
        navDivider.translatesAutoresizingMaskIntoConstraints = false
        pageContainer.translatesAutoresizingMaskIntoConstraints = false

        content.addSubview(nav)
        content.addSubview(navDivider)
        content.addSubview(pageContainer)
        navSidebarWidth = nav.widthAnchor.constraint(
            equalToConstant: SidebarPage.expandedWidth)
        NSLayoutConstraint.activate([
            nav.topAnchor.constraint(equalTo: content.topAnchor),
            nav.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            nav.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            navSidebarWidth!,
            navStack.topAnchor.constraint(
                equalTo: nav.topAnchor, constant: DesignSystem.space16),
            navStack.leadingAnchor.constraint(
                equalTo: nav.leadingAnchor, constant: DesignSystem.space12),
            navStack.trailingAnchor.constraint(
                equalTo: nav.trailingAnchor, constant: -DesignSystem.space12),
            navDivider.topAnchor.constraint(equalTo: content.topAnchor),
            navDivider.bottomAnchor.constraint(
                equalTo: content.bottomAnchor),
            navDivider.leadingAnchor.constraint(
                equalTo: nav.trailingAnchor),
            navDivider.widthAnchor.constraint(equalToConstant: 1),
            pageContainer.topAnchor.constraint(equalTo: content.topAnchor),
            pageContainer.leadingAnchor.constraint(
                equalTo: navDivider.trailingAnchor),
            pageContainer.trailingAnchor.constraint(
                equalTo: content.trailingAnchor),
            pageContainer.bottomAnchor.constraint(
                equalTo: content.bottomAnchor),
        ])
        embeddedPages[.translate] = translatePage
        pinPage(translatePage)
        updateNavSelection()
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowDidResize),
            name: NSWindow.didResizeNotification, object: window)
        applySidebarCollapse()
    }

    private func pinPage(_ page: NSView, inset: CGFloat = 0) {
        // 嵌入的旧窗口根视图原约束随换父视图失效，在此统一钉边+内距
        page.translatesAutoresizingMaskIntoConstraints = false
        pageContainer.addSubview(page)
        NSLayoutConstraint.activate([
            page.topAnchor.constraint(
                equalTo: pageContainer.topAnchor, constant: inset),
            page.leadingAnchor.constraint(
                equalTo: pageContainer.leadingAnchor, constant: inset),
            page.trailingAnchor.constraint(
                equalTo: pageContainer.trailingAnchor, constant: -inset),
            page.bottomAnchor.constraint(
                equalTo: pageContainer.bottomAnchor, constant: -inset),
        ])
    }

    @objc private func navTapped(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue,
              let page = SidebarPage(rawValue: raw) else { return }
        showPage(page)
    }

    @objc private func windowDidResize() { applySidebarCollapse() }

    /// 窄窗侧边栏收为图标栏（§4.12），宽窗恢复图标+文字且严格对齐
    private func applySidebarCollapse() {
        guard let width = window?.frame.width else { return }
        let target = SidebarPage.sidebarWidth(windowWidth: width)
        navSidebarWidth?.constant = target
        let collapsed = target == SidebarPage.collapsedWidth
        for label in navLabels { label.isHidden = collapsed }
        for (page, button) in navButtons {
            button.title = collapsed ? "" : "  " + page.title // 选中高亮内左内边距，图标文字不贴边
            button.imagePosition = collapsed ? .imageOnly : .imageLeading
        }
    }

    private func updateNavSelection() {
        for (page, button) in navButtons {
            let selected = page == currentPage
            button.wantsLayer = true
            button.layer?.cornerRadius = 8
            button.layer?.backgroundColor = selected
                ? DesignSystem.accent.cgColor : NSColor.clear.cgColor
            button.contentTintColor = selected
                ? DesignSystem.accentText : DesignSystem.text
            button.font = .systemFont(
                ofSize: 13.5, weight: selected ? .semibold : .regular)
        }
        window?.title = currentPage == .translate
            ? "无感翻译" : "无感翻译 — \(currentPage.title)"
    }

    func showPage(_ page: SidebarPage) {
        currentPage = page
        for (p, view) in embeddedPages {
            view.isHidden = p != page
        }
        if embeddedPages[page] == nil {
            let view: NSView
            switch page {
            case .translate:
                view = translatePage
            case .statistics:
                if statisticsWC == nil {
                    statisticsWC = StatisticsWindowController()
                }
                view = statisticsWC?.embeddableContentView ?? NSView()
            case .memory:
                if memoryWC == nil {
                    memoryWC = MemoryPanelWindowController()
                }
                view = memoryWC?.embeddableContentView ?? NSView()
            case .soul:
                view = SoulPageView()
            case .identity:
                view = IdentityPageView()
            case .popup:
                view = FeaturePageView(kind: .popup)
            case .screenshot:
                view = FeaturePageView(kind: .screenshot)
            case .about:
                view = FeaturePageView(kind: .about)
            case .settings:
                if settingsWC == nil {
                    settingsWC = SettingsWindowController()
                }
                view = settingsWC?.embeddableContentView ?? NSView()
            }
            embeddedPages[page] = view
            // 统计/记忆/设置根视图需要内距；灵魂/身份页自带内距
            let inset: CGFloat = 0
            pinPage(view, inset: inset)
        }
        embeddedPages[page]?.isHidden = false
        // 切页刷新对应数据（统计/记忆/设置与独立窗口同一数据源）
        switch page {
        case .statistics: statisticsWC?.refresh()
        case .memory: memoryWC?.refresh()
        case .settings: settingsWC?.refresh()
        default: break
        }
        updateNavSelection()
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
        // 非润色模式时整行隐藏，不占竖向空间
        polishHintLabel.isHidden = !isPolish
        translateButton.title = isPolish ? "润色" : "重新翻译"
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

    @objc private func doTranslate() { doTranslateWithTrigger("manual") }

    private func doTranslateWithTrigger(_ trigger: String) {
        let text = inputView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let preferredSource = selectedSource()
        // 自动识别避免中译中/英译英：识别语言与目标相同自动翻转；
        // 只有用户明确把源和目标都选成识别语言时才保留润色模式。
        let detected = TranslationService.shared.detectLanguage(of: text)
        let direction = LanguageDirection.resolve(
            detected: detected, preferredSource: preferredSource,
            preferredTarget: selectedTarget())
        let source = direction.source
        let target = direction.target
        let resolvedSource = direction.source
        let isPolish = direction.isPolish
        if !isPolish {
            targetPopup.selectItem(at: target == "en" ? 1 : 0)
            // 源选「自动检测」时保持自动，不被一次翻译改成固定语言；
            // 源选了与原文不符的语言时纠正为识别语言，界面与实际一致
            if preferredSource != "auto", preferredSource != detected {
                sourcePopup.selectItem(at: detected == "zh" ? 1 : 2)
                TranslateSettings.shared.fixedSource = detected
            }
        }
        updatePolishHint()

        setTranslating(true)
        setStatus(isPolish ? "正在润色…" : "正在翻译…")
        setAlternatesText("")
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
                self.setTranslating(false)
                let primary = TranslationService.pickPrimary(from: results, preferred: TranslateSettings.shared.engine)
                guard let primary = primary else {
                    self.setStatus("没有可用的翻译引擎", isError: true)
                    return
                }
                switch primary.result {
                case .success(let translated):
                    self.setOutputTextProgrammatically(translated)
                    self.setStatus(isPolish ? "润色完成（AI 大模型）" : "翻译完成（\(primary.engine.displayName)）")
                    HistoryStore.shared.add(source: text, translation: translated, engine: isPolish ? "AI 润色" : primary.engine.displayName, sourceLang: resolvedSource, targetLang: target)
                    self.recordMainWindowSuccess(text: text, sourceLang: resolvedSource, targetLang: target, entry: "main_window", translationText: translated, engine: isPolish ? "AI 润色" : primary.engine.displayName, trigger: trigger)
                    self.reloadHistory()
                    let alternates = results.filter { $0.engine != primary.engine }.compactMap { item -> String? in
                        if case .success(let value) = item.result { return "\(item.engine.displayName)：\(value)" }
                        return nil
                    }
                    let why = isPolish ? nil
                        : TranslationService.shared.memoryExplanation(for: text)
                    self.setAlternatesText(([why].compactMap { $0 } + alternates)
                        .joined(separator: "\n"))
                    if TranslateSettings.shared.autoSpeak { self.speakOutputWithTrigger("auto") }
                case .failure(let error):
                    self.setOutputTextProgrammatically("")
                    self.setStatus("翻译失败：\(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    /// 反向翻译：用户在译文框里输入文字，翻回原文框（源语言方向）
    @objc private func doReverseTranslate() { doReverseTranslateWithTrigger("auto") }

    private func doReverseTranslateWithTrigger(_ trigger: String) {
        let text = outputView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        // 反向翻译同样避免同语言：目标与译文识别语言相同则翻转
        let detected = TranslationService.shared.detectLanguage(of: text)
        let direction = LanguageDirection.resolve(
            detected: detected, preferredSource: "auto",
            preferredTarget: selectedSource())
        let source = direction.source
        let target = direction.target

        setTranslating(true)
        setStatus("正在反向翻译…")
        task?.cancel()
        task = Task { [weak self] in
            guard let self = self else { return }
            let results = await TranslationService.shared.translateAllEngines(text, source: source, target: target)
            if Task.isCancelled { return }
            await MainActor.run {
                self.setTranslating(false)
                let primary = TranslationService.pickPrimary(from: results, preferred: TranslateSettings.shared.engine)
                guard let primary = primary else {
                    self.setStatus("没有可用的翻译引擎", isError: true)
                    return
                }
                switch primary.result {
                case .success(let translated):
                    self.setInputTextProgrammatically(translated)
                    self.setStatus("反向翻译完成（\(primary.engine.displayName)）")
                    self.recordMainWindowSuccess(text: text, sourceLang: source, targetLang: target, entry: "main_window_reverse", translationText: translated, engine: primary.engine.displayName, trigger: trigger)
                case .failure(let error):
                    self.setStatus("反向翻译失败：\(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    /// 主窗口计数入账：手动立即记并取消待确认自动记录；
    /// 自动延迟确认（StatisticsService.autoRecordConfirmDelay），
    /// 期间继续输入或手动翻译则中间态/重复不入账。
    /// 数据层另有 10 秒自动+手动短窗去重兜底。
    private func recordMainWindowSuccess(text: String, sourceLang: String,
                                         targetLang: String, entry: String,
                                         translationText: String,
                                         engine: String, trigger: String) {
        cancelPendingAutoRecord(entry: entry)
        let bundleID = Bundle.main.bundleIdentifier ?? ""
        if trigger == "auto" {
            pendingAutoRecordTimers[entry] = Timer.scheduledTimer(
                withTimeInterval: StatisticsService.autoRecordConfirmDelay,
                repeats: false) { [weak self] _ in
                self?.pendingAutoRecordTimers[entry] = nil
                DataLayer.shared.recordTranslationSuccess(
                    text: text, sourceLang: sourceLang, targetLang: targetLang,
                    entry: entry, translationText: translationText, engine: engine,
                    sourceApp: bundleID, trigger: trigger)
            }
        } else {
            DataLayer.shared.recordTranslationSuccess(
                text: text, sourceLang: sourceLang, targetLang: targetLang,
                entry: entry, translationText: translationText, engine: engine,
                sourceApp: bundleID, trigger: trigger)
        }
    }

    private func cancelPendingAutoRecord(entry: String) {
        pendingAutoRecordTimers[entry]?.invalidate()
        pendingAutoRecordTimers[entry] = nil
    }

    @objc private func copyOutput() {
        guard !outputView.string.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(outputView.string, forType: .string)
        setStatus("已复制译文")
    }

    @objc private func teachCorrection() {
        let original = inputView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        let current = outputView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !original.isEmpty, !current.isEmpty else { return }
        TeachUI.promptCorrection(original: original, current: current) { [weak self] correct in
            self?.outputView.string = correct
            self?.setStatus("已记住这个译法 ✓")
        }
    }

    @objc private func speakOutput() { speakOutputWithTrigger("manual") }

    private func speakOutputWithTrigger(_ trigger: String) {
        guard !outputView.string.isEmpty else { return }
        SpeechService.shared.speak(outputView.string, language: selectedTarget() == "en" ? "en-US" : "zh-CN",
                                   kind: .translation, trigger: trigger, entry: "main_window")
    }

    /// 朗读原文输入框里的文字；源语言是自动检测时按内容是否含中文判断发音
    @objc private func speakSource() {
        guard !inputView.string.isEmpty else { return }
        let lang: String
        switch selectedSource() {
        case "en": lang = "en-US"
        case "zh": lang = "zh-CN"
        default:
            let hasChinese = inputView.string.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
            lang = hasChinese ? "zh-CN" : "en-US"
        }
        SpeechService.shared.speak(inputView.string, language: lang, kind: .original, trigger: "manual", entry: "main_window")
    }

    /// 供 AppDelegate 调用：从外部打开主窗口并填入待翻译文本
    func openWithText(_ text: String) {
        showWindow(nil)
        NSApp.activate() // 协作式激活，不强抢焦点（P0-2026-001）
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
        updateActionButtonStates()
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
        updateActionButtonStates()
        outputView.scrollToBeginningOfDocument(nil)
        outputView.needsDisplay = true
    }

    /// 用户停下输入 0.8 秒后自动翻译
    private func scheduleAutoTranslate() {
        autoTranslateTimer?.invalidate()
        autoTranslateTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: false) { [weak self] _ in
            self?.doTranslateWithTrigger("auto")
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
            updateActionButtonStates()
            guard !suppressAutoTranslate else { return }
            cancelPendingAutoRecord(entry: "main_window")
            scheduleAutoTranslate()
        } else if textView === outputView {
            updateOutputPlaceholder()
            updateActionButtonStates()
            guard !suppressReverseAutoTranslate else { return }
            cancelPendingAutoRecord(entry: "main_window_reverse")
            scheduleReverseAutoTranslate()
        }
    }

    // MARK: 历史记录

    func reloadHistory() {
        filtered = HistoryStore.shared.search(searchField.stringValue)
        historyTable.reloadData()
        historyCountLabel.stringValue = filtered.isEmpty ? "" : "共 \(filtered.count) 条"
        updateHistoryEmptyState()
        updateActionButtonStates()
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
            tf.font = DesignSystem.historyTitleFont
            tf.lineBreakMode = .byTruncatingTail
            tf.maximumNumberOfLines = 1
            tf.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            tf.translatesAutoresizingMaskIntoConstraints = false
            let sub = NSTextField(labelWithString: "")
            sub.font = DesignSystem.historySubtitleFont
            sub.textColor = DesignSystem.secondaryText
            sub.lineBreakMode = .byTruncatingTail
            sub.maximumNumberOfLines = 1
            sub.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            sub.translatesAutoresizingMaskIntoConstraints = false
            sub.identifier = NSUserInterfaceItemIdentifier("HistorySubtitle")
            cell?.addSubview(tf)
            cell?.addSubview(sub)
            cell?.textField = tf
            NSLayoutConstraint.activate([
                tf.leadingAnchor.constraint(equalTo: cell!.leadingAnchor, constant: DesignSystem.space12),
                tf.trailingAnchor.constraint(equalTo: cell!.trailingAnchor, constant: -DesignSystem.space12),
                tf.topAnchor.constraint(equalTo: cell!.topAnchor, constant: DesignSystem.space8),
                sub.leadingAnchor.constraint(equalTo: cell!.leadingAnchor, constant: DesignSystem.space12),
                sub.trailingAnchor.constraint(equalTo: cell!.trailingAnchor, constant: -DesignSystem.space12),
                sub.topAnchor.constraint(equalTo: tf.bottomAnchor, constant: DesignSystem.space4),
                sub.bottomAnchor.constraint(lessThanOrEqualTo: cell!.bottomAnchor, constant: -DesignSystem.space8),
            ])
        }
        let record = filtered[row]
        cell?.textField?.stringValue = (record.favorite ? "★ " : "") + LongTextLayout.truncated(record.source, limit: 80)
        let preview = LongTextLayout.truncated(record.translation, limit: 80)
        var parts: [String] = [Self.historyTimeFormatter.string(from: record.date), record.engine]
        if !record.languageLabel.isEmpty { parts.append(record.languageLabel) }
        parts.append(preview)
        if let sub = cell?.subviews.first(where: { $0.identifier?.rawValue == "HistorySubtitle" }) as? NSTextField {
            sub.stringValue = parts.joined(separator: " · ")
        }
        cell?.toolTip = record.source
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateActionButtonStates()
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
        task?.cancel(); task = nil
        autoTranslateTimer?.invalidate(); autoTranslateTimer = nil
        reverseTranslateTimer?.invalidate(); reverseTranslateTimer = nil
        setTranslating(false)
        setInputTextProgrammatically(record.source)
        setOutputTextProgrammatically(record.translation)
        setAlternatesText("")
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
            setStatus("来自历史记录（\(record.engine)）")
        } else {
            setStatus("来自历史记录（\(record.languageLabel)，\(record.engine)）")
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

    private func deleteSelected() {
        let row = historyTable.selectedRow
        guard row >= 0, row < filtered.count else { return }
        HistoryStore.shared.delete(id: filtered[row].id)
        reloadHistory()
    }

    /// 清空全部历史记录（收藏保留）；确认由 GuardedDeleteButton
    /// 置换确认完成（§4.8），此处直接执行
    private func clearHistory() {
        guard !HistoryStore.shared.records.isEmpty else { return }
        HistoryStore.shared.clearKeepingFavorites()
        reloadHistory()
        setStatus("已清空历史记录（收藏的生词已保留）")
    }

    /// 导出菜单：点工具栏的导出图标，在按钮下方弹出（CSV / Anki）；无记录时两项都禁用
    @objc private func showExportMenu(_ sender: NSButton) {
        let menu = NSMenu()
        let hasRecords = !HistoryStore.shared.records.isEmpty
        let csvItem = NSMenuItem(title: "导出 CSV", action: #selector(exportCSV), keyEquivalent: "")
        csvItem.isEnabled = hasRecords
        let ankiItem = NSMenuItem(title: "导出 Anki", action: #selector(exportAnki), keyEquivalent: "")
        ankiItem.isEnabled = hasRecords
        menu.addItem(csvItem)
        menu.addItem(ankiItem)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: 0), in: sender)
    }

    /// 朗读当前选中的历史记录的译文；没有选中时什么都不做
    @objc private func speakSelectedHistory() {
        let row = historyTable.selectedRow
        guard row >= 0, row < filtered.count else { return }
        let record = filtered[row]
        guard !record.translation.isEmpty else { return }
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
        SpeechService.shared.speak(record.translation, language: lang, kind: .translation, trigger: "manual", entry: "main_window_history")
    }

    /// 复制当前选中的历史记录的译文；没有选中时什么都不做
    @objc private func copySelectedHistory() {
        let row = historyTable.selectedRow
        guard row >= 0, row < filtered.count else { return }
        let record = filtered[row]
        guard !record.translation.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(record.translation, forType: .string)
        setStatus("已复制译文")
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

    // MARK: 状态管理（设计系统要求：加载中 / 错误 / 选中 / 禁用都有明确表现）

    /// 统一设置状态栏文字与颜色：错误用红色，其余用三级色
    private func setStatus(_ text: String, isError: Bool = false) {
        statusLabel.stringValue = text
        statusLabel.textColor = isError ? DesignSystem.error : DesignSystem.secondaryText
    }

    /// 设置翻译进行中状态：禁用翻译按钮 + 显示/隐藏加载指示；其余按钮态由 updateActionButtonStates 一并刷新
    private func setTranslating(_ translating: Bool) {
        isTranslating = translating
        if translating {
            translateSpinner.startAnimation(nil)
        } else {
            translateSpinner.stopAnimation(nil)
        }
        updateActionButtonStates()
    }

    /// 设置多引擎对照区文字与显隐：无内容时整个区隐藏，不占竖向空间
    private func setAlternatesText(_ text: String) {
        alternatesLabel.stringValue = text
        let hasContent = !text.isEmpty
        alternatesTitleLabel.isHidden = !hasContent
        alternatesLabel.isHidden = !hasContent
    }

    /// 历史空状态：无记录时显示占位；搜索无结果时换一套文案
    private func updateHistoryEmptyState() {
        let searching = !searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if filtered.isEmpty {
            historyEmptyView.isHidden = false
            if searching {
                historyEmptyIcon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "无结果")
                historyEmptyTitleLabel.stringValue = "没有找到匹配的记录"
                historyEmptySubtitleLabel.stringValue = "换个关键词试试"
            } else {
                historyEmptyIcon.image = NSImage(systemSymbolName: "clock", accessibilityDescription: "暂无记录")
                historyEmptyTitleLabel.stringValue = "暂无历史记录"
                historyEmptySubtitleLabel.stringValue = "划词翻译后会自动出现在这里"
            }
        } else {
            historyEmptyView.isHidden = true
        }
    }

    /// 根据输入/选中状态更新各按钮的可用态：禁用态是正式状态，不是摆设
    /// - 翻译按钮：有原文输入且不在翻译中才可用
    /// - 复制 / 朗读原文 / 朗读译文：对应框里有文字才可用
    /// - 历史收藏 / 朗读 / 复制 / 删除：有选中行才可用
    /// - 历史导出 / 清空：有记录才可用
    private func updateActionButtonStates() {
        let hasInput = !inputView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasOutput = !outputView.string.isEmpty
        translateButton.isEnabled = hasInput && !isTranslating
        copyButton.isEnabled = hasOutput
        speakSourceButton.isEnabled = hasInput
        speakButton.isEnabled = hasOutput
        let selected = historyTable.selectedRow >= 0 && historyTable.selectedRow < filtered.count
        historyFavButton.isEnabled = selected
        historySpeakButton.isEnabled = selected
        historyCopyButton.isEnabled = selected
        historyDeleteButton.isEnabled = selected
        let hasRecords = !HistoryStore.shared.records.isEmpty
        historyExportButton.isEnabled = hasRecords
        historyClearButton.isEnabled = hasRecords
    }
}

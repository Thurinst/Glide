import AppKit
import AVFoundation
import UniformTypeIdentifiers

/// 不拦截鼠标点击的标签：点击会透传给下层的输入框（用于输入区 / 输出区左上角的小标签和 placeholder）
private final class PassthroughLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// 主窗口：按原型 HTML 还原（p2k 分工 A）。左侧导航 216 固定，内容区
/// 页头 + 说明 + translate-wrap 卡片（历史 230 + pane）；窗口放大时
/// 内距保持、卡片随宽伸缩、文字换行，不拉伸不贴边。
/// 源语言与目标语言相同时自动走 AI 润色模式（需填 AI Key）。
/// 历史栏拖动分隔条：左右拖动调整历史宽度（200–320，默认 230）
private final class SplitterView: NSView {
    var onDrag: ((CGFloat) -> Void)?
    var onEnd: (() -> Void)?
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override func mouseDragged(with event: NSEvent) { onDrag?(event.deltaX) }
    override func mouseUp(with event: NSEvent) { onEnd?() }
}

/// 原型导航行：图标 20 盒（18 图形）+ 间距 10 + 13.5 字，行高 36、
/// 圆角 8、内距 10；选中 #0a84ff 蓝底白字半粗，hover 浅底；
/// 我的记忆红色角标显示真实待确认候选数，无则不显示；
/// 折叠为图标栏时只显图标（原型 @media 隐藏 lb/grp/cnt）。
private final class NavButton: NSButton {
    private let iconView = NSImageView()
    private let titleLabel = PassthroughLabel(labelWithString: "")
    private let badgeLabel = PassthroughLabel(labelWithString: "")
    private var isSelectedPage = false
    private var isHovered = false
    private var isCollapsed = false
    private var badgeCount = 0
    private var expandedConstraints: [NSLayoutConstraint] = []
    private var iconLeading: NSLayoutConstraint?
    private var iconCenterX: NSLayoutConstraint?

    init(page: SidebarPage, target: AnyObject?, action: Selector) {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(page.rawValue)
        self.target = target
        self.action = action
        title = ""
        toolTip = page.title
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 36).isActive = true

        iconView.image = NSImage(systemSymbolName: page.symbol,
                                 accessibilityDescription: page.title)
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(
            pointSize: 18, weight: .regular)
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.stringValue = page.title
        titleLabel.font = .systemFont(ofSize: 13.5)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.font = .systemFont(ofSize: 11, weight: .bold)
        badgeLabel.textColor = .white
        badgeLabel.alignment = .center
        badgeLabel.wantsLayer = true
        badgeLabel.layer?.cornerRadius = 9
        badgeLabel.layer?.masksToBounds = true
        badgeLabel.layer?.backgroundColor = NSColor.systemRed.cgColor
        badgeLabel.isHidden = true
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)
        addSubview(titleLabel)
        addSubview(badgeLabel)
        iconLeading = iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10)
        iconCenterX = iconView.centerXAnchor.constraint(equalTo: centerXAnchor)
        // 折叠时必须停用标题/角标约束：隐藏视图约束仍参与求解，
        // 否则 64 宽里塞不下会把图标压没（p2k 真机只剩蓝块）。
        expandedConstraints = [
            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: badgeLabel.leadingAnchor, constant: -8),
            badgeLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            badgeLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 18),
        ]
        NSLayoutConstraint.activate(expandedConstraints + [
            iconLeading!,
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 20),
            iconView.heightAnchor.constraint(equalToConstant: 20),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            badgeLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            badgeLabel.heightAnchor.constraint(equalToConstant: 18),
        ])
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview else { return nil }
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow],
            owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        applyColors()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    func update(selected: Bool, collapsed: Bool) {
        isSelectedPage = selected
        isCollapsed = collapsed
        titleLabel.isHidden = collapsed
        // 折叠：停用展开约束、图标居中；展开：全部恢复
        NSLayoutConstraint.deactivate(collapsed ? expandedConstraints : [iconCenterX!])
        NSLayoutConstraint.activate(collapsed ? [iconCenterX!] : expandedConstraints)
        iconLeading?.isActive = !collapsed
        refreshBadgeVisibility()
        applyColors()
    }

    func setBadge(count: Int) {
        badgeCount = count
        badgeLabel.stringValue = count > 99 ? " 99+ " : " \(count) "
        refreshBadgeVisibility()
    }

    private func refreshBadgeVisibility() {
        badgeLabel.isHidden = badgeCount <= 0 || isCollapsed
        // 选中行角标改半透明白（原型 button.on .cnt）
        badgeLabel.layer?.backgroundColor = (isSelectedPage
            ? NSColor.white.withAlphaComponent(0.3)
            : NSColor.systemRed).cgColor
    }

    private func applyColors() {
        if isSelectedPage {
            layer?.backgroundColor = DesignSystem.accent.cgColor
        } else if isHovered {
            layer?.backgroundColor = DesignSystem.hoverBackground.cgColor
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
        }
        let color: NSColor = isSelectedPage ? .white : DesignSystem.protoText
        iconView.contentTintColor = color
        titleLabel.textColor = color
        titleLabel.font = .systemFont(
            ofSize: 13.5, weight: isSelectedPage ? .semibold : .regular)
        refreshBadgeVisibility()
    }
}

/// 原型 .hist-item：hover / 选中同为 hover 底、圆角 8（不刷 accent）
private final class HistoryRowView: NSTableRowView {
    private var isHovered = false

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow],
            owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override func drawBackground(in dirtyRect: NSRect) {
        guard isSelected || isHovered else { return }
        DesignSystem.hoverBackground.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 1),
                     xRadius: 8, yRadius: 8).fill()
    }
}
final class MainWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSControlTextEditingDelegate, NSSearchFieldDelegate, NSTextViewDelegate {

    private let inputView = NSTextView()
    private let outputView = NSTextView()
    private let sourcePopup = NSPopUpButton()
    private let targetPopup = NSPopUpButton()
    private let statusLabel = DesignSystem.statusLabel()
    private let alternatesLabel = NSTextField(labelWithString: "")
    private let polishHintLabel = NSTextField(labelWithString: "")
    /// langbar 识别提示（识别为英文 → 译为中文）与底部引擎说明
    private let detectedLabel = NSTextField(labelWithString: "")
    private let engineHintLabel = NSTextField(labelWithString: "")
    /// 义项 chips / mem-hint / why-panel（真实记忆命中才显示）
    private let chipsStack = NSStackView()
    private let memHintView = DesignSystem.DynamicColorView()
    private let memHintLabel = NSTextField(labelWithString: "")
    private let whyPanel = DesignSystem.DynamicColorView()
    private let whyLabel = NSTextField(labelWithString: "")
    private let historyTable = NSTableView()
    private let searchField = NSSearchField()
    private let historyCountLabel = NSTextField(labelWithString: "")
    private let inputPlaceholderLabel = PassthroughLabel(labelWithString: "输入要翻译的文字…")
    private let outputPlaceholderLabel = PassthroughLabel(labelWithString: "输入译文，会自动翻回原文…")
    /// 主操作按钮（原型 .btn.primary），buildUI 里用 DesignSystem.protoButton 生成
    private var translateButton: NSButton!
    private lazy var historyWidthConstraint: NSLayoutConstraint = {
        // 原型历史宽 230；splitter 拖动范围 200–320，拖过的值记住
        let saved = UserDefaults.standard.double(forKey: "historyPanelWidthV2")
        let w = saved >= 200 && saved <= 320 ? saved : 230
        return NSLayoutConstraint(item: NSView(), attribute: .width, relatedBy: .equal, toItem: nil, attribute: .notAnAttribute, multiplier: 1, constant: w)
    }()
    /// 次要操作按钮（提为属性，供禁用态管理）
    private var copyButton: NSButton!
    private var speakSourceButton: NSButton!
    private var speakButton: NSButton!
    private var favoriteButton: NSButton!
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
    private var translatePage = DesignSystem.DynamicColorView()
    private var navButtons: [SidebarPage: NavButton] = [:]
    private var navGroupRows: [NSView] = []
    private var navCollapsed = false
    private var navStackView: NSStackView?
    private var navViewsOrder: [NSView] = []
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

        // ---- 历史栏（原型 .hist：230 宽、sidebar 底、padding 14、右边框）----
        let sidebarView = DesignSystem.DynamicColorView()
        sidebarView.wantsLayer = true
        sidebarView.dynamicBackground = DesignSystem.sidebarBackground
        sidebarView.translatesAutoresizingMaskIntoConstraints = false

        searchField.placeholderString = "搜索历史记录…"
        searchField.font = .systemFont(ofSize: 13)
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.heightAnchor.constraint(equalToConstant: 30).isActive = true

        let historyColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("HistoryColumn"))
        historyColumn.width = 160; historyColumn.minWidth = 80; historyColumn.maxWidth = 10000
        historyTable.addTableColumn(historyColumn)
        DesignSystem.configureTable(historyTable)
        historyTable.headerView = nil
        historyTable.rowHeight = 54
        historyTable.intercellSpacing = NSSize(width: 0, height: 0)
        historyTable.selectionHighlightStyle = .none
        historyTable.style = .plain
        historyTable.backgroundColor = .clear
        historyTable.delegate = self
        historyTable.dataSource = self
        historyTable.target = self
        historyTable.doubleAction = #selector(historyDoubleClicked)
        let tableScroll = NSScrollView()
        tableScroll.documentView = historyTable
        DesignSystem.configureScrollView(tableScroll, bottomInset: 8)
        tableScroll.borderType = .noBorder
        tableScroll.drawsBackground = false
        tableScroll.translatesAutoresizingMaskIntoConstraints = false

        // 历史空状态：图标 + 标题 + 副标题，居中覆盖在列表区；有记录时隐藏
        historyEmptyIcon.image = NSImage(systemSymbolName: "clock", accessibilityDescription: "暂无记录")
        historyEmptyIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 28, weight: .regular)
        historyEmptyIcon.contentTintColor = DesignSystem.faintText
        historyEmptyIcon.translatesAutoresizingMaskIntoConstraints = false
        historyEmptyTitleLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
        historyEmptyTitleLabel.textColor = DesignSystem.protoText
        historyEmptyTitleLabel.alignment = .center
        historyEmptyTitleLabel.lineBreakMode = .byWordWrapping
        historyEmptyTitleLabel.usesSingleLineMode = false
        historyEmptyTitleLabel.cell?.wraps = true
        historyEmptyTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        historyEmptyTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        historyEmptySubtitleLabel.font = .systemFont(ofSize: 12.5)
        historyEmptySubtitleLabel.textColor = DesignSystem.mutedText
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

        // 历史底部工具栏：收藏 / 朗读 / 复制 / 删除 / 导出 / 清空，
        // 删除与清空原位保留，点击弹确认弹窗（GuardedDeleteButton）
        historyFavButton = DesignSystem.iconButton(symbol: "star", tooltip: "收藏", target: self, action: #selector(toggleFavoriteSelected))
        historySpeakButton = DesignSystem.iconButton(symbol: "speaker.wave.2", tooltip: "朗读", target: self, action: #selector(speakSelectedHistory))
        historyCopyButton = DesignSystem.iconButton(symbol: "doc.on.doc", tooltip: "复制", target: self, action: #selector(copySelectedHistory))
        historyDeleteButton = GuardedDeleteButton(title: "删除", symbol: "trash")
        historyDeleteButton.onConfirm = { [weak self] in self?.deleteSelected() }
        historyDeleteButton.onStateHint = { [weak self] hint in
            self?.setStatus(hint, isError: true)
        }
        historyExportButton = DesignSystem.iconButton(symbol: "square.and.arrow.up", tooltip: "导出", target: self, action: #selector(showExportMenu(_:)))
        historyClearButton = GuardedDeleteButton(title: "清空", symbol: "xmark.circle")
        historyClearButton.onConfirm = { [weak self] in self?.clearHistory() }
        historyClearButton.onStateHint = { [weak self] hint in
            self?.setStatus(hint, isError: true)
        }
        for guarded in [historyDeleteButton!, historyClearButton!] {
            guarded.imagePosition = .imageOnly
            guarded.title = ""
            guarded.widthAnchor.constraint(equalToConstant: 28).isActive = true
            guarded.heightAnchor.constraint(equalToConstant: 28).isActive = true
        }
        historyDeleteButton.toolTip = "删除"
        historyClearButton.toolTip = "清空"
        let historyToolbar = NSStackView(views: [historyFavButton, historySpeakButton, historyCopyButton, historyDeleteButton, historyExportButton, historyClearButton])
        historyToolbar.orientation = .horizontal
        historyToolbar.alignment = .centerY
        historyToolbar.distribution = .equalSpacing
        historyToolbar.spacing = 6
        historyToolbar.translatesAutoresizingMaskIntoConstraints = false

        // 原型历史底部行：共 N 条 · ☆收藏 ♪朗读 ⧉复制（N 为真实总条数）
        historyCountLabel.font = .systemFont(ofSize: 12.5)
        historyCountLabel.textColor = DesignSystem.faintText
        historyCountLabel.lineBreakMode = .byTruncatingTail
        historyCountLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        historyCountLabel.translatesAutoresizingMaskIntoConstraints = false

        let historyStack = NSStackView(views: [searchField, tableScroll, historyToolbar, historyCountLabel])
        historyStack.orientation = .vertical
        historyStack.alignment = .leading
        historyStack.spacing = 8
        historyStack.translatesAutoresizingMaskIntoConstraints = false
        historyStack.setCustomSpacing(10, after: searchField)
        historyStack.setCustomSpacing(12, after: tableScroll)
        historyStack.setCustomSpacing(6, after: historyToolbar)
        sidebarView.addSubview(historyStack)
        sidebarView.addSubview(historyEmptyView)
        NSLayoutConstraint.activate([
            historyStack.topAnchor.constraint(equalTo: sidebarView.topAnchor, constant: 14),
            historyStack.leadingAnchor.constraint(equalTo: sidebarView.leadingAnchor, constant: 14),
            historyStack.trailingAnchor.constraint(equalTo: sidebarView.trailingAnchor, constant: -14),
            historyStack.bottomAnchor.constraint(equalTo: sidebarView.bottomAnchor, constant: -14),
            searchField.widthAnchor.constraint(equalTo: historyStack.widthAnchor),
            tableScroll.widthAnchor.constraint(equalTo: historyStack.widthAnchor),
            historyToolbar.widthAnchor.constraint(equalTo: historyStack.widthAnchor),
            historyCountLabel.widthAnchor.constraint(equalTo: historyStack.widthAnchor),
            historyEmptyView.centerXAnchor.constraint(equalTo: tableScroll.centerXAnchor),
            historyEmptyView.centerYAnchor.constraint(equalTo: tableScroll.centerYAnchor),
            historyEmptyView.widthAnchor.constraint(lessThanOrEqualTo: tableScroll.widthAnchor, constant: -DesignSystem.space16),
            historyEmptyTitleLabel.widthAnchor.constraint(equalTo: historyEmptyView.widthAnchor),
            historyEmptySubtitleLabel.widthAnchor.constraint(equalTo: historyEmptyView.widthAnchor),
        ])
        tableScroll.setContentHuggingPriority(.defaultLow, for: .vertical)

        // ---- 右侧 pane（原型 .pane：padding 18/20）----
        sourcePopup.addItems(withTitles: ["自动检测", "英文", "中文"])
        let savedSource = TranslateSettings.shared.fixedSource
        sourcePopup.selectItem(at: savedSource == "en" ? 1 : (savedSource == "zh" ? 2 : 0))
        sourcePopup.target = self
        sourcePopup.action = #selector(languageChanged)
        sourcePopup.font = .systemFont(ofSize: 13)
        targetPopup.addItems(withTitles: ["中文", "英文"])
        targetPopup.selectItem(at: 0)
        targetPopup.target = self
        targetPopup.action = #selector(languageChanged)
        targetPopup.font = .systemFont(ofSize: 13)
        for popup in [sourcePopup, targetPopup] {
            popup.translatesAutoresizingMaskIntoConstraints = false
            popup.heightAnchor.constraint(equalToConstant: 28).isActive = true
            popup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let swapButton = NSButton(title: "⇄", target: self, action: #selector(swapLanguages))
        swapButton.bezelStyle = .circular
        swapButton.font = .systemFont(ofSize: 14)
        swapButton.toolTip = "交换方向"
        swapButton.translatesAutoresizingMaskIntoConstraints = false
        swapButton.widthAnchor.constraint(equalToConstant: 30).isActive = true
        swapButton.heightAnchor.constraint(equalToConstant: 30).isActive = true
        detectedLabel.font = .systemFont(ofSize: 12.5)
        detectedLabel.textColor = DesignSystem.faintText
        detectedLabel.lineBreakMode = .byTruncatingTail
        detectedLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detectedLabel.translatesAutoresizingMaskIntoConstraints = false
        let langSpacer = NSView()
        langSpacer.translatesAutoresizingMaskIntoConstraints = false
        langSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let langRow = NSStackView(views: [sourcePopup, swapButton, targetPopup, detectedLabel, langSpacer])
        langRow.orientation = .horizontal
        langRow.alignment = .centerY
        langRow.spacing = 10
        langRow.translatesAutoresizingMaskIntoConstraints = false

        // 原文 / 译文：19pt、行高 1.5、无边框透明、无小标题（原型 .src/.dst）
        styleProtoTextView(inputView)
        inputView.allowsUndo = true
        inputView.delegate = self
        let inputScroll = NSScrollView()
        inputScroll.documentView = inputView
        DesignSystem.configureScrollView(inputScroll, bottomInset: 0)
        inputScroll.borderType = .noBorder
        inputScroll.drawsBackground = false
        inputScroll.translatesAutoresizingMaskIntoConstraints = false
        inputPlaceholderLabel.font = .systemFont(ofSize: 19)
        inputPlaceholderLabel.textColor = DesignSystem.placeholderText
        inputPlaceholderLabel.translatesAutoresizingMaskIntoConstraints = false
        inputScroll.addSubview(inputPlaceholderLabel)
        NSLayoutConstraint.activate([
            inputPlaceholderLabel.topAnchor.constraint(equalTo: inputScroll.topAnchor, constant: 4),
            inputPlaceholderLabel.leadingAnchor.constraint(equalTo: inputScroll.leadingAnchor, constant: 2),
            inputPlaceholderLabel.trailingAnchor.constraint(lessThanOrEqualTo: inputScroll.trailingAnchor, constant: -2),
        ])
        inputPlaceholderLabel.lineBreakMode = .byTruncatingTail
        inputPlaceholderLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let fieldDivider = NSBox()
        fieldDivider.boxType = .separator
        fieldDivider.translatesAutoresizingMaskIntoConstraints = false

        styleProtoTextView(outputView)
        outputView.isEditable = true
        outputView.isSelectable = true
        outputView.delegate = self
        let outputScroll = NSScrollView()
        outputScroll.documentView = outputView
        DesignSystem.configureScrollView(outputScroll, bottomInset: 0)
        outputScroll.borderType = .noBorder
        outputScroll.drawsBackground = false
        outputScroll.translatesAutoresizingMaskIntoConstraints = false
        outputPlaceholderLabel.font = .systemFont(ofSize: 19)
        outputPlaceholderLabel.textColor = DesignSystem.placeholderText
        outputPlaceholderLabel.translatesAutoresizingMaskIntoConstraints = false
        outputScroll.addSubview(outputPlaceholderLabel)
        NSLayoutConstraint.activate([
            outputPlaceholderLabel.topAnchor.constraint(equalTo: outputScroll.topAnchor, constant: 4),
            outputPlaceholderLabel.leadingAnchor.constraint(equalTo: outputScroll.leadingAnchor, constant: 2),
            outputPlaceholderLabel.trailingAnchor.constraint(lessThanOrEqualTo: outputScroll.trailingAnchor, constant: -2),
        ])
        outputPlaceholderLabel.lineBreakMode = .byTruncatingTail
        outputPlaceholderLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        polishHintLabel.font = .systemFont(ofSize: 12.5)
        polishHintLabel.textColor = DesignSystem.accent
        polishHintLabel.lineBreakMode = .byWordWrapping
        polishHintLabel.usesSingleLineMode = false
        polishHintLabel.cell?.wraps = true
        polishHintLabel.maximumNumberOfLines = 0
        polishHintLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        polishHintLabel.translatesAutoresizingMaskIntoConstraints = false

        // 义项 chips：仅真实记忆命中时出现（首条 accent，其余真实命中词条）
        chipsStack.orientation = .horizontal
        chipsStack.alignment = .centerY
        chipsStack.spacing = 8
        chipsStack.translatesAutoresizingMaskIntoConstraints = false
        chipsStack.isHidden = true

        // mem-hint 蓝框：真实记忆命中才显示，无命中不编造
        memHintView.wantsLayer = true
        memHintView.dynamicBackground = DesignSystem.accent.withAlphaComponent(0.1)
        memHintView.dynamicBorder = DesignSystem.accent.withAlphaComponent(0.3)
        memHintView.layer?.borderWidth = 1
        memHintView.layer?.cornerRadius = 9
        memHintView.layer?.masksToBounds = true
        memHintView.translatesAutoresizingMaskIntoConstraints = false
        memHintView.isHidden = true
        let memIcon = NSImageView(image: NSImage(systemSymbolName: "sparkles", accessibilityDescription: "记忆") ?? NSImage())
        memIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 18, weight: .regular)
        memIcon.contentTintColor = DesignSystem.accent
        memIcon.translatesAutoresizingMaskIntoConstraints = false
        memIcon.widthAnchor.constraint(equalToConstant: 20).isActive = true
        memIcon.heightAnchor.constraint(equalToConstant: 20).isActive = true
        let memTitle = DesignSystem.truncatingLabel("按你的记忆译的", font: .systemFont(ofSize: 13, weight: .bold), color: DesignSystem.protoText)
        let memBadge = DesignSystem.badge("记忆影响翻译")
        let memTitleRow = NSStackView(views: [memTitle, memBadge])
        memTitleRow.orientation = .horizontal
        memTitleRow.alignment = .centerY
        memTitleRow.spacing = 7
        memTitleRow.translatesAutoresizingMaskIntoConstraints = false
        memHintLabel.font = .systemFont(ofSize: 13)
        memHintLabel.textColor = DesignSystem.mutedText
        memHintLabel.lineBreakMode = .byWordWrapping
        memHintLabel.usesSingleLineMode = false
        memHintLabel.cell?.wraps = true
        memHintLabel.maximumNumberOfLines = 0
        memHintLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        memHintLabel.translatesAutoresizingMaskIntoConstraints = false
        let memTextStack = NSStackView(views: [memTitleRow, memHintLabel])
        memTextStack.orientation = .vertical
        memTextStack.alignment = .leading
        memTextStack.spacing = 2
        memTextStack.translatesAutoresizingMaskIntoConstraints = false
        memTextStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let whyButton = DesignSystem.protoButton("为什么这样译", small: true, target: self, action: #selector(toggleWhyPanel))
        let fixButton = DesignSystem.protoButton("不对，改一下", small: true, target: self, action: #selector(teachCorrection))
        for b in [whyButton, fixButton] {
            b.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            b.cell?.lineBreakMode = .byTruncatingTail
        }
        let memRow = NSStackView(views: [memIcon, memTextStack, whyButton, fixButton])
        memRow.orientation = .horizontal
        memRow.alignment = .top
        memRow.spacing = 10
        memRow.translatesAutoresizingMaskIntoConstraints = false
        memHintView.addSubview(memRow)
        NSLayoutConstraint.activate([
            memRow.topAnchor.constraint(equalTo: memHintView.topAnchor, constant: 12),
            memRow.leadingAnchor.constraint(equalTo: memHintView.leadingAnchor, constant: 14),
            memRow.trailingAnchor.constraint(equalTo: memHintView.trailingAnchor, constant: -14),
            memRow.bottomAnchor.constraint(equalTo: memHintView.bottomAnchor, constant: -12),
            memHintLabel.widthAnchor.constraint(equalTo: memTextStack.widthAnchor),
        ])

        // why-panel：点「为什么这样译」展开，内容只陈述真实命中与当前偏好
        whyPanel.wantsLayer = true
        whyPanel.dynamicBackground = DesignSystem.card2Background
        whyPanel.dynamicBorder = DesignSystem.protoBorder
        whyPanel.layer?.borderWidth = 1
        whyPanel.layer?.cornerRadius = 9
        whyPanel.layer?.masksToBounds = true
        whyPanel.translatesAutoresizingMaskIntoConstraints = false
        whyPanel.isHidden = true
        whyLabel.font = .systemFont(ofSize: 13)
        whyLabel.textColor = DesignSystem.protoText
        whyLabel.lineBreakMode = .byWordWrapping
        whyLabel.usesSingleLineMode = false
        whyLabel.cell?.wraps = true
        whyLabel.maximumNumberOfLines = 0
        whyLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        whyLabel.translatesAutoresizingMaskIntoConstraints = false
        whyPanel.addSubview(whyLabel)
        NSLayoutConstraint.activate([
            whyLabel.topAnchor.constraint(equalTo: whyPanel.topAnchor, constant: 14),
            whyLabel.leadingAnchor.constraint(equalTo: whyPanel.leadingAnchor, constant: 16),
            whyLabel.trailingAnchor.constraint(equalTo: whyPanel.trailingAnchor, constant: -16),
            whyLabel.bottomAnchor.constraint(equalTo: whyPanel.bottomAnchor, constant: -14),
        ])

        // 多引擎对照：平时隐藏，有其他引擎结果时才出现
        alternatesLabel.font = .systemFont(ofSize: 12.5)
        alternatesLabel.textColor = DesignSystem.mutedText
        alternatesLabel.lineBreakMode = .byWordWrapping
        alternatesLabel.usesSingleLineMode = false
        alternatesLabel.cell?.wraps = true
        alternatesLabel.maximumNumberOfLines = 0
        alternatesLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        alternatesLabel.isHidden = true
        alternatesLabel.translatesAutoresizingMaskIntoConstraints = false

        // 操作行（原型 .actions）：翻译 primary / 朗读原文 / 朗读译文 / 复制译文 / 收藏，
        // 纠正译法入口保留在行尾
        translateButton = DesignSystem.protoButton("翻译", primary: true, target: self, action: #selector(doTranslate))
        translateButton.keyEquivalent = "\r"
        translateButton.toolTip = "输入停顿或按回车会自动翻译；此按钮仅在自动翻译失败时手动重试，不是必经步骤"
        speakSourceButton = DesignSystem.protoButton("朗读原文", target: self, action: #selector(speakSource))
        speakButton = DesignSystem.protoButton("朗读译文", target: self, action: #selector(speakOutput))
        copyButton = DesignSystem.protoButton("复制译文", target: self, action: #selector(copyOutput))
        favoriteButton = DesignSystem.protoButton("收藏", target: self, action: #selector(toggleFavoriteCurrent))
        teachButton = DesignSystem.protoButton("纠正译法", target: self, action: #selector(teachCorrection))
        let symbolFor: [(NSButton, String)] = [
            (speakSourceButton, "speaker.wave.2"), (speakButton, "speaker.wave.2"),
            (copyButton, "doc.on.doc"), (favoriteButton, "star"),
            (teachButton, "pencil"),
        ]
        for (button, symbol) in symbolFor {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: button.title)
            button.imagePosition = .imageLeading
            button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        }
        for button in [translateButton!, speakSourceButton!, speakButton!, copyButton!, favoriteButton!, teachButton!] {
            button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            button.cell?.lineBreakMode = .byTruncatingTail
        }
        let actionSpacer = NSView()
        actionSpacer.translatesAutoresizingMaskIntoConstraints = false
        actionSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let actionRow = NSStackView(views: [translateButton, speakSourceButton, speakButton, copyButton, favoriteButton, actionSpacer, teachButton])
        actionRow.orientation = .horizontal
        actionRow.alignment = .centerY
        actionRow.spacing = 8
        actionRow.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = .systemFont(ofSize: 12.5)
        statusLabel.textColor = DesignSystem.mutedText
        translateSpinner.style = .spinning
        translateSpinner.controlSize = .small
        translateSpinner.translatesAutoresizingMaskIntoConstraints = false
        translateSpinner.isDisplayedWhenStopped = false
        let statusRow = NSStackView(views: [translateSpinner, statusLabel])
        statusRow.orientation = .horizontal
        statusRow.alignment = .centerY
        statusRow.spacing = 6
        statusRow.translatesAutoresizingMaskIntoConstraints = false

        engineHintLabel.font = .systemFont(ofSize: 12.5)
        engineHintLabel.textColor = DesignSystem.faintText
        engineHintLabel.lineBreakMode = .byTruncatingTail
        engineHintLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        engineHintLabel.translatesAutoresizingMaskIntoConstraints = false

        let paneStack = NSStackView(views: [langRow, polishHintLabel, inputScroll, fieldDivider, outputScroll, chipsStack, memHintView, whyPanel, alternatesLabel, actionRow, statusRow, engineHintLabel])
        paneStack.orientation = .vertical
        paneStack.alignment = .leading
        paneStack.spacing = 8
        paneStack.translatesAutoresizingMaskIntoConstraints = false
        paneStack.setCustomSpacing(14, after: langRow)
        paneStack.setCustomSpacing(4, after: polishHintLabel)
        paneStack.setCustomSpacing(14, after: inputScroll)
        paneStack.setCustomSpacing(14, after: fieldDivider)
        paneStack.setCustomSpacing(8, after: outputScroll)
        paneStack.setCustomSpacing(14, after: chipsStack)
        paneStack.setCustomSpacing(12, after: memHintView)
        paneStack.setCustomSpacing(12, after: whyPanel)
        paneStack.setCustomSpacing(16, after: alternatesLabel)
        paneStack.setCustomSpacing(8, after: actionRow)
        paneStack.setCustomSpacing(4, after: statusRow)

        let paneView = NSView()
        paneView.translatesAutoresizingMaskIntoConstraints = false
        paneView.addSubview(paneStack)
        NSLayoutConstraint.activate([
            paneStack.topAnchor.constraint(equalTo: paneView.topAnchor, constant: 18),
            paneStack.leadingAnchor.constraint(equalTo: paneView.leadingAnchor, constant: 20),
            paneStack.trailingAnchor.constraint(equalTo: paneView.trailingAnchor, constant: -20),
            paneStack.bottomAnchor.constraint(equalTo: paneView.bottomAnchor, constant: -18),
            langRow.widthAnchor.constraint(equalTo: paneStack.widthAnchor),
            polishHintLabel.widthAnchor.constraint(equalTo: paneStack.widthAnchor),
            inputScroll.widthAnchor.constraint(equalTo: paneStack.widthAnchor),
            outputScroll.widthAnchor.constraint(equalTo: paneStack.widthAnchor),
            fieldDivider.widthAnchor.constraint(equalTo: paneStack.widthAnchor),
            chipsStack.widthAnchor.constraint(lessThanOrEqualTo: paneStack.widthAnchor),
            memHintView.widthAnchor.constraint(equalTo: paneStack.widthAnchor),
            whyPanel.widthAnchor.constraint(equalTo: paneStack.widthAnchor),
            alternatesLabel.widthAnchor.constraint(equalTo: paneStack.widthAnchor),
            actionRow.widthAnchor.constraint(equalTo: paneStack.widthAnchor),
            statusRow.widthAnchor.constraint(equalTo: paneStack.widthAnchor),
            engineHintLabel.widthAnchor.constraint(equalTo: paneStack.widthAnchor),
            inputScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 48),
            outputScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 48),
        ])
        let equalHeights = inputScroll.heightAnchor.constraint(equalTo: outputScroll.heightAnchor)
        equalHeights.priority = .defaultLow
        equalHeights.isActive = true
        inputScroll.setContentHuggingPriority(.defaultLow, for: .vertical)
        outputScroll.setContentHuggingPriority(.defaultLow, for: .vertical)

        // ---- translate-wrap 卡片：14 圆角、1 边框、card 底，历史 + pane ----
        let card = DesignSystem.DynamicColorView()
        card.wantsLayer = true
        card.dynamicBackground = DesignSystem.cardBackground
        card.dynamicBorder = DesignSystem.protoBorder
        card.layer?.borderWidth = 1
        card.layer?.cornerRadius = 14
        card.layer?.masksToBounds = true
        card.translatesAutoresizingMaskIntoConstraints = false
        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(sidebarView)
        card.addSubview(divider)
        card.addSubview(paneView)
        historyWidthConstraint = sidebarView.widthAnchor.constraint(equalToConstant: historyWidthConstraint.constant)
        let splitter = SplitterView()
        splitter.translatesAutoresizingMaskIntoConstraints = false
        splitter.onDrag = { [weak self] dx in
            guard let self else { return }
            self.historyWidthConstraint.constant = min(320, max(200, self.historyWidthConstraint.constant + dx))
        }
        splitter.onEnd = { [weak self] in
            guard let self else { return }
            UserDefaults.standard.set(Double(self.historyWidthConstraint.constant), forKey: "historyPanelWidthV2")
        }
        card.addSubview(splitter)
        NSLayoutConstraint.activate([
            sidebarView.topAnchor.constraint(equalTo: card.topAnchor),
            sidebarView.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            sidebarView.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            historyWidthConstraint,
            divider.topAnchor.constraint(equalTo: card.topAnchor),
            divider.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            divider.leadingAnchor.constraint(equalTo: sidebarView.trailingAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),
            paneView.topAnchor.constraint(equalTo: card.topAnchor),
            paneView.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            paneView.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            paneView.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            splitter.topAnchor.constraint(equalTo: card.topAnchor),
            splitter.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            splitter.leadingAnchor.constraint(equalTo: sidebarView.trailingAnchor, constant: -4),
            splitter.widthAnchor.constraint(equalToConstant: 9),
        ])

        // ---- 页头 + 说明 + 卡片（原型 main padding 26/30）----
        translatePage.wantsLayer = true
        translatePage.dynamicBackground = DesignSystem.windowBackground
        translatePage.translatesAutoresizingMaskIntoConstraints = false
        let logo = NSImageView(image: NSApp.applicationIconImage)
        logo.imageScaling = .scaleProportionallyUpOrDown
        logo.wantsLayer = true
        logo.layer?.cornerRadius = 8
        logo.layer?.masksToBounds = true
        logo.translatesAutoresizingMaskIntoConstraints = false
        logo.widthAnchor.constraint(equalToConstant: 30).isActive = true
        logo.heightAnchor.constraint(equalToConstant: 30).isActive = true
        let pageTitle = DesignSystem.pageTitle("主窗口")
        pageTitle.textColor = DesignSystem.protoText
        let headerRow = NSStackView(views: [logo, pageTitle, DesignSystem.badge("已实现")])
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 10
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        let pageDesc = DesignSystem.pageDescription("打开即译：自动识别语言、永不出现中译中 / 英译英。记忆命中时，这里会把「为什么这样译」讲清楚。")
        pageDesc.textColor = DesignSystem.mutedText
        let pageStack = NSStackView(views: [headerRow, pageDesc, card])
        pageStack.orientation = .vertical
        pageStack.alignment = .leading
        pageStack.spacing = 4
        pageStack.translatesAutoresizingMaskIntoConstraints = false
        pageStack.setCustomSpacing(22, after: pageDesc)
        translatePage.addSubview(pageStack)
        NSLayoutConstraint.activate([
            pageStack.topAnchor.constraint(equalTo: translatePage.topAnchor, constant: 26),
            pageStack.leadingAnchor.constraint(equalTo: translatePage.leadingAnchor, constant: 30),
            pageStack.trailingAnchor.constraint(equalTo: translatePage.trailingAnchor, constant: -30),
            pageStack.bottomAnchor.constraint(equalTo: translatePage.bottomAnchor, constant: -26),
            pageDesc.widthAnchor.constraint(equalTo: pageStack.widthAnchor),
            card.widthAnchor.constraint(equalTo: pageStack.widthAnchor),
        ])
        card.setContentHuggingPriority(.defaultLow, for: .vertical)

        buildShell(content: content)
        updateDetectedHint()
        updateEngineHint()

        // 历史记录变化（划词新增 / 清空 / 收藏 / 删除）后实时刷新列表
        NotificationCenter.default.addObserver(self, selector: #selector(historyStoreDidChange), name: HistoryStore.didChangeNotification, object: nil)
    }


    /// 原型 .src/.dst：19pt、行高 1.5、无边框透明，文字随容器宽换行
    private func styleProtoTextView(_ view: NSTextView) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = 1.5
        view.font = .systemFont(ofSize: 19)
        view.textColor = DesignSystem.protoText
        view.isRichText = false
        view.defaultParagraphStyle = paragraph
        view.typingAttributes = [
            .font: NSFont.systemFont(ofSize: 19),
            .foregroundColor: DesignSystem.protoText,
            .paragraphStyle: paragraph,
        ]
        view.textContainerInset = NSSize(width: 2, height: 4)
        DesignSystem.configureWrappingTextView(view)
        view.drawsBackground = false
        view.backgroundColor = .clear
    }

    /// langbar 识别提示：按真实识别与方向解析显示，不写死
    private func updateDetectedHint() {
        let text = inputView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            let target = selectedTarget() == "en" ? "英文" : "中文"
            detectedLabel.stringValue = "自动识别 → 译为\(target)"
            return
        }
        let detected = TranslationService.shared.detectLanguage(of: text)
        let direction = LanguageDirection.resolve(
            detected: detected, preferredSource: selectedSource(),
            preferredTarget: selectedTarget())
        if direction.isPolish {
            detectedLabel.stringValue = "识别为\(detected == "zh" ? "中文" : "英文") → 润色"
        } else {
            detectedLabel.stringValue =
                "识别为\(detected == "zh" ? "中文" : "英文") → 译为\(direction.target == "en" ? "英文" : "中文")"
        }
    }

    /// 底部引擎说明：写当前真实引擎，不冒充 AI 大模型
    private func updateEngineHint() {
        engineHintLabel.stringValue =
            "\(TranslateSettings.shared.engine.displayName) · 输入停顿自动翻译，与手动点击只计一次"
    }

    /// chips + mem-hint：仅真实记忆命中时显示，无命中整区隐藏不编造
    private func setMemoryHints(_ hints: [MemoryHint], explanation: String?) {
        for view in chipsStack.arrangedSubviews {
            chipsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for (index, hint) in hints.prefix(4).enumerated() {
            let text = index == 0
                ? "\(hint.term) → \(hint.translation) · 优先（你的记忆）"
                : "\(hint.term) → \(hint.translation)"
            let chip = DesignSystem.chip(text, accentChip: index == 0)
            chip.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            chip.lineBreakMode = .byTruncatingTail
            chipsStack.addArrangedSubview(chip)
        }
        chipsStack.isHidden = hints.isEmpty
        let detail = (explanation ?? "")
            .replacingOccurrences(of: "为什么这样译：", with: "")
        memHintLabel.stringValue = detail
        memHintView.isHidden = hints.isEmpty || detail.isEmpty
        whyPanel.isHidden = true
        if !hints.isEmpty {
            var lines: [String] = ["为什么这样译"]
            for (index, hint) in hints.prefix(3).enumerated() {
                let domain = hint.domain.isEmpty ? "" : "（\(hint.domain) 语境）"
                let source = hint.source == "correction" ? "你指定" : "你确认"
                lines.append("\(index + 1). 你的记忆：「\(hint.term) → \(hint.translation)」\(domain)由\(source)，本次优先采用。")
            }
            lines.append("Wuglow 的灵魂：\(SoulPreferences.current.previewText)。")
            lines.append("产品身份：推断不冒充事实，未经你确认的候选不会压过你的译法。")
            whyLabel.stringValue = lines.joined(separator: "\n")
        }
    }

    @objc private func toggleWhyPanel() {
        whyPanel.isHidden.toggle()
    }

    /// 当前原文对应的历史记录（收藏按钮的数据源，去重后只一条）
    private func currentHistoryRecord() -> HistoryRecord? {
        let source = inputView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { return nil }
        return HistoryStore.shared.records.first { $0.source == source }
    }

    @objc private func toggleFavoriteCurrent() {
        guard let record = currentHistoryRecord() else { return }
        HistoryStore.shared.toggleFavorite(id: record.id)
        reloadHistory()
        let nowFavorite = HistoryStore.shared.records
            .first { $0.id == record.id }?.favorite ?? false
        setStatus(nowFavorite ? "已收藏" : "已取消收藏")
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
        // 原型 nav.side：宽 216 固定、padding 16/12、sidebar 底、右边框
        let nav = DesignSystem.DynamicColorView()
        nav.wantsLayer = true
        nav.dynamicBackground = DesignSystem.sidebarBackground
        nav.onAppearanceChange = { [weak self] in
            self?.updateNavSelection()
        }
        nav.translatesAutoresizingMaskIntoConstraints = false
        // 导航宽不可被内容页撑改：内容过宽只能在内容区内压缩/换行，
        // 求解器不得拿导航宽度找补（p2k 点记忆页导航变窄且不恢复）。
        nav.setContentCompressionResistancePriority(.required, for: .horizontal)
        nav.setContentHuggingPriority(.required, for: .horizontal)
        pageContainer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pageContainer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        var navViews: [NSView] = []
        // 原型导航分组：翻译 / 统计 / AI 个性化 / 设置
        let groupOf: [SidebarPage: String] = [.translate: "翻译", .statistics: "统计", .memory: "AI 个性化", .settings: "设置"]
        for page in SidebarPage.allCases {
            if let g = groupOf[page] {
                // 分组标题：11 粗体 faint、字距 0.8、左内距 10（原型 .grp）
                let group = DesignSystem.truncatingLabel(
                    g, font: .systemFont(ofSize: 11, weight: .bold),
                    color: DesignSystem.faintText)
                group.attributedStringValue = NSAttributedString(
                    string: g,
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 11, weight: .bold),
                        .foregroundColor: DesignSystem.faintText,
                        .kern: 0.8,
                    ])
                let groupRow = NSView()
                groupRow.translatesAutoresizingMaskIntoConstraints = false
                groupRow.addSubview(group)
                NSLayoutConstraint.activate([
                    group.leadingAnchor.constraint(equalTo: groupRow.leadingAnchor, constant: 10),
                    group.topAnchor.constraint(equalTo: groupRow.topAnchor),
                    group.bottomAnchor.constraint(equalTo: groupRow.bottomAnchor),
                    group.trailingAnchor.constraint(lessThanOrEqualTo: groupRow.trailingAnchor),
                ])
                navGroupRows.append(groupRow)
                navViews.append(groupRow)
            }
            let button = NavButton(page: page, target: self,
                                   action: #selector(navTapped(_:)))
            navButtons[page] = button
            navViews.append(button)
        }
        navViewsOrder = navViews
        let navStack = NSStackView(views: navViews)
        navStackView = navStack
        navStack.orientation = .vertical
        navStack.alignment = .leading
        navStack.spacing = 2
        navStack.translatesAutoresizingMaskIntoConstraints = false
        // 分组留白：组前 14、组后 6（原型 .grp margin 14/6，首组贴顶）
        for (index, view) in navViews.enumerated() {
            if navGroupRows.contains(where: { $0 === view }) {
                navStack.setCustomSpacing(6, after: view)
                if index > 0 {
                    navStack.setCustomSpacing(14, after: navViews[index - 1])
                }
            }
        }
        nav.addSubview(navStack)
        for view in navViews {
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
            // padding 16/12；首组 margin-top 2 并入顶部
            navStack.topAnchor.constraint(
                equalTo: nav.topAnchor, constant: 18),
            navStack.leadingAnchor.constraint(
                equalTo: nav.leadingAnchor, constant: 12),
            navStack.trailingAnchor.constraint(
                equalTo: nav.trailingAnchor, constant: -12),
            navStack.bottomAnchor.constraint(
                lessThanOrEqualTo: nav.bottomAnchor, constant: -16),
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

    /// 窄窗侧边栏收为 64 图标栏（原型 @media），宽窗恢复 216 图标+文字
    private func applySidebarCollapse() {
        guard let width = window?.frame.width else { return }
        let target = SidebarPage.sidebarWidth(windowWidth: width)
        navSidebarWidth?.constant = target
        navCollapsed = target == SidebarPage.collapsedWidth
        for row in navGroupRows { row.isHidden = navCollapsed }
        // 折叠时分组留白一并收起，图标行保持原型 gap 2
        if let stack = navStackView {
            for (index, view) in navViewsOrder.enumerated() {
                if navCollapsed {
                    stack.setCustomSpacing(2, after: view)
                } else if navGroupRows.contains(where: { $0 === view }) {
                    stack.setCustomSpacing(6, after: view)
                    if index > 0 {
                        stack.setCustomSpacing(14, after: navViewsOrder[index - 1])
                    }
                }
            }
        }
        updateNavSelection()
    }

    private func updateNavSelection() {
        for (page, button) in navButtons {
            button.update(selected: page == currentPage,
                          collapsed: navCollapsed)
        }
        refreshNavBadge()
        window?.title = currentPage == .translate
            ? "无感翻译" : "无感翻译 — \(currentPage.title)"
    }

    /// 我的记忆角标 = 真实待确认候选数；无候选不显示，不写死原型数字
    private func refreshNavBadge() {
        let count = DataLayer.shared.memory?
            .pendingCandidates(limit: 999).count ?? 0
        navButtons[.memory]?.setBadge(count: count)
    }

    func showPage(_ page: SidebarPage) {
        currentPage = page
        // 非当前页移出层级而非仅隐藏：隐藏视图的约束仍参与布局，
        // 记忆页宽内容会持续挤压导航，切回其他页也不恢复（p2k 大 bug）。
        for view in embeddedPages.values { view.removeFromSuperview() }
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
        }
        if let view = embeddedPages[page] {
            view.isHidden = false
            pinPage(view, inset: 0)
        }
        applySidebarCollapse()
        // 切页刷新对应数据（统计/记忆/设置与独立窗口同一数据源）
        switch page {
        case .translate: updateEngineHint()
        case .statistics: statisticsWC?.refresh()
        case .memory: memoryWC?.refresh()
        case .settings: settingsWC?.refresh()
        default: break
        }
        updateNavSelection()
    }

    // MARK: 语言

    private func selectedSource() -> String {
        // 原型顺序：自动检测 / 英文 / 中文
        switch sourcePopup.indexOfSelectedItem {
        case 1: return "en"
        case 2: return "zh"
        default: return "auto"
        }
    }

    private func selectedTarget() -> String {
        targetPopup.indexOfSelectedItem == 1 ? "en" : "zh"
    }

    @objc private func languageChanged() {
        TranslateSettings.shared.fixedSource = selectedSource()
        updatePolishHint()
        updateDetectedHint()
    }

    private func updatePolishHint() {
        let src = selectedSource()
        let dst = selectedTarget()
        let isPolish = src != "auto" && src == dst
        polishHintLabel.stringValue = isPolish ? "润色模式：源语言与目标语言相同，将使用 AI 大模型润色 / 纠错（需在设置里填 AI Key）" : ""
        // 非润色模式时整行隐藏，不占竖向空间
        polishHintLabel.isHidden = !isPolish
        translateButton.title = isPolish ? "润色" : "翻译"
    }

    @objc private func swapLanguages() {
        let oldSource = sourcePopup.indexOfSelectedItem   // 0 自动，1 英文，2 中文
        let oldTarget = targetPopup.indexOfSelectedItem   // 0 中文，1 英文
        let newTarget = oldSource == 0 ? (oldTarget == 0 ? 1 : 0) : (oldSource == 1 ? 1 : 0)
        let newSource = oldTarget == 0 ? 2 : 1
        sourcePopup.selectItem(at: newSource)
        targetPopup.selectItem(at: newTarget)
        updatePolishHint()
        updateDetectedHint()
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
                sourcePopup.selectItem(at: detected == "zh" ? 2 : 1)
                TranslateSettings.shared.fixedSource = detected
            }
        }
        updatePolishHint()

        setTranslating(true)
        setStatus(isPolish ? "正在润色…" : "正在翻译…")
        setAlternatesText("")
        setMemoryHints([], explanation: nil)
        updateDetectedHint()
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
                    // 真实记忆命中才显示 chips / mem-hint，无命中不编造
                    let ctx = isPolish ? nil
                        : DataLayer.shared.memoryContext(for: text)
                    self.setMemoryHints(ctx?.hints ?? [],
                                        explanation: ctx?.explanation)
                    self.setAlternatesText(alternates.joined(separator: "\n"))
                    self.updateEngineHint()
                    if TranslateSettings.shared.autoSpeak { self.speakOutputWithTrigger("auto") }
                case .failure(let error):
                    self.setOutputTextProgrammatically("")
                    self.setMemoryHints([], explanation: nil)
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
        setMemoryHints([], explanation: nil)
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
            self?.setOutputTextProgrammatically(correct)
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
        styleProtoTextView(inputView)
        suppressAutoTranslate = false
        updateDetectedHint()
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
        styleProtoTextView(outputView)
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
            updateDetectedHint()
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
        historyCountLabel.stringValue =
            "共 \(HistoryStore.shared.records.count) 条 · ☆收藏 ♪朗读 ⧉复制"
        refreshNavBadge()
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
            tf.font = .systemFont(ofSize: 13.5, weight: .semibold)
            tf.textColor = DesignSystem.protoText
            tf.lineBreakMode = .byTruncatingTail
            tf.maximumNumberOfLines = 1
            tf.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            tf.translatesAutoresizingMaskIntoConstraints = false
            let sub = NSTextField(labelWithString: "")
            sub.font = .systemFont(ofSize: 11.5)
            sub.textColor = DesignSystem.mutedText
            sub.lineBreakMode = .byTruncatingTail
            sub.maximumNumberOfLines = 1
            sub.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            sub.translatesAutoresizingMaskIntoConstraints = false
            sub.identifier = NSUserInterfaceItemIdentifier("HistorySubtitle")
            cell?.addSubview(tf)
            cell?.addSubview(sub)
            cell?.textField = tf
            NSLayoutConstraint.activate([
                tf.leadingAnchor.constraint(equalTo: cell!.leadingAnchor, constant: 10),
                tf.trailingAnchor.constraint(equalTo: cell!.trailingAnchor, constant: -10),
                tf.topAnchor.constraint(equalTo: cell!.topAnchor, constant: 9),
                sub.leadingAnchor.constraint(equalTo: cell!.leadingAnchor, constant: 10),
                sub.trailingAnchor.constraint(equalTo: cell!.trailingAnchor, constant: -10),
                sub.topAnchor.constraint(equalTo: tf.bottomAnchor, constant: 2),
                sub.bottomAnchor.constraint(lessThanOrEqualTo: cell!.bottomAnchor, constant: -9),
            ])
        }
        let record = filtered[row]
        cell?.textField?.stringValue = (record.favorite ? "★ " : "") + LongTextLayout.truncated(record.source, limit: 80)
        // 原型副行：译文 · 方向；再带时间感与去重次数（×N）
        let preview = LongTextLayout.truncated(record.translation, limit: 80)
        var parts: [String] = [preview]
        if !record.languageLabel.isEmpty { parts.append(record.languageLabel) }
        parts.append(Self.historyTimeFormatter.string(from: record.date))
        if record.count > 1 { parts.append("×\(record.count)") }
        if let sub = cell?.subviews.first(where: { $0.identifier?.rawValue == "HistorySubtitle" }) as? NSTextField {
            sub.stringValue = parts.joined(separator: " · ")
        }
        cell?.toolTip = "\(record.source)\n\(record.translation)\n\(record.engine) · 已译 \(record.count) 次"
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        HistoryRowView()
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
        setMemoryHints([], explanation: nil)
        if record.sourceLang == "zh" {
            sourcePopup.selectItem(at: 2)
        } else if record.sourceLang == "en" {
            sourcePopup.selectItem(at: 1)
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
        updateDetectedHint()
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
        statusLabel.textColor = isError ? DesignSystem.error : DesignSystem.mutedText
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
        alternatesLabel.isHidden = text.isEmpty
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
        teachButton.isEnabled = hasInput && hasOutput
        let current = currentHistoryRecord()
        favoriteButton.isEnabled = current != nil
        favoriteButton.title = (current?.favorite ?? false) ? "已收藏" : "收藏"
        favoriteButton.image = NSImage(
            systemSymbolName: (current?.favorite ?? false) ? "star.fill" : "star",
            accessibilityDescription: favoriteButton.title)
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

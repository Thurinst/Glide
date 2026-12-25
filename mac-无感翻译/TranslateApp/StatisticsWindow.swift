import AppKit

/// 使用统计页（UI 重构）：时间窗分段 + 四指标卡（可点下钻 §4.10）
/// + 分类/方向分布 + 二级明细列表（内部滚动 §4.12）。
/// 只陈述行为事实，不推断掌握程度；与记忆页职责分离。
final class StatisticsWindowController: NSWindowController,
    NSTableViewDataSource, NSTableViewDelegate {
    private let ranges: [StatisticsRange] =
        [.today, .week, .month, .last7Days, .last30Days, .last90Days, .all]
    private let rangeControl = NSSegmentedControl(
        labels: ["今日", "本周", "本月", "近7天", "近30天", "近90天", "累计"],
        trackingMode: .selectOne, target: nil, action: nil)
    private let footnoteLabel = NSTextField(labelWithString: "")
    private let distributionLabel = NSTextField(labelWithString: "")
    private let drilldownTitleLabel = NSTextField(labelWithString: "")
    private let drilldownNoteLabel = NSTextField(labelWithString: "")
    private let drilldownTable = NSTableView()
    private let emptyLabel = NSTextField(labelWithString: "")
    private var metricButtons: [StatisticsDrilldown: NSButton] = [:]
    private var drilldownRows: [DrilldownRow] = []
    private var selectedDrilldown: StatisticsDrilldown = .translations
    private var changeObserver: NSObjectProtocol?
    private var reloadGeneration = 0
    private var rootView: NSView?

    /// 嵌入侧边栏壳时取内容视图（独立窗口仍可用）
    var embeddableContentView: NSView? { rootView }
    func refresh() { reload(quiet: true) }

    convenience init() {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640,
                                               height: 560),
                           styleMask: [.titled, .closable, .resizable],
                           backing: .buffered, defer: false)
        win.title = "使用统计"
        win.minSize = NSSize(width: 480, height: 420)
        win.center()
        self.init(window: win)
        buildUI()
        rangeControl.selectedSegment = 0
        changeObserver = NotificationCenter.default.addObserver(
            forName: .statisticsDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            // 嵌入壳时窗口可见性不代表页面可见，刷新成本低，直接刷
            self?.reload(quiet: true)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowBecameKey),
            name: NSWindow.didBecomeKeyNotification, object: win)
        reload()
    }

    private func metricCard(kind: StatisticsDrilldown,
                            caption: String) -> NSButton {
        let button = NSButton(title: "—", target: self,
                              action: #selector(metricTapped(_:)))
        button.identifier = NSUserInterfaceItemIdentifier(kind.rawValue)
        button.bezelStyle = .rounded
        button.font = .systemFont(ofSize: 17, weight: .semibold) // 数字不溢出卡片
        button.lineBreakMode = .byTruncatingTail
        button.toolTip = "查看\(kind.title) ›（\(caption)）"
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.heightAnchor.constraint(
            greaterThanOrEqualToConstant: 64).isActive = true
        metricButtons[kind] = button
        return button
    }

    private func captionLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = DesignSystem.hintFont
        label.textColor = DesignSystem.secondaryText
        label.alignment = .center
        label.lineBreakMode = .byWordWrapping
        label.usesSingleLineMode = false
        label.cell?.wraps = true
        label.maximumNumberOfLines = 0
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }
        rangeControl.target = self
        rangeControl.action = #selector(rangeChanged)
        rangeControl.segmentDistribution = .fillEqually
        rangeControl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        rangeControl.translatesAutoresizingMaskIntoConstraints = false

        // 四指标卡：数字 + 口径说明 + 查看明细 affordance，全部可点
        let cards: [(StatisticsDrilldown, String)] = [
            (.translations, "翻译次数\n查看记录 ›"),
            (.playOriginal, "原文朗读点击\n查看词条 ›"),
            (.playTranslation, "译文朗读点击\n查看词条 ›"),
            (.autoPlay, "自动朗读\n查看记录 ›"),
        ]
        var cardStacks: [NSView] = []
        for (kind, caption) in cards {
            let stack = NSStackView(views: [
                metricCard(kind: kind, caption: caption),
                captionLabel(caption),
            ])
            stack.orientation = .vertical
            stack.alignment = .centerX
            stack.spacing = DesignSystem.space4
            stack.translatesAutoresizingMaskIntoConstraints = false
            cardStacks.append(stack)
        }
        let cardRow = NSStackView(views: cardStacks)
        cardRow.orientation = .horizontal
        cardRow.distribution = .fillEqually
        cardRow.spacing = 14
        cardRow.translatesAutoresizingMaskIntoConstraints = false

        distributionLabel.font = DesignSystem.secondaryButtonFont
        distributionLabel.textColor = DesignSystem.text
        distributionLabel.lineBreakMode = .byWordWrapping
        distributionLabel.usesSingleLineMode = false
        distributionLabel.cell?.wraps = true
        distributionLabel.maximumNumberOfLines = 0
        distributionLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        distributionLabel.translatesAutoresizingMaskIntoConstraints = false

        drilldownTitleLabel.font = DesignSystem.sidebarTitleFont
        drilldownTitleLabel.lineBreakMode = .byTruncatingTail
        drilldownTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        drilldownTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        drilldownNoteLabel.font = DesignSystem.hintFont
        drilldownNoteLabel.textColor = DesignSystem.secondaryText
        drilldownNoteLabel.lineBreakMode = .byWordWrapping
        drilldownNoteLabel.usesSingleLineMode = false
        drilldownNoteLabel.cell?.wraps = true
        drilldownNoteLabel.maximumNumberOfLines = 0
        drilldownNoteLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        drilldownNoteLabel.translatesAutoresizingMaskIntoConstraints = false

        let textCol = NSTableColumn(
            identifier: NSUserInterfaceItemIdentifier("text"))
        textCol.title = "内容"
        textCol.width = 360; textCol.minWidth = 140; textCol.maxWidth = 10000
        let detailCol = NSTableColumn(
            identifier: NSUserInterfaceItemIdentifier("detail"))
        detailCol.title = "明细"
        detailCol.width = 180; detailCol.minWidth = 90; detailCol.maxWidth = 320
        drilldownTable.addTableColumn(textCol)
        drilldownTable.addTableColumn(detailCol)
        drilldownTable.dataSource = self
        drilldownTable.delegate = self
        DesignSystem.configureTable(drilldownTable)
        drilldownTable.usesAlternatingRowBackgroundColors = true
        drilldownTable.rowHeight = 24
        let tableScroll = NSScrollView()
        tableScroll.documentView = drilldownTable
        DesignSystem.configureScrollView(tableScroll, bottomInset: 20)
        tableScroll.translatesAutoresizingMaskIntoConstraints = false
        tableScroll.heightAnchor.constraint(
            greaterThanOrEqualToConstant: 140).isActive = true
        tableScroll.setContentHuggingPriority(.defaultLow, for: .vertical)

        emptyLabel.font = DesignSystem.emptySubtitleFont
        emptyLabel.textColor = DesignSystem.secondaryText
        emptyLabel.alignment = .center
        emptyLabel.lineBreakMode = .byWordWrapping
        emptyLabel.usesSingleLineMode = false
        emptyLabel.cell?.wraps = true
        emptyLabel.maximumNumberOfLines = 0
        emptyLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.isHidden = true

        footnoteLabel.font = DesignSystem.hintFont
        footnoteLabel.textColor = DesignSystem.secondaryText
        footnoteLabel.lineBreakMode = .byWordWrapping
        footnoteLabel.usesSingleLineMode = false
        footnoteLabel.cell?.wraps = true
        footnoteLabel.maximumNumberOfLines = 0
        footnoteLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        footnoteLabel.translatesAutoresizingMaskIntoConstraints = false

        let title = DesignSystem.pageHeader("使用统计", badge: "已实现")
        let desc = DesignSystem.pageDescription("只记录你做过什么、多少次；点指标卡查看同一时间窗的明细，不推断掌握程度。")

        let stack = NSStackView(views: [
            title, desc, rangeControl, cardRow, distributionLabel,
            drilldownTitleLabel, drilldownNoteLabel, tableScroll,
            emptyLabel, footnoteLabel,
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = DesignSystem.space12
        stack.translatesAutoresizingMaskIntoConstraints = false
        // 容器包裹：嵌入侧栏时根视图换父视图，整页外层内边距不丢失
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)
        content.addSubview(container)
        NSLayoutConstraint.activate([
            container.topAnchor.constraint(equalTo: content.topAnchor),
            container.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            container.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            stack.topAnchor.constraint(equalTo: container.topAnchor,
                                       constant: 26),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor,
                                           constant: 30),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor,
                                            constant: -30),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor,
                                          constant: -DesignSystem.space24),
            rangeControl.widthAnchor.constraint(equalTo: stack.widthAnchor),
            cardRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            desc.widthAnchor.constraint(equalTo: stack.widthAnchor),
            distributionLabel.widthAnchor.constraint(
                equalTo: stack.widthAnchor),
            drilldownNoteLabel.widthAnchor.constraint(
                equalTo: stack.widthAnchor),
            tableScroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            emptyLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            footnoteLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        rootView = container
    }

    @objc private func rangeChanged() { reload() }
    @objc private func windowBecameKey() { reload(quiet: true) }

    @objc private func metricTapped(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue,
              let kind = StatisticsDrilldown(rawValue: raw) else { return }
        selectedDrilldown = kind
        reload(quiet: true)
    }

    deinit {
        if let changeObserver {
            NotificationCenter.default.removeObserver(changeObserver)
        }
        NotificationCenter.default.removeObserver(self)
    }

    private var currentRange: StatisticsRange {
        ranges[min(max(0, rangeControl.selectedSegment), ranges.count - 1)]
    }

    private func reload(quiet: Bool = false) {
        let range = currentRange
        let kind = selectedDrilldown
        if !quiet {
            drilldownTitleLabel.stringValue = "加载中…"
        }
        reloadGeneration += 1
        let generation = reloadGeneration
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let summary = DataLayer.shared.statistics?.summary(range: range)
                ?? StatisticsSummary()
            let rows = DataLayer.shared.statistics?
                .drilldown(kind: kind, range: range) ?? []
            DispatchQueue.main.async {
                guard let self, self.reloadGeneration == generation
                else { return }
                self.render(summary: summary, range: range,
                            kind: kind, rows: rows)
            }
        }
    }

    private func render(summary: StatisticsSummary,
                        range: StatisticsRange,
                        kind: StatisticsDrilldown,
                        rows: [DrilldownRow]) {
        metricButtons[.translations]?.title = "\(summary.translationCount)"
        metricButtons[.playOriginal]?.title = "\(summary.playOriginalCount)"
        metricButtons[.playTranslation]?.title =
            "\(summary.playTranslationCount)"
        metricButtons[.autoPlay]?.title = "\(summary.autoPlayCount)"
        for (k, button) in metricButtons {
            button.contentTintColor = k == kind
                ? DesignSystem.accent : DesignSystem.text
        }

        if summary.isEmpty && summary.autoPlayCount == 0 {
            distributionLabel.stringValue =
                "暂无统计数据。翻译或朗读后，这里会显示\(range.displayName)的次数。"
        } else {
            var lines: [String] = ["时间窗口：\(range.displayName)"]
            let cats = TextCategory.allCases.map {
                "\($0.displayName) \(summary.categoryCounts[$0] ?? 0)"
            }.joined(separator: " · ")
            lines.append("分类：\(cats)")
            if !summary.directionCounts.isEmpty {
                let dirs = summary.directionCounts
                    .sorted { $0.value > $1.value }
                    .map { "\(Self.directionLabel($0.key)) \($0.value)" }
                    .joined(separator: " · ")
                lines.append("语言方向：\(dirs)")
            }
            distributionLabel.stringValue = lines.joined(separator: "\n")
        }

        drilldownTitleLabel.stringValue =
            "\(kind.title)（\(range.displayName)）"
        drilldownNoteLabel.stringValue = kind.sourceNote
        drilldownRows = rows
        drilldownTable.reloadData()
        emptyLabel.stringValue = kind.emptyText
        emptyLabel.isHidden = !rows.isEmpty

        if let start = summary.statisticsStartAt {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd"
            footnoteLabel.stringValue =
                "统计自 \(f.string(from: start)) 起（本地时区，周以周一为始）。"
                + "此前历史不计入，未做推算。点击数按喇叭点击计，自动朗读单列。"
        } else {
            footnoteLabel.stringValue =
                "统计自首次翻译或朗读起（本地时区，周以周一为始）。"
                + "点击数按喇叭点击计，自动朗读单列。"
        }
    }

    // MARK: 明细表（内部滚动，长文本截断不横滚）

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = drilldownTable.selectedRow
        guard row >= 0, row < drilldownRows.count else { return }
        let item = drilldownRows[row]
        drilldownNoteLabel.stringValue = "完整内容：\(item.text)\n\(item.detail)"
    }
    func numberOfRows(in tableView: NSTableView) -> Int {
        drilldownRows.count
    }

    func tableView(_ tableView: NSTableView,
                   viewFor tableColumn: NSTableColumn?,
                   row: Int) -> NSView? {
        guard row < drilldownRows.count,
              let id = tableColumn?.identifier.rawValue else { return nil }
        let item = drilldownRows[row]
        let field = DesignSystem.truncatingLabel(
            LongTextLayout.truncated(id == "text" ? item.text : item.detail,
                                     limit: 80),
            font: DesignSystem.secondaryButtonFont,
            color: id == "text" ? DesignSystem.text : DesignSystem.secondaryText)
        field.toolTip = item.text
        let cell = NSView()
        cell.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(field)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
            field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
            field.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    private static func directionLabel(_ key: String) -> String {
        let names = ["en": "英文", "zh": "中文", "zh-CN": "中文"]
        let pair = key.components(separatedBy: "->")
        guard pair.count == 2 else { return key }
        return "\(names[pair[0]] ?? pair[0]) → \(names[pair[1]] ?? pair[1])"
    }
}

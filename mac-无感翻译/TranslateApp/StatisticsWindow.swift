import AppKit

/// 使用统计页（p2k 原型还原）：seg 今日/本周/本月/累计 + 四指标卡
/// （32 粗数字+标签+绿说明+查看›，可点下钻）+ 按入口/语言方向
/// grid2 barRow（真实数据）+ 听过的词 chips + 二级明细（内滚）。
/// 只陈述行为事实，不推断掌握程度；与记忆页职责分离。
final class StatisticsWindowController: NSWindowController,
    NSTableViewDataSource, NSTableViewDelegate {
    private let ranges: [StatisticsRange] = [.today, .week, .month, .all]
    private let rangeControl = NSSegmentedControl(
        labels: ["今日", "本周", "本月", "累计"],
        trackingMode: .selectOne, target: nil, action: nil)
    private let footnoteLabel = NSTextField(labelWithString: "")
    private let distributionStack = NSStackView()
    private let heardStack = NSStackView()
    private let drilldownTitleLabel = NSTextField(labelWithString: "")
    private let drilldownNoteLabel = NSTextField(labelWithString: "")
    private let drilldownTable = NSTableView()
    private let emptyLabel = NSTextField(labelWithString: "")
    private var metricNumbers: [StatisticsDrilldown: NSTextField] = [:]
    private var metricCards: [StatisticsDrilldown: DesignSystem.DynamicColorView] = [:]
    private var drilldownRows: [DrilldownRow] = []
    private var selectedDrilldown: StatisticsDrilldown = .translations
    private var changeObserver: NSObjectProtocol?
    private var reloadGeneration = 0
    private var rootView: NSView?

    var embeddableContentView: NSView? { rootView }
    func refresh() { reload(quiet: true) }

    convenience init() {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760,
                                               height: 640),
                           styleMask: [.titled, .closable, .resizable],
                           backing: .buffered, defer: false)
        win.title = "使用统计"
        win.minSize = NSSize(width: 560, height: 480)
        win.center()
        self.init(window: win)
        buildUI()
        rangeControl.selectedSegment = 0
        changeObserver = NotificationCenter.default.addObserver(
            forName: .statisticsDidChange, object: nil, queue: .main
        ) { [weak self] _ in self?.reload(quiet: true) }
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowBecameKey),
            name: NSWindow.didBecomeKeyNotification, object: win)
        reload()
    }

    /// 指标卡：32 粗数字 + 标签 + 绿色说明 + 查看›，整卡可点下钻
    private func metricCard(kind: StatisticsDrilldown, label: String,
                            note: String, viewText: String) -> NSView {
        let number = DesignSystem.truncatingLabel(
            "—", font: .systemFont(ofSize: 32, weight: .bold),
            color: DesignSystem.protoText)
        metricNumbers[kind] = number
        let labelL = DesignSystem.truncatingLabel(
            label, font: .systemFont(ofSize: 13, weight: .semibold),
            color: DesignSystem.protoText)
        let noteL = DesignSystem.truncatingLabel(
            note, font: .systemFont(ofSize: 12), color: .systemGreen)
        let viewL = DesignSystem.truncatingLabel(
            viewText, font: .systemFont(ofSize: 12.5),
            color: DesignSystem.accent)
        let stack = DesignSystem.vStack([number, labelL, noteL, viewL],
                                        spacing: 4)
        let card = DesignSystem.card(stack) as! DesignSystem.DynamicColorView
        metricCards[kind] = card
        let overlay = NSButton(title: "", target: self,
                               action: #selector(metricTapped(_:)))
        overlay.identifier = NSUserInterfaceItemIdentifier(kind.rawValue)
        overlay.isBordered = false
        overlay.toolTip = viewText
        overlay.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(overlay)
        NSLayoutConstraint.activate([
            overlay.topAnchor.constraint(equalTo: card.topAnchor),
            overlay.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            overlay.bottomAnchor.constraint(equalTo: card.bottomAnchor),
        ])
        return card
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }
        rangeControl.target = self
        rangeControl.action = #selector(rangeChanged)
        rangeControl.segmentDistribution = .fillEqually
        rangeControl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        rangeControl.translatesAutoresizingMaskIntoConstraints = false

        let cardRow = NSStackView(views: [
            metricCard(kind: .translations, label: "翻译次数",
                       note: "真实事件计数", viewText: "查看历史 ›"),
            metricCard(kind: .playOriginal, label: "原文朗读点击",
                       note: "手动点击计数", viewText: "查看听过的原文 ›"),
            metricCard(kind: .playTranslation, label: "译文朗读点击",
                       note: "与原文独立", viewText: "查看听过的译文 ›"),
            metricCard(kind: .autoPlay, label: "自动朗读",
                       note: "单独统计，不冒充点击",
                       viewText: "查看自动朗读记录 ›"),
        ])
        cardRow.orientation = .horizontal
        cardRow.alignment = .top
        cardRow.distribution = .fillEqually
        cardRow.spacing = 14
        cardRow.translatesAutoresizingMaskIntoConstraints = false

        for stack in [distributionStack, heardStack] {
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 12
            stack.translatesAutoresizingMaskIntoConstraints = false
        }

        drilldownTitleLabel.font = .systemFont(ofSize: 14.5, weight: .semibold)
        drilldownTitleLabel.textColor = DesignSystem.protoText
        drilldownTitleLabel.lineBreakMode = .byTruncatingTail
        drilldownTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        drilldownTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        drilldownNoteLabel.font = DesignSystem.hintFont
        drilldownNoteLabel.textColor = DesignSystem.mutedText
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
        tableScroll.heightAnchor.constraint(equalToConstant: 220).isActive = true
        tableScroll.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        emptyLabel.font = DesignSystem.emptySubtitleFont
        emptyLabel.textColor = DesignSystem.mutedText
        emptyLabel.alignment = .center
        emptyLabel.lineBreakMode = .byWordWrapping
        emptyLabel.usesSingleLineMode = false
        emptyLabel.cell?.wraps = true
        emptyLabel.maximumNumberOfLines = 0
        emptyLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.isHidden = true

        footnoteLabel.font = DesignSystem.hintFont
        footnoteLabel.textColor = DesignSystem.mutedText
        footnoteLabel.lineBreakMode = .byWordWrapping
        footnoteLabel.usesSingleLineMode = false
        footnoteLabel.cell?.wraps = true
        footnoteLabel.maximumNumberOfLines = 0
        footnoteLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        footnoteLabel.translatesAutoresizingMaskIntoConstraints = false

        let title = DesignSystem.pageHeader("使用统计", badge: "已实现")
        let desc = DesignSystem.pageDescription(
            "只回答「我用过多少」：做了什么、多少次。统计不推断你是否掌握某个词"
            + "——那是记忆页的事，且需证据。点任意指标卡下钻明细。")

        let stack = NSStackView(views: [
            title, desc, rangeControl, cardRow, distributionStack,
            heardStack, drilldownTitleLabel, drilldownNoteLabel,
            tableScroll, emptyLabel, footnoteLabel,
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false

        // 整页内滚：放大/缩小时卡片等分伸缩，长文换行，不贴边不拉伸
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
            doc.heightAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.heightAnchor),
        ])
        for view in stack.arrangedSubviews {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        DesignSystem.preventIntrinsicStretch(stack)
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
        if !quiet { drilldownTitleLabel.stringValue = "加载中…" }
        reloadGeneration += 1
        let generation = reloadGeneration
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let summary = DataLayer.shared.statistics?.summary(range: range)
                ?? StatisticsSummary()
            let rows = DataLayer.shared.statistics?
                .drilldown(kind: kind, range: range) ?? []
            // 按入口真实数据：同窗翻译事件明细的入口字段聚合（限量如实标注）
            let entryRows = DataLayer.shared.statistics?
                .drilldown(kind: .translations, range: range, limit: 5000) ?? []
            DispatchQueue.main.async {
                guard let self, self.reloadGeneration == generation
                else { return }
                self.render(summary: summary, range: range, kind: kind,
                            rows: rows, entryRows: entryRows)
            }
        }
    }

    private static let entryNames: [String: String] = [
        "main_window": "主窗口", "main_window_reverse": "主窗口",
        "main_window_history": "主窗口历史", "popup": "划词",
        "screenshot": "截图", "copy_auto": "复制翻译", "memory": "记忆页",
    ]

    private func barCard(_ title: String,
                         _ items: [(String, Int64)],
                         footer: String? = nil) -> NSView {
        let maxV = max(1, items.map { $0.1 }.max() ?? 1)
        var views: [NSView] = [DesignSystem.cardTitle(title)]
        if items.isEmpty {
            views.append(DesignSystem.mutedTextLabel("该时间窗暂无数据。"))
        } else {
            views += items.map {
                DesignSystem.barRow($0.0,
                                    fraction: CGFloat($0.1) / CGFloat(maxV),
                                    value: "\($0.1)")
            }
        }
        if let footer { views.append(DesignSystem.mutedTextLabel(footer)) }
        return DesignSystem.card(DesignSystem.vStack(views, spacing: 10))
    }

    private func render(summary: StatisticsSummary,
                        range: StatisticsRange,
                        kind: StatisticsDrilldown,
                        rows: [DrilldownRow],
                        entryRows: [DrilldownRow]) {
        metricNumbers[.translations]?.stringValue = "\(summary.translationCount)"
        metricNumbers[.playOriginal]?.stringValue = "\(summary.playOriginalCount)"
        metricNumbers[.playTranslation]?.stringValue = "\(summary.playTranslationCount)"
        metricNumbers[.autoPlay]?.stringValue = "\(summary.autoPlayCount)"
        for (k, card) in metricCards {
            card.dynamicBorder = k == kind
                ? DesignSystem.accent : DesignSystem.separator
            card.layer?.borderWidth = k == kind ? 2 : 1
            card.needsDisplay = true
        }

        // 按入口 / 语言方向 grid2
        var entryCounts: [String: Int64] = [:]
        for row in entryRows {
            for part in row.detail.components(separatedBy: " · ") {
                if let name = Self.entryNames[part] {
                    entryCounts[name, default: 0] += 1
                }
            }
        }
        let entryItems = entryCounts.sorted { $0.value > $1.value }
            .map { ($0.key, $0.value) }
        let entryFooter = summary.translationCount > Int64(entryRows.count)
            ? "按最近 \(entryRows.count) 条翻译事件聚合（共 \(summary.translationCount) 次）。"
            : nil
        let dirItems = summary.directionCounts
            .sorted { $0.value > $1.value }
            .map { (Self.directionLabel($0.key), $0.value) }
        let cats = TextCategory.allCases.map {
            "\($0.displayName) \(summary.categoryCounts[$0] ?? 0)"
        }.joined(separator: " · ")
        let grid = DesignSystem.grid2(
            barCard("按入口", entryItems, footer: entryFooter),
            barCard("语言方向与分类", dirItems, footer: cats))
        distributionStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        distributionStack.addArrangedSubview(grid)
        grid.widthAnchor.constraint(
            equalTo: distributionStack.widthAnchor).isActive = true

        // 听过的词 chips（当前窗口 Top，真实数据）
        heardStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        var chips: [NSView] = []
        chips += summary.playedOriginalWords.prefix(8).map {
            DesignSystem.chip(
                "\(LongTextLayout.truncated($0.text, limit: 24)) · 原文 \($0.count) 次")
        }
        chips += summary.playedTranslationWords.prefix(8).map {
            DesignSystem.chip(
                "\(LongTextLayout.truncated($0.text, limit: 24)) · 译文 \($0.count) 次",
                accentChip: true)
        }
        var heardViews: [NSView] = [
            DesignSystem.cardTitle("听过的词（\(range.displayName) Top）")]
        if chips.isEmpty {
            heardViews.append(DesignSystem.mutedTextLabel(
                "该时间窗还没有朗读记录。点原文/译文旁的喇叭后，这里会出现听过的词。"))
        } else {
            var i = 0
            while i < chips.count {
                let row = NSStackView(
                    views: Array(chips[i..<min(i + 3, chips.count)]))
                row.orientation = .horizontal
                row.spacing = 8
                row.translatesAutoresizingMaskIntoConstraints = false
                heardViews.append(row)
                i += 3
            }
            heardViews.append(DesignSystem.mutedTextLabel(
                "长句截断展示、列表限量，窗口切换即时刷新。"))
        }
        let heardCard = DesignSystem.card(
            DesignSystem.vStack(heardViews, spacing: 10))
        heardStack.addArrangedSubview(heardCard)
        heardCard.widthAnchor.constraint(
            equalTo: heardStack.widthAnchor).isActive = true

        drilldownTitleLabel.stringValue = "\(kind.title)（\(range.displayName)）"
        drilldownNoteLabel.stringValue = kind.sourceNote
        drilldownRows = rows
        drilldownTable.reloadData()
        emptyLabel.stringValue = kind.emptyText
        emptyLabel.isHidden = !rows.isEmpty

        if let start = summary.statisticsStartAt {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd"
            footnoteLabel.stringValue =
                "统计自 \(f.string(from: start)) 起，不伪造历史（本地时区，周以周一为始）。"
                + "点击数按喇叭点击计，自动朗读单列。"
        } else {
            footnoteLabel.stringValue =
                "统计自首次翻译或朗读起（本地时区，周以周一为始）。"
                + "点击数按喇叭点击计，自动朗读单列。"
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = drilldownTable.selectedRow
        guard row >= 0, row < drilldownRows.count else { return }
        let item = drilldownRows[row]
        drilldownNoteLabel.stringValue = "完整内容：\(item.text)\n\(item.detail)"
    }
    func numberOfRows(in tableView: NSTableView) -> Int { drilldownRows.count }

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

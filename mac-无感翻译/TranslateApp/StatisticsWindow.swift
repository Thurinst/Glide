import AppKit

/// Phase 3 统计页：今日/本周（周一始）/本月/累计，本地时区。
/// 翻译、原文朗读、译文朗读三数分列；分类与语言方向分布；空状态与统计起始说明。
final class StatisticsWindowController: NSWindowController {
    private let rangeControl = NSSegmentedControl(
        labels: [StatisticsRange.today, .week, .month, .last7Days, .last30Days, .last90Days, .all].map(\.displayName),
        trackingMode: .selectOne, target: nil, action: nil)
    // 正文用 NSTextView 而非 NSTextField：文本容器宽度跟随滚动区，
    // 长句必然换行，不会像 label 那样按固有宽度撑出窗口横向溢出。
    private let bodyView = NSTextView()
    private let footnoteLabel = NSTextField(labelWithString: "")
    private var changeObserver: NSObjectProtocol?
    private var reloadGeneration = 0

    convenience init() {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 420),
                           styleMask: [.titled, .closable], backing: .buffered, defer: false)
        win.title = "使用统计"
        win.center()
        self.init(window: win)
        buildUI()
        rangeControl.selectedSegment = 0
        // 打开期间新事件实时刷新；窗口重新激活时也刷新一次兜底
        changeObserver = NotificationCenter.default.addObserver(
            forName: .statisticsDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self, self.window?.isVisible == true else { return }
            self.reload(quiet: true)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowBecameKey),
            name: NSWindow.didBecomeKeyNotification, object: win)
        reload()
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }
        rangeControl.target = self
        rangeControl.action = #selector(rangeChanged)
        rangeControl.translatesAutoresizingMaskIntoConstraints = false
        bodyView.isEditable = false
        bodyView.isSelectable = true
        bodyView.drawsBackground = false
        bodyView.font = DesignSystem.outputFont
        bodyView.textContainerInset = .zero
        bodyView.textContainer?.lineFragmentPadding = 0
        // 容器宽度跟随可见区且只纵向无限高：长文本自动折行，禁止横滚
        bodyView.textContainer?.widthTracksTextView = true
        bodyView.textContainer?.heightTracksTextView = false
        bodyView.isHorizontallyResizable = false
        bodyView.isVerticallyResizable = true
        bodyView.autoresizingMask = [.width]
        bodyView.frame = NSRect(x: 0, y: 0, width: 420, height: 300)
        bodyView.minSize = NSSize(width: 0, height: 300)
        bodyView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                                  height: CGFloat.greatestFiniteMagnitude)
        footnoteLabel.font = DesignSystem.hintFont
        footnoteLabel.textColor = DesignSystem.secondaryText
        footnoteLabel.lineBreakMode = .byWordWrapping
        footnoteLabel.usesSingleLineMode = false
        footnoteLabel.cell?.wraps = true
        footnoteLabel.translatesAutoresizingMaskIntoConstraints = false
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = bodyView
        let stack = NSStackView(views: [rangeControl, scroll, footnoteLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = DesignSystem.space16
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: DesignSystem.space20),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: DesignSystem.space20),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -DesignSystem.space20),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.heightAnchor.constraint(equalToConstant: 300),
            footnoteLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
    }

    @objc private func rangeChanged() { reload() }
    @objc private func windowBecameKey() { reload(quiet: true) }

    deinit {
        if let changeObserver { NotificationCenter.default.removeObserver(changeObserver) }
        NotificationCenter.default.removeObserver(self)
    }

    private func reload(quiet: Bool = false) {
        let ranges: [StatisticsRange] = [.today, .week, .month, .last7Days, .last30Days, .last90Days, .all]
        let range = ranges[min(max(0, rangeControl.selectedSegment), ranges.count - 1)]
        if !quiet { bodyView.string = "加载中…" }
        reloadGeneration += 1
        let generation = reloadGeneration
        // 查询走后台队列，不阻塞主线程；过期结果丢弃防覆盖新数据
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let summary = DataLayer.shared.statistics?.summary(range: range)
                ?? StatisticsSummary()
            DispatchQueue.main.async {
                guard let self, self.reloadGeneration == generation else { return }
                self.render(summary: summary, range: range)
            }
        }
    }

    private func render(summary: StatisticsSummary, range: StatisticsRange) {
        if summary.isEmpty {
            bodyView.string = "暂无统计数据\n\n翻译或朗读后，这里会显示\(range.displayName)的次数。"
        } else {
            var lines: [String] = []
            // 全部数字与下方列表共用顶部所选时间窗口，标题明示避免误读为全量历史
            lines.append("时间窗口：\(range.displayName)")
            lines.append("翻译次数：\(summary.translationCount)")
            lines.append("原文朗读：\(summary.playOriginalCount)")
            lines.append("译文朗读：\(summary.playTranslationCount)")
            lines.append("自动播放（不计点击）：\(summary.autoPlayCount)")
            lines.append("")
            lines.append("分类")
            for cat in TextCategory.allCases {
                lines.append("  \(cat.displayName)：\(summary.categoryCounts[cat] ?? 0)")
            }
            if !summary.directionCounts.isEmpty {
                lines.append("")
                lines.append("语言方向")
                for (dir, count) in summary.directionCounts.sorted(by: { $0.value > $1.value }) {
                    lines.append("  \(Self.directionLabel(dir))：\(count)")
                }
            }
            // 每类只展示 Top N 并标注窗口与总数；长句截断省略，
            // 历史本体不在统计页全量罗列（完整记录看历史/记忆面板）。
            appendPlayedWords(&lines, name: "听过原文的词", range: range,
                              words: summary.playedOriginalWords,
                              total: summary.playedOriginalTotal)
            appendPlayedWords(&lines, name: "听过译文的词", range: range,
                              words: summary.playedTranslationWords,
                              total: summary.playedTranslationTotal)
            bodyView.string = lines.joined(separator: "\n")
        }
        if let start = summary.statisticsStartAt {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd"
            footnoteLabel.stringValue =
                "统计自 \(f.string(from: start)) 起（本地时区，周以周一为始）。此前历史不计入，未做推算。"
        } else {
            footnoteLabel.stringValue = "统计自首次翻译或朗读起（本地时区，周以周一为始）。"
        }
    }

    private func appendPlayedWords(_ lines: inout [String], name: String,
                                   range: StatisticsRange,
                                   words: [PlayedWord], total: Int64) {
        guard !words.isEmpty else { return }
        lines.append("")
        lines.append(StatisticsService.playedWordsTitle(
            name, range: range, shown: words.count, total: total))
        for w in words {
            let text = StatisticsService.truncatedPlayedWordText(w.text)
            lines.append("  \(text)：\(w.count) 次")
        }
        if total > Int64(words.count) {
            lines.append("  …其余 \(total - Int64(words.count)) 个未显示（切换上方时间窗口查看不同范围）")
        }
    }

    private static func directionLabel(_ key: String) -> String {
        let names = ["en": "英文", "zh": "中文", "zh-CN": "中文"]
        let parts = key.split(separator: "-").map(String.init)
        // 键格式 source->target
        let pair = key.components(separatedBy: "->")
        guard pair.count == 2 else { _ = parts; return key }
        return "\(names[pair[0]] ?? pair[0]) → \(names[pair[1]] ?? pair[1])"
    }
}

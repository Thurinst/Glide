import AppKit
import UniformTypeIdentifiers

/// 记忆面板 V1：本地检索与用户控制入口。
/// 数据只经 MemoryQueryService / MemoryService（业务服务层），UI 不碰数据库；
/// 查询走后台队列 + 代次号防过期覆盖，不阻塞主线程（P0 红线）。

/// 一键纠错对话框（弹窗/主窗口/记忆面板共用）：改译法 + 选领域，
/// 保存即用户指定记忆（corrections+glossary），下次翻译优先（注入为总步骤 3）。
enum TeachUI {
    static func promptCorrection(original: String, current: String,
                                 completion: @escaping (String) -> Void) {
        let alert = NSAlert()
        alert.messageText = "纠正译法"
        alert.informativeText = "「\(original)」以后按你改的译法记（可按领域区分）。这是你明确指定的记忆，优先级最高。"
        let field = NSTextField(string: current)
        field.placeholderString = "正确的译法"
        field.frame = NSRect(x: 0, y: 34, width: 300, height: 24)
        let domainPopup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 300, height: 26))
        domainPopup.addItems(withTitles: DataLayer.shared.domainNames)
        domainPopup.selectItem(withTitle: DataLayer.shared.currentDomainName)
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 64))
        accessory.addSubview(field)
        accessory.addSubview(domainPopup)
        alert.accessoryView = accessory
        alert.addButton(withTitle: "记住这个译法")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let correct = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !correct.isEmpty else { return }
        let domain = domainPopup.titleOfSelectedItem ?? "通用"
        DataLayer.shared.teachCorrection(original: original, wrong: current,
                                         correct: correct, domain: domain) { ok in
            if ok { completion(correct) }
        }
    }
}

final class MemoryPanelWindowController: NSWindowController,
    NSTableViewDataSource, NSTableViewDelegate {
    private let searchField = NSTextField()
    private let windowPopup = NSPopUpButton()
    private let directionPopup = NSPopUpButton()
    private let statusPopup = NSPopUpButton()
    private let minFreqField = NSTextField()
    private let tableView = NSTableView()
    private let detailLabel = NSTextField(labelWithString: "")
    private let collectCheck = NSButton(checkboxWithTitle: "记录记忆（采集）",
                                        target: nil, action: nil)
    private let retrievalCheck = NSButton(checkboxWithTitle: "允许检索记忆",
                                          target: nil, action: nil)
    private let excludedField = NSTextField()
    private let candidatePopup = NSPopUpButton()
    private let candidateLabel = NSTextField(labelWithString: "待确认候选：加载中…")
    private var candidates: [TeachCandidate] = []
    private let learningSummaryLabel = NSTextField(labelWithString: "今日复习：加载中…")
    private let reviewCardLabel = NSTextField(labelWithString: "")
    private let revealReviewButton = NSButton(title: "显示译法", target: nil, action: nil)
    private let rememberedButton = NSButton(title: "记得", target: nil, action: nil)
    private let forgottenButton = NSButton(title: "不记得", target: nil, action: nil)
    private var reviewQueue: [ReviewCard] = []
    private var reviewRevealed = false
    private var rows: [TermState] = []
    private var rootView: NSView?
    /// 嵌入侧边栏壳时取内容视图（独立窗口仍可用）
    var embeddableContentView: NSView? { rootView }
    func refresh() {
        refreshSettings(); refreshCandidates(); refreshLearning(); runSearch()
    }
    private var selectedTermID: String?
    private var reloadGeneration = 0

    convenience init() {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 560),
                           styleMask: [.titled, .closable, .resizable],
                           backing: .buffered, defer: false)
        win.title = "记忆面板"
        win.center()
        self.init(window: win)
        buildUI()
        refreshSettings()
        refreshCandidates()
        refreshLearning()
        runSearch()
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }
        searchField.placeholderString = "搜索词条（留空看全部）"
        searchField.target = self
        searchField.action = #selector(runSearch)
        windowPopup.addItems(withTitles: ["全部时间", "近7天", "近30天", "近90天"])
        directionPopup.addItems(withTitles: ["全部方向", "英文→中文", "中文→英文"])
        statusPopup.addItems(withTitles: ["全部状态", "近期高发", "难记候选",
                                         "生词候选", "到期复习"])
        minFreqField.placeholderString = "最低次数"
        minFreqField.stringValue = "0"
        minFreqField.widthAnchor.constraint(equalToConstant: 64).isActive = true

        let searchButton = NSButton(title: "检索", target: self,
                                    action: #selector(runSearch))
        let highButton = NSButton(title: "高发词", target: self,
                                  action: #selector(showHighFrequency))
        let hardButton = NSButton(title: "难记候选", target: self,
                                  action: #selector(showHard))
        let dueButton = NSButton(title: "到期复习", target: self,
                                 action: #selector(showDue))
        let profileButton = NSButton(title: "画像概览", target: self,
                                     action: #selector(showProfile))
        let filterRow = NSStackView(views: [searchField, windowPopup,
                                            directionPopup, statusPopup,
                                            minFreqField, searchButton])
        filterRow.orientation = .horizontal
        filterRow.spacing = DesignSystem.space8
        let quickRow = NSStackView(views: [highButton, hardButton, dueButton,
                                           profileButton])
        quickRow.orientation = .horizontal
        quickRow.spacing = DesignSystem.space8

        candidateLabel.font = DesignSystem.hintFont
        candidateLabel.lineBreakMode = .byWordWrapping
        candidateLabel.usesSingleLineMode = false
        candidateLabel.cell?.wraps = true
        let confirmCandButton = NSButton(title: "确认候选", target: self,
                                         action: #selector(confirmCandidate))
        let rejectCandButton = NSButton(title: "拒绝（不再提）", target: self,
                                        action: #selector(rejectCandidate))
        let candidateRow = NSStackView(views: [candidatePopup, confirmCandButton,
                                               rejectCandButton])
        candidateRow.orientation = .horizontal
        candidateRow.spacing = DesignSystem.space8

        learningSummaryLabel.font = DesignSystem.secondaryButtonFont
        learningSummaryLabel.lineBreakMode = .byWordWrapping
        learningSummaryLabel.usesSingleLineMode = false
        learningSummaryLabel.cell?.wraps = true
        reviewCardLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        reviewCardLabel.lineBreakMode = .byWordWrapping
        reviewCardLabel.usesSingleLineMode = false
        reviewCardLabel.cell?.wraps = true
        revealReviewButton.target = self
        revealReviewButton.action = #selector(revealReview)
        rememberedButton.target = self
        rememberedButton.action = #selector(markRemembered)
        forgottenButton.target = self
        forgottenButton.action = #selector(markForgotten)
        for button in [revealReviewButton, rememberedButton, forgottenButton] {
            button.bezelStyle = .rounded
            button.isEnabled = false
        }
        let reviewButtons = NSStackView(views: [revealReviewButton,
                                                rememberedButton,
                                                forgottenButton])
        reviewButtons.orientation = .horizontal
        reviewButtons.spacing = DesignSystem.space8
        let reviewTitle = DesignSystem.sidebarTitle("今日复习")
        let reviewStack = NSStackView(views: [reviewTitle,
                                              learningSummaryLabel,
                                              reviewCardLabel,
                                              reviewButtons])
        reviewStack.orientation = .vertical
        reviewStack.alignment = .leading
        reviewStack.spacing = DesignSystem.space8
        let reviewCard = DesignSystem.card(reviewStack)

        let columns: [(String, String, CGFloat)] = [
            ("lemma", "词条", 220), ("lang", "语言", 56),
            ("translate", "翻译", 56), ("requery", "再查", 56),
            ("playO", "原文点击", 72), ("playT", "译文点击", 72),
            ("days", "独立天", 64), ("tags", "标签", 160),
        ]
        for (id, title, width) in columns {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            col.title = title
            col.width = width
            tableView.addTableColumn(col)
        }
        tableView.dataSource = self
        tableView.delegate = self
        tableView.usesAlternatingRowBackgroundColors = true
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.documentView = tableView
        // 词条区内部滚动、随窗口伸缩，不无限撑长（§4.12）
        scroll.heightAnchor.constraint(
            greaterThanOrEqualToConstant: 120).isActive = true
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)

        detailLabel.font = DesignSystem.hintFont
        detailLabel.lineBreakMode = .byWordWrapping
        detailLabel.usesSingleLineMode = false
        detailLabel.cell?.wraps = true
        detailLabel.stringValue = "选择一行查看词条详情。标签为弱信号候选，不代表能力判定。"

        collectCheck.target = self
        collectCheck.action = #selector(toggleCollect)
        retrievalCheck.target = self
        retrievalCheck.action = #selector(toggleRetrieval)
        excludedField.placeholderString = "排除 App 的 bundle id，如 com.apple.mail"
        let excludeButton = NSButton(title: "排除该 App", target: self,
                                     action: #selector(addExcludedApp))
        let privacyRow = NSStackView(views: [collectCheck, retrievalCheck,
                                             excludedField, excludeButton])
        privacyRow.orientation = .horizontal
        privacyRow.spacing = DesignSystem.space8

        // 删除入口统一红色，点击后弹确认框
        let deleteTermButton = GuardedDeleteButton(title: "删除选中词条")
        deleteTermButton.onConfirm = { [weak self] in
            self?.deleteSelectedTerm()
        }
        deleteTermButton.onStateHint = { [weak self] hint in
            self?.detailLabel.stringValue = hint
        }
        let exportButton = NSButton(title: "导出记忆 JSON", target: self,
                                    action: #selector(exportMemory))
        let exportMdButton = NSButton(title: "导出 .md 记忆", target: self,
                                      action: #selector(exportMarkdown))
        let deleteHistoryButton = GuardedDeleteButton(title: "删除历史")
        deleteHistoryButton.onConfirm = { [weak self] in
            self?.deleteHistory()
        }
        deleteHistoryButton.onStateHint = { [weak self] hint in
            self?.detailLabel.stringValue = hint
        }
        let clearButton = GuardedDeleteButton(title: "清空全部记忆")
        clearButton.onConfirm = { [weak self] in
            self?.clearAllMemory()
        }
        clearButton.onStateHint = { [weak self] hint in
            self?.detailLabel.stringValue = hint
        }
        let dangerRow = NSStackView(views: [deleteTermButton, exportButton,
                                            exportMdButton,
                                            deleteHistoryButton, clearButton])
        dangerRow.orientation = .horizontal
        dangerRow.spacing = DesignSystem.space8

        let pageTitle = DesignSystem.pageTitle("我的记忆")
        let pageHint = DesignSystem.pageDescription(
            "Wuglow 了解你什么：待确认候选确认后才生效，词条次数只是行为事实，不代表掌握程度。")
        let stack = NSStackView(views: [pageTitle, pageHint, reviewCard,
                                        filterRow, quickRow, candidateLabel,
                                        candidateRow, scroll,
                                        detailLabel, privacyRow, dangerRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = DesignSystem.space12
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor,
                                       constant: 26),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor,
                                           constant: 30),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor,
                                            constant: -30),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor,
                                          constant: -30),
            pageHint.widthAnchor.constraint(equalTo: stack.widthAnchor),
            reviewCard.widthAnchor.constraint(equalTo: stack.widthAnchor),
            reviewStack.widthAnchor.constraint(
                equalTo: reviewCard.widthAnchor, constant: -40),
            learningSummaryLabel.widthAnchor.constraint(
                equalTo: reviewStack.widthAnchor),
            reviewCardLabel.widthAnchor.constraint(
                equalTo: reviewStack.widthAnchor),
            filterRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            detailLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            candidateLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            candidateRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            candidatePopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 320),
            privacyRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            quickRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            dangerRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            searchField.widthAnchor.constraint(greaterThanOrEqualToConstant: 180),
            excludedField.widthAnchor.constraint(greaterThanOrEqualToConstant: 200),
        ])
        rootView = stack
    }



    // MARK: 学习闭环（主动回忆，默认不推送、不弹窗）

    private func refreshLearning(message: String? = nil) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let service = DataLayer.shared.memoryService
            let queue = service?.learningQueue() ?? []
            let summary = service?.learningSummary() ?? LearningSummary()
            DispatchQueue.main.async {
                guard let self else { return }
                self.reviewQueue = queue
                self.reviewRevealed = false
                self.learningSummaryLabel.stringValue =
                    "\(summary.emptyMessage) · 今日已复习 \(summary.reviewedToday)"
                    + "（记得 \(summary.rememberedToday) / 不记得 \(summary.forgottenToday)）"
                    + " · 稳定间隔 \(summary.stableCount) 个"
                    + (message.map { " · \($0)" } ?? "")
                self.renderReviewCard()
            }
        }
    }

    private func renderReviewCard() {
        guard let card = reviewQueue.first else {
            reviewCardLabel.stringValue =
                "暂无待复习词条。翻译并跨天再查后，到期词会出现在这里。"
            revealReviewButton.isEnabled = false
            rememberedButton.isEnabled = false
            forgottenButton.isEnabled = false
            return
        }
        let answer = reviewRevealed
            ? "\n译法：\(card.translation)\n\(card.context)"
            : "\n先在心里想一想，再点「显示译法」。"
        reviewCardLabel.stringValue =
            "\(card.state.lemma)  ·  \(card.reason)\(answer)"
        revealReviewButton.isEnabled = !reviewRevealed
        rememberedButton.isEnabled = reviewRevealed
        forgottenButton.isEnabled = reviewRevealed
    }

    @objc private func revealReview() {
        reviewRevealed = true
        renderReviewCard()
    }

    @objc private func markRemembered() { recordReview(.remembered) }
    @objc private func markForgotten() { recordReview(.forgotten) }

    private func recordReview(_ feedback: ReviewFeedback) {
        guard let card = reviewQueue.first else { return }
        revealReviewButton.isEnabled = false
        rememberedButton.isEnabled = false
        forgottenButton.isEnabled = false
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let outcome = try? DataLayer.shared.memoryService?
                .recordReview(termID: card.state.termID, feedback: feedback)
            DispatchQueue.main.async {
                let days = outcome.map {
                    max(1, Int($0.stabilityDays.rounded()))
                } ?? 1
                self?.refreshLearning(
                    message: outcome == nil
                        ? "记忆采集已关闭，本次未记录"
                        : (feedback == .remembered
                            ? "已记下，下次约 \(days) 天后复习"
                            : "已记下，约 \(days) 天后再看"))
                self?.runSearch()
            }
        }
    }

    // MARK: 待确认候选（系统推断，未确认不生效；拒绝永久忽略）

    private func refreshCandidates() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            try? DataLayer.shared.memory?.generateCandidates()
            let pending = DataLayer.shared.memory?.pendingCandidates() ?? []
            let taught = DataLayer.shared.memory?.glossaryList(limit: 5) ?? []
            DispatchQueue.main.async {
                guard let self else { return }
                self.candidates = pending
                self.candidatePopup.removeAllItems()
                if pending.isEmpty {
                    self.candidatePopup.addItem(withTitle: "暂无待确认候选")
                } else {
                    self.candidatePopup.addItems(
                        withTitles: pending.map { $0.summary })
                }
                let taughtText = taught.isEmpty ? "暂无已教译法"
                    : taught.map { "\($0.term)→\($0.translation)"
                        + ($0.domain.isEmpty ? "" : "(\($0.domain))") }
                        .joined(separator: "、")
                self.candidateLabel.stringValue =
                    "待确认候选 \(pending.count) 条（系统根据多次查询推断，确认后才生效，拒绝后不再提）。"
                    + "已记住的译法：\(taughtText)"
            }
        }
    }

    @objc private func confirmCandidate() {
        let idx = candidatePopup.indexOfSelectedItem
        guard idx >= 0, idx < candidates.count else { return }
        let id = candidates[idx].id
        DispatchQueue.global(qos: .utility).async { [weak self] in
            try? DataLayer.shared.memory?.confirmCandidate(id: id)
            DispatchQueue.main.async {
                self?.detailLabel.stringValue = "已确认，译法已记住。"
                self?.refreshCandidates()
            }
        }
    }

    @objc private func rejectCandidate() {
        let idx = candidatePopup.indexOfSelectedItem
        guard idx >= 0, idx < candidates.count else { return }
        let id = candidates[idx].id
        DispatchQueue.global(qos: .utility).async { [weak self] in
            try? DataLayer.shared.memory?.rejectCandidate(id: id)
            DispatchQueue.main.async {
                self?.detailLabel.stringValue = "已拒绝，该词条不再提议。"
                self?.refreshCandidates()
            }
        }
    }

    // MARK: 查询（后台执行，代次号防过期结果覆盖）

    private var windowDays: Int? {
        switch windowPopup.indexOfSelectedItem {
        case 1: return 7
        case 2: return 30
        case 3: return 90
        default: return nil
        }
    }

    private func load(_ work: @escaping (MemoryQueryService) -> [TermState],
                      detail: String? = nil) {
        reloadGeneration += 1
        let generation = reloadGeneration
        detailLabel.stringValue = "加载中…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let result = DataLayer.shared.memoryQuery.map(work) ?? []
            DispatchQueue.main.async {
                guard self.reloadGeneration == generation else { return }
                self.rows = result
                self.selectedTermID = nil
                self.tableView.reloadData()
                self.detailLabel.stringValue = detail
                    ?? (result.isEmpty
                        ? "暂无记忆词条。翻译几次后，这里会出现你查过的词条。"
                        : "共 \(result.count) 个词条。选择一行查看详情。")
            }
        }
    }

    @objc private func runSearch() {
        var query = MemorySearchQuery()
        query.text = searchField.stringValue
        query.windowDays = windowDays
        query.minTranslateCount = Int64(minFreqField.integerValue)
        switch directionPopup.indexOfSelectedItem {
        case 1: query.sourceLang = "en"; query.targetLang = "zh"
        case 2: query.sourceLang = "zh"; query.targetLang = "en"
        default: break
        }
        query.status = ["all", "high_frequency", "hard_candidate",
                        "new_candidate", "due"][max(0, statusPopup.indexOfSelectedItem)]
        load { $0.search(query) }
    }

    @objc private func showHighFrequency() {
        let days = windowDays ?? 7
        load { $0.highFrequencyTerms(windowDays: days, minContexts: 1) }
    }

    @objc private func showHard() {
        let days = windowDays ?? 30
        load { $0.hardTerms(windowDays: days) }
    }

    @objc private func showDue() {
        load { $0.dueReviews().map { $0.state } }
    }

    @objc private func showProfile() {
        let days = windowDays ?? 30
        reloadGeneration += 1
        let generation = reloadGeneration
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let profile = DataLayer.shared.memoryQuery?
                .profile(windowDays: days)
            DispatchQueue.main.async {
                guard self.reloadGeneration == generation,
                      let profile else { return }
                let sources = profile.topSources
                    .map { "\($0.source) \($0.count)" }.joined(separator: "、")
                let directions = profile.directionCounts
                    .sorted { $0.value > $1.value }
                    .map { "\($0.key) \($0.value)" }.joined(separator: "、")
                self.detailLabel.stringValue =
                    "近 \(days) 天：\(profile.evidenceSummary)；"
                    + "原文点击 \(profile.playOriginalClick)、"
                    + "译文点击 \(profile.playTranslationClick)、"
                    + "自动播放 \(profile.autoPlayCount)；"
                    + "来源 \(sources.isEmpty ? "无" : sources)；"
                    + "方向 \(directions.isEmpty ? "无" : directions)；"
                    + "置信度 \(String(format: "%.2f", profile.confidence))（弱信号）"
            }
        }
    }

    // MARK: 表格

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView,
                   viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < rows.count, let id = tableColumn?.identifier.rawValue
        else { return nil }
        let st = rows[row]
        let text: String
        switch id {
        case "lemma": text = st.lemma
        case "lang": text = st.lang
        case "translate": text = "\(st.windowTranslateCount)"
        case "requery": text = "\(st.requeryCount)"
        case "playO": text = "\(st.playOriginalClick)"
        case "playT": text = "\(st.playTranslationClick)"
        case "days": text = "\(st.distinctDays)"
        case "tags": text = st.tags.joined(separator: ", ")
        default: text = ""
        }
        let field = NSTextField(labelWithString: text)
        field.font = DesignSystem.secondaryButtonFont
        field.lineBreakMode = .byTruncatingTail
        return field
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = tableView.selectedRow
        guard row >= 0, row < rows.count else { return }
        let termID = rows[row].termID
        selectedTermID = termID
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let detail = DataLayer.shared.memoryQuery?.termDetail(termID: termID)
            DispatchQueue.main.async {
                guard let self, self.selectedTermID == termID,
                      let detail else { return }
                let apps = detail.contexts
                    .map { "\($0.app.isEmpty ? "未知App" : $0.app) ×\($0.count)" }
                    .joined(separator: "、")
                let recent = detail.recentEvents.prefix(5)
                    .map { "\($0.action)/\($0.source)" }
                    .joined(separator: "、")
                self.detailLabel.stringValue =
                    "\(detail.state.lemma)：\(detail.evidenceSummary)；"
                    + "上下文 \(apps.isEmpty ? "无" : apps)；"
                    + "近期事件 \(recent.isEmpty ? "无" : recent)；"
                    + "置信度 \(String(format: "%.2f", detail.confidence))"
            }
        }
    }

    // MARK: 隐私与删除（二次确认，后台执行）

    private func refreshSettings() {
        guard let settings = DataLayer.shared.memoryService?.settings else {
            detailLabel.stringValue = "记忆数据层未就绪（数据库异常时翻译不受影响）。"
            return
        }
        collectCheck.state = settings.collectEnabled ? .on : .off
        retrievalCheck.state = settings.retrievalEnabled ? .on : .off
        if !settings.excludedApps.isEmpty {
            excludedField.placeholderString =
                "已排除：\(settings.excludedApps.sorted().joined(separator: ", "))"
        }
    }

    @objc private func toggleCollect() {
        let on = collectCheck.state == .on
        DispatchQueue.global(qos: .utility).async {
            try? DataLayer.shared.memoryService?.settings.setCollectEnabled(on)
        }
    }

    @objc private func toggleRetrieval() {
        let on = retrievalCheck.state == .on
        DispatchQueue.global(qos: .utility).async { [weak self] in
            try? DataLayer.shared.memoryService?.settings
                .setRetrievalEnabled(on)
            DispatchQueue.main.async { self?.runSearch() }
        }
    }

    @objc private func addExcludedApp() {
        let app = excludedField.stringValue
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !app.isEmpty else { return }
        confirm(title: "排除该 App？",
                message: "此后在该 App 中复制不自动翻译、不记录翻译行为，并删除已记录的该 App 事件。手动划词/截图仍可翻译但不采集。关闭记忆采集只停止写入本地记忆，不会停止翻译请求发送。") {
            DispatchQueue.global(qos: .utility).async { [weak self] in
                try? DataLayer.shared.memoryService?.addExcludedApp(app)
                DispatchQueue.main.async {
                    self?.excludedField.stringValue = ""
                    self?.refreshSettings()
                    self?.runSearch()
                }
            }
        }
    }

    private func deleteSelectedTerm() {
        guard let termID = selectedTermID else {
            detailLabel.stringValue = "先在列表中选中一个词条。"
            return
        }
        detailLabel.stringValue = "正在删除该词条的全部事件与统计…"
        DispatchQueue.global(qos: .utility).async { [weak self] in
            try? DataLayer.shared.memoryService?.deleteTerm(termID)
            // 删除后同步 .md 三文件（派生视图与数据库一致）
            _ = DataLayer.shared.exportMemoryMarkdown()
            DispatchQueue.main.async { self?.runSearch() }
        }
    }

    private func deleteHistory() {
        detailLabel.stringValue = "正在删除事件日志与翻译历史（词条聚合保留）…"
        DispatchQueue.global(qos: .utility).async { [weak self] in
            try? DataLayer.shared.memoryService?.deleteHistory()
            _ = DataLayer.shared.exportMemoryMarkdown()
            DispatchQueue.main.async { self?.runSearch() }
        }
    }

    private func clearAllMemory() {
        detailLabel.stringValue = "正在清空全部记忆…"
        DispatchQueue.global(qos: .utility).async { [weak self] in
            try? DataLayer.shared.memoryService?.deleteAllMemory()
            _ = DataLayer.shared.exportMemoryMarkdown()
            DispatchQueue.main.async {
                self?.refreshCandidates()
                self?.runSearch()
            }
        }
    }

    @objc private func exportMemory() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "无感翻译记忆导出.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let data = try? DataLayer.shared.memoryService?.exportJSON()
            DispatchQueue.main.async {
                if let data {
                    try? data.write(to: url)
                    self?.detailLabel.stringValue = "已导出到 \(url.path)"
                } else {
                    self?.detailLabel.stringValue = "导出失败：数据层未就绪。"
                }
            }
        }
    }

    /// 生成 MEMORY.md/STYLE.md/PROFILE.md 到数据目录并在 Finder 中显示。
    @objc private func exportMarkdown() {
        detailLabel.stringValue = "正在生成 .md 记忆…"
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let paths = DataLayer.shared.exportMemoryMarkdown()
            DispatchQueue.main.async {
                guard let self else { return }
                if let paths, let first = paths.first {
                    self.detailLabel.stringValue =
                        "已生成 MEMORY.md / STYLE.md / PROFILE.md："
                        + (first as NSString).deletingLastPathComponent
                    NSWorkspace.shared.activateFileViewerSelecting(
                        paths.map { URL(fileURLWithPath: $0) })
                } else {
                    self.detailLabel.stringValue = "生成失败：数据层未就绪。"
                }
            }
        }
    }

    private func confirm(title: String, message: String,
                         action: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "确认")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn { action() }
    }
}

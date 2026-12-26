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
        alert.informativeText = "「\(LongTextLayout.truncated(original, limit: 60))」以后按你改的译法记（可按领域区分）。这是你明确指定的记忆，优先级最高。"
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


/// 记忆页按用户任务分四步：今日复习 → 点词条看详情 →
/// 加入复习/确认译法 → 管理导出删除。高级统计收进折叠区。
/// 全页内部滚动；长文本只在详情滚动区换行，表格截断，禁止撑窗。
final class MemoryPanelWindowController: NSWindowController,
    NSTableViewDataSource, NSTableViewDelegate {
    private let searchField = NSTextField()
    private let windowPopup = NSPopUpButton()
    private let directionPopup = NSPopUpButton()
    private let statusPopup = NSPopUpButton()
    private let minFreqField = NSTextField()
    private let tableView = NSTableView()
    private let feedbackLabel = DesignSystem.wrappingLabel(
        "先看第一步今日复习；没有到期词时，在第二步点一个词条，再加入今日复习。",
        font: DesignSystem.hintFont, color: DesignSystem.secondaryText)
    private let detailScroll: NSScrollView
    private let detailText: NSTextView
    private let reviewScroll: NSScrollView
    private let reviewText: NSTextView
    private let profileScroll: NSScrollView
    private let profileText: NSTextView
    private let pageScroll = NSScrollView()
    private let collectCheck = NSButton(checkboxWithTitle: "记录记忆（采集）",
                                        target: nil, action: nil)
    private let retrievalCheck = NSButton(checkboxWithTitle: "允许检索记忆",
                                          target: nil, action: nil)
    private let excludedField = NSTextField()
    private let candidatePopup = NSPopUpButton()
    private let candidateLabel = DesignSystem.wrappingLabel(
        "待确认候选：加载中…", font: DesignSystem.hintFont,
        color: DesignSystem.secondaryText)
    private var candidates: [TeachCandidate] = []
    private let learningSummaryLabel = DesignSystem.wrappingLabel(
        "今日复习：加载中…", font: DesignSystem.secondaryButtonFont)
    private let revealReviewButton = NSButton(title: "显示译法", target: nil, action: nil)
    private let rememberedButton = NSButton(title: "记得", target: nil, action: nil)
    private let forgottenButton = NSButton(title: "不记得", target: nil, action: nil)
    private let speakOriginalButton = NSButton(title: "🔊 原文", target: nil, action: nil)
    private let speakTranslationButton = NSButton(title: "🔊 译文", target: nil, action: nil)
    private let copyDetailButton = NSButton(title: "复制译法", target: nil, action: nil)
    private let correctDetailButton = NSButton(title: "纠正译法", target: nil, action: nil)
    private let addReviewButton = NSButton(title: "加入今日复习", target: nil, action: nil)
    private let confirmDetailCandidateButton = NSButton(
        title: "暂无待确认候选", target: nil, action: nil)
    private let rejectDetailCandidateButton = NSButton(
        title: "拒绝（不再提醒）", target: nil, action: nil)
    private let candidateStatusLabel = DesignSystem.wrappingLabel(
        MemoryFlow.candidateStatusText(status: "none"),
        font: DesignSystem.hintFont, color: DesignSystem.secondaryText)
    private var advancedStack: NSStackView?
    private var advancedButton: NSButton?
    private var reviewQueue: [ReviewCard] = []
    private var reviewRevealed = false
    private var rows: [TermState] = []
    private var selectedDetail: TermDetail?
    private var selectedCandidate: TeachCandidate?
    private var rootView: NSView?
    var embeddableContentView: NSView? { rootView }
    func refresh() {
        refreshSettings(); refreshCandidates(); refreshLearning(); runSearch()
    }
    private var selectedTermID: String?
    private var reloadGeneration = 0

    override init(window: NSWindow?) {
        let (ds, dt) = DesignSystem.scrollingText(height: 150)
        let (rs, rt) = DesignSystem.scrollingText(height: 110)
        let (ps, pt) = DesignSystem.scrollingText(height: 110)
        detailScroll = ds; detailText = dt
        reviewScroll = rs; reviewText = rt
        profileScroll = ps; profileText = pt
        super.init(window: window)
        buildUI()
        refreshSettings()
        refreshCandidates()
        refreshLearning()
        runSearch()
    }

    required init?(coder: NSCoder) {
        let (ds, dt) = DesignSystem.scrollingText(height: 150)
        let (rs, rt) = DesignSystem.scrollingText(height: 110)
        let (ps, pt) = DesignSystem.scrollingText(height: 110)
        detailScroll = ds; detailText = dt
        reviewScroll = rs; reviewText = rt
        profileScroll = ps; profileText = pt
        super.init(coder: coder)
    }

    convenience init() {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 560),
                           styleMask: [.titled, .closable, .resizable],
                           backing: .buffered, defer: false)
        win.title = "记忆面板"
        win.minSize = NSSize(width: 520, height: 420)
        win.center()
        self.init(window: win)
    }

    private func stepTitle(_ index: Int, _ hint: String) -> NSView {
        let title = DesignSystem.sidebarTitle(MemoryFlow.steps[index])
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        let label = DesignSystem.wrappingLabel(
            hint, font: DesignSystem.hintFont,
            color: DesignSystem.secondaryText)
        let stack = NSStackView(views: [title, label])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        label.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        return stack
    }

    /// 按钮两列纵向排布：窄窗也不把文字截断成歧义词。
    private func buttonRow(_ buttons: [NSButton]) -> NSStackView {
        for b in buttons {
            b.bezelStyle = .rounded
            b.cell?.wraps = true
            b.cell?.lineBreakMode = .byWordWrapping
            b.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        var rows: [NSView] = []
        var i = 0
        while i < buttons.count {
            let pair = Array(buttons[i..<min(i + 2, buttons.count)])
            let row = NSStackView(views: pair)
            row.orientation = .horizontal
            row.distribution = .fillEqually
            row.spacing = DesignSystem.space8
            row.translatesAutoresizingMaskIntoConstraints = false
            rows.append(row)
            i += 2
        }
        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = DesignSystem.space8
        stack.translatesAutoresizingMaskIntoConstraints = false
        for row in rows {
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        return stack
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
        for popup in [windowPopup, directionPopup, statusPopup] {
            popup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        searchField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        minFreqField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        minFreqField.widthAnchor.constraint(equalToConstant: 72).isActive = true

        let searchButton = NSButton(title: "检索", target: self,
                                    action: #selector(runSearch))
        let searchRow = NSStackView(views: [searchField, searchButton])
        searchRow.orientation = .horizontal
        searchRow.spacing = DesignSystem.space8
        searchRow.translatesAutoresizingMaskIntoConstraints = false
        let filterRow = NSStackView(views: [windowPopup, directionPopup,
                                            statusPopup, minFreqField])
        filterRow.orientation = .vertical
        filterRow.alignment = .leading
        filterRow.spacing = DesignSystem.space8
        filterRow.translatesAutoresizingMaskIntoConstraints = false
        let highButton = NSButton(title: "高发词", target: self,
                                  action: #selector(showHighFrequency))
        let hardButton = NSButton(title: "难记候选", target: self,
                                  action: #selector(showHard))
        let dueButton = NSButton(title: "到期复习", target: self,
                                 action: #selector(showDue))
        let quickRow = buttonRow([highButton, hardButton, dueButton])

        // 第一步：今日复习
        revealReviewButton.target = self
        revealReviewButton.action = #selector(revealReview)
        rememberedButton.target = self
        rememberedButton.action = #selector(markRemembered)
        forgottenButton.target = self
        forgottenButton.action = #selector(markForgotten)
        let reviewButtons = buttonRow([revealReviewButton, rememberedButton,
                                       forgottenButton])
        let reviewHint = DesignSystem.wrappingLabel(
            "先自己想译法，再点「显示译法」对照：点「记得」下次间隔拉长（至少约6天）；点「不记得」约1天后再出现。没有到期词时在下面点词条加入今日复习。",
            font: DesignSystem.hintFont, color: DesignSystem.secondaryText)
        let reviewStack = NSStackView(views: [learningSummaryLabel, reviewScroll,
                                              reviewButtons, reviewHint])
        reviewStack.orientation = .vertical
        reviewStack.alignment = .leading
        reviewStack.spacing = DesignSystem.space8
        reviewStack.translatesAutoresizingMaskIntoConstraints = false
        let reviewCard = DesignSystem.card(reviewStack)

        // 第二步：词条列表（截断）+ 详情（换行滚动）
        let columns: [(String, String, CGFloat, CGFloat)] = [
            ("lemma", "查过的词/句", 260, 140), ("lang", "语言", 56, 44),
            ("translate", "查过次数", 72, 56), ("days", "出现天数", 72, 56),
            ("tags", "分类标签", 150, 80),
        ]
        for (id, title, width, minWidth) in columns {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            col.title = title
            col.width = width
            col.minWidth = minWidth
            col.maxWidth = id == "lemma" ? 10000 : 220
            tableView.addTableColumn(col)
        }
        DesignSystem.configureTable(tableView)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.rowHeight = 24
        let tableScroll = NSScrollView()
        tableScroll.documentView = tableView
        DesignSystem.configureScrollView(tableScroll, bottomInset: 24)
        tableScroll.translatesAutoresizingMaskIntoConstraints = false
        tableScroll.heightAnchor.constraint(equalToConstant: 216).isActive = true
        tableScroll.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        detailText.textContainerInset = NSSize(width: 10, height: 18)
        DesignSystem.configureScrollView(detailScroll, bottomInset: 28)
        detailText.string = "词条详情\n\n点下方任意词条，这里会直接同时显示原文、译法和朗读按钮，不需要先加入今日复习。"
        speakOriginalButton.target = self
        speakOriginalButton.action = #selector(speakDetailOriginal)
        speakTranslationButton.target = self
        speakTranslationButton.action = #selector(speakDetailTranslation)
        copyDetailButton.target = self
        copyDetailButton.action = #selector(copyDetailTranslation)
        correctDetailButton.target = self
        correctDetailButton.action = #selector(correctDetail)
        let detailButtons = buttonRow([speakOriginalButton, speakTranslationButton,
                                       copyDetailButton, correctDetailButton])
        addReviewButton.target = self
        addReviewButton.action = #selector(addSelectedToReview)
        addReviewButton.bezelStyle = .rounded
        addReviewButton.font = DesignSystem.primaryButtonFont
        let detailStack = NSStackView(views: [detailScroll, detailButtons,
                                              addReviewButton])
        detailStack.orientation = .vertical
        detailStack.alignment = .leading
        detailStack.spacing = DesignSystem.space8
        detailStack.translatesAutoresizingMaskIntoConstraints = false
        let detailCard = DesignSystem.card(detailStack)

        // 候选确认收进「更多/管理记忆」，主页面不平铺
        confirmDetailCandidateButton.target = self
        confirmDetailCandidateButton.action = #selector(confirmSelectedCandidate)
        rejectDetailCandidateButton.target = self
        rejectDetailCandidateButton.action = #selector(rejectSelectedCandidate)
        let actionButtons = buttonRow([confirmDetailCandidateButton,
                                       rejectDetailCandidateButton])
        let candidateDest = DesignSystem.wrappingLabel(
            MemoryFlow.candidateDestination, font: DesignSystem.hintFont,
            color: DesignSystem.secondaryText)
        candidatePopup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let confirmCandButton = NSButton(title: "确认所选候选", target: self,
                                         action: #selector(confirmCandidate))
        let rejectCandButton = NSButton(title: "拒绝所选候选（不再提醒）", target: self,
                                        action: #selector(rejectCandidate))
        let candidateButtons = buttonRow([confirmCandButton, rejectCandButton])
        let candidateStack = NSStackView(views: [candidateStatusLabel, actionButtons,
                                                 candidateDest, candidateLabel,
                                                 candidatePopup, candidateButtons])
        candidateStack.orientation = .vertical
        candidateStack.alignment = .leading
        candidateStack.spacing = DesignSystem.space8
        candidateStack.translatesAutoresizingMaskIntoConstraints = false
        let candidateCard = DesignSystem.card(candidateStack)

        // 第四步：管理（高级信息折叠，不抢主流程）
        collectCheck.target = self
        collectCheck.action = #selector(toggleCollect)
        retrievalCheck.target = self
        retrievalCheck.action = #selector(toggleRetrieval)
        excludedField.placeholderString = "排除 App 的 bundle id，如 com.apple.mail"
        excludedField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let excludeButton = NSButton(title: "排除该 App", target: self,
                                     action: #selector(addExcludedApp))
        excludeButton.bezelStyle = .rounded
        let privacyRow = NSStackView(views: [collectCheck, retrievalCheck])
        privacyRow.orientation = .vertical
        privacyRow.alignment = .leading
        privacyRow.spacing = DesignSystem.space8
        privacyRow.translatesAutoresizingMaskIntoConstraints = false
        let excludeRow = NSStackView(views: [excludedField, excludeButton])
        excludeRow.orientation = .horizontal
        excludeRow.spacing = DesignSystem.space8
        excludeRow.translatesAutoresizingMaskIntoConstraints = false

        let deleteTermButton = GuardedDeleteButton(title: "删除选中词条")
        deleteTermButton.onConfirm = { [weak self] in self?.deleteSelectedTerm() }
        let exportButton = NSButton(title: "导出记忆 JSON", target: self,
                                    action: #selector(exportMemory))
        let exportMdButton = NSButton(title: "导出 .md 记忆", target: self,
                                      action: #selector(exportMarkdown))
        let exportRow = buttonRow([exportButton, exportMdButton])
        let deleteHistoryButton = GuardedDeleteButton(title: "删除历史")
        deleteHistoryButton.onConfirm = { [weak self] in self?.deleteHistory() }
        let clearButton = GuardedDeleteButton(title: "清空全部记忆")
        clearButton.onConfirm = { [weak self] in self?.clearAllMemory() }
        let dangerRow = NSStackView(views: [deleteTermButton, deleteHistoryButton,
                                            clearButton])
        dangerRow.orientation = .vertical
        dangerRow.alignment = .leading
        dangerRow.spacing = DesignSystem.space8
        dangerRow.translatesAutoresizingMaskIntoConstraints = false
        let profileButton = NSButton(title: "查看画像概览", target: self,
                                     action: #selector(showProfile))
        profileButton.bezelStyle = .rounded
        profileText.string = "画像概览是弱信号统计，只在你主动查看时显示。"
        let moreTitle = DesignSystem.sidebarTitle("更多 / 管理记忆")
        let filterTitle = DesignSystem.wrappingLabel(
            "筛选与快捷查看（高发词 / 难记候选 / 到期复习）",
            font: DesignSystem.hintFont, color: DesignSystem.secondaryText)
        let candidateTitle = DesignSystem.wrappingLabel(
            "确认系统提议的译法", font: DesignSystem.hintFont,
            color: DesignSystem.secondaryText)
        let advanced = NSStackView(views: [moreTitle, filterTitle,
                                           filterRow, quickRow,
                                           profileButton, profileScroll,
                                           privacyRow, excludeRow,
                                           dangerRow])
        advanced.orientation = .vertical
        advanced.alignment = .leading
        advanced.spacing = DesignSystem.space8
        advanced.translatesAutoresizingMaskIntoConstraints = false
        advanced.isHidden = true
        advancedStack = advanced
        let advButton = NSButton(title: "更多 / 管理记忆",
                                 target: self, action: #selector(toggleAdvanced))
        advButton.bezelStyle = .rounded
        advButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        advancedButton = advButton

        // 页尾留白 spacer：滚到底时最后一行/按钮与窗口底边之间留 ≥24pt，
        // 不只靠 contentInset（p2d 实测词条列表滚到底仍贴底被切）。
        let bottomSpacer = NSView()
        bottomSpacer.translatesAutoresizingMaskIntoConstraints = false
        bottomSpacer.heightAnchor.constraint(equalToConstant: 36).isActive = true
        let pageTitle = DesignSystem.pageHeader("我的记忆", badge: "已实现")
        let pageHint = DesignSystem.pageDescription(
            "先复习；没有到期词就点一个词条加入今日复习。筛选、候选确认和导出删除都在「更多 / 管理记忆」里。")
        // 原型：三层 layers 卡（Identity 只读 / Soul 可调 / Memory 可确认删除）
        func layerRow(_ name: String, _ desc: String,
                      _ badge: String, planned: Bool = false,
                      readonly: Bool = false) -> NSView {
            let t = DesignSystem.truncatingLabel(
                name, font: .systemFont(ofSize: 13.5, weight: .semibold),
                color: DesignSystem.protoText)
            let d = DesignSystem.mutedTextLabel(desc)
            let texts = DesignSystem.vStack([t, d], spacing: 2)
            let row = NSStackView(views: [
                texts, DesignSystem.badge(badge, planned: planned,
                                          readonly: readonly)])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 12
            row.translatesAutoresizingMaskIntoConstraints = false
            return row
        }
        // 徽标保持胶囊宽靠左，不被 vStack 满宽拉成整条
        func badgeLine(_ badge: NSTextField) -> NSView {
            let row = NSStackView(views: [badge, NSView()])
            row.orientation = .horizontal
            row.spacing = 0
            row.translatesAutoresizingMaskIntoConstraints = false
            return row
        }
        let layersCard = DesignSystem.card(DesignSystem.vStack([
            layerRow("产品身份 Identity", "Wuglow 是谁、守什么底线。产品定义，改不了。",
                     "只读 ›", readonly: true),
            layerRow("Wuglow 的灵魂 Soul", "它怎么说话、怎么取舍译法。你可以调，有版本，可恢复默认。",
                     "你可调 ›"),
            layerRow("我的记忆 Memory", "它记住的关于你的事。每条带来源与可信度，你说了算。",
                     "你可确认 / 删除"),
        ], spacing: 12))
        // 本地自动 / AI 辅助 grid2（AI 规划中，不伪装已实现）
        let localCard = DesignSystem.card(DesignSystem.vStack([
            DesignSystem.cardTitle("本地自动记忆"),
            badgeLine(DesignSystem.badge("运行中 · 默认开")),
            DesignSystem.bodyText(
                "由本机代码按规则整理查询、朗读与纠错，离线可用、不依赖 AI、不联网。"
                + "不用开 AI，Wuglow 也会记住——本地记忆是基础，AI 只是可选的整理增强。"),
            DesignSystem.mutedTextLabel(
                "采集与检索开关在下方「更多 / 管理记忆」，设置页亦可调整。"),
        ], spacing: 10))
        let aiCard = DesignSystem.card(DesignSystem.vStack([
            DesignSystem.cardTitle("AI 辅助记忆"),
            badgeLine(DesignSystem.badge("规划中 · 默认关", planned: true)),
            DesignSystem.bodyText(
                "未开启，尚未实现。规划中开启须先看授权说明（服务商、发送数据、"
                + "是否离机、费用、保存与生效、取消）；关 AI 辅助 ≠ 关 AI 翻译，"
                + "也 ≠ 关本地记忆。确认前不生效、不影响翻译。"),
        ], spacing: 10))
        let memoryGrid = DesignSystem.grid2(localCard, aiCard)
        // 来源徽标四类严格区分
        // 四徽标两行排布：单行 intrinsic 约 560pt 会撑宽整页、
        // 挤压左侧导航（p2k 真机导航变窄根因之一）
        func badgePair(_ a: NSTextField, _ b: NSTextField) -> NSStackView {
            let row = NSStackView(views: [a, b, NSView()])
            row.orientation = .horizontal
            row.spacing = 8
            row.translatesAutoresizingMaskIntoConstraints = false
            return row
        }
        let badgeRow = NSStackView(views: [
            badgePair(DesignSystem.badge("来源：本地规则生成"),
                      DesignSystem.badge("来源：AI 辅助推断（规划中）", planned: true)),
            badgePair(DesignSystem.badge("来源：用户明确指定"),
                      DesignSystem.badge("来源：用户确认", readonly: true)),
        ])
        badgeRow.orientation = .vertical
        badgeRow.alignment = .leading
        badgeRow.spacing = 8
        badgeRow.translatesAutoresizingMaskIntoConstraints = false
        let sourceCard = DesignSystem.card(DesignSystem.vStack([
            DesignSystem.cardTitle("来源徽标（四类严格区分）"),
            badgeRow,
            DesignSystem.mutedTextLabel(
                "本地规则：本机代码按行为计数/规则整理，离线不联网；"
                + "AI 推断：规划中，确认后才生效；用户指定优先级最高；"
                + "用户确认保留原来源依据。推断永远标注为推断，不冒充事实。"),
        ], spacing: 10))
        let stack = NSStackView(views: [
            pageTitle, pageHint, layersCard, memoryGrid, sourceCard,
            feedbackLabel,
            stepTitle(0, "先想译法，再点「显示译法」，最后标记记得或不记得。"),
            reviewCard,
            stepTitle(1, "搜索或点一行词条，下方详情会显示原文、译法和朗读；再点「加入今日复习」。"),
            searchRow, tableScroll, detailCard, // 列表先于详情，首屏可见
            candidateTitle, candidateCard, exportRow,
            advButton, advanced, bottomSpacer,
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = DesignSystem.space12
        stack.translatesAutoresizingMaskIntoConstraints = false

        DesignSystem.configureScrollView(pageScroll, bottomInset: 36)
        pageScroll.drawsBackground = false
        pageScroll.borderType = .noBorder
        pageScroll.translatesAutoresizingMaskIntoConstraints = false
        let doc = DesignSystem.FlippedDocumentView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(stack)
        pageScroll.documentView = doc
        // 外层容器底部留白：页面滚动视口下沿距窗口底 ≥24pt，
        // 词条列表容器不可能铺到窗口下沿（p2d 实测超出 49px 被裁，p2e 修复）。
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(pageScroll)
        content.addSubview(container)
        NSLayoutConstraint.activate([
            container.topAnchor.constraint(equalTo: content.topAnchor),
            container.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            container.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            pageScroll.topAnchor.constraint(equalTo: container.topAnchor),
            pageScroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            pageScroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            pageScroll.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -24),
            doc.widthAnchor.constraint(equalTo: pageScroll.contentView.widthAnchor),
            doc.heightAnchor.constraint(greaterThanOrEqualTo: pageScroll.contentView.heightAnchor),
            stack.topAnchor.constraint(equalTo: doc.topAnchor, constant: 26),
            stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 30),
            stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -30),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: doc.bottomAnchor, constant: -60),
            doc.heightAnchor.constraint(greaterThanOrEqualTo: stack.heightAnchor, constant: 86),
        ])
        // 所有区块满宽且可压缩：长文本只能换行/滚动，不能撑宽页面
        for view in stack.arrangedSubviews {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        for (card, inner) in [(reviewCard, reviewStack),
                              (detailCard, detailStack),
                              (candidateCard, candidateStack)] {
            inner.widthAnchor.constraint(equalTo: card.widthAnchor, constant: -40).isActive = true
            for view in inner.arrangedSubviews {
                view.widthAnchor.constraint(equalTo: inner.widthAnchor).isActive = true
            }
        }
        for view in advanced.arrangedSubviews {
            view.widthAnchor.constraint(equalTo: advanced.widthAnchor).isActive = true
        }
        DesignSystem.preventIntrinsicStretch(stack)
        // 防竖向压缩：doc 高度只设了 >= clip，若 stack 各区块可被压扁，
        // 求解器会把 doc 压到 clip 高、内容溢出贴底且滚不到最后一行
        // （p2d 实测 AXTable 铺到窗口下沿被切）。区块竖向抗压缩拉高，
        // doc 必须按内容全高生长，页面才能真正滚到底留白。
        stack.distribution = .fill
        stack.setContentCompressionResistancePriority(.defaultHigh, for: .vertical)
        stack.setContentHuggingPriority(.required, for: .vertical)
        for view in stack.arrangedSubviews {
            view.setContentCompressionResistancePriority(.defaultHigh, for: .vertical)
        }
        tableScroll.setContentCompressionResistancePriority(.required, for: .vertical)
        updateDetailButtons()
        rootView = container
    }

    @objc private func toggleAdvanced() {
        let show = advancedStack?.isHidden ?? true
        advancedStack?.isHidden = !show
        advancedButton?.title = show ? "收起更多 / 管理记忆" : "更多 / 管理记忆"
    }

    private func setFeedback(_ text: String) {
        feedbackLabel.stringValue = text
    }

    // MARK: 第一步 今日复习

    private func refreshLearning(message: String? = nil,
                                 preferTermID: String? = nil) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let service = DataLayer.shared.memoryService
            var queue = service?.learningQueue() ?? []
            if let preferTermID,
               let idx = queue.firstIndex(where: { $0.state.termID == preferTermID }) {
                let card = queue.remove(at: idx)
                queue.insert(card, at: 0)
            }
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
                if preferTermID != nil {
                    self.pageScroll.contentView.scroll(to: .zero)
                    self.pageScroll.reflectScrolledClipView(self.pageScroll.contentView)
                }
            }
        }
    }

    private func renderReviewCard() {
        guard let card = reviewQueue.first else {
            reviewText.string =
                "暂无待复习词条。\n在第二步点一个词条，再点「加入今日复习」，它会立刻出现在这里。"
            revealReviewButton.isEnabled = false
            rememberedButton.isEnabled = false
            forgottenButton.isEnabled = false
            return
        }
        let answer = reviewRevealed
            ? "\n\n译法：\(card.translation)\n上下文：\(card.context)"
            : "\n\n先在心里想一想，再点「显示译法」。"
        reviewText.string = "\(card.state.lemma)\n\(card.reason)\(answer)"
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
                let text = outcome == nil
                    ? "记忆采集已关闭，本次未记录"
                    : (feedback == .remembered
                        ? "已记下，下次约 \(days) 天后复习"
                        : "已记下，约 \(days) 天后再看")
                self?.setFeedback(text)
                self?.refreshLearning(message: text)
                self?.runSearch()
            }
        }
    }

    // MARK: 第三步 候选与加入复习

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
                    self.candidatePopup.addItems(withTitles: pending.map {
                        LongTextLayout.truncated($0.summary, limit: 70)
                    })
                }
                let taughtText = taught.isEmpty ? "暂无已教译法"
                    : taught.map {
                        "\(LongTextLayout.truncated($0.term, limit: 30))→"
                        + "\(LongTextLayout.truncated($0.translation, limit: 30))"
                        + ($0.domain.isEmpty ? "" : "(\($0.domain))")
                    }.joined(separator: "、")
                self.candidateLabel.stringValue =
                    "待确认候选 \(pending.count) 条。已记住的译法：\(taughtText)"
            }
        }
    }

    private func finishCandidateAction(ok: Bool, success: String) {
        setFeedback(ok ? success : "没有可处理的待确认候选，未做任何修改。")
        refreshCandidates()
        if let termID = selectedTermID { loadDetail(termID: termID) }
        runSearch()
    }

    @objc private func confirmCandidate() {
        let idx = candidatePopup.indexOfSelectedItem
        guard idx >= 0, idx < candidates.count else {
            setFeedback("暂无待确认候选：同一译法多次出现后系统才会提议。")
            return
        }
        let candidate = candidates[idx]
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let ok = (try? DataLayer.shared.memory?
                .confirmCandidate(id: candidate.id)) ?? false
            DispatchQueue.main.async {
                self?.finishCandidateAction(
                    ok: ok,
                    success: "已确认：「\(LongTextLayout.truncated(candidate.term, limit: 40))」"
                        + "→「\(LongTextLayout.truncated(candidate.translation, limit: 40))」"
                        + "已进入已记住的译法，以后优先使用。")
            }
        }
    }

    @objc private func rejectCandidate() {
        let idx = candidatePopup.indexOfSelectedItem
        guard idx >= 0, idx < candidates.count else {
            setFeedback("暂无待确认候选可拒绝。")
            return
        }
        let candidate = candidates[idx]
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let ok = (try? DataLayer.shared.memory?
                .rejectCandidate(id: candidate.id)) ?? false
            DispatchQueue.main.async {
                self?.finishCandidateAction(
                    ok: ok, success: "已拒绝该提议，系统不会再提。")
            }
        }
    }

    @objc private func confirmSelectedCandidate() {
        guard let candidate = selectedCandidate else {
            setFeedback(MemoryFlow.candidateStatusText(status: "none"))
            return
        }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let ok = (try? DataLayer.shared.memory?
                .confirmCandidate(id: candidate.id)) ?? false
            DispatchQueue.main.async {
                self?.finishCandidateAction(
                    ok: ok,
                    success: "已确认并进入已记住的译法，以后翻译优先使用。")
            }
        }
    }

    @objc private func rejectSelectedCandidate() {
        guard let candidate = selectedCandidate else {
            setFeedback("这个词条没有待确认提议可拒绝。")
            return
        }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let ok = (try? DataLayer.shared.memory?
                .rejectCandidate(id: candidate.id)) ?? false
            DispatchQueue.main.async {
                self?.finishCandidateAction(
                    ok: ok, success: "已拒绝该提议，系统不会再提。")
            }
        }
    }

    @objc private func addSelectedToReview() {
        guard let termID = selectedTermID, let detail = selectedDetail else {
            setFeedback("先在第二步点一个词条，再加入今日复习。")
            return
        }
        addReviewButton.isEnabled = false
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let ok = (try? DataLayer.shared.memoryService?
                .addToTodayReview(termID: termID)) ?? false
            DispatchQueue.main.async {
                guard let self else { return }
                self.addReviewButton.isEnabled = true
                if ok {
                    let text = "已加入今日复习：「\(LongTextLayout.truncated(detail.state.lemma, limit: 40))」"
                        + "已显示在第一步。"
                    self.setFeedback(text)
                    self.refreshLearning(message: text, preferTermID: termID)
                } else {
                    self.setFeedback(
                        "没能加入：这个词条还没有可用译法，或记忆采集/检索已关闭。先翻译一次或开启采集再试。")
                }
            }
        }
    }

    // MARK: 第二步 查询与详情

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
        setFeedback("加载词条中…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let result = DataLayer.shared.memoryQuery.map(work) ?? []
            DispatchQueue.main.async {
                guard self.reloadGeneration == generation else { return }
                self.rows = result
                self.tableView.reloadData()
                self.setFeedback(detail ?? (result.isEmpty
                    ? "暂无记忆词条。翻译几次后，这里会出现你查过的词条。"
                    : "共 \(result.count) 个词条。点一行看详情，再决定加入复习或确认译法。"))
                // 刷新后尽量保留原选中词条的详情，不让用户重新找
                if let termID = self.selectedTermID,
                   let row = result.firstIndex(where: { $0.termID == termID }) {
                    self.tableView.selectRowIndexes(
                        IndexSet(integer: row), byExtendingSelection: false)
                }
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
        profileText.string = "加载画像概览中…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let profile = DataLayer.shared.memoryQuery?.profile(windowDays: days)
            DispatchQueue.main.async {
                guard let self, let profile else {
                    self?.profileText.string = "画像概览暂不可用。"
                    return
                }
                let sources = profile.topSources
                    .map { "\($0.source) \($0.count)" }.joined(separator: "、")
                let directions = profile.directionCounts
                    .sorted { $0.value > $1.value }
                    .map { "\($0.key) \($0.value)" }.joined(separator: "、")
                self.profileText.string =
                    "近 \(days) 天画像概览（弱信号，不代表能力判定）\n"
                    + "\(profile.evidenceSummary)\n"
                    + "原文点击 \(profile.playOriginalClick)、译文点击 \(profile.playTranslationClick)、"
                    + "自动播放 \(profile.autoPlayCount)\n"
                    + "来源：\(sources.isEmpty ? "无" : sources)\n"
                    + "方向：\(directions.isEmpty ? "无" : directions)\n"
                    + "置信度：\(String(format: "%.2f", profile.confidence))"
            }
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView,
                   viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < rows.count, let id = tableColumn?.identifier.rawValue
        else { return nil }
        let st = rows[row]
        let text: String
        switch id {
        case "lemma": text = LongTextLayout.truncated(st.lemma, limit: 60)
        case "lang": text = st.lang == "zh" ? "中文" : (st.lang == "en" ? "英文" : st.lang)
        case "translate": text = "\(st.windowTranslateCount)"
        case "days": text = "\(st.distinctDays)"
        case "tags": text = LongTextLayout.truncated(
            st.tags.joined(separator: ", "), limit: 40)
        default: text = ""
        }
        let field = DesignSystem.truncatingLabel(
            text, font: DesignSystem.secondaryButtonFont)
        field.toolTip = st.lemma
        return field
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = tableView.selectedRow
        guard row >= 0, row < rows.count else { return }
        selectedTermID = rows[row].termID
        loadDetail(termID: rows[row].termID)
    }

    private func loadDetail(termID: String) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var detail = DataLayer.shared.memoryQuery?.termDetail(termID: termID)
            if detail != nil {
                detail?.presentation =
                    DataLayer.shared.memoryService?.presentation(termID: termID)
                    ?? TermPresentation()
            }
            let status = DataLayer.shared.memory?.candidateStatus(termID: termID)
                ?? "none"
            let candidate = DataLayer.shared.memory?.pendingCandidate(termID: termID)
            DispatchQueue.main.async {
                guard let self, self.selectedTermID == termID else { return }
                self.selectedDetail = detail
                self.selectedCandidate = candidate
                guard let detail else {
                    self.detailText.string = "这个词条详情暂不可用（记忆检索可能已关闭）。"
                    self.updateDetailButtons(status: status)
                    return
                }
                let apps = detail.contexts
                    .map { "\($0.app.isEmpty ? "未知App" : $0.app) ×\($0.count)" }
                    .joined(separator: "、")
                let translation = detail.presentation.translation.isEmpty
                    ? "暂无可用译法（先翻译一次，或点「纠正译法」直接指定）"
                    : detail.presentation.translation
                self.detailText.string =
                    "词条详情\n\n原文：\(detail.state.lemma)\n\n"
                    + "译法：\(translation)\n"
                    + "译法来源：\(detail.presentation.source.isEmpty ? "暂无" : detail.presentation.source)\n"
                    + "上下文：\(detail.presentation.context.isEmpty ? (apps.isEmpty ? "无" : apps) : detail.presentation.context)\n"
                    + "出现过的 App：\(apps.isEmpty ? "无" : apps)\n\n"
                    + "记录：\(detail.evidenceSummary)\n"
                    + "分类标签（系统按查词情况自动打的分类，如高发/难记）：\(detail.state.tags.isEmpty ? "无" : detail.state.tags.joined(separator: ", "))\n"
                    + "下一步：点「加入今日复习」去第一步复习，或确认/纠正译法。"
                self.candidateStatusLabel.stringValue =
                    MemoryFlow.candidateStatusText(status: status)
                self.updateDetailButtons(status: status)
            }
        }
    }

    private func updateDetailButtons(status: String = "none") {
        let hasDetail = selectedDetail != nil
        let hasTranslation = !(selectedDetail?.presentation.translation.isEmpty ?? true)
        speakOriginalButton.isEnabled = hasDetail
        speakTranslationButton.isEnabled = hasTranslation
        copyDetailButton.isEnabled = hasTranslation
        correctDetailButton.isEnabled = hasDetail
        addReviewButton.isEnabled = hasDetail
        confirmDetailCandidateButton.title =
            MemoryFlow.candidateButtonTitle(status: status)
        confirmDetailCandidateButton.isEnabled =
            status == "pending" && selectedCandidate != nil
        rejectDetailCandidateButton.isEnabled =
            status == "pending" && selectedCandidate != nil
    }

    private var detailOriginalLang: String {
        selectedDetail?.state.lang == "zh" ? "zh-CN" : "en-US"
    }
    private var detailTranslationLang: String {
        selectedDetail?.state.lang == "zh" ? "en-US" : "zh-CN"
    }

    @objc private func speakDetailOriginal() {
        guard let detail = selectedDetail else { return }
        SpeechService.shared.speak(detail.state.lemma,
                                   language: detailOriginalLang,
                                   kind: .original, trigger: "manual",
                                   entry: "memory")
    }

    @objc private func speakDetailTranslation() {
        guard let detail = selectedDetail,
              !detail.presentation.translation.isEmpty else { return }
        SpeechService.shared.speak(detail.presentation.translation,
                                   language: detailTranslationLang,
                                   kind: .translation, trigger: "manual",
                                   entry: "memory")
    }

    @objc private func copyDetailTranslation() {
        guard let detail = selectedDetail,
              !detail.presentation.translation.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(detail.presentation.translation,
                                       forType: .string)
        setFeedback("已复制译法。")
    }

    @objc private func correctDetail() {
        guard let detail = selectedDetail else { return }
        TeachUI.promptCorrection(original: detail.state.lemma,
                                 current: detail.presentation.translation) {
            [weak self] correct in
            self?.setFeedback("已记住你指定的译法，以后优先使用。")
            if let termID = self?.selectedTermID {
                self?.loadDetail(termID: termID)
            }
            self?.refreshCandidates()
            _ = correct
        }
    }

    // MARK: 第四步 管理

    private func refreshSettings() {
        guard let settings = DataLayer.shared.memoryService?.settings else {
            setFeedback("记忆数据层未就绪（数据库异常时翻译不受影响）。")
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
        DispatchQueue.global(qos: .utility).async { [weak self] in
            try? DataLayer.shared.memoryService?.settings.setCollectEnabled(on)
            DispatchQueue.main.async {
                self?.setFeedback(on ? "记忆采集已开启。" : "记忆采集已关闭，不再写入新记忆。")
            }
        }
    }

    @objc private func toggleRetrieval() {
        let on = retrievalCheck.state == .on
        DispatchQueue.global(qos: .utility).async { [weak self] in
            try? DataLayer.shared.memoryService?.settings.setRetrievalEnabled(on)
            DispatchQueue.main.async {
                self?.setFeedback(on ? "允许检索记忆已开启。" : "已关闭检索记忆，翻译不再使用已有记忆。")
                self?.refresh()
            }
        }
    }

    @objc private func addExcludedApp() {
        let app = excludedField.stringValue
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !app.isEmpty else {
            setFeedback("先填写要排除的 App bundle id。")
            return
        }
        confirm(title: "排除该 App？",
                message: "此后在该 App 中复制不自动翻译、不记录翻译行为，并删除已记录的该 App 事件。手动划词/截图仍可翻译但不采集。关闭记忆采集只停止写入本地记忆，不会停止翻译请求发送。") {
            DispatchQueue.global(qos: .utility).async { [weak self] in
                try? DataLayer.shared.memoryService?.addExcludedApp(app)
                DispatchQueue.main.async {
                    self?.excludedField.stringValue = ""
                    self?.setFeedback("已排除该 App。")
                    self?.refreshSettings()
                    self?.runSearch()
                }
            }
        }
    }

    private func deleteSelectedTerm() {
        guard let termID = selectedTermID else {
            setFeedback("先在第二步选中一个词条。")
            return
        }
        setFeedback("正在删除该词条的全部事件与统计…")
        DispatchQueue.global(qos: .utility).async { [weak self] in
            try? DataLayer.shared.memoryService?.deleteTerm(termID)
            _ = DataLayer.shared.exportMemoryMarkdown()
            DispatchQueue.main.async {
                self?.selectedTermID = nil
                self?.selectedDetail = nil
                self?.detailText.string = "词条已删除。点其他词条看详情。"
                self?.updateDetailButtons()
                self?.setFeedback("选中词条已删除。")
                self?.refreshLearning()
                self?.runSearch()
            }
        }
    }

    private func deleteHistory() {
        setFeedback("正在删除事件日志与翻译历史（词条聚合保留）…")
        DispatchQueue.global(qos: .utility).async { [weak self] in
            try? DataLayer.shared.memoryService?.deleteHistory()
            _ = DataLayer.shared.exportMemoryMarkdown()
            DispatchQueue.main.async {
                self?.setFeedback("历史已删除，词条聚合保留。")
                self?.runSearch()
            }
        }
    }

    private func clearAllMemory() {
        setFeedback("正在清空全部记忆…")
        DispatchQueue.global(qos: .utility).async { [weak self] in
            try? DataLayer.shared.memoryService?.deleteAllMemory()
            _ = DataLayer.shared.exportMemoryMarkdown()
            DispatchQueue.main.async {
                self?.selectedTermID = nil
                self?.selectedDetail = nil
                self?.detailText.string = "全部记忆已清空。"
                self?.updateDetailButtons()
                self?.setFeedback("全部记忆已清空。")
                self?.refreshCandidates()
                self?.refreshLearning()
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
                    self?.setFeedback("已导出到 \(url.path)")
                } else {
                    self?.setFeedback("导出失败：数据层未就绪。")
                }
            }
        }
    }

    @objc private func exportMarkdown() {
        setFeedback("正在生成 .md 记忆…")
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let paths = DataLayer.shared.exportMemoryMarkdown()
            DispatchQueue.main.async {
                guard let self else { return }
                if let paths, let first = paths.first {
                    self.setFeedback(
                        "已生成 MEMORY.md / STYLE.md / PROFILE.md："
                        + (first as NSString).deletingLastPathComponent)
                    NSWorkspace.shared.activateFileViewerSelecting(
                        paths.map { URL(fileURLWithPath: $0) })
                } else {
                    self.setFeedback("生成失败：数据层未就绪。")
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

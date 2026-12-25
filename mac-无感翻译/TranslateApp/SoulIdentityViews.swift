import AppKit
import UniformTypeIdentifiers

/// AI 个性化：Wuglow 的灵魂（Soul）与产品身份（Identity）页。
/// 视觉基准：wuglow-identity-memory-soul-prototype.html（p2k 还原）。
/// Soul = 稳定规则 + 大白话可调项（不暴露 Prompt 编辑）；
/// Identity = 只读产品定义。两者都不存用户画像（那是 Memory）。

private func pageTitle(_ text: String, badge: String,
                       planned: Bool = false,
                       readonly: Bool = false) -> NSView {
    let label = DesignSystem.pageTitle(text)
    let b = DesignSystem.badge(badge, planned: planned, readonly: readonly)
    let row = NSStackView(views: [label, b])
    row.orientation = .horizontal
    row.alignment = .centerY
    row.spacing = 9
    row.translatesAutoresizingMaskIntoConstraints = false
    return row
}

private func wrappingLabel(_ text: String, font: NSFont,
                           color: NSColor) -> NSTextField {
    DesignSystem.wrappingLabel(text, font: font, color: color)
}

/// 卡片：标题行（可带徽标）+ 内容纵向堆叠，满宽伸缩
private func protoCard(_ title: String, badge: String? = nil,
                       planned: Bool = false,
                       _ views: [NSView]) -> NSView {
    var head: [NSView] = [DesignSystem.cardTitle(title)]
    if let badge { head.append(DesignSystem.badge(badge, planned: planned)) }
    let headRow = NSStackView(views: head)
    headRow.orientation = .horizontal
    headRow.alignment = .centerY
    headRow.spacing = 8
    headRow.translatesAutoresizingMaskIntoConstraints = false
    let stack = DesignSystem.vStack([headRow] + views, spacing: 10)
    return DesignSystem.card(stack)
}

/// 页面骨架：标题+描述固定，内容区独立滚动，内距 30，任意缩放自适应
private func scrollingPage(title: NSView, desc: String,
                           body: NSStackView) -> NSView {
    let container = NSView()
    container.translatesAutoresizingMaskIntoConstraints = false
    let descLabel = DesignSystem.pageDescription(desc)
    let scroll = NSScrollView()
    DesignSystem.configureScrollView(scroll, bottomInset: 24)
    scroll.drawsBackground = false
    scroll.borderType = .noBorder
    scroll.translatesAutoresizingMaskIntoConstraints = false
    body.orientation = .vertical
    body.alignment = .leading
    body.spacing = 16
    body.translatesAutoresizingMaskIntoConstraints = false
    let doc = DesignSystem.FlippedDocumentView()
    doc.translatesAutoresizingMaskIntoConstraints = false
    doc.addSubview(body)
    scroll.documentView = doc
    container.addSubview(title)
    container.addSubview(descLabel)
    container.addSubview(scroll)
    NSLayoutConstraint.activate([
        title.topAnchor.constraint(equalTo: container.topAnchor, constant: 26),
        title.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 30),
        title.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -30),
        descLabel.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 6),
        descLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 30),
        descLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -30),
        scroll.topAnchor.constraint(equalTo: descLabel.bottomAnchor, constant: 16),
        scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
        scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        body.topAnchor.constraint(equalTo: doc.topAnchor),
        body.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 30),
        body.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -30),
        body.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -24),
        doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        doc.heightAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.heightAnchor),
    ])
    for view in body.arrangedSubviews {
        view.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
    }
    DesignSystem.preventIntrinsicStretch(body)
    return container
}

private func pin(_ page: NSView, in host: NSView) {
    host.addSubview(page)
    NSLayoutConstraint.activate([
        page.topAnchor.constraint(equalTo: host.topAnchor),
        page.leadingAnchor.constraint(equalTo: host.leadingAnchor),
        page.trailingAnchor.constraint(equalTo: host.trailingAnchor),
        page.bottomAnchor.constraint(equalTo: host.bottomAnchor),
    ])
}

// MARK: Soul

final class SoulPageView: NSView {
    private var prefs = SoulPreferences.default
    private var segs: [String: NSSegmentedControl] = [:]
    private var switches: [String: NSSwitch] = [:]
    private let previewLabel = wrappingLabel(
        "", font: .systemFont(ofSize: 13), color: DesignSystem.protoText)
    private let statusLabel = wrappingLabel(
        "", font: DesignSystem.hintFont, color: DesignSystem.mutedText)

    /// 说话方式 seg 行：(字段, 标题, 说明, 左选项(false), 右选项(true))
    private static let segFields: [(String, String, String, String, String)] = [
        ("accuracyFirst", "准确还是流畅", "宁可生硬不改原意，还是更像母语表达",
         "流畅优先", "准确优先"),
        ("keepTerminology", "术语还是大白话", "专业词优先，还是先让人看懂；缩略词保留原文",
         "通俗易懂", "专业术语"),
        ("formalStyle", "语气", "解释和提示用什么口吻",
         "自然口语", "直接务实"),
        ("showAlternatives", "解释多少", "不确定时只给首选，还是顺带列出其他译法",
         "只给译文", "均衡解释"),
    ]
    private static let switchFields: [(String, String, String)] = [
        ("explainWhenNeeded", "必要时补充解释",
         "专业词汇或易误解处补一句简短说明"),
        ("useMemory", "翻译时使用我的记忆",
         "使用你确认过的译法与偏好；关掉后只按通用知识翻译，记忆本身不删除"),
    ]

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        load()
        build()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    private func load() {
        let d = UserDefaults.standard
        for (field, key) in SoulPreferences.keys where d.object(forKey: key) != nil {
            prefs.setValue(d.bool(forKey: key), for: field)
        }
    }

    private func save() {
        let d = UserDefaults.standard
        for (field, key) in SoulPreferences.keys {
            d.set(prefs.value(for: field), forKey: key)
        }
        previewLabel.stringValue =
            "原文：Turn down the volume on the IVI.\n当前策略：" + prefs.previewText
    }

    private func segRow(_ item: (String, String, String, String, String)) -> NSView {
        let title = DesignSystem.truncatingLabel(
            item.1, font: .systemFont(ofSize: 13.5, weight: .semibold),
            color: DesignSystem.protoText)
        let hint = DesignSystem.mutedTextLabel(item.2)
        let texts = DesignSystem.vStack([title, hint], spacing: 2)
        let seg = NSSegmentedControl(labels: [item.3, item.4],
                                     trackingMode: .selectOne,
                                     target: self, action: #selector(segChanged(_:)))
        seg.identifier = NSUserInterfaceItemIdentifier(item.0)
        seg.selectedSegment = prefs.value(for: item.0) ? 1 : 0
        seg.segmentDistribution = .fillEqually
        seg.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        seg.translatesAutoresizingMaskIntoConstraints = false
        seg.widthAnchor.constraint(greaterThanOrEqualToConstant: 220).isActive = true
        segs[item.0] = seg
        let row = NSStackView(views: [texts, seg])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 16
        row.translatesAutoresizingMaskIntoConstraints = false
        return row
    }

    private func switchRow(_ item: (String, String, String)) -> NSView {
        let title = DesignSystem.truncatingLabel(
            item.1, font: .systemFont(ofSize: 13.5, weight: .semibold),
            color: DesignSystem.protoText)
        let hint = DesignSystem.mutedTextLabel(item.2)
        let texts = DesignSystem.vStack([title, hint], spacing: 2)
        let sw = NSSwitch()
        sw.identifier = NSUserInterfaceItemIdentifier(item.0)
        sw.state = prefs.value(for: item.0) ? .on : .off
        sw.target = self
        sw.action = #selector(switchChanged(_:))
        sw.translatesAutoresizingMaskIntoConstraints = false
        switches[item.0] = sw
        let row = NSStackView(views: [texts, sw])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 16
        row.translatesAutoresizingMaskIntoConstraints = false
        return row
    }

    private func build() {
        let speakCard = protoCard("说话方式", Self.segFields.map { segRow($0) })
        let learnCard = protoCard("学习与提醒",
                                  Self.switchFields.map { switchRow($0) } + [
            DesignSystem.mutedTextLabel(
                "复习提醒与待确认提醒在记忆页处理；推断记忆确认前不生效。"),
        ])
        let previewCard = protoCard("效果预览", [
            previewLabel,
            DesignSystem.mutedTextLabel(
                "预览随左侧设置实时变化；保存即时生效，对应导出文件 STYLE.md。"),
        ])
        var principleViews: [NSView] = [
            DesignSystem.detailRow("规则版本", "Soul v\(SoulRules.version) · 当前生效"),
        ]
        principleViews += SoulRules.corePrinciples.prefix(4).map {
            DesignSystem.mutedTextLabel("• \($0)")
        }
        let versionCard = protoCard("版本", principleViews)
        let grid = DesignSystem.grid2(previewCard, versionCard)

        let reset = DesignSystem.protoButton(
            "恢复默认", target: self, action: #selector(resetDefaults))
        let exportBtn = DesignSystem.protoButton(
            "导出 STYLE.md", target: self, action: #selector(exportStyleMD))
        let importBtn = DesignSystem.protoButton(
            "导入…", target: self, action: #selector(importStyleMD))
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let btnRow = NSStackView(views: [reset, exportBtn, importBtn, spacer])
        btnRow.orientation = .horizontal
        btnRow.spacing = 10
        btnRow.translatesAutoresizingMaskIntoConstraints = false

        let body = NSStackView(views: [speakCard, learnCard, grid, btnRow,
                                       statusLabel])
        let page = scrollingPage(
            title: pageTitle(SidebarPage.soul.title, badge: "代码已实现，真机未验"),
            desc: "灵魂 = 它怎么说话、怎么在几个译法之间取舍。不用写提示词，"
                + "下面每一项都是大白话，改完立刻预览效果。对应导出文件 STYLE.md。",
            body: body)
        pin(page, in: self)
        save()
    }

    private func refreshControls() {
        for (field, seg) in segs {
            seg.selectedSegment = prefs.value(for: field) ? 1 : 0
        }
        for (field, sw) in switches {
            sw.state = prefs.value(for: field) ? .on : .off
        }
    }

    @objc private func segChanged(_ sender: NSSegmentedControl) {
        guard let field = sender.identifier?.rawValue else { return }
        prefs.setValue(sender.selectedSegment == 1, for: field)
        save()
    }

    @objc private func switchChanged(_ sender: NSSwitch) {
        guard let field = sender.identifier?.rawValue else { return }
        prefs.setValue(sender.state == .on, for: field)
        save()
    }

    @objc private func resetDefaults() {
        let alert = NSAlert()
        alert.messageText = "恢复默认规则？"
        alert.informativeText = "说话方式恢复出厂默认，你的记忆不受影响。"
        alert.addButton(withTitle: "确认恢复默认")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        prefs = .default
        refreshControls()
        save()
        statusLabel.stringValue = "已恢复默认规则，记忆未受影响。"
    }

    @objc private func exportStyleMD() {
        save()
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(
                "Library/Application Support/无感翻译/TranslationMemory")
        try? FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("STYLE.md")
        let md = "# STYLE\n\n规则版本 \(SoulRules.version)\n\n当前策略：\(prefs.previewText)\n"
        try? md.write(to: url, atomically: true, encoding: .utf8)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func importStyleMD() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText]
        panel.message = "选择此前导出的 STYLE.md，导入前先预览差异"
        guard panel.runModal() == .OK, let url = panel.url,
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return }
        var imported = prefs
        if text.contains("准确性优先") { imported.accuracyFirst = true }
        if text.contains("流畅优先") { imported.accuracyFirst = false }
        if text.contains("保留专业术语") { imported.keepTerminology = true }
        if text.contains("显示其他译法") { imported.showAlternatives = true }
        if text.contains("正式表达") { imported.formalStyle = true }
        if text.contains("自然口语") { imported.formalStyle = false }
        if text.contains("必要时补充解释") { imported.explainWhenNeeded = true }
        imported.useMemory = !text.contains("不使用个人记忆")
        let alert = NSAlert()
        alert.messageText = "导入这份 STYLE.md？"
        alert.informativeText = "导入后策略：\(imported.previewText)"
        alert.addButton(withTitle: "确认导入")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        prefs = imported
        refreshControls()
        save()
        statusLabel.stringValue = "已导入 STYLE.md 并生效。"
    }
}

// MARK: Identity

final class IdentityPageView: NSView {
    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        build()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    private func build() {
        let iconView = NSImageView(image: NSApp.applicationIconImage)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 96).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 96).isActive = true
        let name = DesignSystem.truncatingLabel(
            "\(ProductIdentity.nameZH) \(ProductIdentity.nameEN)",
            font: .systemFont(ofSize: 22, weight: .bold),
            color: DesignSystem.protoText)
        name.alignment = .center
        let sub = DesignSystem.mutedTextLabel(
            "\(ProductIdentity.positioning) · 越用越懂你的个人翻译助手", size: 13.5)
        sub.alignment = .center
        let summary = DesignSystem.mutedTextLabel(
            "划词、截图、主窗口即译；行为沉淀为可查看、可修改、可撤销的个人记忆。"
            + "它服务于你一个人，不把你的数据变成别人的资产。")
        summary.alignment = .center
        let hero = NSStackView(views: [iconView, name, sub, summary])
        hero.orientation = .vertical
        hero.alignment = .centerX
        hero.spacing = 8
        hero.translatesAutoresizingMaskIntoConstraints = false
        summary.widthAnchor.constraint(lessThanOrEqualToConstant: 640).isActive = true

        let isCard = protoCard("它是什么", [
            DesignSystem.detailRow("个人翻译助手", "记忆只属于当前用户"),
            DesignSystem.detailRow("本地优先", "记忆库在本机，导出 .md 可读"),
            DesignSystem.detailRow("可解释", "每次用记忆都能答「为什么」"),
            DesignSystem.detailRow("可撤销", "记忆可拒绝、可删除、同步 .md"),
        ])
        let notCard = protoCard("它不是什么", [
            DesignSystem.detailRow("不是云端画像服务", "不上传行为换推荐"),
            DesignSystem.detailRow("不是水平判定器", "无证据不判定掌握程度"),
            DesignSystem.detailRow("不是系统接管者", "永不困住键盘与屏幕"),
            DesignSystem.detailRow("不是黑箱", "推断标注推断，不冒充事实"),
        ])
        let grid = DesignSystem.grid2(isCard, notCard)
        let linesCard = protoCard("不可改写的底线", badge: "只读", [
            DesignSystem.detailRow("系统安全优先于翻译",
                                   "Esc / 右键 / 超时随时退出，弹窗与遮罩永不叠加困住用户 · 锁定"),
            DesignSystem.detailRow("推断不冒充事实",
                                   "标注来源与可信度，确认前不压过词典首义 · 锁定"),
            DesignSystem.detailRow("记忆属于用户",
                                   "可查看依据、可修改、可拒绝、可删除 · 锁定"),
            DesignSystem.detailRow("敏感内容不落盘",
                                   "敏感 App 名单内复制不触发、不发送、不写入 · 锁定"),
            DesignSystem.detailRow("统计不编造",
                                   "只记真实事件，自动朗读与手动点击分开 · 锁定"),
        ])
        let bundleID = Bundle.main.bundleIdentifier ?? "com.pudding.wuganfanyi"
        let infoCard = protoCard("身份信息", [
            DesignSystem.detailRow("产品名 / 英文名",
                                   "\(ProductIdentity.nameZH) / \(ProductIdentity.nameEN)"),
            DesignSystem.detailRow("Identity 版本", "Identity v1.0 · 随 App 版本发布"),
            DesignSystem.detailRow("Bundle ID", "\(bundleID)（改名不变）"),
            DesignSystem.detailRow("数据位置",
                                   "~/Library/Application Support/无感翻译/"),
        ])
        let body = NSStackView(views: [hero, grid, linesCard, infoCard,
            DesignSystem.mutedTextLabel(
                "想调整说话方式去「Wuglow 的灵魂」；想管理它记住的事去「我的记忆」。"
                + "这一页没有编辑按钮，是故意的。")])
        let page = scrollingPage(
            title: pageTitle(SidebarPage.identity.title, badge: "只读",
                             readonly: true),
            desc: "这是 Wuglow 的出厂定义：它是谁、守什么底线。用户设置、灵魂调整"
                + "和记忆学习都不能改写这一页——能改的只有产品新版本。",
            body: body)
        pin(page, in: self)
    }
}

// MARK: 划词 / 截图 / 关于（原型演示卡 + 真实入口）

/// 截图演示渐变区：蓝→青渐变 + 选框 + 结果胶囊（纯演示，不截屏）
private final class GradientDemoView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        let grad = CAGradientLayer()
        grad.colors = [
            NSColor(red: 0.05, green: 0.35, blue: 0.75, alpha: 1).cgColor,
            NSColor(red: 0.10, green: 0.75, blue: 0.70, alpha: 1).cgColor,
        ]
        grad.startPoint = CGPoint(x: 0, y: 1)
        grad.endPoint = CGPoint(x: 1, y: 0)
        grad.cornerRadius = 14
        layer = grad
        layer?.masksToBounds = true
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 340).isActive = true

        func demoLabel(_ text: String, size: CGFloat,
                       weight: NSFont.Weight = .regular) -> NSTextField {
            let l = NSTextField(labelWithString: text)
            l.font = .systemFont(ofSize: size, weight: weight)
            l.textColor = .white
            l.translatesAutoresizingMaskIntoConstraints = false
            return l
        }
        let dash = demoLabel("Dashboard Settings", size: 15, weight: .semibold)
        let sel = NSView()
        sel.wantsLayer = true
        sel.layer?.borderWidth = 2
        sel.layer?.borderColor = NSColor.white.cgColor
        sel.layer?.cornerRadius = 8
        sel.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor
        sel.translatesAutoresizingMaskIntoConstraints = false
        let line1 = demoLabel("Brake fluid level: LOW", size: 17, weight: .semibold)
        let line2 = demoLabel("Please service soon", size: 14)
        let capsule = NSTextField(
            labelWithString: "  制动液液位：低，请尽快保养 · 本地识别  ")
        capsule.font = .systemFont(ofSize: 13, weight: .semibold)
        capsule.textColor = DesignSystem.protoText
        capsule.wantsLayer = true
        capsule.layer?.cornerRadius = 15
        capsule.layer?.masksToBounds = true
        capsule.layer?.backgroundColor = DesignSystem.cardBackground.cgColor
        capsule.translatesAutoresizingMaskIntoConstraints = false
        capsule.heightAnchor.constraint(equalToConstant: 30).isActive = true
        for v in [dash, sel, line1, line2, capsule] { addSubview(v) }
        NSLayoutConstraint.activate([
            dash.topAnchor.constraint(equalTo: topAnchor, constant: 28),
            dash.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 32),
            sel.topAnchor.constraint(equalTo: dash.bottomAnchor, constant: 36),
            sel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 32),
            sel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -120),
            sel.widthAnchor.constraint(greaterThanOrEqualToConstant: 320),
            sel.heightAnchor.constraint(equalToConstant: 96),
            line1.topAnchor.constraint(equalTo: sel.topAnchor, constant: 16),
            line1.leadingAnchor.constraint(equalTo: sel.leadingAnchor, constant: 16),
            line2.topAnchor.constraint(equalTo: line1.bottomAnchor, constant: 8),
            line2.leadingAnchor.constraint(equalTo: sel.leadingAnchor, constant: 16),
            capsule.topAnchor.constraint(equalTo: sel.bottomAnchor, constant: 18),
            capsule.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 32),
            capsule.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -32),
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }
    override func layout() {
        super.layout()
        layer?.frame = bounds
    }
}

final class FeaturePageView: NSView {
    enum Kind { case popup, screenshot, about }
    private let kind: Kind
    private let demoPopup = PopupWindow()
    private let statusLabel = wrappingLabel(
        "", font: DesignSystem.hintFont, color: DesignSystem.mutedText)

    init(kind: Kind) {
        self.kind = kind
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        switch kind {
        case .popup: buildPopup()
        case .screenshot: buildScreenshot()
        case .about: buildAbout()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    private func finish(title: String, badge: String, desc: String,
                        views: [NSView]) {
        let body = NSStackView(views: views + [statusLabel])
        let page = scrollingPage(
            title: pageTitle(title, badge: badge), desc: desc, body: body)
        pin(page, in: self)
    }

    private func buttonRow(_ buttons: [NSButton]) -> NSStackView {
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: buttons + [spacer])
        row.orientation = .horizontal
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        return row
    }

    // 划词页：例句演示卡（brake 高亮 + 340 弹窗演示）+ grid2
    private func buildPopup() {
        let sentence = NSTextField(labelWithString: "")
        let full = "When the driver presses the brake pedal, the system "
            + "checks the brake fluid level and warns if the volume "
            + "of fluid is too low."
        let attr = NSMutableAttributedString(
            string: full,
            attributes: [.font: NSFont.systemFont(ofSize: 15),
                         .foregroundColor: DesignSystem.protoText])
        if let r = full.range(of: "brake") {
            attr.addAttributes(
                [.backgroundColor: DesignSystem.accent.withAlphaComponent(0.35),
                 .font: NSFont.systemFont(ofSize: 15, weight: .semibold)],
                range: NSRange(r, in: full))
        }
        sentence.attributedStringValue = attr
        sentence.lineBreakMode = .byWordWrapping
        sentence.usesSingleLineMode = false
        sentence.cell?.wraps = true
        sentence.maximumNumberOfLines = 0
        sentence.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        sentence.translatesAutoresizingMaskIntoConstraints = false

        // 340 宽弹窗演示
        let close = DesignSystem.truncatingLabel(
            "✕", font: .systemFont(ofSize: 12), color: DesignSystem.mutedText)
        let closeSpacer = NSView()
        closeSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let closeRow = NSStackView(views: [closeSpacer, close])
        closeRow.orientation = .horizontal
        closeRow.translatesAutoresizingMaskIntoConstraints = false
        let word = DesignSystem.truncatingLabel(
            "brake", font: .systemFont(ofSize: 19, weight: .bold),
            color: DesignSystem.protoText)
        let phon = DesignSystem.mutedTextLabel("/breɪk/ · 名词")
        let trans = DesignSystem.bodyText("制动器；刹车", size: 14.5)
        let ctxRow = NSStackView(views: [
            DesignSystem.mutedTextLabel("汽车语境常用译法"),
            DesignSystem.badge("语境译法规划中", planned: true),
        ])
        ctxRow.orientation = .horizontal
        ctxRow.alignment = .centerY
        ctxRow.spacing = 8
        ctxRow.translatesAutoresizingMaskIntoConstraints = false
        let speakO = DesignSystem.protoButton(
            "🔊 原文", small: true, target: self,
            action: #selector(demoSpeakOriginal))
        let speakT = DesignSystem.protoButton(
            "🔊 译文", small: true, target: self,
            action: #selector(demoSpeakTranslation))
        let copy = DesignSystem.protoButton(
            "⧉ 复制", small: true, target: self, action: #selector(demoCopy))
        let star = DesignSystem.protoButton(
            "☆", small: true, target: self, action: #selector(showDemoPopup))
        let popupBtns = NSStackView(views: [speakO, speakT, copy, star])
        popupBtns.orientation = .horizontal
        popupBtns.distribution = .fillEqually
        popupBtns.spacing = 8
        popupBtns.translatesAutoresizingMaskIntoConstraints = false
        let popupStack = DesignSystem.vStack(
            [closeRow, word, phon, trans, ctxRow, popupBtns], spacing: 8)
        let popupCard = DesignSystem.card(popupStack)
        popupCard.widthAnchor.constraint(equalToConstant: 340).isActive = true
        let popupWrap = NSStackView(views: [popupCard])
        popupWrap.orientation = .horizontal
        popupWrap.alignment = .centerY
        popupWrap.translatesAutoresizingMaskIntoConstraints = false

        let demoCard = protoCard("演示", [
            sentence,
            DesignSystem.mutedTextLabel(
                "↑ 在任意应用里选中单词，下方弹窗出现；长文本自动换行并限高滚动。"),
            popupWrap,
        ])
        let trigger = protoCard("触发方式", badge: "已实现", [
            DesignSystem.bodyText(
                "拖拽划词 / 双击选词可分别开关；先出「译」小按钮，点按才翻译；"
                + "剪贴板兜底核对选区完整性。"),
        ])
        let safety = protoCard("安全退出", badge: "已实现", [
            DesignSystem.bodyText(
                "Esc 全局 + 本地双监听、右键取消、超时自动消失、菜单「紧急取消」。"
                + "弹窗永不抢焦点困住系统。"),
        ])
        let demo = DesignSystem.protoButton(
            "演示划词弹窗", primary: true, target: self,
            action: #selector(showDemoPopup))
        finish(title: SidebarPage.popup.title, badge: "已实现",
               desc: "在任何 App 划词或双击，毛玻璃小弹窗就地出现；Esc 或点外部"
                   + "立即关闭，绝不困住用户（P0 安全红线）。",
               views: [demoCard, DesignSystem.grid2(trigger, safety),
                       buttonRow([demo])])
    }

    // 截图页：渐变演示区 340 高 + grid2
    private func buildScreenshot() {
        let demo = GradientDemoView()
        let start = DesignSystem.protoButton(
            "开始截图翻译", primary: true, target: self,
            action: #selector(startScreenshot))
        let silent = DesignSystem.protoButton(
            "开始静默 OCR", target: self, action: #selector(startSilentOCR))
        let mutex = protoCard("单会话互斥", badge: "已实现", [
            DesignSystem.bodyText(
                "截图进行中再按快捷键无效；遮罩 30 秒超时；识别 20 秒超时；"
                + "过期结果丢弃。框选时按 Esc、右键可取消。"),
        ])
        let modes = protoCard("三模式", badge: "规划中", planned: true, [
            DesignSystem.bodyText(
                "冻结选区 / 动态选区 / 定点预设为规划功能，尚未实现；"
                + "当前交付截图翻译与静默 OCR 真实入口，快捷键 ⌥S / ⌥⇧S。"),
        ])
        finish(title: SidebarPage.screenshot.title, badge: "已实现",
               desc: "⌥S 框选任意区域，本地 OCR 识别后就地出译文，图片不上传。"
                   + "重复按 ⌥S 不叠加变暗，Esc 随时取消。",
               views: [demo, buttonRow([start, silent]),
                       DesignSystem.grid2(mutex, modes)])
    }

    // 关于页：hero 居中 + 检查更新/GitHub + detailRow 卡
    private func buildAbout() {
        let iconView = NSImageView(image: NSApp.applicationIconImage)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 96).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 96).isActive = true
        let name = DesignSystem.truncatingLabel(
            "无感翻译 Wuglow",
            font: .systemFont(ofSize: 22, weight: .bold),
            color: DesignSystem.protoText)
        name.alignment = .center
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"]
            as? String ?? "未知"
        let ver = DesignSystem.mutedTextLabel(
            "版本 \(v)（开发包 2.3.0-p2k）· Personal AI Translation Assistant",
            size: 13.5)
        ver.alignment = .center
        let desc = DesignSystem.mutedTextLabel(
            "越用越懂你的个人翻译助手：划词、截图、主窗口即译，行为沉淀为"
            + "可查看、可修改、可撤销的个人记忆。")
        desc.alignment = .center
        let update = DesignSystem.protoButton(
            "检查更新", primary: true, target: self,
            action: #selector(checkUpdates))
        let github = DesignSystem.protoButton(
            "GitHub", target: self, action: #selector(openGitHub))
        let btns = NSStackView(views: [update, github])
        btns.orientation = .horizontal
        btns.spacing = 10
        btns.translatesAutoresizingMaskIntoConstraints = false
        let hero = NSStackView(views: [iconView, name, ver, desc, btns])
        hero.orientation = .vertical
        hero.alignment = .centerX
        hero.spacing = 10
        hero.translatesAutoresizingMaskIntoConstraints = false
        desc.widthAnchor.constraint(lessThanOrEqualToConstant: 640).isActive = true

        let bundleID = Bundle.main.bundleIdentifier ?? "com.pudding.wuganfanyi"
        let info = DesignSystem.card(DesignSystem.vStack([
            DesignSystem.detailRow("Bundle ID", "\(bundleID)（改名不变）"),
            DesignSystem.detailRow("数据位置",
                                   "~/Library/Application Support/无感翻译/"),
            DesignSystem.detailRow("开源协议", "MIT"),
        ], spacing: 0))
        let perm = DesignSystem.protoButton(
            "检查辅助功能权限", target: self, action: #selector(checkPermission))
        finish(title: SidebarPage.about.title, badge: "已实现",
               desc: "菜单栏划词翻译：选中文字自动翻译，截图 OCR 离线识别，"
                   + "记忆与统计保存在本机。",
               views: [hero, info, buttonRow([perm])])
    }

    @objc private func showDemoPopup() {
        demoPopup.show(original: "brake", near: NSEvent.mouseLocation)
        demoPopup.showResult("制动器；刹车（演示译法）")
        statusLabel.stringValue =
            "演示弹窗已打开：可朗读、复制、点「📌 置顶」固定；置顶后点别处不消失，按 Esc 关闭。"
    }
    @objc private func demoSpeakOriginal() {
        SpeechService.shared.speak("brake", language: "en-US",
                                   kind: .original, trigger: "manual",
                                   entry: "popup")
    }
    @objc private func demoSpeakTranslation() {
        SpeechService.shared.speak("制动器；刹车", language: "zh-CN",
                                   kind: .translation, trigger: "manual",
                                   entry: "popup")
    }
    @objc private func demoCopy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("制动器；刹车", forType: .string)
        statusLabel.stringValue = "已复制演示译法。"
    }
    @objc private func startScreenshot() { ScreenshotOCR.shared.start(silent: false) }
    @objc private func startSilentOCR() { ScreenshotOCR.shared.start(silent: true) }
    @objc private func checkUpdates() { AppUpdater.shared.checkForUpdates() }
    @objc private func openGitHub() {
        if let url = URL(string: "https://github.com/Thurinst/Wuglow") {
            NSWorkspace.shared.open(url)
        }
    }
    @objc private func checkPermission() {
        statusLabel.stringValue = AXIsProcessTrusted()
            ? "辅助功能权限已开启。"
            : "辅助功能权限未开启：请到系统设置 → 隐私与安全性 → 辅助功能中勾选无感翻译。"
    }
}

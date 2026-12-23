import AppKit

/// AI 个性化：Wuglow 的灵魂（Soul）与产品身份（Identity）页。
/// Soul = 稳定规则 + 大白话可调项（不暴露 Prompt 编辑）；
/// Identity = 只读产品定义。两者都不存用户画像（那是 Memory）。

private func pageTitle(_ text: String, symbol: String) -> NSView {
    let icon = NSImageView()
    icon.image = NSImage(systemSymbolName: symbol,
                         accessibilityDescription: text)
    icon.symbolConfiguration = NSImage.SymbolConfiguration(
        pointSize: 18, weight: .regular)
    icon.contentTintColor = DesignSystem.accent
    icon.translatesAutoresizingMaskIntoConstraints = false
    icon.widthAnchor.constraint(equalToConstant: 24).isActive = true
    let label = DesignSystem.truncatingLabel(
        text, font: .systemFont(ofSize: 24, weight: .bold))
    let row = NSStackView(views: [icon, label])
    row.orientation = .horizontal
    row.alignment = .centerY
    row.spacing = DesignSystem.space8
    row.translatesAutoresizingMaskIntoConstraints = false
    return row
}

private func wrappingLabel(_ text: String, font: NSFont,
                           color: NSColor) -> NSTextField {
    let label = NSTextField(labelWithString: text)
    label.font = font
    label.textColor = color
    label.lineBreakMode = .byWordWrapping
    label.usesSingleLineMode = false
    label.cell?.wraps = true
    label.maximumNumberOfLines = 0
    label.setContentCompressionResistancePriority(.defaultLow,
                                                  for: .horizontal)
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
}

/// 页面骨架：标题固定，内容区独立滚动，任意缩放自适应（§4.12）
private func scrollingPage(title: NSView, body: NSStackView) -> NSView {
    let container = NSView()
    container.translatesAutoresizingMaskIntoConstraints = false
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.hasHorizontalScroller = false
    scroll.autohidesScrollers = true
    scroll.drawsBackground = false
    scroll.borderType = .noBorder
    scroll.translatesAutoresizingMaskIntoConstraints = false
    body.orientation = .vertical
    body.alignment = .leading
    body.spacing = DesignSystem.space12
    body.translatesAutoresizingMaskIntoConstraints = false
    let doc = DesignSystem.FlippedDocumentView()
    doc.translatesAutoresizingMaskIntoConstraints = false
    doc.addSubview(body)
    scroll.documentView = doc
    container.addSubview(title)
    container.addSubview(scroll)
    NSLayoutConstraint.activate([
        title.topAnchor.constraint(equalTo: container.topAnchor,
                                   constant: 26),
        title.leadingAnchor.constraint(equalTo: container.leadingAnchor,
                                       constant: 30),
        title.trailingAnchor.constraint(
            lessThanOrEqualTo: container.trailingAnchor,
            constant: -30),
        scroll.topAnchor.constraint(equalTo: title.bottomAnchor,
                                    constant: DesignSystem.space16),
        scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
        scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        body.topAnchor.constraint(equalTo: doc.topAnchor),
        body.leadingAnchor.constraint(equalTo: doc.leadingAnchor,
                                      constant: 30),
        body.trailingAnchor.constraint(equalTo: doc.trailingAnchor,
                                       constant: -30),
        body.bottomAnchor.constraint(equalTo: doc.bottomAnchor,
                                     constant: -DesignSystem.space20),
        doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        doc.heightAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.heightAnchor),
    ])
    for view in body.arrangedSubviews {
        view.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
    }
    DesignSystem.preventIntrinsicStretch(body)
    return container
}

// MARK: Soul

final class SoulPageView: NSView {
    private var prefs = SoulPreferences.default
    private var checks: [String: NSButton] = [:]
    private let previewLabel = NSTextField(labelWithString: "")

    private static let fields: [(field: String, title: String,
                                 hint: String)] = [
        ("accuracyFirst", "准确性优先（关掉则流畅优先）",
         "准确优先时宁可生硬也不改原意；流畅优先时更像母语表达。"),
        ("keepTerminology", "保留专业术语与缩写",
         "术语和缩写尽量保留原文或你确认的译法，不随意意译。"),
        ("showAlternatives", "不确定时显示其他译法",
         "多义词或把握不足时，把其他可能含义一并列出。"),
        ("formalStyle", "正式表达（关掉则自然口语）",
         "正式适合邮件与文档；口语适合日常对话。"),
        ("explainWhenNeeded", "必要时补充解释",
         "专业词汇或易误解处补一句简短说明。"),
        ("useMemory", "翻译时使用我的记忆",
         "使用你确认过的译法与偏好；关掉后只按通用知识翻译，记忆本身不删除。"),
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
        for (field, key) in SoulPreferences.keys {
            if d.object(forKey: key) != nil {
                prefs.setValue(d.bool(forKey: key), for: field)
            }
        }
    }

    private func save() {
        let d = UserDefaults.standard
        for (field, key) in SoulPreferences.keys {
            d.set(prefs.value(for: field), forKey: key)
        }
        previewLabel.stringValue = "当前策略：" + prefs.previewText
    }

    private func build() {
        var views: [NSView] = []
        views.append(wrappingLabel(
            "灵魂决定 Wuglow 如何思考和执行翻译：核心原则稳定，"
            + "不因一次翻译自动改变；下面的偏好由你调整，立即保存。",
            font: DesignSystem.secondaryButtonFont,
            color: DesignSystem.secondaryText))
        views.append(DesignSystem.sidebarTitle(
            "核心原则（规则版本 \(SoulRules.version)）"))
        for principle in SoulRules.corePrinciples {
            views.append(wrappingLabel(
                "• \(principle)",
                font: DesignSystem.secondaryButtonFont,
                color: DesignSystem.text))
        }
        views.append(DesignSystem.sidebarTitle("翻译偏好"))
        for item in Self.fields {
            let check = NSButton(checkboxWithTitle: item.title,
                                 target: self, action: #selector(toggled(_:)))
            check.identifier = NSUserInterfaceItemIdentifier(item.field)
            check.state = prefs.value(for: item.field) ? .on : .off
            check.translatesAutoresizingMaskIntoConstraints = false
            checks[item.field] = check
            views.append(check)
            views.append(wrappingLabel(
                item.hint, font: DesignSystem.hintFont,
                color: DesignSystem.secondaryText))
        }
        previewLabel.font = DesignSystem.hintFont
        previewLabel.textColor = DesignSystem.accent
        previewLabel.lineBreakMode = .byWordWrapping
        previewLabel.usesSingleLineMode = false
        previewLabel.cell?.wraps = true
        previewLabel.maximumNumberOfLines = 0
        previewLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        previewLabel.translatesAutoresizingMaskIntoConstraints = false
        views.append(previewLabel)
        let reset = NSButton(title: "恢复默认规则", target: self,
                             action: #selector(resetDefaults))
        reset.bezelStyle = .rounded
        reset.translatesAutoresizingMaskIntoConstraints = false
        views.append(reset)
        views.append(wrappingLabel(
            "说明：偏好已保存并在此预览；核心原则随版本更新，"
            + "普通设置不暴露系统提示词编辑，避免误改降低翻译质量。",
            font: DesignSystem.hintFont,
            color: DesignSystem.tertiaryText))
        let body = NSStackView(views: views)
        let page = scrollingPage(
            title: pageTitle(SidebarPage.soul.title,
                             symbol: SidebarPage.soul.symbol),
            body: body)
        addSubview(page)
        NSLayoutConstraint.activate([
            page.topAnchor.constraint(equalTo: topAnchor),
            page.leadingAnchor.constraint(equalTo: leadingAnchor),
            page.trailingAnchor.constraint(equalTo: trailingAnchor),
            page.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        save()
    }

    @objc private func toggled(_ sender: NSButton) {
        guard let field = sender.identifier?.rawValue else { return }
        prefs.setValue(sender.state == .on, for: field)
        save()
    }

    @objc private func resetDefaults() {
        prefs = .default
        for (field, check) in checks {
            check.state = prefs.value(for: field) ? .on : .off
        }
        save()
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
        iconView.widthAnchor.constraint(equalToConstant: 72).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 72).isActive = true
        let nameLabel = DesignSystem.truncatingLabel(
            "\(ProductIdentity.nameZH) \(ProductIdentity.nameEN)",
            font: .systemFont(ofSize: 20, weight: .semibold))
        let versionLabel = VersionLabelView()
        let headText = NSStackView(views: [nameLabel, versionLabel])
        headText.orientation = .vertical
        headText.alignment = .leading
        headText.spacing = DesignSystem.space4
        headText.translatesAutoresizingMaskIntoConstraints = false
        let header = NSStackView(views: [iconView, headText])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = DesignSystem.space16
        header.translatesAutoresizingMaskIntoConstraints = false

        let body = NSStackView(views: [
            header,
            wrappingLabel(ProductIdentity.positioning,
                          font: .systemFont(ofSize: 15, weight: .semibold),
                          color: DesignSystem.text),
            wrappingLabel(ProductIdentity.mission,
                          font: DesignSystem.secondaryButtonFont,
                          color: DesignSystem.secondaryText),
            wrappingLabel(ProductIdentity.summary,
                          font: DesignSystem.secondaryButtonFont,
                          color: DesignSystem.text),
            DesignSystem.sidebarTitle("它是什么 / 它不是什么"),
            wrappingLabel(
                "• 身份（Identity）：Wuglow 是谁——本页只读展示。\n"
                + "• 灵魂（Soul）：Wuglow 如何工作——稳定规则与你的偏好。\n"
                + "• 记忆（Memory）：Wuglow 了解你什么——你的数据资产，可改可删。\n"
                + "• 统计只记录做过什么、多少次，不冒充记忆。\n"
                + "• 它不是聊天人设，也不替你决定；推断永远标注为推断，未确认不生效。",
                font: DesignSystem.secondaryButtonFont,
                color: DesignSystem.text),
        ])
        let page = scrollingPage(
            title: pageTitle(SidebarPage.identity.title,
                             symbol: SidebarPage.identity.symbol),
            body: body)
        addSubview(page)
        NSLayoutConstraint.activate([
            page.topAnchor.constraint(equalTo: topAnchor),
            page.leadingAnchor.constraint(equalTo: leadingAnchor),
            page.trailingAnchor.constraint(equalTo: trailingAnchor),
            page.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

}

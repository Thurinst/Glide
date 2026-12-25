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
    let badgeText = text.contains("灵魂") ? "代码已实现，真机未验" : (text.contains("身份") ? "只读" : "已实现")
    let badgeLabel = NSTextField(labelWithString: "  \(badgeText)  ")
    badgeLabel.font = .systemFont(ofSize: 10.5, weight: .bold)
    badgeLabel.textColor = .systemGreen
    badgeLabel.wantsLayer = true; badgeLabel.layer?.cornerRadius = 10
    badgeLabel.layer?.backgroundColor = NSColor.systemGreen.withAlphaComponent(0.16).cgColor
    badgeLabel.translatesAutoresizingMaskIntoConstraints = false
    let row = NSStackView(views: [icon, label, badgeLabel])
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
    DesignSystem.configureScrollView(scroll, bottomInset: 24)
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
                                     constant: -DesignSystem.space24),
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
        let exportStyle = NSButton(title: "导出 STYLE.md", target: self, action: #selector(exportStyleMD))
        exportStyle.bezelStyle = .rounded; exportStyle.translatesAutoresizingMaskIntoConstraints = false
        views.append(exportStyle)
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

    @objc private func exportStyleMD() {
        save()
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/无感翻译/TranslationMemory")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("STYLE.md")
        let md = "# STYLE\n\n规则版本 \(SoulRules.version)\n\n当前策略：\(prefs.previewText)\n"
        try? md.write(to: url, atomically: true, encoding: .utf8)
        NSWorkspace.shared.activateFileViewerSelecting([url])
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

/// 原型 9 页补齐：划词弹窗 / 截图翻译 / 关于均为真实可用入口，不做假页。
final class FeaturePageView: NSView {
    enum Kind { case popup, screenshot, about }
    private let kind: Kind
    private let demoPopup = PopupWindow()
    private let statusLabel = wrappingLabel("", font: DesignSystem.hintFont, color: DesignSystem.secondaryText)
    init(kind: Kind) {
        self.kind = kind
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let title: String; let symbol: String; let lines: [String]; let actions: [(String, Selector)]
        switch kind {
        case .popup:
            title = SidebarPage.popup.title; symbol = SidebarPage.popup.symbol
            lines = ["在任意 App 里选中文字，或双击单词，译文会以小弹窗出现。", "已实现：翻译+解释可开关同时呈现（解释需配置 AI 引擎），🔊原文、🔊译文、⧉复制、纠正译法，底部可继续提问（仅配置 AI 引擎时显示）。", "顶栏可拖动；点「📌 置顶」后点别处不消失，未置顶时点击外部关闭；Esc 随时关闭。"]
            actions = [("演示划词弹窗", #selector(showDemoPopup))]
        case .screenshot:
            title = SidebarPage.screenshot.title; symbol = SidebarPage.screenshot.symbol
            lines = ["按 ⌥S 后框选屏幕文字，本地 OCR 识别后翻译；⌥⇧S 为静默 OCR，只复制识别文字。", "框选时按 Esc、右键或点小框可取消；重复触发不会叠加遮罩。", "P1/后续待做：冻结选区、动态选区、定点预设三模式。当前交付现有截图翻译与静默 OCR 真实入口。"]
            actions = [("开始截图翻译", #selector(startScreenshot)), ("开始静默 OCR", #selector(startSilentOCR))]
        case .about:
            title = SidebarPage.about.title; symbol = SidebarPage.about.symbol
            let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "未知"
            lines = ["无感翻译 Wuglow", "版本 \(v)（开发包 2.3.0-p2j）", "作者：Pudding", "菜单栏划词翻译：选中文字自动翻译，截图 OCR 离线识别，记忆与统计保存在本机。", "本批已修：按原 HTML 原型 1:1 对照——划词弹窗 340 宽、14 圆角、16/18 内距、原文 19 粗体、译文 14.5、22pt 圆形关闭钮；导航四分组、窗口 1180、原型配色。未完成视觉验收（无真机截图对照），不声称一模一样。"]
            actions = [("检查更新…", #selector(checkUpdates)), ("检查辅助功能权限", #selector(checkPermission))]
        }
        var views: [NSView] = lines.map { wrappingLabel($0, font: DesignSystem.secondaryButtonFont, color: DesignSystem.text) }
        for (name, sel) in actions {
            let b = NSButton(title: name, target: self, action: sel); b.bezelStyle = .rounded; views.append(b)
        }
        views.append(statusLabel)
        let body = NSStackView(views: views)
        let page = scrollingPage(title: pageTitle(title, symbol: symbol), body: body)
        addSubview(page)
        NSLayoutConstraint.activate([page.topAnchor.constraint(equalTo: topAnchor), page.leadingAnchor.constraint(equalTo: leadingAnchor), page.trailingAnchor.constraint(equalTo: trailingAnchor), page.bottomAnchor.constraint(equalTo: bottomAnchor)])
        for v in views { v.widthAnchor.constraint(lessThanOrEqualTo: body.widthAnchor).isActive = true }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func showDemoPopup() {
        demoPopup.show(original: "volume", near: NSEvent.mouseLocation)
        demoPopup.showResult("音量（演示译法）")
        statusLabel.stringValue = "演示弹窗已打开：可朗读、复制、点「📌 置顶」固定；置顶后点别处不消失，按 Esc 关闭。"
    }
    @objc private func startScreenshot() { ScreenshotOCR.shared.start(silent: false) }
    @objc private func startSilentOCR() { ScreenshotOCR.shared.start(silent: true) }
    @objc private func checkUpdates() { AppUpdater.shared.checkForUpdates() }
    @objc private func checkPermission() {
        statusLabel.stringValue = AXIsProcessTrusted() ? "辅助功能权限已开启。" : "辅助功能权限未开启：请到系统设置 → 隐私与安全性 → 辅助功能中勾选无感翻译。"
    }
}

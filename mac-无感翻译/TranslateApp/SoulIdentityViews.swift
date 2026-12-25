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
    for view in body.arrangedSubviews where !(view is NSButton) {
        view.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
    } // 按钮保持普通宽度，不做超长整行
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
        views.append(wrappingLabel("恢复默认只重置上面六项翻译偏好，不删记忆、不改设置页与快捷键。", font: DesignSystem.hintFont, color: DesignSystem.secondaryText))
        let reset = NSButton(title: "恢复默认规则", target: self,
                             action: #selector(resetDefaults))
        reset.bezelStyle = .rounded
        reset.translatesAutoresizingMaskIntoConstraints = false
        views.append(reset)
        let exportStyle = NSButton(title: "导出 STYLE.md", target: self, action: #selector(exportStyleMD))
        exportStyle.bezelStyle = .rounded; exportStyle.translatesAutoresizingMaskIntoConstraints = false
        views.append(exportStyle)
        views.append(wrappingLabel(
            "生效范围：偏好已注入 AI 引擎的翻译提示，改完下一次 AI 翻译即生效；Google/DeepL 没有提示词通道，不受这些偏好影响（记忆术语仍会保护）。核心原则随版本更新，"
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
            lines = ["是什么：在任意 App 里选中文字或双击单词，译文以小弹窗就地出现，不用切窗口、不用复制粘贴。", "怎么用：①拖拽选中或双击单词；②先出「译」小按钮，点按才翻译（可在设置改成自动弹）；③弹窗里朗读原文/译文、复制译文、纠正译法。", "效果预览：点下方按钮会弹出真实弹窗（示例词 volume → 音量），可拖动顶栏、点「📌 置顶」固定、Esc 或点外部关闭。", "解释与追问：配置 AI 引擎后可开翻译+解释同屏、底部继续提问；Google/DeepL 不硬凑解释。", "开关位置：设置 → 通用可分别开关拖拽划词、双击选词、点击「译」才翻译。"]
            actions = [("演示划词弹窗", #selector(showDemoPopup))]
        case .screenshot:
            title = SidebarPage.screenshot.title; symbol = SidebarPage.screenshot.symbol
            lines = ["是什么：屏幕上选不中的文字（图片、PDF 扫描件、视频字幕、远程桌面）框选后本地 OCR 识别并翻译，识别在本机完成不上传图片。", "怎么用：①按 ⌥S；②拖框圈住文字松开；③译文弹窗出现，可朗读/复制。⌥⇧S 静默 OCR 只把识别文字复制到剪贴板，不翻译。", "与划词区别：能选中文字用划词（更快、更准）；选不中才用截图 OCR。", "安全取消：框选时按 Esc、右键或点小框取消；重复按 ⌥S 不会叠加遮罩，Esc 随时能退出。", "示例状态：识别不到文字时会明确提示，不会假装翻译成功。"]
            actions = [("开始截图翻译", #selector(startScreenshot)), ("开始静默 OCR", #selector(startSilentOCR))]
        case .about:
            title = SidebarPage.about.title; symbol = SidebarPage.about.symbol
            let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "未知"
            lines = ["无感翻译 Wuglow", "版本 \(v)（开发包 2.3.0-p2i）", "作者：Pudding", "菜单栏划词翻译：选中文字自动翻译，截图 OCR 离线识别，记忆与统计保存在本机。", "本批已修：按原 HTML 原型逐页对照整改——导航四分组（翻译/统计/AI 个性化/设置）、窗口 1180、原型配色与 14pt 卡片、各页标题状态徽标；规划中功能不伪装已实现。"]
            actions = [("检查更新…", #selector(checkUpdates)), ("检查辅助功能权限", #selector(checkPermission))]
        }
        var views: [NSView] = lines.map { wrappingLabel($0, font: DesignSystem.secondaryButtonFont, color: DesignSystem.text) }
        let btnRow = NSStackView()
        btnRow.orientation = .horizontal; btnRow.spacing = DesignSystem.space12
        btnRow.translatesAutoresizingMaskIntoConstraints = false
        for (name, sel) in actions {
            let b = NSButton(title: name, target: self, action: sel); b.bezelStyle = .rounded
            b.translatesAutoresizingMaskIntoConstraints = false; btnRow.addArrangedSubview(b)
        }
        views.append(btnRow)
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

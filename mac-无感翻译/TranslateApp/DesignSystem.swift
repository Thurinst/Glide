import AppKit

/// 无感翻译设计系统
///
/// 方向：Apple 原生 App + Things 3 / Linear 的克制、精致风格。
/// 不是换个配色，而是一套统一的视觉语言：所有页面、所有组件都按这里的定义来，不许各处各自发挥。
///
/// 原则（用户 2026-12-09 立的标准）：
/// - 颜色全部用语义色（labelColor / secondaryLabelColor / separatorColor / controlAccentColor 等），
///   深色与浅色模式自动适配，不写死十六进制，不搞自定义渐变。
/// - 字体全部用 SF 系统字体，层级分明：译文是主角（16pt），原文 15pt，列表标题 13pt，辅助信息 11pt。
///   字号、字重、行高三者一起定，不只定字号。
/// - 间距用 4pt 基线网格：4 / 8 / 12 / 16 / 20 / 24，有目的的留白，不留无意义的大面积空白。
/// - 圆角克制：输入区 8pt，按钮 6pt；不把所有内容都装进圆角卡片，不滥用玻璃拟态与投影。
/// - 图标统一用 SF Symbols，单色（次要色），同一页面同一粗细；只有主操作用 accent 色。
/// - 按钮分主次：全窗口只有一个主操作（accent 底 + 白字），其余都是安静的次要操作（无边框文字或图标按钮）。
/// - 状态要完整：空数据、加载中、错误、选中、禁用都有明确的视觉表现，不只做正常状态。
enum DesignSystem {
    // MARK: 间距（4pt 基线网格）
    static let space4: CGFloat = 4
    static let space8: CGFloat = 8
    static let space12: CGFloat = 12
    static let space16: CGFloat = 16
    static let space20: CGFloat = 20
    static let space24: CGFloat = 24

    // MARK: 尺寸
    /// 侧边栏宽度
    static let sidebarWidth: CGFloat = 216
    /// 图标按钮尺寸（28pt，好点）
    static let iconButtonSize: CGFloat = 28
    /// 图标按钮里的 SF Symbol 字号
    static let iconSymbolSize: CGFloat = 15
    /// 输入区固定高度；译文区自适应撑满剩余空间，是视觉主角
    static let inputHeight: CGFloat = 140
    static let outputMinHeight: CGFloat = 120
    /// 历史记录行高
    static let historyRowHeight: CGFloat = 52
    /// 输入区圆角（克制，不用大圆角卡片）
    static let fieldRadius: CGFloat = 9

    // MARK: 字体（SF 系统字体，字号 + 字重一起定）

    // MARK: 原型组件（p2k：与 HTML 同尺寸/字号/间距）
    static func badge(_ text: String, planned: Bool = false, readonly: Bool = false) -> NSTextField {
        let b = NSTextField(labelWithString: "  \(text)  ")
        b.font = .systemFont(ofSize: 10.5, weight: .bold)
        b.textColor = readonly ? mutedText : (planned ? .systemOrange : .systemGreen)
        b.wantsLayer = true; b.layer?.cornerRadius = 10; b.layer?.masksToBounds = true
        b.layer?.backgroundColor = (readonly ? card2Background
            : (planned ? NSColor.systemOrange : NSColor.systemGreen).withAlphaComponent(0.16)).cgColor
        if readonly || planned { b.layer?.borderWidth = 1; b.layer?.borderColor = protoBorder.cgColor }
        b.translatesAutoresizingMaskIntoConstraints = false
        b.setContentHuggingPriority(.required, for: .horizontal)
        b.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        b.lineBreakMode = .byTruncatingTail
        b.maximumNumberOfLines = 1
        return b
    }
    static func cardTitle(_ text: String) -> NSTextField {
        truncatingLabel(text, font: .systemFont(ofSize: 14.5, weight: .semibold), color: protoText)
    }
    static func bodyText(_ text: String, size: CGFloat = 13, color: NSColor? = nil) -> NSTextField {
        wrappingLabel(text, font: .systemFont(ofSize: size), color: color ?? protoText)
    }
    static func mutedTextLabel(_ text: String, size: CGFloat = 12.5) -> NSTextField {
        wrappingLabel(text, font: .systemFont(ofSize: size), color: mutedText)
    }
    /// 原型 .btn / .btn.small / .btn.primary：13/12.5 半粗、9/7 圆角、card2 底
    static func protoButton(_ title: String, primary: Bool = false, small: Bool = false,
                            target: AnyObject?, action: Selector) -> NSButton {
        let b = NSButton(title: title, target: target, action: action)
        b.bezelStyle = .rounded
        b.font = .systemFont(ofSize: small ? 12.5 : 13, weight: .semibold)
        if primary { b.bezelColor = accent; b.contentTintColor = .white }
        b.translatesAutoresizingMaskIntoConstraints = false
        b.heightAnchor.constraint(equalToConstant: small ? 28 : 34).isActive = true
        return b
    }
    static func chip(_ text: String, accentChip: Bool = false) -> NSTextField {
        let c = NSTextField(labelWithString: "  \(text)  ")
        c.font = .systemFont(ofSize: 12.5)
        c.textColor = accentChip ? accent : protoText
        c.wantsLayer = true; c.layer?.cornerRadius = 12; c.layer?.masksToBounds = true
        c.layer?.backgroundColor = (accentChip ? accent.withAlphaComponent(0.12) : card2Background).cgColor
        c.layer?.borderWidth = 1
        c.layer?.borderColor = (accentChip ? accent : protoBorder).cgColor
        c.translatesAutoresizingMaskIntoConstraints = false
        c.heightAnchor.constraint(equalToConstant: 24).isActive = true
        return c
    }
    /// 原型 .detail-row：左 13.5 半粗、右 12.5 muted、上下 9、底分隔线
    static func detailRow(_ name: String, _ value: String) -> NSView {
        let l = truncatingLabel(name, font: .systemFont(ofSize: 13.5, weight: .semibold), color: protoText)
        let r = wrappingLabel(value, font: .systemFont(ofSize: 12.5), color: mutedText)
        r.alignment = .right
        let row = NSStackView(views: [l, r]); row.orientation = .horizontal
        row.alignment = .centerY; row.spacing = 12; row.distribution = .fill
        row.translatesAutoresizingMaskIntoConstraints = false
        let wrap = NSStackView(views: [row]); wrap.orientation = .vertical
        wrap.spacing = 9; wrap.translatesAutoresizingMaskIntoConstraints = false
        let line = NSBox(); line.boxType = .separator; line.translatesAutoresizingMaskIntoConstraints = false
        wrap.addArrangedSubview(line)
        row.widthAnchor.constraint(equalTo: wrap.widthAnchor).isActive = true
        line.widthAnchor.constraint(equalTo: wrap.widthAnchor).isActive = true
        return wrap
    }
    /// 原型 .bar-row：名 110、轨 8 高 card2、填充 accent→teal、值 52 右对齐
    static func barRow(_ name: String, fraction: CGFloat, value: String) -> NSView {
        let l = truncatingLabel(name, font: .systemFont(ofSize: 13), color: protoText)
        l.widthAnchor.constraint(equalToConstant: 110).isActive = true
        let track = DynamicColorView(); track.wantsLayer = true
        track.dynamicBackground = card2Background
        track.layer?.cornerRadius = 4; track.layer?.masksToBounds = true
        track.translatesAutoresizingMaskIntoConstraints = false
        track.heightAnchor.constraint(equalToConstant: 8).isActive = true
        let fill = DynamicColorView(); fill.wantsLayer = true
        fill.dynamicBackground = accent; fill.layer?.cornerRadius = 4
        fill.translatesAutoresizingMaskIntoConstraints = false
        track.addSubview(fill)
        NSLayoutConstraint.activate([
            fill.topAnchor.constraint(equalTo: track.topAnchor),
            fill.bottomAnchor.constraint(equalTo: track.bottomAnchor),
            fill.leadingAnchor.constraint(equalTo: track.leadingAnchor),
            fill.widthAnchor.constraint(equalTo: track.widthAnchor,
                                        multiplier: max(0.02, min(1, fraction))),
        ])
        let v = truncatingLabel(value, font: .systemFont(ofSize: 13), color: mutedText)
        v.alignment = .right
        v.widthAnchor.constraint(equalToConstant: 52).isActive = true
        let row = NSStackView(views: [l, track, v]); row.orientation = .horizontal
        row.alignment = .centerY; row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        track.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return row
    }
    /// 原型 .grid2：两列等宽、间距 16
    static func grid2(_ a: NSView, _ b: NSView) -> NSStackView {
        let row = NSStackView(views: [a, b]); row.orientation = .horizontal
        row.alignment = .top; row.distribution = .fillEqually; row.spacing = 16
        row.translatesAutoresizingMaskIntoConstraints = false
        return row
    }
    static func vStack(_ views: [NSView], spacing: CGFloat = 12) -> NSStackView {
        let st = NSStackView(views: views); st.orientation = .vertical
        st.alignment = .leading; st.spacing = spacing
        st.translatesAutoresizingMaskIntoConstraints = false
        for v in views { v.widthAnchor.constraint(equalTo: st.widthAnchor).isActive = true }
        return st
    }

    /// 侧边栏分区标题，如「历史记录」：13pt 半粗
    static var sidebarTitleFont: NSFont { .systemFont(ofSize: 13, weight: .semibold) }
    /// 输入区上方的字段标签，如「原文」「译文」「其他引擎」：11pt 半粗，次要色
    static var fieldLabelFont: NSFont { .systemFont(ofSize: 11, weight: .semibold) }
    /// 原文输入：15pt 常规
    static var inputFont: NSFont { .systemFont(ofSize: 15) }
    /// 译文（主角）：16pt 常规，比原文大一号
    static var outputFont: NSFont { .systemFont(ofSize: 16) }
    /// 历史记录标题：13pt 常规（不用半粗，列表靠选中态而不是字重来突出）
    static var historyTitleFont: NSFont { .systemFont(ofSize: 13) }
    /// 历史记录副标题：11pt 常规，次要色
    static var historySubtitleFont: NSFont { .systemFont(ofSize: 11) }
    /// 状态栏 / 计数 / 提示：11pt 常规
    static var statusFont: NSFont { .systemFont(ofSize: 11) }
    static var hintFont: NSFont { .systemFont(ofSize: 11) }
    /// 空状态标题：13pt 半粗
    static var emptyTitleFont: NSFont { .systemFont(ofSize: 13, weight: .semibold) }
    /// 空状态副标题：11pt 常规，次要色
    static var emptySubtitleFont: NSFont { .systemFont(ofSize: 11) }
    /// 主按钮文字：13pt 半粗
    static var primaryButtonFont: NSFont { .systemFont(ofSize: 13, weight: .semibold) }
    /// 次要按钮文字：13pt 常规
    static var secondaryButtonFont: NSFont { .systemFont(ofSize: 13) }
    /// 侧边栏工具栏按钮文字：11pt 常规（图标在上、文字在下，认得出才好点）
    static var toolbarButtonFont: NSFont { .systemFont(ofSize: 11) }

    // MARK: 颜色（全部语义色，深浅色自动适配）
    static var text: NSColor { .labelColor }
    static var secondaryText: NSColor { .secondaryLabelColor }
    static var tertiaryText: NSColor { .tertiaryLabelColor }
    static var accent: NSColor { NSColor(red: 0.04, green: 0.52, blue: 1, alpha: 1) } // 原型 --accent #0a84ff
    static var accentText: NSColor { .selectedMenuItemTextColor }
    static var separator: NSColor { .separatorColor }
    /// 错误语义色：只用于翻译失败等错误状态
    static var error: NSColor { .systemRed }
    /// 侧边栏背景：比主区深/浅一档，形成分区，不用卡片
    static var sidebarBackground: NSColor { dynamic(light: (0.925,0.925,0.941), dark: (0.137,0.145,0.176)) } // 原型 --sidebar
    static var windowBackground: NSColor { dynamic(light: (0.965,0.965,0.973), dark: (0.118,0.125,0.149)) } // 原型 --window
    static var cardBackground: NSColor { dynamic(light: (1,1,1), dark: (0.157,0.165,0.2)) } // 原型 --card
    static var card2Background: NSColor { dynamic(light: (0.941,0.941,0.957), dark: (0.184,0.192,0.235)) } // --card2
    static var inputBackground: NSColor { dynamic(light: (1,1,1), dark: (0.102,0.11,0.133)) } // --input
    static var mutedText: NSColor { dynamic(light: (0.431,0.431,0.451), dark: (0.631,0.631,0.667)) } // --muted
    static var faintText: NSColor { dynamic(light: (0.682,0.682,0.698), dark: (0.431,0.431,0.471)) } // --faint
    static var protoText: NSColor { dynamic(light: (0.114,0.114,0.122), dark: (0.961,0.961,0.969)) } // --text
    static var protoBorder: NSColor { dynamic(light: (0.91,0.91,0.91), dark: (0.26,0.27,0.31)) }
    static var hoverBackground: NSColor { dynamic(light: (0.925,0.925,0.933), dark: (0.18,0.19,0.22)) }
    static func dynamic(light: (CGFloat,CGFloat,CGFloat), dark: (CGFloat,CGFloat,CGFloat)) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let c = isDark ? dark : light
            return NSColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        }
    }
    /// 输入区底色：系统文本底色（浅色白、深色深灰），与窗口底色拉开一档，
    /// 让可编辑区域一眼能认出来；不写死十六进制，深浅色自动适配
    static var fieldBackground: NSColor { .textBackgroundColor }
    /// 输入区 placeholder 颜色
    static var placeholderText: NSColor { .placeholderTextColor }

    // MARK: 组件工厂

    /// 字段标签：输入区 / 译文区 / 其他引擎上方的 11pt 半粗小标签
    static func sectionLabel(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = fieldLabelFont
        label.textColor = secondaryText
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    static func pageTitle(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 24, weight: .bold)
        label.textColor = text
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }
    static func pageDescription(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13.5)
        label.textColor = secondaryText
        label.lineBreakMode = .byWordWrapping
        label.usesSingleLineMode = false
        label.cell?.wraps = true
        label.maximumNumberOfLines = 0
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }
    /// 原型页头：24pt 标题 + 状态徽标（已实现绿 / 规划中橙），不伪装。
    static func pageHeader(_ title: String, badge: String) -> NSView {
        let t = pageTitle(title)
        let b = NSTextField(labelWithString: "  \(badge)  ")
        b.font = .systemFont(ofSize: 10.5, weight: .bold)
        let planned = badge.contains("规划")
        b.textColor = planned ? .systemOrange : .systemGreen
        b.wantsLayer = true; b.layer?.cornerRadius = 10
        b.layer?.masksToBounds = true
        b.layer?.backgroundColor = (planned ? NSColor.systemOrange : NSColor.systemGreen).withAlphaComponent(0.16).cgColor
        b.translatesAutoresizingMaskIntoConstraints = false
        let row = NSStackView(views: [t, b]); row.orientation = .horizontal
        row.alignment = .centerY; row.spacing = 9
        row.translatesAutoresizingMaskIntoConstraints = false
        return row
    }
    /// 原型 .card：14pt 圆角、1pt 边框、18/20 内边距。
    static func card(_ content: NSView) -> NSView {
        let box = DynamicColorView(); box.wantsLayer = true
        box.dynamicBackground = cardBackground
        box.dynamicBorder = separator
        box.layer?.borderWidth = 1
        box.layer?.cornerRadius = 14
        box.translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: box.topAnchor, constant: 18),
            content.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 20),
            content.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -20),
            content.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -18),
        ])
        return box
    }

    /// 侧边栏分区标题，如「历史记录」
    static func sidebarTitle(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = sidebarTitleFont
        label.textColor = text
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    /// 状态栏文字：11pt，三级色（错误时调用方再改成 error 色）
    static func statusLabel() -> NSTextField {
        let label = NSTextField(labelWithString: "")
        label.font = statusFont
        label.textColor = secondaryText
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    /// 主按钮：全窗口唯一的主操作。accent 底 + 白字，圆角按钮，不是胶囊。
    static func primaryButton(title: String, target: AnyObject?, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: target, action: action)
        button.bezelStyle = .rounded
        button.controlSize = .large
        button.bezelColor = accent
        button.contentTintColor = accentText
        button.font = primaryButtonFont
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }

    /// 次要按钮：无边框，图标 + 文字，次要色。安静，不抢主按钮的风头。
    /// 注意：NSButton.BezelStyle 没有 .borderless，无边框靠 isBordered = false。
    static func secondaryButton(title: String, symbol: String, target: AnyObject?, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: target, action: action)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        button.imagePosition = .imageLeading
        button.isBordered = false
        button.font = secondaryButtonFont
        button.contentTintColor = secondaryText
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }

    /// 图标按钮：28pt，SF Symbol 单色，用于工具栏（历史记录底部、语言互换等）。
    /// 用 .inline 样式：平时只显示图标，悬停时出现浅色底，符合 Mac 原生工具栏习惯。
    static func iconButton(symbol: String, tooltip: String, target: AnyObject?, action: Selector) -> NSButton {
        let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip) ?? NSImage(),
                              target: target, action: action)
        button.bezelStyle = .inline
        button.toolTip = tooltip
        button.contentTintColor = secondaryText
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: iconButtonSize),
            button.heightAnchor.constraint(equalToConstant: iconButtonSize),
        ])
        return button
    }

    /// 滚动文档容器：翻转坐标使短内容从顶部开始排，不沉到左下/底部。
    final class FlippedDocumentView: NSView {
        override var isFlipped: Bool { true }
    }

    /// 动态层颜色视图：layer 的 cgColor 是创建时外观的快照，
    /// 系统切浅/深色后不会自动更新（实测导航/历史栏/卡片冻结深色 #1E1E1E）。
    /// 保存语义 NSColor，外观变化时按当前外观重新解析。
    final class DynamicColorView: NSView {
        var dynamicBackground: NSColor? { didSet { needsDisplay = true } }
        var dynamicBorder: NSColor? { didSet { needsDisplay = true } }
        var onAppearanceChange: (() -> Void)?
        override var wantsUpdateLayer: Bool { true }
        override func updateLayer() {
            layer?.backgroundColor = dynamicBackground?.cgColor
            layer?.borderColor = dynamicBorder?.cgColor
        }
        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            needsDisplay = true
            onAppearanceChange?()
        }
    }
    /// 动态边框/底色滚动区（输入/译文框），同理随外观刷新。
    final class DynamicScrollView: NSScrollView {
        override var wantsUpdateLayer: Bool { true }
        override func updateLayer() {
            layer?.backgroundColor = DesignSystem.fieldBackground.cgColor
            layer?.borderColor = DesignSystem.separator.cgColor
        }
        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            needsDisplay = true
        }
    }

    /// 输入区容器：1pt 分隔线边框 + 8pt 圆角 + 文本底色。
    /// 文字直接落底色上看不出边界，加上这层克制的边界才一眼认得出这是可输入区；
    /// 不加投影、不加渐变、不做成大卡片；masksToBounds 让内容裁剪进圆角。
    static func styleFieldScrollView(_ scrollView: NSScrollView) {
        scrollView.wantsLayer = true
        // 底色/边框由 DynamicScrollView.updateLayer 按当前外观解析，
        // 这里不写 cgColor 快照，避免切浅色后冻结深色。
        scrollView.layer?.borderWidth = 1
        scrollView.layer?.cornerRadius = fieldRadius
        scrollView.layer?.masksToBounds = true
    }

    /// 图文按钮：图标在上、文字在下（Finder / Mail 工具栏的做法），一眼认得出是干什么的。
    /// 无边框、无胶囊、无彩色底；禁用时系统自动把图标和文字一起灰化。
    static func labeledIconButton(symbol: String, title: String, tooltip: String, target: AnyObject?, action: Selector) -> NSButton {
        let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip) ?? NSImage(),
                              target: target, action: action)
        button.title = title
        button.imagePosition = .imageAbove
        button.isBordered = false
        button.font = toolbarButtonFont
        button.contentTintColor = secondaryText
        button.toolTip = tooltip
        button.imageHugsTitle = false // 图标与文字留间隙，不贴在一起
        button.translatesAutoresizingMaskIntoConstraints = false
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 56).isActive = true
        return button
    }

    // MARK: 长文本防撑窗（全 App 统一）

    /// 换行标签：宽度由父容器决定，文本再长也只增高、不撑宽。
    static func wrappingLabel(_ text: String, font: NSFont,
                              color: NSColor = .labelColor) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = font
        label.textColor = color
        label.lineBreakMode = .byWordWrapping
        label.usesSingleLineMode = false
        label.cell?.wraps = true
        label.maximumNumberOfLines = 0
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    /// 单行截断标签：表格/列表用，完整文本靠详情区或 tooltip。
    static func truncatingLabel(_ text: String, font: NSFont,
                                color: NSColor = .labelColor) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = font
        label.textColor = color
        label.lineBreakMode = .byTruncatingTail
        label.usesSingleLineMode = true
        label.maximumNumberOfLines = 1
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    /// 递归把文本/按钮/输入控件设为可压缩：固有宽度不得撑大窗口。
    /// 固定尺寸图标按钮（已有等宽约束）不受影响，只降压缩阻力。
    static func preventIntrinsicStretch(_ view: NSView) {
        if view is NSTextField || view is NSButton
            || view is NSPopUpButton || view is NSSegmentedControl {
            view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            if let field = view as? NSTextField, !field.isEditable {
                if field.maximumNumberOfLines == 1 {
                    field.lineBreakMode = .byTruncatingTail
                } else {
                    field.lineBreakMode = .byWordWrapping
                    field.usesSingleLineMode = false
                    field.cell?.wraps = true
                }
            }
            if let button = view as? NSButton {
                button.cell?.wraps = true
                button.cell?.lineBreakMode = .byWordWrapping
            }
        }
        for sub in view.subviews { preventIntrinsicStretch(sub) }
        if let stack = view as? NSStackView {
            for sub in stack.arrangedSubviews { preventIntrinsicStretch(sub) }
        }
    }

    /// 首选宽 + 可收缩：窄窗时控件变窄，不把窗口顶宽。
    static func flexibleWidth(_ view: NSView, preferred: CGFloat,
                              minimum: CGFloat = 120) {
        view.translatesAutoresizingMaskIntoConstraints = false
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(lessThanOrEqualToConstant: preferred),
            view.widthAnchor.constraint(greaterThanOrEqualToConstant: minimum),
        ])
    }

    /// 表格列随表宽伸缩：长词条截断显示，不产生横向溢出。
    static func configureTable(_ table: NSTableView) {
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for column in table.tableColumns {
            column.resizingMask = [.autoresizingMask, .userResizingMask]
        }
    }

    /// 统一滚动区：文档宽度始终等于可见 clip 宽度。
    /// NSTextView/NSTableView 若只靠 autoresizingMask，窗口变窄后会保留旧的
    /// 排版宽度（实测 997 > 可见 612、234 > 202），右侧文字被硬裁且无横滚。
    /// 因此用 Auto Layout 把 documentView 宽度钉到 contentView，窗口缩放即重排。
    static func configureScrollView(_ scroll: NSScrollView, bottomInset: CGFloat = 24) {
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false
        // 右侧不留 contentInset：overlay 滚动条浮在内容上，
        // inset 会让文档排版宽与可见宽不一致，正是裁切来源之一。
        scroll.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: bottomInset, right: 0)
        guard let doc = scroll.documentView else { return }
        doc.translatesAutoresizingMaskIntoConstraints = false
        let alreadyPinned = scroll.contentView.constraints.contains {
            $0.identifier == "wuglow.documentWidth"
        } || doc.constraints.contains { $0.identifier == "wuglow.documentWidth" }
        if !alreadyPinned {
            let width = doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor)
            width.identifier = "wuglow.documentWidth"
            width.isActive = true
        }
        if let text = doc as? NSTextView {
            configureWrappingTextView(text)
            let heightPinned = doc.constraints.contains {
                $0.identifier == "wuglow.documentMinHeight"
            }
            if !heightPinned {
                let height = doc.heightAnchor.constraint(
                    greaterThanOrEqualTo: scroll.contentView.heightAnchor)
                height.identifier = "wuglow.documentMinHeight"
                height.isActive = true
            }
        }
        if let table = doc as? NSTableView {
            configureTable(table)
        }
    }

    /// 文本视图随可见容器宽度换行：容器宽跟随 text view，
    /// text view 宽由 configureScrollView 钉到 clip 宽，禁止固定排版宽。
    static func configureWrappingTextView(_ text: NSTextView) {
        text.isHorizontallyResizable = false
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.textContainer?.lineFragmentPadding = 0
        text.minSize = NSSize(width: 0, height: 0)
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                              height: CGFloat.greatestFiniteMagnitude)
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    /// 只读长文本滚动区：详情/画像/长段落统一用它，内部滚动不撑窗。
    static func scrollingText(height: CGFloat) -> (NSScrollView, NSTextView) {
        let text = NSTextView()
        text.isEditable = false
        text.isSelectable = true
        text.isRichText = false
        text.font = secondaryButtonFont
        text.textColor = textColorForScrollingText
        text.drawsBackground = false
        configureWrappingTextView(text)
        text.textContainerInset = NSSize(width: 8, height: 8)
        let scroll = NSScrollView()
        scroll.documentView = text
        configureScrollView(scroll, bottomInset: 12)
        scroll.borderType = .lineBorder
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: height).isActive = true
        scroll.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return (scroll, text)
    }
    private static var textColorForScrollingText: NSColor { .labelColor }
}

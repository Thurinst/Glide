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
    static let sidebarWidth: CGFloat = 230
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
    static let fieldRadius: CGFloat = 8

    // MARK: 字体（SF 系统字体，字号 + 字重一起定）
    static func pageTitle(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 24, weight: .bold)
        label.textColor = text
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
    /// 原型 .card：14pt 圆角、1pt 边框、18/20 内边距。
    static func card(_ content: NSView) -> NSView {
        let box = NSView(); box.wantsLayer = true
        box.layer?.backgroundColor = fieldBackground.cgColor
        box.layer?.borderColor = separator.cgColor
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
    static var accent: NSColor { .controlAccentColor }
    static var accentText: NSColor { .white }
    static var separator: NSColor { .separatorColor }
    /// 错误语义色：只用于翻译失败等错误状态
    static var error: NSColor { .systemRed }
    /// 侧边栏背景：比主区深/浅一档，形成分区，不用卡片
    static var sidebarBackground: NSColor { .controlBackgroundColor }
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
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    static func pageTitle(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 24, weight: .bold)
        label.textColor = text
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
    /// 原型 .card：14pt 圆角、1pt 边框、18/20 内边距。
    static func card(_ content: NSView) -> NSView {
        let box = NSView(); box.wantsLayer = true
        box.layer?.backgroundColor = fieldBackground.cgColor
        box.layer?.borderColor = separator.cgColor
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
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    /// 状态栏文字：11pt，三级色（错误时调用方再改成 error 色）
    static func statusLabel() -> NSTextField {
        let label = NSTextField(labelWithString: "")
        label.font = statusFont
        label.textColor = tertiaryText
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

    /// 输入区容器：1pt 分隔线边框 + 8pt 圆角 + 文本底色。
    /// 文字直接落底色上看不出边界，加上这层克制的边界才一眼认得出这是可输入区；
    /// 不加投影、不加渐变、不做成大卡片；masksToBounds 让内容裁剪进圆角。
    static func styleFieldScrollView(_ scrollView: NSScrollView) {
        scrollView.wantsLayer = true
        scrollView.layer?.borderColor = separator.cgColor
        scrollView.layer?.borderWidth = 1
        scrollView.layer?.cornerRadius = fieldRadius
        scrollView.layer?.backgroundColor = fieldBackground.cgColor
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
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }
}

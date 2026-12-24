import AppKit

/// 删除按钮：保持原图标与文字位置，不显示锁；
/// 点击后弹确认框，用户确认才执行。
final class GuardedDeleteButton: NSButton {
    private let baseTitle: String
    var onConfirm: (() -> Void)?
    /// 兼容旧宿主回调；确认弹窗不再需要状态提示。
    var onStateHint: ((String) -> Void)?

    init(title: String, symbol: String? = nil, compact: Bool = false) {
        self.baseTitle = title
        super.init(frame: .zero)
        self.title = title
        target = self
        action = #selector(mainTapped)
        isBordered = false
        contentTintColor = .systemRed
        font = compact ? DesignSystem.toolbarButtonFont
                       : DesignSystem.secondaryButtonFont
        if let symbol {
            image = NSImage(systemSymbolName: symbol,
                            accessibilityDescription: title)
            imagePosition = compact ? .imageAbove : .imageLeading
        }
        toolTip = title
        imageHugsTitle = true
        translatesAutoresizingMaskIntoConstraints = false
        if compact {
            heightAnchor.constraint(greaterThanOrEqualToConstant: 46).isActive = true
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    @objc private func mainTapped() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = baseTitle
        alert.informativeText = DeleteConfirmation.message(for: baseTitle)
        alert.addButton(withTitle: baseTitle)
        alert.addButton(withTitle: "取消")
        alert.buttons.first?.hasDestructiveAction = true
        if alert.runModal() == .alertFirstButtonReturn {
            onConfirm?()
        }
    }
}

/// 版本号只读展示，不承担解锁功能。
final class VersionLabelView: NSView {
    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let short = Bundle.main.infoDictionary?[
            "CFBundleShortVersionString"] as? String ?? "未知"
        let build = Bundle.main.infoDictionary?[
            "CFBundleVersion"] as? String ?? ""
        let label = NSTextField(labelWithString:
            (build.isEmpty || build == short)
                ? "版本 \(short)" : "版本 \(short)（\(build)）")
        label.font = DesignSystem.secondaryButtonFont
        label.textColor = DesignSystem.secondaryText
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor),
            label.leadingAnchor.constraint(equalTo: leadingAnchor),
            label.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }
}

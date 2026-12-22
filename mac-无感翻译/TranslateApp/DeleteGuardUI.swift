import AppKit

/// 删除防误操作组件（UI_DESIGN §4.8，用户定版）：
/// 红色字体 + 默认锁定（🔒）；锁定态点击原位置换提示
/// 「先解锁：关于页连点版本号 7 次」约 2.4 秒恢复；
/// 解锁后点击原位置换「确认删除（红底）/ 取消」，
/// 取消或约 6 秒无操作自动恢复。不弹模态框。
/// 所有删除入口共用 DeleteLockStore 同一锁定状态，无后门。
final class GuardedDeleteButton: NSView {
    private let mainButton = NSButton()
    private let confirmButton = NSButton()
    private let cancelButton = NSButton()
    private let hintLabel = NSTextField(labelWithString: "")
    private var resetTimer: Timer?
    private let baseTitle: String
    private let symbol: String?
    private let compact: Bool
    var onConfirm: (() -> Void)?
    var isEnabled: Bool {
        get { mainButton.isEnabled }
        set { mainButton.isEnabled = newValue }
    }
    /// 锁定/确认状态变化时通知宿主刷新状态文案
    var onStateHint: ((String) -> Void)?

    /// compact=true 为历史工具栏图文样式（图标在上、文字在下）
    init(title: String, symbol: String? = nil, compact: Bool = false) {
        self.baseTitle = title
        self.symbol = symbol
        self.compact = compact
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        build()
        refreshLockAppearance()
        NotificationCenter.default.addObserver(
            self, selector: #selector(lockDidChange),
            name: DeleteLockStore.didChangeNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    deinit {
        resetTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    private func build() {
        mainButton.target = self
        mainButton.action = #selector(mainTapped)
        mainButton.isBordered = false
        mainButton.contentTintColor = .systemRed
        mainButton.font = compact ? DesignSystem.toolbarButtonFont
                                  : DesignSystem.secondaryButtonFont
        if let symbol {
            mainButton.image = NSImage(systemSymbolName: symbol,
                                       accessibilityDescription: baseTitle)
            mainButton.imagePosition = compact ? .imageAbove : .imageLeading
        }
        mainButton.translatesAutoresizingMaskIntoConstraints = false

        confirmButton.title = "确认删除"
        confirmButton.bezelStyle = .rounded
        confirmButton.bezelColor = .systemRed
        confirmButton.contentTintColor = .white
        confirmButton.font = DesignSystem.secondaryButtonFont
        confirmButton.target = self
        confirmButton.action = #selector(confirmTapped)
        confirmButton.translatesAutoresizingMaskIntoConstraints = false
        confirmButton.isHidden = true

        cancelButton.title = "取消"
        cancelButton.bezelStyle = .rounded
        cancelButton.font = DesignSystem.secondaryButtonFont
        cancelButton.target = self
        cancelButton.action = #selector(cancelTapped)
        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        cancelButton.isHidden = true

        hintLabel.font = DesignSystem.hintFont
        hintLabel.textColor = .systemRed
        hintLabel.lineBreakMode = .byWordWrapping
        hintLabel.usesSingleLineMode = false
        hintLabel.cell?.wraps = true
        hintLabel.alignment = .center
        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        hintLabel.isHidden = true

        let row = NSStackView(views: [mainButton, confirmButton,
                                      cancelButton, hintLabel])
        row.orientation = compact ? .vertical : .horizontal
        row.alignment = compact ? .centerX : .centerY
        row.spacing = DesignSystem.space4
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @objc private func lockDidChange() { refreshLockAppearance() }

    private func refreshLockAppearance() {
        let locked = !DeleteLockStore.shared.isUnlocked
        mainButton.title = locked ? "🔒 \(baseTitle)" : baseTitle
        mainButton.toolTip = locked
            ? "删除已锁定：关于/产品身份页连点版本号 7 次解锁"
            : baseTitle
    }

    private func showMain() {
        resetTimer?.invalidate()
        resetTimer = nil
        mainButton.isHidden = false
        confirmButton.isHidden = true
        cancelButton.isHidden = true
        hintLabel.isHidden = true
        refreshLockAppearance()
    }

    @objc private func mainTapped() {
        guard DeleteLockStore.shared.isUnlocked else {
            // 锁定态：原位置换提示，约 2.4 秒恢复，不执行删除
            mainButton.isHidden = true
            hintLabel.stringValue = "先解锁：关于页连点版本号 7 次"
            hintLabel.isHidden = false
            onStateHint?("删除已锁定：到「产品身份」或设置→关于，"
                         + "连点版本号 7 次解锁。")
            resetTimer?.invalidate()
            resetTimer = Timer.scheduledTimer(
                withTimeInterval: DeleteLock.lockedHintDuration,
                repeats: false) { [weak self] _ in self?.showMain() }
            return
        }
        // 解锁态：原位置换确认/取消，约 6 秒无操作自动恢复
        mainButton.isHidden = true
        confirmButton.isHidden = false
        cancelButton.isHidden = false
        resetTimer?.invalidate()
        resetTimer = Timer.scheduledTimer(
            withTimeInterval: DeleteLock.confirmTimeout,
            repeats: false) { [weak self] _ in self?.showMain() }
    }

    @objc private func confirmTapped() {
        showMain()
        onConfirm?()
    }

    @objc private func cancelTapped() { showMain() }

    override var intrinsicContentSize: NSSize {
        // 置换前后尺寸变化由 stack 自适应；给一个稳定下限防工具栏抖动
        NSSize(width: compact ? 44 : 72, height: compact ? 36 : 24)
    }
}

/// 版本号连点解锁入口（关于页/产品身份页共用）：
/// 连点过程提示还差几次，第 7 次解锁并明示状态。
final class VersionTapView: NSView {
    private let versionLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private let tapButton = NSButton()

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let short = Bundle.main.infoDictionary?[
            "CFBundleShortVersionString"] as? String ?? "未知"
        let build = Bundle.main.infoDictionary?[
            "CFBundleVersion"] as? String ?? ""
        versionLabel.stringValue = (build.isEmpty || build == short)
            ? "版本 \(short)" : "版本 \(short)（\(build)）"
        versionLabel.font = DesignSystem.secondaryButtonFont
        versionLabel.textColor = DesignSystem.secondaryText
        versionLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = DesignSystem.hintFont
        statusLabel.textColor = DesignSystem.tertiaryText
        statusLabel.lineBreakMode = .byWordWrapping
        statusLabel.usesSingleLineMode = false
        statusLabel.cell?.wraps = true
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        tapButton.title = ""
        tapButton.isBordered = false
        tapButton.target = self
        tapButton.action = #selector(tapped)
        tapButton.toolTip = "连点 7 次解锁删除功能（防误操作）"
        tapButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(versionLabel)
        addSubview(statusLabel)
        addSubview(tapButton)
        NSLayoutConstraint.activate([
            versionLabel.topAnchor.constraint(equalTo: topAnchor),
            versionLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            statusLabel.topAnchor.constraint(
                equalTo: versionLabel.bottomAnchor,
                constant: DesignSystem.space4),
            statusLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            statusLabel.trailingAnchor.constraint(
                lessThanOrEqualTo: trailingAnchor),
            statusLabel.bottomAnchor.constraint(equalTo: bottomAnchor),
            tapButton.topAnchor.constraint(equalTo: versionLabel.topAnchor),
            tapButton.leadingAnchor.constraint(
                equalTo: versionLabel.leadingAnchor),
            tapButton.widthAnchor.constraint(
                equalTo: versionLabel.widthAnchor),
            tapButton.heightAnchor.constraint(
                equalTo: versionLabel.heightAnchor),
        ])
        refreshStatus()
        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshStatus),
            name: DeleteLockStore.didChangeNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    deinit { NotificationCenter.default.removeObserver(self) }

    @objc private func refreshStatus() {
        statusLabel.stringValue = DeleteLockStore.shared.lock.statusText
    }

    @objc private func tapped() {
        switch DeleteLockStore.shared.tapVersion() {
        case .progress(let remaining):
            statusLabel.stringValue = "再连点 \(remaining) 次解锁删除功能"
        case .unlocked:
            statusLabel.stringValue = "删除功能已解锁（本次运行有效）"
        case .alreadyUnlocked:
            statusLabel.stringValue = "删除功能已解锁（本次运行有效）"
        }
    }
}

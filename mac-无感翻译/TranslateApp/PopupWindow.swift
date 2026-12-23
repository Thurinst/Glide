import AppKit
import AVFoundation

/// 悬浮翻译窗：沉浸式翻译风格，内容优先、少 chrome
/// - 无边框 NSPanel，窗口本身全透明；圆角由容器 NSView 的 layer 裁剪（修掉矩形四角的白角/黑角）
/// - 顶部只有左上角一颗红色关闭圆钮；原文小灰字在上、译文大字在下；底部一排 36pt 圆形按钮
final class PopupWindow: NSPanel {
    private let originalLabel = NSTextField(labelWithString: "")
    private let resultLabel = NSTextField(labelWithString: "")
    /// 底部小灰字：平时显示引擎名，复制后短暂显示「已复制 ✓」，出错时显示错误信息
    private let statusLabel = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()
    var currentTranslation = ""
    /// 当前原文（朗读原文用；就算原文行隐藏了也能读）
    private var currentOriginal = ""
    /// 当前引擎名（复制反馈消失后恢复显示它）
    private var currentEngineName = ""
    private var pinned = false
    /// 多引擎对照区：主结果之外的其他引擎译文，纵向排列
    private let alternatesStack = NSStackView()
    private var pinButton: NSButton!
    /// 主纵向容器（存下来，后面按实际内容量它的高度来调窗口）
    private let contentStack = NSStackView()
    private let bodyStack = NSStackView()
    private let bodyScroll = NSScrollView()
    private var bodyHeightConstraint: NSLayoutConstraint?
    /// Esc 监听（全局+本地常驻）：弹窗不抢焦点时按键去别的 App 靠全局；
    /// 点过弹窗按钮后本 App 激活、全局监听收不到，靠本地。两者都只在可见时动作。
    private var escMonitor: Any?
    private var escLocalMonitor: Any?

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 380, height: 150),
                   styleMask: [.nonactivatingPanel, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        // 圆角容器：窗口矩形四角由它裁掉，毛玻璃只在圆角内显示
        // 只靠毛玻璃自己的 cornerRadius 不够：毛玻璃的背景由窗口服务合成，会无视 layer 圆角，
        // 矩形四角就漏出白/黑色；改成容器 NSView 的 layer 裁剪，合成时整个效果被裁进圆角矩形
        let container = NSView()
        container.wantsLayer = true
        container.layer?.cornerRadius = 16
        container.layer?.masksToBounds = true
        container.layer?.backgroundColor = NSColor.clear.cgColor
        container.autoresizingMask = [.width, .height]
        contentView = container

        // 毛玻璃底，铺满容器，同样圆角裁剪
        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 16
        effect.layer?.masksToBounds = true
        effect.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(effect)
        NSLayoutConstraint.activate([
            effect.topAnchor.constraint(equalTo: container.topAnchor),
            effect.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            effect.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            effect.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])

        func makeLabel(_ label: NSTextField, font: NSFont, color: NSColor) {
            label.font = font
            label.textColor = color
            label.lineBreakMode = .byWordWrapping
            label.usesSingleLineMode = false
            label.cell?.wraps = true
            // 告诉 Auto Layout 这行最多 348pt 宽（窗口 380 － 左右各 16 边距），否则它按单行不换行量高度，译文就横着冲出屏幕
            label.preferredMaxLayoutWidth = 348
            label.maximumNumberOfLines = 0
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.isSelectable = true
            label.isEditable = false
            label.backgroundColor = .clear
            label.isBordered = false
            label.translatesAutoresizingMaskIntoConstraints = false
        }
        makeLabel(originalLabel, font: .systemFont(ofSize: 12.5), color: .secondaryLabelColor)
        makeLabel(resultLabel, font: .systemFont(ofSize: 16), color: .labelColor)
        // 底部小灰字：单行，超长截断，不挤占按钮
        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .tertiaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.usesSingleLineMode = true
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        statusLabel.isSelectable = false
        statusLabel.isEditable = false
        statusLabel.backgroundColor = .clear
        statusLabel.isBordered = false
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        // 顶部：左上角红色关闭圆钮 + 右侧小 spinner（翻译中才显示）
        let closeButton = trafficCloseButton()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.isDisplayedWhenStopped = false
        let topSpacer = NSView()
        topSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        topSpacer.translatesAutoresizingMaskIntoConstraints = false
        let topRow = NSStackView(views: [closeButton, topSpacer, spinner])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.translatesAutoresizingMaskIntoConstraints = false

        // 底部操作：36pt 圆形按钮 + 底部小字（引擎名/已复制）+ Esc 关闭
        let speakOrigButton = iconButton(symbol: "speaker.wave.1.fill", tooltip: "朗读原文", action: #selector(speakOriginal))
        let speakButton = iconButton(symbol: "speaker.wave.2.fill", tooltip: "朗读译文", action: #selector(speakTranslation))
        let copyButton = iconButton(symbol: "doc.on.doc", tooltip: "复制译文", action: #selector(copyTranslation))
        let teachButton = iconButton(symbol: "pencil", tooltip: "纠正译法（记住）", action: #selector(teachCorrection))
        pinButton = iconButton(symbol: "pin", tooltip: "固定窗口", action: #selector(togglePin))
        let hintLabel = NSTextField(labelWithString: "Esc 关闭")
        hintLabel.font = .systemFont(ofSize: 11)
        hintLabel.textColor = .tertiaryLabelColor
        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        let actionSpacer = NSView()
        actionSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        actionSpacer.translatesAutoresizingMaskIntoConstraints = false
        let actions = NSStackView(views: [speakOrigButton, speakButton, copyButton, teachButton, pinButton, actionSpacer, statusLabel, hintLabel])
        actions.orientation = .horizontal
        actions.alignment = .centerY
        actions.spacing = 6
        actions.translatesAutoresizingMaskIntoConstraints = false

        alternatesStack.orientation = .vertical
        alternatesStack.alignment = .leading
        alternatesStack.spacing = 6
        alternatesStack.isHidden = true
        alternatesStack.translatesAutoresizingMaskIntoConstraints = false

        // 长原文/译文/对照在弹窗内部滚动，窗口宽固定、高度封顶，不冲出屏幕
        bodyStack.orientation = .vertical
        bodyStack.alignment = .leading
        bodyStack.spacing = 8
        bodyStack.translatesAutoresizingMaskIntoConstraints = false
        [originalLabel, resultLabel, alternatesStack].forEach {
            bodyStack.addArrangedSubview($0)
        }
        bodyStack.setCustomSpacing(10, after: resultLabel)
        let bodyDoc = DesignSystem.FlippedDocumentView()
        bodyDoc.translatesAutoresizingMaskIntoConstraints = false
        bodyDoc.addSubview(bodyStack)
        bodyScroll.documentView = bodyDoc
        bodyScroll.hasVerticalScroller = true
        bodyScroll.hasHorizontalScroller = false
        bodyScroll.autohidesScrollers = true
        bodyScroll.borderType = .noBorder
        bodyScroll.drawsBackground = false
        bodyScroll.translatesAutoresizingMaskIntoConstraints = false
        bodyHeightConstraint = bodyScroll.heightAnchor.constraint(
            equalToConstant: 80)
        bodyHeightConstraint?.isActive = true
        NSLayoutConstraint.activate([
            bodyDoc.widthAnchor.constraint(
                equalTo: bodyScroll.contentView.widthAnchor),
            bodyStack.topAnchor.constraint(equalTo: bodyDoc.topAnchor),
            bodyStack.leadingAnchor.constraint(equalTo: bodyDoc.leadingAnchor),
            bodyStack.trailingAnchor.constraint(equalTo: bodyDoc.trailingAnchor),
            bodyStack.bottomAnchor.constraint(equalTo: bodyDoc.bottomAnchor),
            originalLabel.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            resultLabel.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            alternatesStack.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
        ])

        contentStack.orientation = .vertical
        contentStack.alignment = .leading
        contentStack.spacing = 8
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        [topRow, bodyScroll, actions].forEach { contentStack.addArrangedSubview($0) }
        contentStack.setCustomSpacing(4, after: topRow)
        contentStack.setCustomSpacing(10, after: bodyScroll)
        effect.addSubview(contentStack)
        NSLayoutConstraint.activate([
            contentStack.topAnchor.constraint(equalTo: effect.topAnchor, constant: 12),
            contentStack.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 16),
            contentStack.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -16),
            contentStack.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -12),
            topRow.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
            bodyScroll.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
            actions.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
        ])
        escMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, self.isVisible, event.keyCode == 53 else { return }
            self.dismissByEsc()
        }
        escLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, self.isVisible, event.keyCode == 53 else { return event }
            self.dismissByEsc()
            return nil // 吞掉 Esc，不让它再触发其他取消动作
        }
    }

    /// 左上角红色关闭圆钮（16pt，像 Mac 红绿灯里的红灯）
    private func trafficCloseButton() -> NSButton {
        let raw = NSImage(systemSymbolName: "xmark", accessibilityDescription: "关闭") ?? NSImage()
        let img = raw.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9, weight: .bold)) ?? raw
        let b = NSButton(image: img, target: self, action: #selector(closePopup))
        b.isBordered = false
        b.toolTip = "关闭（Esc）"
        b.wantsLayer = true
        b.layer?.backgroundColor = NSColor(red: 1.0, green: 0.37, blue: 0.34, alpha: 1.0).cgColor
        b.layer?.cornerRadius = 8
        b.contentTintColor = .white
        b.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            b.widthAnchor.constraint(equalToConstant: 16),
            b.heightAnchor.constraint(equalToConstant: 16),
        ])
        return b
    }

    /// 底部圆形操作按钮：36pt，图标 16pt，好点
    private func iconButton(symbol: String, tooltip: String, action: Selector) -> NSButton {
        let raw = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip) ?? NSImage()
        let img = raw.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)) ?? raw
        let b = NSButton(image: img, target: self, action: action)
        b.bezelStyle = .circular
        b.toolTip = tooltip
        b.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            b.widthAnchor.constraint(equalToConstant: 36),
            b.heightAnchor.constraint(equalToConstant: 36),
        ])
        return b
    }

    @objc private func copyTranslation() {
        guard !currentTranslation.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(currentTranslation, forType: .string)
        statusLabel.stringValue = "已复制 ✓"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self = self, self.statusLabel.stringValue == "已复制 ✓" else { return }
            self.statusLabel.stringValue = self.currentEngineName
        }
    }
    @objc private func teachCorrection() {
        guard !currentOriginal.isEmpty, !currentTranslation.isEmpty else { return }
        TeachUI.promptCorrection(original: currentOriginal,
                                 current: currentTranslation) { [weak self] correct in
            guard let self else { return }
            self.currentTranslation = correct
            self.resultLabel.stringValue = correct
            self.statusLabel.stringValue = "已记住这个译法 ✓"
        }
    }
    @objc private func speakOriginal() {
        guard !currentOriginal.isEmpty else { return }
        let detected = TranslationService.shared.detectLanguage(of: currentOriginal)
        SpeechService.shared.speak(currentOriginal, language: detected == "zh" ? "zh-CN" : "en-US", kind: .original, trigger: "manual", entry: "popup")
    }
    @objc private func speakTranslation() {
        guard !currentTranslation.isEmpty else { return }
        // 译文语言按实际翻译方向（自动翻转后与固定目标可能不同）
        let target = TranslationService.shared.targetLanguage(for: currentOriginal)
        SpeechService.shared.speak(currentTranslation, language: target == "en" ? "en-US" : "zh-CN", kind: .translation, trigger: "manual", entry: "popup")
    }
    @objc private func togglePin() {
        pinned.toggle()
        pinButton.image = NSImage(systemSymbolName: pinned ? "pin.fill" : "pin",
                                  accessibilityDescription: "固定窗口")
        pinButton.contentTintColor = pinned ? .controlAccentColor : nil
    }
    @objc private func closePopup() { SpeechService.shared.stop(); orderOut(nil) }

    /// Esc 关闭：停朗读并关弹窗（截图会话有自己的 Esc 监听，互不影响）
    private func dismissByEsc() { SpeechService.shared.stop(); orderOut(nil) }

    /// 对外隐藏：右键出菜单、切换 App 等场景调用
    func hide() { orderOut(nil) }

    override func cancelOperation(_ sender: Any?) { SpeechService.shared.stop(); orderOut(nil) }

    func show(original: String, near mouse: NSPoint) {
        currentTranslation = ""
        currentOriginal = original
        alternatesStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        alternatesStack.isHidden = true
        originalLabel.stringValue = TranslateSettings.shared.showOriginal ? original : ""
        originalLabel.isHidden = !TranslateSettings.shared.showOriginal
        resultLabel.stringValue = "正在翻译…"
        currentEngineName = TranslateSettings.shared.engine.displayName
        statusLabel.stringValue = currentEngineName
        spinner.startAnimation(nil)

        var frame = self.frame
        frame.size.width = 380
        frame.size.height = 150
        var origin = NSPoint(x: mouse.x + 12, y: mouse.y - frame.height - 8)
        if let screen = NSScreen.main {
            let visible = screen.visibleFrame
            if origin.x + frame.width > visible.maxX { origin.x = mouse.x - frame.width - 12 }
            if origin.y < visible.minY { origin.y = mouse.y + 12 }
        }
        alphaValue = 0
        setFrame(NSRect(origin: origin, size: frame.size), display: true)
        orderFrontRegardless()
        // 不 makeKey 抢键盘焦点（P0-2026-001）：nonactivatingPanel 只展示，
        // Esc 由全局监听关窗，用户当前 App 的键盘输入不受影响
        animator().alphaValue = 1
    }

    /// 按内容调高：正文区封顶 360 内部滚动，窗口总高封顶 500 且不超可见区。
    private func resizeToContent() {
        contentView?.layoutSubtreeIfNeeded()
        let bodyH = min(360, max(40, bodyStack.fittingSize.height))
        bodyHeightConstraint?.constant = bodyH
        contentView?.layoutSubtreeIfNeeded()
        let contentH = contentStack.fittingSize.height + 24
        var h = min(500, max(120, contentH))
        let visible = (self.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        if h > visible.height, visible.height > 0 { h = visible.height }
        var f = frame
        f.size.width = 380
        f.size.height = h
        f.origin.y = frame.origin.y + frame.height - h
        if visible.height > 0 {
            if f.origin.y < visible.minY { f.origin.y = visible.minY }
            if f.origin.y + h > visible.maxY { f.origin.y = visible.maxY - h }
            if f.origin.x + f.width > visible.maxX {
                f.origin.x = visible.maxX - f.width
            }
            if f.origin.x < visible.minX { f.origin.x = visible.minX }
        }
        setFrame(f, display: true, animate: true)
    }

    func showResult(_ text: String) {
        showResult(text, engineName: TranslateSettings.shared.engine.displayName)
    }

    /// 带引擎名的结果（润色模式、多引擎对照时用）
    func showResult(_ text: String, engineName: String) {
        currentTranslation = text
        spinner.stopAnimation(nil)
        resultLabel.stringValue = text
        currentEngineName = engineName
        statusLabel.stringValue = engineName
        // 新一次翻译先清掉上次的对照区
        alternatesStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        alternatesStack.isHidden = true
        resizeToContent()
    }

    /// 多引擎对照：主结果之外的引擎译文纵向排列在主结果下方
    func showAlternates(_ items: [(title: String, text: String)]) {
        guard !items.isEmpty else { return }
        alternatesStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for item in items {
            let label = NSTextField(labelWithString: "\(item.title)：\(item.text)")
            label.font = .systemFont(ofSize: 12.5)
            label.textColor = .secondaryLabelColor
            label.lineBreakMode = .byWordWrapping
            label.usesSingleLineMode = false
            label.cell?.wraps = true
            label.preferredMaxLayoutWidth = 348
            label.maximumNumberOfLines = 0
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.isSelectable = true
            label.isEditable = false
            label.backgroundColor = .clear
            label.isBordered = false
            label.translatesAutoresizingMaskIntoConstraints = false
            alternatesStack.addArrangedSubview(label)
            label.widthAnchor.constraint(equalTo: alternatesStack.widthAnchor).isActive = true
        }
        alternatesStack.isHidden = false
        resizeToContent()
    }

    func showError(_ message: String) {
        spinner.stopAnimation(nil)
        resultLabel.stringValue = "翻译失败，请检查网络或 API Key 设置"
        statusLabel.stringValue = message
    }
}

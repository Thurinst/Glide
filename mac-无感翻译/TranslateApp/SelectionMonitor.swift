import AppKit
import ApplicationServices

/// 监听划词：鼠标松开后 0.15s 读当前 App 的选中文本。
/// 优先走 Accessibility（不碰剪贴板），拿不到时再用 Cmd+C 兜底。
/// 防误触：只有拖拽选词（鼠标按下后移动过）才走 Cmd+C 兜底；单纯点一下（点文件名、点空白处）只读 AX，
/// 避免把文件名、文件路径或别处残留的选中文字当成划词翻译。
final class SelectionMonitor {
    /// (文本, 位置, 入口 source: selection/double_click/copy)
    var onSelectedText: ((String, NSPoint, String) -> Void)?
    /// 模拟 Cmd+C 结束后通知外部同步剪贴板监听的 changeCount，
    /// 避免「复制翻译」把我们自己复制/恢复的内容当成用户复制再触发一次
    var onClipboardSettled: (() -> Void)?
    var isCopyingSelection: Bool { clipboardFallbackInFlight }
    private var mouseMonitor: Any?
    private var mouseDownMonitor: Any?
    private var localDownMonitor: Any?
    private var localUpMonitor: Any?
    private var started = false
    private var mouseDownPoint: NSPoint = .zero
    private var lastText = ""
    private var lastDeliverTime: Date = .distantPast
    private var pendingFetch: DispatchWorkItem?

    func start() {
        // 幂等：重复 start 不得重复注册监听器（P0-2026-001 资源生命周期）
        guard !started else { return }
        started = true
        // 记下每次鼠标按下的位置，用来判断松开时是不是一次拖拽选词；
        // 按下说明用户开始新的选择，取消上一次还没执行的读取，避免读到拖拽途中的中间选区
        mouseDownMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            self?.mouseDownPoint = NSEvent.mouseLocation
            self?.pendingFetch?.cancel()
            self?.pendingFetch = nil
        }
        // 全局鼠标松开监听（需要辅助功能权限，否则拿不到选中文本）
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
            self?.handleMouseUp(event, allowClipboardFallback: true)
        }
        // 也监听本 App 内的按下/松开，方便在主窗口/设置里选词（本 App 内只读 AX，不模拟 Cmd+C）
        localDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            self?.mouseDownPoint = NSEvent.mouseLocation
            self?.pendingFetch?.cancel()
            self?.pendingFetch = nil
            return event
        }
        localUpMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
            self?.handleMouseUp(event, allowClipboardFallback: false)
            return event
        }
    }

    func stop() {
        started = false
        if let m = mouseMonitor { NSEvent.removeMonitor(m) }
        if let m = mouseDownMonitor { NSEvent.removeMonitor(m) }
        if let m = localDownMonitor { NSEvent.removeMonitor(m) }
        if let m = localUpMonitor { NSEvent.removeMonitor(m) }
        mouseMonitor = nil
        mouseDownMonitor = nil
        localDownMonitor = nil
        localUpMonitor = nil
        pendingFetch?.cancel()
        pendingFetch = nil
    }

    private func handleMouseUp(_ event: NSEvent, allowClipboardFallback: Bool) {
        guard TranslateSettings.shared.autoTranslateOnSelect else { return }
        // 选词动作分两类，可分别开关：
        // 拖拽划词：按下后移动超过 5pt，或 Shift+点击扩选；
        // 双击/三击选词：没有拖拽位移，但同样是明确的选词动作。
        // 两类都允许 Cmd+C 兜底：有些 App（网页类编辑器等）AX 读不到选区，
        // 只靠 AX 时双击永远不出按钮；双击文件名走兜底会被文件链接过滤拦下。
        // 单纯点一下不读选区，只清去重记录，避免点文件名、点空白处误翻译，
        // 也让同一段文字之后能重新选中。
        let up = NSEvent.mouseLocation
        let dx = up.x - mouseDownPoint.x
        let dy = up.y - mouseDownPoint.y
        let dragged = (dx * dx + dy * dy) >= 25 || event.modifierFlags.contains(.shift)
        let multiClick = event.clickCount >= 2
        let s = TranslateSettings.shared
        if (dragged && s.dragSelectEnabled) || (multiClick && s.doubleClickSelectEnabled) {
            // 双击选词用复制通道核对选区：有些 App（如 WorkBuddy）的 AX 选区位置偏一格，
            // 读出来会带上前面的标点、丢掉最后一个字母，复制结果才是真实选区
            scheduleFetch(allowClipboardFallback: allowClipboardFallback,
                          verifyWithClipboard: multiClick && !dragged,
                          source: multiClick && !dragged
                              ? "double_click" : "selection")
        } else {
            lastText = ""
        }
    }

    /// 松开后 0.15s 再读选区，给目标 App 更新选区的时间。
    /// 连续松开（双击选词、快速重选）只保留最后一次的读取，
    /// 旧的读取若照常执行，可能读到中间状态或覆盖新选择。
    /// 记下松开时的前台 App：读取前若已切换到别的 App（如双击文件打开了新 App），
    /// 这次选词意图已失效，放弃读取，避免把 Cmd+C 发到新 App 里。
    private func scheduleFetch(allowClipboardFallback: Bool, verifyWithClipboard: Bool = false,
                               source: String = "selection") {
        pendingFetch?.cancel()
        let expectedBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let item = DispatchWorkItem { [weak self] in
            self?.pendingFetch = nil
            self?.fetchSelectedText(allowClipboardFallback: allowClipboardFallback,
                                    expectedBundleID: expectedBundleID,
                                    verifyWithClipboard: verifyWithClipboard,
                                    source: source)
        }
        pendingFetch = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: item)
    }

    /// 手动触发：翻译剪贴板 / 当前选中（快捷键用）
    func translateClipboardOrSelection() {
        fetchSelectedText(forceClipboardFallback: true, source: "copy_manual")
    }

    /// 某段文字已经进入翻译（点「译」按钮、快捷键、复制触发）时记下，
    /// 防止紧接着的选区读取把同一段文字再送一遍、按钮重复出现。
    func noteHandled(_ text: String) {
        lastText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        lastDeliverTime = Date()
    }

    private func fetchSelectedText(forceClipboardFallback: Bool = false, allowClipboardFallback: Bool = true,
                                   expectedBundleID: String? = nil, verifyWithClipboard: Bool = false,
                                   source: String = "selection") {
        if let expectedBundleID,
           NSWorkspace.shared.frontmostApplication?.bundleIdentifier != expectedBundleID {
            return
        }
        let mouse = NSEvent.mouseLocation
        if let text = axSelectedText(), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // 双击选词、或 AX 文字以空格/标点开头（选区错位一格的典型样子，如「，CarPla」）时，
            // 用复制结果核对：一致恢复原剪贴板，不一致以复制结果为准
            if allowClipboardFallback && shouldUseClipboardFallback()
                && (verifyWithClipboard || Self.looksShifted(text)) {
                clipboardFallback(at: mouse, axText: text, source: source)
            } else {
                deliver(text, at: mouse, source: source)
            }
            return
        }
        if forceClipboardFallback || (allowClipboardFallback && shouldUseClipboardFallback()) {
            clipboardFallback(at: mouse, source: source)
        } else {
            // 当前没有选中文字（点空白处取消选择等）：清掉去重记录，
            // 之后再选同一段文字也能正常出「译」按钮
            lastText = ""
        }
    }

    private func deliver(_ text: String, at point: NSPoint, source: String = "selection") {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 1, t.count <= 5000 else { return }
        // 选中的是一串网址（如 https://...、www.xxx.com、xxx.com）不翻译
        guard !Self.isURLLike(t) else { return }
        // 同一段文本短时间内重复触发只算一次（如双击选词的两次松开）；
        // 超过 1 秒再选同一段文字，照常出按钮/弹窗
        if t == lastText && Date().timeIntervalSince(lastDeliverTime) < 1.0 { return }
        lastText = t
        lastDeliverTime = Date()
        onSelectedText?(t, point, source)
    }

    // MARK: Accessibility 读取选中文本
    private func axSelectedText() -> String? {
        let systemWide = AXUIElementCreateSystemWide()
        var focusedApp: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedApplicationAttribute as CFString, &focusedApp) == .success,
              let app = focusedApp else { return nil }
        let appElement = app as! AXUIElement
        var focusedUI: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedUIElementAttribute as CFString, &focusedUI) == .success,
              let ui = focusedUI else { return nil }
        let element = ui as! AXUIElement
        // 先直接读选中文本
        var value: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &value) == .success,
           let s = value as? String, !s.isEmpty {
            return s
        }
        // 有些 App（浏览器地址栏等）选中文本在 value 里带 range，退而读 selectedTextRange + value
        var rangeValue: CFTypeRef?
        var fullValue: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeValue) == .success,
           AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &fullValue) == .success,
           let full = fullValue as? String,
           let rangeValue {
            let range = unsafeBitCast(rangeValue, to: AXValue.self)
            var cfRange = CFRange()
            if AXValueGetValue(range, .cfRange, &cfRange) {
                // AX 的 range 以 UTF-16 长度计，必须按 NSString 的 NSRange 切；
                // 按 Swift Character 数切会在选区前有特殊字符时错位，读到后面的文字
                let ns = full as NSString
                guard cfRange.location >= 0, cfRange.length > 0,
                      cfRange.location + cfRange.length <= ns.length else { return nil }
                let s = ns.substring(with: NSRange(location: cfRange.location, length: cfRange.length))
                if !s.isEmpty { return s }
            }
        }
        return nil
    }

    // MARK: 剪贴板兜底：保存旧剪贴板 -> 模拟 Cmd+C -> 读新剪贴板 -> 恢复旧剪贴板
    private var clipboardFallbackInFlight = false
    private func shouldUseClipboardFallback() -> Bool {
        // 默认开启兜底：很多 App（Chrome、Word、PDF 阅读器）AX 读不到选中文本
        return UserDefaults.standard.object(forKey: "clipboardFallback") as? Bool ?? true
    }

    /// axText 非 nil 时是核对模式：AX 已读到文字，用复制结果验证。
    /// 一致则恢复原剪贴板、用 AX 文字；不一致以复制结果为准（留在剪贴板）；
    /// 复制失败或被过滤则恢复原剪贴板、退回 AX 文字。
    private func clipboardFallback(at point: NSPoint, axText: String? = nil,
                                   source: String = "selection") {
        guard !clipboardFallbackInFlight else {
            if let axText { deliver(axText, at: point, source: source) }
            return
        }
        clipboardFallbackInFlight = true
        let pb = NSPasteboard.general
        let oldItems = pb.pasteboardItems?.compactMap { $0.string(forType: .string) }
        let oldChangeCount = pb.changeCount
        pb.clearContents()
        // 模拟 Cmd+C
        let src = CGEventSource(stateID: .hidSystemState)
        let keyDown = CGEvent(keyboardEventSource: src, virtualKey: 0x08, keyDown: true) // C
        keyDown?.flags = .maskCommand
        let keyUp = CGEvent(keyboardEventSource: src, virtualKey: 0x08, keyDown: false)
        keyUp?.flags = .maskCommand
        keyDown?.post(tap: .cghidEventTap)
        keyUp?.post(tap: .cghidEventTap)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            defer {
                self.clipboardFallbackInFlight = false
                self.onClipboardSettled?()
            }
            func restoreOldClipboard() {
                if let old = oldItems?.first {
                    pb.clearContents()
                    pb.setString(old, forType: .string)
                }
            }
            // 复制没拿到可用文字（没复制到、文件拷贝、像文件路径、像网址）：
            // 恢复旧剪贴板；核对模式退回 AX 文字，纯兜底模式直接放弃
            func giveUp() {
                restoreOldClipboard()
                if let axText { self.deliver(axText, at: point, source: source) }
            }
            guard pb.changeCount != oldChangeCount,
                  let s = pb.string(forType: .string),
                  !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                giveUp()
                return
            }
            // 文件拷贝不是文字：剪贴板里有文件 URL 说明刚才是复制了文件/点中了文件名
            if let types = pb.types, types.contains(.fileURL) {
                giveUp()
                return
            }
            // 像文件路径的字串也不翻译（如 /Users/xxx/xxx.png、xxx.dmg）
            if Self.isFilePathLike(s) {
                giveUp()
                return
            }
            // 像网址的字串也不翻译（如 https://...、www.xxx.com、xxx.com）
            if Self.isURLLike(s) {
                giveUp()
                return
            }
            if let axText {
                let copied = s.trimmingCharacters(in: .whitespacesAndNewlines)
                let ax = axText.trimmingCharacters(in: .whitespacesAndNewlines)
                if copied == ax {
                    // 核对一致：恢复原剪贴板，不打扰用户
                    restoreOldClipboard()
                    self.deliver(axText, at: point, source: source)
                } else {
                    // AX 读偏了：以复制结果为准，剪贴板留着真实选区
                    self.deliver(s, at: point, source: source)
                }
            } else {
                // 复制成功：剪贴板就留着新内容（用户刚按了复制，符合直觉），直接翻译
                self.deliver(s, at: point, source: source)
            }
        }
    }

    /// AX 文字以空格或标点开头，是选区位置偏一格的典型样子
    /// （如选中 CarPlay 读成「，CarPla」、选中 ASPICE 读成「 ASPIC」）
    private static func looksShifted(_ s: String) -> Bool {
        guard let first = s.first else { return false }
        return first.isWhitespace || first.isPunctuation
    }

    /// 像网址的字串：带协议头的完整网址、www. 开头、或裸域名（有点、有 TLD、中间无空格）
    /// 注意：含空格的是句子不是网址；单个无点的词（如 hello）也不是网址
    private static func isURLLike(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count <= 500, !t.contains(" "), !t.contains("\n") else { return false }
        let lower = t.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("ftp://") { return true }
        if lower.hasPrefix("www.") { return true }
        // 裸域名：补上协议头解析 host，要求有点且最后一节是 2 位以上字母（TLD）
        if let url = URL(string: "https://" + t), let host = url.host, host.contains(".") {
            let parts = host.split(separator: ".")
            if parts.count >= 2, let tld = parts.last, tld.count >= 2, tld.allSatisfy({ $0.isLetter }) {
                return true
            }
        }
        return false
    }

    /// 像文件路径/文件名的字串：绝对路径、家目录路径、或无空格的纯文件名（带扩展名）
    private static func isFilePathLike(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("/") || t.hasPrefix("~/") { return true }
        if !t.contains(" ") && !t.contains("\n") && t.count <= 120 {
            let ext = (t as NSString).pathExtension.lowercased()
            let fileExts: Set<String> = ["app", "dmg", "pkg", "zip", "rar", "7z", "tar", "gz",
                                          "png", "jpg", "jpeg", "gif", "webp", "svg", "ico", "bmp",
                                          "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx",
                                          "mp3", "mp4", "mov", "avi", "mkv", "wav", "flac",
                                          "txt", "md", "json", "xml", "csv", "log", "swift", "py",
                                          "js", "ts", "html", "css", "sh", "exe", "msi", "iso"]
            if fileExts.contains(ext) { return true }
        }
        return false
    }

    static func checkAccessibilityPermission() -> Bool {
        // AXIsProcessTrustedWithOptions 会弹系统授权框
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }
}

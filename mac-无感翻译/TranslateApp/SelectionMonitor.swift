import AppKit
import ApplicationServices

/// 监听划词：鼠标松开后 0.15s 读当前 App 的选中文本。
/// 优先走 Accessibility（不碰剪贴板），拿不到时再用 Cmd+C 兜底。
/// 防误触：只有拖拽选词（鼠标按下后移动过）才走 Cmd+C 兜底；单纯点一下（点文件名、点空白处）只读 AX，
/// 避免把文件名、文件路径或别处残留的选中文字当成划词翻译。
final class SelectionMonitor {
    var onSelectedText: ((String, NSPoint) -> Void)?
    private var mouseMonitor: Any?
    private var mouseDownMonitor: Any?
    private var mouseDownPoint: NSPoint = .zero
    private var lastText = ""
    private var lastTime: Date = .distantPast

    func start() {
        // 记下每次鼠标按下的位置，用来判断松开时是不是一次拖拽选词
        mouseDownMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            self?.mouseDownPoint = NSEvent.mouseLocation
        }
        // 全局鼠标松开监听（需要辅助功能权限，否则拿不到选中文本）
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            self?.handleMouseUp()
        }
        // 也监听本 App 内的松开，方便在设置窗口里测试
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.fetchSelectedText()
            }
            return event
        }
    }

    func stop() {
        if let m = mouseMonitor { NSEvent.removeMonitor(m) }
        if let m = mouseDownMonitor { NSEvent.removeMonitor(m) }
        mouseMonitor = nil
        mouseDownMonitor = nil
    }

    private func handleMouseUp() {
        guard TranslateSettings.shared.autoTranslateOnSelect else { return }
        // 防抖：300ms 内重复触发只算一次
        if Date().timeIntervalSince(lastTime) < 0.3 { return }
        lastTime = Date()
        // 拖拽选词：按下后移动超过 5pt 才算拖拽；单纯点一下不走 Cmd+C 兜底
        let up = NSEvent.mouseLocation
        let dx = up.x - mouseDownPoint.x
        let dy = up.y - mouseDownPoint.y
        let dragged = (dx * dx + dy * dy) >= 25
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.fetchSelectedText(allowClipboardFallback: dragged)
        }
    }

    /// 手动触发：翻译剪贴板 / 当前选中（快捷键用）
    func translateClipboardOrSelection() {
        fetchSelectedText(forceClipboardFallback: true)
    }

    private func fetchSelectedText(forceClipboardFallback: Bool = false, allowClipboardFallback: Bool = true) {
        let mouse = NSEvent.mouseLocation
        if let text = axSelectedText(), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            deliver(text, at: mouse)
            return
        }
        if forceClipboardFallback || (allowClipboardFallback && shouldUseClipboardFallback()) {
            clipboardFallback(at: mouse)
        }
    }

    private func deliver(_ text: String, at point: NSPoint) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 1, t.count <= 5000 else { return }
        // 选中的是一串网址（如 https://...、www.xxx.com、xxx.com）不翻译
        guard !Self.isURLLike(t) else { return }
        // 同一段文本重复选中不重复弹窗
        if t == lastText { return }
        lastText = t
        onSelectedText?(t, point)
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
                let start = full.index(full.startIndex, offsetBy: min(cfRange.location, full.count))
                let end = full.index(start, offsetBy: min(cfRange.length, full.count - cfRange.location))
                let s = String(full[start..<end])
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

    private func clipboardFallback(at point: NSPoint) {
        guard !clipboardFallbackInFlight else { return }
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
            defer { self?.clipboardFallbackInFlight = false }
            guard pb.changeCount != oldChangeCount,
                  let s = pb.string(forType: .string),
                  !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                // 没复制到新内容，把旧剪贴板恢复
                if let old = oldItems?.first {
                    pb.clearContents()
                    pb.setString(old, forType: .string)
                }
                return
            }
            // 文件拷贝不是文字：剪贴板里有文件 URL 说明刚才是复制了文件/点中了文件名，跳过并恢复
            if let types = pb.types, types.contains(.fileURL) {
                if let old = oldItems?.first {
                    pb.clearContents()
                    pb.setString(old, forType: .string)
                }
                return
            }
            // 像文件路径的字串也不翻译（如 /Users/xxx/xxx.png、xxx.dmg）
            if Self.isFilePathLike(s) {
                if let old = oldItems?.first {
                    pb.clearContents()
                    pb.setString(old, forType: .string)
                }
                return
            }
            // 像网址的字串也不翻译（如 https://...、www.xxx.com、xxx.com），恢复旧剪贴板
            if Self.isURLLike(s) {
                if let old = oldItems?.first {
                    pb.clearContents()
                    pb.setString(old, forType: .string)
                }
                return
            }
            // 复制成功：剪贴板就留着新内容（用户刚按了复制，符合直觉），直接翻译
            self?.deliver(s, at: point)
        }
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

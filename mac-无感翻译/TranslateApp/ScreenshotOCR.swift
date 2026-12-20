import AppKit
import CoreVideo
import ScreenCaptureKit
import Vision

/// 截图 OCR 选区遮罩：全屏半透明黑底，鼠标拖框选区，松开后截取该区域。
private final class ScreenshotSelectionView: NSView {
    var onSelection: ((NSRect) -> Void)?
    var onCancel: (() -> Void)?
    private var startPoint: NSPoint?
    private var currentPoint: NSPoint?

    override func mouseDown(with event: NSEvent) {
        startPoint = convert(event.locationInWindow, from: nil)
        currentPoint = startPoint
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        currentPoint = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let s = startPoint else { return }
        let e = convert(event.locationInWindow, from: nil)
        let rect = NSRect(x: min(s.x, e.x), y: min(s.y, e.y),
                          width: abs(e.x - s.x), height: abs(e.y - s.y))
        startPoint = nil
        currentPoint = nil
        needsDisplay = true
        // 框太小当作误点：必须真正取消并撤掉遮罩，
        // 旧实现直接 return 会让全屏遮罩残留挡住所有操作（P0-2026-001 同类风险）
        guard rect.width >= 10, rect.height >= 10 else { onCancel?(); return }
        onSelection?(rect)
    }

    override func rightMouseDown(with event: NSEvent) { onCancel?() }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.35).setFill()
        dirtyRect.fill()
        guard let s = startPoint, let c = currentPoint else { return }
        let rect = NSRect(x: min(s.x, c.x), y: min(s.y, c.y),
                          width: abs(c.x - s.x), height: abs(c.y - s.y))
        NSColor.clear.setFill()
        rect.fill(using: .clear)
        NSColor.controlAccentColor.setStroke()
        let path = NSBezierPath(rect: rect)
        path.lineWidth = 1.5
        path.stroke()
    }
}

/// 全屏遮罩窗：无边框、可成为 key 窗口以接收鼠标事件
private final class ScreenshotOverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// 截图 OCR：⌥S 框选识别后翻译出悬浮窗；⌥⇧S 静默识别，文字直接进剪贴板。
/// Vision VNRecognizeTextRequest 离线识别（中英文），在后台线程跑，识别完回主线程回调。
final class ScreenshotOCR {
    static let shared = ScreenshotOCR()

    /// 非静默模式：识别到文字后回调（文字，选区屏幕坐标），由 AppDelegate 翻译并弹窗
    var onTextRecognized: ((String, NSRect) -> Void)?
    /// 静默模式：识别到文字后回调（只进剪贴板，不弹窗）
    var onSilentText: ((String) -> Void)?
    /// 识别失败回调（非静默时在悬浮窗内提示）
    var onError: ((String) -> Void)?

    private var overlay: ScreenshotOverlayWindow?
    private var escMonitor: Any?
    private var escGlobalMonitor: Any?
    /// P0-2026-001：同一时间只允许一个截图会话，重复触发直接放弃，不叠加遮罩/监听器
    private var sessionGate = SingleFlightGate()
    private var sessionToken: Int?
    private var timeoutWorkItem: DispatchWorkItem?
    private var captureTask: Task<Void, Never>?
    /// 遮罩最长存活时间：超时自动取消清理，绝不无限期挡住用户操作
    private static let overlayTimeout: TimeInterval = 30

    func start(silent: Bool) {
        // 已有截图会话（遮罩中/识别中）时重复触发一律放弃，不创建第二个遮罩
        guard let token = sessionGate.acquire() else { return }
        sessionToken = token
        // 选在鼠标所在的屏幕
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let screen = screen else { endSession(token: token); return }

        let win = ScreenshotOverlayWindow(contentRect: screen.frame,
                                          styleMask: [.borderless],
                                          backing: .buffered, defer: false)
        win.level = .screenSaver
        win.isOpaque = false
        win.backgroundColor = .clear
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        win.isReleasedWhenClosed = false

        let view = ScreenshotSelectionView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.onSelection = { [weak self] rect in
            self?.finishSelection(rect, on: screen, silent: silent, token: token)
        }
        view.onCancel = { [weak self] in self?.cancel() }
        win.contentView = view
        overlay = win
        // 不用 ignoringOtherApps 强抢焦点：协作式激活即可，遮罩照常接收鼠标
        NSApp.activate()
        win.makeKeyAndOrderFront(nil)
        // 超时自动清理：用户离开/异常时遮罩最多挡 30 秒
        let deadline = SessionDeadline(
            startedAt: ProcessInfo.processInfo.systemUptime,
            timeout: Self.overlayTimeout)
        let item = DispatchWorkItem { [weak self] in
            guard let self, deadline.isExpired(now: ProcessInfo.processInfo.systemUptime) else { return }
            self.cancel()
        }
        timeoutWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.overlayTimeout, execute: item)
        // Esc 取消：只在遮罩存活期间监听，结束后立即移除，避免一直吞掉 Esc
        escMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Esc
                self?.cancel()
                return nil
            }
            return event
        }
        // 焦点被别的 App 拿走时本地监听收不到 Esc，全局监听兜底保证 Esc 永远能取消
        escGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { self?.cancel() }
        }
    }

    private func removeEscMonitor() {
        if let m = escMonitor { NSEvent.removeMonitor(m) }
        escMonitor = nil
        if let m = escGlobalMonitor { NSEvent.removeMonitor(m) }
        escGlobalMonitor = nil
    }

    /// 紧急/常规取消：释放遮罩、监听器、超时器、进行中的截图识别任务与会话锁。
    /// 任何状态下调用都安全（幂等），是恢复系统操作权的最后防线。
    func cancel() {
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        captureTask?.cancel()
        captureTask = nil
        removeEscMonitor()
        overlay?.orderOut(nil)
        overlay = nil
        if let token = sessionToken { sessionGate.release(token: token) }
        sessionGate.forceRelease()
        sessionToken = nil
    }

    /// 会话正常结束（识别完成/失败）时释放锁；过期 token 不影响新会话
    private func endSession(token: Int) {
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        captureTask = nil
        sessionGate.release(token: token)
        if sessionToken == token { sessionToken = nil }
    }

    private func finishSelection(_ rect: NSRect, on screen: NSScreen, silent: Bool, token: Int) {
        timeoutWorkItem?.cancel()
        removeEscMonitor()
        overlay?.orderOut(nil)
        overlay = nil
        // 截图+识别总超时 20s：超时释放会话锁并提示，旧结果回来会被 token 校验丢弃
        let ocrTimeout = DispatchWorkItem { [weak self] in
            guard let self, self.sessionGate.isCurrent(token: token) else { return }
            self.captureTask?.cancel()
            self.endSession(token: token)
            if !silent { self.onError?("识别超时，请重试") }
        }
        timeoutWorkItem = ocrTimeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: ocrTimeout)
        // 等遮罩完全消失再截图，避免把遮罩本身截进去
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self = self else { return }
            self.captureTask = Task { [weak self] in
                guard let self = self else { return }
                guard let image = await self.captureSelection(rect, on: screen) else {
                    await MainActor.run {
                        guard self.sessionGate.isCurrent(token: token) else { return }
                        self.endSession(token: token)
                        if !silent { self.onError?("截图失败，请重试") }
                    }
                    return
                }
                if Task.isCancelled { return }
                self.recognize(image: image) { [weak self] text in
                    guard let self = self else { return }
                    // 已被取消/新会话接管时，旧结果不得再弹窗或释放新会话的锁
                    guard self.sessionGate.isCurrent(token: token) else { return }
                    self.endSession(token: token)
                    guard let text = text, !text.isEmpty else {
                        if !silent { self.onError?("没有识别到文字，请换个区域再试") }
                        return
                    }
                    if silent {
                        self.onSilentText?(text)
                    } else {
                        // 选区换算成屏幕坐标（多显示器时窗口原点不在 0,0），供悬浮窗定位
                        let screenRect = NSRect(x: screen.frame.origin.x + rect.origin.x,
                                                y: screen.frame.origin.y + rect.origin.y,
                                                width: rect.width, height: rect.height)
                        self.onTextRecognized?(text, screenRect)
                    }
                }
            }
        }
    }

    /// ScreenCaptureKit 截图：找到选区所在的显示器，用 sourceRect 只截选区。
    /// sourceRect 用显示器局部坐标、左上原点；rect 是遮罩视图坐标（显示器局部、左下原点），y 需要翻转。
    /// 需要“屏幕录制”权限，未授权时 captureImage 抛错，这里返回 nil 走 onError 提示。
    private func captureSelection(_ rect: NSRect, on screen: NSScreen) async -> CGImage? {
        // NSScreen → CGDirectDisplayID（deviceDescription 里的 NSScreenNumber）
        guard let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        let displayID = CGDirectDisplayID(num.uint32Value)
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let display = content.displays.first(where: { $0.displayID == displayID }) else { return nil }
        let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
        let config = SCStreamConfiguration()
        config.sourceRect = CGRect(x: rect.minX,
                                   y: screen.frame.height - rect.maxY,
                                   width: rect.width, height: rect.height)
        let scale = screen.backingScaleFactor
        config.width = max(1, Int(rect.width * scale))
        config.height = max(1, Int(rect.height * scale))
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = false
        config.capturesAudio = false
        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    /// Vision 离线文字识别：后台线程跑请求，结果回主线程
    func recognize(image: CGImage, completion: @escaping (String?) -> Void) {
        let request = VNRecognizeTextRequest { req, error in
            if error != nil {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let observations = req.results as? [VNRecognizedTextObservation] ?? []
            let text = observations.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            DispatchQueue.main.async { completion(trimmed.isEmpty ? nil : trimmed) }
        }
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try handler.perform([request])
            } catch {
                DispatchQueue.main.async { completion(nil) }
            }
        }
    }
}

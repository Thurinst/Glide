import AppKit
import ApplicationServices
import Foundation

/// 应用内自动更新：查 GitHub 最新 Release → 下载 .dmg → 挂载 → 生成安装脚本 → 退出并由脚本完成替换。
/// 全程不需要用户手动下载 dmg、拖进应用程序、跑 xattr、重授权限（xattr 由安装脚本自动跑）。
/// 只做 Mac 版；公开仓库，无需鉴权。
/// 启动后 3 秒自动静默检查一次（设置 → 通用「启动时自动检查更新」，默认开）；安装前先核对 dmg 里
/// 新 App 的 Info.plist 版本号，读不到或对不上就中止并保留旧版。
/// API（api.github.com）限流 403 / 网络失败 / 解析失败时，改走网页备用通道（github.com/releases/latest，
/// 不占 API 额度）；备用通道也失败时明确提示限流原因并给手动下载的出口。
final class AppUpdater: NSObject {
    static let shared = AppUpdater()

    // MARK: 常量

    /// 仓库已改名 Thurinst/Wuglow：更新地址以新名为准；旧名 Thurinst/Glide 保留为兜底
    /// （GitHub 对改名仓库有重定向，旧版客户端靠重定向升级；新版主地址失败时也回退旧地址再试一次）。
    private let repoSlugs = ["Thurinst/Wuglow", "Thurinst/Glide"]
    /// 手动下载的发布页（限流提示里「打开发布页」按钮用）
    private let releasesPageURL = URL(string: "https://github.com/Thurinst/Wuglow/releases")!
    private let dmgPrefixes = ["Wuglow-mac-", "Glide-mac-"] // 改名过渡期双名兼容
    private let dmgSuffix = ".dmg"
    private let appName = "无感翻译.app"
    private let logPath = "/tmp/wuglow-update.log"
    /// 从 release 网页 HTML 里找 Wuglow-mac-x.y.z.dmg（旧名 Glide-mac- 兼容） 的正则（用 [.] 写字面点，避免反斜杠转义）；
    /// 第 1 组为完整文件名（下载时原样用，旧 release 的 Glide-mac- 包也能下），第 2 组为版本号
    private static let dmgNameRegex = try? NSRegularExpression(pattern: "((?:Wuglow|Glide)-mac-([0-9]+[.][0-9]+[.][0-9]+)[.]dmg)")

    // MARK: 状态

    private var checking = false
    private var downloadSession: URLSession?
    private var downloadTask: URLSessionDownloadTask?
    private var pendingVersion = ""
    private var progressPanel: NSPanel?
    private var progressBar: NSProgressIndicator?
    private var progressLabel: NSTextField?

    private override init() { super.init() }

    // MARK: 版本

    func currentVersion() -> String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    /// 版本号按段比较，如 2.1.3 > 2.1.2
    static func compareVersion(_ a: String, _ b: String) -> ComparisonResult {
        let pa = a.split(separator: ".").compactMap { Int($0) }
        let pb = b.split(separator: ".").compactMap { Int($0) }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x < y { return .orderedAscending }
            if x > y { return .orderedDescending }
        }
        return .orderedSame
    }

    /// 从 .dmg 文件名解析 Mac 版本号：Wuglow-mac-2.1.2.dmg → 2.1.2
    static func version(fromDMGName name: String) -> String? {
        guard name.hasSuffix(".dmg"), let prefix = ["Wuglow-mac-", "Glide-mac-"].first(where: { name.hasPrefix($0) }) else { return nil }
        let v = name.dropFirst(prefix.count).dropLast(".dmg".count)
        return v.isEmpty ? nil : String(v)
    }

    // MARK: 检查更新（入口：菜单栏 / 设置「关于」页调用；启动自动检查走 silent: true）

    /// 手动检查：任何结果都弹窗告知。启动自动检查传 silent: true：网络失败、解析失败、
    /// 无 Mac 包、已是最新时一律静默，只有发现新版时才弹确认框。
    /// API 返回 403（限流）/ 网络失败 / 解析失败时，改走网页备用通道；备用通道也失败时，
    /// 非静默才弹限流/网络提示（明确原因 + 打开发布页按钮）。
    func checkForUpdates(silent: Bool = false) {
        if downloadTask != nil {
            if !silent { showAlert(title: "正在下载更新", message: "新版本正在下载中，请稍候。") }
            return
        }
        guard !checking else { return }
        checking = true
        checkViaAPI(silent: silent, slugIndex: 0)
    }

    /// API 通道：先查新仓库 Thurinst/Wuglow，失败（网络/解析/非 403 异常）时回退旧仓库
    /// Thurinst/Glide（靠 GitHub 改名重定向）再试一次；403 限流两边同额度，直接走网页备用通道。
    private func checkViaAPI(silent: Bool, slugIndex: Int) {
        let slug = repoSlugs[slugIndex]
        let hasLegacyFallback = slugIndex + 1 < repoSlugs.count
        guard let url = URL(string: "https://api.github.com/repos/\(slug)/releases/latest") else {
            checkViaWebPage(silent: silent, rateLimited: false)
            return
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.setValue("Wuglow-Updater", forHTTPHeaderField: "User-Agent")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: req) { [weak self] data, resp, error in
            guard let self = self else { return }
            // 新仓库地址失败时先回退旧仓库地址（改名重定向兜底），旧地址也失败才走网页备用通道
            let fallbackOrWeb: () -> Void = {
                if hasLegacyFallback {
                    self.checkViaAPI(silent: silent, slugIndex: slugIndex + 1)
                } else {
                    self.checkViaWebPage(silent: silent, rateLimited: false)
                }
            }
            if error != nil {
                fallbackOrWeb()
                return
            }
            guard let http = resp as? HTTPURLResponse, let data = data else {
                fallbackOrWeb()
                return
            }
            guard http.statusCode == 200 else {
                if http.statusCode == 403 {
                    // GitHub API 限流（未登录每小时限 60 次，共享 IP 容易撞上限）：走网页备用通道
                    self.checkViaWebPage(silent: silent, rateLimited: true)
                } else if hasLegacyFallback {
                    self.checkViaAPI(silent: silent, slugIndex: slugIndex + 1)
                } else {
                    self.finishChecking()
                    if !silent { self.showAlert(title: "检查更新失败", message: "GitHub 返回异常（HTTP \(http.statusCode)），请稍后再试。") }
                }
                return
            }
            do {
                let release = try JSONDecoder().decode(ReleaseInfo.self, from: data)
                self.finishChecking()
                self.handleRelease(release, silent: silent)
            } catch {
                fallbackOrWeb()
            }
        }.resume()
    }

    /// 检查流程结束，允许下一次检查（主线程上把 checking 置回 false）
    private func finishChecking() {
        DispatchQueue.main.async { self.checking = false }
    }

    /// 网页备用通道：不走 api.github.com，不占 API 额度，分两步——
    /// 1) GET https://github.com/Thurinst/Wuglow/releases/latest（302 跳到最新 release 的 tag 页），从最终 URL 取 tag；
    /// 2) GET https://github.com/Thurinst/Wuglow/releases/expanded_assets/{tag}（GitHub 自己加载附件列表用的接口），
    /// 从返回的附件列表片段里正则找 Wuglow-mac-x.y.z.dmg（旧名 Glide-mac- 兼容） 取 Mac 版本号。
    /// 注意：release 页首屏 HTML 里不含附件文件名（附件列表是 AJAX 另取的），只对首屏做正则取不到版本号，
    /// 所以必须有第二步。两个都拿到且高于当前版本时弹确认框（无更新日志，只显示版本号）；
    /// 新仓库地址失败时回退旧仓库 Thurinst/Glide（改名重定向兜底）再试一次，都拿不到才按限流/网络失败提示。
    private func checkViaWebPage(silent: Bool, rateLimited: Bool, slugIndex: Int = 0) {
        let slug = repoSlugs[slugIndex]
        guard let webLatestURL = URL(string: "https://github.com/\(slug)/releases/latest") else {
            finishChecking()
            if !silent { showRateLimitAlert(rateLimited: rateLimited) }
            return
        }
        var req = URLRequest(url: webLatestURL)
        req.timeoutInterval = 15
        req.setValue("Wuglow-Updater", forHTTPHeaderField: "User-Agent")
        // dataTask 默认跟随重定向；最终 URL 从 resp.url 取
        URLSession.shared.dataTask(with: req) { [weak self] data, resp, error in
            guard let self = self else { return }
            guard error == nil,
                  let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let tag = resp?.url?.lastPathComponent, tag.hasPrefix("v") else {
                if slugIndex + 1 < self.repoSlugs.count {
                    self.checkViaWebPage(silent: silent, rateLimited: rateLimited, slugIndex: slugIndex + 1)
                } else {
                    self.finishChecking()
                    if !silent { self.showRateLimitAlert(rateLimited: rateLimited) }
                }
                return
            }
            // 第一步只要 tag（首屏 HTML 用不上）；第二步取附件列表片段拿版本号（沿用本次成功的仓库地址）
            self.fetchMacVersionFromExpandedAssets(tag: tag, slug: slug, silent: silent, rateLimited: rateLimited)
        }.resume()
    }

    /// 网页备用通道第二步：取 release 的附件列表片段，从里面正则找 Wuglow-mac-x.y.z.dmg（旧名 Glide-mac- 兼容）；
    /// 拿到版本号且高于当前版本时弹确认框，否则按限流/网络失败提示。
    private func fetchMacVersionFromExpandedAssets(tag: String, slug: String, silent: Bool, rateLimited: Bool) {
        guard let url = URL(string: "https://github.com/\(slug)/releases/expanded_assets/\(tag)") else {
            self.finishChecking()
            if !silent { self.showRateLimitAlert(rateLimited: rateLimited) }
            return
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.setValue("Wuglow-Updater", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { [weak self] data, resp, error in
            guard let self = self else { return }
            // 第二步失败时用 tag 本身的版本号兜底（tag 与 Mac 版本已统一），
            // 不让备用通道因附件列表取不到就整体失败
            let tagVersion = String(tag.dropFirst())
            var newVersion = tagVersion
            var dmgFileName = "Wuglow-mac-\(tagVersion).dmg"
            if error == nil, let http = resp as? HTTPURLResponse,
               http.statusCode == 200, let data = data {
                let html = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
                if let found = Self.macDMG(fromReleasePageHTML: html) {
                    newVersion = found.version
                    dmgFileName = found.fileName // 旧 release 可能是 Glide-mac- 旧名，原样下载
                }
            }
            guard !newVersion.isEmpty else {
                self.finishChecking()
                if !silent { self.showRateLimitAlert(rateLimited: rateLimited) }
                return
            }
            let current = self.currentVersion()
            if Self.compareVersion(newVersion, current) != .orderedDescending {
                self.finishChecking()
                if !silent { self.showAlert(title: "已是最新版本", message: "当前版本 \(current) 已是最新，无需更新。") }
                return
            }
            guard let downloadURL = URL(string: "https://github.com/\(slug)/releases/download/\(tag)/\(dmgFileName)") else {
                self.finishChecking()
                if !silent { self.showRateLimitAlert(rateLimited: rateLimited) }
                return
            }
            self.finishChecking()
            DispatchQueue.main.async {
                self.showUpdateConfirm(newVersion: newVersion, tagName: tag, changelog: nil, downloadURL: downloadURL)
            }
        }.resume()
    }

    /// 从附件列表片段 HTML 里找 Wuglow-mac-x.y.z.dmg（旧名 Glide-mac- 兼容），
    /// 返回完整文件名与 Mac 版本号；找不到返回 nil
    private static func macDMG(fromReleasePageHTML html: String) -> (fileName: String, version: String)? {
        guard let regex = dmgNameRegex,
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              match.numberOfRanges > 2,
              let nameRange = Range(match.range(at: 1), in: html),
              let vRange = Range(match.range(at: 2), in: html) else { return nil }
        let version = String(html[vRange])
        return version.isEmpty ? nil : (String(html[nameRange]), version)
    }

    /// 限流 / 备用通道失败提示：明确说明原因，并给「打开发布页」手动下载的出口
    private func showRateLimitAlert(rateLimited: Bool) {
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.messageText = "检查更新失败"
            if rateLimited {
                alert.informativeText = "GitHub 接口限流了：未登录时每小时限 60 次，家里共享 IP 容易撞上限。\n\n请过一会儿再试，或直接从 GitHub 发布页手动下载新版本。"
            } else {
                alert.informativeText = "检查更新失败，可能是网络问题，也可能是 GitHub 接口访问受限。\n\n请检查网络后过一会儿再试，或直接从 GitHub 发布页手动下载新版本。"
            }
            alert.addButton(withTitle: "打开发布页")
            alert.addButton(withTitle: "知道了")
            let resp = alert.runModal()
            if resp == .alertFirstButtonReturn {
                NSWorkspace.shared.open(self.releasesPageURL)
            }
        }
    }

    private func handleRelease(_ release: ReleaseInfo, silent: Bool) {
        DispatchQueue.main.async {
            guard let asset = release.assets.first(where: { asset in self.dmgPrefixes.contains(where: { asset.name.hasPrefix($0) }) && asset.name.hasSuffix(self.dmgSuffix) }),
                  let newVersion = Self.version(fromDMGName: asset.name) else {
                if !silent { self.showAlert(title: "检查更新失败", message: "最新 Release 里没有找到 Mac 安装包。") }
                return
            }
            let current = self.currentVersion()
            if Self.compareVersion(newVersion, current) != .orderedDescending {
                if !silent { self.showAlert(title: "已是最新版本", message: "当前版本 \(current) 已是最新，无需更新。") }
                return
            }
            self.showUpdateConfirm(newVersion: newVersion, tagName: release.tagName, changelog: release.body, downloadURL: asset.browserDownloadURL)
        }
    }

    /// 发现新版时的确认框（API 通道与网页备用通道共用；调用方保证在主线程）。
    /// changelog 为 nil 时只显示版本号（网页 HTML 里没有 Release body，不硬凑）。
    private func showUpdateConfirm(newVersion: String, tagName: String, changelog: String?, downloadURL: URL) {
        var info = "当前版本 \(currentVersion())，最新版本 \(newVersion)（\(tagName)）。"
        if let changelog = changelog?.trimmingCharacters(in: .whitespacesAndNewlines), !changelog.isEmpty {
            let shown = changelog.count > 600 ? String(changelog.prefix(600)) + "…" : changelog
            info += "\n\n更新内容：\n\(shown)"
        }
        info += "\n\n点「更新」自动下载并安装，安装完成后自动重启。"
        let alert = NSAlert()
        alert.messageText = "发现新版本 \(newVersion)"
        alert.informativeText = info
        alert.addButton(withTitle: "更新")
        alert.addButton(withTitle: "取消")
        let resp = alert.runModal()
        if resp == .alertFirstButtonReturn {
            self.startDownload(url: downloadURL, version: newVersion)
        }
    }

    // MARK: 下载

    private func startDownload(url: URL, version: String) {
        pendingVersion = version
        showProgressPanel(version: version)
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 600
        let session = URLSession(configuration: config, delegate: self, delegateQueue: .main)
        downloadSession = session
        downloadTask = session.downloadTask(with: url)
        downloadTask?.resume()
    }

    private func formatBytes(_ bytes: Int64) -> String {
        if bytes >= 1024 * 1024 {
            return String(format: "%.1f MB", Double(bytes) / 1024.0 / 1024.0)
        } else if bytes >= 1024 {
            return String(format: "%.0f KB", Double(bytes) / 1024.0)
        } else {
            return "\(bytes) B"
        }
    }

    // MARK: 进度面板

    private func showProgressPanel(version: String) {
        closeProgressPanel()
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 120),
                            styleMask: [.titled, .closable],
                            backing: .buffered, defer: false)
        panel.title = "正在更新无感翻译"
        panel.center()
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.isReleasedWhenClosed = false

        let label = DesignSystem.truncatingLabel(
            "正在下载新版本 \(version)… 0%", font: .systemFont(ofSize: 13))
        let bar = NSProgressIndicator()
        bar.isIndeterminate = false
        bar.minValue = 0
        bar.maxValue = 100
        bar.doubleValue = 0
        bar.translatesAutoresizingMaskIntoConstraints = false
        let stack = NSStackView(views: [label, bar])
        stack.orientation = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView?.addSubview(stack)
        if let content = panel.contentView {
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
                stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
                stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
                stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
                label.widthAnchor.constraint(equalTo: stack.widthAnchor),
                bar.widthAnchor.constraint(equalTo: stack.widthAnchor),
            ])
        }
        progressPanel = panel
        progressBar = bar
        progressLabel = label
        panel.orderFrontRegardless()
        NSApp.activate() // 协作式激活，不强抢焦点（P0-2026-001）
    }

    private func closeProgressPanel() {
        progressPanel?.orderOut(nil)
        progressPanel = nil
        progressBar = nil
        progressLabel = nil
    }

    // MARK: 挂载与安装

    /// 用 hdiutil 挂载 .dmg，返回挂载点；失败抛错
    private func mountDMG(at dmgURL: URL) throws -> URL {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = ["attach", dmgURL.path, "-nobrowse", "-readonly", "-plist"]
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            let errMsg = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw UpdaterError.mountFailed(errMsg.isEmpty ? "hdiutil 退出码 \(process.terminationStatus)" : errMsg)
        }
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let entities = plist["system-entities"] as? [[String: Any]] else {
            throw UpdaterError.mountFailed("无法解析挂载信息")
        }
        for entity in entities {
            if let mountPoint = entity["mount-point"] as? String, !mountPoint.isEmpty {
                return URL(fileURLWithPath: mountPoint)
            }
        }
        throw UpdaterError.mountFailed("未找到挂载点")
    }

    private func detachDMG(at mountPoint: URL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = ["detach", mountPoint.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
    }

    /// 下载完成后在后台线程做挂载与安装（hdiutil 会短暂阻塞，不占主线程）
    private func install(dmgURL: URL, version: String) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let mountPoint: URL
            do {
                mountPoint = try self.mountDMG(at: dmgURL)
            } catch {
                self.showAlert(title: "更新失败", message: "挂载安装包失败：\(error.localizedDescription)")
                return
            }
            let newApp = mountPoint.appendingPathComponent(self.appName)
            guard FileManager.default.fileExists(atPath: newApp.path) else {
                self.detachDMG(at: mountPoint)
                self.showAlert(title: "更新失败", message: "安装包里没有找到新版 App，请稍后再试。")
                return
            }
            // 安装前校验：dmg 里新 App 的 Info.plist 版本号必须与期望版本一致、且确实高于当前版本；
            // 读不到或对不上就中止，不写安装脚本、不删旧版
            guard let installedVersion = Bundle(url: newApp)?.infoDictionary?["CFBundleShortVersionString"] as? String else {
                self.detachDMG(at: mountPoint)
                self.showAlert(title: "更新失败", message: "无法读取安装包里新版 App 的版本号，已保留旧版，请稍后再试。")
                return
            }
            guard installedVersion == version else {
                self.detachDMG(at: mountPoint)
                self.showAlert(title: "更新失败", message: "安装包里的版本号（\(installedVersion)）与期望的版本（\(version)）不一致，已保留旧版，请稍后再试。")
                return
            }
            guard Self.compareVersion(installedVersion, self.currentVersion()) == .orderedDescending else {
                self.detachDMG(at: mountPoint)
                self.showAlert(title: "更新失败", message: "安装包里的版本号（\(installedVersion)）不高于当前版本（\(self.currentVersion())），已保留旧版。")
                return
            }
            let scriptURL: URL
            do {
                scriptURL = try self.writeInstallScript(mountPoint: mountPoint, dmgURL: dmgURL)
            } catch {
                self.detachDMG(at: mountPoint)
                self.showAlert(title: "更新失败", message: "生成安装脚本失败：\(error.localizedDescription)")
                return
            }
            self.launchInstallScript(scriptURL)
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    /// 生成安装脚本：等旧 App 退出 → 先把新 App 拷到临时位置并校验 → 校验通过才删旧的并换上新的
    /// → 去隔离 → 卸载 dmg → 启动新 App。顺序不能错：新 App 没就绪绝不删旧的。
    private func writeInstallScript(mountPoint: URL, dmgURL: URL) throws -> URL {
        let pid = ProcessInfo.processInfo.processIdentifier
        let script = """
        #!/bin/bash
        # 无感翻译自动更新安装脚本（由 App 自动生成）
        exec >>\(logPath) 2>&1
        echo "=== 更新开始 $(date) ==="
        APP_PID=\(pid)
        MOUNT_POINT="\(mountPoint.path)"
        DMG_PATH="\(dmgURL.path)"
        for i in $(seq 1 100); do
          if ! kill -0 "$APP_PID" 2>/dev/null; then break; fi
          sleep 0.1
        done
        sleep 0.5
        if kill -0 "$APP_PID" 2>/dev/null; then
          kill "$APP_PID" 2>/dev/null
          sleep 1
        fi
        if [ ! -d "$MOUNT_POINT/无感翻译.app" ]; then
          echo "挂载点里没有新 App，取消更新"
          hdiutil detach "$MOUNT_POINT" >/dev/null 2>&1
          exit 1
        fi
        rm -rf "/Applications/无感翻译.new.app"
        cp -R "$MOUNT_POINT/无感翻译.app" "/Applications/无感翻译.new.app"
        if [ ! -x "/Applications/无感翻译.new.app/Contents/MacOS/无感翻译" ]; then
          echo "新 App 校验失败，保留旧版"
          rm -rf "/Applications/无感翻译.new.app"
          hdiutil detach "$MOUNT_POINT" >/dev/null 2>&1
          exit 1
        fi
        xattr -cr "/Applications/无感翻译.new.app"
        rm -rf "/Applications/无感翻译.app"
        mv "/Applications/无感翻译.new.app" "/Applications/无感翻译.app"
        hdiutil detach "$MOUNT_POINT" >/dev/null 2>&1
        rm -f "$DMG_PATH"
        open "/Applications/无感翻译.app"
        echo "=== 更新完成 ==="
        """
        let scriptURL = FileManager.default.temporaryDirectory.appendingPathComponent("glide-update-\(pid).sh")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
        return scriptURL
    }

    /// 用 nohup 以 detached 方式启动安装脚本，App 退出后脚本继续跑
    private func launchInstallScript(_ scriptURL: URL) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/nohup")
        task.arguments = ["/bin/bash", scriptURL.path]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        do {
            try task.run()
        } catch {
            showAlert(title: "更新失败", message: "启动安装脚本失败：\(error.localizedDescription)")
        }
    }

    // MARK: 更新后权限检查

    /// 更新后启动时检查权限：只在权限确实缺失、且本版本还没提示过时弹一次友好提示。
    /// 已有权限时不打扰；首次启动走原有的系统授权提示，这里不重复弹。
    func checkPermissionAfterUpdateIfNeeded() {
        guard UserDefaults.standard.bool(forKey: "permissionPrompted") else { return }
        guard !AXIsProcessTrusted() else { return }
        let version = currentVersion()
        let key = "updatePermissionPrompted_\(version)"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.messageText = "需要重新授权才能划词翻译"
            alert.informativeText = "更新后 macOS 可能收回了跨 App 读选区的权限。请到「系统设置 → 隐私与安全性 → 系统与应用保护覆盖」，点 + 添加「无感翻译」，选择「覆盖系统保护」，设为「始终允许」，然后重启 App。"
            alert.addButton(withTitle: "知道了")
            alert.addButton(withTitle: "打开系统设置")
            let resp = alert.runModal()
            if resp == .alertSecondButtonReturn {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }

    // MARK: 通用提示（任意线程可调，内部切回主线程）

    private func showAlert(title: String, message: String) {
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.messageText = title
            alert.informativeText = message
            alert.addButton(withTitle: "知道了")
            alert.runModal()
        }
    }
}

// MARK: - GitHub Release 解析

private struct ReleaseInfo: Decodable {
    let tagName: String
    let body: String?
    let assets: [ReleaseAsset]
    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case body
        case assets
    }
}

private struct ReleaseAsset: Decodable {
    let name: String
    let browserDownloadURL: URL
    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
    }
}

private enum UpdaterError: LocalizedError {
    case mountFailed(String)
    var errorDescription: String? {
        switch self {
        case .mountFailed(let msg): return "挂载失败：\(msg)"
        }
    }
}

// MARK: - URLSessionDownloadDelegate

extension AppUpdater: URLSessionDownloadDelegate {
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let fraction = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        progressBar?.doubleValue = fraction * 100
        progressLabel?.stringValue = "正在下载新版本 \(pendingVersion)… \(Int(fraction * 100))%（\(formatBytes(totalBytesWritten)) / \(formatBytes(totalBytesExpectedToWrite))）"
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("Wuglow-mac-\(pendingVersion).dmg")
        try? FileManager.default.removeItem(at: tmp)
        do {
            try FileManager.default.moveItem(at: location, to: tmp)
        } catch {
            closeProgressPanel()
            self.downloadTask = nil
            showAlert(title: "更新失败", message: "保存下载文件失败：\(error.localizedDescription)")
            return
        }
        closeProgressPanel()
        self.downloadTask = nil
        install(dmgURL: tmp, version: pendingVersion)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error {
            closeProgressPanel()
            downloadTask = nil
            showAlert(title: "下载失败", message: "下载新版本失败：\(error.localizedDescription)，请检查网络后重试。")
        }
        downloadSession?.invalidateAndCancel()
        downloadSession = nil
    }
}

import Foundation

/// 数据层门面：业务层与 UI 只经此访问 Repository 与事件采集，
/// 禁止 UI 直接访问数据库。初始化异步进行，失败不影响划词翻译主流程
/// （降级为无数据层运行并记录 lastError）。

final class DataLayer {
    static let shared = DataLayer()

    private(set) var database: Database?
    private(set) var meta: MetaRepository?
    private(set) var lexicon: LexiconRepository?
    private(set) var memory: MemoryRepository?
    private(set) var history: HistoryRepository?
    private(set) var cache: CacheRepository?
    private(set) var events: EventCollector?
    private(set) var statistics: StatisticsService?
    private(set) var memoryService: MemoryService?
    private(set) var memoryQuery: MemoryQueryService?
    private(set) var memoryMarkdown: MemoryMarkdownExporter?
    /// 数据目录（memory.db 与 .md 记忆层所在目录），bootstrap 时记录。
    private(set) var dataDirectory: String?
    private(set) var lastError: String?
    private(set) var isReady = false
    /// 敏感 App 排除名单主线程快照：nil = 尚未加载（剪贴板前置门 fail-closed）。
    private(set) var excludedAppsSnapshot: Set<String>?
    /// 领域名缓存（主线程读，供纠错对话框下拉；bootstrap 后填充）
    private(set) var domainNames: [String] = MemoryRepository.domainSeeds.map { $0.name }
    private(set) var currentDomainName: String = "通用"

    /// 数据目录：~/Library/Application Support/无感翻译/TranslationMemory/
    static func defaultDirectory() -> String {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first?.path
            ?? (NSHomeDirectory() + "/Library/Application Support")
        return base + "/无感翻译/TranslationMemory"
    }

    static func legacyHistoryPath() -> String {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first?.path
            ?? (NSHomeDirectory() + "/Library/Application Support")
        return base + "/无感翻译/history.json"
    }

    /// 异步启动：开库 -> 迁移（迁移前自动备份）-> 完整性检查 -> 导入旧历史。
    /// 任一步失败：记录 lastError、保持未就绪，主流程照常运行。
    func start(directory: String = DataLayer.defaultDirectory(),
               legacyHistory: String = DataLayer.legacyHistoryPath()) {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            do {
                try self.bootstrap(directory: directory, legacyHistory: legacyHistory)
            } catch {
                self.lastError = "\(error)"
            }
        }
    }

    /// 同步启动（测试用）。
    func bootstrap(directory: String, legacyHistory: String) throws {
        let db = Database(path: directory + "/memory.db")
        try db.open()
        do {
            _ = try db.migrate(to: Schema.currentVersion, migrations: Schema.migrations)
            try db.integrityCheck()
        } catch {
            // 迁移失败：尝试从最近备份恢复一次；仍失败则抛错降级，不丢旧文件
            if let backup = Self.latestBackup(in: directory) {
                try db.restore(from: backup)
                _ = try db.migrate(to: Schema.currentVersion, migrations: Schema.migrations)
            } else {
                throw error
            }
        }
        let meta = MetaRepository(db)
        let history = HistoryRepository(db, meta: meta)
        _ = try? history.importLegacyJSON(at: legacyHistory)
        database = db
        self.meta = meta
        lexicon = LexiconRepository(db)
        memory = MemoryRepository(db, meta: meta)
        self.history = history
        cache = CacheRepository(db, meta: meta)
        events = EventCollector(db)
        let stats = StatisticsService(db)
        let memService = MemoryService(db, meta: meta)
        stats.settings = memService.settings
        stats.onTermEvent = { [weak memService] termID in
            try memService?.recomputeTerm(termID)
        }
        statistics = stats
        memoryService = memService
        memService.settings.onExcludedAppsChanged = { [weak self] apps in
            DispatchQueue.main.async { self?.excludedAppsSnapshot = apps }
        }
        let initialExcluded = memService.settings.excludedApps
        DispatchQueue.main.async { [weak self] in
            self?.excludedAppsSnapshot = initialExcluded
        }
        memoryQuery = MemoryQueryService(db, settings: memService.settings)
        memoryMarkdown = MemoryMarkdownExporter(
            db, query: memoryQuery!, settings: memService.settings)
        dataDirectory = directory
        // 迁移后由 L0 重建 L1（旧事件 term_id 已回填）；失败不阻塞翻译
        try? memService.recomputeAllTerms()
        // 记忆可教：领域种子幂等播种 + 由行为生成待确认候选（限频，未确认不生效）
        try? memory?.seedDomains()
        try? memory?.generateCandidates()
        let names = memory?.domains().map { $0.name } ?? []
        let current = memory?.currentDomain ?? "通用"
        DispatchQueue.main.async { [weak self] in
            if !names.isEmpty { self?.domainNames = names }
            self?.currentDomainName = current
        }
        isReady = true
    }

    static func latestBackup(in directory: String) -> String? {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
        return files.filter { $0.hasPrefix("memory-backup-") && $0.hasSuffix(".db") }
            .sorted().last.map { directory + "/" + $0 }
    }

    /// 生成 .md 记忆层（MEMORY.md/STYLE.md/PROFILE.md）到数据目录，返回路径。
    /// 调用方须在后台队列执行；未就绪返回 nil。
    func exportMemoryMarkdown() -> [String]? {
        guard isReady, let exporter = memoryMarkdown,
              let directory = dataDirectory else { return nil }
        return try? exporter.write(to: directory)
    }

    /// 翻译成功后统一记录（Phase 3）。未就绪静默跳过，绝不阻塞主流程。
    func recordTranslationSuccess(text: String, sourceLang: String,
                                  targetLang: String, entry: String,
                                  translationText: String = "",
                                  engine: String = "",
                                  sourceApp: String = "", trigger: String = "manual") {
        guard isReady else { return }
        statistics?.recordTranslationSuccess(
            text: text, sourceLang: sourceLang, targetLang: targetLang,
            entry: entry, translationText: translationText, engine: engine,
            sourceApp: sourceApp, trigger: trigger)
    }

    /// 朗读喇叭点击记录（2026-12-21 口径：点一次记一次，原文/译文独立）。
    func recordPlaybackClick(text: String, kind: PlaybackKind,
                             trigger: String, entry: String,
                             sourceApp: String = "", lang: String = "") {
        guard isReady else { return }
        statistics?.recordPlaybackSuccess(
            text: text, kind: kind, trigger: trigger, entry: entry,
            sourceApp: sourceApp, lang: lang)
    }

    /// 播放完成信号（学习信号，不替代点击计数）。
    func recordPlaybackCompleted(text: String, kind: PlaybackKind,
                                 entry: String, durationMs: Int64,
                                 lang: String = "") {
        guard isReady else { return }
        statistics?.recordPlaybackCompleted(
            text: text, kind: kind, entry: entry,
            durationMs: durationMs, lang: lang)
    }
}

extension DataLayer {
    /// 翻译前记忆检索（总步骤 3）：检索开关关/未就绪返回空上下文，
    /// 翻译照常无记忆进行。本地查询，不发网络。
    func memoryContext(for text: String) -> MemoryContext {
        guard isReady, memoryService?.settings.retrievalEnabled == true,
              let memory else {
            return MemoryContext(hints: [], domain: "", exactTranslation: nil)
        }
        return memory.memoryContext(for: text)
    }

    /// 翻译缓存（八要素隔离，键含 glossary_version + memory_version：
    /// 教新词/纠错/删记忆后旧缓存自动失效）。采集关时不写缓存；
    /// 检索关时不读不写（关记忆=恢复通用译法）。
    func cachedTranslation(original: String, source: String, target: String,
                           domain: String, engine: String,
                           provider: String) -> String? {
        guard isReady, memoryService?.settings.retrievalEnabled == true,
              let cache else { return nil }
        return cache.get(CacheKeyParts(original: original, sourceLang: source,
                                       targetLang: target, context: "",
                                       domain: domain, mode: engine,
                                       providerConfig: provider))
    }

    func storeCachedTranslation(_ result: String, original: String,
                                source: String, target: String,
                                domain: String, engine: String,
                                provider: String) {
        guard isReady, memoryService?.settings.retrievalEnabled == true,
              memoryService?.settings.collectEnabled == true,
              original.count <= 500, let cache else { return }
        cache.put(CacheKeyParts(original: original, sourceLang: source,
                                targetLang: target, context: "",
                                domain: domain, mode: engine,
                                providerConfig: provider), result: result)
    }

    /// 一键纠错（后台执行，完成后主线程回调成功与否）。
    func teachCorrection(original: String, wrong: String, correct: String,
                         domain: String, completion: @escaping (Bool) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let ok = (try? self?.memory?.teachCorrection(
                original: original, wrong: wrong, correct: correct,
                domain: domain)) ?? false
            if ok { self?.memory?.currentDomain = domain }
            DispatchQueue.main.async {
                if ok { self?.currentDomainName = domain }
                completion(ok)
            }
        }
    }
}

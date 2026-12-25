import Foundation

extension Notification.Name {
    /// 历史记录变化（新增 / 收藏 / 删除 / 清空）时发出，主窗口监听后实时刷新列表
    static let historyStoreDidChange = Notification.Name("HistoryStoreDidChange")
}

/// 一条翻译记录
struct HistoryRecord: Codable, Identifiable {
    var id: UUID
    var source: String
    var translation: String
    var engine: String
    var date: Date
    var favorite: Bool
    var sourceLang: String
    var targetLang: String
    var count: Int = 1 // 重复翻译只留一条，记次数

    init(source: String, translation: String, engine: String, sourceLang: String = "", targetLang: String = "") {
        self.id = UUID()
        self.source = source
        self.translation = translation
        self.engine = engine
        self.date = Date()
        self.favorite = false
        self.sourceLang = sourceLang
        self.targetLang = targetLang
    }

    enum CodingKeys: String, CodingKey {
        case id, source, translation, engine, date, favorite, sourceLang, targetLang, count
    }

    /// 旧 history.json 里没有 sourceLang / targetLang 字段时，解码不崩，默认为 ""
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        source = try c.decode(String.self, forKey: .source)
        translation = try c.decode(String.self, forKey: .translation)
        engine = try c.decode(String.self, forKey: .engine)
        date = try c.decode(Date.self, forKey: .date)
        favorite = try c.decode(Bool.self, forKey: .favorite)
        sourceLang = try c.decodeIfPresent(String.self, forKey: .sourceLang) ?? ""
        targetLang = try c.decodeIfPresent(String.self, forKey: .targetLang) ?? ""
        count = try c.decodeIfPresent(Int.self, forKey: .count) ?? 1
    }

    /// 显示用，如 "en → zh"；旧记录语言缺失时返回 ""
    var languageLabel: String {
        guard !sourceLang.isEmpty, !targetLang.isEmpty else { return "" }
        return "\(sourceLang) → \(targetLang)"
    }
}

/// 历史记录 + 生词本（收藏）：存 ~/Library/Application Support/无感翻译/history.json，上限 500 条
final class HistoryStore {
    static let shared = HistoryStore()
    static let maxRecords = 500

    /// 历史记录变化通知名（供主窗口监听）
    static let didChangeNotification: Notification.Name = .historyStoreDidChange

    private let fileURL: URL
    private(set) var records: [HistoryRecord] = []

    private init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("无感翻译", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("history.json")
        load()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([HistoryRecord].self, from: data) else { return }
        records = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    /// 记录变化后发通知，主窗口收到即实时刷新列表
    private func postChange() {
        NotificationCenter.default.post(name: HistoryStore.didChangeNotification, object: nil)
    }

    /// 新记录插到最前面；相同原文去重（删旧的再插）
    func add(source: String, translation: String, engine: String, sourceLang: String = "", targetLang: String = "") {
        var trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        // 脏前缀：OCR/剪贴板常带 "1.add" 这类序号粘连，去掉数字+点粘连前缀
        if let r = trimmed.range(of: #"^\d+\.(?=[A-Za-z])"#, options: .regularExpression) {
            trimmed = String(trimmed[r.upperBound...])
        }
        guard !trimmed.isEmpty, !translation.isEmpty else { return }
        let old = records.first { $0.source == trimmed }
        records.removeAll { $0.source == trimmed }
        var rec = HistoryRecord(source: trimmed, translation: translation, engine: engine, sourceLang: sourceLang, targetLang: targetLang)
        rec.count = (old?.count ?? 0) + 1
        rec.favorite = old?.favorite ?? false
        records.insert(rec, at: 0)
        if records.count > HistoryStore.maxRecords {
            records = Array(records.prefix(HistoryStore.maxRecords))
        }
        save()
        postChange()
    }

    func toggleFavorite(id: UUID) {
        guard let i = records.firstIndex(where: { $0.id == id }) else { return }
        records[i].favorite.toggle()
        save()
        postChange()
    }

    func delete(id: UUID) {
        records.removeAll { $0.id == id }
        save()
        postChange()
    }

    func clear() {
        records.removeAll()
        save()
        postChange()
    }

    /// 清空历史但保留收藏的生词（生词本不受影响）
    func clearKeepingFavorites() {
        records.removeAll { !$0.favorite }
        save()
        postChange()
    }

    func favorites() -> [HistoryRecord] {
        records.filter { $0.favorite }
    }

    func search(_ query: String) -> [HistoryRecord] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return records }
        return records.filter {
            $0.source.localizedCaseInsensitiveContains(q) ||
            $0.translation.localizedCaseInsensitiveContains(q)
        }
    }

    // MARK: 导出

    private func csvEscape(_ s: String) -> String {
        if s.contains(",") || s.contains("\"") || s.contains("\n") {
            return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return s
    }

    func exportCSV() -> String {
        var lines = ["原文,译文,源语言,目标语言,引擎,时间,收藏"]
        let fmt = ISO8601DateFormatter()
        for r in records {
            lines.append([
                csvEscape(r.source),
                csvEscape(r.translation),
                csvEscape(r.sourceLang),
                csvEscape(r.targetLang),
                csvEscape(r.engine),
                fmt.string(from: r.date),
                r.favorite ? "是" : "否",
            ].joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Anki 导入格式：制表符分隔，制表符/换行先替换为空格
    func exportAnki() -> String {
        var lines: [String] = []
        for r in records {
            let src = r.source.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ")
            let dst = r.translation.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ")
            lines.append(src + "\t" + dst)
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

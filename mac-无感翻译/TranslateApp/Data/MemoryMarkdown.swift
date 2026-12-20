import Foundation

/// .md 记忆层（仿 Muse 的 MEMORY.md / SOUL.md / USER.md 结构）：
/// 数据库是唯一底账（L0 事件 + L1 聚合），三份 Markdown 是派生摘要，
/// 人能看、能改着读、能给其他 Agent 当上下文；改 .md 不回写数据库。
/// - MEMORY.md：词条经历（高发/难记/到期/收藏/最近），对应 Muse 的 MEMORY.md
/// - STYLE.md：翻译品味（术语偏好/纠错/显式偏好），对应 SOUL.md
/// - PROFILE.md：领域与使用画像（窗口+置信度），对应 USER.md
/// 内容全部来自现有 L1/画像查询与术语/纠错/偏好表，不编造；
/// 无数据写空状态说明；推断一律标注弱信号，不判定用户能力。
/// 检索开关关闭时只生成说明文件，不导出任何词条（尊重隐私开关）。

struct MemoryMarkdownFiles {
    var memory: String
    var style: String
    var profile: String
    /// 文件名 -> 内容（写入顺序固定）
    var named: [(name: String, content: String)] {
        [("MEMORY.md", memory), ("STYLE.md", style), ("PROFILE.md", profile)]
    }
}

final class MemoryMarkdownExporter {
    private let db: Database
    private let query: MemoryQueryService
    private let settings: MemorySettings

    init(_ db: Database, query: MemoryQueryService, settings: MemorySettings) {
        self.db = db
        self.query = query
        self.settings = settings
    }

    // MARK: 生成

    func render(now: Date = Date()) -> MemoryMarkdownFiles {
        let stamp = Self.dateString(now)
        guard settings.retrievalEnabled else {
            let note = """
            # 无感翻译记忆

            > 生成于 \(stamp)。记忆检索已关闭，本文件不导出任何词条数据。
            > 在记忆面板打开「允许检索记忆」后重新导出即可。

            """
            return MemoryMarkdownFiles(memory: note, style: note, profile: note)
        }
        return MemoryMarkdownFiles(
            memory: renderMemory(now: now, stamp: stamp),
            style: renderStyle(stamp: stamp),
            profile: renderProfile(now: now, stamp: stamp))
    }

    /// 写入数据目录（与 memory.db 同目录），原子写，返回三文件路径。
    @discardableResult
    func write(to directory: String, now: Date = Date()) throws -> [String] {
        try FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true)
        var paths: [String] = []
        for file in render(now: now).named {
            let path = directory + "/" + file.name
            try file.content.write(toFile: path, atomically: true,
                                   encoding: .utf8)
            paths.append(path)
        }
        return paths
    }

    // MARK: MEMORY.md（词条经历）

    private func renderMemory(now: Date, stamp: String) -> String {
        let profile = query.profile(windowDays: 30, now: now)
        let high = query.highFrequencyTerms(windowDays: 7, minContexts: 1,
                                            limit: 20, now: now)
        let hard = query.hardTerms(windowDays: 30, limit: 20, now: now)
        let due = query.dueReviews(limit: 20, now: now)
        var favQuery = MemorySearchQuery()
        favQuery.status = "favorite"; favQuery.limit = 20
        let favorites = query.search(favQuery, now: now)
        var allQuery = MemorySearchQuery()
        allQuery.limit = 200
        let recent = query.search(allQuery, now: now)
            .sorted { ($0.lastSeenAt ?? .distantPast)
                > ($1.lastSeenAt ?? .distantPast) }
            .prefix(20)

        var md = """
        # MEMORY.md — 翻译记忆

        > 无感翻译自动生成于 \(stamp)。数据库为唯一底账，本文件为派生摘要，
        > 手工修改不会回写。标签与分数为弱信号候选，不代表能力判定。

        ## 概览（近 30 天）

        - 事件 \(profile.eventCount) 条，翻译 \(profile.translateCount) 次
        - 词条 \(profile.termCount) 个，难记候选 \(profile.hardCandidateCount) 个，到期复习 \(profile.dueCount) 个
        - 原文朗读点击 \(profile.playOriginalClick) 次，译文朗读点击 \(profile.playTranslationClick) 次，自动播放 \(profile.autoPlayCount) 次

        """
        md += termSection(title: "近期高发（近 7 天）", terms: high,
                          empty: "近 7 天暂无翻译记录。用划词/双击/截图翻译后，这里会自动积累。",
                          countLabel: "近7天翻译")
        md += termSection(title: "难记候选（弱信号）", terms: hard,
                          empty: "暂无难记候选。跨天反复查询的词会出现在这里，仅作提醒、非判定。",
                          countLabel: "累计翻译")
        md += "## 到期复习\n\n"
        if due.isEmpty {
            md += "暂无到期词条。\n\n"
        } else {
            for item in due {
                md += "- \(escape(item.state.lemma))（\(item.state.lang)）"
                    + "，到期 \(Self.dateString(item.nextReviewAt, dayOnly: true))"
                    + "，\(item.state.evidenceSummary)\n"
            }
            md += "\n"
        }
        md += termSection(title: "收藏", terms: favorites,
                          empty: "暂无收藏词条。", countLabel: "累计翻译")
        md += termSection(title: "最近查过", terms: Array(recent),
                          empty: "暂无词条记录。", countLabel: "累计翻译")
        return md
    }

    private func termSection(title: String, terms: [TermState],
                             empty: String, countLabel: String) -> String {
        var md = "## \(title)\n\n"
        guard !terms.isEmpty else { return md + empty + "\n\n" }
        md += "| 词条 | 语言 | \(countLabel) | 再查 | 原文点击 | 译文点击 | 独立天 | 最近 |\n"
        md += "|---|---|---|---|---|---|---|---|\n"
        for st in terms {
            let count = countLabel.hasPrefix("近")
                ? st.windowTranslateCount : st.translateCount
            let last = st.lastSeenAt.map { Self.dateString($0, dayOnly: true) } ?? "-"
            md += "| \(escape(st.lemma)) | \(st.lang) | \(count) | \(st.requeryCount) "
                + "| \(st.playOriginalClick) | \(st.playTranslationClick) "
                + "| \(st.distinctDays) | \(last) |\n"
        }
        return md + "\n"
    }

    // MARK: STYLE.md（翻译品味）

    private func renderStyle(stamp: String) -> String {
        let glossary = (try? db.query(
            """
            SELECT term, translation, domain, note FROM glossary
            ORDER BY priority DESC, updated_at DESC LIMIT 100;
            """)) ?? []
        let corrections = (try? db.query(
            """
            SELECT original, wrong_translation, correct_translation, context
            FROM corrections ORDER BY created_at DESC LIMIT 50;
            """)) ?? []
        let prefs = (try? db.query(
            """
            SELECT key, value, source FROM user_preferences
            WHERE key NOT IN ('memory_collect_enabled', 'memory_retrieval_enabled')
            ORDER BY key;
            """)) ?? []

        var md = """
        # STYLE.md — 翻译品味

        > 无感翻译自动生成于 \(stamp)。记录术语偏好与纠错，是翻译的默认判断；
        > 阶段二起注入翻译请求。数据库为底账，本文件为派生摘要。

        ## 术语偏好

        """
        if glossary.isEmpty {
            md += "暂无术语偏好。阶段二纠错/确认译法入口上线后，你确认过的译法"
                + "（如 regression 在汽车测试领域译「回归测试」）会自动记到这里，"
                + "并带适用领域，不全局覆盖其他领域。\n\n"
        } else {
            md += "| 术语 | 译法 | 领域 | 备注 |\n|---|---|---|---|\n"
            for row in glossary {
                md += "| \(escape(row["term"]?.stringValue ?? "")) "
                    + "| \(escape(row["translation"]?.stringValue ?? "")) "
                    + "| \(escape(row["domain"]?.stringValue ?? "")) "
                    + "| \(escape(row["note"]?.stringValue ?? "")) |\n"
            }
            md += "\n"
        }
        md += "## 纠错记录\n\n"
        if corrections.isEmpty {
            md += "暂无纠错记录。\n\n"
        } else {
            for row in corrections {
                let wrong = row["wrong_translation"]?.stringValue ?? ""
                md += "- \(escape(row["original"]?.stringValue ?? ""))："
                    + (wrong.isEmpty ? "" : "~~\(escape(wrong))~~ → ")
                    + "\(escape(row["correct_translation"]?.stringValue ?? ""))"
                let context = row["context"]?.stringValue ?? ""
                if !context.isEmpty { md += "（\(escape(context))）" }
                md += "\n"
            }
            md += "\n"
        }
        md += "## 显式偏好\n\n"
        if prefs.isEmpty {
            md += "暂无显式偏好设置。\n\n"
        } else {
            for row in prefs {
                md += "- \(row["key"]?.stringValue ?? "") = "
                    + "\(row["value"]?.stringValue ?? "")"
                    + "（来源 \(row["source"]?.stringValue ?? "")）\n"
            }
            md += "\n"
        }
        md += """
        ## 风格推断

        尚无足够证据推断直译/意译、正式/口语等风格偏好，不做猜测；
        阶段二从纠正与采用行为中提炼，并标注置信度。

        """
        return md
    }

    // MARK: PROFILE.md（领域与画像）

    private func renderProfile(now: Date, stamp: String) -> String {
        let domains = (try? db.query(
            "SELECT name FROM domains WHERE enabled = 1 ORDER BY name;")) ?? []
        let week = query.profile(windowDays: 7, now: now)
        let month = query.profile(windowDays: 30, now: now)
        let quarter = query.profile(windowDays: 90, now: now)

        var md = """
        # PROFILE.md — 领域与画像

        > 无感翻译自动生成于 \(stamp)。画像带时间窗口与置信度，不永久固化；
        > 数据库为底账，本文件为派生摘要。

        ## 领域

        """
        if domains.isEmpty {
            md += "尚未设置领域。阶段二可选择行业/职业方向（如汽车座舱），"
                + "术语与记忆按领域隔离。\n\n"
        } else {
            for row in domains {
                md += "- \(escape(row["name"]?.stringValue ?? ""))\n"
            }
            md += "\n"
        }
        md += "## 使用画像（弱信号）\n\n"
        md += "| 窗口 | 翻译 | 原文点击 | 译文点击 | 事件 |\n"
        md += "|---|---|---|---|---|\n"
        for (label, p) in [("近7天", week), ("近30天", month), ("近90天", quarter)] {
            md += "| \(label) | \(p.translateCount) | \(p.playOriginalClick) "
                + "| \(p.playTranslationClick) | \(p.eventCount) |\n"
        }
        md += "\n- 词条总量 \(month.termCount) 个，难记候选 "
            + "\(month.hardCandidateCount) 个（弱信号，非能力判定）\n"
        let directions = month.directionCounts.sorted { $0.value > $1.value }
            .map { "\($0.key) \($0.value) 次" }.joined(separator: "、")
        md += "- 语言方向（近30天）：\(directions.isEmpty ? "暂无数据" : directions)\n"
        let sources = month.topSources
            .map { "\($0.source) \($0.count) 次" }.joined(separator: "、")
        md += "- 常用入口（近30天）：\(sources.isEmpty ? "暂无数据" : sources)\n"
        md += "- 画像置信度 \(String(format: "%.2f", month.confidence))"
            + "（随数据量增长，冷启动期不下结论）\n\n"
        md += """
        ## 语言水平

        尚无足够证据判定语言水平，不做推断。阶段二起结合难记词、复习结果
        与用户自评逐步形成，并标注证据与置信度。

        """
        return md
    }

    // MARK: 工具

    private func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "|", with: "\\|")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func dateString(_ date: Date, dayOnly: Bool = false) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = dayOnly ? "yyyy-MM-dd" : "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }
}

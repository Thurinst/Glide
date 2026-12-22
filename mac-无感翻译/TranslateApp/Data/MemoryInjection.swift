import Foundation

/// 总步骤 3「记忆可用」：把用户已确认/指定的术语与纠错注入翻译。
/// 纯逻辑（Foundation-only，可单测）；数据读取由 MemoryRepository 提供。
/// 规则（Soul）：当前语境 > 用户指定（corrections）> 用户确认（glossary）
/// > 通用知识；推断候选未确认永不注入；次数不等于偏好，不参与选译。
/// 注入失败/无命中一律降级为无记忆翻译，绝不让记忆使翻译失败。

struct MemoryHint: Equatable {
    let term: String
    let translation: String
    let domain: String          // "" = 通用
    let source: String          // correction（用户指定）/ glossary（用户确认）
    let wrong: String           // 纠错前的错误译法（glossary 为空）
}

struct MemoryContext {
    let hints: [MemoryHint]
    let domain: String          // 当前领域（用户选择，通用为空）
    /// 整段文本恰为已教词条时的优先译法（所有引擎直接采用，不发网络）。
    let exactTranslation: String?
    var isEmpty: Bool { hints.isEmpty }
    /// 「为什么这样译」一句话解释；无命中返回 nil（UI 不展示）。
    var explanation: String? {
        guard !hints.isEmpty else { return nil }
        let parts = hints.prefix(3).map { h in
            "「\(h.term)」按你的\(h.domain.isEmpty ? "" : h.domain + " ")\(h.source == "correction" ? "纠错" : "术语记忆")译为「\(h.translation)」"
        }
        return "为什么这样译：" + parts.joined(separator: "；")
    }
}

enum MemoryInjection {
    static let maxHints = 10

    static func normalize(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// 词条是否出现在文本中：拉丁词要求整词边界（volume 不命中 volumes
    /// 也不命中 revolutionary），中文等无空格文字用子串。
    static func contains(term: String, in text: String) -> Bool {
        let t = normalize(term), body = normalize(text)
        guard !t.isEmpty, !body.isEmpty else { return false }
        if body == t { return true }
        let latin = t.unicodeScalars.allSatisfy {
            ($0.value < 128 && CharacterSet.alphanumerics.contains($0))
                || $0 == " " || $0 == "-" || $0 == "'"
        }
        guard latin else { return body.contains(t) }
        var searchFrom = body.startIndex
        while let range = body.range(of: t, range: searchFrom..<body.endIndex) {
            let beforeOK = range.lowerBound == body.startIndex
                || !isWordChar(body[body.index(before: range.lowerBound)])
            let afterOK = range.upperBound == body.endIndex
                || !isWordChar(body[range.upperBound])
            if beforeOK && afterOK { return true }
            searchFrom = body.index(after: range.lowerBound)
        }
        return false
    }

    private static func isWordChar(_ c: Character) -> Bool {
        c.isLetter || c.isNumber || c == "_"
    }

    /// 选注入词条：纠错优先于术语；当前领域优先于通用；其他领域词条
    /// 只在整段恰为该词且无当前/通用版本时采用（防跨领域污染，如
    /// 数学语境误用汽车 IVI 的 volume=音量）。同词只留最高优先级一条。
    static func select(text: String, glossary: [GlossaryEntry],
                       corrections: [CorrectionEntry],
                       currentDomain: String) -> MemoryContext {
        let domain = MemoryRepository.glossaryDomain(currentDomain)
        let whole = normalize(text)
        var byTerm: [String: (hint: MemoryHint, rank: Int)] = [:]
        func offer(_ hint: MemoryHint, rank: Int) {
            let key = normalize(hint.term)
            if let existing = byTerm[key], existing.rank <= rank { return }
            byTerm[key] = (hint, rank)
        }
        for c in corrections where contains(term: c.original, in: text) {
            // 纠错领域：当前领域 0、通用 1、其他领域仅整词命中时 2
            let rank: Int
            if c.domain == domain && !domain.isEmpty { rank = 0 }
            else if c.domain.isEmpty { rank = 1 }
            else if whole == normalize(c.original) { rank = 2 }
            else { continue }
            offer(MemoryHint(term: c.original, translation: c.correct,
                             domain: c.domain, source: "correction",
                             wrong: c.wrong), rank: rank)
        }
        for g in glossary where contains(term: g.term, in: text) {
            let rank: Int
            if g.domain == domain && !domain.isEmpty { rank = 10 }
            else if g.domain.isEmpty { rank = 11 }
            else if whole == normalize(g.term) { rank = 12 }
            else { continue }
            offer(MemoryHint(term: g.term, translation: g.translation,
                             domain: g.domain, source: "glossary", wrong: ""),
                  rank: rank)
        }
        let hints = byTerm.values
            .sorted { ($0.rank, $0.hint.term) < ($1.rank, $1.hint.term) }
            .prefix(maxHints).map { $0.hint }
        let exact = hints.first { normalize($0.term) == whole }?.translation
        return MemoryContext(hints: Array(hints), domain: domain,
                             exactTranslation: exact)
    }

    /// AI 引擎系统提示注入段：Soul 原则 + 命中术语表。
    /// 明确语境优先：句内语境明显不符时不用记忆译法（不机械替换）。
    static func promptSection(_ ctx: MemoryContext) -> String {
        guard !ctx.hints.isEmpty else { return "" }
        var lines = [
            "User memory (terms the user personally specified or confirmed; "
                + "they outrank general usage but NOT the current context — "
                + "if the sentence context clearly means something else, "
                + "translate by context):",
        ]
        for h in ctx.hints {
            var line = "- \(h.term) → \(h.translation)"
            if !h.domain.isEmpty { line += " [domain: \(h.domain)]" }
            if h.source == "correction", !h.wrong.isEmpty {
                line += " (user corrected this from \"\(h.wrong)\")"
            }
            lines.append(line)
        }
        lines.append("Apply these renderings when the terms appear in that sense. "
            + "Do not mention this list in the output.")
        return lines.joined(separator: "\n")
    }

    // MARK: 传统引擎（Google/DeepL）术语保护
    // 无提示通道：发送前把命中词条换成占位符，译后还原为优先译法。
    // 占位符被引擎改写/丢失时不猜测还原，原文占位符残留则清掉并
    // 回退纠错替换，避免把占位符展示给用户。

    static func placeholder(_ index: Int) -> String { "WUGLOWTERM\(index)" }

    static func protect(text: String, hints: [MemoryHint])
        -> (text: String, applied: [MemoryHint]) {
        var out = text
        var applied: [MemoryHint] = []
        // 长词优先，避免短词先占位破坏长短语
        for hint in hints.sorted(by: { $0.term.count > $1.term.count }) {
            guard contains(term: hint.term, in: out) else { continue }
            let token = placeholder(applied.count)
            out = replaceWholeWord(term: hint.term, with: token, in: out)
            applied.append(hint)
        }
        return (out, applied)
    }

    static func restore(translation: String, applied: [MemoryHint]) -> String {
        var out = translation
        for (i, hint) in applied.enumerated() {
            let token = placeholder(i)
            if out.contains(token) {
                out = out.replacingOccurrences(of: token, with: hint.translation)
            } else if !hint.wrong.isEmpty, out.contains(hint.wrong),
                      !out.contains(hint.translation) {
                // 占位符丢失：只做用户纠错过的错误译法→正确译法替换
                out = out.replacingOccurrences(of: hint.wrong, with: hint.translation)
            }
        }
        // 清理任何残留占位符（大小写变体），绝不展示给用户
        for i in applied.indices {
            out = out.replacingOccurrences(of: placeholder(i), with: "",
                                           options: .caseInsensitive)
        }
        return out
    }

    static func replaceWholeWord(term: String, with replacement: String,
                                 in text: String) -> String {
        let latin = normalize(term).unicodeScalars.allSatisfy {
            ($0.value < 128 && CharacterSet.alphanumerics.contains($0))
                || $0 == " " || $0 == "-" || $0 == "'"
        }
        guard latin else {
            return text.replacingOccurrences(of: term, with: replacement,
                                             options: .caseInsensitive)
        }
        var out = ""
        var rest = Substring(text)
        let needle = normalize(term)
        while let range = rest.lowercased().range(of: needle) {
            let beforeOK = range.lowerBound == rest.startIndex
                || !isWordChar(rest[rest.index(before: range.lowerBound)])
            let afterOK = range.upperBound == rest.endIndex
                || !isWordChar(rest[range.upperBound])
            if beforeOK && afterOK {
                out += rest[..<range.lowerBound] + replacement
                rest = rest[range.upperBound...]
            } else {
                out += rest[...range.lowerBound]
                rest = rest[rest.index(after: range.lowerBound)...]
            }
        }
        return out + rest
    }
}

extension MemoryRepository {
    /// 翻译前检索相关记忆（本地，限量）。调用方负责检索开关判定。
    func memoryContext(for text: String) -> MemoryContext {
        MemoryInjection.select(text: text,
                               glossary: glossaryList(limit: 500),
                               corrections: correctionsList(limit: 500),
                               currentDomain: currentDomain)
    }
}

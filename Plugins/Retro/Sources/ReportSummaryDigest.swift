import Foundation

/// 列表里那行摘要的**取文口径**（领域层纯函数，不碰 GUI）。
///
/// 为什么需要它（主人原话：「现在每期周报都是一样的内容」）：各期 `index.json` 的 `summary`
/// 写的是报告开头那段**模板**——
///
/// ```
/// 中美博弈 / 中东局势 / 芯片 / 黄金 周报 覆盖区间：2026-12-07 ~ 2026-12-13
/// 出刊日：2026-12-13（周日） 期号：2026-W50（第 11 期） 性质：自用研判简报（非投资建议）
/// ```
///
/// 列表两行截断渲染这串东西，于是每期**看起来一模一样**（差异只剩日期）；内容其实期期不同
/// （W48 与 W49 逐行只重合 18%）。
///
/// 所以列表不许直接印 `summary`：先剔掉标题与模板字段（期号 / 覆盖区间 / 出刊日 / 性质 / 工具状态 /
/// 引用块），取剩下的第一段实质文字；一段实质都没有时退回**覆盖区间**——它每期不同，也不冒充摘要。
public enum ReportSummaryDigest {

    /// 摘要模板里的固定字段名（出现在正文里就从该处切断：字段值是元信息，不是内容）。
    static let templateKeys = ["本期工具状态", "覆盖区间", "出刊日", "期号", "性质"]

    /// 列表要显示的那一行：剔掉模板与标题后的第一段实质文字（截断到 `limit` 字）。
    ///
    /// - Parameters:
    ///   - summary: `index.json` 的 `summary` 原文（可能是单行长串，也可能带换行与 `**`）。
    ///   - title: 该期标题（各期相同，出现在开头会让人以为「每期都一样」，所以一并剔掉）。
    /// - Returns: 实质文字；`nil` = 这一期只有模板（调用方改用 `coverage(from:)`）。
    public static func digest(from summary: String, title: String = "", limit: Int = 140) -> String? {
        var text = summary.replacingOccurrences(of: "\r\n", with: "\n")

        // ① 标题与引用块先走：标题期期相同，引用块是「本期工具状态」的如实记录。
        if !title.isEmpty {
            text = text.replacingOccurrences(of: title, with: " ")
        }
        let keptLines = text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.hasPrefix(">") }

        // ② 逐行在「模板字段名」处切断，只留切点之前的实质文字。
        var pieces: [String] = []
        for line in keptLines {
            let head = headBeforeTemplateKey(line)
                .replacingOccurrences(of: "**", with: "")
                .replacingOccurrences(of: "`", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !head.isEmpty { pieces.append(head) }
        }

        let joined = pieces.joined(separator: " ")
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !joined.isEmpty else { return nil }

        // ③ 按句读截断，不留半句。
        guard joined.count > limit else { return joined }
        let head = String(joined.prefix(limit))
        if let cut = head.lastIndex(where: { "。！？；.".contains($0) }) {
            return String(head[...cut])
        }
        return head + "…"
    }

    /// 从模板里取**覆盖区间**（`2026-12-07 ~ 2026-12-13`）；取不到 ⇒ `nil`。
    ///
    /// 用途：只有模板的期次，列表退而显示这一行 —— 它每期都不同，且不冒充摘要。
    public static func coverage(from summary: String) -> String? {
        let flat = summary.replacingOccurrences(of: "\n", with: " ")
        guard let range = flat.range(of: "覆盖区间") else { return nil }
        let rest = flat[range.upperBound...]
        guard let colon = rest.firstIndex(where: { $0 == "：" || $0 == ":" }) else { return nil }
        var value = rest[rest.index(after: colon)...]
        if let next = templateKeys.compactMap({ value.range(of: $0)?.lowerBound }).min() {
            value = value[..<next]
        }
        let cleaned = value
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    /// 一行里第一个模板字段名之前的部分（没有字段名 ⇒ 整行）。
    private static func headBeforeTemplateKey(_ line: String) -> String {
        let plain = line.replacingOccurrences(of: "**", with: "")
        var cut = plain.endIndex
        for key in templateKeys {
            if let range = plain.range(of: key), range.lowerBound < cut {
                cut = range.lowerBound
            }
        }
        return String(plain[..<cut])
    }
}

import Foundation

/// **行内 Markdown** ⇒ `AttributedString`（领域层纯函数，不碰 GUI）。
///
/// 为什么要有它：`report.md` 的正文是给人和模型读的 Markdown，标题里带 `**粗**`、
/// 论据后面跟 `[全文]（[新华财经 12/10](https://…)）`。块渲染器（`ReportRenderer`）只切块、
/// 不动行内标记 —— 视图层若直接 `Text(text)` 印字符串，用户看到的就是**满屏星号和裸链接**
/// （主人原话：「报告全是 markdown 源码」）。
///
/// 所以行内这一层的唯一入口在这里：视图拿 `attributed(_:)` 结果去 `Text(...)`。
/// 规则三条：
///   ① 只解释**行内**语法（`**粗**` / `*斜*` / `` `码` `` / `~~删~~` / `[文字](链接)`），
///      不解释块语法 —— 块已经由 `ReportRenderer` 切好了，这里再切一次就会双重解析；
///   ② `inlineOnlyPreservingWhitespace`：保留原文空格与换行（周报正文里有大量对齐与手写缩进）；
///   ③ **解析失败一律回退原文**：宁可露出星号，也不能把整段正文吞成空串。
///
/// 代码块不走这里 —— 代码里的星号就是星号（`CodeBlockView` 原样印）。
public enum InlineMarkdown {

    /// 行内 Markdown ⇒ 富文本（失败回退原文，绝不返回空）。
    public static func attributed(_ raw: String) -> AttributedString {
        guard !raw.isEmpty else { return AttributedString("") }
        var options = AttributedString.MarkdownParsingOptions()
        options.allowsExtendedAttributes = false
        options.interpretedSyntax = .inlineOnlyPreservingWhitespace
        options.failurePolicy = .returnPartiallyParsedIfPossible
        if let parsed = try? AttributedString(markdown: raw, options: options) {
            return parsed
        }
        return AttributedString(raw)
    }
}

import XCTest
@testable import DoyahRetroCore

/// 行内 Markdown ⇒ 富文本的判据。
///
/// 来历（主人原话）：「报告全是 markdown 源码」—— `report.md` 里通篇 `**加粗**` 与
/// `[全文]（[新华财经 12/10](https://…)）`，视图层直接 `Text(字符串)` 印，用户看到的就是星号和裸 URL。
/// 这几条守的就是「星号不许出现在渲染结果里、链接必须变成链接」。
final class InlineMarkdownTests: XCTestCase {

    /// 取同一种行内意图的片段文本（没有 ⇒ `nil`）。
    private func text(with intent: InlinePresentationIntent, in attributed: AttributedString) -> String? {
        for run in attributed.runs where run.inlinePresentationIntent == intent {
            return String(attributed[run.range].characters)
        }
        return nil
    }

    /// ① `**粗**` ⇒ 粗体片段，且**星号不再出现在字符里**。
    func testStrongBecomesBoldAndDropsAsterisks() {
        let attributed = InlineMarkdown.attributed("**覆盖区间**：2026-12-07 ~ 2026-12-13")

        XCTAssertEqual(text(with: .stronglyEmphasized, in: attributed), "覆盖区间")
        XCTAssertFalse(String(attributed.characters).contains("*"),
                       "渲染结果里还留着星号 ⇒ 用户看到的还是 Markdown 源码")
        XCTAssertTrue(String(attributed.characters).hasPrefix("覆盖区间：2026-12-07"),
                      "粗体之外的正文不许被吞掉")
    }

    /// ② `[文字](链接)` ⇒ 链接属性带真 URL，字符里没有方括号。
    func testLinkCarriesURLAndDropsBrackets() {
        let source = "[全文]（[新华财经 12/10](https://m.cnfin.com/a.html)）"
        let attributed = InlineMarkdown.attributed(source)

        var linked: (text: String, url: URL?)?
        for run in attributed.runs where run.link != nil {
            linked = (String(attributed[run.range].characters), run.link)
        }

        XCTAssertEqual(linked?.text, "新华财经 12/10")
        XCTAssertEqual(linked?.url?.absoluteString, "https://m.cnfin.com/a.html")
        XCTAssertFalse(String(attributed.characters).contains("]("),
                       "残留 `](` ⇒ 链接没被解析")
    }

    /// ③ 行内代码 `` `x` `` ⇒ 等宽意图，反引号消失。
    func testInlineCode() {
        let attributed = InlineMarkdown.attributed("用 `curl` 抓")
        XCTAssertEqual(text(with: .code, in: attributed), "curl")
        XCTAssertFalse(String(attributed.characters).contains("`"))
    }

    /// ④ 纯文本原样：空格、冒号、数字一个不差，且不带任何行内意图。
    func testPlainTextIsUnchanged() {
        let source = "**不存在**"  // 对照：下面这条是真纯文本
        _ = source
        let plain = "期号 2026-W51（第 11 期）｜2Y 4.756% / 10Y 4.911%"
        let attributed = InlineMarkdown.attributed(plain)

        XCTAssertEqual(String(attributed.characters), plain)
        XCTAssertNil(text(with: .stronglyEmphasized, in: attributed))
        XCTAssertNil(text(with: .code, in: attributed))
    }

    /// ⑤ 空串与畸形输入：不崩、不吞。
    func testEmptyAndMalformedInputNeverCrash() {
        XCTAssertEqual(String(InlineMarkdown.attributed("").characters), "")

        let malformed = "**没闭合的粗体 和 [半个链接]("
        let attributed = InlineMarkdown.attributed(malformed)
        XCTAssertFalse(String(attributed.characters).isEmpty,
                       "解析失败必须回退原文，绝不能把正文吞成空串")
        XCTAssertTrue(String(attributed.characters).contains("没闭合的粗体"))
    }

    /// ⑥ 真实周报片段：多段行内标记混排时，正文一个字都不许丢。
    func testRealReportLineKeepsAllProse() {
        let line = "**12/9 FOMC**：加息 25bp 至 **4.00%–4.25%**，12 票一致。[全文]（[新华财经 12/10](https://x.cn/a)）"
        let text = String(InlineMarkdown.attributed(line).characters)

        for fragment in ["12/9 FOMC", "加息 25bp 至", "4.00%–4.25%", "12 票一致。", "新华财经 12/10"] {
            XCTAssertTrue(text.contains(fragment), "正文片段丢了：\(fragment)")
        }
        XCTAssertFalse(text.contains("**"))
    }
}

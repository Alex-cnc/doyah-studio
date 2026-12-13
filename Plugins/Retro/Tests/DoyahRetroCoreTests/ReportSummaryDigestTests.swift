import XCTest
@testable import DoyahRetroCore

/// 列表摘要取文口径的判据。
///
/// 来历（主人原话）：「现在每期周报都是一样的内容」。各期 `index.json` 的 `summary` 写的是报告开头的
/// **模板**（期号 / 覆盖区间 / 出刊日 / 性质 / 本期工具状态），列表两行截断渲染它 ⇒ 每期看着一样。
/// 这几条守的就是「模板不许上列表、实质内容不许被吞、只剩模板时退回覆盖区间」。
final class ReportSummaryDigestTests: XCTestCase {

    /// 真实现场（`2026-W50` 的 `index.json` 摘要口径，逐字取自产物）。
    private let templateOnly = """
    中美博弈 / 中东局势 / 芯片 / 黄金 周报 覆盖区间：2026-12-07 ~ 2026-12-13 出刊日：2026-12-13（周日，北京时间） 期号：2026-W50（第 11 期） 性质：自用研判简报（非投资建议）  本期工具状态（如实记录）  web_fetch 仍被本机 fake-IP DNS 拒绝，全程 curl 走 bash。
    """

    /// ① 只有模板 ⇒ `digest` 返回 nil（不许把模板当摘要印出去）。
    func testTemplateOnlyYieldsNoDigest() {
        XCTAssertNil(ReportSummaryDigest.digest(from: templateOnly, title: "中美博弈 / 中东局势 / 芯片 / 黄金 周报"),
                     "模板被当成摘要返回了 ⇒ 每期仍会长得一一样")
    }

    /// ② 只剩模板时，覆盖区间必须取得到 —— 列表退而显示它，至少每期不同。
    func testCoverageIsExtractedForFallbackLine() {
        XCTAssertEqual(ReportSummaryDigest.coverage(from: templateOnly), "2026-12-07 ~ 2026-12-13")
    }

    /// ③ 有实质内容时，模板行要被剥掉、正文一个字不许丢。
    func testSubstantiveLinesSurviveAndTemplateIsStripped() {
        let summary = """
        **覆盖区间**：2026-12-07 ~ 2026-12-13
        **期号**：`2026-W50`（第 11 期）
        本期最重要的一件事：12/9 FOMC 加息 25bp 至 4.00%–4.25%，12 票一致。
        """

        let digest = ReportSummaryDigest.digest(from: summary) ?? ""

        XCTAssertTrue(digest.contains("12/9 FOMC 加息 25bp"), "实质内容被吞了：\(digest)")
        XCTAssertFalse(digest.contains("覆盖区间"), "模板行没被剥掉：\(digest)")
        XCTAssertFalse(digest.contains("期号"), "模板行没被剥掉：\(digest)")
    }

    /// ④ 长文按句读截断，不留半句。
    func testLongTextIsCutAtSentenceBoundary() {
        let long = String(repeating: "这一段是判断与证伪条件。", count: 30)
        let digest = ReportSummaryDigest.digest(from: long, limit: 40) ?? ""

        XCTAssertLessThanOrEqual(digest.count, 41, "没截断：\(digest.count) 字")
        XCTAssertTrue(digest.hasSuffix("。"), "截在句读之外了：\(digest)")
    }

    /// ⑤ 引用块（`> …`）属于「本期工具状态」的如实记录，不进摘要。
    func testBlockquoteIsNotSummary() {
        let summary = """
        > **本期工具状态**：web_fetch 不可用，curl 10 次成功 7 源
        """
        XCTAssertNil(ReportSummaryDigest.digest(from: summary), "引用块被当成摘要了")
    }
}

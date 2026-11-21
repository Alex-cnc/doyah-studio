import XCTest
@testable import DoyahCore
@testable import DoyahStudioApp

/// `FR-STD-WS-TOOL-001` 拖动分隔条闪烁的**第二根因**判据：拖动中一帧一次重排网格。
///
/// 由头（2026-11-21 人类主人真机点验原话）：「在数据库客户端界面拖拉分割条还是有明显闪烁」。
/// 只改「不写模型」治不了它 —— 外框每帧在变，`TerminalHostView.layout()` 每帧跟着
/// `runCache.removeAll()` + `resize()`，等于每帧给 shell 发一次 SIGWINCH，shell 每帧重画整屏。
/// 修法：拖动期间 `TerminalPane.suspendsGridResize = true`，`layout()` 早退；松手解冻并补一次布局。
///
/// **覆盖声明**：只覆盖 `TerminalHostView.layout()` 的网格重排分支（冻结不动 / 解冻要动）。
/// 不覆盖 shell 侧重画效果与 PTY 实际 SIGWINCH 次数 —— 那两项靠真机点验。
@MainActor
final class TerminalGridFreezeTests: XCTestCase {

    private func makeView(width: CGFloat = 900, height: CGFloat = 420) -> (TerminalHostView, TerminalPane) {
        let pane = TerminalPane(columns: 80, rows: 24)
        let view = TerminalHostView(model: pane, appearance: .followSystem,
                                    fontSize: TerminalFontSize.default)
        view.frame = NSRect(x: 0, y: 0, width: width, height: height)
        return (view, pane)
    }

    /// 冻结期间：布局跑过，网格一列都不许动，而且**不许顺手把 shell 起起来**
    /// （拖动中起 shell 是另一类副作用：面板还没落定就先开了 PTY）。
    func testFrozenLayoutDoesNotRealignGrid() {
        let (view, pane) = makeView()
        pane.suspendsGridResize = true
        let before = pane.screen.columns

        view.frame = NSRect(x: 0, y: 0, width: 1400, height: 420)
        view.layout()

        XCTAssertEqual(pane.screen.columns, before, "冻结期间网格不许重排")
        XCTAssertFalse(pane.hasStarted, "冻结期间不许顺手起 shell")
    }

    /// **负例**：不冻结时必须真的跟着变 —— 否则这条修法等于把网格重排弄死。
    func testUnfrozenLayoutRealignsGrid() {
        let (view, pane) = makeView()
        defer { pane.stop() }
        // 第一次布局用真实几何起 PTY（`hasStarted == false` 那条分支）
        view.layout()
        let before = pane.screen.columns

        view.frame = NSRect(x: 0, y: 0, width: 1400, height: 420)
        view.layout()

        XCTAssertGreaterThan(pane.screen.columns, before, "不冻结时必须重排（负例）")
    }
}

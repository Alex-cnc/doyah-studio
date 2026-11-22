import XCTest
@testable import DoyahCore

/// 「This task」面板的数据源（2026-11-22 人类主人：**拆解出来的子任务清单**，不是工具步清单）。
///
/// 判的是三件事：
/// ① 派出去几条就是几条（`rows` 只出委派账里的子任务）；
/// ② 状态跟着回报走（`running` → 具体结局）；
/// ③ **主循环自己不算一条**（面板不统计「我自己干了什么」）。
final class AgentSubtaskRowsTests: XCTestCase {

    func testRowsListDelegatedSubtasksWithOriginStep() {
        var ledger = AgentSubtaskLedger()
        ledger.delegate(id: "s1", goal: "清掉 A.swift 的 TODO", atStep: 3)
        ledger.delegate(id: "s2", goal: "清掉 B.swift 的 TODO", atStep: 3)

        let rows = ledger.rows
        XCTAssertEqual(rows.count, 2, "派了两条，界面行却不是两条")
        XCTAssertEqual(rows.map(\.id), ["s1", "s2"])
        XCTAssertEqual(rows.first?.goal, "清掉 A.swift 的 TODO")
        XCTAssertEqual(rows.first?.delegatedAtStep, 3, "来源标注丢了（第几跳派的）")
        XCTAssertEqual(rows.first?.status, .running, "刚派出去就该是 running")
    }

    func testMarkStatusMovesRowToSettled() throws {
        var ledger = AgentSubtaskLedger()
        ledger.delegate(id: "s1", goal: "清掉 A.swift 的 TODO", atStep: 1)
        ledger.markStatus(id: "s1", status: .failed)

        let row = try XCTUnwrap(ledger.rows.first)
        XCTAssertEqual(row.status, .failed, "回报 failed 之后行还挂着 running")
        XCTAssertTrue(row.status.isSettled)
    }

    func testMainLoopIsNotAListedSubtask() {
        // 主循环自己那一路（`origin: .mainLoop`）—— 面板不该把它当子任务列出来。
        var ledger = AgentSubtaskLedger(delegations: [
            AgentSubtaskDelegation(id: "main", goal: "汇总", origin: .mainLoop)
        ])
        ledger.markStatus(id: "main", status: .completed)

        XCTAssertTrue(ledger.rows.isEmpty,
                      "主循环自己那一路被列成了子任务 —— 面板会多出一条假任务")
    }
}

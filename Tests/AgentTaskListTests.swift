import XCTest
@testable import DoyahCore

/// 「本次任务」面板的数据源（2026-11-22 人类主人：**业务含义的子任务**，不是 `read_file` 这种工具步）。
///
/// 判三件事：
/// ① 参数能认出来（`tasks` 既可是数组也可是 JSON 字符串 —— 注册表里参数是标量）；
/// ② 解析不出来就**如实拒**（不猜、不补一条假任务）；
/// ③ 清单是**全量覆盖**（Agent 每次给的是当前全貌）。
final class AgentTaskListTests: XCTestCase {

    func testParseArrayOfObjects() {
        let json = #"{"tasks":[{"title":"定位对话区正文的渲染入口","status":"active"},{"title":"换数据源并出包","status":"pending"}]}"#
        guard case .success(let items) = AgentTaskListParse.parse(argumentsJSON: json) else {
            return XCTFail("合法参数没解析出来")
        }
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].title, "定位对话区正文的渲染入口")
        XCTAssertEqual(items[0].status, .active)
        XCTAssertEqual(items[1].status, .pending)
        XCTAssertEqual(items.map(\.id), ["t1", "t2"], "没给 id 时按序号补齐")
    }

    func testParseJSONStringForm() {
        // 注册表里 `tasks` 声明为 string，模型常把 JSON 再套成字符串。
        let inner = #"[{"id":"a","title":"改面板数据源","status":"done"}]"#
        let escaped = inner.replacingOccurrences(of: "\"", with: "\\\"")
        let json = "{\"tasks\":\"\(escaped)\"}"
        guard case .success(let items) = AgentTaskListParse.parse(argumentsJSON: json) else {
            return XCTFail("字符串形式的 tasks 没解析出来")
        }
        XCTAssertEqual(items.first?.id, "a")
        XCTAssertEqual(items.first?.status, .done)
    }

    func testRefusesBadOrEmptyInput() {
        XCTAssertEqual(failure(#"{"tasks":[]}"#), .empty, "空清单该如实拒（空清单不该覆盖成空面板）")
        XCTAssertEqual(failure(#"{"tasks":[{"status":"done"}]}"#), .badItem, "缺 title 的一条该拒，不许编标题")
        XCTAssertEqual(failure("not json"), .notJSON)
        XCTAssertEqual(failure(#"{"tasks":[1,2]}"#), .notAnArray)
    }

    func testStoreReplacesWholeList() {
        let store = AgentTaskListStore()
        store.replace(with: [
            AgentTaskItem(id: "t1", title: "第一步", status: .done),
            AgentTaskItem(id: "t2", title: "第二步", status: .active)
        ])
        XCTAssertEqual(store.snapshot().count, 2)

        // 全量覆盖：第二次只给一条 ⇒ 清单就一条（旧的第二条不许还挂着）。
        store.replace(with: [AgentTaskItem(id: "t1", title: "第一步", status: .done)])
        XCTAssertEqual(store.snapshot().map(\.title), ["第一步"])
    }

    private func failure(_ json: String) -> AgentTaskListParse.Problem? {
        if case .failure(let problem) = AgentTaskListParse.parse(argumentsJSON: json) { return problem }
        return nil
    }
}

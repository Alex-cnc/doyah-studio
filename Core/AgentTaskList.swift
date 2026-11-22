import Foundation

/// **本次任务的业务步骤清单**（「本次任务」面板的数据源，2026-11-22 人类主人定盘）。
///
/// 口径原文：「任务步骤不是调用某个 `read_file`、`list_dir` 这种步骤，是要有**业务含义的子任务**，
/// 这个呈现是从 dsh-tui 那学来的，只是没弄好；**如果 Agent 判断不用拆分子任务，那就没有这个 steps 面板**。」
///
/// 三条边界：
/// ① **业务含义**：一条 = 「定位渲染入口」这种活，不是「调了一次 read_file」；
/// ② **Agent 自己判断要不要拆**：不拆就不登记，面板整块不画（没有清单 = 没有这张表）；
/// ③ **全量覆盖**：每次调用给的是这份清单的当前全貌（不是增量追加）—— 免得「第 3 步改成了别的，
///    旧的第 3 步还挂在上面」。
public struct AgentTaskItem: Equatable, Sendable, Identifiable {
    public enum Status: String, Equatable, Sendable {
        /// 还没开始。
        case pending
        /// 正在做（同一时刻只该有一条）。
        case active
        /// 做完了。
        case done
        /// 卡住了（等人 / 等外部条件）。
        case blocked
    }

    public var id: String
    /// 业务含义的一句话（「定位对话区正文的渲染入口」），不是工具名。
    public var title: String
    public var status: Status

    public init(id: String, title: String, status: Status = .pending) {
        self.id = id
        self.title = title
        self.status = status
    }
}

/// 解析 `update_tasks` 的参数（`tasks` 是一段 JSON 数组字符串：`[{"title","status"?,"id"?}]`）。
///
/// 解析失败**如实拒**（`badArguments`），不替模型补猜 —— 与 `dispatch_subtasks` 同一条口径。
public enum AgentTaskListParse {

    public enum Problem: String, Error, Equatable, Sendable {
        case notJSON
        case notAnArray
        case empty
        case badItem
    }

    public static func parse(argumentsJSON: String) -> Result<[AgentTaskItem], Problem> {
        guard let data = argumentsJSON.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failure(.notJSON)
        }
        // 既认 `{"tasks": [...]}`，也认 `{"tasks": "…json 字符串…"}`（注册表里参数是标量字符串）。
        var raw: Any?
        if let array = root["tasks"] as? [Any] {
            raw = array
        } else if let string = root["tasks"] as? String,
                  let inner = string.data(using: .utf8),
                  let array = try? JSONSerialization.jsonObject(with: inner) as? [Any] {
            raw = array
        }
        guard let items = raw as? [[String: Any]] else {
            return .failure(root["tasks"] == nil ? .notJSON : .notAnArray)
        }
        guard !items.isEmpty else { return .failure(.empty) }

        var parsed: [AgentTaskItem] = []
        for (index, item) in items.enumerated() {
            guard let title = (item["title"] as? String ?? item["goal"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
                return .failure(.badItem)
            }
            let status = AgentTaskItem.Status(rawValue: (item["status"] as? String ?? "pending").lowercased())
                ?? .pending
            let id = (item["id"] as? String).map { $0.isEmpty ? "t\(index + 1)" : $0 } ?? "t\(index + 1)"
            parsed.append(AgentTaskItem(id: id, title: title, status: status))
        }
        return .success(parsed)
    }
}

/// 清单的**并发落点**（循环里写、界面读；与 `AgentSubtaskEventStore` 同一形状）。
public final class AgentTaskListStore: @unchecked Sendable {

    private let lock = NSLock()
    private var items: [AgentTaskItem] = []

    public init() {}

    /// 全量覆盖（Agent 每次给的是完整清单）。
    public func replace(with newItems: [AgentTaskItem]) {
        lock.lock(); defer { lock.unlock() }
        items = newItems
    }

    public func snapshot() -> [AgentTaskItem] {
        lock.lock(); defer { lock.unlock() }
        return items
    }
}

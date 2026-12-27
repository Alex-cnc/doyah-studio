import Foundation

/// 一条本地步骤要跑的那次本地调用（`local: {"tool":"read_file","arguments":{"path":"..."}}`）。
///
/// 解析口径与 `update_tasks` 的其它字段一致：**给不出 `tool` 就当没给**（`nil`）；
/// 工具名与参数原样交给分派器，这里不解释、不改写。
public struct AgentLocalStepSpec: Equatable, Sendable {
    public var tool: String
    public var argumentsJSON: String

    public init(tool: String, argumentsJSON: String) {
        self.tool = tool
        self.argumentsJSON = argumentsJSON
    }
}

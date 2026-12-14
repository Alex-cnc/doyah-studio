import Foundation

/// 审批卡「兑现」的结局（与 `AgentChatModel.ApplyResult` 同一个形状 —— 原来嵌在 App target 的
/// `AgentChatModel` 里，跨 target 之后搬到这里；宿主 `AgentChatModel` 补 `typealias`）。
public enum AgentApplyResult: Equatable {
    case success
    case failure(String)
}

/// 一步撤销的结局（同 `AgentChatModel.UndoResult`）。
public enum AgentUndoResult: Equatable {
    case success
    case failure(String)
}

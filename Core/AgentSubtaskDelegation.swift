import Foundation

/// **系统工具**（`FR-AGT-TOOL-SYS-001/002` / 本端计划 P4-系统）：
/// 界面操作**每步可见**；**子任务委派要标来源**。
///
/// 两件事靠既有类型拼：可见性用 `AgentStepTrace`（一步一行，无静默步），
/// 委派结果必须带「谁派的、哪一轮派的」，否则界面分不清是主循环还是子任务干的。
public enum AgentSubtaskOrigin: Equatable, Sendable {
    /// 主循环自己做的。
    case mainLoop
    /// 某个子任务做的（带子任务标识与发起步号）。
    case subtask(id: String, delegatedAtStep: Int)
}

/// 子任务在界面上的**状态**（`running` = 派出去了还没回报；其余直接映射子任务结局）。
///
/// 为什么要单立一个枚举而不是直接用 `AgentSubtaskResult.Status`：
/// 那个枚举没有「还在跑」这一档 —— 而「This task」面板最常见的样子恰恰是**跑着的时候**。
public enum AgentSubtaskRunState: String, Equatable, Sendable {
    case running, completed, partial, failed, timedOut, skipped, needsApproval

    public init(_ status: AgentSubtaskResult.Status) {
        switch status {
        case .completed: self = .completed
        case .partial: self = .partial
        case .failed: self = .failed
        case .timedOut: self = .timedOut
        case .skipped: self = .skipped
        case .needsApproval: self = .needsApproval
        }
    }

    /// 收尾了没有（`running` 以外都算收尾）。
    public var isSettled: Bool { self != .running }
}

/// 界面一行：**拆解出来的子任务**（不是工具步）。
///
/// 由头（2026-11-22 人类主人）：「这个 task 的原意我是想在 Agent 具备子任务派发能力之后
/// 在这里统计**已拆解的任务清单**，现在变成了调用工具的 steps 清单，不是我要的功能了。」
public struct AgentSubtaskRow: Identifiable, Equatable, Sendable {
    public let id: String
    /// 这一路要干什么（派活时给的标签）。
    public let goal: String
    /// 第几跳派出去的（来源标注）。
    public let delegatedAtStep: Int
    /// 这一路记了几条事件（跳 / 工具 / 停止），只作参考读数。
    public let eventCount: Int
    public let status: AgentSubtaskRunState

    public init(id: String, goal: String, delegatedAtStep: Int,
                eventCount: Int, status: AgentSubtaskRunState) {
        self.id = id
        self.goal = goal
        self.delegatedAtStep = delegatedAtStep
        self.eventCount = eventCount
        self.status = status
    }
}

public struct AgentSubtaskDelegation: Equatable, Sendable {
    public var id: String
    public var goal: String
    public var origin: AgentSubtaskOrigin
    public var steps: AgentStepTrace
    /// 跑到哪一档（默认 `running`：派出去还没回报）。
    public var status: AgentSubtaskRunState = .running

    public init(id: String, goal: String, origin: AgentSubtaskOrigin = .mainLoop,
                steps: AgentStepTrace = AgentStepTrace(), status: AgentSubtaskRunState = .running) {
        self.id = id
        self.goal = goal
        self.origin = origin
        self.steps = steps
        self.status = status
    }

    public mutating func recordStep(kind: AgentStepKind, label: String) {
        steps.record(kind: kind, label: label)
    }
}

/// 委派台账：主循环把活分出去、子任务回报，都落这里；界面按来源分组显示。
public struct AgentSubtaskLedger: Sendable {
    public private(set) var delegations: [AgentSubtaskDelegation]

    public init(delegations: [AgentSubtaskDelegation] = []) {
        self.delegations = delegations
    }

    /// 发起一次委派（记下发起步号 —— 「标来源」的落点）。
    @discardableResult
    public mutating func delegate(id: String, goal: String, atStep step: Int) -> AgentSubtaskDelegation {
        let delegation = AgentSubtaskDelegation(id: id, goal: goal,
                                                origin: .subtask(id: id, delegatedAtStep: step))
        delegations.append(delegation)
        return delegation
    }

    public mutating func appendStep(subtaskID: String, kind: AgentStepKind, label: String) {
        guard let index = delegations.firstIndex(where: { $0.id == subtaskID }) else { return }
        delegations[index].recordStep(kind: kind, label: label)
    }

    /// 回报结局：这一路收尾了（`running` → 具体档）。
    public mutating func markStatus(id: String, status: AgentSubtaskRunState) {
        guard let index = delegations.firstIndex(where: { $0.id == id }) else { return }
        delegations[index].status = status
    }

    /// 界面行（按派出顺序，**不含主循环自己**—— 面板只统计拆解出去的任务）。
    public var rows: [AgentSubtaskRow] {
        delegations
            .filter { if case .subtask = $0.origin { return true } else { return false } }
            .map { delegation in
                let step: Int
                switch delegation.origin {
                case .mainLoop: step = 0
                case .subtask(_, let atStep): step = atStep
                }
                return AgentSubtaskRow(id: delegation.id, goal: delegation.goal,
                                       delegatedAtStep: step,
                                       eventCount: delegation.steps.records.count,
                                       status: delegation.status)
            }
    }

    /// 全部步骤按来源汇总（主循环 + 各子任务），界面一屏能看到「谁干的」。
    public func allStepsGrouped() -> [(origin: AgentSubtaskOrigin, records: [AgentStepRecord])] {
        delegations.map { ($0.origin, $0.steps.records) }
    }

    /// 归属查询：某个 UI 动作是主循环还是子任务做的。
    public func origin(ofStep index: Int, inSubtask subtaskID: String) -> AgentSubtaskOrigin? {
        delegations.first { $0.id == subtaskID }?
            .steps.records.first { $0.index == index }
            .map { _ in AgentSubtaskOrigin.subtask(id: subtaskID, delegatedAtStep: 0) }
    }
}

/// 界面操作的一次记录（`AGT-TOOL-SYS-001`：每步可见）。
public struct AgentUIAction: Equatable, Sendable {
    public var action: String
    public var target: String
    public var origin: AgentSubtaskOrigin

    public init(action: String, target: String, origin: AgentSubtaskOrigin = .mainLoop) {
        self.action = action
        self.target = target
        self.origin = origin
    }

    /// 界面一行：`[subtask S1 @3] click:File>Save` / `[main] click:File>Save`。
    public var displayLine: String {
        switch origin {
        case .mainLoop:
            return "[main] \(action):\(target)"
        case .subtask(let id, let step):
            return "[subtask \(id) @\(step)] \(action):\(target)"
        }
    }
}

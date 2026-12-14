import Foundation
import DoyahCore

/// 一次「已提交审批、等待人工决定」的数据任务执行（FR-AI-06）。
///
/// 审批本身复用 `AgentActionGate` / `AgentApproval`（不另造第二套审批机制）；
/// 这里只记住「批准之后还要做什么」：导出产物、记一条执行历史。
///
/// 随查询族搬进本 target：`executeApprovedDataTask(_:)` 的入参就是它（宿主与插件两侧都要看见），
/// 字段一字未改，只是补了 `public`。
public struct PendingDataTaskRun {
    public let task: DataTaskDefinition
    public let plannedAt: Date?
    public let startedAt: Date
    /// 提交审批的那段写语句（批准后原样执行）。
    public let writeSQL: String

    public init(task: DataTaskDefinition, plannedAt: Date?, startedAt: Date, writeSQL: String) {
        self.task = task
        self.plannedAt = plannedAt
        self.startedAt = startedAt
        self.writeSQL = writeSQL
    }
}

/// 本次执行「跑的是哪一段」的摘要：来源名 + 本次语句数 + 脚本里一共几条语句。
///
/// 三个字段都**显式标注类型**：`L(...)` 的实参类型要能被 `Tests/LocalizationFormatArgumentTests`
/// 解析出来（裸的局部变量属于"类型不明"，要去占那份全局预算 —— 那是留给既有欠账的）。
///
/// 随查询族搬进本 target（只有 `executeQuery` 构造它）；来源名由宿主给
/// （`QueryHost.scopeTitle(_:)` —— `ExecutionScope.Source.title` 用 `L(...)`，措辞留在宿主）。
public struct ExecutionScopeSummary: Equatable {
    public var scopeName: String
    public var runningStatements: Int
    public var scriptStatements: Int

    public init(scopeName: String, runningStatements: Int, scriptStatements: Int) {
        self.scopeName = scopeName
        self.runningStatements = runningStatements
        self.scriptStatements = scriptStatements
    }

    /// 脚本里还有没跑的语句（要**明说没跑**，不能只跑一条了事）。
    public var skipsStatements: Bool { scriptStatements > runningStatements }
}

import Foundation
import DoyahCore

/// 一条「被高危语句保护拦下、等待用户确认」的执行请求（FR-EXEC-16）。
///
/// 随查询族搬进本 target（`DoyahQueryCore`）：它只服务「执行前弹确认、确认后带 bypass 回来」
/// 这一条路，字段一字未改，只是补了 `public`。宿主与视图按同一个名字构造（`App` 侧多一条
/// `import DoyahQueryCore`）。
public struct PendingExecution: Identifiable {
    public let id = UUID()
    public let tabID: UUID
    public let sql: String
    public let decision: ExecutionSafety.Decision
    /// 这一份 SQL 是从「选中片段 / 整篇」哪一段来的。
    /// 用户批准后执行的是**这一份**，Output 里也要照实说这一份的来源，
    /// 不能等到确认回来再从编辑器重新解析一遍（那时候选区可能已经变了）。
    public let source: ExecutionScope.Source

    public init(tabID: UUID, sql: String, decision: ExecutionSafety.Decision, source: ExecutionScope.Source) {
        self.tabID = tabID
        self.sql = sql
        self.decision = decision
        self.source = source
    }

    public var reasons: [String] {
        if case .needsConfirmation(let reasons, _, _) = decision { return reasons }
        return []
    }

    /// 涉事语句（确认弹窗里并排摊开的东西）。
    public var statements: [String] {
        switch decision {
        case .allow:
            return []
        case .needsConfirmation(_, _, let statements), .refused(_, let statements):
            return statements
        }
    }
}

/// 待填参数的执行请求（弹面板用）。
///
/// 原是 `AppState` 的嵌套类型（`AppState.PendingQueryParameters`）：查询族搬走之后它跟着搬，
/// 宿主补一条 `typealias` 让旧读法仍成立。
public struct PendingQueryParameters: Equatable {
    public var tabID: UUID
    /// 抠出运行范围之后、**尚未绑定**的语句。
    public var sql: String

    public init(tabID: UUID, sql: String) {
        self.tabID = tabID
        self.sql = sql
    }

    public var parameters: [SQLParameters.Parameter] { SQLParameters.extract(from: sql) }
}

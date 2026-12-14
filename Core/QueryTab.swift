import Foundation

/// 一个查询页签（编辑器 + 结果 + 输出 / 问题日志 + 回执册）。
///
/// **为什么住在 Core**：查询族 2026-12-14 搬进独立 target `DoyahQueryCore` 之后，
/// 「页签的这次执行状态」两侧都要看得见 —— 宿主（视图 / 工作区）持有 `tabs`，
/// 插件实现「执行 / 取消 / 结果流」。它是**纯值类型**（依赖的 `QueryResult` /
/// `TabLogEntry` / `ExecutionReceiptLog` / `DatabaseObjectRef` / `ConnectionConfig`
/// 全在 Core），所以按工作区页签（`Core/WorkspaceTab.swift`）同一套布局落在这里。
///
/// 字段与两个 `didSet` 从 `App/AppState.swift` **原样搬来，一字未改** —— 只是为跨
/// target 补了 `public`。`statusMessage` / `errorMessage` 的 `didSet` 是 Output / Problem
/// 日志的唯一拦截点（不靠那 70 多处赋值点各自记一遍）。
public struct QueryTab: Identifiable {
    public let id: UUID
    public var title: String
    public var sql: String
    /// 多语句执行时，每个返回结果集的语句对应一个 QueryResult。
    public var results: [QueryResult]
    public var selectedResultIndex: Int
    public var isExecuting: Bool
    /// 这张结果是从哪张表浏览出来的（FR-DATA-06 的跳转要它来判外键）。
    ///
    /// 只由「浏览数据」这类**明确知道表名**的入口写入；手写 SQL 的结果没有它 ——
    /// 靠解析 SQL 猜表名会把跳转指向错表，宁可说"不知道"。
    public var sourceTable: DatabaseObjectRef?

    /// 是否有**可展示的表格结果** —— 决定结果区要不要出现。
    ///
    /// 只认「有列的」结果集：`CREATE TABLE` / `INSERT` 这类没有结果集，它们的交代在
    /// Output / Problem 页签里，硬在结果区摆一张空表只是噪音。
    public var hasTabularResult: Bool {
        results.contains { $0.columnCount > 0 }
    }

    /// 每个结果集的「出处」标签，与 `results` 一一对应（例：`第 2 条语句返回 5 行 × 3 列`）。
    ///
    /// **刻意不写进 Output 日志**：行 × 列 结果表自己就展示了，写进日志会让 Result 与 Output
    /// 两个页签看起来重复。它作为结果集的出处，挂在 Result 页签的表头。
    /// 注意没有 `didSet` —— 这正是它不进日志的原因。
    public var resultSummaries: [String] = []

    /// 执行输出日志（下方面板 Output 页签）。
    ///
    /// 用 `didSet` 在**模型层**拦截，而不是去改那 70 多处赋值点：
    /// 那些地方遍布 AppState（执行 / 导出 / 建库 / 权限 / 数据任务…），逐个改必漏。
    /// 追加规则本身在 `Core/TabLog.swift` 里，是可单测的纯函数。
    public var outputLog: [TabLogEntry] = []

    /// 问题日志（下方面板 Problem 页签）：执行错误与语法检查失败、告警。
    public var problemLog: [TabLogEntry] = []

    /// **执行回执册**（`FR-STD-DB-TASK-003`）：每次执行（成功 / 失败 / 被拦下 / 取消）留一条，
    /// 挂在页签上 —— 回执回答的是「我刚才那一跑发生了什么」，跨页签混在一起就答不出「哪一跑」。
    /// 与 Output 日志分工：Output 是**过程流水**（每次执行清空重来），回执是**审计读数**
    /// （四项读数 + 执行时刻，可复制 / 导出，且构造时已脱敏）。
    public var receiptLog = ExecutionReceiptLog()

    public var statusMessage: String {
        didSet { outputLog = TabLog.appended(outputLog, message: statusMessage, severity: .info) }
    }

    public var errorMessage: String? {
        didSet {
            guard let errorMessage else { return }
            problemLog = TabLog.appended(problemLog, message: errorMessage, severity: .error)
        }
    }

    /// 「检查」按钮的结果（服务器端 EXPLAIN 校验）。赋值顺序上 `syntaxCheckFailed` 先于本字段。
    public var syntaxCheckMessage: String? {
        didSet {
            guard let syntaxCheckMessage else { return }
            problemLog = TabLog.appended(
                problemLog,
                message: syntaxCheckMessage,
                severity: syntaxCheckFailed ? .error : .info
            )
        }
    }

    public var syntaxCheckFailed: Bool
    /// 最近一次执行使用的连接；切换左侧连接后仍可正确取消本页签的查询。
    public var connectionID: ConnectionConfig.ID?
    /// 最近一次执行使用的数据库（同一连接可浏览 / 执行在不同库上）。
    public var database: String?
    /// 关联的磁盘文件（由「打开文件」或「另存为」设置）。
    public var fileURL: URL?
    /// 相对上次保存是否有改动（仅文件页签展示圆点）。
    public var isDirty: Bool

    public init(
        id: UUID = UUID(),
        title: String,
        sql: String = "",
        results: [QueryResult] = [],
        isExecuting: Bool = false,
        statusMessage: String = "",
        errorMessage: String? = nil,
        syntaxCheckMessage: String? = nil,
        syntaxCheckFailed: Bool = false,
        connectionID: ConnectionConfig.ID? = nil,
        database: String? = nil,
        fileURL: URL? = nil,
        isDirty: Bool = false
    ) {
        self.id = id
        self.title = title
        self.sql = sql
        self.results = results
        self.selectedResultIndex = 0
        self.isExecuting = isExecuting
        self.statusMessage = statusMessage
        self.errorMessage = errorMessage
        self.syntaxCheckMessage = syntaxCheckMessage
        self.syntaxCheckFailed = syntaxCheckFailed
        self.connectionID = connectionID
        self.database = database
        self.fileURL = fileURL
        self.isDirty = isDirty
    }

    public var result: QueryResult? {
        guard results.indices.contains(selectedResultIndex) else { return nil }
        return results[selectedResultIndex]
    }
}

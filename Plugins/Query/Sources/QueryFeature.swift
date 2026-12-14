import Combine
import Foundation
import DoyahCore

/// 宿主（`AppState`）要替查询族做的事（**方向：查询族 ⇒ 宿主**，只在需要宿主能力时回调）。
///
/// 与连接族 / 待办族 / 导出族 / 元数据族同一套手法：用协议而不是把 `AppState` 传进来 ——
/// 传具体类等于把宿主又焊死在插件里。这张表就是「这一族到底向宿主借了什么」的完整清单：
/// 连接与服务、页签与工作区、编辑器选区、事务表、回执册、状态栏 / 错误条、归档目录、文案与错误措辞。
///
/// 四条**刻意**的取舍（都是「跨 target 之后才知道疼」的地方）：
/// · `reportStatus` / `reportError` / `text` / `errorText` 四条**已经由 `AppState` 按
///   `ConnectionHost` 实现过一次**（`App/Features/Connection/AppState+Connection.swift`）——
///   协议里再声明同样的形状只会有这一份实现（`reportStatus` 写的就是宿主那两格
///   `statusMessage` / `errorMessage`，它们的 `didSet` 要把日志记进页签）。
/// · 页签是宿主概念（`QueryTab` 带结果 / 日志 / 回执册）。它本身是**纯值类型**，已随这一族
///   搬进 `Core/QueryTab.swift`（两侧都要看见），所以这里直接借 `[QueryTab]` 与
///   `updateTab(_:_:)` —— 保留宿主那份「按字段就地改」的语义（`statusMessage` 的 `didSet`
///   只能在这里生效），而不是发明一套「补丁对象」。
/// · 事务表按「连接 + 库」归属、住在宿主（连接族换连接时要结算它）⇒ 只借「取一份 / 写回一份」
///   两个窄口，插件不必认识 `AppState.ServiceKey`。
/// · 维护任务（`maintenanceReview` / `maintenanceMessage` / `maintenanceIsRunning`）**不是查询族独占**：
///   `reviewMaintenancePlan` 与笔记侧的诊断落笔也写它们 ⇒ 三格留宿主，这一族只借读写。
@MainActor
public protocol QueryHost: AnyObject {

    // MARK: - 连接 / 目标库

    /// 全部连接（历史归档要按 id 回查配置）。
    var connections: [ConnectionConfig] { get }
    /// 当前选中的连接（这一族所有动作的身份来源）。
    var selectedConnection: ConnectionConfig? { get }
    /// 「上次选中的连接」（保存的查询在页签没绑连接时沿用）。
    var selectedConnectionID: ConnectionConfig.ID? { get set }
    /// 上下文栏选中的库。
    var selectedDatabase: String? { get set }
    /// 已经取到的服务器读数（慢查询排行要用主版本选列名）。
    var serverInfos: [UUID: ServerInfo] { get }
    /// 当前查询目标数据库（上下文栏优先，否则连接配置里那个）。
    func queryDatabase(for configuration: ConnectionConfig) -> String
    /// 服务器读数里的当前库名（元数据族的唯一出处）。
    func currentDatabaseName(for configuration: ConnectionConfig) -> String
    /// 某个页签最近一次执行的连接配置。
    func connection(for tab: QueryTab) -> ConnectionConfig?
    /// 隧道断了要**指明是隧道问题**（归因与措辞都在宿主，判据在 `SSHTunnelDiagnosis`）。
    func tunnelAwareMessage(_ message: String, configuration: ConnectionConfig) -> String

    // MARK: - 页签 / 工作区

    var tabs: [QueryTab] { get set }
    var selectedTab: QueryTab? { get }
    /// 当前要作用的那个页签（选中项；选中项不在了就退回最后一个 —— 口径在宿主）。
    var activeQueryTab: QueryTab? { get }
    var selectedTabID: UUID? { get set }
    /// 按字段就地改一个页签（`false` = 这个页签已经不在）。
    @discardableResult
    func updateTab(_ tabID: UUID, _ body: (inout QueryTab) -> Void) -> Bool
    /// 执行前的**提交点**：把编辑器缓冲里的草稿交回权威副本 `tab.sql`。
    func commitEditorDraft(for tabID: UUID)
    /// 新建查询页签的编号（生成器在宿主：启动时第一个页签也要用它）。
    func nextTabNumber() -> Int
    /// 活动栏切换（新建查询要先落到数据库段）。
    func selectActivityItem(_ item: ActivityBarItem)

    // MARK: - 编辑器（宿主概念）

    /// **用户眼里高亮的那一段**（编辑器缓冲在宿主里；判定与留痕都在宿主）。
    func selectionForExecution(tabID: UUID) -> NSRange?
    /// 上一次「缓存记录 ≠ 实际选区」的读数（`selectionForExecution` 顺带算出来）。
    var selectionMismatch: (recorded: NSRange, live: NSRange)? { get }
    /// 格式化当前页签（编辑器命令中心在宿主里）。
    func formatQuery(tabID: UUID)

    // MARK: - 服务 / 事务

    func ensureService(for configuration: ConnectionConfig, database: String?) async throws -> any DatabaseService
    /// 已经缓存的连接（取消语句要**定向**把它下发到同一个服务上；没有就是没连上）。
    func cachedService(connectionID: UUID, database: String) -> (any DatabaseService)?
    func transactionSession(connectionID: UUID, database: String) -> TransactionSession
    func setTransactionSession(_ session: TransactionSession, connectionID: UUID, database: String)
    /// 事务拒绝的那句人话（措辞在宿主，规则在 Core `TransactionRefusal`）。
    func transactionRefusalMessage(_ refusal: TransactionRefusal) -> String
    /// 当前生效的执行安全策略（连接外观 × Safe Mode × 只读，口径在元数据族）。
    var executionSafetyPolicy: ExecutionSafetyPolicy { get }

    // MARK: - 状态栏 / 回执 / 文案

    func reportStatus(_ text: String)
    func reportError(_ text: String)
    /// 记一条执行回执（**唯一写入口**在宿主：六处出口共用一份字段清单）。
    func recordReceipt(
        for tabID: UUID,
        configuration: ConnectionConfig,
        database: String,
        sql: String,
        scopeTitle: String,
        statementCount: Int,
        outcome: ExecutionOutcome,
        affectedRows: Int?,
        results: ExecutionReceipt.ResultReading,
        executedAt: Date,
        duration: TimeInterval,
        errorText: String?
    )
    /// 判定不出可执行内容时的可读提示。
    func message(forRunScopeIssue issue: ExecutionScope.Issue) -> String
    /// 「跑的是哪一段」的来源名（`ExecutionScope.Source.title` 用 `L(...)`，措辞归宿主）。
    func scopeTitle(_ source: ExecutionScope.Source) -> String
    /// 留一行启动日志（宿主管落点与淘汰，插件只管说）。
    func logLine(_ text: String)
    /// 取一条本地化文案。**插件不许自己 `L(...)`**：语言表与 `LocalizationManager` 是宿主基础设施。
    func text(_ key: LKey, _ arguments: [CVarArg]) -> String
    /// 把错误翻成人话（口径在宿主的 `ErrorPresenter`，它自己会取当前语言）。
    func errorText(for error: Error) -> String

    // MARK: - 归档 / 记忆索引（宿主那一半）

    /// 把一次执行写进当天归档（策略判定 + 写盘 + 留痕都在宿主）。
    func archiveExecutedSQL(
        sql: String,
        configuration: ConnectionConfig,
        database: String?,
        duration: TimeInterval,
        affectedRows: Int?,
        succeeded: Bool,
        note: String?
    )
    /// 打开归档的 `queries/` 目录，并把授权范围交回调用方释放。
    func openQueriesDirectory() async throws -> (url: URL, grant: DirectoryGrant?)?
    /// 「已归档到 …（当天 N 条）」那一句的**唯一生产点**。
    func reportArchived(directory: URL, count: Int)

    // MARK: - 别的族借用（状态在那一族 / 宿主，这一族只调一次）

    /// 停止导入：只在**批次之间**生效（导入面板与任务都归元数据族）。
    func cancelImportTask()
    /// 沙箱构建判定（维护任务里「起外部程序」那一档要它）。
    var isSandboxedBuild: Bool { get }
    var maintenanceReview: MaintenancePlanReview? { get set }
    var maintenanceMessage: String? { get set }
    var maintenanceIsRunning: Bool { get set }
    /// 执行一条已获批的任务写入（Agent 侧的闸门与留痕都在宿主）。
    func executeApprovedAgentAction(_ sql: String) async throws -> Int?
    func finishApprovedDataTaskRun(_ pending: PendingDataTaskRun, rowsWritten: Int?) async
    func failDataTaskRun(_ pending: PendingDataTaskRun, message: String) async
    /// 「取消当前语句」的下发（会话信号与驱动方言都在宿主）。
    func runSessionCancelSignal(pid: Int) async -> String
    /// 这个页签当前绑定的任务（没有就是 `nil`）。执行前判定读它。
    func boundSQLTask(for tabID: UUID) -> SQLTaskDefinition?
    /// 服务器级对象写操作的安全判定（规则与措辞都在宿主 / 元数据族）。
    func serverObjectSafetyDecision(_ command: ServerObjectCommand) -> ExecutionSafety.Decision
}

/// **查询族**（`DoyahQueryCore`）：执行 / 取消 / 语句拆分 / 结果流 / 历史 / 并行上限。
///
/// 这一族原先长在 `AppState` 上（`extension AppState`，46 个函数 / 1,185 行，状态散在宿主
/// 类体六处）；本片把它搬成**独立对象**：查询族独占的 9 个状态由它自己声明与持有，宿主只留
/// 一个引用 + 一个 `QueryHost`，其余状态（工作区页签 / 事务表 / 维护任务）按协议借。
///
/// 为什么搬它：它是产品的热路径 —— 一次执行要同时改页签的六七格、写回执、写历史、重建记忆索引，
/// 从前这些全挤在宿主的类体里，「这次执行到底动了哪些状态」没人能一眼说清。搬完之后
/// 「查询这一族有哪些状态」就在本文件里，执行路径的函数行数也受同一套棘轮管着。
@MainActor
public final class QueryFeature: ObservableObject {

    // MARK: - 宿主

    /// 宿主（弱引用：宿主持有本对象，本对象不许反过来持有宿主）。
    public weak var host: (any QueryHost)?

    /// 文案出口（装配时由宿主从 `textResolver` 挂进来，与 `host` 同一处赋值）。
    ///
    /// 为什么单独一格、而不是走 `host.text(...)`：`Task.detached` 与后台重建索引那条路
    /// 不该为了取一句文案去 `await` 主线程隔离的宿主方法。宿主交进来的本来就是全局 `L(...)`
    /// （只读语言表、线程安全），原样跨线程可读即可 ⇒ `nonisolated(unsafe)`：装配期写一次、
    /// 运行期只读，不存在并发写。
    public nonisolated(unsafe) var textProvider: @Sendable (LKey, [CVarArg]) -> String = { _, _ in "" }

    /// 插件内的本地化入口：只把宿主那一个闭包包一层。
    ///
    /// 为什么保留 `L(...)` 这个形状：`Tests/LocalizationFormatArgumentTests` 按源码树认
    /// 「`.key` + 实参」的配对，换成 `provider(.key, [x])` 那种写法，判据一处也认不出，
    /// 占位符台账当场变「陈旧」—— 覆盖会悄悄少掉。
    ///
    /// 为什么不是 `private`：42 个操作在**另外四个文件**的 extension 里（类型与操作分文件，
    /// 好让「状态在哪」一眼可见）—— `private` 只到本文件。
    nonisolated func L(_ key: LKey, _ arguments: CVarArg...) -> String {
        textProvider(key, arguments)
    }

    public init() {}

    // MARK: - 状态（唯一持有者）

    /// 查询历史（`DR-02` 持久化：**本机数据库 / 本地 only / 上限 500 条或 90 天 · 可清空 + 单条删**）。
    ///
    /// 内存这一份是门面 `QueryHistoryStore` 的**回读镜像**：写入 / 清空 / 启动加载都走它，
    /// 上限也在它那一处裁 —— 这里不再自己 `removeLast`（两处各裁一次就会各说各话）。
    @Published public var queryHistory: [QueryHistory] = []

    /// 保存的查询片段（书签）。与可执行任务定义（`AppState.sqlTasks`）分开两份。
    @Published public var savedQueries: [SavedQuery] = []

    /// 是否把执行过的 SQL 自动归档成当天的 `.sql` 文件（默认关闭，需先选目录）。
    @Published public var isSQLArchiveEnabled: Bool =
        UserDefaults.standard.object(forKey: "sqlArchive.enabled") as? Bool ?? false {
        didSet { UserDefaults.standard.set(isSQLArchiveEnabled, forKey: "sqlArchive.enabled") }
    }

    /// 查询记忆索引（FR-AI-13 S2）：**纯派生缓存**，事实源始终是归档 `.sql` 文件。
    ///
    /// 删掉重建即可、不丢任何数据 —— 所以这里不需要任何持久化，也不必为它做迁移。
    @Published public var queryMemoryIndex = QueryMemory.Index()

    /// 索引正在后台重建：避免一次执行后又触发一次重建（同一条 SQL 只该索引一遍）。
    var isBuildingQueryMemoryIndex = false

    /// **挂在界面上的那一个（清空 / 删除）请求**（`nil` = 没有待确认的动作）。
    ///
    /// 规则（动作与顺序、文案键）在 Core `QueryHistoryRemovalPrompt` —— **唯一出处**；
    /// 这里只做搬运。判据：挂请求这一步**库一个字节不动**，直到 `confirmHistoryRemoval()`。
    @Published public var pendingHistoryRemoval: QueryHistoryRemovalRequest?

    /// 被拦下、等待确认的执行请求；`nil` 表示没有待确认项。
    @Published public var pendingExecution: PendingExecution?

    /// 待填参数的执行请求（弹面板用）。
    @Published public var pendingQueryParameters: PendingQueryParameters?
    @Published public var isQueryParameterSheetPresented = false
    /// 参数绑定失败时面板上就地显示的那一句。
    @Published public var queryParameterError: String?

    /// 每次执行的那个可取消句柄（「停止」按页签定向取消它）。
    var executionTasks: [UUID: Task<Void, Never>] = [:]
    /// 每个页签当前这次执行的句柄：停止按钮据此**定向取消**，
    /// 而不是把同库另一个页签正在跑的语句一起干掉（R-30）。
    var executionHandles: [UUID: ExecutionHandle] = [:]

    /// 查询历史的落盘门面（`DR-02` 持久化 · 队列 `HIST-1`）—— **写入 / 清空 / 单条删 /
    /// 启动加载的唯一入口**。内存里的 `queryHistory` 只是它的回读镜像；
    /// 「500 条 / 90 天」的上限在门面 `QueryHistoryStore.prune` 那一处裁（这里不自己截断）。
    public let queryHistoryStore = QueryHistoryStore.defaultStore()
    /// 保存的查询片段的落盘门面。
    public let savedQueryStore = SavedQueryStore.shared
    /// 归档写入串行化：两次执行几乎同时结束时不至于互相覆盖。
    public let sqlArchiveWriter = SQLArchiveWriter()

    // MARK: - 计算属性

    /// 「清空历史」有没有可清的东西 —— **判据属性唯一出处**（`L-50` ②）。
    ///
    /// `requestClearQueryHistory` 的守卫与历史页签那枚「清空」的 `.disabled` 用的是**同一条判断**；
    /// 视图侧不许再自己写一遍 `queryHistory.isEmpty`（两处各写一遍正是 `L-50` 那一轮抓到的病根）。
    /// 台账：`Scripts/empty-action-button-dispositions.json`（`view-disabled` 档）。
    public var canClearQueryHistory: Bool { !queryHistory.isEmpty }

    // MARK: - 宿主那几格的投影（读 / 写都落到宿主那一份，本对象不另存）

    var connections: [ConnectionConfig] { host?.connections ?? [] }
    var selectedConnection: ConnectionConfig? { host?.selectedConnection }
    var selectedConnectionID: ConnectionConfig.ID? {
        get { host?.selectedConnectionID }
        set { host?.selectedConnectionID = newValue }
    }
    var selectedDatabase: String? {
        get { host?.selectedDatabase }
        set { host?.selectedDatabase = newValue }
    }
    var serverInfos: [UUID: ServerInfo] { host?.serverInfos ?? [:] }
    var tabs: [QueryTab] {
        get { host?.tabs ?? [] }
        set { host?.tabs = newValue }
    }
    var selectedTab: QueryTab? { host?.selectedTab }
    var activeQueryTab: QueryTab? { host?.activeQueryTab }
    var selectedTabID: UUID? {
        get { host?.selectedTabID }
        set { host?.selectedTabID = newValue }
    }

    @discardableResult
    func updateTab(_ tabID: UUID, _ body: (inout QueryTab) -> Void) -> Bool {
        host?.updateTab(tabID, body) ?? false
    }

    func commitEditorDraft(for tabID: UUID) {
        host?.commitEditorDraft(for: tabID)
    }

    func ensureService(for configuration: ConnectionConfig, database: String?) async throws -> any DatabaseService {
        guard let host else { throw AppError.notConnected }
        return try await host.ensureService(for: configuration, database: database)
    }

    func currentDatabaseName(for configuration: ConnectionConfig) -> String {
        host?.currentDatabaseName(for: configuration) ?? configuration.database
    }

    func cachedService(connectionID: UUID, database: String) -> (any DatabaseService)? {
        host?.cachedService(connectionID: connectionID, database: database)
    }

    func transactionSession(connectionID: UUID, database: String) -> TransactionSession {
        host?.transactionSession(connectionID: connectionID, database: database) ?? TransactionSession()
    }

    func setTransactionSession(_ session: TransactionSession, connectionID: UUID, database: String) {
        host?.setTransactionSession(session, connectionID: connectionID, database: database)
    }

    func transactionRefusalMessage(_ refusal: TransactionRefusal) -> String {
        host?.transactionRefusalMessage(refusal) ?? ""
    }

    var executionSafetyPolicy: ExecutionSafetyPolicy {
        host?.executionSafetyPolicy ?? ExecutionSafetyPolicy.policy(for: ConnectionAppearance())
    }

    func boundSQLTask(for tabID: UUID) -> SQLTaskDefinition? {
        host?.boundSQLTask(for: tabID)
    }

    func serverObjectSafetyDecision(_ command: ServerObjectCommand) -> ExecutionSafety.Decision {
        host?.serverObjectSafetyDecision(command) ?? .allow
    }

    func message(forRunScopeIssue issue: ExecutionScope.Issue) -> String {
        host?.message(forRunScopeIssue: issue) ?? ""
    }

    func scopeTitle(_ source: ExecutionScope.Source) -> String {
        host?.scopeTitle(source) ?? ""
    }

    func tunnelAwareMessage(_ message: String, configuration: ConnectionConfig) -> String {
        host?.tunnelAwareMessage(message, configuration: configuration) ?? message
    }

    func recordReceipt(
        for tabID: UUID,
        configuration: ConnectionConfig,
        database: String,
        sql: String,
        scopeTitle: String,
        statementCount: Int,
        outcome: ExecutionOutcome,
        affectedRows: Int?,
        results: ExecutionReceipt.ResultReading,
        executedAt: Date,
        duration: TimeInterval,
        errorText: String?
    ) {
        host?.recordReceipt(
            for: tabID,
            configuration: configuration,
            database: database,
            sql: sql,
            scopeTitle: scopeTitle,
            statementCount: statementCount,
            outcome: outcome,
            affectedRows: affectedRows,
            results: results,
            executedAt: executedAt,
            duration: duration,
            errorText: errorText
        )
    }

    func reportArchived(directory: URL, count: Int) {
        host?.reportArchived(directory: directory, count: count)
    }

    /// 错误的「人话」：宿主那一份 `ErrorPresenter` 口径；宿主不在时退回原串（**不静默吞**）。
    func failureText(_ error: Error) -> String {
        host?.errorText(for: error) ?? error.localizedDescription
    }

    // MARK: - 纯函数（同一条口径两处共用）

    /// 一条 SQL 的**单行摘要**（确认框正文 / 菜单项文案共用一条口径）。
    ///
    /// 换行 / 制表符压成空格、超长截断 —— 两处各写一份迟早一边改了另一边没改。
    public static func historyPreview(_ sql: String, limit: Int = 48) -> String {
        let singleLine = sql
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .split(separator: " ")
            .joined(separator: " ")
        return singleLine.count > limit ? String(singleLine.prefix(limit)) + "…" : singleLine
    }

    /// 语句类型（`query_db` 回灌里那一格）：取首个关键字并大写。
    ///
    /// **只作说明用，不参与任何判定** —— 判定权在 `AgentGuardrail` / `AgentDatabaseTool.plan`，
    /// 这里另立一套就会分叉（R-32 同族：判定只许有一个出处）。
    public static func statementKind(of sql: String) -> String {
        let first = sql.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace || $0 == ";" || $0 == "(" })
            .first ?? ""
        return String(first).uppercased()
    }
}

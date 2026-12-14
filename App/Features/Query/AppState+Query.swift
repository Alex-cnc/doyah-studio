import AppKit
import Combine
import Foundation
import SwiftUI
import DoyahCore
import DoyahQueryCore

// MARK: - 查询（宿主侧的转发与装配）
//
// 状态与操作**已经搬进 `DoyahQueryCore.QueryFeature`**：查询族独占的 9 个状态由它声明，
// 42 个操作由它实现（源码在 `Plugins/Query/Sources/`）。本文件只剩三样东西：
//   ① 转发：让全仓调用点先不用改（`queryHistory` / `savedQueries` / `executeQuery(for:)` / …）；
//   ② 装配：把宿主能力按 `QueryHost` 那张表递给它；
//   ③ 五只**不归查询族**的退出口（下面单独一节）与 `QueryHost` 里那几个窄口适配。
//
// 为什么先转发而不是一次改到位：`newQueryTab` 14 处、`slowQueryRanking` 7 处、`executeQuery` 5 处、
// `queryHistory` 17 处（探针里），分布在视图 / 探针 / 判据里 —— 一次全改会与「状态归属」这一件事
// 绑在同一笔提交里，红了分不清是搬家错还是改名错。下一批专门做改名（`appState.queryHistory`
// ⇒ `appState.queryFeature.queryHistory` + 视图改 `@EnvironmentObject`），改完这些转发一并删掉。
//
// **`bindingXxx` 三枚**：这一族有三处视图走 `$appState.xxx`（`$` 投影搬不走），宿主必须补一个
// 反投影，否则 SwiftUI 当场编译错：
//   · `$appState.isSQLArchiveEnabled`（`App/Views/SQLArchiveSheet.swift` 的 Toggle）
//   · `$appState.isQueryParameterSheetPresented` / `$appState.pendingExecution`（`MainWindow` 的两张 sheet）
extension AppState {

    // MARK: 状态转发（读 / 写都落到插件那一份，宿主不再另存）

    /// 查询历史（`queryHistoryStore` 的回读镜像）。
    var queryHistory: [QueryHistory] {
        get { queryFeature.queryHistory }
        set { queryFeature.queryHistory = newValue }
    }

    /// 保存的查询片段。
    var savedQueries: [SavedQuery] {
        get { queryFeature.savedQueries }
        set { queryFeature.savedQueries = newValue }
    }

    /// 是否把执行过的 SQL 自动归档成当天的 `.sql` 文件。
    var isSQLArchiveEnabled: Bool {
        get { queryFeature.isSQLArchiveEnabled }
        set { queryFeature.isSQLArchiveEnabled = newValue }
    }

    /// 查询记忆索引（纯派生缓存）。
    var queryMemoryIndex: QueryMemory.Index {
        get { queryFeature.queryMemoryIndex }
        set { queryFeature.queryMemoryIndex = newValue }
    }

    /// 挂在界面上的清空 / 删除确认请求。
    var pendingHistoryRemoval: QueryHistoryRemovalRequest? {
        get { queryFeature.pendingHistoryRemoval }
        set { queryFeature.pendingHistoryRemoval = newValue }
    }

    /// 「清空历史」有没有可清的东西（判据属性的唯一出处仍在插件那一份）。
    var canClearQueryHistory: Bool { queryFeature.canClearQueryHistory }

    /// 被拦下、等待确认的执行请求。
    var pendingExecution: PendingExecution? {
        get { queryFeature.pendingExecution }
        set { queryFeature.pendingExecution = newValue }
    }

    /// 待填参数的执行请求。
    var pendingQueryParameters: PendingQueryParameters? {
        get { queryFeature.pendingQueryParameters }
        set { queryFeature.pendingQueryParameters = newValue }
    }

    var isQueryParameterSheetPresented: Bool {
        get { queryFeature.isQueryParameterSheetPresented }
        set { queryFeature.isQueryParameterSheetPresented = newValue }
    }

    var queryParameterError: String? {
        get { queryFeature.queryParameterError }
        set { queryFeature.queryParameterError = newValue }
    }

    /// 归档写入的串行化实例（宿主那半边的执行期归档与插件那半边的手动归档**同一份**，
    /// 两次执行几乎同时结束时不至于互相覆盖）。
    var sqlArchiveWriter: SQLArchiveWriter { queryFeature.sqlArchiveWriter }

    /// 保存的查询片段的落盘门面（启动加载在宿主，读写共用这一份）。
    var savedQueryStore: SavedQueryStore { queryFeature.savedQueryStore }

    // MARK: 视图绑定（`$` 投影只有这三处）

    var bindingIsSQLArchiveEnabled: Binding<Bool> { binding(\.isSQLArchiveEnabled) }
    var bindingPendingExecution: Binding<PendingExecution?> { binding(\.pendingExecution) }
    var bindingIsQueryParameterSheetPresented: Binding<Bool> { binding(\.isQueryParameterSheetPresented) }

    private func binding<T>(_ keyPath: ReferenceWritableKeyPath<AppState, T>) -> Binding<T> {
        Binding(
            get: { self[keyPath: keyPath] },
            set: { self[keyPath: keyPath] = $0 }
        )
    }

    // MARK: 纯函数转发（`AppState.historyPreview` / `AppState.statementKind` 这个读法仍成立）

    static func historyPreview(_ sql: String, limit: Int = 48) -> String {
        QueryFeature.historyPreview(sql, limit: limit)
    }

    static func statementKind(of sql: String) -> String {
        QueryFeature.statementKind(of: sql)
    }

    // MARK: 操作转发（下一批删）

    func cancelPendingExecution() {
        queryFeature.cancelPendingExecution()
    }

    func requestClearQueryHistory() {
        queryFeature.requestClearQueryHistory()
    }

    func clearQueryHistory() async {
        await queryFeature.clearQueryHistory()
    }

    func loadQueryHistory() async {
        await queryFeature.loadQueryHistory()
    }

    func loadHistory(_ entry: QueryHistory, into tabID: UUID) {
        queryFeature.loadHistory(entry, into: tabID)
    }

    func requestDeleteHistory(_ entry: QueryHistory) {
        queryFeature.requestDeleteHistory(entry)
    }

    func cancelHistoryRemoval() {
        queryFeature.cancelHistoryRemoval()
    }

    func confirmHistoryRemoval() async {
        await queryFeature.confirmHistoryRemoval()
    }

    func deleteQueryHistory(id: UUID) async {
        await queryFeature.deleteQueryHistory(id: id)
    }

    func archiveHistoryEntry(_ entry: QueryHistory) {
        queryFeature.archiveHistoryEntry(entry)
    }

    func refreshQueryMemoryIndex() async {
        await queryFeature.refreshQueryMemoryIndex()
    }

    func recordHistory(
        sql: String,
        connectionID: UUID,
        duration: TimeInterval,
        succeeded: Bool,
        affectedRows: Int? = nil,
        note: String? = nil
    ) async {
        await queryFeature.recordHistory(
            sql: sql,
            connectionID: connectionID,
            duration: duration,
            succeeded: succeeded,
            affectedRows: affectedRows,
            note: note
        )
    }

    func alterDatabaseStatements(
        name: String,
        alterations: SQLGenerator.DatabaseAlterations
    ) -> String? {
        queryFeature.alterDatabaseStatements(name: name, alterations: alterations)
    }

    func dropDatabaseStatement(name: String, ifExists: Bool = true) -> String? {
        queryFeature.dropDatabaseStatement(name: name, ifExists: ifExists)
    }

    func privilegeStatement(
        _ change: SQLGenerator.PrivilegeChange,
        revoke: Bool
    ) -> String? {
        queryFeature.privilegeStatement(change, revoke: revoke)
    }

    func runStatementsCountingAffected(
        _ sql: String,
        databaseType: DatabaseType,
        on service: any DatabaseService
    ) async throws -> Int? {
        try await queryFeature.runStatementsCountingAffected(sql, databaseType: databaseType, on: service)
    }

    func executeApprovedDataTask(_ pending: PendingDataTaskRun) async {
        await queryFeature.executeApprovedDataTask(pending)
    }

    func formatActiveQuery() {
        queryFeature.formatActiveQuery()
    }

    func runPendingQueryParameters(
        values: [String: (type: SQLParameters.ValueType, raw: String)]
    ) async {
        await queryFeature.runPendingQueryParameters(values: values)
    }

    func cancelPendingQueryParameters() {
        queryFeature.cancelPendingQueryParameters()
    }

    func cancelSessionStatement(pid: Int) async -> String {
        await queryFeature.cancelSessionStatement(pid: pid)
    }

    /// 逐条执行管理类语句（`ALTER DATABASE` 会被拆成多条）。
    func runStatements(
        _ sql: String,
        databaseType: DatabaseType,
        on service: any DatabaseService
    ) async throws {
        try await queryFeature.runStatements(sql, databaseType: databaseType, on: service)
    }

    func slowQueryRanking(
        sort: SlowQueryReport.Sort = .totalTime,
        limit: Int = 20
    ) async throws -> SlowQueryOutcome {
        try await queryFeature.slowQueryRanking(sort: sort, limit: limit)
    }

    func putSlowQueryInEditor(_ entry: SlowQueryReport.Entry) {
        queryFeature.putSlowQueryInEditor(entry)
    }

    @discardableResult
    func executeServerObjectWrite(
        _ command: ServerObjectCommand,
        bypassingSafetyCheck: Bool = false
    ) async throws -> ServerObjectWriteStart {
        try await queryFeature.executeServerObjectWrite(command, bypassingSafetyCheck: bypassingSafetyCheck)
    }

    func runSingleQuery(_ sql: String, on service: any DatabaseService) async throws -> QueryResult {
        try await queryFeature.runSingleQuery(sql, on: service)
    }

    func suggestedQueryName(for tab: QueryTab) -> String {
        queryFeature.suggestedQueryName(for: tab)
    }

    func saveCurrentQuery(for tabID: UUID, name: String) async {
        await queryFeature.saveCurrentQuery(for: tabID, name: name)
    }

    func loadSavedQuery(_ query: SavedQuery, into tabID: UUID) {
        queryFeature.loadSavedQuery(query, into: tabID)
    }

    func deleteSavedQuery(_ query: SavedQuery) async {
        await queryFeature.deleteSavedQuery(query)
    }

    func newQueryTab() {
        queryFeature.newQueryTab()
    }

    func startQuery(for tabID: UUID) {
        queryFeature.startQuery(for: tabID)
    }

    func executeQuery(
        for tabID: UUID,
        bypassingSafetyCheck: Bool = false,
        sqlOverride: String? = nil,
        runningSource: ExecutionScope.Source? = nil
    ) async {
        await queryFeature.executeQuery(
            for: tabID,
            bypassingSafetyCheck: bypassingSafetyCheck,
            sqlOverride: sqlOverride,
            runningSource: runningSource
        )
    }

    func cancelQuery(for tabID: UUID) async {
        await queryFeature.cancelQuery(for: tabID)
    }

    func runStartupStatements(
        _ statements: [String],
        for configuration: ConnectionConfig,
        on service: any DatabaseService
    ) async {
        await queryFeature.runStartupStatements(statements, for: configuration, on: service)
    }

    func executeApprovedMaintenanceTasks() async {
        await queryFeature.executeApprovedMaintenanceTasks()
    }

    func runDiagnosisQuery(_ sql: String, on service: any DatabaseService) async throws -> [[String?]] {
        try await queryFeature.runDiagnosisQuery(sql, on: service)
    }

    // MARK: 误居本文件的五只退出口（**不归查询族**：状态都在别的族 / 宿主）

    /// 取消未保存关闭：什么都不做，页签留在原地（`pendingCloseTabID` 归工作区）。
    func cancelClosePendingTab() {
        pendingCloseTabID = nil
    }

    /// 退出口（按 ESC / 点框外）：只收掉请求，库一个字节不动（容器删除请求归笔记族）。
    func cancelContainerRemoval() {
        pendingContainerRemoval = nil
    }

    /// 不记了（人按的取消）：一个字节都不落盘（快速记录归笔记族）。
    func cancelQuickCapture() {
        quickCapture.end()
    }

    /// 待办改期框的退出口（草稿归待办族）。
    func cancelReschedule() {
        todoRescheduleDraft = nil
    }

    /// 退出口（按 ESC / 点框外）：只收掉请求，库一个字节不动（容器改名请求归笔记族）。
    func cancelContainerEdit() {
        pendingContainerEdit = nil
        containerEditName = ""
    }

    /// 停止导入：只在**批次之间**生效（`COPY` 是单条语句，驱动不给中途取消的钩子）。
    /// 导入任务本身归元数据族（`MetadataFeature.importTask`），这里直接转过去 ——
    /// **不再经查询族绕一圈**（那会让「导入归元数据」这条归属看起来有两处出口）。
    func cancelTableImport() {
        metadataFeature.importTask?.cancel()
    }

    // MARK: 名字对齐（旧读法仍成立）

    // `AppState.PendingQueryParameters`（`App/Views/QueryParameterSheet.swift`）、
    // `AppState.SlowQueryOutcome`（`App/Views/SlowQueryPanel.swift`）与
    // `AppState.ServerObjectWriteStart`（服务器级对象面板的 `.started` / `.needsConfirmation` 分支）
    // 这三个读法仍成立 —— 类型本身随族搬进了 `DoyahQueryCore`。
    typealias PendingQueryParameters = DoyahQueryCore.PendingQueryParameters
    typealias SlowQueryOutcome = DoyahQueryCore.SlowQueryOutcome
    typealias ServerObjectWriteStart = DoyahQueryCore.ServerObjectWriteStart
}

// MARK: - 宿主能力（查询族向宿主借的那些）

extension AppState: QueryHost {

    // `reportStatus` / `reportError` / `text` / `errorText` / `logLine`
    // **已由 `App/Features/Connection/AppState+Connection.swift` 按 `ConnectionHost` 实现过** ——
    // 协议要同一组形状，实现只留一处（两处各写一遍就是两份措辞来源，迟早一边改一边忘）。
    //
    // 其余成员 —— `connections` / `selectedConnection` / `selectedConnectionID` /
    // `selectedDatabase` / `serverInfos` / `currentDatabaseName(for:)` / `connection(for:)` /
    // `tunnelAwareMessage(_:configuration:)` / `tabs` / `selectedTab` / `activeQueryTab` /
    // `selectedTabID` / `updateTab(_:_:)` / `commitEditorDraft(for:)` / `selectActivityItem(_:)` /
    // `ensureService(for:database:)` / `transactionRefusalMessage(_:)` / `executionSafetyPolicy` /
    // `recordReceipt(…)` / `message(forRunScopeIssue:)` / `archiveExecutedSQL(…)` /
    // `openQueriesDirectory()` / `reportArchived(directory:count:)` / `isSandboxedBuild` /
    // `maintenanceReview` / `maintenanceMessage` / `maintenanceIsRunning` /
    // `executeApprovedAgentAction(_:)` / `finishApprovedDataTaskRun(_:rowsWritten:)` /
    // `failDataTaskRun(_:message:)` / `boundSQLTask(for:)` / `serverObjectSafetyDecision(_:)`
    // **宿主本来就有**，直接满足协议 —— 这里不许再写一遍转发，否则方法转发到自己身上就是无限递归。

    /// 当前查询目标数据库（`MetadataHost` 也按这个名字取 —— 两条协议共用同一份实现）。
    func queryDatabase(for configuration: ConnectionConfig) -> String {
        queryFeature.queryDatabase(for: configuration)
    }

    /// 已经缓存的连接（**取消语句**要定向把它下发到同一个服务上）。
    ///
    /// 服务缓存按 `ServiceKey`（`连接 + 库`）归属，键类型是宿主的嵌套类型 —— 插件不必认识它，
    /// 所以这里只开一个「按两个普通值查一格」的窄口。
    func cachedService(connectionID: UUID, database: String) -> (any DatabaseService)? {
        services[ServiceKey(connectionID: connectionID, database: database)]
    }

    /// 事务表按「连接 + 库」归属、住在宿主（换连接时要结算它）⇒ 插件只借「取一份 / 写回一份」。
    func transactionSession(connectionID: UUID, database: String) -> TransactionSession {
        transactionSessions[ServiceKey(connectionID: connectionID, database: database)] ?? TransactionSession()
    }

    func setTransactionSession(_ session: TransactionSession, connectionID: UUID, database: String) {
        transactionSessions[ServiceKey(connectionID: connectionID, database: database)] = session
    }

    /// 新建查询页签的编号（生成器在宿主：启动时第一个页签也要用它）。
    func nextTabNumber() -> Int {
        tabNumbers.next()
    }

    /// 执行前取「用户眼里高亮的那一段」。
    ///
    /// 编辑器缓冲在宿主里（`EditorCommandCenter`），`NSRange` 是 Foundation 的值 ⇒ 插件只要这一段。
    /// 「缓存记录 ≠ 实际选区」的读数紧跟着算出来，宿主把它记进启动日志（判据看不见的时序只能现场留痕）。
    func selectionForExecution(tabID: UUID) -> NSRange? {
        EditorCommandCenter.shared.selectionForExecution(tabID: tabID)
    }

    var selectionMismatch: (recorded: NSRange, live: NSRange)? {
        EditorCommandCenter.shared.lastSelectionMismatch.map { ($0.recorded, $0.live) }
    }

    /// 格式化一个页签（编辑器命令中心只在宿主里有一份）。
    func formatQuery(tabID: UUID) {
        EditorCommandCenter.shared.send(.format, to: tabID)
    }

    /// 「取消当前语句」的下发（会话信号 + 驱动方言都在宿主）。
    func runSessionCancelSignal(pid: Int) async -> String {
        await runSessionSignal(pid: pid, kind: .cancel)
    }

    /// 停止导入（导入任务归元数据族，宿主直接转过去；`COPY` 是单条语句，只在批次之间生效）。
    func cancelImportTask() {
        cancelTableImport()
    }

    /// 「跑的是哪一段」的来源名（`ExecutionScope.Source.title` 用 `L(...)`，措辞归宿主）。
    func scopeTitle(_ source: ExecutionScope.Source) -> String {
        source.title
    }
}

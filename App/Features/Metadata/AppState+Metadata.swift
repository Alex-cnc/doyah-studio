import Foundation
import DoyahCore
import DoyahMetadataCore

// MARK: - 元数据（宿主侧的转发与装配）
//
// 状态与操作**已经搬进 `DoyahMetadataCore.MetadataFeature`**：14 个状态由它声明，42 个操作由它实现
// （源码在 `Plugins/Metadata/Sources/`）。本文件只剩三样东西：
//   ① 转发：让全仓调用点先不用改（`metadataRevision` / `dataTaskRuns` / `importError` /
//      `exportTable(_:format:)` / `loadDatabases()` / …）；
//   ② 装配：把宿主能力按 `MetadataHost` 那张表递给它；
//   ③ 页签投影：`QueryTab` 是宿主概念，出了 target 看不见 ⇒ 一处转换成 `MetadataTab`。
//
// 为什么先转发而不是一次改到位：`metadataRevision` 12 处、`diskChangedTabIDs` 6 处、
// `tableExportSummary` 4 处，分布在视图 / 探针 / 判据里 —— 一次全改会与「状态归属」这一件事
// 绑在同一笔提交里，红了分不清是搬家错还是改名错。下一批专门做改名（`appState.metadataRevision`
// ⇒ `appState.metadataFeature.metadataRevision` + 视图改 `@EnvironmentObject`），改完这些转发一并删掉。
//
// **没有 `bindingXxx`**：这一族的状态没有任何一处走 `$appState.xxx`
// （`grep -rn '$appState\.\(metadataRevision\|dataTaskRuns\|importError\|importMessage\|tableExportSummary\|diskChangedTabIDs\)'`
// 实测 0 处）—— 视图里都是只读或直接赋值，不需要待办族那套 `binding(...)` 反投影。
// 真要用时会以编译错立刻出现，不会静默。
extension AppState {

    // MARK: 状态转发（读 / 写都落到插件那一份，宿主不再另存）

    /// 对象树刷新令牌。
    var metadataRevision: Int {
        get { metadataFeature.metadataRevision }
        set { metadataFeature.metadataRevision = newValue }
    }

    /// 正在读外键的那些表。
    var loadingForeignKeyTables: Set<String> {
        get { metadataFeature.loadingForeignKeyTables }
        set { metadataFeature.loadingForeignKeyTables = newValue }
    }

    /// 数据任务执行历史。
    var dataTaskRuns: [TaskRunRecord] {
        get { metadataFeature.dataTaskRuns }
        set { metadataFeature.dataTaskRuns = newValue }
    }

    /// 数据任务面板内的错误。
    var dataTaskError: String? {
        get { metadataFeature.dataTaskError }
        set { metadataFeature.dataTaskError = newValue }
    }

    /// 执行历史的落点（只读转发：Core 的 actor 一个进程一份）。
    var dataTaskStore: DataTaskStore { metadataFeature.dataTaskStore }

    /// 上次成功执行时刻（调度器判重依据）。
    var dataTaskLastSuccessfulRuns: [UUID: Date] {
        get { metadataFeature.dataTaskLastSuccessfulRuns }
        set { metadataFeature.dataTaskLastSuccessfulRuns = newValue }
    }

    /// 整表 / 整库导出的小结。
    var tableExportSummary: TableExportSummary? {
        get { metadataFeature.tableExportSummary }
        set { metadataFeature.tableExportSummary = newValue }
    }

    /// 导入的错误 / 提示 / 句柄 / 探针缝。
    var importError: String? {
        get { metadataFeature.importError }
        set { metadataFeature.importError = newValue }
    }

    var importMessage: String? {
        get { metadataFeature.importMessage }
        set { metadataFeature.importMessage = newValue }
    }

    var importTask: Task<Void, Never>? {
        get { metadataFeature.importTask }
        set { metadataFeature.importTask = newValue }
    }

    var importServiceOverride: (any DatabaseService)? {
        get { metadataFeature.importServiceOverride }
        set { metadataFeature.importServiceOverride = newValue }
    }

    /// 磁盘已变、但页签里有未保存改动的那些页签。
    var diskChangedTabIDs: Set<UUID> {
        get { metadataFeature.diskChangedTabIDs }
        set { metadataFeature.diskChangedTabIDs = newValue }
    }

    // MARK: 操作转发（下一批删）

    func reloadLicense() {
        metadataFeature.reloadLicense()
    }

    func tableStructure(of object: DatabaseObject) async throws -> [TableColumnDefinition] {
        try await metadataFeature.tableStructure(of: object)
    }

    func tableExtras(
        of object: DatabaseObject
    ) async throws -> (indexes: [TableIndexInfo], constraints: [TableConstraintInfo]) {
        try await metadataFeature.tableExtras(of: object)
    }

    func alterTable(_ object: DatabaseObject, changeSet: TableDesignChangeSet) async -> Bool {
        await metadataFeature.alterTable(object, changeSet: changeSet)
    }

    func createTable(
        named rawName: String,
        schema: String?,
        columns: [TableColumnDefinition],
        extras: TableDesignChangeSet? = nil
    ) async -> Bool {
        await metadataFeature.createTable(named: rawName, schema: schema, columns: columns, extras: extras)
    }

    func streamTable(
        _ table: String,
        schema: String?,
        to url: URL,
        format: ResultExportFormat,
        dialect: any SQLDialect,
        service: any DatabaseService,
        onProgress: (Int, Int) -> Void
    ) async throws -> Int {
        try await metadataFeature.streamTable(
            table,
            schema: schema,
            to: url,
            format: format,
            dialect: dialect,
            service: service,
            onProgress: onProgress
        )
    }

    func exportTable(_ object: DatabaseObject, format: ResultExportFormat) async {
        await metadataFeature.exportTable(object, format: format)
    }

    func exportDatabase(_ object: DatabaseObject, format: ResultExportFormat) async {
        await metadataFeature.exportDatabase(object, format: format)
    }

    func streamDatabase(
        plan: TableExport.DatabasePlan,
        directory: URL,
        format: ResultExportFormat,
        dialect: any SQLDialect,
        service: any DatabaseService,
        onProgress: (Int, Int, String, Int) -> Void = { _, _, _, _ in }
    ) async -> TableExport.Ledger {
        await metadataFeature.streamDatabase(
            plan: plan,
            directory: directory,
            format: format,
            dialect: dialect,
            service: service,
            onProgress: onProgress
        )
    }

    func tableExportLabels() -> TableExport.Labels {
        metadataFeature.tableExportLabels()
    }

    func connectObjectTree() async {
        await metadataFeature.connectObjectTree()
    }

    func disconnectObjectTree() async {
        await metadataFeature.disconnectObjectTree()
    }

    func refreshDatabaseCreationPermission() async {
        await metadataFeature.refreshDatabaseCreationPermission()
    }

    @discardableResult
    func createDatabase(named rawName: String) async -> Bool {
        await metadataFeature.createDatabase(named: rawName)
    }

    @discardableResult
    func alterDatabase(
        name: String,
        alterations: SQLGenerator.DatabaseAlterations
    ) async -> Bool {
        await metadataFeature.alterDatabase(name: name, alterations: alterations)
    }

    @discardableResult
    func dropDatabase(name: String) async -> Bool {
        await metadataFeature.dropDatabase(name: name)
    }

    func dropDatabaseFailureReason(_ error: Error) -> String {
        metadataFeature.dropDatabaseFailureReason(error)
    }

    func loadObjectPrivileges(role rawRole: String) async throws -> [ObjectPrivilege] {
        try await metadataFeature.loadObjectPrivileges(role: rawRole)
    }

    @discardableResult
    func applyPrivilegeChange(
        _ change: SQLGenerator.PrivilegeChange,
        revoke: Bool
    ) async -> Bool {
        await metadataFeature.applyPrivilegeChange(change, revoke: revoke)
    }

    func reloadDataTaskRuns() async {
        await metadataFeature.reloadDataTaskRuns()
    }

    func columnSpecs(for object: DatabaseObject) async throws -> [ColumnMeta] {
        try await metadataFeature.columnSpecs(for: object)
    }

    func performTreeAction(_ action: ObjectTreeAction, on object: DatabaseObject) async {
        await metadataFeature.performTreeAction(action, on: object)
    }

    func paletteTreeObject(where isEligible: (DatabaseObject) -> Bool) -> DatabaseObject? {
        metadataFeature.paletteTreeObject(where: isEligible)
    }

    func prepareObjectTreePanel() -> Bool {
        metadataFeature.prepareObjectTreePanel()
    }

    func focusObjectTreeSidebar() {
        metadataFeature.focusObjectTreeSidebar()
    }

    func tableImportPlan(
        table: String,
        schema: String?,
        sourceHeader: [String],
        hasHeader: Bool = true
    ) async throws -> TableImport.Plan {
        try await metadataFeature.tableImportPlan(
            table: table,
            schema: schema,
            sourceHeader: sourceHeader,
            hasHeader: hasHeader
        )
    }

    func tableImportSafetyDecision(_ request: TableImportRequest) -> ExecutionSafety.Decision {
        metadataFeature.tableImportSafetyDecision(request)
    }

    @discardableResult
    func startTableImport(_ request: TableImportRequest) -> TableImportStart {
        metadataFeature.startTableImport(request)
    }

    func databaseStats(limit: Int = 20) async throws -> DatabaseStats.Report {
        try await metadataFeature.databaseStats(limit: limit)
    }

    func serverObjectSections(limit: Int = ServerObjects.defaultLimit) async throws -> [ServerObjectSection] {
        try await metadataFeature.serverObjectSections(limit: limit)
    }

    func serverObjectWritePlan(_ request: ServerObjectRequest) throws -> ServerObjectWritePlan {
        try metadataFeature.serverObjectWritePlan(request)
    }

    func serverObjectSafetyDecision(_ command: ServerObjectCommand) -> ExecutionSafety.Decision {
        metadataFeature.serverObjectSafetyDecision(command)
    }

    func jumpableColumns(for table: DatabaseObjectRef?) -> Set<String>? {
        metadataFeature.jumpableColumns(for: table)
    }

    func ensureForeignKeyColumns(for table: DatabaseObjectRef) async {
        await metadataFeature.ensureForeignKeyColumns(for: table)
    }

    func columnTypeName(schema: String?, table: String, column: String) async -> String {
        await metadataFeature.columnTypeName(schema: schema, table: table, column: column)
    }

    func schemaSnapshot(
        connectionID: UUID,
        database: String,
        schema: String
    ) async throws -> SchemaSnapshot {
        try await metadataFeature.schemaSnapshot(connectionID: connectionID, database: database, schema: schema)
    }

    func schemaDiffPlan(
        sourceConnectionID: UUID,
        sourceDatabase: String,
        targetConnectionID: UUID,
        targetDatabase: String,
        schema: String,
        allowsDrop: Bool
    ) async throws -> SchemaSyncPlan {
        try await metadataFeature.schemaDiffPlan(
            sourceConnectionID: sourceConnectionID,
            sourceDatabase: sourceDatabase,
            targetConnectionID: targetConnectionID,
            targetDatabase: targetDatabase,
            schema: schema,
            allowsDrop: allowsDrop
        )
    }

    func currentDatabaseName(for configuration: ConnectionConfig) -> String {
        metadataFeature.currentDatabaseName(for: configuration)
    }

    func loadDatabases() async {
        await metadataFeature.loadDatabases()
    }

    func reloadTab(at index: Int, force: Bool) {
        metadataFeature.reloadTab(at: index, force: force)
    }

    func reloadTabFromDisk(id: UUID) {
        metadataFeature.reloadTabFromDisk(id: id)
    }
}

// MARK: - 宿主能力（元数据族向宿主借的那些）

extension AppState: MetadataHost {

    // `reportStatus` / `reportError` / `text` / `errorText` 四条**已经由
    // `App/Features/Connection/AppState+Connection.swift` 按 `ConnectionHost` 实现过** ——
    // 协议要同一组形状，实现只留一处（两处各写一遍就是两份措辞来源，迟早一边改一边忘）。
    // 这一族只借 `errorText(for:)`：状态与错误它直接写 `statusMessage` / `errorMessage` 那两格
    // （宿主的 `didSet` 要把它们记进页签日志，绕开就等于把那两行日志丢了）；文案走装配时交给
    // 插件的 `textProvider`（`nonisolated`：`TableExport.Labels` 的回调是 `@Sendable` 的）。
    //
    // 其余成员 —— `selectedConnection` / `connections` / `serverInfos` / `selectedDatabase` /
    // `selectedTreeObject` / `statusMessage` / `errorMessage` / `licenseLoad` / `uiLanguage` /
    // `previewedDDLScript` / `isSafeModeEnabled` / `isConfirmAllWritesEnabled` / `canCreateDatabase` /
    // `availableDatabases` / `isLoadingDatabases` / `databaseError` / `isImportRunning` /
    // `importProgress` / `importLog` / `appendImportLog` / `foreignKeyColumns` / `ensureService` /
    // `invalidateService` / `makeMetadataService` / `runSingleQuery` / `runStatements` /
    // `runTakingLastResultSet` / `queryDatabase` / `captureSnapshot` / `foreignKeyEdges` /
    // `alterDatabaseStatements` / `dropDatabaseStatement` / `privilegeStatement` / `openObjectDDL` /
    // `openSQLInNewTab` / `selectActivityItem` / `ensureActivitySelectionVisible` /
    // `applyConnectionState` / `exportCandidates`
    // **宿主本来就有**，直接满足协议 —— 这里不许再写一遍转发，否则方法转发到自己身上就是无限递归。

    /// 页签投影：这一族只认「正文 / 落盘位置 / 脏标记」，`QueryTab` 的其余部分它看不见。
    var metadataTabs: [MetadataTab] {
        tabs.map {
            MetadataTab(id: $0.id, fileURL: $0.fileURL, sql: $0.sql, isDirty: $0.isDirty)
        }
    }

    /// 把重载后的正文写回宿主那一份（只改正文与脏标记，别的字段归宿主）。
    func rewriteTab(id: UUID, sql: String, isDirty: Bool) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs[index].sql = sql
        tabs[index].isDirty = isDirty
    }
}

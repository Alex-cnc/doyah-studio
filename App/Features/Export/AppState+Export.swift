import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers
import DoyahCore
import DoyahPlatform
import DoyahExportCore

// MARK: - 导入导出（宿主侧的转发与装配）
//
// 状态与操作**已经搬进 `DoyahExportCore.ExportFeature`**：9 个状态由它声明，16 个操作由它实现。
// 本文件只剩两样东西：
//   ① 转发：让全仓调用点先不用改（`backupRestoreLog` / `egressEntries` / `exportResult(for:format:)` / …）；
//   ② 装配：把宿主能力按 `ExportHost` 那张表递给它。
//
// 为什么先转发而不是一次改到位：`backupRestoreLog` 38 处、`egressEntries` 19 处、`syntheticDataError`
// 12 处，分布在面板 / 探针 / 判据里 —— 一次全改会与「状态归属」这一件事绑在同一笔提交里，
// 红了分不清是搬家错还是改名错。下一批专门做改名（`appState.backupRestoreLog` ⇒
// `appState.exportFeature.backupRestoreLog` + 视图改 `@EnvironmentObject`），改完这些转发一并删掉。
//
// **没有 `bindingXxx`**：这一族的状态没有任何一处走 `$appState.xxx`（备份日志 / 外发读数 / 合成数据
// 错误在视图里都是只读的），所以不需要待办族那套 `binding(...)` 反投影 —— 真要用时再补，
// 缺了它会以编译错的形式立刻出现，不会静默。
extension AppState {

    // MARK: 状态转发（读 / 写都落到插件那一份，宿主不再另存）

    /// 备份 / 恢复的执行日志。
    var backupRestoreLog: [String] {
        get { exportFeature.backupRestoreLog }
        set { exportFeature.backupRestoreLog = newValue }
    }

    /// 备份 / 恢复是否正在执行。
    var isBackupRunning: Bool {
        get { exportFeature.isBackupRunning }
        set { exportFeature.isBackupRunning = newValue }
    }

    /// 外发日志面板的读数。
    var egressEntries: [EgressEntry] {
        get { exportFeature.egressEntries }
        set { exportFeature.egressEntries = newValue }
    }

    var egressMessage: String? {
        get { exportFeature.egressMessage }
        set { exportFeature.egressMessage = newValue }
    }

    var egressError: String? {
        get { exportFeature.egressError }
        set { exportFeature.egressError = newValue }
    }

    /// 合成数据面板上的错误 / 提示。
    var syntheticDataError: String? {
        get { exportFeature.syntheticDataError }
        set { exportFeature.syntheticDataError = newValue }
    }

    /// 外发日志的落点（只读转发：面板刷新 / 清空 / 导出三条路仍从这个名字取）。
    var egressLog: EgressLog { exportFeature.egressLog }

    /// 备份 / 恢复的执行器（探针缝：探针换的是插件那一份，与生产同一条路）。
    var backupRunner: any ExternalProcessRunner {
        get { exportFeature.backupRunner }
        set { exportFeature.backupRunner = newValue }
    }

    /// 回执渲染文案（只读转发）。
    var receiptLabels: ExecutionReceipt.ReceiptLabels { exportFeature.receiptLabels }

    /// 结果导出的两条路径阈值（`AppState.streamingExport…` 这个读法仍成立：判据与 `streamingExportRefusal` 都按它判）。
    static var streamingExportRowThreshold: Int { ExportFeature.streamingExportRowThreshold }
    static var streamingExportPageSize: Int { ExportFeature.streamingExportPageSize }

    // MARK: 操作转发（下一批删）

    func diagnoseBackupTool(_ plan: BackupPlan, password: String?) async -> String? {
        await exportFeature.diagnoseBackupTool(plan, password: password)
    }

    @discardableResult
    func runBackupPlan(_ plan: BackupPlan, password: String?) async -> Int32 {
        await exportFeature.runBackupPlan(plan, password: password)
    }

    func copyReceipt(_ receipt: ExecutionReceipt) {
        exportFeature.copyReceipt(receipt)
    }

    func copyReceipts(for tabID: UUID) {
        exportFeature.copyReceipts(tab: exportTab(for: tabID))
    }

    func exportReceipts(for tabID: UUID) -> Bool {
        exportFeature.exportReceipts(tab: exportTab(for: tabID))
    }

    @discardableResult
    func exportResult(
        for tabID: UUID,
        format: ResultExportFormat,
        encoding: ResultExportEncoding = .utf8
    ) async -> Bool {
        await exportFeature.exportResult(tab: exportTab(for: tabID), format: format, encoding: encoding)
    }

    func exportResultStreaming(
        tab: QueryTab,
        fallbackColumns: [ColumnMeta],
        format: ResultExportFormat,
        url: URL,
        baseName: String,
        encoding: ResultExportEncoding = .utf8
    ) async -> Bool {
        await exportFeature.exportResultStreaming(
            tab: exportTab(from: tab),
            fallbackColumns: fallbackColumns,
            format: format,
            url: url,
            baseName: baseName,
            encoding: encoding
        )
    }

    func exportResultStreaming(
        tab: QueryTab,
        fallbackColumns: [ColumnMeta],
        format: ResultExportFormat,
        url: URL,
        baseName: String,
        encoding: ResultExportEncoding = .utf8,
        dialect: any SQLDialect,
        service: any DatabaseService,
        onReport: ((ResultStreamWriter.Report) -> Void)? = nil
    ) async -> Bool {
        await exportFeature.exportResultStreaming(
            tab: exportTab(from: tab),
            fallbackColumns: fallbackColumns,
            format: format,
            url: url,
            baseName: baseName,
            encoding: encoding,
            dialect: dialect,
            service: service,
            onReport: onReport
        )
    }

    func exportCandidates(for object: DatabaseObject) async throws -> [TableExport.Candidate] {
        try await exportFeature.exportCandidates(for: object)
    }

    func restoreSectionName(_ section: RestoreSection) -> String {
        exportFeature.restoreSectionName(section)
    }

    func exportEgressLog(asCSV: Bool) async -> Bool {
        await exportFeature.exportEgressLog(asCSV: asCSV)
    }

    func exportDataTaskArtifact(_ task: DataTaskDefinition) async throws -> String {
        try await exportFeature.exportDataTaskArtifact(task)
    }

    func exportSyntheticInsert(_ spec: SyntheticTableSpec, rows: [[String?]], overwrite: Bool) {
        exportFeature.exportSyntheticInsert(spec, rows: rows, overwrite: overwrite)
    }

    func dismissConflictCopy(_ copy: CloudConflictCopy) {
        exportFeature.dismissConflictCopy(copy)
    }

    func resolveConflictCopy(_ copy: CloudConflictCopy, newRevision: Int? = nil) {
        exportFeature.resolveConflictCopy(copy, newRevision: newRevision)
    }

    func importVersionRefusedMessage(found: Int, supported: Int) -> String {
        exportFeature.importVersionRefusedMessage(found: found, supported: supported)
    }

    // MARK: 页签 → 插件要的那一份（**宿主概念只在这里转换一次**）

    /// 页签快照：这一族只认 `ExportTab`，`QueryTab` 的其余部分（日志 / 脏标记 / 执行状态）它看不见。
    func exportTab(from tab: QueryTab) -> ExportTab {
        ExportTab(
            id: tab.id,
            sql: tab.sql,
            database: tab.database,
            connectionID: tab.connectionID,
            fileURL: tab.fileURL,
            result: tab.result,
            receiptLog: tab.receiptLog
        )
    }

    /// 按 ID 取页签快照（页签不存在时 `nil`，插件按「没有可导出内容」交代）。
    func exportTab(for tabID: UUID) -> ExportTab? {
        tabs.first(where: { $0.id == tabID }).map { exportTab(from: $0) }
    }
}

// MARK: - 宿主能力（导入导出族向宿主借的那些）

extension AppState: ExportHost {

    // `reportStatus` / `reportError` / `text` / `errorText` 四条**已由
    // `App/Features/Connection/AppState+Connection.swift` 按同一个 `ConnectionHost` 实现过** ——
    // 协议要同一组形状，实现只留一处（两处各写一遍就是两份措辞来源，迟早一边改一边忘）。
    //
    // `selectedConnection` / `connections` / `serverInfos` / `dataTaskDialect` /
    // `queryDatabase(for:)` / `ensureService(for:database:)` / `runTakingLastResultSet(_:service:)` /
    // `loadMetadataChildren(of:)` / `streamingExportRefusal(forConnectionID:sql:)` /
    // `runExternalProcess(executable:arguments:)` / `putReceiptsOnPasteboard(_:count:)` /
    // `writeReceipts(_:to:)` / `reportTabStatus(_:for:)` / `refreshSyncConflicts()`
    // **宿主本来就有**，直接满足协议 —— 这里不许再写一遍转发，否则方法转发到自己身上就是无限递归。

    /// 某个连接 ID 对应的配置：优先精确命中，否则退回当前选中的连接。
    func connection(for connectionID: UUID?) -> ConnectionConfig? {
        connectionFeature.configuration(withID: connectionID) ?? selectedConnection
    }

    /// 本地化口径只有宿主这一处（`LocalizationManager` 还要驱动 AppKit 系统菜单，不搬进插件）。
    ///
    /// 插件那一侧叫 `textResolver`（`nonisolated`）：回执的值格式闭包是 `@Sendable` 的，
    /// 渲染可能在别的线程 —— 全局 `L(...)` 本来就线程安全（只读当前语言表），照原样交出去。
    nonisolated var textResolver: @Sendable (LKey, [CVarArg]) -> String {
        { key, arguments in L(key, arguments) }
    }

    /// 把生成的 SQL 放进新页签（协议那一侧只认「一句话 + 状态」，执行开关归宿主）。
    func insertSQLInNewTab(_ sql: String, status: String?) {
        openSQLInNewTab(sql, status: status)
    }

    /// 冲突副本销账：有会话就走同步服务（状态一起落盘），没有会话就直接改状态文件。
    ///
    /// 为什么这条留在宿主：`cloudSync()` 与 `FileCloudSyncStateStore` 都是宿主的账号 / 同步装配，
    /// 插件那一侧只该知道「这条副本要销账」。
    func resolveSyncConflictCopy(_ copy: CloudConflictCopy, newRevision: Int?) {
        if let service = try? cloudSync() {
            try? service.resolveConflictCopy(copy, newRevision: newRevision)
            return
        }
        let store = FileCloudSyncStateStore()
        guard var state = try? store.load() else { return }
        state.conflicts.removeAll { $0.uid == copy.uid && $0.losing == copy.losing }
        if let newRevision {
            state.revByUID[copy.uid] = max(state.revByUID[copy.uid] ?? 0, newRevision)
        }
        try? store.save(state)
    }
}

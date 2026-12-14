import AppKit
import Foundation
import UniformTypeIdentifiers
import DoyahCore
import DoyahPlatform

// MARK: - 导入导出族的 16 个操作
//
// 这一族原先长在 `AppState` 上（`App/Features/Export/AppState+Export.swift`）；
// 状态与操作一起搬进 `DoyahExportCore` 之后，宿主只剩转发壳（见 `App/Features/Export/AppState+Export.swift`）。
// 搬家的纪律是**只搬不改**：函数体逐行照抄，只有三种改动 ——
//   ① `self.xxx` 的宿主成员改成 `host.xxx`（协议 `ExportHost`）；
//   ② 错误措辞从 `ErrorPresenter.message(for:)` 改成 `host.errorText(for:)`（同一个口径，只是在宿主）；
//   ③ `QueryTab` 改成 `ExportTab`（宿主概念，出了 target 看不见）。
extension ExportFeature {

    // MARK: - 备份 / 恢复

    /// 前置诊断（工具与服务器主版本不兼容时给出「为什么 + 怎么办」）。
    public func diagnoseBackupTool(_ plan: BackupPlan, password: String?) async -> String? {
        guard let host else { return nil }
        // 工具版本：跑一次 `--version` 并解析（Core 已有解析器，不重复实现）
        var toolVersion: DatabaseVersion?
        if let arguments = plan.arguments {
            let versionArguments = [arguments[0], "--version"]
            let output = await host.runExternalProcess(executable: versionArguments[0], arguments: Array(versionArguments.dropFirst()))
            toolVersion = BackupToolCheck.parseToolVersion(output)
        }
        // 服务器版本：用当前连接已经取到的那份（`serverInfos`），**不再建新连接**；
        // 解析交给方言层（各家的版本串写法不同，解析规则只有一处）
        let serverVersion = host.selectedConnection.flatMap { configuration in
            host.serverInfos[configuration.id].map {
                SQLDialectFactory.make(for: configuration.dbType).parseServerVersion($0.version)
            }
        }
        // 拿不到时**不假装通过**：说清"不确定"，由用户决定
        guard let serverVersion else {
            return "拿不到服务器版本，无法判断工具兼容性（可继续，但可能跑到一半才失败）"
        }
        let compatibility = BackupToolCheck.evaluate(toolVersion: toolVersion, serverVersion: serverVersion)
        guard !compatibility.isUsable else { return nil }
        return BackupToolCheck.diagnosis(for: compatibility, toolName: plan.executableName)
    }

    /// 执行备份 / 恢复。
    ///
    /// **沙箱下起子进程可能被拒** —— 那种失败要给可读指引，而不是把原始错误丢给用户：
    /// 这条纪律与"外部程序调用"一致（用户必须知道为什么点了没反应、以及替代路径是什么）。
    @discardableResult
    public func runBackupPlan(_ plan: BackupPlan, password: String?) async -> Int32 {
        backupRestoreLog = [L(.backupRestoreLogCommand, plan.displayCommand(password: password))]
        isBackupRunning = true
        defer { isBackupRunning = false }
        do {
            let result = try await BackupExecutor(runner: backupRunner).execute(plan, password: password) { [weak self] line in
                Task { @MainActor in self?.backupRestoreLog.append(line) }
            }
            if result.isFailure {
                backupRestoreLog.append("失败（退出码 \(result.exitCode)）：")
                if let summary = result.failureSummary { backupRestoreLog.append(summary) }
                return result.exitCode
            }
            backupRestoreLog.append("完成：\(result.outputLineCount) 行输出")
            return 0
        } catch {
            backupRestoreLog.append(L(.backupSandboxHint))
            backupRestoreLog.append(L(.backupRestoreLogReason, error.localizedDescription))
            return 68
        }
    }

    // MARK: - 执行回执（复制 / 导出）

    /// 复制**一条**回执（验收 ②「可复制」）：上剪贴板的就是渲染后的**已脱敏**文本。
    public func copyReceipt(_ receipt: ExecutionReceipt) {
        host?.putReceiptsOnPasteboard(receipt.render(labels: receiptLabels), count: 1)
    }

    /// 复制**整本**（同一页签的全部回执，旧 → 新）。
    public func copyReceipts(tab: ExportTab?) {
        guard let host else { return }
        guard let tab, !tab.receiptLog.isEmpty else {
            host.reportStatus(L(.receiptCopyEmpty))
            return
        }
        host.putReceiptsOnPasteboard(tab.receiptLog.exportText(labels: receiptLabels), count: tab.receiptLog.count)
    }

    /// 导出成 JSON 文件（验收 ②「可导出」）。写出去的是**结构里那些已脱敏字段** ——
    /// 导出路径上没有任何一处能碰到 SQL 原文（它在 `ExecutionReceipt.init` 里就没进来）。
    ///
    /// 分两半写：这一半只管**问路径**（`NSSavePanel`），落盘那一半是 `writeReceipts(_:to:)`。
    /// 为什么拆开：面板是模态的，探针点不动它（也不该在无人值守的机器上弹窗）；
    /// 而「写出去的那份 JSON 里到底有没有原文」是这条验收里唯一能把住的一环，
    /// 拆开之后探针能拿**同一个函数**、只把路径换成一个临时文件来判 —— 不另开一条写盘路。
    public func exportReceipts(tab: ExportTab?) -> Bool {
        guard let host else { return false }
        guard let tab, !tab.receiptLog.isEmpty else {
            host.reportStatus(L(.receiptExportEmpty))
            return false
        }

        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "execution-receipts.json"
        if let type = UTType(filenameExtension: "json") {
            panel.allowedContentTypes = [type]
        }
        guard panel.runModal() == .OK, let url = panel.url else { return false }

        return host.writeReceipts(tab.receiptLog, to: url)
    }

    // MARK: - 结果导出（FR-RES-06）

    /// 导出当前页签的当前结果集。没有可导出内容时返回 false，由调用方提示。
    ///
    /// 两条路径（FR-RES-13）：
    /// * **大结果集（> `streamingExportRowThreshold`）且 SQL 是单条查询**：服务端游标逐页取、
    ///   逐页写盘（`ResultStreamWriter`），峰值内存与总行数无关；
    /// * 其余（小结果集 / 不是单条查询 / 处在手工事务里）：沿用一次性导出。
    ///   走不了流式时**明说原因**（`exportStreamNotPossible`），不假装流式。
    @discardableResult
    public func exportResult(
        tab: ExportTab?,
        format: ResultExportFormat,
        encoding: ResultExportEncoding = .utf8
    ) async -> Bool {
        guard let host else { return false }
        guard let tab,
              let result = tab.result else {
            host.reportError(L(.exportNoData))
            return false
        }

        guard ResultExporter.hasExportableContent(result) else {
            host.reportError(L(.exportNoData))
            return false
        }

        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        let baseName = tab.fileURL?.deletingPathExtension().lastPathComponent
            ?? ResultExportFormat.csv.defaultBaseName
        panel.nameFieldStringValue = "\(baseName).\(format.fileExtension)"
        if let type = UTType(filenameExtension: format.fileExtension) {
            panel.allowedContentTypes = [type]
        }

        guard panel.runModal() == .OK, let url = panel.url else {
            return false
        }

        // xlsx 是二进制工作簿（ZIP 的中央目录要等所有行写完才能落）——**天生不能流式**。
        // 这里提前分支并如实交代，而不是让流式写入器在 begin() 里抛错（那样用户只看到"导出失败"）。
        if format.isBinary {
            host.reportTabStatus(L(.exportBinaryOneShot, url.lastPathComponent), for: tab.id)
            do {
                let payload = try ResultExporter.data(
                    for: result,
                    format: format,
                    tableName: tab.fileURL == nil ? "table_name" : baseName
                )
                try payload.write(to: url)
                host.reportTabStatus(L(.exportSucceeded, result.rowCount, url.lastPathComponent), for: tab.id)
                return true
            } catch {
                host.reportError(L(.exportFailed, host.errorText(for: error)))
                return false
            }
        }

        if result.rowCount > Self.streamingExportRowThreshold {
            if let reason = host.streamingExportRefusal(
                forConnectionID: tab.connectionID,
                database: tab.database,
                sql: tab.sql
            ) {
                // 如实说明：这次仍然会把整份结果取回内存。写到**页签**的日志里 ——
                // 全局 `statusMessage` 没有视图在读，写进去等于没说。
                host.reportTabStatus(L(.exportStreamNotPossible, reason), for: tab.id)
            } else {
                return await exportResultStreaming(
                    tab: tab,
                    fallbackColumns: result.columns,
                    format: format,
                    url: url,
                    baseName: baseName,
                    encoding: encoding
                )
            }
        }

        // INSERT 语句需要表名与方言：表名取页签标题（文件名为准，导出后由用户确认），
        // 方言按该页签绑定的连接决定（未绑定连接时退回 SQL 标准双引号）。
        do {
            // 用 `data(...)` 而不是 `text(...)` + UTF-8：文本格式两者等价（同一个编码），
            // 而二进制格式（xlsx）只有前者能写对；编码选择（FR-IO-07）也只有它能表达。
            let payload = try ResultExporter.data(
                for: result,
                format: format,
                tableName: tab.fileURL == nil ? "table_name" : baseName,
                dialect: host.connections
                    .first { $0.id == tab.connectionID }
                    .map { SQLDialectFactory.make(for: $0.dbType) },
                encoding: encoding
            )
            try payload.write(to: url)
            if encoding != .utf8 {
                host.reportTabStatus(L(.exportEncodingNote, encoding.shortName), for: tab.id)
            }
            // 与流式路径同一处交代（页签日志）：小结果集也要看得见"导到哪个文件、多少行"。
            host.reportTabStatus(L(.exportSucceeded, result.rowCount, url.lastPathComponent), for: tab.id)
            return true
        } catch {
            host.reportError(L(.exportFailed, host.errorText(for: error)))
            return false
        }
    }

    /// 流式导出：服务端游标逐页取 → `ResultStreamWriter` 逐页写盘。
    ///
    /// 与 CLI 的 `exportQueryToFile` 是同一条口径（同一对 Core 类型），差别只在进度写进页签日志。
    /// 取数方式是**重跑页签里的 SQL** —— 所以界面上的结果集与导出的内容在"行的顺序不保证一致"
    /// 这一点上必须诚实：没有 `ORDER BY` 的查询本来就不保证顺序，这里不额外排序
    /// （排序需要全量数据，正好会毁掉流式的意义）。
    public func exportResultStreaming(
        tab: ExportTab,
        fallbackColumns: [ColumnMeta],
        format: ResultExportFormat,
        url: URL,
        baseName: String,
        encoding: ResultExportEncoding = .utf8
    ) async -> Bool {
        guard let host else { return false }
        guard let configuration = host.connection(for: tab.connectionID) else {
            host.reportError(L(.exportFailed, AppError.notConnected.localizedDescription))
            return false
        }
        let database = tab.database?.isEmpty == false
            ? tab.database!
            : host.queryDatabase(for: configuration)
        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        do {
            let service = try await host.ensureService(for: configuration, database: database)
            return await exportResultStreaming(
                tab: tab,
                fallbackColumns: fallbackColumns,
                format: format,
                url: url,
                baseName: baseName,
                encoding: encoding,
                dialect: dialect,
                service: service
            )
        } catch {
            host.reportError(L(.exportFailed, host.errorText(for: error)))
            return false
        }
    }

    /// 流式导出的**唯一落地口**（取数与写盘那一段）。
    ///
    /// 为什么把 service / dialect 提成形参：与 `streamTable` 同一条口径 —— 「服务从哪来」由调用方
    /// 决定，于是探针能拿假服务把这条链**真跑一遍**（真 `CursorFetcher` 逐页取、真
    /// `ResultStreamWriter` 逐页写盘），而不是只能靠人在保存面板上点一次。
    ///
    /// - Parameter onReport: 写盘结束后的读数（行数 / 字节数 / 落盘次数）。生产调用不传；
    ///   判据拿它证明「确实是分块落盘」而不是「攒到最后一次写出去」。
    public func exportResultStreaming(
        tab: ExportTab,
        fallbackColumns: [ColumnMeta],
        format: ResultExportFormat,
        url: URL,
        baseName: String,
        encoding: ResultExportEncoding = .utf8,
        dialect: any SQLDialect,
        service: any DatabaseService,
        onReport: ((ResultStreamWriter.Report) -> Void)? = nil
    ) async -> Bool {
        guard let host else { return false }
        let plan: CursorPagingPlan
        switch CursorPaging.plan(query: tab.sql, pageSize: Self.streamingExportPageSize) {
        case .success(let value): plan = value
        case .failure(let error):
            host.reportError(L(.exportFailed, error.localizedDescription))
            return false
        }

        do {
            // `BEGIN` / `DECLARE` / `CLOSE` / `COMMIT` 都**没有结果集**，所以不能走
            // `runSingleQuery`（它把"没有结果集"当错误）—— 与 CLI 一样只取最后一个结果集，没有就空着。
            let fetcher = CursorFetcher(plan: plan, execute: { sql in
                try await host.runTakingLastResultSet(sql, service: service)
            })
            var streamWriter: ResultStreamWriter?
            do {
                try await fetcher.open()
                guard let first = try await fetcher.nextPage() else {
                    await fetcher.close()
                    host.reportError(L(.exportStreamNoRows))
                    return false
                }

                // 列定义取自**第一页**（流式路径的真正来源），拿不到时退回当前结果集的列。
                let writer = ResultStreamWriter(
                    targetURL: url,
                    format: format,
                    columns: first.columns.isEmpty ? fallbackColumns : first.columns,
                    tableName: tab.fileURL == nil ? "table_name" : baseName,
                    dialect: dialect,
                    encoding: encoding
                )
                streamWriter = writer

                try writer.begin()
                try writer.write(first.rows)
                host.reportTabStatus(
                    L(.exportStreamProgress, await fetcher.rowCount, await fetcher.pageCount),
                    for: tab.id
                )
                while let page = try await fetcher.nextPage() {
                    try writer.write(page.rows)
                    host.reportTabStatus(
                        L(.exportStreamProgress, await fetcher.rowCount, await fetcher.pageCount),
                        for: tab.id
                    )
                }
                let report = try writer.finish()
                onReport?(report)
                host.reportTabStatus(
                    L(
                        .exportStreamSucceeded,
                        report.rowCount,
                        await fetcher.pageCount,
                        url.lastPathComponent
                    ),
                    for: tab.id
                )
                return true
            } catch {
                streamWriter?.abort()
                await fetcher.close()
                host.reportError(L(.exportFailed, host.errorText(for: error)))
                return false
            }
        } catch {
            host.reportError(L(.exportFailed, host.errorText(for: error)))
            return false
        }
    }

    // MARK: - 整库导出 / 备份段名

    /// 整库导出的名单来源：对象树**一层**子节点；schema 节点再展开一层。
    ///
    /// 用与树**同一个**取数方法（`loadMetadataChildren`）—— 另写一条「整库专用」的元数据查询，
    /// 迟早和树上看到的东西对不上（树上 8 张、导出 7 张是最难查的一类缺陷）。
    public func exportCandidates(for object: DatabaseObject) async throws -> [TableExport.Candidate] {
        guard let host else { return [] }
        let children = try await host.loadMetadataChildren(of: object)
        var candidates: [TableExport.Candidate] = []
        for child in children {
            if child.kind == .schema {
                let nested = try await host.loadMetadataChildren(of: child)
                candidates += nested.map { TableExport.Candidate($0, fallbackSchema: child.name) }
            } else {
                candidates.append(
                    TableExport.Candidate(
                        child,
                        fallbackSchema: object.kind == .schema ? object.name : nil
                    )
                )
            }
        }
        return candidates
    }

    /// 段的**界面文案**：`RestoreSection.displayName` 是 Core 层的中文短名（CLI 也在用），
    /// 界面按当前语言取自己那份，避免英文界面里冒出中文。
    public func restoreSectionName(_ section: RestoreSection) -> String {
        switch section {
        case .preData: return L(.backupRestoreSectionPreData)
        case .data: return L(.backupRestoreSectionData)
        case .postData: return L(.backupRestoreSectionPostData)
        }
    }

    // MARK: - 外发日志导出

    /// 导出外发日志（JSON / CSV）。
    public func exportEgressLog(asCSV: Bool) async -> Bool {
        guard let host else { return false }
        guard !egressEntries.isEmpty else {
            egressError = L(.egressExportEmpty)
            return false
        }

        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        let baseName = asCSV ? "egress-log" : "egress-log"
        let ext = asCSV ? "csv" : "json"
        panel.nameFieldStringValue = "\(baseName).\(ext)"
        if let type = UTType(filenameExtension: ext) {
            panel.allowedContentTypes = [type]
        }
        guard panel.runModal() == .OK, let url = panel.url else { return false }

        do {
            let data: Data = asCSV
                ? Data(try await egressLog.exportCSV().utf8)
                : try await egressLog.exportJSON()
            try data.write(to: url, options: [.atomic])
            egressError = nil
            egressMessage = L(.egressExported, egressEntries.count, url.lastPathComponent)
            return true
        } catch {
            egressError = L(.egressExportFailed, host.errorText(for: error))
            return false
        }
    }

    // MARK: - 数据任务产物 / 合成数据

    /// 读源表 → 按任务导出设置写进**授权目录**（目录来自书签解析，不硬编码）。
    public func exportDataTaskArtifact(_ task: DataTaskDefinition) async throws -> String {
        guard let settings = task.output,
              let bookmark = MacDirectoryAccess.bookmark(from: settings)
        else { throw DataTaskRunError.missingExportSettings }
        guard let host else { throw AppError.notConnected }
        guard let configuration = host.selectedConnection else { throw AppError.notConnected }

        let grant = try MacDirectoryAccess.open(bookmark)
        defer { grant.stopAccessing() }

        let service = try await host.ensureService(
            for: configuration,
            database: host.queryDatabase(for: configuration)
        )
        let result = try await DataTaskRunner.read(
            task,
            on: service,
            dialect: host.dataTaskDialect
        )
        let url = try DataTaskRunner.exportArtifact(result, for: task, grant: grant)
        return url.lastPathComponent
    }

    /// 生成 INSERT 语句并**放进新页签**（不执行）—— 与其它"产出 SQL"的入口同一纪律。
    public func exportSyntheticInsert(_ spec: SyntheticTableSpec, rows: [[String?]], overwrite: Bool) {
        guard let dialect = host?.selectedConnection.map({ SQLDialectFactory.make(for: $0.dbType) }) else {
            syntheticDataError = L(.stateSelectConnectionFirst)
            return
        }
        guard let sql = SyntheticDataGenerator.insertStatements(
            rows: rows,
            spec: spec,
            writeMode: overwrite ? .overwrite : .append,
            dialect: dialect
        ) else {
            syntheticDataError = L(.syntheticInsertFailed)
            return
        }
        syntheticDataError = nil
        host?.insertSQLInNewTab(sql, status: L(.syntheticExported))
    }

    // MARK: - 冲突副本销账

    /// 「就以现在这版为准」：副本销账，库里这一版一个字都不动。
    public func dismissConflictCopy(_ copy: CloudConflictCopy) {
        resolveConflictCopy(copy)
        host?.refreshSyncConflicts()
        host?.reportStatus(L(.notesSyncConflictKeptCurrent))
    }

    /// 销账：有会话就走服务（状态一起落盘），没有会话就直接改状态文件（删副本不依赖账号）。
    /// 两条路的实现都在宿主（`ExportHost.resolveSyncConflictCopy`）—— 这里只转交一次。
    public func resolveConflictCopy(_ copy: CloudConflictCopy, newRevision: Int? = nil) {
        host?.resolveSyncConflictCopy(copy, newRevision: newRevision)
    }

    /// 「备份包版本过高」那句话。
    ///
    /// 为什么收成一个带**显式类型标注**的小函数：`check-format-arguments.py` 只对能机械引用到类型的实参
    /// 做槽位交叉检查 —— 模式绑定出来的名字（`case .unsupportedFormatVersion(let found, …)`）在它眼里
    /// 是「类型不明」，会新占判据 D 的预算。参数上写明 `Int` 之后，两个 `%d` 槽才真的被核对。
    public func importVersionRefusedMessage(found: Int, supported: Int) -> String {
        L(.notesImportVersionRefused, found, supported)
    }
}

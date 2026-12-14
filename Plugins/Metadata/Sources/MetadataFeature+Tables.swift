import AppKit
import Foundation
import UniformTypeIdentifiers
import DoyahCore

// MARK: - 元数据族：表结构 / 表设计 / 整表与整库导出
//
// 搬家纪律是**只搬不改**：函数体逐行照抄，只有四种改动 ——
//   ① `self.xxx` 的宿主成员改成 `host.xxx`（协议 `MetadataHost`，需要读写的照样读写）；
//   ② 错误措辞从 `ErrorPresenter.message(for:)` 改成 `host.errorText(for:)`（同一个口径，只是在宿主）；
//   ③ 文案仍写成 `L(.key, …)`（插件内那一层包装，翻译表在宿主）；
//   ④ `QueryTab` 换成投影 `MetadataTab`、`Self.streamingExportPageSize` 换成
//      `CursorPaging.defaultPageSize`（两者本来就是同一个值，唯一出处是 Core）。
extension MetadataFeature {

    // MARK: - 读结构

    /// 读取一张表的结构（列 / 类型 / 可空 / 默认值 / 主键），供表结构编辑器算差异。
    public func tableStructure(of object: DatabaseObject) async throws -> [TableColumnDefinition] {
        guard let host, let configuration = host.selectedConnection else {
            throw AppError.notConnected
        }
        let database = object.database ?? currentDatabaseName(for: configuration)
        let metadata = try await host.makeMetadataService(configuration: configuration, database: database)
        return try await metadata.tableStructure(of: object)
    }

    /// 读取一张表既有的索引与约束（FR-DDL-03 的「删」要先看得见）。
    ///
    /// 方言不支持时**返回空数组**，界面据此显示"暂不支持读取" ——
    /// 不能让人以为"这张表没有索引"。
    public func tableExtras(
        of object: DatabaseObject
    ) async throws -> (indexes: [TableIndexInfo], constraints: [TableConstraintInfo]) {
        guard let host, let configuration = host.selectedConnection else {
            throw AppError.notConnected
        }
        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        let database = object.database ?? currentDatabaseName(for: configuration)
        let service = try await host.ensureService(for: configuration, database: database)

        var indexes: [TableIndexInfo] = []
        if let query = dialect.tableIndexesQuery(table: object.name, schema: object.schema) {
            indexes = TableDesignChangeSet.indexes(from: try await host.runSingleQuery(query, on: service))
        }

        var constraints: [TableConstraintInfo] = []
        if let query = dialect.tableConstraintsQuery(table: object.name, schema: object.schema) {
            constraints = TableDesignChangeSet.constraints(from: try await host.runSingleQuery(query, on: service))
        }

        return (indexes, constraints)
    }

    /// 应用一份表设计变更（列 + 索引 + 外键 + 约束）。
    ///
    /// 语句顺序由 Core 决定（删约束 → 删索引 → 列变更 → 新索引 → 新外键 → 新约束）；
    /// 中间失败时**指明第几条**并让对象树刷新（前面的语句可能已生效），绝不谎报成功。
    public func alterTable(_ object: DatabaseObject, changeSet: TableDesignChangeSet) async -> Bool {
        guard let host, let configuration = host.selectedConnection else {
            host?.errorMessage = L(.stateSelectConnectionFirst)
            return false
        }

        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        let statements = TableDesignChangeSet.statements(
            for: changeSet,
            table: object.name,
            schema: object.schema,
            dialect: dialect
        )
        // **未预览不得执行**（详设 §6 `DDL_PREVIEW_REQUIRED`）：预览与执行必须是同一份脚本。
        let alterScript = statements.joined(separator: "\n")
        guard DDLPreviewGate.decide(script: alterScript, previewedScript: host.previewedDDLScript) == .allowed else {
            host.errorMessage = L(.ddlPreviewRequired)
            return false
        }

        // 非空变更集却生成不出语句 = 某条输入非法（Core 整批返回空），必须说出来。
        guard !statements.isEmpty else {
            if changeSet.hasChanges {
                host.errorMessage = L(.tableDesignInvalid)
                return false
            }
            return true
        }

        do {
            let database = object.database ?? currentDatabaseName(for: configuration)
            let service = try await host.ensureService(for: configuration, database: database)
            for (index, statement) in statements.enumerated() {
                do {
                    _ = try await host.runSingleQuery(statement, on: service)
                } catch {
                    host.errorMessage = L(.tableDesignAlterFailed, index + 1, host.errorText(for: error))
                    metadataRevision += 1 // 前面几条可能已经生效，让对象树刷新
                    return false
                }
            }

            host.statusMessage = L(.tableDesignAltered, object.name, "\(statements.count)")
            metadataRevision += 1
            return true
        } catch {
            host.errorMessage = L(.tableDesignAlterFailed, 1, host.errorText(for: error))
            return false
        }
    }

    /// 按表设计生成并执行 `CREATE TABLE`。
    ///
    /// 与建库 / 删库同一套路：本地先校验 → 生成语句 → 执行 → 成功后 `metadataRevision += 1`
    /// 让对象树把新表刷出来。**界面会先把 DDL 摊开给使用者看**，所以这里不再二次确认。
    public func createTable(
        named rawName: String,
        schema: String?,
        columns: [TableColumnDefinition],
        extras: TableDesignChangeSet? = nil
    ) async -> Bool {
        guard let host, let configuration = host.selectedConnection else {
            host?.errorMessage = L(.stateSelectConnectionFirst)
            return false
        }

        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard TableDesign.validate(tableName: name, columns: columns).isEmpty else {
            host.errorMessage = L(.tableDesignInvalid)
            return false
        }

        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        let trimmedSchema = schema?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedSchema = (trimmedSchema?.isEmpty ?? true) ? nil : trimmedSchema
        // **计划由 Core 给**（`createTablePlan`）：预览与执行同一份语句。
        // 以前这里自己拼"建表 + 完整变更集"，而预览拼的是"建表 + 索引/约束" ——
        // 于是每个列又被 `ADD COLUMN` 一次（MySQL：Duplicate column name 'id'，2026-09-25 实测）。
        let plan = TableDesignChangeSet.createTablePlan(
            table: name,
            columns: columns,
            schema: resolvedSchema,
            extras: extras,
            dialect: dialect
        )
        // **未预览不得执行**（详设 §6 `DDL_PREVIEW_REQUIRED`）：与 alterTable 同一口径。
        guard DDLPreviewGate.decide(script: plan.joined(separator: "\n"), previewedScript: host.previewedDDLScript) == .allowed else {
            host.errorMessage = L(.ddlPreviewRequired)
            return false
        }
        guard let createStatement = plan.first else {
            host.errorMessage = L(.tableDesignInvalid)
            return false
        }

        do {
            let service = try await host.ensureService(
                for: configuration,
                database: currentDatabaseName(for: configuration)
            )
            _ = try await host.runSingleQuery(createStatement, on: service)

            // 建表带的索引 / 约束：建表成功后按同一份顺序补上（各自独立语句）。
            // 中途失败要**说清第几条**并让对象树刷新 —— 表已经建出来了，不能让人以为什么都没发生。
            for (index, statement) in plan.dropFirst().enumerated() {
                do {
                    _ = try await host.runSingleQuery(statement, on: service)
                } catch {
                    host.errorMessage = L(.tableDesignAlterFailed, index + 1, host.errorText(for: error))
                    metadataRevision += 1
                    return false
                }
            }

            host.statusMessage = L(.tableDesignCreated, name)
            metadataRevision += 1
            return true
        } catch {
            host.errorMessage = L(.tableDesignFailed, host.errorText(for: error))
            return false
        }
    }

    // MARK: - 整表 / 整库导出

    /// 一张表 → 一个文件的**唯一**落地口（整表导出与整库导出共用）。
    ///
    /// 取数走服务端游标逐页取、写盘走 `ResultStreamWriter` 逐页写 —— 与 CLI 同一条路，
    /// 因此界面导出的文件与命令行导出的文件同源，不另造一套（CLI 那条已真机验证：
    /// 12 万行 / 27 MB，内存增量远小于数据量，见需求规格 R-036）。
    ///
    /// 为什么抽成一处：整库导出要按名单反复调用它，两处各写一份循环的话，
    /// 「空表算失败还是成功」「取到一半出错要不要留半成品」这类口径迟早分叉。
    ///
    /// - Returns: 写成的行数。
    /// - Throws: 名字非法 / 空表（`TableExportEmptyTable`）/ 取数与写盘的任何错误。
    public func streamTable(
        _ table: String,
        schema: String?,
        to url: URL,
        format: ResultExportFormat,
        dialect: any SQLDialect,
        service: any DatabaseService,
        onProgress: (Int, Int) -> Void
    ) async throws -> Int {
        guard let host else { throw AppError.notConnected }
        let query = try TableExport.selectSQL(table: table, schema: schema, dialect: dialect)
        let plan: CursorPagingPlan
        switch CursorPaging.plan(query: query, pageSize: CursorPaging.defaultPageSize) {
        case .success(let value): plan = value
        case .failure(let error): throw error
        }
        let fetcher = CursorFetcher(plan: plan, execute: { sql in
            try await host.runTakingLastResultSet(sql, service: service)
        })
        var writer: ResultStreamWriter?
        do {
            try await fetcher.open()
            // 空表要**在写盘之前**认出来：游标的第一页就是「取到 0 行」，
            // 而 `CursorFetcher.nextPage()` 对空页返回的是**那一页本身**（不是 nil ——
            // nil 只表示「已经取完」）。早先只判 nil，于是空表会落一个只有表头的文件、
            // 面板还报「导出成功 0 行」；验收要点 ③ 要的是「表里没有行…没有生成文件」。
            guard let first = try await fetcher.nextPage(), !first.rows.isEmpty else {
                await fetcher.close()
                throw TableExportEmptyTable(text: L(.tableExportEmpty))
            }
            let streamWriter = ResultStreamWriter(
                targetURL: url,
                format: format,
                columns: first.columns,
                tableName: table,
                dialect: dialect,
                encoding: .utf8
            )
            writer = streamWriter
            try streamWriter.begin()
            try streamWriter.write(first.rows)
            onProgress(await fetcher.rowCount, await fetcher.pageCount)
            while let page = try await fetcher.nextPage() {
                try streamWriter.write(page.rows)
                onProgress(await fetcher.rowCount, await fetcher.pageCount)
            }
            let report = try streamWriter.finish()
            await fetcher.close()
            return report.rowCount
        } catch {
            writer?.abort()
            await fetcher.close()
            throw error
        }
    }

    /// 对象树右键「导出整表…」的唯一落地口。
    ///
    /// 取数与写盘全部交给 `streamTable`（整库导出走同一条），这里只管界面层的三件事：
    /// 连接与方言能不能走流式、名字能不能用、文件存到哪。
    public func exportTable(_ object: DatabaseObject, format: ResultExportFormat) async {
        guard let host, let configuration = host.selectedConnection else {
            host?.statusMessage = L(.stateSelectConnectionFirst)
            return
        }
        // 服务端游标只有 PostgreSQL 有 —— 在**入口**就拦住，并给一条今天就能走的路，
        // 而不是让用户点一个必然失败的按钮。
        guard TableExport.streamingSupported(configuration.dbType) else {
            tableExportSummary = TableExportSummary(
                title: L(.tableExportTitle),
                phase: .failed,
                text: L(.tableExportUnsupported, configuration.dbType.displayName)
            )
            return
        }
        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        // 名字先查一遍：不让用户先选完保存路径再被告知「这张表导不了」。
        do {
            _ = try TableExport.selectSQL(table: object.name, schema: object.schema, dialect: dialect)
        } catch {
            tableExportSummary = TableExportSummary(
                title: L(.tableExportTitle),
                phase: .failed,
                text: L(.tableExportBadName, object.name)
            )
            return
        }

        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "\(TableExport.safeBaseName(object.name)).\(format.fileExtension)"
        if let type = UTType(filenameExtension: format.fileExtension) {
            panel.allowedContentTypes = [type]
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }

        tableExportSummary = TableExportSummary(
            title: L(.tableExportTitle),
            phase: .running,
            text: L(.tableExportRunning, 0, 0)
        )
        var ledger = TableExport.Ledger()
        do {
            let database = object.database?.isEmpty == false ? object.database : configuration.database
            let service = try await host.ensureService(for: configuration, database: database)
            let rows = try await streamTable(
                object.name,
                schema: object.schema,
                to: url,
                format: format,
                dialect: dialect,
                service: service
            ) { [weak self] rows, pages in
                self?.tableExportSummary?.text = L(.tableExportRunning, rows, pages)
            }
            ledger.record(.succeeded(table: object.name, rows: rows, path: url.path))
            tableExportSummary = TableExportSummary(
                title: L(.tableExportDoneTitle),
                phase: .done,
                text: ledger.report(labels: tableExportLabels(), orderGuaranteed: false)
            )
        } catch {
            ledger.record(.failed(table: object.name, reason: host.errorText(for: error)))
            tableExportSummary = TableExportSummary(
                title: L(.tableExportFailedTitle),
                phase: .failed,
                text: ledger.report(labels: tableExportLabels(), orderGuaranteed: false)
            )
        }
    }

    /// 对象树右键「导出整库…」的唯一落地口（`FR-STD-DB-IO-002` 的整库那一半）。
    ///
    /// 与整表导出**同一条取数路**（`streamTable`）、**同一个格式清单**（右键菜单里那份子菜单）、
    /// **同一块小结面板**（`TableExportSheet`）—— 三处复用是这一批的口径：
    /// 另写一套「整库专用」的循环，就等着两条路的说法分叉。
    ///
    /// 逐表结局进 `TableExport.Ledger`：一张失败**不许**把前面导成的也一起变成「失败」，
    /// 用户要的是「哪几张成了、哪几张没成、各多少行」。
    public func exportDatabase(_ object: DatabaseObject, format: ResultExportFormat) async {
        guard let host, let configuration = host.selectedConnection else {
            host?.statusMessage = L(.stateSelectConnectionFirst)
            return
        }
        guard TableExport.streamingSupported(configuration.dbType) else {
            tableExportSummary = TableExportSummary(
                title: L(.tableExportDatabaseTitle),
                phase: .failed,
                text: L(.tableExportUnsupported, configuration.dbType.displayName)
            )
            return
        }

        // 名单：树的一层子节点；碰到 schema 节点就再展开一层（PG 的树是 库 → schema → 表）。
        let candidates: [TableExport.Candidate]
        do {
            candidates = try await host.exportCandidates(for: object)
        } catch {
            tableExportSummary = TableExportSummary(
                title: L(.tableExportFailedTitle),
                phase: .failed,
                text: L(.tableExportFailedLine, object.name, host.errorText(for: error))
            )
            return
        }
        let plan = TableExport.databasePlan(candidates, format: format)
        guard !plan.isEmpty else {
            tableExportSummary = TableExportSummary(
                title: L(.tableExportFailedTitle),
                phase: .failed,
                text: L(.tableExportNoTables, object.name)
            )
            return
        }

        // 落点：选一个目录（不选文件）—— 整库导出是「十来张表各一个文件」，
        // 逐个弹保存面板等于让用户点十几次。
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L(.tableExportChooseFolder)
        guard panel.runModal() == .OK, let directory = panel.url else { return }

        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        let database = object.database?.isEmpty == false ? object.database : configuration.database
        var ledger = TableExport.Ledger()
        tableExportSummary = TableExportSummary(
            title: L(.tableExportDatabaseTitle),
            phase: .running,
            text: L(.tableExportDatabaseRunning, 1, plan.jobs.count, plan.jobs[0].label, 0)
        )
        do {
            let service = try await host.ensureService(for: configuration, database: database)
            ledger = await streamDatabase(
                plan: plan,
                directory: directory,
                format: format,
                dialect: dialect,
                service: service
            ) { index, total, label, rows in
                self.tableExportSummary?.text = L(.tableExportDatabaseRunning, index, total, label, rows)
            }
        } catch {
            // 连服务都建不起来（连接断了 / 权限不足）：整批一张都导不出来，如实报在对象名上。
            ledger.record(.failed(table: object.name, reason: host.errorText(for: error)))
        }

        var text = ledger.report(labels: tableExportLabels(), orderGuaranteed: false)
        if plan.skippedCount > 0 {
            text += "\n" + L(.tableExportSkipped, plan.skippedCount)
        }
        let anyFailure = ledger.failedCount > 0
        tableExportSummary = TableExportSummary(
            title: anyFailure ? L(.tableExportFailedTitle) : L(.tableExportDoneTitle),
            phase: anyFailure ? .failed : .done,
            text: text
        )
    }

    /// 整库导出**逐表落盘那一半**（面板之后），单拎出来是为了它能被探针真跑一遍。
    ///
    /// 口径三条，与整表导出**同一处**：取数与写盘都走 `streamTable`；一张失败只记一笔账、
    /// **不打断**整批；账分成功 / 没成两栏，没成的行数不并进总数。
    ///
    /// - Parameter onProgress: (第几张, 共几张, 这一张的称呼, 这一张已取行数)。
    public func streamDatabase(
        plan: TableExport.DatabasePlan,
        directory: URL,
        format: ResultExportFormat,
        dialect: any SQLDialect,
        service: any DatabaseService,
        onProgress: (Int, Int, String, Int) -> Void = { _, _, _, _ in }
    ) async -> TableExport.Ledger {
        var ledger = TableExport.Ledger()
        for (index, job) in plan.jobs.enumerated() {
            let url = directory.appendingPathComponent(job.fileName)
            do {
                let rows = try await streamTable(
                    job.table,
                    schema: job.schema,
                    to: url,
                    format: format,
                    dialect: dialect,
                    service: service
                ) { rows, _ in
                    onProgress(index + 1, plan.jobs.count, job.label, rows)
                }
                ledger.record(.succeeded(table: job.label, rows: rows, path: url.path))
            } catch {
                // 单张失败不打断整批：后面还有表要导，账上记一笔就继续。
                ledger.record(.failed(table: job.label, reason: host?.errorText(for: error) ?? error.localizedDescription))
            }
        }
        return ledger
    }

    /// 导出小结的文案来源（与 `TableExport.Labels` 一一对应，实参与模板写在同一句里）。
    public func tableExportLabels() -> TableExport.Labels {
        TableExport.Labels(
            // 三个回调是 `@Sendable` 的（小结可能在别的线程渲染）⇒ 显式 `self.`：
            // `L` 本身是 `nonisolated`（只读宿主交进来的那一格闭包），跨线程安全。
            row: { [self] table, rows, path in self.L(.tableExportRowLine, table, rows, path) },
            failedRow: { [self] table, reason in self.L(.tableExportFailedLine, table, reason) },
            summary: { [self] ok, failed, rows in self.L(.tableExportSummaryLine, ok, failed, rows) },
            orderNote: L(.tableExportOrderNote)
        )
    }
}

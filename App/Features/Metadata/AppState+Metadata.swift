import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers
import DoyahCore
import DoyahPlatform

// MARK: - 元数据

/// 元数据族（43 个函数）：对象树 / 表结构 / 列 / 索引 / 服务端对象 / 建库权限。
extension AppState {

    /// 重新读许可证 —— 用户刚把许可证文件放进去时用，**不用重启**。
    func reloadLicense() {
        licenseLoad = LicenseLoader.load(language: LocalizationManager.shared.effectiveLanguage)
        ensureActivitySelectionVisible()
        statusMessage = licenseSummary
    }

    /// 读取一张表的结构（列 / 类型 / 可空 / 默认值 / 主键），供表结构编辑器算差异。
    func tableStructure(of object: DatabaseObject) async throws -> [TableColumnDefinition] {
        guard let configuration = selectedConnection else {
            throw AppError.notConnected
        }
        let database = object.database ?? currentDatabaseName(for: configuration)
        let metadata = try await makeMetadataService(configuration: configuration, database: database)
        return try await metadata.tableStructure(of: object)
    }

    /// 把编辑后的列定义与原始结构比对，生成并**逐条**执行 `ALTER TABLE`（FR-DDL-03）。
    ///
    /// 逐条执行而不是拼成一整段：失败时能指出是第几条，使用者知道"改到哪儿断了"。
    /// 已经执行的语句**不回滚**（DDL 在多数方言里本就不可回滚），这一点在界面提示里讲清楚。
    /// 读取一张表既有的索引与约束（FR-DDL-03 的「删」要先看得见）。
    ///
    /// 方言不支持时**返回空数组**，界面据此显示"暂不支持读取" ——
    /// 不能让人以为"这张表没有索引"。
    func tableExtras(of object: DatabaseObject) async throws -> (indexes: [TableIndexInfo], constraints: [TableConstraintInfo]) {
        guard let configuration = selectedConnection else {
            throw AppError.notConnected
        }
        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        let database = object.database ?? currentDatabaseName(for: configuration)
        let service = try await ensureService(for: configuration, database: database)

        var indexes: [TableIndexInfo] = []
        if let query = dialect.tableIndexesQuery(table: object.name, schema: object.schema) {
            indexes = TableDesignChangeSet.indexes(from: try await runSingleQuery(query, on: service))
        }

        var constraints: [TableConstraintInfo] = []
        if let query = dialect.tableConstraintsQuery(table: object.name, schema: object.schema) {
            constraints = TableDesignChangeSet.constraints(from: try await runSingleQuery(query, on: service))
        }

        return (indexes, constraints)
    }

    /// 应用一份表设计变更（列 + 索引 + 外键 + 约束）。
    ///
    /// 语句顺序由 Core 决定（删约束 → 删索引 → 列变更 → 新索引 → 新外键 → 新约束）；
    /// 中间失败时**指明第几条**并让对象树刷新（前面的语句可能已生效），绝不谎报成功。
    func alterTable(_ object: DatabaseObject, changeSet: TableDesignChangeSet) async -> Bool {
        guard let configuration = selectedConnection else {
            errorMessage = L(.stateSelectConnectionFirst)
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
        guard DDLPreviewGate.decide(script: alterScript, previewedScript: previewedDDLScript) == .allowed else {
            errorMessage = L(.ddlPreviewRequired)
            return false
        }

        // 非空变更集却生成不出语句 = 某条输入非法（Core 整批返回空），必须说出来。
        guard !statements.isEmpty else {
            if changeSet.hasChanges {
                errorMessage = L(.tableDesignInvalid)
                return false
            }
            return true
        }

        do {
            let database = object.database ?? currentDatabaseName(for: configuration)
            let service = try await ensureService(for: configuration, database: database)
            for (index, statement) in statements.enumerated() {
                do {
                    _ = try await runSingleQuery(statement, on: service)
                } catch {
                    errorMessage = L(.tableDesignAlterFailed, index + 1, ErrorPresenter.message(for: error))
                    metadataRevision += 1 // 前面几条可能已经生效，让对象树刷新
                    return false
                }
            }

            statusMessage = L(.tableDesignAltered, object.name, "\(statements.count)")
            metadataRevision += 1
            return true
        } catch {
            errorMessage = L(.tableDesignAlterFailed, 1, ErrorPresenter.message(for: error))
            return false
        }
    }

    /// 按表设计生成并执行 `CREATE TABLE`。
    ///
    /// 与建库 / 删库同一套路：本地先校验 → 生成语句 → 执行 → 成功后 `metadataRevision += 1`
    /// 让对象树把新表刷出来。**界面会先把 DDL 摊开给使用者看**，所以这里不再二次确认。
    func createTable(
        named rawName: String,
        schema: String?,
        columns: [TableColumnDefinition],
        extras: TableDesignChangeSet? = nil
    ) async -> Bool {
        guard let configuration = selectedConnection else {
            errorMessage = L(.stateSelectConnectionFirst)
            return false
        }

        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard TableDesign.validate(tableName: name, columns: columns).isEmpty else {
            errorMessage = L(.tableDesignInvalid)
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
        guard DDLPreviewGate.decide(script: plan.joined(separator: "\n"), previewedScript: previewedDDLScript) == .allowed else {
            errorMessage = L(.ddlPreviewRequired)
            return false
        }
        guard let createStatement = plan.first else {
            errorMessage = L(.tableDesignInvalid)
            return false
        }

        do {
            let service = try await ensureService(
                for: configuration,
                database: currentDatabaseName(for: configuration)
            )
            _ = try await runSingleQuery(createStatement, on: service)

            // 建表带的索引 / 约束：建表成功后按同一份顺序补上（各自独立语句）。
            // 中途失败要**说清第几条**并让对象树刷新 —— 表已经建出来了，不能让人以为什么都没发生。
            for (index, statement) in plan.dropFirst().enumerated() {
                do {
                    _ = try await runSingleQuery(statement, on: service)
                } catch {
                    errorMessage = L(.tableDesignAlterFailed, index + 1, ErrorPresenter.message(for: error))
                    metadataRevision += 1
                    return false
                }
            }

            statusMessage = L(.tableDesignCreated, name)
            metadataRevision += 1
            return true
        } catch {
            errorMessage = L(.tableDesignFailed, ErrorPresenter.message(for: error))
            return false
        }
    }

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
    func streamTable(
        _ table: String,
        schema: String?,
        to url: URL,
        format: ResultExportFormat,
        dialect: any SQLDialect,
        service: any DatabaseService,
        onProgress: (Int, Int) -> Void
    ) async throws -> Int {
        let query = try TableExport.selectSQL(table: table, schema: schema, dialect: dialect)
        let plan: CursorPagingPlan
        switch CursorPaging.plan(query: query, pageSize: Self.streamingExportPageSize) {
        case .success(let value): plan = value
        case .failure(let error): throw error
        }
        let fetcher = CursorFetcher(plan: plan, execute: { [self] sql in
            try await runTakingLastResultSet(sql, service: service)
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
                throw TableExportEmptyTable()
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
    func exportTable(_ object: DatabaseObject, format: ResultExportFormat) async {
        guard let configuration = selectedConnection else {
            statusMessage = L(.stateSelectConnectionFirst)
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
            let service = try await ensureService(for: configuration, database: database)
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
            ledger.record(.failed(table: object.name, reason: ErrorPresenter.message(for: error)))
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
    func exportDatabase(_ object: DatabaseObject, format: ResultExportFormat) async {
        guard let configuration = selectedConnection else {
            statusMessage = L(.stateSelectConnectionFirst)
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
            candidates = try await exportCandidates(for: object)
        } catch {
            tableExportSummary = TableExportSummary(
                title: L(.tableExportFailedTitle),
                phase: .failed,
                text: L(.tableExportFailedLine, object.name, ErrorPresenter.message(for: error))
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
            let service = try await ensureService(for: configuration, database: database)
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
            ledger.record(.failed(table: object.name, reason: ErrorPresenter.message(for: error)))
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
    /// 名字收窄成一条缝的理由：`exportDatabase` 里那一段只跟「有没有面板」有关，剩下的
    /// 「按名单逐张导 → 记账」是纯逻辑 —— 不抽出来的话，这一段永远只能靠人点一次来验。
    ///
    /// - Parameter onProgress: (第几张, 共几张, 这一张的称呼, 这一张已取行数)。
    func streamDatabase(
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
                ledger.record(.failed(table: job.label, reason: ErrorPresenter.message(for: error)))
            }
        }
        return ledger
    }

    /// 导出小结的文案来源（与 `TableExport.Labels` 一一对应，实参与模板写在同一句里）。
    func tableExportLabels() -> TableExport.Labels {
        TableExport.Labels(
            row: { table, rows, path in L(.tableExportRowLine, table, rows, path) },
            failedRow: { table, reason in L(.tableExportFailedLine, table, reason) },
            summary: { ok, failed, rows in L(.tableExportSummaryLine, ok, failed, rows) },
            orderNote: L(.tableExportOrderNote)
        )
    }

    /// 右键菜单「连接」：按当前连接/数据库建立连接，并顺带刷新建库权限。
    func connectObjectTree() async {
        guard let configuration = selectedConnection else {
            errorMessage = L(.stateSelectConnectionFirst)
            return
        }

        applyConnectionState(.connecting)
        do {
            let database = currentDatabaseName(for: configuration)
            _ = try await ensureService(for: configuration, database: database)
            applyConnectionState(.connected)
            statusMessage = L(
                .objectTreeStatusConnected,
                configuration.displayTitle(untitled: L(.connectionUntitled))
            )
            await refreshDatabaseCreationPermission()
        } catch {
            applyConnectionState(.failed)
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    /// 右键菜单「断开」：释放该连接的所有服务实例（含对象树按需建立的其它库连接）。
    func disconnectObjectTree() async {
        guard let configuration = selectedConnection else { return }

        invalidateService(for: configuration.id)
        applyConnectionState(.disconnected)
        serverInfos[configuration.id] = nil
        canCreateDatabase = nil
        statusMessage = L(
            .objectTreeStatusDisconnected,
            configuration.displayTitle(untitled: L(.connectionUntitled))
        )
    }

    /// 探测「当前用户能否创建数据库」，结果写入 `canCreateDatabase`（FR-META-11）。
    ///
    /// 探测失败或方言不支持时置为 nil：按「未知 = 不呈现」处理，避免给出会失败的入口。
    func refreshDatabaseCreationPermission() async {
        guard let configuration = selectedConnection else {
            canCreateDatabase = nil
            return
        }

        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        guard let query = dialect.databaseCreationPrivilegeQuery() else {
            canCreateDatabase = nil
            return
        }

        do {
            let service = try await ensureService(
                for: configuration,
                database: currentDatabaseName(for: configuration)
            )
            let result = try await runSingleQuery(query, on: service)
            canCreateDatabase = PrivilegeProbe.databaseCreationAllowed(
                from: result.rows.first?.first ?? nil
            )
        } catch {
            canCreateDatabase = nil
        }
    }

    /// 右键菜单「新建数据库」：执行 `CREATE DATABASE`，成功后刷新数据库列表与对象树。
    @discardableResult
    func createDatabase(named rawName: String) async -> Bool {
        guard let configuration = selectedConnection else {
            errorMessage = L(.stateSelectConnectionFirst)
            return false
        }

        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard PrivilegeProbe.isValidDatabaseName(name) else {
            errorMessage = L(.createDatabaseInvalid)
            return false
        }

        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        let sql = "CREATE DATABASE \(dialect.quoteIdentifier(name))"

        do {
            let service = try await ensureService(
                for: configuration,
                database: currentDatabaseName(for: configuration)
            )
            _ = try await runSingleQuery(sql, on: service)

            statusMessage = L(.createDatabaseSucceeded, name)
            await loadDatabases()
            metadataRevision += 1
            return true
        } catch {
            errorMessage = L(.createDatabaseFailed, ErrorPresenter.message(for: error))
            return false
        }
    }

    /// 执行 `ALTER DATABASE`（FR-SESS-05）；成功后刷新数据库列表与对象树。
    @discardableResult
    func alterDatabase(
        name: String,
        alterations: SQLGenerator.DatabaseAlterations
    ) async -> Bool {
        guard let configuration = selectedConnection else {
            errorMessage = L(.stateSelectConnectionFirst)
            return false
        }
        guard let sql = alterDatabaseStatements(name: name, alterations: alterations) else {
            errorMessage = L(.dbPropsInvalid)
            return false
        }

        do {
            let service = try await ensureService(
                for: configuration,
                database: currentDatabaseName(for: configuration)
            )
            try await runStatements(sql, databaseType: configuration.dbType, on: service)

            statusMessage = L(.dbPropsSucceeded, name)
            await loadDatabases()
            metadataRevision += 1
            return true
        } catch {
            errorMessage = L(.dbPropsFailed, ErrorPresenter.message(for: error))
            return false
        }
    }

    /// 执行 `DROP DATABASE`（FR-SESS-05）。
    ///
    /// 调用方必须先完成「手输库名」二次确认；这里只负责执行与**可读的错误归类**
    /// （「还有其他会话连接」等由 `DatabaseAdminHint` 翻成整句提示）。
    @discardableResult
    func dropDatabase(name: String) async -> Bool {
        guard let configuration = selectedConnection else {
            errorMessage = L(.stateSelectConnectionFirst)
            return false
        }
        guard let sql = dropDatabaseStatement(name: name) else {
            errorMessage = L(.createDatabaseInvalid)
            return false
        }

        do {
            let service = try await ensureService(
                for: configuration,
                database: currentDatabaseName(for: configuration)
            )
            try await runStatements(sql, databaseType: configuration.dbType, on: service)

            statusMessage = L(.dropDbSucceeded, name)
            await loadDatabases()
            metadataRevision += 1
            return true
        } catch {
            errorMessage = L(.dropDbFailed, dropDatabaseFailureReason(error))
            return false
        }
    }

    /// 把删库失败归类成可读原因；无法归类时回退为原始错误文本。
    func dropDatabaseFailureReason(_ error: Error) -> String {
        let raw = ErrorPresenter.message(for: error)
        switch DatabaseAdminHint.classify(serverMessage: raw) {
        case .activeConnections:
            return L(.dropDbActiveConnections)
        case .currentDatabase:
            return L(.dropDbCurrentDatabase)
        case .databaseDoesNotExist:
            return L(.dropDbNotExist)
        case .insufficientPrivilege:
            return L(.dropDbNoPrivilege)
        case nil:
            return raw
        }
    }

    /// 查询指定角色在当前库上的已授权限；方言不支持时抛可读错误。
    func loadObjectPrivileges(role rawRole: String) async throws -> [ObjectPrivilege] {
        guard let configuration = selectedConnection else {
            throw AppError.notConnected
        }

        let role = rawRole.trimmingCharacters(in: .whitespacesAndNewlines)
        guard PrivilegeProbe.isValidRoleName(role) else {
            throw AppError.queryFailed(L(.privilegeInvalidRole))
        }

        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        guard let query = dialect.objectPrivilegeQuery(role: role) else {
            throw AppError.notImplemented(L(.privilegeUnsupported))
        }

        let service = try await ensureService(
            for: configuration,
            database: currentDatabaseName(for: configuration)
        )
        let result = try await runSingleQuery(query, on: service)
        return ObjectPrivilegeParser.privileges(from: result)
    }

    /// 执行 `GRANT` / `REVOKE`（FR-SESS-04；界面已先展示预览 SQL）。
    @discardableResult
    func applyPrivilegeChange(
        _ change: SQLGenerator.PrivilegeChange,
        revoke: Bool
    ) async -> Bool {
        guard let configuration = selectedConnection else {
            errorMessage = L(.stateSelectConnectionFirst)
            return false
        }
        guard let sql = privilegeStatement(change, revoke: revoke) else {
            errorMessage = L(.privilegeInvalid)
            return false
        }

        do {
            let service = try await ensureService(
                for: configuration,
                database: currentDatabaseName(for: configuration)
            )
            try await runStatements(sql, databaseType: configuration.dbType, on: service)
            statusMessage = L(.privilegeSucceeded)
            return true
        } catch {
            errorMessage = L(.privilegeFailed, ErrorPresenter.message(for: error))
            return false
        }
    }

    /// 只刷新执行历史（顺带重建「上次成功执行时刻」）。
    func reloadDataTaskRuns() async {
        do {
            dataTaskRuns = try await dataTaskStore.runs()
        } catch {
            dataTaskRuns = []
            dataTaskError = L(.dataTaskLoadFailed, ErrorPresenter.message(for: error))
        }

        var lastSuccess: [UUID: Date] = [:]
        for record in dataTaskRuns where record.status == .succeeded {
            if let previous = lastSuccess[record.taskID], previous >= record.startedAt { continue }
            lastSuccess[record.taskID] = record.startedAt
        }
        dataTaskLastSuccessfulRuns = lastSuccess
    }

    /// 取表 / 视图的列定义（含可空性）；供生成 DDL 与模板使用。
    ///
    /// 单独查一次而不是复用节点树里的列节点：树里的列信息只有类型名，
    /// 拿不到 `is_nullable` —— 少了它，导出的建表语句会悄悄丢掉 NOT NULL。
    func columnSpecs(for object: DatabaseObject) async throws -> [ColumnMeta] {
        guard let configuration = selectedConnection else {
            throw AppError.notConnected
        }
        let database = object.database ?? currentDatabaseName(for: configuration)
        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        let schema = object.schema ?? (configuration.dbType == .postgresql ? "public" : nil)

        let service = try await ensureService(for: configuration, database: database)
        let result = try await runSingleQuery(
            dialect.listColumnsQuery(table: object.name, schema: schema),
            on: service
        )
        return ColumnSpecParser.columns(from: result)
    }

    /// 执行一个对象树动作：生成 SQL 进新页签，或把文本复制到剪贴板。
    ///
    /// **一律不自动执行**；破坏性动作（清空 / 删除）也只是把语句写进编辑器，
    /// 真正运行时还会被 Safe Mode（FR-EXEC-16）再拦一次。
    func performTreeAction(_ action: ObjectTreeAction, on object: DatabaseObject) async {
        guard let configuration = selectedConnection else {
            errorMessage = L(.stateSelectConnectionFirst)
            return
        }
        let dialect = SQLDialectFactory.make(for: configuration.dbType)

        // 需要列的动作：按需加载；加载失败就退回「无列」由 Core 判定（生成 SELECT 仍可用，
        // 生成 INSERT / DDL 会明确失败并提示，而不是猜列）。
        // 视图 / 函数的 DDL 不在"列信息"里 —— 它们的定义体只存在于服务端元数据中，
        // 必须查询取回（FR-META-13）；表仍走「读列 + 拼装」的老路。
        if action == .viewDDL, object.kind == .view || object.kind == .function {
            await openObjectDDL(for: object, dialect: dialect, configuration: configuration)
            return
        }

        var columns: [ColumnMeta] = []
        if action == .selectTemplate || action == .insertTemplate || action == .viewDDL {
            columns = (try? await columnSpecs(for: object)) ?? []
        }
        let target = ObjectTreeTarget(object: object, columns: columns)

        if let text = ObjectTreeActions.copiedText(for: action, target: target, dialect: dialect) {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            statusMessage = L(.objectTreeCopied, text)
            return
        }

        guard let sql = ObjectTreeActions.sql(for: action, target: target, dialect: dialect) else {
            errorMessage = L(.treeActionUnavailable)
            return
        }
        // 「浏览前 N 行」= 对**这一张表**取前 N 行 ⇒ 页签必须记下来源表：结果格的内联编辑
        // （FR-DATA-04）只认 `QueryTab.sourceTable`，没有它就会拒编辑并说「这个结果来自手写 SQL，
        // 无法确定来源表」（2026-09-29 人工点验第 3 条抓到的真缺陷 —— 同一个动作走面板那条路
        // 是带来源表的，只有右键这一条丢）。
        // 模板类动作（生成 SELECT / INSERT 模板）**不带**来源表：执行 INSERT 的结果不是这张表的
        // 行集，附上来源表反而会让结果格误判成可编辑。
        if action == .browseRows {
            openSQLInNewTab(
                sql,
                status: L(.browseSheetBrowsing),
                source: DatabaseObjectRef(schema: object.schema, name: object.name)
            )
        } else {
            openSQLInNewTab(sql)
        }
    }

    /// 命令面板里"需要对象上下文"的三条命令（浏览数据 / 查看 DDL / 合成数据）取目标的方式。
    ///
    /// 面板是全局入口，它**不知道用户在树里选了谁**：所以目标只认对象树当前选中项，
    /// 没有、或类型不够格就直说一句 —— 不猜对象，也不留下一个没人消费的标志位
    /// （那正是这批命令"点了没反应"的成因）。
    func paletteTreeObject(where isEligible: (DatabaseObject) -> Bool) -> DatabaseObject? {
        guard let object = selectedTreeObject, isEligible(object) else {
            statusMessage = L(.paletteNeedsTreeObject)
            return nil
        }
        focusObjectTreeSidebar()
        return object
    }

    /// 会话 / 锁这类"作用在当前连接上"的命令：没连接就直接说，别开一个必然报错的面板。
    func prepareObjectTreePanel() -> Bool {
        guard selectedConnection != nil else {
            statusMessage = L(.stateSelectConnectionFirst)
            return false
        }
        focusObjectTreeSidebar()
        return true
    }

    /// 上述面板都住在**数据库侧栏的对象树**里：命令面板是全局入口，先把它切出来，
    /// 否则请求会落在一个没挂载的视图上 —— 那又是一次"点了没反应"。
    ///
    /// 走 `selectActivityItem` 而不是直接赋值：数据库区在当前档位不可见时，
    /// 它会照实说"当前版本不含数据库"，而不是把界面切到一个画不出来的视图上。
    func focusObjectTreeSidebar() {
        selectActivityItem(.database)
    }

    /// 读目标表结构 → 生成列映射。**映射用 Core 的 `TableImport.plan`**，
    /// 界面不自己写一套"名字对上就映射"的规则（那会与 CLI 的映射漂移）。
    func tableImportPlan(
        table: String,
        schema: String?,
        sourceHeader: [String],
        hasHeader: Bool = true
    ) async throws -> TableImport.Plan {
        guard let configuration = selectedConnection else { throw AppError.notConnected }
        let object = DatabaseObject(
            id: "import:\(schema.map { "\($0)." } ?? "")\(table)",
            name: table,
            kind: .table,
            database: currentDatabaseName(for: configuration),
            schema: schema
        )
        let structure = try await tableStructure(of: object)
        return TableImport.plan(
            table: table,
            schema: schema,
            sourceHeader: sourceHeader,
            targetColumns: structure.map { TableImport.TargetColumn($0) },
            // 文件没有表头 → 只能按位置对（用户显式关掉表头开关才走这条）。
            sourceLayout: hasHeader ? .byName : .byPosition
        )
    }

    /// 安全检查：**用界面上真正会下发的那条语句**过 `ExecutionSafety`。
    ///
    /// 为什么不复用智能体审批闸门：那条路会在批准后**执行审批单里的 SQL**，
    /// 而 COPY 的实际下发由驱动完成（审批单里那条语句根本不能单独执行）。
    /// 手动导入与"在编辑器里敲一条 INSERT"是同一类动作，因此走同一道
    /// `ExecutionSafety`（只读连接直接拒绝、`needsConfirmation` 时二次确认）。
    func tableImportSafetyDecision(_ request: TableImportRequest) -> ExecutionSafety.Decision {
        let databaseType = selectedConnection?.dbType ?? .postgresql
        let dialect: any SQLDialect = SQLDialectFactory.make(for: databaseType)
        let representative: String?
        switch request.mode {
        case .copy:
            representative = TableImport.copyStatement(
                table: request.plan.table,
                schema: request.plan.schema,
                columns: request.plan.mappedColumns.map(\.targetName),
                dialect: dialect
            )
        case .batchInsert:
            // 代表性语句：一条只含映射列、值为 NULL 的 INSERT —— 分类与"是否写操作"
            // 与真实批次完全一致，但不必把几百行真实数据丢进词法扫描。
            let row: [String?] = request.plan.mappedColumns.map { _ in nil }
            representative = TableImport.insertStatement(rows: [row], plan: request.plan, dialect: dialect)
        }
        guard let representative, !representative.isEmpty else { return .allow }
        return ExecutionSafety.check(
            sql: representative,
            databaseType: databaseType,
            policy: executionSafetyPolicy
        )
    }

    /// 启动一次导入。返回"起了 / 需要确认 / 被拒"，**被拒时一定不执行**。
    @discardableResult
    func startTableImport(_ request: TableImportRequest) -> TableImportStart {
        guard !isImportRunning else { return .refused(L(.importRunning)) }
        guard selectedConnection != nil else {
            importError = L(.importNeedsConnection)
            return .refused(L(.importNeedsConnection))
        }
        guard !request.plan.mappedColumns.isEmpty else {
            importError = L(.importNothingMapped)
            return .refused(L(.importNothingMapped))
        }
        if !request.bypassingSafetyCheck {
            let decision = tableImportSafetyDecision(request)
            switch decision {
            case .allow:
                break
            case .needsConfirmation:
                return .needsConfirmation(decision)
            case .refused(let reasons, _):
                let message = reasons.first ?? L(.safetyReadOnlyRefused)
                importError = message
                return .refused(message)
            }
        }

        importError = nil
        importMessage = nil
        importProgress = 0
        importLog = []
        isImportRunning = true
        importTask = Task { [weak self] in
            guard let self else { return }
            await self.performTableImport(request)
        }
        return .started
    }

    func performTableImport(_ request: TableImportRequest) async {
        defer {
            isImportRunning = false
            importTask = nil
        }
        guard let configuration = selectedConnection else {
            importError = L(.importNeedsConnection)
            return
        }
        let dialect: any SQLDialect = SQLDialectFactory.make(for: configuration.dbType)
        let columns = request.plan.mappedColumns.map(\.targetName)
        var written = 0

        do {
            let service: any DatabaseService
            if let importServiceOverride {
                service = importServiceOverride
            } else {
                service = try await ensureService(
                    for: configuration,
                    database: queryDatabase(for: configuration)
                )
            }

            if request.mode == .copy {
                // 驱动的 COPY 自己给表名加引号，表达不了 schema 限定名 ——
                // 与 CLI `import --copy --schema` 同一做法：先在同一个连接上设 search_path。
                if let schema = request.plan.schema, !schema.isEmpty {
                    let statement = "SET search_path TO \(dialect.quoteIdentifier(schema))"
                    appendImportLog(statement)
                    for try await _ in service.execute(statement, options: .default) {}
                }
                appendImportLog(L(.importCopyAtomicNote))
                let payload = TableImport.copyRows(rows: request.rows, plan: request.plan)
                    .map { CopyTextFormat.encode(row: $0) + CopyTextFormat.rowSeparator }
                    .joined()
                appendImportLog(L(.importCopyStarted, request.rows.count, columns.count, payload.utf8.count))
                importProgress = 0.5

                let started = Date()
                try await service.copyFromText(
                    table: request.plan.table,
                    columns: columns,
                    text: payload
                )
                written = request.rows.count
                importProgress = 1
                importMessage = L(.importDoneCopy, written, Date().timeIntervalSince(started))
                return
            }

            let batches = TableImport.batches(request.rows, size: request.plan.batchSize)
            for (index, batch) in batches.enumerated() {
                if Task.isCancelled {
                    importMessage = L(.importCancelled, written)
                    return
                }
                guard let sql = TableImport.insertStatement(rows: batch, plan: request.plan, dialect: dialect) else {
                    importError = L(.importNothingMapped)
                    return
                }
                var tally = AffectedRowsTally()
                for try await event in service.execute(sql, options: .default) {
                    tally.absorb(event)
                }
                // 驱动不报行数时按本批行数计（INSERT 的值个数就是写进去的行数）。
                written += tally.value ?? batch.count
                importProgress = Double(index + 1) / Double(batches.count)
                appendImportLog(L(.importProgress, index + 1, batches.count, written))
            }
            importMessage = L(.importDone, written, batches.count)
        } catch is CancellationError {
            importMessage = L(.importCancelled, written)
        } catch {
            let reason = ErrorPresenter.message(for: error)
            if written > 0, request.mode == .batchInsert {
                // 前面批次已生效：这说明白，别让用户以为"整体回滚了"。
                importMessage = L(.importPartial, written)
            }
            importError = L(.importFailed, reason)
        }
    }

    /// 数据库统计（FR-DIAG-04）：四条只读查询，走方言能力开关。
    ///
    /// 方言不支持（GBase）时给一句人话，而不是把 PG 口径的 SQL 丢过去换回一句莫名其妙的报错。
    /// 某一条拿不到不影响其余三条 —— 诊断面板要的是"有什么看什么"。
    func databaseStats(limit: Int = 20) async throws -> DatabaseStats.Report {
        guard let configuration = selectedConnection else {
            throw AppError.notConnected
        }
        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        guard DatabaseStats.Metric.allCases.contains(where: { dialect.databaseStatsQuery($0, limit: limit) != nil }) else {
            throw AppError.notImplemented(L(.databaseStatsUnsupported, configuration.dbType.displayName))
        }

        let database = currentDatabaseName(for: configuration)
        let service = try await ensureService(for: configuration, database: database)

        func run(_ metric: DatabaseStats.Metric) async -> QueryResult? {
            guard let sql = dialect.databaseStatsQuery(metric, limit: limit) else { return nil }
            return try? await runSingleQuery(sql, on: service)
        }

        return DatabaseStats.report(
            tableSizes: await run(.tableSizes),
            tableScans: await run(.indexHitRate),
            connections: await run(.connections),
            cacheHit: await run(.cacheHitRate),
            limit: limit
        )
    }

    /// 读三类服务器级对象（角色 / 表空间 / 扩展）。
    ///
    /// 与 `databaseStats(limit:)` 同一分工：**查什么由 Core 的方言能力开关决定**
    /// （`ServerObjects.browsePlan`）。不支持的那一类既不发查询、也不编造空列表 ——
    /// Core 给的可读理由原样带回界面，界面才能说「GBase 8a 没有表空间概念」，
    /// 而不是摆一个空表格让人以为「恰好一个都没有」。
    func serverObjectSections(limit: Int = ServerObjects.defaultLimit) async throws -> [ServerObjectSection] {
        guard let configuration = selectedConnection else {
            throw AppError.notConnected
        }
        let dialect = ServerObjectDialectFactory.make(for: configuration.dbType)
        let database = currentDatabaseName(for: configuration)
        let service = try await ensureService(for: configuration, database: database)

        var sections: [ServerObjectSection] = []
        for kind in ServerObjectKind.allCases {
            let plan = ServerObjects.browsePlan(kind, dialect: dialect, limit: limit)
            guard let sql = plan.sql else {
                sections.append(
                    ServerObjectSection(kind: kind, unsupportedReason: plan.unsupportedReason)
                )
                continue
            }
            // 单类失败不影响其它类：与统计面板同一条口径（"有什么看什么"）。
            let result = try? await runSingleQuery(sql, on: service)
            sections.append(
                ServerObjectSection(
                    kind: kind,
                    objects: result.map { ServerObjects.objects(from: $0, kind: kind) } ?? [],
                    approximationNote: plan.note
                )
            )
        }
        return sections
    }

    /// 生成一条写操作的**预览**（语句 / 风险等级 / 提醒）—— **不执行任何东西**。
    ///
    /// 校验与语句构造都在 Core 的 `ServerObjects.plan`：非法名字在这里就变成一条可读的拒绝理由，
    /// 而不是等数据库报错（那会把「名字写错了」说成「权限不足 / 语法错误」）。
    func serverObjectWritePlan(_ request: ServerObjectRequest) throws -> ServerObjectWritePlan {
        guard let configuration = selectedConnection else {
            throw AppError.notConnected
        }
        return ServerObjects.plan(request, dialect: ServerObjectDialectFactory.make(for: configuration.dbType))
    }

    /// 服务器级对象写操作的**统一安全闸门**（FR-EXEC-16 的同一条线）。
    ///
    /// 与「在编辑器里敲一条 `CREATE ROLE`」用的是**同一份策略**：Safe Mode 总开关、
    /// 「所有写操作都确认」、生产标签强制确认、以及只读连接的直接拒绝 —— 判据只有一处
    /// （`Core/ExecutionSafety`），界面层不再各写一套。语句分类走既有的词法判定：
    /// `CREATE` / `ALTER` / `DROP` 属结构变更，`GRANT` / `REVOKE` 属权限变更，都是写操作。
    func serverObjectSafetyDecision(_ command: ServerObjectCommand) -> ExecutionSafety.Decision {
        ExecutionSafety.check(
            sql: command.statement,
            databaseType: selectedConnection?.dbType ?? .postgresql,
            policy: executionSafetyPolicy
        )
    }

    /// 「跳到被引用行…」这一格露不露面的依据（FR-DATA-06）。
    ///
    /// `nil` = 这张表的元数据还没读到 ⇒ 不露；空集 = 读到了、没有外键 ⇒ 也不露。
    /// 两条都归 `ForeignKeyNavigation.entryVisible` 判，视图不自己写一遍。
    func jumpableColumns(for table: DatabaseObjectRef?) -> Set<String>? {
        guard let table else { return nil }
        return foreignKeyColumns[table.qualifiedName]
    }

    /// 读一张表「哪些列真的挂着外键」；读到就缓存，读不到**不缓存**（下次挂载再试）。
    ///
    /// 为什么先读再露：需求原文的验收是「存在外键元数据时才呈现入口」。以前这个入口
    /// 常驻，点下去才说「这一列没有外键」—— 那是把「没做」画成「做了」。
    /// 只读本表的约束（正向）；反向（谁引用我）需要扫整个 schema，属后续版本，不在这里假装。
    func ensureForeignKeyColumns(for table: DatabaseObjectRef) async {
        let key = table.qualifiedName
        if foreignKeyColumns[key] != nil || loadingForeignKeyTables.contains(key) { return }
        loadingForeignKeyTables.insert(key)
        defer { loadingForeignKeyTables.remove(key) }
        guard let edges = try? await foreignKeyEdges(table: table) else { return }
        foreignKeyColumns[key] = ForeignKeyNavigation.forwardColumns(
            table: table.name,
            edges: edges,
            schema: table.schema
        )
    }

    func columnTypeName(schema: String?, table: String, column: String) async -> String {
        guard let configuration = selectedConnection else { return "text" }
        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        guard let query = dialect.tableStructureQuery(table: table, schema: schema) else { return "text" }
        let database = currentDatabaseName(for: configuration)
        guard let service = try? await ensureService(for: configuration, database: database),
              let structure = try? await runSingleQuery(query, on: service) else {
            return "text"
        }
        let definitions = MetadataService.columnDefinitions(from: structure)
        return definitions.first { $0.name.caseInsensitiveCompare(column) == .orderedSame }?.typeName ?? "text"
    }

    /// 抓一张 schema 快照（表 + 列）。界面差异视图的两侧各抓一张，差异计算交给 Core 纯函数。
    ///
    /// 为什么快照在 App 侧编排而不是 Core：它要**真的连库跑查询**，而 Core 只管纯逻辑。
    /// 解析仍复用 Core 的 `MetadataService.columnDefinitions`（既有单测），不另写一套。
    func schemaSnapshot(
        connectionID: UUID,
        database: String,
        schema: String
    ) async throws -> SchemaSnapshot {
        guard let configuration = connections.first(where: { $0.id == connectionID }) else {
            throw AppError.notConnected
        }
        return try await captureSnapshot(configuration: configuration, database: database, schema: schema)
    }

    /// 两侧对比并生成同步脚本：先各抓一张快照，再走 Core 的 `SchemaDiffer.plan`。
    ///
    /// `allowsDrop` **默认 false**：需求原文是"默认不动目标库多出来的表"，
    /// 删除必须由用户显式打开 —— 这里不做任何"聪明"的默认。
    func schemaDiffPlan(
        sourceConnectionID: UUID,
        sourceDatabase: String,
        targetConnectionID: UUID,
        targetDatabase: String,
        schema: String,
        allowsDrop: Bool
    ) async throws -> SchemaSyncPlan {
        guard let sourceConfiguration = connections.first(where: { $0.id == sourceConnectionID }),
              let targetConfiguration = connections.first(where: { $0.id == targetConnectionID }) else {
            throw AppError.notConnected
        }
        let expected = try await captureSnapshot(
            configuration: sourceConfiguration,
            database: sourceDatabase,
            schema: schema
        )
        let actual = try await captureSnapshot(
            configuration: targetConfiguration,
            database: targetDatabase,
            schema: schema
        )
        return SchemaDiffer.plan(
            left: expected,
            right: actual,
            allowDrop: allowsDrop,
            dialect: SQLDialectFactory.make(for: targetConfiguration.dbType)
        )
    }

    func currentDatabaseName(for configuration: ConnectionConfig) -> String {
        serverInfos[configuration.id]?.database ?? configuration.database
    }

    /// 枚举当前服务器上当前登录用户可连接的数据库（方言层按权限过滤）。
    func loadDatabases() async {
        guard let configuration = selectedConnection else {
            setIfChanged(\.availableDatabases, [])
            setIfChanged(\.selectedDatabase, nil)
            setIfChanged(\.databaseError, nil)
            return
        }

        setIfChanged(\.isLoadingDatabases, true)
        setIfChanged(\.databaseError, nil)
        defer { setIfChanged(\.isLoadingDatabases, false) }

        do {
            let service = try await ensureService(for: configuration)
            let dialect = SQLDialectFactory.make(for: configuration.dbType)
            let result = try await runSingleQuery(dialect.listDatabasesQuery(), on: service)

            let names = result.rows.compactMap { row -> String? in
                guard let value = row.first ?? nil, !value.isEmpty else { return nil }
                return value
            }
            setIfChanged(\.availableDatabases, names)

            let preferred = selectedDatabase
                ?? serverInfos[configuration.id]?.database
                ?? configuration.database

            if names.isEmpty {
                setIfChanged(\.selectedDatabase, configuration.database)
            } else if names.contains(preferred) {
                setIfChanged(\.selectedDatabase, preferred)
            } else {
                setIfChanged(\.selectedDatabase, serverInfos[configuration.id]?.database ?? names.first)
            }
        } catch {
            // 取消（`.task(id:)` 在连接切换 / 视图重建时必然发生）**不是故障**，不写错误状态。
            guard !CancellationNoise.isNoise(error, taskIsCancelled: Task.isCancelled) else { return }
            setIfChanged(\.availableDatabases, [])
            setIfChanged(\.databaseError, ErrorPresenter.message(for: error))
        }
    }

    /// 重载一个页签的正文（`force` = 人已表态"以磁盘为准"）。
    ///
    /// **有未保存改动就不覆盖** —— 只记进 `diskChangedTabIDs` 由界面问人：丢数据不可逆，
    /// "编辑器看着没变"只是误会，两者不对等，所以这里一律站人这一边。
    func reloadTab(at index: Int, force: Bool) {
        guard tabs.indices.contains(index), let url = tabs[index].fileURL else { return }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let id = tabs[index].id
        if text == tabs[index].sql {
            // 内容没变（多半是**自己刚存的**触发的事件）⇒ 只清标记，不动正文。
            diskChangedTabIDs.remove(id)
            return
        }
        if tabs[index].isDirty && !force {
            diskChangedTabIDs.insert(id)
            statusMessage = L(.workspaceDiskChangedHint, url.lastPathComponent)
            return
        }
        tabs[index].sql = text
        tabs[index].isDirty = false
        diskChangedTabIDs.remove(id)
        statusMessage = L(.workspaceReloadedFromDisk, url.lastPathComponent)
    }

    /// 人确认「以磁盘为准重载这一页签」。
    func reloadTabFromDisk(id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        reloadTab(at: index, force: true)
    }

    /// 读提醒（`NoteLibrary.reminders()`：**库不存在 ⇒ 空表**，不顺手建库）。
    ///
    /// 一条任务上有多条提醒时取**最早建的那一条**：界面那一枚标记只回答「有没有」，
    /// 多条并存是提醒编辑器（本片之外）的事。
    func reloadReminders() async {
        guard notesEnabled else {
            todoReminders = [:]
            return
        }
        do {
            let all = try await NoteLibrary.defaultLibrary().reminders()
            let byTodo = all.compactMap { reminder in
                reminder.owner.todoID.map { ($0, reminder) }
            }
            todoReminders = Dictionary(byTodo, uniquingKeysWith: { $0.createdAt <= $1.createdAt ? $0 : $1 })
        } catch {
            todoReminders = [:]
            errorMessage = ErrorPresenter.message(for: error)
        }
    }
}

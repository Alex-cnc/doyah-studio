import AppKit
import Foundation
import DoyahCore

// MARK: - 元数据族：许可证 / 数据任务执行历史 / 列与树动作 / 表导入 / 页签重载
extension MetadataFeature {

    // MARK: - 许可证

    /// 重新读许可证 —— 用户刚把许可证文件放进去时用，**不用重启**。
    public func reloadLicense() {
        guard let host else { return }
        host.licenseLoad = LicenseLoader.load(language: host.uiLanguage)
        host.ensureActivitySelectionVisible()
        host.statusMessage = licenseSummary
    }

    // MARK: - 数据任务执行历史

    /// 只刷新执行历史（顺带重建「上次成功执行时刻」）。
    public func reloadDataTaskRuns() async {
        do {
            dataTaskRuns = try await dataTaskStore.runs()
        } catch {
            dataTaskRuns = []
            dataTaskError = L(.dataTaskLoadFailed, host?.errorText(for: error) ?? error.localizedDescription)
        }

        var lastSuccess: [UUID: Date] = [:]
        for record in dataTaskRuns where record.status == .succeeded {
            if let previous = lastSuccess[record.taskID], previous >= record.startedAt { continue }
            lastSuccess[record.taskID] = record.startedAt
        }
        dataTaskLastSuccessfulRuns = lastSuccess
    }

    // MARK: - 列定义

    /// 取表 / 视图的列定义（含可空性）；供生成 DDL 与模板使用。
    ///
    /// 单独查一次而不是复用节点树里的列节点：树里的列信息只有类型名，
    /// 拿不到 `is_nullable` —— 少了它，导出的建表语句会悄悄丢掉 NOT NULL。
    public func columnSpecs(for object: DatabaseObject) async throws -> [ColumnMeta] {
        guard let host, let configuration = host.selectedConnection else {
            throw AppError.notConnected
        }
        let database = object.database ?? currentDatabaseName(for: configuration)
        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        let schema = object.schema ?? (configuration.dbType == .postgresql ? "public" : nil)

        let service = try await host.ensureService(for: configuration, database: database)
        let result = try await host.runSingleQuery(
            dialect.listColumnsQuery(table: object.name, schema: schema),
            on: service
        )
        return ColumnSpecParser.columns(from: result)
    }

    // MARK: - 对象树动作

    /// 执行一个对象树动作：生成 SQL 进新页签，或把文本复制到剪贴板。
    ///
    /// **一律不自动执行**；破坏性动作（清空 / 删除）也只是把语句写进编辑器，
    /// 真正运行时还会被 Safe Mode（FR-EXEC-16）再拦一次。
    public func performTreeAction(_ action: ObjectTreeAction, on object: DatabaseObject) async {
        guard let host, let configuration = host.selectedConnection else {
            host?.errorMessage = L(.stateSelectConnectionFirst)
            return
        }
        let dialect = SQLDialectFactory.make(for: configuration.dbType)

        // 需要列的动作：按需加载；加载失败就退回「无列」由 Core 判定（生成 SELECT 仍可用，
        // 生成 INSERT / DDL 会明确失败并提示，而不是猜列）。
        // 视图 / 函数的 DDL 不在"列信息"里 —— 它们的定义体只存在于服务端元数据中，
        // 必须查询取回（FR-META-13）；表仍走「读列 + 拼装」的老路。
        if action == .viewDDL, object.kind == .view || object.kind == .function {
            await host.openObjectDDL(for: object, dialect: dialect, configuration: configuration)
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
            host.statusMessage = L(.objectTreeCopied, text)
            return
        }

        guard let sql = ObjectTreeActions.sql(for: action, target: target, dialect: dialect) else {
            host.errorMessage = L(.treeActionUnavailable)
            return
        }
        // 「浏览前 N 行」= 对**这一张表**取前 N 行 ⇒ 页签必须记下来源表：结果格的内联编辑
        // （FR-DATA-04）只认 `QueryTab.sourceTable`，没有它就会拒编辑并说「这个结果来自手写 SQL，
        // 无法确定来源表」（2026-09-29 人工点验第 3 条抓到的真缺陷 —— 同一个动作走面板那条路
        // 是带来源表的，只有右键这一条丢）。
        // 模板类动作（生成 SELECT / INSERT 模板）**不带**来源表：执行 INSERT 的结果不是这张表的
        // 行集，附上来源表反而会让结果格误判成可编辑。
        if action == .browseRows {
            host.openSQLInNewTab(
                sql,
                status: L(.browseSheetBrowsing),
                execute: false,
                source: DatabaseObjectRef(schema: object.schema, name: object.name)
            )
        } else {
            host.openSQLInNewTab(sql, status: nil, execute: false, source: nil)
        }
    }

    /// 命令面板里"需要对象上下文"的三条命令（浏览数据 / 查看 DDL / 合成数据）取目标的方式。
    ///
    /// 面板是全局入口，它**不知道用户在树里选了谁**：所以目标只认对象树当前选中项，
    /// 没有、或类型不够格就直说一句 —— 不猜对象，也不留下一个没人消费的标志位
    /// （那正是这批命令"点了没反应"的成因）。
    public func paletteTreeObject(where isEligible: (DatabaseObject) -> Bool) -> DatabaseObject? {
        guard let host, let object = host.selectedTreeObject, isEligible(object) else {
            host?.statusMessage = L(.paletteNeedsTreeObject)
            return nil
        }
        focusObjectTreeSidebar()
        return object
    }

    /// 会话 / 锁这类"作用在当前连接上"的命令：没连接就直接说，别开一个必然报错的面板。
    public func prepareObjectTreePanel() -> Bool {
        guard host?.selectedConnection != nil else {
            host?.statusMessage = L(.stateSelectConnectionFirst)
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
    public func focusObjectTreeSidebar() {
        host?.selectActivityItem(.database)
    }

    // MARK: - 表导入

    /// 读目标表结构 → 生成列映射。**映射用 Core 的 `TableImport.plan`**，
    /// 界面不自己写一套"名字对上就映射"的规则（那会与 CLI 的映射漂移）。
    public func tableImportPlan(
        table: String,
        schema: String?,
        sourceHeader: [String],
        hasHeader: Bool = true
    ) async throws -> TableImport.Plan {
        guard let host, let configuration = host.selectedConnection else { throw AppError.notConnected }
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
    public func tableImportSafetyDecision(_ request: TableImportRequest) -> ExecutionSafety.Decision {
        let databaseType = host?.selectedConnection?.dbType ?? .postgresql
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
    public func startTableImport(_ request: TableImportRequest) -> TableImportStart {
        guard let host else { return .refused(L(.stateSelectConnectionFirst)) }
        guard !host.isImportRunning else { return .refused(L(.importRunning)) }
        guard host.selectedConnection != nil else {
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
        host.importProgress = 0
        host.importLog = []
        host.isImportRunning = true
        importTask = Task { [weak self] in
            guard let self else { return }
            await self.performTableImport(request)
        }
        return .started
    }

    /// 真执行（`startTableImport` 起的那条 `Task` 走这里）。
    func performTableImport(_ request: TableImportRequest) async {
        defer {
            host?.isImportRunning = false
            importTask = nil
        }
        guard let host, let configuration = host.selectedConnection else {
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
                service = try await host.ensureService(
                    for: configuration,
                    database: host.queryDatabase(for: configuration)
                )
            }

            if request.mode == .copy {
                // 驱动的 COPY 自己给表名加引号，表达不了 schema 限定名 ——
                // 与 CLI `import --copy --schema` 同一做法：先在同一个连接上设 search_path。
                if let schema = request.plan.schema, !schema.isEmpty {
                    let statement = "SET search_path TO \(dialect.quoteIdentifier(schema))"
                    host.appendImportLog(statement)
                    for try await _ in service.execute(statement, options: .default) {}
                }
                host.appendImportLog(L(.importCopyAtomicNote))
                let payload = TableImport.copyRows(rows: request.rows, plan: request.plan)
                    .map { CopyTextFormat.encode(row: $0) + CopyTextFormat.rowSeparator }
                    .joined()
                host.appendImportLog(L(.importCopyStarted, request.rows.count, columns.count, payload.utf8.count))
                host.importProgress = 0.5

                let started = Date()
                try await service.copyFromText(
                    table: request.plan.table,
                    columns: columns,
                    text: payload
                )
                written = request.rows.count
                host.importProgress = 1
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
                host.importProgress = Double(index + 1) / Double(batches.count)
                host.appendImportLog(L(.importProgress, index + 1, batches.count, written))
            }
            importMessage = L(.importDone, written, batches.count)
        } catch is CancellationError {
            importMessage = L(.importCancelled, written)
        } catch {
            let reason = host.errorText(for: error)
            if written > 0, request.mode == .batchInsert {
                // 前面批次已生效：这说明白，别让用户以为"整体回滚了"。
                importMessage = L(.importPartial, written)
            }
            importError = L(.importFailed, reason)
        }
    }

    // MARK: - 外键导航

    /// 「跳到被引用行…」这一格露不露面的依据（FR-DATA-06）。
    ///
    /// `nil` = 这张表的元数据还没读到 ⇒ 不露；空集 = 读到了、没有外键 ⇒ 也不露。
    /// 两条都归 `ForeignKeyNavigation.entryVisible` 判，视图不自己写一遍。
    public func jumpableColumns(for table: DatabaseObjectRef?) -> Set<String>? {
        guard let host, let table else { return nil }
        return host.foreignKeyColumns[table.qualifiedName]
    }

    /// 读一张表「哪些列真的挂着外键」；读到就缓存，读不到**不缓存**（下次挂载再试）。
    ///
    /// 为什么先读再露：需求原文的验收是「存在外键元数据时才呈现入口」。以前这个入口
    /// 常驻，点下去才说「这一列没有外键」—— 那是把「没做」画成「做了」。
    /// 只读本表的约束（正向）；反向（谁引用我）需要扫整个 schema，属后续版本，不在这里假装。
    public func ensureForeignKeyColumns(for table: DatabaseObjectRef) async {
        guard let host else { return }
        let key = table.qualifiedName
        if host.foreignKeyColumns[key] != nil || loadingForeignKeyTables.contains(key) { return }
        loadingForeignKeyTables.insert(key)
        defer { loadingForeignKeyTables.remove(key) }
        guard let edges = try? await host.foreignKeyEdges(table: table) else { return }
        host.foreignKeyColumns[key] = ForeignKeyNavigation.forwardColumns(
            table: table.name,
            edges: edges,
            schema: table.schema
        )
    }

    /// 某一列的类型名（生成 DDL / 模板时用）；拿不到时退回 `text`。
    public func columnTypeName(schema: String?, table: String, column: String) async -> String {
        guard let host, let configuration = host.selectedConnection else { return "text" }
        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        guard let query = dialect.tableStructureQuery(table: table, schema: schema) else { return "text" }
        let database = currentDatabaseName(for: configuration)
        guard let service = try? await host.ensureService(for: configuration, database: database),
              let structure = try? await host.runSingleQuery(query, on: service) else {
            return "text"
        }
        let definitions = MetadataService.columnDefinitions(from: structure)
        return definitions.first { $0.name.caseInsensitiveCompare(column) == .orderedSame }?.typeName ?? "text"
    }

    // MARK: - 页签从磁盘重载

    /// 重载一个页签的正文（`force` = 人已表态"以磁盘为准"）。
    ///
    /// **有未保存改动就不覆盖** —— 只记进 `diskChangedTabIDs` 由界面问人：丢数据不可逆，
    /// "编辑器看着没变"只是误会，两者不对等，所以这里一律站人这一边。
    public func reloadTab(at index: Int, force: Bool) {
        let tabs = host?.metadataTabs ?? []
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
            host?.statusMessage = L(.workspaceDiskChangedHint, url.lastPathComponent)
            return
        }
        host?.rewriteTab(id: id, sql: text, isDirty: false)
        diskChangedTabIDs.remove(id)
        host?.statusMessage = L(.workspaceReloadedFromDisk, url.lastPathComponent)
    }

    /// 人确认「以磁盘为准重载这一页签」。
    public func reloadTabFromDisk(id: UUID) {
        let tabs = host?.metadataTabs ?? []
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        reloadTab(at: index, force: true)
    }
}

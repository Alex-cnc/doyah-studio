import Foundation
import DoyahCore

// MARK: - 元数据族：对象树的连接 / 建库 / 权限 / 统计 / 服务端对象 / 库列表
extension MetadataFeature {

    // MARK: - 对象树的连接 / 断开 / 建库权限

    /// 右键菜单「连接」：按当前连接/数据库建立连接，并顺带刷新建库权限。
    public func connectObjectTree() async {
        guard let host, let configuration = host.selectedConnection else {
            host?.errorMessage = L(.stateSelectConnectionFirst)
            return
        }

        host.applyConnectionState(.connecting)
        do {
            let database = currentDatabaseName(for: configuration)
            _ = try await host.ensureService(for: configuration, database: database)
            host.applyConnectionState(.connected)
            host.statusMessage = L(
                .objectTreeStatusConnected,
                configuration.displayTitle(untitled: L(.connectionUntitled))
            )
            await refreshDatabaseCreationPermission()
        } catch {
            host.applyConnectionState(.failed)
            host.errorMessage = host.errorText(for: error)
        }
    }

    /// 右键菜单「断开」：释放该连接的所有服务实例（含对象树按需建立的其它库连接）。
    public func disconnectObjectTree() async {
        guard let host, let configuration = host.selectedConnection else { return }

        host.invalidateService(for: configuration.id)
        host.applyConnectionState(.disconnected)
        host.serverInfos[configuration.id] = nil
        host.canCreateDatabase = nil
        host.statusMessage = L(
            .objectTreeStatusDisconnected,
            configuration.displayTitle(untitled: L(.connectionUntitled))
        )
    }

    /// 探测「当前用户能否创建数据库」，结果写回宿主的 `canCreateDatabase`（FR-META-11）。
    ///
    /// 探测失败或方言不支持时置为 nil：按「未知 = 不呈现」处理，避免给出会失败的入口。
    public func refreshDatabaseCreationPermission() async {
        guard let host, let configuration = host.selectedConnection else {
            host?.canCreateDatabase = nil
            return
        }

        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        guard let query = dialect.databaseCreationPrivilegeQuery() else {
            host.canCreateDatabase = nil
            return
        }

        do {
            let service = try await host.ensureService(
                for: configuration,
                database: currentDatabaseName(for: configuration)
            )
            let result = try await host.runSingleQuery(query, on: service)
            host.canCreateDatabase = PrivilegeProbe.databaseCreationAllowed(
                from: result.rows.first?.first ?? nil
            )
        } catch {
            host.canCreateDatabase = nil
        }
    }

    // MARK: - 建库 / 改库 / 删库

    /// 右键菜单「新建数据库」：执行 `CREATE DATABASE`，成功后刷新数据库列表与对象树。
    @discardableResult
    public func createDatabase(named rawName: String) async -> Bool {
        guard let host, let configuration = host.selectedConnection else {
            host?.errorMessage = L(.stateSelectConnectionFirst)
            return false
        }

        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard PrivilegeProbe.isValidDatabaseName(name) else {
            host.errorMessage = L(.createDatabaseInvalid)
            return false
        }

        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        let sql = "CREATE DATABASE \(dialect.quoteIdentifier(name))"

        do {
            let service = try await host.ensureService(
                for: configuration,
                database: currentDatabaseName(for: configuration)
            )
            _ = try await host.runSingleQuery(sql, on: service)

            host.statusMessage = L(.createDatabaseSucceeded, name)
            await loadDatabases()
            metadataRevision += 1
            return true
        } catch {
            host.errorMessage = L(.createDatabaseFailed, host.errorText(for: error))
            return false
        }
    }

    /// 执行 `ALTER DATABASE`（FR-SESS-05）；成功后刷新数据库列表与对象树。
    @discardableResult
    public func alterDatabase(
        name: String,
        alterations: SQLGenerator.DatabaseAlterations
    ) async -> Bool {
        guard let host, let configuration = host.selectedConnection else {
            host?.errorMessage = L(.stateSelectConnectionFirst)
            return false
        }
        guard let sql = host.alterDatabaseStatements(name: name, alterations: alterations) else {
            host.errorMessage = L(.dbPropsInvalid)
            return false
        }

        do {
            let service = try await host.ensureService(
                for: configuration,
                database: currentDatabaseName(for: configuration)
            )
            try await host.runStatements(sql, databaseType: configuration.dbType, on: service)

            host.statusMessage = L(.dbPropsSucceeded, name)
            await loadDatabases()
            metadataRevision += 1
            return true
        } catch {
            host.errorMessage = L(.dbPropsFailed, host.errorText(for: error))
            return false
        }
    }

    /// 执行 `DROP DATABASE`（FR-SESS-05）。
    ///
    /// 调用方必须先完成「手输库名」二次确认；这里只负责执行与**可读的错误归类**
    /// （「还有其他会话连接」等由 `DatabaseAdminHint` 翻成整句提示）。
    @discardableResult
    public func dropDatabase(name: String) async -> Bool {
        guard let host, let configuration = host.selectedConnection else {
            host?.errorMessage = L(.stateSelectConnectionFirst)
            return false
        }
        guard let sql = host.dropDatabaseStatement(name: name, ifExists: true) else {
            host.errorMessage = L(.createDatabaseInvalid)
            return false
        }

        do {
            let service = try await host.ensureService(
                for: configuration,
                database: currentDatabaseName(for: configuration)
            )
            try await host.runStatements(sql, databaseType: configuration.dbType, on: service)

            host.statusMessage = L(.dropDbSucceeded, name)
            await loadDatabases()
            metadataRevision += 1
            return true
        } catch {
            host.errorMessage = L(.dropDbFailed, dropDatabaseFailureReason(error))
            return false
        }
    }

    /// 把删库失败归类成可读原因；无法归类时回退为原始错误文本。
    public func dropDatabaseFailureReason(_ error: Error) -> String {
        let raw = host?.errorText(for: error) ?? error.localizedDescription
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

    // MARK: - 权限

    /// 查询指定角色在当前库上的已授权限；方言不支持时抛可读错误。
    public func loadObjectPrivileges(role rawRole: String) async throws -> [ObjectPrivilege] {
        guard let host, let configuration = host.selectedConnection else {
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

        let service = try await host.ensureService(
            for: configuration,
            database: currentDatabaseName(for: configuration)
        )
        let result = try await host.runSingleQuery(query, on: service)
        return ObjectPrivilegeParser.privileges(from: result)
    }

    /// 执行 `GRANT` / `REVOKE`（FR-SESS-04；界面已先展示预览 SQL）。
    @discardableResult
    public func applyPrivilegeChange(
        _ change: SQLGenerator.PrivilegeChange,
        revoke: Bool
    ) async -> Bool {
        guard let host, let configuration = host.selectedConnection else {
            host?.errorMessage = L(.stateSelectConnectionFirst)
            return false
        }
        guard let sql = host.privilegeStatement(change, revoke: revoke) else {
            host.errorMessage = L(.privilegeInvalid)
            return false
        }

        do {
            let service = try await host.ensureService(
                for: configuration,
                database: currentDatabaseName(for: configuration)
            )
            try await host.runStatements(sql, databaseType: configuration.dbType, on: service)
            host.statusMessage = L(.privilegeSucceeded)
            return true
        } catch {
            host.errorMessage = L(.privilegeFailed, host.errorText(for: error))
            return false
        }
    }

    // MARK: - 统计 / 服务端对象

    /// 数据库统计（FR-DIAG-04）：四条只读查询，走方言能力开关。
    ///
    /// 方言不支持（GBase）时给一句人话，而不是把 PG 口径的 SQL 丢过去换回一句莫名其妙的报错。
    /// 某一条拿不到不影响其余三条 —— 诊断面板要的是"有什么看什么"。
    public func databaseStats(limit: Int = 20) async throws -> DatabaseStats.Report {
        guard let host, let configuration = host.selectedConnection else {
            throw AppError.notConnected
        }
        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        guard DatabaseStats.Metric.allCases.contains(where: { dialect.databaseStatsQuery($0, limit: limit) != nil }) else {
            throw AppError.notImplemented(L(.databaseStatsUnsupported, configuration.dbType.displayName))
        }

        let database = currentDatabaseName(for: configuration)
        let service = try await host.ensureService(for: configuration, database: database)

        func run(_ metric: DatabaseStats.Metric) async -> QueryResult? {
            guard let sql = dialect.databaseStatsQuery(metric, limit: limit) else { return nil }
            return try? await host.runSingleQuery(sql, on: service)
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
    public func serverObjectSections(limit: Int = ServerObjects.defaultLimit) async throws -> [ServerObjectSection] {
        guard let host, let configuration = host.selectedConnection else {
            throw AppError.notConnected
        }
        let dialect = ServerObjectDialectFactory.make(for: configuration.dbType)
        let database = currentDatabaseName(for: configuration)
        let service = try await host.ensureService(for: configuration, database: database)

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
            let result = try? await host.runSingleQuery(sql, on: service)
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
    public func serverObjectWritePlan(_ request: ServerObjectRequest) throws -> ServerObjectWritePlan {
        guard let host, let configuration = host.selectedConnection else {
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
    public func serverObjectSafetyDecision(_ command: ServerObjectCommand) -> ExecutionSafety.Decision {
        ExecutionSafety.check(
            sql: command.statement,
            databaseType: host?.selectedConnection?.dbType ?? .postgresql,
            policy: executionSafetyPolicy
        )
    }

    // MARK: - 库快照对比

    /// 抓一张 schema 快照（表 + 列）。界面差异视图的两侧各抓一张，差异计算交给 Core 纯函数。
    ///
    /// 为什么快照在 App 侧编排而不是 Core：它要**真的连库跑查询**，而 Core 只管纯逻辑。
    /// 解析仍复用 Core 的 `MetadataService.columnDefinitions`（既有单测），不另写一套。
    public func schemaSnapshot(
        connectionID: UUID,
        database: String,
        schema: String
    ) async throws -> SchemaSnapshot {
        guard let host, let configuration = host.connections.first(where: { $0.id == connectionID }) else {
            throw AppError.notConnected
        }
        return try await host.captureSnapshot(configuration: configuration, database: database, schema: schema)
    }

    /// 两侧对比并生成同步脚本：先各抓一张快照，再走 Core 的 `SchemaDiffer.plan`。
    ///
    /// `allowsDrop` **默认 false**：需求原文是"默认不动目标库多出来的表"，
    /// 删除必须由用户显式打开 —— 这里不做任何"聪明"的默认。
    public func schemaDiffPlan(
        sourceConnectionID: UUID,
        sourceDatabase: String,
        targetConnectionID: UUID,
        targetDatabase: String,
        schema: String,
        allowsDrop: Bool
    ) async throws -> SchemaSyncPlan {
        guard let host,
              let sourceConfiguration = host.connections.first(where: { $0.id == sourceConnectionID }),
              let targetConfiguration = host.connections.first(where: { $0.id == targetConnectionID }) else {
            throw AppError.notConnected
        }
        let expected = try await host.captureSnapshot(
            configuration: sourceConfiguration,
            database: sourceDatabase,
            schema: schema
        )
        let actual = try await host.captureSnapshot(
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

    // MARK: - 库列表

    /// 当前查询目标库的默认名（服务器读数优先，否则连接配置里那个）。
    public func currentDatabaseName(for configuration: ConnectionConfig) -> String {
        host?.serverInfos[configuration.id]?.database ?? configuration.database
    }

    /// 枚举当前服务器上当前登录用户可连接的数据库（方言层按权限过滤）。
    ///
    /// 四格状态（可用列表 / 选中库 / 加载中 / 错误）都归宿主，写入一律「只在真的变了才写」——
    /// 与宿主原来的 `setIfChanged` 同一条口径（一次加载写四次不该导致四次重绘）。
    public func loadDatabases() async {
        guard let host else { return }
        guard let configuration = host.selectedConnection else {
            setIfChanged(host.availableDatabases, []) { host.availableDatabases = $0 }
            setIfChanged(host.selectedDatabase, nil) { host.selectedDatabase = $0 }
            setIfChanged(host.databaseError, nil) { host.databaseError = $0 }
            return
        }

        setIfChanged(host.isLoadingDatabases, true) { host.isLoadingDatabases = $0 }
        setIfChanged(host.databaseError, nil) { host.databaseError = $0 }
        defer { setIfChanged(host.isLoadingDatabases, false) { host.isLoadingDatabases = $0 } }

        do {
            let service = try await host.ensureService(for: configuration, database: nil)
            let dialect = SQLDialectFactory.make(for: configuration.dbType)
            let result = try await host.runSingleQuery(dialect.listDatabasesQuery(), on: service)

            let names = result.rows.compactMap { row -> String? in
                guard let value = row.first ?? nil, !value.isEmpty else { return nil }
                return value
            }
            setIfChanged(host.availableDatabases, names) { host.availableDatabases = $0 }

            let preferred = host.selectedDatabase
                ?? host.serverInfos[configuration.id]?.database
                ?? configuration.database

            if names.isEmpty {
                setIfChanged(host.selectedDatabase, configuration.database) { host.selectedDatabase = $0 }
            } else if names.contains(preferred) {
                setIfChanged(host.selectedDatabase, preferred) { host.selectedDatabase = $0 }
            } else {
                setIfChanged(host.selectedDatabase, host.serverInfos[configuration.id]?.database ?? names.first) {
                    host.selectedDatabase = $0
                }
            }
        } catch {
            // 取消（`.task(id:)` 在连接切换 / 视图重建时必然发生）**不是故障**，不写错误状态。
            guard !CancellationNoise.isNoise(error, taskIsCancelled: Task.isCancelled) else { return }
            setIfChanged(host.availableDatabases, []) { host.availableDatabases = $0 }
            setIfChanged(host.databaseError, host.errorText(for: error)) { host.databaseError = $0 }
        }
    }
}

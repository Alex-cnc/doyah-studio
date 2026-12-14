import Foundation
import DoyahCore

// MARK: - SQL 生成预览 / 执行一条语句 / 慢查询 / 服务端对象 / 维护任务

extension QueryFeature {

    /// 生成 `ALTER DATABASE` 语句，供界面**执行前预览**（不执行）。
    public func alterDatabaseStatements(
        name: String,
        alterations: SQLGenerator.DatabaseAlterations
    ) -> String? {
        guard let configuration = selectedConnection else { return nil }
        return SQLGenerator.alterDatabase(
            name: name,
            alterations: alterations,
            dialect: SQLDialectFactory.make(for: configuration.dbType)
        )
    }

    /// 生成 `DROP DATABASE` 语句，供界面**执行前预览**（不执行）。
    public func dropDatabaseStatement(name: String, ifExists: Bool = true) -> String? {
        guard let configuration = selectedConnection else { return nil }
        return SQLGenerator.dropDatabase(
            name: name,
            ifExists: ifExists,
            dialect: SQLDialectFactory.make(for: configuration.dbType)
        )
    }

    /// 生成 `GRANT` / `REVOKE` 语句，供界面**执行前预览**（不执行）。
    public func privilegeStatement(
        _ change: SQLGenerator.PrivilegeChange,
        revoke: Bool
    ) -> String? {
        guard let configuration = selectedConnection else { return nil }
        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        return revoke
            ? SQLGenerator.revoke(change, dialect: dialect)
            : SQLGenerator.grant(change, dialect: dialect)
    }

    /// 与 `runStatements` 同一条下发路径，额外把影响行数累加起来。
    public func runStatementsCountingAffected(
        _ sql: String,
        databaseType: DatabaseType,
        on service: any DatabaseService
    ) async throws -> Int? {
        let statements = StatementSplitter(databaseType: databaseType).split(sql)
        var tally = AffectedRowsTally()
        for statement in statements {
            for try await event in service.execute(statement.sql, options: .default) {
                tally.absorb(event)      // 计数只有这一处（R-32）
            }
        }
        return tally.value
    }

    /// 执行一条已获批的任务写入，随后（若配了导出目录）把产物写进授权目录并记执行历史。
    public func executeApprovedDataTask(_ pending: PendingDataTaskRun) async {
        do {
            let rowsWritten = try await host?.executeApprovedAgentAction(pending.writeSQL)
            await host?.finishApprovedDataTaskRun(pending, rowsWritten: rowsWritten)
        } catch {
            await host?.failDataTaskRun(pending, message: failureText(error))
        }
    }

    /// 「取消当前语句」：温和（语句被中断，连接还在）。返回**空串表示成功**，否则是可读错误。
    ///
    /// 为什么用"空串=成功"这种不优雅的约定：这个方法被面板直接用来填错误区，
    /// 成功时不该弹任何东西；返回 `String?` 会让调用方写成两层判断，反而更容易漏。
    public func cancelSessionStatement(pid: Int) async -> String {
        await host?.runSessionCancelSignal(pid: pid) ?? ""
    }

    /// 逐条执行管理类语句。
    ///
    /// `ALTER DATABASE` 会被生成器拆成多条，因此走 `StatementSplitter` 逐条下发；
    /// 这类语句没有结果集，事件丢弃即可，服务端报错会从流里抛出。
    public func runStatements(
        _ sql: String,
        databaseType: DatabaseType,
        on service: any DatabaseService
    ) async throws {
        let statements = StatementSplitter(databaseType: databaseType).split(sql)
        for statement in statements {
            for try await _ in service.execute(statement.sql, options: .default) {}
        }
    }

    /// 慢查询排行：先判扩展在不在，再按口径取前 N 条。
    ///
    /// 排序口径与列名适配全在 `Core/SlowQueryReport`（按服务器主版本选 `total_time` /
    /// `total_exec_time`），这里只做「取哪一经、发给谁、拿不到怎么说」。
    public func slowQueryRanking(
        sort: SlowQueryReport.Sort = .totalTime,
        limit: Int = 20
    ) async throws -> SlowQueryOutcome {
        guard let configuration = selectedConnection else { throw AppError.notConnected }
        guard configuration.dbType == .postgresql else {
            return .unsupported(L(.slowQueryUnsupported, configuration.dbType.displayName))
        }
        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        let service = try await ensureService(
            for: configuration,
            database: currentDatabaseName(for: configuration)
        )

        let availability = try await runSingleQuery(SlowQueryReport.extensionCheckQuery, on: service)
        guard SlowQueryReport.isExtensionInstalled(availability) else {
            return .missingExtension(SlowQueryReport.missingExtensionMessage)
        }
        // 主版本决定列名。拿不到版本时**不猜**：猜错的后果是一条「column does not exist」，
        // 用户会以为扩展坏了 —— 那比说「不知道」更糟。
        guard let version = serverInfos[configuration.id],
              dialect.parseServerVersion(version.version).major > 0 else {
            return .unsupported(L(.slowQueryVersionUnknown))
        }
        let major = dialect.parseServerVersion(version.version).major
        let result = try await runSingleQuery(
            SlowQueryReport.query(sort: sort, limit: limit, serverMajor: major),
            on: service
        )
        return .ranking(SlowQueryReport.entries(from: result))
    }

    /// 排行里点一条：把它的原文放进编辑器（**不执行** —— 与诊断建议同一条口径）。
    public func putSlowQueryInEditor(_ entry: SlowQueryReport.Entry) {
        guard let tab = selectedTab else { return }
        if let index = tabs.firstIndex(where: { $0.id == tab.id }) {
            tabs[index].sql = entry.query
            host?.reportStatus(L(.slowQueryInserted))
        }
    }

    /// 执行一条**已经预览**的写操作（**先过统一安全闸门**）。
    ///
    /// 只接受 `ServerObjectCommand`（而不是任意 SQL）：命令带着风险等级与目标名，
    /// 上层没法「绕过预览直接执行一条谁也没看过的语句」。
    /// `bypassingSafetyCheck` 只在用户**已经看过统一确认弹窗并点了继续**后使用，
    /// 与编辑器路径同一个约定（避免重复弹窗）。
    @discardableResult
    public func executeServerObjectWrite(
        _ command: ServerObjectCommand,
        bypassingSafetyCheck: Bool = false
    ) async throws -> ServerObjectWriteStart {
        guard let configuration = selectedConnection else {
            throw AppError.notConnected
        }
        if !bypassingSafetyCheck {
            let decision = serverObjectSafetyDecision(command)
            switch decision {
            case .allow:
                break
            case .needsConfirmation:
                // 不执行：由界面弹出**与编辑器同一张**确认弹窗，确认后再带 bypass 回来。
                return .needsConfirmation(decision)
            case .refused(let reasons, let statements):
                // 只读连接的拒绝不是「要不要冒险」，而是「这条连接不写」——绝不执行。
                let detail = (reasons + statements.map { "· " + $0 }).joined(separator: "\n")
                host?.reportStatus(reasons.first ?? L(.safetyReadOnlyRefused))
                return .refused(detail)
            }
        }

        let database = currentDatabaseName(for: configuration)
        let service = try await ensureService(for: configuration, database: database)
        // DDL / DCL 可能**没有结果集**（`CREATE ROLE` 就是），所以不能用 `runSingleQuery`
        // —— 那个入口把「没有结果集」当成错误，会把一次成功的建角色报成失败。
        for try await _ in service.execute(command.statement, options: .default) {}
        host?.reportStatus(L(.serverObjectsExecuted, command.statement))
        return .started
    }

    /// 当前查询目标数据库：优先用户在上下文栏选择的库。
    public func queryDatabase(for configuration: ConnectionConfig) -> String {
        if let selectedDatabase, !selectedDatabase.isEmpty {
            return selectedDatabase
        }
        return currentDatabaseName(for: configuration)
    }

    public func runSingleQuery(_ sql: String, on service: any DatabaseService) async throws -> QueryResult {
        var lastResult: QueryResult?
        for try await event in service.execute(sql, options: .default) {
            if case .resultSet(let result) = event {
                lastResult = result
            }
        }
        guard let lastResult else {
            // 取消不是"没有结果集"：`.task` 被取消时流会**提前结束**，调用方看到的同样是"什么都没拿到"。
            // 不区分这两者，一次正常的取消就会被显示成「SQL 执行失败：查询没有返回结果集」
            // （实测：启动时 `loadDatabases` 就是这么报出来的）。
            if Task.isCancelled { throw CancellationError() }
            throw AppError.queryFailed(L(.stateQueryNoResultSet))
        }
        return lastResult
    }

    /// 逐条执行启动 SQL。
    ///
    /// 三条口径：
    /// 1. **逐条发、逐条报错** —— 一条失败不该吞掉后面的，用户要知道是哪条没生效
    ///    （`search_path` 没设上，后面所有查询都可能找错表）；
    /// 2. **只读连接上写语句直接拒绝**：复用 `ExecutionSafety` 的只读判定（关掉 Safe Mode 也拦得住），
    ///    但**不启用**高危确认 —— 启动 SQL 是用户自己配的常规设置（`SET`），不该每次连接都弹窗；
    /// 3. 失败只写状态栏，**不阻断连接**：连上了就是连上了，配置写错是另一件事。
    public func runStartupStatements(
        _ statements: [String],
        for configuration: ConnectionConfig,
        on service: any DatabaseService
    ) async {
        guard !statements.isEmpty else { return }

        let readOnlyOnly = ExecutionSafetyPolicy(isEnabled: false, isReadOnly: configuration.isReadOnly)
        let decision = ExecutionSafety.check(
            statements: statements,
            databaseType: configuration.dbType,
            policy: readOnlyOnly
        )
        if case .refused(let reasons, let offenders) = decision {
            host?.reportStatus(L(.startupSQLRefused, offenders.count) + " " + (reasons.first ?? ""))
            return
        }

        for statement in statements {
            do {
                _ = try await runSingleQuery(statement, on: service)
            } catch {
                host?.reportStatus(L(.startupSQLFailed, statement, failureText(error)))
            }
        }
    }

    /// 执行**已批准且可执行**的任务。失败要带服务端原话，且失败的任务不会因为再批准而复活。
    public func executeApprovedMaintenanceTasks() async {
        guard var review = host?.maintenanceReview else { return }
        let runnable = review.executableTasks(isSandboxed: host?.isSandboxedBuild ?? false)
        guard !runnable.isEmpty else {
            host?.maintenanceMessage = L(.maintenanceNothingApproved)
            return
        }
        guard let tab = selectedTab, let configuration = host?.connection(for: tab) else {
            host?.maintenanceMessage = L(.stateNotConnected)
            return
        }
        host?.maintenanceIsRunning = true
        defer { host?.maintenanceIsRunning = false }

        do {
            let service = try await ensureService(for: configuration, database: tab.database)
            for task in runnable {
                guard let sql = task.sql else { continue }
                do {
                    _ = try await runSingleQuery(sql, on: service)
                    review = MaintenancePlanner.record(review, taskID: task.id)
                    host?.maintenanceMessage = L(.maintenanceExecutedOne, task.summary)
                } catch {
                    if error is CancellationError { break }
                    // 失败说明**两半**（队列 L-66 拍板口径 ①）：原串进机器载荷（JSON / 记录），
                    // 人话进界面那一行 —— 从前两处共用一份值 ⇒ 原串直接打到用户眼前。
                    let failure = MaintenanceTask.FailureNote(
                        raw: error.localizedDescription,
                        readable: failureText(error)
                    )
                    review = MaintenancePlanner.record(review, taskID: task.id, failure: failure)
                    host?.maintenanceMessage = L(.maintenanceFailedOne, task.id, failure.readable)
                }
                host?.maintenanceReview = review
            }
            host?.maintenanceReview = review
        } catch {
            host?.maintenanceMessage = failureText(error)
        }
    }

    public func runDiagnosisQuery(_ sql: String, on service: any DatabaseService) async throws -> [[String?]] {
        var rows: [[String?]] = []
        for try await event in service.execute(sql, options: .default) {
            if case .resultSet(let result) = event {
                rows.append(contentsOf: result.rows)
            }
        }
        return rows
    }
}

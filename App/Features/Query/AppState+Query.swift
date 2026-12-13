import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers
import DoyahCore
import DoyahPlatform

// MARK: - 查询

/// 查询族（46 个函数）：执行 / 取消 / 语句拆分 / 结果流 / 历史 / 并行上限。
/// 这是产品的热路径，也是最容易被「顺手加一条分支」撑大的地方 —— 单独成文件后，它自己也受函数行数棘轮管着。
extension AppState {

    /// 用户点了「取消」。
    func cancelPendingExecution() {
        pendingExecution = nil
    }

    /// 清空历史（`DR-02`：可清空）—— **只有确认步会调它**（`confirmHistoryRemoval`）。
    ///
    /// **签名从同步改成了 `async`**（`HIST-2`，2026-10-08）：`HIST-1` 那一版保持同步，理由写在
    /// 「调用点在 `App/Views/QueryToolbar.swift`、本片不许碰 `App/Views/**` ⇒ 落盘 `await` 塞进
    /// `Task`」。`HIST-2` 把两个入口都改成**先挂确认请求**，调用点随之收进本类（`confirmHistoryRemoval`）
    /// —— 于是那条理由不成立了，而「确认 ⇒ 落库」这件事**必须能被判据读到**：落盘塞进游离 `Task`，
    /// 判据读到的是**清空之前**的库（本轮实测就是这么抓到的：内存已空、库里还是 3 条）。
    /// 内存那一份仍然**当场**清空（界面立刻反映），落盘 await 在本调用里完成。
    func clearQueryHistory() async {
        queryHistory.removeAll()
        do {
            try await queryHistoryStore.clear()
        } catch {
            // 落盘失败如实说出来（不静默吞）—— 下次启动回读会以后端的真值为准。
            statusMessage = ErrorPresenter.message(for: error)
        }
    }

    /// 启动加载查询历史（`DR-02`：**重启后仍在**）。
    ///
    /// 与 `reloadNotes()` 放在同一条启动链上：历史要能在用户切到「历史」页 / 打开时钟菜单时
    /// **已经有内容**，而不是等「先执行一条 SQL」把列表喂出来。读不出来不拦启动：如实说明，列表留空。
    func loadQueryHistory() async {
        do {
            queryHistory = try await queryHistoryStore.load()
        } catch {
            statusMessage = ErrorPresenter.message(for: error)
        }
    }

    /// 把历史 SQL 载入指定页签。
    func loadHistory(_ entry: QueryHistory, into tabID: UUID) {
        updateTab(tabID) {
            $0.sql = entry.sql
            $0.fileURL = nil
            $0.isDirty = true
        }
    }

    /// 点「清空历史」：把动作摆到确认框上，**先不落库**。
    ///
    /// 两个入口（页签里的「清空」与工具条时钟菜单里那一项）都走它 ——
    /// 一处先问、另一处直接清就是「一半有的行为」（`L-143` 那一课）。
    /// 没有可清的东西时按钮是**灰着**的（判据属性 `canClearQueryHistory`，唯一出处见下）。
    func requestClearQueryHistory() {
        guard canClearQueryHistory else { pendingHistoryRemoval = nil; return }
        pendingHistoryRemoval = QueryHistoryRemovalPrompt.request(target: .all)
    }

    /// 点某一条的「删除」：同上，先挂请求。
    ///
    /// `subject` = 那一条 SQL 的**单行摘要**（确认框正文里写出来，用户才知道删的是哪一条）。
    func requestDeleteHistory(_ entry: QueryHistory) {
        pendingHistoryRemoval = QueryHistoryRemovalPrompt.request(
            target: .one(entry.id),
            subject: Self.historyPreview(entry.sql)
        )
    }

    /// 退出口（按 ESC / 点框外 / 点「取消」）：只收掉请求，库一个字节不动。
    func cancelHistoryRemoval() {
        pendingHistoryRemoval = nil
    }

    /// 用户在确认框里点了「清空」/「删除」：**这才动库**，然后落地。
    func confirmHistoryRemoval() async {
        guard let request = pendingHistoryRemoval else { return }
        pendingHistoryRemoval = nil
        switch request.target {
        case .all:
            await clearQueryHistory()
        case .one(let id):
            await deleteQueryHistory(id: id)
        }
    }

    /// 删一条历史（`DR-02` 单条删）：内存镜像当场跟上，库那一侧走门面。
    ///
    /// 与 `clearQueryHistory` 同一条口径：内存先落（界面立刻反映），落盘 `await` 在本调用里完成
    /// —— 「确认 ⇒ 落库」得能被判据读到（游离 `Task` 会让判据读到删之前的库）。
    /// 落盘失败如实说出来（不静默吞），下次启动回读以后端真值为准。
    func deleteQueryHistory(id: UUID) async {
        queryHistory.removeAll { $0.id == id }
        let store = queryHistoryStore
        do {
            try await store.delete(id: id)
        } catch {
            statusMessage = ErrorPresenter.message(for: error)
        }
    }

    /// 把一条历史**手动归档**（`FR-EDIT-10`：历史页签内的「归档」动作 → `Core/SQLArchive`）。
    ///
    /// 与执行期归档（`archiveExecutedSQL`）走**同一条写盘路**（`openQueriesDirectory` +
    /// `sqlArchiveWriter.append`）—— 不另开第二套写盘（两套迟早在一边改掉）。
    /// 目录取不到 ⇒ 用归档面板那句「未授权」如实说出来（**不静默吞**：点了没反应是这里最忌的）。
    ///
    /// **刻意不再过一遍 `memoryRecordingPolicy`**：那一句判的是「本次执行要不要记录」
    /// （`FR-AI-15`，自动记录），而这里是用户对**某一条既有历史**的显式动作 —— 两回事，
    /// 用同一句判据糊住会让显式动作看起来没反应。
    func archiveHistoryEntry(_ entry: QueryHistory) {
        let configuration = connections.first { $0.id == entry.connectionID }
        let archiveEntry = SQLArchiveEntry(
            sql: entry.sql,
            firstExecutedAt: entry.executedAt,
            lastExecutedAt: entry.executedAt,
            connection: configuration?.displayTitle(untitled: L(.connectionUntitled))
                ?? L(.connectionUntitled),
            database: selectedDatabase ?? "",
            durationSeconds: entry.duration,
            affectedRows: nil,
            succeeded: entry.succeeded,
            note: nil
        )

        Task { [weak self] in
            guard let self else { return }
            do {
                guard let opened = try await self.openQueriesDirectory() else {
                    self.statusMessage = L(.archiveDirectoryNotAuthorized)
                    return
                }
                defer { opened.grant?.stopAccessing() }
                let directory = opened.url
                let count = try await self.sqlArchiveWriter.append(archiveEntry, in: directory)
                self.reportArchived(directory: directory, count: count)
                // 刚归档的这条应该马上可用于补全（FR-AI-13 S4）；重建在后台、失败也不影响归档结果。
                await self.refreshQueryMemoryIndex()
            } catch {
                self.statusMessage = L(.archiveFailed, ErrorPresenter.message(for: error))
            }
        }
    }

    /// 一条 SQL 的**单行摘要**（确认框正文 / 菜单项文案共用一条口径）。
    ///
    /// 换行 / 制表符压成空格、超长截断 —— 两处各写一份迟早一边改了另一边没改。
    static func historyPreview(_ sql: String, limit: Int = 48) -> String {
        let singleLine = sql
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .split(separator: " ")
            .joined(separator: " ")
        return singleLine.count > limit ? String(singleLine.prefix(limit)) + "…" : singleLine
    }

    /// 重建查询记忆索引（FR-AI-13 S2）。
    ///
    /// 三条纪律：
    /// 1. **纯派生** —— 事实源是归档文件，这里只重算缓存，失败就退回空索引（补全退回只有关键字）；
    /// 2. **不上主线程** —— 归档按天一个文件，一年就是几百个，解析放后台；
    /// 3. **失败不打扰用户** —— 记忆只是补全的加分项，出错不该弹任何东西。
    func refreshQueryMemoryIndex() async {
        guard isSQLArchiveEnabled else {
            queryMemoryIndex = QueryMemory.Index()
            return
        }
        // 一次执行刚写完归档又立刻重建，不如让前一次重建覆盖它 —— 索引始终是派生的，晚一点不影响正确性。
        guard !isBuildingQueryMemoryIndex else { return }
        isBuildingQueryMemoryIndex = true
        defer { isBuildingQueryMemoryIndex = false }

        do {
            guard let opened = try await openQueriesDirectory() else {
                queryMemoryIndex = QueryMemory.Index()
                return
            }
            defer { opened.grant?.stopAccessing() }
            let directory = opened.url
            let index = await Task.detached(priority: .utility) {
                QueryMemory.buildIndex(directory: directory)
            }.value
            queryMemoryIndex = index
        } catch {
            queryMemoryIndex = QueryMemory.Index()
        }
    }

    /// 记录一次执行（成功与失败两条路径都经过这里 —— **单一收口点**）。
    ///
    /// `DR-02` 改判后这一段同时做两件事，但**分工不覆盖**：
    ///   · **归档**（`SQLArchive`，磁盘上的 `*.sql`）= 用户主动收藏、长期保留；
    ///   · **历史**（`QueryHistoryStore` → 库表 `query_history`）= 会话历史、有上限、可清空。
    ///
    /// 落盘失败**不改变执行结果** —— 历史写不进去只该说一声，不该让一次已经跑完的查询看起来失败了。
    func recordHistory(
        sql: String,
        connectionID: UUID,
        duration: TimeInterval,
        succeeded: Bool,
        affectedRows: Int? = nil,
        note: String? = nil
    ) async {
        if let configuration = connections.first(where: { $0.id == connectionID }) {
            archiveExecutedSQL(
                sql: sql,
                configuration: configuration,
                database: selectedDatabase,
                duration: duration,
                affectedRows: affectedRows,
                succeeded: succeeded,
                note: note
            )
        }

        // 连续重复执行同一条 SQL 时只刷新最新一条，避免刷屏：**复用最新那一条的 id**，
        // 门面按 id 覆盖写（不新插一行、也不在库里开第二条更新写路）。
        let repeated = queryHistory.first.flatMap { first -> QueryHistory? in
            first.sql == sql && first.connectionID == connectionID ? first : nil
        }
        let entry = QueryHistory(
            id: repeated?.id ?? UUID(),
            connectionID: connectionID,
            sql: sql,
            executedAt: Date(),
            duration: duration,
            succeeded: succeeded
        )

        do {
            // 上限（500 条 / 90 天）由门面在同一处裁；回来的是**裁剪后**的完整列表（倒序）。
            queryHistory = try await queryHistoryStore.append(entry)
        } catch {
            // 落盘失败：内存镜像照旧如实更新（这次执行确实发生了），但**说出来**（不静默吞）。
            queryHistory.removeAll { $0.id == entry.id }
            queryHistory.insert(entry, at: 0)
            statusMessage = ErrorPresenter.message(for: error)
        }
    }

    /// 生成 `ALTER DATABASE` 语句，供界面**执行前预览**（不执行）。
    func alterDatabaseStatements(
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
    func dropDatabaseStatement(name: String, ifExists: Bool = true) -> String? {
        guard let configuration = selectedConnection else { return nil }
        return SQLGenerator.dropDatabase(
            name: name,
            ifExists: ifExists,
            dialect: SQLDialectFactory.make(for: configuration.dbType)
        )
    }

    /// 生成 `GRANT` / `REVOKE` 语句，供界面**执行前预览**（不执行）。
    func privilegeStatement(
        _ change: SQLGenerator.PrivilegeChange,
        revoke: Bool
    ) -> String? {
        guard let configuration = selectedConnection else { return nil }
        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        return revoke
            ? SQLGenerator.revoke(change, dialect: dialect)
            : SQLGenerator.grant(change, dialect: dialect)
    }

    /// 语句类型（`query_db` 回灌里那一格）：取首个关键字并大写。
    ///
    /// **只作说明用，不参与任何判定** —— 判定权在 `AgentGuardrail` / `AgentDatabaseTool.plan`，
    /// 这里另立一套就会分叉（R-32 同族：判定只许有一个出处）。
    static func statementKind(of sql: String) -> String {
        let first = sql.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace || $0 == ";" || $0 == "(" })
            .first ?? ""
        return String(first).uppercased()
    }

    /// 与 `runStatements` 同一条下发路径，额外把影响行数累加起来。
    func runStatementsCountingAffected(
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
    func executeApprovedDataTask(_ pending: PendingDataTaskRun) async {
        do {
            let rowsWritten = try await executeApprovedAgentAction(pending.writeSQL)
            await finishApprovedDataTaskRun(pending, rowsWritten: rowsWritten)
        } catch {
            await failDataTaskRun(pending, message: ErrorPresenter.message(for: error))
        }
    }

    /// 格式化当前页签（与「编辑 → 格式化」同一入口）。
    func formatActiveQuery() {
        guard let tabID = activeQueryTab?.id else { return }
        EditorCommandCenter.shared.send(.format, to: tabID)
    }

    /// 面板确认：绑定后执行（**不改写编辑器**）。
    func runPendingQueryParameters(values: [String: (type: SQLParameters.ValueType, raw: String)]) async {
        guard let pending = pendingQueryParameters else { return }
        switch SQLParameters.bind(sql: pending.sql, values: values) {
        case .success(let bound):
            pendingQueryParameters = nil
            isQueryParameterSheetPresented = false
            if !bound.unusedNames.isEmpty {
                statusMessage = L(.queryParameterUnused, bound.unusedNames.joined(separator: "、"))
            }
            await executeQuery(for: pending.tabID, bypassingSafetyCheck: true, sqlOverride: bound.sql)
        case .failure(let error):
            // 面板上就地显示（`queryParameterError`），不静默、也不执行。
            queryParameterError = error.localizedDescription
        }
    }

    /// 面板取消：**什么也不执行**（不是"用空值执行"）。
    func cancelPendingQueryParameters() {
        pendingQueryParameters = nil
        isQueryParameterSheetPresented = false
        queryParameterError = nil
    }

    /// 停止导入：只在**批次之间**生效（COPY 是单条语句，驱动不给中途取消的钩子）。
    func cancelTableImport() {
        importTask?.cancel()
    }

    /// 「取消当前语句」：温和（语句被中断，连接还在）。返回**空串表示成功**，否则是可读错误。
    ///
    /// 为什么用"空串=成功"这种不优雅的约定：这个方法被面板直接用来填错误区，
    /// 成功时不该弹任何东西；返回 `String?` 会让调用方写成两层判断，反而更容易漏。
    func cancelSessionStatement(pid: Int) async -> String {
        await runSessionSignal(pid: pid, kind: .cancel)
    }

    /// 逐条执行管理类语句。
    ///
    /// `ALTER DATABASE` 会被生成器拆成多条，因此走 `StatementSplitter` 逐条下发；
    /// 这类语句没有结果集，事件丢弃即可，服务端报错会从流里抛出。
    func runStatements(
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
    func slowQueryRanking(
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
    func putSlowQueryInEditor(_ entry: SlowQueryReport.Entry) {
        guard let tab = selectedTab else { return }
        if let index = tabs.firstIndex(where: { $0.id == tab.id }) {
            tabs[index].sql = entry.query
            statusMessage = L(.slowQueryInserted)
        }
    }

    /// 执行一条**已经预览**的写操作（**先过统一安全闸门**）。
    ///
    /// 只接受 `ServerObjectCommand`（而不是任意 SQL）：命令带着风险等级与目标名，
    /// 上层没法「绕过预览直接执行一条谁也没看过的语句」。
    /// `bypassingSafetyCheck` 只在用户**已经看过统一确认弹窗并点了继续**后使用，
    /// 与编辑器路径同一个约定（避免重复弹窗）。
    @discardableResult
    func executeServerObjectWrite(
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
                statusMessage = reasons.first ?? L(.safetyReadOnlyRefused)
                return .refused(detail)
            }
        }

        let database = currentDatabaseName(for: configuration)
        let service = try await ensureService(for: configuration, database: database)
        // DDL / DCL 可能**没有结果集**（`CREATE ROLE` 就是），所以不能用 `runSingleQuery`
        // —— 那个入口把「没有结果集」当成错误，会把一次成功的建角色报成失败。
        for try await _ in service.execute(command.statement, options: .default) {}
        statusMessage = L(.serverObjectsExecuted, command.statement)
        return .started
    }

    /// 当前查询目标数据库：优先用户在上下文栏选择的库。
    func queryDatabase(for configuration: ConnectionConfig) -> String {
        if let selectedDatabase, !selectedDatabase.isEmpty {
            return selectedDatabase
        }
        return currentDatabaseName(for: configuration)
    }

    func runSingleQuery(_ sql: String, on service: any DatabaseService) async throws -> QueryResult {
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

    /// 用 SQL 首行生成一个默认名称，方便直接保存。
    func suggestedQueryName(for tab: QueryTab) -> String {
        let firstLine = tab.sql
            .split(separator: "\n", omittingEmptySubsequences: true)
            .first
            .map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
        let cleaned = firstLine
            .replacingOccurrences(of: "--", with: "")
            .trimmingCharacters(in: .whitespaces)
        if cleaned.isEmpty {
            return L(.workspaceTabTitle, savedQueries.count + 1)
        }
        return String(cleaned.prefix(30))
    }

    func saveCurrentQuery(for tabID: UUID, name: String) async {
        guard let tab = tabs.first(where: { $0.id == tabID }) else { return }

        let finalName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !finalName.isEmpty else { return }

        let connectionID = tab.connectionID ?? selectedConnectionID
        let database = tab.database ?? selectedDatabase

        if let index = savedQueries.firstIndex(where: { $0.name == finalName }) {
            savedQueries[index].sql = tab.sql
            savedQueries[index].connectionID = connectionID
            savedQueries[index].database = database
            savedQueries[index].savedAt = Date()
        } else {
            savedQueries.append(
                SavedQuery(
                    name: finalName,
                    connectionID: connectionID,
                    database: database,
                    sql: tab.sql
                )
            )
        }

        savedQueries.sort { $0.savedAt > $1.savedAt }

        do {
            try await savedQueryStore.save(savedQueries)
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    func loadSavedQuery(_ query: SavedQuery, into tabID: UUID) {
        updateTab(tabID) {
            $0.sql = query.sql
            $0.syntaxCheckMessage = nil
            $0.syntaxCheckFailed = false
        }
    }

    func deleteSavedQuery(_ query: SavedQuery) async {
        savedQueries.removeAll { $0.id == query.id }
        do {
            try await savedQueryStore.save(savedQueries)
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    func newQueryTab() {
        // **先切到数据库区再建页签**（2026-10-02 需求提出者实测：在工作区里点「新建查询」，
        // 页签建好了、界面还停在工作区 ⇒ 看起来像"点了没反应"）。
        // 放在这一个入口里而不是菜单按钮上：菜单 / 命令面板 / 界面按钮最终都走这里。
        selectActivityItem(.database)
        let tab = QueryTab(title: L(.workspaceTabTitle, tabNumbers.next()))
        tabs.append(tab)
        selectedTabID = tab.id
    }

    /// 取消未保存关闭：什么都不做，页签留在原地。
    func cancelClosePendingTab() {
        pendingCloseTabID = nil
    }

    /// 从 UI 触发执行：把执行放到可跟踪的 Task 里，「停止」按钮才能取消它。
    func startQuery(for tabID: UUID) {
        guard executionTasks[tabID] == nil else { return }

        // 句柄先于任务建立：**用户可能在连接/排队阶段就按停止**，
        // 那时也必须能记住"这次执行已被取消，别跑了"。
        executionHandles[tabID] = ExecutionHandle()

        let task = Task { @MainActor in
            await executeQuery(for: tabID)
            executionTasks[tabID] = nil
            executionHandles[tabID] = nil
        }
        executionTasks[tabID] = task
    }

    /// - Parameter sqlOverride: 参数绑定后的语句（FR-EXEC-17）。传了就执行它，
    ///   **不改写编辑器** —— 占位符是可复用的模板，不该被一次取值覆盖掉。
    /// - Parameter runningSource: 本次真的要跑的那一段的来源。只在高危确认回来时传
    ///   （`sqlOverride` + 批准过的那一份），让 Output 的范围交代说的是**实际跑的这一份**，
    ///   而不是此刻从编辑器重新解析出来的另一份。
    func executeQuery(
        for tabID: UUID,
        bypassingSafetyCheck: Bool = false,
        sqlOverride: String? = nil,
        runningSource: ExecutionScope.Source? = nil
    ) async {
        // **提交点**（队列 `L-148`）：执行读的是权威副本 `tab.sql`，而打字先落在编辑器缓冲里
        // ⇒ 不先提交就会执行到"最后一次提交之前"的 SQL。
        commitEditorDraft(for: tabID)
        guard let tabIndex = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        guard !tabs[tabIndex].isExecuting else { return }

        guard let configuration = selectedConnection else {
            updateTab(tabID) {
                $0.errorMessage = L(.stateSelectConnectionFirst)
                $0.statusMessage = L(.stateNotExecuted)
            }
            return
        }

        // 执行目标判定（FR-EXEC-14，2026-09-27 需求提出者拍板的口径）：
        // **有选区就跑选中的那段，没选区就跑整篇** —— 没有"运行范围"开关要用户先设一次。
        // 后续的连接、Safe Mode 判定、执行全都基于这一段。
        //
        // 选区取**显示中的编辑器**（`selectionForExecution`），不是那份缓存记录：
        // 2026-09-27 人工点验现场 —— 需求提出者选中 `DELETE` 执行，到服务器的却是脚本里
        // 第 1 条 `SELECT`（数据库侧 `n_tup_del = 0` 可证那条 DELETE 从未到达服务器），
        // 缓存记录被重建 / 外部文本同步冲掉过。**用户眼里高亮的那一段才算数。**
        let resolution = ExecutionScope.resolve(
            text: tabs[tabIndex].sql,
            selection: EditorCommandCenter.shared.selectionForExecution(tabID: tabID)
        )
        if let mismatch = EditorCommandCenter.shared.lastSelectionMismatch {
            // 判据看不见的时序，只能在现场留痕：缓存说 a+b，实际是 c+d。
            StartupLog.write(
                "选区缓存与编辑器实际不一致：缓存 \(mismatch.recorded.location)+\(mismatch.recorded.length)"
                + " / 实际 \(mismatch.live.location)+\(mismatch.live.length) —— 已按实际执行"
            )
        }
        if let issue = resolution.issue {
            updateTab(tabID) {
                $0.errorMessage = message(forRunScopeIssue: issue)
                $0.statusMessage = L(.stateNotExecuted)
            }
            return
        }

        let sql = (sqlOverride ?? resolution.sql).trimmingCharacters(in: .whitespacesAndNewlines)

        // 查询参数（FR-EXEC-17）：有占位符就先弹面板填值，**不在没填值的情况下执行**。
        // `sqlOverride != nil` 说明值已经填过一轮了，不会再弹（避免自激）。
        if sqlOverride == nil, SQLParameters.hasParameters(sql) {
            pendingQueryParameters = PendingQueryParameters(tabID: tabID, sql: sql)
            isQueryParameterSheetPresented = true
            return
        }
        guard !sql.isEmpty else {
            updateTab(tabID) {
                $0.errorMessage = L(.stateSQLEmpty)
                $0.statusMessage = L(.stateNotExecuted)
            }
            return
        }

        // 高危语句保护（FR-EXEC-16）：纯客户端静态判定，拦下后不发起任何连接。
        // 用户确认后走 `bypassingSafetyCheck: true` 再回来，避免重复弹窗。
        if !bypassingSafetyCheck {
            let decision = ExecutionSafety.check(
                sql: sql,
                databaseType: configuration.dbType,
                policy: executionSafetyPolicy
            )
            if case .needsConfirmation = decision {
                pendingExecution = PendingExecution(tabID: tabID, sql: sql, decision: decision, source: resolution.source)
                return
            }
            // 只读连接的拒绝**不走确认流程**：它不是"要不要冒险"，而是"这个连接不写"。
            // 若把它塞进确认弹窗，用户点一次「仍然执行」就等于关掉了只读标记。
            if case .refused(let reasons, let statements) = decision {
                let detail = (reasons + statements.map { "· " + $0 }).joined(separator: "\n")
                updateTab(tabID) { $0.errorMessage = detail }
                statusMessage = reasons.first ?? L(.safetyReadOnlyRefused)
                // 回执（`FR-STD-DB-TASK-003`）：**被拦下也是一次尝试** —— 一条语句都没发出去，
                // 因此里读作「未发出」（`.refused`）而不是失败，更不是成功。
                recordReceipt(
                    for: tabID,
                    configuration: configuration,
                    database: queryDatabase(for: configuration),
                    sql: sql,
                    scopeTitle: resolution.source.title,
                    statementCount: StatementSplitter(databaseType: configuration.dbType).split(sql).count,
                    outcome: .refused,
                    affectedRows: nil,
                    results: ExecutionReceipt.ResultReading(),
                    executedAt: Date(),
                    duration: 0,
                    errorText: detail
                )
                return
            }
        }

        let targetDatabase = queryDatabase(for: configuration)

        // 任务定义（`FR-STD-DB-TASK-001`）：这个页签绑着一条保存过的任务时，
        // **先逐项核对定义与这次的实际参数**，再谈安全判定。
        //
        // 位置刻意在这里（不是更早）：`targetDatabase` 是这次真要连的库，判定必须拿它比；
        // 又不能更晚 —— 晚了就已经建了连接、发了语句，那时候拒绝只是事后诸葛亮。
        // 拒绝**不经过确认流程**：库不符 / 只读任务里出现写语句都不是「要不要冒险」，
        // 与 `ExecutionSafetyPolicy.isReadOnly` 同一条道理（能点「仍然执行」就等于没拦）。
        if let task = boundSQLTask(for: tabID) {
            let planned = SQLTaskExecution(
                connectionID: configuration.id,
                database: targetDatabase,
                accessMode: configuration.isReadOnly ? .readOnly : .writable,
                // 本侧没有「执行时放宽上限」的入口，所以这里带的就是定义自己那一条；
                // 判定口仍按「更松即拒」写 —— 让 CLI / 以后的调度器走同一套时不会漏。
                rowLimit: task.rowLimit,
                sql: sql
            )
            switch SQLTaskGuard.check(task: task, execution: planned, databaseType: configuration.dbType) {
            case .allow:
                break

            case .refused(let reasons, let statements):
                let detail = (reasons + statements.map { "· " + $0 }).joined(separator: "\n")
                updateTab(tabID) {
                    $0.errorMessage = detail
                    $0.statusMessage = L(.sqlTaskRefusedStatus, task.name)
                }
                // 回执同 A：定义与实际参数不一致 ⇒ 一条语句都没发，里读「未发出」。
                recordReceipt(
                    for: tabID,
                    configuration: configuration,
                    database: targetDatabase,
                    sql: sql,
                    scopeTitle: resolution.source.title,
                    statementCount: StatementSplitter(databaseType: configuration.dbType).split(sql).count,
                    outcome: .refused,
                    affectedRows: nil,
                    results: ExecutionReceipt.ResultReading(),
                    executedAt: Date(),
                    duration: 0,
                    errorText: detail
                )
                return

            case .needsApproval(let reasons, let statements):
                // 已经批准过一轮（`bypassingSafetyCheck`）就不再问第二次；拒绝那一档上面已挡掉。
                guard !bypassingSafetyCheck else { break }
                pendingExecution = PendingExecution(
                    tabID: tabID,
                    sql: sql,
                    // 复用同一张确认弹窗：用户看到的是**任务要求审批**的理由与语句，不是伪造的风险点。
                    decision: .needsConfirmation(reasons: reasons, findings: [], statements: statements),
                    source: resolution.source
                )
                return
            }
        }

        updateTab(tabID) {
            $0.isExecuting = true
            $0.errorMessage = nil
            // **Output 日志按「每次执行」重来**（2026-09-27 人工点验，需求提出者原话：
            // 「Output 应该只有当前执行的 query 的结果，不能一直往后追加」）。
            // ⚠️ 清空必须排在下一条 `statusMessage` 赋值**之前** —— `statusMessage` 的 `didSet`
            // 会往日志里追加，顺序反了会把本次执行的第一行（"正在连接…"）也一起清掉。
            // 交付的是**本次执行**的流水；跨执行的追溯交给查询历史与归档，不靠这块面板堆着。
            $0.outputLog = []
            $0.statusMessage = L(.stateConnecting, configuration.endpointDescription, targetDatabase)
            $0.results = []
            $0.resultSummaries = []
            $0.selectedResultIndex = 0
            $0.connectionID = configuration.id
            $0.database = targetDatabase
        }

        // **这一跑跑的是哪一段**必须写在明面上（2026-09-27 人工点验现场：需求提出者选中
        // `delete` 执行，实际跑的是脚本第 1 条 `select`，而界面上没有一句话交代范围 ⇒
        // 一次"静默跑错段落"没有任何痕迹）。三件事一起说清：范围、本次几条、脚本共几条。
        let scopeSplitter = StatementSplitter(databaseType: configuration.dbType)
        let scopeSummary = ExecutionScopeSummary(
            scopeName: (runningSource ?? resolution.source).title,
            runningStatements: scopeSplitter.split(sql).count,
            scriptStatements: scopeSplitter.split(tabs[tabIndex].sql).count
        )
        updateTab(tabID) {
            $0.statusMessage = L(.stateRunScope, scopeSummary.scopeName, scopeSummary.runningStatements)
        }
        if scopeSummary.skipsStatements {
            updateTab(tabID) {
                $0.statusMessage = L(.stateRunScopeSkipped, scopeSummary.scriptStatements)
            }
        }

        let executionStart = Date()

        // 归档要写「影响行数」，在执行过程中累计一次（原先只在事件里即时展示）。
        // 声明在 `do` 之外：**失败分支也要用到它**（出错前可能已经写过几行）。
        //
        // 计数收进 AffectedRowsTally：**全工程唯一的计数入口**。R-32 的教训是
        // 「DML 同时发两个事件、上层两条分支都累加」⇒ 落盘行数翻倍，而现在
        // 通道只剩 `.resultSet(affectedRows:)` 一条，且只有 absorb 一处会加。
        var affectedTally = AffectedRowsTally()

        // 回执的结果集读数（`FR-STD-DB-TASK-003`）：与 Output 的逐条摘要**分开累计** ——
        // 回执要的是「这一跑一共返回了什么」，Output 是逐条流水。
        var receiptRows = 0
        var receiptColumns = 0
        var receiptTruncated = 0
        // 结果集条数也要在 `do` 之外 —— **失败分支的回执同样要报「这一跑返回了几个结果集」**
        // （出错前可能已经成功返回过几条）。
        var resultCount = 0

        // 事务上下文按「连接 + 数据库」归属（FR-EXEC-15）。
        // 声明在 `do` 之外：失败分支也要用它把事务标记成失败态。
        let transactionKey = ServiceKey(connectionID: configuration.id, database: targetDatabase)

        do {
            let service = try await ensureService(for: configuration, database: targetDatabase)
            updateTab(tabID) { $0.statusMessage = L(.stateExecuting) }

            var currentStatementIndex = 0

            let handle = executionHandles[tabID] ?? ExecutionHandle()
            executionHandles[tabID] = handle

            // 事务时序（FR-EXEC-15）：手工模式下**第一条语句前**才发 BEGIN（懒开启），
            // 失败的事务里直接拒绝继续执行 —— 否则用户会看到一条难懂的
            // 「current transaction is aborted」服务端错误。
            var transactionSession = transactionSessions[transactionKey] ?? TransactionSession()
            let transactionAction = transactionSession.prepareStatement()
            if case .refuse(let refusal) = transactionAction {
                transactionSessions[transactionKey] = transactionSession
                let refusalMessage = transactionRefusalMessage(refusal)
                updateTab(tabID) {
                    $0.isExecuting = false
                    $0.errorMessage = refusalMessage
                    $0.statusMessage = L(.stateNotExecuted)
                }
                // 回执：事务已进入失败态 ⇒ 这次一条语句都没发出去（`.refused`，不是失败）。
                recordReceipt(
                    for: tabID,
                    configuration: configuration,
                    database: targetDatabase,
                    sql: sql,
                    scopeTitle: (runningSource ?? resolution.source).title,
                    statementCount: scopeSummary.runningStatements,
                    outcome: .refused,
                    affectedRows: nil,
                    results: ExecutionReceipt.ResultReading(),
                    executedAt: executionStart,
                    duration: Date().timeIntervalSince(executionStart),
                    errorText: refusalMessage
                )
                return
            }
            transactionSessions[transactionKey] = transactionSession
            if case .begin = transactionAction {
                do {
                    try await service.beginTransaction()
                } catch {
                    // BEGIN 没成功 = 没有事务：状态退回 idle，别让界面显示「事务进行中」。
                    transactionSession.serverCommandFailed()
                    transactionSessions[transactionKey] = transactionSession
                    let beginMessage = L(.transactionBeginFailed, ErrorPresenter.message(for: error))
                    updateTab(tabID) {
                        $0.isExecuting = false
                        $0.errorMessage = beginMessage
                        $0.statusMessage = L(.stateNotExecuted)
                    }
                    // 回执：BEGIN 失败 = 已经连上了但没跑起来 ⇒ `.failed`（不是 `.refused`）。
                    recordReceipt(
                        for: tabID,
                        configuration: configuration,
                        database: targetDatabase,
                        sql: sql,
                        scopeTitle: (runningSource ?? resolution.source).title,
                        statementCount: scopeSummary.runningStatements,
                        outcome: .failed,
                        affectedRows: nil,
                        results: ExecutionReceipt.ResultReading(),
                        executedAt: executionStart,
                        duration: Date().timeIntervalSince(executionStart),
                        errorText: beginMessage
                    )
                    return
                }
            }

            for try await event in service.execute(sql, options: .default, handle: handle) {
                // 页签可能在执行过程中被关闭；此时停止更新，避免下标越界。
                guard tabs.contains(where: { $0.id == tabID }) else { break }

                switch event {
                case .started(let index):
                    currentStatementIndex = index
                    updateTab(tabID) { $0.statusMessage = L(.stateExecutingStatement, index + 1) }

                case .resultSet(let result):
                    resultCount += 1
                    let statementNumber = currentStatementIndex + 1
                    // 有表格的结果集：行 × 列 交给 Result 页签的表头，**不进 Output 日志**，
                    // 否则两个页签会重复同一件事。没有表格的（影响行数 / 无结果集）才进日志，
                    // 因为结果表里根本不会出现它们。
                    affectedTally.absorb(event)
                receiptRows += result.rowCount
                receiptColumns = max(receiptColumns, result.columnCount)
                if result.isTruncated { receiptTruncated += 1 }
                    let isTabular = result.affectedRows == nil && result.columnCount > 0
                    let logLine: String?
                    if let affected = result.affectedRows {
                        logLine = L(.stateStatementAffectedRows, statementNumber, affected)
                    } else if result.columnCount == 0 {
                        logLine = L(.stateStatementNoResultSet, statementNumber)
                    } else {
                        logLine = nil
                    }
                    var provenance = L(.stateStatementResult, statementNumber, result.rowCount, result.columnCount)
                    if result.isTruncated {
                        // 摘要与状态栏都写明「被截断」：归档、日志、界面三处口径一致（R-33）。
                        provenance += " · \(L(.resultTruncatedTag))"
                    }
                    updateTab(tabID) {
                        $0.results.append(result)
                        $0.resultSummaries.append(isTabular ? provenance : "")
                        $0.selectedResultIndex = $0.results.count - 1
                        if result.isTruncated {
                            $0.statusMessage = L(.resultTruncated, result.truncationLimit ?? result.rowCount)
                        } else if let logLine {
                            $0.statusMessage = logLine
                        }
                    }

                case .notice(let message):
                    updateTab(tabID) { $0.statusMessage = message }

                case .finished(let summary):
                    let duration = String(format: "%.3f", summary.duration)
                    let finishedMessage: String
                    if summary.statementCount == 0 {
                        finishedMessage = L(.stateFinishedNoResult, duration)
                    } else if resultCount > 1 {
                        finishedMessage = L(.stateFinishedMulti, summary.statementCount, resultCount, duration)
                    } else {
                        finishedMessage = L(.stateFinished, summary.statementCount, duration)
                    }
                    updateTab(tabID) { $0.statusMessage = finishedMessage }
                }
            }

            if resultCount == 0 {
                updateTab(tabID) { $0.statusMessage = L(.stateFinishedEmpty) }
            }

            // 影响行数上限（`FR-STD-DB-TASK-001`）：**执行之后**才量得到读数。
            // 超了 / 量不到都要当场说 —— 已经执行的那部分不会被撤销，
            // 而「没有读数」更不许当「动了 0 行」（`unmeasured` 与 `within(0)` 是两条结论）。
            if let task = boundSQLTask(for: tabID) {
                let verdict = SQLTaskGuard.rowVerdict(limit: task.rowLimit, actual: affectedTally.value)
                if !verdict.message.isEmpty {
                    updateTab(tabID) { $0.errorMessage = verdict.message }
                }
            }

            // 取消必须在历史里留痕，且**不得记成成功**（R-31）。
            // 原先这里无条件写 `succeeded: true`：取消若发生在流正常结束的瞬间
            // （或驱动没把取消变成抛错），归档里就留下一条"成功执行"的假记录 ——
            // 归档是审计依据，假成功比失败更糟。
            let cancelled = Task.isCancelled
            // 回执（`FR-STD-DB-TASK-003`）：这一跑的**四项读数 + 执行时刻**都记下来。
            // 取消这一档也走这里 —— 回执面上它读「已取消」，与归档里 `succeeded: false` 同一条口径。
            recordReceipt(
                for: tabID,
                configuration: configuration,
                database: targetDatabase,
                sql: sql,
                scopeTitle: (runningSource ?? resolution.source).title,
                statementCount: scopeSummary.runningStatements,
                outcome: cancelled ? .cancelled : .succeeded,
                affectedRows: affectedTally.value,
                results: ExecutionReceipt.ResultReading(
                    resultSetCount: resultCount,
                    rowCount: receiptRows,
                    columnCount: receiptColumns,
                    truncatedCount: receiptTruncated
                ),
                executedAt: executionStart,
                duration: Date().timeIntervalSince(executionStart),
                errorText: cancelled ? L(.stateCancelled) : nil
            )
            await recordHistory(
                sql: sql,
                connectionID: configuration.id,
                duration: Date().timeIntervalSince(executionStart),
                succeeded: !cancelled,
                affectedRows: affectedTally.value,
                note: cancelled ? L(.stateCancelled) : nil
            )
        } catch {
            // 取消同样留痕（`succeeded: false` + 可读原因），不再"什么都不记"。
            let cancelled = Task.isCancelled || error is CancellationError
            // FR-CONN-18 判据 ②：隧道断了要**指明是隧道问题**，不能只报「连接已断开」——
            // 归因与「作废这条连接」都在 `tunnelAwareMessage` 一处（判据在 `SSHTunnelDiagnosis`）。
            let message = cancelled
                ? L(.stateCancelled)
                : tunnelAwareMessage(ErrorPresenter.message(for: error), configuration: configuration)
            updateTab(tabID) {
                if cancelled {
                    $0.statusMessage = message
                } else {
                    $0.errorMessage = message
                    $0.statusMessage = L(.stateExecutionFailed)
                }
            }
            // 需求 ③：**失败也有回执**（不因报错丢失）—— 错误原文照实带上（构造时脱敏）。
            recordReceipt(
                for: tabID,
                configuration: configuration,
                database: targetDatabase,
                sql: sql,
                scopeTitle: (runningSource ?? resolution.source).title,
                statementCount: scopeSummary.runningStatements,
                outcome: cancelled ? .cancelled : .failed,
                affectedRows: affectedTally.value,
                results: ExecutionReceipt.ResultReading(
                    resultSetCount: resultCount,
                    rowCount: receiptRows,
                    columnCount: receiptColumns,
                    truncatedCount: receiptTruncated
                ),
                executedAt: executionStart,
                duration: Date().timeIntervalSince(executionStart),
                errorText: message
            )
            await recordHistory(
                sql: sql,
                connectionID: configuration.id,
                duration: Date().timeIntervalSince(executionStart),
                succeeded: false,
                affectedRows: affectedTally.value,
                note: message
            )

            // 手工事务里的失败（含取消）会让事务进入失败态：之后只接受回滚。
            var session = transactionSessions[transactionKey] ?? TransactionSession()
            session.statementFailed(reason: message)
            transactionSessions[transactionKey] = session
        }

        if Task.isCancelled {
            updateTab(tabID) { $0.statusMessage = L(.stateCancelled) }
        }

        updateTab(tabID) { $0.isExecuting = false }
    }

    func cancelQuery(for tabID: UUID) async {
        // ① 先停本地的消费与生产（R-29：生产端会随消费者终止，剩余语句不再下发）。
        executionTasks[tabID]?.cancel()

        guard let tab = tabs.first(where: { $0.id == tabID }),
              let connectionID = tab.connectionID,
              let configuration = connections.first(where: { $0.id == connectionID }) else {
            return
        }

        let database = tab.database ?? currentDatabaseName(for: configuration)
        let key = ServiceKey(connectionID: connectionID, database: database)
        guard let service = services[key] else { return }

        // ② 再定向地把取消下发到服务端，并**如实显示结果** ——
        // 拿不到后端 PID 时以前是静默返回，用户看到"已取消"而查询还在跑（R-30）。
        let handle = executionHandles[tabID] ?? ExecutionHandle()
        switch await service.cancel(handle) {
        case .cancelled, .cancelledBeforeStart:
            updateTab(tabID) { $0.statusMessage = L(.stateCancelled) }
        case .notActive:
            updateTab(tabID) { $0.statusMessage = L(.stateCancelAlreadyDone) }
        case .failed(let reason):
            updateTab(tabID) {
                $0.statusMessage = L(.stateCancelNotDelivered, reason)
                $0.errorMessage = L(.stateCancelNotDelivered, reason)
            }
        }
    }

    /// 逐条执行启动 SQL。
    ///
    /// 三条口径：
    /// 1. **逐条发、逐条报错** —— 一条失败不该吞掉后面的，用户要知道是哪条没生效
    ///    （`search_path` 没设上，后面所有查询都可能找错表）；
    /// 2. **只读连接上写语句直接拒绝**：复用 `ExecutionSafety` 的只读判定（关掉 Safe Mode 也拦得住），
    ///    但**不启用**高危确认 —— 启动 SQL 是用户自己配的常规设置（`SET`），不该每次连接都弹窗；
    /// 3. 失败只写状态栏，**不阻断连接**：连上了就是连上了，配置写错是另一件事。
    func runStartupStatements(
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
            statusMessage = L(.startupSQLRefused, offenders.count) + " " + (reasons.first ?? "")
            return
        }

        for statement in statements {
            do {
                _ = try await runSingleQuery(statement, on: service)
            } catch {
                statusMessage = L(.startupSQLFailed, statement, ErrorPresenter.message(for: error))
            }
        }
    }

    /// 退出口（按 ESC / 点框外）：只收掉请求，库一个字节不动。
    func cancelContainerRemoval() {
        pendingContainerRemoval = nil
    }

    /// 不记了（人按的取消）：一个字节都不落盘。
    func cancelQuickCapture() {
        quickCapture.end()
    }

    func cancelReschedule() {
        todoRescheduleDraft = nil
    }

    /// 退出口（按 ESC / 点框外）：只收掉请求，库一个字节不动。
    func cancelContainerEdit() {
        pendingContainerEdit = nil
        containerEditName = ""
    }

    /// 执行**已批准且可执行**的任务。失败要带服务端原话，且失败的任务不会因为再批准而复活。
    func executeApprovedMaintenanceTasks() async {
        guard var review = maintenanceReview else { return }
        let runnable = review.executableTasks(isSandboxed: isSandboxedBuild)
        guard !runnable.isEmpty else {
            maintenanceMessage = L(.maintenanceNothingApproved)
            return
        }
        guard let tab = selectedTab, let configuration = connection(for: tab) else {
            maintenanceMessage = L(.stateNotConnected)
            return
        }
        maintenanceIsRunning = true
        defer { maintenanceIsRunning = false }

        do {
            let service = try await ensureService(for: configuration, database: tab.database)
            for task in runnable {
                guard let sql = task.sql else { continue }
                do {
                    _ = try await runSingleQuery(sql, on: service)
                    review = MaintenancePlanner.record(review, taskID: task.id)
                    maintenanceMessage = L(.maintenanceExecutedOne, task.summary)
                } catch {
                    if error is CancellationError { break }
                    // 失败说明**两半**（队列 L-66 拍板口径 ①）：原串进机器载荷（JSON / 记录），
                    // 人话进界面那一行 —— 从前两处共用一份值 ⇒ 原串直接打到用户眼前。
                    let failure = MaintenanceTask.FailureNote(
                        raw: error.localizedDescription,
                        readable: ErrorPresenter.message(for: error)
                    )
                    review = MaintenancePlanner.record(review, taskID: task.id, failure: failure)
                    maintenanceMessage = L(.maintenanceFailedOne, task.id, failure.readable)
                }
                maintenanceReview = review
            }
            maintenanceReview = review
        } catch {
            maintenanceMessage = ErrorPresenter.message(for: error)
        }
    }

    func runDiagnosisQuery(_ sql: String, on service: any DatabaseService) async throws -> [[String?]] {
        var rows: [[String?]] = []
        for try await event in service.execute(sql, options: .default) {
            if case .resultSet(let result) = event {
                rows.append(contentsOf: result.rows)
            }
        }
        return rows
    }
}

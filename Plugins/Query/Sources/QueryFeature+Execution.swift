import Foundation
import DoyahCore

// MARK: - 执行 / 取消

extension QueryFeature {

    /// 从 UI 触发执行：把执行放到可跟踪的 Task 里，「停止」按钮才能取消它。
    public func startQuery(for tabID: UUID) {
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
    public func executeQuery(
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
            selection: host?.selectionForExecution(tabID: tabID)
        )
        if let mismatch = host?.selectionMismatch {
            // 判据看不见的时序，只能在现场留痕：缓存说 a+b，实际是 c+d。
            host?.logLine(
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
                host?.reportStatus(reasons.first ?? L(.safetyReadOnlyRefused))
                // 回执（`FR-STD-DB-TASK-003`）：**被拦下也是一次尝试** —— 一条语句都没发出去，
                // 因此里读作「未发出」（`.refused`）而不是失败，更不是成功。
                recordReceipt(
                    for: tabID,
                    configuration: configuration,
                    database: queryDatabase(for: configuration),
                    sql: sql,
                    scopeTitle: scopeTitle(resolution.source),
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
                    scopeTitle: scopeTitle(resolution.source),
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
            scopeName: scopeTitle(runningSource ?? resolution.source),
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
        let transactionConnectionID = configuration.id

        do {
            let service = try await ensureService(for: configuration, database: targetDatabase)
            updateTab(tabID) { $0.statusMessage = L(.stateExecuting) }

            var currentStatementIndex = 0

            let handle = executionHandles[tabID] ?? ExecutionHandle()
            executionHandles[tabID] = handle

            // 事务时序（FR-EXEC-15）：手工模式下**第一条语句前**才发 BEGIN（懒开启），
            // 失败的事务里直接拒绝继续执行 —— 否则用户会看到一条难懂的
            // 「current transaction is aborted」服务端错误。
            var transactionState = transactionSession(connectionID: transactionConnectionID, database: targetDatabase)
            let transactionAction = transactionState.prepareStatement()
            if case .refuse(let refusal) = transactionAction {
                setTransactionSession(transactionState, connectionID: transactionConnectionID, database: targetDatabase)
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
                    scopeTitle: scopeTitle(runningSource ?? resolution.source),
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
            setTransactionSession(transactionState, connectionID: transactionConnectionID, database: targetDatabase)
            if case .begin = transactionAction {
                do {
                    try await service.beginTransaction()
                } catch {
                    // BEGIN 没成功 = 没有事务：状态退回 idle，别让界面显示「事务进行中」。
                    transactionState.serverCommandFailed()
                    setTransactionSession(transactionState, connectionID: transactionConnectionID, database: targetDatabase)
                    let beginMessage = L(.transactionBeginFailed, failureText(error))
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
                        scopeTitle: scopeTitle(runningSource ?? resolution.source),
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
                scopeTitle: scopeTitle(runningSource ?? resolution.source),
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
                : tunnelAwareMessage(failureText(error), configuration: configuration)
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
                scopeTitle: scopeTitle(runningSource ?? resolution.source),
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
            var session = transactionSession(connectionID: transactionConnectionID, database: targetDatabase)
            session.statementFailed(reason: message)
            setTransactionSession(session, connectionID: transactionConnectionID, database: targetDatabase)
        }

        if Task.isCancelled {
            updateTab(tabID) { $0.statusMessage = L(.stateCancelled) }
        }

        updateTab(tabID) { $0.isExecuting = false }
    }

    public func cancelQuery(for tabID: UUID) async {
        // ① 先停本地的消费与生产（R-29：生产端会随消费者终止，剩余语句不再下发）。
        executionTasks[tabID]?.cancel()

        guard let tab = tabs.first(where: { $0.id == tabID }),
              let connectionID = tab.connectionID,
              let configuration = connections.first(where: { $0.id == connectionID }) else {
            return
        }

        let database = tab.database ?? currentDatabaseName(for: configuration)
        guard let service = cachedService(connectionID: connectionID, database: database) else { return }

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
}

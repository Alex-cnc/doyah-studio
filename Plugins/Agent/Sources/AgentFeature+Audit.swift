import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers
import DoyahCore
import DoyahPlatform
import DoyahQueryCore

// 执行审批与审计（提交 / 批准 / 拒绝 / 审计日志 / schema 摘要）

extension AgentFeature {

    /// 保存只读模式与白名单（复用配置持久化，不另开一份存储）。
    @discardableResult
    public func saveAgentGuardPolicy(_ policy: AgentGuardPolicy) async -> Bool {
        var configuration = agentConfiguration
        configuration.guardPolicy = policy.sanitized
        let succeeded = await saveAgentConfiguration(configuration, apiKey: nil)
        if succeeded {
            agentAuditMessage = L(.agentGuardSaved)
        }
        return succeeded
    }

    /// 读取本地审计日志（打开面板 / 刷新 / 清空后调用）。
    ///
    /// 顺带用日志重建待审批队列：审计是追加式的，重启后内存队列会空，
    /// 但日志里「待批准」那条还挂着 —— 按「同一动作取最后一条」恢复，
    /// 界面上才不会出现「日志说待批准、列表却说没有」。
    public func refreshAgentAudit() async {
        isAgentAuditLoading = true
        defer { isAgentAuditLoading = false }
        do {
            agentAuditRecords = try await agentAuditLog.entries()
            pendingAgentApprovals = AgentApproval.pending(from: agentAuditRecords)
            agentAuditError = nil
        } catch {
            agentAuditError = L(.agentAuditLoadFailed, failureText(error))
        }
    }

    /// 清空本地审计记录（界面必须二次确认后才会调用）。
    public func clearAgentAudit() async {
        do {
            try await agentAuditLog.removeAll()
            agentAuditRecords = []
            agentAuditError = nil
            agentAuditMessage = L(.agentAuditCleared)
        } catch {
            agentAuditError = L(.agentAuditLoadFailed, failureText(error))
        }
    }

    public func exportAgentAudit(format: AgentAuditExportFormat) async -> Bool {
        guard !agentAuditRecords.isEmpty else {
            agentAuditError = L(.agentAuditExportEmpty)
            return false
        }

        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "\(format.defaultBaseName).\(format.fileExtension)"
        if let type = UTType(filenameExtension: format.fileExtension) {
            panel.allowedContentTypes = [type]
        }
        guard panel.runModal() == .OK, let url = panel.url else { return false }

        do {
            let data = try await agentAuditLog.export(format)
            try data.write(to: url, options: [.atomic])
            agentAuditError = nil
            agentAuditMessage = L(.agentAuditExported, agentAuditRecords.count, url.lastPathComponent)
            return true
        } catch {
            agentAuditError = L(.agentAuditExportFailed, failureText(error))
            return false
        }
    }

    /// 智能体发起一次动作：过护栏 → 建审批单 / 直接拒绝 → **留痕**（FR-AI-09）。
    ///
    /// 行为边界值得写清楚：本方法**只判定与留痕，不执行**。
    /// - 只读模式下被拒的写操作 / DDL：连审批单都建不出来（`AgentActionGate` 返回 `.denied`），
    ///   只留一条 `denied` 记录并给出可读原因（AC-AI-02）；
    /// - 需要审批的：进待审批队列并弹出审批单，**批准之前不会执行**；
    /// - 无需审批的（只读查询 / 白名单类别）：返回 `.approved`，由调用方决定怎么处理，
    ///   `AgentSQLPanel` 仍走「放进新页签」——不自动执行（FR-AI-02）。
    @discardableResult
    public func submitAgentAction(_ sql: String) async -> AgentActionSubmission {
        let submission = AgentActionGate.submit(
            sql: sql,
            databaseType: selectedConnection?.dbType ?? .postgresql,
            policy: agentGuardPolicy,
            context: agentActionContext,
            // 客户端连接权限校验（`FR-AI-12` 客户端半，队列 `L-125`）：事实来自连接自己的属性
            // （`isReadOnly`，FR-CONN-17）与 `refreshDatabaseCreationPermission` 探到的结论（FR-META-11）。
            permissions: AgentConnectionPermissions(
                isReadOnly: selectedConnection?.isReadOnly ?? false,
                canCreateDatabase: canCreateDatabase
            ),
            language: agentIMLanguage
        )

        await appendAgentAudit(submission.record)

        switch submission {
        case .denied:
            agentAuditError = submission.message
        case .approved:
            agentAuditError = nil
        case .awaitingApproval(let approval):
            agentAuditError = nil
            pendingAgentApprovals.append(approval)
            agentApprovalRequest = approval
        }
        return submission
    }

    /// 审批单上的「预计影响行数」（§9.1.16 A4）：**问数据库自己的优化器**，不本地猜。
    ///
    /// 只跑 `EXPLAIN (FORMAT JSON)`（**不带 `ANALYZE`**）⇒ 不执行、不改任何数据。
    /// 估不出来时给**原因码**（界面翻成人话）—— 不报 `0`：`0` 是「一条都不命中」这个具体答案，
    /// 与「估不出来」是两件事，混在一起会让人拿假数当依据去点批准。
    public func estimateAgentPlanRows(for sql: String) async -> AgentPlanRows.Estimate {
        guard let statement = AgentPlanRows.explainStatement(for: sql) else {
            return .unavailable("notDataChange")
        }
        guard let configuration = selectedConnection else {
            return .unavailable("noConnection")
        }
        // 目前只有 PostgreSQL 这一支有 `EXPLAIN (FORMAT JSON)` 这个形状；别方言**如实说没接**，
        // 不拿别的语法去套（MySQL 的 `EXPLAIN FORMAT=JSON` 字段名不同，套了就是假数）。
        guard configuration.dbType == .postgresql else {
            return .unavailable("dialectUnsupported")
        }
        guard let service = try? await ensureService(for: configuration,
                                                     database: queryDatabase(for: configuration)) else {
            return .unavailable("noConnection")
        }
        var json: String?
        do {
            for try await event in service.execute(statement, options: .default, handle: ExecutionHandle()) {
                if case .resultSet(let result) = event {
                    // 结果只有一行一列（整份计划 JSON）—— 它留在本机给审批单看，不进模型上下文。
                    json = result.rows.first?.first ?? nil
                }
            }
        } catch {
            return .unavailable("queryFailed")
        }
        return AgentPlanRows.estimate(json: json)
    }

    /// 批准并执行一条待审批动作（审批单上的「批准并执行」）。
    public func approveAgentAction(id: UUID, note: String? = nil, tier: AgentApprovalTier = .once) async {
        // 三档授权（§3.36）：先把「以后还问不问」记下来，再走决策 —— 顺序与审计同向
        // （先落账、再执行）；`once` / 不可逆那一档什么都不记。
        if tier.remembersGrant, let approval = pendingAgentApprovals.first(where: { $0.id == id }),
           let request = Self.agentApprovalRequest(for: approval.record) {
            rememberAgentApprovalGrant(request, tier: tier, sessionID: agentApprovalCurrentSessionID)
        }
        await decideAgentAction(id: id, approve: true, note: note)
    }

    /// 把一条**待审审计记录**折成出单形状（作用域 / 危险面）—— 审批单与循环读同一套规则。
    ///
    /// 工具名从注册表取（不在这里写字面量）；作用域 = 这条 SQL 的原文摘要（换一句就重新问）；
    /// 危险面 = 首个关键字（`DELETE` / `DROP` / `TRUNCATE` ⇒ 只此一次）。
    public static func agentApprovalRequest(for record: AgentActionRecord) -> AgentApprovalRequest? {
        guard let tool = AgentToolRegistry.standard.definition(for: .queryDatabase) else { return nil }
        let material = [tool.name, record.sql, record.database ?? ""].joined(separator: "|")
        return AgentApprovalRequest(toolName: tool.name,
                                    fingerprint: AgentFingerprint.hash(material),
                                    payload: record.sql,
                                    scope: AgentApprovalScope.argumentDigest(material),
                                    hazard: AgentApprovalHazardRules.sql(record.sql))
    }

    /// 拒绝一条待审批动作：**不执行**，留痕。
    public func rejectAgentAction(id: UUID, note: String? = nil) async {
        await decideAgentAction(id: id, approve: false, note: note)
    }

    /// 重新弹出某条待审批动作的审批单（面板里点「查看…」）。
    public func presentAgentApproval(_ approval: AgentApproval) {
        guard approval.awaitsHumanDecision else { return }
        agentApprovalRequest = approval
    }

    /// 关掉审批单但不做决定：动作**留在待审批队列里**，关窗不等于批准。
    public func dismissAgentApprovalSheet() {
        agentApprovalRequest = nil
    }

    /// 追加一条审计记录：先落到内存（面板立刻看得见），再追加到 JSONL。
    /// 写盘失败必须说出来 —— 审计写不进去是安全问题，不能静默吞掉。
    public func appendAgentAudit(_ record: AgentActionRecord) async {
        agentAuditRecords.append(record)
        do {
            try await agentAuditLog.append(record)
        } catch {
            agentAuditError = L(.agentAuditLoadFailed, failureText(error))
        }
    }

    /// 斜杠命令那一行审计的落点（与工具 / 模型调用走**同一条**追加通道）。
    public func recordAgentSlashAudit(_ record: AgentActionRecord) async {
        await appendAgentAudit(record)
    }

    /// 一条**已批准**的配置变更真的落地。
    ///
    /// 本版只接得了 `/theme` —— 外观偏好已经是本进程的配置真值源（`appearanceMode`，
    /// 改完立即生效并落 `UserDefaults`）。`/model` 还没接：模型名归智能体设置面板
    /// （`FR-AGT-OPS-OBS-002` 那条「设置面板接线」），本函数**如实返回 `false`**，
    /// 由界面说「已批准但没有落地入口」—— 不假装改过。
    public func applyAgentSlashConfigChange(kind: AgentSlashCommandKind, argument: String) -> Bool {
        switch kind {
        case .theme:
            guard let preference = agentSlashThemePreference(from: argument) else { return false }
            appearanceMode = preference
            return true
        case .model, .help, .clear, .compact, .search, .stop, .steer, .queue:
            return false
        }
    }

    /// 审批决策：状态机流转 → （批准时）执行 → 追加终态记录。
    public func decideAgentAction(id: UUID, approve: Bool, note: String?) async {
        guard let index = pendingAgentApprovals.firstIndex(where: { $0.id == id }) else { return }
        var approval = pendingAgentApprovals[index]

        let trimmedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        let noteValue = (trimmedNote?.isEmpty ?? true) ? nil : trimmedNote

        // `FR-STD-DB-TASK-002`：**整批一次决定** —— 批准才交出语句、拒绝一条都不交、
        // 同一批没有「先发前两条试试」这一档。计划建不出来（空白语句等）时退回人点的那个选择，
        // 不因为构造失败反过来拦住审批。
        let batchPlan = highRiskPlan(for: approval.record)
        let batchOutcome = batchPlan.map {
            HighRiskTaskApproval.outcome(for: $0, decision: approve ? .approve : .reject)
        }
        let effectivelyApproved = batchOutcome.map(\.sendsAnything) ?? approve

        do {
            if effectivelyApproved {
                try approval.approve(by: NSUserName(), note: noteValue)
            } else {
                try approval.reject(by: NSUserName(), note: noteValue)
            }
        } catch {
            // 非法流转（例如已被处理过）不猜、不硬改，照实报错。
            agentAuditError = failureText(error)
            return
        }

        pendingAgentApprovals.remove(at: index)
        if agentApprovalRequest?.id == id { agentApprovalRequest = nil }

        if effectivelyApproved {
            // R-27（2026-09-23 评审）：**先落审计，再执行**。
            //
            // 执行是不可逆的；原来是先执行、后追加终态记录 —— 进程若在两者之间死掉，
            // 日志里就什么都没有：一次真打到库上的写操作，审计上等于没发生过。
            // 现在先写一条「已批准」（这本身就是必须留痕的事实），写不进去就**不执行**。
            do {
                try await agentAuditLog.append(approval.record)
                agentAuditRecords.append(approval.record)
            } catch {
                let message = L(.agentAuditLoadFailed, failureText(error))
                try? approval.markFailed(detail: message)
                agentAuditError = message
                if let pending = pendingDataTaskRuns.removeValue(forKey: id) {
                    await failDataTaskRun(pending, message: message)
                }
                await appendAgentAudit(approval.record)
                return
            }

            // R-26（同日评审）：**执行必须绑在审批时的那条连接上**。
            //
            // 审批单上写的是哪台库，执行时就该打哪台库；原来用的是"当前选中连接" ——
            // 批准之后切一下连接，同一条语句就落到生产上了。这是最不该有的错配。
            let current = agentActionContext
            let connectionMismatch = approval.record.connectionName != nil
                && approval.record.connectionName != current.connectionName
            let databaseMismatch = approval.record.database != nil
                && current.database != nil
                && approval.record.database != current.database
            if connectionMismatch || databaseMismatch {
                let message = L(
                    .agentApprovalConnectionMismatch,
                    approval.record.connectionName ?? "—",
                    current.connectionName ?? "—"
                )
                try? approval.markFailed(detail: message)
                agentAuditError = message
                if let pending = pendingDataTaskRuns.removeValue(forKey: id) {
                    await failDataTaskRun(pending, message: message)
                }
                await appendAgentAudit(approval.record)
                return
            }

            do {
                let rowsWritten = try await executeApprovedAgentAction(approval.record.sql)
                try approval.markExecuted()
                agentAuditError = nil
                agentAuditMessage = L(.agentApprovalApproved)
                // 数据任务的执行要接着收尾（导出产物 + 记执行历史）。
                if let pending = pendingDataTaskRuns.removeValue(forKey: id) {
                    await finishApprovedDataTaskRun(pending, rowsWritten: rowsWritten)
                }
            } catch {
                // 批准了但执行失败：记为 `failed`，失败原因进审计（不是静默失败）。
                let message = failureText(error)
                try? approval.markFailed(detail: message)
                agentAuditError = L(.errorQueryFailed, message)
                if let pending = pendingDataTaskRuns.removeValue(forKey: id) {
                    await failDataTaskRun(pending, message: message)
                }
            }
        } else {
            agentAuditError = nil
            agentAuditMessage = L(.agentApprovalRejected)
            if let pending = pendingDataTaskRuns.removeValue(forKey: id) {
                await rejectDataTaskRun(pending, message: L(.dataTaskRunRejected))
            }
        }

        await appendAgentAudit(approval.record)
    }

    /// 执行一条**已获批准**的智能体语句，复用既有的连接与逐条下发路径；
    /// 返回影响行数合计（没有该事件时为 `nil`），供执行历史记录「写入行数」。
    public func executeApprovedAgentAction(_ sql: String) async throws -> Int? {
        guard let configuration = selectedConnection else { throw AppError.notConnected }
        let service = try await ensureService(
            for: configuration,
            database: queryDatabase(for: configuration)
        )
        return try await runStatementsCountingAffected(
            sql,
            databaseType: configuration.dbType,
            on: service
        )
    }

    /// 供模型参考的 schema 摘要（NFR-AI-01：只有结构，没有行数据）。
    ///
    /// 取表清单走**一条**查询（方言的 `listTablesQuery`），并把数量封顶 ——
    /// 「最小外发」不只是不发结果集，也包括别把上千张表一股脑倒出去。
    /// 表结构摘要的**有界**取法：最多等 `seconds` 秒，超时就当没取到。
    ///
    /// 为什么必须有界：`agentSchemaSummary` 会经 `ensureService` 去连库，库不可达时
    /// 连接层可能长时间不返回（没有连接超时）—— 而它坐在**每一轮对话的必经之路**上，
    /// 一条等不到结果的 await 会把整轮（含 IM 派活）静默挂住。上下文是附加物，不是前置条件。
    public func agentSchemaSummaryWithTimeout(seconds: UInt64 = 3) async -> AgentSQLGenerator.SchemaSummary? {
        await withTaskGroup(of: AgentSQLGenerator.SchemaSummary?.self) { group in
            group.addTask { [weak self] in
                guard let self else { return nil }
                return try? await self.agentSchemaSummary(includeTableList: true)
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    public func agentSchemaSummary(includeTableList: Bool) async throws -> AgentSQLGenerator.SchemaSummary {
        guard let configuration = selectedConnection else {
            throw AppError.notConnected
        }
        let database = currentDatabaseName(for: configuration)
        guard includeTableList else {
            return AgentSQLGenerator.SchemaSummary(database: database, tables: [])
        }

        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        let service = try await ensureService(for: configuration, database: database)
        let result = try await runSingleQuery(dialect.listTablesQuery(database: database, schema: nil), on: service)
        // 列名兼容两套命名（PG 的 information_schema 用 table_name，GBase 的 SHOW TABLES 用第一列）；
        // 这里只认表名这一列，避免把整行原样外发。
        let nameIndex = result.columns.firstIndex { column in
            ["table_name", "name", "tables_in_" + database.lowercased()].contains(
                column.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            )
        } ?? (result.columns.isEmpty ? nil : 0)
        // 有 table_schema 就用它（不同方言 / 版本给不给这一列不一样，缺了就退回方言默认）。
        let schemaIndex = result.columns.firstIndex {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "table_schema"
        }

        guard let nameIndex else {
            return AgentSQLGenerator.SchemaSummary(database: database, tables: [])
        }

        let listed = result.rows.prefix(Self.agentTableListLimit).compactMap { row -> (name: String, schema: String?)? in
            guard nameIndex < row.count,
                  let raw = row[nameIndex],
                  case let name = raw.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty
            else { return nil }
            var schema: String?
            if let schemaIndex, schemaIndex < row.count, let rawSchema = row[schemaIndex] {
                let trimmed = rawSchema.trimmingCharacters(in: .whitespacesAndNewlines)
                schema = trimmed.isEmpty ? nil : trimmed
            }
            return (name, schema)
        }

        // 补列：**模型看不到列名就写不准查询**，所以列才是 schema 摘要里最有用的部分。
        // 同时封两道口子——表数与总列数都设上限，避免一次外发把整库结构倒出去（NFR-AI-01）。
        var tables: [AgentSQLGenerator.SchemaSummary.Table] = []
        var columnBudget = Self.agentColumnBudget

        for entry in listed {
            guard columnBudget > 0 else {
                tables.append(AgentSQLGenerator.SchemaSummary.Table(schema: entry.schema, name: entry.name))
                continue
            }
            let specs = (try? await agentColumnSpecs(
                table: entry.name,
                schema: entry.schema,
                database: database,
                configuration: configuration,
                dialect: dialect
            )) ?? []
            let columns = specs.prefix(columnBudget).map {
                AgentSQLGenerator.SchemaSummary.Column(name: $0.name, type: $0.typeName)
            }
            columnBudget -= columns.count
            tables.append(
                AgentSQLGenerator.SchemaSummary.Table(
                    schema: entry.schema,
                    name: entry.name,
                    columns: Array(columns)
                )
            )
        }

        return AgentSQLGenerator.SchemaSummary(database: database, tables: tables)
    }

    /// 取某张表的列（供 schema 摘要外发使用）；失败返回空数组，不让整次生成失败。
    public func agentColumnSpecs(
        table: String,
        schema: String?,
        database: String,
        configuration: ConnectionConfig,
        dialect: any SQLDialect
    ) async throws -> [ColumnMeta] {
        let service = try await ensureService(for: configuration, database: database)
        let result = try await runSingleQuery(
            dialect.listColumnsQuery(table: table, schema: schema),
            on: service
        )
        return ColumnSpecParser.columns(from: result)
    }
}

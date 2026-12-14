import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers
import DoyahCore
import DoyahPlatform
import DoyahQueryCore

// 审批单的兑现、一步撤销、整批撤回与交付面读数

extension AgentFeature {

    /// `query_db` 的宿主实现（`FR-AI-20` ①）：对着**当前选中连接**跑一次 SQL，
    /// 只回**结构化结果**（列名 / 影响行数 / 语句类型）—— **行数据在这里就地丢弃**（A 口径）。
    ///
    /// 两条既有纪律照旧：
    /// · 计数走 `AffectedRowsTally`（**全工程唯一计数入口**，R-32）—— 不在这里自己 `switch` 累加；
    /// · 起服务走既有的 `ensureService`（与手工执行同一条路），不另开一个连接。
    public func runAgentDatabaseQuery(_ sql: String) async throws -> AgentQueryExecution {
        guard let configuration = selectedConnection else { throw AppError.notConnected }
        let service = try await ensureService(for: configuration,
                                              database: queryDatabase(for: configuration))
        var tally = AffectedRowsTally()
        var columns: [String] = []
        for try await event in service.execute(sql, options: .default, handle: ExecutionHandle()) {
            switch event {
            case .resultSet(let result):
                columns = result.columns.map(\.name)     // 只取**列名**：行数据到此为止
                tally.absorb(event)
            case .finished(let summary):
                tally.absorb(event)
                if let affected = summary.affectedRows, affected > 0 {
                    return AgentQueryExecution(columns: columns,
                                               affectedRows: affected,
                                               statementKind: statementKind(of: sql))
                }
            default:
                tally.absorb(event)
            }
        }
        return AgentQueryExecution(columns: columns,
                                   affectedRows: tally.total,
                                   statementKind: statementKind(of: sql))
    }

    /// 兑现一次已批准的写（`FR-AI-23` ④：批准之后才应用）。
    ///
    /// `FR-AI-25` ⑤ 的两半都在这一段里：
    /// · **落到编辑器缓冲区**：写盘之后，若这份文件正开在某个页签且**没有未保存改动**，
    ///   立刻把新正文推进缓冲区（不用等文件监听那一拍）；有未保存改动 ⇒ 缓冲区不动，
    ///   交给既有的「磁盘已改」提示（`reloadTab(force: false)` 的老口径，站人这一边）。
    /// · **留下可撤销的原文**：写之前把 `before` 读下来记账 —— 账记在**写成功之后**，
    ///   写失败就不该留下一条「能撤销」的空账。
    public func applyAgentChatApproval(card: AgentToolCard, workspacePath: String,
                                tier: AgentApprovalTier = .once) async -> AgentApplyResult {
        startupLog("批准兑现：\(card.name) 指纹=\(card.approvalFingerprint?.prefix(8) ?? "nil") 档=\(tier.rawValue)")
        // **执行口只有一处：循环**。这里只负责「把批准送到循环手上」：
        // · 循环正在等 ⇒ 当场唤醒，它就地重派；
        // · 循环还没开始等（几毫秒的时序差）⇒ 先记账，它来等的时候立刻兑现。
        // 以前这里也自己执行一遍，于是「循环重发 + 这侧执行」两条路各跑一次，还互相覆盖。
        if let fingerprint = card.approvalFingerprint, !fingerprint.isEmpty {
            if agentApprovalWaiters[fingerprint] != nil {
                resolveAgentApproval(fingerprint: fingerprint, granted: true, tier: tier)
            } else {
                agentPendingGrants[fingerprint] = tier
                startupLog("批准先到：\(card.name) 指纹=\(fingerprint.prefix(8)) 档=\(tier.rawValue) ⇒ 已记账，等循环来取")
            }
            return .success
        }
        guard let fingerprint = card.approvalFingerprint,
              let arguments = AgentToolArguments.parse(card.arguments),
              let definition = (agentMCPRegistry ?? AgentToolRegistry.standard).definition(named: card.name)
                ?? AgentToolRegistry.standard.definition(named: card.name) else { return .failure("applyFailed") }
        let root = URL(fileURLWithPath: workspacePath)
        let tools = AgentWorkspaceTools(root: root, harmStopLog: .default)
        let targetPath = arguments["path"] ?? ""
        // **先读原文**：撤销要用的就是它（应用前不存在 ⇒ nil）。
        let beforeText: String? = {
            guard case .file(let output) = tools.readFile(path: targetPath) else { return nil }
            return output.truncated ? nil : output.text
        }()
        // 截断过就不记「原文」：拿半截正文当撤销目标会把文件删短 —— 宁可不给撤销，也不给错的撤销。
        let canRestore = beforeText != nil || !fileExists(at: targetPath, root: root)

        // 按**能力**分派，不按工具名试错（试错的代价是「第一次尝试被拒」也留痕，
        // 而这一步正是要把「批了的那一条」原样送进执行器）。
        switch definition.capability {
        // ① 写文件那一档（`FR-AI-23` ④）。
        case .writeFile:
            let outcome = tools.writeFile(path: targetPath,
                                          content: arguments["content"] ?? "",
                                          tool: definition,
                                          guardPolicy: agentGuardPolicy,
                                          fingerprint: fingerprint,
                                          granted: [fingerprint],
                                          // `FR-AI-31` ①：出单那一刻的基线（卡片上记着）——
                                          // 审批之后文件被改过 ⇒ 不拿旧审批盖新内容，如实拒。
                                          baseDigest: card.baseDigest)
            switch outcome {
            case .wrote(let written):
                if canRestore {
                    agentEditJournal.record(cardID: card.id, path: written.path,
                                            before: beforeText, after: written.text)
                }
                // 账变了 ⇒ 界面上「这一批还能撤几个」跟着变（整批撤回的入口靠它显示/隐藏）。
                syncAgentBatchRevertState()
                syncEditorBuffer(path: written.path, root: root)
                return .success
            case .refused(let code, _):
                // **原因原样报出来**（写冲突 / 基线过期 / 写盘失败各是一件事）。
                return .failure(code.rawValue)
            default:
                return .failure("applyFailed")
            }
        // ①' 定点改代码那一档：与整篇重写**同一套**兑现与撤销（差异预览、逐次指纹、逐字节撤销）。
        // 这一段此前**没有**：`edit_file` 有审批单、Dispatcher 也认，但从界面批了之后没人兑现 ——
        // 「批了没落地」比「不给批」更坏，所以随本轮的「应用 + 撤销」一起补上。
        case .editFile:
            let outcome = tools.editFile(path: targetPath,
                                         oldString: arguments["old_string"] ?? "",
                                         newString: arguments["new_string"] ?? "",
                                         tool: definition,
                                         guardPolicy: agentGuardPolicy,
                                         fingerprint: fingerprint,
                                         granted: [fingerprint])
            switch outcome {
            case .wrote(let written):
                if canRestore {
                    agentEditJournal.record(cardID: card.id, path: written.path,
                                            before: beforeText, after: written.text)
                }
                // 账变了 ⇒ 界面上「这一批还能撤几个」跟着变（整批撤回的入口靠它显示/隐藏）。
                syncAgentBatchRevertState()
                syncEditorBuffer(path: written.path, root: root)
                return .success
            case .refused(let code, _):
                return .failure(code.rawValue)
            default:
                return .failure("applyFailed")
            }
        // ② MCP 工具那一档（`FR-AI-21` ④）：用户在页签里点了「批准」⇒ **这一次**才真的发给远端。
        // 名字与参数原样（卡片上存的就是模型给的那份），远端报错原样回来（不改写成「成功」）。
        case .mcpTool:
            guard let mcp = agentMCPBridge else { return .failure(AgentToolRefusal.mcpNotConfigured.rawValue) }
            switch mcp.call(tool: card.name, argumentsJSON: card.arguments) {
            case .result(let call):
                return call.isError ? .failure("mcpRemoteError") : .success
            case .failure(let code, _):
                return .failure(code)
            }
        default:
            break
        }
        // ② 跑命令那一档（`FR-AI-20`）：**同一张单、同一份指纹** —— 兑现在这里。
        // 判定**不在这里重做**：`runCommand` 内部会拿这张单的指纹再核一次，并再走一次白名单
        //（对不上 ⇒ `.refused`，不执行）。换句话说，这里只是"把已批准的那一条送进执行器"，
        // 真正的闸始终只有一处。
        startupLog("兑换命令：cmd=\(arguments["command"] ?? "") 指纹=\(fingerprint.prefix(8)) readOnly=\(agentGuardPolicy.readOnly)")
        let commandOutcome = await tools.runCommand(arguments["command"] ?? "",
                                              tool: definition,
                                              guardPolicy: agentGuardPolicy,
                                              fingerprint: fingerprint,
                                              granted: [fingerprint],
                                              runner: agentCommandRunner(for: workspacePath, limits: AgentCommandLimits()))
        startupLog("兑换命令结局：\(String(describing: commandOutcome).prefix(80))")
        switch commandOutcome {
        case .command(let result):
            // 交付面（`FR-STD-WS-AI-002` ③）：这一批**最后一条真跑起来的命令**的读数。
            // 非零退出必须留下来 —— 交付面据此写「没跑通」，而不是默认「跑通了」。
            // 输出尾只取末 12 行（界面折叠看，不参与判定）。
            wishDeliveryValidation = WishValidation(command: arguments["command"] ?? "",
                                                    exitCode: Int(result.exitCode),
                                                    outputTail: AgentWorkspaceContext.tailLines(of: result.combined,
                                                                                                keeping: 12))
            syncAgentBatchRevertState()
            return .success
        case .refused(let code, _):
            return .failure(code.rawValue)
        default:
            return .failure("applyFailed")
        }
    }

    /// **一步撤销**（`FR-AI-25` ⑤）：把这张卡片已经落盘的改动退回去。
    ///
    /// 结局分三种，界面话不一样（不许压成一句「撤不了」）：
    /// · `.success` —— 文件已逐字节回到应用前（或应用前本来没有 ⇒ 已删掉）；
    /// · `.failure("drifted")` —— 应用之后文件又被改过（人 / 别的工具）⇒ **不回退**，让人先看正文；
    /// · `.failure("failed")` —— 写盘出错 / 路径越界 / 账上没有这一笔，可原样重试或如实报。
    public func undoAgentChatApproval(card: AgentToolCard, workspacePath: String) async -> AgentUndoResult {
        guard let edit = agentEditJournal.entry(for: card.id) else { return .failure("failed") }
        let reverter = AgentEditReverter(root: URL(fileURLWithPath: workspacePath))
        switch reverter.revert(edit) {
        case .restored, .removed:
            agentEditJournal.markUndone(card.id)
            syncEditorBuffer(path: edit.path, root: URL(fileURLWithPath: workspacePath))
            return .success
        case .refused(_, let detail):
            // `drifted` 是「不改」而不是「没改成」—— 单独一档，界面上说的是「先看正文」。
            return .failure(detail == "drifted" ? "drifted" : "failed")
        }
    }

    /// **一批一次撤回**（`FR-STD-WS-EDIT-015` ①）：把这一次任务里 Agent 写过的文件一次退回去。
    ///
    /// 三条纪律都不在这里判（判定在 Core，判据也在那边咬）：
    /// · **只撤 Agent 改的** —— 账上只有 Agent 真写成功的那些，人手改的文件根本不在账上；
    /// · **人改过的不覆盖**：`plan` 给 `conflict`、`apply` 一个字都不动，撤不了的进回执逐条点名（②）；
    /// · 撤完留**回执** + **反向批次** ⇒ 「撤销这次撤回」把文件送回 Agent 写完那一份（③）。
    ///
    /// 结局：至少撤成一条 ⇒ `.success`（哪几条没撤在回执里，由界面说出来）；一条都没撤成 ⇒ `.failure("drifted")`。
    public func revertAgentBatch(workspacePath: String) async -> AgentUndoResult {
        let root = URL(fileURLWithPath: workspacePath)
        let edits = agentEditJournal.undoable
        guard !edits.isEmpty else { return .failure("failed") }
        let batchID = UUID()
        do {
            let run = try runAgentBatch(AgentWriteBatchRevert.snapshots(from: edits), root: root)
            let cardIDs = edits.filter { run.moved.contains($0.path) }.map(\.cardID)
            for id in cardIDs { agentEditJournal.markUndone(id) }
            for path in run.moved { syncEditorBuffer(path: path, root: root) }
            let receipt = AgentBatchRevertReceipt.make(batchID: batchID, at: Date(),
                                                       result: run.result, cardIDs: cardIDs)
            // 反向批次：撤完之后还能退回去（空批次 = 一条都没动，别留一个空壳）。
            let redo = AgentWriteBatchStore(runID: "redo-" + batchID.uuidString)
            for snapshot in run.inverse { redo.record(snapshot) }
            agentBatchRedo = redo.isEmpty ? nil : redo
            agentBatchRevert = AgentBatchRevertState(pending: agentBatchRevertPending,
                                                     receipt: receipt,
                                                     redoPending: redo.all.count)
            return run.result.applied > 0 ? .success : .failure("drifted")
        } catch {
            syncAgentBatchRevertState(lastFailure: "failed")
            return .failure("failed")
        }
    }

    /// 「撤销这次撤回」：把这一批送回 Agent 写完那一份（验收 ③ 的可再撤回）。
    ///
    /// 只留一层反向批次：用掉就没有了 —— 再往回走要重新点「整批撤回」。
    /// 栈不留两深，因为「我现在停在哪一版」靠这行字说不清。
    public func redoAgentBatchRevert(workspacePath: String) async -> AgentUndoResult {
        let root = URL(fileURLWithPath: workspacePath)
        guard let redo = agentBatchRedo, !redo.isEmpty else { return .failure("failed") }
        do {
            let run = try runAgentBatch(redo.all, root: root)
            // 送回去之后这一笔重新算「可撤」（撤 → 再撤 → 再撤…… 每一层都由人点）。
            for id in agentBatchRevert.receipt?.cardIDs ?? [] { agentEditJournal.unmarkUndone(id) }
            for path in run.moved { syncEditorBuffer(path: path, root: root) }
            agentBatchRedo = nil
            agentBatchRevert = AgentBatchRevertState(pending: agentBatchRevertPending,
                                                     receipt: agentBatchRevert.receipt,
                                                     redoPending: 0)
            return run.result.applied > 0 ? .success : .failure("drifted")
        } catch {
            syncAgentBatchRevertState(lastFailure: "failed")
            return .failure("failed")
        }
    }

    /// 界面读数跟着账走（还能撤几个 / 上一批回执 / 可再撤回几步）。
    public func syncAgentBatchRevertState(lastFailure: String? = nil) {
        agentBatchRevert = AgentBatchRevertState(pending: agentBatchRevertPending,
                                                 receipt: agentBatchRevert.receipt,
                                                 redoPending: agentBatchRedo?.all.count ?? 0,
                                                 lastFailure: lastFailure)
        // 交付面（`FR-STD-WS-AI-002` ①）与撤账同一把边界：账变一次，清单跟着变一次。
        syncWishDelivery()
    }

    /// 一批快照 → 计划 → 落盘。**反向批次在落盘之前算**（落盘后盘上已是撤后的样子，前像就没了）。
    ///
    /// 返回的三样都不是这里数的：`applied` / `conflicts` 是 `apply` 的读数，
    /// `moved` 是计划里真会动盘的那几步（冲突步不算动过）。
    public func runAgentBatch(_ snapshots: [AgentWriteSnapshot],
                               root: URL) throws
        -> (result: (applied: Int, conflicts: [AgentRevertStep]), inverse: [AgentWriteSnapshot], moved: [String]) {
        let reader = agentBatchReader(root: root)
        let steps = AgentWriteBatchRevert.plan(snapshots: snapshots, reader: reader)
        let inverse = AgentWriteBatchRevert.inverse(of: steps, reader: reader)
        let result = try AgentWriteBatchRevert.apply(steps) { path, text in
            guard case .inside(let url) = AgentWorkspaceSandbox.resolve(path, in: root) else {
                throw AgentBatchRevertError.outsideWorkspace(path)
            }
            if let text {
                try text.write(to: url, atomically: true, encoding: .utf8)
            } else {
                try FileManager.default.removeItem(at: url)
            }
        }
        let moved = steps.compactMap { step -> String? in
            switch step {
            case .restore(let path, _), .delete(let path): return path
            case .conflict: return nil
            }
        }
        return (result, inverse, moved)
    }

    /// 撤回时要读的「盘上现在这一份」——越界一律回 `nil`（于是那一条按冲突处理，不写盘）。
    public func agentBatchReader(root: URL) -> (String) -> String? {
        { path in
            guard case .inside(let url) = AgentWorkspaceSandbox.resolve(path, in: root) else { return nil }
            return try? String(contentsOf: url, encoding: .utf8)
        }
    }
}

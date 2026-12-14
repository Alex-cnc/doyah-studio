import Foundation
import DoyahCore
import DoyahPlatform

/// 从宿主类体搬出来的几条 Agent 口径（原在 `AppState` 的类体里，不在族文件里）：
/// `fileExists` / `syncWishDelivery` / `highRiskPlan` / `estimateHighRiskPlan` / `isMissed`。
/// 它们只服务这一族（高风险审批单的逐条影响面、整批撤回后的交付面、错过窗口判定），
/// 宿主那边只留一条转发。
@MainActor
extension AgentFeature {

    /// 文件在不在（撤销账用：应用前不存在 ⇒ 撤销 = 删）。
    public func fileExists(at path: String, root: URL) -> Bool {
        guard case .inside(let url) = AgentWorkspaceSandbox.resolve(path, in: root) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    /// 交付面跟着「账 + 验证读数」走（`FR-STD-WS-AI-002` ①③）。
    ///
    /// · 账空、也没有验证读数 ⇒ `nil`：这一批什么都没发生，界面上不留空壳清单；
    /// · 账空但跑过命令 ⇒ 照样出清单，判定落 `.noChanges`（**没改就是没改**，不编工作量）；
    /// · 清单本身由 `WishDelivery` 从账反推 —— 这里不另存前像、也不自己数行数。
    public func syncWishDelivery() {
        let edits = agentEditJournal.undoable
        guard !edits.isEmpty || wishDeliveryValidation != nil else {
            wishDelivery = nil
            return
        }
        wishDelivery = WishDelivery.proposal(runID: "delivery-batch",
                                             root: host?.workspaceRootPath ?? "",
                                             edits: edits,
                                             validation: wishDeliveryValidation)
    }

    /// 高危任务的**逐条**影响面（`FR-STD-DB-TASK-002` 判据①「预估影响范围」）。
    ///
    /// 为什么逐条各问一次而不是整批一个数：`TRUNCATE` + `INSERT ... SELECT` 这种批量，
    /// 合计会把「其中一条扫全表」摊平；人能拿来做决定的正是**哪一条**要大动。
    /// 每一条都走同一条 `EXPLAIN (FORMAT JSON)`（不带 `ANALYZE`，不发语句本身），
    /// 估不出来就按原因码如实标 —— 不填 0。
    public func estimateHighRiskPlan(_ plan: HighRiskTaskApproval.Plan) async -> HighRiskTaskApproval.Plan {
        var filled = plan
        for statement in plan.statements {
            switch await estimateAgentPlanRows(for: statement.sql) {
            case .rows(let count):
                filled.setImpact(.rows(count), forIndex: statement.index)
            case .unavailable(let code):
                filled.setImpact(.unavailable(code), forIndex: statement.index)
            }
        }
        return filled
    }

    /// 给审批单摆出「逐条」形状的计划（没指定库时也照建：目标库那一格如实写「未指定」）。
    public func highRiskPlan(for record: AgentActionRecord) -> HighRiskTaskApproval.Plan? {
        try? HighRiskTaskApproval.plan(
            sql: record.sql,
            targetDatabase: record.database,
            databaseType: selectedConnection?.dbType ?? .postgresql
        )
    }

    /// 判定是不是「错过」这一档（`ScheduleDecision` 只给了 `isDue`，这里不往 Core 件加东西）。
    public func isMissed(_ decision: ScheduleDecision?) -> Bool {
        guard let decision else { return false }
        if case .missed = decision { return true }
        return false
    }
}

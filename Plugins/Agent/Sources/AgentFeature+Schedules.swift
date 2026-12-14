import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers
import DoyahCore
import DoyahPlatform
import DoyahQueryCore

// 定时调度与 MCP 审批队列

extension AgentFeature {

    /// 启动 App 侧调度 tick（幂等；窗口出现时调一次）。判定是纯时间计算（Core），这里只负责「隔一会儿问一次」。
    public func startAgentScheduleTicker() {
        guard agentScheduleTicker == nil else { return }
        agentScheduleTicker = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tickAgentSchedules()
                try? await Task.sleep(for: AgentFeature.agentScheduleTickInterval)
            }
        }
    }

    public func stopAgentScheduleTicker() {
        agentScheduleTicker?.cancel()
        agentScheduleTicker = nil
    }

    /// 读条目与历史（打开面板 / 起 tick 前各一次）。
    public func loadAgentSchedules() async {
        do {
            agentSchedules = try await agentScheduleStore.entries()
            agentScheduleRuns = try await agentScheduleStore.runs()
        } catch {
            agentSchedules = []
            agentScheduleRuns = []
        }
        refreshAgentScheduleDecisions()
    }

    public func saveAgentSchedule(_ entry: AgentScheduleEntry) async {
        _ = try? await agentScheduleStore.save(entry)
        await loadAgentSchedules()
    }

    public func setAgentScheduleEnabled(_ isEnabled: Bool, id: UUID) async {
        _ = try? await agentScheduleStore.setEnabled(isEnabled, id: id)
        await loadAgentSchedules()
    }

    public func deleteAgentSchedule(id: UUID) async {
        try? await agentScheduleStore.delete(id: id)
        if agentScheduleMissedEntryID == id { agentScheduleMissedEntryID = nil }
        await loadAgentSchedules()
    }

    /// 最近一次**成功**触发的时刻 —— 判定与「下次执行」都用它（不另存一份）。
    public func agentScheduleLastSuccessfulRun(for entryID: UUID) -> Date? {
        AgentScheduleLedger(records: agentScheduleRuns).lastSuccessfulRun(for: entryID)
    }

    /// 最近一次留痕（列表行那一句「最近一跑」用）。
    public func agentScheduleLatestRun(for entryID: UUID) -> AgentScheduleRunRecord? {
        agentScheduleRuns.last { $0.entryID == entryID }
    }

    /// 某条目当前的判定；没 tick 过时给一个即时判定（不写状态）。
    public func agentScheduleDecision(for entry: AgentScheduleEntry, now: Date = Date()) -> ScheduleDecision {
        agentScheduleDecisions[entry.id]
            ?? AgentSchedulePlanner.decision(
                for: entry,
                now: now,
                lastRun: agentScheduleLastSuccessfulRun(for: entry.id),
                grace: Self.agentScheduleGrace
            )
    }

    public func refreshAgentScheduleDecisions() {
        let now = Date()
        var decisions: [UUID: ScheduleDecision] = [:]
        for entry in agentSchedules {
            decisions[entry.id] = AgentSchedulePlanner.decision(
                for: entry,
                now: now,
                lastRun: agentScheduleLastSuccessfulRun(for: entry.id),
                grace: Self.agentScheduleGrace
            )
        }
        agentScheduleDecisions = decisions
        agentScheduleMissedEntryID = agentSchedules.first { isMissed(decisions[$0.id]) }?.id
    }

    /// 用户确认「现在就执行那一次错过的」（②：只有这里能让错过的那一次跑起来；留痕记的仍是**原**计划时刻）。
    public func runMissedAgentScheduleNow() async {
        guard let entryID = agentScheduleMissedEntryID,
              let entry = agentSchedules.first(where: { $0.id == entryID }) else { return }
        let lastRun = agentScheduleLastSuccessfulRun(for: entryID)
        let plan = AgentSchedulePlanner.plan(
            for: entry,
            now: Date(),
            lastRun: lastRun,
            confirmedMissed: true,
            grace: Self.agentScheduleGrace
        )
        if case .missed(let plannedAt, _) = AgentSchedulePlanner.decision(
            for: entry, now: Date(), lastRun: lastRun, grace: Self.agentScheduleGrace
        ) {
            agentScheduleLastAttempts[entryID] = plannedAt
        }
        await applyAgentSchedulePlan(plan, entry: entry)
        agentScheduleMissedEntryID = nil
    }

    public func dismissAgentScheduleMissed() {
        // 只把提示收起来（同一计划时刻仍不补跑：`agentScheduleLastAttempts` 已经把它钉住）。
        if let entryID = agentScheduleMissedEntryID {
            if let decision = agentScheduleDecisions[entryID], case .missed(let plannedAt, _) = decision {
                agentScheduleLastAttempts[entryID] = plannedAt
            }
        }
        agentScheduleMissedEntryID = nil
    }

    /// 走一次调度判定：到点的起会话、错过的摆提示（**默认不补跑**）、停用与未到的一律不动（④）。
    public func tickAgentSchedules() async {
        guard !agentSchedules.isEmpty else { return }
        let now = Date()
        for entry in agentSchedules {
            let lastRun = agentScheduleLastSuccessfulRun(for: entry.id)
            let decision = AgentSchedulePlanner.decision(
                for: entry, now: now, lastRun: lastRun, grace: Self.agentScheduleGrace
            )
            agentScheduleDecisions[entry.id] = decision
            let plan = AgentSchedulePlanner.plan(
                for: entry, now: now, lastRun: lastRun, grace: Self.agentScheduleGrace
            )
            await applyAgentSchedulePlan(plan, entry: entry)
        }
        agentScheduleMissedEntryID = agentSchedules.first { entry in
            isMissed(agentScheduleDecisions[entry.id])
                && agentScheduleLastAttempts[entry.id] == nil
        }?.id
    }

    /// 把一份计划落到盘上（留痕）并（到点 / 已确认错过时）起一次会话。
    public func applyAgentSchedulePlan(_ plan: AgentScheduleRunPlan, entry: AgentScheduleEntry) async {
        switch plan {
        case .idle(let reason):
            // 错过窗口：记一条 **skipped** —— 它正是「没补跑」的证据（同一计划时刻只记一次）。
            guard case .missed(let plannedAt, _) = reason else { return }
            if let attempted = agentScheduleLastAttempts[entry.id], attempted >= plannedAt { return }
            agentScheduleLastAttempts[entry.id] = plannedAt
            guard let record = plan.record(entryID: entry.id, startedAt: Date(),
                                           detail: L(.agentScheduleRunNotStarted)) else { return }
            try? await agentScheduleStore.appendRun(record)

        case .run(let plannedAt, _):
            if let attempted = agentScheduleLastAttempts[entry.id], attempted >= plannedAt { return }
            agentScheduleLastAttempts[entry.id] = plannedAt
            guard let record = plan.record(entryID: entry.id, startedAt: Date()) else { return }
            try? await agentScheduleStore.appendRun(record)
            let started = await agentScheduleRunner?(entry, plannedAt) ?? false
            _ = try? await agentScheduleStore.finishRun(
                id: record.id,
                status: started ? .succeeded : .failed,
                at: Date(),
                detail: started ? L(.agentScheduleRunStarted) : L(.agentScheduleRunNotStarted)
            )
        }
        agentScheduleRuns = (try? await agentScheduleStore.runs()) ?? agentScheduleRuns
    }

    public func openMCPApprovals() {
        mcpApprovalMessage = nil
        refreshMCPApprovals()
        isMCPApprovalPresented = true
        startMCPApprovalWatching()
    }

    public func closeMCPApprovals() {
        mcpApprovalWatcher?.cancel()
        mcpApprovalWatcher = nil
        isMCPApprovalPresented = false
    }

    /// 轮询队列：外部调用可能在我们看别处时进来（**界面上要能"冒出来"**，
    /// 否则用户永远不知道有人在等审批）。
    public func startMCPApprovalWatching() {
        mcpApprovalWatcher?.cancel()
        mcpApprovalWatcher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard let self, !Task.isCancelled else { return }
                await MainActor.run { self.refreshMCPApprovals() }
            }
        }
    }

    public func refreshMCPApprovals() {
        let store = mcpApprovalStore
        do {
            mcpPendingApprovals = try store.pending()
            mcpApprovalBadLines = store.malformedLineCount()
        } catch {
            mcpApprovalMessage = error.localizedDescription
        }
    }

    /// 写一条决定（批准只对**这一次**有效 —— 判据在 Core，界面不改判据）。
    public func decideMCPApproval(requestID: String, approved: Bool) {
        do {
            try mcpApprovalStore.decide(requestID: requestID, approved: approved)
            mcpApprovalMessage = L(
                .mcpApprovalDecided,
                approved ? L(.mcpApprovalAllow) : L(.mcpApprovalDeny),
                requestID
            )
            refreshMCPApprovals()
        } catch {
            mcpApprovalMessage = error.localizedDescription
        }
    }
}

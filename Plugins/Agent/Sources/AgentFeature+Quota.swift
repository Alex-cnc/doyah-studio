import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers
import DoyahCore
import DoyahPlatform
import DoyahQueryCore

// 配额账本 / 插件目录 / 运行时配置 / 显示开关

extension AgentFeature {

    /// 读一次盘（幂等）。**每次发请求之前都要走一遍** —— 所有调用路径共用这一个读数，
    /// 免得「对话记了、生成 SQL 没记」这类分叉再次出现。
    @discardableResult
    public func loadAgentQuotaLedgerIfNeeded() -> AgentQuotaLedger {
        guard !agentQuotaLedgerLoaded else { return agentQuotaLedger }
        agentQuotaLedgerLoaded = true
        let reading = agentQuotaLedgerStore.load()
        agentQuotaLedger = reading.ledger
        agentQuotaLedgerDegraded = reading.degraded
        return agentQuotaLedger
    }

    /// 本次调用该带上的账本（读盘幂等后的那一份）。
    public func agentQuotaLedgerForNextCall() -> AgentQuotaLedger {
        loadAgentQuotaLedgerIfNeeded()
    }

    /// 记账：内存 + 盘上一起更新。写不进去只标降级 —— 记账是旁路，不能把这一轮跑失败。
    public func recordAgentQuota(_ ledger: AgentQuotaLedger) {
        agentQuotaLedger = ledger
        if !agentQuotaLedgerStore.save(ledger) {
            agentQuotaLedgerDegraded = true
        }
    }

    /// **对话那条路的配额回写**（`NFR-AI-04` + `FR-AGT-AI-004` ③）：一轮跑完把账本交回来。
    ///
    /// 不接这一步 ⇒ 每轮都从同一个旧账本起算，「调用次数 / 累计 token」两个上限在真实路径上
    /// 仍然永远不会触发（v3.88 修掉的那条第 1 项缺口在对话侧原样复发）。
    public func recordAgentChatQuota(_ ledger: AgentQuotaLedger) {
        recordAgentQuota(ledger)
    }

    /// 清零（面板上那一枚「重置用量」的落点）。
    ///
    /// 为什么要有：账本跨重启累计以后，上限一旦用满就是**永久**的 —— 没有清零入口时，
    /// 用户只能改上限或删文件，等于让「配额」变成一条死路。真删文件，不写一份 0。
    public func resetAgentQuotaUsage() {
        agentQuotaLedgerLoaded = true
        agentQuotaLedger = .empty
        agentQuotaLedgerDegraded = !agentQuotaLedgerStore.reset()
    }

    /// 面板读数：已用多少（次数 / token）+ 当前上限 + 账本是否降级。
    public func agentQuotaUsageReading() -> (ledger: AgentQuotaLedger, degraded: Bool) {
        loadAgentQuotaLedgerIfNeeded()
        return (agentQuotaLedger, agentQuotaLedgerDegraded)
    }

    /// 扫一遍插件目录：装上 / 没装上 / 目录不存在 三种情形都归口到这里。
    public func rescanAgentExtensions() {
        // 目录先建出来：用户要往里放东西，得先看得见这个位置（失败也不拦，扫出来就是空的）。
        try? FileManager.default.createDirectory(at: agentExtensionDirectory, withIntermediateDirectories: true)
        let loaded = AgentExtensionCatalog.load(directory: agentExtensionDirectory)
        agentExtensionDesk = loaded.desk
        agentExtensionProblems = loaded.problems
    }

    /// 卸载一个插件：**它自己声明拥有的路径真删**，要停的子进程交回去（谁家起的谁停）。
    ///
    /// 卸不存在的不假装成功（收据 `wasInstalled = false`，面板据此说「什么都没动」）。
    /// 卸载不动别家的授权面 —— 台账按 id 逐个摘，不重建整份。
    public func uninstallAgentExtension(pluginID: String) {
        var desk = agentExtensionDesk
        let receipt = desk.uninstall(pluginID: pluginID)
        agentExtensionDesk = desk
        agentExtensionLastUninstall = receipt
    }

    /// 读一次盘（幂等；面板打开、建循环前都会调）。
    public func loadAgentRuntimeConfigIfNeeded() {
        guard !agentRuntimeConfigLoaded else { return }
        agentRuntimeConfigLoaded = true
        let loaded = agentRuntimeConfigFile.load()
        agentRuntimeConfig = loaded.store
        agentRuntimeConfigState = loaded.state
    }

    /// 面板上按一次「保存策略」：差异 → 原子校验 → 落盘 → 换内存那份。
    ///
    /// 顺序是刻意的：**先校验通过再写盘**（写盘成功但校验失败等于把非法配置留在盘上）。
    public func saveAgentRuntimeConfig(draft: AgentRuntimeConfigDraft, reason: String) -> AgentRuntimeConfigSaveResult {
        loadAgentRuntimeConfigIfNeeded()
        let edits = draft.edits(against: agentRuntimeConfig.snapshot)
        guard !edits.isEmpty else { return .noChange }
        var next = agentRuntimeConfig
        do {
            let applied = try next.applyBatch(edits, reason: reason)
            try agentRuntimeConfigFile.save(next)
            agentRuntimeConfig = next
            return .saved(applied.map(\.summaryLine))
        } catch let error as AgentConfigError {
            return .rejected(agentConfigRejectionLine(for: error))
        } catch {
            return .rejected(failureText(error))
        }
    }

    /// 开跑前问一次：今天的额度还剩多少（配额为 0 或已用满 ⇒ 拦住）。
    public func agentDailyQuotaVerdict() -> AgentDailyUsageLedger.Verdict {
        loadAgentRuntimeConfigIfNeeded()
        return agentDailyUsageLedger.verdict(quota: agentRuntimeConfig.snapshot.dailyTokenQuota)
    }

    /// 一轮跑完记当日用量（记账是旁路：写不进去不影响这一轮的结果）。
    public func recordAgentDailyTokens(_ tokens: Int) {
        guard tokens > 0 else { return }
        _ = agentDailyUsageLedger.record(tokens: tokens)
    }

    /// 今日用量读数（面板那一行「今日已用 N / M」）。
    public func agentDailyTokenReading() -> (used: Int, quota: Int, degraded: Bool) {
        loadAgentRuntimeConfigIfNeeded()
        let reading = agentDailyUsageLedger.reading()
        return (reading.tokens, agentRuntimeConfig.snapshot.dailyTokenQuota, reading.degraded)
    }

    /// 读一次盘（幂等；面板打开与对话页首次出现时都会调）。
    public func loadAgentDisplayPreferencesIfNeeded() {
        guard !agentDisplayPreferencesLoaded else { return }
        agentDisplayPreferencesLoaded = true
        let loaded = agentDisplayPreferencesFile.load()
        agentDisplayPreferences = loaded.preferences
        agentDisplayPreferencesState = loaded.state
        // **旧默认迁移写回一次**（详设 §3.33）：盘上还是 v1 的 `2+2` 时，
        // `load()` 在内存里已经按 `off` 算好了。写回是为了「只迁一次」——
        // 不写回的话每次启动都重算一遍（结果仍对，但用户此后显式选 `2+2` 会被再覆盖一次，
        // 「保存成功」就变成谎话）。写不进盘也不改结论：这一屏照样按 `off` 显示。
        if loaded.needsRewrite {
            try? agentDisplayPreferencesFile.save(loaded.preferences)
        }
    }

    /// 改一项：**校验 → 落盘 → 换内存那份**。顺序是刻意的 ——
    /// 先写盘后校验会让非法值留在盘上，下次启动就带着一份坏配置起来。
    ///
    /// 显示开关**不要理由、不留改动史**（与运行策略的差别写在 `AgentDisplayPreferences` 的注释里）：
    /// 它只改变「看起来什么样」，把观感改动也塞进审计会把真审计淹掉。
    public func setAgentDisplay(key: AgentDisplayKey, value: String) -> AgentDisplaySaveResult {
        loadAgentDisplayPreferencesIfNeeded()
        var next = agentDisplayPreferences
        do {
            try next.apply(key: key.rawValue, value: value)
        } catch let error as AgentDisplayError {
            return .rejected(AgentDisplayRejectionText.line(for: error,
                                                            language: agentIMLanguage))
        } catch {
            return .rejected(failureText(error))
        }
        do {
            try agentDisplayPreferencesFile.save(next)
            agentDisplayPreferences = next
            agentDisplayPreferencesState = .loaded
            return .saved
        } catch {
            // 写不进去就**不换内存那份**：界面看到的必须与盘上一致，
            // 否则「重启后保持」这条会变成「这次看着生效了、下次没了」。
            return .rejected(failureText(error))
        }
    }

    /// 把九项一次恢复到契约默认（面板上「恢复默认」那一下）。
    public func resetAgentDisplayPreferences() -> AgentDisplaySaveResult {
        loadAgentDisplayPreferencesIfNeeded()
        do {
            try agentDisplayPreferencesFile.save(.contractDefaults)
            agentDisplayPreferences = .contractDefaults
            agentDisplayPreferencesState = .loaded
            return .saved
        } catch {
            return .rejected(failureText(error))
        }
    }
}

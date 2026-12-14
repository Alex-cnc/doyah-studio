import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers
import DoyahCore
import DoyahPlatform
import DoyahQueryCore

// 自然语言生成 SQL、模型调用留痕、测试连接与模型候选

extension AgentFeature {

    /// 走完整条「自然语言 → SQL」通道；产物是文本，**不会被自动执行**（FR-AI-02）。
    public func generateAgentSQL(
        instruction: String,
        schema: AgentSQLGenerator.SchemaSummary,
        currentStatement: String?,
        observation: AgentObservation? = nil
    ) async throws -> AgentSQLGenerator.Result {
        let started = Date()
        do {
            let result = try await AgentSQLGenerator.generate(
                request: AgentSQLGenerator.Request(
                    instruction: instruction,
                    schema: schema,
                    currentStatement: currentStatement,
                    observation: observation
                ),
                configuration: agentConfiguration,
                apiKey: agentAPIKey,
                // 只读模式 / 白名单来自配置（FR-AI-09），不再写死默认策略。
                policy: agentGuardPolicy,
                // 传**累计账本**（含跨重启读回的那一份），否则配额永远触发不了。
                ledger: agentQuotaLedgerForNextCall(),
                client: RetryingLLMClient(
                    base: OpenAICompatibleClient(
                    transport: EgressRecordingTransport(
                        origin: "智能体 · 用自然语言生成 SQL",
                        wrapped: URLSessionTransport()
                    )
                    )
                )
            )
            await recordAgentModelCall(summary: instruction, outcome: .generated, since: started)
            // 记账：下一次调用的配额判定要用它（NFR-ALL-GATE-AI-004）—— 内存与盘上一起更新。
            recordAgentQuota(result.quotaLedger)
            return result
        } catch {
            // 失败的调用同样留痕：审计要能回答「哪次调用失败了、花了多久」（NFR-AI-03）。
            await recordAgentModelCall(
                summary: instruction,
                outcome: .failed,
                since: started,
                detail: failureText(error)
            )
            throw error
        }
    }

    /// 模型调用留痕（NFR-AI-03：模型 / 请求摘要 / 耗时 / 结果状态）。
    ///
    /// 用的是与动作提交同一份审计日志与同一个上下文（连接 / 库 / 模型，**不含口令**），
    /// 所以导出、筛选、清空、脱敏全都自动生效，不需要为「模型调用」另开一条存储。
    public func recordAgentModelCall(
        summary: String,
        outcome: AgentActionRecord.Outcome,
        since start: Date,
        detail: String? = nil
    ) async {
        let record = AgentActionRecord.makeModelCall(
            requestSummary: summary,
            model: nil,                      // 上下文里已经带了模型名
            context: agentActionContext,
            durationMilliseconds: Int(Date().timeIntervalSince(start) * 1000),
            outcome: outcome,
            detail: detail
        )
        await appendAgentAudit(record)
    }

    /// 真发一次**最小的**模型往返 —— **测的是传进来的这一档**（端点 / 模型 / 超时 / 这一档的 Key）。
    ///
    /// 四档结局（成功 / 401 凭据 / 超时 / 非 JSON 或其它码）由 Core 的 `AgentConnectionProbe` 认，
    /// 界面直接把结论那句话摆出来。App 侧只补三件 Core 不知道的事：
    /// ① **总开关关着 ⇒ 一个字节都不发**（`AC-ALL-GATE-AI-001`），如实说「没试」而不是「连不上」；
    /// ② **配额闸**（`NFR-ALL-GATE-AI-004`）：这一次也是真调用，超限如实拒（说清是配额，不是网络）；
    /// ③ 密钥取**这一档自己的条目**（`apiKeyOverride` 优先 = 面板里刚填、还没保存的那把）。
    /// - Parameter apiKeyOverride: 面板里刚输入、还没保存的 Key。空串视同没填。
    public func testAgentProfileConnection(_ draft: AgentProfile,
                                    apiKeyOverride: String? = nil) async -> AgentConnectionOutcome {
        guard agentConfiguration.isEnabled else {
            return .notAttempted(reason: AgentEgressSeal.shared.refusal.localizedDescription)
        }
        let quotaLedgerBeforeTest = agentQuotaLedgerForNextCall()
        let quotaDecision = agentConfiguration.quota.decision(
            ledger: quotaLedgerBeforeTest,
            requestedOutputTokens: agentConfiguration.quota.maxOutputTokensPerRequest
        )
        guard quotaDecision.isAllowed else {
            return .notAttempted(reason: quotaDecision.message)
        }
        let typed = apiKeyOverride?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let key = typed.isEmpty ? storedAgentKey(for: draft) : typed
        // 传输层与聊天循环**同一层装饰器**（`EgressRecordingStreamingTransport`）：测试连接也是
        // 真发一次往返，外发日志里必须有一条（「只是测一下」不是不留痕的理由）。
        let outcome = await AgentConnectionProbe.run(
            profile: draft,
            apiKey: key,
            transport: EgressRecordingStreamingTransport(origin: "智能体 · 测试连接",
                                                         wrapped: URLSessionStreamingTransport())
        )
        if outcome.isSuccess {
            // 记账（判据 ①）：测试连接也是一次调用 —— 次数 +1（token 端点若不报就不涨）。
            recordAgentQuota(agentConfiguration.quota.record(ledger: quotaLedgerBeforeTest, usedTokens: 0))
        }
        return outcome
    }

    /// 拉这一档端点的模型候选（`FR-AI-32` 第 ⑤ 条）。**拉不到不是错误** ——
    /// 返回 `unavailable(原因)`，界面把它当一行说明，退回手填。
    public func agentModelCandidates(for draft: AgentProfile,
                              apiKeyOverride: String? = nil) async -> AgentModelListOutcome {
        let typed = apiKeyOverride?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let key = typed.isEmpty ? storedAgentKey(for: draft) : typed
        return await AgentModelListProbe.run(
            profile: draft,
            apiKey: key,
            transport: EgressRecordingTransport(origin: "智能体 · 模型清单", wrapped: URLSessionTransport())
        )
    }
}

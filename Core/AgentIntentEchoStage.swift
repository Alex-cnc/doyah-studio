import Foundation

extension AgentLoop {

    /// 意图回显阶段的结论（`FR-AGT-PLAN-CLAR-001` ④~⑥ · 2026-12-27 主人令 F2）。
    ///
    /// 三档分工清楚：`nil`（不适用，照旧跑）、`promptOverride`（用户确认了 ⇒ 把原话改写成确认回执，
    /// 主循环接着跑）、`echoText`（只回显、不跑主循环 —— 等用户那一句「对 / 不对」）。
    struct IntentEchoStageResult: Equatable, Sendable {
        var promptOverride: String? = nil
        var echoText: String? = nil
    }

    /// 开跑前的**意图回显**一步（`FR-AGT-PLAN-CLAR-001` 判据 ④~⑥）。
    ///
    /// 三条硬口径：
    /// 1. **揣摩只走模型**（判据 ⑤）：`AgentIntentGuess.parse` 只认模型一次调用的输出；
    ///    模型给的不是合口径的 JSON ⇒ 返回 `nil`（如实降级照旧问模型），**不编回显**。
    /// 2. **纯知识问句 / 明确指令不套回显**（判据 ⑥）：`AgentIntentEcho.route(for:)` 说 `.direct` ⇒ 一次调用都不发。
    /// 3. **用户一否即改方向**（判据 ④）：上一份等确认的清掉、不沿用；对「对」就改写成本轮原话的确认回执。
    static func intentEchoStage(context: AgentLoopContext,
                                client: LLMStreamingClient,
                                audit: (any AgentAuditSink)? = nil) async -> IntentEchoStageResult? {
        guard context.intentEcho else { return nil }
        let store = context.intentEchoStore ?? AgentIntentEchoPendingStore()
        let language = context.replyLanguage ?? AppLanguage.systemDefault
        let prompt = context.userPrompt

        // ① 上一轮留了一份等确认的 ⇒ 先看用户这一句是什么意思。
        if let pending = store.load(sessionID: context.sessionID, workspace: context.workspace) {
            store.clear(sessionID: context.sessionID)
            if AgentIntentEcho.classifyReply(prompt) == .confirmed {
                return IntentEchoStageResult(promptOverride: AgentIntentEcho.confirmationPrompt(
                    original: pending.originalPrompt, guess: pending.guess))
            }
            // 否了 / 说的是别的话 ⇒ 旧的那一份不沿用，按这一句重新分流（掉到下面去）。
        }

        guard AgentIntentEcho.route(for: prompt) == .echo else { return nil }

        // ② 一次「揣摩」模型调用（不带工具：这一步只出结构化意图，不执行任何动作）。
        // **这一次也是模型调用 ⇒ 同样留痕**（`FR-AGT-GUARD-SOUL-002`；2026-12-31 真机：
        // 揣摩直接 `client.stream`，绕开了主循环那四处 `audit?.record` ⇒ 审计账上第 1 轮一条都没有）。
        var request = context.baseRequest
        request.systemPrompt = AgentIntentGuessPrompt.system()
        request.userPrompt = AgentIntentGuessPrompt.user(text: prompt)
        request.tools = nil
        request.toolChoice = nil
        var raw = ""
        var usage: LLMUsage?
        let callStarted = Date()
        let endpointURL = OpenAICompatibleClient.chatCompletionsURL(from: request.endpoint).absoluteString
        do {
            let stream = try await client.stream(request)
            for try await event in stream {
                switch event {
                case .textDelta(let piece): raw += piece
                case .usage(let reported, _): usage = reported
                default: break
                }
            }
        } catch {
            await audit?.record(AgentActionRecord.makeModelCall(
                requestSummary: request.userPrompt,
                model: request.model,
                durationMilliseconds: Int(Date().timeIntervalSince(callStarted) * 1000),
                outcome: .failed,
                detail: "intentGuess · \(error.localizedDescription)",
                endpoint: endpointURL,
                sessionID: context.sessionID,
                hopIndex: 0,
                chainID: context.chainID))
            // 揣摩没跑成 ⇒ 不拦这一轮：照旧把原话交给主循环（如实降级，不编回显）。
            return nil
        }
        await audit?.record(AgentActionRecord.makeModelCall(
            requestSummary: request.userPrompt,
            model: request.model,
            durationMilliseconds: Int(Date().timeIntervalSince(callStarted) * 1000),
            outcome: .generated,
            detail: "intentGuess",
            endpoint: endpointURL,
            usage: usage,
            sessionID: context.sessionID,
            hopIndex: 0,
            chainID: context.chainID))
        guard case .success(let guess) = AgentIntentGuess.parse(raw: raw) else { return nil }

        // ③ 回显 + 记下这份等确认的（下一句由它判「对 / 不对」）。
        let text = AgentIntentEcho.render(guess, language: language)
        try? store.save(AgentIntentEcho.Pending(sessionID: context.sessionID,
                                                workspace: context.workspace,
                                                originalPrompt: prompt,
                                                guess: guess))
        return IntentEchoStageResult(echoText: text)
    }
}

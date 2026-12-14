import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers
import DoyahCore
import DoyahPlatform
import DoyahQueryCore

// IM 入站之后：跑一轮 / 审批推手机 / 补发 / 外发与自检读数

extension AgentFeature {

    /// 跑一轮：**同一时刻只跑一条**（同时进来两条时第二条如实回「上一轮还在跑」，
    /// 不排队、也不并行 —— 两条并行会互相盖上下文）。
    public func runAgentIMTask(_ task: AgentIMTask,
                                progress: AgentIMProgressReporter?) async -> AgentIMTaskRunResult {
        guard let runner = agentIMTaskRunner else {
            startupLog("IM 跑一轮：没有注入 runner（noRunner）")
            return .unavailable(code: "noRunner")
        }
        guard !agentIMRunInFlight else { return .unavailable(code: "busy") }
        agentIMRunInFlight = true
        startupLog("IM 跑一轮开始 chat=\(task.chatID) 会话=\(task.sessionID)")
        defer { agentIMRunInFlight = false }
        // **硬兜底**：真正的等待上限在 `AgentChatModel.runFromIM`（它知道「还在跑」和「真失败」
        // 的区别）。这里只防「宿主自己的闭包挂死」这一种，超时也**如实说还在跑**，
        // 不再把它说成「没有结论」。
        let result = await withTaskGroup(of: AgentIMTaskRunResult?.self) { group in
            group.addTask { await runner(task, progress) }
            group.addTask {
                try? await Task.sleep(nanoseconds: 180 * 1_000_000_000)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        if let result {
            startupLog("IM 跑一轮结束 result=\(String(describing: result))", important: true)
            return result
        }
        startupLog("IM 跑一轮超过 180 秒仍未返回（按「还在跑」回话）chat=\(task.chatID)", important: true)
        return .timedOut(seconds: 180, stillRunning: true)
    }

    /// 审批请求送到手机（`AgentChatModel.imApprovalRelay` 的落点）。
    ///
    /// 只发「哪条命令 + 一次性码 + 两颗按钮」：点按钮与回「批准 <码>」走同一张票，权限一步没放宽。
    public func pushAgentIMApprovalRequest(_ notice: AgentIMApprovalNotice) {
        let language = agentIMLanguage
        let text = LocalizedStrings.format(.agentIMApprovalRequest, language: language,
                                           notice.tool, notice.code, notice.code)
        // **同一张单只推一次**：一轮里同一个指纹被反复要确认（工具重试）时，手机不该收到一串一样的卡。
        guard imFloodGate.shouldPushApproval(code: notice.code) else {
            let age = Int(imFloodGate.ageOfPushedApproval(code: notice.code) ?? 0)
            startupLog("IM 审批请求：码=\(notice.code) 已经在 \(age) 秒前推过，不再推")
            return
        }
        let keyboard = AgentIMQQKeyboard.approval(code: notice.code, language: language)
        startupLog("IM 审批请求 → 手机：码=\(notice.code) 工具=\(notice.tool)", important: true)
        deliverAgentIMLateText(text, keyboardJSON: keyboard)
    }

    /// 逾期补发一条：那一轮收尾时把结论送回同一条聊天。
    ///
    /// 与 `deliverAgentIMResult` 同一出口（官方 REST / 自建中继都在里面分岔），
    /// 推不出去则**留在队列里**（`flushAgentIMOutboundQueue` 重连补发）并留一行日志。
    public func deliverAgentIMLateText(_ text: String, keyboardJSON: String? = nil) {
        guard let message = agentIMLastInbound else {
            // **桌面发起的一轮**没有入站消息（例如审批请求）：退到最后一条聊天的落盘记录。
            guard let chat = agentIMLastChatStore.load() else {
                startupLog("IM 补发：既没有入站消息、也没有落盘的聊天（跳过）")
                return
            }
            startupLog("IM 补发：走落盘的最后一条聊天 \(chat.openID.prefix(8))")
            enqueueAgentIMText(text, keyboardJSON: keyboardJSON,
                               target: chat.target, chatID: chat.openID, replyTo: nil)
            return
        }
        // 正文里的 `MEDIA:/路径`（需求 ⑫）：先发媒体、再把标签摘掉发文字 —— 标签本身不许出现在手机上。
        let extracted = AgentIMMediaTag.extract(from: text)
        if !extracted.paths.isEmpty {
            let paths = extracted.paths
            // **桌面发起的一轮也要发得出去**：2026-11-16 真机，「把图发我」是在桌面问的，
            // `agentIMLastInbound` 为空 ⇒ 媒体分支整段被跳过，手机那头什么也没收到。
            // 目标回退到落盘的最后一条聊天（与文字同一出口）。
            let resolved: (target: AgentIMOutboundTarget, replyTo: String?)?
            if let message = agentIMLastInbound {
                resolved = (AgentIMOutboundTarget(kind: message.chatKind, openID: message.chatID),
                            message.platformMessageID)
            } else if let chat = agentIMLastChatStore.load() {
                startupLog("IM 媒体：走落盘的最后一条聊天 \(chat.openID.prefix(8))")
                resolved = (AgentIMOutboundTarget(kind: chat.kind, openID: chat.openID), nil)
            } else {
                startupLog("IM 媒体：既没有入站消息、也没有落盘的聊天（跳过）")
                resolved = nil
            }
            if let resolved {
                Task { @MainActor [weak self] in
                    await self?.sendAgentIMMedia(paths: paths, target: resolved.target, replyTo: resolved.replyTo)
                }
            }
        }
        let text = extracted.text
        guard !text.isEmpty else {
            startupLog("IM 补发：正文只有媒体标签，文字部分跳过（媒体已单独发）")
            return
        }
        enqueueAgentIMText(text, keyboardJSON: keyboardJSON,
                           target: AgentIMOutboundTarget(kind: message.chatKind, openID: message.chatID),
                           chatID: message.chatID, replyTo: message.platformMessageID)
    }

    /// 入队 + 立刻推一次；推不出去就留在队列里（重连补发），不冒充「已送达」。
    public func enqueueAgentIMText(_ text: String, keyboardJSON: String?,
                                    target: AgentIMOutboundTarget, chatID: String,
                                    replyTo: String?) {
        let entry: AgentIMResultQueue.Entry
        do {
            entry = try agentIMResultQueue.enqueue(chatID: chatID, text: text, target: target,
                                                   replyToMessageID: replyTo,
                                                   keyboardJSON: keyboardJSON)
        } catch {
            startupLog("IM 补发入队失败：\(error)")
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let delivered = await self.deliverAgentIMResult(entry)
            if delivered {
                try? self.agentIMResultQueue.ack(id: entry.id)
                startupLog("IM 补发已推出 id=\(entry.id) 字数=\(text.count)")
            } else {
                startupLog("IM 补发没推出去 id=\(entry.id)（留在队列里，重连补发）")
            }
        }
    }

    /// 记一条 **IM 轮次失败**：`startup.log` 一行 + `agent-audit.jsonl` 一条。
    ///
    /// 由头（2026-11-04 真机）：手机那头收到「跑到一半失败」，而桌面日志里**一行都没有**
    /// —— `StartupLog` 只留 200 行，被「工作区监听」刷掉；技术串又只进了那一行。
    /// 所以这里同时落两处：日志给人 grep，审计给面板与导出。
    public func recordAgentIMTurnFailure(detail: String, diagnostics: String) async {
        let line = "IM 轮次失败：\(detail)\(diagnostics.isEmpty ? "" : " · \(diagnostics)")"
        startupLog(line, important: true)
        let chat = agentIMLastInbound
        let record = AgentActionRecord.makeDecision(
            kind: "imTurnFailed",
            subject: String((chat?.chatID ?? "-").prefix(8)),
            digest: chat?.platformMessageID ?? "-",
            outcome: .failed,
            detail: line,
            sessionID: chat?.platformMessageID)
        await appendAgentAudit(record)
    }

    /// 推一条已入队的结果。
    ///
    /// 两条路**在这里分岔**（分岔口只有一个）：
    /// - 官方（没配自建中继）：走 REST `POST /v2/{users|groups}/{openid}/messages`，
    ///   带 `msg_id` + `msg_seq` 的被动回复（`FR-AGT-LINK-CHAN-003` 第四十三批）；
    /// - 自建中继：第四十一批那条路原样保留 —— 结果正文现拼成本侧帧再往 WebSocket 上写。
    ///
    /// 推不出去就返回 `false`（条目留在队列里：官方那次由 `flushAgentIMOutboundQueue` 补发，
    /// 中继那次由传输层 `replayPending` 补发）。
    /// 发一批本机媒体（`MEDIA:` 标签里的那些）。逐条发、逐条记结果；**一条失败不挡后面**。
    public func sendAgentIMMedia(paths: [String], target: AgentIMOutboundTarget,
                                  replyTo: String?) async {
        guard let environment = agentIMSettings.environment else { return }
        let sender = AgentIMQQMediaSender(
            client: AgentIMQQClients.media(),
            environment: environment,
            sequences: AgentIMReplySeqLedger(directory: AgentIMResultQueue.defaultDirectory),
            token: { [weak self] in
                guard let self else { throw AgentIMQQProvisionProblem.tokenMissing }
                return try await self.fetchAgentIMQQToken()
            })
        for (index, path) in paths.enumerated() {
            let outcome = await sender.send(path: path, target: target,
                                            entryID: "media-\(UUID().uuidString)-\(index)",
                                            replyTo: replyTo)
            startupLog("IM 媒体 \(path) → \(outcome.code)", important: true)
            if let failure = AgentIMDeliveryFailure.classify(outcome) {
                agentIMStatusBoard.recordFailure(stage: .send, code: failure.machineCode)
            }
        }
    }

    public func deliverAgentIMResult(_ entry: AgentIMResultQueue.Entry) async -> Bool {
        // 自测模式下不联网：把「本该发出去的那条」写进 `local-results.jsonl`，
        // 于是终端里能直接看到手机那头会收到什么（含心跳、拍板提示、结论）。
        if isAgentIMLocalTestMode {
            // 落点与转义都归 Core 那一处（宿主里再写一次文件会被源树判据判成第二套通道）。
            AgentIMLocalResultFile.append(text: entry.text, to: imLocalResultFileURL)
            agentIMOutboundLine = "自测投递（未联网）"
            startupLog("IM 自测投递：\(entry.text.prefix(40))…", important: true)
            return true
        }
        if !agentIMUsesRelay {
            guard let sender = makeAgentIMOutboundSender() else {
                agentIMOutboundLine = AgentIMSendText.line(for: .notReady(code: "environmentMissing"),
                                                            language: agentIMLanguage)
                agentIMStatusBoard.recordFailure(stage: .send, code: "environmentMissing")
                return false
            }
            let outcome = await sender.send(entry: entry)
            agentIMOutboundLine = AgentIMSendText.line(for: outcome, language: agentIMLanguage)
            if outcome.isDelivered {
                agentIMStatusBoard.recordOutbound()
            } else {
                agentIMStatusBoard.recordFailure(stage: .send, code: outcome.code)
            }
            // 投递失败的原因必须留痕（不然只会看到「没回应」）。
            startupLog("IM 投递 outcome=\(String(describing: outcome)) openid=\(entry.target?.openID.prefix(8) ?? "-")…")
            return outcome.isDelivered
        }
        guard let transport = agentIMTransport else {
            agentIMStatusBoard.recordFailure(stage: .connect, code: "notConnected")
            return false
        }
        do {
            try await transport.send(AgentIMOutboundFrame.reply(chatID: entry.chatID, text: entry.text))
            agentIMStatusBoard.recordOutbound()
            return true
        } catch {
            agentIMStatusBoard.recordFailure(stage: .send, code: "sendFailed")
            return false
        }
    }

    /// 一条能用的外发器（环境没选 / 没配齐就 `nil` —— 不许拿一个假环境去发）。
    public func makeAgentIMOutboundSender() -> AgentIMOutboundSender? {
        guard let environment = agentIMSettings.environment else { return nil }
        let client = agentIMOutboundClient
        return AgentIMOutboundSender(client: client,
                                     environment: environment,
                                     sequences: agentIMReplySeqLedger,
                                     token: { [weak self] in
                                         guard let self else {
                                             throw AgentIMQQProvisionProblem.environmentMissing
                                         }
                                         return try await self.fetchAgentIMQQToken()
                                     })
    }

    /// 连上之后把**官方那条路**的未投递结论补发一遍。
    ///
    /// 为什么必须要它：官方结论走 REST，而传输层补发只往 WebSocket 上写帧 ⇒
    /// 断线期间攒下的官方结论没有人补发（队列里躺着，永远不会出去）。
    public func flushAgentIMOutboundQueue() async {
        guard !agentIMUsesRelay, let sender = makeAgentIMOutboundSender() else { return }
        let drain = AgentIMOutboundDrain(queue: agentIMResultQueue,
                                        send: { entry in await sender.send(entry: entry) })
        let report = await drain.run()
        guard report.delivered > 0 || report.failed > 0 else { return }
        if report.delivered > 0 { agentIMStatusBoard.recordOutbound() }
        if let failure = report.lastFailure {
            agentIMStatusBoard.recordFailure(stage: .send, code: failure.code)
        }
        let last = report.lastFailure ?? .delivered(messageID: nil)
        agentIMOutboundLine = AgentIMSendText.line(for: last, language: agentIMLanguage)
    }

    /// 结局落成面板读数（`ignored` / `duplicate` 不记「跑过一轮」，但重复要单独计数）。
    public func recordAgentIMInbound(_ outcome: AgentIMInboundOutcome, message: AgentIMInboundMessage) {
        switch outcome {
        case .ignored:
            return
        case .duplicate:
            // 去重丢弃在 runner 的 `onDuplicate` 里已记过一次；这里不再重复记。
            return
        case .dropped(let reason):
            agentIMLastInboundDrop = reason
        case .replied(let delivered):
            agentIMLastInboundDrop = nil
            agentIMInboundHandled += 1
            agentIMStatusBoard.recordInbound()
            if delivered { agentIMInboundReplied += 1 }
            appendAgentIMInboundText(message.text)
        case .failed(let reason, let delivered):
            agentIMLastInboundDrop = nil
            agentIMInboundHandled += 1
            agentIMStatusBoard.recordInbound()
            agentIMStatusBoard.recordFailure(stage: .run, code: "taskFailed")
            if delivered { agentIMInboundReplied += 1 }
            appendAgentIMInboundText(message.text)
            print("[Doyah] IM 入站任务失败：\(reason)")
        }
    }

    /// 五环自检（`FR-AGT-LINK-CHAN-003` ⑨）：一键跑通，逐环读数，哪一环红了指到哪一环。
    ///
    /// 前一环没过，后面几环**一条都不跑**（记「没跑到」，不记红）—— 否则 Secret 空着
    /// 会同时点亮四条并不存在的问题。
    public func runAgentIMFiveRingSelfCheck() async -> AgentIMSelfCheckReport {
        let language = agentIMLanguage
        let directory = AgentIMCredentialStore.defaultDirectory()
        let file = directory.appendingPathComponent(AgentIMChannelCredentialKind.qq.configFileName)
        let facts = AgentIMSelfCheckFacts(
            appID: agentIMAppID,
            hasSecret: hasAgentIMSecret,
            environment: agentIMSettings.environment,
            receiveTasks: agentIMSettings.receiveTasks,
            configFileExists: FileManager.default.fileExists(atPath: file.path))

        let session = AgentIMSelfCheckLiveSession(
            provision: { [weak self] in
                guard let self else { throw AgentIMQQProvisionProblem.environmentMissing }
                return try await self.provisionAgentIM()
            },
            makeSocket: AgentIMSocketFactories.webSocket(),
            language: language)

        let probes = AgentIMSelfCheckProbes(
            facts: facts,
            token: { [weak self] in
                guard let self else {
                    return .fail("noRunner", LocalizedStrings.text(.agentIMSelfCheckNotRun,
                                                                   language: language))
                }
                do {
                    let token = try await self.fetchAgentIMQQToken()
                    let secondsLeft = Int64(max(0, token.expiresAt.timeIntervalSinceNow.rounded()))
                    return .pass(LocalizedStrings.format(.agentIMSelfCheckTokenDetail,
                                                         language: language,
                                                         token.redactedPreview, secondsLeft))
                } catch let problem as AgentIMQQProvisionProblem {
                    return .fail(problem.code,
                                 AgentIMQQProvisionText.line(for: problem, language: language))
                } catch {
                    return .fail("tokenUnavailable",
                                 LocalizedStrings.text(.agentIMQQNetworkFailed, language: language))
                }
            },
            handshake: { await session.handshake() },
            receive: { await session.receive() },
            send: { await session.send() })

        let report = await AgentIMSelfCheckRunner.run(probes, language: language)
        await session.close()
        agentIMSelfCheckReport = report
        if let red = report.readouts.first(where: { $0.verdict.isFailed }) {
            startupLog("IM 自检红在第 \(report.readouts.firstIndex { $0.ring == red.ring }.map { $0 + 1 } ?? 0) 环：\(red.line)",
                             important: true)
        } else {
            startupLog("IM 自检五环全绿")
        }
        return report
    }

    public func appendAgentIMInboundText(_ text: String) {
        agentIMInboundTexts.append(text)
        if agentIMInboundTexts.count > 20 { agentIMInboundTexts.removeFirst(agentIMInboundTexts.count - 20) }
    }
}

import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers
import DoyahCore
import DoyahPlatform
import DoyahQueryCore

// IM 入站：一帧进来之后的分派、补发、外发与登记

extension AgentFeature {

    /// 入站一帧：**先过策略**（开关关掉 / 离线 / 没配齐 一条都不收），再**真跑一轮**，
    /// 结论经结果队列推回原 chat（`FR-AGT-LINK-CHAN-003` 后半）。
    ///
    /// 顺序不在界面这一层定 —— `AgentIMInboundRunner.handle` 是唯一一条链
    /// （策略 → 去重 → 建任务 → ack → 跑（边跑边报进度）→ 入队 → 推 → 推成才 ack）；
    /// 这里只把两个闭包给它：一个跑（接进界面的对话模型，审批照旧）、一个推（传输层 send）。
    /// **命令层的三条回话**（需求 ⑭）。全部走 `deliverAgentIMLateText`：命令不建任务、不起一轮。
    public func handleAgentIMCommand(_ command: AgentIMCommand, replyLanguage language: AppLanguage) {
        // 语言三档读数：存储 / 解析 / 生效。出过「界面中文、IM 回英文」这种偏差，留一条能自证的账。
        startupLog("IM 命令语言：存储="
            + (UserDefaults.standard.string(forKey: LanguagePreference.storageKey) ?? "nil")
            + " 生效=" + agentIMLanguage.rawValue
            + " 本次=" + language.rawValue)
        switch command {
        case .stop:
            let stopped = agentIMCommandStopHandler?() ?? false
            let text = LocalizedStrings.text(stopped ? .agentIMCommandStopped : .agentIMCommandNotRunning,
                                             language: language)
            startupLog("IM 命令 /stop → 掐掉=\(stopped) 语言=\(language.rawValue)", important: true)
            deliverAgentIMLateText(text)
        case .status:
            let isRunning = agentIMCommandStatusProvider?() ?? false
            let running = LocalizedStrings.text(isRunning ? .agentIMStatusRunning : .agentIMStatusIdle,
                                                language: language)
            let text = LocalizedStrings.format(.agentIMCommandStatus, language: language, running)
            deliverAgentIMLateText(text)
        case .unknown(let name):
            let text = LocalizedStrings.format(.agentIMCommandUnknown, language: language, "/" + name)
            deliverAgentIMLateText(text)
        }
    }

    /// 按钮 ACK（`PUT /interactions/{id}`）：不 ACK，用户那边看到的是错误标记。
    public func ackAgentIMInteraction(_ interaction: AgentIMInteraction) async {
        guard let environment = agentIMSettings.environment else { return }
        let acker = AgentIMQQInteractionAcker(client: AgentIMQQClients.interaction(),
                                              environment: environment,
                                              token: { [weak self] in
                                                  guard let self else { throw AgentIMQQProvisionProblem.tokenMissing }
                                                  return try await self.fetchAgentIMQQToken()
                                              })
        let outcome = await acker.ack(interaction)
        startupLog("IM 按钮 ACK \(outcome.code)")
    }

    /// 把附件取到本机会话目录（0600）；取不到也返回（带 `note`，回执会如实说）。
    public func storeAgentIMAttachments(_ attachments: [AgentIMInboundAttachment]) async -> [AgentIMInboundAttachment] {
        let downloader = agentIMAttachmentDownloader ?? { _ in throw URLError(.unsupportedURL) }
        let store = AgentIMInboundAttachmentStore(
            directory: AgentIMResultQueue.defaultDirectory.appendingPathComponent("attachments"),
            download: downloader)
        return await store.store(attachments)
    }

    public func acceptAgentIMInbound(_ frame: AgentIMInboundFrame) {
        // 按钮点击（内联按钮）：先 ACK（不 ACK 用户看到错误标记），再把按钮变成**同一句决定**。
        if case .interaction(let interaction) = frame {
            // **ACK 永远先发**（重复事件也发：平台要的就是那个 200，缺一次它就继续重试）。
            Task { [weak self] in await self?.ackAgentIMInteraction(interaction) }
            let id = interaction.interactionID
            guard imFloodGate.shouldReplyToInteraction(id: id) else {
                startupLog("IM 按钮点击重复（同一次点击的平台重试），只 ACK 不回话：\(id)")
                return
            }
            startupLog("IM 按钮点击 id=\(id) data=\(interaction.buttonData)", important: true)
            guard let decision = AgentIMQQButtonData.decision(from: interaction.buttonData) else {
                startupLog("IM 按钮数据认不出（不当放行）：\(interaction.buttonData)")
                return
            }
            if let resolve = agentIMApprovalResolver {
                let reply = resolve(decision)
                startupLog("IM 按钮拍板回话：\(reply)")
                deliverAgentIMLateText(reply)
            }
            return
        }
        guard case .message(let message) = frame else { return }
        // **学用户说话的语言**（回话跟它走，不随界面语言）：纯数字/表情学不出，不覆盖已学到的。
        if agentIMUserLanguage.learn(from: message.text) {
            agentIMUserLanguage.save(to: Self.agentIMUserLanguageURL)
            startupLog("IM 回话语言：学到 \(agentIMUserLanguage.language?.rawValue ?? "-")")
        }
        // 逾期补发要知道「回哪条聊天 / 回哪一条消息」—— 那一轮收尾时入站帧早就没在手上了。
        agentIMLastInbound = message
        agentIMLastChatStore.remember(kind: message.chatKind, openID: message.chatID)
        // 留痕（2026-10-30 主人「配置了但不能对话」）：整条链每一步都写一行，
        // 出问题能直接指着日志说卡在哪一步，不靠猜。
        startupLog("IM 收到消息 id=\(message.platformMessageID) chat=\(message.chatID) 字数=\(message.text.count)", important: true)
        // **最小命令层**（需求 ⑭）与审批指令同层：都不建任务。
        // `/stop` 只掐当前这一跑，**不清待批单、不改权限**；不认识的斜杠句如实说，不当派活。
        if let command = AgentIMCommand.parse(message.text) {
            handleAgentIMCommand(command, replyLanguage: AgentIMCommand.replyLanguage(for: message.text,
                                                                                   fallback: agentIMLanguage))
            return
        }
        // **「批准 <码>」不走跑一轮那条路**（主人 2026-11-11：「我只能在 QQ 指挥，不在电脑前」）：
        // 它是给**正在等的那一张单**拍板，不是新任务 —— 当任务跑会白烧一跳，还会把上下文搅乱。
        // 只认带码的句子（`AgentIMApprovalCommand` 是纯函数，解析不读状态）。
        if let decision = AgentIMApprovalCommand.parse(message.text) {
            startupLog("IM 审批指令 approve=\(decision.approve) code=\(decision.code)", important: true)
            guard let resolve = agentIMApprovalResolver else {
                startupLog("IM 审批指令：宿主没接解析口（跳过）")
                return
            }
            let reply = resolve(decision)
            startupLog("IM 审批回话：\(reply)")
            deliverAgentIMLateText(reply)
            return
        }
        // **附件先取到本机**（需求 ⑫）：取到就回执一行、把路径拼进提示词；取不到也如实说。
        var frame = frame
        if !message.attachments.isEmpty {
            frame = .message(message)
            Task { @MainActor [weak self] in
                guard let self else { return }
                let stored = await self.storeAgentIMAttachments(message.attachments)
                let receipt = AgentIMAttachmentReceipt.line(for: stored, language: self.agentIMLanguage)
                if let receipt { self.deliverAgentIMLateText(receipt) }
                var updated = message
                // 取过了就不再带附件（否则会自己调自己，无限递归）。
                updated.attachments = []
                let paths = stored.compactMap(\.localPath)
                if !paths.isEmpty {
                    updated.text = message.text + "\n\n（附件已存到本机：" + paths.joined(separator: "、") + "）"
                }
                self.acceptAgentIMInbound(.message(updated))
            }
            return
        }
        let runner = makeAgentIMInboundRunner()
        Task { @MainActor [weak self] in
            guard let self else { return }
            let outcome = await runner.handle(frame,
                                              receiveTasks: self.agentIMSettings.receiveTasks,
                                              readiness: self.agentIMReadiness,
                                              connection: self.agentIMConnectionState,
                                              language: self.agentIMLanguage)
            startupLog("IM 一轮结束 outcome=\(String(describing: outcome))", important: true)
            self.recordAgentIMInbound(outcome, message: message)
        }
    }

    /// 组装一条链（会话映射 / 结果队列 / 去重台账都落盘，重启接着用）。
    public func makeAgentIMInboundRunner() -> AgentIMInboundRunner {
        AgentIMInboundRunner(sessionMap: AgentIMSessionMap(directory: AgentIMResultQueue.defaultDirectory),
                             resultQueue: agentIMResultQueue,
                             ledger: agentIMInboundLedger,
                             onDuplicate: { [weak self] _ in
                                 // 去重丢弃要计数（状态页读数之一）；不记下来，人就只能看到
                                 // 「怎么没反应」，而真实情况是「这条已经跑过了」。
                                 Task { @MainActor in self?.agentIMStatusBoard.recordDuplicate() }
                             },
                             run: { [weak self] task, progress in
                                 guard let self else { return .unavailable(code: "noRunner") }
                                 return await self.runAgentIMTask(task, progress: progress)
                             },
                             deliver: { [weak self] entry in
                                 guard let self else { return false }
                                 return await self.deliverAgentIMResult(entry)
                             })
    }
}


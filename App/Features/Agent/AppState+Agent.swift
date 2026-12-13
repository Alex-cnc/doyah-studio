import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers
import DoyahCore
import DoyahPlatform

// MARK: - Agent

/// Agent 族（131 个函数）：会话生命周期 / 工具审批与审计 / 四家端点配置 / IM 通道 / MCP / 运行时与记忆。
/// 会话模型本身在 `App/AgentChatModel.swift`；这里装的是宿主那一层「谁开谁关、谁记状态」。
extension AppState {

    /// 当前该用哪门语言回话：学到的优先，没学到退界面语言。
    func agentIMReplyLanguage() -> AppLanguage {
        agentIMUserLanguage.resolved(fallback: agentIMLanguage)
    }

    /// 保存 Tavily key：只进文件、只回一句「已配置 / 长度 / 尾 4 位」。
    func saveAgentWebSearchKey(_ key: String) -> String {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            try? webSecretStore.deleteWebSearchKey()
            return "已清除 Tavily key"
        }
        do {
            try webSecretStore.setWebSearchKey(trimmed)
            let tail = String(trimmed.suffix(4))
            return "已保存（长度 \(trimmed.count)，尾 4 位 \(tail)）"
        } catch {
            return "保存失败：\(error.localizedDescription)"
        }
    }

    /// 读取智能体配置与 Key 状态（进入面板 / 启动时调用）。
    ///
    /// 配置读失败不弹错误框：退回安全默认即可（关掉开关不会外发任何东西），
    /// 把原因留在状态栏，避免一个坏文件把整个界面卡在错误弹窗里。
    func loadAgentConfiguration() async {
        do {
            agentConfiguration = try await agentConfigurationStore.load()
        } catch {
            agentConfiguration = .default
            statusMessage = L(.agentSaveFailed, ErrorPresenter.message(for: error))
        }
        // 读回的那份就是「能不能外发」的真值（`AC-ALL-GATE-AI-001`）：封条与它同批同步，
        // 漏这一步的后果是「界面说关着、网络层其实开着」。`store.load` 自己也会同步一次，
        // 这里再显式同步一次是为了覆盖**读失败走 `.default` 那一支**（那条路不经过 store 的返回值）。
        AgentEgressSeal.shared.apply(agentConfiguration)

        // 凭据后端：本机开发形态**一律 0600 文件**（主人 2026-10-31：
        // 「还是不用 keychain 了，每次打开要输入无数次密码」）。钥匙串的 ACL 绑签名，
        // 开发期每装一版签名就变 ⇒ 每次启动都要重新授权，等于不可用；这两步都会碰钥匙串，
        // 于是在文件后端下**整个跳过**（不是「读失败就算了」，是根本不发起那次读）。
        if Self.credentialsUseKeychain {
            // 钥匙串不可用时（未签名 / 无授权）按「没有 Key」处理，不阻断界面。
            migrateLegacySecretsIfNeeded()
            // ★00：把**旧签名留下的**条目按当前这套签名重写一遍并记账（同一签名下只做一次）。
            reconcileKeychainCredentials()
        }
        // 多档（`FR-AGT-LINK-CHAN-001` ⑥）：读的是**当前档**自己的条目，不是固定那一个槽位。
        refreshActiveAgentKey()

        // IM 通道凭据：读不到就按「没配」处理（钥匙串不可用不该把设置面板锁死）。
        refreshAgentIMCredentials()
    }

    /// 把盘上与钥匙串里的通道凭据读进界面状态（AppID 明文 + Secret 只留长度与尾 4）。
    func refreshAgentIMCredentials() {
        // 凭据/配置面刷新完 ⇒ 常驻口径必须重算：状态项建不建取决于「通道配没配」，
        // 而这份数据是**异步/晚于** `install` 就绪的 —— 少了这一跳，菜单栏图标能不能出现就成了时序运气
        // （2026-12-02 实测：同一份二进制，一次启动有图标、下一次没有）。
        defer { NotificationCenter.default.post(name: .doyahResidencyInputsChanged, object: nil) }
        // 配置面在**文件**里，与钥匙串无关 ⇒ 先读。原先它排在凭据的 `guard` 之后，
        // 钥匙串一旦读不到（重签名换 ACL 等）就一起不加载，「通道配没配」被连坐成 false（2026-12-02 真机）。
        agentIMSettings = agentIMCredentialStore.settings(for: .qq)
        guard let status = try? agentIMCredentialStore.status(for: .qq) else {
            agentIMAppID = ""
            hasAgentIMSecret = false
            agentIMSecretLength = nil
            agentIMSecretTail = nil
            return
        }
        agentIMAppID = status.appID ?? ""
        hasAgentIMSecret = status.secretConfigured
        agentIMSecretLength = status.secretLength
        agentIMSecretTail = status.secretTail
    }

    /// 存通道凭据。`secret` 传 nil（面板留空）⇒ 只改 AppID，不动已存的 Secret。
    /// - Returns: 是否成功；失败原因落在 `errorMessage`，不吞。
    @discardableResult
    func saveAgentIMCredentials(appID: String, secret: String?, clearFirst: Bool = false) -> Bool {
        do {
            if clearFirst {
                try agentIMCredentialStore.clear(for: .qq)
                refreshAgentIMCredentials()
                statusMessage = L(.agentIMCleared)
                return true
            }
            _ = try agentIMCredentialStore.save(appID: appID, secret: secret, for: .qq)
            refreshAgentIMCredentials()
            statusMessage = L(.agentIMSaved)
            return true
        } catch let problem as AgentIMCredentialProblem {
            errorMessage = AgentIMCredentialRejectionText.line(
                for: problem, language: LocalizationManager.shared.effectiveLanguage)
            return false
        } catch {
            errorMessage = L(.agentSaveFailed, ErrorPresenter.message(for: error))
            return false
        }
    }

    /// 存配置面（环境 / 自建中继 / 开关）。校验失败时**什么都不落盘**，原因写进 `errorMessage`。
    ///
    /// ★0 之后这里不再有「网关端点」与「机器人标识」：地址由程序自己取（`AgentIMQQProvisioner`）。
    /// 环境或中继地址**变了就断开**：留着连接 = 面板显示「已连接」而实际连的是上一个环境 ——
    /// 最坏的一种假绿。
    @discardableResult
    func saveAgentIMSettings(environment: AgentIMQQEnvironment?,
                             relayURL: String,
                             receiveTasks: Bool) -> Bool {
        let draft = AgentIMChannelSettings(environment: environment,
                                           relayURL: relayURL,
                                           receiveTasks: receiveTasks)
        let changedGateway = draft.environment != agentIMSettings.environment
            || draft.relayURL.trimmingCharacters(in: .whitespacesAndNewlines)
                != agentIMSettings.relayURL.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let clean = try agentIMCredentialStore.save(settings: draft, for: .qq)
            agentIMSettings = clean
            statusMessage = L(.agentIMSaved)
            // 关掉「接收任务」= 真断开：留着连接却一条都不投递，面板上那句「已连接」就是假话。
            if !clean.receiveTasks, agentIMTransport != nil {
                disconnectAgentIM(reason: "receiveDisabled")
            } else if changedGateway, agentIMTransport != nil {
                // 换了环境 / 中继：手里那条连接与那把 token 都不对应现在的配置。
                disconnectAgentIM(reason: "settingsChanged")
            }
            return true
        } catch let problem as AgentIMSettingsProblem {
            errorMessage = AgentIMSettingsProblemText.line(for: problem, language: agentIMLanguage)
            return false
        } catch {
            errorMessage = L(.agentSaveFailed, ErrorPresenter.message(for: error))
            return false
        }
    }

    /// 取一把能用的 token：还新鲜就复用，快到期才换，同时来的调用共用一次请求（`AgentIMQQTokenVault`）。
    func fetchAgentIMQQToken() async throws -> AgentIMQQToken {
        guard let environment = agentIMSettings.environment else {
            throw AgentIMQQProvisionProblem.environmentMissing
        }
        let appID = agentIMAppID
        let secret = (try? agentIMCredentialStore.secret(for: .qq)) ?? nil
        guard let secret else { throw AgentIMQQProvisionProblem.secretMissing }
        let provisioner = agentIMProvisioner
        return try await agentIMTokenVault.current(fetch: {
            try await provisioner.requestToken(appID: appID, secret: secret, environment: environment)
        })
    }

    /// 一次准备齐（token + 网关地址）；**连接与测试都只调这一个**（两处各写一遍就会「测通了、连不上」）。
    func provisionAgentIM() async throws -> AgentIMQQProvisioning {
        guard let environment = agentIMSettings.environment else {
            throw AgentIMQQProvisionProblem.environmentMissing
        }
        let token = try await fetchAgentIMQQToken()
        let relay = (try? AgentIMSettingsValidator.normalizedRelayURL(agentIMSettings.relayURL)) ?? nil
        let gateway: AgentIMQQGatewayResolution
        if let relay {
            gateway = AgentIMQQGatewayResolution(url: relay, source: .relay)
        } else {
            gateway = await agentIMProvisioner.resolveGateway(token: token, environment: environment)
        }
        return AgentIMQQProvisioning(token: token, gateway: gateway)
    }

    /// 地址那一行读数落进面板（**取到的 / 兜底的 / 自建中继**说不同的话）。
    func recordAgentIMProvisioning(_ provisioning: AgentIMQQProvisioning) {
        agentIMTokenPreview = provisioning.token.redactedPreview
        agentIMGatewayLine = AgentIMQQProvisionText.gatewayLine(for: provisioning.gateway,
                                                               language: agentIMLanguage)
    }

    /// 官方握手口径：头与 Identify 都**现取** token（到期前换；换不到就用手上那把再试一次）。
    func makeAgentIMQQHandshake(fallbackToken: AgentIMQQToken) -> AgentIMGatewayHandshake {
        AgentIMGatewayHandshake(
            authorizationHeaders: { [weak self] in
                guard let self else { return fallbackToken.authorizationHeaders }
                let token = (try? await self.fetchAgentIMQQToken()) ?? fallbackToken
                return token.authorizationHeaders
            },
            identify: { [weak self] in
                guard let self else { return AgentIMQQHandshake.identifyFrame(token: fallbackToken) }
                let token = (try? await self.fetchAgentIMQQToken()) ?? fallbackToken
                return AgentIMQQHandshake.identifyFrame(token: token)
            },
            heartbeat: { sequence in
                AgentIMQQHandshake.heartbeatFrame(sequence: sequence)
            },
            sequence: { text in AgentIMQQHandshake.sequence(of: text) },
            decode: { text, at in AgentIMQQHandshake.decode(text, receivedAt: at) },
            // 断线恢复：带 session id 与最后 seq 发 `op=6`，网关把断线期间的 event 补回来。
            resume: { [weak self] sessionID, sequence in
                guard let self else { return nil }
                let token = (try? await self.fetchAgentIMQQToken()) ?? fallbackToken
                return AgentIMQQHandshake.resumeFrame(token: token, sessionID: sessionID, sequence: sequence)
            })
    }

    /// 开自测通道（没设环境变量就什么也不做 —— 生产里这条永远是关的）。
    func startAgentIMFileInboxIfConfigured() {
        guard let path = ProcessInfo.processInfo.environment["DOYAH_IM_FILE_INBOX"], !path.isEmpty else {
            return
        }
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        imFileInbox = AgentIMFileInbox(url: url)
        StartupLog.write("IM 自测通道：监听 \(url.path)", important: true)
        let timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pumpAgentIMFileInbox() }
        }
        imFileInboxTimer = timer
    }

    func pumpAgentIMFileInbox() {
        guard var inbox = imFileInbox else { return }
        let frames = inbox.drain()
        let malformed = inbox.malformedCount
        imFileInbox = inbox
        if malformed > 0 {
            StartupLog.write("IM 自测通道：\(malformed) 行解不出来（已跳过）")
        }
        for frame in frames {
            if case .message = frame {
                acceptAgentIMInbound(frame)
            }
        }
    }

    func startAgentIMIfConfigured() {
        guard agentIMSettings.receiveTasks else {
            StartupLog.write("IM 启动：接收任务关着，不自动连")
            return
        }
        guard agentIMReadiness.isReady else {
            StartupLog.write("IM 启动：凭据不齐（\(AgentIMStatusText.fieldList(agentIMReadiness.missing, language: agentIMLanguage))），不自动连")
            return
        }
        StartupLog.write("IM 启动：自动连接")
        connectAgentIM()
    }

    func connectAgentIM() {
        let readiness = agentIMReadiness
        guard readiness.isReady else {
            agentIMProbeLine = L(.agentIMTestNotReady,
                                 AgentIMStatusText.fieldList(readiness.missing, language: agentIMLanguage))
            return
        }
        guard agentIMTransport == nil else { return }
        agentIMConnectionState = .connecting(attempt: 1)
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let provisioning = try await self.provisionAgentIM()
                self.recordAgentIMProvisioning(provisioning)
                guard self.agentIMTransport == nil else { return }
                self.startAgentIMTransport(with: provisioning)
            } catch let problem as AgentIMQQProvisionProblem {
                self.agentIMProbeLine = AgentIMQQProvisionText.line(for: problem, language: self.agentIMLanguage)
                self.agentIMConnectionState = .stopped(reason: "connectFailed")
                StartupLog.write("IM 建连失败（取 token / 地址那一档）：\(self.agentIMProbeLine)")
            } catch {
                self.agentIMProbeLine = L(.agentIMTestOpenFailed)
                self.agentIMConnectionState = .stopped(reason: "connectFailed")
                StartupLog.write("IM 建连失败（其它）：\(error)")
            }
        }
    }

    /// 真正把传输层建起来（**官方路径走 token 头 + Identify；自建中继沿用 HMAC 头 + 本侧 ping**）。
    func startAgentIMTransport(with provisioning: AgentIMQQProvisioning) {
        let usesRelay = !agentIMSettings.relayURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let secret = ((try? agentIMCredentialStore.secret(for: .qq)) ?? nil) ?? ""
        let transport = AgentIMTransport(
            config: AgentIMTransportConfig(gatewayURL: provisioning.gateway.url),
            signer: AgentIMGatewaySigner(appID: agentIMAppID, secret: secret),
            makeSocket: AgentIMSocketFactories.webSocket(),
            handshake: usesRelay ? nil : makeAgentIMQQHandshake(fallbackToken: provisioning.token),
            log: { line in StartupLog.write(line) })
        agentIMTransport = transport
        // 结果队列**在 start() 之前**接上：连上那一刻的补发走的就是这条真路
        // （连完再接 = 断线期间攒下的结论要等下一次重连才出去）。
        let queue = agentIMResultQueue
        Task { [weak self] in
            await transport.attachResultQueue(queue)
            await transport.onStateChange { [weak self] state in
                Task { @MainActor in
                    guard let self else { return }
                    self.agentIMConnectionState = state
                    // **状态要留痕**：2026-10-31 主人报「QQ 发消息没回应」，而日志里只有一句
                    // 「IM 启动：自动连接」——连没连上、断在哪一档，全看不出来。
                    StartupLog.write("IM 状态：\(state)")
                    // 连上就把官方那条路的未投递结论补发一遍（传输层只补 WebSocket 那一路）。
                    if state.isOnline {
                        await self.flushAgentIMOutboundQueue()
                        return
                    }
                    // 掉线 / 重试：失败原因要落到状态页那一栏（人话，不是「状态：waiting」）。
                    if case .waiting(let reason, _, _) = state {
                        self.agentIMStatusBoard.recordFailure(stage: .connect, code: reason)
                    }
                }
            }
            await transport.onInbound { [weak self] frame in
                await MainActor.run { self?.acceptAgentIMInbound(frame) }
            }
            await transport.start()
        }
    }

    /// 断开（`reason` 是机器码：面板会翻成人话，`receiveDisabled` = 用户关掉了接收开关，
    /// `settingsChanged` = 换了环境 / 中继地址）。
    func disconnectAgentIM(reason: String = "stopped") {
        guard let transport = agentIMTransport else { return }
        agentIMTransport = nil
        // 断开就把 token 作废：下一次连接必须按**当前**配置重新取（否则会拿着上一个环境的 token 去连）。
        Task { await agentIMTokenVault.reset() }
        Task { await transport.stop(reason: reason) }
    }

    /// 测试连接：**先取 token 与地址**（取不到就报那一档），再真发一帧看网关答不答。
    ///
    /// 只判 `open` 成功 = 把「握手口径错」画成通；官方路径的第一帧是 Identify（不是 ping）。
    func testAgentIMConnection() async -> String {
        let readiness = agentIMReadiness
        guard readiness.isReady else {
            let line = L(.agentIMTestNotReady,
                         AgentIMStatusText.fieldList(readiness.missing, language: agentIMLanguage))
            agentIMProbeLine = line
            return line
        }
        let provisioning: AgentIMQQProvisioning
        do {
            provisioning = try await provisionAgentIM()
        } catch let problem as AgentIMQQProvisionProblem {
            let line = AgentIMQQProvisionText.line(for: problem, language: agentIMLanguage)
            agentIMProbeLine = line
            return line
        } catch {
            let line = L(.agentIMTestOpenFailed)
            agentIMProbeLine = line
            return line
        }
        recordAgentIMProvisioning(provisioning)
        let usesRelay = !agentIMSettings.relayURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let secret = ((try? agentIMCredentialStore.secret(for: .qq)) ?? nil) ?? ""
        let headers = usesRelay
            ? AgentIMGatewaySigner(appID: agentIMAppID, secret: secret)
                .headers(timestamp: Int(Date().timeIntervalSince1970),
                         nonce: UUID().uuidString,
                         body: "")
            : provisioning.token.authorizationHeaders
        let frame = usesRelay ? nil : AgentIMQQHandshake.identifyFrame(token: provisioning.token)
        let outcome = await AgentIMConnectivityProbe.run(
            makeSocket: AgentIMSocketFactories.webSocket(),
            url: provisioning.gateway.url,
            headers: headers,
            frame: frame)
        let line = AgentIMConnectivityProbe.line(for: outcome,
                                                 receiveTimeout: AgentIMConnectivityProbe.defaultReceiveTimeout,
                                                 language: agentIMLanguage)
        agentIMProbeLine = line
        return line
    }

    /// 入站一帧：**先过策略**（开关关掉 / 离线 / 没配齐 一条都不收），再**真跑一轮**，
    /// 结论经结果队列推回原 chat（`FR-AGT-LINK-CHAN-003` 后半）。
    ///
    /// 顺序不在界面这一层定 —— `AgentIMInboundRunner.handle` 是唯一一条链
    /// （策略 → 去重 → 建任务 → ack → 跑（边跑边报进度）→ 入队 → 推 → 推成才 ack）；
    /// 这里只把两个闭包给它：一个跑（接进界面的对话模型，审批照旧）、一个推（传输层 send）。
    /// **命令层的三条回话**（需求 ⑭）。全部走 `deliverAgentIMLateText`：命令不建任务、不起一轮。
    func handleAgentIMCommand(_ command: AgentIMCommand, replyLanguage language: AppLanguage) {
        // 语言三档读数：存储 / 解析 / 生效。出过「界面中文、IM 回英文」这种偏差，留一条能自证的账。
        StartupLog.write("IM 命令语言：存储="
            + (UserDefaults.standard.string(forKey: LanguagePreference.storageKey) ?? "nil")
            + " 生效=" + LocalizationManager.shared.effectiveLanguage.rawValue
            + " 本次=" + language.rawValue)
        switch command {
        case .stop:
            let stopped = agentIMCommandStopHandler?() ?? false
            let text = LocalizedStrings.text(stopped ? .agentIMCommandStopped : .agentIMCommandNotRunning,
                                             language: language)
            StartupLog.write("IM 命令 /stop → 掐掉=\(stopped) 语言=\(language.rawValue)", important: true)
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
    func ackAgentIMInteraction(_ interaction: AgentIMInteraction) async {
        guard let environment = agentIMSettings.environment else { return }
        let acker = AgentIMQQInteractionAcker(client: AgentIMQQClients.interaction(),
                                              environment: environment,
                                              token: { [weak self] in
                                                  guard let self else { throw AgentIMQQProvisionProblem.tokenMissing }
                                                  return try await self.fetchAgentIMQQToken()
                                              })
        let outcome = await acker.ack(interaction)
        StartupLog.write("IM 按钮 ACK \(outcome.code)")
    }

    /// 把附件取到本机会话目录（0600）；取不到也返回（带 `note`，回执会如实说）。
    func storeAgentIMAttachments(_ attachments: [AgentIMInboundAttachment]) async -> [AgentIMInboundAttachment] {
        let downloader = agentIMAttachmentDownloader ?? { _ in throw URLError(.unsupportedURL) }
        let store = AgentIMInboundAttachmentStore(
            directory: AgentIMResultQueue.defaultDirectory.appendingPathComponent("attachments"),
            download: downloader)
        return await store.store(attachments)
    }

    func acceptAgentIMInbound(_ frame: AgentIMInboundFrame) {
        // 按钮点击（内联按钮）：先 ACK（不 ACK 用户看到错误标记），再把按钮变成**同一句决定**。
        if case .interaction(let interaction) = frame {
            // **ACK 永远先发**（重复事件也发：平台要的就是那个 200，缺一次它就继续重试）。
            Task { [weak self] in await self?.ackAgentIMInteraction(interaction) }
            let id = interaction.interactionID
            guard imFloodGate.shouldReplyToInteraction(id: id) else {
                StartupLog.write("IM 按钮点击重复（同一次点击的平台重试），只 ACK 不回话：\(id)")
                return
            }
            StartupLog.write("IM 按钮点击 id=\(id) data=\(interaction.buttonData)", important: true)
            guard let decision = AgentIMQQButtonData.decision(from: interaction.buttonData) else {
                StartupLog.write("IM 按钮数据认不出（不当放行）：\(interaction.buttonData)")
                return
            }
            if let resolve = agentIMApprovalResolver {
                let reply = resolve(decision)
                StartupLog.write("IM 按钮拍板回话：\(reply)")
                deliverAgentIMLateText(reply)
            }
            return
        }
        guard case .message(let message) = frame else { return }
        // **学用户说话的语言**（回话跟它走，不随界面语言）：纯数字/表情学不出，不覆盖已学到的。
        if agentIMUserLanguage.learn(from: message.text) {
            agentIMUserLanguage.save(to: Self.agentIMUserLanguageURL)
            StartupLog.write("IM 回话语言：学到 \(agentIMUserLanguage.language?.rawValue ?? "-")")
        }
        // 逾期补发要知道「回哪条聊天 / 回哪一条消息」—— 那一轮收尾时入站帧早就没在手上了。
        agentIMLastInbound = message
        agentIMLastChatStore.remember(kind: message.chatKind, openID: message.chatID)
        // 留痕（2026-10-30 主人「配置了但不能对话」）：整条链每一步都写一行，
        // 出问题能直接指着日志说卡在哪一步，不靠猜。
        StartupLog.write("IM 收到消息 id=\(message.platformMessageID) chat=\(message.chatID) 字数=\(message.text.count)", important: true)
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
            StartupLog.write("IM 审批指令 approve=\(decision.approve) code=\(decision.code)", important: true)
            guard let resolve = agentIMApprovalResolver else {
                StartupLog.write("IM 审批指令：宿主没接解析口（跳过）")
                return
            }
            let reply = resolve(decision)
            StartupLog.write("IM 审批回话：\(reply)")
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
            StartupLog.write("IM 一轮结束 outcome=\(String(describing: outcome))", important: true)
            self.recordAgentIMInbound(outcome, message: message)
        }
    }

    /// 组装一条链（会话映射 / 结果队列 / 去重台账都落盘，重启接着用）。
    func makeAgentIMInboundRunner() -> AgentIMInboundRunner {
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

    func agentShell(for workspacePath: String) -> AgentShellSession {
        if let existing = agentShellSessions[workspacePath] { return existing }
        let shell = AgentShellSession(workingDirectory: workspacePath)
        agentShellSessions[workspacePath] = shell
        _ = shell.startIfNeeded()
        onAgentShellReady?(shell)
        return shell
    }

    /// 跑一轮：**同一时刻只跑一条**（同时进来两条时第二条如实回「上一轮还在跑」，
    /// 不排队、也不并行 —— 两条并行会互相盖上下文）。
    func runAgentIMTask(_ task: AgentIMTask,
                                progress: AgentIMProgressReporter?) async -> AgentIMTaskRunResult {
        guard let runner = agentIMTaskRunner else {
            StartupLog.write("IM 跑一轮：没有注入 runner（noRunner）")
            return .unavailable(code: "noRunner")
        }
        guard !agentIMRunInFlight else { return .unavailable(code: "busy") }
        agentIMRunInFlight = true
        StartupLog.write("IM 跑一轮开始 chat=\(task.chatID) 会话=\(task.sessionID)")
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
            StartupLog.write("IM 跑一轮结束 result=\(String(describing: result))", important: true)
            return result
        }
        StartupLog.write("IM 跑一轮超过 180 秒仍未返回（按「还在跑」回话）chat=\(task.chatID)", important: true)
        return .timedOut(seconds: 180, stillRunning: true)
    }

    /// 审批请求送到手机（`AgentChatModel.imApprovalRelay` 的落点）。
    ///
    /// 只发「哪条命令 + 一次性码 + 两颗按钮」：点按钮与回「批准 <码>」走同一张票，权限一步没放宽。
    func pushAgentIMApprovalRequest(_ notice: AgentChatModel.IMApprovalNotice) {
        let language = agentIMLanguage
        let text = LocalizedStrings.format(.agentIMApprovalRequest, language: language,
                                           notice.tool, notice.code, notice.code)
        // **同一张单只推一次**：一轮里同一个指纹被反复要确认（工具重试）时，手机不该收到一串一样的卡。
        guard imFloodGate.shouldPushApproval(code: notice.code) else {
            let age = Int(imFloodGate.ageOfPushedApproval(code: notice.code) ?? 0)
            StartupLog.write("IM 审批请求：码=\(notice.code) 已经在 \(age) 秒前推过，不再推")
            return
        }
        let keyboard = AgentIMQQKeyboard.approval(code: notice.code, language: language)
        StartupLog.write("IM 审批请求 → 手机：码=\(notice.code) 工具=\(notice.tool)", important: true)
        deliverAgentIMLateText(text, keyboardJSON: keyboard)
    }

    /// 逾期补发一条：那一轮收尾时把结论送回同一条聊天。
    ///
    /// 与 `deliverAgentIMResult` 同一出口（官方 REST / 自建中继都在里面分岔），
    /// 推不出去则**留在队列里**（`flushAgentIMOutboundQueue` 重连补发）并留一行日志。
    func deliverAgentIMLateText(_ text: String, keyboardJSON: String? = nil) {
        guard let message = agentIMLastInbound else {
            // **桌面发起的一轮**没有入站消息（例如审批请求）：退到最后一条聊天的落盘记录。
            guard let chat = agentIMLastChatStore.load() else {
                StartupLog.write("IM 补发：既没有入站消息、也没有落盘的聊天（跳过）")
                return
            }
            StartupLog.write("IM 补发：走落盘的最后一条聊天 \(chat.openID.prefix(8))")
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
                StartupLog.write("IM 媒体：走落盘的最后一条聊天 \(chat.openID.prefix(8))")
                resolved = (AgentIMOutboundTarget(kind: chat.kind, openID: chat.openID), nil)
            } else {
                StartupLog.write("IM 媒体：既没有入站消息、也没有落盘的聊天（跳过）")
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
            StartupLog.write("IM 补发：正文只有媒体标签，文字部分跳过（媒体已单独发）")
            return
        }
        enqueueAgentIMText(text, keyboardJSON: keyboardJSON,
                           target: AgentIMOutboundTarget(kind: message.chatKind, openID: message.chatID),
                           chatID: message.chatID, replyTo: message.platformMessageID)
    }

    /// 入队 + 立刻推一次；推不出去就留在队列里（重连补发），不冒充「已送达」。
    func enqueueAgentIMText(_ text: String, keyboardJSON: String?,
                                    target: AgentIMOutboundTarget, chatID: String,
                                    replyTo: String?) {
        let entry: AgentIMResultQueue.Entry
        do {
            entry = try agentIMResultQueue.enqueue(chatID: chatID, text: text, target: target,
                                                   replyToMessageID: replyTo,
                                                   keyboardJSON: keyboardJSON)
        } catch {
            StartupLog.write("IM 补发入队失败：\(error)")
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let delivered = await self.deliverAgentIMResult(entry)
            if delivered {
                try? self.agentIMResultQueue.ack(id: entry.id)
                StartupLog.write("IM 补发已推出 id=\(entry.id) 字数=\(text.count)")
            } else {
                StartupLog.write("IM 补发没推出去 id=\(entry.id)（留在队列里，重连补发）")
            }
        }
    }

    /// 记一条 **IM 轮次失败**：`startup.log` 一行 + `agent-audit.jsonl` 一条。
    ///
    /// 由头（2026-11-04 真机）：手机那头收到「跑到一半失败」，而桌面日志里**一行都没有**
    /// —— `StartupLog` 只留 200 行，被「工作区监听」刷掉；技术串又只进了那一行。
    /// 所以这里同时落两处：日志给人 grep，审计给面板与导出。
    func recordAgentIMTurnFailure(detail: String, diagnostics: String) async {
        let line = "IM 轮次失败：\(detail)\(diagnostics.isEmpty ? "" : " · \(diagnostics)")"
        StartupLog.write(line, important: true)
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
    func sendAgentIMMedia(paths: [String], target: AgentIMOutboundTarget,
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
            StartupLog.write("IM 媒体 \(path) → \(outcome.code)", important: true)
            if let failure = AgentIMDeliveryFailure.classify(outcome) {
                agentIMStatusBoard.recordFailure(stage: .send, code: failure.machineCode)
            }
        }
    }

    func deliverAgentIMResult(_ entry: AgentIMResultQueue.Entry) async -> Bool {
        // 自测模式下不联网：把「本该发出去的那条」写进 `local-results.jsonl`，
        // 于是终端里能直接看到手机那头会收到什么（含心跳、拍板提示、结论）。
        if isAgentIMLocalTestMode {
            // 落点与转义都归 Core 那一处（宿主里再写一次文件会被源树判据判成第二套通道）。
            AgentIMLocalResultFile.append(text: entry.text, to: imLocalResultFileURL)
            agentIMOutboundLine = "自测投递（未联网）"
            StartupLog.write("IM 自测投递：\(entry.text.prefix(40))…", important: true)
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
            StartupLog.write("IM 投递 outcome=\(String(describing: outcome)) openid=\(entry.target?.openID.prefix(8) ?? "-")…")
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
    func makeAgentIMOutboundSender() -> AgentIMOutboundSender? {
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
    func flushAgentIMOutboundQueue() async {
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
    func recordAgentIMInbound(_ outcome: AgentIMInboundOutcome, message: AgentIMInboundMessage) {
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
    func runAgentIMFiveRingSelfCheck() async -> AgentIMSelfCheckReport {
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
            StartupLog.write("IM 自检红在第 \(report.readouts.firstIndex { $0.ring == red.ring }.map { $0 + 1 } ?? 0) 环：\(red.line)",
                             important: true)
        } else {
            StartupLog.write("IM 自检五环全绿")
        }
        return report
    }

    func appendAgentIMInboundText(_ text: String) {
        agentIMInboundTexts.append(text)
        if agentIMInboundTexts.count > 20 { agentIMInboundTexts.removeFirst(agentIMInboundTexts.count - 20) }
    }

    /// 保存智能体配置；`apiKey` 传 `nil` 表示不改动已保存的 Key，传空串表示清除。
    @discardableResult
    func saveAgentConfiguration(_ incoming: AgentConfiguration, apiKey: String?) async -> Bool {
        // **多档（`FR-AI-32`）不许被"保存一次"吃掉**：面板这一版只编辑**当前档**（多档编辑面在下一笔），
        // 它交上来的是一个"单档形状"的草稿 ⇒ 在这里把**别档原样留住**，只更新当前档那一格，
        // 再取草稿的全局三格（总开关 / 配额 / 护栏）。留住别档是宿主（真值持有者）的责任，不是面板的。
        var configuration = incoming
        if let edited = incoming.activeProfile, let existing = agentConfiguration.activeProfile {
            var merged = existing
            merged.name = edited.name
            merged.presetID = edited.presetID
            merged.endpoint = edited.endpoint
            merged.model = edited.model
            merged.timeoutSeconds = edited.timeoutSeconds
            // **真值源跟着档走**（`FR-AI-25` 信息面）：窗口 / 价目是这一档的属性，
            // 面板交上来的草稿里带着它；不并这一格 = 用户填了价目、保存后**静默消失**。
            merged.pricing = edited.pricing
            configuration = agentConfiguration
            configuration.updateProfile(merged)
            configuration.isEnabled = incoming.isEnabled
            configuration.quota = incoming.quota
            configuration.guardPolicy = incoming.guardPolicy
            // **授权粒度**（`FR-AI-34`）：面板上有这个选择器，从前这里没并 ⇒
            // 选「每个动作都问」保存后等于没选（开关点了不生效，且没有任何提示）。
            configuration.scopeMode = incoming.scopeMode
        }

        do {
            try await agentConfigurationStore.save(configuration)
            agentConfiguration = configuration
        } catch {
            errorMessage = L(.agentSaveFailed, ErrorPresenter.message(for: error))
            return false
        }

        if let apiKey {
            let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            let keyStore = agentKeyStore(forProfile: configuration.activeProfile)
            do {
                if trimmed.isEmpty {
                    try keyStore.deleteAPIKey()
                    agentAPIKey = nil
                    hasAgentAPIKey = false
                } else {
                    try keyStore.setAPIKey(trimmed)
                    agentAPIKey = trimmed
                    hasAgentAPIKey = true
                }
            } catch {
                // 配置已存下、Key 没存下：如实告知，不要把失败吞掉。
                errorMessage = L(.agentSaveFailed, ErrorPresenter.message(for: error))
                return false
            }
        }

        statusMessage = L(.agentSaved)
        return true
    }

    /// 每档一把密钥：条目名 = 档的 `secretKey`（`agent.api-key.<档 id>`），
    /// 老配置那一档仍用 `agent.api-key` —— 迁移过的 key 照旧读得回来。
    func agentKeyStore(forProfile profile: AgentProfile?) -> AgentKeyStore {
        FileAgentSecretStore(entryKey: profile?.secretKey ?? FileAgentSecretStore.apiKeySlot)
    }

    /// 某一档**已存的密钥**（按这一档自己的条目取，不是「当前档那把」）。
    func storedAgentKey(for profile: AgentProfile?) -> String? {
        guard let profile else { return nil }
        return (try? agentKeyStore(forProfile: profile).apiKey()) ?? nil
    }

    /// 把「有没有 Key / Key 本体」对齐到**当前档**。切档、增删档之后都要跑一遍，
    /// 否则面板显示的还是上一档的结论（「看着配好了、发出去 401」）。
    func refreshActiveAgentKey() {
        let key = storedAgentKey(for: agentConfiguration.activeProfile)
        agentAPIKey = key
        hasAgentAPIKey = !(key?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    /// 把界面草稿写回**当前档**（切档 / 保存面板时调，否则改的只是内存里的输入框）。
    ///
    /// 档名与预设 id 也一并写回：档名是这一档的属性，从前草稿里带的是建壳时的 `default`，
    /// 保存一次就把用户起的名字**改回 `default`**（改名功能等于不存在）。
    @discardableResult
    func updateActiveAgentProfile(endpoint: String, model: String,
                                  timeoutSeconds: TimeInterval,
                                  pricing: AgentModelPricing?,
                                  name: String? = nil,
                                  presetID: String? = nil) async -> Bool {
        guard var profile = agentConfiguration.activeProfile else { return false }
        profile.endpoint = endpoint
        profile.model = model
        profile.timeoutSeconds = timeoutSeconds
        profile.pricing = pricing
        if let name {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { profile.name = trimmed }
        }
        if let presetID { profile.presetID = presetID }
        var configuration = agentConfiguration
        configuration.updateProfile(profile)
        do {
            try await agentConfigurationStore.save(configuration)
        } catch {
            errorMessage = L(.agentSaveFailed, ErrorPresenter.message(for: error))
            return false
        }
        agentConfiguration = configuration
        return true
    }

    /// 切档。落到盘上的是同一份配置 —— 只有 `activeProfileID` 变。
    /// **切完立刻换密钥读数**：下一次请求用的就是这个档的端点 / 模型 / 密钥（不必重启）。
    @discardableResult
    func selectAgentProfile(id: String) async -> Bool {
        var configuration = agentConfiguration
        guard configuration.setActiveProfile(id: id) else { return false }
        do {
            try await agentConfigurationStore.save(configuration)
        } catch {
            errorMessage = L(.agentSaveFailed, ErrorPresenter.message(for: error))
            return false
        }
        agentConfiguration = configuration
        refreshActiveAgentKey()
        return true
    }

    /// 新增一档（空档：端点 / 模型名留给人填）并切过去。到上限 ⇒ `limitReached`，一档都不加。
    @discardableResult
    func addAgentProfile(name: String? = nil) async -> AgentProfileActionResult {
        var configuration = agentConfiguration
        guard configuration.canAddProfile else { return .limitReached }
        let profile = AgentProfile(name: name ?? "档 \(configuration.profiles.count + 1)")
        guard configuration.addProfile(profile, makeActive: true) else { return .limitReached }
        return await persistProfileMutation(configuration)
    }

    /// 复制当前档并切到副本。**密钥不复制**：副本有自己的条目键，第一次用要填一把（`FR-AI-32` ③）。
    @discardableResult
    func duplicateAgentProfile(id: String, name: String? = nil) async -> AgentProfileActionResult {
        var configuration = agentConfiguration
        guard configuration.canAddProfile else { return .limitReached }
        let source = configuration.profiles.first { $0.id == id }
        let copyName = name ?? ((source?.name ?? "档") + " 2")
        guard configuration.duplicateProfile(id: id, name: copyName) != nil else {
            return source == nil ? .notFound : .limitReached
        }
        return await persistProfileMutation(configuration)
    }

    /// 删一档。**最后一档拒绝删**（`refusedLastProfile`）—— 没有档 = 没有可用配置。
    /// 删掉的档如果存过密钥，条目一并清（不留「看不见但还在」的密钥）。
    @discardableResult
    func deleteAgentProfile(id: String) async -> AgentProfileActionResult {
        var configuration = agentConfiguration
        guard let target = configuration.profiles.first(where: { $0.id == id }) else { return .notFound }
        switch configuration.deleteProfile(id: id) {
        case .refusedLastProfile:
            return .lastProfile
        case .notFound:
            return .notFound
        case .deleted:
            let result = await persistProfileMutation(configuration)
            guard result == .applied else { return result }
            try? agentKeyStore(forProfile: target).deleteAPIKey()
            return .applied
        }
    }

    /// 改档名（空名拒绝）。
    @discardableResult
    func renameAgentProfile(id: String, name: String) async -> Bool {
        var configuration = agentConfiguration
        guard configuration.renameProfile(id: id, name: name) else { return false }
        do {
            try await agentConfigurationStore.save(configuration)
        } catch {
            errorMessage = L(.agentSaveFailed, ErrorPresenter.message(for: error))
            return false
        }
        agentConfiguration = configuration
        return true
    }

    /// 读配置（**幂等**：读过就返回内存里那份）。
    ///
    /// 读不出来 ⇒ 当没配，但把原因留在 `agentMCPLoadError` 里 —— 面板据此说「配置读不了：…」，
    /// 而不是让用户对着一个「未配置」发呆。
    @discardableResult
    func loadAgentMCPConfiguration() -> MCPClientConfiguration {
        if agentMCPConfigurationLoaded { return agentMCPConfiguration }
        switch MCPClientConfiguration.load() {
        case .success(let loaded):
            agentMCPConfiguration = loaded ?? MCPClientConfiguration()
            agentMCPLoadError = nil
        case .failure(let error):
            agentMCPConfiguration = MCPClientConfiguration()
            agentMCPLoadError = error.detail
        }
        agentMCPConfigurationLoaded = true
        return agentMCPConfiguration
    }

    /// 存配置（界面那一半的落盘口）：写文件 → 更新内存 → **关掉旧进程**（下次对话按新配置发现）。
    ///
    /// 返回 `nil` = 存成功。写不进去（目录建不出来 / 编码失败）**如实返回原因**，
    /// 不许「看起来存了、其实没写」—— 那会让用户在面板上改半天而配置一动不动。
    @discardableResult
    func saveAgentMCPConfiguration(_ configuration: MCPClientConfiguration) -> MCPClientConfigurationError? {
        let url = MCPClientConfiguration.defaultFileURL
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                   withIntermediateDirectories: true)
            guard let data = configuration.encoded() else { return .malformed("encode") }
            try data.write(to: url, options: .atomic)
        } catch {
            return .malformed(url.lastPathComponent)
        }
        agentMCPConfiguration = configuration
        agentMCPConfigurationLoaded = true
        agentMCPLoadError = nil
        // 配置变了 ⇒ 旧进程按旧配置起的，必须关掉（否则「改了命令还在用老进程」这种假象没人查得出）。
        resetAgentMCP()
        return nil
    }

    /// 现在就连一次（面板上的「保存并重连」/「重新连接」）：先丢掉旧桥，再按当前配置发现。
    ///
    /// 返回发现结果（每条 server 的状态），面板直接拿它这一轮的读数。
    @discardableResult
    func connectAgentMCPNow() async -> [MCPClientServerReport] {
        resetAgentMCP()
        _ = await agentMCPReady()
        return agentMCPReports
    }

    /// 连上用户自配的 MCP server，并把远端工具并进**同一张**注册表（`FR-AI-21` ①）。
    ///
    /// 起进程是同步阻塞的 ⇒ 挪进 `detached`：一条慢 server 不许把主 actor（整个窗口）拖住。
    func agentMCPReady() async -> (registry: AgentToolRegistry, bridge: MCPClientBridge?) {
        if let agentMCPRegistry { return (agentMCPRegistry, agentMCPBridge) }
        let configuration = loadAgentMCPConfiguration()
        let bridge = MCPClientBridge(configuration: configuration,
                                     inheritedEnvironment: ProcessInfo.processInfo.environment) { _, plan in
            MCPStdioTransport(plan: plan)
        }
        let reports = await Task.detached(priority: .userInitiated) { bridge.discover() }.value
        let merged = AgentToolRegistry.standard.merging(bridge.discoveredDefinitions())
        agentMCPBridge = bridge
        agentMCPRegistry = merged.registry
        agentMCPReports = reports
        return (merged.registry, bridge)
    }

    /// 改过 MCP 配置（或想重连）⇒ 关掉旧进程、下次对话重新发现。
    func resetAgentMCP() {
        agentMCPBridge?.shutdown()
        agentMCPBridge = nil
        agentMCPRegistry = nil
        agentMCPReports = []
        agentMCPLoadError = nil
    }

    /// 重读一次投影（面板打开、以及每次写 / 删之后调）。
    func refreshAgentMemory(now: Date = Date()) {
        guard let desk = agentMemoryDesk else {
            agentMemorySnapshot = nil
            return
        }
        agentMemorySnapshot = desk.snapshot(now: now)
    }

    func openAgentMemory() {
        agentMemoryNotice = nil
        refreshAgentMemory()
        isAgentMemoryPresented = true
    }

    /// **写入的唯一入口**：对话里他说了「记住…」。
    ///
    /// 返回值 = 判定结论（`nil` = 这句话不是在让我记东西）；界面与判据读同一个结论。
    /// 放在端点判定之前调 —— 「记住」是人的指令，跟模型在不在线无关；
    /// 脏内容谁要写都拒（触发方式与内容闸都在 `AgentMemoryWriteGate` / `AgentMemoryIntake`）。
    @discardableResult
    func rememberAgentMemoryFromPrompt(_ prompt: String,
                                       workspacePath: String,
                                       round: Int? = nil,
                                       at date: Date = Date()) -> AgentMemoryNotice? {
        let desk = AgentMemoryDesk(workspace: workspacePath, connection: selectedConnection?.name)
        guard let notice = desk.rememberFromPrompt(prompt, round: round, at: date) else { return nil }
        agentMemoryNotice = notice
        refreshAgentMemory(now: date)
        return notice
    }

    /// 删一条（**真删**：事实源整份重写 + 派生索引重建）。
    func deleteAgentMemory(id: String) {
        guard let desk = agentMemoryDesk else { return }
        agentMemoryNotice = desk.delete(id: id)
        refreshAgentMemory()
    }

    /// 清空这个工作区的记忆（界面那边先问一次，这里不再问）。
    func clearAgentMemory() {
        guard let desk = agentMemoryDesk else { return }
        agentMemoryNotice = desk.clear()
        refreshAgentMemory()
    }

    /// 重建派生索引（「索引是可重建的派生缓存」那条的可点动作）。
    func rebuildAgentMemoryIndex() {
        guard let desk = agentMemoryDesk else { return }
        agentMemoryNotice = desk.rebuildIndex()
        refreshAgentMemory()
    }

    /// 造一条对话循环：流式网关（`FR-AI-16`）+ 循环（`FR-AI-18`）+ 六个工具（`FR-AI-19/20`）+ 审计（`FR-AI-24`）。
    ///
    /// 造不出来（端点没配 / 地址不合法）⇒ 返回 `nil` —— 界面那边**如实拦**，不假装在跑。
    func makeAgentChatLoop(prompt: String,
                           history: [LLMTurn] = [],
                           sessionID: String,
                           workspacePath: String,
                           checkpointScopeID: String? = nil,
                           observer: any AgentLoopObserver) async -> (loop: AgentLoop, context: AgentLoopContext)? {
        // `FR-AGT-KNOW-MEM-003` 的写入接线：他说「记住…」就落一条（过闸在 Core）。
        // 放在端点判定之前：端点没配时这句话也照样记住 —— 指令是给人的，不是给模型的。
        rememberAgentMemoryFromPrompt(prompt, workspacePath: workspacePath)

        guard case .ready(let model, let endpoint) = agentChatEndpointState,
              let url = URL(string: endpoint) else { return nil }
        // 会话级授权（§3.36）归属哪个会话：这一轮开跑时刷新一次 —— 换会话 ⇒ 旧账不认。
        agentApprovalCurrentSessionID = sessionID
        // `FR-AI-22` 上下文供给（第一批：**当前连接的表结构摘要 + 活跃页签**）：
        // · 摘要**与 NL→SQL 共用同一处**（`agentSchemaSummary`）—— 不另起一份；表数 / 列数预算（NFR-AI-01）也只有一处；
        // · 取不到摘要（没连库 / 元数据拿不到）⇒ **不带这一段**，而不是编一个空壳出来；
        // · 文件 / 选中 / 终端尾部三类挂在编辑器侧那条路上（下一片），此处不假装带上。
        var references: [AgentContextReference] = []
        // **带超时**：这一段是「锦上添花」的上下文，取不到就该照常跑。
        // 2026-10-31 05:53 实测：库连不上时 `ensureService` 会一直等，整轮对话**静默挂死**
        // （IM 那条链上只留下「跑一轮开始」，既没模型请求也没有回话）。
        if let summary = await agentSchemaSummaryWithTimeout() {
            references.append(.schemaSummary(
                database: selectedConnection?.database ?? "",
                tables: summary.tables.map {
                    AgentContextReference.Table(schema: $0.schema ?? "", name: $0.name,
                                                columns: $0.columns.map(\.name))
                }))
        }
        if let tab = selectedTab {
            references.append(.activeTab(title: tab.title, kind: "query"))
        }
        // `FR-AI-29` 对话记忆（跨会话长期记忆）的**接线段**：记忆进上下文只有这一个口 ——
        // `AgentMemoryContext.references` 自己按 `FR-AI-15` 的口径挑「还该记的」（该忘的不挂），
        // 本处**不重挑、不拼提示词、不新增第七个 case**（产出的是既有 `AgentContextReference`）。
        // 读不回来（这一工作区还没有记忆 / 整份文件读不了）⇒ **这一段不带**，而不是编一个空壳出来
        //（与本函数上面那条「取不到摘要就不带」同一条口径）。
        // 隔离的第二层（连接）在这里落到读法上：选了连接就只看那个连接的记忆。
        let memoryRead = AgentMemoryStore(directory: AgentMemoryStore.defaultDirectory)
            .entries(workspace: workspacePath, connection: selectedConnection?.name)
        if !memoryRead.entries.isEmpty {
            // `FR-AGT-KNOW-MEM-007`：**按本次任务挑**，不再「最近八条一律带上」。
            // 零命中 = 一条都不挂（宁可少给）；命中理由由检索层给，界面不复算。
            references.append(contentsOf: AgentMemoryRetrieval.references(from: memoryRead.entries,
                                                                         query: prompt,
                                                                         now: Date()))
        }
        // `FR-AI-22` ①：**用户点名的东西真的读进来** —— `@a.swift` / `@Sources/` 以前没人解析。
        // 越界（`../`、绝对路径、`~`）与不存在由解析器拒掉并给一句说法，不静默丢。
        let workspaceRoot = URL(fileURLWithPath: workspacePath)
        let mentionResult = AgentMentionParser.parse(prompt, workspaceRoot: workspaceRoot)
        let resolvedMentions = AgentMentionResolver.references(
            for: mentionResult,
            root: workspaceRoot,
            reader: AgentMentionResolver.fileReader(root: workspaceRoot,
                                                    maxCharacters: AgentContextLimits().maxFileCharacters),
            lister: AgentMentionResolver.directoryLister(root: workspaceRoot,
                                                         maxEntries: AgentWorkspaceContext.maxDirectoryEntries))
        references.append(contentsOf: resolvedMentions.references)
        // 没带上的提及（二进制 / 读不到 / 越界 / 不存在）**说清**：附在用户原话之后、带标记；
        // 用户写的字一个不改（解析器与本段都不重写 prompt 本体）。
        let promptWithNotes = resolvedMentions.notes.isEmpty
            ? prompt
            : prompt + "\n\n[未带上的提及]\n" + resolvedMentions.notes.joined(separator: "\n")

        // `FR-AI-22` ②：**不写 `@` 也让它看见我正在改什么** —— 当前文件 / 选中范围 / 终端尾部。
        // 取数在界面（三样分属三个视图级模型，`AppState` 不持有它们）；裁留在
        // `AgentWorkspaceFacts` → `AgentWorkspaceContext`（空的不带、选中在前、终端留尾）。
        // 没接供给口（单测 / 工作区没打开）⇒ 如实不带，不编一段空壳。
        if let facts = agentWorkspaceFactsProvider?() {
            references.append(contentsOf: AgentWorkspaceContext.references(from: facts))
        }

        // 灵魂（`FR-AI-34`）：L0 读包内 `soul-L0.md`、L1 读 `<工作区>/.doyah/soul-role.md`；
        // 缺项由 `AgentSoul.compose` **如实写进提示词**（不静默当没有），缺 L0 属缺陷。
        let soul = AgentSoul.load(workspacePath: workspacePath)
        let systemPrompt = AgentSystemPrompt.build(model: model, endpoint: endpoint,
                                                   workspacePath: workspacePath,
                                                   references: references,
                                                   soul: soul)
        let request = LLMRequest(endpoint: url,
                                 model: model,
                                 apiKey: agentAPIKey,
                                 timeoutSeconds: agentConfiguration.timeoutSeconds,
                                 systemPrompt: systemPrompt,
                                 userPrompt: promptWithNotes,
                                 // `NFR-AI-04` 单次输出上限：配额里配了就下发给模型（同时作 `max_tokens`），
                                 // 没配就**不出现**这个字段（与旧请求体逐字节一致）。
                                 maxOutputTokens: agentConfiguration.quota.maxOutputTokensPerRequest)
        let tools = AgentWorkspaceTools(root: URL(fileURLWithPath: workspacePath),
                                               harmStopLog: .default)
        // 六个 MVP 工具**全接上**（`FR-AI-20` ①）：
        // · 工作区五个（读 / 列目录 / 搜 / 写 / 跑命令）⇒ `AgentWorkspaceTools` + 真起进程的 `AgentLocalCommandRunner`；
        // · 查库（`query_db`）⇒ `AgentDatabaseTool` + 挂在**当前连接**上的 `AgentConnectionQueryExecutor`
        //   （**A 口径**：只回结构 / 行数 / 语句类型，**行数据不出本机** —— 由 `AgentQueryExecution` 的类型保证）。
        // 写文件与跑命令仍**逐次审批**（`FR-AI-09` / `FR-AI-23`）：判定只在 `AgentGuardPolicy` + `prepare*` 那一处，
        // 不在这里重判。缺连接 / 起不来进程都**如实拒**，不假装能做。
        let databaseTool = AgentDatabaseTool(
            policy: agentGuardPolicy,
            databaseType: selectedConnection?.dbType ?? .postgresql,
            executor: AgentConnectionQueryExecutor { [weak self] sql in
                guard let self else { throw AppError.notConnected }
                return try await self.runAgentDatabaseQuery(sql)
            }
        )
        // `FR-AI-21`：先把用户自配的 MCP server 接上（发现的工具并进同一张注册表）。
        // 没配 / 连不上都不影响既有六个工具 —— 状态另记一份（`agentMCPReports`）如实报。
        let mcpReady = await agentMCPReady()
        // **运行策略的生效面**（`FR-AGT-OPS-OBS-002`「改完立即生效」）：
        // 循环每次开跑都重建，所以在这里读一遍配置就等于「面板改完，下一轮就是新的」，不必重启。
        // ① 工具白名单 ⇒ 名单外的工具从可见面移出（不是「还能调、只是不显示」）；
        //    写了不存在的工具名如实记下来（面板上那句「只放开这几个」才不会是空话）。
        // ② 命令超时 ⇒ 真起进程那一层的上限（超时被终止并如实写进结果）。
        loadAgentRuntimeConfigIfNeeded()
        let runtimePolicy = agentRuntimeConfig.snapshot
        let whitelisted = mcpReady.registry.applyingWhitelist(runtimePolicy.toolWhitelist)
        agentToolWhitelistUnknown = whitelisted.unknown
        let commandRunner = AgentLocalCommandRunner(
            limits: AgentCommandLimits(timeoutSeconds: TimeInterval(runtimePolicy.commandTimeoutSeconds)),
            // **循环这条路也要进同一条 Agent shell**（2026-10-31）：只接审批那条路的话，
            // 模型自己发起的 `run_command` 仍走独立进程 —— 那就等于「看得见」只对一半命令成立。
            shell: agentShell(for: workspacePath))
        let dispatcher = AgentStandardDispatcher(registry: whitelisted.registry,
                                                workspace: tools,
                                                database: databaseTool,
                                                commandRunner: commandRunner,
                                                // `FR-AI-21`：远端工具走同一条分发（名字原样、结果原样回灌）。
                                                mcp: mcpReady.bridge,
                                                // **联网**（`FR-AGT-TOOL-INGEST-001/004`）：后端与 key 从设置里现读，
                                                // 面板改完下一轮就是新的（与其余运行策略同一口径）。
                                                // **联网检索同样要进统一外发日志**（`NFR-ALL-GATE-SEC-008`）：
                                                // 这条路的出口与模型调用同一条缝（`HTTPTransport`），装饰器包在这里
                                                // ⇒ 检索 / 抓网页的每一次出网都留痕，来源写「智能体 · 联网检索」。
                                                web: AgentWebTools(config: agentWebSearchConfig,
                                                                   transport: EgressRecordingTransport(
                                                                       origin: "智能体 · 联网检索",
                                                                       wrapped: URLSessionTransport()
                                                                   )),
                                                guardPolicy: agentGuardPolicy,
                                                // **同一条只读调用不许一轮里反复做**（真机：一个文件被读 18 次）。
                                                // 账本每轮新起一份（makeLoop 每轮调一次）⇒「同一轮」就是它的作用域。
                                                repeatGuard: AgentRepeatGuard())
        // 插件目录**先建出来**：用户要往里放东西，得先看得见这个位置（不存在就建，失败也不拦本轮）。
        // 扫描归口到 `rescanAgentExtensions()`：面板与循环读的是同一份台账（各读各的会造出
        // 「面板说装了、循环里没生效」这类最难查的假绿）。
        rescanAgentExtensions()
        let extensionLoad = AgentExtensionCatalogLoad(desk: agentExtensionDesk,
                                                     problems: agentExtensionProblems)
        // **流式这条路也要进统一外发日志**（`NFR-ALL-GATE-SEC-008`）：它是产品里出网次数最多的一条
        // （每一跳对话一次），此前只过封条、不进日志 —— 日志里那几条记录全是两个「生成器」的，
        // 等于「漏掉了最大的一类」。装饰器包在传输层，与整段那条同一口径。
        let loop = AgentLoop(client: OpenAICompatibleStreamingClient(
            transport: EgressRecordingStreamingTransport(
                origin: "智能体 · 对话循环",
                wrapped: URLSessionStreamingTransport()
            )
        ),
                             dispatcher: dispatcher,
                             registry: whitelisted.registry,
                             // `FR-AI-17` 会话持久化：每跳落一份 `.jsonl`（与其余本机数据同一处，不另开文件体系）。
                             sessionStore: AgentSessionStore(directory: AgentSessionStore.defaultDirectory),
                             // `NFR-ALL-GATE-AI-007` ③「不出现第二套实现」：审计口走**本类唯一那个取用点**
                             // （`agentAuditLog` = override ?? shared），不在这里另写一次 `.shared` 直取。
                             // 两处取用同一个对象在生产里看不出差别，但探针把审计指到临时目录时，
                             // 循环那几跳会**写进用户的真审计**（`agent-audit.jsonl`）—— 那正是这条判据要防的形状。
                             audit: agentAuditLog,
                             observer: observer,
                             // `FR-AGT-UX-CONV-007` 中途干预：给循环一个**干预信箱** ——
                             // 斜杠 `/steer` 往这里塞 `redirect`，循环在每跳边界取（当前步做完生效，
                             // 不清空已产生的中间结果）。此前只有 Core 有信箱、宿主没接 ⇒ `/steer` 无处可插。
                             interventionInbox: AgentInterventionInbox(),
                             // `NFR-AI-08` ⑤ 检查点：**这一条此前只有存储半、宿主没接** —— 现在接上。
                             // 落点键由 `AgentTurnPlanner` 按「哪一轮提问」给（见 `context.checkpointScopeID`），
                             // 所以同一个会话里换一个提问就不会接上一个问题的检查点。
                             checkpointStore: AgentCheckpointStore(directory: AgentCheckpointStore.defaultDirectory),
                             checkpointEvery: 2,
                             // `NFR-AI-08` ③ 压缩：超预算才动手，界面上那一行读数就是它报出来的。
                             // 阈值是**参数**（契约只钉「有损但可数可报」）—— 24k 字符 ≈ 6k token，远小于常见窗口，
                             // 留出工具返回与模型输出的余量。
                             compressionBudget: AgentContextCompressionBudget(),
                             // `FR-AI-31` ② 完成判据：模型说「完成」时按**当次工具证据 + 盘上现状**复核，
                             // 拿不出就如实说「未验证」。复核要读盘 ⇒ 给它工作区根（相对路径都相对它）。
                             completionVerifier: AgentCompletionVerifier(workspaceRoot: workspaceRoot),
                             // `FR-AGT-LINK-EXT-003` ⑤ 调用点：插件目录里声明的策略钩子
                             // 在**每次工具调用之前**求值，只能往严重一侧走（转待批 / 直接拒）。
                             // 目录里没有插件 ⇒ 没有钩子 ⇒ 与旧行为逐字一致；清单写坏的那几份
                             // 不参与判定，但会在面板上逐条点名（`agentExtensionProblems`）。
                             policyHooks: AgentExtensionPolicySource(desk: extensionLoad.desk),
                             // `FR-AGT-OPS-OBS-002` 的「审批策略可配置」：基线从运行策略面板那一格来
                             // （`allow` / `ask` / `deny`），**每轮开跑重新读一次快照** ⇒ 改完下一轮就生效。
                             // 钩子只能在这条基线之上收紧；基线是 `allow` 且没装插件时与旧行为逐字一致。
                             policyBaseline: agentRuntimeConfig.snapshot.approvalPolicy,
                             // `NFR-AI-04` 配额：**对话这条路上此前根本没接**（`AgentQuota` 只接在
                             // 自然语言生成 SQL 那条路上）⇒ 长跑时会把配额悄悄烧掉。现在每跳发送前判定，
                             // 账本由 `AppState.agentQuotaLedger` 跨轮累计（跑完回写，见 `finish`），
                             // 且**跨重启**（判据 ③）：开跑前先读盘拿回上一次的用量。
                             quota: agentConfiguration.quota,
                             quotaLedger: agentQuotaLedgerForNextCall(),
                             // `FR-AI-31` ③ 长跑监控：空转 / 反复重试 / 预算将尽各出一条可读告警；
                             // 「卡住」那一档由界面看门狗按秒判（循环卡在 await 里喊不出来），
                             // 两边共用 `AgentRunMonitor.stallAlert` 这一条判定。
                             monitor: AgentRunMonitor(),
                             // `FR-AGT-TOOL-SYS-002` 的**接线面**：给了策略，循环才认领
                             // `dispatch_subtasks`（并发上限只从这份快照的
                             // `maxConcurrentSubtasks` 来；每轮开跑重读 ⇒ 面板改完下一轮生效）。
                             subagentPolicy: AgentSubagentPolicy(snapshot: runtimePolicy))
        var context = AgentLoopContext(systemPrompt: systemPrompt, userPrompt: promptWithNotes,
                                       baseRequest: request, sessionID: sessionID, workspace: workspacePath,
                                       checkpointScopeID: checkpointScopeID)
        // 多轮：把这一段会话里已经说过的话带上（`FR-AI-17` 续聊）。空数组 = 单轮，行为不变。
        context.priorTurns = history
        // 审批决议：`run_command` / `write_file` 这类要人点头的工具，循环拿着单子来这里等
        // 「行 / 不行」。没有这条，人点了批准也回不到循环里 —— 卡片一遍遍被重新要，命令永不执行。
        context.approvalDecision = { [weak self] request in
            guard let self else { return false }
            // 会话 id 一起带上：会话级授权只认**同一个会话**（换会话 ⇒ 重新问，§3.36 ②）。
            return await self.awaitAgentApproval(request, sessionID: sessionID)
        }
        return (loop, context)
    }

    /// 循环来这里等一个决定。**超时就按「不行」**（`AgentApprovalDecision.timeout`）——
    /// 挂死人比误拒更糟：挂住的那一轮会把步数和令牌都耗在原地。
    ///
    /// 三档授权（§3.36）在这里落地：**先看账，再问人**。账上有（同一会话的会话级 / 全局级，
    /// 且不是不可逆动作）就直接放行；没有就照旧问，问完按人选的那一档记账。
    func awaitAgentApproval(_ request: AgentApprovalRequest, sessionID: String) async -> Bool {
        let scope = request.approvalScope
        // ① 已记过的授权 ⇒ 不再问人（危险面在 `isGranted` 里就被挡下：不可逆的一律照样问）。
        if agentApprovalGrantStore.isGranted(scope, hazard: request.hazard, sessionID: sessionID) {
            StartupLog.write("已授权：\(request.toolName) 作用域=\(scope.value) ⇒ 直接放行")
            return true
        }
        // ② 批准先到（卡片先推给界面、人先点了）⇒ 立刻兑现，不进等待队列。
        if let tier = agentPendingGrants.removeValue(forKey: request.fingerprint) {
            StartupLog.write("审批已先行：\(request.toolName) 作用域=\(scope.value) 档=\(tier.rawValue) ⇒ 批准")
            rememberAgentApprovalGrant(request, tier: tier, sessionID: sessionID)
            return true
        }
        StartupLog.write("等审批：\(request.toolName) 作用域=\(scope.value)")
        let decided = await withTaskGroup(of: Bool?.self) { group -> Bool? in
            group.addTask { [weak self] in
                await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
                    Task { @MainActor in
                        self?.agentApprovalWaiters[request.fingerprint, default: []].append(cont)
                    }
                }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(Self.agentApprovalTimeout * 1_000_000_000))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        guard let decided else {
            agentDecisionTiers.removeValue(forKey: request.fingerprint)
            StartupLog.write("审批超时：\(request.toolName) 作用域=\(scope.value) ⇒ 按拒绝处理")
            resolveAgentApproval(fingerprint: request.fingerprint, granted: false)
            return false
        }
        // 档位由界面随决议一起给（`resolveAgentApproval`）；缺省 = 仅这一次（不记账）。
        let tier = agentDecisionTiers.removeValue(forKey: request.fingerprint) ?? .once
        StartupLog.write("审批决议：\(request.toolName) 作用域=\(scope.value) ⇒ \(decided ? "批准" : "拒绝") · 档=\(tier.rawValue)")
        if decided { rememberAgentApprovalGrant(request, tier: tier, sessionID: sessionID) }
        return decided
    }

    /// 按人选的那一档记账。`once` / 危险面 ⇒ **什么都不记**（`remember` 返回 `nil`，不是失败）。
    @discardableResult
    func rememberAgentApprovalGrant(_ request: AgentApprovalRequest, tier: AgentApprovalTier,
                                    sessionID: String) -> AgentApprovalGrant? {
        do {
            let grant = try agentApprovalGrantStore.remember(request.approvalScope, tier: tier,
                                                             hazard: request.hazard, sessionID: sessionID)
            if grant != nil { refreshAgentApprovalGrants() }
            return grant
        } catch {
            // 落盘失败**不许假装记下了**：那会让用户以为「以后不问了」，实际每次都问。
            agentAuditError = L(.agentApprovalGrantSaveFailed, ErrorPresenter.message(for: error))
            refreshAgentApprovalGrants()
            return nil
        }
    }

    /// 把账投影给界面（设置里那一份可撤销清单）。
    func refreshAgentApprovalGrants() {
        agentApprovalGrants = agentApprovalGrantStore.grants
    }

    /// 设置面板打开时读一次（盘上那份全局授权跨重启，进程里这份一开始是空投影）。
    func loadAgentApprovalGrants() { refreshAgentApprovalGrants() }

    /// 逐条撤销（§3.36 ④）：撤掉之后**立即**恢复询问。
    func revokeAgentApprovalGrant(id: String) {
        do {
            try agentApprovalGrantStore.revoke(id: id)
            agentAuditMessage = L(.agentApprovalGrantRevoked)
        } catch {
            agentAuditError = L(.agentApprovalGrantSaveFailed, ErrorPresenter.message(for: error))
        }
        refreshAgentApprovalGrants()
    }

    /// 全部撤销。
    func revokeAllAgentApprovalGrants() {
        do {
            try agentApprovalGrantStore.revokeAll()
            agentAuditMessage = L(.agentApprovalGrantRevoked)
        } catch {
            agentAuditError = L(.agentApprovalGrantSaveFailed, ErrorPresenter.message(for: error))
        }
        refreshAgentApprovalGrants()
    }

    /// 会话结束（换会话 / 关掉这一轮对话）：会话级授权整批失效，全局级不动。
    func endAgentApprovalSession(_ sessionID: String) {
        agentApprovalGrantStore.endSession(sessionID: sessionID)
        refreshAgentApprovalGrants()
    }

    /// 界面点了「批准 / 拒绝」⇒ 唤醒正在等的循环。没有等待者（例如重放旧卡片）就什么都不做。
    ///
    /// `tier` 是**批准那一刻**人选的档（§3.36）：只影响「以后还问不问」，不改变「这一次批不批」——
    /// 拒绝时它一律不看。
    func resolveAgentApproval(fingerprint: String?, granted: Bool, tier: AgentApprovalTier = .once) {
        guard let fingerprint, !fingerprint.isEmpty else { return }
        if granted { agentDecisionTiers[fingerprint] = tier }
        if agentApprovalWaiters[fingerprint] == nil {
            StartupLog.write("决议无等待者：\(fingerprint.prefix(8))（走旧兑现路径）")
        }
        for cont in agentApprovalWaiters.removeValue(forKey: fingerprint) ?? [] {
            cont.resume(returning: granted)
        }
    }

    /// `query_db` 的宿主实现（`FR-AI-20` ①）：对着**当前选中连接**跑一次 SQL，
    /// 只回**结构化结果**（列名 / 影响行数 / 语句类型）—— **行数据在这里就地丢弃**（A 口径）。
    ///
    /// 两条既有纪律照旧：
    /// · 计数走 `AffectedRowsTally`（**全工程唯一计数入口**，R-32）—— 不在这里自己 `switch` 累加；
    /// · 起服务走既有的 `ensureService`（与手工执行同一条路），不另开一个连接。
    func runAgentDatabaseQuery(_ sql: String) async throws -> AgentQueryExecution {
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
                                               statementKind: Self.statementKind(of: sql))
                }
            default:
                tally.absorb(event)
            }
        }
        return AgentQueryExecution(columns: columns,
                                   affectedRows: tally.total,
                                   statementKind: Self.statementKind(of: sql))
    }

    /// 兑现一次已批准的写（`FR-AI-23` ④：批准之后才应用）。
    ///
    /// `FR-AI-25` ⑤ 的两半都在这一段里：
    /// · **落到编辑器缓冲区**：写盘之后，若这份文件正开在某个页签且**没有未保存改动**，
    ///   立刻把新正文推进缓冲区（不用等文件监听那一拍）；有未保存改动 ⇒ 缓冲区不动，
    ///   交给既有的「磁盘已改」提示（`reloadTab(force: false)` 的老口径，站人这一边）。
    /// · **留下可撤销的原文**：写之前把 `before` 读下来记账 —— 账记在**写成功之后**，
    ///   写失败就不该留下一条「能撤销」的空账。
    func applyAgentChatApproval(card: AgentToolCard, workspacePath: String,
                                tier: AgentApprovalTier = .once) async -> AgentChatModel.ApplyResult {
        StartupLog.write("批准兑现：\(card.name) 指纹=\(card.approvalFingerprint?.prefix(8) ?? "nil") 档=\(tier.rawValue)")
        // **执行口只有一处：循环**。这里只负责「把批准送到循环手上」：
        // · 循环正在等 ⇒ 当场唤醒，它就地重派；
        // · 循环还没开始等（几毫秒的时序差）⇒ 先记账，它来等的时候立刻兑现。
        // 以前这里也自己执行一遍，于是「循环重发 + 这侧执行」两条路各跑一次，还互相覆盖。
        if let fingerprint = card.approvalFingerprint, !fingerprint.isEmpty {
            if agentApprovalWaiters[fingerprint] != nil {
                resolveAgentApproval(fingerprint: fingerprint, granted: true, tier: tier)
            } else {
                agentPendingGrants[fingerprint] = tier
                StartupLog.write("批准先到：\(card.name) 指纹=\(fingerprint.prefix(8)) 档=\(tier.rawValue) ⇒ 已记账，等循环来取")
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
        StartupLog.write("兑换命令：cmd=\(arguments["command"] ?? "") 指纹=\(fingerprint.prefix(8)) readOnly=\(agentGuardPolicy.readOnly)")
        let commandOutcome = await tools.runCommand(arguments["command"] ?? "",
                                              tool: definition,
                                              guardPolicy: agentGuardPolicy,
                                              fingerprint: fingerprint,
                                              granted: [fingerprint],
                                              runner: AgentLocalCommandRunner(shell: agentShell(for: workspacePath)))
        StartupLog.write("兑换命令结局：\(String(describing: commandOutcome).prefix(80))")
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
    func undoAgentChatApproval(card: AgentToolCard, workspacePath: String) async -> AgentChatModel.UndoResult {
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
    func revertAgentBatch(workspacePath: String) async -> AgentChatModel.UndoResult {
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
    func redoAgentBatchRevert(workspacePath: String) async -> AgentChatModel.UndoResult {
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
    func syncAgentBatchRevertState(lastFailure: String? = nil) {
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
    func runAgentBatch(_ snapshots: [AgentWriteSnapshot],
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
    func agentBatchReader(root: URL) -> (String) -> String? {
        { path in
            guard case .inside(let url) = AgentWorkspaceSandbox.resolve(path, in: root) else { return nil }
            return try? String(contentsOf: url, encoding: .utf8)
        }
    }

    /// 保存只读模式与白名单（复用配置持久化，不另开一份存储）。
    @discardableResult
    func saveAgentGuardPolicy(_ policy: AgentGuardPolicy) async -> Bool {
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
    func refreshAgentAudit() async {
        isAgentAuditLoading = true
        defer { isAgentAuditLoading = false }
        do {
            agentAuditRecords = try await agentAuditLog.entries()
            pendingAgentApprovals = AgentApproval.pending(from: agentAuditRecords)
            agentAuditError = nil
        } catch {
            agentAuditError = L(.agentAuditLoadFailed, ErrorPresenter.message(for: error))
        }
    }

    /// 清空本地审计记录（界面必须二次确认后才会调用）。
    func clearAgentAudit() async {
        do {
            try await agentAuditLog.removeAll()
            agentAuditRecords = []
            agentAuditError = nil
            agentAuditMessage = L(.agentAuditCleared)
        } catch {
            agentAuditError = L(.agentAuditLoadFailed, ErrorPresenter.message(for: error))
        }
    }

    func exportAgentAudit(format: AgentAuditExportFormat) async -> Bool {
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
            agentAuditError = L(.agentAuditExportFailed, ErrorPresenter.message(for: error))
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
    func submitAgentAction(_ sql: String) async -> AgentActionSubmission {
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
            language: LocalizationManager.shared.effectiveLanguage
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
    func estimateAgentPlanRows(for sql: String) async -> AgentPlanRows.Estimate {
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
    func approveAgentAction(id: UUID, note: String? = nil, tier: AgentApprovalTier = .once) async {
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
    static func agentApprovalRequest(for record: AgentActionRecord) -> AgentApprovalRequest? {
        guard let tool = AgentToolRegistry.standard.definition(for: .queryDatabase) else { return nil }
        let material = [tool.name, record.sql, record.database ?? ""].joined(separator: "|")
        return AgentApprovalRequest(toolName: tool.name,
                                    fingerprint: AgentFingerprint.hash(material),
                                    payload: record.sql,
                                    scope: AgentApprovalScope.argumentDigest(material),
                                    hazard: AgentApprovalHazardRules.sql(record.sql))
    }

    /// 拒绝一条待审批动作：**不执行**，留痕。
    func rejectAgentAction(id: UUID, note: String? = nil) async {
        await decideAgentAction(id: id, approve: false, note: note)
    }

    /// 重新弹出某条待审批动作的审批单（面板里点「查看…」）。
    func presentAgentApproval(_ approval: AgentApproval) {
        guard approval.awaitsHumanDecision else { return }
        agentApprovalRequest = approval
    }

    /// 关掉审批单但不做决定：动作**留在待审批队列里**，关窗不等于批准。
    func dismissAgentApprovalSheet() {
        agentApprovalRequest = nil
    }

    /// 追加一条审计记录：先落到内存（面板立刻看得见），再追加到 JSONL。
    /// 写盘失败必须说出来 —— 审计写不进去是安全问题，不能静默吞掉。
    func appendAgentAudit(_ record: AgentActionRecord) async {
        agentAuditRecords.append(record)
        do {
            try await agentAuditLog.append(record)
        } catch {
            agentAuditError = L(.agentAuditLoadFailed, ErrorPresenter.message(for: error))
        }
    }

    /// 斜杠命令那一行审计的落点（与工具 / 模型调用走**同一条**追加通道）。
    func recordAgentSlashAudit(_ record: AgentActionRecord) async {
        await appendAgentAudit(record)
    }

    /// 一条**已批准**的配置变更真的落地。
    ///
    /// 本版只接得了 `/theme` —— 外观偏好已经是本进程的配置真值源（`appearanceMode`，
    /// 改完立即生效并落 `UserDefaults`）。`/model` 还没接：模型名归智能体设置面板
    /// （`FR-AGT-OPS-OBS-002` 那条「设置面板接线」），本函数**如实返回 `false`**，
    /// 由界面说「已批准但没有落地入口」—— 不假装改过。
    func applyAgentSlashConfigChange(kind: AgentSlashCommandKind, argument: String) -> Bool {
        switch kind {
        case .theme:
            guard let preference = AgentSlashThemeArgument.preference(from: argument) else { return false }
            appearanceMode = preference
            return true
        case .model, .help, .clear, .compact, .search, .stop, .steer, .queue:
            return false
        }
    }

    /// 审批决策：状态机流转 → （批准时）执行 → 追加终态记录。
    func decideAgentAction(id: UUID, approve: Bool, note: String?) async {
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
            agentAuditError = ErrorPresenter.message(for: error)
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
                let message = L(.agentAuditLoadFailed, ErrorPresenter.message(for: error))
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
                let message = ErrorPresenter.message(for: error)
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
    func executeApprovedAgentAction(_ sql: String) async throws -> Int? {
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
    func agentSchemaSummaryWithTimeout(seconds: UInt64 = 3) async -> AgentSQLGenerator.SchemaSummary? {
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

    func agentSchemaSummary(includeTableList: Bool) async throws -> AgentSQLGenerator.SchemaSummary {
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
    func agentColumnSpecs(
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

    /// 读一次盘（幂等）。**每次发请求之前都要走一遍** —— 所有调用路径共用这一个读数，
    /// 免得「对话记了、生成 SQL 没记」这类分叉再次出现。
    @discardableResult
    func loadAgentQuotaLedgerIfNeeded() -> AgentQuotaLedger {
        guard !agentQuotaLedgerLoaded else { return agentQuotaLedger }
        agentQuotaLedgerLoaded = true
        let reading = agentQuotaLedgerStore.load()
        agentQuotaLedger = reading.ledger
        agentQuotaLedgerDegraded = reading.degraded
        return agentQuotaLedger
    }

    /// 本次调用该带上的账本（读盘幂等后的那一份）。
    func agentQuotaLedgerForNextCall() -> AgentQuotaLedger {
        loadAgentQuotaLedgerIfNeeded()
    }

    /// 记账：内存 + 盘上一起更新。写不进去只标降级 —— 记账是旁路，不能把这一轮跑失败。
    func recordAgentQuota(_ ledger: AgentQuotaLedger) {
        agentQuotaLedger = ledger
        if !agentQuotaLedgerStore.save(ledger) {
            agentQuotaLedgerDegraded = true
        }
    }

    /// **对话那条路的配额回写**（`NFR-AI-04` + `FR-AGT-AI-004` ③）：一轮跑完把账本交回来。
    ///
    /// 不接这一步 ⇒ 每轮都从同一个旧账本起算，「调用次数 / 累计 token」两个上限在真实路径上
    /// 仍然永远不会触发（v3.88 修掉的那条第 1 项缺口在对话侧原样复发）。
    func recordAgentChatQuota(_ ledger: AgentQuotaLedger) {
        recordAgentQuota(ledger)
    }

    /// 清零（面板上那一枚「重置用量」的落点）。
    ///
    /// 为什么要有：账本跨重启累计以后，上限一旦用满就是**永久**的 —— 没有清零入口时，
    /// 用户只能改上限或删文件，等于让「配额」变成一条死路。真删文件，不写一份 0。
    func resetAgentQuotaUsage() {
        agentQuotaLedgerLoaded = true
        agentQuotaLedger = .empty
        agentQuotaLedgerDegraded = !agentQuotaLedgerStore.reset()
    }

    /// 面板读数：已用多少（次数 / token）+ 当前上限 + 账本是否降级。
    func agentQuotaUsageReading() -> (ledger: AgentQuotaLedger, degraded: Bool) {
        loadAgentQuotaLedgerIfNeeded()
        return (agentQuotaLedger, agentQuotaLedgerDegraded)
    }

    /// 扫一遍插件目录：装上 / 没装上 / 目录不存在 三种情形都归口到这里。
    func rescanAgentExtensions() {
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
    func uninstallAgentExtension(pluginID: String) {
        var desk = agentExtensionDesk
        let receipt = desk.uninstall(pluginID: pluginID)
        agentExtensionDesk = desk
        agentExtensionLastUninstall = receipt
    }

    /// 读一次盘（幂等；面板打开、建循环前都会调）。
    func loadAgentRuntimeConfigIfNeeded() {
        guard !agentRuntimeConfigLoaded else { return }
        agentRuntimeConfigLoaded = true
        let loaded = agentRuntimeConfigFile.load()
        agentRuntimeConfig = loaded.store
        agentRuntimeConfigState = loaded.state
    }

    /// 面板上按一次「保存策略」：差异 → 原子校验 → 落盘 → 换内存那份。
    ///
    /// 顺序是刻意的：**先校验通过再写盘**（写盘成功但校验失败等于把非法配置留在盘上）。
    func saveAgentRuntimeConfig(draft: AgentRuntimeConfigDraft, reason: String) -> AgentRuntimeConfigSaveResult {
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
            return .rejected(AgentConfigRejectionText.line(for: error))
        } catch {
            return .rejected(ErrorPresenter.message(for: error))
        }
    }

    /// 开跑前问一次：今天的额度还剩多少（配额为 0 或已用满 ⇒ 拦住）。
    func agentDailyQuotaVerdict() -> AgentDailyUsageLedger.Verdict {
        loadAgentRuntimeConfigIfNeeded()
        return agentDailyUsageLedger.verdict(quota: agentRuntimeConfig.snapshot.dailyTokenQuota)
    }

    /// 一轮跑完记当日用量（记账是旁路：写不进去不影响这一轮的结果）。
    func recordAgentDailyTokens(_ tokens: Int) {
        guard tokens > 0 else { return }
        _ = agentDailyUsageLedger.record(tokens: tokens)
    }

    /// 今日用量读数（面板那一行「今日已用 N / M」）。
    func agentDailyTokenReading() -> (used: Int, quota: Int, degraded: Bool) {
        loadAgentRuntimeConfigIfNeeded()
        let reading = agentDailyUsageLedger.reading()
        return (reading.tokens, agentRuntimeConfig.snapshot.dailyTokenQuota, reading.degraded)
    }

    /// 读一次盘（幂等；面板打开与对话页首次出现时都会调）。
    func loadAgentDisplayPreferencesIfNeeded() {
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
    func setAgentDisplay(key: AgentDisplayKey, value: String) -> AgentDisplaySaveResult {
        loadAgentDisplayPreferencesIfNeeded()
        var next = agentDisplayPreferences
        do {
            try next.apply(key: key.rawValue, value: value)
        } catch let error as AgentDisplayError {
            return .rejected(AgentDisplayRejectionText.line(for: error,
                                                            language: LocalizationManager.shared.effectiveLanguage))
        } catch {
            return .rejected(ErrorPresenter.message(for: error))
        }
        do {
            try agentDisplayPreferencesFile.save(next)
            agentDisplayPreferences = next
            agentDisplayPreferencesState = .loaded
            return .saved
        } catch {
            // 写不进去就**不换内存那份**：界面看到的必须与盘上一致，
            // 否则「重启后保持」这条会变成「这次看着生效了、下次没了」。
            return .rejected(ErrorPresenter.message(for: error))
        }
    }

    /// 把九项一次恢复到契约默认（面板上「恢复默认」那一下）。
    func resetAgentDisplayPreferences() -> AgentDisplaySaveResult {
        loadAgentDisplayPreferencesIfNeeded()
        do {
            try agentDisplayPreferencesFile.save(.contractDefaults)
            agentDisplayPreferences = .contractDefaults
            agentDisplayPreferencesState = .loaded
            return .saved
        } catch {
            return .rejected(ErrorPresenter.message(for: error))
        }
    }

    /// 走完整条「自然语言 → SQL」通道；产物是文本，**不会被自动执行**（FR-AI-02）。
    func generateAgentSQL(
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
                detail: ErrorPresenter.message(for: error)
            )
            throw error
        }
    }

    /// 模型调用留痕（NFR-AI-03：模型 / 请求摘要 / 耗时 / 结果状态）。
    ///
    /// 用的是与动作提交同一份审计日志与同一个上下文（连接 / 库 / 模型，**不含口令**），
    /// 所以导出、筛选、清空、脱敏全都自动生效，不需要为「模型调用」另开一条存储。
    func recordAgentModelCall(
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
    func testAgentProfileConnection(_ draft: AgentProfile,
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
    func agentModelCandidates(for draft: AgentProfile,
                              apiKeyOverride: String? = nil) async -> AgentModelListOutcome {
        let typed = apiKeyOverride?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let key = typed.isEmpty ? storedAgentKey(for: draft) : typed
        return await AgentModelListProbe.run(
            profile: draft,
            apiKey: key,
            transport: EgressRecordingTransport(origin: "智能体 · 模型清单", wrapped: URLSessionTransport())
        )
    }

    /// 启动 App 侧调度 tick（幂等；窗口出现时调一次）。判定是纯时间计算（Core），这里只负责「隔一会儿问一次」。
    func startAgentScheduleTicker() {
        guard agentScheduleTicker == nil else { return }
        agentScheduleTicker = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tickAgentSchedules()
                try? await Task.sleep(for: AppState.agentScheduleTickInterval)
            }
        }
    }

    func stopAgentScheduleTicker() {
        agentScheduleTicker?.cancel()
        agentScheduleTicker = nil
    }

    /// 读条目与历史（打开面板 / 起 tick 前各一次）。
    func loadAgentSchedules() async {
        do {
            agentSchedules = try await agentScheduleStore.entries()
            agentScheduleRuns = try await agentScheduleStore.runs()
        } catch {
            agentSchedules = []
            agentScheduleRuns = []
        }
        refreshAgentScheduleDecisions()
    }

    func saveAgentSchedule(_ entry: AgentScheduleEntry) async {
        _ = try? await agentScheduleStore.save(entry)
        await loadAgentSchedules()
    }

    func setAgentScheduleEnabled(_ isEnabled: Bool, id: UUID) async {
        _ = try? await agentScheduleStore.setEnabled(isEnabled, id: id)
        await loadAgentSchedules()
    }

    func deleteAgentSchedule(id: UUID) async {
        try? await agentScheduleStore.delete(id: id)
        if agentScheduleMissedEntryID == id { agentScheduleMissedEntryID = nil }
        await loadAgentSchedules()
    }

    /// 最近一次**成功**触发的时刻 —— 判定与「下次执行」都用它（不另存一份）。
    func agentScheduleLastSuccessfulRun(for entryID: UUID) -> Date? {
        AgentScheduleLedger(records: agentScheduleRuns).lastSuccessfulRun(for: entryID)
    }

    /// 最近一次留痕（列表行那一句「最近一跑」用）。
    func agentScheduleLatestRun(for entryID: UUID) -> AgentScheduleRunRecord? {
        agentScheduleRuns.last { $0.entryID == entryID }
    }

    /// 某条目当前的判定；没 tick 过时给一个即时判定（不写状态）。
    func agentScheduleDecision(for entry: AgentScheduleEntry, now: Date = Date()) -> ScheduleDecision {
        agentScheduleDecisions[entry.id]
            ?? AgentSchedulePlanner.decision(
                for: entry,
                now: now,
                lastRun: agentScheduleLastSuccessfulRun(for: entry.id),
                grace: Self.agentScheduleGrace
            )
    }

    func refreshAgentScheduleDecisions() {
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
    func runMissedAgentScheduleNow() async {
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

    func dismissAgentScheduleMissed() {
        // 只把提示收起来（同一计划时刻仍不补跑：`agentScheduleLastAttempts` 已经把它钉住）。
        if let entryID = agentScheduleMissedEntryID {
            if let decision = agentScheduleDecisions[entryID], case .missed(let plannedAt, _) = decision {
                agentScheduleLastAttempts[entryID] = plannedAt
            }
        }
        agentScheduleMissedEntryID = nil
    }

    /// 走一次调度判定：到点的起会话、错过的摆提示（**默认不补跑**）、停用与未到的一律不动（④）。
    func tickAgentSchedules() async {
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
    func applyAgentSchedulePlan(_ plan: AgentScheduleRunPlan, entry: AgentScheduleEntry) async {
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

    func openMCPApprovals() {
        mcpApprovalMessage = nil
        refreshMCPApprovals()
        isMCPApprovalPresented = true
        startMCPApprovalWatching()
    }

    func closeMCPApprovals() {
        mcpApprovalWatcher?.cancel()
        mcpApprovalWatcher = nil
        isMCPApprovalPresented = false
    }

    /// 轮询队列：外部调用可能在我们看别处时进来（**界面上要能"冒出来"**，
    /// 否则用户永远不知道有人在等审批）。
    func startMCPApprovalWatching() {
        mcpApprovalWatcher?.cancel()
        mcpApprovalWatcher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard let self, !Task.isCancelled else { return }
                await MainActor.run { self.refreshMCPApprovals() }
            }
        }
    }

    func refreshMCPApprovals() {
        let store = mcpApprovalStore
        do {
            mcpPendingApprovals = try store.pending()
            mcpApprovalBadLines = store.malformedLineCount()
        } catch {
            mcpApprovalMessage = error.localizedDescription
        }
    }

    /// 写一条决定（批准只对**这一次**有效 —— 判据在 Core，界面不改判据）。
    func decideMCPApproval(requestID: String, approved: Bool) {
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

import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers
import DoyahCore
import DoyahPlatform
import DoyahQueryCore

// IM 通道：凭据 / 设置 / token 与网关 / 连接 / 测试 / 配置读入

extension AgentFeature {

    /// 当前该用哪门语言回话：学到的优先，没学到退界面语言。
    public func agentIMReplyLanguage() -> AppLanguage {
        agentIMUserLanguage.resolved(fallback: agentIMLanguage)
    }

    /// 保存 Tavily key：只进文件、只回一句「已配置 / 长度 / 尾 4 位」。
    public func saveAgentWebSearchKey(_ key: String) -> String {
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
    public func loadAgentConfiguration() async {
        do {
            agentConfiguration = try await agentConfigurationStore.load()
        } catch {
            agentConfiguration = .default
            statusMessage = L(.agentSaveFailed, failureText(error))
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
    public func refreshAgentIMCredentials() {
        // 凭据/配置面刷新完 ⇒ 常驻口径必须重算：状态项建不建取决于「通道配没配」，
        // 而这份数据是**异步/晚于** `install` 就绪的 —— 少了这一跳，菜单栏图标能不能出现就成了时序运气
        // （2026-12-02 实测：同一份二进制，一次启动有图标、下一次没有）。
        defer { NotificationCenter.default.post(name: residencyInputsChanged, object: nil) }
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
    public func saveAgentIMCredentials(appID: String, secret: String?, clearFirst: Bool = false) -> Bool {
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
                for: problem, language: agentIMLanguage)
            return false
        } catch {
            errorMessage = L(.agentSaveFailed, failureText(error))
            return false
        }
    }

    /// 存配置面（环境 / 自建中继 / 开关）。校验失败时**什么都不落盘**，原因写进 `errorMessage`。
    ///
    /// ★0 之后这里不再有「网关端点」与「机器人标识」：地址由程序自己取（`AgentIMQQProvisioner`）。
    /// 环境或中继地址**变了就断开**：留着连接 = 面板显示「已连接」而实际连的是上一个环境 ——
    /// 最坏的一种假绿。
    @discardableResult
    public func saveAgentIMSettings(environment: AgentIMQQEnvironment?,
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
            errorMessage = L(.agentSaveFailed, failureText(error))
            return false
        }
    }

    /// 取一把能用的 token：还新鲜就复用，快到期才换，同时来的调用共用一次请求（`AgentIMQQTokenVault`）。
    public func fetchAgentIMQQToken() async throws -> AgentIMQQToken {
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
    public func provisionAgentIM() async throws -> AgentIMQQProvisioning {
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
    public func recordAgentIMProvisioning(_ provisioning: AgentIMQQProvisioning) {
        agentIMTokenPreview = provisioning.token.redactedPreview
        agentIMGatewayLine = AgentIMQQProvisionText.gatewayLine(for: provisioning.gateway,
                                                               language: agentIMLanguage)
    }

    /// 官方握手口径：头与 Identify 都**现取** token（到期前换；换不到就用手上那把再试一次）。
    public func makeAgentIMQQHandshake(fallbackToken: AgentIMQQToken) -> AgentIMGatewayHandshake {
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
    public func startAgentIMFileInboxIfConfigured() {
        guard let path = ProcessInfo.processInfo.environment["DOYAH_IM_FILE_INBOX"], !path.isEmpty else {
            return
        }
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        imFileInbox = AgentIMFileInbox(url: url)
        startupLog("IM 自测通道：监听 \(url.path)", important: true)
        let timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pumpAgentIMFileInbox() }
        }
        imFileInboxTimer = timer
    }

    public func pumpAgentIMFileInbox() {
        guard var inbox = imFileInbox else { return }
        let frames = inbox.drain()
        let malformed = inbox.malformedCount
        imFileInbox = inbox
        if malformed > 0 {
            startupLog("IM 自测通道：\(malformed) 行解不出来（已跳过）")
        }
        for frame in frames {
            if case .message = frame {
                acceptAgentIMInbound(frame)
            }
        }
    }

    public func startAgentIMIfConfigured() {
        guard agentIMSettings.receiveTasks else {
            startupLog("IM 启动：接收任务关着，不自动连")
            return
        }
        guard agentIMReadiness.isReady else {
            startupLog("IM 启动：凭据不齐（\(AgentIMStatusText.fieldList(agentIMReadiness.missing, language: agentIMLanguage))），不自动连")
            return
        }
        startupLog("IM 启动：自动连接")
        connectAgentIM()
    }

    public func connectAgentIM() {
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
                startupLog("IM 建连失败（取 token / 地址那一档）：\(self.agentIMProbeLine)")
            } catch {
                self.agentIMProbeLine = L(.agentIMTestOpenFailed)
                self.agentIMConnectionState = .stopped(reason: "connectFailed")
                startupLog("IM 建连失败（其它）：\(error)")
            }
        }
    }

    /// 真正把传输层建起来（**官方路径走 token 头 + Identify；自建中继沿用 HMAC 头 + 本侧 ping**）。
    public func startAgentIMTransport(with provisioning: AgentIMQQProvisioning) {
        let usesRelay = !agentIMSettings.relayURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let secret = ((try? agentIMCredentialStore.secret(for: .qq)) ?? nil) ?? ""
        let transport = AgentIMTransport(
            config: AgentIMTransportConfig(gatewayURL: provisioning.gateway.url),
            signer: AgentIMGatewaySigner(appID: agentIMAppID, secret: secret),
            makeSocket: AgentIMSocketFactories.webSocket(),
            handshake: usesRelay ? nil : makeAgentIMQQHandshake(fallbackToken: provisioning.token),
            log: { [weak self] line in self?.startupLog(line) })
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
                    self.startupLog("IM 状态：\(state)")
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
    public func disconnectAgentIM(reason: String = "stopped") {
        guard let transport = agentIMTransport else { return }
        agentIMTransport = nil
        // 断开就把 token 作废：下一次连接必须按**当前**配置重新取（否则会拿着上一个环境的 token 去连）。
        Task { await agentIMTokenVault.reset() }
        Task { await transport.stop(reason: reason) }
    }

    /// 测试连接：**先取 token 与地址**（取不到就报那一档），再真发一帧看网关答不答。
    ///
    /// 只判 `open` 成功 = 把「握手口径错」画成通；官方路径的第一帧是 Identify（不是 ping）。
    public func testAgentIMConnection() async -> String {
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
}

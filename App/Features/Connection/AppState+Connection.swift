import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers
import DoyahCore
import DoyahPlatform

// MARK: - 连接

/// 连接族（17 个函数）：连接配置 / 口令 / SSH 隧道 / 保活。
/// 视图面散在 21 个文件里，所以这一族只搬函数；状态搬迁留到最后一批（改动面最大、收益最小）。
extension AppState {

    /// 这一组现在是不是折叠的。
    func isConnectionGroupCollapsed(_ group: String) -> Bool {
        collapsedConnectionGroups.contains(group)
    }

    /// 折叠 / 展开一个分组。**写入口只有这一个**（集合本身是 `internal(set)`）——
    /// 视图、快捷键、命令面板要改都走它，免得几条路各写一份判断、口径再分叉。
    func setConnectionGroup(_ group: String, collapsed: Bool) {
        if collapsed {
            collapsedConnectionGroups.insert(group)
        } else {
            collapsedConnectionGroups.remove(group)
        }
    }

    /// 一次心跳检查（可单测地暴露出来：判定全在 Core 的纯函数里）。
    func keepAliveTick(now: Date = Date()) async {
        let policy = keepAlivePolicy
        guard policy.isEnabled else { return }
        for (key, service) in services {
            let last = serviceLastActivity[key] ?? now
            guard KeepAliveScheduler.shouldPing(lastActivity: last, now: now, policy: policy) else { continue }
            do {
                // 心跳语句按**该连接的方言**取（现在两个方言都是 SELECT 1，但口径要接对，
                // 免得将来加方言时这里悄悄用错）
                let dbType = connections.first { $0.id == key.connectionID }?.dbType ?? .postgresql
                _ = try await runSingleQuery(KeepAlivePolicy.statement(for: dbType), on: service)
                // **心跳成功本身也算活动**，否则它会每隔几秒连发
                serviceLastActivity[key] = now
                keepAliveRecord.record(success: true, at: now)
            } catch {
                // 失败**只记录、不打断连接**：掐断可能发生在任何一刻，
                // 工具该做的是如实报告"这条连接已经不通了"，而不是替用户弹一堆错误。
                keepAliveRecord.record(success: false, at: now, failure: ErrorPresenter.message(for: error))
            }
        }
    }

    /// 某个页签当前生效的连接：优先用它自己最近一次执行用的连接，否则退回左侧选中的连接。
    ///
    /// 编辑器与下方面板的问题页签都要用它算诊断，所以收成一处。
    func connection(for tab: QueryTab) -> ConnectionConfig? {
        if let connectionID = tab.connectionID,
           let connection = connections.first(where: { $0.id == connectionID }) {
            return connection
        }
        return selectedConnection
    }

    func loadConnections() async {
        do {
            // 迁移与提示一起处理（FR-CONN-10）：老格式静默升级，来自更新版本的配置
            // 必须**说出来** —— 否则用户只会看到"我的连接怎么少字段了"（见 R-40）。
            let (loaded, migration) = try await store.loadWithReport()
            connections = loaded
            if migration.didMigrate {
                statusMessage = L(.connectionMigrated, migration.migrated.count)
            }
            if migration.didSkipNewer {
                let versions = migration.skippedNewerVersions.keys.sorted().map(String.init).joined(separator: "、")
                errorMessage = L(.connectionNewerVersionKept, versions)
            }
            canCreateDatabase = nil
            if selectedConnectionID == nil {
                // 上次选中的连接仍然存在时优先恢复（FR-CONN-11），否则退回第一条。
                selectedConnectionID = restoredConnectionID(in: connections) ?? connections.first?.id
            }
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    func addConnection(_ configuration: ConnectionConfig, password: String, sshPassword: String? = nil) async {
        do {
            try secretStore.setPassword(password, for: configuration.id)
            try applySSHPassword(sshPassword, for: configuration.id)
            // 与 deleteConnection 同理：内存变更一次做完再落盘，
            // 否则 await 会把它拆成两轮渲染（列表先更新、选中项再跳）。
            connections.append(configuration)
            selectedConnectionID = configuration.id
            try await store.save(connections)
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    func updateConnection(_ configuration: ConnectionConfig, password: String?, sshPassword: String? = nil) async {
        do {
            if let password, !password.isEmpty {
                try secretStore.setPassword(password, for: configuration.id)
            }
            try applySSHPassword(sshPassword, for: configuration.id)

            invalidateService(for: configuration.id)

            if let index = connections.firstIndex(where: { $0.id == configuration.id }) {
                connections[index] = configuration
            } else {
                connections.append(configuration)
            }
            selectedConnectionID = configuration.id
            try await store.save(connections)
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    func restoredConnectionID(in connections: [ConnectionConfig]) -> ConnectionConfig.ID? {
        guard let raw = UserDefaults.standard.string(forKey: Self.selectedConnectionDefaultsKey),
              let id = UUID(uuidString: raw),
              connections.contains(where: { $0.id == id }) else {
            return nil
        }
        return id
    }

    func rememberSelectedConnection() {
        guard let selectedConnectionID else {
            UserDefaults.standard.removeObject(forKey: Self.selectedConnectionDefaultsKey)
            return
        }
        UserDefaults.standard.set(
            selectedConnectionID.uuidString,
            forKey: Self.selectedConnectionDefaultsKey
        )
    }

    func deleteConnection(_ configuration: ConnectionConfig) async {
        do {
            try secretStore.deletePassword(for: configuration.id)
            // 隧道口令是**另一个键**（由连接 ID 派生，见 `SSHTunnelSecrets`）：不清就会在
            // 钥匙串里留下一条谁也认不出来的孤儿秘密。
            try? secretStore.deletePassword(for: SSHTunnelSecrets.secretKey(for: configuration.id))
            invalidateService(for: configuration.id)

            // 内存里的两处变更**必须在同一次同步执行里做完**，落盘推到它们之后。
            // 原先的顺序是「先删列表 → await 落盘 → 再改选中项」：那个 await 会把
            // 「列表里已经没有它、选中项还指着它」的中间状态交给界面渲染一次，
            // 于是侧栏选中行瞬间指向一个不存在的行再跳到别的行 —— 就是删除连接时
            // 界面连闪的来源（实测一次删除会出现 4 次这种中间状态）。
            let wasSelected = selectedConnectionID == configuration.id
            connections.removeAll { $0.id == configuration.id }
            if wasSelected {
                selectedConnectionID = connections.first?.id
            }

            try await store.save(connections)
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    /// 把表单里的 SSH 口令写进（或清出）钥匙串。
    ///
    /// 三种输入对应三种动作，语义写死在注释里，免得以后有人"顺手简化"：
    ///   · `nil`  → **不改动**已存的口令（编辑已有连接时留空就是这个）；
    ///   · `""`   → 明确清除（换成 agent / 普通私钥后，旧口令不该再留着）；
    ///   · 非空   → 写入。
    func applySSHPassword(_ sshPassword: String?, for connectionID: UUID) throws {
        guard let sshPassword else { return }
        let key = SSHTunnelSecrets.secretKey(for: connectionID)
        if sshPassword.isEmpty {
            try secretStore.deletePassword(for: key)
        } else {
            try secretStore.setPassword(sshPassword, for: key)
        }
    }

    func password(for configuration: ConnectionConfig) -> String? {
        do {
            if let fileStore = secretStore as? FileSecretStore {
                // 多候选之后，"口令读不到"必须能自己说清是在哪儿找的 ——
                // 否则沙箱构建读不到项目内那份时，只能靠人猜（本轮就踩过这个坑）。
                if let password = try fileStore.password(for: configuration.id) {
                    return password
                }
                let searched = fileStore.searchedLocations().map(\.path).joined(separator: "、")
                errorMessage = L(.stateMissingPassword) + "\n" + L(.statePasswordSearched, searched)
                return nil
            }
            return try secretStore.password(for: configuration.id)
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
            return nil
        }
    }

    /// 唯一写入口：合法才改，非法留痕不动。
    func applyConnectionState(_ next: ConnectionState) {
        guard let moved = objectTreeConnectionState.transition(to: next) else {
            StartupLog.write(
                "连接状态非法流转被拒：\(objectTreeConnectionState.rawValue) → \(next.rawValue)"
            )
            return
        }
        objectTreeConnectionState = moved
    }

    /// 一次性迁移：把旧版**文件存储**（`FileAgentKeyStore` / `FileSecretStore`，XOR 混淆）
    /// 里的凭据搬进系统钥匙串，搬完删文件里的明文槽位。
    ///
    /// 由头（2026-10-25 实机）：口令与模型 Key 改注入钥匙串后，**旧用户的数据还在文件里** ⇒
    /// 钥匙串读不到 ⇒ 界面判「没有 Key」、连接口令丢失。迁移只在「钥匙串为空 + 文件有值」时发生，
    /// 且只跑一次（`ui.secretsMigratedToKeychain`），重复启动不会反复搬。
    func migrateLegacySecretsIfNeeded() {
        let flag = "ui.secretsMigratedToKeychain"
        guard !UserDefaults.standard.bool(forKey: flag) else { return }
        var migrated = 0

        // ① 模型 API Key
        let legacyAgentKey = try? FileAgentKeyStore().apiKey()
        let keychainAgentKey = try? agentKeyStore.apiKey()
        if (keychainAgentKey ?? nil) == nil, let legacy = legacyAgentKey ?? nil, !legacy.isEmpty {
            if (try? agentKeyStore.setAPIKey(legacy)) != nil { migrated += 1 }
        }

        // ② 连接口令（逐连接搬：只搬钥匙串里还没有的那几条）
        let legacyStore = FileSecretStore()
        for configuration in connections {
            let existing = try? secretStore.password(for: configuration.id)
            guard (existing ?? nil) == nil,
                  let password = (try? legacyStore.password(for: configuration.id)) ?? nil,
                  !password.isEmpty else { continue }
            if (try? secretStore.setPassword(password, for: configuration.id)) != nil {
                _ = try? legacyStore.deletePassword(for: configuration.id)
                migrated += 1
            }
        }

        UserDefaults.standard.set(true, forKey: flag)
        if migrated > 0 {
            // 用 os.Logger 会牵进 Core 的日志设施；这里只留一条控制台行，够查
            print("[Doyah] 凭据迁移：\(migrated) 条从文件存储搬进系统钥匙串")
        }
    }

    /// 凭据条目按**当前这套签名**核对一次（★00：主人 2026-10-29「每次启动都要输入密码」）。
    ///
    /// 三档口径（判定住 `Core/CredentialItemReconciliation.swift`，这里只接线）：
    ///   · 已经按这套签名重写过的条目 ⇒ **不读内容、不重写**（读内容正是会弹授权的那一下）；
    ///   · 旧签名留下的条目（含回退 ad-hoc 时建的）⇒ 读 → 删 → 按当前签名写回：
    ///     这一步之后 ACL 里才有**当前这个应用**，否则永远「谁建的谁读」；
    ///   · 读不出来 ⇒ **不删**（删了就丢凭据），失败码进读数。
    ///
    /// 账本落在应用支持目录（`keychain-rewrite-ledger.json`）：没有它就会每次启动都重读旧条目 ⇒
    /// 每次弹 —— 治这个症状靠的是**记账**，不是更努力地读写。
    func reconcileKeychainCredentials() {
        let report = KeychainCredentialReconciler.run(
            connectionIDs: connections.map(\.id),
            connectionLabel: { id in
                connections.first { $0.id == id }?.name ?? "连接 \(id.uuidString.prefix(8))"
            }
        )
        keychainReconcileSummary = report.summaryLine()
        print("[Doyah] \(report.summaryLine())")
        for entry in report.problems {
            print("[Doyah] 凭据核对未治好：\(entry.label) · \(entry.outcome)")
        }
    }

    /// 查询失败时按隧道状态改写那句人话（FR-CONN-18 判据 ②）。
    ///
    /// 三件事一次做完，顺序不能反：
    /// 1. **先如实改判**（`markDeadIfExited`）：进程没了但状态还停在 `.ready` 时，先把它改成 `.failed`；
    /// 2. **再决定说不说**（`SSHTunnelDiagnosis.annotate`）：只有「配置了隧道 + 隧道真的死了」才加话，
    ///    直连与隧道好好的两种情况下，一个字节都不改；
    /// 3. **最后收掉这条连接**：死隧道 + 挂在它上面的连接一起作废，下一次执行重建 ——
    ///    否则会一直复用一条已经断掉的连接，报出来的又是看不懂的连接错误。
    func tunnelAwareMessage(_ message: String, configuration: ConnectionConfig) -> String {
        guard let tunnel = sshTunnels[configuration.id] else { return message }
        let language = LocalizationManager.shared.effectiveLanguage
        _ = tunnel.markDeadIfExited(language: language)
        let state = tunnel.currentState
        let annotated = SSHTunnelDiagnosis.annotate(
            message: message,
            tunnel: configuration.sshTunnel,
            state: state,
            language: language
        )
        guard SSHTunnelDiagnosis.shouldRebuild(state: state, tunnel: configuration.sshTunnel) else {
            return annotated
        }
        invalidateService(for: configuration.id)
        return annotated
    }

    /// 按需建/复用 SSH 隧道（FR-CONN-18）；没配隧道时返回 `nil`。
    ///
    /// 返回的是**改写后的连接目标**（本机转发端口）——调用方据此把连接指过去。
    /// 隧道按连接缓存：同一连接的多个库共用一条隧道（跳板机通常只允许少量并发通道）。
    func ensureTunnel(for configuration: ConnectionConfig) async throws -> (host: String, port: Int)? {
        guard let tunnelConfig = configuration.sshTunnel, tunnelConfig.isEnabled else { return nil }

        if let existing = sshTunnels[configuration.id] {
            if case .ready(let port) = existing.currentState {
                return (SSHTunnelEndpoint.loopbackHost, port)
            }
            // 已经死掉的隧道**不能留在表里**：既占着一个本地端口，又会让下一次连接
            // 悄悄走一条不存在的转发。收掉它，按新参数重来。
            existing.stop()
            sshTunnels.removeValue(forKey: configuration.id)
        }

        guard let localPort = LocalPort.free() else {
            throw AppError.invalidConfiguration(L(.sshTunnelNoFreePort))
        }

        // 口令 / 私钥口令与数据库口令**分开存**（键由连接 ID 派生，见 `SSHTunnelSecrets`）。
        let storedSecret = (try? secretStore.password(for: SSHTunnelSecrets.secretKey(for: configuration.id))) ?? nil
        let secret = (storedSecret?.isEmpty == false) ? storedSecret : nil

        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let knownHosts = base
            .appendingPathComponent(DoyahIdentity.applicationSupportDirectoryName, isDirectory: true)
            .appendingPathComponent("known_hosts", isDirectory: false)

        // 口令（或带口令的私钥）才需要把口令喂给 `ssh`；agent 模式没有口令可喂。
        let needsPassword: Bool
        switch tunnelConfig.authentication {
        case .password: needsPassword = true
        case .privateKey(_, let isEncrypted): needsPassword = isEncrypted
        case .agent: needsPassword = false
        }

        let tunnel = SSHTunnelProcess(
            config: tunnelConfig,
            target: SSHTunnelTarget(host: configuration.host, port: configuration.port),
            localPort: localPort,
            knownHostsPath: knownHosts.path,
            password: needsPassword ? secret : nil,
            executable: SSHTunnelSecrets.executable(),
            isPortOpen: { host, port in LocalPort.isOpen(host: host, port: port) }
        )
        do {
            _ = try await tunnel.start(language: LocalizationManager.shared.effectiveLanguage)
        } catch {
            // 隧道起不来就**别继续连**：直接连数据库会给出误导性的网络错误。
            errorMessage = L(.sshTunnelFailed, tunnelConfig.displayName, ErrorPresenter.message(for: error))
            throw error
        }
        sshTunnels[configuration.id] = tunnel
        statusMessage = L(.sshTunnelReady, String(localPort))
        return (SSHTunnelEndpoint.loopbackHost, localPort)
    }
}

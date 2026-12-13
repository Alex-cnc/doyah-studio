import Foundation
import Combine
import DoyahCore
import DoyahPlatform

/// 宿主要替连接族做的事（**方向：连接族 ⇒ 宿主**，只在需要宿主能力时回调一次）。
///
/// 为什么用协议而不是把 `AppState` 传进来：传具体类等于把宿主又焊死在插件里 ——
/// 下一批把 `Plugins/Notes` 移出 App target 时，同样的手法要能照抄；
/// 协议只有 7 条能力，一眼看得出连接族到底向宿主借了什么。
@MainActor
public protocol ConnectionHost: AnyObject {
    /// 作废某条连接上已缓存的数据库服务（改配置 / 删连接 / 隧道死掉都走它）。
    func invalidateService(for connectionID: UUID)

    /// 换连接时结算旧连接上未提交的手工事务（宿主的事务表归宿主，不进插件）。
    func settleTransactions(leaving connectionID: UUID?)

    /// 换连接后建库权限结论作废（`nil` = 未知）。
    func setCanCreateDatabaseUnknown()

    /// 状态栏 / 错误条：连接族只报「该说什么」，怎么呈现归宿主。
    func reportStatus(_ text: String)
    func reportError(_ text: String)

    /// 取一条本地化文案。**插件不许自己 `L(...)`**：`L` 与 `LocalizationManager` 是宿主
    /// 基础设施（还要驱动 AppKit 系统菜单），搬进插件等于把 UI 层拖进来。
    func text(_ key: LKey, _ arguments: [CVarArg]) -> String

    /// 把错误翻成人话（口径在宿主的 `ErrorPresenter`，它自己会取当前语言）。
    func errorText(for error: Error) -> String

    /// 隧道起不来时那句话（**措辞归宿主**：它认识 `ErrorPresenter`，插件只交出隧道名与错误）。
    func reportTunnelFailure(tunnel: String, error: Error)

    /// 留一行启动日志（宿主管落点与淘汰，插件只管说）。
    func logLine(_ text: String)

    /// 当前界面语言（隧道诊断要按语言取文案）。
    var uiLanguage: AppLanguage { get }

    /// 心跳开关与间隔（用户在设置里改的那两个值）。
    var isKeepAliveEnabled: Bool { get }
    var keepAliveIntervalSeconds: Int { get }

    /// 这一轮该不该发心跳由插件判定，**怎么发由宿主执行** —— 闭合掉「服务缓存 + 方言语句」
    /// 这两个只有宿主知道的东西，插件不必认识 `ServiceKey` / `DatabaseService`。
    func keepAliveTargets() -> [KeepAliveTarget]
}

/// 一次心跳的目标：宿主给出「哪条连接、上次活动在何时、怎么发这一句」。
public struct KeepAliveTarget {
    /// 上次活动时刻（判定用）。
    public let lastActivity: Date
    /// 发这一句心跳（宿主执行，插件不知道连的是哪个库）。
    public let ping: () async throws -> Void
    /// 心跳成功后把「活动时刻」写回宿主 —— 否则它会每隔几秒连发。
    public let markActive: (Date) -> Void

    public init(lastActivity: Date, ping: @escaping () async throws -> Void, markActive: @escaping (Date) -> Void) {
        self.lastActivity = lastActivity
        self.ping = ping
        self.markActive = markActive
    }
}

/// **连接族**（`DoyahConnectionCore`）：连接配置 / 口令 / SSH 隧道 / 保活。
///
/// 这一族原先长在 `AppState` 上（`extension AppState`），状态和宿主混在一起；
/// 本片把它搬成**独立对象**：8 个状态由它自己声明与持有，宿主只留一个引用 + 一个 `ConnectionHost`。
///
/// 为什么先搬连接：它是八族里状态最少（8 个）、视图面最小（3 个文件）的一族 ——
/// 拿它把「独立对象 + 宿主协议 + 转发桥」的模板立起来，其余各族照抄。
@MainActor
public final class ConnectionFeature: ObservableObject {

    // MARK: - 状态（唯一持有者）

    /// 全部连接配置（列表顺序即侧栏顺序）。
    @Published public var connections: [ConnectionConfig] = []

    /// 侧边栏里**被折叠**的连接分组（FR-CONN-15）。只存被折叠的：默认全展开。
    @Published public var collapsedConnectionGroups: Set<String> = []

    /// 当前选中的连接。换连接时结算旧连接上的手工事务，并把建库权限结论作废。
    @Published public var selectedConnectionID: ConnectionConfig.ID? {
        didSet {
            guard oldValue != selectedConnectionID else { return }
            host?.settleTransactions(leaving: selectedConnectionID)
            rememberSelectedConnection()
            host?.setCanCreateDatabaseUnknown()
        }
    }

    /// 当前登录用户能否创建数据库（FR-META-11）。`nil` = 未知 / 方言不支持探测。
    @Published public var canCreateDatabase: Bool?

    /// 保活读数（成功 / 失败计数与最近一次失败原因）。
    @Published public var keepAliveRecord = KeepAliveRecord()

    /// 对象树那个连接状态机（`ConnectionState`，非法流转一律拒绝并留痕）。
    @Published public var objectTreeConnectionState: ConnectionState = .idle

    /// 启动时凭据条目核对的一行读数（不上面板，只供诊断与日志）。
    public var keychainReconcileSummary: String?

    /// SSH 隧道（FR-CONN-18）：按连接缓存，一条隧道可被该连接的多个库共用。
    /// **不是 `@Published`**：隧道起落不直接参与画面（画面看的是连接状态与读数）。
    public var sshTunnels: [UUID: SSHTunnelProcess] = [:]

    // MARK: - 依赖

    private let store: ConnectionStore
    private let secretStore: SecretStore
    private let agentKeyStore: AgentKeyStore
    /// 宿主（弱引用：宿主持有本对象，本对象不许反过来持有宿主）。
    public weak var host: (any ConnectionHost)?

    /// 「上次选中的连接」持久化键（FR-CONN-11）。
    static let selectedConnectionDefaultsKey = "settings.selectedConnectionID"

    /// 插件内的本地化入口：只把 `host.text` 包一层。
    ///
    /// 为什么保留 `L(...)` 这个形状：`Tests/LocalizationFormatArgumentTests` 按源码树认
    /// 「`.key` + 实参」的配对，插件里换成 `host?.text(.key, [x])` 那种写法，判据就一处也认不出，
    /// 两个占位符台账条目当场变「陈旧」—— 覆盖会悄悄少两条。形状照旧，翻译仍在宿主。
    private func L(_ key: LKey, _ arguments: CVarArg...) -> String {
        host?.text(key, arguments) ?? ""
    }

    public init(store: ConnectionStore, secretStore: SecretStore, agentKeyStore: AgentKeyStore) {
        self.store = store
        self.secretStore = secretStore
        self.agentKeyStore = agentKeyStore
    }

    // MARK: - 折叠

    /// 这一组现在是不是折叠的。
    public func isConnectionGroupCollapsed(_ group: String) -> Bool {
        collapsedConnectionGroups.contains(group)
    }

    /// 折叠 / 展开一个分组。**写入口只有这一个**（集合本身仍是 `@Published`）——
    /// 视图、快捷键、命令面板要改都走它，免得几条路各写一份判断、口径再分叉。
    public func setConnectionGroup(_ group: String, collapsed: Bool) {
        if collapsed {
            collapsedConnectionGroups.insert(group)
        } else {
            collapsedConnectionGroups.remove(group)
        }
    }

    // MARK: - 保活

    var keepAlivePolicy: KeepAlivePolicy {
        KeepAlivePolicy(
            isEnabled: host?.isKeepAliveEnabled ?? false,
            intervalSeconds: host?.keepAliveIntervalSeconds ?? 30
        )
    }

    /// 一次心跳检查（判定全在 Core 的纯函数里，这里只接线）。
    public func keepAliveTick(now: Date = Date()) async {
        guard let host else { return }
        let policy = keepAlivePolicy
        guard policy.isEnabled else { return }
        for target in host.keepAliveTargets() {
            guard KeepAliveScheduler.shouldPing(lastActivity: target.lastActivity, now: now, policy: policy) else {
                continue
            }
            do {
                try await target.ping()
                // **心跳成功本身也算活动**，否则它会每隔几秒连发。
                target.markActive(now)
                keepAliveRecord.record(success: true, at: now)
            } catch {
                // 失败**只记录、不打断连接**：掐断可能发生在任何一刻，工具该做的是如实报告
                // 「这条连接已经不通了」，而不是替用户弹一堆错误。
                keepAliveRecord.record(success: false, at: now, failure: host.errorText(for: error))
            }
        }
    }

    // MARK: - 选中与恢复

    /// 某个连接 ID 在当前列表里的那条配置（`nil` = 已被删掉）。
    public func configuration(withID id: ConnectionConfig.ID?) -> ConnectionConfig? {
        guard let id else { return nil }
        return connections.first { $0.id == id }
    }

    /// 上次选中的连接是否仍然存在（FR-CONN-11）。
    public func restoredConnectionID(in connections: [ConnectionConfig]) -> ConnectionConfig.ID? {
        guard let raw = UserDefaults.standard.string(forKey: Self.selectedConnectionDefaultsKey),
              let id = UUID(uuidString: raw),
              connections.contains(where: { $0.id == id }) else {
            return nil
        }
        return id
    }

    public func rememberSelectedConnection() {
        guard let selectedConnectionID else {
            UserDefaults.standard.removeObject(forKey: Self.selectedConnectionDefaultsKey)
            return
        }
        UserDefaults.standard.set(
            selectedConnectionID.uuidString,
            forKey: Self.selectedConnectionDefaultsKey
        )
    }

    // MARK: - 增删改

    public func loadConnections() async {
        do {
            // 迁移与提示一起处理（FR-CONN-10）：老格式静默升级，来自更新版本的配置
            // 必须**说出来** —— 否则用户只会看到「我的连接怎么少字段了」（见 R-40）。
            let (loaded, migration) = try await store.loadWithReport()
            connections = loaded
            if migration.didMigrate {
                host?.reportStatus(L(.connectionMigrated, migration.migrated.count))
            }
            if migration.didSkipNewer {
                let versions = migration.skippedNewerVersions.keys.sorted().map(String.init).joined(separator: "、")
                host?.reportError(L(.connectionNewerVersionKept, versions))
            }
            canCreateDatabase = nil
            if selectedConnectionID == nil {
                // 上次选中的连接仍然存在时优先恢复（FR-CONN-11），否则退回第一条。
                selectedConnectionID = restoredConnectionID(in: connections) ?? connections.first?.id
            }
        } catch {
            host?.reportError(host?.errorText(for: error) ?? error.localizedDescription)
        }
    }

    public func addConnection(_ configuration: ConnectionConfig, password: String, sshPassword: String? = nil) async {
        do {
            try secretStore.setPassword(password, for: configuration.id)
            try applySSHPassword(sshPassword, for: configuration.id)
            // 与 deleteConnection 同理：内存变更一次做完再落盘，
            // 否则 await 会把它拆成两轮渲染（列表先更新、选中项再跳）。
            connections.append(configuration)
            selectedConnectionID = configuration.id
            try await store.save(connections)
        } catch {
            host?.reportError(host?.errorText(for: error) ?? error.localizedDescription)
        }
    }

    public func updateConnection(_ configuration: ConnectionConfig, password: String?, sshPassword: String? = nil) async {
        do {
            if let password, !password.isEmpty {
                try secretStore.setPassword(password, for: configuration.id)
            }
            try applySSHPassword(sshPassword, for: configuration.id)

            host?.invalidateService(for: configuration.id)

            if let index = connections.firstIndex(where: { $0.id == configuration.id }) {
                connections[index] = configuration
            } else {
                connections.append(configuration)
            }
            selectedConnectionID = configuration.id
            try await store.save(connections)
        } catch {
            host?.reportError(host?.errorText(for: error) ?? error.localizedDescription)
        }
    }

    public func deleteConnection(_ configuration: ConnectionConfig) async {
        do {
            try secretStore.deletePassword(for: configuration.id)
            // 隧道口令是**另一个键**（由连接 ID 派生，见 `SSHTunnelSecrets`）：不清就会在
            // 钥匙串里留下一条谁也认不出来的孤儿秘密。
            try? secretStore.deletePassword(for: SSHTunnelSecrets.secretKey(for: configuration.id))
            host?.invalidateService(for: configuration.id)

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
            host?.reportError(host?.errorText(for: error) ?? error.localizedDescription)
        }
    }

    // MARK: - 口令

    /// 把表单里的 SSH 口令写进（或清出）钥匙串。
    ///
    /// 三种输入对应三种动作，语义写死在注释里，免得以后有人"顺手简化"：
    ///   · `nil`  → **不改动**已存的口令（编辑已有连接时留空就是这个）；
    ///   · `""`   → 明确清除（换成 agent / 普通私钥后，旧口令不该再留着）；
    ///   · 非空   → 写入。
    public func applySSHPassword(_ sshPassword: String?, for connectionID: UUID) throws {
        guard let sshPassword else { return }
        let key = SSHTunnelSecrets.secretKey(for: connectionID)
        if sshPassword.isEmpty {
            try secretStore.deletePassword(for: key)
        } else {
            try secretStore.setPassword(sshPassword, for: key)
        }
    }

    public func password(for configuration: ConnectionConfig) -> String? {
        do {
            if let fileStore = secretStore as? FileSecretStore {
                // 多候选之后，"口令读不到"必须能自己说清是在哪儿找的 ——
                // 否则沙箱构建读不到项目内那份时，只能靠人猜（本轮就踩过这个坑）。
                if let password = try fileStore.password(for: configuration.id) {
                    return password
                }
                let searched = fileStore.searchedLocations().map(\.path).joined(separator: "、")
                host?.reportError(L(.stateMissingPassword) + "\n" + L(.statePasswordSearched, searched))
                return nil
            }
            return try secretStore.password(for: configuration.id)
        } catch {
            host?.reportError(host?.errorText(for: error) ?? error.localizedDescription)
            return nil
        }
    }

    // MARK: - 状态机

    /// 唯一写入口：合法才改，非法留痕不动。
    public func applyConnectionState(_ next: ConnectionState) {
        guard let moved = objectTreeConnectionState.transition(to: next) else {
            host?.logLine(
                "连接状态非法流转被拒：\(objectTreeConnectionState.rawValue) → \(next.rawValue)"
            )
            return
        }
        objectTreeConnectionState = moved
    }

    // MARK: - 凭据迁移与核对

    /// 一次性迁移：把旧版**文件存储**（`FileAgentKeyStore` / `FileSecretStore`，XOR 混淆）
    /// 里的凭据搬进系统钥匙串，搬完删文件里的明文槽位。
    ///
    /// 由头（2026-10-25 实机）：口令与模型 Key 改注入钥匙串后，**旧用户的数据还在文件里** ⇒
    /// 钥匙串读不到 ⇒ 界面判「没有 Key」、连接口令丢失。迁移只在「钥匙串为空 + 文件有值」时发生，
    /// 且只跑一次（`ui.secretsMigratedToKeychain`），重复启动不会反复搬。
    public func migrateLegacySecretsIfNeeded() {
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
    public func reconcileKeychainCredentials() {
        let report = KeychainCredentialReconciler.run(
            connectionIDs: connections.map(\.id),
            connectionLabel: { [connections] id in
                connections.first { $0.id == id }?.name ?? "连接 \(id.uuidString.prefix(8))"
            }
        )
        keychainReconcileSummary = report.summaryLine()
        print("[Doyah] \(report.summaryLine())")
        for entry in report.problems {
            print("[Doyah] 凭据核对未治好：\(entry.label) · \(entry.outcome)")
        }
    }

    // MARK: - 隧道

    /// 查询失败时按隧道状态改写那句人话（FR-CONN-18 判据 ②）。
    ///
    /// 三件事一次做完，顺序不能反：
    /// 1. **先如实改判**（`markDeadIfExited`）：进程没了但状态还停在 `.ready` 时，先把它改成 `.failed`；
    /// 2. **再决定说不说**（`SSHTunnelDiagnosis.annotate`）：只有「配置了隧道 + 隧道真的死了」才加话，
    ///    直连与隧道好好的两种情况下，一个字节都不改；
    /// 3. **最后收掉这条连接**：死隧道 + 挂在它上面的连接一起作废，下一次执行重建 ——
    ///    否则会一直复用一条已经断掉的连接，报出来的又是看不懂的连接错误。
    public func tunnelAwareMessage(_ message: String, configuration: ConnectionConfig) -> String {
        guard let tunnel = sshTunnels[configuration.id] else { return message }
        guard let language = host?.uiLanguage else { return message }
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
        host?.invalidateService(for: configuration.id)
        return annotated
    }

    /// 按需建/复用 SSH 隧道（FR-CONN-18）；没配隧道时返回 `nil`。
    ///
    /// 返回的是**改写后的连接目标**（本机转发端口）——调用方据此把连接指过去。
    /// 隧道按连接缓存：同一连接的多个库共用一条隧道（跳板机通常只允许少量并发通道）。
    public func ensureTunnel(for configuration: ConnectionConfig) async throws -> (host: String, port: Int)? {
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
            guard let host else { throw AppError.invalidConfiguration("host 未装配") }
            _ = try await tunnel.start(language: host.uiLanguage)
        } catch {
            // 隧道起不来就**别继续连**：直接连数据库会给出误导性的网络错误。
            host?.reportTunnelFailure(tunnel: tunnelConfig.displayName, error: error)
            throw error
        }
        sshTunnels[configuration.id] = tunnel
        host?.reportStatus(L(.sshTunnelReady, String(localPort)))
        return (SSHTunnelEndpoint.loopbackHost, localPort)
    }
}

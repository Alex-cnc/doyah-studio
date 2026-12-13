import AppKit
import Combine
import Foundation
import DoyahConnectionCore
import DoyahCore
import DoyahPlatform

// MARK: - 连接（宿主侧的转发与装配）
//
// 状态与操作**已经搬进 `DoyahConnectionCore.ConnectionFeature`**：8 个状态由它声明，
// 17 个操作由它实现。本文件只剩两样东西：
//   ① 转发：让全仓 250+ 处调用点先不用改（`connections` / `selectedConnectionID` / …）；
//   ② 装配：把宿主能力按 `ConnectionHost` 七条递给它。
//
// 为什么先转发而不是一次改到位：`connections` 176 处引用、`selectedConnectionID` 77 处、
// 分布在 72 / 42 个文件里 —— 一次全改与「状态归属」这一件事绑在一笔提交里，红了分不清
// 是搬家错还是改名错。下一批专门做改名（`appState.connections` ⇒ `appState.connectionFeature.connections`
// + 视图改 `@EnvironmentObject`），改完这些转发一并删掉，那一批不留转发。
extension AppState {

    /// 折叠状态：现在归 `ConnectionFeature` 持有，宿主只做只读转发。
    var collapsedConnectionGroups: Set<String> {
        get { connectionFeature.collapsedConnectionGroups }
        set { connectionFeature.collapsedConnectionGroups = newValue }
    }

    /// 连接列表（转发到插件；写入同样落到插件那一份，宿主不再另存）。
    var connections: [ConnectionConfig] {
        get { connectionFeature.connections }
        set { connectionFeature.connections = newValue }
    }

    /// 当前选中连接（转发）。
    var selectedConnectionID: ConnectionConfig.ID? {
        get { connectionFeature.selectedConnectionID }
        set { connectionFeature.selectedConnectionID = newValue }
    }

    /// 建库权限结论（转发；`nil` = 未知）。
    var canCreateDatabase: Bool? {
        get { connectionFeature.canCreateDatabase }
        set { connectionFeature.canCreateDatabase = newValue }
    }

    /// 保活读数（转发）。
    var keepAliveRecord: KeepAliveRecord {
        get { connectionFeature.keepAliveRecord }
        set { connectionFeature.keepAliveRecord = newValue }
    }

    /// 对象树连接状态机（转发）。
    var objectTreeConnectionState: ConnectionState {
        get { connectionFeature.objectTreeConnectionState }
        set { connectionFeature.objectTreeConnectionState = newValue }
    }

    /// SSH 隧道表（转发）。
    var sshTunnels: [UUID: SSHTunnelProcess] {
        get { connectionFeature.sshTunnels }
        set { connectionFeature.sshTunnels = newValue }
    }

    /// 凭据核对读数（转发）。
    var keychainReconcileSummary: String? {
        get { connectionFeature.keychainReconcileSummary }
        set { connectionFeature.keychainReconcileSummary = newValue }
    }

    // MARK: 操作转发（下一批删）

    func isConnectionGroupCollapsed(_ group: String) -> Bool {
        connectionFeature.isConnectionGroupCollapsed(group)
    }

    func setConnectionGroup(_ group: String, collapsed: Bool) {
        connectionFeature.setConnectionGroup(group, collapsed: collapsed)
    }

    func keepAliveTick(now: Date = Date()) async {
        await connectionFeature.keepAliveTick(now: now)
    }

    /// 某个页签当前生效的连接：优先用它自己最近一次执行用的连接，否则退回选中的连接。
    /// **`QueryTab` 是宿主概念**（页签 = 编辑器），所以这条留在宿主；插件只按 ID 认连接。
    func connection(for tab: QueryTab) -> ConnectionConfig? {
        if let own = connectionFeature.configuration(withID: tab.connectionID) {
            return own
        }
        return selectedConnection
    }

    func loadConnections() async {
        await connectionFeature.loadConnections()
    }

    func addConnection(_ configuration: ConnectionConfig, password: String, sshPassword: String? = nil) async {
        await connectionFeature.addConnection(configuration, password: password, sshPassword: sshPassword)
    }

    func updateConnection(_ configuration: ConnectionConfig, password: String?, sshPassword: String? = nil) async {
        await connectionFeature.updateConnection(configuration, password: password, sshPassword: sshPassword)
    }

    func restoredConnectionID(in connections: [ConnectionConfig]) -> ConnectionConfig.ID? {
        connectionFeature.restoredConnectionID(in: connections)
    }

    func rememberSelectedConnection() {
        connectionFeature.rememberSelectedConnection()
    }

    func deleteConnection(_ configuration: ConnectionConfig) async {
        await connectionFeature.deleteConnection(configuration)
    }

    func applySSHPassword(_ sshPassword: String?, for connectionID: UUID) throws {
        try connectionFeature.applySSHPassword(sshPassword, for: connectionID)
    }

    func password(for configuration: ConnectionConfig) -> String? {
        connectionFeature.password(for: configuration)
    }

    func applyConnectionState(_ next: ConnectionState) {
        connectionFeature.applyConnectionState(next)
    }

    func migrateLegacySecretsIfNeeded() {
        connectionFeature.migrateLegacySecretsIfNeeded()
    }

    func reconcileKeychainCredentials() {
        connectionFeature.reconcileKeychainCredentials()
    }

    func tunnelAwareMessage(_ message: String, configuration: ConnectionConfig) -> String {
        connectionFeature.tunnelAwareMessage(message, configuration: configuration)
    }

    func ensureTunnel(for configuration: ConnectionConfig) async throws -> (host: String, port: Int)? {
        try await connectionFeature.ensureTunnel(for: configuration)
    }
}

// MARK: - 宿主能力（连接族向宿主借的七条）

extension AppState: ConnectionHost {

    // `invalidateService(for:)` / `settleTransactions(leaving:)` / `isKeepAliveEnabled` /
    // `keepAliveIntervalSeconds` 宿主本来就有，直接满足协议 —— 这里**不许再写一遍转发**，
    // 否则方法转发到自己身上就是无限递归。

    /// 换连接后建库权限结论作废（宿主侧的写入口）。
    func setCanCreateDatabaseUnknown() {
        canCreateDatabase = nil
    }

    func reportStatus(_ text: String) {
        statusMessage = text
    }

    func reportError(_ text: String) {
        errorMessage = text
    }

    /// 本地化口径只有宿主这一处（`LocalizationManager` 还要驱动 AppKit 系统菜单，不搬进插件）。
    func text(_ key: LKey, _ arguments: [CVarArg]) -> String {
        LocalizationManager.shared.text(key, arguments: arguments)
    }

    /// 错误的"人话"口径归宿主（`ErrorPresenter` 会按当前语言取文案）。
    func errorText(for error: Error) -> String {
        ErrorPresenter.message(for: error)
    }

    /// 隧道起不来那句话的措辞归宿主（`L` + `ErrorPresenter` 都在这边）。
    func reportTunnelFailure(tunnel: String, error: Error) {
        errorMessage = L(.sshTunnelFailed, tunnel, ErrorPresenter.message(for: error))
    }

    /// 启动日志的落点与淘汰归宿主（`StartupLog` 在宿主里，插件只说一句话）。
    func logLine(_ text: String) {
        StartupLog.write(text)
    }

    /// 当前界面语言（隧道诊断按它取文案）。
    var uiLanguage: AppLanguage { LocalizationManager.shared.effectiveLanguage }

    /// 这一轮有哪些心跳目标：宿主给出「上次活动时刻 + 怎么发 + 成功后怎么记」，
    /// 判定（该不该发）留在插件的纯函数里。
    func keepAliveTargets() -> [KeepAliveTarget] {
        services.map { key, service in
            // 心跳语句按**该连接的方言**取（现在两个方言都是 SELECT 1，但口径要接对，
            // 免得将来加方言时这里悄悄用错）。
            let dbType = connections.first { $0.id == key.connectionID }?.dbType ?? .postgresql
            let statement = KeepAlivePolicy.statement(for: dbType)
            return KeepAliveTarget(
                lastActivity: serviceLastActivity[key] ?? Date(),
                ping: { [self] in _ = try await runSingleQuery(statement, on: service) },
                markActive: { [self] now in serviceLastActivity[key] = now }
            )
        }
    }
}

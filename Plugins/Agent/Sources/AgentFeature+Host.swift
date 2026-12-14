import Foundation
import DoyahCore
import DoyahPlatform
import DoyahQueryCore

/// 宿主那几格的投影 + 借宿主的出口。
///
/// **读 / 写都落到宿主那一份，本对象不另存** —— 与工作区 / 笔记两族同一条纪律：
/// 跨族共享的状态（状态栏 / 错误条 / 选中连接 / 选中页签 / 外观 / 联网 key 落盘 /
/// 数据任务待确认表 / 工作区根 / 建库权限）各归各的主人，这一族只借读写。
@MainActor
extension AgentFeature {

    // MARK: - 宿主那几格的投影（读 / 写都落到宿主那一份，本对象不另存）

    var statusMessage: String {
        get { host?.statusMessage ?? "" }
        set { host?.statusMessage = newValue }
    }

    var errorMessage: String? {
        get { host?.errorMessage }
        set { host?.errorMessage = newValue }
    }

    var selectedConnection: ConnectionConfig? { host?.selectedConnection }
    var selectedTab: QueryTab? { host?.selectedTab }

    var appearanceMode: AppearancePreference {
        get { host?.appearanceMode ?? .followSystem }
        set { host?.appearanceMode = newValue }
    }

    var webSecretStore: FileAgentSecretStore {
        host?.webSecretStore ?? FileAgentSecretStore()
    }

    var pendingDataTaskRuns: [UUID: PendingDataTaskRun] {
        get { host?.pendingDataTaskRuns ?? [:] }
        set { host?.pendingDataTaskRuns = newValue }
    }

    var workspaceRootPath: String { host?.workspaceRootPath ?? "" }
    var canCreateDatabase: Bool? { host?.canCreateDatabase }

    // MARK: - 借宿主的出口（状态栏 / 错误条 / 文案 / 日志）

    func reportStatus(_ text: String) {
        host?.reportStatus(text)
    }

    /// 错误的「人话」：宿主那一份 `ErrorPresenter` 口径；宿主不在时退回原串（**不静默吞**）。
    func failureText(_ error: Error) -> String {
        host?.errorText(for: error) ?? error.localizedDescription
    }

    // MARK: - 别的族的入口

    func ensureService(for configuration: ConnectionConfig, database: String?) async throws -> any DatabaseService {
        guard let host else { throw AppError.notConnected }
        return try await host.ensureService(for: configuration, database: database)
    }

    func queryDatabase(for configuration: ConnectionConfig) -> String {
        host?.queryDatabase(for: configuration) ?? ""
    }

    func currentDatabaseName(for configuration: ConnectionConfig) -> String {
        host?.currentDatabaseName(for: configuration) ?? ""
    }

    func runSingleQuery(_ sql: String, on service: any DatabaseService) async throws -> QueryResult {
        guard let host else { throw AppError.notConnected }
        return try await host.runSingleQuery(sql, on: service)
    }

    func runStatementsCountingAffected(_ sql: String, databaseType: DatabaseType,
                                       on service: any DatabaseService) async throws -> Int? {
        guard let host else { throw AppError.notConnected }
        return try await host.runStatementsCountingAffected(sql, databaseType: databaseType, on: service)
    }

    func syncEditorBuffer(path: String, root: URL) {
        host?.syncEditorBuffer(path: path, root: root)
    }

    /// 语句种类：口径在查询族 `QueryFeature.statementKind`（不在这里再写一份）。
    func statementKind(of sql: String) -> String {
        QueryFeature.statementKind(of: sql)
    }

    func migrateLegacySecretsIfNeeded() {
        host?.migrateLegacySecretsIfNeeded()
    }

    func reconcileKeychainCredentials() {
        host?.reconcileKeychainCredentials()
    }

    /// 档变更落盘：按约定留在宿主那一层（它用的是宿主自己的 `agentConfigurationStore`）。
    func persistProfileMutation(_ configuration: AgentConfiguration) async -> AgentProfileActionResult {
        await host?.persistProfileMutation(configuration) ?? .failed
    }

    /// 审批通过之后数据任务那一侧的收尾（执行产物 + 记执行历史归元数据族）。
    func finishApprovedDataTaskRun(_ pending: PendingDataTaskRun, rowsWritten: Int?) async {
        await host?.finishApprovedDataTaskRun(pending, rowsWritten: rowsWritten)
    }

    func failDataTaskRun(_ pending: PendingDataTaskRun, message: String) async {
        await host?.failDataTaskRun(pending, message: message)
    }

    func rejectDataTaskRun(_ pending: PendingDataTaskRun, message: String) async {
        await host?.rejectDataTaskRun(pending, message: message)
    }

    // MARK: - 留在宿主的 App target 助手（插件看不见的那些类型）

    func agentConfigRejectionLine(for error: AgentConfigError) -> String {
        host?.agentConfigRejectionLine(for: error) ?? ""
    }

    func agentSlashThemePreference(from argument: String) -> AppearancePreference? {
        host?.agentSlashThemePreference(from: argument)
    }

    /// 宿主那把真实命令执行器（绑着 App 的 `AgentShellSession` / PTY 终端）；
    /// 宿主不在时退回插件内的独立进程兜底（与宿主 `AgentLocalCommandRunner` 没注入 shell 那一支同形）。
    func agentCommandRunner(for workspacePath: String, limits: AgentCommandLimits) -> any AgentCommandRunner {
        host?.agentCommandRunner(for: workspacePath, limits: limits)
            ?? AgentFallbackCommandRunner(limits: limits)
    }
}

import AppKit
import Combine
import Foundation
import SwiftUI
import DoyahCore
import DoyahPlatform
import DoyahAgentCore

// MARK: - Agent（宿主侧的转发与装配）
//
// 状态与操作**已经搬进 `DoyahAgentCore.AgentFeature`**：Agent 族独占的状态（端点配置与多档 /
// 审批与审计 / IM 通道 / MCP / 运行时配置与显示开关 / 配额与日用量 / 插件目录 / 定时调度 /
// 对话记忆 / 整批撤回与交付面）与 131 个操作由它声明与实现（源码在 `Plugins/Agent/Sources/`，
// 按「IM / 入站 / 档与 MCP / 对话循环 / 审批兑现 / 审计 / 配额 / 模型 / 调度」分文件）。
// 本文件只剩四样东西：
//   ① 转发：让全仓调用点先不用改（`appState.agentSchedules` / `appState.submitAgentAction(_:)` / …）；
//   ② 装配：把宿主能力按 `AgentHost` 那张表递过去；
//   ③ 七枚 `bindingXxx` 反投影（视图里 `$appState.xxx` 的 `$` 投影搬不走）；
//   ④ 留在宿主的那几条（拿 App target 类型的：`agentShell(for:)` 绑着 `AgentShellSession` /
//      `TerminalSession` / `StartupLog`）。
//
// 为什么先转发而不是一次改到位：`makeAgentChatLoop` / `submitAgentAction` / `decideAgentAction`
// 这些调用点分布在视图 / 探针 / 判据里 —— 一次全改会与「状态归属」这一件事绑在同一笔提交里，
// 红了分不清是搬家错还是改名错。
//
// **`bindingXxx` 七枚**：这一族有七处视图走 `$appState.xxx`（`$` 投影搬不走）：
//   · `AgentChatView` 的定时面板（`isAgentSchedulePresented`）
//   · `MainWindow` 四张 sheet（智能体设置 / MCP 审批 / 审计 / 记忆）
//   · `AgentSQLPanel` / `AgentAuditPanel` / `DataTaskPanel` 的审批单（`agentApprovalRequest`）
//   · 菜单直开的扫码面板（`isQQScanPresented`）
extension AppState {

    // MARK: - 状态转发（读 / 写都落到 agentFeature 那一份，宿主不再另存）

    var agentConfiguration: AgentConfiguration {
        get { agentFeature.agentConfiguration }
        set { agentFeature.agentConfiguration = newValue }
    }

    var agentAPIKey: String? {
        get { agentFeature.agentAPIKey }
        set { agentFeature.agentAPIKey = newValue }
    }

    var hasAgentAPIKey: Bool {
        get { agentFeature.hasAgentAPIKey }
        set { agentFeature.hasAgentAPIKey = newValue }
    }

    var agentIMAppID: String {
        get { agentFeature.agentIMAppID }
        set { agentFeature.agentIMAppID = newValue }
    }

    var hasAgentIMSecret: Bool {
        get { agentFeature.hasAgentIMSecret }
        set { agentFeature.hasAgentIMSecret = newValue }
    }

    var agentIMSecretLength: Int? {
        get { agentFeature.agentIMSecretLength }
        set { agentFeature.agentIMSecretLength = newValue }
    }

    var agentIMSecretTail: String? {
        get { agentFeature.agentIMSecretTail }
        set { agentFeature.agentIMSecretTail = newValue }
    }

    var agentIMSettings: AgentIMChannelSettings {
        get { agentFeature.agentIMSettings }
        set { agentFeature.agentIMSettings = newValue }
    }

    var agentIMGatewayLine: String? {
        get { agentFeature.agentIMGatewayLine }
        set { agentFeature.agentIMGatewayLine = newValue }
    }

    var agentIMTokenPreview: String? {
        get { agentFeature.agentIMTokenPreview }
        set { agentFeature.agentIMTokenPreview = newValue }
    }

    var agentIMConnectionState: AgentIMConnectionState {
        get { agentFeature.agentIMConnectionState }
        set { agentFeature.agentIMConnectionState = newValue }
    }

    var agentIMProbeLine: String? {
        get { agentFeature.agentIMProbeLine }
        set { agentFeature.agentIMProbeLine = newValue }
    }

    var agentIMInboundTexts: [String] {
        get { agentFeature.agentIMInboundTexts }
        set { agentFeature.agentIMInboundTexts = newValue }
    }

    var agentIMLastInboundDrop: AgentIMInboundDropReason? {
        get { agentFeature.agentIMLastInboundDrop }
        set { agentFeature.agentIMLastInboundDrop = newValue }
    }

    var agentIMInboundHandled: Int {
        get { agentFeature.agentIMInboundHandled }
        set { agentFeature.agentIMInboundHandled = newValue }
    }

    var agentIMInboundReplied: Int {
        get { agentFeature.agentIMInboundReplied }
        set { agentFeature.agentIMInboundReplied = newValue }
    }

    var agentIMOutboundLine: String? {
        get { agentFeature.agentIMOutboundLine }
        set { agentFeature.agentIMOutboundLine = newValue }
    }

    var agentIMStatusBoard: AgentIMChannelStatusBoard {
        get { agentFeature.agentIMStatusBoard }
        set { agentFeature.agentIMStatusBoard = newValue }
    }

    var agentIMSelfCheckReport: AgentIMSelfCheckReport? {
        get { agentFeature.agentIMSelfCheckReport }
        set { agentFeature.agentIMSelfCheckReport = newValue }
    }

    var agentIMTaskRunner: ((AgentIMTask, AgentIMProgressReporter?) async -> AgentIMTaskRunResult)? {
        get { agentFeature.agentIMTaskRunner }
        set { agentFeature.agentIMTaskRunner = newValue }
    }

    var agentIMUserLanguage: AgentIMUserLanguage {
        get { agentFeature.agentIMUserLanguage }
        set { agentFeature.agentIMUserLanguage = newValue }
    }

    var agentIMApprovalResolver: ((AgentIMApprovalCommand.Decision) -> String)? {
        get { agentFeature.agentIMApprovalResolver }
        set { agentFeature.agentIMApprovalResolver = newValue }
    }

    var imFloodGate: AgentIMFloodGate {
        get { agentFeature.imFloodGate }
        set { agentFeature.imFloodGate = newValue }
    }

    var agentIMCommandStopHandler: (() -> Bool)? {
        get { agentFeature.agentIMCommandStopHandler }
        set { agentFeature.agentIMCommandStopHandler = newValue }
    }

    var agentIMCommandStatusProvider: (() -> Bool)? {
        get { agentFeature.agentIMCommandStatusProvider }
        set { agentFeature.agentIMCommandStatusProvider = newValue }
    }

    var agentIMAttachmentDownloader: (@Sendable (URL) async throws -> Data)? {
        get { agentFeature.agentIMAttachmentDownloader }
        set { agentFeature.agentIMAttachmentDownloader = newValue }
    }

    var agentIMTransport: AgentIMTransport? {
        get { agentFeature.agentIMTransport }
        set { agentFeature.agentIMTransport = newValue }
    }

    var agentIMProvisioner: AgentIMQQProvisioner { agentFeature.agentIMProvisioner }

    var agentIMTokenVault: AgentIMQQTokenVault { agentFeature.agentIMTokenVault }

    var agentIMResultQueue: AgentIMResultQueue { agentFeature.agentIMResultQueue }

    var agentIMInboundLedger: AgentIMInboundLedger { agentFeature.agentIMInboundLedger }

    var agentIMOutboundClient: any AgentIMOutboundHTTPClient { agentFeature.agentIMOutboundClient }

    var agentIMReplySeqLedger: AgentIMReplySeqLedger { agentFeature.agentIMReplySeqLedger }

    var agentIMRunInFlight: Bool {
        get { agentFeature.agentIMRunInFlight }
        set { agentFeature.agentIMRunInFlight = newValue }
    }

    var isAgentSettingsPresented: Bool {
        get { agentFeature.isAgentSettingsPresented }
        set { agentFeature.isAgentSettingsPresented = newValue }
    }

    var agentSettingsOpenIM: Bool {
        get { agentFeature.agentSettingsOpenIM }
        set { agentFeature.agentSettingsOpenIM = newValue }
    }

    var isQQScanPresented: Bool {
        get { agentFeature.isQQScanPresented }
        set { agentFeature.isQQScanPresented = newValue }
    }

    var isMCPApprovalPresented: Bool {
        get { agentFeature.isMCPApprovalPresented }
        set { agentFeature.isMCPApprovalPresented = newValue }
    }

    var mcpPendingApprovals: [MCPApprovalRequest] {
        get { agentFeature.mcpPendingApprovals }
        set { agentFeature.mcpPendingApprovals = newValue }
    }

    var mcpApprovalMessage: String? {
        get { agentFeature.mcpApprovalMessage }
        set { agentFeature.mcpApprovalMessage = newValue }
    }

    var mcpApprovalBadLines: Int {
        get { agentFeature.mcpApprovalBadLines }
        set { agentFeature.mcpApprovalBadLines = newValue }
    }

    var mcpApprovalWatcher: Task<Void, Never>? {
        get { agentFeature.mcpApprovalWatcher }
        set { agentFeature.mcpApprovalWatcher = newValue }
    }

    var isAgentAuditPresented: Bool {
        get { agentFeature.isAgentAuditPresented }
        set { agentFeature.isAgentAuditPresented = newValue }
    }

    var isAgentMemoryPresented: Bool {
        get { agentFeature.isAgentMemoryPresented }
        set { agentFeature.isAgentMemoryPresented = newValue }
    }

    var agentMemorySnapshot: AgentMemorySnapshot? {
        get { agentFeature.agentMemorySnapshot }
        set { agentFeature.agentMemorySnapshot = newValue }
    }

    var agentMemoryNotice: AgentMemoryNotice? {
        get { agentFeature.agentMemoryNotice }
        set { agentFeature.agentMemoryNotice = newValue }
    }

    var agentAuditRecords: [AgentActionRecord] {
        get { agentFeature.agentAuditRecords }
        set { agentFeature.agentAuditRecords = newValue }
    }

    var isAgentAuditLoading: Bool {
        get { agentFeature.isAgentAuditLoading }
        set { agentFeature.isAgentAuditLoading = newValue }
    }

    var pendingAgentApprovals: [AgentApproval] {
        get { agentFeature.pendingAgentApprovals }
        set { agentFeature.pendingAgentApprovals = newValue }
    }

    var agentApprovalRequest: AgentApproval? {
        get { agentFeature.agentApprovalRequest }
        set { agentFeature.agentApprovalRequest = newValue }
    }

    var agentAuditMessage: String? {
        get { agentFeature.agentAuditMessage }
        set { agentFeature.agentAuditMessage = newValue }
    }

    var agentAuditError: String? {
        get { agentFeature.agentAuditError }
        set { agentFeature.agentAuditError = newValue }
    }

    var agentApprovalGrants: [AgentApprovalGrant] {
        get { agentFeature.agentApprovalGrants }
        set { agentFeature.agentApprovalGrants = newValue }
    }

    var agentConfigurationStore: AgentConfigurationStore { agentFeature.agentConfigurationStore }

    var agentKeyStore: AgentKeyStore { agentFeature.agentKeyStore }

    var agentIMCredentialStore: AgentIMCredentialStore { agentFeature.agentIMCredentialStore }

    var agentAuditLogOverride: AgentAuditLog? {
        get { agentFeature.agentAuditLogOverride }
        set { agentFeature.agentAuditLogOverride = newValue }
    }

    var agentAuditLog: AgentAuditLog { agentFeature.agentAuditLog }

    /// 外部调用审批队列的落点（`MCPApprovalStore.defaultStore()`，队列位置由 Core 给）。
    var mcpApprovalStore: MCPApprovalStore { agentFeature.mcpApprovalStore }

    var agentWebSearchBackend: AgentWebSearchConfig.Backend {
        get { agentFeature.agentWebSearchBackend }
        set { agentFeature.agentWebSearchBackend = newValue }
    }

    var agentWebSearchConfig: AgentWebSearchConfig { agentFeature.agentWebSearchConfig }

    var agentWebSearchBackendLine: String { agentFeature.agentWebSearchBackendLine }

    var agentIMReadiness: AgentIMReadiness { agentFeature.agentIMReadiness }

    var agentIMStatusKind: AgentIMStatusKind { agentFeature.agentIMStatusKind }

    var agentIMLanguage: AppLanguage { agentFeature.agentIMLanguage }

    var agentIMTokenLine: String { agentFeature.agentIMTokenLine }

    var imFileInbox: AgentIMFileInbox? {
        get { agentFeature.imFileInbox }
        set { agentFeature.imFileInbox = newValue }
    }

    var imFileInboxTimer: Timer? {
        get { agentFeature.imFileInboxTimer }
        set { agentFeature.imFileInboxTimer = newValue }
    }

    var isAgentIMLocalTestMode: Bool { agentFeature.isAgentIMLocalTestMode }

    var imLocalResultFileURL: URL { agentFeature.imLocalResultFileURL }

    var agentIMLastInbound: AgentIMInboundMessage? {
        get { agentFeature.agentIMLastInbound }
        set { agentFeature.agentIMLastInbound = newValue }
    }

    var agentIMLastChatStore: AgentIMLastChatStore { agentFeature.agentIMLastChatStore }

    var agentIMUsesRelay: Bool { agentFeature.agentIMUsesRelay }

    var agentIMStatusReadings: [AgentIMStatusReading] { agentFeature.agentIMStatusReadings }

    var agentProfiles: [AgentProfile] { agentFeature.agentProfiles }

    var activeAgentProfile: AgentProfile? { agentFeature.activeAgentProfile }

    var activeAgentProfileID: String? { agentFeature.activeAgentProfileID }

    var agentGuardPolicy: AgentGuardPolicy { agentFeature.agentGuardPolicy }

    var agentChatEndpointState: AgentChatEndpointState { agentFeature.agentChatEndpointState }

    var agentMeterInput: AgentMeterInput { agentFeature.agentMeterInput }

    var agentWorkspaceFactsProvider: (@MainActor () -> AgentWorkspaceFacts)? {
        get { agentFeature.agentWorkspaceFactsProvider }
        set { agentFeature.agentWorkspaceFactsProvider = newValue }
    }

    var agentMCPBridge: MCPClientBridge? {
        get { agentFeature.agentMCPBridge }
        set { agentFeature.agentMCPBridge = newValue }
    }

    var agentMCPRegistry: AgentToolRegistry? {
        get { agentFeature.agentMCPRegistry }
        set { agentFeature.agentMCPRegistry = newValue }
    }

    var agentMCPReports: [MCPClientServerReport] {
        get { agentFeature.agentMCPReports }
        set { agentFeature.agentMCPReports = newValue }
    }

    var agentMCPLoadError: String? {
        get { agentFeature.agentMCPLoadError }
        set { agentFeature.agentMCPLoadError = newValue }
    }

    var agentMCPConfiguration: MCPClientConfiguration {
        get { agentFeature.agentMCPConfiguration }
        set { agentFeature.agentMCPConfiguration = newValue }
    }

    var agentMCPConfigurationLoaded: Bool {
        get { agentFeature.agentMCPConfigurationLoaded }
        set { agentFeature.agentMCPConfigurationLoaded = newValue }
    }

    var agentMemoryDesk: AgentMemoryDesk? { agentFeature.agentMemoryDesk }

    var agentApprovalWaiters: [String: [CheckedContinuation<Bool, Never>]] {
        get { agentFeature.agentApprovalWaiters }
        set { agentFeature.agentApprovalWaiters = newValue }
    }

    var agentPendingGrants: [String: AgentApprovalTier] {
        get { agentFeature.agentPendingGrants }
        set { agentFeature.agentPendingGrants = newValue }
    }

    var agentDecisionTiers: [String: AgentApprovalTier] {
        get { agentFeature.agentDecisionTiers }
        set { agentFeature.agentDecisionTiers = newValue }
    }

    var agentApprovalGrantStore: AgentApprovalGrantStore {
        get { agentFeature.agentApprovalGrantStore }
        set { agentFeature.agentApprovalGrantStore = newValue }
    }

    var agentApprovalCurrentSessionID: String {
        get { agentFeature.agentApprovalCurrentSessionID }
        set { agentFeature.agentApprovalCurrentSessionID = newValue }
    }

    var agentEditJournal: AgentEditJournal {
        get { agentFeature.agentEditJournal }
        set { agentFeature.agentEditJournal = newValue }
    }

    var agentBatchRevert: AgentBatchRevertState {
        get { agentFeature.agentBatchRevert }
        set { agentFeature.agentBatchRevert = newValue }
    }

    var agentBatchRedo: AgentWriteBatchStore? {
        get { agentFeature.agentBatchRedo }
        set { agentFeature.agentBatchRedo = newValue }
    }

    var agentBatchRevertPending: Int { agentFeature.agentBatchRevertPending }

    var wishDelivery: WishProposal? {
        get { agentFeature.wishDelivery }
        set { agentFeature.wishDelivery = newValue }
    }

    var wishDeliveryValidation: WishValidation? {
        get { agentFeature.wishDeliveryValidation }
        set { agentFeature.wishDeliveryValidation = newValue }
    }

    var agentActionContext: AgentActionRecord.Context { agentFeature.agentActionContext }

    var agentQuotaLedger: AgentQuotaLedger {
        get { agentFeature.agentQuotaLedger }
        set { agentFeature.agentQuotaLedger = newValue }
    }

    var agentQuotaLedgerDegraded: Bool {
        get { agentFeature.agentQuotaLedgerDegraded }
        set { agentFeature.agentQuotaLedgerDegraded = newValue }
    }

    var agentQuotaLedgerLoaded: Bool {
        get { agentFeature.agentQuotaLedgerLoaded }
        set { agentFeature.agentQuotaLedgerLoaded = newValue }
    }

    var agentQuotaLedgerStore: AgentQuotaLedgerStore { agentFeature.agentQuotaLedgerStore }

    var agentRuntimeConfigFile: AgentRuntimeConfigFile { agentFeature.agentRuntimeConfigFile }

    var agentDailyUsageLedger: AgentDailyUsageLedger { agentFeature.agentDailyUsageLedger }

    var agentRuntimeConfig: AgentConfigStore {
        get { agentFeature.agentRuntimeConfig }
        set { agentFeature.agentRuntimeConfig = newValue }
    }

    var agentRuntimeConfigState: AgentRuntimeConfigFile.LoadState {
        get { agentFeature.agentRuntimeConfigState }
        set { agentFeature.agentRuntimeConfigState = newValue }
    }

    var agentRuntimeConfigLoaded: Bool {
        get { agentFeature.agentRuntimeConfigLoaded }
        set { agentFeature.agentRuntimeConfigLoaded = newValue }
    }

    var agentToolWhitelistUnknown: [String] {
        get { agentFeature.agentToolWhitelistUnknown }
        set { agentFeature.agentToolWhitelistUnknown = newValue }
    }

    var agentExtensionProblems: [AgentExtensionCatalogProblem] {
        get { agentFeature.agentExtensionProblems }
        set { agentFeature.agentExtensionProblems = newValue }
    }

    var agentExtensionDirectory: URL { agentFeature.agentExtensionDirectory }

    var agentExtensionDesk: AgentExtensionDesk {
        get { agentFeature.agentExtensionDesk }
        set { agentFeature.agentExtensionDesk = newValue }
    }

    var agentExtensionLastUninstall: AgentExtensionUninstallReceipt? {
        get { agentFeature.agentExtensionLastUninstall }
        set { agentFeature.agentExtensionLastUninstall = newValue }
    }

    var agentDisplayPreferencesDirectoryOverride: URL? {
        get { agentFeature.agentDisplayPreferencesDirectoryOverride }
        set { agentFeature.agentDisplayPreferencesDirectoryOverride = newValue }
    }

    var agentDisplayPreferencesFile: AgentDisplayPreferencesFile { agentFeature.agentDisplayPreferencesFile }

    var agentDisplayPreferences: AgentDisplayPreferences {
        get { agentFeature.agentDisplayPreferences }
        set { agentFeature.agentDisplayPreferences = newValue }
    }

    var agentDisplayPreferencesState: AgentDisplayPreferencesFile.LoadState {
        get { agentFeature.agentDisplayPreferencesState }
        set { agentFeature.agentDisplayPreferencesState = newValue }
    }

    var agentDisplayPreferencesLoaded: Bool {
        get { agentFeature.agentDisplayPreferencesLoaded }
        set { agentFeature.agentDisplayPreferencesLoaded = newValue }
    }

    var agentSchedules: [AgentScheduleEntry] {
        get { agentFeature.agentSchedules }
        set { agentFeature.agentSchedules = newValue }
    }

    var agentScheduleRuns: [AgentScheduleRunRecord] {
        get { agentFeature.agentScheduleRuns }
        set { agentFeature.agentScheduleRuns = newValue }
    }

    var agentScheduleDecisions: [UUID: ScheduleDecision] {
        get { agentFeature.agentScheduleDecisions }
        set { agentFeature.agentScheduleDecisions = newValue }
    }

    var agentScheduleMissedEntryID: UUID? {
        get { agentFeature.agentScheduleMissedEntryID }
        set { agentFeature.agentScheduleMissedEntryID = newValue }
    }

    var isAgentSchedulePresented: Bool {
        get { agentFeature.isAgentSchedulePresented }
        set { agentFeature.isAgentSchedulePresented = newValue }
    }

    var agentScheduleStore: AgentScheduleStore { agentFeature.agentScheduleStore }

    var agentScheduleTicker: Task<Void, Never>? {
        get { agentFeature.agentScheduleTicker }
        set { agentFeature.agentScheduleTicker = newValue }
    }

    var agentScheduleLastAttempts: [UUID: Date] {
        get { agentFeature.agentScheduleLastAttempts }
        set { agentFeature.agentScheduleLastAttempts = newValue }
    }

    var agentScheduleRunner: ((AgentScheduleEntry, Date) async -> Bool)? {
        get { agentFeature.agentScheduleRunner }
        set { agentFeature.agentScheduleRunner = newValue }
    }

    // MARK: - 视图绑定（`$` 投影只有这七处）

    var bindingAgentApprovalRequest: Binding<AgentApproval?> { binding(\.agentApprovalRequest) }
    var bindingIsAgentAuditPresented: Binding<Bool> { binding(\.isAgentAuditPresented) }
    var bindingIsAgentMemoryPresented: Binding<Bool> { binding(\.isAgentMemoryPresented) }
    var bindingIsAgentSchedulePresented: Binding<Bool> { binding(\.isAgentSchedulePresented) }
    var bindingIsAgentSettingsPresented: Binding<Bool> { binding(\.isAgentSettingsPresented) }
    var bindingIsMCPApprovalPresented: Binding<Bool> { binding(\.isMCPApprovalPresented) }
    var bindingIsQQScanPresented: Binding<Bool> { binding(\.isQQScanPresented) }

    private func binding<T>(_ keyPath: ReferenceWritableKeyPath<AppState, T>) -> Binding<T> {
        Binding(
            get: { self[keyPath: keyPath] },
            set: { self[keyPath: keyPath] = $0 }
        )
    }

    // MARK: - 名字对齐（旧读法仍成立）

    // 原来嵌在 `AppState` 里的四个结论枚举随族搬进 `DoyahAgentCore.AgentFeature`
    // （`AgentFeature.swift`）—— `AppState.AgentProfileActionResult` 与文件里不带前缀的读法仍成立。
    typealias AgentProfileActionResult = AgentFeature.AgentProfileActionResult
    typealias AgentBatchRevertError = AgentFeature.AgentBatchRevertError
    typealias AgentRuntimeConfigSaveResult = AgentFeature.AgentRuntimeConfigSaveResult
    typealias AgentDisplaySaveResult = AgentFeature.AgentDisplaySaveResult

    // MARK: - 操作转发（下一批删）

    func agentIMReplyLanguage() -> AppLanguage {
        agentFeature.agentIMReplyLanguage()
    }

    func saveAgentWebSearchKey(_ key: String) -> String {
        agentFeature.saveAgentWebSearchKey(key)
    }

    func loadAgentConfiguration() async {
        await agentFeature.loadAgentConfiguration()
    }

    func refreshAgentIMCredentials() {
        agentFeature.refreshAgentIMCredentials()
    }

    @discardableResult
    func saveAgentIMCredentials(appID: String, secret: String?, clearFirst: Bool = false) -> Bool {
        agentFeature.saveAgentIMCredentials(appID: appID, secret: secret, clearFirst: clearFirst)
    }

    @discardableResult
    func saveAgentIMSettings(environment: AgentIMQQEnvironment?,
                             relayURL: String,
                             receiveTasks: Bool) -> Bool {
        agentFeature.saveAgentIMSettings(environment: environment, relayURL: relayURL, receiveTasks: receiveTasks)
    }

    func fetchAgentIMQQToken() async throws -> AgentIMQQToken {
        try await agentFeature.fetchAgentIMQQToken()
    }

    func provisionAgentIM() async throws -> AgentIMQQProvisioning {
        try await agentFeature.provisionAgentIM()
    }

    func recordAgentIMProvisioning(_ provisioning: AgentIMQQProvisioning) {
        agentFeature.recordAgentIMProvisioning(provisioning)
    }

    func makeAgentIMQQHandshake(fallbackToken: AgentIMQQToken) -> AgentIMGatewayHandshake {
        agentFeature.makeAgentIMQQHandshake(fallbackToken: fallbackToken)
    }

    func startAgentIMFileInboxIfConfigured() {
        agentFeature.startAgentIMFileInboxIfConfigured()
    }

    func pumpAgentIMFileInbox() {
        agentFeature.pumpAgentIMFileInbox()
    }

    func startAgentIMIfConfigured() {
        agentFeature.startAgentIMIfConfigured()
    }

    func connectAgentIM() {
        agentFeature.connectAgentIM()
    }

    func startAgentIMTransport(with provisioning: AgentIMQQProvisioning) {
        agentFeature.startAgentIMTransport(with: provisioning)
    }

    func disconnectAgentIM(reason: String = "stopped") {
        agentFeature.disconnectAgentIM(reason: reason)
    }

    func testAgentIMConnection() async -> String {
        await agentFeature.testAgentIMConnection()
    }

    func handleAgentIMCommand(_ command: AgentIMCommand, replyLanguage language: AppLanguage) {
        agentFeature.handleAgentIMCommand(command, replyLanguage: language)
    }

    func ackAgentIMInteraction(_ interaction: AgentIMInteraction) async {
        await agentFeature.ackAgentIMInteraction(interaction)
    }

    func storeAgentIMAttachments(_ attachments: [AgentIMInboundAttachment]) async -> [AgentIMInboundAttachment] {
        await agentFeature.storeAgentIMAttachments(attachments)
    }

    func acceptAgentIMInbound(_ frame: AgentIMInboundFrame) {
        agentFeature.acceptAgentIMInbound(frame)
    }

    func makeAgentIMInboundRunner() -> AgentIMInboundRunner {
        agentFeature.makeAgentIMInboundRunner()
    }

    func runAgentIMTask(_ task: AgentIMTask,
                                progress: AgentIMProgressReporter?) async -> AgentIMTaskRunResult {
        await agentFeature.runAgentIMTask(task, progress: progress)
    }

    func pushAgentIMApprovalRequest(_ notice: AgentChatModel.IMApprovalNotice) {
        agentFeature.pushAgentIMApprovalRequest(notice)
    }

    func deliverAgentIMLateText(_ text: String, keyboardJSON: String? = nil) {
        agentFeature.deliverAgentIMLateText(text, keyboardJSON: keyboardJSON)
    }

    func enqueueAgentIMText(_ text: String, keyboardJSON: String?,
                                    target: AgentIMOutboundTarget, chatID: String,
                                    replyTo: String?) {
        agentFeature.enqueueAgentIMText(text, keyboardJSON: keyboardJSON, target: target, chatID: chatID, replyTo: replyTo)
    }

    func recordAgentIMTurnFailure(detail: String, diagnostics: String) async {
        await agentFeature.recordAgentIMTurnFailure(detail: detail, diagnostics: diagnostics)
    }

    func sendAgentIMMedia(paths: [String], target: AgentIMOutboundTarget,
                                  replyTo: String?) async {
        await agentFeature.sendAgentIMMedia(paths: paths, target: target, replyTo: replyTo)
    }

    func deliverAgentIMResult(_ entry: AgentIMResultQueue.Entry) async -> Bool {
        await agentFeature.deliverAgentIMResult(entry)
    }

    func makeAgentIMOutboundSender() -> AgentIMOutboundSender? {
        agentFeature.makeAgentIMOutboundSender()
    }

    func flushAgentIMOutboundQueue() async {
        await agentFeature.flushAgentIMOutboundQueue()
    }

    func recordAgentIMInbound(_ outcome: AgentIMInboundOutcome, message: AgentIMInboundMessage) {
        agentFeature.recordAgentIMInbound(outcome, message: message)
    }

    func runAgentIMFiveRingSelfCheck() async -> AgentIMSelfCheckReport {
        await agentFeature.runAgentIMFiveRingSelfCheck()
    }

    func appendAgentIMInboundText(_ text: String) {
        agentFeature.appendAgentIMInboundText(text)
    }

    @discardableResult
    func saveAgentConfiguration(_ incoming: AgentConfiguration, apiKey: String?) async -> Bool {
        await agentFeature.saveAgentConfiguration(incoming, apiKey: apiKey)
    }

    func agentKeyStore(forProfile profile: AgentProfile?) -> AgentKeyStore {
        agentFeature.agentKeyStore(forProfile: profile)
    }

    func storedAgentKey(for profile: AgentProfile?) -> String? {
        agentFeature.storedAgentKey(for: profile)
    }

    func refreshActiveAgentKey() {
        agentFeature.refreshActiveAgentKey()
    }

    @discardableResult
    func updateActiveAgentProfile(endpoint: String, model: String,
                                  timeoutSeconds: TimeInterval,
                                  pricing: AgentModelPricing?,
                                  name: String? = nil,
                                  presetID: String? = nil) async -> Bool {
        await agentFeature.updateActiveAgentProfile(endpoint: endpoint, model: model, timeoutSeconds: timeoutSeconds, pricing: pricing, name: name, presetID: presetID)
    }

    @discardableResult
    func selectAgentProfile(id: String) async -> Bool {
        await agentFeature.selectAgentProfile(id: id)
    }

    @discardableResult
    func addAgentProfile(name: String? = nil) async -> AgentProfileActionResult {
        await agentFeature.addAgentProfile(name: name)
    }

    @discardableResult
    func duplicateAgentProfile(id: String, name: String? = nil) async -> AgentProfileActionResult {
        await agentFeature.duplicateAgentProfile(id: id, name: name)
    }

    @discardableResult
    func deleteAgentProfile(id: String) async -> AgentProfileActionResult {
        await agentFeature.deleteAgentProfile(id: id)
    }

    @discardableResult
    func renameAgentProfile(id: String, name: String) async -> Bool {
        await agentFeature.renameAgentProfile(id: id, name: name)
    }

    @discardableResult
    func loadAgentMCPConfiguration() -> MCPClientConfiguration {
        agentFeature.loadAgentMCPConfiguration()
    }

    @discardableResult
    func saveAgentMCPConfiguration(_ configuration: MCPClientConfiguration) -> MCPClientConfigurationError? {
        agentFeature.saveAgentMCPConfiguration(configuration)
    }

    @discardableResult
    func connectAgentMCPNow() async -> [MCPClientServerReport] {
        await agentFeature.connectAgentMCPNow()
    }

    func agentMCPReady() async -> (registry: AgentToolRegistry, bridge: MCPClientBridge?) {
        await agentFeature.agentMCPReady()
    }

    func resetAgentMCP() {
        agentFeature.resetAgentMCP()
    }

    func refreshAgentMemory(now: Date = Date()) {
        agentFeature.refreshAgentMemory(now: now)
    }

    func openAgentMemory() {
        agentFeature.openAgentMemory()
    }

    @discardableResult
    func rememberAgentMemoryFromPrompt(_ prompt: String,
                                       workspacePath: String,
                                       round: Int? = nil,
                                       at date: Date = Date()) -> AgentMemoryNotice? {
        agentFeature.rememberAgentMemoryFromPrompt(prompt, workspacePath: workspacePath, round: round, at: date)
    }

    func deleteAgentMemory(id: String) {
        agentFeature.deleteAgentMemory(id: id)
    }

    func clearAgentMemory() {
        agentFeature.clearAgentMemory()
    }

    func rebuildAgentMemoryIndex() {
        agentFeature.rebuildAgentMemoryIndex()
    }

    func makeAgentChatLoop(prompt: String,
                           history: [LLMTurn] = [],
                           sessionID: String,
                           workspacePath: String,
                           checkpointScopeID: String? = nil,
                           observer: any AgentLoopObserver) async -> (loop: AgentLoop, context: AgentLoopContext)? {
        await agentFeature.makeAgentChatLoop(prompt: prompt, history: history, sessionID: sessionID, workspacePath: workspacePath, checkpointScopeID: checkpointScopeID, observer: observer)
    }

    func awaitAgentApproval(_ request: AgentApprovalRequest, sessionID: String) async -> Bool {
        await agentFeature.awaitAgentApproval(request, sessionID: sessionID)
    }

    @discardableResult
    func rememberAgentApprovalGrant(_ request: AgentApprovalRequest, tier: AgentApprovalTier,
                                    sessionID: String) -> AgentApprovalGrant? {
        agentFeature.rememberAgentApprovalGrant(request, tier: tier, sessionID: sessionID)
    }

    func refreshAgentApprovalGrants() {
        agentFeature.refreshAgentApprovalGrants()
    }

    func loadAgentApprovalGrants() {
        agentFeature.loadAgentApprovalGrants()
    }

    func revokeAgentApprovalGrant(id: String) {
        agentFeature.revokeAgentApprovalGrant(id: id)
    }

    func revokeAllAgentApprovalGrants() {
        agentFeature.revokeAllAgentApprovalGrants()
    }

    func endAgentApprovalSession(_ sessionID: String) {
        agentFeature.endAgentApprovalSession(sessionID)
    }

    func resolveAgentApproval(fingerprint: String?, granted: Bool, tier: AgentApprovalTier = .once) {
        agentFeature.resolveAgentApproval(fingerprint: fingerprint, granted: granted, tier: tier)
    }

    func runAgentDatabaseQuery(_ sql: String) async throws -> AgentQueryExecution {
        try await agentFeature.runAgentDatabaseQuery(sql)
    }

    func applyAgentChatApproval(card: AgentToolCard, workspacePath: String,
                                tier: AgentApprovalTier = .once) async -> AgentChatModel.ApplyResult {
        await agentFeature.applyAgentChatApproval(card: card, workspacePath: workspacePath, tier: tier)
    }

    func undoAgentChatApproval(card: AgentToolCard, workspacePath: String) async -> AgentChatModel.UndoResult {
        await agentFeature.undoAgentChatApproval(card: card, workspacePath: workspacePath)
    }

    func revertAgentBatch(workspacePath: String) async -> AgentChatModel.UndoResult {
        await agentFeature.revertAgentBatch(workspacePath: workspacePath)
    }

    func redoAgentBatchRevert(workspacePath: String) async -> AgentChatModel.UndoResult {
        await agentFeature.redoAgentBatchRevert(workspacePath: workspacePath)
    }

    func syncAgentBatchRevertState(lastFailure: String? = nil) {
        agentFeature.syncAgentBatchRevertState(lastFailure: lastFailure)
    }

    func runAgentBatch(_ snapshots: [AgentWriteSnapshot],
                               root: URL) throws
        -> (result: (applied: Int, conflicts: [AgentRevertStep]), inverse: [AgentWriteSnapshot], moved: [String]) {
        try agentFeature.runAgentBatch(snapshots, root: root)
    }

    func agentBatchReader(root: URL) -> (String) -> String? {
        agentFeature.agentBatchReader(root: root)
    }

    @discardableResult
    func saveAgentGuardPolicy(_ policy: AgentGuardPolicy) async -> Bool {
        await agentFeature.saveAgentGuardPolicy(policy)
    }

    func refreshAgentAudit() async {
        await agentFeature.refreshAgentAudit()
    }

    func clearAgentAudit() async {
        await agentFeature.clearAgentAudit()
    }

    func exportAgentAudit(format: AgentAuditExportFormat) async -> Bool {
        await agentFeature.exportAgentAudit(format: format)
    }

    @discardableResult
    func submitAgentAction(_ sql: String) async -> AgentActionSubmission {
        await agentFeature.submitAgentAction(sql)
    }

    func estimateAgentPlanRows(for sql: String) async -> AgentPlanRows.Estimate {
        await agentFeature.estimateAgentPlanRows(for: sql)
    }

    func approveAgentAction(id: UUID, note: String? = nil, tier: AgentApprovalTier = .once) async {
        await agentFeature.approveAgentAction(id: id, note: note, tier: tier)
    }

    static func agentApprovalRequest(for record: AgentActionRecord) -> AgentApprovalRequest? {
        AgentFeature.agentApprovalRequest(for: record)
    }

    func rejectAgentAction(id: UUID, note: String? = nil) async {
        await agentFeature.rejectAgentAction(id: id, note: note)
    }

    func presentAgentApproval(_ approval: AgentApproval) {
        agentFeature.presentAgentApproval(approval)
    }

    func dismissAgentApprovalSheet() {
        agentFeature.dismissAgentApprovalSheet()
    }

    func appendAgentAudit(_ record: AgentActionRecord) async {
        await agentFeature.appendAgentAudit(record)
    }

    func recordAgentSlashAudit(_ record: AgentActionRecord) async {
        await agentFeature.recordAgentSlashAudit(record)
    }

    func applyAgentSlashConfigChange(kind: AgentSlashCommandKind, argument: String) -> Bool {
        agentFeature.applyAgentSlashConfigChange(kind: kind, argument: argument)
    }

    func decideAgentAction(id: UUID, approve: Bool, note: String?) async {
        await agentFeature.decideAgentAction(id: id, approve: approve, note: note)
    }

    func executeApprovedAgentAction(_ sql: String) async throws -> Int? {
        try await agentFeature.executeApprovedAgentAction(sql)
    }

    func agentSchemaSummaryWithTimeout(seconds: UInt64 = 3) async -> AgentSQLGenerator.SchemaSummary? {
        await agentFeature.agentSchemaSummaryWithTimeout(seconds: seconds)
    }

    func agentSchemaSummary(includeTableList: Bool) async throws -> AgentSQLGenerator.SchemaSummary {
        try await agentFeature.agentSchemaSummary(includeTableList: includeTableList)
    }

    func agentColumnSpecs(
        table: String,
        schema: String?,
        database: String,
        configuration: ConnectionConfig,
        dialect: any SQLDialect
    ) async throws -> [ColumnMeta] {
        try await agentFeature.agentColumnSpecs(table: table, schema: schema, database: database, configuration: configuration, dialect: dialect)
    }

    @discardableResult
    func loadAgentQuotaLedgerIfNeeded() -> AgentQuotaLedger {
        agentFeature.loadAgentQuotaLedgerIfNeeded()
    }

    func agentQuotaLedgerForNextCall() -> AgentQuotaLedger {
        agentFeature.agentQuotaLedgerForNextCall()
    }

    func recordAgentQuota(_ ledger: AgentQuotaLedger) {
        agentFeature.recordAgentQuota(ledger)
    }

    func recordAgentChatQuota(_ ledger: AgentQuotaLedger) {
        agentFeature.recordAgentChatQuota(ledger)
    }

    func resetAgentQuotaUsage() {
        agentFeature.resetAgentQuotaUsage()
    }

    func agentQuotaUsageReading() -> (ledger: AgentQuotaLedger, degraded: Bool) {
        agentFeature.agentQuotaUsageReading()
    }

    func rescanAgentExtensions() {
        agentFeature.rescanAgentExtensions()
    }

    func uninstallAgentExtension(pluginID: String) {
        agentFeature.uninstallAgentExtension(pluginID: pluginID)
    }

    func loadAgentRuntimeConfigIfNeeded() {
        agentFeature.loadAgentRuntimeConfigIfNeeded()
    }

    func saveAgentRuntimeConfig(draft: AgentRuntimeConfigDraft, reason: String) -> AgentRuntimeConfigSaveResult {
        agentFeature.saveAgentRuntimeConfig(draft: draft, reason: reason)
    }

    func agentDailyQuotaVerdict() -> AgentDailyUsageLedger.Verdict {
        agentFeature.agentDailyQuotaVerdict()
    }

    func recordAgentDailyTokens(_ tokens: Int) {
        agentFeature.recordAgentDailyTokens(tokens)
    }

    func agentDailyTokenReading() -> (used: Int, quota: Int, degraded: Bool) {
        agentFeature.agentDailyTokenReading()
    }

    func loadAgentDisplayPreferencesIfNeeded() {
        agentFeature.loadAgentDisplayPreferencesIfNeeded()
    }

    func setAgentDisplay(key: AgentDisplayKey, value: String) -> AgentDisplaySaveResult {
        agentFeature.setAgentDisplay(key: key, value: value)
    }

    func resetAgentDisplayPreferences() -> AgentDisplaySaveResult {
        agentFeature.resetAgentDisplayPreferences()
    }

    func generateAgentSQL(
        instruction: String,
        schema: AgentSQLGenerator.SchemaSummary,
        currentStatement: String?,
        observation: AgentObservation? = nil
    ) async throws -> AgentSQLGenerator.Result {
        try await agentFeature.generateAgentSQL(instruction: instruction, schema: schema, currentStatement: currentStatement, observation: observation)
    }

    func recordAgentModelCall(
        summary: String,
        outcome: AgentActionRecord.Outcome,
        since start: Date,
        detail: String? = nil
    ) async {
        await agentFeature.recordAgentModelCall(summary: summary, outcome: outcome, since: start, detail: detail)
    }

    func testAgentProfileConnection(_ draft: AgentProfile,
                                    apiKeyOverride: String? = nil) async -> AgentConnectionOutcome {
        await agentFeature.testAgentProfileConnection(draft, apiKeyOverride: apiKeyOverride)
    }

    func agentModelCandidates(for draft: AgentProfile,
                              apiKeyOverride: String? = nil) async -> AgentModelListOutcome {
        await agentFeature.agentModelCandidates(for: draft, apiKeyOverride: apiKeyOverride)
    }

    func startAgentScheduleTicker() {
        agentFeature.startAgentScheduleTicker()
    }

    func stopAgentScheduleTicker() {
        agentFeature.stopAgentScheduleTicker()
    }

    func loadAgentSchedules() async {
        await agentFeature.loadAgentSchedules()
    }

    func saveAgentSchedule(_ entry: AgentScheduleEntry) async {
        await agentFeature.saveAgentSchedule(entry)
    }

    func setAgentScheduleEnabled(_ isEnabled: Bool, id: UUID) async {
        await agentFeature.setAgentScheduleEnabled(isEnabled, id: id)
    }

    func deleteAgentSchedule(id: UUID) async {
        await agentFeature.deleteAgentSchedule(id: id)
    }

    func agentScheduleLastSuccessfulRun(for entryID: UUID) -> Date? {
        agentFeature.agentScheduleLastSuccessfulRun(for: entryID)
    }

    func agentScheduleLatestRun(for entryID: UUID) -> AgentScheduleRunRecord? {
        agentFeature.agentScheduleLatestRun(for: entryID)
    }

    func agentScheduleDecision(for entry: AgentScheduleEntry, now: Date = Date()) -> ScheduleDecision {
        agentFeature.agentScheduleDecision(for: entry, now: now)
    }

    func refreshAgentScheduleDecisions() {
        agentFeature.refreshAgentScheduleDecisions()
    }

    func runMissedAgentScheduleNow() async {
        await agentFeature.runMissedAgentScheduleNow()
    }

    func dismissAgentScheduleMissed() {
        agentFeature.dismissAgentScheduleMissed()
    }

    func tickAgentSchedules() async {
        await agentFeature.tickAgentSchedules()
    }

    func applyAgentSchedulePlan(_ plan: AgentScheduleRunPlan, entry: AgentScheduleEntry) async {
        await agentFeature.applyAgentSchedulePlan(plan, entry: entry)
    }

    func openMCPApprovals() {
        agentFeature.openMCPApprovals()
    }

    func closeMCPApprovals() {
        agentFeature.closeMCPApprovals()
    }

    func startMCPApprovalWatching() {
        agentFeature.startMCPApprovalWatching()
    }

    func refreshMCPApprovals() {
        agentFeature.refreshMCPApprovals()
    }

    func decideMCPApproval(requestID: String, approved: Bool) {
        agentFeature.decideMCPApproval(requestID: requestID, approved: approved)
    }

    // MARK: - 从宿主类体搬出来的那几条（原来不在族文件里，随族搬进 `AgentFeature`）

    func fileExists(at path: String, root: URL) -> Bool {
        agentFeature.fileExists(at: path, root: root)
    }

    func syncWishDelivery() {
        agentFeature.syncWishDelivery()
    }

    func highRiskPlan(for record: AgentActionRecord) -> HighRiskTaskApproval.Plan? {
        agentFeature.highRiskPlan(for: record)
    }

    func estimateHighRiskPlan(_ plan: HighRiskTaskApproval.Plan) async -> HighRiskTaskApproval.Plan {
        await agentFeature.estimateHighRiskPlan(plan)
    }

    func isMissed(_ decision: ScheduleDecision?) -> Bool {
        agentFeature.isMissed(decision)
    }

    // MARK: - 留在宿主的一条（拿 App target 类型的，不进 AgentFeature）

    /// **Agent 那条 shell**：每个工作区根一条，建一次复用（`cd` / 变量才能延续）。
    ///
    /// 第一次要到它时建会话并通知宿主开一个终端页签 —— 于是「命令在 Terminal 里跑」
    /// 不是一句说法，而是人能在面板上看见的那条会话。
    func agentShell(for workspacePath: String) -> AgentShellSession {
        if let existing = agentShellSessions[workspacePath] { return existing }
        let shell = AgentShellSession(workingDirectory: workspacePath)
        agentShellSessions[workspacePath] = shell
        _ = shell.startIfNeeded()
        onAgentShellReady?(shell)
        return shell
    }
}

// MARK: - 宿主能力（Agent 族向宿主借的那些）

extension AppState: AgentHost {

    // `reportStatus` / `reportError` / `text` / `errorText`
    // **已由 `App/Features/Connection/AppState+Connection.swift` 按 `ConnectionHost` 实现过** ——
    // 协议要同一组形状，实现只留一处（两处各写一遍就是两份措辞来源，迟早一边改一边忘）。
    //
    // 其余成员 —— `effectiveLanguage` / `statusMessage` / `errorMessage` / `selectedConnection` /
    // `selectedTab` / `appearanceMode` / `webSecretStore` / `pendingDataTaskRuns` /
    // `canCreateDatabase` / `ensureService(for:database:)` / `queryDatabase(for:)` /
    // `currentDatabaseName(for:)` / `runSingleQuery(_:on:)` / `runStatementsCountingAffected(_:databaseType:on:)` /
    // `syncEditorBuffer(path:root:)` / `migrateLegacySecretsIfNeeded()` /
    // `reconcileKeychainCredentials()` / `failDataTaskRun(_:message:)` /
    // `finishApprovedDataTaskRun(_:rowsWritten:)` / `rejectDataTaskRun(_:message:)` /
    // `persistProfileMutation(_:)`
    // **宿主本来就有**，直接满足协议 —— 这里不许再写一遍转发，否则方法转发到自己身上就是无限递归。

    /// 工作区根的路径（记忆工作面与交付面按它算）。
    var workspaceRootPath: String {
        WorkspaceStore.shared.rootPath ?? ""
    }

    /// 配置被拒时的「人话」（`AgentConfigRejectionText` 在 App target）。
    func agentConfigRejectionLine(for error: AgentConfigError) -> String {
        AgentConfigRejectionText.line(for: error)
    }

    /// `/theme <参数>` 的参数解析（`AgentSlashThemeArgument` 在 App target）。
    func agentSlashThemePreference(from argument: String) -> AppearancePreference? {
        AgentSlashThemeArgument.preference(from: argument)
    }

    /// 宿主那把真实命令执行器（绑着 App 的 `AgentShellSession` / PTY 终端）。
    func agentCommandRunner(for workspacePath: String, limits: AgentCommandLimits) -> any AgentCommandRunner {
        var runner = AgentLocalCommandRunner(shell: agentShell(for: workspacePath))
        runner.limits = limits
        return runner
    }
}

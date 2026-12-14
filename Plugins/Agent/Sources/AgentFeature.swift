import Combine
import Foundation
import DoyahCore
import DoyahPlatform
import DoyahQueryCore

/// 宿主的「常驻口径要重算」通知名。
///
/// 字面量与 `App/StudioResidency.swift` 的 `Notification.Name.doyahResidencyInputsChanged` 同一条；
/// 那个扩展在 App target，插件看不见 ⇒ 这里只留同一个名字（通知按字符串匹配，post 与观察方对得上）。
let residencyInputsChanged = Notification.Name("doyah.residency.inputsChanged")

/// 宿主（`AppState`）要替 Agent 族做的事（**方向：Agent 族 ⇒ 宿主**，只在需要宿主能力时回调）。
///
/// 与连接 / 待办 / 导出 / 元数据 / 查询 / 笔记 / 工作区七族同一套手法：用协议而不是把 `AppState`
/// 传进来。这张表 = 「这一族到底向宿主借了什么」的完整清单：跨族共享状态（状态栏 / 错误条 /
/// 选中连接 / 选中页签 / 外观 / 联网 key 的落盘 / 数据任务待确认表 / 工作区根 / 建库权限）、
/// 别的族的入口（取服务 / 跑语句 / 写编辑器缓冲 / 数据任务收尾 / 档变更落盘）、以及**留在
/// 宿主的那几件 App target 的助手**（`AgentConfigRejectionText` / `AgentSlashThemeArgument` /
/// `AgentLocalCommandRunner` —— 它们拿的是 App target 类型，插件看不见）。
///
/// 四条**刻意**的取舍：
/// · `reportStatus` / `reportError` / `text` / `errorText` 四条**已经由 `AppState` 按
///   `ConnectionHost` 实现过一次**（`App/Features/Connection/AppState+Connection.swift`）——
///   协议里只声明同样的形状，实现只会有那一份。
/// · `startupLog` 那一条：`StartupLog` 是 App target 的 `enum`（`App/DoyahStudioApp.swift`），
///   插件不许 import 宿主 ⇒ 走宿主那一句 `StartupLog.write`。
/// · `agentShellSessions` / `onAgentShellReady` / `agentShell(for:)` **留在宿主**：它们绑着
///   App 的 `AgentShellSession` / `TerminalSession`（PTY）—— 插件只借
///   `agentCommandRunner(for:limits:)` 这一支（返回 Core 协议的 `AgentCommandRunner`）。
/// · `persistProfileMutation` 按约定**留在宿主**（它本来就是宿主对配置存储的那一层）；
///   插件里同名方法只是一条转发。
@MainActor
public protocol AgentHost: AnyObject {

    // MARK: - 状态栏 / 错误条 / 文案（实现只有一处：ConnectionHost）

    func reportStatus(_ text: String)
    func reportError(_ text: String)
    /// 取一条本地化文案。**插件不许自己 `L(...)`**：语言表与 `LocalizationManager` 是宿主基础设施。
    func text(_ key: LKey, _ arguments: [CVarArg]) -> String
    /// 把错误翻成人话（口径在宿主的 `ErrorPresenter`）。
    func errorText(for error: Error) -> String
    /// 界面当前生效的语言。
    var effectiveLanguage: AppLanguage { get }

    // MARK: - 跨族共享状态（这一族只借读写）

    var statusMessage: String { get set }
    var errorMessage: String? { get set }
    var selectedConnection: ConnectionConfig? { get }
    var selectedTab: QueryTab? { get }
    var appearanceMode: AppearancePreference { get set }
    var webSecretStore: FileAgentSecretStore { get }
    var pendingDataTaskRuns: [UUID: PendingDataTaskRun] { get set }
    /// 工作区根的路径（记忆工作面与交付面按它算）。
    var workspaceRootPath: String { get }
    var canCreateDatabase: Bool? { get }

    // MARK: - 别的族的入口（只调既有入口，不复制逻辑）

    func ensureService(for configuration: ConnectionConfig, database: String?) async throws -> any DatabaseService
    func queryDatabase(for configuration: ConnectionConfig) -> String
    func currentDatabaseName(for configuration: ConnectionConfig) -> String
    func runSingleQuery(_ sql: String, on service: any DatabaseService) async throws -> QueryResult
    func runStatementsCountingAffected(_ sql: String, databaseType: DatabaseType,
                                       on service: any DatabaseService) async throws -> Int?
    func syncEditorBuffer(path: String, root: URL)
    func migrateLegacySecretsIfNeeded()
    func reconcileKeychainCredentials()
    func failDataTaskRun(_ pending: PendingDataTaskRun, message: String) async
    func finishApprovedDataTaskRun(_ pending: PendingDataTaskRun, rowsWritten: Int?) async
    func rejectDataTaskRun(_ pending: PendingDataTaskRun, message: String) async
    /// 档变更落盘（约定留在相主的那一层：见文件头注释）。
    func persistProfileMutation(_ configuration: AgentConfiguration) async -> AgentFeature.AgentProfileActionResult

    // MARK: - 留在宿主的 App target 助手（插件看不见的那些类型）

    func agentConfigRejectionLine(for error: AgentConfigError) -> String
    func agentSlashThemePreference(from argument: String) -> AppearancePreference?
    /// 宿主那把 `AgentLocalCommandRunner`（绑着 App 的 `AgentShellSession` / PTY 终端）。
    func agentCommandRunner(for workspacePath: String, limits: AgentCommandLimits) -> any AgentCommandRunner
}

/// **Agent 族**（`DoyahAgentCore`）：端点配置与多档 / 审批与审计 / 对话循环接线 / IM 通道 /
/// MCP / 运行时配置与显示开关 / 配额与日用量 / 插件目录 / 定时调度 / 对话记忆 / 整批撤回与交付面。
///
/// 这一族原先长在 `AppState` 上（`App/Features/Agent/AppState+Agent.swift`，131 个函数 / 2,806 行；
/// 状态散在宿主类体二十余处）。本片把它搬成**独立对象**：Agent 族独占的状态由它自己声明与持有，
/// 宿主只留一个引用 + 一个 `AgentHost`，其余状态按协议借。
///
/// 为什么搬它：这是七族里最大、最独立的一族（状态多、闭包多、和 App target 的平台件只在一处相交）。
/// 搬完之后「Agent 这一族有哪些状态」就要在 `AgentFeature.swift` 里数得出来，操作按
/// 「IM / 入站 / 档与 MCP / 对话循环 / 审计 / 配额 / 模型 / 调度」八个文件分开。
@MainActor
public final class AgentFeature: ObservableObject {

    // MARK: - 宿主

    /// 宿主（弱引用：宿主持有本对象，本对象不许反过来持有宿主）。
    public weak var host: (any AgentHost)?

    /// 文案出口（装配时由宿主从 `textResolver` 挂进来，与 `host` 同一处赋值）。
    public nonisolated(unsafe) var textProvider: @Sendable (LKey, [CVarArg]) -> String = { _, _ in "" }

    /// 启动日志出口（装配时由宿主从 `StartupLog.write` 挂进来，与 `host` 同一处赋值）。
    ///
    /// 为什么单独一格、而不是走 `host.startupLog(...)`：`AgentIMTransport` 的日志闭包
    /// （`log: { line in ... }`）是**非隔离同步闭包**，够不着 `@MainActor` 的宿主方法。
    /// 宿主交进来的 `StartupLog.write` 本来自己加锁、线程安全 ⇒ 原样跨线程可读即可。
    public nonisolated(unsafe) var logProvider: @Sendable (String, Bool) -> Void = { _, _ in }

    /// 插件内的本地化入口（**插件不许自己 `L(...)`**：语言表与 `LocalizationManager` 是宿主基础设施）。
    /// 保留 `L(...)` 这个形状：`Tests/LocalizationFormatArgumentTests` 按源码树认「`.key` + 实参」的配对。
    /// 为什么不是 `private`：操作在另外几个文件的 extension 里。
    nonisolated func L(_ key: LKey, _ arguments: CVarArg...) -> String {
        textProvider(key, arguments)
    }

    /// 起一行启动日志（只把宿主那一格闭包包一层；非隔离，传输层的同步回调也调得动）。
    nonisolated func startupLog(_ message: String, important: Bool = false) {
        logProvider(message, important)
    }

    /// 模型 Key 的存储与 IM 凭据的落点都从宿主构造参数注入（与原来 `AppState.init` 那两个形参同一条路）。
    public init(agentKeyStore: AgentKeyStore, agentIMCredentialStore: AgentIMCredentialStore) {
        self.agentKeyStore = agentKeyStore
        self.agentIMCredentialStore = agentIMCredentialStore
    }

    /// 审批请求的对外转发形状（`AgentChatModel.imApprovalRelay` 的入参）。
    /// 原来嵌在 `AgentChatModel` 里；宿主那一侧补 `typealias IMApprovalNotice = AgentFeature.AgentIMApprovalNotice`。
    public struct AgentIMApprovalNotice: Equatable, Sendable {
        public let code: String
        public let tool: String
        public let cardID: UUID

        public init(code: String, tool: String, cardID: UUID) {
            self.code = code
            self.tool = tool
            self.cardID = cardID
        }
    }

    // MARK: - 状态（存储属性：这一族独占）
    /// 智能体接入配置；默认是「总开关关闭 + 端点为空」的安全默认（AC-AI-01）。
    @Published public var agentConfiguration: AgentConfiguration = .default

    /// 已保存的 API Key（只存在于内存与系统钥匙串，**永不写入配置文件**）。
    @Published public var agentAPIKey: String?

    /// 钥匙串里是否已有 Key（界面显示「已配置 / 未配置」）。
    @Published public var hasAgentAPIKey = false

    /// IM 通道（QQ）的 AppID（明文，非敏感；只有它是可读的）。
    @Published public var agentIMAppID = ""

    /// 钥匙串里是否已有通道 Secret。
    @Published public var hasAgentIMSecret = false

    /// 面板只显示「长度 + 尾 4」，不回显本体。
    @Published public var agentIMSecretLength: Int?

    @Published public var agentIMSecretTail: String?

    /// 通道的非敏感配置面（环境 / 自建中继地址 / 接收任务开关）—— 与凭据同一份文件。
    @Published public var agentIMSettings: AgentIMChannelSettings = .empty {
        didSet {
            // 通道「配没配」是常驻的另一个条件：配好/清空都要让常驻口径重算一次。
            if oldValue.isEmpty != agentIMSettings.isEmpty {
                NotificationCenter.default.post(name: residencyInputsChanged, object: nil)
            }
        }
    }

    /// 程序**自己取到的**网关地址那一行（★0：地址不再由用户填 ⇒ 至少要说清用的是哪一个）。
    @Published public var agentIMGatewayLine: String?

    /// 手里那把 token 的尾 4 位（`nil` = 还没取到；本体只在内存里过一手）。
    @Published public var agentIMTokenPreview: String?

    /// 传输层状态：**只有传输层自己发出来的那一档**（界面不许自己猜「大概连上了」）。
    @Published public var agentIMConnectionState: AgentIMConnectionState = .idle

    /// 最近一次「测试连接 / 连接」的结论行（面板那一行；`nil` = 还没测过）。
    @Published public var agentIMProbeLine: String?

    /// 入站任务的登记（最近 20 条原文；面板只拿它做「最近收了什么」的读数）。
    @Published public var agentIMInboundTexts: [String] = []

    /// 最近一条被策略挡下的原因（`nil` = 没挡过）。
    @Published public var agentIMLastInboundDrop: AgentIMInboundDropReason?

    /// 真跑过几轮（`FR-AGT-LINK-CHAN-003` 后半：入站任务接进对话循环之后才有意义）。
    @Published public var agentIMInboundHandled = 0

    /// 推回了几条结论（推成才算；留在队列里等补发的不算）。
    @Published public var agentIMInboundReplied = 0

    /// 最近一次**外发**的结论行（发不出去时面板要说清是凭据不对、限流，还是网络）。
    /// `nil` = 还没发过；发送成功也会写一句（否则「上一条红字」会一直挂着像还在失败）。
    @Published public var agentIMOutboundLine: String?

    /// 通道状态账本（`FR-AGT-LINK-CHAN-003` ⑥）：状态页四读数的**唯一**真值源。
    /// 连接状态仍取传输层发出来的那一档；这里只记「真的发生过」的收发时刻 / 去重丢弃 / 最近失败。
    @Published public var agentIMStatusBoard = AgentIMChannelStatusBoard()

    /// 五环自检的逐环读数（`nil` = 还没跑过）。
    @Published public var agentIMSelfCheckReport: AgentIMSelfCheckReport?

    /// **跑一轮**的接线口（与 `agentScheduleRunner` 同形）：由 `DoyahStudioApp` 注入 ——
    /// `AppState` 不认识界面侧的 `AgentChatModel`，这条闭包是唯一通路。
    public var agentIMTaskRunner: ((AgentIMTask, AgentIMProgressReporter?) async -> AgentIMTaskRunResult)?

    /// **远程拍板**（2026-11-11 主人：「我只能在 QQ 指挥，不在电脑前」）。
    ///
    /// 宿主（`DoyahStudioApp`）把这一口接到对话模型上；`nil` = 这一路不接（单测/没有模型时）。
    /// 返回值是**回给手机那头的一句人话**（已批准 / 码不对 / 没有待批的单…）。
    /// **IMA 回话语言**：跟用户说的语言（2026-11-14 主人拍板「不随系统」）。
    /// 学到就落盘（`user-language.json`），按钮点击这种没有正文的动作也照它回话。
    public var agentIMUserLanguage = AgentIMUserLanguage.load(from: AgentFeature.agentIMUserLanguageURL) ?? AgentIMUserLanguage()

    public var agentIMApprovalResolver: ((AgentIMApprovalCommand.Decision) -> String)?

    /// **同一件事只说一遍**（点击重试 / 同一张单重复要确认）：规则在 `Core/AgentIMFloodGate.swift`。
    /// 真机（2026-11-14）：手机上一串「没有待批的单」20 多条 + 两张一样的审批卡，都是没去重。
    public var imFloodGate = AgentIMFloodGate()

    /// **最小命令层**（需求 ⑭）：`/stop` 要掐的是「界面侧那一跑」，`AppState` 拿不到它 ⇒ 同样走注入。
    /// 返回 `true` = 真的掐掉了；`false` = 本来就没在跑（**如实说，不假装停过**）。
    public var agentIMCommandStopHandler: (() -> Bool)?

    /// **`/status` 的现读真值**：宿主只回「在不在跑」（`true`/`false`），
    /// 文案由本层按语言出 —— 让宿主拼人话就会拼出「Status: 空闲」这种半中半英。
    public var agentIMCommandStatusProvider: (() -> Bool)?

    /// **入站附件下载**（需求 ⑫）：出网实现在 `Platform/`，装配缝只注入闭包（`check-network-egress` 的纪律）。
    public var agentIMAttachmentDownloader: (@Sendable (URL) async throws -> Data)?

    /// 传输层本体：连上后由 AppState 持有（面板关掉不掉线）。
    public var agentIMTransport: AgentIMTransport?

    /// 取 token / 取网关的那一层（★0）。真实现走 REST；判据在 Core 直测（不碰网络）。
    public let agentIMProvisioner = AgentIMQQProvisioner(client: AgentIMQQClients.system())

    /// token 的**唯一持有处**（只在内存：到期前换、同时来的调用共用一次请求；绝不落盘）。
    public let agentIMTokenVault = AgentIMQQTokenVault()

    /// 结果队列与去重台账（落盘：ack 前的结论重启也还在；重投的同一条消息不跑第二遍）。
    public let agentIMResultQueue = AgentIMResultQueue(directory: AgentIMResultQueue.defaultDirectory)

    public let agentIMInboundLedger = AgentIMInboundLedger(directory: AgentIMResultQueue.defaultDirectory)

    /// 官方 REST 外发的出口（与取 token 同一个实现；装配缝里不出现出网 API 的名字）。
    public let agentIMOutboundClient = AgentIMQQClients.outbound()

    /// `msg_seq` 的唯一分配处（落盘：同一条结果重发复用同一个序号，不会在手机上冒出两条）。
    public let agentIMReplySeqLedger = AgentIMReplySeqLedger(directory: AgentIMResultQueue.defaultDirectory)

    /// 同一时刻只跑一条 IM 任务（两条同时进来 ⇒ 第二条如实回「上一轮还在跑」）。
    public var agentIMRunInFlight = false

    /// 「智能体设置…」面板的呈现开关（菜单命令驱动）。
    @Published public var isAgentSettingsPresented = false

    /// 从菜单「用 QQ 扫码接入…」直接落到 IM 通道页（`FR-AGT-LINK-CHAN-003` 的入口那一半）。
    @Published public var agentSettingsOpenIM = false

    /// 菜单直开扫码面板：不进设置也能扫码（2026-10-30 主人「可我没有看到哪里有啊」）。
    @Published public var isQQScanPresented = false

    @Published public var isMCPApprovalPresented = false

    @Published public var mcpPendingApprovals: [MCPApprovalRequest] = []

    @Published public var mcpApprovalMessage: String?

    @Published public var mcpApprovalBadLines = 0

    public var mcpApprovalWatcher: Task<Void, Never>?

    /// 「审批与审计…」面板的呈现开关（菜单命令驱动）。
    @Published public var isAgentAuditPresented = false

    /// 「对话记忆…」面板的呈现开关（菜单命令驱动）。
    ///
    /// 这一块过去**没有任何界面**（台账 2026-10-28 降级的另一条原话），于是「可检视 / 删除」
    /// 只存在于 Core 与单测里。面板读的是 `AgentMemoryDesk.snapshot` 那一份投影，
    /// 与上下文组装读的是**同一份事实源**（`AgentMemoryStore.defaultDirectory`）。
    @Published public var isAgentMemoryPresented = false

    /// 最近一次读盘投影；`nil` = 没工作区 / 还没读过。
    @Published public var agentMemorySnapshot: AgentMemorySnapshot?

    /// 最近一次写 / 删 / 重建的结论（面板据此说一句人话；`nil` = 本次打开还没动过）。
    @Published public var agentMemoryNotice: AgentMemoryNotice?

    /// 审计记录（读自本地 JSONL，顺序 = 写入顺序 = 时间顺序）。
    @Published public var agentAuditRecords: [AgentActionRecord] = []

    @Published public var isAgentAuditLoading = false

    /// 已提交、等待人工决策的智能体动作（FR-AI-09 逐次审批）。
    @Published public var pendingAgentApprovals: [AgentApproval] = []

    /// 需要弹出审批单的那个动作；`nil` = 不弹。
    @Published public var agentApprovalRequest: AgentApproval?

    /// 面板内的一行提示（导出成功 / 已清空 / 已批准…）。
    @Published public var agentAuditMessage: String?

    /// 面板内的错误（读取 / 导出失败、执行失败…）。
    @Published public var agentAuditError: String?

    /// 已记下的审批授权（§3.36 ④）：会话级 + 全局级，设置里逐条可撤。
    ///
    /// 每次记账 / 撤销后由 `refreshAgentApprovalGrants()` 重新投影一次 —— 界面读这一份，
    /// 判定读 `agentApprovalGrantStore`（**唯一出处**，不在视图里另算）。
    @Published public var agentApprovalGrants: [AgentApprovalGrant] = []

    public let agentConfigurationStore = AgentConfigurationStore.shared

    /// 模型 API Key 的存储：同样是系统钥匙串（`NFR-ALL-GATE-AI-007`「密钥只进系统凭据存储」）。
    public let agentKeyStore: AgentKeyStore

    /// IM 通道凭据的落点（AppID 在配置文件、Secret 在系统钥匙串；`FR-AGT-LINK-CHAN-003`）。
    public let agentIMCredentialStore: AgentIMCredentialStore

    /// 审计日志（追加式 JSONL）；导出前脱敏在 Core 里完成（NFR-AI-03）。
    ///
    /// 探针可以把它指到**临时目录**：验一次「点拒绝 ⇒ 历史读作已拒绝」不该往用户的真审计
    /// （`agent-audit.jsonl`）里写一行 —— 与 `sqlTaskStoreOverride` 同一条纪律。
    public var agentAuditLogOverride: AgentAuditLog?

    /// 本机自测通道：把一个 JSONL 文件当成 IM 入站（**只在这一条环境变量给了路径时开**）。
    ///
    /// 走的是**同一条** `acceptAgentIMInbound` —— 与 QQ 的差别只有「不联网」，
    /// 所以跳数 / 拒因 / 心跳 / 拍板都能在终端里复现，不必请人去手机上点一轮。
    public var imFileInbox: AgentIMFileInbox?

    public var imFileInboxTimer: Timer?

    /// 最近一条入站消息（逾期补发与失败留痕都要它：那时帧早就不在手上了）。
    public var agentIMLastInbound: AgentIMInboundMessage?

    /// 工作区**现场读数**的供给口（`FR-AI-22` ②）：当前文件 / 选中范围 / 终端尾部。
    ///
    /// 为什么是闭包而不是属性：这三样分别长在三个**视图级模型**上（工作区页签 / 编辑器视图 /
    /// 终端面板），`AppState` 刻意不持有它们（那会把整个窗口拉进它的观测面，见 `editorBuffer`
    /// 那条纪律）。界面在启动时把这个口接上；没接（单测 / 老路径）⇒ 这一段**如实不带**。
    public var agentWorkspaceFactsProvider: (@MainActor () -> AgentWorkspaceFacts)?

    /// **MCP 桥**（`FR-AI-21`）：用户自配 server 的连接与工具登记。
    ///
    /// 一次会话内复用（不每条消息重起进程）；改过配置调 `resetAgentMCP()` 重来。
    /// 关掉的 server 在 `discover` 里连计划都不生成 —— 这里没有「悄悄起一下」的路径。
    public var agentMCPBridge: MCPClientBridge?

    public var agentMCPRegistry: AgentToolRegistry?

    /// 每条 server 的连接状态（含**连不上 / 坏配置 / 关掉**三种）—— 界面读它，不静默消失。
    @Published public var agentMCPReports: [MCPClientServerReport] = []

    /// 配置文件本身读不出来时的原因（与「一条都没配」分开记）。
    @Published public var agentMCPLoadError: String?

    /// 用户自配 MCP server 的**当前配置**（界面读它、改它、存它）。
    ///
    /// 与 `agentMCPReports` 分开：前者是「文件里写着什么」，后者是「这一轮连成了什么样」。
    /// 面板要同时显示两件事 —— 光有读数改不了，光有配置看不出连不上。
    @Published public var agentMCPConfiguration = MCPClientConfiguration()

    /// 这份配置是否已经从盘上读过（读过就不再重读，免得面板每开一次都盖掉刚存的草稿）。
    @Published public var agentMCPConfigurationLoaded = false

    /// 正在等「人点头」的循环（按指纹排队）。同一张单可能被两条路同时问（循环 + 界面），
    /// 所以是**数组**：每个等待者都要被唤醒，不能只叫醒一个、剩下的干等到超时。
    public var agentApprovalWaiters: [String: [CheckedContinuation<Bool, Never>]] = [:]

    /// **已先行到达的批准**（指纹 → 用户选的那一档）。
    ///
    /// 为什么需要：卡片是「先推到界面、再开始等」的（不先推，人根本看不见要批什么）。这张卡的
    /// 自动批准 / 人手快点点下去，可能就发生在循环挂上等待之前的几毫秒里 —— 那一刻没有等待者，
    /// 批准会当场丢掉，循环随后挂上去等 600 秒，最后按拒绝处理（2026-10-31 实测就是这个时序）。
    /// 所以「先到的批准」先记在这儿，循环来等的时候**立刻兑现**。
    ///
    /// 记的是**档位**不只是布尔：先到的那一次也得按人选的档记账（§3.36），否则「本会话内允许」
    /// 在快点的时序下会悄悄退化成「仅这一次」。
    public var agentPendingGrants: [String: AgentApprovalTier] = [:]

    /// 本次决议选的档位（指纹 → 档）：`resolveAgentApproval` 写下，等待中的循环取走即删。
    public var agentDecisionTiers: [String: AgentApprovalTier] = [:]

    /// 审批授权的**唯一一本账**（§3.36）：会话级只在内存、全局级落在
    /// `Application Support/<identity>/agent-approval-grants.json`。
    ///
    /// 它与旧的 `agentSessionGrants`（按**指纹**记）是同一件事的两个粒度：旧账的键里带着
    /// 参数原文，于是「同一类操作」永远匹配不上（人抱怨的就是这个）；新账的键是
    /// **工具 + 作用域**，且危险面不认账（`AgentApprovalGrantStore.isGranted`）。
    public var agentApprovalGrantStore = AgentApprovalGrantStore()

    /// 当前对话的会话 id（会话级授权的归属）。每轮开跑由 `makeAgentChatLoop` 刷新 ——
    /// 审批单（审计面板那条路）不在循环里，它要记「本会话内」时只能从这里取。
    public var agentApprovalCurrentSessionID = ""

    /// 已应用写入的账（`FR-AI-25` ⑤ 一步撤销用）。
    ///
    /// 放在 `AppState` 而不是视图模型里：撤销要在**工作区根**下解析路径、要动**页签缓冲区**，
    /// 这两样都只有这里同时握着。账本身（记录 / 取原文 / 一步撤销取哪一条）是 Core 的纯值
    /// `AgentEditJournal` —— 判据在那边咬，这里只做接线。
    public var agentEditJournal = AgentEditJournal()

    /// 整批撤回（`FR-STD-WS-EDIT-015`）在界面上的三样读数。
    ///
    /// 账还是上面那一本（**不为整批撤回另存一份前像**）：这里只多加两样 ——
    /// 上一批的**回执**（留痕）与「撤销这次撤回」要用的**反向批次**（可再撤回）。
    @Published public var agentBatchRevert = AgentBatchRevertState()

    /// 「撤销这次撤回」的反向批次。只留一层：再撤一次就用掉了（撤 → 再撤不是无限栈）。
    public var agentBatchRedo: AgentWriteBatchStore?

    /// 许愿式编程（`FR-STD-WS-AI-002`）的**交付面**：这一批改了哪些文件 + 逐行差异 + 跑没跑通。
    ///
    /// 清单不另存一份：账还是 `agentEditJournal` 那一本，这里只是把它投影成
    /// `WishProposal`（`WishDelivery`，与暂存面同一份类型 —— 差异切分与审批单同源）。
    /// 「这一批」的口径与整批撤回**同一个边界**：自上次整批撤回以来还能撤的那些改动。
    /// `nil` = 这一批还没有任何改动（界面据此不占位置）。
    @Published public var wishDelivery: WishProposal?

    /// 这一批的验证读数（最后一条**真跑起来**的命令的退出码 + 输出尾）。
    ///
    /// 为什么要记：验收要点 ③ 是「未通过验证的产出必须标明没跑通」。没有这份读数时
    /// 交付面必须写「未验证」，**不许默认成功** —— 所以 `nil` 与「rc=0」是两件事，
    /// 压成一个布尔就会对用户说错话。
    public var wishDeliveryValidation: WishValidation?

    /// **跨调用、跨重启**的智能体用量账本（`NFR-ALL-GATE-AI-004`）。
    ///
    /// 为什么必须跨调用累计：配额判定的输入就是它 —— 每次都传 `.empty` 的话，
    /// 「调用次数上限 / 累计 token 上限」**永远触发不了**（v3.88 修掉的那条真缺口）。
    ///
    /// 为什么还要**落盘**：判据 ③ 写的是「跨调用累计，**重启后计数不重置**」。
    /// 此前这里只活在内存里（注释写着「单次会话，退出即清零」）—— 那句话与判据 ③ 相反：
    /// 关一次应用就把两个上限清零，配额只对「连续不关机地长跑」有效。
    /// 落盘位置与日配额账本同一个目录（`agent-quota-ledger.json`）。
    @Published public var agentQuotaLedger: AgentQuotaLedger = .empty

    /// 账本文件存在但读不出来（按 0 计，面板照实说一句，不把「坏了」说成「没用过」）。
    @Published public var agentQuotaLedgerDegraded = false

    public var agentQuotaLedgerLoaded = false

    /// 进程内持有的那一份运行策略（改一项立刻写回，**下一轮**就按新的来 —— 不必重启）。
    @Published public var agentRuntimeConfig = AgentConfigStore()

    /// 盘上那份的载入结论（`fresh` / `loaded` / `degraded`）—— 面板照实说一句。
    @Published public var agentRuntimeConfigState: AgentRuntimeConfigFile.LoadState = .fresh

    public var agentRuntimeConfigLoaded = false

    /// 白名单里写了但注册表里没有的工具名（面板照实点名 —— 用户写错一个字要看得见）。
    @Published public var agentToolWhitelistUnknown: [String] = []

    /// 插件目录里没装上的清单（`FR-AGT-LINK-EXT-003`：逐条点名「哪个文件 + 为什么」，
    /// 不是静默跳过 —— 用户把插件丢进目录后没生效，得能看见原因）。
    @Published public var agentExtensionProblems: [AgentExtensionCatalogProblem] = []

    /// 已装插件的台账。面板与循环**读同一份**：面板显示「已装」而循环用的是另一份，是最难查的一类假绿。
    @Published public var agentExtensionDesk = AgentExtensionDesk()

    /// 面板上「最近一次卸载」的收据：残留读数照它说，不许凭空说一句「已卸载」。
    @Published public var agentExtensionLastUninstall: AgentExtensionUninstallReceipt?

    /// **显示开关文件所在目录的探针覆盖**（`nil` = 生产：会话目录）。
    ///
    /// 为什么留这个口：`load()` 里的「旧默认 `2+2` → `off`」迁移（详设 §3.33）必须走
    /// **真启动路径**才判得了「旧库里是 `2+2` ⇒ 结论不折」；而真路径读的是
    /// `AgentSessionStore.defaultDirectory` 下那份**真用户的**配置 —— 探针既不能动它
    /// （会改主人的设置），也不能指望它有个可预期的值（每台机器不一样）。
    /// 覆盖成临时目录之后，探针量到的是「真 load + 真视图」，不是照着画一遍。
    public var agentDisplayPreferencesDirectoryOverride: URL?

    /// 进程内那一份。**视图直接读它**：改一项立刻换值 ⇒ 这一屏下一次重绘就是新形态
    /// （契约①「立即生效」；不需要重启、也不需要重建会话）。
    @Published public var agentDisplayPreferences = AgentDisplayPreferences()

    /// 盘上那份的载入结论（面板照实说一句「哪一项读不出来、已按默认值」）。
    @Published public var agentDisplayPreferencesState: AgentDisplayPreferencesFile.LoadState = .fresh

    public var agentDisplayPreferencesLoaded = false

    /// 定时条目（盘上是唯一事实源，这里是面板这一份）。
    @Published public var agentSchedules: [AgentScheduleEntry] = []

    /// 执行历史（⑤ 的落盘读回）。
    @Published public var agentScheduleRuns: [AgentScheduleRunRecord] = []

    /// 每条目最近一次的判定档（面板与判据都读它，不各算一份）。
    @Published public var agentScheduleDecisions: [UUID: ScheduleDecision] = [:]

    /// 有错过窗口的那一条（② 的界面半：默认不补跑，面板据此摆「是否现在执行」）。
    @Published public var agentScheduleMissedEntryID: UUID?

    @Published public var isAgentSchedulePresented = false

    public let agentScheduleStore = AgentScheduleStore.shared

    public var agentScheduleTicker: Task<Void, Never>?

    /// 同一个计划时刻只跑一次（与数据任务同一口径：审批被拒 / 起不来都不许每 30 秒重试一遍）。
    public var agentScheduleLastAttempts: [UUID: Date] = [:]

    /// 宿主注入：把「该起一次会话」真起起来（打开对话页签 → 填提示词 → 发）。
    /// 返回 `false` = 起不来（照实记一条失败，不静默）。**不在这里判断能不能执行** ——
    /// 写 / 执行类动作仍走既有审批闸门（`FR-AI-09` / `FR-AI-23`），定时不构成授权。
    public var agentScheduleRunner: ((AgentScheduleEntry, Date) async -> Bool)?

    // MARK: - 计算属性（这一族独占的口径，读的都是本对象 / 宿主的状态）
    public var agentAuditLog: AgentAuditLog { agentAuditLogOverride ?? .shared }

    /// 队列位置由 Core 给（两侧必须算同一个路径，界面写的决定 CLI 才读得到）。
    public var mcpApprovalStore: MCPApprovalStore { MCPApprovalStore.defaultStore() }

    /// 后端选择：`auto`（有 Tavily key 就走它）/ 强制 DDG / 强制 Tavily。
    public var agentWebSearchBackend: AgentWebSearchConfig.Backend {
        get {
            let raw = UserDefaults.standard.string(forKey: "agent.webSearch.backend") ?? "auto"
            return AgentWebSearchConfig.Backend(rawValue: raw) ?? .auto
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "agent.webSearch.backend") }
    }

    /// 当前生效的联网配置（key 从 0600 文件读，**不回显**）。
    public var agentWebSearchConfig: AgentWebSearchConfig {
        let key = (try? webSecretStore.webSearchKey()) ?? nil
        return AgentWebSearchConfig(backend: agentWebSearchBackend, tavilyAPIKey: key)
    }

    /// 设置页那一行读数：当前到底走谁（`auto` 解析之后的结果，不是用户点的那个选项）。
    public var agentWebSearchBackendLine: String { agentWebSearchConfig.displayName }

    /// 通道要连起来还缺什么（面板、连接按钮、测试按钮读**同一份**答复）。
    public var agentIMReadiness: AgentIMReadiness {
        AgentIMReadiness.evaluate(settings: agentIMSettings,
                                  appID: agentIMAppID,
                                  secretConfigured: hasAgentIMSecret)
    }

    /// 面板那一行状态：配置齐不齐 + 传输层状态合成**一档**（不许出现「未配置」与「已连接」并存）。
    public var agentIMStatusKind: AgentIMStatusKind {
        AgentIMStatusKind.of(readiness: agentIMReadiness, connection: agentIMConnectionState)
    }

    public var agentIMLanguage: AppLanguage { host?.effectiveLanguage ?? .simplifiedChinese }

    /// token 那一行（只有尾 4 位；句子的拼法在 Core，界面不自己拼）。
    public var agentIMTokenLine: String {
        guard let preview = agentIMTokenPreview else { return "" }
        return AgentIMQQProvisionText.tokenLine(redacted: preview, language: agentIMLanguage)
    }

    public var isAgentIMLocalTestMode: Bool {
        ProcessInfo.processInfo.environment["DOYAH_IM_FILE_INBOX"] != nil
    }

    public var imLocalResultFileURL: URL {
        AgentIMResultQueue.defaultDirectory.appendingPathComponent("local-results.jsonl")
    }

    /// 最后一条说过话的 IM 聊天（落盘）：桌面发起的一轮停在审批上时，就推到这里。
    /// 没有它，`agentIMLastInbound == nil` ⇒ 审批那条推送无处可去（2026-11-13 真机卡 20 分钟）。
    public var agentIMLastChatStore: AgentIMLastChatStore {
        AgentIMLastChatStore(directory: AgentIMResultQueue.defaultDirectory)
    }

    /// 用户在高级项里填了自建中继地址（⇒ 回话走 WebSocket 帧，不走官方 REST）。
    public var agentIMUsesRelay: Bool {
        !agentIMSettings.relayURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 状态页四读数（连接 / 上次成功收发 / 待发条数 / 最近失败）—— **现读**队列与账本，
    /// 不另存一份计数（两份账迟早对不上）。
    public var agentIMStatusReadings: [AgentIMStatusReading] {
        agentIMStatusBoard.readings(connection: agentIMConnectionState,
                                    readiness: agentIMReadiness,
                                    pending: agentIMResultQueue.pending().count,
                                    language: agentIMLanguage)
    }

    /// 档清单（界面直接用；顺序即插入序）。
    public var agentProfiles: [AgentProfile] { agentConfiguration.profiles }

    /// 当前档本体（端点 / 模型名 / 超时 / 密钥条目都在这一格里）。
    public var activeAgentProfile: AgentProfile? { agentConfiguration.activeProfile }

    /// 当前档 id（`nil` 只在不该发生时才出现 —— `activeProfile` 有自愈）。
    public var activeAgentProfileID: String? { agentConfiguration.activeProfile?.id }

    /// 当前生效的护栏 / 审批策略：只读模式与白名单来自配置（FR-AI-09）。
    public var agentGuardPolicy: AgentGuardPolicy { agentConfiguration.effectiveGuardPolicy }

    /// 端点状态：**没配就是没配**（连不连得上要等真发一次才知道 —— 失败那一档由失败回执如实转成 `unreachable`）。
    public var agentChatEndpointState: AgentChatEndpointState {
        let endpoint = agentConfiguration.endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = agentConfiguration.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !endpoint.isEmpty, URL(string: endpoint) != nil, !model.isEmpty else { return .notConfigured }
        return .ready(model: model, endpoint: endpoint)
    }

    /// 信息面三格的**真值源**（`FR-AI-25`）：当前档的模型名 + 窗口 / 价目。
    ///
    /// 只读当前档 —— 切档（`FR-AI-32`）后三格跟着换，不需要第二份真相。
    public var agentMeterInput: AgentMeterInput {
        let profile = agentConfiguration.activeProfile
        return AgentMeterInput(model: profile?.model ?? "", pricing: profile?.pricing)
    }

    /// 当前工作区 + 当前连接的记忆工作面；**没有工作区就没有面**（不编一个空壳出来）。
    public var agentMemoryDesk: AgentMemoryDesk? {
        let rootPath = host?.workspaceRootPath ?? ""
        if rootPath.isEmpty { return nil }
        return AgentMemoryDesk(workspace: rootPath, connection: selectedConnection?.name)
    }

    /// 这一批还能撤几个文件（按路径去重：同一文件被改两次只算一个）。
    public var agentBatchRevertPending: Int { Set(agentEditJournal.undoable.map(\.path)).count }

    /// 审计记录的上下文：连接名 / 库 / 模型（**不含口令，也不含完整连接串**）。
    public var agentActionContext: AgentActionRecord.Context {
        AgentActionRecord.Context(
            connectionName: selectedConnection?.name,
            database: selectedConnection.map { queryDatabase(for: $0) },
            model: agentConfiguration.normalizedModel
        )
    }

    /// 账本在盘上的那一份（与其余本机数据同一目录，不另开文件体系）。
    public var agentQuotaLedgerStore: AgentQuotaLedgerStore {
        AgentQuotaLedgerStore(directory: AgentSessionStore.defaultDirectory)
    }

    /// 运行策略在盘上的那一份（与其余本机数据同一目录，不另开文件体系）。
    public var agentRuntimeConfigFile: AgentRuntimeConfigFile {
        AgentRuntimeConfigFile(directory: AgentSessionStore.defaultDirectory)
    }

    /// 当日 token 账（日配额的生效面）。
    public var agentDailyUsageLedger: AgentDailyUsageLedger {
        AgentDailyUsageLedger(directory: AgentSessionStore.defaultDirectory)
    }

    /// 插件目录（`FR-AGT-LINK-EXT-003` 的装卸入口）：用户把插件文件夹丢进这里，
    /// 面板点「重新扫描」即可 —— **目录扫出来的就是已装清单**（面板只是这件事的另一个入口，
    /// 不是唯一的真值源，所以面板没打开时循环照样按目录装）。
    public var agentExtensionDirectory: URL {
        AgentSessionStore.defaultDirectory
            .appendingPathComponent(AgentExtensionCatalog.folderName, isDirectory: true)
    }

    /// 九个开关在盘上的那一份（与其余本机数据同一目录；探针可覆盖目录）。
    public var agentDisplayPreferencesFile: AgentDisplayPreferencesFile {
        AgentDisplayPreferencesFile(directory: agentDisplayPreferencesDirectoryOverride
                                    ?? AgentSessionStore.defaultDirectory)
    }

    // MARK: - 静态常量
    public static var agentIMUserLanguageURL: URL {
        AgentIMResultQueue.defaultDirectory.appendingPathComponent("user-language.json")
    }

    /// 凭据后端开关：`false` = 全部走 0600 文件（`FileAgentSecretStore` / `FileSecretStore`），
    /// 启动与对话链上**一次都不碰钥匙串**。切回钥匙串要同时把 `secretStore` 的注入换回去。
    public static let credentialsUseKeychain = false

    /// 等人的上限（秒）。到点按拒绝处理并留痕。
    public static let agentApprovalTimeout: TimeInterval = 600

    /// 表清单外发上限（防止把上千张表发出去）。
    public static let agentTableListLimit = 60

    /// 列信息外发总量上限（按列累计，超出后的表只发表名）。
    public static let agentColumnBudget = 400

    /// 宽限 5 分钟（打开客户端时「刚过期一会儿」仍算到点，真错过的才提示）、节拍 30 秒 —— 与数据任务同口径。
    public static let agentScheduleGrace: TimeInterval = 300

    public static let agentScheduleTickInterval: Duration = .seconds(30)

    // MARK: - 嵌套类型（原来嵌在 `AppState` 里；宿主补 `typealias` 保住旧读法）
    /// 档操作的结论（界面据此说一句人话；`applied` 之外都要说明为什么没成）。
    public enum AgentProfileActionResult: Equatable {
        case applied
        /// 到档数上限（`AgentConfiguration.maximumProfileCount`）。
        case limitReached
        /// 只剩一档，删不了。
        case lastProfile
        /// 指不到这一档。
        case notFound
        /// 落盘失败（`errorMessage` 里是原因）。
        case failed
    }

    /// 整批撤回里唯一的「我们自己的」失败（写盘错误照原样抛上去，由调用方统一记成 `failed`）。
    public enum AgentBatchRevertError: Error {
        /// 账上的路径解析出了工作区（撤回**绝不**越界写盘）。
        case outsideWorkspace(String)
    }

    /// 保存结果：没改动 / 存进去了（附每条的「改前 → 改后」）/ 被拒（附原因）。
    public enum AgentRuntimeConfigSaveResult: Equatable {
        case noChange
        case saved([String])
        case rejected(String)
    }

    public enum AgentDisplaySaveResult: Equatable {
        case saved
        /// 被拒（一句人话：哪个键、给了什么、允许什么）。
        case rejected(String)
    }
}

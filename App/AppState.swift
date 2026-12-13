import Foundation
import Combine
import AppKit
import UniformTypeIdentifiers
import DoyahCore
import DoyahPlatform

/// **笔记编辑器的模式**（片 `N2-3a`「单击预览」· 人类主人令 `T-20261007-004` 第三节第 3 条）。
///
/// · `.preview` —— 在列表里**单击**一条 ⇒ 右栏打开这一条**看内容**，**正文只读**；
/// · `.edit` —— 「新建」/「改」，以及**双击进编辑**（片 `N2-3b`）⇒ 正文可编辑
///   （「新建」/「改」的语义与本片之前一字未改）。
///
/// **只此一处**判「正文那一块可不可编辑」：视图（`Plugins/Notes/Views/NotesPanel.swift` 的
/// `NotesEditorView`）与判据（`TestsUISnapshot/NotesLayoutProbeTests.swift`）读的是同一个值。
///
/// **`N2-3a` 只改了一半**（单击 ⇒ 预览）；**双击进编辑**是片 `N2-3b` 补上的那另一半
/// （人类主人令 `T-20261007-004` 第 4 条：「双击编辑 + 顶部编辑工具条」）。
/// 两个双击入口共用同一件事、**不是两套判断**：内容区双击走 `beginEditingCurrentNote()`
/// （内容已经从预览装好了 ⇒ 只翻模式），列表行双击走既有的 `edit(_:)`（那一刻手上有一条笔记
/// ⇒ 内容与模式一起给）。
enum NoteEditorMode: Equatable {
    case preview
    case edit
}

struct QueryTab: Identifiable {
    let id: UUID
    var title: String
    var sql: String
    /// 多语句执行时，每个返回结果集的语句对应一个 QueryResult。
    var results: [QueryResult]
    var selectedResultIndex: Int
    var isExecuting: Bool
    /// 这张结果是从哪张表浏览出来的（FR-DATA-06 的跳转要它来判外键）。
    ///
    /// 只由「浏览数据」这类**明确知道表名**的入口写入；手写 SQL 的结果没有它 ——
    /// 靠解析 SQL 猜表名会把跳转指向错表，宁可说"不知道"。
    var sourceTable: DatabaseObjectRef?

    /// 是否有**可展示的表格结果** —— 决定结果区要不要出现。
    ///
    /// 只认「有列的」结果集：`CREATE TABLE` / `INSERT` 这类没有结果集，它们的交代在
    /// Output / Problem 页签里，硬在结果区摆一张空表只是噪音。
    var hasTabularResult: Bool {
        results.contains { $0.columnCount > 0 }
    }

    /// 每个结果集的「出处」标签，与 `results` 一一对应（例：`第 2 条语句返回 5 行 × 3 列`）。
    ///
    /// **刻意不写进 Output 日志**：行 × 列 结果表自己就展示了，写进日志会让 Result 与 Output
    /// 两个页签看起来重复。它作为结果集的出处，挂在 Result 页签的表头。
    /// 注意没有 `didSet` —— 这正是它不进日志的原因。
    var resultSummaries: [String] = []

    /// 执行输出日志（下方面板 Output 页签）。
    ///
    /// 用 `didSet` 在**模型层**拦截，而不是去改那 70 多处赋值点：
    /// 那些地方遍布 AppState（执行 / 导出 / 建库 / 权限 / 数据任务…），逐个改必漏。
    /// 追加规则本身在 `Core/TabLog.swift` 里，是可单测的纯函数。
    var outputLog: [TabLogEntry] = []

    /// 问题日志（下方面板 Problem 页签）：执行错误与语法检查失败、告警。
    var problemLog: [TabLogEntry] = []

    /// **执行回执册**（`FR-STD-DB-TASK-003`）：每次执行（成功 / 失败 / 被拦下 / 取消）留一条，
    /// 挂在页签上 —— 回执回答的是「我刚才那一跑发生了什么」，跨页签混在一起就答不出「哪一跑」。
    /// 与 Output 日志分工：Output 是**过程流水**（每次执行清空重来），回执是**审计读数**
    /// （四项读数 + 执行时刻，可复制 / 导出，且构造时已脱敏）。
    var receiptLog = ExecutionReceiptLog()

    var statusMessage: String {
        didSet { outputLog = TabLog.appended(outputLog, message: statusMessage, severity: .info) }
    }

    var errorMessage: String? {
        didSet {
            guard let errorMessage else { return }
            problemLog = TabLog.appended(problemLog, message: errorMessage, severity: .error)
        }
    }

    /// 「检查」按钮的结果（服务器端 EXPLAIN 校验）。赋值顺序上 `syntaxCheckFailed` 先于本字段。
    var syntaxCheckMessage: String? {
        didSet {
            guard let syntaxCheckMessage else { return }
            problemLog = TabLog.appended(
                problemLog,
                message: syntaxCheckMessage,
                severity: syntaxCheckFailed ? .error : .info
            )
        }
    }

    var syntaxCheckFailed: Bool
    /// 最近一次执行使用的连接；切换左侧连接后仍可正确取消本页签的查询。
    var connectionID: ConnectionConfig.ID?
    /// 最近一次执行使用的数据库（同一连接可浏览 / 执行在不同库上）。
    var database: String?
    /// 关联的磁盘文件（由「打开文件」或「另存为」设置）。
    var fileURL: URL?
    /// 相对上次保存是否有改动（仅文件页签展示圆点）。
    var isDirty: Bool

    init(
        id: UUID = UUID(),
        title: String,
        sql: String = "",
        results: [QueryResult] = [],
        isExecuting: Bool = false,
        statusMessage: String = "",
        errorMessage: String? = nil,
        syntaxCheckMessage: String? = nil,
        syntaxCheckFailed: Bool = false,
        connectionID: ConnectionConfig.ID? = nil,
        database: String? = nil,
        fileURL: URL? = nil,
        isDirty: Bool = false
    ) {
        self.id = id
        self.title = title
        self.sql = sql
        self.results = results
        self.selectedResultIndex = 0
        self.isExecuting = isExecuting
        self.statusMessage = statusMessage
        self.errorMessage = errorMessage
        self.syntaxCheckMessage = syntaxCheckMessage
        self.syntaxCheckFailed = syntaxCheckFailed
        self.connectionID = connectionID
        self.database = database
        self.fileURL = fileURL
        self.isDirty = isDirty
    }

    var result: QueryResult? {
        guard results.indices.contains(selectedResultIndex) else { return nil }
        return results[selectedResultIndex]
    }
}

/// 高危语句保护相关的偏好键（FR-EXEC-16）。
///
/// 单独放在文件级：存储属性的初始化器里不能引用 `Self`，用具体类型名又会让
/// 「谁拥有这些键」变得含糊，这里直接显式命名。
private enum ExecutionSafetyDefaults {
    static let safeModeKey = "execution.safeMode"
    static let confirmAllWritesKey = "execution.confirmAllWrites"
}

/// 一条「被高危语句保护拦下、等待用户确认」的执行请求（FR-EXEC-16）。
struct PendingExecution: Identifiable {
    let id = UUID()
    let tabID: UUID
    let sql: String
    let decision: ExecutionSafety.Decision
    /// 这一份 SQL 是从「选中片段 / 整篇」哪一段来的。
    /// 用户批准后执行的是**这一份**，Output 里也要照实说这一份的来源，
    /// 不能等到确认回来再从编辑器重新解析一遍（那时候选区可能已经变了）。
    let source: ExecutionScope.Source

    var reasons: [String] {
        if case .needsConfirmation(let reasons, _, _) = decision { return reasons }
        return []
    }

    /// 涉事语句（确认弹窗里并排摊开的东西）。
    var statements: [String] {
        switch decision {
        case .allow:
            return []
        case .needsConfirmation(_, _, let statements), .refused(_, let statements):
            return statements
        }
    }
}

/// 一次「已提交审批、等待人工决定」的数据任务执行（FR-AI-06）。
///
/// 审批本身复用 `AgentActionGate` / `AgentApproval`（不另造第二套审批机制）；
/// 这里只记住「批准之后还要做什么」：导出产物、记一条执行历史。
struct PendingDataTaskRun {
    let task: DataTaskDefinition
    let plannedAt: Date?
    let startedAt: Date
    /// 提交审批的那段写语句（批准后原样执行）。
    let writeSQL: String
}

/// 一列被多条外键引用时，等用户选一个目标（FR-DATA-06）。
///
/// 为什么要一个显式的"待选择"对象而不是把选项塞进某个数组：面板用 `.sheet(item:)` 呈现，
/// 需要 `Identifiable`；用 `Bool` 开关 + 另一个数组会出现"开关还在、选项已被清空"的中间态。
struct ForeignKeyJumpRequest: Identifiable {

    let id = UUID()
    var options: [ForeignKeyNavigation.Option]
    var value: String
    var source: DatabaseObjectRef
    var column: String
}

/// 一次导入请求（FR-IO-03）：界面选好的映射、数据与写入通道。
///
/// 全部是纯值：它要跨到 `Task` 里执行，也需要在"安全检查 → 二次确认 → 真执行"
/// 之间保持同一份内容（否则用户确认的是 A、执行的是 B）。
struct TableImportRequest {
    var table: String
    var schema: String?
    var plan: TableImport.Plan
    var rows: [[String?]]
    var mode: ImportWriteMode
    /// 已确认过（`needsConfirmation` 走过一次）时为 true，避免重复弹窗。
    var bypassingSafetyCheck: Bool
}

/// `startTableImport` 的结论：起了 / 需要确认 / 被拒。
///
/// 把三种结果显式分开，是为了让界面**永远不会**在"被拒"之后还去执行 ——
/// 只返回 `Bool` 时，"false 到底是需要确认还是被拒"就得靠调用方猜。
enum TableImportStart {
    case started
    case needsConfirmation(ExecutionSafety.Decision)
    case refused(String)
}

/// 「改期」弹框正在编的那一条（队列 `L-100` 界面半第二片）：视图与 `AppState` 之间的**草稿**，
/// 不落库 —— 点「保存」才走 `upsert`。`id` 既是「改哪一条」也是弹框的身份（`sheet(item:)` 要 `Identifiable`）。
struct TodoRescheduleDraft: Identifiable, Equatable {
    /// 目标任务的 `id`（`Todo` 的 `id` 是 `UUID`）。
    let id: UUID
    /// 改到哪一刻。
    var dueAt: Date
    /// 从**哪一天那一回**进的改期框（日历上点的那个格子；从清单 / 行上进 ⇒ `nil`）。
    ///
    /// 只有它存在时「只改这一天」才成立 —— 没有具体哪一回，就没有「这一条」可改
    /// （`TodoOccurrenceEditor.reschedule` 会如实退成整串，不猜一个日子）。
    var day: Date?
    /// 改的是「这一天」还是「整串」（`FR-NTS-TODO-CALENDAR-001` 判据④）。
    var scope: TodoRepeatEditScope = .initial
}

@MainActor
final class AppState: ObservableObject {
    @Published var connections: [ConnectionConfig] = []

    /// 启动时凭据条目核对的一行读数（★00；不上面板，只供诊断与日志 —— 用户能感知的结果是
    /// 「不再弹密码」本身，多造一个面板格反而要多一条只有我们自己看得懂的数字）。
    internal(set) var keychainReconcileSummary: String?

    /// 侧边栏里**被折叠**的连接分组（FR-CONN-15）。
    ///
    /// **为什么这个状态归 `AppState`、不归视图**：侧栏内容由 `MainWindow.sidebarContent`
    /// **按活动栏分支创建** —— 切到「工作区 / 笔记」再切回来，那个分支被整个重建，
    /// 视图局部 `@State` 当场归零（人工点验批次 1 第 3 条实测：「折叠状态记不住」；队列 L-59）。
    /// 折叠是**用户对分组做的决定**，不是这一次渲染的临时量，所以它得活在视图之外。
    ///
    /// 只存**被折叠的**那些组（默认全部展开）：一进来就把组都收起来，会让人以为连接没了。
    /// 未分组那一段不参与（它是兜底容器，设计上不给折叠 —— 见 `ConnectionListView.sectionView`）。
    @Published internal(set) var collapsedConnectionGroups: Set<String> = []



    @Published var selectedConnectionID: ConnectionConfig.ID? {
        didSet {
            // 换连接 = 离开旧连接：旧连接上未提交的手工事务必须先结算（回滚并说明），
            // 否则它会一直挂在那个连接上（连接还活着，事务也还开着），用户却再也看不到它。
            if oldValue != selectedConnectionID {
                settleTransactions(leaving: selectedConnectionID)
            }
            rememberSelectedConnection()
            // 换连接后建库权限结论作废，等对象树加载时重新探测（FR-META-11）。
            setIfChanged(\.canCreateDatabase, nil)
        }
    }
    /// 查询历史（`DR-02` 持久化：**本机数据库 / 本地 only / 上限 500 条或 90 天 · 可清空 + 单条删**）。
    ///
    /// 内存这一份是门面 `QueryHistoryStore` 的**回读镜像**：写入 / 清空 / 启动加载都走它，
    /// 上限也在它那一处裁 —— 这里不再自己 `removeLast`（两处各裁一次就会各说各话）。
    @Published var queryHistory: [QueryHistory] = []

    /// 当前登录用户能否创建数据库（FR-META-11）。
    /// `nil` = 未知 / 该方言不支持探测 —— 此时不呈现「新建数据库」入口。
    @Published var canCreateDatabase: Bool?

    /// 对象树刷新令牌：新建数据库等操作后自增，驱动的视图重新加载根节点。
    @Published var metadataRevision = 0

    /// 「同一次刷新只许有一次在途」（队列 `L-96`）—— 根节点刷新的闸门。
    ///
    /// **为什么住在 `AppState` 上、不是视图的 `@State`**：视图被销毁重建时（`List` / `Section`
    /// 重建等）`@State` 会归零，而 `RefreshKey`（连接 + 元数据版本）**一字不变** —— 闸门必须比
    /// 视图活得久，新起来的那个实例才有东西可并；否则两次刷新就是各查一遍库。
    ///
    /// **不是 `@Published`**：写它**不该**触发一次重绘（它不参与画面）。
    let objectTreeRefreshGate = ObjectTreeRefreshGate()
    /// 当前查询目标数据库（上下文栏选择）。
    @Published var selectedDatabase: String?
    /// 当前服务器上当前用户可连接的数据库列表。
    @Published var availableDatabases: [String] = []
    @Published var isLoadingDatabases = false
    @Published var databaseError: String?
    @Published var tabs: [QueryTab] = []
    @Published var selectedTabID: UUID?
    @Published var savedQueries: [SavedQuery] = []
    /// 已保存的**可执行任务**定义（`sql-tasks.json`，`FR-STD-DB-TASK-001`）。
    ///
    /// 与 `savedQueries` 分开两份：那边是 SQL 片段（书签），这边是带「连接 / 目标库 / 读写模式 /
    /// 行数上限 / 要不要审批」的可执行任务 —— 混成一份文件，两种语义迟早互相污染。
    @Published var sqlTasks: [SQLTaskDefinition] = []
    /// 每个页签当前绑定的任务（tabID → 任务 id）。绑定着的时候，执行前要过 `SQLTaskGuard`。
    @Published var boundSQLTaskIDs: [UUID: UUID] = [:]

    /// 查询编辑器里**正在编辑的文本**（队列 `L-148`）。
    ///
    /// **刻意不是 `@Published`**：每敲一个键都写它，写进 `AppState` 就等于每键重算整个窗口
    /// （5,000 行实测 31.74 ms/键，见 `QueryEditorBuffer` 的注释）。它由视图单独观测
    /// （`.environmentObject(appState.editorBuffer)`）⇒ 重算范围缩到编辑区那一小块。
    /// `tabs[i].sql` 仍是**唯一权威副本**，由提交点 `commitEditorDraft(for:)` 同步。
    let editorBuffer = QueryEditorBuffer()

    /// 工作区的浏览器页签（`FR-EDIT-34` / 队列 `L-149` 剩余①「结构债」）。
    ///
    /// **刻意不是 `@Published`**（与 `editorBuffer` 同一条口径）：浏览器只是工作区的一类页签，
    /// 它的状态变化只该重算**观测它自己**的那一小块（工作区），而本类被整个窗口观测 ——
    /// 挂在 `@Published` 上的话，引擎每回报一次标题 / 加载中都会让整个窗口重算。
    /// 视图单独观测它（`.environmentObject(appState.workspaceBrowser)`）。
    ///
    /// 本类只借同一个实例做**接线**（它自己不看这些状态）：启动链恢复页签、
    /// 下载落盘目录、外发留痕 —— 见 `extension AppState: WorkspaceBrowserHost`。
    let workspaceBrowser = WorkspaceBrowserModel()


    /// 有未保存改动的页签数。重启前提示会用到（NFR-I18N-03）：
    /// 不能让人为了换个界面语言把正在写的查询丢掉。
    var dirtyTabCount: Int {
        tabs.filter(\.isDirty).count
    }
    // MARK: 智能体（FR-AI-01）

    /// 智能体接入配置；默认是「总开关关闭 + 端点为空」的安全默认（AC-AI-01）。
    @Published var agentConfiguration: AgentConfiguration = .default
    /// 已保存的 API Key（只存在于内存与系统钥匙串，**永不写入配置文件**）。
    @Published var agentAPIKey: String?

    /// 编辑区 AI 辅助的状态机（`FR-STD-WS-AI-001`）。挂在 AppState 上是因为
    /// 菜单命令与工作区面板分处两棵树，只有这里同时够得着「页签」与「模型配置」。
    let editAssist = EditAssistModel()

    /// 调试会话（`FR-STD-WS-TOOL-003`）。与编辑区 AI 同一个理由：菜单与工作区面板分处两棵树。
    let debugSession = DebugSessionModel()
    /// 调试面板是否呈现。
    @Published var isDebugPanelPresented = false
    /// 钥匙串里是否已有 Key（界面显示「已配置 / 未配置」）。
    @Published var hasAgentAPIKey = false

    /// IM 通道（QQ）的 AppID（明文，非敏感；只有它是可读的）。
    @Published var agentIMAppID = ""
    /// 钥匙串里是否已有通道 Secret。
    @Published var hasAgentIMSecret = false
    /// 面板只显示「长度 + 尾 4」，不回显本体。
    @Published var agentIMSecretLength: Int?
    @Published var agentIMSecretTail: String?
    /// 通道的非敏感配置面（环境 / 自建中继地址 / 接收任务开关）—— 与凭据同一份文件。
    @Published var agentIMSettings: AgentIMChannelSettings = .empty {
        didSet {
            // 通道「配没配」是常驻的另一个条件：配好/清空都要让常驻口径重算一次。
            if oldValue.isEmpty != agentIMSettings.isEmpty {
                NotificationCenter.default.post(name: .doyahResidencyInputsChanged, object: nil)
            }
        }
    }
    /// 程序**自己取到的**网关地址那一行（★0：地址不再由用户填 ⇒ 至少要说清用的是哪一个）。
    @Published var agentIMGatewayLine: String?
    /// 手里那把 token 的尾 4 位（`nil` = 还没取到；本体只在内存里过一手）。
    @Published var agentIMTokenPreview: String?
    /// 传输层状态：**只有传输层自己发出来的那一档**（界面不许自己猜「大概连上了」）。
    @Published var agentIMConnectionState: AgentIMConnectionState = .idle
    /// 最近一次「测试连接 / 连接」的结论行（面板那一行；`nil` = 还没测过）。
    @Published var agentIMProbeLine: String?
    /// 入站任务的登记（最近 20 条原文；面板只拿它做「最近收了什么」的读数）。
    @Published var agentIMInboundTexts: [String] = []
    /// 最近一条被策略挡下的原因（`nil` = 没挡过）。
    @Published var agentIMLastInboundDrop: AgentIMInboundDropReason?
    /// 真跑过几轮（`FR-AGT-LINK-CHAN-003` 后半：入站任务接进对话循环之后才有意义）。
    @Published var agentIMInboundHandled = 0
    /// 推回了几条结论（推成才算；留在队列里等补发的不算）。
    @Published var agentIMInboundReplied = 0
    /// 最近一次**外发**的结论行（发不出去时面板要说清是凭据不对、限流，还是网络）。
    /// `nil` = 还没发过；发送成功也会写一句（否则「上一条红字」会一直挂着像还在失败）。
    @Published var agentIMOutboundLine: String?
    /// 通道状态账本（`FR-AGT-LINK-CHAN-003` ⑥）：状态页四读数的**唯一**真值源。
    /// 连接状态仍取传输层发出来的那一档；这里只记「真的发生过」的收发时刻 / 去重丢弃 / 最近失败。
    @Published var agentIMStatusBoard = AgentIMChannelStatusBoard()
    /// 五环自检的逐环读数（`nil` = 还没跑过）。
    @Published var agentIMSelfCheckReport: AgentIMSelfCheckReport?
    /// **跑一轮**的接线口（与 `agentScheduleRunner` 同形）：由 `DoyahStudioApp` 注入 ——
    /// `AppState` 不认识界面侧的 `AgentChatModel`，这条闭包是唯一通路。
    var agentIMTaskRunner: ((AgentIMTask, AgentIMProgressReporter?) async -> AgentIMTaskRunResult)?
    /// **远程拍板**（2026-11-11 主人：「我只能在 QQ 指挥，不在电脑前」）。
    ///
    /// 宿主（`DoyahStudioApp`）把这一口接到对话模型上；`nil` = 这一路不接（单测/没有模型时）。
    /// 返回值是**回给手机那头的一句人话**（已批准 / 码不对 / 没有待批的单…）。
    /// **IMA 回话语言**：跟用户说的语言（2026-11-14 主人拍板「不随系统」）。
    /// 学到就落盘（`user-language.json`），按钮点击这种没有正文的动作也照它回话。
    internal(set) var agentIMUserLanguage = AgentIMUserLanguage.load(from: AppState.agentIMUserLanguageURL) ?? AgentIMUserLanguage()
    static var agentIMUserLanguageURL: URL {
        AgentIMResultQueue.defaultDirectory.appendingPathComponent("user-language.json")
    }

    // MARK: - 登录项（`NFR-ALL-GATE-REL-006` 的前半）

    /// 「登录即启动」的用户意愿（`UserDefaults`，缺省**开**）。
    ///
    /// 2026-11-16 真机事实：早上系统更新重启，应用不会自己起来 ⇒ 手机发消息没人接，
    /// 主人第一反应是「QQ 通道坏了」。缺的正是这条接线（决策层与 SMAppService 实现早就在，
    /// 但没人调它们）。
    @Published var launchAtLogin: Bool = UserDefaults.standard.object(forKey: "launchAtLogin") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(launchAtLogin, forKey: "launchAtLogin")
            applyLaunchAtLogin()
            // **常驻口径要重算**（`NFR-ALL-GATE-REL-006` 后半）：开关是常驻的两个条件之一，
            // 变了就得让状态项跟着增删（`StudioResidencyController.syncStatusItem`）。
            NotificationCenter.default.post(name: .doyahResidencyInputsChanged, object: nil)
        }
    }

    /// 上一次同步后的真实状态（`.unavailable` / `.requiresApproval` 要如实显示，不许画成已开启）。
    @Published internal(set) var launchAtLoginStatus: LaunchAtLoginStatus = .disabled
    /// 平台注册器（macOS 装 `SMAppServiceLoginItem`；缺失 = 本端不支持）。
    var loginItemRegistrar: LoginItemRegistering?
    /// 兜底 plist 的落点（**可注入**：用例必须写临时目录 —— 曾经在用例里写真实路径，
    /// 跑测试把主人 `~/Library/LaunchAgents` 里的登录项删掉了）。
    var launchAgentURL: URL = LaunchAgentLoginItem.url()

    /// 把「用户意愿 + 系统现状」按 Core 的决策层落一次（启动时调一次；开关变化时再调）。
    func applyLaunchAtLogin() {
        guard let registrar = loginItemRegistrar else {
            launchAtLoginStatus = .unavailable
            return
        }
        // **不再自己写 `~/Library/LaunchAgents`**（2026-12-02 人类主人令：登录自启必须由
        // **安装程序**在安装时注册 —— 不许开发环境打出来的包自谋自启）。
        // 正式签名的包走 `SMAppService`（系统登录项 API，用户点开关才注册）；
        // ad-hoc 开发包如实报「未安装」，由 `Scripts/make-installer.sh` 出的 pkg 在 postinstall 里注册。
        if registrar.status == .unavailable {
            launchAtLoginStatus = .unavailable
            StartupLog.write("登录项：本包无正式签名（ad-hoc）⇒ 不自注册；"
                + "要自启请用安装包安装（pkg 的 postinstall 会注册登录项）")
            return
        }
        let plan = LaunchAtLoginDecision.plan(desired: launchAtLogin, current: registrar.status)
        switch plan.action {
        case .register:
            do { try registrar.register() } catch { StartupLog.write("登录项注册失败：\(error)") }
        case .unregister:
            do { try registrar.unregister() } catch { StartupLog.write("登录项注销失败：\(error)") }
        case .requestApproval, .none:
            break
        }
        launchAtLoginStatus = registrar.status
        StartupLog.write("登录项：意愿=\(launchAtLogin) 动作=\(plan.action) 现状=\(launchAtLoginStatus.rawValue)（\(plan.reason)）")
    }

    /// 界面用的一句话（不可用 / 待批准都要说人话，不许静默）。
    var launchAtLoginLine: String {
        switch launchAtLoginStatus {
        case .enabled: return LocalizedStrings.text(.agentIMLaunchAtLoginOn, language: agentIMLanguage)
        case .requiresApproval: return LocalizedStrings.text(.agentIMLaunchAtLoginNeedsApproval, language: agentIMLanguage)
        case .unavailable: return LocalizedStrings.text(.agentIMLaunchAtLoginUnavailable, language: agentIMLanguage)
        case .failed: return LocalizedStrings.text(.agentIMLaunchAtLoginFailed, language: agentIMLanguage)
        case .disabled: return LocalizedStrings.text(.agentIMLaunchAtLoginOff, language: agentIMLanguage)
        }
    }


    var agentIMApprovalResolver: ((AgentIMApprovalCommand.Decision) -> String)?

    /// **同一件事只说一遍**（点击重试 / 同一张单重复要确认）：规则在 `Core/AgentIMFloodGate.swift`。
    /// 真机（2026-11-14）：手机上一串「没有待批的单」20 多条 + 两张一样的审批卡，都是没去重。
    var imFloodGate = AgentIMFloodGate()

    /// **最小命令层**（需求 ⑭）：`/stop` 要掐的是「界面侧那一跑」，`AppState` 拿不到它 ⇒ 同样走注入。
    /// 返回 `true` = 真的掐掉了；`false` = 本来就没在跑（**如实说，不假装停过**）。
    var agentIMCommandStopHandler: (() -> Bool)?
    /// **`/status` 的现读真值**：宿主只回「在不在跑」（`true`/`false`），
    /// 文案由本层按语言出 —— 让宿主拼人话就会拼出「Status: 空闲」这种半中半英。
    var agentIMCommandStatusProvider: (() -> Bool)?
    /// **入站附件下载**（需求 ⑫）：出网实现在 `Platform/`，装配缝只注入闭包（`check-network-egress` 的纪律）。
    var agentIMAttachmentDownloader: (@Sendable (URL) async throws -> Data)?
    /// 传输层本体：连上后由 AppState 持有（面板关掉不掉线）。
    var agentIMTransport: AgentIMTransport?
    /// 取 token / 取网关的那一层（★0）。真实现走 REST；判据在 Core 直测（不碰网络）。
    let agentIMProvisioner = AgentIMQQProvisioner(client: AgentIMQQClients.system())
    /// token 的**唯一持有处**（只在内存：到期前换、同时来的调用共用一次请求；绝不落盘）。
    let agentIMTokenVault = AgentIMQQTokenVault()
    /// 结果队列与去重台账（落盘：ack 前的结论重启也还在；重投的同一条消息不跑第二遍）。
    let agentIMResultQueue = AgentIMResultQueue(directory: AgentIMResultQueue.defaultDirectory)
    let agentIMInboundLedger = AgentIMInboundLedger(directory: AgentIMResultQueue.defaultDirectory)
    /// 官方 REST 外发的出口（与取 token 同一个实现；装配缝里不出现出网 API 的名字）。
    let agentIMOutboundClient = AgentIMQQClients.outbound()
    /// `msg_seq` 的唯一分配处（落盘：同一条结果重发复用同一个序号，不会在手机上冒出两条）。
    let agentIMReplySeqLedger = AgentIMReplySeqLedger(directory: AgentIMResultQueue.defaultDirectory)
    /// 同一时刻只跑一条 IM 任务（两条同时进来 ⇒ 第二条如实回「上一轮还在跑」）。
    var agentIMRunInFlight = false
    /// 「智能体设置…」面板的呈现开关（菜单命令驱动）。
    @Published var isAgentSettingsPresented = false
    /// 从菜单「用 QQ 扫码接入…」直接落到 IM 通道页（`FR-AGT-LINK-CHAN-003` 的入口那一半）。
    @Published var agentSettingsOpenIM = false
    /// 菜单直开扫码面板：不进设置也能扫码（2026-10-30 主人「可我没有看到哪里有啊」）。
    @Published var isQQScanPresented = false

    /// 「外观」面板（FR-EDIT-33：强调色可配置）。
    @Published var isAppearancePresented = false

    /// 「连接设置」面板（FR-CONN-20：保活心跳的开关与间隔）。
    ///
    /// 保活是**应用级**策略，所以开关不放连接表单 —— 放那儿会让人以为它是逐连接的属性。
    @Published var isConnectionSettingsPresented = false

    // MARK: - 应用主题（FR-EDIT-26）

    /// 主题：跟随系统 / 总是浅色 / 总是深色。
    ///
    /// 与终端配色**共用同一个 Core 类型**（`AppearancePreference`），但**偏好分开存**：
    /// 终端允许单独覆盖（浅色界面里配深色终端是常见偏好），所以键名不同。
    @Published var appearanceMode: AppearancePreference =
        AppearancePreference.resolve(rawValue: UserDefaults.standard.string(forKey: AppearancePreference.Storage.appKey)) {
        didSet { UserDefaults.standard.set(appearanceMode.rawValue, forKey: AppearancePreference.Storage.appKey) }
    }

    // 说明：这里**不**直接给 `ColorScheme?` —— AppState 不依赖 SwiftUI（只用 AppKit + Combine），
    // 由根视图把 `appearanceMode.forcedDark` 翻成 `.preferredColorScheme(...)`。
    // Core 的 `forcedDark` 已经把「哪一档等于跟随系统」定死了，视图不必再写一次 switch。

    // MARK: - 终端偏好（FR-EDIT-29）

    /// 终端外观：跟随系统 / 总是深色 / 总是浅色。
    ///
    /// 未知值回落「跟随系统」（`TerminalAppearance.resolve`）：偏好被手改、或版本降级读到新值，
    /// 都不该让终端起不来 —— 与强调色、活动栏同一条纪律。
    @Published var terminalAppearance: TerminalAppearance =
        TerminalAppearance.resolve(rawValue: UserDefaults.standard.string(forKey: "terminal.appearance")) {
        didSet { UserDefaults.standard.set(terminalAppearance.rawValue, forKey: "terminal.appearance") }
    }

    /// 终端字号（pt）。**夹取逻辑在 Core**（`TerminalFontSize`），这里只负责持久化：
    /// 写进来的越界值会被夹回区间，且夹回后的值才落盘 —— 偏好里不留非法值。
    /// 终端光标形状（FR-EDIT-29）：前台程序用 DECSCUSR 要求过就听它的，否则用这里。
    @Published var terminalCursorPreference: TerminalCursorPreference = TerminalCursorPreference.resolve(
        style: UserDefaults.standard.string(forKey: TerminalCursorPreference.Storage.styleKey),
        blinks: UserDefaults.standard.object(forKey: TerminalCursorPreference.Storage.blinksKey)
    ) {
        didSet {
            UserDefaults.standard.set(
                terminalCursorPreference.appearance.style.rawValue,
                forKey: TerminalCursorPreference.Storage.styleKey
            )
            UserDefaults.standard.set(
                terminalCursorPreference.appearance.blinks,
                forKey: TerminalCursorPreference.Storage.blinksKey
            )
        }
    }

    @Published var terminalFontSize: Int =
        TerminalFontSize.resolve(rawValue: UserDefaults.standard.object(forKey: "terminal.fontSize")) {
        didSet {
            let clamped = TerminalFontSize.clamped(terminalFontSize)
            if clamped != terminalFontSize {
                terminalFontSize = clamped
                return
            }
            UserDefaults.standard.set(terminalFontSize, forKey: "terminal.fontSize")
        }
    }

    /// 终端当前该用深色还是浅色：偏好解析 + 系统外观。视图据此取色板。
    var terminalIsDark: Bool {
        terminalAppearance.resolvesToDark(systemIsDark: Self.systemIsDarkAppearance)
    }

    /// 系统当前是否为深色外观（AppKit 口径；界面其余部分走 SwiftUI 的 `colorScheme`）。
    static var systemIsDarkAppearance: Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    /// 「数据库统计」面板（FR-DIAG-04）。
    @Published var isDatabaseStatsPresented = false

    /// 「慢查询排行」面板（FR-DIAG-03）。
    @Published var isSlowQueryPresented = false

    // 对话式诊断（FR-AI-03）：面板状态与取证结果。
    // 与 Core 的分工：这里只负责"把证据取回来、把回答交出去解读"，判据全在 Core。
    @Published var isDiagnosisPresented = false

    /// 连接上下文里的诊断入口（`FR-STD-DB-DIAG-006`）：从对象树右键带进来的作用域。
    ///
    /// `nil` = 这一轮诊断是从编辑器那条语句发起的（老入口），作用域与以前完全一样。
    /// 有值 = 连接 / 库 / 对象 / 最近一次执行的读数都已带进上下文，取证按**对象**取。
    @Published var objectDiagnosisScope: DiagnosisScope?

    /// 结论里点对象名 → 树上那个节点的一次**跳转请求**（`FR-STD-DB-DIAG-006` ②）。
    ///
    /// 展开状态住在树视图本地（`ObjectTreeView.expandedIDs`），面板够不到，所以面板只发请求；
    /// 树在 `onChange` 里展开路径、选中节点，然后把请求清掉（一次性，不重放）。
    @Published var treeJumpRequest: ObjectTreeJumpRequest?


    // 维护任务编排（FR-AI-04）：计划文本、审阅结果与执行状态。
    @Published var isMaintenancePresented = false

    // 外部调用审批（FR-AI-10 的界面那一半）：待审批队列 + 决定。
    @Published var isMCPApprovalPresented = false
    // 笔记（DOYAH-01/03）：面板状态。判据（检索/来源/安全边界）都在 Core，这里只做搬运。
    // 注意：**不再有 `isNotesPresented`** —— 笔记是活动栏上的一栏（`ActivityBarItem.notes`），
    // 不是浮在上面的弹窗；两个入口并存会让人不确定"关掉这个窗口笔记还在不在"。
    @Published var notes: [Note] = []
    @Published var notesQuery = ""
    /// **「查」那一格的展开态**（`FR-NOTEUI-04` · 人类主人 2026-10-10 原话见
    /// `App/Views/SearchPresentation.swift`）：**默认收起** —— 左区顶部那一行上不再有一格
    /// 常驻的搜索框，只有一枚放大镜图标，点它才把框子浮出来。
    ///
    /// 状态住在这里（不是视图里的 `@State`）的口径与其它面板一致：**探针要能驱动它**
    /// —— `TestsUISnapshot/NotesSearchRevealProbeTests.swift` 的「点图标前 / 后」两态读数
    /// 就是它；视图里的 `@State` 外面读不到、也写不进。
    @Published var noteSearchRevealed = false
    /// **两级导航的树与归属**（队列 `L-97` 界面半第一片）：架 / 笔记本 + 每条笔记挂在谁名下。
    /// 纯逻辑在 `Plugins/Notes/Sources/NoteNavigation.swift`（判据 `Tests/NoteNavigationTests.swift`），这里只做搬运 ——
    /// 宿主层不自己写过滤（「按笔记本筛笔记」只许经 `NotesNavigation.filter`）。
    @Published var notesNavigation = NotesNavigation(directory: NotebookDirectory(shelves: [], notebooks: []), placements: [])
    /// 界面上「正在看哪一块」：全部 / 某个架 / 某个笔记本 / 某个标签 / 最近。认不出的目标由 Core 归一成 `.all`。
    @Published var notesScope: NotesScope = .all
    /// **中栏列表的排序**（队列 `L-184` 第二片）：默认「最近更新在前」（三栏重排之前就是这个口径）。
    /// 总序与第二关键字在 Core（`NotesSortOrder.comparator`）—— 视图只画一个选择器。
    @Published var notesSortOrder: NotesSortOrder = .updatedDesc
    /// 搜索范围那枚开关（当前范围 / 全部笔记本）—— 只影响搜索结果的筛选。
    @Published var notesSearchScope: NotesSearchScope = .current
    /// **回收站**（`FR-NTS-NOTE-TRASH-001`）：状态与转移都归 `NoteTrashStore` —— 功能自己持有状态，
    /// 宿主只留一个引用。判定与上限读数仍在 Core（`NoteTrashSummary`），界面不许自己算日子。
    let noteTrash = NoteTrashStore()
    /// 回收站自己的 `objectWillChange` 要转发给宿主：视图观察的是 `AppState`
    /// （`sheet(isPresented:)` 拿的是宿主这一层的公开面），不转发则状态变了界面不刷新。
    var trashForwarding: AnyCancellable?
    /// **上一次整理动作的撤销快照**（契约 §15.5「一步可撤销」）：批量删除 / 删笔记本之后挂在这里，
    /// 列表栏头那一条「撤销」按它退回去。`nil` = 没有可撤销的（界面上不出现那一条）。
    @Published var lastNoteOrganizeUndo: NoteOrganizeUndo?
    /// **浮动式书架的两态**（`FR-NOTEUI-02`/`-03` · 派单 `T-20261010-166` §三.2 · 人类主人
    /// 2026-10-10 原话②：「**笔记本管理栏可以节约空间改成浮动式的，把笔记管理左栏放到目前的
    /// 笔记本管理导航栏去。**」）。
    ///
    /// ## 为什么这个状态住在 `AppState`
    ///
    /// 「悬停浮出 / 移开收起」是**跨两处视图**的一件事：入口那一枚图标画在**笔记列表的栏头里**
    /// （左边那一栏的顶部），浮出来的那一块是它上面的**覆盖层**（`NotesAreaView` 的 overlay）。
    /// 一个视图局部 `@State` 盖不住两处 —— 两处各揣一个的话，「悬停入口 ⇒ 覆盖层出现、移开 ⇒
    /// 两块一起收」永远对不上（`L-59` 那一课的同一个形状：状态活在哪，决定了它能不能被两处共用）。
    /// 写入口唯一 = `setNotesShelfRevealed(_:)`。
    ///
    /// ## 边界（如实登记）
    ///
    /// 这一位记的是**结果**（浮出 / 收起），不是「鼠标坐标」：鼠标进出的判定在视图那一层
    /// （`.onHover`），这里只留两态。所以探针可以**直接把它摆到「悬停后」那一档**再量几何
    /// —— 离屏宿主里合成悬停不响应（见 `NotesLayoutProbeTests` 头注释那三条硬边界），
    /// 「鼠标真悬停」那一下仍归实跑的人眼证据。
    @Published internal(set) var notesShelfRevealed = false
    /// **删除确认框**（队列 `L-97` 界面半第二片）：挂在界面上的那一个删除请求。
    /// 计划从库里**现算**（`NoteLibrary.removalPlan`）——界面算不出来，也不该自己算一遍。
    @Published var pendingContainerRemoval: ContainerRemovalRequest?
    /// **单条删除的确认**（人类主人令 `T-20261007-079` ② / `T-20261007-081`）：挂在界面上的那一个
    /// 删除请求。破坏性操作先问一次 —— **判据：点删除后条目数不变，直到确认**。
    /// 规则在 Core `NoteRemovalPrompt`（判据 `TestsUISnapshot/NotesLayoutProbeTests.swift`）。
    @Published var pendingNoteRemoval: NoteRemovalRequest?
    /// **容器编辑**（队列 `L-97` 界面半第四片：新建 / 重命名）：挂在界面上的那一次编辑请求
    /// （`nil` = 没在编辑）。规则在 Core `NotebookEditPrompt`，这里只做搬运。
    @Published var pendingContainerEdit: ContainerEditRequest?
    /// 编辑弹框里那个名字输入框的当前值（**唯一来源**：「确定」的灰着与 `commitContainerEdit`
    /// 的守卫都读它 —— `L-50` 那一课：两处各写一遍必分家）。
    @Published var containerEditName = ""
    /// **多选集合**（队列 `L-97` 界面半第五片）：行上 ⌘ / ⇧ 点选出来的那一批。
    /// 规则在 Core `NoteSelectionRule`（判据 `Tests/NoteSelectionPromptTests.swift`）——
    /// 视图只把**当前事件的修饰键**交进来，本文件不自己判修饰键。
    @Published var selectedNoteIDs: Set<UUID> = []
    /// 范围选择的锚点（⇧ 点从哪儿起算）。**不进界面**：它只影响下一次 ⇧ 点。
    var noteSelectionAnchor: UUID?
    /// **检索状态**（队列 L-44，2026-09-28）：界面检索改走库以后，「这一屏的结果是怎么来的」
    /// 就成了必须有出处的一件事 —— 三种态各自对应一句如实话（见 `noteSearchHint`）。
    @Published internal(set) var noteSearchState: NoteSearchState = .idle
    /// 三个编辑框（标题 / 正文 / 标签）：**任何一个变了都算「编辑器有改动」**（片 `N2-4`）。
    /// `didSet` 里只做两件事（见 `noteEditorTextChanged`）：标脏 + 重排**停顿计时**——
    /// 计时不是「每键入一次写一次库」，而是「停手 `NoteAutosave.pauseWindow` 之后写一次」。
    @Published var noteEditorTitle = "" {
        didSet { noteEditorTextChanged() }
    }
    @Published var noteEditorBody = "" {
        didSet { noteEditorTextChanged() }
    }
    /// **编辑器里那一份正文的权威源**（片 `WY-2a`）：编辑面（`NotesRichTextEditor`）每敲一次就把
    /// 整棵 span 树回推到这里，`writeNoteEditor` 用它经 `setNoteSpans` 落库。
    ///
    /// 与 `noteEditorBody` 的关系是**单向投影**：spans 是源，`body` = `NoteBodyProjection.markdown(from:)`。
    /// 为什么它**没有** `didSet`：它从不单独变 —— 每一次都由编辑面同一批回调（`textDidChange` /
    /// `install`）与 `noteEditorBody` **一起**推上来，脏标记由 `noteEditorBody` 那一处记（一处记两次
    /// 就会多出一串重复的停顿计时，`L-172` 同一课）。
    @Published var noteEditorSpans: [NoteSpan] = []
    @Published var noteEditorTags = "" {
        didSet { noteEditorTextChanged() }
    }
    /// **当前这条笔记挂着的附件索引**（`FR-NTS-NOTE-ATTACH-001`）：界面只画这份读数。
    /// 库里的 `note_attachment` 只存路径，二进制在文件系统（`NoteAttachmentStore`）。
    @Published internal(set) var noteAttachments: [NoteAttachment] = []
    /// 其中**文件已经不在了**的那些（判据②「附件缺失时明确提示」的读数面 —— 界面按它画缺失态）。
    @Published internal(set) var missingNoteAttachments: [NoteAttachment] = []
    /// 删笔记之后**还留在盘上的附件清单**（判据③：另行确认才删文件）。
    /// 非空 ⇒ 界面弹一次「文件要一起删吗」，两个出口都是人按的。
    @Published var pendingAttachmentCleanup: [NoteAttachment] = []
    @Published var isAttachmentCleanupPresented = false
    /// **当前是「预览」还是「改」**（片 `N2-3a`「单击预览」；枚举见文件头的 `NoteEditorMode`）。
    ///
    /// 默认 `.edit` —— 与 `N2-3a` 之前一致（没点过任何行时编辑器就是可编辑的）。
    /// **四个入口**改它：`handleNoteRowClick`（单击 ⇒ `.preview`）、`beginEditingCurrentNote`
    /// （双击**内容区** ⇒ `.edit`；片 `N2-3b`）、`edit(_:)` 与 `beginNewNote()`
    /// （既有的「改」/「新建」，以及列表行**双击** ⇒ `.edit`）。
    @Published var editorMode: NoteEditorMode = .edit
    var noteBeingEdited: UUID?

    // MARK: - 自动保存（片 `N2-4` · 人类主人令 `T-20261007-006` 第二节第六条）

    /// 编辑器现在这一份的**保存状态**（工具条画它、状态栏说它、机器判据也读它 —— 唯一出处）。
    /// 口径与停顿窗口在 `Plugins/Notes/Sources/NoteStorage/NoteAutosave.swift`。
    @Published internal(set) var noteSaveState: NoteSaveState = .idle
    /// 编辑器里有没有**还没落库**的改动（`noteSaveState == .idle` ⇔ 没有）。
    var noteEditorDirty = false
    /// 正在跑的计时 / 写库那一发（**唯一一处**：新一轮改动与「切走即存」都会把上一发收掉重排）。
    var noteAutoSaveTask: Task<Void, Never>?
    /// 正在跑的「从库里读回正文权威源 spans」那一发（片 `WY-2a`；见 `loadEditorSpans`）。
    /// 换一条笔记就把它收掉重排 —— 迟到的读数属于上一条，装到当前这一条上就是串内容。
    var noteSpansLoadTask: Task<Void, Never>?
    /// 正在跑的「读这条笔记的附件索引 + 文件在不在」那一发（`FR-NTS-NOTE-ATTACH-001`）。
    /// 与 spans 那一发同一条口径：换一条笔记就收掉重排，迟到的读数不许装到当前这一条上。
    var noteAttachmentLoadTask: Task<Void, Never>?
    /// 装内容进编辑器期间置真 —— 那三个 `didSet` 据此**不把「装进来的」当成「用户改的」**。
    var isLoadingNoteEditor = false
    /// 刚落库、还没被 `reloadNotes()` 反映到 `notes` 里的那一份（**读旧列表的窗口期**）。
    /// 回到同一条笔记时优先用它，否则用户会看到「自己刚写的字不在了」（见 `loadEditorContent`）。
    var pendingNoteSnapshot: NoteEditorSnapshot?

    /// **编辑器里的一份内容快照**：写库与「切走即存」都以它为据。
    ///
    /// 为什么要有它：「切走即存」那些入口**紧接着**就会改写编辑器那三个 `@Published`，
    /// 而写库是异步的 —— 不快照的话，写下去的是**下一条**的内容。
    ///
    /// **片 `WY-2a`**：多带一棵 `spans`（正文权威源）。`body` 是它的**单向投影**
    /// （构造时由 `NoteBodyProjection.markdown(from:)` 派生，与 `NoteBody.body` 同一个函数）——
    /// 快照里不保留「另一个源的正文」，落库的两列（`spans` / `body`）因此恒为同一棵树的两个形态。
    struct NoteEditorSnapshot {
        let id: UUID?
        let title: String
        let spans: [NoteSpan]
        let body: String
        let tags: String

        /// 按「正文那一份 span 树」造一个快照（`body` 由 spans 派生 —— 单向）。
        init(id: UUID?, title: String, spans: [NoteSpan], tags: String) {
            self.id = id
            self.title = title
            self.spans = spans
            self.body = NoteBodyProjection.markdown(from: spans)
            self.tags = tags
        }

        /// 转成落库用的草稿（空标题落 `无标题`，与手动「保存」同一口径）。
        func draft(untitled: String) -> NoteDraft {
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            return NoteDraft(
                title: trimmed.isEmpty ? untitled : trimmed,
                body: body,
                tags: tags.split(whereSeparator: { $0 == " " || $0 == "," || $0 == "，" }).map(String.init),
                source: NoteSource(kind: .manual)
            )
        }
    }

    // MARK: - 待办（队列 `L-100` 界面半第一片 · 清单屏）
    /// **冷启动落页偏好**（`FR-NTS-ALL-HOME-001` · 概设 §15.17【契约】）。
    ///
    /// 值是**用户偏好**，不是端内常量：构造 `AppState` 时读一次盘（= 一次冷启动），
    /// 之后只由设置面板那一个写入口 `setNoteLandingPage` 改。
    @Published internal(set) var noteLandingPage: NoteLandingPage
    /// 笔记区里当前看哪一屏（笔记 / 待办）—— `FR-NOTE-36` 的「各自入口与列表，不塞进笔记列表」。
    ///
    /// **首屏由偏好派生**（`FR-NTS-ALL-HOME-001`）：初值在 `init` 里落成 `noteLandingPage.module`
    /// （未设置 ⇒ 待办，见 `NoteLandingPage.defaultPage`）。页内切换（`setNotesModule`）
    /// **不回写**偏好 —— 需求 §3.5.18「不做」那一条：不是「记住上次所在页」。
    @Published internal(set) var notesModule: NotesModule
    /// 「笔记」菜单那四条导出 / 导入命令的**请求位**（`FR-NTS-NOTE-EXPORT-001`）。
    ///
    /// 命令只写请求，不自己弹模态面板（`performPaletteCommand` 可能在没有窗口的宿主里被调用）；
    /// 笔记面视图读到请求就清位并调 `exportNotesPanel` / `importNotesPanel`。探针宿主里没有视图，
    /// 于是判据看到的是「请求已发出」这一档（`PaletteWiringProbeTests`）。
    @Published var notesArchiveRequest: NoteArchiveRequest?
    /// 从库里读回来的任务（**创建时间正序**，与 `NoteLibrary.todos()` 同源）。
    /// 分区只经 Core 的 `TodoPresentation.sections`（本文件不自己 `filter` 两遍 —— 那正是分家现场）。
    @Published var todos: [Todo] = []
    @Published var todoEditorTitle = ""
    @Published var todoEditorHasDue = false
    @Published var todoEditorDueAt = Date()
    @Published var todoEditorPriority: TodoPriority = .normal
    @Published var todoEditorTags = ""
    /// 编辑面里那一格「重复」的草稿（`FR-NTS-TODO-LIST-001` 的第四个本体字段；`nil` = 不重复）。
    /// 与标题 / 标签一样是**编辑器草稿**：进编辑态时从库里那一份灌进来（`edit(_:)`），
    /// 新建态清空（`beginNewTodo`），保存时随 `saveTodoFromEditor()` 一起写回。
    /// **归一不在这里**：`TodoRepeat.normalized()` 是唯一一处（界面只负责选，选完存的是归一后的值）。
    @Published var todoEditorRepeat: TodoRepeat?
    /// 编辑面里那一格「备注」的正文本（**纯文本、允换行**；契约 `Todo.note` · 片 `TD-NOTE`）。
    /// 与标题 / 标签一样是**编辑器草稿**：进编辑态时从库里那一份灌进来（`edit(_:)`），
    /// 新建态清空（`beginNewTodo`），保存时随 `saveTodoFromEditor()` 一起写回。
    @Published var todoEditorNote = ""
    /// **已完成分区默认折叠**（`FR-NOTE-36` 原文）—— 折叠状态是界面状态，默认值由 Core 给
    /// （`TodoSectionKind.isCollapsedByDefault`），这里不写第二遍。
    @Published var todoCompletedExpanded = !TodoSectionKind.completed.isCollapsedByDefault
    // MARK: - 待办：清单的「组织与检索」（队列 `L-100` 组织与检索界面半）
    /// 清单按什么排（三档；默认档由 Core 给 —— `TodoSort.Order.defaultOrder`）。
    /// 上屏的是**档位本身**，界面拿它去 `TodoQuery.board` 换一屏；本文件不自己排。
    @Published var todoSortOrder: TodoSort.Order = .defaultOrder
    /// 清单只留哪一档（五档；默认「全部」）。
    @Published var todoFilter: TodoFilter = .defaultFilter
    /// 清单怎么归堆（四档；默认「不分组」= 与界面半第一片同形）。
    @Published var todoGroupBy: TodoGroupBy = .defaultGroupBy
    /// 清单的**本地关键字检索词**（片 `TD-LIST-1` · 派单 `T-20261009-026` 的 B4）。
    ///
    /// 与 `todoFilter` / `todoSortOrder` / `todoGroupBy` **同类**（界面状态，住 `AppState`）：
    /// 切一个字只重画这一屏（`todoBoard` 重算），**不重读库、不写库** —— 清单与日历仍看同一份
    /// `todos`（`FR-NOTE-39`）。判定本身在 Core（`TodoSearch`），这里只存那个词。
    @Published var todoSearchText = ""
    /// **只读详情**看的是哪一条（片 `TD-LIST-1` 的 A6；`nil` = 没在看详情）。
    ///
    /// 与 `todoBeingEdited` 是**互斥的两态**：点清单里的一行 ⇒ 这一格被设上（只读详情）；
    /// 显式「编辑」（行的右键 / 左区那枚「编辑」）⇒ 这一格清掉、进编辑器。两态同时只可能有一个非空
    /// （`todoDetailTodo` 的口径），所以右栏不必自己判「谁优先」。
    @Published var todoDetailID: UUID?
    // MARK: - 待办：清单 / 日历（队列 `L-100` 界面半第二片 · 日历屏）
    /// 中栏看哪一档（清单 / 日历）—— `L-184` ⑤「`L-100` 待办沿用同一骨架（中栏在清单 / 日历间切）」。
    @Published var todoPane: TodoPane = .defaultPane
    /// 日历看月还是看周。
    @Published var todoCalendarView: TodoCalendarView = .initial
    /// 日历翻到的那一天（月视图看它所在的月、周视图看它所在的周）。
    /// **参照时刻由界面给**：`TodoCalendar` 自己一律不读系统时钟（同一条纪律，见那份文件的四条口径）。
    @Published var todoCalendarAnchor: Date = Date()
    /// 点中的那一天（`nil` = 还没点过 —— 当天任务区如实显示空态，不替用户选一天）。
    @Published var todoCalendarSelectedDay: Date?
    /// 正在改期的那一条（`nil` = 没开改期框）。
    @Published var todoRescheduleDraft: TodoRescheduleDraft?

    // MARK: 待办：提醒（队列 `L-100` 落法 ④ 的界面入口半）

    /// 「提醒」区当前选中的档位（**界面状态**；默认档由 Core 给）。
    @Published var todoReminderPreset: ReminderPreset = ReminderPreset.presetDefault

    /// 系统通知权限那一档（端侧唯一的读数处写它；读不出来 ⇒ 未决）。
    @Published var reminderPermission: ReminderPermission = .notDetermined

    /// 库里所有提醒，按**所属任务 id** 索引（清单行那枚小铃铛与「提醒」区读同一份）。
    @Published var todoReminders: [UUID: Reminder] = [:]

    /// 系统通知那一层的适配器（**界面只认协议** —— 谁碰 `UNUserNotificationCenter` 在源码上是一处）。
    let reminderDeliverer: ReminderDelivering = SystemReminderDeliverer()

    /// 正在编辑的那一条（`nil` = 新建）。
    var todoBeingEdited: UUID?
    @Published var mcpPendingApprovals: [MCPApprovalRequest] = []
    @Published var mcpApprovalMessage: String?
    @Published var mcpApprovalBadLines = 0
    var mcpApprovalWatcher: Task<Void, Never>?
    @Published var maintenancePlanText = ""
    @Published var maintenanceReview: MaintenancePlanReview?
    @Published var maintenanceMessage: String?
    @Published var maintenanceAllowMultipleHighCost = false
    @Published var maintenanceIsRunning = false
    @Published var diagnosisQuestion = ""
    @Published var diagnosisEvidence: [DiagnosisEvidence] = []
    @Published var diagnosisReply = ""
    @Published var diagnosisReport: DiagnosisAdviceReport?
    @Published var diagnosisIsGathering = false
    @Published var diagnosisMessage: String?
    /// 上一次「存进笔记」**没有重复存**、而是指回的那条已有笔记（队列 `L-134`）。
    /// 界面据此给一个「打开那条」的入口 —— 只有真的发生了「同指纹已存在」才有值。
    @Published var reusedCapturedNote: Note?

    /// 「Schema 对比与同步」面板（FR-DDL-04）。
    @Published var isSchemaDiffPresented = false
    /// ER 图面板（FR-DDL-05）：由外键元数据画的图。
    @Published var isERDiagramPresented = false

    /// 「服务器级对象」面板（FR-SESS-03）：角色 / 表空间 / 扩展的浏览与增删改。
    @Published var isServerObjectsPresented = false

    /// 多个外键目标时的待选择请求（FR-DATA-06）。
    /// 结果来源表上**真的挂着外键的列**（FR-DATA-06 的入口判定用）。
    ///
    /// key = `DatabaseObjectRef.qualifiedName`；值 = 正向可跳转的列名。
    /// 没有 key = **还没读到**（界面据此不露入口），有 key 但是空集 = 读到了、这张表没有外键。
    @Published internal(set) var foreignKeyColumns: [String: Set<String>] = [:]
    /// 正在读的表（避免同一张表被几次刷新同时查询）。
    var loadingForeignKeyTables: Set<String> = []
    @Published var pendingForeignKeyJump: ForeignKeyJumpRequest?

    /// 活动栏当前选中的视图（FR-EDIT-32）。未知值回退到数据库视图，界面永远起得来。
    ///
    /// **写入口只有 `selectActivityItem(_:)` 一个**（所以是 `internal(set)`）：偏好文件、
    /// 快捷键、命令面板、代码里的直接赋值都能改它，只要有一条绕过许可证分档，
    /// "Standard 下工作区与数据库不可达"就成了摆设。收成一个入口、在入口里过一遍
    /// `LicensePresentation.resolveSelection`，这条口径才是**结构性**的而不是靠自觉。
    @Published internal(set) var selectedActivityItem: ActivityBarItem = ActivityBarItem.resolve(
        id: UserDefaults.standard.string(forKey: ActivityBarItem.storageKey)
    )

    // MARK: 版本与许可证（FR-LIC-01~05）

    /// 本机许可证的装载结果 —— 界面（活动栏 / 关于页）的**唯一来源**。
    ///
    /// 构造 `AppState` 时就同步读一次：读一个小文件而已，而"先按全量画出来、稍后再偷偷改掉"
    /// 会让用户在心里数过一遍的图标发生变化（启动瞬间闪出未授权的区，然后消失）。
    @Published internal(set) var licenseLoad: LicenseLoader.LoadResult =
        LicenseLoader.load(language: LocalizationManager.shared.effectiveLanguage)

    /// 「版本与许可证」页的呈现开关。
    @Published var isAboutLicensePresented = false

    /// 产品功能介绍（`FR-STD-WS-HELP-003`）：关于菜单与帮助菜单共用同一页。
    @Published var isProductOverviewPresented = false

    /// 当前档位的能力位（没许可证 = Standard，见 `LicenseGate`）。
    var licenseCapabilities: LicenseCapabilities { licenseLoad.entitlements.capabilities }

    /// 插件挂点装配（契约 §3.52④）：缺位的插件，其活动栏项**整体不出现且不报错**。
    /// 启动时读一次盘（清单是随包发的静态文件）；测试 / 预览可注入。
    lazy var pluginMounts: PluginMounts = .live(registry: PluginRegistry.loadDefault())

    /// 活动栏上**该出现**的那几项（未授权的区不出现，Q11 口径）。
    /// 两道判据：许可（`LicensePresentation` 那一处）+ 挂点（插件在不在）。
    var visibleActivityItems: [ActivityBarItem] {
        LicensePresentation.activityItems(for: licenseCapabilities, mounts: pluginMounts)
    }

    /// 当前档位是否含笔记。写笔记的入口都要先问这一句：Pro 里笔记区不显示，
    /// 但「诊断结论入笔记」「维护计划入笔记」这些按钮住在数据库区里，仍然点得到。
    var notesEnabled: Bool { licenseCapabilities.contains(.notes) }

    /// 切换活动栏视图。未授权的项会被落到当前档位下可见的项，并**如实说明**为什么没切过去。
    func selectActivityItem(_ item: ActivityBarItem) {
        guard let resolved = LicensePresentation.resolveSelection(item, for: licenseCapabilities) else {
            // 一个区都没授权（坏许可证）：界面照常起来，但不假装切成功了。
            statusMessage = licenseSummary
            return
        }
        if resolved != item {
            statusMessage = L(.licenseAreaNotInEdition, L(item.titleKey))
        }
        guard resolved != selectedActivityItem else { return }
        selectedActivityItem = resolved
        UserDefaults.standard.set(resolved.rawValue, forKey: ActivityBarItem.storageKey)
        // **换段就把下方面板的页签口径跟着换**（`FR-EDIT-10` 段条件：历史只在 Database 段出现，
        // 切走时若正选中它就落到该段可用页签、切回恢复）—— 判定收在 `syncLowerPaneTabWithSegment`。
        syncLowerPaneTabWithSegment()
        // 广播换区（2026-10-02 需求提出者：菜单显示要跟活动栏联动）——
        // 菜单栏那一层（`MainMenuLocalizer`）不持有本对象，靠这条对齐菜单项的显示。
        NotificationCenter.default.post(name: .doyahActivityItemChanged, object: resolved)
    }

    /// 把选中项落到当前档位下可见的项上。
    ///
    /// **不提示**：这是修一个自相矛盾的状态（上次选的项这一档看不见了），不是替用户做选择，
    /// 每次启动都弹一句"已切到笔记"只会变成噪音。
    func ensureActivitySelectionVisible() {
        guard let resolved = LicensePresentation.resolveSelection(selectedActivityItem, for: licenseCapabilities),
              resolved != selectedActivityItem else { return }
        selectedActivityItem = resolved
        UserDefaults.standard.set(resolved.rawValue, forKey: ActivityBarItem.storageKey)
        // 与 `selectActivityItem` 同一条口径：这里也是**换段**（只是不提示），页签跟着换。
        syncLowerPaneTabWithSegment()
        NotificationCenter.default.post(name: .doyahActivityItemChanged, object: resolved)
    }


    /// 许可证状态的一句话。
    ///
    /// **不再自己抄一份**（队列 L-65）：此前这里是 `LicenseLoader.summary(for:)` 的**副本** ——
    /// 因为那一份把语言写死成中文，界面上切到英文时这一行仍是中文。代价是**两份实现会漂移**，
    /// 而且已经漂了：界面这份把 `.unreadable` 的**原因丢掉了**（只显示「读不出来」，
    /// 不显示为什么），Core 那份（日志 / CLI）却说了原因。现在 Core 那份收 `language:`
    /// （语言由调用方给定），界面直接用它 —— **一句话只有一个出处**。
    var licenseSummary: String {
        LicenseLoader.summary(
            for: licenseLoad,
            language: LocalizationManager.shared.effectiveLanguage
        )
    }

    // MARK: 设备配额与设备管理（FR-STD-ALL-LIC-005）

    /// 本地设备台账（`license-devices.json`，与许可证同目录）。**台账逻辑全在 Core**，
    /// 这里只做「让界面跟着变」的那一层。
    let licenseDeviceStore = LicenseDeviceStore(
        fileURL: LicenseDeviceStore.defaultFileURL()
    )

    /// 台账变了就动一下它 —— 视图读的是下面的计算属性，靠这条通知重画。
    @Published internal(set) var licenseDeviceRevision = 0

    /// 这台机器上该许可证已登记的设备（没许可证 ⇒ 空）。
    var licenseDevices: [LicenseDevice] {
        _ = licenseDeviceRevision  // 依赖声明：台账变了要重画
        guard let license = licenseLoad.license else { return [] }
        return licenseDeviceStore.devices(for: license)
    }

    /// 还剩几台可登记（没许可证 ⇒ 0：配额来自许可证，不凭空给）。
    var licenseRemainingDevices: Int {
        guard let license = licenseLoad.license else { return 0 }
        return licenseDeviceStore.remaining(for: license)
    }

    /// 把这台 Mac 登记进来。满了就如实说「先释放哪一台」（Core 抛的 `quotaExceeded` 带建议）。
    func registerThisDevice() {
        guard let license = licenseLoad.license else {
            statusMessage = L(.licenseMissing)
            return
        }
        do {
            let name = ProcessInfo.processInfo.hostName
            try licenseDeviceStore.activate(named: name, for: license)
            licenseDeviceRevision += 1
            statusMessage = L(.licAboutDevicesTitle) + "：" + name
        } catch {
            statusMessage = Self.deviceFailureText(error, language: LocalizationManager.shared.effectiveLanguage)
        }
    }

    /// 释放一台设备（换机不锁：配额立刻回来）。
    func releaseLicenseDevice(_ id: UUID) {
        guard let license = licenseLoad.license else { return }
        do {
            try licenseDeviceStore.release(id, for: license)
            licenseDeviceRevision += 1
        } catch {
            statusMessage = Self.deviceFailureText(error, language: LocalizationManager.shared.effectiveLanguage)
        }
    }

    /// 设备操作的失败说明。**配额满必须指名建议释放哪一台**，不给人一句「已达上限」。
    static func deviceFailureText(_ error: Error, language: AppLanguage) -> String {
        switch error {
        case License.DeviceError.quotaExceeded(let max, let suggestion):
            return LocalizedStrings.format(
                .licAboutDeviceQuotaFull,
                language: language,
                String(max),
                suggestion ?? "—"
            )
        case License.DeviceError.unknownDevice, License.DeviceError.alreadyRegistered:
            return LocalizedStrings.text(.licAboutDevicesTitle, language: language)
        default:
            return LocalizedStrings.text(.licAboutDevicesTitle, language: language)
        }
    }

    /// 「账户」占位说明（R-23：语义未定，只放占位不实现登录）。
    @Published var isAccountNoticePresented = false

    /// 「账户与同步…」面板的呈现开关（片 `云F` · 契约 §6.4「账号与同步界面（最小集）」）。
    ///
    /// 与上面那条 R-23 占位说明**不是同一件事**：这一条打开的是真界面（注册页 / 登录页 /
    /// 同步开关（`S4` 原文）/ 登出 / 多端会话 / 找回入口位），而占位那条是「登录后提供什么还没定」
    /// 那个年代的说明。占位那条**本片不删、活动栏那颗按钮也不改**（不扩范围）：换不换既有入口
    /// 属语义变更，归组长裁；本片只补一处**门** + 一条菜单项。
    @Published var isAccountSyncPresented = false

    // MARK: 执行计划（FR-DIAG-01）

    /// 执行计划面板的呈现开关。
    @Published var isExecutionPlanPresented = false
    /// 最近一次解析出的计划树；`nil` = 还没跑过或解析失败。
    @Published var executionPlan: ExplainPlan?
    @Published var executionPlanError: String?
    @Published var executionPlanIsLoading = false
    /// `ANALYZE` 会**真正执行**语句，因此默认关闭；BUFFERS / JSON 只是多要些信息。
    @Published var planRunAnalyze = false
    @Published var planIncludeBuffers = false
    @Published var planUseJSON = true

    /// 「自然语言 → SQL」面板的呈现开关（菜单命令驱动）。
    @Published var isAgentSQLPresented = false

    // MARK: 执行审批与审计（FR-AI-09 / NFR-AI-03）

    /// 「审批与审计…」面板的呈现开关（菜单命令驱动）。
    @Published var isAgentAuditPresented = false

    // MARK: 对话记忆（FR-AGT-KNOW-MEM-003 · 跨会话长期记忆）

    /// 「对话记忆…」面板的呈现开关（菜单命令驱动）。
    ///
    /// 这一块过去**没有任何界面**（台账 2026-10-28 降级的另一条原话），于是「可检视 / 删除」
    /// 只存在于 Core 与单测里。面板读的是 `AgentMemoryDesk.snapshot` 那一份投影，
    /// 与上下文组装读的是**同一份事实源**（`AgentMemoryStore.defaultDirectory`）。
    @Published var isAgentMemoryPresented = false
    /// 最近一次读盘投影；`nil` = 没工作区 / 还没读过。
    @Published var agentMemorySnapshot: AgentMemorySnapshot?
    /// 最近一次写 / 删 / 重建的结论（面板据此说一句人话；`nil` = 本次打开还没动过）。
    @Published var agentMemoryNotice: AgentMemoryNotice?


    // MARK: 统一外发日志（NFR-SEC-08）
    //
    // 浏览器页签的**状态**（页签集 / 选中 / 引擎缓存）不在这里（队列 `L-149` 剩余①）：
    // 它归 `WorkspaceBrowserModel`，由工作区单独观测 —— 浏览器只是工作区的一类页签，
    // 它的加载状态不该惊动整个窗口（同族的病与修法见 `QueryEditorBuffer`）。
    // 本类只留两件**与全局有关**的事：外发日志面板、下载用的授权目录。

    /// 统一外发日志面板（NFR-SEC-08）。
    @Published var isEgressLogPresented = false
    @Published var egressEntries: [EgressEntry] = []
    @Published var egressMessage: String?
    @Published var egressError: String?
    /// 审计记录（读自本地 JSONL，顺序 = 写入顺序 = 时间顺序）。
    @Published var agentAuditRecords: [AgentActionRecord] = []
    @Published var isAgentAuditLoading = false
    /// 已提交、等待人工决策的智能体动作（FR-AI-09 逐次审批）。
    @Published var pendingAgentApprovals: [AgentApproval] = []
    /// 需要弹出审批单的那个动作；`nil` = 不弹。
    @Published var agentApprovalRequest: AgentApproval?
    /// 面板内的一行提示（导出成功 / 已清空 / 已批准…）。
    @Published var agentAuditMessage: String?
    /// 面板内的错误（读取 / 导出失败、执行失败…）。
    @Published var agentAuditError: String?

    /// 已记下的审批授权（§3.36 ④）：会话级 + 全局级，设置里逐条可撤。
    ///
    /// 每次记账 / 撤销后由 `refreshAgentApprovalGrants()` 重新投影一次 —— 界面读这一份，
    /// 判定读 `agentApprovalGrantStore`（**唯一出处**，不在视图里另算）。
    @Published internal(set) var agentApprovalGrants: [AgentApprovalGrant] = []

    // MARK: 数据任务（FR-AI-05 / FR-AI-06 / FR-AI-08）

    /// 「数据任务…」面板的呈现开关（菜单命令驱动）。
    @Published var isDataTaskPresented = false
    /// 已保存的数据任务定义（`data-tasks.json`）。
    @Published var dataTasks: [DataTaskDefinition] = []
    /// 执行历史（`task-runs.jsonl`，追加式；状态 / 行数 / 耗时 / 消息都在记录里）。
    @Published var dataTaskRuns: [TaskRunRecord] = []
    /// 每个任务当前的调度判定（App 侧 tick 更新，界面直接展示）。
    @Published var dataTaskDecisions: [UUID: ScheduleDecision] = [:]
    /// 已授权目录（`directory-bookmarks.json`），可在多个任务间复用（FR-AI-08）。
    @Published var storedDirectoryBookmarks: [DirectoryBookmark] = []
    /// 下载期间保持的目录访问权（FR-EDIT-34，完成 / 失败后统一释放）。
    var browserDownloadGrants: [DirectoryGrant] = []
    /// 面板内的一行提示（保存成功 / 已提交审批 / 产物已导出…）。
    @Published var dataTaskMessage: String?
    /// 面板内的错误（读取 / 保存 / 导出 / 执行失败）。
    @Published var dataTaskError: String?

    let dataTaskStore = DataTaskStore.shared
    let directoryBookmarkStore = DirectoryBookmarkStore.shared
    /// 目录选择器：Core 只定义 `DirectoryPicker` 协议，真实实现用 `NSOpenPanel`（FR-AI-08）。
    let dataTaskDirectoryPicker: any DirectoryPicker = OpenPanelDirectoryPicker()

    // MARK: - 查询自动归档（FR-EDIT-31）

    /// 是否把执行过的 SQL 自动归档成当天的 `.sql` 文件（默认关闭，需先选目录）。
    @Published var isSQLArchiveEnabled: Bool =
        UserDefaults.standard.object(forKey: "sqlArchive.enabled") as? Bool ?? false {
        didSet { UserDefaults.standard.set(isSQLArchiveEnabled, forKey: "sqlArchive.enabled") }
    }

    // MARK: 备份 / 恢复面板（FR-IO-04）

    /// 面板是否呈现。
    @Published var isBackupRestorePresented = false
    /// 执行日志（逐行追加；面板直接显示它 —— 与 CLI 是同一份输出）。
    @Published internal(set) var backupRestoreLog: [String] = []
    /// 正在执行。
    @Published internal(set) var isBackupRunning = false

    /// 备份 / 恢复**起子进程用的执行器**（探针缝）。
    ///
    /// 生产 = `FoundationProcessRunner`（真起 `pg_dump` / `pg_restore`）。探针换上假的之后，
    /// `runBackupPlan` / `runRestoreSections` 走的仍是生产那条路 —— 计划 → argv → 环境变量 →
    /// 日志逐行 → 退出码判读 —— 只有「谁去执行」换掉了。
    ///
    /// 为什么要开这一处：`FR-STD-DB-IO-003` / `-004` 的台账备注长期是「界面点击待人工点验」，
    /// 而「点了执行到底跑了几条命令、argv 长什么样、失败后有没有说清从哪一段续跑」这些
    /// **都不是只有人眼能判** —— 卡住的是 `BackupExecutor()` 在方法体里直接 new，探针没处注入。
    /// 生产默认值外面再包一层**外发留痕**（`NFR-ALL-GATE-SEC-008`）：`pg_dump` / `pg_restore`
    /// 本身就是一次出网（数据发往 / 取自远端库），日志里必须有这一条 —— 否则「所有离开本机的
    /// 网络请求」这句承诺在备份这条路上直接不成立。只记程序名与退出码，**不记 argv**（口令与连接串不进日志）。
    var backupRunner: any ExternalProcessRunner = EgressRecordingProcessRunner(
        origin: "数据库 · 备份 / 恢复（外部程序）",
        wrapped: FoundationProcessRunner()
    )


    /// 跑一个外部程序并把输出**收集**回来（只用于 `--version` 这类只读探测）。
    ///
    /// 执行器是回调式的（返回退出码、输出逐行走回调），所以这里用一个 actor 收集 ——
    /// 回调是 `@Sendable` 且可能来自别的线程，直接往数组里 append 会踩并发。
    func runExternalProcess(executable: String, arguments: [String]) async -> String {
        let collector = OutputCollector()
        do {
            _ = try await FoundationProcessRunner().run(
                executable: executable,
                arguments: arguments,
                environment: [:]
            ) { line in
                Task { await collector.append(line) }
            }
            return await collector.joined()
        } catch {
            return ""
        }
    }




    // MARK: 连接保活心跳（FR-CONN-20）

    /// 是否开启保活（间隔可配置、可关闭）。持久化到 UserDefaults。
    @Published var isKeepAliveEnabled: Bool =
        UserDefaults.standard.object(forKey: "keepAlive.enabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(isKeepAliveEnabled, forKey: "keepAlive.enabled") }
    }

    /// 空闲多久发一次心跳（秒）。
    @Published var keepAliveIntervalSeconds: Int =
        UserDefaults.standard.object(forKey: "keepAlive.intervalSeconds") as? Int ?? 60 {
        didSet { UserDefaults.standard.set(keepAliveIntervalSeconds, forKey: "keepAlive.intervalSeconds") }
    }

    /// 每条连接的最后一次**真实活动**时间（心跳成功也会刷新它）。
    var serviceLastActivity: [ServiceKey: Date] = [:]

    /// 心跳结果（界面可显示"连接已不通"）。
    @Published internal(set) var keepAliveRecord = KeepAliveRecord()

    var keepAliveTask: Task<Void, Never>?

    var keepAlivePolicy: KeepAlivePolicy {
        KeepAlivePolicy(isEnabled: isKeepAliveEnabled, intervalSeconds: keepAliveIntervalSeconds)
    }

    /// 启动心跳循环。**每 15 秒看一次**（比最小间隔还密），
    /// 只有"确实空闲够久"的连接才会收到心跳 —— 见 `KeepAliveScheduler`。
    func startKeepAliveTicker() {
        keepAliveTask?.cancel()
        keepAliveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15 * 1_000_000_000)
                await self?.keepAliveTick()
            }
        }
    }



    /// 归档面板是否呈现。
    @Published var isSQLArchivePresented = false

    /// 归档目录的当前状态（界面直接显示整句）。
    @Published internal(set) var sqlArchiveStatus: DirectoryAccessStatus?

    /// 归档根目录的来源：单独指定 / 跟随工作区 / 没有（FR-EDIT-32 衔接）。
    @Published internal(set) var sqlArchiveSource: ArchiveLocation.Source = .none

    /// 查询记忆索引（FR-AI-13 S2）：**纯派生缓存**，事实源始终是归档 `.sql` 文件。
    ///
    /// 删掉重建即可、不丢任何数据 —— 所以这里不需要任何持久化，也不必为它做迁移。
    @Published internal(set) var queryMemoryIndex = QueryMemory.Index()

    /// 索引正在后台重建：避免一次执行后又触发一次重建（同一条 SQL 只该索引一遍）。
    var isBuildingQueryMemoryIndex = false

    /// 工作区路径的提供者（由 App 层注入；AppState 不该直接依赖工作区存储）。
    var workspacePathProvider: (() -> String?)?

    /// 归档目录的书签**单独存一个文件**，免得出现在数据任务面板的「使用已授权目录」列表里。
    let sqlArchiveBookmarks = DirectoryBookmarkStore(fileName: "sql-archive-bookmark.json")

    /// 写入串行化：两次执行几乎同时结束时不至于互相覆盖。
    let sqlArchiveWriter = SQLArchiveWriter()

    /// 查询历史的落盘门面（`DR-02` 持久化 · 队列 `HIST-1`）—— **写入 / 清空 / 单条删 /
    /// 启动加载的唯一入口**。内存里的 `queryHistory` 只是它的回读镜像；
    /// 「500 条 / 90 天」的上限在门面 `QueryHistoryStore.prune` 那一处裁（这里不自己截断）。
    let queryHistoryStore = QueryHistoryStore.defaultStore()
    /// App 侧调度 tick（Core 的 `TaskScheduler` 不启定时器、只做纯时间计算）。
    var dataTaskTicker: Task<Void, Never>?
    /// 已提交审批、等待人工决定的任务执行（审批单 id → 待办）。
    var pendingDataTaskRuns: [UUID: PendingDataTaskRun] = [:]
    /// 已尝试过的计划时刻：**同一个时间点不会被反复补跑**（错过窗口默认不自动补跑的落地）。
    var dataTaskLastAttempts: [UUID: Date] = [:]
    /// 上次成功执行时刻（调度器判重依据；从执行历史重建，不额外落盘）。
    var dataTaskLastSuccessfulRuns: [UUID: Date] = [:]

    /// 调度宽限：计划时间过去不超过 5 分钟算「到点」按计划执行；
    /// 超过 5 分钟的算「错过」——**只提示、不自动补跑**（客户端可能整天没打开，
    /// 一开就补跑十几个写库任务的风险远大于收益，见 Core 的 `TaskScheduler` 注释）。
    static let dataTaskGrace: TimeInterval = 300
    /// 调度 tick 间隔。
    static let dataTaskTickInterval: Duration = .seconds(30)

    // MARK: 高危语句保护（FR-EXEC-16）

    /// Safe Mode 开关；默认开启（安全默认）。用 `UserDefaults` 记住，与语言偏好同一套做法。
    @Published var isSafeModeEnabled: Bool =
        UserDefaults.standard.object(forKey: ExecutionSafetyDefaults.safeModeKey) as? Bool ?? true {
        didSet { UserDefaults.standard.set(isSafeModeEnabled, forKey: ExecutionSafetyDefaults.safeModeKey) }
    }
    /// 是否连普通写操作也要确认（默认关：凡事弹窗会让人闭眼点继续）。
    @Published var isConfirmAllWritesEnabled: Bool =
        UserDefaults.standard.object(forKey: ExecutionSafetyDefaults.confirmAllWritesKey) as? Bool ?? false {
        didSet { UserDefaults.standard.set(isConfirmAllWritesEnabled, forKey: ExecutionSafetyDefaults.confirmAllWritesKey) }
    }
    /// 被拦下、等待确认的执行请求；`nil` 表示没有待确认项。
    @Published var pendingExecution: PendingExecution?

    // 运行范围不再是一个用户设置（FR-EXEC-14，2026-09-27 需求提出者拍板）：
    // **有选区就跑选中的那段，没选区就跑整篇** —— 由 `ExecutionScope.resolve` 自动判定，
    // 工具条上那个三档菜单已删。原 `execution.scope` 这个 `UserDefaults` 键不再读取。

    // MARK: 下方面板（结果 / 问题 / 输出 / 终端 / 调试控制台）

    /// 下方面板是否显示。用 `UserDefaults` 记住，与 Safe Mode / 运行范围同一套做法。
    @Published var isLowerPaneVisible: Bool =
        UserDefaults.standard.object(forKey: "ui.lowerPaneVisible") as? Bool ?? true {
        didSet { UserDefaults.standard.set(isLowerPaneVisible, forKey: "ui.lowerPaneVisible") }
    }

    /// 下方面板是否最大化（占满编辑区，编辑器让位）。同样用 `UserDefaults` 记住。
    @Published var isLowerPaneMaximized: Bool =
        UserDefaults.standard.object(forKey: "ui.lowerPaneMaximized") as? Bool ?? false {
        didSet { UserDefaults.standard.set(isLowerPaneMaximized, forKey: "ui.lowerPaneMaximized") }
    }

    /// 下方面板的**用户拖出来的高度**（队列 `L-181`：顶边拖拽把手）。持久化，与上面两项同一套做法。
    /// 未拖过时用 `LowerPaneSizing.expandedIdealHeight`（面板默认高度口径）。
    @Published var lowerPaneHeight: CGFloat =
        UserDefaults.standard.object(forKey: "ui.lowerPaneHeight") as? Double
            ?? Double(LowerPaneSizing.expandedIdealHeight) {
        didSet { UserDefaults.standard.set(Double(lowerPaneHeight), forKey: "ui.lowerPaneHeight") }
    }

    /// 当前选中的下方面板页签。
    @Published var lowerPaneTab: LowerPaneTab =
        LowerPaneTab(rawValue: UserDefaults.standard.string(forKey: "ui.lowerPaneTab") ?? "") ?? .problem {
        didSet {
            UserDefaults.standard.set(lowerPaneTab.rawValue, forKey: "ui.lowerPaneTab")
            // 用户在**非 Database 段**又自己换了一枚（比如在工作区段点「输出」）⇒ 那次「历史」
            // 不再需要恢复 —— 「恢复上次选中」恢复的是**切走那一刻**的选中；之后用户明确点过
            // 别的，就听用户当下的（否则切回来会把他刚点的那一枚顶掉）。
            if !isHistoryPaneAvailable, lowerPaneTab != .history {
                restoresHistoryTabOnReturnToDatabase = false
            }
        }
    }

    /// 下方面板的页签里**这一档可见的那几枚**（外层页签条只画它给的那几枚）。
    ///
    /// `FR-EDIT-10`（v3.326 扩写 · 队列 `HIST-2`）：「历史」**只在 Database 客户端段出现**
    /// —— 工作区段没有查询上下文。段条件的**唯一出处就是这一句**：视图里再写一遍 `if`
    /// 就是第二处口径，页签条与将来别的消费者迟早各说各话。
    /// 序 = 问题 / 输出 / 终端 / 调试控制台 / 变更 / 回执 / 历史（`LowerPaneTab.allCases` 的顺序就是显示顺序）。
    /// **「变更」两段都在**（`FR-STD-WS-VCS-001`）：仓库身份跟着工作区走，跟用户此刻在哪一段无关；
    /// 没有工作区时那一页如实画空态，不藏起来（藏起来会让「为什么这里没有 Git」多一次提问）。
    var availableLowerPaneTabs: [LowerPaneTab] {
        isHistoryPaneAvailable ? LowerPaneTab.allCases : LowerPaneTab.allCases.filter { $0 != .history }
    }

    /// 「历史」页签本档可见吗（`FR-EDIT-10` 的段条件：仅 Database 客户端段）。
    var isHistoryPaneAvailable: Bool { selectedActivityItem == .database }

    /// 切段前「历史」是不是正被选中 —— 供「切回 Database 段 ⇒ 恢复上次选中」用。
    ///
    /// **记在内存里、不落盘**：它记的是「上一次在 Database 段选的是哪一枚」，而落盘的
    /// `ui.lowerPaneTab` 记的是**当前真正生效的那一枚**（切到工作区段时是终端）。
    var restoresHistoryTabOnReturnToDatabase = false






    // MARK: - 新建表（FR-DDL-03）



    // MARK: 执行回执（`FR-STD-DB-TASK-003`）

    /// 回执渲染要用的文案 —— **唯一出处**（Core 里没有面向用户的字面量，这里把语言表搬过去）。
    var receiptLabels: ExecutionReceipt.ReceiptLabels {
        ExecutionReceipt.ReceiptLabels(
            title: L(.receiptTitle),
            executedAt: L(.receiptExecutedAt),
            outcome: L(.receiptOutcome),
            duration: L(.receiptDuration),
            durationFormat: { L(.receiptSeconds, $0) },
            affectedRows: L(.receiptAffectedRows),
            affectedRowsUnmeasured: L(.receiptAffectedUnmeasured),
            statements: L(.receiptStatements),
            connection: L(.receiptConnection),
            database: L(.receiptDatabase),
            scope: L(.receiptScope),
            results: L(.receiptResults),
            resultsFormat: { L(.receiptResultsFormat, $0, $1, $2) },
            resultsTruncated: { L(.receiptResultsTruncated, $0) },
            error: L(.receiptError),
            sql: L(.receiptSQL),
            redaction: L(.receiptRedaction),
            redactionFormat: { L(.receiptRedactionFormat, $0, $1, $2) },
            outcomes: [
                .succeeded: L(.receiptOutcomeSucceeded),
                .failed: L(.receiptOutcomeFailed),
                .cancelled: L(.receiptOutcomeCancelled),
                .refused: L(.receiptOutcomeRefused)
            ]
        )
    }




    /// 落盘那一半（**唯一**写盘出口，面板与探针共用）：成功返回真、并把「N 条 → 文件名」写进状态栏，
    /// 失败给可读原因并返回假（不写半截文件：`.atomic` 由这里统一给）。
    @discardableResult
    func writeReceipts(_ log: ExecutionReceiptLog, to url: URL) -> Bool {
        do {
            let data = try log.exportData()
            try data.write(to: url, options: [.atomic])
            statusMessage = L(.receiptExported, log.count, url.lastPathComponent)
            return true
        } catch {
            errorMessage = L(.receiptExportFailed, ErrorPresenter.message(for: error))
            return false
        }
    }

    /// 清空这个页签的回执（它与「清空输出日志」是两枚按钮：日志是流水，回执是审计读数）。
    func clearReceipts(for tabID: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == tabID }), !tabs[index].receiptLog.isEmpty else {
            statusMessage = L(.receiptClearEmpty)
            return
        }
        tabs[index].receiptLog.removeAll()
        statusMessage = L(.receiptCleared)
    }

    func putReceiptsOnPasteboard(_ text: String, count: Int) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        statusMessage = L(.receiptCopied, count)
    }

    /// 当前生效的执行安全策略。
    ///
    /// **生产标签会强制高危确认**（FR-CONN-16 与 FR-EXEC-16 的联动）：
    /// 用户把 Safe Mode 总开关关掉也照样提示 —— 总开关的语义是"别烦我"，
    /// 但生产库上误删的代价与该诉求不对称。
    var executionSafetyPolicy: ExecutionSafetyPolicy {
        ExecutionSafetyPolicy.policy(
            for: selectedConnection?.appearance ?? ConnectionAppearance(),
            isEnabled: isSafeModeEnabled,
            confirmAllWrites: isConfirmAllWritesEnabled,
            // 只读是连接的属性，不受 Safe Mode 开关影响（见 `ExecutionSafetyPolicy.isReadOnly`）
            isReadOnly: selectedConnection?.isReadOnly ?? false
        )
    }

    /// 用户点了「仍然执行」。
    ///
    /// - Parameter pending: **确认过的那个待执行项**，由弹窗所在视图直接传进来。
    ///
    /// 两处不能再这么写（2026-09-27 人工点验实测：点「仍然执行」什么都不发生）：
    /// ① **不读 `pendingExecution` 这个状态**。SwiftUI 的 `.sheet(item:)` 在关闭时会把绑定置空，
    ///    而按钮的动作是「先 `onConfirm()`（起一个 `Task`）再 `dismiss()`」—— 等 `Task` 真跑起来，
    ///    状态已经是 `nil`，`guard let … else { return }` 就**静默返回**了：既不执行，也不报错。
    ///    服务器对象面板一直把 `pending.command` 直接传进闭包（正确形状），编辑器这条照它改。
    /// ② **执行弹窗里确认过的那一份 SQL**（`sqlOverride`），不重新从编辑器解析一遍 ——
    ///    用户在弹窗上看到并批准的是这几条，期间选区变了也不该换一份跑。
    func confirmPendingExecution(_ pending: PendingExecution) async {
        pendingExecution = nil
        StartupLog.write(
            "确认执行已批准的高危语句：\(pending.statements.count) 条"
            + "（来源 \(pending.source.rawValue)，页签 \(pending.tabID.uuidString.prefix(8)))"
        )
        await executeQuery(
            for: pending.tabID,
            bypassingSafetyCheck: true,
            sqlOverride: pending.sql,
            runningSource: pending.source
        )
    }


    /// 判定不出可执行内容时的可读提示（**不静默改成跑整篇** —— 那等于把一次小操作放大）。
    func message(forRunScopeIssue issue: ExecutionScope.Issue) -> String {
        switch issue {
        case .emptySelection: return L(.runScopeEmptySelection)
        case .emptyText: return L(.runScopeEmptyText)
        }
    }

    @Published var errorMessage: String?
    @Published var statusMessage: String = L(.stateNotConnected)

    let store = ConnectionStore.shared
    // 口令存**项目内的混淆文件**（`.secrets/credentials.json`），不用系统钥匙串：
    // 钥匙串每次访问都要人工授权系统密码，远程 / IM 遥控开发时等于把自动化堵死。
    // 安全边界见 `Core/LocalSecretStore.swift`：MD5 派生密钥做 XOR 混淆 —— **是混淆不是加密**，
    /// 凭据存储：**发布形态 = 系统钥匙串**（`KeychainSecretStore`，实现在 `Platform/macOS/`）。
    ///
    /// 为什么不再写死 `FileSecretStore()`：文件实现是 **XOR 混淆**（`Core/LocalSecretStore.swift`
    /// 自己写明「是混淆不是加密」），与概要设计 §3「口令只存密钥存储」冲突
    /// （详设 §11 `DETAIL_CONFLICT` 第 1 条，2026-10-25 人类主人裁定「改实现」）。
    /// 开发 / 验收形态需要文件实现时**显式注入**，不再靠改源码默认值。
    let secretStore: SecretStore
    let savedQueryStore = SavedQueryStore.shared
    /// 任务册子落在哪 —— 生产恒为 `SQLTaskStore.shared`；探针可以把它指到临时目录，
    /// 免得验一次「点删除真的删掉了」就把用户真册子里那条删了。
    var sqlTaskStoreOverride: SQLTaskStore?

    var sqlTaskStore: SQLTaskStore { sqlTaskStoreOverride ?? .shared }
    let agentConfigurationStore = AgentConfigurationStore.shared
    /// 模型 API Key 的存储：同样是系统钥匙串（`NFR-ALL-GATE-AI-007`「密钥只进系统凭据存储」）。
    let agentKeyStore: AgentKeyStore
    /// IM 通道凭据的落点（AppID 在配置文件、Secret 在系统钥匙串；`FR-AGT-LINK-CHAN-003`）。
    let agentIMCredentialStore: AgentIMCredentialStore
    /// 审计日志（追加式 JSONL）；导出前脱敏在 Core 里完成（NFR-AI-03）。
    ///
    /// 探针可以把它指到**临时目录**：验一次「点拒绝 ⇒ 历史读作已拒绝」不该往用户的真审计
    /// （`agent-audit.jsonl`）里写一行 —— 与 `sqlTaskStoreOverride` 同一条纪律。
    var agentAuditLogOverride: AgentAuditLog?

    var agentAuditLog: AgentAuditLog { agentAuditLogOverride ?? .shared }
    let egressLog = EgressLog.shared


    /// 连接缓存键：同一个「已保存连接」可以在多个数据库上各持有一条连接。
    struct ServiceKey: Hashable {
        let connectionID: UUID
        let database: String
    }

    /// 事务上下文：**按「连接 + 数据库」归属**（FR-EXEC-15）。
    ///
    /// 事务属于连接会话而不是页签：同一连接下的多个页签共用一条连接，因此也共用同一个事务。
    /// 这也是界面必须把它显示出来的原因 —— 在别的页签里提交 / 回滚，会影响你手上这条语句。
    @Published internal(set) var transactionSessions: [ServiceKey: TransactionSession] = [:]

    var services: [ServiceKey: any DatabaseService] = [:]

    /// 探针缝（见 `ensureService`）：`nil` = 按连接真连（生产）。
    ///
    /// 为什么开在**连接的唯一收口**而不是每个只读面各开一处：会话列表 / 取消终止 /
    /// 服务器级对象 / 统计面板 / 慢查询排行这五个面都从这里取服务 ——
    /// 一处口子 ⇒ 五条都能从「界面按下去」量到「语句真的发出去」；
    /// 各开一处只会让其中一条被漏掉（漏掉的那条又会以「待人工点验」的名义挂回 🟡）。
    var serviceOverride: (any DatabaseService)?
    /// SSH 隧道（FR-CONN-18）：按连接缓存 —— 一条隧道可以被该连接的多个库共用，
    /// 断开连接时统一收掉（见 `invalidateService`）。
    var sshTunnels: [UUID: SSHTunnelProcess] = [:]
    var serverInfos: [UUID: ServerInfo] = [:]
    var connectTasks: [ServiceKey: Task<(any DatabaseService, ServerInfo), Error>] = [:]
    var executionTasks: [UUID: Task<Void, Never>] = [:]
    /// 每个页签当前这次执行的句柄：停止按钮据此**定向取消**，
    /// 而不是把同库另一个页签正在跑的语句一起干掉（R-30）。
    var executionHandles: [UUID: ExecutionHandle] = [:]

    /// 新建查询页签的编号：应用生命周期内只增不减（关闭 / 重命名不影响）。
    var tabNumbers = TabNumberGenerator()

    /// 「上次选中的连接」持久化键（FR-CONN-11）。
    static let selectedConnectionDefaultsKey = "settings.selectedConnectionID"

    /// 历史条数的上限**不在这一层记**：唯一出处是门面 `QueryHistoryStore.maxEntries`（500），
    /// `DR-02` 的「500 条或 90 天（先到者为准）」在门面那一处裁（`QueryHistoryStore.prune`）。
    /// 换上限只改门面一个数，界面这一侧自动跟上。

    /// 启动链的句柄（连接 / 保存的查询 / 浏览器页签 / **笔记列表**）。
    ///
    /// 存这个句柄不是为了产品行为（它照旧不受启动链影响），而是为了**能让调用方等它落地**：
    /// 链尾那一步会去读一次笔记库，而离屏快照测试会在建完 `AppState` 之后往库里播种夹具 ——
    /// 不等就播种，那条后台读会**晚于**播种落地、把内存列表填成刚播下的那几条。
    /// 第 59 轮实测到一次真实假红（`UISnapshotPanelsTests:702`「这一步不该往内存列表里塞东西」），
    /// 就是这条抢跑：它**看运气**（读到库的时刻与播种时刻谁先谁后），不是每次必红。
    internal(set) var startupChain: Task<Void, Never>?

    /// - Parameters:
    ///   - secretStore: 连接口令的存储。默认系统钥匙串；测试 / 开发态可注入 `FileSecretStore()`。
    ///   - agentKeyStore: 模型 API Key 的存储。默认系统钥匙串；同上可注入。
    ///   - agentIMCredentialStore: IM 通道凭据的存储。默认 = 配置文件（AppID）+ 系统钥匙串（Secret）。
    init(
        // 2026-10-31 05:57 实测：连库取口令走 `KeychainSecretStore` 时，钥匙串弹框会**卡住主线程**
        //（stack: SecItemCopyMatching → mach_msg 等授权），整轮对话与 IM 派活一起静默挂死，
        //  连主窗口都出不来。库口令因此也改走 0600 文件（`FileSecretStore`），钥匙串不再是热路径。
        secretStore: SecretStore = FileSecretStore(),
        // 2026-10-30 主人：「这个 keychain 太烦人了，总是要输入」——Ad-hoc 签名每装一版就变，
        // 钥匙串 ACL 跟着失效 ⇒ 改成 0600 文件后端（见 `FileAgentSecretStore` 的头注）。
        agentKeyStore: AgentKeyStore = FileAgentSecretStore(),
        agentIMCredentialStore: AgentIMCredentialStore = AgentIMCredentialStore(secretStore: FileAgentSecretStore())
    ) {
        FileAgentSecretStore.migrateFromKeychainOnce()
        self.secretStore = secretStore
        self.agentKeyStore = agentKeyStore
        self.agentIMCredentialStore = agentIMCredentialStore
        // **冷启动落页**（`FR-NTS-ALL-HOME-001` · 概设 §15.17）：偏好读一次，笔记区首屏由它派生。
        // 未设置 / 坏值 ⇒ 待办（`NoteLandingPage.defaultPage`）；磁盘上怎么写都不许落第三处。
        let landing = NoteLandingPage.load()
        noteLandingPage = landing
        notesModule = landing.module
        let firstTab = QueryTab(title: L(.workspaceTabTitle, tabNumbers.next()))
        tabs = [firstTab]
        selectedTabID = firstTab.id
        // 许可证决定栏上有哪几项：上次选的项在这一档可能已经不可见（Ultra 换成 Standard 时
        // `ui.activityBarItem` 里还存着 `database`）。启动就落到可见项上，否则界面会停在
        // 一个"选着但画不出来"的视图上 —— 那是最难查的一类"空白界面"。
        ensureActivitySelectionVisible()
        // **启动时对一次段与页签的口径**（`FR-EDIT-10` 段条件）：`ui.lowerPaneTab` 里可能存着
        // 「历史」，而 `ui.activityBarItem` 存的是工作区段 —— 那种组合下这一枚画不出来，
        // 面板会停在一个「选着但不显示」的页签上。判定与换段同一条（`syncLowerPaneTabWithSegment`）。
        syncLowerPaneTabWithSegment()
        // 启动时把"这一档能看到什么"记一行。理由很实际：用户来问「我的工作区 / 数据库不见了」
        // 时，看一眼 `startup.log` 就知道是哪一档、为什么（不用让他把许可证文件翻出来）。
        // 只记档位与来源，不记许可证内容。
        StartupLog.write(
            "许可证：\(licenseLoad.entitlements.edition.rawValue)"
                + " / 活动栏 [" + visibleActivityItems.map(\.rawValue).joined(separator: ",") + "]"
                + " / " + licenseSummary
        )
        // 浏览器页签的宿主接线：下载落盘目录 / 外发留痕 / 失败告知。模型只**弱**持有本类。
        workspaceBrowser.host = self
        startupChain = Task {
            await loadConnections()
            await loadSavedQueries()
            await loadSQLTasks()
            await workspaceBrowser.restoreBrowserTabs()
            // 笔记列表在启动时就载入：它现在是活动栏上的一栏，切过去必须**立刻有内容**，
            // 不能再依赖"先点一下菜单项"来触发加载。
            await reloadNotes()
            // 查询历史（`DR-02` 持久化）：启动就回读 —— 重启后历史仍在，不等「先执行一条 SQL」。
            await loadQueryHistory()
        }
        // 回收站挂宿主 + 转发它的变化。必须放在 init **末尾**：上面几个 `let` 还没就位时
        // 拿 `self` 会被编译器拒（"used before being initialized"）。
        noteTrash.attach(host: self)
        trashForwarding = noteTrash.objectWillChange.sink { [weak self] in
            self?.objectWillChange.send()
        }
    }

    var selectedConnection: ConnectionConfig? {
        connections.first { $0.id == selectedConnectionID }
    }

    var selectedTab: QueryTab? {
        tabs.first { $0.id == selectedTabID }
    }

    func serverInfo(for connectionID: UUID) -> ServerInfo? {
        serverInfos[connectionID]
    }




    /// 只在值真的变了才写 `@Published`。
    ///
    /// 给 `@Published` 赋一个**相同的值**同样会触发一次重绘；删除连接时这类白刷会叠加成
    /// 肉眼可见的抖动，所以状态重置类赋值统一走这里。
    func setIfChanged<T: Equatable>(
        _ keyPath: ReferenceWritableKeyPath<AppState, T>,
        _ value: T
    ) {
        guard self[keyPath: keyPath] != value else { return }
        self[keyPath: keyPath] = value
    }

    // MARK: - 上次选中的连接



    // MARK: - 查询历史（`DR-02` 持久化 · 门面 `QueryHistoryStore`）




    // MARK: - 清空 / 单条删除的确认（`DR-02`：可清空 · 单条删除）

    /// **挂在界面上的那一个（清空 / 删除）请求**（`nil` = 没有待确认的动作）。
    ///
    /// 规则（动作与顺序、文案键）在 Core `QueryHistoryRemovalPrompt` —— **唯一出处**；
    /// 这里只做搬运。判据：挂请求这一步**库一个字节不动**，直到 `confirmHistoryRemoval()`；
    /// 取消 = 只收掉请求（`TestsUISnapshot/QueryHistoryPaneProbeTests.swift`）。
    @Published var pendingHistoryRemoval: QueryHistoryRemovalRequest?


    /// 「清空历史」有没有可清的东西 —— **判据属性唯一出处**（`L-50` ②）。
    ///
    /// `requestClearQueryHistory` 的守卫与历史页签那枚「清空」的 `.disabled` 用的是**同一条判断**；
    /// 视图侧不许再自己写一遍 `queryHistory.isEmpty`（两处各写一遍正是 `L-50` 那一轮抓到的病根）。
    /// 台账：`Scripts/empty-action-button-dispositions.json`（`view-disabled` 档）。
    var canClearQueryHistory: Bool { !queryHistory.isEmpty }



    /// 确认框标题（**唯一生产点**；视图不自己拼句子）。
    var pendingHistoryRemovalTitle: String? {
        guard let request = pendingHistoryRemoval else { return nil }
        return L(QueryHistoryRemovalPrompt.titleKey(for: request.target))
    }

    /// 确认框正文：单条时把那条 SQL 的摘要写出来（清空那一档是通用一句）。
    var pendingHistoryRemovalMessage: String? {
        guard let request = pendingHistoryRemoval else { return nil }
        let base = L(QueryHistoryRemovalPrompt.messageKey(for: request.target))
        // 单条才把摘要补上（清空那一档没有「哪一条」这回事）。这里是**两句拼装**，
        // 不是「空数据按钮」的前置守卫 —— 所以刻意写成 `if` 而不是 `guard`（后者会被
        // `check-empty-action-buttons.py` 当成 AppState 的空守卫要求登记，而它并不是一处按钮前置）。
        if case .one = request.target, !request.subject.isEmpty {
            return base + "\n" + request.subject
        }
        return base
    }




    /// 「已归档到 …（当天 N 条）」这一句的**唯一生产点**（执行期归档与历史页的手动归档共用）。
    ///
    /// 为什么收成一处而不是两处各写一遍：`format-argument` 那条台账按**实参形状**记调用点
    /// （`Scripts/format-argument-dispositions.json`），同一个形状两处各写一遍就要再登记一次
    /// —— 而那正是「同一句话有两份口径」的机械形状。收成一处之后台账一处都不动。
    func reportArchived(directory: URL, count: Int) {
        statusMessage = L(
            .archiveSaved,
            directory.deletingLastPathComponent().lastPathComponent,
            count
        )
    }


    /// 读取归档目录书签并刷新状态（界面打开归档面板时调用）。
    func refreshSQLArchiveStatus() async {
        await resolveSQLArchiveStatus()
        // 归档位置可能刚变（换目录 / 工作区切换）—— 记忆索引跟着重算（FR-AI-13 S2）。
        await refreshQueryMemoryIndex()
    }

    func resolveSQLArchiveStatus() async {
        do {
            let bookmark = try await sqlArchiveBookmarks.all().first
            let chosenStatus = bookmark.map { MacDirectoryAccess.status(for: $0) }
            // **优先级：单独指定 > 工作区 > 没有**（判定收在 Core 的 ArchiveLocation，可单测）
            guard let resolved = ArchiveLocation.queriesDirectory(
                chosenPath: chosenStatus?.path,
                workspacePath: workspacePathProvider?()
            ) else {
                sqlArchiveSource = .none
                sqlArchiveStatus = .notAuthorized
                return
            }
            sqlArchiveSource = resolved.source
            switch resolved.source {
            case .chosen:
                sqlArchiveStatus = chosenStatus
            case .workspace:
                // 跟随工作区时**没有归档自己的书签**，但工作区的书签已经授权了这块位置。
                sqlArchiveStatus = .granted(path: resolved.url.path, isStale: false)
            case .none:
                sqlArchiveStatus = .notAuthorized
            }
        } catch {
            sqlArchiveSource = .none
            sqlArchiveStatus = .resolutionFailed(reason: ErrorPresenter.message(for: error))
        }
    }

    /// 让用户选归档目录（**取消不是错误**，只是什么都不做）。
    func chooseSQLArchiveDirectory() async {
        do {
            guard let url = try dataTaskDirectoryPicker.pickDirectory(prompt: L(.archiveChooseDirectory))
            else { return }
            let bookmark = try MacDirectoryAccess.makeBookmark(for: url, displayName: L(.archiveTitle))
            _ = try await sqlArchiveBookmarks.save(bookmark)
            await refreshSQLArchiveStatus()
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    /// 归档目录路径（展示用；没授权时为 nil）。
    var sqlArchiveDirectoryPath: String? {
        sqlArchiveStatus?.path
    }

    /// 打开归档的 `queries/` 目录，并把授权范围交回调用方释放。
    ///
    /// 「单独指定 > 跟随工作区」的判定只在 `ArchiveLocation` 里写一次：
    /// 写入归档和重建记忆索引都走这里，免得两处各写一遍（补必漏）。
    func openQueriesDirectory() async throws -> (url: URL, grant: DirectoryGrant?)? {
        var grant: DirectoryGrant?
        var chosenPath: String?
        if let bookmark = try await sqlArchiveBookmarks.all().first {
            let opened = try MacDirectoryAccess.open(bookmark)
            grant = opened
            chosenPath = opened.url.path
        }
        guard let resolved = ArchiveLocation.queriesDirectory(
            chosenPath: chosenPath,
            workspacePath: workspacePathProvider?()
        ) else {
            grant?.stopAccessing()
            return nil
        }
        return (resolved.url, grant)
    }


    /// 把一次执行写进当天归档。
    ///
    /// **归档失败绝不影响执行结果** —— 只把可读原因写进状态栏：
    /// 一个"顺手存文件"的功能不该让查询看起来失败了。
    func archiveExecutedSQL(
        sql: String,
        configuration: ConnectionConfig,
        database: String?,
        duration: TimeInterval,
        affectedRows: Int?,
        succeeded: Bool,
        note: String?
    ) {
        // 「本次执行不记录」（FR-AI-15）：判定收在 Core 的 `MemoryRecordingPolicy` ——
        // 这里再写一遍 `if isSQLArchiveEnabled && !suppress` 就是第二套判据，迟早漂移。
        guard memoryRecordingPolicy.shouldRecord else { return }

        let entry = SQLArchiveEntry(
            sql: sql,
            firstExecutedAt: Date(),
            lastExecutedAt: Date(),
            connection: configuration.displayTitle(untitled: L(.connectionUntitled)),
            database: database ?? "",
            durationSeconds: duration,
            affectedRows: affectedRows,
            succeeded: succeeded,
            note: note
        )

        Task { [weak self] in
            guard let self else { return }
            do {
                // 「单独指定 > 跟随工作区」的解析与记忆索引用同一个入口，不写两遍。
                guard let opened = try await self.openQueriesDirectory() else { return }
                defer { opened.grant?.stopAccessing() }
                let directory = opened.url

                // 归档落在 queries/ 子目录，避免和数据任务产物、以及工作区里的代码混在一起。
                let count = try await self.sqlArchiveWriter.append(entry, in: directory)
                self.reportArchived(directory: directory, count: count)
                // 刚写进去的这条应该马上可用于补全（FR-AI-13 S4）；重建在后台、失败也不影响执行结果。
                await self.refreshQueryMemoryIndex()
            } catch {
                self.statusMessage = L(.archiveFailed, ErrorPresenter.message(for: error))
            }
        }
    }


    // MARK: - 结果导出（FR-RES-06）

    /// 结果行数超过这个值才走流式（游标逐页）导出。
    ///
    /// 为什么要有阈值而不是"一律流式"：小结果集走游标要额外发 `BEGIN` / `DECLARE` / `CLOSE` / `COMMIT`
    /// 四条语句，**日常导出反而变慢**；而流式的收益（峰值内存与行数无关）只在结果很大时才成立。
    /// 5000 行是"人的日常"与"大结果集"之间的一条线：结果表自己的分页默认档也在同一量级。
    static let streamingExportRowThreshold = 5_000
    /// 游标每页取多少行（与 CLI 的默认档一致）。
    static let streamingExportPageSize = CursorPaging.defaultPageSize


    /// 为什么这次**不能**走流式；能走时返回 nil。
    ///
    /// 只判两类硬约束（都是"流式在语义上就不成立"，不是性能取舍）：
    /// ① 页签里的 SQL 不是**单条查询**（游标只能 `DECLARE ... CURSOR FOR <一条查询>`）；
    /// ② 当前连接正处在**手工事务**里 —— 游标导出会自己 `BEGIN` / `COMMIT`，
    ///    那会把用户的手工事务一起提交掉（`CursorPaging` 的类型注释里写明了这条责任）。
    func streamingExportRefusal(for tab: QueryTab) -> String? {
        if let key = transactionKey(for: tab),
           let session = transactionSessions[key],
           session.phase.isOpen {
            return L(.exportStreamReasonManualTransaction)
        }
        let databaseType = connections.first { $0.id == tab.connectionID }?.dbType ?? .postgresql
        let statements = StatementSplitter(databaseType: databaseType).split(tab.sql)
        if statements.count != 1 { return L(.exportStreamReasonMultiStatement) }
        if case .failure = CursorPaging.plan(query: tab.sql, pageSize: Self.streamingExportPageSize) {
            return L(.exportStreamReasonNotQuery)
        }
        return nil
    }



    // MARK: - 整表 / 整库导出（FR-STD-DB-IO-002）

    /// 「执行一条语句、只取最后一个结果集」的唯一出口。
    ///
    /// 为什么抽出来：`BEGIN` / `DECLARE` / `CLOSE` / `COMMIT` 都没有结果集，而 `runSingleQuery`
    /// 把「没有结果集」当错误。这条循环原来写在流式结果集导出里，整表导出要用同一条 ——
    /// 两处各写一份的话，一处改了另一处没改，两边的「空页 / 空结果集」口径迟早对不上。
    func runTakingLastResultSet(_ sql: String, service: any DatabaseService) async throws -> QueryResult {
        var last: QueryResult?
        for try await event in service.execute(sql, options: .default) {
            if case .resultSet(let result) = event { last = result }
        }
        return last ?? QueryResult()
    }

    /// 整表 / 整库导出的小结（sheet 的数据源）。
    ///
    /// 为什么要有它：验收要点 ④ 要求「完成后报告行数与文件路径」，而对象树上的动作**没有页签**
    /// （`reportTabStatus` 得给 tabID，全局 `statusMessage` 的下读方又是页签的 outputLog）
    /// ⇒ 这条路线的成果原来无处可看。小结单独成一块面板，整库导出（下一批）复用同一个。
    struct TableExportSummary: Identifiable, Equatable {
        enum Phase: Equatable { case running, done, failed }
        let id = UUID()
        var title: String
        var phase: Phase
        var text: String
    }

    @Published var tableExportSummary: TableExportSummary?

    /// 整表 / 整库导出的空表结局：一页都取不到 ⇒ 连列定义都没有，生成不了只有表头的文件。
    ///
    /// 单独一个错误类型（而不是抛一句裸字符串）是为了让整库那条路能把它**按表**记进账：
    /// 一张空表不该让整批停下，也不该被报成「导出成功」。
    struct TableExportEmptyTable: LocalizedError {
        var errorDescription: String? { L(.tableExportEmpty) }
    }








    // MARK: - 结果集内联编辑（FR-DATA-04）

    /// 生成内联编辑将要执行的 DML 计划（**不执行任何东西**）。
    ///
    /// 分工写清楚：语句怎么拼、要不要拒绝，全部由 Core 的 `InlineEdit.plan` 决定
    /// （预览与执行因此是**同一份**语句）；这里只负责三件界面层的事 ——
    /// ① 来源表从哪来（只认 `QueryTab.sourceTable`，没有就**不猜表名**）；
    /// ② 主键 / 可空这些列元信息从**表结构**读（不靠结果集猜）；
    /// ③ 用页签所在连接的方言。
    func inlineEditPlan(
        for tabID: UUID,
        rows: [[String?]],
        changes: [InlineEdit.Change]
    ) async throws -> InlineEdit.Plan {
        guard let tab = tabs.first(where: { $0.id == tabID }), let result = tab.result else {
            throw AppError.queryFailed(L(.stateQueryNoResultSet))
        }
        // 手写 SQL 的结果没有来源表：直说，不去猜一个表名。
        guard let source = tab.sourceTable else {
            throw AppError.invalidConfiguration(L(.inlineEditNoSourceTable))
        }
        guard let configuration = connection(for: tab) else {
            throw AppError.notConnected
        }
        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        guard let query = dialect.tableStructureQuery(table: source.name, schema: source.schema) else {
            throw AppError.notImplemented(L(.inlineEditUnsupportedDialect))
        }

        let database = tab.database?.isEmpty == false
            ? tab.database!
            : queryDatabase(for: configuration)
        let service = try await ensureService(for: configuration, database: database)
        let definitions = MetadataService.columnDefinitions(from: try await runSingleQuery(query, on: service))
        let columns = definitions.map {
            InlineEdit.Column(
                name: $0.name,
                typeName: $0.typeName,
                isPrimaryKey: $0.isPrimaryKey,
                isNullable: $0.isNullable
            )
        }

        // `rows` 由界面传进来的是**当前显示的那些行**（分页 / 排序 / 筛选之后），
        // 它们与 `result.columns` 逐列对齐 —— 所以 `columnNames` 必须取同一份列顺序，
        // 否则按主键定位的 WHERE 会读到别的列（这类错位在预览里几乎看不出来）。
        return InlineEdit.plan(
            table: source.name,
            schema: source.schema,
            columnNames: result.columns.map(\.name),
            columns: columns,
            rows: rows,
            changes: changes,
            dialect: dialect,
            // 拒绝理由会原样显示在预览弹窗里 → 用**当前界面语言**生成（R-45 的同一类问题）。
            // 「当前界面语言」= 宿主语境优先（L-13）：取 `effectiveLanguage` 而不是用户选择，
            // 否则离屏快照里会出现"界面中文、这句英文"的混排。
            language: LocalizationManager.shared.effectiveLanguage
        )
    }

    /// 执行一份**已经预览过**的计划：单个事务，任何一条失败即整批回滚。
    ///
    /// 事务语义由 Core 的 `InlineEdit` 刻画（一批变更一个事务、失败整批回滚），
    /// 这里不发明新的语义 —— 只是把 `beginTransaction` / `commit` / `rollback` 照做。
    @discardableResult
    func applyInlineEdit(_ plan: InlineEdit.Plan, for tabID: UUID) async -> Bool {
        guard plan.isApplicable else {
            errorMessage = L(.inlineEditPlanFailed, plan.refusals.first ?? "")
            return false
        }
        guard let tab = tabs.first(where: { $0.id == tabID }),
              let configuration = connection(for: tab) else {
            errorMessage = L(.inlineEditPlanFailed, AppError.notConnected.localizedDescription)
            return false
        }
        // 手工事务里**不做**内联编辑：这里要自己 `BEGIN`，会把用户的事务一起提交掉。
        if let key = transactionKey(for: tab),
           let session = transactionSessions[key],
           session.phase.isOpen {
            errorMessage = L(.inlineEditManualTransaction)
            return false
        }

        let database = tab.database?.isEmpty == false
            ? tab.database!
            : queryDatabase(for: configuration)
        do {
            let service = try await ensureService(for: configuration, database: database)
            try await service.beginTransaction()
            do {
                for statement in plan.statements {
                    for try await _ in service.execute(statement, options: .default) {}
                }
                try await service.commit()
            } catch {
                try? await service.rollback()
                errorMessage = L(.inlineEditRolledBack, ErrorPresenter.message(for: error))
                return false
            }
            reportTabStatus(L(.inlineEditSucceeded, plan.statements.count), for: tabID)
            return true
        } catch {
            errorMessage = L(.inlineEditPlanFailed, ErrorPresenter.message(for: error))
            return false
        }
    }

    // MARK: - 逐段恢复到指定库（FR-IO-05）

    /// 逐段恢复到**指定的目标库**：结构（pre-data）→ 数据（data）→ 索引与约束（post-data）。
    ///
    /// 为什么由这里循环而不是让界面循环：段的顺序是**依赖顺序**，而"停在哪一段"必须变成
    /// 一条能直接粘的续跑命令 —— 那条命令由 Core 的 `RestoreResume.hint` 生成（已有单测与
    /// 真机脚本钉着），界面只负责把它显示出来，不另拼一份。
    ///
    /// 遇错即停（`exitOnError`）是硬要求：不停下来，就不知道该从哪一段接着做。
    @discardableResult
    func runRestoreSections(_ plan: BackupPlan, password: String?) async -> Int32 {
        guard let archive = plan.filePath, !archive.isEmpty,
              let database = plan.target.database, !database.isEmpty else {
            backupRestoreLog = [L(.backupRestoreTargetDatabaseHint)]
            return 64
        }

        backupRestoreLog = []
        isBackupRunning = true
        defer { isBackupRunning = false }

        for section in RestoreSection.allCases {
            var sectionPlan = plan
            sectionPlan.section = section.rawValue
            sectionPlan.exitOnError = true
            let name = restoreSectionName(section)

            backupRestoreLog.append(L(.backupRestoreSectionStarting, name))
            backupRestoreLog.append(L(.backupRestoreLogCommand, sectionPlan.displayCommand(password: password)))
            do {
                let result = try await BackupExecutor(runner: backupRunner).execute(sectionPlan, password: password) { [weak self] line in
                    Task { @MainActor in self?.backupRestoreLog.append("  " + line) }
                }
                if result.isFailure {
                    backupRestoreLog.append(L(.backupRestoreSectionFailed, name, Int(result.exitCode)))
                    if let summary = result.failureSummary { backupRestoreLog.append(summary) }
                    appendRestoreResumeHint(archive: archive, database: database, failed: section, jobs: plan.jobs, clean: plan.clean)
                    return result.exitCode
                }
            } catch {
                // 沙箱下起 `pg_restore` 会被拒：沿用既有指引口径，不放宽沙箱。
                backupRestoreLog.append(L(.backupSandboxHint))
                backupRestoreLog.append(L(.backupRestoreLogReason, error.localizedDescription))
                appendRestoreResumeHint(archive: archive, database: database, failed: section, jobs: plan.jobs, clean: plan.clean)
                return 68
            }
        }

        backupRestoreLog.append(L(.backupRestoreSectionsDone))
        return 0
    }

    /// 失败后把"接下来做什么"写进日志：停在哪一段 + 可粘贴的续跑命令（Core 生成）。
    ///
    /// 面板在**一次性 / 单段**恢复失败时也调它（`failed` 为 nil 表示"这次没分段，不知道停在哪"）——
    /// 续跑建议只有一处产出，界面各入口共用，免得三条路径各写一种说法。
    func appendRestoreResumeHint(
        archive: String,
        database: String,
        failed: RestoreSection?,
        jobs: Int?,
        clean: Bool
    ) {
        if let failed {
            backupRestoreLog.append(L(.backupRestoreStopped, restoreSectionName(failed)))
        } else {
            backupRestoreLog.append(L(.backupRestoreFailedUnknownSection))
        }
        backupRestoreLog.append(L(.backupRestoreResumeLead))
        backupRestoreLog.append(RestoreResume.hint(
            archivePath: archive,
            database: database,
            failed: failed,
            jobs: jobs,
            clean: clean
        ))
    }





    // MARK: - 元数据（对象树）

    /// 对象树里当前选中的节点。
    ///
    /// 为什么由 AppState 持有、而不是留在 `ObjectTreeView` 的 `@State`：
    /// ⌘K 命令面板是**全局**入口，而「浏览数据 / 查看 DDL / 合成数据」都必须作用在
    /// "用户在树里选中的那个对象"上。面板自己猜一个对象比直说"请先选中"更糟，
    /// 所以选中项必须放在两个入口都能读到的地方。
    @Published var selectedTreeObject: DatabaseObject?

    /// 全库对象搜索面板（FR-META-12 的界面部分）的呈现开关。
    ///
    /// 面板挂在 `MainWindow` 上（那里永远在视图树里），由对象树的工具条按钮与 ⌘K 一起打开。
    @Published var isObjectSearchPresented = false

    // MARK: - 对象树：连接 / 断开 / 建库权限（FR-META-11）

    /// 当前连接是否已建立（对象树根部以此决定菜单里「连接 / 断开」的可用性）。
    var isObjectTreeConnected: Bool {
        guard let configuration = selectedConnection else { return false }
        return services.keys.contains { $0.connectionID == configuration.id }
    }

    /// 连接状态机（概设 §6.1 闭集 · 详设 §4.4）。界面只读该值呈现「加载中 / 错误」两态；
    /// 流转必须走 `applyConnectionState`，非法流转记日志并按现状保持（不静默「修好」）。
    @Published internal(set) var objectTreeConnectionState: ConnectionState = .idle

    /// 上一次**在预览里被用户看过**的结构脚本（详设 `DDL_PREVIEW_REQUIRED` 的唯一依据）。
    @Published internal(set) var previewedDDLScript: String?

    /// 记录预览（由设计面板在用户点「执行/应用」时把**当时展示的脚本**交进来）。
    func recordDDLPreview(_ script: String) { previewedDDLScript = script }

    /// 未保存关闭的待确认页签（`nil` = 没有待确认）。
    @Published var pendingCloseTabID: UUID?
    /// 已确认关闭的页签快照（内存，有界；详设 `T-4.4-08`）。
    @Published internal(set) var closedTabSnapshots = ClosedTabSnapshotStore()






    /// 「库属性…」/「删除数据库…」的目标库：优先上下文栏选择，其次连接配置里的库。
    ///
    /// 服务器节点本身不带数据库，因此入口必须以「当前正在用的库」为目标，
    /// 而不是猜一个名字。
    var adminTargetDatabase: String? {
        guard let configuration = selectedConnection else { return nil }
        let selected = selectedDatabase?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let selected, !selected.isEmpty { return selected }
        let configured = currentDatabaseName(for: configuration)
        return configured.isEmpty ? nil : configured
    }

    // MARK: - 库属性 / 删除数据库（FR-SESS-05）






    // MARK: - 对象权限（FR-SESS-04）




    // MARK: - 智能体接入配置（FR-AI-01）

    // MARK: - 联网检索（`FR-AGT-TOOL-INGEST-004`）

    /// 联网 key 的落盘处（与模型 key / IM 凭据分开槽位，0600 文件）。
    let webSecretStore = FileAgentSecretStore()

    /// 后端选择：`auto`（有 Tavily key 就走它）/ 强制 DDG / 强制 Tavily。
    var agentWebSearchBackend: AgentWebSearchConfig.Backend {
        get {
            let raw = UserDefaults.standard.string(forKey: "agent.webSearch.backend") ?? "auto"
            return AgentWebSearchConfig.Backend(rawValue: raw) ?? .auto
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "agent.webSearch.backend") }
    }

    /// 当前生效的联网配置（key 从 0600 文件读，**不回显**）。
    var agentWebSearchConfig: AgentWebSearchConfig {
        let key = (try? webSecretStore.webSearchKey()) ?? nil
        return AgentWebSearchConfig(backend: agentWebSearchBackend, tavilyAPIKey: key)
    }

    /// 设置页那一行读数：当前到底走谁（`auto` 解析之后的结果，不是用户点的那个选项）。
    var agentWebSearchBackendLine: String { agentWebSearchConfig.displayName }


    /// 凭据后端开关：`false` = 全部走 0600 文件（`FileAgentSecretStore` / `FileSecretStore`），
    /// 启动与对话链上**一次都不碰钥匙串**。切回钥匙串要同时把 `secretStore` 的注入换回去。
    static let credentialsUseKeychain = false





    // MARK: - IM 通道：配置面 / 连接 / 测试（`FR-AGT-LINK-CHAN-003`）

    /// 通道要连起来还缺什么（面板、连接按钮、测试按钮读**同一份**答复）。
    var agentIMReadiness: AgentIMReadiness {
        AgentIMReadiness.evaluate(settings: agentIMSettings,
                                  appID: agentIMAppID,
                                  secretConfigured: hasAgentIMSecret)
    }

    /// 面板那一行状态：配置齐不齐 + 传输层状态合成**一档**（不许出现「未配置」与「已连接」并存）。
    var agentIMStatusKind: AgentIMStatusKind {
        AgentIMStatusKind.of(readiness: agentIMReadiness, connection: agentIMConnectionState)
    }

    var agentIMLanguage: AppLanguage { LocalizationManager.shared.effectiveLanguage }


    // MARK: - 凭据 → token → 网关（★0：地址由程序自己取）



    /// token 那一行（只有尾 4 位；句子的拼法在 Core，界面不自己拼）。
    var agentIMTokenLine: String {
        guard let preview = agentIMTokenPreview else { return "" }
        return AgentIMQQProvisionText.tokenLine(redacted: preview, language: agentIMLanguage)
    }



    /// 建连：配置齐才动手；缺什么 / 取不到 token 都**当场说出来**，不静默失败。
    /// 启动时**自动接上** IM 通道（`FR-AGT-LINK-CHAN-003`）。
    ///
    /// 主人 2026-10-30：「QQ 通道虽然配置了，但还是不能对话」——根因之一：连接只在
    /// 「智能体设置 → IM 通道 → 连接」那一下发生，**重启就断**，而人不会每次开 App 都去点一遍。
    /// 口径：凭据齐（`readiness.isReady`）且「接收任务」开着 ⇒ 启动即连；关着就老实不连。
    // MARK: - 本机自测入口（`DOYAH_IM_FILE_INBOX=<路径>`）

    /// 本机自测通道：把一个 JSONL 文件当成 IM 入站（**只在这一条环境变量给了路径时开**）。
    ///
    /// 走的是**同一条** `acceptAgentIMInbound` —— 与 QQ 的差别只有「不联网」，
    /// 所以跳数 / 拒因 / 心跳 / 拍板都能在终端里复现，不必请人去手机上点一轮。
    var imFileInbox: AgentIMFileInbox?
    var imFileInboxTimer: Timer?

    var isAgentIMLocalTestMode: Bool {
        ProcessInfo.processInfo.environment["DOYAH_IM_FILE_INBOX"] != nil
    }

    var imLocalResultFileURL: URL {
        AgentIMResultQueue.defaultDirectory.appendingPathComponent("local-results.jsonl")
    }













    /// **Agent 那条 shell**：每个工作区根一条，建一次复用（`cd` / 变量才能延续）。
    ///
    /// 第一次要到它时建会话并通知宿主开一个终端页签 —— 于是「命令在 Terminal 里跑」
    /// 不是一句说法，而是人能在面板上看见的那条会话。
    var agentShellSessions: [String: AgentShellSession] = [:]
    var onAgentShellReady: ((AgentShellSession) -> Void)?



    // MARK: - IM 那一轮的过程播报与逾期补发（2026-11-04 真机）

    /// 最近一条入站消息（逾期补发与失败留痕都要它：那时帧早就不在手上了）。
    var agentIMLastInbound: AgentIMInboundMessage?

    /// 最后一条说过话的 IM 聊天（落盘）：桌面发起的一轮停在审批上时，就推到这里。
    /// 没有它，`agentIMLastInbound == nil` ⇒ 审批那条推送无处可去（2026-11-13 真机卡 20 分钟）。
    var agentIMLastChatStore: AgentIMLastChatStore {
        AgentIMLastChatStore(directory: AgentIMResultQueue.defaultDirectory)
    }







    /// 用户在高级项里填了自建中继地址（⇒ 回话走 WebSocket 帧，不走官方 REST）。
    var agentIMUsesRelay: Bool {
        !agentIMSettings.relayURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }




    /// 状态页四读数（连接 / 上次成功收发 / 待发条数 / 最近失败）—— **现读**队列与账本，
    /// 不另存一份计数（两份账迟早对不上）。
    var agentIMStatusReadings: [AgentIMStatusReading] {
        agentIMStatusBoard.readings(connection: agentIMConnectionState,
                                    readiness: agentIMReadiness,
                                    pending: agentIMResultQueue.pending().count,
                                    language: agentIMLanguage)
    }






    // MARK: - 模型档（多端点 · `FR-AGT-LINK-CHAN-001` 判据 ⑥ · 2026-11-08 beta1.1）


    /// 档清单（界面直接用；顺序即插入序）。
    var agentProfiles: [AgentProfile] { agentConfiguration.profiles }

    /// 当前档本体（端点 / 模型名 / 超时 / 密钥条目都在这一格里）。
    var activeAgentProfile: AgentProfile? { agentConfiguration.activeProfile }

    /// 当前档 id（`nil` 只在不该发生时才出现 —— `activeProfile` 有自愈）。
    var activeAgentProfileID: String? { agentConfiguration.activeProfile?.id }




    /// 档操作的结论（界面据此说一句人话；`applied` 之外都要说明为什么没成）。
    enum AgentProfileActionResult: Equatable {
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


    func persistProfileMutation(_ configuration: AgentConfiguration) async -> AgentProfileActionResult {
        do {
            try await agentConfigurationStore.save(configuration)
        } catch {
            errorMessage = L(.agentSaveFailed, ErrorPresenter.message(for: error))
            return .failed
        }
        agentConfiguration = configuration
        refreshActiveAgentKey()
        return .applied
    }





    // MARK: - 审批与审计（FR-AI-09 / NFR-AI-03）

    /// 当前生效的护栏 / 审批策略：只读模式与白名单来自配置（FR-AI-09）。
    var agentGuardPolicy: AgentGuardPolicy { agentConfiguration.effectiveGuardPolicy }

    // MARK: - 对话页签的接线（`FR-AI-25`）

    /// 端点状态：**没配就是没配**（连不连得上要等真发一次才知道 —— 失败那一档由失败回执如实转成 `unreachable`）。
    var agentChatEndpointState: AgentChatEndpointState {
        let endpoint = agentConfiguration.endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = agentConfiguration.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !endpoint.isEmpty, URL(string: endpoint) != nil, !model.isEmpty else { return .notConfigured }
        return .ready(model: model, endpoint: endpoint)
    }

    /// 信息面三格的**真值源**（`FR-AI-25`）：当前档的模型名 + 窗口 / 价目。
    ///
    /// 只读当前档 —— 切档（`FR-AI-32`）后三格跟着换，不需要第二份真相。
    var agentMeterInput: AgentMeterInput {
        let profile = agentConfiguration.activeProfile
        return AgentMeterInput(model: profile?.model ?? "", pricing: profile?.pricing)
    }

    /// 工作区**现场读数**的供给口（`FR-AI-22` ②）：当前文件 / 选中范围 / 终端尾部。
    ///
    /// 为什么是闭包而不是属性：这三样分别长在三个**视图级模型**上（工作区页签 / 编辑器视图 /
    /// 终端面板），`AppState` 刻意不持有它们（那会把整个窗口拉进它的观测面，见 `editorBuffer`
    /// 那条纪律）。界面在启动时把这个口接上；没接（单测 / 老路径）⇒ 这一段**如实不带**。
    var agentWorkspaceFactsProvider: (@MainActor () -> AgentWorkspaceFacts)?

    /// **MCP 桥**（`FR-AI-21`）：用户自配 server 的连接与工具登记。
    ///
    /// 一次会话内复用（不每条消息重起进程）；改过配置调 `resetAgentMCP()` 重来。
    /// 关掉的 server 在 `discover` 里连计划都不生成 —— 这里没有「悄悄起一下」的路径。
    var agentMCPBridge: MCPClientBridge?
    var agentMCPRegistry: AgentToolRegistry?
    /// 每条 server 的连接状态（含**连不上 / 坏配置 / 关掉**三种）—— 界面读它，不静默消失。
    @Published internal(set) var agentMCPReports: [MCPClientServerReport] = []
    /// 配置文件本身读不出来时的原因（与「一条都没配」分开记）。
    @Published internal(set) var agentMCPLoadError: String?

    /// 用户自配 MCP server 的**当前配置**（界面读它、改它、存它）。
    ///
    /// 与 `agentMCPReports` 分开：前者是「文件里写着什么」，后者是「这一轮连成了什么样」。
    /// 面板要同时显示两件事 —— 光有读数改不了，光有配置看不出连不上。
    @Published internal(set) var agentMCPConfiguration = MCPClientConfiguration()
    /// 这份配置是否已经从盘上读过（读过就不再重读，免得面板每开一次都盖掉刚存的草稿）。
    @Published internal(set) var agentMCPConfigurationLoaded = false






    // MARK: - 对话记忆（`FR-AGT-KNOW-MEM-003`）

    /// 当前工作区 + 当前连接的记忆工作面；**没有工作区就没有面**（不编一个空壳出来）。
    var agentMemoryDesk: AgentMemoryDesk? {
        let rootPath = WorkspaceStore.shared.rootPath ?? ""
        if rootPath.isEmpty { return nil }
        return AgentMemoryDesk(workspace: rootPath, connection: selectedConnection?.name)
    }








    // MARK: - 审批决议（`FR-AI-23`）

    /// 正在等「人点头」的循环（按指纹排队）。同一张单可能被两条路同时问（循环 + 界面），
    /// 所以是**数组**：每个等待者都要被唤醒，不能只叫醒一个、剩下的干等到超时。
    var agentApprovalWaiters: [String: [CheckedContinuation<Bool, Never>]] = [:]

    /// **已先行到达的批准**（指纹 → 用户选的那一档）。
    ///
    /// 为什么需要：卡片是「先推到界面、再开始等」的（不先推，人根本看不见要批什么）。这张卡的
    /// 自动批准 / 人手快点点下去，可能就发生在循环挂上等待之前的几毫秒里 —— 那一刻没有等待者，
    /// 批准会当场丢掉，循环随后挂上去等 600 秒，最后按拒绝处理（2026-10-31 实测就是这个时序）。
    /// 所以「先到的批准」先记在这儿，循环来等的时候**立刻兑现**。
    ///
    /// 记的是**档位**不只是布尔：先到的那一次也得按人选的档记账（§3.36），否则「本会话内允许」
    /// 在快点的时序下会悄悄退化成「仅这一次」。
    var agentPendingGrants: [String: AgentApprovalTier] = [:]

    /// 本次决议选的档位（指纹 → 档）：`resolveAgentApproval` 写下，等待中的循环取走即删。
    var agentDecisionTiers: [String: AgentApprovalTier] = [:]

    /// 审批授权的**唯一一本账**（§3.36）：会话级只在内存、全局级落在
    /// `Application Support/<identity>/agent-approval-grants.json`。
    ///
    /// 它与旧的 `agentSessionGrants`（按**指纹**记）是同一件事的两个粒度：旧账的键里带着
    /// 参数原文，于是「同一类操作」永远匹配不上（人抱怨的就是这个）；新账的键是
    /// **工具 + 作用域**，且危险面不认账（`AgentApprovalGrantStore.isGranted`）。
    var agentApprovalGrantStore = AgentApprovalGrantStore()








    /// 当前对话的会话 id（会话级授权的归属）。每轮开跑由 `makeAgentChatLoop` 刷新 ——
    /// 审批单（审计面板那条路）不在循环里，它要记「本会话内」时只能从这里取。
    internal(set) var agentApprovalCurrentSessionID = ""

    /// 等人的上限（秒）。到点按拒绝处理并留痕。
    static let agentApprovalTimeout: TimeInterval = 600




    /// 已应用写入的账（`FR-AI-25` ⑤ 一步撤销用）。
    ///
    /// 放在 `AppState` 而不是视图模型里：撤销要在**工作区根**下解析路径、要动**页签缓冲区**，
    /// 这两样都只有这里同时握着。账本身（记录 / 取原文 / 一步撤销取哪一条）是 Core 的纯值
    /// `AgentEditJournal` —— 判据在那边咬，这里只做接线。
    var agentEditJournal = AgentEditJournal()

    /// 整批撤回（`FR-STD-WS-EDIT-015`）在界面上的三样读数。
    ///
    /// 账还是上面那一本（**不为整批撤回另存一份前像**）：这里只多加两样 ——
    /// 上一批的**回执**（留痕）与「撤销这次撤回」要用的**反向批次**（可再撤回）。
    @Published internal(set) var agentBatchRevert = AgentBatchRevertState()

    /// 「撤销这次撤回」的反向批次。只留一层：再撤一次就用掉了（撤 → 再撤不是无限栈）。
    var agentBatchRedo: AgentWriteBatchStore?

    /// 这一批还能撤几个文件（按路径去重：同一文件被改两次只算一个）。
    var agentBatchRevertPending: Int { Set(agentEditJournal.undoable.map(\.path)).count }

    /// 许愿式编程（`FR-STD-WS-AI-002`）的**交付面**：这一批改了哪些文件 + 逐行差异 + 跑没跑通。
    ///
    /// 清单不另存一份：账还是 `agentEditJournal` 那一本，这里只是把它投影成
    /// `WishProposal`（`WishDelivery`，与暂存面同一份类型 —— 差异切分与审批单同源）。
    /// 「这一批」的口径与整批撤回**同一个边界**：自上次整批撤回以来还能撤的那些改动。
    /// `nil` = 这一批还没有任何改动（界面据此不占位置）。
    @Published internal(set) var wishDelivery: WishProposal?

    /// 这一批的验证读数（最后一条**真跑起来**的命令的退出码 + 输出尾）。
    ///
    /// 为什么要记：验收要点 ③ 是「未通过验证的产出必须标明没跑通」。没有这份读数时
    /// 交付面必须写「未验证」，**不许默认成功** —— 所以 `nil` 与「rc=0」是两件事，
    /// 压成一个布尔就会对用户说错话。
    var wishDeliveryValidation: WishValidation?



    /// 文件在不在（撤销账用：应用前不存在 ⇒ 撤销 = 删）。
    func fileExists(at path: String, root: URL) -> Bool {
        guard case .inside(let url) = AgentWorkspaceSandbox.resolve(path, in: root) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    // MARK: - 整批撤回（`FR-STD-WS-EDIT-015`）

    /// 整批撤回里唯一的「我们自己的」失败（写盘错误照原样抛上去，由调用方统一记成 `failed`）。
    enum AgentBatchRevertError: Error {
        /// 账上的路径解析出了工作区（撤回**绝不**越界写盘）。
        case outsideWorkspace(String)
    }




    /// 交付面跟着「账 + 验证读数」走（`FR-STD-WS-AI-002` ①③）。
    ///
    /// · 账空、也没有验证读数 ⇒ `nil`：这一批什么都没发生，界面上不留空壳清单；
    /// · 账空但跑过命令 ⇒ 照样出清单，判定落 `.noChanges`（**没改就是没改**，不编工作量）；
    /// · 清单本身由 `WishDelivery` 从账反推 —— 这里不另存前像、也不自己数行数。
    func syncWishDelivery() {
        let edits = agentEditJournal.undoable
        guard !edits.isEmpty || wishDeliveryValidation != nil else {
            wishDelivery = nil
            return
        }
        wishDelivery = WishDelivery.proposal(runID: "delivery-batch",
                                             root: WorkspaceStore.shared.rootPath ?? "",
                                             edits: edits,
                                             validation: wishDeliveryValidation)
    }







    /// 导出审计记录（JSON / CSV）。
    ///
    /// **导出内容完全由 Core 生成**（`AgentAuditLog.export(_:)` → 已过
    /// `AgentAudit.redacted`），界面只负责选路径与写文件 —— 不在这里另拼一份导出，
    /// 否则「导出前脱敏」就成了看遵守不遵守的君子协定。
    @discardableResult
    // MARK: - 统一外发日志（NFR-SEC-08）

    /// 读取外发日志（新的在前）。
    func refreshEgressLog() async {
        do {
            egressEntries = try await egressLog.entries()
            egressError = nil
        } catch {
            egressError = ErrorPresenter.message(for: error)
        }
    }

    /// 清空外发日志（二次确认在界面上做）。
    func clearEgressLog() async {
        do {
            try await egressLog.clear()
            egressEntries = []
            egressMessage = L(.egressCleared)
            egressError = nil
        } catch {
            egressError = ErrorPresenter.message(for: error)
        }
    }





    /// 高危任务的**逐条**影响面（`FR-STD-DB-TASK-002` 判据①「预估影响范围」）。
    ///
    /// 为什么逐条各问一次而不是整批一个数：`TRUNCATE` + `INSERT ... SELECT` 这种批量，
    /// 合计会把「其中一条扫全表」摊平；人能拿来做决定的正是**哪一条**要大动。
    /// 每一条都走同一条 `EXPLAIN (FORMAT JSON)`（不带 `ANALYZE`，不发语句本身），
    /// 估不出来就按原因码如实标 —— 不填 0。
    func estimateHighRiskPlan(_ plan: HighRiskTaskApproval.Plan) async -> HighRiskTaskApproval.Plan {
        var filled = plan
        for statement in plan.statements {
            switch await estimateAgentPlanRows(for: statement.sql) {
            case .rows(let count):
                filled.setImpact(.rows(count), forIndex: statement.index)
            case .unavailable(let code):
                filled.setImpact(.unavailable(code), forIndex: statement.index)
            }
        }
        return filled
    }

    /// 给审批单摆出「逐条」形状的计划（没指定库时也照建：目标库那一格如实写「未指定」）。
    func highRiskPlan(for record: AgentActionRecord) -> HighRiskTaskApproval.Plan? {
        try? HighRiskTaskApproval.plan(
            sql: record.sql,
            targetDatabase: record.database,
            databaseType: selectedConnection?.dbType ?? .postgresql
        )
    }






    /// 审计记录的上下文：连接名 / 库 / 模型（**不含口令，也不含完整连接串**）。
    var agentActionContext: AgentActionRecord.Context {
        AgentActionRecord.Context(
            connectionName: selectedConnection?.name,
            database: selectedConnection.map { queryDatabase(for: $0) },
            model: agentConfiguration.normalizedModel
        )
    }

    // MARK: - 浏览器页签：宿主侧的三件事（队列 `L-149` 剩余①）
    //
    // 页签集 / 选中 / 引擎缓存 / 导航动作**都不在本类**了 —— 它们随状态一起搬进
    // `App/WorkspaceBrowserModel.swift`（新建 / 选中 / 关闭页签、取引擎、状态写回、
    // 地址栏导航、在浏览器里打开、会话恢复与落盘）。
    //
    // 这里刻意**不写出那几个入口的名字**：门禁 `check-browser-tab-ownership.py` 对它们做的是
    // **文本级**台账对账，写在本文件里会当场报红（这条纪律本身就是在钉「数据库侧 / 全局状态
    // 不许再出现浏览器」）。要看名字，去 `WorkspaceBrowserModel`。
    //
    // **为什么搬**：浏览器只是工作区的一类页签，它的加载状态不该惊动整个窗口（本类被整个窗口
    // 观测）。同族的病在数据库侧已用 `QueryEditorBuffer` 治过一次。
    //
    // 留下的三件都是**与全局有关**的：目录书签、外发日志面板、启动链上的失败告知 ——
    // 形状由 `WorkspaceBrowserHost` 协议定（实现即下面这三个方法 + `authorizedDownloadDirectory()`）。

    /// 下载用的授权目录（FR-EDIT-34，与 FR-AI-08 同一套 `SecureDirectoryAccess`）。
    ///
    /// 取**最近一次授权过**的目录。返回 `nil` 时引擎会拒绝这次下载并说明原因 ——
    /// 这是有意的：沙箱里往未授权的地方写不进去，而"悄悄落到 App 容器里"更糟
    /// （用户看到下载完成，却在任何地方都找不到文件）。
    func authorizedDownloadDirectory() -> URL? {
        guard let bookmark = storedDirectoryBookmarks.last else { return nil }
        guard let grant = try? MacDirectoryAccess.open(bookmark) else { return nil }
        // 访问权要保持到下载结束（WebKit 是异步写的），所以在这里攒着，完成 / 失败时统一释放。
        browserDownloadGrants.append(grant)
        return grant.url
    }

    /// 浏览器模型要落盘的目录（`WorkspaceBrowserHost` 的那一条）。
    ///
    /// 引擎的下载回调走这里 —— 目录的权威数据（用户授权过的书签）在本类，模型不自己抄一份。
    func browserDownloadDirectory() -> URL? {
        authorizedDownloadDirectory()
    }

    /// 统一外发日志（NFR-SEC-08）：**下载也是出网**，成功 / 失败 / 被拒都留一条账。
    ///
    /// 形状（目标 / 明细 / 页签身份）由 `WorkspaceBrowserModel.handleBrowserDownload` 出；
    /// 这里只写盘 + 刷面板。**终态（完成 / 失败）** 顺带归还目录访问权 —— 写盘是异步的，
    /// 持有期必须覆盖它（原先这两处 `releaseDownloadGrants()` 长在 `handleBrowserDownload`
    /// 的 `.finished` / `.failed` 分支里，随实现一起搬到这里，顺序与语义未变）。
    func recordBrowserDownloadEgress(
        outcome: EgressOutcome,
        target: String,
        detail: String,
        tabID: UUID,
        tabTitle: String?
    ) {
        if outcome == .allowed || outcome == .failed {
            releaseDownloadGrants()
        }
        Task {
            await egressLog.record(
                kind: .browser,
                target: target,
                origin: "浏览器 · 下载",
                outcome: outcome,
                detail: detail,
                tabID: tabID,
                tabTitle: tabTitle
            )
            await refreshEgressLog()
        }
    }

    /// 启动链上的失败（页签库损坏之类）如实说出来，但不打断启动。
    func reportBrowserStatusMessage(_ message: String) {
        statusMessage = message
    }

    /// 释放下载期间保持的目录访问权（幂等）。
    func releaseDownloadGrants() {
        for grant in browserDownloadGrants { grant.stopAccessing() }
        browserDownloadGrants.removeAll()
    }


    // MARK: - 斜杠命令的宿主侧两口（`FR-AGT-UX-CONV-014` / `-015`）




    /// 已获批准的数据任务执行收尾：导出产物 → 记一条执行历史。
    func finishApprovedDataTaskRun(_ pending: PendingDataTaskRun, rowsWritten: Int?) async {
        var artifactName: String?
        var artifactFailure: String?
        if pending.task.output != nil {
            do {
                artifactName = try await exportDataTaskArtifact(pending.task)
            } catch {
                artifactFailure = ErrorPresenter.message(for: error)
            }
        }

        let message = artifactName.map { L(.dataTaskRunSucceeded, rowsWritten ?? 0, $0) }
            ?? L(.dataTaskRunSucceededNoArtifact, rowsWritten ?? 0)

        await recordDataTaskRun(
            task: pending.task,
            plannedAt: pending.plannedAt,
            startedAt: pending.startedAt,
            status: .succeeded,
            rowsWritten: rowsWritten,
            message: message
        )

        if let artifactFailure {
            dataTaskError = L(.dataTaskRunArtifactFailed, artifactFailure)
            dataTaskMessage = message
        } else {
            dataTaskError = nil
            dataTaskMessage = message
        }
    }






    /// **跨调用、跨重启**的智能体用量账本（`NFR-ALL-GATE-AI-004`）。
    ///
    /// 为什么必须跨调用累计：配额判定的输入就是它 —— 每次都传 `.empty` 的话，
    /// 「调用次数上限 / 累计 token 上限」**永远触发不了**（v3.88 修掉的那条真缺口）。
    ///
    /// 为什么还要**落盘**：判据 ③ 写的是「跨调用累计，**重启后计数不重置**」。
    /// 此前这里只活在内存里（注释写着「单次会话，退出即清零」）—— 那句话与判据 ③ 相反：
    /// 关一次应用就把两个上限清零，配额只对「连续不关机地长跑」有效。
    /// 落盘位置与日配额账本同一个目录（`agent-quota-ledger.json`）。
    @Published internal(set) var agentQuotaLedger: AgentQuotaLedger = .empty
    /// 账本文件存在但读不出来（按 0 计，面板照实说一句，不把「坏了」说成「没用过」）。
    @Published internal(set) var agentQuotaLedgerDegraded = false
    var agentQuotaLedgerLoaded = false

    /// 账本在盘上的那一份（与其余本机数据同一目录，不另开文件体系）。
    var agentQuotaLedgerStore: AgentQuotaLedgerStore {
        AgentQuotaLedgerStore(directory: AgentSessionStore.defaultDirectory)
    }







    // MARK: - 运行策略（`FR-AGT-OPS-OBS-002`：可配置 + 立即生效 + 有据可查）

    /// 运行策略在盘上的那一份（与其余本机数据同一目录，不另开文件体系）。
    var agentRuntimeConfigFile: AgentRuntimeConfigFile {
        AgentRuntimeConfigFile(directory: AgentSessionStore.defaultDirectory)
    }

    /// 当日 token 账（日配额的生效面）。
    var agentDailyUsageLedger: AgentDailyUsageLedger {
        AgentDailyUsageLedger(directory: AgentSessionStore.defaultDirectory)
    }

    /// 进程内持有的那一份运行策略（改一项立刻写回，**下一轮**就按新的来 —— 不必重启）。
    @Published internal(set) var agentRuntimeConfig = AgentConfigStore()
    /// 盘上那份的载入结论（`fresh` / `loaded` / `degraded`）—— 面板照实说一句。
    @Published internal(set) var agentRuntimeConfigState: AgentRuntimeConfigFile.LoadState = .fresh
    var agentRuntimeConfigLoaded = false
    /// 白名单里写了但注册表里没有的工具名（面板照实点名 —— 用户写错一个字要看得见）。
    @Published internal(set) var agentToolWhitelistUnknown: [String] = []
    /// 插件目录里没装上的清单（`FR-AGT-LINK-EXT-003`：逐条点名「哪个文件 + 为什么」，
    /// 不是静默跳过 —— 用户把插件丢进目录后没生效，得能看见原因）。
    @Published internal(set) var agentExtensionProblems: [AgentExtensionCatalogProblem] = []

    /// 插件目录（`FR-AGT-LINK-EXT-003` 的装卸入口）：用户把插件文件夹丢进这里，
    /// 面板点「重新扫描」即可 —— **目录扫出来的就是已装清单**（面板只是这件事的另一个入口，
    /// 不是唯一的真值源，所以面板没打开时循环照样按目录装）。
    var agentExtensionDirectory: URL {
        AgentSessionStore.defaultDirectory
            .appendingPathComponent(AgentExtensionCatalog.folderName, isDirectory: true)
    }

    /// 已装插件的台账。面板与循环**读同一份**：面板显示「已装」而循环用的是另一份，是最难查的一类假绿。
    @Published internal(set) var agentExtensionDesk = AgentExtensionDesk()

    /// 面板上「最近一次卸载」的收据：残留读数照它说，不许凭空说一句「已卸载」。
    @Published internal(set) var agentExtensionLastUninstall: AgentExtensionUninstallReceipt?




    /// 保存结果：没改动 / 存进去了（附每条的「改前 → 改后」）/ 被拒（附原因）。
    enum AgentRuntimeConfigSaveResult: Equatable {
        case noChange
        case saved([String])
        case rejected(String)
    }





    // MARK: - 显示开关（`FR-AGT-UX-CONV-012`：九项、改一项立刻生效并落盘）

    /// **显示开关文件所在目录的探针覆盖**（`nil` = 生产：会话目录）。
    ///
    /// 为什么留这个口：`load()` 里的「旧默认 `2+2` → `off`」迁移（详设 §3.33）必须走
    /// **真启动路径**才判得了「旧库里是 `2+2` ⇒ 结论不折」；而真路径读的是
    /// `AgentSessionStore.defaultDirectory` 下那份**真用户的**配置 —— 探针既不能动它
    /// （会改主人的设置），也不能指望它有个可预期的值（每台机器不一样）。
    /// 覆盖成临时目录之后，探针量到的是「真 load + 真视图」，不是照着画一遍。
    var agentDisplayPreferencesDirectoryOverride: URL?

    /// 九个开关在盘上的那一份（与其余本机数据同一目录；探针可覆盖目录）。
    var agentDisplayPreferencesFile: AgentDisplayPreferencesFile {
        AgentDisplayPreferencesFile(directory: agentDisplayPreferencesDirectoryOverride
                                    ?? AgentSessionStore.defaultDirectory)
    }

    /// 进程内那一份。**视图直接读它**：改一项立刻换值 ⇒ 这一屏下一次重绘就是新形态
    /// （契约①「立即生效」；不需要重启、也不需要重建会话）。
    @Published internal(set) var agentDisplayPreferences = AgentDisplayPreferences()
    /// 盘上那份的载入结论（面板照实说一句「哪一项读不出来、已按默认值」）。
    @Published internal(set) var agentDisplayPreferencesState: AgentDisplayPreferencesFile.LoadState = .fresh
    var agentDisplayPreferencesLoaded = false


    enum AgentDisplaySaveResult: Equatable {
        case saved
        /// 被拒（一句人话：哪个键、给了什么、允许什么）。
        case rejected(String)
    }



    /// 表清单外发上限（防止把上千张表发出去）。
    static let agentTableListLimit = 60
    /// 列信息外发总量上限（按列累计，超出后的表只发表名）。
    static let agentColumnBudget = 400

    // MARK: - 编辑区 AI 辅助（`FR-STD-WS-AI-001`）

    /// 打开编辑区 AI 辅助面板：上下文（文件 / 语言 / 选区）从**真编辑器**现取，
    /// 闸门（端点 / 模型 / 边界 / 本机能力）由 Core 的 `EditAssist.gate` 判在发请求之前。
    ///
    /// 这里只做三件界面侧的事：取上下文、把「发请求」与「应用改动」两根线交给 AppState
    /// （密钥 / 外发留痕 / 撤销栈都在这两侧），其余判断一概不重复实现。
    @MainActor
    func presentEditAssist(_ action: EditAssist.Action,
                           model: EditAssistModel,
                           tabs: WorkspaceTabsModel) {
        guard let tab = tabs.selectedTab, let path = tab.path, !tab.isHome, !tab.isAgentChat else {
            model.open(
                action: action,
                context: EditAssist.Context(fileName: "", language: .plainText, fileText: "",
                                            selection: NSRange(location: 0, length: 0)),
                endpoint: agentConfiguration.endpoint,
                model: agentConfiguration.model
            )
            return
        }
        let selection = EditorCommandCenter.shared.liveSelection(for: tab.id)
            ?? NSRange(location: 0, length: 0)
        let context = EditAssist.Context(
            fileName: WorkspaceTabSet.title(for: path),
            language: tab.language,
            fileText: tab.content,
            selection: selection
        )
        model.runner = { [weak self] request in
            guard let self else { throw LLMError.disabled }
            return try await self.editAssistComplete(request)
        }
        model.apply = { [weak tabs] proposal in
            tabs?.deliverAssist(proposal, for: tab.id)
        }
        model.open(action: action, context: context,
                   endpoint: agentConfiguration.endpoint, model: agentConfiguration.model)
    }

    // MARK: - 调试器（`FR-STD-WS-TOOL-003`）


    /// 「在当前行切换断点」：行号由 `Core/CodeLines` 从光标偏移算（与行号列同一份实现）。
    @MainActor
    func toggleBreakpointAtCaret(tabs: WorkspaceTabsModel) {
        guard let tab = tabs.selectedTab, let path = tab.path, !tab.isHome else {
            isDebugPanelPresented = true
            return
        }
        let offset = EditorCommandCenter.shared.liveSelection(for: tab.id)?.location ?? 0
        let line = CodeLines.lineNumber(at: offset, in: tab.content)
        debugSession.toggleBreakpoint(line: line, in: path)
    }

    /// 真发这一次「编辑区 AI 辅助」请求。
    ///
    /// 与既有的智能体通道同一套：密钥显式带上（漏了必 401，2026-10-16 实机踩过）、
    /// 外发进 `Egress` 日志、失败也留痕（NFR-AI-03）。
    func editAssistComplete(_ request: EditAssist.Request) async throws -> LLMResponse {
        let raw = agentConfiguration.endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: raw), url.scheme != nil else {
            throw LLMError.forbidden(L(.editAssistRefusedEndpoint))
        }
        let started = Date()
        // **配额闸**（`NFR-ALL-GATE-AI-004` ①②）：编辑区辅助也是**真的发一次模型调用**，
        // 不算账就等于这条路上配额不存在 —— 判定放在组装请求之前，超限时一次请求都不发。
        let ledgerBeforeCall = agentQuotaLedgerForNextCall()
        let quotaDecision = agentConfiguration.quota.decision(
            ledger: ledgerBeforeCall,
            requestedOutputTokens: agentConfiguration.quota.maxOutputTokensPerRequest
        )
        guard quotaDecision.isAllowed else {
            throw LLMError.quotaExceeded(quotaDecision.message)
        }
        let llmRequest = LLMRequest(
            endpoint: url,
            model: agentConfiguration.model,
            apiKey: agentAPIKey,
            timeoutSeconds: agentConfiguration.timeoutSeconds,
            systemPrompt: request.systemPrompt,
            userPrompt: request.userPrompt
        )
        let client = RetryingLLMClient(
            base: OpenAICompatibleClient(
                transport: EgressRecordingTransport(
                    origin: "编辑区 AI 辅助",
                    wrapped: URLSessionTransport()
                )
            )
        )
        do {
            let response = try await client.complete(llmRequest)
            // 记账（判据 ①③）：这条路上的调用同样进账本 —— 次数 +1、token 按端点报的量累加。
            recordAgentQuota(agentConfiguration.quota.record(ledger: ledgerBeforeCall,
                                                             usedTokens: response.usage.billableTokens))
            await recordAgentModelCall(summary: request.action.rawValue, outcome: .generated, since: started)
            return response
        } catch {
            await recordAgentModelCall(summary: request.action.rawValue, outcome: .failed,
                                       since: started, detail: ErrorPresenter.message(for: error))
            throw error
        }
    }



    // MARK: - 连接测试（人类主人 2026-10-16 要求：配置界面要有一个「测试」按钮）




    /// 走完整条「规格说明 → 数据任务定义」通道（FR-AI-05）；产物是**定义草案**，
    /// 既不保存也不执行 —— 保存要过试运行 + 校验，执行要走审批（FR-AI-09）。
    func generateDataTaskSpec(
        specs: String,
        schema: AgentSQLGenerator.SchemaSummary,
        hints: String?
    ) async throws -> DataTaskSpecGenerator.Result {
        let started = Date()
        do {
            let result = try await DataTaskSpecGenerator.generate(
                request: DataTaskSpecGenerator.Request(specs: specs, schema: schema, hints: hints),
                configuration: agentConfiguration,
                apiKey: agentAPIKey,
                // 只读模式 / 白名单来自配置（FR-AI-09），与其它智能体路径同一份策略。
                policy: agentGuardPolicy,
                // 传**累计账本**（含跨重启读回的那一份）：这条路的调用同样要压着配额。
                ledger: agentQuotaLedgerForNextCall(),
                client: OpenAICompatibleClient(
                    transport: EgressRecordingTransport(
                        origin: "智能体 · 数据任务规格",
                        wrapped: URLSessionTransport()
                    )
                )
            )
            await recordAgentModelCall(summary: specs, outcome: .generated, since: started)
            // 记账：下一次调用的配额判定要用它（NFR-ALL-GATE-AI-004）—— 内存与盘上一起更新。
            recordAgentQuota(result.quotaLedger)
            return result
        } catch {
            await recordAgentModelCall(
                summary: specs,
                outcome: .failed,
                since: started,
                detail: ErrorPresenter.message(for: error)
            )
            throw error
        }
    }


    /// 按条件浏览（FR-DATA-02）：条件发给数据库执行，结果进新页签并立刻执行。
    func browseRows(_ object: DatabaseObject, filter: RowBrowsingQuery.Filter) {
        guard let configuration = selectedConnection else {
            errorMessage = L(.stateSelectConnectionFirst)
            return
        }
        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        switch RowBrowsingQuery.browse(table: object.name, schema: object.schema, filter: filter, dialect: dialect) {
        case .success(let sql):
            openSQLInNewTab(sql, status: L(.browseSheetBrowsing), execute: true, source: DatabaseObjectRef(schema: object.schema, name: object.name))
        case .failure(let error):
            errorMessage = L(.browseSheetRefused, error.identifier)
        }
    }

    /// 统计行数（FR-DATA-02）：`count(*)` 带上同一份 WHERE，结果进新页签并立刻执行。
    func countRows(_ object: DatabaseObject, filter: RowBrowsingQuery.Filter) {
        guard let configuration = selectedConnection else {
            errorMessage = L(.stateSelectConnectionFirst)
            return
        }
        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        switch RowBrowsingQuery.count(table: object.name, schema: object.schema, filter: filter, dialect: dialect) {
        case .success(let sql):
            openSQLInNewTab(sql, status: L(.browseSheetCounting), execute: true)
        case .failure(let error):
            errorMessage = L(.browseSheetRefused, error.identifier)
        }
    }

    /// 例行候选面板（FR-AI-14 的界面入口）。
    @Published var isRoutineCandidatesPresented = false

    /// 最近一次评估结果（`nil` = 还没算过）。
    @Published internal(set) var routineReport: RoutineCandidate.Report?

    /// 重算例行候选。
    ///
    /// 与索引重建同一套目录解析（`openQueriesDirectory`），决定文件与 `memory` 子命令共用 ——
    /// 界面里否决掉的东西，CLI 再查也不会冒出来（同一份 `memory-decisions.json`）。
    func refreshRoutineCandidates() async {
        guard let opened = try? await openQueriesDirectory() else {
            routineReport = nil
            return
        }
        defer { opened.grant?.stopAccessing() }
        let directory = opened.url
        let loaded = MemoryDecisionsStore.load(from: directory)
        let index = await Task.detached(priority: .utility) {
            QueryMemory.buildIndex(directory: directory)
        }.value
        // 顺带把索引缓存放进 `queryMemoryIndex`：面板的「记忆」页签读的是它 ——
        // 否则同一份归档要在同一个面板里被解析两遍，而且两处可能显示不同的快照。
        queryMemoryIndex = index
        routineReport = RoutineCandidate.evaluate(index: index, decisions: loaded.decisions)
        for warning in loaded.warnings { statusMessage = L(.routineCandidatesHint) + "（\(warning)）" }
    }

    /// 否决一条候选：**只写人工决定**，不动归档（归档是事实源，决定是人的选择）。
    func vetoRoutineCandidate(fingerprint: String) async {
        guard let opened = try? await openQueriesDirectory() else { return }
        defer { opened.grant?.stopAccessing() }
        var loaded = MemoryDecisionsStore.load(from: opened.url)
        loaded.decisions.veto(fingerprint: fingerprint)
        do {
            try MemoryDecisionsStore.save(loaded.decisions, to: opened.url)
            await refreshRoutineCandidates()
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    /// 把候选模板放进新页签（**不自动执行** —— 它是"建议"，跑不跑由人决定）。
    func insertRoutineTemplate(_ template: String) {
        openSQLInNewTab(template)
        isRoutineCandidatesPresented = false
    }

    // MARK: - 记忆治理（FR-AI-15 的界面入口，住在例行候选面板的「记忆」页签里）

    /// 「本次执行不记录」（FR-AI-15）：**会话级**开关。
    ///
    /// 放在 AppState 而不是视图里，因为它的效果必须真的落到归档收口点上 ——
    /// 一个只改界面文字的开关等于骗人。
    @Published var suppressesCurrentExecutionRecording = false

    /// 归档策略：**判定交给 Core 的 `MemoryRecordingPolicy`**，
    /// 界面与 `archiveExecutedSQL` 读的是同一个结论（不在这里另写一遍 `if`）。
    var memoryRecordingPolicy: MemoryRecordingPolicy {
        MemoryRecordingPolicy(
            isArchiveEnabled: isSQLArchiveEnabled,
            suppressesCurrentRun: suppressesCurrentExecutionRecording
        )
    }

    /// 记忆治理的一次性提示 / 错误（与其它面板一致：就地显示，不弹打断）。
    @Published var memoryGovernanceMessage: String?
    @Published var memoryGovernanceError: String?

    /// 删除一条记忆：作用在**归档**上（记忆只是派生索引），随后重建索引与候选。
    ///
    /// 复用 `openQueriesDirectory` 的目录解析 —— 与写入归档、重建索引同一处，
    /// 免得"界面删的是 A 目录、记忆读的是 B 目录"。
    func deleteMemory(fingerprint: String) async {
        guard let opened = try? await openQueriesDirectory() else {
            memoryGovernanceError = L(.memoryGovernanceDeleteFailed, L(.archiveDirectoryNotAuthorized))
            return
        }
        defer { opened.grant?.stopAccessing() }
        let directory = opened.url
        do {
            let report = try await Task.detached(priority: .utility) {
                try SQLArchiveEditor.removeEntries(matchingFingerprint: fingerprint, in: directory)
            }.value
            memoryGovernanceError = nil
            memoryGovernanceMessage = L(
                .memoryGovernanceDeleted,
                report.removedEntryCount,
                report.changedFiles.count
            )
            await refreshQueryMemoryIndex()
            await refreshRoutineCandidates()
        } catch {
            memoryGovernanceError = L(.memoryGovernanceDeleteFailed, ErrorPresenter.message(for: error))
        }
    }

    /// 整层清空（环境层 = 归档）。**调用方必须先拿到显式确认** —— Core 的纪律是
    /// 「清空需确认」，这里只负责执行，不负责替用户点头。
    func clearMemoryEnvironmentLayer() async {
        guard let opened = try? await openQueriesDirectory() else {
            memoryGovernanceError = L(.memoryGovernanceClearFailed, L(.archiveDirectoryNotAuthorized))
            return
        }
        defer { opened.grant?.stopAccessing() }
        let directory = opened.url
        do {
            let report = try await Task.detached(priority: .utility) {
                try SQLArchiveEditor.removeAll(in: directory)
            }.value
            memoryGovernanceError = nil
            memoryGovernanceMessage = L(
                .memoryGovernanceCleared,
                report.removedEntryCount,
                report.changedFiles.count
            )
            await refreshQueryMemoryIndex()
            await refreshRoutineCandidates()
        } catch {
            memoryGovernanceError = L(.memoryGovernanceClearFailed, ErrorPresenter.message(for: error))
        }
    }

    /// 对象搜索结果 → 「浏览数据」：在新页签里打开前 N 行（FR-META-12 的界面动作）。
    ///
    /// 复用 `RowBrowsingQuery`，不在这里手拼 `SELECT * FROM …` ——
    /// 手拼就会漏掉方言的标识符引号（限定名里的点、大小写都要靠它）。
    func browseSearchHit(schema: String?, name: String) {
        guard let configuration = selectedConnection else {
            errorMessage = L(.stateSelectConnectionFirst)
            return
        }
        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        let filter = RowBrowsingQuery.Filter()
        switch RowBrowsingQuery.browse(table: name, schema: schema, filter: filter, dialect: dialect) {
        case .success(let sql):
            // `execute: true`：语句完全由搜索结果决定（没有用户输入），
            // 而且用户点这个按钮就是想看数据 —— 只往编辑器里塞一句等于没反应。
            openSQLInNewTab(sql, status: L(.browseSheetBrowsing), execute: true, source: DatabaseObjectRef(schema: schema, name: name))
        case .failure(let error):
            errorMessage = L(.browseSheetRefused, error.identifier)
        }
    }

    /// 当前是否允许外发，以及原因（界面与后续 AI 功能共用这一处判定）。
    var agentOutboundDecision: AgentOutboundDecision {
        AgentGate.decide(configuration: agentConfiguration, apiKey: agentAPIKey)
    }

    // MARK: - 数据任务（FR-AI-05 / FR-AI-06 / FR-AI-08）

    /// 当前连接对应的方言（数据任务的 SQL 编译与护栏判定都用它）。
    var dataTaskDialect: any SQLDialect {
        SQLDialectFactory.make(for: selectedConnection?.dbType ?? .postgresql)
    }

    // MARK: 读取与保存

    /// 读取任务定义、执行历史与已授权目录（启动 / 打开面板 / 刷新时调用）。
    func loadDataTasks() async {
        do {
            dataTasks = try await dataTaskStore.tasks()
        } catch {
            dataTasks = []
            dataTaskError = L(.dataTaskLoadFailed, ErrorPresenter.message(for: error))
        }
        await reloadDataTaskRuns()
        storedDirectoryBookmarks = (try? await directoryBookmarkStore.all()) ?? []
    }


    /// 保存任务定义；**定义不合法就不写盘**（界面同时会禁用保存按钮）。
    @discardableResult
    func saveDataTask(_ task: DataTaskDefinition) async -> Bool {
        guard task.isValid else {
            dataTaskError = L(.dataTaskSaveBlocked)
            return false
        }
        return await persistDataTask(task, successMessage: L(.dataTaskSaved, task.name))
    }

    /// 删除任务定义（不动执行历史 —— 历史是审计材料，删了就无法追溯）。
    @discardableResult
    func deleteDataTask(id: UUID) async -> Bool {
        let name = dataTasks.first { $0.id == id }?.name ?? ""
        do {
            try await dataTaskStore.delete(id: id)
            dataTasks.removeAll { $0.id == id }
            dataTaskDecisions[id] = nil
            dataTaskError = nil
            dataTaskMessage = L(.dataTaskDeleted, name)
            return true
        } catch {
            dataTaskError = L(.dataTaskDeleteFailed, ErrorPresenter.message(for: error))
            return false
        }
    }

    /// 停用 / 恢复任务（FR-AI-06 的「可暂停 / 停用」）。
    func setDataTaskEnabled(_ isEnabled: Bool, id: UUID) async {
        guard var task = dataTasks.first(where: { $0.id == id }) else { return }
        task.isEnabled = isEnabled
        _ = await persistDataTask(task, successMessage: nil)
    }

    /// 上次成功执行时刻（面板用它算「下次执行」）。
    func dataTaskLastSuccessfulRun(for taskID: UUID) -> Date? {
        dataTaskLastSuccessfulRuns[taskID]
    }

    /// 某个任务当前的调度判定；没 tick 过时给一个即时判定（不写状态）。
    func dataTaskDecision(for task: DataTaskDefinition, now: Date = Date()) -> ScheduleDecision {
        dataTaskDecisions[task.id]
            ?? TaskScheduler.decision(
                for: task,
                now: now,
                lastRun: dataTaskLastSuccessfulRuns[task.id],
                grace: Self.dataTaskGrace
            )
    }

    // MARK: 版本历史与回滚（FR-AI-11 的界面入口）

    /// 版本记录所在目录：与 `DataTaskStore` 的 `data-tasks.json` **同一个目录**
    /// （Core 的 `DataTaskStore.save` 就是往那里记版本）。
    ///
    /// 目录来源交给 store（读 `tasksFileLocation()`），**不自己拼路径** ——
    /// 拼错了症状是"界面里历史为空，CLI 里却查得到"，很难查。
    func specVersionStore() async -> SpecVersionStore {
        let directory = (await dataTaskStore.tasksFileLocation()).deletingLastPathComponent()
        return SpecVersionStore(directoryURL: directory)
    }

    /// 读某个任务的全部版本（按版本号升序）。解析放后台：一天几百条保存时不至于卡住界面。
    func dataTaskVersions(taskID: UUID) async -> [SpecVersion] {
        let store = await specVersionStore()
        return await Task.detached(priority: .utility) {
            store.versions(taskID: taskID)
        }.value
    }

    /// 回滚到某个版本：**把那份旧内容再存一次**（Core 的"只追加"语义），
    /// 于是"曾经回滚过"本身也留在历史里。走 `persistDataTask` 这条唯一收口点，
    /// 与 CLI `specs --rollback` 落的是同一份历史。
    @discardableResult
    func rollbackDataTask(taskID: UUID, to number: Int) async -> DataTaskDefinition? {
        let store = await specVersionStore()
        guard let version = store.version(taskID: taskID, number: number) else {
            dataTaskError = L(.dataTaskVersionsRollbackFailed, "v\(number)")
            return nil
        }
        let ok = await persistDataTask(
            version.definition,
            successMessage: L(.dataTaskVersionsRolledBack, number),
            // 版本自己解释自己：这一条在历史里会写明「回滚到 vN」。
            note: L(.dataTaskVersionsRollbackNote, number)
        )
        guard ok else { return nil }
        return dataTasks.first { $0.id == version.definition.id }
    }

    /// 写盘并把内存里的那份同步成「落盘后的版本」（`updatedAt` 会变）。
    ///
    /// - Parameter note: 这次保存的原因（写进版本历史）。回滚会带「回滚到 vN」——
    ///   否则事后只看内容分不出"用户改的"与"回滚来的"。
    @discardableResult
    func persistDataTask(
        _ task: DataTaskDefinition,
        successMessage: String?,
        note: String? = nil
    ) async -> Bool {
        do {
            let stored = try await dataTaskStore.save(task, note: note)
            if let index = dataTasks.firstIndex(where: { $0.id == stored.id }) {
                dataTasks[index] = stored
            } else {
                dataTasks.append(stored)
            }
            dataTaskError = nil
            if let successMessage { dataTaskMessage = successMessage }
            return true
        } catch {
            dataTaskError = L(.dataTaskSaveFailed, ErrorPresenter.message(for: error))
            return false
        }
    }

    // MARK: 目录授权（FR-AI-08）

    /// 让用户选一个目录并授权（`NSOpenPanel` → security-scoped bookmark）。
    ///
    /// **用户取消不是错误**：返回 `nil`，面板什么都不做。
    func chooseDataTaskExportDirectory(
        displayName: String,
        format: DataTaskDefinition.ExportSettings.Format,
        fileNameTemplate: String?
    ) async -> DataTaskDefinition.ExportSettings? {
        dataTaskError = nil
        do {
            guard let settings = try MacDirectoryAccess.requestExportSettings(
                prompt: L(.dataTaskChooseDirectory),
                format: format,
                fileNameTemplate: fileNameTemplate,
                picker: dataTaskDirectoryPicker
            ) else { return nil }

            await rememberDirectoryBookmark(from: settings, displayName: displayName)
            return settings
        } catch {
            // 未授权 / 创建书签失败：给可读原因与补救建议，绝不静默。
            dataTaskError = ErrorPresenter.message(for: error)
            return nil
        }
    }

    /// 用已经授权过的目录作为任务的导出目录（不重新弹面板）。
    func dataTaskExportSettings(
        using bookmark: DirectoryBookmark,
        format: DataTaskDefinition.ExportSettings.Format,
        fileNameTemplate: String?
    ) -> DataTaskDefinition.ExportSettings {
        DataTaskDefinition.ExportSettings(
            format: format,
            directoryBookmark: bookmark.bookmarkData,
            fileNameTemplate: fileNameTemplate
        )
    }

    /// 当前授权状态；`nil` = 任务还没设导出目录。
    func dataTaskDirectoryStatus(
        _ settings: DataTaskDefinition.ExportSettings?
    ) -> DirectoryAccessStatus? {
        guard let settings, let bookmark = MacDirectoryAccess.bookmark(from: settings) else {
            return nil
        }
        return MacDirectoryAccess.status(for: bookmark)
    }

    /// 验证授权目录真的可写：把「任务定义 + 试运行预览」写成一份说明文件。
    ///
    /// 刻意**不碰数据库**：这条路径只验证「书签 → 解析 → 写文件」，因此在没有可达实例时
    /// 也能证明 FR-AI-08 的接线是通的。
    @discardableResult
    func verifyDataTaskExportDirectory(_ task: DataTaskDefinition) async -> Bool {
        guard let settings = task.output,
              let bookmark = MacDirectoryAccess.bookmark(from: settings)
        else {
            dataTaskError = DataTaskRunError.missingExportSettings.errorDescription
            return false
        }

        do {
            let grant = try MacDirectoryAccess.open(bookmark)
            defer { grant.stopAccessing() }
            let url = try DataTaskRunner.exportPreviewReport(
                for: task,
                preview: task.dryRun(dialect: dataTaskDialect),
                grant: grant
            )
            dataTaskError = nil
            dataTaskMessage = L(.dataTaskExportVerifySucceeded, url.lastPathComponent)
            return true
        } catch {
            dataTaskError = ErrorPresenter.message(for: error)
            return false
        }
    }

    /// 把新授权的书签记进 `directory-bookmarks.json`（同一目录就地更新，不重复堆积）。
    func rememberDirectoryBookmark(
        from settings: DataTaskDefinition.ExportSettings,
        displayName: String
    ) async {
        guard var bookmark = MacDirectoryAccess.bookmark(from: settings, displayName: displayName) else {
            return
        }
        if case .granted(let path, _) = MacDirectoryAccess.status(for: bookmark) {
            bookmark.lastKnownPath = path
        }
        if let existing = storedDirectoryBookmarks.first(where: {
            $0.lastKnownPath != nil && $0.lastKnownPath == bookmark.lastKnownPath
        }) {
            bookmark.id = existing.id
        }
        try? await directoryBookmarkStore.save(bookmark)
        storedDirectoryBookmarks = (try? await directoryBookmarkStore.all()) ?? storedDirectoryBookmarks
    }

    // MARK: 调度 tick 与执行（FR-AI-06）

    /// 启动 App 侧调度 tick（幂等；在窗口出现时调用一次）。
    ///
    /// `TaskScheduler` 只做纯时间计算，这里负责「隔一会儿问一次」并把到点的任务送进审批流程。
    func startDataTaskTicker() {
        guard dataTaskTicker == nil else { return }
        dataTaskTicker = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tickDataTasks()
                try? await Task.sleep(for: AppState.dataTaskTickInterval)
            }
        }
    }

    func stopDataTaskTicker() {
        dataTaskTicker?.cancel()
        dataTaskTicker = nil
    }

    /// 走一次调度判定：刷新界面状态，并把**到点**的任务按计划执行。
    ///
    /// 错过窗口（超过宽限）**不自动补跑**，只把 `.missed` 摆到界面上等用户确认。
    func tickDataTasks() async {
        guard !dataTasks.isEmpty else { return }
        let now = Date()

        for task in dataTasks {
            let lastRun = dataTaskLastSuccessfulRuns[task.id]
            let decision = TaskScheduler.decision(
                for: task,
                now: now,
                lastRun: lastRun,
                grace: Self.dataTaskGrace
            )
            dataTaskDecisions[task.id] = decision

            guard case .due(let plannedAt) = decision else { continue }
            // 同一个计划时刻只跑一次：审批被拒 / 执行失败都不会让它每 30 秒重试一遍。
            if let attempted = dataTaskLastAttempts[task.id], attempted >= plannedAt { continue }
            guard selectedConnection != nil else { continue }

            // 到点的写语句要人工批准，而审批单需要宿主视图：面板没开时先把它带到前台，
            // 下一个 tick（30 秒后，宽限 5 分钟足够）再提交，让审批单在面板里弹出来。
            // 否则「提交了但用户看不到任何窗口」，等于把审批悬在半空。
            guard isDataTaskPresented else {
                isDataTaskPresented = true
                statusMessage = L(.dataTaskDueNotice)
                continue
            }
            // 已经有一张审批单摆在界面上时先不叠加：同一个时刻只会提交一次（`dataTaskLastAttempts`），
            // 等用户处理完这张，下一个 tick 再推进其他到点任务。
            guard agentApprovalRequest == nil else { continue }

            dataTaskLastAttempts[task.id] = plannedAt
            await requestDataTaskRun(task, plannedAt: plannedAt, startedAt: now)
        }
    }

    /// 手动执行（「现在执行…」，包括错过窗口后用户确认执行）。
    func runDataTaskNow(_ task: DataTaskDefinition, plannedAt: Date? = nil) async {
        dataTaskMessage = nil
        await requestDataTaskRun(task, plannedAt: plannedAt, startedAt: Date())
    }

    /// 提交一次任务执行：**写语句先进 `AgentActionGate`**（FR-AI-09 的同一套审批与审计），
    /// 批准之前不会碰数据库。
    func requestDataTaskRun(
        _ task: DataTaskDefinition,
        plannedAt: Date?,
        startedAt: Date
    ) async {
        guard selectedConnection != nil else {
            dataTaskError = L(.dataTaskRunNotConnected)
            return
        }
        guard task.isValid else {
            dataTaskError = L(.dataTaskRunFailed, ErrorPresenter.message(for: DataTaskRunError.invalidDefinition(task.issues)))
            return
        }

        let sql: String
        do {
            sql = try DataTaskRunner.writeStatementText(for: task, dialect: dataTaskDialect)
        } catch {
            dataTaskError = ErrorPresenter.message(for: error)
            return
        }

        let submission = await submitAgentAction(sql)
        let pending = PendingDataTaskRun(
            task: task,
            plannedAt: plannedAt,
            startedAt: startedAt,
            writeSQL: sql
        )

        switch submission {
        case .denied:
            // 只读模式 / 策略拒绝：**没有审批单**，但仍留一条失败记录（不静默）。
            let reason = submission.message
            dataTaskError = L(.dataTaskRunDenied, reason)
            await recordDataTaskRun(
                task: task,
                plannedAt: plannedAt,
                startedAt: startedAt,
                status: .failed,
                rowsWritten: nil,
                message: reason
            )

        case .awaitingApproval(let approval):
            // 审批单由 `submitAgentAction` 弹出（面板上挂着 `AgentApprovalSheet`）。
            pendingDataTaskRuns[approval.id] = pending
            dataTaskError = nil
            dataTaskMessage = L(.dataTaskRunPending)

        case .approved:
            // 白名单等免审批出口：直接执行。
            await executeApprovedDataTask(pending)
        }
    }



    func failDataTaskRun(_ pending: PendingDataTaskRun, message: String) async {
        dataTaskError = L(.dataTaskRunFailed, message)
        await recordDataTaskRun(
            task: pending.task,
            plannedAt: pending.plannedAt,
            startedAt: pending.startedAt,
            status: .failed,
            rowsWritten: nil,
            message: message
        )
    }

    /// 人工在审批单上拒绝的那一次执行（`FR-STD-DB-TASK-002` 判据③）。
    ///
    /// 与「跳过」分开记：跳过是「没到点 / 错过了、没人决定」，拒绝是**有人明确说不**。
    /// 两者混成一条，历史里就读不出「这批高危语句是被否决掉的」。
    func rejectDataTaskRun(_ pending: PendingDataTaskRun, message: String) async {
        await recordDataTaskRun(
            task: pending.task,
            plannedAt: pending.plannedAt,
            startedAt: pending.startedAt,
            status: .rejected,
            rowsWritten: nil,
            message: message
        )
    }

    /// 追加一条执行历史（先落内存让面板立刻看得见，再写 `task-runs.jsonl`）。
    ///
    /// 写盘失败必须说出来：执行历史是「有执行记录与失败记录」的依据，静默丢掉等于没做。
    func recordDataTaskRun(
        task: DataTaskDefinition,
        plannedAt: Date?,
        startedAt: Date,
        status: TaskRunRecord.Status,
        rowsWritten: Int?,
        message: String?
    ) async {
        let record = TaskRunRecord(
            taskID: task.id,
            plannedAt: plannedAt,
            startedAt: startedAt,
            finishedAt: Date(),
            status: status,
            rowsWritten: rowsWritten,
            message: message
        )
        dataTaskRuns.append(record)
        if status == .succeeded {
            dataTaskLastSuccessfulRuns[task.id] = startedAt
        }
        do {
            try await dataTaskStore.appendRun(record)
        } catch {
            dataTaskError = L(.dataTaskSaveFailed, ErrorPresenter.message(for: error))
        }
    }

    // MARK: - 定时 agent（FR-AI-27）：到点起会话、错过只提示、停用不排期

    /// 定时条目（盘上是唯一事实源，这里是面板这一份）。
    @Published var agentSchedules: [AgentScheduleEntry] = []
    /// 执行历史（⑤ 的落盘读回）。
    @Published var agentScheduleRuns: [AgentScheduleRunRecord] = []
    /// 每条目最近一次的判定档（面板与判据都读它，不各算一份）。
    @Published var agentScheduleDecisions: [UUID: ScheduleDecision] = [:]
    /// 有错过窗口的那一条（② 的界面半：默认不补跑，面板据此摆「是否现在执行」）。
    @Published var agentScheduleMissedEntryID: UUID?
    @Published var isAgentSchedulePresented = false

    let agentScheduleStore = AgentScheduleStore.shared
    var agentScheduleTicker: Task<Void, Never>?
    /// 同一个计划时刻只跑一次（与数据任务同一口径：审批被拒 / 起不来都不许每 30 秒重试一遍）。
    var agentScheduleLastAttempts: [UUID: Date] = [:]

    /// 宽限 5 分钟（打开客户端时「刚过期一会儿」仍算到点，真错过的才提示）、节拍 30 秒 —— 与数据任务同口径。
    static let agentScheduleGrace: TimeInterval = 300
    static let agentScheduleTickInterval: Duration = .seconds(30)

    /// 宿主注入：把「该起一次会话」真起起来（打开对话页签 → 填提示词 → 发）。
    /// 返回 `false` = 起不来（照实记一条失败，不静默）。**不在这里判断能不能执行** ——
    /// 写 / 执行类动作仍走既有审批闸门（`FR-AI-09` / `FR-AI-23`），定时不构成授权。
    var agentScheduleRunner: ((AgentScheduleEntry, Date) async -> Bool)?













    /// 判定是不是「错过」这一档（`ScheduleDecision` 只给了 `isDue`，这里不往 Core 件加东西）。
    func isMissed(_ decision: ScheduleDecision?) -> Bool {
        guard let decision else { return false }
        if case .missed = decision { return true }
        return false
    }



    // MARK: - 执行计划（FR-DIAG-01）

    /// 对当前页签的语句跑 `EXPLAIN` 并解析成计划树。
    ///
    /// 只分析**第一条**语句（多条时给出提示）；`ANALYZE` 打开时会真正执行该语句 ——
    /// 界面必须显著提示，这里不做额外确认，因为用户是显式打开的开关。
    func runExecutionPlan(for tabID: UUID) async {
        guard let tabIndex = tabs.firstIndex(where: { $0.id == tabID }) else { return }

        guard let configuration = selectedConnection else {
            executionPlan = nil
            executionPlanError = L(.stateSelectConnectionFirst)
            return
        }

        let sql = tabs[tabIndex].sql.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sql.isEmpty else {
            executionPlan = nil
            executionPlanError = L(.stateSQLEmpty)
            return
        }

        let statements = StatementSplitter(databaseType: configuration.dbType)
            .split(sql)
            .map { $0.sql.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard let first = statements.first else {
            executionPlan = nil
            executionPlanError = L(.stateSQLEmpty)
            return
        }

        let firstKeyword = firstKeyword(in: first)
        let explainable = ["SELECT", "INSERT", "UPDATE", "DELETE", "WITH", "VALUES", "TABLE"]
        guard explainable.contains(firstKeyword) else {
            executionPlan = nil
            executionPlanError = L(.planUnsupported)
            return
        }

        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        let explainSQL = SQLGenerator.explain(
            sql: first,
            analyze: planRunAnalyze,
            buffers: planIncludeBuffers,
            formatJSON: planUseJSON,
            dialect: dialect
        )

        executionPlanIsLoading = true
        executionPlanError = statements.count > 1 ? L(.planMultipleStatements, statements.count) : nil
        defer { executionPlanIsLoading = false }

        do {
            let service = try await ensureService(
                for: configuration,
                database: queryDatabase(for: configuration)
            )
            let result = try await runSingleQuery(explainSQL, on: service)
            // 文本格式是多行、每行一列；JSON 格式是一行一列，两种都按「逐行首列拼接」处理。
            let raw = result.rows.compactMap { $0.first ?? nil }.joined(separator: "\n")
            executionPlan = ExplainPlanParser.parse(raw)
        } catch {
            executionPlan = nil
            executionPlanError = L(.planFailed, ErrorPresenter.message(for: error))
        }
    }

    // MARK: - 对象树节点动作（FR-META-14 / FR-DATA-01 / FR-META-13）



    /// 取视图 / 函数的 DDL 并**放进新页签**（不执行）。
    ///
    /// 三条口径：① 方言不支持时给可读提示，不静默失败；② 结果为空时也说清楚
    /// （可能是权限不足 —— 元数据函数对无权限对象返回空而不是报错）；③ 一律只进编辑器，不执行。
    func openObjectDDL(
        for object: DatabaseObject,
        dialect: any SQLDialect,
        configuration: ConnectionConfig
    ) async {
        let query: ObjectDDLQuery?
        switch object.kind {
        case .view:
            query = ObjectDDL.view(schema: object.schema, name: object.name, dialect: dialect)
        case .function:
            query = ObjectDDL.function(schema: object.schema, name: object.name, dialect: dialect)
        default:
            query = nil
        }

        guard let query else {
            errorMessage = L(.treeDDLUnsupported)
            return
        }

        let database = object.database ?? currentDatabaseName(for: configuration)
        do {
            let service = try await ensureService(for: configuration, database: database)
            let result = try await runSingleQuery(query.sql, on: service)
            let text = ObjectDDL.assemble(
                query,
                columns: result.columns.map(\.name),
                rows: result.rows,
                dialect: dialect
            )
            guard let text else {
                errorMessage = L(.treeDDLEmpty, object.name)
                return
            }
            openSQLInNewTab(text)
            statusMessage = L(.treeDDLReady, object.name)
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    // MARK: - 命令面板（FR-EDIT-25）

    @Published var isCommandPalettePresented = false

    /// 标题栏搜索栏的输入（FR-EDIT-37，2026-09-30 需求提出者「标题后面居中可以放一个长长的搜索栏」）。
    ///
    /// 搜索栏**不自己实现一套搜索**：回车把词交给命令面板，面板直接读**这一份**词
    /// （队列 `L-122` ⑤「词只留一份」—— 面板不再自己存一份、也没有「种子」字段）。
    /// 匹配（`CommandPalette.search`）与命令清单（`AppCommandCatalog`）仍是唯一来源。
    @Published var globalSearchQuery = ""







    /// 面板里"浏览/DDL/会话"等条目需要宿主视图提供对象；这里用标志位把请求交回界面，
    /// 由它在**当前选中的对象**（`selectedTreeObject`）上打开对应面板 ——
    /// 面板是通用入口，不该硬编码某个对象、也不该自己猜一个。
    @Published var isBrowseRowsCommandPresented = false
    @Published var isSessionCommandPresented = false
    @Published var isLockCommandPresented = false
    @Published var isSyntheticCommandPresented = false

    // MARK: 对象树里的面板目标（为什么放这里，而不是留在 ObjectTreeView 的 @State）
    //
    // 2026-09-24 修「编辑表结构」点取消时界面连续闪烁时定的规矩：**呈现方必须挂在单个视图上**。
    // 元凶是 `.sheet` 挂在 `Group` 上 —— SwiftUI 会把修饰符**分发到每个子视图**，而对象树的
    // 内容就是"N 行"，于是每行各挂一份（实测 16 行 × 11 个 sheet = 176 个呈现槽），
    // 取消时它们逐个收起 ⇒ 界面来回闪很多次才关。
    // 修法是把这些 sheet 移到**父级那个唯一的 `List`** 上（`ConnectionListView`），
    // 而目标状态必须跟着上移，于是放进 AppState（与 `isBrowseRowsCommandPresented` 同一套路）。
    @Published var createTableTarget: DatabaseObject?
    @Published var alterTableTarget: DatabaseObject?
    @Published var isCreateDatabasePresented = false
    @Published var isPropertiesPresented = false
    @Published var isDropDatabasePresented = false
    @Published var isPrivilegePanelPresented = false
    /// 切换连接（⌘K → 切换连接）：侧栏与查询上下文栏都有连接选择器，但没有全局入口，
    /// 所以这条命令弹一个**最小可用的**切换 sheet（见 `MainWindow` 的 `ConnectionSwitchSheet`）。
    @Published var isConnectionSwitchPresented = false
    // 注意：`isEgressLogPresented` 已经存在（外发日志面板用的就是它），
    // 这里**不要**再声明一遍 —— 本轮我就多写了一次，编译报 "ambiguous use"。
    /// 快捷键帮助（⌘K → 帮助）：与工具栏那个 help 气泡共用 `ShortcutHelpContent`，
    /// 不在这里再抄一份快捷键清单（抄两份迟早只改一处）。
    @Published var isShortcutHelpCommandPresented = false

    var activeTabIDForEditor: UUID { activeQueryTab?.id ?? UUID() }


    // MARK: - 查询参数（FR-EXEC-17）

    /// 待填参数的执行请求（弹面板用）。
    struct PendingQueryParameters: Equatable {
        var tabID: UUID
        /// 抠出运行范围之后、**尚未绑定**的语句。
        var sql: String

        var parameters: [SQLParameters.Parameter] { SQLParameters.extract(from: sql) }
    }

    @Published var pendingQueryParameters: PendingQueryParameters?
    @Published var isQueryParameterSheetPresented = false



    @Published var queryParameterError: String?

    // MARK: - 合成数据（FR-AI-07）

    /// 面板上的错误 / 提示（与其它面板一致：不弹窗打断，就地显示）。
    @Published var syntheticDataError: String?
    @Published var syntheticDataMessage: String?

    /// 按表结构推断一份合成数据规格（主键→序列、非空列不给 NULL）。
    func syntheticSpec(for object: DatabaseObject, rowCount: Int, seed: UInt64) async throws -> SyntheticTableSpec {
        guard let configuration = selectedConnection else { throw AppError.notConnected }
        let structure = try await tableStructure(of: object)
        return SyntheticSpecBuilder.spec(
            table: object.name,
            schema: object.schema,
            columns: structure.map(SyntheticSpecBuilder.ColumnShape.init),
            rowCount: rowCount,
            seed: seed
        )
    }

    /// 生成行（纯计算，不碰库）。
    func generateSyntheticRows(_ spec: SyntheticTableSpec) throws -> [[String?]] {
        try Self.syntheticRows(for: spec)
    }

    /// 「规格 → 行」的**唯一出处**（纯计算，`nonisolated`：不碰任何实例状态）。
    ///
    /// 为什么要有它（队列 L-60）：合成数据面板的**注入那一路**要在 `init` 里就把行算好
    /// （`@EnvironmentObject` 在 `init` 里还没有值 ⇒ 拿不到这个实例），查库那一路则在拿到结构之后
    /// 算 —— 两处必须是同一份实现，否则「同一个规格、两条路给不同的行」（L-50 的病根就是两处各写一遍）。
    /// 生成失败时的错误措辞也因此逐字一致。
    nonisolated static func syntheticRows(for spec: SyntheticTableSpec) throws -> [[String?]] {
        let issues = SyntheticDataGenerator.issues(in: spec)
        guard issues.isEmpty else {
            throw AppError.invalidConfiguration(issues.joined(separator: "；"))
        }
        return try SyntheticDataGenerator.generate(spec)
    }


    /// 写入目标表：**走既有审批闸门**（与数据任务同一条路，不另造一套）。
    ///
    /// 只读模式下 `submitAgentAction` 直接 `.denied` —— 连审批单都建不出来；
    /// 需要人工批准时审批单由它自己弹出，批准后的执行读的是**审批单里那条 SQL**，
    /// 因此这里不需要再存一份待执行内容。
    func writeSyntheticData(_ spec: SyntheticTableSpec, rows: [[String?]], overwrite: Bool) async {
        guard let dialect = selectedConnection.map({ SQLDialectFactory.make(for: $0.dbType) }) else {
            syntheticDataError = L(.stateSelectConnectionFirst)
            return
        }
        guard let sql = SyntheticDataGenerator.insertStatements(
            rows: rows,
            spec: spec,
            writeMode: overwrite ? .overwrite : .append,
            dialect: dialect
        ) else {
            syntheticDataError = L(.syntheticInsertFailed)
            return
        }

        let submission = await submitAgentAction(sql)
        switch submission {
        case .denied:
            syntheticDataMessage = nil
            syntheticDataError = L(.syntheticWriteDenied, submission.message)
        case .awaitingApproval:
            syntheticDataError = nil
            syntheticDataMessage = L(.syntheticWritePending)
        case .approved:
            syntheticDataError = nil
            do {
                let affected = try await executeApprovedAgentAction(sql)
                syntheticDataMessage = L(.syntheticWriteDone, affected ?? 0)
            } catch {
                syntheticDataError = ErrorPresenter.message(for: error)
            }
        }
    }

    // MARK: - 导入（FR-IO-03 的界面入口）

    /// 导入面板是否呈现（「文件」菜单与 ⌘K 命令 `importData` 都打开它）。
    @Published var isImportPresented = false
    @Published internal(set) var isImportRunning = false
    /// 0…1；COPY 路径只有 0 / 0.5 / 1 三档（驱动一次性提交整段数据，取不到更细的粒度）。
    @Published internal(set) var importProgress: Double = 0
    /// 逐批日志（与备份 / 恢复面板同一做法：用户要能看到"跑到第几批、写了几行"）。
    @Published internal(set) var importLog: [String] = []
    @Published var importError: String?
    @Published var importMessage: String?
    var importTask: Task<Void, Never>?

    /// 导入往哪儿写（探针缝）：为 `nil` 时按连接真连（生产）；探针放进一个假 `DatabaseService`
    /// 之后，`startTableImport` 走的仍是生产那条路 —— 安全检查 → 通道选择 → `SET search_path` →
    /// COPY 负载 / 分批 INSERT → 进度与日志 —— 只有「数据落到哪」换成了假的。
    ///
    /// 为什么开这一处：`FR-STD-DB-IO-006` / `-007` 的台账备注是「界面点击待人工点验」，
    /// 而「点执行之后到底发了哪些语句、负载里每个值有没有串列、NULL 与空串分不分得开」
    /// 完全可以由探针从**假服务收到的字节**上判（`performTableImport` 原先把服务从私有
    /// `ensureService` 里取，注不进去）。
    var importServiceOverride: (any DatabaseService)?





    func clearImportLog() {
        importLog = []
        importError = nil
        importMessage = nil
        importProgress = 0
    }

    func appendImportLog(_ line: String) {
        importLog.append(line)
        // 2 万行 / 500 一批只有 40 条；上限只是防御性措施，免得异常情况下无限增长。
        if importLog.count > 500 { importLog.removeFirst(importLog.count - 500) }
    }


    // MARK: - 服务器会话（FR-SESS-01 / FR-SESS-02）

    /// 读取当前实例的会话列表（按「等待中 → 活跃 → 空闲」排序，排序规则在 Core 里可单测）。
    func loadServerSessions() async throws -> [ServerSession] {
        guard let configuration = selectedConnection else {
            throw AppError.notConnected
        }
        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        guard let query = dialect.serverActivityQuery() else {
            throw AppError.notImplemented(L(.sessionUnsupported))
        }

        let database = currentDatabaseName(for: configuration)
        let service = try await ensureService(for: configuration, database: database)
        let result = try await runSingleQuery(query, on: service)
        return SessionMonitor.sorted(SessionMonitor.sessions(from: result))
    }


    /// 「终止会话」：掐断整条连接（不可逆），界面必须二次确认后调它。
    func terminateSession(pid: Int) async -> String {
        await runSessionSignal(pid: pid, kind: .terminate)
    }

    enum SessionSignal {
        case cancel
        case terminate

        var isDestructive: Bool { self == .terminate }
    }

    func runSessionSignal(pid: Int, kind: SessionSignal) async -> String {
        guard let configuration = selectedConnection else {
            return L(.stateSelectConnectionFirst)
        }
        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        let statement: String?
        switch kind {
        case .cancel: statement = dialect.cancelSessionStatement(pid: pid)
        case .terminate: statement = dialect.terminateSessionStatement(pid: pid)
        }
        guard let statement else {
            return L(.sessionSignalUnsupported)
        }

        do {
            let database = currentDatabaseName(for: configuration)
            let service = try await ensureService(for: configuration, database: database)
            // 「不许掐自己的会话」：能取到自己的会话号就当场拒（详设 §6 `SESS_KILL_DENIED`）。
            // 拒在这里而不是等服务端 —— 服务端拒的是「没权限」，这里拒的是「你正在用它」，
            // 两者文案与后果都不同：前者还能换个有权限的账号，后者一发就自断连接。
            if kind.isDestructive,
               let reporting = service as? OwnSessionReporting,
               let own = await reporting.ownSessionPID(),
               SessionKillGuard.decide(isOwnSession: own == pid,
                                       confirmed: true,
                                       canTerminate: true) == .selfSessionRefused {
                return L(.sessionOwnRefused, pid)
            }
            let result = try await runSingleQuery(statement, on: service)
            // 服务端返回布尔：false 通常意味着**权限不够**（PG 要求同用户或 pg_signal_backend）。
            // 这一步必须如实区分，否则用户会以为"点了没反应"。
            let succeeded = result.rows.first?.first??.lowercased()
            switch succeeded {
            case "t", "true", "1":
                statusMessage = kind.isDestructive
                    ? L(.sessionTerminated, pid)
                    : L(.sessionStatementCancelled, pid)
                return ""
            case .some:
                return L(.sessionSignalDenied, pid)
            case nil:
                // 没有返回值的方言（例如 GBase 的 KILL）：只能按"语句执行成功"处理，并如实说明。
                statusMessage = kind.isDestructive ? L(.sessionTerminated, pid) : L(.sessionStatementCancelled, pid)
                return ""
            }
        } catch {
            return ErrorPresenter.message(for: error)
        }
    }

    // MARK: - 锁与阻塞链（FR-DIAG-05）

    /// 查询锁等待关系；方言不支持时抛可读错误。
    func loadLockWaits() async throws -> [LockWait] {
        guard let configuration = selectedConnection else {
            throw AppError.notConnected
        }

        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        guard let query = dialect.lockWaitingQuery() else {
            throw AppError.notImplemented(L(.lockUnsupported))
        }

        let service = try await ensureService(
            for: configuration,
            database: currentDatabaseName(for: configuration)
        )
        let result = try await runSingleQuery(query, on: service)
        return LockMonitor.waits(from: result)
    }

    // MARK: - 管理语句执行


    func loadMetadataRoot() async throws -> [DatabaseObject] {
        guard let configuration = selectedConnection else {
            throw AppError.notConnected
        }
        // 建库权限决定右键菜单是否呈现「新建数据库」；探测失败不影响对象树加载。
        await refreshDatabaseCreationPermission()

        let database = currentDatabaseName(for: configuration)
        let metadata = try await makeMetadataService(
            configuration: configuration,
            database: database
        )
        return try await metadata.loadRoot()
    }

    func loadMetadataChildren(of object: DatabaseObject) async throws -> [DatabaseObject] {
        guard let configuration = selectedConnection else {
            throw AppError.notConnected
        }
        // 表 / 列 / schema 节点自带所属数据库；服务器或数据库节点用当前库。
        let database = object.database ?? currentDatabaseName(for: configuration)
        let metadata = try await makeMetadataService(
            configuration: configuration,
            database: database
        )
        return try await metadata.loadChildren(of: object)
    }

    /// 全库对象搜索（FR-META-12）：**一次**元数据查询取回表 / 视图 / 列 / 函数，
    /// 过滤与排序都由 Core 的 `ObjectSearch` 负责（那里可单测）。
    ///
    /// 这里**不查方言能力**：`ObjectSearch.query` 是固定的 PostgreSQL 系统目录口径
    /// （`information_schema` + `pg_proc`），方言层还没有对应的能力开关。
    /// 在别的方言上它会以一条可读的 SQL 错误抛出、由面板显示出来 ——
    /// 比在这里猜一个"支持 / 不支持"的判定诚实。
    func searchObjects(_ keyword: String, schema: String? = nil) async throws -> ObjectSearch.Outcome {
        guard let configuration = selectedConnection else {
            throw AppError.notConnected
        }
        // 走方言能力开关（nil = 该方言不支持）：非 PG 连接上给一句人话，
        // 而不是把一条 PG 口径的 SQL 丢过去换回一句莫名其妙的报错。
        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        guard let query = dialect.objectSearchQuery(schema: schema, limit: ObjectSearch.defaultLimit) else {
            throw AppError.notImplemented(L(.objectSearchUnsupported, configuration.dbType.displayName))
        }

        let database = currentDatabaseName(for: configuration)
        let service = try await ensureService(for: configuration, database: database)
        let result = try await runSingleQuery(query, on: service)
        return ObjectSearch.outcome(keyword: keyword, in: ObjectSearch.hits(from: result))
    }


    // MARK: - 慢查询排行（FR-DIAG-03）

    /// 慢查询排行的一次读数：**三态分开**（排行 / 没装扩展 / 没法判）。
    ///
    /// 为什么不是「返回空数组」：需求原文「无扩展或无权限时明确提示，不静默失败」——
    /// 把「没装扩展」显示成「一条慢查询都没有」是这条需求点名不许做的事。
    enum SlowQueryOutcome: Equatable {
        case ranking([SlowQueryReport.Entry])
        /// 扩展没装 / 关系不在：带一份可照做的安装指引（文案在 Core，不在这里另写一份）。
        case missingExtension(String)
        /// 方言不支持，或拿不到服务器主版本（列名 PG 13 前后不同 —— 不猜）。
        case unsupported(String)
    }



    // MARK: - 服务器级对象（FR-SESS-03）




    /// 一条服务器级写操作的启动结果。
    ///
    /// 用显式结果而不是 `Bool`：调用方必须分别面对「真的执行了 / 需要更高一级确认 /
    /// 被安全闸门拒绝」三种情况 —— 尤其**被拒时绝不能执行**，这一点不能靠返回值猜。
    enum ServerObjectWriteStart: Equatable {
        case started
        case needsConfirmation(ExecutionSafety.Decision)
        case refused(String)
    }



    // MARK: - 外键引用导航的界面入口（FR-DATA-06）

    /// 结果表格里点了「跳到被引用行」：先判这张结果的来源表与这一列的外键，
    /// 再把跳转语句送到新页签（**真的执行**，因为用户点的就是"看被引用的那一行"）。
    ///
    /// 三条"宁可说不知道"的口径：
    /// ① 结果不是从某张表浏览出来的（手写 SQL）→ 不猜表名；
    /// ② 这一列没有外键 → 直说，不生成一条必然查不到的语句；
    /// ③ 单元格是 NULL → 直说，`WHERE id = NULL` 永远查不到任何行。
    func jumpToReferencedRow(column: String, value: String?) {
        guard let tab = selectedTab, let source = tab.sourceTable else {
            statusMessage = L(.fkJumpUnknownTable)
            return
        }
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let trimmed, !trimmed.isEmpty else {
            statusMessage = L(.fkJumpNullValue, column)
            return
        }
        Task { await resolveForeignKeyJump(source: source, column: column, value: trimmed) }
    }



    func resolveForeignKeyJump(source: DatabaseObjectRef, column: String, value: String) async {
        do {
            let edges = try await foreignKeyEdges(table: source)
            let options = ForeignKeyNavigation.options(
                table: source.name,
                column: column,
                edges: edges,
                schema: source.schema
            )
            guard !options.isEmpty else {
                statusMessage = L(.fkJumpNoForeignKey, column)
                return
            }
            if options.count == 1 {
                await openReferencedRow(options[0], value: value, source: source, column: column)
            } else {
                // 多个目标（同一列被多条外键引用）时让用户选，而不是替他按字母序挑一个。
                pendingForeignKeyJump = ForeignKeyJumpRequest(
                    options: options,
                    value: value,
                    source: source,
                    column: column
                )
            }
        } catch {
            statusMessage = L(.fkJumpFailed, error.localizedDescription)
        }
    }

    /// 选中某个目标后的跳转（面板与单选路径共用）。
    func performForeignKeyJump(_ request: ForeignKeyJumpRequest, option: ForeignKeyNavigation.Option) async {
        await openReferencedRow(option, value: request.value, source: request.source, column: request.column)
    }

    func openReferencedRow(
        _ option: ForeignKeyNavigation.Option,
        value: String,
        source: DatabaseObjectRef,
        column: String
    ) async {
        guard let configuration = selectedConnection else { return }
        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        // 类型名从**源表结构**取：数字列写成 `'42'` 会让数据库做隐式转换，
        // 索引可能用不上（而且 PG 上某些类型直接报错）。
        let typeName = await columnTypeName(schema: source.schema, table: source.name, column: column)
        let sql = ForeignKeyNavigation.query(option: option, value: value, typeName: typeName, dialect: dialect)
        openSQLInNewTab(
            sql,
            status: L(.fkJumpStatus, option.targetTable, column, value),
            execute: true
        )
    }

    /// 读一张表的外键边。
    ///
    /// 现状（写进需求行的"仍未做"里，不假装有缓存）：每次跳转读一次该表的约束，
    /// 不缓存也不扫全库 —— 大库上的外键图缓存仍属后续。
    func foreignKeyEdges(table source: DatabaseObjectRef) async throws -> [ForeignKeyNavigation.Edge] {
        guard let configuration = selectedConnection else {
            throw AppError.notConnected
        }
        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        guard let query = dialect.tableConstraintsQuery(table: source.name, schema: source.schema) else {
            return []
        }
        let database = currentDatabaseName(for: configuration)
        let service = try await ensureService(for: configuration, database: database)
        let result = try await runSingleQuery(query, on: service)

        var edges: [ForeignKeyNavigation.Edge] = []
        for row in result.rows {
            let constraintName = row.indices.contains(0) ? row[0] : nil
            let kind = (row.indices.contains(1) ? row[1] : nil) ?? ""
            let definition = (row.indices.contains(2) ? row[2] : nil) ?? ""
            if let edge = ForeignKeyNavigation.parseEdge(
                constraintName: constraintName,
                kind: kind,
                definition: definition,
                table: source.name,
                schema: source.schema,
                // 同 schema 的引用在 `pg_get_constraintdef` 里不带 schema，这里让它继承源表 schema
                defaultSchema: source.schema
            ) {
                edges.append(edge)
            }
        }
        return edges
    }


    // MARK: - Schema 对比与同步（FR-DDL-04 的界面差异视图）




    /// 抓取当前连接的 ER 图数据（FR-DDL-05）。
    ///
    /// 与 `captureSnapshot` 同一口径取表与列，另外**一次**取回整个 schema 的外键：
    /// 逐表查约束在大 schema 上要发 N 次往返，而外键本来就是"全库一张图"的事。
    /// 视图排除在外 —— 视图没有外键约束，画进去只会让人以为它们参与关系。
    func erDiagram(schema: String, database: String?) async throws -> ERDiagram {
        guard let configuration = selectedConnection else { throw AppError.notConnected }
        let target = database?.isEmpty == false ? database! : queryDatabase(for: configuration)
        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        let service = try await ensureService(for: configuration, database: target)

        let listResult = try await runSingleQuery(
            dialect.listTablesQuery(database: target, schema: schema),
            on: service
        )
        let names = listResult.rows.compactMap { row -> String? in
            guard row.indices.contains(0), let name = row[0], !name.isEmpty else { return nil }
            if row.indices.contains(1), let kind = row[1], kind.uppercased().contains("VIEW") { return nil }
            return name
        }.sorted()

        var snapshots: [TableSnapshot] = []
        for name in names {
            guard let structureQuery = dialect.tableStructureQuery(table: name, schema: schema) else { continue }
            let structure = try await runSingleQuery(structureQuery, on: service)
            snapshots.append(
                TableSnapshot(
                    schema: schema,
                    name: name,
                    columns: MetadataService.columnDefinitions(from: structure)
                )
            )
        }

        let foreignKeys = try await runSingleQuery(
            ERDiagramSource.foreignKeysQuery(schema: schema),
            on: service
        )
        return ERDiagramSource.diagram(snapshots: snapshots, foreignKeys: foreignKeys)
    }

    func captureSnapshot(
        configuration: ConnectionConfig,
        database: String,
        schema: String
    ) async throws -> SchemaSnapshot {
        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        let service = try await ensureService(for: configuration, database: database)

        let listResult = try await runSingleQuery(
            dialect.listTablesQuery(database: database, schema: schema),
            on: service
        )
        let names = listResult.rows
            .compactMap { row -> String? in row.indices.contains(0) ? row[0] : nil }
            .sorted()

        var tables: [TableSnapshot] = []
        for name in names {
            guard let structureQuery = dialect.tableStructureQuery(table: name, schema: schema) else { continue }
            let structure = try await runSingleQuery(structureQuery, on: service)
            tables.append(
                TableSnapshot(
                    schema: schema,
                    name: name,
                    columns: MetadataService.columnDefinitions(from: structure)
                )
            )
        }
        return SchemaSnapshot(label: "\(database).\(schema)", tables: tables)
    }

    func makeMetadataService(
        configuration: ConnectionConfig,
        database: String
    ) async throws -> MetadataService {
        let service = try await ensureService(for: configuration, database: database)
        return MetadataService(
            service: service,
            dialect: SQLDialectFactory.make(for: configuration.dbType),
            databaseName: database,
            serverLabel: serverLabel(for: configuration)
        )
    }


    func serverLabel(for configuration: ConnectionConfig) -> String {
        let name = configuration.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? configuration.endpointDescription : "\(name) · \(configuration.endpointDescription)"
    }

    // MARK: - 服务器 / 数据库选择栏




    // MARK: - 保存的查询

    func loadSavedQueries() async {
        do {
            savedQueries = try await savedQueryStore.load().sorted { $0.savedAt > $1.savedAt }
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }





    // MARK: - 任务定义（`FR-STD-DB-TASK-001`）

    /// 从盘上读回已保存的任务（启动时与每次改完都过这里 —— 单一读盘点）。
    func loadSQLTasks() async {
        do {
            sqlTasks = try await sqlTaskStore.tasks()
                .sorted { $0.updatedAt > $1.updatedAt }
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    /// 这个页签当前绑定的任务（没有就是 `nil`）。执行前判定读它。
    func boundSQLTask(for tabID: UUID) -> SQLTaskDefinition? {
        guard let id = boundSQLTaskIDs[tabID] else { return nil }
        return sqlTasks.first { $0.id == id }
    }


    /// 载入一条任务（复用）：语句进页签、连接与库切到定义那一对、页签绑上它。
    ///
    /// 三样一起做是刻意的：只把 SQL 贴回来、不切库，下一次执行就会撞上「目标库与定义不符」，
    /// 而那个拒绝本身是对的 —— 不该让用户先撞一次才知道。
    func loadSQLTask(_ task: SQLTaskDefinition, into tabID: UUID) {
        if let connectionID = task.connectionID,
           connections.contains(where: { $0.id == connectionID }) {
            selectedConnectionID = connectionID
        }
        selectedDatabase = task.targetDatabase
        updateTab(tabID) {
            $0.sql = task.sql
            $0.syntaxCheckMessage = nil
            $0.syntaxCheckFailed = false
            $0.statusMessage = L(.sqlTaskLoadedStatus, task.name)
        }
        boundSQLTaskIDs[tabID] = task.id
    }

    /// 解除绑定：之后这个页签按普通 SQL 执行（安全判定仍照旧走 `ExecutionSafety`）。
    func unbindSQLTask(from tabID: UUID) {
        boundSQLTaskIDs[tabID] = nil
    }

    func deleteSQLTask(_ task: SQLTaskDefinition) async {
        do {
            try await sqlTaskStore.delete(id: task.id)
            boundSQLTaskIDs = boundSQLTaskIDs.filter { $0.value != task.id }
            await loadSQLTasks()
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    // MARK: - 查询文件（打开 / 保存）

    static let noConnectionID = UUID()

    static var textContentTypes: [UTType] {
        var types: [UTType] = [.plainText, .text, .sourceCode]
        if let sql = UTType(filenameExtension: "sql") {
            types.insert(sql, at: 0)
        }
        return types
    }

    // MARK: - 工作区文件监听（实时感知磁盘改动 ⇒ 页签重载）

    /// 工作区文件监听（FSEvents 挂工作区根；来由见 `WorkspaceFileWatcher` 注释）。
    var workspaceWatcher: WorkspaceFileWatcher?
    /// 当前监听挂在哪个根上（换工作区时据此判断要不要重挂）。
    var watchedWorkspaceRoot: String?
    /// 监听日志的节流账（30 秒至多一行，见 `handleDiskChanges`）。
    var watcherLogAt: Date?
    var watcherLogBatches = 0
    /// **磁盘已变、但页签里有未保存改动**的那些页签 —— 界面据此让人决定是否以磁盘为准（**不许悄悄覆盖**）。
    @Published var diskChangedTabIDs: Set<UUID> = []


    /// 监听是不是真的在跑（判据与「监听没起」这类故障的读数口）。
    var isWorkspaceWatching: Bool { workspaceWatcher?.isRunning == true }


    /// **磁盘改动（工作区根之内的一批路径）→ 宿主接出去**。
    ///
    /// 为什么不在 `AppState` 里自己刷树 / 重载文件页签：树归 `WorkspaceStore`、文件页签归
    /// `WorkspaceTabsModel`，两者都不在它手里。原来那句 `WorkspaceStore.shared` 是藏起来的全局，
    /// 页签那句打的是 SQL 页签 ⇒ 真机上文件页签永远不重载（`FR-STD-WS-FS-009` 根因，
    /// 详见 `WorkspaceDiskChangeWiring` 的注释）。接线点在 `DoyahStudioApp`（生产）
    /// 与 `WorkspaceExternalChangeProbeTests`（判据）各一处。
    var onWorkspaceDiskChanges: (([String]) -> Void)?

    /// 磁盘变了一批路径：交给宿主（树 + 文件页签），再处理**数据库那一侧自己的 SQL 页签**。
    func handleDiskChanges(_ paths: [String]) {
        // 真机上「事件到底有没有到」的唯一可观测点（其余症状都长得像"没有改动"）。
        // **但要有节流**：一次编译就是几百批事件，逐批写一行会把 `startup.log` 里真正的
        // 故障行挤没（2026-11-04 实测：IM 那一轮的失败记录就是这么丢的）。
        // 现在 30 秒至多一行，并带上这段时间累积的批数。
        watcherLogBatches += 1
        let now = Date()
        if let last = watcherLogAt {
            if now.timeIntervalSince(last) >= 30 {
                StartupLog.write("工作区监听：收到 \(watcherLogBatches) 批改动（最近一批 \(paths.count) 条，首条=\(paths.first ?? "-")）")
                watcherLogAt = now
                watcherLogBatches = 0
            }
        } else {
            StartupLog.write("工作区监听：收到 \(watcherLogBatches) 批改动（最近一批 \(paths.count) 条，首条=\(paths.first ?? "-")）")
            watcherLogAt = now
            watcherLogBatches = 0
        }
        // 工作区那一侧：树重列 + 文件页签重载（接线见 `WorkspaceDiskChangeWiring`）
        onWorkspaceDiskChanges?(paths)
        // 数据库的 SQL 页签也可能开着一个文件（`AppState.openFile(at:)`）—— 那份列表归
        // `AppState`，只有它知道哪个页签开着这个文件，所以在这一侧自己处理。
        // 路径口径：两侧都先 `realpath` 再比（`FSEvents` 报的是 realpath；Foundation 的
        // `resolvingSymlinksInPath()` 解不掉 `/var` 那条系统链接，2026-11-01 那版"修法"因此是空的）。
        let changed = Set(paths.map(WorkspacePathIdentity.canonical))
        for index in tabs.indices {
            guard let url = tabs[index].fileURL,
                  changed.contains(WorkspacePathIdentity.canonical(url.path)) else { continue }
            reloadTab(at: index, force: false)
        }
    }





    func openFile(at url: URL) {
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            let tab = QueryTab(
                title: url.lastPathComponent,
                sql: text,
                fileURL: url
            )
            tabs.append(tab)
            selectedTabID = tab.id
            statusMessage = url.lastPathComponent
            noteOpenedFileForWatching(url)
        } catch {
            errorMessage = L(.fileOpenFailed, error.localizedDescription)
        }
    }

    /// 保存当前页签：`forceSaveAs` 为 false 时优先写回原文件，否则弹「另存为」。
    func saveCurrentFile(for tabID: UUID, forceSaveAs: Bool) {
        guard let index = tabs.firstIndex(where: { $0.id == tabID }) else { return }

        if !forceSaveAs, let url = tabs[index].fileURL {
            writeFile(tabAt: index, to: url)
            return
        }

        let panel = NSSavePanel()
        panel.allowedContentTypes = Self.textContentTypes
        panel.nameFieldStringValue = tabs[index].fileURL?.lastPathComponent
            ?? "\(tabs[index].title).sql"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        writeFile(tabAt: index, to: url)
    }

    func writeFile(tabAt index: Int, to url: URL) {
        do {
            try tabs[index].sql.write(to: url, atomically: true, encoding: .utf8)
            tabs[index].fileURL = url
            tabs[index].title = url.lastPathComponent
            tabs[index].isDirty = false
            statusMessage = L(.fileSaved, url.lastPathComponent)
        } catch {
            errorMessage = L(.fileSaveFailed, error.localizedDescription)
        }
    }

    /// 「未绑定连接」在服务器下拉里的占位 id。
    static var unboundConnectionID: UUID { noConnectionID }






    /// R-21：把结果区筛出的条件变成 `WHERE` **注入编辑器**（只改文本，**绝不自动执行**）。
    ///
    /// 拿不准就明说而不是硬插：已有 `WHERE`、多条语句、含 UNION 时都不动原语句，
    /// 只给一条提示 —— 悄悄改掉用户的查询比不做更糟。
    func applyClientFilterWhere(_ whereClause: String, for tabID: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == tabID }) else { return }

        switch SQLFilterInjector.inject(whereClause: whereClause, into: tabs[index].sql) {
        case .injected(let newSQL):
            updateSQL(newSQL, for: tabID)
            statusMessage = L(.resultFilterWhereInjected)
        case .alreadyHasWhere:
            statusMessage = L(.resultFilterWhereAlreadyPresent)
        case .unsupported(let reason):
            statusMessage = L(.resultFilterWhereFailed, reason)
        }
    }

    // MARK: - 事务模式（FR-EXEC-15）

    /// 当前选中的查询页签（浏览器页签没有 SQL，不参与事务界面）。
    var activeQueryTab: QueryTab? {
        if let selectedTabID, let tab = tabs.first(where: { $0.id == selectedTabID }) {
            return tab
        }
        return tabs.last
    }

    /// 当前页签所在连接上的事务状态；连接未知时为 nil（界面据此隐藏事务控件）。
    var activeTransactionSession: TransactionSession? {
        guard let tab = activeQueryTab, let key = transactionKey(for: tab) else { return nil }
        return transactionSessions[key] ?? TransactionSession()
    }

    /// 当前页签的事务模式（默认自动提交）。
    var activeTransactionMode: TransactionMode { activeTransactionSession?.mode ?? .autoCommit }

    /// 当前页签的事务阶段。
    var activeTransactionPhase: TransactionPhase { activeTransactionSession?.phase ?? .idle }

    func transactionKey(for tab: QueryTab) -> ServiceKey? {
        guard let connectionID = tab.connectionID,
              let configuration = connections.first(where: { $0.id == connectionID }) else { return nil }
        let database = tab.database?.isEmpty == false ? tab.database! : queryDatabase(for: configuration)
        return ServiceKey(connectionID: connectionID, database: database)
    }

    /// 切换自动提交 / 手工事务。有进行中的事务时**拒绝切回自动提交**（静默提交与静默丢弃都是事故）。
    func setTransactionMode(_ mode: TransactionMode, for tabID: UUID) async {
        guard let tab = tabs.first(where: { $0.id == tabID }),
              let key = transactionKey(for: tab) else { return }

        var session = transactionSessions[key] ?? TransactionSession()
        switch session.setMode(mode) {
        case .refuse(let refusal):
            statusMessage = transactionRefusalMessage(refusal)
        case .nothing, .begin, .commit, .rollback:
            transactionSessions[key] = session
            statusMessage = session.mode.isManual ? L(.transactionModeManual) : L(.transactionModeAuto)
        }
    }

    /// 提交手工事务。
    func commitTransaction(for tabID: UUID) async {
        await performTransactionCommand(for: tabID) { $0.commit() }
    }

    /// 回滚手工事务。
    func rollbackTransaction(for tabID: UUID) async {
        await performTransactionCommand(for: tabID) { $0.rollback() }
    }


    func transactionRefusalMessage(_ refusal: TransactionRefusal) -> String {
        switch refusal {
        case .notInManualMode: return L(.transactionRefusedNotManual)
        case .nothingToDo: return L(.transactionRefusedNothing)
        case .aborted: return L(.transactionRefusedAborted)
        case .hasOpenTransaction: return L(.transactionRefusedOpen)
        }
    }

    /// 切换连接 / 数据库前，把**别处**未提交的事务回滚掉并说明。
    ///
    /// 为什么不是自动提交：未提交的事务在新连接上根本不存在，替用户提交是数据事故；
    /// 回滚 + 明说是唯一可预期的处置。**绝不静默丢弃**。
    func settleTransactions(leaving connectionID: UUID?) {
        for key in Array(transactionSessions.keys) {
            guard var session = transactionSessions[key], session.phase.isOpen else { continue }
            if let connectionID, key.connectionID == connectionID { continue }
            guard session.connectionDidChange() == .rollback else { continue }
            transactionSessions[key] = session
            let service = services[key]
            Task { try? await service?.rollback() }
            statusMessage = L(.transactionRolledBackOnLeave)
        }
    }

    func updateSQL(_ sql: String, for tabID: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        tabs[index].sql = sql
        // 改动 SQL 后，上一次的检查结果不再有效。
        tabs[index].syntaxCheckMessage = nil
        tabs[index].syntaxCheckFailed = false
        // 仅文件页签展示「未保存」标记。
        if tabs[index].fileURL != nil {
            tabs[index].isDirty = true
        }
    }

    /// 服务器端语法检查：对可 EXPLAIN 的语句执行 `EXPLAIN <sql>`。
    /// EXPLAIN 只做解析/规划，不会真正执行 INSERT / UPDATE / DELETE。
    func checkSyntax(for tabID: UUID) async {
        guard let tabIndex = tabs.firstIndex(where: { $0.id == tabID }) else { return }

        guard let configuration = selectedConnection else {
            updateTab(tabID) {
                $0.syntaxCheckFailed = true
                $0.syntaxCheckMessage = L(.stateSelectConnectionFirst)
            }
            return
        }

        let sql = tabs[tabIndex].sql.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sql.isEmpty else {
            updateTab(tabID) {
                $0.syntaxCheckFailed = true
                $0.syntaxCheckMessage = L(.stateSQLEmpty)
            }
            return
        }

        updateTab(tabID) {
            $0.syntaxCheckFailed = false
            $0.syntaxCheckMessage = L(.stateChecking)
        }

        do {
            let targetDatabase = queryDatabase(for: configuration)
            let service = try await ensureService(for: configuration, database: targetDatabase)
            let statements = StatementSplitter(databaseType: configuration.dbType).split(sql)

            var checked = 0
            var skipped = 0
            var failures: [String] = []

            for statement in statements {
                let text = statement.sql.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }

                let firstWord = firstKeyword(in: text)

                guard ["SELECT", "INSERT", "UPDATE", "DELETE", "WITH", "VALUES", "TABLE"].contains(firstWord) else {
                    skipped += 1
                    continue
                }

                do {
                    for try await _ in service.execute("EXPLAIN \(text)", options: .default) {}
                    checked += 1
                } catch {
                    failures.append(L(.stateCheckFailedItem, statement.index + 1, ErrorPresenter.message(for: error)))
                }
            }

            if failures.isEmpty {
                var message = L(.stateCheckPassed, checked)
                if skipped > 0 {
                    message += L(.stateCheckSkipped, skipped)
                }
                updateTab(tabID) {
                    $0.syntaxCheckFailed = false
                    $0.syntaxCheckMessage = message
                }
            } else {
                var message = failures.prefix(3).joined(separator: "\n")
                if failures.count > 3 {
                    message += L(.stateCheckMoreErrors, failures.count - 3)
                }
                updateTab(tabID) {
                    $0.syntaxCheckFailed = true
                    $0.syntaxCheckMessage = message
                }
            }
        } catch {
            let message = ErrorPresenter.message(for: error)
            updateTab(tabID) {
                $0.syntaxCheckFailed = true
                $0.syntaxCheckMessage = message
            }
        }
    }

    /// 记一条**执行回执**（`FR-STD-DB-TASK-003` 的**唯一写入口**）。
    ///
    /// 为什么收成一处：回执有六处出口（成功 / 失败 / 取消 / 安全判定拦下 / 任务定义拦下 / 事务态拦下），
    /// 各写一遍必然有一处漏字段 —— 漏的那一处正是需求 ③ 的否定面（「失败也有回执，不因报错丢失」）。
    ///
    /// 脱敏在 `ExecutionReceipt.init` 里做（原文根本不进那个结构），所以这里照原样传 SQL 与错误原文。
    func recordReceipt(
        for tabID: UUID,
        configuration: ConnectionConfig,
        database: String,
        sql: String,
        scopeTitle: String,
        statementCount: Int,
        outcome: ExecutionOutcome,
        affectedRows: Int?,
        results: ExecutionReceipt.ResultReading,
        executedAt: Date,
        duration: TimeInterval,
        errorText: String?
    ) {
        let receipt = ExecutionReceipt(
            executedAt: executedAt,
            duration: duration,
            connectionName: configuration.name,
            database: database,
            scopeTitle: scopeTitle,
            statementCount: statementCount,
            outcome: outcome,
            affectedRows: affectedRows,
            results: results,
            sql: sql,
            errorText: errorText
        )
        updateTab(tabID) { $0.receiptLog.append(receipt) }
    }



    func selectResult(_ index: Int, for tabID: UUID) {
        guard let tabIndex = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        guard tabs[tabIndex].results.indices.contains(index) else { return }
        tabs[tabIndex].selectedResultIndex = index
    }



    /// 取语句的第一个关键字，跳过前导空白与注释。
    func firstKeyword(in text: String) -> String {
        var remainder = Substring(text)

        while true {
            remainder = remainder.drop(while: { $0.isWhitespace })

            if remainder.hasPrefix("--") {
                guard let newline = remainder.firstIndex(of: "\n") else { return "" }
                remainder = remainder[remainder.index(after: newline)...]
                continue
            }

            if remainder.hasPrefix("/*") {
                guard let end = remainder.range(of: "*/") else { return "" }
                remainder = remainder[end.upperBound...]
                continue
            }

            break
        }

        let word = remainder.prefix(while: { !$0.isWhitespace && $0 != "(" && $0 != ";" })
        return word.uppercased()
    }

    /// 取得（必要时建立）指向指定数据库的连接。
    /// `database` 为空时使用连接配置里的数据库。
    func ensureService(
        for configuration: ConnectionConfig,
        database: String? = nil
    ) async throws -> any DatabaseService {
        let requested = database?.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetDatabase = (requested?.isEmpty == false) ? requested! : configuration.database

        // 探针缝（见属性声明）：走的仍是**同一条收口**——版本照样落进 `serverInfos`
        // （慢查询排行按服务器主版本选列名就靠它），只是不真的建连接。
        if let serviceOverride {
            if serverInfos[configuration.id] == nil || targetDatabase == configuration.database {
                serverInfos[configuration.id] = try await serviceOverride.connect()
            }
            return serviceOverride
        }

        let key = ServiceKey(connectionID: configuration.id, database: targetDatabase)

        if let service = services[key] {
            return service
        }

        // FR-CONN-18：配了 SSH 隧道就先把它拉起来，再把连接指向本机转发端口。
        // **直连路径一行没改** —— 没配隧道的连接走到这里就是个 nil。
        let tunnelEndpoint = try await ensureTunnel(for: configuration)

        // 多个页签 / 多个树节点可能几乎同时触发；复用同一个连接 Task，避免重复建立连接。
        let task: Task<(any DatabaseService, ServerInfo), Error>
        if let existing = connectTasks[key] {
            task = existing
        } else {
            // 口令：**没存也照连**（R-46）。本机 `trust`、`peer`、证书、IAM 这些认证方式本来就
            // 不需要口令，而客户端在连接前无从判断服务端要不要 —— 以前这里"没存口令就直接拒绝"，
            // 代价是这类库在 App 里**永远连不上**（实测：本机 trust 集群报「缺少口令」，`psql` 却连得上）。
            // 空串与"没存"等价：把空口令发出去只会让服务端困惑。
            let storedPassword: String? = (try? secretStore.password(for: configuration.id)) ?? nil
            let password = (storedPassword?.isEmpty == false) ? storedPassword : nil
            // 真被服务端要口令时，把"找过哪些位置"补进诊断 —— 原来那条更有用的信息不能丢。
            let searched = (secretStore as? FileSecretStore).map {
                $0.searchedLocations().map(\.path).joined(separator: "、")
            }

            var derived = SSHTunnelEndpoint.rewrite(configuration, localPort: tunnelEndpoint?.port)
            derived.database = targetDatabase

            let newTask = Task<(any DatabaseService, ServerInfo), Error> {
                let service = DatabaseServiceFactory.make(
                    for: derived,
                    password: password,
                    language: LocalizationManager.shared.effectiveLanguage
                )
                do {
                    let serverInfo = try await service.connect()
                    return (service, serverInfo)
                } catch {
                    guard password == nil, ConnectionFailure.requiresPassword(error) else { throw error }
                    let hint = searched.map { L(.statePasswordSearched, $0) }
                    throw AppError.invalidConfiguration(
                        [L(.stateMissingPassword), hint].compactMap { $0 }.joined(separator: "\n")
                    )
                }
            }
            connectTasks[key] = newTask
            task = newTask
        }

        do {
            let (service, serverInfo) = try await task.value
            services[key] = service
            connectTasks[key] = nil
            serviceLastActivity[key] = Date()
            // 启动 SQL（FR-CONN-17）：只在**新建连接**后执行一次（缓存命中不重跑），
            // 且放在这个唯一收口点 —— 连接别处也建，散着写必漏。
            await runStartupStatements(configuration.startupStatements, for: configuration, on: service)
            // 只有主库（连接配置里的库）刷新 serverInfo，避免浏览其他库时覆盖工具栏显示。
            if serverInfos[configuration.id] == nil || targetDatabase == configuration.database {
                serverInfos[configuration.id] = serverInfo
            }
            return service
        } catch {
            connectTasks[key] = nil
            throw error
        }
    }




    // MARK: - 笔记（DOYAH-01 / 03）

    /// 笔记检索的三种态（队列 L-44）。**为什么要显式分态**：以前界面在内存里过滤，
    /// 「有结果 / 没结果」只有两种可能；改走库之后**走的是哪条路**本身成了用户该知道的事实
    /// （全文检索 / 子串兜底），而「库读不出来」也必须与「没找到」分开 —— 后者是结论，
    /// 前者是失败，混成一个空列表就等于把失败说成了结论。
    enum NoteSearchState: Equatable {
        /// **没有一次库检索发生**：搜索框是空的（显示已加载的列表），或库还不存在（检索不该顺手建库）。
        case idle
        /// 走库的结果 + 这条结果**走的是哪条路**（由 Core 给：全文检索 / 子串兜底）。
        case library(route: NoteDatabase.SearchResult.Route, notes: [Note])
        /// 库读不出来（打开 / 查询失败）：**不假装「没找到」** —— 如实说清原因，列表退回全部笔记。
        case unavailable(failure: String)
    }

    /// 一次库检索的**结果**（成功 / 失败两档）—— 队列 `L-89` ㈡ 第 8 条（键盘快打竞态）。
    ///
    /// 为什么要有这个类型：落地这一步从前写在 `searchNotes()` 的 `do` / `catch` 两处，
    /// **同一个口径抄了两遍**（「结果对应的还是不是搜索框里的词」），改一处漏一处；
    /// 而且「判断到底在不在」这件事**没有任何东西看得见**。收成一个出入参之后，
    /// 落地只有一个出口（`settleNoteSearch(_:for:)`），判断只有一份。
    enum NoteSearchOutcome: Equatable {
        /// 库给了结果（含它走的哪条路）。
        case results(NoteDatabase.SearchResult)
        /// 库没读出来（原因照原样留着，界面上如实说）。
        case failure(String)
    }




    /// 界面上这一屏要显示的笔记（队列 L-44）。
    ///
    /// **检索走库**：搜索框非空时显示的是 `NoteLibrary.search` 给的**库的结果**（库说什么就是什么）；
    /// 空查询不是检索 —— 显示已加载的列表；库读不出来时显示**全部笔记**并在副行如实说明。
    ///
    /// 过滤 + 排序都交给 Core 的 `NotesNavigation.listing`（队列 `L-184` 第二片）：
    /// 范围那份兜底（缺归属 ⇒ 默认笔记本 / 认不出的范围 ⇒ 全部）与排序那份**总序**
    /// （第二关键字 = 标题、第三 = uid）只许有一处 —— 宿主自己拼一遍就会出现
    /// 「列表顺序与判据不一致」这种没人能复现的错。
    var visibleNotes: [Note] {
        switch noteSearchState {
        case .idle, .unavailable:
            return notesNavigation.listing(notes, scope: notesScope, sort: notesSortOrder)
        case .library(_, let results):
            // 检索结果同样过范围：搜索范围那枚开关（当前范围 / 全部笔记本）在这里起作用。
            // **归档条目要能被搜到**（契约 §15.5「归档仍可被检索到」）：搜索面单独放行，
            // 列表面（上面 `.idle` 那一支）仍然把它们挡在默认视图外。
            return notesNavigation.listing(
                results,
                scope: notesScope,
                searchScope: notesSearchScope,
                sort: notesSortOrder,
                includingArchived: true
            )
        }
    }


    /// **中栏那枚「只看收藏」筛选开关的当前值**（队列 `L-184` 第三片）。
    ///
    /// 刻意**不另立一个状态**：左栏的「已收藏」那一行与中栏这枚开关说的是同一件事
    /// （「只看收藏过的」），共用 `notesScope` 一个变量 ⇒ 不可能出现「开关说开着、列表却在看全部」
    /// 这种两处各有一份状态才会有的错（这一族的老毛病：两处各写一遍必分家）。
    var notesFavoriteOnly: Bool { notesScope == .favorites }





    // MARK: - 删除确认框（队列 `L-97` 界面半第二片）

    /// 确认框正文（**唯一生产点**）：按 `ContainerRemovalSummary` 给的形状出句子 ——
    /// 视图不自己拼（拼错一次就是「将影响 0 条笔记」这种与事实相反的交代）。
    var pendingContainerRemovalMessage: String? {
        guard let request = pendingContainerRemoval else { return nil }
        switch request.summary {
        case .empty:
            return L(.notesRemoveSummaryEmpty)
        case .notes(let noteCount):
            return L(.notesRemoveSummaryNotes, noteCount)
        case .notebooks(let notebookCount):
            return L(.notesRemoveSummaryNotebooks, notebookCount)
        case .notebooksAndNotes(let notebookCount, let noteCount):
            return L(.notesRemoveSummaryBoth, notebookCount, noteCount)
        }
    }

    /// 树上点了「删除」：从库里**现算**处置计划，然后把它挂到界面上（确认框据此弹）。
    ///
    /// 默认容器 / 认不出的 uid ⇒ 计划是 `nil` ⇒ 只给一句「默认容器删不掉」的人话，**不弹框** ——
    /// 弹一个「要删除吗」再告诉你不能删，是把两种事实混成一件（用户会以为点了确定就删了）。
    func requestContainerRemoval(kind: NotebookContainerKind, uid: String, name: String) {
        Task {
            do {
                let library = NoteLibrary.defaultLibrary()
                let plan: ContainerRemovalPlan?
                if kind == .notebook {
                    plan = try await library.removalPlan(forNotebook: uid)
                } else {
                    plan = try await library.removalPlan(forShelf: uid)
                }
                guard let plan else {
                    pendingContainerRemoval = nil
                    statusMessage = L(ContainerRemovalPrompt.notAllowedKey, name)
                    return
                }
                pendingContainerRemoval = ContainerRemovalPrompt.request(plan: plan, containerName: name)
            } catch {
                pendingContainerRemoval = nil
                errorMessage = ErrorPresenter.message(for: error)
            }
        }
    }


    /// 用户在确认框里选了某个动作：按它对应的档位落库，然后**重新读一次库**。
    ///
    /// 「取消」不落库（`action.policy == nil`）。落库走 `NoteLibrary.removeNotebook / removeShelf`，
    /// 计划在那一次调用里**重算**再落 —— 确认框上的数字与真正动手之间隔着一次点击，中间库可能
    /// 已经变了，按过期的影响面删除，删掉的东西就不是用户确认过的那个了。
    func resolveContainerRemoval(_ action: ContainerRemovalAction) {
        guard let request = pendingContainerRemoval, let policy = action.policy else {
            // 取消：什么都没发生（连重新读库都不必）。
            pendingContainerRemoval = nil
            return
        }
        Task {
            do {
                let library = NoteLibrary.defaultLibrary()
                // **撤销快照先拍**（`FR-NTS-NOTE-ORG-001` ②）：笔记本删掉之后 uid 就查不回来了，
                // 撤销要按「原来那三样」把它建回去，所以名字 / 所属架 / 排序位必须在删之前读。
                let notebookSnapshot: NotebookUndoSnapshot? = request.kind == .notebook
                    ? notesNavigation.directory.notebook(uid: request.id).map {
                        NotebookUndoSnapshot(
                            uid: $0.uid, name: $0.name, shelfUid: $0.shelfUid, sortOrder: $0.sortOrder
                        )
                    }
                    : nil
                var removedNoteIDs: [String] = []
                if request.kind == .notebook {
                    let plan = try await library.removeNotebook(uid: request.id, policy: policy, at: Date())
                    removedNoteIDs = plan?.deletedNoteIDs ?? []
                } else {
                    let plan = try await library.removeShelf(uid: request.id, policy: policy, at: Date())
                    removedNoteIDs = plan?.deletedNoteIDs ?? []
                }
                pendingContainerRemoval = nil
                // 撤销快照：连带删掉的笔记（进回收站的）+ 被删的那个笔记本（若有）。
                let removed = removedNoteIDs.compactMap { UUID(uuidString: $0) }
                lastNoteOrganizeUndo = (removed.isEmpty && notebookSnapshot == nil)
                    ? nil
                    : NoteOrganizeUndo(kind: .delete, noteIDs: removed, removedNotebook: notebookSnapshot)
                // 删完重读：树、条数、列表、当前范围的归一（被删的范围回落「全部」）都在这一条路上。
                await reloadNotes()
            } catch {
                pendingContainerRemoval = nil
                errorMessage = ErrorPresenter.message(for: error)
            }
        }
    }

    /// 跨笔记本的列表行里，这一条属于哪个笔记本（队列 `L-97` ⑤「跨笔记本结果显示所属笔记本」）。
    /// 只在**真的跨了**的时候显示：① 当前范围本身就是跨笔记本的（标签 / 最近 / 全部）；
    /// ② 或者搜「全部笔记本」且当前不是「全部」范围。两条都收在 Core 的 `isCrossNotebook` 里
    /// （视图不许自己 `switch` 范围 —— 两处各写一遍必分家）。否则每一行都挂同一个名字，那是噪音不是信息。
    var showsNotebookInNoteRow: Bool {
        if notesScope.isCrossNotebook { return notesScope != .all || notesSearchScope == .all }
        return notesSearchScope == .all
    }


    /// 副行那一句如实话（`nil` = 这一屏没什么要补充的）。
    ///
    /// 文案键由 Core 的 `NoteSearchDisclosure` 给（路线 → 键是一处可单测的映射），
    /// 界面只负责显示 —— 「哪条路要不要交代」不该由视图各自判断。
    var noteSearchHint: String? {
        switch noteSearchState {
        case .idle:
            return nil
        case .library(let route, _):
            return NoteSearchDisclosure.key(for: route).map { L($0) }
        case .unavailable(let failure):
            return L(.noteSearchUnavailable, failure)
        }
    }


    /// **查一次库并把结果落到唯一出口**（队列 `L-89` ㈡ 第 8 条）。
    ///
    /// 词是**参数**：这一步不再读搜索框 —— 一次检索属于哪个词由调用方定，
    /// 半路上搜索框变成别的词也改不了这一次的归属。于是「迟到」这件事只可能发生在
    /// 落地那一刻，而落地只有一个出口（`settleNoteSearch`，判断也在那里）。
    func runSearch(_ trimmed: String, for query: String) async {
        do {
            // **界面检索的唯一生产点**（门禁锚点，见 `Scripts/note-search-route.json`）：
            // 结果与「走的哪条路」都从库里来 —— 界面不再拿已加载的列表自己过滤。
            let result = try await NoteLibrary.defaultLibrary().search(trimmed)
            // 打字比查库快：这一次的结果对应的已经不是搜索框里的词 ⇒ 丢掉，
            // 别用旧结果覆盖新的（同时 `NotesListView` 的 `.task(id:)` 会取消上一次任务）。
            // 判断在**唯一落地出口**里 —— 与下面 catch 那一支同一个出口。
            settleNoteSearch(.results(result), for: query)
        } catch {
            settleNoteSearch(.failure(String(describing: error)), for: query)
        }
    }

    /// 最近更新在前（同一时刻按标题定序）—— **已搬进 Core**（队列 `L-184` 第二片）：
    /// 中栏排序条之后这条口径是 `NotesSortOrder.updatedDesc` 那一档（并且多了第三关键字 `uid`，
    /// 标题重名时次序仍然确定）。宿主层不再自己排一遍。

    // MARK: - 笔记历史版本 / 私密（v0.4.0 · `FR-NTS-NOTE-VERSION-001` / `FR-NTS-NOTE-PRIVACY-001`）

    /// 当前编辑面那一条的历史版本（**最新在前**；每版带时间与摘要）。
    @Published var noteVersions: [NoteVersionEntry] = []
    @Published var isNoteVersionsPresented = false
    /// 「私密」那一栏的门牌（**无正文**）：列表里只显示标题，点开要二次验证。
    @Published var notePrivateSummaries: [NoteDatabase.PrivateNoteSummary] = []
    /// 撤私密的二次确认（判据③：**不是默认动作**，要人按一次）。
    @Published var isUnprivateConfirmPresented = false
    /// 编辑面上有没有一条真笔记（工具条那两枚入口的灰亮判据；`noteBeingEdited` 本身是私有的，
    /// 视图不许伸手进去读它 —— 一处判断出了两层就迟早分家）。
    var noteEditorHasNote: Bool { noteBeingEdited != nil }

    /// 编辑面上这一条**现在是不是私密**（工具条那枚锁的形态读它；列表里看不到私密条目，
    /// 所以不能拿 `notes` 数组反推）。
    @Published internal(set) var noteEditorIsPrivate = false

    // MARK: - 快速捕获（v0.4.0 · `FR-NTS-NOTE-CAPTURE-001`）

    /// 捕获面的状态（判据①）：`begin()` 之后立刻可输入 —— 不选笔记本、不选标签、不选模板。
    @Published var quickCapture = QuickCaptureSession()
    /// 全局快捷键（⌥⌘N）。组合被别人占住时**不静默**：结果留在 `quickCaptureHotKeyOutcome` 里。
    var quickCaptureHotKey: QuickCaptureHotKey?
    @Published internal(set) var quickCaptureHotKeyOutcome: QuickCaptureHotKey.Outcome?

    /// 装全局快捷键（**幂等**：每建一次窗都会调一次，重复注册会变成「一次按键弹两个面」）。
    func startQuickCaptureHotKey() {
        guard quickCaptureHotKey == nil else { return }
        let hotKey = QuickCaptureHotKey(backend: CarbonQuickCaptureHotKeyBackend())
        quickCaptureHotKey = hotKey
        quickCaptureHotKeyOutcome = hotKey.start { [weak self] in
            Task { @MainActor [weak self] in self?.beginQuickCapture() }
        }
    }

    /// **一个动作**：快捷键 / 命令面板 → 捕获面出现，焦点直接进正文框。
    func beginQuickCapture() {
        quickCapture.begin()
    }


    /// 存下这一条：**只写本地库**（判据② —— 捕获路径里没有网络调用），存完刷新列表。
    func commitQuickCapture() async {
        do {
            let note = try await QuickCapture.commit(
                body: quickCapture.body,
                fallbackTitle: L(.notesQuickCaptureUntitled),
                into: NoteLibrary.defaultLibrary()
            )
            quickCapture.end()
            await reloadNotes()
            selectedNoteIDs = [note.id]
            statusMessage = L(.notesQuickCaptured, note.title)
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }




    func applyPrivacy(id: UUID, _ isPrivate: Bool, confirmed: Bool) async {
        do {
            let outcome = try await NoteLibrary.defaultLibrary().setPrivate(id: id, isPrivate, confirmed: confirmed)
            switch outcome {
            case .confirmationRequired:
                isUnprivateConfirmPresented = true
            case .changed(let rows):
                if rows == 0 { statusMessage = L(.notesNoteMissing) }
                noteEditorIsPrivate = isPrivate
                statusMessage = isPrivate ? L(.notesPrivateOn) : L(.notesPrivateOff)
                // 重读列表 + 私密门牌：标私密之后它从中栏消失、在「私密」那一栏出现（同一份库）。
                await reloadNotes()
            }
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }





    // MARK: - 冲突留两版（`FR-NTS-NOTE-SYNC-002` ①–④ · 人这一侧）

    /// 本机同步状态文件里留着的冲突副本（**判负的那一版**）。
    ///
    /// 为什么从状态文件现读、而不是从 `CloudSyncService`：留底是**本地事实**，没有账号也该看得见
    /// （登录过期后「我那条被覆盖的版本在哪」不该跟着消失）。
    @Published internal(set) var syncConflicts: [CloudConflictCopy] = []
    /// 冲突面（两版并排）是否浮出来。
    @Published var isSyncConflictsPresented = false

    /// 冲突面用的展示数据：两版都带来源设备与时间（判据②）。
    var syncConflictPresentations: [SyncConflictPresentation] {
        syncConflicts.map {
            SyncConflictResolver.presentation(of: $0, untitledFallback: L(.notesUntitled))
        }
    }

    /// 从状态文件现读一遍（**不碰网络、不需要登录**）。
    func refreshSyncConflicts() {
        syncConflicts = (try? FileCloudSyncStateStore().load().conflicts) ?? []
    }

    /// 判据① 的「可打开」：落败版正文（`NoteBody` 解得出来就投影，解不出来原样给）。
    func conflictLosingText(_ copy: CloudConflictCopy) -> String {
        SyncConflictResolver.text(ofPayload: copy.losing.payload)
    }


    /// 判据③④ 的「以我这版为准」——**人按的这一下**：写成这条笔记的新版本（`rev = 两版最大 + 1`），
    /// 记一版历史（`reason == .conflict` ⇒ 可用版本历史回退），再把副本销账。
    ///
    /// 名字里带「HumanChoice」的那条 Core 入口只从这里调用（`Tests/NoteSyncConflictResolutionTests`
    /// 的源树判据钉住「自动路径零引用」）。
    func keepConflictLosingVersion(_ copy: CloudConflictCopy) async {
        let payload = SyncConflictResolver.newNotePayload(from: copy, untitledFallback: L(.notesUntitled))
        let service = try? cloudSync()
        let record = SyncConflictResolver.keepLosingVersionAsHumanChoice(
            copy,
            currentRevision: service?.revision(for: copy.uid),
            deviceId: service?.deviceId ?? CloudSyncState.defaultDeviceId(),
            at: Date()
        )
        guard let noteID = UUID(uuidString: copy.uid) else {
            // `uid` 不是本机 UUID 形状（别端造的 id）：不硬塞进一个错的 id，改成「另存一条新笔记」。
            await saveConflictCopyAsNote(copy)
            return
        }
        do {
            _ = try await NoteLibrary.defaultLibrary().save(
                NoteDraft(
                    title: payload.title,
                    body: payload.body,
                    source: SyncConflictResolver.source(for: copy)
                ),
                spans: payload.spans,
                id: noteID,
                reason: .conflict
            )
            await reloadNotes()
            noteBeingEdited = noteID
            resolveConflictCopy(copy, newRevision: record.rev)
            refreshSyncConflicts()
            // 这一版也欠云端一次：入队 + 立刻试上行（断网只留队，不打扰）。
            await enqueueCloudSync(uid: copy.uid)
            statusMessage = L(.notesSyncConflictKeptMine, payload.title)
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }



    /// 打开「账户与同步…」面板（片 `云F` · 契约 §6.4「账号与同步界面（最小集）」）。
    ///
    /// 一扇门、一个写入口：菜单项（`DoyahStudioCommands`）与将来的活动栏入口都只许调它 ——
    /// 「面板开没开」这件事在 `AppState` 里只有一个 `@Published`（`isAccountSyncPresented`）。
    func showAccountSync() {
        isAccountSyncPresented = true
    }






    /// 把读回来的权威源装上（守卫见 `loadEditorSpans`）。正文一并按它投影一次 —— 两列重新对齐
    /// （库里那份 `body` 本来就是这棵树的投影，正常这一句一个字节都不改）。
    func applyLoadedSpans(_ spans: [NoteSpan], id: UUID) {
        guard noteBeingEdited == id, !noteEditorDirty else { return }
        isLoadingNoteEditor = true
        noteEditorSpans = spans
        let projected = NoteBodyProjection.markdown(from: spans)
        if noteEditorBody != projected { noteEditorBody = projected }
        isLoadingNoteEditor = false
    }


    // MARK: - 附件（`FR-NTS-NOTE-ATTACH-001`）




    /// 一条附件**文件还在不在**（界面那枚缺失标记读它；判定处仍是 `NoteAttachmentStore.isMissing`）。
    func attachmentIsMissing(_ attachment: NoteAttachment) -> Bool {
        missingNoteAttachments.contains { $0.id == attachment.id }
    }

    /// **插入图片 / 文件**（判据①：一次动作；原文件按字节原样收进来，不压缩不改写）。
    ///
    /// 新建态（还没落库）先按正常保存路把这一条写下去再挂 —— 否则附件没有可挂的笔记 id。
    /// 为空（没东西可挂）时**不弹文件选择框**、给一句人话（`notesAttachNothingToAttachTo`）。
    func attachFiles(at urls: [URL]) async {
        guard notesEnabled else {
            statusMessage = L(.licenseNotesNotIncluded)
            return
        }
        guard !urls.isEmpty else { return }
        var target = noteBeingEdited
        if target == nil {
            guard noteEditorHasContent else {
                statusMessage = L(.notesAttachNothingToAttachTo)
                return
            }
            guard await writeNoteEditor(snapshot: noteEditorSnapshot(), automatic: false) else { return }
            target = noteBeingEdited
        }
        guard let noteID = target else {
            statusMessage = L(.notesAttachNothingToAttachTo)
            return
        }
        let store = NoteLibrary.defaultLibrary()
        var attached: Int = 0
        var failure: Error?
        for url in urls {
            do {
                _ = try await store.attach(fileAt: url, to: noteID)
                attached += 1
            } catch {
                // 一份失败不拦其余（拖进来三份、坏了一份，另外两份照挂），但**不静默**。
                failure = failure ?? error
            }
        }
        await refreshNoteAttachments(id: noteID)
        if let failure {
            statusMessage = L(.notesAttachFailed, String(describing: failure))
        } else if attached > 0 {
            statusMessage = L(.notesAttached, Int(attached))
        }
    }

    /// 删笔记确认框里那句正文要带上的附件条数（判据③：先说清「有 N 个附件」再让人按删除）。
    var pendingNoteRemovalAttachmentCount: Int {
        guard let request = pendingNoteRemoval else { return 0 }
        let ids: [UUID]
        if case .notes(let targets) = request.target {
            ids = targets
        } else {
            ids = []
        }
        return ids.reduce(0) { total, id in
            total + (noteAttachmentsForDeletion[id]?.count ?? 0)
        }
    }

    /// 确认框挂出来之前先读各条的附件条数（`requestNoteRemoval` 里同步填不了 —— 库是 actor）。
    /// 只存条数，不存内容：这一格只用来拼那句话。
    @Published var noteAttachmentsForDeletion: [UUID: [NoteAttachment]] = [:]

    func loadAttachmentsForPendingRemoval() async {
        guard let request = pendingNoteRemoval, case .notes(let ids) = request.target else {
            noteAttachmentsForDeletion = [:]
            return
        }
        var counts: [UUID: [NoteAttachment]] = [:]
        let store = NoteLibrary.defaultLibrary()
        for id in ids {
            counts[id] = (try? await store.attachments(of: id)) ?? []
        }
        noteAttachmentsForDeletion = counts
    }

    /// **保留附件文件**（判据③的「另行确认」里那一条「不删」的出口）。
    func keepPendingAttachmentFiles() {
        pendingAttachmentCleanup = []
        isAttachmentCleanupPresented = false
    }

    /// **一起删掉附件文件**（判据③的另一个出口：人按了「一起删掉」才动文件）。
    func deletePendingAttachmentFiles() async {
        let files = pendingAttachmentCleanup
        pendingAttachmentCleanup = []
        isAttachmentCleanupPresented = false
        guard !files.isEmpty else { return }
        do {
            let removed: Int = try await NoteLibrary.defaultLibrary().deleteAttachmentFiles(files)
            statusMessage = L(.notesAttachmentFilesDeleted, Int(removed))
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    /// span 树 → 落库那份 JSON（`NoteBody` 的编解码面 = 交换面，**不另起一套序列化**）。
    ///
    /// **canonical（片 `云-编码canonical`）**：编码配置由 `NoteBodyCanonical.encoder()` **一处**给出
    /// （键按字典序 / 紧凑 / `/` 不转义）—— 修掉 `云E` 实测的「跨进程字节不稳」（默认 `JSONEncoder()`
    /// 的键序不保序：同一份正文两次运行给出不同字节）。**为什么不在这一行就地 `JSONEncoder()`**：
    /// 那样写入口、单测、探针就是三份配置，同一件事三套口径 —— 与「不另起一套序列化」相反。
    static func encodedSpans(_ spans: [NoteSpan]) throws -> String {
        try NoteBodyCanonical.json(NoteBody(spans: spans))
    }

    /// 落库那份 JSON → span 树（读不回来 ⇒ `nil`：不猜、也不静默当成空树）。
    static func decodedSpans(_ json: String) -> [NoteSpan]? {
        guard let body = try? JSONDecoder().decode(NoteBody.self, from: Data(json.utf8)) else { return nil }
        return body.spans
    }


    func edit(_ note: Note) {
        // **切走即存**（片 `N2-4`）：换一条之前先把手上这条的改动落下去 ——
        // 否则「编辑完直接点开另一条」这几秒里敲的字全丢（验收判据①/②）。
        flushNoteAutosave()
        loadEditorContent(note)
        // 「改」入口（左区顶部那枚铅笔，`NotesPanel.crudEntries`）⇒ 正文可编辑。
        // **列表行的双击也走这里**（片 `N2-3b`）：那一刻手上有一条笔记 ⇒ 内容与模式一起给。
        // 单击进的是**预览**（见 `handleNoteRowClick`）。
        editorMode = .edit
    }


    /// 「编辑器里到底有没有可保存的内容」（队列 **L-50**）。
    ///
    /// **唯一出处**：`NotesEditorView` 的「保存」按钮那一个 `.disabled` 与 `saveNoteFromEditor()`
    /// 的这一句守卫**必须是同一条判断**。从前两处各写一遍、视图那侧干脆没写 ⇒ 标题与正文都空时
    /// 「保存」满色可点，点下去静默 `return`（屏幕上什么都不发生、也没有一句解释 —— 用户会以为按钮坏了）。
    ///
    /// 口径 = **灰着**（取三者中最贴合产品现状的一档）：① 同一个动作族里已有的先例 ——
    /// `SaveQuerySheet` 的「保存」在空名字时就是 `.disabled(trimmedName.isEmpty)`；
    /// ② 外发日志的「清空」也是灰着（`.disabled(appState.egressEntries.isEmpty)`）；
    /// ③ 而「导出」的「可点 + 给一句理由」（`egressExportEmpty`）是**有意为之的例外**，不是缺陷。
    /// 判据逐条对账见 `Scripts/check-empty-action-buttons.py`（改口径要同时动台账与视图，不许半改）。
    var noteEditorHasContent: Bool {
        !noteEditorTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !noteEditorBody.isEmpty
    }


    // MARK: - 导出与迁移（`FR-NTS-NOTE-EXPORT-001`）






    // MARK: - 自动保存（片 `N2-4` · 停顿即存 + 切走即存）










    // MARK: - 云同步触发点（片 `云D` · 上行 `IR-16` / 增量下拉 `IR-15` / 断网重试 `IR-21`）

    /// 上一次云同步的读数（**只留读数**，本片不新画界面）。
    internal(set) var lastCloudSyncReport: CloudSyncService.FlushReport?

    /// 缓存的同步服务（按登录账号 `sub` 换一次）。**网络调用仍只落在 `Core/NoteSync/`** ——
    /// 这里只是装配缝（与 `AccountFlowModel.liveClient()` 同一条纪律：界面这一层不碰 `URLSession`）。
    var cloudSyncService: CloudSyncService?
    var cloudSyncSubject: String?

    /// 写库成功之后的**触发点**：入队 + 立刻尝试上行。
    ///
    /// 三条口径：
    ///   · **开关默认关**（`S3`）：`CloudSyncPreference.isEnabled()` 为假 ⇒ 一个字都不发；
    ///   · **没登录就没有云同步**（`S1`/`S2` 的前提是账号）：本机钥匙串里没有会话 ⇒ 直接让路；
    ///   · **失败不打扰保存**（笔记已在本地库 = 唯一事实源）：断网只让这一条留在队列里（`IR-21`），
    ///     不写用户可见错误面 —— 本片不新画同步界面。
    func enqueueCloudSync(
        uid: String,
        operation: SyncOperation = .upsert,
        family: SyncFamily = .note
    ) async {
        guard CloudSyncPreference.isEnabled() else { return }
        do {
            let service = try cloudSync()
            let report: CloudSyncService.FlushReport?
            switch family {
            case .note:
                report = await service.enqueueAndPush(
                    uid: uid, operation: operation, source: NoteLibraryCloudSource()
                )
            case .todo:
                // 待办：**同一个服务、同一个队列、同一份退避**，只是多给一个现取源
                // （`TodoLibraryCloudSource` 读同一个库文件）。
                report = await service.enqueueAndPush(
                    uid: uid,
                    operation: operation,
                    source: NoteLibraryCloudSource(),
                    family: .todo,
                    todoSource: TodoLibraryCloudSource()
                )
            }
            lastCloudSyncReport = report
        } catch {
            // 装配不起来（没会话 / 状态文件坏）：同步这一侧静默让路，保存照常成功。
        }
    }

    /// 懒装配同步服务：会话在钥匙串里（`云C`）⇒ 取当前 `access_token` 作数据面认证头；
    /// 换账号（`sub` 变了）就重建一次，免得把上一个账号的令牌带过去。
    func cloudSync() throws -> CloudSyncService {
        let client = AccountFlowModel.liveClient()
        guard let session = (try? client.currentSession()) ?? nil else {
            throw CloudSyncError.notAuthenticated
        }
        if let cached = cloudSyncService, cloudSyncSubject == session.subject { return cached }
        let service = try CloudSyncService.live(
            environmentID: AccountFlowModel.environmentID,
            tokenProvider: {
                guard let token = (try? client.currentSession()) ?? nil else {
                    throw CloudSyncError.notAuthenticated
                }
                return token.accessToken
            },
            // 契约 §3.4.8 / §6.3：到期前 60 秒先续期；业务面 401 也走同一条续期（`CloudSyncService.send`）。
            // 刷新令牌本身失效时 `refresh()` 抛错 ⇒ 服务转成 `notAuthenticated`，界面提示「需要重新登录」。
            tokenRefresher: {
                try client.refresh().accessToken
            },
            tokenExpiring: {
                guard let session = (try? client.currentSession()) ?? nil else { return true }
                return session.isExpired(leeway: 60)
            }
        )
        cloudSyncService = service
        cloudSyncSubject = session.subject
        return service
    }


    // MARK: - 回收站（`FR-NTS-NOTE-TRASH-001`）
    // 状态与转移已搬到 `App/Features/Notes/NoteTrashStore.swift`（分层：功能自己持有状态）。
    // 宿主这边只留 `noteTrash` 一个引用 —— 需要那 7 个动作的地方写 `noteTrash.xxx`。

    // MARK: - 归档（`FR-NTS-NOTE-ORG-001` ③）

    /// 左栏「归档」那一行的数字（与列表同一个判断：`Note.isArchived`）。
    var archivedNoteCount: Int { notes.filter { $0.isArchived }.count }



    // MARK: - 一步可撤销（契约 §15.5「整理类操作可整体撤销」）


    // MARK: - 待办（队列 `L-100` 界面半第一片 · 清单屏）




    /// 清单那一族共用的**参照窗口**（今天零点 / 明天零点 / 下周一零点）。
    ///
    /// 分工：**App 层可以读系统时钟**（它就是端侧），**边界换算仍只有 `TodoWindow.of` 一处**
    /// （Core 里不读时钟，与提醒 / 日历同一条纪律）。端侧只提供「今天这个日历日 + 时区偏移」两样，
    /// 与对侧 `NotesViewModel.todoWindow()` 同口径。
    var todoWindow: TodoWindow {
        let now = Date()
        let offset = todoZoneOffsetMillis
        let today = ReminderSchedule.dateOfEpoch(
            epochMillis: Int(now.timeIntervalSince1970 * 1000),
            zoneOffsetMillis: offset
        )
        return TodoWindow.of(today: today, zoneOffsetMillis: offset)
    }

    /// 端侧**唯一**的时区偏移读数处（清单窗口 / 提醒 / 日历都从它拿）。
    ///
    /// 为什么抽出来：提醒的「提前 1 小时」与清单的「今天」必须是**同一把尺** —— 两处各读一次
    /// 系统时区，在换时区 / 夏令时那一会儿就会各自算出一个不同的日子，而两个功能各自的用例
    /// 都会是绿的（这正是「同一个数在不同文件里各算一遍」那一族）。
    var todoZoneOffsetMillis: Int {
        TimeZone.current.secondsFromGMT(for: Date()) * 1000
    }


    // MARK: - 五列就地改（`FR-NTS-TODO-LIST-002` 判据①：五列都显示且可改）

    /// 正在就地改的那一行（`nil` = 没有一行在改）。
    /// **一行只一个**：两行同时在改就有两份草稿、两条写路，判据①「同一次写入」在形状上就不成立。
    @Published var todoInlineEditingID: UUID?
    @Published var todoInlineTitle = ""
    @Published var todoInlineHasDue = false
    @Published var todoInlineDueAt = Date()
    @Published var todoInlinePriority: TodoPriority = .normal
    @Published var todoInlineTags = ""





    // MARK: - 删除可撤销（`FR-NTS-TODO-LIST-002` 判据③）

    /// 删掉的那一条的完整快照（删前抓；撤销时原样写回）。
    /// 只留**最近一次**：需求给的是「当场的那个撤销」，不是回收站（理由见 `TodoRemovalUndo`）。
    @Published var todoUndoRemoval: TodoRemovalUndo?


    // MARK: - 待办「重复」那一格（`FR-NTS-TODO-LIST-001` 判据①的第四个字段）

    /// 编辑器当前落在哪一档（回显用；`nil` 规则 ⇒ `.none`）。
    var todoEditorRepeatMode: TodoRepeatMode { todoEditorRepeat?.mode ?? .none }






    /// **右栏那一屏的只读详情**（`nil` = 不画详情 ⇒ 画编辑器）。
    ///
    /// 三件事一起回答，所以收在一处（散在视图里就会出现「编辑态与详情态同时成立」这种自相矛盾的屏）：
    /// ① 在编辑 ⇒ 不给详情（编辑器优先，`edit(_:)` 已经把这一格清掉了）；
    /// ② 那一格为空 ⇒ 不给详情；
    /// ③ 详情那一条**必须还在库里**（被删掉的 id ⇒ 退回编辑器那一屏，而不是画一条已经不存在的任务）。
    var todoDetailTodo: Todo? {
        guard todoBeingEdited == nil, let id = todoDetailID else { return nil }
        return todos.first { $0.id == id }
    }

    func edit(_ todo: Todo) {
        // 进编辑器 = 与「只读详情」互斥（右栏只画得下一样）。
        todoDetailID = nil
        todoBeingEdited = todo.id
        todoEditorTitle = todo.title
        todoEditorHasDue = todo.dueAt != nil
        todoEditorDueAt = todo.dueAt ?? Date()
        todoEditorPriority = todo.priority
        todoEditorTags = todo.tags.joined(separator: " ")
        todoEditorRepeat = todo.repeatRule
        todoEditorNote = todo.note
        // 档位回显（界面入口半）：这条任务已经挂着提醒 ⇒ 档位选择器落在**它那一档**上
        // （重算不出来 = 那条规则不是四个档位之一 ⇒ 回落默认档，但那条规则照样照实显示）。
        let existing = todoReminders[todo.id]?.spec
        todoReminderPreset = existing.flatMap {
            ReminderPresentation.preset(of: $0, dueAt: todo.dueAt, zoneOffsetMillis: todoZoneOffsetMillis)
        } ?? ReminderPreset.presetDefault
    }

    /// 正在编辑哪一条（`nil` = 新建）。视图据此决定「删除」这枚按钮画不画。
    var todoEditingID: UUID? { todoBeingEdited }

    /// 「编辑器里到底有没有可保存的内容」—— 与 `noteEditorHasContent` **同一条形状**（`L-50`）：
    /// 视图那枚「保存」的灰着与 `saveTodoFromEditor()` 的第一句内容守卫读**同一句**
    /// （两处各写一遍必然分家：一边灰着、一边还能点进去）。
    var todoEditorHasContent: Bool {
        !todoEditorTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }





    // MARK: - 任务 ↔ 笔记的转化（`FR-NTS-TODO-LINK-001` · 概设 §15.14）

    /// 库里的全部链接（界面一次读齐 —— 「对方还在不在」靠它与 `notes` / `todos` 现算）。
    /// **判据⑤ 的前提**：链接行不随对象级联删，所以对象没了这一行还在，快照就还在。
    @Published var todoNoteLinks: [TodoNoteLink] = []


    /// 正文区当前这一条（**没有 id 的草稿不算**：链接要给两端各一个 id）。
    var linkingNote: Note? {
        guard let id = noteBeingEdited else { return nil }
        return notes.first { $0.id == id }
    }

    /// 一条笔记看到的关联行（判据②「双方详情都能看到」的笔记侧）。
    func linkReadings(forNote id: UUID) -> [TodoLinkReading] {
        let live = Set(todos.map(\.id))
        return todoNoteLinks
            .filter { $0.noteID == id }
            .map { TodoLinkFactory.reading(of: $0, viewer: .note, counterpartExists: live.contains($0.todoID)) }
    }

    /// 一条任务看到的关联行（任务侧）。
    func linkReadings(forTodo id: UUID) -> [TodoLinkReading] {
        let live = Set(notes.map(\.id))
        return todoNoteLinks
            .filter { $0.todoID == id }
            .map { TodoLinkFactory.reading(of: $0, viewer: .todo, counterpartExists: live.contains($0.noteID)) }
    }

    /// 正文区那一屏要画的那几行（视图不自己 filter）。
    var linkReadingsForCurrentNote: [TodoLinkReading] {
        guard let note = linkingNote else { return [] }
        return linkReadings(forNote: note.id)
    }



    /// **撤销**（判据③）：删掉**这次生成的那一个**，再销掉链接；源头一个字不动。
    /// 两次删除分开做，任一步失败都如实说 —— 不做「删了一半也算成功」。
    func undoConversion(linkID: UUID) async {
        guard let link = todoNoteLinks.first(where: { $0.id == linkID }) else {
            statusMessage = L(.todoLinkMissingObject)
            return
        }
        do {
            let library = NoteLibrary.defaultLibrary()
            switch TodoLinkFactory.undoTarget(of: link) {
            case .todo(let id):
                try await library.deleteTodo(id: id)
                if let pending = todoReminders[id] { await reminderDeliverer.cancel(id: pending.id) }
                await reloadTodos()
                await reloadReminders()
            case .note(let id):
                _ = try await library.delete(id: id, at: Date())
                await reloadNotes()
            }
            _ = try await library.deleteLink(id: link.id)
            await reloadTodoLinks()
            statusMessage = L(.todoLinkUndoneStatus)
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    /// **跳转**（判据②「可直接跳到对方」）：按对方是哪一面换屏 + 打开那一条。
    /// 对方已被删 ⇒ 如实说一句（不假装跳过去）。
    func openLinkedCounterpart(_ reading: TodoLinkReading) {
        if reading.counterpartMissing {
            statusMessage = L(.todoLinkMissingObject)
            return
        }
        switch reading.counterpart {
        case .todo:
            notesModule = .todos
            todoBeingEdited = nil
            todoDetailID = reading.counterpartID
        case .note:
            guard let note = notes.first(where: { $0.id == reading.counterpartID }) else {
                statusMessage = L(.todoLinkMissingObject)
                return
            }
            notesModule = .notes
            flushNoteAutosave()
            handleNoteRowClick(note, modifiers: [])
        }
    }

    // MARK: - 单条删除的确认（人类主人令 `T-20261007-079` ② / `T-20261007-081`）




    /// 确认框标题（**唯一生产点**）：单条写明名字，多选写「删除」（条数放到正文那句里）。
    /// 视图不自己拼句子 —— 拼错一次就是「要删除「」吗？」这种与事实相反的交代。
    var pendingNoteRemovalTitle: String? {
        guard let request = pendingNoteRemoval else { return nil }
        if case .notes = request.target, request.target.isMultipleNotes {
            return L(.notesDelete)
        }
        return L(.notesRemoveConfirmTitle, request.subject)
    }

    /// 确认框正文（多选才写条数；单条的名字已经在标题里了）。
    ///
    /// **附件那一句也要在这里说**（`FR-NTS-NOTE-ATTACH-001` 判据③）：删笔记只删索引、不动文件 ——
    /// 不提前说，用户会以为「删了就是删干净了」，那些文件却还在盘上。
    var pendingNoteRemovalMessage: String? {
        guard let request = pendingNoteRemoval else { return nil }
        var lines: [String] = []
        if request.target.isMultipleNotes {
            lines.append(L(.notesRemoveSummaryNotes, request.target.count))
        }
        let attachmentCount: Int = pendingNoteRemovalAttachmentCount
        if attachmentCount > 0 {
            lines.append(L(.notesAttachmentCleanupMessage, Int(attachmentCount)))
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }


    // MARK: - 待办：提醒的界面入口（队列 `L-100` 落法 ④「有截止时间的任务一键挂提醒」）




    /// 读一次系统通知权限那一档（进待办那一屏时读；读不出来 ⇒ 未决）。
    func refreshReminderPermission() async {
        reminderPermission = await reminderDeliverer.permission()
    }

    /// **一键挂提醒**：算规则（Core）→ 落库（门面）→ 按权限那一档决定现在排不排。
    ///
    /// 三步各有其主：**能不能挂**是 Core 的判定（`attachment`；不能挂时说一句原因，**不静默**）、
    /// **落库**只有门面一条路、**排不排**也是 Core 的判定（`notificationDecision`）——
    /// 这一层只是把「排」的执行交给通知那一层的适配器。
    func attachReminder(to todo: Todo) async {
        guard notesEnabled else {
            statusMessage = L(.licenseNotesNotIncluded)
            return
        }
        let entry = todoReminderEntry(for: todo)
        guard let spec = entry.attachment.spec else {
            statusMessage = L(entry.attachment.reasonKey ?? .reminderNeedsDue)
            return
        }
        do {
            var value = todoReminders[todo.id] ?? Reminder(owner: .todo(todo.id), spec: spec)
            value.spec = spec
            value.updatedAt = Date()
            try await NoteLibrary.defaultLibrary().addReminder(value)
            await reloadReminders()
            await deliverReminder(todo: todo, reminder: value)
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    /// 移除这一条任务的提醒：库里删掉那一条，**并把已经排上的系统通知一并撤掉**
    /// （不撤就是「删了提醒却照样响」—— 用户最难查的那种）。
    func removeReminder(from todo: Todo) async {
        guard let existing = todoReminders[todo.id] else { return }
        do {
            try await NoteLibrary.defaultLibrary().deleteReminder(id: existing.id)
            await reminderDeliverer.cancel(id: existing.id)
            await reloadReminders()
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    /// 把一条**已经在库里**的提醒交给系统通知（**唯一的投递处**）。
    ///
    /// 未决 ⇒ 先问一次权限（用户已经选过就不再弹框，由适配器判）；问完仍读不出 ⇒ 如实说一句；
    /// 已授权且有待发时刻 ⇒ 现算触发瞬间排上；被拒 / 已结束 / 规则认不出 ⇒ 各出各的话（不静默不响）。
    func deliverReminder(todo: Todo, reminder: Reminder) async {
        var permission = reminderPermission
        if permission == .notDetermined {
            permission = await reminderDeliverer.requestPermission()
            reminderPermission = permission
        }
        guard permission != .notDetermined else {
            statusMessage = L(.reminderPermissionNotDetermined)
            return
        }
        let entry = ReminderEntry.make(
            dueAt: todo.dueAt,
            preset: todoReminderPreset,
            existing: reminder.spec,
            permission: permission,
            now: Date(),
            zoneOffsetMillis: todoZoneOffsetMillis
        )
        switch entry.decision {
        case .schedule(let triggerEpochMillis):
            await reminderDeliverer.schedule(
                id: reminder.id,
                title: ReminderPresentation.notificationTitle(todo.title) ?? L(.notesUntitled),
                body: ReminderPresentation.notificationBody(
                    entry.plan.due,
                    language: LocalizationManager.shared.effectiveLanguage
                ),
                triggerEpochMillis: triggerEpochMillis
            )
        case .askPermission:
            statusMessage = L(.reminderPermissionNotDetermined)
        case .inactive(let key):
            statusMessage = L(key)
        }
    }

    /// 清单那一屏（**唯一查询入口** = `TodoQuery.board`）：筛 → 排 → 分区 → 归堆一次算完。
    ///
    /// 为什么不让视图各调各的：界面若自己 `filter` 一遍再 `sorted` 一遍，就是第二套「哪些行进来、
    /// 按什么排」（两套各自的用例都会是绿的 —— 对侧 `check-ui-parity.py` 的 V 条就是为这一族立的）。
    /// 参照窗口仍是 `todoWindow`（端侧唯一的时钟读数处，Core 不读表）。
    var todoBoard: TodoBoard {
        TodoQuery.board(
            todos,
            filter: todoFilter,
            search: todoSearchText,
            window: todoWindow,
            groupBy: todoGroupBy,
            order: todoSortOrder
        )
    }

    /// 清单空态那一句该说什么（判定在 Core：`TodoQuery.emptyKind`）。
    ///
    /// 「有没有在搜」也要给（片 `TD-LIST-1`）：搜一个词一条都不命中时，库里明明有任务 ——
    /// 说成「还没有待办」就是一句假话（用户会以为任务丢了）。
    var todoEmptyKind: TodoEmptyKind {
        TodoQuery.emptyKind(
            hasAnyTask: !todos.isEmpty,
            filter: todoFilter,
            searching: !TodoSearch.normalized(todoSearchText).isEmpty
        )
    }




    // MARK: - 待办：日历那一屏（队列 `L-100` 界面半第二片）






    /// 日历的格子（月 / 周两档都走 `TodoCalendar`）—— 本文件只挑档，不算日期。
    var todoCalendarCells: [TodoCalendarCell] {
        let calendar = Calendar.current
        switch todoCalendarView {
        case .month:
            let parts = calendar.dateComponents([.year, .month], from: todoCalendarAnchor)
            guard let year = parts.year, let month = parts.month else { return [] }
            return TodoCalendar.monthCells(year: year, month: month, calendar: calendar)
        case .week:
            return TodoCalendar.weekCells(anchor: todoCalendarAnchor, calendar: calendar)
        }
    }

    /// 把任务铺到当前的格子上（**同一份 `todos`**，空的天不出现 —— 界面据此决定画不画点）。
    /// 这里只是把 `TodoCalendar.tasksByDay` 的产出摆成查表形态：投影本身仍只有那一处出处。
    var todoCalendarDays: [Date: TodoDayTasks] {
        let days = TodoCalendar.tasksByDay(
            todos,
            cells: todoCalendarCells,
            now: Date(),
            calendar: .current
        )
        return Dictionary(uniqueKeysWithValues: days.map { ($0.date, $0) })
    }



    /// 选中那一天的两区（**段序与分区仍走 `TodoPresentation.sections`** —— 与清单屏同一处口径）；
    /// 没点过某天 ⇒ 空。
    var todoCalendarSelectedDaySections: [TodoSection] {
        guard let day = todoCalendarSelectedDay,
              let tasks = todoCalendarDays[TodoCalendar.calendarDay(of: day, calendar: .current)]
        else { return [] }
        return TodoPresentation.sections(tasks.open + tasks.done)
    }

    /// 选中那一天有没有任务（空态那句话的判据 —— 与上面那份分区同源，不另数一遍）。
    var todoCalendarSelectedDayHasTasks: Bool {
        todoCalendarSelectedDaySections.contains { $0.count > 0 }
    }

    // MARK: - 日历「选中日」那两枚入口（片 `TD-CAL-1` · 派单 `T-20261009-026`）


    /// 「选中日直接新建」预填的**钟点**（唯一出处：口径要改只改这一处，别在两处各写一个 9）。
    static let calendarNewTodoHour = 9


    /// 打开「改期」框（`FR-NOTE-38` 的「日历上直接完成 / 改期」）。
    /// 没有截止时间的任务也能改期 —— 那就是给它**挂上**一个截止时间。
    ///
    /// `day` = 从日历的哪一格进的（那一回的发生日）；从清单 / 行上进 ⇒ `nil`
    /// （没有具体哪一回，改期就只可能是「整串」）。
    func beginReschedule(_ todo: Todo, on day: Date? = nil) {
        let occurrence = day.flatMap { candidate in
            TodoOccurrence.occurs(todo, on: candidate, calendar: .current) ? candidate : nil
        }
        // 预填：从某一天那一回进出 ⇒ 预填**那一天**（钟点沿用原截止的钟点），否则预填原截止。
        var dueAt = todo.dueAt ?? Date()
        if let occurrence {
            dueAt = TodoOccurrence.momentMatching(occurrence, like: todo.dueAt, calendar: .current)
        }
        todoRescheduleDraft = TodoRescheduleDraft(
            id: todo.id,
            dueAt: dueAt,
            day: occurrence,
            scope: .initial
        )
    }


    /// 落改期：写新的 `dueAt` + 刷 `updatedAt`（改期属**内容类编辑**，见 `Todo.updatedAt` 的说明）。
    /// 完成态**不在这里碰**（它只有 `setDone` 一条写路）—— 与编辑器保存同一条纪律。
    ///
    /// **重复任务**（`FR-NTS-TODO-CALENDAR-001` 判据④）：草稿带着「哪一天那一回」时，改的是**那一次** ——
    /// 写什么由 `TodoOccurrenceEditor` 一处决定（那一串补一格跳过 + 新起一条独立记录），
    /// 两笔由 `saveOccurrenceEdit` 在**同一个事务**里落（判据⑤的「同一次写入」）。
    func applyReschedule() async {
        guard notesEnabled else {
            statusMessage = L(.licenseNotesNotIncluded)
            return
        }
        guard let draft = todoRescheduleDraft else { return }
        todoRescheduleDraft = nil
        guard let value = todos.first(where: { $0.id == draft.id }) else {
            statusMessage = L(.todoMissing)
            await reloadTodos()
            return
        }
        do {
            if let day = draft.day, value.repeatRule != nil {
                let edit = TodoOccurrenceEditor.reschedule(
                    value,
                    on: day,
                    to: draft.dueAt,
                    scope: draft.scope,
                    now: Date(),
                    calendar: .current
                )
                let written = try await NoteLibrary.defaultLibrary().saveOccurrenceEdit(edit)
                await reloadTodos()
                for row in written {
                    await enqueueCloudSync(uid: row.id.uuidString, family: .todo)
                }
            } else {
                var row = value
                row.dueAt = draft.dueAt
                row.updatedAt = Date()
                _ = try await NoteLibrary.defaultLibrary().upsert(row)
                await reloadTodos()
                await enqueueCloudSync(uid: row.id.uuidString, family: .todo)
            }
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    // MARK: - 日历：选中日的逾期读数 + 拖拽改期（`FR-NTS-TODO-CALENDAR-002` / `STATE-001`）

    /// 选中那一天里**逾期未完成**的条数（判据③的显式标识；判定与格子上的点同源 —— 都来自
    /// `TodoCalendar.tasksByDay` 的 `TodoDayTasks.overdueTodos`，这里不另数一遍）。
    var todoCalendarSelectedDayOverdue: Int {
        guard let day = todoCalendarSelectedDay,
              let tasks = todoCalendarDays[TodoCalendar.calendarDay(of: day, calendar: .current)]
        else { return 0 }
        return tasks.overdue
    }




    // MARK: - 跨笔记本移动（队列 `L-97` 界面半第三片）



    // MARK: - 批量多选与拖拽（队列 `L-97` 界面半第五片）

    /// 界面上「已选几条」——只有多选（>1）时才显示那一行。
    var noteSelectionCount: Int { selectedNoteIDs.count }








    // MARK: - 容器编辑：新建 / 重命名 / 排序（队列 `L-97` 界面半第四片）

    /// 「这个名字能不能落库」——**判据属性（唯一出处）**：编辑弹框里「确定」的 `.disabled`
    /// 与 `commitContainerEdit` 的第一句守卫**必须是同一条判断**（`L-50` 那一课）。
    var containerEditNameIsAcceptable: Bool {
        ContainerNameRule.isAcceptable(containerEditName)
    }

    /// 弹框标题：新建与重命名不是同一件事（重命名框里预填原名、新建是空的）。
    var containerEditTitle: String {
        switch pendingContainerEdit?.mode {
        case .createNotebook: return L(NotebookCreation.titleKey)
        case .rename: return L(ContainerEditPrompt.titleKey)
        case nil: return ""
        }
    }


    /// **重命名**（入口）：默认架 / 默认笔记本**也可改名**（契约 §2.12 第 2 条：不可删、可改名）
    /// —— 这里刻意不判 `isDefault`，它只用来让界面如实交代「默认容器删不掉、但可以改名」。
    func beginRenameContainer(kind: NotebookContainerKind, uid: String, name: String, isDefault: Bool) {
        containerEditName = name
        pendingContainerEdit = ContainerEditRequest(
            id: uid,
            mode: .rename,
            kind: kind,
            currentName: name,
            destinationShelfUid: nil,
            isDefault: isDefault
        )
    }


    /// 点「确定」：**先同步取走**这一次编辑（请求 + 洗净后的名字），再异步落库。
    ///
    /// 为什么不在 `Task` 里读 `pendingContainerEdit`：弹框一关，`isPresented` 的 `set` 就会
    /// 把请求收掉（按 ESC / 点框外走的也是它）—— 两个动作谁先谁后由 SwiftUI 定，读晚一步的
    /// 症状正是「点了确定、什么都没发生」（`L-50` 那一族里最坏的一种）。
    /// 判据属性 `containerEditNameIsAcceptable` 是「确定」灰着那条判断的**唯一出处**。
    func confirmContainerEdit() {
        guard let request = pendingContainerEdit, containerEditNameIsAcceptable else {
            cancelContainerEdit()
            return
        }
        let name = ContainerNameRule.sanitized(containerEditName)
        pendingContainerEdit = nil
        containerEditName = ""
        Task { await applyContainerEdit(request, name: name) }
    }

    /// 编辑落库（**一个入口**）：新建 / 重命名各一条路，落完都**重新读库**
    /// （树、条数、范围归一会跟着变）。名字与请求都是**调用时传进来的那一份**，
    /// 不再回读界面状态 —— 界面早已关掉。
    func applyContainerEdit(_ request: ContainerEditRequest, name: String) async {
        do {
            let library = NoteLibrary.defaultLibrary()
            switch request.mode {
            case .createNotebook:
                if let shelfUid = request.destinationShelfUid {
                    _ = try await library.createNotebook(inShelf: shelfUid, name: name)
                }
            case .rename:
                if request.kind == .shelf {
                    _ = try await library.renameShelf(uid: request.id, name: name)
                } else {
                    _ = try await library.renameNotebook(uid: request.id, name: name)
                }
            }
            await reloadNotes()
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    /// 排序：能不能挪这一步（视图的 `.disabled` 读它，规则在 Core `ContainerReorder`）。
    func canMoveContainer(kind: NotebookContainerKind, uid: String, direction: ContainerReorderDirection) -> Bool {
        ContainerReorder.canMove(
            kind: kind,
            containerUid: uid,
            direction: direction,
            directory: notesNavigation.directory
        )
    }

    /// 排序：挪一步（写库 + 重读）。挪不动（已在最前 / 最后 / 认不出）⇒ 不写库 —— 视图那侧本来
    /// 就不给点，这里是第二道（与 `moveNotes` 同族）。
    func moveContainer(kind: NotebookContainerKind, uid: String, direction: ContainerReorderDirection) async {
        do {
            let moved = try await NoteLibrary.defaultLibrary().reorder(
                kind: kind,
                containerUid: uid,
                direction: direction
            )
            guard moved else { return }
            await reloadNotes()
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    // MARK: - 跨架移动（队列 `L-97` 界面半第六片：落法 ① 的第四格）



    // MARK: - 外部调用审批（FR-AI-10 界面那一半）

    /// 队列位置由 Core 给（两侧必须算同一个路径，界面写的决定 CLI 才读得到）。
    var mcpApprovalStore: MCPApprovalStore { MCPApprovalStore.defaultStore() }






    // MARK: - 维护任务编排（FR-AI-04）

    /// 当前是不是沙箱构建（决定"起外部程序"的任务能不能跑，R-18）。
    var isSandboxedBuild: Bool {
        ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
    }

    func openMaintenance() {
        maintenanceMessage = nil
        if maintenancePlanText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // 给一份模板：类别与行格式是我们自己声明的，**示例比说明更快**。
            maintenancePlanText = """
            task: analyze | 更新 customers 的统计信息 | sql: ANALYZE public.customers
            """
        }
        isMaintenancePresented = true
    }

    var maintenancePolicy: MaintenancePolicy {
        MaintenancePolicy(
            allowMultipleHighCost: maintenanceAllowMultipleHighCost,
            isReadOnly: selectedConnection?.isReadOnly ?? false,
            isSandboxed: isSandboxedBuild
        )
    }

    var maintenanceDatabaseType: DatabaseType {
        selectedConnection?.dbType ?? .postgresql
    }

    /// 审阅计划：解析 + 逐条定"能不能跑 / 要不要审批"（判据全在 Core）。
    func reviewMaintenancePlan() {
        let review = MaintenancePlanner.makePlan(
            from: maintenancePlanText,
            policy: maintenancePolicy,
            databaseType: maintenanceDatabaseType,
            // 逐条「能不能跑 / 要不要审批」的理由是要显示给人看的（队列 L-65 第 3 批）。
            language: LocalizationManager.shared.effectiveLanguage
        )
        maintenanceReview = review
        if review.tasks.isEmpty {
            maintenanceMessage = L(.maintenanceNoPlan)
        } else {
            maintenanceMessage = nil
        }
    }

    func approveMaintenanceTask(id: String) {
        guard let review = maintenanceReview else { return }
        maintenanceReview = MaintenancePlanner.approve(review, ids: [id])
    }

    func rejectMaintenanceTask(id: String) {
        guard let review = maintenanceReview else { return }
        maintenanceReview = MaintenancePlanner.reject(review, ids: [id])
    }



    // MARK: - 对话式诊断（FR-AI-03）

    /// 打开诊断面板：SQL 取**当前页签**的（用户正看着的那条）。
    ///
    /// 这个入口同时负责**把上一轮的对象作用域清掉**：它代表「诊断编辑器里这条语句」，
    /// 而「从对象树唤起」那一路（`beginObjectDiagnosis`）在调它之后立刻把作用域写回 ——
    /// 于是「面板开着、作用域却是上一个对象」这种漂移不可能发生
    /// （与 `selectTreeObject` 「唯一写入口」同一条口径）。
    func openDiagnosis() {
        objectDiagnosisScope = nil
        diagnosisQuestion = L(.diagnosisQuestionField)
        diagnosisEvidence = []
        diagnosisReport = nil
        diagnosisMessage = nil
        isDiagnosisPresented = true
    }

    /// 从对象树右键唤起诊断（`FR-STD-DB-DIAG-006` ①）：
    /// 连接 / 库 / 对象 / **最近一次执行的读数**一并带进上下文。
    ///
    /// 「最近一次执行」的来源只有一处 = 页签上的 `ExecutionReceiptLog`；哪几种结局算真的执行过
    /// 由 Core 的 `DiagnosisScope.LastExecution(receipt:)` 判（被拒 / 未发出的不算）。
    func beginObjectDiagnosis(for object: DatabaseObject) {
        let scope = DiagnosisScope(
            object: object,
            connectionLabel: selectedConnection.map { "\($0.username)@\($0.endpointDescription)" } ?? "",
            database: selectedTab?.database ?? selectedConnection?.database,
            lastExecution: selectedTab?.receiptLog.receipts.last
        )
        openDiagnosis()          // 清上一轮证据（它也会把作用域清空）
        objectDiagnosisScope = scope
        diagnosisQuestion = L(.diagnosisScopeQuestion, scope.qualifiedName)
        statusMessage = L(.diagnosisScopeOpened, scope.qualifiedName)
    }

    /// 诊断的默认语句：有作用域时按**对象**给（表 / 视图是自己那条浏览语句），否则取当前页签。
    var diagnosisTargetSQL: String {
        if let scope = objectDiagnosisScope {
            return scope.targetSQL(dialect: diagnosisDialect) ?? ""
        }
        return selectedTab?.sql ?? ""
    }

    /// 这一轮诊断用的方言。
    var diagnosisDialect: any SQLDialect {
        SQLDialectFactory.make(for: selectedConnection?.dbType ?? .postgresql)
    }

    /// 结论里可点的对象名（本片只有作用域那一个 —— 见 `DiagnosisScope.linkTargets` 那段理由）。
    var diagnosisLinkTargets: [DiagnosisObjectLinker.Target] {
        objectDiagnosisScope?.linkTargets ?? []
    }

    /// 结论里点了对象名：发一次跳转请求并收起面板（`FR-STD-DB-DIAG-006` ②）。
    ///
    /// 面板**不直接改树**：展开状态是树视图本地的，直接改选中项只会跳到一个没展开的节点上
    /// （用户看到的是「什么都没发生」）。请求交给树，由它展开路径再选中。
    func jumpToDiagnosisObject(_ target: DiagnosisObjectLinker.Target) {
        treeJumpRequest = ObjectTreeJumpRequest(
            kind: target.kind,
            name: target.name,
            schema: target.schema,
            database: objectDiagnosisScope?.database ?? selectedTab?.database
        )
        isDiagnosisPresented = false
    }

    /// 取证：对真实库跑执行计划 / 锁 / 统计，取不到的那几条**如实记下原因**。
    ///
    /// 为什么这段在 App 而判据在 Core：`ensureService` 只有 App 有（连接与页签都在这儿），
    /// 而"取哪几种证据、怎么标注"是规则 —— 规则在 Core，取数在这儿。
    func gatherDiagnosisEvidence(sql: String) async {
        let trimmed = sql.trimmingCharacters(in: .whitespacesAndNewlines)
        // 从对象树唤起时**不要求有语句**：列 / 函数 / 库这类节点本来就没有「那条语句」，
        // 它们的取证是对象统计 + 最近一次执行的读数（没有就如实记「未取到」）。
        // 老入口（诊断编辑器里那条语句）仍然要求语句非空 —— 空语句取不到任何执行计划。
        // 写成 `guard` 而不是 `if … { return }`：空数据按钮对账门禁（`Scripts/check-empty-action-buttons.py`）
        // 只扫 `guard` 形态，写成 `if` 这一处就从对账里消失了（2026-11-02 实测：台账条目被报陈旧）。
        guard !trimmed.isEmpty || objectDiagnosisScope != nil else {
            diagnosisMessage = L(.diagnosisEmpty)
            return
        }
        guard let tab = selectedTab, let configuration = connection(for: tab) else {
            diagnosisMessage = L(.stateNotConnected)
            return
        }
        diagnosisIsGathering = true
        diagnosisMessage = nil
        defer { diagnosisIsGathering = false }

        // 证据里的文案（「查到了，但没有行」这类标注）与提示词同一种语言：
        // 取的是**当前界面语言**（宿主语境优先），队列 L-47 —— 此前 Core 写死中文，
        // 英文界面上「给模型的资料」整块是中文。
        let language = LocalizationManager.shared.effectiveLanguage
        let dialect = SQLDialectFactory.make(for: configuration.dbType)
        var collected: [DiagnosisEvidence] = []
        do {
            let service = try await ensureService(for: configuration, database: tab.database)
            // 有作用域（从对象树唤起）= 按**对象**取；没有 = 按语句取（老入口，计划一个字都没变）。
            let plan: [DiagnosisScope.Planned]
            if let scope = objectDiagnosisScope {
                plan = scope.plannedEvidence(dialect: dialect, language: language)
            } else {
                plan = DiagnosisContextBuilder.evidencePlan(for: trimmed, dialect: dialect)
                    .map { DiagnosisScope.Planned(kind: $0.kind, sql: $0.sql) }
            }
            for (index, item) in plan.enumerated() {
                let id = DiagnosisContextBuilder.evidenceID(index: index)
                if item.kind == .statement {
                    collected.append(
                        DiagnosisContextBuilder.makeEvidence(
                            id: id, kind: .statement, sql: item.sql ?? trimmed, rows: [], language: language
                        )
                    )
                    continue
                }
                // 「最近一次执行」不是一条查询：读数从作用域来，没有就**明说未取到**（判据 ③）。
                if item.kind == .lastExecution {
                    collected.append(lastExecutionEvidence(id: id, language: language))
                    continue
                }
                guard let statement = item.sql else {
                    // 没有查询可跑（这一级没有统计视图 / 方言不支持 / 名字不是合法标识符）：
                    // 记一条**取不到**的证据并写清为什么 —— 不给空表（空表会被读成「没扫过」）。
                    collected.append(
                        DiagnosisContextBuilder.makeEvidence(
                            id: id, kind: item.kind, sql: "", rows: nil,
                            language: language,
                            failureReason: item.unavailableReason ?? L(.diagnosisStatsNoDialect)
                        )
                    )
                    continue
                }
                do {
                    let rows = try await runDiagnosisQuery(statement, on: service)
                    collected.append(
                        DiagnosisContextBuilder.makeEvidence(
                            id: id, kind: item.kind, sql: statement, rows: rows, language: language
                        )
                    )
                } catch {
                    // 取不到就是取不到：把服务端说的话带上（"扩展没装"和"权限不够"要分得开）。
                    collected.append(
                        DiagnosisContextBuilder.makeEvidence(
                            id: id, kind: item.kind, sql: statement, rows: nil,
                            language: language,
                            failureReason: error.localizedDescription
                        )
                    )
                }
            }
            diagnosisEvidence = collected
        } catch {
            diagnosisMessage = ErrorPresenter.message(for: error)
        }
    }

    /// 「最近一次执行」那条证据：有读数就是一行（语句 / 耗时 / 行数 / 影响行数 / 结局）；
    /// 没有就**明说未取到**，不拿 0 行 0 ms 冒充一跑（判据 ③）。
    func lastExecutionEvidence(id: String, language: AppLanguage) -> DiagnosisEvidence {
        guard let reading = objectDiagnosisScope?.lastExecution else {
            return DiagnosisEvidence(
                id: id,
                kind: .lastExecution,
                sql: "",
                note: L(.diagnosisLastExecutionNone),
                isAvailable: false
            )
        }
        return DiagnosisEvidence(
            id: id,
            kind: .lastExecution,
            sql: reading.statement,
            rows: [reading.evidenceRow(language: language)],
            note: reading.readingLine(language: language),
            isAvailable: true
        )
    }


    /// 当前的诊断上下文（提示词与解读共用同一份，**不许各拼一份**）。
    var diagnosisContext: DiagnosisContext {
        // 目标这一段必须把**库与对象**写进去（`FR-STD-DB-DIAG-006` 判据 ①）：
        // 只写「谁@哪台机」，模型没法知道说的是这个库里的这张表。
        let target: String
        if let scope = objectDiagnosisScope {
            target = scope.promptTarget
        } else {
            target = selectedConnection.map { "\($0.username)@\($0.endpointDescription)" } ?? ""
        }
        return DiagnosisContext(
            question: diagnosisQuestion,
            target: target,
            evidence: diagnosisEvidence
        )
    }

    /// 解读模型回答：采纳有依据的、拒绝没依据的（判据在 Core）。
    ///
    /// 语言与提示词**同一个值**（队列 L-47）：行格式的语法记号按语言取，
    /// 英文提示词 + 中文语法记号会把整篇判成「没看懂」。
    func parseDiagnosisReply() {
        let configuration = selectedConnection
        diagnosisReport = DiagnosisAdvice.parse(
            reply: diagnosisReply,
            context: diagnosisContext,
            language: LocalizationManager.shared.effectiveLanguage,
            databaseType: configuration?.dbType ?? .postgresql,
            policy: ExecutionSafetyPolicy.policy(
                for: selectedConnection.map { ConnectionAppearance(environment: $0.environment, colorTag: $0.colorTag) } ?? ConnectionAppearance(),
                isEnabled: isSafeModeEnabled,
                confirmAllWrites: false,
                isReadOnly: configuration?.isReadOnly ?? false
            )
        )
    }




    func invalidateService(for connectionID: UUID) {
        // 隧道跟着连接一起收：留着它只是占一个本地端口 + 一条跳板机通道。
        if let tunnel = sshTunnels.removeValue(forKey: connectionID) {
            tunnel.stop()
        }
        for key in Array(connectTasks.keys) where key.connectionID == connectionID {
            connectTasks[key]?.cancel()
            connectTasks[key] = nil
        }

        for key in Array(services.keys) where key.connectionID == connectionID {
            // 断开连接会连带丢弃未提交事务（服务端在连接关闭时回滚）——
            // 这是**隐式**回滚，必须显式说出来，不能让用户以为它提交了。
            if var session = transactionSessions[key], session.phase.isOpen {
                session.serverCommandFailed()
                transactionSessions[key] = nil
                let service = services[key]
                Task { try? await service?.rollback() }
                statusMessage = L(.transactionRolledBackOnLeave)
            }
            if let service = services[key] {
                Task {
                    await service.disconnect()
                }
            }
            services[key] = nil
        }

        serverInfos[connectionID] = nil
    }
}

/// `AppState` 就是浏览器页签的宿主：它给模型的三件东西（下载落盘目录 / 统一外发留痕 / 启动链上的
/// 失败告知）全是**它自己的数据**（目录书签、外发日志面板、状态栏）。
///
/// **为什么空扩展 + 实现在类内**：三处实现要用的 `authorizedDownloadDirectory()` /
/// `releaseDownloadGrants()` / `egressLog` / `statusMessage` 都在类内，而「模型要什么、
/// 宿主给什么」这一问的答案放在宿主那一节（`// MARK: - 浏览器页签：宿主侧的三件事`）最好读 ——
/// 空扩展只负责把协议关系写出来（`AppState` 是 `WorkspaceBrowserHost`）。
extension AppState: WorkspaceBrowserHost {}

/// 逐行收集外部程序输出（见 `runExternalProcess` 的说明）。
private actor OutputCollector {
    var lines: [String] = []

    func append(_ line: String) { lines.append(line) }

    func joined() -> String { lines.joined(separator: "\n") }
}

// MARK: - 回收站的宿主（只借不拥有）
//
// 回收站只需要宿主的四件事：错误往哪写 / 状态往哪写 / 恢复后重读笔记 / 补一次同步。
// 这四件写进协议，回收站就能脱离宿主单测，宿主也不必为它多开公开方法。

extension AppState: NoteTrashHost {
    func enqueueNoteUpsert(uid: String) async {
        await enqueueCloudSync(uid: uid, operation: .upsert)
    }
}

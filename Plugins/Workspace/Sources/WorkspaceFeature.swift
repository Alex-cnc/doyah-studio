import Combine
import Foundation
import DoyahCore

/// 宿主（`AppState`）要替工作区族做的事（**方向：工作区族 ⇒ 宿主**，只在需要宿主能力时回调）。
///
/// 与连接族 / 待办族 / 导入导出族 / 元数据族 / 查询族 / 笔记族同一套手法：用协议而不是把
/// `AppState` 传进来 —— 传具体类等于把宿主又焊死在插件里。这张表就是「这一族到底向宿主借了
/// 什么」的完整清单：连接与选中项、查询族的执行入口、元数据族的对象树入口、笔记族的打开入口、
/// 编辑器缓冲与命令中心（类型是宿主类型）、状态栏 / 错误条、文案与错误措辞。
///
/// 四条**刻意**的取舍（都是「跨 target 之后才知道疼」的地方）：
/// · `reportStatus` / `reportError` / `text` / `errorText` 四条**已经由 `AppState` 按
///   `ConnectionHost` 实现过一次**（`App/Features/Connection/AppState+Connection.swift`）——
///   协议里再声明同样的形状只会有这一份实现。
/// · `QueryEditorBuffer` / `EditorCommandCenter` / `AppShortcut` 是**宿主类型**（在 App target）⇒
///   不搬进插件：编辑器缓冲只借「取走草稿」一个窄口，命令中心只借「找/替换/忘掉选区」三枚动作，
///   快捷键显示写法只借一个字符串。
/// · `AppState.ServiceKey` 是「连接 + 库」的缓存键，事务表跟着它走 ⇒ 类型随这一族搬进
///   `WorkspaceFeatureTypes.swift`，宿主补 `typealias`（`AppState.ServiceKey` 读法仍成立）。
/// · 有些族操作**留在宿主**（`presentDebugPanel(tabs:)` / `startWorkspaceWatching` /
///   `stopWorkspaceWatching` / 笔记编辑器的三条装载入口）—— 它们要么拿的是 App target 类型
///   （`WorkspaceTabsModel` / `DebugSessionModel` / `WorkspaceFileWatcher`），要么归笔记族。
@MainActor
public protocol WorkspaceHost: AnyObject {

    // MARK: - 状态栏 / 文案（实现只有一处：ConnectionHost）

    func reportStatus(_ text: String)
    func reportError(_ text: String)
    /// 取一条本地化文案。**插件不许自己 `L(...)`**：语言表与 `LocalizationManager` 是宿主基础设施。
    func text(_ key: LKey, _ arguments: [CVarArg]) -> String
    /// 把错误翻成人话（口径在宿主的 `ErrorPresenter`）。
    func errorText(for error: Error) -> String

    // MARK: - 连接 / 选中项

    var connections: [ConnectionConfig] { get }
    var selectedConnection: ConnectionConfig? { get }
    var selectedConnectionID: ConnectionConfig.ID? { get set }
    /// 活动栏当前选中哪一段（「历史」页签可不可见由它派生）。
    var selectedActivityItem: ActivityBarItem { get }
    /// 当前查询目标数据库（上下文栏优先，否则连接配置里那个）。
    func queryDatabase(for configuration: ConnectionConfig) -> String

    // MARK: - 任务定义（`FR-STD-DB-TASK-001`）

    var sqlTaskStore: SQLTaskStore { get }
    func loadSQLTasks() async

    // MARK: - 事务（状态归工作区；连接解析 / 拒绝措辞 / 取服务归宿主）

    /// 页签所在「连接 + 库」的键（口径与宿主的事务控件同一条）。
    func transactionKey(for tab: QueryTab) -> ServiceKey?
    func transactionRefusalMessage(_ refusal: TransactionRefusal) -> String
    func ensureService(for configuration: ConnectionConfig, database: String?) async throws -> any DatabaseService

    // MARK: - 查询族（这一族只调既有入口，不复制逻辑）

    func newQueryTab()
    /// 执行当前页签（对应宿主的 `executeQuery(for:)`）。
    func runQuery(for tabID: UUID) async
    func cancelQuery(for tabID: UUID) async
    func checkSyntax(for tabID: UUID) async
    func formatActiveQuery()
    func runExecutionPlan(for tabID: UUID) async
    /// 把结果区导出成 CSV / JSON（对应宿主的 `exportResult(for:format:)`）。
    func exportResultForPalette(for tabID: UUID, format: ResultExportFormat) async

    // MARK: - 元数据族（对象树面板与页签重载）

    func paletteTreeObject(where isEligible: (DatabaseObject) -> Bool) -> DatabaseObject?
    func performTreeAction(_ action: ObjectTreeAction, on object: DatabaseObject) async
    func prepareObjectTreePanel() -> Bool
    func reloadTab(at index: Int, force: Bool)

    // MARK: - 笔记族 / 别的面板（命令面板只是「另一个按钮」）

    func openDiagnosis()
    func openMaintenance()
    func openMCPApprovals()
    func openNotes()
    func enterNotesAreaForNotesCommand() -> Bool
    func beginNewNote()
    func beginNewNotebook(inShelf shelfUid: String?)
    func beginQuickCapture()
    func selectNotesScope(_ scope: NotesScope)
    /// 从云端副本全量还原笔记（`FR-NTS-NOTE-SYNC-001` 判据 ⑥；动作在宿主那边跑）。
    func requestCloudRestore()
    var notesSearchScope: NotesSearchScope { get set }
    var notesArchiveRequest: NoteArchiveRequest? { get set }

    // MARK: - 编辑器 / 文件（类型在宿主）

    /// 取走编辑器缓冲里的草稿（有就返回并清掉，没有返回 `nil`）。
    func takeEditorDraft(for tabID: UUID) -> String?
    /// 关页签时忘掉编辑器命令中心里那一份选区记录。
    func forgetEditorSelection(tabID: UUID)
    func showEditorFind(tabID: UUID)
    func showEditorReplace(tabID: UUID)
    /// 把文件内容载入新页签（`AppState.openFile(at:)`）。
    func openFile(at url: URL)
    /// 「跳转到行」那枚快捷键在界面上显示的写法（`AppShortcut` 在宿主）。
    var goToLineShortcutDisplay: String { get }

    // MARK: - 顺手的落笔

    /// 把一份 SQL 写进页签的权威副本（`AppState.updateSQL(_:for:)`）。
    func updateSQL(_ sql: String, for tabID: UUID)
}

/// **工作区族**（`DoyahWorkspaceCore`）：页签 / 编辑器提交点 / 光标选区 / 面板分栏 / 面板开合 /
/// 事务命令 / 命令面板。
///
/// 这一族原先长在 `AppState` 上（`App/Features/Workspace/AppState+Workspace.swift`，23 个函数 /
/// 525 行；状态散在宿主类体十余处）。本片把它搬成**独立对象**：工作区独占的状态
/// （20 个面板开合开关 + 页签 / 选中 / 事务 / 下方面板这 8 格 `@Published` 与 2 格非 `@Published`）
/// 由它自己声明与持有，宿主只留一个引用 + 一个 `WorkspaceHost`，其余状态按协议借。
///
/// 为什么搬它：这一族是「工作区自己」—— 页签是最常被别的族读写的状态（查询族执行、元数据族重载、
/// 导出族读结果），面板开合开关又是命令面板的全部落点。搬完之后「工作区这一族有哪些状态」就在
/// 本文件里，`performPaletteCommand` 的每个分支也只落既有的宿主入口。
@MainActor
public final class WorkspaceFeature: ObservableObject {

    // MARK: - 宿主

    /// 宿主（弱引用：宿主持有本对象，本对象不许反过来持有宿主）。
    public weak var host: (any WorkspaceHost)?

    /// 文案出口（装配时由宿主从 `textResolver` 挂进来，与 `host` 同一处赋值）。
    ///
    /// 为什么单独一格、而不是走 `host.text(...)`：与其它六族同一条理由 —— 装配期写一次、
    /// 运行期只读 ⇒ `nonisolated(unsafe)` 不存在并发写。
    public nonisolated(unsafe) var textProvider: @Sendable (LKey, [CVarArg]) -> String = { _, _ in "" }

    /// 插件内的本地化入口：只把宿主那一个闭包包一层。
    ///
    /// 为什么保留 `L(...)` 这个形状：`Tests/LocalizationFormatArgumentTests` 按源码树认
    /// 「`.key` + 实参」的配对，换成 `provider(.key, [x])` 那种写法，判据一处也认不出，
    /// 占位符台账条目当场变「陈旧」—— 覆盖会悄悄少掉。
    ///
    /// 为什么不是 `private`：操作在**另外三个文件**的 extension 里（类型与操作分文件，
    /// 好让「状态在哪」一眼可见）—— `private` 只到本文件。
    nonisolated func L(_ key: LKey, _ arguments: CVarArg...) -> String {
        textProvider(key, arguments)
    }

    public init() {}

    // MARK: - 状态（A 类 · 面板开合开关：纯 UI 布尔）

    /// 「自然语言 → SQL」面板的呈现开关（菜单命令驱动）。
    @Published public var isAgentSQLPresented = false
    /// 备份 / 恢复面板（FR-IO-04）是否呈现。
    @Published public var isBackupRestorePresented = false
    /// 「浏览数据」命令面板的呈现开关（对象树选中项是它的目标）。
    @Published public var isBrowseRowsCommandPresented = false
    /// 命令面板（FR-EDIT-25）的呈现开关。
    @Published public var isCommandPalettePresented = false
    /// 「连接设置」面板（FR-CONN-20：保活心跳的开关与间隔）的呈现开关。
    @Published public var isConnectionSettingsPresented = false
    /// 切换连接（⌘K → 切换连接）的最小切换 sheet 的呈现开关。
    @Published public var isConnectionSwitchPresented = false
    /// 「数据库统计」面板（FR-DIAG-04）的呈现开关。
    @Published public var isDatabaseStatsPresented = false
    /// 调试面板是否呈现。
    @Published public var isDebugPanelPresented = false
    /// ER 图面板（FR-DDL-05）的呈现开关。
    @Published public var isERDiagramPresented = false
    /// 统一外发日志面板（NFR-SEC-08）的呈现开关。
    @Published public var isEgressLogPresented = false
    /// 导入面板（FR-IO-03）是否呈现（「文件」菜单与 ⌘K 命令 `importData` 都打开它）。
    @Published public var isImportPresented = false
    /// 锁命令面板（⌘K → 锁）的呈现开关。
    @Published public var isLockCommandPresented = false
    /// 全库对象搜索面板（FR-META-12 的界面部分）的呈现开关。
    @Published public var isObjectSearchPresented = false
    /// 例行候选面板（FR-AI-14 的界面入口）的呈现开关。
    @Published public var isRoutineCandidatesPresented = false
    /// 「Schema 对比与同步」面板（FR-DDL-04）的呈现开关。
    @Published public var isSchemaDiffPresented = false
    /// 「服务器级对象」面板（FR-SESS-03）的呈现开关。
    @Published public var isServerObjectsPresented = false
    /// 会话命令面板（⌘K → 会话）的呈现开关。
    @Published public var isSessionCommandPresented = false
    /// 快捷键帮助（⌘K → 帮助）的呈现开关。
    @Published public var isShortcutHelpCommandPresented = false
    /// 「慢查询排行」面板（FR-DIAG-03）的呈现开关。
    @Published public var isSlowQueryPresented = false
    /// 合成数据命令面板（⌘K → 合成数据）的呈现开关。
    @Published public var isSyntheticCommandPresented = false

    // MARK: - 状态（B 类 · 页签 / 选中 / 事务 / 下方面板）

    /// 查询页签（数据库的 SQL 页签；工作区文件页签在 `WorkspaceTabsModel`）。
    @Published public var tabs: [QueryTab] = []
    /// 当前选中的页签 id。
    @Published public var selectedTabID: UUID?
    /// 当前查询目标数据库（上下文栏选择）。
    @Published public var selectedDatabase: String?
    /// 每个页签当前绑定的任务（tabID → 任务 id）。绑定着的时候，执行前要过 `SQLTaskGuard`。
    @Published public var boundSQLTaskIDs: [UUID: UUID] = [:]
    /// 未保存关闭的待确认页签（`nil` = 没有待确认）。
    @Published public var pendingCloseTabID: UUID?
    /// 已确认关闭的页签快照（内存，有界；详设 `T-4.4-08`）。
    @Published public var closedTabSnapshots = ClosedTabSnapshotStore()
    /// 事务上下文：**按「连接 + 数据库」归属**（FR-EXEC-15）。
    ///
    /// 事务属于连接会话而不是页签：同一连接下的多个页签共用一条连接，因此也共用同一个事务。
    /// 这也是界面必须把它显示出来的原因 —— 在别的页签里提交 / 回滚，会影响你手上这条语句。
    @Published public var transactionSessions: [ServiceKey: TransactionSession] = [:]

    /// 当前选中的下方面板页签。
    @Published public var lowerPaneTab: LowerPaneTab =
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

    /// 切段前「历史」是不是正被选中 —— 供「切回 Database 段 ⇒ 恢复上次选中」用。
    ///
    /// **记在内存里、不落盘**：它记的是「上一次在 Database 段选的是哪一枚」，而落盘的
    /// `ui.lowerPaneTab` 记的是**当前真正生效的那一枚**（切到工作区段时是终端）。
    public var restoresHistoryTabOnReturnToDatabase = false

    // MARK: - 计算属性

    /// 当前选中的查询页签。
    public var selectedTab: QueryTab? {
        tabs.first { $0.id == selectedTabID }
    }

    /// 当前选中的查询页签（浏览器页签没有 SQL，不参与事务界面）。
    ///
    /// 选中项不在了就退回最后一个 —— 口径在宿主（这里原样搬过来）。
    public var activeQueryTab: QueryTab? {
        if let selectedTabID, let tab = tabs.first(where: { $0.id == selectedTabID }) {
            return tab
        }
        return tabs.last
    }

    /// 编辑器命令（找 / 替换）该作用在哪个页签上。
    public var activeTabIDForEditor: UUID { activeQueryTab?.id ?? UUID() }

    /// 「历史」页签本档可见吗（`FR-EDIT-10` 的段条件：仅 Database 客户端段）。
    public var isHistoryPaneAvailable: Bool { selectedActivityItem == .database }

    // MARK: - 宿主那几格的投影（读 / 写都落到宿主那一份，本对象不另存）

    var selectedActivityItem: ActivityBarItem { host?.selectedActivityItem ?? .database }
    var connections: [ConnectionConfig] { host?.connections ?? [] }
    var selectedConnection: ConnectionConfig? { host?.selectedConnection }
    var selectedConnectionID: ConnectionConfig.ID? { host?.selectedConnectionID }
    var sqlTaskStore: SQLTaskStore { host?.sqlTaskStore ?? .shared }

    var notesSearchScope: NotesSearchScope {
        get { host?.notesSearchScope ?? .current }
        set { host?.notesSearchScope = newValue }
    }

    var notesArchiveRequest: NoteArchiveRequest? {
        get { host?.notesArchiveRequest }
        set { host?.notesArchiveRequest = newValue }
    }

    // MARK: - 借宿主的出口（状态栏 / 错误条 / 服务）

    func reportStatus(_ text: String) {
        host?.reportStatus(text)
    }

    /// 错误的「人话」：宿主那一份 `ErrorPresenter` 口径；宿主不在时退回原串（**不静默吞**）。
    func failureText(_ error: Error) -> String {
        host?.errorText(for: error) ?? error.localizedDescription
    }

    func ensureService(for configuration: ConnectionConfig, database: String?) async throws -> any DatabaseService {
        guard let host else { throw AppError.notConnected }
        return try await host.ensureService(for: configuration, database: database)
    }
}

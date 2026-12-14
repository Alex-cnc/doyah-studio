import Combine
import Foundation
import DoyahCore

/// 宿主（`AppState`）要替元数据族做的事（**方向：元数据族 ⇒ 宿主**，只在需要宿主能力时回调）。
///
/// 与连接族 / 待办族 / 导出族同一套手法：用协议而不是把 `AppState` 传进来 —— 传具体类等于把宿主
/// 又焊死在插件里。这张表就是「这一族到底向宿主借了什么」的完整清单：连接与库、建连 / 跑语句、
/// 元数据服务、页签投影、活动栏、导入进度、文案与错误措辞。
///
/// 三条**刻意**的取舍（都是「跨 target 之后才知道疼」的地方）：
/// · `reportStatus` / `reportError` / `text` / `errorText` 四条**已经由 `AppState` 按
///   `ConnectionHost` 实现过一次**（`App/Features/Connection/AppState+Connection.swift`）——
///   协议里再声明同样的形状只会引出一份重复实现（`invalid redeclaration`），所以这里只借
///   `errorText(for:)`；`reportStatus` / `reportError` 不用借 —— 这一族写的是
///   `statusMessage` / `errorMessage` 那两格本身（宿主的 `didSet` 要把它们记进页签日志，换一条路
///   就等于把那两行日志悄悄丢了）。
/// · `setIfChanged` 在宿主是泛型 + `KeyPath<AppState, _>`，跨 target 用不了（`any MetadataHost`
///   上没法传 `ReferenceWritableKeyPath`）⇒ 那四格（可用库列表 / 选中库 / 加载中 / 错误）以
///   **可读写属性**借出来，「只在真的变了才写」的判定留在插件里（`MetadataFeature.setIfChanged`）。
/// · 页签是宿主概念（`QueryTab` 带编辑器 / 日志 / 执行状态，出了 target 看不见）⇒ 只借一份投影
///   `MetadataTab`，写回也只有「正文 + 脏标记」一格。
@MainActor
public protocol MetadataHost: AnyObject {

    // MARK: - 连接 / 库

    /// 当前选中的连接（这一族所有动作的身份来源）。
    var selectedConnection: ConnectionConfig? { get }
    /// 全部连接（库快照对比要按 id 从里面找两条）。
    var connections: [ConnectionConfig] { get }
    /// 已经取到的服务器读数（`currentDatabaseName` 读它；断开连接时要能写回 `nil`）。
    var serverInfos: [UUID: ServerInfo] { get set }
    /// 上下文栏选中的库。
    var selectedDatabase: String? { get set }
    /// 对象树当前选中项（命令面板那三条要对象的命令按它取目标）。
    var selectedTreeObject: DatabaseObject? { get }

    // MARK: - 页签（宿主概念，投影一次）

    /// 页签投影：只含「正文 / 落盘位置 / 脏标记」。
    var metadataTabs: [MetadataTab] { get }
    /// 把重载后的正文写回宿主那一份（只改正文与脏标记，别的字段宿主自己管）。
    func rewriteTab(id: UUID, sql: String, isDirty: Bool)

    // MARK: - 状态栏 / 错误条 / 许可证

    /// 状态栏那一句（宿主 `didSet` 会把它记进页签 Output 日志）。
    var statusMessage: String { get set }
    /// 错误条那一句（宿主 `didSet` 会把它记进 Problem 日志）。
    var errorMessage: String? { get set }
    /// 许可证读数（`licenseSummary` 由它算出来，`reloadLicense` 要重新装载并写回）。
    var licenseLoad: LicenseLoader.LoadResult { get set }
    /// 当前界面语言（`LicenseLoader.summary` 要按它渲染那一句人话）。
    var uiLanguage: AppLanguage { get }

    // MARK: - DDL 预览闸门 / 执行安全

    /// 上一次在预览里被用户看过的结构脚本（`DDL_PREVIEW_REQUIRED` 的唯一依据）。
    var previewedDDLScript: String? { get set }
    /// Safe Mode 总开关与「所有写操作都确认」（执行安全策略由这两个加连接外观算出来）。
    var isSafeModeEnabled: Bool { get }
    var isConfirmAllWritesEnabled: Bool { get }

    // MARK: - 建库权限 / 数据库列表 / 导入面板

    /// 建库权限结论（`nil` = 未知；连接族与这一族都读写它）。
    var canCreateDatabase: Bool? { get set }
    var availableDatabases: [String] { get set }
    var isLoadingDatabases: Bool { get set }
    var databaseError: String? { get set }

    /// 导入面板的运行态：进度与逐批日志留在宿主（面板与页签日志读的都是那一份）。
    var isImportRunning: Bool { get set }
    var importProgress: Double { get set }
    var importLog: [String] { get set }
    /// 往逐批日志里追加一行（上限与落点都在宿主 `appendImportLog`）。
    func appendImportLog(_ line: String)

    /// 外键列缓存（`nil` = 还没读到；读到了也可能是空集 —— 两者界面表现不同）。
    var foreignKeyColumns: [String: Set<String>] { get set }

    // MARK: - 连接服务

    func ensureService(for configuration: ConnectionConfig, database: String?) async throws -> any DatabaseService
    func invalidateService(for connectionID: UUID)
    func makeMetadataService(configuration: ConnectionConfig, database: String) async throws -> MetadataService
    func runSingleQuery(_ sql: String, on service: any DatabaseService) async throws -> QueryResult
    func runStatements(_ sql: String, databaseType: DatabaseType, on service: any DatabaseService) async throws
    /// 「执行一条语句、只取最后一个结果集」（游标的 `BEGIN` / `DECLARE` / `CLOSE` / `COMMIT`
    /// 都没有结果集，`runSingleQuery` 会把它们当错误）。
    func runTakingLastResultSet(_ sql: String, service: any DatabaseService) async throws -> QueryResult
    /// 当前查询目标数据库（上下文栏优先，否则连接配置里那个）。
    func queryDatabase(for configuration: ConnectionConfig) -> String
    /// 抓一张 schema 快照（库结构对比的两侧各抓一张）。
    func captureSnapshot(configuration: ConnectionConfig, database: String, schema: String) async throws -> SchemaSnapshot
    /// 读一张表的外键边（「跳到被引用行」的可见性判定用）。
    func foreignKeyEdges(table source: DatabaseObjectRef) async throws -> [ForeignKeyNavigation.Edge]

    // MARK: - SQL 生成（预览那一半归宿主）

    func alterDatabaseStatements(name: String, alterations: SQLGenerator.DatabaseAlterations) -> String?
    func dropDatabaseStatement(name: String, ifExists: Bool) -> String?
    func privilegeStatement(_ change: SQLGenerator.PrivilegeChange, revoke: Bool) -> String?

    // MARK: - 页签 / 活动栏

    /// 取视图 / 函数的 DDL 并放进新页签（不执行）。
    func openObjectDDL(for object: DatabaseObject, dialect: any SQLDialect, configuration: ConnectionConfig) async
    /// 把生成的 SQL 放进新页签：不覆盖、不执行（`execute` 只用于面板上刚确认过的那几个入口）。
    func openSQLInNewTab(_ sql: String, status: String?, execute: Bool, source: DatabaseObjectRef?)
    /// 活动栏：切换视图的唯一入口（它要过一遍许可证分档）。
    func selectActivityItem(_ item: ActivityBarItem)
    /// 让当前选中的活动栏项落在**可见**的那一项上（许可证换档后调）。
    func ensureActivitySelectionVisible()
    /// 对象树连接状态机（非法流转由宿主记日志并按现状保持）。
    func applyConnectionState(_ next: ConnectionState)

    /// 整库导出的名单来源（与导出族**同一个**取数方法：树的一层子节点，schema 再展开一层）。
    func exportCandidates(for object: DatabaseObject) async throws -> [TableExport.Candidate]

    /// 把错误翻成人话（口径在宿主的 `ErrorPresenter`，它自己会取当前语言）。
    func errorText(for error: Error) -> String
}

/// **元数据族**（`DoyahMetadataCore`）：对象树 / 表结构 / 列与索引 / 服务端对象 / 建库与权限 /
/// 表导入 / 数据任务执行历史 / 整表与整库导出 / 页签从磁盘重载。
///
/// 这一族原先长在 `AppState` 上（`extension AppState`，42 个函数 / 1,263 行，状态散在宿主
/// 6,402 行的类体里 —— 这一族自己**一个 `@Published` 都没有**，全在宿主）；本片把它搬成
/// **独立对象**：14 个状态由它自己声明与持有，宿主只留一个引用 + 一个 `MetadataHost`。
///
/// 为什么搬它：它是八族里状态最散的一族 —— 对象树的刷新令牌、外键缓存、数据任务执行历史、
/// 导入的四格、页签脏标记，散在宿主类体五个不相邻的位置。搬完之后「元数据这一族有哪些状态」
/// 一眼可见，也不会再有人把导入或建库顺手写进 `AppState`。
@MainActor
public final class MetadataFeature: ObservableObject {

    // MARK: - 宿主

    /// 宿主（弱引用：宿主持有本对象，本对象不许反过来持有宿主）。
    public weak var host: (any MetadataHost)?

    /// 文案出口（装配时由宿主从 `textResolver` 挂进来，与 `host` 同一处赋值）。
    ///
    /// **为什么单独一格、而不是走 `host.text(...)`**：`TableExport.Labels` 的三个回调是
    /// `@Sendable` 的（导出小结可能在别的线程渲染），从那种闭包里调主线程隔离的实例方法就是
    /// `ActorIsolatedCall`（Swift 5 语言模式下也是**错**，不是警告）。宿主交进来的本来就是
    /// 全局 `L(...)`（只读语言表、线程安全），原样跨线程可读即可 ⇒ `nonisolated(unsafe)`：
    /// 装配期写一次、运行期只读，不存在并发写。
    public nonisolated(unsafe) var textProvider: @Sendable (LKey, [CVarArg]) -> String = { _, _ in "" }

    /// 插件内的本地化入口：只把宿主那一个闭包包一层。
    ///
    /// 为什么保留 `L(...)` 这个形状：`Tests/LocalizationFormatArgumentTests` 按源码树认
    /// 「`.key` + 实参」的配对，换成 `provider(.key, [x])` 那种写法，判据一处也认不出，
    /// 两个占位符台账条目当场变「陈旧」—— 覆盖会悄悄少掉。
    ///
    /// 为什么不是 `private`：42 个操作在**另外三个文件**的 extension 里（类型与操作分文件，
    /// 好让「状态在哪」一眼可见）—— `private` 只到本文件。
    nonisolated func L(_ key: LKey, _ arguments: CVarArg...) -> String {
        textProvider(key, arguments)
    }

    public init() {}

    // MARK: - 状态（唯一持有者）

    /// 对象树刷新令牌：建库 / 改表 / 删库之后自增，驱动视图重新加载根节点。
    @Published public var metadataRevision = 0

    /// 正在读外键的表（避免同一张表被几次刷新同时查询）。
    public var loadingForeignKeyTables: Set<String> = []

    /// 数据任务执行历史（`task-runs.jsonl`，追加式）。
    @Published public var dataTaskRuns: [TaskRunRecord] = []
    /// 数据任务面板内的错误（读取 / 执行失败）。
    @Published public var dataTaskError: String?
    /// 执行历史的落点（Core 的 actor，一个进程一份）。
    public let dataTaskStore = DataTaskStore.shared
    /// 上次成功执行时刻（调度器判重依据；从执行历史重建，不额外落盘）。
    public var dataTaskLastSuccessfulRuns: [UUID: Date] = [:]

    /// 整表 / 整库导出的小结（sheet 的数据源）。
    @Published public var tableExportSummary: TableExportSummary?

    /// 导入面板的错误 / 提示 / 句柄 / 探针缝。
    @Published public var importError: String?
    @Published public var importMessage: String?
    public var importTask: Task<Void, Never>?
    /// 导入往哪儿写（探针缝）：`nil` = 按连接真连（生产）。
    public var importServiceOverride: (any DatabaseService)?

    /// 磁盘已变、但页签里有未保存改动的那些页签（不许悄悄覆盖）。
    @Published public var diskChangedTabIDs: Set<UUID> = []

    // MARK: - 计算属性（读宿主那几格）

    /// 许可证状态的一句话（`LicenseLoader.summary` 是唯一出处，语言由宿主给）。
    public var licenseSummary: String {
        guard let host else { return "" }
        return LicenseLoader.summary(for: host.licenseLoad, language: host.uiLanguage)
    }

    /// 当前生效的执行安全策略（生产标签强制高危确认 —— 与 `ExecutionSafety` 同一口径）。
    public var executionSafetyPolicy: ExecutionSafetyPolicy {
        guard let host else {
            return ExecutionSafetyPolicy.policy(for: ConnectionAppearance())
        }
        return ExecutionSafetyPolicy.policy(
            for: host.selectedConnection?.appearance ?? ConnectionAppearance(),
            isEnabled: host.isSafeModeEnabled,
            confirmAllWrites: host.isConfirmAllWritesEnabled,
            // 只读是连接的属性，不受 Safe Mode 开关影响
            isReadOnly: host.selectedConnection?.isReadOnly ?? false
        )
    }

    // MARK: - 只在真的变了才写

    /// 宿主那一侧的 `setIfChanged(_:_:)` 是泛型 + `KeyPath<AppState, _>`，跨 target 用不了
    /// ⇒ 判定搬到这里：一次 `loadDatabases` 要写四格，每一格都不该在自己没变时触发一次重绘。
    func setIfChanged<T: Equatable>(_ current: T, _ value: T, _ write: (T) -> Void) {
        guard current != value else { return }
        write(value)
    }
}

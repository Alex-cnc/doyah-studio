import Foundation
import Combine
import DoyahCore
import DoyahPlatform

/// 宿主要替导入导出族做的事（**方向：导入导出族 ⇒ 宿主**，只在需要宿主能力时回调）。
///
/// 与连接族 / 待办族同一套手法：用协议而不是把 `AppState` 传进来 —— 传具体类等于把宿主
/// 又焊死在插件里。这张表就是「这一族到底向宿主借了什么」的完整清单：连接与库、
/// 建连 / 跑语句、元数据子节点、备份执行器、回执落盘、页签日志、文案与错误措辞、云同步销账。
@MainActor
public protocol ExportHost: AnyObject {
    /// 当前选中的连接（备份兼容性诊断、数据任务产物、合成数据方言都按它判定）。
    var selectedConnection: ConnectionConfig? { get }
    /// 全部连接（结果导出的 INSERT 方言按页签绑定的那条取）。
    var connections: [ConnectionConfig] { get }
    /// 已经取到的服务器读数（备份兼容性诊断**不再建新连接**，读这一份）。
    var serverInfos: [UUID: ServerInfo] { get }

    /// 数据任务读源表用的方言（宿主按当前连接与目标库决定）。
    var dataTaskDialect: any SQLDialect { get }

    /// 页签当前生效的连接：优先用它自己最近一次执行用的连接，否则退回选中的连接。
    func connection(for connectionID: UUID?) -> ConnectionConfig?

    /// 当前查询目标数据库（宿主按上下文栏与连接配置决定）。
    func queryDatabase(for configuration: ConnectionConfig) -> String

    /// 取得（必要时建立）指向指定数据库的连接。
    func ensureService(for configuration: ConnectionConfig, database: String?) async throws -> any DatabaseService

    /// 「执行一条语句、只取最后一个结果集」（游标的 `BEGIN` / `DECLARE` / `CLOSE` / `COMMIT`
    /// 都没有结果集，`runSingleQuery` 会把它们当错误 —— 这条是那件事的唯一出口，归宿主）。
    func runTakingLastResultSet(_ sql: String, service: any DatabaseService) async throws -> QueryResult

    /// 对象树的子节点（整库导出的名单来源，与树**同一个**取数方法）。
    func loadMetadataChildren(of object: DatabaseObject) async throws -> [DatabaseObject]

    /// 为什么这次**不能**走流式（手工事务 / 多语句 / 不是查询）；能走时返回 `nil`。
    /// 判定要读宿主的事务表与连接表，所以留在宿主；插件只拿「能 / 不能 + 理由」。
    func streamingExportRefusal(forConnectionID connectionID: UUID?, database: String?, sql: String) -> String?

    /// 跑一个外部程序并收集输出（备份工具的 `--version` 探测）。
    func runExternalProcess(executable: String, arguments: [String]) async -> String

    /// 上剪贴板（成功 / 失败的那一句人话由宿主给）。
    func putReceiptsOnPasteboard(_ text: String, count: Int)

    /// 回执册落盘（**唯一**写盘出口：`.atomic` 与状态栏那句都在宿主那一处）。
    func writeReceipts(_ log: ExecutionReceiptLog, to url: URL) -> Bool

    /// 把一句人话写进**页签的**下方面板（导出的进度与去向写在那里 —— 全局状态栏没有视图在读）。
    func reportTabStatus(_ message: String, for tabID: UUID)

    /// 把生成的 SQL 放进新页签（不覆盖、不执行）。
    func insertSQLInNewTab(_ sql: String, status: String?)

    /// 状态栏 / 错误条：这一族只报「该说什么」，怎么呈现归宿主。
    func reportStatus(_ text: String)
    func reportError(_ text: String)

    /// 取一条本地化文案 —— **跨线程可调**的那一版。**插件不许自己 `L(...)`**：`L` 与
    /// `LocalizationManager` 是宿主基础设施（还要驱动 AppKit 系统菜单），搬进插件等于把 UI 层拖进来。
    ///
    /// 为什么不是一个 `func text(_:_:)`：回执文案里的**值格式闭包**是 `@Sendable` 的
    /// （渲染可能发生在别的线程），从那种闭包里调主线程隔离的方法就是 `ActorIsolatedCall`。
    /// 宿主这一侧的实现就是全局 `L(...)`（它本来就线程安全，只读当前语言表）。
    nonisolated var textResolver: @Sendable (LKey, [CVarArg]) -> String { get }

    /// 把错误翻成人话（口径在宿主的 `ErrorPresenter`，它自己会取当前语言）。
    func errorText(for error: Error) -> String

    /// 冲突副本销账（有会话走同步服务，没有会话直接改状态文件 —— 两条路都在宿主）。
    func resolveSyncConflictCopy(_ copy: CloudConflictCopy, newRevision: Int?)
    /// 销账之后把冲突面重新投影一次。
    func refreshSyncConflicts()
}

/// **导入导出族**（`DoyahExportCore`）：CSV / JSON / TSV / Markdown / INSERT / XLSX 导出、
/// 备份与逐段恢复、整库导出、外发日志导出、执行回执的复制与导出、冲突副本销账。
///
/// 这一族原先长在 `AppState` 上（`extension AppState`，469 行 / 16 个函数，状态散在宿主
/// 6,423 行的类体里）；本片把它搬成**独立对象**：9 个状态由它自己声明与持有，宿主只留一个引用
/// + 一个 `ExportHost`。
///
/// 为什么搬它：它是八族里**最没有理由留在宿主**的一族 —— 除了「连库 / 跑语句 / 取文案」这几件
/// 必须由宿主办的事，其余全是对 Core 纯函数的接线。搬完之后它可以单独编译、单独判，
/// 再也不会有人把「导出」顺手写进 `AppState`。
@MainActor
public final class ExportFeature: ObservableObject {

    // MARK: - 宿主

    /// 宿主（弱引用：宿主持有本对象，本对象不许反过来持有宿主）。
    public weak var host: (any ExportHost)?

    /// 文案出口（装配时由宿主从 `textResolver` 挂进来，与 `host` 同一处赋值）。
    ///
    /// **`nonisolated(unsafe)` 的理由**：回执文案里的值格式闭包是 `@Sendable` 的（渲染可能在别的线程），
    /// 它们要调 `L(...)`，而实例方法默认主线程隔离 ⇒ 只能让这一个「只读闭包」跨线程可读。
    /// 它是**装配期写一次、运行期只读**，因此不存在并发写；宿主那一侧的实现本来就是全局 `L(...)`。
    public nonisolated(unsafe) var textProvider: @Sendable (LKey, [CVarArg]) -> String = { _, _ in "" }

    /// 插件内的本地化入口：只把宿主那一个闭包包一层。
    ///
    /// 为什么保留 `L(...)` 这个形状：`Tests/LocalizationFormatArgumentTests` 按源码树认
    /// 「`.key` + 实参」的配对，插件里换成 `provider(.key, [x])` 那种写法，判据就一处也认不出，
    /// 两个占位符台账条目当场变「陈旧」—— 覆盖会悄悄少两条。形状照旧，翻译仍在宿主。
    ///
    /// 为什么不是 `private`：16 个操作在**另一个文件**的 extension 里（类型与操作分文件，
    /// 好让「状态在哪」一眼可见）—— `private` 只到本文件，`fileprivate` 同样到不了。
    nonisolated func L(_ key: LKey, _ arguments: CVarArg...) -> String {
        textProvider(key, arguments)
    }

    public init() {}

    // MARK: - 状态（唯一持有者）

    /// 备份 / 恢复的执行日志（逐行追加；面板直接显示它 —— 与 CLI 是同一份输出）。
    @Published public var backupRestoreLog: [String] = []
    /// 正在执行（面板据此把按钮换成进度指示）。
    @Published public var isBackupRunning = false

    /// 统一外发日志面板的读数（NFR-SEC-08）。面板与「导出」都读这一份。
    @Published public var egressEntries: [EgressEntry] = []
    @Published public var egressMessage: String?
    @Published public var egressError: String?

    /// 合成数据面板上的错误 / 提示（与其它面板一致：不弹窗打断，就地显示）。
    @Published public var syntheticDataError: String?

    /// 外发日志的落点（`EgressLog` 是 Core 的 actor，一个进程一份）。
    /// 面板刷新 / 清空 / 导出三条路都从这里取 —— 换成一个实例就全换。
    public let egressLog = EgressLog.shared

    // MARK: - 执行器（探针缝）

    /// 备份 / 恢复**起子进程用的执行器**。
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
    public var backupRunner: any ExternalProcessRunner = EgressRecordingProcessRunner(
        origin: "数据库 · 备份 / 恢复（外部程序）",
        wrapped: FoundationProcessRunner()
    )

    // MARK: - 结果导出的两条路径（FR-RES-06）

    /// 结果行数超过这个值才走流式（游标逐页）导出。
    ///
    /// 为什么要有阈值而不是"一律流式"：小结果集走游标要额外发 `BEGIN` / `DECLARE` / `CLOSE` / `COMMIT`
    /// 四条语句，**日常导出反而变慢**；而流式的收益（峰值内存与行数无关）只在结果很大时才成立。
    /// 5000 行是"人的日常"与"大结果集"之间的一条线：结果表自己的分页默认档也在同一量级。
    public static let streamingExportRowThreshold = 5_000
    /// 游标每页取多少行（与 CLI 的默认档一致）。
    public static let streamingExportPageSize = CursorPaging.defaultPageSize

    // MARK: - 回执文案

    /// 回执渲染要用的文案 —— **唯一出处**（Core 里没有面向用户的字面量，这里把语言表搬过去）。
    public var receiptLabels: ExecutionReceipt.ReceiptLabels {
        ExecutionReceipt.ReceiptLabels(
            title: L(.receiptTitle),
            executedAt: L(.receiptExecutedAt),
            outcome: L(.receiptOutcome),
            duration: L(.receiptDuration),
            durationFormat: { self.L(.receiptSeconds, $0) },
            affectedRows: L(.receiptAffectedRows),
            affectedRowsUnmeasured: L(.receiptAffectedUnmeasured),
            statements: L(.receiptStatements),
            connection: L(.receiptConnection),
            database: L(.receiptDatabase),
            scope: L(.receiptScope),
            results: L(.receiptResults),
            resultsFormat: { self.L(.receiptResultsFormat, $0, $1, $2) },
            resultsTruncated: { self.L(.receiptResultsTruncated, $0) },
            error: L(.receiptError),
            sql: L(.receiptSQL),
            redaction: L(.receiptRedaction),
            redactionFormat: { self.L(.receiptRedactionFormat, $0, $1, $2) },
            outcomes: [
                .succeeded: L(.receiptOutcomeSucceeded),
                .failed: L(.receiptOutcomeFailed),
                .cancelled: L(.receiptOutcomeCancelled),
                .refused: L(.receiptOutcomeRefused)
            ]
        )
    }
}

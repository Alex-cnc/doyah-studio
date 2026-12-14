import XCTest
@testable import DoyahCore
import DoyahPlatform
import DoyahExportCore

/// 导出族**真的出了宿主**的判据（第四批真分层）。
///
/// 判据口径与连接族 / 待办族同一套（`Tests/ConnectionModuleBoundaryTests.swift`）：
/// 不看「文件多大」，只看三件事 ——
///   ① 状态**声明**在插件里，宿主里那份已经删掉（源码树判据，读的是两边真实文本）；
///   ② 宿主那一侧只剩转发（`get { exportFeature.x } set { … }`），不许再有自己的一份存储；
///   ③ 搬家最容易悄悄丢的那几处**行为**仍然发生：执行器注入缝还接在插件上、文案仍走宿主的语言表、
///      失败时仍然报得出「为什么」。
final class ExportModuleBoundaryTests: XCTestCase {

    private var root: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // Tests/
            .deletingLastPathComponent()   // 仓根
    }

    private func text(_ relative: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8)
    }

    private var featureSources: [String] {
        [
            "Plugins/Export/Sources/ExportFeature.swift",
            "Plugins/Export/Sources/ExportFeature+Operations.swift",
            "Plugins/Export/Sources/ExportTab.swift"
        ]
    }

    // MARK: - ① 状态声明归插件

    /// 宿主里**不许**再声明这一族的状态；一旦有人把 `@Published var egressEntries` 加回去，
    /// 两处各存一份，界面上就会看见「点了导出面板不刷新」这一类最难查的毛病。
    func testHostNoLongerDeclaresExportState() throws {
        let host = try text("App/AppState.swift")
        for declaration in [
            "@Published internal(set) var backupRestoreLog",
            "@Published internal(set) var isBackupRunning",
            "@Published var egressEntries: [EgressEntry]",
            "@Published var egressMessage: String?",
            "@Published var egressError: String?",
            "@Published var syntheticDataError: String?",
            "let egressLog = EgressLog.shared",
            "var backupRunner: any ExternalProcessRunner = EgressRecordingProcessRunner(",
            "static let streamingExportRowThreshold",
            "static let streamingExportPageSize",
            "var receiptLabels: ExecutionReceipt.ReceiptLabels"
        ] {
            XCTAssertFalse(host.contains(declaration),
                           "宿主里又出现了导出族状态的声明：\(declaration)")
        }
    }

    /// 插件里必须**真的**声明它们（不是靠宿主传进来的一份副本）。
    func testFeatureDeclaresExportState() throws {
        var feature = ""
        for path in featureSources { feature += try text(path) }
        for declaration in [
            "@Published public var backupRestoreLog: [String] = []",
            "@Published public var isBackupRunning = false",
            "@Published public var egressEntries: [EgressEntry] = []",
            "@Published public var egressMessage: String?",
            "@Published public var egressError: String?",
            "@Published public var syntheticDataError: String?",
            "public var backupRunner: any ExternalProcessRunner = EgressRecordingProcessRunner(",
            "public static let streamingExportRowThreshold = 5_000",
            "public var receiptLabels: ExecutionReceipt.ReceiptLabels"
        ] {
            XCTAssertTrue(feature.contains(declaration),
                          "插件里找不到状态声明：\(declaration)")
        }
    }

    // MARK: - ② 宿主只剩转发

    /// 宿主那一侧只能是转发（`get` 指向 `exportFeature`），不许再有自己的一份存储；
    /// 转发壳是计算属性 ⇒ 里面不该出现 `@Published`（那会变成第二份存储）。
    func testHostOnlyForwardsExportState() throws {
        let forwarder = try text("App/Features/Export/AppState+Export.swift")
        for forward in [
            "get { exportFeature.backupRestoreLog }",
            "get { exportFeature.isBackupRunning }",
            "get { exportFeature.egressEntries }",
            "get { exportFeature.egressMessage }",
            "get { exportFeature.egressError }",
            "get { exportFeature.syntheticDataError }",
            "get { exportFeature.backupRunner }",
            "exportFeature.receiptLabels"
        ] {
            XCTAssertTrue(forwarder.contains(forward),
                          "宿主没有转发这一条 ⇒ 要么又存了一份，要么调用点还在读旧字段：\(forward)")
        }
        XCTAssertEqual(
            forwarder.components(separatedBy: "@Published").count - 1, 0,
            "转发壳里出现了 @Published ⇒ 状态又被存回了宿主"
        )
    }

    // MARK: - ③ 行为：搬家之后那几条路仍然走得通

    /// 假宿主：只记「谁被叫过、叫什么」，用来证明插件确实把该宿主办的事交回去。
    @MainActor
    private final class SpyHost: ExportHost {
        var statuses: [String] = []
        var errors: [String] = []
        var insertedSQL: [String] = []
        /// 文案键的读数（`textResolver` 是 `nonisolated` 的，所以用带锁的小账本记）。
        let keyLog = KeyLog()

        var selectedConnection: ConnectionConfig?
        var connections: [ConnectionConfig] = []
        var serverInfos: [UUID: ServerInfo] = [:]
        var dataTaskDialect: any SQLDialect { PostgresDialect() }

        nonisolated var textResolver: @Sendable (LKey, [CVarArg]) -> String {
            { [keyLog] key, _ in
                keyLog.append(key)
                return key.rawValue
            }
        }

        func connection(for connectionID: UUID?) -> ConnectionConfig? { nil }
        func queryDatabase(for configuration: ConnectionConfig) -> String { configuration.database ?? "" }
        func ensureService(for configuration: ConnectionConfig, database: String?) async throws -> any DatabaseService {
            throw AppError.notConnected
        }
        func runTakingLastResultSet(_ sql: String, service: any DatabaseService) async throws -> QueryResult {
            QueryResult()
        }
        func loadMetadataChildren(of object: DatabaseObject) async throws -> [DatabaseObject] { [] }
        func streamingExportRefusal(forConnectionID connectionID: UUID?, database: String?, sql: String) -> String? { nil }
        func runExternalProcess(executable: String, arguments: [String]) async -> String { "" }
        func putReceiptsOnPasteboard(_ text: String, count: Int) {}
        func writeReceipts(_ log: ExecutionReceiptLog, to url: URL) -> Bool { true }
        func reportTabStatus(_ message: String, for tabID: UUID) {}
        func insertSQLInNewTab(_ sql: String, status: String?) { insertedSQL.append(sql) }
        func reportStatus(_ text: String) { statuses.append(text) }
        func reportError(_ text: String) { errors.append(text) }
        func errorText(for error: Error) -> String { error.localizedDescription }
        func resolveSyncConflictCopy(_ copy: CloudConflictCopy, newRevision: Int?) {}
        func refreshSyncConflicts() {}
    }

    /// 备份执行的一条命令仍然从**插件的**注入缝走、日志仍然逐行落到插件状态上。
    @MainActor
    func testBackupRunStillGoesThroughTheFeatureRunner() async {
        let feature = ExportFeature()
        let host = SpyHost()
        feature.host = host
        feature.textProvider = host.textResolver

        let runner = FakeRunner()
        feature.backupRunner = runner

        let plan = BackupPlan(
            kind: .dump,
            target: BackupCommand.Target(host: "127.0.0.1", port: 5432, user: "postgres", database: "shop"),
            format: .custom,
            filePath: "/tmp/shop.dump",
            noOwner: true,
            clean: true
        )
        let code = await feature.runBackupPlan(plan, password: "p@ss w0rd")

        XCTAssertEqual(code, 0, "备份成功却报了非零退出码")
        XCTAssertEqual(runner.count, 1, "一次备份应当只起一条命令（实际 \(runner.count) 条）")
        XCTAssertEqual(runner.firstCommand, "pg_dump")
        XCTAssertFalse(feature.isBackupRunning, "跑完之后「正在执行」没有落回去")
        XCTAssertTrue(feature.backupRestoreLog.contains { $0.hasPrefix("完成：") },
                      "成功之后没有「完成」那一句：\(feature.backupRestoreLog)")
        // 第一条日志是「这次跑的命令」那句 —— 它现在从宿主的语言表取（插件不持有字面量）。
        XCTAssertEqual(host.keyLog.first, .backupRestoreLogCommand,
                       "执行日志第一句没有走宿主的语言表")
    }

    /// 「没有可复制的回执」那句仍然报给宿主（不是插件自己攒的字符串）。
    @MainActor
    func testEmptyReceiptCopyExplainsItselfThroughHost() {
        let feature = ExportFeature()
        let host = SpyHost()
        feature.host = host
        feature.textProvider = host.textResolver

        feature.copyReceipts(tab: nil)

        XCTAssertEqual(host.statuses, [LKey.receiptCopyEmpty.rawValue],
                       "空回执册没有把「没有可复制的回执」交回宿主：\(host.statuses)")
    }

    /// 没有选中连接时，「把合成数据放进新页签」给的是同一句可操作的提示，且**一句 SQL 都不生成**。
    @MainActor
    func testSyntheticInsertWithoutConnectionRefusesThroughHost() {
        let feature = ExportFeature()
        let host = SpyHost()
        feature.host = host
        feature.textProvider = host.textResolver

        let spec = SyntheticTableSpec(table: "orders", schema: nil, columns: [], rowCount: 1, seed: 1)
        feature.exportSyntheticInsert(spec, rows: [["1"]], overwrite: false)

        XCTAssertEqual(feature.syntheticDataError, LKey.stateSelectConnectionFirst.rawValue,
                       "没有连接时没有给出「先选连接」那一句")
        XCTAssertTrue(host.insertedSQL.isEmpty, "没有连接却仍然生成了 SQL 页签")
    }

    // MARK: - 夹具

    /// 文案键的小账本（`textResolver` 是 `@Sendable` 的，读数要能跨线程安全地记）。
    private final class KeyLog: @unchecked Sendable {
        private let lock = NSLock()
        private var keys: [LKey] = []

        func append(_ key: LKey) {
            lock.lock()
            keys.append(key)
            lock.unlock()
        }

        var first: LKey? {
            lock.lock()
            defer { lock.unlock() }
            return keys.first
        }
    }

    /// 只数「起了几条命令、第一条是什么」——这条用例不判 argv，argv 由
    /// `TestsUISnapshot/BackupRestoreImportProbeTests` 逐字钉住（那边走的是真 `AppState` 转发壳）。
    private final class FakeRunner: ExternalProcessRunner, @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [String] = []

        var count: Int {
            lock.lock()
            defer { lock.unlock() }
            return recorded.count
        }

        var firstCommand: String? {
            lock.lock()
            defer { lock.unlock() }
            return recorded.first
        }

        func run(
            executable: String,
            arguments: [String],
            environment: [String: String],
            onOutput: @escaping @Sendable (String) -> Void
        ) async throws -> Int32 {
            lock.lock()
            recorded.append(executable)
            lock.unlock()
            onOutput("dumped")
            return 0
        }
    }
}

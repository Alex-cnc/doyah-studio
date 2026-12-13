import XCTest
@testable import DoyahCore
import DoyahPlatform
import DoyahConnectionCore

/// 连接族**真的出了宿主**的判据（第一批真分层样板）。
///
/// 为什么这几条值得单独写：上一批「按名字切文件」交过一回差 —— 文件换了名、`extension AppState`
/// 还是同一个 target，用户当场反问「这几个功能区分这么明显，你竟然把所有功能塞在一个对象里？」。
/// 所以这一批的验收不许再看「文件多大」，只看三件事：
///   ① 状态**声明**在插件里，宿主里那份已经删掉（源码树判据，读的是两边真实文本）；
///   ② 插件的状态**不是**宿主的转发壳：宿主里只有 `var x { get { feature.x } set { … } }`；
///   ③ 换连接那次 didSet 的宿主副作用（结算事务 / 记选中 / 作废建库结论）仍然发生 ——
///      搬家中最容易悄悄丢的就是这一圈回调。
final class ConnectionModuleBoundaryTests: XCTestCase {

    private var root: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // Tests/
            .deletingLastPathComponent()   // 仓根
    }

    private func text(_ relative: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8)
    }

    // MARK: - ① 状态声明归插件

    /// 宿主里**不许**再声明这八个状态；一旦有人把 `@Published var connections` 加回去，
    /// 两处各存一份，界面上就会看见「改了列表不刷新」这一类最难查的毛病。
    func testHostNoLongerDeclaresConnectionState() throws {
        let host = try text("App/AppState.swift")
        for declaration in [
            "@Published var connections: [ConnectionConfig]",
            "@Published internal(set) var collapsedConnectionGroups",
            "@Published var selectedConnectionID",
            "@Published var canCreateDatabase",
            "@Published internal(set) var keepAliveRecord",
            "@Published internal(set) var objectTreeConnectionState",
            "var sshTunnels: [UUID: SSHTunnelProcess]",
        ] {
            XCTAssertFalse(host.contains(declaration),
                           "宿主里又出现了连接族状态的声明：\(declaration)")
        }
    }

    /// 插件里必须**真的**声明它们（不是靠宿主传进来的一份副本）。
    func testFeatureDeclaresConnectionState() throws {
        let feature = try text("Plugins/Connection/Sources/ConnectionFeature.swift")
        for declaration in [
            "@Published public var connections: [ConnectionConfig]",
            "@Published public var collapsedConnectionGroups: Set<String>",
            "@Published public var selectedConnectionID: ConnectionConfig.ID?",
            "@Published public var canCreateDatabase: Bool?",
            "@Published public var keepAliveRecord",
            "@Published public var objectTreeConnectionState: ConnectionState",
        ] {
            XCTAssertTrue(feature.contains(declaration),
                          "插件里找不到状态声明：\(declaration)")
        }
    }

    // MARK: - ② 宿主只剩转发

    /// 宿主那一侧只能是转发（`get`/`set` 都指向 `connectionFeature`），不许再有自己的一份存储。
    func testHostOnlyForwardsConnectionState() throws {
        let forwarder = try text("App/Features/Connection/AppState+Connection.swift")
        XCTAssertTrue(forwarder.contains("get { connectionFeature.connections }"),
                      "宿主没有转发 connections ⇒ 要么又存了一份，要么调用点还在读旧字段")
        XCTAssertTrue(forwarder.contains("get { connectionFeature.selectedConnectionID }"),
                      "宿主没有转发 selectedConnectionID")
    }

    // MARK: - ③ 换连接那次 didSet 的宿主副作用还在

    /// 假宿主：只记「谁被叫过几次」，用来证明插件确实把副作用交回宿主。
    @MainActor
    private final class SpyHost: ConnectionHost {
        var invalidated: [UUID] = []
        var settled: [UUID?] = []
        var canCreateUnknownCount = 0
        var statuses: [String] = []
        var errors: [String] = []
        var isKeepAliveEnabled = false
        var keepAliveIntervalSeconds = 30
        var uiLanguage: AppLanguage = .simplifiedChinese
        var keepAliveTargets_: [KeepAliveTarget] = []

        func invalidateService(for connectionID: UUID) { invalidated.append(connectionID) }
        func settleTransactions(leaving connectionID: UUID?) { settled.append(connectionID) }
        func setCanCreateDatabaseUnknown() { canCreateUnknownCount += 1 }
        func reportStatus(_ text: String) { statuses.append(text) }
        func reportError(_ text: String) { errors.append(text) }
        func reportTunnelFailure(tunnel: String, error: Error) { errors.append(tunnel) }
        func text(_ key: LKey, _ arguments: [CVarArg]) -> String { key.rawValue }
        func errorText(for error: Error) -> String { error.localizedDescription }
        func logLine(_ text: String) {}
        func keepAliveTargets() -> [KeepAliveTarget] { keepAliveTargets_ }
    }

    @MainActor
    func testSelectionChangeStillRunsHostSideEffects() {
        let feature = ConnectionFeature(
            store: .shared,
            secretStore: FileSecretStore(),
            agentKeyStore: FileAgentSecretStore()
        )
        let host = SpyHost()
        feature.host = host

        let first = UUID()
        let second = UUID()
        feature.selectedConnectionID = first
        let settledAfterFirst = host.settled.count
        feature.selectedConnectionID = second

        XCTAssertEqual(settledAfterFirst, 1, "换连接必须结算旧连接上未提交的手工事务")
        XCTAssertEqual(host.settled.count, 2, "第二次换连接也要结算")
        XCTAssertEqual(host.canCreateUnknownCount, 2, "换连接后建库权限结论必须作废")
    }

    /// 折叠状态：写入口只有 `setConnectionGroup`，读走 `isConnectionGroupCollapsed`。
    @MainActor
    func testCollapseStateIsOwnedByFeature() {
        let feature = ConnectionFeature(
            store: .shared,
            secretStore: FileSecretStore(),
            agentKeyStore: FileAgentSecretStore()
        )
        XCTAssertFalse(feature.isConnectionGroupCollapsed("生产"))
        feature.setConnectionGroup("生产", collapsed: true)
        XCTAssertTrue(feature.isConnectionGroupCollapsed("生产"))
        feature.setConnectionGroup("生产", collapsed: false)
        XCTAssertFalse(feature.isConnectionGroupCollapsed("生产"))
    }

    /// 保活：判定在插件、发语句在宿主 —— 关掉开关时宿主一次都不该被叫。
    @MainActor
    func testKeepAliveRespectsHostSwitchAndPingsThroughHost() async {
        let feature = ConnectionFeature(
            store: .shared,
            secretStore: FileSecretStore(),
            agentKeyStore: FileAgentSecretStore()
        )
        let host = SpyHost()
        feature.host = host

        final class Counter: @unchecked Sendable { var pings = 0; var marks = 0 }
        let counter = Counter()
        host.keepAliveTargets_ = [
            KeepAliveTarget(
                lastActivity: Date(timeIntervalSince1970: 0),
                ping: { counter.pings += 1 },
                markActive: { _ in counter.marks += 1 }
            )
        ]

        host.isKeepAliveEnabled = false
        await feature.keepAliveTick()
        XCTAssertEqual(counter.pings, 0, "开关关着还发心跳")

        host.isKeepAliveEnabled = true
        await feature.keepAliveTick()
        XCTAssertEqual(counter.pings, 1, "开关开着应发一次心跳")
        XCTAssertEqual(counter.marks, 1, "心跳成功必须把活动时刻记回去，否则会连发")
    }
}

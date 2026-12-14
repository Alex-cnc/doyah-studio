import Foundation

/// 连接缓存键：同一个「已保存连接」可以在多个数据库上各持有一条连接。
///
/// **随工作区族搬出宿主**（2026-12-14）：事务表（`transactionSessions`）归工作区独占，
/// 它的键就是这一枚；`AppState` 里留 `typealias ServiceKey = DoyahWorkspaceCore.ServiceKey`，
/// 旧的 `ServiceKey` / `AppState.ServiceKey` 读法仍成立。
public struct ServiceKey: Hashable, Sendable {
    public let connectionID: UUID
    public let database: String

    public init(connectionID: UUID, database: String) {
        self.connectionID = connectionID
        self.database = database
    }
}

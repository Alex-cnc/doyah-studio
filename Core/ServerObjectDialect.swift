import Foundation

// 从 `Core/ServerObjects.swift` 拆出 · `ServerObjectDialect` 协议 + 默认实现（2026-12-19 大文件拆层第二批；每文件 ≤2 个顶层类型以满足 `check-layer-deps.py`）。

import Foundation

// 从 `Core/ServerObjects.swift` 拆出的**方言能力**段（2026-12-19 大文件拆层第二批）：
// `ServerObjectDialect` 协议 + 默认实现 + 三端方言（PostgreSQL / GBase / 工厂）。
// 判据：`check-code-shape.py` 文件硬顶 800 有效行（拆前本文件 946）。

// MARK: - 方言能力

/// 服务器级对象的方言能力（FR-SESS-03）。
///
/// 为什么**另立**协议而不是往 `SQLDialect` 上加方法：本轮任务限定只新建文件、不改既有协议。
/// 做法与 `DatabaseStats` 的 `databaseStatsQuery(_:limit:)` 完全一致 —— 这是一条「能力开口」：
/// - 支持的方言返回 SQL；
/// - 不支持的方言返回 `nil` + 一句可读中文（`unsupportedReason(for:)`），由上层翻成人话。
///
/// 关键纪律：**不支持就是不发 SQL**。发一条必定报错的 `CREATE TABLESPACE` 过去，
/// 用户看到的是数据库报的语法 / 权限错误 —— 那会把「这个功能对你不可用」误报成「你的库坏了」。
public protocol ServerObjectDialect: Sendable {
    var databaseType: DatabaseType { get }
    var identifierQuote: String { get }
    func quoteIdentifier(_ identifier: String) -> String
    /// 字符串字面量（口令 / 目录路径）。转义规则**按方言走**：PG 只需把 `'` 翻倍，
    /// MySQL 协议族还要把反斜杠转义（否则 `\` 会被当成转义前缀吃掉）。
    func stringLiteral(_ value: String) -> String

    /// 列出某类对象的查询；nil = 该方言没有这个概念。
    func listQuery(for kind: ServerObjectKind, limit: Int) -> String?
    /// 该查询是否只是**近似物**（例如 MySQL 协议族用 `mysql.user` 近似角色）；返回说明即为近似。
    func approximationNote(for kind: ServerObjectKind) -> String?
    /// 不支持时的可读中文说明；支持时返回 nil。
    func unsupportedReason(for kind: ServerObjectKind) -> String?

    // 写操作（DCL / DDL）。返回 nil = 该方言不支持这个操作。
    func createRoleStatement(_ spec: RoleSpec) -> String?
    func alterRoleStatement(name: String, host: String, password: String?, canLogin: Bool?, isSuperuser: Bool?) -> String?
    func renameRoleStatement(name: String, host: String, newName: String) -> String?
    func dropRoleStatement(name: String, host: String) -> String?

    func createTablespaceStatement(_ spec: TablespaceSpec) -> String?
    func dropTablespaceStatement(name: String) -> String?

    func createExtensionStatement(_ spec: ExtensionSpec) -> String?
    func dropExtensionStatement(name: String) -> String?

    // 能力开关：让通用层能在**发 SQL 之前**给出准确的拒绝理由，而不是等数据库报错。
    /// 建账号是否必须给初始口令（MySQL 协议族 `CREATE USER … IDENTIFIED BY` 必须）。
    var requiresPasswordForRoleCreation: Bool { get }
    /// 是否支持「不可登录」的角色（MySQL 协议族的账号一律可登录）。
    var supportsNoLoginRole: Bool { get }
    /// 是否支持在 CREATE ROLE 里直接给超级用户开关（MySQL 协议族没有）。
    var supportsRoleSuperuserFlag: Bool { get }
}

public extension ServerObjectDialect {
    var requiresPasswordForRoleCreation: Bool { false }
    var supportsNoLoginRole: Bool { true }
    var supportsRoleSuperuserFlag: Bool { true }
    func approximationNote(for kind: ServerObjectKind) -> String? { nil }
    func unsupportedReason(for kind: ServerObjectKind) -> String? { nil }
}

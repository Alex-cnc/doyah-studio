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

/// 建角色 / 账号的参数（GBase 的账号带来源主机，故单列 `host`）。
public struct RoleSpec: Equatable, Sendable {
    public var name: String
    public var password: String?
    public var canLogin: Bool
    public var isSuperuser: Bool
    /// MySQL 协议族的账号主机（默认 `%`，即任意主机）；PG 忽略此字段。
    public var host: String

    public init(
        name: String,
        password: String? = nil,
        canLogin: Bool = true,
        isSuperuser: Bool = false,
        host: String = "%"
    ) {
        self.name = name
        self.password = password
        self.canLogin = canLogin
        self.isSuperuser = isSuperuser
        self.host = host
    }
}

/// 建表空间的参数。
public struct TablespaceSpec: Equatable, Sendable {
    public var name: String
    public var location: String

    public init(name: String, location: String) {
        self.name = name
        self.location = location
    }
}

/// 安装扩展的参数。
public struct ExtensionSpec: Equatable, Sendable {
    public var name: String
    public var schema: String?
    public var version: String?

    public init(name: String, schema: String? = nil, version: String? = nil) {
        self.name = name
        self.schema = schema
        self.version = version
    }
}

/// PostgreSQL 方言：角色走 `pg_roles`，表空间走 `pg_tablespace`，扩展走 `pg_extension`。
public struct PostgresServerObjectDialect: ServerObjectDialect {
    public let databaseType: DatabaseType = .postgresql
    public let identifierQuote = "\""

    public init() {}

    public func quoteIdentifier(_ identifier: String) -> String {
        "\"\(identifier.replacingOccurrences(of: "\"", with: "\"\""))\""
    }

    /// PG 的 `standard_conforming_strings` 默认开启：反斜杠是普通字符，只有 `'` 需要翻倍。
    public func stringLiteral(_ value: String) -> String {
        "'\(value.replacingOccurrences(of: "'", with: "''"))'"
    }

    /// 只读浏览查询。
    ///
    /// 三处细节：
    /// 1. 角色注释在**共享**目录 `pg_shdescription` 里，故用 `shobj_description`；
    ///    扩展注释在库内目录 `pg_description`，用 `obj_description` —— 用错函数只会拿到 NULL。
    /// 2. 表空间的 `location` 用 `pg_tablespace_location(oid)`（9.2+），
    ///    `pg_default` / `pg_global` 会返回空串（解析层把空串当"没有这个属性"）。
    /// 3. 全部 `ORDER BY` + `LIMIT`：服务器级对象通常不多，但排序是"顺序稳定"的前提，
    ///    上限则防止某个实例上几千个角色把列表撑爆。
    public func listQuery(for kind: ServerObjectKind, limit: Int) -> String? {
        let bounded = max(1, limit)
        switch kind {
        case .role:
            return """
            SELECT r.rolname AS name,
                   r.rolcanlogin AS can_login,
                   r.rolsuper AS is_superuser,
                   pg_catalog.shobj_description(r.oid, 'pg_authid') AS comment
            FROM pg_catalog.pg_roles r
            ORDER BY r.rolname
            LIMIT \(bounded)
            """
        case .tablespace:
            return """
            SELECT t.spcname AS name,
                   pg_catalog.pg_get_userbyid(t.spcowner) AS owner,
                   pg_catalog.pg_tablespace_location(t.oid) AS location,
                   pg_catalog.pg_tablespace_size(t.oid) AS bytes,
                   pg_catalog.shobj_description(t.oid, 'pg_tablespace') AS comment
            FROM pg_catalog.pg_tablespace t
            ORDER BY t.spcname
            LIMIT \(bounded)
            """
        case .extension:
            return """
            SELECT e.extname AS name,
                   e.extversion AS version,
                   n.nspname AS schema,
                   pg_catalog.pg_get_userbyid(e.extowner) AS owner,
                   pg_catalog.obj_description(e.oid, 'pg_extension') AS comment
            FROM pg_catalog.pg_extension e
            LEFT JOIN pg_catalog.pg_namespace n ON n.oid = e.extnamespace
            ORDER BY e.extname
            LIMIT \(bounded)
            """
        }
    }

    public func createRoleStatement(_ spec: RoleSpec) -> String? {
        var options = [spec.canLogin ? "LOGIN" : "NOLOGIN"]
        if spec.isSuperuser { options.append("SUPERUSER") }
        if let password = spec.password, !password.isEmpty {
            options.append("PASSWORD \(stringLiteral(password))")
        }
        return "CREATE ROLE \(quoteIdentifier(spec.name)) WITH \(options.joined(separator: " "))"
    }

    public func alterRoleStatement(
        name: String,
        host: String,
        password: String?,
        canLogin: Bool?,
        isSuperuser: Bool?
    ) -> String? {
        var options: [String] = []
        if let canLogin { options.append(canLogin ? "LOGIN" : "NOLOGIN") }
        if let isSuperuser { options.append(isSuperuser ? "SUPERUSER" : "NOSUPERUSER") }
        if let password, !password.isEmpty {
            options.append("PASSWORD \(stringLiteral(password))")
        }
        guard !options.isEmpty else { return nil }
        return "ALTER ROLE \(quoteIdentifier(name)) WITH \(options.joined(separator: " "))"
    }

    public func renameRoleStatement(name: String, host: String, newName: String) -> String? {
        "ALTER ROLE \(quoteIdentifier(name)) RENAME TO \(quoteIdentifier(newName))"
    }

    public func dropRoleStatement(name: String, host: String) -> String? {
        "DROP ROLE \(quoteIdentifier(name))"
    }

    public func createTablespaceStatement(_ spec: TablespaceSpec) -> String? {
        "CREATE TABLESPACE \(quoteIdentifier(spec.name)) LOCATION \(stringLiteral(spec.location))"
    }

    public func dropTablespaceStatement(name: String) -> String? {
        "DROP TABLESPACE \(quoteIdentifier(name))"
    }

    public func createExtensionStatement(_ spec: ExtensionSpec) -> String? {
        var sql = "CREATE EXTENSION \(quoteIdentifier(spec.name))"
        if let schema = spec.schema, !schema.isEmpty {
            sql += " WITH SCHEMA \(quoteIdentifier(schema))"
        }
        if let version = spec.version, !version.isEmpty {
            sql += " VERSION \(stringLiteral(version))"
        }
        return sql
    }

    public func dropExtensionStatement(name: String) -> String? {
        "DROP EXTENSION \(quoteIdentifier(name))"
    }
}

/// GBase 8a 方言（MySQL 协议族）。
///
/// 三条明确的取舍：
/// 1. **表空间：不支持**。GBase 8a 没有表空间概念，数据文件由实例自行管理 ——
///    这里返回 nil + 一句中文说明，绝不发 `CREATE TABLESPACE`（发了必报错）。
/// 2. **扩展：不支持**（浏览用 `information_schema.PLUGINS` 作近似物）。
///    插件的装载由实例启动参数决定，不能在会话里 CREATE / DROP。
/// 3. **角色：用 `mysql.user` 近似**。GBase 8a 没有独立的「角色」对象，
///    只有账号；写操作走 `CREATE USER 'x'@'%'` 这套 MySQL 语法。
///
/// ⚠️ 待真实 GBase 8a 实例验证：`mysql.user` 的可见性与列名、
/// `information_schema.PLUGINS` 是否存在（本机没有 GBase 实例，结论来自 MySQL 5.x 协议族推断）。
public struct GBaseServerObjectDialect: ServerObjectDialect {
    public let databaseType: DatabaseType = .gbase8a
    public let identifierQuote = "`"

    /// MySQL 协议族的反斜杠是转义前缀，必须与 `'` 一起转义。
    public var requiresPasswordForRoleCreation: Bool { true }
    public var supportsNoLoginRole: Bool { false }
    public var supportsRoleSuperuserFlag: Bool { false }

    public init() {}

    /// 账号名在 `'x'@'%'` 里是**字符串字面量**，不是标识符 —— 这里仍按字面量转义，
    /// 避免调用方误以为可以用 `quoteIdentifier` 拼账号。
    public func quoteIdentifier(_ identifier: String) -> String {
        "`\(identifier.replacingOccurrences(of: "`", with: "``"))`"
    }

    public func stringLiteral(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "''")
        return "'\(escaped)'"
    }

    public func listQuery(for kind: ServerObjectKind, limit: Int) -> String? {
        let bounded = max(1, limit)
        switch kind {
        case .role:
            return """
            SELECT User AS name,
                   Host AS host
            FROM mysql.user
            ORDER BY User, Host
            LIMIT \(bounded)
            """
        case .tablespace:
            // 没有对应物：返回 nil，由 `unsupportedReason` 给可读说明。
            return nil
        case .extension:
            // 近似物：已加载插件清单（只读，且不能在这里增删）。
            return """
            SELECT PLUGIN_NAME AS name,
                   PLUGIN_VERSION AS version,
                   PLUGIN_STATUS AS status
            FROM information_schema.PLUGINS
            ORDER BY PLUGIN_NAME
            LIMIT \(bounded)
            """
        }
    }

    public func approximationNote(for kind: ServerObjectKind) -> String? {
        switch kind {
        case .role:
            return "GBase 8a 没有独立的「角色」对象：这里列出的是账号（mysql.user，含来源主机），"
                + "其权限模型与 PostgreSQL 的角色不同 —— 同名对象不代表同一套语义。"
        case .extension:
            return "GBase 8a 没有 PostgreSQL 意义上的扩展：这里列出的是实例已加载的插件"
                + "（information_schema.PLUGINS），它们由实例启动参数决定，不能在会话里安装 / 卸载。"
        case .tablespace:
            return nil
        }
    }

    public func unsupportedReason(for kind: ServerObjectKind) -> String? {
        switch kind {
        case .tablespace:
            return "GBase 8a 没有表空间概念：数据文件由实例自行管理，"
                + "不存在用户可创建 / 删除的表空间对象，因此既不能浏览也不能增删改。"
        case .extension:
            return "GBase 8a 不支持在会话里安装 / 卸载扩展（插件）："
                + "插件由实例启动参数决定，只能在服务端配置后重启生效。"
        case .role:
            return nil
        }
    }

    /// `CREATE USER '名'@'主机' IDENTIFIED BY '口令'`（MySQL 语法；账号不是标识符）。
    public func createRoleStatement(_ spec: RoleSpec) -> String? {
        guard let password = spec.password, !password.isEmpty else { return nil }
        return "CREATE USER \(account(spec.name, host: spec.host)) IDENTIFIED BY \(stringLiteral(password))"
    }

    /// GBase 8a 只支持改口令（没有 LOGIN / SUPERUSER 开关）。
    public func alterRoleStatement(
        name: String,
        host: String,
        password: String?,
        canLogin: Bool?,
        isSuperuser: Bool?
    ) -> String? {
        guard canLogin == nil, isSuperuser == nil else { return nil }
        guard let password, !password.isEmpty else { return nil }
        return "ALTER USER \(account(name, host: host)) IDENTIFIED BY \(stringLiteral(password))"
    }

    public func renameRoleStatement(name: String, host: String, newName: String) -> String? {
        "RENAME USER \(account(name, host: host)) TO \(account(newName, host: host))"
    }

    public func dropRoleStatement(name: String, host: String) -> String? {
        "DROP USER \(account(name, host: host))"
    }

    /// 表空间：不支持 —— **一条 SQL 都不生成**。
    public func createTablespaceStatement(_ spec: TablespaceSpec) -> String? { nil }
    public func dropTablespaceStatement(name: String) -> String? { nil }

    /// 扩展：不支持 —— 同上。
    public func createExtensionStatement(_ spec: ExtensionSpec) -> String? { nil }
    public func dropExtensionStatement(name: String) -> String? { nil }

    /// `'用户'@'主机'`。
    private func account(_ name: String, host: String) -> String {
        "\(stringLiteral(name))@\(stringLiteral(host))"
    }
}

/// 按连接类型取方言实现（与 `SQLDialectFactory` 同形）。
public enum ServerObjectDialectFactory {
    public static func make(for databaseType: DatabaseType) -> any ServerObjectDialect {
        switch databaseType {
        case .postgresql: return PostgresServerObjectDialect()
        case .mysql, .gbase8a:
            // MySQL 协议族的服务器级对象（用户 / 权限 / 表空间 / 插件）走同一套 SQL：
            // GBase 8a 与它同族，差异在**实例能力**而不在语句形状（与 `MySQLDialect`
            // 转发 `GBaseDialect` 同一个理由）。真实 MySQL 实例上的逐条验证登记在
            // `Docs/design/待人工验收清单.md`（本机当前没有 MySQL 实例）。
            return GBaseServerObjectDialect()
        }
    }
}

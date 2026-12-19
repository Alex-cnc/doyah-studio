import Foundation

// 从 `Core/ServerObjects.swift` 拆出 · `GBaseServerObjectDialect` + `ServerObjectDialectFactory`（2026-12-19 大文件拆层第二批；每文件 ≤2 个顶层类型以满足 `check-layer-deps.py`）。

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

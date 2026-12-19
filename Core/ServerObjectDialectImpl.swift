import Foundation

// 从 `Core/ServerObjects.swift` 拆出 · `ExtensionSpec` + `PostgresServerObjectDialect`（2026-12-19 大文件拆层第二批；每文件 ≤2 个顶层类型以满足 `check-layer-deps.py`）。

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

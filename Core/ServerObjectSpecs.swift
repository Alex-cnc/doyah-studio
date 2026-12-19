import Foundation

// 从 `Core/ServerObjects.swift` 拆出 · 建角色 / 表空间的入参 `RoleSpec` / `TablespaceSpec`（2026-12-19 大文件拆层第二批；每文件 ≤2 个顶层类型以满足 `check-layer-deps.py`）。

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

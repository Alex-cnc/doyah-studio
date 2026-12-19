import Foundation

// 从 `Core/ServerObjects.swift` 拆出的**校验（纯函数）**段（2026-12-19 大文件拆层第二批）：
// `ServerObjects` 类型本身留在原文件（427 有效行超 400 硬顶 ⇒ 把校验这一组搬进 extension）。

extension ServerObjects {
    // MARK: 校验（纯函数）

    /// 名字校验；返回 nil = 通过，否则是可读的中文理由。
    ///
    /// 顺序是刻意的：先挡**结构性注入**（分号 / 引号 / 注释符），再谈标识符规则 ——
    /// `a; DROP ROLE postgres` 这种名字必须拿到"不能有分号"这句话，
    /// 而不是笼统的"不符合标识符规则"（后者会让人以为是长度或大小写问题）。
    public static func nameValidationFailure(_ name: String, kind: ServerObjectKind) -> String? {
        identifierValidationFailure(name, label: "\(kind.displayName)名", kind: kind)
    }

    /// 名字校验的实现：`label` 只影响文案（例如「schema 不能为空」）。
    static func identifierValidationFailure(
        _ name: String,
        label: String,
        kind: ServerObjectKind
    ) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "\(label)不能为空。" }
        if trimmed != name { return "名字的首尾不能有空白（否则会建出一个看不见名字边界的对象）。" }
        if trimmed.contains(";") {
            return "名字里不能有分号 —— 分号是语句分隔符，"
                + "「a; DROP ...」这样的名字会拼出第二条语句。"
        }
        if trimmed.contains("--") || trimmed.contains("/*") || trimmed.contains("*/") {
            return "名字里不能有注释符号（-- / /* */）—— 注释会把后面的语句吃掉。"
        }
        if trimmed.contains("\0") { return "名字里不能有 NUL 字符。" }
        for quote in ["'", "\"", "`", "\\"] {
            if trimmed.contains(quote) {
                return "名字里不能有引号或反斜杠（\(quote)）—— 标识符由本实现统一加引号，"
                    + "名字里再出现引号就有注入风险。"
            }
        }
        if trimmed.utf8.count > 63 {
            return "名字超过 63 字节上限（PostgreSQL 的标识符上限），请缩短。"
        }

        switch kind {
        case .role, .tablespace:
            if !PrivilegeProbe.isValidIdentifier(trimmed) {
                return "名字不符合标识符规则：首字符须为字母或下划线，其余为字母 / 数字 / _ / $。"
            }
        case .extension:
            // 扩展名放宽到字母 / 数字 / `_` / `-` / `.`：`uuid-ossp` 这种带连字符的扩展名很常见，
            // 而它作为**标识符**（加引号后）是合法的 —— 用角色的严格规则会误杀。
            if !isValidExtensionName(trimmed) {
                return "扩展名不符合规则：首字符须为字母或下划线，其余为字母 / 数字 / _ / - / ."
                    + "（例如 uuid-ossp）。"
            }
        }
        return nil
    }

    /// 口令校验（非空、无 NUL）。引号 / 反斜杠由方言的 `stringLiteral` 负责转义，不做拒绝。
    public static func passwordValidationFailure(_ password: String) -> String? {
        if password.isEmpty { return "口令不能为空（要么给一个非空口令，要么改成不可登录的角色）。" }
        if password.contains("\0") { return "口令里不能有 NUL 字符。" }
        return nil
    }

    /// 表空间目录校验：必须是绝对路径，且不含引号 / 分号（路径是**字面量**，但注入风险一样要挡）。
    public static func locationValidationFailure(_ location: String) -> String? {
        let trimmed = location.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "表空间的目录不能为空。" }
        if trimmed != location { return "目录的首尾不能有空白。" }
        if !trimmed.hasPrefix("/") {
            return "表空间的目录必须是绝对路径（PostgreSQL 要求，例如 /data/pg_tbs）。"
        }
        if trimmed.contains(";") { return "目录里不能有分号（会被当成语句分隔符）。" }
        if trimmed.contains("'") || trimmed.contains("\"") || trimmed.contains("\\") {
            return "目录里不能有引号或反斜杠 —— 路径按字面量拼接，出现引号就有注入风险。"
        }
        if trimmed.contains("\0") { return "目录里不能有 NUL 字符。" }
        return nil
    }

    /// 破坏性等级的人话（`AgentRiskLevel` 没有 `displayName`，这里补一个本地的，
    /// 避免为了一句文案去改既有文件）。
    public static func riskText(_ risk: AgentRiskLevel) -> String {
        switch risk {
        case .low: return "低风险"
        case .elevated: return "需确认"
        case .destructive: return "不可逆（高危）"
        }
    }

    /// 该操作是否必须二次确认。
    public static func requiresConfirmation(_ action: ServerObjectAction) -> Bool {
        action.requiresConfirmation
    }

    /// 人读的字节数（与 `DatabaseStats.formatBytes` 同一口径，避免两处各写一份）。
    public static func formatBytes(_ bytes: Int64) -> String {
        DatabaseStats.formatBytes(bytes)
    }
}

import Foundation

/// **意图回显的待确认台账**（`FR-AGT-PLAN-CLAR-001` ④ · 2026-12-27 主人令 F2）。
///
/// 为什么是**旁挂一个小文件**而不是塞进会话留痕（纪律：留痕只追加、状态覆盖写，两种写入语义不混一份）：
/// 回显等确认是**状态**（覆盖写、末次为准、确认完就清）；会话 `.jsonl` 是**留痕**（坏了最多丢一条历史）。
/// 扫描器只认主文件的扩展名 ⇒ 这个 `.intent-echo.json` 旁挂件不会被当成坏会话。
///
/// 读的时候**核身份**（会话号 / 工作区对不上就当没有）—— 不冒充有、不静默回退。
public struct AgentIntentEchoPendingStore: Sendable {

    public var directory: URL

    public init(directory: URL = AgentIntentEchoPendingStore.defaultDirectory) {
        self.directory = directory
    }

    /// 默认与会话留痕同一处（不另开文件体系）。
    public static var defaultDirectory: URL { AgentSessionStore.defaultDirectory }

    public func fileURL(sessionID: String) -> URL {
        directory.appendingPathComponent("\(AgentSessionStore.sanitized(sessionID)).intent-echo.json")
    }

    /// 读回这一会话等确认的那一份；**身份对不上 / 文件坏了 ⇒ `nil`**（不冒充有）。
    public func load(sessionID: String, workspace: String) -> AgentIntentEcho.Pending? {
        guard let data = try? Data(contentsOf: fileURL(sessionID: sessionID)),
              let pending = try? JSONDecoder().decode(AgentIntentEcho.Pending.self, from: data),
              pending.sessionID == sessionID, pending.workspace == workspace else { return nil }
        return pending
    }

    /// 记下等确认的那一份（覆盖写）。
    public func save(_ pending: AgentIntentEcho.Pending) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(pending)
        try data.write(to: fileURL(sessionID: pending.sessionID), options: .atomic)
    }

    /// 清掉（用户已经回过话：对 / 不对都算回过）。
    public func clear(sessionID: String) {
        try? FileManager.default.removeItem(at: fileURL(sessionID: sessionID))
    }
}

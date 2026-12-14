import Foundation

/// 「宿主状态源码」的**扫描面**。
///
/// 为什么要有它：`AppState` 曾经是一个 14,514 行的单文件，二十多处源码树判据都写死
/// `App/AppState.swift` 去读文本。分层把这 252 个函数按族搬进 `App/Features/<族>/AppState+<族>.swift`
/// 之后，那些判据如果还只读宿主那一个文件，就会**静默判绿** —— 判「搬家后的空文件」比判红更坏。
///
/// 所以判据一律走这里：`text()` 把整个扫描面拼成一份文本，`files` 列出参与的文件。
/// 新增一个 Feature 文件时，必须同时加进 `files`（否则那道判据从那天起就是假绿）。
enum StateSourceScope {
    /// 参与扫描的文件（顺序固定，便于 diff）。
    static let files = [
        "App/AppState.swift",
        "App/Features/Notes/AppState+Notes.swift",
        "App/Features/Todos/AppState+Todos.swift",
        "App/Features/Agent/AppState+Agent.swift",
        "App/Features/Connection/AppState+Connection.swift",
        "App/Features/Notes/NoteTrashStore.swift",
        "App/Features/Query/AppState+Query.swift",
        "App/Features/Metadata/AppState+Metadata.swift",
        "App/Features/Export/AppState+Export.swift",
        "App/Features/Workspace/AppState+Workspace.swift",
        // 连接族已搬进独立 target（`DoyahConnectionCore`）：连它的源码一起进扫描面，
        // 否则「隧道诊断」「保活」这类判据读不到搬家后的代码，会静默判绿。
        "Plugins/Connection/Sources/ConnectionFeature.swift",
        // 待办族已搬进独立 target（`DoyahTodoCore`）：同理，源码要进扫描面 ——
        // 否则「只有一份 todos」「就地改一次写入」「拖拽走同一条写路」这些判据读到的是
        // 搬空后的宿主文件，会**静默判绿**。
        "Plugins/Todos/Sources/TodosFeature.swift",
        "Plugins/Todos/Sources/TodoRescheduleDraft.swift",
        // 导出族已搬进独立 target（`DoyahExportCore`）：同理 —— 备份日志 / 外发读数 / 合成数据错误 /
        // 回执与导出这几条判据读的都是源树，不把插件源码放进来就会对着搬空后的宿主文件**静默判绿**。
        "Plugins/Export/Sources/ExportFeature.swift",
        "Plugins/Export/Sources/ExportFeature+Operations.swift",
        "Plugins/Export/Sources/ExportTab.swift",
        // 元数据族已搬进独立 target（`DoyahMetadataCore`）：同理 —— 导入的取服务缝（`importServiceOverride`）、
        // 表导出小结、数据任务错误、外部键边、许可证摘要这些判据读的都是源树；不放进来就会
        // 对着搬空后的宿主文件**静默判绿**。
        "Plugins/Metadata/Sources/MetadataFeature.swift",
        "Plugins/Metadata/Sources/MetadataFeature+Database.swift",
        "Plugins/Metadata/Sources/MetadataFeature+Tables.swift",
        "Plugins/Metadata/Sources/MetadataFeature+Import.swift",
        "Plugins/Metadata/Sources/MetadataTypes.swift",
        "Plugins/Metadata/Sources/MetadataImportTypes.swift",
        "Plugins/Metadata/Sources/MetadataValueTypes.swift",
        // 查询族已搬进独立 target（`DoyahQueryCore`）：同理 —— 历史清空的确认闸门、空查询守卫、
        // 回执的六处出口、执行安全判定这些判据读的都是源树；不放进来就会对着搬空后的宿主文件
        // **静默判绿**。
        "Plugins/Query/Sources/QueryFeature.swift",
        "Plugins/Query/Sources/QueryFeature+Execution.swift",
        "Plugins/Query/Sources/QueryFeature+History.swift",
        "Plugins/Query/Sources/QueryFeature+Library.swift",
        "Plugins/Query/Sources/QueryFeature+Statements.swift",
        "Plugins/Query/Sources/QueryTypes.swift",
        "Plugins/Query/Sources/QueryTaskTypes.swift",
        "Plugins/Query/Sources/QueryOutcomeTypes.swift",
        // 笔记族已搬进独立 target（`DoyahNotesFeatureCore`）：同理 —— 检索的三段一条链
        // （`searchNotes` → `runSearch` → `settleNoteSearch`）、自动保存的三条守卫、删除确认的
        // 「先问再落库」、多选与拖拽的唯一生产点这些判据读的都是源树；不放进来就会对着
        // 搬空后的宿主文件**静默判绿**。
        "Plugins/NotesFeature/Sources/NotesFeature.swift",
        "Plugins/NotesFeature/Sources/NotesFeature+Editor.swift",
        "Plugins/NotesFeature/Sources/NotesFeature+Search.swift",
        "Plugins/NotesFeature/Sources/NotesFeature+Organize.swift",
        "Plugins/NotesFeature/Sources/NotesFeatureTypes.swift",
        "Plugins/NotesFeature/Sources/NotesFeatureSearchTypes.swift",
        // 工作区族已搬进独立 target（`DoyahWorkspaceCore`）：同理 —— 页签关闭门槛、面板开合、
        // 事务结算、编辑器提交点这些判据读的都是源树；不放进来就会对着搬空后的宿主文件**静默判绿**。
        "Plugins/Workspace/Sources/WorkspaceFeature.swift",
        "Plugins/Workspace/Sources/WorkspaceFeature+Tabs.swift",
        "Plugins/Workspace/Sources/WorkspaceFeature+Palette.swift",
        "Plugins/Workspace/Sources/WorkspaceFeature+Transactions.swift",
        "Plugins/Workspace/Sources/WorkspaceFeature+SQLTasks.swift",
        "Plugins/Workspace/Sources/WorkspaceFeatureTypes.swift",
        // Agent 族已搬进独立 target（`DoyahAgentCore`，最后一族）：同理 —— 审批与审计、IM 通道、
        // MCP、配额、调度、撤回这些判据读的都是源树；不放进来就会对着搬空后的宿主文件**静默判绿**。
        "Plugins/Agent/Sources/AgentFallbackCommandRunner.swift",
        "Plugins/Agent/Sources/AgentFeature+Approval.swift",
        "Plugins/Agent/Sources/AgentFeature+Audit.swift",
        "Plugins/Agent/Sources/AgentFeature+Chat.swift",
        "Plugins/Agent/Sources/AgentFeature+Host.swift",
        "Plugins/Agent/Sources/AgentFeature+IM.swift",
        "Plugins/Agent/Sources/AgentFeature+Inbound.swift",
        "Plugins/Agent/Sources/AgentFeature+Model.swift",
        "Plugins/Agent/Sources/AgentFeature+Outbound.swift",
        "Plugins/Agent/Sources/AgentFeatureTypes.swift",
        "Plugins/Agent/Sources/AgentFeature+Profiles.swift",
        "Plugins/Agent/Sources/AgentFeature+Quota.swift",
        "Plugins/Agent/Sources/AgentFeature+Schedules.swift",
        "Plugins/Agent/Sources/AgentFeature+StateHelpers.swift",
        "Plugins/Agent/Sources/AgentFeature.swift",
        "Plugins/Agent/Sources/AgentIMSelfCheckLive.swift",
        "Plugins/Agent/Sources/AgentQueryExecutorBridge.swift",
        "Plugins/Agent/Sources/MCPStdioTransport.swift"
    ]

    /// 仓根（`Tests/` 的上一级）。
    static var repoRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    static func url(_ relative: String) -> URL {
        repoRoot.appendingPathComponent(relative)
    }

    /// 整个扫描面拼成的源文本。
    static func text() throws -> String {
        var parts: [String] = []
        for file in files {
            let content = try String(contentsOf: url(file), encoding: .utf8)
            parts.append("// ==== \(file) ====\n" + content)
        }
        return parts.joined(separator: "\n\n")
    }

    /// 扫描面里**含某个符号**的文件清单（判断「这条接线被搬去哪了」用）。
    static func filesContaining(_ needle: String) throws -> [String] {
        var hit: [String] = []
        for file in files where try String(contentsOf: url(file), encoding: .utf8).contains(needle) {
            hit.append(file)
        }
        return hit
    }
}

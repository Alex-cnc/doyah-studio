import Foundation

/// 工具的权限等级（`FR-AI-19` 的「等级」列，`FR-AI-23` 的审批按同一份声明走）。
public enum AgentToolLevel: String, Codable, Sendable {
    case readOnly
    case writable
    case executable
}

/// 审批策略：只读直接跑；写 / 执行**逐次**要审批（不许变成「给工具开总开关」）。
public enum AgentToolApproval: String, Codable, Sendable {
    case none
    case required
}

/// 工具的**能力**（`FR-AI-19` 的登记面）：循环按能力把「模型要调的工具」映射到实现，
/// 于是实现侧**不必写工具名字面量**（源树判据守的就是那一点）。
public enum AgentToolCapability: String, Codable, Equatable, Sendable, CaseIterable {
    case readFile
    case listDirectory
    case search
    case queryDatabase
    case writeFile
    /// **定点改代码**（`edit_file`）：按唯一锚点换一段 —— 与整篇重写分开一件，因为两者风险不同。
    case editFile
    case runCommand
    case readNotes
    /// **联网检索**（`FR-AGT-TOOL-INGEST-001`）：按关键词找来源，不抓正文。
    case webSearch
    case fetchURL
    /// **用户自配 MCP server 上的工具**（`FR-AI-21`）：名字与参数**原样透传**，
    /// 这一侧不解释、不改写、不补全 —— 于是「同一个工具在两个客户端里名字不同」这件事不发生。
    case mcpTool
    /// **派子代理**（`FR-AGT-TOOL-SYS-002` 的接线面）：一次给几路互不依赖的子任务，
    /// 由 `AgentSubagentExecutor` 并行跑、主控只收带来源的摘要。
    /// 等级按**执行**算（子代理会写、会跑命令），审批同样逐次要。
    case dispatchSubtasks
    /// **登记本次任务的业务步骤清单**（「本次任务」面板的数据源，2026-11-22）。
    ///
    /// 与 `dispatchSubtasks` 分开：拆不拆分是 Agent 自己的判断 —— 不拆就不登记，面板整块不画。
    /// 等级按**只读**算：它只写本会话内存里的清单，不碰文件、不碰外部状态。
    case taskList

    /// **幂等只读**：重复执行不改变世界、同样的入参还给同样的结果。
    ///
    /// 由头（2026-12-02 真机）：一个「建文件 → 改第二行 → 读回」的三步任务，
    /// 模型把文件改对了之后又连读同一文件 3 次，`spinning` 据此判「原地打转」停手，
    /// 用户拿到的却是「再跑一遍只会是同一句话」—— 而磁盘上文件是对的。
    ///
    /// 读不改变世界 ⇒ 重复读是低效，不是打转；真正该拦的打转是
    /// 「重复写同一内容 / 重复跑同一命令」，那两档已由 `repeat-ceiling` 与空转窗口分别拦着。
    /// 所以空转判定要跳过这一档（见 `AgentRunMonitor.recordHop(idempotentReadOnly:)`）。
    public var isIdempotentReadOnly: Bool {
        switch self {
        case .readFile, .listDirectory, .search, .readNotes: return true
        case .queryDatabase, .writeFile, .editFile, .runCommand,
             .webSearch, .fetchURL, .mcpTool, .dispatchSubtasks, .taskList: return false
        }
    }
}

/// 交付阶段：MVP 六件 / 第二批（`FR-AI-20` ⑥ 要求如实登记，不许写成已做）。
public enum AgentToolStage: String, Codable, Sendable {
    case mvp
    case secondBatch
}

/// 一个工具的**一处声明**（`FR-AI-19`：内置与 MCP 工具都从这一张表走，新增工具必须在此登记）。
///
/// 表里的字面量（工具名 / 参数名 / JSON Schema 关键字）是**接口层载荷**，不是展示文案 —— 人话那一半
/// （`summary`）与 `Core/AgentSQLGenerator.swift` 的提示词族同性质：**给模型读的请求组装文本**。
public struct AgentToolDefinition: Equatable, Sendable {

    public var name: String
    /// 给模型读的一句话（同提示词族口径；不是界面文案）。
    public var summary: String
    /// 能力（实现在哪一侧认领它；`FR-AI-19` 的登记面）。
    public var capability: AgentToolCapability
    /// 参数名 → JSON Schema 类型（`string` / `integer` / `boolean`）。
    public var parameters: [String: String]
    /// 必填参数（必须是 `parameters` 的子集）。
    public var required: [String]
    public var level: AgentToolLevel
    public var approval: AgentToolApproval
    public var stage: AgentToolStage
    /// 是否注入给模型（`FR-AI-19` ③：注入条数 = 本表**启用**条数）。
    public var enabled: Bool
    /// **远端给的 JSON Schema 原文**（只有 MCP 工具用）：有它时 `schemaJSON` **原样返回** ——
    /// 远端 schema 的形状（`oneOf` / `enum` / 嵌套对象）不该由我们用「参数名 → 类型」重编一遍。
    public var schemaOverride: String?
    /// 参数是否**原样透传**给远端（`FR-AI-21` ①：工具名与参数不改名、不改形状）。
    /// `true` ⇒ 循环只判「是不是一个 JSON 对象」，不按本地声明的参数表挑三拣四（远端自己校验）。
    public var passesArgumentsThrough: Bool

    public init(name: String,
                summary: String,
                capability: AgentToolCapability,
                parameters: [String: String] = [:],
                required: [String] = [],
                level: AgentToolLevel,
                approval: AgentToolApproval,
                stage: AgentToolStage = .mvp,
                enabled: Bool = true,
                schemaOverride: String? = nil,
                passesArgumentsThrough: Bool = false) {
        self.name = name
        self.summary = summary
        self.capability = capability
        self.parameters = parameters
        self.required = required
        self.level = level
        self.approval = approval
        self.stage = stage
        self.enabled = enabled
        self.schemaOverride = schemaOverride
        self.passesArgumentsThrough = passesArgumentsThrough
    }

    /// 参数的 JSON Schema（**由声明生成**，不手抄第二份）；远端 schema 有原文时**原文优先**。
    public var schemaJSON: String {
        if let schemaOverride, !schemaOverride.isEmpty { return schemaOverride }
        var properties: [String: [String: String]] = [:]
        for (key, type) in parameters { properties[key] = ["type": type] }
        let payload: [String: Any] = [
            "type": "object",
            "properties": properties,
            "required": required.sorted(),
            "additionalProperties": false,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return ""
        }
        return text
    }

    /// 指纹：**随 schema 变化而变**（改一个字段 ⇒ 指纹变）。纯函数、不引随机源；实现只有一处（`AgentFingerprint`）。
    public var fingerprint: String {
        AgentFingerprint.hash([name, schemaJSON, level.rawValue, approval.rawValue].joined(separator: "|"))
    }

    /// 注入模型的形状（`FR-AI-19` ③）。
    public var llmTool: LLMTool {
        LLMTool(name: name, description: summary, parametersJSON: schemaJSON)
    }
}

/// 工具注册表（**唯一出处**）：模型看到的 `tools` 只能从这里出。
public struct AgentToolRegistry: Sendable {
    /// 工具名常量 —— `FR-AI-19`「工具名只许出现在本文件」的取用口。
    ///
    /// 别处（循环 / 界面）要报工具名时**从这儿取**，不另写字面量：
    /// 判据 `AgentToolRegistrySourceTests` 逐文件扫 `"search"` 这类字面量，写一处就判红。
    public static let searchToolName = "search"


    public private(set) var definitions: [AgentToolDefinition]

    public init(definitions: [AgentToolDefinition]) {
        self.definitions = definitions
    }

    /// 标准表：MVP 六件（可用）+ 第二批两件（**如实登记为未启用**）。
    ///
    /// 六件 MVP 与两件第二批的划分来自 SRS `FR-AI-20`（`read_notes` / `fetch_url` 按调研件为第二批）。
    public static var standard: AgentToolRegistry {
        AgentToolRegistry(definitions: [
            AgentToolDefinition(name: "read_file",
                                summary: "读工作区里的一个文件（只读）。默认只给一屏（约 160 行 / 6KB）；更长的文件用 offset（起始行，0 起）/limit（行数）读指定段，不要整篇重读",
                                capability: .readFile,
                                parameters: ["path": "string", "offset": "integer", "limit": "integer"],
                                required: ["path"],
                                level: .readOnly, approval: .none),
            AgentToolDefinition(name: "list_dir",
                                summary: "列工作区里一个目录的条目（只读）",
                                capability: .listDirectory,
                                parameters: ["path": "string"],
                                required: [],
                                level: .readOnly, approval: .none),
            AgentToolDefinition(name: searchToolName,
                                summary: "在工作区里按文件名或内容搜索（只读）。**多个近义词 / 多个关键词一次给**："
                                    + "queries 传字符串数组（如 [\"会话超时\",\"会话时间\"]），一次调用返回每个词各自的命中；"
                                    + "不要一个词一次地反复搜。只搜一个词时用 query",
                                capability: .search,
                                parameters: ["query": "string", "queries": "array", "limit": "integer"],
                                required: [],
                                level: .readOnly, approval: .none),
            AgentToolDefinition(name: "query_db",
                                summary: "在连接上跑一条只读查询（写语句要走审批）",
                                capability: .queryDatabase,
                                parameters: ["sql": "string"],
                                required: ["sql"],
                                level: .readOnly, approval: .none),
            AgentToolDefinition(name: "write_file",
                                summary: "写工作区里的一个文件（需审批；应用前先出差异）",
                                capability: .writeFile,
                                parameters: ["path": "string", "content": "string"],
                                required: ["path", "content"],
                                level: .writable, approval: .required),
            AgentToolDefinition(name: "edit_file",
                                summary: "定点改工作区里的一个文件：按**唯一锚点**换掉一段（需审批；应用前先出差异）",
                                capability: .editFile,
                                parameters: ["path": "string", "old_string": "string", "new_string": "string"],
                                required: ["path", "old_string", "new_string"],
                                level: .writable, approval: .required),
            AgentToolDefinition(name: "run_command",
                                summary: "在工作目录沙箱里跑一条白名单命令（需审批）",
                                capability: .runCommand,
                                parameters: ["command": "string"],
                                required: ["command"],
                                level: .executable, approval: .required),
            AgentToolDefinition(name: "read_notes",
                                summary: "读笔记（第二批，本档未启用）",
                                capability: .readNotes,
                                parameters: ["path": "string"],
                                required: ["path"],
                                level: .readOnly, approval: .none,
                                stage: .secondBatch, enabled: false),
            // **联网两件**（详设 §3.27）：搜索找来源、抓取读正文 —— 是**两个动作**，
            // 「能搜不能取」等于看见标题读不到内容（能力书 §3.5.2）。
            AgentToolDefinition(name: "web_search",
                                summary: "按关键词搜公开网页，返回标题 / URL / 摘要（不含正文）；"
                                    + "要读正文再用 fetch_url。没有可用后端时会如实说检索不可用",
                                capability: .webSearch,
                                parameters: ["query": "string", "limit": "number"],
                                required: ["query"],
                                level: .readOnly, approval: .none,
                                stage: .mvp, enabled: true),
            AgentToolDefinition(name: "fetch_url",
                                summary: "抓一个 http(s) 地址并把 HTML 转成纯文本（上限 2 MB、20 秒超时）；"
                                    + "本机 / 内网地址会被拒",
                                capability: .fetchURL,
                                parameters: ["url": "string"],
                                required: ["url"],
                                level: .readOnly, approval: .none,
                                stage: .mvp, enabled: true),
            // **派子代理**（`FR-AGT-TOOL-SYS-002`）：`tasks` 是一段 JSON 数组字符串，
            // 每路 `{"id","label","prompt","budgetSeconds"?}` —— 参数类型表只支持标量，
            // 所以整段 JSON 以字符串传；解析失败如实拒（`badArguments`），不猜。
            AgentToolDefinition(name: "dispatch_subtasks",
                                summary: "把几路互不依赖的子任务派给子代理并行做（需审批）。"
                                    + "**何时必须派**：用户明确要求并行（「并行」「同时」「一起查」）且子任务互不依赖时，"
                                    + "即使每个都很小也要派 —— 别再以「文件太小、开子代理更慢」为由跳过；"
                                    + "**何时不派**：任务有先后依赖、或只有一路时，自己串行做；"
                                    + "参数 tasks 是 JSON 数组字符串，每项 {\"id\",\"label\",\"prompt\",\"budgetSeconds\"?}，"
                                    + "结果按「标签#子任务ID」标来源汇总回来",
                                capability: .dispatchSubtasks,
                                parameters: ["tasks": "string"],
                                required: ["tasks"],
                                level: .executable, approval: .required),
            // **业务步骤清单**（2026-11-22 人类主人）：面板只统计「有业务含义的子任务」，
            // 不是 `read_file` 这种工具调用。**不需要拆分就别调** —— 不调就没有这块面板。
            AgentToolDefinition(name: "update_tasks",
                                summary: "登记/更新本次任务的**业务步骤清单**（一条 = 一件有业务含义的活，"
                                    + "例如「定位对话区正文的渲染入口」，**不是** read_file / list_dir 这种工具调用）。"
                                    + "**只在确实要把活拆成几步时调**；不需要拆分、一次就能做完就别调。"
                                    + "每次给**全量**（这份清单的当前全貌，不是增量）。"
                                    + "参数 tasks 是 JSON 数组字符串，每项 {\"title\",\"status\"?,\"surface\"?,\"why\"?,\"local\"?}，"
                                    + "status ∈ pending | active | done | blocked；"
                                    + "**每一步都要标 surface（执行面）** ∈ local | model | human —— "
                                    + "local = 本地读类工具就能判定的活（列目录 / 搜关键词 / 读文件 / 查表结构，"
                                    + "配 local:{\"tool\":\"…\",\"arguments\":{…}} 可直接在本地跑、不花一次模型调用）；"
                                    + "model = 这一步确实要你出主意，**必须同时写 why（一句为什么走模型）**；"
                                    + "human = 该由人来定（问用户 / 等审批）。标不出面就留空，不要硬猜。",
                                capability: .taskList,
                                parameters: ["tasks": "string"],
                                required: ["tasks"],
                                level: .readOnly, approval: .none),
        ])
    }

    /// 按**能力**取声明（实现侧因此不必写工具名 —— 见 `FR-AI-19` ① 的源树判据）。
    public func definition(for capability: AgentToolCapability) -> AgentToolDefinition? {
        definitions.first { $0.capability == capability && $0.enabled }
    }

    /// 「可写」那一件（`write_file` 一类）—— 按**等级**取，不按名字。
    /// 这样工具实现里不必写工具名字面量（`FR-AI-19` ① 的源树判据守着那一点），名字仍只有注册表一处。
    public var writableDefinition: AgentToolDefinition? {
        definitions.first { $0.level == .writable && $0.enabled }
    }

    /// 「可执行」那一件（`run_command` 一类）。同上：按等级取。
    public var executableDefinition: AgentToolDefinition? {
        definitions.first { $0.level == .executable && $0.enabled }
    }

    /// 按名查一处声明。**未登记的名字查不到**（`FR-AI-19` ④：未登记不可被调用）。
    public func definition(named name: String) -> AgentToolDefinition? {
        definitions.first { $0.name == name }
    }

    /// 启用的声明（稳定顺序 = 表的声明顺序）。
    public var enabledDefinitions: [AgentToolDefinition] {
        definitions.filter(\.enabled)
    }

    /// 注入模型的 `tools`：与「启用」条目**逐条相等**（一条不多、一条不少）。
    public var enabledTools: [LLMTool] {
        enabledDefinitions.map(\.llmTool)
    }

    /// 表里有没有这条声明（不等于允许调用 —— 允许与否还要看等级与审批）。
    public func isRegistered(_ name: String) -> Bool {
        definition(named: name) != nil
    }

    /// 把**另一批**声明并进来（`FR-AI-21`：发现到的 MCP 工具进同一张表）。
    ///
    /// **与已有名字冲突的条目一律不并**（结果里把它们交回调用方）—— 远端工具**不许**顶掉内置工具的
    /// 名字：那会让「模型说要 `write_file`」这句话的含义随用户配了什么 server 而变。
    /// 同名冲突由调用方如实登记进连接状态（不静默丢）。
    public func merging(_ extra: [AgentToolDefinition]) -> (registry: AgentToolRegistry, conflicts: [String]) {
        var existing = Set(definitions.map(\.name))
        var merged = definitions
        var conflicts: [String] = []
        for definition in extra {
            if existing.contains(definition.name) {
                conflicts.append(definition.name)
                continue
            }
            existing.insert(definition.name)
            merged.append(definition)
        }
        return (AgentToolRegistry(definitions: merged), conflicts)
    }
}

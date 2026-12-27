import Foundation

/// **步骤的执行面**（`FR-AGT-CORE-LOOP-004` 判据 ⑦~⑨ · 主人令 D2 · 2026-12-27）。
///
/// 口径：拆出的每一步先标**执行面** —— 本地工具 / 模型 / 人。
/// ① 能在本地判定的步骤（列目录、搜关键词、读文件、查表结构）**不产生模型请求**；
/// ② 走了模型的那一步要留一句**为什么这一步要走模型**（可回看）；
/// ③ 「这一步该不该问模型」判不了时**由模型自己说** —— 这里**不拿本地关键词表硬猜**
///   （见 `AgentStepSurfaceGate.decide`：没标就是 `.cannotJudge`，不替模型编一个面）。
public enum AgentStepSurface: String, Codable, Equatable, Sendable, CaseIterable {
    /// 本地工具面：读类工具（列目录 / 搜关键词 / 读文件 / 查表结构）直接跑，不问模型。
    case localTool = "local"
    /// 模型面：这一步确实要模型出主意 —— 必须同时给一句为什么（判据 ⑧）。
    case model
    /// 人的面：该由人来定（问用户 / 等审批）。
    case human
}

/// **执行面闸门**（纯函数、可注入：不读时钟、不读网络）。
///
/// 三条口径逐一落在 `decide` 里：
/// · `.localTool` 且声明了本地调用、工具在注册表里、能力属于**本地可判定**那一档 ⇒ `.runLocal`；
/// · `.model` ⇒ 必须有非空的理由，否则 `.reject`（负例：只标 model 不给理由 ⇒ 判红）；
/// · 没标 / 标了 local 却没给本地调用 ⇒ `.cannotJudge` —— 交回模型自己说（判据 ⑨）。
public enum AgentStepSurfaceGate {

    /// 本地可判定的能力（判据 ⑦ 点名的那四样：列目录 / 搜关键词 / 读文件 / 查表结构）。
    /// 写、改、跑命令、联网、派子代理都不在此列 —— 它们要模型或要人。
    public static let localCapabilities: Set<AgentToolCapability> = [
        .readFile, .listDirectory, .search, .queryDatabase,
    ]

    public enum Decision: Equatable, Sendable {
        /// 本地直接跑这一条（**不产生模型请求**）。
        case runLocal(tool: String, argumentsJSON: String)
        /// 这一步走模型 —— 带一句为什么（可回看）。
        case askModel(reason: String)
        /// 这一步该由人来定。
        case handToHuman
        /// 判不了（没标面 / 标了 local 但没给本地调用）—— 不猜，交回模型自己说。
        case cannotJudge(stepID: String)
        /// 声明不合口径（本地面给了非本地工具 / 模型面没写理由）—— 拒，并如实回灌机器码。
        case reject(stepID: String, code: String)
    }

    public static func decide(_ item: AgentTaskItem, registry: AgentToolRegistry) -> Decision {
        guard let surface = item.surface else { return .cannotJudge(stepID: item.id) }
        switch surface {
        case .human:
            return .handToHuman
        case .model:
            let reason = (item.surfaceReason ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return reason.isEmpty ? .reject(stepID: item.id, code: "missingModelReason") : .askModel(reason: reason)
        case .localTool:
            guard let spec = item.localTool else { return .cannotJudge(stepID: item.id) }
            guard let definition = registry.definition(named: spec.tool), definition.enabled else {
                return .reject(stepID: item.id, code: "unregisteredLocalTool")
            }
            guard localCapabilities.contains(definition.capability) else {
                return .reject(stepID: item.id, code: "localToolNotLocal")
            }
            return .runLocal(tool: spec.tool, argumentsJSON: spec.argumentsJSON)
        }
    }

    /// 清单里**第一条还没做完的**（status ≠ done）以及它的判定；全做完 / 空清单 ⇒ `nil`。
    public static func nextHop(in items: [AgentTaskItem],
                               registry: AgentToolRegistry) -> (item: AgentTaskItem, decision: Decision)? {
        guard let item = items.first(where: { $0.status != .done }) else { return nil }
        return (item, decide(item, registry: registry))
    }
}

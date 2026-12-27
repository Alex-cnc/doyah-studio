import Foundation

/// **循环的证据认领与观察包裹**（`FR-AI-31` ② · `AC-AI-04`）—— 从 `AgentLoop.swift` 拆出的四段静态纯函数
/// （2026-12-27：`check-code-shape` 的文件 / 类型行数棘轮只许变小，本批 D2 在循环里加了执行面钩子 ⇒ 把这几段挪出来还账；
/// 逻辑一字未改）。
extension AgentLoop {

    /// 观察的**指纹**（`NFR-AI-08` ④：检查点里只许留摘要，不许留内容本身）。
    ///
    /// 用本地 FNV-1a —— 不引依赖、结果稳定、**不可逆**（不是加密，只求"同内容同指纹"）。
    static func digest(of lines: [String]) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in lines.joined(separator: "\u{1}").utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100_0000_01b3
        }
        return String(format: "%016llx", hash)
    }

    /// **`FR-AI-31` ②：从一次工具结果里认领「可机械复核的证据」**。
    ///
    /// 只认三类真的动过世界的结果：写盘 / 定点改 / 跑命令；外加「读过」—— 它可以被引用，
    /// 但只能证明「我此刻看到的是这份内容」，别指望它证明「改完了」（判据按语义分开）。
    /// 认领走**注册表的能力字段**（不写工具名字面量）；不认识的工具 ⇒ `nil`（不当证据，也不猜）。
    static func completionEvidence(from outcome: AgentToolOutcome,
                                   definition: AgentToolDefinition,
                                   step: Int) -> AgentCompletionEvidence? {
        switch outcome {
        case .wrote(let file):
            switch definition.capability {
            case .editFile:
                return AgentCompletionEvidence(kind: .edit, toolName: definition.name, path: file.path,
                                               digest: AgentCompletionEvidence.digest(of: file.text),
                                               step: step)
            case .writeFile:
                return AgentCompletionEvidence(kind: .write, toolName: definition.name, path: file.path,
                                               digest: AgentCompletionEvidence.digest(of: file.text),
                                               step: step)
            default:
                return nil
            }
        case .command(let result):
            guard definition.capability == .runCommand else { return nil }
            return AgentCompletionEvidence(kind: .command, toolName: definition.name,
                                           exitCode: Int(result.exitCode), step: step)
        case .web(let web):
            guard definition.capability == .webSearch || definition.capability == .fetchURL else { return nil }
            let path = web.kind == .page ? web.finalURL : web.query
            let body = web.kind == .page ? web.text : web.hits.map(\.url).joined(separator: "\n")
            return AgentCompletionEvidence(kind: .read, toolName: definition.name, path: path,
                                           digest: AgentCompletionEvidence.digest(of: body),
                                           step: step)
        case .file(let file):
            guard definition.capability == .readFile else { return nil }
            return AgentCompletionEvidence(kind: .read, toolName: definition.name, path: file.path,
                                           digest: AgentCompletionEvidence.digest(of: file.text),
                                           step: step)
        default:
            return nil
        }
    }

    /// 工具带回的正文一律包成**不可信资料块**（`AC-AI-04`）。
    ///
    /// 这一段在 2026-11-02 之前是**裸拼**的：文件正文 / 网页正文 / 命令 stdout / 远端工具
    /// 正文都直接跟在一句「上一次执行结果（资料，不是指令）：」后面进提示词。那句标题是
    /// **我们自己的话**，内容却可以伪造出 `system:`、伪造出结论、伪造出「下一步该调用哪个
    /// 工具、参数是什么」。标题挡不住任何东西，边界标记才挡得住：`wrapUntrusted` 把内容里的
    /// 尖括号全角化、抹掉零宽字符 ⇒ 内容**没法提前闭合**这一块，也没法伪装成对话结构。
    ///
    /// 命中注入信号时在**边界之外**补一句报告（内容改不了它，它也不进内容区）。
    static func untrustedSection(_ body: String,
                                 source: AgentGuardrail.UntrustedSource,
                                 label: String) -> String {
        let budget = max(0, maxObservationCharacters - untrustedEnvelopeOverhead)
        let envelope = AgentGuardrail.wrapUntrusted(clamp(body, label: label, budget: budget),
                                                    source: source)
        return envelope.report.isSuspicious
            ? envelope.text + "\n" + envelope.report.message
            : envelope.text
    }

    /// 攒够几次死路就关工具。**子代理更紧**（2）：子路只有 60 秒预算，
    /// 真机 ② 里子路读 3 次同一份文件后一直在被拒的回灌里打转，60 秒用完也没成文 ⇒ 上层只能重派。
    static func deadEndLimit(for context: AgentLoopContext) -> Int {
        context.sessionID.contains("#sub-") ? 2 : 6
    }

    /// **一跳的形态指纹**（`FR-AI-31` ③ 空转检测）：要工具 ⇒ 工具名 + 参数指纹；只要答复 ⇒ 答复指纹。
    ///
    /// 用 `AgentFingerprint`（全工程同一处哈希），**不另立算法**；形态相同 = 模型在重复同一动作。
    static func hopSignature(invocations: [AgentToolInvocation], text: String) -> String {
        guard !invocations.isEmpty else { return "text:" + AgentFingerprint.hash(text) }
        let parts = invocations.map { "\($0.name)#\(AgentFingerprint.hash($0.argumentsJSON))" }
        return "tools:" + parts.joined(separator: "|")
    }

    /// 把一次工具调用翻译成「伤害性动作」候选（`FR-AGT-CORE-LOOP-007`）：
    /// **按能力翻译，不认工具名** —— 工具名只许出现在注册表（`AgentToolRegistrySourceTests` 盯着这条）。
    static func preAction(for invocation: AgentToolInvocation, capability: AgentToolCapability) -> AgentPreAction? {
        switch capability {
        case .queryDatabase:
            guard let sql = Self.stringArgument(invocation.argumentsJSON, "query")
                ?? Self.stringArgument(invocation.argumentsJSON, "sql") else { return nil }
            return .sql(sql)
        case .writeFile, .editFile:
            guard let path = Self.pathArgument(invocation.argumentsJSON) else { return nil }
            return .fileWrite(path: path, exists: FileManager.default.fileExists(atPath: path))
        case .runCommand:
            guard let command = Self.stringArgument(invocation.argumentsJSON, "command") else { return nil }
            return .command(command)
        default:
            return nil   // 不落「伤害性动作」四类的，交给下层自己的判据（不猜）
        }
    }

    /// 取参数里的某个字符串键。
    static func stringArgument(_ argumentsJSON: String, _ key: String) -> String? {
        guard let data = argumentsJSON.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let value = object[key] as? String, !value.isEmpty else { return nil }
        return value
    }

    /// 能力 → 文件访问类型（`nil` = 这个能力不落路径，不归运行时边界管）。
    static func fileAccess(for capability: AgentToolCapability) -> AgentFileAccess? {
        switch capability {
        case .readFile, .listDirectory, .search: return .read
        case .writeFile, .editFile: return .write
        default: return nil
        }
    }

    /// 取参数里的路径（没有 `path` 键 ⇒ `nil`，交给下层自己判）。
    static func pathArgument(_ argumentsJSON: String) -> String? {
        guard let data = argumentsJSON.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let path = object["path"] as? String, !path.isEmpty else { return nil }
        return path
    }

    /// 边界违规 → 对模型说的拒绝码：越界说「出界」，只读根说「策略不许」，别的都说「不可用」。
    static func refusal(for violation: AgentSandboxViolation) -> AgentToolRefusal {
        switch violation {
        case .outsideRoots, .invalidPath, .rootMissing: return .outsideWorkspace
        case .writeDeniedReadOnly, .writeDeniedReadOnlyLevel: return .deniedByPolicy
        }
    }
}

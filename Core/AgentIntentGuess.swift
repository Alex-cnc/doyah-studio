import Foundation

/// 意图**揣摩**的结果（`FR-AGT-PLAN-CLAR-001` 判据 ④~⑥ · 2026-12-27 主人令 F2）。
///
/// 口径三条（判据 ⑤ 与 ⑥ 就钉在这里）：
/// 1. 揣摩**由模型完成** —— 这一份结构只由 `parse(raw:)` 从**模型一次调用的输出**里读出来；
///    本地不拿关键词表造一个出来（`AgentIntentGuess` 没有「按标题猜面」这类工厂方法）。
/// 2. 模型给的不是合口径的 JSON ⇒ **如实失败**（`Problem` 逐档点名），调用方降级照旧跑，
///    绝不编一份猜的意图去回显。
/// 3. 四个字段就是契约里那四样：假设 / 依据 / 不确定点 / 建议动作。
public struct AgentIntentGuess: Equatable, Sendable, Codable {

    /// 解析失败的原因（机器码，逐档）。
    public enum Problem: String, Error, Equatable, Sendable {
        /// 回执里找不到 JSON 对象（模型只说了人话）。
        case notJSON
        /// `hypothesis` 缺了或为空。
        case emptyHypothesis
        /// `suggestedAction` 缺了或为空。
        case emptyAction
        /// `evidence` 不是字符串数组（缺键也算）。
        case missingEvidence
        /// `uncertainty` 不是字符串数组（缺键也算）。
        case missingUncertainty
    }

    /// 推断出来的意图（一句话）。
    public var hypothesis: String
    /// 依据：来自哪条事实。
    public var evidence: [String]
    /// 不确定点：哪些地方没把握。
    public var uncertainty: [String]
    /// 建议动作（下一步打算做什么）。
    public var suggestedAction: String

    public init(hypothesis: String, evidence: [String] = [], uncertainty: [String] = [],
                suggestedAction: String) {
        self.hypothesis = hypothesis
        self.evidence = evidence
        self.uncertainty = uncertainty
        self.suggestedAction = suggestedAction
    }

    /// 从模型的一次回复里读结构化意图（**唯一入口**）。
    ///
    /// 容忍围栏代码块（模型常把 JSON 包在 ```json … ``` 里）；除此之外不许宽。
    public static func parse(raw: String) -> Result<AgentIntentGuess, Problem> {
        guard let object = jsonObject(in: raw) else { return .failure(.notJSON) }
        let hypothesis = (object["hypothesis"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !hypothesis.isEmpty else { return .failure(.emptyHypothesis) }
        let action = ((object["suggestedAction"] as? String) ?? (object["suggested_action"] as? String))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !action.isEmpty else { return .failure(.emptyAction) }
        guard let evidence = stringArray(object["evidence"]) else { return .failure(.missingEvidence) }
        let uncertaintyRaw = object["uncertainty"] ?? object["uncertainties"]
        guard let uncertainty = stringArray(uncertaintyRaw) else { return .failure(.missingUncertainty) }
        return .success(AgentIntentGuess(hypothesis: hypothesis,
                                         evidence: evidence,
                                         uncertainty: uncertainty,
                                         suggestedAction: action))
    }

    /// 剥出文本里的第一个 JSON 对象（含围栏时取围栏里的那段）。
    static func jsonObject(in raw: String) -> [String: Any]? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            // 去掉首行围栏（```json / ```）与末尾围栏。
            if let newline = text.firstIndex(of: "\n") { text = String(text[text.index(after: newline)...]) }
            if let fence = text.range(of: "```", options: .backwards) { text = String(text[..<fence.lowerBound]) }
        }
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end else { return nil }
        let slice = String(text[start...end])
        guard let data = slice.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return object
    }

    private static func stringArray(_ value: Any?) -> [String]? {
        guard let array = value as? [Any] else { return nil }
        var out: [String] = []
        for item in array {
            guard let text = item as? String else { return nil }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { out.append(trimmed) }
        }
        return out
    }
}

/// 一次「揣摩」模型调用的请求文本（模型面：中文单语，不随界面语言变 —— 与系统提示同一口径）。
public enum AgentIntentGuessPrompt {

    /// 给模型的一句话规矩 + **只输出 JSON** 的硬形制。
    public static func system() -> String {
        LocalizedStrings.defaultText(.agentIntentGuessPromptSystem)
    }

    /// 本次要揣摩的原话。
    public static func user(text: String) -> String {
        LocalizedStrings.defaultText(.agentIntentGuessPromptUserPrefix) + text
    }
}

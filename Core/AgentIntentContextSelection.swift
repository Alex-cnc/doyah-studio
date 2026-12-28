import Foundation

/// 一条候选上下文段（会话历史轮次 / 记忆 / 文件段）—— `FR-AGT-CORE-CTX-003` 的挑选取材。
public struct AgentContextCandidate: Equatable, Sendable {

    public enum Kind: String, Equatable, Sendable {
        case historyTurn
        case memory
        case fileSegment
    }

    public var id: String
    public var kind: Kind
    public var text: String

    public init(id: String, kind: Kind, text: String) {
        self.id = id
        self.kind = kind
        self.text = text
    }
}

/// 入选的一条 + 「为什么相关」（`FR-AGT-CORE-CTX-003` 判据 ②）。
public struct AgentIntentContextPick: Equatable, Sendable {

    public var candidate: AgentContextCandidate
    /// 可读的入选理由：写出依据的是哪条意图假设、命中了哪些词。
    public var reason: String
    public var matchedTerms: [String]

    public init(candidate: AgentContextCandidate, reason: String, matchedTerms: [String]) {
        self.candidate = candidate
        self.reason = reason
        self.matchedTerms = matchedTerms
    }
}

/// **按意图精准装配**（`FR-AGT-CORE-CTX-003` · 2026-12-27 主人令 G1）。
///
/// 口径：用意图假设（`AgentIntentGuess` · 由 `FR-AGT-PLAN-CLAR-001` 得出）去挑候选上下文 ——
/// 会话历史 / 记忆 / 文件里**只挑相关的那几段**，无关的不进；每条入选要写得出「为什么相关」。
/// 目标是少回合、少调用。
///
/// 六条纪律（与需求判据 ①~⑥ 一一对应）：
/// 1. **真子集**：入选集合永远小于候选全集（全命中也按最弱分淘汰到 `candidates.count - 1`）；
/// 2. **每条入选附理由**：`reason` 写明依据哪条意图假设；
/// 3. **无关段不进**：零命中的一律不选（`diagnose` 的 `unrelatedCandidateSelected` 是对照面）；
/// 4. **被否定即重挑**：`reselect` 不沿用上一轮结果（每次都从头算）；
/// 5. **少回合**：见 `Tests/AgentIntentContextSelectionTests` 的固定题集对比（本文件不测运行态）；
/// 6. **纯函数**：只看入参 —— 不读时钟、不读网络、不读盘。
public enum AgentIntentContextSelector {

    /// 一次最多挑几段。
    public static let defaultLimit = 6

    /// 按意图假设 + 本句原话挑候选。`intent == nil` ⇒ 以原话本身当假设（仍然只挑相关的）。
    public static func select(intent: AgentIntentGuess?,
                              userPrompt: String,
                              candidates: [AgentContextCandidate],
                              limit: Int = defaultLimit) -> [AgentIntentContextPick] {
        guard !candidates.isEmpty else { return [] }
        let hypothesis = intent?.hypothesis ?? ""
        let basis = ([hypothesis,
                      intent?.suggestedAction ?? "",
                      userPrompt] + (intent?.evidence ?? []) + (intent?.uncertainty ?? []))
            .joined(separator: " ")
        let lookup = Array(Set(AgentMemoryRetrieval.terms(from: basis))).sorted()
        guard !lookup.isEmpty else { return [] }

        var scored: [(index: Int, candidate: AgentContextCandidate, matched: [String])] = []
        for (index, candidate) in candidates.enumerated() {
            let lower = candidate.text.lowercased()
            let matched = lookup.filter { lower.contains($0) }
            if matched.isEmpty { continue }
            scored.append((index, candidate, matched))
        }
        // 命中多者在前；同分保持原顺序（稳定 ⇒ 同输入两次一致）。
        scored.sort { lhs, rhs in
            lhs.matched.count != rhs.matched.count ? lhs.matched.count > rhs.matched.count : lhs.index < rhs.index
        }
        // ① 真子集：永远留一条不选（全命中也不行）。
        let cap = min(max(1, limit), max(0, candidates.count - 1))
        if scored.count > cap { scored = Array(scored.prefix(cap)) }

        return scored.map { item in
            let reason = "依据意图假设「" + hypothesis + "」：命中 " + item.matched.joined(separator: "、")
            return AgentIntentContextPick(candidate: item.candidate, reason: reason, matchedTerms: item.matched)
        }
    }

    /// ④ 意图被用户否定之后**重新挑选**：`previous` 只是上一轮的结果 —— 一律不沿用，
    /// 按新意图从头算。留它做入参只为把「没用上」变成可判的形状。
    public static func reselect(intent: AgentIntentGuess?,
                                userPrompt: String,
                                candidates: [AgentContextCandidate],
                                previous: [AgentIntentContextPick],
                                limit: Int = defaultLimit) -> [AgentIntentContextPick] {
        _ = previous
        return select(intent: intent, userPrompt: userPrompt, candidates: candidates, limit: limit)
    }

    /// 会话历史 → 候选（id = `turn-<序号>`）。
    public static func historyCandidates(_ turns: [LLMTurn]) -> [AgentContextCandidate] {
        turns.enumerated().map { index, turn in
            AgentContextCandidate(id: "turn-\(index)", kind: .historyTurn, text: turn.content)
        }
    }

    /// 生产入口用的那一个：从会话历史里只挑相关的那几轮（保持原时间顺序）。
    public static func selectHistoryTurns(_ turns: [LLMTurn],
                                          intent: AgentIntentGuess?,
                                          prompt: String,
                                          limit: Int = defaultLimit) -> [LLMTurn] {
        let candidates = historyCandidates(turns)
        let picks = select(intent: intent, userPrompt: prompt, candidates: candidates, limit: limit)
        let indices = picks.compactMap { pick -> Int? in
            guard pick.candidate.id.hasPrefix("turn-") else { return nil }
            return Int(pick.candidate.id.dropFirst("turn-".count))
        }
        return indices.sorted().compactMap { $0 >= 0 && $0 < turns.count ? turns[$0] : nil }
    }

    /// 坏形状（正常挑选应返回空数组）—— 判据 ①③ 的对照面。
    public enum Violation: String, Equatable, Sendable {
        /// 把候选全收进去了（不是真子集）。
        case selectedAllCandidates
        /// 有入选没写理由。
        case missingReason
        /// 混进了已知的无关段。
        case unrelatedCandidateSelected
    }

    public static func diagnose(candidates: [AgentContextCandidate],
                                selection: [AgentIntentContextPick],
                                unrelatedIDs: Set<String> = []) -> [Violation] {
        var violations: [Violation] = []
        if !candidates.isEmpty, selection.count >= candidates.count {
            violations.append(.selectedAllCandidates)
        }
        if selection.contains(where: { $0.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            violations.append(.missingReason)
        }
        if selection.contains(where: { unrelatedIDs.contains($0.candidate.id) }) {
            violations.append(.unrelatedCandidateSelected)
        }
        return violations
    }
}

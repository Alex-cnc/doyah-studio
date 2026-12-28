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

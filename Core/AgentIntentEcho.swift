import Foundation

/// **意图回显**（`FR-AGT-PLAN-CLAR-001` 判据 ④~⑥ · 2026-12-27 主人令 F2）。
///
/// 一句话：字面往往不等于心里的想法 —— 疑似「字面不全」时，先把推断到的意图**回显给用户**
/// （假设 + 依据 + 不确定点 + 建议动作）再行动；**揣摩由模型完成**（见 `AgentIntentGuess`），
/// 这里只做本地该做的两件分流：
/// 1. `route(for:)` —— **要不要猜**（纯知识问句与明确指令一律不套回显，判据 ⑥）；
/// 2. `render(_:language:)` —— **怎么呈现**（用户说「对」就照它做；说「不是」就改方向）。
public enum AgentIntentEcho {

    /// 要不要走「揣摩 → 回显」这一趟。
    public enum Route: Equatable, Sendable {
        /// 直接干（明确指令 / 纯知识问句 / 已确认的回执）。
        case direct
        /// 字面不全 —— 先揣摩、再把推断的意图回显给用户等确认。
        case echo
    }

    /// 用户对这一条回显的回应（本地只读形状，不替用户判是非）。
    public enum Reply: Equatable, Sendable {
        case confirmed
        case denied
        case other
    }

    /// 等确认的那一份（跟着会话走；`originalPrompt` 是回显前用户说的原话）。
    public struct Pending: Equatable, Sendable, Codable {
        public var sessionID: String
        public var workspace: String
        public var originalPrompt: String
        public var guess: AgentIntentGuess

        public init(sessionID: String, workspace: String, originalPrompt: String, guess: AgentIntentGuess) {
            self.sessionID = sessionID
            self.workspace = workspace
            self.originalPrompt = originalPrompt
            self.guess = guess
        }
    }

    // MARK: - 要不要猜（判据 ⑥）

    /// 指代不清的词：出现任何一个 ⇒ 字面不全（除非已经带了确认回执）。
    static let ambiguousPointers = ["那个", "这个", "那张", "那件", "那些", "那个东西", "它", "上面那个", "前面说的"]

    /// 「纯知识问句」的问法记号（是什么 / 为什么 / 怎么 / 如何 …）。
    static let knowledgeCues = ["什么是", "什么意思", "为什么", "怎么", "如何", "哪个", "哪些", "哪里", "多少", "是否"]

    /// 可执行的动词（明确指令的记号）。
    static let actionVerbs = ["查", "看", "改", "写", "建", "删", "跑", "导", "备份", "恢复", "读", "打开",
                              "更新", "提交", "推送", "拉取", "生成", "统计", "对比", "解释", "优化", "迁移",
                              "清理", "重跑", "校对", "加上", "去掉", "换掉", "移到", "复制", "重命名"]

    /// **要不要猜**：纯知识问句与明确指令不套回显（判据 ⑥）。
    ///
    /// 口径（顺序有讲究）：
    /// 1. 已带「意图已确认」回执 / 空话 ⇒ 直接干；
    /// 2. 疑似字面不全（有指代不清的词）⇒ 回显（哪怕句子里带个动词）；
    /// 3. 纯知识问句（带问法记号且没有指代）⇒ 直接答；
    /// 4. 明确指令（有可执行动词且没有指代）⇒ 直接干；
    /// 5. 其余（只有名词 / 说不清要做什么）⇒ 回显。
    public static func route(for text: String) -> Route {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .direct }
        if isConfirmedPrompt(trimmed) { return .direct }
        if ambiguousPointers.contains(where: { trimmed.contains($0) }) { return .echo }
        if knowledgeCues.contains(where: { trimmed.contains($0) }) { return .direct }
        if actionVerbs.contains(where: { trimmed.contains($0) }) { return .direct }
        return .echo
    }

    // MARK: - 用户怎么回（判据 ④：一否即改方向）

    /// 否定的开头（先判否定：避免「不是对」被「对」吃掉）。
    static let denyPrefixes = ["不是", "不对", "错了", "不是这样", "不是这个", "不要", "重来", "重新", "我没说",
                               "no", "nope", "wrong"]

    /// 尾随标点（全角与半角都剥；用转义写，别在源码里留汉字标点）。
    static let trailingPunctuation: Set<Character> = Set(Array(".,;!~\u{FF0C}\u{3002}\u{FF01}\u{3001}\u{FF1B}"))

    /// 认同的短答复。
    static let confirmReplies: Set<String> = ["对", "对的", "是", "是的", "嗯", "嗯嗯", "没错", "好", "好的",
                                               "可以", "行", "继续", "确认", "ok", "okay", "yes", "y"]

    /// 把用户对回显的那句话分成三档（**本地只分流，不替他判是非**）。
    public static func classifyReply(_ reply: String) -> Reply {
        var text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = text.last, trailingPunctuation.contains(last) { text.removeLast() }
        let lowered = text.lowercased()
        if denyPrefixes.contains(where: { lowered.hasPrefix($0) }) { return .denied }
        if confirmReplies.contains(lowered) { return .confirmed }
        return .other
    }

    // MARK: - 怎么呈现

    /// 把揣摩结果渲染成给用户看的那一段（走语言表，界面切英文就对英文）。
    public static func render(_ guess: AgentIntentGuess, language: AppLanguage) -> String {
        var lines: [String] = []
        lines.append(LocalizedStrings.text(.agentIntentEchoLabelHypothesis, language: language) + guess.hypothesis)
        let separator = LocalizedStrings.text(.agentIntentEchoSeparator, language: language)
        if !guess.evidence.isEmpty {
            lines.append(LocalizedStrings.text(.agentIntentEchoLabelEvidence, language: language)
                         + guess.evidence.joined(separator: separator))
        }
        if !guess.uncertainty.isEmpty {
            lines.append(LocalizedStrings.text(.agentIntentEchoLabelUncertainty, language: language)
                         + guess.uncertainty.joined(separator: separator))
        }
        lines.append(LocalizedStrings.text(.agentIntentEchoLabelAction, language: language) + guess.suggestedAction)
        lines.append(LocalizedStrings.text(.agentIntentEchoFooter, language: language))
        return lines.joined(separator: "\n")
    }

    /// 「意图已确认」回执的记号（模型面：永远中文；路由认它 ⇒ 不再回显）。
    public static var confirmedMarker: String {
        LocalizedStrings.defaultText(.agentIntentEchoConfirmedMarker)
    }

    /// 用户确认之后给循环的那份提示词：原话 + 确认了的理解（判据 ④ 的正向那一半）。
    public static func confirmationPrompt(original: String, guess: AgentIntentGuess) -> String {
        var lines: [String] = []
        lines.append(LocalizedStrings.defaultText(.agentIntentEchoConfirmedLead))
        lines.append(confirmedMarker + " " + guess.hypothesis)
        lines.append(guess.suggestedAction)
        lines.append(LocalizedStrings.defaultText(.agentIntentEchoConfirmedOriginalPrefix) + original)
        return lines.joined(separator: "\n")
    }

    /// 这一句是不是已经带确认回执（带 ⇒ 路由直接干，不再回显）。
    public static func isConfirmedPrompt(_ text: String) -> Bool {
        text.contains(confirmedMarker)
    }
}

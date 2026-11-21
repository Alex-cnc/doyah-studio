import Foundation

/// **「只说不做」的识别与补催**（`FR-AGT-QUAL-VERIFY-003` 家族 · 2026-11-21 真机 QQ 通道）。
///
/// ## 现场（人类主人原话）
///
/// 从手机问「现在能查到天气了吗」，连着四轮收到的都是「我现在跑一次」「我这就去搜」——
/// **一次工具都没真调**。用户只好一句句重复「那你倒是搜啊」，第五轮才真打出 `web_search` /
/// `fetch_url`。观感就是「慢一倍以上」，代价全在那几个空回合上（每轮一次完整模型往返）。
///
/// ## 为什么这不是模型的锅就算完
///
/// 循环层把「没有工具调用的一跳」当成**答完了**直接收尾 —— 对真答案是对的，
/// 对「承诺马上动手」是错的：那句话不是结论，是一个还没执行的意图。判据侧要治的正是这一档：
/// **这一跳没调工具、整轮也没调过工具、正文末尾在承诺动手** ⇒ 不收尾，补一条系统提示再要一次。
///
/// ## 边界（不许扩大）
///
/// · 只在**整轮一次工具都没调过**时才触发：调过工具之后的「我再查一下」是正常叙述，不该催；
/// · 只看**最后一句**（按 。！？换行切）：长正文里引用历史对话（「我前面说我现在去查」）不该被当承诺；
/// · 只催**一次**（与空跳兜底同一条口径）：催完还只说不做就如实收尾，不许无限重来。
public enum AgentPromiseWithoutAction {

    /// 一次判断：这一跳要不要补催。
    ///
    /// - Parameters:
    ///   - text: 这一跳的正文
    ///   - calledToolsThisHop: 这一跳有没有工具调用（有 ⇒ 不是「只说不做」）
    ///   - calledToolsThisRun: 整轮有没有调过工具（调过 ⇒ 不催）
    public static func shouldNudge(text: String,
                                   calledToolsThisHop: Bool,
                                   calledToolsThisRun: Bool) -> Bool {
        guard !calledToolsThisHop, !calledToolsThisRun else { return false }
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return false }          // 空跳走「空跳兜底」那条路，别抢它
        guard let last = lastSentence(of: body) else { return false }
        return patterns.contains { last.range(of: $0, options: .regularExpression) != nil }
    }

    /// 取**最后一句**（按中文句末标点与换行切）。
    ///
    /// 为什么不取「末尾 N 字」：实测反例 —— 一段反复引用「我这就去查」的长正文，其末尾 160 字里
    /// 全是历史引用，会被误判成承诺而白催一次。承诺只可能出现在**收尾那一句**。
    static func lastSentence(of text: String) -> String? {
        let separators = CharacterSet(charactersIn: "。！？!?\n")
        let pieces = text.components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard let last = pieces.last else { return nil }
        return String(last.suffix(tailWindow))
    }

    /// 补催时追加给模型的系统提示。
    public static var nudge: String {
        """
        （系统提示）上一跳你写的是「要去查 / 要去跑」，但**一次工具都没调用** —— 那不是一个结论，
        是一个还没执行的意图。现在二选一：① 立刻真调工具（该调几个就调几个），再据回执回答；
        ② 确实做不到，就直接说做不到和缺什么。**不许**只写一句「我现在去…」就收尾。
        """
    }

    /// 只看末尾这么多个字符（避免长正文里的历史引用被误判）。
    static let tailWindow = 160

    /// 承诺动手的句式（中文为主，英文一并收）。刻意收窄：
    /// 只认「第一人称 + 马上/这就/现在 + 动作动词」这种**明显在承诺**的说法。
    static let patterns: [String] = [
        #"我(现在|马上|这就|立刻|立即)?(去|来)(查|搜|跑|试|执行|看看|抓)"#,
        #"我(现在|马上|这就|立刻|立即)?(查|搜|跑|执行)(一下|一次|一遍)"#,
        #"我(现在|马上|这就|立刻|立即)(查|搜|跑|执行|试|动手|看看)"#,
        #"让我(先)?(现在|马上|这就)?(去|来)?(查|搜|跑|试|执行)(一下|一次|看看)?"#,
        #"(稍等|等一下|等我)[，,]?\s*我?(这就|马上|现在)?(查|搜|跑|执行)"#,
        #"(?i)\b(let me|i'?ll|i will)\s+(now\s+)?(search|check|run|fetch|look)\b"#,
    ]
}

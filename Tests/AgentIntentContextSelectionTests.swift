import XCTest
@testable import DoyahCore

/// `FR-AGT-CORE-CTX-003` 按意图精准装配（2026-12-27 主人令 G1）的机械判据。
///
/// 判六件事：① 真子集（全命中也只留真子集）· ② 每条入选附「为什么相关」·
/// ③ 无关段不进 · ④ 意图被否定即重挑（不沿用上一轮）· ⑤ 固定题集上回合数 / 模型调用次数
/// 少于「全量回放历史」基线（确定性模拟，两组读数都记）· ⑥ 纯函数可注入。
final class AgentIntentContextSelectionTests: XCTestCase {

    // MARK: - 夹具

    private func candidate(_ id: String, _ text: String,
                           kind: AgentContextCandidate.Kind = .historyTurn) -> AgentContextCandidate {
        AgentContextCandidate(id: id, kind: kind, text: text)
    }

    private func guess(_ hypothesis: String, evidence: [String] = []) -> AgentIntentGuess {
        AgentIntentGuess(hypothesis: hypothesis, evidence: evidence, uncertainty: [], suggestedAction: "改默认落页")
    }

    private let intent = AgentIntentGuess(hypothesis: "把笔记默认落页从待办改回笔记",
                                          evidence: ["用户说 Notes 被待办搞乱了"],
                                          uncertainty: [],
                                          suggestedAction: "改 NoteLandingPage.defaultPage")

    // MARK: - ① 真子集

    func testSelectionIsAlwaysAProperSubsetEvenWhenEverythingMatches() {
        // 四个候选都命中意图词 —— 全收就是「全量灌入」，判红。
        let candidates = (0..<4).map { candidate("c\($0)", "笔记默认落页改回笔记（第 \($0) 段）") }
        let picks = AgentIntentContextSelector.select(intent: intent, userPrompt: "改回落页",
                                                      candidates: candidates)
        XCTAssertFalse(picks.isEmpty)
        XCTAssertLessThan(picks.count, candidates.count, "入选必须小于候选全集（真子集）")
        XCTAssertTrue(AgentIntentContextSelector.diagnose(candidates: candidates, selection: picks).isEmpty)

        // 负例：把全部候选塞进 selection ⇒ 判红
        let all = candidates.map { AgentIntentContextPick(candidate: $0, reason: "r", matchedTerms: ["笔记"]) }
        XCTAssertTrue(AgentIntentContextSelector.diagnose(candidates: candidates, selection: all)
            .contains(.selectedAllCandidates))
    }

    // MARK: - ② 每条入选附理由

    func testEveryPickCarriesAReasonNamingTheHypothesis() {
        let candidates = [candidate("h1", "笔记默认落页是待办"), candidate("h2", "今天天气不错")]
        let picks = AgentIntentContextSelector.select(intent: intent, userPrompt: "笔记首屏改回落页",
                                                      candidates: candidates)
        XCTAssertEqual(picks.map(\.candidate.id), ["h1"])
        let reason = picks[0].reason
        XCTAssertTrue(reason.contains(intent.hypothesis), "理由要写出依据哪条意图假设：\(reason)")
        XCTAssertFalse(picks[0].matchedTerms.isEmpty, "要附命中的词（可读的「为什么相关」）")
        XCTAssertTrue(AgentIntentContextSelector.diagnose(candidates: candidates, selection: picks).isEmpty)

        // 负例：理由空白 ⇒ 判红
        let blank = [AgentIntentContextPick(candidate: candidates[0], reason: "   ", matchedTerms: ["笔记"])]
        XCTAssertTrue(AgentIntentContextSelector.diagnose(candidates: candidates, selection: blank)
            .contains(.missingReason))
    }

    // MARK: - ③ 无关段一条都不许混进来（固定用例）

    func testUnrelatedSegmentIsNeverSelected() {
        let candidates = [
            candidate("h1", "笔记首屏默认落页是待办，要改成笔记"),
            candidate("h2", "Postgres 连接超时排查记录"),
            candidate("h3", "菜单栏图标尺寸调成 18pt"),
            candidate("h4", "周末去骑车"),
        ]
        let picks = AgentIntentContextSelector.select(intent: intent, userPrompt: "把笔记首屏改回笔记",
                                                      candidates: candidates)
        let ids = Set(picks.map(\.candidate.id))
        XCTAssertEqual(ids, ["h1"], "只有 h1 跟意图相关")
        for unrelated in ["h2", "h3", "h4"] {
            XCTAssertFalse(ids.contains(unrelated), "无关段 \(unrelated) 不许入选")
        }
        XCTAssertTrue(AgentIntentContextSelector.diagnose(candidates: candidates, selection: picks,
                                                           unrelatedIDs: ["h2", "h3", "h4"]).isEmpty,
                      "对照面：本次挑选没混进无关段")
        // 负例：硬塞一条无关段 ⇒ 判红
        let bad = picks + [AgentIntentContextPick(candidate: candidates[2], reason: "r", matchedTerms: [])]
        XCTAssertTrue(AgentIntentContextSelector.diagnose(candidates: candidates, selection: bad,
                                                           unrelatedIDs: ["h3"]).contains(.unrelatedCandidateSelected))
    }

    // MARK: - ④ 意图被否定即重挑（不沿用上一轮）

    func testReselectAfterNegationDoesNotReusePreviousPicks() {
        let candidates = [
            candidate("h1", "笔记默认落页改回笔记的落地记录"),
            candidate("h2", "终端面板分隔条闪烁的排查"),
            candidate("h3", "导出 xlsx 的大结果集落盘"),
        ]
        let first = AgentIntentContextSelector.select(intent: intent, userPrompt: "改回落页",
                                                      candidates: candidates)
        XCTAssertEqual(first.map(\.candidate.id), ["h1"])

        // 用户说「不对，我说的是终端那条」⇒ 换新假设，重新挑；不许沿用 h1。
        let negated = AgentIntentGuess(hypothesis: "其实要查终端面板分隔条闪烁",
                                       evidence: ["用户否定：换一件事"], uncertainty: [],
                                       suggestedAction: "查终端分隔条")
        let second = AgentIntentContextSelector.reselect(intent: negated, userPrompt: "我说的是终端那条",
                                                         candidates: candidates, previous: first)
        XCTAssertEqual(second.map(\.candidate.id), ["h2"], "按新意图重挑：命中终端那条")
        XCTAssertFalse(second.contains { $0.candidate.id == "h1" }, "不沿用上一轮的挑选结果")
        XCTAssertTrue(second[0].reason.contains(negated.hypothesis), "新理由依据的是新假设")
    }

    // MARK: - ⑥ 纯函数（同输入两次一致；不读时钟 / 网络 / 盘）

    func testSelectionIsPureAndDeterministic() throws {
        let candidates = [
            candidate("h1", "笔记默认落页是待办"),
            candidate("h2", "笔记首屏与落页偏好"),
            candidate("h3", "无关内容"),
        ]
        let a = AgentIntentContextSelector.select(intent: intent, userPrompt: "改回落页", candidates: candidates)
        let b = AgentIntentContextSelector.select(intent: intent, userPrompt: "改回落页", candidates: candidates)
        XCTAssertEqual(a, b, "同输入两次结果必须一致")

        // 源锚点：本文件不碰时钟 / 网络 / 盘
        let url = StateSourceScope.url("Core/AgentIntentContextSelection.swift")
        let text = try String(contentsOf: url, encoding: .utf8)
        let code = text.split(separator: "\n").map { line -> String in
            guard let range = line.range(of: "//") else { return String(line) }
            return String(line[line.startIndex..<range.lowerBound])
        }.joined(separator: "\n")
        for forbidden in ["Date()", "URLSession", "FileManager", "ProcessInfo", "UUID()", "Task {"] {
            XCTAssertFalse(code.contains(forbidden), "挑选是纯函数：不许碰 \(forbidden)")
        }
    }

    // MARK: - ⑤ 固定题集：回合数 / 模型调用次数 对比「全量回放历史」基线

    /// 确定性模拟模型：看见旧结论标记（`【旧】`）⇒ 先确认一次（多一跳），否则直接收尾。
    /// **不是真模型** —— 它只把「全量回放会把过期结论灌进去 ⇒ 多一轮」这件事变成可复算的读数。
    private final class MarkerClient: LLMStreamingClient, @unchecked Sendable {
        private(set) var requests: [LLMRequest] = []

        func stream(_ request: LLMRequest) async throws -> AsyncThrowingStream<LLMStreamEvent, Error> {
            requests.append(request)
            let blob = [request.systemPrompt, request.userPrompt].joined(separator: "\n")
                + "\n" + request.history.map(\.content).joined(separator: "\n")
            // 看见过期结论 ⇒ 第 1 跳先确认（多跑一轮）；第 2 跳起必收尾（不然会一路追问到步数顶）。
            let events: [LLMStreamEvent] = (blob.contains("【旧】") && requests.count == 1)
                ? [.toolCallDelta(index: 0, id: "c\(requests.count)", name: "read_file",
                                  argumentsFragment: "{\"path\":\"a.txt\"}"),
                   .finished(reason: "tool_calls"), .done]
                : [.textDelta("已完成"), .finished(reason: "stop"), .done]
            return AsyncThrowingStream { continuation in
                for event in events { continuation.yield(event) }
                continuation.finish()
            }
        }
    }

    private final class StubDispatcher: AgentToolDispatcher, @unchecked Sendable {
        func dispatch(_ invocation: AgentToolInvocation, approvals: Set<String>) -> AgentToolOutcome {
            .file(AgentToolFileOutput(path: "a.txt", text: "内容", truncated: false, totalBytes: 4))
        }
    }

    private var directory: URL!
    private var store: AgentSessionStore!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("intent-selection-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = AgentSessionStore(directory: directory)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func loopContext(prompt: String) -> AgentLoopContext {
        AgentLoopContext(systemPrompt: "你是助手。", userPrompt: prompt,
                         baseRequest: LLMRequest(endpoint: URL(string: "http://127.0.0.1:11434/v1")!,
                                                 model: "fake", systemPrompt: "", userPrompt: ""),
                         sessionID: "s-g1", workspace: "ws-g1")
    }

    func testFixedQuestionSetFewerTurnsAndModelCallsThanFullHistoryBaseline() async throws {
        struct Task {
            var prompt: String
            var hypothesis: String
            var history: [LLMTurn]
        }
        let tasks: [Task] = [
            Task(prompt: "把笔记首屏默认落页改回笔记",
                 hypothesis: "笔记首屏默认落页从待办改回笔记",
                 history: [LLMTurn(role: "assistant", content: "笔记首屏默认落页是待办（NoteLandingPage.defaultPage）"),
                           LLMTurn(role: "user", content: "【旧】昨天定的版本：菜单栏图标尺寸调 18pt"),
                           LLMTurn(role: "assistant", content: "Postgres 连接超时排查提示")]),
            Task(prompt: "终端面板分隔条拖动闪烁怎么修",
                 hypothesis: "终端面板分隔条拖动时闪烁的缺陷修复",
                 history: [LLMTurn(role: "assistant", content: "终端面板分隔条拖动闪烁：NSView 重绘抖动"),
                           LLMTurn(role: "user", content: "【旧】上周结论：导出 xlsx 大结果集落盘"),
                           LLMTurn(role: "assistant", content: "笔记默认落页改回笔记")]),
            Task(prompt: "导出 xlsx 十万行太大怎么办",
                 hypothesis: "大结果集导出 xlsx 的流式落盘",
                 history: [LLMTurn(role: "assistant", content: "导出 xlsx 流式落盘：十万行分块写"),
                           LLMTurn(role: "user", content: "【旧】旧方案：终端面板分隔条闪烁"),
                           LLMTurn(role: "assistant", content: "笔记首屏默认落页")]),
        ]

        var baselineTurns = 0, baselineCalls = 0
        var selectedTurns = 0, selectedCalls = 0
        for task in tasks {
            let intent = AgentIntentGuess(hypothesis: task.hypothesis, evidence: [], uncertainty: [],
                                          suggestedAction: "")

            // 基线 = 全量回放历史
            let baselineClient = MarkerClient()
            let baselineLoop = AgentLoop(client: baselineClient, dispatcher: StubDispatcher(), sessionStore: store)
            var baselineContext = loopContext(prompt: task.prompt)
            baselineContext.priorTurns = task.history
            let baselineResult = await baselineLoop.run(context: baselineContext)
            baselineTurns += baselineResult.steps
            baselineCalls += baselineClient.requests.count

            // 对比 = 按意图挑选
            let selectedClient = MarkerClient()
            let selectedLoop = AgentLoop(client: selectedClient, dispatcher: StubDispatcher(), sessionStore: store)
            var selectedContext = loopContext(prompt: task.prompt)
            selectedContext.priorTurns = AgentIntentContextSelector.selectHistoryTurns(
                task.history, intent: intent, prompt: task.prompt)
            XCTAssertFalse(selectedContext.priorTurns.contains { $0.content.contains("【旧】") },
                           "过期的旧结论不许进本次请求")
            let selectedResult = await selectedLoop.run(context: selectedContext)
            selectedTurns += selectedResult.steps
            selectedCalls += selectedClient.requests.count
        }

        print("G1 固定题集（3 题）：全量回放 回合 \(baselineTurns) / 调用 \(baselineCalls)；"
              + "按意图挑选 回合 \(selectedTurns) / 调用 \(selectedCalls)")
        XCTAssertLessThan(selectedTurns, baselineTurns, "按意图挑选的回合数必须明显更少")
        XCTAssertLessThan(selectedCalls, baselineCalls, "模型调用次数也必须更少")
        XCTAssertEqual(selectedCalls, selectedTurns, "模拟里一跳一次调用")
    }
}

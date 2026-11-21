import XCTest
@testable import DoyahCore

/// **只说不做兜底**（2026-11-21 真机 · QQ 通道）。
///
/// 现场：从手机问「现在能查到天气了吗」，连着四轮回「我现在跑一次」「我这就去搜」——
/// 一次工具都没真调，用户只好重复「那你倒是搜啊」，第五轮才真打出 `web_search` / `fetch_url`。
///
/// 判据四条（每条都配了会判红的负例形态）：
/// ① 识别：真机那几句承诺 → 判要催；真答案 / 已调工具 / 长正文引用历史 → 判不催（负例）；
/// ② 循环：第一跳只承诺 ⇒ 补催一次，第二跳真调工具 ⇒ 按回执收尾（步数 = 2，工具真的跑了）；
/// ③ 循环：连着只承诺 ⇒ **只催一次**，不许无限重来（步数 = 2）；
/// ④ 循环：一上来就给真答案 ⇒ 不多调一次模型（步数 = 1）。
final class AgentPromiseWithoutActionTests: XCTestCase {

    // MARK: - ① 识别

    func testRealWorldPromisesAreDetected() {
        let real = [
            "我现在跑一次，稍等。",
            "我这就去搜一下。",
            "让我先查一下天气工具。",
            "好，我马上执行。",
            "Let me check the weather now.",
        ]
        for text in real {
            XCTAssertTrue(AgentPromiseWithoutAction.shouldNudge(
                text: text, calledToolsThisHop: false, calledToolsThisRun: false),
                "该催却放过了：\(text)")
        }
    }

    /// **负例**：下面四种都**不许**催（催错就是白打电话、还打断正常回答）
    func testGenuineAnswersAreNotNudged() {
        // ① 真答案
        XCTAssertFalse(AgentPromiseWithoutAction.shouldNudge(
            text: "东京，晴，+20°C。来源 wttr.in。", calledToolsThisHop: false, calledToolsThisRun: false))
        // ② 这一跳调了工具
        XCTAssertFalse(AgentPromiseWithoutAction.shouldNudge(
            text: "我现在跑一次。", calledToolsThisHop: true, calledToolsThisRun: true))
        // ③ 整轮调过工具（叙述「我再查一下」是正常跟进）
        XCTAssertFalse(AgentPromiseWithoutAction.shouldNudge(
            text: "结果只有一行，我再查一下另一个源。", calledToolsThisHop: false, calledToolsThisRun: true))
        // ④ 长正文里引用历史，末尾是真结论
        let long = String(repeating: "前面我说「我这就去查」，但那是没做。", count: 20) + "现在结论：查不到。"
        XCTAssertFalse(AgentPromiseWithoutAction.shouldNudge(
            text: long, calledToolsThisHop: false, calledToolsThisRun: false))
    }

    // MARK: - 夹具

    private enum Script {
        /// 只说不做：有正文、无工具
        case promise(String)
        /// 真调一次工具
        case toolCall
        /// 收尾答案
        case answer(String)
    }

    private final class ScriptedClient: LLMStreamingClient, @unchecked Sendable {
        private var script: [Script]
        private let lock = NSLock()
        private(set) var calls = 0
        init(_ script: [Script]) { self.script = script }
        func stream(_ request: LLMRequest) async throws -> AsyncThrowingStream<LLMStreamEvent, Error> {
            lock.lock()
            calls += 1
            let step = script.isEmpty ? Script.answer("（用尽）") : script.removeFirst()
            lock.unlock()
            let events: [LLMStreamEvent]
            switch step {
            case let .promise(text):
                events = [.textDelta(text), .finished(reason: "stop"), .done]
            case .toolCall:
                events = [.toolCallDelta(index: 0, id: "call-0", name: "read_file",
                                        argumentsFragment: #"{"path":"a.txt"}"#),
                          .finished(reason: "tool_calls"), .done]
            case let .answer(text):
                events = [.textDelta(text), .finished(reason: "stop"), .done]
            }
            return AsyncThrowingStream { continuation in
                for event in events { continuation.yield(event) }
                continuation.finish()
            }
        }
    }

    /// 只读工具的分发器：记下被调了几次（判据要看「工具真的跑了」）。
    private final class CountingDispatcher: AgentToolDispatcher, @unchecked Sendable {
        private let lock = NSLock()
        private(set) var calls = 0
        func dispatch(_ invocation: AgentToolInvocation, approvals: Set<String>) -> AgentToolOutcome {
            lock.lock(); calls += 1; lock.unlock()
            return .file(AgentToolFileOutput(path: "a.txt", text: "ok", truncated: false, totalBytes: 2))
        }
    }

    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("agent-promise-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func run(_ client: ScriptedClient,
                     dispatcher: CountingDispatcher) async -> AgentLoopResult {
        let loop = AgentLoop(client: client, dispatcher: dispatcher,
                             sessionStore: AgentSessionStore(directory: directory))
        let context = AgentLoopContext(systemPrompt: "s", userPrompt: "现在能查到天气了吗",
                                       baseRequest: LLMRequest(endpoint: URL(string: "http://127.0.0.1:11434/v1")!,
                                                               model: "m", systemPrompt: "", userPrompt: ""),
                                       sessionID: "s-promise", workspace: "ws")
        return await loop.run(context: context)
    }

    // MARK: - ② 补催后真的动手

    func testPromiseThenToolCallIsNudgedOnce() async {
        let dispatcher = CountingDispatcher()
        let client = ScriptedClient([
            .promise("我现在跑一次，稍等。"),
            .toolCall,
            .answer("查到了：a.txt 里写着 ok。"),
        ])
        let result = await run(client, dispatcher: dispatcher)
        XCTAssertGreaterThanOrEqual(dispatcher.calls, 1, "补催之后必须真的调了工具")
        XCTAssertEqual(client.calls, 3, "承诺 1 跳 + 工具 1 跳 + 结论 1 跳")
        XCTAssertTrue(result.text.contains("ok"), "结论应据回执：\(result.text.prefix(120))")
    }

    // MARK: - ③ 只催一次（负例：不许无限重来）

    func testRepeatedPromisesAreOnlyNudgedOnce() async {
        let dispatcher = CountingDispatcher()
        let client = ScriptedClient([
            .promise("我现在跑一次，稍等。"),
            .promise("我这就去搜。"),
            .promise("让我再试一次。"),
        ])
        let result = await run(client, dispatcher: dispatcher)
        XCTAssertEqual(client.calls, 2, "只许补催一次：承诺 1 跳 + 补催 1 跳")
        XCTAssertEqual(result.steps, 2)
        XCTAssertEqual(dispatcher.calls, 0)
    }

    // MARK: - ④ 真答案不多调一次

    func testDirectAnswerIsNotNudged() async {
        let dispatcher = CountingDispatcher()
        let client = ScriptedClient([.answer("查不到：没有联网工具。")])
        let result = await run(client, dispatcher: dispatcher)
        XCTAssertEqual(client.calls, 1, "真答案不该多打一次模型")
        XCTAssertEqual(result.steps, 1)
    }
}

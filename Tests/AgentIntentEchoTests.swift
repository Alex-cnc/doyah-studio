import XCTest
@testable import DoyahCore

/// `FR-AGT-PLAN-CLAR-001` 判据 ④~⑥（意图回显 · 2026-12-27 主人令 F2）的机械判据。
///
/// 判五件事：
/// ① 模糊输入（指代不清 / 只有名词）⇒ 一次「揣摩」模型调用 + 回显，**不跑主循环**；
/// ② 用户回「对」⇒ 把原话改写成确认回执，主循环才动手；回「不是」⇒ 旧的不沿用、按新话重新分流；
/// ③ 揣摩是**模型一次调用的结构化结果**（`hypothesis` / `evidence` / `uncertainty` / `suggestedAction`）；
///    本地关键词表只做「要不要猜」的分流，**不造意图**（非 JSON 的回复 ⇒ 如实降级，不编回显）；
/// ④ 纯知识问句与明确指令**不套回显**（一次揣摩调用都不发）；
/// ⑤ 回显文案走语言表（中英各一份）。
final class AgentIntentEchoTests: XCTestCase {

    private final class ScriptedClient: LLMStreamingClient, @unchecked Sendable {
        var hops: [[LLMStreamEvent]]
        private(set) var requests: [LLMRequest] = []

        init(_ hops: [[LLMStreamEvent]]) { self.hops = hops }

        func stream(_ request: LLMRequest) async throws -> AsyncThrowingStream<LLMStreamEvent, Error> {
            requests.append(request)
            let events = hops.isEmpty ? [.textDelta("dry"), .done] : hops.removeFirst()
            return AsyncThrowingStream { continuation in
                for event in events { continuation.yield(event) }
                continuation.finish()
            }
        }
    }

    private final class RecordingDispatcher: AgentToolDispatcher, @unchecked Sendable {
        private(set) var invoked: [AgentToolInvocation] = []
        func dispatch(_ invocation: AgentToolInvocation, approvals: Set<String>) -> AgentToolOutcome {
            invoked.append(invocation)
            return .file(AgentToolFileOutput(path: "a.txt", text: "x", truncated: false, totalBytes: 1))
        }
    }

    private var directory: URL!
    private var sessionStore: AgentSessionStore!
    private var echoStore: AgentIntentEchoPendingStore!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("agent-intent-echo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        sessionStore = AgentSessionStore(directory: directory)
        echoStore = AgentIntentEchoPendingStore(directory: directory)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeContext(_ userText: String, enableEcho: Bool = true) -> AgentLoopContext {
        var context = AgentLoopContext(systemPrompt: "你是助手。", userPrompt: userText,
                                       baseRequest: LLMRequest(endpoint: URL(string: "http://127.0.0.1:11434/v1")!,
                                                               model: "fake", systemPrompt: "", userPrompt: ""),
                                       sessionID: "s-echo", workspace: "ws-1")
        context.intentEcho = enableEcho
        context.replyLanguage = .simplifiedChinese
        context.intentEchoStore = echoStore
        return context
    }

    private var guessJSON: String {
        #"{"hypothesis":"把 README 更新成新版本说明","evidence":["上一轮提到 README"],"uncertainty":["不确定是哪个 README"],"suggestedAction":"先确认文件名再改"}"#
    }

    private func guessHop(_ payload: String = #"{"hypothesis":"把 README 更新成新版本说明","evidence":["上一轮提到 README"],"uncertainty":["不确定是哪个 README"],"suggestedAction":"先确认文件名再改"}"#) -> [LLMStreamEvent] {
        [.textDelta(payload), .finished(reason: "stop"), .done]
    }

    // MARK: - ③ 要不要猜：纯知识问句 / 明确指令不套回显（判据 ⑥）

    func testRouteSendsClearCommandsAndKnowledgeQuestionsDirect() {
        XCTAssertEqual(AgentIntentEcho.route(for: "什么是 MVCC？"), .direct)
        XCTAssertEqual(AgentIntentEcho.route(for: "为什么这条 SQL 慢"), .direct)
        XCTAssertEqual(AgentIntentEcho.route(for: "把 Docs/README 第 3 行改成 hello"), .direct)
        XCTAssertEqual(AgentIntentEcho.route(for: "删掉 tmp 目录"), .direct)
        XCTAssertEqual(AgentIntentEcho.route(for: "   "), .direct)
    }

    func testRouteEchoesAmbiguousReferences() {
        XCTAssertEqual(AgentIntentEcho.route(for: "那个东西帮我弄一下"), .echo)
        XCTAssertEqual(AgentIntentEcho.route(for: "帮我看看那张表"), .echo)
        XCTAssertEqual(AgentIntentEcho.route(for: "处理一下它"), .echo)
    }

    func testReplyClassification() {
        XCTAssertEqual(AgentIntentEcho.classifyReply("对"), .confirmed)
        XCTAssertEqual(AgentIntentEcho.classifyReply("是的。"), .confirmed)
        XCTAssertEqual(AgentIntentEcho.classifyReply("OK"), .confirmed)
        XCTAssertEqual(AgentIntentEcho.classifyReply("不是，我要的是另一份"), .denied)
        XCTAssertEqual(AgentIntentEcho.classifyReply("不对"), .denied)
        XCTAssertEqual(AgentIntentEcho.classifyReply("看看 a.txt"), .other)
    }

    // MARK: - ③ 揣摩是结构化模型输出；本地不造意图（判据 ⑤）

    func testParseAcceptsFencedJSONFromModel() {
        let fenced = "```json\n" + guessJSON + "\n```"
        guard case .success(let guess) = AgentIntentGuess.parse(raw: fenced) else {
            return XCTFail("围栏里的 JSON 该读得出来")
        }
        XCTAssertEqual(guess.hypothesis, "把 README 更新成新版本说明")
        XCTAssertEqual(guess.evidence, ["上一轮提到 README"])
        XCTAssertEqual(guess.uncertainty, ["不确定是哪个 README"])
        XCTAssertEqual(guess.suggestedAction, "先确认文件名再改")
    }

    func testParseRejectsNonJSONOrMissingFields() {
        // 负例：模型只说了人话 ⇒ 不认；本地关键词表也**不许**拿它造一份意图出来。
        XCTAssertEqual(AgentIntentGuess.parse(raw: "我觉得你想改一下那个文件").failureValue, .notJSON)
        XCTAssertEqual(AgentIntentGuess.parse(raw: #"{"evidence":[],"uncertainty":[],"suggestedAction":"x"}"#).failureValue,
                       .emptyHypothesis)
        XCTAssertEqual(AgentIntentGuess.parse(raw: #"{"hypothesis":"h","evidence":[],"uncertainty":[]}"#).failureValue,
                       .emptyAction)
        XCTAssertEqual(AgentIntentGuess.parse(raw: #"{"hypothesis":"h","suggestedAction":"x","uncertainty":[]}"#).failureValue,
                       .missingEvidence)
        XCTAssertEqual(AgentIntentGuess.parse(raw: #"{"hypothesis":"h","evidence":[],"suggestedAction":"x"}"#).failureValue,
                       .missingUncertainty)
    }

    func testLocalRouterNeverProducesAGuess() {
        // 路由只回答「要不要猜」（`.direct` / `.echo`）—— 它给不出任何揣摩字段；
        // 负例：把路由认得的字面当模型回复喂给 `parse` ⇒ 必失败（本地不造意图）。
        XCTAssertEqual(AgentIntentEcho.route(for: "那个东西帮我弄一下"), .echo)
        XCTAssertEqual(AgentIntentGuess.parse(raw: "那个东西帮我弄一下").failureValue, .notJSON)
    }

    // MARK: - ① 模糊输入 ⇒ 一次揣摩调用 + 回显，不跑主循环

    func testLoopEchoesGuessInsteadOfRunningTask() async {
        let client = ScriptedClient([guessHop(), [.textDelta("done"), .finished(reason: "stop"), .done]])
        let dispatcher = RecordingDispatcher()
        let loop = AgentLoop(client: client, dispatcher: dispatcher, sessionStore: sessionStore)

        let result = await loop.run(context: makeContext("那个东西帮我弄一下"))

        XCTAssertEqual(client.requests.count, 1, "只做一次揣摩调用 —— 主循环那一步还没跑")
        XCTAssertTrue(dispatcher.invoked.isEmpty, "回显这一轮不执行任何工具")
        guard case .finished(let text) = result.outcome else { return XCTFail("回显是一句答复，不是失败") }
        XCTAssertTrue(text.contains("把 README 更新成新版本说明"), "回显要写出推断的假设：\(text)")
        XCTAssertTrue(text.contains("不确定是哪个 README"), "回显要写出不确定点：\(text)")
        XCTAssertTrue(text.contains("先确认文件名再改"), "回显要写出建议动作：\(text)")
        XCTAssertEqual(result.steps, 1)
        // 揣摩请求不带工具（只出结构化意图，不执行动作）。
        XCTAssertNil(client.requests[0].tools)
        XCTAssertEqual(client.requests[0].systemPrompt, AgentIntentGuessPrompt.system())
        // 等确认的那一份记下来了（带原话）。
        let pending = echoStore.load(sessionID: "s-echo", workspace: "ws-1")
        XCTAssertEqual(pending?.originalPrompt, "那个东西帮我弄一下")
        XCTAssertEqual(pending?.guess.hypothesis, "把 README 更新成新版本说明")
    }

    // MARK: - ⑥ 回显正文要上屏 / 不过声明溯源 / 揣摩调用要留痕（2026-12-31 真机三处修）

    private final class RecordingObserver: AgentLoopObserver, @unchecked Sendable {
        private let lock = NSLock()
        private var storage: [AgentLoopEvent] = []
        var events: [AgentLoopEvent] {
            lock.lock(); defer { lock.unlock() }
            return storage
        }
        func observe(_ event: AgentLoopEvent) async {
            lock.lock(); storage.append(event); lock.unlock()
        }
    }

    private final class RecordingAuditSink: AgentAuditSink, @unchecked Sendable {
        private let lock = NSLock()
        private var storage: [AgentActionRecord] = []
        var records: [AgentActionRecord] {
            lock.lock(); defer { lock.unlock() }
            return storage
        }
        func record(_ record: AgentActionRecord) async {
            lock.lock(); storage.append(record); lock.unlock()
        }
    }

    /// 真机 2026-12-31：回显正文只进会话文件、没 emit ⇒ App 的对话流只显示一句「这一轮说完了」。
    func testEchoIsStreamedSoTheAppCanShowIt() async {
        let client = ScriptedClient([guessHop()])
        let observer = RecordingObserver()
        let loop = AgentLoop(client: client, dispatcher: RecordingDispatcher(),
                             sessionStore: sessionStore, observer: observer)

        _ = await loop.run(context: makeContext("那个东西帮我弄一下"))

        let deltas = observer.events.compactMap { event -> String? in
            if case .delta(let piece) = event { return piece }
            return nil
        }
        XCTAssertEqual(deltas.count, 1, "回显正文要作为一条增量发给观察口（App 的对话流只吃 .hopStarted / .delta）")
        XCTAssertTrue(deltas.joined().contains("把 README 更新成新版本说明"), deltas.joined())
    }

    /// 真机 2026-12-31：回显被「声明溯源」审成 5 条无出处断言并弹横幅 —— 回显不是结论，不该审。
    func testEchoIsNotAuditedAsADeliverableAnswer() async {
        let client = ScriptedClient([guessHop()])
        let loop = AgentLoop(client: client, dispatcher: RecordingDispatcher(), sessionStore: sessionStore)

        let result = await loop.run(context: makeContext("那个东西帮我弄一下"))

        XCTAssertNil(result.answerProvenance, "回显是问用户认不认这份推断，不是结论 —— 不该被声明溯源审查")
    }

    /// 真机 2026-12-31：揣摩那一次模型调用绕开了循环里的 `audit?.record`，审计账上一条都没有。
    func testGuessModelCallIsAudited() async {
        let sink = RecordingAuditSink()
        let client = ScriptedClient([guessHop()])
        let loop = AgentLoop(client: client, dispatcher: RecordingDispatcher(),
                             sessionStore: sessionStore, audit: sink)

        _ = await loop.run(context: makeContext("那个东西帮我弄一下"))

        let calls = sink.records.filter { $0.resolvedOrigin == .modelCall }
        XCTAssertEqual(calls.count, 1, "揣摩那一次也是模型调用 —— 要留痕（FR-AGT-GUARD-SOUL-002）")
        XCTAssertEqual(calls.first?.outcome, .generated)
        XCTAssertTrue(calls.first?.detail?.contains("intentGuess") == true, calls.first?.detail ?? "nil")
    }

    // MARK: - ② 用户一否即改方向 / 说「对」才动手（判据 ④）

    func testConfirmationRewritesPromptAndRunsTask() async {
        try? echoStore.save(AgentIntentEcho.Pending(sessionID: "s-echo", workspace: "ws-1",
                                                    originalPrompt: "那个东西帮我弄一下",
                                                    guess: AgentIntentGuess(hypothesis: "把 README 更新成新版本说明",
                                                                            evidence: [], uncertainty: [],
                                                                            suggestedAction: "先确认文件名再改")))
        let client = ScriptedClient([[.textDelta("已改好"), .finished(reason: "stop"), .done]])
        let dispatcher = RecordingDispatcher()
        let loop = AgentLoop(client: client, dispatcher: dispatcher, sessionStore: sessionStore)

        let result = await loop.run(context: makeContext("对"))

        XCTAssertEqual(client.requests.count, 1, "确认后直接跑主循环，不再做揣摩调用")
        let prompt = client.requests[0].userPrompt
        XCTAssertTrue(prompt.contains(AgentIntentEcho.confirmedMarker), "确认回执带记号：\(prompt)")
        XCTAssertTrue(prompt.contains("把 README 更新成新版本说明"), "确认的是那一份理解：\(prompt)")
        XCTAssertTrue(prompt.contains("那个东西帮我弄一下"), "原话要在：\(prompt)")
        XCTAssertEqual(result.outcome, .finished(text: "已改好"))
        XCTAssertNil(echoStore.load(sessionID: "s-echo", workspace: "ws-1"), "确认过就清掉，不沿用")
    }

    func testDenialDropsOldGuessAndReGuessesFromTheNewWords() async {
        try? echoStore.save(AgentIntentEcho.Pending(sessionID: "s-echo", workspace: "ws-1",
                                                    originalPrompt: "那个东西帮我弄一下",
                                                    guess: AgentIntentGuess(hypothesis: "旧的猜测",
                                                                            suggestedAction: "旧动作")))
        let newGuess = #"{"hypothesis":"把 notes 的 README 看一遍","evidence":["用户提到了 notes"],"uncertainty":[],"suggestedAction":"读 notes 的 README"}"#
        let client = ScriptedClient([guessHop(newGuess), [.textDelta("done"), .done]])
        let dispatcher = RecordingDispatcher()
        let loop = AgentLoop(client: client, dispatcher: dispatcher, sessionStore: sessionStore)

        let result = await loop.run(context: makeContext("不是那个，帮我看看那个 notes 目录"))

        XCTAssertEqual(client.requests.count, 1, "否了之后按新话重新揣摩一次")
        let prompt = client.requests[0].userPrompt
        XCTAssertFalse(prompt.contains("旧的猜测"), "旧的那一份不沿用：\(prompt)")
        XCTAssertTrue(prompt.contains("帮我看看那个 notes 目录"), "揣摩用的是用户新说的那句话：\(prompt)")
        guard case .finished(let text) = result.outcome else { return XCTFail("应当给出新的回显") }
        XCTAssertTrue(text.contains("把 notes 的 README 看一遍"), text)
        XCTAssertEqual(echoStore.load(sessionID: "s-echo", workspace: "ws-1")?.guess.hypothesis, "把 notes 的 README 看一遍")
    }

    // MARK: - ④ 纯知识问句 / 明确指令不套回显（判据 ⑥）

    func testKnowledgeQuestionDoesNotTriggerGuessCall() async {
        let client = ScriptedClient([[.textDelta("因为没建索引"), .finished(reason: "stop"), .done]])
        let dispatcher = RecordingDispatcher()
        let loop = AgentLoop(client: client, dispatcher: dispatcher, sessionStore: sessionStore)

        let result = await loop.run(context: makeContext("为什么这条 SQL 慢？"))

        XCTAssertEqual(client.requests.count, 1, "纯知识问句不套回显：只发起主循环那一次")
        XCTAssertEqual(result.outcome, .finished(text: "因为没建索引"))
        XCTAssertNil(echoStore.load(sessionID: "s-echo", workspace: "ws-1"))
        XCTAssertFalse(client.requests[0].systemPrompt.contains("意图揣摩"), "没走揣摩提示词")
    }

    func testExplicitCommandDoesNotTriggerGuessCall() async {
        let client = ScriptedClient([[.textDelta("done"), .finished(reason: "stop"), .done]])
        let dispatcher = RecordingDispatcher()
        let loop = AgentLoop(client: client, dispatcher: dispatcher, sessionStore: sessionStore)

        _ = await loop.run(context: makeContext("把 Docs/README 第 3 行改成 hello"))

        XCTAssertEqual(client.requests.count, 1, "明确指令直接干")
        XCTAssertNil(echoStore.load(sessionID: "s-echo", workspace: "ws-1"))
    }

    // MARK: - 降级：揣摩没给出结构化结果 ⇒ 照旧跑，不编回显

    func testModelNonJSONReplyDegradesToNormalLoop() async {
        let client = ScriptedClient([[.textDelta("我觉得你想改一下文件"), .finished(reason: "stop"), .done],
                                     [.textDelta("done"), .finished(reason: "stop"), .done]])
        let dispatcher = RecordingDispatcher()
        let loop = AgentLoop(client: client, dispatcher: dispatcher, sessionStore: sessionStore)

        let result = await loop.run(context: makeContext("那个东西帮我弄一下"))

        XCTAssertEqual(client.requests.count, 2, "揣摩没给出结构化结果 ⇒ 照旧把原话交给主循环")
        XCTAssertEqual(result.outcome, .finished(text: "done"))
        XCTAssertNil(echoStore.load(sessionID: "s-echo", workspace: "ws-1"), "没编出一份等确认的")
    }

    func testEchoDisabledKeepsOldBehaviour() async {
        let client = ScriptedClient([[.textDelta("done"), .finished(reason: "stop"), .done]])
        let dispatcher = RecordingDispatcher()
        let loop = AgentLoop(client: client, dispatcher: dispatcher, sessionStore: sessionStore)

        _ = await loop.run(context: makeContext("那个东西帮我弄一下", enableEcho: false))

        XCTAssertEqual(client.requests.count, 1, "开关关着 ⇒ 老路径一字不变")
    }

    // MARK: - ⑤ 回显文案走语言表（中英各一份）

    func testRenderFollowsLanguage() {
        let guess = AgentIntentGuess(hypothesis: "更新 README", evidence: ["上次说过"], uncertainty: ["哪个文件"],
                                     suggestedAction: "先问一句")
        let zh = AgentIntentEcho.render(guess, language: .simplifiedChinese)
        let en = AgentIntentEcho.render(guess, language: .english)
        for piece in ["更新 README", "上次说过", "哪个文件", "先问一句"] {
            XCTAssertTrue(zh.contains(piece), zh)
            XCTAssertTrue(en.contains(piece), en)
        }
        XCTAssertTrue(zh.contains("我理解你要的是"), zh)
        XCTAssertTrue(en.contains("What I understand you want"), en)
        XCTAssertFalse(en.contains("我理解你要的是"), "英文界面不许印中文标签：\(en)")
    }
}

private extension Result where Failure == AgentIntentGuess.Problem {
    var failureValue: AgentIntentGuess.Problem? {
        if case .failure(let problem) = self { return problem }
        return nil
    }
}

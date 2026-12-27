import XCTest
@testable import DoyahCore

/// `FR-AGT-CORE-LOOP-004` 判据 ⑦~⑨（步骤执行面 · 主人令 D2 · 2026-12-27）的机械判据。
///
/// 判四件事：
/// ① 本地面的步骤**不产生模型请求**（本地直接跑完，模型请求次数不涨）；
/// ② 模型面的步骤**必须留一句为什么走模型**（缺理由如实拒）；
/// ③ 判不了不猜（没标面 / 标了 local 没给本地调用 ⇒ `.cannotJudge`，没有「中文标题 → 本地」的关键词表）；
/// ④ 本地面只许本地可判定的读类工具（写 / 命令 / 联网 / 派子代理 ⇒ 如实拒）。
final class AgentStepSurfaceTests: XCTestCase {

    private final class ScriptedClient: LLMStreamingClient, @unchecked Sendable {
        var hops: [[LLMStreamEvent]]
        private(set) var requests: [LLMRequest] = []

        init(_ hops: [[LLMStreamEvent]]) { self.hops = hops }

        func stream(_ request: LLMRequest) async throws -> AsyncThrowingStream<LLMStreamEvent, Error> {
            requests.append(request)
            let events = hops.isEmpty ? [.textDelta("（脚本用尽）"), .done] : hops.removeFirst()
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
            return .file(AgentToolFileOutput(path: "a.txt", text: "内容", truncated: false, totalBytes: 6))
        }
    }

    private var directory: URL!
    private var store: AgentSessionStore!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("agent-step-surface-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = AgentSessionStore(directory: directory)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private var context: AgentLoopContext {
        AgentLoopContext(systemPrompt: "你是助手。", userPrompt: "读一下 a.txt",
                         baseRequest: LLMRequest(endpoint: URL(string: "http://127.0.0.1:11434/v1")!,
                                                 model: "fake", systemPrompt: "", userPrompt: ""),
                         sessionID: "s-surface", workspace: "ws-1")
    }

    private var registry: AgentToolRegistry { .standard }

    private func localItem(id: String = "s1",
                           tool: String = "read_file",
                           arguments: String = #"{"path":"a.txt"}"#) -> AgentTaskItem {
        AgentTaskItem(id: id, title: "读一下 a.txt", status: .pending,
                      surface: .localTool,
                      localTool: AgentLocalStepSpec(tool: tool, argumentsJSON: arguments))
    }

    // MARK: - ① 本地面：不产生模型请求

    func testGateRunsLocalStepForLocalSurface() {
        XCTAssertEqual(AgentStepSurfaceGate.decide(localItem(), registry: registry),
                       .runLocal(tool: "read_file", argumentsJSON: #"{"path":"a.txt"}"#))
    }

    func testLoopRunsLocalStepBeforeAnyModelRequest() async {
        let client = ScriptedClient([[.textDelta("done"), .finished(reason: "stop"), .done]])
        let dispatcher = RecordingDispatcher()
        let taskList = AgentTaskListStore()
        taskList.replace(with: [localItem()])
        let loop = AgentLoop(client: client, dispatcher: dispatcher, sessionStore: store,
                             taskListStore: taskList)

        let result = await loop.run(context: context)

        XCTAssertEqual(dispatcher.invoked.map(\.name), ["read_file"], "本地步骤由分派器直接跑，不问模型")
        XCTAssertEqual(dispatcher.invoked.first?.argumentsJSON, #"{"path":"a.txt"}"#)
        XCTAssertEqual(client.requests.count, 1, "本地步骤没多要一次模型请求（只有最后那一跳）")
        XCTAssertEqual(result.outcome, .finished(text: "done"))
        XCTAssertEqual(result.executedTools.map(\.name), ["read_file"])
        XCTAssertTrue(client.requests[0].userPrompt.contains("read_file"),
                      "本地结果要进回灌：\(client.requests[0].userPrompt)")
        XCTAssertEqual(taskList.snapshot().first?.status, .done, "本地跑完就标 done")
    }

    func testLocalStepFallsBackToModelWhenSpecMissing() {
        let item = AgentTaskItem(id: "s1", title: "看一下工作区", status: .pending, surface: .localTool)
        XCTAssertEqual(AgentStepSurfaceGate.decide(item, registry: registry), .cannotJudge(stepID: "s1"),
                       "标了 local 却没给本地调用 ⇒ 判不了，交回模型自己说（不猜）")
    }

    // MARK: - ② 模型面：必须留一句为什么走模型

    func testModelSurfaceDecisionCarriesReason() {
        let item = AgentTaskItem(id: "s2", title: "定实现方案", status: .pending,
                                 surface: .model, surfaceReason: "这步要综合两处代码做取舍")
        XCTAssertEqual(AgentStepSurfaceGate.decide(item, registry: registry),
                       .askModel(reason: "这步要综合两处代码做取舍"))
    }

    func testModelSurfaceWithoutReasonIsRejected() {
        let item = AgentTaskItem(id: "s2", title: "定实现方案", status: .pending, surface: .model)
        XCTAssertEqual(AgentStepSurfaceGate.decide(item, registry: registry),
                       .reject(stepID: "s2", code: "missingModelReason"))
        let blank = AgentTaskItem(id: "s2", title: "定实现方案", status: .pending,
                                  surface: .model, surfaceReason: "   ")
        XCTAssertEqual(AgentStepSurfaceGate.decide(blank, registry: registry),
                       .reject(stepID: "s2", code: "missingModelReason"))
    }

    func testParseRefusesModelSurfaceWithoutReason() {
        let json = #"{"tasks":[{"title":"定方案","status":"pending","surface":"model"}]}"#
        guard case .failure(let problem) = AgentTaskListParse.parse(argumentsJSON: json) else {
            return XCTFail("模型面缺理由该如实拒")
        }
        XCTAssertEqual(problem, .missingModelReason)
    }

    func testLoopRecordsWhyModelForModelSurfaceStep() async {
        let client = ScriptedClient([[.textDelta("done"), .finished(reason: "stop"), .done]])
        let dispatcher = RecordingDispatcher()
        let taskList = AgentTaskListStore()
        taskList.replace(with: [AgentTaskItem(id: "s2", title: "定实现方案", status: .active,
                                              surface: .model, surfaceReason: "要综合两处代码做取舍")])
        let loop = AgentLoop(client: client, dispatcher: dispatcher, sessionStore: store,
                             taskListStore: taskList)

        _ = await loop.run(context: context)

        let turns = store.load(sessionID: "s-surface", workspace: "ws-1").session?.turns ?? []
        XCTAssertTrue(turns.contains { $0.text.contains("why: 要综合两处代码做取舍") },
                      "走了模型的那一步要留一句为什么（可回看）：\(turns.map(\.text))")
        XCTAssertEqual(client.requests.count, 1)
        XCTAssertTrue(dispatcher.invoked.isEmpty, "模型面步骤不派本地工具")
    }

    // MARK: - ③ 判不了不猜（没有关键词表）

    func testUnmarkedStepIsCannotJudgeEvenIfTitleSoundsLocal() {
        // 反例：标题里带「目录」「读」这些词也不许本地猜成 local —— 判据 ⑨ 不许关键词表硬判。
        let item = AgentTaskItem(id: "s3", title: "列出目录并读文件头", status: .pending)
        XCTAssertEqual(AgentStepSurfaceGate.decide(item, registry: registry), .cannotJudge(stepID: "s3"))
    }

    func testLoopDoesNotSkipModelRequestForUnmarkedStep() async {
        let client = ScriptedClient([[.textDelta("done"), .finished(reason: "stop"), .done]])
        let dispatcher = RecordingDispatcher()
        let taskList = AgentTaskListStore()
        taskList.replace(with: [AgentTaskItem(id: "s3", title: "读一下 a.txt", status: .pending)])
        let loop = AgentLoop(client: client, dispatcher: dispatcher, taskListStore: taskList)

        _ = await loop.run(context: context)

        XCTAssertEqual(client.requests.count, 1, "没标面 ⇒ 照旧问模型")
        XCTAssertTrue(dispatcher.invoked.isEmpty, "没标面 ⇒ 不本地跑")
    }

    // MARK: - ④ 本地面只许本地可判定的读类工具

    func testLocalSurfaceRejectsNonLocalTool() {
        let write = localItem(tool: "write_file", arguments: #"{"path":"a.txt","content":"x"}"#)
        XCTAssertEqual(AgentStepSurfaceGate.decide(write, registry: registry),
                       .reject(stepID: "s1", code: "localToolNotLocal"))
        let unknown = localItem(tool: "nope_tool")
        XCTAssertEqual(AgentStepSurfaceGate.decide(unknown, registry: registry),
                       .reject(stepID: "s1", code: "unregisteredLocalTool"))
    }

    func testHumanSurfaceHandsToHuman() {
        let item = AgentTaskItem(id: "s4", title: "等主人确认改哪个分支", status: .pending, surface: .human)
        XCTAssertEqual(AgentStepSurfaceGate.decide(item, registry: registry), .handToHuman)
    }

    // MARK: - 解析（update_tasks 的新字段）

    func testParseReadsSurfaceWhyAndLocalSpec() {
        let json = #"{"tasks":[{"id":"a","title":"读 a.txt","status":"pending","surface":"local","local":{"tool":"read_file","arguments":{"path":"a.txt"}}},{"id":"b","title":"定方案","status":"active","surface":"model","why":"要综合两处代码做取舍"}]}"#
        guard case .success(let items) = AgentTaskListParse.parse(argumentsJSON: json) else {
            return XCTFail("带执行面的清单没解析出来")
        }
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].surface, .localTool)
        XCTAssertEqual(items[0].localTool?.tool, "read_file")
        XCTAssertEqual(items[0].localTool?.argumentsJSON, #"{"path":"a.txt"}"#)
        XCTAssertEqual(items[1].surface, .model)
        XCTAssertEqual(items[1].surfaceReason, "要综合两处代码做取舍")
    }

    func testParseAcceptsStringArgumentsAndFlatLocalKeys() {
        let json = #"{"tasks":[{"title":"搜关键词","surface":"localTool","localTool":"search","localArguments":"{\"query\":\"surface\"}"}]}"#
        guard case .success(let items) = AgentTaskListParse.parse(argumentsJSON: json) else {
            return XCTFail("平铺的本地字段没解析出来")
        }
        XCTAssertEqual(items[0].surface, .localTool)
        XCTAssertEqual(items[0].localTool?.tool, "search")
        XCTAssertEqual(items[0].localTool?.argumentsJSON, #"{"query":"surface"}"#)
    }

    func testParseRefusesBadSurfaceWord() {
        let json = #"{"tasks":[{"title":"某步","surface":"whatever"}]}"#
        guard case .failure(let problem) = AgentTaskListParse.parse(argumentsJSON: json) else {
            return XCTFail("认不出的执行面该如实拒")
        }
        XCTAssertEqual(problem, .badSurface)
    }
}

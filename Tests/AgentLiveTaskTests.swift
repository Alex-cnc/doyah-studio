import XCTest
@testable import DoyahCore
@testable import DoyahStudioApp

/// **真机门控**（`DOYAH_AGENT_LIVE=1` 才跑）：用**真模型端点 + 真工具 + 真 shell** 跑一个开发任务。
///
/// 为什么要有这一件：11-17 之后 12 个代码提交（编排层 / 十项接线 / 手动 compact）**一次都没实跑过** ——
/// 单测全绿证明不了「它能干活」。本件用一个最小但真实的开发任务回答那个问题：
/// 写文件 → 跑起来 → 自验 → 报结论；再跑一遍并行委派，看 `dispatch_subtasks` 到底会不会被触发。
///
/// 口径：
/// · 不给 `DOYAH_AGENT_LIVE=1` ⇒ **跳过**（跳过 ≠ 通过）；
/// · 端点 / 模型 / 密钥从**本机 App 配置**读（`~/Library/Application Support/DoyahStudio/`），不落进代码、不打印；
/// · 审批**当场代签**（`context.approvalDecision` 一律 true），并把「签了几张单」记进读数 ——
///   真机上这里是人点，本轮是自动化 ⇒ 读数里必须写明这一点。
final class AgentLiveTaskTests: XCTestCase {

    // MARK: - 本机配置

    private struct LiveConfig {
        var endpoint: URL
        var model: String
        var apiKey: String
    }

    private func applicationSupport() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/DoyahStudio", isDirectory: true)
    }

    private func liveConfig() throws -> LiveConfig {
        let configURL = applicationSupport().appendingPathComponent("agent.json")
        let data = try Data(contentsOf: configURL)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        let profiles = object["profiles"] as? [[String: Any]] ?? []
        let activeID = object["activeProfileID"] as? String
        let profile = profiles.first { $0["id"] as? String == activeID } ?? profiles.first
        guard let profile,
              let endpointText = profile["endpoint"] as? String,
              let endpoint = URL(string: endpointText),
              let model = profile["model"] as? String else {
            throw XCTSkip("本机没有可用的智能体配置（endpoint / model 取不到）")
        }
        let keyStore = FileAgentKeyStore(
            fileURL: applicationSupport()
                .appendingPathComponent(".secrets/credentials.json", isDirectory: false)
        )
        guard let key = try keyStore.apiKey(), !key.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw XCTSkip("本机没有存模型 API Key")
        }
        return LiveConfig(endpoint: endpoint, model: model, apiKey: key)
    }

    // MARK: - 真 shell 执行器（**生产那条路**：`App/AgentLocalCommandRunner` + 真 PTY shell）

    /// 为什么不用 `Core.AgentCommandExecutor` 直连：它要求 `isExecutableFile(atPath:)` 通过，
    /// 而**裸命令名**（`python3` / `ls`）不解析 PATH ⇒ 一律 `notExecutable`；带路径又被策略拒
    /// （可执行名必须是裸名）。产品里从不这么走：`AppState` 永远给 `AgentLocalCommandRunner`
    /// 注入一个 `AgentShellSession`（真 PTY，argv 拼成一行交给 shell，PATH 由 shell 解析）。
    /// 2026-11-21 第一版夹具直连 Core 执行器 ⇒ 命令全 127，那种读数不能代表产品。
    private func makeRunner(workspace: URL) -> AgentLocalCommandRunner {
        let shell = AgentShellSession(workingDirectory: workspace.path)
        _ = shell.startIfNeeded()
        return AgentLocalCommandRunner(shell: shell)
    }

    // MARK: - 请求旁听（看「回灌给模型的到底是什么」）

    /// 只看**每一跳的 userPrompt 尾部**（回灌段就在那儿）。不看 system、不存密钥。
    private final class RequestMirror: @unchecked Sendable {
        static let shared = RequestMirror()
        private let lock = NSLock()
        private var prompts: [String] = []
        func reset() { lock.lock(); prompts.removeAll(); lock.unlock() }
        func add(_ text: String) { lock.lock(); prompts.append(text); lock.unlock() }
        func snapshot() -> [String] { lock.lock(); defer { lock.unlock() }; return prompts }
    }

    private struct ClientSpy: LLMStreamingClient {
        let base = OpenAICompatibleStreamingClient()
        func stream(_ request: LLMRequest) async throws -> AsyncThrowingStream<LLMStreamEvent, Error> {
            RequestMirror.shared.add(String(request.userPrompt.suffix(1500)))
            return try await base.stream(request)
        }
    }

    // MARK: - 工具轨迹旁听（只读，不改分发行为）

    private final class ToolLogMirror: @unchecked Sendable {
        static let shared = ToolLogMirror()
        private let lock = NSLock()
        private var lines: [String] = []
        func reset() { lock.lock(); lines.removeAll(); lock.unlock() }
        func add(_ text: String) { lock.lock(); lines.append(text); lock.unlock() }
        func snapshot() -> [String] { lock.lock(); defer { lock.unlock() }; return lines }
    }

    private struct LoggingDispatcher: AgentToolDispatcher {
        let base: AgentStandardDispatcher

        func dispatch(_ invocation: AgentToolInvocation, approvals: Set<String>) -> AgentToolOutcome {
            let outcome = base.dispatch(invocation, approvals: approvals)
            record(invocation, outcome)
            return outcome
        }

        func dispatchAsync(_ invocation: AgentToolInvocation, approvals: Set<String>) async -> AgentToolOutcome {
            let outcome = await base.dispatchAsync(invocation, approvals: approvals)
            record(invocation, outcome)
            return outcome
        }

        private func record(_ invocation: AgentToolInvocation, _ outcome: AgentToolOutcome) {
            let arguments = invocation.argumentsJSON.replacingOccurrences(of: "\n", with: " ").prefix(200)
            ToolLogMirror.shared.add("\(invocation.name)(\(arguments)) ⇒ \(Self.brief(outcome))")
        }

        /// 结果的**可读摘要**（够诊断就行：出错的要给拒因原文，跑通的给前 220 字）。
        static func brief(_ outcome: AgentToolOutcome) -> String {
            switch outcome {
            case let .file(output): return "file[\(output.path)] \(output.text.prefix(220))"
            case let .wrote(output): return "wrote[\(output.path)] \(output.text.prefix(120))"
            case let .directory(output): return "dir \(String(describing: output).prefix(160))"
            case let .search(output): return "search \(String(describing: output).prefix(160))"
            case let .rows(output): return "rows \(String(describing: output).prefix(160))"
            case let .command(result): return "command exit=\(result.exitCode) \(result.combined.prefix(220))"
            case let .mcp(call): return "mcp \(String(describing: call).prefix(160))"
            case let .web(output): return "web \(String(describing: output).prefix(160))"
            case let .refused(reason, detail): return "REFUSED \(reason) detail=\(detail)"
            case let .needsApproval(request): return "NEEDS-APPROVAL \(request.toolName)"
            }
        }
    }

    // MARK: - 夹具

    private func makeWorkspace(_ tag: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agent-live-\(tag)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private struct LiveOutcome {
        var finished: Bool
        var steps: Int
        var toolNames: [String]
        var toolLog: [String]
        var text: String
        var approvalRequests: [String]
        var refusals: [String]
        var seconds: Double
    }

    private func runLive(task: String, workspace: URL, config: LiveConfig,
                         maxSteps: Int, subagents: Bool = false) async -> LiveOutcome {
        let systemPrompt = AgentSystemPrompt.build(
            model: config.model,
            endpoint: config.endpoint.absoluteString,
            workspacePath: workspace.path,
            references: []
        )
        let base = LLMRequest(endpoint: config.endpoint, model: config.model, apiKey: config.apiKey,
                              timeoutSeconds: 180, systemPrompt: "", userPrompt: "")
        var context = AgentLoopContext(systemPrompt: systemPrompt, userPrompt: task,
                                       baseRequest: base, sessionID: "live-\(UUID().uuidString)",
                                       workspace: workspace.path)
        // **外发封条**：产品里由 `AgentConfigurationStore.apply(configuration)` 按 `isEnabled` 打开
        // （本机 agent.json `isEnabled = true`）。测试进程没有那份 store ⇒ 在这里对齐同一语义；
        // 不开的话第一次模型调用就以 `.disabled`（notRetryable）结束 —— 2026-11-21 第一轮就是这么失败的。
        AgentEgressSeal.shared.setOpen(true)

        let box = ApprovalBox()
        context.approvalDecision = { request in
            await box.record("\(request.toolName)｜\(request.payload.prefix(120))")
            return true                                    // 代签：真机这里是人点
        }

        let dispatcher = LoggingDispatcher(
            base: AgentStandardDispatcher(
                registry: .standard,
                workspace: AgentWorkspaceTools(root: workspace),
                commandRunner: makeRunner(workspace: workspace)
            )
        )
        ToolLogMirror.shared.reset()
        RequestMirror.shared.reset()
        let loop = AgentLoop(
            client: ClientSpy(),
            dispatcher: dispatcher,
            registry: .standard,
            limits: AgentLoopLimits(maxSteps: maxSteps),
            subagentPolicy: subagents ? AgentSubagentPolicy(maxConcurrent: 3, defaultBudgetSeconds: 60) : nil
        )

        let started = Date()
        let result = await loop.run(context: context)
        let seconds = Date().timeIntervalSince(started)

        let finished: Bool
        let text: String
        switch result.outcome {
        case let .finished(output): finished = true; text = output
        case let .failed(reason): finished = false; text = reason
        case let .stopped(stop): finished = false; text = "stopped:\(String(describing: stop))"
        }
        let approvals = await box.snapshot()
        return LiveOutcome(finished: finished, steps: result.steps,
                           toolNames: result.executedTools.map(\.name),
                           toolLog: ToolLogMirror.shared.snapshot(),
                           text: text,
                           approvalRequests: approvals,
                           refusals: result.rejectedTools.map { "\($0.name):\($0.reason)" },
                           seconds: seconds)
    }

    private actor ApprovalBox {
        private var items: [String] = []
        func record(_ text: String) { items.append(text) }
        func snapshot() -> [String] { items }
    }

    private func report(_ name: String, _ outcome: LiveOutcome, workspace: URL) {
        // **诊断留痕**（2026-11-23）：`swift test` 会把测试里的 print 吞掉，失败时只剩
        // `XCTAssertTrue failed - 本轮没答完：stopped:stepLimit(18)`，看不到跳数与工具轨迹 ⇒
        // 同一段读数同时写进 `.build/live-reports/<名字>.txt`，判因不必再靠猜。
        let block = """

        ── 真机跑：\(name) ──────────────────────────────
        用时        \(String(format: "%.1f", outcome.seconds))s
        跳数        \(outcome.steps)
        是否答完    \(outcome.finished)
        调过的工具  \(outcome.toolNames.joined(separator: " → "))
        审批代签    \(outcome.approvalRequests.count) 张\(outcome.approvalRequests.isEmpty ? "" : "：" + outcome.approvalRequests.joined(separator: " | "))")
        被拒记录    \(outcome.refusals.isEmpty ? "无" : outcome.refusals.joined(separator: " | "))")
        外发封条    \(AgentEgressSeal.shared.isOpen ? "开" : "关")
        结论正文    \(outcome.text.prefix(1200))
        工具轨迹（前 25 条）
        \(outcome.toolLog.prefix(25).map { "  · " + $0 }.joined(separator: "\n"))
        最后一跳回灌段（尾部 1200 字）
        \(RequestMirror.shared.snapshot().last.map { String($0.suffix(1200)) } ?? "（无请求）")
        工作区      \(workspace.path)
        ────────────────────────────────────────────────
        """
        print(block)
        let dir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/live-reports", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let slug = name.replacingOccurrences(of: " ", with: "-")
            .replacingOccurrences(of: "/", with: "-")
        try? block.write(to: dir.appendingPathComponent("\(slug).txt"),
                         atomically: true, encoding: .utf8)
    }

    // MARK: - ① 完成一个真实开发任务（写文件 → 跑起来 → 自验）

    func testLiveAgentCompletesOneDevelopmentTask() async throws {
        guard ProcessInfo.processInfo.environment["DOYAH_AGENT_LIVE"] == "1" else {
            throw XCTSkip("未设 DOYAH_AGENT_LIVE=1（真机跑门控）")
        }
        let config = try liveConfig()
        let workspace = try makeWorkspace("dev")
        defer { try? FileManager.default.removeItem(at: workspace) }

        let task = """
        这是一个真实开发任务，请在工作区里做完再回话：
        ① 新建文件 `greeting.py`，里面定义 `def greeting(): return "hello-doyah"`，并在 `__main__` 里打印它；
        ② 用 `python3 greeting.py` 真的跑一遍；
        ③ 把命令输出贴出来，并说明你用什么证据确认它跑通了（命令、退出码）。
        不要只描述计划，要真的动手。
        """
        let outcome = await runLive(task: task, workspace: workspace, config: config, maxSteps: 25)
        report("① 开发任务闭环", outcome, workspace: workspace)

        let file = workspace.appendingPathComponent("greeting.py")
        let content = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        print("磁盘证据：greeting.py 存在=\(FileManager.default.fileExists(atPath: file.path)) · 字符数=\(content.count)")

        XCTAssertTrue(outcome.finished, "本轮没答完：\(outcome.text.prefix(300))")
        XCTAssertTrue(outcome.toolNames.contains("write_file"), "没真的写文件，工具序列=\(outcome.toolNames)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "工作区里没有 greeting.py")
        XCTAssertTrue(content.contains("hello-doyah"), "greeting.py 内容不对：\(content.prefix(200))")
        XCTAssertTrue(outcome.toolNames.contains("run_command"), "没真的跑命令，工具序列=\(outcome.toolNames)")
        // **严格口径**：必须有一条**真跑成功**的命令输出里带着 hello-doyah
        // （上一版只查结论正文 —— 结论里贴代码块也会含这四个字，等于没判）。
        let ranOK = outcome.toolLog.contains { $0.contains("command exit=0") && $0.contains("hello-doyah") }
        XCTAssertTrue(ranOK, "没有任何一条命令真跑出 hello-doyah（工具轨迹见上）")
        XCTAssertTrue(outcome.text.contains("hello-doyah"), "结论正文里没有运行输出：\(outcome.text.prefix(400))")
    }

    // MARK: - ② 并行委派（`FR-AGT-TOOL-SYS-002` 缺的就是这一条真机观测）

    func testLiveAgentDispatchesSubtasksAndLabelsSources() async throws {
        guard ProcessInfo.processInfo.environment["DOYAH_AGENT_LIVE"] == "1" else {
            throw XCTSkip("未设 DOYAH_AGENT_LIVE=1（真机跑门控）")
        }
        let config = try liveConfig()
        let workspace = try makeWorkspace("sub")
        defer { try? FileManager.default.removeItem(at: workspace) }

        for (name, text) in [("alpha.txt", "alpha=173"), ("beta.txt", "beta=284"), ("gamma.txt", "gamma=391")] {
            try text.write(to: workspace.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }

        let task = """
        工作区里有三个互不相关的文件：alpha.txt / beta.txt / gamma.txt。
        请**同时**读这三个文件（用 dispatch_subtasks 一次派三路并行，每路只读一个文件），
        然后汇总：每个文件里的数是多少、来自哪一路。汇总里必须标明每条结论的来源子任务。
        """
        let outcome = await runLive(task: task, workspace: workspace, config: config, maxSteps: 18, subagents: true)
        report("② 并行委派", outcome, workspace: workspace)

        let dispatched = outcome.toolNames.contains("dispatch_subtasks")
        print("派子代理=\(dispatched) · 结论里三个数都在=\(["173", "284", "391"].allSatisfy { outcome.text.contains($0) })")

        XCTAssertTrue(outcome.finished, "本轮没答完：\(outcome.text.prefix(300))")
        XCTAssertTrue(["173", "284", "391"].allSatisfy { outcome.text.contains($0) },
                      "三个数没都拿到：\(outcome.text.prefix(400))")
        XCTAssertTrue(dispatched, "没有触发 dispatch_subtasks —— 工具序列=\(outcome.toolNames)（若真是串行做完，本条按未闭合记，不当通过）")
    }
}

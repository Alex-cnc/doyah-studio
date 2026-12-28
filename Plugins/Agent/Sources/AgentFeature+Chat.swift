import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers
import DoyahCore
import DoyahPlatform
import DoyahQueryCore

// 对话循环的接线与审批决议（循环 / 授权账 / 数据库工具）

extension AgentFeature {

    /// 造一条对话循环：流式网关（`FR-AI-16`）+ 循环（`FR-AI-18`）+ 六个工具（`FR-AI-19/20`）+ 审计（`FR-AI-24`）。
    ///
    /// 造不出来（端点没配 / 地址不合法）⇒ 返回 `nil` —— 界面那边**如实拦**，不假装在跑。
    public func makeAgentChatLoop(prompt: String,
                           history: [LLMTurn] = [],
                           sessionID: String,
                           workspacePath: String,
                           checkpointScopeID: String? = nil,
                           observer: any AgentLoopObserver) async -> (loop: AgentLoop, context: AgentLoopContext)? {
        // `FR-AGT-KNOW-MEM-003` 的写入接线：他说「记住…」就落一条（过闸在 Core）。
        // 放在端点判定之前：端点没配时这句话也照样记住 —— 指令是给人的，不是给模型的。
        rememberAgentMemoryFromPrompt(prompt, workspacePath: workspacePath)

        guard case .ready(let model, let endpoint) = agentChatEndpointState,
              let url = URL(string: endpoint) else { return nil }
        // 会话级授权（§3.36）归属哪个会话：这一轮开跑时刷新一次 —— 换会话 ⇒ 旧账不认。
        agentApprovalCurrentSessionID = sessionID
        // 「活着的上下文」那一段（表结构摘要 / 活跃页签 / 记忆 / `@` 提及 / 工作区现场）——
        // 抽成 `agentPromptContext` 只为让本函数留在单函数 120 有效行的硬顶以内，口径一字未改。
        let promptContext = await agentPromptContext(prompt: prompt, workspacePath: workspacePath)
        let references = promptContext.references
        let promptWithNotes = promptContext.promptWithNotes
        let workspaceRoot = URL(fileURLWithPath: workspacePath)
        // 灵魂（`FR-AI-34`）：L0 读包内 `soul-L0.md`、L1 读 `<工作区>/.doyah/soul-role.md`；
        // 缺项由 `AgentSoul.compose` **如实写进提示词**（不静默当没有），缺 L0 属缺陷。
        let soul = AgentSoul.load(workspacePath: workspacePath)
        // **E1 收口（`FR-AGT-CORE-CTX-002`）**：指令链 / 记忆 / 技能各进各自那一段 ——
        // 指令链 = 工作区规则（`AgentProjectRules`）· 记忆 = 本轮检索出的那几条（`【记忆】` 段）·
        // 技能 = `<workspace>/.doyah/skills.json` 的登记（常驻只列名称 + 适用面，正文只给本轮披露的）。
        let skillBook = AgentSkillBook.load(workspacePath: workspacePath)
        let disclosed = AgentSkillLibrary.disclose(skillBook.skills, for: prompt)
        let systemPrompt = AgentSystemPrompt.build(model: model, endpoint: endpoint,
                                                   workspacePath: workspacePath,
                                                   references: references,
                                                   soul: soul,
                                                   instructions: promptContext.instructions,
                                                   memory: promptContext.memory,
                                                   skills: skillBook.skills,
                                                   disclosedSkills: Set(disclosed.map(\.name)))
        let request = LLMRequest(endpoint: url,
                                 model: model,
                                 apiKey: agentAPIKey,
                                 timeoutSeconds: agentConfiguration.timeoutSeconds,
                                 systemPrompt: systemPrompt,
                                 userPrompt: promptWithNotes,
                                 // `NFR-AI-04` 单次输出上限：配额里配了就下发给模型（同时作 `max_tokens`），
                                 // 没配就**不出现**这个字段（与旧请求体逐字节一致）。
                                 maxOutputTokens: agentConfiguration.quota.maxOutputTokensPerRequest)
        let tools = AgentWorkspaceTools(root: URL(fileURLWithPath: workspacePath),
                                               harmStopLog: .default)
        // 六个 MVP 工具**全接上**（`FR-AI-20` ①）：
        // · 工作区五个（读 / 列目录 / 搜 / 写 / 跑命令）⇒ `AgentWorkspaceTools` + 真起进程的 `AgentLocalCommandRunner`；
        // · 查库（`query_db`）⇒ `AgentDatabaseTool` + 挂在**当前连接**上的 `AgentConnectionQueryExecutor`
        //   （**A 口径**：只回结构 / 行数 / 语句类型，**行数据不出本机** —— 由 `AgentQueryExecution` 的类型保证）。
        // 写文件与跑命令仍**逐次审批**（`FR-AI-09` / `FR-AI-23`）：判定只在 `AgentGuardPolicy` + `prepare*` 那一处，
        // 不在这里重判。缺连接 / 起不来进程都**如实拒**，不假装能做。
        let databaseTool = AgentDatabaseTool(
            policy: agentGuardPolicy,
            databaseType: selectedConnection?.dbType ?? .postgresql,
            executor: AgentConnectionQueryExecutor { [weak self] sql in
                guard let self else { throw AppError.notConnected }
                return try await self.runAgentDatabaseQuery(sql)
            }
        )
        // `FR-AI-21`：先把用户自配的 MCP server 接上（发现的工具并进同一张注册表）。
        // 没配 / 连不上都不影响既有六个工具 —— 状态另记一份（`agentMCPReports`）如实报。
        let mcpReady = await agentMCPReady()
        // **运行策略的生效面**（`FR-AGT-OPS-OBS-002`「改完立即生效」）：
        // 循环每次开跑都重建，所以在这里读一遍配置就等于「面板改完，下一轮就是新的」，不必重启。
        // ① 工具白名单 ⇒ 名单外的工具从可见面移出（不是「还能调、只是不显示」）；
        //    写了不存在的工具名如实记下来（面板上那句「只放开这几个」才不会是空话）。
        // ② 命令超时 ⇒ 真起进程那一层的上限（超时被终止并如实写进结果）。
        loadAgentRuntimeConfigIfNeeded()
        let runtimePolicy = agentRuntimeConfig.snapshot
        let whitelisted = mcpReady.registry.applyingWhitelist(runtimePolicy.toolWhitelist)
        agentToolWhitelistUnknown = whitelisted.unknown
        let commandRunner = agentCommandRunner(
            for: workspacePath,
            limits: AgentCommandLimits(timeoutSeconds: TimeInterval(runtimePolicy.commandTimeoutSeconds)),
            // **循环这条路也要进同一条 Agent shell**（2026-10-31）：只接审批那条路的话，
            // 模型自己发起的 `run_command` 仍走独立进程 —— 那就等于「看得见」只对一半命令成立。
            )
        let dispatcher = AgentStandardDispatcher(registry: whitelisted.registry,
                                                workspace: tools,
                                                database: databaseTool,
                                                commandRunner: commandRunner,
                                                // `FR-AI-21`：远端工具走同一条分发（名字原样、结果原样回灌）。
                                                mcp: mcpReady.bridge,
                                                // **联网**（`FR-AGT-TOOL-INGEST-001/004`）：后端与 key 从设置里现读，
                                                // 面板改完下一轮就是新的（与其余运行策略同一口径）。
                                                // **联网检索同样要进统一外发日志**（`NFR-ALL-GATE-SEC-008`）：
                                                // 这条路的出口与模型调用同一条缝（`HTTPTransport`），装饰器包在这里
                                                // ⇒ 检索 / 抓网页的每一次出网都留痕，来源写「智能体 · 联网检索」。
                                                web: AgentWebTools(config: agentWebSearchConfig,
                                                                   transport: EgressRecordingTransport(
                                                                       origin: "智能体 · 联网检索",
                                                                       wrapped: URLSessionTransport()
                                                                   )),
                                                guardPolicy: agentGuardPolicy,
                                                // **同一条只读调用不许一轮里反复做**（真机：一个文件被读 18 次）。
                                                // 账本每轮新起一份（makeLoop 每轮调一次）⇒「同一轮」就是它的作用域。
                                                repeatGuard: AgentRepeatGuard())
        // 插件目录**先建出来**：用户要往里放东西，得先看得见这个位置（不存在就建，失败也不拦本轮）。
        // 扫描归口到 `rescanAgentExtensions()`：面板与循环读的是同一份台账（各读各的会造出
        // 「面板说装了、循环里没生效」这类最难查的假绿）。
        rescanAgentExtensions()
        let extensionLoad = AgentExtensionCatalogLoad(desk: agentExtensionDesk,
                                                     problems: agentExtensionProblems)
        // **流式这条路也要进统一外发日志**（`NFR-ALL-GATE-SEC-008`）：它是产品里出网次数最多的一条
        // （每一跳对话一次），此前只过封条、不进日志 —— 日志里那几条记录全是两个「生成器」的，
        // 等于「漏掉了最大的一类」。装饰器包在传输层，与整段那条同一口径。
        let loop = AgentLoop(client: OpenAICompatibleStreamingClient(
            transport: EgressRecordingStreamingTransport(
                origin: "智能体 · 对话循环",
                wrapped: URLSessionStreamingTransport()
            )
        ),
                             dispatcher: dispatcher,
                             registry: whitelisted.registry,
                             // `FR-AI-17` 会话持久化：每跳落一份 `.jsonl`（与其余本机数据同一处，不另开文件体系）。
                             sessionStore: AgentSessionStore(directory: AgentSessionStore.defaultDirectory),
                             // `NFR-ALL-GATE-AI-007` ③「不出现第二套实现」：审计口走**本类唯一那个取用点**
                             // （`agentAuditLog` = override ?? shared），不在这里另写一次 `.shared` 直取。
                             // 两处取用同一个对象在生产里看不出差别，但探针把审计指到临时目录时，
                             // 循环那几跳会**写进用户的真审计**（`agent-audit.jsonl`）—— 那正是这条判据要防的形状。
                             audit: agentAuditLog,
                             observer: observer,
                             // `FR-AGT-UX-CONV-007` 中途干预：给循环一个**干预信箱** ——
                             // 斜杠 `/steer` 往这里塞 `redirect`，循环在每跳边界取（当前步做完生效，
                             // 不清空已产生的中间结果）。此前只有 Core 有信箱、宿主没接 ⇒ `/steer` 无处可插。
                             interventionInbox: AgentInterventionInbox(),
                             // `NFR-AI-08` ⑤ 检查点：**这一条此前只有存储半、宿主没接** —— 现在接上。
                             // 落点键由 `AgentTurnPlanner` 按「哪一轮提问」给（见 `context.checkpointScopeID`），
                             // 所以同一个会话里换一个提问就不会接上一个问题的检查点。
                             checkpointStore: AgentCheckpointStore(directory: AgentCheckpointStore.defaultDirectory),
                             checkpointEvery: 2,
                             // `NFR-AI-08` ③ 压缩：超预算才动手，界面上那一行读数就是它报出来的。
                             // 阈值是**参数**（契约只钉「有损但可数可报」）—— 24k 字符 ≈ 6k token，远小于常见窗口，
                             // 留出工具返回与模型输出的余量。
                             compressionBudget: AgentContextCompressionBudget(),
                             // `FR-AI-31` ② 完成判据：模型说「完成」时按**当次工具证据 + 盘上现状**复核，
                             // 拿不出就如实说「未验证」。复核要读盘 ⇒ 给它工作区根（相对路径都相对它）。
                             completionVerifier: AgentCompletionVerifier(workspaceRoot: workspaceRoot),
                             // `FR-AGT-LINK-EXT-003` ⑤ 调用点：插件目录里声明的策略钩子
                             // 在**每次工具调用之前**求值，只能往严重一侧走（转待批 / 直接拒）。
                             // 目录里没有插件 ⇒ 没有钩子 ⇒ 与旧行为逐字一致；清单写坏的那几份
                             // 不参与判定，但会在面板上逐条点名（`agentExtensionProblems`）。
                             policyHooks: AgentExtensionPolicySource(desk: extensionLoad.desk),
                             // `FR-AGT-OPS-OBS-002` 的「审批策略可配置」：基线从运行策略面板那一格来
                             // （`allow` / `ask` / `deny`），**每轮开跑重新读一次快照** ⇒ 改完下一轮就生效。
                             // 钩子只能在这条基线之上收紧；基线是 `allow` 且没装插件时与旧行为逐字一致。
                             policyBaseline: agentRuntimeConfig.snapshot.approvalPolicy,
                             // `NFR-AI-04` 配额：**对话这条路上此前根本没接**（`AgentQuota` 只接在
                             // 自然语言生成 SQL 那条路上）⇒ 长跑时会把配额悄悄烧掉。现在每跳发送前判定，
                             // 账本由 `AppState.agentQuotaLedger` 跨轮累计（跑完回写，见 `finish`），
                             // 且**跨重启**（判据 ③）：开跑前先读盘拿回上一次的用量。
                             quota: agentConfiguration.quota,
                             quotaLedger: agentQuotaLedgerForNextCall(),
                             // `FR-AI-31` ③ 长跑监控：空转 / 反复重试 / 预算将尽各出一条可读告警；
                             // 「卡住」那一档由界面看门狗按秒判（循环卡在 await 里喊不出来），
                             // 两边共用 `AgentRunMonitor.stallAlert` 这一条判定。
                             monitor: AgentRunMonitor(),
                             // `FR-AGT-TOOL-SYS-002` 的**接线面**：给了策略，循环才认领
                             // `dispatch_subtasks`（并发上限只从这份快照的
                             // `maxConcurrentSubtasks` 来；每轮开跑重读 ⇒ 面板改完下一轮生效）。
                             subagentPolicy: AgentSubagentPolicy(snapshot: runtimePolicy))
        var context = AgentLoopContext(systemPrompt: systemPrompt, userPrompt: promptWithNotes,
                                       baseRequest: request, sessionID: sessionID, workspace: workspacePath,
                                       checkpointScopeID: checkpointScopeID)
        // `FR-AGT-PLAN-CLAR-001` ④~⑥（意图回显 · F2）：疑似字面不全 ⇒ 先揣摩、回显等用户确认再动手；
        // 宿主这侧只开开关 + 把当前界面语言交进去（判定与渲染都在 Core）。
        context.intentEcho = true
        context.replyLanguage = agentIMLanguage
        // 多轮：把这一段会话里已经说过的话带上（`FR-AI-17` 续聊）。空数组 = 单轮，行为不变。
        // **`FR-AGT-CORE-CTX-003`（G1）**：历史不是全量回放 —— 只挑跟本次意图相关的那几轮
        // （意图假设来自 `FR-AGT-PLAN-CLAR-001` 的揣摩：有待确认的那一份就用它，没有就用本句原话）。
        let pendingGuess = (context.intentEchoStore ?? AgentIntentEchoPendingStore())
            .load(sessionID: sessionID, workspace: workspacePath)?.guess
        context.priorTurns = AgentIntentContextSelector.selectHistoryTurns(history,
                                                                         intent: pendingGuess,
                                                                         prompt: prompt)
        // 审批决议：`run_command` / `write_file` 这类要人点头的工具，循环拿着单子来这里等
        // 「行 / 不行」。没有这条，人点了批准也回不到循环里 —— 卡片一遍遍被重新要，命令永不执行。
        context.approvalDecision = { [weak self] request in
            guard let self else { return false }
            // 会话 id 一起带上：会话级授权只认**同一个会话**（换会话 ⇒ 重新问，§3.36 ②）。
            return await self.awaitAgentApproval(request, sessionID: sessionID)
        }
        return (loop, context)
    }

    /// 「活着的上下文」那一段（`FR-AI-22` ①② / `FR-AI-29`）：表结构摘要 + 活跃页签 + 对话记忆 +
    /// `@` 提及 + 工作区现场。口径与搬家前逐字相同 —— 抽成私有函数只为让 `makeAgentChatLoop`
    /// 留在单函数 120 有效行的硬顶以内。
    private func agentPromptContext(
        prompt: String,
        workspacePath: String
    ) async -> AgentPromptContext {
        // `FR-AI-22` 上下文供给（第一批：**当前连接的表结构摘要 + 活跃页签**）：
        // · 摘要**与 NL→SQL 共用同一处**（`agentSchemaSummary`）—— 不另起一份；表数 / 列数预算（NFR-AI-01）也只有一处；
        // · 取不到摘要（没连库 / 元数据拿不到）⇒ **不带这一段**，而不是编一个空壳出来；
        // · 文件 / 选中 / 终端尾部三类挂在编辑器侧那条路上（下一片），此处不假装带上。
        var references: [AgentContextReference] = []
        // **带超时**：这一段是「锦上添花」的上下文，取不到就该照常跑。
        // 2026-10-31 05:53 实测：库连不上时 `ensureService` 会一直等，整轮对话**静默挂死**
        // （IM 那条链上只留下「跑一轮开始」，既没模型请求也没有回话）。
        if let summary = await agentSchemaSummaryWithTimeout() {
            references.append(.schemaSummary(
                database: selectedConnection?.database ?? "",
                tables: summary.tables.map {
                    AgentContextReference.Table(schema: $0.schema ?? "", name: $0.name,
                                                columns: $0.columns.map(\.name))
                }))
        }
        if let tab = selectedTab {
            references.append(.activeTab(title: tab.title, kind: "query"))
        }
        // `FR-AI-29` 对话记忆（跨会话长期记忆）的**接线段**：记忆进上下文只有这一个口 ——
        // `AgentMemoryContext.references` 自己按 `FR-AI-15` 的口径挑「还该记的」（该忘的不挂），
        // 本处**不重挑、不拼提示词、不新增第七个 case**（产出的是既有 `AgentContextReference`）。
        // 读不回来（这一工作区还没有记忆 / 整份文件读不了）⇒ **这一段不带**，而不是编一个空壳出来
        //（与本函数上面那条「取不到摘要就不带」同一条口径）。
        // 隔离的第二层（连接）在这里落到读法上：选了连接就只看那个连接的记忆。
        let memoryRead = AgentMemoryStore(directory: AgentMemoryStore.defaultDirectory)
            .entries(workspace: workspacePath, connection: selectedConnection?.name)
        var memory: [String] = []
        if !memoryRead.entries.isEmpty {
            // `FR-AGT-KNOW-MEM-007`：**按本次任务挑**，不再「最近八条一律带上」。
            // 零命中 = 一条都不挂（宁可少给）；命中理由由检索层给，界面不复算。
            // **E1 收口**：记忆走 `【记忆】` 段（`AgentContextAssembly.memory`），不再混进引用块。
            memory = AgentMemoryRetrieval.lines(from: memoryRead.entries, query: prompt, now: Date())
        }
        // `FR-AI-22` ①：**用户点名的东西真的读进来** —— `@a.swift` / `@Sources/` 以前没人解析。
        // 越界（`../`、绝对路径、`~`）与不存在由解析器拒掉并给一句说法，不静默丢。
        let workspaceRoot = URL(fileURLWithPath: workspacePath)
        let mentionResult = AgentMentionParser.parse(prompt, workspaceRoot: workspaceRoot)
        let resolvedMentions = AgentMentionResolver.references(
            for: mentionResult,
            root: workspaceRoot,
            reader: AgentMentionResolver.fileReader(root: workspaceRoot,
                                                    maxCharacters: AgentContextLimits().maxFileCharacters),
            lister: AgentMentionResolver.directoryLister(root: workspaceRoot,
                                                         maxEntries: AgentWorkspaceContext.maxDirectoryEntries))
        references.append(contentsOf: resolvedMentions.references)
        // 没带上的提及（二进制 / 读不到 / 越界 / 不存在）**说清**：附在用户原话之后、带标记；
        // 用户写的字一个不改（解析器与本段都不重写 prompt 本体）。
        let promptWithNotes = resolvedMentions.notes.isEmpty
            ? prompt
            : prompt + "\n\n[未带上的提及]\n" + resolvedMentions.notes.joined(separator: "\n")

        // `FR-AI-22` ②：**不写 `@` 也让它看见我正在改什么** —— 当前文件 / 选中范围 / 终端尾部。
        // 取数在界面（三样分属三个视图级模型，`AppState` 不持有它们）；裁留在
        // `AgentWorkspaceFacts` → `AgentWorkspaceContext`（空的不带、选中在前、终端留尾）。
        // 没接供给口（单测 / 工作区没打开）⇒ 如实不带，不编一段空壳。
        let instructions = AgentProjectRules.load(workspacePath: workspacePath).sources
        if let facts = agentWorkspaceFactsProvider?() {
            var remaining = facts
            // 指令链只走 `instructions` 段（`AgentContextAssembly` 的 64KB 预算那一处），
            // 不再同时进引用块 —— 同一份规矩出现两遍就是两份预算、两种截断口径。
            remaining.projectRules = nil
            references.append(contentsOf: AgentWorkspaceContext.references(from: remaining))
        }

        return AgentPromptContext(references: references, promptWithNotes: promptWithNotes,
                                  instructions: instructions, memory: memory)
    }

    /// `agentPromptContext` 的返回值（`FR-AGT-CORE-CTX-002` E1 之后多带指令链与记忆两样：
    /// 它们各有自己的段，不能挤在引用块里）。
    private struct AgentPromptContext {
        var references: [AgentContextReference]
        var promptWithNotes: String
        var instructions: [AgentProjectRuleSource]
        var memory: [String]
    }

    /// 循环来这里等一个决定。**超时就按「不行」**（`AgentApprovalDecision.timeout`）——
    /// 挂死人比误拒更糟：挂住的那一轮会把步数和令牌都耗在原地。
    ///
    /// 三档授权（§3.36）在这里落地：**先看账，再问人**。账上有（同一会话的会话级 / 全局级，
    /// 且不是不可逆动作）就直接放行；没有就照旧问，问完按人选的那一档记账。
    public func awaitAgentApproval(_ request: AgentApprovalRequest, sessionID: String) async -> Bool {
        let scope = request.approvalScope
        // ① 已记过的授权 ⇒ 不再问人（危险面在 `isGranted` 里就被挡下：不可逆的一律照样问）。
        if agentApprovalGrantStore.isGranted(scope, hazard: request.hazard, sessionID: sessionID) {
            startupLog("已授权：\(request.toolName) 作用域=\(scope.value) ⇒ 直接放行")
            return true
        }
        // ② 批准先到（卡片先推给界面、人先点了）⇒ 立刻兑现，不进等待队列。
        if let tier = agentPendingGrants.removeValue(forKey: request.fingerprint) {
            startupLog("审批已先行：\(request.toolName) 作用域=\(scope.value) 档=\(tier.rawValue) ⇒ 批准")
            rememberAgentApprovalGrant(request, tier: tier, sessionID: sessionID)
            return true
        }
        startupLog("等审批：\(request.toolName) 作用域=\(scope.value)")
        let decided = await withTaskGroup(of: Bool?.self) { group -> Bool? in
            group.addTask { [weak self] in
                await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
                    Task { @MainActor in
                        self?.agentApprovalWaiters[request.fingerprint, default: []].append(cont)
                    }
                }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(Self.agentApprovalTimeout * 1_000_000_000))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        guard let decided else {
            agentDecisionTiers.removeValue(forKey: request.fingerprint)
            startupLog("审批超时：\(request.toolName) 作用域=\(scope.value) ⇒ 按拒绝处理")
            resolveAgentApproval(fingerprint: request.fingerprint, granted: false)
            return false
        }
        // 档位由界面随决议一起给（`resolveAgentApproval`）；缺省 = 仅这一次（不记账）。
        let tier = agentDecisionTiers.removeValue(forKey: request.fingerprint) ?? .once
        startupLog("审批决议：\(request.toolName) 作用域=\(scope.value) ⇒ \(decided ? "批准" : "拒绝") · 档=\(tier.rawValue)")
        if decided { rememberAgentApprovalGrant(request, tier: tier, sessionID: sessionID) }
        return decided
    }

    /// 按人选的那一档记账。`once` / 危险面 ⇒ **什么都不记**（`remember` 返回 `nil`，不是失败）。
    @discardableResult
    public func rememberAgentApprovalGrant(_ request: AgentApprovalRequest, tier: AgentApprovalTier,
                                    sessionID: String) -> AgentApprovalGrant? {
        do {
            let grant = try agentApprovalGrantStore.remember(request.approvalScope, tier: tier,
                                                             hazard: request.hazard, sessionID: sessionID)
            if grant != nil { refreshAgentApprovalGrants() }
            return grant
        } catch {
            // 落盘失败**不许假装记下了**：那会让用户以为「以后不问了」，实际每次都问。
            agentAuditError = L(.agentApprovalGrantSaveFailed, failureText(error))
            refreshAgentApprovalGrants()
            return nil
        }
    }

    /// 把账投影给界面（设置里那一份可撤销清单）。
    public func refreshAgentApprovalGrants() {
        agentApprovalGrants = agentApprovalGrantStore.grants
    }

    /// 设置面板打开时读一次（盘上那份全局授权跨重启，进程里这份一开始是空投影）。
    public func loadAgentApprovalGrants() { refreshAgentApprovalGrants() }

    /// 逐条撤销（§3.36 ④）：撤掉之后**立即**恢复询问。
    public func revokeAgentApprovalGrant(id: String) {
        do {
            try agentApprovalGrantStore.revoke(id: id)
            agentAuditMessage = L(.agentApprovalGrantRevoked)
        } catch {
            agentAuditError = L(.agentApprovalGrantSaveFailed, failureText(error))
        }
        refreshAgentApprovalGrants()
    }

    /// 全部撤销。
    public func revokeAllAgentApprovalGrants() {
        do {
            try agentApprovalGrantStore.revokeAll()
            agentAuditMessage = L(.agentApprovalGrantRevoked)
        } catch {
            agentAuditError = L(.agentApprovalGrantSaveFailed, failureText(error))
        }
        refreshAgentApprovalGrants()
    }

    /// 会话结束（换会话 / 关掉这一轮对话）：会话级授权整批失效，全局级不动。
    public func endAgentApprovalSession(_ sessionID: String) {
        agentApprovalGrantStore.endSession(sessionID: sessionID)
        refreshAgentApprovalGrants()
    }

    /// 界面点了「批准 / 拒绝」⇒ 唤醒正在等的循环。没有等待者（例如重放旧卡片）就什么都不做。
    ///
    /// `tier` 是**批准那一刻**人选的档（§3.36）：只影响「以后还问不问」，不改变「这一次批不批」——
    /// 拒绝时它一律不看。
    public func resolveAgentApproval(fingerprint: String?, granted: Bool, tier: AgentApprovalTier = .once) {
        guard let fingerprint, !fingerprint.isEmpty else { return }
        if granted { agentDecisionTiers[fingerprint] = tier }
        if agentApprovalWaiters[fingerprint] == nil {
            startupLog("决议无等待者：\(fingerprint.prefix(8))（走旧兑现路径）")
        }
        for cont in agentApprovalWaiters.removeValue(forKey: fingerprint) ?? [] {
            cont.resume(returning: granted)
        }
    }
}

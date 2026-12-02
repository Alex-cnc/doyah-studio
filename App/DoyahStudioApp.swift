import AppKit
import SwiftUI
import DoyahCore
import DoyahPlatform

@main
struct DoyahStudioApp: App {
    /// **关窗不终止的系统回调**（`NFR-ALL-GATE-REL-006`）：只有 `NSApplicationDelegate` 这一个
    /// 方法能回答它，SwiftUI 的场景回调不覆盖。挂在这里，口径由 `StudioResidencyController` 算。
    @NSApplicationDelegateAdaptor(StudioAppDelegate.self) private var appDelegate
    @StateObject private var appState = AppState()
    @StateObject private var localization = LocalizationManager.shared
    /// 终端会话放在 App 层而不是面板里：最大化 / 恢复、以及切换语言导致的整树重建
    /// 都不该把正在跑的 shell（比如一个 dsh 会话）杀掉。
    @StateObject private var terminal = TerminalModel()
    /// 强调色（FR-EDIT-33）：可配置，通过根视图 `.tint` 下发到所有系统控件。
    @StateObject private var accent = AccentManager.shared
    /// 主题（配色方案，FR-EDIT-33 扩写 / 队列 L-80）：一组令牌值 + 配套强调色；切主题要整树重建。
    @StateObject private var designTheme = DesignThemeManager.shared
    /// 工作区（FR-EDIT-32）：终端启动目录等既有占位都以它为准。
    @StateObject private var workspace = WorkspaceStore.shared
    /// 工作区页签（FR-EDIT-35 / 36）：与数据库页签**并列**的另一套页签。
    @StateObject private var workspaceTabs = WorkspaceTabsModel()
    /// 对话页签的状态所有者（`FR-AI-25`）。
    @StateObject private var agentChat = AgentChatModel()

    init() {
        // **冷启动计时的起点**（`NFR-ALL-GATE-PERF-001`）：必须是 `init` 的第一句 ——
        // 往后挪一句，那一句的耗时就算作免费。起点取**内核**记录的进程创建时刻
        // （`ProcessStartTime`），所以 dyld / 静态初始化也在这条线里。
        // 没开 `DOYAH_LAUNCH_RECEIPT` 时它什么都不做。
        LaunchReceiptProbe.begin()
        // PDF 文本抽取器注册一次（`FR-AGT-TOOL-INGEST-002` 的 macOS 落点；Core 不引平台库）。
        PDFTextExtractor.install()
        // **单实例保护**：同一个 bundle 通常只允许一个进程在跑。
        //
        // 但有一个例外必须放行：**重启时被旧实例主动拉起来的那一个**。
        // 否则就会变成"新实例把旧的激活、自己退出，旧的随后也退出" —— 用户点重启后
        // 什么都不会发生（这正是 R-36 第二版踩的坑）。
        // 接替启动优先判断：它会等旧实例真的退出，并把交接单消费掉。
        let isTakeover = AppRelauncher.claimHandoffIfPresent()
        // **一次性 dump 探针不进单实例保护**（队列 `L-145`）：它不建窗口、跑完就 `exit(0)`，
        // 而单实例保护会让它在「用户正开着应用」时静默退出 —— 那样门禁就成了一条时灵时不灵的判据。
        // 搜索栏命中地图探针（`DOYAH_SEARCHBOX_PROBE`）要**建窗口**才量得到，同理放行。
        let isMenuDumpProbe = ProcessInfo.processInfo.environment["DOYAH_MENU_DUMP"] != nil
        let isSearchBoxProbe =
            ProcessInfo.processInfo.environment[TitleBarSearchBoxProbe.environmentKey] != nil
        // 冷启动收据探针（`DOYAH_LAUNCH_RECEIPT`）**也要建窗口、也要被量到首帧**，
        // 用户正开着应用时它会被单实例保护静默赶走 ⇒ 同样放行（探针跑完由测量脚本杀掉）。
        let isLaunchReceiptProbe = LaunchReceiptProbe.isEnabled
        if !isTakeover, !isMenuDumpProbe, !isSearchBoxProbe, !isLaunchReceiptProbe,
           let existing = Self.otherRunningInstance() {
            // **必须看 activate() 的返回值**：对方可能正在退出（我刚踩过 ——
            // "杀掉旧实例后立刻启动"会让新实例静默 exit(0)，表现就是"界面干脆不出来"：
            // 没有窗口、没有崩溃报告、进程也没了）。只有真的把它激活了，我才退出自己；
            // 激活失败就**继续运行**，宁可短暂多一个实例，也不能让用户看不到界面。
            if existing.activate() {
                StartupLog.write("检测到已在运行的实例 pid=\(existing.processIdentifier)，已激活它并退出自己")
                exit(0)
            }
            StartupLog.write(
                "检测到实例 pid=\(existing.processIdentifier) 但激活失败（可能正在退出）→ 继续启动自己"
            )
        }
        // **rc 变体的首次启动继承**（2026-11-06 主人要的版本累进节奏：`beta1.0` 常装并一直开着，
        // 开发中的包出在 `dist/` 叫 `beta1.1-rc1/rc2/…`）。两份进程各有各的数据目录，
        // 但「怎么连库、模型怎么配」只该配一遍 ⇒ rc 首次启动时从日常版目录拷那两个配置文件。
        //
        // **位置很讲究**：必须在**任何 `StartupLog.write` 之前 —— 继承的判据就是「rc 数据目录为空」，
        // 而 `startup.log` 正写在那个目录里（见 `VariantConfigInheritance` 的注释）。
        // 不拷贝会话 / IM 收件箱 / 审计日志：那是日常版此刻的运行状态，rc 继承过来会相互踩。
        if let inherited = VariantConfigInheritance.launchLogLine(for: VariantConfigInheritance.runOnLaunch()) {
            StartupLog.write(inherited, important: true)
        }
        StartupLog.write("正常启动 pid=\(ProcessInfo.processInfo.processIdentifier)")
        // **图标按钮的"名字"必须即时出现**（2026-09-27 人工点验发现）。
        //
        // 工具条按口径只放图标、不写字（`FR-EXEC-13` / `FR-EDIT-08`），于是按钮叫什么**全靠 tooltip**。
        // 但 AppKit 的 tooltip 默认要等 **2 秒**（`NSInitialToolTipDelay` 的出厂值 2000，单位毫秒）——
        // 实测反馈原话：「工具栏上的按钮没有名称，鼠标放上去又没有tips，这太难用了」：
        // 等不到就等于没有，而图标不认识时用户只能猜。
        //
        // 所以在这里把它压到 150ms：**全 app 所有 `.help(...)` 一起变即时**，不必给每个按钮自绘提示。
        // 为什么用系统 tooltip 而不是自己画：它渲染在**独立窗口**里，不会像视图树内的 overlay 那样
        // 被后画的兄弟视图盖住（那正是 R-62）；自绘那条路只留给 tooltip 表达不了的东西（例如带条数的状态徽标）。
        UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 150])
        StartupLog.write(
            "tooltip 延迟 \(Int(UserDefaults.standard.double(forKey: "NSInitialToolTipDelay")))ms（出厂 2000ms）"
        )
        MainMenuLocalizer.start()
    }

    /// 找出**已经在本机运行的另一个自己**（不含当前进程）。
    ///
    /// 排除已终止的：`runningApplications` 里可能还留着**正在退出**的实例，
    /// 把它当"已有实例"会让新实例把自己退出掉 —— 用户看到的就是"界面不出来"。
    private static func otherRunningInstance() -> NSRunningApplication? {
        guard let bundleID = Bundle.main.bundleIdentifier else { return nil }
        let currentPID = ProcessInfo.processInfo.processIdentifier
        return NSRunningApplication
            .runningApplications(withBundleIdentifier: bundleID)
            .first { $0.processIdentifier != currentPID && !$0.isTerminated }
    }



    var body: some Scene {
        WindowGroup {
            MainWindow()
                // **冷启动的终点标记**（`NFR-ALL-GATE-PERF-001`）：零尺寸、什么都不画，
                // 只在根视图真的建好并首帧画了之后打一次点、写一份收据。
                // 没开 `DOYAH_LAUNCH_RECEIPT` 时它是个恒空的视图。
                .background(LaunchReceiptMarker())
                // **把宿主窗口交给常驻层**（`NFR-ALL-GATE-REL-006`）：拦关窗、状态项叫回来都要它。
                .background(ResidencyWindowCapture())
                // **壁纸皮肤**（第 5 套主题「深空苍穹」）：照片铺在整个窗口的**最底层**，
                // 上面每一层表面按值表定值半透明（`Theme.surface` 一处收口）⇒ 照片从面板底下透出来。
                // 没声明壁纸的主题 / 开关关掉时这一层什么都不画（判定在 Core 那一个函数里）。
                .background(WallpaperBackground())
                .environmentObject(appState)
                // 查询编辑器缓冲（队列 `L-148`）：**必须单独注入** —— 它刻意不是 `AppState`
                // 的 `@Published` 属性，就是为了让"每键写文本"只重算观测它的那一小块，
                // 而不是观测 `appState` 的整个窗口（5,000 行实测 31.74 ms/键）。
                .environmentObject(appState.editorBuffer)
                // 工作区浏览器页签（队列 `L-149` 剩余①）：与 `editorBuffer` 同一条口径 ——
                // **必须单独注入**。它刻意不是 `AppState` 的 `@Published` 属性，就是为了让
                // 引擎每回报一次标题 / 加载中只重算观测它自己的那一小块（工作区页签条 + 内容区），
                // 而不是观测 `appState` 的整个窗口。
                .environmentObject(appState.workspaceBrowser)
                .environmentObject(localization)
                .environmentObject(terminal)
                .environmentObject(accent)
                .environmentObject(designTheme)
                .environmentObject(workspace)
                .environmentObject(workspaceTabs)
                .environmentObject(agentChat)
                // **回到前台 ≠ 看见了结果**（`FR-AGT-UX-CONV-008` 的收尾那一半）：
                // 角标识的是「有一条结果待看」，只有人真的把对话页摆到眼前才算收讫。
                // 切回来拿个文件、系统弹框把 App 顶到前台、通知授权框把窗口拎起来 ——
                // 这些都会发 `didBecomeActive`，旧写法在这些时刻把角标刚置上就抹掉
                // （2026-11-04 主人第二次报「⌘H 后跑完没角标」的第二种可能）。
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    Task { @MainActor in
                        AgentNotificationPoster.appDidBecomeActive(
                            chatPaneOnScreen: workspaceTabs.selectedTab?.kind == .agentChat)
                    }
                }
                // 人自己在页签条上点回对话页（App 本来就在前台，不发激活通知）⇒ 同样算看见。
                .onReceive(workspaceTabs.$selectedID.removeDuplicates()) { _ in
                    Task { @MainActor in
                        guard NSApplication.shared.isActive else { return }
                        AgentNotificationPoster.appDidBecomeActive(
                            chatPaneOnScreen: workspaceTabs.selectedTab?.kind == .agentChat)
                    }
                }
                .onAppear {
                    // 对话页签的接线（`FR-AI-25`）：端点状态取自智能体设置；循环与「兑现批准」都由 `AppState` 出。
                    agentChat.endpointProvider = { appState.agentChatEndpointState }
                    // 信息面三格的真值源（`FR-AI-25`）：当前档的模型名 + 窗口 / 价目。
                    // 只读当前档 —— 换档后三格跟着换。
                    agentChat.meterInputProvider = { appState.agentMeterInput }
                    // 授权粒度（`FR-AI-34`）：默认任务范围内代签（少问）；设置里可改回逐次批。
                    agentChat.scopeProvider = { appState.agentConfiguration.scopeMode }
                    // 斜杠命令的两口（`FR-AGT-UX-CONV-014` / `-015`）：审计落到同一条追加通道，
                    // 配置落地只为**已批准**的变更开放（`/theme` 真落，`/model` 如实说还没入口）。
                    agentChat.auditSink = { record in await appState.recordAgentSlashAudit(record) }
                    agentChat.applyConfigChange = { kind, argument in
                        appState.applyAgentSlashConfigChange(kind: kind, argument: argument)
                    }
                    // 会话列表与切换（§9.1.16 缺口 ②）：存储与循环那条路**同一处**
                    // （`AgentSessionStore.defaultDirectory`）—— 列表读到的一定是循环写进去的那一批。
                    agentChat.sessionStore = AgentSessionStore(directory: AgentSessionStore.defaultDirectory)
                    agentChat.resumeStore = AgentTurnResumeStore(directory: AgentSessionStore.defaultDirectory)
                    agentChat.makeLoop = { prompt, plan, observer in
                        guard let rootPath = workspace.rootPath else { return nil }
                        // `await`：建循环时会现取一次本次上下文（`FR-AI-22` 的表结构摘要），那是 IO。
                        // `checkpointScopeID`（`NFR-AI-08` ⑤）来自 `AgentTurnPlanner` 的落账 ——
                        // 检查点按「哪一轮提问」分账，于是新的提问不会接上一个问题的检查点。
                        return await appState.makeAgentChatLoop(prompt: prompt,
                                                               history: agentChat.historyTurns(),
                                                               sessionID: agentChat.sessionID,
                                                               workspacePath: rootPath,
                                                               checkpointScopeID: plan.checkpointScopeID,
                                                               observer: observer)
                    }
                    agentChat.denyApproval = { card in
                        appState.resolveAgentApproval(fingerprint: card.approvalFingerprint, granted: false)
                    }
                    agentChat.applyApproval = { card, tier in
                        guard let rootPath = workspace.rootPath else { return .failure("failed") }
                        return await appState.applyAgentChatApproval(card: card, workspacePath: rootPath, tier: tier)
                    }
                    // `NFR-AI-04` 配额回写：对话跑完把账本交回宿主（跨轮累计，上限才真的会触发）。
                    agentChat.recordQuotaLedger = { ledger in
                        appState.recordAgentChatQuota(ledger)
                    }
                    // **运行策略的两条生效面**（`FR-AGT-OPS-OBS-002`）：
                    // ① 系统通知开关 —— 每轮现读，面板上关掉立刻生效（页内提示条不受影响）；
                    // ② 日配额 —— 开跑前判定、跑完记账（按本地日累计，跨日自动归零）。
                    agentChat.systemNotificationsEnabledProvider = {
                        appState.agentRuntimeConfig.snapshot.notificationsEnabled
                    }
                    // ③ 显示开关（`FR-AGT-UX-CONV-012`）：运行中提交按「打断 / 排队」分流 ——
                    //    每轮现读，面板上改完立刻生效。
                    agentChat.displayPreferencesProvider = { appState.agentDisplayPreferences }
                    appState.loadAgentDisplayPreferencesIfNeeded()
                    agentChat.dailyQuotaCheck = { appState.agentDailyQuotaVerdict() }
                    agentChat.dailyUsageRecorder = { tokens in
                        appState.recordAgentDailyTokens(tokens)
                    }
                    // `FR-AI-25` ⑤ 一步撤销：撤销只认宿主手里那本账（Core `AgentEditJournal`），
                    // 界面不另存原文 —— 否则「撤销回哪一版」会出现两个答案。
                    agentChat.undoApplied = { card in
                        guard let rootPath = workspace.rootPath else { return .failure("failed") }
                        return await appState.undoAgentChatApproval(card: card, workspacePath: rootPath)
                    }
                    // 主动通知（`FR-AGT-UX-CONV-008`）：**判定在 Core**（`AgentNotifyPolicy`），
                    // 这里只接两个出口 —— 系统那一格走 `UserNotifications`，页内提示条由视图读状态出。
                    // 「他是不是正看着这一页」取**应用是否在前台**：本端对话只有这一个页签，
                    // 切到别的应用 = 他走开了（切到本应用别的页签时仍会弹，宁可多一条也不漏一条）。
                    agentChat.notifySink = { note in
                        AgentNotificationPoster.post(title: note.title, body: note.body)
                    }
                    // **Dock 角标走「收尾」这条回调，不走 `notifySink`**（2026-11-03 人类主人实测：
                    // 前台跑完 `⌘H` 隐藏，Dock 没角标）—— 那一条只在「人不在看」时才被调用。
                    // 角标这里**不判前台后台**，回到前台由 `didBecomeActive` 那条清掉。
                    agentChat.taskFinishedSink = { AgentNotificationPoster.markTaskFinished() }
                    agentChat.paneIsVisible = { NSApplication.shared.isActive }
                    // `FR-AI-22` ② 工作区现场读数（当前文件 / 选中范围 / 终端尾部）：
                    // 取数在界面（三样分属三个模型，`AppState` 不持有），换算是纯函数
                    // （`AgentWorkspaceSnapshot`），带不带 / 谁在前 / 留尾由 Core 裁。
                    // 选中只认**显示中的编辑器**（`liveSelection`，主线程）；没有文件页签 ⇒ 不带文件段。
                    appState.agentWorkspaceFactsProvider = { [weak workspaceTabs, weak terminal, weak workspace] in
                        let tab = workspaceTabs?.selectedTab
                        let isFile = tab?.kind == .file
                        let selection = (isFile ? tab?.id : nil).flatMap {
                            EditorCommandCenter.shared.liveSelection(for: $0)
                        }
                        return AgentWorkspaceSnapshot.facts(
                            filePath: isFile ? tab?.path : nil,
                            text: isFile ? tab?.content : nil,
                            selection: selection,
                            terminalText: terminal?.existingActivePane?.screen.text(),
                            workspacePath: workspace?.rootPath,
                            // 仓库三样（`FR-AGT-KNOW-CTX-001`）：分支 + 未提交改动 + ahead/behind。
                            // 取数只跑一次只读 `git status`；不是仓库 / 没装 git ⇒ nil，不编。
                            git: GitStatusProbe.facts(root: workspace?.rootPath),
                            // 项目规则文件（`FR-AGT-KNOW-CTX-003`）：开跑前读，读到哪几份带哪几份。
                            // 只读、不新建；找不到就空着（`searchedPaths` 会说明找了哪几处）。
                            projectRules: AgentProjectRules.load(workspacePath: workspace?.rootPath).sources
                        )
                    }
                }
                .task {
                    // 工作区 → 终端启动目录：把工作区路径交给终端（它只在启动那一刻读）。
                    workspace.onWorkspaceChanged = { [terminal, workspaceTabs] path in
                        terminal.workspacePath = path
                        // Home 的"最近工作区"跟着记一条（FR-EDIT-35）。
                        workspaceTabs.record(workspace: path)
                        // 归档目录跟随工作区（未单独指定时）—— 变了就重新判定一次状态
                        Task { await appState.refreshSQLArchiveStatus() }
                        // **文件监听跟着工作区走**：换根不重挂，监听就还挂在旧目录上
                        if let path, !path.isEmpty {
                            appState.startWorkspaceWatching(root: path)
                        } else {
                            appState.stopWorkspaceWatching()
                        }
                    }
                    appState.workspacePathProvider = { [workspace] in workspace.rootPath }
                    // **磁盘改动 → 树 + 文件页签**（`FR-STD-WS-FS-009`）：接一次，两个消费者都在这一句里
                    // （树归 `WorkspaceStore`，文件页签归 `WorkspaceTabsModel` —— `AppState` 一个都不持有，
                    // 所以必须由宿主把它们交给同一个接线点，见 `WorkspaceDiskChangeWiring` 的注释）。
                    WorkspaceDiskChangeWiring.attach(
                        appState: appState, store: workspace, tabs: workspaceTabs
                    )
                    // **工作区文件监听**（人类主人 2026-10-16 点名「工作区是实时加载或感知文件的修改重载的」）：
                    // 助手 / 外部编辑器 / git 改的是磁盘，编辑器手里是内存正文 —— 没有它屏幕上是旧内容。
                    // 通知授权：**启动就申请**一次（不依赖「有没有发通知」这条路径）
                    AgentNotificationPoster.requestAuthorizationIfNeeded()
                    if let root = workspace.rootPath, !root.isEmpty {
                        appState.startWorkspaceWatching(root: root)
                    }
                    // `FR-AI-27` 定时 agent 的接线：到点起的那一次会话**走手动那条路**（同一个 `AgentChatModel`）
                    // ⇒ 循环里的写 / 执行类动作仍逐次审批（`FR-AI-09` / `FR-AI-23`），定时不构成授权。
                    // 起不来（没打开工作区 / 工作区不是这一条的 / 端点没配 / 上一条还在跑）⇒ 如实回 false，
                    // 由 AppState 记一条带原因的失败（失败不静默）。
                    appState.agentScheduleRunner = { entry, _ in
                        workspaceTabs.openAgentChat()
                        guard let root = workspace.rootPath else { return false }
                        let target = entry.target.workspace.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !target.isEmpty,
                           target != root,
                           URL(fileURLWithPath: root).lastPathComponent != target {
                            return false
                        }
                        agentChat.input = entry.target.prompt
                        await agentChat.send()
                        return agentChat.isRunning
                    }
                    await appState.loadAgentSchedules()
                    appState.startAgentScheduleTicker()
                    // **IM 通道的入站任务**（`FR-AGT-LINK-CHAN-003` 后半）：聊天里派来的一句话走**手动那条路**
                    // —— 同一个 `AgentChatModel`、同一套审批（IM 不构成授权）。
                    // 三档如实回：没开工作区 ⇒ 起不来；停在审批上 ⇒ 说清等桌面批准；跑完了 ⇒ 取**这一轮新出的**
                    // 那条助手消息（不取历史里最后一条，否则会把上一轮的结论当成这一次的）。
                    // 逾期补发（那一轮先回过「还在跑」的）：收尾时把结论送回同一条聊天。
                    agentChat.imLateDelivery = { text in
                        appState.deliverAgentIMLateText(text)
                    }
                    // **不在电脑前也能拍板**（2026-11-11 主人：「我只能在 QQ 指挥」）：
                    // 手机回「批准 <码>」就直接落到那一张单上 —— 只这一条命令、一次性、15 分钟有效。
                    appState.agentIMApprovalResolver = { decision in
                        agentChat.resolveIMApproval(decision)
                    }
                    // **回话语言跟用户走**（2026-11-14）：按钮点击没有正文，用学到的语言；
                    // 学不到才退到界面语言（旧行为：一律界面语言 ⇒ 中文使用者收到英文回话）。
                    agentChat.imLanguageProvider = { appState.agentIMReplyLanguage() }
                    // **登录项接线**（`NFR-ALL-GATE-REL-006`）：决策层与 SMAppService 实现早就在，
                    // 但没人调 ⇒ 系统重启后应用不会自己起来，手机发消息没人接。
                    appState.loginItemRegistrar = SMAppServiceLoginItem()
                    appState.applyLaunchAtLogin()
                    // **常驻接线**（`NFR-ALL-GATE-REL-006` 后半）：关窗不终止 + 菜单栏状态项。
                    // 口径在 `Core/BackgroundResidency`（13 例），这里只把「开关意愿 + 通道配没配」喂进去；
                    // 之前这条完全没接 —— 点窗口红叉进程就走，IM 通道一起断。
                    StudioResidencyController.shared.install {
                        ResidencyInputs(
                            launchAtLogin: appState.launchAtLogin,
                            // **点验开关**（`DOYAH_RESIDENCY_PROBE`）：给「本机确实没配 IM」时手动验常驻界面用。
                            // 「通道已配」取**凭据层事实**（AppID + Secret 都在），不再看 `agentIMSettings.environment`
                            // —— 那字段是「正式 / 沙箱」选项，没选过就是 nil，会把一条已上线的通道判成没配，
                            // 结果 `wantsStatusItem` 恒为 false、菜单栏永远不出现图标（2026-12-02 实测）。
                            imChannelEnabled: ProcessInfo.processInfo
                                .environment["DOYAH_RESIDENCY_PROBE"] != nil
                                || (!appState.agentIMAppID.isEmpty && appState.hasAgentIMSecret)
                        )
                    }
                    // **审批请求也要送到手机**：桌面弹层是主路，IM 是同一张单的第二条路。
                    // 桌面发起的一轮没有 IM 入站消息，靠这条继电器推到最后一条聊天（落盘的）。
                    agentChat.imApprovalRelay = { notice in
                        appState.pushAgentIMApprovalRequest(notice)
                    }
                    // **最小命令层**（需求 ⑭）：`/stop` 掐当前这一跑、`/status` 报现况。
                    // 两条都只读/只停，**不动待批单、不改权限**。
                    appState.agentIMCommandStopHandler = {
                        guard agentChat.isRunning else { return false }
                        agentChat.stop()
                        return true
                    }
                    appState.agentIMCommandStatusProvider = { agentChat.isRunning }
                    // **入站附件下载**（需求 ⑫）：出网实现在 Platform 侧，这里只给闭包。
                    appState.agentIMAttachmentDownloader = AgentIMQQClients.attachmentDownloader()
                    appState.agentIMTaskRunner = { task, progress in
                        workspaceTabs.openAgentChat()
                        guard let root = workspace.rootPath, !root.isEmpty else {
                            return .unavailable(code: "noWorkspace")
                        }
                        // 会话号由 Core 给（同一 chat 永远同一条）：接管它，两个 chat 才不会共用一份上下文。
                        agentChat.adoptSession(task.sessionID, workspacePath: root)
                        // **跑一轮的判定在 `AgentChatModel.runFromIM`**（真值对齐 / 忙就如实说忙 /
                        // 收尾分档）。2026-11-04 真机的「没有产出结论」正是旧实现把五种结局压成一档：
                        // 面板没刷过端点 ⇒ 这一轮连请求都没发，手机那头只能拿到一句「没结论」。
                        // 这一轮的过程播报（第几步 / 在跑什么）也交给它：`progress` 是节流过的出口。
                        switch await agentChat.runFromIM(prompt: task.prompt, progress: progress) {
                        case let .answered(text):
                            return .answered(text)
                        case .awaitingApproval:
                            return .awaitingApproval
                        case let .refused(code):
                            StartupLog.write("IM 跑一轮没开跑 code=\(code)")
                            return .unavailable(code: code)
                        case let .failed(detail):
                            // **技术串必须落盘**（两处：日志 + 审计）。真机上这一句以前只进了
                            // `startup.log`，还被 200 行上限挤掉 ⇒ 手机那头一句「跑到一半失败了」，
                            // 桌面这边什么都查不到。
                            let diagnostics = agentChat.imTurnDiagnostics
                            await appState.recordAgentIMTurnFailure(detail: detail, diagnostics: diagnostics)
                            return .unavailable(code: "taskFailed")
                        case let .noText(steps):
                            StartupLog.write("IM 跑一轮跑完但没有正文 步数=\(steps)")
                            return .unavailable(code: "noText")
                        case let .stillRunning(elapsed, hop, toolCalls, lastTool):
                            // **不是失败**：桌面还在跑，手机那头先拿一句「还在跑，结论会补一条」。
                            let diagnostics = "第 \(hop) 跳 / 模型请求 \(hop) 次 / 工具 \(toolCalls) 次 / 最后一条工具 \(lastTool ?? "-")"
                            StartupLog.write("IM 轮次仍在跑：\(Int(elapsed)) 秒 · \(diagnostics)（结论收尾后补发）")
                            return .timedOut(seconds: Int(elapsed), stillRunning: true)
                        }
                    }
                    // 工作区打开文件的路由（队列 `L-149` 剩余②）：登记表说「默认用浏览器打开」的
                    // 那一类（`.html` / `.htm`）交给浏览器页签。**交接只在这里接一次** ——
                    // 工作区那一侧问的是登记表，浏览器状态留在它自己的模型里。
                    workspaceTabs.openInBrowserTab = { [browser = appState.workspaceBrowser] url in
                        browser.openFileInBrowser(url)
                    }
                    // 会话恢复（FR-EDIT-43 · 片 `L116-RESTORE-1`）：**启动时**把上次的页签集接回来
                    // （没有快照 = 第一次启动，保持默认那一页）。写快照那一半在**退出时**
                    // （下面那条 `willTerminate`）—— 工作区页签带内容，不跟着按键落盘。
                    workspaceTabs.restoreSession()
                    await workspace.load()
                    // **`load()` 之后按当前根再对齐一次**（不依赖 `onWorkspaceChanged` 那条时序）：
                    // 监听没起时界面没有任何症状，而 `startWorkspaceWatching` 对同一个根是幂等的。
                    if let root = workspace.rootPath, !root.isEmpty {
                        appState.startWorkspaceWatching(root: root)
                    } else {
                        appState.stopWorkspaceWatching()
                    }
                    // IM 通道：配好就启动即连（见 AppState.startAgentIMIfConfigured 的由来）。
                    appState.startAgentIMFileInboxIfConfigured()
                    appState.startAgentIMIfConfigured()
                    // **Agent 那条 shell 的显示面**：第一次派活时在终端面板开一个「Agent」页签，
                    // 人就能看见命令真的在 shell 里敲（2026-10-31 主人要的就是这个）。
                    appState.onAgentShellReady = { [weak terminal] shell in
                        terminal?.openAgentTab(session: shell.session)
                    }
                }
                // **退出时落会话快照**（FR-EDIT-43 · 片 `L116-RESTORE-1`）：会话恢复的另一半落点。
                // 为什么不在「每次变化」时写（浏览器页签走的是那条路）：工作区页签**带内容**，
                // 跟着按键写盘在编辑器里就是每敲一个字写一次 —— 见 `WorkspaceTabsModel.saveSession()`。
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    workspaceTabs.saveSession()
                }
                .tint(accent.accentColor)
                // 主题三态（FR-EDIT-26）：`nil` = 跟随系统；否则锁定浅 / 深。
                .preferredColorScheme(appState.appearanceMode.forcedDark.map { $0 ? .dark : .light })
                .frame(minWidth: 1_100, minHeight: 700)
                // 语言切换时整棵视图树重建，保证所有文案立即刷新。
                //
                // 2026-09-29（L-80 ㈠）：**主题也进这个 id** —— 令牌色是在各视图 body 里算出来的
                // （`Theme.surface(...)` 当场解析成 NSColor），只建一次的话切主题会出现
                // "一半新配色、一半旧配色"。重建的代价与切语言完全一样（终端会话在 App 层，不会被杀）。
                .id("\(localization.language.rawValue)-\(designTheme.theme.id)")
                // 许可证那一行是**装进 `licenseLoad` 的一句话**（在**装载那一刻**按当时的语言
                // 渲染的），所以切语言后要重新装载一次才整行一致 —— `.id` 只重建视图，不重读文件。
                // （队列 L-65：界面不再自己抄一份文案，代价是这句随装载体一起走。）
                .onChange(of: localization.language) { _, _ in
                    appState.reloadLicense()
                    // 状态项不在视图树里，菜单栏文案得单独刷新一次。
                    StudioResidencyController.shared.relocalize()
                }
        }
        .windowStyle(.titleBar)
        // 菜单栏命令放进 `DoyahStudioCommands`：`.commands {}` 闭包只在场景建立时求值一次，
        // 直接写在这里会让语言切换后**菜单栏不刷新**（见该文件注释与 NFR-I18N-03）。
        .commands {
            DoyahStudioCommands(
                appState: appState,
                workspaceBrowser: appState.workspaceBrowser,
                workspaceTabs: workspaceTabs
            )
        }
    }
}




/// 启动决策的留痕（写进应用数据目录的 `startup.log`，最多留最近 200 行）。
///
/// 为什么需要它：「启动后没有窗口」这类故障原本是**静默**的 —— 进程没了、没有崩溃报告，
/// 只能靠猜。留一行"为什么退出/为什么继续"，下次一看日志就知道。
enum StartupLog {
    private static let lock = NSLock()

    /// 留多少行。原来是 **200**：真机上「工作区监听」一次编译就能刷几百行，
    /// 于是 IM 那一轮的唯一一行失败记录在几分钟内就被挤掉了 —— 查故障时日志里什么都没有
    /// （2026-11-04 主人原话：「最烦的是日志里什么都没留下」）。现在 2000 行 + 重要行不参与计数淘汰。
    private static let maxLines = 2_000

    /// 重要行（IM 轮次结局 / 失败原因）在文件里带这个前缀的前半，淘汰时最后才动它。
    private static let importantMarker = "【重要】"

    private static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base
            .appendingPathComponent(DoyahIdentity.applicationSupportDirectoryName, isDirectory: true)
            .appendingPathComponent("startup.log", isDirectory: false)
    }

    static func write(_ message: String, important: Bool = false) {
        lock.lock()
        defer { lock.unlock() }
        let formatter = ISO8601DateFormatter()
        let body = important ? importantMarker + message : message
        let line = "\(formatter.string(from: Date())) \(body)\n"
        let url = fileURL
        var lines = (try? String(contentsOf: url, encoding: .utf8))?.split(separator: "\n").map(String.init) ?? []
        lines.append(line.trimmingCharacters(in: .newlines))
        if lines.count > maxLines {
            // 先淘汰**不重要**的最旧行（就地删，**不打乱顺序** —— 时间线是这份日志的全部用处）；
            // 全都重要才动最旧的（重要行也终有上限，不然文件无限长）。
            var overflow = lines.count - maxLines
            var index = 0
            while overflow > 0, index < lines.count {
                if lines[index].contains(importantMarker) {
                    index += 1
                } else {
                    lines.remove(at: index)
                    overflow -= 1
                }
            }
            if lines.count > maxLines { lines.removeFirst(lines.count - maxLines) }
        }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url, options: .atomic)
    }
}

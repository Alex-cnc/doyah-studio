import AppKit
import SwiftUI
import DoyahCore

/// 连接表单的展示模式。
/// 用 `.sheet(item:)` 而不是 `isPresented` + 可选值，
/// 避免「点编辑却弹出新建、字段为空」的状态捕获问题。
enum ConnectionFormMode: Identifiable {
    case new
    case edit(ConnectionConfig)

    var id: String {
        switch self {
        case .new:
            return "new"
        case .edit(let configuration):
            return configuration.id.uuidString
        }
    }

    var configuration: ConnectionConfig? {
        switch self {
        case .new:
            return nil
        case .edit(let configuration):
            return configuration
        }
    }

    var isNew: Bool {
        if case .new = self { return true }
        return false
    }
}

struct MainWindow: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var localization: LocalizationManager
    @EnvironmentObject private var workspace: WorkspaceStore
    @State private var contentWidth: CGFloat = 0
    @State private var formMode: ConnectionFormMode?
    /// **侧栏那一格的可见性**（`FR-NOTEUI-01` · 派单 `T-20261010-166` §三.2 · 人类主人 2026-10-10
    /// 原话②：「**笔记本管理栏可以节约空间改成浮动式的，把笔记管理左栏放到目前的笔记本管理
    /// 导航栏去。**」）。
    ///
    /// 笔记屏里，笔记本架从「固定占着最左一整栏」改成**浮动覆盖层**（那个浮层的入口挂在笔记列表
    /// 栏头，见 `NotesListView.shelfEntry`）。那一栏空出来了 —— 于是笔记列表那一列成为**最左**
    /// 可见的一列（`FR-NOTEUI-01`「笔记列表列位于最左」量的就是它）。
    ///
    /// 为什么不是「把树塞进侧栏、再让列表也进侧栏」：`TestsUISnapshot/NotesLayoutProbeTests.swift`
    /// 那三条既有判据钉的是「**存放笔记列表的那一列**」的整列宽度 / 头部几何 / CRUD 行与首行的
    /// 上下关系，它们都在 `NotesAreaView` 的三栏骨架里量 —— 把列表搬出那一副骨架会把三条已经
    /// 成立的判据一起作废（那是**另一件事**，不是本条要做的）。本条只做「那一格不再固定占位」，
    /// 三栏骨架与它上面所有既有读数一字未动。
    ///
    /// 其余活动项（数据库 / 工作区 / 周报）的侧栏是它们自己的导航，照旧 `.all`。
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    /// 侧栏宽度（自绘分栏；单点仍是 `Metrics.sidebarWidth`，拖拽后写回偏好）。
    @State private var sidebarWidth: CGFloat = Metrics.sidebarWidth
    @State private var isSidebarVisible = true

    /// 侧栏可见性跟着活动栏走（一条口径，两处调用：启动那一次 + 每次切换）。
    private func syncSidebarVisibility(for item: ActivityBarItem) {
        // 笔记屏 = 列表自己占最左；其余屏 = 有自己的一栏导航。
        // **笔记屏的 Studio 侧栏收起**（原来靠 `columnVisibility = .detailOnly` 让系统收，
        // 拆掉 `NavigationSplitView` 后要自己收）：笔记本架已经由笔记区内的**浮动覆盖层**
        // 承担（`FR-NOTEUI-02`），这里再画一份就成了「同一棵树画两遍」—— 2026-10-25 实机
        // 表现为「笔记本浮动侧栏挤在活动栏和导航栏中间」。其余活动项照常给侧栏。
        isSidebarVisible = item != .notes && item != .retro
    }

    /// 侧栏内容由活动栏决定（「看哪个视图」与「视图里看什么」分开）。
    @ViewBuilder
    private var sidebarContent: some View {
        // **星云皮肤**（星空紫「星云皮肤」· 2026-10-01 需求提出者要的「皮肤」质感；派单 `T-20261001-031`／`T-20261001-037`；队列 `L-153`）：侧栏是"星云"最该出现的地方（它是 chrome，不是阅读区），
        // 所以云气与星点都给满。`NebulaSurface` 先铺表面令牌色再叠星云 ——
        // 主题不是星空紫、或用户关了皮肤时，它**逐像素回到纯色表面**。
        NebulaSurface(surface: .sidebar, layer: .sidebar) {
            // **壁纸皮肤**：这一栏外面那层**系统材质**要让路，否则照片永远透不上来
            // （实测症状：内容区看得见照片、侧栏是一块平的灰）。判定与可逆还原都在那一件里。
            WindowMaterialRelief()
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)
            switch appState.selectedActivityItem {
            case .database:
                ConnectionListView(
                    onAdd: { formMode = .new },
                    onEdit: { configuration in formMode = .edit(configuration) }
                )
            case .workspace:
                WorkspaceExplorerView()
            case .notes:
                // **左栏 = 导航**（队列 `L-184` 三栏重排）：架 → 笔记本两级树（侧栏可折叠）；
                // 列表与编辑器都在右边那三栏里 —— 侧栏不再兼任「这一栏里看哪一条」。
                // **两屏各有自己的左栏**（队列 `L-100` 界面半第一片）：待办是同一个笔记模块里的
                // 另一屏（`FR-NOTE-36`：各自入口与列表），所以它的左栏也是自己的。
                if appState.notesModule == .todos {
                    TodoNavigationView()
                } else {
                    NotesContainerTreeView()
                }
            case .retro:
                // **周报（Retro · 片 `M7-HOST`）**：阅读器自带期次列表（左）与正文（右）两块，
                // 所以 Studio 左栏这里不再放第二份导航 —— 只留一句占位说明（空栏看着像坏了）。
                RetroSidebarPlaceholderView()
            }
        }
    }

    /// **窗口标题**（FR-EDIT-37）：`Doyah Studio - 数据库 / - 工作区 / - 笔记`。
    ///
    /// 由**活动栏项**派生（`ActivityBarItem.titleKey`）—— 以后 Retro 模块进活动栏，标题自动跟上；
    /// 品牌段与视图名都从语言表取（`appBrand` / 视图名），所以中英界面各出各的形状。
    private var windowTitle: String {
        WindowTitle.text(
            brand: L(.appBrand),
            suffix: L(appState.selectedActivityItem.titleKey)
        )
    }

    var body: some View {
        HStack(spacing: 0) {
            // 活动栏在 `NavigationSplitView` **外面**：它是应用级 chrome，不属于可调宽的侧栏
            // （与 VS Code 一致 —— 拖拽侧栏宽度时活动栏不动）。
            ActivityBarView()
            // **不用 `NavigationSplitView`**（2026-10-25 人类主人：「难道非用不可吗」）：
            // 系统给 sidebar 列套的那层模糊材质没有透明开关，壁纸透不上来；自铺壁纸又会
            // 变成「每列各贴一张、接缝对不上」。侧栏只提供拖宽/折叠/记忆三件事，自绘更可控。
            if isSidebarVisible {
                // **侧栏也要透出壁纸**（人类主人 2026-10-25：「左导航没有壁纸，其他面都有，
                // 我要的就是全透明」）。`NavigationSplitView` 的 sidebar 列自带一层不透明材质，
                // 所以这里**自铺同一张壁纸**并把列表底色关掉 —— 视觉上等于透明，且不依赖私有 API。
                sidebarContent
                    .scrollContentBackground(.hidden)
                    // 侧栏透明：**注意** macOS 的 `NSVisualEffectView` 没有 `.clear` 材质，
                    // 因此「清系统材质」这条路走不通（2026-10-25 实测编译失败）。
                    // 真正可行的做法是把 `NavigationSplitView` 拆成自绘 `HStack`（方案 B，待做）。
                    // **侧栏宽度单点化**（2026-10-06 人类主人实机点验第 1 条「左栏太宽」；派单 `T-20261006-078` §1）：
                    // 原先这里写死 `min 240 / ideal 280 / max 380`，而设计令牌 `Metrics.sidebarWidth`（248）
                    // 是**死常量**（`App/` 零命中）⇒ 想调宽度只能改视图，没有单点旋钮。
                    // 现在三档**一并**读令牌：唯一出处 = `Core/DesignTokens.swift`（外观方案「侧栏宽 248」），
                    // 数据库 / 工作区 / 笔记**三面共用这一值**，不按语境区分（语境化宽度未批 ⇒ 「只收窄笔记面」另开片）。
                    .frame(width: sidebarWidth)

                    SidebarResizeDivider(width: $sidebarWidth)
            }
            Group {
            // 下方面板（结果 / 问题 / 输出 / 终端 / 调试控制台）已经并进工作区本身，
            // 所以这里不再另开一块区域。
            //
            // **右边也要跟着活动栏切**（FR-EDIT-35）：以前不管选哪个活动项都显示 SQL 查询界面 ——
            // 需求提出者的原话是「点击工作区时，不应该还在数据库 SQL 查询界面，应该是新的 Tab 界面」。
            switch appState.selectedActivityItem {
            case .database:
                LowerPaneSection(content: QueryWorkspaceView())
            case .workspace:
                LowerPaneSection(content: WorkspaceAreaView())
            case .notes:
                // **三栏**（队列 `L-184`）：左栏 = 侧栏里的两级树（可折叠），中栏 = 列表、
                // 右栏 = 正文/编辑器、顶栏 = 搜索 + 新建 —— 都在 `NotesAreaView` 里一处装配。
                NotesAreaView()
            case .retro:
                // **周报（Retro · 片 `M7-HOST` · 派单 `T-20261009-080`）**：右边这一整块交给
                // 本仓 `Plugins/Retro/Views`（模块 `DoyahRetroUI`）—— 本仓只负责装配，视图代码一个字都不复制（`FR-R-13`）。
                RetroHostView()
            }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // **窗口标题跟着活动栏走**（FR-EDIT-37，2026-09-30 需求提出者）：
            // 原话「软件主界面的标题就是一个 Doyah Studio 太浪费了…标题要跟着变成
            // Doyah Studio - Workspace / - Database / - Notes 这种」。
            .navigationTitle(windowTitle)
            // **标题后面居中的搜索栏**（FR-EDIT-37）：位置仍是工具条的**正中**位，
            // 但宽度**不再由系统给** —— 系统给的是一个与窗口宽度无关的宽度，窗口一窄就压住标题
            // （需求提出者 2026-09-30 内测甲1：「不是全屏时搜索框没有同步缩小，遮住了
            // `Doyah Studio - Workspace` 标题」）。宽度改由 `TitleBarSearchLayout` 给：
            // 窗口变窄 ⇒ 收敛；窄到放不下 ⇒ 整条不显示（回车入口仍在 ⌘K / 命令面板）。
            .toolbar {
                ToolbarItem(placement: .principal) {
                    TitleBarSearchField(windowWidth: contentWidth, titleText: windowTitle)
                        .environmentObject(appState)
                }
            }
        }
        // **内容区宽度**（队列 `L-141`）：搜索栏的宽度策略要吃一个「窗口有多宽」，
        // 而标题栏与内容区同宽 ⇒ 在内容区量一次就够（工具条里的那一枚自己量不到窗口）。
        // 用 `preference` 而不是 `GeometryReader` 包住内容：后者会改掉内容的排布方式。
        // **折叠按钮进标题栏**（人类主人 2026-10-25：「可以放到最上面的标题栏里去，跟以前
        // 系统自带的那个一样」）：系统那枚随 `NavigationSplitView` 一起消失，这里补同位的。
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { isSidebarVisible.toggle() }
                } label: {
                    Image(systemName: "sidebar.leading")
                        .foregroundStyle(Theme.text(.secondary))
                }
                .buttonStyle(.borderless)
                // 纯图标按钮必须带提示与读屏标签（判据 F 的硬要求）：这枚是标题栏里
                // **唯一**没有文字的控件，缺了它读屏只会念「按钮」。
                .help(isSidebarVisible ? L(.sidebarToggleHide) : L(.sidebarToggleShow))
                .accessibilityLabel(Text(isSidebarVisible ? L(.sidebarToggleHide) : L(.sidebarToggleShow)))
                .accessibilityIdentifier("sidebar-toggle")
            }
        }
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: MainWindowContentWidthKey.self, value: proxy.size.width)
            }
        )
        .onPreferenceChange(MainWindowContentWidthKey.self) { width in
            contentWidth = width
        }
        // **启动就按「当前默认呈现的是哪个功能」对齐菜单项**（2026-10-02 需求提出者原话：
        // 「应用启动时就该检查当前默认呈现的是那个功能，来决定菜单项」）。`MainMenuLocalizer` 那一层
        // 不持有 `AppState`，所以由窗口把**权威值**（许可证解析之后的那个）喂给它 —— `AppState`
        // 自己发的广播也走同一条路，两条都留着：这条不依赖「观察者装好了没 / 菜单建好了没」的先后。
        .task {
            // **侧栏那一格也跟着活动栏走**（`FR-NOTEUI-01`）：启动时当前活动项若已是笔记，
            // 就不要再摆出那一栏（与下面 `onChange` 是同一条口径的两处调用，不是两条）。
            syncSidebarVisibility(for: appState.selectedActivityItem)
            MainMenuLocalizer.syncAreaVisibility(appState.selectedActivityItem)
            // **全局快捷键**（`FR-NTS-NOTE-CAPTURE-001` 判据①）：⌥⌘N 在任何应用前面都收得到。
            // 幂等 —— 每次建窗都调一次也不会叠注册（`QuickCaptureHotKey.start` 只管一次）。
            appState.startQuickCaptureHotKey()
        }
        .onChange(of: appState.selectedActivityItem) { _, item in
            syncSidebarVisibility(for: item)
            MainMenuLocalizer.syncAreaVisibility(item)
        }
        .sheet(item: $formMode) { mode in
            ConnectionFormView(
                configuration: mode.configuration,
                existingConnections: appState.connections,
                storedPassword: { mode.configuration.flatMap { appState.password(for: $0) } }
            ) { configuration, password, sshPassword in
                Task {
                    if mode.isNew {
                        await appState.addConnection(
                            configuration,
                            password: password,
                            sshPassword: sshPassword
                        )
                    } else {
                        await appState.updateConnection(
                            configuration,
                            password: password.isEmpty ? nil : password,
                            sshPassword: sshPassword
                        )
                    }
                    formMode = nil
                }
            }
        }
        // 命令面板（FR-EDIT-25）：⌘K 唤起。用隐藏按钮承载快捷键 ——
        // SwiftUI 里这是"不占用菜单项也能挂全局快捷键"的常规做法；
        // 面板自身的 ↑↓ / ↩ / esc 语义由 `CommandPaletteView` 处理。
        //
        // 说明：本轮的快捷键**没有**登记进 `AppShortcut`（帮助面板因此还看不到它），
        // 这条缺口写在需求行的"仍未做"里，不假装已完成。
        .background(
            Button("") { appState.presentCommandPalette() }
                .keyboardShortcut("k", modifiers: .command)
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        )
        // **快速捕获面**（`FR-NTS-NOTE-CAPTURE-001` 判据①）：快捷键 ⌥⌘N 或命令面板「快速记录」
        // 直接开到这里 —— 面一出现焦点就在正文框里，中间没有选笔记本 / 选标签那几步。
        .sheet(isPresented: Binding(
            get: { appState.quickCapture.isPresenting },
            set: { if !$0 { appState.cancelQuickCapture() } }
        )) {
            QuickCaptureSheet()
                .environmentObject(appState)
        }
        .sheet(isPresented: $appState.isCommandPalettePresented) {
            CommandPaletteView()
                .environmentObject(appState)
        }
        // 查询参数面板（FR-EXEC-17）：执行时若有占位符就弹出来填值。
        .sheet(isPresented: appState.bindingIsQueryParameterSheetPresented) {
            QueryParameterSheet()
                .environmentObject(appState)
        }
        // 扫码面板（`FR-AGT-LINK-CHAN-003`）：菜单一步直达，不必先进设置找按钮。
        .sheet(isPresented: $appState.isQQScanPresented) {
            QQQRLoginSheet { appID, secret in
                _ = appState.saveAgentIMCredentials(appID: appID, secret: secret)
                appState.refreshAgentIMCredentials()
            }
            .environmentObject(appState)
        }
        .sheet(isPresented: $appState.isAgentSettingsPresented) {
            AgentSettingsSheet()
        }
        .sheet(isPresented: $appState.isAppearancePresented) {
            AppearanceSheet()
                .environmentObject(appState)
        }
        // 连接设置（FR-CONN-20）：保活心跳的开关与间隔。
        .sheet(isPresented: $appState.isConnectionSettingsPresented) {
            ConnectionSettingsSheet()
                .environmentObject(appState)
        }
        // 数据库统计（FR-DIAG-04）：四类指标只读采集。
        .sheet(isPresented: $appState.isDatabaseStatsPresented) {
            DatabaseStatsPanel()
                .environmentObject(appState)
        }
        // 慢查询排行（FR-DIAG-03）：三态分开（排行 / 没装扩展 / 拿不到版本）。
        .sheet(isPresented: $appState.isSlowQueryPresented) {
            SlowQueryPanel()
                .environmentObject(appState)
        }
        // 诊断这条查询（FR-AI-03）：先取证（真库跑 EXPLAIN / 锁查询），再解读模型回答。
        .sheet(isPresented: $appState.isDiagnosisPresented) {
            DiagnosisPanel()
                .environmentObject(appState)
        }
        // 维护任务编排（FR-AI-04）：审阅 → 逐条批准 / 拒绝 → 执行已批准的。
        .sheet(isPresented: $appState.isMaintenancePresented) {
            MaintenancePanel()
                .environmentObject(appState)
        }
        // 版本与许可证（FR-LIC-02）：活动栏上有哪几项由它决定，所以这一页必须能随时打开
        // （用户看到某个区不见了，第一反应就是找"为什么"）。
        .sheet(isPresented: $appState.isAboutLicensePresented) {
            AboutLicenseSheet()
                .environmentObject(appState)
        }
        // 产品功能介绍（FR-STD-WS-HELP-003）：主人 2026-11-04 指出「关于」与「帮助」里都没有
        // 对产品的完整功能描述 —— 这一页补上，两处入口共用。
        .sheet(isPresented: $appState.isProductOverviewPresented) {
            ProductOverviewSheet()
                .environmentObject(appState)
        }
        // 外部调用审批（FR-AI-10 界面那一半）：外部智能体的写调用在这里等人点。
        .sheet(isPresented: $appState.isMCPApprovalPresented) {
            MCPApprovalPanel()
                .environmentObject(appState)
        }
        // Schema 对比与同步（FR-DDL-04）：两侧结构差异 + 同步脚本。
        .sheet(isPresented: $appState.isSchemaDiffPresented) {
            SchemaDiffPanel()
                .environmentObject(appState)
        }

        // ER 图 / 关系图（FR-DDL-05）：由外键元数据画的只读图。
        .sheet(isPresented: $appState.isERDiagramPresented) {
            ERDiagramPanel()
                .environmentObject(appState)
        }
        // 服务器级对象（FR-SESS-03）：角色 / 表空间 / 扩展的浏览与增删改。
        .sheet(isPresented: $appState.isServerObjectsPresented) {
            ServerObjectsPanel()
                .environmentObject(appState)
        }
        // 外键跳转目标选择（FR-DATA-06）：一列被多条外键引用时才出现。
        .sheet(item: $appState.pendingForeignKeyJump) { request in
            ForeignKeyJumpSheet(request: request)
                .environmentObject(appState)
        }
        .alert(
            L(.accountUndecidedTitle),
            isPresented: $appState.isAccountNoticePresented
        ) {
            // `.alert` actions 只认真 `Button` + 可见文字（`ToolbarIconButton` 在这里不落地）。
            Button(L(.commonOk), role: .cancel) {}
        } message: {
            Text(L(.accountUndecidedMessage))
        }
        // 「账户与同步…」（片 `云F`）：真界面（注册 / 登录 / 同步开关 / 登出 / 多端会话 / 找回入口位）。
        // 与上面那条 R-23 占位说明并存（本片不改既有入口，见 `AppState.isAccountSyncPresented` 的注释）。
        .sheet(isPresented: $appState.isAccountSyncPresented) {
            AccountSyncSheet()
        }
        .sheet(isPresented: $appState.isAgentSQLPresented) {
            AgentSQLPanel()
        }
        .sheet(isPresented: $appState.isAgentAuditPresented) {
            AgentAuditPanel()
        }
        // `FR-AGT-KNOW-MEM-003`：跨会话长期记忆的检视 / 删除 / 解释面。
        .sheet(isPresented: $appState.isAgentMemoryPresented) {
            AgentMemoryPanel()
        }
        .sheet(isPresented: $appState.isEgressLogPresented) {
            EgressLogSheet()
        }
        .sheet(isPresented: $appState.isDataTaskPresented) {
            DataTaskPanel()
        }
        .sheet(isPresented: $appState.isExecutionPlanPresented) {
            if let tab = appState.selectedTab {
                ExecutionPlanPanel(tabID: tab.id)
            }
        }
        .sheet(item: appState.bindingPendingExecution) { pending in
            SafeModeConfirmSheet(
                reasons: pending.reasons,
                statements: pending.statements,
                onConfirm: { Task { await appState.confirmPendingExecution(pending) } },
                onCancel: { appState.cancelPendingExecution() }
            )
        }
        .sheet(isPresented: $appState.isSQLArchivePresented) {
            SQLArchiveSheet()
        }
        // ⌘K 命令面板里这三条（帮助 / 切换连接 / 全库对象搜索）都挂在**窗口**上：
        // 工具栏按钮只在某个页签存在时才在，而命令面板是全局入口 ——
        // 挂在窗口上，无论当前在看哪个视图，命令都不会落空。
        .sheet(isPresented: $appState.isShortcutHelpCommandPresented) {
            // 与工具栏「?」气泡**同一份内容**（`ShortcutHelpContent`），只是呈现方式不同。
            ShortcutHelpContent()
                .frame(width: 420)
        }
        .sheet(isPresented: $appState.isConnectionSwitchPresented) {
            ConnectionSwitchSheet()
                .environmentObject(appState)
        }
        .sheet(isPresented: $appState.isObjectSearchPresented) {
            ObjectSearchPanel()
                .environmentObject(appState)
        }
        .sheet(isPresented: $appState.isRoutineCandidatesPresented) {
            RoutineCandidatesPanel()
                .environmentObject(appState)
        }
        .sheet(isPresented: $appState.isBackupRestorePresented) {
            BackupRestoreSheet()
                .environmentObject(appState)
        }
        // 导入数据（FR-IO-03）：挂在窗口上 —— 菜单与 ⌘K 都是全局入口，
        // 不依赖"当前视图里正好有对象树"。目标表默认取对象树选中项，没有也能手输。
        .sheet(isPresented: $appState.isImportPresented) {
            ImportPanel()
                .environmentObject(appState)
        }
        // 显式「重启应用」（R-36）。**换语言不再走这里** —— 语言是就地切换的，
        // 系统菜单由 `MainMenuLocalizer` 运行时改写；这条入口只服务"我就是想重开一个进程"。
        .sheet(isPresented: $localization.isRelaunchPromptPresented) {
            RelaunchPromptSheet()
        }
        .task {
            // 工作区（FR-EDIT-32）：读回授权书签并把路径交给终端作为启动目录。
            // 终端对象挂在 App 层，这里通过环境取不到它（它在 environment 里但需要 @EnvironmentObject）。
            // 因此工作区路径由 App 层直接订阅 —— 见 `DoyahStudioApp`。
            await workspace.load()
            await appState.loadAgentConfiguration()
            // 数据任务需要在客户端运行期间一直被调度（FR-AI-06）：
            // 启动时读一次任务与执行历史，然后由 App 侧的 tick 驱动 Core 的纯时间判定。
            await appState.loadDataTasks()
            appState.startDataTaskTicker()
            // 连接保活心跳（FR-CONN-20）：空闲连接按间隔发一条轻量查询
            appState.startKeepAliveTicker()
            // 归档目录状态与查询记忆索引（FR-AI-13 S2）：启动就读一次，
            // 否则要等用户打开归档面板之后补全才有记忆。
            await appState.refreshSQLArchiveStatus()
        }
        .alert(
            L(.alertErrorTitle),
            isPresented: Binding(
                get: { appState.errorMessage != nil },
                set: { if !$0 { appState.errorMessage = nil } }
            )
        ) {
            // 系统弹窗的正文**不能选中**，所以给一个复制按钮 —— 错误原文一长串，
            // 截图或手抄都会丢信息（用户实测反馈过这一条）。
            // 真 `Button` + 可见文字（`.alert` actions 里图标按钮不落地、点了不触发）。
            Button(L(.connectionFormCopyFullError)) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(appState.errorMessage ?? "", forType: .string)
            }
            Button(L(.commonOk), role: .cancel) {}
        } message: {
            Text(appState.errorMessage ?? "")
        }
    }
}

/// 内容区宽度的**唯一出处**（队列 `L-141`）：标题栏搜索栏的宽度策略吃这个数。
/// 取 `max` 归并 —— 窗口里有分栏时，几何读数会有多份，取最大的那份（= 整个内容区）才不会偏小。
private struct MainWindowContentWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// 「切换连接」的**最小可用**面板（⌘K → 切换连接）。
///
/// 为什么不复用现成的服务器选择器：它有两处（侧栏连接列表、查询上下文栏），
/// 但都要求"当前视图里正好有它"——上下文栏只在工作区顶部，命令面板不该依赖这个。
/// 所以这里给一个窄列表：点一行就切过去，别的不做（新建 / 编辑仍在侧栏，
/// 不在这里重复一套表单）。
struct ConnectionSwitchSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(L(.commandSwitchConnection))
                .font(Theme.font(.title))

            if appState.connections.isEmpty {
                Text(L(.connectionListEmpty))
                    .font(Theme.font(.caption))
                    .foregroundStyle(Theme.text(.secondary))
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(appState.connections) { configuration in
                            row(configuration)
                        }
                    }
                }
                .frame(maxHeight: 320)
            }

            HStack(spacing: Spacing.s) {
                Spacer()
                DialogActionButton(systemName: "xmark", title: L(.commonClose)) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(Spacing.l)
        .frame(width: 380)
        .background(Theme.surface(.panel))
    }

    private func row(_ configuration: ConnectionConfig) -> some View {
        let isCurrent = configuration.id == appState.selectedConnectionID
        return HStack(spacing: Spacing.s) {
            // 环境徽标与侧栏 / 上下文栏是**同一个组件**：别处一眼能分辨生产库，这里也要能。
            ConnectionEnvironmentBadge(appearance: configuration.appearance, isCompact: true)

            VStack(alignment: .leading, spacing: Spacing.hair) {
                Text(configuration.displayTitle(untitled: L(.connectionUntitled)))
                    .font(Theme.font(.body))
                    .foregroundStyle(Theme.text(.primary))
                    .lineLimit(1)
                Text(configuration.endpointDescription)
                    .font(Theme.font(.caption))
                    .foregroundStyle(Theme.text(.tertiary))
                    .lineLimit(1)
            }

            Spacer()

            if isCurrent {
                Image(systemName: "checkmark")
                    .foregroundStyle(Theme.accentColor)
            }
        }
        .padding(.horizontal, Spacing.s)
        .padding(.vertical, Spacing.xs)
        .contentShape(Rectangle())
        .onTapGesture {
            appState.selectedConnectionID = configuration.id
            dismiss()
        }
    }
}

// MARK: - L-181 / FR-EDIT-29 / FR-STD-WS-TOOL-001：下方面板这一段（内容 + 拖拽把手 + 面板）

/// **下方面板（问题 / 输出 / 终端 / 调试控制台）在「工作区」与「数据库」两段之间共享**
/// （2026-09-30 需求提出者实测反馈：「数据库客户端界面的底部栏怎么只在数据库界面出现，到了工作区
/// 就没有了呢…要不然主工作区下方啥也没有，要打开 terminal 开始工作还要先点击 database 活动栏」）。
///
/// 三条落法（口径不变，只是从 `MainWindow` 的私有方法搬成独立视图）：
///  ① **只有一个实例** —— 终端会话活在 `TerminalModel` 上（L-84 ㈠ 的契约），
///     两段各画一份会让同一个会话被渲染两次（屏幕缓冲/选区就成两份了）；
///  ② **查询页签可空** —— 数据库段传当前页签（「问题 / 输出」有上下文），
///     工作区段传 nil（那两页如实显示空态，终端照常可用）；
///  ③ **最大化仍覆盖整段** —— 判在段一级，所以两段行为一致。
///
/// ## 为什么必须是独立视图（2026-11-03 人类主人实机点验：「拖分隔条时明显闪烁」）
///
/// 原来这段长在 `MainWindow.sectionWithLowerPane(content:)` 里，`onChanged` 每帧写
/// `appState.lowerPaneHeight`。一帧一次的后果是三重的：
///  ① `@Published` ⇒ 窗口里**所有**观察 `AppState` 的视图每帧重算（编辑器 / 终端 / 侧栏 / 状态栏…）；
///  ② 那个属性的 `didSet` 每帧落一次 `UserDefaults`；
///  ③ `commit` 里还每帧写 `isLowerPaneVisible = true`（值没变也发 `objectWillChange`），
///     拖过下限时与 `collapse` 每帧互翻 ⇒ 面板子树被反复拆建。
///
/// 现在：拖动中的高度**只活在这一层的 `@State`**（`Core/LowerPaneDragSession`），不碰模型、不落盘；
/// **松手那一下**才写一次 `AppState`。上半区内容以 `Content` **值**传进来 ⇒ 这一层重算时
/// 它不跟着重算（父级 `MainWindow` 也不再参与）—— 拖动中变的只有布局，没有重建。
struct LowerPaneSection<Content: View>: View {
    @EnvironmentObject private var appState: AppState
    /// 拖动期间要跟终端打一声招呼（冻结网格重排），所以这一层也要拿到它。
    @EnvironmentObject private var terminal: TerminalModel

    /// 上半区（编辑区）。**是值不是闭包**：拖动时这一层重算不带它一起重算。
    let content: Content

    /// 拖动过程账：一帧只更新它，**不写模型**（那是闪烁的根因）。
    @State private var drag = LowerPaneDragSession()

    /// 折叠态：以模型为准；但**拖动中**按临时高度画（从折叠态往上拖要立刻看见面板）。
    /// 判定只在这一处取，往下传给两处（面板自己 + 高度提示）—— 免得「谁折叠」有两处口径。
    private var isCollapsed: Bool { !appState.isLowerPaneVisible && drag.live == nil }

    /// 布局高度：拖动中读临时值，松手后读模型。
    private var height: CGFloat { drag.live ?? appState.lowerPaneHeight }

    /// 可用高度：**窗口内容高度**当代理。
    /// 刻意不引 `GeometryReader` —— 那一层裹上去会动到编辑器所在子树的结构（见 `SQLEditorView.swift:58`）。
    private var available: CGFloat? {
        (NSApp.keyWindow ?? NSApp.mainWindow)?.contentView?.frame.height
    }

    var body: some View {
        VStack(spacing: 0) {
            if appState.isLowerPaneVisible, appState.isLowerPaneMaximized {
                LowerPaneView(tab: appState.selectedTab)
            } else {
                // **星云皮肤用显式叠层**：`.background()` 是铺在内容**下层**，
                // 只要内容里有任何一处不透明就会被整片盖住（2026-10-01 实测：侧栏能看到星云、
                // 内容区看不到，根因就是 `QueryWorkspaceView` 自己铺了 `.background(.content)`）。
                // 改成 `ZStack` 后**星云在下、内容在上**，且 `allowsHitTesting(false)` 不吃点击。
                ZStack {
                    Theme.surface(.content)
                    NebulaBackground(layer: .content)
                    content
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // 顶边**拖拽把手**（队列 `L-181`）：拖动改面板高度，拖出来的值持久化在 `AppState`。
                // 为什么不是回到 `VSplitView`：它的子视图数必须在构建时固定，显示/隐藏之间切换会
                // **重建编辑器子树**（`App/Views/SQLEditorView.swift:58` 有实测记录）—— 那会把正在
                // 编辑的滚动位置与撤销栈一起弄丢。这条把手只改面板自身的高度，**层级不变**。
                LowerPaneResizeHandle(
                    onDrag: { translation in
                        // **只动临时值**：不写模型、不落盘（每帧写一次就是「闪」的根因）。
                        drag.update(height: appState.lowerPaneHeight,
                                    translation: translation,
                                    available: available)
                        // 第二根因（2026-11-21 真机点验仍在闪）：终端每帧跟着重排网格 ——
                        // 一帧一次 SIGWINCH，shell 每帧重画整屏。拖动中冻结网格，只让外框跟手。
                        terminal.activePane.suspendsGridResize = true
                    },
                    onEnd: {
                        commitDrag()
                        // 松手：一次性把网格对齐到真实几何（冻结期间欠下的那次重排在这里补）。
                        let pane = terminal.activePane
                        pane.suspendsGridResize = false
                        pane.onLayoutRequest?()
                    }
                )
                LowerPaneView(tab: appState.selectedTab, isCollapsed: isCollapsed)
                    // 高度提示**由面板自己那一层算**（`LowerPaneSizing`）：
                    // 折叠态必须是「不设约束」，否则这里会留下一条比标题栏宽的空白带
                    // （2026-09-30 需求提出者实测缺陷，队列 `L-121`—— 原来这里写死
                    //  `.frame(minHeight: 90, idealHeight: 200)`，折叠后那 90pt 的框还在）。
                    // **展开态钉死高度**（`FR-EDIT-29` 人工点验不过的修法）：原来这里是
                    // `.frame(minHeight:idealHeight:)` 两个提示，而面板内部通篇
                    // `maxHeight: .infinity` ⇒ 父级 VStack 按「两个可伸缩子视图」分配剩余高度，
                    // 理想高度只是个愿望，拖出来的值落不到布局上，分隔条一动不动。
                    // 折叠态给 `nil`：让面板按标题栏一行自量（`L-121` 的空白带口径不变）。
                    .frame(height: LowerPaneResize.panelHeight(
                        dragged: height,
                        collapsed: isCollapsed,
                        available: available
                    ))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 松手：**整场拖动只有这一处写模型**（`didSet` 因此只落一次盘）——
    /// 拖动中写模型的次数是 0，这是「不闪」的机械根据（判据 `Tests/LowerPaneDragTests`）。
    private func commitDrag() {
        switch drag.end() {
        case .none:
            break
        case let .commit(next):
            appState.lowerPaneHeight = next
            // 拖得出高度 ⇒ 面板必须是展开的（折叠态从下面往上拖同样走这里）。
            if !appState.isLowerPaneVisible { appState.isLowerPaneVisible = true }
        case .collapse:
            appState.isLowerPaneVisible = false
        }
    }
}

/// 下方面板顶边的**拖拽把手**（队列 `L-181`；`FR-EDIT-29` 人工点验不过后重做）。
///
/// **第一版为什么不灵**（人类主人 2026-10-18 点验原话「不能拖拽面板高度」的根因）：
/// 面板那一层只给了 `.frame(minHeight:idealHeight:)` 两个**提示**，而面板内部的终端内容
/// 是 `.frame(maxHeight: .infinity)`（可伸缩）⇒ 父级 `VStack` 把可用高度分给两个可伸缩
/// 子视图，**理想高度只是个愿望**：拖出来的值改不动真正的布局，分隔条自然一动不动。
/// 现在：展开态**钉死**高度（`LowerPaneResize.panelHeight` 给的确定值），拖一下就是一下。
///
/// **形态**：一条发丝线 + 一个 8pt 高的命中区（2pt 的线谁也点不着）。
/// 这个视图**自己不记账、不写模型**：只把「本帧位移 / 松手」两条回调交出去，
/// 起点与落点都在 `LowerPaneSection` 那一层（拖动中不碰 `AppState`，见那边的注释）。
struct LowerPaneResizeHandle: View {
    /// 本帧的**累计**竖向位移（`DragGesture.translation.height`；往上为负）。
    let onDrag: (CGFloat) -> Void
    /// 松手 —— 整场拖动的**唯一**落盘点。
    let onEnd: () -> Void

    var body: some View {
        ZStack {
            Divider()
            Color.clear
                .frame(height: 8)
                .contentShape(Rectangle())
                .onHover { inside in
                    // 指针形状要跟着变，否则「这里能拖」用户看不出来。
                    if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
                }
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { value in onDrag(value.translation.height) }
                        .onEnded { _ in onEnd() }
                )
        }
        .frame(height: 8)
        // 判据 / 点验抓手：这一条是「面板能拖」的唯一入口，界面快照与探针都按它找。
        .accessibilityIdentifier("lower-pane-resize-handle")
    }
}

/// 自绘侧栏分隔条（替代 `NavigationSplitView` 的列分隔）。
///
/// 宽度区间跟设计令牌一致：最小 `Metrics.sidebarWidth`，最大 420。
/// 用 8pt 热区包 1pt 发丝线，鼠标悬停变左右箭头光标。
private struct SidebarResizeDivider: View {
    @Binding var width: CGFloat
    @Environment(\.colorScheme) private var scheme
    @State private var dragStart: CGFloat?

    var body: some View {
        Rectangle()
            .fill(Theme.hairline(scheme))
            .frame(width: 1)
            .frame(maxHeight: .infinity)
            .padding(.horizontal, Spacing.xs)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        let base = dragStart ?? width
                        if dragStart == nil { dragStart = base }
                        width = min(max(base + value.translation.width, Metrics.sidebarWidth), Metrics.sidebarMaxWidth)
                    }
                    .onEnded { _ in dragStart = nil }
            )
    }
}

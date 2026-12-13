import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers
import DoyahCore
import DoyahPlatform

// MARK: - 工作区

/// 工作区族（23 个函数）：页签 / 编辑器 / 光标选区 / 面板分栏 / 终端 / 命令面板。
extension AppState {

    /// **提交点**：把编辑器缓冲里的草稿写回权威副本。
    ///
    /// 读 `tab.sql` 的入口（执行、保存、关闭、切页签）都要先调它，否则会读到旧 SQL ——
    /// 这是 `L-148` 这条修法**唯一**需要小心的地方。
    func commitEditorDraft(for tabID: UUID) {
        editorBuffer.commit(for: tabID) { [weak self] sql in
            self?.updateSQL(sql, for: tabID)
        }
    }

    /// 把一句人话写进**页签的**状态（下方面板 Output 页签会显示它）。
    ///
    /// 为什么不用 `AppState.statusMessage`（全局那个）：目前**没有任何视图读它** ——
    /// 写进去等于没写。页签的 `statusMessage` 有 `didSet`，会追加进 Output 日志，
    /// 那才是用户看得见的交代（导出的进度与去向就写在那里）。
    func reportTabStatus(_ message: String, for tabID: UUID) {
        _ = updateTab(tabID) { $0.statusMessage = message }
    }

    /// **段切换时的页签口径**（`FR-EDIT-10` 段条件那一句）—— 唯一一处：
    ///   · 切到**非 Database 段** ⇒ 「历史」页签隐藏；若正选中它 ⇒ 自动切到该段可用页签
    ///     （取**终端**：两段都成立、且与「执行过的 SQL」最贴近的那一页）；
    ///   · 切回 **Database 段** ⇒ 恢复上次选中（那次正是「历史」的话）。
    ///
    /// 为什么收成一个方法：`selectActivityItem` / `ensureActivitySelectionVisible` / 构造三处
    /// 都可能改段 —— 各写一段就是三份口径（本工程同族事故见 `L-143`）。
    func syncLowerPaneTabWithSegment() {
        guard !isHistoryPaneAvailable else {
            guard restoresHistoryTabOnReturnToDatabase else { return }
            restoresHistoryTabOnReturnToDatabase = false
            lowerPaneTab = .history
            return
        }
        guard lowerPaneTab == .history else { return }
        // **先落页签、后立标记**：`lowerPaneTab` 的 `didSet` 会把「非 Database 段 + 非历史」
        // 当成用户自己换了一枚而清掉标记 —— 顺序反过来就会当场把自己刚立的那一个清掉。
        lowerPaneTab = .terminal
        restoresHistoryTabOnReturnToDatabase = true
    }

    /// 清空当前下方面板页签对应的日志（Problem / Output 页签上的「清空」）。
    func clearLowerPaneLog(for tabID: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        switch lowerPaneTab {
        case .problem: tabs[index].problemLog = TabLog.cleared()
        case .output: tabs[index].outputLog = TabLog.cleared()
        // 「历史」页不是日志页（它读的是查询历史、清空走 `requestClearQueryHistory` 那条确认路）；
        // 「变更」页（`FR-STD-WS-VCS-001`）同理 —— 它的内容是 git 的输出，不是这个页签的日志。
        // 「回执」页也不吃这枚 trash —— 它的清空走自己那一页的 `clearReceipts`（口径分开：
        // 清日志不许顺手抹掉审计读数）。
        case .terminal, .debugConsole, .changes, .receipts, .history: break
        }
    }

    /// 把磁盘上的新正文同步进正开着的那个页签（`FR-AI-25` ⑤ 的界面半）。
    ///
    /// 判定是 Core 的纯函数（`AgentEditBufferPlan`）：开着且**没有未保存改动**才重载。
    /// 走既有的 `reloadTab(force: false)` —— 一份文件只有一个重载出口，不为撤销再写第二条。
    func syncEditorBuffer(path: String, root: URL) {
        guard let index = tabs.firstIndex(where: { $0.fileURL?.path == root.appendingPathComponent(path).path })
        else { return }
        let plan = AgentEditBufferPlan.action(hasOpenTab: true, isDirty: tabs[index].isDirty)
        guard plan == .reload else { return }
        reloadTab(at: index, force: false)
    }

    /// 打开调试面板；工作区里有文件时把「要调试的程序」预填成它（用户可改）。
    @MainActor
    func presentDebugPanel(tabs: WorkspaceTabsModel) {
        if debugSession.program.isEmpty, let path = tabs.selectedTab?.path {
            debugSession.program = path
        }
        isDebugPanelPresented = true
    }

    /// 把生成结果放进**新页签**的编辑器里（不覆盖用户正在写的内容，也不执行）。
    func openGeneratedSQLInNewTab(_ sql: String) {
        openSQLInNewTab(sql, status: L(.agentSQLNotExecuted))
    }

    /// 把生成的 SQL 放进**新页签**的编辑器：不覆盖用户正在写的内容，也不执行（FR-META-14）。
    func openSQLInNewTab(
        _ sql: String,
        status: String? = nil,
        execute: Bool = false,
        source: DatabaseObjectRef? = nil
    ) {
        newQueryTab()
        guard let tabID = selectedTabID else { return }
        updateSQL(sql, for: tabID)
        if let source, let index = tabs.firstIndex(where: { $0.id == tabID }) {
            tabs[index].sourceTable = source
        }
        statusMessage = status ?? L(.objectTreeOpenedInNewTab)
        // `execute: true` 只用于"用户刚刚在面板上确认过语句"的入口（浏览 / 计数）：
        // 语句在面板里已经**实时预览**过，且仍然走 Safe Mode 那一关。
        if execute {
            Task { await executeQuery(for: tabID) }
        }
    }

    /// 打开命令面板（`FR-EDIT-25`）。
    ///
    /// **词不在这里带来带去**（队列 `L-122` ⑤「词只留一份」）：面板的查询就是
    /// `globalSearchQuery` 那一份，⌘K 与标题栏搜索栏两个入口都只是「把面板打开」。
    /// 旧形状（`commandPaletteSeedQuery` + `presentCommandPalette(seed:)`）是同一份词存两处，
    /// 本片删掉的是**第二份**，不是功能。
    func presentCommandPalette() {
        isCommandPalettePresented = true
    }

    /// 执行命令面板选中的命令。
    ///
    /// 分派键是**稳定 id**（不是标题 —— 改文案就会把动作改没）。
    /// 每个分支都调**既有入口**，不复制一份逻辑：面板只是"另一个按钮"。
    func performPaletteCommand(_ id: String) {
        switch id {
        case "newQuery": newQueryTab()
        case "execute":
            guard let tabID = activeQueryTab?.id else { return }
            Task { await executeQuery(for: tabID) }
        case "stop":
            guard let tabID = activeQueryTab?.id else { return }
            Task { await cancelQuery(for: tabID) }
        case "check":
            guard let tabID = activeQueryTab?.id else { return }
            Task { await checkSyntax(for: tabID) }
        case "format": formatActiveQuery()
        case "executionPlan":
            guard let tabID = activeQueryTab?.id else { return }
            Task { await runExecutionPlan(for: tabID) }
        case "find": EditorCommandCenter.shared.send(.showFind, to: activeTabIDForEditor)
        case "replace": EditorCommandCenter.shared.send(.showReplace, to: activeTabIDForEditor)
        case "goToLine":
            // 面板里没有行号输入框：这里的正确行为是**把 ⌘L 的入口指给用户**，
            // 而不是随便跳到一个行号（那只会让人莫名其妙）。
            statusMessage = L(.commandGoToLineHint, AppShortcut.goToLine.display)
        case "exportCSV":
            guard let tabID = activeQueryTab?.id else { return }
            Task { await exportResult(for: tabID, format: .csv) }
        case "exportJSON":
            guard let tabID = activeQueryTab?.id else { return }
            Task { await exportResult(for: tabID, format: .json) }
        case "browseRows":
            // 面板的目标 = 对象树当前选中项（`isBrowseRowsCommandPresented` 的 sheet 读它），
            // 选中项不够格就由 `paletteTreeObject` 给出可读提示。
            guard paletteTreeObject(where: { ObjectTreeActions.isAvailable(.browseRows, for: $0.kind) }) != nil else { return }
            isBrowseRowsCommandPresented = true
        case "tableDDL":
            // 「查看 DDL」在对象树里**没有面板**：它就是"生成建表 / 视图定义语句进新页签"。
            // 所以这条命令直接走同一个既有入口，不摆一个假界面。
            guard let object = paletteTreeObject(where: { ObjectTreeActions.isAvailable(.viewDDL, for: $0.kind) }) else { return }
            Task { await performTreeAction(.viewDDL, on: object) }
        case "sessions":
            guard prepareObjectTreePanel() else { return }
            isSessionCommandPresented = true
        case "locks":
            guard prepareObjectTreePanel() else { return }
            isLockCommandPresented = true
        case "switchConnection": isConnectionSwitchPresented = true
        case "agentSQL":
            // 这里必须设 `isAgentSQLPresented` —— 界面订阅的是它（与「智能体」菜单同一个开关）。
            // 原来这里设的是一个名字很像的 `isAgentSQLCommandPresented`：两条命令因此
            // **设了一个没人看的标志位**，点了完全没反应。这是这一批命令的共同病根。
            isAgentSQLPresented = true
        case "syntheticData":
            // 合成数据只对**表**成立（视图不可写、序列没有列）—— 与对象树右键菜单同一条规则。
            guard paletteTreeObject(where: { $0.kind == .table }) != nil else { return }
            isSyntheticCommandPresented = true
        case "egressLog": isEgressLogPresented = true
        case "help": isShortcutHelpCommandPresented = true
        case "objectSearch": isObjectSearchPresented = true
        case "routineCandidates": isRoutineCandidatesPresented = true
        case "importData":
            // 与「浏览数据」不同：导入的目标表可以手输，所以**没有对象树选中项也照开**，
            // 只是少一个默认值（刚打开时把它设成选中的表，见面板的 `onAppear`）。
            isImportPresented = true
        case "backupRestore": isBackupRestorePresented = true
        case "connectionSettings": isConnectionSettingsPresented = true
        case "databaseStats": isDatabaseStatsPresented = true
        case "slowQuery": isSlowQueryPresented = true
        case "diagnoseQuery": openDiagnosis()
        case "maintenanceTasks": openMaintenance()
        case "mcpApprovals": openMCPApprovals()
        case "notes": openNotes()
        // **「笔记」菜单那几条**（`N-UI-4`）：菜单项与 ⌘K 面板走的是这同一个分派器 ——
        // 动作全部落在**既有入口**上，这里不新造行为。
        //
        // 每条都先过 `enterNotesAreaForNotesCommand()`：面板是**全局**的（不看当前活动面），
        // 人可能站在数据库面 / 工作区面点中它们 —— 那时只改笔记面的状态就等于「点了没反应」。
        case "newNote":
            guard enterNotesAreaForNotesCommand() else { return }
            beginNewNote()
        case "newNotebook":
            guard enterNotesAreaForNotesCommand() else { return }
            beginNewNotebook()
        // 快速捕获：**不必先进笔记面**（捕获的意义就是「在任何地方都能记」），
        // 所以这条不走 `enterNotesAreaForNotesCommand` —— 面自己浮出来。
        case "quickCapture":
            beginQuickCapture()
        // 「搜索范围」两档：改的就是笔记面那枚分段控件的状态（`notesSearchScope`）——
        // 菜单与控件是同一份状态的两个入口，不另存一份。
        case "noteSearchScopeCurrent":
            guard enterNotesAreaForNotesCommand() else { return }
            notesSearchScope = .current
        case "noteSearchScopeAll":
            guard enterNotesAreaForNotesCommand() else { return }
            notesSearchScope = .all
        // 「已收藏 / 全部笔记」：与左栏那两行**同一条入口**（`selectNotesScope`）。
        case "noteFavorites":
            guard enterNotesAreaForNotesCommand() else { return }
            selectNotesScope(.favorites)
        case "noteAllNotes":
            guard enterNotesAreaForNotesCommand() else { return }
            selectNotesScope(.all)
        // 导出与迁移（`FR-NTS-NOTE-EXPORT-001`）：单条笔记的导出 = 整库按同一套规则导出，
        // 不另造一条「只导当前选中」的路（契约 §15.3 判的是整份包能还原，不是选中集）。
        case "notesExportMarkdown":
            guard enterNotesAreaForNotesCommand() else { return }
            notesArchiveRequest = .export(.markdown)
        case "notesExportPlainText":
            guard enterNotesAreaForNotesCommand() else { return }
            notesArchiveRequest = .export(.plainText)
        case "notesExportBackup":
            guard enterNotesAreaForNotesCommand() else { return }
            notesArchiveRequest = .export(.package)
        case "notesImportBackup":
            guard enterNotesAreaForNotesCommand() else { return }
            notesArchiveRequest = .importPackage
        case "schemaDiff": isSchemaDiffPresented = true
        case "erDiagram": isERDiagramPresented = true
        case "serverObjects":
            // 与「数据库统计」同一模式：面板自己按 `selectedConnection` 取数；
            // 没连接时由面板显示 `AppError.notConnected` 的人话，而不是在这里静默不开。
            isServerObjectsPresented = true
        default:
            // 未知 id 不静默：说一句，免得"点了没反应"变成悬案。
            statusMessage = L(.commandPaletteNoMatch)
        }
    }

    /// 把当前页签存成一条任务定义：目标库取**当前库**，连接取这个页签的连接。
    ///
    /// - Returns: 失败时的可读原因（成功为 `nil`）—— 界面直接显示它，不再自己拼话术。
    @discardableResult
    func saveCurrentTabAsSQLTask(
        tabID: UUID,
        name: String,
        accessMode: SQLTaskDefinition.AccessMode,
        rowLimitText: String,
        requiresApproval: Bool
    ) async -> String? {
        guard let tab = tabs.first(where: { $0.id == tabID }) else {
            return L(.sqlTaskNoTab)
        }

        let limitText = rowLimitText.trimmingCharacters(in: .whitespacesAndNewlines)
        var rowLimit: Int?
        if !limitText.isEmpty {
            guard let value = Int(limitText) else { return L(.sqlTaskRowLimitInvalid) }
            rowLimit = value
        }

        let definition = SQLTaskDefinition(
            name: name,
            sql: tab.sql,
            connectionID: tab.connectionID ?? selectedConnectionID,
            connectionName: selectedConnection?.name,
            targetDatabase: (tab.database ?? selectedDatabase ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines),
            accessMode: accessMode,
            rowLimit: rowLimit,
            requiresApproval: requiresApproval
        )

        do {
            let saved = try await sqlTaskStore.save(definition)
            await loadSQLTasks()
            // 存完就绑上：用户刚写的这条定义，下一次执行的基准就是它。
            boundSQLTaskIDs[tabID] = saved.id
            statusMessage = L(.sqlTaskSavedStatus, saved.name)
            return nil
        } catch {
            let message = ErrorPresenter.message(for: error)
            errorMessage = message
            return message
        }
    }

    /// 开始监听（宿主设好工作区根之后调；**换工作区必须再调一次**）。
    ///
    /// 根没变就什么都不做（`FSEvents` 一条流足够）；根变了先把旧流停掉再挂新的 ——
    /// 否则监听还挂在旧根上：新工作区的外部改动收不到，旧根的改动反而照报。
    ///
    /// **每一步都留一行 `startup.log`**（2026-11-03）：真机上「监听到底起没起」以前完全不可观测 ——
    /// 起不来时界面没有任何症状（树不刷新 / 正文不重载和"没有改动"长得一模一样），
    /// 只能靠猜。现在从 `~/Library/Application Support/<产品>/startup.log` 读得到：
    /// 挂上了没有、挂在哪个根上、收到过几批什么路径。
    func startWorkspaceWatching(root: String) {
        guard watchedWorkspaceRoot != root else {
            StartupLog.write("工作区监听：根未变，保持 root=\(root)")
            return
        }
        if watchedWorkspaceRoot != nil {
            workspaceWatcher?.stop()
            workspaceWatcher = nil
            // 旧工作区的「磁盘已变」标记对新工作区没有意义
            diskChangedTabIDs.removeAll()
            StartupLog.write("工作区监听：换根，旧流已停")
        }
        let watcher = WorkspaceFileWatcher()
        workspaceWatcher = watcher
        let started = watcher.start(root: root) { [weak self] paths in
            Task { @MainActor in self?.handleDiskChanges(paths) }
        }
        // **只在流真的起来之后才记根**：先记后起（旧写法）在建流失败的那一刻就把
        // `guard watchedWorkspaceRoot != root` 变成永远命中 —— 之后再怎么调都直接 return，
        // 「监听永远没起」这件事就彻底静默了。
        watchedWorkspaceRoot = started ? root : nil
        StartupLog.write(
            started ? "工作区监听：已挂上 root=\(root)"
                    : "工作区监听：**起不来**（FSEventStreamCreate / Start 失败）root=\(root)"
        )
    }

    func stopWorkspaceWatching() {
        if watchedWorkspaceRoot != nil || workspaceWatcher != nil {
            StartupLog.write("工作区监听：停（root=\(watchedWorkspaceRoot ?? "-")）")
        }
        workspaceWatcher?.stop()
        workspaceWatcher = nil
        watchedWorkspaceRoot = nil
    }

    /// 打开系统面板选择 SQL / 文本文件，内容载入新页签（默认不绑定连接）。
    func openFileFromPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = Self.textContentTypes
        panel.message = L(.toolbarOpenFileHelp)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openFile(at: url)
    }

    /// 关闭页签（详设 `T-4.4-07` / `T-4.4-08`）：**不再静默 return** ——
    /// 执行中与「只剩一个」都给出理由；有未保存改动时挂起待确认，确认后先落快照再关。
    @discardableResult
    func closeTab(_ tabID: UUID) -> TabCloseDecision {
        guard let tab = tabs.first(where: { $0.id == tabID }) else { return .close }
        let decision = TabClosePolicy.decide(
            isExecuting: tab.isExecuting,
            isDirty: tab.isDirty,
            tabCount: tabs.count
        )
        switch decision {
        case .refuseLastTab:
            statusMessage = L(.tabCloseRefusedLastTab)
        case .refuseExecuting:
            statusMessage = L(.tabCloseRefusedExecuting)
        case .needsConfirmation:
            pendingCloseTabID = tabID
            statusMessage = L(.tabCloseConfirmUnsaved)
        case .close:
            performCloseTab(tabID)
        }
        return decision
    }

    /// 未保存关闭被确认后调用：**先落快照，再关**（快照可在内存里找回）。
    func confirmClosePendingTab() {
        guard let tabID = pendingCloseTabID else { return }
        pendingCloseTabID = nil
        if let tab = tabs.first(where: { $0.id == tabID }) {
            closedTabSnapshots.push(
                ClosedTabSnapshot(id: tab.id, title: tab.title, sql: tab.sql)
            )
        }
        performCloseTab(tabID)
    }

    func performCloseTab(_ tabID: UUID) {
        // **提交点**（队列 `L-148`）：关页签前把编辑器缓冲里的草稿写回权威副本 ——
        // 否则"页签内容"在关闭这一刻就丢了最后一段编辑（保存/持久化读的是权威副本）。
        commitEditorDraft(for: tabID)
        EditorCommandCenter.shared.forgetSelection(tabID: tabID)
        tabs.removeAll { $0.id == tabID }
        // 页签没了，绑定也该跟着没：留着的 id 会让「同一 tabID」在重建后莫名其妙地重新绑上旧任务。
        boundSQLTaskIDs[tabID] = nil
        if selectedTabID == tabID {
            selectedTabID = tabs.last?.id
        }
    }

    /// 事务命令的统一执行路径：**先由状态机判定能不能做**，再发命令，再按结果更新界面。
    func performTransactionCommand(
        for tabID: UUID,
        _ decide: (inout TransactionSession) -> TransactionAction
    ) async {
        guard let tab = tabs.first(where: { $0.id == tabID }),
              let key = transactionKey(for: tab),
              let configuration = connections.first(where: { $0.id == key.connectionID }) else { return }

        var session = transactionSessions[key] ?? TransactionSession()
        let action = decide(&session)
        switch action {
        case .refuse(let refusal):
            statusMessage = transactionRefusalMessage(refusal)
            return
        case .commit, .rollback:
            // 先把状态落到内存，再发命令：命令失败时会改写回去。
            transactionSessions[key] = session
            do {
                let service = try await ensureService(for: configuration, database: key.database)
                if case .commit = action {
                    try await service.commit()
                    statusMessage = L(.transactionCommitted)
                } else {
                    try await service.rollback()
                    statusMessage = L(.transactionRolledBack)
                }
            } catch {
                // 命令没成功：状态退回「事务已结束」，别让界面显示「已提交」而库里其实没有。
                session.serverCommandFailed()
                transactionSessions[key] = session
                errorMessage = ErrorPresenter.message(for: error)
            }
        case .begin, .nothing:
            transactionSessions[key] = session
        }
    }

    @discardableResult
    func updateTab(_ tabID: UUID, _ body: (inout QueryTab) -> Void) -> Bool {
        guard let index = tabs.firstIndex(where: { $0.id == tabID }) else { return false }
        body(&tabs[index])
        return true
    }

    /// 把一条笔记装进编辑器的**内容**（标题 / 正文 / 标签 + 正在编辑的 id）——**不动模式**。
    /// 模式由三个入口各自定（单击 ⇒ `.preview`；「改」/「新建」⇒ `.edit`），见 `NoteEditorMode`。
    ///
    /// **优先用「刚落库、还没反映到 `notes` 里的那一份」**（片 `N2-4`）：自动保存是异步的，
    /// 而「点走再点回来」是同步的两下 —— 在写完 `reloadNotes()` 之前读到的是库里**写之前**的那一份，
    /// 用户会看到自己刚敲的字没了。`pendingNoteSnapshot` 就是补这个窗口期的（写完即清）。
    func loadEditorContent(_ note: Note) {
        if let pending = pendingNoteSnapshot, pending.id == note.id {
            setNoteEditorContent(
                id: note.id, title: pending.title, spans: pending.spans, tags: pending.tags
            )
            return
        }
        // 先按正文投影（`parseInline` —— 与装进编辑面**同一个函数**）垫上，紧接着从库里把权威源
        // 读回来换掉（`loadEditorSpans`）：`Note.body` 只是 `spans` 的投影，下划线 / 底色 / 块级
        // 这些 Markdown 表达不了的东西**只在 `spans` 列里**（片 `WY-2a`）。
        setNoteEditorContent(
            id: note.id,
            title: note.title,
            spans: NoteBodyProjection.parseInline(note.body),
            tags: note.tags.joined(separator: " ")
        )
        loadEditorSpans(id: note.id)
    }

    /// 把库里那一条的**正文权威源**（`spans`）读回来重挂在编辑面上（片 `WY-2a`）。
    ///
    /// 为什么要有这一跳：`body` 只是 `spans` 的**单向投影** —— 下划线 / 荧光底色 / 块级三枚
    /// （勾选框 / 有序 / 无序）在 Markdown 里**没有形状**。不读回来的话，「打开一条带下划线的笔记、
    /// 再保存一次」会按投影重新解析、把这几个字段**静默抹掉**（那正是 `WY-1b1` 头注释登记的
    /// 过渡期边界，本片收口它）。
    ///
    /// 两条守卫**在读数回来那一刻**再判（不是发起时判）：
    ///   · 编辑器**还停在**这一条上（用户可能已经点去别的笔记 ⇒ 迟到的读数属于上一条）；
    ///   · 用户**还没动手改**（`noteEditorDirty` ⇒ 迟到的读数不许盖掉刚敲的字）。
    func loadEditorSpans(id: UUID) {
        noteSpansLoadTask?.cancel()
        noteSpansLoadTask = Task { [weak self] in
            guard let self else { return }
            let spans = await self.readNoteSpans(id: id)
            guard !Task.isCancelled, let spans else { return }
            self.applyLoadedSpans(spans, id: id)
        }
    }

    /// **写库用的正文权威源**（编辑面那一棵 span 树）。
    ///
    /// 两条路（判据是**投影一致**，不是「哪一边非空」）：
    ///   · **编辑面在场**（常态）：它每敲一次就把整棵树与正文**一起**回推
    ///     （`NotesRichTextEditor.Coordinator.textDidChange`）⇒ 这一棵的投影**恒等于**当前正文，
    ///     直接用它（下划线 / 底色 / 块级只有它带得住）。
    ///   · **编辑面不在场 / 这一棵已经过期**（纯数据入口、判据直接灌正文，或正文被单独改过而树没跟上）：
    ///     按**与装进编辑面同一个函数**（`NoteBodyProjection.parseInline`，Markdown 行内解析的唯一出处）
    ///     从当前正文投影一份 —— 既不凭空写一条空正文，也不是另起一套解析。
    ///     **过期那一档必须由正文说了算**：`noteEditorSpans` 是装笔记时按投影垫上的，正文改了它并不会
    ///     自己变（它没有 `didSet`），拿它当权威源就会把**刚敲的字**整段写回去。
    func editorSpansForSave() -> [NoteSpan] {
        if !noteEditorSpans.isEmpty,
           NoteBodyProjection.markdown(from: noteEditorSpans) == noteEditorBody {
            return noteEditorSpans
        }
        return NoteBodyProjection.parseInline(noteEditorBody)
    }

    /// 把建议的 SQL 放进编辑器（**不执行**：执行仍然走用户自己那一步与那道审批闸门）。
    func putDiagnosisSQLInEditor(_ sql: String) {
        guard let tab = selectedTab else { return }
        if let index = tabs.firstIndex(where: { $0.id == tab.id }) {
            tabs[index].sql = sql
            statusMessage = L(.diagnosisInserted)
        }
    }
}

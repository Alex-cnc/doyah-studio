import Foundation
import DoyahCore

// MARK: - 工作区族 · 命令面板（FR-EDIT-25）

extension WorkspaceFeature {

    /// 打开命令面板（`FR-EDIT-25`）。
    ///
    /// **词不在这里带来带去**（队列 `L-122` ⑤「词只留一份」）：面板的查询就是
    /// `globalSearchQuery` 那一份，⌘K 与标题栏搜索栏两个入口都只是「把面板打开」。
    /// 旧形状（`commandPaletteSeedQuery` + `presentCommandPalette(seed:)`）是同一份词存两处，
    /// 本片删掉的是**第二份**，不是功能。
    public func presentCommandPalette() {
        isCommandPalettePresented = true
    }

    /// 执行命令面板选中的命令。
    ///
    /// 分派键是**稳定 id**（不是标题 —— 改文案就会把动作改没）。
    /// 每个分支都调**既有入口**，不复制一份逻辑：面板只是"另一个按钮"。
    public func performPaletteCommand(_ id: String) {
        switch id {
        case "newQuery": host?.newQueryTab()
        case "execute":
            guard let tabID = activeQueryTab?.id else { return }
            Task { await host?.runQuery(for: tabID) }
        case "stop":
            guard let tabID = activeQueryTab?.id else { return }
            Task { await host?.cancelQuery(for: tabID) }
        case "check":
            guard let tabID = activeQueryTab?.id else { return }
            Task { await host?.checkSyntax(for: tabID) }
        case "format": host?.formatActiveQuery()
        case "executionPlan":
            guard let tabID = activeQueryTab?.id else { return }
            Task { await host?.runExecutionPlan(for: tabID) }
        case "find": host?.showEditorFind(tabID: activeTabIDForEditor)
        case "replace": host?.showEditorReplace(tabID: activeTabIDForEditor)
        case "goToLine":
            // 面板里没有行号输入框：这里的正确行为是**把 ⌘L 的入口指给用户**，
            // 而不是随便跳到一个行号（那只会让人莫名其妙）。
            reportStatus(L(.commandGoToLineHint, host?.goToLineShortcutDisplay ?? ""))
        case "exportCSV":
            guard let tabID = activeQueryTab?.id else { return }
            Task { await host?.exportResultForPalette(for: tabID, format: .csv) }
        case "exportJSON":
            guard let tabID = activeQueryTab?.id else { return }
            Task { await host?.exportResultForPalette(for: tabID, format: .json) }
        case "browseRows":
            // 面板的目标 = 对象树当前选中项（`isBrowseRowsCommandPresented` 的 sheet 读它），
            // 选中项不够格就由 `paletteTreeObject` 给出可读提示。
            guard host?.paletteTreeObject(where: { ObjectTreeActions.isAvailable(.browseRows, for: $0.kind) }) != nil else { return }
            isBrowseRowsCommandPresented = true
        case "tableDDL":
            // 「查看 DDL」在对象树里**没有面板**：它就是"生成建表 / 视图定义语句进新页签"。
            // 所以这条命令直接走同一个既有入口，不摆一个假界面。
            guard let object = host?.paletteTreeObject(where: { ObjectTreeActions.isAvailable(.viewDDL, for: $0.kind) }) else { return }
            Task { await host?.performTreeAction(.viewDDL, on: object) }
        case "sessions":
            guard host?.prepareObjectTreePanel() == true else { return }
            isSessionCommandPresented = true
        case "locks":
            guard host?.prepareObjectTreePanel() == true else { return }
            isLockCommandPresented = true
        case "switchConnection": isConnectionSwitchPresented = true
        case "agentSQL":
            // 这里必须设 `isAgentSQLPresented` —— 界面订阅的是它（与「智能体」菜单同一个开关）。
            // 原来这里设的是一个名字很像的 `isAgentSQLCommandPresented`：两条命令因此
            // **设了一个没人看的标志位**，点了完全没反应。这是这一批命令的共同病根。
            isAgentSQLPresented = true
        case "syntheticData":
            // 合成数据只对**表**成立（视图不可写、序列没有列）—— 与对象树右键菜单同一条规则。
            guard host?.paletteTreeObject(where: { $0.kind == .table }) != nil else { return }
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
        case "diagnoseQuery": host?.openDiagnosis()
        case "maintenanceTasks": host?.openMaintenance()
        case "mcpApprovals": host?.openMCPApprovals()
        case "notes": host?.openNotes()
        // **「笔记」菜单那几条**（`N-UI-4`）：菜单项与 ⌘K 面板走的是这同一个分派器 ——
        // 动作全部落在**既有入口**上，这里不新造行为。
        //
        // 每条都先过 `enterNotesAreaForNotesCommand()`：面板是**全局**的（不看当前活动面），
        // 人可能站在数据库面 / 工作区面点中它们 —— 那时只改笔记面的状态就等于「点了没反应」。
        case "newNote":
            guard host?.enterNotesAreaForNotesCommand() == true else { return }
            host?.beginNewNote()
        case "newNotebook":
            guard host?.enterNotesAreaForNotesCommand() == true else { return }
            host?.beginNewNotebook(inShelf: nil)
        // 快速捕获：**不必先进笔记面**（捕获的意义就是「在任何地方都能记」），
        // 所以这条不走 `enterNotesAreaForNotesCommand` —— 面自己浮出来。
        case "quickCapture":
            host?.beginQuickCapture()
        // 「搜索范围」两档：改的就是笔记面那枚分段控件的状态（`notesSearchScope`）——
        // 菜单与控件是同一份状态的两个入口，不另存一份。
        case "noteSearchScopeCurrent":
            guard host?.enterNotesAreaForNotesCommand() == true else { return }
            notesSearchScope = .current
        case "noteSearchScopeAll":
            guard host?.enterNotesAreaForNotesCommand() == true else { return }
            notesSearchScope = .all
        // 「已收藏 / 全部笔记」：与左栏那两行**同一条入口**（`selectNotesScope`）。
        case "noteFavorites":
            guard host?.enterNotesAreaForNotesCommand() == true else { return }
            host?.selectNotesScope(.favorites)
        case "noteAllNotes":
            guard host?.enterNotesAreaForNotesCommand() == true else { return }
            host?.selectNotesScope(.all)
        // 导出与迁移（`FR-NTS-NOTE-EXPORT-001`）：单条笔记的导出 = 整库按同一套规则导出，
        // 不另造一条「只导当前选中」的路（契约 §15.3 判的是整份包能还原，不是选中集）。
        case "notesExportMarkdown":
            guard host?.enterNotesAreaForNotesCommand() == true else { return }
            notesArchiveRequest = .export(.markdown)
        case "notesExportPlainText":
            guard host?.enterNotesAreaForNotesCommand() == true else { return }
            notesArchiveRequest = .export(.plainText)
        case "notesExportBackup":
            guard host?.enterNotesAreaForNotesCommand() == true else { return }
            notesArchiveRequest = .export(.package)
        case "notesImportBackup":
            guard host?.enterNotesAreaForNotesCommand() == true else { return }
            notesArchiveRequest = .importPackage
        // 从云端全量还原（`FR-NTS-NOTE-SYNC-001` 判据 ⑥）：进笔记面后由宿主动手（它才拿得到云同步服务与笔记库）。
        case "notesRestoreCloud":
            guard host?.enterNotesAreaForNotesCommand() == true else { return }
            host?.requestCloudRestore()
        case "schemaDiff": isSchemaDiffPresented = true
        case "erDiagram": isERDiagramPresented = true
        case "serverObjects":
            // 与「数据库统计」同一模式：面板自己按 `selectedConnection` 取数；
            // 没连接时由面板显示 `AppError.notConnected` 的人话，而不是在这里静默不开。
            isServerObjectsPresented = true
        default:
            // 未知 id 不静默：说一句，免得"点了没反应"变成悬案。
            reportStatus(L(.commandPaletteNoMatch))
        }
    }
}

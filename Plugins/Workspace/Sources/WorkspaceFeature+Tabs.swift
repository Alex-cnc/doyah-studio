import AppKit
import Foundation
import UniformTypeIdentifiers
import DoyahCore

// MARK: - 工作区族 · 页签 / 编辑器 / 文件

extension WorkspaceFeature {

    /// 打开 / 保存 SQL 与文本文件时的内容类型（宿主 `AppState.textContentTypes` 的出处）。
    public static var textContentTypes: [UTType] {
        var types: [UTType] = [.plainText, .text, .sourceCode]
        if let sql = UTType(filenameExtension: "sql") {
            types.insert(sql, at: 0)
        }
        return types
    }

    /// **提交点**：把编辑器缓冲里的草稿写回权威副本。
    ///
    /// 读 `tab.sql` 的入口（执行、保存、关闭、切页签）都要先调它，否则会读到旧 SQL ——
    /// 这是 `L-148` 这条修法**唯一**需要小心的地方。
    public func commitEditorDraft(for tabID: UUID) {
        guard let draft = host?.takeEditorDraft(for: tabID) else { return }
        host?.updateSQL(draft, for: tabID)
    }

    /// 把一句人话写进**页签的**状态（下方面板 Output 页签会显示它）。
    ///
    /// 为什么不用 `AppState.statusMessage`（全局那个）：目前**没有任何视图读它** ——
    /// 写进去等于没写。页签的 `statusMessage` 有 `didSet`，会追加进 Output 日志，
    /// 那才是用户看得见的交代（导出的进度与去向就写在那里）。
    public func reportTabStatus(_ message: String, for tabID: UUID) {
        _ = updateTab(tabID) { $0.statusMessage = message }
    }

    /// **段切换时的页签口径**（`FR-EDIT-10` 段条件那一句）—— 唯一一处：
    ///   · 切到**非 Database 段** ⇒ 「历史」页签隐藏；若正选中它 ⇒ 自动切到该段可用页签
    ///     （取**终端**：两段都成立、且与「执行过的 SQL」最贴近的那一页）；
    ///   · 切回 **Database 段** ⇒ 恢复上次选中（那次正是「历史」的话）。
    ///
    /// 为什么收成一个方法：`selectActivityItem` / `ensureActivitySelectionVisible` / 构造三处
    /// 都可能改段 —— 各写一段就是三份口径（本工程同族事故见 `L-143`）。
    public func syncLowerPaneTabWithSegment() {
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
    public func clearLowerPaneLog(for tabID: UUID) {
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
    public func syncEditorBuffer(path: String, root: URL) {
        guard let index = tabs.firstIndex(where: { $0.fileURL?.path == root.appendingPathComponent(path).path })
        else { return }
        let plan = AgentEditBufferPlan.action(hasOpenTab: true, isDirty: tabs[index].isDirty)
        guard plan == .reload else { return }
        host?.reloadTab(at: index, force: false)
    }

    /// 把生成结果放进**新页签**的编辑器里（不覆盖用户正在写的内容，也不执行）。
    public func openGeneratedSQLInNewTab(_ sql: String) {
        openSQLInNewTab(sql, status: L(.agentSQLNotExecuted))
    }

    /// 把生成的 SQL 放进**新页签**的编辑器：不覆盖用户正在写的内容，也不执行（FR-META-14）。
    public func openSQLInNewTab(
        _ sql: String,
        status: String? = nil,
        execute: Bool = false,
        source: DatabaseObjectRef? = nil
    ) {
        host?.newQueryTab()
        guard let tabID = selectedTabID else { return }
        host?.updateSQL(sql, for: tabID)
        if let source, let index = tabs.firstIndex(where: { $0.id == tabID }) {
            tabs[index].sourceTable = source
        }
        reportStatus(status ?? L(.objectTreeOpenedInNewTab))
        // `execute: true` 只用于"用户刚刚在面板上确认过语句"的入口（浏览 / 计数）：
        // 语句在面板里已经**实时预览**过，且仍然走 Safe Mode 那一关。
        if execute {
            Task { await host?.runQuery(for: tabID) }
        }
    }

    /// 打开系统面板选择 SQL / 文本文件，内容载入新页签（默认不绑定连接）。
    public func openFileFromPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = Self.textContentTypes
        panel.message = L(.toolbarOpenFileHelp)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        host?.openFile(at: url)
    }

    /// 关闭页签（详设 `T-4.4-07` / `T-4.4-08`）：**不再静默 return** ——
    /// 执行中与「只剩一个」都给出理由；有未保存改动时挂起待确认，确认后先落快照再关。
    @discardableResult
    public func closeTab(_ tabID: UUID) -> TabCloseDecision {
        guard let tab = tabs.first(where: { $0.id == tabID }) else { return .close }
        let decision = TabClosePolicy.decide(
            isExecuting: tab.isExecuting,
            isDirty: tab.isDirty,
            tabCount: tabs.count
        )
        switch decision {
        case .refuseLastTab:
            reportStatus(L(.tabCloseRefusedLastTab))
        case .refuseExecuting:
            reportStatus(L(.tabCloseRefusedExecuting))
        case .needsConfirmation:
            pendingCloseTabID = tabID
            reportStatus(L(.tabCloseConfirmUnsaved))
        case .close:
            performCloseTab(tabID)
        }
        return decision
    }

    /// 未保存关闭被确认后调用：**先落快照，再关**（快照可在内存里找回）。
    public func confirmClosePendingTab() {
        guard let tabID = pendingCloseTabID else { return }
        pendingCloseTabID = nil
        if let tab = tabs.first(where: { $0.id == tabID }) {
            closedTabSnapshots.push(
                ClosedTabSnapshot(id: tab.id, title: tab.title, sql: tab.sql)
            )
        }
        performCloseTab(tabID)
    }

    public func performCloseTab(_ tabID: UUID) {
        // **提交点**（队列 `L-148`）：关页签前把编辑器缓冲里的草稿写回权威副本 ——
        // 否则"页签内容"在关闭这一刻就丢了最后一段编辑（保存/持久化读的是权威副本）。
        commitEditorDraft(for: tabID)
        host?.forgetEditorSelection(tabID: tabID)
        tabs.removeAll { $0.id == tabID }
        // 页签没了，绑定也该跟着没：留着的 id 会让「同一 tabID」在重建后莫名其妙地重新绑上旧任务。
        boundSQLTaskIDs[tabID] = nil
        if selectedTabID == tabID {
            selectedTabID = tabs.last?.id
        }
    }

    @discardableResult
    public func updateTab(_ tabID: UUID, _ body: (inout QueryTab) -> Void) -> Bool {
        guard let index = tabs.firstIndex(where: { $0.id == tabID }) else { return false }
        body(&tabs[index])
        return true
    }

    /// 把建议的 SQL 放进编辑器（**不执行**：执行仍然走用户自己那一步与那道审批闸门）。
    public func putDiagnosisSQLInEditor(_ sql: String) {
        guard let tab = selectedTab else { return }
        if let index = tabs.firstIndex(where: { $0.id == tab.id }) {
            tabs[index].sql = sql
            reportStatus(L(.diagnosisInserted))
        }
    }
}

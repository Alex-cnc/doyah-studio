import AppKit
import Combine
import Foundation
import SwiftUI
import UniformTypeIdentifiers
import DoyahCore
import DoyahPlatform
import DoyahWorkspaceCore

// MARK: - 工作区（宿主侧的转发与装配）
//
// 状态与操作**已经搬进 `DoyahWorkspaceCore.WorkspaceFeature`**：工作区独占的 20 个面板开合开关
// 与 8 格带发布属性的状态（页签 / 选中 / 事务 / 下方面板）+ 2 格非发布属性状态由它声明，
// 18 个操作由它实现（源码在 `Plugins/Workspace/Sources/`，按「页签 / 命令面板 / 事务 / 任务定义」
// 四个文件分开）。本文件只剩四样东西：
//   ① 转发：让全仓调用点先不用改（`tabs` / `selectedTabID` / `closeTab(_:)` / `presentCommandPalette()` / …）；
//   ② 装配：把宿主能力按 `WorkspaceHost` 那张表递给它；
//   ③ 二十枚 `bindingXxx` 反投影（视图里 `$appState.xxx` 的 `$` 投影搬不走）；
//   ④ 六条**不归工作区状态**的宿主实现（`presentDebugPanel(tabs:)` / 工作区文件监听开停 /
//      笔记编辑器的三条装载入口）—— 它们拿的是 App target 的类型或归笔记族。
//
// 为什么先转发而不是一次改到位：`performPaletteCommand` 38 处、`updateTab` 15 处、
// `openSQLInNewTab` 13 处、`startWorkspaceWatching` 13 处，分布在视图 / 探针 / 判据里 ——
// 一次全改会与「状态归属」这一件事绑在同一笔提交里，红了分不清是搬家错还是改名错。
// 下一批专门做改名（`appState.tabs` ⇒ `appState.workspaceFeature.tabs` + 视图改
// `@EnvironmentObject`），改完这些转发一并删掉。
//
// **`bindingXxx` 二十枚**：这一族有二十处视图走 `$appState.isXxxPresented`（`$` 投影搬不走）：
//   · `MainWindow` 十六张 sheet（命令面板 / 连接设置 / 数据库统计 / 慢查询 / Schema 对比 /
//     ER 图 / 服务器级对象 / 自然语言 SQL / 外发日志 / 快捷键帮助 / 切换连接 / 对象搜索 /
//     例行候选 / 备份恢复 / 导入）
//   · `WorkspaceAreaView` 的调试面板
//   · `ConnectionListView` 四张 sheet（浏览数据 / 合成数据 / 会话 / 锁）
extension AppState {

    // MARK: - 状态转发（A 类 · 面板开合开关；读 / 写都落到插件那一份，宿主不再另存）

    /// 「自然语言 → SQL」面板的呈现开关。
    var isAgentSQLPresented: Bool {
        get { workspaceFeature.isAgentSQLPresented }
        set { workspaceFeature.isAgentSQLPresented = newValue }
    }

    /// 备份 / 恢复面板是否呈现。
    var isBackupRestorePresented: Bool {
        get { workspaceFeature.isBackupRestorePresented }
        set { workspaceFeature.isBackupRestorePresented = newValue }
    }

    /// 「浏览数据」命令面板的呈现开关。
    var isBrowseRowsCommandPresented: Bool {
        get { workspaceFeature.isBrowseRowsCommandPresented }
        set { workspaceFeature.isBrowseRowsCommandPresented = newValue }
    }

    /// 命令面板的呈现开关。
    var isCommandPalettePresented: Bool {
        get { workspaceFeature.isCommandPalettePresented }
        set { workspaceFeature.isCommandPalettePresented = newValue }
    }

    /// 「连接设置」面板的呈现开关。
    var isConnectionSettingsPresented: Bool {
        get { workspaceFeature.isConnectionSettingsPresented }
        set { workspaceFeature.isConnectionSettingsPresented = newValue }
    }

    /// 切换连接 sheet 的呈现开关。
    var isConnectionSwitchPresented: Bool {
        get { workspaceFeature.isConnectionSwitchPresented }
        set { workspaceFeature.isConnectionSwitchPresented = newValue }
    }

    /// 「数据库统计」面板的呈现开关。
    var isDatabaseStatsPresented: Bool {
        get { workspaceFeature.isDatabaseStatsPresented }
        set { workspaceFeature.isDatabaseStatsPresented = newValue }
    }

    /// 调试面板是否呈现。
    var isDebugPanelPresented: Bool {
        get { workspaceFeature.isDebugPanelPresented }
        set { workspaceFeature.isDebugPanelPresented = newValue }
    }

    /// ER 图面板的呈现开关。
    var isERDiagramPresented: Bool {
        get { workspaceFeature.isERDiagramPresented }
        set { workspaceFeature.isERDiagramPresented = newValue }
    }

    /// 统一外发日志面板的呈现开关。
    var isEgressLogPresented: Bool {
        get { workspaceFeature.isEgressLogPresented }
        set { workspaceFeature.isEgressLogPresented = newValue }
    }

    /// 导入面板是否呈现。
    var isImportPresented: Bool {
        get { workspaceFeature.isImportPresented }
        set { workspaceFeature.isImportPresented = newValue }
    }

    /// 锁命令面板的呈现开关。
    var isLockCommandPresented: Bool {
        get { workspaceFeature.isLockCommandPresented }
        set { workspaceFeature.isLockCommandPresented = newValue }
    }

    /// 全库对象搜索面板的呈现开关。
    var isObjectSearchPresented: Bool {
        get { workspaceFeature.isObjectSearchPresented }
        set { workspaceFeature.isObjectSearchPresented = newValue }
    }

    /// 例行候选面板的呈现开关。
    var isRoutineCandidatesPresented: Bool {
        get { workspaceFeature.isRoutineCandidatesPresented }
        set { workspaceFeature.isRoutineCandidatesPresented = newValue }
    }

    /// 「Schema 对比与同步」面板的呈现开关。
    var isSchemaDiffPresented: Bool {
        get { workspaceFeature.isSchemaDiffPresented }
        set { workspaceFeature.isSchemaDiffPresented = newValue }
    }

    /// 「服务器级对象」面板的呈现开关。
    var isServerObjectsPresented: Bool {
        get { workspaceFeature.isServerObjectsPresented }
        set { workspaceFeature.isServerObjectsPresented = newValue }
    }

    /// 会话命令面板的呈现开关。
    var isSessionCommandPresented: Bool {
        get { workspaceFeature.isSessionCommandPresented }
        set { workspaceFeature.isSessionCommandPresented = newValue }
    }

    /// 快捷键帮助的呈现开关。
    var isShortcutHelpCommandPresented: Bool {
        get { workspaceFeature.isShortcutHelpCommandPresented }
        set { workspaceFeature.isShortcutHelpCommandPresented = newValue }
    }

    /// 「慢查询排行」面板的呈现开关。
    var isSlowQueryPresented: Bool {
        get { workspaceFeature.isSlowQueryPresented }
        set { workspaceFeature.isSlowQueryPresented = newValue }
    }

    /// 合成数据命令面板的呈现开关。
    var isSyntheticCommandPresented: Bool {
        get { workspaceFeature.isSyntheticCommandPresented }
        set { workspaceFeature.isSyntheticCommandPresented = newValue }
    }

    // MARK: - 状态转发（B 类 · 页签 / 选中 / 事务 / 下方面板）

    /// 查询页签。
    var tabs: [QueryTab] {
        get { workspaceFeature.tabs }
        set { workspaceFeature.tabs = newValue }
    }

    /// 当前选中的页签 id。
    var selectedTabID: UUID? {
        get { workspaceFeature.selectedTabID }
        set { workspaceFeature.selectedTabID = newValue }
    }

    /// 当前查询目标数据库（上下文栏选择）。
    var selectedDatabase: String? {
        get { workspaceFeature.selectedDatabase }
        set { workspaceFeature.selectedDatabase = newValue }
    }

    /// 每个页签当前绑定的任务（tabID → 任务 id）。
    var boundSQLTaskIDs: [UUID: UUID] {
        get { workspaceFeature.boundSQLTaskIDs }
        set { workspaceFeature.boundSQLTaskIDs = newValue }
    }

    /// 未保存关闭的待确认页签。
    var pendingCloseTabID: UUID? {
        get { workspaceFeature.pendingCloseTabID }
        set { workspaceFeature.pendingCloseTabID = newValue }
    }

    /// 已确认关闭的页签快照（内存，有界）。
    var closedTabSnapshots: ClosedTabSnapshotStore {
        get { workspaceFeature.closedTabSnapshots }
        set { workspaceFeature.closedTabSnapshots = newValue }
    }

    /// 事务上下文：按「连接 + 数据库」归属。
    var transactionSessions: [ServiceKey: TransactionSession] {
        get { workspaceFeature.transactionSessions }
        set { workspaceFeature.transactionSessions = newValue }
    }

    /// 当前选中的下方面板页签。
    var lowerPaneTab: LowerPaneTab {
        get { workspaceFeature.lowerPaneTab }
        set { workspaceFeature.lowerPaneTab = newValue }
    }

    /// 切段前「历史」是不是正被选中（内存里，不落盘）。
    var restoresHistoryTabOnReturnToDatabase: Bool {
        get { workspaceFeature.restoresHistoryTabOnReturnToDatabase }
        set { workspaceFeature.restoresHistoryTabOnReturnToDatabase = newValue }
    }

    /// 当前选中的查询页签。
    var selectedTab: QueryTab? { workspaceFeature.selectedTab }

    /// 当前要作用的那个页签（选中项；选中项不在了就退回最后一个）。
    var activeQueryTab: QueryTab? { workspaceFeature.activeQueryTab }

    /// 编辑器命令该作用在哪个页签上。
    var activeTabIDForEditor: UUID { workspaceFeature.activeTabIDForEditor }

    /// 「历史」页签本档可见吗（仅 Database 客户端段）。
    var isHistoryPaneAvailable: Bool { workspaceFeature.isHistoryPaneAvailable }

    // MARK: - 视图绑定（`$` 投影只有这二十处）

    var bindingIsAgentSQLPresented: Binding<Bool> { binding(\.isAgentSQLPresented) }
    var bindingIsBackupRestorePresented: Binding<Bool> { binding(\.isBackupRestorePresented) }
    var bindingIsBrowseRowsCommandPresented: Binding<Bool> { binding(\.isBrowseRowsCommandPresented) }
    var bindingIsCommandPalettePresented: Binding<Bool> { binding(\.isCommandPalettePresented) }
    var bindingIsConnectionSettingsPresented: Binding<Bool> { binding(\.isConnectionSettingsPresented) }
    var bindingIsConnectionSwitchPresented: Binding<Bool> { binding(\.isConnectionSwitchPresented) }
    var bindingIsDatabaseStatsPresented: Binding<Bool> { binding(\.isDatabaseStatsPresented) }
    var bindingIsDebugPanelPresented: Binding<Bool> { binding(\.isDebugPanelPresented) }
    var bindingIsERDiagramPresented: Binding<Bool> { binding(\.isERDiagramPresented) }
    var bindingIsEgressLogPresented: Binding<Bool> { binding(\.isEgressLogPresented) }
    var bindingIsImportPresented: Binding<Bool> { binding(\.isImportPresented) }
    var bindingIsLockCommandPresented: Binding<Bool> { binding(\.isLockCommandPresented) }
    var bindingIsObjectSearchPresented: Binding<Bool> { binding(\.isObjectSearchPresented) }
    var bindingIsRoutineCandidatesPresented: Binding<Bool> { binding(\.isRoutineCandidatesPresented) }
    var bindingIsSchemaDiffPresented: Binding<Bool> { binding(\.isSchemaDiffPresented) }
    var bindingIsServerObjectsPresented: Binding<Bool> { binding(\.isServerObjectsPresented) }
    var bindingIsSessionCommandPresented: Binding<Bool> { binding(\.isSessionCommandPresented) }
    var bindingIsShortcutHelpCommandPresented: Binding<Bool> { binding(\.isShortcutHelpCommandPresented) }
    var bindingIsSlowQueryPresented: Binding<Bool> { binding(\.isSlowQueryPresented) }
    var bindingIsSyntheticCommandPresented: Binding<Bool> { binding(\.isSyntheticCommandPresented) }

    private func binding<T>(_ keyPath: ReferenceWritableKeyPath<AppState, T>) -> Binding<T> {
        Binding(
            get: { self[keyPath: keyPath] },
            set: { self[keyPath: keyPath] = $0 }
        )
    }

    // MARK: - 名字对齐（旧读法仍成立）

    // `ServiceKey` 随事务表搬进 `DoyahWorkspaceCore`（`WorkspaceFeatureTypes.swift`）——
    // `AppState.ServiceKey` 与文件里不带前缀的 `ServiceKey` 这个读法仍成立。
    typealias ServiceKey = DoyahWorkspaceCore.ServiceKey

    /// 打开 / 保存 SQL 与文本文件时的内容类型（实现在 `WorkspaceFeature.textContentTypes`）。
    static var textContentTypes: [UTType] { WorkspaceFeature.textContentTypes }

    // MARK: - 操作转发（下一批删）

    func commitEditorDraft(for tabID: UUID) {
        workspaceFeature.commitEditorDraft(for: tabID)
    }

    func reportTabStatus(_ message: String, for tabID: UUID) {
        workspaceFeature.reportTabStatus(message, for: tabID)
    }

    func syncLowerPaneTabWithSegment() {
        workspaceFeature.syncLowerPaneTabWithSegment()
    }

    func clearLowerPaneLog(for tabID: UUID) {
        workspaceFeature.clearLowerPaneLog(for: tabID)
    }

    func syncEditorBuffer(path: String, root: URL) {
        workspaceFeature.syncEditorBuffer(path: path, root: root)
    }

    func openGeneratedSQLInNewTab(_ sql: String) {
        workspaceFeature.openGeneratedSQLInNewTab(sql)
    }

    func openSQLInNewTab(
        _ sql: String,
        status: String? = nil,
        execute: Bool = false,
        source: DatabaseObjectRef? = nil
    ) {
        workspaceFeature.openSQLInNewTab(sql, status: status, execute: execute, source: source)
    }

    func presentCommandPalette() {
        workspaceFeature.presentCommandPalette()
    }

    func performPaletteCommand(_ id: String) {
        workspaceFeature.performPaletteCommand(id)
    }

    @discardableResult
    func saveCurrentTabAsSQLTask(
        tabID: UUID,
        name: String,
        accessMode: SQLTaskDefinition.AccessMode,
        rowLimitText: String,
        requiresApproval: Bool
    ) async -> String? {
        await workspaceFeature.saveCurrentTabAsSQLTask(
            tabID: tabID,
            name: name,
            accessMode: accessMode,
            rowLimitText: rowLimitText,
            requiresApproval: requiresApproval
        )
    }

    func openFileFromPanel() {
        workspaceFeature.openFileFromPanel()
    }

    @discardableResult
    func closeTab(_ tabID: UUID) -> TabCloseDecision {
        workspaceFeature.closeTab(tabID)
    }

    func confirmClosePendingTab() {
        workspaceFeature.confirmClosePendingTab()
    }

    func performCloseTab(_ tabID: UUID) {
        workspaceFeature.performCloseTab(tabID)
    }

    func performTransactionCommand(
        for tabID: UUID,
        _ decide: (inout TransactionSession) -> TransactionAction
    ) async {
        await workspaceFeature.performTransactionCommand(for: tabID, decide)
    }

    @discardableResult
    func updateTab(_ tabID: UUID, _ body: (inout QueryTab) -> Void) -> Bool {
        workspaceFeature.updateTab(tabID, body)
    }

    func putDiagnosisSQLInEditor(_ sql: String) {
        workspaceFeature.putDiagnosisSQLInEditor(sql)
    }

    // MARK: - 留在宿主的六条实现（拿 App target 类型 / 归笔记族的，不进 WorkspaceFeature）

    /// 打开调试面板；工作区里有文件时把「要调试的程序」预填成它（用户可改）。
    @MainActor
    func presentDebugPanel(tabs: WorkspaceTabsModel) {
        if debugSession.program.isEmpty, let path = tabs.selectedTab?.path {
            debugSession.program = path
        }
        isDebugPanelPresented = true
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
}

// MARK: - 宿主能力（工作区族向宿主借的那些）

extension AppState: WorkspaceHost {

    // `reportStatus` / `reportError` / `text` / `errorText`
    // **已由 `App/Features/Connection/AppState+Connection.swift` 按 `ConnectionHost` 实现过** ——
    // 协议要同一组形状，实现只留一处（两处各写一遍就是两份措辞来源，迟早一边改一边忘）。
    //
    // 其余成员 —— `connections` / `selectedConnection` / `selectedConnectionID` /
    // `selectedActivityItem` / `queryDatabase(for:)` / `sqlTaskStore` / `loadSQLTasks()` /
    // `transactionKey(for:)` / `transactionRefusalMessage(_:)` / `ensureService(for:database:)` /
    // `newQueryTab()` / `cancelQuery(for:)` / `checkSyntax(for:)` / `formatActiveQuery()` /
    // `runExecutionPlan(for:)` / `paletteTreeObject(where:)` / `performTreeAction(_:on:)` /
    // `prepareObjectTreePanel()` / `reloadTab(at:force:)` / `openDiagnosis()` / `openMaintenance()` /
    // `openMCPApprovals()` / `openNotes()` / `enterNotesAreaForNotesCommand()` / `beginNewNote()` /
    // `beginNewNotebook(inShelf:)` / `beginQuickCapture()` / `selectNotesScope(_:)` /
    // `notesSearchScope` / `notesArchiveRequest` / `openFile(at:)` / `updateSQL(_:for:)`
    // **宿主本来就有**，直接满足协议 —— 这里不许再写一遍转发，否则方法转发到自己身上就是无限递归。

    /// 取走编辑器缓冲里的草稿（缓冲类型 `QueryEditorBuffer` 在宿主里）。
    func takeEditorDraft(for tabID: UUID) -> String? {
        var taken: String?
        editorBuffer.commit(for: tabID) { taken = $0 }
        return taken
    }

    /// 关页签时忘掉命令中心里那一份选区记录。
    func forgetEditorSelection(tabID: UUID) {
        EditorCommandCenter.shared.forgetSelection(tabID: tabID)
    }

    func showEditorFind(tabID: UUID) {
        EditorCommandCenter.shared.send(.showFind, to: tabID)
    }

    func showEditorReplace(tabID: UUID) {
        EditorCommandCenter.shared.send(.showReplace, to: tabID)
    }

    /// 「跳转到行」那枚快捷键在界面上显示的写法（快捷表在宿主）。
    var goToLineShortcutDisplay: String { AppShortcut.goToLine.display }

    /// 命令面板「执行」那一条：走宿主既有的执行入口（默认参数口径不变）。
    func runQuery(for tabID: UUID) async {
        await executeQuery(for: tabID)
    }

    /// 命令面板「导出 CSV / JSON」那两条：走宿主既有的导出入口（默认编码口径不变）。
    func exportResultForPalette(for tabID: UUID, format: ResultExportFormat) async {
        await exportResult(for: tabID, format: format)
    }
}

import AppKit
import Combine
import Foundation
import SwiftUI
import DoyahCore
import DoyahNotesFeatureCore

// MARK: - 笔记（宿主侧的转发与装配）
//
// 状态与操作**已经搬进 `DoyahNotesFeatureCore.NotesFeature`**：笔记界面独占的三十余格状态由它声明，
// 71 个操作由它实现（源码在 `Plugins/NotesFeature/Sources/`，按「编辑器 / 检索 / 组织」三个文件分开）。
// 本文件只剩三样东西：
//   ① 转发：让全仓调用点先不用改（`reloadNotes` / `handleNoteRowClick` / `writeNoteEditor` / …）；
//   ② 装配：把宿主能力按 `NotesHost` 那张表递给它（`noteTrash` / 编辑器装载 / 待办联动 / 同步触发）；
//   ③ 六枚 `bindingXxx` 反投影（视图里 `$appState.xxx` 的 `$` 投影搬不走，宿主必须补）；
//   ④ 两条**不归笔记族**的宿主能力（工作区单文件监听、服务活动心跳）—— 它们是工作区 / 连接的基础设施。
//
// 为什么先转发而不是一次改到位：`reloadNotes` 48 处、`handleNoteRowClick` 20 处、`saveNoteFromEditor`
// 15 处，分布在视图 / 探针 / 判据里 —— 一次全改会与「状态归属」这一件事绑在同一笔提交里，
// 红了分不清是搬家错还是改名错。下一批专门做改名（`appState.notes` ⇒ `appState.notesFeature.notes`
// + 视图改 `@EnvironmentObject`），改完这些转发一并删掉。
//
// **`bindingXxx` 六枚**：这一族有六处视图走 `$appState.xxx`（`$` 投影搬不走）：
//   · `$appState.noteEditorTitle` / `$appState.noteEditorTags`（`NotesPanel` 的标题 / 标签输入框）
//   · `$appState.noteEditorBody` / `$appState.noteEditorSpans`（`NotesRichTextEditor` 的正文与权威源）
//   · `$appState.notesQuery`（左区搜索框）
//   · `$appState.isUnprivateConfirmPresented`（撤私密的二次确认 sheet）
extension AppState {

    // MARK: - 状态转发（读 / 写都落到插件那一份，宿主不再另存）

    /// 已加载的笔记（库的回读镜像）。
    var notes: [Note] {
        get { notesFeature.notes }
        set { notesFeature.notes = newValue }
    }

    /// 搜索框里的那一个词。
    var notesQuery: String {
        get { notesFeature.notesQuery }
        set { notesFeature.notesQuery = newValue }
    }

    /// 「查」那一格的展开态。
    var noteSearchRevealed: Bool {
        get { notesFeature.noteSearchRevealed }
        set { notesFeature.noteSearchRevealed = newValue }
    }

    /// 两级导航的树与归属。
    var notesNavigation: NotesNavigation {
        get { notesFeature.notesNavigation }
        set { notesFeature.notesNavigation = newValue }
    }

    /// 界面上「正在看哪一块」。
    var notesScope: NotesScope {
        get { notesFeature.notesScope }
        set { notesFeature.notesScope = newValue }
    }

    /// 检索状态（三种态，见 `NoteSearchState`）。
    var noteSearchState: NoteSearchState {
        get { notesFeature.noteSearchState }
        set { notesFeature.noteSearchState = newValue }
    }

    /// 检索状态的**变化流**（属性包装器的 `$` 投影留在插件里、搬不过来 —— 探针要按「落地那一刻」取新值）。
    /// 唯一的消费者是 `TestsUISnapshot/NoteSearchProbeTests.swift`（迟到结果不许覆盖新词那条判据）。
    var noteSearchStatePublisher: AnyPublisher<NoteSearchState, Never> {
        notesFeature.$noteSearchState.eraseToAnyPublisher()
    }

    /// 上一次整理动作的撤销快照。
    var lastNoteOrganizeUndo: NoteOrganizeUndo? {
        get { notesFeature.lastNoteOrganizeUndo }
        set { notesFeature.lastNoteOrganizeUndo = newValue }
    }

    /// 浮动式书架的两态。
    var notesShelfRevealed: Bool {
        get { notesFeature.notesShelfRevealed }
        set { notesFeature.notesShelfRevealed = newValue }
    }

    /// 多选集合。
    var selectedNoteIDs: Set<UUID> {
        get { notesFeature.selectedNoteIDs }
        set { notesFeature.selectedNoteIDs = newValue }
    }

    /// ⇧ 点的起点锚。
    var noteSelectionAnchor: UUID? {
        get { notesFeature.noteSelectionAnchor }
        set { notesFeature.noteSelectionAnchor = newValue }
    }

    /// 编辑器标题。
    var noteEditorTitle: String {
        get { notesFeature.noteEditorTitle }
        set { notesFeature.noteEditorTitle = newValue }
    }

    /// 编辑器正文（`spans` 的单向投影）。
    var noteEditorBody: String {
        get { notesFeature.noteEditorBody }
        set { notesFeature.noteEditorBody = newValue }
    }

    /// 编辑器正文的权威源。
    var noteEditorSpans: [NoteSpan] {
        get { notesFeature.noteEditorSpans }
        set { notesFeature.noteEditorSpans = newValue }
    }

    /// 编辑器标签。
    var noteEditorTags: String {
        get { notesFeature.noteEditorTags }
        set { notesFeature.noteEditorTags = newValue }
    }

    /// 当前是「预览」还是「改」。
    var editorMode: NoteEditorMode {
        get { notesFeature.editorMode }
        set { notesFeature.editorMode = newValue }
    }

    /// 正在编辑的那一条。
    var noteBeingEdited: UUID? {
        get { notesFeature.noteBeingEdited }
        set { notesFeature.noteBeingEdited = newValue }
    }

    /// 保存状态（工具条 / 状态栏 / 判据共读）。
    var noteSaveState: NoteSaveState {
        get { notesFeature.noteSaveState }
        set { notesFeature.noteSaveState = newValue }
    }

    /// 有没有还没落库的改动。
    var noteEditorDirty: Bool {
        get { notesFeature.noteEditorDirty }
        set { notesFeature.noteEditorDirty = newValue }
    }

    /// 自动保存那一发（停顿计时 + 写库）。
    var noteAutoSaveTask: Task<Void, Never>? {
        get { notesFeature.noteAutoSaveTask }
        set { notesFeature.noteAutoSaveTask = newValue }
    }

    /// 「读回正文权威源」那一发。
    var noteSpansLoadTask: Task<Void, Never>? {
        get { notesFeature.noteSpansLoadTask }
        set { notesFeature.noteSpansLoadTask = newValue }
    }

    /// 「读附件索引 + 文件在不在」那一发。
    var noteAttachmentLoadTask: Task<Void, Never>? {
        get { notesFeature.noteAttachmentLoadTask }
        set { notesFeature.noteAttachmentLoadTask = newValue }
    }

    /// 装内容进编辑器期间置真（那三个 `didSet` 据此不把「装进来的」当成「用户改的」）。
    var isLoadingNoteEditor: Bool {
        get { notesFeature.isLoadingNoteEditor }
        set { notesFeature.isLoadingNoteEditor = newValue }
    }

    /// 刚落库、还没被 `reloadNotes()` 反映到 `notes` 里的那一份。
    var pendingNoteSnapshot: NoteEditorSnapshot? {
        get { notesFeature.pendingNoteSnapshot }
        set { notesFeature.pendingNoteSnapshot = newValue }
    }

    /// 编辑面上这一条现在是不是私密。
    var noteEditorIsPrivate: Bool {
        get { notesFeature.noteEditorIsPrivate }
        set { notesFeature.noteEditorIsPrivate = newValue }
    }

    /// 当前这条笔记挂着的附件索引。
    var noteAttachments: [NoteAttachment] {
        get { notesFeature.noteAttachments }
        set { notesFeature.noteAttachments = newValue }
    }

    /// 其中**文件已经不在了**的那些。
    var missingNoteAttachments: [NoteAttachment] {
        get { notesFeature.missingNoteAttachments }
        set { notesFeature.missingNoteAttachments = newValue }
    }

    /// 删笔记之后**还留在盘上的附件清单**。
    var pendingAttachmentCleanup: [NoteAttachment] {
        get { notesFeature.pendingAttachmentCleanup }
        set { notesFeature.pendingAttachmentCleanup = newValue }
    }

    /// 「文件要一起删吗」那个框。
    var isAttachmentCleanupPresented: Bool {
        get { notesFeature.isAttachmentCleanupPresented }
        set { notesFeature.isAttachmentCleanupPresented = newValue }
    }

    /// 删笔记确认框里的附件条数（按 id 分组）。
    var noteAttachmentsForDeletion: [UUID: [NoteAttachment]] {
        get { notesFeature.noteAttachmentsForDeletion }
        set { notesFeature.noteAttachmentsForDeletion = newValue }
    }

    /// 当前编辑面那一条的历史版本。
    var noteVersions: [NoteVersionEntry] {
        get { notesFeature.noteVersions }
        set { notesFeature.noteVersions = newValue }
    }

    /// 「私密」那一栏的门牌（无正文）。
    var notePrivateSummaries: [NoteDatabase.PrivateNoteSummary] {
        get { notesFeature.notePrivateSummaries }
        set { notesFeature.notePrivateSummaries = newValue }
    }

    /// 撤私密的二次确认。
    var isUnprivateConfirmPresented: Bool {
        get { notesFeature.isUnprivateConfirmPresented }
        set { notesFeature.isUnprivateConfirmPresented = newValue }
    }

    /// 冷启动落页偏好。
    var noteLandingPage: NoteLandingPage {
        get { notesFeature.noteLandingPage }
        set { notesFeature.noteLandingPage = newValue }
    }

    /// 上一次「存进笔记」指回的那条已有笔记。
    var reusedCapturedNote: Note? {
        get { notesFeature.reusedCapturedNote }
        set { notesFeature.reusedCapturedNote = newValue }
    }

    /// 编辑面上有没有一条真笔记。
    var noteEditorHasNote: Bool { notesFeature.noteEditorHasNote }

    // MARK: - 视图绑定（`$` 投影只有这六处）

    var bindingNoteEditorTitle: Binding<String> { notesBinding(\.noteEditorTitle) }
    var bindingNoteEditorTags: Binding<String> { notesBinding(\.noteEditorTags) }
    var bindingNoteEditorBody: Binding<String> { notesBinding(\.noteEditorBody) }
    var bindingNoteEditorSpans: Binding<[NoteSpan]> { notesBinding(\.noteEditorSpans) }
    var bindingNotesQuery: Binding<String> { notesBinding(\.notesQuery) }
    var bindingIsUnprivateConfirmPresented: Binding<Bool> { notesBinding(\.isUnprivateConfirmPresented) }

    private func notesBinding<T>(_ keyPath: ReferenceWritableKeyPath<AppState, T>) -> Binding<T> {
        Binding(
            get: { self[keyPath: keyPath] },
            set: { self[keyPath: keyPath] = $0 }
        )
    }

    // MARK: - 操作转发（下一批删）

    func noteBackupLog(_ lines: [String]) {
        notesFeature.noteBackupLog(lines)
    }

    func enterNotesAreaForNotesCommand() -> Bool {
        notesFeature.enterNotesAreaForNotesCommand()
    }

    func revealNoteSearch() {
        notesFeature.revealNoteSearch()
    }

    func collapseNoteSearch() {
        notesFeature.collapseNoteSearch()
    }

    @discardableResult
    func settleNoteSearch(_ outcome: NoteSearchOutcome, for query: String) -> Bool {
        notesFeature.settleNoteSearch(outcome, for: query)
    }

    func selectNotesScope(_ scope: NotesScope) {
        notesFeature.selectNotesScope(scope)
    }

    func setNotesFavoriteOnly(_ on: Bool) {
        notesFeature.setNotesFavoriteOnly(on)
    }

    func setNotesShelfRevealed(_ revealed: Bool) {
        notesFeature.setNotesShelfRevealed(revealed)
    }

    func notebookName(for note: Note) -> String? {
        notesFeature.notebookName(for: note)
    }

    func toggleNoteFavorite(_ note: Note) async {
        await notesFeature.toggleNoteFavorite(note)
    }

    func toggleNotePinned(_ note: Note) async {
        await notesFeature.toggleNotePinned(note)
    }

    func searchNotes() async {
        await notesFeature.searchNotes()
    }

    func refreshNotePrivateSummaries() async {
        await notesFeature.refreshNotePrivateSummaries()
    }

    func toggleNotePrivacy() async {
        await notesFeature.toggleNotePrivacy()
    }

    func confirmUnprivateNote() async {
        await notesFeature.confirmUnprivateNote()
    }

    func loadNoteVersions() async {
        await notesFeature.loadNoteVersions()
    }

    func rollbackNote(to version: Int) async {
        await notesFeature.rollbackNote(to: version)
    }

    func openPrivateNote(_ summary: NoteDatabase.PrivateNoteSummary) async {
        await notesFeature.openPrivateNote(summary)
    }

    func openNotes() {
        notesFeature.openNotes()
    }

    func saveConflictCopyAsNote(_ copy: CloudConflictCopy) async {
        await notesFeature.saveConflictCopyAsNote(copy)
    }

    func reloadNotes() async {
        await notesFeature.reloadNotes()
    }

    func setNoteEditorContent(id: UUID?, title: String, spans: [NoteSpan], tags: String) {
        notesFeature.setNoteEditorContent(id: id, title: title, spans: spans, tags: tags)
    }

    func readNoteSpans(id: UUID) async -> [NoteSpan]? {
        await notesFeature.readNoteSpans(id: id)
    }

    func awaitPendingNoteSpansLoad() async {
        await notesFeature.awaitPendingNoteSpansLoad()
    }

    func loadNoteAttachments(id: UUID) {
        notesFeature.loadNoteAttachments(id: id)
    }

    func refreshNoteAttachments(id: UUID) async {
        await notesFeature.refreshNoteAttachments(id: id)
    }

    func awaitPendingNoteAttachments() async {
        await notesFeature.awaitPendingNoteAttachments()
    }

    func beginNewNote() {
        notesFeature.beginNewNote()
    }

    func beginEditingCurrentNote() {
        notesFeature.beginEditingCurrentNote()
    }

    func saveNoteFromEditor() async {
        await notesFeature.saveNoteFromEditor()
    }

    func noteEditorTextChanged() {
        notesFeature.noteEditorTextChanged()
    }

    func noteEditorSnapshot() -> NoteEditorSnapshot {
        notesFeature.noteEditorSnapshot()
    }

    func autosaveNoteEditor() async -> Bool {
        await notesFeature.autosaveNoteEditor()
    }

    func flushNoteAutosave() {
        notesFeature.flushNoteAutosave()
    }

    func awaitPendingNoteAutosave() async {
        await notesFeature.awaitPendingNoteAutosave()
    }

    @discardableResult
    func writeNoteEditor(snapshot: NoteEditorSnapshot, automatic: Bool) async -> Bool {
        await notesFeature.writeNoteEditor(snapshot: snapshot, automatic: automatic)
    }

    func deleteNote(id: UUID) async {
        await notesFeature.deleteNote(id: id)
    }

    func setNoteArchived(id: UUID, _ archived: Bool) async {
        await notesFeature.setNoteArchived(id: id, archived)
    }

    func toggleNoteArchive(id: UUID) async {
        await notesFeature.toggleNoteArchive(id: id)
    }

    func undoLastNoteOrganize() async {
        await notesFeature.undoLastNoteOrganize()
    }

    func setNoteLandingPage(_ page: NoteLandingPage) {
        notesFeature.setNoteLandingPage(page)
    }

    func setNotesModule(_ module: NotesModule) {
        notesFeature.setNotesModule(module)
    }

    func createTodoFromNote(_ note: Note) async {
        await notesFeature.createTodoFromNote(note)
    }

    func createNoteFromTodo(_ todo: Todo) async {
        await notesFeature.createNoteFromTodo(todo)
    }

    func requestNoteRemoval() {
        notesFeature.requestNoteRemoval()
    }

    func cancelNoteRemoval() {
        notesFeature.cancelNoteRemoval()
    }

    func confirmNoteRemoval() async {
        await notesFeature.confirmNoteRemoval()
    }

    func writeNote() {
        notesFeature.writeNote()
    }

    func noteMoveTargets(for noteIDs: [UUID]) -> [NotebookMoveTarget] {
        notesFeature.noteMoveTargets(for: noteIDs)
    }

    func moveNotes(_ noteIDs: [UUID], toNotebook notebookUid: String) async {
        await notesFeature.moveNotes(noteIDs, toNotebook: notebookUid)
    }

    func handleNoteRowClick(_ note: Note, modifiers: NoteSelectionModifiers) {
        notesFeature.handleNoteRowClick(note, modifiers: modifiers)
    }

    func clearNoteSelection() {
        notesFeature.clearNoteSelection()
    }

    func pruneNoteSelection() {
        notesFeature.pruneNoteSelection()
    }

    func noteMoveIDs(for note: Note) -> [UUID] {
        notesFeature.noteMoveIDs(for: note)
    }

    func noteDragPayload(for note: Note) -> String {
        notesFeature.noteDragPayload(for: note)
    }

    func handleNoteDrop(payload: String?, into notebookUid: String) async {
        await notesFeature.handleNoteDrop(payload: payload, into: notebookUid)
    }

    func dropNotes(_ noteIDs: [UUID], into notebookUid: String) async {
        await notesFeature.dropNotes(noteIDs, into: notebookUid)
    }

    func beginNewNotebook(inShelf shelfUid: String? = nil) {
        notesFeature.beginNewNotebook(inShelf: shelfUid)
    }

    func notebookShelfMoveTargets(for notebookUid: String) -> [NotebookShelfMoveTarget] {
        notesFeature.notebookShelfMoveTargets(for: notebookUid)
    }

    func moveNotebook(uid: String, toShelf shelfUid: String) async {
        await notesFeature.moveNotebook(uid: uid, toShelf: shelfUid)
    }

    func saveMaintenanceNote(forceNew: Bool = false) async {
        await notesFeature.saveMaintenanceNote(forceNew: forceNew)
    }

    func saveDiagnosisNote(forceNew: Bool = false) async {
        await notesFeature.saveDiagnosisNote(forceNew: forceNew)
    }

    func revealReusedCapturedNote() {
        notesFeature.revealReusedCapturedNote()
    }

    func exportNotesPanel(_ kind: NoteArchiveFormat.Kind) {
        notesFeature.exportNotesPanel(kind)
    }

    @discardableResult
    func exportNotes(_ kind: NoteArchiveFormat.Kind, to url: URL) async -> Bool {
        await notesFeature.exportNotes(kind, to: url)
    }

    func importNotesPanel() {
        notesFeature.importNotesPanel()
    }

    @discardableResult
    func importNotes(from url: URL) async -> Bool {
        await notesFeature.importNotes(from: url)
    }

    // MARK: - 两条**不归笔记族**的宿主能力（工作区 / 连接的基础设施）

    /// 工作区根**之外**的文件按单文件监听（根之内的由整根监听覆盖，不用重复挂）。
    func noteOpenedFileForWatching(_ url: URL) {
        guard let watcher = workspaceWatcher else { return }
        // 根取宿主给的那一份（不是 `WorkspaceStore.shared`：判据与宿主用同一口径）。
        // 两侧都过 `WorkspacePathIdentity.canonical`：`/var` 与 `/private/var` 是同一个目录。
        let root = WorkspacePathIdentity.canonical(workspacePathProvider?() ?? "")
        let path = WorkspacePathIdentity.canonical(url.path)
        if !root.isEmpty, path.hasPrefix(root + "/") { return }
        watcher.watch(file: url.path)
    }

    /// 记一次真实活动（执行查询后调用），心跳据此判断"是否空闲"。
    ///
    /// 落点是宿主的 `serviceLastActivity`（键是宿主的嵌套类型 `ServiceKey`）——
    /// 插件不认识这把键，所以它留在这里，不进 `NotesFeature`。
    func noteServiceActivity(for key: ServiceKey, at date: Date = Date()) {
        serviceLastActivity[key] = date
    }
}

// MARK: - 宿主能力（笔记族向宿主借的那些）

extension AppState: NotesHost {

    // `reportStatus` / `reportError` / `text` / `errorText`
    // **已由 `App/Features/Connection/AppState+Connection.swift` 按 `ConnectionHost` 实现过** ——
    // 协议要同一组形状，实现只留一处（两处各写一遍就是两份措辞来源，迟早一边改一边忘）。
    //
    // 其余成员 —— `selectedConnection` / `visibleActivityItems` / `selectActivityItem(_:)` /
    // `notesEnabled` / `effectiveLanguage` / `backupRestoreLog` / `loadEditorContent(_:)` /
    // `edit(_:)` / `applyPrivacy(id:_:confirmed:)` / `visibleNotes` / `runSearch(_:for:)` /
    // `editorSpansForSave()` / `loadAttachmentsForPendingRemoval()` / `reloadTodos()` /
    // `reloadTodoLinks()` / `reloadReminders()` / `refreshReminderPermission()` / `deleteTodo(id:)` /
    // `todos` / `todoEditingID` / `enqueueCloudSync(uid:operation:family:)` / `refreshSyncConflicts()` /
    // `resolveConflictCopy(_:)` / `importVersionRefusedMessage(found:supported:)` /
    // `maintenanceReview` / `maintenancePlanText` / `maintenanceMessage` / `diagnosisQuestion` /
    // `diagnosisReport` / `diagnosisContext` / `diagnosisMessage` / `containerEditName` /
    // `pendingContainerEdit` / `pendingNoteRemoval` / `notesModule`
    // **宿主本来就有**，直接满足协议 —— 这里不许再写一遍转发，否则方法转发到自己身上就是无限递归。

    /// 界面当前生效的语言（导出产物按「宿主语境优先」出文本）。
    var effectiveLanguage: AppLanguage { LocalizationManager.shared.effectiveLanguage }

    /// 重读回收站（撤销「删除」之后要在同一轮里翻面）。
    func reloadNoteTrash() async {
        await noteTrash.reload()
    }

    /// 打开私密笔记时的二次验证口子（真机实现 = 系统授权框）。
    func notePrivacyAuthorizer() -> any NotePrivacyAuthorizing {
        SystemNotePrivacyAuthorizer()
    }

    // MARK: - 从云端全量还原（`FR-NTS-NOTE-SYNC-001` 判据 ⑥）

    /// 命令入口（「笔记」菜单 / ⌘K 面板都走这一条）：进笔记面之后调一次从云端还原。
    func requestCloudRestore() {
        Task { await restoreNotesFromCloud() }
    }

    /// ⑥ **本地数据丢失后从云端副本全量还原**：拉全量 → 逐页落库 → 重读笔记列表 → 报读数。
    ///
    /// 三条口径：
    ///   · 同步开关没开 / 没登录 ⇒ 如实说一句，一个字节都不动（判据 ⑦「云端可关闭」同一条）；
    ///   · 中途断了 ⇒ 结论里说「可能只落了一部分」，不假装全还原；
    ///   · 落库走 `NoteCloudRestore`（云端行 → 本地库：新建 / 更新 / 墓碑三态，一行坏不挡其余）。
    @MainActor
    func restoreNotesFromCloud() async {
        guard CloudSyncPreference.isEnabled() else {
            statusMessage = L(.notesCloudRestoreNeedsSync)
            return
        }
        do {
            let service = try cloudSync()
            let applier = NoteCloudRestore(library: NoteLibrary.defaultLibrary())
            var totals = NoteCloudRestoreReport()
            let report = try await service.restoreAll { rows in
                let page = try await applier.apply(rows)
                totals.add(page)
            }
            await reloadNotes()
            statusMessage = report.complete
                ? L(.notesCloudRestoreDone, totals.created, totals.updated)
                : L(.notesCloudRestoreFailed)
        } catch {
            statusMessage = L(.notesCloudRestoreFailed)
        }
    }
}

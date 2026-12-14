import AppKit
import Foundation
import UniformTypeIdentifiers
import DoyahCore

// MARK: - 组织与拖拽 / 导入导出 / 落页 / 与待办 / 维护 / 诊断的接口

extension NotesFeature {

    // MARK: - 「笔记」菜单那几条命令的统一前置

    public func noteBackupLog(_ lines: [String]) {
        backupRestoreLog = lines
    }

    /// 「笔记」菜单那 6 条命令的**统一前置**：先把人带到笔记面，再执行动作。
    ///
    /// 为什么必须有这一步：这 6 条也挂在 `⌘K` 面板上，而**面板是全局的**（`CommandPaletteView`
    /// 不按活动面过滤）。从前它们在数据库面 / 工作区面被点中时只改笔记面的状态 ——
    /// 屏幕上**一个像素都不动**，正是这批命令当初那一族「点了没反应」。
    ///
    /// 档位口径与 `openNotes()` 同源：不含笔记的档位（Pro）**照实说一句**，不假装切过去。
    /// 返回 `false` ⇒ 已经给过说法，调用方直接 `return`（别再执行动作）。
    @discardableResult
    public func enterNotesAreaForNotesCommand() -> Bool {
        guard visibleActivityItems.contains(.notes) else {
            reportStatus(L(.licenseNotesNotIncluded))
            return false
        }
        selectActivityItem(.notes)
        return true
    }

    // MARK: - 落页 / 屏

    /// **改默认落页**（设置面板的**唯一**写入口）—— `FR-NTS-ALL-HOME-001` · 概设 §15.17。
    ///
    /// 三件事刻意**不做**（逐条对契约，别顺手加）：
    ///  ① **不把当前这一屏切过去**：改偏好 ≠ 现在跳页，下一次冷启动才生效；
    ///  ② **不动库**：不落库、不产生版本、不碰笔记 / 待办条数与完成态；
    ///  ③ **不动 `notesModule`**：本条只写偏好那一格。
    public func setNoteLandingPage(_ page: NoteLandingPage) {
        guard page != noteLandingPage else { return }
        noteLandingPage = page
        NoteLandingPage.store(page)
    }

    /// 切「看哪一屏」（笔记 / 待办）。切到待办时**读一次库** —— 与 `openNotes()` 同一条：
    /// 界面上能看见的东西必须来自库，不能来自上一次的残留。
    public func setNotesModule(_ module: NotesModule) {
        guard notesModule != module else { return }
        // **切走即存**（片 `N2-4`）：切走 / 切回都会换掉右栏那一块 ⇒ 先把手上这份落下去。
        flushNoteAutosave()
        notesModule = module
        if module == .todos {
            Task {
                await reloadTodos()
                await reloadReminders()
                await refreshReminderPermission()
            }
        }
    }

    // MARK: - 笔记 ⇄ 任务（`TodoLink`）

    /// **笔记 ⇒ 任务**（判据①：只造新任务，原笔记一个字节都不改）。
    ///
    /// 「新建到可见」的那一下在这里：写完库立刻 `reloadTodos()` —— 清单里当场多一行，
    /// 不需要用户再按一次刷新。
    public func createTodoFromNote(_ note: Note) async {
        guard notesEnabled else {
            reportStatus(L(.licenseNotesNotIncluded))
            return
        }
        let todo = TodoLinkFactory.todo(from: note, fallbackTitle: L(.notesUntitled))
        do {
            let library = NoteLibrary.defaultLibrary()
            let saved = try await library.upsert(todo)
            let link = TodoLinkFactory.link(note: note, todo: saved, origin: .fromNote)
            _ = try await library.saveLink(link)
            await reloadTodos()
            await reloadTodoLinks()
            await enqueueCloudSync(uid: saved.id.uuidString, operation: .upsert, family: .todo)
            reportStatus(L(.todoLinkCreatedTodo, TodoPresentation.title(saved) ?? L(.notesUntitled)))
        } catch {
            reportFailure(error)
        }
    }

    /// **任务 ⇒ 笔记**（判据①：只造新笔记，原任务一个字节都不改）。
    public func createNoteFromTodo(_ todo: Todo) async {
        guard notesEnabled else {
            reportStatus(L(.licenseNotesNotIncluded))
            return
        }
        let note = TodoLinkFactory.note(from: todo, fallbackTitle: L(.notesUntitled))
        do {
            let library = NoteLibrary.defaultLibrary()
            let saved = try await library.save(
                NoteDraft(title: note.title, body: note.body, tags: note.tags, source: note.source),
                id: note.id
            )
            let link = TodoLinkFactory.link(note: saved, todo: todo, origin: .fromTodo)
            _ = try await library.saveLink(link)
            await reloadNotes()
            await reloadTodoLinks()
            flushNoteAutosave()
            loadEditorContent(saved)
            editorMode = .preview
            notesModule = .notes
            reportStatus(L(.todoLinkCreatedNote, note.title))
        } catch {
            reportFailure(error)
        }
    }

    // MARK: - 单条删除的确认框（`T-20261007-079` / `-081`）

    /// 点「删除」：把要删的东西摆到确认框上，**先不落库**。
    ///
    /// 判据的落点（`TestsUISnapshot/NotesLayoutProbeTests.swift`）：调它之后**条目数不变** ——
    /// 真正的库动作在 `confirmNoteRemoval()`。这就是「破坏性操作先问一次」那句话的机械形状。
    public func requestNoteRemoval() {
        switch notesModule {
        case .notes:
            let ids = selectedNoteIDs
            guard !ids.isEmpty else {
                // **不许静默**（人类主人真机点验缺陷 `T-20261009-161`）：没有选中任何一条时
                // 给一句人话。改前这里 `pendingNoteRemoval = nil; return` —— 不弹框、不提示。
                pendingNoteRemoval = nil
                reportStatus(L(.notesRemoveNoSelection))
                return
            }
            let subject = ids.count == 1
                ? (notes.first { $0.id == ids.first }?.title ?? "")
                : ""
            pendingNoteRemoval = NoteRemovalPrompt.request(target: .notes(Array(ids)), subject: subject)
            // **先读附件条数**（判据③）：确认框那句正文要说「这条挂着 N 个附件，删笔记不动文件」。
            Task { await loadAttachmentsForPendingRemoval() }
        case .todos:
            guard let id = todoEditingID else {
                pendingNoteRemoval = nil
                reportStatus(L(.notesRemoveNoSelection))
                return
            }
            let subject = todos.first { $0.id == id }?.title ?? ""
            pendingNoteRemoval = NoteRemovalPrompt.request(target: .todo(id), subject: subject)
        }
    }

    /// 退出口（按 ESC / 点框外 / 点「取消」）：只收掉请求，库一个字节不动。
    public func cancelNoteRemoval() {
        pendingNoteRemoval = nil
    }

    /// 用户在确认框里点了「删除」：**这才落库**，然后重读库。
    public func confirmNoteRemoval() async {
        guard let request = pendingNoteRemoval else { return }
        pendingNoteRemoval = nil
        switch request.target {
        case .notes(let ids):
            pendingAttachmentCleanup = []
            for id in ids { await deleteNote(id: id) }
            // **一步可撤销**（`FR-NTS-NOTE-ORG-001` ② / 契约 §15.5「整理类操作可整体撤销」）：
            // 删掉的这几条现在都在回收站里 ⇒ 撤销 = 按快照恢复。
            lastNoteOrganizeUndo = ids.isEmpty ? nil : NoteOrganizeUndo(kind: .delete, noteIDs: ids)
            noteAttachmentsForDeletion = [:]
            // **附件文件另行确认**（判据③）：上面那些 `deleteNote` 只把清单攒起来，一个文件都没删。
            isAttachmentCleanupPresented = !pendingAttachmentCleanup.isEmpty
        case .todo(let id):
            await deleteTodo(id: id)
        }
    }

    /// **② 写笔记**：切到笔记面并新开一篇。
    ///
    /// 两件事各走**既有**的单一入口 —— `setNotesModule(.notes)`（切面，内含「切走即存」）
    /// 与 `beginNewNote()`（清空编辑器 + 进 `.edit`）；本函数自己不碰库、也不自己拼编辑器内容。
    public func writeNote() {
        setNotesModule(.notes)
        beginNewNote()
    }

    // MARK: - 导入导出（`FR-NTS-NOTE-EXPORT-001`）

    /// 「笔记」菜单那三条导出：**这一半只管问路径**（`NSSavePanel`），落盘那一半是 `exportNotes(_:to:)`。
    ///
    /// 为什么拆开（与 `exportReceipts` 同一条口径）：面板是模态的，无人值守的机器上不该弹；
    /// 而「导出的那份到底对不对」要能拿**同一个写盘函数**、只把路径换成临时文件来判。
    public func exportNotesPanel(_ kind: NoteArchiveFormat.Kind) {
        guard notesEnabled else {
            reportStatus(L(.licenseNotesNotIncluded))
            return
        }
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = kind.fileName(at: Date())
        switch kind {
        case .markdown:
            if let type = UTType(filenameExtension: "md") { panel.allowedContentTypes = [type] }
        case .plainText:
            if let type = UTType(filenameExtension: "txt") { panel.allowedContentTypes = [type] }
        case .package:
            // 自定义扩展名：不登记 UTI，面板就按名字写盘（`allowedContentTypes` 留空）。
            break
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await exportNotes(kind, to: url) }
    }

    /// 落盘（**唯一**写盘出口）：三种产物都从同一次 `archiveEntries()` 取数（三形态同源）。
    @discardableResult
    public func exportNotes(_ kind: NoteArchiveFormat.Kind, to url: URL) async -> Bool {
        do {
            let library = NoteLibrary.defaultLibrary()
            let package = try await library.archivePackage()
            guard !package.notes.isEmpty else {
                reportStatus(L(.notesExportEmpty))
                return false
            }
            // 导出产物用的是**宿主语境优先**的语言（`effectiveLanguage`）：本机语境被外部宿主
            // 覆盖时，导出文本与界面同语言；`language` 只表示用户偏好档，口径见 L-13。
            let language = effectiveLanguage
            let data: Data
            switch kind {
            case .package:
                data = try await library.archiveData()
            case .markdown:
                data = Data(NoteArchive.markdown(package.notes, language: language).utf8)
            case .plainText:
                data = Data(NoteArchive.plainText(package.notes, language: language).utf8)
            }
            try data.write(to: url, options: [.atomic])
            reportStatus(L(.notesExported, package.notes.count, url.lastPathComponent))
            return true
        } catch {
            host?.reportError(L(.notesExportFailed, host?.errorText(for: error) ?? error.localizedDescription))
            return false
        }
    }

    /// 「笔记」菜单的「导入备份包…」：问路径，然后把解码 + 写回交给 `importNotes(from:)`。
    public func importNotesPanel() {
        guard notesEnabled else {
            reportStatus(L(.licenseNotesNotIncluded))
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await importNotes(from: url) }
    }

    /// 导入自己导出的包：版本高了**拒绝并说明**（不半懂不懂地读），成功则重读列表。
    @discardableResult
    public func importNotes(from url: URL) async -> Bool {
        do {
            let data = try Data(contentsOf: url)
            let report = try await NoteLibrary.defaultLibrary().importArchive(data)
            await reloadNotes()
            reportStatus(L(.notesImported, report.restored, report.skippedPrivateExisting))
            return true
        } catch let failure as NoteArchiveFailure {
            if case .unsupportedFormatVersion(let found, let supported) = failure {
                host?.reportError(importVersionRefusedMessage(found: found, supported: supported))
            } else {
                host?.reportError(L(.notesImportFailed, failure.description))
            }
            return false
        } catch {
            host?.reportError(L(.notesImportFailed, host?.errorText(for: error) ?? error.localizedDescription))
            return false
        }
    }

    // MARK: - 跨笔记本移动（队列 `L-97` 界面半第三片）

    /// 菜单要的那份「能移到哪」——**规则与顺序只在 Core 一处**（`NotebookMovePrompt.targets`）。
    /// 界面不自己拼清单：拼一份就会出现「菜单里有、树上没有」这种分家。
    public func noteMoveTargets(for noteIDs: [UUID]) -> [NotebookMoveTarget] {
        NotebookMovePrompt.targets(
            directory: notesNavigation.directory,
            placements: notesNavigation.placements,
            noteIDs: noteIDs
        )
    }

    /// 把若干条笔记移到目标笔记本（契约 §2.12 第 4 条：**只改归属、不刷新 `updatedAt`**）。
    /// 已经待在目标笔记本里的那几条**不写库** —— 视图那一侧不给选，这里是第二道。
    public func moveNotes(_ noteIDs: [UUID], toNotebook notebookUid: String) async {
        let moves = noteIDs.filter { notesNavigation.notebookUid(forNote: $0.uuidString) != notebookUid }
        guard !moves.isEmpty else { return }
        do {
            _ = try await NoteLibrary.defaultLibrary().move(noteIDs: moves, toNotebook: notebookUid)
            await reloadNotes()
        } catch {
            reportFailure(error)
        }
    }

    /// 点在笔记行上：处置**全在 Core**（`NoteSelectionRule.clicked`），这里只搬运结果。
    /// `modifiers` 由视图从当前事件读（Core 不认识 AppKit）—— 视图不许自己判修饰键。
    public func handleNoteRowClick(_ note: Note, modifiers: NoteSelectionModifiers) {
        let outcome = NoteSelectionRule.clicked(
            note.id,
            modifiers: modifiers,
            ordered: visibleNotes.map(\.id),
            selection: selectedNoteIDs,
            anchor: noteSelectionAnchor
        )
        selectedNoteIDs = outcome.selection
        noteSelectionAnchor = outcome.anchor
        if let editedID = outcome.edited, let target = notes.first(where: { $0.id == editedID }) {
            // **切走即存**（片 `N2-4`）：这一下要么换到另一条、要么把同一条重新装一遍 ——
            // 两种都会**覆盖编辑器里的内容** ⇒ 先把手上这份落下去。
            flushNoteAutosave()
            // **单击 = 预览**：Core 只给「要不要打开这一条」，「打开成看 / 打开成改」是界面这一侧的事。
            loadEditorContent(target)
            editorMode = .preview
        }
    }

    /// 右键某一行的「移动…」/ 拖某一行时**带走哪些**（口径 ③：在选中集合里 ⇒ 整捆）。
    public func noteMoveIDs(for note: Note) -> [UUID] {
        NoteSelectionRule.draggedNoteIDs(
            clicked: note.id,
            selection: selectedNoteIDs,
            ordered: visibleNotes.map(\.id)
        )
    }

    /// 拖拽载荷（**唯一生产点**）：视图不自己拼字符串（拼法与解法不一致的症状是「拖过去什么都没发生」，
    /// 而拖拽失败**没有任何报错**）。
    public func noteDragPayload(for note: Note) -> String {
        NoteDragPayload.encode(noteMoveIDs(for: note))
    }

    /// 拖到某个笔记本上：解载荷 → 现算计划 → 一条都不用动就不写库（给一句人话）。
    public func handleNoteDrop(payload: String?, into notebookUid: String) async {
        guard let payload else { return }
        await dropNotes(NoteDragPayload.decode(payload), into: notebookUid)
    }

    /// 落点（拖拽与批量移动共用这一条路 —— 不新写第二条写库路）。
    ///
    /// 计划由 Core 算：已经在目标里的那几条**不在 `movingNoteIDs` 里**；整捆都已在 ⇒ 不写库、
    /// 给一句人话（静默什么都不发生是最坏的一种）。
    public func dropNotes(_ noteIDs: [UUID], into notebookUid: String) async {
        guard !noteIDs.isEmpty else { return }
        let plan = NoteDropRule.plan(
            noteIDs: noteIDs,
            toNotebook: notebookUid,
            directory: notesNavigation.directory,
            placements: notesNavigation.placements
        )
        guard !plan.isNoop else {
            reportStatus(L(NoteSelectionPrompt.alreadyThereKey, plan.targetNotebookName))
            return
        }
        await moveNotes(plan.movingNoteIDs, toNotebook: plan.targetNotebookUid)
    }

    // MARK: - 容器（新建笔记本 / 挪架）

    /// **新建笔记本**（入口）：落点由 Core 按**当前范围**给（架里 ⇒ 那个架；笔记本里 ⇒ 它所属的架；
    /// 全部 ⇒ 默认架）。从某一行的右键进来时用 `inShelf` 显式指定那一行自己的架。
    /// 一个架都没有 ⇒ **不弹框**，只给一句人话。
    public func beginNewNotebook(inShelf shelfUid: String? = nil) {
        let directory = notesNavigation.directory
        let destination: String?
        if let shelfUid {
            destination = directory.shelf(uid: shelfUid)?.uid
        } else {
            destination = NotebookCreation.destinationShelfUid(for: notesScope, directory: directory)
        }
        guard let destination else {
            reportStatus(L(NotebookCreation.noShelfKey))
            return
        }
        // 容器编辑的请求与输入框**留在宿主**（元数据 / 树面板的共享状态）—— 这里只借读写。
        containerEditName = ""
        pendingContainerEdit = ContainerEditRequest(
            id: destination,
            mode: .createNotebook,
            kind: .notebook,
            currentName: "",
            destinationShelfUid: destination,
            isDefault: false
        )
    }

    /// 菜单要的那份「这个笔记本能挪到哪些架」——**规则与顺序只在 Core 一处**。
    public func notebookShelfMoveTargets(for notebookUid: String) -> [NotebookShelfMoveTarget] {
        NotebookShelfMovePrompt.targets(notebookUid: notebookUid, directory: notesNavigation.directory)
    }

    /// 把一个笔记本挪到另一个架（落库只改 `shelf_uid` + 排序位；**不碰** `createdAt` /
    /// `isDefault`，也不碰里面的笔记）。
    ///
    /// 落库前的守卫走 Core 的 `moveDestination`（**唯一一处判定**）：认不出的笔记本 /
    /// 认不出的目标架 / 已经在该架 ⇒ 不写库。视图那一侧本来就不给点，这里是第二道。
    public func moveNotebook(uid: String, toShelf shelfUid: String) async {
        guard let destination = NotebookShelfMovePrompt.moveDestination(
            notebookUid: uid,
            targetShelfUid: shelfUid,
            directory: notesNavigation.directory
        ) else { return }
        do {
            _ = try await NoteLibrary.defaultLibrary().moveNotebook(uid: uid, toShelf: destination)
            await reloadNotes()
        } catch {
            reportFailure(error)
        }
    }

    // MARK: - 维护计划 / 诊断结论 ⇒ 笔记

    /// 把当前维护计划**存进笔记**（含逐条状态与理由、以及"没看懂的行"）。
    ///
    /// 为什么要存"被拒绝的条目"：那是**过程事实** —— 不记下来，下次模型还会提同一个被限流拒绝的计划，
    /// 而用户已经拒绝过一次了。
    ///
    /// 判重走**唯一入口** `AICaptureIntake`：默认不重复存、显式要副本才存第二份。
    ///
    /// - Parameter forceNew: 显式要副本（界面上的「再存一份」）。
    public func saveMaintenanceNote(forceNew: Bool = false) async {
        // 「存进笔记」按钮住在数据库区里，而笔记是**独立的一块能力**（Pro 不含它）：
        // 不先问一句，这个按钮在 Pro 上就会写进一个用户根本看不到的地方。
        guard notesEnabled else {
            maintenanceMessage = L(.licenseNotesNotIncluded)
            return
        }
        guard let review = maintenanceReview, !review.tasks.isEmpty else {
            maintenanceMessage = L(.maintenanceNoPlan)
            return
        }
        do {
            let draft = AICapture.maintenanceNote(
                planText: maintenancePlanText,
                review: review,
                target: selectedConnection.map { "\($0.username)@\($0.endpointDescription)" } ?? "",
                language: effectiveLanguage
            )
            let result = try await AICaptureIntake.receive(
                draft,
                into: NoteLibrary.defaultLibrary(),
                forceNew: forceNew
            )
            switch result.outcome {
            case .saved:
                reusedCapturedNote = nil
                maintenanceMessage = L(.diagnosisNoteSaved, result.note.title)
            case .savedCopy:
                reusedCapturedNote = nil
                maintenanceMessage = L(.diagnosisNoteSavedCopy, result.note.title)
            case .reusedExisting:
                // 没重复存 ⇒ 把**已有那条**记下来，界面上给一个「打开那条」的入口。
                reusedCapturedNote = result.note
                maintenanceMessage = L(.diagnosisNoteReused, result.note.title)
            }
            await reloadNotes()
        } catch {
            maintenanceMessage = failureText(error)
        }
    }

    /// 把当前诊断结果**存进笔记**（DOYAH-10 的界面入口）。
    ///
    /// 只收**采纳的条目**（被拒绝的结论是过程、不是结论），并走 `AICapture` 统一元信息 ——
    /// 界面不自己拼正文，否则来源类型、指纹、安全边界会各拼一份、迟早不一致。
    ///
    /// **同一份产物默认不重复存**：判定与写库都在 `AICaptureIntake.receive` 一处。
    public func saveDiagnosisNote(forceNew: Bool = false) async {
        guard notesEnabled else {
            diagnosisMessage = L(.licenseNotesNotIncluded)
            return
        }
        guard let report = diagnosisReport, !report.items.isEmpty else {
            diagnosisMessage = L(.diagnosisEmpty)
            return
        }
        do {
            let draft = AICapture.diagnosisNote(
                question: diagnosisQuestion,
                target: selectedConnection.map { "\($0.username)@\($0.endpointDescription)" } ?? "",
                context: diagnosisContext,
                report: report,
                language: effectiveLanguage
            )
            let result = try await AICaptureIntake.receive(
                draft,
                into: NoteLibrary.defaultLibrary(),
                forceNew: forceNew
            )
            switch result.outcome {
            case .saved:
                reusedCapturedNote = nil
                diagnosisMessage = L(.diagnosisNoteSaved, result.note.title)
            case .savedCopy:
                reusedCapturedNote = nil
                diagnosisMessage = L(.diagnosisNoteSavedCopy, result.note.title)
            case .reusedExisting:
                // 没重复存 ⇒ 把**已有那条**记下来，界面上给一个「打开那条」的入口。
                reusedCapturedNote = result.note
                diagnosisMessage = L(.diagnosisNoteReused, result.note.title)
            }
            await reloadNotes()
        } catch {
            diagnosisMessage = failureText(error)
        }
    }

    /// 打开「上一次没有重复存的那条」笔记（诊断面板上那个入口）。
    ///
    /// 存完把用户丢在原地、只说一句「之前存过」，等于让他自己去列表里翻 —— 入口就在这里。
    public func revealReusedCapturedNote() {
        guard let note = reusedCapturedNote else { return }
        reusedCapturedNote = nil
        selectActivityItem(.notes)
        edit(note)
    }
}

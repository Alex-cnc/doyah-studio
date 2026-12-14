import Foundation
import DoyahCore

// MARK: - 编辑器（片 `N2-4` · 人类主人令 `T-20261007-006` 第二节第六条）：装 / 存 / 附件 / 版本

extension NotesFeature {

    /// **唯一一处**把内容写进编辑器（三个 `@Published` + 权威源 spans + 正在编辑的 id）。
    ///
    /// 为什么要收成一个入口：那三个 `didSet` 是「有改动就自动保存」的判据，而这里是
    /// 「**读进来的，不是用户写的**」那道闸（`isLoadingNoteEditor`）—— 谁再自己逐个赋一次值，
    /// 就会凭空多出一串「改动」：刚点开一条笔记就被自动保存写回去一次（`L-172` 同一课）。
    /// 片 `WY-2a` 起 `spans` 也是这一处装（它没有 `didSet`，但必须与 `body` **同一批**装上——
    /// 两处分着装就会出现「正文换了、权威源还是上一条的」）。
    public func setNoteEditorContent(id: UUID?, title: String, spans: [NoteSpan], tags: String) {
        isLoadingNoteEditor = true
        noteBeingEdited = id
        noteEditorTitle = title
        noteEditorSpans = spans
        noteEditorBody = NoteBodyProjection.markdown(from: spans)
        noteEditorTags = tags
        isLoadingNoteEditor = false
        // 装进来 = 与库里一致 ⇒ 不脏，也不该再挂着上一条留下的保存状态。
        noteEditorDirty = false
        noteSaveState = .idle
        // **私密挡位跟着这一条走**（`nil` = 新建态 ⇒ 不是私密）。
        noteEditorIsPrivate = id.flatMap { identifier in notes.first { $0.id == identifier }?.isPrivate } ?? false
        // **附件索引也跟着这一条走**（`FR-NTS-NOTE-ATTACH-001`）：换一条就必须换一份清单。
        if let id {
            loadNoteAttachments(id: id)
        } else {
            noteAttachmentLoadTask?.cancel()
            noteAttachments = []
            missingNoteAttachments = []
        }
    }

    /// 从库里读一条笔记的正文权威源（读不回来 / 该列还是 v1 的 NULL ⇒ `nil`，**不猜也不兜底成空树**）。
    public func readNoteSpans(id: UUID) async -> [NoteSpan]? {
        guard notesEnabled else { return nil }
        do {
            guard let json = try await NoteLibrary.defaultLibrary().noteSpans(id: id) else { return nil }
            return Self.decodedSpans(json)
        } catch {
            // 读权威源失败**不静默**（与 `reloadNotes` 同一条口径：存储层的失败走 `errorMessage`）。
            reportFailure(error)
            return nil
        }
    }

    /// 等「读回权威源 spans」那一发**收口**（判据要确定性，不能靠 `sleep` 撞）。
    public func awaitPendingNoteSpansLoad() async {
        await noteSpansLoadTask?.value
    }

    /// 读一条笔记的附件索引，并顺手标出**文件已经不在**的那些（判据②）。
    ///
    /// 为什么「在不在」要在这里算一次而不是视图里现判：视图每帧去摸文件系统既慢又会在
    /// 外接盘拔掉时抖；读数收在一处，界面只画 `missingNoteAttachments` 给出的结论。
    public func loadNoteAttachments(id: UUID) {
        noteAttachmentLoadTask?.cancel()
        noteAttachmentLoadTask = Task { [weak self] in
            await self?.refreshNoteAttachments(id: id)
        }
    }

    public func refreshNoteAttachments(id: UUID) async {
        guard notesEnabled else { return }
        do {
            let store = NoteLibrary.defaultLibrary()
            let all = try await store.attachments(of: id)
            let missing = try await store.missingAttachments(of: id)
            guard noteBeingEdited == id else { return }   // 迟到的读数属于上一条
            noteAttachments = all
            missingNoteAttachments = missing
        } catch {
            reportFailure(error)
        }
    }

    /// 等「读附件」那一发收口（判据要确定性，不靠 `sleep` 撞）。
    public func awaitPendingNoteAttachments() async {
        await noteAttachmentLoadTask?.value
    }

    // MARK: - 新建 / 切模式 / 手动保存

    public func beginNewNote() {
        // **切走即存**（片 `N2-4`）：点「新建」就是离开手上这一条 —— 先把改动落下去再清空。
        flushNoteAutosave()
        setNoteEditorContent(id: nil, title: "", spans: [], tags: "")
        // 新建 ⇒ 正文要能写（片 `N2-3a`：`.edit` 是本片之前那一个语义）。
        editorMode = .edit
    }

    /// **双击进编辑**（片 `N2-3b`「双击编辑」· 人类主人令 `T-20261007-004` 第 4 条）——
    /// **内容区**（右栏正文那一块）双击走这一条。
    ///
    /// 内容此刻**已经在编辑器里**（单击预览 `handleNoteRowClick` 已经把它装好并置了 `.preview`）
    /// ⇒ 这里**只翻模式**：「正文那一块可不可编辑」这个值的出处必须只有一处（`NoteEditorMode`）。
    ///
    /// 空编辑器（`noteBeingEdited == nil`）双击没有对象 ⇒ 什么都不做 —— 而不是把一块空正文切成
    /// 「可编辑」让用户以为在改某一条。
    public func beginEditingCurrentNote() {
        guard noteBeingEdited != nil else { return }
        editorMode = .edit
    }

    /// **手动「保存」**（工具条那一枚）：与自动保存**同一条写路**（`writeNoteEditor`），
    /// 区别只有收尾 —— 手动保存之后编辑器清空、回到「新建态」。
    public func saveNoteFromEditor() async {
        guard notesEnabled else {
            reportStatus(L(.licenseNotesNotIncluded))
            return
        }
        // 许可那一档是**可点 + 给理由**；内容为空那一档是**灰着** —— 两句守卫的处置不同，别合并。
        guard noteEditorHasContent else { return }
        let saved = await writeNoteEditor(snapshot: noteEditorSnapshot(), automatic: false)
        if saved { beginNewNote() }
    }

    /// 编辑器那三个框**任何一个**变了都走这里：标脏 + 重排停顿计时。
    /// 装内容期间（`isLoadingNoteEditor`）不算改动 —— 那是「读进来的」，不是「用户写的」。
    public func noteEditorTextChanged() {
        guard !isLoadingNoteEditor else { return }
        noteEditorDirty = true
        noteSaveState = .pending
        scheduleNoteAutoSave()
    }

    /// 重排**停顿计时**：把上一发收掉、重开一发 —— 只有**停手之后**那一发才写库。
    ///
    /// 计时走 `Task.sleep`（挂起）：敲键盘这条路上只有「取消 + 新建一个 Task」，
    /// **没有一次同步写盘** —— 片上边界「不许把自动保存做成阻塞输入」说的就是这一条。
    func scheduleNoteAutoSave() {
        noteAutoSaveTask?.cancel()
        noteAutoSaveTask = Task { [weak self] in
            try? await Task.sleep(for: NoteAutosave.pauseWindow)
            guard !Task.isCancelled else { return }
            await self?.autosaveNoteEditor()
        }
    }

    /// 编辑器里这一份的快照（写库与「切走即存」共用的**唯一出处**）。
    ///
    /// **片 `WY-2a`**：正文那一份取的是**权威源那棵树**（`editorSpansForSave()`，宿主那一半），
    /// `body` 由它派生 —— 从此写库的两列不会各说各话。
    public func noteEditorSnapshot() -> NoteEditorSnapshot {
        NoteEditorSnapshot(
            id: noteBeingEdited, title: noteEditorTitle,
            spans: editorSpansForSave(), tags: noteEditorTags
        )
    }

    /// 手上这一份是不是**就是刚写下去的那一份**（写入期间用户还在敲 ⇒ 判假，见 `writeNoteEditor`）。
    func noteEditorMatches(_ written: NoteEditorSnapshot) -> Bool {
        written.id == noteBeingEdited
            && written.title == noteEditorTitle
            && written.spans == editorSpansForSave()
            && written.body == noteEditorBody
            && written.tags == noteEditorTags
    }

    /// **停顿即存**：停顿窗口到了 ⇒ 把编辑器里那一份落库。
    /// 三条守卫（许可 / 有内容 / 真的有改动）：一条不满足就**不动库、也不改状态**。
    @discardableResult
    public func autosaveNoteEditor() async -> Bool {
        guard notesEnabled, noteEditorDirty, noteEditorHasContent else { return false }
        return await writeNoteEditor(snapshot: noteEditorSnapshot(), automatic: true)
    }

    /// **切走即存**：离开这一条笔记之前，把手上的改动**先快照、再排进写库队列**。
    ///
    /// 为什么是「先快照」：紧接着那些入口就会改写编辑器那三个 `@Published`，而写库是异步的 ——
    /// 不快照的话写下去的是**下一条**的内容。为什么**不等它写完**：那些入口都在手势回调里。
    public func flushNoteAutosave() {
        guard noteEditorDirty, noteEditorHasContent else { return }
        noteAutoSaveTask?.cancel()
        let snapshot = noteEditorSnapshot()
        pendingNoteSnapshot = snapshot
        noteAutoSaveTask = Task { [weak self] in
            await self?.writeNoteEditor(snapshot: snapshot, automatic: true)
        }
    }

    /// 等手上那一发自动保存**收口**（停顿计时 + 写库）。
    public func awaitPendingNoteAutosave() async {
        await noteAutoSaveTask?.value
    }

    /// **唯一一条写库路**（手动「保存」与自动保存都走它）：新建 / 覆盖 + 落点 + 重读。
    ///
    /// 两条纪律：
    ///   · **编辑已有笔记保留原来源**（来源是事实，不该因为改了几个字就丢掉）；
    ///   · 失败**分两种处置**：自动保存是**后台**的 ⇒ 工具条那一枚状态 + 状态栏一句人话；
    ///     手动保存是**用户正看着**的动作 ⇒ 多一个可复制的错误框。两种都不静默。
    @discardableResult
    public func writeNoteEditor(snapshot: NoteEditorSnapshot, automatic: Bool) async -> Bool {
        noteSaveState = .saving
        // 写下去的那一份（新建那一支会补上刚落库的 id —— 见下面那句注释）。
        var written = snapshot
        do {
            let store = NoteLibrary.defaultLibrary()
            // **正文权威源**：先把 span 树编成落库那份 JSON（`NoteBody` 的编解码面 —— 与交换面同一份）。
            let spansJSON = try Self.encodedSpans(snapshot.spans)
            if let id = snapshot.id {
                let existing = notes.first { $0.id == id }
                var merged = snapshot.draft(untitled: L(.notesUntitled))
                merged.source = existing?.source ?? merged.source
                // **一次保存 = 本体 + 正文权威源 + 历史版本**（`NoteLibrary.save`）。
                _ = try await store.save(merged, spans: spansJSON, id: id)
            } else {
                let saved = try await store.save(snapshot.draft(untitled: L(.notesUntitled)), spans: spansJSON)
                // **新建这一条已经在库里了** ⇒ 编辑器改认它（`noteBeingEdited = saved.id`）：
                // 否则每一次自动保存都会**再建一条**。
                written = NoteEditorSnapshot(
                    id: saved.id, title: snapshot.title, spans: snapshot.spans, tags: snapshot.tags
                )
                noteBeingEdited = saved.id
                // **在哪个笔记本里新建就落在哪个笔记本**（队列 `L-97` 界面半第一片）：
                // 落点由 Core 给；不显式搬的话新笔记会落默认笔记本（保存成功、却找不到）。
                let destination = notesNavigation.destinationNotebookUid(for: notesScope)
                if destination != notesNavigation.directory.resolvedNotebookUid(nil) {
                    _ = try await store.move(noteIDs: [saved.id], toNotebook: destination)
                }
            }
            if written.id == noteBeingEdited {
                // 写入期间用户还在敲 ⇒ **不能**一句「干净了」把这段时间里的按键抹掉。
                if noteEditorMatches(written) {
                    noteEditorDirty = false
                    noteSaveState = .idle
                    pendingNoteSnapshot = nil
                } else {
                    noteEditorDirty = true
                    noteSaveState = .pending
                    scheduleNoteAutoSave()
                }
            }
            await reloadNotes()
            // 片 `云D`：写库成功之后入队 + 尝试上行（在线补传 / 断网留队）。
            // **私密笔记不同步**（判据②）：进队之前就拦住 —— 进队再拦等于把内容留在队列文件里。
            var shouldSync = true
            if let id = written.id {
                shouldSync = ((try? await store.isPrivate(id: id)) ?? false) != true
            }
            if let uid = written.id?.uuidString, shouldSync {
                await enqueueCloudSync(uid: uid, operation: .upsert, family: .note)
            }
            return true
        } catch {
            let reason = failureText(error)
            // **失败绝不静默**：状态那一格记住原因 —— 工具条画红、悬停给原因、状态栏把这句话说出来。
            noteSaveState = .failed(reason)
            reportStatus(L(.notesAutoSaveFailedStatus, reason))
            if !automatic { host?.reportError(reason) }
            return false
        }
    }
}

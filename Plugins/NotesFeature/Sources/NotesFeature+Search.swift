import Foundation
import DoyahCore

// MARK: - 检索 / 列表 / 组织（队列 `L-44` / `L-97` / `L-184`）

extension NotesFeature {

    // MARK: - 检索那一格

    /// **点那一枚放大镜图标 ⇒ 把搜索框浮出来**（`FR-NOTEUI-04`）。
    ///
    /// 「有个搜索图标就行，用户点击时再出现框子」那一句的机器面：图标与框子由
    /// `App/Views/SearchPresentation.swift` 的**同一呈现函数**给，状态就是这一个布尔值。
    public func revealNoteSearch() {
        noteSearchRevealed = true
    }

    /// **收起搜索**（`FR-NOTEUI-04` 判据 §三.1 ③）：ESC / 点外部 / 框里那枚 ×，三条路都走这里。
    ///
    /// **收框与清词是同一件事**：只收框不清词的话，列表还按一个**看不见的词**过滤着
    /// （症状 = 界面上没有搜索框，列表却少几条）—— 清词之后 `.task(id: notesQuery)` 会把
    /// 全量列表重查回来。
    public func collapseNoteSearch() {
        noteSearchRevealed = false
        notesQuery = ""
    }

    /// **检索结果的唯一落地出口**（队列 `L-89` ㈡ 第 8 条）。
    ///
    /// 打字比查库快：这一次的结果对应的**已经不是搜索框里的词** ⇒ 丢掉，绝不用旧结果覆盖新的。
    /// 判断只在这一处：`searchNotes()` 的两条分支都走这里（从前各写一遍）。
    ///
    /// 返回值 = 这一次**到底落了没** —— 让「迟到的结果被丢掉」这件事可以直接被断言。
    @discardableResult
    public func settleNoteSearch(_ outcome: NoteSearchOutcome, for query: String) -> Bool {
        guard query == notesQuery else { return false }
        switch outcome {
        case .results(let result):
            noteSearchState = .library(route: result.route, notes: result.notes)
            // 结果换了 ⇒ 可见列表换了 ⇒ 多选集合要跟着收。
            pruneNoteSelection()
        case .failure(let failure):
            noteSearchState = .unavailable(failure: failure)
        }
        return true
    }

    /// 一级导航的选中态入口（唯一一处）：归一（认不出的目标 ⇒ 全部）后重算检索。
    /// 为什么要重算检索：范围变了 ⇒ 上一次的结果已经不属于这一屏（同一族的老毛病见 `settleNoteSearch`）。
    public func selectNotesScope(_ scope: NotesScope) {
        // **切走即存**（片 `N2-4`）：换左栏那一行 = 离开手上这一条笔记（列表整块换掉）。
        flushNoteAutosave()
        notesScope = notesNavigation.normalized(scope, notes: notes)
        // 换了一块 ⇒ 可见列表立刻换 ⇒ 多选集合跟着收一遍。
        pruneNoteSelection()
        Task { await searchNotes() }
    }

    /// **开关的唯一入口**：打开 ⇒ 看「已收藏」；关掉 ⇒ 回到「全部」。
    ///
    /// 关掉时回「全部」而不是「上一个范围」：那一份「上一个」要么再存一个变量（第二个状态 ⇒ 又分家），
    /// 要么让开关的语义变成「临时叠加」而左栏的选中态却停在别处。当前语义一句话能说清：
    /// **开关 = 左栏那一行**。
    public func setNotesFavoriteOnly(_ on: Bool) {
        selectNotesScope(on ? .favorites : .all)
    }

    /// **浮动式书架的唯写入口**（`FR-NOTEUI-02` · 状态见 `notesShelfRevealed`）。
    ///
    /// 三条路都走它：入口那一枚图标的**悬停进入**、覆盖层自己的**悬停进入 / 离开**、
    /// 以及**点一下入口**。幂等：`guard` 掉同值写入，免得同一档状态把整棵视图树无谓地推一遍。
    public func setNotesShelfRevealed(_ revealed: Bool) {
        guard notesShelfRevealed != revealed else { return }
        notesShelfRevealed = revealed
    }

    public func notebookName(for note: Note) -> String? {
        notesNavigation.notebook(forNote: note.id.uuidString)?.name
    }

    /// **界面检索的唯一生产点**（队列 L-44）：搜索框里每变一个字就重算一次，
    /// 结果与「所走路线」都从库来（`NoteLibrary` 是笔记库的唯一入口）。
    ///
    /// 三条与「如实」有关的口径：
    /// ① **空查询不是检索**（`idle`）—— 显示已加载的列表，不编一次「查了个空串」；
    /// ② **库不存在就不开库**（`idle`）：检索不该顺手建出一个空库来；
    /// ③ **失败不说成「没找到」**（`unavailable`）：把原因照出来，列表退回全部笔记。
    public func searchNotes() async {
        let query = notesQuery
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard notesEnabled, !trimmed.isEmpty else {
            noteSearchState = .idle
            return
        }
        let library = NoteLibrary.defaultLibrary()
        guard FileManager.default.fileExists(atPath: library.fileURL.path) else {
            // 库还没建（第一次用）：一条笔记都没有，别为了搜索把它建出来。
            noteSearchState = .idle
            return
        }
        await runSearch(trimmed, for: query)
    }

    // MARK: - 收藏 / 置顶（`L-184` 第三 / 四片）

    /// **收藏 / 取消收藏一条笔记**：写库 → 重读 → 界面按重读后的事实重画。
    ///
    /// 为什么落库返回 0 行也要如实说：`setFavorite` 认不出 id 时一行都不匹配 —— 那时界面上的星
    /// 不会变（重读之后还是原样），用户点了一下没反应，必须有一句话解释，而不是静默。
    public func toggleNoteFavorite(_ note: Note) async {
        let target = !note.isFavorite
        do {
            let changed = try await NoteLibrary.defaultLibrary().setFavorite(id: note.id, target)
            if changed == 0 {
                reportStatus(L(.notesFavoriteMissing))
                await reloadNotes()
                return
            }
            await reloadNotes()
        } catch {
            reportFailure(error)
        }
    }

    /// **置顶 / 取消置顶一条笔记**：与 `toggleNoteFavorite` 同一条路（写库 → 重读 → 界面重画），
    /// 失败与「认不出这条」都不静默。
    public func toggleNotePinned(_ note: Note) async {
        let target = !note.isPinned
        do {
            let changed = try await NoteLibrary.defaultLibrary().setPinned(id: note.id, target)
            if changed == 0 {
                reportStatus(L(.notesPinnedMissing))
                await reloadNotes()
                return
            }
            await reloadNotes()
        } catch {
            reportFailure(error)
        }
    }

    // MARK: - 私密 / 历史版本

    public func refreshNotePrivateSummaries() async {
        let summaries = (try? await NoteLibrary.defaultLibrary().privateSummaries()) ?? []
        notePrivateSummaries = summaries
    }

    /// **标 / 撤私密**：标私密直接落；撤私密先弹二次确认（判据③）。
    public func toggleNotePrivacy() async {
        guard let id = noteBeingEdited else { return }
        let library = NoteLibrary.defaultLibrary()
        let current = (try? await library.isPrivate(id: id)) ?? false
        if current {
            isUnprivateConfirmPresented = true
            return
        }
        await applyPrivacy(id: id, true, confirmed: false)
    }

    /// 二次确认那一下「确认」按的入口（撤私密）。
    public func confirmUnprivateNote() async {
        guard let id = noteBeingEdited else { return }
        await applyPrivacy(id: id, false, confirmed: true)
    }

    /// 打开历史版本面板（读库，界面只画）。
    public func loadNoteVersions() async {
        guard let id = noteBeingEdited else { noteVersions = []; return }
        noteVersions = (try? await NoteLibrary.defaultLibrary().versions(of: id)) ?? []
    }

    /// **回滚到某一版**（回滚本身也生成新版本 —— 由 `NoteLibrary.rollback` 的形状保证）。
    public func rollbackNote(to version: Int) async {
        guard let id = noteBeingEdited else { return }
        flushNoteAutosave()
        do {
            guard let restored = try await NoteLibrary.defaultLibrary().rollback(id: id, to: version) else {
                reportStatus(L(.notesVersionRollbackMissing))
                return
            }
            await reloadNotes()
            loadEditorContent(restored)
            await loadNoteVersions()
            reportStatus(L(.notesVersionRolledBack))
        } catch {
            reportFailure(error)
        }
    }

    /// **打开一条私密笔记**（判据「需二次验证才可查看」）：验证不过就一个字都不装进编辑面。
    public func openPrivateNote(_ summary: NoteDatabase.PrivateNoteSummary) async {
        do {
            let outcome = try await NoteLibrary.defaultLibrary().revealPrivate(
                id: summary.id,
                authorizer: host?.notePrivacyAuthorizer() ?? DenyingNotePrivacyAuthorizer(),
                reason: L(.notesPrivateUnlockReason)
            )
            switch outcome {
            case .revealed(let payload):
                flushNoteAutosave()
                loadEditorContent(payload.note)
                editorMode = .preview
            case .denied:
                reportStatus(L(.notesPrivateDenied))
            case .notFound:
                reportStatus(L(.notesNoteMissing))
            case .notPrivate:
                if let note = notes.first(where: { $0.id == summary.id }) { loadEditorContent(note) }
            }
        } catch {
            reportFailure(error)
        }
    }

    // MARK: - 打开笔记面 / 冲突副本

    public func openNotes() {
        // 笔记有了"活动栏那一栏"这个正式的家：入口统一走切换视图，
        // 于是 Standard 下打开笔记 = 整个界面就是笔记，而不是浮一个窗口在上面。
        // Pro 不含笔记 —— 那就**照实说**，不要弹一个空面板让人以为坏了。
        guard visibleActivityItems.contains(.notes) else {
            reportStatus(L(.licenseNotesNotIncluded))
            return
        }
        selectActivityItem(.notes)
        Task { await reloadNotes() }
        refreshSyncConflicts()
    }

    /// 判据① 的「可另存」：把落败版**原样**写成一条**新笔记**（新 id、来源 = 冲突副本、逐字保留）。
    public func saveConflictCopyAsNote(_ copy: CloudConflictCopy) async {
        let payload = SyncConflictResolver.newNotePayload(from: copy, untitledFallback: L(.notesUntitled))
        do {
            let saved = try await NoteLibrary.defaultLibrary().save(
                NoteDraft(
                    title: payload.title,
                    body: payload.body,
                    source: SyncConflictResolver.source(for: copy)
                ),
                spans: payload.spans
            )
            await reloadNotes()
            noteBeingEdited = saved.id
            reportStatus(L(.notesSyncConflictSavedAsNote, payload.title))
            resolveConflictCopy(copy)
            refreshSyncConflicts()
        } catch {
            reportFailure(error)
        }
    }

    // MARK: - 重读库（这一族的总入口）

    public func reloadNotes() async {
        // 不含笔记的档位（Pro）不必读这份文件，更不该把"用户看不见的笔记"留在内存里。
        guard notesEnabled else {
            notes = []
            return
        }
        // 一次性数据边界迁移（FR-PLUG-04）：老版本的笔记库在工程数据家里，搬进笔记自己的数据家。
        // 放在「打开笔记」这条路上做（而不是启动时）：只有真要看笔记的人才付这份代价，
        // 而且迁移本身是幂等的。
        let migration = NoteStoreMigration.migrateIfNeeded()
        if migration.needsAttention {
            host?.reportError(L(.notesMigrationNeedsAttention, migration.failure ?? ""))
        } else if migration.didMigrate {
            reportStatus(L(.notesDataMigrated, migration.noteCount))
        }
        // 引擎迁移（FR-PLUG-08 第 3 批）：`notes.json` → `notes.sqlite3`。同样**幂等**。
        // 顺序不能反：先把旧文件归位（上面那条），再把它搬进库。
        let engine = NoteLibraryMigration.migrateIfNeeded()
        if engine.needsAttention {
            host?.reportError(L(.notesMigrationNeedsAttention, engine.failure ?? ""))
        } else if engine.didMigrate {
            reportStatus(L(.notesEngineMigrated, engine.noteCount))
        }
        // **旧正文迁移**（`FR-RT-11` · 片 `WY-2b`）：v1 存量笔记的正文迁成 v2 权威源 ——
        // **迁移前的全量原文先落盘备份**。同样**幂等**。
        do {
            let bodies = try await NoteLibrary.defaultLibrary().migrateLegacyBodiesIfNeeded()
            if bodies.outcome == .partial {
                // 迁移前后投影对不上 / 有行没写成 ⇒ **不许静默**（判据 ① 就靠这条出声）。
                // 显式类型标注（`detail: String`）：`check-format-arguments` 只对**能机械引用到
                // 类型**的实参做槽位交叉检查；写成内联拼接表达式就落进「类型不明」那一档。
                let detail: String = (bodies.mismatches + bodies.failures).joined(separator: " / ")
                host?.reportError(L(.notesMigrationNeedsAttention, detail))
            }
        } catch {
            reportFailure(error)
        }
        // 两层归属（队列 L-97 第二片）：一次性把「缺归属」的笔记落进默认笔记本 —— **幂等**。
        // 默认容器的名字从语言表给（Core 不许写死文案：名字是要落库、要显示给用户的数据）。
        do {
            _ = try await NoteLibrary.defaultLibrary().ensureOwnership(
                shelfName: L(.notesDefaultShelfName),
                notebookName: L(.notesDefaultNotebookName)
            )
        } catch {
            reportFailure(error)
        }
        // 两级导航的树与归属（队列 `L-97` 界面半第一片）：读一次库把「架 / 笔记本」与每条笔记的
        // 归属取回来。**先确保默认容器存在**（上面那一步），所以这里读到的目录一定是补过的。
        do {
            let library = NoteLibrary.defaultLibrary()
            let directory = try await library.notebookDirectory()
            let placements = try await library.placements()
            notesNavigation = NotesNavigation(directory: directory, placements: placements)
        } catch {
            reportFailure(error)
        }
        let outcome = await NoteLibrary.defaultLibrary().loadOutcome()
        switch outcome {
        case .loaded(let loaded):
            notes = loaded
        case .absent:
            notes = []
        case .unreadable(let failure):
            // 坏文件**如实说**：以前这里会静默回退成空列表，看着就像"笔记全没了"。
            notes = []
            host?.reportError(L(.notesFileUnreadable, failure))
        }
        // 选中态归一（队列 `L-184` 第二片起也管**标签**）：库可能刚被别的入口改过
        // ⇒ 停在已不存在的范围上会显示成空列表，被读成「笔记没了」。
        notesScope = notesNavigation.normalized(notesScope, notes: notes)
        // 列表变了，正在跑的检索要跟着重算（队列 L-44）。
        await searchNotes()
        // 列表 / 范围 / 库都变了 ⇒ 多选集合收一遍。
        pruneNoteSelection()
        // 私密那一栏与中栏列表同源（都是这份库）：标 / 撤私密之后两处必须一起变。
        await refreshNotePrivateSummaries()
        // 关联行也跟着重读：笔记被删 / 还原之后，「来源已删除」那一句要在同一轮里翻面。
        await reloadTodoLinks()
    }

    // MARK: - 删除 / 归档 / 撤销

    public func deleteNote(id: UUID) async {
        do {
            // **墓碑入口**（`IR-17`）：`changeCount == 0`（库里没有这条）会抛 `noteNotFound`，
            // 由下面那条 `catch` 如实报出来 —— 不再静默 no-op。
            //
            // **附件清单先读回来**（判据③）：墓碑只删索引行、**不动文件**，
            // 于是「这条原来挂着哪些附件」必须在这里接住，删完由界面再问一次「文件要一起删吗」。
            let receipt = try await NoteLibrary.defaultLibrary().deleteReturningAttachments(id: id, at: Date())
            if noteBeingEdited == id { beginNewNote() }
            await reloadNotes()
            if !receipt.attachments.isEmpty {
                pendingAttachmentCleanup.append(contentsOf: receipt.attachments)
            }
            // **删除也是一次内容变更**：写库成功之后入队 + 尝试上行（`IR-17` 墓碑 / `IR-21` 断网留队）。
            await enqueueCloudSync(uid: id.uuidString, operation: .delete, family: .note)
        } catch {
            reportFailure(error)
        }
    }

    /// 归档 / 取消归档一条。归档**不是删除**：不进回收站、不占回收站容量、仍可被检索到。
    public func setNoteArchived(id: UUID, _ archived: Bool) async {
        do {
            let changed = try await NoteLibrary.defaultLibrary().setArchived(id: id, archived)
            guard changed > 0 else {
                host?.reportError(L(.notesArchiveUnavailable))
                return
            }
            await reloadNotes()
            lastNoteOrganizeUndo = NoteOrganizeUndo(
                kind: archived ? .archive : .unarchive,
                noteIDs: [id]
            )
            reportStatus(archived ? L(.notesArchivedNotice) : L(.notesUnarchived))
        } catch {
            reportFailure(error)
        }
    }

    public func toggleNoteArchive(id: UUID) async {
        guard let note = notes.first(where: { $0.id == id }) else { return }
        await setNoteArchived(id: id, !note.isArchived)
    }

    /// 撤销上一次整理动作（批量删除 / 删笔记本 / 归档）。
    ///
    /// 删除档**走回收站恢复**（标签 / 附件引用 / 原归属一起回来），不是「再删一次的反向操作」——
    /// 后者在别的端改过之后会写出第三种状态（契约要的是「撤销到操作前」）。
    /// 删笔记本那一档还要先把笔记本按原 uid / 名字 / 架 / 排序位建回来。
    public func undoLastNoteOrganize() async {
        guard let undo = lastNoteOrganizeUndo else { return }
        lastNoteOrganizeUndo = nil
        do {
            let library = NoteLibrary.defaultLibrary()
            switch undo.kind {
            case .delete:
                if let notebook = undo.removedNotebook {
                    _ = try await library.createNotebook(
                        inShelf: notebook.shelfUid,
                        name: notebook.name,
                        uid: notebook.uid,
                        now: Date()
                    )
                }
                var restored = 0
                for id in undo.noteIDs
                where try await library.restoreFromTrash(id: id, at: Date()) != nil {
                    restored += 1
                }
                await reloadNotes()
                await reloadNoteTrash()
                reportStatus(L(.notesUndoRestored, restored))
            case .archive, .unarchive:
                let target = undo.kind == .archive
                for id in undo.noteIDs {
                    _ = try await library.setArchived(id: id, !target)
                }
                await reloadNotes()
            case .move:
                if let from = undo.fromNotebookUid {
                    _ = try await library.move(noteIDs: undo.noteIDs, toNotebook: from)
                }
                await reloadNotes()
            case .favorite, .pinned:
                // 这两档目前没有批量入口（收藏 / 置顶只有逐条右键）⇒ 撤销快照不会以它们出现。
                // 真出现时**如实说**「这一档还没有整批撤销」，不假装成功。
                host?.reportError(L(.notesUndoUnavailable))
            }
        } catch {
            reportFailure(error)
        }
    }

    // MARK: - 多选（`L-97` 界面半第五片）

    public func clearNoteSelection() {
        selectedNoteIDs = []
        noteSelectionAnchor = nil
    }

    /// 把多选集合对着**当前可见列表**收一遍（看不见却生效是最坏的一种）。
    /// 三个入口都调它：范围变了 / 检索落定 / 重读库。幂等、便宜（集合操作而已）。
    public func pruneNoteSelection() {
        let pruned = NoteSelectionRule.pruned(selectedNoteIDs, within: visibleNotes.map(\.id))
        if pruned != selectedNoteIDs { selectedNoteIDs = pruned }
        if let anchor = noteSelectionAnchor, !pruned.contains(anchor) { noteSelectionAnchor = nil }
    }
}

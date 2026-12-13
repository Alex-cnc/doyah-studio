import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers
import DoyahCore
import DoyahPlatform

// MARK: - 笔记

/// 笔记族（71 个函数）：抓取 / 编辑与草稿链 / 搜索 / 组织与拖拽 / 回收站入口 / 隐私 / 版本 / 附件 / 导入导出。
/// 回收站已经整块搬进 `NoteTrashStore`（状态 + 转移），这里只剩其余转移。
/// 下一批：把本族用到的 `@Published` 状态搬进 `NotesFeature`，宿主只留一个引用。
extension AppState {

    /// 把面板要给用户看的话写进备份日志。
    ///
    /// `backupRestoreLog` 是 `internal(set)`：面板「点了执行但缺目标库」这类前置拒绝
    /// 也必须**说在同一个地方**（用户看的就是这块日志），所以开一个写入口，
    /// 而不是把面板自己的提示摆到别处。
    func noteBackupLog(_ lines: [String]) {
        backupRestoreLog = lines
    }

    /// 记一次真实活动（执行查询后调用），心跳据此判断"是否空闲"。
    func noteServiceActivity(for key: ServiceKey, at date: Date = Date()) {
        serviceLastActivity[key] = date
    }

    /// 「笔记」菜单那 6 条命令的**统一前置**：先把人带到笔记面，再执行动作。
    ///
    /// 为什么必须有这一步：这 6 条也挂在 `⌘K` 面板上，而**面板是全局的**（`CommandPaletteView`
    /// 不按活动面过滤）。从前它们在数据库面 / 工作区面被点中时只改笔记面的状态
    /// （`notesScope` / `notesSearchScope` / 编辑器草稿 / 新建笔记本的请求）——
    /// 屏幕上**一个像素都不动**，正是这批命令当初那一族「点了没反应」，只是这次藏在
    /// 「状态改了、但改在看不见的地方」里（静态判据第 3 项与探针的旧落点表都看不见它）。
    ///
    /// 档位口径与 `openNotes()` 同源：不含笔记的档位（Pro）**照实说一句**，不假装切过去。
    /// 返回 `false` ⇒ 已经给过说法，调用方直接 `return`（别再执行动作）。
    func enterNotesAreaForNotesCommand() -> Bool {
        guard visibleActivityItems.contains(.notes) else {
            statusMessage = L(.licenseNotesNotIncluded)
            return false
        }
        selectActivityItem(.notes)
        return true
    }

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

    /// **点那一枚放大镜图标 ⇒ 把搜索框浮出来**（`FR-NOTEUI-04`）。
    ///
    /// 「有个搜索图标就行，用户点击时再出现框子」那一句的机器面：图标与框子由
    /// `App/Views/SearchPresentation.swift` 的**同一呈现函数**给（收起 `SearchRevealButton` /
    /// 展开 `SearchField`），状态就是这一个布尔值。
    func revealNoteSearch() {
        noteSearchRevealed = true
    }

    /// **收起搜索**（`FR-NOTEUI-04` 判据 §三.1 ③）：ESC / 点外部 / 框里那枚 ×，三条路都走这里。
    ///
    /// **收框与清词是同一件事**：只收框不清词的话，列表还按一个**看不见的词**过滤着
    /// （症状 = 界面上没有搜索框，列表却少几条）—— 清词之后 `.task(id: notesQuery)` 会把
    /// 全量列表重查回来，用户看到的就是「收起来了，列表也回来了」。
    func collapseNoteSearch() {
        noteSearchRevealed = false
        notesQuery = ""
    }

    /// **检索结果的唯一落地出口**（队列 `L-89` ㈡ 第 8 条）。
    ///
    /// 打字比查库快：这一次的结果对应的**已经不是搜索框里的词** ⇒ 丢掉，绝不用旧结果覆盖新的。
    /// 判断只在这一处：`searchNotes()` 的两条分支都走这里（从前各写一遍）。
    ///
    /// 返回值 = 这一次**到底落了没** —— 让「迟到的结果被丢掉」这件事可以直接被断言，
    /// 而不必去撞时序窗口（竞态的窗口不可控，判据不该靠运气）。
    @discardableResult
    func settleNoteSearch(_ outcome: NoteSearchOutcome, for query: String) -> Bool {
        guard query == notesQuery else { return false }
        switch outcome {
        case .results(let result):
            noteSearchState = .library(route: result.route, notes: result.notes)
            // 结果换了 ⇒ 可见列表换了 ⇒ 多选集合要跟着收（队列 `L-97` 界面半第五片）。
            pruneNoteSelection()
        case .failure(let failure):
            noteSearchState = .unavailable(failure: failure)
        }
        return true
    }

    /// 一级导航的选中态入口（唯一一处）：归一（认不出的目标 ⇒ 全部）后重算检索。
    /// 为什么要重算检索：范围变了 ⇒ 上一次的结果已经不属于这一屏（同一族的老毛病见 `settleNoteSearch`）。
    func selectNotesScope(_ scope: NotesScope) {
        // **切走即存**（片 `N2-4`）：换左栏那一行 = 离开手上这一条笔记（列表整块换掉）。
        flushNoteAutosave()
        notesScope = notesNavigation.normalized(scope, notes: notes)
        // 换了一块 ⇒ 可见列表立刻换（`.idle` 那一支不经过库）⇒ 多选集合跟着收一遍。
        pruneNoteSelection()
        Task { await searchNotes() }
    }

    /// **开关的唯一入口**：打开 ⇒ 看「已收藏」；关掉 ⇒ 回到「全部」。
    ///
    /// 关掉时回「全部」而不是「上一个范围」：那一份「上一个」要么再存一个变量（第二个状态 ⇒ 又分家），
    /// 要么让开关的语义变成「临时叠加」而左栏的选中态却停在别处（用户看到的选中态与开关不一致）。
    /// 当前语义一句话能说清：**开关 = 左栏那一行**。
    func setNotesFavoriteOnly(_ on: Bool) {
        selectNotesScope(on ? .favorites : .all)
    }

    /// **浮动式书架的唯写入口**（`FR-NOTEUI-02` · 状态见 `notesShelfRevealed`）。
    ///
    /// 三条路都走它：入口那一枚图标的**悬停进入**、覆盖层自己的**悬停进入 / 离开**
    /// （离开＝「移开收起」那一下）、以及**点一下入口**（键盘 / 精确定位的人不必悬停）。
    ///
    /// 幂等：`guard` 掉同值写入，免得同一档状态把整棵视图树无谓地推一遍（悬停事件会连发）。
    func setNotesShelfRevealed(_ revealed: Bool) {
        guard notesShelfRevealed != revealed else { return }
        notesShelfRevealed = revealed
    }

    /// **收藏 / 取消收藏一条笔记**（队列 `L-184` 第三片）：写库 → 重读 → 界面按重读后的事实重画。
    ///
    /// 为什么落库返回 0 行也要如实说：`setFavorite` 认不出 id 时一行都不匹配 —— 那时界面上的星
    /// 不会变（重读之后还是原样），用户点了一下没反应，必须有一句话解释，而不是静默。
    func toggleNoteFavorite(_ note: Note) async {
        let target = !note.isFavorite
        do {
            let changed = try await NoteLibrary.defaultLibrary().setFavorite(id: note.id, target)
            if changed == 0 {
                statusMessage = L(.notesFavoriteMissing)
                await reloadNotes()
                return
            }
            await reloadNotes()
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    /// **置顶 / 取消置顶一条笔记**（队列 `L-184` 第四片）：与 `toggleNoteFavorite` 同一条路
    /// （写库 → 重读 → 界面按重读后的事实重画），失败与「认不出这条」都不静默。
    func toggleNotePinned(_ note: Note) async {
        let target = !note.isPinned
        do {
            let changed = try await NoteLibrary.defaultLibrary().setPinned(id: note.id, target)
            if changed == 0 {
                statusMessage = L(.notesPinnedMissing)
                await reloadNotes()
                return
            }
            await reloadNotes()
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    func notebookName(for note: Note) -> String? {
        notesNavigation.notebook(forNote: note.id.uuidString)?.name
    }

    /// **界面检索的唯一生产点**（队列 L-44）：搜索框里每变一个字就重算一次，
    /// 结果与「所走路线」都从库来（`NoteLibrary` 是笔记库的唯一入口）。
    ///
    /// 三条与「如实」有关的口径：
    /// ① **空查询不是检索**（`idle`）—— 显示已加载的列表，不编一次「查了个空串」；
    /// ② **库不存在就不开库**（`idle`）：检索不该顺手建出一个空库来；
    /// ③ **失败不说成「没找到」**（`unavailable`）：把原因照出来，列表退回全部笔记。
    func searchNotes() async {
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

    func refreshNotePrivateSummaries() async {
        let summaries = (try? await NoteLibrary.defaultLibrary().privateSummaries()) ?? []
        notePrivateSummaries = summaries
    }

    /// **标 / 撤私密**：标私密直接落；撤私密先弹二次确认（判据③）。
    func toggleNotePrivacy() async {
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
    func confirmUnprivateNote() async {
        guard let id = noteBeingEdited else { return }
        await applyPrivacy(id: id, false, confirmed: true)
    }

    /// 打开历史版本面板（读库，界面只画）。
    func loadNoteVersions() async {
        guard let id = noteBeingEdited else { noteVersions = []; return }
        noteVersions = (try? await NoteLibrary.defaultLibrary().versions(of: id)) ?? []
    }

    /// **回滚到某一版**（回滚本身也生成新版本 —— 由 `NoteLibrary.rollback` 的形状保证）。
    func rollbackNote(to version: Int) async {
        guard let id = noteBeingEdited else { return }
        flushNoteAutosave()
        do {
            guard let restored = try await NoteLibrary.defaultLibrary().rollback(id: id, to: version) else {
                statusMessage = L(.notesVersionRollbackMissing)
                return
            }
            await reloadNotes()
            loadEditorContent(restored)
            await loadNoteVersions()
            statusMessage = L(.notesVersionRolledBack)
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    /// **打开一条私密笔记**（判据「需二次验证才可查看」）：验证不过就一个字都不装进编辑面。
    func openPrivateNote(_ summary: NoteDatabase.PrivateNoteSummary) async {
        do {
            let outcome = try await NoteLibrary.defaultLibrary().revealPrivate(
                id: summary.id,
                authorizer: SystemNotePrivacyAuthorizer(),
                reason: L(.notesPrivateUnlockReason)
            )
            switch outcome {
            case .revealed(let payload):
                flushNoteAutosave()
                loadEditorContent(payload.note)
                editorMode = .preview
            case .denied:
                statusMessage = L(.notesPrivateDenied)
            case .notFound:
                statusMessage = L(.notesNoteMissing)
            case .notPrivate:
                if let note = notes.first(where: { $0.id == summary.id }) { loadEditorContent(note) }
            }
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    func openNotes() {
        // 笔记有了"活动栏那一栏"这个正式的家（以前只弹一个面板）：入口统一走切换视图，
        // 于是 Standard 下打开笔记 = 整个界面就是笔记，而不是浮一个窗口在上面。
        // Pro 不含笔记 —— 那就**照实说**，不要弹一个空面板让人以为坏了。
        guard visibleActivityItems.contains(.notes) else {
            statusMessage = L(.licenseNotesNotIncluded)
            return
        }
        selectActivityItem(.notes)
        Task { await reloadNotes() }
        refreshSyncConflicts()
    }

    /// 判据① 的「可另存」：把落败版**原样**写成一条**新笔记**（新 id、来源 = 冲突副本、逐字保留）。
    func saveConflictCopyAsNote(_ copy: CloudConflictCopy) async {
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
            statusMessage = L(.notesSyncConflictSavedAsNote, payload.title)
            resolveConflictCopy(copy)
            refreshSyncConflicts()
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    func reloadNotes() async {
        // 不含笔记的档位（Pro）不必读这份文件，更不该把"用户看不见的笔记"留在内存里。
        guard notesEnabled else {
            notes = []
            return
        }
        // 一次性数据边界迁移（FR-PLUG-04）：老版本的笔记库在工程数据家里，搬进笔记自己的数据家。
        // 放在「打开笔记」这条路上做（而不是启动时）：只有真要看笔记的人才付这份代价，
        // 而且迁移本身是幂等的 —— 搬过一次之后这里只是两次 fileExists 的开销。
        let migration = NoteStoreMigration.migrateIfNeeded()
        if migration.needsAttention {
            errorMessage = L(.notesMigrationNeedsAttention, migration.failure ?? "")
        } else if migration.didMigrate {
            statusMessage = L(.notesDataMigrated, migration.noteCount)
        }
        // 引擎迁移（FR-PLUG-08 第 3 批）：`notes.json` → `notes.sqlite3`。同样**幂等** ——
        // 库已在就一个字节都不动，所以常态下这一步只是两次 fileExists 的开销。
        // 顺序不能反：先把旧文件归位（上面那条），再把它搬进库。
        let engine = NoteLibraryMigration.migrateIfNeeded()
        if engine.needsAttention {
            errorMessage = L(.notesMigrationNeedsAttention, engine.failure ?? "")
        } else if engine.didMigrate {
            statusMessage = L(.notesEngineMigrated, engine.noteCount)
        }
        // **旧正文迁移**（`FR-RT-11` · 片 `WY-2b`）：v1 存量笔记的正文（Markdown 文本、`spans` 为
        // `NULL`）迁成 v2 权威源（span 树）—— **迁移前的全量原文先落盘备份**
        //（`note-bodies-backup.json`，同名在盘则顺延 `-2`）。同样**幂等**：库里每条都有 `spans`
        // 之后，这一步只是一次 `SELECT … WHERE spans IS NULL` 的开销。
        do {
            let bodies = try await NoteLibrary.defaultLibrary().migrateLegacyBodiesIfNeeded()
            if bodies.outcome == .partial {
                // 迁移前后投影对不上 / 有行没写成 ⇒ **不许静默**（判据 ① 就靠这条出声）。
                // 显式类型标注（`detail: String`）：`check-format-arguments.py` 只对**能机械引用到
                // 类型**的实参做槽位交叉检查（`%@` ↔ String）；写成内联拼接表达式就落进「类型不明」
                // 那一档、要另占预算（`Scripts/format-argument-dispositions.json`）。本处从内联改成
                // 具名 + 标注 ⇒ 预算回到 130 以内、且槽位对账真的跑了（台账 v1.324 记）。
                let detail: String = (bodies.mismatches + bodies.failures).joined(separator: " / ")
                errorMessage = L(.notesMigrationNeedsAttention, detail)
            }
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
        // 两层归属（队列 L-97 第二片）：一次性把「缺归属」的笔记落进默认笔记本 —— **幂等**，
        // 常态下这一步只是两次 SELECT 的开销。默认容器的名字从语言表给（Core 不许写死文案：
        // 名字是要落库、要显示给用户的数据）。
        do {
            _ = try await NoteLibrary.defaultLibrary().ensureOwnership(
                shelfName: L(.notesDefaultShelfName),
                notebookName: L(.notesDefaultNotebookName)
            )
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
        // 两级导航的树与归属（队列 `L-97` 界面半第一片）：读一次库把「架 / 笔记本」与每条笔记的归属
        // 取回来。**先确保默认容器存在**（上面那一步），所以这里读到的目录一定是补过的。
        do {
            let library = NoteLibrary.defaultLibrary()
            let directory = try await library.notebookDirectory()
            let placements = try await library.placements()
            notesNavigation = NotesNavigation(directory: directory, placements: placements)
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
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
            errorMessage = L(.notesFileUnreadable, failure)
        }
        // 选中态归一（队列 `L-184` 第二片起也管**标签**）：库可能刚被别的入口改过
        //（笔记本删了 / 换过库 / 这个标签下最后一条被删了）⇒ 停在已不存在的范围上会显示成空列表，
        // 被读成「笔记没了」。判断要拿**刚读回来的**那份笔记 —— 上面那条加载之后才做得了。
        notesScope = notesNavigation.normalized(notesScope, notes: notes)
        // 列表变了，正在跑的检索要跟着重算（队列 L-44）—— 否则刚存下的那条在搜索结果里
        // 永远不出现、刚删掉的那条还在结果里。空查询时这一步只是把状态置回 `.idle`。
        await searchNotes()
        // 列表 / 范围 / 库都变了 ⇒ 多选集合收一遍（看不见的条目不许留在集合里）。
        pruneNoteSelection()
        // 私密那一栏与中栏列表同源（都是这份库）：标 / 撤私密之后两处必须一起变，
        // 少刷一处就会出现「列表里没了、私密那一栏也没有」这种藏起来的效果。
        await refreshNotePrivateSummaries()
        // 关联行也跟着重读：笔记被删 / 还原之后，「来源已删除」那一句要在同一轮里翻面
        // （判据④；链接行不级联删，所以这一句由**读的一方**现判）。
        await reloadTodoLinks()
    }

    /// **唯一一处**把内容写进编辑器（三个 `@Published` + 权威源 spans + 正在编辑的 id）。
    ///
    /// 为什么要收成一个入口：那三个 `didSet` 是「有改动就自动保存」的判据，而这里是
    /// 「**读进来的，不是用户写的**」那道闸（`isLoadingNoteEditor`）—— 谁再自己逐个赋一次值，
    /// 就会凭空多出一串「改动」：刚点开一条笔记就被自动保存写回去一次（`L-172` 同一课）。
    /// 片 `WY-2a` 起 `spans` 也是这一处装（它没有 `didSet`，但必须与 `body` **同一批**装上——
    /// 两处分着装就会出现「正文换了、权威源还是上一条的」）。
    func setNoteEditorContent(id: UUID?, title: String, spans: [NoteSpan], tags: String) {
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
        // **附件索引也跟着这一条走**（`FR-NTS-NOTE-ATTACH-001`）：换一条就必须换一份清单，
        // 否则「切到 B 却看见 A 的附件」—— 与正文串内容同一族的错。
        if let id {
            loadNoteAttachments(id: id)
        } else {
            noteAttachmentLoadTask?.cancel()
            noteAttachments = []
            missingNoteAttachments = []
        }
    }

    /// 从库里读一条笔记的正文权威源（读不回来 / 该列还是 v1 的 NULL ⇒ `nil`，**不猜也不兜底成空树**）。
    func readNoteSpans(id: UUID) async -> [NoteSpan]? {
        guard notesEnabled else { return nil }
        do {
            guard let json = try await NoteLibrary.defaultLibrary().noteSpans(id: id) else { return nil }
            return Self.decodedSpans(json)
        } catch {
            // 读权威源失败**不静默**（与 `reloadNotes` 同一条口径：存储层的失败走 `errorMessage`，
            // 不新造一句文案键）。
            errorMessage = ErrorPresenter.message(for: error)
            return nil
        }
    }

    /// 等「读回权威源 spans」那一发**收口**（判据要确定性，不能靠 `sleep` 撞 —— 与
    /// `awaitPendingNoteAutosave()` 同一条理由）。
    func awaitPendingNoteSpansLoad() async {
        await noteSpansLoadTask?.value
    }

    /// 读一条笔记的附件索引，并顺手标出**文件已经不在**的那些（判据②）。
    ///
    /// 为什么「在不在」要在这里算一次而不是视图里现判：视图每帧去摸文件系统既慢又会在
    /// 外接盘拔掉时抖；读数收在一处，界面只画 `missingNoteAttachments` 给出的结论。
    func loadNoteAttachments(id: UUID) {
        noteAttachmentLoadTask?.cancel()
        noteAttachmentLoadTask = Task { [weak self] in
            await self?.refreshNoteAttachments(id: id)
        }
    }

    func refreshNoteAttachments(id: UUID) async {
        guard notesEnabled else { return }
        do {
            let store = NoteLibrary.defaultLibrary()
            let all = try await store.attachments(of: id)
            let missing = try await store.missingAttachments(of: id)
            guard noteBeingEdited == id else { return }   // 迟到的读数属于上一条
            noteAttachments = all
            missingNoteAttachments = missing
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    /// 等「读附件」那一发收口（判据要确定性，不靠 `sleep` 撞 —— 与 `awaitPendingNoteSpansLoad` 同一条理由）。
    func awaitPendingNoteAttachments() async {
        await noteAttachmentLoadTask?.value
    }

    func beginNewNote() {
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
    /// ⇒ 这里**只翻模式**：再装一遍内容不会出错，但会把「谁装的」变成两处，而
    /// 「正文那一块可不可编辑」这个值的出处必须只有一处（`NoteEditorMode` 头注释同一条纪律）。
    ///
    /// 空编辑器（`noteBeingEdited == nil`：没点过任何一条 / 刚 `beginNewNote()` 过）双击没有对象
    /// ⇒ 什么都不做 —— 而不是把一块空正文切成「可编辑」让用户以为在改某一条。
    func beginEditingCurrentNote() {
        guard noteBeingEdited != nil else { return }
        editorMode = .edit
    }

    /// **手动「保存」**（工具条那一枚）：与自动保存**同一条写路**（`writeNoteEditor`），
    /// 区别只有收尾 —— 手动保存之后编辑器清空、回到「新建态」（本片之前的口径，一字未改）。
    func saveNoteFromEditor() async {
        guard notesEnabled else {
            statusMessage = L(.licenseNotesNotIncluded)
            return
        }
        // 许可那一档是**可点 + 给理由**（Pro 档要点得到「本档不含笔记」这句人话）；
        // 内容为空那一档是**灰着** —— 两句守卫的处置不同，别合并。
        guard noteEditorHasContent else { return }
        let saved = await writeNoteEditor(snapshot: noteEditorSnapshot(), automatic: false)
        if saved { beginNewNote() }
    }

    /// 「笔记」菜单那三条导出：**这一半只管问路径**（`NSSavePanel`），落盘那一半是 `exportNotes(_:to:)`。
    ///
    /// 为什么拆开（与 `exportReceipts` 同一条口径）：面板是模态的，无人值守的机器上不该弹；
    /// 而「导出的那份到底对不对」要能拿**同一个写盘函数**、只把路径换成临时文件来判 ——
    /// 判据 `Tests/NoteArchiveTests` 走的正是 `NoteLibrary` 那条同一的取数 / 编码路。
    func exportNotesPanel(_ kind: NoteArchiveFormat.Kind) {
        guard notesEnabled else {
            statusMessage = L(.licenseNotesNotIncluded)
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
    func exportNotes(_ kind: NoteArchiveFormat.Kind, to url: URL) async -> Bool {
        do {
            let library = NoteLibrary.defaultLibrary()
            let package = try await library.archivePackage()
            guard !package.notes.isEmpty else {
                statusMessage = L(.notesExportEmpty)
                return false
            }
            // 导出产物用的是**宿主语境优先**的语言（`effectiveLanguage`）：本机语境被外部宿主
            // 覆盖时，导出文本与界面同语言；`language` 只表示用户偏好档，口径见 L-13。
            let language = LocalizationManager.shared.effectiveLanguage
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
            statusMessage = L(.notesExported, package.notes.count, url.lastPathComponent)
            return true
        } catch {
            errorMessage = L(.notesExportFailed, ErrorPresenter.message(for: error))
            return false
        }
    }

    /// 「笔记」菜单的「导入备份包…」：问路径，然后把解码 + 写回交给 `importNotes(from:)`。
    func importNotesPanel() {
        guard notesEnabled else {
            statusMessage = L(.licenseNotesNotIncluded)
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
    func importNotes(from url: URL) async -> Bool {
        do {
            let data = try Data(contentsOf: url)
            let report = try await NoteLibrary.defaultLibrary().importArchive(data)
            await reloadNotes()
            statusMessage = L(.notesImported, report.restored, report.skippedPrivateExisting)
            return true
        } catch let failure as NoteArchiveFailure {
            if case .unsupportedFormatVersion(let found, let supported) = failure {
                errorMessage = importVersionRefusedMessage(found: found, supported: supported)
            } else {
                errorMessage = L(.notesImportFailed, failure.description)
            }
            return false
        } catch {
            errorMessage = L(.notesImportFailed, ErrorPresenter.message(for: error))
            return false
        }
    }

    /// 编辑器那三个框**任何一个**变了都走这里：标脏 + 重排停顿计时。
    /// 装内容期间（`isLoadingNoteEditor`）不算改动 —— 那是「读进来的」，不是「用户写的」。
    func noteEditorTextChanged() {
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
    /// **片 `WY-2a`**：正文那一份取的是**权威源那棵树**（`editorSpansForSave()`），`body` 由它派生 ——
    /// 从此写库的两列不会各说各话（`NoteDatabase.setNoteSpans` 把这条写进了它的口径里）。
    func noteEditorSnapshot() -> NoteEditorSnapshot {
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
    /// 三条守卫（许可 / 有内容 / 真的有改动）：一条不满足就**不动库、也不改状态** ——
    /// 空编辑器上不许凭空写出一条空笔记来。
    @discardableResult
    func autosaveNoteEditor() async -> Bool {
        guard notesEnabled, noteEditorDirty, noteEditorHasContent else { return false }
        return await writeNoteEditor(snapshot: noteEditorSnapshot(), automatic: true)
    }

    /// **切走即存**：离开这一条笔记之前，把手上的改动**先快照、再排进写库队列**。
    ///
    /// 为什么是「先快照」：紧接着那些入口（点另一行 / 换范围 / 换模块 / 新建）就会改写编辑器
    /// 那三个 `@Published`，而写库是异步的 —— 不快照的话写下去的是**下一条**的内容。
    /// 为什么**不等它写完**：那些入口都在手势回调里（同步的），等 = 把交互卡在写盘上。
    /// 需要确定收口的地方只有两处：机器判据（`awaitPendingNoteAutosave()`）与
    /// 「重新打开这一条时优先用它」那份快照（`pendingNoteSnapshot`）。
    func flushNoteAutosave() {
        guard noteEditorDirty, noteEditorHasContent else { return }
        noteAutoSaveTask?.cancel()
        let snapshot = noteEditorSnapshot()
        pendingNoteSnapshot = snapshot
        noteAutoSaveTask = Task { [weak self] in
            await self?.writeNoteEditor(snapshot: snapshot, automatic: true)
        }
    }

    /// 等手上那一发自动保存**收口**（停顿计时 + 写库）。
    ///
    /// 生产路径不需要「等」—— 它是后台的；需要确定性的只有机器判据：
    /// 「切走即存」之后要断言「内容已经在库里」，不能靠 `sleep` 去撞（撞早了就是假绿）。
    func awaitPendingNoteAutosave() async {
        await noteAutoSaveTask?.value
    }

    /// **唯一一条写库路**（手动「保存」与自动保存都走它）：新建 / 覆盖 + 落点 + 重读。
    ///
    /// 两条纪律：
    ///   · **编辑已有笔记保留原来源**（来源是事实，不该因为改了几个字就丢掉 —— 本片之前的口径）；
    ///   · 失败**分两种处置**：自动保存是**后台**的（验收判据④：全程无弹窗）⇒ 工具条那一枚状态
    ///     ＋ 状态栏一句人话；手动保存是**用户正看着**的动作 ⇒ 多一个可复制的错误框（既有口径）。
    ///   两种都不静默（验收判据⑥）。
    @discardableResult
    func writeNoteEditor(snapshot: NoteEditorSnapshot, automatic: Bool) async -> Bool {
        noteSaveState = .saving
        // 写下去的那一份（新建那一支会补上刚落库的 id —— 见下面那句注释）。
        var written = snapshot
        do {
            let store = NoteLibrary.defaultLibrary()
            // **正文权威源**：先把 span 树编成落库那份 JSON（`NoteBody` 的编解码面 —— 与交换面同一份，
            // 不另起一套序列化）。编不出来就抛，走下面失败那一条，绝不静默写半份。
            let spansJSON = try Self.encodedSpans(snapshot.spans)
            if let id = snapshot.id {
                let existing = notes.first { $0.id == id }
                var merged = snapshot.draft(untitled: L(.notesUntitled))
                merged.source = existing?.source ?? merged.source
                // **一次保存 = 本体 + 正文权威源 + 历史版本**（`NoteLibrary.save`）：
                // 版本记在两次写都完成之后，回滚才有「保存当时那一份」可取（`FR-NTS-NOTE-VERSION-001`）。
                _ = try await store.save(merged, spans: spansJSON, id: id)
            } else {
                let saved = try await store.save(snapshot.draft(untitled: L(.notesUntitled)), spans: spansJSON)
                // **新建这一条已经在库里了** ⇒ 编辑器改认它（`noteBeingEdited = saved.id`）：
                // 否则每一次自动保存都会**再建一条**（敲一会儿就多出好几条几乎一样的笔记）。
                written = NoteEditorSnapshot(
                    id: saved.id, title: snapshot.title, spans: snapshot.spans, tags: snapshot.tags
                )
                noteBeingEdited = saved.id
                // **在哪个笔记本里新建就落在哪个笔记本**（队列 `L-97` 界面半第一片）：
                // 落点由 Core 给（`destinationNotebookUid`：在笔记本里 ⇒ 那个；全部 / 架 ⇒ 默认笔记本）。
                // 不显式搬的话新笔记会落默认笔记本 —— 用户在「笔记本B1」里新建一条，
                // 它却出现在另一个笔记本里（保存成功、却找不到，这是最难自证的一类）。
                let destination = notesNavigation.destinationNotebookUid(for: notesScope)
                if destination != notesNavigation.directory.resolvedNotebookUid(nil) {
                    _ = try await store.move(noteIDs: [saved.id], toNotebook: destination)
                }
                // 新建这一支的正文权威源已在 `store.save` 里同一个调用写完（上面那一支的理由逐字适用）。
            }
            if written.id == noteBeingEdited {
                // 写入期间用户还在敲（`await` 那一瞬主 actor 是让出来的）⇒ **不能**一句「干净了」
                // 把这段时间里的按键抹掉：手上这一份与刚写下去的那一份不一样就保持「脏」并重排。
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
            // 编辑器已经换到别的笔记上（`written.id != noteBeingEdited`）：这一发写的是**上一条**的
            // 收尾 ⇒ 当前编辑器那份「脏 / 净」由它自己的改动说了算，这里一个字都不碰。
            await reloadNotes()
            // 片 `云D`：写库成功之后入队 + 尝试上行（在线补传 / 断网留队，`IR-16` / `IR-21`）。
            // **同步失败不打扰保存**（笔记已在本地库 = 唯一事实源）。
            // **私密笔记不同步**（`FR-NTS-NOTE-PRIVACY-001` 判据②）：进队之前就拦住 ——
            // 进队再拦等于把内容留在队列文件里，那是同一处泄漏换了个位置。
            var shouldSync = true
            if let id = written.id {
                shouldSync = ((try? await store.isPrivate(id: id)) ?? false) != true
            }
            if let uid = written.id?.uuidString, shouldSync {
                await enqueueCloudSync(uid: uid, operation: .upsert)
            }
            return true
        } catch {
            let reason = ErrorPresenter.message(for: error)
            // **失败绝不静默**（判据⑥）：状态那一格记住原因 —— 工具条画红、悬停给原因、
            // 状态栏把这句话说出来；手动保存再加一个可复制的框（既有口径，自动保存那条不弹）。
            noteSaveState = .failed(reason)
            statusMessage = L(.notesAutoSaveFailedStatus, reason)
            if !automatic { errorMessage = reason }
            return false
        }
    }

    func deleteNote(id: UUID) async {
        do {
            // **墓碑入口**（`IR-17`）：`changeCount == 0`（库里没有这条）会抛 `noteNotFound`，
            // 由下面那条 `catch` 如实报出来 —— 不再静默 no-op（`T-20261009-161/162`）。
            //
            // **附件清单先读回来**（`FR-NTS-NOTE-ATTACH-001` 判据③）：墓碑只删索引行、**不动文件**，
            // 于是「这条原来挂着哪些附件」必须在这里接住，删完由界面再问一次「文件要一起删吗」。
            // 不问就把清单丢掉 = 文件变成谁也找不到的孤儿（占地方、还可能含敏感内容）。
            let receipt = try await NoteLibrary.defaultLibrary().deleteReturningAttachments(id: id, at: Date())
            if noteBeingEdited == id { beginNewNote() }
            await reloadNotes()
            if !receipt.attachments.isEmpty {
                pendingAttachmentCleanup.append(contentsOf: receipt.attachments)
            }
            // **删除也是一次内容变更**：写库成功之后入队 + 尝试上行（`IR-17` 墓碑 / `IR-21` 断网留队）。
            // 契约 v3.96 新纪律：墓碑上行 `rev` 必须 +1 —— 由 `flush` 的 `.delete` 那一支用
            // `nextRevision(for:)` 落实（否则另一端持更高 `rev` 的副本会把删除 LWW 覆盖回来）。
            await enqueueCloudSync(uid: id.uuidString, operation: .delete)
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    /// 归档 / 取消归档一条。归档**不是删除**：不进回收站、不占回收站容量、仍可被检索到。
    func setNoteArchived(id: UUID, _ archived: Bool) async {
        do {
            let changed = try await NoteLibrary.defaultLibrary().setArchived(id: id, archived)
            guard changed > 0 else {
                errorMessage = L(.notesArchiveUnavailable)
                return
            }
            await reloadNotes()
            lastNoteOrganizeUndo = NoteOrganizeUndo(
                kind: archived ? .archive : .unarchive,
                noteIDs: [id]
            )
            statusMessage = archived ? L(.notesArchivedNotice) : L(.notesUnarchived)
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    func toggleNoteArchive(id: UUID) async {
        guard let note = notes.first(where: { $0.id == id }) else { return }
        await setNoteArchived(id: id, !note.isArchived)
    }

    /// 撤销上一次整理动作（批量删除 / 删笔记本 / 归档）。
    ///
    /// 删除档**走回收站恢复**（标签 / 附件引用 / 原归属一起回来），不是「再删一次的反向操作」——
    /// 后者在别的端改过之后会写出第三种状态（契约要的是「撤销到操作前」）。
    /// 删笔记本那一档还要先把笔记本按原 uid / 名字 / 架 / 排序位建回来，否则恢复的笔记会落默认笔记本。
    func undoLastNoteOrganize() async {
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
                await noteTrash.reload()
                statusMessage = L(.notesUndoRestored, restored)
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
                errorMessage = L(.notesUndoUnavailable)
            }
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    /// **改默认落页**（设置面板的**唯一**写入口）—— `FR-NTS-ALL-HOME-001` · 概设 §15.17。
    ///
    /// 三件事刻意**不做**（逐条对契约，别顺手加）：
    ///  ① **不把当前这一屏切过去**：改偏好 ≠ 现在跳页，下一次冷启动才生效
    ///     （契约 ①「改完在**冷启动**落在所选页」）；
    ///  ② **不动库**：不落库、不产生版本、不碰笔记 / 待办条数与完成态（契约 ③）；
    ///  ③ **不动 `notesModule`**：本条只写偏好那一格。
    func setNoteLandingPage(_ page: NoteLandingPage) {
        guard page != noteLandingPage else { return }
        noteLandingPage = page
        NoteLandingPage.store(page)
    }

    /// 切「看哪一屏」（笔记 / 待办）。切到待办时**读一次库** —— 与 `openNotes()` 同一条：
    /// 界面上能看见的东西必须来自库，不能来自上一次的残留（`todos` 是内存态，库才是事实）。
    func setNotesModule(_ module: NotesModule) {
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

    /// **笔记 ⇒ 任务**（判据①：只造新任务，原笔记一个字节都不改）。
    ///
    /// 「新建到可见」的那一下在这里：写完库立刻 `reloadTodos()` —— 清单里当场多一行，
    /// 不需要用户再按一次刷新（概设 §15.14 与清单那一条同一纪律）。
    func createTodoFromNote(_ note: Note) async {
        guard notesEnabled else {
            statusMessage = L(.licenseNotesNotIncluded)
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
            await enqueueCloudSync(uid: saved.id.uuidString, family: .todo)
            statusMessage = L(.todoLinkCreatedTodo, TodoPresentation.title(saved) ?? L(.notesUntitled))
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    /// **任务 ⇒ 笔记**（判据①：只造新笔记，原任务一个字节都不改）。
    func createNoteFromTodo(_ todo: Todo) async {
        guard notesEnabled else {
            statusMessage = L(.licenseNotesNotIncluded)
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
            statusMessage = L(.todoLinkCreatedNote, note.title)
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    /// 点「删除」：把要删的东西摆到确认框上，**先不落库**。
    ///
    /// 判据的落点（`TestsUISnapshot/NotesLayoutProbeTests.swift`）：调它之后**条目数不变** ——
    /// 真正的库动作在 `confirmNoteRemoval()`。这就是「破坏性操作先问一次」那句话的机械形状：
    /// 点删除 ⇒ 只挂请求；确认 ⇒ 才 `deleteNote` / `deleteTodo`；取消 ⇒ 库一个字节不动。
    func requestNoteRemoval() {
        switch notesModule {
        case .notes:
            let ids = selectedNoteIDs
            guard !ids.isEmpty else {
                // **不许静默**（人类主人真机点验缺陷 `T-20261009-161`）：没有选中任何一条时
                // 给一句人话。改前这里 `pendingNoteRemoval = nil; return` —— 不弹框、不提示、
                // 什么都不发生，用户看到的就是"点了删除没反应"。
                pendingNoteRemoval = nil
                statusMessage = L(.notesRemoveNoSelection)
                return
            }
            let subject = ids.count == 1
                ? (notes.first { $0.id == ids.first }?.title ?? "")
                : ""
            pendingNoteRemoval = NoteRemovalPrompt.request(target: .notes(Array(ids)), subject: subject)
            // **先读附件条数**（`FR-NTS-NOTE-ATTACH-001` 判据③）：确认框那句正文要说「这条挂着 N 个附件，
            // 删笔记不动文件」。读库是异步的，所以这里发一发，框上那句话随读数更新。
            Task { await loadAttachmentsForPendingRemoval() }
        case .todos:
            guard let id = todoEditingID else {
                pendingNoteRemoval = nil
                statusMessage = L(.notesRemoveNoSelection)
                return
            }
            let subject = todos.first { $0.id == id }?.title ?? ""
            pendingNoteRemoval = NoteRemovalPrompt.request(target: .todo(id), subject: subject)
        }
    }

    /// 退出口（按 ESC / 点框外 / 点「取消」）：只收掉请求，库一个字节不动。
    func cancelNoteRemoval() {
        pendingNoteRemoval = nil
    }

    /// 用户在确认框里点了「删除」：**这才落库**，然后重读库。
    func confirmNoteRemoval() async {
        guard let request = pendingNoteRemoval else { return }
        pendingNoteRemoval = nil
        switch request.target {
        case .notes(let ids):
            pendingAttachmentCleanup = []
            for id in ids { await deleteNote(id: id) }
            // **一步可撤销**（`FR-NTS-NOTE-ORG-001` ② / 契约 §15.5「整理类操作可整体撤销」）：
            // 删掉的这几条现在都在回收站里 ⇒ 撤销 = 按快照恢复（标签 / 附件引用 / 原归属一起回来），
            // 不是「再执行一次反向操作」（那会在别的端改过之后写出第三种状态）。
            lastNoteOrganizeUndo = ids.isEmpty ? nil : NoteOrganizeUndo(kind: .delete, noteIDs: ids)
            noteAttachmentsForDeletion = [:]
            // **附件文件另行确认**（判据③）：上面那些 `deleteNote` 只把清单攒起来，一个文件都没删。
            // 这里只负责把框挂出来 —— 「保留」与「一起删」两个出口都是人按的。
            isAttachmentCleanupPresented = !pendingAttachmentCleanup.isEmpty
        case .todo(let id):
            await deleteTodo(id: id)
        }
    }

    /// **② 写笔记**：切到笔记面并新开一篇。
    ///
    /// 两件事各走**既有**的单一入口 —— `setNotesModule(.notes)`（切面，内含「切走即存」那一步，
    /// 所以切面不丢手上这条的字）与 `beginNewNote()`（清空编辑器 + 进 `.edit`）；
    /// 本函数自己不碰库、也不自己拼编辑器内容。
    ///
    /// **为什么不带日期实参**：笔记不像待办那样挂在某一天上（`Note` 没有截止日）——
    /// 把日期塞进标题 / 正文就是替产品发明一条「日期怎么写进笔记」的口径，而那条口径**没有单据**。
    func writeNote() {
        setNotesModule(.notes)
        beginNewNote()
    }

    /// 菜单要的那份「能移到哪」——**规则与顺序只在 Core 一处**（`NotebookMovePrompt.targets`）。
    /// 界面不自己拼清单：拼一份就会出现「菜单里有、树上没有」这种分家（`L-97` 同一课）。
    func noteMoveTargets(for noteIDs: [UUID]) -> [NotebookMoveTarget] {
        NotebookMovePrompt.targets(
            directory: notesNavigation.directory,
            placements: notesNavigation.placements,
            noteIDs: noteIDs
        )
    }

    /// 把若干条笔记移到目标笔记本（契约 §2.12 第 4 条：**只改归属、不刷新 `updatedAt`**）。
    /// 已经待在目标笔记本里的那几条**不写库** —— 视图那一侧不给选，这里是第二道；
    /// 白写一次会让「位置不是内容」这条口径变成一句空话。
    func moveNotes(_ noteIDs: [UUID], toNotebook notebookUid: String) async {
        let moves = noteIDs.filter { notesNavigation.notebookUid(forNote: $0.uuidString) != notebookUid }
        guard !moves.isEmpty else { return }
        do {
            _ = try await NoteLibrary.defaultLibrary().move(noteIDs: moves, toNotebook: notebookUid)
            await reloadNotes()
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    /// 点在笔记行上：处置**全在 Core**（`NoteSelectionRule.clicked`），这里只搬运结果。
    /// `modifiers` 由视图从当前事件读（Core 不认识 AppKit）—— 视图不许自己判修饰键：
    /// 判一次就会出现「⇧ 点了也在编辑器里换了一条」这种两处不一致。
    func handleNoteRowClick(_ note: Note, modifiers: NoteSelectionModifiers) {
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
            // 两种都会**覆盖编辑器里的内容** ⇒ 先把手上这份落下去（验收判据①/②）。
            flushNoteAutosave()
            // **单击 = 预览**（片 `N2-3a`「单击预览」· 人类主人令 `T-20261007-004` 第三节第 3 条）：
            // 这一条的内容进右栏，但**正文只读**。Core 只给「要不要打开这一条」（`outcome.edited`），
            // 「打开成看 / 打开成改」是界面这一侧的事 ⇒ 模式在这里定点。
            loadEditorContent(target)
            editorMode = .preview
        }
    }

    func clearNoteSelection() {
        selectedNoteIDs = []
        noteSelectionAnchor = nil
    }

    /// 把多选集合对着**当前可见列表**收一遍（口径见 Core 那段注释：看不见却生效是最坏的一种）。
    /// 三个入口都调它：范围变了 / 检索落定 / 重读库。幂等、便宜（集合操作而已）。
    func pruneNoteSelection() {
        let pruned = NoteSelectionRule.pruned(selectedNoteIDs, within: visibleNotes.map(\.id))
        if pruned != selectedNoteIDs { selectedNoteIDs = pruned }
        if let anchor = noteSelectionAnchor, !pruned.contains(anchor) { noteSelectionAnchor = nil }
    }

    /// 右键某一行的「移动…」/ 拖某一行时**带走哪些**（口径 ③：在选中集合里 ⇒ 整捆）。
    func noteMoveIDs(for note: Note) -> [UUID] {
        NoteSelectionRule.draggedNoteIDs(
            clicked: note.id,
            selection: selectedNoteIDs,
            ordered: visibleNotes.map(\.id)
        )
    }

    /// 拖拽载荷（**唯一生产点**）：视图不自己拼字符串（拼法与解法不一致的症状是「拖过去什么都没发生」，
    /// 而拖拽失败**没有任何报错**）。
    func noteDragPayload(for note: Note) -> String {
        NoteDragPayload.encode(noteMoveIDs(for: note))
    }

    /// 拖到某个笔记本上：解载荷 → 现算计划 → 一条都不用动就不写库（给一句人话）。
    func handleNoteDrop(payload: String?, into notebookUid: String) async {
        guard let payload else { return }
        await dropNotes(NoteDragPayload.decode(payload), into: notebookUid)
    }

    /// 落点（拖拽与批量移动共用这一条路 —— 不新写第二条写库路）。
    ///
    /// 计划由 Core 算：已经在目标里的那几条**不在 `movingNoteIDs` 里**（位置不是内容，白写一次
    /// 会让契约 §2.12 第 4 条那句「移动不刷新 `updatedAt`」变成空话）；整捆都已在 ⇒ 不写库、
    /// 给一句人话（静默什么都不发生是最坏的一种）。
    func dropNotes(_ noteIDs: [UUID], into notebookUid: String) async {
        guard !noteIDs.isEmpty else { return }
        let plan = NoteDropRule.plan(
            noteIDs: noteIDs,
            toNotebook: notebookUid,
            directory: notesNavigation.directory,
            placements: notesNavigation.placements
        )
        guard !plan.isNoop else {
            statusMessage = L(NoteSelectionPrompt.alreadyThereKey, plan.targetNotebookName)
            return
        }
        await moveNotes(plan.movingNoteIDs, toNotebook: plan.targetNotebookUid)
    }

    /// **新建笔记本**（入口）：落点由 Core 按**当前范围**给（架里 ⇒ 那个架；笔记本里 ⇒ 它所属的架；
    /// 全部 ⇒ 默认架）。从某一行的右键进来时用 `inShelf` 显式指定那一行自己的架 ——
    /// 右键一个架却把笔记本建到别处，是「点了没反应」之外最让人困惑的一种。
    /// 一个架都没有 ⇒ **不弹框**，只给一句人话（弹一个落不了地的框是把两种事实混成一件）。
    func beginNewNotebook(inShelf shelfUid: String? = nil) {
        let directory = notesNavigation.directory
        let destination: String?
        if let shelfUid {
            destination = directory.shelf(uid: shelfUid)?.uid
        } else {
            destination = NotebookCreation.destinationShelfUid(for: notesScope, directory: directory)
        }
        guard let destination else {
            statusMessage = L(NotebookCreation.noShelfKey)
            return
        }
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

    /// 菜单要的那份「这个笔记本能挪到哪些架」——**规则与顺序只在 Core 一处**
    /// （`NotebookShelfMovePrompt.targets`）：界面不自己拼清单，拼一份就会出现
    /// 「菜单里有、树上没有」这种分家（`L-97` 同一课）。
    func notebookShelfMoveTargets(for notebookUid: String) -> [NotebookShelfMoveTarget] {
        NotebookShelfMovePrompt.targets(notebookUid: notebookUid, directory: notesNavigation.directory)
    }

    /// 把一个笔记本挪到另一个架（落库只改 `shelf_uid` + 排序位；**不碰** `createdAt` /
    /// `isDefault`，也不碰里面的笔记）。
    ///
    /// 落库前的守卫走 Core 的 `moveDestination`（**唯一一处判定**）：认不出的笔记本 /
    /// 认不出的目标架 / 已经在该架 ⇒ 不写库。视图那一侧本来就不给点（清单里 `isSelectable`
    /// 由同一个 `isCurrent` 算出来），这里是第二道；白写一次库只是把「点了没反应」从界面挪到库里。
    func moveNotebook(uid: String, toShelf shelfUid: String) async {
        guard let destination = NotebookShelfMovePrompt.moveDestination(
            notebookUid: uid,
            targetShelfUid: shelfUid,
            directory: notesNavigation.directory
        ) else { return }
        do {
            _ = try await NoteLibrary.defaultLibrary().moveNotebook(uid: uid, toShelf: destination)
            await reloadNotes()
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    /// 把当前维护计划**存进笔记**（含逐条状态与理由、以及"没看懂的行"）。
    ///
    /// 为什么要存"被拒绝的条目"：那是**过程事实** —— 不记下来，下次模型还会提同一个被限流拒绝的计划，
    /// 而用户已经拒绝过一次了。
    ///
    /// 判重走**唯一入口** `AICaptureIntake`（队列 `L-138`）：从前这里直接 `upsert`，
    /// 而 `maintenanceNote` 又没给指纹 —— 「同一份产物只存一条」对维护计划**结构上不适用**。
    /// 现在与诊断面板同形：默认不重复存、显式要副本才存第二份。
    ///
    /// - Parameter forceNew: 显式要副本（界面上的「再存一份」）。
    func saveMaintenanceNote(forceNew: Bool = false) async {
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
                language: LocalizationManager.shared.effectiveLanguage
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
                // 没重复存 ⇒ 把**已有那条**记下来，界面上给一个「打开那条」的入口（与诊断面板同形）。
                reusedCapturedNote = result.note
                maintenanceMessage = L(.diagnosisNoteReused, result.note.title)
            }
            await reloadNotes()
        } catch {
            maintenanceMessage = ErrorPresenter.message(for: error)
        }
    }

    /// 把当前诊断结果**存进笔记**（DOYAH-10 的界面入口）。
    ///
    /// 只收**采纳的条目**（被拒绝的结论是过程、不是结论），并走 `AICapture` 统一元信息 ——
    /// 界面不自己拼正文，否则来源类型、指纹、安全边界会各拼一份、迟早不一致。
    ///
    /// **同一份产物默认不重复存**（队列 `L-134`，依据 `Q14=A`）：判定与写库都在
    /// `AICaptureIntake.receive` 一处 —— 这里从前自己算过一遍同指纹、算完却照样存第二份，
    /// 于是「只存一条」谁也不负责。要副本必须走 `forceNew`（界面上单独一颗按钮）。
    func saveDiagnosisNote(forceNew: Bool = false) async {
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
                language: LocalizationManager.shared.effectiveLanguage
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
            diagnosisMessage = ErrorPresenter.message(for: error)
        }
    }

    /// 打开「上一次没有重复存的那条」笔记（诊断面板上那个入口）。
    ///
    /// 存完把用户丢在原地、只说一句「之前存过」，等于让他自己去列表里翻 —— 入口就在这里。
    func revealReusedCapturedNote() {
        guard let note = reusedCapturedNote else { return }
        reusedCapturedNote = nil
        selectActivityItem(.notes)
        edit(note)
    }
}

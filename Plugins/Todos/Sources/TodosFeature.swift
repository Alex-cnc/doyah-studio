import Foundation
import Combine
import DoyahCore
import DoyahPlatform

/// 宿主要替待办族做的事（**方向：待办族 ⇒ 宿主**，只在需要宿主能力时回调）。
///
/// 与连接族同一套手法：用协议而不是把 `AppState` 传进来 —— 传具体类等于把宿主焊死在插件里。
/// 这里只有 9 条能力，一眼看得出待办族到底向宿主借了什么：
/// 报状态 / 报错 / 取文案 / 翻人话 / 笔记是否授权 / 删除确认框 / 系统提醒投递 / 云同步 / 改期落点。
@MainActor
public protocol TodosHost: AnyObject {
    func reportStatus(_ text: String)
    func reportError(_ text: String)
    func text(_ key: LKey, _ arguments: [CVarArg]) -> String
    func errorText(for error: Error) -> String
    var isNotesEnabled: Bool { get }
    var pendingNoteRemoval: NoteRemovalRequest? { get set }
    var reminderDeliverer: ReminderDelivering { get }
    func enqueueCloudSync(uid: String, operation: SyncOperation, family: SyncFamily) async
    func applyReschedule() async
}

public extension TodosHost {
    /// 上行默认是 `upsert`：待办的绝大多数写入都是「这一条变了」，`delete` 只有墓碑那一支。
    func enqueueCloudSync(uid: String, family: SyncFamily) async {
        await enqueueCloudSync(uid: uid, operation: .upsert, family: family)
    }
}

/// 待办族：清单 / 编辑器 / 五列就地改 / 日历 / 提醒 / 与笔记的联动。
///
/// 状态与操作都在这里，宿主只留一个 `let todosFeature` 与一组转发（视图调用点不动）。
/// 为什么搬：这些状态原先与 SQL 编辑器、连接、Agent 挤在同一个 `AppState` 里（3,828 有效行 /
/// 602 成员）；改一处待办要在上万行里找，而且这一族压根拔不出来 —— 现在它可以单独编译、单独判。
@MainActor
public final class TodosFeature: ObservableObject {

    public weak var host: TodosHost?

    /// 取一条本地化文案（插件不许直接碰宿主的 `L` / `LocalizationManager`）。
    private func L(_ key: LKey, _ arguments: CVarArg...) -> String {
        host?.text(key, arguments) ?? ""
    }

    public init() {}

    /// 从库里读回来的任务（**创建时间正序**，与 `NoteLibrary.todos()` 同源）。
    /// 分区只经 Core 的 `TodoPresentation.sections`（本文件不自己 `filter` 两遍 —— 那正是分家现场）。
    @Published public var todos: [Todo] = []
    @Published public var todoEditorTitle = ""
    @Published public var todoEditorHasDue = false
    @Published public var todoEditorDueAt = Date()
    @Published public var todoEditorPriority: TodoPriority = .normal
    @Published public var todoEditorTags = ""
    /// 编辑面里那一格「重复」的草稿（`FR-NTS-TODO-LIST-001` 的第四个本体字段；`nil` = 不重复）。
    /// 与标题 / 标签一样是**编辑器草稿**：进编辑态时从库里那一份灌进来（`edit(_:)`），
    /// 新建态清空（`beginNewTodo`），保存时随 `saveTodoFromEditor()` 一起写回。
    /// **归一不在这里**：`TodoRepeat.normalized()` 是唯一一处（界面只负责选，选完存的是归一后的值）。
    @Published public var todoEditorRepeat: TodoRepeat?
    /// 编辑面里那一格「备注」的正文本（**纯文本、允换行**；契约 `Todo.note` · 片 `TD-NOTE`）。
    /// 与标题 / 标签一样是**编辑器草稿**：进编辑态时从库里那一份灌进来（`edit(_:)`），
    /// 新建态清空（`beginNewTodo`），保存时随 `saveTodoFromEditor()` 一起写回。
    @Published public var todoEditorNote = ""
    /// **已完成分区默认折叠**（`FR-NOTE-36` 原文）—— 折叠状态是界面状态，默认值由 Core 给
    /// （`TodoSectionKind.isCollapsedByDefault`），这里不写第二遍。
    @Published public var todoCompletedExpanded = !TodoSectionKind.completed.isCollapsedByDefault
    /// 清单按什么排（三档；默认档由 Core 给 —— `TodoSort.Order.defaultOrder`）。
    /// 上屏的是**档位本身**，界面拿它去 `TodoQuery.board` 换一屏；本文件不自己排。
    @Published public var todoSortOrder: TodoSort.Order = .defaultOrder
    /// 清单只留哪一档（五档；默认「全部」）。
    @Published public var todoFilter: TodoFilter = .defaultFilter
    /// 清单怎么归堆（四档；默认「不分组」= 与界面半第一片同形）。
    @Published public var todoGroupBy: TodoGroupBy = .defaultGroupBy
    /// 清单的**本地关键字检索词**（片 `TD-LIST-1` · 派单 `T-20261009-026` 的 B4）。
    ///
    /// 与 `todoFilter` / `todoSortOrder` / `todoGroupBy` **同类**（界面状态，住 `AppState`）：
    /// 切一个字只重画这一屏（`todoBoard` 重算），**不重读库、不写库** —— 清单与日历仍看同一份
    /// `todos`（`FR-NOTE-39`）。判定本身在 Core（`TodoSearch`），这里只存那个词。
    @Published public var todoSearchText = ""
    /// **只读详情**看的是哪一条（片 `TD-LIST-1` 的 A6；`nil` = 没在看详情）。
    ///
    /// 与 `todoBeingEdited` 是**互斥的两态**：点清单里的一行 ⇒ 这一格被设上（只读详情）；
    /// 显式「编辑」（行的右键 / 左区那枚「编辑」）⇒ 这一格清掉、进编辑器。两态同时只可能有一个非空
    /// （`todoDetailTodo` 的口径），所以右栏不必自己判「谁优先」。
    @Published public var todoDetailID: UUID?
    /// 中栏看哪一档（清单 / 日历）—— `L-184` ⑤「`L-100` 待办沿用同一骨架（中栏在清单 / 日历间切）」。
    @Published public var todoPane: TodoPane = .defaultPane
    /// 日历看月还是看周。
    @Published public var todoCalendarView: TodoCalendarView = .initial
    /// 日历翻到的那一天（月视图看它所在的月、周视图看它所在的周）。
    /// **参照时刻由界面给**：`TodoCalendar` 自己一律不读系统时钟（同一条纪律，见那份文件的四条口径）。
    @Published public var todoCalendarAnchor: Date = Date()
    /// 点中的那一天（`nil` = 还没点过 —— 当天任务区如实显示空态，不替用户选一天）。
    @Published public var todoCalendarSelectedDay: Date?
    /// 正在改期的那一条（`nil` = 没开改期框）。
    @Published public var todoRescheduleDraft: TodoRescheduleDraft?
    /// 「提醒」区当前选中的档位（**界面状态**；默认档由 Core 给）。
    @Published public var todoReminderPreset: ReminderPreset = ReminderPreset.presetDefault
    /// 系统通知权限那一档（端侧唯一的读数处写它；读不出来 ⇒ 未决）。
    @Published public var reminderPermission: ReminderPermission = .notDetermined
    /// 库里所有提醒，按**所属任务 id** 索引（清单行那枚小铃铛与「提醒」区读同一份）。
    @Published public var todoReminders: [UUID: Reminder] = [:]
    /// 正在就地改的那一行（`nil` = 没有一行在改）。
    /// **一行只一个**：两行同时在改就有两份草稿、两条写路，判据①「同一次写入」在形状上就不成立。
    @Published public var todoInlineEditingID: UUID?
    @Published public var todoInlineTitle = ""
    @Published public var todoInlineHasDue = false
    @Published public var todoInlineDueAt = Date()
    @Published public var todoInlinePriority: TodoPriority = .normal
    @Published public var todoInlineTags = ""
    /// 删掉的那一条的完整快照（删前抓；撤销时原样写回）。
    /// 只留**最近一次**：需求给的是「当场的那个撤销」，不是回收站（理由见 `TodoRemovalUndo`）。
    @Published public var todoUndoRemoval: TodoRemovalUndo?
    /// 库里的全部链接（界面一次读齐 —— 「对方还在不在」靠它与 `notes` / `todos` 现算）。
    /// **判据⑤ 的前提**：链接行不随对象级联删，所以对象没了这一行还在，快照就还在。
    @Published public var todoNoteLinks: [TodoNoteLink] = []
    /// 正在编辑的那一条（`nil` = 新建）。
    @Published public var todoBeingEdited: UUID? = nil

    /// 读任务（`NoteLibrary.todos()`：**库不存在 ⇒ 空表**，不顺手建库 —— 那条纪律在门面里）。
    public func reloadTodos() async {
        guard (host?.isNotesEnabled ?? false) else {
            todos = []
            return
        }
        do {
            todos = try await NoteLibrary.defaultLibrary().todos()
        } catch {
            todos = []
            host?.reportError(host?.errorText(for: error) ?? "")
        }
        // 关联行随任务一起重读：清单 / 详情里那句「来自笔记 / 已生成任务」不能比任务本身落后一轮。
        await reloadTodoLinks()
    }

    public func beginNewTodo() {
        todoBeingEdited = nil
        // 新建态 = 编辑器那一屏：把「只读详情」那一格清掉（否则右栏还画着上一次点开的那一条的详情）。
        todoDetailID = nil
        todoEditorTitle = ""
        todoEditorHasDue = false
        todoEditorDueAt = Date()
        todoEditorPriority = .normal
        todoEditorTags = ""
        todoEditorRepeat = nil
        todoEditorNote = ""
    }

    /// 进就地改：草稿从**库里那一份**灌进来（与编辑面 `edit(_:)` 同一条纪律：
    /// 草稿永远是某个已知状态的拷贝，不是界面自己攒的）。
    public func beginTodoInlineEdit(_ todo: Todo) {
        todoInlineEditingID = todo.id
        todoInlineTitle = todo.title
        todoInlineHasDue = todo.dueAt != nil
        todoInlineDueAt = todo.dueAt ?? Date()
        todoInlinePriority = todo.priority
        todoInlineTags = todo.tags.joined(separator: " ")
    }

    /// 退出就地改（Esc / 改到一半点别处）：**什么都不写**。
    public func cancelTodoInlineEdit() {
        todoInlineEditingID = nil
    }

    /// 就地改的提交：五列**一次写完**，仍是一次 `upsert`（同一次写入、同一行）。
    ///
    /// 认不出的 id（那一行已被别处删掉）⇒ 静默收起草稿，**不假装改成了**。
    public func commitTodoInlineEdit() async {
        guard (host?.isNotesEnabled ?? false) else {
            host?.reportStatus(L(.licenseNotesNotIncluded))
            return
        }
        guard let id = todoInlineEditingID,
              var value = todos.first(where: { $0.id == id }) else {
            todoInlineEditingID = nil
            return
        }
        let now = Date()
        value = TodoInlineEdit.settingTitle(todoInlineTitle, on: value, now: now)
        value = TodoInlineEdit.settingDueAt(todoInlineHasDue ? todoInlineDueAt : nil, on: value, now: now)
        value = TodoInlineEdit.settingPriority(todoInlinePriority, on: value, now: now)
        value = TodoInlineEdit.settingTags(todoInlineTags, on: value, now: now)
        do {
            _ = try await NoteLibrary.defaultLibrary().upsert(value)
            todoInlineEditingID = nil
            await reloadTodos()
            await host?.enqueueCloudSync(uid: value.id.uuidString, family: .todo)
        } catch {
            host?.reportError(host?.errorText(for: error) ?? "")
        }
    }

    /// 优先级那一列的直接入口（判据①「五列都可改」的第五格之外的那一格）：
    /// 点行上的优先级 ⇒ 三档菜单 ⇒ **只改这一格**，一次 `upsert`、不经过编辑面。
    public func setTodoPriorityInline(_ todo: Todo, _ priority: TodoPriority) async {
        guard (host?.isNotesEnabled ?? false) else {
            host?.reportStatus(L(.licenseNotesNotIncluded))
            return
        }
        guard priority != todo.priority else { return }
        do {
            let value = TodoInlineEdit.settingPriority(priority, on: todo)
            _ = try await NoteLibrary.defaultLibrary().upsert(value)
            await reloadTodos()
            await host?.enqueueCloudSync(uid: value.id.uuidString, family: .todo)
        } catch {
            host?.reportError(host?.errorText(for: error) ?? "")
        }
    }

    /// 撤销上一次删除：同 id、同全部字段写回（一次 `upsert`，不产生第二条）。
    public func undoLastTodoRemoval() async {
        guard (host?.isNotesEnabled ?? false) else {
            host?.reportStatus(L(.licenseNotesNotIncluded))
            return
        }
        guard let undo = todoUndoRemoval else { return }
        do {
            let restored = undo.restored()
            _ = try await NoteLibrary.defaultLibrary().upsert(restored)
            todoUndoRemoval = nil
            await reloadTodos()
            await reloadReminders()
            host?.reportStatus(L(.todoRemovalUndone))
            await host?.enqueueCloudSync(uid: restored.id.uuidString, family: .todo)
        } catch {
            host?.reportError(host?.errorText(for: error) ?? "")
        }
    }

    /// 切档：**取值与归一都来自 Core**（`TodoRepeat.defaultValue(for:)`），这里只接受那一个结果。
    public func setTodoEditorRepeatMode(_ mode: TodoRepeatMode) {
        // 同档位再点一次不该把用户已经调好的次数重置掉 —— 只在**真的换档**时换值。
        if todoEditorRepeatMode == mode { return }
        todoEditorRepeat = TodoRepeat.defaultValue(for: mode)
    }

    /// 间隔次数（1...30；`< 1` 归一在 Core，界面只给合法范围）。
    public func setTodoEditorRepeatCount(_ count: Int) {
        guard let current = todoEditorRepeat, current.rule == .interval else { return }
        todoEditorRepeat = TodoRepeat(
            rule: .interval,
            intervalCount: max(1, count),
            intervalUnit: current.intervalUnit
        ).normalized()
    }

    /// 间隔单位（天 / 周）。
    public func setTodoEditorRepeatUnit(_ unit: ReminderUnit) {
        guard let current = todoEditorRepeat, current.rule == .interval else { return }
        todoEditorRepeat = TodoRepeat(
            rule: .interval,
            intervalCount: current.intervalCount,
            intervalUnit: unit
        ).normalized()
    }

    /// 周内某一天的开 / 关。**一天都不剩时保持最后一天**（不是把规则清空）：
    /// 清空是「不重复」那一档的事，这里只是勾选 —— 静默变成「不重复」会让用户以为勾掉了没生效。
    public func toggleTodoEditorRepeatWeekday(_ weekday: Int) {
        guard let current = todoEditorRepeat, current.rule == .weekly else { return }
        var days = current.weekdays
        if let index = days.firstIndex(of: weekday) {
            guard days.count > 1 else { return }
            days.remove(at: index)
        } else {
            days.append(weekday)
        }
        todoEditorRepeat = TodoRepeat.weekly(days)
    }

    /// **点清单里的一行 ⇒ 只读详情**（片 `TD-LIST-1` · 派单 `T-20261009-026` 的 A6）。
    ///
    /// 与 `edit(_:)` 明确分开（**只读 ≠ 编辑**）：这里只把「看哪一条」记下来，**不进编辑态**
    /// （清掉 `todoBeingEdited`）—— 于是右栏出的是 `TodoDetailView`（无编辑控件），
    /// 而不是把同一份数据灌进编辑器（那样「点一下」就等于「可改」，是这一片要挡掉的形状）。
    public func showTodoDetail(_ todo: Todo) {
        todoBeingEdited = nil
        todoDetailID = todo.id
    }

    /// 保存（新建 / 编辑）。三条纪律：
    ///  ① **完成态与完成时刻只认库里那一份**（门面 `upsert` 保证）⇒ 「打开一条已完成的任务、
    ///     改个标题、保存」不会把它静默改回未完成；
    ///  ② **清截止是显式动作**：界面那枚「有截止时间」关掉时 `dueAt` 写 `nil`
    ///     （截止时间跟着调用方走 —— 门面就是这么定的）；
    ///  ③ 新建那条的 `createdAt` / `updatedAt` 由 `Todo` 的默认值给（改的那条显式刷新 `updatedAt`）。
    public func saveTodoFromEditor() async {
        guard (host?.isNotesEnabled ?? false) else {
            host?.reportStatus(L(.licenseNotesNotIncluded))
            return
        }
        guard todoEditorHasContent else { return }
        let title = todoEditorTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let tags = todoEditorTags
            .split(whereSeparator: { $0 == " " || $0 == "," || $0 == "，" })
            .map(String.init)
        var value = todoBeingEdited.flatMap { id in todos.first { $0.id == id } } ?? Todo(title: title)
        value.title = title
        value.dueAt = todoEditorHasDue ? todoEditorDueAt : nil
        value.priority = todoEditorPriority
        value.tags = tags
        // 重复规则：存的是**归一后**的那一份（`TodoRepeat.normalized()`；`nil` = 不重复）。
        value.repeatRule = todoEditorRepeat?.normalized()
        value.note = todoEditorNote
        if todoBeingEdited != nil { value.updatedAt = Date() }
        do {
            _ = try await NoteLibrary.defaultLibrary().upsert(value)
            await reloadTodos()
            await host?.enqueueCloudSync(uid: value.id.uuidString, family: .todo)
            beginNewTodo()
        } catch {
            host?.reportError(host?.errorText(for: error) ?? "")
        }
    }

    /// 完成 / 重开。`FR-NOTE-36`：完成态切换**不丢**原始截止时间 —— 那条纪律在库里
    /// （写路只有 `setDone` 一条，它碰不到 `due_at` 那一列），这里只调它。
    /// 认不出的 id ⇒ 门面回 `0` ⇒ **如实说一句**，不假装改成了。
    public func toggleTodoDone(_ todo: Todo) async {
        guard (host?.isNotesEnabled ?? false) else {
            host?.reportStatus(L(.licenseNotesNotIncluded))
            return
        }
        do {
            let changed = try await NoteLibrary.defaultLibrary().setDone(id: todo.id, !todo.done)
            if changed == 0 { host?.reportStatus(L(.todoMissing)) }
            await reloadTodos()
            // 完成 / 重开也是任务本体的一次变更 ⇒ 与保存走同一条上行（判据②「同一条链路」）。
            if changed > 0 { await host?.enqueueCloudSync(uid: todo.id.uuidString, family: .todo) }
        } catch {
            host?.reportError(host?.errorText(for: error) ?? "")
        }
    }

    public func deleteTodo(id: UUID) async {
        guard (host?.isNotesEnabled ?? false) else {
            host?.reportStatus(L(.licenseNotesNotIncluded))
            return
        }
        do {
            // 系统的通知**不归库的级联管**（`ON DELETE CASCADE` 只清库里的行）⇒ 删任务时
            // 同批把它已经排上的那一条撤掉（库与通知中心两处必须一起变）。
            let pending = todoReminders[id]
            // **删除可撤销**（`FR-NTS-TODO-LIST-002` 判据③）：删之前把那一行整份留下 ——
            // 撤回来的必须是同一条（同 id、同备注、同重复规则、同标签），不是「一条新的同名任务」。
            if let removed = todos.first(where: { $0.id == id }) {
                todoUndoRemoval = TodoRemovalUndo(todo: removed)
            }
            try await NoteLibrary.defaultLibrary().deleteTodo(id: id)
            if let pending { await host?.reminderDeliverer.cancel(id: pending.id) }
            if todoBeingEdited == id { beginNewTodo() }
            // 删掉的正是右栏详情那一条 ⇒ 收掉那一屏（不然右栏会画一条已经不在库里的任务）。
            if todoDetailID == id { todoDetailID = nil }
            await reloadTodos()
            await reloadReminders()
            // 墓碑上行（`IR-17`）：队列只记「欠哪一条删」，正文不需要（`flush` 现造墓碑行）。
            await host?.enqueueCloudSync(uid: id.uuidString, operation: .delete, family: .todo)
        } catch {
            host?.reportError(host?.errorText(for: error) ?? "")
        }
    }

    public func reloadTodoLinks() async {
        guard (host?.isNotesEnabled ?? false) else {
            todoNoteLinks = []
            return
        }
        do {
            todoNoteLinks = try await NoteLibrary.defaultLibrary().links()
        } catch {
            // 读链接失败**不许**把上一次的读数留着（那会画出已经不存在的「来自笔记」行）；
            // 也不弹错 —— 清单 / 笔记本身是好的，这一屏只是少一行关联。
            todoNoteLinks = []
        }
    }

    /// **行内右键那一枚「删除」的入口**（片 `A5-DEL` · 派单 `T-20261009-038`）：把**被点的那一条**待办
    /// 摆到**同一个**确认框上，先不落库。
    ///
    /// 为什么另开一个「按 id」的入口而不复用 `requestNoteRemoval()`：那个函数按 `notesModule` 分流、
    /// 待办那一支取的是 `todoEditingID`（编辑器里那一条）—— 而行内右键发生在清单 / 日历那一栏，与
    /// 「正在编辑哪一条」无关，硬塞进去会把「右键的那条」与「编辑器那条」糊成一个（右键删 A、确认删 B）。
    /// 出口与 `requestNoteRemoval()` 的 `.todos` 分支**同一处**（`NoteRemovalPrompt.request`）——
    /// 待办的三处删除入口（左区顶部 / 编辑面 / 行内右键）由此全经确认框。
    /// 判据：`TestsUISnapshot/NotesLayoutProbeTests.swift`（点删除后条目数不变，直到确认）。
    public func requestTodoRemoval(id: UUID) {
        let subject = todos.first { $0.id == id }?.title ?? ""
        host?.pendingNoteRemoval = NoteRemovalPrompt.request(target: .todo(id), subject: subject)
    }

    /// 「提醒」区那一份合成状态（**唯一合成处** = `ReminderEntry.make`；视图不许自己拼一份）。
    ///
    /// 参照时刻与偏移都由端侧给（Core 不读表）—— 与 `todoWindow` 共用**同一个** `todoZoneOffsetMillis`。
    public func todoReminderEntry(for todo: Todo) -> ReminderEntry {
        ReminderEntry.make(
            dueAt: todo.dueAt,
            preset: todoReminderPreset,
            existing: todoReminders[todo.id]?.spec,
            permission: reminderPermission,
            now: Date(),
            zoneOffsetMillis: todoZoneOffsetMillis
        )
    }

    /// 换档位（四档）。切档**不写库、不排通知** —— 它只换「下一次点『挂提醒』会用哪一档」。
    public func setTodoReminderPreset(_ preset: ReminderPreset) {
        todoReminderPreset = preset
    }

    /// 换排序档（三档）。切档**不重读库、不改任何一条数据** —— 它只换一屏的画法。
    public func setTodoSortOrder(_ order: TodoSort.Order) {
        todoSortOrder = order
    }

    /// 换筛选档（五档）。
    public func setTodoFilter(_ filter: TodoFilter) {
        todoFilter = filter
    }

    /// 换分组档（四档）。
    public func setTodoGroupBy(_ groupBy: TodoGroupBy) {
        todoGroupBy = groupBy
    }

    /// 切中栏（清单 / 日历）。切档**不重读库** —— 两档看的是同一份 `todos`
    /// （`FR-NOTE-39` 的唯一事实源：日历不另存任务，也就没有第二份内存态可同步）。
    public func setTodoPane(_ pane: TodoPane) {
        todoPane = pane
    }

    /// 切月 / 周。
    public func setTodoCalendarView(_ view: TodoCalendarView) {
        todoCalendarView = view
    }

    /// 翻页：月视图整月翻、周视图整周翻（`delta` 正负都收）。
    /// 日期算术一律走 `TodoCalendar`（本文件不自己 `date(byAdding:)` —— 那正是第二套算术的起点）。
    public func shiftTodoCalendar(_ delta: Int) {
        let calendar = Calendar.current
        switch todoCalendarView {
        case .month:
            let parts = calendar.dateComponents([.year, .month], from: todoCalendarAnchor)
            guard let year = parts.year, let month = parts.month,
                  let shifted = TodoCalendar.shiftMonth(year: year, month: month, delta: delta),
                  let anchor = TodoCalendar.firstDate(year: shifted.year, month: shifted.month, calendar: calendar)
            else { return }
            todoCalendarAnchor = anchor
        case .week:
            guard let anchor = TodoCalendar.shift(
                days: delta * TodoCalendar.columns,
                from: todoCalendarAnchor,
                calendar: calendar
            ) else { return }
            todoCalendarAnchor = anchor
        }
    }

    /// 「今天」：翻回今天**并选中它**（日历上最常用的一跳）。
    public func todoCalendarGoToday() {
        let today = TodoCalendar.calendarDay(of: Date(), calendar: .current)
        todoCalendarAnchor = today
        todoCalendarSelectedDay = today
    }

    /// 点某一天：锚点跟着走（翻月之后，选中态不该留在上个月里）。
    public func selectTodoCalendarDay(_ date: Date) {
        let day = TodoCalendar.calendarDay(of: date, calendar: .current)
        todoCalendarAnchor = day
        todoCalendarSelectedDay = day
    }

    /// 这一格是不是选中那一天（「同一天」只有 `TodoCalendar.calendarDay` 一处判据）。
    public func isTodoCalendarSelected(_ cell: TodoCalendarCell) -> Bool {
        guard let selected = todoCalendarSelectedDay else { return false }
        return TodoCalendar.calendarDay(of: selected, calendar: .current) == cell.date
    }

    /// 这一格是不是今天。
    public func isTodoCalendarToday(_ cell: TodoCalendarCell) -> Bool {
        TodoCalendar.calendarDay(of: Date(), calendar: .current) == cell.date
    }

    /// **① 选中日直接新建**：把新建态摆成「截止 = 该日 09:00」，再交给**既有**的那份编辑器草稿。
    ///
    /// 三条口径：
    ///  ① **不新开写路**：本函数只摆草稿（`beginNewTodo()` 那几格 + 截止那两格），
    ///     落库仍是编辑器那一条（`saveTodoFromEditor()` → 门面 `upsert`）；
    ///  ② **日期换算走 Core**（`TodoCalendar.moment`）：本文件不自己拼 `DateComponents` ——
    ///     与 `calendarDay` / `shift(days:)` 同一条纪律，端侧再拼一份就是第二套「09:00 是哪一刻」；
    ///  ③ **没选中那天 ⇒ 不预填截止**：日历「不替用户选一天」（`todoCalendarSelectedDay` 头注释），
    ///     这一支就退化成普通的新建，而不是替他把截止挂到「今天」上。
    public func newTodoOn(selectedDay day: Date?) {
        beginNewTodo()
        guard let day,
              let due = TodoCalendar.moment(
                  hour: Self.calendarNewTodoHour, minute: 0, on: day, calendar: .current
              )
        else { return }
        todoEditorHasDue = true
        todoEditorDueAt = due
    }

    /// 拖拽载荷（**唯一生产点**：视图不自己拼字符串 —— 拼法与解法不一致时拖拽会静默失败）。
    public func todoDragPayload(_ todo: Todo) -> String {
        TodoDragPayload.encode(todo.id)
    }

    /// 把一行**拖到日历的某一格** = 改期到那一天（`FR-NTS-TODO-STATE-001` 判据③）。
    ///
    /// 三条口径：
    ///  ① **写路不新开**：摆一份改期草稿再走 `applyReschedule()` —— 与清单 / 日历上那张改期框
    ///     是同一条 `upsert`（判据①「同一次写入、同一事务」）。这里若自己再 `upsert` 一次，
    ///     就会出现「拖拽改期」和「改期框」两条写路，迟早一处刷新一处不刷新；
    ///  ② **钟点沿用原截止**（`TodoOccurrence.momentMatching`）：拖拽只改日子，不该顺手把 09:00 改成 00:00；
    ///  ③ **拖拽只可能是整串那一档**：拖拽没有「问哪一头」的交互位 —— 要「只改这一天」走行上那枚改期。
    public func rescheduleTodo(_ todo: Todo, to day: Date) async {
        let dueAt = TodoOccurrence.momentMatching(day, like: todo.dueAt, calendar: .current)
        todoRescheduleDraft = TodoRescheduleDraft(id: todo.id, dueAt: dueAt, day: nil, scope: .initial)
        await host?.applyReschedule()
    }

    /// 落点入口：解载荷 → 找到那一条 → 交给上面那一条路。解不出 ⇒ 什么都不做（不猜是哪一条）；
    /// 认得出 id 但库里已经没有它 ⇒ 如实说一句（与改期框那一支同一句，不假装改成了）。
    public func handleTodoDrop(payload: String?, on day: Date) async {
        guard let id = TodoDragPayload.decode(payload) else { return }
        guard let todo = todos.first(where: { $0.id == id }) else {
            host?.reportStatus(L(.todoMissing))
            return
        }
        await rescheduleTodo(todo, to: day)
    }
    /// 清单那一族共用的**参照窗口**（今天零点 / 明天零点 / 下周一零点）。
    ///
    /// 分工：**App 层可以读系统时钟**（它就是端侧），**边界换算仍只有 `TodoWindow.of` 一处**
    /// （Core 里不读时钟，与提醒 / 日历同一条纪律）。端侧只提供「今天这个日历日 + 时区偏移」两样，
    /// 与对侧 `NotesViewModel.todoWindow()` 同口径。
    public var todoWindow: TodoWindow {
        let now = Date()
        let offset = todoZoneOffsetMillis
        let today = ReminderSchedule.dateOfEpoch(
            epochMillis: Int(now.timeIntervalSince1970 * 1000),
            zoneOffsetMillis: offset
        )
        return TodoWindow.of(today: today, zoneOffsetMillis: offset)
    }
    /// 端侧**唯一**的时区偏移读数处（清单窗口 / 提醒 / 日历都从它拿）。
    ///
    /// 为什么抽出来：提醒的「提前 1 小时」与清单的「今天」必须是**同一把尺** —— 两处各读一次
    /// 系统时区，在换时区 / 夏令时那一会儿就会各自算出一个不同的日子，而两个功能各自的用例
    /// 都会是绿的（这正是「同一个数在不同文件里各算一遍」那一族）。
    public var todoZoneOffsetMillis: Int {
        TimeZone.current.secondsFromGMT(for: Date()) * 1000
    }
    /// 编辑器当前落在哪一档（回显用；`nil` 规则 ⇒ `.none`）。
    public var todoEditorRepeatMode: TodoRepeatMode { todoEditorRepeat?.mode ?? .none }
    /// **右栏那一屏的只读详情**（`nil` = 不画详情 ⇒ 画编辑器）。
    ///
    /// 三件事一起回答，所以收在一处（散在视图里就会出现「编辑态与详情态同时成立」这种自相矛盾的屏）：
    /// ① 在编辑 ⇒ 不给详情（编辑器优先，`edit(_:)` 已经把这一格清掉了）；
    /// ② 那一格为空 ⇒ 不给详情；
    /// ③ 详情那一条**必须还在库里**（被删掉的 id ⇒ 退回编辑器那一屏，而不是画一条已经不存在的任务）。
    public var todoDetailTodo: Todo? {
        guard todoBeingEdited == nil, let id = todoDetailID else { return nil }
        return todos.first { $0.id == id }
    }
    public func edit(_ todo: Todo) {
        // 进编辑器 = 与「只读详情」互斥（右栏只画得下一样）。
        todoDetailID = nil
        todoBeingEdited = todo.id
        todoEditorTitle = todo.title
        todoEditorHasDue = todo.dueAt != nil
        todoEditorDueAt = todo.dueAt ?? Date()
        todoEditorPriority = todo.priority
        todoEditorTags = todo.tags.joined(separator: " ")
        todoEditorRepeat = todo.repeatRule
        todoEditorNote = todo.note
        // 档位回显（界面入口半）：这条任务已经挂着提醒 ⇒ 档位选择器落在**它那一档**上
        // （重算不出来 = 那条规则不是四个档位之一 ⇒ 回落默认档，但那条规则照样照实显示）。
        let existing = todoReminders[todo.id]?.spec
        todoReminderPreset = existing.flatMap {
            ReminderPresentation.preset(of: $0, dueAt: todo.dueAt, zoneOffsetMillis: todoZoneOffsetMillis)
        } ?? ReminderPreset.presetDefault
    }
    /// 正在编辑哪一条（`nil` = 新建）。视图据此决定「删除」这枚按钮画不画。
    public var todoEditingID: UUID? { todoBeingEdited }
    /// 「编辑器里到底有没有可保存的内容」—— 与 `noteEditorHasContent` **同一条形状**（`L-50`）：
    /// 视图那枚「保存」的灰着与 `saveTodoFromEditor()` 的第一句内容守卫读**同一句**
    /// （两处各写一遍必然分家：一边灰着、一边还能点进去）。
    public var todoEditorHasContent: Bool {
        !todoEditorTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    static public let calendarNewTodoHour = 9
    ///
    /// 一条任务上有多条提醒时取**最早建的那一条**：界面那一枚标记只回答「有没有」，
    /// 多条并存是提醒编辑器（本片之外）的事。
    public func reloadReminders() async {
        guard (host?.isNotesEnabled ?? false) else {
            todoReminders = [:]
            return
        }
        do {
            let all = try await NoteLibrary.defaultLibrary().reminders()
            let byTodo = all.compactMap { reminder in
                reminder.owner.todoID.map { ($0, reminder) }
            }
            todoReminders = Dictionary(byTodo, uniquingKeysWith: { $0.createdAt <= $1.createdAt ? $0 : $1 })
        } catch {
            todoReminders = [:]
            host?.reportError(host?.errorText(for: error) ?? "")
        }
    }
}

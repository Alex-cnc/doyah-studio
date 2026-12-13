import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers
import DoyahCore
import DoyahPlatform

// MARK: - 待办

/// 待办族（33 个函数）：编辑 / 完成 / 删除与撤销 / 排序筛选 / 日历 / 提醒 / 与笔记的联动。
extension AppState {

    /// 读任务（`NoteLibrary.todos()`：**库不存在 ⇒ 空表**，不顺手建库 —— 那条纪律在门面里）。
    func reloadTodos() async {
        guard notesEnabled else {
            todos = []
            return
        }
        do {
            todos = try await NoteLibrary.defaultLibrary().todos()
        } catch {
            todos = []
            errorMessage = ErrorPresenter.message(for: error)
        }
        // 关联行随任务一起重读：清单 / 详情里那句「来自笔记 / 已生成任务」不能比任务本身落后一轮。
        await reloadTodoLinks()
    }

    func beginNewTodo() {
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
    func beginTodoInlineEdit(_ todo: Todo) {
        todoInlineEditingID = todo.id
        todoInlineTitle = todo.title
        todoInlineHasDue = todo.dueAt != nil
        todoInlineDueAt = todo.dueAt ?? Date()
        todoInlinePriority = todo.priority
        todoInlineTags = todo.tags.joined(separator: " ")
    }

    /// 退出就地改（Esc / 改到一半点别处）：**什么都不写**。
    func cancelTodoInlineEdit() {
        todoInlineEditingID = nil
    }

    /// 就地改的提交：五列**一次写完**，仍是一次 `upsert`（同一次写入、同一行）。
    ///
    /// 认不出的 id（那一行已被别处删掉）⇒ 静默收起草稿，**不假装改成了**。
    func commitTodoInlineEdit() async {
        guard notesEnabled else {
            statusMessage = L(.licenseNotesNotIncluded)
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
            await enqueueCloudSync(uid: value.id.uuidString, family: .todo)
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    /// 优先级那一列的直接入口（判据①「五列都可改」的第五格之外的那一格）：
    /// 点行上的优先级 ⇒ 三档菜单 ⇒ **只改这一格**，一次 `upsert`、不经过编辑面。
    func setTodoPriorityInline(_ todo: Todo, _ priority: TodoPriority) async {
        guard notesEnabled else {
            statusMessage = L(.licenseNotesNotIncluded)
            return
        }
        guard priority != todo.priority else { return }
        do {
            let value = TodoInlineEdit.settingPriority(priority, on: todo)
            _ = try await NoteLibrary.defaultLibrary().upsert(value)
            await reloadTodos()
            await enqueueCloudSync(uid: value.id.uuidString, family: .todo)
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    /// 撤销上一次删除：同 id、同全部字段写回（一次 `upsert`，不产生第二条）。
    func undoLastTodoRemoval() async {
        guard notesEnabled else {
            statusMessage = L(.licenseNotesNotIncluded)
            return
        }
        guard let undo = todoUndoRemoval else { return }
        do {
            let restored = undo.restored()
            _ = try await NoteLibrary.defaultLibrary().upsert(restored)
            todoUndoRemoval = nil
            await reloadTodos()
            await reloadReminders()
            statusMessage = L(.todoRemovalUndone)
            await enqueueCloudSync(uid: restored.id.uuidString, family: .todo)
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    /// 切档：**取值与归一都来自 Core**（`TodoRepeat.defaultValue(for:)`），这里只接受那一个结果。
    func setTodoEditorRepeatMode(_ mode: TodoRepeatMode) {
        // 同档位再点一次不该把用户已经调好的次数重置掉 —— 只在**真的换档**时换值。
        if todoEditorRepeatMode == mode { return }
        todoEditorRepeat = TodoRepeat.defaultValue(for: mode)
    }

    /// 间隔次数（1...30；`< 1` 归一在 Core，界面只给合法范围）。
    func setTodoEditorRepeatCount(_ count: Int) {
        guard let current = todoEditorRepeat, current.rule == .interval else { return }
        todoEditorRepeat = TodoRepeat(
            rule: .interval,
            intervalCount: max(1, count),
            intervalUnit: current.intervalUnit
        ).normalized()
    }

    /// 间隔单位（天 / 周）。
    func setTodoEditorRepeatUnit(_ unit: ReminderUnit) {
        guard let current = todoEditorRepeat, current.rule == .interval else { return }
        todoEditorRepeat = TodoRepeat(
            rule: .interval,
            intervalCount: current.intervalCount,
            intervalUnit: unit
        ).normalized()
    }

    /// 周内某一天的开 / 关。**一天都不剩时保持最后一天**（不是把规则清空）：
    /// 清空是「不重复」那一档的事，这里只是勾选 —— 静默变成「不重复」会让用户以为勾掉了没生效。
    func toggleTodoEditorRepeatWeekday(_ weekday: Int) {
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
    func showTodoDetail(_ todo: Todo) {
        todoBeingEdited = nil
        todoDetailID = todo.id
    }

    /// 保存（新建 / 编辑）。三条纪律：
    ///  ① **完成态与完成时刻只认库里那一份**（门面 `upsert` 保证）⇒ 「打开一条已完成的任务、
    ///     改个标题、保存」不会把它静默改回未完成；
    ///  ② **清截止是显式动作**：界面那枚「有截止时间」关掉时 `dueAt` 写 `nil`
    ///     （截止时间跟着调用方走 —— 门面就是这么定的）；
    ///  ③ 新建那条的 `createdAt` / `updatedAt` 由 `Todo` 的默认值给（改的那条显式刷新 `updatedAt`）。
    func saveTodoFromEditor() async {
        guard notesEnabled else {
            statusMessage = L(.licenseNotesNotIncluded)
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
            await enqueueCloudSync(uid: value.id.uuidString, family: .todo)
            beginNewTodo()
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    /// 完成 / 重开。`FR-NOTE-36`：完成态切换**不丢**原始截止时间 —— 那条纪律在库里
    /// （写路只有 `setDone` 一条，它碰不到 `due_at` 那一列），这里只调它。
    /// 认不出的 id ⇒ 门面回 `0` ⇒ **如实说一句**，不假装改成了。
    func toggleTodoDone(_ todo: Todo) async {
        guard notesEnabled else {
            statusMessage = L(.licenseNotesNotIncluded)
            return
        }
        do {
            let changed = try await NoteLibrary.defaultLibrary().setDone(id: todo.id, !todo.done)
            if changed == 0 { statusMessage = L(.todoMissing) }
            await reloadTodos()
            // 完成 / 重开也是任务本体的一次变更 ⇒ 与保存走同一条上行（判据②「同一条链路」）。
            if changed > 0 { await enqueueCloudSync(uid: todo.id.uuidString, family: .todo) }
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    func deleteTodo(id: UUID) async {
        guard notesEnabled else {
            statusMessage = L(.licenseNotesNotIncluded)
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
            if let pending { await reminderDeliverer.cancel(id: pending.id) }
            if todoBeingEdited == id { beginNewTodo() }
            // 删掉的正是右栏详情那一条 ⇒ 收掉那一屏（不然右栏会画一条已经不在库里的任务）。
            if todoDetailID == id { todoDetailID = nil }
            await reloadTodos()
            await reloadReminders()
            // 墓碑上行（`IR-17`）：队列只记「欠哪一条删」，正文不需要（`flush` 现造墓碑行）。
            await enqueueCloudSync(uid: id.uuidString, operation: .delete, family: .todo)
        } catch {
            errorMessage = ErrorPresenter.message(for: error)
        }
    }

    func reloadTodoLinks() async {
        guard notesEnabled else {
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
    func requestTodoRemoval(id: UUID) {
        let subject = todos.first { $0.id == id }?.title ?? ""
        pendingNoteRemoval = NoteRemovalPrompt.request(target: .todo(id), subject: subject)
    }

    /// 「提醒」区那一份合成状态（**唯一合成处** = `ReminderEntry.make`；视图不许自己拼一份）。
    ///
    /// 参照时刻与偏移都由端侧给（Core 不读表）—— 与 `todoWindow` 共用**同一个** `todoZoneOffsetMillis`。
    func todoReminderEntry(for todo: Todo) -> ReminderEntry {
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
    func setTodoReminderPreset(_ preset: ReminderPreset) {
        todoReminderPreset = preset
    }

    /// 换排序档（三档）。切档**不重读库、不改任何一条数据** —— 它只换一屏的画法。
    func setTodoSortOrder(_ order: TodoSort.Order) {
        todoSortOrder = order
    }

    /// 换筛选档（五档）。
    func setTodoFilter(_ filter: TodoFilter) {
        todoFilter = filter
    }

    /// 换分组档（四档）。
    func setTodoGroupBy(_ groupBy: TodoGroupBy) {
        todoGroupBy = groupBy
    }

    /// 切中栏（清单 / 日历）。切档**不重读库** —— 两档看的是同一份 `todos`
    /// （`FR-NOTE-39` 的唯一事实源：日历不另存任务，也就没有第二份内存态可同步）。
    func setTodoPane(_ pane: TodoPane) {
        todoPane = pane
    }

    /// 切月 / 周。
    func setTodoCalendarView(_ view: TodoCalendarView) {
        todoCalendarView = view
    }

    /// 翻页：月视图整月翻、周视图整周翻（`delta` 正负都收）。
    /// 日期算术一律走 `TodoCalendar`（本文件不自己 `date(byAdding:)` —— 那正是第二套算术的起点）。
    func shiftTodoCalendar(_ delta: Int) {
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
    func todoCalendarGoToday() {
        let today = TodoCalendar.calendarDay(of: Date(), calendar: .current)
        todoCalendarAnchor = today
        todoCalendarSelectedDay = today
    }

    /// 点某一天：锚点跟着走（翻月之后，选中态不该留在上个月里）。
    func selectTodoCalendarDay(_ date: Date) {
        let day = TodoCalendar.calendarDay(of: date, calendar: .current)
        todoCalendarAnchor = day
        todoCalendarSelectedDay = day
    }

    /// 这一格是不是选中那一天（「同一天」只有 `TodoCalendar.calendarDay` 一处判据）。
    func isTodoCalendarSelected(_ cell: TodoCalendarCell) -> Bool {
        guard let selected = todoCalendarSelectedDay else { return false }
        return TodoCalendar.calendarDay(of: selected, calendar: .current) == cell.date
    }

    /// 这一格是不是今天。
    func isTodoCalendarToday(_ cell: TodoCalendarCell) -> Bool {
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
    func newTodoOn(selectedDay day: Date?) {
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
    func todoDragPayload(_ todo: Todo) -> String {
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
    func rescheduleTodo(_ todo: Todo, to day: Date) async {
        let dueAt = TodoOccurrence.momentMatching(day, like: todo.dueAt, calendar: .current)
        todoRescheduleDraft = TodoRescheduleDraft(id: todo.id, dueAt: dueAt, day: nil, scope: .initial)
        await applyReschedule()
    }

    /// 落点入口：解载荷 → 找到那一条 → 交给上面那一条路。解不出 ⇒ 什么都不做（不猜是哪一条）；
    /// 认得出 id 但库里已经没有它 ⇒ 如实说一句（与改期框那一支同一句，不假装改成了）。
    func handleTodoDrop(payload: String?, on day: Date) async {
        guard let id = TodoDragPayload.decode(payload) else { return }
        guard let todo = todos.first(where: { $0.id == id }) else {
            statusMessage = L(.todoMissing)
            return
        }
        await rescheduleTodo(todo, to: day)
    }
}

import AppKit
import Combine
import Foundation
import SwiftUI
import DoyahCore
import DoyahPlatform
import DoyahTodoCore

// MARK: - 待办（宿主侧的转发与装配）
//
// 状态与操作**已经搬进 `DoyahTodoCore.TodosFeature`**：31 个状态由它声明，35 个操作由它实现。
// 本文件只剩两样东西：
//   ① 转发：让全仓调用点先不用改（`todos` / `todoEditorTitle` / `saveTodoFromEditor()` / …）；
//   ② 装配：把宿主能力按 `TodosHost` 九条递给它。
//
// 为什么先转发而不是一次改到位：`todos` / `todoEditor*` / `todoInline*` 在视图与判据里几十处引用，
// 一次全改会与「状态归属」这一件事绑在同一笔提交里 —— 红了分不清是搬家错还是改名错。
// 下一批专门做改名（`appState.todos` ⇒ `appState.todosFeature.todos`），改完这些转发一并删掉。

extension AppState: TodosHost {

    // MARK: 宿主能力（`TodosHost` 九条）
    //
    // `reminderDeliverer` / `pendingNoteRemoval` / `enqueueCloudSync` / `applyReschedule`
    // 四条由宿主自己的成员直接满足协议，**不再另写转发** —— 写了就是自己调自己（无限递归）。

    // `reportStatus` / `reportError` / `text` / `errorText` 四条**已由
    // `App/Features/Connection/AppState+Connection.swift` 按同一个 `ConnectionHost` 实现过** ——
    // 协议要同一组形状，实现只留一处（两处各写一遍就是两份措辞来源，迟早一边改一边忘）。
    var isNotesEnabled: Bool { notesEnabled }

    // MARK: 转发（状态 → 插件）

    var todos: [Todo] {
        get { todosFeature.todos }
        set { todosFeature.todos = newValue }
    }

    var todoEditorTitle: String {
        get { todosFeature.todoEditorTitle }
        set { todosFeature.todoEditorTitle = newValue }
    }

    var todoEditorHasDue: Bool {
        get { todosFeature.todoEditorHasDue }
        set { todosFeature.todoEditorHasDue = newValue }
    }

    var todoEditorDueAt: Date {
        get { todosFeature.todoEditorDueAt }
        set { todosFeature.todoEditorDueAt = newValue }
    }

    var todoEditorPriority: TodoPriority {
        get { todosFeature.todoEditorPriority }
        set { todosFeature.todoEditorPriority = newValue }
    }

    var todoEditorTags: String {
        get { todosFeature.todoEditorTags }
        set { todosFeature.todoEditorTags = newValue }
    }

    var todoEditorRepeat: TodoRepeat? {
        get { todosFeature.todoEditorRepeat }
        set { todosFeature.todoEditorRepeat = newValue }
    }

    var todoEditorNote: String {
        get { todosFeature.todoEditorNote }
        set { todosFeature.todoEditorNote = newValue }
    }

    var todoCompletedExpanded: Bool {
        get { todosFeature.todoCompletedExpanded }
        set { todosFeature.todoCompletedExpanded = newValue }
    }

    var todoSortOrder: TodoSort.Order {
        get { todosFeature.todoSortOrder }
        set { todosFeature.todoSortOrder = newValue }
    }

    var todoFilter: TodoFilter {
        get { todosFeature.todoFilter }
        set { todosFeature.todoFilter = newValue }
    }

    var todoGroupBy: TodoGroupBy {
        get { todosFeature.todoGroupBy }
        set { todosFeature.todoGroupBy = newValue }
    }

    var todoSearchText: String {
        get { todosFeature.todoSearchText }
        set { todosFeature.todoSearchText = newValue }
    }

    var todoDetailID: UUID? {
        get { todosFeature.todoDetailID }
        set { todosFeature.todoDetailID = newValue }
    }

    var todoPane: TodoPane {
        get { todosFeature.todoPane }
        set { todosFeature.todoPane = newValue }
    }

    var todoCalendarView: TodoCalendarView {
        get { todosFeature.todoCalendarView }
        set { todosFeature.todoCalendarView = newValue }
    }

    var todoCalendarAnchor: Date {
        get { todosFeature.todoCalendarAnchor }
        set { todosFeature.todoCalendarAnchor = newValue }
    }

    var todoCalendarSelectedDay: Date? {
        get { todosFeature.todoCalendarSelectedDay }
        set { todosFeature.todoCalendarSelectedDay = newValue }
    }

    var todoRescheduleDraft: TodoRescheduleDraft? {
        get { todosFeature.todoRescheduleDraft }
        set { todosFeature.todoRescheduleDraft = newValue }
    }

    var todoReminderPreset: ReminderPreset {
        get { todosFeature.todoReminderPreset }
        set { todosFeature.todoReminderPreset = newValue }
    }

    var reminderPermission: ReminderPermission {
        get { todosFeature.reminderPermission }
        set { todosFeature.reminderPermission = newValue }
    }

    var todoReminders: [UUID: Reminder] {
        get { todosFeature.todoReminders }
        set { todosFeature.todoReminders = newValue }
    }

    var todoInlineEditingID: UUID? {
        get { todosFeature.todoInlineEditingID }
        set { todosFeature.todoInlineEditingID = newValue }
    }

    var todoInlineTitle: String {
        get { todosFeature.todoInlineTitle }
        set { todosFeature.todoInlineTitle = newValue }
    }

    var todoInlineHasDue: Bool {
        get { todosFeature.todoInlineHasDue }
        set { todosFeature.todoInlineHasDue = newValue }
    }

    var todoInlineDueAt: Date {
        get { todosFeature.todoInlineDueAt }
        set { todosFeature.todoInlineDueAt = newValue }
    }

    var todoInlinePriority: TodoPriority {
        get { todosFeature.todoInlinePriority }
        set { todosFeature.todoInlinePriority = newValue }
    }

    var todoInlineTags: String {
        get { todosFeature.todoInlineTags }
        set { todosFeature.todoInlineTags = newValue }
    }

    var todoUndoRemoval: TodoRemovalUndo? {
        get { todosFeature.todoUndoRemoval }
        set { todosFeature.todoUndoRemoval = newValue }
    }

    var todoNoteLinks: [TodoNoteLink] {
        get { todosFeature.todoNoteLinks }
        set { todosFeature.todoNoteLinks = newValue }
    }

    var todoBeingEdited: UUID? {
        get { todosFeature.todoBeingEdited }
        set { todosFeature.todoBeingEdited = newValue }
    }

    var todoWindow: TodoWindow { todosFeature.todoWindow }

    var todoZoneOffsetMillis: Int { todosFeature.todoZoneOffsetMillis }

    var todoDetailTodo: Todo? { todosFeature.todoDetailTodo }

    var todoEditingID: UUID? { todosFeature.todoEditingID }

    var todoEditorHasContent: Bool { todosFeature.todoEditorHasContent }

    var todoEditorRepeatMode: TodoRepeatMode { todosFeature.todoEditorRepeatMode }

    // MARK: 转发（操作 → 插件）

    func reloadTodos() async { await todosFeature.reloadTodos() }

    func beginNewTodo() { todosFeature.beginNewTodo() }

    func beginTodoInlineEdit(_ todo: Todo) { todosFeature.beginTodoInlineEdit(todo) }

    func cancelTodoInlineEdit() { todosFeature.cancelTodoInlineEdit() }

    func commitTodoInlineEdit() async { await todosFeature.commitTodoInlineEdit() }

    func setTodoPriorityInline(_ todo: Todo, _ priority: TodoPriority) async { await todosFeature.setTodoPriorityInline(todo, priority) }

    func undoLastTodoRemoval() async { await todosFeature.undoLastTodoRemoval() }

    func setTodoEditorRepeatMode(_ mode: TodoRepeatMode) { todosFeature.setTodoEditorRepeatMode(mode) }

    func setTodoEditorRepeatCount(_ count: Int) { todosFeature.setTodoEditorRepeatCount(count) }

    func setTodoEditorRepeatUnit(_ unit: ReminderUnit) { todosFeature.setTodoEditorRepeatUnit(unit) }

    func toggleTodoEditorRepeatWeekday(_ weekday: Int) { todosFeature.toggleTodoEditorRepeatWeekday(weekday) }

    func showTodoDetail(_ todo: Todo) { todosFeature.showTodoDetail(todo) }

    func saveTodoFromEditor() async { await todosFeature.saveTodoFromEditor() }

    func toggleTodoDone(_ todo: Todo) async { await todosFeature.toggleTodoDone(todo) }

    func deleteTodo(id: UUID) async { await todosFeature.deleteTodo(id: id) }

    func reloadTodoLinks() async { await todosFeature.reloadTodoLinks() }

    func requestTodoRemoval(id: UUID) { todosFeature.requestTodoRemoval(id: id) }

    func todoReminderEntry(for todo: Todo) -> ReminderEntry { todosFeature.todoReminderEntry(for: todo) }

    func setTodoReminderPreset(_ preset: ReminderPreset) { todosFeature.setTodoReminderPreset(preset) }

    func setTodoSortOrder(_ order: TodoSort.Order) { todosFeature.setTodoSortOrder(order) }

    func setTodoFilter(_ filter: TodoFilter) { todosFeature.setTodoFilter(filter) }

    func setTodoGroupBy(_ groupBy: TodoGroupBy) { todosFeature.setTodoGroupBy(groupBy) }

    func setTodoPane(_ pane: TodoPane) { todosFeature.setTodoPane(pane) }

    func setTodoCalendarView(_ view: TodoCalendarView) { todosFeature.setTodoCalendarView(view) }

    func shiftTodoCalendar(_ delta: Int) { todosFeature.shiftTodoCalendar(delta) }

    func todoCalendarGoToday() { todosFeature.todoCalendarGoToday() }

    func selectTodoCalendarDay(_ date: Date) { todosFeature.selectTodoCalendarDay(date) }

    func isTodoCalendarSelected(_ cell: TodoCalendarCell) -> Bool { todosFeature.isTodoCalendarSelected(cell) }

    func isTodoCalendarToday(_ cell: TodoCalendarCell) -> Bool { todosFeature.isTodoCalendarToday(cell) }

    func newTodoOn(selectedDay day: Date?) { todosFeature.newTodoOn(selectedDay: day) }

    func todoDragPayload(_ todo: Todo) -> String { todosFeature.todoDragPayload(todo) }

    func rescheduleTodo(_ todo: Todo, to day: Date) async { await todosFeature.rescheduleTodo(todo, to: day) }

    func handleTodoDrop(payload: String?, on day: Date) async { await todosFeature.handleTodoDrop(payload: payload, on: day) }

    func edit(_ todo: Todo) { todosFeature.edit(todo) }

    func reloadReminders() async { await todosFeature.reloadReminders() }


    // MARK: 转发（视图绑定：`$appState.todoX` ⇒ `appState.bindingTodoX`）

    var bindingTodoRescheduleDraft: Binding<TodoRescheduleDraft?> { binding(\.todoRescheduleDraft) }

    var bindingTodoInlineTitle: Binding<String> { binding(\.todoInlineTitle) }

    var bindingTodoInlineHasDue: Binding<Bool> { binding(\.todoInlineHasDue) }

    var bindingTodoInlineDueAt: Binding<Date> { binding(\.todoInlineDueAt) }

    var bindingTodoInlinePriority: Binding<TodoPriority> { binding(\.todoInlinePriority) }

    var bindingTodoInlineTags: Binding<String> { binding(\.todoInlineTags) }

    var bindingTodoSearchText: Binding<String> { binding(\.todoSearchText) }

    var bindingTodoEditorTitle: Binding<String> { binding(\.todoEditorTitle) }

    var bindingTodoEditorHasDue: Binding<Bool> { binding(\.todoEditorHasDue) }

    var bindingTodoEditorDueAt: Binding<Date> { binding(\.todoEditorDueAt) }

    var bindingTodoEditorPriority: Binding<TodoPriority> { binding(\.todoEditorPriority) }

    var bindingTodoEditorTags: Binding<String> { binding(\.todoEditorTags) }

    var bindingTodoEditorNote: Binding<String> { binding(\.todoEditorNote) }


    /// 转发壳的绑定入口：`$` 投影只在 `@Published` 上有，宿主转发壳是计算属性 ⇒ 自己造一个。
    private func binding<T>(_ keyPath: ReferenceWritableKeyPath<AppState, T>) -> Binding<T> {
        Binding(
            get: { self[keyPath: keyPath] },
            set: { self[keyPath: keyPath] = $0 }
        )
    }
}

import Foundation
import DoyahCore

/// 「改期」弹框正在编的那一条（队列 `L-100` 界面半第二片）：视图与 `AppState` 之间的**草稿**，
/// 不落库 —— 点「保存」才走 `upsert`。`id` 既是「改哪一条」也是弹框的身份（`sheet(item:)` 要 `Identifiable`）。
public struct TodoRescheduleDraft: Identifiable, Equatable {
    /// 目标任务的 `id`（`Todo` 的 `id` 是 `UUID`）。
    public let id: UUID
    /// 改到哪一刻。
    public var dueAt: Date
    /// 从**哪一天那一回**进的改期框（日历上点的那个格子；从清单 / 行上进 ⇒ `nil`）。
    ///
    /// 只有它存在时「只改这一天」才成立 —— 没有具体哪一回，就没有「这一条」可改
    /// （`TodoOccurrenceEditor.reschedule` 会如实退成整串，不猜一个日子）。
    public var day: Date?
    /// 改的是「这一天」还是「整串」（`FR-NTS-TODO-CALENDAR-001` 判据④）。
    public var scope: TodoRepeatEditScope = .initial

    public init(id: UUID, dueAt: Date, day: Date?, scope: TodoRepeatEditScope = .initial) {
        self.id = id
        self.dueAt = dueAt
        self.day = day
        self.scope = scope
    }
}
import Foundation
import DoyahCore

// 检索那一侧的两个类型（`NoteSearchState` / `NoteSearchOutcome`）。
//
// 为什么与 `NotesFeatureTypes.swift` 分开：`Scripts/check-layer-deps.py` 的棘轮是
// **一个文件最多 2 个顶层类型**（`LIMIT_TYPES_PER_FILE = 2`，只许变小）。编辑器那两个
// （`NoteEditorMode` / `NoteEditorSnapshot`）与检索这两个各成一份，谁再加类型就当场判红。

/// 笔记检索的三种态（队列 L-44）。
///
/// 为什么显式分态：改走库之后**走的是哪条路**本身成了用户该知道的事实（全文检索 / 子串兜底），
/// 而「库读不出来」也必须与「没找到」分开 —— 后者是结论，前者是失败，混成一个空列表就等于把
/// 失败说成了结论。
public enum NoteSearchState: Equatable {
    /// 没有一次库检索发生：搜索框是空的（显示已加载的列表），或库还不存在。
    case idle
    /// 走库的结果 + 这条结果**走的是哪条路**（由 Core 给）。
    case library(route: NoteDatabase.SearchResult.Route, notes: [Note])
    /// 库读不出来（打开 / 查询失败）：**不假装「没找到」** —— 如实说清原因，列表退回全部笔记。
    case unavailable(failure: String)
}

/// 一次库检索的**结果**（成功 / 失败两档）—— 队列 `L-89` ㈡ 第 8 条（键盘快打竞态）。
///
/// 落地这一步从前写在 `searchNotes()` 的 `do` / `catch` 两处，同一个口径抄了两遍；
/// 收成本类型之后落地只有一个出口（`settleNoteSearch(_:for:)`），判断只有一份。
public enum NoteSearchOutcome: Equatable {
    /// 库给了结果（含它走的哪条路）。
    case results(NoteDatabase.SearchResult)
    /// 库没读出来（原因照原样留着，界面上如实说）。
    case failure(String)
}

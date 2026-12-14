import Foundation
import DoyahCore

/// 编辑器现在是「预览」还是「改」（片 `N2-3a`「单击预览」/ `N2-3b`「双击编辑」）。
///
/// **只此一处**判「正文那一块可不可编辑」：视图（`Plugins/Notes/Views/NotesPanel.swift` 的
/// `NotesEditorView`）与判据（`TestsUISnapshot/NotesLayoutProbeTests.swift`）读的是同一个值。
///
/// 随笔记族搬进 `DoyahNotesFeatureCore`（原先在 `App/AppState.swift` 文件头）：
/// 宿主侧按 `typealias NoteEditorMode = DoyahNotesFeatureCore.NoteEditorMode` 保留旧读法。
public enum NoteEditorMode: Equatable {
    /// 在列表里**单击**一条 ⇒ 右栏打开这一条**看内容**，**正文只读**。
    case preview
    /// 「新建」/「改」，以及**双击进编辑** ⇒ 正文可编辑。
    case edit
}

/// **编辑器里的一份内容快照**：写库与「切走即存」都以它为据。
///
/// 为什么要有它：「切走即存」那些入口**紧接着**就会改写编辑器那三个 `@Published`，
/// 而写库是异步的 —— 不快照的话，写下去的是**下一条**的内容。
///
/// 多带一棵 `spans`（正文权威源）：`body` 是它的**单向投影**（构造时由
/// `NoteBodyProjection.markdown(from:)` 派生，与 `NoteBody.body` 同一个函数）——
/// 快照里不保留「另一个源的正文」，落库的两列（`spans` / `body`）因此恒为同一棵树的两个形态。
public struct NoteEditorSnapshot {
    public let id: UUID?
    public let title: String
    public let spans: [NoteSpan]
    public let body: String
    public let tags: String

    /// 按「正文那一份 span 树」造一个快照（`body` 由 spans 派生 —— 单向）。
    public init(id: UUID?, title: String, spans: [NoteSpan], tags: String) {
        self.id = id
        self.title = title
        self.spans = spans
        self.body = NoteBodyProjection.markdown(from: spans)
        self.tags = tags
    }

    /// 转成落库用的草稿（空标题落 `无标题`，与手动「保存」同一口径）。
    public func draft(untitled: String) -> NoteDraft {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return NoteDraft(
            title: trimmed.isEmpty ? untitled : trimmed,
            body: body,
            tags: tags.split(whereSeparator: { $0 == " " || $0 == "," || $0 == "，" }).map(String.init),
            source: NoteSource(kind: .manual)
        )
    }
}

import Foundation

/// 云端副本落回本地库的读数（`FR-NTS-NOTE-SYNC-001` 判据 ⑥ 的第二半：拉回来还要写进去）。
public struct NoteCloudRestoreReport: Equatable, Sendable {
    /// 本地原来没有 ⇒ 新建的条数。
    public var created: Int
    /// 本地原来有 ⇒ 覆盖更新的条数。
    public var updated: Int
    /// 云端是墓碑 ⇒ 本地按墓碑删掉的条数。
    public var tombstoned: Int
    /// `uid` 不是 UUID 字符串、落不了库的行数（如实报，不猜）。
    public var skippedInvalidUID: Int
    /// 云端带的笔记本本地没有（不新建笔记本 —— 笔记本的交换面不在本片）⇒ 只落笔记、不落归属的条数。
    public var placementSkipped: Int
    /// 单行落库失败（不挡其余行）的行数。
    public var failed: Int

    public init(created: Int = 0, updated: Int = 0, tombstoned: Int = 0,
                skippedInvalidUID: Int = 0, placementSkipped: Int = 0, failed: Int = 0) {
        self.created = created
        self.updated = updated
        self.tombstoned = tombstoned
        self.skippedInvalidUID = skippedInvalidUID
        self.placementSkipped = placementSkipped
        self.failed = failed
    }

    public mutating func add(_ other: NoteCloudRestoreReport) {
        created += other.created
        updated += other.updated
        tombstoned += other.tombstoned
        skippedInvalidUID += other.skippedInvalidUID
        placementSkipped += other.placementSkipped
        failed += other.failed
    }
}

/// **云端行 → 本地笔记库**（判据 ⑥ 的落库面）。
///
/// 为什么单独成类型而不塞进 `CloudSyncService`：云同步那一层只管「拉与决胜」（不碰笔记库），
/// 落库要读正文交换面（`NoteBodyExchange.parse`）、要接 `NoteLibrary` 的写路 —— 两者跨层，
/// 收在这一处，两边各自的判据都不必知道对方。
///
/// 口径：
///   · **一条坏行不挡其余**：单行落库失败记 `failed`，接着做下一条；
///   · 云端墓碑 ⇒ 本地按墓碑删（`deletedAt` 用云端那个时刻，不是「此刻」）；
///   · `updatedAt` 用云端的时刻（`now:` 入参），不是「此刻」—— 否则下一次上行会被判成更新的写入；
///   · 不新建笔记本：`notebook_uid` 本地没有 ⇒ 只落笔记本体，记 `placementSkipped`。
public struct NoteCloudRestore {

    public var library: NoteLibrary

    public init(library: NoteLibrary) {
        self.library = library
    }

    @discardableResult
    public func apply(_ rows: [CloudNoteRow]) async throws -> NoteCloudRestoreReport {
        let existing = try await library.loadIncludingDeleted()
        var existingByID: [UUID: Note] = [:]
        for note in existing { existingByID[note.id] = note }
        var notebookUIDs: Set<String> = []
        if let directory = try? await library.notebookDirectory() {
            notebookUIDs = Set(directory.notebooks.map(\.uid))
        }

        var report = NoteCloudRestoreReport(created: 0, updated: 0, tombstoned: 0,
                                            skippedInvalidUID: 0, placementSkipped: 0, failed: 0)

        for row in rows {
            guard let id = UUID(uuidString: row.uid) else {
                report.skippedInvalidUID += 1
                continue
            }
            let known = existingByID[id]
            do {
                if let deletedAt = row.deletedAt {
                    if known != nil, try await library.deletedAt(id: id) == nil {
                        _ = try await library.deleteReturningAttachments(id: id, at: deletedAt)
                        report.tombstoned += 1
                    }
                    continue
                }

                let exchange = row.content ?? ""
                let parsed = NoteBodyExchange.parse(exchange)
                let body = parsed ?? NoteBody(markdown: exchange)
                let spansJSON: String?
                if let encoded = try? JSONEncoder().encode(body) {
                    spansJSON = String(data: encoded, encoding: .utf8)
                } else {
                    spansJSON = nil
                }
                let draft = NoteDraft(title: row.title ?? "", body: body.body,
                                      tags: row.tags ?? [], source: NoteSource())
                let saved = try await library.save(draft, spans: spansJSON, id: id, now: row.updatedAt)
                if known == nil { report.created += 1 } else { report.updated += 1 }

                if let pinned = row.pinned, pinned != saved.isPinned {
                    _ = try await library.setPinned(id: id, pinned)
                }
                if let notebookUid = row.notebookUid, !notebookUid.isEmpty {
                    if notebookUIDs.contains(notebookUid) {
                        _ = try await library.move(noteIDs: [id], toNotebook: notebookUid)
                    } else {
                        report.placementSkipped += 1
                    }
                }
            } catch {
                report.failed += 1
            }
        }
        return report
    }
}

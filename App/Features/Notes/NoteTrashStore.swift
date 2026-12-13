import Combine
import DoyahCore
import Foundation

/// 回收站**借**宿主的那几件事 —— 只借不拥有。
///
/// 为什么要一个协议而不是直接拿 `AppState`：回收站不该知道宿主的形状，
/// 它只需要「错误往哪写 / 状态往哪写 / 恢复成功后要重读笔记 / 要补一次同步」。
/// 这份清单写成协议之后，回收站可以脱离宿主单测，宿主也不必为它多开方法。
@MainActor
protocol NoteTrashHost: AnyObject {
    var errorMessage: String? { get set }
    var statusMessage: String { get set }
    func reloadNotes() async
    func enqueueNoteUpsert(uid: String) async
}

/// 笔记回收站的状态主人。
///
/// 为什么单独立出来：这一屏的状态（条目 / 是否展开 / 待确认清除的那一条 / 保留策略）
/// 和它的 7 个状态转移，原本全挂在 `AppState` 上 —— 那是「功能没有主人，宿主替它记账」。
/// 状态与转移现在归这里；宿主只留一个引用，外加一句「我需要的那四件事」。
@MainActor
final class NoteTrashStore: ObservableObject {
    @Published private(set) var entries: [NoteTrashEntry] = []
    @Published var isPresented = false
    @Published var pendingPurgeID: UUID?
    @Published var policy: NoteTrashPolicy = .default

    private weak var host: NoteTrashHost?
    /// 时钟从外面进来：自动清除与「到期」判据都按它算，注进去才能测。
    private let clock: () -> Date

    init(clock: @escaping () -> Date = Date.init) {
        self.clock = clock
    }

    func attach(host: NoteTrashHost) {
        self.host = host
    }

    var summary: NoteTrashSummary {
        NoteTrashSummary.make(entries: entries, policy: policy, now: clock())
    }

    /// 确认框正文：条数 + 附件数 + 「不可恢复」（三样都由 `NoteTrash.purgePrompt` 算）。
    var pendingPurgeMessage: String? {
        guard let id = pendingPurgeID,
              let entry = entries.first(where: { $0.noteID == id }) else { return nil }
        let prompt = NoteTrash.purgePrompt(entries: [entry])
        return L(.notesTrashPurgeMessage, prompt.noteCount, prompt.attachmentCount)
    }

    var pendingPurgeTitle: String? {
        guard let id = pendingPurgeID,
              let entry = entries.first(where: { $0.noteID == id }) else { return nil }
        return L(.notesTrashPurgeConfirmTitle, entry.title)
    }

    /// 打开回收站：**先读库**（界面上能看见的东西必须来自库），再按上限做一次自动清除。
    ///
    /// 自动清除是契约 §15.9 允许的两种触发之一（「超过保留期 / 容量上限」），所以它不弹框。
    func open() async {
        await reload()
        isPresented = true
        await purgeTrashBeyondLimits()
    }

    func close() {
        isPresented = false
        pendingPurgeID = nil
    }

    func reload() async {
        do {
            entries = try await NoteLibrary.defaultLibrary().trashedEntries()
        } catch {
            host?.errorMessage = ErrorPresenter.message(for: error)
        }
    }

    /// 到期 / 超容量的**自动**清除（契约 §15.9 的第二种触发）。逐条走同一个 `purgeFromTrash` 出口 ——
    /// 自动与人工的差别只在「谁按的」，清法一个字都不许有两套。
    func purgeTrashBeyondLimits() async {
        let candidates = NoteTrash.purgeCandidates(summary)
        guard !candidates.isEmpty else { return }
        do {
            let library = NoteLibrary.defaultLibrary()
            var purged = 0
            for id in candidates where try await library.purgeFromTrash(id: id, at: clock()) > 0 {
                purged += 1
            }
            await reload()
            if purged > 0, let host {
                host.statusMessage = L(.notesTrashPurgedNotice, purged)
            }
        } catch {
            host?.errorMessage = ErrorPresenter.message(for: error)
        }
    }

    /// 从回收站恢复一条（契约 §15.9「恢复回原位」）。落点不是原位时要**如实说**（多一句说明）。
    func restore(id: UUID) async {
        do {
            guard let outcome = try await NoteLibrary.defaultLibrary().restoreFromTrash(id: id, at: clock()) else {
                // 已彻底清除 / 不在这张表里 ⇒ 恢复不成立。不许静默、也不许造一条空笔记出来充数。
                host?.errorMessage = L(.notesTrashRestoreUnavailable)
                return
            }
            await host?.reloadNotes()
            await reload()
            switch outcome.placement {
            case .original:
                host?.statusMessage = L(.notesTrashRestored)
            case .fallbackToDefault:
                host?.statusMessage = L(.notesTrashRestoredToDefault)
            }
            // 恢复 = `deleted_at` 撤掉 + 内容回到可同步状态 ⇒ 走 upsert（墓碑那条已在删除时入过队）。
            await host?.enqueueNoteUpsert(uid: id.uuidString)
        } catch {
            host?.errorMessage = ErrorPresenter.message(for: error)
        }
    }

    /// 人按「彻底清除」⇒ 先挂确认请求（契约 §15.9「清除前有明确提示」）。
    func requestPurge(id: UUID) {
        pendingPurgeID = id
    }

    func cancelPurge() {
        pendingPurgeID = nil
    }

    /// 确认之后才真清（且只清这一条）。
    func confirmPurge() async {
        guard let id = pendingPurgeID else { return }
        pendingPurgeID = nil
        do {
            let changed = try await NoteLibrary.defaultLibrary().purgeFromTrash(id: id, at: clock())
            await reload()
            if changed > 0, let host {
                host.statusMessage = L(.notesTrashPurgedNotice, 1)
            }
        } catch {
            host?.errorMessage = ErrorPresenter.message(for: error)
        }
    }
}

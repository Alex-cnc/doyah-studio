import Foundation

/// 整表 / 整库导出的小结（`TableExportSheet` 的数据源）。
///
/// 为什么要有它：验收要点 ④ 要求「完成后报告行数与文件路径」，而对象树上的动作**没有页签**
/// （`reportTabStatus` 得给 tabID，全局 `statusMessage` 的下读方又是页签的 outputLog）
/// ⇒ 这条路线的成果原来无处可看。小结单独成一块面板，整库导出复用同一个。
///
/// 原先嵌在 `AppState` 里；随元数据族搬出来之后宿主留了一个同名 `typealias`
/// （`AppState.TableExportSummary`），视图那一侧的写法一个字都不用改。
public struct TableExportSummary: Identifiable, Equatable {
    public enum Phase: Equatable {
        case running
        case done
        case failed
    }

    public let id = UUID()
    public var title: String
    public var phase: Phase
    public var text: String

    public init(title: String, phase: Phase, text: String) {
        self.title = title
        self.phase = phase
        self.text = text
    }
}

/// 页签**投影**：这一族只认「正文 / 落盘位置 / 脏标记」。
///
/// 为什么不直接把 `QueryTab` 借给插件：`QueryTab` 是宿主概念（编辑器标题 / 日志 / 执行状态 /
/// 结果集都在上面），出了 target 看不见；而这一族对页签只做一件事 ——
/// 「磁盘变了 → 正文要不要覆盖」（`reloadTab`）。窄成四格之后，插件也**不可能**顺手改别的字段。
public struct MetadataTab: Identifiable, Equatable {
    public var id: UUID
    /// 关联的磁盘文件；没有文件（如临时页签）时 `nil`。
    public var fileURL: URL?
    /// 编辑器里的正文。
    public var sql: String
    /// 相对上次保存是否有改动。
    public var isDirty: Bool

    public init(id: UUID, fileURL: URL?, sql: String, isDirty: Bool) {
        self.id = id
        self.fileURL = fileURL
        self.sql = sql
        self.isDirty = isDirty
    }
}

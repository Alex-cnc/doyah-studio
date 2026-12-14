import Foundation
import DoyahCore

/// 一次导入请求（FR-IO-03）：界面选好的映射、数据与写入通道。
///
/// 全部是纯值：它要跨到 `Task` 里执行，也需要在「安全检查 → 二次确认 → 真执行」之间保持
/// 同一份内容（否则用户确认的是 A、执行的是 B）。
///
/// 原先放在 `App/AppState.swift` 顶层；随元数据族搬出来 —— 导入这件事的实现与它的入参
/// 现在住在同一个 target 里（判据 `TestsUISnapshot/BackupRestoreImportProbeTests` 照旧按名字构造）。
public struct TableImportRequest {
    public var table: String
    public var schema: String?
    public var plan: TableImport.Plan
    public var rows: [[String?]]
    public var mode: ImportWriteMode
    /// 已确认过（`needsConfirmation` 走过一次）时为 true，避免重复弹窗。
    public var bypassingSafetyCheck: Bool

    public init(
        table: String,
        schema: String?,
        plan: TableImport.Plan,
        rows: [[String?]],
        mode: ImportWriteMode,
        bypassingSafetyCheck: Bool
    ) {
        self.table = table
        self.schema = schema
        self.plan = plan
        self.rows = rows
        self.mode = mode
        self.bypassingSafetyCheck = bypassingSafetyCheck
    }
}

/// `startTableImport` 的结论：起了 / 需要确认 / 被拒。
///
/// 把三种结果显式分开，是为了让界面**永远不会**在「被拒」之后还去执行 ——
/// 只返回 `Bool` 时，「false 到底是需要确认还是被拒」就得靠调用方猜。
public enum TableImportStart {
    case started
    case needsConfirmation(ExecutionSafety.Decision)
    case refused(String)
}

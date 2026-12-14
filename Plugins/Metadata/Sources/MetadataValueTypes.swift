import Foundation
import DoyahCore

/// 整表 / 整库导出的空表结局：一页都取不到 ⇒ 连列定义都没有，生成不了只有表头的文件。
///
/// 单独一个错误类型（而不是抛一句裸字符串）是为了让整库那条路能把它**按表**记进账：
/// 一张空表不该让整批停下，也不该被报成「导出成功」。
///
/// 与原先在 `AppState` 里那份的唯一差别：那句人话**由抛出方带进来**（`L(.tableExportEmpty)`）。
/// 它是个值类型，出了宿主就没有语言表了 —— 写死在 `errorDescription` 里等于把中文钉进 Core 层。
public struct TableExportEmptyTable: LocalizedError {
    public let text: String

    public init(text: String) {
        self.text = text
    }

    public var errorDescription: String? { text }
}

/// 一类服务器级对象在界面上的形态：**要么有对象，要么有一句可读的「不支持 / 近似」说明**。
///
/// 为什么不是直接给 `[ServerObject]`：空数组会被读成「这一类恰好一个都没有」，
/// 而 GBase 的表空间是「根本没有这个概念」—— 两者在界面上必须长得不一样
/// （需求原话：GBase 要显式说「该方言不支持」，不能给空列表）。
///
/// 原先定义在 `App/Views/ServerObjectsPanel.swift`；`serverObjectSections(limit:)` 是它的唯一
/// 生产者，随元数据族一起搬过来 —— 生产者与产物在同一个 target 里，面板那边照旧只负责画。
public struct ServerObjectSection: Identifiable, Equatable {
    public let kind: ServerObjectKind
    public var objects: [ServerObject] = []
    /// 该方言不支持这一类对象时的可读理由（来自 Core 的方言能力开口）。
    public var unsupportedReason: String?
    /// 「有近似物但不是一回事」时的说明（例如 GBase 用 `information_schema.PLUGINS` 近似扩展）。
    public var approximationNote: String?

    public var id: String { kind.rawValue }
    public var isSupported: Bool { unsupportedReason == nil }

    public init(
        kind: ServerObjectKind,
        objects: [ServerObject] = [],
        unsupportedReason: String? = nil,
        approximationNote: String? = nil
    ) {
        self.kind = kind
        self.objects = objects
        self.unsupportedReason = unsupportedReason
        self.approximationNote = approximationNote
    }
}

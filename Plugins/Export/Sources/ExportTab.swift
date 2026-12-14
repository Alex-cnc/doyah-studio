import Foundation
import DoyahCore

/// 导出族从宿主页签里**只取这几样**。
///
/// `QueryTab` 是宿主概念（页签 = 编辑器，带日志、脏标记、执行状态……），搬出 App target 就看不见；
/// 而这一族真正要的只有「这条 SQL、这个库、这份结果、这册回执」。于是收成一个值类型递进来 ——
/// 宿主侧那一半（`App/Features/Export/AppState+Export.swift`）负责把 `QueryTab` 转成它。
///
/// 为什么是值类型而不是把页签的引用传进来：导出是**长跑**（流式导出几十万行），跑的过程中页签
/// 可能被改、被切、被关；快照下来的是「按下导出那一刻的那一页」，与界面后来的变化无关。
public struct ExportTab: Sendable {
    public let id: UUID
    /// 页签里的 SQL（流式导出按它重跑，落盘内容与界面结果集同源）。
    public let sql: String
    /// 页签绑定的数据库（空 = 由宿主按连接决定）。
    public let database: String?
    /// 最近一次执行用的连接。
    public let connectionID: UUID?
    /// 关联的磁盘文件（导出时的默认文件名由它派生）。
    public let fileURL: URL?
    /// 当前展示的那份结果集（没有 = 没有可导出内容）。
    public let result: QueryResult?
    /// 执行回执册（复制 / 导出整本都读它）。
    public let receiptLog: ExecutionReceiptLog

    public init(
        id: UUID,
        sql: String,
        database: String?,
        connectionID: UUID?,
        fileURL: URL?,
        result: QueryResult?,
        receiptLog: ExecutionReceiptLog
    ) {
        self.id = id
        self.sql = sql
        self.database = database
        self.connectionID = connectionID
        self.fileURL = fileURL
        self.result = result
        self.receiptLog = receiptLog
    }

    /// 这一页是不是有可展示的表格结果（页签那边 `hasTabularResult` 的同一判断只留在宿主）。
    public var hasResult: Bool { result != nil }
}

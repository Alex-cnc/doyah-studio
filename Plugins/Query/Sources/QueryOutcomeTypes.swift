import Foundation
import DoyahCore

/// 慢查询排行的一次读数：**三态分开**（排行 / 没装扩展 / 没法判）。
///
/// 为什么不是「返回空数组」：需求原文「无扩展或无权限时明确提示，不静默失败」——
/// 把「没装扩展」显示成「一条慢查询都没有」是这条需求点名不许做的事。
///
/// 随查询族搬进本 target（构造它的只有 `QueryFeature.slowQueryRanking`）；`AppState.` 读法由
/// 宿主那侧的 `typealias` 保住（`App/Views/SlowQueryPanel.swift`）。
public enum SlowQueryOutcome: Equatable {
    case ranking([SlowQueryReport.Entry])
    /// 扩展没装 / 关系不在：带一份可照做的安装指引（文案在 Core，不在这里另写一份）。
    case missingExtension(String)
    /// 方言不支持，或拿不到服务器主版本（列名 PG 13 前后不同 —— 不猜）。
    case unsupported(String)
}

/// 一条服务器级写操作的启动结果。
///
/// 用显式结果而不是 `Bool`：调用方必须分别面对「真的执行了 / 需要更高一级确认 /
/// 被安全闸门拒绝」三种情况 —— 尤其**被拒时绝不能执行**，这一点不能靠返回值猜。
///
/// 随查询族搬进本 target（`executeServerObjectWrite` 的返回类型）；`AppState.` 读法由 `typealias` 保住。
public enum ServerObjectWriteStart: Equatable {
    case started
    case needsConfirmation(ExecutionSafety.Decision)
    case refused(String)
}

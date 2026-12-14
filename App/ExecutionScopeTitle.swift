import DoyahCore

/// 「这次跑的是哪一段」的名字：**唯一出处**。
///
/// 写进 Output 的那行范围交代、以及将来任何界面要显示它，都取这里 ——
/// 同一个说法写两遍，改文案时必有一处漂移（2026-09-27 那一族教训）。
extension ExecutionScope.Source {
    /// 来源名（选中片段 / 整篇）。语言由调用方给（Core 不许自己选语言，见概要设计 §7「语言来源」），
    /// 所以这个映射落在 App 层而不是 `ExecutionScope` 里。
    var title: String {
        switch self {
        case .selection: return L(.execSourceSelection)
        case .wholeScript: return L(.execSourceWholeScript)
        }
    }
}

/// 本次执行「跑的是哪一段」的摘要（`ExecutionScopeSummary`）**已随查询族搬进 `DoyahQueryCore`**
/// （`Plugins/Query/Sources/QueryTypes.swift`）：它只有 `executeQuery` 一个构造点，而来源名
/// （上面那一条 `title`）仍归宿主 —— 插件按 `QueryHost.scopeTitle(_:)` 取。

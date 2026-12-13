import Foundation

// MARK: - 期号（「生成本期」按当前周取）

/// 期号（`IR-05` 不变量 1 的 ISO 周形态，如 `2026-W41`）。
public enum GenerationPeriod {
    /// 某一时刻所属的 ISO 周期号（`YYYY-Www`）。
    public static func isoWeek(of date: Date, calendar: Calendar = GenerationPeriod.isoCalendar) -> String {
        let comps = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        let year = comps.yearForWeekOfYear ?? 0
        let week = comps.weekOfYear ?? 0
        return String(format: "%04d-W%02d", year, week)
    }

    /// 某个期号对应的**覆盖区间**（周一 ~ 周日），供生成指令与界面共用。
    ///
    /// 为什么由期号反算而不是「取近七天」：期号一旦定了，覆盖哪一周就定了 —— 两个来源会分叉，
    /// 2026-12-13 那次就是「叫 W51、覆盖 12-07~12-13」的自相矛盾。
    public static func coverage(
        of period: String,
        now: Date,
        calendar: Calendar = GenerationPeriod.isoCalendar
    ) -> (start: Date, end: Date) {
        let parts = period.split(separator: "-W")
        if parts.count == 2, let year = Int(parts[0]), let week = Int(parts[1]) {
            var comps = DateComponents()
            comps.yearForWeekOfYear = year
            comps.weekOfYear = week
            if let start = calendar.date(from: comps) {
                let end = calendar.date(byAdding: .day, value: 6, to: start) ?? start
                return (start, end)
            }
        }
        // 期号不合形状 ⇒ 退回「此刻所在 ISO 周」，绝不猜。
        var comps = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now)
        comps.weekday = 2
        let start = calendar.date(from: comps) ?? now
        let end = calendar.date(byAdding: .day, value: 6, to: start) ?? start
        return (start, end)
    }

    /// ISO 周口径的日历（周一为首日 · 至少 4 天落在第一周）。
    public static var isoCalendar: Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .current
        return calendar
    }
}

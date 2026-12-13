import XCTest
@testable import DoyahRetroCore

/// 期号与覆盖区间「只有一个来源」的判据。
///
/// 来历（2026-12-13 实机）：生成侧自己按「下一个周一」算 ISO 周，落了 `2026-W51`，
/// 而 App 按今天所在周判 `2026-W50` —— 于是「本期已存在」永远匹配不上，**每点一次都重跑一遍**
/// （一轮十几分钟）；那一期正文里还写着「W50 缺期」，自相矛盾。
/// 修法不是让两边各算得准一点，而是**把 App 算好的那一份写进生成指令**，让生成侧没有第二种算法。
final class GenerationPeriodInstructionTests: XCTestCase {

    private func date(_ text: String) -> Date {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .iso8601)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: text)!
    }

    /// ① 覆盖区间由期号反算：`2026-W50` ⇒ 2026-12-07（周一）~ 2026-12-13（周日）。
    func testCoverageOfPeriodIsThatISOWeek() {
        let (start, end) = GenerationPeriod.coverage(of: "2026-W50", now: date("2026-12-13"))

        let f = DateFormatter()
        f.calendar = Calendar(identifier: .iso8601)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"

        XCTAssertEqual(f.string(from: start), "2026-12-07", "W50 该从周一 12-07 起")
        XCTAssertEqual(f.string(from: end), "2026-12-13", "W50 该到周日 12-13 止")
    }

    /// ② 期号不合形状时退回「此刻所在周」，绝不猜一个具体周。
    func testMalformedPeriodFallsBackToCurrentWeek() {
        let (start, end) = GenerationPeriod.coverage(of: "不是期号", now: date("2026-12-13"))
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .iso8601)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"

        XCTAssertEqual(f.string(from: start), "2026-12-07")
        XCTAssertEqual(f.string(from: end), "2026-12-13")
    }

    /// ③ 生成指令里必须写死期号、目录名、覆盖区间、出刊日 —— 少一样生成侧就能自己发挥。
    func testGenerationTaskPinsPeriodDirectoryAndCoverage() {
        let (start, end) = GenerationPeriod.coverage(of: "2026-W50", now: date("2026-12-13"))
        let task = GenerationSpec.task(
            for: "2026-W50",
            coverageStart: start,
            coverageEnd: end,
            publishDate: date("2026-12-13")
        )

        XCTAssertTrue(task.contains("期号 2026-W50"), "指令没写期号：\(task)")
        XCTAssertTrue(task.contains("packages/2026-W50"), "指令没写目录名 ⇒ 生成侧还能自己编一个：\(task)")
        XCTAssertTrue(task.contains("覆盖区间 2026-12-07 ~ 2026-12-13"), "指令没写覆盖区间：\(task)")
        XCTAssertTrue(task.contains("出刊日 2026-12-13"), "指令没写出刊日：\(task)")
    }

    /// ④ 触发一次生成时，执行器**收到**的就是这条指令（不是那句裸的「生成本期」）。
    func testTriggerPassesComposedTaskToExecutor() {
        final class RecordingExecutor: GenerationExecuting {
            var received: [String] = []
            func runGeneration(task: String) -> GenerationExecution {
                received.append(task)
                return .exited(code: 0)
            }
        }

        let executor = RecordingExecutor()
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("retro-task-\\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        _ = GenerationTrigger.trigger(
            period: "2026-W50",
            scanRoot: root,
            executing: executor,
            now: { self.date("2026-12-13") }
        )

        XCTAssertEqual(executor.received.count, 1, "执行器没被调用")
        let task = executor.received.first ?? ""
        XCTAssertTrue(task.contains("期号 2026-W50"), "执行器收到的还是裸任务串：\(task)")
        XCTAssertFalse(task == GenerationSpec.generationTask, "执行器收到的是那句不带期号的兜底串")
    }
}

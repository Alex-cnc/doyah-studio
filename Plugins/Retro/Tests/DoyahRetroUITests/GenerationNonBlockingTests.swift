import XCTest
import DoyahRetroCore
@testable import DoyahRetroUI

/// 「生成本期」**不许把主线程钉住** —— 这条判据的来历是一次真事故。
///
/// 现场（2026-12-13，beta1.3 实包）：点「生成本期」后整个窗口冻住，连拖动都不行。
/// `sample` 抓到的栈就三行：
///
///     GenerationTriggerView.body 的按钮闭包
///       → GenerationTriggerModel.generateNow()
///         → ProcessGenerationExecuting.runGeneration()
///           → semaphore_timedwait_trap          ← 主线程在等子进程，最长 900 秒
///
/// 子进程是 `dsh headless 生成本期地缘政治周报`，真跑起来要几分钟，于是「点一下」=「界面死几分钟」。
/// 修法只有一条：按钮回调立刻返回，生成丢后台，结束回主线程落结果；同时给出「生成中」与「终止」。
///
/// 判据形状（对着事故）：用一个**故意慢**的执行器桩，断言 ① 回调立刻返回；② 立刻有生成中状态；
/// ③ 真结束后结果行与状态都落对；④ 终止能叫停并落成「已取消」而不是「超时」。
@MainActor
final class GenerationNonBlockingTests: XCTestCase {

    private var base: URL!
    private var scanRoot: URL!
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory
            .appendingPathComponent("doyah-retro-nonblock-\(UUID().uuidString)", isDirectory: true)
        scanRoot = base.appendingPathComponent("packages", isDirectory: true)
        try FileManager.default.createDirectory(at: scanRoot, withIntermediateDirectories: true)
        suiteName = "doyah-retro-nonblock-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDownWithError() throws {
        if let base { try? FileManager.default.removeItem(at: base) }
        if let suiteName { defaults?.removePersistentDomain(forName: suiteName) }
    }

    // MARK: - 桩（从不真跑生成侧）

    /// 慢执行器：睡 `seconds` 再报成功 —— 用来模拟「子进程要跑一会儿」。
    private final class SlowExecuting: GenerationExecuting {
        private let seconds: TimeInterval
        init(_ seconds: TimeInterval) { self.seconds = seconds }
        func runGeneration(task: String) -> GenerationExecution {
            Thread.sleep(forTimeInterval: seconds)
            return .exited(code: 0)
        }
    }

    /// 可叫停的执行器：一直等到 `cancel()` 才返回，并如实报 `.cancelled`。
    private final class CancellableStub: GenerationExecuting, CancellingGenerationExecuting {
        private let gate = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var cancels = 0

        var cancelCount: Int {
            lock.lock(); defer { lock.unlock() }
            return cancels
        }

        func runGeneration(task: String) -> GenerationExecution {
            _ = gate.wait(timeout: .now() + 10)
            return cancelCount > 0 ? .cancelled : .exited(code: 0)
        }

        func cancel() {
            lock.lock(); cancels += 1; lock.unlock()
            gate.signal()
        }
    }

    // MARK: - 夹具

    private func makeModel(executing: GenerationExecuting) -> GenerationTriggerModel {
        GenerationTriggerModel(scanRoot: scanRoot, defaults: defaults, executing: executing)
    }

    /// 泵主队列直到条件成立或超时（模型的结果是从后台 `DispatchQueue.main.async` 回来的）。
    private func waitUntil(_ timeout: TimeInterval = 5, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
    }

    // MARK: - 判据 ①：点下去立刻返回，不许等子进程

    func testStartGenerationReturnsImmediately() {
        let model = makeModel(executing: SlowExecuting(0.8))

        let started = Date()
        model.startGeneration()
        let elapsed = Date().timeIntervalSince(started)

        XCTAssertLessThan(
            elapsed, 0.2,
            "按钮回调必须立刻返回：桩要跑 0.8 秒，这里却用了 \(String(format: "%.3f", elapsed)) 秒 —— 说明又在主线程同步等子进程"
        )
        XCTAssertTrue(model.isGenerating, "点下之后必须立刻有「生成中」状态，否则用户看到的就是「没反应」")
        XCTAssertNotNil(model.generationStartedAt)

        waitUntil { !model.isGenerating }

        XCTAssertFalse(model.isGenerating, "后台跑完后状态要收回来")
        XCTAssertNil(model.generationStartedAt)
        XCTAssertEqual(
            model.lastOutcomeLine,
            "\(model.currentPeriod)：成功（生成侧退出码 0）",
            "结果行要按三态如实落在界面上"
        )
    }

    // MARK: - 判据 ②：「生成中」期间重复点不会起第二条

    func testSecondClickWhileGeneratingIsIgnored() {
        let stub = CancellableStub()
        let model = makeModel(executing: stub)

        model.startGeneration()
        model.startGeneration()
        model.startGeneration()

        XCTAssertTrue(model.isGenerating)
        model.cancelGeneration()
        waitUntil { !model.isGenerating }
        XCTAssertFalse(model.isGenerating)
    }

    // MARK: - 判据 ④：视图里的按钮只能走非阻塞入口（防「修了模型、按钮还连着旧路」）

    func testViewButtonUsesNonBlockingEntry() throws {
        // 从 #filePath 往上爬到仓根（找 Package.swift），不写死层级。
        var root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: root.appendingPathComponent("Package.swift").path) {
            let parent = root.deletingLastPathComponent()
            if parent.path == root.path { return XCTFail("没找到仓根") }
            root = parent
        }

        let viewURL = root.appendingPathComponent("Plugins/Retro/Views/GenerationTriggerView.swift")
        let text = try String(contentsOf: viewURL, encoding: .utf8)

        XCTAssertTrue(
            text.contains("Button(\"生成本期\") { model.startGeneration() }"),
            "「生成本期」按钮必须接 `startGeneration()`（立刻返回）；接回同步入口就是把主线程钉住的老毛病"
        )
        XCTAssertFalse(
            text.contains("model.generateNow()"),
            "视图里不许出现同步入口 `generateNow()` —— 它会在主线程等子进程退出（最长 900 秒）"
        )
    }

    // MARK: - 判据 ③：终止能叫停，且落成「已取消」（不是「超时」）

    func testCancelStopsChildAndReportsCancelled() {
        let stub = CancellableStub()
        let model = makeModel(executing: stub)

        model.startGeneration()
        XCTAssertTrue(model.isGenerating, "先起来才谈终止")

        model.cancelGeneration()
        waitUntil { !model.isGenerating }

        XCTAssertEqual(stub.cancelCount, 1, "终止必须真传到执行器（terminate 子进程），不能只改界面状态")
        XCTAssertFalse(model.isGenerating)
        XCTAssertTrue(
            model.lastOutcomeLine?.contains("已取消") ?? false,
            "取消要落成「已取消」；落成「超时 900 秒」会让人以为是自己等出来的，实际是他按的终止"
        )
    }
}

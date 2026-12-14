import AppKit
import SwiftUI
import XCTest

import DoyahCore
@testable import DoyahStudioApp

/// 清单「空编辑器上「保存」**灰否**」那一行的**渲染级**机器判据
/// （队列 `L-89` ㈢ ① —— 需求提出者 2026-09-29：「把两处待点击也降级成机器判据」；
/// 开发循环第 112 轮）。
///
/// ## 为什么还要这一层（已经有两层了）
///
/// 那一行原先要需求提出者点三下：**空着灰 / 有内容亮 / 删回灰**。已经有的两层是：
///   ① **模型**：`AppState.noteEditorHasContent` 三态断言（`UISnapshotPanelsTests` 的空态那批）；
///   ② **源码**：`Tests/EmptyActionButtonGateTests.swift`（2026-11-10 从 `Scripts/check-empty-action-buttons.py` 搬入）钉「`.disabled(!appState.noteEditorHasContent)`
///      这一处还在、判据属性没有第二处定义、视图没有自己再算一遍」。
///
/// 但这两层合起来**判不到「渲染出来的那只按钮真的跟着变」** —— 谓词对了、`.disabled(!…)`
/// 也写对了，界面仍可能因为别的原因不变（样式覆盖、外层再包一层 `disabled(false)`、
/// 状态没接到那个视图上）。本探针补的正是这一层：**三态各渲染一遍真视图，在像素上判**。
///
/// ## 判据
///
/// 前置（防判错画面）：三态的谓词必须是 `false` / `true` / `false`；每一遍都要有内容
/// （内容占比下限，防「渲染成空白」的假绿）。
///   ① **空着灰**：工具条那一带（**顶部** y ∈ [0, 100)，见下）**最暗墨水亮度 ≥ 80**（实测 **91**）；
///   ② **有内容亮**：填一个字之后，同一带出现深墨水（**≤ 60**，实测 **36**），
///      且**按钮那一带确实变了**（两态差异像素落在这一带的 ≥ 2000 个，实测 **5028**）；
///   ③ **删回灰**：清空之后与空态**逐字节相同**（差异像素 **0**）—— 「删回灰」不是「看着差不多」。
///
/// **判定带随片 `N2-3b` 从底带搬到顶带**：人类主人令 `T-20261007-004` 第 4 条把「保存」搬进了
/// **顶部编辑工具条**（`Plugins/Notes/Views/NotesPanel.swift` 的 `NotesEditorToolbar`）⇒ 它不再落在
/// 底部那一带里。三态断言本身**一字未改**，只重定了量它的那一带 —— 本文件头注释原先就写着
/// 「判定带与亮度门槛是**按本机实测定的**：换字号 / 换排版会动这条带，届时按实测重定」。
///
/// ## 判不到的（如实登记，别把这条读成「按钮会被点」）
///
/// · **控件身份**：实测（macOS 27 / 本机）这块 SwiftUI `Button` 在离屏宿主里**不落到
///   `NSButton`**（`findViews(ofType: NSButton.self)` = **0** 个），`NSHostingView` 的无障碍树
///   在离屏时**不构建**（`accessibilityChildren()` = **0**）⇒ 读不到 `isEnabled`，只能判像素。
/// · 判定带（`y ≥ 1000`）与亮度门槛是**按本机实测定的**：换字号 / 换排版会动这条带，
///   届时按实测重定（实测值都写在断言的消息里，读数即证据）。
/// · 按钮**点下去真的存下来了**不在这里：那是 `Tests/` 的真库证据脚本与 `NoteSearchProbeTests`
///   那一批的事；本条只判「这一格该不该可点」到像素。
///
/// 跑法：`./Scripts/run-manual-verification-probes.sh --filter NotesEditorSaveProbeTests`
/// （单独跑要 `DOYAH_UI_SNAPSHOT=1` + `DOYAH_NOTES_DIR=<临时目录>`）。
/// 纪律同 L-01：要真渲染 ⇒ **不进** `verify-all.sh`；产物落 `.build/ui-snapshot-state/`
/// （**刻意不调 `UISnapshot.write`**：探针产物不进快照清单，免得搅乱「张数 / 组数」那类派生计数）。
///
/// ## 片 `N2-4` 追加的四条（自动保存 · 人工令 `T-20261007-006` 第二节第六条）
///
/// 判据编号与卡上那张验收表一一对应（都在**盘上**判：另开一个 `NoteLibrary` 独立连接读回，
/// 不读 `AppState.notes` —— 拿内存态判「存下来了」是自己判自己）：
///   · `testN24AutosavePersistsOnPauseWithoutAnyExitPath` —— **③ 强杀等价物**：
///     打字之后**不做任何离开 / 退出动作**，只等停顿窗口；成对读数（窗前后各读一次盘）；
///   · `testN24LeavingTheNoteFlushesImmediately` —— **① / ② 切走即存**：
///     同一篇重开（点回列表那一下）与换一篇再回来，两半都从盘上读回；
///   · `testN24FailureIsVisibleAndNeverAPopup` —— **⑥ 失败有可见线索 + ④ 无弹窗**：
///     把临时笔记库改成只读（可复跑的触发方式，读数里打印了 chmod 那条命令）⇒
///     状态进 `.failed` 且带原因、状态栏有那句话、**`errorMessage` 仍是 nil**（不弹框）、
///     编辑器里那一份没丢；另加**反向对照**（同一条坏路上手动保存仍给那个可复制的框）；
///   · `testN24ToolbarSaveStateKeyIsReadable` —— **⑤ 工具条保存状态键存在且可读**：
///     三态各有文案键且中英齐（缺一语言 = 死键就判红）、`idle` 无键、源锚点（工具条真读这份
///     状态 + `NoteAutosave.statusIdentifier` 唯一出处 + 自动保存那一段里没有弹框入口）、
///     渲染级（`.pending` 与「已写完」两态在工具条那一带逐像素不同 ⇒ 状态那一格真的画了）。
///   **边界（如实登记）**：③ 是**等价物**而不是真的 `kill -9` —— 判的是「没有任何退出路径，
///   内容也已经 `COMMIT` 到盘上」（`kill -9` 只丢内存）；真要跑一次带信号的那条，
///   见本片交接里那条可复跑命令（进程级演示不在本探针里）。
///
/// ## 片 `N2-SV` 追加的两条（保存键改**纯图标** + 悬停 tips · 派单 `T-20261008-023`）
///
/// 派单要的是「工具条那枚「保存」从『图标 + 文字』改成『纯图标 + 悬停 tip「保存」』，
/// 位置与点击路径不变」。卡上点名的机制是「扫描该工具条区 `NSButton.title` ⇒ 断言全为空串」——
/// **这一路在本环境里判不动**（本文件头注释那条实测：SwiftUI 的 `Button` 不落到 `NSButton`，
/// 扫到的按钮只有判据自己插进去的那枚**对照件**），所以判据① 拆成三路（AppKit 树扫描 + 对照件 /
/// 源码扫描 / **渲染级深墨水跨度**），判据② 按语义判「悬停读得到名字」而不锁 `.help` 还是
/// `HoverHint`，判据③ 沿用本文件既有的「状态 + 独立连接读盘」口径判点击路径没变。
/// 三条的读数都在断言消息与 `🖼 / 📄 N2-SV` 那几行打印里。
///
/// ## 片 `TODO-SV` 追加的一条（派单 `T-20261009-038`）：**待办面**那枚保存键同口径
///
/// 片 `N2-SV` 把「笔记面」的保存键改成了纯图标；本片把**待办面**（`TodoEditorView` 的
/// `editorToolbar`，仍在同一个文件 `Plugins/Notes/Views/NotesPanel.swift`）那一枚按**同一条口径**改掉
/// —— 「工具条上不许有文字按钮」（`NFR-UI-01` / `FR-EXEC-13` / 台账第 27 条）。
/// 判据沿用片 `N2-SV` 那三路里的两路（①-a AppKit 树扫描 + 对照件 → 「工具条带内带字按钮 = 0」；
/// ①-b 源码扫描：那一块里不许有 `Text(` / `.titleAndIcon`），另加两处**位置 / 点击路径**的
/// 逐字锚点（`.help` ⟶ `.keyboardShortcut` ⟶ `.disabled` ⟶ `.accessibilityIdentifier("todo-save")`
/// 四行**连着**、动作那一句一字未动）。**为什么两个面各判一遍**：两处是两段独立的代码，
/// 笔记面改了不等于待办面改了 —— 这正是本片存在的理由。
final class NotesEditorSaveProbeTests: XCTestCase {

    override func setUpWithError() throws {
        try XCTSkipUnless(
            UISnapshot.isEnabled,
            "离屏渲染要显式打开：DOYAH_UI_SNAPSHOT=1（取证工具，不进每轮门禁）"
        )
        try XCTSkipIf(
            (ProcessInfo.processInfo.environment["DOYAH_NOTES_DIR"] ?? "").isEmpty,
            "本用例要碰笔记库 ⇒ 必须在临时数据家里跑：`DOYAH_NOTES_DIR` 没设就跳过"
                + "（绝不允许往真实用户数据目录里写测试夹具）"
        )
    }

    // MARK: - 装配

    private typealias Host = (
        state: AppState, workspace: WorkspaceStore, tabs: WorkspaceTabsModel, terminal: TerminalModel
    )

    /// 画的尺寸：与清单里那两张空态图同规格（正文编辑器满宽）。
    private static let size = CGSize(width: 900, height: 560)

    /// 按钮落在图上哪一带：**正文区顶部那一带**。
    ///
    /// 改前（片 `N2-3b` 起）这一带里只有**顶部编辑工具条**（保存键 + 行内四枚 + 来源提示）；
    /// **片 `R3-T` 起正文区第一行 = title 区**（`[新建][保存][标题输入]`），工具条下移一行 ⇒
    /// 这一带现在的住户是 title 区那一行。所以「保存那枚有没有文字」「灰 / 亮」两条像素判据的
    /// **量程都收到了它自己那一格**（`saveKeyWindowFromX` / `saveKeyWindowToX`，取值 = 布局事实）；
    /// 本块常量仍是「这一带从宿主顶边起多高」= 两枚按钮所在的那一行（2× 渲染 ⇒ 0…100px = 0…50pt）。
    private static let buttonBandFromTop = 0
    private static let buttonBandToTop = 100

    /// **保存那一枚自己的 x 窗**（px，2× 渲染）—— 片 `R3-T` 之后这一带里**不再只有它一枚**：
    /// 正文区第一行 = `[新建][保存][标题输入]`（契约 `FR-NOTEUI-09`：人类主人口径「左侧目前是空着，
    /// 可以放那个新建/保存等按钮」），于是「这枚按钮上没有文字」这条**像素**判据必须收到**它自己
    /// 那一格**上量，否则 `新建` 的图标、标题框里的占位字与保存状态字都会被算进跨度里
    /// （**改前实测 203px / x 131…333** —— 那正是这一带换了住户的症状，不是那段代码坏了）。
    ///
    /// 取值 = 布局事实（不是调出来的数）：正文区内边距 `Spacing.l` = 16pt → `新建` 命中区
    /// `Metrics.toolbarButtonWidth` = 28pt → 间距 `Spacing.s` = 8pt ⇒ **保存那一格 x ∈ [52, 80)pt**
    /// = **[104, 160)px**。口径与 `NotesEditorView.saveEntry` 那一段注释同源
    /// （「换排版会动这条带，届时按实测重定」）。
    private static let saveKeyWindowFromX = 104
    private static let saveKeyWindowToX = 160

    @MainActor
    private func makeHost() -> Host {
        let scratch = UISnapshot.outputDirectory.deletingLastPathComponent()
            .appendingPathComponent("ui-snapshot-scratch", isDirectory: true)
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let historyURL = scratch.appendingPathComponent("workspace-history-\(UUID().uuidString).json")

        let state = AppState()
        let workspace = WorkspaceStore.shared
        let tabs = WorkspaceTabsModel(store: WorkspaceHistoryStore(fileURL: historyURL))
        let terminal = TerminalModel()
        return (state, workspace, tabs, terminal)
    }

    // MARK: - 用例

    @MainActor
    func testSaveButtonGreysOutInThreeStates() throws {
        let host = makeHost()
        defer { UISnapshot.clearLicense(from: host.state) }

        // 笔记在 Standard 档下就是整个应用（`LicenseEdition.standard` → `.notesOnly`）。
        let load = try UISnapshot.applyLicense(.standard, to: host.state)
        XCTAssertTrue(host.state.notesEnabled, "Standard 档必须带笔记能力（capabilities.notes）")
        XCTAssertEqual(load.entitlements.edition, .standard, "笔记区在 Standard 档下才是「整个应用」")

        // 三态：空 / 有字 / 删回空。**每一态都从空开始**，只有中间那一态多一个标题字。
        host.state.noteEditorTitle = ""
        host.state.noteEditorBody = ""
        host.state.noteEditorTags = ""
        XCTAssertFalse(host.state.noteEditorHasContent, "前置：起点必须是空编辑器")
        let empty = try render(host, label: "01-empty")

        host.state.noteEditorTitle = "临"
        XCTAssertTrue(host.state.noteEditorHasContent, "前置：填了一个字，判据必须为真")
        let typed = try render(host, label: "02-typed")

        host.state.noteEditorTitle = ""
        XCTAssertFalse(host.state.noteEditorHasContent, "前置：删回空，判据必须回到假")
        let cleared = try render(host, label: "03-cleared")

        // ③ 删回灰：**逐字节相同** —— 这一条与下面两条是「同一只按钮的三个样子」里的收口。
        XCTAssertEqual(
            changedPixels(empty, cleared, fromTop: 0).count, 0,
            "清空之后画出来与空态**不是同一张图** ⇒ 「删回灰」这一条不成立"
        )

        // ① 空着灰：**「保存」那一格**里只有灰墨水。
        //
        // **量程收到它自己那一格**（片 `R3-T`）：正文区第一行现在是 `[新建][保存][标题输入]`，
        // 整带「最暗的那一笔」已经换成 `新建` 的图标（实测量到 64）—— 判据的口径一字未改
        // （「空编辑器上这枚按钮不减淡」），量的对象跟着排版走（`saveKeyWindowFromX/ToX`）。
        let emptyKey = bandDarkest(empty, fromX: Self.saveKeyWindowFromX, toX: Self.saveKeyWindowToX)
        XCTAssertGreaterThanOrEqual(
            emptyKey, 80,
            "空编辑器上「保存」那一格里出现了深墨水（最暗亮度 \(emptyKey)，门槛 ≥ 80，实测基准 91）"
                + " ⇒ 「保存」在空编辑器上不减淡（队列 L-50 的回归）"
        )

        // ② 有内容亮：同一格里出现深墨水，且变的正是那一格。
        let typedKey = bandDarkest(typed, fromX: Self.saveKeyWindowFromX, toX: Self.saveKeyWindowToX)
        XCTAssertLessThanOrEqual(
            typedKey, 60,
            "填了字之后「保存」那一格里**没有**变深（最暗亮度 \(typedKey)，门槛 ≤ 60，实测基准 36）"
                + " ⇒ 「保存」不会亮（有内容却存不下去）"
        )
        // 反证方向（片 `R3-T` 按新排版重定）：**同一格里**那枚图标必须真的从灰变深 ——
        // 空态的最暗必须**亮于**有内容态的最暗，否则上面那两条可能量的是两个不同的东西。
        XCTAssertGreaterThan(
            emptyKey, typedKey,
            "「保存」那一格的墨色没有随内容变化（空态最暗 \(emptyKey) / 有内容态最暗 \(typedKey)）"
                + " ⇒ 这两遍量的不是同一枚按钮"
        )
        let keyCluster = changedPixels(
            empty, typed,
            fromTop: Self.buttonBandFromTop, toTop: Self.buttonBandToTop,
            fromX: Self.saveKeyWindowFromX, toX: Self.saveKeyWindowToX
        )
        XCTAssertGreaterThanOrEqual(
            keyCluster.count, 400,
            "「保存」那一格（x ∈ [\(Self.saveKeyWindowFromX), \(Self.saveKeyWindowToX))）只变了"
                + " \(keyCluster.count) 个像素（门槛 400，实测基准见本用例打印）"
                + " ⇒ 「亮 / 灰」的变化没落在按钮上，判的是别的东西"
        )

        // 三张图留档（`.build/`，已在 `.gitignore`）：判据是像素，图是给人复看的。
        print("📷 notes-save-01-empty 那一格最暗亮度 \(emptyKey)")
        print("📷 notes-save-02-typed 那一格最暗亮度 \(typedKey) ／ 那一格差异 \(keyCluster.count) 像素")
        print("📷 notes-save-03-cleared 与空态差异 0 像素")
    }

    // MARK: - 渲染（**不进快照清单**：本条的判据是像素比较，不是「图长这样」）

    @MainActor
    private func render(_ host: Host, label: String) throws -> NSBitmapImageRep {
        let view = ZStack {
            Theme.surface(.window)
            NotesEditorView()
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .snapshotEnvironment(
            state: host.state,
            workspace: host.workspace,
            tabs: host.tabs,
            terminal: host.terminal
        )
        return try renderPNG(view, label: "notes-save-\(label)", scheme: .aqua).rep
    }

    /// 把任意视图渲染成一张落盘 PNG（`.build/ui-snapshot-state/<label>.png`），返回位图与路径。
    ///
    /// **为什么要有它**（队列 `L-142` 那一批）：同一条渲染路径要跑三种外观（浅色 / 深色 / 对照件），
    /// 各写一遍会出现「三份真相」——底面渲染的差异（窗口 / 布局 / 位图）会伪装成判据的差异。
    @MainActor
    private func renderPNG<V: View>(
        _ view: V, label: String, scheme: NSAppearance.Name
    ) throws -> (rep: NSBitmapImageRep, path: String) {
        let (rep, _, path) = try renderHosted(view, label: label, scheme: scheme)
        return (rep, path)
    }

    /// 同一条渲染路径的**本体**：比 `renderPNG` 多交回一个**宿主 `NSView`**。
    ///
    /// 为什么要多交这一件（片 `N2-SV`）：判据① 要在真渲染出来的宿主里扫 AppKit 树
    /// （`NSButton.title`）—— 那条遍历要宿主本身，而 `renderPNG` 原先只交回位图与路径。
    /// **不另写一条渲染路径**：外观 / 窗口 / 布局 / 位图仍然只有这一份实现（`renderPNG` 成了薄壳，
    /// 三份真相那条纪律照旧）。
    @MainActor
    private func renderHosted<V: View>(
        _ view: V, label: String, scheme: NSAppearance.Name
    ) throws -> (rep: NSBitmapImageRep, hosting: NSView, path: String) {
        let size = Self.size
        // 正文编辑器是 AppKit 自绘（`TextEditor` → 真 `NSTextView`）：没有真实窗口就画不出内容
        // （与 `UISnapshotSidebarStateTests` 同一条实测），所以给一个**不上屏**的 borderless 窗口。
        let appearance = NSAppearance(named: scheme)
        let hosting = NSHostingView(rootView: view)
        hosting.appearance = appearance
        hosting.frame = CGRect(origin: .zero, size: size)

        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = appearance
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        hosting.displayIfNeeded()

        let scale: CGFloat = 2
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int((size.width * scale).rounded()),
            pixelsHigh: Int((size.height * scale).rounded()),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw UISnapshot.SnapshotError.renderFailed("位图分配失败")
        }
        rep.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: rep)

        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw UISnapshot.SnapshotError.encodeFailed(label)
        }
        // 空跑防护：一张什么都没有的图也编码得出来，所以给一个内容下限。
        XCTAssertGreaterThan(
            data.count, 20000,
            "\(label) 只有 \(data.count) 字节 —— 像是渲染成了空白（编辑器没画出来）"
        )
        let directory = UISnapshot.outputDirectory.deletingLastPathComponent()
            .appendingPathComponent("ui-snapshot-state", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("\(label).png")
        try data.write(to: url)
        return (rep, hosting, url.path)
    }

    // MARK: - 编辑面底色：系统底色真的让位了吗（队列 `L-142` · 内测清单 甲2）

    /// 取样矩形（**像素**坐标、左上原点、含 2× 缩放）：落在笔记正文编辑区**内部**、避开正文与边框。
    ///
    /// 坐标按本机实测定（视图 900×560pt ⇒ 1800×1120px）：编辑区从标题行 / 标题框 / 标签框之下开始、
    /// 到按钮行之上结束（空正文时区里只有左上角一个光标）⇒ 取右侧中部这一块，
    /// 点在字上、边框上、或别处都判不出来。
    private static let surfaceSample = (leading: 1000, top: 450, width: 700, height: 220)

    /// 判据：**渲染出来的笔记正文编辑面画的是主题令牌那一种底色**（内测清单 **甲2**）。
    ///
    /// 源码层由 `Scripts/check-editor-surface-tokens.py` 判「每处编辑面都挂 `.editorSurface()`、
    /// 唯一出处走令牌」；这一条补的是「**那几行真的生效了吗**」——
    /// 系统底色那层没让位的话，`.background(...)` 会被它压在底下（**画了等于没画，源码判据看不出来**）。
    ///
    /// **为什么必须深色**：浅色下 `Surface.content` 就是 **纯白 `0xFFFFFF`**，与系统
    /// `textBackgroundColor`（也是纯白）**逐通道相同** ⇒ 浅色判据是**假绿**；
    /// 深色下两者分别是 `palette.content` 的深色值（科技蓝 **`0x0B1A2A`**）与系统的近中性深灰，
    /// 一取色就分得开（内测报的正是深色下的「不成套」）。
    ///
    /// 同一族里带**对照件**：一个**没挂**修饰的裸 `TextEditor`，同一位置取色**必须不等于**令牌值 ——
    /// 对照不红 ⇒ 「相等」这一条根本判不动东西（同第 105 / 108 条的纪律）。
    @MainActor
    func testNoteEditorSurfacePaintsThemeToken() throws {
        let host = makeHost()
        defer { UISnapshot.clearLicense(from: host.state) }
        _ = try UISnapshot.applyLicense(.standard, to: host.state)
        host.state.noteEditorTitle = ""
        host.state.noteEditorTags = ""
        host.state.noteEditorBody = ""

        let size = Self.size
        let scheme = NSAppearance.Name.darkAqua

        let editorView = ZStack {
            Theme.surface(.window)
            NotesEditorView()
        }
        .frame(width: size.width, height: size.height)
        .snapshotEnvironment(
            state: host.state,
            workspace: host.workspace,
            tabs: host.tabs,
            terminal: host.terminal
        )
        let (_, editorPath) = try renderPNG(editorView, label: "notes-surface-dark", scheme: scheme)

        // 对照件：内测甲2 的原样（`TextEditor` 自带系统底色，没挂 `.editorSurface()`）。
        let controlView = ZStack {
            Theme.surface(.window)
            VStack { TextEditor(text: .constant("")) }
                .padding(Spacing.l)
        }
        .frame(width: size.width, height: size.height)
        let (_, controlPath) = try renderPNG(controlView, label: "notes-surface-control-dark", scheme: scheme)

        let expected = UISnapshot.channels(
            of: DesignThemeManager.shared.theme.palette.content.hex(dark: true)
        )
        let sample = Self.surfaceSample

        guard let editorBand = UISnapshot.region(
            ofPNGAt: editorPath, leading: sample.leading, top: sample.top,
            width: sample.width, height: sample.height
        ), let controlBand = UISnapshot.region(
            ofPNGAt: controlPath, leading: sample.leading, top: sample.top,
            width: sample.width, height: sample.height
        ) else {
            XCTFail("取样矩形落在图外了 —— 坐标按本机实测定（1800×1120px），改尺寸要重定")
            return
        }

        let editor = (Int(editorBand.background.0), Int(editorBand.background.1), Int(editorBand.background.2))
        let control = (Int(controlBand.background.0), Int(controlBand.background.1), Int(controlBand.background.2))
        print("🎨 编辑面底色（深色）：笔记正文 \(editor) / 令牌 \(expected) / 对照裸 TextEditor \(control)")

        // ① 笔记正文编辑区 = 主题令牌那一种底色（容差 8：PNG 往返实测偏移 ≤4，见 `sampledRGB` 的注释）。
        for (name, actual, want) in [
            ("R", editor.0, expected.red), ("G", editor.1, expected.green), ("B", editor.2, expected.blue),
        ] {
            XCTAssertLessThanOrEqual(
                abs(actual - want), 8,
                "笔记正文编辑区的 \(name) 通道实测 \(actual)、令牌 \(want) —— 编辑面没走主题令牌"
                    + "（内测清单甲2 的原病：它画的是系统 textBackgroundColor）"
            )
        }

        // ② 对照件必须判得出「不一样」，否则上面那三条是假绿。
        let controlDelta = max(
            abs(control.0 - expected.red),
            max(abs(control.1 - expected.green), abs(control.2 - expected.blue))
        )
        XCTAssertGreaterThan(
            controlDelta, 8,
            "对照件（没挂 `.editorSurface()` 的裸 TextEditor）在这套量法下取到的底色 \(control)"
                + " 与令牌 \(expected) 差不出 8 以上 ⇒ 这条量法分辨不了两种底色，笔记那三条不算数"
        )
    }

    // MARK: - 片 `N2-SV`（派单 `T-20261008-023`）：保存键改**纯图标** + 悬停 tips

    /// 判据②认的「名字」那一份：语言表里的 `notesSave`（工具条那枚按钮的悬停提示读它）。
    private static let saveTipKey = LKey.notesSave

    /// 工具条那一带里「深墨水」的门槛（亮度，0 = 纯黑 / 255 = 纯白）——**先量后定**。
    ///
    /// 这一带里除了那枚按钮，还有一句灰色的来源提示（`L(.notesSourceHint)`，辅助色 ⇒ 亮度远在
    /// 门槛之上）：门槛压在「按钮的墨」与「辅助色的字」之间，量到的就只是**按钮自己**。
    /// 实测读数见 `darkInkSpan` 那三行打印（改前 / 改后各一份）。
    private static let saveInkThreshold = 60

    /// 深墨水**横向跨度**的上限（像素，含 2× 缩放）：一枚图标之内。
    /// 改前那枚是「图标 + 保存」两个字 ⇒ 跨度更长（读数见断言消息），这一条**改前必红**。
    private static let saveInkSpanCeiling = 56

    /// **对照件**：一枚**写着字**的真 `NSButton`（判据① 的空跑防护要它）。
    ///
    /// 为什么必须有它：这块宿主里 SwiftUI 的 `Button` **不落到 `NSButton`**（本文件头注释实测
    /// **0 枚**，`AGENT-SPEC.md` §9 第 87 条同一条读数）⇒ 若「扫到的 `title` 全是空串」这句
    /// 只靠「一枚按钮都扫不到」成立，扫法自己坏了也照样绿（这一族最坏的失效方式）。
    /// 放进一枚带字的真 `NSButton`，同一套遍历**必须**扫到它 —— 两件事同时成立，判据① 才算数。
    private struct ProbeTextButton: NSViewRepresentable {
        let title: String
        func makeNSView(context: Context) -> NSButton {
            let button = NSButton(title: title, target: nil, action: nil)
            button.bezelStyle = .rounded
            return button
        }
        func updateNSView(_ button: NSButton, context: Context) {
            button.title = title
        }
    }

    /// 工具条那一带（`y ∈ [0, 100)` 像素）里**深墨水**（亮度 < `threshold`）的**横向跨度**。
    ///
    /// 「**没有文字**」这件事在像素上量到的就是它：改前「图标 + 保存」两个字 ⇒ 深墨水铺满一个字宽
    /// 有余；改后只剩一枚图标 ⇒ 跨度收在一枚图标之内。四个门槛各打一行读数（60 / 90 / 120 / 150），
    /// 便于复看「门槛压在哪儿、为什么压在那儿」。
    private func darkInkSpan(
        _ rep: NSBitmapImageRep, below threshold: Int, fromX: Int? = nil, toX: Int? = nil
    ) -> (from: Int, to: Int, count: Int) {
        guard let data = rep.bitmapData else { return (0, 0, 0) }
        var from = Int.max
        var to = 0
        var count = 0
        let startX = max(0, fromX ?? 0)
        let endX = min(toX ?? rep.pixelsWide, rep.pixelsWide)
        for y in Self.buttonBandFromTop..<min(Self.buttonBandToTop, rep.pixelsHigh) {
            for x in startX..<endX {
                let index = y * rep.bytesPerRow + x * rep.samplesPerPixel
                let value = luminance(Int(data[index]), Int(data[index + 1]), Int(data[index + 2]))
                if value < threshold {
                    from = min(from, x)
                    to = max(to, x)
                    count += 1
                }
            }
        }
        return count == 0 ? (0, 0, 0) : (from, to, to - from + 1)
    }

    /// 一个视图的**下边缘**离宿主顶边多远（pt；宿主是 SwiftUI 的 `NSHostingView`，通常是翻转的）。
    private func distanceFromTop(of view: NSView, in hosting: NSView) -> CGFloat {
        let rect = hosting.convert(view.bounds, from: view)
        return hosting.isFlipped ? rect.minY : hosting.bounds.height - rect.maxY
    }

    /// 仓里的 `Plugins/Notes/Views/NotesPanel.swift` 源码（判据从**源码**上取的那两半读它）。
    private func notesPanelSource() throws -> String {
        try String(contentsOf: Self.repositoryRoot.appendingPathComponent("Plugins/Notes/Views/NotesPanel.swift"), encoding: .utf8)
    }

    /// **保存键那一块**源码：从动作那一句（`Task { await appState.saveNoteFromEditor() }`）起，
    /// 到内容守卫那一句（`.disabled(!appState.noteEditorHasContent)`）止 —— `.help(…)` 与
    /// `.keyboardShortcut(…)` 都**在块里**。
    ///
    /// 判据与界面**认同一处**：三处锚点（动作 / 悬停 / 内容守卫）无论形态怎么改都得在（内容守卫那
    /// 一处另有 `Tests/EmptyActionButtonGateTests` 看着）—— 找不到就返回空串，调用方据此判红
    /// （「锚点被改了」不许静默当作「那一块干干净净」）。
    private static func saveButtonBlock(in text: String) -> String {
        sourceRegion(
            in: text,
            from: "Task { await appState.saveNoteFromEditor() }",
            to: ".disabled(!appState.noteEditorHasContent)"
        )
    }

    /// 入口里注册的 `NSInitialToolTipDelay`（毫秒）—— 「名字**必须即时出现**」（`FR-EXEC-13` /
    /// 变更记录 v3.249）那一档在本判据里的落点：出厂 2000ms 才是「等好几秒」那条病。
    private static func registeredToolTipDelay(in source: String) -> Int? {
        let pattern = "\"NSInitialToolTipDelay\":\\s*([0-9]+)"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(source.startIndex..<source.endIndex, in: source)
        guard let match = regex.firstMatch(in: source, range: range),
              let valueRange = Range(match.range(at: 1), in: source) else { return nil }
        return Int(source[valueRange])
    }

    // MARK: - 片 `N2-SV` 判据①（无文字按钮）+ 判据②（悬停名字）

    /// ## 判据①：工具条那一枚保存键**没有文字** —— 三路合起来判，谁都别单独承担
    ///
    /// ### 为什么不是卡上点名的那**一路**
    /// 卡上写的是「探针扫描该工具条区 `NSButton.title` ⇒ 断言全为空串」。这一路**在本环境里
    /// 判不动**（读数同一次运行里打出来：这块离屏宿主里 SwiftUI 的 `Button` 不落到 `NSButton`，
    /// 扫到的按钮**只有那枚对照件**）—— 只靠它，改不改都是绿的。所以①拆成三路：
    ///   · **①-a AppKit 树扫描 + 对照件**：往同一宿主里插一枚**带字**的真 `NSButton`（落在工具条
    ///     带**之外**）⇒ 同一套扫法必须扫到它；工具条那一带里一枚带字的 `NSButton` 都不许有
    ///     （打印扫到的 `title` 集合）。这一路是**空跑防护**；
    ///   · **①-b 源码扫描**：保存键那一块里不许出现 `Text(` / `.labelStyle(.titleAndIcon)`
    ///     —— **改前这里必红**（原样是 `Text(L(.notesSave))` + `.titleAndIcon`）；
    ///   · **①-c 渲染级反证**：工具条带里深墨水的**横向跨度**必须收在一枚图标之内
    ///     —— **改前这一条也必红**（「图标 + 保存」两个字比一枚图标宽）。
    ///
    /// ### 判据②「名字从哪来」不锁实现
    /// 卡上两条口径打架（前门建议 `.help("保存")`；`FR-EXEC-13` + 变更记录 v3.249 明写「名字提示
    /// **必须即时出现**」，而系统 `.help` 的出厂延迟是 2000ms）⇒ 判据**按语义判**：那一块必须带
    /// `.help(L(.notesSave))` **或** `.hoverHint(L(.notesSave)…)`，且名字就是语言表的 `notesSave`
    /// （中「保存」/ 英 "Save"）。**即时**那一档由入口那条既有口径承接
    /// （`NSInitialToolTipDelay` ≤ 200ms）—— 本用例把它读出来打印。
    @MainActor
    func testN2SVSaveButtonHasNoTextLabelAndNamesItselfOnHover() throws {
        let host = makeHost()
        defer { UISnapshot.clearLicense(from: host.state) }
        _ = try UISnapshot.applyLicense(.standard, to: host.state)
        // 有内容 ⇒ 那枚按钮**亮着**（灰着的那一态由既有三态用例管，这里不重复判）。
        host.state.noteEditorTitle = "临"
        XCTAssertTrue(
            host.state.noteEditorHasContent,
            "前置：填了字 ⇒ 保存键该是亮的（灰着那一态归既有的三态用例）"
        )

        // ── ①-a / ①-c：同一个宿主上量（AppKit 树扫描 + 像素跨度）─────────────────────
        let controlTitle = "对照·这枚按钮写着字"
        let view = ZStack {
            Theme.surface(.window)
            NotesEditorView()
            ProbeTextButton(title: controlTitle)
                .frame(width: 240, height: 24)
                .offset(y: 150)  // pt：落在工具条带（顶部 50pt）**之外**
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .snapshotEnvironment(
            state: host.state,
            workspace: host.workspace,
            tabs: host.tabs,
            terminal: host.terminal
        )
        let (rep, hosting, _) = try renderHosted(view, label: "n2sv-save-icon-only", scheme: .aqua)

        let buttons = UISnapshot.LiveHost<Never>.findViews(ofType: NSButton.self, in: hosting)
        let scannedTitles = buttons.map(\.title)
        let band = CGFloat(Self.buttonBandToTop) / 2  // px → pt（带高 100px = 50pt）
        let bandTitles = buttons
            .filter { distanceFromTop(of: $0, in: hosting) < band }
            .map(\.title)
        print("🖼 N2-SV ①-a 宿主里的 `NSButton` \(buttons.count) 枚，title 集合 = \(scannedTitles)")
        print("🖼 N2-SV ①-a 工具条那一带（y < \(band)pt）里带字的 `NSButton` = \(bandTitles)")
        XCTAssertTrue(
            scannedTitles.contains(controlTitle),
            "对照件没被扫到（扫到的 title 集合 = \(scannedTitles)）⇒ 这套扫法看不见带字的按钮，"
                + "「工具条里没有文字按钮」那句是**空跑**"
        )
        XCTAssertTrue(
            bandTitles.allSatisfy { $0.isEmpty },
            "工具条那一带里还有带字的 `NSButton`：\(bandTitles)"
                + " —— `FR-EXEC-13` / 台账第 27 条「工具·操作类控件禁文字按钮」"
        )

        // **量程收到「保存」那一格**（片 `R3-T`）：这一带现在的住户是 `[新建][保存][标题输入]`，
        // 整带量出来的跨度会把 `新建` 的图标与标题框里的字算进来（改前实测 203px / x 131…333）。
        // 口径与阈值都不变，只是量程跟着排版走（`saveKeyWindowFromX` / `saveKeyWindowToX`）。
        for threshold in [60, 90, 120, 150] {
            let sample = darkInkSpan(
                rep, below: threshold, fromX: Self.saveKeyWindowFromX, toX: Self.saveKeyWindowToX
            )
            print("🖼 N2-SV ①-c 亮度 < \(threshold) 的墨水：跨度 \(sample.count) 像素（x \(sample.from)…\(sample.to)）")
        }
        let wholeBand = darkInkSpan(rep, below: Self.saveInkThreshold)
        print(
            "🖼 N2-SV ①-c 对照读数（整带，含 `新建` 与标题框）：跨度 \(wholeBand.count) 像素"
                + "（x \(wholeBand.from)…\(wholeBand.to)）"
        )
        let ink = darkInkSpan(
            rep, below: Self.saveInkThreshold, fromX: Self.saveKeyWindowFromX, toX: Self.saveKeyWindowToX
        )
        XCTAssertGreaterThan(
            ink.count, 0,
            "工具条那一带里一枚图标都量不到深墨水（亮度门槛 \(Self.saveInkThreshold)）"
                + " —— 判据的入口没了（按钮被删了？还是渲染成了空白？）"
        )
        XCTAssertLessThanOrEqual(
            ink.count, Self.saveInkSpanCeiling,
            "工具条带里的深墨水横跨 \(ink.count) 像素（上限 \(Self.saveInkSpanCeiling)，x \(ink.from)…\(ink.to)）"
                + " ⇒ 那枚按钮上还挂着**文字**（一枚图标跨不了这么宽）"
        )

        // ── ①-b 源码扫描：保存键那一块里不许有文字控件 ───────────────────────────────
        let source = try notesPanelSource()
        let block = Self.saveButtonBlock(in: source)
        XCTAssertFalse(
            block.isEmpty,
            "截不出「保存」那一块源码 —— 锚点（动作那一句 / 它自己的 `.help(`）被改了，判据自己失效"
        )
        print("📄 N2-SV ①-b 保存键那一块源码（逐字）：\n\(block)")
        XCTAssertTrue(
            block.contains("Image(systemName:"),
            "保存键那一块里连图标都没有 —— 这不是「改纯图标」，是把它掏空了"
        )
        XCTAssertFalse(
            block.contains("Text("),
            "保存键那一块里还有 `Text(` ⇒ 图标上还挂着文字（`FR-EXEC-13` / 台账第 27 条）"
        )
        XCTAssertFalse(
            block.contains(".labelStyle(.titleAndIcon)"),
            "保存键那一块还是 `.labelStyle(.titleAndIcon)` ——「图标 + 文字」的旧形态"
        )

        // ── ② 悬停名字（`.help` 或既有 `HoverHint` 皆可）+「即时」那一档 ────────────────
        let hasHelp = block.contains(".help(L(.notesSave))")
        let hasHover = block.contains(".hoverHint(L(.notesSave)")
        print("📄 N2-SV ② 悬停那一档：`.help(L(.notesSave))` = \(hasHelp) ／ `.hoverHint(L(.notesSave)…)` = \(hasHover)")
        XCTAssertTrue(
            hasHelp || hasHover,
            "保存那枚既没有 `.help(L(.notesSave))` 也没有 `.hoverHint(L(.notesSave)…)`"
                + " —— 悬停读不到名字（`FR-EXEC-13`：名字由悬停提示给出）"
        )
        let chinese = LocalizedStrings.text(Self.saveTipKey, language: .simplifiedChinese)
        let english = LocalizedStrings.text(Self.saveTipKey, language: .english)
        print("📄 N2-SV ② 悬停读到的名字：中「\(chinese)」／ 英「\(english)」")
        XCTAssertEqual(chinese, "保存", "悬停读到的中文名不是「保存」")
        XCTAssertEqual(english, "Save", "悬停读到的英文名不是「Save」")

        let appSource = try String(
            contentsOf: Self.repositoryRoot.appendingPathComponent("App/DoyahStudioApp.swift"),
            encoding: .utf8
        )
        let delay = try XCTUnwrap(
            Self.registeredToolTipDelay(in: appSource),
            "入口里找不到 `NSInitialToolTipDelay` 的注册 —— 系统 tooltip 会退回出厂 2000ms"
                + "（「等好几秒」那条病，变更记录 v3.249）"
        )
        print("📄 N2-SV ② 入口注册的 `NSInitialToolTipDelay` = \(delay)ms（出厂 2000ms ⇒ 「悬停即现」口径）")
        XCTAssertLessThanOrEqual(
            delay, 200,
            "tooltip 首次延迟注册成 \(delay)ms（> 200）—— 名字「必须即时出现」这一档不成立"
        )
    }

    // MARK: - 片 `N2-SV` 判据③（点击仍走原路径）

    /// ## 判据③：点一下那枚按钮，**还是原来那条路**（沿用本文件既有的断言口径）
    ///
    /// 形态换了（图标 + 文字 ⇒ 纯图标），点击路径**一个字都不许动** —— 判据读两处**盘上 / 状态**的
    /// 事实，不读视图自己怎么想：
    ///   · 动作那一边：走生产入口 `saveNoteFromEditor()`（工具条那枚 `Button` 的动作就是它，
    ///     源码锚点见 `saveButtonBlock`），点完状态回到「没有未落库的改动」（`.idle`）；
    ///   · 盘那一边：**另开一个 `NoteLibrary` 连接**读回那一条 ⇒ 正文 / 标题都真是刚写的那一份；
    ///   · 收尾口径（本文件既有）：手动保存之后编辑器清空、回到「新建态」。
    @MainActor
    func testN2SVSaveButtonStillWritesThroughTheSamePath() async throws {
        let host = makeHost()
        defer { UISnapshot.clearLicense(from: host.state) }
        let seeded = try await seedAutosaveNotes(host.state, titles: ["N2-SV 保存键夹具"])
        let note = try XCTUnwrap(seeded.first, "夹具没落库")

        host.state.edit(note)
        host.state.noteEditorTitle = "N2-SV·保存键"
        let typed = "保存键·点一下就该落库·\(UUID().uuidString)"
        host.state.noteEditorBody = typed
        XCTAssertTrue(
            host.state.noteEditorHasContent,
            "前置：有内容 ⇒ 那枚按钮是亮的（灰着那一档归既有的三态用例）"
        )
        let beforeState = host.state.noteSaveState
        print("🖼 N2-SV ③ 点前：noteSaveState = \(beforeState) ／ 按钮可点 = \(host.state.noteEditorHasContent)")

        // 工具条那枚 `Button` 的动作就是这一句（`Plugins/Notes/Views/NotesPanel.swift`）。
        await host.state.saveNoteFromEditor()

        let afterState = host.state.noteSaveState
        let stored = try await readBackFromLibrary(note.id)
        print(
            "🖼 N2-SV ③ 点后：noteSaveState = \(afterState) ／ 盘上正文 = 「\(stored?.body ?? "nil")」"
                + " ／ 编辑器回到新建态 = \(!host.state.noteEditorHasContent)"
        )
        XCTAssertEqual(
            afterState, .idle,
            "点完「保存」之后状态没有回到「没有未落库的改动」（实测 \(afterState)）—— 点击路径被打断了"
        )
        XCTAssertEqual(
            stored?.body, typed,
            "点完「保存」之后盘上没有刚写的那一份（独立连接读回「\(stored?.body ?? "nil")」）"
        )
        XCTAssertEqual(stored?.title, "N2-SV·保存键", "标题那一半也没落库")
        XCTAssertFalse(
            host.state.noteEditorHasContent,
            "手动保存之后编辑器应当清空、回到「新建态」（`saveNoteFromEditor` 的既有口径）"
        )
    }

    // MARK: - 片 `TODO-SV`（派单 `T-20261009-038`）：**待办面**保存键同口径

    /// **待办保存键那一块**源码：从动作那一句（`Task { await appState.saveTodoFromEditor() }`）起，
    /// 到内容守卫那一句（`.disabled(!appState.todoEditorHasContent)`）止 —— `.help(…)` 与
    /// `.keyboardShortcut(…)` 都**在块里**（与 `saveButtonBlock` 同一口径，只换锚点）。
    ///
    /// 找不到锚点就返回空串，调用方据此判红（「锚点被改了」不许静默当作「那一块干干净净」）。
    private static func todoSaveButtonBlock(in text: String) -> String {
        sourceRegion(
            in: text,
            from: "Task { await appState.saveTodoFromEditor() }",
            to: ".disabled(!appState.todoEditorHasContent)"
        )
    }

    /// ## 判据①（无文字按钮·两路）+ ②（悬停名字）：**待办面**那枚保存键
    ///
    /// 与片 `N2-SV` 判的是同一件事，只是换一屏（`TodoEditorView`）—— **两个面的工具条是两段
    /// 独立的代码**（笔记面改了不等于待办面改了，这正是本片存在的理由），所以各判各的：
    ///   · **①-a AppKit 树扫描 + 对照件**：待办工具条那一带里带字的 `NSButton` = **0**
    ///     （「工具条带内带字按钮 = 0」）—— 同一宿主里插一枚带字的**对照件**（落在带外），
    ///     同一套扫法**必须**扫到它，否则这一条是空跑；
    ///   · **①-b 源码扫描**：待办保存键那一块里不许出现 `Text(` / `.labelStyle(.titleAndIcon)`
    ///     —— **改前这里必红**（原样是 `Text(L(.notesSave))` + `.titleAndIcon`）；
    ///   · **② 悬停名字**：那一块必须带 `.help(L(.notesSave))`（名字就是语言表的 `notesSave`
    ///     ⇒ 中「保存」/ 英 "Save"）。「即时」那一档由**入口唯一出处**承接
    ///     （`NSInitialToolTipDelay`，已由 N2-SV 那一例读出并判 ≤ 200ms），本片不重复判。
    /// 位置 / 点击路径那一档另按**逐字锚点**判：动作那一句、`.keyboardShortcut(.defaultAction)`、
    /// 四行连着的那一串（`.help` ⟶ 快捷键 ⟶ `.disabled` ⟶ `.accessibilityIdentifier("todo-save")`）。
    @MainActor
    func testTodoSaveKeyHasNoTextLabelAndNamesItselfOnHover() throws {
        let host = makeHost()
        defer { UISnapshot.clearLicense(from: host.state) }
        _ = try UISnapshot.applyLicense(.standard, to: host.state)
        // 有内容 ⇒ 那枚按钮**亮着**（灰着那一档的判据属性是 `todoEditorHasContent`，
        // 与 `saveTodoFromEditor()` 的第一句守卫是**同一个**属性）。
        host.state.todoEditorTitle = "临"
        XCTAssertTrue(
            host.state.todoEditorHasContent,
            "前置：填了字 ⇒ 待办保存键该是亮的（灰着那一档归 `saveTodoFromEditor()` 的守卫）"
        )

        // ── ①-a：同一个宿主上扫 AppKit 树 ────────────────────────────────────────────
        // 实测口径（同片 N2-SV）：这块离屏宿主里 SwiftUI 的 `Button` **不落到 `NSButton`**，
        // 所以带字的**对照件**必须同时被扫到，这一条才算数（否则是空跑）。
        let controlTitle = "对照·这枚按钮写着字"
        let view = ZStack {
            Theme.surface(.window)
            TodoEditorView()
            ProbeTextButton(title: controlTitle)
                .frame(width: 240, height: 24)
                .offset(y: 150)  // pt：落在工具条带（顶部 50pt）**之外**
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .snapshotEnvironment(
            state: host.state,
            workspace: host.workspace,
            tabs: host.tabs,
            terminal: host.terminal
        )
        let (_, hosting, _) = try renderHosted(view, label: "todo-sv-save-icon-only", scheme: .aqua)

        let buttons = UISnapshot.LiveHost<Never>.findViews(ofType: NSButton.self, in: hosting)
        let scannedTitles = buttons.map(\.title)
        let band = CGFloat(Self.buttonBandToTop) / 2  // px → pt（带高 100px = 50pt）
        let bandTitles = buttons
            .filter { distanceFromTop(of: $0, in: hosting) < band }
            .map(\.title)
        print("🖼 TODO-SV ①-a 宿主里的 `NSButton` \(buttons.count) 枚，title 集合 = \(scannedTitles)")
        print("🖼 TODO-SV ①-a 待办工具条那一带（y < \(band)pt）里带字的 `NSButton` = \(bandTitles)")
        XCTAssertTrue(
            scannedTitles.contains(controlTitle),
            "对照件没被扫到（扫到的 title 集合 = \(scannedTitles)）⇒ 这套扫法看不见带字的按钮，"
                + "「工具条带内带字按钮 = 0」那句是**空跑**"
        )
        XCTAssertTrue(
            bandTitles.allSatisfy { $0.isEmpty },
            "待办工具条那一带里还有带字的 `NSButton`：\(bandTitles)"
                + " ⇒ 「工具条带内带字按钮 = 0」不成立（`NFR-UI-01` / 台账第 27 条禁文字按钮）"
        )

        // ── ①-b 源码扫描：待办保存键那一块里不许有文字控件 ───────────────────────────
        let source = try notesPanelSource()
        let block = Self.todoSaveButtonBlock(in: source)
        XCTAssertFalse(
            block.isEmpty,
            "截不出「待办·保存」那一块源码 —— 锚点（`saveTodoFromEditor()` 那一句 / 内容守卫那一句）"
                + "被改了，判据自己失效"
        )
        print("📄 TODO-SV ①-b 待办保存键那一块源码（逐字）：\n\(block)")
        XCTAssertTrue(
            block.contains("Image(systemName:"),
            "待办保存键那一块里连图标都没有 —— 这不是「改纯图标」，是把它掏空了"
        )
        XCTAssertFalse(
            block.contains("Text("),
            "待办保存键那一块里还有 `Text(` ⇒ 图标上还挂着文字（`NFR-UI-01` / 台账第 27 条）"
        )
        XCTAssertFalse(
            block.contains(".labelStyle(.titleAndIcon)"),
            "待办保存键那一块还是 `.labelStyle(.titleAndIcon)` ——「图标 + 文字」的旧形态"
        )
        XCTAssertTrue(
            block.contains(".keyboardShortcut(.defaultAction)"),
            "待办保存键的快捷键口径被动了（`.keyboardShortcut(.defaultAction)` 不在块里）"
        )

        // ── 位置 / 点击路径：四行**连着**（`.help` ⟶ 快捷键 ⟶ 守卫 ⟶ 标识），动作那一句没动 ──
        let clickPath = [
            ".help(L(.notesSave))",
            ".keyboardShortcut(.defaultAction)",
            ".disabled(!appState.todoEditorHasContent)",
            ".accessibilityIdentifier(\"todo-save\")",
        ].joined(separator: "\n            ")  // 缩进 12 空格：四句在原文件里是**连着**的四行
        print("📄 TODO-SV 位置/点击路径锚点（逐字，四行连着）：\n\(clickPath)")
        XCTAssertTrue(
            source.contains(clickPath),
            "「.help ⟶ 快捷键 ⟶ 守卫 ⟶ 标识」这四行不再**连着**（顺序 / 间距 / 字面被改了）"
                + " ⇒ 「位置与点击路径不变」这一档不成立"
        )
        let identifierHits = source.components(separatedBy: ".accessibilityIdentifier(\"todo-save\")").count - 1
        XCTAssertEqual(
            identifierHits, 1,
            "`todo-save` 这个可读标识在 `NotesPanel.swift` 里出现 \(identifierHits) 次（期望 **1**）"
                + " —— 形态改了，探针挑控件用的那个标识不许换"
        )

        // ── ② 悬停名字：`.help(L(.notesSave))`，名字 = 语言表 notesSave ───────────────
        XCTAssertTrue(
            block.contains(".help(L(.notesSave))"),
            "待办保存那枚没有 `.help(L(.notesSave))` —— 悬停读不到名字（`FR-EXEC-13` / "
                + "`ToolbarIcon.swift` 口径：「有图标没提示」= 0）"
        )
        let chinese = LocalizedStrings.text(Self.saveTipKey, language: .simplifiedChinese)
        let english = LocalizedStrings.text(Self.saveTipKey, language: .english)
        print("📄 TODO-SV ② 悬停读到的名字：中「\(chinese)」／ 英「\(english)」")
        XCTAssertEqual(chinese, "保存", "悬停读到的中文名不是「保存」")
        XCTAssertEqual(english, "Save", "悬停读到的英文名不是「Save」")
    }

    // MARK: - N2-4 自动保存（停顿即存 + 切走即存 + 失败可见 + 无弹窗）

    /// 夹具：写 N 条笔记进**临时**笔记库，并把笔记能力打开。
    ///
    /// **先在临时家里再写**：`DOYAH_NOTES_DIR` 不在场就跳过（`setUpWithError` 已经把住）——
    /// 探针不许往真实用户数据家写夹具（与 `UISnapshotPanelsTests` / `NotesLayoutProbeTests` 同一条纪律）。
    @MainActor
    private func seedAutosaveNotes(_ state: AppState, titles: [String]) async throws -> [Note] {
        let load = try UISnapshot.applyLicense(.standard, to: state)
        XCTAssertEqual(load.entitlements.basis, .licensed, "临时许可证没落地 ⇒ 下面读不到笔记能力")
        XCTAssertTrue(state.notesEnabled, "Standard 档必须带笔记能力（capabilities.notes）")
        var created: [Note] = []
        for (index, title) in titles.enumerated() {
            created.append(
                try await NoteLibrary.defaultLibrary().upsert(
                    NoteDraft(title: title, body: "夹具正文 \(index)")
                )
            )
        }
        await state.reloadNotes()
        return created
    }

    /// **独立连接**读回一条笔记：另开一个 `NoteLibrary`（同一路径、另一个实例）。
    ///
    /// 为什么不用 `AppState.notes`：那是内存态 —— 拿它判「已经存到库里了」等于自己判自己
    /// （判据③「强杀之后内容还在」要的正是「盘上那一份」）。
    private func readBackFromLibrary(_ id: UUID) async throws -> Note? {
        let library = NoteLibrary(databaseURL: NoteLibrary.defaultDatabaseURL())
        return try await library.load().first { $0.id == id }
    }

    /// ## N2-4 判据③（**强杀等价物**）＋ 判据①的「停顿」那一半
    ///
    /// 「编辑 → **不做任何离开动作** → 内容已经在盘上」。为什么这一条就是 `kill -9` 等价物：
    /// `kill -9` 只丢**内存**里那一份，盘上那份是自动保存已经 `COMMIT` 掉的（SQLite 的写是一个事务）；
    /// 所以「没有任何退出 / 切走路径，停顿窗口一到内容就落库」成立 ⇒ 强杀之后重开读到的就是它。
    /// **成对读数**（两遍都读盘）：打字之后（还没到停顿窗口）→ 库里还是旧的；窗口到了 → 库里是新的。
    @MainActor
    func testN24AutosavePersistsOnPauseWithoutAnyExitPath() async throws {
        let host = makeHost()
        defer { UISnapshot.clearLicense(from: host.state) }
        let seeded = try await seedAutosaveNotes(host.state, titles: ["N2-4 停顿即存夹具"])
        let note = try XCTUnwrap(seeded.first, "夹具没落库")

        host.state.edit(note)
        XCTAssertEqual(
            host.state.noteSaveState, .idle,
            "前置：刚装进编辑器就该是「没有未落库的改动」（`setNoteEditorContent` 那一道闸）"
        )

        let typed = "自动保存·停顿即存·\(UUID().uuidString)"
        host.state.noteEditorBody = typed
        XCTAssertEqual(
            host.state.noteSaveState, .pending,
            "改了一个字之后状态不是「未保存」⇒ 自动保存的判据根本立不起来"
        )

        // 成对读数①：还没到停顿窗口 —— **盘上**那一份还是旧的。
        let before = try await readBackFromLibrary(note.id)
        XCTAssertNotEqual(
            before?.body, typed,
            "还没到停顿窗口，盘上就已经是新内容了 ⇒ 这一段量的不是「停顿即存」"
        )

        // 只等停顿窗口 —— **不点任何东西**（这一条就是要证明「没有退出路径也会落库」）。
        await host.state.awaitPendingNoteAutosave()

        // 成对读数②：盘上那一份已经是新的了。
        let after = try await readBackFromLibrary(note.id)
        XCTAssertEqual(
            after?.body, typed,
            "停顿窗口到了（约 \(NoteAutosave.pauseWindow)）而盘上还是旧内容 ⇒ 停顿即存没落地"
        )
        XCTAssertEqual(host.state.noteSaveState, .idle, "写完 ⇒ 状态要回到「没有未落库的改动」")
        XCTAssertGreaterThan(
            after?.updatedAt ?? .distantPast, before?.updatedAt ?? .distantPast,
            "盘上那份的时间戳没往前走 ⇒ 这一条读到的可能还是写之前那一份"
        )
        print(
            "🧷 N2-4 ③ 停顿即存（无任何退出/切走动作）：独立连接读回正文 = 「\(after?.body ?? "nil")」"
                + "（写前 = 「\(before?.body ?? "nil")」）"
        )
    }

    /// ## N2-4 判据①②：**切走即存**（同一篇重开 / 换一篇再回来）
    ///
    /// 两半都在**盘上**判（独立连接），不是读内存：
    ///   ① 编辑 → **直接返回列表**（点同一条 = 单击进预览）→ 重开该篇 ⇒ 内容在；
    ///   ② 编辑 → **点选另一篇** → 回原篇 ⇒ 内容已存。
    @MainActor
    func testN24LeavingTheNoteFlushesImmediately() async throws {
        let host = makeHost()
        defer { UISnapshot.clearLicense(from: host.state) }
        let seeded = try await seedAutosaveNotes(host.state, titles: ["N2-4 切走即存甲", "N2-4 切走即存乙"])
        let first = try XCTUnwrap(seeded.first, "夹具甲没落库")
        let second = try XCTUnwrap(seeded.last, "夹具乙没落库")
        XCTAssertNotEqual(first.id, second.id, "两篇夹具是同一条 —— 判据②「换一篇」就无从谈起")

        // ── ① 编辑 → 直接返回列表 → 重开该篇 ─────────────────────────────────────
        host.state.edit(first)
        let typed = "自动保存·切走即存甲·\(UUID().uuidString)"
        host.state.noteEditorBody = typed
        XCTAssertEqual(host.state.noteSaveState, .pending, "前置：有未落库的改动")

        host.state.handleNoteRowClick(first, modifiers: [])  // 无修饰单击 = 打开这一条（进预览）
        XCTAssertEqual(
            host.state.noteEditorBody, typed,
            "① 点回同一条之后编辑器里立刻不是刚写的那一份 ⇒ 「读完就没了」那一路又回来了"
        )
        await host.state.awaitPendingNoteAutosave()
        let storedAfterLeaving = try await readBackFromLibrary(first.id)
        XCTAssertEqual(
            storedAfterLeaving?.body, typed,
            "① 返回列表那一下没有把改动落库（盘上还是旧的）"
        )
        XCTAssertEqual(host.state.noteSaveState, .idle, "① 落库之后状态要回到干净")

        // 重开该篇：**从库里重新读**（把内存那份换掉），再点开它。
        await host.state.reloadNotes()
        let reopened = try XCTUnwrap(
            host.state.notes.first { $0.id == first.id }, "重读之后找不到那一篇了"
        )
        XCTAssertEqual(reopened.body, typed, "① 重读回来的正文不是刚写的那一份")
        host.state.handleNoteRowClick(reopened, modifiers: [])
        XCTAssertEqual(host.state.noteEditorBody, typed, "① 重开该篇之后编辑器里就是它")

        // ── ② 编辑 → 点选另一篇 → 回原篇 ⇒ 内容已存 ───────────────────────────────
        host.state.edit(reopened)
        let typedAgain = "自动保存·切走即存甲·第二遍·\(UUID().uuidString)"
        host.state.noteEditorBody = typedAgain
        XCTAssertEqual(host.state.noteSaveState, .pending, "前置：第二遍也有未落库的改动")

        host.state.handleNoteRowClick(second, modifiers: [])
        XCTAssertEqual(
            host.state.noteEditorBody, second.body,
            "② 点另一篇之后编辑器里不是那一篇 ⇒ 下面那条断言看的不是「换走」这件事"
        )
        await host.state.awaitPendingNoteAutosave()
        let storedSecond = try await readBackFromLibrary(first.id)
        XCTAssertEqual(
            storedSecond?.body, typedAgain,
            "② 点走之后原篇那一份没落库"
        )

        let backToFirst = try XCTUnwrap(host.state.notes.first { $0.id == first.id }, "① 的夹具不见了")
        host.state.handleNoteRowClick(backToFirst, modifiers: [])
        XCTAssertEqual(
            host.state.noteEditorBody, typedAgain,
            "② 回原篇之后编辑器里不是已存的那一份"
        )
        print(
            "🧷 N2-4 ①② 切走即存：两半都从独立连接读回 —— ①「\(storedAfterLeaving?.body ?? "nil")」"
                + " ②「\(storedSecond?.body ?? "nil")」"
        )
    }

    /// ## N2-4 判据⑥：**自动保存失败路径有可见线索**（并同时判判据④「全程无弹窗」）
    ///
    /// 触发方式（可复跑）：把临时笔记库那个目录 + 库文件**改成只读** —— 下一次写库必失败
    /// （SQLite 连 `-journal` 都建不出来）。判据四条：
    ///   ① 状态那一格进 `.failed` 且**带一句原因**（工具条那一枚画的就是它）；
    ///   ② 状态栏那句里有「自动保存失败」（第二个可见线索）；
    ///   ③ **不弹框**：`errorMessage`（那个框的开关）必须还是 `nil` —— 验收判据④；
    ///   ④ **改动没丢**：编辑器里还是刚敲的那一份（失败不等于把内容也抹了）。
    /// 另加**反向对照**：同一条坏路上手动「保存」**仍然**给那个可复制的框 ——
    /// 否则「上面第 ③ 条是绿的」也可能只是因为「压根没在写」。
    @MainActor
    func testN24FailureIsVisibleAndNeverAPopup() async throws {
        let host = makeHost()
        defer { UISnapshot.clearLicense(from: host.state) }
        let seeded = try await seedAutosaveNotes(host.state, titles: ["N2-4 失败路径夹具"])
        let note = try XCTUnwrap(seeded.first, "夹具没落库")

        host.state.edit(note)
        let typed = "自动保存·失败路径·\(UUID().uuidString)"
        host.state.noteEditorBody = typed

        let directory = NoteLibrary.defaultDirectory()
        let databaseURL = NoteLibrary.defaultDatabaseURL()
        let fileManager = FileManager.default
        // 先记下原权限，判完**一定**还回去（否则临时数据家删不掉、下一轮清不干净）。
        let directoryPermissions = (try? fileManager.attributesOfItem(atPath: directory.path)[.posixPermissions]) as? NSNumber
        let filePermissions = (try? fileManager.attributesOfItem(atPath: databaseURL.path)[.posixPermissions]) as? NSNumber
        defer {
            try? fileManager.setAttributes(
                [.posixPermissions: directoryPermissions ?? NSNumber(value: 0o755)], ofItemAtPath: directory.path
            )
            try? fileManager.setAttributes(
                [.posixPermissions: filePermissions ?? NSNumber(value: 0o644)], ofItemAtPath: databaseURL.path
            )
        }
        try fileManager.setAttributes([.posixPermissions: NSNumber(value: 0o555)], ofItemAtPath: directory.path)
        try fileManager.setAttributes([.posixPermissions: NSNumber(value: 0o444)], ofItemAtPath: databaseURL.path)
        print("🧷 N2-4 ⑥ 触发方式：chmod 0555 \(directory.path) + chmod 0444 \(databaseURL.lastPathComponent)")

        await host.state.awaitPendingNoteAutosave()

        guard case .failed(let reason) = host.state.noteSaveState else {
            XCTFail("写库必失败的那条路上，状态还是 \(host.state.noteSaveState) ⇒ 失败没有出路（判据⑥）")
            return
        }
        XCTAssertFalse(reason.isEmpty, "失败那一档没有原因 ⇒ 工具条上那句话说不清「为什么没存上」")
        XCTAssertTrue(
            host.state.statusMessage.contains(L(.notesAutoSaveFailed)),
            "状态栏里没有「\(L(.notesAutoSaveFailed))」那句：实测「\(host.state.statusMessage)」"
        )
        XCTAssertNil(
            host.state.errorMessage,
            "自动保存失败弹了框（`errorMessage` 是那个框的开关）⇒ 验收判据④「全程无弹窗」不成立"
        )
        XCTAssertEqual(host.state.noteEditorBody, typed, "失败之后编辑器里那一份被抹掉了 —— 改动丢了")

        // 反向对照：同一条坏路上，手动「保存」仍然给那个可复制的框。
        await host.state.saveNoteFromEditor()
        XCTAssertNotNil(
            host.state.errorMessage,
            "反向对照不成立：同一条坏路上手动保存也没报错 ⇒ 上面「没弹框」那一条是假绿"
        )
        host.state.errorMessage = nil
        print("🧷 N2-4 ⑥ 失败可见：state=\(host.state.noteSaveState) 原因=「\(reason)」")
    }

    /// ## N2-4 判据⑤：**工具条保存状态键存在且可读**
    ///
    /// 「键」两头都要可读：
    ///   · **文案键**（`LKey`）：三态各一个、`idle` 不占地方；两个语言都没缺（缺一语言 = 死键）；
    ///   · **界面锚点**：工具条那一行读的就是 `appState.noteSaveState`，标识唯一出处是
    ///     `NoteAutosave.statusIdentifier`（源锚点，从仓里真读源码来判 —— 不把锚点抄进判据）。
    /// 再加**渲染级**一条：`.pending` 那一档真的画了东西 —— 与「已经写完、内容还在」那一态比，
    /// 唯一的差别就是那一枚状态字，两图必须不一样（按钮在两边都是亮的）。
    @MainActor
    func testN24ToolbarSaveStateKeyIsReadable() async throws {
        let host = makeHost()
        defer { UISnapshot.clearLicense(from: host.state) }
        let seeded = try await seedAutosaveNotes(host.state, titles: ["N2-4 状态键夹具"])
        let note = try XCTUnwrap(seeded.first, "夹具没落库")

        // ① 三态各有键；`idle` 不画（没有未落库的改动就不占地方）。
        XCTAssertNil(NoteSaveState.idle.languageKey, "`idle` 不该有状态文字 —— 常态下多一行永远亮着的字看不出问题")
        let keyed: [NoteSaveState] = [.pending, .saving, .failed("原因")]
        for state in keyed {
            let key = try XCTUnwrap(state.languageKey, "\(state) 没有文案键")
            let chinese = LocalizedStrings.text(key, language: .simplifiedChinese)
            let english = LocalizedStrings.text(key, language: .english)
            XCTAssertFalse(chinese.isEmpty, "\(key) 缺中文")
            XCTAssertFalse(english.isEmpty, "\(key) 缺英文")
            XCTAssertNotEqual(chinese, english, "\(key) 中英一模一样 ⇒ 语言表那一半没落地")
            XCTAssertNotEqual(chinese, key.rawValue, "\(key) 在语言表里查不到（回落成了键名）")
        }
        XCTAssertEqual(NoteAutosave.statusIdentifier, "notes-editor-save-state", "状态那一格的可读名字被改了")

        // ② 源锚点：工具条读的就是这一份状态（判据与界面认同一个名字）。
        let root = Self.repositoryRoot
        let panel = try String(contentsOf: root.appendingPathComponent("Plugins/Notes/Views/NotesPanel.swift"), encoding: .utf8)
        XCTAssertTrue(
            panel.contains("appState.noteSaveState.languageKey"),
            "`NotesPanel.swift` 里找不到「按状态取文案键」那一处 —— 工具条没有再读这份状态"
        )
        XCTAssertTrue(
            panel.contains("NoteAutosave.statusIdentifier"),
            "`NotesPanel.swift` 里找不到 `NoteAutosave.statusIdentifier` —— 状态那一格没有可读名字"
        )
        let appState = try StateSourceScope.text()
        // **2026-12-14 跟版**：笔记族出 target 之后，这几条接线的实现搬进
        // `Plugins/NotesFeature/Sources`（`StateSourceScope` 已把插件五份纳入扫描面）——
        // 状态声明那一格从宿主的 `private(set)` 变成插件里的 `public`（宿主只留转发）。
        for anchor in ["flushNoteAutosave()", "awaitPendingNoteAutosave()", "NoteAutosave.pauseWindow", "@Published public var noteSaveState"] {
            XCTAssertTrue(appState.contains(anchor), "`NotesFeature` 里找不到「\(anchor)」—— 自动保存的接线掉了")
        }
        // 判据④的另一半（源码级）：自动保存这条路上**不许**出现弹框入口。
        // 段落边界跟着搬家后的文件走（编辑器那一份的 `MARK` 起点 → 检索那一份的 `deleteNote`）。
        let autosaveRegion = Self.sourceRegion(
            in: appState,
            from: "// MARK: - 编辑器（片 `N2-4` · 人类主人令 `T-20261007-006` 第二节第六条）",
            to: "public func deleteNote(id: UUID) async"
        )
        XCTAssertFalse(autosaveRegion.isEmpty, "截不出自动保存那一段源码 —— 锚点被改了（判据自己失效）")
        for forbidden in [".alert(", "confirmationDialog(", "NSAlert"] {
            XCTAssertFalse(
                autosaveRegion.contains(forbidden),
                "自动保存那一段里出现了 `\(forbidden)` —— 验收判据④「全程无弹窗」"
            )
        }

        // ③ 渲染级：`.pending` 那一档真的画在工具条上。
        host.state.edit(note)
        host.state.noteEditorTitle = "临"
        XCTAssertEqual(host.state.noteSaveState, .pending, "前置：打字之后应当是「未保存」")
        let pending = try render(host, label: "04-autosave-pending")
        await host.state.awaitPendingNoteAutosave()
        XCTAssertEqual(host.state.noteSaveState, .idle, "写完 ⇒ 状态回到干净（这一态就是上面那一态的对照）")
        XCTAssertEqual(host.state.noteEditorTitle, "临", "对照态要求内容都还在 —— 两边只有那一枚状态字不同")
        let saved = try render(host, label: "05-autosave-idle")

        let band = changedPixels(
            pending, saved, fromTop: Self.buttonBandFromTop, toTop: Self.buttonBandToTop
        )
        XCTAssertGreaterThan(
            band.count, 0,
            "「未保存 / 已写完」两态在工具条那一带上逐像素相同 ⇒ 状态那一格没有真的画出来"
        )
        print(
            "🧷 N2-4 ⑤ 状态那一格：pending 最暗 \(bandDarkest(pending)) / 已写完最暗 \(bandDarkest(saved))"
                + " ／ 工具条带差异 \(band.count) 像素"
        )
    }

    // MARK: - N2-4 判据③ 的**进程级**那一半：真的 `SIGKILL` 自己

    /// 交接单：phase 1 把「哪一条笔记、期望正文」写下来给 phase 2 读。
    private struct Kill9Handoff: Codable {
        let noteID: UUID
        let expectedBody: String
        let databasePath: String
    }

    /// phase 1 要用的环境变量（驱动脚本 `Scripts/test-note-autosave-kill9.sh` 设它）。
    private static let kill9PhaseKey = "DOYAH_AUTOSAVE_KILL9"
    private static let kill9HandoffKey = "DOYAH_AUTOSAVE_KILL9_HANDOFF"

    /// **phase 1：打字 → 等停顿窗口 → 真的 `SIGKILL` 自己**。
    ///
    /// 为什么是 `kill(getpid(), SIGKILL)` 而不是「退出」：`SIGKILL` **不可捕获、不给任何收尾机会**
    /// —— 与用户从活动监视器里「强制退出」是同一条路（`kill -9 <pid>` 就是发它）。
    /// 于是「重开之后内容还在」这句话就只能靠**盘上那一份**成立，别的解释全被堵死。
    ///
    /// 默认跳过（`DOYAH_AUTOSAVE_KILL9` 不在场 ⇒ `XCTSkip`）：这一条会**把自己所在的进程杀掉**，
    /// 绝不能混进常规探针跑（那会把 `swift test` 的收尾也一起带走）。
    @MainActor
    func testN24Kill9PhaseOneTypeThenForceKill() async throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(
            environment[Self.kill9PhaseKey] == "type",
            "进程级那条要显式打开：`\(Self.kill9PhaseKey)=type`（驱动脚本在 Scripts/）"
        )
        let handoffPath = try XCTUnwrap(
            environment[Self.kill9HandoffKey],
            "没给交接单路径（`\(Self.kill9HandoffKey)`）⇒ 强杀之后那一遍读不到「期望什么」"
        )

        let host = makeHost()
        let seeded = try await seedAutosaveNotes(host.state, titles: ["N2-4 强杀夹具"])
        let note = try XCTUnwrap(seeded.first, "夹具没落库")
        host.state.edit(note)
        let typed = "自动保存·强杀·\(UUID().uuidString)"
        host.state.noteEditorBody = typed

        // 等停顿窗口：**不做任何离开 / 退出动作**（这一条要证明的就是「没人做任何事也落库了」）。
        await host.state.awaitPendingNoteAutosave()
        try await readBackFromLibrary(note.id)  // 落库自证：读得回来才写交接单

        let handoff = Kill9Handoff(
            noteID: note.id,
            expectedBody: typed,
            databasePath: NoteLibrary.defaultDatabaseURL().path
        )
        try JSONEncoder().encode(handoff).write(to: URL(fileURLWithPath: handoffPath))
        print("🧷 N2-4 ③ phase 1：已落库并写好交接单，接下来 `SIGKILL` 自己（pid \(getpid())）")
        // **必须刷新**：这一行之后进程就要被 `SIGKILL` 带走，而 stdout 重定向到文件时是块缓冲 ——
        // 不刷新的话读数会跟着缓冲区一起消失（实测：驱动脚本看不到这一行，只能判「没跑到」）。
        fflush(stdout)

        kill(getpid(), SIGKILL)
        // 到不了这儿 —— `SIGKILL` 不可捕获（留这一行是给读代码的人看的）。
        XCTFail("`SIGKILL` 之后还活着 ⇒ 这一条没有真的强杀")
    }

    /// **phase 2：另起一个进程**读交接单 + 读盘，断言「最近一次自动保存的内容在」。
    @MainActor
    func testN24Kill9PhaseTwoReadBackAfterForceKill() async throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(
            environment[Self.kill9PhaseKey] == "read",
            "phase 2 要显式打开：`\(Self.kill9PhaseKey)=read`（驱动脚本在 Scripts/）"
        )
        let handoffPath = try XCTUnwrap(environment[Self.kill9HandoffKey], "没给交接单路径")
        let handoff = try JSONDecoder().decode(
            Kill9Handoff.self, from: try Data(contentsOf: URL(fileURLWithPath: handoffPath))
        )
        // **另开一个连接、另起一个进程**读盘 —— 上一个进程已经被 `SIGKILL` 带走了。
        let library = NoteLibrary(databaseURL: URL(fileURLWithPath: handoff.databasePath))
        let stored = try await library.load().first { $0.id == handoff.noteID }
        XCTAssertEqual(
            stored?.body, handoff.expectedBody,
            "强杀之后重开，盘上没有「最近一次自动保存」的内容 ⇒ 判据③不成立"
        )
        print("🧷 N2-4 ③ phase 2：强杀后重开，独立进程读回正文 = 「\(stored?.body ?? "nil")」")
    }

    // MARK: - N2-4 辅助：仓里真读源码

    /// 仓库根：`#filePath` = 本文件在仓里的绝对路径 ⇒ 上两级就是根。
    private static var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // TestsUISnapshot
            .deletingLastPathComponent()  // 仓根
    }

    /// 截一段源码（首尾锚点都必须找得到；找不到给空串 —— 调用方会据此判红，
    /// 「锚点被改了」不许静默当作「那一段干干净净」）。
    private static func sourceRegion(in text: String, from start: String, to end: String) -> String {
        guard let startRange = text.range(of: start),
              let endRange = text.range(of: end, range: startRange.upperBound..<text.endIndex) else {
            return ""
        }
        return String(text[startRange.upperBound..<endRange.lowerBound])
    }

    // MARK: - 像素判读

    /// 两张图在 `y ∈ [fromTop, toTop)` 那一带里**变掉的像素**（含两侧的亮度，供断言消息里报读数）。
    /// `toTop = nil` ⇒ 一直到图底（判「整图变了多少」时用它）。
    ///
    /// 容差 8（RGB 绝对值之和）：抗锯齿与字体光栅化在两遍之间本来就可能有 1~2 的差，
    /// 而「灰 → 深」这种变化是几十上百的量级（实测 118 → 33）。
    private func changedPixels(
        _ lhs: NSBitmapImageRep, _ rhs: NSBitmapImageRep, fromTop: Int, toTop: Int? = nil,
        fromX: Int? = nil, toX: Int? = nil
    ) -> [(x: Int, y: Int, left: Int, right: Int)] {
        guard let lData = lhs.bitmapData, let rData = rhs.bitmapData else { return [] }
        let lRow = lhs.bytesPerRow, rRow = rhs.bytesPerRow
        let spp = lhs.samplesPerPixel
        var out: [(Int, Int, Int, Int)] = []
        let end = min(toTop ?? lhs.pixelsHigh, lhs.pixelsHigh)
        let startX = max(0, fromX ?? 0)
        let endX = min(toX ?? lhs.pixelsWide, lhs.pixelsWide)
        for y in fromTop..<end {
            for x in startX..<endX {
                let li = y * lRow + x * spp
                let ri = y * rRow + x * spp
                let lr = Int(lData[li]), lg = Int(lData[li + 1]), lb = Int(lData[li + 2])
                let rr = Int(rData[ri]), rg = Int(rData[ri + 1]), rb = Int(rData[ri + 2])
                let delta = abs(lr - rr) + abs(lg - rg) + abs(lb - rb)
                if delta > 8 {
                    out.append((x, y, luminance(lr, lg, lb), luminance(rr, rg, rb)))
                }
            }
        }
        return out.map { (x: $0.0, y: $0.1, left: $0.2, right: $0.3) }
    }

    /// 按钮那一带里**最暗的墨水亮度**（0 = 纯黑，255 = 纯白）。
    ///
    /// 为什么用「最暗」而不是平均：这一带里除了按钮还有别的浅色墨水（片 `N2-3b` 那句话的来源提示
    /// `L(.notesSourceHint)`；片 `R3-T` 之后还有 `新建` 的图标与标题框里的占位字），平均会把两者的
    /// 差摊平；而「灰着 / 亮着」的区别恰恰就在**最深的那一笔**上 —— 减淡的标签画不出深墨水。
    ///
    /// `fromX` / `toX` 给定时只在那一段列里量（`R3-T` 起用它把量程收到**保存那一格**上，见
    /// `saveKeyWindowFromX` / `saveKeyWindowToX`）。
    private func bandDarkest(_ rep: NSBitmapImageRep, fromX: Int? = nil, toX: Int? = nil) -> Int {
        guard let data = rep.bitmapData else { return 255 }
        var darkest = 255
        let startX = max(0, fromX ?? 0)
        let endX = min(toX ?? rep.pixelsWide, rep.pixelsWide)
        for y in Self.buttonBandFromTop..<min(Self.buttonBandToTop, rep.pixelsHigh) {
            for x in startX..<endX {
                let index = y * rep.bytesPerRow + x * rep.samplesPerPixel
                let value = luminance(
                    Int(data[index]), Int(data[index + 1]), Int(data[index + 2])
                )
                if value < darkest { darkest = value }
            }
        }
        return darkest
    }

    private func luminance(_ red: Int, _ green: Int, _ blue: Int) -> Int {
        (red * 299 + green * 587 + blue * 114) / 1000
    }
}

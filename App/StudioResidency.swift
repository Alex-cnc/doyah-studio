import AppKit
import SwiftUI
import DoyahCore

/// `NFR-ALL-GATE-REL-006` 的 **App 侧接线**：关窗不终止 + 菜单栏常驻入口。
///
/// 为什么需要这一层：口径（什么时候该常驻、要不要留状态项）早在 `Core/BackgroundResidency.swift`
/// 里有纯函数与 13 例用例，但 **2026-11-21 复核发现没人调它** ——
/// `grep BackgroundResidency` 只命中定义与两处注释，没有 `applicationShouldTerminate…`、
/// 也没有 `NSStatusItem`。结果就是条文里的「关窗不终止通道」在真机上根本不成立：
/// 点窗口红叉，进程跟着走，IM 通道一起断。
///
/// 分工（与 Core 的约定）：
/// * **判**要不要常驻、要不要留图标 ⇒ `BackgroundResidency`（纯函数，有用例）；
/// * **做**：拦窗口关闭、建状态项、把窗口叫回来 ⇒ 本文件（AppKit 活，机器测不到，靠真机点验）。
///
/// 边界（不判的部分）：本文件不判「IM 通道真的连着」——那是通道自己的状态；
/// 这里只读它「配没配」（`environment != nil`），与 `BackgroundResidency` 的口径一致。
@MainActor
final class StudioResidencyController: NSObject {
    static let shared = StudioResidencyController()

    /// 输入取自 `AppState`：开关意愿 + 通道是否配了 + 是否用户显式退出。
    private var inputs: (() -> ResidencyInputs)?
    private weak var window: NSWindow?
    private var windowDelegate: StudioResidencyWindowDelegate?
    private var statusItem: NSStatusItem?
    /// **显式退出优先**：从状态项点「退出」或系统要求终止时置位，之后不再拦窗口。
    private(set) var explicitQuit = false
    private var observer: NSObjectProtocol?

    /// 装一次：拿到取值闭包 ⇒ 订阅「开关/通道变了」并同步状态项。
    func install(inputs: @escaping () -> ResidencyInputs) {
        self.inputs = inputs
        if observer == nil {
            observer = NotificationCenter.default.addObserver(
                forName: .doyahResidencyInputsChanged,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.syncStatusItem() }
            }
        }
        syncStatusItem()
        // 点验留痕：语言与状态项**是否建出来**一次写清，并把两个输入的实际值带上 ——
        // 不然「未建」时分不清是开关没开、还是通道被判成没配（2026-12-02 连踩三次）。
        // 注意：不能看菜单标题（本应用状态项只有图像，`menu?.item(at:0)?.title` 恒为 nil）。
        StartupLog.write("常驻接线：语言=\(LocalizationManager.shared.effectiveLanguage.rawValue) "
            + "状态项=\(statusItem == nil ? "未建" : "已建")"
            + " 输入=lA:\(currentInputs?.launchAtLogin ?? false) im:\(currentInputs?.imChannelEnabled ?? false)")
    }

    /// 当前这一跳的完整输入（把 `explicitQuit` 合并进去，别让调用方各写一份）。
    private var currentInputs: ResidencyInputs? {
        guard let inputs else { return nil }
        let raw = inputs()
        return ResidencyInputs(
            launchAtLogin: raw.launchAtLogin,
            imChannelEnabled: raw.imChannelEnabled,
            explicitQuit: explicitQuit
        )
    }

    /// `NSApplicationDelegate` 回调的落点：**关掉最后一个窗口要不要终止**。
    /// 没有装接线（探针 / 用例宿主）时按系统默认（终止）—— 不许因为「没配」就变成常驻。
    func shouldTerminateAfterLastWindowClosed() -> Bool {
        guard let currentInputs else { return true }
        return BackgroundResidency.onLastWindowClosed(currentInputs) == .terminate
    }

    /// 把主窗口交给本层：关窗时才有东西可拦、状态项才有窗口可叫回来。
    func attach(window: NSWindow) {
        guard self.window !== window else { return }
        self.window = window
        let proxy = StudioResidencyWindowDelegate(controller: self)
        // **链住既有 delegate**：SwiftUI 现在没装，但以后装了就顶掉它的后果很怪
        // （窗口关不掉的另一类毛病），所以只在自己不拦的时候转交给它。
        proxy.next = window.delegate
        windowDelegate = proxy
        window.delegate = proxy
    }

    /// 用户从状态项点「打开主窗口」。
    func showMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let window {
            window.makeKeyAndOrderFront(nil)
        } else if let first = NSApp.windows.first {
            // 窗口对象已经被系统收走（真关过一次）⇒ 用现有窗口兜底，不新造一个。
            first.makeKeyAndOrderFront(nil)
        }
    }

    /// 用户从状态项点「退出」。
    func quit() {
        explicitQuit = true
        NSApp.terminate(nil)
    }

    /// 关窗拦截点的实现：常驻 ⇒ **只把窗口收起来**（`orderOut`），不真关。
    ///
    /// 为什么不是「真关 + 靠 SwiftUI 再开一个」：窗口一关，编辑器/终端那一整棵子树的
    /// 现场（滚动位置、撤销栈、页签选择）就没了 —— 而常驻的全部意义是「人不在也不断线」，
    /// 回来还要接着用。`orderOut` 的观感与关窗一致，状态全留。
    fileprivate func interceptClose(_ sender: NSWindow) -> Bool {
        guard let currentInputs, BackgroundResidency.onLastWindowClosed(currentInputs) == .keepRunning
        else { return true }
        sender.orderOut(nil)
        return false
    }

    /// 状态项：**只在真常驻时出现**（`BackgroundResidency.wantsStatusItem`），
    /// 否则菜单栏会多出一个「点了没反应」的图标。
    func syncStatusItem() {
        guard let currentInputs, BackgroundResidency.wantsStatusItem(currentInputs) else {
            if let statusItem {
                NSStatusBar.system.removeStatusItem(statusItem)
                self.statusItem = nil
            }
            return
        }
        // 已经在 ⇒ **也要把文案刷一遍**（`relocalize`）：状态项建在语言加载之前的话，
        // 标题会一直停在启动语言 —— 2026-12-01 真机就是这样（界面中文、菜单英文）。
        if statusItem != nil {
            relocalize()
            return
        }
        // 长度收窄到 24pt（默认 squareLength 更宽）：菜单栏项多时系统会把最左的项收进 `<<`
        // 隐藏区，收窄几 pt 是让法斗留在可见区里的最小代价（2026-12-02 实测被隐藏过）。
        let item = NSStatusBar.system.statusItem(withLength: 24)
        // 菜单栏图标 = **Doyah Studio 头像的圆形小版**（2026-12-02 人类主人令：拿 `icon-1024.png`
        // 这张标准法斗形象做，就是 App 头像本身）。**不设 `isTemplate`** —— 单色剪影把法斗压成
        // 「大立耳 + 一个洞」，20pt 读作猪/熊（连否四轮）；头像缩下去颜色和形状都还在。
        // 资源由 `Scripts/make-status-icon.swift` 生成（降采样 + 圆形裁切）。
        // 取不到就退爪印，不退数据库圆柱 —— 那正是主人否掉的那个形象。
        let mascot = NSImage(named: "status-item-doyah")
        mascot?.size = NSSize(width: 20, height: 20)
        mascot?.isTemplate = false
        item.button?.image = mascot ?? NSImage(systemSymbolName: "pawprint.fill",
                                               accessibilityDescription: nil)
        item.button?.toolTip = LocalizedStrings.text(
            .residencyStatusItemTip,
            language: LocalizationManager.shared.effectiveLanguage
        )
        let menu = NSMenu()
        let open = NSMenuItem(
            title: LocalizedStrings.text(.residencyOpenWindow, language: LocalizationManager.shared.effectiveLanguage),
            action: #selector(handleOpen(_:)),
            keyEquivalent: ""
        )
        open.target = self
        menu.addItem(open)
        menu.addItem(.separator())
        let quit = NSMenuItem(
            title: LocalizedStrings.text(.residencyQuit, language: LocalizationManager.shared.effectiveLanguage),
            action: #selector(handleQuit(_:)),
            keyEquivalent: ""
        )
        quit.target = self
        menu.addItem(quit)
        item.menu = menu
        statusItem = item
        relocalize()
    }

    /// 语言切换后状态项文案要跟着变（菜单栏不随视图树重建）。
    func relocalize() {
        statusItem?.button?.toolTip = LocalizedStrings.text(
            .residencyStatusItemTip,
            language: LocalizationManager.shared.effectiveLanguage
        )
        if let menu = statusItem?.menu {
            menu.item(at: 0)?.title = LocalizedStrings.text(
                .residencyOpenWindow, language: LocalizationManager.shared.effectiveLanguage)
            menu.item(at: 2)?.title = LocalizedStrings.text(
                .residencyQuit, language: LocalizationManager.shared.effectiveLanguage)
        }
    }

    @objc private func handleOpen(_ sender: Any?) { showMainWindow() }
    @objc private func handleQuit(_ sender: Any?) { quit() }
}

/// 窗口 delegate 代理：只接管**关闭**这一件事，其余原样转交给原 delegate。
private final class StudioResidencyWindowDelegate: NSObject, NSWindowDelegate {
    weak var controller: StudioResidencyController?
    weak var next: NSWindowDelegate?

    init(controller: StudioResidencyController) {
        self.controller = controller
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let controller else { return next?.windowShouldClose?(sender) ?? true }
        // 常驻时只收窗口、不关；不常驻时把判断交回原 delegate（没有就按系统默认 true）。
        let allowed = controller.interceptClose(sender)
        if allowed { return next?.windowShouldClose?(sender) ?? true }
        return false
    }
}

/// `NSApplicationDelegate`：系统在「关掉最后一个窗口」时问的就是这一个方法。
/// 放在 `@NSApplicationDelegateAdaptor` 里挂上，不引 SwiftUI 的场景回调（那一个不覆盖这条）。
final class StudioAppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        MainActor.assumeIsolated {
            StudioResidencyController.shared.shouldTerminateAfterLastWindowClosed()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            StudioResidencyController.shared.syncStatusItem()
        }
    }
}

/// 把宿主窗口交给 `StudioResidencyController` 的一粒钩子（零尺寸、不参与布局）。
struct ResidencyWindowCapture: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async {
            if let window = view.window {
                StudioResidencyController.shared.attach(window: window)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if let window = nsView.window {
            StudioResidencyController.shared.attach(window: window)
        }
    }
}

extension Notification.Name {
    /// 开关意愿 / 通道配置变了 ⇒ 常驻口径要重新算一次（状态项跟着增删）。
    static let doyahResidencyInputsChanged = Notification.Name("doyah.residency.inputsChanged")
}

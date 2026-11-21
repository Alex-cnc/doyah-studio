import AppKit
import DoyahCore
import SwiftUI

/// 设计令牌的**平台绑定**：把 `Core/DesignTokens` 的纯数据换成 AppKit / SwiftUI 的类型。
///
/// 为什么分两层：Core 不 import AppKit（NFR-MAINT-02 / DR-03），
/// 所以"色值与数值"留在 Core（可单测），"NSColor / Color / Font"在这里。
/// 颜色一律解析成**动态色**（跟随系统外观），视图里不必自己判断深浅色。
enum Theme {

    // MARK: 语义字体

    /// 排版级差里的角色 —— 视图里写 `Theme.font(.body)`，不写 `size: 13`。
    enum TextStyle: String, CaseIterable {
        case display      // 窗口 / 面板主标题
        case title        // 区块标题
        case body
        case bodyStrong
        case data         // 数值列（等宽数字，小数点对齐）
        case mono         // 代码 / 终端
        case monoSmall    // 行号 / 小代码
        case caption      // 表头 / 状态栏
        case icon         // 工具条上的图标（与正文同字号，但固定 medium 字重）
    }

    // MARK: 颜色
    //
    // 2026-09-29（L-80 ㈠）：令牌取色**一律带主题**（`color(in:)`）。主题从 `DesignThemeManager`
    // 现取，与强调色同一个理由：缓存下来就会出现"换了主题但这一屏还是旧配色"。
    // 视图里仍然只写 `Theme.surface(.panel)` —— "当前是哪个主题"这件事收在这一层，不在上百处调用点。

    /// 当前主题（`ui.designTheme`）。
    static var designTheme: DesignTheme { DesignThemeManager.shared.theme }

    static func surface(_ surface: Surface) -> Color {
        // **壁纸皮肤**（第 5 套主题「深空苍穹」）：开着时表面按**值表里的定值**半透明，
        // 照片就从面板底下透出来。口径收在这一层 —— 上百处调用点仍然只写 `Theme.surface(.panel)`，
        // 不该有任何一处自己写 `.opacity(0.4)` 去模拟这件事（那会让"哪个主题更透"有两处口径）。
        guard let level = WallpaperSkinPreference.activeLevel(theme: designTheme, in: .standard) else {
            return opaqueSurface(surface)
        }
        return opaqueSurface(surface).opacity(level.opacity(of: surface))
    }

    /// **半透明表面色的 NSColor 版**（AppKit 视图专用：`NSTextView` / `NSTableView` / 自绘 `NSView`）。
    ///
    /// 为什么必须有这一件（2026-11-21 人类主人真机点验）：「数据库查询界面和 Terminal 的界面
    /// 都是黑色的」，而侧栏能透出壁纸。根因在**两条取色通道不等价**：
    /// `Theme.surface(_:)` 在壁纸皮肤下按值表半透明（SwiftUI 那一侧对了），
    /// 而 AppKit 那一侧一直写 `Theme.nsColor(Surface.content)` —— 那个永远满不透明，
    /// 于是编辑区 / 结果表 / 终端把壁纸整块挡死。
    ///
    /// 口径与 `surface(_:)` **完全同一条**：`activeLevel` 说话、值表说话，视图不自己写 alpha
    /// （否则「哪个主题更透」就有两处口径）。
    static func nsSurfaceColor(_ surface: Surface) -> NSColor {
        let base = nsColor(surface.color(in: designTheme))
        guard let level = WallpaperSkinPreference.activeLevel(theme: designTheme, in: .standard) else {
            return base
        }
        return base.withAlphaComponent(level.opacity(of: surface))
    }

    /// **浮层衬底（paper）**：主题自身的面板色，**刻意不走壁纸半透明**。
    ///
    /// 为什么单开一个入口：`surface(_:)` 在壁纸皮肤（如「深空苍穹」）下会按值表**故意半透明**，
    /// 让照片透出来 —— 这对内容区是对的，对**压在内容上的浮层**就是错的（同一张照片从两层透上来，
    /// 文字必糊）。浮层要的是「同一主题色、但不透」⇒ 直接用不透明取值，明暗随主题各自求值，
    /// 既不假黑也不是系统材质（口径见详设 §5.3.9、概设 §8.11 层次规则）。
    static func paper(_ surface: Surface = .raised) -> Color { opaqueSurface(surface) }

    /// 终端底色（**终端调色板**的颜色，不走 `Surface` 令牌）。
    ///
    /// 终端底色原本写死不透明 ⇒ 不管壁纸开不开，那一整块都把照片挡掉（人类主人 2026-10-16 实机点验：
    /// 「terminal 区域都是挡住了壁纸」）。这里按值表的 `terminalOpacity` 透出照片，
    /// 同时保住文本可读性（不是"越透越好"）。
    static func terminalBackground(_ palette: TerminalPalette) -> NSColor {
        let base = nsColor(palette.background)
        guard let level = WallpaperSkinPreference.activeLevel(theme: designTheme, in: .standard) else {
            return base
        }
        // 压在照片上要**提一档亮度**：终端调色板的 `background` 是按"纯深色屏"调的（#14171E），
        // 直接半透明压在照片上就是一整块黑洞（2026-11-21 人类主人：「Terminal 还太暗了一点」）。
        // 朝当前主题的 `panel` 混一档 —— 仍在深色家族里，只是不再死黑；倍率是**观感档位**，
        // 要调就调这一个数（终端调色板本身不动：它还要服务不透明主题与「终端配色」设置）。
        let lift = CGFloat(WallpaperSkinPreference.terminalLiftFraction)
        let lifted = base.blended(withFraction: lift, of: nsColor(Surface.panel.color(in: designTheme))) ?? base
        return lifted.withAlphaComponent(level.terminalOpacity)
    }

    /// **不透视**的表面色（令牌原值，永远满不透明）。
    ///
    /// 谁要用它：① 壁纸的**蒙版** —— 它本来就是"压照片的那层玻璃"，若自己也是半透明的，
    /// 值表里的定值会被再乘一遍、当场失真；② 任何"要盖住下面"的场合（含资源缺失时的兜底底色）。
    static func opaqueSurface(_ surface: Surface) -> Color {
        Color(nsColor: nsColor(surface.color(in: designTheme)))
    }

    static func text(_ tone: TextTone) -> Color {
        Color(nsColor: nsColor(tone.color(in: designTheme)))
    }

    /// 强调家族色（`AccentFamily`：accent / accentGlow / accentSoft / teal / warm）。
    ///
    /// 谁要用它：**用户提问那一格**（见 `AgentChatView` 的 `.user` 分支）—— 主人 2026-10-31：
    /// 「用户输入的文字和 Agent 返回的文字颜色是一样的，一眼望去难以区分」，所以用户的字走暖金。
    static func accent(_ tone: AccentFamily) -> Color {
        Color(nsColor: nsColor(tone.color(in: designTheme)))
    }

    /// 对话区「用户说的话」的正文色（**对话区专用**）。
    ///
    /// 主人 2026-10-31：「用户输入的文字和 Agent 返回的文字颜色一样，一眼难以区分」→ 要金黄；
    /// 先用 `accentWarm` 试过，主人回「还不够金黄」⇒ 换成饱和金：#FFC740（深色底，对比 ≈11）/ #8A5E00（浅色底，对比 ≈6.5）。
    /// 与主题无关联是有意的：这表达「谁在说话」，不是「当前哪套配色」——三套主题下同一个金。
    static func chatUser(_ scheme: ColorScheme) -> Color {
        Color(nsColor: nsColor(hex: scheme == .dark ? 0xFFC740 : 0x8A5E00))
    }

    /// 对话区「这一句是谁说的 / 这是哪一类内容」的一组色。
    ///
    /// 主人 2026-10-31 拍板（先看图，再定稿）：「待我批准用紫色没问题，但是批准是绿色，
    /// 拒绝应该是红色」。规矩只有一条 —— **一屏最多三种有彩色**：
    ///   金 = 人（用户）· 蓝 = 机器动作（命令/参数）· 紫 = 等你拍板；
    /// 其余全中性（助手正文 / 系统提示 / 思考）。成功与失败只出现在徽章与按钮上，从不染正文，
    /// 这样金黄才显眼，而不是满屏都在喊。
    ///
    /// 取值与「哪套主题」解耦是有意的：这表达「谁在说话」，不是「当前什么配色」——
    /// 三套主题下同一个金、同一个蓝。深/浅两档只是把亮色压暗，色相不动。
    enum ChatSpeaker: String, CaseIterable, Sendable {
        /// 用户说的话（行首 `>` 同色）
        case user
        /// 助手正文（中性高对比）
        case assistant
        /// 命令与参数（`run_command("…")` 那一行）
        case command
        /// 系统 / 界面自己的话（notice、时间线事件）
        case notice
        /// 思考段（比正文淡一档，字号也小一号）
        case thinking
        /// 等待人拍板（卡片描边 + 「待你决定」徽章；**批准/拒绝按钮走绿/红，不用紫**）
        case pending

        /// 深色下饱和、浅色下压暗（同为金/蓝/紫，只是明度不同）。
        func hex(dark: Bool) -> UInt32 {
            switch self {
            case .user:      return dark ? 0xFFC740 : 0x8A5E00
            case .assistant: return dark ? 0xE6EDF2 : 0x1B2733
            case .command:   return dark ? 0x7AB0FA : 0x1C63C4
            case .notice:    return dark ? 0x8FA3B0 : 0x5B6B78
            case .thinking:  return dark ? 0x6E8B9A : 0x7A8A96
            case .pending:   return dark ? 0xA78BFA : 0x5B3FB5
            }
        }
    }

    /// 取「谁在说话」的色。界面里**不写死 hex**：换主题只改这张表。
    static func chat(_ speaker: ChatSpeaker, _ scheme: ColorScheme) -> Color {
        Color(nsColor: nsColor(hex: speaker.hex(dark: scheme == .dark)))
    }

    static func status(_ tone: StatusTone) -> Color {
        Color(nsColor: nsColor(tone.color(in: designTheme)))
    }

    /// 分类色：**不带主题**是有意的（身份色与配色无关，见 `CategoricalTone` 的注释）。
    static func categorical(_ tone: CategoricalTone) -> Color {
        Color(nsColor: nsColor(tone.color))
    }

    static func syntax(_ tone: SyntaxTone) -> Color {
        Color(nsColor: nsColor(tone.color(in: designTheme)))
    }

    /// 发丝线：不是固定的灰，而是"当前外观下的 1px 亮/暗线"。
    ///
    /// 做法上它必须叠加在已有表面上，所以用低透明度而不是不透明色 ——
    /// 这样在 content / panel / sidebar 上都成立，不需要为每个表面各配一条线。
    static func hairline(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(Hairline.darkAlpha(in: designTheme))
            : Color(nsColor: nsColor(hex: Hairline.lightHex(in: designTheme)))
    }

    // MARK: 字体

    static func font(_ style: TextStyle) -> Font {
        let font = nsFont(style)
        return Font(font)
    }

    static func nsFont(_ style: TextStyle) -> NSFont {
        switch style {
        case .display:
            return .systemFont(ofSize: TypeScale.displaySize, weight: .semibold)
        case .title:
            return .systemFont(ofSize: TypeScale.titleSize, weight: .semibold)
        case .body:
            return .systemFont(ofSize: TypeScale.bodySize, weight: .regular)
        case .bodyStrong:
            return .systemFont(ofSize: TypeScale.bodySize, weight: .semibold)
        case .data:
            // 数值列仍用系统等宽数字字体：它要的是"小数点对齐"，与用户在 FR-EDIT-26 里
            // 选的代码字体是两件事（换成比例感强的代码字体会让数字列参差）。
            return .monospacedDigitSystemFont(ofSize: TypeScale.dataSize, weight: .regular)
        case .mono:
            // 代码 / 终端：字体族与字号来自用户偏好（FR-EDIT-26），由 `FontManager` 统一交付。
            return FontManager.shared.monospaceNSFont()
        case .monoSmall:
            // 行号这类小字：跟随同一偏好，但矮一档 —— 换算后仍要落在合法区间内。
            let size = max(
                CGFloat(MonospaceFontSize.minimum),
                FontManager.shared.monospaceNSFont().pointSize - 1
            )
            return FontManager.shared.monospaceNSFont(size: size)
        case .caption:
            return .systemFont(ofSize: TypeScale.captionSize, weight: .medium)
        case .icon:
            // 图标与正文同字号（13），字重固定 medium —— 这样一套工具条里的图标不会大小不一。
            return .systemFont(ofSize: TypeScale.bodySize, weight: .medium)
        }
    }

    // MARK: 强调色（AppKit 自绘视图用）
    //
    // 从 `AccentManager` 现取而不是缓存：强调色是用户可配置的，
    // 缓存下来就会出现"改了强调色但结果表的选中条还是旧的"。

    static var accentNSColor: NSColor { AccentManager.shared.accentNSColor }

    /// 强调色的 SwiftUI 形态（与根视图 `.tint` 同源）。
    static var accentColor: Color { AccentManager.shared.accentColor }

    /// 选中行的淡填充（与活动栏、侧栏同一套语言；透明度取自 `Overlay.Selection`）。
    static var accentTintNSColor: NSColor {
        AccentManager.shared.accentNSColor.withAlphaComponent(isDarkAppearance ? Overlay.Selection.darkAlpha : Overlay.Selection.lightAlpha)
    }

    /// 发丝线颜色（叠加在表面上，故用低透明度而不是不透明灰）。
    static var hairlineNSColor: NSColor {
        isDarkAppearance
            ? NSColor.white.withAlphaComponent(Hairline.darkAlpha(in: designTheme))
            : nsColor(hex: Hairline.lightHex(in: designTheme))
    }

    /// 当前绘图外观是否深色。
    static var isDarkAppearance: Bool {
        NSAppearance.current.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    // MARK: 终端（FR-EDIT-29）
    //
    // 终端的色值全部来自 `Core/TerminalPalette`（可单测的纯数据），这里只做
    // "外观 → 色板 → NSColor" 的绑定。视图里不再出现裸色值：
    // 深 / 浅两套色板的对比度由 `TerminalPaletteTests` 守着。

    /// 当前外观对应的终端色板。
    static func terminalPalette(isDark: Bool? = nil) -> TerminalPalette {
        TerminalPalette.standard(dark: isDark ?? isDarkAppearance)
    }

    static func nsColor(_ rgb: TerminalPalette.RGB) -> NSColor {
        NSColor(
            srgbRed: CGFloat(rgb.red) / 255,
            green: CGFloat(rgb.green) / 255,
            blue: CGFloat(rgb.blue) / 255,
            alpha: 1
        )
    }

    static func terminalColor(_ rgb: TerminalPalette.RGB) -> Color {
        Color(nsColor: nsColor(rgb))
    }

    /// 一格文字的前景色（粗体提亮 / 暗淡 / 反显都在 Core 里算好）。
    static func terminalForeground(for cell: TerminalCell, isDark: Bool) -> NSColor {
        nsColor(terminalPalette(isDark: isDark).resolvedForeground(for: cell))
    }

    /// 一格文字的背景色；`nil` 表示"就是终端底色"（不必铺底，省一次填充）。
    static func terminalBackground(for cell: TerminalCell, isDark: Bool) -> NSColor? {
        guard let rgb = terminalPalette(isDark: isDark).resolvedBackground(for: cell) else { return nil }
        return nsColor(rgb)
    }

    // MARK: 底层

    // AppKit 视图（编辑器 / 结果网格 / 终端）需要 NSColor，这里给三个语义重载。
    static func nsColor(_ surface: Surface) -> NSColor { nsColor(surface.color(in: designTheme)) }
    static func nsColor(_ tone: TextTone) -> NSColor { nsColor(tone.color(in: designTheme)) }
    static func nsColor(_ tone: SyntaxTone) -> NSColor { nsColor(tone.color(in: designTheme)) }
    static func nsColor(_ tone: StatusTone) -> NSColor { nsColor(tone.color(in: designTheme)) }

    /// 把一个令牌色解析成动态 `NSColor`（自动跟随系统外观）。
    static func nsColor(_ color: ThemeColor) -> NSColor {
        let light = Self.nsColor(hex: color.light)
        let dark = Self.nsColor(hex: color.dark)
        return NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        }
    }

    /// 直接由十六进制构造动态色（强调色用得到）。
    static func nsColor(hex: UInt32) -> NSColor {
        let (red, green, blue) = ColorContrast.components(hex)
        return NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
    }

    /// 令牌色 + 浓度（底色 / 半透明叠加用，如 `FR-STD-WS-EDIT-020` 的括号匹配底色）。
    ///
    /// 为什么不能拿 `nsColor(color).withAlphaComponent(a)` 凑：上面那个动态色是靠
    /// `NSColor(name:dynamicProvider:)` 实现的，`withAlphaComponent` 会把它的动态性丢掉
    /// （深浅两套只剩一套）。所以这里照同一套写法把 alpha 揉进两套值里。
    static func nsColor(_ color: ThemeColor, alpha: CGFloat) -> NSColor {
        let light = Self.nsColor(hex: color.light).withAlphaComponent(alpha)
        let dark = Self.nsColor(hex: color.dark).withAlphaComponent(alpha)
        return NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        }
    }
}

/// 发丝线视图：**替代系统 `Divider()`**（名字带 View 是为了不与 `Core.Hairline` 的透明度令牌重名）。
///
/// 系统分隔线在深浅两套外观下各是一个固定灰，与我们的表面令牌不总是一致；
/// 而"分隔"这件事在整个界面里出现几十次，差一点点就很显眼。
/// 用 1 物理像素 + 低透明度叠加在任意表面上都成立。
struct HairlineView: View {

    var vertical: Bool = false

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Rectangle()
            .fill(Theme.hairline(scheme))
            .frame(
                width: vertical ? Metrics.hairline : nil,
                height: vertical ? nil : Metrics.hairline
            )
    }
}

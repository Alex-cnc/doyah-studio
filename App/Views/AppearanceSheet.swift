import DoyahCore
import SwiftUI

/// 「外观」面板（FR-EDIT-33）：选强调色。
///
/// 关键设计：**每一项都画出真实效果**，而不是只给一块色卡 ——
/// 选中行（淡填充 + 左侧 2pt 强调条）、主按钮（实心填充 + 白字）、焦点环，
/// 这三个正是强调色在整个界面里**唯一**会出现的地方。
/// 用户看到的就是以后每天看到的东西，选色不再是"凭想象"。
///
/// 本文件也是**令牌层的第一块迁移样板**：间距 / 圆角 / 字号 / 发丝线全部取自
/// `Spacing` / `Radius` / `Theme`，没有任何裸数字与裸颜色
/// （由 `Scripts/check-design-tokens.py` 的棘轮守着）。
struct AppearanceSheet: View {

    @EnvironmentObject private var accent: AccentManager
    @EnvironmentObject private var appState: AppState
    /// 订阅字体偏好（FR-EDIT-26）：改完立即反映到预览与界面。
    @ObservedObject private var fonts = FontManager.shared
    /// 订阅**主题**偏好（FR-EDIT-33 扩写 · 队列 L-80 ㈡）：换主题整块面板立刻跟着换。
    /// 用 `@ObservedObject` 订阅而不是在渲染时现取一次 —— 否则选了主题这张面板自己不会变
    /// （其它面板会因为根视图重建而变，只有它自己被落在这句话上）。
    @ObservedObject private var designTheme = DesignThemeManager.shared
    /// 手输的字体族（FR-EDIT-26 补充）：系统列表只列**等宽**族，但用户机器上
    /// 可能装了列表认不出来的等宽字体（字体元数据里 `isFixedPitch` 没标对），手输是唯一出路。
    @State private var typedFamily: String = ""
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    /// **面板级初值注入**（队列 `L-89` ㈡；形状照 L-12：只给初值、不是测试后门、生产路径不传）。
    ///
    /// 为什么需要它：这块面板有五段、`ScrollView` 只给 560pt，**字体那一段（含 SQL 预览）默认
    /// 落在折线以下** —— 用户滚一下就能看到，但**判据在离屏渲染里看不到**（只能拍到上面三段）。
    /// 给了「初始滚动位置」之后，「折线以下那一段长什么样」第一次有了机器证据。
    /// 生产路径（`MainWindow`）不传 ⇒ 停在顶部，与从前逐字一致
    /// （第 93 轮实测：不传初值渲染出来的 PNG 与改前**逐字节相同**）。
    private let initialScrollAnchor: UnitPoint

    init(initialScrollAnchor: UnitPoint = .top) {
        self.initialScrollAnchor = initialScrollAnchor
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            // 四段内容加起来会比屏幕矮不少，给个上限并允许滚动 ——
            // 否则小屏上「关闭」按钮会被顶出可视区（这条是面板变长之后必须补的）。
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    landingSection
                    Divider()
                    themeSection
                    Divider()
                    designThemeSection
                    Divider()
                    accentSection
                    Divider()
                    fontSection
                    Divider()
                    terminalSection
                }
            }
            .frame(maxHeight: 560)
            .defaultScrollAnchor(initialScrollAnchor)
            Divider()
            footer
        }
        .frame(width: 560)
    }

    // MARK: 头部

    private var header: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(L(.appearanceTitle))
                .font(Theme.font(.title))
            Text(L(.appearanceThemeNote))
                .font(Theme.font(.caption))
                .foregroundStyle(Theme.text(.secondary))
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.m)
    }

    // MARK: 笔记首屏（`FR-NTS-ALL-HOME-001`）

    /// 默认落页的二选一（笔记 / 待办 —— 笔记在前，2026-12-24 主人令）。
    ///
    /// 为什么落在这一面板：macOS 上**唯一的设置面板**就是它（菜单「外观…」），
    /// 而契约 §15.17 把设置项钉在「设置页『通用 / 外观』组」、且**不进关于页**（关于页只读）。
    /// 为什么只有两个取值、且**没有**「记住上次所在页」那一档：需求 §3.5.18「不做」原文 ——
    /// 隐式落页说不清也判不了。
    ///
    /// 写入口只有一个（`AppState.setNoteLandingPage`）：本视图不碰 `UserDefaults`，
    /// 否则「设置里改了、重启没变」这类缺陷在界面上没有任何症状。
    private var landingSection: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(L(.notesLandingSection))
                .font(Theme.font(.caption))
                .foregroundStyle(Theme.text(.secondary))

            Picker("", selection: landingBinding) {
                // 两个取值的名字复用笔记区那一枚切换器的文案：同一个概念不另起说法。
                ForEach(NoteLandingPage.allCases, id: \.self) { page in
                    Text(L(page == .todos ? .notesModuleTodos : .notesTitle)).tag(page)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityIdentifier("notes-landing-picker")

            Text(L(.notesLandingHint))
                .font(Theme.font(.caption))
                .foregroundStyle(Theme.text(.tertiary))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.m)
    }

    /// 偏好那一格的读写都经 `AppState` 一个入口（本视图只做呈现）。
    private var landingBinding: Binding<NoteLandingPage> {
        Binding(
            get: { appState.noteLandingPage },
            set: { appState.setNoteLandingPage($0) }
        )
    }

    // MARK: 主题（FR-EDIT-26）

    /// 主题三态。与终端配色是**两个偏好**：这里管整个界面，终端那一段允许单独覆盖。
    private var themeSection: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(L(.appearanceThemeSection))
                .font(Theme.font(.caption))
                .foregroundStyle(Theme.text(.secondary))

            Picker("", selection: $appState.appearanceMode) {
                ForEach(AppearancePreference.allCases, id: \.self) { mode in
                    // 复用终端那三个档位的文案：三态是同一个概念，不该有两套说法。
                    Text(L(Self.label(for: mode))).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Text(L(.appearanceThemeHint))
                .font(Theme.font(.caption))
                .foregroundStyle(Theme.text(.tertiary))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.m)
    }

    // MARK: 字体（FR-EDIT-26）

    /// 等宽字体族与字号。**族在编辑器与终端之间共用**（字形要一致），
    /// 字号则各有各的：编辑器用这里的，终端在本面板下一段单独设。
    private var fontSection: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(L(.appearanceFontSection))
                .font(Theme.font(.caption))
                .foregroundStyle(Theme.text(.secondary))

            Picker(L(.appearanceMonoFamily), selection: familyBinding) {
                Text(L(.appearanceMonoSystem)).tag(String?.none)
                ForEach(FontManager.availableMonospacedFamilies, id: \.self) { family in
                    Text(family).tag(String?.some(family))
                }
            }

            // 手输字体族：列表里没有、但你确定它是等宽的字体，可以在这里直接写族名。
            HStack(spacing: Spacing.s) {
                TextField(L(.appearanceMonoFamilyCustom), text: $typedFamily)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { applyTypedFamily() }
                DialogActionButton(systemName: "checkmark", title: L(.appearanceMonoApply)) { applyTypedFamily() }
                    .disabled(typedFamily.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            // 当前**实际生效**的字体：选了什么、最后用了什么，必须能看出来。
            Text(L(.appearanceMonoEffective, fonts.resolution.effectiveFamily ?? L(.appearanceMonoSystem)))
                .font(Theme.font(.caption))
                .foregroundStyle(Theme.text(.secondary))

            Stepper(
                L(.appearanceMonoSize, fonts.effectivePreference.size),
                value: sizeBinding,
                in: MonospaceFontSize.minimum...MonospaceFontSize.maximum
            )

            if let requested = fonts.resolution.requestedFamily {
                // 两种"没生效"要说清楚：**根本不存在** vs **存在但不是等宽**。
                // 后者更严重（列会对歪、终端格子会错），文案不能与前者混成一句。
                let key: LKey = {
                    if case .notMonospaced = fonts.resolution { return .appearanceMonoNotMonospaced }
                    return .appearanceMonoFallback
                }()
                Text(L(key, requested))
                    .font(Theme.font(.caption))
                    .foregroundStyle(Theme.status(.warning))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(L(.appearanceMonoHint))
                .font(Theme.font(.caption))
                .foregroundStyle(Theme.text(.tertiary))
                .fixedSize(horizontal: false, vertical: true)

            // 预览：用**当前字体**画一行 SQL —— 选完立刻看到字形与字号。
            Text("select id, name from orders where total > 100;")
                .font(Theme.font(.mono))
                .foregroundStyle(Theme.terminalColor(
                    AppState.systemIsDarkAppearance
                        ? TerminalPalette.deepSeaDark.foreground
                        : TerminalPalette.deepSeaLight.foreground
                ))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Spacing.s)
                .background(Theme.surface(.content))
                .clipShape(RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                        .strokeBorder(Theme.hairline(scheme), lineWidth: Metrics.hairline)
                )
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.m)
    }

    /// 应用手输的字体族：原样存用户的选择（判定与回落交给 `FontManager` / Core），
    /// 这样"打错一个字"不会把偏好改坏 —— 用户改回正确名字就立刻生效。
    private func applyTypedFamily() {
        let trimmed = typedFamily.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        fonts.select(family: trimmed)
    }

    private var cursorStyleBinding: Binding<TerminalCursorStyle> {
        Binding(
            get: { appState.terminalCursorPreference.appearance.style },
            set: { style in
                appState.terminalCursorPreference = TerminalCursorPreference(
                    appearance: TerminalCursorAppearance(
                        style: style,
                        blinks: appState.terminalCursorPreference.appearance.blinks
                    )
                )
            }
        )
    }

    /// 星云皮肤开关的绑定（星空紫「星云皮肤」· 2026-10-01 需求提出者要的「皮肤」质感；派单 `T-20261001-031`／`T-20261001-037`；队列 `L-153`）。走 `DesignThemeManager` 而不是本地 `@State` ——
    /// 落盘与通知都由它一处负责（与主题、强调色同一纪律）。
    private var nebulaSkinBinding: Binding<Bool> {
        Binding(
            get: { designTheme.isNebulaSkinEnabled },
            set: { designTheme.setNebulaSkinEnabled($0) }
        )
    }

    /// 壁纸**档位**的绑定（稳 / 中 / 震撼 —— 人类主人 2026-10-16 要的「可以调节」）。
    private var wallpaperStrengthBinding: Binding<Int> {
        Binding(
            get: { designTheme.wallpaperStrength },
            set: { designTheme.setWallpaperStrength($0) }
        )
    }

    /// 壁纸皮肤开关的绑定（两张壁纸由人类主人 2026-10-16 命名）。同走 `DesignThemeManager`。
    private var wallpaperSkinBinding: Binding<Bool> {
        Binding(
            get: { designTheme.isWallpaperSkinEnabled },
            set: { designTheme.setWallpaperSkinEnabled($0) }
        )
    }

    private var cursorBlinkBinding: Binding<Bool> {
        Binding(
            get: { appState.terminalCursorPreference.appearance.blinks },
            set: { blinks in
                appState.terminalCursorPreference = TerminalCursorPreference(
                    appearance: TerminalCursorAppearance(
                        style: appState.terminalCursorPreference.appearance.style,
                        blinks: blinks
                    )
                )
            }
        )
    }

    /// 字体族绑定：`FontManager` 是 `private(set)`，改写走它的方法（也顺手落盘）。
    /// 读的是**生效偏好**（宿主语境优先）—— 造态只覆盖这一段渲染，不碰用户的选择。
    private var familyBinding: Binding<String?> {
        Binding(
            get: { fonts.effectivePreference.family },
            set: { fonts.select(family: $0) }
        )
    }

    private var sizeBinding: Binding<Int> {
        Binding(
            get: { fonts.effectivePreference.size },
            set: { fonts.setSize($0) }
        )
    }

    // MARK: 主题（配色方案三选一 · FR-EDIT-33 扩写 · 队列 L-80 ㈡）

    /// 主题列表（**三选一 + 一键切换**）。
    ///
    /// 与上面那一段「跟随系统外观」不是一回事：那一段管**深浅**，这一段管**整套配色**
    /// （底色基调 + 强调色家族 + 语法着色）。口径见 `Docs/design/外观方案-v1.md` §9。
    ///
    /// 每条都画出**三个真实场景**（选中行 / 主按钮 / 焦点环），而且画在**它自己的表面上**
    /// —— 换主题不是"换一个色块"，用户要看的是"整块界面变过去之后长什么样"。
    private var designThemeSection: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(L(.appearanceDesignThemeSection))
                .font(Theme.font(.caption))
                .foregroundStyle(Theme.text(.secondary))

            ForEach(DesignTheme.all) { candidate in
                DesignThemeOptionRow(
                    theme: candidate,
                    isSelected: candidate == designTheme.theme
                ) {
                    designTheme.select(candidate)
                }
            }

            // 推导主题**必须如实标出来**（不许把推导值当实际值卖）：
            // 值表旁标着、发布计划的待输入表登记着、这里也要让用户看见 —— 三处缺一即红。
            if DesignTheme.all.contains(where: \.isDerivedDraft) {
                Text(L(.appearanceDesignThemeDerivedNote))
                    .font(Theme.font(.caption))
                    .foregroundStyle(Theme.status(.warning))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(L(.appearanceDesignThemeHint))
                .font(Theme.font(.caption))
                .foregroundStyle(Theme.text(.tertiary))
                .fixedSize(horizontal: false, vertical: true)

            // **星云皮肤开关**：只在「声明要星云」的主题下出现（星空紫 / 深空苍穹）——
            // 别的主题没有"星云"语义，摆一个永远无效的开关只会让人困惑。
            // 「哪些主题有星云」**由主题自己声明**（2026-10-16 泛化：从写死的 `.stardust`
            // 改成问 `paintsNebula`）—— 新主题要说「我也有云气」，改的是它的值表，不是这里。
            if designTheme.theme.paintsNebula {
                Divider().padding(.vertical, Spacing.xs)
                Toggle(isOn: nebulaSkinBinding) {
                    Label(L(.appearanceNebulaSkin), systemImage: "sparkles")
                }
                .help(L(.appearanceNebulaSkin))
                .accessibilityLabel(Text(L(.appearanceNebulaSkin)))
                Text(L(.appearanceNebulaSkinHint))
                    .font(Theme.font(.caption))
                    .foregroundStyle(Theme.text(.tertiary))
                    .fixedSize(horizontal: false, vertical: true)
            }

            // 壁纸皮肤：同样**由主题声明**（`DesignTheme.wallpaper != nil`）——
            // 没声明壁纸的主题不摆这个开关（摆一个永远无效的开关只会让人困惑）。
            if designTheme.theme.wallpaper != nil {
                Divider().padding(.vertical, Spacing.xs)
                Toggle(isOn: wallpaperSkinBinding) {
                    Label(L(.appearanceWallpaperSkin), systemImage: "photo.on.rectangle.angled")
                }
                .help(L(.appearanceWallpaperSkin))
                .accessibilityLabel(Text(L(.appearanceWallpaperSkin)))
                Text("\(L(designTheme.theme.wallpaper?.nameKey ?? .appearanceWallpaperSkin)) · \(L(.appearanceWallpaperSkinHint))")
                    .font(Theme.font(.caption))
                    .foregroundStyle(Theme.text(.tertiary))
                    .fixedSize(horizontal: false, vertical: true)
                // 三档（稳 / 中 / 震撼）：档越大 = 面板越透 = 照片越明显。
                // 三档的**每一档**都过同一套下限（判据逐档管），所以"可调"不等于"能调到字看不清"。
                if let spec = designTheme.theme.wallpaper {
                    Picker("", selection: wallpaperStrengthBinding) {
                        ForEach(1...max(spec.levelCount, 1), id: \.self) { strength in
                            Text(L(spec.level(strength).nameKey)).tag(strength)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .help(L(.appearanceWallpaperSkin))
                    .accessibilityLabel(Text(L(.appearanceWallpaperSkin)))
                }
            }
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.m)
    }

    // MARK: 强调色

    private var accentSection: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(L(.appearanceAccentSection))
                .font(Theme.font(.caption))
                .foregroundStyle(Theme.text(.secondary))

            Text(L(.appearanceAccentThemeNote))
                .font(Theme.font(.caption))
                .foregroundStyle(Theme.text(.tertiary))
                .fixedSize(horizontal: false, vertical: true)

            ForEach(AccentTheme.all) { theme in
                AccentOptionRow(theme: theme, isSelected: theme == accent.theme) {
                    accent.select(theme)
                }
            }

            Text(L(.appearanceAccentHint))
                .font(Theme.font(.caption))
                .foregroundStyle(Theme.text(.tertiary))
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.m)
    }

    // MARK: 终端（FR-EDIT-29）

    /// 终端的**配色与字号**：终端可以独立于界面外观 —— 浅色界面里配深色终端是很多人的偏好
    /// （长时间看 shell 输出，浅底更刺眼）。两套色板各有对比度门槛，所以这里只是"选哪一套"。
    private var terminalSection: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(L(.appearanceTerminalSection))
                .font(Theme.font(.caption))
                .foregroundStyle(Theme.text(.secondary))

            Picker("", selection: $appState.terminalAppearance) {
                ForEach(TerminalAppearance.allCases, id: \.self) { value in
                    Text(L(Self.label(for: value))).tag(value)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Stepper(
                L(.terminalFontSizeLabel, appState.terminalFontSize),
                value: $appState.terminalFontSize,
                in: TerminalFontSize.minimum...TerminalFontSize.maximum
            )

            Text(L(.terminalFontSizeHint))
                .font(Theme.font(.caption))
                .foregroundStyle(Theme.text(.tertiary))
                .fixedSize(horizontal: false, vertical: true)

            // 光标形状（FR-EDIT-29）：前台程序用 DECSCUSR 要求过时以它为准，这里设的是默认。
            HStack(spacing: Spacing.m) {
                Text(L(.terminalCursorStyle))
                    .font(Theme.font(.body))
                Picker("", selection: cursorStyleBinding) {
                    ForEach(TerminalCursorStyle.allCases, id: \.self) { style in
                        Text(style.label(language: LocalizationManager.shared.effectiveLanguage)).tag(style)
                    }
                }
                .labelsHidden()
                .frame(width: 140)
                Toggle(isOn: cursorBlinkBinding) {
                    Label(L(.terminalCursorBlink), systemImage: "cursorarrow")
                }
                .help(L(.terminalCursorBlink))
                .accessibilityLabel(Text(L(.terminalCursorBlink)))
                .font(Theme.font(.caption))
                Spacer()
            }
            Text(L(.terminalCursorHint))
                .font(Theme.font(.caption))
                .foregroundStyle(Theme.text(.tertiary))
                .fixedSize(horizontal: false, vertical: true)

            terminalPreview

            Text(L(.terminalAppearanceHint))
                .font(Theme.font(.caption))
                .foregroundStyle(Theme.text(.tertiary))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.m)
    }

    private static func label(for appearance: TerminalAppearance) -> LKey {
        switch appearance {
        case .followSystem: return .terminalAppearanceFollowSystem
        case .alwaysDark: return .terminalAppearanceAlwaysDark
        case .alwaysLight: return .terminalAppearanceAlwaysLight
        }
    }

    /// 配色预览：**用真实色板画**，选完立刻变 —— 不让用户凭想象选配色。
    private var terminalPreview: some View {
        let palette = appState.terminalAppearance.palette(systemIsDark: AppState.systemIsDarkAppearance)
        return VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(L(.terminalPreviewHint))
                .font(Theme.font(.caption))
                .foregroundStyle(Theme.text(.secondary))

            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text("doyah@studio ~ % ls --color")
                    .font(Theme.font(.mono))
                    .foregroundStyle(Theme.terminalColor(palette.foreground))

                swatches(palette, indices: Array(0..<8), tone: .terminalPreviewNormal)
                swatches(palette, indices: Array(8..<16), tone: .terminalPreviewBright)

                HStack(spacing: Spacing.s) {
                    Text(L(.terminalPreviewDim))
                        .font(Theme.font(.mono))
                        .foregroundStyle(Theme.terminalColor(palette.dimmed(palette.foreground)))
                    Text(L(.terminalPreviewSelection))
                        .font(Theme.font(.mono))
                        .foregroundStyle(Theme.terminalColor(palette.foreground))
                        .padding(.horizontal, Spacing.xs)
                        .background(Theme.terminalColor(palette.selectionBackground))
                    Text("▌")
                        .font(Theme.font(.mono))
                        .foregroundStyle(Theme.terminalColor(palette.cursor))
                    Spacer(minLength: 0)
                }
            }
            .padding(Spacing.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.terminalColor(palette.background))
            .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .strokeBorder(Theme.hairline(scheme), lineWidth: Metrics.hairline)
            )
        }
    }

    private func swatches(
        _ palette: TerminalPalette,
        indices: [Int],
        tone: LKey
    ) -> some View {
        HStack(spacing: Spacing.s) {
            Text(L(tone))
                .font(Theme.font(.caption))
                .foregroundStyle(Theme.text(.tertiary))
                .frame(width: 52, alignment: .leading)
            ForEach(indices, id: \.self) { index in
                Text("●")
                    .font(Theme.font(.mono))
                    .foregroundStyle(Theme.terminalColor(palette.ansi[index]))
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: 底部

    private var footer: some View {
        HStack {
            Spacer()
            DialogActionButton(systemName: "xmark", title: L(.commonClose), role: .cancel) { dismiss() }
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.m)
    }
}

/// 一个强调色候选：左边是名字与选中标记，右边是三个真实使用场景的预览。
private struct AccentOptionRow: View {

    let theme: AccentTheme
    let isSelected: Bool
    let onSelect: () -> Void

    @Environment(\.colorScheme) private var scheme

    private var accentColor: Color { Color(nsColor: AccentManager.dynamic(theme.accentHex)) }
    private var fillColor: Color { Color(nsColor: AccentManager.dynamic(theme.fillHex)) }
    private var tintColor: Color { accentColor.opacity(scheme == .dark ? 0.16 : 0.11) }

    var body: some View {
        Button(action: onSelect) {
            HStack(alignment: .center, spacing: Spacing.m) {
                // 选中标记 + 色点 + 名称
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(Theme.font(.body))
                    .foregroundStyle(isSelected ? accentColor : Theme.text(.tertiary))

                Circle()
                    .fill(accentColor)
                    .frame(width: 14, height: 14)

                Text(L(theme.nameKey))
                    .font(isSelected ? Theme.font(.bodyStrong) : Theme.font(.body))
                    .frame(width: 78, alignment: .leading)

                preview
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Spacing.m)
            .padding(.vertical, Spacing.s)
            .background(
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .fill(isSelected ? tintColor : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .strokeBorder(
                        isSelected ? accentColor.opacity(0.55) : Theme.hairline(scheme),
                        lineWidth: Metrics.hairline
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    /// 三个真实场景：选中行 / 主按钮 / 焦点环。
    private var preview: some View {
        HStack(spacing: Spacing.s) {
            // 选中行：淡填充 + 左侧强调条
            HStack(spacing: Spacing.hair) {
                Rectangle()
                    .fill(accentColor)
                    .frame(width: Spacing.hair, height: 14)
                RoundedRectangle(cornerRadius: Radius.badge, style: .continuous)
                    .fill(tintColor)
                    .frame(width: 46, height: 14)
            }

            // 主按钮：实心填充 + 白字
            Text(L(theme.nameKey).prefix(2))
                .font(Theme.font(.caption))
                .foregroundStyle(.white)
                .padding(.horizontal, Spacing.s)
                .padding(.vertical, Spacing.hair)
                .background(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).fill(fillColor))

            // 焦点环
            RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                .strokeBorder(accentColor, lineWidth: 1.5)
                .frame(width: 34, height: 18)
        }
        .opacity(0.95)
    }
}

/// 一个**主题**候选（FR-EDIT-33 扩写 · 队列 L-80 ㈡）：名字 + 选中标记 + 该主题的**三个真实场景**。
///
/// 与 `AccentOptionRow` 的关键区别在"画在什么底上"：
/// 强调色预览画在**当前界面**的表面上（因为强调色只管那几个点），
/// 而主题预览必须画在**它自己的**表面上（`theme.palette.content` / `textPrimary`）——
/// 否则"豆芽绿的底"完全看不到，用户只能凭想象。这也是"一个主题 = 一组令牌值"在界面上的证据。
private struct DesignThemeOptionRow: View {

    let theme: DesignTheme
    let isSelected: Bool
    let onSelect: () -> Void

    @Environment(\.colorScheme) private var scheme

    /// 该主题**配套**的交互强调色（选中行 / 主按钮 / 焦点环的色）。
    private var accentColor: Color { Color(nsColor: AccentManager.dynamic(theme.accent.accentHex)) }
    private var fillColor: Color { Color(nsColor: AccentManager.dynamic(theme.accent.fillHex)) }
    private var tintColor: Color { accentColor.opacity(scheme == .dark ? 0.16 : 0.11) }

    /// 预览用**该主题自己**的底与字（深浅按当前外观取该主题的那一档）。
    private var contentColor: Color { hexColor(scheme == .dark ? theme.palette.content.dark : theme.palette.content.light) }
    private var textColor: Color { hexColor(scheme == .dark ? theme.palette.textPrimary.dark : theme.palette.textPrimary.light) }

    /// 表面五档的小色阶：一眼看出"主题换的是一组值"，不是一块色卡。
    private var surfaceRampColors: [UInt32] {
        let palette = theme.palette
        let ramp = [palette.window, palette.sidebar, palette.content, palette.panel, palette.raised]
        return ramp.map { scheme == .dark ? $0.dark : $0.light }
    }

    private func hexColor(_ hex: UInt32) -> Color { Color(nsColor: Theme.nsColor(hex: hex)) }

    var body: some View {
        Button(action: onSelect) {
            HStack(alignment: .center, spacing: Spacing.m) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(Theme.font(.body))
                    .foregroundStyle(isSelected ? accentColor : Theme.text(.tertiary))

                VStack(alignment: .leading, spacing: Spacing.hair) {
                    HStack(spacing: Spacing.s) {
                        Text(L(theme.nameKey))
                            .font(isSelected ? Theme.font(.bodyStrong) : Theme.font(.body))
                        // 推导主题**逐条**标出来：整段给一句提示还不够 —— 用户看到的是**哪一条**在待值。
                        if theme.isDerivedDraft {
                            Text(L(.appearanceDesignThemeDerived))
                                .font(Theme.font(.caption))
                                .foregroundStyle(Theme.status(.warning))
                        }
                    }
                    surfaceRamp
                }
                .frame(width: 168, alignment: .leading)

                preview
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Spacing.m)
            .padding(.vertical, Spacing.s)
            .background(
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .fill(isSelected ? tintColor : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .strokeBorder(
                        isSelected ? accentColor.opacity(0.55) : Theme.hairline(scheme),
                        lineWidth: Metrics.hairline
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    /// 表面五档（window → raised）：深色下是由暗到亮，浅色下是由灰白到纯白。
    private var surfaceRamp: some View {
        HStack(spacing: Spacing.hair) {
            ForEach(Array(surfaceRampColors.enumerated()), id: \.offset) { _, hex in
                RoundedRectangle(cornerRadius: Radius.badge, style: .continuous)
                    .fill(hexColor(hex))
                    .frame(width: 16, height: 10)
                    .overlay(
                        RoundedRectangle(cornerRadius: Radius.badge, style: .continuous)
                            .strokeBorder(Theme.hairline(scheme), lineWidth: Metrics.hairline)
                    )
            }
            Spacer(minLength: 0)
        }
    }

    /// 三个真实场景 —— 画在**该主题自己的内容底**上：选中行 / 主按钮 / 焦点环。
    private var preview: some View {
        HStack(spacing: Spacing.s) {
            // 选中行：淡填充 + 左侧强调条
            HStack(spacing: Spacing.hair) {
                Rectangle()
                    .fill(accentColor)
                    .frame(width: Spacing.hair, height: 14)
                RoundedRectangle(cornerRadius: Radius.badge, style: .continuous)
                    .fill(tintColor)
                    .frame(width: 46, height: 14)
            }

            // 主按钮：实心填充 + 白字（该主题配套的压暗档）
            Text(L(theme.nameKey).prefix(2))
                .font(Theme.font(.caption))
                .foregroundStyle(.white)
                .padding(.horizontal, Spacing.s)
                .padding(.vertical, Spacing.hair)
                .background(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).fill(fillColor))

            // 焦点环
            RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                .strokeBorder(accentColor, lineWidth: 1.5)
                .frame(width: 34, height: 18)

            // 一行正文：证明这个主题的字色与底色的关系（不是只有装饰）
            Text(L(.appearanceDesignThemeSampleText))
                .font(Theme.font(.caption))
                .foregroundStyle(textColor)
                .lineLimit(1)
        }
        .padding(.horizontal, Spacing.s)
        .padding(.vertical, Spacing.xs)
        .background(contentColor)
        .clipShape(RoundedRectangle(cornerRadius: Radius.badge, style: .continuous))
        .opacity(0.95)
    }
}

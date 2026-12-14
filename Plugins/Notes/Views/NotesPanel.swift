import AppKit
import DoyahCore
import SwiftUI

/// 笔记区的两块（DOYAH-01 / 03）：**列表**进中栏、**编辑器**进右栏（队列 `L-184` 三栏重排）。
///
/// 三栏的分工（需求提出者 2026-10-04 原话「macOS版界面布局可以借鉴印象笔记PC端布局」）：
///   · **左栏** = 导航（笔记本架 → 笔记本 两级树）—— 由 `MainWindow` 的侧栏承载，可折叠；
///   · **中栏** = 这一条列表（本文件 `NotesListView`：标题 + 摘要 + 相对时间）；
///   · **右栏** = 正文 / 编辑器（`NotesEditorView`，读写同屏）；
///   · **顶栏** = 搜索（收起态一枚放大镜图标 · 点它浮出搜索框；作用域 = 当前范围 / 全部笔记本）+ 新建（`NotesAreaView`）。
///
/// 为什么把搜索框从侧栏搬到顶栏：三栏之后侧栏只剩「导航」这一件事（与印象笔记的分工同形），
/// 而搜索在侧栏里只能搜「当前这一栏」，搬上去之后它管的是**整个笔记模块** —— 这也是
/// `L-97` ⑤「搜索范围」那枚开关原先语义最容易被读错的地方（它现在就挂在搜索框旁边。
///
/// 两条刻意的口径（与拆分前一致）：
/// ① **来源与「含数据」必须一眼可见** —— 笔记将来会同步到云端，"这条是哪来的、含不含数据"
///    是用户必须能直接看出来的事实，不能藏在详情里；
/// ② 编辑已有笔记时**保留原来源**（来源是事实，不该因为改了几个字就丢掉）。
struct NotesListView: View {

    @EnvironmentObject private var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            // **中栏的栏头**（队列 `L-184`）：两级导航（架 → 笔记本）搬回左栏、搜索框搬去顶栏，
            // 这一栏只剩「看哪一条」—— 栏头写这一屏有多少条 + **排序条**（第二片新加）。
            //
            // **头部固定两行**（片 `N2-LW-238` · 派单 `T-20261009-001` · 前门裁决 `T-20261009-001`）：
            // 这一栏的整列上限收到 **238pt** 之后，原来那一行**放不下** —— 实测（238 档旧图
            // `.build/n2lw-shots/after-1352.png`）「`Notes 4`」被挤断成「`Not`」/「`es`」两行、
            // 排序条被裁到栏外。⇒ 头部改成**两行**（工具条允许分两行）：
            //   · 第一行 = 标题 + 条数 + 行末那枚「只看收藏」开关；
            //   · 第二行 = 排序条（`notes-sort`）。
            // 两行的内容各自都短到 238pt 里放得下（实测：排序条 154pt / 开关 36.5pt），
            // 且标题与条数**不许断词、不许截断**。见 `listHeader`。
            listHeader
            // **冲突留两版的门牌**（`FR-NTS-NOTE-SYNC-002`）：两边同时改了同一条时，
            // 落败的那一版留在本机状态文件里 —— 这里如实说「有几条」，点进去看两版、按人裁决。
            // 只在真有冲突时出现（没有冲突时这一行是噪音，与「多选实况」同一条口径）。
            if !appState.syncConflicts.isEmpty {
                // 一**行**「说事」+ 一枚**图标**入口（`N2-2` 口径：入口是纯图标 + 悬停名字，
                // 这一行本身是状态说明、不是一枚带字的按钮 —— 判据 `check-button-icon-only` 判据 C）。
                HStack(spacing: Spacing.xs) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(Theme.font(.caption))
                        .foregroundStyle(Theme.status(.warning))
                    Text(L(.notesSyncConflictsStripTitle, appState.syncConflicts.count))
                        .font(Theme.font(.caption))
                        .foregroundStyle(Theme.status(.warning))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: Spacing.xs)
                    ToolbarIconButton(systemName: "chevron.right", help: L(.notesSyncConflictSheetTitle)) {
                        appState.isSyncConflictsPresented = true
                    }
                    .accessibilityIdentifier("notes-sync-conflicts-strip")
                }
                .padding(.horizontal, Spacing.s)
            }
            if let hint = appState.noteSearchHint {
                // 这一行是**如实交代**：走的是子串兜底，还是检索压根没跑成 —— 两种都不是
                // 「没找到」，所以不能只给一个空列表了事。
                Text(hint)
                    .font(Theme.font(.caption))
                    .foregroundStyle(Theme.text(.secondary))
                    .padding(.horizontal, Spacing.s)
            }
            // **多选时的实况**（队列 `L-97` 界面半第五片）：右键「移动选中的 N 条」会带走的就是这些。
            // 只在真的多选（>1）时出现 —— 选一条时这一行是噪音。
            if appState.noteSelectionCount > 1 {
                Text(L(NoteSelectionPrompt.countKey, appState.noteSelectionCount))
                    .font(Theme.font(.caption))
                    .foregroundStyle(Theme.text(.secondary))
                    .padding(.horizontal, Spacing.s)
            }
            // **一步可撤销**（契约 §15.5「整理类操作可整体撤销」· `FR-NTS-NOTE-ORG-001` ②）：
            // 批量删除 / 删笔记本之后这一条才出现；**默认不占位**（没有可撤销的 ⇒ 这一块不存在，
            // 栏头几何与改前逐点相同）。撤销本体在 `AppState.undoLastNoteOrganize`（一处），
            // 视图只画两个东西：条文与那一枚按钮。
            if let undo = appState.lastNoteOrganizeUndo, !undo.isEmpty {
                HStack(spacing: Spacing.xs) {
                    Text("\(L(.notesUndo)) · \(undo.noteIDs.count)")
                        .font(Theme.font(.caption))
                        .foregroundStyle(Theme.text(.secondary))
                        .lineLimit(1)
                    // 图标化（图标令 `T-20261013-042` 第 31 号站点）：左边那句
                    // 「撤销 · N」已经把动作名说出来了，按钮再写一遍字是重复 ⇒
                    // 纯图标 + 悬停提示 + 无障碍标签（同一动作同一图标 = 回转箭头）。
                    Button {
                        Task { await appState.undoLastNoteOrganize() }
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    .buttonStyle(.link)
                    .help(L(.notesUndo))
                    .accessibilityLabel(L(.notesUndo))
                    .accessibilityIdentifier("notes-undo-organize")
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Spacing.s)
            }
            if appState.visibleNotes.isEmpty {
                // 分两种"空"：一条笔记都没有，和"搜不到"—— 后者要提示改搜索词，
                // 否则用户会以为笔记丢了。
                Text(appState.notesQuery.isEmpty ? L(.notesEmpty) : L(.noteSearchNoMatch))
                    .font(Theme.font(.caption))
                    .foregroundStyle(Theme.text(.secondary))
                    .padding(Spacing.s)
                Spacer()
            } else {
                List(appState.visibleNotes) { note in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: Spacing.xs) {
                            Text(note.title)
                                .font(Theme.font(.body))
                                .lineLimit(1)
                            // **置顶的标记**（队列 `L-184` 第四片）：置顶过的行上看得见图钉 ——
                            // 与收藏的星是**两件事**（契约 §2.1：置顶是第一关键字、收藏是第二），
                            // 两个标记各画各的，不合并成一个「标记过」。
                            if note.isPinned {
                                Image(systemName: "pin.fill")
                                    .font(Theme.font(.caption))
                                    .foregroundStyle(Theme.text(.secondary))
                                    .help(L(.notesPinned))
                                    .accessibilityLabel(L(.notesPinned))
                            }
                            // **收藏的标记**（队列 `L-184` 第三片）：收藏过的行上看得见星 ——
                            // 否则「收藏了没有」只能靠右键菜单里的措辞反推。
                            if note.isFavorite {
                                Image(systemName: "star.fill")
                                    .font(Theme.font(.caption))
                                    .foregroundStyle(Theme.status(.warning))
                                    .help(L(.notesFavorites))
                                    .accessibilityLabel(L(.notesFavorites))
                            }
                            if note.containsRowData {
                                Text(L(.notesContainsRowData))
                                    .font(Theme.font(.caption))
                                    .foregroundStyle(Theme.status(.warning))
                            }
                        }
                        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                            Text(note.source.kind.displayName + " · " + (note.source.connectionName ?? "—"))
                                .font(Theme.font(.caption))
                                .foregroundStyle(Theme.text(.secondary))
                                // **默认紧凑**（片 `D166⑤` · `FR-NOTEUI-15`/`-19` 那一条「空白不占宽、
                                // 新控件不得把面板撑宽」的**行内**那一半）：这一格里放的是**来源名**
                                // （用户可任意长的连接名）——不给上限时它会在这条 238pt 的窄栏里
                                // **折成七八行**把行高撑开（本片实测：长连接名那一行折了 8 行）。
                                // 本行的标题（`.lineLimit(1)`）与摘要（`.lineLimit(2)`）本来就有上限，
                                // 只有这一格漏了 ⇒ 这里按**同一条设计语言**补上：一行，超出按尾截断
                                // （`…`），与排序条 / 头部「不许断词、不许截断」那一条不冲突 ——
                                // 那是**栏头**的口径，这一格是**列表行的元信息**，本来就是截断呈现。
                                .lineLimit(1)
                            Spacer(minLength: Spacing.xs)
                            // **相对时间**（队列 `L-184` 中栏卡片）：档位由 Core 的
                            // `NotePresentation.relative` 给、句子由语言表给 —— 视图这一层只把
                            // 「哪一档 + 数字」搬成一句话，不自己算 60 / 3600 这类边界。
                            Text(timeText(note.updatedAt))
                                .font(Theme.font(.caption))
                                .foregroundStyle(Theme.text(.secondary))
                        }
                        // **摘要两行**（队列 `L-184`）：折行与截断都在 Core 一处
                        // （`NotePresentation.excerpt`）—— 视图不自己 `prefix`，否则两处各截一半。
                        if !note.body.isEmpty {
                            Text(NotePresentation.excerpt(note.body))
                                .font(Theme.font(.caption))
                                .foregroundStyle(Theme.text(.secondary))
                                .lineLimit(2)
                        }
                        // 跨笔记本搜（搜索范围 = 全部笔记本）时如实标出这条属于哪个笔记本 ——
                        // 否则结果里一堆同名笔记，看不出它们不是一回事（队列 `L-97` ⑤）。
                        if appState.showsNotebookInNoteRow, let notebook = appState.notebookName(for: note) {
                            Text(L(.notesRowNotebook, notebook))
                                .font(Theme.font(.caption))
                                .foregroundStyle(Theme.text(.secondary))
                        }
                    }
                    .contentShape(Rectangle())
                    // **双击在前、单击在后**（片 `N2-3b`）：顺序反了的话第一次点击就被单击手势吃掉，
                    // 双击永远不会到达 —— 这一条在本仓有两处实测（`App/Views/TerminalTabsBar.swift:77`、
                    // `App/Views/ObjectTreeView.swift:222`），所以两个手势的顺序是**口径**，不是偏好。
                    //   双击 ⇒ 进编辑（`edit(_:)`：内容 + 模式一起）；
                    //   单击 ⇒ 进预览（片 `N2-3a`：正文字只读，见 `handleNoteRowClick`）。
                    .onTapGesture(count: 2) { appState.edit(note) }
                    .onTapGesture { appState.handleNoteRowClick(note, modifiers: .currentEvent) }
                    .draggable(appState.noteDragPayload(for: note))
                    .help(L(NoteSelectionPrompt.dragHintKey))
                    .contextMenu {
                        pinnedToggle(for: note)
                        favoriteToggle(for: note)
                        archiveToggle(for: note)
                        Divider()
                        moveMenu(for: note)
                    }
                    .listRowBackground(
                        appState.selectedNoteIDs.contains(note.id) ? Theme.surface(.panel) : Color.clear
                    )
                    .accessibilityIdentifier("note-row-\(note.id.uuidString)")
                }
            }
            // **私密那一栏**（`FR-NTS-NOTE-PRIVACY-001`）：只露门牌（标题），点一下先验证再看。
            // 不把它混进上面那张列表里：私密条目**没进 `visibleNotes`**（库就不给），
            // 混进来就得在这里复制一份「哪些是私密」的判断 —— 两处判断必分家。
            if !appState.notePrivateSummaries.isEmpty {
                Divider()
                Text(L(.notesPrivateSection))
                    .font(Theme.font(.caption))
                    .foregroundStyle(Theme.text(.secondary))
                    .padding(.horizontal, Spacing.s)
                    .accessibilityIdentifier("notes-private-header")
                ForEach(appState.notePrivateSummaries) { summary in
                    Button {
                        Task { await appState.openPrivateNote(summary) }
                    } label: {
                        HStack(spacing: Spacing.xs) {
                            Image(systemName: "lock.fill")
                                .font(Theme.font(.caption))
                                .foregroundStyle(Theme.status(.warning))
                            Text(summary.title)
                                .font(Theme.font(.body))
                                .lineLimit(1)
                            Spacer(minLength: Spacing.xs)
                            Text("\(summary.versionCount)")
                                .font(Theme.font(.caption))
                                .foregroundStyle(Theme.text(.secondary))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L(.notesPrivateLocked))
                    .padding(.horizontal, Spacing.s)
                    .accessibilityIdentifier("note-private-row-\(summary.id.uuidString)")
                }
            }
        }
        .padding(.vertical, Spacing.s)
        .accessibilityIdentifier("notes-list")
        // 侧栏底色与工作区侧栏同一令牌（2026-09-30 实测反馈：笔记界面与工作区配色差很大）。
        .scrollContentBackground(.hidden)
        .background(Theme.surface(.sidebar))
        // **浮动覆盖式书架**（`FR-NOTEUI-02`）：覆盖层挂在**这一栏自己**身上 ——
        // 它盖的就是「存放笔记列表的那一列」。用 `overlay` 而不是 `HStack` 里加一栏，是因为
        // 判据① 量的正是「**无悬停时列表宽度不变**」（覆盖**非挤压**）：`overlay` 只叠画、
        // 不参与尺寸协商，这一栏的宽度在这一层上下两态里逐点相同。
        .overlay(alignment: .topLeading) { shelfLayer }
    }

    /// **浮动书架那一层的两态**（`FR-NOTEUI-02` · 派单 `T-20261010-166` §三.2）。
    ///
    ///   ① **收起态** = 这一层**不存在**（`if` 为假，`EmptyView`）—— 判据① 的对照件：
    ///      此时列表那一栏的宽度、行数、行矩形与「从来没有过这一层」逐点相同；
    ///   ② **浮出态** = `NotesShelfPanel` 盖在**同一栏的左上角**（`overlay(alignment: .topLeading)`
    ///      的锚点 = 这一栏的左上角，面板自己 `maxHeight: .infinity` 吃满高度）⇒
    ///      判据② 的「frame 重叠且 z 序在上」：两者矩形相交，而面板在 `overlay` 里 ⇒ 画在列表之上。
    ///
    /// **「移开 ⇒ 收起」只在这一处写**（判据③）：覆盖层自己的 `.onHover`。为什么入口那一枚不也写
    /// 一份 —— 见 `NotesListView.shelfEntry` 头注释里那条决定（两处都写会自己和自己抖）。
    ///
    /// **只有笔记屏有这一层**：待办屏（`notesModule == .todos`）没有笔记本架这件事
    /// （`FR-NOTE-36`：两屏各自的入口与列表），所以那一档连层都不挂。
    @ViewBuilder
    private var shelfLayer: some View {
        if appState.notesModule == .notes && appState.notesShelfRevealed {
            NotesShelfPanel()
                .onHover { appState.setNotesShelfRevealed($0) }
        }
    }

    /// **中栏栏头 = 固定的两行**（片 `N2-LW-238` · 派单 `T-20261009-001`）。
    ///
    /// 为什么是**固定的两行**、而不是「一行放不下就自动换行」：这一段里所有量得到的几何都在
    /// **离屏宿主**（`TestsUISnapshot/NotesLayoutProbeTests.swift`：SwiftUI 的文本不落地成
    /// `NSView`，只有选择器 / 开关这类 AppKit 承载的控件量得到）—— 自动换行（`ViewThatFits` /
    /// 流式布局）在那里的落地形状随系统版本变，判据钉不住。固定的两行让「头部内容宽度 ≤ 中栏宽度」
    /// 在 **238pt** 档下**恒成立**：两行里最宽的一件是排序条（本机实测 154pt），整列可用宽
    /// 238 − 2×8（`Spacing.s` 左右留白）= 222pt，余量 68pt。
    ///
    /// 两行分工（口径与改前的单行一致，只是拆开）：
    ///   · **第一行** = 标题（`notesTitle`：Notes / 笔记）+ 条数 + 行末那枚**只看收藏**开关；
    ///   · **第二行** = **排序条**（`notes-sort`，队列 `L-184` 第二片那三档）。
    ///
    /// **不许断词、不许截断**：标题与条数各带 `.lineLimit(1)`，标题另加横向 `fixedSize`
    /// —— 宁可整块不收缩，也不把词拆成两行（238 档旧图里断的正是 `Notes` → `Not` / `es`）。
    /// **排序条与开关的判定入口一字未动**：`notes-sort` / `notes-favorite-filter` 两个
    /// `accessibilityIdentifier` 都还在各自那一件上（判据按它挑控件，不靠遍历顺序）。
    private var listHeader: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                // **浮动书架的入口**（`FR-NOTEUI-03`）：这一栏的**最左**那一枚图标 ——
                // 笔记本架从固定一栏改成浮动覆盖层之后（人类主人 2026-10-10 原话②），
                // 「架去哪了」就只由这一枚说得清。见 `shelfEntry` 头注释。
                shelfEntry
                Text(L(.notesTitle))
                    .font(Theme.font(.title))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Text("\(appState.visibleNotes.count)")
                    .font(Theme.font(.caption))
                    .foregroundStyle(Theme.text(.secondary))
                    .lineLimit(1)
                Spacer(minLength: Spacing.xs)
                // **筛选条**（队列 `L-184` 第三片）：中栏栏头这一枚「只看收藏」。
                // 它不是第二个状态 —— 绑的就是左栏那一行（`AppState.notesFavoriteOnly` 一处判，
                // 两个界面面共用一个变量 ⇒ 不可能出现「开关开着、列表在看全部」）。
                // **图标化**（片 `N2-2`「工具条 图标化」）：星号一枚 + 悬停提示 —— 与 SQL 编辑区
                // 工具条那些开关同一个形状（`.button` 档的开关本来就是图标按钮）；
                // 标题 `L(.notesFavoriteOnly)` 保留在 `Label` 里（无障碍／提示仍说得清它是什么）。
                Toggle(isOn: Binding(
                    get: { appState.notesFavoriteOnly },
                    set: { appState.setNotesFavoriteOnly($0) }
                )) {
                    Label(L(.notesFavoriteOnly), systemImage: "star")
                        .labelStyle(.iconOnly)
                        .font(Theme.font(.icon))
                }
                .toggleStyle(.button)
                .controlSize(.small)
                .fixedSize()
                .help(L(.notesFavoriteOnly))
                .accessibilityIdentifier("notes-favorite-filter")
            }
            HStack(spacing: Spacing.xs) {
                // **排序**（队列 `L-184` 第二片）：三档名字与总序都在 Core
                // （`NotesSortOrder`）—— 视图只画选择器，不自己写比较函数。
                Picker(L(.notesSortBy), selection: $appState.notesSortOrder) {
                    ForEach(NotesSortOrder.allCases, id: \.self) { order in
                        Text(L(order.key)).tag(order)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
                .help(L(.notesSortBy))
                .accessibilityIdentifier("notes-sort")
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, Spacing.s)
        .accessibilityIdentifier("notes-list-header")
    }

    /// **浮动式书架那一枚入口图标**（`FR-NOTEUI-03` · 派单 `T-20261010-166` §三.2 · 人类主人
    /// 2026-10-10 原话②：「**笔记本管理栏可以节约空间改成浮动式的，把笔记管理左栏放到目前的
    /// 笔记本管理导航栏去。**」）。
    ///
    /// ## 它是什么
    ///
    /// 笔记本架（架 → 笔记本两级树）原来占着窗口**最左边一整栏**（`MainWindow` 的侧栏）。
    /// 改成「浮动覆盖式」之后那一栏不再固定占位，于是「架」只剩这一个入口：**一枚图标 + 悬停提示**
    /// —— `FR-NOTEUI-03` 的「**禁文字按钮**」正是冲原先那枚「＋ 新建笔记本」文字按钮说的。
    ///
    /// 三件事各自有出处：
    ///
    ///   · **形态** = `ToolbarIconButton`（本工程里「纯图标按钮」的**唯一**出处）。它的 `help`
    ///     是**构造参数**，所以「有图标没提示」在结构上发生不了 —— `FR-NOTEUI-03` 要的 tips
    ///     就是它；`accessibilityLabel` 同一句（图标按钮没有文字，提示与无障碍标签是它唯二的说明）。
    ///   · **图标** = `NotesAreaView.shelfSymbol`，与树里每一行「架」用的是**同一个**符号
    ///     （`books.vertical`）—— 入口与它所开的那一栏长得一样，不必靠猜。
    ///   · **悬停 = 浮出 / 移开 = 收起**（`FR-NOTEUI-02`）：**进入**那一半在这里（`true`），
    ///     **离开**那一半只在覆盖层那一处（`NotesListView.shelfLayer` 的 `.onHover`）。
    ///
    /// ## 为什么「离开」不在这里也写一份（这条是决定，不是省事）
    ///
    /// 覆盖层浮出来之后**正好盖住这一枚图标**（它俩同处左上角）：鼠标这时只是从图标进了层里，
    /// 两层跟踪区会**同时**经历一次交接。若两处都写「离开 ⇒ `false`」，交接顺序一旦是先进入后离开，
    /// 收尾就落在 `false` 上 —— 层收掉、鼠标又还在原来的图标上 ⇒ 再次进入 ⇒ **自己和自己抖**。
    /// 只留覆盖层那一份之后，「离开」只有一个来源：层被移开 ⇒ 收；而**只要图标还悬停着**，
    /// 鼠标一定在层里（层盖着它）⇒ 不会出现「悬停着却收掉」。
    ///
    /// **点一下也浮出**：键盘 / 触控板用户不必悬停；「可点却静默无反应」是 `L-50` 那一族里最坏的一种。
    private var shelfEntry: some View {
        ToolbarIconButton(
            systemName: NotesAreaView.shelfSymbol,
            help: L(.notesShelfEntry),
            isSelected: appState.notesShelfRevealed
        ) {
            appState.setNotesShelfRevealed(true)
        }
        .accessibilityIdentifier("notes-shelf-entry")
        .onHover { hovered in
            // 只认「进入」那一半（见上面那条决定）；`guard` 在 `AppState` 里，重复写同值无副作用。
            if hovered { appState.setNotesShelfRevealed(true) }
        }
    }

    /// 行右键里的**收藏 / 取消收藏**（队列 `L-184` 第三片）：一个动作两种措辞 —— 当前不是收藏
    /// ⇒ 「收藏」、已是收藏 ⇒ 「取消收藏」（同一件事在两处各写一遍，必然出现「两个都写着『收藏』」
    /// 那种菜单）。写库与重读都在 `AppState.toggleNoteFavorite` 一处。
    @ViewBuilder
    private func favoriteToggle(for note: Note) -> some View {
        // **形态统一**（`N-UI-3`）：操作入口一律 **图标 + 悬停提示**，基准 =
        // `App/Views/ObjectTreeToolbar.swift:43-62`。菜单项用 `Label`（标题 + 图标）：
        // 标题一字未动（`macOS` 菜单默认只画标题 ⇒ 菜单长相不变），悬停提示与工具栏同一句。
        Button {
            Task { await appState.toggleNoteFavorite(note) }
        } label: {
            Label {
                Text(L(note.isFavorite ? .notesUnmarkFavorite : .notesMarkFavorite))
            } icon: {
                Image(systemName: note.isFavorite ? "star.slash" : "star")
            }
        }
        .help(L(note.isFavorite ? .notesUnmarkFavorite : .notesMarkFavorite))
        .accessibilityIdentifier("notes-favorite-toggle-\(note.id.uuidString)")
    }

    /// 行右键里的**置顶 / 取消置顶**（队列 `L-184` 第四片）：与上面那条同一条纪律 ——
    /// 一个动作两种措辞（当前没置顶 ⇒「置顶」、已置顶 ⇒「取消置顶」），写库与重读都在
    /// `AppState.toggleNotePinned` 一处。**它与收藏是两条独立的菜单项**（契约 §2.1 的两档排序）。
    @ViewBuilder
    private func pinnedToggle(for note: Note) -> some View {
        // 与 `favoriteToggle` 同一形态（`N-UI-3`）：`Label`（标题 + 图标）+ 悬停提示。
        Button {
            Task { await appState.toggleNotePinned(note) }
        } label: {
            Label {
                Text(L(note.isPinned ? .notesUnmarkPinned : .notesMarkPinned))
            } icon: {
                Image(systemName: note.isPinned ? "pin.slash" : "pin")
            }
        }
        .help(L(note.isPinned ? .notesUnmarkPinned : .notesMarkPinned))
        .accessibilityIdentifier("notes-pinned-toggle-\(note.id.uuidString)")
    }

    /// 行右键里的**归档 / 取消归档**（`FR-NTS-NOTE-ORG-001` ③）。
    ///
    /// 与收藏 / 置顶同一形态（`N-UI-3`：`Label` + 悬停提示）。它**不是删除**：归档只把这条移出
    /// 默认视图，它仍在库、仍可被检索、可从左栏「归档」那一行原样取回（契约 §15.5 第 4 条）。
    /// 写库与重读都在 `AppState.toggleNoteArchive` 一处 —— 视图不自己 set 布尔。
    @ViewBuilder
    private func archiveToggle(for note: Note) -> some View {
        // 图标化（图标令 `T-20261013-042` 第 35 号站点）：与 `favoriteToggle` /
        // `pinnedToggle` 那两条**菜单项**不同，这一枚挂在笔记行的悬停条上（不是菜单），
        // 属 a 类水平按钮 ⇒ 纯图标 + 悬停提示 + 无障碍标签。
        Button {
            Task { await appState.toggleNoteArchive(id: note.id) }
        } label: {
            Image(systemName: note.isArchived ? "archivebox" : "archivebox.fill")
        }
        .help(L(note.isArchived ? .notesUnarchiveAction : .notesArchiveAction))
        .accessibilityLabel(L(note.isArchived ? .notesUnarchiveAction : .notesArchiveAction))
        .accessibilityIdentifier("notes-archive-toggle-\(note.id.uuidString)")
    }

    /// 笔记行右键的「移动到…」（队列 `L-97` ④）：清单 / 顺序 / 当前格都由 Core 给
    /// （`NotebookMovePrompt`），这里只按架分组画出来 —— 分组与左边那棵树的层级一致。
    /// 「一个可去的地方都没有」时那一项**灰着并写明理由**，不是一个空菜单（`L-50` 的口径：
    /// 可点却静默无反应是最坏的一种；空菜单则会被读成「这个功能没做」）。
    @ViewBuilder
    private func moveMenu(for note: Note) -> some View {
        // **批量多选**（队列 `L-97` 界面半第五片）：这一行在选中集合里 ⇒ 整捆一起走
        // （规则在 Core `NoteSelectionRule.draggedNoteIDs`），菜单标题如实写「几条」。
        let noteIDs = appState.noteMoveIDs(for: note)
        let targets = appState.noteMoveTargets(for: noteIDs)
        Menu(noteIDs.count > 1 ? L(NoteSelectionPrompt.moveSelectionKey, noteIDs.count) : L(NotebookMovePrompt.menuTitleKey)) {
            if NotebookMovePrompt.hasDestination(targets) {
                ForEach(appState.notesNavigation.shelves) { shelf in
                    let inShelf = targets.filter { $0.shelfUid == shelf.uid }
                    if !inShelf.isEmpty {
                        Menu(shelf.name) {
                            ForEach(inShelf) { target in
                                Button(moveLabel(for: target)) {
                                    Task { await appState.moveNotes(noteIDs, toNotebook: target.id) }
                                }
                                .disabled(!target.isSelectable)
                                .accessibilityIdentifier("notes-move-to-\(target.id)")
                            }
                        }
                    }
                }
            } else {
                Button {
                } label: {
                    Label {
                        Text(L(NotebookMovePrompt.noTargetKey))
                    } icon: {
                        Image(systemName: "arrow.right")
                    }
                }
                .help(L(NotebookMovePrompt.noTargetKey))
                .disabled(true)
            }
        }
        .accessibilityIdentifier("notes-move-menu")
    }

    /// 目标那一行的文字：当前格带上「你现在在这儿」的后缀（文字在语言表里，这里只拼接）。
    private func moveLabel(for target: NotebookMoveTarget) -> String {
        target.isCurrent ? target.name + L(NotebookMovePrompt.currentMarkKey) : target.name
    }

    /// **相对时间那一句**（队列 `L-184`）：档位是 Core 的纯逻辑，句子只从语言表来。
    /// 「刚刚」「昨天」两档没有数字槽 ⇒ 不传实参（模板里也没有占位符）。
    private func timeText(_ date: Date) -> String {
        let relative = NotePresentation.relative(date)
        guard let argument = relative.argument else { return L(relative.key) }
        return L(relative.key, argument)
    }
}

/// **浮动覆盖式书架**（`FR-NOTEUI-02` · 派单 `T-20261010-166` §三.2 · 人类主人 2026-10-10 原话②：
/// 「**笔记本管理栏可以节约空间改成浮动式的，把笔记管理左栏放到目前的笔记本管理导航栏去。**」）。
///
/// ## 它是什么
///
/// 笔记本架那一棵两级树（架 → 笔记本，`NotesContainerTreeView`）**原样**放进一个**浮层**里：
/// 挂在笔记列表那一栏的左上角、吃满那一栏的高度。它**不参与布局**（那一栏的宽度由
/// `listPane*Width` 三档给，与本层无关）—— 所以「浮出」与「收起」之间，列表的宽度逐点相同，
/// 这正是判据① 说的「**覆盖非挤压**」。
///
/// ## 为什么包一层 `ScrollView`
///
/// 两级树的行数随库长（架 × 笔记本），架多了会把浮层撑出窗口下缘 —— 滚动让「架很多」不变成
/// 「下面的架看不见也够不着」。另有一条工程上的好处：`ScrollView` 在离屏宿主里落地成
/// `NSScrollView`（真 `NSView`），于是这一层的**矩形**是可量的（判据② 要的「frame 重叠」）；
/// 纯 SwiftUI 的 `VStack` 在那套宿主里挑不出矩形来（`NotesLayoutProbeTests` 头注释实测）。
///
/// ## 它自己没有任何写入
///
/// 这一层不持有状态：两态由 `AppState.notesShelfRevealed` 一处给，进入 / 离开由**挂它的那一处**
/// （`NotesListView.shelfLayer`）接线 —— 一个浮层不需要知道自己是不是浮着。
struct NotesShelfPanel: View {

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                NotesContainerTreeView()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, Spacing.s)
            }
            // 浮层右缘那条发丝线：让它与下面的列表**看得出是两层**（否则树行与笔记行连成一片）。
            HairlineView(vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.paper())   // **压住内容的层：主题色但不透**（2026-10-25 实机：半透明糊、系统控件底色死黑、thickMaterial 偏黑 —— 都不对）
        .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .shadow(color: .black.opacity(0.28), radius: 12, y: 2)
        .accessibilityIdentifier("notes-shelf-overlay")
    }
}

/// **两级导航**（队列 `L-97` ②）：笔记本架 → 笔记本，最上面一行「全部」。
///
/// 三条口径写在这儿（都各自有理由）：
///  ① **行上的数字是「这里真正有多少条」**（按归属逐条重算，见 `NotesNavigation.noteCount`）——
///     不是估算、也不是「索引里有多少」；两处不一致时以归属为准（契约 §2.12 第 5 条）。
///  ② **点架 = 看整架**（架里的所有笔记本）—— 架不只是一个「分组标题」，它自己也是一个范围。
///  ③ **默认容器不特殊显示**：用户眼里它就是「笔记本」这个名字（契约只要求它**不可删**，
///     没要求界面上把它标成默认 —— 标出来反而像另一种东西）。
///
/// 未做（如实登记，留给下一片）：**拖拽排序**与**批量多选**（右键菜单那一半已落：新建 / 重命名 /
/// 上移 / 下移 / 删除 / 移动）。
/// **已做**（本片）：右键 → 删除 → 确认框（`ContainerRemovalPrompt` 给动作与顺序，
/// `AppState.pendingContainerRemovalMessage` 给影响面那句）；右键 → 新建 / 重命名 / 上移 / 下移
/// （`NotebookEditPrompt` 给规则，`AppState` 给入口），树顶那个「＋」是新建的第二个入口。
struct NotesContainerTreeView: View {

    @EnvironmentObject private var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // **新建笔记本**（队列 `L-97` 界面半第四片；本片 `N-UI-2` 补**可发现性**）：入口在树顶上
            // （右键某一行的菜单里也有一个，那个会指定「就建在这一行这个架里」）。本片之前这里只有
            // 一个**裸 `＋`** —— 认得出是个按钮，但要说得出它建的是「笔记本」得悬停或翻右键菜单。
            // 现在把**图标 + 文字**并排画出来（文字与右键那一项**同键** `NotebookCreation.menuTitleKey`，
            // 悬停提示仍是同一句）：人一眼就知道哪个按钮能建笔记本，「3 次点击内可建笔记本」的第一步
            // 不再需要猜（悬停提示与 `accessibilityIdentifier` 一字未动）。
            // **入口回左区顶部 · 贴左**（`T-20261007-004` §二.1 + §12 `N2-1`：人类主人原话
            // 「**位置居中，而不是在顶部**」）。本片之前这一行是 `HStack { Spacer(); Button }`
            // —— 前缀那个 `Spacer()` 把入口**推到最右**（人看着就是「不在顶部、也不在开头」）。
            // 去掉它之后入口贴左，与上面那一条 CRUD 行**同一条左基线**，整棵树也回到从顶部往下排。
            // 悬停提示 / `accessibilityIdentifier` / 文案键一字未动（`N-UI-2` 的可发现性不回退）。
            HStack(spacing: Spacing.xs) {
                Button {
                    appState.beginNewNotebook()
                } label: {
                    Image(systemName: "plus")
                        .font(Theme.font(.caption))
                }
                .buttonStyle(.plain)
                .help(L(NotebookCreation.menuTitleKey))
                .accessibilityIdentifier("notes-new-notebook")
            }
            .padding(.horizontal, Spacing.s)
            row(
                scope: .all,
                systemImage: "tray.full",
                title: L(.notesAllNotes),
                count: appState.notes.count,
                indent: 0,
                identifier: "notes-scope-all"
            )
            // **已收藏**（队列 `L-184` 第三片）：跨全部笔记本的**常驻**入口 —— 与中栏栏头那枚
            // 「只看收藏」开关说的是同一件事（两边绑同一个状态，不是两套判断）。
            // 数字与点进去的行数走同一条判断（`favoriteCount` → `contains(.favorites, ...)`）。
            row(
                scope: .favorites,
                systemImage: "star",
                title: L(.notesFavorites),
                count: appState.notesNavigation.favoriteCount(in: appState.notes),
                indent: 0,
                identifier: "notes-scope-favorites"
            )
            // **归档**（`FR-NTS-NOTE-ORG-001` ③ · 契约 §15.5 第 4 条）：常驻一行，与「已收藏」同形。
            // 归档条目不占回收站、不受到期清除影响 —— 所以它是左栏这一行，不是回收站里的一个分区。
            row(
                scope: .archived,
                systemImage: "archivebox",
                title: L(.notesArchived),
                count: appState.archivedNoteCount,
                indent: 0,
                identifier: "notes-scope-archived"
            )
            // **回收站**（`FR-NTS-NOTE-TRASH-001`）：它不是「看哪一屏笔记」而是一条**独立入口**
            // （那一屏列的是已删条目的快照，不是活笔记）⇒ 打开一张面板，与左栏别的行不共用 `notesScope`。
            Button {
                Task { await appState.noteTrash.open() }
            } label: {
                HStack(spacing: Spacing.xs) {
                    Image(systemName: "trash")
                        .font(Theme.font(.caption))
                        .frame(width: 14)
                        .help(L(.notesTrash))
                    Text(L(.notesTrash))
                        .font(Theme.font(.body))
                        .lineLimit(1)
                    Spacer(minLength: Spacing.xs)
                    Text("\(appState.noteTrash.summary.count)")
                        .font(Theme.font(.caption))
                        .foregroundStyle(Theme.text(.secondary))
                }
                .padding(.vertical, Spacing.hair)
                .padding(.horizontal, Spacing.s)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L(.notesTrash))
            .accessibilityIdentifier("notes-open-trash")
            // **最近**（队列 `L-184` 第二片）：跨全部笔记本、**有界**的一屏（条数在 Core 定死 ——
            // 无界的「最近」就等于「全部笔记」，那是一个点了像没点的入口，`L-50` 同族）。
            row(
                scope: .recent,
                systemImage: "clock",
                title: L(.notesRecent),
                count: appState.notesNavigation.filter(appState.notes, scope: .recent).count,
                indent: 0,
                identifier: "notes-scope-recent"
            )
            // **零架空态引导行**（本片 `N-UI-2` 补**可发现性** · `L-50` 同族）：库里连一个架都没有时
            // （还没走过一次性迁移 —— `NotebookCreation.destinationShelfUid` 在这一档给 `nil`），
            // 上面那个「新建笔记本」点下去只会给一句「建不了」。与其让人对着一个按不动的入口猜
            // 「是不是坏了」，不如在树上**把事实与原因直接写出来**（架由首次运行随默认容器建出，
            // 界面上没有「新建架」这个动作 —— 如实说，不编一个做不到的指引）。
            //
            // 文案键**复用** `NotebookCreation.noShelfKey`（`AppState.beginNewNotebook` 的兜底
            // 说 的就是它）—— 同一件事**只有一个出处**：这里另起一句就会有两个版本，改一处漏一处。
            // 这一档是**界面空态**（架数为零），不是写库守卫 ⇒ 不加 `.disabled`、
            // 不碰任何既有实现（本片只加可见性）。
            if appState.notesNavigation.shelves.isEmpty {
                Text(L(NotebookCreation.noShelfKey))
                    .font(Theme.font(.caption))
                    .foregroundStyle(Theme.text(.secondary))
                    .padding(.horizontal, Spacing.s)
                    .padding(.vertical, Spacing.xs)
                    .accessibilityIdentifier("notes-shelf-empty")
            }
            ForEach(appState.notesNavigation.shelves) { shelf in
                row(
                    scope: .shelf(uid: shelf.uid),
                    systemImage: "books.vertical",
                    title: shelf.name,
                    count: appState.notesNavigation.noteCount(inShelf: shelf.uid, notes: appState.notes),
                    indent: 0,
                    identifier: "notes-scope-shelf-\(shelf.uid)"
                )
                // **架上的编辑菜单**（队列 `L-97` 界面半第四片）：新建（就在这个架里）/ 重命名 / 排序，
                // 最后才是删除。删除那一项**不灰**（默认架点了要给一句「不能删」的人话）。
                .contextMenu {
                    Button {
                        appState.beginNewNotebook(inShelf: shelf.uid)
                    } label: {
                        Label {
                            Text(L(NotebookCreation.menuTitleKey))
                        } icon: {
                            Image(systemName: "plus")
                        }
                    }
                    .help(L(NotebookCreation.menuTitleKey))
                    .accessibilityIdentifier("notes-new-notebook-in-\(shelf.uid)")
                    Button {
                        appState.beginRenameContainer(
                            kind: .shelf, uid: shelf.uid, name: shelf.name, isDefault: shelf.isDefault
                        )
                    } label: {
                        Label {
                            Text(L(ContainerEditPrompt.menuTitleKey))
                        } icon: {
                            Image(systemName: "pencil")
                        }
                    }
                    .help(L(ContainerEditPrompt.menuTitleKey))
                    .accessibilityIdentifier("notes-rename-shelf-\(shelf.uid)")
                    Divider()
                    reorderButtons(kind: .shelf, uid: shelf.uid)
                    Divider()
                    Button {
                        appState.requestContainerRemoval(kind: .shelf, uid: shelf.uid, name: shelf.name)
                    } label: {
                        Label {
                            Text(L(ContainerRemovalPrompt.menuTitleKey(for: .shelf)))
                        } icon: {
                            Image(systemName: "trash")
                        }
                    }
                    .help(L(ContainerRemovalPrompt.menuTitleKey(for: .shelf)))
                    .accessibilityIdentifier("notes-remove-shelf-\(shelf.uid)")
                }
                ForEach(appState.notesNavigation.notebooks(inShelf: shelf.uid)) { notebook in
                    row(
                        scope: .notebook(uid: notebook.uid),
                        systemImage: "book",
                        title: notebook.name,
                        count: appState.notesNavigation.noteCount(inNotebook: notebook.uid, notes: appState.notes),
                        indent: 1,
                        identifier: "notes-scope-notebook-\(notebook.uid)"
                    )
                    .contextMenu {
                        Button {
                            appState.beginRenameContainer(
                                kind: .notebook, uid: notebook.uid, name: notebook.name, isDefault: notebook.isDefault
                            )
                        } label: {
                            Label {
                                Text(L(ContainerEditPrompt.menuTitleKey))
                            } icon: {
                                Image(systemName: "pencil")
                            }
                        }
                        .help(L(ContainerEditPrompt.menuTitleKey))
                        .accessibilityIdentifier("notes-rename-notebook-\(notebook.uid)")
                        // **跨架移动**（队列 `L-97` 界面半第六片 = 落法 ① 的第四格）：清单 / 顺序 /
                        // 当前架都由 Core 给（`NotebookShelfMovePrompt`），这里只按架画出来。
                        // 当前架那一项**灰着**、仍照实画（`L-50`：可点却静默无反应是最坏的一种）；
                        // 库里只有一个架 ⇒ 给一句人话，而不是一个空菜单（空菜单会被读成「没做」）。
                        Menu(L(NotebookShelfMovePrompt.menuTitleKey)) {
                            let targets = appState.notebookShelfMoveTargets(for: notebook.uid)
                            if NotebookShelfMovePrompt.hasDestination(targets) {
                                ForEach(targets) { target in
                                    shelfMoveButton(for: target, notebookUid: notebook.uid)
                                }
                            } else {
                                Button {
                                } label: {
                                    Label {
                                        Text(L(NotebookShelfMovePrompt.noTargetKey))
                                    } icon: {
                                        Image(systemName: "arrow.right")
                                    }
                                }
                                .help(L(NotebookShelfMovePrompt.noTargetKey))
                                .disabled(true)
                            }
                        }
                        .accessibilityIdentifier("notes-move-notebook-menu-\(notebook.uid)")
                        Divider()
                        reorderButtons(kind: .notebook, uid: notebook.uid)
                        Divider()
                        Button {
                            appState.requestContainerRemoval(kind: .notebook, uid: notebook.uid, name: notebook.name)
                        } label: {
                            Label {
                                Text(L(ContainerRemovalPrompt.menuTitleKey(for: .notebook)))
                            } icon: {
                                Image(systemName: "trash")
                            }
                        }
                        .help(L(ContainerRemovalPrompt.menuTitleKey(for: .notebook)))
                        .accessibilityIdentifier("notes-remove-notebook-\(notebook.uid)")
                    }
                    // **落点**（队列 `L-97` 界面半第五片）：只有笔记本行接拖进来的笔记 ——
                    // 架行与「全部」行**不接**（契约 §2.12 第 1 条：笔记不直接属于架；
                    // 接了就表示能挂在架上）。载荷解码与「已在目标里的不写库」都在 AppState 一处。
                    .dropDestination(for: String.self) { items, _ in
                        Task { await appState.handleNoteDrop(payload: items.first, into: notebook.uid) }
                        return true
                    }
                }
            }
            // **标签**（队列 `L-184` 第二片）：一个标签横跨各笔记本，所以它是**跨笔记本的范围**
            // （与印象笔记侧栏的标签栏同形）。清单与条数都由 Core 给
            // （`NotesNavigation.tags(in:)` —— 「一个标签下有多少条」只此一种算法），这里只画。
            // 一条标签都没有时**整段不出现**（不画一个空标题：那会被读成「这个功能没做」）。
            let tags = appState.notesNavigation.tags(in: appState.notes)
            if !tags.isEmpty {
                Divider()
                    .padding(.vertical, Spacing.xs)
                Text(L(.notesTagsSection))
                    .font(Theme.font(.caption))
                    .foregroundStyle(Theme.text(.secondary))
                    .padding(.horizontal, Spacing.s)
                    .accessibilityIdentifier("notes-tags-section")
                ForEach(tags, id: \.tag) { entry in
                    row(
                        scope: .tag(entry.tag),
                        systemImage: "tag",
                        title: entry.tag,
                        count: entry.count,
                        indent: 0,
                        identifier: "notes-scope-tag-\(entry.tag)"
                    )
                }
            }
            // **入口组回左区顶部 —— 改的是「垂直对齐」**（本片 `N2-7` · 派单 `T-20261007-075`；
            // 由头 = 人类主人 2026-10-07 22:51 第三包截图：「`+ New notebook` 与笔记本列表仍在
            // 左区中下部」）。
            //
            // 这一棵树的容器是 `NebulaSurface` 那个 `ZStack`（`App/Views/NebulaBackground.swift:186`，
            // 默认 `alignment = .center`），而本行以上原本**既没有 `Spacer()`、也没有
            // `.frame(maxHeight: .infinity, alignment: .top)`** ⇒ `VStack` 按内容高度（本机实测
            // 114pt）排完之后，被容器按**默认居中**摆 —— 宿主高 700 时量到的上边缘是 **293pt**
            // （= (700 − 114) / 2），人看着就是「入口组不在顶部、跑到中下部去了」。
            //
            // `N2-1` 那次只去掉了入口行内**前缀**的 `Spacer()`（改的是**水平**对齐：
            // 「推到最右 → 贴左」），**垂直位置一字未动** —— 这一条 `Spacer()` 补的正是垂直那一半：
            // 把树的底撑到容器底 ⇒ 内容从容器顶部往下排（改后本机实测上边缘 **0.0pt**，
            // 判据 `NotesLayoutProbeTests.testNewNotebookEntrySitsInTopBandOfLeftArea`：`top ≤ 40`）。
            //
            // 只动垂直位置：配色 / 圆角 / 间距 / 悬停提示 / `accessibilityIdentifier` / 文案键一字未改。
            Spacer(minLength: 0)
        }
        .accessibilityIdentifier("notes-container-tree")
        // **容器编辑弹框**（队列 `L-97` 界面半第四片）：新建与重命名共用这一个框（标题由模型按模式给），
        // 「确定」的灰着读的是 `containerEditNameIsAcceptable` 这**同一个判据**（`L-50`：两处各写一遍必分家）。
        .alert(
            appState.containerEditTitle,
            isPresented: Binding(
                get: { appState.pendingContainerEdit != nil },
                // 按 ESC / 点框外 = 退出口：只收掉请求，库一个字节不动。
                set: { presented in if !presented { appState.cancelContainerEdit() } }
            )
        ) {
            TextField(L(NotebookCreation.namePlaceholderKey), text: $appState.containerEditName)
            // **弹框按钮只支持 `Text` 标签**（Apple：alert 控件若不是 `Text` 标签，整块内容被省略）
            // ⇒ 这一族（含下面确认框那几枚）保持文字形态，只把「一行式」按钮简写展开成
            // `label:` 形式；**图标 + 悬停提示**那一套用在工具栏 / 菜单那一族（`N-UI-3` 形态基准 =
            // `App/Views/ObjectTreeToolbar.swift:43-62`）。
            Button {
                appState.confirmContainerEdit()
            } label: {
                Text(L(ContainerEditPrompt.confirmKey))
            }
            .help(L(ContainerEditPrompt.confirmKey))
            .disabled(!appState.containerEditNameIsAcceptable)
            Button(role: .cancel) {
                appState.cancelContainerEdit()
            } label: {
                Text(L(ContainerEditPrompt.cancelKey))
            }
            .help(L(ContainerEditPrompt.cancelKey))
        }
        // **删除确认框**（队列 `L-97` ③）：动作与顺序**由模型给**（`ContainerRemovalPrompt.confirmActions`
        // 是唯一出处），影响面那句也由 `AppState.pendingContainerRemovalMessage` 一处生成 ——
        // 界面只负责画。别自己硬写三个按钮：规则一改就有两处不一致（`L-172` 同一课）。
        .confirmationDialog(
            L(ContainerRemovalPrompt.titleKey, appState.pendingContainerRemoval?.containerName ?? ""),
            isPresented: Binding(
                get: { appState.pendingContainerRemoval != nil },
                // 按 ESC / 点框外 = 「取消」：只收掉请求，库一个字节不动。
                set: { presented in if !presented { appState.cancelContainerRemoval() } }
            ),
            titleVisibility: .visible,
            presenting: appState.pendingContainerRemoval
        ) { request in
            ForEach(request.actions, id: \.self) { action in
                Button(role: role(for: action)) {
                    appState.resolveContainerRemoval(action)
                } label: {
                    Text(L(ContainerRemovalPrompt.titleKey(for: action, kind: request.kind)))
                }
                .help(L(ContainerRemovalPrompt.titleKey(for: action, kind: request.kind)))
            }
        } message: { _ in
            Text(appState.pendingContainerRemovalMessage ?? "")
        }
    }

    /// 排序（队列 `L-97` 界面半第四片）：两个方向都由 Core 的 `ContainerReorder.canMove` 判
    /// 「这一步走不走得动」—— 已在最前 / 已在最后时那一项**灰着**（`L-50` 的口径：可点却无反应
    /// 是最坏的一种；方向本身就把理由说清了，不必再写一句）。规则与落库共用一个答案。
    @ViewBuilder
    private func reorderButtons(kind: NotebookContainerKind, uid: String) -> some View {
        ForEach(ContainerReorderDirection.allCases, id: \.self) { direction in
            Button {
                Task { await appState.moveContainer(kind: kind, uid: uid, direction: direction) }
            } label: {
                Label {
                    Text(L(direction.titleKey))
                } icon: {
                    Image(systemName: direction == .up ? "arrow.up" : "arrow.down")
                }
            }
            .help(L(direction.titleKey))
            .disabled(!appState.canMoveContainer(kind: kind, uid: uid, direction: direction))
            .accessibilityIdentifier("notes-reorder-\(uid)-\(direction.rawValue)")
        }
    }

    /// 跨架移动的一项（队列 `L-97` 界面半第六片 = 落法 ① 的第四格）：清单由 Core 给
    /// （`NotebookShelfMovePrompt`），这里只画；当前架那一项**灰着**、仍照实画出来
    /// （`L-50`：可点却静默无反应是最坏的一种），后缀「（当前架）」也来自语言表。
    @ViewBuilder
    private func shelfMoveButton(for target: NotebookShelfMoveTarget, notebookUid: String) -> some View {
        Button(target.isCurrent ? target.name + L(NotebookShelfMovePrompt.currentMarkKey) : target.name) {
            Task { await appState.moveNotebook(uid: notebookUid, toShelf: target.id) }
        }
        .disabled(!target.isSelectable)
        .accessibilityIdentifier("notes-move-notebook-to-shelf-\(target.id)")
    }

    /// 动作 → 按钮角色：破坏档给破坏色，「取消」是退出口；默认档（移到默认容器）是**普通**按钮
    /// —— 它不删任何东西，把它画成红色会让用户在两个都像破坏的动作里挑一个。
    private func role(for action: ContainerRemovalAction) -> ButtonRole? {
        switch action {
        case .moveToDefault: return nil
        case .deleteTogether: return .destructive
        case .cancel: return .cancel
        }
    }

    /// 一行：图标 + 名字 + 条数，选中态由 `notesScope` 给（比对归一后的值 —— 用户看到的选中
    /// 与状态里的选中必须是同一个）。
    private func row(
        scope: NotesScope,
        systemImage: String,
        title: String,
        count: Int,
        indent: Int,
        identifier: String
    ) -> some View {
        let selected = appState.notesScope == scope
        return Button {
            appState.selectNotesScope(scope)
        } label: {
            HStack(spacing: Spacing.xs) {
                Image(systemName: systemImage)
                    .font(Theme.font(.caption))
                    .frame(width: 14)
                    .help(title)
                Text(title)
                    .font(Theme.font(.body))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: Spacing.xs)
                Text("\(count)")
                    .font(Theme.font(.caption))
                    .foregroundStyle(Theme.text(.secondary))
            }
            .padding(.vertical, Spacing.hair)
            .padding(.leading, Spacing.s + CGFloat(indent) * 14)
            .padding(.trailing, Spacing.s)
            .contentShape(Rectangle())
            .background(selected ? Theme.surface(.panel) : Color.clear)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }
}

/// 笔记正文（**title 区** + 顶部编辑工具条 + 标签 / 正文）。
///
/// **正文区第一行 = title 区**（片 `R3-T` · 契约 `FR-NOTEUI-07` + `-09`）：
///   ① `FR-NOTEUI-07`「正文区顶部＝title 区（标题输入为正文第一行）」—— 标题输入是**正文区的
///      第一行**（改前它是工具栏之下的一条独立 `TextField`）；
///   ② `FR-NOTEUI-09`「title 区**最左**空位＝新建 / 保存等按钮（图标 + 悬停 tips）」—— 改前
///      正文区顶部左侧什么都没有（「新建」住在顶栏 `NotesAreaView` 的增删查改行、「保存」住在
///      `NotesEditorToolbar`）。
/// 人类主人 2026-10-08 原话（`T-20261008-047` 第二节 B 段逐字）：「**笔记正文区最顶部是 title 区**，
/// 最右侧是笔记和代办的切换图标，已实现。**左侧目前是空着，可以放那个新建/保存等按钮**」。
/// 判据、读数与两条边界都写在下面 `titleArea` 那段注释里。
struct NotesEditorView: View {

    @EnvironmentObject private var appState: AppState

    /// **行内四枚的接线**（片 `WY-1b1`）：编辑面登记它、工具条那四枚按钮读它 —— 同一个实例。
    @StateObject private var richController = NotesRichTextController()

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            // **正文区第一行 = title 区**（片 `R3-T`）：最左 = 新建 / 保存，中间 = 标题输入。
            titleArea
            // **顶部编辑工具条**（片 `N2-3b`）：编辑态下，动作住在编辑面**之上**的一条行里
            // —— 与 SQL 编辑区同一条设计语言（`QueryEditorView` 里 `QueryToolbar` 就画在编辑区之上）。
            // **只在 `.edit` 出现**：预览态的正文只读，「保存」无处可用（画一枚永远灰着的按钮
            // 就是 `L-50` 那一课）。进编辑那条路 = **内容区单击**（`FR-NOTEUI-10`：单击正文即显示
            // 编辑工具条；`PreviewTextView.mouseDown` → `onActivate`）**或双击**（`FR-NOTEUI-13` 的 R4）
            // —— 两条都走 `NotePreviewBody` 那一支上的同一个回调。
            // **本片之后它在 title 区之下**：正文区第一行让给了 title 区（`FR-NOTEUI-07`），
            // 工具条仍是「画在编辑面之上、贴在正文上边」的那一条（`N2-3b` 判据一字未改）。
            if appState.editorMode == .edit {
                NotesEditorToolbar(controller: richController)
                Divider()
            }
            // **栏头搬走了**（队列 `L-184` 三栏重排）：「笔记」这个标题与条数进了中栏栏头
            // （`NotesListView`），「新建」进了**正文区顶部 title 区**（本片 `R3-T`）—— 同一个
            // 窗口里不许出现两处「新建」，否则两个按钮的灰 / 亮迟早各有一套判据（`L-50` 的老毛病）。
            TextField(L(.notesTagsPlaceholder), text: $appState.noteEditorTags)
                .textFieldStyle(.roundedBorder)
                .font(Theme.font(.caption))
            // **附件条**（`FR-NTS-NOTE-ATTACH-001`）：只画库里的索引（文件本体在文件系统）。
            // 缺失的那几个**画成缺失态并写「文件不在了」**（判据②），不静默跳过。
            attachmentStrip
            // **关联条**（`FR-NTS-TODO-LINK-001`）：这一条笔记与任务之间的转化链接 ——
            // 一条都没有时只画「生成任务」那一枚（先有入口才谈得上闭环）；有链接时逐条画读数行。
            linkStrip
            // **正文那一块按 `appState.editorMode` 分两半**（片 `N2-3a`「单击预览」）：
            //   · `.edit`（新建 / 「改」）⇒ SwiftUI `TextEditor`，就是本片之前那一支；
            //   · `.preview`（列表里单击一条）⇒ `NotePreviewBody`：真 `NSTextView` 且
            //     `isEditable == false`。**为什么不用 `.disabled(_:)`**：离屏实测（macOS 27 /
            //     本机 2026-10-07）`.disabled(true)` 之后底层 `NSTextView.isEditable` **仍是 `true`**
            //     —— 它只是不投递事件，不是「这块文本视图不可编辑」（见 `NotePreviewBody` 头注释）。
            // 两半**共用同一条 `.editorSurface()`**（编辑面底色的唯一出处）：编辑面处数棘轮要求
            // `.editorSurface()` 处数 == 编辑面（`TextEditor(`）处数，所以它只挂在 `TextEditor` 这一支上。
            if appState.editorMode == .edit {
                // **片 `WY-1b1`**：纯文本 `TextEditor` → **富文本面** `NotesRichTextEditor`
                // （行内标记装进来时解析成属性、`**` / `#` 不再露出；见该文件头注释）。
                // `.editorSurface()` 仍挂在这一处**编辑面本体**上 —— 底色 / 字色的唯一出处不变，
                // 处数棘轮（编辑面处数 == `.editorSurface()` 处数）靠这一行保持相等。
                NotesRichTextEditor(
                    text: $appState.noteEditorBody,
                    // **片 `WY-2a`**：权威源那一份（span 树）也接进来 —— `writeNoteEditor` 靠它经
                    // `setNoteSpans` 落库；`noteEditorBody` 只是它的单向投影（见 `AppState` 那一处）。
                    spans: $appState.noteEditorSpans,
                    controller: richController
                )
                    .font(Theme.font(.mono))
                    .editorSurface()
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Theme.surface(.panel), lineWidth: 1)
                    )
            } else {
                NotePreviewBody(
                    text: appState.noteEditorBody,
                    // **正文被按下 ⇒ 进编辑**（人类主人裁决 `T-20261007-077`：R3 单击 + R4 双击；
                    // `FR-NOTEUI-10`「单击正文即显示编辑工具条」就是 R3 这一条）。
                    // 按下这件事由正文那块 `NSTextView`（`PreviewTextView`）自己投出来 ——
                    // 挂在**外层**的手势轮不到（正文自己吃掉鼠标事件，见 `NotePreviewBody` 头注释）。
                    // **单击 / 双击一个入口**：`PreviewTextView.mouseDown` 任何一次按下都调它，
                    // 所以「先点列表项进预览、再点正文」这一步单击就够（不需要双击）。
                    onActivate: { appState.beginEditingCurrentNote() }
                )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Theme.surface(.panel), lineWidth: 1)
                    )
                    // **双击内容区 ⇒ 进编辑**（片 `N2-3b`；人类主人令 `T-20261007-004` 第 4 条）。
                    // 双击之前走的是「单击 ⇒ 预览」那一条（`handleNoteRowClick` 已经把这一条
                    // 装进了编辑器）⇒ 这里**只翻模式**，入口 = `AppState.beginEditingCurrentNote()`。
                    // 手势只挂**只读这一支**：编辑态那一支是 `TextEditor`，往上挂点击手势会跟
                    // 正文的选字 / 光标抢事件（`L-50` 同族：手势吃掉正常操作）。
                    // **片 `D166⑤` 如实登记**：这一支在本机**收不到事件**（正文那块 `PreviewTextView`
                    // 自己吃掉鼠标事件，见 `NotePreviewBody` 头注释），双击实际生效的那条路是
                    // `PreviewTextView.mouseDown` → `onActivate`（`FR-NOTEUI-13` 的 R3/R4 都走它）；
                    // 这一行留着是**同一条语义的第二条表述**（与 `FR-NOTEUI-13` 的四条一一对应），
                    // 判据不去驱动它（`TestsUISnapshot/NotesLayoutProbeTests.swift` 走的是 AppKit 那一路）。
                    .onTapGesture(count: 2) { appState.beginEditingCurrentNote() }
            }
        }
        .padding(Spacing.l)
        .accessibilityIdentifier("notes-editor")
        // 内容底色与工作区内容同一令牌（原来这一屏**没有任何根底色** ⇒ 直接用系统窗口底，
        // 于是「工作区是科技蓝、笔记是系统色」并存）。
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.surface(.content))
        // **历史版本面板**：读的是库（`loadNoteVersions`），界面只画 + 转发回滚。
        .sheet(isPresented: $appState.isNoteVersionsPresented) {
            NotesVersionHistoryView()
        }
        // **撤私密的二次确认**（判据③）：点「确认」才真的撤。
        .confirmationDialog(
            L(.notesPrivateConfirmTitle),
            isPresented: $appState.isUnprivateConfirmPresented,
            titleVisibility: .visible
        ) {
            Button(L(.notesPrivateConfirmTitle), role: .destructive) {
                Task { await appState.confirmUnprivateNote() }
            }
            Button(L(ContainerEditPrompt.cancelKey), role: .cancel) {}
        } message: {
            Text(L(.notesPrivateConfirmMessage))
        }
        // **附件文件另行确认**（`FR-NTS-NOTE-ATTACH-001` 判据③）：删笔记只删索引，文件还在盘上 ——
        // 这里问一次「要一起删吗」。两个出口都是人按的：保留 = 一个文件都不动；一起删 = 才真的删。
        .confirmationDialog(
            L(.notesAttachmentCleanupTitle),
            isPresented: Binding(
                get: { appState.isAttachmentCleanupPresented },
                set: { if !$0 { appState.keepPendingAttachmentFiles() } }
            ),
            titleVisibility: .visible
        ) {
            Button(L(.notesAttachmentDeleteFiles), role: .destructive) {
                Task { await appState.deletePendingAttachmentFiles() }
            }
            Button(L(.notesAttachmentKeepFiles), role: .cancel) {
                appState.keepPendingAttachmentFiles()
            }
        } message: {
            Text(L(.notesAttachmentCleanupMessage, appState.pendingAttachmentCleanup.count))
        }
    }

    /// **附件条**（`FR-NTS-NOTE-ATTACH-001`）：一枚一枚画名字；文件不在的那一枚带缺失标记。
    /// （说明文字在 `attachmentStrip` 定义处。）

    /// **关联条**（`FR-NTS-TODO-LINK-001` 判据②③④的界面落点）：
    ///  - 「生成任务」= 判据①的入口（只造新任务，原笔记不动）；
    ///  - 每条链接一行：方向词（来自 / 已生成）+ **快照标题** + 两个出口（打开对方 / 撤销转化）；
    ///  - 对方已被删 ⇒ 那一行**不消失**，改成写「来源已删除」并把「打开对方」灰掉
    ///    （判据④：留快照、标来源已删除、不显示断链、不跟着删）。
    ///
    /// 视图不做判定：方向词来自 `TodoLinkText.originKey`，缺失来自 `TodoLinkReading.counterpartMissing`，
    /// 这里只照读数画。
    private var linkStrip: some View {
        VStack(alignment: .leading, spacing: Spacing.hair) {
            HStack(spacing: Spacing.xs) {
                Image(systemName: "link")
                    .font(Theme.font(.caption))
                    .foregroundStyle(Theme.text(.secondary))
                Text(L(.todoLinkSectionTitle))
                    .font(Theme.font(.caption))
                    .foregroundStyle(Theme.text(.secondary))
                Spacer(minLength: Spacing.xs)
                // **带字符的按钮一律图标化**（人类主人令 2026-10-13 / 裁决 2026-10-14 · 判据 C）：
                // 这一条是「笔记 ⇒ 任务」的动作入口，名字由 `help` 与读屏标签给。
                Button {
                    guard let note = appState.linkingNote else { return }
                    Task { await appState.createTodoFromNote(note) }
                } label: {
                    Image(systemName: "checklist")
                        .font(Theme.font(.caption))
                }
                .buttonStyle(.plain)
                // 没有落库的笔记（新建未保存）⇒ 没有 id 可指，灰着并给一句人话
                .disabled(appState.linkingNote == nil)
                .help(appState.linkingNote == nil ? L(.todoLinkNeedsSavedNote) : L(.todoLinkCreateTodo))
                .accessibilityLabel(Text(appState.linkingNote == nil ? L(.todoLinkNeedsSavedNote) : L(.todoLinkCreateTodo)))
                .accessibilityIdentifier("notes-link-create-todo")
            }
            ForEach(appState.linkReadingsForCurrentNote, id: \.linkID) { reading in
                HStack(spacing: Spacing.xs) {
                    Text(L(reading.originKey))
                        .font(Theme.font(.caption))
                        .foregroundStyle(Theme.text(.secondary))
                    Text(reading.counterpartTitle.isEmpty ? L(.notesUntitled) : reading.counterpartTitle)
                        .font(Theme.font(.caption))
                        .lineLimit(1)
                    if reading.counterpartMissing {
                        Text(L(.todoLinkSourceDeleted))
                            .font(Theme.font(.caption))
                            .foregroundStyle(Theme.status(.danger))
                    }
                    Spacer(minLength: Spacing.xs)
                    // 两个出口也都是**图标按钮**（名字交给 `help` 与读屏标签，判据 C/F）。
                    Button { appState.openLinkedCounterpart(reading) } label: {
                        Image(systemName: "arrow.up.forward.square")
                            .font(Theme.font(.caption))
                    }
                    .buttonStyle(.plain)
                    .disabled(reading.counterpartMissing)
                    .help(L(.todoLinkOpen))
                    .accessibilityLabel(Text(L(.todoLinkOpen)))
                    Button {
                        Task { await appState.undoConversion(linkID: reading.linkID) }
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .font(Theme.font(.caption))
                    }
                    .buttonStyle(.plain)
                    .help(L(.todoLinkUndo))
                    .accessibilityLabel(Text(L(.todoLinkUndo)))
                }
                .accessibilityIdentifier("notes-link-row-\(reading.linkID.uuidString)")
            }
        }
        .accessibilityIdentifier("notes-task-links")
    }

    /// 为什么只画名字不画缩略图：缩略图要先解码一次图片 —— 那是「读」不是「改写」，
    /// 但离屏判据（`TestsUISnapshot`）里没有真窗口可解码，画出来反而让「文件在不在」这件事
    /// 变得不可判。名字 + 缺失态是这两条判据都能读到的形状；图片预览留给真机点验。
    private var attachmentStrip: some View {
        Group {
            if !appState.noteAttachments.isEmpty {
                HStack(spacing: Spacing.s) {
                    ForEach(appState.noteAttachments, id: \.id) { attachment in
                        attachmentChip(attachment)
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityIdentifier("notes-attachments")
            }
        }
    }

    /// 一枚附件：名字 + （缺失时）「文件不在了」。
    ///
    /// **灰着而不是隐藏**：文件不在时那一行必须还在 —— 藏起来等于告诉用户「这条没有附件」，
    /// 与事实相反（判据②要的就是「明确提示文件不在了」）。
    private func attachmentChip(_ attachment: NoteAttachment) -> some View {
        let missing = appState.attachmentIsMissing(attachment)
        return HStack(spacing: Spacing.xs) {
            Image(systemName: missing ? "exclamationmark.triangle" : "paperclip")
                .foregroundStyle(missing ? Theme.text(.secondary) : Theme.text(.primary))
            Text(URL(fileURLWithPath: attachment.path).lastPathComponent)
                .font(Theme.font(.caption))
                .foregroundStyle(Theme.text(.secondary))
                .lineLimit(1)
            if missing {
                Text(L(.notesAttachmentMissing))
                    .font(Theme.font(.caption))
                    .foregroundStyle(Theme.text(.secondary))
            }
        }
        .padding(.horizontal, Spacing.s)
        .padding(.vertical, Spacing.xs)
        .background(Theme.surface(.panel))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .help(missing ? L(.notesAttachmentMissing) : attachment.path)
        .accessibilityIdentifier("notes-attachment-\(attachment.id.uuidString)")
    }

    // MARK: - title 区（正文区第一行 · 片 `R3-T` · 契约 `FR-NOTEUI-07` + `-09`）

    /// **正文区第一行 = title 区**（契约 `FR-NOTEUI-07`「正文区顶部＝title 区（标题输入为正文第一行）」
    /// + `-09`「title 区**最左**空位＝新建 / 保存等按钮（图标 + 悬停 tips）」）。
    ///
    /// 一格三件事，从左到右（判据量的是这条 x 序 + 它落在正文区**第一行**）：
    ///   ① **最左 = 新建 / 保存**（`NotesNewEntry` + `saveEntry`）—— 两枚都是**纯图标 + 悬停 tips**
    ///      （`FR-EXEC-13` / `FR-NOTEUI-15` 那条「工具·操作类控件一律图标 + tips，禁文字按钮」）；
    ///   ② **中间 = 标题输入**（`notes-editor-title`）—— `.textFieldStyle(.plain)` + `Theme.font(.title)`：
    ///      它是「正文区顶部那一行」，不是一条带框的表单行（改前它在工具栏之下、带 `.roundedBorder`）；
    ///   ③ 最右这一格**留空**：`FR-NOTEUI-08`（title 区最右＝笔记/待办切换图标）**已实现并核**，
    ///      它那两枚图标仍挂在顶栏行末（`NotesAreaView.moduleSwitch`，由 `NotesLayoutProbeTests`
    ///      的源锚点与「分段控件 0 枚」判据钉住）—— 本片**不搬**它：把一个已达成条目改红，
    ///      换不来契约里没有的新东西（x 序那一半仍量得到，见下）。
    ///
    /// **两条边界（如实登记 · 不许拿「代码里有」替代读数）**：
    ///   · **标题输入与正文不是同一个文本视图**：标题仍是独立的 `TextField`，正文是
    ///     `NotesRichTextEditor` / `NotePreviewBody`。契约那条要的是「正文区**顶部第一行** = title 输入」
    ///     （`T-20261008-047` 判据 4 逐字：「正文区顶部第一行 = title 输入；其最右 = 笔记/待办切换图标；
    ///     其最左 = 新建/保存按钮」）—— 本片按这个口径落，**不**把标题并进正文那个 `NSTextView`
    ///     （那会动存储口径与 `FR-RT-10/11` 的权威源，属另一件事）；
    ///   · **最左那两枚是 SwiftUI `Button`**，在离屏宿主里**不落到 `NSView`**（`NotesEditorSaveProbeTests`
    ///     头注释实测：`NSButton` 0 枚）⇒ 它们的矩形量不到：x 序那一半由**源锚点**（组在标题框之前）
    ///     + 标题框 `minX` 的实测读数合成，两条一起看才作数
    ///     （`TestsUISnapshot/NotesTitleAreaProbeTests.swift`）。
    private var titleArea: some View {
        HStack(spacing: Spacing.s) {
            NotesNewEntry()
            saveEntry
            TextField(L(.notesUntitled), text: $appState.noteEditorTitle)
                .textFieldStyle(.plain)
                .font(Theme.font(.title))
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("notes-editor-title")
            // **私密挡位**（`FR-NTS-NOTE-PRIVACY-001`）：一枚锁。「标私密」一下落下；
            // 「撤私密」先弹二次确认（判据③）—— 两个方向不共用一个动作，撤的那一边多一步。
            Button {
                Task { await appState.toggleNotePrivacy() }
            } label: {
                Image(systemName: appState.noteEditorIsPrivate ? "lock.fill" : "lock.open")
                    .foregroundStyle(appState.noteEditorIsPrivate ? Theme.status(.warning) : Theme.text(.secondary))
            }
            .help(L(.notesPrivateTitle))
            .disabled(!appState.noteEditorHasNote)
            .accessibilityIdentifier("notes-editor-privacy")
            // **历史版本**（`FR-NTS-NOTE-VERSION-001`）：一枚时钟 —— 列表 / 回滚都在那张表里。
            Button {
                Task {
                    await appState.loadNoteVersions()
                    appState.isNoteVersionsPresented = true
                }
            } label: {
                Image(systemName: "clock.arrow.circlepath")
                    .foregroundStyle(Theme.text(.secondary))
            }
            .help(L(.notesVersionTitle))
            .disabled(!appState.noteEditorHasNote)
            .accessibilityIdentifier("notes-editor-versions")
        }
        .accessibilityIdentifier("notes-title-area")
    }

    /// **title 区最左那一组里的「保存」**（片 `N2-SV` 的形态一字未改：纯图标 + `.help(L(.notesSave))`
    /// + 同一条 `.disabled` 判据 + 同一条动作 `saveNoteFromEditor()` + 同一个标识）。
    ///
    /// **本片只搬了它的位置**（`NotesEditorToolbar` → title 区最左，`FR-NOTEUI-09` 要的正是这个落点）；
    /// 「同一个窗口里只许有一个入口」这条纪律（`Tests/NotePresentationTests` 对「新建」的判法）
    /// 对「保存」同样成立 ⇒ **搬而不是加**。形态 / 动作 / 灰亮判据一字未动，
    /// `FR-NOTEUI-15` 的形态口径与 `T-20261010-167` 的核读结论都还成立。
    /// **@ 契约口径的一处冲突（如实登记）**：`FR-NOTEUI-15` 括号里那句「位置仍在工具条」写于
    /// `FR-NOTEUI-09`（title 区最左＝新建/保存）**之前**；11 号本条与 09 两条并存时，09 的落点更具体
    /// ⇒ 本片按 09 落，并把这条冲突原样交给前门 / 组长裁（未擅自改契约）。
    private var saveEntry: some View {
        HStack(spacing: Spacing.s) {
            Button {
                Task { await appState.saveNoteFromEditor() }
            } label: {
                Image(systemName: "square.and.arrow.down")
            }
            .help(L(.notesSave))
            .keyboardShortcut(.defaultAction)
            // 空编辑器上不许「可点却静默无反应」（队列 L-50）：判据属性是**唯一出处**，
            // 与 `saveNoteFromEditor()` 的第一句内容守卫同一条判断（口径 = 灰着）。
            // 许可那一档故意不灰 —— Pro 档点下去要给「本档不含笔记」那句人话。
            .disabled(!appState.noteEditorHasContent)
            .accessibilityIdentifier("notes-editor-save")
            // **自动保存的状态**（片 `N2-4`）：只有「有话说」的那三态才画（`.idle` 不占地方）。
            if let key = appState.noteSaveState.languageKey {
                Text(L(key))
                    .font(Theme.font(.caption))
                    .foregroundStyle(saveStateColor)
                    .help(appState.noteSaveState.failureReason ?? L(key))
                    .accessibilityIdentifier(NoteAutosave.statusIdentifier)
            }
        }
    }

    /// 保存状态那一枚的颜色（口径与工具条里那一份逐字相同）：**失败换警示色**，
    /// 「等待落库 / 正在写库」两档是辅助色 —— 它们不是错误，不该抢「保存」那枚的注意力。
    private var saveStateColor: Color {
        appState.noteSaveState.isFailure ? Theme.status(.warning) : Theme.text(.secondary)
    }
}

/// **「新建」的唯一入口**（人类主人令 `T-20261007-004` 第三节第 1 条 + 本片 `R3-T` 的搬位）：
/// 建什么由**当前那一屏**决定（笔记 = `beginNewNote()` / 待办 = `beginNewTodo()`）。
///
/// **两个落点、同一屏只出现一次**：
///   · **笔记屏** = 正文区顶部 title 区的最左（本片搬进来的 —— 人类主人原话「左侧目前是空着，
///     可以放那个新建/保存等按钮」）；
///   · **待办屏** = 左区顶部增删查改行（待办屏没有 title 区，它的「增」仍在那一行里）。
///
/// 形态 = `ToolbarIconButton`（纯图标 + 悬停 tips，与 SQL 编辑区工具条同一套 —— `N2-2` 口径）。
/// 文案键与 `accessibilityIdentifier` 只写在这一处：`Tests/NotePresentationTests` 数
/// `L(.notesNew)` 与 `"notes-new"` 各**一处** —— 那是「同一个窗口里只许有一个『新建』入口」
/// 这条纪律的机器判据（`L-50` 的老毛病：两处入口迟早有两套灰 / 亮判据）。
/// **历史版本面板**（`FR-NTS-NOTE-VERSION-001`）· 判据①的界面落点：**列表含时间与摘要**，
/// 每一行都能「回滚到这一版」（回滚本身也生成新版本 —— Core 的形状保证，界面不自己记）。
struct NotesVersionHistoryView: View {

    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack {
                Text(L(.notesVersionTitle))
                    .font(Theme.font(.title))
                Spacer()
                Button(L(ContainerEditPrompt.cancelKey)) { dismiss() }
                    .accessibilityIdentifier("notes-versions-close")
            }
            if appState.noteVersions.isEmpty {
                Text(L(.notesVersionEmpty))
                    .font(Theme.font(.caption))
                    .foregroundStyle(Theme.text(.secondary))
            } else {
                List(appState.noteVersions) { version in
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                        VStack(alignment: .leading, spacing: 2) {
                            // **时间**是这一行的第一信息（判据①），摘要紧随其后。
                            Text(Self.timeText(version.savedAt))
                                .font(Theme.font(.caption))
                                .foregroundStyle(Theme.text(.secondary))
                            Text(version.summary)
                                .font(Theme.font(.body))
                                .lineLimit(1)
                            Text("v\(version.version) · \(version.reason.rawValue) · \(version.tags.joined(separator: " "))")
                                .font(Theme.font(.caption))
                                .foregroundStyle(Theme.text(.secondary))
                                .lineLimit(1)
                        }
                        Spacer(minLength: Spacing.s)
                        Button(L(.notesVersionRollback)) {
                            Task { await appState.rollbackNote(to: version.version) }
                        }
                        .disabled(version.version == appState.noteVersions.first?.version)
                        .accessibilityIdentifier("notes-version-rollback-\(version.version)")
                    }
                }
            }
            // **上限说明**（判据③）：数字只在 Core 一处（`NoteVersionRetention.defaultLimit`）。
            // 数字单独拼在句子后面而不是做成模板实参：语言表模板的实参形状要逐条进
            // `format-argument-dispositions.json` 的棘轮，为一句说明去动那张台账不值当；
            // 数字本身仍只有一个出处（`NoteVersionRetention.defaultLimit`）。
            Text(L(.notesVersionLimit) + String(NoteVersionRetention.defaultLimit))
                .font(Theme.font(.caption))
                .foregroundStyle(Theme.text(.secondary))
        }
        .padding(Spacing.l)
        .frame(minWidth: 420, minHeight: 320)
        .accessibilityIdentifier("notes-versions-panel")
    }

    static func timeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .medium
        return formatter.string(from: date)
    }
}

struct NotesNewEntry: View {

    @EnvironmentObject private var appState: AppState

    var body: some View {
        ToolbarIconButton(systemName: "plus", help: L(.notesNew)) {
            switch appState.notesModule {
            case .notes: appState.beginNewNote()
            case .todos: appState.beginNewTodo()
            }
        }
        .accessibilityIdentifier("notes-new")
    }
}

/// **顶部编辑工具条**（片 `N2-3b`「顶部编辑工具条」· 人类主人令 `T-20261007-004` 第 4 条）。
///
/// 三条原话逐条对应：
///   · 「**双击编辑 + 顶部编辑工具条**」—— 工具条画在编辑面**之上**（`NotesEditorView` 的第一行），
///     进编辑那条路 = **内容区单击**（片 `D166⑤` 订正 · `FR-NOTEUI-10`「单击正文即显示编辑工具条」
///     / 人类主人裁决 `T-20261007-077` 的 **R3**）**或双击**（同裁决的 **R4**）——
///     两条都落在 `NotePreviewBody` 那一支的 `PreviewTextView.mouseDown` → `onActivate` 上
///     （**不是**只有双击：修前这句注释写的「进编辑那条路 = 内容区双击」是片 `N2-10` 之前的老口径，
///     `App/Views/NotePreviewBody.swift` 的 `PreviewTextView` 对**任何一次按下**都回调）；
///   · 「**保存进工具条**（参考 SQL 界面）」—— 动作住在工具条里，与 SQL 编辑区同一个位置关系
///     （`QueryEditorView`：工具条 → 分隔线 → 编辑面）；
///   · 「**不许放底部**」—— 原先压在底部的那一行 `HStack`（保存 + 来源提示）本片**整段删除**，
///     全窗口没有第二处「保存」（判据：把 `App/Views/*.swift` 里那两处「保存」的文案键
///     `grep` 一遍 —— 命中行必须都落在**工具条行**里，底栏同类命中 = 0）。
///
/// **片 `N2-4` 在这里加了一枚「保存状态」**（人工令 `T-20261007-006` 第二节第六条）：
/// 保存按钮右边那一格画 `appState.noteSaveState`（未保存 / 保存中… / 自动保存失败），
/// 只在**有话说**的那三态出现 —— `.idle`（没有未落库的改动）不占地方（`L-50` 同族：
/// 一直亮着的一行字等于没有提示）。失败那一档换警示色、悬停给原因。
/// 状态的值与那句原因都只有一处出处（`Core/NoteStorage/NoteAutosave.swift` 的 `NoteSaveState`），
/// 视图只画不判。
///
/// 两条刻意的口径：
///   · **只在 `.edit` 出现**（由 `NotesEditorView` 把住）：预览态的正文只读，保存无处可用 ——
///     画一枚永远灰着的按钮就是 `L-50` 那一课；
///   · **按钮形态 = 纯图标 + 悬停名字**（片 `N2-SV` · 派单 `T-20261008-023`**改的就是这一条**）：
///     原来这里是 `Label { Text(L(.notesSave)) } + .labelStyle(.titleAndIcon)`（图标 + 「保存」
///     两个字），即**工具条上的一枚文字按钮**；台账第 27 条与 `FR-EXEC-13` 的口径是
///     「工具·操作类控件一律『图标 + 悬停 tips』，禁文字按钮」⇒ 这一枚改成**纯图标**，
///     名字只由悬停提示给（`.help(L(.notesSave))`）。**位置与点击路径一字未动**
///     （仍在工具条原格位、动作仍是 `saveNoteFromEditor()`、`accessibilityIdentifier` 不变）。
///     **为什么留 `.help` 而不改走 `HoverHint`**：① 变更记录 v3.249 已把「即时」这件事定案在
///     入口那一处 —— 注册 `NSInitialToolTipDelay = 150`（出厂 2000ms），全 app 的 `.help`
///     一起变即时（`App/DoyahStudioApp.swift`），所以 `.help` 这一档**本来就即时**；
///     ② 与工具条上其它图标按钮同一条既有口径（数据库侧查询工具条也全是 `.help`，其处数由
///     `Tests/QueryToolbarConventionTests.swift` ⑥ 的棘轮钉住）—— 在这里单开第二条提示机制，
///     同一种控件就有了两套做法（`NFR-UI-01` 要的恰好是「同一套设计语言」）；
///     ③ `HoverHint` 现有的两处调用点都在**下方是 AppKit 承载视图**的地方，理由写在
///     `App/Views/HoverHint.swift` 与 `QueryContextBar.swift` 里，本处不属那一档。
///     `TestsUISnapshot/NotesEditorSaveProbeTests` 那两条**按文字排版校准**的判据跟着这一行重定
///     （该探针头注释与改前读数都写着「换排版会动这条带，届时按实测重定」）。
struct NotesEditorToolbar: View {

    @EnvironmentObject private var appState: AppState

    /// **行内四枚**共用的接线（片 `WY-1b1`）——由 `NotesEditorView` 与编辑面**同一个实例**传下来。
    @ObservedObject var controller: NotesRichTextController

    /// **链接弹框**的输入（`T-20261009-009` 余项）：工具条那几枚里唯一需要额外输入的一档。
    @State private var linkURL: String = ""
    @State private var showingLinkAlert = false

    var body: some View {
        HStack(spacing: Spacing.s) {
            // **「保存」本片之后不在这条工具条里**（片 `R3-T` · 契约 `FR-NOTEUI-09`）：
            // 它连同「保存状态」那一格搬到了 `NotesEditorView` 的 **title 区最左**
            // （正文区第一行）—— 人类主人原话「左侧目前是空着，可以放那个新建/保存等按钮」。
            // **搬而不是加**（同一个窗口里只许有一个入口），形态 / 动作 / 灰亮判据一字未改，
            // 只是住址从这一行换到了上面那一行。契约 `FR-NOTEUI-15` 括号里那句「位置仍在工具条」
            // 与 09 有冲突，已如实登记在 `NotesEditorView.saveEntry` 的注释里，交前门 / 组长裁。
            // **行内四枚**（片 `WY-1b1` · 派单 `T-20261009-045` 第 ①②③④ 项）：粗体 / 斜体 /
            // 下划线 / 笔刷（荧光笔·淡黄）。形态与「保存」**同一档**（纯图标 + 悬停名字，
            // 工具条上不许出现文字按钮 —— `FR-EXEC-13` 那条口径）；作用在**选区**，选区为空时
            // 作用在**光标所在词**上（判定与动作本体都在 `NotesTextView.apply(_:)`，这里只转发）。
            // 图标 / 文案键 / 命令名都取自 `NoteInlineCommand`（唯一出处），不许在这里各写一遍。
            // **色调是辅助档**（`Theme.text(.secondary)`）：它们是「保存」那一枚的次要动作，
            // 不抢主动作的注意力（与全 app 一条工具条语言一致）。
            ForEach(NoteInlineCommand.allCases, id: \.self) { command in
                Button {
                    // **唯一需要输入的一档**（链接）：先开弹框取 URL，再调 `setLink(_:)`；
                    // 「哪几档要输入」只由枚举的 `needsInput` 一处说了算（`L-50` 同一课：规则一改
                    // 就有两处不一致）。
                    if command.needsInput {
                        linkURL = controller.currentLink() ?? ""
                        showingLinkAlert = true
                    } else {
                        controller.toggle(command)
                    }
                } label: {
                    Image(systemName: command.symbolName)
                        .foregroundStyle(Theme.text(.secondary))
                }
                .help(L(command.titleKey))
                .disabled(!canApplyInline)
                .accessibilityIdentifier(command.accessibilityIdentifier)
            }
            // **块级三枚**（片 `WY-1b2` · 派单 `T-20261009-045` 第 ⑤⑥⑦ 项）：勾选框（任务项）/
            // 有序编号 / 无序编号。形态与上面四枚**同一档**（纯图标 + 悬停名字 + 空正文灰着）；
            // 作用在**当前段落**（`NotesTextView.applyBlock(_:)`），产物落 span 的块级属性、
            // **不往正文写** `1.` / `- ` 标记（契约 v1.30 不变量⑤：编号由渲染层生成）。
            // 图标 / 文案键 / 标识都取自 `NoteBlockCommand`（唯一出处），不许在这里各写一遍。
            ForEach(NoteBlockCommand.allCases, id: \.self) { command in
                Button {
                    controller.toggleBlock(command)
                } label: {
                    Image(systemName: command.symbolName)
                        .foregroundStyle(Theme.text(.secondary))
                }
                .help(L(command.titleKey))
                .disabled(!canApplyInline)
                .accessibilityIdentifier(command.accessibilityIdentifier)
            }
            // **插入附件**（`FR-NTS-NOTE-ATTACH-001`）：形态与上面九枚同一档 —— 纯图标 + 悬停名字。
            // 一次动作 = 点这一枚、选文件；原文件按字节原样收进附件家（`NoteAttachmentStore`），
            // 不压缩、不改写。没有可挂的笔记时 `attachFiles` 会**给一句人话**而不是静默不动。
            Button {
                chooseAttachments()
            } label: {
                Image(systemName: "paperclip")
                    .foregroundStyle(Theme.text(.secondary))
            }
            .help(L(.notesAttachTip))
            .accessibilityIdentifier("notes-attach-file")
            Text(L(.notesSourceHint))
                .font(Theme.font(.caption))
                .foregroundStyle(Theme.text(.secondary))
            Spacer(minLength: Spacing.s)
        }
        .padding(.horizontal, Spacing.s)
        .padding(.vertical, Spacing.xs)
        .background(Theme.surface(.panel))
        .accessibilityIdentifier("notes-editor-toolbar")
        // **链接输入弹框**（`T-20261009-009` 余项补齐）：工具条那九枚里**唯一需要输入的档**。
        // 弹框按钮只支持 `Text` 标签（Apple：alert 里非 `Text` 标签的控件整块被省略 —— 与容器编辑框
        // 同一条注记）⇒ 这两枚保持文字形态；「确定」的灰亮读的是与工具条那九枚**同一个**判据。
        // 空串 = 撤掉链接（`setLink` 里那一条语义），所以「确定」不因空串而灰。
        .alert(L(.notesLinkTitle), isPresented: $showingLinkAlert) {
            TextField(L(.notesLinkPlaceholder), text: $linkURL)
            Button {
                controller.setLink(linkURL)
            } label: {
                Text(L(ContainerEditPrompt.confirmKey))
            }
            .help(L(ContainerEditPrompt.confirmKey))
            .disabled(!canApplyInline)
            Button(role: .cancel) {} label: {
                Text(L(ContainerEditPrompt.cancelKey))
            }
            .help(L(ContainerEditPrompt.cancelKey))
        }
    }

    /// 行内四枚**有没有对象可作用**（片 `WY-1b1`）：空编辑器上它们与「保存」一样**灰着** ——
    /// 一枚永远可点、点下去什么都不发生的按钮就是 `L-50` 那一课。
    ///
    /// **为什么是这一句转发而不是各写一遍判据**：判据的唯一出处仍是
    /// `AppState.noteEditorHasContent`（`Scripts/check-empty-action-buttons.py` 看着它只定义一次、
    /// 守卫与 `.disabled` 同一条判断）—— 这里只是**同一个判据的另一个消费点**，
    /// 视图里不许再自己算一遍（那才是 `L-50` 的病根）。
    private var canApplyInline: Bool { appState.noteEditorHasContent }

    /// **选文件**（`FR-NTS-NOTE-ATTACH-001`）：只做「选」这一件事，收文件 / 写索引全在
    /// `AppState.attachFiles(at:)`（不在这里碰库，也不在这里判能不能挂）。
    ///
    /// `canChooseDirectories = false`：附件是文件，不是目录 —— 选一个目录进来只会变成一条
    /// 指向目录的索引（判据里立刻显示「文件不在了」，因为目录不是文件）。
    private func chooseAttachments() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.title = L(.notesAttachTip)
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        Task { await appState.attachFiles(at: urls) }
    }
}

/// **笔记区 = 顶栏 + 三栏**（队列 `L-184`）：需求提出者 2026-10-04 原话「macOS版界面布局可以
/// 借鉴印象笔记PC端布局」—— **结构借鉴，不抄视觉**（品牌色与既有像素判据一字未动）。
///
/// 四块（左栏由 `MainWindow` 的侧栏承载，可折叠）：
///   · **顶栏** = 搜索（**收起态 = 一枚图标；点击时再出现框子** —— `FR-NOTEUI-04`）+ 增删查改入口
///     （**不含「新建」**：片 `R3-T` 把它搬进了正文区顶部 title 区最左 —— `FR-NOTEUI-09`，笔记屏只此一处）；
///   · **中栏** = `NotesListView`（列表：标题 / 摘要两行 / 相对时间）；
///   · **右栏** = `NotesEditorView`（正文 / 编辑器，读写同屏）；
///   · **左栏** = `NotesContainerTreeView`（笔记本架 → 笔记本两级树）。
///
/// 三条口径：
///  ① **搜索只有一处**：搬上来之后侧栏 / 中栏都不再有第二个搜索框 —— 两个框各自绑一个词时，
///     「用户看到的列表到底听谁的」没有答案（`L-44` 那一族的同一个教训）；
///  ② **范围开关跟着搜索框**：`notesSearchScope` 只对检索那条路起作用（`L-97` ⑤），
///     所以它必须画在搜索框旁边，而不是画在导航那一栏里；
///  ③ **中栏 / 右栏宽度可拖**（`HSplitView`）：三栏里最该由用户决定的就是「列表多宽、正文多宽」；
///     左栏的折叠与宽度归 `NavigationSplitView`（`L-184` ①「左栏可折叠」）。
///     中栏那三档宽度的**取值与出处**见 `listPaneMinWidth` / `listPaneIdealWidth` / `listPaneMaxWidth`
///     （片 `N2-LW` · `T-20261008-025`：人类主人「左栏整体太宽了」指的是**这一栏**，整列收到改前的 ≤60%）。
struct NotesAreaView: View {

    @EnvironmentObject private var appState: AppState

    /// 展开态那一枚输入框的焦点（浮出来就把键盘交给它 —— `FR-NOTEUI-04`）。
    @FocusState private var noteSearchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            Group {
                // **两屏各是一套三栏**（队列 `L-100` 界面半第一片）：`FR-NOTE-36` 要「各自入口与列表」，
                // 所以待办不塞进笔记列表，而是同一副骨架下的另一屏。**两个 `HSplitView` 各写一遍**
                // 而不是在它内部 `switch`：`HSplitView` 的成员必须是它直接的子视图，
                // 套一层条件视图会把两栏挤成一栏（布局当场坏掉）。
                if appState.notesModule == .todos {
                    HSplitView {
                        TodoPaneView()
                            .frame(
                                minWidth: NotesAreaView.listPaneMinWidth,
                                idealWidth: NotesAreaView.listPaneIdealWidth,
                                maxWidth: NotesAreaView.listPaneMaxWidth
                            )
                        TodoRightPaneView()
                            .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    HSplitView {
                        NotesListView()
                            .frame(
                                minWidth: NotesAreaView.listPaneMinWidth,
                                idealWidth: NotesAreaView.listPaneIdealWidth,
                                maxWidth: NotesAreaView.listPaneMaxWidth
                            )
                        NotesEditorView()
                            .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            // **「点外部收起」那一条路**（`FR-NOTEUI-04` 判据 §三.1 ③）：搜索框浮出来之后，
            // 列表 / 正文这一块就是「框外」—— 在这里铺一层透明的收起点，点它就收起。
            // 只挂在**这一块**（不含顶栏那一行）：挂在顶栏上会把刚浮出来的框自己也盖住，
            // 那样「点图标 → 出框 → 打字」第一步就点不进去了。收起态下这一层不存在（`if` 为假）。
            .overlay {
                if appState.notesModule == .notes && appState.noteSearchRevealed {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { appState.collapseNoteSearch() }
                }
            }
        }
        .background(Theme.surface(.content))
        .accessibilityIdentifier("notes-area")
        // **单条删除的确认框**（人类主人令 `T-20261007-079` ②）：动作与顺序**由模型给**
        // （`NoteRemovalPrompt.confirmActions` 是唯一出处），标题 / 正文也由 `AppState` 两处生成
        // —— 界面只负责画。与容器删除确认（上一节）同一条形态：别自己硬写两枚按钮，规则一改
        // 就有两处不一致（`L-172` 那一课）。
        .confirmationDialog(
            appState.pendingNoteRemovalTitle ?? "",
            isPresented: Binding(
                get: { appState.pendingNoteRemoval != nil },
                // 按 ESC / 点框外 = 「取消」：只收掉请求，库一个字节不动。
                set: { presented in if !presented { appState.cancelNoteRemoval() } }
            ),
            titleVisibility: .visible,
            presenting: appState.pendingNoteRemoval
        ) { request in
            ForEach(request.actions, id: \.self) { action in
                Button(role: action == .cancel ? .cancel : .destructive) {
                    if action == .cancel {
                        appState.cancelNoteRemoval()
                    } else {
                        Task { await appState.confirmNoteRemoval() }
                    }
                } label: {
                    Text(L(action == .cancel ? .notesRemoveCancel : .notesDelete))
                }
                .help(L(action == .cancel ? .notesRemoveCancel : .notesDelete))
            }
        } message: { _ in
            if let message = appState.pendingNoteRemovalMessage { Text(message) }
        }
        // **检索走库**（队列 L-44）：搜索框里变一个字就重算一次。`.task(id:)` 在 id 变化时会取消
        // 上一次任务；`AppState.searchNotes()` 里还有一道「结果过期就丢」的守卫，打字比查库快
        // 也不会把旧结果盖上来。挂在**区根**（搜索框现在在顶栏，不在中栏）。
        .task(id: appState.notesQuery) {
            await appState.searchNotes()
        }
        // **导出 / 导入请求**（`FR-NTS-NOTE-EXPORT-001`）：命令只写请求，面板在这里弹 ——
        // 这一层有真窗口（`NSSavePanel` / `NSOpenPanel` 是模态的，命令那一层可能没有窗口）。
        .onChange(of: appState.notesArchiveRequest) { _, request in
            guard let request else { return }
            appState.notesArchiveRequest = nil
            switch request {
            case .export(let kind):
                appState.exportNotesPanel(kind)
            case .importPackage:
                appState.importNotesPanel()
            }
        }
        // **冲突留两版的面**（`FR-NTS-NOTE-SYNC-002`）：中栏那条门牌点开它。
        // 有没有冲突、有几条，只由 `AppState.syncConflicts` 一处决定（面自己不找状态文件）。
        .sheet(isPresented: $appState.isSyncConflictsPresented) {
            NotesSyncConflictsSheet()
                .environmentObject(appState)
        }
        // **回收站那一屏**（`FR-NTS-NOTE-TRASH-001`）：左栏那一条打开它。它是**独立一张面**，
        // 不是第四个 `NotesScope` —— 那一屏列的是已删条目的快照（含已清除的收据），不是活笔记。
        .sheet(isPresented: Binding(get: { appState.noteTrash.isPresented },
                                    set: { appState.noteTrash.isPresented = $0 })) {
            NotesTrashSheet()
                .environmentObject(appState)
        }
    }

    /// 顶栏 = **左区顶部操作行**（`T-20261007-004` 第三节第 1 / 2 条 · 人类主人 2026-10-07 07:0x 逐字）：
    /// 「**笔记和代办的增删查改的所有操作都应该是在左侧区域顶部，笔记和代办的切换才放最右侧**」。
    ///
    /// 一行三段（从左到右）：
    ///   ① **增删查改入口**（`crudEntries`：编辑 / 删除 —— 「增」本片之后只在**待办屏**这一行出现，
    ///      笔记屏的那一枚搬去了正文区顶部 title 区最左，`FR-NOTEUI-09`；紧跟着就是「查」= 搜索框与作用域）；
    ///   ② `Spacer`；
    ///   ③ **笔记 / 待办切换**（`moduleSwitch`，行末那**两枚图标**：笔记本 / 闹钟 —— `T-20261007-080`）。
    ///
    /// 三条刻意的口径：
    ///   · **切换在行末**，而这一行**只设左侧留白、不设右侧留白** ——「最右侧」才真的是最右侧。
    ///     判据①（切换控件右边缘 = 左区行右边缘 ±4 px）由 `TestsUISnapshot/NotesLayoutProbeTests.swift` 钉住；
    ///   · 「查」**不另发一枚按钮**：搜索那一格本身就是「查」的入口 —— 搜索只有一处（`L-44`），
    ///     再发一枚按钮就是第二个入口。`FR-NOTEUI-04` 之后这一格是**两态**的：
    ///     收起态 = 一枚放大镜图标、展开态 = 框子（见 `notesSearch`），**仍只有这一个入口**；
    ///   · 搜索那一档仍在**笔记屏**才出现（原口径一字未改）：待办的**本地检索**属 `FR-NOTE-37`，
    ///     它的口径还在契约半 ⇒ 这一屏不给一个搜不出东西的搜索框（`L-50` 同族）。
    ///
    /// **入口图标一簇的间距：一行只用一个值**（`FR-NOTEUI-21` · 派单 `T-20261010-166` §三.3 ·
    /// 人类主人 2026-10-10 原话逐字「**笔记左栏上面的增改删图标间距太大了，不够精致。**」）。
    ///
    /// 这一行里**所有**入口控件之间的水平间距都由这一个 `HStack(spacing:)` 给 ——
    /// 三枚增删查改入口（`crudEntries`）内部走的是**同一个** `Spacing.xs`，于是从「＋」到这一行里
    /// 最后一枚入口图标**逐个等距**（判据② 那条「间距方差 ≤ 1pt」量的就是它：
    /// 4 / 4 / … 的方差 = 0）。
    ///
    /// 改前这一处是 `Spacing.s`（8pt），而 `crudEntries` 内部是 `Spacing.xs`（4pt）——
    /// 同一个「入口图标行」里出现两个间距值：三枚之间 4pt、到紧接着的「查」那一格却跳到 8pt，
    /// 「等距」当场不成立（方差 4pt² > 1pt²）。收成一处之后这一行只剩一个间距值。
    ///
    /// 取值为什么是 `Spacing.xs` 而不是别的：它**已经是** `crudEntries` 内部那个值 ——
    /// 「等距」的可度量含义就是「同一行里没有第二个值」，所以不是重新选一个，而是**去掉多的那个**。
    ///
    /// **宽度收敛 ≈40%**（片 `N2-2`）：这一行里能吃宽度的三样各收一处 ——
    ///   ① 增删查改入口 **图标化**（`crudEntries`：156.5 → 92pt）；
    ///   ② 「作用域」由**分段条**改**下拉**（`notes-search-scope`：221 → 134pt，也把这一屏的分段条
    ///      从 4 收到 1，判据①）；
    ///   ③ 「查」的搜索框 `maxWidth` 320 → 200（这一行里唯一还能吃满宽度的控件；收窄它与前两样
    ///      是同一件事的三半 —— 判据④量的是**整个左区操作行**的宽度，改前 713.5pt / 改后 442pt（×0.62）。
    ///      成对读数的出处 = `TestsUISnapshot/NotesLayoutProbeTests.testN22ExploreMeasurableWidths`
    ///      （活宿主顶带上逐件量：改前 x=[8.0…721.5] / 改后 x=[8.0…450.0]，两端都是 `_FocusRingView`
    ///      与 `PlatformTextFieldAdaptor` 的实测矩形，不是按常量算出来的）。
    ///      ⚠ 间距由 `Spacing.s` 收到 `Spacing.xs`（`FR-NOTEUI-21`）之后这一行的宽度会再收一点
    ///      （`N2-2` 那几个成对读数是**当时**的事实，本条不改判它：判据量的是「≤60%」，收得更窄不违判）。
    private var topBar: some View {
        HStack(spacing: Spacing.xs) {
            crudEntries
            if appState.notesModule == .notes {
                notesSearch
            }
            Spacer(minLength: Spacing.s)
            moduleSwitch
        }
        .padding(.leading, Spacing.s)
        .padding(.vertical, Spacing.xs)
        .accessibilityIdentifier("notes-left-actions-row")
    }

    /// **「查」那一格 = 一枚图标 + 点出来的框子**（`FR-NOTEUI-04` · 人类主人 2026-10-10 原话逐字：
    /// 「**笔记搜索不要那么大一个框子，有个搜索图标就行，用户点击时再出现框子，跟工作区的搜索
    /// 保持相同设计语言。**」）。
    ///
    /// ## 两态（默认收起）
    ///   · **收起态**：只有一枚放大镜图标（`SearchRevealButton` —— 与左栏那三枚增改删入口
    ///     同一个 `ToolbarIconButton`、同一个 28×22 命中区、同样靠 `.help` 说出自己是谁）。
    ///     这一行上**不再有常驻输入框**吃宽度（`N2-2` 判据④里那一格 200pt 的宽度主项）；
    ///   · **展开态**：`SearchField { … }` 把框子浮出来 —— **壳是唯一呈现函数**
    ///     （`App/Views/SearchPresentation.swift`），与工作区标头那个框**是同一段代码**
    ///     （判据 §三.1 ④：同一呈现函数 / 同一图标形制）。作用域下拉跟着一起出现
    ///     （`L-97` ⑤：那枚开关只对检索那条路起作用，必须贴着搜索框，不然没人知道它在管谁）。
    ///
    /// ## 收起的三条路（判据 §三.1 ③）
    ///   · **ESC** —— `.onKeyPress(.escape)`，与工作区标头**同一个键盘语义**；
    ///   · **点外部** —— 展开期间在列表 / 正文那一块铺一层透明的收起点（见 `body` 里那个
    ///     `.overlay`），点它就收起；
    ///   · **框里那枚 ×** —— 看得见的入口，不靠猜。
    ///
    /// 三条都走 `AppState.collapseNoteSearch()`：**收框 + 清词**是同一处 —— 只收框不清词的话，
    /// 列表还按一个看不见的词过滤着（症状：界面上没有搜索框，列表却少几条）。
    @ViewBuilder
    private var notesSearch: some View {
        if appState.noteSearchRevealed {
            SearchField {
                TextField(L(.notesSearchPlaceholder), text: $appState.notesQuery)
                    .textFieldStyle(.plain)
                    .font(Theme.font(.caption))
                    .focused($noteSearchFocused)
                    .accessibilityIdentifier("notes-search-field")
                Button {
                    appState.collapseNoteSearch()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .imageScale(.small)
                        .foregroundStyle(Theme.text(.tertiary))
                }
                .buttonStyle(.plain)
                .help(L(.commonClose))
            }
            .frame(maxWidth: NotesAreaView.searchFieldMaxWidth)
            .onKeyPress(.escape) {
                appState.collapseNoteSearch()
                return .handled
            }
            // 浮出来就把键盘交给它（与「点一下就要能打字」同一条口径）。
            .onAppear { noteSearchFocused = true }
            Picker(L(.notesSearchScopeTitle), selection: $appState.notesSearchScope) {
                Text(L(.notesSearchScopeCurrent)).tag(NotesSearchScope.current)
                Text(L(.notesSearchScopeAll)).tag(NotesSearchScope.all)
            }
            // **作用域改下拉**（片 `N2-2`）：它答的是「这次搜哪儿」——一个**取值**，不是「看哪一屏」。
            // 与 SQL 编辑区工具条同一设计语言（那边一件分段条都没有，取值一律走下拉菜单）。
            // 逐处写明理由、保留的分段条另见 `moduleSwitch`。
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
            .help(L(.notesSearchScopeTitle))
            .accessibilityIdentifier("notes-search-scope")
        } else {
            // 「有个搜索图标就行」：收起态就是这一枚。
            SearchRevealButton(help: L(.notesSearchPlaceholder)) {
                appState.revealNoteSearch()
            }
            .accessibilityIdentifier("notes-search-toggle")
        }
    }

    /// **左区顶部的增删查改入口**（人类主人令 `T-20261007-004` 第三节第 1 条）。
    ///
    /// 形态 = **纯图标按钮 + 悬停提示**（片 `N2-2`「图标化 · 与 SQL 编辑区同一设计语言」）：
    /// 三枚都走 `App/Views/ToolbarIcon.swift` 的 `ToolbarIconButton` —— 就是 SQL 编辑区工具条
    /// 那一套（图标 + 固定 28 × 28 命中区 + `.help`），本文件不再自己画第二份。
    /// **本片之前**「增」是 `labelStyle(.titleAndIcon)`（图标 + 「新建」两个字）⇒ 这一簇量出来
    /// 156.5pt；改成纯图标之后是 92pt（**收敛 ≈41%**，判据④ 的成对读数量到的就是它）。
    /// 字被图标替掉，**去发现性不靠猜**：那一句提示（`L(.notesNew)` / `L(.commonEdit)` /
    /// `L(.notesDelete)`）一字未动，`accessibilityIdentifier` 也一字未动。
    ///
    /// 三枚都接**既有**的单一入口，不新开第二条写路：
    ///   · **增** = `NotesNewEntry`（`beginNewNote()` / `beginNewTodo()` —— 同一个词、同一枚按钮，
    ///     建什么由当前那一屏决定；**笔记屏**的那一枚住在正文区顶部 title 区最左，本行只在待办屏出现）；
    ///   · **改** = `edit(_:)`（笔记 = 多选集合里**唯一**那条；待办 = 编辑器里那条）；
    ///   · **删** = `deleteNote(id:)` / `deleteTodo(id:)`（逐条走既有的那一个删除入口）。
    /// 灰 / 亮的口径也一字未改（`.disabled(...)` 还挂在原来的判据属性上）。
    private var crudEntries: some View {
        HStack(spacing: Spacing.xs) {
            // **「增」只有一个落点、同一屏只出现一次**（片 `R3-T`）：
            //   · **笔记屏**的「新建」搬到了**正文区顶部 title 区的最左**（`FR-NOTEUI-09`：
            //     人类主人原话「左侧目前是空着，可以放那个新建/保存等按钮」）；
            //   · **待办屏**没有 title 区 ⇒ 它的「增」仍留在这一行里。
            // 两处是**同一个** `NotesNewEntry`（文案键与 `"notes-new"` 各只写一处，
            // `Tests/NotePresentationTests` 数着）—— 不是两个入口，是同一枚按钮的两个落点。
            if appState.notesModule == .todos {
                NotesNewEntry()
            }
            ToolbarIconButton(systemName: "pencil", help: L(.commonEdit)) {
                if let note = singleSelectedNote {
                    appState.edit(note)
                } else if let todo = editingTodo {
                    appState.edit(todo)
                }
            }
            .disabled(singleSelectedNote == nil && editingTodo == nil)
            .accessibilityIdentifier("notes-edit")
            ToolbarIconButton(systemName: "trash", help: L(.notesDelete)) {
                deleteSelection()
            }
            .disabled(!hasDeletableSelection)
            .accessibilityIdentifier("notes-delete")
        }
    }

    /// **「查」那一格的宽度上限**（片 `N2-2`）：改前是写死的 `320`，是左区操作行里唯一的宽度主项。
    /// 收窄到 200 是「操作栏宽度收敛 ≈40%」（判据④）里的一份 —— 它不吃满行宽之后，整条操作行
    /// 才收得下来（改前 713.5pt → 改后 442pt）。数字留在这里一处，免得两个地方各写一个。
    private static let searchFieldMaxWidth: CGFloat = 200

    // MARK: - 中栏（列表那一列）的三档宽度（片 `N2-LW` · 派单 `T-20261008-025`）

    /// **存放笔记列表的那一列**（＝三栏里的**中栏**；**不是**最左侧的笔记本导航栏）的三档宽度。
    ///
    /// 人类主人原话（2026-10-08 14:3x 逐字）：「**C，左栏整体太宽了。我这里说的左栏不是最左侧的
    /// 笔记本导航栏，是存放笔记列表的左侧，右侧就是笔记内容**」。
    /// 口径 = **整列的宽度**收到**改前的 ≤60%**（前门已裁定「行内控件变短」不算完成 —— 搜索框
    /// `320→200` / 行宽 `713.5→442pt` 那一族是**另一件事**，见上面 `searchFieldMaxWidth`）。
    ///
    /// ## 改前是三个裸数字，且**落地值 = `maxWidth`**（本机实测 · 记在案）
    ///
    /// 改前 `HSplitView` 里两处裸写 `minWidth: 220 · idealWidth: 300 · maxWidth: 520`。
    /// `TestsUISnapshot/NotesLayoutProbeTests.testNotesListColumnWidthShrunk` 在既有离屏宿主
    /// （`areaSize = 1100×700`）里量到：**中栏落地 520.0pt**（`HSplitView` 先按各半分，中栏那半
    /// 549.5pt 被 `maxWidth` 夹住 ⇒ 520），右栏 579.0pt，两列和 1099pt + 1pt 分隔线 = 1100pt。
    /// 也就是说：**这一列实际多宽由 `maxWidth` 定**（`minWidth` / `idealWidth` 只在窗口极小、
    /// 或用户拖动分栏时才起作用）。
    ///
    /// ## 取值（前门裁决 `T-20261009-001`：宽度判据取【真机真实窗口】⇒ 收到 **238pt**）
    ///
    /// 「现宽」有两个可读口径，本机都实测过（记在案）：
    ///   · **A 真机口径**（人类主人按整屏图判 · **本轮以它为准**）：自然打开的 1352pt 宽窗口下
    ///     旧包中栏落地 **397pt** ⇒ 改后须 **≤ 238pt**（`397 × 0.60 = 238.2`）；
    ///   · **B 离屏口径**（判据可复跑）：离屏宿主 `1100×700` 下中栏改前落地 **520pt**
    ///     ⇒ 改后须 **≤ 312pt**（`520 × 0.60 = 312`）。
    /// 前门裁定（`T-20261009-001` 最要紧条）：「**宽度判据取【真机真实窗口】⇒ 397→300=75.6%
    /// 未达 ≤60% ⇒ 需重做 N2-LW 到 ≤238pt**（允许工具条分 2 行，头部不许断词），
    /// **旧 520/300 只作离屏读数留档**」。
    ///
    ///   · `minWidth`   220 → **132**（×0.60 · 可读性保底，本次不再往下）；
    ///   · `idealWidth` 300 → `180` → **143**（`180` 是上一版按 520 口径收的值；本次 = `238 × 0.60`
    ///     取整，与 `maxWidth` 同步收敛）；
    ///   · `maxWidth`   520 → `300` → **238**（= A 口径 `397 × 0.60 = 238.2` 取整）。
    ///
    /// ## 238 档与头部重排是**同一步**（本片不拆 · 组长粒度说明）
    ///
    /// 只收常量、不重排中栏头部 ⇒ **复现 `a8454d8` 已登记的缺陷**：238 档下头部控件放不下
    /// （搜索占位被截断、`Notes` 断成 `Not`/`es` 两行、排序条被裁到栏外）。故本片的头部 =
    /// `NotesListView.listHeader` 的**固定两行**（第一行 标题+条数+「只看收藏」开关 / 第二行 排序条）
    /// ——「允许工具条分 2 行、头部不许断词」那一句的落地。
    ///
    /// 旧 300 档的真机证据图 = `.build/n2lw-shots/N2LW-final-after-300.png`（中栏 `589..1191px`
    /// = `301.0pt`）；离屏留档 = 上一版 `NotesLayoutProbeTests` 打印的 `改前 520.0pt → 改后 300.0pt`。
    ///
    /// ## 为什么三个数住在这里、不写死在两处调用点
    ///
    /// `NotesAreaView.body` 里**两屏各有一套三栏**（待办一屏 / 笔记一屏，`L-100` 界面半第一片），
    /// `HSplitView` 的成员不能在它外面套条件视图，所以那**两处**各写了一遍同一组数字 ——
    /// 一处改了另一处不改，「待办那屏的中栏还是老宽」不会有任何症状。提成常量 = 这个口径只剩一处。
    /// 位置与 `searchFieldMaxWidth` 同址（这个类型里的宽度旋钮都放在一起）。
    ///
    /// **不动的东西**（本次边界）：搜索框 `320→200`（`N2-2` 已定案，一字不改）、最左侧笔记本导航栏
    /// （人类主人明说不在本次范围）、整窗尺寸、`Core/**`、`HSplitView` 用户拖动宽度的持久化（不给它加）。
    private static let listPaneMinWidth: CGFloat = 132
    private static let listPaneIdealWidth: CGFloat = 143
    private static let listPaneMaxWidth: CGFloat = 238

    /// **行末两枚的图标**（人类主人令 `T-20261007-080` 逐字：**笔记本图标 + 闹钟图标**）。
    ///
    /// 「笔记本」优先用 `notebook`；系统没有这个符号就退 `book.closed`（该单允许，回执里说明）。
    /// 在**运行时**探一次而不是写死：写死之后在不带该符号的系统上会画出一个**空白格** ——
    /// 一个空的图标按钮正是「点不上 / 认不出」那一族，比换个能画出来的符号更糟。
    static let notesModuleSymbol: String =
        NSImage(systemSymbolName: "notebook", accessibilityDescription: nil) != nil ? "notebook" : "book.closed"

    /// **书架入口那一枚的符号**（`FR-NOTEUI-03` · 派单 `T-20261010-166` §三.2）：
    /// 与两级树里**每一行「架」**用的符号逐字相同（`NotesContainerTreeView` 里 `row(...)` 的
    /// `systemImage: "books.vertical"`）—— 入口与它打开的那一栏长得一样，认起来不必靠猜。
    /// 收成常量是为了「入口那一枚」与「它开的东西」只有一处符号来源（改一处两处跟着走）。
    static let shelfSymbol = "books.vertical"

    /// 「待办」那一枚 = 闹钟（`alarm`）。
    static let todosModuleSymbol = "alarm"

    /// **笔记 / 待办切换**（行末那**两枚图标**）。
    ///
    /// **为什么不再是分段条**（人类主人令 `T-20261007-080` · 原话逐字）：「**最右侧功能切换的图标，
    /// 很显然可以用一个笔记本图标和一个闹钟图标替代 2 个 button 控件**」—— 分段条就是「一组带字的
    /// button」，正是他要换掉的那件东西。改后：
    ///   · **位置不动**：仍在行末（判据① 右边缘贴齐左区行右边缘，钉的还是这两枚里**右侧那一枚**）；
    ///   · **形态**：两枚 `ToolbarIconButton`（与中列工具条 / SQL 编辑区工具条**同一个**它 ——
    ///     同尺寸 `28 × 28`、同 `.help` 语言，不新开第二套）；
    ///   · **悬停 tips**：`L(.notesTitle)` / `L(.notesModuleTodos)` ⇒ 逐字「笔记」/「待办」；
    ///   · **选中态**：`isSelected` 着色 + 极淡底（不写文字、不加标签）；
    ///   · **可发现性**不靠猜：辅助功能标签 = 同一句提示（探针按它挑控件，不靠遍历顺序）。
    /// 判据① 的入口随之从「找那一枚分段控件」改为「找这两枚按钮里右侧那一枚」—— 界面形态变了，
    /// 量它的入口必须跟着走（`T-20261007-080` 第二节已把新判据写死，不是本侧就地改口径）。
    private var moduleSwitch: some View {
        HStack(spacing: Spacing.xs) {
            moduleSwitchButton(for: .notes, systemName: NotesAreaView.notesModuleSymbol)
            moduleSwitchButton(for: .todos, systemName: NotesAreaView.todosModuleSymbol)
        }
    }

    /// 行末两枚里的一枚。标识符与辅助功能标签都由 `module` 派生（一处改、两处跟着走）。
    private func moduleSwitchButton(for module: NotesModule, systemName: String) -> some View {
        ToolbarIconButton(
            systemName: systemName,
            help: L(module.titleKey),
            isSelected: appState.notesModule == module
        ) {
            appState.setNotesModule(module)
        }
        .accessibilityIdentifier(module.switchAccessibilityIdentifier)
    }

    /// 「改」在笔记屏的目标：多选集合里**唯一**那条（多选时没有「一条」可改 ⇒ 灰着）。
    private var singleSelectedNote: Note? {
        guard appState.notesModule == .notes, appState.selectedNoteIDs.count == 1,
              let id = appState.selectedNoteIDs.first else { return nil }
        return appState.notes.first { $0.id == id }
    }

    /// 「改」在待办屏的目标：**右栏正在显示的那一条**（只读详情，或编辑器里那一条）。
    ///
    /// 片 `TD-LIST-1` 之后右栏有两态：点一行 ⇒ 只读详情（自己不带编辑入口）；显式编辑 ⇒ 编辑器。
    /// 这一枚就是「从详情进编辑」的那条路（行的右键「编辑」是另一条）—— 两态都从这一处读目标，
    /// 免得「详情那一屏上这枚按钮灰着、换到编辑器上才亮」这种半截行为。
    private var editingTodo: Todo? {
        guard appState.notesModule == .todos else { return nil }
        if let detail = appState.todoDetailTodo { return detail }
        guard let id = appState.todoEditingID else { return nil }
        return appState.todos.first { $0.id == id }
    }

    /// 「删」有没有目标：笔记 = 多选集合非空；待办 = 编辑器里那一条。
    private var hasDeletableSelection: Bool {
        switch appState.notesModule {
        case .notes: return !appState.selectedNoteIDs.isEmpty
        case .todos: return appState.todoEditingID != nil
        }
    }

    /// 删当前能删的。**不再直接调 `deleteNote` / `deleteTodo`**（人类主人令 `T-20261007-079` ②：
    /// 「delete 时连个确认都就直接删了」= 数据风险）—— 改成**先挂一个确认请求**，界面弹确认框，
    /// 只有确认那一步（`AppState.confirmNoteRemoval()`）才落库。判据：点删除后**条目数不变**，
    /// 直到确认（`TestsUISnapshot/NotesLayoutProbeTests.swift`）。
    private func deleteSelection() {
        appState.requestNoteRemoval()
    }
}

/// **待办那一屏的左栏**（队列 `L-100` 界面半第一片）。
///
/// 只有一行「全部待办」：**分组与筛选**（今天 / 本周 / 已过期 / 无截止）与**三档排序**属
/// `FR-NOTE-37`，它们的口径在**契约半**（契约层所有者 `bluewhale`，派单 `T-20261004-002` 在办）
/// ⇒ 契约落笔前本侧**不自行发明一套分组**。如实登记：这一栏现在只回答「有没有这一屏、一共几条」。
struct TodoNavigationView: View {

    @EnvironmentObject private var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Spacing.xs) {
                Image(systemName: "checklist")
                    .font(Theme.font(.caption))
                    .frame(width: 14)
                    .help(L(.todoAll))
                Text(L(.todoAll))
                    .font(Theme.font(.body))
                    .lineLimit(1)
                Spacer(minLength: Spacing.xs)
                // 条数与清单里两段之和**不是两处判断**：这里数的就是那一屏的分区入口。
                Text("\(appState.todos.count)")
                    .font(Theme.font(.caption))
                    .foregroundStyle(Theme.text(.secondary))
            }
            .padding(.vertical, Spacing.hair)
            .padding(.horizontal, Spacing.s)
            .contentShape(Rectangle())
            .background(Theme.surface(.panel))
            .accessibilityIdentifier("todos-scope-all")
            Spacer()
        }
        .accessibilityIdentifier("todos-navigation")
    }
}

/// **待办清单**（队列 `L-100` 界面半第一片 · `FR-NOTE-36`；组织与检索界面半补三条切换器）：中栏。
///
/// 四条口径：
///  ① **一屏全由 Core 算**（`appState.todoBoard` = `TodoQuery.board`：筛 → 排 → 分区 → 归堆）——
///     视图不自己 `filter` / `sorted`，也不自己决定「空态说哪一句」（`appState.todoEmptyKind`）；
///  ② **排序 / 筛选 / 分组是界面状态**（住 `AppState`，`TodoQueryBar` 是唯一入口）：切档不写库、
///     不重读库 —— 清单与日历看的是同一份任务（`FR-NOTE-39`）；
///  ③ **已完成默认折叠**（`FR-NOTE-36` 原文）：默认值由 Core 给（`isCollapsedByDefault`），
///     折叠状态是界面状态（住 `AppState`）；
///  ④ **行的渲染只有一处**（`TodoSectionListView` / `TodoGroupListView` 都用 `TodoRowView` 与
///     `TodoRegionHeader`）—— 日历那一屏的「当天任务」用的也是同一个它。
struct TodoListView: View {

    @EnvironmentObject private var appState: AppState

    var body: some View {
        let board = appState.todoBoard
        return VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                Text(L(.notesModuleTodos))
                    .font(Theme.font(.title))
                // 条数 = **这一屏上有几条**（当前档位的条数，不是库里总数 —— 两者在筛选中会不同）。
                Text("\(board.total)")
                    .font(Theme.font(.caption))
                    .foregroundStyle(Theme.text(.secondary))
                Spacer(minLength: Spacing.xs)
            }
            .padding(.horizontal, Spacing.s)
            // 组织与检索：筛选 / 排序 / 分组（三条切换器；档位空间全来自 Core）
            TodoQueryBar()
            // **删除可撤销**（`FR-NTS-TODO-LIST-002` 判据③）：刚删掉一条时这里出现一行，
            // 撤销把**同一条**（同 id、同全部字段）原样写回；按钮只在真有一次删除时出现。
            if let undo = appState.todoUndoRemoval {
                HStack(spacing: Spacing.xs) {
                    Image(systemName: "trash")
                        .font(Theme.font(.caption))
                        .foregroundStyle(Theme.text(.secondary))
                    Text(TodoPresentation.title(undo.todo) ?? L(.notesUntitled))
                        .font(Theme.font(.caption))
                        .foregroundStyle(Theme.text(.secondary))
                        .lineLimit(1)
                    Spacer(minLength: Spacing.xs)
                    // 图标 + 提示（`T-20261013-042` 的图标令）：一枚动作按钮不带文字，
                    // 名字交给悬停提示与无障碍标签。
                    Button {
                        Task { await appState.undoLastTodoRemoval() }
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                    }
                    .buttonStyle(.plain)
                    .help(L(.todoUndoRemoval))
                    .accessibilityLabel(Text(L(.todoUndoRemoval)))
                    .accessibilityIdentifier("todo-undo-removal")
                }
                .padding(.horizontal, Spacing.s)
                .accessibilityIdentifier("todo-undo-strip")
            }
            Divider()
            if board.total == 0 {
                // 空态两句不同的话：「一条都没有」与「这一档没有」—— 判定在 Core（`todoEmptyKind`）。
                Text(L(appState.todoEmptyKind.key))
                    .font(Theme.font(.caption))
                    .foregroundStyle(Theme.text(.secondary))
                    .padding(Spacing.s)
                Spacer()
            } else if board.groupBy == .none {
                // 不分组那一档 = 界面半第一片的同形（两段、段头带折叠开关）。
                // 段头 + 行 → `TodoSectionListView`（日历那一屏的「当天任务」用的是**同一个**它，
                // 免得同一行有两个渲染版本：一处改了、另一处忘改）。
                TodoSectionListView(sections: board.sections)
            } else {
                // 分组那一档：一组一个 `Section`（组内两区的段头变成行 —— 见 `TodoGroupListView`）。
                TodoGroupListView(board: board)
            }
        }
        .padding(.vertical, Spacing.s)
        .accessibilityIdentifier("todos-list-pane")
        .scrollContentBackground(.hidden)
        .background(Theme.surface(.sidebar))
    }

    // 段头与行 → `TodoSectionListView` / `TodoRegionHeader` / `TodoRowView`（本文件下方那一段的**唯一**渲染处）。
}

/// **待办那一屏的右栏**（片 `TD-LIST-1` · 派单 `T-20261009-026` 的 A6）：两态只在这里分。
///
/// ① 右栏正在显示某一条（点清单里的一行 ⇒ 只读详情）⇒ `TodoDetailView`；
/// ② 否则（编辑态 / 新建态）⇒ `TodoEditorView`（原来的那一屏，一字未改）。
///
/// 为什么抽成一个**具名的件**、而不是在 `NotesAreaView` 里就地写一个 `if`：
///   · **两态互斥的口径只有一处**（`appState.todoDetailTodo`：在编辑 / 没选 / 那条已不在库里 ⇒ 都不给详情）。
///     判据写在两处就会出现「右栏画着详情、另一边以为在编辑」这种半截态；
///   · **它可以被单独渲染**：待办那一屏整块在 `swift test` 宿主里进不去（切面要拉起通知中心，
///     见 `TestsUISnapshot/TodoCalendarEntriesProbeTests.swift` 头注释），抽出来才拍得到
///     「点了某一行之后，右栏长什么样」—— 判据④那两张图拍的就是这一件。
struct TodoRightPaneView: View {

    @EnvironmentObject private var appState: AppState

    var body: some View {
        if let todo = appState.todoDetailTodo {
            TodoDetailView(todo: todo)
        } else {
            TodoEditorView()
        }
    }
}

/// 详情「截止」那一行的**时间形状**（片 `TD-DUE` · 派单 `T-20261009-042` ④）。
///
/// 口径 = **与安卓同形**：安卓详情那一格是 `todo.dueAt?.let { TimeText.dueText(it) } ?: 「无截止」`
/// （`DoyahNotes/platform/android/app/src/main/java/studio/doyah/notes/android/ui/TodoDetailDialog.kt`），
/// 而 `TimeText.dueText`（同目录 `TimeText.kt`）= **两位月 - 两位日 + 24 小时制分钟**（例 `10-09 09:00`）。
///
/// 为什么成形落在界面层这一件、而不是 Core：
///  · 安卓侧**同一件事也在界面层**（共享层只给「月 / 日」「当日分钟」这类日历算术，拼成
///    `MM-DD HH:mm` 那一句在 `TimeText` 里）—— 本侧照同一条分工：`dueAt` → 这一行文本只在界面层
///    这一处，Core 不为它新增文案面；
///  · **分带词那一套不动**：清单行 / 分组仍走 `TodoQuery.band(...).key`（分带的唯一出处）。
///
/// 数字形状**不走本地化**：固定 `en_US_POSIX` 的 `MM-dd HH:mm` —— Swift 的 `dd` 是**月内第几天**
/// （与安卓 `pad(day)` 同一个数；`HH` = 24 小时制），与安卓侧那句「全数字，无需本地化」同一条口径，
/// 免得某些区域设置把数字换成别的字形。时区 / 日历仍取本机（与安卓 `TimeZone.getDefault()` 同口径）。
/// 无截止仍回语言表里既有的「无截止」键（**不新造文案**）。
enum TodoDueText {

    /// 形状（与安卓 `TimeText.dueText` 同一个形状；判据拿它当读数，见 `TestsUISnapshot/TodoDetailSearchProbeTests.swift`）。
    static let format = "MM-dd HH:mm"

    /// 固定形状的成形器（唯一的 `DateFormatter` 实例 —— 与 `EgressLogSheet` 那一枚同一条写法）。
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        return formatter
    }()

    /// 有截止 ⇒ `MM-DD HH:mm`（例 `10-09 09:00`）；无截止 ⇒ 语言表里既有那一句。
    static func text(_ dueAt: Date?) -> String {
        guard let dueAt else { return L(.todoDueNone) }
        return formatter.string(from: dueAt)
    }
}

/// **待办只读详情**（片 `TD-LIST-1` · 派单 `T-20261009-026` 的 A6）：点清单里的一行 ⇒ 右栏出这一屏。
///
/// 四条口径：
///  ① **只读 ≠ 编辑**：这一屏**一个编辑控件都没有** —— 没有标题输入框、没有「有截止时间」那枚开关、
///     没有保存与删除（判据：渲染这一屏时取到的文案里**不许出现**编辑器那几句，见探针 甲）。
///     要改走**两条既有入口**：行的右键「编辑」，或左区顶部那枚「编辑」（都进 `TodoEditorView`）；
///  ② **取值来源**：截止那一句走 `TodoDueText.text`（片 `TD-DUE` · 派单 `T-20261009-042` ④：
///     与安卓同形的**具体时刻** `MM-DD HH:mm`，例 `10-09 09:00`；无截止回语言表里既有的那一句），
///     逾期那枚色走 `TodoDue.isOverdue` —— 本视图不比 `Date`、不自己算「还剩几天」。
///     **分带词那一套只服务清单行 / 分组**（`TodoQuery.band` 仍是分带的唯一出处，一字未动）；
///  ③ **标签是用户数据**（照原样画），其余句子只在语言表里（`L(...)`）；
///  ④ **「备注」这一格**（片 `TD-NOTE` · 派单 `T-20261009-042` ②）：`Todo` 模型有 `note`（`Core/Todo.swift`）
///     之后才画它 —— **空串不画**（`L-50` 那一课：画不出来的东西不要画成空态，读者会以为是自己没填）；
///     有备注才出一块**纯文本**（照原样，允换行，不截断）。**只读**：改备注走「编辑」那条既有入口
///     （`TodoEditorView`），这一屏仍然一个可编辑控件都没有。
struct TodoDetailView: View {

    let todo: Todo

    @EnvironmentObject private var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            title
            Divider()
            row(
                L(.todoDueLabel),
                value: TodoDueText.text(todo.dueAt),
                tone: TodoDue.isOverdue(todo, window: appState.todoWindow)
                    ? Theme.status(.danger)
                    : Theme.text(.primary),
                id: "todo-detail-due"
            )
            row(
                L(.todoPriorityLabel),
                value: L(todo.priority.key),
                tone: todo.priority == .high ? Theme.status(.warning) : Theme.text(.primary),
                id: "todo-detail-priority"
            )
            // **重复规则**（`FR-NTS-TODO-LIST-001` 判据①的第四个字段）：不重复**不画这一行**
            // （`L-50` 那一课：画不出来的东西不要画成空态）；句子由 `TodoRepeatPresentation` 一处出。
            if let repeatText = TodoRepeatPresentation.summary(
                todo.repeatRule, language: LocalizationManager.shared.effectiveLanguage
            ) {
                row(L(.todoRepeatLabel), value: repeatText, tone: Theme.text(.primary), id: "todo-detail-repeat")
            }
            if !todo.tags.isEmpty { tags }
            if !todo.note.isEmpty { note }
            taskLinks
            Spacer(minLength: 0)
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.surface(.content))
        .accessibilityIdentifier("todo-detail")
    }

    /// 标题那一行：完成态只有一枚**只读**的记（点它什么也不会发生 —— 完成 / 重开只有清单行上那一枚）。
    private var title: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            Image(systemName: todo.done ? "checkmark.circle.fill" : "circle")
                .font(Theme.font(.body))
                .foregroundStyle(todo.done ? Theme.status(.success) : Theme.text(.secondary))
                .help(L(todo.done ? .todoSectionCompleted : .todoSectionOpen))
            Text(TodoPresentation.title(todo) ?? L(.notesUntitled))
                .font(Theme.font(.title))
                .lineLimit(2)
                .accessibilityIdentifier("todo-detail-title")
            Spacer(minLength: Spacing.xs)
        }
    }

    /// 一栏读数：左边是**轴名**（语言表里那句），右边是 Core 给的值（带已经由调用方定好的色）。
    private func row(_ label: String, value: String, tone: Color, id: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            Text(label)
                .font(Theme.font(.caption))
                .foregroundStyle(Theme.text(.secondary))
            Text(value)
                .font(Theme.font(.body))
                .foregroundStyle(tone)
            Spacer(minLength: 0)
        }
        .accessibilityIdentifier(id)
    }

    /// **关联**（`FR-NTS-TODO-LINK-001` 判据②③④的**任务侧**）：一行「记成笔记」入口 +
    /// 每条链接一行（方向词 + 快照标题 + 打开对方 / 撤销转化）。
    ///
    /// 对方（笔记）已被删 ⇒ 那一行仍画，写「来源已删除」并把「打开对方」灰掉（判据④）；
    /// 视图不自己判，全部读 `TodoLinkReading`。
    private var taskLinks: some View {
        let readings = appState.linkReadings(forTodo: todo.id)
        return VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.xs) {
                Image(systemName: "link")
                    .font(Theme.font(.caption))
                    .foregroundStyle(Theme.text(.secondary))
                Text(L(.todoLinkSectionTitle))
                    .font(Theme.font(.caption))
                    .foregroundStyle(Theme.text(.secondary))
                Spacer(minLength: Spacing.xs)
                Button {
                    Task { await appState.createNoteFromTodo(todo) }
                } label: {
                    Image(systemName: "note.text")
                        .font(Theme.font(.caption))
                }
                .buttonStyle(.plain)
                .help(L(.todoLinkCreateNote))
                .accessibilityLabel(Text(L(.todoLinkCreateNote)))
                .accessibilityIdentifier("todo-link-create-note")
            }
            ForEach(readings, id: \.linkID) { reading in
                HStack(spacing: Spacing.xs) {
                    Text(L(reading.originKey))
                        .font(Theme.font(.caption))
                        .foregroundStyle(Theme.text(.secondary))
                    Text(reading.counterpartTitle.isEmpty ? L(.notesUntitled) : reading.counterpartTitle)
                        .font(Theme.font(.caption))
                        .lineLimit(1)
                    if reading.counterpartMissing {
                        Text(L(.todoLinkSourceDeleted))
                            .font(Theme.font(.caption))
                            .foregroundStyle(Theme.status(.danger))
                    }
                    Spacer(minLength: Spacing.xs)
                    // 两个出口也都是**图标按钮**（名字交给 `help` 与读屏标签，判据 C/F）。
                    Button { appState.openLinkedCounterpart(reading) } label: {
                        Image(systemName: "arrow.up.forward.square")
                            .font(Theme.font(.caption))
                    }
                    .buttonStyle(.plain)
                    .disabled(reading.counterpartMissing)
                    .help(L(.todoLinkOpen))
                    .accessibilityLabel(Text(L(.todoLinkOpen)))
                    Button {
                        Task { await appState.undoConversion(linkID: reading.linkID) }
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .font(Theme.font(.caption))
                    }
                    .buttonStyle(.plain)
                    .help(L(.todoLinkUndo))
                    .accessibilityLabel(Text(L(.todoLinkUndo)))
                }
                .accessibilityIdentifier("todo-link-row-\(reading.linkID.uuidString)")
            }
        }
        .accessibilityIdentifier("todo-detail-links")
    }

    /// 标签那一行：标签本身是**用户数据**，照原样显示（不翻译、不排序 —— 顺序是用户给的那个顺序）。
    private var tags: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            Image(systemName: "tag")
                .font(Theme.font(.caption))
                .foregroundStyle(Theme.text(.secondary))
            Text(todo.tags.joined(separator: " "))
                .font(Theme.font(.body))
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .accessibilityIdentifier("todo-detail-tags")
    }

    /// 备注那一块（片 `TD-NOTE`）：轴名走语言表（`todoNoteLabel`），正文是**用户数据**照原样画
    /// （纯文本、允换行 —— 不翻译、不截断、不做 Markdown 渲染；契约明写它不会富文本那套）。
    private var note: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(L(.todoNoteLabel))
                .font(Theme.font(.caption))
                .foregroundStyle(Theme.text(.secondary))
            Text(todo.note)
                .font(Theme.font(.body))
                .foregroundStyle(Theme.text(.primary))
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("todo-detail-note")
    }
}

/// **待办详情 / 编辑器**（队列 `L-100` 界面半第一片）：右栏。
///
/// 与笔记编辑器同一条形状（`L-50`）：**「保存」的灰着与 `AppState.saveTodoFromEditor()` 的守卫
/// 读同一句**（`todoEditorHasContent`，唯一出处）。
/// 「有截止时间」那枚开关就是**清截止的显式动作**（关掉 ⇒ `dueAt` 写 `nil`）；
/// 完成态**不在这里**（它只有 `setDone` 一条写路 —— 编辑标题不许把已完成改回未完成）。
struct TodoEditorView: View {

    @EnvironmentObject private var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            // **顶部编辑工具条**（片 `N2-3b`）：与笔记编辑器同一条位置关系 —— 动作住在编辑面**之上**，
            // 底部不再有任何动作行（人类主人令 `T-20261007-004` 第 4 条：「保存进工具条」「不许放底部」）。
            // 待办这一屏没有「预览态」，所以这一行**恒在**（笔记面那边只在 `.edit` 出现）。
            editorToolbar
            Divider()
            TextField(L(.todoTitlePlaceholder), text: appState.bindingTodoEditorTitle)
                .textFieldStyle(.roundedBorder)
            Toggle(isOn: appState.bindingTodoEditorHasDue) {
                Image(systemName: "calendar.badge.clock")
                    .font(Theme.font(.caption))
            }
            .help(L(.todoHasDueLabel))
            .accessibilityLabel(Text(L(.todoHasDueLabel)))
            .accessibilityIdentifier("todo-has-due")
            if appState.todoEditorHasDue {
                DatePicker(
                    L(.todoDueLabel),
                    selection: appState.bindingTodoEditorDueAt,
                    displayedComponents: [.date, .hourAndMinute]
                )
                .datePickerStyle(.compact)
                .accessibilityIdentifier("todo-due-picker")
            }
            Picker(L(.todoPriorityLabel), selection: appState.bindingTodoEditorPriority) {
                ForEach(TodoPriority.allCases, id: \.self) { priority in
                    Text(L(priority.key)).tag(priority)
                }
            }
            // **重复规则**（`FR-NTS-TODO-LIST-001` 判据①的第四个字段）：档位与归一全在 Core，
            // 这里只画三件事 —— 档位下拉 / 间隔（次数 + 单位）/ 每周勾哪几天。
            repeatEditor
            // **四档优先级 = 取值 ⇒ 下拉**（片 `N2-2` 判据①：NotesPanel 的分段条 4 → 1）。
            // 同一屏的「保存 / 删除」两枚是**动作**（不是取值）⇒ 优先级那种「四档取值」用下拉。
            // （当时两枚都带文字，且 `NotesEditorSaveProbeTests` 有一条按文字排版校准的像素判据，
            // 本片不动它们。**片 `TODO-SV`** 之后「保存」那一枚已改成纯图标 + 悬停 tips（片
            // `N2-SV` 在笔记面的同一条口径）；「删除」不动 —— 这一句的判据只对「取值 ⇒ 下拉」生效。）
            .pickerStyle(.menu)
            .help(L(.todoPriorityLabel))
            .accessibilityIdentifier("todo-priority")
            TextField(L(.notesTagsPlaceholder), text: appState.bindingTodoEditorTags)
                .textFieldStyle(.roundedBorder)
                .font(Theme.font(.caption))
            // 「备注」这一格（片 `TD-NOTE` · 派单 `T-20261009-042` ②）：契约把备注定为**纯文本、允换行**
            // ⇒ 用**多行编辑面**（`TextEditor`）而不是单行 `TextField`（单行输入会把换行吃掉）。
            // 编辑面的底色 / 字色仍走**唯一写法** `.editorSurface()`（契约 §3.31 · 队列 `L-142` 甲2）——
            // 自己写底色正是内测甲2「同一个窗口两种底」的老毛病。空串 = 没有备注（与标题同口径）。
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(L(.todoNoteLabel))
                    .font(Theme.font(.caption))
                    .foregroundStyle(Theme.text(.secondary))
                TextEditor(text: appState.bindingTodoEditorNote)
                    .font(Theme.font(.body))
                    .editorSurface()
                    .frame(height: 120)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color(nsColor: .separatorColor))
                    )
                    .accessibilityIdentifier("todo-note")
            }
            // 「提醒」那一区（队列 `L-100` 落法 ④ 的界面入口半）：**只对已经在库里的任务画**
            // （新建态还没有 id，`reminder` 表的两个归属列都是外键 —— 挂不到一条还没落库的任务上；
            // 画一枚按不动的按钮就是 `L-50` 那一课）。
            if let id = appState.todoEditingID,
               let todo = appState.todos.first(where: { $0.id == id }) {
                TodoReminderSection(todo: todo)
            }
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.surface(.content))
        .accessibilityIdentifier("todo-editor")
    }

    /// **重复规则那一格**（`FR-NTS-TODO-LIST-001` 判据①；概设 §15.11「本体四字段齐备」）。
    ///
    /// 三条口径：
    ///  ① **档位空间来自 Core**（`TodoRepeatMode.allCases`）：界面不自己列「有哪几档」；
    ///  ② 选完的值**已经是归一后的**（`AppState.setTodoEditorRepeatMode` 取 `TodoRepeat.defaultValue`），
    ///     视图不回算「每 1 天是不是该显示成每天」；
    ///  ③ 「每周几天」用 `Menu` 里的勾选项而不是一排文字按钮：那是**取值**不是动作，
    ///     且菜单项保留文字是既有口径（`FR-EXEC-13` 只管工具条上的动作按钮）。
    @ViewBuilder
    private var repeatEditor: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Picker(
                L(.todoRepeatLabel),
                selection: Binding(
                    get: { appState.todoEditorRepeatMode },
                    set: { appState.setTodoEditorRepeatMode($0) }
                )
            ) {
                ForEach(TodoRepeatMode.allCases, id: \.self) { mode in
                    Text(L(mode.key)).tag(mode)
                }
            }
            .pickerStyle(.menu)
            .help(L(.todoRepeatLabel))
            .accessibilityIdentifier("todo-repeat-mode")
            if let rule = appState.todoEditorRepeat {
                switch rule.rule {
                case .interval:
                    HStack(spacing: Spacing.xs) {
                        Stepper(
                            value: Binding(
                                get: { appState.todoEditorRepeat?.intervalCount ?? 1 },
                                set: { appState.setTodoEditorRepeatCount($0) }
                            ),
                            in: 1...30
                        ) {
                            Text("\(L(.todoRepeatIntervalCount)) \(rule.intervalCount)")
                                .font(Theme.font(.caption))
                        }
                        .accessibilityIdentifier("todo-repeat-count")
                        Picker(
                            L(.todoRepeatIntervalUnit),
                            selection: Binding(
                                get: { appState.todoEditorRepeat?.intervalUnit ?? .day },
                                set: { appState.setTodoEditorRepeatUnit($0) }
                            )
                        ) {
                            Text(L(.todoRepeatEveryDayUnit)).tag(ReminderUnit.day)
                            Text(L(.todoRepeatEveryWeekUnit)).tag(ReminderUnit.week)
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .accessibilityIdentifier("todo-repeat-unit")
                        Spacer(minLength: 0)
                    }
                case .weekly:
                    Menu {
                        ForEach(1...7, id: \.self) { day in
                            Button {
                                appState.toggleTodoEditorRepeatWeekday(day)
                            } label: {
                                if rule.weekdays.contains(day) {
                                    Label(L(TodoRepeat.weekdayKey(day)), systemImage: "checkmark")
                                } else {
                                    Text(L(TodoRepeat.weekdayKey(day)))
                                }
                            }
                        }
                    } label: {
                        Text(
                            (TodoRepeatPresentation.summary(rule, language: LocalizationManager.shared.effectiveLanguage)
                                ?? L(.todoRepeatPickDays))
                        )
                        .font(Theme.font(.caption))
                    }
                    .menuStyle(.borderlessButton)
                    .help(L(.todoRepeatPickDays))
                    .accessibilityIdentifier("todo-repeat-weekdays")
                case .once:
                    EmptyView()
                }
            }
        }
        .accessibilityIdentifier("todo-repeat-editor")
    }

    /// **顶部编辑工具条**（片 `N2-3b` 的「工具条行」）：保存 / 删除。
    ///
    /// 本片之前这两枚压在编辑器**最后一行**；人类主人令 `T-20261007-004` 第 4 条要的是
    /// 「**保存进工具条**（参考 SQL 界面）」「**不许放底部**」—— 所以整行搬到 `TodoEditorView`
    /// 的第一行（与 `QueryToolbar` 同一个位置关系），底部不再有第二处动作入口。
    /// 两枚按钮的形态、文案、灰 / 亮判据（`todoEditorHasContent`）、`accessibilityIdentifier`
    /// **一字未改**（片 `N2-3b` 那一轮的口径；**片 `TODO-SV` 之后「保存」那一枚的形态改了** ——
    /// 图标 + 标题 ⇒ 纯图标 + 悬停 tips，见下面 `editorToolbar` 里那一行注释；「删除」仍是
    /// 带文字的动作按钮）。
    private var editorToolbar: some View {
        HStack(spacing: Spacing.s) {
            // **纯图标**（片 `TODO-SV` · 派单 `T-20261009-038`）：原先这里是「图标 + 标题」两个字
            // 的那种 `Label`（旧形态逐字见片 `N2-SV` 在笔记面的同一处），即工具条上的一枚
            // **文字按钮**；口径 = `NFR-UI-01` / `FR-EXEC-13` / 台账第 27 条「工具·操作类控件
            // 一律『图标 + 悬停 tips』，禁文字按钮」⇒ 改成**纯图标**，名字只由下面那一句
            // 悬停提示给（读语言表的 `notesSave`；入口注册 `NSInitialToolTipDelay = 150` ⇒ 即时），
            // 与**笔记面**那一枚（片 `N2-SV`）同形、同一套设计语言。
            // **位置、动作、灰 / 亮判据、`accessibilityIdentifier`、快捷键一字未动。**
            Button {
                Task { await appState.saveTodoFromEditor() }
            } label: {
                Image(systemName: "square.and.arrow.down")
            }
            .help(L(.notesSave))
            .keyboardShortcut(.defaultAction)
            .disabled(!appState.todoEditorHasContent)
            .accessibilityIdentifier("todo-save")
            // 「删除」只在这一条**已经在库里**时才画（新建态没有可删的东西 —— 画一枚按不动的按钮
            // 就是 `L-50` 那一课）。
            if appState.todoEditingID != nil {
                Button(role: .destructive) {
                    // **先确认再删**（人类主人令 `T-20261007-079` ②）：这里只挂请求，确认框那一头
                    // 才是 `deleteTodo`。判据同「点删除后条目数不变」。
                    appState.requestNoteRemoval()
                } label: {
                    // **纯图标**（片 `D166⑤` · `FR-NOTEUI-15`「保存键＝纯图标 + 悬停 tips」的**窗口级**收口）：
                    // 原先这里是 `Label { Text(L(.todoDelete)) } + .labelStyle(.titleAndIcon)`
                    // —— 工具条上**第二枚文字按钮**（「保存」那一枚已由片 `TODO-SV` 改掉，这一枚当时没跟）。
                    // 口径 = `NFR-UI-01` / `FR-EXEC-13` / 台账第 27 条「工具·操作类控件一律『图标 + 悬停 tips』，
                    // 禁文字按钮」 ⇒ 改成**纯图标**，名字只由下面那一句 `.help(L(.todoDelete))` 给
                    // （与「保存」那一枚**同形**、同一套设计语言）。
                    // **位置、动作、`role: .destructive`、`accessibilityIdentifier` 一字未动。**
                    Image(systemName: "trash")
                }
                .help(L(.todoDelete))
                .accessibilityIdentifier("todo-delete")
            }
            Spacer(minLength: Spacing.s)
        }
        .padding(.horizontal, Spacing.s)
        .padding(.vertical, Spacing.xs)
        .background(Theme.surface(.panel))
        .accessibilityIdentifier("todo-editor-toolbar")
    }
}

/// **「提醒」那一区**（队列 `L-100` 落法 ④ 的界面入口半）：一键挂提醒 / 移除。
///
/// 三条纪律：
///  ① **唯一合成处是 Core** —— 这一区读 `appState.todoReminderEntry(for:)`（← `ReminderEntry.make`）；
///     视图不自己比档位、不自己算「提前 1 小时是哪一刻」，也不自己决定空态说哪一句；
///  ② **只对已经在库里的任务画**（由 `TodoEditorView` 把住：新建态没有 id，挂不上）；
///  ③ **没有截止时间 ⇒ 按钮灰着 + 一句为什么**（`ReminderAttachment` 给的那句话），
///     而不是点了没反应 —— `L-50` 那一课。
struct TodoReminderSection: View {

    let todo: Todo

    @EnvironmentObject private var appState: AppState

    var body: some View {
        let entry = appState.todoReminderEntry(for: todo)
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.xs) {
                Image(systemName: entry.hasReminder ? "bell.fill" : "bell")
                    .font(Theme.font(.caption))
                    .help(L(.reminderSection))
                Text(L(.reminderSection))
                    .font(Theme.font(.caption))
                Spacer(minLength: Spacing.xs)
            }
            // 档位空间来自 Core（`entry.presets` = `ReminderPreset.allCases`）——
            // 视图不自己列一遍四档（漏一档就是「选了没反应」）。
            Picker(
                L(.reminderSection),
                selection: Binding(
                    get: { entry.preset },
                    set: { appState.setTodoReminderPreset($0) }
                )
            ) {
                ForEach(entry.presets, id: \.self) { preset in
                    Text(L(preset.key)).tag(preset)
                }
            }
            .pickerStyle(.menu)
            .help(L(.reminderSection))
            .accessibilityIdentifier("todo-reminder-preset")
            if let spec = entry.spec {
                // 已经挂着：把那条规则照实说一遍（含「下次 …」与排不排那一句）——
                // 句子全由 Core 出，视图只画（不二次加工，否则同一句话会有两个版本）。
                if let summary = ReminderPresentation.summary(
                    spec, language: LocalizationManager.shared.effectiveLanguage
                ) {
                    Text(summary)
                        .font(Theme.font(.caption))
                        .foregroundStyle(Theme.text(.secondary))
                }
                if let next = ReminderPresentation.nextText(
                    entry.plan, language: LocalizationManager.shared.effectiveLanguage
                ) {
                    Text(next)
                        .font(Theme.font(.caption))
                        .foregroundStyle(Theme.text(.secondary))
                }
                if let key = entry.decision.reasonKey {
                    Text(L(key))
                        .font(Theme.font(.caption))
                        .foregroundStyle(Theme.status(.warning))
                }
            } else if let key = entry.attachment.reasonKey {
                // 还没挂上：说清**为什么现在挂不了**（没有截止时间 / 提前量算不出日期）。
                Text(L(key))
                    .font(Theme.font(.caption))
                    .foregroundStyle(Theme.text(.secondary))
            }
            HStack(spacing: Spacing.s) {
                Button {
                    Task { await appState.attachReminder(to: todo) }
                } label: {
                    // **纯图标**（片 `D166⑤` · `FR-NOTEUI-15` 的**窗口级**收口）：原先这里是
                    // `Label { Text(L(.reminderAttach)) } + .labelStyle(.titleAndIcon)` —— 同一屏上的
                    // 第二处文字按钮。口径同上（`NFR-UI-01` / 台账第 27 条：图标 + 悬停 tips）；
                    // 名字只由下面那一句 `.help(L(.reminderAttach))` 给。
                    // **动作、灰 / 亮判据、`accessibilityIdentifier` 一字未动。**
                    Image(systemName: "bell")
                }
                .help(L(.reminderAttach))
                .disabled(!entry.canAttach)
                .accessibilityIdentifier("todo-reminder-attach")
                if entry.hasReminder {
                    Button(role: .destructive) {
                        Task { await appState.removeReminder(from: todo) }
                    } label: {
                        // **纯图标**（同上）：这是本屏第三处文字按钮，一并按同一套设计语言收掉；
                        // 名字走 `.help(L(.reminderRemove))`。
                        Image(systemName: "bell.slash")
                    }
                    .help(L(.reminderRemove))
                    .accessibilityIdentifier("todo-reminder-remove")
                }
                Spacer(minLength: Spacing.xs)
            }
        }
        .padding(Spacing.s)
        .background(Theme.surface(.panel))
        .accessibilityIdentifier("todo-reminder-section")
    }
}

/// **当前事件上的修饰键**（队列 `L-97` 界面半第五片）：Core 不认识 AppKit，这道桥住在视图这侧。
/// 只认两个 —— ⌘（切换）与 ⇧（连选）；⌥ / ⌃ **不参与**，免得把别的快捷键按成多选。
/// 为什么读「当前事件」而不是挂两个手势：普通手势与修饰手势会**同时**触发（⌘ 点既加选、
/// 又在编辑器里换了一条），多选就成了一个用不成的功能。
private extension NoteSelectionModifiers {
    static var currentEvent: NoteSelectionModifiers {
        let flags = NSEvent.modifierFlags
        var modifiers: NoteSelectionModifiers = []
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        return modifiers
    }
}

// MARK: - 行末两枚切换图标的探针标识

// 不是 `private`：探针（`TestsUISnapshot/NotesLayoutProbeTests.swift`）要按这个标识挑控件 ——
// 口径与同文件其它 `accessibilityIdentifier` 一致（标识是**机器入口**，不是给人看的文案）。
extension NotesModule {
    /// 探针用来**挑控件**的标识（人类主人令 `T-20261007-080` 判据②）。
    ///
    /// 与 `titleKey` 同一个道理：由枚举派生 ⇒ 新增一档时这里**编译不过**，不会出现
    /// 「新加了一面但探针还在量旧的」那种静默错位。标识不是文案（不进语言表、探针不看它给人看）。
    var switchAccessibilityIdentifier: String {
        switch self {
        case .notes: return "notes-module-notes"
        case .todos: return "notes-module-todos"
        }
    }
}

/// **同步冲突面**（`FR-NTS-NOTE-SYNC-002` ①②③④）—— 两版并排，三个出口都由人按。
///
/// 为什么这三个出口里没有「自动合并」：能力书 5.1.9 已把段落级并集 / CRDT 划在这条需求之外，
/// 本条只做**记录级 LWW + 留两版**。于是冲突的处置权在人手里：
///   · 「以我这版为准」= 把被覆盖的那一版写成这条笔记的**新版本**（`rev` 抬到两版之上，
///     记一版历史 ⇒ 版本历史里可回退），并销掉这条副本；
///   · 「另存为新笔记」= 判负版原样变成一条独立笔记（来源标 `conflictCopy`，不碰原笔记）；
///   · 「就以现在这版为准」= 副本销账，库里这一版一个字不动。
///
/// 两条刻意的口径：
///   · **两版都标来源设备与时间**（判据②）：`winner` 那一版在旧状态文件里没有记录 ⇒ 如实写「来源不明」，
///     不拿本机名顶上去（那会让人以为是自己那台覆盖的）；
///   · **判负版是墓碑时不给恢复入口**（`canRestoreLosingVersion`）：一条删除记录没有正文可看，
///     给个亮着的按钮点了没反应比灰着更糟。
struct NotesSyncConflictsSheet: View {

    @EnvironmentObject private var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack {
                Text(L(.notesSyncConflictSheetTitle))
                    .font(Theme.font(.title))
                Spacer()
                ToolbarIconButton(systemName: "xmark", help: L(ContainerEditPrompt.cancelKey)) {
                    appState.isSyncConflictsPresented = false
                }
                .accessibilityIdentifier("notes-sync-conflicts-close")
            }
            if appState.syncConflicts.isEmpty {
                Text(L(.notesSyncConflictEmpty))
                    .font(Theme.font(.caption))
                    .foregroundStyle(Theme.text(.secondary))
                Spacer()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.l) {
                        ForEach(Array(appState.syncConflicts.enumerated()), id: \.offset) { index, copy in
                            conflictRow(copy, index: index)
                            if index < appState.syncConflicts.count - 1 { Divider() }
                        }
                    }
                }
            }
        }
        .padding(Spacing.l)
        .frame(minWidth: 640, minHeight: 420)
        .accessibilityIdentifier("notes-sync-conflicts-panel")
        // 面板自己再读一次状态文件：从笔记面点进来时可能刚同步完，`AppState` 那一份是旧的。
        .onAppear { appState.refreshSyncConflicts() }
    }

    @ViewBuilder
    private func conflictRow(_ copy: CloudConflictCopy, index: Int) -> some View {
        let presentation = SyncConflictResolver.presentation(of: copy, untitledFallback: L(.notesUntitled))
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(presentation.title)
                .font(Theme.font(.body))
                .lineLimit(1)
                .accessibilityIdentifier("notes-sync-conflict-title-\(index)")
            versionLine(
                L(.notesSyncConflictWinnerVersion),
                stamp: presentation.winner,
                fallbackRev: presentation.winnerRev
            )
            versionLine(
                L(.notesSyncConflictLosingVersion),
                stamp: presentation.losing,
                fallbackRev: nil
            )
            // 判据① 的「可打开」：落败版正文原样摆在下面（超高就在这一格里滚，不撑破面板）。
            if presentation.canRestoreLosingVersion {
                ScrollView {
                    Text(presentation.losingText)
                        .font(Theme.font(.body))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 120)
                .padding(Spacing.xs)
                .background(Theme.surface(.content))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            HStack(spacing: Spacing.xs) {
                ToolbarIconButton(systemName: "arrow.uturn.backward", help: L(.notesSyncConflictKeepLosing)) {
                    Task { await appState.keepConflictLosingVersion(copy) }
                }
                .disabled(!presentation.canRestoreLosingVersion)
                .accessibilityIdentifier("notes-sync-conflict-keep-\(index)")
                ToolbarIconButton(systemName: "square.and.arrow.down.on.square", help: L(.notesSyncConflictSaveAsNote)) {
                    Task { await appState.saveConflictCopyAsNote(copy) }
                }
                .disabled(!presentation.canRestoreLosingVersion)
                .accessibilityIdentifier("notes-sync-conflict-save-as-\(index)")
                Spacer(minLength: Spacing.s)
                ToolbarIconButton(systemName: "checkmark", help: L(.notesSyncConflictKeepCurrent)) {
                    appState.dismissConflictCopy(copy)
                }
                .accessibilityIdentifier("notes-sync-conflict-keep-current-\(index)")
            }
        }
    }

    /// 判据② 的读数行：**版本号 · 来源设备 · 时刻**三样都写出来。
    /// 胜者那一版在旧状态文件里只有 `rev`（`winner` 解不出来）⇒ 用「来源不明」那一句如实交代。
    @ViewBuilder
    private func versionLine(_ label: String, stamp: SyncVersionStamp?, fallbackRev: Int?) -> some View {
        HStack(spacing: Spacing.xs) {
            Text(label)
                .font(Theme.font(.caption))
                .foregroundStyle(Theme.text(.secondary))
            if let stamp {
                Text(L(
                    .notesSyncConflictVersionLine,
                    stamp.rev,
                    deviceLabel(stamp),
                    NotesVersionHistoryView.timeText(stamp.updatedAt)
                ))
                .font(Theme.font(.caption))
                .foregroundStyle(Theme.text(.secondary))
            } else {
                Text(L(.notesSyncConflictVersionLineUnknown, fallbackRev ?? 0))
                    .font(Theme.font(.caption))
                    .foregroundStyle(Theme.text(.secondary))
            }
        }
    }

    /// 判据② 的「来源设备」那一格：知道就写设备名，不知道就如实写「来源不明」（不拿本机名顶上去）。
    ///
    /// 为什么收成一个 `-> String` 的小函数：语言表的实参门禁
    /// （`Scripts/check-format-arguments.py`）认得出「有显式返回标注的函数」，认不出行内三元；
    /// 写成三元就得往形状台账里塞一条类型不明的例外，而这里本来是**确定的 String**。
    private func deviceLabel(_ stamp: SyncVersionStamp) -> String {
        guard let device = stamp.deviceId, !device.isEmpty else {
            return L(.notesSyncConflictDeviceUnknown)
        }
        return device
    }
}

/// **回收站那一屏**（`FR-NTS-NOTE-TRASH-001` ①②③ · 契约 §15.9）。
///
/// 三条口径（都写在面上，不靠文档补充）：
///   ① **上限可见** = 顶部那一行「用了几格 / 一共几格 / 保留几天」（读数来自 `NoteTrashSummary.limits`，
///      界面不自己算）；到期与超容量的**自动清除**在打开这一屏时已经跑过一次（`NoteTrashStore.open`），
///      清了几条会在状态行报出来；
///   ② **恢复** = 每条一枚按钮；已彻底清除的只剩收据，按钮不出现（不画一个按不动的出口）；
///   ③ **彻底清除** = 先挂确认（`pendingNotePurgeID`），确认框写清「不可恢复 + 挂着几个附件」，
///      人按了才落库 —— 这一屏自己不写任何东西，全部经 `AppState`。
struct NotesTrashSheet: View {

    @EnvironmentObject private var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack {
                Text(L(.notesTrash))
                    .font(Theme.font(.title))
                Spacer()
                ToolbarIconButton(systemName: "xmark", help: L(ContainerEditPrompt.cancelKey)) {
                    appState.noteTrash.close()
                }
                .accessibilityIdentifier("notes-trash-close")
            }
            let summary = appState.noteTrash.summary
            Text(
                L(
                    .notesTrashLimits,
                    summary.limits.used,
                    summary.limits.capacity,
                    summary.limits.retentionDays
                )
            )
            .font(Theme.font(.caption))
            .foregroundStyle(Theme.text(.secondary))
            .accessibilityIdentifier("notes-trash-limits")

            if summary.items.isEmpty {
                Text(L(.notesTrashEmpty))
                    .font(Theme.font(.caption))
                    .foregroundStyle(Theme.text(.secondary))
                    .accessibilityIdentifier("notes-trash-empty")
                Spacer()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.m) {
                        ForEach(summary.items, id: \.noteID) { entry in
                            row(entry, summary: summary)
                            if entry.noteID != summary.items.last?.noteID { Divider() }
                        }
                    }
                }
            }

            // **彻底清除的确认**（契约 §15.9「清除前有明确提示」）：标题 + 正文 + 两个出口。
            // 正文里的条数与附件数都由 `NoteTrash.purgePrompt` 算（界面不自己数）。
            if let title = appState.noteTrash.pendingPurgeTitle, let message = appState.noteTrash.pendingPurgeMessage {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(title)
                        .font(Theme.font(.body))
                    Text(message)
                        .font(Theme.font(.caption))
                        .foregroundStyle(Theme.text(.secondary))
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: Spacing.s) {
                        Button(L(ContainerEditPrompt.cancelKey), role: .cancel) {
                            appState.noteTrash.cancelPurge()
                        }
                        .accessibilityIdentifier("notes-trash-purge-cancel")
                        Button(L(.notesTrashPurge), role: .destructive) {
                            Task { await appState.noteTrash.confirmPurge() }
                        }
                        .accessibilityIdentifier("notes-trash-purge-confirm")
                    }
                }
                .padding(Spacing.s)
                .background(Theme.surface(.panel))
                .accessibilityIdentifier("notes-trash-purge-prompt")
            }
        }
        .padding(Spacing.l)
        .frame(minWidth: 560, minHeight: 380)
        .accessibilityIdentifier("notes-trash-panel")
    }

    @ViewBuilder
    private func row(_ entry: NoteTrashEntry, summary: NoteTrashSummary) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title.isEmpty ? L(.notesUntitled) : entry.title)
                    .font(Theme.font(.body))
                    .lineLimit(1)
                // 还剩几天：读数来自 Core（`daysLeft`），界面只说。到期那一条写「0 天」而不是藏起来。
                if let days = entry.daysLeft(policy: summary.policy, now: Date()) {
                    Text("\(days)")
                        .font(Theme.font(.caption))
                        .foregroundStyle(Theme.text(.secondary))
                }
            }
            Spacer(minLength: Spacing.s)
            if entry.isRecoverable {
                // 图标化（图标令 `T-20261013-042` 第 54/55 号站点）：回收站行内两枚动作
                // 各配一枚语义唯一的图标（恢复 = 回转箭头 / 永久删除 = 垃圾桶），
                // 悬停提示与无障碍标签同一句。删除仍有二次确认框（文字按钮）挡着。
                Button {
                    Task { await appState.noteTrash.restore(id: entry.noteID) }
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                }
                .help(L(.notesTrashRestore))
                .accessibilityLabel(L(.notesTrashRestore))
                .accessibilityIdentifier("notes-trash-restore-\(entry.noteID.uuidString)")
                Button {
                    appState.noteTrash.requestPurge(id: entry.noteID)
                } label: {
                    Image(systemName: "trash")
                }
                .help(L(.notesTrashPurge))
                .accessibilityLabel(L(.notesTrashPurge))
                .accessibilityIdentifier("notes-trash-purge-\(entry.noteID.uuidString)")
            }
        }
    }
}

import SwiftUI
import DoyahCore

/// 面板的一行（把两个来源统一成一种形状再画）。
///
/// 来源二选一：
/// · `update_tasks` 登记的业务步骤清单（**首选** —— 人类主人要的就是这个）；
/// · 没有登记时退回 `dispatch_subtasks` 派出去的子任务（也是业务目标）。
struct AgentTaskPanelItem: Identifiable, Equatable {

    enum State: Equatable {
        case pending, active, done, blocked, failed, partial, timedOut, skipped, waitingApproval
    }

    let id: String
    let title: String
    let state: State

    init(id: String, title: String, state: State) {
        self.id = id
        self.title = title
        self.state = state
    }

    /// `update_tasks` 的一步。
    init(item: AgentTaskItem) {
        self.id = item.id
        self.title = item.title
        switch item.status {
        case .pending: state = .pending
        case .active: state = .active
        case .done: state = .done
        case .blocked: state = .blocked
        }
    }

    /// 派出去的一路子任务。
    init(row: AgentSubtaskRow) {
        self.id = row.id
        self.title = row.goal.isEmpty ? row.id : row.goal
        switch row.status {
        case .running: state = .active
        case .completed: state = .done
        case .partial: state = .partial
        case .failed: state = .failed
        case .timedOut: state = .timedOut
        case .skipped: state = .skipped
        case .needsApproval: state = .waitingApproval
        }
    }
}

/// 输入框上方的「本次任务」面板 = **有业务含义的任务步骤清单**。
///
/// ## 它是什么、不是什么（2026-11-22 人类主人定盘）
///
/// 原话：「这个 task 的原意我是想在 Agent 具备子任务派发能力之后在这里统计**已拆解的任务清单**，
/// 现在变成了调用工具的 steps 清单，不是我要的功能了。」
///
/// 所以数据源只有一个：`AgentLoop.subtaskRows`（委派账里的子任务）。**工具步不进这块** ——
/// 工具步属于过程块的「Tool calls」，两回事。清单为空 ⇒ **整块不画**（没有拆解就没有这张表）。
///
/// ## 为什么单拎成一个视图（2026-11-04 真机事故的回归面）
///
/// 旧实现把行**直接摊进对话页的 `VStack`**：既没有高度上限、也没有内部滚动。
/// 跑满几百条之后这一块把对话区与输入框整体顶出可视区 —— 人类主人的原话是
/// 「点击了一下这个地方，界面全被执行步骤详单给撑爆了」。
///
/// ## 高度口径（2026-11-06 第二轮 + 2026-11-22 修正）
///
/// · **表头一行** + **收起态最多 `collapsedRows`（=2）行**；
/// · 收起态高度**按实际画出来的行数算**（1 条子任务就 1 行高，不是钉死的 2 行 ——
///   人类主人 2026-11-22：「原来最多显示 2 行，现在又搞成固定高度，下面一堆空白」）；
/// · **展开**才给全量，行体在 `ScrollView` 里、上限定死 `maxHeight`（168pt），多的内部滚。
struct AgentStepListPanel: View {

    /// 每行的**固定高度**（等宽一行）。行高是常量，所以「2 行」有确定的 pt 读数。
    static let rowHeight: CGFloat = Metrics.listRowHeight

    /// 表头那一行的高度（同样是一行等宽字）。
    static let headerHeight: CGFloat = Metrics.listRowHeight

    /// 收起态**最多**画几行（设计要求：最多 2 行）。
    static let collapsedRows = 2

    /// 展开时行体**最多**占的高度上限（约 12 行等宽行）。超过就在内部滚。
    static let maxHeight: CGFloat = 168

    /// 收起态行体在「画满 2 行」时的高度：2 行 + 行间那一格 `Spacing.hair`。
    static var collapsedRowsHeight: CGFloat {
        CGFloat(collapsedRows) * rowHeight + Spacing.hair
    }

    /// 收起态整块的**上限高度**（画满 2 行时就是实际高度）。
    static var collapsedHeight: CGFloat {
        headerHeight + Spacing.hair + collapsedRowsHeight + Spacing.s * 2
    }

    /// 展开态整块的高度上限：行体上限 + 表头 + 间距 + 内边距。
    static var expandedMaxHeight: CGFloat {
        headerHeight + Spacing.hair + maxHeight + Spacing.s * 2
    }

    /// 收起态**真正要画的行**：最多 `collapsedRows` 行（看最后两条）。
    private var collapsedContent: [AgentTaskPanelItem] {
        Array(items.suffix(Self.collapsedRows))
    }

    /// 收起态的**实际高度**：按画出来的行数算（0 行只有表头、1 行只占 1 行高）。
    private var collapsedContentHeight: CGFloat {
        let rows = CGFloat(collapsedContent.count)
        guard rows > 0 else { return Self.headerHeight + Spacing.s * 2 }
        return Self.headerHeight + Spacing.hair + rows * Self.rowHeight
            + max(0, rows - 1) * Spacing.hair + Spacing.s * 2
    }

    /// 清单（业务步骤优先，没登记才退回派出去的子任务）。空 ⇒ 整块不画。
    let items: [AgentTaskPanelItem]
    let isRunning: Bool
    let elapsedSeconds: Double?
    @Binding var expanded: Bool

    private static let font = Theme.font(.mono)

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.hair) {
                header
                if expanded {
                    expandedRows
                } else {
                    collapsedRowsView
                }
            }
            .padding(.horizontal, Spacing.m)
            .padding(.vertical, Spacing.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(maxHeight: expanded ? Self.expandedMaxHeight : collapsedContentHeight)
        }
    }

    // MARK: 表头（`▸ 本次任务 · 3 个子任务`）

    private var header: some View {
        Button {
            expanded.toggle()
        } label: {
            HStack(spacing: Spacing.s) {
                Text(expanded ? "▾" : "▸")
                    .font(Self.font)
                    .foregroundStyle(Theme.accentColor)
                Text(L(.agentChatSubtasksTitle, "\(items.count)"))
                    .font(Self.font)
                    .lineLimit(1)
                if let seconds = elapsedSeconds {
                    Text(L(.agentStatusElapsed, String(format: "%.1f", seconds)))
                        .font(Self.font)
                        .foregroundStyle(Theme.text(.secondary))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                // 收起态被截断 ⇒ 如实说还有几条没画（不静默吞掉）。
                if !expanded, items.count > Self.collapsedRows {
                    Text("+\(items.count - collapsedContent.count)")
                        .font(Self.font)
                        .foregroundStyle(Theme.text(.tertiary))
                        .lineLimit(1)
                }
            }
            .frame(height: Self.headerHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(expanded ? L(.agentChatCollapse) : L(.agentChatExpand))
    }

    // MARK: 收起态（**最多 2 行**，高度随实际条数）

    private var collapsedRowsView: some View {
        let shown = collapsedContent
        return VStack(alignment: .leading, spacing: Spacing.hair) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, task in
                row(task, isLast: index == shown.count - 1)
            }
        }
        .frame(height: max(0, CGFloat(shown.count) * Self.rowHeight
                             + max(0, CGFloat(shown.count) - 1) * Spacing.hair),
               alignment: .topLeading)
        .clipped()
    }

    // MARK: 展开态（**有上限 + 内部滚动**）

    private var expandedRows: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: Spacing.hair) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, task in
                    row(task, isLast: index == items.count - 1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // 命门：**这个上限**。去掉它，条数有多少这一块就长多高，把输入框顶出屏幕。
        .frame(maxHeight: Self.maxHeight)
    }

    private func row(_ task: AgentTaskPanelItem, isLast: Bool) -> some View {
        HStack(spacing: Spacing.s) {
            // 树轨：TUI 的 `├─` / `└─`
            Text(isLast ? "└─" : "├─")
                .font(Self.font)
                .foregroundStyle(Theme.text(.tertiary))
            Text(mark(for: task.state))
                .font(Self.font)
                .foregroundStyle(tint(for: task.state))
            // 一行就是一行：目标再长也只吃这一行的高度（超出截断，不换行长高）。
            Text(task.title.isEmpty ? task.id : task.title)
                .font(Self.font)
                .foregroundStyle(Theme.text(.secondary))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .padding(.leading, Spacing.m)
        .frame(height: Self.rowHeight)
    }

    /// 状态标记（文字，不用 SF Symbol —— §7.9.10 硬规则 ②：一律等宽）。
    private func mark(for state: AgentTaskPanelItem.State) -> String {
        switch state {
        case .pending: return "○"
        case .active: return "◐"
        case .done: return "✓"
        case .partial: return "~"
        case .failed: return "✗"
        case .blocked: return "!"
        case .timedOut: return "⏱"
        case .skipped: return "–"
        case .waitingApproval: return "!"
        }
    }

    private func tint(for state: AgentTaskPanelItem.State) -> Color {
        switch state {
        case .active, .waitingApproval: return Theme.accentColor
        case .done, .partial: return Theme.text(.secondary)
        case .failed, .timedOut, .blocked: return Theme.status(.warning)
        case .pending, .skipped: return Theme.text(.tertiary)
        }
    }
}

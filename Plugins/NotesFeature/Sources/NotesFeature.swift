import Combine
import Foundation
import DoyahCore

/// 宿主（`AppState`）要替笔记族做的事（**方向：笔记族 ⇒ 宿主**，只在需要宿主能力时回调）。
///
/// 与连接族 / 待办族 / 导出族 / 元数据族 / 查询族同一套手法：用协议而不是把 `AppState` 传进来 ——
/// 传具体类等于把宿主又焊死在插件里。这张表就是「这一族到底向宿主借了什么」的完整清单：
/// 活动栏与许可档位、编辑器装载的宿主那一半、回收站与待办联动、云同步触发、维护 / 诊断两族的
/// 落笔格、以及三格**刻意留在宿主**的共享状态（容器编辑 / 单条删除请求 / 笔记屏开关）。
///
/// 四条**刻意**的取舍（都是「跨 target 之后才知道疼」的地方）：
/// · `reportStatus` / `reportError` / `text` / `errorText` 四条**已经由 `AppState` 按
///   `ConnectionHost` 实现过一次**（`App/Features/Connection/AppState+Connection.swift`）——
///   协议里再声明同样的形状只会有这一份实现（两处各写一遍就是 `invalid redeclaration`）。
/// · **笔记的存储 / 索引 / 服务本来就在 `DoyahCore`**（`Plugins/Notes/Sources/` 编进 `DoyahCore`）——
///   这一族搬的只有**界面状态与界面操作**，库一律直接调 `NoteLibrary`，不借宿主转手。
/// · `loadEditorContent(_:)` / `edit(_:)` / `visibleNotes` / `runSearch(_:for:)` /
///   `applyPrivacy(id:_:confirmed:)` 这几条**仍在宿主**（`App/AppState.swift` 与
///   `App/Features/Workspace/AppState+Workspace.swift`）—— 它们要么读工作区/页签上下文，
///   要么是「装内容 + 读回权威源」这条宿主半边的入口；这一族**借用**它们，不复制。
/// · 维护族（`maintenance*`）、诊断族（`diagnosis*`）、容器编辑（`containerEdit*` /
///   `pendingContainerEdit`）、单条删除请求（`pendingNoteRemoval`）与笔记屏开关（`notesModule`）
///   **不是笔记界面独占**：维护 / 诊断面板、页签退出、待办族都会读写它们 ⇒ 留宿主，这一族只借读写。
@MainActor
public protocol NotesHost: AnyObject {

    // MARK: - 连接 / 许可 / 活动栏

    /// 当前选中的连接（诊断 / 维护计划落笔记时的目标串由它拼）。
    var selectedConnection: ConnectionConfig? { get }
    /// 活动栏上该出现的那几项（不含笔记的档位要**照实说**，不假装切过去）。
    var visibleActivityItems: [ActivityBarItem] { get }
    /// 切换活动栏视图（唯一入口要过许可证分档）。
    func selectActivityItem(_ item: ActivityBarItem)
    /// 当前档位是否含笔记。写笔记的入口都要先问这一句。
    var notesEnabled: Bool { get }

    // MARK: - 状态栏 / 错误条 / 文案（实现只有一处：ConnectionHost）

    func reportStatus(_ text: String)
    func reportError(_ text: String)
    /// 把错误翻成人话（口径在宿主的 `ErrorPresenter`）。
    func errorText(for error: Error) -> String
    /// 取一条本地化文案。**插件不许自己 `L(...)`**：语言表与 `LocalizationManager` 是宿主基础设施。
    func text(_ key: LKey, _ arguments: [CVarArg]) -> String
    /// 界面当前生效的语言（导出产物按「宿主语境优先」出文本，口径见 L-13）。
    var effectiveLanguage: AppLanguage { get }

    // MARK: - 备份日志 / 工作区监听（别的族的落点）

    /// 备份恢复面板的日志（导出族的落点；笔记备份面板也要往同一块日志上写）。
    var backupRestoreLog: [String] { get set }

    // MARK: - 编辑器（宿主那一半：装内容 / 选行 / 有内容判定）

    /// 把一条笔记装进编辑器的**内容**（不动模式）。
    func loadEditorContent(_ note: Note)
    /// 打开私密笔记时的二次验证口子（真机实现 `SystemNotePrivacyAuthorizer` 在宿主）。
    func notePrivacyAuthorizer() -> any NotePrivacyAuthorizing
    /// 「改」入口：装内容 + 进 `.edit`。
    func edit(_ note: Note)
    /// 标 / 撤私密的落库入口（宿主的 `applyPrivacy` 走 `NoteLibrary.setPrivate`）。
    func applyPrivacy(id: UUID, _ isPrivate: Bool, confirmed: Bool) async
    /// 界面上这一屏要显示的笔记（范围 + 排序 + 检索结果合成，口径在宿主 / Core）。
    var visibleNotes: [Note] { get }
    /// 写库用的正文权威源（编辑面那一棵 span 树；「编辑面不在场 / 过期」那两条口径在宿主）。
    func editorSpansForSave() -> [NoteSpan]
    /// 查一次库并把结果交给**唯一落地出口**（`settleNoteSearch`）。
    func runSearch(_ trimmed: String, for query: String) async

    // MARK: - 回收站 / 待办联动

    /// 重读回收站（撤销「删除」之后要在同一轮里翻面）。
    func reloadNoteTrash() async
    var todos: [Todo] { get }
    var todoEditingID: UUID? { get }
    func reloadTodos() async
    func reloadTodoLinks() async
    func reloadReminders() async
    func refreshReminderPermission() async
    func deleteTodo(id: UUID) async
    /// 读各条笔记的附件条数（删除确认框那句正文要它）。
    func loadAttachmentsForPendingRemoval() async

    // MARK: - 云同步（触发点归宿主：开关 / 会话 / 队列都在那边）

    func enqueueCloudSync(uid: String, operation: SyncOperation, family: SyncFamily) async
    func refreshSyncConflicts()
    /// 冲突副本销账（导出族 / 同步族的落点）。
    func resolveConflictCopy(_ copy: CloudConflictCopy, newRevision: Int?)
    /// 备份包版本过高的那句人话（口径在导出族）。
    func importVersionRefusedMessage(found: Int, supported: Int) -> String

    // MARK: - 维护 / 诊断（不是笔记独占：面板是它们的主人，笔记只写一句）

    var maintenanceReview: MaintenancePlanReview? { get }
    var maintenancePlanText: String { get }
    var maintenanceMessage: String? { get set }
    var diagnosisQuestion: String { get }
    var diagnosisReport: DiagnosisAdviceReport? { get }
    var diagnosisContext: DiagnosisContext { get }
    var diagnosisMessage: String? { get set }

    // MARK: - 留在宿主的共享状态（这一族只借读写）

    /// 容器编辑的输入框（元数据 / 树面板的共享状态，页签退出也改它）。
    var containerEditName: String { get set }
    var pendingContainerEdit: ContainerEditRequest? { get set }
    /// 单条删除的确认请求（待办族也写它）。
    var pendingNoteRemoval: NoteRemovalRequest? { get set }
    /// 笔记区里当前看哪一屏（待办族也读写）。
    var notesModule: NotesModule { get set }
}

/// **笔记族**（`DoyahNotesFeatureCore`）：抓取 / 编辑与草稿链 / 搜索 / 组织与拖拽 / 回收站入口 /
/// 隐私 / 版本 / 附件 / 导入导出。
///
/// 这一族原先长在 `AppState` 上（`extension AppState`，71 个函数 / 1,273 行；状态散在宿主类体
/// 七处 —— 列表面板、编辑器、附件、历史版本、私密门牌、落页偏好、诊断/维护的落笔格）。
/// 本片把它搬成**独立对象**：笔记界面独占的三十余格状态由它自己声明与持有，宿主只留一个引用 +
/// 一个 `NotesHost`，其余状态（容器编辑 / 单条删除请求 / 笔记屏开关 / 维护与诊断的落笔格）按协议借。
///
/// **与其它五族的不同**：笔记的**存储 / 索引 / 服务本来就在 `DoyahCore` 里**
/// （`Plugins/Notes/Sources/` 是 `DoyahCore` 的一部分）—— 所以这一族从不借「库」，
/// 只在需要宿主的界面上下文时回调。
///
/// 为什么搬它：它是这一仓里**状态最散、写点最多**的一族 —— 一次「切走即存」要同时改
/// 编辑器三格、保存状态、附件清单、列表、范围与多选集合。搬完之后「笔记这一族有哪些状态」
/// 就在本文件里，操作按「编辑器 / 检索 / 组织」三个文件分开。
@MainActor
public final class NotesFeature: ObservableObject {

    // MARK: - 宿主

    /// 宿主（弱引用：宿主持有本对象，本对象不许反过来持有宿主）。
    public weak var host: (any NotesHost)?

    /// 文案出口（装配时由宿主从 `textResolver` 挂进来，与 `host` 同一处赋值）。
    ///
    /// 为什么单独一格、而不是走 `host.text(...)`：自动保存那条路要取文案时不该为了
    /// 一句 `L(...)` 去 `await` 主线程隔离的宿主方法。宿主交进来的本来就是全局 `L(...)`
    /// （只读语言表、线程安全），原样跨线程可读即可 ⇒ `nonisolated(unsafe)`：装配期写一次、
    /// 运行期只读，不存在并发写。
    public nonisolated(unsafe) var textProvider: @Sendable (LKey, [CVarArg]) -> String = { _, _ in "" }

    /// 插件内的本地化入口：只把宿主那一个闭包包一层。
    ///
    /// 为什么保留 `L(...)` 这个形状：`Tests/LocalizationFormatArgumentTests` 按源码树认
    /// 「`.key` + 实参」的配对，换成 `provider(.key, [x])` 那种写法，判据一处也认不出，
    /// 占位符台账条目当场变「陈旧」—— 覆盖会悄悄少掉。
    ///
    /// 为什么不是 `private`：操作在**另外三个文件**的 extension 里（类型与操作分文件，
    /// 好让「状态在哪」一眼可见）—— `private` 只到本文件。
    nonisolated func L(_ key: LKey, _ arguments: CVarArg...) -> String {
        textProvider(key, arguments)
    }

    public init() {}

    // MARK: - 状态（唯一持有者：列表 / 导航 / 检索）

    /// 已加载的笔记（内存这一份是库的回读镜像；事实源始终是 `NoteLibrary`）。
    @Published public var notes: [Note] = []
    /// 搜索框里的那一个词（**唯一来源**：`.task(id: notesQuery)` 与落地判定都读它）。
    @Published public var notesQuery = ""
    /// 「查」那一格的展开态（`FR-NOTEUI-04`，默认收起）。
    @Published public var noteSearchRevealed = false
    /// 两级导航的树与归属（架 / 笔记本 + 每条笔记挂在谁名下）。
    @Published public var notesNavigation = NotesNavigation(
        directory: NotebookDirectory(shelves: [], notebooks: []),
        placements: []
    )
    /// 界面上「正在看哪一块」：全部 / 某个架 / 某个笔记本 / 某个标签 / 最近。
    @Published public var notesScope: NotesScope = .all

    /// **检索状态**（队列 L-44）：界面检索改走库以后，「这一屏的结果是怎么来的」必须有出处。
    ///
    /// 宿主原为 `internal(set)`；跨 target 之后写入面在插件里，宿主只做转发。
    @Published public var noteSearchState: NoteSearchState = .idle

    /// **上一次整理动作的撤销快照**（契约 §15.5「一步可撤销」）。
    @Published public var lastNoteOrganizeUndo: NoteOrganizeUndo?

    /// **浮动式书架的两态**（`FR-NOTEUI-02`/`-03`）：入口图标与覆盖层共用这一格。
    @Published public var notesShelfRevealed = false

    // MARK: - 状态（多选 / 拖拽）

    /// **多选集合**（队列 `L-97` 界面半第五片）：行上 ⌘ / ⇧ 点选出来的那一批。
    @Published public var selectedNoteIDs: Set<UUID> = []
    /// 范围选择的锚点（⇧ 点从哪儿起算）。**不进界面**：它只影响下一次 ⇧ 点。
    public var noteSelectionAnchor: UUID?

    // MARK: - 状态（编辑器）

    /// 三个编辑框（标题 / 正文 / 标签）：**任何一个变了都算「编辑器有改动」**（片 `N2-4`）。
    /// `didSet` 里只做两件事（见 `noteEditorTextChanged()`）：标脏 + 重排**停顿计时**。
    @Published public var noteEditorTitle = "" {
        didSet { noteEditorTextChanged() }
    }
    @Published public var noteEditorBody = "" {
        didSet { noteEditorTextChanged() }
    }
    /// **编辑器里那一份正文的权威源**（`spans` 是源，`body` = 它的单向投影）。
    /// 为什么它**没有** `didSet`：它从不单独变 —— 每一次都由编辑面同一批回调与
    /// `noteEditorBody` **一起**推上来（一处记两次就会多出一串重复的停顿计时）。
    @Published public var noteEditorSpans: [NoteSpan] = []
    @Published public var noteEditorTags = "" {
        didSet { noteEditorTextChanged() }
    }
    /// **当前是「预览」还是「改」**（四个入口改它，见 `NoteEditorMode` 头注释）。
    @Published public var editorMode: NoteEditorMode = .edit
    /// 正在编辑的那一条（`nil` = 新建态）。
    public var noteBeingEdited: UUID?
    /// 编辑器现在这一份的**保存状态**（工具条画它、状态栏说它、机器判据也读它）。
    @Published public var noteSaveState: NoteSaveState = .idle
    /// 编辑器里有没有**还没落库**的改动（`noteSaveState == .idle` ⇔ 没有）。
    public var noteEditorDirty = false
    /// 正在跑的计时 / 写库那一发（新一轮改动与「切走即存」都会把上一发收掉重排）。
    public var noteAutoSaveTask: Task<Void, Never>?
    /// 正在跑的「从库里读回正文权威源 spans」那一发（换一条笔记就收掉重排）。
    public var noteSpansLoadTask: Task<Void, Never>?
    /// 装内容进编辑器期间置真 —— 那三个 `didSet` 据此**不把「装进来的」当成「用户改的」**。
    public var isLoadingNoteEditor = false
    /// 刚落库、还没被 `reloadNotes()` 反映到 `notes` 里的那一份（**读旧列表的窗口期**）。
    public var pendingNoteSnapshot: NoteEditorSnapshot?
    /// 编辑面上这一条**现在是不是私密**（工具条那枚锁的形态读它）。
    @Published public var noteEditorIsPrivate = false

    // MARK: - 状态（附件）

    /// **当前这条笔记挂着的附件索引**（界面只画这份读数）。
    @Published public var noteAttachments: [NoteAttachment] = []
    /// 其中**文件已经不在了**的那些（判据②「附件缺失时明确提示」的读数面）。
    @Published public var missingNoteAttachments: [NoteAttachment] = []
    /// 删笔记之后**还留在盘上的附件清单**（判据③：另行确认才删文件）。
    @Published public var pendingAttachmentCleanup: [NoteAttachment] = []
    @Published public var isAttachmentCleanupPresented = false
    /// 正在跑的「读这条笔记的附件索引 + 文件在不在」那一发（换一条就收掉重排）。
    public var noteAttachmentLoadTask: Task<Void, Never>?
    /// 删笔记确认框里那句正文要带上的附件条数（按 id 分组）。
    @Published public var noteAttachmentsForDeletion: [UUID: [NoteAttachment]] = [:]

    // MARK: - 状态（历史版本 / 私密 / 落页）

    /// 当前编辑面那一条的历史版本（**最新在前**）。
    @Published public var noteVersions: [NoteVersionEntry] = []
    /// 「私密」那一栏的门牌（**无正文**）：列表里只显示标题，点开要二次验证。
    @Published public var notePrivateSummaries: [NoteDatabase.PrivateNoteSummary] = []
    /// 撤私密的二次确认（判据③：**不是默认动作**，要人按一次）。
    @Published public var isUnprivateConfirmPresented = false
    /// **冷启动落页偏好**（`FR-NTS-ALL-HOME-001` · 概设 §15.17【契约】）。
    /// 值为用户偏好：插件构造时读一次盘（= 一次冷启动），之后只由 `setNoteLandingPage` 改。
    @Published public var noteLandingPage: NoteLandingPage = NoteLandingPage.load()

    // MARK: - 状态（诊断 / 维护「存进笔记」的指回）

    /// 上一次「存进笔记」**没有重复存**、而是指回的那条已有笔记（队列 `L-134`）。
    /// 界面据此给一个「打开那条」的入口 —— 只有真的发生了「同指纹已存在」才有值。
    @Published public var reusedCapturedNote: Note?

    // MARK: - 计算属性

    /// 编辑面上有没有一条真笔记（工具条那两枚入口的灰亮判据）。
    public var noteEditorHasNote: Bool { noteBeingEdited != nil }

    /// 「编辑器里到底有没有可保存的内容」（队列 **L-50**，唯一出处）。
    public var noteEditorHasContent: Bool {
        !noteEditorTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !noteEditorBody.isEmpty
    }

    // MARK: - 宿主那几格的投影（读 / 写都落到宿主那一份，本对象不另存）

    var notesEnabled: Bool { host?.notesEnabled ?? false }
    var selectedConnection: ConnectionConfig? { host?.selectedConnection }
    var visibleActivityItems: [ActivityBarItem] { host?.visibleActivityItems ?? [] }
    var effectiveLanguage: AppLanguage { host?.effectiveLanguage ?? .simplifiedChinese }
    var visibleNotes: [Note] { host?.visibleNotes ?? [] }
    var todos: [Todo] { host?.todos ?? [] }
    var todoEditingID: UUID? { host?.todoEditingID }

    var notesModule: NotesModule {
        get { host?.notesModule ?? .notes }
        set { host?.notesModule = newValue }
    }

    var pendingNoteRemoval: NoteRemovalRequest? {
        get { host?.pendingNoteRemoval }
        set { host?.pendingNoteRemoval = newValue }
    }

    var containerEditName: String {
        get { host?.containerEditName ?? "" }
        set { host?.containerEditName = newValue }
    }

    var pendingContainerEdit: ContainerEditRequest? {
        get { host?.pendingContainerEdit }
        set { host?.pendingContainerEdit = newValue }
    }

    var maintenanceReview: MaintenancePlanReview? { host?.maintenanceReview }
    var maintenancePlanText: String { host?.maintenancePlanText ?? "" }
    var maintenanceMessage: String? {
        get { host?.maintenanceMessage }
        set { host?.maintenanceMessage = newValue }
    }

    var diagnosisQuestion: String { host?.diagnosisQuestion ?? "" }
    var diagnosisReport: DiagnosisAdviceReport? { host?.diagnosisReport }
    var diagnosisContext: DiagnosisContext {
        host?.diagnosisContext ?? DiagnosisContext(question: "", target: "", evidence: [])
    }
    var diagnosisMessage: String? {
        get { host?.diagnosisMessage }
        set { host?.diagnosisMessage = newValue }
    }

    var backupRestoreLog: [String] {
        get { host?.backupRestoreLog ?? [] }
        set { host?.backupRestoreLog = newValue }
    }

    // MARK: - 借宿主的出口（状态栏 / 错误条 / 活动栏 / 编辑器 / 回收站）

    func reportStatus(_ text: String) {
        host?.reportStatus(text)
    }

    /// 错误的「人话」：宿主那一份 `ErrorPresenter` 口径；宿主不在时退回原串（**不静默吞**）。
    func failureText(_ error: Error) -> String {
        host?.errorText(for: error) ?? error.localizedDescription
    }

    /// 报错走宿主那一条 seam（`errorMessage` 的 `didSet` 要把它记进页签日志）。
    func reportFailure(_ error: Error) {
        guard let host else { return }
        host.reportError(host.errorText(for: error))
    }

    func selectActivityItem(_ item: ActivityBarItem) {
        host?.selectActivityItem(item)
    }

    func loadEditorContent(_ note: Note) {
        host?.loadEditorContent(note)
    }

    func edit(_ note: Note) {
        host?.edit(note)
    }

    func applyPrivacy(id: UUID, _ isPrivate: Bool, confirmed: Bool) async {
        await host?.applyPrivacy(id: id, isPrivate, confirmed: confirmed)
    }

    func runSearch(_ trimmed: String, for query: String) async {
        await host?.runSearch(trimmed, for: query)
    }

    func editorSpansForSave() -> [NoteSpan] {
        host?.editorSpansForSave() ?? []
    }

    func reloadNoteTrash() async {
        await host?.reloadNoteTrash()
    }

    func reloadTodos() async {
        await host?.reloadTodos()
    }

    func reloadTodoLinks() async {
        await host?.reloadTodoLinks()
    }

    func reloadReminders() async {
        await host?.reloadReminders()
    }

    func refreshReminderPermission() async {
        await host?.refreshReminderPermission()
    }

    func deleteTodo(id: UUID) async {
        await host?.deleteTodo(id: id)
    }

    func loadAttachmentsForPendingRemoval() async {
        await host?.loadAttachmentsForPendingRemoval()
    }

    func enqueueCloudSync(uid: String, operation: SyncOperation, family: SyncFamily) async {
        await host?.enqueueCloudSync(uid: uid, operation: operation, family: family)
    }

    func refreshSyncConflicts() {
        host?.refreshSyncConflicts()
    }

    func resolveConflictCopy(_ copy: CloudConflictCopy, newRevision: Int? = nil) {
        host?.resolveConflictCopy(copy, newRevision: newRevision)
    }

    func importVersionRefusedMessage(found: Int, supported: Int) -> String {
        host?.importVersionRefusedMessage(found: found, supported: supported) ?? ""
    }

    // MARK: - 纯函数（同一条口径两处共用）

    /// span 树 → 落库那份 JSON（`NoteBody` 的编解码面 = 交换面，**不另起一套序列化**）。
    public static func encodedSpans(_ spans: [NoteSpan]) throws -> String {
        try NoteBodyCanonical.json(NoteBody(spans: spans))
    }

    /// 落库那份 JSON → span 树（读不回来 ⇒ `nil`：不猜、也不静默当成空树）。
    public static func decodedSpans(_ json: String) -> [NoteSpan]? {
        guard let body = try? JSONDecoder().decode(NoteBody.self, from: Data(json.utf8)) else { return nil }
        return body.spans
    }
}

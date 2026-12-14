// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "DoyahCore",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "DoyahCore",
            targets: ["DoyahCore"]
        )
    ],
    dependencies: [
        // 依赖一律**随仓库带走**（Vendor/，见 §8.2）：版本可复现、离线可构建，
        // 不因为上游发新版就把这个工程编不过。许可证随目录一起留档（都是 Apache-2.0）。
        .package(path: "Vendor/postgres-nio"),
        .package(path: "Vendor/mysql-nio"),
        // SQLite 的 vendored amalgamation（公有领域，见 Vendor/sqlite3/LICENSE.txt）。
        // 提供 `CSQLite3` 这个 clang 模块：三端共用**同一份** `sqlite3.c`，
        // 系统 `libsqlite3` / 第三方 Swift 封装都不用（理由写在下面 DoyahCore 的注释里）。
        // 台账在 `Scripts/vendored-sqlite.json`，门禁 `Scripts/check-vendored-sqlite.py`
        // 逐字节核对；行为另由 `Scripts/smoke-vendored-sqlite.sh` 现编现跑证据。
        .package(path: "Vendor/sqlite3"),
        // 许可校验要 Ed25519 签名（FR-LIC-01）：用 **swift-crypto** 而不是 Apple 的 CryptoKit ——
        // Core 要保持平台中立（同一个 Core 将来要给 Doyah Notes 的 Windows / 安卓 / 鸿蒙版复用）。
        // 它本来就在依赖树里（NIO SSL 用），这里只是**显式声明**，不新增依赖树。
        .package(url: "https://github.com/apple/swift-crypto.git", from: "4.0.0"),
    ],
    targets: [
        // SQLite 的 vendored C 目标（FR-PLUG-08 / Q23 拍板：桌面各端笔记存储统一到本地 SQLite）。
        //
        // 为什么是**编进产品的一份源码**、而不是系统库或第三方 Swift 封装：
        //   · 系统 `libsqlite3`（`import SQLite3`）版本随 OS 漂移，同一个构建在 macOS 14 与 26 上
        //     是两个不同的 SQLite —— 「三端完全一致」当场不成立，Windows / Linux 更是没有它；
        //   · GRDB 官方只支持 Apple + Linux，Windows 还是社区探索；SwiftData / Core Data 是 Apple 独占；
        //   · 而 amalgamation 是**公有领域**：随仓库带走源码、编译进口、随产品分发都不需要额外授权。
        // 编译宏在 `Vendor/sqlite3/Package.swift` 上（版本、来源、哈希见 `Vendor/sqlite3/PROVENANCE.md`），
        // 由 `Scripts/check-vendored-sqlite.py` 逐个钉住 —— 宏掉了不会有任何症状，只有行为悄悄变掉。
        .target(
            name: "DoyahCore",
            dependencies: [
                .product(name: "PostgresNIO", package: "postgres-nio"),
                .product(name: "MySQLNIO", package: "mysql-nio"),
                .product(name: "Crypto", package: "swift-crypto"),
                .product(name: "CSQLite3", package: "sqlite3")
            ],
            path: ".",
            // 插件面（概设 §7 P3，2026-10-13）：笔记的**自有逻辑**搬进 `Plugins/Notes/Sources/`
            // 后仍编进 `DoyahCore` 模块（同模块搬家 = 「移动 + 接口收口」，不重写、不引 import 面震荡）；
            // 需要宿主类型的三个视图在 `Plugins/Notes/Views/`，归 `DoyahStudioApp`（见下一个 target）。
            sources: ["Core", "Plugins/Notes/Sources"]
        ),
        // 平台适配层：只有这里可以 import 平台专属框架（Security / Darwin …）。
        // Core 不含任何平台依赖，这条边界由模块依赖关系强制，而不是靠自觉 ——
        // 见 Scripts/check-core-portability.py（静态闸门）与需求书 §0.8。
        .target(
            name: "DoyahPlatform",
            dependencies: ["DoyahCore"],
            path: "Platform/macOS"
        ),
        // 连接族（第一批真分层样板）：状态与操作都在插件里，宿主只留引用 + `ConnectionHost`。
        .target(
            name: "DoyahConnectionCore",
            dependencies: ["DoyahCore", "DoyahPlatform"],
            path: "Plugins/Connection/Sources"
        ),
        .target(
            name: "DoyahTodoCore",
            dependencies: ["DoyahCore", "DoyahPlatform"],
            path: "Plugins/Todos/Sources"
        ),
        // 导入导出族（第四批真分层）：状态与操作都在插件里，宿主只留引用 + 一组转发
        // + 一个 `ExportHost`。与连接族 / 待办族同形。
        .target(
            name: "DoyahExportCore",
            dependencies: ["DoyahCore", "DoyahPlatform"],
            path: "Plugins/Export/Sources"
        ),
        // 元数据族（第五批真分层）：对象树 / 表结构 / 导入 / 数据任务执行历史 / 整表整库导出 /
        // 页签从磁盘重载，状态与操作都在插件里，宿主只留引用 + 一组转发 + 一个 `MetadataHost`。
        // 这一族**原先一个 `@Published` 都没有**（状态散在宿主类体五处），搬完之后状态归属一眼可见。
        .target(
            name: "DoyahMetadataCore",
            dependencies: ["DoyahCore"],
            path: "Plugins/Metadata/Sources"
        ),
        // 查询族（第六批真分层）：执行 / 取消 / 语句拆分 / 结果流 / 历史 / 参数绑定，
        // 查询族独占的状态与操作都在插件里，宿主只留引用 + 一组转发 + 一个 `QueryHost`。
        // 这一族是热路径：一次执行要同时改页签六七格、写回执、写历史、重建记忆索引 ——
        // 搬完之后「这次执行动了哪些状态」就在 `QueryFeature` 那几个文件里。
        .target(
            name: "DoyahQueryCore",
            dependencies: ["DoyahCore"],
            path: "Plugins/Query/Sources"
        ),
        // 笔记族（第七批真分层）：抓取 / 编辑与草稿链 / 搜索 / 组织与拖拽 / 回收站入口 / 隐私 /
        // 版本 / 附件 / 导入导出。**与其它六族不同**：笔记的存储 / 索引 / 服务本来就在 `DoyahCore` 里
        // （`Plugins/Notes/Sources/` 是 `DoyahCore` 的一部分）—— 这一族搬的是**界面状态与界面操作**，
        // 所以只依赖 `DoyahCore`，一个库都不借宿主转手。
        .target(
            name: "DoyahNotesFeatureCore",
            dependencies: ["DoyahCore"],
            path: "Plugins/NotesFeature/Sources"
        ),
        // 工作区族（第八批真分层）：页签 / 编辑提交点 / 面板开合 / 事务命令 / 命令面板。
        // 工作区独占的状态（20 个面板开合开关 + 页签 / 选中 / 事务 / 下方面板）与 18 个操作
        // 都在插件里，宿主只留引用 + 一组转发 + 一个 `WorkspaceHost`。
        .target(
            name: "DoyahWorkspaceCore",
            dependencies: ["DoyahCore"],
            path: "Plugins/Workspace/Sources"
        ),
        // Agent 族（第九批 / 最后一族真分层）：端点多档 / 审批与审计 / IM 通道 / MCP / 运行时配置 /
        // 配额 / 插件目录 / 定时调度 / 对话记忆 / 整批撤回。这一族最大、最独立 —— 状态与 131 个操作
        // 都在插件里，宿主只留引用 + 一组转发 + 一个 `AgentHost`。依赖 `DoyahQueryCore` 只为一个
        // 共享类型：`PendingDataTaskRun`（审批通过之后数据任务那一侧的收尾按它交接）。
        .target(
            name: "DoyahAgentCore",
            dependencies: ["DoyahCore", "DoyahPlatform", "DoyahQueryCore"],
            path: "Plugins/Agent/Sources"
        ),
        .executableTarget(
            name: "DoyahCLI",
            // 为什么 CLI 也要平台模块：`agent im` 的 Secret 必须写进**和 App 同一条**
            // 钥匙串记录（`agent-im-qq`）—— 命令行写一处、界面读另一处，就会变成
            // 「CLI 说配了、面板说没配」。`DoyahPlatform` 目前只含 macOS 实现，
            // Linux 侧落地时需给出对应的凭据存储并在 CLI 里换这一处注入。
            dependencies: ["DoyahCore", "DoyahPlatform"],
            path: "CLI"
        ),
        // 许可签发工具（**发行方侧**，不进 .app 包）：keygen / issue / verify / inspect。
        // 为什么单列一个可执行目标：签发要用**私钥**，而私钥不该出现在任何会被分发的东西里 ——
        // 工具与 App 共用 Core 的 `License` 模型与签名实现，但**打包脚本只打 App**。
        .executableTarget(
            name: "doyah-license-tool",
            dependencies: ["DoyahCore"],
            path: "Tools/LicenseTool"
        ),
        // 让 SwiftPM 也能编译 App 源码（Xcode 工程之外的第二条验证路径）。
        // 打包成 .app 由 Scripts/build-app.sh 负责。
        .executableTarget(
            name: "DoyahStudioApp",
            dependencies: [
                "DoyahCore",
                "DoyahPlatform",
                // 连接族插件（第一批真分层）：宿主只通过 `ConnectionFeature` 取状态。
                "DoyahConnectionCore",
                "DoyahTodoCore",
                // 导入导出族插件（第四批真分层）：备份 / 导出 / 回执的状态与操作都在插件里。
                "DoyahExportCore",
                // 元数据族插件（第五批真分层）：对象树 / 表结构 / 导入 / 整表整库导出的状态与操作都在插件里。
                "DoyahMetadataCore",
                // 查询族插件（第六批真分层）：执行 / 取消 / 历史 / 参数绑定的状态与操作都在插件里
                // （`PendingExecution` / `PendingQueryParameters` 这类入参也在那个 target）。
                "DoyahQueryCore",
                // 笔记族插件（第七批真分层）：笔记界面独占的状态与操作都在插件里
                // （库本身仍在 `DoyahCore`；这一族只把界面那一半搬出去）。
                "DoyahNotesFeatureCore",
                // 工作区族插件（第八批真分层）：页签 / 选中 / 事务 / 下方面板与面板开合开关
                // 都在插件里（`WorkspaceFeature` + `WorkspaceHost`）。
                "DoyahWorkspaceCore",
                // Agent 族插件（第九批真分层）：端点多档 / 审批审计 / IM 通道 / MCP / 配额 / 调度
                // 都在插件里（`AgentFeature` + `AgentHost`）。
                "DoyahAgentCore"
            ],
            path: ".",
            // Resources 由 Scripts/build-app.sh 装进 .app；SwiftPM 不处理 .icns/.png，
            // 不排除会报 unhandled files。
            exclude: ["DoyahStudio.entitlements", "Resources"],
            // 插件面（概设 §7 P3，2026-10-13）：笔记那三个**需要宿主类型**的视图搬进
            // `Plugins/Notes/Views/` 后仍编进宿主模块（它们读 `AppState`，跨模块就看不见）。
            // `exclude` 必须排在 `sources` 之前 —— SwiftPM 对参数顺序有硬要求。
            sources: ["App", "Plugins/Notes/Views"]
        ),
        .testTarget(
            name: "DoyahCoreTests",
            dependencies: [
                "DoyahCore",
                // 连接族已出宿主：判据要能直接构造 `ConnectionFeature`（假宿主 + 真状态机），
                // 而不是隔着 App 的 250 处调用点去看。
                "DoyahConnectionCore",
                "DoyahTodoCore",
                // 导出族已出宿主：同理，判据直接构造 `ExportFeature`（假宿主 + 真状态）。
                "DoyahExportCore",
                // 元数据族已出宿主：同理（`MetadataFeature` 的状态与操作可单独构造与判）。
                "DoyahMetadataCore",
                // 查询族已出宿主：同理（`QueryFeature` 的历史 / 参数 / 执行路径可单独构造与判）。
                "DoyahQueryCore",
                // 笔记族已出宿主：同理（`NotesFeature` 的编辑器 / 检索 / 组织状态可单独构造与判）。
                "DoyahNotesFeatureCore",
                // 工作区族已出宿主：同理（`WorkspaceFeature` 的页签 / 事务 / 面板开合可单独构造与判）。
                "DoyahWorkspaceCore",
                // Agent 族已出宿主：同理（`AgentFeature` 的配置 / 审批 / IM / 配额可单独构造与判）。
                "DoyahAgentCore",
                // 账号与同步界面（片 `云F`）：本目标里那一条判据要打在**真界面模型**上
                // （`App/Auth/AccountFlowModel.swift`），而不是在测试里另写一份规则 ——
                // 所以这里多一条到 App 可执行目标的依赖。SwiftPM 本来就会为
                // `DoyahUISnapshotTests` 编出 App（测试目标依赖可执行目标是允许的），
                // 故本条**不增加**构建量；Xcode 工程（`project.yml`）那一侧不跟这条
                // ——两份构建系统的差异本就是登记过的已知边界（`Docs/发布方案.md` §2）。
                "DoyahStudioApp",
            ],
            path: "Tests"
        ),
        // 界面快照（队列 L-01）：用 `ImageRenderer` **离屏渲染真视图树**成 PNG。
        //
        // 为什么单列一个 test target 并依赖 `DoyahStudioApp`：要取证的是**真界面**，
        // 而不是 `Scripts/design-mock.swift` 那种照着重画的样张；SwiftPM 允许测试目标依赖可执行目标，
        // 于是不用把 App 拆成库、也不用给生产代码开后门。
        // 用例**默认跳过**（`DOYAH_UI_SNAPSHOT=1` 才跑）—— 快照是取证工具，不是回归门禁。
        .testTarget(
            name: "DoyahUISnapshotTests",
            dependencies: [
                "DoyahStudioApp",
                "DoyahCore",
                "DoyahPlatform",
                // 元数据族已出宿主：导入 / 服务端对象那几条探针要用 `TableImportRequest` /
                // `TableImportStart` / `ServerObjectSection` —— 传递依赖不导出名字，这里显式声明。
                "DoyahMetadataCore",
                // 笔记族已出宿主：探针按源树 / 状态读，跨 target 的名字要显式声明。
                "DoyahNotesFeatureCore",
                // Agent 族已出宿主：同理（探针按源树 / 状态读的那几格）。
                "DoyahAgentCore"
            ],
            path: "TestsUISnapshot"
        ),
        // 平台适配层的测试单独一个 target：真实书签这类用例必须跑在**真实实现**上，
        // 放在 Core 测试里就只能测假实现，等于把最有价值的一条覆盖丢掉。
        .testTarget(
            name: "DoyahPlatformTests",
            dependencies: ["DoyahCore", "DoyahPlatform"],
            path: "TestsPlatform"
        )
    ]
)

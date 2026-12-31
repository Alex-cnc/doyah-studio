import Foundation

/// 界面语言。
public enum AppLanguage: String, CaseIterable, Codable, Hashable, Sendable {
    case simplifiedChinese = "zh-Hans"
    case english = "en"

    public var locale: Locale {
        Locale(identifier: rawValue)
    }

    /// 语言在菜单中的显示名（用该语言自身的写法）。
    public var displayName: String {
        switch self {
        case .simplifiedChinese:
            return "简体中文"
        case .english:
            return "English"
        }
    }

    /// 跟随系统：系统首选语言是中文则中文，否则英文。
    public static var systemDefault: AppLanguage {
        let preferred = (Locale.preferredLanguages.first ?? "en").lowercased()
        return preferred.hasPrefix("zh") ? .simplifiedChinese : .english
    }
}

/// 「这次启动该用哪种语言」的解析（`NFR-ALL-GATE-LANG-001` ③④ / `NFR-ALL-GATE-LANG-003` ①②）。
///
/// **收在一处**是因为它此前有两条实现过的理由：设置面板写一个键、启动时读一个键，
/// 两处各写一遍字符串就会出现「面板里改了、重启又变回去」。键也放在这里。
///
/// **契约口冲突（如实登记，等主人拍板）**：`LANG-001` ① 写「首次启动、未做选择时界面语言为
/// 简体中文」，`LANG-003` ② 写「默认跟随系统语言」—— 在系统语言是英文的机器上这两条互斥。
/// 本函数按**较新**的 `LANG-003`（v3.2 修订，且是「语言切换」这条需求自己那一行）取「跟随系统」，
/// 并把结论只写在这一处；要改成「恒默认简体中文」只需改这一行，别处不用动。
public enum LanguagePreference {
    /// 用户选择的存储键（设置面板与启动读取共用）。
    public static let storageKey = "app.language"

    /// 解析「这次启动该用哪种语言」。
    ///
    /// - Parameters:
    ///   - stored: `storageKey` 里的原值（从没选过 = `nil`）。
    ///   - systemDefault: 跟随系统算出来的那一档（`AppLanguage.systemDefault`）。
    /// - Returns: 用户选择优先；没选过、或存的是历史遗留的坏值 ⇒ 系统档。
    ///   坏值不抛错也不锁英文：一个读不懂的字符串不该把界面语言焊死。
    public static func resolve(stored: String?, systemDefault: AppLanguage) -> AppLanguage {
        guard let stored, let language = AppLanguage(rawValue: stored) else {
            return systemDefault
        }
        return language
    }
}

/// 界面文案的键。新增文案时同时在此追加 case，并在 `LocalizedStrings.table` 补两种语言。
public enum LKey: String, CaseIterable, Sendable {
    // 通用
    case commonCancel
    case commonSave
    case commonDelete
    case commonEdit
    case commonRetry
    case commonCopy
    case commonPaste
    case commonSelectAll
    case commonOk
    /// 标题栏的侧栏开关（纯图标按钮）：文案只出现在 `.help` 与读屏标签里。
    case sidebarToggleHide
    case sidebarToggleShow

    // 菜单 / 命令
    case menuNewQuery
    case menuLanguage

    // 活动栏与工作区（FR-EDIT-32）
    case menuViewDatabase
    case menuViewWorkspace
    case activityDatabase
    case activityWorkspace
    case activityAccount
    case activitySettings
    case workspaceChoose
    case workspaceSwitch
    /// 已知工作区切换（`FR-STD-WS-FS-010`）：不可用的三档理由 + 活动标记。
    case workspaceUnavailableMissing
    case workspaceUnavailableDenied
    case workspaceUnavailableUnresolved
    /// 同一档理由在**一行里**用的短句（菜单 / 首页的列表行；长句留给提示条）。
    case workspaceUnavailableShortMissing
    case workspaceUnavailableShortDenied
    case workspaceUnavailableShortUnresolved
    case workspaceSwitchActive
    case workspaceEmptyTitle
    case workspaceEmptyHint
    case workspaceRefresh
    case workspaceReveal
    case workspaceTreeEmpty
    // MARK: 工作区文件操作（FR-EDIT-41 · 队列 L-114）—— 悬浮菜单那三枚图标的文案
    case workspaceNewFile
    case workspaceNewFolder
    case workspaceNewFileBase
    case workspaceRename
    case workspaceDeleteToTrash
    case workspaceFileTrashed
    case workspaceDeleteConfirmTitle
    case workspaceDeleteMessageFile
    case workspaceDeleteMessageFolder
    case workspaceDeleteMessageFolderTruncated
    case workspaceDeleteConfirmAction
    case workspaceFileOpEmptyName
    case workspaceFileOpIllegalName
    case workspaceFileOpExists
    case workspaceFileOpNotContained
    case workspaceFileOpNotADirectory
    case workspaceFileOpRoot
    case workspaceFileOpFailed
    case workspaceFileOpOwnSubtree
    case workspaceFileOpRootMove
    case workspaceOpenInTerminal
    case workspaceFileMoved
    case workspaceUndoMove
    case workspaceUndo
    case workspaceUndoCreation
    case workspaceUndoRename
    case workspaceUndoDeletion
    case workspaceUndoTrashMissing
    case workspaceLoading
    case workspaceSearchTruncated
    case workspaceSearchEmpty
    case workspaceHeaderSearchPlaceholder
    case workspaceHeaderSearchFilesGroup
    case workspaceHeaderSearchContentGroup
    case workspaceHeaderSearchLine
    case workspaceHeaderSearchSkipped
    case workspaceHeaderSearchHint
    case workspaceReplacePlaceholder
    case workspaceReplaceAll
    case workspaceReplaceSingle
    case workspaceReplacePreview
    case workspaceReplaceSummary
    case workspaceReplaceApplied
    case workspaceReplaceUndone
    case archiveUsingWorkspace
    case directoryStatusGranted
    case directoryStatusStale
    case directoryStatusNotAuthorized
    case directoryStatusMissing
    case directoryStatusDenied
    case directoryStatusFailed
    case accountUndecidedTitle
    case accountUndecidedMessage

    // 账号与同步界面（片 `云F` · 契约 SRS §6.4「账号与同步界面（最小集）」）。
    //
    // 一屏六项：注册页 / 登录页 / 同步开关（`S4` 原文）/ 登出 / 多端会话 / 找回入口位。
    // 三条口径决定这些键怎么切（为什么见 `App/Auth/AccountFlowModel.swift` 的文件注释）：
    //   · **登录失败只有一句话**（`FR-AUTH-02`）—— 用户名不存在与口令错不可区分；
    //   · **同步开关默认关**（契约 §10.4 `S3`）—— 开关旁常显 `S4` 那句告知；
    //   · **没核验就不建账号**（`FR-AUTH-01`）—— 注册 = 官方 `signUp` 面（SRS v3.91 §6.4.2
    //     `IR-18` ① ② ③：**发码 ⇒ 校验 ⇒ 注册**），三步没走完不建半个账号。
    case menuAccountSync
    case accountSyncTitle
    case accountTabSignIn
    case accountTabSignUp
    case accountUsernameLabel
    case accountUsernamePlaceholder
    case accountPasswordLabel
    case accountConfirmPasswordLabel
    /// 注册通道的**手机号**栏（`IR-18` ① ③ 的 `phone_number`；区号前缀由 Core 一处补）。
    case accountPhoneLabel
    /// **发送验证码**（`IR-18` ①）。
    case accountSendCodeAction
    /// **验证码**栏（`IR-18` ② 的 `verification_code`）。
    case accountCodeLabel
    /// 验证码已发出的回执（用户看不到 `verification_id`，只该看到「发出去了」这句）。
    case accountCodeSent
    case accountSignInAction
    case accountSignUpAction
    case accountSignInFailed
    case accountSignInIncomplete
    /// 字段都填了但还没发码 ⇒ 先发码（这一句对应 `RegistrationOutcome.verificationNotStarted`）。
    case accountSignUpNeedsCode
    /// 注册失败档 ①：手机号或验证码没过（官方 `invalid_phone_number` / `invalid_verification_code`）。
    case accountSignUpFailedVerification
    /// 注册失败档 ②：发得太频繁（官方 `rate_limit_exceeded`）。
    case accountSignUpFailedTooOften
    /// 注册失败档 ③：用户名已被占用（官方 `username_already_exists`）。
    case accountSignUpFailedUsernameTaken
    /// 注册失败档 ④：口令不合规 —— 服务端判的强度不足（官方 `weak_password`）。
    /// **复杂度规则在服务端**：客户端只判长度（`AccountFlowModel.passwordMinimumLength`）。
    case accountSignUpFailedWeakPassword
    /// 注册失败档 ⑤：没走到判定（出网失败 / 服务端说了句不认识的话）。
    case accountSignUpFailedIncomplete
    case accountFieldPhoneEmpty
    case accountFieldCodeEmpty
    case accountFieldUsernameEmpty
    case accountFieldUsernameTooShort
    case accountFieldUsernameInvalid
    case accountFieldPasswordTooShort
    case accountFieldConfirmMismatch
    case accountSignedInLabel
    case accountMultiDeviceHint
    case accountSignOutAction
    case accountSyncToggle
    case accountSyncNotice
    case accountSyncHintOn
    case accountSyncHintOff
    case accountSyncNeedsSignIn
    case notesCloudRestore
    case notesCloudRestoreDone
    case notesCloudRestoreNeedsSync
    case notesCloudRestoreFailed
    case accountRecoveryEntry
    case accountRecoveryDeferred

    // 外观（FR-EDIT-33）
    case menuAppearance
    /// 主菜单「编辑」里的**格式化代码**（FR-EDIT-39 的菜单入口）。
    /// 与页签条那条 `workspaceFormatMenuItem`（带 `%@` 快捷键占位符）分开：这一条要进
    /// `MenuLocalization.menuKeys` 由菜单自愈改标题，而带 `%@` 的键反查重命名会把 `%@` 原样写出来。
    case menuFormat
    /// `FR-EDIT-48` ⑤：Markdown 任务框勾选翻转（菜单项，与 ⌘L 同一入口）。
    case menuToggleTaskCheckbox
    /// `FR-STD-WS-NAV-006`：悬停文档与跳转到定义。**Core 只给结构**（`SymbolHover`），
    /// 句子在这里 —— 与其它界面文案同一条口径（`L(...)` 是唯一出口）。
    case symbolKindFunction
    case symbolKindType
    case symbolKindVariable
    case symbolKindTable
    case symbolKindAlias
    case symbolKindColumn
    case symbolLineLabel
    case symbolGoToDefinitionHint
    case symbolNoDefinitionInFile
    case symbolNoSymbolsForLanguage
    case appearanceTitle
    case appearanceAccentSection
    case appearanceAccentHint
    case appearanceThemeNote
    case accentWhaleBlue
    case accentDeepTeal
    case accentWhaleMagenta
    /// 主题（配色方案）名：与 Linux 侧同名（需求提出者给的名），中英各一条。
    case designThemeTechBlue
    case designThemeBeanGreen
    case designThemeRoseGold
    /// 星空紫（2026-10-01 新增：「比科技蓝更梦幻」的那一档，星际猎人的星云感）。
    case designThemeStardust
    /// 深空苍穹（2026-10-16 新增：近黑四层景深 + 等离子青；值表 = `Core/DesignTheme.swift` 的 `deepSpace`）。
    case designThemeDeepSpace
    /// 星云皮肤开关（FR-EDIT-45）：只在**声明要星云的主题**下出现（2026-10-16 起不止星空紫）。
    case appearanceNebulaSkin
    case appearanceNebulaSkinHint
    /// 壁纸皮肤（第 5 套主题「深空苍穹」落地件 · 人类主人 2026-10-16 选定档 3）。
    case appearanceWallpaperSkin
    case appearanceWallpaperSkinHint
    /// 两张在册壁纸的显示名（人类主人 2026-10-16 命名）。
    case wallpaperCityLake
    /// 壁纸的三档观感（隐→显）。
    case wallpaperLevelSteady
    case wallpaperLevelBalanced
    case wallpaperLevelVivid
    case wallpaperCosmicCliff
    /// 主题配套强调色的名字（`AccentTheme.nameKey` 与主题名分开：主题名是给用户看的，
    /// 强调色名给"实心按钮上那两个字的缩写"用）。
    case accentBeanGreen
    case accentRoseGold
    case accentStardust
    /// 深空苍穹的配套强调色名（2026-10-16）。
    case accentDeepSpace
    /// 主题（配色方案三选一 · FR-EDIT-33 扩写 · 队列 L-80 ㈡）：面板上的那一段。
    case appearanceDesignThemeSection
    case appearanceDesignThemeHint
    /// 推导草案的标记与说明（待 Linux 侧实际色值期间**如实标注**）。
    case appearanceDesignThemeDerived
    case appearanceDesignThemeDerivedNote
    /// 预览里那一行正文（证明这个主题的字色与底色的关系）。
    case appearanceDesignThemeSampleText
    /// 强调色与主题的关系（强调色仍可单独覆盖）。
    case appearanceAccentThemeNote

    // 表设计（FR-DDL-03）
    case tableDesignTitle
    case tableDesignName
    case tableDesignSchema
    case tableDesignSchemaHint
    case tableDesignColumns
    case tableDesignAddColumn
    case tableDesignColumnName
    case tableDesignColumnType
    case tableDesignColumnNullable
    case tableDesignColumnPrimaryKey
    case tableDesignColumnDefault
    case tableDesignPreview
    case tableDesignCreate
    case tableDesignHint
    case tableDesignCreated
    case tableDesignFailed
    case tableDesignInvalid
    case tableDesignRemoveColumn
    case tableDesignAlterTitle
    case tableDesignApply
    case tableDesignNoChanges
    case tableDesignDestructive
    case tableDesignPrimaryKeyLocked
    case tableDesignIndexes
    case tableDesignAddIndex
    case tableDesignIndexName
    case tableDesignIndexColumns
    case tableDesignIndexUnique
    case tableDesignIndexWhere
    case tableDesignNoIndexes
    case tableDesignConstraints
    case tableDesignAddConstraint
    case tableDesignAddForeignKey
    case tableDesignConstraintName
    case tableDesignConstraintDefinition
    case tableDesignForeignKeyColumns
    case tableDesignForeignKeyTable
    case tableDesignOnDelete
    case tableDesignOnUpdate
    case tableDesignNoConstraints
    case tableDesignPrimaryKeyKept
    case tableDesignWillDrop
    case tableDesignExtrasHint
    case referentialActionNone
    case referentialActionNoAction
    case referentialActionRestrict
    case referentialActionCascade
    case referentialActionSetNull
    case referentialActionSetDefault
    case constraintKindPrimaryKey
    case constraintKindUnique
    case constraintKindForeignKey
    case constraintKindCheck
    case constraintKindOther
    case tableDesignLoading
    case tableDesignLoadFailed
    case tableDesignAltered
    case tableDesignAlterFailed
    case tableIssueNameEmpty
    case tableIssueNameInvalid
    case tableIssueNoColumns
    case tableIssueColumnNameEmpty
    case tableIssueColumnNameInvalid
    case tableIssueColumnNameDuplicate
    case tableIssueColumnTypeEmpty

    // 查询自动归档（FR-EDIT-31）
    case archiveTitle
    case archiveEnable
    case archiveEnableHint
    case archiveChooseDirectory
    case archiveDirectoryGranted
    case archiveDirectoryNotAuthorized
    case archiveDirectoryHint
    case archiveSaved
    case archiveFailed
    case archiveOpenFolder
    case archiveDirectoryStale

    // 下方面板（结果 / 问题 / 输出 / 终端 / 调试控制台）
    case lowerPaneProblem
    case lowerPaneOutput
    case lowerPaneTerminal
    case lowerPaneDebugConsole
    /// 「历史」页签（`FR-EDIT-10` v3.326 扩写：只在 Database 客户端段出现）。
    case lowerPaneHistory
    case lowerPaneToggle
    case lowerPaneHide
    case lowerPaneExpand
    case lowerPaneMaximize
    case lowerPaneRestore
    case lowerPaneProblemEmpty
    case lowerPaneProblemSkipped
    case lowerPaneOutputEmpty
    case lowerPaneDebugPlaceholder
    case lowerPaneClear
    // `FR-STD-DB-TASK-003`（执行回执）：下方面板的「回执」页 + 回执里的字段名 / 动作 / 结局四档。
    case lowerPaneReceipts
    case receiptEmpty
    case receiptCopyOne
    case receiptCopyAll
    case receiptExport
    case receiptClear
    case receiptCopied
    case receiptExported
    case receiptExportFailed
    case receiptCleared
    case receiptCopyEmpty
    case receiptExportEmpty
    case receiptClearEmpty
    case receiptTitle
    case receiptExecutedAt
    case receiptOutcome
    case receiptDuration
    case receiptSeconds
    case receiptAffectedRows
    case receiptAffectedUnmeasured
    case receiptStatements
    case receiptConnection
    case receiptDatabase
    case receiptScope
    case receiptResults
    case receiptResultsFormat
    case receiptResultsTruncated
    case receiptError
    case receiptSQL
    case receiptRedaction
    case receiptRedactionFormat
    case receiptOutcomeSucceeded
    case receiptOutcomeFailed
    case receiptOutcomeCancelled
    case receiptOutcomeRefused
    // `FR-STD-WS-VCS-001`（Git 只读与差异）：下方面板的「变更」页与它的空态 / 读失败 / 标签。
    case lowerPaneChanges
    case gitNoWorkspace
    case gitNotRepository
    case gitNoGit
    case gitTimedOut
    case gitStatusFailed
    case gitClean
    case gitRefresh
    case gitReadOnlyNote
    case gitAheadBehind
    case gitBranchLabel
    case gitPickFile
    case gitDiffUnavailable
    case gitDiffBinary
    case gitDiffEmptySide
    case gitDiffNoNewline
    case gitDiffTruncated
    case gitDiffStaged
    case gitDiffUnstaged
    case gitDiffIgnoreWhitespace
    case gitDiffContextLines
    case gitDiffFoldHidden
    case gitDiffFoldExpand
    case gitDiffShowMore
    case gitDiffEmptyAfterWhitespace
    case gitChangeUntracked
    case gitChangeAdded
    case gitChangeModified
    case gitChangeDeleted
    case gitChangeRenamed
    case gitChangeCopied
    case gitChangeConflicted
    case gitChangeTypeChanged
    case gitChangeUnknown
    case gitOmittedEntries
    case treeMenuEmpty
    // SSH 隧道（FR-CONN-18）：Core 只给键，界面按当前语言取
    case maintenanceTitle
    case maintenanceSaveNote
    case notesTitle
    case noteSidecarLost
    case noteLostColor
    case licenseMissing
    case activityNotes
    case menuViewNotes
    /// 窗口标题里的品牌段（FR-EDIT-37）：产品名，中英同值。
    case appBrand
    /// 标题栏搜索栏的占位文案（FR-EDIT-37）。
    case windowSearchPlaceholder
    case licenseUnreadable
    case licenseUnreadableWithReason
    case licenseActive
    case licenseExpired
    case licenseInvalidSignature
    case licenseFromFuture
    case licenseUnknownEdition
    /// 当前档位不含某个区（"%@" 填区名）。**必须说清是版本问题**，
    /// 否则用户只会觉得"点了没反应"。
    case licenseAreaNotInEdition
    case licFeatureNotes
    case licFeatureAICapture
    case licFeatureDatabase
    case licFeatureWorkspace
    case licFeatureAllStandard
    case licFeatureAllPro
    case licFeatureLink
    // 「关于」页的能力描述（主人 2026-10-29 令：只写最亮点的主要功能，用普通用户看得懂的语言）
    case licDoSectionTitle
    case licDoDatabaseTitle
    case licDoDatabaseLine
    case licDoCodeTitle
    case licDoCodeLine
    case licDoAgentTitle
    case licDoAgentLine
    case licDoNotesTitle
    case licDoNotesLine
    case licDoLinkTitle
    case licDoLinkLine
    case licDoIncluded
    case licDoNeedsEdition
    case licDoIntro
    case licDoTrust
    // 「版本与许可证」页（FR-LIC-02 界面侧）：把"现在是什么版、许可证在哪、设备几台、
    // 别的版能做什么"四件事都说清楚 —— 少一件，用户就得去猜为什么某个区不见了。
    case menuAboutLicense
    case licAboutTitle
    case licAboutEdition
    case licAboutLicensePath
    case licAboutNoLicenseFile
    case licAboutInstallHint
    case licAboutOpenFolder
    case licAboutReload
    case licAboutDevicesTitle
    case licAboutDevices
    case licAboutNoDevices
    /// 设备管理（`FR-STD-ALL-LIC-005`）：还剩几台 / 释放一台 / 把这台 Mac 登记进来。
    case licAboutDeviceRemaining
    case licAboutDeviceRelease
    case licAboutDeviceRegister
    case licAboutDeviceQuotaFull
    case licAboutUpgradeTitle
    case licAboutHidden
    /// 活动栏上**现在**有哪几项（"%@" 填项名清单）——把"哪一档给了什么"落到用户眼前那条栏上。
    case licAboutActivityItems
    /// 一个区都没有（坏许可证的极端情况）：活动栏是空的，得说清是"没有"而不是"加载中"。
    case licAboutNoActivityItems
    case licAboutAppVersion
    case licEditionStandard
    case licEditionPro
    case licEditionUltra
    case licenseNotesNotIncluded
    case noteLostSize
    case noteExportDegraded
    /// 导出产物里的两枚小标题（`FR-NTS-NOTE-EXPORT-001` · 三形态同源）
    case noteArchiveTags
    case noteArchiveAttachments
    case noteHTMLLostStyle
    case noteHTMLLostUnknownField
    case menuNotes
    case notesNew
    case notesSave
    /// 笔记编辑工具条的**行内四枚**（片 `WY-1b1` · 派单 `T-20261009-045`）：纯图标 + 悬停名字
    /// （与「保存」同一档口径：工具条上不许出现文字按钮，`FR-EXEC-13`）。
    case notesFormatBold
    case notesFormatItalic
    case notesFormatUnderline
    case notesFormatHighlight
    /// 行内代码（`T-20261009-009` 余项补齐）
    case notesFormatCode
    /// 链接（同一余项；唯一需要额外输入的一枚）
    case notesFormatLink
    /// 链接弹框的标题（`T-20261009-009` 余项）
    case notesLinkTitle
    /// 链接弹框的输入占位
    case notesLinkPlaceholder
    /// 笔记编辑工具条的**块级三枚**（片 `WY-1b2` · 派单 `T-20261009-045` 第 ⑤⑥⑦ 项）：勾选框 /
    /// 有序编号 / 无序编号（同样只由悬停提示给名字）。
    case notesFormatCheckbox
    case notesFormatOrdered
    case notesFormatUnordered
    case notesDelete
    case notesSearchPlaceholder
    case notesEmpty
    /// 有笔记、但按当前搜索词一条都没命中（与"还没有笔记"是两件事：动作不同——改词 vs 新建）。
    case noteSearchNoMatch
    /// **检索所走的路线**（队列 L-44）：这次是子串兜底而不是全文检索（查询串 < 3 字，
    /// 或短语在全文索引里落空）—— 界面必须如实标出，不能把兜底当成「检索就是这样」。
    case noteSearchSubstring
    /// **检索没跑成**（队列 L-44）：库读不出来时不假装「没找到」，如实说清原因。
    /// 带原因参数（列表会退回全部笔记 —— 用户至少还能看见自己的笔记）。
    case noteSearchUnavailable
    case notesTagsPlaceholder
    case notesSourceHint
    /// **自动保存的状态**（片 `N2-4`）：有改动、还在停顿窗口里等着落库。
    case notesAutoSavePending
    /// 正在写库。
    case notesAutoSaveSaving
    /// 自动保存**失败**（工具条那一枚）；原因走悬停提示。
    case notesAutoSaveFailed
    /// 自动保存失败时状态栏那一句（带原因参数）—— 第二个可见线索，不静默。
    case notesAutoSaveFailedStatus
    case notesUntitled
    case notesContainsRowData
    case notesSourcePrefix
    /// `FR-NTS-NOTE-SYNC-002`：冲突留两版 —— 笔记面那条门牌（带条数参数）。
    case notesSyncConflictsStripTitle
    case notesSyncConflictSheetTitle
    case notesSyncConflictLosingVersion
    case notesSyncConflictWinnerVersion
    case notesSyncConflictKeepLosing
    case notesSyncConflictKeepCurrent
    case notesSyncConflictSaveAsNote
    case notesSyncConflictDeviceUnknown
    /// 一版的读数行：`rev %d · %@ · %@`（版本号 · 来源设备 · 时刻）。
    case notesSyncConflictVersionLine
    /// 旧状态文件没记胜者那一版整条时的读数行（只给得出 `rev`）。
    case notesSyncConflictVersionLineUnknown
    /// 另存成功（带新笔记标题参数）。
    case notesSyncConflictSavedAsNote
    /// 以我这版为准之后（带标题参数）。
    case notesSyncConflictKeptMine
    case notesSyncConflictKeptCurrent
    case notesSyncConflictEmpty
    /// 笔记数据已从工程数据家迁到自己的数据家（FR-PLUG-04 的一次性迁移完成）。带条数参数。
    case notesDataMigrated
    /// `FR-PLUG-08` 第 3 批：笔记从旧格式（`notes.json`）搬进本机 SQLite 库。
    case notesEngineMigrated
    /// 迁移没做成（旧文件读不出来 / 写不进去）：原文件原地保留，带原因参数。
    case notesMigrationNeedsAttention
    /// 笔记文件读不出来（回退空列表、原文件未动），带原因参数。
    case notesFileUnreadable
    /// 队列 `L-97` 第二片（两层归属落库）：首次运行建出来的**默认笔记本架**的名字（要落库的数据）。
    case notesDefaultShelfName
    /// 同上的**默认笔记本**名字（存量笔记缺归属时落这里）。
    case notesDefaultNotebookName
    /// 队列 `L-97` 界面半（两级导航）：树顶上那行「全部笔记」（不是容器，是一个范围）。
    case notesAllNotes
    /// **浮动式书架那一枚入口图标的名字**（`FR-NOTEUI-03` · 派单 `T-20261010-166` §三.2 · 人类主人
    /// 2026-10-10 原话②：「笔记本管理栏可以节约空间改成浮动式的…」）。
    ///
    /// 笔记本架从**固定一栏**改成**浮动覆盖层**之后，「这一栏去哪了」就只剩一枚图标（`FR-NOTEUI-03`：
    /// 图标 + 提示、**不许文字按钮**）—— 图标自己说不出它是什么，所以这一句同时当**悬停提示**
    /// 与**无障碍标签**（两处同一句，不另写两个版本）。
    case notesShelfEntry
    /// 搜索范围那枚开关的无障碍标签（分段控件自己不带标题）。
    case notesSearchScopeTitle
    /// 搜索范围 = 只在当前看的这一块里搜。
    case notesSearchScopeCurrent
    /// 搜索范围 = 跨笔记本搜（结果行里要标出每条属于哪个笔记本）。
    case notesSearchScopeAll
    /// 跨笔记本的检索结果里，这一行属于哪个笔记本。带笔记本名字参数。
    case notesRowNotebook
    /// 队列 `L-97` 界面半第二片（删除确认框）：树上「删除笔记本…」那一项。
    case notesRemoveNotebookMenu
    /// 同上，架的那一项。
    case notesRemoveShelfMenu
    /// 确认框标题（带容器名参数）。
    case notesRemoveConfirmTitle
    /// 默认容器删不掉时给的那句人话（带容器名参数）。
    case notesRemoveDefaultNotAllowed
    /// 删笔记本：默认档按钮 = 把里面的笔记移到默认笔记本。
    case notesRemoveMoveToDefaultNotebook
    /// 删架：默认档按钮 = 把架里的笔记本整架移到默认架。
    case notesRemoveMoveToDefaultShelf
    /// 删笔记本：破坏档按钮。
    case notesRemoveDeleteNotebookTogether
    /// 删架：破坏档按钮。
    case notesRemoveDeleteShelfTogether
    /// 确认框的退出口。
    case notesRemoveCancel
    /// 影响面那句：里外都是空的（不写数字）。
    case notesRemoveSummaryEmpty
    /// 影响面那句：只有笔记受影响（一个 `%d`）。
    case notesRemoveSummaryNotes
    /// 影响面那句：只有笔记本受影响（一个 `%d`）。
    case notesRemoveSummaryNotebooks
    /// 影响面那句：两个都受影响（两个 `%d`）。
    case notesRemoveSummaryBoth
    /// **删除没有目标**时的那句人话（2026-10-09 人类主人真机点验缺陷 `T-20261009-161`：
    /// 改前这里**静默返回** —— 不弹框、不提示、什么都不发生，用户看到的是"点了没反应"）。
    case notesRemoveNoSelection
    // 队列 `L-97` 界面半第三片（跨笔记本移动）：菜单标题 / 没地方可去那句人话 / 当前格后缀。
    case notesMoveMenu
    case notesMoveNoOtherNotebook
    case notesMoveCurrentMark
    // 队列 `L-97` 界面半第六片（跨架移动：笔记本从一个架挪到另一个架）。
    case notesMoveShelfMenu
    case notesMoveNoOtherShelf
    case notesMoveShelfCurrentMark
    // 队列 `L-97` 界面半第四片（容器编辑：新建 / 重命名 / 排序）。
    case notesNewNotebook
    case notesNewNotebookTitle
    case notesNewNotebookNoShelf
    // 快速捕获（`FR-NTS-NOTE-CAPTURE-001`）：快捷键 / 命令面板一个动作记下一条。
    case notesQuickCapture
    case notesQuickCaptureTitle
    case notesQuickCapturePlaceholder
    case notesQuickCaptureUntitled
    case notesQuickCaptureSave
    case notesQuickCaptured
    case notesQuickCaptureHotKeyTaken
    case notesRenameMenu
    case notesRenameTitle
    case notesEditNamePlaceholder
    case notesEditConfirm
    case notesEditCancel
    case notesMoveUp
    case notesMoveDown
    // 队列 `L-97` 界面半第五片（批量多选 + 拖拽）。
    case notesMoveSelectedMenu
    case notesSelectionCount
    case notesDropAlreadyThere
    case notesDragHint
    // 队列 `L-184` 三栏重排（中栏卡片右下角那一枚相对时间；档位在 Core，句子只在语言表里）。
    case notesTimeJustNow
    case notesTimeMinutesAgo
    case notesTimeHoursAgo
    case notesTimeYesterday
    case notesTimeDaysAgo
    // 队列 `L-100`（待办清单界面 · `FR-NOTE-36` 的未完成 / 已完成分区 + `FR-NOTE-38` 的逾期标识）。
    // 分区与档位在 Core（`TodoPresentation`），句子只在这里；这一组**都没有数字槽**。
    case todoSectionOpen
    case todoSectionCompleted
    case todoDueNone
    case todoDueOverdue
    case todoDueToday
    /// 队列 `L-100` **组织与检索半**（第 191 轮）：带名由「明天」改成「本周」——
    /// 契约 §3.13 / 对侧 `TodoQuery.bandOf` 的取值空间里只有一条「本周」带（含明天与后几天），
    /// 留着「明天」就是第二套分带。
    case todoDueThisWeek
    case todoDueLater
    // 队列 `L-100` **组织与检索半**（第 191 轮）：排序三档、筛选五档、分组四档 + 一组「未分类」。
    // 取值空间在 `Core/TodoSort.swift` / `Core/TodoQuery.swift`，句子只在这里。
    case todoSortDue
    case todoSortPriority
    case todoSortCreated
    case todoFilterAll
    case todoFilterToday
    case todoFilterThisWeek
    case todoFilterOverdue
    case todoFilterNoDue
    case todoGroupNone
    case todoGroupStatus
    case todoGroupDue
    case todoGroupTag
    case todoGroupUntagged
    /// 队列 `L-100` **组织与检索界面半**：清单那一屏的三条切换器（排序 / 筛选 / 分组）与第二句空态话。
    case todoSortLabel
    case todoFilterLabel
    case todoGroupLabel
    case todosEmptyFiltered
    // 队列 `L-100` **界面半第一片**：待办那一屏自己的入口、空态、编辑器与行上的三个动作。
    // 名字与句子只在这里（Core 里一个汉字都没有 —— `R-45` 棘轮）。
    case notesModuleTodos
    /// **首页可配置（默认落页）**入口（`FR-NTS-ALL-HOME-001`）：
    /// 设置面板那一段的标题 + 一句「什么时候生效 / 不动什么」。
    case notesLandingSection
    case notesLandingHint
    case todosEmpty
    case todoTitlePlaceholder
    /// 待办备注正文那一格的轴名（片 `TD-NOTE` · 契约 `Todo.note`）：编辑面与只读详情共用这一个词。
    case todoNoteLabel
    case todoDueLabel
    case todoHasDueLabel
    case todoPriorityLabel
    case todoPriorityLow
    case todoPriorityNormal
    case todoPriorityHigh
    case todoMarkDone
    case todoMarkOpen
    case todoDelete
    /// 认不出的 id（队列 `L-100`）：库里没有这一条时**如实说**，不假装改成了。
    case todoMissing
    // `FR-NTS-TODO-LIST-001`（本体四字段之「重复规则」）：轴名 / 六种说法 / 周内七天 /
    // 两个输入轴名 + 两档单位。「每 N 天 / 每 N 周」带数字槽（`%d`）；
    // 「每周 %@」的槽填周内名字（读 `TodoRepeat.weekdayKey`，不填数字）。
    case todoRepeatLabel
    case todoRepeatNone
    case todoRepeatDaily
    case todoRepeatWeekly
    case todoRepeatEveryDays
    case todoRepeatEveryWeeks
    case todoRepeatWeekdays
    case todoRepeatPickDays
    case todoRepeatIntervalCount
    case todoRepeatIntervalUnit
    case todoRepeatEveryDayUnit
    case todoRepeatEveryWeekUnit
    /// 编辑面那两个「不是现成档」的档名（自定义间隔 / 每周几天）。
    case todoRepeatModeInterval
    case todoRepeatModeWeekdays
    // 周内七天**复用**日历那一组键（`todoWeekdayMonday…Sunday` 早已在表里）——
    // 不在这里再声明一遍：同一句话两个键，正是「同一个字有两个出处」的起点。
    // `FR-NTS-TODO-LINK-001`（任务 ↔ 笔记双向转化）：详情里那一行的轴名、四个方向词、两个动作、
    // 两个如实交代（来源被删 / 撤销完成）。方向词四种组合都在 `TodoLinkText.originKey` 里选，
    // 界面不自己按 origin 拼句子。
    case todoLinkSectionTitle
    case todoLinkCreateTodo
    case todoLinkCreateNote
    case todoLinkFromNote
    case todoLinkFromTodo
    case todoLinkGeneratedTodo
    case todoLinkGeneratedNote
    case todoLinkSourceDeleted
    case todoLinkUndo
    case todoLinkOpen
    case todoLinkUndone
    case todoLinkMissingObject
    case todoLinkCreatedTodo
    case todoLinkCreatedNote
    case todoLinkUndoneStatus
    case todoLinkNeedsSavedNote
    /// 片 `N2` 第二片（`FR-NTS-TODO-LIST-002`）：**五列就地改**的提示与**删除可撤销**的两句。
    /// 五列的空值话（「无标签」）也在这里 —— 空列也要有话说，否则那一列会凭空消失。
    case todoTagsNone
    case todoInlineEditHint
    case todoUndoRemoval
    case todoRemovalUndone
    /// 待办那一屏左栏那一行（待办自己的入口与列表 —— `FR-NOTE-36`）。
    case todoAll
    // 队列 `L-100` **Core 半第二片**（日历）：月 / 周两档的名字（切换器的唯一出处；
    // 取值空间与默认档在 `Core/TodoCalendar.swift`，句子只在这里）。
    case todoCalendarMonth
    case todoCalendarWeek
    // 队列 `L-100` **界面半第二片**（日历那一屏）：中栏两档 + 日历的翻页 / 今天 / 表头 / 空态 + 改期。
    case todoPaneList
    case todoPaneCalendar
    case todoCalendarToday
    case todoCalendarPrevious
    case todoCalendarNext
    case todoCalendarNoDay
    case todoCalendarDayCount
    // `FR-NTS-TODO-CALENDAR-002` 判据③：逾期要**说出来**，不是只换个颜色。
    // 一枚行上的「逾期」标 + 选中日那一区顶上的「其中逾期 N 条」。
    case todoOverdueBadge
    case todoCalendarOverdueCount
    // 片 `TD-CAL-1`（派单 `T-20261009-026`）：日历「选中日」那两枚入口 —— 新建待办 / 写笔记。
    case todoCalendarNewTodo
    case todoCalendarWriteNote
    case todoReschedule
    // `FR-NTS-TODO-CALENDAR-001` 判据④：改一条**重复任务**前要先答「改这一条还是这一串」。
    case todoScopePrompt
    case todoScopeThisOccurrence
    case todoScopeThisSeries
    case todoWeekdayMonday
    case todoWeekdayTuesday
    case todoWeekdayWednesday
    case todoWeekdayThursday
    case todoWeekdayFriday
    case todoWeekdaySaturday
    case todoWeekdaySunday
    // 片 `TD-CAL-2`（派单 `T-20261009-026`）：月视图格的**副条** —— 农历日 + 当日节气。
    // 二十四枚节气（顺序 = `SolarTerm` 的 `rawValue`：0 = 小寒 … 23 = 冬至），
    // 十二个月名前缀 + 十二个闰月前缀（值只是**前缀**，「月」字由 `lunarDateTemplate` 给），
    // 三十个日名（初一 … 三十），一枚副条拼装模板。
    case lunarTermMinorCold
    case lunarTermMajorCold
    case lunarTermStartOfSpring
    case lunarTermRainWater
    case lunarTermAwakeningOfInsects
    case lunarTermSpringEquinox
    case lunarTermPureBrightness
    case lunarTermGrainRain
    case lunarTermStartOfSummer
    case lunarTermGrainFull
    case lunarTermGrainInEar
    case lunarTermSummerSolstice
    case lunarTermMinorHeat
    case lunarTermMajorHeat
    case lunarTermStartOfAutumn
    case lunarTermEndOfHeat
    case lunarTermWhiteDew
    case lunarTermAutumnEquinox
    case lunarTermColdDew
    case lunarTermFrostDescent
    case lunarTermStartOfWinter
    case lunarTermMinorSnow
    case lunarTermMajorSnow
    case lunarTermWinterSolstice
    case lunarMonth1st
    case lunarMonth2nd
    case lunarMonth3rd
    case lunarMonth4th
    case lunarMonth5th
    case lunarMonth6th
    case lunarMonth7th
    case lunarMonth8th
    case lunarMonth9th
    case lunarMonth10th
    case lunarMonth11th
    case lunarMonth12th
    case lunarMonthLeap1st
    case lunarMonthLeap2nd
    case lunarMonthLeap3rd
    case lunarMonthLeap4th
    case lunarMonthLeap5th
    case lunarMonthLeap6th
    case lunarMonthLeap7th
    case lunarMonthLeap8th
    case lunarMonthLeap9th
    case lunarMonthLeap10th
    case lunarMonthLeap11th
    case lunarMonthLeap12th
    case lunarDay1
    case lunarDay2
    case lunarDay3
    case lunarDay4
    case lunarDay5
    case lunarDay6
    case lunarDay7
    case lunarDay8
    case lunarDay9
    case lunarDay10
    case lunarDay11
    case lunarDay12
    case lunarDay13
    case lunarDay14
    case lunarDay15
    case lunarDay16
    case lunarDay17
    case lunarDay18
    case lunarDay19
    case lunarDay20
    case lunarDay21
    case lunarDay22
    case lunarDay23
    case lunarDay24
    case lunarDay25
    case lunarDay26
    case lunarDay27
    case lunarDay28
    case lunarDay29
    case lunarDay30
    case lunarDateTemplate
    // 队列 `L-100` 落法 ④ 的**界面半第一片**（提醒：一键挂提醒的入口 + 权限 / 通知）。
    // 句子都在表里，`Core/ReminderPresentation.swift` 只出「哪个键 + 什么实参」。
    case reminderAttach
    case reminderPresetAtDue
    case reminderPresetBefore15m
    case reminderPresetBefore1h
    case reminderPresetBefore1d
    /// 没有截止时间的任务挂不上提醒（「有截止时间的任务一键挂提醒」里那个前提）。
    case reminderNeedsDue
    /// 提前量把时刻推到 1970 年之前 ⇒ 不编日期。
    case reminderOutOfRange
    /// 一次性 —— 一个时刻槽。
    case reminderSummaryOnce
    /// 每 N 天 / 每 N 周 —— **数字槽 + 时刻槽**（数字槽必须 `%d`，`%@` 会印出 (null)）。
    case reminderSummaryEveryDay
    case reminderSummaryEveryWeek
    /// 每周几 —— 星期名槽（译文来自语言表）+ 时刻槽。
    case reminderSummaryWeekly
    /// 终止日那一层（套在整句外面）。
    case reminderSummaryUntil
    /// 星期名与星期名之间的分隔符（中英不同：顿号 vs 逗号）。
    case reminderListSeparator
    /// 「下次 …」/「已经结束了」/「规则认不出来」—— 三种结局各出一句话。
    case reminderNext
    case reminderExpired
    case reminderRuleUnknown
    /// 系统通知权限三档，各一句话（被拒那一句要说清去哪开）。
    case reminderPermissionNotDetermined
    case reminderPermissionDenied
    case reminderPermissionAuthorized
    /// 到点那条通知的正文（标题 = 任务标题原样）。
    case reminderNotificationBody
    // 队列 `L-100` 落法 ④ 的**界面入口半**：那一区的标题、移除那一枚、清单行上的标记。
    case reminderSection
    case reminderRemove
    /// 清单行上那一枚小铃铛的说明（悬浮 tip）。
    case reminderRowBadge
    // 队列 `L-184` **第二片**：左栏的「最近」/「标签」两行，与中栏那根排序条。
    case notesRecent
    case notesTagsSection
    case notesSortBy
    case notesSortUpdated
    case notesSortCreated
    case notesSortTitle
    // 队列 `L-184` **第三片**：左栏「已收藏」那一行、中栏那枚「只看收藏」筛选开关，
    // 以及笔记行右键里的收藏 / 取消收藏。
    case notesFavorites
    /// **归档**（`FR-NTS-NOTE-ORG-001` ③）：左栏那一行 / 右键那一项 / 两语各一份。
    case notesArchived
    case notesArchivedNotice
    case notesUnarchived
    case notesArchiveAction
    case notesUnarchiveAction
    /// 归档后那一句交代（写库 0 行时说「这条已经不在了」，不静默）。
    case notesArchiveUnavailable
    /// **回收站**（`FR-NTS-NOTE-TRASH-001`）：入口、上限那一行、恢复 / 彻底清除、两句落点交代。
    case notesTrash
    case notesTrashEmpty
    case notesTrashLimits
    case notesTrashRestore
    case notesTrashPurge
    case notesTrashPurgeConfirmTitle
    case notesTrashPurgeMessage
    case notesTrashRestored
    case notesTrashRestoredToDefault
    case notesTrashRestoreUnavailable
    case notesTrashPurgedNotice
    /// **一步可撤销**（契约 §15.5）：列表栏头那枚「撤销」与两句结果。
    case notesUndo
    case notesUndoRestored
    case notesUndoUnavailable
    /// 导出与迁移（`FR-NTS-NOTE-EXPORT-001`）：「笔记」菜单三条导出 + 一条导入 + 五句回执。
    case notesExportMarkdown
    case notesExportPlainText
    case notesExportBackup
    case notesImportBackup
    case notesExportEmpty
    case notesExported
    case notesExportFailed
    case notesImported
    case notesImportFailed
    case notesImportVersionRefused
    case notesFavoriteOnly
    case notesMarkFavorite
    case notesUnmarkFavorite
    /// 收藏一个**库里已经没有的** id（写库返回 0 行）时那句如实交代 —— 不静默。
    case notesFavoriteMissing
    // 队列 `L-184` **第四片**：笔记行上那枚置顶标记，以及右键里的置顶 / 取消置顶
    // （与收藏那一族并列的两档排序 —— 契约 §2.1 的 `pinned` 是**第一关键字**）。
    case notesPinned
    case notesMarkPinned
    case notesUnmarkPinned
    /// 置顶一个**库里已经没有的** id（写库返回 0 行）时那句如实交代 —— 同收藏，不静默。
    case notesPinnedMissing
    // v0.4.0 · N1：历史版本（`FR-NTS-NOTE-VERSION-001`）与私密保护（`FR-NTS-NOTE-PRIVACY-001`）。
    case notesVersionTitle
    case notesVersionEmpty
    case notesVersionRollback
    case notesVersionRolledBack
    case notesVersionRollbackMissing
    case notesVersionLimit
    case notesPrivateTitle
    case notesPrivateOn
    case notesPrivateOff
    case notesPrivateUnlockReason
    case notesPrivateDenied
    case notesPrivateSection
    case notesPrivateLocked
    case notesPrivateConfirmTitle
    case notesPrivateConfirmMessage
    case notesNoteMissing
    case notesAttachTip
    case notesAttached
    case notesAttachNothingToAttachTo
    case notesAttachFailed
    case notesAttachmentMissing
    case notesAttachmentMissingSummary
    case notesAttachmentCleanupTitle
    case notesAttachmentCleanupMessage
    case notesAttachmentKeepFiles
    case notesAttachmentDeleteFiles
    case notesAttachmentFilesDeleted
    case menuMaintenanceTasks
    case maintenancePlanLabel
    case maintenancePlanHint
    case maintenanceReviewAction
    case maintenanceExecuteAction
    case maintenanceApproveAction
    case maintenanceRejectAction
    case maintenanceAllowMultiple
    case maintenanceNoPlan
    case maintenanceNothingApproved
    case maintenanceStatePending
    case maintenanceStateApproved
    case maintenanceStateRejected
    case maintenanceStateExecuted
    case maintenanceStateFailed
    case maintenanceSandboxedConnection
    case maintenanceReadOnlyBadge
    case maintenanceExecutedOne
    case maintenanceFailedOne
    case diagnosisTitle
    case menuDiagnoseQuery
    case diagnosisQuestionField
    case diagnosisGather
    case diagnosisGathering
    case diagnosisEvidenceSection
    case diagnosisPromptSection
    case diagnosisPromptHint
    case diagnosisReplySection
    case diagnosisReplyPlaceholder
    case diagnosisParse
    case diagnosisAdviceSection
    case diagnosisRejectionsSection
    case diagnosisNoEndpoint
    case diagnosisInsertSQL
    case diagnosisEmpty
    case diagnosisRunHint
    case diagnosisDecisionAllow
    case diagnosisDecisionConfirm
    case diagnosisDecisionRefused
    case diagnosisRejectedMissing
    case diagnosisRejectedUnknown
    case diagnosisRejectedUnparsable
    case diagnosisInserted
    // MARK: 连接上下文里的诊断入口（`FR-STD-DB-DIAG-006`）
    case treeActionDiagnose
    case diagnosisScopeSection
    case diagnosisScopeConnection
    case diagnosisScopeDatabase
    case diagnosisScopeObject
    case diagnosisScopeQuestion
    case diagnosisScopeOpened
    case diagnosisLastExecutionSection
    case diagnosisLastExecutionNone
    case diagnosisLastExecutionLine
    case diagnosisLastExecutionAffected
    case diagnosisLastExecutionFailed
    case diagnosisReadingUnmeasured
    case diagnosisOutcomeSucceeded
    case diagnosisOutcomeFailed
    case diagnosisLinkedHint
    case diagnosisJumpMissing
    case diagnosisStatsNoDialect
    case diagnosisStatsBadName
    case diagnosisStatsView
    case diagnosisStatsFunction
    case diagnosisStatsColumn
    case diagnosisStatsSequence
    case diagnosisKindServer
    case diagnosisKindDatabase
    case diagnosisKindSchema
    case diagnosisKindTable
    case diagnosisKindView
    case diagnosisKindColumn
    case diagnosisKindFunction
    case diagnosisKindSequence
    case mcpRefusedReadOnly
    case mcpApprovalTitle
    case menuMCPApprovals
    case mcpApprovalPending
    case mcpApprovalEmpty
    case mcpApprovalAllow
    case mcpApprovalDeny
    case mcpApprovalRefresh
    case mcpApprovalHint
    case mcpApprovalQueuePath
    case mcpApprovalDecided
    case mcpApprovalBadLines
    case mcpApprovalDenied
    // MARK: MCP 服务器配置面（`FR-AI-21` 界面片）
    case agentMCPSection
    case agentMCPConfigure
    case agentMCPHint
    case mcpServersTitle
    case mcpServersHint
    case mcpServersAdd
    case mcpServersDelete
    case mcpServersSaveAndConnect
    case mcpServersName
    case mcpServersNamePlaceholder
    case mcpServersEnabled
    case mcpServersTransport
    case mcpServersTransportStdio
    case mcpServersTransportHTTP
    case mcpServersTransportHint
    case mcpServersCommand
    case mcpServersCommandPlaceholder
    case mcpServersArgs
    case mcpServersArgsHint
    case mcpServersEnv
    case mcpServersEnvHint
    case mcpServersTools
    case mcpServersToolsEmpty
    case mcpServersToolAutomatic
    case mcpServersToolApproval
    case mcpServersToolDisabled
    case mcpServersStateDisabled
    case mcpServersStateNotConnectable
    case mcpServersStateUnsupported
    case mcpServersStateUnreachable
    case mcpServersStateConnected
    case mcpServersStateNeverConnected
    case mcpServersStateReason
    case mcpServersEmptyHint
    case mcpServersConfigPath
    case mcpServersSaved
    case mcpServersSaveFailed
    case mcpServersConnecting
    case mcpServersSummary
    case mcpServersSummaryNotConfigured
    case mcpServersLoadError
    case mcpServersProblemEmptyName
    case mcpServersProblemDuplicateName
    case mcpServersProblemNoCommand
    case mcpServersProblemTransport
    case mcpServersEnvLineBad
    case mcpServersNoteConflict
    case mcpServersNoteDisabled
    case mysqlConnectTimedOut
    case aiNoteGoal
    case diagnosisSaveNote
    case diagnosisSaveNoteCopy
    case diagnosisNoteSaved
    case diagnosisNoteSavedCopy
    case diagnosisNoteReused
    case diagnosisOpenCaptured
    case aiNoteQuestion
    case aiNoteEvidence
    case aiNoteEvidenceSection
    case aiNoteEvidenceLine
    case aiNoteEvidenceSQL
    case aiNotePlanTitle
    case aiNotePlanSection
    case aiNotePlanLine
    case aiNotePlanReason
    case aiNoteUnparsableSection
    case aiNoteUnparsableLine
    case aiNoteDiagnosisTitle
    case aiNoteTagDiagnosis
    case aiNoteTagMaintenance
    case aiNoteTagSkill
    case aiNoteTagSQL
    case aiNoteStatePending
    case aiNoteStateApproved
    case aiNoteStateRejected
    case aiNoteStateExecuted
    case aiNoteStateFailed
    case mcpNeedsApproval
    case mcpInitialized
    case mcpToolNotExposed
    case mcpBadArguments
    case mcpNoConnection
    case maintenanceRefusedReadOnly
    case maintenanceNoApprovalNeeded
    case maintenanceNeedsApproval
    case maintenanceHighCostRateLimited
    case maintenanceSandboxedExternal
    case maintenanceHighCostCounted
    case maintenanceReadOnlyConnection
    case maintenanceApprovalCovered
    case maintenanceApprovedByUser
    case maintenanceNotApprovedYet
    case diagnosisTarget
    case diagnosisQuestion
    case diagnosisEvidenceHeader
    case diagnosisEvidenceEmpty
    case diagnosisEvidenceEmptyNote
    case diagnosisEvidenceRows
    case diagnosisEvidenceTruncated
    case diagnosisEvidenceUnavailable
    case diagnosisMissingHeader
    case diagnosisMissingLine
    case diagnosisFormatHeader
    case diagnosisFormatConclusion
    case diagnosisFormatSuggestion
    case diagnosisTruncatedNotice
    case mysqlHostResolveFailed
    case mysqlInitFailed
    case mysqlNoConnectionID
    case mysqlStatementTimeout
    case mysqlCancelNoConnectionID
    case mysqlCancelStatementMissing
    case mysqlCancelDispatchFailed
    case mysqlLastInsertID
    case mysqlCopyUnsupported
    case importCopyUnsupportedMySQL
    case sshTunnelLaunchFailed
    case sshTunnelProcessExited
    case sshTunnelProcessExitedSilently
    case sshTunnelTimedOut
    case sshTunnelPortInUse
    case sshTunnelFailed
    case sshTunnelReady
    case sshTunnelStopped
    /// 查询失败时的归因：隧道已经没了（判据 ② 要「指明是隧道问题而非库问题」）。
    case sshTunnelDroppedDuringQuery
    /// `.stopped` 这一档没有「为什么停」的原文时用的中性理由（不是失败原因）。
    case sshTunnelStoppedWithoutReason
    case sshTunnelNoFreePort
    case sshSectionTitle
    case sshSectionSubtitle
    case sshEnableLabel
    case sshHostLabel
    case sshPortLabel
    case sshUserLabel
    case sshAuthLabel
    case sshAuthPassword
    case sshAuthPrivateKey
    case sshAuthAgent
    case sshKeyPathLabel
    case sshKeyPathPlaceholder
    case sshKeyEncryptedLabel
    case sshHostKeyLabel
    case sshHostKeyAcceptNew
    case sshHostKeyStrict
    case sshHostKeyHint
    case sshTimeoutLabel
    case sshPasswordLabel
    case sshPasswordPlaceholder
    case sshPasswordKeepHint
    case sshIssueMissingHost
    case sshIssueMissingUsername
    case sshIssueInvalidPort
    case sshIssueMissingPrivateKeyPath
    case sshIssueInvalidTimeout
    case sshSandboxNotice
    case sshTestButton
    case sshTestRunning
    case sshTestSucceeded
    case sshTestFailed
    case sshTestTargetUnreachable
    case sshSummary
    // 工作区原生体验（FR-EDIT-35 / 36）：页签、Home 页、打开与保存文件
    case workspaceHomeWelcome
    case workspaceHomeSubtitle
    case workspaceTabHome
    // 对话页签（`FR-AI-25`）
    case agentChatTabTitle
    case agentChatEmptyTitle
    case agentMessageCopy
    case agentMessageResend
    case agentResendNoAnchor
    // 意图回显（`FR-AGT-PLAN-CLAR-001` ④~⑥ · 2026-12-27 F2）：
    // 揣摩提示词（模型面，中文单语）+ 回显那一段（界面面，走语言表）+ 确认回执（模型面）。
    case agentIntentGuessPromptSystem
    case agentIntentGuessPromptUserPrefix
    case agentIntentEchoLabelHypothesis
    case agentIntentEchoLabelEvidence
    case agentIntentEchoLabelUncertainty
    case agentIntentEchoLabelAction
    case agentIntentEchoFooter
    case agentIntentEchoSeparator
    case agentIntentEchoConfirmedMarker
    case agentIntentEchoConfirmedLead
    case agentIntentEchoConfirmedOriginalPrefix
    // 斜杠命令（`FR-AGT-UX-CONV-014` / `-015`）：全部**本地执行**的结果话术。
    case agentSlashCleared
    case agentSlashCompactApplied
    case agentSlashCompactDeferred
    case agentSlashCompactNothing
    case agentSlashCompactRefused
    case agentSlashSearch
    case agentSlashStopRequested
    case agentSlashStopNotRunning
    case agentSlashPendingApproval
    case agentSlashRejected
    case agentSlashRejectedChange
    case agentSlashApproved
    case agentSlashApplyUnavailable
    case agentSlashAuditUnavailable
    case agentChatEmptyHint
    case agentChatPlaceholder
    case agentChatSend
    case agentChatStop
    case agentChatRunning
    case agentChatApprovalPending
    case agentChatApprovalApprove
    case agentChatApprovalDeny
    case agentChatApprovalApplied
    case agentChatUndo
    case agentChatUndone
    case agentChatUndoDrifted
    case agentChatUndoFailed
    case agentChatUndoUnavailable
    // 整批撤回（`FR-STD-WS-EDIT-015`）：这一轮 Agent 改了几个文件 / 整批撤回 / 撤完的读数 / 可再撤回 / 失败。
    case agentBatchRevertPending
    case agentBatchRevert
    case agentBatchRevertDone
    case agentBatchRevertUnmoved
    case agentBatchRevertRedo
    case agentBatchRevertFailed
    // 交付面（`FR-STD-WS-AI-002` ①③）：这一批改了哪些文件 / 逐行差异 / 跑没跑通。
    case wishDeliveryTitle
    case wishDeliveryCreated
    case wishDeliveryModified
    case wishDeliveryLines
    case wishDeliveryUnverified
    case wishDeliveryPassed
    case wishDeliveryFailed
    case wishDeliveryNoChanges
    case wishDeliveryShowDiff
    case wishDeliveryDiffTruncated
    case agentChatEndpointNotConfigured
    case agentChatEndpointUnreachable
    case agentChatDone
    // 会话列表 / 会话内搜索（§9.1.16 缺口 ②③）
    case agentChatSessionsTitle
    case agentChatSessionsNew
    case agentChatSessionsEmpty
    case agentChatSessionsSkippedUnit
    case agentChatSessionTurnsUnit
    // 会话生命周期（FR-AGT-UX-SESS-001 界面接线）：归档 / 恢复 / 删除 / 导出 / 导入
    case agentChatSessionsImport
    case agentChatSessionsArchivedToggle
    case agentChatSessionsArchivedEmpty
    case agentChatSessionArchive
    case agentChatSessionRestore
    case agentChatSessionDelete
    case agentChatSessionExport
    case agentChatSessionArchived
    case agentChatSessionArchiveNoop
    case agentChatSessionRestored
    case agentChatSessionRestoreNoop
    case agentChatSessionDeleted
    case agentChatSessionExported
    case agentChatSessionImported
    case agentChatSessionLifecycleFailed
    case agentChatSessionLifecycleUnavailable
    case agentChatSessionNotFound
    case agentChatSessionOtherWorkspace
    case agentChatSessionNameConflict
    case agentChatSessionBadExportFile
    case agentChatSessionDeleteConfirmMessage
    case agentChatDailyQuotaExhausted
    // 运行策略（FR-AGT-OPS-OBS-002）：五项可配置 + 默认值 / 影响说明 + 改动留痕
    case agentRuntimeSection
    case agentRuntimeConcurrency
    case agentRuntimeConcurrencyHint
    case agentRuntimeTimeout
    case agentRuntimeTimeoutHint
    case agentRuntimeDailyQuota
    case agentRuntimeDailyQuotaHint
    case agentRuntimeNotify
    case agentRuntimeNotifyHint
    case agentRuntimeWhitelist
    case agentRuntimeWhitelistHint
    case agentRuntimeApproval
    case agentRuntimeApprovalHint
    case agentRuntimeApprovalAllow
    case agentRuntimeApprovalAsk
    case agentRuntimeApprovalDeny
    case agentRuntimeReason
    case agentRuntimeReasonPlaceholder
    case agentRuntimeSave
    case agentRuntimeSaved
    case agentRuntimeNoChange
    case agentRuntimeRejected
    case agentRuntimeHistoryTitle
    case agentRuntimeDegraded
    case agentRuntimeTodayUsage
    // `FR-AGT-LINK-EXT-003` 装卸面板（插件目录 / 已装 / 没装上 / 卸完还剩什么）
    case agentExtensionSection
    case agentExtensionDirectory
    case agentExtensionOpenFolder
    case agentExtensionRescan
    case agentExtensionEmpty
    case agentExtensionInstalled
    case agentExtensionSlot
    case agentExtensionProvides
    case agentExtensionDirectories
    case agentExtensionCommands
    case agentExtensionHooks
    case agentExtensionOwnedPaths
    case agentExtensionNone
    case agentExtensionUninstall
    case agentExtensionUninstallConfirmTitle
    case agentExtensionUninstallConfirmBody
    case agentExtensionUninstallAction
    case agentExtensionUninstalled
    case agentExtensionUninstallMissing
    case agentExtensionResidueClean
    case agentExtensionResiduePaths
    case agentExtensionResidueProcesses
    case agentExtensionResidueGrant
    case agentExtensionProblemsTitle
    case agentExtensionRejectionManifestUnreadable
    case agentExtensionRejectionSlotUnknown
    case agentExtensionRejectionSlotIsKernelFacet
    case agentExtensionRejectionProvidesKernelFacet
    case agentExtensionRejectionPermissionNotDeclared
    case agentExtensionRejectionProvidesEmpty
    case agentExtensionRejectionHookNotTighteningOnly
    case agentExtensionRejectionIDEmpty
    case agentConfigUnknownKey
    case agentConfigOutOfRange
    case agentConfigMissingReason
    case agentChatSearchToggle
    case agentChatSearchPlaceholder
    case agentChatSearchHitsUnit
    case agentChatSearchNoHits
    case agentSessionUnavailable
    // A4：审批单上的「预计影响行数」（§9.1.16）
    case agentApprovalRowsTitle
    case agentApprovalStatementsTitle
    case agentApprovalDatabaseNotSet
    case agentApprovalRowsUnit
    case agentApprovalRowsEstimating
    case agentApprovalRowsUnavailablePrefix
    case agentApprovalRowsNoConnection
    case agentApprovalRowsNotDataChange
    case agentApprovalRowsDialect
    case agentApprovalRowsNoAnswer
    case agentApprovalRowsQueryFailed
    case agentChatExpand
    case agentChatCollapse
    /// 详设 §3.34：吸顶条的提示（点击跳回这一轮的提问）。
    case agentChatStickyQuestionJump
    /// 详设 §3.39：底部浮动入口的文案（上翻后点它回到底部并恢复跟随）。
    case agentChatJumpToBottom
    /// `FR-AGT-UX-CONV-012` 的「显示思考段」：思考段的抬头（开关打开且真有内容时才画）。
    case agentChatThinkingTitle
    /// 详设 §3.33「思考区三态」：终态折成一行时的抬头（「思考过程 · 12 步 · 18.4s · 展开」）。
    case agentChatThinkingFoldTitle
    /// 步数（「12 步」）—— 思考区摘要要报「这一轮走了几步」。
    case agentChatStepsCount
    /// 详设 §3.33.4：一轮一个思考区，区内步骤边界的**轻分隔**（「第 3 步」极小字）。
    case agentChatThinkingStepLabel
    /// 详设 §3.33.4：Σ 行的口径说明（三项估算 —— 数字前带 `~`）。
    case agentChatUsageEstimatedNote
    /// 详设 §3.33.4：端点回报的总用量（**不进 Σ**，只作旁证）。
    case agentChatUsageReportedNote
    /// `FR-AI-31` ①：同一文件正有另一次写入 — 这一次没落盘。
    case agentChatWriteBusy
    /// `FR-AI-31` ①：批准之后文件被改过 — 不拿旧审批覆盖。
    case agentChatWriteStale
    /// 兑现那一步没成（写盘 / 路径 / 宿主没接）—— 与撤销那三种结局分开。
    case agentChatApplyFailed
    /// `FR-AI-31` ②：模型说完成但拿不出可复核的证据。
    case agentChatCompletionUnverified
    /// `FR-AI-31` ③：状态块那一行「长跑告警 · …」（%@ = 具体哪一档）。
    case agentStatusMonitor
    /// `FR-AI-31` ③：卡住——已 %@ 秒没有进展（阈值 %@）。
    case agentMonitorStalled
    /// `FR-AI-31` ③：空转——连续 %@ 跳同一形态。
    case agentMonitorSpinning
    /// `FR-AI-31` ③：反复重试——已重试 %@ 次。
    case agentMonitorRetryStorm
    /// `FR-AI-31` ③：配额将尽（已用 %@ / 上限 %@）。
    case agentMonitorBudget
    /// `FR-AI-31` ③：配额已用尽（已用 %@ / 上限 %@）。
    case agentMonitorBudgetOut
    /// `FR-AI-31` ③：卡住的可读提示（与读数那一行分开：读数在状态块，这句进消息流）。
    case agentChatMonitorStalled
    /// `FR-AI-31` ③：空转的可读提示。
    case agentChatMonitorSpinning
    /// `FR-AI-31` ③：反复重试的可读提示。
    case agentChatMonitorRetryStorm
    /// `FR-AI-31` ③：配额将尽的可读提示。
    case agentChatMonitorBudgetApproaching
    /// `FR-AI-31` ③：配额已用尽的可读提示。
    case agentChatMonitorBudgetExhausted
    /// `NFR-AI-04` + `FR-AI-31` ③：配额把这个请求拦在发送之前（%@ = 配额自己那句原因）。
    case agentChatQuotaStopped
    /// `FR-AI-18` ④：这一轮被用户停止（界面要标「用户取消」，不许原样印 `cancelled`）。
    case agentChatStopSpinning
    case agentChatStopCancelled
    /// `FR-AI-18` ②：到了步数上限（%d 跳）—— 如实停且报明上限值。
    case agentChatStopStepLimit
    /// `FR-AI-18` ③：到了令牌上限（%d）—— 停在发送之前。
    case agentChatStopTokenLimit
    /// `FR-AGT-TOOL-SYS-002`：这一轮**预算到点**（子代理的 `budgetSeconds`）—— 带着已有结论收尾。
    case agentChatStopDeadline
    /// **前置刹停**（`FR-AGT-CORE-LOOP-007`）：伤害性动作在执行前被拦下，带一句「停了什么」。
    case agentChatStopHarmful
    /// §5.3.8「加载中」那一档：已经开始跑、正文还没吐出第一个字时的**占位行**。
    case agentChatStreamingPlaceholder
    /// §5.3.8「错误」那一档：这一轮没跑成（原因由界面拼在它后面，模板里不放占位符）。
    case agentChatTurnFailed
    /// §5.3.8.1 ②：过程块折叠头的名字（`└─ ▼ 工具 (3)`）。
    case agentChatToolBlockTitle
    /// 详设 §3.33：工具块的**一行摘要**（默认形态：「56 次工具调用 · 8.2s · 展开」）。
    case agentChatToolSummary
    /// §5.3.8.1 ⑤：运行中常驻在输入框下面那一行中断提示。
    case agentChatInterruptHint
    /// §5.3.8.1 ④：状态行第一格（空闲 / 运行中）。
    case agentStatusReady
    case agentStatusComputing
    /// §5.3.8.1 ④：状态行最后一格（本端没有语音输入，如实写「关」）。
    case agentStatusVoiceOff
    /// `FR-AGT-UX-CONV-008` 主动通知的四档标题（页内提示条与系统通知共用同一份文案 ——
    /// 同一个判定不许在两处各写一句话）。
    case agentNotifyDoneTitle
    case agentNotifyFailedTitle
    case agentNotifyDecisionTitle
    case agentNotifyApprovalTitle
    /// 同上四档的正文（完成档带秒数，其余带一句话摘要）。
    case agentNotifyDoneBody
    case agentNotifyFailedBody
    case agentNotifyApprovalBody
    /// `FR-AGT-UX-CONV-009` 求助卡：三类「要什么」的抬头。
    case agentHelpKindGrant
    case agentHelpKindInformation
    case agentHelpKindManualAction
    /// 求助卡的三行（要什么 / 为什么 / 给完从哪接）与「为什么不能空手」的回落句。
    case agentHelpWhyPrefix
    case agentHelpResumeWith
    case agentHelpResumeWhole
    /// 求助卡的卡头与去处按钮。
    case agentHelpCardTitle
    case agentHelpCardDismiss
    /// 缺装配（宿主没接循环）与缺点点（没配端点）这两种求助的具体措辞。
    case agentHelpAskMissingLoop
    case agentHelpWhyMissingLoop
    case agentHelpResumeMissingLoop
    case agentHelpAskMissingEndpoint
    case agentHelpWhyMissingEndpoint
    case agentHelpResumeMissingEndpoint
    /// `FR-AGT-GUARD-COST-001` 门控挡下那一行：标题 + 强发按钮 + 放弃按钮。
    case agentGateRecallTitle
    case agentGateRecallForceSend
    case agentGateRecallDismiss
    /// 通知提示条的去处（「知道了」—— 只是收起这一条，不改任何状态）。
    case agentNotifyDismiss
    /// §5.3.8.1 ⑥：启动界面信息面的三格（可用工具 / 汇总 / 没有工作区）。
    case agentChatToolsAvailable
    case agentChatStartupSummary
    case agentChatWorkspaceNone
    case workspaceHomeBuildLine
    case workspaceHomeCopyright
    /// 版权行（2026-10-27 人类主人令）：© 2026 豆丫科技 · Doyah Tech。
    case appCopyright
    /// 开发者行的**值**：中文界面给中文名，英文界面给英文名。
    case appCopyrightHolder
    /// 开发者行的**标签**（用「开发者 / Developer」，**不用 Owner**）。
    case licAboutDeveloper
    case workspaceRecentFiles
    case workspaceRecentWorkspaces
    case workspaceConnections
    case workspaceRecentFilesEmpty
    case workspaceRecentWorkspacesEmpty
    case workspaceConnectionEmpty
    case workspaceOpenFileButton
    case workspaceChooseFolderButton
    case workspaceSaveButton
    case workspaceCloseTab
    case workspaceDirtyTag
    case workspaceEditorHint
    case workspacePreviewToggle
    // 网页预览（`FR-STD-WS-WEB-003`）：与 Markdown 预览同一套交互，另给「在浏览器页签中打开」这条出路。
    case workspaceHTMLPreviewToggle
    case workspaceHTMLPreviewRefresh
    case workspaceHTMLPreviewOpenInBrowser
    case workspaceOpenAsSource
    case workspacePreviewEmpty
    case workspacePreviewSkippedNotice
    case workspacePreviewSkippedLines
    case workspacePreviewUnparsedLines
    case workspacePreviewLineUnit
    // 缩进口径（`FR-STD-WS-EDIT-022`）：状态栏那一格 + 菜单里的四档话。
    case workspaceIndentSpacesLabel
    case workspaceIndentTabsLabel
    case workspaceIndentMenuHelp
    case workspaceIndentOriginDetected
    case workspaceIndentOriginChosen
    case workspaceIndentOriginFallback
    case workspaceIndentUseSpaces
    case workspaceIndentUseTabs
    case workspaceIndentWidth
    case workspaceIndentRedetect
    case workspaceIndentMixed
    case workspaceNoWorkspaceHint
    case workspaceLanguageLabel
    case workspaceHistoryLoadFailed
    case workspaceHistorySaveFailed
    // 会话恢复（FR-EDIT-43 · 队列 L-116）：快照读不动 / 存不下 / 页签引用的文件找不到了 / 未保存改动回来了
    case workspaceSessionLoadFailed
    case workspaceSessionSaveFailed
    case workspaceSessionMissingFiles
    case workspaceSessionUnsavedRestored
    // 关闭有未保存改动的页签：**弹确认框**（FR-EDIT-46，需求提出者 2026-10-03）
    case workspaceCloseConfirmTitle
    case workspaceCloseConfirmMessage
    case workspaceCloseSaveAndClose
    case workspaceCloseDiscardChanges
    case workspaceCloseCancel
    case workspaceOpenFailedDirectory
    case workspaceFileTooLarge
    case workspaceFileBinary
    // 图片按各自的视图打开（`FR-STD-WS-FS-008` ①）：超上限 / 打不开两种拒绝各一句。
    case workspaceImageTooLarge
    case workspaceImageUnreadable
    case workspaceOpenFailed
    case workspaceOpenedWithEncoding
    // 编码与换行（`FR-STD-WS-EDIT-023`）：打开提示 / 状态栏菜单 / 判定失败与保存失败各一句。
    case workspaceOpenedWithLineEnding
    case workspaceFormatMenuHelp
    case workspaceFormatPendingSave
    case workspaceFormatEncodingSection
    case workspaceFormatLineEndingSection
    case workspaceFormatRedetect
    case workspaceFormatRedetectFailed
    case workspaceSaveFormatFailed
    case workspaceFileSaved
    case workspaceSaveFailed
    // 代码格式化（FR-EDIT-39）：**如实说明用了哪一种**、认不出就说明为什么
    case workspaceFormatMenuItem
    case workspaceFormatNoFile
    /// 图片页上按格式化（`FR-STD-WS-FS-008` ①）：图片没有文本，不能落到「没有这个语言的格式化器」。
    case workspaceFormatNoText
    case workspaceFormatDone
    case workspaceFormatUnchanged
    case workspaceFormatEngineBuiltin
    case workspaceFormatRefusedUnknown
    case workspaceFormatRefusedNoFormatter
    case workspaceFormatFailed
    /// 页签条上那一枚按钮的**可见文字**（内测清单 `#2`：只有图标时按名字找不到入口）。
    case workspaceFormatLabel
    // 代码编辑器（FR-EDIT-36）：补全候选的说明文字与常用片段说明
    case codeDetailKeyword
    case codeDetailBuiltin
    case codeDetailSnippet
    case codeDetailDocument
    case codeDetailLog
    case codeDetailFunction
    case codeDetailArrow
    case codeDetailLoop
    case codeDetailException
    case codeDetailImport
    case codeDetailRequest
    case codeDetailType
    case codeDetailClass
    case codeDetailQuery
    case codeDetailCondition
    case codeDetailInsert
    case codeDetailUpdate
    case codeDetailDelete
    case codeDetailCreateTable
    case codeDetailJoin
    case codeDetailTemplate
    case codeDetailElement
    case codeDetailLink
    case codeDetailImage
    case codeDetailInput
    case codeDetailList
    case codeDetailListItem
    case codeDetailLayout
    case codeDetailCenter
    case codeDetailMedia
    case codeDetailObject
    case codeDetailArray
    case codeDetailEntry
    case codeDetailMap
    case codeDetailHeading
    case codeDetailCodeBlock
    case codeDetailTable
    case terminalRestart
    case terminalClearScrollback
    case terminalCursorStyle
    case terminalCursorBlink
    case terminalCursorHint
    case terminalShortcutHint
    case terminalSandboxNotice
    case terminalCursorBlock
    case terminalCursorBar
    case terminalCursorUnderline
    case terminalCursorBlinking
    case terminalCursorSteady
    case terminalStopped
    // L-84（终端多会话 / 页签）：Core 只出逻辑、不出文案 —— 页签相关的每一句人话都在这里。
    // ㈠（Core 侧）先把文案登记好，㈡（界面接线）直接用，避免界面侧出现裸字面量。
    case terminalTabNew
    case terminalTabClose
    case terminalTabRename
    case terminalTabExited
    case terminalTabUntitled
    case terminalTabCloseConfirmTitle
    case terminalTabCloseConfirmMessage
    case terminalTabCloseConfirmAction
    // ㈡（界面接线）新增的三句：最后一个页签不许关的说法 / 退出码 / 页签快捷键怎么念。
    case terminalTabLastTabHint
    case terminalTabExitedCode
    case terminalTabShortcutHint
    case terminalTabRenameMessage
    // 终端二级工具条**右侧**那四枚常用动作（人类主人 2026-10-08 原话：「右侧是常用的工具按钮，
    // 比如一键启动 dsh-tui、Hermes，清除终端会话窗口内容，重启终端等操作」）。
    // 四枚都是**图标按钮**（口径：不许文字按钮），所以这里每一条都是**鼠标停上去的提示**；
    // 重启那一族另有三句给二次确认框（不许静默杀进程）。
    case terminalLaunchDshTUI
    case terminalLaunchHermes
    case terminalClearBuffer
    case terminalRestartTab
    case terminalRestartConfirmTitle
    case terminalRestartConfirmMessage
    case terminalRestartConfirmAction

    // 系统级菜单的语言需要重启才跟随（macOS 在进程启动时固定 AppKit 的本地化）
    case relaunchTitle
    case relaunchMessage
    case relaunchMessageUnsaved
    case relaunchNow
    case relaunchLater

    // 连接列表 / 侧边栏
    case connectionListTitle
    case connectionListEmpty
    case connectionUntitled
    case connectionNew
    case objectTreeSectionTitle
    case objectTreeSelectPrompt

    // 连接表单
    case connectionFormNew
    case connectionFormEdit
    case connectionFormName
    case connectionFormDbType
    case connectionFormHost
    case connectionFormPort
    case connectionFormDatabase
    case connectionFormUsername
    case connectionFormPassword
    case connectionFormPasswordKeep
    case connectionFormSSLMode
    /// R-53：载入时把方言不支持的模式收敛掉了，**得说一声**。
    case connectionFormSSLModeAdjusted
    /// R-53：这个方言的 SSL 模式比 PostgreSQL 少（MySQL 系没有 `allow`）。
    case connectionFormSSLModeNarrowed
    case connectionFormTimeout
    case connectionFormTest
    case connectionFormTesting
    case connectionFormConnecting
    case connectionFormConnected
    case connectionFormFailed

    // 驱动报错但**不是连接类**（R-60）：中性归因。每个码只说这一族自己的方向 ——
    // 不许出现「连接失败 / 确认主机、端口、库名、用户名」（那正是 R-60 的缺陷：
    // 用户被指去查网络与口令，而真实原因与它们无关）。
    case nonConnectionCancelled
    case nonConnectionCancelledAdvice
    case nonConnectionClosedBySession
    case nonConnectionClosedBySessionAdvice
    case nonConnectionPoolClosed
    case nonConnectionTooManyParameters
    case nonConnectionInternalAdvice
    case nonConnectionDecodeFailure
    case nonConnectionDecodeAdvice
    case nonConnectionProtocolMismatch
    case nonConnectionProtocolMismatchAdvice
    case nonConnectionCommandTag
    case nonConnectionListenChannel
    case nonConnectionListenChannelRelease
    case nonConnectionListenAdvice
    case nonConnectionCodeSuffix
    case nonConnectionServerCancelled
    case nonConnectionServerCancelledAdvice
    case nonConnectionUnclassified
    case nonConnectionUnclassifiedAdvice
    /// 服务端原话（带 SQLSTATE 的查询类错误：表不存在 / 语法错…）—— **只端原话，不归类**。
    case serverSideSaid
    case connectionFormCopyFullError
    case connectionFormErrorTruncated

    // 查询工作区
    case workspaceNoTabsTitle
    case workspaceNoTabsDescription
    case workspaceNoConnectionTitle
    case workspaceNoConnectionDescription
    case workspaceTabTitle
    case workspaceDelimiter
    case workspaceMoreDiagnostics

    // 服务器 / 数据库上下文栏
    case contextServer
    case contextServerHelp
    case contextDatabase
    case contextDatabaseHelp

    // 查询工具栏
    case toolbarSaveQueryHelp
    case toolbarSavedQueriesEmpty
    case toolbarSavedQueriesHelp
    case toolbarExecuteHelp
    case toolbarStopHelp
    case toolbarStopIdleHelp
    case toolbarCheckHelp

    // 保存查询表单
    case saveQueryTitle
    case saveQueryName
    case saveQueryDuplicate
    case saveQueryOverwrite

    // 结果区
    case resultTitle
    case resultPickerItem
    case resultSize
    case resultNoResultSet
    case resultAffectedRows
    case resultTruncated
    case resultTruncatedTag
    case resultExecuting
    case resultEmptyTitle
    case resultEmptyDescription

    // 结果区：表头排序（FR-RES-08）
    case resultCopyAs
    case resultSortHelp
    case resultSortClear

    // 结果区：筛选条（FR-RES-09）
    case resultFilterAdd
    case resultFilterColumn
    case resultFilterValue
    case resultFilterRemove
    case resultFilterClear
    case resultFilterCaseSensitive
    case resultFilterClientOnlyNote
    case resultFilterGenerateWhere
    case resultFilterWhereInjected
    case resultFilterWhereAlreadyPresent
    case resultFilterWhereFailed

    // 结果区：筛选运算符
    case filterOpContains
    case filterOpNotContains
    case filterOpEquals
    case filterOpNotEquals
    case filterOpGreaterThan
    case filterOpGreaterThanOrEqual
    case filterOpLessThan
    case filterOpLessThanOrEqual
    case filterOpIsEmpty
    case filterOpIsNotEmpty

    // 结果区：分页条（FR-RES-10）
    case resultPageIndicator
    case resultPageSize
    case resultPageAll
    case resultPageFirst
    case resultPagePrevious
    case resultPageNext
    case resultPageLast
    case resultPageClientOnlyNote

    // 按条件浏览 / 统计行数（FR-DATA-02）
    case browseSheetTitle
    case browseSheetServerSideNote
    case browseSheetWhere
    case browseSheetWherePlaceholder
    case browseSheetOrderBy
    case browseSheetOrderByPlaceholder
    case browseSheetLimit
    case browseSheetOffset
    case browseSheetPreview
    case browseSheetHint
    case browseSheetBrowse
    case browseSheetCount
    case browseSheetRefused
    case browseSheetBrowsing
    case browseSheetCounting

    // 查看 DDL（FR-META-13）
    case treeDDLUnsupported
    case treeDDLEmpty
    case treeDDLReady

    // 连接配置迁移（FR-CONN-10）
    case connectionEnvProduction
    case connectionEnvStaging
    case connectionEnvTesting
    case connectionEnvDevelopment
    case connectionEnvironmentLabel
    case connectionEnvironmentNone
    case connectionColorLabel
    case connectionColorNone
    case connectionProductionBadgeHelp
    case connectionMigrated
    case connectionNewerVersionKept

    // 事务模式（FR-EXEC-15）
    case commandNewQuery
    case commandExecute
    case commandStop
    case commandCheck
    case commandFormat
    case commandExecutionPlan
    case commandFind
    case commandReplace
    case commandGoToLine
    case commandExportCSV
    case commandExportJSON
    case commandBrowseRows
    case commandTableDDL
    case commandSessions
    case commandLocks
    case commandSwitchConnection
    case commandAgentSQL
    case commandSyntheticData
    case commandEgressLog
    case commandHelp
    case paletteCategoryQuery
    case paletteCategoryResult
    case paletteCategoryObject
    case paletteCategoryServer
    case paletteCategoryAgent
    /// 「笔记」那一组命令（`N-UI-4`：进笔记面时菜单栏多出的那个菜单里的命令，同样住 ⌘K 面板）。
    case paletteCategoryNotes
    case paletteCategoryHelp
    // 命令面板的搜索范围（队列 `L-170`：只两类 —— 当前工作区的文件 + 自带命令）
    case commandPaletteCommandsGroup
    case paletteCategoryWorkspaceFile
    case paletteWorkspaceSearching
    case paletteWorkspaceFilesTruncated
    case commandGoToLineHint
    case commandPalettePlaceholder
    case commandPaletteNoMatch
    case commandPaletteHint
    // 全库对象搜索（FR-META-12 界面）
    case objectSearchTitle
    // 例行候选面板（FR-AI-14 的界面入口）
    case routineCandidatesTitle
    case routineCandidatesHint
    case routineCandidatesEmpty
    case routineCandidatesBlockedTitle
    case routineCandidatesVeto
    case routineCandidatesVetoed
    case routineCandidatesInsert
    case objectSearchPlaceholder
    case objectSearchHint
    case objectSearchNoMatch
    case objectSearchTruncated
    case objectSearchBrowse
    case objectSearchResultCount
    case objectSearchUnsupported
    case objectSearchKindTable
    case objectSearchKindView
    case objectSearchKindColumn
    case objectSearchKindFunction
    case objectSearchKindOther
    // 行详情侧栏（FR-DATA-05 界面）
    case rowDetailTitle
    case rowDetailNoSelection
    case rowDetailCopyValue
    // 命令面板需要"先选一个对象"时的提示
    case paletteNeedsTreeObject
    case queryParameterTitle
    case queryParameterHint
    case queryParameterName
    case queryParameterValue
    case queryParameterType
    case queryParameterRun
    case queryParameterMissing
    case queryParameterUnused
    case queryParameterEmpty
    case syntheticTitle
    case syntheticRows
    case syntheticSeed
    case syntheticColumns
    case syntheticPreview
    case syntheticPreviewEmpty
    case syntheticGenerate
    case syntheticExport
    case syntheticWrite
    case syntheticWritePending
    case syntheticWriteDenied
    case syntheticWriteDone
    case syntheticExported
    case syntheticInsertFailed
    case syntheticSpecIssue
    case syntheticAutoSpecNote
    case syntheticOverwrite
    /// 列规则的人话描述（队列 L-60 读图产出）：`describe(_:)` 原先把「字符 / 位 / 项 / 近 N 天」
    /// **写死在 `App/` 的字符串插值里** ⇒ 英文界面上印出中文（`text(8…24 字符)`）。
    /// 文案进语言表，规则名与括号形状各语言自己写。
    case syntheticRuleDecimal
    case syntheticRuleText
    case syntheticRuleWeighted
    case syntheticRuleDateWithin
    case syntheticRuleTimestampWithin
    case sessionTitle
    case sessionRefresh
    case sessionPermissionNote
    case sessionLoading
    case sessionEmpty
    case sessionCount
    case sessionWaiting
    case sessionElapsed
    case sessionCancelStatement
    case sessionCancelStatementHelp
    case sessionTerminate
    case sessionTerminateHelp
    case sessionTerminateConfirmTitle
    case sessionTerminateConfirm
    case sessionTerminateConfirmMessage
    case sessionLoadFailed
    case sessionUnsupported
    case sessionSignalUnsupported
    case sessionSignalDenied
    /// 拒绝终止「自己这条连接」的会话（会话管理面：掐了它等于自断）
    case sessionOwnRefused
    case sessionTerminated
    case sessionStatementCancelled
    case transactionModeAuto
    case transactionModeManual
    case transactionCommit
    case transactionRollback
    case transactionOpenBadge
    case transactionAbortedBadge
    case transactionCommitted
    case transactionRolledBack
    case transactionBeginFailed
    case transactionRolledBackOnLeave
    case transactionRefusedNotManual
    case transactionRefusedNothing
    case transactionRefusedAborted
    case transactionRefusedOpen
    case transactionHelp

    // 对象树
    case treeLoading
    case treeLoadingObjects
    case treeLoadFailed
    case treeEmpty
    case treeRefreshHelp
    case treeEmptyServer
    case treeEmptyDatabase
    case treeEmptyDatabaseGBase
    /// 方言**未知**时的兜底（还没加载完 / 刚清空）：不许冒充 PostgreSQL 说"schema"。
    case treeEmptyDatabaseUnknown
    case treeEmptySchema
    case treeEmptyTable
    case treeEmptyGeneric
    case treeGroupByType
    case treeGroupHierarchy
    case treeGroupTable
    case treeGroupView
    case treeGroupSequence
    case treeGroupFunction
    case treeGroupOther

    // 服务器 / 库级管理（T-52）
    case objectTreeMenuDatabaseProperties
    case objectTreeMenuDropDatabase
    case objectTreeMenuPrivileges
    case objectTreeMenuLocks
    case dbPropsTitle
    case dbPropsOwner
    case dbPropsConnectionLimit
    case dbPropsAllowConnections
    case dbPropsUnchanged
    case dbPropsAllow
    case dbPropsDeny
    case dbPropsParameter
    case dbPropsParameterName
    case dbPropsParameterValue
    case dbPropsPreview
    case dbPropsEmpty
    case dbPropsInvalid
    case dbPropsApply
    case dbPropsSucceeded
    case dbPropsFailed
    case dbPropsUnsupported
    case dropDbTitle
    case dropDbWarning
    case dropDbTypeToConfirm
    case dropDbConfirm
    case dropDbSucceeded
    case dropDbFailed
    case dropDbActiveConnections
    case dropDbCurrentDatabase
    case dropDbNotExist
    case dropDbNoPrivilege
    case privilegeTitle
    case privilegeRole
    case privilegeLoad
    case privilegeEmpty
    case privilegeUnsupported
    case privilegeInvalidRole
    case privilegeColumnObject
    case privilegeColumnGrantee
    case privilegeColumnPrivilege
    case privilegeColumnGrantOption
    case privilegeGrantSection
    case privilegeObjectKind
    case privilegeObjectName
    case privilegeSchema
    case privilegePrivileges
    case privilegeGrantee
    case privilegeWithGrantOption
    case privilegePreview
    case privilegeInvalid
    case privilegeGrant
    case privilegeRevoke
    case privilegeSucceeded
    case privilegeFailed
    case lockTitle
    case lockRefresh
    case lockEmpty
    case lockUnsupported
    case lockPermissionHint
    case lockColumnPid
    case lockColumnBlockedBy
    case lockColumnUser
    case lockColumnDatabase
    case lockColumnLock
    case lockColumnWaiting
    case lockGranted
    case lockWaitingState
    case lockShowBlocker
    case lockFailed
    case commonClose

    // 智能体设置（FR-AI-01）
    case menuAgent
    case menuAgentQQScan
    case menuAgentSettings
    case agentSettingsTitle
    case agentEnabled
    case agentEnabledHint
    case agentEndpoint
    case agentEndpointPlaceholder
    // 端点判定三档 + 不可用的五种原因（`NFR-ALL-GATE-AI-006` ③）：
    // 这三种处境原先被压成一句「否（需要 API Key）」，报错指不准方向。
    case agentEndpointVerdictLocal
    case agentEndpointVerdictRemote
    case agentEndpointVerdictUnusable
    case agentEndpointProblemEmpty
    case agentEndpointProblemMissingScheme
    case agentEndpointProblemUnsupportedScheme
    case agentEndpointProblemMissingHost
    case agentEndpointProblemMalformed
    case agentModel
    case agentModelPlaceholder
    case agentTimeout
    case agentScopeSection
    case agentScopeTaskScope
    case agentScopeAskEach
    case agentScopeFootnote
    case agentQuotaSection
    case agentMaxRequests
    case agentMaxOutputTokens
    case agentMaxTotalTokens
    case agentQuotaUsage
    case agentQuotaUsageDegraded
    case agentQuotaReset
    case agentQuotaResetDone
    case agentAPIKey
    case agentProfileSection
    case agentProfileAdd
    case agentProfileDelete
    case agentProfileLastOne
    // 多档配置面的其余几枚（`FR-AI-32`）：改名 / 复制 / 逐档测试 / 上限 / 回落提示。
    case agentProfileName
    case agentProfileNameEmpty
    case agentProfileDuplicate
    case agentProfileTest
    case agentProfileLimitReached
    case agentProfileDeletedFellBack
    case agentProfileKeyHint
    case agentProfileOperationFailed
    /// 测试连接的四档结论（`AgentConnectionOutcome`）+「没发请求」那一档。
    case agentConnectionSuccess
    case agentConnectionUnauthorized
    case agentConnectionTimeout
    case agentConnectionUnexpected
    case agentConnectionNotAttempted
    /// 测试连接的两段提示词（**给模型读**的，界面不显示）。
    case agentConnectionProbeSystemPrompt
    case agentConnectionProbeUserPrompt
    /// 模型候选拉取（`/models`）。
    case agentModelListFetch
    case agentModelListFetched
    case agentModelListUnavailable
    case agentModelListMalformed
    case agentAPIKeyConfigured
    case agentAPIKeyMissing
    case agentAPIKeyClear
    // IM 通道的配置面（`FR-AGT-LINK-CHAN-003`）：凭据放置点只说「放哪、配没配」，
    // 不承诺能连上 —— 传输层落地前这一格不许画成「已连接」。
    case agentIMSection
    case agentIMAppID
    case agentIMSecret
    case agentIMSecretConfigured
    case agentIMSecretMissing
    case agentIMSecretKeepHint
    case agentIMClear
    case agentIMSave
    case agentIMAppIDEmpty
    case agentIMAppIDNotNumeric
    case agentIMAppIDTooLong
    case agentIMSecretEmpty
    case agentIMSecretHasWhitespace
    case agentIMSaved
    case agentIMCleared
    // IM 通道的**配置面**（`FR-AGT-LINK-CHAN-003` 的「能配 / 能看状态 / 能测」那一节）。
    // 2026-10-28 ★0：网关端点 / 机器人标识两族键随「地址由程序自己取」作废，
    // 换成「环境 + 自建中继（高级）」+ 取 token / 取地址失败的那一族。
    case agentIMRelayURLMalformed
    case agentIMRelayURLNotWebSocket
    case agentIMRelayURLMissingHost
    case agentIMRelayURLHasWhitespace
    case agentIMFieldRelayURL
    case agentIMTokenPreview
    case agentIMFieldEnvironment
    case agentIMFieldAppID
    case agentIMFieldSecret
    case agentIMEnvironmentNone
    case agentIMEnvironmentProduction
    case agentIMEnvironmentSandbox
    case agentIMEnvironmentHint
    case agentIMRelayAdvanced
    case agentIMRelayHint
    case agentIMOpenPlatform
    case agentIMOpenPlatformHint
    case agentIMSandboxHint
    case agentIMQQEnvironmentMissing
    case agentIMQQAppIDMissing
    case agentIMQQSecretMissing
    case agentIMQQNetworkFailed
    case agentIMQQResponseNotJSON
    case agentIMQQCredentialsRejected
    case agentIMQQPermissionDenied
    case agentIMQQRateLimited
    case agentIMQQServerFailed
    case agentIMQQTokenMissing
    case agentIMQQRejected
    case agentIMQQGatewayDiscovered
    case agentIMQQGatewayFallback
    case agentIMQQGatewayRelay
    case agentIMStatusUnconfigured
    case agentIMStatusReady
    case agentIMStatusConnecting
    case agentIMStatusOnline
    case agentIMStatusWaiting
    case agentIMStatusStopped
    case agentIMReasonConnectFailed
    case agentIMReasonReceiveFailed
    case agentIMReasonHeartbeatLost
    case agentIMReasonSendFailed
    case agentIMReasonStopped
    case agentIMReasonReceiveDisabled
    case agentIMReasonSettingsChanged
    case agentIMReasonUnknown
    case agentIMTestReachable
    case agentIMTestOpenFailed
    case agentIMTestSendFailed
    case agentIMTestNoResponse
    case agentIMTestNotReady
    case agentIMConnect
    case agentIMDisconnect
    case agentIMTest
    case agentIMReceiveTasks
    case agentIMReceiveTasksHint
    case agentIMInboundReceived
    case agentIMInboundReplied
    case agentIMReplyAwaitingApproval
    case agentIMReplyUnavailable
    /// 跑完了但没有可读正文（**不是**「没跑起来」）。
    case agentIMReplyNoText
    case agentIMReplyTruncated
    case agentIMReplyTaskFailed
    /// 入站附件回执（需求 ⑫：收到 N 个附件必须说清）。
    case agentIMAttachmentReceipt
    case agentIMAttachmentMissing
    /// 最小命令层（需求 ⑭）。
    case agentIMCommandStopped
    case agentIMCommandNotRunning
    case agentIMCommandStatus
    case agentIMStatusRunning
    case agentIMStatusIdle
    case agentIMCommandUnknown
    /// 媒体出站的两档拒收（需求 ⑫）。
    case agentIMMediaLinkNotAllowed
    case agentIMMediaUnreadable
    /// 主动消息失败三档（需求 ⑭）。
    case agentIMFailureQuota
    case agentIMFailureTransient
    case agentIMFailureNetwork
    /// 审批按钮的两种标签（内联按钮）。
    case agentIMButtonApprove
    case agentIMApprovalRequest
    case agentIMButtonReject
    /// 收到即回的 ack（**先让人知道「活着」**，而不是对着空白等几分钟）。
    case agentIMAck
    /// 跑的中途那一行：等模型出话（第 %lld 步 · 已跑 %@）。
    case agentIMProgressThinking
    /// 跑的中途那一行：正在跑某个工具（第 %lld 步 · 正在 %@ · 已跑 %@）。
    case agentIMProgressTool
    /// 本轮超过等待上限**但还在跑**（不是失败，也不是没结论）。
    case agentIMReplyStillRunning
    case agentIMReasonBusy
    case agentIMReasonNoWorkspace
    case agentIMReasonNoAnswer
    case agentIMReasonNoRunner
    /// 这一轮**没开跑**（端点没配 / 门控挡下 / 配额用完）—— 真原因在桌面面板那一句里。
    case agentIMReasonNotStarted
    /// 跑完了但没有可读正文（工具轮没给结论）。
    case agentIMReasonNoText
    /// 逾期补发时同样没有正文 —— 带上步数与最后一步，别只丢一句「没有正文」。
    case agentIMLateNoText
    case agentIMSendDelivered
    case agentIMSendNotReady
    case agentIMSendUnauthorized
    case agentIMSendForbidden
    case agentIMSendRateLimited
    case agentIMSendServerFailed
    case agentIMSendNotJSON
    case agentIMSendRejected
    case agentIMSendNetworkFailed
    case agentIMSelfCheck
    case agentIMSelfCheckReady
    case agentIMSelfCheckNoConfig
    case agentIMSelfCheckNoAppID
    case agentIMSelfCheckBadAppID
    case agentIMSelfCheckNoSecret
    case agentIMSelfCheckNoEnvironment
    // 状态页四读数（`FR-AGT-LINK-CHAN-003` ⑥：连接 / 上次成功收发 / 待发条数 / 最近失败）。
    case agentIMReadingConnection
    case agentIMReadingDelivery
    case agentIMReadingQueue
    case agentIMReadingFailure
    case agentIMReadingNoTraffic
    case agentIMReadingTimes
    case agentIMReadingPending
    case agentIMReadingNoFailure
    case agentIMReadingFailureLine
    /// 失败落在哪一环（自检五环与状态页共用同一套名字）。
    case agentIMStageConfiguration
    case agentIMStageConnect
    case agentIMStageReceive
    case agentIMStageSend
    case agentIMStageRun
    /// 审批闸的四档「为什么要桌面批」。
    case agentIMGateIrreversible
    case agentIMGateOutbound
    case agentIMGateCredential
    case agentIMGateOutsideWorkspace
    /// 被审批闸挡下时回给手机的人话（说清「去哪批」）。
    case agentIMReplyNeedsDesktopApproval
    /// 阶段转折的两行（停在审批 / 收尾）。
    case agentIMProgressAwaiting
    /// 等确认那一档**带上被拦的命令**（手机那头据此决定去不去桌面点）。
    case agentIMProgressAwaitingTool
    /// 等确认那一档**带上一次性码**（不在电脑前时回「批准 <码>」）。
    case agentIMProgressAwaitingCode
    /// IM 侧「批准 / 拒绝」那一组回话（主人不在电脑前时唯一的放行通道）。
    /// 超时之后的心跳（「我还活着」），别让手机那头在长跑里一片死寂。
    case agentIMHeartbeat
    case agentIMApprovalDone
    case agentIMApprovalRejected
    case agentIMApprovalWrongCode
    case agentIMLaunchAtLogin
    case agentIMLaunchAtLoginHint
    case agentIMLaunchAtLoginOn
    case agentIMLaunchAtLoginOff
    case residencyStatusItemTip
    case residencyOpenWindow
    case residencyQuit
    case agentIMLaunchAtLoginNeedsApproval
    case agentIMLaunchAtLoginUnavailable
    case agentIMLaunchAtLoginFailed
case agentIMApprovalAlreadyUsed
    case agentIMApprovalExpired
    case agentIMApprovalNone
    case agentIMProgressFinalizing
    // 五环自检（`FR-AGT-LINK-CHAN-003` ⑨：逐环读数，失败了指到哪一环）。
    case agentIMSelfCheckRingConfiguration
    case agentIMSelfCheckRingToken
    case agentIMSelfCheckRingHandshake
    case agentIMSelfCheckRingReceive
    case agentIMSelfCheckRingSend
    case agentIMSelfCheckRingPassed
    case agentIMSelfCheckRingFailed
    case agentIMSelfCheckRingBlocked
    case agentIMSelfCheckConfigDetail
    case agentIMSelfCheckTokenDetail
    case agentIMSelfCheckHandshakeDetail
    case agentIMSelfCheckReceiveDetail
    case agentIMSelfCheckSendDetail
    case agentIMSelfCheckFailedAt
    case agentIMSelfCheckPassedCount
    case agentIMSelfCheckNotRun
    case agentIMSelfCheckProbeTimeout
    case agentTabModel
    case agentTabRuntime
    case agentTabIM
    case agentTabExtensions
    case agentTabDisplay
    // **对话记忆**（`FR-AGT-KNOW-MEM-003` 的面板与结论行）
    case menuAgentMemory
    case agentMemoryTitle
    case agentMemoryHint
    case agentMemoryEmpty
    case agentMemoryNoWorkspace
    case agentMemoryWorkspace
    case agentMemoryConnection
    case agentMemoryAllConnections
    case agentMemoryIndexOn
    case agentMemoryIndexOff
    case agentMemoryIndexStale
    case agentMemoryRebuildIndex
    case agentMemoryClearAll
    case agentMemoryClearConfirmTitle
    case agentMemoryClearConfirmMessage
    case agentMemorySkipped
    case agentMemoryMissingHeader
    case agentMemoryWorkspaceMismatch
    case agentMemoryUseCount
    case agentMemoryKept
    case agentMemoryForgotten
    case agentMemoryReasonLabel
    case agentMemorySource
    case agentMemoryKindRoutine
    case agentMemoryKindTroubleshooting
    case agentMemoryKindPinned
    case agentMemoryKindGeneral
    case agentMemoryNoticeRemembered
    case agentMemoryNoticeMerged
    case agentMemoryNoticeTruncated
    case agentMemoryNoticeEvicted
    case agentMemoryNoticeRefusedRows
    case agentMemoryNoticeRefusedSecrets
    case agentMemoryNoticeNeedsConfirmation
    case agentMemoryNoticeDeleted
    case agentMemoryNoticeDeletedIndexStale
    case agentMemoryNoticeNotFound
    case agentMemoryNoticeCleared
    case agentMemoryNoticeIndexRebuilt
    case agentMemoryNoticeFailed
    // **联网检索**（`FR-AGT-TOOL-INGEST-004` 的设置面）
    case agentWebSearchSection
    case agentWebSearchBackend
    case agentWebSearchBackendAuto
    case agentWebSearchBackendBing
    case agentWebSearchKey
    case agentWebSearchKeyHint
    case agentWebSearchCurrent
    case agentWebSearchSave
    case agentIMQRInlineHint
    case agentIMQRButton
    case agentIMQRTitle
    case agentIMQRHint
    case agentIMQRStarting
    case agentIMQRWaiting
    case agentIMQRExpired
    case agentIMQRDone
    case agentIMQRRestart
    case agentIMQRNoNode
    case agentIMQRNoBridge
    case agentIMQRExited
    case agentLocalEndpointHint
    case agentStatusSection
    case agentSave
    case agentSaved
    case agentSaveFailed
    case agentInvalidHint
    // 提供商预设（FR-AI-01 的配置面 · 队列 L-146）
    case agentProvider
    case agentProviderHint
    case agentModelPresetHint
    case agentProviderOpenAI
    case agentProviderAnthropic
    case agentProviderDeepSeek
    case agentProviderQwen
    case agentProviderZhipu
    case agentProviderMoonshot
    case agentProviderVolcano
    case agentProviderSiliconFlow
    case agentProviderOpenRouter
    case agentProviderGroq
    case agentProviderMistral
    case agentProviderXAI
    case agentProviderGemini
    case agentProviderOllama
    case agentProviderVLLM
    case agentProviderCustom

    // 自然语言 → SQL（FR-AI-02）
    case menuAgentGenerateSQL
    case agentSQLTitle
    case agentSQLInstruction
    case agentSQLInstructionPlaceholder
    case agentSQLIncludeTables
    case agentSQLIncludeStatement
    case agentSQLPayload
    case agentSQLPayloadNote
    case agentSQLGenerate
    case agentSQLResult
    case agentSQLExplanation
    case agentSQLGuard
    case agentSQLNotExecuted
    case agentSQLInsertNewTab
    case agentSQLCopy
    case agentSQLCopied
    case agentSQLFailed
    case agentSQLNoInstruction
    case agentSQLNoTables
    case agentSQLSubmit
    case agentSQLSubmittedPending
    case agentSQLSubmittedAuto
    case agentSQLDenied

    // 执行审批与审计（FR-AI-09 / NFR-AI-03）
    case menuAgentAudit
    case agentApprovalConnectionMismatch
    case menuOpenFile
    case menuNewBrowserTab
    case browserTitle
    case relaunchBlocked
    case browserRestoredTitle
    case browserRestoredHint
    case browserAddressPlaceholder
    case browserBack
    case browserForward
    case browserReload
    case browserStop
    case browserEmptyHint
    // 浏览器导航策略的**拒绝理由**（队列 `L-154`）：这些是用户可见的整句，
    // 语言由调用方给（`decide(…language:)`），Core 自己不挑语言 —— 见 R-45 / FR-DATA-04。
    case browserBlockNoAddress
    case browserBlockAutoRemote
    case browserBlockAutoLocalFile
    case browserBlockIncompleteLocalFile
    case browserBlockSchemeNotAllowed
    case browserSchemeUnknown
    case browserBlockMissingHost
    case browserAddressEmpty
    case browserAddressUnparsable
    case browserPopupBlockedNoURL
    case browserPopupBlockedNotice
    case browserCertificateExpired
    case browserCertificateHostnameMismatch
    case browserCertificateUntrustedAnchor
    case browserCertificatePrompt
    case browserNeedsSystemBrowser
    // 网页文件在编辑器内的预览（`FR-STD-WS-WEB-003`）：打不开的原因 + 页面里越界请求的原因。
    // 与上面那族同一口径 —— 语言由调用方给，Core 自己不挑语言。
    case htmlPreviewNeedsSavedFile
    case htmlPreviewFileMissing
    case htmlPreviewPathIsDirectory
    case htmlPreviewRootDirectoryRefused
    case htmlPreviewEmptyAddress
    case htmlPreviewRemoteBlocked
    case htmlPreviewSchemeBlocked
    case htmlPreviewResourceOutsideRoot
    case menuEgressLog
    case egressColumnTime
    case egressColumnKind
    case egressColumnTarget
    case egressColumnOrigin
    case egressColumnOutcome
    case egressTitle
    case egressFilterAll
    case egressFilterHint
    case egressSubtitle
    case egressEmpty
    case egressClear
    case egressClearConfirmTitle
    case egressClearConfirmMessage
    case egressCleared
    case egressExportCSV
    case egressExportJSON
    case egressExported
    case egressExportEmpty
    case egressExportFailed
    case egressKindAgentModel
    case egressKindBrowser
    case egressKindExternalProgram
    case egressKindUpdateCheck
    case egressOutcomeAllowed
    case egressOutcomeDenied
    case egressOutcomeFailed
    case egressCount
    case agentAuditTitle
    case agentAuditRefresh
    case agentAuditClear
    case agentAuditClearConfirmTitle
    case agentAuditClearConfirmMessage
    case agentAuditCleared
    case agentAuditExportJSON
    case agentAuditExportCSV
    case agentAuditExport
    case agentAuditExported
    case agentAuditExportFailed
    case agentAuditExportEmpty
    case agentAuditEmpty
    case agentAuditFilteredEmpty
    case agentAuditFilterOutcome
    case agentAuditFilterAll
    case agentAuditFilterConnection
    case agentAuditFilterSearch
    case agentAuditRecords
    case agentAuditRecordsCount
    case agentAuditColumnTime
    case agentAuditColumnConnection
    case agentAuditColumnStatement
    case agentAuditColumnModel
    case agentAuditColumnOutcome
    case agentAuditOriginModelCall
    /// 审计里「这条是用户可见的自动化决定」的来源档（门控 / 通知 / 求助卡）。
    case agentAuditOriginNotice
    case agentAuditColumnDuration
    case agentAuditColumnGuard
    case agentAuditSelectHint
    case agentAuditGuardNone
    case agentAuditRedactedHint
    case agentAuditLoadFailed

    // 逐次审批（FR-AI-09）
    case agentApprovalSection
    case agentApprovalEmpty
    case agentApprovalTitle
    case agentApprovalMessage
    case agentApprovalApprove
    case agentApprovalReject
    case agentApprovalNote
    case agentApprovalReview
    case agentApprovalPendingCount
    case agentApprovalApproved
    case agentApprovalRejected
    case agentApprovalDismissHint
    // 三档授权（§3.36）：仅这一次 / 本会话内 / 总是允许，以及可撤销清单
    case agentApprovalTierSection
    case agentApprovalTierOnce
    case agentApprovalTierSession
    case agentApprovalTierAlways
    case agentApprovalTierAlwaysConsequence
    case agentApprovalTierScopeHint
    case agentApprovalTierBlocked
    case agentApprovalTierMenu
    case agentApprovalGrantsSection
    case agentApprovalGrantsEmpty
    case agentApprovalGrantsSession
    case agentApprovalGrantsAlways
    case agentApprovalGrantsRevoke
    case agentApprovalGrantsRevokeAll
    case agentApprovalGrantRevoked
    case agentApprovalGrantSaveFailed

    // 只读模式与白名单（FR-AI-09）
    case agentGuardSection
    case agentReadOnlyMode
    case agentReadOnlyHint
    case agentAllowlist
    case agentAllowlistHint
    case agentGuardSave
    case agentGuardSaved
    case agentGuardWritesWarning
    case agentPermissionReadOnlyConnection
    case agentPermissionMissingCapability
    case agentPermissionCapabilityCreateDatabase

    // 智能体语句类别 / 结果状态 / 风险等级（界面展示用）
    case agentKindReadQuery
    case agentKindDataChange
    case agentKindSchemaChange
    case agentKindPrivilegeChange
    case agentKindSessionControl
    case agentKindUnknown
    case agentOutcomeGenerated
    case agentOutcomeDenied
    case agentOutcomePendingApproval
    case agentOutcomeApproved
    case agentOutcomeRejected
    case agentOutcomeExpired
    case agentOutcomeExecuted
    case agentOutcomeFailed
    case agentRiskLow
    case agentRiskElevated
    case agentRiskDestructive
    // 定时 agent（FR-AI-27）
    case agentScheduleTitle
    case agentScheduleEmpty
    case agentScheduleNew
    case agentScheduleTargetLabel
    case agentScheduleTargetConversation
    case agentScheduleTargetAgentTask
    case agentSchedulePromptLabel
    case agentScheduleWorkspaceLabel
    case agentScheduleHistory
    case agentScheduleHistoryEmpty
    case agentScheduleNeverRun
    case agentScheduleDeleteConfirm
    case agentScheduleWithheld
    case workspaceDiskChangedHint
    case menuAgentOpenChat
    case menuAgentSchedule
    case agentChatStepsDone
    case agentChatStepsTitle
    /// 输入框上方「本次任务」面板的表头（2026-11-22 起 = **拆解出来的子任务**条数）：%@ = 条数。
    ///
    /// 与 `.agentChatStepsTitle`（工具步）分开：两条口径不同，不能让一个键串两份意思。
    case agentChatSubtasksTitle
    /// 对话区「已应用」摘要行（`App/Views/AgentAppliedSummaryRow.swift`）：%@ = 处数。
    ///
    /// 2026-11-06 真机：一次批量写入的每张 `.applied` 卡各占三行（`✓ ▸ 命令` / `⎿ applied` /
    /// `Applied ⟲`），20 个文件就是 60 行，把 thinking 区挤没。现在**一行摘要 + 计数**，点开看明细 ——
    /// 「几处」这个读数由 Core 的卡片数给，视图不自己编。
    case agentChatAppliedCount
    case agentChatRunning2
    case agentStatusModel
    case agentStatusContext
    /// `FR-AI-25` 信息面第一格：上下文占用 / 窗口 · 百分比（%@ = 已用 / %@ = 窗口 / %@ = 百分比）。
    case agentStatusContextOfWindow
    /// `FR-AI-25` 信息面第一格：窗口认不出（%@ = 已用）。
    case agentStatusContextWindowUnknown
    /// `FR-AI-25` 信息面第二格：缓存命中率（%@ = 百分比）。
    case agentStatusCache
    /// 缓存命中率那格的说明（端点报的缓存读数 / 分母只算报了的那几轮）。
    case agentStatusCacheHelp
    /// `FR-AI-25` 信息面第三格：本会话估算花费（%@ = 金额文本）。
    case agentStatusCost
    case agentStatusCostHelp
    /// 有轮次没报缓存读数 ⇒ 估出来的是上限。
    case agentStatusCostUpperBound
    case agentStatusCostUpperBoundHelp
    /// 设置面板：信息面三格的真值源。
    case agentMeterSection
    case agentMeterWindow
    case agentMeterWindowPlaceholder
    case agentMeterInputPrice
    case agentMeterOutputPrice
    case agentMeterCachedPrice
    case agentMeterPricePlaceholder
    case agentMeterCurrency
    case agentMeterCurrencyCNY
    case agentMeterCurrencyUSD
    case agentMeterFootnote
    /// 压缩读数（`NFR-AI-08` ③）：已压缩 N 段 · 估算省下 M token。
    case agentStatusCompressed
    /// 续跑读数（`NFR-AI-08` ⑤）：续上第 N 跳 · 退回 M 跳。
    case agentStatusResumed
    /// 续跑时读检查点跳过的坏行数。
    case agentStatusResumeBadLines
    /// `FR-AI-31` ②：完成判据复核通过（%@ = 引用条数）。
    case agentStatusCompletionVerified
    /// `FR-AI-31` ②：模型声称完成，但复核不通过 —— 如实说「未验证」。
    case agentStatusCompletionUnverified
    /// 「继续上次」那个按钮的文字（带上「接着第几跳跑」）。
    case agentChatContinue
    case agentStatusSession
    case agentStatusElapsed
    case agentStatusWorkspace
    case agentStatusWritesOn
    case agentStatusWritesOff
    case agentStatusNoUsage
    case agentChatStepNo
    case agentTestConnection
    case agentTestRunning
    case workspaceReloadedFromDisk
    /// `FR-STD-WS-FS-009`：脏页签上方那条提示里的动作（以磁盘为准重载）。
    case workspaceReloadFromDiskAction
    /// `FR-STD-WS-FS-009`：磁盘上那份读不出来（被移走 / 换成二进制）时的说明（%@ = 文件名）。
    case workspaceReloadFailedHint
    case agentScheduleRunStarted
    case agentScheduleRunNotStarted
    case agentScheduleExecuted

    // 数据任务（FR-AI-05 / FR-AI-06 / FR-AI-08）
    case menuDataTask
    case dataTaskTitle
    case dataTaskName
    case dataTaskNotExecutedHint
    case dataTaskRefresh
    case dataTaskNew
    case dataTaskRevert
    case dataTaskSave
    case dataTaskDelete
    case dataTaskDeleteConfirmTitle
    case dataTaskDeleteConfirmMessage
    case dataTaskDeleted
    case dataTaskDeleteFailed
    case dataTaskSaved
    case dataTaskSaveFailed
    case dataTaskLoadFailed
    case dataTaskSearchPlaceholder
    case dataTaskOnlyEnabled
    case dataTaskListEmpty
    case dataTaskNoSelection
    case dataTaskSelectHint
    case dataTaskEnabled
    case dataTaskEnable
    case dataTaskDisable
    case dataTaskDisabledHint
    case dataTaskSectionSpecs
    case dataTaskSpecsHint
    case dataTaskSectionSource
    case dataTaskSchema
    case dataTaskTable
    case dataTaskSourceColumns
    case dataTaskSourceColumnsHint
    case dataTaskFilter
    case dataTaskFilterHint
    case dataTaskSectionTransformations
    case dataTaskAddTransformation
    case dataTaskRemoveTransformation
    case dataTaskTransformationColumn
    case dataTaskTransformationTargetColumn
    case dataTaskTransformationExpression
    case dataTaskTransformEmpty
    case dataTaskSectionTarget
    case dataTaskTargetTable
    case dataTaskWriteMode
    case dataTaskKeyColumns
    case dataTaskKeyColumnsHint
    case dataTaskSectionSchedule
    case dataTaskScheduleKind
    case dataTaskRunAt
    case dataTaskIntervalSeconds
    case dataTaskStartAt
    case dataTaskDateHint
    case dataTaskSectionExport
    case dataTaskExportFormat
    case dataTaskFileNameTemplate
    case dataTaskFileNameHint
    case dataTaskChooseDirectory
    case dataTaskUseStoredDirectory
    case dataTaskNoStoredDirectory
    case dataTaskDirectoryGranted
    case dataTaskDirectoryGrantedStale
    case dataTaskDirectoryNotAuthorized
    case dataTaskDirectoryMissing
    case dataTaskDirectoryDenied
    case dataTaskDirectoryResolutionFailed
    case dataTaskDirectoryHintNotAuthorized
    case dataTaskDirectoryHintMissing
    case dataTaskDirectoryHintDenied
    case dataTaskDirectoryHintResolutionFailed
    case dataTaskExportVerify
    case dataTaskExportVerifySucceeded
    case dataTaskSectionPreview
    case dataTaskDryRun
    case dataTaskDryRunHint
    case dataTaskPreviewSteps
    case dataTaskPreviewSQL
    case dataTaskPreviewWarnings
    case dataTaskPreviewIssues
    case dataTaskNoIssues
    case dataTaskNeedDryRun
    case dataTaskSaveBlocked
    case dataTaskWriteStatement
    case dataTaskGuardVerdict
    case dataTaskSectionRuntime
    case dataTaskStatusNotScheduled
    case dataTaskStatusDisabled
    case dataTaskStatusWaiting
    case dataTaskStatusDue
    case dataTaskStatusMissed
    case dataTaskNextRun
    case dataTaskPlannedAt
    case dataTaskMissedNotice
    case dataTaskRunNow
    case dataTaskDueNotice
    case dataTaskRunPending
    case dataTaskRunDenied
    case dataTaskRunSucceeded
    case dataTaskRunSucceededNoArtifact
    case dataTaskRunFailed
    case dataTaskRunArtifactFailed
    case dataTaskRunRejected
    case dataTaskRunNotConnected
    case dataTaskSectionHistory
    case dataTaskHistoryEmpty
    case dataTaskHistoryCount
    case dataTaskHistoryColumnTime
    case dataTaskHistoryColumnStatus
    case dataTaskHistoryColumnRows
    case dataTaskHistoryColumnDuration
    case dataTaskHistoryColumnMessage
    case dataTaskRunStatusRunning
    case dataTaskRunStatusSucceeded
    case dataTaskRunStatusFailed
    case dataTaskRunStatusSkipped
    case dataTaskRunStatusRejected
    case dataTaskSpecOpen
    case dataTaskSpecTitle
    case dataTaskSpecInput
    case dataTaskSpecHints
    case dataTaskSpecPayload
    case dataTaskSpecGenerate
    case dataTaskSpecApply
    case dataTaskSpecFailed
    case dataTaskSpecNotExecuted
    case dataTaskSpecGenerated
    case dataTaskSpecDisabled
    case dataTaskSpecNoInput
    case dataTaskSpecHint
    case dataTaskTransformKindRename
    case dataTaskTransformKindCast
    case dataTaskTransformKindDerive
    case dataTaskTransformKindDrop
    case dataTaskTransformKindMask
    case dataTaskWriteModeAppend
    case dataTaskWriteModeOverwrite
    case dataTaskWriteModeUpsert
    case dataTaskScheduleKindManual
    case dataTaskScheduleKindOnce
    case dataTaskScheduleKindRecurring
    case dataTaskOverwriteWarning
    case dataTaskUpsertWarning

    // 规格 / 定义的版本历史与回滚（FR-AI-11 的界面入口）
    case dataTaskVersionsOpen
    case dataTaskVersionsTitle
    case dataTaskVersionsHint
    case dataTaskVersionsEmpty
    case dataTaskVersionsColumnNumber
    case dataTaskVersionsColumnTime
    case dataTaskVersionsColumnNote
    case dataTaskVersionsColumnCurrent
    case dataTaskVersionsSameCurrent
    case dataTaskVersionsDifferentCurrent
    case dataTaskVersionsUnknownCurrent
    case dataTaskVersionsCompareTitle
    case dataTaskVersionsCompareLeft
    case dataTaskVersionsCompareRight
    case dataTaskVersionsDiffTitle
    case dataTaskVersionsDiffEmpty
    case dataTaskVersionsDiffCount
    case dataTaskVersionsDiffNoSelection
    case dataTaskVersionsRollback
    case dataTaskVersionsRollbackConfirmTitle
    case dataTaskVersionsRollbackConfirmMessage
    case dataTaskVersionsRolledBack
    case dataTaskVersionsRollbackNote
    case dataTaskVersionsRollbackFailed
    case dataTaskVersionsLoadFailed
    case dataTaskVersionsAppendOnlyNote
    case dataTaskVersionsNoSelection

    // 高危语句保护（FR-EXEC-16）
    case toolbarSafety
    case safetySafeMode
    case safetySafeModeHint
    case safetyConfirmAllWrites
    case safetyConfirmTitle
    case safetyConfirmMessage
    case safetyReadOnlyRefused
    case startupSQLFailed
    case backupRestoreTitle
    case backupRestoreHint
    case backupRestoreKindDump
    case backupRestoreKindDumpAll
    case backupRestoreKindRestore
    case backupRestoreFormat
    case backupRestoreArchive
    case backupRestoreChoose
    case backupRestoreTool
    case backupRestoreCheck
    case backupRestoreRun
    case backupRestoreCommandPreview
    case backupSandboxHint
    // 恢复到指定库（FR-IO-05 的界面入口）
    case backupRestoreTargetDatabase
    case backupRestoreTargetDatabaseHint
    case backupRestoreSection
    case backupRestoreSectionAll
    case backupRestoreSectionPreData
    case backupRestoreSectionData
    case backupRestoreSectionPostData
    case backupRestoreClean
    case backupRestoreJobsLabel
    case backupRestoreJobsLabelOff
    case backupRestoreRunRestore
    case backupRestoreSectionStarting
    case backupRestoreSectionsDone
    case backupRestoreSectionFailed
    case backupRestoreStopped
    case backupRestoreResumeLead
    case backupRestoreModeSectioned
    case backupRestoreFailedUnknownSection
    case backupRestoreLogCommand
    case backupRestoreLogReason
    case backupRestoreIncomplete
    case startupSQLRefused
    case connectionFormReadOnly
    case connectionFormReadOnlyHint
    case connectionFormStartupSQL
    case connectionFormGroup
    case connectionFormGroupExisting
    case connectionFormStartupSQLHint
    // 从连接 URL 导入（FR-CONN-19）
    case connectionFormURLImport
    case connectionFormURLPlaceholder
    case connectionFormURLImportAction
    case connectionFormURLImported
    case connectionFormURLIgnored
    case connectionFormURLFailed
    // 连接保活设置（FR-CONN-20）
    case connectionSettingsTitle
    case connectionSettingsKeepAliveSection
    case connectionSettingsKeepAliveToggle
    case connectionSettingsKeepAliveInterval
    case connectionSettingsKeepAliveLowerBound
    case connectionSettingsKeepAliveHint
    case connectionSettingsKeepAliveNever
    case connectionSettingsKeepAliveStatus
    case connectionSettingsKeepAliveUnhealthy
    case menuConnectionSettings
    // 数据库统计面板（FR-DIAG-04）
    case databaseStatsTitle
    case databaseStatsRefresh
    case databaseStatsTableSizes
    case databaseStatsIndexHit
    case databaseStatsConnections
    case databaseStatsCacheHit
    case databaseStatsCacheDetail
    case databaseStatsUnsupported
    case databaseStatsEmpty
    case databaseStatsEmptySection
    case databaseStatsNoScans
    case databaseStatsLoading
    case databaseStatsFailure
    // 慢查询排行面板（FR-DIAG-03）
    case slowQueryTitle
    case slowQueryRefresh
    case slowQuerySortLabel
    case slowQuerySortTotal
    case slowQuerySortMean
    case slowQuerySortCalls
    case slowQueryLoading
    case slowQueryEmpty
    case slowQueryInserted
    case slowQueryUnsupported
    case slowQueryVersionUnknown
    case slowQueryMissingTitle
    case slowQueryHint
    case slowQueryCalls
    case slowQueryTotal
    case slowQueryMean
    // 终端偏好（FR-EDIT-29 的后续）
    case appearanceTerminalSection
    case appearanceThemeSection
    case appearanceThemeHint
    case appearanceFontSection
    case appearanceMonoFamily
    case appearanceMonoSystem
    case appearanceMonoSize
    case appearanceMonoFallback
    case appearanceMonoHint
    case appearanceMonoFamilyCustom
    case appearanceMonoApply
    case appearanceMonoEffective
    case appearanceMonoNotMonospaced
    case terminalAppearanceFollowSystem
    case terminalAppearanceAlwaysDark
    case terminalAppearanceAlwaysLight
    case terminalFontSizeLabel
    case terminalFontSizeHint
    case terminalPreviewHint
    case terminalPreviewNormal
    case terminalPreviewBright
    case terminalPreviewDim
    case terminalPreviewSelection
    case terminalAppearanceHint
    // 服务器级对象管理面板（FR-SESS-03）
    case menuServerObjects
    case serverObjectsTitle
    case serverObjectsHint
    case serverObjectsRefresh
    case serverObjectsLoading
    case serverObjectsEmpty
    case serverObjectsKindRole
    case serverObjectsKindTablespace
    case serverObjectsKindExtension
    case serverObjectsUnsupported
    case serverObjectsApproximation
    case serverObjectsTablespaceReadOnly
    case serverObjectsCreateTitle
    case serverObjectsNamePlaceholder
    case serverObjectsPasswordPlaceholder
    case serverObjectsHostPlaceholder
    case serverObjectsSchemaPlaceholder
    case serverObjectsCanLogin
    case serverObjectsSuperuser
    case serverObjectsPreviewCreateRole
    case serverObjectsPreviewDropRole
    case serverObjectsPreviewCreateExtension
    case serverObjectsPreviewDropExtension
    case serverObjectsPreview
    case serverObjectsConfirm
    case serverObjectsDryRunHint
    case serverObjectsNoPreview
    case serverObjectsNoSelection
    case serverObjectsExecuted
    case serverObjectsRejected
    case serverObjectsFailure
    case serverObjectsRisk
    case serverObjectsRiskElevated
    case serverObjectsRiskDestructive
    case serverObjectsConfirmCreate
    case serverObjectsConfirmDestructive
    case serverObjectsWarnings
    // Schema 对比与同步面板（FR-DDL-04）
    case schemaDiffTitle
    case schemaDiffHint
    case schemaDiffSource
    case schemaDiffTarget
    case schemaDiffDatabase
    case schemaDiffSchema
    case schemaDiffAllowDrop
    case schemaDiffCompare
    case schemaDiffIdentical
    case schemaDiffMissingInTarget
    case schemaDiffExtraInTarget
    case schemaDiffChanged
    case schemaDiffSkipped
    case schemaDiffStatements
    case schemaDiffNoStatements
    case schemaDiffCopied
    case erDiagramTitle
    case menuERDiagram
    case erDiagramHint
    case erDiagramSchema
    case erDiagramGenerate
    case erDiagramCopyMermaid
    case erDiagramCopyDOT
    case erDiagramExport
    case erDiagramEmpty
    case erDiagramMoreColumns
    case erDiagramSummary
    case erDiagramCyclic
    case erDiagramZoomIn
    case erDiagramZoomOut
    case erDiagramFit
    case erDiagramExported
    case egressFilterAllTabs
    case browserDownloadStarted
    case browserDownloadFinished
    case browserDownloadFailed
    case inlineEditNoPrimaryKey
    case inlineEditNoPrimaryKeyWhy
    case inlineEditRowNotInResult
    case inlineEditMissingKeyColumn
    case inlineEditNullKeyValue
    case cellSummaryEmpty
    case cellSummaryJsonObject
    case cellSummaryJsonArray
    case cellSummaryBinary
    case cellSummaryScalarJSON
    case cellSummaryText
    case cellSummaryCharacters
    case cellSummaryLines
    case cellSummaryTruncated
    case schemaDiffCopy
    case schemaDiffOpenInTab
    case schemaDiffFailed
    case schemaDiffPickConnections
    case schemaDiffLoading
    // 外键引用导航的界面入口（FR-DATA-06）
    case resultJumpToReferencedRow
    case fkJumpTitle
    case fkJumpSource
    case fkJumpPickTarget
    case fkJumpNoForeignKey
    case fkJumpUnknownTable
    case fkJumpNullValue
    case fkJumpStatus
    case fkJumpFailed
    case safetyConfirmRun
    case safetyConfirmCancel

    // 运行范围控制（FR-EXEC-14）
    /// 这次跑的是哪一段（FR-EXEC-14，2026-09-27 口径变更后只剩这两种来源）。
    case execSourceSelection
    case execSourceWholeScript
    case runScopeEmptySelection
    case runScopeEmptyText

    // 执行状态
    case stateNotConnected
    case stateNotExecuted
    case stateSelectConnectionFirst
    case stateSQLEmpty
    /// 关闭页签被拒：正在执行（详设 `T-4.4-07`）。
    case tabCloseRefusedExecuting
    /// 关闭页签需确认：有未保存改动（详设 `T-4.4-08`）。
    case tabCloseConfirmUnsaved
    /// 只剩一个页签，不许关。
    case tabCloseRefusedLastTab
    /// 结构脚本必须先在预览里确认过才能执行（详设 `DDL_PREVIEW_REQUIRED`）。
    case ddlPreviewRequired
    case stateChecking
    case stateCheckPassed
    case stateCheckSkipped
    case stateCheckFailedItem
    case stateCheckMoreErrors
    case stateConnecting
    case stateExecuting
    case stateExecutingStatement
    case stateStatementNoResultSet
    case stateStatementResult
    case stateStatementAffectedRows
    case stateAffectedRows
    case stateFinishedNoResult
    case stateFinishedMulti
    /// 本次执行的**运行范围**（2026-09-27 人工点验现场：选中了 delete，实际到服务器的却是
    /// 第 1 条 select，而界面上没有任何一句话交代"这一跑跑的是哪一段" ⇒ 范围进 Output）。
    case stateRunScope
    /// 脚本里还有没跑的语句（同上：跑到的那一条之外，其余必须**明说没跑**）。
    case stateRunScopeSkipped
    case stateFinished
    case stateCancelled
    case stateCancelNotDelivered
    case stateCancelAlreadyDone
    case stateExecutionFailed
    case stateFinishedEmpty
    case stateQueryNoResultSet
    case stateMissingPassword
    case statePasswordSearched

    // 错误提示
    case errorInvalidConfiguration
    case errorNotConnected
    case errorNotImplemented
    case errorKeychain
    case errorPersistence
    case errorQueryFailed
    case alertErrorTitle

    // 语法检查诊断
    case lintLocation
    case lintBlockComment
    case lintString
    case lintQuotedIdentifier
    case lintDollarQuote
    case lintExtraCloseParen
    case lintMissingCloseParen
    case toolbarOpenFileHelp
    case toolbarSaveFileHelp
    case toolbarSaveAs
    case toolbarEditHelp
    case toolbarHelpHelp
    case editMenuFind
    case editMenuReplace
    case editMenuGoToLine
    case editMenuIndent
    case editMenuOutdent
    case editMenuClear
    case editMenuFormat
    case editMenuSelectNextOccurrence
    case editMenuAddCursorAbove
    case editMenuAddCursorBelow
    case workspaceUnboundTab
    case workspaceUnboundHint
    case fileOpenFailed
    case fileSaveFailed
    case fileSaved
    case goToLineTitle
    case goToLineLine
    case goToLineColumn
    case goToLineInvalid
    case goToLineConfirm
    case helpPlaceholder
    case helpShortcutsTitle

    // 对象树节点动作（FR-META-14）
    case treeActionBrowseRows
    case treeActionSelectTemplate
    case treeActionInsertTemplate
    case treeActionCopyQualifiedName
    case treeActionCopyColumnName
    case treeActionBrowseWithCondition

    case treeActionViewDDL
    case treeActionTruncate
    case treeActionDrop
    case treeActionUnavailable
    case objectTreeCopied
    case objectTreeOpenedInNewTab

    // 执行计划面板（FR-DIAG-01）
    case planTitle
    case planRun
    case planAnalyze
    case planAnalyzeWarning
    case planBuffers
    case planFormatJSON
    case planSummary
    case planTree
    case planRaw
    case planEmpty
    case planUnsupported
    case planMultipleStatements
    case planFailed
    case toolbarPlanHelp
    case planSequentialScan

    // 删除确认 / 结果导出 / 查询历史 / 编辑器补全
    case connectionDeleteConfirmTitle
    case connectionDeleteConfirmMessage
    case resultExport
    case exportCSV
    case exportCSVGB18030
    case exportEncodingNote
    case exportXLSX
    case exportBinaryOneShot
    case exportJSON
    case exportTSV
    case exportMarkdown
    case exportSQLInsert
    case exportSucceeded
    case exportFailed
    case exportNoData
    // 超大结果集：流式（游标逐页）导出（FR-RES-13）
    case exportStreamProgress
    case exportStreamSucceeded
    case exportStreamNoRows
    case exportStreamNotPossible
    case exportStreamReasonMultiStatement
    case exportStreamReasonNotQuery
    case exportStreamReasonManualTransaction
    // 整表 / 整库导出（FR-STD-DB-IO-002，2026-10-29 第七十批）
    case tableExportTitle
    case treeActionExportTable
    case tableExportUnsupported
    case tableExportBadName
    case tableExportRunning
    case tableExportDoneTitle
    case tableExportFailedTitle
    case tableExportRowLine
    case tableExportFailedLine
    case tableExportSummaryLine
    case tableExportOrderNote
    case tableExportEmpty
    case tableExportClose
    // 整库导出（FR-STD-DB-IO-002 的整库那一半，2026-10-29 第七十一批）
    case treeActionExportDatabase
    case tableExportDatabaseTitle
    case tableExportDatabaseRunning
    case tableExportChooseFolder
    case tableExportNoTables
    case tableExportSkipped
    // 结果集内联编辑（FR-DATA-04）
    case inlineEditNoSourceTable
    case inlineEditActive
    case inlineEditAppendRow
    case inlineEditDiscard
    case inlineEditPreview
    case inlineEditMarkDelete
    case inlineEditUnmarkDelete
    case inlineEditDeletedTag
    case inlineEditPendingCell
    case inlineEditPreviewTitle
    case inlineEditPreviewHint
    case inlineEditRefused
    case inlineEditCommit
    case inlineEditSucceeded
    case inlineEditRolledBack
    case inlineEditPlanFailed
    case inlineEditManualTransaction
    case inlineEditUnsupportedDialect
    case inlineEditDiscardedOnViewChange
    case inlineEditStatementCount
    case inlineEditDiscarded
    case inlineEditCellHint
    case inlineEditInsertTitle
    case inlineEditInsertHint
    case inlineEditInsertConfirm
    case inlineEditInsertEmpty
    case historyTitle
    case historyEmpty
    case historyClear
    case historyHelp
    case historyLoadHelp
    /// 「历史」页签里的**归档**动作（`FR-EDIT-10`：→ `Core/SQLArchive`）。
    case historyArchive
    case historyArchiveHelp
    /// 清空 / 单条删除两处**二次确认**（`DR-02`：可清空 / 单条删除）。
    case historyClearConfirmTitle
    case historyClearConfirmMessage
    case historyDeleteConfirmTitle
    case historyDeleteConfirmMessage
    case editorCompletionHelp

    // 对象树右键菜单 / 新建数据库（FR-META-11）
    case objectTreeMenuConnect
    case objectTreeMenuDisconnect
    case objectTreeMenuEditConnection
    case objectTreeMenuCreateDatabase
    case objectTreeStatusConnected
    case objectTreeStatusDisconnected
    case createDatabaseTitle
    case createDatabaseNamePlaceholder
    case createDatabaseHint
    case createDatabaseInvalid
    case createDatabaseConfirm
    case createDatabaseSucceeded
    case createDatabaseFailed

    // 记忆治理（FR-AI-15 的界面入口：例行候选面板里的「记忆」页签）
    case memoryGovernanceTabCandidates
    case memoryGovernanceTabMemory
    case memoryGovernanceHint
    case memoryGovernanceEmpty
    case memoryGovernanceArchiveDisabled
    case memoryGovernanceIndexNote
    case memoryGovernanceExplain
    case memoryGovernanceRetentionForget
    case memoryGovernanceRetentionKeep
    case memoryGovernanceKindLabel
    case memoryGovernanceDelete
    case memoryGovernanceDeleteConfirmTitle
    case memoryGovernanceDeleteConfirmMessage
    case memoryGovernanceDeleted
    case memoryGovernanceDeleteFailed
    case memoryGovernanceClearLayer
    case memoryGovernanceClearConfirmTitle
    case memoryGovernanceClearConfirmMessage
    case memoryGovernanceCleared
    case memoryGovernanceClearFailed
    case memoryGovernanceLayerNote
    case memoryGovernanceRecordingTitle
    case memoryGovernanceRecordingToggle
    case memoryGovernanceRecordingOn
    case memoryGovernanceRecordingOff
    case memoryGovernanceLoadFailed

    // CSV / TSV / JSON 导入（FR-IO-03 的整套界面）
    case menuImportData
    case importTitle
    case importHint
    case importFile
    case importChooseFile
    case importNoFile
    case importFormat
    case importHasHeader
    case importTargetTable
    case importTargetTableHint
    case importParse
    case importParseFailed
    case importReadFailed
    case importEncodingFallback
    case importSheet
    case importSheetPending
    case importSourceSummary
    case importWarnings
    case importColumnMapping
    case importMappingMissing
    case importMappingUnknown
    case importMappingMissingRequired
    case importMappingEmpty
    case importPrecheckInvalid
    case importWriteMode
    case importWriteModeCopy
    case importWriteModeBatchInsert
    case importCopyStatement
    case importPreviewTitle
    case importPreviewEmpty
    case importExecute
    case importStop
    case importConfirmTitle
    case importConfirmMessage
    case importRunning
    case importProgress
    case importCopyStarted
    case importDone
    case importDoneCopy
    case importFailed
    // 系统菜单（AppKit 渲染的那些，NFR-I18N-03）。
    //
    // 为什么连这些也要登记：它们在**运行时**不会随 `AppleLanguages` 变，只能由我们改
    // `NSMenuItem.title`。按标题查表需要"两种语言的所有写法"，按 **action selector** 查表
    // 只需要一份 —— 因此这些项由 `MenuLocalization.systemMenuItems` 按 selector 对上，
    // 顶层菜单标题（没有 selector）才按标题对。
    case menuSystemAbout
    /// 产品功能介绍（菜单项 / 窗口抬头 / 正文）—— FR-STD-WS-HELP-003
    case menuProductOverview
    case productOverviewTitle
    case productOverviewSubtitle
    case productOverviewBody
    case menuSystemServices
    case menuSystemHide
    case menuSystemHideOthers
    case menuSystemShowAll
    case menuSystemQuit
    case menuSystemFile
    case menuSystemEdit
    case menuSystemView
    case menuSystemWindow
    case menuSystemHelp
    case menuSystemClose
    case menuSystemCloseAll
    case menuSystemUndo
    case menuSystemRedo
    case menuSystemCut
    case menuSystemCopy
    case menuSystemPaste
    case menuSystemDelete
    case menuSystemSelectAll
    case menuSystemAutoFill
    case menuSystemContact
    case menuSystemPasswords
    case menuSystemCreditCard
    case menuSystemDictation
    case menuSystemEmoji
    case menuSystemMinimize
    case menuSystemZoom
    case menuSystemBringAllToFront
    case menuSystemEnterFullScreen
    case menuSystemToggleSidebar
    case menuSystemAppHelp
    // **系统菜单里「展开才出现」的那一族**（内测第三批 · 丙2 下一层，2026-10-02）。
    //
    // 为什么要单列一段：`显示` 与 `窗口` 两个菜单里有一批项**不是 SwiftUI 建的**，
    // 而是 AppKit 在**菜单被展开的那一刻**才插进树里的（实测：不展开的 dump 里
    // `显示标签页栏` / `填充` / `居中` / `移动与调整大小` / `全屏幕平铺` 一条都不在）。
    // 它们的标题由 AppKit 按**进程启动语言**渲染，运行期切语言对它们无效 ——
    // 于是中文界面下会看到 `Show Tab Bar` / `Fill` / `Center` / `Move & Resize` /
    // `Full Screen Tile`（需求提出者 2026-10-02 内测原话）。
    // 表里认不出 ⇒ 自愈不碰它 ⇒ 那一项停在启动语言，故这些也必须逐项登记。
    case menuSystemShowTabBar
    case menuSystemShowAllTabs
    case menuSystemMinimizeAll
    case menuSystemZoomAll
    case menuSystemFill
    case menuSystemCenter
    case menuSystemMoveAndResize
    case menuSystemHalves
    case menuSystemQuarters
    case menuSystemArrange
    case menuSystemZoomLeft
    case menuSystemZoomRight
    case menuSystemZoomTop
    case menuSystemZoomBottom
    case menuSystemZoomTopLeft
    case menuSystemZoomTopRight
    case menuSystemZoomBottomLeft
    case menuSystemZoomBottomRight
    case menuSystemZoomLeftAndRight
    case menuSystemZoomLeftThreeUp
    case menuSystemZoomRightAndLeft
    case menuSystemZoomRightThreeUp
    case menuSystemZoomTopAndBottom
    case menuSystemZoomTopThreeUp
    case menuSystemZoomBottomAndTop
    case menuSystemZoomBottomThreeUp
    case menuSystemReturnToPreviousSize
    case menuSystemFullScreenTile
    case menuSystemTileLeft
    case menuSystemTileRight
    case menuSystemArrangeInFront
    case menuSystemRemoveWindowFromSet
    case menuSystemShowPreviousTab
    case menuSystemShowNextTab
    case menuSystemMoveTabToNewWindow
    case menuSystemMergeAllWindows
    // 单次任务预算触顶（`FR-AGT-CORE-LOOP-009`）：**用户可见**，所以走语言表，不在循环里写死中文。
    case agentBudgetStepsStop
    case agentBudgetTokensStop
    // 显式「重启应用」（R-36 的入口：以前只有"换语言的副作用"，现在换语言不再需要它）
    case menuRelaunchApp

    case importPartial
    case importCancelled
    case importLog
    case importNeedsConnection
    case importNeedsParsedFile
    case importStructureFailed
    case importStructureEmpty
    case importNothingMapped
    case importSampleNote
    case importCopyAtomicNote

    // 插件装配（概设 §4）：诊断行与降级名单。**这些是日志/CLI 面**（同「许可证：…」那一行），
    // 语言由调用方给（L-47）——界面要英文就传 `.english`，不做"切语言还得重启"那种事。
    case pluginDiagnosticNone
    case pluginDiagnosticDegraded
    case pluginDegradedEntry
    case pluginListSeparator
    case pluginListEmpty

    // 结论的可信度与出处（FR-AGT-QUAL-VERIFY-003 / FR-AGT-QUAL-VERIFY-004）
    case agentClaimVerified
    case agentClaimInferred
    case agentClaimUnverified
    case agentClaimBasisLine
    case agentClaimAlternativeLine
    case agentClaimSummaryLine
    case agentClaimWithheldTitle
    case agentClaimWithheldBody
    // 断言台账的**折叠态**（详设 §3.33）：默认一行 / 未核告警 / 展开后的组头。
    case agentClaimAuditHeadline
    case agentClaimAuditWarning
    case agentClaimAuditSection
    case agentClaimAuditHintMore
    case agentClaimAuditHintLess

    // 九个显示开关（FR-AGT-UX-CONV-012）：面板标签、取值域选项、拒绝与降级的一句话。
    // 键名与取值域在 Core/AgentDisplayPreferences.swift（跨端同源），这里只管文案。
    case agentDisplaySection
    case agentDisplayHint
    case agentDisplayStreaming
    case agentDisplayCompact
    case agentDisplayThinking
    case agentDisplayTimestamps
    case agentDisplayToolProgress
    case agentDisplayIndicatorGlyph
    case agentDisplayLongPreview
    case agentDisplayBottomBarMeta
    case agentDisplaySubmitWhileRunning
    case agentDisplayValueOn
    case agentDisplayValueOff
    case agentDisplayProgressAll
    case agentDisplayProgressSummary
    case agentDisplayProgressOff
    case agentDisplayGlyphEmoji
    case agentDisplayGlyphUnicode
    case agentDisplayGlyphAscii
    case agentDisplaySubmitInterrupt
    case agentDisplaySubmitQueue
    case agentDisplayPreviewOff
    case agentDisplayPreviewHeadTail
    case agentDisplayResetDefaults
    case agentChatToolCallsOnly
    case agentDisplayUnknownKey
    case agentDisplayInvalidValue
    case agentDisplayDegradedKey
    case agentDisplayDegradedFile

    // 用户可见的自动化决定：审计投影（`FR-AGT-GUARD-COST-001` / `-UX-CONV-008` / `-009`）
    case agentDecisionGateSkippedDetail
    case agentDecisionGateForcedDetail
    case agentDecisionNotifyDetail
    case agentDecisionHelpDetail
    case agentDecisionYes
    case agentDecisionNo

    // 替代方案协议（`FR-AGT-QUAL-VERIFY-003` ②）：模型给的备选怎么起头、怎么认
    case agentAlternativeMarker
    case agentAlternativeMarkerLong
    case agentPromptAlternativeRule

    // 任务定义（`FR-STD-DB-TASK-001`）
    case sqlTaskMenuHelp
    case sqlTaskSaveAction
    case sqlTaskListEmpty
    case sqlTaskUnbind
    case sqlTaskBoundTo
    case sqlTaskSheetTitle
    case sqlTaskNameField
    case sqlTaskTargetDatabase
    case sqlTaskTargetDatabaseHint
    case sqlTaskAccessMode
    case sqlTaskModeReadOnly
    case sqlTaskModeWritable
    case sqlTaskRowLimitField
    case sqlTaskRowLimitHint
    case sqlTaskRequiresApproval
    case sqlTaskNoTab
    case sqlTaskRowLimitInvalid
    case sqlTaskSavedStatus
    case sqlTaskLoadedStatus
    case sqlTaskRefusedStatus

    // 撤销动作名（`FR-STD-WS-EDIT-014`）：编辑菜单里「撤销 …」那一行读的就是这里。
    case undoActionTyping
    case undoActionDeleting
    case undoActionNewline
    case undoActionPaste
    case undoActionCompletion
    case undoActionSnippet
    case undoActionPairing
    case undoActionLineMove
    case undoActionDuplicateLine
    case undoActionCommentToggle
    case undoActionTaskToggle
    case undoActionIndent
    case undoActionFormatting
    case undoActionDocumentReplace
    // MARK: 编辑区 AI 辅助（FR-STD-WS-AI-001）
    case editAssistActionExplain
    case editAssistActionRewrite
    case editAssistActionComplete
    case editAssistActionFixError
    case editAssistBoundarySelection
    case editAssistBoundaryFile
    case editAssistBoundaryNone
    case editAssistOutboundSelection
    case editAssistOutboundFile
    case editAssistOutboundNone
    case editAssistOutboundNoSelectionHint
    case editAssistLocalAlternativeCompletion
    case editAssistRefusedNothingToSend
    case editAssistRefusedNotSending
    case editAssistRefusedMissingInstruction
    case editAssistRefusedLocalCapability
    case editAssistRefusedEndpoint
    case editAssistRefusedModel
    case editAssistRefusedUnreachable
    case editAssistRefusedEmptyResponse
    case editAssistSheetTitle
    case editAssistInstructionLabel
    case editAssistModelLine
    case editAssistEndpointLine
    case editAssistRun
    case editAssistApply
    case editAssistAnswerTitle
    case editAssistDiffTitle
    case editAssistSending
    case editAssistApplied
    case editAssistNothingApplied
    case editAssistNotConfigured
    case undoActionAssist

    // MARK: 调试器（FR-STD-WS-TOOL-003）
    case debugTitle
    case debugProgramLabel
    case debugStart
    case debugStop
    case debugContinue
    case debugStepOver
    case debugStepInto
    case debugStepOut
    case debugVariables
    case debugBreakpoints
    case debugLog
    case debugNoProgram
    case debugStarting
    case debugStoppedAt
    case debugFinished
    case debugTimedOut
    case debugStoppedByUser
    case debugBreakpointAdded
    case debugBreakpointRemoved
    case debugAdapterMissing
    case debugAdapterExited
    case debugTimeout
    case debugClosed
    case debugProtocolBroken
    case debugNoVariables
    case debugEmptyBreakpoints
    case debugIdleHint
    case menuDebugPanel
    case menuToggleBreakpoint

}

public enum LocalizedStrings {
    public static func text(_ key: LKey, language: AppLanguage) -> String {
        table[key]?[language] ?? key.rawValue
    }

    /// 语言**无关**的那一份（简体中文槽位）。
    ///
    /// 为什么需要它：有两类调用点拿不到 `language:` 上下文 ——
    /// ① **给模型读的提示词组装串**（模型侧不本地化，界面切英文时提示词仍是中文）；
    /// ② **协议解析**的引导词（模型输出用哪种文字由模型决定，不是界面语言决定）。
    /// 这两类若把字面量写在调用点，就会同时撞「语言只有一个来源」与「Core 中文字面量棘轮」两道门禁；
    /// 收进语言表 + 这一格读取，既不改口径也不抬基线。
    public static func defaultText(_ key: LKey) -> String {
        table[key]?[.simplifiedChinese] ?? key.rawValue
    }

    /// 英文槽位的那一份 —— 同样只给「协议解析」这一族用（例如要认同一种标记的两种写法）。
    /// 与 `defaultText` 一样：不经过 `language:` 实参，因此不会成为第二个「语言来源」。
    public static func englishText(_ key: LKey) -> String {
        table[key]?[.english] ?? key.rawValue
    }

    public static func format(_ key: LKey, language: AppLanguage, _ arguments: CVarArg...) -> String {
        let template = text(key, language: language)
        guard !arguments.isEmpty else { return template }
        return String(format: template, locale: language.locale, arguments: arguments)
    }

    /// key → [语言: 文案]。`Tests/LocalizationTests.swift` 会校验每个 key 两种语言齐全。
    static let table: [LKey: [AppLanguage: String]] = [
        .commonCancel: [.simplifiedChinese: "取消", .english: "Cancel"],
        .commonSave: [.simplifiedChinese: "保存", .english: "Save"],
        .commonDelete: [.simplifiedChinese: "删除", .english: "Delete"],
        .commonEdit: [.simplifiedChinese: "编辑", .english: "Edit"],
        .commonRetry: [.simplifiedChinese: "重试", .english: "Retry"],
        .commonCopy: [.simplifiedChinese: "复制", .english: "Copy"],
        .commonOk: [.simplifiedChinese: "好", .english: "OK"],
        .sidebarToggleHide: [.simplifiedChinese: "收起侧栏", .english: "Hide Sidebar"],
        .sidebarToggleShow: [.simplifiedChinese: "展开侧栏", .english: "Show Sidebar"],

        .pluginDiagnosticNone: [.simplifiedChinese: "插件：%@ / 降级：无", .english: "Plugins: %@ / degraded: none"],
        .pluginDiagnosticDegraded: [.simplifiedChinese: "插件：%@ / 降级：%@", .english: "Plugins: %@ / degraded: %@"],
        .pluginDegradedEntry: [.simplifiedChinese: "%@（%@）", .english: "%@ (%@)"],
        .pluginListSeparator: [.simplifiedChinese: "；", .english: "; "],
        .pluginListEmpty: [.simplifiedChinese: "（无）", .english: "none"],

        // 结论可信度与出处：标签是**必填字段的渲染**，不是装饰 —— 拿掉它，「已验证」与
        // 「推断」在界面上就分不出来了（FR-AGT-QUAL-VERIFY-003 ①）。
        .agentClaimVerified: [.simplifiedChinese: "已验证", .english: "Verified"],
        .agentClaimInferred: [.simplifiedChinese: "推断", .english: "Inferred"],
        .agentClaimUnverified: [.simplifiedChinese: "没验证", .english: "Unverified"],
        .agentClaimBasisLine: [.simplifiedChinese: "出处：%@", .english: "Source: %@"],
        .agentClaimAlternativeLine: [.simplifiedChinese: "备选：%@", .english: "Alternatives: %@"],
        .agentClaimSummaryLine: [.simplifiedChinese: "%ld 条结论：已验证 %ld / 推断 %ld / 没验证 %ld",
                                 .english: "%ld claims: verified %ld / inferred %ld / unverified %ld"],
        .agentClaimWithheldTitle: [.simplifiedChinese: "这段回答里有结论指不到出处",
                                    .english: "Some claims in this answer have no source"],
        .agentClaimWithheldBody: [.simplifiedChinese: "%ld 条结论没有出处，已从交付内容里摘掉（仍列在这里供你复核）",
                                   .english: "%ld claims had no source and were removed from the deliverable (still listed here for review)"],

        // 断言台账**折叠态**（详设 §3.33）：界面默认只画一行，展开才看逐条。
        .agentClaimAuditHeadline: [.simplifiedChinese: "%ld 条断言 · 已核 %ld / 未核 %ld",
                                   .english: "%ld claims · %ld verified / %ld unverified"],
        .agentClaimAuditWarning: [.simplifiedChinese: "%ld 条断言没有依据（共 %ld 条）",
                                  .english: "%ld claims have no basis (out of %ld)"],
        .agentClaimAuditSection: [.simplifiedChinese: "%@ %ld 条", .english: "%@ (%ld)"],
        .agentClaimAuditHintMore: [.simplifiedChinese: "展开看依据", .english: "show basis"],
        .agentClaimAuditHintLess: [.simplifiedChinese: "收起依据", .english: "hide basis"],

        // 九个显示开关（FR-AGT-UX-CONV-012）。
        .agentDisplaySection: [.simplifiedChinese: "显示", .english: "Display"],
        .agentDisplayHint: [.simplifiedChinese: "九个开关与其它端同名同默认：改一项立刻生效并保存，重启后保持。",
                            .english: "These nine switches use the same keys and defaults on every platform: each change applies at once and survives a restart."],
        .agentDisplayStreaming: [.simplifiedChinese: "流式输出", .english: "Streaming output"],
        .agentDisplayCompact: [.simplifiedChinese: "紧凑模式", .english: "Compact mode"],
        .agentDisplayThinking: [.simplifiedChinese: "显示思考段", .english: "Show thinking"],
        .agentDisplayTimestamps: [.simplifiedChinese: "时间戳", .english: "Timestamps"],
        .agentDisplayToolProgress: [.simplifiedChinese: "工具进度", .english: "Tool progress"],
        .agentDisplayIndicatorGlyph: [.simplifiedChinese: "状态指示字形", .english: "Status indicator glyph"],
        .agentDisplayLongPreview: [.simplifiedChinese: "长消息预览", .english: "Long message preview"],
        .agentDisplayBottomBarMeta: [.simplifiedChinese: "运行底栏元数据", .english: "Run footer metadata"],
        .agentDisplaySubmitWhileRunning: [.simplifiedChinese: "运行中提交", .english: "Submit while running"],
        .agentDisplayValueOn: [.simplifiedChinese: "开", .english: "On"],
        .agentDisplayValueOff: [.simplifiedChinese: "关", .english: "Off"],
        .agentDisplayProgressAll: [.simplifiedChinese: "全部", .english: "All"],
        .agentDisplayProgressSummary: [.simplifiedChinese: "摘要", .english: "Summary"],
        .agentDisplayProgressOff: [.simplifiedChinese: "关", .english: "Off"],
        .agentDisplayGlyphEmoji: [.simplifiedChinese: "表情字形", .english: "Emoji"],
        .agentDisplayGlyphUnicode: [.simplifiedChinese: "Unicode 字形", .english: "Unicode"],
        .agentDisplayGlyphAscii: [.simplifiedChinese: "ASCII 字形", .english: "ASCII"],
        .agentDisplaySubmitInterrupt: [.simplifiedChinese: "打断（先停后发）", .english: "Interrupt (stop, then send)"],
        .agentDisplaySubmitQueue: [.simplifiedChinese: "排队（这一轮结束后接着跑）", .english: "Queue (run after this turn)"],
        .agentDisplayPreviewOff: [.simplifiedChinese: "关", .english: "Off"],
        .agentDisplayPreviewHeadTail: [.simplifiedChinese: "首 %ld 末 %ld 行", .english: "first %ld, last %ld lines"],
        .agentDisplayResetDefaults: [.simplifiedChinese: "恢复默认", .english: "Restore defaults"],
        .agentChatToolCallsOnly: [.simplifiedChinese: "调用 %ld 次", .english: "%ld tool calls"],
        .agentDisplayUnknownKey: [.simplifiedChinese: "没有这个显示开关：%@（未做任何改动）",
                                  .english: "No such display switch: %@ (nothing was changed)"],
        .agentDisplayInvalidValue: [.simplifiedChinese: "「%@」的值 %@ 不在取值域里（允许：%@）",
                                    .english: "“%@” = %@ is not allowed (allowed: %@)"],
        .agentDisplayDegradedKey: [.simplifiedChinese: "盘上「%@」这一项读不出来，已按默认值显示；其余开关照常。",
                                   .english: "Could not read “%@” from disk; showing the default for it, other switches unaffected."],
        .agentDisplayDegradedFile: [.simplifiedChinese: "盘上那份显示开关读不出来（%@），已按默认值显示。",
                                    .english: "Could not read the display switches file (%@); showing defaults."],

        .menuNewQuery: [.simplifiedChinese: "新建查询", .english: "New Query"],
        .menuLanguage: [.simplifiedChinese: "语言", .english: "Language"],
        .menuViewDatabase: [.simplifiedChinese: "数据库视图", .english: "Database View"],
        .menuViewWorkspace: [.simplifiedChinese: "工作区视图", .english: "Workspace View"],
        .activityDatabase: [.simplifiedChinese: "数据库", .english: "Database"],
        .activityWorkspace: [.simplifiedChinese: "工作区", .english: "Workspace"],
        .activityAccount: [.simplifiedChinese: "账户", .english: "Account"],
        .activitySettings: [.simplifiedChinese: "设置", .english: "Settings"],
        .workspaceChoose: [.simplifiedChinese: "选择文件夹…", .english: "Choose Folder…"],
        .workspaceSwitch: [.simplifiedChinese: "切换工作区…", .english: "Switch Workspace…"],
        .workspaceUnavailableMissing: [.simplifiedChinese: "那个工作区的文件夹不在了（被删除或被移动），请重新选择一次。", .english: "That workspace folder is gone (deleted or moved). Choose it again."],
        .workspaceUnavailableDenied: [.simplifiedChinese: "那个工作区的文件夹没有访问权限，请重新选择一次。", .english: "No permission to read that workspace folder. Choose it again."],
        .workspaceUnavailableUnresolved: [.simplifiedChinese: "那个工作区的授权已失效，请重新选择一次。", .english: "The access grant for that workspace is no longer valid. Choose it again."],
        .workspaceUnavailableShortMissing: [.simplifiedChinese: "目录不在了", .english: "folder is gone"],
        .workspaceUnavailableShortDenied: [.simplifiedChinese: "没有访问权限", .english: "no permission"],
        .workspaceUnavailableShortUnresolved: [.simplifiedChinese: "授权已失效", .english: "grant expired"],
        .workspaceSwitchActive: [.simplifiedChinese: "当前", .english: "Current"],
        .workspaceEmptyTitle: [.simplifiedChinese: "还没有选择工作区", .english: "No workspace yet"],
        .workspaceEmptyHint: [.simplifiedChinese: "选一个本地目录作为工作区：终端会在那里启动，查询归档与智能体的文件读写也都以它为准。", .english: "Pick a local folder as your workspace: the terminal starts there, and query archiving plus the agent's file access follow it."],
        .workspaceRefresh: [.simplifiedChinese: "刷新", .english: "Refresh"],
        .workspaceReveal: [.simplifiedChinese: "在访达中显示", .english: "Reveal in Finder"],
        .workspaceNewFile: [.simplifiedChinese: "新建文件", .english: "New File"],
        .workspaceNewFolder: [.simplifiedChinese: "新建文件夹", .english: "New Folder"],
        .workspaceNewFileBase: [.simplifiedChinese: "未命名", .english: "Untitled"],
        .workspaceRename: [.simplifiedChinese: "重命名", .english: "Rename"],
        .workspaceDeleteToTrash: [
            .simplifiedChinese: "删除（移到废纸篓）", .english: "Delete (Move to Trash)",
        ],
        .workspaceFileTrashed: [
            .simplifiedChinese: "「%@」已移到废纸篓（在访达里可以放回去）。",
            .english: "“%@” moved to the Trash (you can put it back from Finder).",
        ],
        .workspaceDeleteConfirmTitle: [
            .simplifiedChinese: "移到废纸篓？", .english: "Move to Trash?",
        ],
        .workspaceDeleteMessageFile: [
            .simplifiedChinese: "「%@」将被移到废纸篓。", .english: "“%@” will be moved to the Trash.",
        ],
        .workspaceDeleteMessageFolder: [
            .simplifiedChinese: "「%@」及其中的 %d 项将被移到废纸篓。",
            .english: "“%@” and the %d items inside it will be moved to the Trash.",
        ],
        .workspaceDeleteMessageFolderTruncated: [
            .simplifiedChinese: "「%@」及其中的 %d 项以上将被移到废纸篓。",
            .english: "“%@” and %d or more items inside it will be moved to the Trash.",
        ],
        .workspaceDeleteConfirmAction: [
            .simplifiedChinese: "移到废纸篓", .english: "Move to Trash",
        ],
        .workspaceFileOpEmptyName: [
            .simplifiedChinese: "名字不能为空。", .english: "The name can’t be empty.",
        ],
        .workspaceFileOpIllegalName: [
            .simplifiedChinese: "名字里不能有「/」或「:」：%@",
            .english: "A name can’t contain “/” or “:”: %@",
        ],
        .workspaceFileOpExists: [
            .simplifiedChinese: "「%@」已经存在了。", .english: "“%@” already exists.",
        ],
        .workspaceFileOpNotContained: [
            .simplifiedChinese: "只能在工作区里操作。", .english: "Only inside the workspace.",
        ],
        .workspaceFileOpNotADirectory: [
            .simplifiedChinese: "「%@」不是文件夹。", .english: "“%@” is not a folder.",
        ],
        .workspaceFileOpRoot: [
            .simplifiedChinese: "工作区根目录不能删。", .english: "The workspace root can’t be deleted.",
        ],
        .workspaceFileOpFailed: [
            .simplifiedChinese: "操作失败：%@", .english: "The operation failed: %@",
        ],
        .workspaceFileOpRootMove: [
            .simplifiedChinese: "工作区根目录不能搬。", .english: "The workspace root can’t be moved.",
        ],
        .workspaceFileOpOwnSubtree: [
            .simplifiedChinese: "不能把「%@」搬进它自己里面。",
            .english: "“%@” can’t be moved inside itself.",
        ],
        .workspaceOpenInTerminal: [
            .simplifiedChinese: "在终端中打开", .english: "Open in Terminal",
        ],
        .workspaceFileMoved: [
            .simplifiedChinese: "已把「%@」移到「%@」。", .english: "Moved “%@” into “%@”.",
        ],
        .workspaceUndoMove: [
            .simplifiedChinese: "已撤销移动：「%@」已搬回原处。",
            .english: "Undone: “%@” is back where it was.",
        ],
        .workspaceUndo: [.simplifiedChinese: "撤销", .english: "Undo"],
        .workspaceUndoCreation: [
            .simplifiedChinese: "已撤销新建：「%@」已移到废纸篓。",
            .english: "Undone: “%@” was moved to the Trash.",
        ],
        .workspaceUndoRename: [
            .simplifiedChinese: "已撤销改名：「%@」改回「%@」。",
            .english: "Undone: “%@” renamed back to “%@”.",
        ],
        .workspaceUndoDeletion: [
            .simplifiedChinese: "已撤销删除：「%@」已放回原处。",
            .english: "Undone: “%@” is back where it was.",
        ],
        .workspaceUndoTrashMissing: [
            .simplifiedChinese: "「%@」在废纸篓里已经找不到了，撤不回来。",
            .english: "“%@” is no longer in the Trash — it can’t be restored.",
        ],
        .workspaceTreeEmpty: [.simplifiedChinese: "这个目录里没有可显示的条目。", .english: "Nothing to show in this folder."],
        .workspaceLoading: [.simplifiedChinese: "正在读取…", .english: "Loading…"],
        .workspaceSearchTruncated: [.simplifiedChinese: "结果已达上限，请输入更精确的关键词。", .english: "Result limit reached — type a more specific query."],
        .workspaceSearchEmpty: [.simplifiedChinese: "没有匹配的文件。", .english: "No matching files."],
        .workspaceHeaderSearchPlaceholder: [.simplifiedChinese: "搜索文件名或内容…", .english: "Search names or contents…"],
        .workspaceHeaderSearchFilesGroup: [.simplifiedChinese: "文件名", .english: "File names"],
        .workspaceHeaderSearchContentGroup: [.simplifiedChinese: "内容", .english: "Contents"],
        .workspaceHeaderSearchLine: [.simplifiedChinese: "第 %@ 行", .english: "line %@"],
        .workspaceHeaderSearchSkipped: [.simplifiedChinese: "已跳过 %@ 个文件（二进制 / 过大 / 读不出）", .english: "Skipped %@ files (binary / too large / unreadable)"],
        .workspaceHeaderSearchHint: [.simplifiedChinese: "↑↓ 选择 · ↩ 打开并跳到命中行 · esc 清空", .english: "↑↓ select · ↩ open at the hit · esc clear"],
        .workspaceReplacePlaceholder: [.simplifiedChinese: "替换为…（留空则删除命中处）", .english: "Replace with… (empty deletes the hit)"],
        .workspaceReplaceAll: [.simplifiedChinese: "全部替换", .english: "Replace All"],
        .workspaceReplaceSingle: [.simplifiedChinese: "替换这一条", .english: "Replace this hit"],
        .workspaceReplacePreview: [.simplifiedChinese: "替换预览（先看清再应用）", .english: "Replace preview (review before applying)"],
        .workspaceReplaceSummary: [.simplifiedChinese: "将改 %@ 个文件 · 共 %@ 处", .english: "Change %@ files · %@ occurrences"],
        .workspaceReplaceApplied: [.simplifiedChinese: "已替换 %@ 处 · 可撤销", .english: "Replaced %@ · undoable"],
        .workspaceReplaceUndone: [.simplifiedChinese: "已撤销替换", .english: "Replace undone"],
        .archiveUsingWorkspace: [.simplifiedChinese: "未单独指定归档目录，当前使用工作区：%@", .english: "No archive folder chosen — using the workspace: %@"],
        .directoryStatusGranted: [.simplifiedChinese: "已授权读写：%@", .english: "Read-write access granted: %@"],
        .directoryStatusStale: [.simplifiedChinese: "已授权读写：%@（书签已过期，建议重新选择一次）", .english: "Read-write access granted: %@ (bookmark is stale — choose the folder again)"],
        .directoryStatusNotAuthorized: [.simplifiedChinese: "尚未授权目录", .english: "No folder authorised yet"],
        .directoryStatusMissing: [.simplifiedChinese: "目录已不存在：%@", .english: "Folder no longer exists: %@"],
        .directoryStatusDenied: [.simplifiedChinese: "没有访问权限：%@", .english: "Access denied: %@"],
        .directoryStatusFailed: [.simplifiedChinese: "书签无法解析，建议重新选择目录", .english: "Bookmark could not be resolved — choose the folder again"],
        .accountUndecidedTitle: [.simplifiedChinese: "账户功能还没定", .english: "The account feature is not decided yet"],
        .accountUndecidedMessage: [.simplifiedChinese: "「登录后提供什么」还没定：模型配额与计费、配置跨机同步、许可校验，三者的架构代价完全不同。在定下来之前这里只放占位入口，不实现登录流程。密钥与密码也不会参与任何同步。", .english: "What signing in should give you is still undecided: model quota and billing, config sync across machines, and licence checks all cost very differently to build. Until that is settled this stays a placeholder — no sign-in flow is implemented, and secrets never take part in any sync."],
        // 账号与同步界面（片 `云F`）。逐条口径见 `LKey` 里那一段的注释。
        // `.accountSyncNotice` 是契约 `核心契约.md` §10.4 `S4` 要求**逐字**写出的那一句 ——
        // 改这句等于改契约告知口径，改前先回去读 §10.4。
        .menuAccountSync: [.simplifiedChinese: "账户与同步…", .english: "Account & Sync…"],
        .accountSyncTitle: [.simplifiedChinese: "账户与同步", .english: "Account & Sync"],
        .accountTabSignIn: [.simplifiedChinese: "登录", .english: "Sign in"],
        .accountTabSignUp: [.simplifiedChinese: "注册", .english: "Create account"],
        .accountUsernameLabel: [.simplifiedChinese: "用户名", .english: "Username"],
        .accountUsernamePlaceholder: [.simplifiedChinese: "登录用的用户名", .english: "Your sign-in username"],
        .accountPasswordLabel: [.simplifiedChinese: "口令", .english: "Password"],
        .accountConfirmPasswordLabel: [.simplifiedChinese: "确认口令", .english: "Confirm password"],
        .accountPhoneLabel: [.simplifiedChinese: "手机号", .english: "Phone number"],
        .accountSendCodeAction: [.simplifiedChinese: "发送验证码", .english: "Send code"],
        .accountCodeLabel: [.simplifiedChinese: "验证码", .english: "Verification code"],
        .accountCodeSent: [.simplifiedChinese: "验证码已发出，请查收短信。", .english: "Code sent — check your text messages."],
        .accountSignInAction: [.simplifiedChinese: "登录", .english: "Sign in"],
        .accountSignUpAction: [.simplifiedChinese: "注册", .english: "Create account"],
        .accountSignInFailed: [.simplifiedChinese: "用户名或口令不对。", .english: "Wrong username or password."],
        .accountSignInIncomplete: [.simplifiedChinese: "登录没能完成：网络或服务暂时不可用，请稍后重试。", .english: "Sign-in didn't complete — the network or service is unavailable, so try again shortly."],
        .accountSignUpNeedsCode: [.simplifiedChinese: "先点「发送验证码」，再用收到的验证码注册。", .english: "Send a code first, then register with the code you receive."],
        .accountSignUpFailedVerification: [.simplifiedChinese: "手机号或验证码不对，请检查后重试。", .english: "The phone number or the code is wrong — check both and try again."],
        .accountSignUpFailedTooOften: [.simplifiedChinese: "发送太频繁，请稍后再试。", .english: "Sending too often — try again in a moment."],
        .accountSignUpFailedUsernameTaken: [.simplifiedChinese: "这个用户名已经被占用，换一个再试。", .english: "That username is taken — pick another one."],
        .accountSignUpFailedWeakPassword: [.simplifiedChinese: "服务端不接受这个口令（强度不足）：请用长一些、且混有大小写字母、数字或符号的口令。", .english: "The server rejected this password as too weak — use a longer one mixing upper and lower case, digits or symbols."],
        .accountSignUpFailedIncomplete: [.simplifiedChinese: "注册没能完成：网络或服务暂时不可用，请稍后重试。", .english: "Sign-up didn't complete — the network or service is unavailable, so try again shortly."],
        .accountFieldPhoneEmpty: [.simplifiedChinese: "请先填手机号。", .english: "Enter a phone number first."],
        .accountFieldCodeEmpty: [.simplifiedChinese: "请填验证码（点「发送验证码」后收到的短信里那几位）。", .english: "Enter the code from the text message (send one first)."],
        .accountFieldUsernameEmpty: [.simplifiedChinese: "请先填用户名。", .english: "Enter a username first."],
        .accountFieldUsernameTooShort: [.simplifiedChinese: "用户名至少 3 个字符。", .english: "A username needs at least 3 characters."],
        .accountFieldUsernameInvalid: [.simplifiedChinese: "用户名只能用英文字母、数字、下划线或短横线，最长 32 个字符。", .english: "A username uses letters, digits, underscore or hyphen, at most 32 characters."],
        .accountFieldPasswordTooShort: [.simplifiedChinese: "口令至少 8 个字符。", .english: "A password needs at least 8 characters."],
        .accountFieldConfirmMismatch: [.simplifiedChinese: "两次输入的口令不一样。", .english: "The two passwords don't match."],
        .accountSignedInLabel: [.simplifiedChinese: "已登录", .english: "Signed in"],
        .accountMultiDeviceHint: [.simplifiedChinese: "同一条账号可以在多台设备上同时登录，各端会话互相独立；这里只退出当前设备。", .english: "The same account can be signed in on several devices at once with independent sessions; this only signs out the current device."],
        .accountSignOutAction: [.simplifiedChinese: "退出登录", .english: "Sign out"],
        .accountSyncToggle: [.simplifiedChinese: "同步到云端", .english: "Sync to the cloud"],
        .accountSyncNotice: [.simplifiedChinese: "当前不是端到端加密 —— 内容在云端可读", .english: "This is not end-to-end encrypted — content is readable in the cloud"],
        .accountSyncHintOn: [.simplifiedChinese: "只同步笔记正文与随正文的元数据；附件单列。", .english: "Only note bodies and their metadata sync; attachments are handled separately."],
        .accountSyncHintOff: [.simplifiedChinese: "关闭时不会向云端发送任何内容。", .english: "While off, nothing is sent to the cloud."],
        .accountSyncNeedsSignIn: [.simplifiedChinese: "登录后才能开启云同步。", .english: "Sign in first to turn on cloud sync."],
        .notesCloudRestore: [.simplifiedChinese: "从云端全量还原笔记…", .english: "Restore All Notes from Cloud…"],
        .notesCloudRestoreDone: [.simplifiedChinese: "已从云端还原：新建 %d 条 / 更新 %d 条。", .english: "Restored from the cloud: %d created / %d updated."],
        .notesCloudRestoreNeedsSync: [.simplifiedChinese: "先从「账户与同步…」登录并打开「同步到云端」，才能从云端还原。", .english: "Sign in under Account & Sync and turn on Sync to the cloud first."],
        .notesCloudRestoreFailed: [.simplifiedChinese: "从云端还原中断：已落库的可能只是一部分，请检查网络后再试一次。", .english: "Cloud restore stopped part-way: only some notes may have been written. Check the network and try again."],
        .accountRecoveryEntry: [.simplifiedChinese: "找回 / 重置口令…", .english: "Recover or reset password…"],
        .accountRecoveryDeferred: [.simplifiedChinese: "这个入口先留着：找回 / 重置的本体还没做。重置后该账号的既有会话会全部作废。", .english: "This entry point is reserved: the reset flow itself isn't built yet. A reset invalidates every existing session for that account."],
        .menuFormat: [.simplifiedChinese: "格式化代码", .english: "Format Code"],
        .menuToggleTaskCheckbox: [.simplifiedChinese: "翻转任务框勾选", .english: "Toggle Task Checkbox"],
        .symbolKindFunction: [.simplifiedChinese: "函数", .english: "function"],
        .symbolKindType: [.simplifiedChinese: "类型", .english: "type"],
        .symbolKindVariable: [.simplifiedChinese: "变量", .english: "variable"],
        .symbolKindTable: [.simplifiedChinese: "表", .english: "table"],
        .symbolKindAlias: [.simplifiedChinese: "别名", .english: "alias"],
        .symbolKindColumn: [.simplifiedChinese: "列", .english: "column"],
        .symbolLineLabel: [.simplifiedChinese: "行", .english: "line"],
        .symbolGoToDefinitionHint: [.simplifiedChinese: "⌘ 点击跳到定义", .english: "⌘-click to jump to definition"],
        .symbolNoDefinitionInFile: [.simplifiedChinese: "本文件里没有它的定义（跨文件与语言服务器不在本期）", .english: "No definition in this file (cross-file and language servers are out of scope for now)"],
        .symbolNoSymbolsForLanguage: [.simplifiedChinese: "这个类型不建符号表", .english: "No symbol table for this file type"],
        .menuAppearance: [.simplifiedChinese: "外观…", .english: "Appearance…"],
        .appearanceTitle: [.simplifiedChinese: "外观", .english: "Appearance"],
        .appearanceAccentSection: [.simplifiedChinese: "强调色", .english: "Accent Color"],
        .appearanceAccentHint: [.simplifiedChinese: "强调色只用在选中态、主按钮与焦点环上，其余保持中性。", .english: "Used only for selections, the primary button and focus rings; everything else stays neutral."],
        .appearanceThemeNote: [.simplifiedChinese: "主题跟随系统外观：浅色走原生精致，深色走专业暗色。", .english: "Theme follows the system appearance: refined native in light, pro dark in dark."],
        .accentWhaleBlue: [.simplifiedChinese: "鲸鱼蓝", .english: "Whale Blue"],
        .accentDeepTeal: [.simplifiedChinese: "深海青", .english: "Deep Teal"],
        .accentWhaleMagenta: [.simplifiedChinese: "鲸心品红", .english: "Whale Magenta"],
        .designThemeTechBlue: [.simplifiedChinese: "科技蓝", .english: "Tech Blue"],
        .designThemeBeanGreen: [.simplifiedChinese: "豆芽绿", .english: "Bean Sprout Green"],
        .designThemeRoseGold: [.simplifiedChinese: "玫瑰金", .english: "Rose Gold"],
        .designThemeStardust: [.simplifiedChinese: "星空紫", .english: "Star Purple"],
        .designThemeDeepSpace: [.simplifiedChinese: "深空苍穹", .english: "Deep Space"],
        .accentBeanGreen: [.simplifiedChinese: "豆芽绿", .english: "Bean Sprout Green"],
        .accentRoseGold: [.simplifiedChinese: "玫瑰金", .english: "Rose Gold"],
        .accentStardust: [.simplifiedChinese: "星空紫", .english: "Star Purple"],
        .accentDeepSpace: [.simplifiedChinese: "深空蓝", .english: "Deep Space Blue"],
        .appearanceNebulaSkin: [.simplifiedChinese: "星云皮肤", .english: "Nebula skin"],
        .appearanceNebulaSkinHint: [.simplifiedChinese: "在表面上叠加星云云气与星点（星空紫：NASA「宇宙悬崖」观感；深空苍穹：规范页的紫 / 青 / 品红三色，只走边角）。关闭后回到纯色表面。", .english: "Overlays nebula clouds and stars on surfaces that declare them (Star Purple: NASA Cosmic Cliffs; Deep Space: the spec's violet / cyan / magenta, corners only). Turn off for plain surfaces."],
        .appearanceWallpaperSkin: [.simplifiedChinese: "壁纸皮肤", .english: "Wallpaper skin"],
        .wallpaperCityLake: [.simplifiedChinese: "城市之湖", .english: "City Lake"],
        .wallpaperLevelSteady: [.simplifiedChinese: "稳", .english: "Steady"],
        .wallpaperLevelBalanced: [.simplifiedChinese: "中", .english: "Balanced"],
        .wallpaperLevelVivid: [.simplifiedChinese: "震撼", .english: "Vivid"],
        .wallpaperCosmicCliff: [.simplifiedChinese: "宇宙悬崖", .english: "Cosmic Cliff"],
        .appearanceWallpaperSkinHint: [.simplifiedChinese: "在表面之下垫一张照片，面板半透明透出它（只对声明了壁纸的主题生效；不透明度与蒙版都是定值，改观感改的是值表）。关闭后逐像素回到纯色表面。", .english: "Puts a photo *behind* the surfaces and makes them translucent (only for themes that declare a wallpaper; both the mask and the opacities are fixed values — tune the value table, not the view). Turn off for plain surfaces."],
        .appearanceDesignThemeSection: [.simplifiedChinese: "主题（配色方案）", .english: "Theme (Color Scheme)"],
        .appearanceDesignThemeHint: [.simplifiedChinese: "一个主题是一组令牌值（底色基调 + 强调色家族 + 语法着色），不是只换一个强调色；选定后立即生效并记住。", .english: "A theme is a whole set of token values (base surfaces + accent family + syntax colours), not just one accent colour; it takes effect immediately and is remembered."],
        .appearanceDesignThemeDerived: [.simplifiedChinese: "推导草案", .english: "Derived draft"],
        .appearanceDesignThemeDerivedNote: [.simplifiedChinese: "豆芽绿 / 玫瑰金 暂为推导草案：Linux 版的实际色值到位后整表替换（不留两套）。", .english: "Bean Sprout Green / Rose Gold are currently derived drafts: once the Linux build's real values arrive, the whole table is replaced (no two versions kept)."],
        .appearanceDesignThemeSampleText: [.simplifiedChinese: "订单查询", .english: "Query orders"],
        .appearanceAccentThemeNote: [.simplifiedChinese: "主题会同时套用它的配套强调色；这里可以单独覆盖（覆盖后不再跟随主题）。", .english: "A theme also applies its matching accent colour; you can override it here (it then stops following the theme)."],
        .tableDesignAlterTitle: [.simplifiedChinese: "编辑表结构", .english: "Edit Table Structure"],
        .tableDesignApply: [.simplifiedChinese: "应用变更", .english: "Apply changes"],
        .tableDesignNoChanges: [.simplifiedChinese: "没有改动。", .english: "No changes."],
        .tableDesignDestructive: [.simplifiedChinese: "以下变更会动到已有数据（删列 / 改类型），请确认：", .english: "These changes affect existing data (dropping a column or changing a type):"],
        .tableDesignPrimaryKeyLocked: [.simplifiedChinese: "主键在「编辑表结构」里只读：改主键要先删约束再重建，容易误伤数据，留待后续版本。", .english: "Primary keys are read-only while editing: changing one means dropping and recreating a constraint, which is easy to get wrong. Deferred to a later version."],
        .tableDesignIndexes: [.simplifiedChinese: "索引", .english: "Indexes"],
        .tableDesignAddIndex: [.simplifiedChinese: "加索引", .english: "Add index"],
        .tableDesignIndexName: [.simplifiedChinese: "索引名", .english: "Index name"],
        .tableDesignIndexColumns: [.simplifiedChinese: "列（逗号分隔）", .english: "Columns (comma separated)"],
        .tableDesignIndexUnique: [.simplifiedChinese: "唯一", .english: "Unique"],
        .tableDesignIndexWhere: [.simplifiedChinese: "条件（可选）", .english: "WHERE (optional)"],
        .tableDesignNoIndexes: [.simplifiedChinese: "没有读取到索引（或该库类型不支持读取）", .english: "No indexes were read (or this database type does not support reading them)"],
        .tableDesignConstraints: [.simplifiedChinese: "外键与约束", .english: "Foreign keys and constraints"],
        .tableDesignAddConstraint: [.simplifiedChinese: "加约束（UNIQUE / CHECK）", .english: "Add constraint (UNIQUE / CHECK)"],
        .tableDesignAddForeignKey: [.simplifiedChinese: "加外键", .english: "Add foreign key"],
        .tableDesignConstraintName: [.simplifiedChinese: "约束名", .english: "Constraint name"],
        .tableDesignConstraintDefinition: [.simplifiedChinese: "定义（如 UNIQUE (email) / CHECK (age > 0)）", .english: "Definition (e.g. UNIQUE (email) / CHECK (age > 0))"],
        .tableDesignForeignKeyColumns: [.simplifiedChinese: "本表列", .english: "Local columns"],
        .tableDesignForeignKeyTable: [.simplifiedChinese: "引用表", .english: "Referenced table"],
        .tableDesignOnDelete: [.simplifiedChinese: "删除时", .english: "On delete"],
        .tableDesignOnUpdate: [.simplifiedChinese: "更新时", .english: "On update"],
        .tableDesignNoConstraints: [.simplifiedChinese: "没有读取到约束（或该库类型不支持读取）", .english: "No constraints were read (or this database type does not support reading them)"],
        .tableDesignPrimaryKeyKept: [.simplifiedChinese: "主键不在此处删除（请用 SQL）", .english: "Primary keys are not dropped here (use SQL)"],
        .tableDesignWillDrop: [.simplifiedChinese: "将删除", .english: "will be dropped"],
        .tableDesignExtrasHint: [.simplifiedChinese: "索引与外键在改列之后创建；删除既有对象请在左侧取消勾选。留空的行提交时会被忽略", .english: "Indexes and foreign keys are created after column changes; uncheck an existing object to drop it. Empty rows are ignored on submit"],
        .referentialActionNone: [.simplifiedChinese: "不指定", .english: "Not specified"],
        .referentialActionNoAction: [.simplifiedChinese: "NO ACTION（不动作）", .english: "NO ACTION"],
        .referentialActionRestrict: [.simplifiedChinese: "RESTRICT（禁止）", .english: "RESTRICT"],
        .referentialActionCascade: [.simplifiedChinese: "CASCADE（级联）", .english: "CASCADE"],
        .referentialActionSetNull: [.simplifiedChinese: "SET NULL（置空）", .english: "SET NULL"],
        .referentialActionSetDefault: [.simplifiedChinese: "SET DEFAULT（置默认值）", .english: "SET DEFAULT"],
        .constraintKindPrimaryKey: [.simplifiedChinese: "主键", .english: "Primary key"],
        .constraintKindUnique: [.simplifiedChinese: "唯一", .english: "Unique"],
        .constraintKindForeignKey: [.simplifiedChinese: "外键", .english: "Foreign key"],
        .constraintKindCheck: [.simplifiedChinese: "检查", .english: "Check"],
        .constraintKindOther: [.simplifiedChinese: "其他", .english: "Other"],
        .tableDesignLoading: [.simplifiedChinese: "正在读取表结构…", .english: "Loading table structure…"],
        .tableDesignLoadFailed: [.simplifiedChinese: "读取表结构失败：%@", .english: "Loading the table structure failed: %@"],
        .tableDesignAltered: [.simplifiedChinese: "已更新表 %@（%@ 项变更）。", .english: "Updated table %@ (%@ changes)."],
        .tableDesignAlterFailed: [.simplifiedChinese: "第 %d 条变更执行失败：%@", .english: "Change %d failed: %@"],
        .tableDesignTitle: [.simplifiedChinese: "新建表", .english: "New Table"],
        .tableDesignName: [.simplifiedChinese: "表名", .english: "Table name"],
        .tableDesignSchema: [.simplifiedChinese: "模式（schema，可留空）", .english: "Schema (optional)"],
        .tableDesignSchemaHint: [.simplifiedChinese: "留空表示用当前搜索路径里的模式。", .english: "Leave empty to use the current search path."],
        .tableDesignColumns: [.simplifiedChinese: "列", .english: "Columns"],
        .tableDesignAddColumn: [.simplifiedChinese: "添加列", .english: "Add column"],
        .tableDesignColumnName: [.simplifiedChinese: "列名", .english: "Name"],
        .tableDesignColumnType: [.simplifiedChinese: "类型", .english: "Type"],
        .tableDesignColumnNullable: [.simplifiedChinese: "可空", .english: "Nullable"],
        .tableDesignColumnPrimaryKey: [.simplifiedChinese: "主键", .english: "Primary key"],
        .tableDesignColumnDefault: [.simplifiedChinese: "默认值", .english: "Default"],
        .tableDesignPreview: [.simplifiedChinese: "将要执行的 DDL", .english: "DDL to be executed"],
        .tableDesignCreate: [.simplifiedChinese: "创建", .english: "Create"],
        .tableDesignHint: [.simplifiedChinese: "先核对下面的语句；点「创建」之前不会对数据库做任何事。", .english: "Review the statement below; nothing touches the database until you press Create."],
        .tableDesignCreated: [.simplifiedChinese: "已创建表 %@。", .english: "Created table %@."],
        .tableDesignFailed: [.simplifiedChinese: "创建表失败：%@", .english: "Creating the table failed: %@"],
        .tableDesignInvalid: [.simplifiedChinese: "表定义还有问题，请按提示修正。", .english: "The table definition still has problems; fix the listed items."],
        .tableDesignRemoveColumn: [.simplifiedChinese: "移除这一列", .english: "Remove this column"],
        .tableIssueNameEmpty: [.simplifiedChinese: "请先填写表名。", .english: "Enter a table name first."],
        .tableIssueNameInvalid: [.simplifiedChinese: "表名不合法：%@", .english: "Invalid table name: %@"],
        .tableIssueNoColumns: [.simplifiedChinese: "至少要有一列。", .english: "At least one column is required."],
        .tableIssueColumnNameEmpty: [.simplifiedChinese: "第 %d 列还没有名字。", .english: "Column %d has no name yet."],
        .tableIssueColumnNameInvalid: [.simplifiedChinese: "列名不合法：%@", .english: "Invalid column name: %@"],
        .tableIssueColumnNameDuplicate: [.simplifiedChinese: "列名重复：%@", .english: "Duplicate column name: %@"],
        .tableIssueColumnTypeEmpty: [.simplifiedChinese: "列 %@ 还没有类型。", .english: "Column %@ has no type yet."],
        .archiveTitle: [.simplifiedChinese: "查询归档", .english: "Query Archive"],
        .archiveEnable: [.simplifiedChinese: "自动保存执行的 SQL（按天一个文件）", .english: "Auto-save executed SQL (one file per day)"],
        .archiveEnableHint: [.simplifiedChinese: "执行成功后把语句追加进当天的 .sql 文件：同一条 SQL 只累计执行次数，不重复抄写。文件本身可以直接拿去执行。", .english: "After a successful run the statement is appended to that day's .sql file. Repeated statements only increase a run count instead of being copied again, and the file itself is runnable."],
        .archiveChooseDirectory: [.simplifiedChinese: "选择归档目录…", .english: "Choose archive folder…"],
        .archiveDirectoryGranted: [.simplifiedChinese: "归档目录：%@", .english: "Archive folder: %@"],
        .archiveDirectoryNotAuthorized: [.simplifiedChinese: "尚未选择归档目录。", .english: "No archive folder chosen yet."],
        .archiveDirectoryHint: [.simplifiedChinese: "文件写在所选目录的 queries/ 子目录下，例如 queries/2026-09-23.sql。", .english: "Files go into a queries/ subfolder of the chosen folder, e.g. queries/2026-09-23.sql."],
        .archiveSaved: [.simplifiedChinese: "已归档到 %@（当天 %d 条）", .english: "Archived to %@ (%d today)"],
        .archiveFailed: [.simplifiedChinese: "查询归档写入失败：%@", .english: "Writing the query archive failed: %@"],
        .archiveDirectoryStale: [.simplifiedChinese: "（授权书签已过期，建议重新选择一次）", .english: " (the bookmark is stale; please re-select it)"],
        .archiveOpenFolder: [.simplifiedChinese: "在访达中显示", .english: "Reveal in Finder"],
        .lowerPaneProblem: [.simplifiedChinese: "问题", .english: "Problems"],
        .lowerPaneOutput: [.simplifiedChinese: "输出", .english: "Output"],
        .lowerPaneTerminal: [.simplifiedChinese: "终端", .english: "Terminal"],
        .lowerPaneDebugConsole: [.simplifiedChinese: "调试控制台", .english: "Debug Console"],
        .lowerPaneHistory: [.simplifiedChinese: "历史", .english: "History"],
        .lowerPaneChanges: [.simplifiedChinese: "变更", .english: "Changes"],
        .gitNoWorkspace: [.simplifiedChinese: "还没有选择工作区 —— Git 变更以工作区根目录为准。",
                          .english: "No workspace yet — Git changes are read from the workspace folder."],
        .gitNotRepository: [.simplifiedChinese: "这个目录不是一个 Git 仓库（没有 .git）。",
                            .english: "This folder is not a Git repository (no .git)."],
        .gitNoGit: [.simplifiedChinese: "这台机器上找不到 git 命令，读不到仓库状态。",
                    .english: "The git command was not found on this machine; repository state is unavailable."],
        .gitTimedOut: [.simplifiedChinese: "git 没有在预期时间内返回（仓库太大或磁盘很忙）。",
                       .english: "git did not answer in time (huge repository or a busy disk)."],
        .gitStatusFailed: [.simplifiedChinese: "读仓库状态失败（退出码 %d），下面可能是旧结果。",
                           .english: "Reading the repository state failed (exit code %d); what follows may be stale."],
        .gitClean: [.simplifiedChinese: "工作区干净：没有未提交的改动。",
                    .english: "Working tree clean: nothing uncommitted."],
        .gitRefresh: [.simplifiedChinese: "重新读取", .english: "Refresh"],
        .gitReadOnlyNote: [.simplifiedChinese: "只读：这里不提交、不推送，也不改暂存区。",
                           .english: "Read-only: nothing here commits, pushes, or touches the index."],
        .gitAheadBehind: [.simplifiedChinese: "领先 %d · 落后 %d",
                          .english: "%d ahead · %d behind"],
        .gitBranchLabel: [.simplifiedChinese: "分支", .english: "Branch"],
        .gitPickFile: [.simplifiedChinese: "在左边选一个文件看逐行差异。",
                       .english: "Pick a file on the left to see its line-by-line diff."],
        .gitDiffUnavailable: [.simplifiedChinese: "这个文件的差异读不出来（退出码 %d）。",
                              .english: "Could not read this file's diff (exit code %d)."],
        .gitDiffBinary: [.simplifiedChinese: "二进制文件：不显示逐行差异。",
                         .english: "Binary file: no line-by-line diff."],
        .gitDiffEmptySide: [.simplifiedChinese: "这一侧没有可显示的差异（可能只改了权限或文件名）。",
                            .english: "No diff to show on this side (maybe only mode or name changed)."],
        .gitDiffTruncated: [.simplifiedChinese: "差异太长，只显示前 %d 行。",
                            .english: "Diff too long; showing the first %d lines only."],
        .gitDiffNoNewline: [.simplifiedChinese: "（末尾没有换行）", .english: "(no newline at end)"],
        .gitDiffStaged: [.simplifiedChinese: "已暂存（工作区没有更多改动）",
                         .english: "Staged (no further working-tree changes)"],
        .gitDiffUnstaged: [.simplifiedChinese: "未暂存（工作区相对暂存区）",
                           .english: "Unstaged (working tree against the index)"],
        .gitDiffIgnoreWhitespace: [.simplifiedChinese: "忽略空白",
                                   .english: "Ignore whitespace"],
        .gitDiffContextLines: [.simplifiedChinese: "上下文 %d 行",
                               .english: "%d lines of context"],
        .gitDiffFoldHidden: [.simplifiedChinese: "⋯ %d 行未变",
                             .english: "⋯ %d unchanged lines"],
        .gitDiffFoldExpand: [.simplifiedChinese: "展开这 %d 行",
                             .english: "Show these %d lines"],
        .gitDiffShowMore: [.simplifiedChinese: "还有 %d 行未显示 · 显示更多",
                           .english: "%d more lines · Show more"],
        .gitDiffEmptyAfterWhitespace: [.simplifiedChinese: "忽略空白之后，这一侧没有可显示的差异。",
                                       .english: "Nothing to show on this side once whitespace is ignored."],
        .gitChangeUntracked: [.simplifiedChinese: "未跟踪", .english: "Untracked"],
        .gitChangeAdded: [.simplifiedChinese: "新增", .english: "Added"],
        .gitChangeModified: [.simplifiedChinese: "已修改", .english: "Modified"],
        .gitChangeDeleted: [.simplifiedChinese: "已删除", .english: "Deleted"],
        .gitChangeRenamed: [.simplifiedChinese: "已重命名", .english: "Renamed"],
        .gitChangeCopied: [.simplifiedChinese: "已复制", .english: "Copied"],
        .gitChangeConflicted: [.simplifiedChinese: "有冲突", .english: "Conflicted"],
        .gitChangeTypeChanged: [.simplifiedChinese: "类型变了", .english: "Type changed"],
        .gitChangeUnknown: [.simplifiedChinese: "认不出的状态", .english: "Unrecognized state"],
        .gitOmittedEntries: [.simplifiedChinese: "另有 %d 条改动没有列出（仓库改动太多）。",
                             .english: "%d more changes are not listed (too many)."],
        .lowerPaneToggle: [.simplifiedChinese: "显示 / 隐藏下方面板", .english: "Show/Hide Bottom Pane"],
        .lowerPaneHide: [.simplifiedChinese: "收起面板", .english: "Collapse pane"],
        .lowerPaneExpand: [.simplifiedChinese: "展开面板", .english: "Expand pane"],
        .lowerPaneMaximize: [.simplifiedChinese: "最大化面板", .english: "Maximize pane"],
        .lowerPaneRestore: [.simplifiedChinese: "恢复面板", .english: "Restore pane"],
        .lowerPaneProblemSkipped: [.simplifiedChinese: "SQL 超过 %@ 字符，已暂停实时语法检查（执行与语法高亮不受影响）", .english: "SQL is longer than %@ characters, so real-time syntax checking is paused (running and highlighting are unaffected)"],
        .lowerPaneProblemEmpty: [.simplifiedChinese: "还没有问题。执行 SQL 的错误与语法诊断会出现在这里。", .english: "No problems. SQL errors and syntax diagnostics will show up here."],
        .lowerPaneOutputEmpty: [.simplifiedChinese: "还没有输出。执行 SQL 的状态、影响行数与耗时摘要会出现在这里。", .english: "No output yet. Execution status, affected rows and timings will show up here."],
        .lowerPaneDebugPlaceholder: [.simplifiedChinese: "调试控制台占位：等客户端具备编程 IDE 能力（断点 / 变量查看 / 求值）时接入。", .english: "Debug console placeholder: to be wired up when the client gains IDE-style debugging (breakpoints, variables, evaluation)."],
        .lowerPaneClear: [.simplifiedChinese: "清空", .english: "Clear"],
        .lowerPaneReceipts: [.simplifiedChinese: "回执", .english: "Receipts"],
        .receiptEmpty: [.simplifiedChinese: "还没有执行回执 —— 每次执行（成功 / 失败 / 被拦下 / 取消）都会在这里留一条，带执行时刻、影响行数、耗时与错误原文。",
                        .english: "No receipts yet — every run (succeeded, failed, blocked, cancelled) leaves one here with the time, rows affected, duration and error text."],
        .receiptCopyOne: [.simplifiedChinese: "复制这条回执", .english: "Copy this receipt"],
        .receiptCopyAll: [.simplifiedChinese: "复制全部回执", .english: "Copy all receipts"],
        .receiptExport: [.simplifiedChinese: "导出回执…", .english: "Export receipts…"],
        .receiptClear: [.simplifiedChinese: "清空回执", .english: "Clear receipts"],
        .receiptCopied: [.simplifiedChinese: "已复制 %d 条回执（内容已脱敏）", .english: "Copied %d receipts (secrets already masked)"],
        .receiptExported: [.simplifiedChinese: "已导出 %d 条回执到 %@", .english: "Exported %d receipts to %@"],
        .receiptExportFailed: [.simplifiedChinese: "导出回执失败：%@", .english: "Exporting receipts failed: %@"],
        .receiptCleared: [.simplifiedChinese: "回执已清空", .english: "Receipts cleared"],
        .receiptCopyEmpty: [.simplifiedChinese: "还没有回执可复制 —— 执行一次之后这里会有一条。", .english: "No receipts to copy yet — run a query and one shows up here."],
        .receiptExportEmpty: [.simplifiedChinese: "还没有回执可导出 —— 执行一次之后这里会有一条。", .english: "No receipts to export yet — run a query and one shows up here."],
        .receiptClearEmpty: [.simplifiedChinese: "还没有回执可清空。", .english: "No receipts to clear."],
        .receiptTitle: [.simplifiedChinese: "执行回执", .english: "Execution receipt"],
        .receiptExecutedAt: [.simplifiedChinese: "执行时刻", .english: "Executed at"],
        .receiptOutcome: [.simplifiedChinese: "结局", .english: "Outcome"],
        .receiptDuration: [.simplifiedChinese: "耗时", .english: "Duration"],
        .receiptSeconds: [.simplifiedChinese: "%.3f 秒", .english: "%.3f s"],
        .receiptAffectedRows: [.simplifiedChinese: "影响行数", .english: "Rows affected"],
        .receiptAffectedUnmeasured: [.simplifiedChinese: "未测到（这一跑没有报行数）", .english: "not measured (this run reported no row count)"],
        .receiptStatements: [.simplifiedChinese: "语句数", .english: "Statements"],
        .receiptConnection: [.simplifiedChinese: "连接", .english: "Connection"],
        .receiptDatabase: [.simplifiedChinese: "库", .english: "Database"],
        .receiptScope: [.simplifiedChinese: "范围", .english: "Scope"],
        .receiptResults: [.simplifiedChinese: "结果集", .english: "Result sets"],
        .receiptResultsFormat: [.simplifiedChinese: "%d 个 · 共 %d 行 × %d 列", .english: "%d · %d rows × %d columns"],
        .receiptResultsTruncated: [.simplifiedChinese: "其中 %d 个被截断", .english: "%d of them truncated"],
        .receiptError: [.simplifiedChinese: "错误原文", .english: "Error"],
        .receiptSQL: [.simplifiedChinese: "SQL 原文", .english: "SQL"],
        .receiptRedaction: [.simplifiedChinese: "脱敏", .english: "Redacted"],
        .receiptRedactionFormat: [.simplifiedChinese: "%d 处（口令 %d · 连接串 %d）", .english: "%d places (%d secrets, %d in URLs)"],
        .receiptOutcomeSucceeded: [.simplifiedChinese: "成功", .english: "Succeeded"],
        .receiptOutcomeFailed: [.simplifiedChinese: "失败", .english: "Failed"],
        .receiptOutcomeCancelled: [.simplifiedChinese: "已取消", .english: "Cancelled"],
        .receiptOutcomeRefused: [.simplifiedChinese: "未发出", .english: "Not sent"],
        .treeMenuEmpty: [.simplifiedChinese: "这一行没有可用的操作", .english: "No actions for this row"],
        .maintenanceTitle: [.simplifiedChinese: "维护任务编排", .english: "Maintenance tasks"],
        .maintenanceSaveNote: [.simplifiedChinese: "存进笔记", .english: "Save to notes"],
        .notesTitle: [.simplifiedChinese: "笔记", .english: "Notes"],
        .noteSidecarLost: [.simplifiedChinese: "旁挂样式定位失败：第 %@ 次出现的「%@」已不存在", .english: "Sidecar style could not be located: occurrence %@ of %@ is gone"],
        .noteLostColor: [.simplifiedChinese: "颜色 %@", .english: "color %@"],
        .licenseMissing: [.simplifiedChinese: "还没有放许可证（当前呈现 Standard）", .english: "No license yet (Standard is shown)"],
        .activityNotes: [.simplifiedChinese: "笔记", .english: "Notes"],
        .menuViewNotes: [.simplifiedChinese: "笔记视图", .english: "Notes View"],
        // 窗口标题与标题栏搜索栏（FR-EDIT-37）：品牌名中英同值；占位文案按语言各一份。
        .appBrand: [.simplifiedChinese: "Doyah Studio", .english: "Doyah Studio"],
        .windowSearchPlaceholder: [.simplifiedChinese: "搜索…", .english: "Search…"],
        .licenseUnreadable: [.simplifiedChinese: "许可证文件读不出来（格式不对或已损坏）", .english: "The license file cannot be read (bad format or corrupted)"],
        .licenseUnreadableWithReason: [.simplifiedChinese: "许可证读不出来：%@", .english: "Cannot read the license: %@"],
        .licenseActive: [.simplifiedChinese: "许可证有效", .english: "License is valid"],
        .licenseExpired: [.simplifiedChinese: "许可证已于 %@ 到期（已降级到 Standard，数据未受影响）", .english: "The license expired on %@ (downgraded to Standard; your data is untouched)"],
        .licenseInvalidSignature: [.simplifiedChinese: "许可证签名无效（可能被改过，或用的不是我们的公钥）", .english: "The license signature is invalid (it may have been modified, or it is not signed by our key)"],
        .licenseFromFuture: [.simplifiedChinese: "许可证来自更新的版本（v%@），本版无法识别", .english: "The license comes from a newer version (v%@); this build cannot read it"],
        .licenseUnknownEdition: [.simplifiedChinese: "许可证的能力组合不是已知档位", .english: "The license capability set is not a known edition"],
        .licenseAreaNotInEdition: [.simplifiedChinese: "当前版本不含「%@」——「版本与许可证…」里能看到各版包含什么", .english: "This edition does not include %@ — see Version and License… for what each edition contains"],
        .licFeatureNotes: [.simplifiedChinese: "笔记（记录 / 标签 / 搜索 / 提醒）", .english: "Notes (capture, tags, search, reminders)"],
        .licFeatureAICapture: [.simplifiedChinese: "AI 产物随手沉淀到笔记", .english: "Capture AI output into notes"],
        .licFeatureDatabase: [.simplifiedChinese: "数据库客户端（连接 / 查询 / 元数据 / 结果集）", .english: "Database client (connections, queries, metadata, results)"],
        .licFeatureWorkspace: [.simplifiedChinese: "工作区（文件树 / 编辑器 / 终端）", .english: "Workspace (file tree, editor, terminal)"],
        .licFeatureAllStandard: [.simplifiedChinese: "Standard 的全部功能", .english: "Everything in Standard"],
        .licFeatureAllPro: [.simplifiedChinese: "Pro 的全部功能", .english: "Everything in Pro"],
        .licFeatureLink: [.simplifiedChinese: "数据库与笔记联动（SQL / 表结构 / 诊断结论入笔记）", .english: "Database-to-notes links (SQL, schema, diagnosis findings)"],
        .licDoSectionTitle: [.simplifiedChinese: "这个应用能帮你做什么", .english: "What this app does for you"],
        .licDoDatabaseTitle: [.simplifiedChinese: "连库就查", .english: "Query it directly"],
        .licDoDatabaseLine: [.simplifiedChinese: "连上 MySQL / PostgreSQL，写一句 SQL 就看到表格；整张表一句话导成 CSV。", .english: "Connect to MySQL or PostgreSQL, run a query, see the table — and export a whole table to CSV in one click."],
        .licDoCodeTitle: [.simplifiedChinese: "打开就能写", .english: "Open and start coding"],
        .licDoCodeLine: [.simplifiedChinese: "文件树、多页签、终端在同一屏；这次改过哪几行，一眼看清。", .english: "File tree, tabs and terminal on one screen; see at a glance which lines you changed."],
        .licDoAgentTitle: [.simplifiedChinese: "说一句就干完", .english: "Say it and it is done"],
        .licDoAgentLine: [.simplifiedChinese: "它自己读文件、改代码、跑命令，做完给你清单和差异；不满意，一次全撤回。", .english: "It reads files, edits code and runs commands, then shows you the file list and the diff — undo the whole batch if you do not like it."],
        .licDoNotesTitle: [.simplifiedChinese: "想到就记", .english: "Jot it down"],
        .licDoNotesLine: [.simplifiedChinese: "打上标签、搜得到，到点提醒你。", .english: "Tag it, find it later, get reminded when it matters."],
        .licDoLinkTitle: [.simplifiedChinese: "查完就存", .english: "Save what you found"],
        .licDoLinkLine: [.simplifiedChinese: "把结论连同 SQL 一起存进笔记，下次翻出来接着用。", .english: "Save the finding — SQL included — into your notes, ready for next time."],
        .licDoIntro: [.simplifiedChinese: "一个窗口里：连库查数、写代码、让 AI 干活、随手记。", .english: "Query your databases, edit code, let the AI do the work, and keep notes — in one window."],
        .licDoTrust: [.simplifiedChinese: "全部在本机运行：你的库、你的代码、你的笔记，不经过我们的服务器。", .english: "Everything runs on your Mac: your databases, your code and your notes never pass through our servers."],
        .licDoIncluded: [.simplifiedChinese: "当前版本已含", .english: "Included"],
        .licDoNeedsEdition: [.simplifiedChinese: "需 %@", .english: "Needs %@"],
        .menuAboutLicense: [.simplifiedChinese: "版本与许可证…", .english: "Version and License…"],
        .licAboutTitle: [.simplifiedChinese: "版本与许可证", .english: "Version and License"],
        .licAboutEdition: [.simplifiedChinese: "当前版本：", .english: "Current edition:"],
        .licAboutLicensePath: [.simplifiedChinese: "许可证文件：%@", .english: "License file: %@"],
        .licAboutNoLicenseFile: [.simplifiedChinese: "许可证文件：%@（这个文件还不存在）", .english: "License file: %@ (this file does not exist yet)"],
        .licAboutInstallHint: [.simplifiedChinese: "拿到许可证后，把文件放到上面这个位置，再点「重新读取许可证」——不用重启。", .english: "Once you have a license, put the file at the path above and press Reload License — no restart needed."],
        .licAboutOpenFolder: [.simplifiedChinese: "打开许可证所在文件夹", .english: "Open license folder"],
        .licAboutReload: [.simplifiedChinese: "重新读取许可证", .english: "Reload license"],
        .licAboutDevicesTitle: [.simplifiedChinese: "设备配额", .english: "Device quota"],
        .licAboutDevices: [.simplifiedChinese: "已用 %@ / %@ 台：%@", .english: "Used %@ of %@: %@"],
        .licAboutNoDevices: [.simplifiedChinese: "许可证里还没有登记设备（配额 %@ 台）", .english: "No device is registered in the license yet (quota %@)"],
        .licAboutDeviceRemaining: [.simplifiedChinese: "还能登记 %@ 台。换机时先释放旧机，再登记新机。", .english: "You can register %@ more. When switching machines, release the old one first."],
        .licAboutDeviceRelease: [.simplifiedChinese: "释放这台设备", .english: "Release this device"],
        .licAboutDeviceRegister: [.simplifiedChinese: "把这台 Mac 登记为授权设备", .english: "Register this Mac"],
        .licAboutDeviceQuotaFull: [.simplifiedChinese: "配额已满（%@ 台）：先释放一台再登记（建议：%@）", .english: "Quota is full (%@ devices): release one first (suggested: %@)"],
        .licAboutUpgradeTitle: [.simplifiedChinese: "其它版本能做什么", .english: "What the other editions include"],
        .licAboutHidden: [.simplifiedChinese: "没授权的区不显示（不是灰掉诱导）：放上对应版本的许可证，它就出现在活动栏上。", .english: "Unauthorized areas are hidden outright (not greyed out as a tease): add the matching license and the area appears on the activity bar."],
        .licAboutActivityItems: [.simplifiedChinese: "活动栏上现在有：", .english: "Currently on the activity bar:"],
        .licAboutNoActivityItems: [.simplifiedChinese: "（一个区都没有：许可证坏了或档位不可识别，见上面的状态）", .english: "(no area at all: the license is broken or its edition is unrecognized — see the status above)"],
        .licAboutAppVersion: [.simplifiedChinese: "应用版本：", .english: "App version:"],
        .licEditionStandard: [.simplifiedChinese: "Standard（笔记）", .english: "Standard (notes)"],
        .licEditionPro: [.simplifiedChinese: "Pro（工作区 + 数据库）", .english: "Pro (workspace + database)"],
        .licEditionUltra: [.simplifiedChinese: "Ultra（全部三块）", .english: "Ultra (all three areas)"],
        .licenseNotesNotIncluded: [.simplifiedChinese: "当前版本不含笔记（Standard / Ultra 才有）", .english: "This edition does not include notes (only Standard and Ultra do)"],
        .noteLostSize: [.simplifiedChinese: "字号 %@", .english: "size %@"],
        .noteExportDegraded: [.simplifiedChinese: "Markdown 表达不了，导出后丢失：「%@」%@", .english: "Markdown cannot express this; lost on export: %@ %@"],
        .noteArchiveTags: [.simplifiedChinese: "标签", .english: "Tags"],
        .noteArchiveAttachments: [.simplifiedChinese: "附件", .english: "Attachments"],
        .noteHTMLLostStyle: [.simplifiedChinese: "样式值 %@ 渲不出来（%@），导出 HTML 时按无样式处理", .english: "Style value %@ cannot be rendered (%@); exported as unstyled"],
        .noteHTMLLostUnknownField: [.simplifiedChinese: "文字「%@」上有一个不认得的字段 %@，没有渲出来", .english: "Note text %@ carries unknown field %@, which was not rendered"],
        .menuNotes: [.simplifiedChinese: "笔记…", .english: "Notes…"],
        .notesNew: [.simplifiedChinese: "新建", .english: "New"],
        .notesSave: [.simplifiedChinese: "保存", .english: "Save"],
        .notesFormatBold: [.simplifiedChinese: "粗体", .english: "Bold"],
        .notesFormatItalic: [.simplifiedChinese: "斜体", .english: "Italic"],
        .notesFormatUnderline: [.simplifiedChinese: "下划线", .english: "Underline"],
        .notesFormatHighlight: [.simplifiedChinese: "荧光笔（淡黄）", .english: "Highlighter (pale yellow)"],
        .notesFormatCode: [.simplifiedChinese: "行内代码", .english: "Code"],
        .notesFormatLink: [.simplifiedChinese: "链接", .english: "Link"],
        .notesLinkTitle: [.simplifiedChinese: "链接地址", .english: "Link URL"],
        .notesLinkPlaceholder: [.simplifiedChinese: "https://…（清空则去掉链接）", .english: "https://… (clear to remove)"],
        .notesFormatCheckbox: [.simplifiedChinese: "勾选框", .english: "Checkbox"],
        .notesFormatOrdered: [.simplifiedChinese: "有序编号", .english: "Numbered list"],
        .notesFormatUnordered: [.simplifiedChinese: "无序编号", .english: "Bulleted list"],
        .notesDelete: [.simplifiedChinese: "删除", .english: "Delete"],
        .notesSearchPlaceholder: [.simplifiedChinese: "搜索标题 / 正文 / 标签", .english: "Search title, body or tags"],
        .notesEmpty: [.simplifiedChinese: "还没有笔记", .english: "No notes yet"],
        .noteSearchNoMatch: [.simplifiedChinese: "没有匹配的笔记（笔记还在，换个词试试）", .english: "No matching notes (they are still there — try another word)"],
        .noteSearchSubstring: [.simplifiedChinese: "这次是子串匹配（全文检索需要 3 个字以上，或这一次没命中）", .english: "Matched as a substring this time (full-text search needs 3+ characters, or found nothing here)"],
        .noteSearchUnavailable: [.simplifiedChinese: "检索没跑成：%@（下面列出的是全部笔记）", .english: "Search did not run: %@ (all notes are listed below)"],
        .notesTagsPlaceholder: [.simplifiedChinese: "标签（空格或逗号分开）", .english: "Tags (separate with spaces or commas)"],
        .notesSourceHint: [.simplifiedChinese: "来源由创建时记下，之后编辑不会改它", .english: "The source is recorded at creation and is not changed by later edits"],
        .notesAutoSavePending: [.simplifiedChinese: "未保存", .english: "Unsaved"],
        .notesAutoSaveSaving: [.simplifiedChinese: "保存中…", .english: "Saving…"],
        .notesAutoSaveFailed: [.simplifiedChinese: "自动保存失败", .english: "Auto-save failed"],
        .notesAutoSaveFailedStatus: [.simplifiedChinese: "自动保存失败：%@（改动仍在编辑器里，没有丢）", .english: "Auto-save failed: %@ (your edits are still in the editor, nothing was lost)"],
        .notesUntitled: [.simplifiedChinese: "无标题", .english: "Untitled"],
        .notesContainsRowData: [.simplifiedChinese: "含数据", .english: "contains data"],
        .notesSourcePrefix: [.simplifiedChinese: "来源：", .english: "Source: "],
        .notesSyncConflictsStripTitle: [.simplifiedChinese: "%d 条笔记同步时两边都改了，两版都留着", .english: "%d notes changed on two devices at once — both versions were kept"],
        .notesSyncConflictSheetTitle: [.simplifiedChinese: "同步冲突", .english: "Sync conflicts"],
        .notesSyncConflictLosingVersion: [.simplifiedChinese: "被覆盖的那一版", .english: "Overwritten version"],
        .notesSyncConflictWinnerVersion: [.simplifiedChinese: "现在这一版", .english: "Current version"],
        .notesSyncConflictKeepLosing: [.simplifiedChinese: "以我这版为准", .english: "Keep this version"],
        .notesSyncConflictKeepCurrent: [.simplifiedChinese: "就以现在这版为准", .english: "Keep the current version"],
        .notesSyncConflictSaveAsNote: [.simplifiedChinese: "另存为新笔记", .english: "Save as new note"],
        .notesSyncConflictDeviceUnknown: [.simplifiedChinese: "来源不明", .english: "Unknown source"],
        .notesSyncConflictVersionLine: [.simplifiedChinese: "第 %d 版 · %@ · %@", .english: "rev %d · %@ · %@"],
        .notesSyncConflictVersionLineUnknown: [.simplifiedChinese: "第 %d 版 · 来源不明（旧记录没留下这一版的设备与时间）", .english: "rev %d · unknown source (the older record did not keep this version's device and time)"],
        .notesSyncConflictSavedAsNote: [.simplifiedChinese: "已另存为一条新笔记：%@", .english: "Saved as a new note: %@"],
        .notesSyncConflictKeptMine: [.simplifiedChinese: "已采用被覆盖的那一版：%@（可在版本历史里回退）", .english: "Kept the overwritten version: %@ (you can roll back from version history)"],
        .notesSyncConflictKeptCurrent: [.simplifiedChinese: "已保留现在这一版", .english: "Kept the current version"],
        .notesSyncConflictEmpty: [.simplifiedChinese: "没有冲突：两版一致时不会留副本", .english: "No conflicts: nothing is kept when both versions match"],
        .notesDataMigrated: [.simplifiedChinese: "笔记数据已迁到独立目录（%d 条），旧文件也留了一份备份", .english: "Notes data moved to its own folder (%d items); the old file is kept as a backup"],
        .notesEngineMigrated: [.simplifiedChinese: "笔记已搬进本机数据库（%d 条），旧的 notes.json 留了一份备份", .english: "Notes moved into the local database (%d items); the old notes.json is kept as a backup"],
        .notesMigrationNeedsAttention: [.simplifiedChinese: "笔记数据迁移没做完：%@（原文件仍在原处，没有丢）", .english: "Notes data migration did not finish: %@ (the original file is still in place, nothing was lost)"],
        .notesFileUnreadable: [.simplifiedChinese: "笔记文件读不出来：%@（已按空列表显示，原文件未改动）", .english: "The notes file could not be read: %@ (showing an empty list; the file itself is untouched)"],
        // 默认容器的名字是**要落库、要显示给用户的数据** —— 所以由语言表给、由调用方传进 Core
        // （`Scripts/check-core-localization.py` 的覆盖面之内）。
        .notesDefaultShelfName: [.simplifiedChinese: "笔记本架", .english: "Shelf"],
        .notesDefaultNotebookName: [.simplifiedChinese: "笔记本", .english: "Notebook"],
        .notesAllNotes: [.simplifiedChinese: "全部笔记", .english: "All Notes"],
        .notesShelfEntry: [.simplifiedChinese: "笔记本架", .english: "Shelf"],
        .notesSearchScopeTitle: [.simplifiedChinese: "搜索范围", .english: "Search scope"],
        .notesSearchScopeCurrent: [.simplifiedChinese: "当前范围", .english: "Current scope"],
        .notesSearchScopeAll: [.simplifiedChinese: "全部笔记本", .english: "All notebooks"],
        .notesRowNotebook: [.simplifiedChinese: "属于：%@", .english: "In: %@"],
        // 删除确认框（队列 `L-97` 界面半第二片）：动作与顺序由 `ContainerRemovalPrompt` 给，
        // 这里只放词句。「影响面」那句分四种形状 —— 两个数分开成句，才不会读成「将影响 0 个笔记本」。
        .notesRemoveNotebookMenu: [.simplifiedChinese: "删除笔记本…", .english: "Delete Notebook…"],
        .notesRemoveShelfMenu: [.simplifiedChinese: "删除笔记本架…", .english: "Delete Shelf…"],
        .notesRemoveConfirmTitle: [.simplifiedChinese: "要删除「%@」吗？", .english: "Delete “%@”?"],
        .notesRemoveDefaultNotAllowed: [.simplifiedChinese: "「%@」是默认容器，不能删除。", .english: "“%@” is the default container and cannot be deleted."],
        .notesRemoveMoveToDefaultNotebook: [.simplifiedChinese: "移到默认笔记本", .english: "Move to Default Notebook"],
        .notesRemoveMoveToDefaultShelf: [.simplifiedChinese: "笔记本整架移到默认架", .english: "Move notebooks to Default Shelf"],
        .notesRemoveDeleteNotebookTogether: [.simplifiedChinese: "一并删除里面的笔记", .english: "Delete its notes too"],
        .notesRemoveDeleteShelfTogether: [.simplifiedChinese: "一并删除架里的笔记本", .english: "Delete the shelf’s notebooks too"],
        .notesRemoveCancel: [.simplifiedChinese: "取消", .english: "Cancel"],
        .notesRemoveSummaryEmpty: [.simplifiedChinese: "里面还是空的，删除不影响任何笔记。", .english: "It is empty — nothing will be affected."],
        .notesRemoveSummaryNotes: [.simplifiedChinese: "将影响 %d 条笔记。", .english: "This will affect %d notes."],
        .notesRemoveSummaryNotebooks: [.simplifiedChinese: "将影响 %d 个笔记本。", .english: "This will affect %d notebooks."],
        .notesRemoveSummaryBoth: [.simplifiedChinese: "将影响 %d 个笔记本、%d 条笔记。", .english: "This will affect %d notebooks and %d notes."],
        .notesRemoveNoSelection: [.simplifiedChinese: "没有选中可删除的条目，先选一条再点删除。", .english: "Nothing is selected — pick an item first, then delete."],
        .notesMoveMenu: [.simplifiedChinese: "移动到…", .english: "Move to…"],
        .notesMoveNoOtherNotebook: [.simplifiedChinese: "只有一个笔记本，没有别的地方可移。", .english: "Only one notebook exists — nowhere else to move it."],
        .notesMoveCurrentMark: [.simplifiedChinese: "（当前）", .english: " (current)"],
        .notesNewNotebook: [.simplifiedChinese: "新建笔记本", .english: "New notebook"],
        .notesMoveShelfMenu: [.simplifiedChinese: "移动到其它架…", .english: "Move to another shelf…"],
        .notesMoveNoOtherShelf: [.simplifiedChinese: "只有一个架，没有别的地方可移。", .english: "Only one shelf exists — nowhere else to move it."],
        .notesMoveShelfCurrentMark: [.simplifiedChinese: "（当前架）", .english: " (current shelf)"],
        .notesNewNotebookTitle: [.simplifiedChinese: "新建笔记本", .english: "New notebook"],
        .notesNewNotebookNoShelf: [.simplifiedChinese: "还没有笔记本架，建不了笔记本。", .english: "There is no shelf yet — a notebook needs one."],
        .notesQuickCapture: [.simplifiedChinese: "快速记录", .english: "Quick capture"],
        .notesQuickCaptureTitle: [.simplifiedChinese: "快速记录", .english: "Quick capture"],
        .notesQuickCapturePlaceholder: [.simplifiedChinese: "先写第一行 —— 它会成为标题，不用另起标题", .english: "Start with the first line — it becomes the title, no separate title needed"],
        .notesQuickCaptureUntitled: [.simplifiedChinese: "未命名速记", .english: "Untitled capture"],
        .notesQuickCaptureSave: [.simplifiedChinese: "存下", .english: "Save"],
        .notesQuickCaptured: [.simplifiedChinese: "已记下「%@」", .english: "Captured \u{201C}%@\u{201D}"],
        .notesQuickCaptureHotKeyTaken: [.simplifiedChinese: "⌥⌘N 被别的应用占用了 —— 仍可从命令面板「快速记录」进入", .english: "⌥⌘N is taken by another app — use Quick capture in the command palette instead"],
        .notesRenameMenu: [.simplifiedChinese: "重命名…", .english: "Rename…"],
        .notesRenameTitle: [.simplifiedChinese: "重命名", .english: "Rename"],
        .notesEditNamePlaceholder: [.simplifiedChinese: "名字", .english: "Name"],
        .notesEditConfirm: [.simplifiedChinese: "确定", .english: "OK"],
        .notesEditCancel: [.simplifiedChinese: "取消", .english: "Cancel"],
        .notesMoveUp: [.simplifiedChinese: "上移", .english: "Move up"],
        .notesMoveDown: [.simplifiedChinese: "下移", .english: "Move down"],
        // 队列 `L-97` 界面半第五片（批量多选 + 拖拽）。
        .notesMoveSelectedMenu: [.simplifiedChinese: "移动选中的 %d 条…", .english: "Move %d selected notes…"],
        .notesSelectionCount: [.simplifiedChinese: "已选 %d 条", .english: "%d selected"],
        .notesDropAlreadyThere: [.simplifiedChinese: "这几条已经在「%@」里了。", .english: "These notes are already in “%@”."],
        .notesDragHint: [.simplifiedChinese: "可把笔记拖到左边的笔记本上", .english: "Drag notes onto a notebook on the left"],
        // 队列 `L-184`（三栏重排）：中栏卡片右下角那一枚相对时间。**数字走 `%@` 槽**
        // —— 档位与数字由 Core 的 `NoteRelativeTime` 给，句子只在这里（中英各一）。
        .notesTimeJustNow: [.simplifiedChinese: "刚刚", .english: "Just now"],
        .notesTimeMinutesAgo: [.simplifiedChinese: "%@ 分钟前", .english: "%@ min ago"],
        .notesTimeHoursAgo: [.simplifiedChinese: "%@ 小时前", .english: "%@ hr ago"],
        .notesTimeYesterday: [.simplifiedChinese: "昨天", .english: "Yesterday"],
        .notesTimeDaysAgo: [.simplifiedChinese: "%@ 天前", .english: "%@ days ago"],
        // 队列 `L-100`（待办清单界面）：两个段头 + 四个截止档位 + 「无截止」。同样**都没有数字槽**。
        .todoSectionOpen: [.simplifiedChinese: "未完成", .english: "Open"],
        .todoSectionCompleted: [.simplifiedChinese: "已完成", .english: "Completed"],
        .todoDueNone: [.simplifiedChinese: "无截止", .english: "No due date"],
        .todoTagsNone: [.simplifiedChinese: "无标签", .english: "No tags"],
        .todoInlineEditHint: [.simplifiedChinese: "就地改这一行", .english: "Edit this row in place"],
        .todoUndoRemoval: [.simplifiedChinese: "撤销", .english: "Undo"],
        .todoRemovalUndone: [.simplifiedChinese: "已恢复那一条", .english: "Restored that item"],
        .todoDueOverdue: [.simplifiedChinese: "已过期", .english: "Overdue"],
        .todoDueToday: [.simplifiedChinese: "今天", .english: "Today"],
        .todoDueThisWeek: [.simplifiedChinese: "本周", .english: "This Week"],
        .todoDueLater: [.simplifiedChinese: "以后", .english: "Later"],
        .todoSortDue: [.simplifiedChinese: "截止时间", .english: "Due date"],
        .todoSortPriority: [.simplifiedChinese: "优先级", .english: "Priority"],
        .todoSortCreated: [.simplifiedChinese: "创建时间", .english: "Created"],
        .todoFilterAll: [.simplifiedChinese: "全部", .english: "All"],
        .todoFilterToday: [.simplifiedChinese: "今天", .english: "Today"],
        .todoFilterThisWeek: [.simplifiedChinese: "本周", .english: "This Week"],
        .todoFilterOverdue: [.simplifiedChinese: "已过期", .english: "Overdue"],
        .todoFilterNoDue: [.simplifiedChinese: "无截止", .english: "No due date"],
        .todoGroupNone: [.simplifiedChinese: "不分组", .english: "No grouping"],
        .todoGroupStatus: [.simplifiedChinese: "按状态", .english: "By status"],
        .todoGroupDue: [.simplifiedChinese: "按时间", .english: "By time"],
        .todoGroupTag: [.simplifiedChinese: "按标签", .english: "By tag"],
        .todoGroupUntagged: [.simplifiedChinese: "未分类", .english: "Untagged"],
        // 队列 `L-100` **组织与检索界面半**（清单那一屏的三条切换器 + 第二句空态话）。
        .todoSortLabel: [.simplifiedChinese: "排序", .english: "Sort"],
        .todoFilterLabel: [.simplifiedChinese: "筛选", .english: "Filter"],
        .todoGroupLabel: [.simplifiedChinese: "分组", .english: "Group"],
        .todosEmptyFiltered: [.simplifiedChinese: "这一档没有任务", .english: "No tasks in this view"],
        // 队列 `L-100` **界面半第一片**（待办那一屏的入口 / 空态 / 编辑器 / 行上动作）：都没有数字槽。
        .notesModuleTodos: [.simplifiedChinese: "待办", .english: "Todos"],
        // `FR-NTS-ALL-HOME-001`：设置里那一段（标题 / 一句边界说明）—— 只有两个取值，
        // 两个取值的名字复用上面 `.notesModuleTodos` 与 `.notesTitle`（同一个概念不另起说法）。
        .notesLandingSection: [.simplifiedChinese: "笔记首屏", .english: "Notes landing page"],
        .notesLandingHint: [
            .simplifiedChinese: "打开笔记区时先落在哪一屏。默认笔记；改这里只影响下次启动，不动笔记与待办数据。",
            .english: "Which screen Notes opens on. Default: Notes. Takes effect from the next launch and never changes your notes or todos."
        ],
        .todosEmpty: [.simplifiedChinese: "还没有待办", .english: "No todos yet"],
        .todoTitlePlaceholder: [.simplifiedChinese: "待办标题", .english: "Todo title"],
        .todoNoteLabel: [.simplifiedChinese: "备注", .english: "Note"],
        .todoDueLabel: [.simplifiedChinese: "截止", .english: "Due"],
        .todoHasDueLabel: [.simplifiedChinese: "有截止时间", .english: "Has due date"],
        .todoPriorityLabel: [.simplifiedChinese: "优先级", .english: "Priority"],
        .todoPriorityLow: [.simplifiedChinese: "低", .english: "Low"],
        .todoPriorityNormal: [.simplifiedChinese: "普通", .english: "Normal"],
        .todoPriorityHigh: [.simplifiedChinese: "高", .english: "High"],
        .todoMarkDone: [.simplifiedChinese: "标记完成", .english: "Mark as done"],
        .todoMarkOpen: [.simplifiedChinese: "标记未完成", .english: "Mark as open"],
        .todoDelete: [.simplifiedChinese: "删除待办", .english: "Delete todo"],
        // `FR-NTS-TODO-LINK-001`：任务 ↔ 笔记双向转化（详情里那一行 + 两个动作 + 两句如实交代）。
        .todoLinkSectionTitle: [.simplifiedChinese: "关联", .english: "Links"],
        .todoLinkCreateTodo: [.simplifiedChinese: "生成任务", .english: "Create task"],
        .todoLinkCreateNote: [.simplifiedChinese: "记成笔记", .english: "Save as note"],
        .todoLinkFromNote: [.simplifiedChinese: "来自笔记", .english: "From note"],
        .todoLinkFromTodo: [.simplifiedChinese: "来自任务", .english: "From task"],
        .todoLinkGeneratedTodo: [.simplifiedChinese: "已生成任务", .english: "Task created"],
        .todoLinkGeneratedNote: [.simplifiedChinese: "已生成笔记", .english: "Note created"],
        .todoLinkSourceDeleted: [.simplifiedChinese: "来源已删除", .english: "Source deleted"],
        .todoLinkUndo: [.simplifiedChinese: "撤销转化", .english: "Undo conversion"],
        .todoLinkOpen: [.simplifiedChinese: "打开对方", .english: "Open the other item"],
        .todoLinkUndone: [.simplifiedChinese: "已撤销转化", .english: "Conversion undone"],
        .todoLinkMissingObject: [.simplifiedChinese: "对方已不在了", .english: "The other item is gone"],
        .todoLinkCreatedTodo: [.simplifiedChinese: "已生成任务：%@", .english: "Task created: %@"],
        .todoLinkCreatedNote: [.simplifiedChinese: "已生成笔记：%@", .english: "Note created: %@"],
        .todoLinkUndoneStatus: [
            .simplifiedChinese: "已撤销转化（删掉的是这次生成的那一条，原对象没动）",
            .english: "Conversion undone (the generated item was removed; the original is untouched)"
        ],
        .todoLinkNeedsSavedNote: [
            .simplifiedChinese: "先保存这条笔记，再生成任务",
            .english: "Save this note before creating a task"
        ],
        .todoMissing: [.simplifiedChinese: "这条待办已经不在了", .english: "That todo is gone"],
        // `FR-NTS-TODO-LIST-001`（本体四字段之「重复规则」）：轴名 / 六种说法 / 周内七天 /
        // 「选哪几天」。**档位与归一全在 `Core/TodoRepeat.swift`**，这里只有句子。
        // 「每 N 天 / 每 N 周」带数字槽（`%d`）；「每周 %@」里填的是周内名字（不是数字）。
        .todoRepeatLabel: [.simplifiedChinese: "重复", .english: "Repeat"],
        .todoRepeatNone: [.simplifiedChinese: "不重复", .english: "Does not repeat"],
        .todoRepeatDaily: [.simplifiedChinese: "每天", .english: "Every day"],
        .todoRepeatWeekly: [.simplifiedChinese: "每周", .english: "Every week"],
        .todoRepeatEveryDays: [.simplifiedChinese: "每 %d 天", .english: "Every %d days"],
        .todoRepeatEveryWeeks: [.simplifiedChinese: "每 %d 周", .english: "Every %d weeks"],
        .todoRepeatWeekdays: [.simplifiedChinese: "每周 %@", .english: "Every %@"],
        .todoRepeatPickDays: [.simplifiedChinese: "选哪几天", .english: "Which days"],
        .todoRepeatIntervalCount: [.simplifiedChinese: "间隔", .english: "Interval"],
        .todoRepeatIntervalUnit: [.simplifiedChinese: "单位", .english: "Unit"],
        .todoRepeatEveryDayUnit: [.simplifiedChinese: "天", .english: "day(s)"],
        .todoRepeatEveryWeekUnit: [.simplifiedChinese: "周", .english: "week(s)"],
        .todoRepeatModeInterval: [.simplifiedChinese: "自定义间隔", .english: "Custom interval"],
        .todoRepeatModeWeekdays: [.simplifiedChinese: "每周几天", .english: "Days of week"],
        .todoAll: [.simplifiedChinese: "全部待办", .english: "All todos"],
        // 队列 `L-100` **Core 半第二片**（日历）：两档视图的名字（切换器读 `TodoCalendarView.key`）。
        .todoCalendarMonth: [.simplifiedChinese: "月", .english: "Month"],
        .todoCalendarWeek: [.simplifiedChinese: "周", .english: "Week"],
        // 队列 `L-100` **界面半第二片**（日历那一屏）。
        .todoPaneList: [.simplifiedChinese: "清单", .english: "List"],
        .todoPaneCalendar: [.simplifiedChinese: "日历", .english: "Calendar"],
        .todoCalendarToday: [.simplifiedChinese: "今天", .english: "Today"],
        .todoCalendarPrevious: [.simplifiedChinese: "往前翻", .english: "Previous"],
        .todoCalendarNext: [.simplifiedChinese: "往后翻", .english: "Next"],
        .todoCalendarNoDay: [.simplifiedChinese: "这一天没有任务", .english: "Nothing on this day"],
        .todoCalendarDayCount: [.simplifiedChinese: "这一天 %@ 条", .english: "%@ on this day"],
        // 逾期两句（`FR-NTS-TODO-CALENDAR-002` 判据③）：标只回答「这一条逾期了」，
        // 顶部那句回答「这一天里几条逾期」—— 两者都是**事实陈述**，不写「请尽快处理」这类命令。
        .todoOverdueBadge: [.simplifiedChinese: "逾期", .english: "Overdue"],
        .todoCalendarOverdueCount: [.simplifiedChinese: "其中逾期 %@ 条", .english: "%@ overdue"],
        // 片 `TD-CAL-1`：日历「选中日」那两枚入口（两枚都是**动作**，提示句与按钮语义同一句）。
        .todoCalendarNewTodo: [.simplifiedChinese: "新建待办", .english: "New todo"],
        .todoCalendarWriteNote: [.simplifiedChinese: "写笔记", .english: "Write note"],
        .todoReschedule: [.simplifiedChinese: "改期", .english: "Reschedule"],
        // `FR-NTS-TODO-CALENDAR-001` 判据④：「这一条 / 这一串」两句都是**后果**，不是两个动作名 ——
        // 说清改完会发生什么（另一半由 `TodoOccurrenceEditor` 决定），别写成「确定 / 全部」那种看了也不懂的词。
        .todoScopePrompt: [
            .simplifiedChinese: "这是重复任务：只改这一天，还是整串都改？",
            .english: "This task repeats — change just this day, or the whole series?"
        ],
        .todoScopeThisOccurrence: [.simplifiedChinese: "只改这一天", .english: "Only this day"],
        .todoScopeThisSeries: [.simplifiedChinese: "整串都改", .english: "The whole series"],
        .todoWeekdayMonday: [.simplifiedChinese: "周一", .english: "Mon"],
        .todoWeekdayTuesday: [.simplifiedChinese: "周二", .english: "Tue"],
        .todoWeekdayWednesday: [.simplifiedChinese: "周三", .english: "Wed"],
        .todoWeekdayThursday: [.simplifiedChinese: "周四", .english: "Thu"],
        .todoWeekdayFriday: [.simplifiedChinese: "周五", .english: "Fri"],
        .todoWeekdaySaturday: [.simplifiedChinese: "周六", .english: "Sat"],
        .todoWeekdaySunday: [.simplifiedChinese: "周日", .english: "Sun"],
        .lunarTermMinorCold: [.simplifiedChinese: "小寒", .english: "Minor Cold"],
        .lunarTermMajorCold: [.simplifiedChinese: "大寒", .english: "Major Cold"],
        .lunarTermStartOfSpring: [.simplifiedChinese: "立春", .english: "Start of Spring"],
        .lunarTermRainWater: [.simplifiedChinese: "雨水", .english: "Rain Water"],
        .lunarTermAwakeningOfInsects: [.simplifiedChinese: "惊蛰", .english: "Awakening of Insects"],
        .lunarTermSpringEquinox: [.simplifiedChinese: "春分", .english: "Spring Equinox"],
        .lunarTermPureBrightness: [.simplifiedChinese: "清明", .english: "Pure Brightness"],
        .lunarTermGrainRain: [.simplifiedChinese: "谷雨", .english: "Grain Rain"],
        .lunarTermStartOfSummer: [.simplifiedChinese: "立夏", .english: "Start of Summer"],
        .lunarTermGrainFull: [.simplifiedChinese: "小满", .english: "Grain Full"],
        .lunarTermGrainInEar: [.simplifiedChinese: "芒种", .english: "Grain in Ear"],
        .lunarTermSummerSolstice: [.simplifiedChinese: "夏至", .english: "Summer Solstice"],
        .lunarTermMinorHeat: [.simplifiedChinese: "小暑", .english: "Minor Heat"],
        .lunarTermMajorHeat: [.simplifiedChinese: "大暑", .english: "Major Heat"],
        .lunarTermStartOfAutumn: [.simplifiedChinese: "立秋", .english: "Start of Autumn"],
        .lunarTermEndOfHeat: [.simplifiedChinese: "处暑", .english: "End of Heat"],
        .lunarTermWhiteDew: [.simplifiedChinese: "白露", .english: "White Dew"],
        .lunarTermAutumnEquinox: [.simplifiedChinese: "秋分", .english: "Autumn Equinox"],
        .lunarTermColdDew: [.simplifiedChinese: "寒露", .english: "Cold Dew"],
        .lunarTermFrostDescent: [.simplifiedChinese: "霜降", .english: "Frost's Descent"],
        .lunarTermStartOfWinter: [.simplifiedChinese: "立冬", .english: "Start of Winter"],
        .lunarTermMinorSnow: [.simplifiedChinese: "小雪", .english: "Minor Snow"],
        .lunarTermMajorSnow: [.simplifiedChinese: "大雪", .english: "Major Snow"],
        .lunarTermWinterSolstice: [.simplifiedChinese: "冬至", .english: "Winter Solstice"],
        .lunarMonth1st: [.simplifiedChinese: "正", .english: "1"],
        .lunarMonth2nd: [.simplifiedChinese: "二", .english: "2"],
        .lunarMonth3rd: [.simplifiedChinese: "三", .english: "3"],
        .lunarMonth4th: [.simplifiedChinese: "四", .english: "4"],
        .lunarMonth5th: [.simplifiedChinese: "五", .english: "5"],
        .lunarMonth6th: [.simplifiedChinese: "六", .english: "6"],
        .lunarMonth7th: [.simplifiedChinese: "七", .english: "7"],
        .lunarMonth8th: [.simplifiedChinese: "八", .english: "8"],
        .lunarMonth9th: [.simplifiedChinese: "九", .english: "9"],
        .lunarMonth10th: [.simplifiedChinese: "十", .english: "10"],
        .lunarMonth11th: [.simplifiedChinese: "冬", .english: "11"],
        .lunarMonth12th: [.simplifiedChinese: "腊", .english: "12"],
        .lunarMonthLeap1st: [.simplifiedChinese: "闰正", .english: "leap 1"],
        .lunarMonthLeap2nd: [.simplifiedChinese: "闰二", .english: "leap 2"],
        .lunarMonthLeap3rd: [.simplifiedChinese: "闰三", .english: "leap 3"],
        .lunarMonthLeap4th: [.simplifiedChinese: "闰四", .english: "leap 4"],
        .lunarMonthLeap5th: [.simplifiedChinese: "闰五", .english: "leap 5"],
        .lunarMonthLeap6th: [.simplifiedChinese: "闰六", .english: "leap 6"],
        .lunarMonthLeap7th: [.simplifiedChinese: "闰七", .english: "leap 7"],
        .lunarMonthLeap8th: [.simplifiedChinese: "闰八", .english: "leap 8"],
        .lunarMonthLeap9th: [.simplifiedChinese: "闰九", .english: "leap 9"],
        .lunarMonthLeap10th: [.simplifiedChinese: "闰十", .english: "leap 10"],
        .lunarMonthLeap11th: [.simplifiedChinese: "闰冬", .english: "leap 11"],
        .lunarMonthLeap12th: [.simplifiedChinese: "闰腊", .english: "leap 12"],
        .lunarDay1: [.simplifiedChinese: "初一", .english: "1"],
        .lunarDay2: [.simplifiedChinese: "初二", .english: "2"],
        .lunarDay3: [.simplifiedChinese: "初三", .english: "3"],
        .lunarDay4: [.simplifiedChinese: "初四", .english: "4"],
        .lunarDay5: [.simplifiedChinese: "初五", .english: "5"],
        .lunarDay6: [.simplifiedChinese: "初六", .english: "6"],
        .lunarDay7: [.simplifiedChinese: "初七", .english: "7"],
        .lunarDay8: [.simplifiedChinese: "初八", .english: "8"],
        .lunarDay9: [.simplifiedChinese: "初九", .english: "9"],
        .lunarDay10: [.simplifiedChinese: "初十", .english: "10"],
        .lunarDay11: [.simplifiedChinese: "十一", .english: "11"],
        .lunarDay12: [.simplifiedChinese: "十二", .english: "12"],
        .lunarDay13: [.simplifiedChinese: "十三", .english: "13"],
        .lunarDay14: [.simplifiedChinese: "十四", .english: "14"],
        .lunarDay15: [.simplifiedChinese: "十五", .english: "15"],
        .lunarDay16: [.simplifiedChinese: "十六", .english: "16"],
        .lunarDay17: [.simplifiedChinese: "十七", .english: "17"],
        .lunarDay18: [.simplifiedChinese: "十八", .english: "18"],
        .lunarDay19: [.simplifiedChinese: "十九", .english: "19"],
        .lunarDay20: [.simplifiedChinese: "二十", .english: "20"],
        .lunarDay21: [.simplifiedChinese: "廿一", .english: "21"],
        .lunarDay22: [.simplifiedChinese: "廿二", .english: "22"],
        .lunarDay23: [.simplifiedChinese: "廿三", .english: "23"],
        .lunarDay24: [.simplifiedChinese: "廿四", .english: "24"],
        .lunarDay25: [.simplifiedChinese: "廿五", .english: "25"],
        .lunarDay26: [.simplifiedChinese: "廿六", .english: "26"],
        .lunarDay27: [.simplifiedChinese: "廿七", .english: "27"],
        .lunarDay28: [.simplifiedChinese: "廿八", .english: "28"],
        .lunarDay29: [.simplifiedChinese: "廿九", .english: "29"],
        .lunarDay30: [.simplifiedChinese: "三十", .english: "30"],
        .lunarDateTemplate: [.simplifiedChinese: "%@月%@", .english: "%@/%@"],
        // 队列 `L-100` 落法 ④ 的**界面半第一片**（提醒）。这一组里只有「每 N 天 / 每 N 周」两条
        // 带**数字槽**（契约 §2.10 的 `intervalCount` 是数值 ⇒ 槽位写 `%d`，写 `%@` 会印出 (null)），
        // 其余都是文本槽。
        .reminderAttach: [.simplifiedChinese: "挂提醒", .english: "Add reminder"],
        .reminderPresetAtDue: [.simplifiedChinese: "到点时", .english: "At due time"],
        .reminderPresetBefore15m: [.simplifiedChinese: "提前 15 分钟", .english: "15 minutes before"],
        .reminderPresetBefore1h: [.simplifiedChinese: "提前 1 小时", .english: "1 hour before"],
        .reminderPresetBefore1d: [.simplifiedChinese: "提前 1 天", .english: "1 day before"],
        .reminderNeedsDue: [
            .simplifiedChinese: "先给这个任务一个截止时间，才能挂提醒",
            .english: "Give this todo a due time first"
        ],
        .reminderOutOfRange: [
            .simplifiedChinese: "这个提前量算不出日期（早于 1970 年）",
            .english: "That lead time lands before 1970"
        ],
        .reminderSummaryOnce: [.simplifiedChinese: "%@ 提醒一次", .english: "Once at %@"],
        .reminderSummaryEveryDay: [.simplifiedChinese: "每 %d 天 %@ 提醒", .english: "Every %d days at %@"],
        .reminderSummaryEveryWeek: [.simplifiedChinese: "每 %d 周 %@ 提醒", .english: "Every %d weeks at %@"],
        .reminderSummaryWeekly: [.simplifiedChinese: "每周%@ %@ 提醒", .english: "Weekly on %@ at %@"],
        .reminderSummaryUntil: [.simplifiedChinese: "%@（直到 %@）", .english: "%@ until %@"],
        .reminderListSeparator: [.simplifiedChinese: "、", .english: ", "],
        .reminderNext: [.simplifiedChinese: "下次 %@", .english: "Next %@"],
        .reminderExpired: [.simplifiedChinese: "已经结束了", .english: "Already finished"],
        .reminderRuleUnknown: [
            .simplifiedChinese: "这条提醒的规则认不出来",
            .english: "This reminder's rule is unrecognized"
        ],
        .reminderPermissionNotDetermined: [
            .simplifiedChinese: "还没问过系统通知权限",
            .english: "Notification permission has not been asked for yet"
        ],
        .reminderPermissionDenied: [
            .simplifiedChinese: "系统通知已关闭，去「系统设置 › 通知」里打开",
            .english: "Notifications are off — turn them on in System Settings › Notifications"
        ],
        .reminderPermissionAuthorized: [
            .simplifiedChinese: "系统通知已开启",
            .english: "Notifications are on"
        ],
        .reminderNotificationBody: [.simplifiedChinese: "截止时间 %@", .english: "Due %@"],
        // 队列 `L-100` 落法 ④ 界面入口半。三个键**都没有数字槽**。
        .reminderSection: [.simplifiedChinese: "提醒", .english: "Reminder"],
        .reminderRemove: [.simplifiedChinese: "移除提醒", .english: "Remove reminder"],
        .reminderRowBadge: [.simplifiedChinese: "已挂提醒", .english: "Reminder set"],
        // 队列 `L-184` 第二片（左栏「最近」/「标签」+ 中栏排序条）。这一组**都没有数字槽**。
        .notesRecent: [.simplifiedChinese: "最近", .english: "Recent"],
        .notesTagsSection: [.simplifiedChinese: "标签", .english: "Tags"],
        .notesSortBy: [.simplifiedChinese: "排序", .english: "Sort by"],
        .notesSortUpdated: [.simplifiedChinese: "最近更新", .english: "Recently updated"],
        .notesSortCreated: [.simplifiedChinese: "创建时间", .english: "Date created"],
        .notesSortTitle: [.simplifiedChinese: "标题", .english: "Title"],
        // 队列 `L-184` 第三片（左栏「已收藏」+ 中栏筛选开关 + 右键收藏）。同样**都没有数字槽**。
        .notesFavorites: [.simplifiedChinese: "已收藏", .english: "Favorites"],
        // **归档与回收站**（`FR-NTS-NOTE-ORG-001` ③ / `FR-NTS-NOTE-TRASH-001`）。
        // 两条口径写在这里：① 归档**不是删除**（所以它的那一行与「回收站」分开、互不占用）；
        // ② 回收站那一行把**上限**说出来（「保留 N 天 / 最多 M 条」—— 契约 §15.9「上限可见」）。
        .notesArchived: [.simplifiedChinese: "归档", .english: "Archive"],
        .notesArchivedNotice: [.simplifiedChinese: "已归档", .english: "Archived"],
        .notesUnarchived: [.simplifiedChinese: "已取消归档", .english: "Unarchived"],
        .notesArchiveAction: [.simplifiedChinese: "归档", .english: "Archive"],
        .notesUnarchiveAction: [.simplifiedChinese: "取消归档", .english: "Unarchive"],
        .notesArchiveUnavailable: [
            .simplifiedChinese: "这条笔记已经不在了（列表已重读）",
            .english: "That note is gone (the list was reloaded)"
        ],
        .notesTrash: [.simplifiedChinese: "回收站", .english: "Trash"],
        .notesTrashEmpty: [.simplifiedChinese: "回收站是空的", .english: "Trash is empty"],
        .notesTrashLimits: [
            .simplifiedChinese: "回收站：%d / %d 条，保留 %d 天",
            .english: "Trash: %d of %d notes, kept %d days"
        ],
        .notesTrashRestore: [.simplifiedChinese: "恢复", .english: "Restore"],
        .notesTrashPurge: [.simplifiedChinese: "彻底清除", .english: "Delete permanently"],
        .notesTrashPurgeConfirmTitle: [
            .simplifiedChinese: "要彻底清除「%@」吗？",
            .english: "Permanently delete “%@”?"
        ],
        .notesTrashPurgeMessage: [
            .simplifiedChinese: "%d 条笔记的内容会从本机清掉，不可恢复；其中挂着 %d 个附件（附件文件本身不动）。",
            .english: "The content of %d notes will be erased from this Mac and cannot be recovered; %d attachments are referenced (the files themselves stay)."
        ],
        .notesTrashRestored: [.simplifiedChinese: "已恢复", .english: "Restored"],
        .notesTrashRestoredToDefault: [
            .simplifiedChinese: "已恢复；它原来的笔记本不在了，所以落在默认笔记本里",
            .english: "Restored; its original notebook is gone, so it landed in the default notebook"
        ],
        .notesTrashRestoreUnavailable: [
            .simplifiedChinese: "这条已经彻底清除，恢复不了",
            .english: "This one was permanently deleted and cannot be restored"
        ],
        .notesTrashPurgedNotice: [
            .simplifiedChinese: "已按上限清除 %d 条",
            .english: "%d notes were purged (retention limit)"
        ],
        .notesUndo: [.simplifiedChinese: "撤销", .english: "Undo"],
        .notesExportMarkdown: [.simplifiedChinese: "导出 Markdown…", .english: "Export Markdown…"],
        .notesExportPlainText: [.simplifiedChinese: "导出纯文本…", .english: "Export Plain Text…"],
        .notesExportBackup: [.simplifiedChinese: "导出备份包…", .english: "Export Backup…"],
        .notesImportBackup: [.simplifiedChinese: "导入备份包…", .english: "Import Backup…"],
        .notesExportEmpty: [.simplifiedChinese: "没有可导出的笔记", .english: "No notes to export"],
        .notesExported: [.simplifiedChinese: "已导出 %d 条笔记：%@", .english: "Exported %d notes to %@"],
        .notesExportFailed: [.simplifiedChinese: "导出失败：%@", .english: "Export failed: %@"],
        .notesImported: [.simplifiedChinese: "已导入 %d 条笔记（跳过私密 %d 条）", .english: "Imported %d notes (skipped %d private)"],
        .notesImportFailed: [.simplifiedChinese: "导入失败：%@", .english: "Import failed: %@"],
        .notesImportVersionRefused: [.simplifiedChinese: "备份包版本 %d 高于本端支持的 %d，已拒绝导入", .english: "Backup version %d is newer than supported %d; import refused"],
        .notesUndoRestored: [.simplifiedChinese: "已恢复 %d 条", .english: "Restored %d notes"],
        .notesUndoUnavailable: [
            .simplifiedChinese: "这一档还没有整批撤销",
            .english: "This kind of change has no batch undo yet"
        ],
        .notesFavoriteOnly: [.simplifiedChinese: "只看收藏", .english: "Favorites only"],
        .notesMarkFavorite: [.simplifiedChinese: "收藏", .english: "Add to favorites"],
        .notesUnmarkFavorite: [.simplifiedChinese: "取消收藏", .english: "Remove from favorites"],
        .notesFavoriteMissing: [
            .simplifiedChinese: "这条笔记已经不在了（列表已重读）",
            .english: "That note is gone (the list was reloaded)"
        ],
        .notesPinned: [.simplifiedChinese: "已置顶", .english: "Pinned"],
        .notesMarkPinned: [.simplifiedChinese: "置顶", .english: "Pin to top"],
        .notesUnmarkPinned: [.simplifiedChinese: "取消置顶", .english: "Unpin"],
        .notesPinnedMissing: [
            .simplifiedChinese: "这条笔记已经不在了（列表已重读）",
            .english: "That note is gone (the list was reloaded)"
        ],
        // v0.4.0 · N1：历史版本 / 私密保护。
        .notesVersionTitle: [.simplifiedChinese: "历史版本", .english: "Version history"],
        .notesVersionEmpty: [.simplifiedChinese: "还没有历史版本（每次保存留一版）", .english: "No versions yet (one per save)"],
        .notesVersionRollback: [.simplifiedChinese: "回滚到这一版", .english: "Restore this version"],
        .notesVersionRolledBack: [.simplifiedChinese: "已回滚到选中的那一版（回滚本身也记一版）", .english: "Restored that version (the restore is a version too)"],
        .notesVersionRollbackMissing: [.simplifiedChinese: "那一版不在了（历史已重读）", .english: "That version is gone (history was reloaded)"],
        .notesVersionLimit: [.simplifiedChinese: "每篇保留上限（最旧的先丢）：", .english: "Versions kept per note (oldest dropped first): "],
        .notesPrivateTitle: [.simplifiedChinese: "私密", .english: "Private"],
        .notesPrivateOn: [.simplifiedChinese: "已标为私密：不进搜索、不同步、不外发", .english: "Marked private: no search, no sync, no sharing"],
        .notesPrivateOff: [.simplifiedChinese: "已取消私密", .english: "Private flag removed"],
        .notesPrivateUnlockReason: [.simplifiedChinese: "验证以查看这条私密笔记", .english: "Authenticate to open this private note"],
        .notesPrivateDenied: [.simplifiedChinese: "验证没通过，内容没有打开", .english: "Authentication failed; the note was not opened"],
        .notesPrivateSection: [.simplifiedChinese: "私密（需验证）", .english: "Private (needs authentication)"],
        .notesPrivateLocked: [.simplifiedChinese: "点一下验证后查看", .english: "Click to authenticate and open"],
        .notesPrivateConfirmTitle: [.simplifiedChinese: "取消私密？", .english: "Remove the private flag?"],
        .notesPrivateConfirmMessage: [
            .simplifiedChinese: "取消之后这条笔记会回到搜索、同步与导出的面上，需要再按一次确认。",
            .english: "After this the note returns to search, sync and export — this needs one more confirmation."
        ],
        .notesNoteMissing: [.simplifiedChinese: "这条笔记已经不在了（列表已重读）", .english: "That note is gone (the list was reloaded)"],
        .notesAttachTip: [.simplifiedChinese: "插入图片或文件（原文件原样保存）", .english: "Attach an image or file (kept byte for byte)"],
        .notesAttached: [.simplifiedChinese: "已挂上 %d 个附件（原文件原样保存）", .english: "Attached %d file(s), stored byte for byte"],
        .notesAttachNothingToAttachTo: [.simplifiedChinese: "先写一条笔记，再插附件", .english: "Write a note first, then attach a file"],
        .notesAttachFailed: [.simplifiedChinese: "附件没有挂上：%@", .english: "The file was not attached: %@"],
        .notesAttachmentMissing: [.simplifiedChinese: "文件不在了", .english: "File is gone"],
        .notesAttachmentMissingSummary: [.simplifiedChinese: "有 %d 个附件文件已经不在了", .english: "%d attachment file(s) are gone"],
        .notesAttachmentCleanupTitle: [.simplifiedChinese: "附件文件要一起删吗？", .english: "Delete the attachment files too?"],
        .notesAttachmentCleanupMessage: [.simplifiedChinese: "这条笔记挂着 %d 个附件，文件仍在磁盘上。删笔记只删索引，不动文件；要一起删掉吗？", .english: "This note holds %d attachment(s); the files are still on disk. Deleting the note only drops the index — delete the files too?"],
        .notesAttachmentKeepFiles: [.simplifiedChinese: "保留文件", .english: "Keep the files"],
        .notesAttachmentDeleteFiles: [.simplifiedChinese: "一起删掉", .english: "Delete them too"],
        .notesAttachmentFilesDeleted: [.simplifiedChinese: "已删掉 %d 个附件文件", .english: "Deleted %d attachment file(s)"],
        .menuMaintenanceTasks: [.simplifiedChinese: "维护任务…", .english: "Maintenance tasks…"],
        .maintenancePlanLabel: [.simplifiedChinese: "计划（每行一条：task: 类别 ｜ 人话描述 ｜ sql: 语句）", .english: "Plan (one per line: task: kind | description | sql: statement)"],
        .maintenancePlanHint: [.simplifiedChinese: "写操作与 DDL 一律要逐条批准；高开销（REINDEX / 备份 / 恢复）默认一次只放一条。", .english: "Writes and DDL always need step-by-step approval; high-cost ones (REINDEX / backup / restore) are limited to one per run by default."],
        .maintenanceReviewAction: [.simplifiedChinese: "审阅计划", .english: "Review plan"],
        .maintenanceExecuteAction: [.simplifiedChinese: "执行已批准的", .english: "Run approved ones"],
        .maintenanceApproveAction: [.simplifiedChinese: "批准", .english: "Approve"],
        .maintenanceRejectAction: [.simplifiedChinese: "拒绝", .english: "Reject"],
        .maintenanceAllowMultiple: [.simplifiedChinese: "允许一次跑多条高开销（我知情）", .english: "Allow several high-cost tasks in one run (I understand the cost)"],
        .maintenanceNoPlan: [.simplifiedChinese: "还没有计划：先写几行、再点「审阅计划」。", .english: "No plan yet: write a few lines, then press Review plan."],
        .maintenanceNothingApproved: [.simplifiedChinese: "没有已批准且可执行的任务。", .english: "Nothing is approved and runnable."],
        .maintenanceStatePending: [.simplifiedChinese: "待批", .english: "pending"],
        .maintenanceStateApproved: [.simplifiedChinese: "已批准", .english: "approved"],
        .maintenanceStateRejected: [.simplifiedChinese: "已拒绝", .english: "rejected"],
        .maintenanceStateExecuted: [.simplifiedChinese: "已执行", .english: "done"],
        .maintenanceStateFailed: [.simplifiedChinese: "失败", .english: "failed"],
        .maintenanceSandboxedConnection: [.simplifiedChinese: "当前是沙箱构建：备份 / 恢复这类要起外部程序的任务不可执行。", .english: "This is the sandboxed build: tasks that spawn external programs (backup / restore) cannot run."],
        .maintenanceReadOnlyBadge: [.simplifiedChinese: "只读连接：写操作会被拒绝，且批准也不能绕过。", .english: "Read-only connection: writes are refused and approval cannot bypass it."],
        .maintenanceExecutedOne: [.simplifiedChinese: "已执行 %@", .english: "Ran %@"],
        .maintenanceFailedOne: [.simplifiedChinese: "%@ 失败：%@", .english: "%@ failed: %@"],
        .diagnosisTitle: [.simplifiedChinese: "诊断这条查询", .english: "Diagnose this query"],
        .menuDiagnoseQuery: [.simplifiedChinese: "诊断这条查询…", .english: "Diagnose this query…"],
        .diagnosisQuestionField: [.simplifiedChinese: "问题", .english: "Question"],
        .diagnosisGather: [.simplifiedChinese: "取证", .english: "Gather evidence"],
        .diagnosisGathering: [.simplifiedChinese: "正在取证…", .english: "Gathering evidence…"],
        .diagnosisEvidenceSection: [.simplifiedChinese: "证据（结论必须引用编号）", .english: "Evidence (conclusions must cite these ids)"],
        .diagnosisPromptSection: [.simplifiedChinese: "给模型的资料（复制出去问任意模型）", .english: "Material for the model (copy it into any model)"],
        .diagnosisPromptHint: [.simplifiedChinese: "本机没有配置模型端点，所以这里不自动发问：把这段资料粘到你在用的模型里，再把它的回答粘回下面。", .english: "No model endpoint is configured, so nothing is sent automatically: paste this material into the model you use, then paste its reply below."],
        .diagnosisReplySection: [.simplifiedChinese: "模型回答", .english: "Model reply"],
        .diagnosisReplyPlaceholder: [.simplifiedChinese: "把模型的回答原样粘进来（结论行要带 [依据: e1,e2]）", .english: "Paste the model reply as-is (each conclusion line must carry [evidence: e1,e2])"],
        .diagnosisParse: [.simplifiedChinese: "解读回答", .english: "Read the reply"],
        .diagnosisAdviceSection: [.simplifiedChinese: "采纳的建议", .english: "Accepted advice"],
        .diagnosisRejectionsSection: [.simplifiedChinese: "被拒绝的结论（没有依据 / 引用不存在）", .english: "Rejected conclusions (no evidence or unknown citation)"],
        .diagnosisNoEndpoint: [.simplifiedChinese: "没有配置模型端点：这一步只做本地解读，不会把任何数据发出去。", .english: "No model endpoint is configured: this step only reads the reply locally and sends nothing out."],
        .diagnosisInsertSQL: [.simplifiedChinese: "放进编辑器", .english: "Put in editor"],
        .diagnosisEmpty: [.simplifiedChinese: "还没有证据：先点上面的「取证」。", .english: "No evidence yet: press Gather evidence above."],
        .diagnosisRunHint: [.simplifiedChinese: "取证会真的在库里跑 EXPLAIN 与锁查询（只读，不改数据）。", .english: "Gathering really runs EXPLAIN and the lock query on the database (read-only, no changes)."],
        .diagnosisDecisionAllow: [.simplifiedChinese: "可直接执行", .english: "can run directly"],
        .diagnosisDecisionConfirm: [.simplifiedChinese: "需确认", .english: "needs confirmation"],
        .diagnosisDecisionRefused: [.simplifiedChinese: "被拒绝", .english: "refused"],
        .diagnosisRejectedMissing: [.simplifiedChinese: "没有引用任何证据", .english: "cites no evidence"],
        .diagnosisRejectedUnknown: [.simplifiedChinese: "引用了不存在的证据：%@", .english: "cites unknown evidence: %@"],
        .diagnosisRejectedUnparsable: [.simplifiedChinese: "没看懂这一行", .english: "this line could not be parsed"],
        .diagnosisInserted: [.simplifiedChinese: "已放进编辑器（未执行）", .english: "Put in the editor (not executed)"],
        // 连接上下文里的诊断入口（`FR-STD-DB-DIAG-006`）
        .treeActionDiagnose: [.simplifiedChinese: "诊断这个对象…", .english: "Diagnose this object…"],
        .diagnosisScopeSection: [.simplifiedChinese: "诊断上下文（从对象树带进来）", .english: "Diagnosis context (carried in from the object tree)"],
        .diagnosisScopeConnection: [.simplifiedChinese: "连接：%@", .english: "Connection: %@"],
        .diagnosisScopeDatabase: [.simplifiedChinese: "库：%@", .english: "Database: %@"],
        .diagnosisScopeObject: [.simplifiedChinese: "对象：%@ %@", .english: "Object: %@ %@"],
        .diagnosisScopeQuestion: [.simplifiedChinese: "这个对象有什么问题：%@", .english: "What is wrong with this object: %@"],
        .diagnosisScopeOpened: [.simplifiedChinese: "诊断上下文已带入：%@", .english: "Diagnosis context carried in: %@"],
        .diagnosisLastExecutionSection: [.simplifiedChinese: "最近一次执行（本会话）", .english: "Last execution (this session)"],
        .diagnosisLastExecutionNone: [.simplifiedChinese: "未取到：本次会话还没有真正执行过语句（被拒绝 / 没发出去的那几条不算执行）", .english: "Not available: nothing has really been executed in this session (refused or never-sent runs do not count)"],
        .diagnosisLastExecutionLine: [.simplifiedChinese: "耗时 %@ ms · 返回 %@ 行", .english: "%@ ms · %@ rows returned"],
        .diagnosisLastExecutionAffected: [.simplifiedChinese: " · 影响 %@ 行", .english: " · %@ rows affected"],
        .diagnosisLastExecutionFailed: [.simplifiedChinese: "这一跑失败了（错误原文在回执里）", .english: "This run failed (the error text is in the receipt)"],
        .diagnosisReadingUnmeasured: [.simplifiedChinese: "未测到", .english: "not measured"],
        .diagnosisOutcomeSucceeded: [.simplifiedChinese: "成功", .english: "succeeded"],
        .diagnosisOutcomeFailed: [.simplifiedChinese: "失败", .english: "failed"],
        .diagnosisLinkedHint: [.simplifiedChinese: "结论里的对象名可以点：点一下跳到对象树上那个节点。", .english: "Object names in the conclusions are clickable: click one to jump to that node in the object tree."],
        .diagnosisJumpMissing: [.simplifiedChinese: "对象树里找不到这个节点（可能还没展开，或它已经被删掉）。", .english: "That node is not in the object tree (it may not be loaded yet, or it has been dropped)."],
        .diagnosisStatsNoDialect: [.simplifiedChinese: "当前方言没有这类统计视图（未取到，不猜）", .english: "This dialect has no such statistics view (not available, nothing guessed)"],
        .diagnosisStatsBadName: [.simplifiedChinese: "对象名不是合法标识符，不发查询（未取到）", .english: "The object name is not a valid identifier, so no query was sent (not available)"],
        .diagnosisStatsView: [.simplifiedChinese: "视图没有自己的统计（开销记在底层表上，未取到）", .english: "A view has no statistics of its own (the cost sits on its underlying tables; not available)"],
        .diagnosisStatsFunction: [.simplifiedChinese: "函数没有统计视图（未取到）", .english: "Functions have no statistics view (not available)"],
        .diagnosisStatsColumn: [.simplifiedChinese: "列没有独立的统计视图（未取到：要看统计请对所属表发起诊断）", .english: "A column has no statistics view of its own (not available: diagnose the table instead)"],
        .diagnosisStatsSequence: [.simplifiedChinese: "序列没有统计视图（未取到）", .english: "Sequences have no statistics view (not available)"],
        .diagnosisKindServer: [.simplifiedChinese: "服务器", .english: "server"],
        .diagnosisKindDatabase: [.simplifiedChinese: "库", .english: "database"],
        .diagnosisKindSchema: [.simplifiedChinese: "模式", .english: "schema"],
        .diagnosisKindTable: [.simplifiedChinese: "表", .english: "table"],
        .diagnosisKindView: [.simplifiedChinese: "视图", .english: "view"],
        .diagnosisKindColumn: [.simplifiedChinese: "列", .english: "column"],
        .diagnosisKindFunction: [.simplifiedChinese: "函数", .english: "function"],
        .diagnosisKindSequence: [.simplifiedChinese: "序列", .english: "sequence"],
        .mcpRefusedReadOnly: [.simplifiedChinese: "当前连接是只读的（或语句被判为写操作）：该调用被拒绝，批准也不能绕过", .english: "This connection is read-only (or the statement counts as a write): the call is refused and approval cannot bypass it"],
        .mcpApprovalTitle: [.simplifiedChinese: "外部调用审批", .english: "External call approvals"],
        .menuMCPApprovals: [.simplifiedChinese: "外部调用审批…", .english: "External call approvals…"],
        .mcpApprovalPending: [.simplifiedChinese: "待审批（%d）", .english: "Waiting for you (%d)"],
        .mcpApprovalEmpty: [.simplifiedChinese: "现在没有待审批的外部调用。", .english: "No external call is waiting right now."],
        .mcpApprovalAllow: [.simplifiedChinese: "允许这一次", .english: "Allow this one"],
        .mcpApprovalDeny: [.simplifiedChinese: "拒绝", .english: "Deny"],
        .mcpApprovalRefresh: [.simplifiedChinese: "刷新", .english: "Refresh"],
        .mcpApprovalHint: [.simplifiedChinese: "外部智能体每一次需要审批的调用都会出现在这里；批准只对这一次有效（不是给某个工具开总开关）。没人确认时默认不放行。", .english: "Every external call that needs approval shows up here; allowing covers this call only (it is not a blanket switch for the tool). With nobody confirming, nothing runs."],
        .mcpApprovalQueuePath: [.simplifiedChinese: "队列位置：%@", .english: "Queue location: %@"],
        .mcpApprovalDecided: [.simplifiedChinese: "已%@：%@", .english: "%@: %@"],
        .mcpApprovalBadLines: [.simplifiedChinese: "队列里有 %d 行读不出来（已跳过，不影响其余）", .english: "%d unreadable lines in the queue (skipped; the rest still work)"],
        .mcpApprovalDenied: [.simplifiedChinese: "外部调用被拒绝或等待审批超时：没有执行", .english: "The external call was denied or the approval timed out: nothing ran"],
        .agentMCPSection: [.simplifiedChinese: "MCP 服务器", .english: "MCP servers"],
        .agentMCPConfigure: [.simplifiedChinese: "配置 MCP 服务器…", .english: "Configure MCP servers…"],
        .agentMCPHint: [.simplifiedChinese: "远端工具会并进同一张工具表；与内置工具重名的不并，并如实记一条冲突。", .english: "Remote tools join the same tool list; a name that collides with a built-in tool is not merged and the conflict is reported."],
        .mcpServersTitle: [.simplifiedChinese: "MCP 服务器（本机自配）", .english: "MCP servers (configured on this Mac)"],
        .mcpServersHint: [.simplifiedChinese: "每条 server 的 command 与 args 原样起进程（不经过 shell）；改完保存会重新连一次。", .english: "Each server's command and args are started as written (no shell); saving reconnects once."],
        .mcpServersAdd: [.simplifiedChinese: "加一条 server", .english: "Add a server"],
        .mcpServersDelete: [.simplifiedChinese: "删除这条", .english: "Delete this one"],
        .mcpServersSaveAndConnect: [.simplifiedChinese: "保存并重连", .english: "Save and connect"],
        .mcpServersName: [.simplifiedChinese: "名字", .english: "Name"],
        .mcpServersNamePlaceholder: [.simplifiedChinese: "给这条起个名字（重名会被挡）", .english: "A name for this server (duplicates are refused)"],
        .mcpServersEnabled: [.simplifiedChinese: "启用", .english: "Enabled"],
        .mcpServersTransport: [.simplifiedChinese: "传输", .english: "Transport"],
        .mcpServersTransportStdio: [.simplifiedChinese: "stdio（本机进程）", .english: "stdio (local process)"],
        .mcpServersTransportHTTP: [.simplifiedChinese: "http（暂不支持）", .english: "http (not supported yet)"],
        .mcpServersTransportHint: [.simplifiedChinese: "本档只支持 stdio；选 http 会如实标「暂不支持」，不会偷偷当成 stdio 去连。", .english: "Only stdio works right now; picking http is reported as unsupported instead of being silently treated as stdio."],
        .mcpServersCommand: [.simplifiedChinese: "命令", .english: "Command"],
        .mcpServersCommandPlaceholder: [.simplifiedChinese: "可执行文件路径（不经过 shell）", .english: "Path to the executable (no shell)"],
        .mcpServersArgs: [.simplifiedChinese: "参数（一行一个）", .english: "Arguments (one per line)"],
        .mcpServersArgsHint: [.simplifiedChinese: "一行一个参数，行内空格原样保留，空白行忽略。", .english: "One argument per line; spaces inside a line stay as typed; blank lines are ignored."],
        .mcpServersEnv: [.simplifiedChinese: "环境变量（一行一个 KEY=VALUE）", .english: "Environment (one KEY=VALUE per line)"],
        .mcpServersEnvHint: [.simplifiedChinese: "按第一个 = 切开，值里的 = 原样保留；写坏的行在下面点名。", .english: "Split at the first =; later = stay in the value; unreadable lines are named below."],
        .mcpServersTools: [.simplifiedChinese: "发现到的工具", .english: "Discovered tools"],
        .mcpServersToolsEmpty: [.simplifiedChinese: "还没连上——连上之后这里按名字列出远端工具。", .english: "Not connected yet — once it connects, remote tools are listed here by name."],
        .mcpServersToolAutomatic: [.simplifiedChinese: "自动（不问）", .english: "Automatic (no prompt)"],
        .mcpServersToolApproval: [.simplifiedChinese: "必须审批", .english: "Requires approval"],
        .mcpServersToolDisabled: [.simplifiedChinese: "关闭（不注入模型）", .english: "Off (not offered to the model)"],
        .mcpServersStateDisabled: [.simplifiedChinese: "已关闭：不会发起任何连接。", .english: "Off: no connection is made."],
        .mcpServersStateNotConnectable: [.simplifiedChinese: "起不来：%@（%@）——还没到握手那一步。", .english: "Cannot start: %@ (%@) — it never reached the handshake."],
        .mcpServersStateUnsupported: [.simplifiedChinese: "暂不支持这种传输：%@", .english: "This transport is not supported yet: %@"],
        .mcpServersStateUnreachable: [.simplifiedChinese: "连不上：%@", .english: "Cannot connect: %@"],
        .mcpServersStateConnected: [.simplifiedChinese: "已连上 %@（协议 %@）· 工具 %d 个", .english: "Connected to %@ (protocol %@) · %d tools"],
        .mcpServersStateNeverConnected: [.simplifiedChinese: "还没连过——点「保存并重连」试一次。", .english: "Not connected yet — press Save and connect to try."],
        .mcpServersStateReason: [.simplifiedChinese: "原因原样：%@", .english: "Reason as reported: %@"],
        .mcpServersEmptyHint: [.simplifiedChinese: "还没有配置任何 MCP server。加一条之后，它的工具会出现在对话可用的工具里。", .english: "No MCP server configured yet. Add one and its tools become available to the assistant."],
        .mcpServersConfigPath: [.simplifiedChinese: "配置文件：%@", .english: "Config file: %@"],
        .mcpServersSaved: [.simplifiedChinese: "已保存 %d 条；下次对话按新配置连接。", .english: "Saved %d servers; the next conversation connects with them."],
        .mcpServersSaveFailed: [.simplifiedChinese: "保存失败：%@", .english: "Could not save: %@"],
        .mcpServersConnecting: [.simplifiedChinese: "正在连接（起进程要等一会儿）…", .english: "Connecting (starting the process takes a moment)…"],
        .mcpServersSummary: [.simplifiedChinese: "已连上 %d / %d 条", .english: "%d of %d connected"],
        .mcpServersSummaryNotConfigured: [.simplifiedChinese: "还没配置 MCP server", .english: "No MCP server configured"],
        .mcpServersLoadError: [.simplifiedChinese: "配置文件读不出来：%@", .english: "The config file could not be read: %@"],
        .mcpServersProblemEmptyName: [.simplifiedChinese: "第 %d 条没有名字", .english: "Server %d has no name"],
        .mcpServersProblemDuplicateName: [.simplifiedChinese: "第 %d 条与前面重名：%@", .english: "Duplicate name at #%d: %@"],
        .mcpServersProblemNoCommand: [.simplifiedChinese: "第 %d 条没填命令（这条不会起进程）", .english: "Server %d has no command (it will not be started)"],
        .mcpServersProblemTransport: [.simplifiedChinese: "第 %d 条的传输暂不支持：%@", .english: "Transport on #%d is not supported yet: %@"],
        .mcpServersEnvLineBad: [.simplifiedChinese: "第 %d 行环境变量没看懂（要 KEY=VALUE）", .english: "Environment line %d is not KEY=VALUE"],
        .mcpServersNoteConflict: [.simplifiedChinese: "与内置工具重名，没并进来：%@", .english: "Not merged — same name as a built-in tool: %@"],
        .mcpServersNoteDisabled: [.simplifiedChinese: "有 %d 个工具被关掉", .english: "%d tools are switched off"],
        .mysqlConnectTimedOut: [.simplifiedChinese: "连接（含 TLS 与认证）超过 %@ 秒没有完成，已放弃", .english: "The connection (TLS and authentication included) did not finish within %@ seconds; giving up"],
        .aiNoteGoal: [.simplifiedChinese: "目标：%@", .english: "Target: %@"],
        .diagnosisSaveNote: [.simplifiedChinese: "存进笔记", .english: "Save to notes"],
        .diagnosisSaveNoteCopy: [.simplifiedChinese: "再存一份", .english: "Save a copy"],
        .diagnosisNoteSaved: [.simplifiedChinese: "已存进笔记：%@", .english: "Saved to notes: %@"],
        .diagnosisNoteSavedCopy: [.simplifiedChinese: "已存进笔记（副本）：%@", .english: "Saved a copy to notes: %@"],
        .diagnosisNoteReused: [.simplifiedChinese: "同一份产物已经存过：%@（没有重复保存）", .english: "The same output is already in notes: %@ (nothing was saved again)"],
        .diagnosisOpenCaptured: [.simplifiedChinese: "打开那条笔记", .english: "Open that note"],
        .aiNoteQuestion: [.simplifiedChinese: "问题：%@", .english: "Question: %@"],
        .aiNoteEvidence: [.simplifiedChinese: "依据：%@", .english: "Evidence: %@"],
        .aiNoteEvidenceSection: [.simplifiedChinese: "### 取证（可复跑）", .english: "### Evidence (re-runnable)"],
        .aiNoteEvidenceLine: [.simplifiedChinese: "- 证据 [%@] %@：%@", .english: "- [%@] %@: %@"],
        .aiNoteEvidenceSQL: [.simplifiedChinese: "  - 取证 SQL：%@", .english: "  - SQL: %@"],
        .aiNotePlanTitle: [.simplifiedChinese: "维护计划（%@ 条）", .english: "Maintenance plan (%@ steps)"],
        .aiNotePlanSection: [.simplifiedChinese: "### 审阅结果", .english: "### Review"],
        .aiNotePlanLine: [.simplifiedChinese: "- %@ %@ 状态（%@）%@", .english: "- %@ %@ (%@) %@"],
        .aiNotePlanReason: [.simplifiedChinese: "  - 说明：%@", .english: "  - %@"],
        .aiNoteUnparsableSection: [.simplifiedChinese: "### 没看懂的行", .english: "### Lines we could not parse"],
        .aiNoteUnparsableLine: [.simplifiedChinese: "- 原样：%@", .english: "- %@"],
        .aiNoteDiagnosisTitle: [.simplifiedChinese: "诊断结论", .english: "Diagnosis"],
        .aiNoteTagDiagnosis: [.simplifiedChinese: "诊断", .english: "diagnosis"],
        .aiNoteTagMaintenance: [.simplifiedChinese: "维护", .english: "maintenance"],
        .aiNoteTagSkill: [.simplifiedChinese: "技能", .english: "skill"],
        .aiNoteTagSQL: [.simplifiedChinese: "SQL 片段", .english: "sql"],
        .aiNoteStatePending: [.simplifiedChinese: "待批", .english: "pending"],
        .aiNoteStateApproved: [.simplifiedChinese: "已批准", .english: "approved"],
        .aiNoteStateRejected: [.simplifiedChinese: "已拒绝", .english: "rejected"],
        .aiNoteStateExecuted: [.simplifiedChinese: "已执行", .english: "done"],
        .aiNoteStateFailed: [.simplifiedChinese: "失败：%@", .english: "failed: %@"],
        .mcpNeedsApproval: [.simplifiedChinese: "工具 %@ 需要审批：请先在界面上确认这一次外部调用", .english: "Tool %@ needs approval: confirm this external call in the app first"],
        .mcpInitialized: [.simplifiedChinese: "已就绪：能力继承当前会话，调用进审批与审计", .english: "Ready: capabilities inherit the current session, and every call is approved and audited"],
        .mcpToolNotExposed: [.simplifiedChinese: "没有暴露这个工具：%@", .english: "This tool is not exposed: %@"],
        .mcpBadArguments: [.simplifiedChinese: "参数不合法：%@", .english: "Invalid arguments: %@"],
        .mcpNoConnection: [.simplifiedChinese: "当前没有已连接的会话：外部调用一律不另开连接", .english: "No session is connected: external calls never open their own connection"],
        .maintenanceRefusedReadOnly: [.simplifiedChinese: "这是只读连接：写操作被拒绝，无法批准执行", .english: "This connection is read-only: the write is refused and cannot be approved"],
        .maintenanceNoApprovalNeeded: [.simplifiedChinese: "这条只给语句、不改库，不需要审批", .english: "This one only hands you a statement and does not touch the database, so no approval is needed"],
        .maintenanceNeedsApproval: [.simplifiedChinese: "写操作 / DDL：执行前必须逐条批准", .english: "Write or DDL: each step must be approved before it runs"],
        .maintenanceHighCostRateLimited: [.simplifiedChinese: "高开销操作超过限流（一次最多 %@ 条）：这条已拒绝，需要的话单独跑", .english: "Too many high-cost operations (at most %@ per run): this one was rejected; run it on its own if you really need it"],
        .maintenanceSandboxedExternal: [.simplifiedChinese: "这条要起外部程序（pg_dump / pg_restore）：沙箱构建里起不来，请用默认构建（不带 DOYAH_SANDBOX=1）或命令行", .english: "This one spawns an external program (pg_dump / pg_restore), which the sandboxed build cannot do; use the default build (without DOYAH_SANDBOX=1) or the CLI"],
        .maintenanceHighCostCounted: [.simplifiedChinese: "计划里有 %@ 条高开销操作（限流按条数计）", .english: "The plan contains %@ high-cost operations (the limiter counts them)"],
        .maintenanceReadOnlyConnection: [.simplifiedChinese: "当前连接是只读的：计划里的写操作已全部拒绝", .english: "This connection is read-only, so every write in the plan was refused"],
        .maintenanceApprovalCovered: [.simplifiedChinese: "已逐条批准（%@ 条）", .english: "Approved step by step (%@)"],
        .maintenanceApprovedByUser: [.simplifiedChinese: "用户已批准", .english: "Approved by the user"],
        .maintenanceNotApprovedYet: [.simplifiedChinese: "尚未批准：不会执行", .english: "Not approved yet: it will not run"],
        .diagnosisTarget: [.simplifiedChinese: "目标：%@", .english: "Target: %@"],
        .diagnosisQuestion: [.simplifiedChinese: "问题：%@", .english: "Question: %@"],
        .diagnosisEvidenceHeader: [.simplifiedChinese: "== 证据（编号必须在结论里引用）==", .english: "== Evidence (ids must be cited in every conclusion) =="],
        .diagnosisEvidenceEmpty: [.simplifiedChinese: "（查到了，但没有行）", .english: " (queried, but no rows)"],
        .diagnosisEvidenceEmptyNote: [.simplifiedChinese: "查到了，但没有行", .english: "queried, but no rows"],
        .diagnosisEvidenceRows: [.simplifiedChinese: "共 %@ 行", .english: "%@ rows"],
        .diagnosisEvidenceTruncated: [.simplifiedChinese: "共 %@ 行，这里给了前 %@ 行", .english: "%@ rows; the first %@ are shown here"],
        .diagnosisEvidenceUnavailable: [.simplifiedChinese: "未取到：%@", .english: "Not obtained: %@"],
        .diagnosisMissingHeader: [.simplifiedChinese: "== 没有拿到证据（不许对它们下结论）==", .english: "== Evidence we did not obtain (do not draw conclusions from these) =="],
        .diagnosisMissingLine: [.simplifiedChinese: "· 编号 %@（%@）：%@", .english: "- %@ (%@): %@"],
        .diagnosisFormatHeader: [.simplifiedChinese: "== 输出格式（逐行，必须遵守）==", .english: "== Output format (one item per line; follow it exactly) =="],
        .diagnosisFormatConclusion: [.simplifiedChinese: "结论: <一句话> [依据: e1,e2]", .english: "conclusion: <one sentence> [evidence: e1,e2]"],
        .diagnosisFormatSuggestion: [.simplifiedChinese: "建议: <一条可直接执行的 SQL，可省略>", .english: "suggestion: <one runnable SQL statement, optional>"],
        .diagnosisTruncatedNotice: [.simplifiedChinese: "\n\n[已截断：完整资料 %@ 字符，这里只给了前 %@ 字符]", .english: "\n\n[Truncated: the full material is %@ characters; only the first %@ are shown here]"],
        .mysqlHostResolveFailed: [.simplifiedChinese: "无法解析主机 %@：%@", .english: "Could not resolve host %@: %@"],
        .mysqlInitFailed: [.simplifiedChinese: "连接建立后初始化失败：%@", .english: "Initialization after connecting failed: %@"],
        .mysqlNoConnectionID: [.simplifiedChinese: "未取得连接号，无法向服务端发送取消（该查询可能仍在运行）", .english: "No connection id was obtained, so the cancel could not be sent (the query may still be running)"],
        .mysqlStatementTimeout: [.simplifiedChinese: "语句执行超过 %@ 秒，已向服务端发送取消", .english: "The statement ran longer than %@ seconds; a cancel was sent to the server"],
        .mysqlCancelNoConnectionID: [.simplifiedChinese: "未取得连接号，无法向服务端发送取消（该查询可能仍在运行）", .english: "No connection id was obtained, so the cancel could not be sent (the query may still be running)"],
        .mysqlCancelStatementMissing: [.simplifiedChinese: "该方言未提供取消语句", .english: "This dialect does not provide a cancel statement"],
        .mysqlCancelDispatchFailed: [.simplifiedChinese: "取消请求下发失败：%@", .english: "Could not deliver the cancel request: %@"],
        .mysqlLastInsertID: [.simplifiedChinese: "最后一个自增 ID = %@", .english: "Last insert id = %@"],
        .mysqlCopyUnsupported: [.simplifiedChinese: "MySQL 的 COPY 通道（改用批量 INSERT）", .english: "the MySQL COPY channel (use batched INSERT instead)"],
        .importCopyUnsupportedMySQL: [.simplifiedChinese: "当前连接是 MySQL：驱动未实现 COPY FROM STDIN，本次导入将走批量 INSERT", .english: "This connection is MySQL: the driver does not implement COPY FROM STDIN, so this import will use batched INSERT"],
        .sshTunnelLaunchFailed: [.simplifiedChinese: "起 ssh 失败：%@", .english: "Could not start ssh: %@"],
        .sshTunnelProcessExited: [.simplifiedChinese: "ssh 已退出：%@", .english: "ssh exited: %@"],
        .sshTunnelProcessExitedSilently: [.simplifiedChinese: "ssh 已退出（没有任何输出）", .english: "ssh exited without any output"],
        .sshTunnelTimedOut: [.simplifiedChinese: "等隧道就绪超时（%@ 秒）", .english: "Timed out waiting for the tunnel to become ready (%@ s)"],
        .sshTunnelPortInUse: [.simplifiedChinese: "本地端口 %@ 已被占用", .english: "Local port %@ is already in use"],
        .sshTunnelFailed: [.simplifiedChinese: "SSH 隧道建立失败（%@）：%@", .english: "Could not bring up the SSH tunnel (%@): %@"],
        .sshTunnelReady: [.simplifiedChinese: "SSH 隧道已就绪，本机端口 %@", .english: "SSH tunnel is ready on local port %@"],
        .sshTunnelStopped: [.simplifiedChinese: "SSH 隧道已断开（%@）", .english: "SSH tunnel closed (%@)"],
        .sshTunnelDroppedDuringQuery: [.simplifiedChinese: "SSH 隧道已中断（%@）：%@ —— 这是隧道的问题，不是数据库拒绝", .english: "The SSH tunnel dropped (%@): %@ — the failure is in the tunnel, not the database"],
        .sshTunnelStoppedWithoutReason: [.simplifiedChinese: "隧道已关闭", .english: "the tunnel was closed"],
        .sshTunnelNoFreePort: [.simplifiedChinese: "找不到空闲的本地端口给 SSH 隧道用", .english: "No free local port is available for the SSH tunnel"],
        .sshSectionTitle: [.simplifiedChinese: "SSH 隧道", .english: "SSH tunnel"],
        .sshSectionSubtitle: [.simplifiedChinese: "数据库只允许内网访问时，先连跳板机，再由跳板机转发到数据库。", .english: "When the database is only reachable from inside, connect to a jump host first and let it forward to the database."],
        .sshEnableLabel: [.simplifiedChinese: "通过 SSH 隧道连接", .english: "Connect through an SSH tunnel"],
        .sshHostLabel: [.simplifiedChinese: "跳板机地址", .english: "Jump host"],
        .sshPortLabel: [.simplifiedChinese: "跳板机端口", .english: "Jump host port"],
        .sshUserLabel: [.simplifiedChinese: "登录用户", .english: "User name"],
        .sshAuthLabel: [.simplifiedChinese: "认证方式", .english: "Authentication"],
        .sshAuthPassword: [.simplifiedChinese: "口令", .english: "Password"],
        .sshAuthPrivateKey: [.simplifiedChinese: "私钥文件", .english: "Private key file"],
        .sshAuthAgent: [.simplifiedChinese: "ssh-agent（代理，推荐）", .english: "ssh-agent"],
        .sshKeyPathLabel: [.simplifiedChinese: "私钥路径", .english: "Private key path"],
        .sshKeyPathPlaceholder: [.simplifiedChinese: "例如 ~/.ssh/id_ed25519", .english: "For example ~/.ssh/id_ed25519"],
        .sshKeyEncryptedLabel: [.simplifiedChinese: "私钥有口令", .english: "The key has a passphrase"],
        .sshHostKeyLabel: [.simplifiedChinese: "主机指纹", .english: "Host key"],
        .sshHostKeyAcceptNew: [.simplifiedChinese: "首次信任，之后变了就拒（accept-new）", .english: "Trust on first use, reject later changes (accept-new)"],
        .sshHostKeyStrict: [.simplifiedChinese: "必须已信任（strict）", .english: "Must already be trusted (strict)"],
        .sshHostKeyHint: [.simplifiedChinese: "我们只写自己的 known_hosts 文件，不动你 ~/.ssh/known_hosts，也不动 ssh-agent。", .english: "We only write our own known_hosts file; your ~/.ssh/known_hosts and ssh-agent are left untouched."],
        .sshTimeoutLabel: [.simplifiedChinese: "连接超时（秒）", .english: "Connect timeout (seconds)"],
        .sshPasswordLabel: [.simplifiedChinese: "口令", .english: "Password"],
        .sshPasswordPlaceholder: [.simplifiedChinese: "留空表示不改动已保存的口令", .english: "Leave empty to keep the stored password"],
        .sshPasswordKeepHint: [.simplifiedChinese: "口令存在系统钥匙串，与数据库口令分开保存。", .english: "The password is kept in the system keychain, stored separately from the database password."],
        .sshIssueMissingHost: [.simplifiedChinese: "请填跳板机地址", .english: "Enter the jump host"],
        .sshIssueMissingUsername: [.simplifiedChinese: "请填登录用户", .english: "Enter the user name"],
        .sshIssueInvalidPort: [.simplifiedChinese: "端口要在 1 到 65535 之间", .english: "The port must be between 1 and 65535"],
        .sshIssueMissingPrivateKeyPath: [.simplifiedChinese: "选私钥文件时，请填私钥路径", .english: "Enter the private key path when using a key file"],
        .sshIssueInvalidTimeout: [.simplifiedChinese: "超时要大于 0 秒", .english: "The timeout must be greater than 0 seconds"],
        .sshSandboxNotice: [.simplifiedChinese: "当前是沙箱构建：沙箱不允许启动 ssh 子进程，隧道会失败。请用默认构建（`./Scripts/build-app.sh`，不要加 `DOYAH_SANDBOX=1`）。", .english: "This is the sandboxed build: the sandbox does not allow spawning ssh, so tunnels will fail. Use the default build (`./Scripts/build-app.sh`, i.e. without `DOYAH_SANDBOX=1`)."],
        .sshTestButton: [.simplifiedChinese: "测试隧道", .english: "Test tunnel"],
        .sshTestRunning: [.simplifiedChinese: "正在建立隧道…", .english: "Bringing up the tunnel…"],
        .sshTestSucceeded: [.simplifiedChinese: "隧道可用，本机端口 %@", .english: "Tunnel works, local port %@"],
        .sshTestFailed: [.simplifiedChinese: "隧道不可用：%@", .english: "Tunnel is not usable: %@"],
        .sshTestTargetUnreachable: [.simplifiedChinese: "隧道通了，但跳板机连不到数据库 %@:%@（检查数据库地址是否只在内网、以及跳板机到它的连通性）", .english: "The tunnel is up, but the jump host cannot reach the database at %@:%@ (check that the address is internal-only and that the jump host can reach it)"],
        .sshSummary: [.simplifiedChinese: "经 %@@%@:%@ → %@:%@", .english: "Via %@@%@:%@ → %@:%@"],
        .workspaceHomeWelcome: [.simplifiedChinese: "欢迎回来", .english: "Welcome back"],
        .workspaceHomeSubtitle: [.simplifiedChinese: "左边选工作区，点文件就能在编辑器里打开；配色与补全按文件类型自动匹配。", .english: "Pick a workspace on the left, then click a file to open it here. Highlighting and completion follow the file type."],
        .workspaceTabHome: [.simplifiedChinese: "首页", .english: "Home"],
        // 对话页签（`FR-AI-25`）
        .agentChatTabTitle: [.simplifiedChinese: "对话", .english: "Chat"],
        .agentChatEmptyTitle: [.simplifiedChinese: "先说一句你要做什么", .english: "Start with what you need"],
        .agentMessageCopy: [.simplifiedChinese: "复制这条", .english: "Copy this message"],
        .agentMessageResend: [.simplifiedChinese: "重发这条（同样的提问再跑一轮）", .english: "Resend this turn (run the same question again)"],
        .agentResendNoAnchor: [.simplifiedChinese: "这条前面没有对应的提问，没法重发。", .english: "There is no question behind this message, so it cannot be resent."],
        .agentIntentGuessPromptSystem: [.simplifiedChinese: "你是意图揣摩器：只判断用户真正想要什么，不执行任务、不调用工具。只输出一个 JSON 对象，字段：hypothesis（一句话假设）、evidence（字符串数组，依据；没有就空数组）、uncertainty（字符串数组，不确定点；没有就空数组）、suggestedAction（一句话建议动作）。", .english: "You infer intent only: figure out what the user really wants; do not perform the task or call tools. Output exactly one JSON object with fields: hypothesis (one sentence), evidence (array of strings, or empty), uncertainty (array of strings, or empty), suggestedAction (one sentence)."],
        .agentIntentGuessPromptUserPrefix: [.simplifiedChinese: "用户原话：", .english: "User's words: "],
        .agentIntentEchoLabelHypothesis: [.simplifiedChinese: "我理解你要的是：", .english: "What I understand you want: "],
        .agentIntentEchoLabelEvidence: [.simplifiedChinese: "依据：", .english: "Based on: "],
        .agentIntentEchoLabelUncertainty: [.simplifiedChinese: "还不确定：", .english: "Not sure about: "],
        .agentIntentEchoLabelAction: [.simplifiedChinese: "打算先做：", .english: "Plan: "],
        .agentIntentEchoFooter: [.simplifiedChinese: "对的话回我一句「对」，不对就直接告诉我你要什么。", .english: "Reply \"yes\" if that is right; otherwise tell me what you want."],
        .agentIntentEchoSeparator: [.simplifiedChinese: "；", .english: "; "],
        .agentIntentEchoConfirmedMarker: [.simplifiedChinese: "【意图已确认】", .english: "[intent confirmed] "],
        .agentIntentEchoConfirmedLead: [.simplifiedChinese: "用户已经确认了下面的理解，直接按它动手，不要再回显意图。", .english: "The user confirmed the understanding below; act on it directly and do not echo intent again."],
        .agentIntentEchoConfirmedOriginalPrefix: [.simplifiedChinese: "用户原话：", .english: "User's words: "],
        .agentSlashCleared: [.simplifiedChinese: "已清空本会话的对话上下文；盘上的会话记录还在，随时能回看。", .english: "Conversation context cleared. The session log on disk is untouched and can still be reviewed."],
        .agentSlashCompactApplied: [.simplifiedChinese: "已压缩：早期的 %ld 条助手正文折成一行，%ld → %ld token；你问过的话一句没动（会话记录也还在盘上）。", .english: "Compacted: %ld earlier assistant replies folded into one line, %ld → %ld tokens. None of your own messages were touched (the session log is still on disk)."],
        .agentSlashCompactDeferred: [.simplifiedChinese: "压缩已排队：回合内不改上下文（§3.21），本回合收尾的会话边界上执行 —— 做完会在这里报读数。", .english: "Compaction queued: context is never rewritten mid-turn, so it runs at this turn's session boundary. The reading will show up here when it is done."],
        .agentSlashCompactNothing: [.simplifiedChinese: "现在没什么可压的：助手正文还不到 %ld 条，折了是净损失。", .english: "Nothing to compact: fewer than %ld assistant replies so far, so folding would cost more than it saves."],
        .agentSlashCompactRefused: [.simplifiedChinese: "压缩后仍超上限（%ld → %ld token），这次不压 —— 不静默截断。", .english: "Still over the limit after compaction (%ld → %ld tokens), so nothing was cut: silent truncation is not allowed."],
        .agentSlashSearch: [.simplifiedChinese: "「%@」命中 %ld 条会话（按标题匹配）。", .english: "\"%@\" matches %ld sessions (by title)."],
        .agentSlashStopRequested: [.simplifiedChinese: "已请求中断这一跑：在下一跳之前停，已产生的工具结果仍留痕。", .english: "Stop requested: it halts before the next hop, and tool results already produced stay on record."],
        .agentSlashStopNotRunning: [.simplifiedChinese: "当前没有在跑的任务，没有可中断的。", .english: "Nothing is running right now, so there is nothing to interrupt."],
        .agentSlashPendingApproval: [.simplifiedChinese: "`/%@ %@` 要改持久配置，等你批准；批准之前不会动配置。", .english: "`/%@ %@` changes persistent configuration and is waiting for your approval; nothing is changed until you approve."],
        .agentSlashRejected: [.simplifiedChinese: "这条命令没收：%@（用 `/help` 看可用命令）。", .english: "Command rejected: %@ (see `/help` for available commands)."],
        .agentSlashRejectedChange: [.simplifiedChinese: "已拒绝 %@：配置一个字都没改。", .english: "Rejected %@: configuration is untouched."],
        .agentSlashApproved: [.simplifiedChinese: "已批准并落地：%@。", .english: "Approved and applied: %@."],
        .agentSlashApplyUnavailable: [.simplifiedChinese: "已批准 %@，但本版还没有把这项改动写进配置的入口（设置面板接线是另一条活），配置未改。", .english: "Approved %@, but this build has no entry to write that change into configuration yet (the settings panel is separate work); configuration is unchanged."],
        .agentSlashAuditUnavailable: [.simplifiedChinese: "审计写不进去，所以 %@ 没有落地（先留痕，再动配置）。", .english: "The audit record could not be written, so %@ was not applied (record first, change later)."],
        .agentChatEmptyHint: [.simplifiedChinese: "例如：把当前库的表结构列出来；或者：看看上个月的订单为什么少了。", .english: "For example: list the tables in this database — or: figure out why last month's orders dropped."],
        .agentChatPlaceholder: [.simplifiedChinese: "说点什么…", .english: "Ask something…"],
        .agentChatSend: [.simplifiedChinese: "发送", .english: "Send"],
        .agentChatStop: [.simplifiedChinese: "停", .english: "Stop"],
        .agentChatRunning: [.simplifiedChinese: "在跑…", .english: "Running…"],
        .agentChatApprovalPending: [.simplifiedChinese: "等你批：先看要改什么", .english: "Waiting for you: review first"],
        .agentChatApprovalApprove: [.simplifiedChinese: "批准", .english: "Approve"],
        .agentChatApprovalDeny: [.simplifiedChinese: "拒绝", .english: "Deny"],
        .agentChatApprovalApplied: [.simplifiedChinese: "已应用", .english: "Applied"],
        .agentChatUndo: [.simplifiedChinese: "撤销", .english: "Undo"],
        .agentChatUndone: [.simplifiedChinese: "已撤销", .english: "Undone"],
        .agentChatUndoDrifted: [.simplifiedChinese: "这个文件在应用之后又被改过，没有替你回退 —— 先看清现在的正文再决定。", .english: "This file changed after it was applied, so nothing was reverted — review the current content first."],
        .agentChatUndoFailed: [.simplifiedChinese: "没撤成 —— 写盘出错或这一笔已经不在账上，可以再点一次。", .english: "Undo failed — the write errored or that entry is no longer on record. You can try again."],
        .agentChatUndoUnavailable: [.simplifiedChinese: "这一版没有接撤销的落地实现 —— 如实说，不假装撤了。", .english: "This build has no undo implementation wired up — saying so rather than pretending."],
        // 整批撤回（`FR-STD-WS-EDIT-015`）：个数都来自宿主那本账（读数是实测，不是估算）。
        .agentBatchRevertPending: [.simplifiedChinese: "这一轮 Agent 改了 %d 个文件", .english: "The agent changed %d file(s) this run"],
        .agentBatchRevert: [.simplifiedChinese: "整批撤回", .english: "Revert all"],
        .agentBatchRevertDone: [.simplifiedChinese: "已撤回 %d 个文件", .english: "Reverted %d file(s)"],
        .agentBatchRevertUnmoved: [.simplifiedChinese: "%d 处没动（之后被人改过）", .english: "%d left alone (changed afterwards)"],
        .agentBatchRevertRedo: [.simplifiedChinese: "撤销这次撤回", .english: "Undo this revert"],
        .agentBatchRevertFailed: [.simplifiedChinese: "整批撤回没成 —— 写盘出错，可以再点一次。", .english: "Batch revert failed — the write errored. You can try again."],
        .wishDeliveryTitle: [.simplifiedChinese: "这一批交付 %d 个文件", .english: "%d file(s) delivered in this batch"],
        .wishDeliveryCreated: [.simplifiedChinese: "新建 %d", .english: "%d new"],
        .wishDeliveryModified: [.simplifiedChinese: "修改 %d", .english: "%d modified"],
        .wishDeliveryLines: [.simplifiedChinese: "＋%d / −%d 行", .english: "+%d / −%d lines"],
        .wishDeliveryUnverified: [.simplifiedChinese: "验证：未验证（这一批没跑过命令）", .english: "Verification: not run (no command in this batch)"],
        .wishDeliveryPassed: [.simplifiedChinese: "验证：最后一条命令通过", .english: "Verification: last command passed"],
        .wishDeliveryFailed: [.simplifiedChinese: "没跑通（退出码 %d）", .english: "Did not pass (exit %d)"],
        .wishDeliveryNoChanges: [.simplifiedChinese: "这一批没有改动任何文件", .english: "No files changed in this batch"],
        .wishDeliveryShowDiff: [.simplifiedChinese: "看改动清单与差异", .english: "Show changed files and diffs"],
        .wishDeliveryDiffTruncated: [.simplifiedChinese: "还有 %d 行没显示", .english: "%d more line(s) not shown"],
        .agentChatEndpointNotConfigured: [.simplifiedChinese: "还没配模型端点 —— 先在「智能体设置」里配好再聊。", .english: "No model endpoint configured yet — set it up in Agent Settings first."],
        .agentChatEndpointUnreachable: [.simplifiedChinese: "端点连不上 —— 检查地址 / 网络，或先在设置里试一次连接。", .english: "Endpoint unreachable — check the address / network, or test the connection in settings."],
        .agentChatDone: [.simplifiedChinese: "这一轮说完了。", .english: "That's a wrap for this round."],
        // 会话列表 / 会话内搜索（§9.1.16 缺口 ②③）：标题、空态、命中读数。
        .agentChatSessionsTitle: [.simplifiedChinese: "会话记录", .english: "Sessions"],
        .agentChatSessionsNew: [.simplifiedChinese: "新会话", .english: "New session"],
        .agentChatSessionsEmpty: [.simplifiedChinese: "这个工作区还没有历史会话。", .english: "No past sessions in this workspace yet."],
        .agentChatSessionsSkippedUnit: [.simplifiedChinese: "个会话文件读不出来", .english: "session files could not be read"],
        .agentChatSessionTurnsUnit: [.simplifiedChinese: "跳", .english: "steps"],
        .agentChatSessionsImport: [.simplifiedChinese: "导入会话…", .english: "Import session…"],
        .agentChatSessionsArchivedToggle: [.simplifiedChinese: "归档（%d）", .english: "Archived (%d)"],
        .agentChatSessionsArchivedEmpty: [.simplifiedChinese: "归档面是空的。", .english: "Nothing archived yet."],
        .agentChatSessionArchive: [.simplifiedChinese: "归档", .english: "Archive"],
        .agentChatSessionRestore: [.simplifiedChinese: "恢复", .english: "Restore"],
        .agentChatSessionDelete: [.simplifiedChinese: "删除", .english: "Delete"],
        .agentChatSessionExport: [.simplifiedChinese: "导出…", .english: "Export…"],
        .agentChatSessionArchived: [.simplifiedChinese: "已归档，归档面里可以恢复。", .english: "Archived — restorable from the archive list."],
        .agentChatSessionArchiveNoop: [.simplifiedChinese: "这条本来就在归档面里。", .english: "This session was already archived."],
        .agentChatSessionRestored: [.simplifiedChinese: "已恢复到会话列表。", .english: "Restored to the session list."],
        .agentChatSessionRestoreNoop: [.simplifiedChinese: "这条本来就在列表里。", .english: "This session was already in the list."],
        .agentChatSessionDeleted: [.simplifiedChinese: "已删除，磁盘上少了 %d 个文件。", .english: "Deleted — %d file(s) removed from disk."],
        .agentChatSessionExported: [.simplifiedChinese: "已导出 %d 字节。", .english: "Exported %d bytes."],
        .agentChatSessionImported: [.simplifiedChinese: "已导入「%@」。", .english: "Imported “%@”."],
        .agentChatSessionLifecycleFailed: [.simplifiedChinese: "没做成：%@", .english: "Could not do it: %@"],
        .agentChatSessionLifecycleUnavailable: [.simplifiedChinese: "还没打开工作区，会话记录动不了。", .english: "No workspace is open, so sessions cannot be managed."],
        .agentChatSessionNotFound: [.simplifiedChinese: "找不到这条会话。", .english: "The session no longer exists."],
        .agentChatSessionOtherWorkspace: [.simplifiedChinese: "这条会话属于别的工作区，不在这里动它。", .english: "That session belongs to another workspace."],
        .agentChatSessionNameConflict: [.simplifiedChinese: "盘上已有同名会话。", .english: "A session with the same identifier already exists."],
        .agentChatSessionBadExportFile: [.simplifiedChinese: "这个文件不是本产品导出的会话。", .english: "That file is not a session exported by this app."],
        .agentChatSessionDeleteConfirmMessage: [.simplifiedChinese: "「%@」的存档、归档副本与续跑记录会一起删掉，删不回来。", .english: "The session “%@”, its archived copy and its resume record will all be deleted. This cannot be undone."],
        .agentChatDailyQuotaExhausted: [.simplifiedChinese: "今天的用量已经到上限（%d / %d token），要接着干先在这里把日配额调高。", .english: "Today's token quota is used up (%d / %d). Raise the daily quota here to continue."],
        .agentRuntimeSection: [.simplifiedChinese: "运行策略", .english: "Run policy"],
        .agentRuntimeConcurrency: [.simplifiedChinese: "子任务并发上限", .english: "Concurrent subtasks"],
        .agentRuntimeConcurrencyHint: [.simplifiedChinese: "默认 3，1–16。只有派子任务时才会用到；子代理执行器还没接，这一项先登记。", .english: "Default 3, range 1–16. Only used when subtasks are delegated; the sub-agent executor is not wired yet."],
        .agentRuntimeTimeout: [.simplifiedChinese: "命令超时（秒）", .english: "Command timeout (s)"],
        .agentRuntimeTimeoutHint: [.simplifiedChinese: "默认 60，1–3600。跑命令超过这个时长会被终止，并在结果里写明「超时被终止」。", .english: "Default 60, range 1–3600. Longer commands are terminated and the result says so."],
        .agentRuntimeDailyQuota: [.simplifiedChinese: "日配额（token）", .english: "Daily quota (tokens)"],
        .agentRuntimeDailyQuotaHint: [.simplifiedChinese: "默认 20 万，1000–1 亿。按本地日累计，用完当天不再发送新请求。", .english: "Default 200k, range 1000–100M. Counted per local day; new requests are blocked once it is used up."],
        .agentRuntimeNotify: [.simplifiedChinese: "系统通知", .english: "System notifications"],
        .agentRuntimeNotifyHint: [.simplifiedChinese: "关掉只关系统弹窗，页内提示条照出 —— 事情在界面上仍然看得见。", .english: "Turning this off only silences the system popup; the in-app banner still appears."],
        .agentRuntimeWhitelist: [.simplifiedChinese: "工具白名单", .english: "Tool whitelist"],
        .agentRuntimeWhitelistHint: [.simplifiedChinese: "逗号分隔的工具名；留空 = 不限制。名单外的工具会从可见工具里移出（不是「还能调、只是不显示」）。", .english: "Comma-separated tool names; empty means no restriction. Tools outside the list are removed from the visible set."],
        .agentRuntimeApproval: [.simplifiedChinese: "审批策略", .english: "Approval policy"],
        .agentRuntimeApprovalHint: [.simplifiedChinese: "工具调用的默认宽严。插件只能收紧、不能替你放宽；选「一律不执行」后连读文件也会被拦，只留得下纯对话。改完下一轮生效。", .english: "Baseline strictness for tool calls. Plugins can only tighten it, never loosen it. Choosing never-execute blocks even reading files, leaving plain conversation only. Takes effect on the next run."],
        .agentRuntimeApprovalAllow: [.simplifiedChinese: "放行（默认）", .english: "Allow (default)"],
        .agentRuntimeApprovalAsk: [.simplifiedChinese: "每次都要我批", .english: "Ask me every time"],
        .agentRuntimeApprovalDeny: [.simplifiedChinese: "一律不执行", .english: "Never execute"],
        .agentRuntimeReason: [.simplifiedChinese: "改动理由（必填）", .english: "Why this change (required)"],
        .agentRuntimeReasonPlaceholder: [.simplifiedChinese: "为什么改，比如：长任务老被 60 秒掐断", .english: "e.g. long tasks keep getting cut off at 60s"],
        .agentRuntimeSave: [.simplifiedChinese: "保存策略", .english: "Save policy"],
        .agentRuntimeSaved: [.simplifiedChinese: "已保存，下一轮就按新的来。", .english: "Saved — the next run uses the new values."],
        .agentRuntimeNoChange: [.simplifiedChinese: "没有改动。", .english: "Nothing changed."],
        .agentRuntimeRejected: [.simplifiedChinese: "没保存：%@", .english: "Not saved: %@"],
        .agentRuntimeHistoryTitle: [.simplifiedChinese: "最近改动", .english: "Recent changes"],
        .agentRuntimeDegraded: [.simplifiedChinese: "盘上这份运行策略读不出来（%@），已按默认值显示。", .english: "The stored run policy could not be read (%@); showing defaults."],
        .agentRuntimeTodayUsage: [.simplifiedChinese: "今日已用 %d / %d token", .english: "Used today: %d / %d tokens"],
        .agentExtensionSection: [.simplifiedChinese: "插件（扩展点）", .english: "Plugins (extension points)"],
        .agentExtensionDirectory: [.simplifiedChinese: "插件目录", .english: "Plugin folder"],
        .agentExtensionOpenFolder: [.simplifiedChinese: "打开目录", .english: "Open folder"],
        .agentExtensionRescan: [.simplifiedChinese: "重新扫描", .english: "Rescan"],
        .agentExtensionEmpty: [.simplifiedChinese: "这个目录里还没有插件。把插件文件夹放进上面的目录，再点「重新扫描」。", .english: "No plugins in this folder yet. Drop a plugin folder into the path above, then click Rescan."],
        .agentExtensionInstalled: [.simplifiedChinese: "已装", .english: "Installed"],
        .agentExtensionSlot: [.simplifiedChinese: "槽位", .english: "Slot"],
        .agentExtensionProvides: [.simplifiedChinese: "已授权能力", .english: "Granted capabilities"],
        .agentExtensionDirectories: [.simplifiedChinese: "可读目录", .english: "Readable folders"],
        .agentExtensionCommands: [.simplifiedChinese: "可跑命令", .english: "Runnable commands"],
        .agentExtensionHooks: [.simplifiedChinese: "策略钩子（只能收紧）", .english: "Policy hooks (tighten only)"],
        .agentExtensionOwnedPaths: [.simplifiedChinese: "卸载会清掉的自有路径", .english: "Own paths removed on uninstall"],
        .agentExtensionNone: [.simplifiedChinese: "无", .english: "none"],
        .agentExtensionUninstall: [.simplifiedChinese: "卸载", .english: "Uninstall"],
        .agentExtensionUninstallConfirmTitle: [.simplifiedChinese: "卸载这个插件？", .english: "Uninstall this plugin?"],
        .agentExtensionUninstallConfirmBody: [.simplifiedChinese: "会删掉它自己声明拥有的文件夹，并从已装清单里移出；要停的子进程会列出来。插件自己那份清单不会保留副本。", .english: "Its own declared folders are deleted and it leaves the installed list; child processes that must stop are listed. No copy of its manifest is kept."],
        .agentExtensionUninstallAction: [.simplifiedChinese: "卸载", .english: "Uninstall"],
        .agentExtensionUninstalled: [.simplifiedChinese: "已卸载", .english: "Uninstalled"],
        .agentExtensionUninstallMissing: [.simplifiedChinese: "它不在已装清单里，什么都没动。", .english: "It was not installed; nothing was touched."],
        .agentExtensionResidueClean: [.simplifiedChinese: "无残留。", .english: "No residue."],
        .agentExtensionResiduePaths: [.simplifiedChinese: "还有这些路径没删掉", .english: "These paths are still there"],
        .agentExtensionResidueProcesses: [.simplifiedChinese: "这些子进程要停", .english: "These child processes must stop"],
        .agentExtensionResidueGrant: [.simplifiedChinese: "授权还挂着（不该出现：重开面板会重扫一遍）", .english: "The grant is still registered (unexpected — reopening the panel rescans)"],
        .agentExtensionProblemsTitle: [.simplifiedChinese: "没装上的清单", .english: "Not installed"],
        .agentExtensionRejectionManifestUnreadable: [.simplifiedChinese: "清单读不出来（不是合法 JSON）", .english: "Manifest unreadable (not valid JSON)"],
        .agentExtensionRejectionSlotUnknown: [.simplifiedChinese: "槽位不在六类里", .english: "Slot is not one of the six"],
        .agentExtensionRejectionSlotIsKernelFacet: [.simplifiedChinese: "拿内核那五项当槽位了", .english: "A kernel facet was used as a slot"],
        .agentExtensionRejectionProvidesKernelFacet: [.simplifiedChinese: "要提供内核那五项之一（内核不可插件化）", .english: "Provides a kernel facet (the kernel is not pluggable)"],
        .agentExtensionRejectionPermissionNotDeclared: [.simplifiedChinese: "没写权限块（要明写能读哪些目录、能跑哪些命令）", .english: "No permission block (it must declare readable folders and runnable commands)"],
        .agentExtensionRejectionProvidesEmpty: [.simplifiedChinese: "一个能力都没声明", .english: "Declares no capability"],
        .agentExtensionRejectionHookNotTighteningOnly: [.simplifiedChinese: "钩子声明了「只能收紧」以外的东西", .english: "A hook declares something other than tighten-only"],
        .agentExtensionRejectionIDEmpty: [.simplifiedChinese: "插件 id 是空的", .english: "Plugin id is empty"],
        .agentConfigUnknownKey: [.simplifiedChinese: "「%@」不是可配置项。", .english: "“%@” is not a configurable item."],
        .agentConfigOutOfRange: [.simplifiedChinese: "「%@」的取值 %@ 越界，允许：%@。", .english: "“%@” got an out-of-range value %@; allowed: %@."],
        .agentConfigMissingReason: [.simplifiedChinese: "改配置要写一句为什么。", .english: "A reason is required for config changes."],
        .agentChatSearchToggle: [.simplifiedChinese: "在这段对话里搜索", .english: "Search this conversation"],
        .agentChatSearchPlaceholder: [.simplifiedChinese: "搜这段对话…", .english: "Search this conversation…"],
        .agentChatSearchHitsUnit: [.simplifiedChinese: "处命中", .english: "matches"],
        .agentChatSearchNoHits: [.simplifiedChinese: "没有命中", .english: "No matches"],
        .agentSessionUnavailable: [.simplifiedChinese: "这条会话读不出来（文件可能不在了，或是别的工区的）。", .english: "This session cannot be read (the file may be gone, or it belongs to another workspace)."],
        // A4：审批单上的「预计影响行数」（§9.1.16）—— 数值来源只有一个：数据库优化器的 Plan Rows。
        .agentApprovalRowsTitle: [.simplifiedChinese: "预计影响行数", .english: "Estimated rows"],
        .agentApprovalStatementsTitle: [.simplifiedChinese: "将要执行的语句（%d 条，逐条列出）", .english: "Statements to be run (%d, listed one by one)"],
        .agentApprovalDatabaseNotSet: [.simplifiedChinese: "未指定（当前连接的默认库）", .english: "Not set (connection default)"],
        .agentApprovalRowsUnit: [.simplifiedChinese: "行", .english: "rows"],
        .agentApprovalRowsEstimating: [.simplifiedChinese: "估算中…", .english: "Estimating…"],
        .agentApprovalRowsUnavailablePrefix: [.simplifiedChinese: "估不出来：", .english: "Cannot estimate: "],
        .agentApprovalRowsNoConnection: [.simplifiedChinese: "没有可用的连接", .english: "no usable connection"],
        .agentApprovalRowsNotDataChange: [.simplifiedChinese: "这条不改数据", .english: "this statement changes no data"],
        .agentApprovalRowsDialect: [.simplifiedChinese: "这个方言的 EXPLAIN 还没接", .english: "EXPLAIN is not wired for this dialect"],
        .agentApprovalRowsNoAnswer: [.simplifiedChinese: "执行计划里取不到行数", .english: "the plan carries no row count"],
        .agentApprovalRowsQueryFailed: [.simplifiedChinese: "估算时查询失败", .english: "the estimate query failed"],
        // `FR-AI-31` ①：写冲突 / 基线过期 / 兑现失败三件事各说各的（都是「文件没被写」，原因不一样）。
        .agentChatWriteBusy: [.simplifiedChinese: "这个文件正有另一次写入在进行 —— 这一次没有落盘，等它写完再来。", .english: "Another write to this file is in progress — nothing was written this time; try again once it finishes."],
        .agentChatWriteStale: [.simplifiedChinese: "这个文件在你批准之后被改过 —— 没有拿旧审批盖上去，先看清现在的内容再决定。", .english: "This file changed after you approved — the approval was not written over it; review the current content first."],
        .agentChatApplyFailed: [.simplifiedChinese: "没落成盘 —— 写盘出错或目标不可写，可以再点一次。", .english: "The write did not land — the disk write failed or the target is not writable; you can try again."],
        .agentChatCompletionUnverified: [.simplifiedChinese: "模型说做完了，但拿不出可复核的证据 —— 这一轮未验证（不把「它说完了」当完成，请自己看一眼结果）。", .english: "The model claims it is done but cites no verifiable evidence — this run stays unverified; do not take the claim as completion."],
        // `FR-AI-31` ③ 长跑监控：五种跑飞形态各说各的话（读数一行 + 消息流一句）。
        .agentStatusMonitor: [.simplifiedChinese: "长跑告警 · %@", .english: "run alert · %@"],
        .agentMonitorStalled: [.simplifiedChinese: "已 %@ 秒无进展（阈值 %@）", .english: "no progress for %@ s (threshold %@)"],
        .agentMonitorSpinning: [.simplifiedChinese: "空转 %@ 跳", .english: "spinning %@ hops"],
        .agentMonitorRetryStorm: [.simplifiedChinese: "重试 %@ 次", .english: "retried %@ times"],
        .agentMonitorBudget: [.simplifiedChinese: "配额将尽 %@/%@", .english: "budget nearly used %@/%@"],
        .agentMonitorBudgetOut: [.simplifiedChinese: "配额用尽 %@/%@", .english: "budget exhausted %@/%@"],
        .agentChatMonitorStalled: [.simplifiedChinese: "这一轮已经很久没有进展 —— 可以再等等，也可以点停止（不会静默把配额烧完）。", .english: "This run has stalled — wait a bit longer, or stop it (it will not silently burn the rest of the quota)."],
        .agentChatMonitorSpinning: [.simplifiedChinese: "模型在原地打转（连着几跳同一个动作）—— 可以点停止，或补一句更具体的要求。", .english: "The model is going in circles (same action several hops in a row) — stop it, or add a more specific instruction."],
        .agentChatMonitorRetryStorm: [.simplifiedChinese: "模型调用在反复重试 —— 端点可能不稳，重试次数已越过阈值。", .english: "Model calls keep retrying — the endpoint looks unstable; retries passed the threshold."],
        .agentChatMonitorBudgetApproaching: [.simplifiedChinese: "配额已经用掉八成 —— 再超就会被拦下，这一轮请留意还剩多少活。", .english: "Quota is four-fifths used — the next overrun gets blocked; keep an eye on what is left this run."],
        .agentChatMonitorBudgetExhausted: [.simplifiedChinese: "配额已用尽 —— 下一次调用会被拦下（不会静默继续烧）。", .english: "Quota is used up — the next call will be blocked (no silent burning)."],
        .agentChatQuotaStopped: [.simplifiedChinese: "配额拦下了这一次请求：%@", .english: "Quota blocked this request: %@"],
        // `FR-AI-18` ②③④：三种「如实停」各说各的 —— 步数上限 / 令牌上限 / 用户取消。
        // 界面此前把这三串机器码原样印出来（`stepLimit:3` / `cancelled`）⇒ 人看不懂，也不知道是不是自己按的停。
        .agentChatStopStepLimit: [.simplifiedChinese: "到了步数上限（%d 跳）—— 如实停在这里，不是说完。可以补一句更具体的要求再跑一轮。", .english: "Step limit reached (%d hops) — stopping honestly here, not finishing. Add a more specific instruction to run another round."],
        .agentChatStopTokenLimit: [.simplifiedChinese: "到了令牌上限（%d）—— 下一次请求没有发出就停了，不会半截继续烧。", .english: "Token limit reached (%d) — the next request was not sent, so nothing keeps burning."],
        .agentChatStopDeadline: [.simplifiedChinese: "到了这一路的预算时间 —— 我把已经写出来的结论先交回来（没写完的部分算没做）。", .english: "This run hit its time budget — here is what I had already written (unfinished parts are not done)."],
        .agentChatStopHarmful: [.simplifiedChinese: "这是伤害性动作（%@），拦在执行之前 —— 没建审批单、也没执行；要我继续得你亲口说。", .english: "That is a harmful action (%@): blocked before execution — no approval request was filed and nothing ran. Say so explicitly if you want it to proceed."],
        .agentChatStopSpinning: [.simplifiedChinese: "连续 %d 次同样的调用、同样的结果 —— 我停手了：再跑一遍只会是同一句话。换个说法，或者直接告诉我下一步做什么。", .english: "Stopped after %d identical calls returning the same result — another round would repeat itself. Rephrase, or tell me the next step."],
        .agentChatStopCancelled: [.simplifiedChinese: "这一轮已被你停止（已跑过的工具结果都留着）。", .english: "You stopped this run (results from tools already run are kept)."],
        // §5.3.8 的六态：加载中要有一行「开口之前的占位」，错误档要说清「这一轮没跑成」而不是印机器码。
        .agentChatStreamingPlaceholder: [.simplifiedChinese: "正在等模型开口…", .english: "waiting for the model…"],
        .agentChatTurnFailed: [.simplifiedChinese: "这一轮没跑成", .english: "This turn did not complete"],
        // §5.3.8.1 版式语汇：过程块折叠头 / 中断提示 / 状态行那几格。
        .agentChatToolBlockTitle: [.simplifiedChinese: "工具", .english: "tools"],
        // 详设 §3.33：工具块与过程独白的**一行摘要**（默认形态；展开才看明细）。
        .agentChatToolSummary: [.simplifiedChinese: "%ld 次工具调用", .english: "%ld tool calls"],
        .agentChatInterruptHint: [.simplifiedChinese: "⌘. 中断这一轮", .english: "⌘. to interrupt"],
        .agentStatusReady: [.simplifiedChinese: "就绪", .english: "ready"],
        .agentStatusComputing: [.simplifiedChinese: "( •_•)>◉─ 在算…", .english: "( •_•)>◉─ computing…"],
        .agentStatusVoiceOff: [.simplifiedChinese: "语音关", .english: "voice off"],
        // `FR-AGT-UX-CONV-008` 主动通知：四档标题 + 四档正文（页内提示条与系统通知共用）。
        .agentNotifyDoneTitle: [.simplifiedChinese: "跑完了（%ld 秒）", .english: "Finished (ran %ld s)"],
        .agentNotifyFailedTitle: [.simplifiedChinese: "任务失败", .english: "Task failed"],
        .agentNotifyDecisionTitle: [.simplifiedChinese: "等你定一下", .english: "Your call"],
        .agentNotifyApprovalTitle: [.simplifiedChinese: "等你批一下", .english: "Waiting for approval"],
        .agentNotifyDoneBody: [.simplifiedChinese: "结果在对话页签里。", .english: "The result is in the chat tab."],
        .agentNotifyFailedBody: [.simplifiedChinese: "失败了：%@", .english: "It failed: %@"],
        .agentNotifyApprovalBody: [.simplifiedChinese: "要动之前得你批：%@", .english: "Needs your approval first: %@"],
        // `FR-AGT-UX-CONV-009` 求助卡：三类抬头 + 三行 + 卡头与去处。
        .agentHelpKindGrant: [.simplifiedChinese: "需要你授权", .english: "needs your authorization"],
        .agentHelpKindInformation: [.simplifiedChinese: "需要你给信息", .english: "needs information from you"],
        .agentHelpKindManualAction: [.simplifiedChinese: "需要你亲手做一步", .english: "needs one manual step from you"],
        .agentHelpWhyPrefix: [.simplifiedChinese: "原因：%@", .english: "Why: %@"],
        .agentHelpResumeWith: [.simplifiedChinese: "你给我之后，我从「%@」接着跑。", .english: "Once you give it, I resume from “%@”."],
        .agentHelpResumeWhole: [.simplifiedChinese: "你给我之后，我从头再跑一遍这一步。", .english: "Once you give it, I re-run this step from the start."],
        .agentHelpCardTitle: [.simplifiedChinese: "需要你做一件事", .english: "I need one thing from you"],
        .agentHelpCardDismiss: [.simplifiedChinese: "知道了，我去办", .english: "Got it"],
        .agentHelpAskMissingLoop: [.simplifiedChinese: "把模型端点与密钥配好，再重发这条消息", .english: "Configure the model endpoint and key, then resend this message"],
        .agentHelpWhyMissingLoop: [.simplifiedChinese: "这一轮连循环都没造出来 —— 宿主没接装配（端点 / 模型 / 工具一个都没装上），重发多少次都一样。", .english: "This turn could not even build a loop — the host wired nothing (endpoint, model, tools), so resending alone changes nothing."],
        .agentHelpResumeMissingLoop: [.simplifiedChinese: "重发刚才那条消息", .english: "resend the message you just sent"],
        .agentHelpAskMissingEndpoint: [.simplifiedChinese: "在设置里填端点地址与 API Key，再回来重发", .english: "Fill in the endpoint URL and API key in settings, then resend"],
        .agentHelpWhyMissingEndpoint: [.simplifiedChinese: "没有端点就一个请求都发不出去 —— 这不是网络问题，是还没配。", .english: "Without an endpoint no request can leave — this is not a network problem, it is unconfigured."],
        .agentHelpResumeMissingEndpoint: [.simplifiedChinese: "重发刚才那条消息", .english: "resend the message you just sent"],
        // `FR-AGT-GUARD-COST-001` 门控挡下那一行。
        .agentGateRecallTitle: [.simplifiedChinese: "这一次没有真的发出去（门控挡下了）", .english: "Nothing was actually sent (the gate held it)"],
        .agentGateRecallForceSend: [.simplifiedChinese: "仍然发送", .english: "Send anyway"],
        .agentGateRecallDismiss: [.simplifiedChinese: "不用了", .english: "No need"],
        .agentNotifyDismiss: [.simplifiedChinese: "知道了", .english: "Dismiss"],
        .agentChatToolsAvailable: [.simplifiedChinese: "可用工具", .english: "available tools"],
        .agentChatStartupSummary: [.simplifiedChinese: "%@ 个工具 · %@ 个 MCP server", .english: "%@ tools · %@ MCP servers"],
        .agentChatWorkspaceNone: [.simplifiedChinese: "没有工作区", .english: "no workspace"],
        // 定时 agent（FR-AI-27）：目标档位 / 面板文案 / 历史。词表与既有键能合的就合（状态与时间全走 dataTask*）。
        .agentScheduleTitle: [.simplifiedChinese: "定时 agent", .english: "Scheduled agents"],
        .agentScheduleEmpty: [.simplifiedChinese: "还没有定时条目。定时只决定「什么时候起一次会话」——危险动作仍然逐次审批。", .english: "No scheduled entries yet. A schedule only decides when a session starts — dangerous actions still need approval every time."],
        .agentScheduleNew: [.simplifiedChinese: "新建定时…", .english: "New schedule…"],
        .agentScheduleTargetLabel: [.simplifiedChinese: "定时目标", .english: "Target"],
        .agentScheduleTargetConversation: [.simplifiedChinese: "对话", .english: "Conversation"],
        .agentScheduleTargetAgentTask: [.simplifiedChinese: "Agent 任务", .english: "Agent task"],
        .agentSchedulePromptLabel: [.simplifiedChinese: "提示词", .english: "Prompt"],
        .agentScheduleWorkspaceLabel: [.simplifiedChinese: "工作区", .english: "Workspace"],
        .agentScheduleHistory: [.simplifiedChinese: "执行历史", .english: "Run history"],
        .agentScheduleHistoryEmpty: [.simplifiedChinese: "还没有执行记录。", .english: "No runs yet."],
        .agentScheduleNeverRun: [.simplifiedChinese: "还没跑过", .english: "Never run"],
        .agentScheduleDeleteConfirm: [.simplifiedChinese: "删除这条定时？它的执行历史一并删掉。", .english: "Delete this schedule? Its run history goes with it."],
        .agentScheduleWithheld: [.simplifiedChinese: "被扣下 %d 条（未审批不执行）", .english: "%d held back (nothing runs without approval)"],
        .workspaceDiskChangedHint: [.simplifiedChinese: "磁盘上「%@」已变，但这一页签有未保存改动 —— 已保留你的改动", .english: "「%@」 changed on disk, but this tab has unsaved edits — your edits were kept"],
        .agentTestConnection: [.simplifiedChinese: "测试连接", .english: "Test connection"],
        .agentChatStepsDone: [.simplifiedChinese: "已执行 %@ 步 · 点开看明细", .english: "%@ steps · click for detail"],
        .agentChatStepsTitle: [.simplifiedChinese: "本次任务 · %@ 步", .english: "This task · %@ steps"],
        .agentChatSubtasksTitle: [.simplifiedChinese: "本次任务 · %@ 个子任务", .english: "This task · %@ subtasks"],
        .agentChatAppliedCount: [.simplifiedChinese: "已应用 %@ 处", .english: "Applied %@"],
        .agentStatusModel: [.simplifiedChinese: "模型 %@", .english: "Model %@"],
        .agentChatRunning2: [.simplifiedChinese: "跑着呢", .english: "running"],
        .agentStatusContext: [.simplifiedChinese: "上下文 %@ token（上次请求输入）", .english: "ctx %@ tokens (last request in)"],
        .agentStatusContextOfWindow: [.simplifiedChinese: "上下文 %@ / %@ · %@（上次请求输入 / 模型窗口）", .english: "ctx %@ / %@ · %@ (last request in / model window)"],
        .agentStatusContextWindowUnknown: [.simplifiedChinese: "上下文 %@（窗口未知：设置里填一个，或用认得出的模型名）", .english: "ctx %@ (window unknown: set it in settings, or use a recognizable model name)"],
        .agentStatusCache: [.simplifiedChinese: "缓存命中 %@", .english: "cache %@"],
        .agentStatusCacheHelp: [.simplifiedChinese: "端点报的缓存命中 token ÷ 报了缓存读数那几轮的输入 token（没报的轮次不算进分母，免得把「不知道」当成零命中）", .english: "cached tokens reported by the endpoint ÷ input tokens of the turns that reported a cache reading (turns that did not report are left out of the denominator, so unknown is not counted as a zero hit)"],
        .agentStatusCost: [.simplifiedChinese: "本会话花费 %@", .english: "session cost %@"],
        .agentStatusCostHelp: [.simplifiedChinese: "按「智能体设置」里这一档填的每百万 token 价目估算；没填价目就不显示这一格", .english: "Estimated from the per-million-token prices filled in this profile under Agent settings; the cell is hidden when no prices are set"],
        .agentStatusCostUpperBound: [.simplifiedChinese: "本会话花费 %@（上限）", .english: "session cost %@ (upper bound)"],
        .agentStatusCostUpperBoundHelp: [.simplifiedChinese: "有轮次没报缓存读数 ⇒ 那些输入 token 按全价算，所以这是上限", .english: "Some turns reported no cache reading, so those input tokens are billed at full price — this is an upper bound"],
        .agentMeterSection: [.simplifiedChinese: "状态块读数（上下文窗口 / 价目）", .english: "Status readings (context window / prices)"],
        .agentMeterWindow: [.simplifiedChinese: "上下文窗口（token）", .english: "Context window (tokens)"],
        .agentMeterWindowPlaceholder: [.simplifiedChinese: "留空 = 按内置表认（认不出显示「窗口未知」）", .english: "Empty = use the built-in table (shows “window unknown” when it cannot tell)"],
        .agentMeterInputPrice: [.simplifiedChinese: "输入价", .english: "Input price"],
        .agentMeterOutputPrice: [.simplifiedChinese: "输出价", .english: "Output price"],
        .agentMeterCachedPrice: [.simplifiedChinese: "缓存命中价", .english: "Cached price"],
        .agentMeterPricePlaceholder: [.simplifiedChinese: "每百万 token", .english: "per 1M tokens"],
        .agentMeterCurrency: [.simplifiedChinese: "币种", .english: "Currency"],
        .agentMeterCurrencyCNY: [.simplifiedChinese: "人民币（¥）", .english: "CNY (¥)"],
        .agentMeterCurrencyUSD: [.simplifiedChinese: "美元（$）", .english: "USD ($)"],
        .agentMeterFootnote: [.simplifiedChinese: "价目是你自己填的（程序不内置价格，也不做汇率换算）；输入价与输出价都填了才显示花费。", .english: "Prices are yours to fill in (the app ships no price list and converts no currency); the cost cell appears only when both input and output prices are set."],
        .agentStatusCompressed: [.simplifiedChinese: "已压缩 %@ 段 · 省 ≈%@ token", .english: "compressed %@ · saved ≈%@ tokens"],
        .agentStatusResumed: [.simplifiedChinese: "已续上（第 %@ 跳）· 退回 %@ 跳", .english: "resumed at hop %@ · %@ hops rolled back"],
        .agentStatusResumeBadLines: [.simplifiedChinese: "读检查点时跳过了 %@ 个坏行（截断 / 读不出）", .english: "skipped %@ unreadable checkpoint lines"],
        .agentStatusCompletionVerified: [.simplifiedChinese: "完成判据 ✓ %@ 条证据（本次真跑过、此刻盘上仍成立）", .english: "completion verified · %@ citations (produced this run, still true on disk)"],
        .agentStatusCompletionUnverified: [.simplifiedChinese: "完成判据未验证", .english: "completion unverified"],
        .agentChatContinue: [.simplifiedChinese: "继续上次（接着第 %@ 跳跑，已完成的跳不重放）", .english: "Continue last run (from hop %@; finished hops are not replayed)"],
        .agentStatusSession: [.simplifiedChinese: "本会话 %@ 次 · 输入 %@ / 输出 %@ / 合计 %@ token", .english: "Session %@ calls · in %@ / out %@ / total %@ tokens"],
        .agentStatusElapsed: [.simplifiedChinese: "耗时 %@ 秒", .english: "%@ s"],
        .agentStatusWorkspace: [.simplifiedChinese: "工作区 %@", .english: "Workspace %@"],
        .agentStatusWritesOn: [.simplifiedChinese: "写确认：开", .english: "Write confirm: on"],
        .agentStatusWritesOff: [.simplifiedChinese: "写确认：关", .english: "Write confirm: off"],
        .agentStatusNoUsage: [.simplifiedChinese: "端点未回用量", .english: "no usage from endpoint"],
        .agentChatStepNo: [.simplifiedChinese: "第 %@ 步", .english: "Step %@"],
        .menuAgentOpenChat: [.simplifiedChinese: "打开对话", .english: "Open chat"],
        .menuAgentSchedule: [.simplifiedChinese: "定时会话…", .english: "Scheduled Sessions…"],
        .agentTestRunning: [.simplifiedChinese: "正在测试…", .english: "Testing…"],
        .agentBudgetStepsStop: [.simplifiedChinese: "预算触顶：步数 %ld/%ld —— 已跑 %ld 跳、完成 %ld 次工具调用（被拒 %ld 次），令牌 %@/%@",
                                .english: "Budget reached: steps %ld/%ld — ran %ld hops, completed %ld tool calls (%ld rejected), tokens %@/%@"],
        .agentBudgetTokensStop: [.simplifiedChinese: "预算触顶：令牌 %@/%@ —— 已跑 %ld 跳、完成 %ld 次工具调用（被拒 %ld 次），停在发送下一跳之前",
                                 .english: "Budget reached: tokens %@/%@ — ran %ld hops, completed %ld tool calls (%ld rejected), stopped before the next hop"],
        .workspaceReloadedFromDisk: [.simplifiedChinese: "已按磁盘重载「%@」", .english: "Reloaded 「%@」 from disk"],
        .workspaceReloadFromDiskAction: [.simplifiedChinese: "以磁盘为准重载", .english: "Reload from disk"],
        .workspaceReloadFailedHint: [.simplifiedChinese: "磁盘上「%@」读不出来（可能已被移走）—— 页签里的内容没动", .english: "「%@」 can't be read from disk (maybe it was moved) — the tab's text was left as is"],
        .agentScheduleRunStarted: [.simplifiedChinese: "已起会话（这一跳；会话本身的成败见对话页签与审计）", .english: "Session started (this hop only — the session's own outcome lives in the chat tab and the audit)"],
        .agentScheduleRunNotStarted: [.simplifiedChinese: "没起来：没有可用会话（未打开工作区 / 端点未配 / 上一条还在跑）", .english: "Not started: no session was available (no workspace, no endpoint, or one is still running)"],
        .agentScheduleExecuted: [.simplifiedChinese: "执行了 %d 条", .english: "%d executed"],
        .agentChatExpand: [.simplifiedChinese: "展开", .english: "Expand"],
        .agentChatCollapse: [.simplifiedChinese: "收起", .english: "Collapse"],
        // 详设 §3.34：吸顶条点下去 = 滚回这一轮的提问（条上是用户的原话，不再重复一遍）。
        .agentChatStickyQuestionJump: [.simplifiedChinese: "回到这一轮的问题", .english: "Back to this turn's question"],
        // 详设 §3.39：底部浮动入口 —— 中文按主人原话逐字（「↓ 回到消息底部」），英文不夹中文。
        .agentChatJumpToBottom: [.simplifiedChinese: "↓ 回到消息底部", .english: "↓ Jump to latest"],
        .agentChatThinkingTitle: [.simplifiedChinese: "思考", .english: "thinking"],
        // 详设 §3.33「思考区三态」：终态那一行的抬头 + 步数（运行中展开，终态折一行）。
        .agentChatThinkingFoldTitle: [.simplifiedChinese: "思考过程", .english: "reasoning"],
        .agentChatStepsCount: [.simplifiedChinese: "%ld 步", .english: "%ld steps"],
        // 详设 §3.33.4：一轮一个思考区，区内步骤边界只是一行发丝 + 这几个字（**极小字**，不是折叠头）。
        .agentChatThinkingStepLabel: [.simplifiedChinese: "第 %ld 步", .english: "step %ld"],
        // 详设 §3.33.4：三行汇总的数字是估算（端点没有分项 usage）⇒ 数字前带 `~`，口径写在 tooltip 里。
        .agentChatUsageEstimatedNote: [
            .simplifiedChinese: "三项均为估算（汉字 1 字 1 token、其余 4 字符 1 token，与上下文账本同一套口径）",
            .english: "All three are estimates (1 token per CJK char, 1 token per 4 other characters — same estimator as the context ledger)"
        ],
        .agentChatUsageReportedNote: [
            .simplifiedChinese: "端点回报本轮 %ld tokens（含系统提示与历史，口径不同，不进 Σ）",
            .english: "Endpoint reported %ld tokens for this turn (includes system prompt and history; different basis, not part of Σ)"
        ],
        .workspaceHomeBuildLine: [.simplifiedChinese: "版本 %@（构建 %@）", .english: "Version %@ (build %@)"],
        .workspaceHomeCopyright: [.simplifiedChinese: "版权所有 © 2026 豆丫科技 · 本机优先：数据与文件不出这台机器", .english: "Copyright © 2026 Doyah Tech · Local first: your data and files stay on this machine"],
        // 版权行（2026-10-27 人类主人令）：**中英各叫各的名字** —— 中文界面给「豆丫科技」，英文界面给「Doyah Tech」，不混写（英文文案里不夹汉字这条判据照旧适用）。两个名字并列的那一句（`© 2026 豆丫科技 · Doyah Tech`）只出现在不分语言的地方：Info.plist / LICENSE。
        .appCopyright: [.simplifiedChinese: "© 2026 豆丫科技", .english: "© 2026 Doyah Tech"],
        .appCopyrightHolder: [.simplifiedChinese: "豆丫科技", .english: "Doyah Tech"],
        .licAboutDeveloper: [.simplifiedChinese: "开发者：", .english: "Developer:"],
        .workspaceRecentFiles: [.simplifiedChinese: "最近打开的文件", .english: "Recent files"],
        .workspaceRecentWorkspaces: [.simplifiedChinese: "最近打开的工作区", .english: "Recent workspaces"],
        .workspaceConnections: [.simplifiedChinese: "连接", .english: "Connections"],
        .workspaceRecentFilesEmpty: [.simplifiedChinese: "还没有打开过文件", .english: "No files opened yet"],
        .workspaceRecentWorkspacesEmpty: [.simplifiedChinese: "还没有选择过工作区", .english: "No workspace chosen yet"],
        .workspaceConnectionEmpty: [.simplifiedChinese: "还没有保存过连接", .english: "No saved connections yet"],
        .workspaceOpenFileButton: [.simplifiedChinese: "打开文件…", .english: "Open file…"],
        .workspaceChooseFolderButton: [.simplifiedChinese: "选择工作区…", .english: "Choose workspace…"],
        .workspaceSaveButton: [.simplifiedChinese: "保存（⌘S）", .english: "Save (⌘S)"],
        .workspaceCloseTab: [.simplifiedChinese: "关闭页签", .english: "Close tab"],
        .workspaceDirtyTag: [.simplifiedChinese: "有未保存的改动", .english: "Unsaved changes"],
        .workspaceEditorHint: [.simplifiedChinese: "⌘S 保存 · ⌃Space / F5 触发补全 · 左侧点文件即可打开", .english: "⌘S saves · ⌃Space / F5 for completion · click a file on the left to open it"],
        .workspacePreviewToggle: [.simplifiedChinese: "Markdown 预览", .english: "Markdown preview"],
        .workspaceHTMLPreviewToggle: [.simplifiedChinese: "网页预览（渲染本文件）", .english: "Web page preview (render this file)"],
        .workspaceHTMLPreviewRefresh: [.simplifiedChinese: "重新渲染预览", .english: "Re-render the preview"],
        .workspaceHTMLPreviewOpenInBrowser: [.simplifiedChinese: "在浏览器页签中打开（可输入地址 / 后退 / 访问本地服务）", .english: "Open in a browser tab (address bar, back, local services)"],
        .workspaceOpenAsSource: [.simplifiedChinese: "以源码打开", .english: "Open as source"],
        .workspacePreviewEmpty: [.simplifiedChinese: "这个文件没有可预览的内容", .english: "Nothing to preview in this file"],
        .workspacePreviewSkippedNotice: [.simplifiedChinese: "部分内容未预览", .english: "Some content was not previewed"],
        .workspacePreviewSkippedLines: [.simplifiedChinese: "跳过", .english: "skipped"],
        .workspacePreviewUnparsedLines: [.simplifiedChinese: "未解析", .english: "unparsed"],
        .workspacePreviewLineUnit: [.simplifiedChinese: "行", .english: "lines"],
        // 缩进口径（`FR-STD-WS-EDIT-022`）：状态栏显示「按内容判出来的是什么」，菜单里能改。
        .workspaceIndentSpacesLabel: [.simplifiedChinese: "空格 · %@", .english: "Spaces · %@"],
        .workspaceIndentTabsLabel: [.simplifiedChinese: "制表符 · %@", .english: "Tabs · %@"],
        .workspaceIndentMenuHelp: [.simplifiedChinese: "缩进：按内容判定，可手动改", .english: "Indentation: detected from content, can be changed"],
        .workspaceIndentOriginDetected: [.simplifiedChinese: "按内容判定", .english: "Detected from content"],
        .workspaceIndentOriginChosen: [.simplifiedChinese: "已手动设置", .english: "Set manually"],
        .workspaceIndentOriginFallback: [.simplifiedChinese: "内容里没有缩进证据，用的是缺省", .english: "No indentation evidence in this file; using defaults"],
        .workspaceIndentUseSpaces: [.simplifiedChinese: "空格缩进", .english: "Indent with spaces"],
        .workspaceIndentUseTabs: [.simplifiedChinese: "制表符缩进", .english: "Indent with tabs"],
        .workspaceIndentWidth: [.simplifiedChinese: "一级 %@ 格", .english: "%@ columns per level"],
        .workspaceIndentRedetect: [.simplifiedChinese: "按内容重新判定", .english: "Re-detect from content"],
        .workspaceIndentMixed: [.simplifiedChinese: "混用：%@ 行与多数派不一致", .english: "Mixed: %@ line(s) disagree with the majority"],
        .workspaceNoWorkspaceHint: [.simplifiedChinese: "还没有选择工作区 —— 在左侧点「选择工作区…」", .english: "No workspace chosen — click “Choose workspace…” on the left"],
        .workspaceLanguageLabel: [.simplifiedChinese: "语言：%@", .english: "Language: %@"],
        .workspaceHistoryLoadFailed: [.simplifiedChinese: "读取「最近打开」记录失败：%@（已按空历史继续）", .english: "Could not read the recent-items file: %@ (continuing with an empty list)"],
        .workspaceHistorySaveFailed: [.simplifiedChinese: "保存「最近打开」记录失败：%@", .english: "Could not save the recent-items file: %@"],
        .workspaceSessionLoadFailed: [.simplifiedChinese: "读取上次会话失败：%@（本次按默认页签启动）", .english: "Could not read the previous session: %@ (starting with the default tabs)"],
        .workspaceSessionSaveFailed: [.simplifiedChinese: "保存本次会话失败：%@（下次启动会回到更早的页签集）", .english: "Could not save this session: %@ (the next launch will restore an earlier tab set)"],
        .workspaceSessionMissingFiles: [.simplifiedChinese: "这些页签的源文件已不在原位置，页签仍保留：%@", .english: "The files behind these tabs are no longer at their path; the tabs are kept: %@"],
        .workspaceSessionUnsavedRestored: [.simplifiedChinese: "已恢复上次未保存的改动（还没写回磁盘），页签仍标「未保存」：%@", .english: "Restored unsaved changes from last time (not yet written to disk); those tabs still read as unsaved: %@"],
        .workspaceCloseConfirmTitle: [.simplifiedChinese: "%@ 有未保存的改动", .english: "%@ has unsaved changes"],
        .workspaceCloseConfirmMessage: [.simplifiedChinese: "关闭前请选择怎么处理这份改动。", .english: "Choose what happens to those changes before closing."],
        .workspaceCloseSaveAndClose: [.simplifiedChinese: "保存并关闭", .english: "Save and close"],
        .workspaceCloseDiscardChanges: [.simplifiedChinese: "不保存，直接关闭", .english: "Don't save, close"],
        .workspaceCloseCancel: [.simplifiedChinese: "取消", .english: "Cancel"],
        .workspaceOpenFailedDirectory: [.simplifiedChinese: "%@ 是目录，不能当文件打开", .english: "%@ is a folder, not a file"],
        .workspaceFileTooLarge: [.simplifiedChinese: "%@ 有 %@，超过上限 %@ —— 暂不在编辑器里打开", .english: "%@ is %@, above the %@ limit — not opening it in the editor"],
        .workspaceFileBinary: [.simplifiedChinese: "%@ 看起来是二进制文件，不在编辑器里打开", .english: "%@ looks like a binary file — not opening it in the editor"],
        // 图片走自己的视图（`FR-STD-WS-FS-008` ①）：这两句是**图片这一档**的拒绝，
        // 与上面那句「二进制」分开说 —— 用户点的是图片，不是坏文件。
        .workspaceImageTooLarge: [.simplifiedChinese: "%@ 有 %@，超过图片上限 %@ —— 暂不打开", .english: "%@ is %@, above the %@ image limit — not opening it"],
        .workspaceImageUnreadable: [.simplifiedChinese: "%@ 不是能显示的图片（读不出宽高）", .english: "%@ is not an image that can be displayed (its size cannot be read)"],
        .workspaceOpenFailed: [.simplifiedChinese: "打开 %@ 失败：%@", .english: "Could not open %@: %@"],
        .workspaceOpenedWithEncoding: [.simplifiedChinese: "%@ 不是 UTF-8，已按 %@ 打开", .english: "%@ is not UTF-8; opened as %@"],
        .workspaceOpenedWithLineEnding: [.simplifiedChinese: "%@ 用的是 %@ 换行，保存时照原样写回", .english: "%@ uses %@ line endings; they are kept on save"],
        .workspaceFormatMenuHelp: [.simplifiedChinese: "编码与换行：按文件判定，可手动改（保存时生效）", .english: "Encoding and line endings: detected from the file, can be changed (applied on save)"],
        .workspaceFormatPendingSave: [.simplifiedChinese: "已改，保存后写入磁盘", .english: "Changed; written to disk on save"],
        .workspaceFormatEncodingSection: [.simplifiedChinese: "编码", .english: "Encoding"],
        .workspaceFormatLineEndingSection: [.simplifiedChinese: "换行", .english: "Line endings"],
        .workspaceFormatRedetect: [.simplifiedChinese: "按文件重新判定", .english: "Detect from file again"],
        .workspaceFormatRedetectFailed: [.simplifiedChinese: "%@ 读不出盘上的内容，编码与换行未改", .english: "Could not read %@ from disk; encoding and line endings unchanged"],
        .workspaceSaveFormatFailed: [.simplifiedChinese: "%@ 里有 %@ 编不出来的字符，没有保存", .english: "%@ contains characters %@ cannot encode; nothing was saved"],
        .workspaceFileSaved: [.simplifiedChinese: "已保存 %@", .english: "Saved %@"],
        .workspaceSaveFailed: [.simplifiedChinese: "保存 %@ 失败：%@", .english: "Could not save %@: %@"],
        // 代码格式化（FR-EDIT-39）。两条口径写进文案里：**用了哪一种要说**（外部工具名 / 内置兜底）、
        // **没变就说没变**（不给出「看起来变了但没变」的结果）。
        .workspaceFormatMenuItem: [.simplifiedChinese: "格式化代码（%@）", .english: "Format Code (%@)"],
        .workspaceFormatNoFile: [
            .simplifiedChinese: "当前没有可格式化的文件页签（工作区首页不做格式化）",
            .english: "No file tab to format (the workspace home is not a file)"
        ],
        .workspaceFormatNoText: [
            .simplifiedChinese: "这一页没有可格式化的文本（图片按它自己的视图显示）",
            .english: "There is no text to format on this tab (images open in their own view)"
        ],
        .workspaceFormatDone: [
            .simplifiedChinese: "格式化完成：%@；⌘Z 可撤销",
            .english: "Formatted with %@; ⌘Z to undo"
        ],
        .workspaceFormatUnchanged: [
            .simplifiedChinese: "%@ 没有做出改动（内容已经一致）",
            .english: "%@ made no changes"
        ],
        .workspaceFormatEngineBuiltin: [
            // 2026-10-02 定案「只用内置」之后，外部那条路是**删掉**的（不是「找不到」）——
            // 旧文案「没找到外部工具」会让人以为是探测失败，如实改成「本地完成、不联网」。
            .simplifiedChinese: "内置格式化（本地完成，不联网）",
            .english: "built-in formatter (local, offline)"
        ],
        .workspaceFormatRefusedUnknown: [
            .simplifiedChinese: "认不出这个文件是什么语言，没有可用的格式化方式",
            .english: "Cannot tell what language this file is, so there is no formatter for it"
        ],
        .workspaceFormatRefusedNoFormatter: [
            .simplifiedChinese: "%@ 还没有内置格式化档（本版只用内置、不联网），所以一个字都没改",
            .english: "%@ has no built-in formatter (this build formats locally, offline only), so nothing was changed"
        ],
        .workspaceFormatLabel: [.simplifiedChinese: "格式化", .english: "Format"],
        .workspaceFormatFailed: [
            .simplifiedChinese: "%@ 格式化失败（退出码 %@）：%@",
            .english: "%@ failed (exit code %@): %@"
        ],
        .codeDetailKeyword: [.simplifiedChinese: "关键字", .english: "Keyword"],
        .codeDetailBuiltin: [.simplifiedChinese: "内置", .english: "Built-in"],
        .codeDetailSnippet: [.simplifiedChinese: "片段", .english: "Snippet"],
        .codeDetailDocument: [.simplifiedChinese: "文档中", .english: "In document"],
        .codeDetailLog: [.simplifiedChinese: "打印", .english: "Log"],
        .codeDetailFunction: [.simplifiedChinese: "函数", .english: "Function"],
        .codeDetailArrow: [.simplifiedChinese: "箭头函数", .english: "Arrow function"],
        .codeDetailLoop: [.simplifiedChinese: "遍历", .english: "Loop"],
        .codeDetailException: [.simplifiedChinese: "异常处理", .english: "Error handling"],
        .codeDetailImport: [.simplifiedChinese: "导入", .english: "Import"],
        .codeDetailRequest: [.simplifiedChinese: "请求", .english: "Request"],
        .codeDetailType: [.simplifiedChinese: "类型", .english: "Type"],
        .codeDetailClass: [.simplifiedChinese: "类", .english: "Class"],
        .codeDetailQuery: [.simplifiedChinese: "查询", .english: "Query"],
        .codeDetailCondition: [.simplifiedChinese: "条件", .english: "Condition"],
        .codeDetailInsert: [.simplifiedChinese: "插入", .english: "Insert"],
        .codeDetailUpdate: [.simplifiedChinese: "更新", .english: "Update"],
        .codeDetailDelete: [.simplifiedChinese: "删除", .english: "Delete"],
        .codeDetailCreateTable: [.simplifiedChinese: "建表", .english: "Create table"],
        .codeDetailJoin: [.simplifiedChinese: "连接", .english: "Join"],
        .codeDetailTemplate: [.simplifiedChinese: "骨架", .english: "Template"],
        .codeDetailElement: [.simplifiedChinese: "元素", .english: "Element"],
        .codeDetailLink: [.simplifiedChinese: "链接", .english: "Link"],
        .codeDetailImage: [.simplifiedChinese: "图片", .english: "Image"],
        .codeDetailInput: [.simplifiedChinese: "输入框", .english: "Input"],
        .codeDetailList: [.simplifiedChinese: "列表", .english: "List"],
        .codeDetailListItem: [.simplifiedChinese: "列表项", .english: "List item"],
        .codeDetailLayout: [.simplifiedChinese: "布局", .english: "Layout"],
        .codeDetailCenter: [.simplifiedChinese: "居中", .english: "Center"],
        .codeDetailMedia: [.simplifiedChinese: "媒体查询", .english: "Media query"],
        .codeDetailObject: [.simplifiedChinese: "对象", .english: "Object"],
        .codeDetailArray: [.simplifiedChinese: "数组", .english: "Array"],
        .codeDetailEntry: [.simplifiedChinese: "入口", .english: "Entry"],
        .codeDetailMap: [.simplifiedChinese: "键值", .english: "Key-value"],
        .codeDetailHeading: [.simplifiedChinese: "标题", .english: "Heading"],
        .codeDetailCodeBlock: [.simplifiedChinese: "代码块", .english: "Code block"],
        .codeDetailTable: [.simplifiedChinese: "表格", .english: "Table"],
        .terminalRestart: [.simplifiedChinese: "重新开始 shell", .english: "Restart shell"],
        .commonPaste: [.simplifiedChinese: "粘贴", .english: "Paste"],
        .commonSelectAll: [.simplifiedChinese: "全选", .english: "Select All"],
        .terminalClearScrollback: [.simplifiedChinese: "清除回滚区", .english: "Clear Scrollback"],
        .terminalShortcutHint: [.simplifiedChinese: "拖选文字 → ⌘C 复制 · ⌘V 粘贴 · ⌘A 全选 · ⌥+拖动 = 在接管鼠标的 TUI 里选字 · 右键 = 菜单", .english: "Drag to select, then ⌘C copies · ⌘V pastes · ⌘A selects all · ⌥-drag selects inside a mouse-capturing TUI · right-click for the menu"],
        .terminalCursorStyle: [.simplifiedChinese: "光标形状", .english: "Cursor shape"],
        .terminalCursorBlink: [.simplifiedChinese: "闪烁", .english: "Blink"],
        .terminalCursorHint: [.simplifiedChinese: "前台程序（vim 等）用 DECSCUSR 要求过形状时以它为准；这里设的是默认，只影响没提要求的程序。", .english: "When a foreground program (vim and friends) requests a shape with DECSCUSR, that wins. This setting is the default for programs that do not ask."],
        .terminalSandboxNotice: [.simplifiedChinese: "⚠️ 这个构建跑在 macOS 沙箱里：终端里的 shell 也被关进容器 ——\n   ① 看不到你的 /Users 目录（$HOME 变成了 App 容器）；\n   ② PATH 被裁剪（dsh-tui / psql / brew 这类会提示 command not found）；\n   ③ 作业控制（^C）在沙箱下也不可靠。\n   终端实现本身与沙箱无关，去掉沙箱即全功能。要完整终端请用默认构建（不要加 DOYAH_SANDBOX=1）：\n   ./Scripts/build-app.sh\n   （这一条属 SRS 的 R-18 / T-38 分发路线。）", .english: "Warning: this build runs inside the macOS sandbox, so the shell in this terminal is confined too:\n   it cannot see your /Users directory (HOME is the app container), PATH is trimmed\n   (dsh-tui / psql / brew report “command not found”), and job control (^C) is unreliable.\n   The terminal itself is not the problem — the default build has no sandbox:\n   ./Scripts/build-app.sh   (do not add DOYAH_SANDBOX=1)\n   (Tracked as R-18 / T-38 in the SRS.)"],
        .terminalCursorBlock: [.simplifiedChinese: "块状", .english: "Block"],
        .terminalCursorBar: [.simplifiedChinese: "竖线", .english: "Bar"],
        .terminalCursorUnderline: [.simplifiedChinese: "下划线", .english: "Underline"],
        .terminalCursorBlinking: [.simplifiedChinese: "闪烁", .english: "blinking"],
        .terminalCursorSteady: [.simplifiedChinese: "稳定", .english: "steady"],
        .terminalStopped: [.simplifiedChinese: "已停止", .english: "Stopped"],
        .terminalTabNew: [.simplifiedChinese: "新建终端页签", .english: "New Terminal Tab"],
        .terminalTabClose: [.simplifiedChinese: "关闭终端页签", .english: "Close Terminal Tab"],
        .terminalTabRename: [.simplifiedChinese: "重命名页签", .english: "Rename Tab"],
        .terminalTabExited: [.simplifiedChinese: "已退出", .english: "Exited"],
        .terminalTabUntitled: [.simplifiedChinese: "终端", .english: "Terminal"],
        .terminalTabCloseConfirmTitle: [.simplifiedChinese: "这个页签里还有程序在运行", .english: "A program is still running"],
        .terminalTabCloseConfirmMessage: [.simplifiedChinese: "关闭页签会把里面正在运行的程序一起结束，而且不会再问第二次。要关闭吗？", .english: "Closing this tab terminates whatever is running in it, and will not ask again. Close it?"],
        .terminalTabCloseConfirmAction: [.simplifiedChinese: "关闭页签", .english: "Close Tab"],
        .terminalTabLastTabHint: [.simplifiedChinese: "最后一个页签不能关闭 —— 想收起终端请点工具条右侧的收起箭头", .english: "The last tab cannot be closed — use the collapse arrow on the right of the toolbar to hide the terminal"],
        .terminalTabExitedCode: [.simplifiedChinese: "已退出（代码 %@）", .english: "Exited (code %@)"],
        .terminalTabShortcutHint: [.simplifiedChinese: "页签：⌘T 新建 · ⌘W 关闭 · ⌘⇧[ / ⌘⇧] 前后切换 · ⌘1…9 直选", .english: "Tabs: ⌘T new · ⌘W close · ⌘⇧[ / ⌘⇧] switch · ⌘1…9 jump"],
        .terminalTabRenameMessage: [.simplifiedChinese: "这个名字只贴在页签上，不影响终端里跑的东西。留空确定 = 用前台进程名（跑什么就叫什么）。", .english: "This name only labels the tab; nothing inside the terminal is affected. Confirm with it empty to fall back to the foreground process name."],
        .terminalLaunchDshTUI: [.simplifiedChinese: "一键启动 dsh-tui：新建一个终端页签，并直接在里面跑 dsh-tui", .english: "Launch dsh-tui: open a new terminal tab and run dsh-tui in it"],
        .terminalLaunchHermes: [.simplifiedChinese: "一键启动 Hermes：新建一个终端页签，并直接在里面跑 hermes", .english: "Launch Hermes: open a new terminal tab and run hermes in it"],
        .terminalClearBuffer: [.simplifiedChinese: "清除终端会话窗口内容：只擦这一屏（含回滚区），不结束会话、不动里面跑的程序", .english: "Clear the terminal buffer: wipes this screen (and the scrollback) without ending the session or touching what is running"],
        .terminalRestartTab: [.simplifiedChinese: "重启终端：换一条新会话（会结束当前进程，重启前先问一句）", .english: "Restart terminal: start a fresh session (ends the current process; asks first)"],
        .terminalRestartConfirmTitle: [.simplifiedChinese: "重启会结束这条会话里正在跑的程序", .english: "Restarting ends whatever is running in this session"],
        .terminalRestartConfirmMessage: [.simplifiedChinese: "重启终端会杀掉这条会话的 shell（里面有程序在跑的话一起结束），然后新建一条。屏幕内容会清空，页签与名字留着，不会再问第二次。要重启吗？", .english: "Restarting kills this session's shell (together with anything running inside it) and starts a fresh one. The screen is wiped, the tab and its name stay, and it will not ask again. Restart?"],
        .terminalRestartConfirmAction: [.simplifiedChinese: "重启终端", .english: "Restart Terminal"],
        .relaunchTitle: [.simplifiedChinese: "重启应用", .english: "Relaunch the app"],
        .relaunchMessage: [.simplifiedChinese: "重启会关掉当前进程再打开一个：界面上的页签、光标位置与展开状态都会重来（连接与页签本身存在配置里，不会丢）。\n换语言不需要这一步 —— 语言是就地切换的，这个入口只服务\"我就是想重开一个进程\"。", .english: "Relaunching closes this process and starts a new one: on-screen tabs, cursor positions and expansion state start over (connections and tabs live in config, so they survive).\nSwitching language does not need this — the language switches in place; this entry is only for when you actually want a fresh process."],
        .relaunchMessageUnsaved: [.simplifiedChinese: "注意：还有 %d 个页签有未保存的改动，重启会丢失。", .english: "Note: %d tab(s) have unsaved changes that would be lost."],
        .relaunchNow: [.simplifiedChinese: "立即重启", .english: "Restart now"],
        .relaunchLater: [.simplifiedChinese: "稍后", .english: "Later"],

        .connectionListTitle: [.simplifiedChinese: "连接列表", .english: "Connections"],
        .connectionListEmpty: [.simplifiedChinese: "还没有连接", .english: "No connections yet"],
        .connectionUntitled: [.simplifiedChinese: "未命名连接", .english: "Untitled Connection"],
        .connectionNew: [.simplifiedChinese: "新建连接", .english: "New Connection"],
        .objectTreeSectionTitle: [.simplifiedChinese: "数据库对象", .english: "Database Objects"],
        .objectTreeSelectPrompt: [.simplifiedChinese: "选择一个连接后加载对象", .english: "Select a connection to load objects"],

        .connectionFormNew: [.simplifiedChinese: "新建连接", .english: "New Connection"],
        .connectionFormEdit: [.simplifiedChinese: "编辑连接", .english: "Edit Connection"],
        .connectionFormName: [.simplifiedChinese: "连接名称", .english: "Name"],
        .connectionFormDbType: [.simplifiedChinese: "数据库类型", .english: "Database Type"],
        .connectionFormHost: [.simplifiedChinese: "主机地址", .english: "Host"],
        .connectionFormPort: [.simplifiedChinese: "端口", .english: "Port"],
        .connectionFormDatabase: [.simplifiedChinese: "数据库名", .english: "Database"],
        .connectionFormUsername: [.simplifiedChinese: "用户名", .english: "Username"],
        .connectionFormPassword: [.simplifiedChinese: "密码", .english: "Password"],
        .connectionFormPasswordKeep: [.simplifiedChinese: "留空则保持原密码", .english: "Leave blank to keep current password"],
        .connectionFormSSLMode: [.simplifiedChinese: "SSL 模式", .english: "SSL Mode"],
        .connectionFormSSLModeAdjusted: [.simplifiedChinese: "这个数据库类型不支持「%@」，已改为「%@」", .english: "This database type does not support %@; switched to %@"],
        .connectionFormSSLModeNarrowed: [.simplifiedChinese: "MySQL 系没有 PostgreSQL 的 Allow 模式，所以这里只列它实际支持的几档", .english: "The MySQL family has no PostgreSQL-style Allow mode, so only the modes it actually supports are listed here"],
        .connectionFormTimeout: [.simplifiedChinese: "连接超时：%d 秒", .english: "Timeout: %d s"],
        .connectionFormTest: [.simplifiedChinese: "测试连接", .english: "Test Connection"],
        .connectionFormTesting: [.simplifiedChinese: "测试中...", .english: "Testing..."],
        .connectionFormConnecting: [.simplifiedChinese: "正在连接 %@ ...", .english: "Connecting to %@ ..."],
        .connectionFormConnected: [.simplifiedChinese: "连接成功：%@ · %@ · %@", .english: "Connected: %@ · %@ · %@"],
        .connectionFormFailed: [.simplifiedChinese: "连接失败：%@", .english: "Connection failed: %@"],
        .nonConnectionCancelled: [.simplifiedChinese: "这次操作被取消了", .english: "This run was cancelled"],
        .nonConnectionCancelledAdvice: [.simplifiedChinese: "取消不是故障：可能是你按了停止，或窗口 / 任务被切走 —— 不必按「连不上」去查网络或口令", .english: "A cancel is not a fault: you stopped it, or the window or task was taken away — there is nothing to chase in the network or the credentials"],
        .nonConnectionClosedBySession: [.simplifiedChinese: "连接已由本次会话主动关闭", .english: "The connection was closed by this session itself"],
        .nonConnectionClosedBySessionAdvice: [.simplifiedChinese: "关页签 / 主动断开后仍在跑的操作会走到这里 —— 不是网络或口令问题", .english: "Work still running when you closed the tab or disconnected lands here — not a network or credential problem"],
        .nonConnectionPoolClosed: [.simplifiedChinese: "驱动的连接池已经关闭", .english: "The driver's connection pool is closed"],
        .nonConnectionTooManyParameters: [.simplifiedChinese: "这次查询的参数个数超出了协议上限", .english: "This query passed more parameters than the protocol allows"],
        .nonConnectionInternalAdvice: [.simplifiedChinese: "本产品不走驱动的连接池、也不使用绑定参数（ADR-29）—— 走到这里说明内部装配出了问题，请把完整详情一并反馈", .english: "This product uses neither the driver's pool nor bound parameters (ADR-29), so reaching here means an internal assembly problem — please report the full detail"],
        .nonConnectionDecodeFailure: [.simplifiedChinese: "服务端发来的报文解不开", .english: "A message from the server could not be decoded"],
        .nonConnectionDecodeAdvice: [.simplifiedChinese: "协议层异常，与网络 / 口令无关；服务端版本或链路上的中间件都可能引起 —— 请把完整详情一并反馈", .english: "A protocol-layer anomaly unrelated to the network or credentials — the server version or a middlebox on the path can cause it. Please report the full detail"],
        .nonConnectionProtocolMismatch: [.simplifiedChinese: "服务端发来的报文不符合协议（预期外的消息）", .english: "The server's message does not follow the protocol (unexpected message)"],
        .nonConnectionProtocolMismatchAdvice: [.simplifiedChinese: "先确认这个端口上跑的确实是 PostgreSQL：对端不是 PostgreSQL（端口被别的服务或代理占用、SSL 协商被中间件改写）就会走到这里 —— 与用户名 / 口令无关", .english: "First confirm the port really runs PostgreSQL: a non-PostgreSQL peer (another service or a proxy on that port, an SSL handshake rewritten in the middle) lands here — credentials are not the problem"],
        .nonConnectionCommandTag: [.simplifiedChinese: "服务端返回的命令标记不合法", .english: "The server returned an invalid command tag"],
        .nonConnectionListenChannel: [.simplifiedChinese: "LISTEN / NOTIFY 通道没建起来", .english: "The LISTEN / NOTIFY channel could not be established"],
        .nonConnectionListenChannelRelease: [.simplifiedChinese: "解除 LISTEN / NOTIFY 失败", .english: "Releasing LISTEN / NOTIFY failed"],
        .nonConnectionListenAdvice: [.simplifiedChinese: "通道建立失败不等于连不上库 —— 连接本身可能已经正常；确认服务端允许 LISTEN", .english: "A failed channel does not mean the connection is down — it may be perfectly fine. Check that the server allows LISTEN"],
        .nonConnectionCodeSuffix: [.simplifiedChinese: "（驱动码 %@）", .english: " (driver code %@)"],
        // 注意：中文槽位**必须有汉字**（`LocalizationTests.testChineseTextIsLocalizedNotLeftInEnglish`
        // 会逐条检查）—— 「（SQLSTATE %@）」这种全技术词的中文槽位会被判成「把英文抄进了中文槽位」。
        // 所以这一档不拼后缀，直接一句中文主语 + 括号里的技术码。
        .nonConnectionServerCancelled: [.simplifiedChinese: "服务端把这次查询取消了（SQLSTATE %@）", .english: "The server cancelled this query (SQLSTATE %@)"],
        .nonConnectionServerCancelledAdvice: [.simplifiedChinese: "取消不是连接问题，不必查网络与口令。可能是有人按了停止、服务端的 statement_timeout 到点，或管理员执行了 pg_cancel_backend —— 想区分的话看服务端日志", .english: "A cancel is not a connection problem, so there is nothing to chase in the network or the credentials. It may be a stop request, the server's statement_timeout firing, or an administrator running pg_cancel_backend — the server log tells them apart"],
        .nonConnectionUnclassified: [.simplifiedChinese: "数据库驱动报错（错误码 %@）—— 尚未归类", .english: "The database driver reported an error (code %@) — not classified yet"],
        .nonConnectionUnclassifiedAdvice: [.simplifiedChinese: "现有文案只对已确认的原因给结论，未知码不给方向判断（把它说成「连接失败」会把你引去查网络与口令）。完整详情见调试详情，请一并反馈以便登记它的处置", .english: "The wording only draws conclusions for confirmed causes, so an unknown code gets no direction verdict (calling it a connection failure would send you after the network and credentials). The full detail is below — please report it so this code can be classified"],
        // 服务端原话：查询类错误（42P01 表不存在 / 42601 语法错…）由服务端自己说清了原因，
        // 客户端**不翻译、不归类、不给方向结论** —— 只端原话（乱码先经 `readableServerText`）。
        .serverSideSaid: [.simplifiedChinese: "服务端说：%@（SQLSTATE %@）", .english: "The server said: %@ (SQLSTATE %@)"],
        .connectionFormCopyFullError: [.simplifiedChinese: "复制完整错误", .english: "Copy the full error"],
        .connectionFormErrorTruncated: [.simplifiedChinese: "对话框里只显示了前一段，复制得到的是全文。", .english: "Only the first part is shown here; copying gives you the full text."],

        .workspaceNoTabsTitle: [.simplifiedChinese: "没有查询页签", .english: "No Query Tab"],
        .workspaceNoTabsDescription: [.simplifiedChinese: "按 ⌘T 新建一个查询页签", .english: "Press ⌘T to create a query tab"],
        .workspaceNoConnectionTitle: [.simplifiedChinese: "请先选择一个连接", .english: "Select a Connection"],
        .workspaceNoConnectionDescription: [.simplifiedChinese: "在左侧连接列表中选择或新建一个数据库连接", .english: "Choose or create a database connection in the sidebar"],
        .workspaceTabTitle: [.simplifiedChinese: "查询 %d", .english: "Query %d"],
        .workspaceDelimiter: [.simplifiedChinese: "分隔符 %@", .english: "Delimiter %@"],
        .workspaceMoreDiagnostics: [.simplifiedChinese: "还有 %d 条提示…", .english: "%d more hint(s)…"],

        .contextServer: [.simplifiedChinese: "服务器", .english: "Server"],
        .contextServerHelp: [.simplifiedChinese: "当前查询所在的数据库服务器", .english: "Database server for the current query"],
        .contextDatabase: [.simplifiedChinese: "数据库", .english: "Database"],
        .contextDatabaseHelp: [.simplifiedChinese: "当前查询目标数据库（只显示当前用户有权限访问的库）", .english: "Target database (only databases the current user can access)"],

        .toolbarSaveQueryHelp: [.simplifiedChinese: "保存当前查询 SQL", .english: "Save the current SQL"],
        .toolbarSavedQueriesEmpty: [.simplifiedChinese: "暂无已保存查询", .english: "No saved queries"],
        .toolbarSavedQueriesHelp: [.simplifiedChinese: "已保存的查询（点击回填到当前页签）", .english: "Saved queries (click to load into the current tab)"],
        .toolbarExecuteHelp: [.simplifiedChinese: "执行 SQL", .english: "Run SQL"],
        .toolbarStopHelp: [.simplifiedChinese: "停止执行", .english: "Stop"],
        .toolbarStopIdleHelp: [.simplifiedChinese: "当前没有正在执行的查询", .english: "No query is running"],
        .toolbarCheckHelp: [.simplifiedChinese: "语法检查（EXPLAIN，不执行数据修改）", .english: "Syntax check via EXPLAIN (does not run DML)"],

        .saveQueryTitle: [.simplifiedChinese: "保存查询", .english: "Save Query"],
        .saveQueryName: [.simplifiedChinese: "查询名称", .english: "Query name"],
        .saveQueryDuplicate: [.simplifiedChinese: "已存在同名查询，保存将覆盖原内容", .english: "A query with this name already exists; saving will overwrite it"],
        .saveQueryOverwrite: [.simplifiedChinese: "覆盖保存", .english: "Overwrite"],

        .resultTitle: [.simplifiedChinese: "结果", .english: "Result"],
        .resultPickerItem: [.simplifiedChinese: "第 %d 个结果集", .english: "Result %d"],
        .resultSize: [.simplifiedChinese: "%d 行 · %d 列", .english: "%d rows · %d columns"],
        .resultNoResultSet: [.simplifiedChinese: "语句执行成功，没有返回结果集", .english: "Statement succeeded with no result set"],
        .resultAffectedRows: [.simplifiedChinese: "影响 %d 行", .english: "%d rows affected"],
        .resultTruncated: [.simplifiedChinese: "结果已截断：仅显示前 %d 行，还有更多行未取（可在结果区调整上限或加 LIMIT）", .english: "Result truncated: showing the first %d rows; more rows were not fetched (raise the limit or add LIMIT)"],
        .resultTruncatedTag: [.simplifiedChinese: "已截断", .english: "truncated"],
        .resultExecuting: [.simplifiedChinese: "正在执行…", .english: "Executing…"],
        .resultEmptyTitle: [.simplifiedChinese: "暂无结果", .english: "No Results"],
        .resultEmptyDescription: [.simplifiedChinese: "执行 SQL 后，结果会显示在这里", .english: "Run a query to see results here"],

        .resultCopyAs: [.simplifiedChinese: "复制为…", .english: "Copy As…"],
        .resultSortHelp: [.simplifiedChinese: "点击排序：升序 → 降序 → 取消；按住 Shift 点击可加为次要排序键", .english: "Click to sort: ascending → descending → off; Shift-click to add a secondary sort key"],
        .resultSortClear: [.simplifiedChinese: "清除排序", .english: "Clear Sort"],

        .resultFilterAdd: [.simplifiedChinese: "添加筛选", .english: "Add Filter"],
        .resultFilterColumn: [.simplifiedChinese: "列", .english: "Column"],
        .resultFilterValue: [.simplifiedChinese: "比较值", .english: "Value"],
        .resultFilterRemove: [.simplifiedChinese: "移除这条筛选", .english: "Remove this filter"],
        .resultFilterClear: [.simplifiedChinese: "清空筛选", .english: "Clear Filters"],
        .resultFilterCaseSensitive: [.simplifiedChinese: "区分大小写", .english: "Case sensitive"],
        .resultFilterClientOnlyNote: [.simplifiedChinese: "仅对已加载的 %d 行生效（客户端排序 / 筛选）", .english: "Applies to the %d loaded rows only (client-side sort/filter)"],
        .resultFilterGenerateWhere: [.simplifiedChinese: "用筛选条件生成 WHERE", .english: "Generate WHERE from filters"],
        .resultFilterWhereInjected: [.simplifiedChinese: "已在编辑器中插入 WHERE 条件 —— 请过目后再执行", .english: "WHERE clause inserted into the editor — review it before running"],
        .resultFilterWhereAlreadyPresent: [.simplifiedChinese: "编辑器中的查询已有 WHERE，未自动合并 —— 请把条件手动并进去", .english: "The query already has a WHERE clause; nothing was merged — add the condition manually"],
        .resultFilterWhereFailed: [.simplifiedChinese: "无法生成 WHERE：%@", .english: "Cannot generate WHERE: %@"],

        .filterOpContains: [.simplifiedChinese: "包含", .english: "contains"],
        .filterOpNotContains: [.simplifiedChinese: "不包含", .english: "does not contain"],
        .filterOpEquals: [.simplifiedChinese: "等于", .english: "equals"],
        .filterOpNotEquals: [.simplifiedChinese: "不等于", .english: "does not equal"],
        .filterOpGreaterThan: [.simplifiedChinese: "大于", .english: "greater than"],
        .filterOpGreaterThanOrEqual: [.simplifiedChinese: "大于等于", .english: "greater than or equal"],
        .filterOpLessThan: [.simplifiedChinese: "小于", .english: "less than"],
        .filterOpLessThanOrEqual: [.simplifiedChinese: "小于等于", .english: "less than or equal"],
        .filterOpIsEmpty: [.simplifiedChinese: "为空", .english: "is empty"],
        .filterOpIsNotEmpty: [.simplifiedChinese: "非空", .english: "is not empty"],

        .resultPageIndicator: [.simplifiedChinese: "第 %d / %d 页 · 共 %d 行", .english: "Page %d / %d · %d rows"],
        .resultPageSize: [.simplifiedChinese: "每页", .english: "Rows per page"],
        .resultPageAll: [.simplifiedChinese: "全部", .english: "All"],
        .resultPageFirst: [.simplifiedChinese: "第一页", .english: "First page"],
        .resultPagePrevious: [.simplifiedChinese: "上一页", .english: "Previous page"],
        .resultPageNext: [.simplifiedChinese: "下一页", .english: "Next page"],
        .resultPageLast: [.simplifiedChinese: "最后一页", .english: "Last page"],
        .resultPageClientOnlyNote: [.simplifiedChinese: "仅对已加载的 %d 行分页（客户端分页）", .english: "Paging applies to the %d loaded rows only (client-side)"],

        .browseSheetTitle: [.simplifiedChinese: "按条件浏览：%@", .english: "Browse with a condition: %@"],
        .browseSheetServerSideNote: [.simplifiedChinese: "这里的条件会发给数据库执行（与结果区里的客户端筛选不同 —— 那个只在已取回的行上生效）", .english: "These conditions are sent to the database (unlike the client-side filter in the result area, which only applies to rows already fetched)"],
        .browseSheetWhere: [.simplifiedChinese: "WHERE 条件", .english: "WHERE condition"],
        .browseSheetWherePlaceholder: [.simplifiedChinese: "如：status = 'active' AND created_at > now() - interval '7 days'", .english: "e.g. status = 'active' AND created_at > now() - interval '7 days'"],
        .browseSheetOrderBy: [.simplifiedChinese: "ORDER BY（可留空）", .english: "ORDER BY (optional)"],
        .browseSheetOrderByPlaceholder: [.simplifiedChinese: "如：created_at DESC", .english: "e.g. created_at DESC"],
        .browseSheetLimit: [.simplifiedChinese: "行数", .english: "Rows"],
        .browseSheetOffset: [.simplifiedChinese: "偏移", .english: "Offset"],
        .browseSheetPreview: [.simplifiedChinese: "将要执行的语句", .english: "Statement to run"],
        .browseSheetHint: [.simplifiedChinese: "写 `WHERE` / `ORDER BY` 关键字也可以；语句只允许一条（出现分号会被拒绝）", .english: "You may include the WHERE / ORDER BY keywords; only one statement is allowed (a semicolon is refused)"],
        .browseSheetBrowse: [.simplifiedChinese: "浏览", .english: "Browse"],
        .browseSheetCount: [.simplifiedChinese: "统计行数", .english: "Count rows"],
        .browseSheetRefused: [.simplifiedChinese: "条件无法生成语句（%@）：请写成单条表达式，并把 ORDER BY 填到它自己的框里", .english: "The condition cannot be turned into a statement (%@): write a single expression and put ORDER BY in its own field"],
        .browseSheetBrowsing: [.simplifiedChinese: "正在按条件浏览…", .english: "Browsing with the condition…"],
        .browseSheetCounting: [.simplifiedChinese: "正在统计行数…", .english: "Counting rows…"],

        .treeDDLUnsupported: [.simplifiedChinese: "该数据库类型暂不支持查看此对象的 DDL", .english: "Viewing DDL for this object is not supported on this database type"],
        .treeDDLEmpty: [.simplifiedChinese: "没有取到 %@ 的 DDL —— 可能是权限不足（元数据函数对无权限对象返回空）", .english: "No DDL was returned for %@ — this usually means insufficient privileges (metadata functions return empty for objects you cannot see)"],
        .treeDDLReady: [.simplifiedChinese: "已把 %@ 的 DDL 放进新页签（未执行）", .english: "DDL for %@ was opened in a new tab (not executed)"],

        .connectionEnvProduction: [.simplifiedChinese: "生产", .english: "Production"],
        .connectionEnvStaging: [.simplifiedChinese: "预发", .english: "Staging"],
        .connectionEnvTesting: [.simplifiedChinese: "测试", .english: "Testing"],
        .connectionEnvDevelopment: [.simplifiedChinese: "开发", .english: "Development"],
        .connectionEnvironmentLabel: [.simplifiedChinese: "环境标签", .english: "Environment"],
        .connectionEnvironmentNone: [.simplifiedChinese: "未标记", .english: "Not tagged"],
        .connectionColorLabel: [.simplifiedChinese: "颜色", .english: "Color"],
        .connectionColorNone: [.simplifiedChinese: "跟随环境标签", .english: "Follow environment"],
        .connectionProductionBadgeHelp: [.simplifiedChinese: "这是生产连接：高危语句（DROP / TRUNCATE / 无 WHERE 的 UPDATE、DELETE）在执行前一定会要求确认，Safe Mode 总开关关掉也如此", .english: "This is a production connection: high-risk statements always ask for confirmation, even with Safe Mode off"],
        .connectionMigrated: [.simplifiedChinese: "已把 %d 条连接配置升级到当前格式", .english: "Upgraded %d connection profiles to the current format"],
        .connectionNewerVersionKept: [.simplifiedChinese: "有连接配置来自更新的版本（schemaVersion %@）：已原样保留，未改写。请升级应用后再编辑，否则新字段可能在保存时丢失", .english: "Some connection profiles come from a newer version (schemaVersion %@). They were kept as-is and not rewritten; upgrade the app before editing, or newer fields may be lost on save"],

        .commandNewQuery: [.simplifiedChinese: "新建查询", .english: "New Query"],
        .commandExecute: [.simplifiedChinese: "执行", .english: "Execute"],
        .commandStop: [.simplifiedChinese: "停止", .english: "Stop"],
        .commandCheck: [.simplifiedChinese: "语法检查", .english: "Check Syntax"],
        .commandFormat: [.simplifiedChinese: "格式化 SQL", .english: "Format SQL"],
        .commandExecutionPlan: [.simplifiedChinese: "执行计划", .english: "Execution Plan"],
        .commandFind: [.simplifiedChinese: "查找", .english: "Find"],
        .commandReplace: [.simplifiedChinese: "替换", .english: "Replace"],
        .commandGoToLine: [.simplifiedChinese: "跳到行", .english: "Go to Line"],
        .commandExportCSV: [.simplifiedChinese: "导出 CSV", .english: "Export CSV"],
        .commandExportJSON: [.simplifiedChinese: "导出 JSON", .english: "Export JSON"],
        .commandBrowseRows: [.simplifiedChinese: "浏览前若干行", .english: "Browse Rows"],
        .commandTableDDL: [.simplifiedChinese: "查看 DDL", .english: "View DDL"],
        .commandSessions: [.simplifiedChinese: "服务器会话", .english: "Server Sessions"],
        .commandLocks: [.simplifiedChinese: "锁与阻塞", .english: "Locks"],
        .commandSwitchConnection: [.simplifiedChinese: "切换连接", .english: "Switch Connection"],
        .commandAgentSQL: [.simplifiedChinese: "用自然语言生成 SQL", .english: "Generate SQL from Natural Language"],
        .commandSyntheticData: [.simplifiedChinese: "生成测试数据", .english: "Generate Test Data"],
        .commandEgressLog: [.simplifiedChinese: "外发日志", .english: "Egress Log"],
        .commandHelp: [.simplifiedChinese: "帮助与快捷键", .english: "Help & Shortcuts"],
        .paletteCategoryQuery: [.simplifiedChinese: "查询", .english: "Query"],
        .paletteCategoryResult: [.simplifiedChinese: "结果", .english: "Result"],
        .paletteCategoryObject: [.simplifiedChinese: "对象", .english: "Object"],
        .paletteCategoryServer: [.simplifiedChinese: "服务器", .english: "Server"],
        .paletteCategoryAgent: [.simplifiedChinese: "智能体", .english: "Agent"],
        .paletteCategoryNotes: [.simplifiedChinese: "笔记", .english: "Notes"],
        .paletteCategoryHelp: [.simplifiedChinese: "帮助", .english: "Help"],
        .commandPaletteCommandsGroup: [.simplifiedChinese: "命令", .english: "Commands"],
        .paletteCategoryWorkspaceFile: [.simplifiedChinese: "当前工作区的文件", .english: "Files in This Workspace"],
        .paletteWorkspaceSearching: [.simplifiedChinese: "正在检索工作区…", .english: "Searching the workspace…"],
        .paletteWorkspaceFilesTruncated: [.simplifiedChinese: "工作区文件命中已到上限，只列了前 %@ 条", .english: "Workspace file hits reached the cap — only the first %@ are listed"],
        .commandGoToLineHint: [.simplifiedChinese: "跳转到行请用 %@（面板里没有行号输入框）", .english: "Use %@ to jump to a line (the palette has no line-number field)"],
        .commandPalettePlaceholder: [.simplifiedChinese: "输入命令名…（支持首字母缩写与中文）", .english: "Type a command…(acronyms and Chinese work)"],
        .commandPaletteNoMatch: [.simplifiedChinese: "没有匹配的命令", .english: "No matching command"],
        .commandPaletteHint: [.simplifiedChinese: "↑↓ 选择 · ↩ 执行 · esc 关闭", .english: "↑↓ select · ↩ run · esc close"],
        .routineCandidatesTitle: [.simplifiedChinese: "例行候选", .english: "Routine candidates"],
        .routineCandidatesHint: [.simplifiedChinese: "从查询归档里看「你反复在做什么」。四条判据全满足才列进候选：跨天频次、跨越天数、时刻集中度、只改参数 —— 这里只给建议，不会自动建任务", .english: "What you keep doing, derived from your query archive. A candidate needs all four: frequency, day span, time-of-day concentration, and parameter-only variation. Suggestions only — nothing is scheduled automatically"],
        .routineCandidatesEmpty: [.simplifiedChinese: "还没有符合四条判据的候选。下面列出「差在哪」，比只给一个空列表有用", .english: "No candidate meets all four criteria yet — below is what is missing"],
        .routineCandidatesBlockedTitle: [.simplifiedChinese: "未达标（差在哪）", .english: "Not yet (what is missing)"],
        .routineCandidatesVeto: [.simplifiedChinese: "不再建议", .english: "Never suggest"],
        .routineCandidatesVetoed: [.simplifiedChinese: "已否决", .english: "Vetoed"],
        .routineCandidatesInsert: [.simplifiedChinese: "插入编辑器", .english: "Insert into editor"],
        .objectSearchTitle: [.simplifiedChinese: "全库对象搜索", .english: "Search objects"],
        .objectSearchPlaceholder: [.simplifiedChinese: "输入名称片段（表 / 视图 / 列 / 函数）…", .english: "Type a name fragment (table / view / column / function)…"],
        .objectSearchHint: [.simplifiedChinese: "跨 schema 匹配表 / 视图 / 列 / 函数；空输入不列结果（全库对象上万条，列前几条只会误导）", .english: "Matches tables / views / columns / functions across schemas; an empty query lists nothing (thousands of objects would only mislead)"],
        .objectSearchNoMatch: [.simplifiedChinese: "没有匹配的对象", .english: "No matching object"],
        .objectSearchTruncated: [.simplifiedChinese: "元数据已达 10,000 行上限，结果可能不完整 —— 用 schema 缩小范围再搜", .english: "Metadata hit the 10,000-row cap; results may be incomplete — narrow by schema and search again"],
        .objectSearchResultCount: [.simplifiedChinese: "在 %@ 个对象里搜到 %@ 条", .english: "Matched %@ of %@ objects"],
        .objectSearchUnsupported: [.simplifiedChinese: "%@ 方言暂不支持全库对象搜索（它吃的是 PostgreSQL 的系统目录）", .english: "Object search is not supported on %@ (it reads PostgreSQL system catalogs)"],
        .objectSearchBrowse: [.simplifiedChinese: "浏览数据", .english: "Browse data"],
        .objectSearchKindTable: [.simplifiedChinese: "表", .english: "Table"],
        .objectSearchKindView: [.simplifiedChinese: "视图", .english: "View"],
        .objectSearchKindColumn: [.simplifiedChinese: "列", .english: "Column"],
        .objectSearchKindFunction: [.simplifiedChinese: "函数", .english: "Function"],
        .objectSearchKindOther: [.simplifiedChinese: "其他", .english: "Other"],
        .rowDetailTitle: [.simplifiedChinese: "行详情", .english: "Row detail"],
        .rowDetailNoSelection: [.simplifiedChinese: "在上方结果里选中一行，这里按列顺序竖排显示全部字段", .english: "Select a row above to see every field listed vertically"],
        .rowDetailCopyValue: [.simplifiedChinese: "复制值", .english: "Copy value"],
        .paletteNeedsTreeObject: [.simplifiedChinese: "这条命令需要先选中一个表 / 视图：请在左侧对象树里点选后再试", .english: "This command needs a selected table or view — pick one in the object tree first"],
        .queryParameterTitle: [.simplifiedChinese: "填参数后执行", .english: "Fill parameters, then run"],
        .queryParameterHint: [.simplifiedChinese: "值会做类型化转义（文本自动加引号并转义单引号，数字不加引号，避免索引失效）；编辑器里的占位符不会被改写", .english: "Values are escaped by type (text is quoted and single quotes doubled; numbers stay unquoted so indexes still apply); the placeholders in the editor are left untouched"],
        .queryParameterName: [.simplifiedChinese: "参数", .english: "Parameter"],
        .queryParameterValue: [.simplifiedChinese: "值", .english: "Value"],
        .queryParameterType: [.simplifiedChinese: "类型", .english: "Type"],
        .queryParameterRun: [.simplifiedChinese: "绑定并执行", .english: "Bind and run"],
        .queryParameterMissing: [.simplifiedChinese: "还有参数没填", .english: "Some parameters are still empty"],
        .queryParameterUnused: [.simplifiedChinese: "这些参数没有在语句里用到：%@", .english: "These parameters were not used in the statement: %@"],
        .queryParameterEmpty: [.simplifiedChinese: "该语句没有参数", .english: "This statement has no parameters"],
        .syntheticTitle: [.simplifiedChinese: "生成测试数据：%@", .english: "Generate test data: %@"],
        .syntheticRows: [.simplifiedChinese: "行数", .english: "Rows"],
        .syntheticSeed: [.simplifiedChinese: "随机种子", .english: "Seed"],
        .syntheticColumns: [.simplifiedChinese: "列与生成规则", .english: "Columns and rules"],
        .syntheticPreview: [.simplifiedChinese: "预览（前几行）", .english: "Preview (first rows)"],
        .syntheticPreviewEmpty: [.simplifiedChinese: "这一次一行都没有生成 —— 上面「行数」填 0 时就是 0 行；改成正数再点「生成预览」。", .english: "This run produced no rows — a row count of 0 yields none; enter a positive count and generate again."],
        .syntheticGenerate: [.simplifiedChinese: "生成预览", .english: "Generate preview"],
        .syntheticExport: [.simplifiedChinese: "导出 INSERT 到编辑器", .english: "Export INSERT to editor"],
        .syntheticWrite: [.simplifiedChinese: "写入目标表…", .english: "Write to table…"],
        .syntheticWritePending: [.simplifiedChinese: "已提交审批：请在审批单上批准后才会写入（关掉审批单不等于批准）", .english: "Submitted for approval: nothing is written until you approve it on the sheet (closing the sheet is not approval)"],
        .syntheticWriteDenied: [.simplifiedChinese: "写入被拒绝：%@", .english: "Write refused: %@"],
        .syntheticWriteDone: [.simplifiedChinese: "写入完成：影响 %d 行", .english: "Written: %d rows affected"],
        .syntheticExported: [.simplifiedChinese: "已把 INSERT 语句放进新页签（未执行）", .english: "INSERT statements were opened in a new tab (not executed)"],
        .syntheticInsertFailed: [.simplifiedChinese: "生成 INSERT 语句失败（检查列与行数）", .english: "Could not build INSERT statements (check columns and row count)"],
        .syntheticSpecIssue: [.simplifiedChinese: "规格问题：%@", .english: "Spec issue: %@"],
        .syntheticAutoSpecNote: [.simplifiedChinese: "规则按表结构自动推断：主键用序列、非空列不给 NULL —— 生成的数据应当能直接插入", .english: "Rules are inferred from the table: primary keys use a sequence and NOT NULL columns never get NULL, so the rows should insert cleanly"],
        .syntheticOverwrite: [.simplifiedChinese: "先清空目标表（TRUNCATE）", .english: "Truncate the target table first"],
        // 列规则描述（队列 L-60）：规则名、序与量词（「字符」/「chars」、「位」/「digits」）各语言自己写。
        // **数字槽一律是 `%@`**：数字在调用点先格式化成字符串再进来 —— 模板只管语序与量词，
        // 槽位永远不会收到 `Int`（L-46 那一族「模板 `%@` 收整数 ⇒ 界面印 `(null)`」在这里不可能发生）。
        .syntheticRuleDecimal: [.simplifiedChinese: "decimal(%@…%@, %@ 位)", .english: "decimal(%@…%@, %@ digits)"],
        .syntheticRuleText: [.simplifiedChinese: "text(%@…%@ 字符)", .english: "text(%@…%@ chars)"],
        .syntheticRuleWeighted: [.simplifiedChinese: "weighted(%@ 项)", .english: "weighted(%@ entries)"],
        .syntheticRuleDateWithin: [.simplifiedChinese: "date(近 %@ 天)", .english: "date(within %@ days)"],
        .syntheticRuleTimestampWithin: [.simplifiedChinese: "timestamp(近 %@ 天)", .english: "timestamp(within %@ days)"],
        .sessionTitle: [.simplifiedChinese: "服务器会话", .english: "Server Sessions"],
        .sessionRefresh: [.simplifiedChinese: "刷新", .english: "Refresh"],
        .sessionPermissionNote: [.simplifiedChinese: "普通用户只能操作自己的会话（PostgreSQL 需同用户或 pg_signal_backend 权限）；「终止会话」会掐断整条连接，不可恢复", .english: "You can only act on your own sessions (PostgreSQL requires the same user or pg_signal_backend); terminating drops the whole connection and cannot be undone"],
        .sessionLoading: [.simplifiedChinese: "正在读取会话列表…", .english: "Loading sessions…"],
        .sessionEmpty: [.simplifiedChinese: "没有读到会话（或该数据库类型不支持读取）", .english: "No sessions were read (or this database type does not support it)"],
        .sessionCount: [.simplifiedChinese: "共 %d 个会话", .english: "%d sessions"],
        .sessionWaiting: [.simplifiedChinese: "等待中", .english: "waiting"],
        .sessionElapsed: [.simplifiedChinese: "已运行 %d 秒", .english: "running %ds"],
        .sessionCancelStatement: [.simplifiedChinese: "取消当前语句", .english: "Cancel statement"],
        .sessionCancelStatementHelp: [.simplifiedChinese: "中断这条会话上正在执行的语句，连接保留", .english: "Interrupt the running statement on this session; the connection stays"],
        .sessionTerminate: [.simplifiedChinese: "终止会话…", .english: "Terminate session…"],
        .sessionTerminateHelp: [.simplifiedChinese: "掐断整条连接（不可恢复，需确认）", .english: "Drop the whole connection (irreversible, needs confirmation)"],
        .sessionTerminateConfirmTitle: [.simplifiedChinese: "终止会话 %d？", .english: "Terminate session %d?"],
        .sessionTerminateConfirm: [.simplifiedChinese: "终止会话", .english: "Terminate"],
        .sessionTerminateConfirmMessage: [.simplifiedChinese: "用户 %@ 在库 %@ 上的连接会被立刻掐断，未提交的事务会回滚。", .english: "The connection for user %@ on database %@ will be dropped immediately; uncommitted work will roll back."],
        .sessionLoadFailed: [.simplifiedChinese: "读取会话失败：%@", .english: "Could not load sessions: %@"],
        .sessionUnsupported: [.simplifiedChinese: "该数据库类型暂不支持读取服务器会话", .english: "Reading server sessions is not supported on this database type"],
        .sessionSignalUnsupported: [.simplifiedChinese: "该数据库类型暂不支持取消 / 终止会话", .english: "Cancelling or terminating sessions is not supported on this database type"],
        .sessionSignalDenied: [.simplifiedChinese: "服务端拒绝了这次操作（会话 %d）—— 通常是权限不足：只能操作自己的会话", .english: "The server refused this operation (session %d) — usually insufficient privileges: you can only act on your own sessions"],
        .sessionOwnRefused: [.simplifiedChinese: "这是当前正在使用的会话 %d —— 终止它等于自断连接，已拒绝。要断开请直接断开这条连接", .english: "That is the session this window is using (%d) — terminating it would cut your own connection, so it was refused. Disconnect the connection instead"],
        .sessionTerminated: [.simplifiedChinese: "已终止会话 %d", .english: "Session %d terminated"],
        .sessionStatementCancelled: [.simplifiedChinese: "已取消会话 %d 上的语句", .english: "Statement on session %d cancelled"],
        .transactionModeAuto: [.simplifiedChinese: "自动提交", .english: "Auto-commit"],
        .transactionModeManual: [.simplifiedChinese: "手工事务", .english: "Manual transaction"],
        .transactionCommit: [.simplifiedChinese: "提交", .english: "Commit"],
        .transactionRollback: [.simplifiedChinese: "回滚", .english: "Roll back"],
        .transactionOpenBadge: [.simplifiedChinese: "事务进行中 · 已执行 %d 条", .english: "Transaction open · %d statements"],
        .transactionAbortedBadge: [.simplifiedChinese: "事务已失败 —— 只能回滚", .english: "Transaction failed — roll back only"],
        .transactionCommitted: [.simplifiedChinese: "事务已提交", .english: "Transaction committed"],
        .transactionRolledBack: [.simplifiedChinese: "事务已回滚", .english: "Transaction rolled back"],
        .transactionBeginFailed: [.simplifiedChinese: "事务开启失败：%@", .english: "Could not begin transaction: %@"],
        .transactionRolledBackOnLeave: [.simplifiedChinese: "连接或数据库已切换：未提交的事务已回滚", .english: "Connection or database changed: the uncommitted transaction was rolled back"],
        .transactionRefusedNotManual: [.simplifiedChinese: "当前是自动提交模式，没有事务可提交或回滚", .english: "Auto-commit is on; there is no transaction to commit or roll back"],
        .transactionRefusedNothing: [.simplifiedChinese: "没有进行中的事务", .english: "No transaction in progress"],
        .transactionRefusedAborted: [.simplifiedChinese: "事务已失败，请先回滚", .english: "The transaction failed; roll it back first"],
        .transactionRefusedOpen: [.simplifiedChinese: "有进行中的事务，请先提交或回滚，再切回自动提交", .english: "Commit or roll back the open transaction before switching back to auto-commit"],
        .transactionHelp: [.simplifiedChinese: "事务属于当前连接：同一连接下的所有页签共用它；切换连接或数据库会回滚未提交的事务", .english: "A transaction belongs to the connection: every tab on it shares it; switching connection or database rolls back uncommitted work"],

        .treeLoading: [.simplifiedChinese: "加载中…", .english: "Loading…"],
        .treeLoadingObjects: [.simplifiedChinese: "加载对象…", .english: "Loading objects…"],
        .treeLoadFailed: [.simplifiedChinese: "对象加载失败", .english: "Failed to Load Objects"],
        .treeEmpty: [.simplifiedChinese: "没有可显示的对象", .english: "No objects to display"],
        .treeRefreshHelp: [.simplifiedChinese: "刷新对象树", .english: "Refresh object tree"],
        .treeEmptyServer: [.simplifiedChinese: "当前用户没有可访问的数据库", .english: "No accessible databases for the current user"],
        .treeEmptyDatabase: [.simplifiedChinese: "该数据库下暂无 schema", .english: "No schemas in this database"],
        .treeEmptyDatabaseGBase: [.simplifiedChinese: "该数据库下暂无表 / 视图", .english: "No tables/views in this database"],
        .treeEmptyDatabaseUnknown: [.simplifiedChinese: "该数据库下暂无对象", .english: "Nothing to show in this database"],
        .treeEmptySchema: [.simplifiedChinese: "该 schema 下暂无表 / 视图", .english: "No tables/views in this schema"],
        .treeEmptyTable: [.simplifiedChinese: "没有列信息", .english: "No column information"],
        .treeEmptyGeneric: [.simplifiedChinese: "暂无子对象", .english: "No child objects"],
        .treeGroupByType: [.simplifiedChinese: "按类型分组", .english: "Group by type"],
        .treeGroupHierarchy: [.simplifiedChinese: "层级视图", .english: "Hierarchy"],
        .treeGroupTable: [.simplifiedChinese: "表", .english: "Tables"],
        .treeGroupView: [.simplifiedChinese: "视图", .english: "Views"],
        .treeGroupSequence: [.simplifiedChinese: "序列", .english: "Sequences"],
        .treeGroupFunction: [.simplifiedChinese: "函数", .english: "Functions"],
        .treeGroupOther: [.simplifiedChinese: "其他", .english: "Other"],
        .objectTreeMenuDatabaseProperties: [.simplifiedChinese: "库属性…", .english: "Database properties…"],
        .objectTreeMenuDropDatabase: [.simplifiedChinese: "删除数据库…", .english: "Drop database…"],
        .objectTreeMenuPrivileges: [.simplifiedChinese: "权限…", .english: "Privileges…"],
        .objectTreeMenuLocks: [.simplifiedChinese: "锁与阻塞…", .english: "Locks & blocking…"],
        .dbPropsTitle: [.simplifiedChinese: "库属性", .english: "Database properties"],
        .dbPropsOwner: [.simplifiedChinese: "属主（留空不修改）", .english: "Owner (blank = unchanged)"],
        .dbPropsConnectionLimit: [.simplifiedChinese: "连接数上限（-1 不限，留空不修改）", .english: "Connection limit (-1 unlimited, blank = unchanged)"],
        .dbPropsAllowConnections: [.simplifiedChinese: "允许连接", .english: "Allow connections"],
        .dbPropsUnchanged: [.simplifiedChinese: "不修改", .english: "Unchanged"],
        .dbPropsAllow: [.simplifiedChinese: "允许", .english: "Allow"],
        .dbPropsDeny: [.simplifiedChinese: "禁止", .english: "Deny"],
        .dbPropsParameter: [.simplifiedChinese: "库级参数", .english: "Database parameter"],
        .dbPropsParameterName: [.simplifiedChinese: "参数名（如 search_path）", .english: "Name (e.g. search_path)"],
        .dbPropsParameterValue: [.simplifiedChinese: "参数值", .english: "Value"],
        .dbPropsPreview: [.simplifiedChinese: "将执行的语句", .english: "Statements to run"],
        .dbPropsEmpty: [.simplifiedChinese: "尚未填写任何改动。", .english: "No changes entered yet."],
        .dbPropsInvalid: [.simplifiedChinese: "填写内容不合法，已阻止生成语句。", .english: "Invalid input; no statement was generated."],
        .dbPropsApply: [.simplifiedChinese: "执行", .english: "Apply"],
        .dbPropsSucceeded: [.simplifiedChinese: "已更新数据库 %@ 的属性。", .english: "Updated properties of %@."],
        .dbPropsFailed: [.simplifiedChinese: "改库属性失败：%@", .english: "Altering database failed: %@"],
        .dbPropsUnsupported: [.simplifiedChinese: "当前方言不支持改库属性（仅 PostgreSQL）。", .english: "Altering database properties is not supported for this dialect (PostgreSQL only)."],
        .dropDbTitle: [.simplifiedChinese: "删除数据库", .english: "Drop database"],
        .dropDbWarning: [.simplifiedChinese: "删除不可回滚，库内全部对象都会丢失。", .english: "This cannot be undone; every object in the database will be lost."],
        .dropDbTypeToConfirm: [.simplifiedChinese: "请输入数据库名 %@ 以确认", .english: "Type %@ to confirm"],
        .dropDbConfirm: [.simplifiedChinese: "删除", .english: "Drop"],
        .dropDbSucceeded: [.simplifiedChinese: "已删除数据库 %@。", .english: "Dropped database %@."],
        .dropDbFailed: [.simplifiedChinese: "删除数据库失败：%@", .english: "Dropping database failed: %@"],
        .dropDbActiveConnections: [.simplifiedChinese: "该库仍有其他会话连接，服务端拒绝了删除。请先断开这些连接再试。", .english: "Other sessions are still connected; the server refused. Disconnect them first."],
        .dropDbCurrentDatabase: [.simplifiedChinese: "不能删除当前连接的数据库。请先切换到其他数据库。", .english: "You cannot drop the database you are connected to. Switch to another database first."],
        .dropDbNotExist: [.simplifiedChinese: "该数据库不存在（可能已被删除）。", .english: "That database does not exist (it may already be dropped)."],
        .dropDbNoPrivilege: [.simplifiedChinese: "当前账号权限不足：删除数据库需要属主或超级用户权限。", .english: "Insufficient privilege: dropping a database requires ownership or superuser."],
        .privilegeTitle: [.simplifiedChinese: "权限", .english: "Privileges"],
        .privilegeRole: [.simplifiedChinese: "角色", .english: "Role"],
        .privilegeLoad: [.simplifiedChinese: "查询", .english: "Load"],
        .privilegeEmpty: [.simplifiedChinese: "该角色在当前库上没有已授权限。", .english: "No privileges found for this role."],
        .privilegeUnsupported: [.simplifiedChinese: "当前方言不支持对象权限查询。", .english: "Object privilege query is not supported for this dialect."],
        .privilegeInvalidRole: [.simplifiedChinese: "角色名不合法。", .english: "Invalid role name."],
        .privilegeColumnObject: [.simplifiedChinese: "对象", .english: "Object"],
        .privilegeColumnGrantee: [.simplifiedChinese: "角色", .english: "Grantee"],
        .privilegeColumnPrivilege: [.simplifiedChinese: "权限", .english: "Privilege"],
        .privilegeColumnGrantOption: [.simplifiedChinese: "可转授", .english: "Grantable"],
        .privilegeGrantSection: [.simplifiedChinese: "授予 / 回收（执行前先预览）", .english: "Grant / revoke (preview before running)"],
        .privilegeObjectKind: [.simplifiedChinese: "对象类别", .english: "Object kind"],
        .privilegeObjectName: [.simplifiedChinese: "对象名", .english: "Object name"],
        .privilegeSchema: [.simplifiedChinese: "schema（可留空）", .english: "Schema (optional)"],
        .privilegePrivileges: [.simplifiedChinese: "权限（逗号分隔；ALL 不可与其他混用）", .english: "Privileges (comma separated; ALL cannot be mixed)"],
        .privilegeGrantee: [.simplifiedChinese: "被授权角色（PUBLIC 表示所有角色）", .english: "Grantee (PUBLIC means everyone)"],
        .privilegeWithGrantOption: [.simplifiedChinese: "含 WITH GRANT OPTION", .english: "With grant option"],
        .privilegePreview: [.simplifiedChinese: "将执行的语句", .english: "Statement to run"],
        .privilegeInvalid: [.simplifiedChinese: "输入不合法，无法生成语句。", .english: "Invalid input; no statement could be generated."],
        .privilegeGrant: [.simplifiedChinese: "授予", .english: "Grant"],
        .privilegeRevoke: [.simplifiedChinese: "回收", .english: "Revoke"],
        .privilegeSucceeded: [.simplifiedChinese: "已执行权限变更。", .english: "Privilege change applied."],
        .privilegeFailed: [.simplifiedChinese: "权限变更失败：%@", .english: "Privilege change failed: %@"],
        .lockTitle: [.simplifiedChinese: "锁与阻塞", .english: "Locks & blocking"],
        .lockRefresh: [.simplifiedChinese: "刷新", .english: "Refresh"],
        .lockEmpty: [.simplifiedChinese: "当前没有检测到锁等待。", .english: "No lock waits detected."],
        .lockUnsupported: [.simplifiedChinese: "当前方言不支持锁与阻塞链查询。", .english: "Lock/blocking query is not supported for this dialect."],
        .lockPermissionHint: [.simplifiedChinese: "非超级用户且不在 pg_monitor 角色时，其他会话的语句文本不可见。", .english: "Without superuser or pg_monitor, other sessions' query text is not visible."],
        .lockColumnPid: [.simplifiedChinese: "被阻塞 pid", .english: "Blocked pid"],
        .lockColumnBlockedBy: [.simplifiedChinese: "阻塞者 pid", .english: "Blocking pid"],
        .lockColumnUser: [.simplifiedChinese: "用户", .english: "User"],
        .lockColumnDatabase: [.simplifiedChinese: "数据库", .english: "Database"],
        .lockColumnLock: [.simplifiedChinese: "锁", .english: "Lock"],
        .lockColumnWaiting: [.simplifiedChinese: "已等待", .english: "Waiting"],
        .lockGranted: [.simplifiedChinese: "已授予", .english: "Granted"],
        .lockWaitingState: [.simplifiedChinese: "等待中", .english: "Waiting"],
        .lockShowBlocker: [.simplifiedChinese: "定位阻塞者", .english: "Locate blocker"],
        .lockFailed: [.simplifiedChinese: "锁查询失败：%@", .english: "Lock query failed: %@"],
        .commonClose: [.simplifiedChinese: "关闭", .english: "Close"],
        .menuAgent: [.simplifiedChinese: "智能体", .english: "AI Agent"],
        .menuAgentSettings: [.simplifiedChinese: "智能体设置…", .english: "AI Agent Settings…"],
        .agentSettingsTitle: [.simplifiedChinese: "智能体设置", .english: "Agent settings"],
        .agentEnabled: [.simplifiedChinese: "启用智能体", .english: "Enable agent"],
        .agentEnabledHint: [.simplifiedChinese: "关闭时不会向任何模型服务发送数据。", .english: "When off, nothing is sent to any model service."],
        .agentEndpoint: [.simplifiedChinese: "模型服务端点（OpenAI 兼容）", .english: "Model endpoint (OpenAI-compatible)"],
        .agentEndpointPlaceholder: [.simplifiedChinese: "http://127.0.0.1:11434/v1", .english: "https://api.example.com/v1"],
        .agentEndpointVerdictLocal: [.simplifiedChinese: "本地端点（免 API Key）· %@", .english: "Local endpoint (no API key) · %@"],
        .agentEndpointVerdictRemote: [.simplifiedChinese: "远端端点（需 API Key）· %@", .english: "Remote endpoint (API key required) · %@"],
        .agentEndpointVerdictUnusable: [.simplifiedChinese: "端点不可用：%@", .english: "Endpoint unusable: %@"],
        .agentEndpointProblemEmpty: [.simplifiedChinese: "还没填端点。", .english: "No endpoint yet."],
        .agentEndpointProblemMissingScheme: [.simplifiedChinese: "缺少协议头：端点要以 http:// 或 https:// 开头。", .english: "Missing scheme: the endpoint must start with http:// or https://."],
        .agentEndpointProblemUnsupportedScheme: [.simplifiedChinese: "只支持 http 与 https（当前是 %@）。", .english: "Only http and https are supported (got %@)."],
        .agentEndpointProblemMissingHost: [.simplifiedChinese: "缺少主机名，例如 http://127.0.0.1:11434/v1。", .english: "Missing host name, e.g. http://127.0.0.1:11434/v1."],
        .agentEndpointProblemMalformed: [.simplifiedChinese: "这个地址解析不了，请检查空格等非法字符。", .english: "This address cannot be parsed; check for spaces or other illegal characters."],
        .agentModel: [.simplifiedChinese: "模型名", .english: "Model"],
        .agentModelPlaceholder: [.simplifiedChinese: "qwen2.5:7b", .english: "gpt-4o-mini"],
        .agentTimeout: [.simplifiedChinese: "超时（秒）", .english: "Timeout (seconds)"],
        .agentScopeSection: [.simplifiedChinese: "授权粒度", .english: "Approval granularity"],
        .agentScopeTaskScope: [.simplifiedChinese: "任务范围内自动放行（少问）", .english: "Auto-approve within the task (fewer prompts)"],
        .agentScopeAskEach: [.simplifiedChinese: "每个动作都问我", .english: "Ask me for every action"],
        .agentScopeFootnote: [.simplifiedChinese: "自动放行只覆盖工作区内的写与命令；受保护路径（.git / .secrets / 灵魂文件等）、超上限、以及任何伤害性动作仍然会停下来问你。每次自动放行都留痕可查。", .english: "Auto-approval covers writes and commands inside the workspace only. Protected paths (.git / .secrets / soul files), over-limit, and anything harmful still stop and ask. Every auto-approval is recorded."],
        .agentQuotaSection: [.simplifiedChinese: "配额（留空表示不限）", .english: "Quota (blank means unlimited)"],
        .agentMaxRequests: [.simplifiedChinese: "单次会话调用次数上限", .english: "Max requests per session"],
        .agentMaxOutputTokens: [.simplifiedChinese: "单次输出 token 上限", .english: "Max output tokens per request"],
        .agentMaxTotalTokens: [.simplifiedChinese: "累计 token 上限", .english: "Max total tokens"],
        .agentQuotaUsage: [.simplifiedChinese: "已用 %d 次调用 · %d token（跨重启累计，重置前不清零）", .english: "Used %d calls · %d tokens (kept across restarts until reset)"],
        .agentQuotaUsageDegraded: [.simplifiedChinese: "用量账本读不出来，已按 0 计 —— 上面这两个数现在不可信。", .english: "The usage ledger could not be read and is counted as 0 — the two numbers above are not reliable."],
        .agentQuotaReset: [.simplifiedChinese: "重置用量", .english: "Reset usage"],
        .agentQuotaResetDone: [.simplifiedChinese: "用量已清零（下一次调用从 0 起算）。", .english: "Usage reset — the next call starts from zero."],
        .agentAPIKey: [.simplifiedChinese: "API Key", .english: "API Key"],
        .agentProfileSection: [.simplifiedChinese: "模型档位（多端点）", .english: "Model profiles (multiple endpoints)"],
        .agentProfileAdd: [.simplifiedChinese: "新增档", .english: "Add profile"],
        .agentProfileDelete: [.simplifiedChinese: "删除此档", .english: "Delete profile"],
        .agentProfileLastOne: [.simplifiedChinese: "至少要留一档，删不了最后一档", .english: "At least one profile is required"],
        .agentProfileName: [.simplifiedChinese: "档名", .english: "Profile name"],
        .agentProfileNameEmpty: [.simplifiedChinese: "档名不能为空", .english: "The profile name cannot be empty"],
        .agentProfileDuplicate: [.simplifiedChinese: "复制此档", .english: "Duplicate profile"],
        .agentProfileTest: [.simplifiedChinese: "测试此档", .english: "Test this profile"],
        .agentProfileLimitReached: [.simplifiedChinese: "最多 %d 档，已经到上限了", .english: "At most %d profiles"],
        .agentProfileDeletedFellBack: [.simplifiedChinese: "已删除这一档，当前档回落到「%@」", .english: "Profile deleted; switched to \"%@\""],
        .agentProfileKeyHint: [.simplifiedChinese: "每档一把密钥（各自一条钥匙串条目，互不覆盖）", .english: "One key per profile (each in its own Keychain item)"],
        .agentProfileOperationFailed: [.simplifiedChinese: "这一档的操作没成功（面板没拿到错误原文）", .english: "The profile operation did not go through (no error text available)"],
        .agentConnectionSuccess: [.simplifiedChinese: "连接成功：%@ · %d 毫秒", .english: "Connected: %@ · %d ms"],
        .agentConnectionUnauthorized: [.simplifiedChinese: "端点拒绝了凭据（HTTP %d）：这一档的 API Key 不对，或这把 Key 没有该模型的权限", .english: "The endpoint rejected the credentials (HTTP %d): this profile's API key is wrong or lacks access to the model"],
        .agentConnectionTimeout: [.simplifiedChinese: "超时：%d 秒内没有响应（端点、网络或代理）", .english: "Timed out: no response within %d seconds (endpoint, network or proxy)"],
        .agentConnectionUnexpected: [.simplifiedChinese: "端点有响应，但不是模型结果（HTTP %@）：%@", .english: "The endpoint answered but not with a model result (HTTP %@): %@"],
        .agentConnectionNotAttempted: [.simplifiedChinese: "没有发出请求：%@", .english: "No request was sent: %@"],
        .agentConnectionProbeSystemPrompt: [.simplifiedChinese: "这是一次连接测试。", .english: "This is a connectivity check."],
        .agentConnectionProbeUserPrompt: [.simplifiedChinese: "回复两个字：收到。", .english: "Reply with one word: ok."],
        .agentModelListFetch: [.simplifiedChinese: "从端点拉取模型", .english: "Fetch models from endpoint"],
        .agentModelListFetched: [.simplifiedChinese: "拉到 %d 个模型", .english: "Fetched %d model(s)"],
        .agentModelListUnavailable: [.simplifiedChinese: "拉不到模型清单（%@）—— 可以直接手填模型名", .english: "Could not fetch the model list (%@) — type the model name instead"],
        .agentModelListMalformed: [.simplifiedChinese: "端点返回的不是模型清单（没有 id 列表）", .english: "The endpoint did not return a model list (no id entries)"],
        .agentAPIKeyConfigured: [.simplifiedChinese: "已配置（存于系统钥匙串，不写入配置文件）", .english: "Configured (kept in Keychain, never in the config file)"],
        .agentAPIKeyMissing: [.simplifiedChinese: "未配置。远端端点需要 API Key；本地端点不需要。", .english: "Not configured. Remote endpoints need one; local endpoints do not."],
        .agentAPIKeyClear: [.simplifiedChinese: "清除已保存的 Key", .english: "Clear saved key"],
        .agentIMSection: [.simplifiedChinese: "IM 通道（QQ）", .english: "IM channel (QQ)"],
        .agentIMAppID: [.simplifiedChinese: "AppID（明文，可读）", .english: "AppID (not a secret)"],
        .agentIMSecret: [.simplifiedChinese: "App Secret（只进系统钥匙串）", .english: "App Secret (Keychain only)"],
        .agentIMSecretConfigured: [.simplifiedChinese: "已配置：长度 %d · 尾 %@", .english: "Configured: length %d · ending %@"],
        .agentIMSecretMissing: [.simplifiedChinese: "未配置密钥", .english: "No secret configured"],
        .agentIMSecretKeepHint: [.simplifiedChinese: "留空 = 不改动已存的 Secret", .english: "Leave blank to keep the stored secret"],
        .agentIMClear: [.simplifiedChinese: "清除通道凭据", .english: "Clear channel credentials"],
        .agentIMSave: [.simplifiedChinese: "保存凭据", .english: "Save credentials"],
        .agentIMAppIDEmpty: [.simplifiedChinese: "AppID 不能为空", .english: "AppID cannot be empty"],
        .agentIMAppIDNotNumeric: [.simplifiedChinese: "AppID 必须是纯数字（是不是把 Secret 粘进来了？）", .english: "AppID must be all digits (did the secret get pasted here?)"],
        .agentIMAppIDTooLong: [.simplifiedChinese: "AppID 过长（上限 64 位）", .english: "AppID is too long (64 characters max)"],
        .agentIMSecretEmpty: [.simplifiedChinese: "App Secret 不能为空", .english: "App Secret cannot be empty"],
        .agentIMSecretHasWhitespace: [.simplifiedChinese: "App Secret 里不能有空格或换行（粘贴时带进来的？）", .english: "App Secret cannot contain spaces or line breaks (pasted by accident?)"],
        .agentIMSaved: [.simplifiedChinese: "通道凭据已写入系统钥匙串", .english: "Channel credentials saved to Keychain"],
        .agentIMCleared: [.simplifiedChinese: "通道凭据已清除", .english: "Channel credentials cleared"],
        .agentIMRelayURLMalformed: [.simplifiedChinese: "自建中继地址写法认不出（示例：wss://host/path）", .english: "The relay address is not a valid URL (e.g. wss://host/path)"],
        .agentIMRelayURLNotWebSocket: [.simplifiedChinese: "自建中继地址要用 ws:// 或 wss://（写 http(s) 连的是另一条会话）", .english: "The relay address must use ws:// or wss:// (http(s) opens a different kind of session)"],
        .agentIMRelayURLMissingHost: [.simplifiedChinese: "自建中继地址缺主机名", .english: "The relay address has no host"],
        .agentIMRelayURLHasWhitespace: [.simplifiedChinese: "自建中继地址里不能有空格或换行（粘贴时带进来的？）", .english: "The relay address cannot contain spaces or line breaks (pasted by accident?)"],
        .agentIMFieldRelayURL: [.simplifiedChinese: "自建中继地址（可留空）", .english: "Relay address (may stay empty)"],
        .agentIMTokenPreview: [.simplifiedChinese: "已取到 token（尾 %@，只在内存里）", .english: "Token acquired (ending %@, memory only)"],
        .agentIMFieldEnvironment: [.simplifiedChinese: "环境", .english: "Environment"],
        .agentIMFieldAppID: [.simplifiedChinese: "AppID", .english: "AppID"],
        .agentIMFieldSecret: [.simplifiedChinese: "App Secret", .english: "App Secret"],
        .agentIMEnvironmentNone: [.simplifiedChinese: "请选择（正式 / 沙箱）", .english: "Choose one (production / sandbox)"],
        .agentIMEnvironmentProduction: [.simplifiedChinese: "正式（api.sgroup.qq.com）", .english: "Production (api.sgroup.qq.com)"],
        .agentIMEnvironmentSandbox: [.simplifiedChinese: "沙箱（sandbox.api.sgroup.qq.com）", .english: "Sandbox (sandbox.api.sgroup.qq.com)"],
        .agentIMEnvironmentHint: [.simplifiedChinese: "选哪个环境的机器人，就连哪个网关。地址不用填：程序拿 AppID 与 Secret 换 token、再问官方要网关地址。", .english: "Whichever environment the bot belongs to is the gateway used. No address to type: the app exchanges AppID and secret for a token and asks QQ for the gateway."],
        .agentIMRelayAdvanced: [.simplifiedChinese: "高级：自建中继地址", .english: "Advanced: self-hosted relay address"],
        .agentIMRelayHint: [.simplifiedChinese: "留空 = 走官方（推荐）。填了就连你给的中继，不去问官方网关。", .english: "Leave empty to use the official gateway (recommended). If filled, that relay is used and QQ is not asked."],
        .agentIMOpenPlatform: [.simplifiedChinese: "去 QQ 开放平台创建 / 绑定机器人", .english: "Open the QQ bot platform to create or bind a bot"],
        .agentIMOpenPlatformHint: [.simplifiedChinese: "AppID 与 App Secret 在开放平台那个机器人的「开发设置」里；上面那条扫码是腾讯官方连接器直接返回这两个值，不必手抄。", .english: "AppID and App Secret live under the bot's development settings on the platform. The scan button above returns both directly through Tencent's official connector, so there is nothing to copy by hand."],
        .agentIMSandboxHint: [.simplifiedChinese: "沙箱环境要先把机器人拉进沙箱群 / 沙箱用户列表，否则一条消息都收不到。", .english: "In the sandbox, add the bot to the sandbox group or user list first; otherwise no message will arrive."],
        .agentIMQQEnvironmentMissing: [.simplifiedChinese: "还没选环境（正式 / 沙箱）：地址按环境取，不选就不知道连哪个网关", .english: "No environment chosen (production / sandbox): the gateway address depends on it"],
        .agentIMQQAppIDMissing: [.simplifiedChinese: "还不能取 token：先填 AppID", .english: "Cannot fetch a token yet: fill in the AppID first"],
        .agentIMQQSecretMissing: [.simplifiedChinese: "还不能取 token：先填 App Secret", .english: "Cannot fetch a token yet: fill in the App Secret first"],
        .agentIMQQNetworkFailed: [.simplifiedChinese: "连不上 QQ 的接口（网络 / 代理 / 防火墙）：这一档不是凭据错", .english: "Cannot reach the QQ endpoint (network, proxy or firewall): this is not a credential problem"],
        .agentIMQQResponseNotJSON: [.simplifiedChinese: "QQ 的接口回的不是 JSON（多半被代理或门户页拦了），取不到 token", .english: "The QQ endpoint did not answer with JSON (likely intercepted by a proxy or portal page), so no token"],
        .agentIMQQCredentialsRejected: [.simplifiedChinese: "AppID 或 App Secret 不对（401）：去开放平台核对那个机器人的开发设置", .english: "The AppID or App Secret was rejected (401): check that bot's development settings on the platform"],
        .agentIMQQPermissionDenied: [.simplifiedChinese: "凭据是对的，但这个机器人没有这项权限（403）：在开放平台开消息权限，或把机器人拉进群里", .english: "The credentials work but this bot lacks the permission (403): enable messaging on the platform, or add the bot to the group"],
        .agentIMQQRateLimited: [.simplifiedChinese: "被 QQ 限流了（429）：等一会儿再试（本程序会自己按退避重试）", .english: "Rate limited by QQ (429): wait a moment (the app backs off and retries by itself)"],
        .agentIMQQServerFailed: [.simplifiedChinese: "QQ 侧服务出错（5xx）：不是你这边的配置问题", .english: "The QQ side failed (5xx): not a configuration problem on your side"],
        .agentIMQQTokenMissing: [.simplifiedChinese: "接口通了但没给 token（响应里没有 access_token）：口径可能变了，把这条报上来", .english: "The endpoint answered but returned no token (no access_token field): the contract may have changed, please report it"],
        .agentIMQQRejected: [.simplifiedChinese: "QQ 拒了这次请求：HTTP %d（码 %@）", .english: "QQ rejected the request: HTTP %d (code %@)"],
        .agentIMQQGatewayDiscovered: [.simplifiedChinese: "网关地址由程序取到：%@", .english: "Gateway address fetched by the app: %@"],
        .agentIMQQGatewayFallback: [.simplifiedChinese: "取网关地址失败（%@），改用固定地址：%@", .english: "Could not fetch the gateway address (%@); using the fixed one: %@"],
        .agentIMQQGatewayRelay: [.simplifiedChinese: "走自建中继：%@", .english: "Using the self-hosted relay: %@"],
        .agentIMStatusUnconfigured: [.simplifiedChinese: "未配置：还缺 %@", .english: "Not configured; still missing: %@"],
        .agentIMStatusReady: [.simplifiedChinese: "未连接（配置已齐，先点「测试连接」确认网关可达）", .english: "Not connected (configuration is complete; run Test connection first)"],
        .agentIMStatusConnecting: [.simplifiedChinese: "正在连接（第 %d 次尝试）", .english: "Connecting (attempt %d)"],
        .agentIMStatusOnline: [.simplifiedChinese: "已连接（第 %d 次尝试就成）", .english: "Connected (succeeded on attempt %d)"],
        .agentIMStatusWaiting: [.simplifiedChinese: "未连通：%@；%d 秒后重试", .english: "Not connected: %@; retrying in %d s"],
        .agentIMStatusStopped: [.simplifiedChinese: "已断开：%@", .english: "Disconnected: %@"],
        .agentIMReasonConnectFailed: [.simplifiedChinese: "网关连不上（地址 / 端口 / 网络 / 代理）", .english: "Cannot reach the gateway (address, port, network or proxy)"],
        .agentIMReasonReceiveFailed: [.simplifiedChinese: "连接被对端断开", .english: "The peer closed the connection"],
        .agentIMReasonHeartbeatLost: [.simplifiedChinese: "心跳超时（对端不应答 ping）", .english: "Heartbeat timed out (the peer stopped answering pings)"],
        .agentIMReasonSendFailed: [.simplifiedChinese: "发送失败", .english: "Sending failed"],
        .agentIMReasonStopped: [.simplifiedChinese: "已停止", .english: "Stopped"],
        .agentIMReasonReceiveDisabled: [.simplifiedChinese: "已关闭「接收任务」", .english: "Receive tasks is off"],
        .agentIMReasonSettingsChanged: [.simplifiedChinese: "环境或中继地址改了：按新配置重连", .english: "Environment or relay address changed: reconnect with the new settings"],
        .agentIMReasonUnknown: [.simplifiedChinese: "原因码 %@", .english: "Reason code %@"],
        .agentIMTestReachable: [.simplifiedChinese: "网关已应答（收到一帧）：地址与凭据这一层是通的", .english: "The gateway answered (one frame received): the address and credentials work at this layer"],
        .agentIMTestOpenFailed: [.simplifiedChinese: "连不上网关：检查地址 / 端口 / 代理，以及网关是否要求先握手", .english: "Cannot reach the gateway: check address, port, proxy, and whether it needs a handshake first"],
        .agentIMTestSendFailed: [.simplifiedChinese: "连上了但发不出帧：对端可能在握手阶段就拒了", .english: "Connected but could not send: the peer may reject during the handshake"],
        .agentIMTestNoResponse: [.simplifiedChinese: "连上了但 %d 秒内没有应答：可能是握手 / op 码口径不对，或 AppID 不被接受", .english: "Connected but no answer within %d s: the handshake or op codes may be wrong, or the AppID is not accepted"],
        .agentIMTestNotReady: [.simplifiedChinese: "还不能测：先补齐 %@", .english: "Not testable yet; fill in: %@"],
        .agentIMConnect: [.simplifiedChinese: "连接", .english: "Connect"],
        .agentIMDisconnect: [.simplifiedChinese: "断开", .english: "Disconnect"],
        .agentIMTest: [.simplifiedChinese: "测试连接", .english: "Test connection"],
        .agentIMReceiveTasks: [.simplifiedChinese: "接收任务（在聊天里发一句话派活）", .english: "Receive tasks (send a message in chat to assign work)"],
        .agentIMReceiveTasksHint: [.simplifiedChinese: "关掉即断开：聊天里的任务不再进来，已排队的结果留在队列里，重开再补发。", .english: "Turning this off disconnects: chat tasks stop arriving. Queued results stay queued and are resent when you turn it back on."],
        .agentIMInboundReceived: [.simplifiedChinese: "已收到 %d 条任务", .english: "%d task(s) received"],
        .agentIMInboundReplied: [.simplifiedChinese: "已推回 %d 条结论", .english: "%d result(s) sent back"],
        .agentIMReplyAwaitingApproval: [.simplifiedChinese: "任务已停下，等你在桌面那台机器上批准（IM 不放宽审批）。批准之后结论会推到这条聊天里。", .english: "The task stopped and waits for your approval on the desktop (IM does not loosen approvals). Once approved, the result comes back to this chat."],
        .agentIMReplyNoText: [.simplifiedChinese: "这一轮跑完了，但它没落一句结论：工具都执行了、最后却回了个空（中途的过程在桌面面板上）。再发一次多半会好；老这样我就要查模型的空跳了。", .english: "This run finished but never wrote a conclusion: the tools ran, the last hop came back empty (the steps are on the desktop pane). Sending it again usually works; if it keeps happening I need to look at the model's empty hops."],
        .agentIMReplyUnavailable: [.simplifiedChinese: "这次没跑起来：%@。没有结论可报。", .english: "Could not start this run: %@. No result to report."],
        .agentIMReplyTruncated: [.simplifiedChinese: "（结论太长，这里只发前一段；完整内容在桌面那一条会话里）", .english: "(The result is long, so only the first part is sent here. The full text is in that session on the desktop.)"],
        .agentIMReplyTaskFailed: [.simplifiedChinese: "这次跑到一半失败了（技术原因已写进桌面日志 startup.log 与 agent-audit.jsonl）。没有结论可报。", .english: "This run failed partway through (the technical reason is in the desktop logs: startup.log and agent-audit.jsonl). There is no result to report."],
        .agentIMAttachmentReceipt: [.simplifiedChinese: "收到 %lld 个附件：%@（已存到本机会话目录，可以直接让我处理）", .english: "Got %lld attachment(s): %@ (saved next to this session; ask me to work on them)"],
        .agentIMAttachmentMissing: [.simplifiedChinese: "（没取到）", .english: "(not fetched)"],
        .agentIMCommandStopped: [.simplifiedChinese: "已经掐掉当前这一跑（待批的单子还在，审批没有因为这条命令放宽）。", .english: "Stopped the current run (pending approvals are untouched; this command does not relax approvals)."],
        .agentIMCommandNotRunning: [.simplifiedChinese: "现在没有在跑的一轮，不用掐。", .english: "Nothing is running right now, so there is nothing to stop."],
        .agentIMCommandStatus: [.simplifiedChinese: "现在：%@", .english: "Status: %@"],
        .agentIMStatusRunning: [.simplifiedChinese: "正在跑一轮（进度在桌面面板）", .english: "running a turn (progress is on the desktop panel)"],
        .agentIMStatusIdle: [.simplifiedChinese: "空闲", .english: "idle"],
        .agentIMCommandUnknown: [.simplifiedChinese: "没有这个命令：%@。可用：/stop（掐掉当前这一跑）、/status（报当前状态）。", .english: "Unknown command: %@. Available: /stop (stop the current run), /status (report current state)."],
        .agentIMMediaLinkNotAllowed: [.simplifiedChinese: "只发本机文件：链接不代下载（要发的话先把文件存到本机）。", .english: "Only local files: links are not downloaded for you (save the file locally first)."],
        .agentIMMediaUnreadable: [.simplifiedChinese: "这个文件读不到（路径不对、不是文件，或没有权限）。", .english: "That file cannot be read (bad path, not a file, or no permission)."],
        .agentIMFailureQuota: [.simplifiedChinese: "今天的消息配额用完了 —— 这一条发不出去，重试也没用，明天或换通道再说。", .english: "Daily message quota is used up — this one cannot be sent today; retrying will not help."],
        .agentIMFailureTransient: [.simplifiedChinese: "平台那边瞬时失败，已经重试过一次；再不行就等一小会儿。", .english: "Transient failure on the platform side; retried once already."],
        .agentIMFailureNetwork: [.simplifiedChinese: "本机连不上平台（网络 / 代理 / 掉线），要先重连再发。", .english: "Cannot reach the platform (network / proxy / offline); reconnect before retrying."],
        .agentIMButtonApprove: [.simplifiedChinese: "批准", .english: "Approve"],
        .agentIMApprovalRequest: [
            .simplifiedChinese: "有一条命令在等确认：%@\n码 %@\n回「批准 %@」或点下面的按钮（15 分钟内有效）。",
            .english: "A command is waiting for approval: %@\nCode %@\nReply \"approve %@\" or tap a button below (valid 15 min)."
        ],
        .agentIMButtonReject: [.simplifiedChinese: "拒绝", .english: "Reject"],
        .agentIMAck: [.simplifiedChinese: "收到，正在处理（可能要几分钟）。跑到关键节点或需要你在桌面上点一下时我才说话，跑完发结论。", .english: "Got it — working on it (this may take a few minutes). I'll only speak up at key moments or when something needs your click on the desktop, then send the result."],
        .agentIMProgressThinking: [.simplifiedChinese: "第 %lld 步 · 在等模型出话 · 已跑 %@（还在跑）", .english: "Step %lld · waiting for the model · %@ in (still running)"],
        .agentIMProgressTool: [.simplifiedChinese: "第 %lld 步 · 正在 %@ · 已跑 %@（还在跑）", .english: "Step %lld · running %@ · %@ in (still running)"],
        .agentIMReplyStillRunning: [.simplifiedChinese: "这一轮已经跑了 %@ 还没收尾，还在继续跑（进度我会接着报）。有结论我再发一条；急的话可以在桌面点停止。", .english: "This turn has been running for %@ and is still going (I will keep reporting progress). I will send the result when it lands; you can stop it on the desktop if you need to."],
        .agentIMReasonBusy: [.simplifiedChinese: "上一轮还在跑（它的结论跑完会补一条）", .english: "the previous run is still going (its result will be sent when it finishes)"],
        .agentIMReasonNoWorkspace: [.simplifiedChinese: "没有打开工作区", .english: "no workspace is open"],
        .agentIMReasonNoAnswer: [.simplifiedChinese: "这一轮没有产出结论", .english: "this run produced no answer"],
        .agentIMReasonNoRunner: [.simplifiedChinese: "对话循环没有接上", .english: "the conversation loop is not wired"],
        .agentIMReasonNotStarted: [.simplifiedChinese: "这一轮没能开跑（本地拦下：端点没配 / 同一句刚问过 / 日配额用完 —— 面板上那句话写着是哪一种）", .english: "this run never started (blocked locally: endpoint not configured, the same question was just asked, or the daily quota is used up — the desktop pane says which)"],
        .agentIMReasonNoText: [.simplifiedChinese: "这一轮跑完了，但没有可读的正文（过程与步骤在桌面面板上）", .english: "this run finished but produced no readable text (the steps are on the desktop pane)"],
        .agentIMLateNoText: [.simplifiedChinese: "这一轮跑完了（%lld 步），但没有可读正文 —— 每一步都在桌面面板上（最后一步：%@）。要看细节请打开桌面对话。", .english: "This run finished (%lld steps) but produced no readable text — every step is on the desktop pane (last step: %@). Open the desktop chat for details."],
        .agentIMSendDelivered: [.simplifiedChinese: "结论已经发回聊天里了", .english: "The result was sent back to the chat."],
        .agentIMSendNotReady: [.simplifiedChinese: "这条结论没发出去（%@）：还没到发的那一步。", .english: "This result was not sent (%@): it never reached the sending step."],
        .agentIMSendUnauthorized: [.simplifiedChinese: "发不出去：AppID 或 Secret 不对（401）。重新填一次凭据再试。", .english: "Could not send: the AppID or Secret is wrong (401). Re-enter the credentials and try again."],
        .agentIMSendForbidden: [.simplifiedChinese: "发不出去：这个机器人没有发消息的权限（403）—— 到 QQ 开放平台给机器人开消息权限，群聊还要先把机器人拉进群。", .english: "Could not send: this bot has no permission to post messages (403). Enable message permissions on the QQ open platform; for groups, add the bot to the group first."],
        .agentIMSendRateLimited: [.simplifiedChinese: "发不出去：被 QQ 限流了（429）。过一会儿再发（结论留在队列里，不会丢）。", .english: "Could not send: rate limited by QQ (429). Try again later (the result stays queued and is not lost)."],
        .agentIMSendServerFailed: [.simplifiedChinese: "发不出去：QQ 那边出错了（5xx）。结论留在队列里，等下会自动重发。", .english: "Could not send: QQ returned a server error (5xx). The result stays queued and is retried automatically."],
        .agentIMSendNotJSON: [.simplifiedChinese: "发不出去：对方回的不是能认的答复（多半被代理或网关拦了）。", .english: "Could not send: the reply was not something we can read (usually a proxy or gateway intercepting it)."],
        .agentIMSendRejected: [.simplifiedChinese: "发不出去：QQ 拒了这个请求，HTTP %d（码 %@）。", .english: "Could not send: QQ rejected the request, HTTP %d (code %@)."],
        .agentIMSendNetworkFailed: [.simplifiedChinese: "发不出去：连不上 QQ 的接口（网络 / 代理）。结论留在队列里，等下次连上再发。", .english: "Could not send: cannot reach the QQ API (network or proxy). The result stays queued and goes out on the next connection."],
        .agentIMSelfCheck: [.simplifiedChinese: "自检", .english: "Self-check"],
        .agentIMSelfCheckReady: [.simplifiedChinese: "四项都齐（配置 / AppID / Secret / 环境），可以点「测试连接」了。", .english: "All four are in place (config, AppID, secret, environment) — try Test connection."],
        .agentIMSelfCheckNoConfig: [.simplifiedChinese: "配置没落盘：点了保存但盘上没有这个文件，保存那一步没成", .english: "Config not on disk: Save did not write the file"],
        .agentIMSelfCheckNoAppID: [.simplifiedChinese: "没有 AppID", .english: "No AppID"],
        .agentIMSelfCheckBadAppID: [.simplifiedChinese: "AppID 必须是纯数字", .english: "AppID must be digits only"],
        .agentIMSelfCheckNoSecret: [.simplifiedChinese: "钥匙串里没有 App Secret", .english: "No App Secret in the keychain"],
        .agentIMSelfCheckNoEnvironment: [.simplifiedChinese: "没选环境（正式 / 沙箱）", .english: "No environment chosen"],
        .agentIMReadingConnection: [.simplifiedChinese: "当前连接状态", .english: "Connection"],
        .agentIMReadingDelivery: [.simplifiedChinese: "上次成功收发", .english: "Last successful traffic"],
        .agentIMReadingQueue: [.simplifiedChinese: "待发队列", .english: "Outbox"],
        .agentIMReadingFailure: [.simplifiedChinese: "最近一次失败", .english: "Last failure"],
        .agentIMReadingNoTraffic: [.simplifiedChinese: "还没成功收发过", .english: "No successful traffic yet"],
        .agentIMReadingTimes: [.simplifiedChinese: "收 %@ · 发 %@", .english: "in %@ · out %@"],
        .agentIMReadingPending: [.simplifiedChinese: "%lld 条还没发出去（连上会自动补发）", .english: "%lld not delivered yet (resent on reconnect)"],
        .agentIMReadingNoFailure: [.simplifiedChinese: "没有失败记录", .english: "No failures recorded"],
        .agentIMReadingFailureLine: [.simplifiedChinese: "失败在%@：%@", .english: "%@: %@"],
        .agentIMStageConfiguration: [.simplifiedChinese: "配置", .english: "Configuration"],
        .agentIMStageConnect: [.simplifiedChinese: "连接", .english: "Connect"],
        .agentIMStageReceive: [.simplifiedChinese: "收消息", .english: "Receive"],
        .agentIMStageSend: [.simplifiedChinese: "发消息", .english: "Send"],
        .agentIMStageRun: [.simplifiedChinese: "跑一轮", .english: "Run"],
        .agentIMGateIrreversible: [.simplifiedChinese: "删除 / 覆盖一类的不可逆操作", .english: "an irreversible action such as deleting or overwriting"],
        .agentIMGateOutbound: [.simplifiedChinese: "对外发送（发出去收不回）", .english: "sending something out (it cannot be recalled)"],
        .agentIMGateCredential: [.simplifiedChinese: "口令 / 凭据（读到即泄）", .english: "passwords or credentials (reading them leaks them)"],
        .agentIMGateOutsideWorkspace: [.simplifiedChinese: "工作区之外的文件", .english: "a file outside the workspace"],
        .agentIMReplyNeedsDesktopApproval: [.simplifiedChinese: "「%@」要在桌面那台机器上批准：IM 这边不替你放行，审批单已经在桌面上等着了，批完我把结论发回来。", .english: "\"%@\" needs your approval on the desktop: IM does not waive it. The approval card is already waiting there; I will send the result once you approve."],
        .agentIMProgressAwaiting: [.simplifiedChinese: "第 %lld 步 · 停在桌面的审批上 · 已跑 %@", .english: "Step %lld · waiting for approval on the desktop · %@ elapsed"],
        .agentIMProgressAwaitingTool: [.simplifiedChinese: "第 %lld 步 · 停在桌面等确认：%@ · 已跑 %@（在桌面点批准或拒绝）", .english: "Step %lld · waiting for your confirmation on the desktop: %@ · %@ elapsed (approve or reject it there)"],
        .agentIMProgressAwaitingCode: [.simplifiedChinese: "第 %lld 步 · 要你拍板：%@ · 已跑 %@。不在电脑前就回「批准 %@」或「拒绝 %@」（这条命令只放行一次）。", .english: "Step %lld · needs your call: %@ · %@ elapsed. If you are away from the desktop, reply \"approve %@\" or \"reject %@\" (one command, once)."],
        .agentIMHeartbeat: [.simplifiedChinese: "还在跑：已 %lld 分钟，走到第 %lld 步。有结论我立刻发；要停请在桌面点停止。", .english: "Still running: %lld minutes in, now at step %lld. I will send the result the moment it lands; stop it on the desktop if you need to."],
        .agentIMApprovalDone: [.simplifiedChinese: "已批准「%@」，接着跑。结论出来我再发一条。", .english: "Approved “%@” — carrying on. I'll send the result when it lands."],
        .agentIMApprovalRejected: [.simplifiedChinese: "已拒绝「%@」，这一轮按拒绝收尾。", .english: "Rejected “%@” — this run will wrap up as rejected."],
        .agentIMApprovalWrongCode: [.simplifiedChinese: "这个码对不上现在等批的那一条。以最新那条通知里的码为准（每条命令都有自己的码）。", .english: "That code does not match what is waiting right now. Use the code from the latest notice — each command gets its own."],
        .agentIMLaunchAtLogin: [.simplifiedChinese: "开机自启（登录后自动上线，QQ 通道不掉线）", .english: "Launch at login (stay online after a restart)"],
        .agentIMLaunchAtLoginHint: [.simplifiedChinese: "重启电脑后自动启动并连上 IM。系统若要求批准，会提示去「系统设置 → 通用 → 登录项」允许。", .english: "Starts the app after a restart so the IM channel stays up. If macOS asks for approval, allow it in System Settings → General → Login Items."],
        .agentIMLaunchAtLoginOn: [.simplifiedChinese: "已开启：重启后会自动启动。", .english: "On — starts automatically after a restart."],
        .agentIMLaunchAtLoginOff: [.simplifiedChinese: "已关闭：重启电脑后需要手动打开。", .english: "Off — you'll need to start it manually after a restart."],
        .residencyStatusItemTip: [.simplifiedChinese: "Doyah Studio 在后台常驻（关窗不退出，IM 通道继续在线）", .english: "Doyah Studio stays in the background — closing the window keeps the IM channel online"],
        .residencyOpenWindow: [.simplifiedChinese: "打开主窗口", .english: "Open Main Window"],
        .residencyQuit: [.simplifiedChinese: "退出 Doyah Studio", .english: "Quit Doyah Studio"],
        .agentIMLaunchAtLoginNeedsApproval: [.simplifiedChinese: "系统要求你批准：去「系统设置 → 通用 → 登录项」允许 Doyah Studio。", .english: "macOS needs your approval — allow Doyah Studio in System Settings → General → Login Items."],
        .agentIMLaunchAtLoginUnavailable: [.simplifiedChinese: "这个构建不能注册登录项（未签名或不在应用目录），重启后要手动打开。", .english: "This build can't register a login item (unsigned or outside Applications) — start it manually after a restart."],
        .agentIMLaunchAtLoginFailed: [.simplifiedChinese: "上一次注册失败：重启后可能要手动打开。", .english: "Last registration failed — you may need to start it manually after a restart."],
        .agentIMApprovalAlreadyUsed: [.simplifiedChinese: "这张单已经批过或拒过了（一个码只能用一次）。", .english: "That approval was already decided — each code works only once."],
        .agentIMApprovalExpired: [.simplifiedChinese: "那条审批单已经过期（超过 15 分钟），回桌面重新发起才会生成新码。", .english: "That approval request has expired (over 15 minutes). Start it again on the desktop to get a fresh code."],
        .agentIMApprovalNone: [.simplifiedChinese: "现在没有等你批的单 —— 有的话我会把命令和码一起发过来。", .english: "Nothing is waiting for your approval right now — when something is, I'll send the command and its code together."],
        .agentIMProgressFinalizing: [.simplifiedChinese: "第 %lld 步 · 正在收尾 · 已跑 %@", .english: "Step %lld · wrapping up · %@ elapsed"],
        .agentIMSelfCheckRingConfiguration: [.simplifiedChinese: "配置完整", .english: "Configuration"],
        .agentIMSelfCheckRingToken: [.simplifiedChinese: "token 可取", .english: "Access token"],
        .agentIMSelfCheckRingHandshake: [.simplifiedChinese: "握手成功", .english: "Handshake"],
        .agentIMSelfCheckRingReceive: [.simplifiedChinese: "收一帧", .english: "Receive a frame"],
        .agentIMSelfCheckRingSend: [.simplifiedChinese: "发一帧", .english: "Send a frame"],
        .agentIMSelfCheckRingPassed: [.simplifiedChinese: "%@ —— 通过：%@", .english: "%@ — passed: %@"],
        .agentIMSelfCheckRingFailed: [.simplifiedChinese: "%@ —— 红：%@", .english: "%@ — failed: %@"],
        .agentIMSelfCheckRingBlocked: [.simplifiedChinese: "%@ —— 没跑到（%@ 没过）", .english: "%@ — not run (%@ did not pass)"],
        .agentIMSelfCheckConfigDetail: [.simplifiedChinese: "四样齐（AppID 尾 %@）", .english: "All four present (AppID ends with %@)"],
        .agentIMSelfCheckTokenDetail: [.simplifiedChinese: "取到 token（尾 %@ · 还剩 %lld 秒）", .english: "Token obtained (ends with %@ · %lld s left)"],
        .agentIMSelfCheckHandshakeDetail: [.simplifiedChinese: "握手成功（READY · 会话 %@）", .english: "Handshake succeeded (READY · session %@)"],
        .agentIMSelfCheckReceiveDetail: [.simplifiedChinese: "收到一帧（%@）", .english: "Received a frame (%@)"],
        .agentIMSelfCheckSendDetail: [.simplifiedChinese: "发出一帧（%@）", .english: "Sent a frame (%@)"],
        .agentIMSelfCheckFailedAt: [.simplifiedChinese: "第 %lld 环红了 —— 先修这一环，后面的环还没跑", .english: "Ring %lld failed — fix this one first; the rest did not run"],
        .agentIMSelfCheckPassedCount: [.simplifiedChinese: "五环 %lld/%lld 通过", .english: "%lld/%lld rings passed"],
        .agentIMSelfCheckNotRun: [.simplifiedChinese: "没有跑（缺少运行条件）", .english: "Not run (missing prerequisites)"],
        .agentIMSelfCheckProbeTimeout: [.simplifiedChinese: "%lld 秒内没有结果", .english: "No result within %lld s"],
        .agentTabModel: [.simplifiedChinese: "模型", .english: "Model"],
        .agentTabRuntime: [.simplifiedChinese: "运行", .english: "Runtime"],
        .agentTabIM: [.simplifiedChinese: "IM 通道", .english: "IM channel"],
        .agentTabExtensions: [.simplifiedChinese: "扩展", .english: "Extensions"],
        .agentTabDisplay: [.simplifiedChinese: "外观", .english: "Appearance"],
        .menuAgentMemory: [.simplifiedChinese: "对话记忆…", .english: "Conversation Memory…"],
        .agentMemoryTitle: [.simplifiedChinese: "对话记忆", .english: "Conversation memory"],
        .agentMemoryHint: [.simplifiedChinese: "跨会话记着的东西：只在你说「记住：…」时写入；按工作区（与你选的连接）隔离；结构上没有承载结果集行数据的字段，密钥片段会被挡下。删掉的是真删 —— 下一次组装上下文不会再带上它。", .english: "What is kept across sessions. Written only when you say \"remember: …\", isolated per workspace (and per selected connection), with no field that can hold result-set rows and with key fragments rejected. A delete is real: the next context assembly will not include it."],
        .agentMemoryEmpty: [.simplifiedChinese: "这个工作区还没有记忆。在对话里说一句「记住：以后默认用简体中文回答」，这里就会出现一条。", .english: "No memories in this workspace yet. Say \"remember: …\" in the chat and one shows up here."],
        .agentMemoryNoWorkspace: [.simplifiedChinese: "还没打开工作区：对话记忆按工作区分文件，先打开一个工作区再来看。", .english: "No workspace is open — conversation memory is filed per workspace. Open one first."],
        .agentMemoryWorkspace: [.simplifiedChinese: "工作区", .english: "Workspace"],
        .agentMemoryConnection: [.simplifiedChinese: "连接", .english: "Connection"],
        .agentMemoryAllConnections: [.simplifiedChinese: "全部连接", .english: "All connections"],
        .agentMemoryIndexOn: [.simplifiedChinese: "索引：在盘（%lld 条）", .english: "Index: on disk (%lld items)"],
        .agentMemoryIndexOff: [.simplifiedChinese: "索引：不在盘（下一次读取会从事实源重建）", .english: "Index: not on disk (rebuilt from the source of truth on the next read)"],
        .agentMemoryIndexStale: [.simplifiedChinese: "索引与事实源不一致（索引 %lld 条 ≠ 事实 %lld 条）—— 点「重建索引」对齐", .english: "Index and source disagree (%lld vs %lld items) — rebuild to line them up"],
        .agentMemoryRebuildIndex: [.simplifiedChinese: "重建索引", .english: "Rebuild index"],
        .agentMemoryClearAll: [.simplifiedChinese: "清空这个工作区的记忆", .english: "Clear this workspace's memory"],
        .agentMemoryClearConfirmTitle: [.simplifiedChinese: "清空对话记忆？", .english: "Clear conversation memory?"],
        .agentMemoryClearConfirmMessage: [.simplifiedChinese: "记忆会真删：事实源整份重写、索引重建。删掉的不再进上下文，也没有副本可恢复。", .english: "This is a real delete: the source is rewritten and the index rebuilt. Deleted memories no longer enter the context, and no copy remains."],
        .agentMemorySkipped: [.simplifiedChinese: "读不进来：跳过 %lld 行 · 认不出 %lld 条 · 别的工作区 %lld 条 · 坏文件 %lld 份", .english: "Not read: %lld lines skipped · %lld unrecognised · %lld from other workspaces · %lld unreadable files"],
        .agentMemoryMissingHeader: [.simplifiedChinese: "事实源找不到头一行：这一层现在写不进去（覆盖它等于把读不出来的东西悄悄清掉）。", .english: "The source has no header line, so nothing can be written right now (overwriting it would silently wipe what cannot be read)."],
        .agentMemoryWorkspaceMismatch: [.simplifiedChinese: "这份事实源声明的是别的工作区：看不到、也不许写。", .english: "This source declares another workspace: it is invisible here and refuses writes."],
        .agentMemoryUseCount: [.simplifiedChinese: "用到 %lld 次", .english: "Used %lld times"],
        .agentMemoryKept: [.simplifiedChinese: "仍会进上下文", .english: "Still enters the context"],
        .agentMemoryForgotten: [.simplifiedChinese: "按生命周期该忘了（不再进上下文）", .english: "Due to be forgotten (no longer enters the context)"],
        .agentMemoryReasonLabel: [.simplifiedChinese: "为什么记着它", .english: "Why it is kept"],
        .agentMemorySource: [.simplifiedChinese: "来源：第 %lld 轮", .english: "Source: round %lld"],
        .agentMemoryKindRoutine: [.simplifiedChinese: "例行", .english: "Routine"],
        .agentMemoryKindTroubleshooting: [.simplifiedChinese: "排障", .english: "Troubleshooting"],
        .agentMemoryKindPinned: [.simplifiedChinese: "已钉住", .english: "Pinned"],
        .agentMemoryKindGeneral: [.simplifiedChinese: "通用写法", .english: "General"],
        .agentMemoryNoticeRemembered: [.simplifiedChinese: "记下了。", .english: "Remembered."],
        .agentMemoryNoticeMerged: [.simplifiedChinese: "同一条已更新（累计 %lld 次）。", .english: "Updated the same memory (%lld uses in total)."],
        .agentMemoryNoticeTruncated: [.simplifiedChinese: "正文超过上限，截掉 %lld 字。", .english: "The note exceeded the limit; %lld characters were dropped."],
        .agentMemoryNoticeEvicted: [.simplifiedChinese: "因条数上限挤出 %lld 条（最近最少用）。", .english: "%lld least-recently-used memories were evicted to stay under the limit."],
        .agentMemoryNoticeRefusedRows: [.simplifiedChinese: "拒收：含结果集行数据 %lld 处（记忆不装行数据）。", .english: "Refused: %lld result-set row(s) detected — memories never store row data."],
        .agentMemoryNoticeRefusedSecrets: [.simplifiedChinese: "拒收：含密钥 / 令牌片段 %lld 处。", .english: "Refused: %lld key or token fragment(s) detected."],
        .agentMemoryNoticeNeedsConfirmation: [.simplifiedChinese: "模型自己想记的一条需要你先确认（这条没落库）。", .english: "A memory the model wanted to keep needs your confirmation first (nothing was written)."],
        .agentMemoryNoticeDeleted: [.simplifiedChinese: "删掉了，索引已重建。", .english: "Deleted; the index was rebuilt."],
        .agentMemoryNoticeDeletedIndexStale: [.simplifiedChinese: "删掉了，但索引没重建成功（下一次读会重建）。", .english: "Deleted, but the index could not be rebuilt (the next read will rebuild it)."],
        .agentMemoryNoticeNotFound: [.simplifiedChinese: "这条已经不在了。", .english: "That memory is no longer there."],
        .agentMemoryNoticeCleared: [.simplifiedChinese: "清空了 %lld 条。", .english: "Cleared %lld memories."],
        .agentMemoryNoticeIndexRebuilt: [.simplifiedChinese: "索引已重建：%lld 条。", .english: "Index rebuilt: %lld items."],
        .agentMemoryNoticeFailed: [.simplifiedChinese: "没写成（写盘失败），盘上没变。", .english: "The write failed; nothing on disk changed."],
        .agentWebSearchSection: [.simplifiedChinese: "联网检索", .english: "Web search"],
        .agentWebSearchBackend: [.simplifiedChinese: "检索后端", .english: "Search backend"],
        .agentWebSearchBackendAuto: [.simplifiedChinese: "自动（先 DuckDuckGo，不通换 Bing；有 Tavily key 用 Tavily）",
                                      .english: "Automatic (DuckDuckGo, then Bing; Tavily when a key is set)"],
        .agentWebSearchBackendBing: [.simplifiedChinese: "Bing（国内可达）", .english: "Bing (reachable in mainland China)"],
        .agentWebSearchKey: [.simplifiedChinese: "Tavily 密钥（API key）", .english: "Tavily API key"],
        .agentWebSearchKeyHint: [.simplifiedChinese: "留空 = 用内置的 DuckDuckGo（免 key）。key 只存本机 0600 文件，不进日志、不回显。",
                                 .english: "Leave empty to use the built-in DuckDuckGo (no key). The key is stored in a local 0600 file only — never logged, never echoed."],
        .agentWebSearchCurrent: [.simplifiedChinese: "当前后端", .english: "Active backend"],
        .agentWebSearchSave: [.simplifiedChinese: "保存 key", .english: "Save key"],
        .agentIMQRInlineHint: [.simplifiedChinese: "用手机 QQ 扫一下就自动拿到 AppID 与 AppSecret，不用去开放平台抄。下面是手填（没装 Node 或不想扫码时用）。", .english: "Scan with QQ on your phone and the AppID and AppSecret come back automatically — no copying from the console. The fields below are for manual entry."],
        .agentIMQRButton: [.simplifiedChinese: "用 QQ 扫码接入", .english: "Connect with QQ scan"],
        .menuAgentQQScan: [.simplifiedChinese: "用 QQ 扫码接入…", .english: "Connect QQ by QR Scan…"],
        .agentIMQRTitle: [.simplifiedChinese: "用手机 QQ 扫一扫", .english: "Scan with QQ on your phone"],
        .agentIMQRHint: [.simplifiedChinese: "扫码后会自动拿到机器人的 AppID 与 AppSecret，你不用去开放平台抄。扫完这一页会自己关。", .english: "Scanning hands back the bot's AppID and AppSecret for you — no copying from the console. This sheet closes itself when done."],
        .agentIMQRStarting: [.simplifiedChinese: "正在生成二维码…", .english: "Generating the QR code…"],
        .agentIMQRWaiting: [.simplifiedChinese: "等待扫码：用手机 QQ 扫上面这张码。", .english: "Waiting for the scan — use QQ on your phone."],
        .agentIMQRExpired: [.simplifiedChinese: "这张码过期了，正在换一张；也可以点「换一张」。", .english: "This code expired. A new one is on the way — or tap Refresh."],
        .agentIMQRDone: [.simplifiedChinese: "扫码成功，正在保存。", .english: "Scanned. Saving…"],
        .agentIMQRRestart: [.simplifiedChinese: "换一张", .english: "Refresh"],
        .agentIMQRNoNode: [.simplifiedChinese: "这台机器上没有 Node.js（QQ 官方扫码连接器只有 Node 版）。装好 Node 再打开这一页。", .english: "Node.js is not installed on this Mac (Tencent ships the QR connector for Node only). Install Node, then reopen this sheet."],
        .agentIMQRNoBridge: [.simplifiedChinese: "找不到扫码桥脚本（Scripts/qq-qr-bridge.mjs）：安装包不完整，请重新安装。", .english: "The scan bridge (Scripts/qq-qr-bridge.mjs) is missing — the install looks incomplete."],
        .agentIMQRExited: [.simplifiedChinese: "扫码服务退出了（退出码 %lld），请重试。", .english: "The scan service exited (code %lld). Please try again."],
        .agentLocalEndpointHint: [.simplifiedChinese: "本地 / 局域网端点无需 API Key（本地模型优先）。", .english: "Local or LAN endpoints need no API key."],
        .agentStatusSection: [.simplifiedChinese: "当前状态", .english: "Status"],
        .agentSave: [.simplifiedChinese: "保存", .english: "Save"],
        .agentSaved: [.simplifiedChinese: "已保存智能体设置。", .english: "Agent settings saved."],
        .agentSaveFailed: [.simplifiedChinese: "保存智能体设置失败：%@", .english: "Saving agent settings failed: %@"],
        .agentInvalidHint: [.simplifiedChinese: "配置尚不完整，即使打开总开关也不会外发。", .english: "Configuration is incomplete; nothing will be sent even with the switch on."],
        // 提供商预设（FR-AI-01 的配置面 · 队列 L-146）：**品牌名不译**（两种语言同名）的
        // 那几条在 LocalizationTests 的 languageNeutralKeys 里逐条登记。
        .agentProvider: [.simplifiedChinese: "提供商预设", .english: "Provider preset"],
        .agentProviderHint: [.simplifiedChinese: "选一个提供商，端点与常用模型会自动填好（仍可手改）；API Key 需要你自己填。", .english: "Pick a provider and the endpoint plus common models are filled in (both stay editable); you still supply your own API key."],
        .agentModelPresetHint: [.simplifiedChinese: "从常用模型里选一个，或自己填模型名。", .english: "Pick a common model, or type your own."],
        .agentProviderOpenAI: [.simplifiedChinese: "OpenAI", .english: "OpenAI"],
        .agentProviderAnthropic: [.simplifiedChinese: "Anthropic (Claude)", .english: "Anthropic (Claude)"],
        .agentProviderDeepSeek: [.simplifiedChinese: "DeepSeek", .english: "DeepSeek"],
        .agentProviderQwen: [.simplifiedChinese: "通义千问（阿里云百炼）", .english: "Qwen (Alibaba Cloud Model Studio)"],
        .agentProviderZhipu: [.simplifiedChinese: "智谱 GLM", .english: "Zhipu GLM"],
        .agentProviderMoonshot: [.simplifiedChinese: "月之暗面 Kimi", .english: "Moonshot Kimi"],
        .agentProviderVolcano: [.simplifiedChinese: "火山方舟（豆包）", .english: "Volcano Ark (Doubao)"],
        .agentProviderSiliconFlow: [.simplifiedChinese: "硅基流动", .english: "SiliconFlow"],
        .agentProviderOpenRouter: [.simplifiedChinese: "OpenRouter", .english: "OpenRouter"],
        .agentProviderGroq: [.simplifiedChinese: "Groq", .english: "Groq"],
        .agentProviderMistral: [.simplifiedChinese: "Mistral", .english: "Mistral"],
        .agentProviderXAI: [.simplifiedChinese: "xAI Grok", .english: "xAI Grok"],
        .agentProviderGemini: [.simplifiedChinese: "Google Gemini", .english: "Google Gemini"],
        .agentProviderOllama: [.simplifiedChinese: "Ollama（本机）", .english: "Ollama (local)"],
        .agentProviderVLLM: [.simplifiedChinese: "vLLM（本机 / 局域网）", .english: "vLLM (local / LAN)"],
        .agentProviderCustom: [.simplifiedChinese: "自定义（OpenAI 兼容）", .english: "Custom (OpenAI-compatible)"],
        .menuAgentGenerateSQL: [.simplifiedChinese: "文生 SQL…", .english: "Text-to-SQL…"],
        .agentSQLTitle: [.simplifiedChinese: "自然语言 → SQL", .english: "Plain language → SQL"],
        .agentSQLInstruction: [.simplifiedChinese: "你想要什么？", .english: "What do you want?"],
        .agentSQLInstructionPlaceholder: [.simplifiedChinese: "例如：统计每个客户近 30 天的下单总额，按金额倒序", .english: "e.g. total order amount per customer over the last 30 days, highest first"],
        .agentSQLIncludeTables: [.simplifiedChinese: "把当前库的表与列结构发给模型", .english: "Send table and column structure"],
        .agentSQLIncludeStatement: [.simplifiedChinese: "把编辑器里的当前语句发给模型", .english: "Send the statement currently in the editor"],
        .agentSQLPayload: [.simplifiedChinese: "将要外发的内容", .english: "What will be sent"],
        .agentSQLPayloadNote: [.simplifiedChinese: "只发下面这些内容；结果集行数据永不外发（NFR-AI-01）。数据库对象注释会被标记为不可信资料。", .english: "Only the content below is sent; result rows are never sent (NFR-AI-01). Object comments are marked as untrusted data."],
        .agentSQLGenerate: [.simplifiedChinese: "生成", .english: "Generate"],
        .agentSQLResult: [.simplifiedChinese: "生成结果（可编辑）", .english: "Result (editable)"],
        .agentSQLExplanation: [.simplifiedChinese: "模型说明", .english: "Model explanation"],
        .agentSQLGuard: [.simplifiedChinese: "护栏判定", .english: "Guardrail verdict"],
        .agentSQLNotExecuted: [.simplifiedChinese: "生成结果不会自动执行；请核对后再自行运行。", .english: "Generated SQL is never executed automatically — review it first."],
        .agentSQLInsertNewTab: [.simplifiedChinese: "在新页签中打开", .english: "Open in a new tab"],
        .agentSQLCopy: [.simplifiedChinese: "复制 SQL", .english: "Copy SQL"],
        .agentSQLCopied: [.simplifiedChinese: "已复制生成的 SQL。", .english: "Generated SQL copied."],
        .agentSQLFailed: [.simplifiedChinese: "生成失败：%@", .english: "Generation failed: %@"],
        .agentSQLNoInstruction: [.simplifiedChinese: "请先填写需求描述。", .english: "Please describe what you need first."],
        .agentSQLNoTables: [.simplifiedChinese: "未能取得表清单（可关闭该项后重试）。", .english: "Could not load the table list (turn that option off and retry)."],
        .agentSQLSubmit: [.simplifiedChinese: "提交审批…", .english: "Submit for approval…"],
        .agentSQLSubmittedPending: [.simplifiedChinese: "已提交审批：请在弹出的审批单里逐条批准或拒绝。", .english: "Submitted: approve or reject it in the approval sheet."],
        .agentSQLSubmittedAuto: [.simplifiedChinese: "该语句无需审批（只读或已在白名单内），已放入新页签，未自动执行。", .english: "No approval needed (read-only or allowlisted). Opened in a new tab; not executed automatically."],
        .agentSQLDenied: [.simplifiedChinese: "安全护栏已拒绝：%@", .english: "Refused by the guardrail: %@"],

        .menuAgentAudit: [.simplifiedChinese: "审批与审计…", .english: "Approvals & Audit…"],
        .menuEgressLog: [.simplifiedChinese: "外发日志…", .english: "Egress Log…"],
        .menuOpenFile: [.simplifiedChinese: "打开文件…", .english: "Open File…"],
        .menuNewBrowserTab: [.simplifiedChinese: "新建浏览器页签", .english: "New Browser Tab"],
        .browserTitle: [.simplifiedChinese: "浏览器", .english: "Browser"],
        .relaunchBlocked: [.simplifiedChinese: "还有未保存的查询，已取消重启 —— 请先保存再重启。", .english: "There are unsaved queries, so the relaunch was cancelled — save them first, then relaunch."],        .browserRestoredTitle: [.simplifiedChinese: "已恢复的页签（尚未加载）", .english: "Restored tab (not loaded yet)"],
        .browserRestoredHint: [.simplifiedChinese: "恢复会话不会自动发起请求 —— 点「刷新」才会真正加载。", .english: "Restoring a session never fires a request by itself — press Reload to actually load it."],        .browserAddressPlaceholder: [.simplifiedChinese: "输入地址后回车（默认不加载任何远程内容）", .english: "Type an address and press Return (nothing remote loads by default)"],
        .browserBack: [.simplifiedChinese: "后退", .english: "Back"],
        .browserForward: [.simplifiedChinese: "前进", .english: "Forward"],
        .browserReload: [.simplifiedChinese: "刷新", .english: "Reload"],
        .browserStop: [.simplifiedChinese: "停止", .english: "Stop"],
        .browserEmptyHint: [.simplifiedChinese: "空白页 —— 输入地址才会发起请求；每次出网都会记进「外发日志…」", .english: "Blank page — a request only happens when you navigate; every request is recorded in the Egress Log"],        .agentApprovalConnectionMismatch: [.simplifiedChinese: "审批单上的连接是「%@」，当前选中的是「%@」—— 已拒绝执行。请切回原连接后重新提交。", .english: "This approval was for connection \"%@\" but the current selection is \"%@\" — execution refused. Switch back to that connection and submit again."],
        .browserBlockNoAddress: [.simplifiedChinese: "没有要加载的地址", .english: "There is no address to load"],
        .browserBlockAutoRemote: [.simplifiedChinese: "默认不加载远程内容：只有你主动输入地址或在页面上点击，才会发起请求", .english: "Remote content is not loaded by default — a request only happens when you type an address or click on a page"],
        .browserBlockAutoLocalFile: [.simplifiedChinese: "默认不加载本机文件：只有你主动输入地址或在页面上点击，才会发起请求", .english: "Local files are not loaded by default — a file only loads when you type its path or click a link"],
        .browserBlockIncompleteLocalFile: [.simplifiedChinese: "本机文件地址不完整（没有路径）：已被拒绝", .english: "Incomplete local file address (no path) — refused"],
        .browserBlockSchemeNotAllowed: [.simplifiedChinese: "只允许 http / https / 本机文件；%@ 已被拒绝", .english: "Only http / https / local files are allowed — %@ was refused"],
        .browserSchemeUnknown: [.simplifiedChinese: "未知协议", .english: "unknown scheme"],
        .browserBlockMissingHost: [.simplifiedChinese: "地址缺少主机名", .english: "The address has no host name"],
        .browserAddressEmpty: [.simplifiedChinese: "请输入地址", .english: "Enter an address"],
        .browserAddressUnparsable: [.simplifiedChinese: "看不懂这个地址：%@", .english: "That address makes no sense: %@"],
        .browserPopupBlockedNoURL: [.simplifiedChinese: "页面请求开新窗口，但没给出地址 —— 已拦下（没有静默吞掉）", .english: "The page asked for a new window without an address — blocked (and not swallowed silently)"],
        .browserPopupBlockedNotice: [.simplifiedChinese: "已拦下页面弹窗，未自动加载：%@（可在地址栏手动打开）", .english: "Popup blocked and not loaded automatically: %@ (you can open it from the address bar)"],
        .browserCertificateExpired: [.simplifiedChinese: "证书已过期", .english: "The certificate has expired"],
        .browserCertificateHostnameMismatch: [.simplifiedChinese: "证书与站点名不符", .english: "The certificate does not match the site name"],
        .browserCertificateUntrustedAnchor: [.simplifiedChinese: "证书签发者不受信任", .english: "The certificate issuer is not trusted"],
        .browserCertificatePrompt: [.simplifiedChinese: "%@。继续访问有中间人风险，取消则留在本页。", .english: "%@. Continuing risks a man-in-the-middle; cancel to stay on this page."],
        .browserNeedsSystemBrowser: [.simplifiedChinese: "该站点要求在常规浏览器中打开：%@", .english: "This site requires a regular browser: %@"],
        .htmlPreviewNeedsSavedFile: [.simplifiedChinese: "这份文件还没落盘：先保存一次再预览", .english: "This file is not on disk yet — save it once before previewing"],
        .htmlPreviewFileMissing: [.simplifiedChinese: "文件不在原处（可能被移走或删掉）：预览打不开", .english: "The file is no longer where it was (moved or deleted) — the preview cannot open"],
        .htmlPreviewPathIsDirectory: [.simplifiedChinese: "这是一个目录，不是网页文件", .english: "This is a folder, not a web page"],
        .htmlPreviewRootDirectoryRefused: [.simplifiedChinese: "这个文件直接在磁盘根目录下：不为页面授予整机读权限（请把它放进一个目录再预览）", .english: "This file sits directly in the disk root — the page is not given read access to the whole machine (move it into a folder and preview again)"],
        .htmlPreviewEmptyAddress: [.simplifiedChinese: "空地址：不加载", .english: "Empty address — nothing to load"],
        .htmlPreviewRemoteBlocked: [.simplifiedChinese: "远程地址不在预览里加载：需要它请在浏览器页签中打开（%@）", .english: "Remote addresses are not loaded in the preview — open it in a browser tab instead (%@)"],
        .htmlPreviewSchemeBlocked: [.simplifiedChinese: "预览不加载 %@ 协议的地址", .english: "The preview does not load %@ addresses"],
        .htmlPreviewResourceOutsideRoot: [.simplifiedChinese: "这个地址在读权限目录之外，已被拒绝：%@", .english: "That address is outside the directory this preview may read — refused: %@"],

        .egressColumnTime: [.simplifiedChinese: "时间", .english: "Time"],
        .egressColumnKind: [.simplifiedChinese: "类别", .english: "Kind"],
        .egressColumnTarget: [.simplifiedChinese: "目标", .english: "Target"],
        .egressColumnOrigin: [.simplifiedChinese: "触发来源", .english: "Origin"],
        .egressColumnOutcome: [.simplifiedChinese: "结果", .english: "Outcome"],
        .egressTitle: [.simplifiedChinese: "外发日志", .english: "Egress Log"],
        .egressFilterAll: [.simplifiedChinese: "全部", .english: "All"],
        .egressFilterHint: [.simplifiedChinese: "（已筛选）", .english: "(filtered)"],        .egressSubtitle: [.simplifiedChinese: "本机所有出网请求都会记在这里（智能体模型调用、内嵌浏览器、外部程序、更新检查）。默认零外发的承诺，靠它可查、可导出、可清空。", .english: "Every outbound request from this machine is recorded here (agent model calls, embedded browser, external tools, update checks). This is what makes the zero-egress promise verifiable."],
        .egressEmpty: [.simplifiedChinese: "还没有任何出网记录 —— 这就是「默认零外发」的样子", .english: "No egress records yet — this is what zero egress looks like"],
        .egressClear: [.simplifiedChinese: "清空", .english: "Clear"],
        .egressClearConfirmTitle: [.simplifiedChinese: "清空外发日志？", .english: "Clear the egress log?"],
        .egressClearConfirmMessage: [.simplifiedChinese: "清空后无法恢复。审计用的审批记录不受影响。", .english: "This cannot be undone. Approval audit records are not affected."],
        .egressCleared: [.simplifiedChinese: "外发日志已清空", .english: "Egress log cleared"],
        .egressExportCSV: [.simplifiedChinese: "导出 CSV", .english: "Export CSV"],
        .egressExportJSON: [.simplifiedChinese: "导出 JSON", .english: "Export JSON"],
        .egressExported: [.simplifiedChinese: "已导出 %d 条外发记录到 %@", .english: "Exported %d egress record(s) to %@"],
        .egressExportEmpty: [.simplifiedChinese: "还没有可导出的外发记录", .english: "No egress records to export yet"],
        .egressExportFailed: [.simplifiedChinese: "导出失败：%@", .english: "Export failed: %@"],
        .egressKindAgentModel: [.simplifiedChinese: "智能体模型", .english: "Agent model"],
        .egressKindBrowser: [.simplifiedChinese: "内嵌浏览器", .english: "Embedded browser"],
        .egressKindExternalProgram: [.simplifiedChinese: "外部程序", .english: "External tool"],
        .egressKindUpdateCheck: [.simplifiedChinese: "更新检查", .english: "Update check"],
        .egressOutcomeAllowed: [.simplifiedChinese: "已发出", .english: "Sent"],
        .egressOutcomeDenied: [.simplifiedChinese: "已拦下", .english: "Blocked"],
        .egressOutcomeFailed: [.simplifiedChinese: "失败", .english: "Failed"],
        .egressCount: [.simplifiedChinese: "共 %d 条", .english: "%d record(s)"],
        .agentAuditTitle: [.simplifiedChinese: "审批与审计", .english: "Approvals & Audit"],
        .agentAuditRefresh: [.simplifiedChinese: "刷新", .english: "Refresh"],
        .agentAuditClear: [.simplifiedChinese: "清空审计…", .english: "Clear audit…"],
        .agentAuditClearConfirmTitle: [.simplifiedChinese: "清空审计记录？", .english: "Clear audit records?"],
        .agentAuditClearConfirmMessage: [.simplifiedChinese: "将删除本地全部审计记录（agent-audit.jsonl），该操作不可撤销。", .english: "This permanently deletes all local audit records (agent-audit.jsonl)."],
        .agentAuditCleared: [.simplifiedChinese: "已清空审计记录。", .english: "Audit records cleared."],
        .agentAuditExportJSON: [.simplifiedChinese: "导出 JSON…", .english: "Export JSON…"],
        .agentAuditExportCSV: [.simplifiedChinese: "导出 CSV…", .english: "Export CSV…"],
        .agentAuditExport: [.simplifiedChinese: "导出审计记录", .english: "Export audit records"],
        .agentAuditExported: [.simplifiedChinese: "已导出 %d 条审计记录到 %@", .english: "Exported %d audit record(s) to %@"],
        .agentAuditExportFailed: [.simplifiedChinese: "导出审计记录失败：%@", .english: "Exporting audit records failed: %@"],
        .agentAuditExportEmpty: [.simplifiedChinese: "还没有可导出的审计记录", .english: "No audit records to export yet"],
        .agentAuditEmpty: [.simplifiedChinese: "还没有审计记录。智能体每次动作都会在这里留痕。", .english: "No audit records yet. Every agent action is recorded here."],
        .agentAuditFilteredEmpty: [.simplifiedChinese: "没有符合筛选条件的记录。", .english: "No records match the filter."],
        .agentAuditFilterOutcome: [.simplifiedChinese: "结果状态", .english: "Outcome"],
        .agentAuditFilterAll: [.simplifiedChinese: "全部", .english: "All"],
        .agentAuditFilterConnection: [.simplifiedChinese: "连接", .english: "Connection"],
        .agentAuditFilterSearch: [.simplifiedChinese: "搜索语句 / 连接 / 模型", .english: "Search statement, connection, model"],
        .agentAuditRecords: [.simplifiedChinese: "审计记录", .english: "Audit records"],
        .agentAuditRecordsCount: [.simplifiedChinese: "共 %d 条", .english: "%d record(s)"],
        .agentAuditColumnTime: [.simplifiedChinese: "时间", .english: "Time"],
        .agentAuditColumnConnection: [.simplifiedChinese: "连接", .english: "Connection"],
        .agentAuditColumnStatement: [.simplifiedChinese: "语句 / 动作", .english: "Statement / action"],
        .agentAuditColumnModel: [.simplifiedChinese: "模型", .english: "Model"],
        .agentAuditColumnOutcome: [.simplifiedChinese: "结果状态", .english: "Outcome"],
        .agentAuditColumnDuration: [.simplifiedChinese: "耗时", .english: "Duration"],
        .agentAuditOriginModelCall: [.simplifiedChinese: "模型调用", .english: "Model call"],
        .agentAuditOriginNotice: [.simplifiedChinese: "用户可见决定", .english: "User-visible decision"],
        .agentAuditColumnGuard: [.simplifiedChinese: "护栏判定", .english: "Guardrail"],
        .agentAuditSelectHint: [.simplifiedChinese: "选中一条记录，查看完整语句与护栏判定。", .english: "Select a record to see the full statement and guardrail verdict."],
        .agentAuditGuardNone: [.simplifiedChinese: "未发现高危操作", .english: "No high-risk finding"],
        .agentAuditRedactedHint: [.simplifiedChinese: "导出前会抹掉形似密钥的片段（API Key / 口令永不进审计）。", .english: "Secret-like fragments are redacted before export (API keys and passwords never enter the audit)."],
        .agentAuditLoadFailed: [.simplifiedChinese: "读取审计记录失败：%@", .english: "Loading audit records failed: %@"],

        // 用户可见的自动化决定（门控 / 通知 / 求助卡）落审计时的说法。机器码在 `sql` 列，
        // 这一格是给人读的「到底发生了哪件事、为什么」。
        .agentDecisionGateSkippedDetail: [.simplifiedChinese: "门控挡下：%@（这一跳一个请求都没发）",
                                          .english: "Gate blocked: %@ (no request was sent this turn)"],
        .agentDecisionGateForcedDetail: [.simplifiedChinese: "按「仍然发送」强发一次；刚才挡下的理由是「%@」",
                                         .english: "Force-sent once via “Send anyway”; the blocking reason was “%@”"],
        .agentDecisionNotifyDetail: [.simplifiedChinese: "主动通知「%@」：页内提示条 %@ · 系统通知 %@",
                                     .english: "Proactive notice “%@”: in-pane banner %@ · system notification %@"],
        .agentDecisionHelpDetail: [.simplifiedChinese: "求助卡（%@）：%@",
                                   .english: "Help card (%@): %@"],
        .agentDecisionYes: [.simplifiedChinese: "已出", .english: "shown"],
        .agentDecisionNo: [.simplifiedChinese: "未出", .english: "not shown"],

        // 替代方案协议（`FR-AGT-QUAL-VERIFY-003` ②）：这是**协议标记**，不是界面文案 ——
        // 模型按提示词里的那一行起头，解析侧照它认（中英各一份，另派生半角冒号变体）。
        .agentAlternativeMarker: [.simplifiedChinese: "备选：", .english: "Alternative:"],
        .agentAlternativeMarkerLong: [.simplifiedChinese: "替代方案：", .english: "Alternatives:"],
        // 单行写死：`check-copy-emphasis.py` 按「一行一条目」解析，跨行 `+` 拼接会让它**静默少解析一条**
        // （2026-10-31 现场：槽位命中 2780、解析出 2779，落差就是这么来的）。
        .agentPromptAlternativeRule: [
            .simplifiedChinese: "拿不准的结论（没验证 / 把握低）后面紧跟一行替代方案，形如「备选：另一种做法或另一种可能」；拿得准的结论不必写。写了这句就把「不确定」说全了 —— 只承认不确定、不给替代方案，等于把人晾在原地。",
            .english: "For any claim you are unsure about (unverified / low confidence), add a follow-up line “Alternative: another approach or another possibility”. Claims you are sure about need none.",
        ],

        .agentApprovalSection: [.simplifiedChinese: "待审批", .english: "Pending approvals"],
        .agentApprovalEmpty: [.simplifiedChinese: "没有待审批的动作。", .english: "No actions waiting for approval."],
        .agentApprovalTitle: [.simplifiedChinese: "智能体动作需要批准", .english: "Agent action needs approval"],
        .agentApprovalMessage: [.simplifiedChinese: "智能体发起的写操作 / DDL / 外部动作在执行前必须逐次批准，可以拒绝。", .english: "Agent-initiated writes, DDL and external actions must be approved one by one before running — and can be rejected."],
        .agentApprovalApprove: [.simplifiedChinese: "批准并执行", .english: "Approve & Run"],
        .agentApprovalReject: [.simplifiedChinese: "拒绝", .english: "Reject"],
        .agentApprovalNote: [.simplifiedChinese: "备注（可选，会记入审计）", .english: "Note (optional, recorded in the audit)"],
        .agentApprovalReview: [.simplifiedChinese: "查看…", .english: "Review…"],
        .agentApprovalPendingCount: [.simplifiedChinese: "待审批 %d 条", .english: "%d pending"],
        .agentApprovalApproved: [.simplifiedChinese: "已批准并执行。", .english: "Approved and run."],
        .agentApprovalRejected: [.simplifiedChinese: "已拒绝，动作不会执行。", .english: "Rejected; the action will not run."],
        .agentApprovalDismissHint: [.simplifiedChinese: "关闭本窗口不会批准，动作会留在「待审批」里。", .english: "Closing this sheet does not approve it; the action stays pending."],

        .agentApprovalTierSection: [.simplifiedChinese: "允许方式", .english: "How long to allow"],
        .agentApprovalTierOnce: [.simplifiedChinese: "仅这一次", .english: "Just this once"],
        .agentApprovalTierSession: [.simplifiedChinese: "本会话内允许", .english: "Allow for this session"],
        .agentApprovalTierAlways: [.simplifiedChinese: "总是允许", .english: "Always allow"],
        .agentApprovalTierMenu: [.simplifiedChinese: "允许方式…", .english: "Allow…"],
        .agentApprovalTierAlwaysConsequence: [.simplifiedChinese: "以后这类操作不再询问；可在「设置 → 智能体 → 运行策略 → 已授权的操作」里改回。", .english: "You won't be asked again for this kind of action; change it back in Settings → Agent → Runtime → Granted actions."],
        .agentApprovalTierScopeHint: [.simplifiedChinese: "只对「%@」生效，同工具的其它目标仍会询问。", .english: "Covers only “%@”; other targets of the same tool still ask."],
        .agentApprovalTierBlocked: [.simplifiedChinese: "删除、对外发送这类操作不可逆，每次都要确认（不能选「本会话内」「总是允许」）。", .english: "Deletes and outbound sends can't be undone, so they are confirmed every time — the session and always options don't apply."],
        .agentApprovalGrantsSection: [.simplifiedChinese: "已授权的操作", .english: "Granted actions"],
        .agentApprovalGrantsEmpty: [.simplifiedChinese: "还没有长期授权：每次这类操作都会再问一次。", .english: "No standing grants yet: every such action asks again."],
        .agentApprovalGrantsSession: [.simplifiedChinese: "本会话内", .english: "This session"],
        .agentApprovalGrantsAlways: [.simplifiedChinese: "全局（跨重启）", .english: "Everywhere (survives restart)"],
        .agentApprovalGrantsRevoke: [.simplifiedChinese: "撤销", .english: "Revoke"],
        .agentApprovalGrantsRevokeAll: [.simplifiedChinese: "全部撤销", .english: "Revoke all"],
        .agentApprovalGrantRevoked: [.simplifiedChinese: "已撤销：这类操作会重新询问。", .english: "Revoked: this kind of action asks again."],
        .agentApprovalGrantSaveFailed: [.simplifiedChinese: "授权没能写进设置：%@", .english: "Couldn't save the grant: %@"],

        .agentGuardSection: [.simplifiedChinese: "只读模式与白名单", .english: "Read-only mode & allowlist"],
        .agentReadOnlyMode: [.simplifiedChinese: "只读模式（推荐）", .english: "Read-only mode (recommended)"],
        .agentReadOnlyHint: [.simplifiedChinese: "开启后，智能体发起的写操作 / DDL 一律被拒绝并给出可读原因。", .english: "When on, agent-initiated writes and DDL are refused with a readable reason."],
        .agentAllowlist: [.simplifiedChinese: "白名单（免审批的语句类别）", .english: "Allowlist (kinds exempt from approval)"],
        .agentAllowlistHint: [.simplifiedChinese: "白名单只免除审批，不能突破只读模式；无法归类的语句永远需要审批。", .english: "The allowlist only exempts kinds from approval and never bypasses read-only mode; unclassified statements always need approval."],
        .agentGuardSave: [.simplifiedChinese: "保存策略", .english: "Save policy"],
        .agentGuardSaved: [.simplifiedChinese: "已保存只读模式与白名单。", .english: "Read-only mode and allowlist saved."],
        .agentGuardWritesWarning: [.simplifiedChinese: "只读模式已关闭：智能体可以发起写操作 / DDL，每次仍需逐次批准。", .english: "Read-only mode is off: the agent may request writes/DDL, each still approved one by one."],
        .agentPermissionReadOnlyConnection: [.simplifiedChinese: "这条连接标了只读（FR-CONN-17）：智能体不能在这里执行写语句或结构变更，批准也不放行 —— 要写入请改用非只读的连接。语句：%@", .english: "This connection is marked read-only (FR-CONN-17): the agent cannot run writes or schema changes here and approval cannot bypass it. Switch to a non-read-only connection to write. Statement: %@"],
        .agentPermissionMissingCapability: [.simplifiedChinese: "这条语句要的权限当前连接上没有：%@（本机探测结论 = 不可以，FR-META-11）。请求在发起前就被客户端拦下了 —— 请在服务端授权后重试，或换一个有权限的连接。语句：%@", .english: "This statement needs a privilege the current connection does not have: %@ (the local probe says no, FR-META-11). The client stopped the request before it was sent — grant it on the server or use a connection that has it. Statement: %@"],
        .agentPermissionCapabilityCreateDatabase: [.simplifiedChinese: "建库 / 删库 / 改库", .english: "create, drop or alter databases"],

        .agentKindReadQuery: [.simplifiedChinese: "只读查询", .english: "Read-only query"],
        .agentKindDataChange: [.simplifiedChinese: "数据变更", .english: "Data change"],
        .agentKindSchemaChange: [.simplifiedChinese: "结构变更", .english: "Schema change"],
        .agentKindPrivilegeChange: [.simplifiedChinese: "权限变更", .english: "Privilege change"],
        .agentKindSessionControl: [.simplifiedChinese: "会话 / 事务控制", .english: "Session/transaction control"],
        .agentKindUnknown: [.simplifiedChinese: "无法识别的语句", .english: "Unrecognized statement"],
        .agentOutcomeGenerated: [.simplifiedChinese: "已生成（未执行）", .english: "Generated (not run)"],
        .agentOutcomeDenied: [.simplifiedChinese: "被护栏拒绝", .english: "Refused by guardrail"],
        .agentOutcomePendingApproval: [.simplifiedChinese: "待批准", .english: "Pending approval"],
        .agentOutcomeApproved: [.simplifiedChinese: "已批准", .english: "Approved"],
        .agentOutcomeRejected: [.simplifiedChinese: "已拒绝", .english: "Rejected"],
        .agentOutcomeExpired: [.simplifiedChinese: "已失效", .english: "Expired"],
        .agentOutcomeExecuted: [.simplifiedChinese: "已执行", .english: "Executed"],
        .agentOutcomeFailed: [.simplifiedChinese: "执行失败", .english: "Failed"],
        .agentRiskLow: [.simplifiedChinese: "低", .english: "Low"],
        .agentRiskElevated: [.simplifiedChinese: "较高", .english: "Elevated"],
        .agentRiskDestructive: [.simplifiedChinese: "高危", .english: "Destructive"],
        .toolbarSafety: [.simplifiedChinese: "防护", .english: "Safety"],
        .connectionFormGroup: [.simplifiedChinese: "分组 / 文件夹（可留空）", .english: "Group / folder (optional)"],
        .connectionFormGroupExisting: [.simplifiedChinese: "已有分组：%@", .english: "Existing groups: %@"],
        .connectionFormURLImport: [.simplifiedChinese: "从连接 URL 导入（postgres://…）", .english: "Import from a connection URL (postgres://…)"],
        .connectionFormURLPlaceholder: [.simplifiedChinese: "粘贴 postgres://user:pass@host:5432/dbname?sslmode=require", .english: "Paste postgres://user:pass@host:5432/dbname?sslmode=require"],
        .connectionFormURLImportAction: [.simplifiedChinese: "导入并填充表单", .english: "Import and fill in"],
        .connectionFormURLImported: [.simplifiedChinese: "已按 URL 填充：%@（密码已填入，保存后写入凭据）", .english: "Filled from URL: %@ (password filled in; stored when you save)"],
        .connectionFormURLIgnored: [.simplifiedChinese: "已忽略不支持的参数：%@", .english: "Ignored unsupported parameters: %@"],
        .connectionFormURLFailed: [.simplifiedChinese: "URL 解析失败：%@", .english: "Could not parse the URL: %@"],
        .connectionSettingsTitle: [.simplifiedChinese: "连接设置", .english: "Connection settings"],
        .connectionSettingsKeepAliveSection: [.simplifiedChinese: "连接保活", .english: "Keep-alive"],
        .connectionSettingsKeepAliveToggle: [.simplifiedChinese: "空闲时发送心跳（只有确实空闲够久才发，正在用的连接不打扰）", .english: "Send a heartbeat when idle (only when genuinely idle — connections in use are left alone)"],
        .connectionSettingsKeepAliveInterval: [.simplifiedChinese: "间隔：%d 秒", .english: "Interval: %d s"],
        .connectionSettingsKeepAliveLowerBound: [.simplifiedChinese: "下限 5 秒 —— 再密就不是保活，而是刷屏", .english: "Minimum 5 s — anything tighter is spam, not keep-alive"],
        .connectionSettingsKeepAliveHint: [.simplifiedChinese: "心跳是 `SELECT 1`（只读、无副作用）；失败只如实记录，不会据此断开连接", .english: "The heartbeat is `SELECT 1` (read-only, no side effects); a failure is recorded and never used to drop the connection"],
        .connectionSettingsKeepAliveNever: [.simplifiedChinese: "本次运行还没有发过心跳", .english: "No heartbeat sent in this run yet"],
        .connectionSettingsKeepAliveStatus: [.simplifiedChinese: "本次运行：成功 %d 次 / 失败 %d 次", .english: "This run: %d succeeded / %d failed"],
        .connectionSettingsKeepAliveUnhealthy: [.simplifiedChinese: "最近一次心跳失败：%@", .english: "Last heartbeat failed: %@"],
        .menuConnectionSettings: [.simplifiedChinese: "连接设置…", .english: "Connection Settings…"],
        .databaseStatsTitle: [.simplifiedChinese: "数据库统计", .english: "Database statistics"],
        .databaseStatsRefresh: [.simplifiedChinese: "刷新", .english: "Refresh"],
        .databaseStatsTableSizes: [.simplifiedChinese: "表大小（降序，前 20）", .english: "Table sizes (largest 20)"],
        .databaseStatsIndexHit: [.simplifiedChinese: "索引命中（按扫描，前 20）", .english: "Index usage (by scans, top 20)"],
        .databaseStatsConnections: [.simplifiedChinese: "连接状态", .english: "Connections by state"],
        .databaseStatsCacheHit: [.simplifiedChinese: "缓存命中", .english: "Cache hit rate"],
        .databaseStatsCacheDetail: [.simplifiedChinese: "命中 %lld / 读取 %lld", .english: "%lld hits / %lld reads"],
        .databaseStatsUnsupported: [.simplifiedChinese: "%@ 方言暂不支持数据库统计", .english: "Database statistics are not supported for the %@ dialect"],
        .databaseStatsEmpty: [.simplifiedChinese: "还没有采集到任何指标", .english: "No metrics collected yet"],
        .databaseStatsEmptySection: [.simplifiedChinese: "暂无数据（可能是权限不足，或该库/该指标没有内容）", .english: "No data (insufficient privileges, or nothing to report for this database/metric)"],
        .databaseStatsNoScans: [.simplifiedChinese: "无扫描数据", .english: "No scan data"],
        .databaseStatsLoading: [.simplifiedChinese: "正在采集…", .english: "Collecting…"],
        .databaseStatsFailure: [.simplifiedChinese: "统计失败：%@", .english: "Could not collect statistics: %@"],
        .slowQueryTitle: [.simplifiedChinese: "慢查询排行", .english: "Slow query ranking"],
        .slowQueryRefresh: [.simplifiedChinese: "刷新", .english: "Refresh"],
        .slowQuerySortLabel: [.simplifiedChinese: "排序", .english: "Sort"],
        .slowQuerySortTotal: [.simplifiedChinese: "总耗时", .english: "Total time"],
        .slowQuerySortMean: [.simplifiedChinese: "平均耗时", .english: "Mean time"],
        .slowQuerySortCalls: [.simplifiedChinese: "调用次数", .english: "Calls"],
        .slowQueryLoading: [.simplifiedChinese: "正在读取…", .english: "Reading…"],
        .slowQueryEmpty: [.simplifiedChinese: "这个实例上还没有被统计到的语句（扩展刚装好时是正常的：要跑过语句才有行）", .english: "No statements recorded yet (normal right after installing the extension: rows appear once statements run)"],
        .slowQueryInserted: [.simplifiedChinese: "已放进编辑器（未执行）", .english: "Put in the editor (not executed)"],
        .slowQueryUnsupported: [.simplifiedChinese: "%@ 方言没有 pg_stat_statements 这一类语句统计", .english: "%@ has no pg_stat_statements-style statement statistics"],
        .slowQueryVersionUnknown: [.simplifiedChinese: "拿不到服务器主版本，无法确定列名（PostgreSQL 13 起 total_time 改名为 total_exec_time）—— 先连上再刷新", .english: "Server major version unknown, so column names cannot be chosen (PostgreSQL 13 renamed total_time to total_exec_time). Connect first, then refresh"],
        .slowQueryMissingTitle: [.simplifiedChinese: "没有装语句统计扩展", .english: "Statement statistics extension is not installed"],
        .slowQueryHint: [.simplifiedChinese: "点任意一行把语句原文放进编辑器（不执行）", .english: "Click a row to put its statement in the editor (not executed)"],
        .slowQueryCalls: [.simplifiedChinese: "调用 %lld 次", .english: "%lld calls"],
        .slowQueryTotal: [.simplifiedChinese: "总耗时 %@", .english: "Total %@"],
        .slowQueryMean: [.simplifiedChinese: "平均 %@", .english: "Mean %@"],
        .appearanceTerminalSection: [.simplifiedChinese: "终端", .english: "Terminal"],
        .appearanceThemeSection: [.simplifiedChinese: "主题", .english: "Theme"],
        .appearanceThemeHint: [.simplifiedChinese: "跟随系统时，界面随系统外观切换；锁定后整个应用固定深浅。终端配色可以单独覆盖（见下面「终端」一段）。", .english: "Follow system switches the whole app with the system appearance; locking fixes it to light or dark. The terminal palette can override this separately (see the Terminal section below)."],
        .appearanceFontSection: [.simplifiedChinese: "字体（等宽）", .english: "Font (monospace)"],
        .appearanceMonoFamily: [.simplifiedChinese: "等宽字体", .english: "Monospace family"],
        .appearanceMonoSystem: [.simplifiedChinese: "系统等宽", .english: "System monospace"],
        .appearanceMonoSize: [.simplifiedChinese: "等宽字号：%d pt", .english: "Monospace size: %d pt"],
        .appearanceMonoFallback: [.simplifiedChinese: "「%@」在当前系统不可用，已回落到系统等宽（偏好里仍保留你的选择，换台机器装了它就会生效）", .english: "%@ is not available on this system, so the system monospace font is used. Your choice is kept, and takes effect on a machine that has it."],
        .appearanceMonoHint: [.simplifiedChinese: "用于编辑器与终端（结果表格的数值列仍用系统的等宽数字字体，以保证小数点对齐）；终端字号在下面单独设置。", .english: "Used by the editor and the terminal (numeric result columns keep the system monospaced-digit font so decimals line up). The terminal size is set separately below."],
        .appearanceMonoFamilyCustom: [.simplifiedChinese: "或直接输入字体族名", .english: "Or type a family name"],
        .appearanceMonoApply: [.simplifiedChinese: "应用", .english: "Apply"],
        .appearanceMonoEffective: [.simplifiedChinese: "当前使用：%@", .english: "In use: %@"],
        .appearanceMonoNotMonospaced: [.simplifiedChinese: "「%@」存在但不是等宽字体：列会对不齐、终端格子会错，因此仍用系统等宽。请换一个等宽族。", .english: "%@ exists but is not monospaced — columns would misalign and the terminal grid would break, so the system monospace font is used instead. Please pick a monospaced family."],
        .terminalAppearanceFollowSystem: [.simplifiedChinese: "跟随系统", .english: "Follow system"],
        .terminalAppearanceAlwaysDark: [.simplifiedChinese: "总是深色", .english: "Always dark"],
        .terminalAppearanceAlwaysLight: [.simplifiedChinese: "总是浅色", .english: "Always light"],
        .terminalFontSizeLabel: [.simplifiedChinese: "终端字号：%d pt", .english: "Terminal font size: %d pt"],
        .terminalFontSizeHint: [.simplifiedChinese: "字号独立于界面设置；改动会重建字符网格，并让 shell 按新列数重新分栏。", .english: "Independent of the UI font size. Changing it rebuilds the character grid and tells the shell to re-wrap at the new column count."],
        .terminalPreviewHint: [.simplifiedChinese: "预览（真实色板，随上面的选择立即变化）", .english: "Preview (the real palette — updates as you choose)"],
        .terminalPreviewNormal: [.simplifiedChinese: "常规色", .english: "Normal"],
        .terminalPreviewBright: [.simplifiedChinese: "亮色", .english: "Bright"],
        .terminalPreviewDim: [.simplifiedChinese: "暗淡", .english: "Dim"],
        .terminalPreviewSelection: [.simplifiedChinese: "选中", .english: "Selected"],
        .terminalAppearanceHint: [.simplifiedChinese: "终端可以独立于界面外观：浅色界面里配深色终端是常见偏好。", .english: "The terminal can differ from the app appearance — a dark terminal inside a light UI is a common preference."],
        .menuServerObjects: [.simplifiedChinese: "服务器级对象…", .english: "Server-level Objects…"],
        .serverObjectsTitle: [.simplifiedChinese: "服务器级对象", .english: "Server-level objects"],
        .serverObjectsHint: [.simplifiedChinese: "浏览与管理服务器级对象（角色 / 表空间 / 扩展）。写操作一律先出语句、再确认。", .english: "Browse and manage server-level objects (roles, tablespaces, extensions). Every write shows its statement first."],
        .serverObjectsRefresh: [.simplifiedChinese: "刷新", .english: "Refresh"],
        .serverObjectsLoading: [.simplifiedChinese: "正在读取…", .english: "Loading…"],
        .serverObjectsEmpty: [.simplifiedChinese: "这一类没有对象", .english: "No objects in this category"],
        .serverObjectsKindRole: [.simplifiedChinese: "角色", .english: "Roles"],
        .serverObjectsKindTablespace: [.simplifiedChinese: "表空间", .english: "Tablespaces"],
        .serverObjectsKindExtension: [.simplifiedChinese: "扩展", .english: "Extensions"],
        .serverObjectsUnsupported: [.simplifiedChinese: "%@ 不支持查看%@", .english: "%@ does not support browsing %@"],
        .serverObjectsApproximation: [.simplifiedChinese: "%@ 没有完全对应的概念，下面是近似物：", .english: "%@ has no exact equivalent — the list below is an approximation:"],
        .serverObjectsTablespaceReadOnly: [.simplifiedChinese: "表空间只做只读列出：CREATE TABLESPACE 需要超级用户权限与真实磁盘目录，本面板不提供建 / 删。", .english: "Tablespaces are read-only here: CREATE TABLESPACE needs superuser rights and a real on-disk directory, so this panel does not offer create or drop."],
        .serverObjectsCreateTitle: [.simplifiedChinese: "写操作（先预览，再确认）", .english: "Write operations (preview, then confirm)"],
        .serverObjectsNamePlaceholder: [.simplifiedChinese: "名称", .english: "Name"],
        .serverObjectsPasswordPlaceholder: [.simplifiedChinese: "口令（可留空）", .english: "Password (optional)"],
        .serverObjectsHostPlaceholder: [.simplifiedChinese: "账号主机（GBase / MySQL 用，默认通配）", .english: "Account host (GBase / MySQL only; wildcard by default)"],
        .serverObjectsSchemaPlaceholder: [.simplifiedChinese: "Schema（可留空）", .english: "Schema (optional)"],
        .serverObjectsCanLogin: [.simplifiedChinese: "可登录", .english: "Can log in"],
        .serverObjectsSuperuser: [.simplifiedChinese: "超级用户", .english: "Superuser"],
        .serverObjectsPreviewCreateRole: [.simplifiedChinese: "预览新建角色", .english: "Preview new role"],
        .serverObjectsPreviewDropRole: [.simplifiedChinese: "预览删除角色", .english: "Preview drop role"],
        .serverObjectsPreviewCreateExtension: [.simplifiedChinese: "预览安装扩展", .english: "Preview install extension"],
        .serverObjectsPreviewDropExtension: [.simplifiedChinese: "预览卸载扩展", .english: "Preview uninstall extension"],
        .serverObjectsPreview: [.simplifiedChinese: "预览", .english: "Preview"],
        .serverObjectsConfirm: [.simplifiedChinese: "执行", .english: "Execute"],
        .serverObjectsDryRunHint: [.simplifiedChinese: "预览只生成语句，不会真的执行；确认后再按「执行」。", .english: "Preview only builds the statement — nothing runs until you press Execute."],
        .serverObjectsNoPreview: [.simplifiedChinese: "还没有预览任何语句", .english: "Nothing previewed yet"],
        .serverObjectsNoSelection: [.simplifiedChinese: "先在列表里选中一个对象", .english: "Select an object in the list first"],
        .serverObjectsExecuted: [.simplifiedChinese: "已执行：%@", .english: "Executed: %@"],
        .serverObjectsRejected: [.simplifiedChinese: "已拒绝：%@", .english: "Rejected: %@"],
        .serverObjectsFailure: [.simplifiedChinese: "操作失败：%@", .english: "Operation failed: %@"],
        .serverObjectsRisk: [.simplifiedChinese: "风险等级：%@", .english: "Risk level: %@"],
        .serverObjectsRiskElevated: [.simplifiedChinese: "需确认", .english: "Needs confirmation"],
        .serverObjectsRiskDestructive: [.simplifiedChinese: "不可逆（高危）", .english: "Irreversible (high risk)"],
        .serverObjectsConfirmCreate: [.simplifiedChinese: "确认执行这条语句？", .english: "Execute this statement?"],
        .serverObjectsConfirmDestructive: [.simplifiedChinese: "这是不可逆操作，确认执行？", .english: "This cannot be undone. Execute anyway?"],
        .serverObjectsWarnings: [.simplifiedChinese: "提醒", .english: "Notes"],
        .schemaDiffTitle: [.simplifiedChinese: "Schema 对比与同步", .english: "Schema diff and sync"],
        .schemaDiffHint: [.simplifiedChinese: "源 = 期望结构，目标 = 要被同步的库。默认只做加法与安全修改；删除必须显式打开。生成的脚本只会打开在编辑器里，由你确认后再执行。", .english: "Source is the desired structure, target is the database to be synced. By default only additions and safe changes are made; dropping requires an explicit opt-in. The generated script is only opened in the editor — you decide whether to run it."],
        .schemaDiffSource: [.simplifiedChinese: "期望结构（源）", .english: "Desired structure (source)"],
        .schemaDiffTarget: [.simplifiedChinese: "目标库", .english: "Target database"],
        .schemaDiffDatabase: [.simplifiedChinese: "数据库", .english: "Database"],
        .schemaDiffSchema: [.simplifiedChinese: "模式（Schema）", .english: "Schema"],
        .schemaDiffAllowDrop: [.simplifiedChinese: "允许删除（DROP，破坏性）", .english: "Allow drops (destructive)"],
        .schemaDiffCompare: [.simplifiedChinese: "对比", .english: "Compare"],
        .schemaDiffIdentical: [.simplifiedChinese: "两边结构一致，没有差异", .english: "Both sides are identical — no differences"],
        .schemaDiffMissingInTarget: [.simplifiedChinese: "目标缺这张表 → 会 CREATE", .english: "Missing in target → will be created"],
        .schemaDiffExtraInTarget: [.simplifiedChinese: "目标多这张表（默认不动）", .english: "Extra in target (left alone by default)"],
        .schemaDiffChanged: [.simplifiedChinese: "结构不同", .english: "Structure differs"],
        .schemaDiffSkipped: [.simplifiedChinese: "因未允许删除而跳过：%d 处", .english: "Skipped because drops are not allowed: %d"],
        .schemaDiffStatements: [.simplifiedChinese: "将对目标库执行的语句（%d 条）", .english: "Statements to run against the target (%d)"],
        .schemaDiffNoStatements: [.simplifiedChinese: "没有需要执行的语句", .english: "No statements to run"],
        .schemaDiffCopied: [.simplifiedChinese: "已复制", .english: "Copied"],
        .erDiagramTitle: [.simplifiedChinese: "ER 图 / 关系图", .english: "ER Diagram"],
        .menuERDiagram: [.simplifiedChinese: "ER 图…", .english: "ER Diagram…"],
        .erDiagramHint: [.simplifiedChinese: "由外键元数据生成：被引用的一方在上层，箭头指向被引用的表。只读元数据，不执行任何语句；可复制成 Mermaid / DOT 或导出文件。", .english: "Built from foreign-key metadata: referenced tables sit above, arrows point at the referenced table. Metadata only — no statements are executed. Copy as Mermaid / DOT or export to a file."],
        .erDiagramSchema: [.simplifiedChinese: "模式名", .english: "Schema"],
        .erDiagramGenerate: [.simplifiedChinese: "生成", .english: "Generate"],
        .erDiagramCopyMermaid: [.simplifiedChinese: "复制 Mermaid", .english: "Copy Mermaid"],
        .erDiagramCopyDOT: [.simplifiedChinese: "复制 DOT", .english: "Copy DOT"],
        .erDiagramExport: [.simplifiedChinese: "导出…", .english: "Export…"],
        .erDiagramEmpty: [.simplifiedChinese: "这个 schema 里没有外键关系（ER 图只画有约束的表）。", .english: "No foreign keys in this schema (the diagram only shows tables with constraints)."],
        .erDiagramMoreColumns: [.simplifiedChinese: "…还有 %d 列", .english: "…%d more columns"],
        .erDiagramSummary: [.simplifiedChinese: "%d 张表 · %d 条外键", .english: "%d tables · %d foreign keys"],
        .erDiagramCyclic: [.simplifiedChinese: "互相引用（已放到最后一层）：%@", .english: "Cyclic references (placed on the last layer): %@"],
        .erDiagramZoomIn: [.simplifiedChinese: "放大", .english: "Zoom in"],
        .erDiagramZoomOut: [.simplifiedChinese: "缩小", .english: "Zoom out"],
        .erDiagramFit: [.simplifiedChinese: "复位", .english: "Reset view"],
        .erDiagramExported: [.simplifiedChinese: "已导出：%@", .english: "Exported: %@"],
        .egressFilterAllTabs: [.simplifiedChinese: "全部页签", .english: "All tabs"],
        .browserDownloadStarted: [.simplifiedChinese: "开始下载：%@", .english: "Downloading: %@"],
        .browserDownloadFinished: [.simplifiedChinese: "已下载到 %@", .english: "Downloaded to %@"],
        .browserDownloadFailed: [.simplifiedChinese: "下载失败（%@）：%@", .english: "Download failed (%@): %@"],
        .inlineEditNoPrimaryKey: [.simplifiedChinese: "这张表没有主键：改 / 删需要主键才能定位到具体某一行。", .english: "This table has no primary key: updates and deletes need one to target a specific row."],
        .inlineEditNoPrimaryKeyWhy: [.simplifiedChinese: "用「所有列都相等」当条件会一次改掉多行（NULL 比较、重复行都会咬人），所以这里直接拒绝。", .english: "Matching on “all columns equal” would hit several rows at once (NULL comparisons and duplicate rows both bite), so this is refused outright."],
        .inlineEditRowNotInResult: [.simplifiedChinese: "行号 %d 不在当前结果集里（结果集可能已刷新）", .english: "Row %d is not in the current result set (it may have been refreshed)"],
        .inlineEditMissingKeyColumn: [.simplifiedChinese: "结果集里找不到主键列 %@，无法定位行", .english: "The primary-key column %@ is missing from the result set, so the row cannot be located"],
        .inlineEditNullKeyValue: [.simplifiedChinese: "第 %d 行的主键 %@ 为空，无法定位", .english: "Row %d has a NULL primary key (%@), so the row cannot be located"],
        .cellSummaryEmpty: [.simplifiedChinese: "空字符串", .english: "Empty string"],
        .cellSummaryJsonObject: [.simplifiedChinese: "JSON 对象", .english: "JSON object"],
        .cellSummaryJsonArray: [.simplifiedChinese: "JSON 数组", .english: "JSON array"],
        .cellSummaryBinary: [.simplifiedChinese: "二进制 %d 字节", .english: "Binary, %d bytes"],
        .cellSummaryScalarJSON: [.simplifiedChinese: "JSON 标量", .english: "JSON scalar"],
        .cellSummaryText: [.simplifiedChinese: "文本", .english: "Text"],
        .cellSummaryCharacters: [.simplifiedChinese: "%d 字符", .english: "%d characters"],
        .cellSummaryLines: [.simplifiedChinese: "%d 行", .english: "%d lines"],
        .cellSummaryTruncated: [.simplifiedChinese: "已截断", .english: "Truncated"],
        .schemaDiffCopy: [.simplifiedChinese: "复制脚本", .english: "Copy script"],
        .schemaDiffOpenInTab: [.simplifiedChinese: "在新查询页签打开", .english: "Open in a new query tab"],
        .schemaDiffFailed: [.simplifiedChinese: "对比失败：%@", .english: "Comparison failed: %@"],
        .schemaDiffPickConnections: [.simplifiedChinese: "请先选好两侧连接（默认已带上当前连接）", .english: "Pick both connections first (the current connection is pre-selected)"],
        .schemaDiffLoading: [.simplifiedChinese: "正在抓取两侧结构…", .english: "Reading both structures…"],
        .resultJumpToReferencedRow: [.simplifiedChinese: "跳到被引用行…", .english: "Jump to referenced row…"],
        .fkJumpTitle: [.simplifiedChinese: "跳到被引用行", .english: "Jump to referenced row"],
        .fkJumpSource: [.simplifiedChinese: "来源：%@ 的 %@ = %@", .english: "From: %@ . %@ = %@"],
        .fkJumpPickTarget: [.simplifiedChinese: "这一列被多条外键引用，选一个目标：", .english: "This column is referenced by more than one foreign key — pick a target:"],
        .fkJumpNoForeignKey: [.simplifiedChinese: "这一列没有外键（%@），没有可跳转的目标", .english: "Column %@ has no foreign key — nothing to jump to"],
        .fkJumpUnknownTable: [.simplifiedChinese: "这张结果不是从某张表浏览出来的（手写 SQL），无法判断外键；请先用对象树的「浏览数据」打开表", .english: "This result did not come from browsing a table (it is ad-hoc SQL), so foreign keys cannot be resolved. Open the table with Browse data first"],
        .fkJumpNullValue: [.simplifiedChinese: "单元格 %@ 是 NULL，没有可跳转的值", .english: "Cell %@ is NULL — there is no value to jump with"],
        .fkJumpStatus: [.simplifiedChinese: "跳到 %@（%@ = %@）", .english: "Jumped to %@ (%@ = %@)"],
        .fkJumpFailed: [.simplifiedChinese: "读取外键失败：%@", .english: "Could not read foreign keys: %@"],
        .backupRestoreTitle: [.simplifiedChinese: "备份 / 恢复", .english: "Backup / restore"],
        .backupRestoreHint: [.simplifiedChinese: "封装 `pg_dump` / `pg_restore` / `pg_dumpall`：执行前先比工具与服务端主版本，不兼容就提前拦下并说明原因与办法", .english: "Wraps pg_dump / pg_restore / pg_dumpall. Tool and server major versions are compared before running; incompatible pairs are stopped early with a reason and a remedy"],
        .backupRestoreKindDump: [.simplifiedChinese: "单库备份", .english: "Dump one database"],
        .backupRestoreKindDumpAll: [.simplifiedChinese: "集群备份（含角色）", .english: "Dump the cluster"],
        .backupRestoreKindRestore: [.simplifiedChinese: "恢复到库", .english: "Restore into a database"],
        .backupRestoreFormat: [.simplifiedChinese: "格式", .english: "Format"],
        .backupRestoreArchive: [.simplifiedChinese: "归档文件", .english: "Archive file"],
        .backupRestoreChoose: [.simplifiedChinese: "选择…", .english: "Choose…"],
        .backupRestoreTool: [.simplifiedChinese: "工具路径（PATH 里常常没有 pg_dump）", .english: "Tool path (pg_dump is often not on PATH)"],
        .backupRestoreCheck: [.simplifiedChinese: "检查工具兼容性", .english: "Check tool compatibility"],
        .backupRestoreRun: [.simplifiedChinese: "执行", .english: "Run"],
        .backupRestoreCommandPreview: [.simplifiedChinese: "将执行的命令（密码写成 ***）", .english: "Command to run (password shown as ***)"],
        .backupSandboxHint: [.simplifiedChinese: "起外部程序失败：沙箱下不允许直接启动 `pg_dump` 等工具。请改用默认构建（`./Scripts/build-app.sh`，不要加 `DOYAH_SANDBOX=1`），或用命令行 `doyah backup`。", .english: "Failed to launch the external tool: the sandbox does not allow spawning pg_dump. Use the default build (`./Scripts/build-app.sh`, without `DOYAH_SANDBOX=1`) or the CLI (doyah backup)."],
        .backupRestoreTargetDatabase: [.simplifiedChinese: "目标库（恢复到哪一个库）", .english: "Target database (where to restore)"],
        .backupRestoreTargetDatabaseHint: [.simplifiedChinese: "留空表示用当前连接的库；恢复必须知道目标库，不知道就不会执行。", .english: "Leave empty to use the connected database; a restore always needs an explicit target, so nothing runs without one."],
        .backupRestoreSection: [.simplifiedChinese: "分段（失败可从没做完的那一段续跑）", .english: "Sections (a failure can resume at the unfinished one)"],
        .backupRestoreSectionAll: [.simplifiedChinese: "一次完成（不分段）", .english: "All at once (no sections)"],
        .backupRestoreSectionPreData: [.simplifiedChinese: "仅结构（pre-data）", .english: "Structure only (pre-data)"],
        .backupRestoreSectionData: [.simplifiedChinese: "仅数据（data）", .english: "Data only (data)"],
        .backupRestoreSectionPostData: [.simplifiedChinese: "仅索引与约束（post-data）", .english: "Indexes and constraints only (post-data)"],
        .backupRestoreClean: [.simplifiedChinese: "先清理同名对象（--clean）", .english: "Drop same-named objects first (--clean)"],
        .backupRestoreJobsLabel: [.simplifiedChinese: "并行数（--jobs）：%d", .english: "Parallel jobs (--jobs): %d"],
        .backupRestoreJobsLabelOff: [.simplifiedChinese: "并行数（--jobs）：不并行", .english: "Parallel jobs (--jobs): none"],
        .backupRestoreRunRestore: [.simplifiedChinese: "开始恢复", .english: "Start restore"],
        .backupRestoreSectionStarting: [.simplifiedChinese: "==> 正在恢复：%@", .english: "==> Restoring: %@"],
        .backupRestoreSectionsDone: [.simplifiedChinese: "三段全部完成（结构 → 数据 → 索引与约束）。", .english: "All three sections finished (structure → data → indexes and constraints)."],
        .backupRestoreSectionFailed: [.simplifiedChinese: "第 %@ 段失败（退出码 %d）。", .english: "The %@ section failed (exit code %d)."],
        .backupRestoreStopped: [.simplifiedChinese: "已停在 %@ 段：后续段没有执行。", .english: "Stopped at the %@ section; later sections did not run."],
        .backupRestoreResumeLead: [.simplifiedChinese: "恢复失败不必从头再来 —— 按下面的建议从没做完的那一段接着做：", .english: "A failed restore does not start over — resume at the unfinished section as suggested below:"],
        .backupRestoreModeSectioned: [.simplifiedChinese: "逐段（结构 → 数据 → 索引与约束，失败可续跑）", .english: "Section by section (structure → data → indexes, resumable)"],
        .backupRestoreFailedUnknownSection: [.simplifiedChinese: "恢复失败，但这次没有分段，无法确定停在哪一段。", .english: "The restore failed and this run was not sectioned, so the stopping point is unknown."],
        .backupRestoreLogCommand: [.simplifiedChinese: "命令：%@", .english: "Command: %@"],
        .backupRestoreLogReason: [.simplifiedChinese: "原因：%@", .english: "Reason: %@"],
        .backupRestoreIncomplete: [.simplifiedChinese: "（还缺归档路径 / 目标库，先补齐）", .english: "(archive path / target database still missing — fill them in first)"],
        .connectionFormReadOnly: [.simplifiedChinese: "只读连接（客户端拒绝写语句）", .english: "Read-only connection (client refuses writes)"],
        .connectionFormReadOnlyHint: [.simplifiedChinese: "这是本机保护，不替代数据库权限；关闭 Safe Mode 也不会放开它", .english: "This is local protection, not a database privilege; turning Safe Mode off will not lift it"],
        .connectionFormStartupSQL: [.simplifiedChinese: "连接后自动执行（启动 SQL，分号分隔）", .english: "Run after connecting (startup SQL, semicolon separated)"],
        .connectionFormStartupSQLHint: [.simplifiedChinese: "例：`SET search_path TO public; SET statement_timeout = '5s'` —— 逐条执行，一条失败不影响其它条", .english: "e.g. `SET search_path TO public; SET statement_timeout = '5s'` — executed one by one; a failure does not stop the rest"],
        .startupSQLFailed: [.simplifiedChinese: "启动 SQL 有语句失败：%@（%@）", .english: "A startup statement failed: %@ (%@)"],
        .startupSQLRefused: [.simplifiedChinese: "启动 SQL 里有 %d 条写语句，而该连接是只读的 —— 已整体跳过", .english: "%d startup statement(s) write data but this connection is read-only — all skipped"],
        .safetyReadOnlyRefused: [.simplifiedChinese: "该连接是只读的，已拒绝执行写语句", .english: "This connection is read-only; the write statement was refused"],
        .safetySafeMode: [.simplifiedChinese: "高危语句保护", .english: "Safe mode"],
        .safetySafeModeHint: [.simplifiedChinese: "对不带条件的批量更新 / 删除、删表、清空表等，执行前先确认一次。", .english: "Confirm once before running unqualified UPDATE/DELETE, DROP or TRUNCATE."],
        .safetyConfirmAllWrites: [.simplifiedChinese: "每次写入都确认", .english: "Confirm every write"],
        .safetyConfirmTitle: [.simplifiedChinese: "这条语句有风险，确定执行？", .english: "This statement looks risky. Run it?"],
        .safetyConfirmMessage: [.simplifiedChinese: "以下是检测到的风险点：", .english: "Detected risks:"],
        .safetyConfirmRun: [.simplifiedChinese: "仍然执行", .english: "Run anyway"],
        .safetyConfirmCancel: [.simplifiedChinese: "取消", .english: "Cancel"],
        .execSourceSelection: [.simplifiedChinese: "选中片段", .english: "Selection only"],
        .execSourceWholeScript: [.simplifiedChinese: "整篇", .english: "Entire script"],
        .runScopeEmptySelection: [.simplifiedChinese: "选中的内容是空白（只有空格/换行），没有可执行的东西。建议：选中要执行的那段 SQL，或取消选中、直接跑整篇。", .english: "Nothing ran: what you selected contains only whitespace. Try selecting the SQL you want to run, or clear the selection to run the whole script."],
        .runScopeEmptyText: [.simplifiedChinese: "编辑器里还没有内容，所以这次没有执行。建议：先写一条 SQL 再运行。", .english: "Nothing ran: the editor is empty. Try: type a statement first."],

        .stateNotConnected: [.simplifiedChinese: "未连接", .english: "Not connected"],
        .stateNotExecuted: [.simplifiedChinese: "未执行", .english: "Not run"],
        .stateSelectConnectionFirst: [.simplifiedChinese: "请先在左侧选择一个连接", .english: "Select a connection in the sidebar first"],
        .stateSQLEmpty: [.simplifiedChinese: "SQL 不能为空", .english: "SQL cannot be empty"],
        .tabCloseRefusedExecuting: [.simplifiedChinese: "正在执行，先停止再关闭", .english: "Still running — stop it before closing"],
        .tabCloseConfirmUnsaved: [.simplifiedChinese: "有未保存的改动，确认关闭后可在快照里找回", .english: "Unsaved changes — closing keeps a snapshot you can reopen"],
        .tabCloseRefusedLastTab: [.simplifiedChinese: "至少保留一个查询页签", .english: "Keep at least one query tab"],
        .ddlPreviewRequired: [.simplifiedChinese: "结构脚本要先在预览里确认再执行", .english: "Review the script in the preview before running it"],
        .stateChecking: [.simplifiedChinese: "正在检查…", .english: "Checking…"],
        .stateCheckPassed: [.simplifiedChinese: "语法检查通过：已检查 %d 条语句", .english: "Syntax check passed: %d statement(s) checked"],
        .stateCheckSkipped: [.simplifiedChinese: "，跳过 %d 条（DDL / 事务等）", .english: ", %d skipped (DDL/transactions, etc.)"],
        .stateCheckFailedItem: [.simplifiedChinese: "第 %d 条语句：%@", .english: "Statement %d: %@"],
        .stateCheckMoreErrors: [.simplifiedChinese: "\n还有 %d 条错误…", .english: "\n%d more error(s)…"],
        .stateConnecting: [.simplifiedChinese: "正在连接 %@ · %@ ...", .english: "Connecting %@ · %@ ..."],
        .stateExecuting: [.simplifiedChinese: "正在执行...", .english: "Executing..."],
        .stateExecutingStatement: [.simplifiedChinese: "正在执行第 %d 条语句...", .english: "Executing statement %d..."],
        .stateStatementNoResultSet: [.simplifiedChinese: "第 %d 条语句执行成功，没有返回结果集", .english: "Statement %d succeeded with no result set"],
        .stateStatementResult: [.simplifiedChinese: "第 %d 条语句返回 %d 行 × %d 列", .english: "Statement %d returned %d rows × %d columns"],
        .stateStatementAffectedRows: [.simplifiedChinese: "第 %d 条语句影响 %d 行", .english: "Statement %d affected %d rows"],
        .stateAffectedRows: [.simplifiedChinese: "影响 %d 行", .english: "%d rows affected"],
        .stateFinishedNoResult: [.simplifiedChinese: "执行完成，无结果集，耗时 %@ 秒", .english: "Finished with no result set in %@ s"],
        .stateFinishedMulti: [.simplifiedChinese: "执行完成：%d 条语句 / %d 个结果集，耗时 %@ 秒", .english: "Finished: %d statement(s), %d result(s) in %@ s"],
        .stateRunScope: [.simplifiedChinese: "运行范围：%@ · 本次执行 %d 条语句", .english: "Run scope: %@ · running %d statement(s)"],
        .stateRunScopeSkipped: [.simplifiedChinese: "脚本共 %d 条，其余没有执行", .english: "Script has %d statement(s); the rest was not run"],
        .stateFinished: [.simplifiedChinese: "执行完成：%d 条语句，耗时 %@ 秒", .english: "Finished: %d statement(s) in %@ s"],
        .stateCancelled: [.simplifiedChinese: "已取消", .english: "Cancelled"],
        .stateCancelNotDelivered: [.simplifiedChinese: "停止未能下发到服务端：%@（该查询可能仍在运行）", .english: "Stop was not delivered to the server: %@ (the query may still be running)"],
        .stateCancelAlreadyDone: [.simplifiedChinese: "该语句已结束，无需停止", .english: "That statement already finished — nothing to stop"],
        .stateExecutionFailed: [.simplifiedChinese: "执行失败", .english: "Execution failed"],
        .stateFinishedEmpty: [.simplifiedChinese: "执行完成，无结果集", .english: "Finished with no result set"],
        .stateQueryNoResultSet: [.simplifiedChinese: "查询没有返回结果集", .english: "The query returned no result set"],
        .stateMissingPassword: [.simplifiedChinese: "连接缺少密码，请重新编辑连接并保存密码", .english: "Password missing; edit the connection and save the password"],
        .statePasswordSearched: [.simplifiedChinese: "已查找口令文件：%@", .english: "Looked for the secret file at: %@"],

        .errorInvalidConfiguration: [.simplifiedChinese: "连接配置无效：%@", .english: "Invalid connection configuration: %@"],
        .errorNotConnected: [.simplifiedChinese: "当前没有已建立的数据库连接", .english: "No database connection is established"],
        .errorNotImplemented: [.simplifiedChinese: "功能尚未实现：%@", .english: "Not implemented yet: %@"],
        .errorKeychain: [.simplifiedChinese: "凭据存储操作失败（错误码 %d）", .english: "Credential store error (code %d)"],
        .errorPersistence: [.simplifiedChinese: "本地配置读写失败：%@", .english: "Local storage error: %@"],
        .errorQueryFailed: [.simplifiedChinese: "SQL 执行失败：%@", .english: "SQL execution failed: %@"],
        .alertErrorTitle: [.simplifiedChinese: "出错了", .english: "Something Went Wrong"],

        .lintLocation: [.simplifiedChinese: "第 %d 行第 %d 列", .english: "line %d, column %d"],
        .lintBlockComment: [.simplifiedChinese: "块注释没有闭合，缺少 */", .english: "Unterminated block comment; missing */"],
        .lintString: [.simplifiedChinese: "字符串没有闭合，缺少 '", .english: "Unterminated string; missing '"],
        .lintQuotedIdentifier: [.simplifiedChinese: "双引号标识符没有闭合，缺少 \"", .english: "Unterminated quoted identifier; missing \""],
        .lintDollarQuote: [.simplifiedChinese: "dollar-quoted 字符串没有闭合，缺少 %@", .english: "Unterminated dollar-quoted string; missing %@"],
        .lintExtraCloseParen: [.simplifiedChinese: "多余的右括号 )", .english: "Unmatched closing parenthesis )"],
        .lintMissingCloseParen: [.simplifiedChinese: "左括号 ( 没有对应的右括号 )", .english: "Unmatched opening parenthesis ("],
        .toolbarOpenFileHelp: [.simplifiedChinese: "打开 SQL / 文本文件", .english: "Open a SQL/text file"],
        .toolbarSaveFileHelp: [.simplifiedChinese: "保存到文件", .english: "Save to file"],
        .toolbarSaveAs: [.simplifiedChinese: "另存为…", .english: "Save As…"],
        .toolbarEditHelp: [.simplifiedChinese: "编辑", .english: "Edit"],
        .toolbarHelpHelp: [.simplifiedChinese: "快捷键与帮助", .english: "Shortcuts & help"],
        .editMenuFind: [.simplifiedChinese: "查找…", .english: "Find…"],
        .editMenuReplace: [.simplifiedChinese: "替换…", .english: "Replace…"],
        .editMenuGoToLine: [.simplifiedChinese: "跳到行 / 列…", .english: "Go to Line/Column…"],
        .editMenuIndent: [.simplifiedChinese: "缩进选中文本（4 空格）", .english: "Indent Selection (4 spaces)"],
        .editMenuOutdent: [.simplifiedChinese: "反缩进选中文本", .english: "Outdent Selection"],
        .editMenuClear: [.simplifiedChinese: "清除查询", .english: "Clear Query"],
        .editMenuFormat: [.simplifiedChinese: "格式化 SQL", .english: "Format SQL"],
        .editMenuSelectNextOccurrence: [.simplifiedChinese: "选中下一处相同内容（多光标）", .english: "Select next occurrence (multi-cursor)"],
        .editMenuAddCursorAbove: [.simplifiedChinese: "在上方加一个光标", .english: "Add cursor above"],
        .editMenuAddCursorBelow: [.simplifiedChinese: "在下方加一个光标", .english: "Add cursor below"],
        .workspaceUnboundTab: [.simplifiedChinese: "未绑定连接", .english: "No connection"],
        .workspaceUnboundHint: [.simplifiedChinese: "未绑定连接 · 选择服务器后即可执行", .english: "No connection · choose a server to run"],
        .fileOpenFailed: [.simplifiedChinese: "打开文件失败：%@", .english: "Failed to open file: %@"],
        .fileSaveFailed: [.simplifiedChinese: "保存文件失败：%@", .english: "Failed to save file: %@"],
        .fileSaved: [.simplifiedChinese: "已保存：%@", .english: "Saved: %@"],
        .goToLineTitle: [.simplifiedChinese: "跳到行 / 列", .english: "Go to Line/Column"],
        .goToLineLine: [.simplifiedChinese: "行号", .english: "Line"],
        .goToLineColumn: [.simplifiedChinese: "列号（可选）", .english: "Column (optional)"],
        .goToLineInvalid: [.simplifiedChinese: "行号无效", .english: "Invalid line number"],
        .goToLineConfirm: [.simplifiedChinese: "跳转", .english: "Go"],
        .helpPlaceholder: [.simplifiedChinese: "帮助内容待补充", .english: "Help content coming soon"],
        .helpShortcutsTitle: [.simplifiedChinese: "快捷键", .english: "Keyboard shortcuts"],
        .treeActionBrowseRows: [.simplifiedChinese: "浏览前 %d 行", .english: "Browse first %d rows"],
        .treeActionSelectTemplate: [.simplifiedChinese: "生成 SELECT 模板", .english: "Generate SELECT template"],
        .treeActionInsertTemplate: [.simplifiedChinese: "生成 INSERT 模板", .english: "Generate INSERT template"],
        .treeActionCopyQualifiedName: [.simplifiedChinese: "复制限定名", .english: "Copy qualified name"],
        .treeActionCopyColumnName: [.simplifiedChinese: "复制列名", .english: "Copy column name"],

        .treeActionBrowseWithCondition: [.simplifiedChinese: "按条件浏览…", .english: "Browse with Condition…"],
        .treeActionViewDDL: [.simplifiedChinese: "查看建表 DDL", .english: "View CREATE TABLE DDL"],
        .treeActionTruncate: [.simplifiedChinese: "生成清空语句（TRUNCATE）", .english: "Generate TRUNCATE statement"],
        .treeActionDrop: [.simplifiedChinese: "生成删除语句（DROP）", .english: "Generate DROP statement"],
        .treeActionUnavailable: [.simplifiedChinese: "该操作需要先加载表结构，或对该节点不可用。", .english: "This action needs the table structure to be loaded, or does not apply to this node."],
        .objectTreeCopied: [.simplifiedChinese: "已复制：%@", .english: "Copied: %@"],
        .objectTreeOpenedInNewTab: [.simplifiedChinese: "已在新页签中生成语句（未执行）。", .english: "Statement generated in a new tab (not executed)."],
        .planTitle: [.simplifiedChinese: "执行计划", .english: "Execution plan"],
        .planRun: [.simplifiedChinese: "分析", .english: "Analyze"],
        .planAnalyze: [.simplifiedChinese: "执行 ANALYZE", .english: "Run ANALYZE"],
        .planAnalyzeWarning: [.simplifiedChinese: "⚠️ ANALYZE 会真正执行这条语句（含写操作），不只是查看计划。", .english: "⚠️ ANALYZE actually executes the statement (including writes), it does not just show the plan."],
        .planBuffers: [.simplifiedChinese: "含缓冲区统计 BUFFERS", .english: "Include BUFFERS"],
        .planFormatJSON: [.simplifiedChinese: "使用 JSON 格式", .english: "Use JSON format"],
        .planSummary: [.simplifiedChinese: "摘要", .english: "Summary"],
        .planTree: [.simplifiedChinese: "计划树", .english: "Plan tree"],
        .planRaw: [.simplifiedChinese: "原始输出", .english: "Raw output"],
        .planEmpty: [.simplifiedChinese: "还没有计划。点「分析」查看当前语句的执行计划。", .english: "No plan yet. Press Analyze to inspect the current statement."],
        .planUnsupported: [.simplifiedChinese: "当前语句不适合做执行计划（只支持 SELECT / INSERT / UPDATE / DELETE / WITH / VALUES / TABLE）。", .english: "This statement cannot be explained (only SELECT / INSERT / UPDATE / DELETE / WITH / VALUES / TABLE)."],
        .planMultipleStatements: [.simplifiedChinese: "编辑器里有 %d 条语句，只分析了第一条。", .english: "The editor has %d statements; only the first was analyzed."],
        .planFailed: [.simplifiedChinese: "获取执行计划失败：%@", .english: "Failed to get the execution plan: %@"],
        .toolbarPlanHelp: [.simplifiedChinese: "执行计划（EXPLAIN）", .english: "Execution plan (EXPLAIN)"],
        .planSequentialScan: [.simplifiedChinese: "全表扫描", .english: "Sequential scan"],
        .connectionDeleteConfirmTitle: [.simplifiedChinese: "删除连接？", .english: "Delete connection?"],
        .connectionDeleteConfirmMessage: [.simplifiedChinese: "将删除连接「%@」以及保存在钥匙串中的密码，该操作不可撤销。", .english: "This permanently deletes “%@” and its Keychain password."],
        .resultExport: [.simplifiedChinese: "导出结果", .english: "Export Result"],
        .exportCSV: [.simplifiedChinese: "导出为 CSV…", .english: "Export as CSV…"],
        .exportCSVGB18030: [.simplifiedChinese: "导出为 CSV（GB18030，中文 Windows 直接打开）…", .english: "Export as CSV (GB18030, for Chinese Windows)…"],
        .exportEncodingNote: [.simplifiedChinese: "文本编码：%@（中文 Windows 的 Excel / WPS 可直接打开）", .english: "Text encoding: %@ (opens directly in Chinese Windows Excel / WPS)"],
        .exportXLSX: [.simplifiedChinese: "导出为 Excel（.xlsx）…", .english: "Export as Excel (.xlsx)…"],
        .exportBinaryOneShot: [.simplifiedChinese: "%：xlsx 是二进制工作簿，需要整份写完才能落盘，因此按一次性取回导出", .english: "%: an xlsx workbook must be written in one piece (it is a ZIP), so this export reads the full result set"],
        .exportJSON: [.simplifiedChinese: "导出为 JSON…", .english: "Export as JSON…"],
        .exportTSV: [.simplifiedChinese: "导出为 TSV…", .english: "Export as TSV…"],
        .exportMarkdown: [.simplifiedChinese: "导出为 Markdown 表格…", .english: "Export as Markdown Table…"],
        .exportSQLInsert: [.simplifiedChinese: "导出为 INSERT 语句…", .english: "Export as INSERT Statements…"],
        .exportSucceeded: [.simplifiedChinese: "已导出 %d 行到 %@", .english: "Exported %d rows to %@"],
        .exportFailed: [.simplifiedChinese: "导出失败：%@", .english: "Export failed: %@"],
        .exportNoData: [.simplifiedChinese: "当前结果没有可导出的数据", .english: "The current result has no data to export"],
        .exportStreamProgress: [.simplifiedChinese: "正在流式导出…已取 %d 行（%d 页）", .english: "Streaming export… %d row(s) fetched in %d page(s)"],
        .exportStreamSucceeded: [.simplifiedChinese: "已流式导出 %d 行（%d 页）到 %@", .english: "Streamed %d row(s) in %d page(s) to %@"],
        .exportStreamNoRows: [.simplifiedChinese: "流式导出没有取到任何行（查询可能已经失效或不返回结果集）。", .english: "The streaming export fetched no rows (the query may be stale or return no result set)."],
        .exportStreamNotPossible: [.simplifiedChinese: "这次导出走的是一次性方式，没有流式（原因：%1$@）。大结果集下内存会随行数增长。", .english: "This export used the one-shot path instead of streaming (reason: %1$@). Memory grows with the row count on large results."],
        .exportStreamReasonMultiStatement: [.simplifiedChinese: "页签里的 SQL 不止一条语句，服务端游标只能用于单条查询", .english: "the tab holds more than one statement, and a server cursor works on a single query only"],
        .exportStreamReasonNotQuery: [.simplifiedChinese: "语句不是查询（游标只能用于 SELECT / WITH 这类查询）", .english: "the statement is not a query (a cursor only works for SELECT / WITH and the like)"],
        .exportStreamReasonManualTransaction: [.simplifiedChinese: "当前连接处在手工事务里，而游标导出会自己开一个事务", .english: "the connection is inside a manual transaction, and a cursor export opens its own transaction"],
        .tableExportTitle: [.simplifiedChinese: "导出整表", .english: "Export Table"],
        .treeActionExportTable: [.simplifiedChinese: "导出整表…", .english: "Export Table…"],
        .tableExportUnsupported: [.simplifiedChinese: "整表导出要服务端游标逐页取数，而游标只有 PostgreSQL 有（当前连接是 %@）。这条路要求「内存不随行数增长」，把整张表读进内存的做法不能算。今天可走的替代：执行一条 SELECT * FROM <表>，再在查询页签里导出结果集。", .english: "A whole-table export streams through a server-side cursor, which only PostgreSQL has (current connection: %@). This path requires memory not to grow with row count, so reading the whole table into memory does not qualify. Today's alternative: run SELECT * FROM <table>, then export the result set from the query tab."],
        .tableExportBadName: [.simplifiedChinese: "导不出这张表：名字为空或含不可见字符（%@）。", .english: "Cannot export this table: its name is empty or contains invisible characters (%@)."],
        .tableExportRunning: [.simplifiedChinese: "正在流式导出…已取 %d 行（%d 页）", .english: "Streaming export… %d row(s) fetched in %d page(s)"],
        .tableExportDoneTitle: [.simplifiedChinese: "导出完成", .english: "Export Finished"],
        .tableExportFailedTitle: [.simplifiedChinese: "导出没成", .english: "Export Did Not Finish"],
        .tableExportRowLine: [.simplifiedChinese: "%@：%d 行 → %@", .english: "%@: %d row(s) → %@"],
        .tableExportFailedLine: [.simplifiedChinese: "%@：没导出成（%@）", .english: "%@: not exported (%@)"],
        .tableExportSummaryLine: [.simplifiedChinese: "合计：%d 张表导出成功、%d 张没成，成功部分共 %d 行", .english: "Total: %d table(s) exported, %d did not finish, %d row(s) in the exported ones"],
        .tableExportOrderNote: [.simplifiedChinese: "顺序约定：这条查询没有 ORDER BY，导出文件里的行序与界面网格不保证一致 —— 为了顺序而排序要把全量读进内存，正好毁掉流式。要固定顺序请自己写带 ORDER BY 的查询。", .english: "Row order: this query has no ORDER BY, so the order in the exported file is not guaranteed to match the grid. Sorting for order would read the whole table into memory and defeat streaming. Use your own ordered query if you need a fixed order."],
        .tableExportEmpty: [.simplifiedChinese: "表里没有行：一页都取不到，连列定义都拿不到，因此没有生成文件（不造一个空文件冒充导出成功）。", .english: "The table has no rows: not even one page came back, so no column definitions were available and no file was created (an empty file would pretend to be a successful export)."],
        .tableExportClose: [.simplifiedChinese: "关闭", .english: "Close"],
        .treeActionExportDatabase: [.simplifiedChinese: "导出整库…", .english: "Export Database…"],
        .tableExportDatabaseTitle: [.simplifiedChinese: "导出整库", .english: "Export Database"],
        .tableExportDatabaseRunning: [.simplifiedChinese: "正在整库导出：第 %d / %d 张 · %@（这张已取 %d 行）", .english: "Exporting database: %d of %d · %@ (%d row(s) so far in this table)"],
        .tableExportChooseFolder: [.simplifiedChinese: "导出到这里", .english: "Export Here"],
        .tableExportNoTables: [.simplifiedChinese: "这里没有可导出的表：%@ 下面一层没有任何表或视图（子 schema 会先展开再取，因此不会漏）。", .english: "Nothing to export here: there are no tables or views directly under %@ (nested schemas are expanded first, so nothing is skipped silently)."],
        .tableExportSkipped: [.simplifiedChinese: "另有 %d 个非表对象（序列 / 函数 / 列 / 没展开的 schema）不在整库导出的范围内。", .english: "%d non-table object(s) (sequences, functions, columns, schemas that were not expanded) are outside a whole-database export."],
        .inlineEditNoSourceTable: [.simplifiedChinese: "这个结果来自手写 SQL，无法确定来源表；改 / 删 / 加行都需要知道是哪张表。请用对象树里的「浏览数据」打开表，或在 SQL 里显式写出表名后重跑。", .english: "This result came from hand-written SQL, so its source table is unknown; editing, deleting and inserting all need to know the table. Open the table via Browse rows in the object tree, or re-run a query that names the table explicitly."],
        .inlineEditActive: [.simplifiedChinese: "编辑中：%d 处改动未提交", .english: "Editing: %d uncommitted change(s)"],
        .inlineEditAppendRow: [.simplifiedChinese: "追加一行…", .english: "Append row…"],
        .inlineEditDiscard: [.simplifiedChinese: "放弃改动", .english: "Discard changes"],
        .inlineEditPreview: [.simplifiedChinese: "预览并执行…", .english: "Preview and run…"],
        .inlineEditMarkDelete: [.simplifiedChinese: "标记删除此行", .english: "Mark this row for deletion"],
        .inlineEditUnmarkDelete: [.simplifiedChinese: "取消删除标记", .english: "Unmark deletion"],
        .inlineEditDeletedTag: [.simplifiedChinese: "待删除", .english: "to delete"],
        .inlineEditPendingCell: [.simplifiedChinese: "待提交（还没有写库）", .english: "Pending (not written yet)"],
        .inlineEditPreviewTitle: [.simplifiedChinese: "将要执行的改动（预览）", .english: "Changes that will run (preview)"],
        .inlineEditPreviewHint: [.simplifiedChinese: "下面是真正会执行的那几条语句，包在单个事务里；任何一条失败就整批回滚，预览本身不改任何数据。", .english: "These are the exact statements that will run, wrapped in one transaction; any failure rolls the whole batch back, and the preview itself changes nothing."],
        .inlineEditRefused: [.simplifiedChinese: "这批改动无法执行，理由如下：", .english: "This batch cannot run, for these reasons:"],
        .inlineEditCommit: [.simplifiedChinese: "执行", .english: "Run"],
        .inlineEditSucceeded: [.simplifiedChinese: "已提交 %d 条语句（单个事务）。结果表里仍是旧值，重跑查询即可看到最新数据。", .english: "Committed %d statement(s) in one transaction. The grid still shows the old values; re-run the query to see the new data."],
        .inlineEditRolledBack: [.simplifiedChinese: "有语句失败，整批已回滚，数据库没有被改动：%@", .english: "A statement failed, so the whole batch was rolled back and nothing was changed: %@"],
        .inlineEditPlanFailed: [.simplifiedChinese: "无法生成改动计划：%@", .english: "Could not build the change plan: %@"],
        .inlineEditManualTransaction: [.simplifiedChinese: "当前连接处在手工事务里，内联编辑需要自己的事务（否则会把你的手工事务一起提交）。请先提交或回滚手工事务。", .english: "This connection is inside a manual transaction, and an inline edit needs its own transaction (otherwise it would commit yours too). Commit or roll back the manual transaction first."],
        .inlineEditInsertTitle: [.simplifiedChinese: "追加一行", .english: "Append a row"],
        .inlineEditUnsupportedDialect: [.simplifiedChinese: "当前方言不支持读取表结构，无法安全生成 DML（主键判定拿不到）。", .english: "This dialect cannot read the table structure, so DML cannot be generated safely (primary keys are unknown)."],
        .inlineEditDiscardedOnViewChange: [.simplifiedChinese: "结果表的显示内容变了（翻页 / 排序 / 筛选）：行号的含义跟着变了，未提交的改动已放弃，以免把改动标到别的行上。", .english: "The grid now shows different rows (paging, sorting or filtering), so row numbers no longer mean the same rows; the uncommitted changes were discarded rather than shown against the wrong rows."],
        .inlineEditStatementCount: [.simplifiedChinese: "将执行 %d 条语句：", .english: "Will run %d statement(s):"],
        .inlineEditDiscarded: [.simplifiedChinese: "已退出编辑：未提交的改动已放弃，数据库没有被改动。", .english: "Left edit mode: the uncommitted changes were discarded and nothing was written."],
        .inlineEditCellHint: [.simplifiedChinese: "双击单元格改值；写 NULL（不分大小写）表示空值，清空文本写的是空串。右键可标记删除行。", .english: "Double-click a cell to edit it; NULL (any case) writes a null, while clearing the text writes an empty string. Right-click marks a row for deletion."],
        .inlineEditInsertHint: [.simplifiedChinese: "留空 = 不写这一列（交给数据库默认值）；写 NULL = 空值；写 '' = 空串。", .english: "Leave a field empty to omit the column (database default); write NULL for a null; write '' for an empty string."],
        .inlineEditInsertConfirm: [.simplifiedChinese: "加入待提交", .english: "Add to pending changes"],
        .inlineEditInsertEmpty: [.simplifiedChinese: "一行都没有填：追加行至少要写一列。", .english: "Nothing was filled in: an appended row needs at least one column."],
        .historyTitle: [.simplifiedChinese: "查询历史", .english: "Query History"],
        .historyEmpty: [.simplifiedChinese: "还没有查询历史", .english: "No query history yet"],
        .historyClear: [.simplifiedChinese: "清空历史", .english: "Clear History"],
        .historyHelp: [.simplifiedChinese: "查询历史（本机保存，可清空 / 单条删除）", .english: "Query history (stored locally; clear it or delete single entries)"],
        .historyLoadHelp: [.simplifiedChinese: "载入到当前页签", .english: "Load into current tab"],
        .historyArchive: [.simplifiedChinese: "归档", .english: "Archive"],
        .historyArchiveHelp: [.simplifiedChinese: "把这一条写入本机 SQL 归档", .english: "Write this entry to the local SQL archive"],
        .historyClearConfirmTitle: [.simplifiedChinese: "要清空全部查询历史吗？", .english: "Clear all query history?"],
        .historyClearConfirmMessage: [.simplifiedChinese: "清空后无法恢复：本机保存的历史记录会全部删掉。", .english: "This cannot be undone: every locally stored entry will be deleted."],
        .historyDeleteConfirmTitle: [.simplifiedChinese: "要删除这一条历史吗？", .english: "Delete this history entry?"],
        .historyDeleteConfirmMessage: [.simplifiedChinese: "这一条将从本机历史里移除，无法撤销。", .english: "This entry will be removed from the local history and cannot be recovered."],
        .editorCompletionHelp: [.simplifiedChinese: "补全（F5 或 Esc）", .english: "Complete (F5 or Esc)"],
        .objectTreeMenuConnect: [.simplifiedChinese: "连接", .english: "Connect"],
        .objectTreeMenuDisconnect: [.simplifiedChinese: "断开", .english: "Disconnect"],
        .objectTreeMenuEditConnection: [.simplifiedChinese: "编辑连接…", .english: "Edit Connection…"],
        .objectTreeMenuCreateDatabase: [.simplifiedChinese: "新建数据库…", .english: "New Database…"],
        .objectTreeStatusConnected: [.simplifiedChinese: "已连接：%@", .english: "Connected: %@"],
        .objectTreeStatusDisconnected: [.simplifiedChinese: "已断开：%@", .english: "Disconnected: %@"],
        .createDatabaseTitle: [.simplifiedChinese: "新建数据库", .english: "New Database"],
        .createDatabaseNamePlaceholder: [.simplifiedChinese: "数据库名", .english: "Database name"],
        .createDatabaseHint: [.simplifiedChinese: "字母或下划线开头，可含数字、下划线与 $，最多 63 个字符；名称中的特殊字符会被自动加引号。", .english: "Start with a letter or underscore; may contain digits, underscore and $; up to 63 characters. Special characters are quoted automatically."],
        .createDatabaseInvalid: [.simplifiedChinese: "数据库名不合法", .english: "Invalid database name"],
        .createDatabaseConfirm: [.simplifiedChinese: "创建", .english: "Create"],
        .createDatabaseSucceeded: [.simplifiedChinese: "已创建数据库 %@", .english: "Database %@ created"],
        .createDatabaseFailed: [.simplifiedChinese: "创建数据库失败：%@", .english: "Failed to create database: %@"],

        // 数据任务（FR-AI-05 / FR-AI-06 / FR-AI-08）
        .menuDataTask: [.simplifiedChinese: "数据任务…", .english: "Data Tasks…"],
        .dataTaskTitle: [.simplifiedChinese: "数据任务", .english: "Data Tasks"],
        .dataTaskName: [.simplifiedChinese: "任务名", .english: "Task name"],
        .dataTaskNotExecutedHint: [.simplifiedChinese: "试运行与保存都不会执行任务；真正执行时会先提交审批（只读模式下会被拒）。", .english: "Neither a dry run nor saving executes the task. A real run is submitted for approval first (and is denied in read-only mode)."],
        .dataTaskRefresh: [.simplifiedChinese: "刷新", .english: "Refresh"],
        .dataTaskNew: [.simplifiedChinese: "新建任务", .english: "New Task"],
        .dataTaskRevert: [.simplifiedChinese: "放弃改动", .english: "Revert"],
        .dataTaskSave: [.simplifiedChinese: "保存任务", .english: "Save Task"],
        .dataTaskDelete: [.simplifiedChinese: "删除任务", .english: "Delete Task"],
        .dataTaskDeleteConfirmTitle: [.simplifiedChinese: "删除数据任务？", .english: "Delete this data task?"],
        .dataTaskDeleteConfirmMessage: [.simplifiedChinese: "将删除任务「%@」及其执行历史，该操作不可撤销。", .english: "This deletes the task “%@” and its run history. It cannot be undone."],
        .dataTaskDeleted: [.simplifiedChinese: "已删除任务「%@」", .english: "Deleted task “%@”"],
        .dataTaskDeleteFailed: [.simplifiedChinese: "删除任务失败：%@", .english: "Deleting the task failed: %@"],
        .dataTaskSaved: [.simplifiedChinese: "已保存任务「%@」", .english: "Saved task “%@”"],
        .dataTaskSaveFailed: [.simplifiedChinese: "保存任务失败：%@", .english: "Saving the task failed: %@"],
        .dataTaskLoadFailed: [.simplifiedChinese: "读取数据任务失败：%@", .english: "Loading data tasks failed: %@"],
        .dataTaskSearchPlaceholder: [.simplifiedChinese: "搜索任务（名称 / specs / 表名）", .english: "Search tasks (name, specs, table)"],
        .dataTaskOnlyEnabled: [.simplifiedChinese: "只看启用", .english: "Enabled only"],
        .dataTaskListEmpty: [.simplifiedChinese: "还没有数据任务。点「新建任务」把一段规格说明变成可执行任务。", .english: "No data tasks yet. Create one to turn a spec into an executable task."],
        .dataTaskNoSelection: [.simplifiedChinese: "从左侧选择一个任务，或新建一个。", .english: "Select a task on the left, or create one."],
        .dataTaskSelectHint: [.simplifiedChinese: "选中任务后可编辑定义、试运行预览并查看执行历史。", .english: "Pick a task to edit its definition, dry-run it and inspect run history."],
        .dataTaskEnabled: [.simplifiedChinese: "启用（停用后不再排期）", .english: "Enabled (a disabled task is never scheduled)"],
        .dataTaskEnable: [.simplifiedChinese: "恢复", .english: "Enable"],
        .dataTaskDisable: [.simplifiedChinese: "停用", .english: "Disable"],
        .dataTaskDisabledHint: [.simplifiedChinese: "该任务已停用：调度器不会为它排期，手动执行仍可用。", .english: "Disabled: the scheduler will not schedule it, but you can still run it manually."],
        .dataTaskSectionSpecs: [.simplifiedChinese: "规格说明（specs）", .english: "Specification (specs)"],
        .dataTaskSpecsHint: [.simplifiedChinese: "specs 与任务定义同时留存，都是可编辑文本；改完先试运行，再保存。", .english: "Both specs and the definition are kept as editable text. Dry-run before saving."],
        .dataTaskSectionSource: [.simplifiedChinese: "数据来源", .english: "Source"],
        .dataTaskSchema: [.simplifiedChinese: "模式（schema）", .english: "Schema"],
        .dataTaskTable: [.simplifiedChinese: "表名", .english: "Table"],
        .dataTaskSourceColumns: [.simplifiedChinese: "源列（逗号或换行分隔）", .english: "Columns (comma or newline separated)"],
        .dataTaskSourceColumnsHint: [.simplifiedChinese: "留空表示全部列（*）；留空时无法使用「丢弃列」转换。", .english: "Empty means all columns (*); “drop column” cannot be used in that case."],
        .dataTaskFilter: [.simplifiedChinese: "过滤条件（WHERE 之后）", .english: "Filter (after WHERE)"],
        .dataTaskFilterHint: [.simplifiedChinese: "只写片段，不要带 WHERE 关键字与分号。", .english: "Fragment only — no WHERE keyword, no semicolon."],
        .dataTaskSectionTransformations: [.simplifiedChinese: "转换", .english: "Transformations"],
        .dataTaskAddTransformation: [.simplifiedChinese: "添加转换", .english: "Add transformation"],
        .dataTaskRemoveTransformation: [.simplifiedChinese: "移除", .english: "Remove"],
        .dataTaskTransformationColumn: [.simplifiedChinese: "源列", .english: "Column"],
        .dataTaskTransformationTargetColumn: [.simplifiedChinese: "目标列", .english: "Target column"],
        .dataTaskTransformationExpression: [.simplifiedChinese: "表达式", .english: "Expression"],
        .dataTaskTransformEmpty: [.simplifiedChinese: "还没有转换步骤：源列会原样写入目标。", .english: "No transformations: source columns are written as-is."],
        .dataTaskSectionTarget: [.simplifiedChinese: "写入目标", .english: "Target"],
        .dataTaskTargetTable: [.simplifiedChinese: "目标表", .english: "Target table"],
        .dataTaskWriteMode: [.simplifiedChinese: "写入模式", .english: "Write mode"],
        .dataTaskKeyColumns: [.simplifiedChinese: "冲突键列", .english: "Conflict keys"],
        .dataTaskKeyColumnsHint: [.simplifiedChinese: "更新插入（upsert）必须指定，用逗号分隔。", .english: "Required for upsert; comma separated."],
        .dataTaskSectionSchedule: [.simplifiedChinese: "调度", .english: "Schedule"],
        .dataTaskScheduleKind: [.simplifiedChinese: "调度方式", .english: "Schedule type"],
        .dataTaskRunAt: [.simplifiedChinese: "执行时间", .english: "Run at"],
        .dataTaskIntervalSeconds: [.simplifiedChinese: "间隔（秒）", .english: "Interval (seconds)"],
        .dataTaskStartAt: [.simplifiedChinese: "首次执行时间", .english: "First run at"],
        .dataTaskDateHint: [.simplifiedChinese: "时间格式：yyyy-MM-dd HH:mm（留空表示未设置）", .english: "Time format: yyyy-MM-dd HH:mm (empty means unset)"],
        .dataTaskSectionExport: [.simplifiedChinese: "导出目录（需授权）", .english: "Export directory (authorized)"],
        .dataTaskExportFormat: [.simplifiedChinese: "产物格式", .english: "Artifact format"],
        .dataTaskFileNameTemplate: [.simplifiedChinese: "文件名模板", .english: "File name template"],
        .dataTaskFileNameHint: [.simplifiedChinese: "可用 {task} 与 {timestamp}；路径分隔符会被剥掉。", .english: "{task} and {timestamp} are available; path separators are stripped."],
        .dataTaskChooseDirectory: [.simplifiedChinese: "选择目录…", .english: "Choose directory…"],
        .dataTaskUseStoredDirectory: [.simplifiedChinese: "使用已授权目录", .english: "Use an authorized directory"],
        .dataTaskNoStoredDirectory: [.simplifiedChinese: "还没有已授权目录", .english: "No authorized directory yet"],
        .dataTaskDirectoryGranted: [.simplifiedChinese: "导出目录：%@", .english: "Export directory: %@"],
        .dataTaskDirectoryGrantedStale: [.simplifiedChinese: "导出目录：%@（授权书签已过期，建议重新选择一次）", .english: "Export directory: %@ (the bookmark is stale; please re-select it)"],
        .dataTaskDirectoryNotAuthorized: [.simplifiedChinese: "尚未授权导出目录。", .english: "No export directory authorized yet."],
        .dataTaskDirectoryMissing: [.simplifiedChinese: "授权目录已不存在：%@", .english: "The authorized directory no longer exists: %@"],
        .dataTaskDirectoryDenied: [.simplifiedChinese: "没有访问授权目录的权限：%@", .english: "No permission to access the authorized directory: %@"],
        .dataTaskDirectoryResolutionFailed: [.simplifiedChinese: "授权书签无法解析：%@", .english: "The bookmark cannot be resolved: %@"],
        .dataTaskDirectoryHintNotAuthorized: [.simplifiedChinese: "请选择一个目录并授权导出；也可以先不导出，只写库。", .english: "Choose a directory to authorize exports, or leave it unset and only write to the database."],
        .dataTaskDirectoryHintMissing: [.simplifiedChinese: "目录可能被移动或所在磁盘未挂载，请重新选择。", .english: "The directory may have moved or its volume is unmounted; please re-select."],
        .dataTaskDirectoryHintDenied: [.simplifiedChinese: "请在系统设置中授予文件访问权限，或改选其他目录。", .english: "Grant file access in System Settings, or choose another directory."],
        .dataTaskDirectoryHintResolutionFailed: [.simplifiedChinese: "请重新选择目录以生成新的授权书签。", .english: "Re-select the directory to create a fresh bookmark."],
        .dataTaskExportVerify: [.simplifiedChinese: "写入验证文件", .english: "Write a verification file"],
        .dataTaskExportVerifySucceeded: [.simplifiedChinese: "已写入验证文件：%@", .english: "Verification file written: %@"],
        .dataTaskSectionPreview: [.simplifiedChinese: "试运行与预览", .english: "Dry run & preview"],
        .dataTaskDryRun: [.simplifiedChinese: "试运行", .english: "Dry run"],
        .dataTaskDryRunHint: [.simplifiedChinese: "试运行只做预览：分步说明 + 预览语句（只取 10 行），绝不真正执行。", .english: "A dry run only previews: steps plus statements limited to 10 rows. Nothing is executed."],
        .dataTaskPreviewSteps: [.simplifiedChinese: "执行步骤", .english: "Steps"],
        .dataTaskPreviewSQL: [.simplifiedChinese: "预览语句", .english: "Preview statements"],
        .dataTaskPreviewWarnings: [.simplifiedChinese: "告警", .english: "Warnings"],
        .dataTaskPreviewIssues: [.simplifiedChinese: "问题（解决后才能保存）", .english: "Problems (fix before saving)"],
        .dataTaskNoIssues: [.simplifiedChinese: "定义校验通过。", .english: "The definition passes validation."],
        .dataTaskNeedDryRun: [.simplifiedChinese: "保存前必须先试运行一次。", .english: "Run a dry run before saving."],
        .dataTaskSaveBlocked: [.simplifiedChinese: "定义还有问题，保存已禁用。", .english: "The definition still has problems; saving is disabled."],
        .dataTaskWriteStatement: [.simplifiedChinese: "写入语句（真正执行时会先提交审批）", .english: "Write statement (submitted for approval before it runs)"],
        .dataTaskGuardVerdict: [.simplifiedChinese: "护栏判定", .english: "Guardrail verdict"],
        .dataTaskSectionRuntime: [.simplifiedChinese: "调度状态与执行", .english: "Schedule status & runs"],
        .dataTaskStatusNotScheduled: [.simplifiedChinese: "未排期", .english: "Not scheduled"],
        .dataTaskStatusDisabled: [.simplifiedChinese: "已停用", .english: "Disabled"],
        .dataTaskStatusWaiting: [.simplifiedChinese: "等待", .english: "Waiting"],
        .dataTaskStatusDue: [.simplifiedChinese: "到点", .english: "Due"],
        .dataTaskStatusMissed: [.simplifiedChinese: "错过", .english: "Missed"],
        .dataTaskNextRun: [.simplifiedChinese: "下次执行：%@", .english: "Next run: %@"],
        .dataTaskPlannedAt: [.simplifiedChinese: "计划时间：%@", .english: "Planned at: %@"],
        .dataTaskMissedNotice: [.simplifiedChinese: "晚了约 %d 分钟，请确认是否现在执行。", .english: "About %d minutes late — confirm whether to run it now."],
        .dataTaskRunNow: [.simplifiedChinese: "现在执行…", .english: "Run now…"],
        .dataTaskDueNotice: [.simplifiedChinese: "有数据任务已到点，正在按计划推进（写库前仍需批准）。", .english: "A data task is due and is being brought forward (it still needs approval before writing)."],
        .dataTaskRunPending: [.simplifiedChinese: "已提交审批：批准之后才会真正写库。", .english: "Submitted for approval; it writes only after you approve it."],
        .dataTaskRunDenied: [.simplifiedChinese: "安全护栏拒绝了这次执行：%@", .english: "The guardrail denied this run: %@"],
        .dataTaskRunSucceeded: [.simplifiedChinese: "执行完成：写入 %d 行，产物已导出到 %@", .english: "Run finished: %d row(s) written, artifact exported to %@"],
        .dataTaskRunSucceededNoArtifact: [.simplifiedChinese: "执行完成：写入 %d 行（该任务未配置导出目录）。", .english: "Run finished: %d row(s) written (no export directory configured)."],
        .dataTaskRunFailed: [.simplifiedChinese: "执行失败：%@", .english: "Run failed: %@"],
        .dataTaskRunArtifactFailed: [.simplifiedChinese: "写入已完成，但产物导出失败：%@", .english: "The write finished, but exporting the artifact failed: %@"],
        .dataTaskRunRejected: [.simplifiedChinese: "本次执行未获批准，没有写库。", .english: "This run was not approved, so nothing was written."],
        .dataTaskRunNotConnected: [.simplifiedChinese: "请先连接一个数据库再执行任务。", .english: "Connect to a database before running a task."],
        .dataTaskSectionHistory: [.simplifiedChinese: "执行历史", .english: "Run history"],
        .dataTaskHistoryEmpty: [.simplifiedChinese: "该任务还没有执行记录。", .english: "No runs recorded for this task yet."],
        .dataTaskHistoryCount: [.simplifiedChinese: "共 %d 条", .english: "%d run(s)"],
        .dataTaskHistoryColumnTime: [.simplifiedChinese: "时间", .english: "Time"],
        .dataTaskHistoryColumnStatus: [.simplifiedChinese: "状态", .english: "Status"],
        .dataTaskHistoryColumnRows: [.simplifiedChinese: "行数", .english: "Rows"],
        .dataTaskHistoryColumnDuration: [.simplifiedChinese: "耗时", .english: "Duration"],
        .dataTaskHistoryColumnMessage: [.simplifiedChinese: "消息", .english: "Message"],
        .dataTaskRunStatusRunning: [.simplifiedChinese: "执行中", .english: "Running"],
        .dataTaskRunStatusSucceeded: [.simplifiedChinese: "成功", .english: "Succeeded"],
        .dataTaskRunStatusFailed: [.simplifiedChinese: "失败", .english: "Failed"],
        .dataTaskRunStatusSkipped: [.simplifiedChinese: "已跳过", .english: "Skipped"],
        .dataTaskRunStatusRejected: [.simplifiedChinese: "已拒绝", .english: "Rejected"],
        .dataTaskSpecOpen: [.simplifiedChinese: "由规格说明生成…", .english: "Generate from specs…"],
        .dataTaskSpecTitle: [.simplifiedChinese: "由规格说明生成任务定义", .english: "Generate a task definition from specs"],
        .dataTaskSpecInput: [.simplifiedChinese: "规格说明（自然语言）", .english: "Specification (natural language)"],
        .dataTaskSpecHints: [.simplifiedChinese: "额外约束（可选）", .english: "Extra constraints (optional)"],
        .dataTaskSpecPayload: [.simplifiedChinese: "将要外发给模型的内容", .english: "Content that will be sent to the model"],
        .dataTaskSpecGenerate: [.simplifiedChinese: "生成定义", .english: "Generate definition"],
        .dataTaskSpecApply: [.simplifiedChinese: "应用到编辑器", .english: "Apply to editor"],
        .dataTaskSpecFailed: [.simplifiedChinese: "生成失败：%@", .english: "Generation failed: %@"],
        .dataTaskSpecNotExecuted: [.simplifiedChinese: "生成结果只填进编辑器：不会保存，也不会执行。", .english: "The result only fills the editor: nothing is saved or executed."],
        .dataTaskSpecGenerated: [.simplifiedChinese: "已生成定义（请核对后再保存）。", .english: "Definition generated — review it before saving."],
        .dataTaskSpecDisabled: [.simplifiedChinese: "智能体总开关已关闭，不会外发任何内容。", .english: "The agent master switch is off; nothing will be sent."],
        .dataTaskSpecNoInput: [.simplifiedChinese: "请先填写规格说明。", .english: "Enter a specification first."],
        .dataTaskSpecHint: [.simplifiedChinese: "模型只给出定义草案，保存前仍要试运行预览。", .english: "The model only drafts a definition; still dry-run it before saving."],
        .dataTaskTransformKindRename: [.simplifiedChinese: "重命名", .english: "Rename"],
        .dataTaskTransformKindCast: [.simplifiedChinese: "类型转换", .english: "Cast"],
        .dataTaskTransformKindDerive: [.simplifiedChinese: "派生列", .english: "Derive column"],
        .dataTaskTransformKindDrop: [.simplifiedChinese: "丢弃列", .english: "Drop column"],
        .dataTaskTransformKindMask: [.simplifiedChinese: "脱敏", .english: "Mask"],
        .dataTaskWriteModeAppend: [.simplifiedChinese: "追加", .english: "Append"],
        .dataTaskWriteModeOverwrite: [.simplifiedChinese: "覆盖", .english: "Overwrite"],
        .dataTaskWriteModeUpsert: [.simplifiedChinese: "更新插入", .english: "Upsert"],
        .dataTaskScheduleKindManual: [.simplifiedChinese: "手动", .english: "Manual"],
        .dataTaskScheduleKindOnce: [.simplifiedChinese: "一次性", .english: "Once"],
        .dataTaskScheduleKindRecurring: [.simplifiedChinese: "周期", .english: "Recurring"],
        .dataTaskOverwriteWarning: [.simplifiedChinese: "覆盖模式会先清空目标表；真正执行时仍需逐次审批。", .english: "Overwrite truncates the target table first; the run still needs per-run approval."],
        .dataTaskUpsertWarning: [.simplifiedChinese: "更新插入会改写目标表里已存在的行。", .english: "Upsert rewrites rows that already exist in the target table."],

        // 版本历史与回滚（FR-AI-11 的界面入口）
        .dataTaskVersionsOpen: [.simplifiedChinese: "版本历史…", .english: "Version history…"],
        .dataTaskVersionsTitle: [.simplifiedChinese: "版本历史", .english: "Version history"],
        .dataTaskVersionsHint: [.simplifiedChinese: "历史只追加：回滚不删除任何版本，而是把旧内容作为新版本再记一次。", .english: "History is append-only: rolling back deletes nothing — the old content is recorded again as a new version."],
        .dataTaskVersionsEmpty: [.simplifiedChinese: "这个任务还没有版本记录（保存任务时自动记下第一条）。", .english: "No versions yet for this task (the first save records v1)."],
        .dataTaskVersionsColumnNumber: [.simplifiedChinese: "版本", .english: "Version"],
        .dataTaskVersionsColumnTime: [.simplifiedChinese: "时间", .english: "Time"],
        .dataTaskVersionsColumnNote: [.simplifiedChinese: "备注", .english: "Note"],
        .dataTaskVersionsColumnCurrent: [.simplifiedChinese: "与当前定义", .english: "vs. current"],
        .dataTaskVersionsSameCurrent: [.simplifiedChinese: "相同", .english: "Same"],
        .dataTaskVersionsDifferentCurrent: [.simplifiedChinese: "不同", .english: "Different"],
        .dataTaskVersionsUnknownCurrent: [.simplifiedChinese: "尚未保存", .english: "Not saved yet"],
        .dataTaskVersionsCompareTitle: [.simplifiedChinese: "对比两个版本（字段级）", .english: "Compare two versions (field level)"],
        .dataTaskVersionsCompareLeft: [.simplifiedChinese: "基准", .english: "Base"],
        .dataTaskVersionsCompareRight: [.simplifiedChinese: "对比", .english: "Compare"],
        .dataTaskVersionsDiffTitle: [.simplifiedChinese: "字段级差异", .english: "Field-level differences"],
        .dataTaskVersionsDiffEmpty: [.simplifiedChinese: "这两个版本没有差异。", .english: "These two versions are identical."],
        .dataTaskVersionsDiffCount: [.simplifiedChinese: "共 %d 处改动", .english: "%d changes"],
        .dataTaskVersionsDiffNoSelection: [.simplifiedChinese: "选两个版本看差异。", .english: "Pick two versions to see the differences."],
        .dataTaskVersionsRollback: [.simplifiedChinese: "回滚到此版本", .english: "Roll back to this version"],
        .dataTaskVersionsRollbackConfirmTitle: [.simplifiedChinese: "确认回滚", .english: "Confirm rollback"],
        .dataTaskVersionsRollbackConfirmMessage: [.simplifiedChinese: "回滚到 v%d：该版本的内容会被重新保存为一个新版本，现有历史不会被删除。", .english: "Roll back to v%d: that version's content is saved again as a new version; existing history is not deleted."],
        .dataTaskVersionsRolledBack: [.simplifiedChinese: "已回滚到 v%d（以新版本留痕，旧版本仍可查）", .english: "Rolled back to v%d (recorded as a new version; earlier versions stay readable)"],
        .dataTaskVersionsRollbackNote: [.simplifiedChinese: "回滚到 v%d", .english: "Roll back to v%d"],
        .dataTaskVersionsRollbackFailed: [.simplifiedChinese: "回滚失败：%@", .english: "Rollback failed: %@"],
        .dataTaskVersionsLoadFailed: [.simplifiedChinese: "读取版本历史失败：%@", .english: "Failed to read version history: %@"],
        .dataTaskVersionsAppendOnlyNote: [.simplifiedChinese: "回滚不是删历史：版本记录只追加，旧版本始终可查。", .english: "Rollback is not deletion: the version log is append-only, so earlier versions stay readable."],
        .dataTaskVersionsNoSelection: [.simplifiedChinese: "先选一个已保存的任务（未保存的新任务还没有历史）。", .english: "Select a saved task first (a new unsaved task has no history yet)."],

        // 记忆治理（FR-AI-15 的界面入口）
        .memoryGovernanceTabCandidates: [.simplifiedChinese: "例行候选", .english: "Routine candidates"],
        .memoryGovernanceTabMemory: [.simplifiedChinese: "记忆治理", .english: "Memory governance"],
        .memoryGovernanceHint: [.simplifiedChinese: "记忆的事实源是查询归档：这里只做浏览与治理（来源解释 / 单条删除 / 整层清空 / 本次执行不记录），每条判定都由 Core 的纯函数给出。", .english: "Query memory derives from the SQL archive. This tab only browses and governs it — provenance, single-entry delete, whole-layer clear, and a per-session recording switch — with every verdict computed by Core's pure functions."],
        .memoryGovernanceEmpty: [.simplifiedChinese: "记忆层是空的：还没有归档记录，或者归档未开启。", .english: "The memory layer is empty: no archive records yet, or archiving is off."],
        .memoryGovernanceArchiveDisabled: [.simplifiedChinese: "归档功能未开启：记忆层不会再有新内容。请先在「归档」面板里指定目录并开启。", .english: "Archiving is off, so the memory layer will not gain new entries. Set a directory in the Archive panel and enable it first."],
        .memoryGovernanceIndexNote: [.simplifiedChinese: "从 %d 条归档记录派生出 %d 条记忆。", .english: "%d archive records yield %d memories."],
        .memoryGovernanceExplain: [.simplifiedChinese: "来源解释", .english: "Provenance"],
        .memoryGovernanceRetentionForget: [.simplifiedChinese: "会被遗忘", .english: "Will be forgotten"],
        .memoryGovernanceRetentionKeep: [.simplifiedChinese: "会保留", .english: "Will be kept"],
        .memoryGovernanceKindLabel: [.simplifiedChinese: "类别", .english: "Kind"],
        .memoryGovernanceDelete: [.simplifiedChinese: "删除这条", .english: "Delete this entry"],
        .memoryGovernanceDeleteConfirmTitle: [.simplifiedChinese: "确认删除", .english: "Confirm delete"],
        .memoryGovernanceDeleteConfirmMessage: [.simplifiedChinese: "删除会改写归档文件（记忆的事实源），该骨架下的所有取值变体都会被删掉：%@", .english: "Deleting rewrites the archive files (the source of truth) and removes every value variant under this fingerprint: %@"],
        .memoryGovernanceDeleted: [.simplifiedChinese: "已删除 %d 条归档记录（改动 %d 个文件）", .english: "Deleted %d archive records (%d files changed)"],
        .memoryGovernanceDeleteFailed: [.simplifiedChinese: "删除失败：%@", .english: "Delete failed: %@"],
        .memoryGovernanceClearLayer: [.simplifiedChinese: "清空环境层…", .english: "Clear environment layer…"],
        .memoryGovernanceClearConfirmTitle: [.simplifiedChinese: "确认清空环境层", .english: "Confirm clearing the environment layer"],
        .memoryGovernanceClearConfirmMessage: [.simplifiedChinese: "整层清空不可逆：会删掉归档目录下的全部归档文件（共 %d 条记录）。确定继续？", .english: "Clearing the whole layer is irreversible: every archive file under the archive directory (with %d records) will be deleted. Continue?"],
        .memoryGovernanceCleared: [.simplifiedChinese: "已清空环境层：删除 %d 条记录 / %d 个文件", .english: "Environment layer cleared: %d records deleted / %d files"],
        .memoryGovernanceClearFailed: [.simplifiedChinese: "清空失败：%@", .english: "Clear failed: %@"],
        .memoryGovernanceLayerNote: [.simplifiedChinese: "环境层 = 归档（按连接隔离）；通用层目前只做脱敏判定、不落盘，所以这里没有可清空的通用层内容。", .english: "The environment layer is the archive (isolated per connection). The general layer is only checked for de-identification and is not persisted yet, so there is nothing general to clear here."],
        .memoryGovernanceRecordingTitle: [.simplifiedChinese: "「本次执行不记录」", .english: "\"Do not record\" switch"],
        .memoryGovernanceRecordingToggle: [.simplifiedChinese: "本次执行不记录（本会话内后续执行也不归档）", .english: "Do not record (later runs in this session are not archived either)"],
        .memoryGovernanceRecordingOn: [.simplifiedChinese: "判定：%@；这次执行不会被记入记忆。", .english: "Decision: %@; this run will not be remembered."],
        .memoryGovernanceRecordingOff: [.simplifiedChinese: "判定：%@；执行会正常记入记忆。", .english: "Decision: %@; runs are recorded normally."],
        .memoryGovernanceLoadFailed: [.simplifiedChinese: "读取记忆失败：%@", .english: "Failed to read memory: %@"],

        // 导入（FR-IO-03 的整套界面）
        .menuImportData: [.simplifiedChinese: "导入数据…", .english: "Import Data…"],
        .importTitle: [.simplifiedChinese: "导入数据（CSV / TSV / JSON）", .english: "Import data (CSV / TSV / JSON)"],
        .importHint: [.simplifiedChinese: "选文件 → 选目标表 → 列映射预览 → 写入通道 → 执行。列映射直接用 Core 的匹配规则；COPY 优先，取不到时如实说明理由再退回批量 INSERT。", .english: "Pick a file, pick a target table, review the column mapping, choose the write channel, then run. Mapping uses Core's rules directly; COPY is preferred, and when it is unavailable the reason is stated before falling back to batched INSERT."],
        .importFile: [.simplifiedChinese: "文件", .english: "File"],
        .importChooseFile: [.simplifiedChinese: "选择文件…", .english: "Choose file…"],
        .importNoFile: [.simplifiedChinese: "还没有选文件。", .english: "No file chosen yet."],
        .importFormat: [.simplifiedChinese: "格式", .english: "Format"],
        .importHasHeader: [.simplifiedChinese: "首行是表头", .english: "First row is a header"],
        .importTargetTable: [.simplifiedChinese: "目标表", .english: "Target table"],
        .importTargetTableHint: [.simplifiedChinese: "填 schema.table 或只填表名；默认取对象树当前选中的表。", .english: "Use schema.table or just the table name; defaults to the table selected in the object tree."],
        .importParse: [.simplifiedChinese: "解析并预览", .english: "Parse and preview"],
        .importParseFailed: [.simplifiedChinese: "解析失败：%@", .english: "Parse failed: %@"],
        .importReadFailed: [.simplifiedChinese: "读取文件失败：%@", .english: "Failed to read file: %@"],
        .importEncodingFallback: [.simplifiedChinese: "文本编码：%@（未检测到 UTF-8 BOM，按中文 Windows 代码页读取）", .english: "Text encoding: %@ (no UTF-8 BOM found; read as the Chinese Windows code page)"],
        .importSheet: [.simplifiedChinese: "工作表", .english: "Sheet"],
        .importSheetPending: [.simplifiedChinese: "选文件后自动列出工作表", .english: "Sheets are listed once a file is chosen"],
        .importSourceSummary: [.simplifiedChinese: "文件：%@（%d 行数据 · %d 列）", .english: "File: %@ (%d rows · %d columns)"],
        .importWarnings: [.simplifiedChinese: "解析告警（前 %d 条）", .english: "Parse warnings (first %d)"],
        .importColumnMapping: [.simplifiedChinese: "列映射（文件 → 目标列）", .english: "Column mapping (file → target)"],
        .importMappingMissing: [.simplifiedChinese: "文件里没有，走默认值 / NULL", .english: "Absent in the file — default value / NULL"],
        .importMappingUnknown: [.simplifiedChinese: "文件里有、目标表没有的列（会被忽略）：%@", .english: "Columns in the file but not in the target table (ignored): %@"],
        .importMappingMissingRequired: [.simplifiedChinese: "这些必填列在文件里没有对应列：%@（继续导入一定失败，已阻止）", .english: "Required columns with no matching file column: %@ (the import would fail, so it is blocked)"],
        .importMappingEmpty: [.simplifiedChinese: "没有任何列能映射到目标表。", .english: "No column maps to the target table."],
        .importPrecheckInvalid: [.simplifiedChinese: "这些值无法按目标列类型转换（前 %d 条）—— INSERT 路径会写成 NULL，COPY 路径会被服务端直接拒绝：", .english: "Values that cannot convert to the target column types (first %d) — the INSERT path writes NULL, while the COPY path is rejected by the server:"],
        .importWriteMode: [.simplifiedChinese: "写入通道", .english: "Write channel"],
        .importWriteModeCopy: [.simplifiedChinese: "COPY（快路径）", .english: "COPY (fast path)"],
        .importWriteModeBatchInsert: [.simplifiedChinese: "批量 INSERT（回退）", .english: "Batched INSERT (fallback)"],
        .importCopyStatement: [.simplifiedChinese: "将下发的 COPY 语句（预览用；数据由驱动按 COPY text 格式编码）", .english: "COPY statement to be issued (preview only; the driver encodes the data in COPY text format)"],
        .importPreviewTitle: [.simplifiedChinese: "前 %d 行预览", .english: "Preview of the first %d rows"],
        .importPreviewEmpty: [.simplifiedChinese: "没有可预览的数据行。", .english: "No data rows to preview."],
        .importExecute: [.simplifiedChinese: "执行导入", .english: "Run import"],
        .importStop: [.simplifiedChinese: "停止", .english: "Stop"],
        .importConfirmTitle: [.simplifiedChinese: "确认导入", .english: "Confirm import"],
        .importConfirmMessage: [.simplifiedChinese: "安全检查要求二次确认：%@", .english: "The safety check requires confirmation: %@"],
        .importRunning: [.simplifiedChinese: "正在执行…", .english: "Running…"],
        .importProgress: [.simplifiedChinese: "进度：第 %d / %d 批（已写 %d 行）", .english: "Progress: batch %d of %d (%d rows written)"],
        .importCopyStarted: [.simplifiedChinese: "开始 COPY：%d 行 / %d 列（%d 字节，text 格式）", .english: "Starting COPY: %d rows / %d columns (%d bytes, text format)"],
        .importDone: [.simplifiedChinese: "导入完成：写入 %d 行（%d 批）", .english: "Import complete: %d rows written (%d batches)"],
        .importDoneCopy: [.simplifiedChinese: "COPY 写入完成：%d 行，用时 %.2f 秒", .english: "COPY finished: %d rows in %.2f s"],
        .importFailed: [.simplifiedChinese: "导入失败：%@", .english: "Import failed: %@"],

        // 系统菜单（按 selector / 顶层标题对上；见 `Core/MenuLocalization.swift`）
        //
        // 带 `%@` 的几条是**带应用名**的项（关于 / 隐藏 / 退出 / 帮助）：名字不该写死在文案里，
        // 由调用方传 `CFBundleName` 进来 —— 改名时这里不用跟着改。
        .menuSystemAbout: [.simplifiedChinese: "关于 %@", .english: "About %@"],
        .menuProductOverview: [.simplifiedChinese: "产品功能介绍", .english: "Product Overview"],
        .productOverviewTitle: [.simplifiedChinese: "Doyah Studio 能做什么", .english: "What Doyah Studio does"],
        .productOverviewSubtitle: [.simplifiedChinese: "下面这份清单就是本版实际具备的能力，逐条可与菜单对照。", .english: "This list is what this build actually does — every line maps to a menu entry."],
        .productOverviewBody: [.simplifiedChinese: "## 这是什么\n把「写代码」和「连数据库」放在同一个窗口里的 macOS 工作台：左边是文件树，中间是编辑区，底部是终端与调试，右边可以开数据库连接；笔记与待办作为插件挂在同一个壳里；智能体在对话里读改工作区、跑命令、查库。\n## 工作区\n· 编辑器：多页签、语法高亮、多光标与列编辑、跳转定义、格式化、整批撤销\n· 文件树：拖拽移动、外部改动即时刷新、按类别区分打开方式\n· 终端：底部可拖拽面板，真 PTY（宽字符与颜色），多会话页签\n· 调试：DAP 断点、单步、变量与调用栈\n· 浏览器：工作区里的内嵌页签，可调试\n## 数据库\n· 连接：直连 / SSH 隧道 / 分组管理，口令走本机加密文件\n· 查询与编辑：多语句执行、结果网格、单元格编辑、外键跳转、取消与终止会话\n· 结构：对象树、DDL 编辑与差异同步\n· 诊断：慢查询排行、统计面板、执行计划\n· 导出导入：整表 / 整库流式导出（CSV / TSV / JSON / Markdown / INSERT）\n## 笔记与待办\n· 笔记：富文本与源码双视图、附件、历史版本、回收站、私密笔记\n· 组织：一个书架下多笔记本、标签、收藏、归档、批量操作\n· 待办：清单与日历同一份数据、重复规则、任务与笔记互转\n· 搜索：关键词检索常开，语义检索需要端点\n## 智能体\n· 对话式编码：一段话描述需求，它在工作区里读写文件并交付可运行结果，改坏可整批撤回\n· 工具与审批：每次写盘与执行都要你批准，审批单写清命令与影响\n· 记忆与技能：跨会话记忆可检视 / 删除，技能按任务加载\n· 扩展：MCP 服务器（stdio / HTTP）双向接入，IM 通道可从聊天里派活\n## 授权与界面\n· 授权：一份许可证决定工作区 / 数据库 / 笔记三块能力位，到期降级不锁数据\n· 语言：简体中文与 English 两档，首次启动跟随系统\n· 外观：浅色 / 深色跟随系统，设计令牌统一\n", .english: "## What this is\nA macOS workbench that puts writing code and talking to databases in one window: file tree on the left, editor in the middle, terminal and debugger at the bottom, database connections on the right; notes and to-dos plug into the same shell; the agent reads and edits the workspace, runs commands and queries databases from a chat.\n## Workspace\n· Editor: tabs, syntax highlighting, multi-cursor and column editing, go-to-definition, formatting, batch undo\n· File tree: drag to move, live refresh on external changes, open by file kind\n· Terminal: draggable bottom panel, real PTY (wide characters and colour), multiple session tabs\n· Debugger: DAP breakpoints, stepping, variables and call stack\n· Browser: embedded tab inside the workspace\n## Database\n· Connections: direct or SSH tunnel, grouped, credentials in a local encrypted file\n· Query and edit: multi-statement execution, result grid, cell editing, foreign-key jump, cancel and terminate sessions\n· Structure: object tree, DDL editing and schema diff\n· Diagnostics: slow-query ranking, statistics panel, execution plans\n· Export and import: streaming table / whole-database export (CSV / TSV / JSON / Markdown / INSERT)\n## Notes and to-dos\n· Notes: rich text and source views, attachments, version history, trash, private notes\n· Organising: one shelf with many notebooks, tags, favourites, archive, batch actions\n· To-dos: list and calendar share one dataset, repeat rules, convert between tasks and notes\n· Search: keyword search always on, semantic search needs an endpoint\n## Agent\n· Conversational coding: describe a change in words; it reads and writes files and delivers something runnable, with batch revert\n· Tools and approvals: every write and execution needs your approval, and the approval sheet states the command and its impact\n· Memory and skills: cross-session memory can be inspected and deleted; skills load per task\n· Extensions: MCP servers (stdio / HTTP) both ways; IM channels let you assign work from chat\n## Licensing and interface\n· Licensing: one licence drives workspace / database / notes entitlements; expiry downgrades without locking your data\n· Language: Simplified Chinese and English, following the system on first launch\n· Appearance: light and dark follow the system, with shared design tokens\n"],
        .menuSystemServices: [.simplifiedChinese: "服务", .english: "Services"],
        .menuSystemHide: [.simplifiedChinese: "隐藏 %@", .english: "Hide %@"],
        .menuSystemHideOthers: [.simplifiedChinese: "隐藏其他", .english: "Hide Others"],
        .menuSystemShowAll: [.simplifiedChinese: "全部显示", .english: "Show All"],
        .menuSystemQuit: [.simplifiedChinese: "退出 %@", .english: "Quit %@"],
        .menuSystemFile: [.simplifiedChinese: "文件", .english: "File"],
        .menuSystemEdit: [.simplifiedChinese: "编辑", .english: "Edit"],
        .menuSystemView: [.simplifiedChinese: "显示", .english: "View"],
        .menuSystemWindow: [.simplifiedChinese: "窗口", .english: "Window"],
        .menuSystemHelp: [.simplifiedChinese: "帮助", .english: "Help"],
        .menuSystemClose: [.simplifiedChinese: "关闭", .english: "Close"],
        .menuSystemCloseAll: [.simplifiedChinese: "全部关闭", .english: "Close All"],
        .menuSystemUndo: [.simplifiedChinese: "撤销", .english: "Undo"],
        .menuSystemRedo: [.simplifiedChinese: "重做", .english: "Redo"],
        .menuSystemCut: [.simplifiedChinese: "剪切", .english: "Cut"],
        .menuSystemCopy: [.simplifiedChinese: "拷贝", .english: "Copy"],
        .menuSystemPaste: [.simplifiedChinese: "粘贴", .english: "Paste"],
        .menuSystemDelete: [.simplifiedChinese: "删除", .english: "Delete"],
        .menuSystemSelectAll: [.simplifiedChinese: "全选", .english: "Select All"],
        .menuSystemAutoFill: [.simplifiedChinese: "自动填充", .english: "AutoFill"],
        .menuSystemContact: [.simplifiedChinese: "联系人…", .english: "Contact…"],
        .menuSystemPasswords: [.simplifiedChinese: "密码…", .english: "Passwords…"],
        .menuSystemCreditCard: [.simplifiedChinese: "信用卡…", .english: "Credit Card…"],
        .menuSystemDictation: [.simplifiedChinese: "开始听写…", .english: "Start Dictation…"],
        .menuSystemEmoji: [.simplifiedChinese: "表情与符号", .english: "Emoji & Symbols"],
        .menuSystemMinimize: [.simplifiedChinese: "最小化", .english: "Minimize"],
        .menuSystemZoom: [.simplifiedChinese: "缩放", .english: "Zoom"],
        .menuSystemBringAllToFront: [.simplifiedChinese: "全部置于顶层", .english: "Bring All to Front"],
        .menuSystemEnterFullScreen: [.simplifiedChinese: "进入全屏幕", .english: "Enter Full Screen"],
        .menuSystemToggleSidebar: [.simplifiedChinese: "显示/隐藏边栏", .english: "Toggle Sidebar"],
        .menuSystemAppHelp: [.simplifiedChinese: "%@ 帮助", .english: "%@ Help"],
        // **展开才出现的那一族系统菜单项**（内测第三批 · 丙2 下一层，2026-10-02）。
        // 文案逐条抄自本机运行的 AppKit 树（英文档 / 中文档两份真 dump 对位，见
        // `Scripts/fixtures/menu-dump-*.txt`）—— 不自己翻译：这些是系统菜单，
        // 用户对着系统其它应用的眼睛看的也是这套说法。
        .menuSystemShowTabBar: [.simplifiedChinese: "显示标签页栏", .english: "Show Tab Bar"],
        .menuSystemShowAllTabs: [.simplifiedChinese: "显示所有标签页", .english: "Show All Tabs"],
        .menuSystemMinimizeAll: [.simplifiedChinese: "全部最小化", .english: "Minimize All"],
        .menuSystemZoomAll: [.simplifiedChinese: "全部缩放", .english: "Zoom All"],
        .menuSystemFill: [.simplifiedChinese: "填充", .english: "Fill"],
        .menuSystemCenter: [.simplifiedChinese: "居中", .english: "Center"],
        .menuSystemMoveAndResize: [.simplifiedChinese: "移动与调整大小", .english: "Move & Resize"],
        .menuSystemHalves: [.simplifiedChinese: "二等分", .english: "Halves"],
        .menuSystemQuarters: [.simplifiedChinese: "四等分", .english: "Quarters"],
        .menuSystemArrange: [.simplifiedChinese: "排列", .english: "Arrange"],
        .menuSystemZoomLeft: [.simplifiedChinese: "左侧", .english: "Left"],
        .menuSystemZoomRight: [.simplifiedChinese: "右侧", .english: "Right"],
        .menuSystemZoomTop: [.simplifiedChinese: "顶部", .english: "Top"],
        .menuSystemZoomBottom: [.simplifiedChinese: "底部", .english: "Bottom"],
        .menuSystemZoomTopLeft: [.simplifiedChinese: "左上", .english: "Top Left"],
        .menuSystemZoomTopRight: [.simplifiedChinese: "右上", .english: "Top Right"],
        .menuSystemZoomBottomLeft: [.simplifiedChinese: "左下", .english: "Bottom Left"],
        .menuSystemZoomBottomRight: [.simplifiedChinese: "右下", .english: "Bottom Right"],
        .menuSystemZoomLeftAndRight: [.simplifiedChinese: "左侧与右侧", .english: "Left & Right"],
        .menuSystemZoomLeftThreeUp: [.simplifiedChinese: "左侧与四等分", .english: "Left & Quarters"],
        .menuSystemZoomRightAndLeft: [.simplifiedChinese: "右侧与左侧", .english: "Right & Left"],
        .menuSystemZoomRightThreeUp: [.simplifiedChinese: "右侧与四等分", .english: "Right & Quarters"],
        .menuSystemZoomTopAndBottom: [.simplifiedChinese: "顶部与底部", .english: "Top & Bottom"],
        .menuSystemZoomTopThreeUp: [.simplifiedChinese: "顶部与四等分", .english: "Top & Quarters"],
        .menuSystemZoomBottomAndTop: [.simplifiedChinese: "底部与顶部", .english: "Bottom & Top"],
        .menuSystemZoomBottomThreeUp: [.simplifiedChinese: "底部与四等分", .english: "Bottom & Quarters"],
        .menuSystemReturnToPreviousSize: [.simplifiedChinese: "恢复上一个大小", .english: "Return to Previous Size"],
        .menuSystemFullScreenTile: [.simplifiedChinese: "全屏幕平铺", .english: "Full Screen Tile"],
        .menuSystemTileLeft: [.simplifiedChinese: "屏幕左侧", .english: "Left of Screen"],
        .menuSystemTileRight: [.simplifiedChinese: "屏幕右侧", .english: "Right of Screen"],
        .menuSystemArrangeInFront: [.simplifiedChinese: "排在前面", .english: "Arrange in Front"],
        .menuSystemRemoveWindowFromSet: [.simplifiedChinese: "从组中移除窗口", .english: "Remove Window from Set"],
        .menuSystemShowPreviousTab: [.simplifiedChinese: "显示上一个标签页", .english: "Show Previous Tab"],
        .menuSystemShowNextTab: [.simplifiedChinese: "显示下一个标签页", .english: "Show Next Tab"],
        .menuSystemMoveTabToNewWindow: [.simplifiedChinese: "将标签页移到新窗口", .english: "Move Tab to New Window"],
        .menuSystemMergeAllWindows: [.simplifiedChinese: "合并所有窗口", .english: "Merge All Windows"],
        .menuRelaunchApp: [.simplifiedChinese: "重启应用…", .english: "Relaunch App…"],
        .importPartial: [.simplifiedChinese: "已写入 %d 行（前面的批次已生效，请按需清理）", .english: "%d rows were written (earlier batches are committed; clean up as needed)"],
        .importCancelled: [.simplifiedChinese: "已停止：已写入 %d 行（前面的批次已生效）", .english: "Stopped: %d rows written (earlier batches are committed)"],
        .importLog: [.simplifiedChinese: "逐批日志", .english: "Batch log"],
        .importNeedsConnection: [.simplifiedChinese: "先选择一个连接。", .english: "Select a connection first."],
        .importNeedsParsedFile: [.simplifiedChinese: "先选文件并点「解析并预览」。", .english: "Choose a file and click Parse and preview first."],
        .importStructureFailed: [.simplifiedChinese: "读取目标表结构失败：%@", .english: "Failed to read the target table structure: %@"],
        .importStructureEmpty: [.simplifiedChinese: "读不到目标表的列结构（表名写对了吗？）。", .english: "Could not read the target table's columns (is the table name right?)"],
        .importNothingMapped: [.simplifiedChinese: "没有任何列能映射到目标表，已中止。", .english: "No column maps to the target table; aborted."],
        .importSampleNote: [.simplifiedChinese: "预览只取前若干行；执行时按批处理全部行。", .english: "The preview shows only the first rows; the run processes every row in batches."],
        .importCopyAtomicNote: [.simplifiedChinese: "COPY 在单条语句内是原子的：失败即整批未写入，不会留下半截。", .english: "COPY is atomic within a single statement: on failure nothing is written, so no half-import remains."],
        .sqlTaskMenuHelp: [.simplifiedChinese: "保存当前脚本为任务 / 载入已存任务", .english: "Save the current script as a task, or load a saved task"],
        .sqlTaskSaveAction: [.simplifiedChinese: "保存当前脚本为任务…", .english: "Save Current Script as Task…"],
        .sqlTaskListEmpty: [.simplifiedChinese: "还没有保存过任务", .english: "No saved tasks yet"],
        .sqlTaskUnbind: [.simplifiedChinese: "解除绑定", .english: "Unbind"],
        .sqlTaskBoundTo: [.simplifiedChinese: "本页签绑定任务：%@", .english: "This tab is bound to task: %@"],
        .sqlTaskSheetTitle: [.simplifiedChinese: "保存为任务", .english: "Save as Task"],
        .sqlTaskNameField: [.simplifiedChinese: "任务名", .english: "Task name"],
        .sqlTaskTargetDatabase: [.simplifiedChinese: "目标库", .english: "Target database"],
        .sqlTaskTargetDatabaseHint: [.simplifiedChinese: "取当前库；执行时换了库会被拒绝。", .english: "Uses the current database; running against another one is refused."],
        .sqlTaskAccessMode: [.simplifiedChinese: "读写模式", .english: "Access mode"],
        .sqlTaskModeReadOnly: [.simplifiedChinese: "只读", .english: "Read-only"],
        .sqlTaskModeWritable: [.simplifiedChinese: "可写", .english: "Writable"],
        .sqlTaskRowLimitField: [.simplifiedChinese: "影响行数上限", .english: "Row limit"],
        .sqlTaskRowLimitHint: [.simplifiedChinese: "留空 = 不限；执行后超限会当场说出来。", .english: "Leave empty for no limit; exceeding it is reported after the run."],
        .sqlTaskRequiresApproval: [.simplifiedChinese: "执行前需审批", .english: "Ask before running"],
        .sqlTaskNoTab: [.simplifiedChinese: "没有可保存的页签。", .english: "There is no tab to save."],
        .sqlTaskRowLimitInvalid: [.simplifiedChinese: "影响行数上限要写正整数（不限就留空）。", .english: "The row limit must be a positive whole number (leave empty for no limit)."],
        .sqlTaskSavedStatus: [.simplifiedChinese: "已保存任务「%@」", .english: "Saved task \"%@\""],
        .sqlTaskLoadedStatus: [.simplifiedChinese: "已载入任务「%@」", .english: "Loaded task \"%@\""],
        .sqlTaskRefusedStatus: [.simplifiedChinese: "任务「%@」的执行被拒绝（原因见问题页签）", .english: "Task \"%@\" was refused (see the Problems tab)"],
        // 撤销动作名（`FR-STD-WS-EDIT-014`）：编辑菜单里「撤销 …」那一行的后半句。
        .undoActionTyping: [.simplifiedChinese: "键入", .english: "Typing"],
        .undoActionDeleting: [.simplifiedChinese: "删除", .english: "Delete"],
        .undoActionNewline: [.simplifiedChinese: "换行", .english: "New Line"],
        .undoActionPaste: [.simplifiedChinese: "粘贴", .english: "Paste"],
        .undoActionCompletion: [.simplifiedChinese: "补全", .english: "Completion"],
        .undoActionSnippet: [.simplifiedChinese: "插入片段", .english: "Insert Snippet"],
        .undoActionPairing: [.simplifiedChinese: "配对", .english: "Pairing"],
        .undoActionLineMove: [.simplifiedChinese: "移动行", .english: "Move Lines"],
        .undoActionDuplicateLine: [.simplifiedChinese: "复制行", .english: "Duplicate Lines"],
        .undoActionCommentToggle: [.simplifiedChinese: "切换注释", .english: "Toggle Comment"],
        .undoActionTaskToggle: [.simplifiedChinese: "切换任务框", .english: "Toggle Task"],
        .undoActionIndent: [.simplifiedChinese: "缩进", .english: "Indent"],
        .undoActionFormatting: [.simplifiedChinese: "格式化", .english: "Format"],
        .undoActionDocumentReplace: [.simplifiedChinese: "替换", .english: "Replace"],
        // 编辑区 AI 辅助（`FR-STD-WS-AI-001`）
        .editAssistActionExplain: [.simplifiedChinese: "解释选中代码", .english: "Explain Selection"],
        .editAssistActionRewrite: [.simplifiedChinese: "按说明改写", .english: "Rewrite as Described"],
        .editAssistActionComplete: [.simplifiedChinese: "补全当前上下文", .english: "Complete from Context"],
        .editAssistActionFixError: [.simplifiedChinese: "对报错给修法", .english: "Fix the Error"],
        .editAssistBoundarySelection: [.simplifiedChinese: "只发选中片段", .english: "Send Selection Only"],
        .editAssistBoundaryFile: [.simplifiedChinese: "发送整个文件", .english: "Send Whole File"],
        .editAssistBoundaryNone: [.simplifiedChinese: "不发送", .english: "Send Nothing"],
        .editAssistOutboundSelection: [.simplifiedChinese: "将发送：选中片段 · %d 行 · %d 字", .english: "Will send: selection · %d lines · %d characters"],
        .editAssistOutboundFile: [.simplifiedChinese: "将发送：整个文件 · %d 行 · %d 字", .english: "Will send: whole file · %d lines · %d characters"],
        .editAssistOutboundNone: [.simplifiedChinese: "将发送：什么都不发送（一个字节都不出本机）", .english: "Will send: nothing at all (not a single byte leaves this machine)"],
        .editAssistOutboundNoSelectionHint: [.simplifiedChinese: "当前没有选中任何内容 ⇒ 这一档实际发的是整个文件（按事实写，不按开关上的字念）", .english: "Nothing is selected — this setting actually sends the whole file (the line above states the fact, not the switch label)"],
        .editAssistLocalAlternativeCompletion: [.simplifiedChinese: "本机已有补全（词法 / SQL / 路径三路灰字），不需要走模型", .english: "Local completion already exists (lexical / SQL / path ghost text) — no model needed"],
        .editAssistRefusedNothingToSend: [.simplifiedChinese: "没有可发出去的内容（先选中一段，或打开一个非空文件）", .english: "Nothing to send — select some text or open a non-empty file"],
        .editAssistRefusedNotSending: [.simplifiedChinese: "数据边界选了「不发送」—— 这次一个字节都不出去", .english: "The data boundary is set to send nothing — not a single byte leaves this machine this time"],
        .editAssistRefusedMissingInstruction: [.simplifiedChinese: "先写一句要改成什么样", .english: "Describe the change first"],
        .editAssistRefusedLocalCapability: [.simplifiedChinese: "这件事本机能算，不必问模型", .english: "This is computed locally — no model needed"],
        .editAssistRefusedEndpoint: [.simplifiedChinese: "模型端点未配置 —— 先去设置里填一个（不是「连不上」）", .english: "Model endpoint is not configured — set one up first (this is not a connection failure)"],
        .editAssistRefusedModel: [.simplifiedChinese: "模型名未配置 —— 端点有了，还差用哪个模型", .english: "Model name is not configured — the endpoint is set, the model is missing"],
        .editAssistRefusedUnreachable: [.simplifiedChinese: "连不上：%@", .english: "Cannot reach the model: %@"],
        .editAssistRefusedEmptyResponse: [.simplifiedChinese: "模型回了空内容 —— 没有可应用的改动", .english: "The model returned nothing — no change to apply"],
        .editAssistSheetTitle: [.simplifiedChinese: "编辑区 AI 辅助", .english: "Editor AI Assist"],
        .editAssistInstructionLabel: [.simplifiedChinese: "要改成什么样", .english: "What should change"],
        .editAssistModelLine: [.simplifiedChinese: "模型：%@", .english: "Model: %@"],
        .editAssistEndpointLine: [.simplifiedChinese: "端点：%@", .english: "Endpoint: %@"],
        .editAssistRun: [.simplifiedChinese: "发送", .english: "Send"],
        .editAssistApply: [.simplifiedChinese: "应用", .english: "Apply"],
        .editAssistAnswerTitle: [.simplifiedChinese: "模型回答", .english: "Answer"],
        .editAssistDiffTitle: [.simplifiedChinese: "改动（点「应用」才写进文件）", .english: "Change (nothing is written until you apply)"],
        .editAssistSending: [.simplifiedChinese: "正在请求模型…", .english: "Asking the model…"],
        .editAssistApplied: [.simplifiedChinese: "已应用 · ⌘Z 可撤销", .english: "Applied · ⌘Z to undo"],
        .editAssistNothingApplied: [.simplifiedChinese: "没有应用任何改动", .english: "Nothing was applied"],
        .editAssistNotConfigured: [.simplifiedChinese: "未配置", .english: "Not configured"],
        .undoActionAssist: [.simplifiedChinese: "AI 辅助", .english: "AI Assist"],
        .debugTitle: [.simplifiedChinese: "调试", .english: "Debug"],
        .debugProgramLabel: [.simplifiedChinese: "要调试的程序", .english: "Program to debug"],
        .debugStart: [.simplifiedChinese: "开始调试", .english: "Start Debugging"],
        .debugStop: [.simplifiedChinese: "停止", .english: "Stop"],
        .debugContinue: [.simplifiedChinese: "继续", .english: "Continue"],
        .debugStepOver: [.simplifiedChinese: "步过", .english: "Step Over"],
        .debugStepInto: [.simplifiedChinese: "步入", .english: "Step Into"],
        .debugStepOut: [.simplifiedChinese: "步出", .english: "Step Out"],
        .debugVariables: [.simplifiedChinese: "变量", .english: "Variables"],
        .debugBreakpoints: [.simplifiedChinese: "断点", .english: "Breakpoints"],
        .debugLog: [.simplifiedChinese: "调试输出", .english: "Debug Output"],
        .debugNoProgram: [.simplifiedChinese: "先填要调试的程序路径（或从一个文件点「调试这个文件」）", .english: "Fill in the program path first (or use “Debug This File”)"],
        .debugStarting: [.simplifiedChinese: "正在启动调试：%@", .english: "Starting the debugger: %@"],
        .debugStoppedAt: [.simplifiedChinese: "已停在 %@ 第 %d 行", .english: "Stopped at %@ line %d"],
        .debugFinished: [.simplifiedChinese: "程序已结束（%@）", .english: "Program finished (%@)"],
        .debugTimedOut: [.simplifiedChinese: "等了 %d 秒还没停下来 —— 适配器没回话", .english: "No stop event within %d seconds — the adapter is not answering"],
        .debugStoppedByUser: [.simplifiedChinese: "已停止调试", .english: "Debugging stopped"],
        .debugBreakpointAdded: [.simplifiedChinese: "第 %d 行已加断点", .english: "Breakpoint added at line %d"],
        .debugBreakpointRemoved: [.simplifiedChinese: "第 %d 行断点已去掉", .english: "Breakpoint removed at line %d"],
        .debugAdapterMissing: [.simplifiedChinese: "找不到调试适配器：%@", .english: "Debug adapter not found: %@"],
        .debugAdapterExited: [.simplifiedChinese: "调试适配器启动即退出（退出码 %d）", .english: "Debug adapter exited on start (code %d)"],
        .debugTimeout: [.simplifiedChinese: "调试适配器对 %@ 超时（%d 秒）", .english: "Debug adapter timed out on %@ (%d seconds)"],
        .debugClosed: [.simplifiedChinese: "调试适配器在 %@ 之前关闭了连接", .english: "Debug adapter closed the connection before %@"],
        .debugProtocolBroken: [.simplifiedChinese: "调试协议对不上：%@", .english: "Debug protocol mismatch: %@"],
        .debugNoVariables: [.simplifiedChinese: "这一帧没有可读的变量", .english: "No readable variables in this frame"],
        .debugEmptyBreakpoints: [.simplifiedChinese: "还没有断点 —— 在面板里按「在第 %d 行加断点」", .english: "No breakpoints yet — use “Add breakpoint at line %d”"],
        .debugIdleHint: [.simplifiedChinese: "断点与单步都经 DAP 交给本机已有的调试适配器（不自研调试协议）", .english: "Breakpoints and stepping go through DAP to an existing local adapter (no home-grown debug protocol)"],
        .menuDebugPanel: [.simplifiedChinese: "调试…", .english: "Debug…"],
        .menuToggleBreakpoint: [.simplifiedChinese: "在当前行切换断点", .english: "Toggle Breakpoint at Current Line"],

    ]
}

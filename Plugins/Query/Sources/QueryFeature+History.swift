import Foundation
import DoyahCore

// MARK: - 查询历史 / 归档 / 记忆索引

extension QueryFeature {

    /// 清空历史（`DR-02`：可清空）—— **只有确认步会调它**（`confirmHistoryRemoval`）。
    ///
    /// **签名是 `async`**（`HIST-2`，2026-10-08）：`HIST-1` 那一版保持同步，理由写在
    /// 「调用点在 `App/Views/QueryToolbar.swift`、本片不许碰 `App/Views/**` ⇒ 落盘 `await` 塞进
    /// `Task`」。`HIST-2` 把两个入口都改成**先挂确认请求**，调用点随之收进本类（`confirmHistoryRemoval`）
    /// —— 于是那条理由不成立了，而「确认 ⇒ 落库」这件事**必须能被判据读到**：落盘塞进游离 `Task`，
    /// 判据读到的是**清空之前**的库（本轮实测就是这么抓到的：内存已空、库里还是 3 条）。
    /// 内存那一份仍然**当场**清空（界面立刻反映），落盘 await 在本调用里完成。
    public func clearQueryHistory() async {
        queryHistory.removeAll()
        do {
            try await queryHistoryStore.clear()
        } catch {
            // 落盘失败如实说出来（不静默吞）—— 下次启动回读会以后端的真值为准。
            host?.reportStatus(failureText(error))
        }
    }

    /// 启动加载查询历史（`DR-02`：**重启后仍在**）。
    ///
    /// 与 `reloadNotes()` 放在同一条启动链上：历史要能在用户切到「历史」页 / 打开时钟菜单时
    /// **已经有内容**，而不是等「先执行一条 SQL」把列表喂出来。读不出来不拦启动：如实说明，列表留空。
    public func loadQueryHistory() async {
        do {
            queryHistory = try await queryHistoryStore.load()
        } catch {
            host?.reportStatus(failureText(error))
        }
    }

    /// 把历史 SQL 载入指定页签。
    public func loadHistory(_ entry: QueryHistory, into tabID: UUID) {
        updateTab(tabID) {
            $0.sql = entry.sql
            $0.fileURL = nil
            $0.isDirty = true
        }
    }

    /// 点「清空历史」：把动作摆到确认框上，**先不落库**。
    ///
    /// 两个入口（页签里的「清空」与工具条时钟菜单里那一项）都走它 ——
    /// 一处先问、另一处直接清就是「一半有的行为」（`L-143` 那一课）。
    /// 没有可清的东西时按钮是**灰着**的（判据属性 `canClearQueryHistory`，唯一出处见下）。
    public func requestClearQueryHistory() {
        guard canClearQueryHistory else { pendingHistoryRemoval = nil; return }
        pendingHistoryRemoval = QueryHistoryRemovalPrompt.request(target: .all)
    }

    /// 点某一条的「删除」：同上，先挂请求。
    ///
    /// `subject` = 那一条 SQL 的**单行摘要**（确认框正文里写出来，用户才知道删的是哪一条）。
    public func requestDeleteHistory(_ entry: QueryHistory) {
        pendingHistoryRemoval = QueryHistoryRemovalPrompt.request(
            target: .one(entry.id),
            subject: Self.historyPreview(entry.sql)
        )
    }

    /// 退出口（按 ESC / 点框外 / 点「取消」）：只收掉请求，库一个字节不动。
    public func cancelHistoryRemoval() {
        pendingHistoryRemoval = nil
    }

    /// 用户在确认框里点了「清空」/「删除」：**这才动库**，然后落地。
    public func confirmHistoryRemoval() async {
        guard let request = pendingHistoryRemoval else { return }
        pendingHistoryRemoval = nil
        switch request.target {
        case .all:
            await clearQueryHistory()
        case .one(let id):
            await deleteQueryHistory(id: id)
        }
    }

    /// 删一条历史（`DR-02` 单条删）：内存镜像当场跟上，库那一侧走门面。
    ///
    /// 与 `clearQueryHistory` 同一条口径：内存先落（界面立刻反映），落盘 `await` 在本调用里完成
    /// —— 「确认 ⇒ 落库」得能被判据读到（游离 `Task` 会让判据读到删之前的库）。
    /// 落盘失败如实说出来（不静默吞），下次启动回读以后端真值为准。
    public func deleteQueryHistory(id: UUID) async {
        queryHistory.removeAll { $0.id == id }
        let store = queryHistoryStore
        do {
            try await store.delete(id: id)
        } catch {
            host?.reportStatus(failureText(error))
        }
    }

    /// 把一条历史**手动归档**（`FR-EDIT-10`：历史页签内的「归档」动作 → `Core/SQLArchive`）。
    ///
    /// 与执行期归档（宿主那侧 `archiveExecutedSQL`）走**同一条写盘路**（`openQueriesDirectory` +
    /// `sqlArchiveWriter.append`）—— 不另开第二套写盘（两套迟早在一边改掉）。
    /// 目录取不到 ⇒ 用归档面板那句「未授权」如实说出来（**不静默吞**：点了没反应是这里最忌的）。
    ///
    /// **刻意不再过一遍 `memoryRecordingPolicy`**：那一句判的是「本次执行要不要记录」
    /// （`FR-AI-15`，自动记录），而这里是用户对**某一条既有历史**的显式动作 —— 两回事，
    /// 用同一句判据糊住会让显式动作看起来没反应。
    public func archiveHistoryEntry(_ entry: QueryHistory) {
        let configuration = connections.first { $0.id == entry.connectionID }
        let archiveEntry = SQLArchiveEntry(
            sql: entry.sql,
            firstExecutedAt: entry.executedAt,
            lastExecutedAt: entry.executedAt,
            connection: configuration?.displayTitle(untitled: L(.connectionUntitled))
                ?? L(.connectionUntitled),
            database: selectedDatabase ?? "",
            durationSeconds: entry.duration,
            affectedRows: nil,
            succeeded: entry.succeeded,
            note: nil
        )

        Task { [weak self] in
            guard let self else { return }
            do {
                guard let opened = try await self.host?.openQueriesDirectory() else {
                    self.host?.reportStatus(self.L(.archiveDirectoryNotAuthorized))
                    return
                }
                defer { opened.grant?.stopAccessing() }
                let directory = opened.url
                let count = try await self.sqlArchiveWriter.append(archiveEntry, in: directory)
                self.reportArchived(directory: directory, count: count)
                // 刚归档的这条应该马上可用于补全（FR-AI-13 S4）；重建在后台、失败也不影响归档结果。
                await self.refreshQueryMemoryIndex()
            } catch {
                self.host?.reportStatus(self.L(.archiveFailed, self.failureText(error)))
            }
        }
    }

    /// 重建查询记忆索引（FR-AI-13 S2）。
    ///
    /// 三条纪律：
    /// 1. **纯派生** —— 事实源是归档文件，这里只重算缓存，失败就退回空索引（补全退回只有关键字）；
    /// 2. **不上主线程** —— 归档按天一个文件，一年就是几百个，解析放后台；
    /// 3. **失败不打扰用户** —— 记忆只是补全的加分项，出错不该弹任何东西。
    public func refreshQueryMemoryIndex() async {
        guard isSQLArchiveEnabled else {
            queryMemoryIndex = QueryMemory.Index()
            return
        }
        // 一次执行刚写完归档又立刻重建，不如让前一次重建覆盖它 —— 索引始终是派生的，晚一点不影响正确性。
        guard !isBuildingQueryMemoryIndex else { return }
        isBuildingQueryMemoryIndex = true
        defer { isBuildingQueryMemoryIndex = false }

        do {
            guard let opened = try await host?.openQueriesDirectory() else {
                queryMemoryIndex = QueryMemory.Index()
                return
            }
            defer { opened.grant?.stopAccessing() }
            let directory = opened.url
            let index = await Task.detached(priority: .utility) {
                QueryMemory.buildIndex(directory: directory)
            }.value
            queryMemoryIndex = index
        } catch {
            queryMemoryIndex = QueryMemory.Index()
        }
    }

    /// 记录一次执行（成功与失败两条路径都经过这里 —— **单一收口点**）。
    ///
    /// `DR-02` 改判后这一段同时做两件事，但**分工不覆盖**：
    ///   · **归档**（`SQLArchive`，磁盘上的 `*.sql`）= 用户主动收藏、长期保留；
    ///   · **历史**（`QueryHistoryStore` → 库表 `query_history`）= 会话历史、有上限、可清空。
    ///
    /// 落盘失败**不改变执行结果** —— 历史写不进去只该说一声，不该让一次已经跑完的查询看起来失败了。
    public func recordHistory(
        sql: String,
        connectionID: UUID,
        duration: TimeInterval,
        succeeded: Bool,
        affectedRows: Int? = nil,
        note: String? = nil
    ) async {
        if let configuration = connections.first(where: { $0.id == connectionID }) {
            host?.archiveExecutedSQL(
                sql: sql,
                configuration: configuration,
                database: selectedDatabase,
                duration: duration,
                affectedRows: affectedRows,
                succeeded: succeeded,
                note: note
            )
        }

        // 连续重复执行同一条 SQL 时只刷新最新一条，避免刷屏：**复用最新那一条的 id**，
        // 门面按 id 覆盖写（不新插一行、也不在库里开第二条更新写路）。
        let repeated = queryHistory.first.flatMap { first -> QueryHistory? in
            first.sql == sql && first.connectionID == connectionID ? first : nil
        }
        let entry = QueryHistory(
            id: repeated?.id ?? UUID(),
            connectionID: connectionID,
            sql: sql,
            executedAt: Date(),
            duration: duration,
            succeeded: succeeded
        )

        do {
            // 上限（500 条 / 90 天）由门面在同一处裁；回来的是**裁剪后**的完整列表（倒序）。
            queryHistory = try await queryHistoryStore.append(entry)
        } catch {
            // 落盘失败：内存镜像照旧如实更新（这次执行确实发生了），但**说出来**（不静默吞）。
            queryHistory.removeAll { $0.id == entry.id }
            queryHistory.insert(entry, at: 0)
            host?.reportStatus(failureText(error))
        }
    }
}

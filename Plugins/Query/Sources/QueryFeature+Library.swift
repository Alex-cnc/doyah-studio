import Foundation
import DoyahCore

// MARK: - 保存的查询 / 查询参数 / 页签 / 格式化

extension QueryFeature {

    // MARK: 查询参数（FR-EXEC-17）

    /// 面板确认：绑定后执行（**不改写编辑器**）。
    public func runPendingQueryParameters(values: [String: (type: SQLParameters.ValueType, raw: String)]) async {
        guard let pending = pendingQueryParameters else { return }
        switch SQLParameters.bind(sql: pending.sql, values: values) {
        case .success(let bound):
            pendingQueryParameters = nil
            isQueryParameterSheetPresented = false
            if !bound.unusedNames.isEmpty {
                host?.reportStatus(L(.queryParameterUnused, bound.unusedNames.joined(separator: "、")))
            }
            await executeQuery(for: pending.tabID, bypassingSafetyCheck: true, sqlOverride: bound.sql)
        case .failure(let error):
            // 面板上就地显示（`queryParameterError`），不静默、也不执行。
            queryParameterError = error.localizedDescription
        }
    }

    /// 面板取消：**什么也不执行**（不是"用空值执行"）。
    public func cancelPendingQueryParameters() {
        pendingQueryParameters = nil
        isQueryParameterSheetPresented = false
        queryParameterError = nil
    }

    // MARK: 保存的查询

    /// 用 SQL 首行生成一个默认名称，方便直接保存。
    public func suggestedQueryName(for tab: QueryTab) -> String {
        let firstLine = tab.sql
            .split(separator: "\n", omittingEmptySubsequences: true)
            .first
            .map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
        let cleaned = firstLine
            .replacingOccurrences(of: "--", with: "")
            .trimmingCharacters(in: .whitespaces)
        if cleaned.isEmpty {
            return L(.workspaceTabTitle, savedQueries.count + 1)
        }
        return String(cleaned.prefix(30))
    }

    public func saveCurrentQuery(for tabID: UUID, name: String) async {
        guard let tab = tabs.first(where: { $0.id == tabID }) else { return }

        let finalName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !finalName.isEmpty else { return }

        let connectionID = tab.connectionID ?? selectedConnectionID
        let database = tab.database ?? selectedDatabase

        if let index = savedQueries.firstIndex(where: { $0.name == finalName }) {
            savedQueries[index].sql = tab.sql
            savedQueries[index].connectionID = connectionID
            savedQueries[index].database = database
            savedQueries[index].savedAt = Date()
        } else {
            savedQueries.append(
                SavedQuery(
                    name: finalName,
                    connectionID: connectionID,
                    database: database,
                    sql: tab.sql
                )
            )
        }

        savedQueries.sort { $0.savedAt > $1.savedAt }

        do {
            try await savedQueryStore.save(savedQueries)
        } catch {
            host?.reportError(failureText(error))
        }
    }

    public func loadSavedQuery(_ query: SavedQuery, into tabID: UUID) {
        updateTab(tabID) {
            $0.sql = query.sql
            $0.syntaxCheckMessage = nil
            $0.syntaxCheckFailed = false
        }
    }

    public func deleteSavedQuery(_ query: SavedQuery) async {
        savedQueries.removeAll { $0.id == query.id }
        do {
            try await savedQueryStore.save(savedQueries)
        } catch {
            host?.reportError(failureText(error))
        }
    }

    // MARK: 页签 / 编辑器

    public func newQueryTab() {
        // **先切到数据库区再建页签**（2026-10-02 需求提出者实测：在工作区里点「新建查询」，
        // 页签建好了、界面还停在工作区 ⇒ 看起来像"点了没反应"）。
        // 放在这一个入口里而不是菜单按钮上：菜单 / 命令面板 / 界面按钮最终都走这里。
        host?.selectActivityItem(.database)
        let tab = QueryTab(title: L(.workspaceTabTitle, host?.nextTabNumber() ?? 1))
        tabs.append(tab)
        selectedTabID = tab.id
    }

    /// 用户点了「取消」（高危确认框的退出口）。
    public func cancelPendingExecution() {
        pendingExecution = nil
    }

    /// 格式化当前页签（与「编辑 → 格式化」同一入口）。
    public func formatActiveQuery() {
        guard let tabID = activeQueryTab?.id else { return }
        host?.formatQuery(tabID: tabID)
    }
}

import Foundation
import DoyahCore

// MARK: - 工作区族 · 任务定义（`FR-STD-DB-TASK-001`）

extension WorkspaceFeature {

    /// 把当前页签存成一条任务定义：目标库取**当前库**，连接取这个页签的连接。
    ///
    /// - Returns: 失败时的可读原因（成功为 `nil`）—— 界面直接显示它，不再自己拼话术。
    @discardableResult
    public func saveCurrentTabAsSQLTask(
        tabID: UUID,
        name: String,
        accessMode: SQLTaskDefinition.AccessMode,
        rowLimitText: String,
        requiresApproval: Bool
    ) async -> String? {
        guard let tab = tabs.first(where: { $0.id == tabID }) else {
            return L(.sqlTaskNoTab)
        }

        let limitText = rowLimitText.trimmingCharacters(in: .whitespacesAndNewlines)
        var rowLimit: Int?
        if !limitText.isEmpty {
            guard let value = Int(limitText) else { return L(.sqlTaskRowLimitInvalid) }
            rowLimit = value
        }

        let definition = SQLTaskDefinition(
            name: name,
            sql: tab.sql,
            connectionID: tab.connectionID ?? selectedConnectionID,
            connectionName: selectedConnection?.name,
            targetDatabase: (tab.database ?? selectedDatabase ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines),
            accessMode: accessMode,
            rowLimit: rowLimit,
            requiresApproval: requiresApproval
        )

        do {
            let saved = try await sqlTaskStore.save(definition)
            await host?.loadSQLTasks()
            // 存完就绑上：用户刚写的这条定义，下一次执行的基准就是它。
            boundSQLTaskIDs[tabID] = saved.id
            reportStatus(L(.sqlTaskSavedStatus, saved.name))
            return nil
        } catch {
            let message = host?.errorText(for: error) ?? error.localizedDescription
            host?.reportError(message)
            return message
        }
    }
}

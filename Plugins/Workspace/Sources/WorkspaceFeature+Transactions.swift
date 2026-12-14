import Foundation
import DoyahCore

// MARK: - 工作区族 · 事务命令（FR-EXEC-15）

extension WorkspaceFeature {

    /// 事务命令的统一执行路径：**先由状态机判定能不能做**，再发命令，再按结果更新界面。
    public func performTransactionCommand(
        for tabID: UUID,
        _ decide: (inout TransactionSession) -> TransactionAction
    ) async {
        guard let tab = tabs.first(where: { $0.id == tabID }),
              let key = host?.transactionKey(for: tab),
              let configuration = connections.first(where: { $0.id == key.connectionID }) else { return }

        var session = transactionSessions[key] ?? TransactionSession()
        let action = decide(&session)
        switch action {
        case .refuse(let refusal):
            reportStatus(host?.transactionRefusalMessage(refusal) ?? "")
            return
        case .commit, .rollback:
            // 先把状态落到内存，再发命令：命令失败时会改写回去。
            transactionSessions[key] = session
            do {
                let service = try await ensureService(for: configuration, database: key.database)
                if case .commit = action {
                    try await service.commit()
                    reportStatus(L(.transactionCommitted))
                } else {
                    try await service.rollback()
                    reportStatus(L(.transactionRolledBack))
                }
            } catch {
                // 命令没成功：状态退回「事务已结束」，别让界面显示「已提交」而库里其实没有。
                session.serverCommandFailed()
                transactionSessions[key] = session
                host?.reportError(host?.errorText(for: error) ?? error.localizedDescription)
            }
        case .begin, .nothing:
            transactionSessions[key] = session
        }
    }
}

import Foundation

// `FR-NTS-NOTE-SYNC-001` 判据 ⑥ —— **从云端副本全量还原**：判据 ⑥ 的“拉”那一半。
//
// 为什么拆出这一个文件：`CloudSyncService.swift` 已在基线之上，`check-code-shape.py` 不收它再长
// （文件级棘轮）。本片只加「全量还原」这一路，与增量拉取（`pull`）是两个语义：它不读本地游标。

extension CloudSyncService {

    /// 一页记录（带显式 `updatedAfter`；`nil` = **不带上限过滤** ⇒ 从云端第一条开始取）。
    ///
    /// 全量还原（`restoreAll`）要的就是 `nil`：本地游标可能已指到云端最新，
    /// 照游标拉会一条也拉不到 —— 那不是「本地丢了能恢复」，是「拉了个空」。
    public func fetchPage(token: String, family: SyncFamily, updatedAfter: Date?) throws -> [CloudNoteRow] {
        var query: [(String, String)] = [("select", "*"), ("order", "updated_at.asc"), ("limit", String(pageLimit))]
        // 游标**按家族各读各的**（`CloudSyncState.cursor(for:)`）：两条表的 `updated_at` 序列
        // 互不相干，共用一格会把「比笔记旧的那半页待办」当成已见过（下行静默丢条）。
        if let after = updatedAfter {
            query.append(("updated_at", "gte.\(CloudSyncCoding.iso8601String(after))"))
        }
        let response = try send(
            CloudAuthHTTPRequest(
                method: "GET",
                url: endpoints.tableURL(family.tableName, query: query),
                headers: ["Authorization": "Bearer \(token)"]
            )
        )
        guard (200...299).contains(response.status) else {
            throw CloudSyncError.server(code: "HTTP_\(response.status)", status: response.status)
        }
        do {
            return try CloudSyncCoding.decoder().decode([CloudNoteRow].self, from: response.body)
        } catch {
            throw CloudSyncError.malformedResponse
        }
    }

    // MARK: `FR-NTS-NOTE-SYNC-001` 判据 ⑥ —— 从云端副本全量还原

    /// 全量还原的结果读数（判据 ⑥ 要能报「还原了几页、几条、几条是墓碑、有没有拉到最后一页」）。
    public struct RestoreReport: Equatable, Sendable {
        /// 拉了几页。
        public var pages: Int
        /// 云端回了多少行（含同刻边界的重复行）。
        public var fetched: Int
        /// 真正新见并落进本地账的行数。
        public var applied: Int
        /// 其中墓碑（已删）行数。
        public var tombstones: Int
        /// 是否拉到了最后一页（`false` = 中途断了 / 撞页数上限 —— 如实说没还原完）。
        public var complete: Bool
    }

    /// ⑥ **本地数据丢失后从云端副本全量还原**：**不看本地游标**，从云端第一条一路拉到底。
    ///
    /// 为什么与 `pull` 分开：`pull` 是增量（从本地游标往后拉），本地库一旦丢了，游标也丢了 ——
    /// 用一个空游标去 `pull` 恰好等价于全量，但那只是巧合；真丢库后游标可能还在（状态文件活在别处），
    /// 照它拉就是空。所以这一路显式不带 `updated_after`，并且**不依赖本地已有状态**。
    ///
    /// 口径：
    ///   · 每页先进决胜账（`ledger.apply`）—— 与增量同一条 LWW 规则，不另起一套；
    ///   · 页与页之间用**临时游标**推进（只在这一次调用里用），拉完把游标落到最后一页；
    ///   · 撞到「整页都是游标同刻的重复行」⇒ 停（再拉也是同一页），`complete = false` 如实报；
    ///   · 中途传输 / 服务端错 ⇒ 抛错，游标不前移（下一次重来还是从云端第一条开始）。
    @discardableResult
    public func restoreAll(family: SyncFamily = .note,
                           onPage: (([CloudNoteRow]) async throws -> Void)? = nil) async throws -> RestoreReport {
        let token = try requireToken()
        var scan = SyncCursor()
        var pages = 0
        var fetched = 0
        var applied = 0
        var tombstones = 0
        var complete = false
        while pages < maxRestorePages {
            let page = try fetchPage(token: token, family: family, updatedAfter: scan.updatedAfter)
            pages += 1
            fetched += page.count
            let records = page.map(\.record)
            let unseen = scan.unseen(in: records)
            _ = ledger.apply(unseen)
            applied += unseen.count
            tombstones += unseen.filter(\.isTombstone).count
            for row in page where revision(for: row.uid, family: family) < row.rev {
                state.revByUID[CloudSyncState.revKey(family: family, uid: row.uid)] = row.rev
            }
            // 落库（判据 ⑥ 的第二半）：调用方在这一页就写进本地库；它抛错 = 整个还原停在这一页。
            if let onPage { try await onPage(page) }
            let before = scan
            scan.advance(with: records)
            if page.count < pageLimit { complete = true; break }
            if scan == before { break }
        }
        state.setCursor(scan, for: family)
        try stateStore.save(state)
        return RestoreReport(pages: pages, fetched: fetched, applied: applied,
                             tombstones: tombstones, complete: complete)
    }

}

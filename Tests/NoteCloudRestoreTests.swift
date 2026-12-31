import XCTest
@testable import DoyahCore
@testable import DoyahStudioApp

/// `FR-NTS-NOTE-SYNC-001` 判据 ⑥ —— **本地数据丢失后可从云端副本恢复**（2026-12-29 落地）。
///
/// 三件各自判：① 交换面正文能解回来（`NoteBodyExchange.parse`）· ② `restoreAll` 不看本地游标、
/// 一页页拉到底、断网如实抛错 · ③ 云端行落进真 SQLite 库（新建 / 更新 / 墓碑 / 坏行不挡其余）。
final class NoteCloudRestoreTests: XCTestCase {

    // MARK: - 假 PostgREST（只认本片用到的那一种 GET）

    private final class FakeCloud: CloudAuthTransport, @unchecked Sendable {
        var rows: [CloudNoteRow] = []
        var online = true
        private(set) var requests: [URL] = []

        func send(_ request: CloudAuthHTTPRequest) throws -> CloudAuthHTTPResponse {
            guard online else { throw CloudSyncError.transport("offline (fake cloud)") }
            requests.append(request.url)
            let components = URLComponents(url: request.url, resolvingAgainstBaseURL: false)
            let query = Dictionary((components?.queryItems ?? []).map { ($0.name, $0.value ?? "") },
                                   uniquingKeysWith: { first, _ in first })
            var all = rows
            if let after = query["updated_at"], after.hasPrefix("gte."),
               let bound = CloudSyncCoding.parseDate(String(after.dropFirst(4))) {
                all = all.filter { $0.updatedAt >= bound }
            }
            all.sort { $0.updatedAt < $1.updatedAt }
            let limit = Int(query["limit"] ?? "") ?? 200
            let page = Array(all.prefix(limit))
            let body = (try? CloudSyncCoding.encoder().encode(page)) ?? Data("[]".utf8)
            return CloudAuthHTTPResponse(status: 200, body: body)
        }
    }

    private func makeService(_ transport: FakeCloud,
                             store: CloudSyncStateStore = MemoryCloudSyncStateStore()) throws -> CloudSyncService {
        try CloudSyncService(
            endpoints: CloudSyncEndpoints(environmentID: "doyah-notes-test-env"),
            transport: transport,
            stateStore: store,
            tokenProvider: { "test-access-token" }
        )
    }

    private func row(_ uid: String, title: String? = "标题", content: String? = nil,
                     updatedAt: TimeInterval, deletedAt: TimeInterval? = nil,
                     pinned: Bool? = nil, tags: [String]? = nil,
                     notebookUid: String? = nil, rev: Int = 1) -> CloudNoteRow {
        CloudNoteRow(uid: uid, ownerId: nil, title: title, content: content, contentType: "text/plain",
                     notebookUid: notebookUid, tags: tags, pinned: pinned, rev: rev,
                     updatedAt: Date(timeIntervalSince1970: updatedAt),
                     deletedAt: deletedAt.map { Date(timeIntervalSince1970: $0) }, deviceId: "mac-a")
    }

    // MARK: - ① 交换面解析

    func testExchangeParseRoundTripsCanonicalJSON() {
        let body = NoteBody(spans: [
            NoteSpan(text: "加粗一句", styles: [.bold]),
            NoteSpan(text: "待办一条", block: .task(checked: true)),
        ])
        let json = NoteBodyExchange.json(body)
        guard let parsed = NoteBodyExchange.parse(json) else { return XCTFail("规范 JSON 解不回来") }
        XCTAssertEqual(parsed.spans.count, 2)
        XCTAssertEqual(parsed.spans[0].text, "加粗一句")
        XCTAssertTrue(parsed.spans[0].styles.contains(.bold))
        XCTAssertEqual(parsed.spans[1].block, .task(checked: true))
        XCTAssertEqual(NoteBodyExchange.json(parsed), json, "同形往返：写回逐字相同")
    }

    func testExchangeParseRefusesGarbage() {
        XCTAssertNil(NoteBodyExchange.parse("not json"))
        XCTAssertNil(NoteBodyExchange.parse("{\"version\":2}"), "没有 spans 数组 ⇒ 不猜")
    }

    // MARK: - ② restoreAll

    func testRestoreAllPullsFromTheTopEvenWhenLocalCursorIsAtLatest() async throws {
        let cloud = FakeCloud()
        cloud.rows = [row("A", updatedAt: 100, rev: 1), row("B", updatedAt: 200, rev: 1)]
        // 本地游标已经指到最新（B 的时刻）—— 照游标拉会一条也拉不到
        let store = MemoryCloudSyncStateStore()
        var stale = try store.load()
        var cursor = stale.cursor
        cursor.advance(with: cloud.rows.map(\.record))
        stale.cursor = cursor
        try store.save(stale)

        let service = try makeService(cloud, store: store)
        let report = try await service.restoreAll()

        XCTAssertEqual(report.applied, 2, "真丢库后游标在、库不在 —— 仍要拉回两条")
        XCTAssertEqual(report.fetched, 2)
        XCTAssertTrue(report.complete)
    }

    func testRestoreAllPagesUntilExhausted() async throws {
        let cloud = FakeCloud()
        cloud.rows = (0..<5).map { row("N\($0)", updatedAt: TimeInterval(100 + $0), rev: 1) }
        let service = try makeService(cloud)
        service.pageLimit = 2

        let report = try await service.restoreAll()

        XCTAssertEqual(report.applied, 5)
        XCTAssertTrue(report.complete, "页数 >1 也要拉到底")
        XCTAssertGreaterThanOrEqual(report.pages, 3)
        XCTAssertEqual(service.cursor.updatedAfter, Date(timeIntervalSince1970: 104), "游标落到最后一页的最大时刻")
    }

    func testRestoreAllReportsTombstones() async throws {
        let cloud = FakeCloud()
        cloud.rows = [row("A", updatedAt: 100), row("B", updatedAt: 200, deletedAt: 200, rev: 2)]
        let service = try makeService(cloud)

        let report = try await service.restoreAll()

        XCTAssertEqual(report.applied, 2)
        XCTAssertEqual(report.tombstones, 1)
    }

    func testRestoreAllThrowsWhenOfflineAndDoesNotMoveCursor() async throws {
        let cloud = FakeCloud()
        cloud.rows = [row("A", updatedAt: 100)]
        cloud.online = false
        let store = MemoryCloudSyncStateStore()
        let service = try makeService(cloud, store: store)

        do {
            _ = try await service.restoreAll()
            XCTFail("断网应当抛错")
        } catch {
            // expected
        }
        let saved = try store.load()
        XCTAssertNil(saved.cursor.updatedAfter, "抛错就没落盘：游标不前移")
    }

    // MARK: - ③ 云端行落进真 SQLite 库

    private func makeLibrary() throws -> (NoteLibrary, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cloud-restore-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return (NoteLibrary(databaseURL: directory.appendingPathComponent("notes.sqlite3")), directory)
    }

    func testCloudRestoreWritesNotesIntoLibrary() async throws {
        let (library, directory) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: directory) }

        let body = NoteBody(spans: [NoteSpan(text: "从云端回来的第一行")])
        let exchange = NoteBodyExchange.json(body)
        let idA = UUID().uuidString
        let idB = UUID().uuidString
        let rows = [
            row(idA, title: "云端标题", content: exchange, updatedAt: 100, pinned: true, tags: ["云"]),
            row(idB, title: "带笔记本", content: exchange, updatedAt: 200, notebookUid: "no-such-notebook"),
        ]

        let report = try await NoteCloudRestore(library: library).apply(rows)

        XCTAssertEqual(report.created, 2)
        XCTAssertEqual(report.updated, 0)
        XCTAssertEqual(report.placementSkipped, 1, "本地没有那个笔记本 ⇒ 只落笔记、记一条跳过（不新建笔记本）")
        let notes = try await library.load()
        XCTAssertEqual(notes.count, 2)
        let a = try XCTUnwrap(notes.first { $0.id == UUID(uuidString: idA) })
        XCTAssertEqual(a.title, "云端标题")
        XCTAssertEqual(a.body, "从云端回来的第一行")
        XCTAssertEqual(a.tags, ["云"])
        XCTAssertTrue(a.isPinned)
        XCTAssertEqual(a.updatedAt, Date(timeIntervalSince1970: 100), "updatedAt 用云端那个时刻，不是此刻")
    }

    func testCloudRestoreIsIdempotentOnSecondRun() async throws {
        let (library, directory) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: directory) }
        let rows = [row(UUID().uuidString, title: "一", content: NoteBodyExchange.json(NoteBody(spans: [NoteSpan(text: "x")])), updatedAt: 100)]

        let first = try await NoteCloudRestore(library: library).apply(rows)
        let second = try await NoteCloudRestore(library: library).apply(rows)

        XCTAssertEqual(first.created, 1)
        XCTAssertEqual(second.created, 0)
        XCTAssertEqual(second.updated, 1, "第二次跑是覆盖更新，不产生副本")
        let finalCount = try await library.load().count
        XCTAssertEqual(finalCount, 1)
    }

    func testCloudRestoreAppliesTombstoneAndSkipsBadUID() async throws {
        let (library, directory) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: directory) }
        let id = UUID()
        _ = try await library.upsert(NoteDraft(title: "将被删", body: "正文"), id: id)

        let rows = [
            row(id.uuidString, title: "将被删", updatedAt: 300, deletedAt: 300, rev: 2),
            row("not-a-uuid", title: "坏行", updatedAt: 400),
        ]
        let report = try await NoteCloudRestore(library: library).apply(rows)

        XCTAssertEqual(report.tombstoned, 1)
        XCTAssertEqual(report.skippedInvalidUID, 1)
        let remaining = try await library.load()
        XCTAssertTrue(remaining.isEmpty, "墓碑行落下来之后列表里不再有它")
        let tombstoneAt = try await library.deletedAt(id: id)
        XCTAssertEqual(tombstoneAt, Date(timeIntervalSince1970: 300),
                       "墓碑时刻用云端的那个，不是此刻")
    }

    // MARK: - ⑦ 云端可关闭：关掉后本机功能一个不少（读数）

    func testCloudOffLeafsLocalNotesFullyUsable() async throws {
        let (library, directory) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: directory) }

        // 还原到**进这条之前**的开关值 —— 不是写死 `true`：写死会把 `doyah.notes.cloudSyncEnabled`
        // 留在开的那一档，下一条 `AccountFlowTests.testCloudSyncToggleDefaultsToOff…`（默认关）就红。
        let previousSync = CloudSyncPreference.isEnabled()
        CloudSyncPreference.setEnabled(false)
        defer { CloudSyncPreference.setEnabled(previousSync) }

        XCTAssertFalse(CloudSyncPreference.isEnabled())
        let saved = try await library.upsert(NoteDraft(title: "离线写的", body: "离线正文", tags: ["本机"]), id: UUID())
        let found = try await library.search("离线")
        XCTAssertEqual(found.notes.map(\.id), [saved.id], "关掉云端：建 + 搜照常")
        let listed = try await library.load()
        XCTAssertEqual(listed.count, 1, "关掉云端：列表照常")
    }
}

/// 命令那一层（真 `AppState`）：云端关掉时还原入口**开口就拒**、一个字节不动。
@MainActor
final class NoteCloudRestoreCommandTests: XCTestCase {

    func testCloudOffRefusesRestoreAndSaysWhy() async {
        // 还原到**进这条之前**的开关值 —— 不是写死 `true`：写死会把 `doyah.notes.cloudSyncEnabled`
        // 留在开的那一档，下一条 `AccountFlowTests.testCloudSyncToggleDefaultsToOff…`（默认关）就红。
        let previousSync = CloudSyncPreference.isEnabled()
        CloudSyncPreference.setEnabled(false)
        defer { CloudSyncPreference.setEnabled(previousSync) }

        let state = AppState()
        await state.restoreNotesFromCloud()

        XCTAssertEqual(state.statusMessage, L(.notesCloudRestoreNeedsSync),
                       "云端关掉 ⇒ 如实说「先登录并打开同步」，不去连网")
    }
}

import XCTest
@testable import DoyahCore

// `FR-NTS-NOTE-SEARCH-001` ③「万条笔记检索有可接受响应」的读数（2026-12-19 补）。
//
// 口径：
//   · 真 SQLite 文件 + 真 FTS5 触发器（与 `NoteStoreSQLiteTests` 同一条纪律，不用 `:memory:`）；
//   · 1 万条笔记、其中 200 条（每 50 条一条）含「洞庭湖」与「骑行」；
//   · 两条检索路线各量一次：≥3 字中文（全文检索 `fullText`）与 2 字中文（子串兜底 `substring`）；
//   · 断言只取**量级上限**（挡「一搜就卡死」这种量级问题，不拿机器速度当判据）：
//     fullText ≤ 500 ms、substring ≤ 1500 ms；实际读数由末尾 `print` 记下（证据进 `.agent/evidence/`）。
final class NoteSearchScaleTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("doyah-note-scale-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    func testTenThousandNotesSearchStaysWithinAcceptedLatency() throws {
        let url = directory.appendingPathComponent(NoteDatabase.fileName, isDirectory: false)
        let database = try NoteDatabase(path: url.path)

        let total = 10_000
        let hits = 200
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        try database.transaction {
            for index in 0..<total {
                let isHit = index % 50 == 0
                let body = isHit
                    ? "第 \(index) 条：环洞庭湖骑行计划与尺八练习"
                    : "第 \(index) 条：普通笔记正文，编号 \(index % 97)"
                let note = Note(
                    id: UUID(),
                    title: "笔记 \(index)",
                    body: body,
                    tags: index % 100 == 0 ? ["骑行装备"] : [],
                    source: NoteSource(
                        kind: .manual,
                        connectionName: nil,
                        fingerprint: "fp-\(index)",
                        capturedAt: base
                    ),
                    createdAt: base,
                    updatedAt: base.addingTimeInterval(TimeInterval(index)),
                    containsRowData: false
                )
                _ = try database.upsert(note)
            }
        }
        XCTAssertEqual(try database.noteCount(), total)

        let fullTextStart = Date()
        let fullText = try database.search("洞庭湖")
        let fullTextMs = Date().timeIntervalSince(fullTextStart) * 1000
        XCTAssertEqual(fullText.route, .fullText, "≥3 字中文应当走全文检索")
        XCTAssertEqual(fullText.notes.count, hits)

        let substringStart = Date()
        let substring = try database.search("骑行")
        let substringMs = Date().timeIntervalSince(substringStart) * 1000
        XCTAssertEqual(substring.route, .substring, "2 字中文 trigram 切不出 token ⇒ 走子串兜底")
        XCTAssertEqual(substring.notes.count, hits)

        XCTAssertLessThan(fullTextMs, 500, "1 万条笔记上的全文检索超过 500 ms：实读 \(Int(fullTextMs)) ms")
        XCTAssertLessThan(substringMs, 1500, "1 万条笔记上的子串兜底检索超过 1500 ms：实读 \(Int(substringMs)) ms")

        print(
            "FR-NTS-NOTE-SEARCH-001 ③ 万条检索读数：10,000 条 · fullText 命中 \(fullText.notes.count) 条 \(Int(fullTextMs)) ms · "
                + "substring 命中 \(substring.notes.count) 条 \(Int(substringMs)) ms"
        )
    }
}

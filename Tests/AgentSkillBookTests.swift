import XCTest
@testable import DoyahCore

/// `AgentSkillBook`（`FR-AGT-CORE-CTX-002` 技能段的生产来源）的机械判据。
///
/// 判四件事：数组根 / 对象根两种形状都认；缺 `name` 的条目不认；缺文件的目录 ⇒ 空表（不报错、不编）；
/// 校验仍归 `AgentSkillLibrary.load`（字段缺 ⇒ 出 issue）。
final class AgentSkillBookTests: XCTestCase {

    private func json(_ text: String) -> Data { Data(text.utf8) }

    func testParsesArrayRoot() {
        let data = json("""
        [{"name":"导出表","applicability":"要导出时","triggers":["导出"],
          "steps":[{"tool":"read_file","summary":"读表结构"}],"disclosure":"只说步骤"}]
        """)
        let skills = AgentSkillBook.parse(data)
        XCTAssertEqual(skills.count, 1)
        XCTAssertEqual(skills.first?.name, "导出表")
        XCTAssertEqual(skills.first?.triggers, ["导出"])
        XCTAssertEqual(skills.first?.steps.first?.tool, "read_file")
        XCTAssertEqual(skills.first?.disclosure, "只说步骤")
    }

    func testParsesObjectRoot() {
        let data = json("""
        {"skills":[{"name":"a","applicability":"x","triggers":["t"],
          "steps":[{"tool":"search","summary":"s"}],"disclosure":"d"}]}
        """)
        XCTAssertEqual(AgentSkillBook.parse(data).map(\.name), ["a"])
    }

    func testGarbageAndNamelessEntriesYieldNothing() {
        XCTAssertTrue(AgentSkillBook.parse(json("not json")).isEmpty)
        XCTAssertTrue(AgentSkillBook.parse(json("{\"other\":1}")).isEmpty)
        XCTAssertTrue(AgentSkillBook.parse(json("[{\"applicability\":\"x\"}]")).isEmpty,
                      "缺 name 的条目不认，不编一个名字出来")
    }

    func testLoadReturnsEmptyWhenNoRegistryFile() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("skill-book-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let result = AgentSkillBook.load(workspacePath: dir.path)
        XCTAssertTrue(result.skills.isEmpty, "没有登记档 ⇒ 空表（不是错误）")
        XCTAssertTrue(result.isClean)
    }

    func testLoadReadsWorkspaceRegistryAndValidates() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("skill-book-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(".doyah"),
                                                withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let good = """
        [{"name":"好技能","applicability":"总是","triggers":["t"],
          "steps":[{"tool":"read_file","summary":"读"}],"disclosure":"说步骤"},
         {"name":"缺披露","applicability":"总是","triggers":["t"],
          "steps":[{"tool":"read_file","summary":"读"}],"disclosure":""}]
        """
        try good.write(to: dir.appendingPathComponent(AgentSkillBook.relativePath),
                       atomically: true, encoding: .utf8)
        let result = AgentSkillBook.load(workspacePath: dir.path)
        XCTAssertEqual(result.skills.map(\.name), ["好技能"], "合法的收下")
        XCTAssertFalse(result.isClean, "缺 disclosure ⇒ 校验面出 issue（不静默当作可用）")
        XCTAssertTrue(result.issues.contains { $0.skill == "缺披露" })
    }
}

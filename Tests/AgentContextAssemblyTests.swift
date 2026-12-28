import XCTest
@testable import DoyahCore

/// `FR-AGT-CORE-CTX-002` 上下文装配（2026-12-27 主人令 E1）的机械判据。
///
/// 判五件事：
/// ① 段序固定（同输入两次装配逐字节一致；系统提示 → 指令链 → 记忆 → 技能 → 会话历史 → 本轮输入 + 引用块）；
/// ② 指令链超 64KB 按层截断并如实报「哪一层、多少字节」；
/// ③ 技能正文未按需披露时**不在提示词里**（负例：把正文塞进来 ⇒ 判红）；
/// ④ 记忆固定在记忆段（负例：塞进正文 / 系统提示 ⇒ 判红）；
/// ⑤ 装配是纯函数（不读时钟 / 网络 / 盘）。
final class AgentContextAssemblyTests: XCTestCase {

    private func rule(_ layer: String, _ text: String) -> AgentProjectRuleSource {
        AgentProjectRuleSource(relativePath: layer, text: text)
    }

    private func skill(_ name: String, applicability: String = "什么时候用它", triggers: [String] = ["暗号"]) -> AgentSkill {
        AgentSkill(name: name, applicability: applicability, triggers: triggers,
                   steps: [.init(tool: "read_file", summary: "读一下")],
                   disclosure: "能说：名称与步骤")
    }

    private func fullInput() -> AgentContextAssembly.Input {
        AgentContextAssembly.Input(
            systemPrompt: "你是助手。",
            rules: [rule("AGENTS.md", "项目规矩一"), rule(".doyah/rules/10-门禁.md", "门禁规矩")],
            memory: ["记住：回答用中文"],
            skills: [skill("s1"), skill("s2")],
            disclosedSkills: ["s1"],
            history: [LLMTurn(role: "user", content: "先前的问"), LLMTurn(role: "assistant", content: "先前的答")],
            userInput: "本轮要做什么",
            references: [.activeTab(title: "a.sql", kind: "query")])
    }

    // MARK: - ① 段序固定且逐字节可复现

    func testSectionsFollowTheFixedOrderAndAreDeterministic() {
        let input = fullInput()
        let first = AgentContextAssembly.assemble(input)
        let second = AgentContextAssembly.assemble(input)

        XCTAssertEqual(first, second, "同输入两次装配必须逐字节一致")
        XCTAssertEqual(first.sections, AgentContextAssembly.Section.allCases,
                       "六段齐时必须按固定段序：系统提示 → 指令链 → 记忆 → 技能 → 会话历史 → 本轮输入")

        let headers = ["【指令链】", "【记忆】", "【技能】", "【会话历史】", "【本轮输入】"]
        var last = first.prompt.startIndex
        XCTAssertTrue(first.prompt.hasPrefix("你是助手。"), "系统提示在最前")
        for header in headers {
            guard let range = first.prompt.range(of: header) else { return XCTFail("缺段：\(header)") }
            XCTAssertGreaterThan(range.lowerBound, last, "段序被弄乱：\(header) 出现在上一段之前")
            last = range.lowerBound
        }
        XCTAssertEqual(AgentContextAssembly.diagnose(input: input, output: first), [])
    }

    func testDiagnoseFlagsBrokenSectionOrder() {
        let input = fullInput()
        let out = AgentContextAssembly.assemble(input)
        let broken = AgentContextAssembly.Output(prompt: out.prompt,
                                                 sections: [.memory, .systemPrompt, .instructions],
                                                 report: out.report)
        XCTAssertTrue(AgentContextAssembly.diagnose(input: input, output: broken).contains(.sectionOrderBroken))
    }

    // MARK: - ② 指令链 64KB 按层截断并如实报

    func testInstructionChainOver64KBReportsWhichLayerAndHowManyBytes() {
        let a = String(repeating: "a", count: 40_000)
        let b = String(repeating: "b", count: 40_000)
        let c = String(repeating: "c", count: 1_000)
        let input = AgentContextAssembly.Input(
            systemPrompt: "S",
            rules: [rule("AGENTS.md", a), rule(".doyah/rules/10.md", b), rule(".doyah/rules/20.md", c)])

        let out = AgentContextAssembly.assemble(input)

        XCTAssertEqual(AgentContextAssembly.instructionBudgetBytes, 64 * 1024)
        XCTAssertEqual(out.report.truncations.count, 2, "超预算的两层都要逐层报")
        XCTAssertEqual(out.report.truncations[0].layer, ".doyah/rules/10.md")
        XCTAssertEqual(out.report.truncations[0].keptBytes, 65_536 - 40_000)
        XCTAssertEqual(out.report.truncations[0].droppedBytes, 40_000 - (65_536 - 40_000))
        XCTAssertEqual(out.report.truncations[1].layer, ".doyah/rules/20.md")
        XCTAssertEqual(out.report.truncations[1].keptBytes, 0)
        XCTAssertEqual(out.report.truncations[1].droppedBytes, 1_000)
        XCTAssertTrue(out.prompt.contains("去掉 \(40_000 - (65_536 - 40_000)) 字节"), out.prompt.prefix(200).description)
        XCTAssertTrue(out.prompt.contains(".doyah/rules/10.md"), "截断报告要点名是哪一层")
        XCTAssertTrue(out.prompt.contains("### AGENTS.md"), "预算内的第一层原样保留")
    }

    func testInstructionChainWithinBudgetIsUntouched() {
        let input = AgentContextAssembly.Input(systemPrompt: "S",
                                               rules: [rule("AGENTS.md", "项目规矩一")])
        let out = AgentContextAssembly.assemble(input)
        XCTAssertTrue(out.report.truncations.isEmpty)
        XCTAssertTrue(out.prompt.contains("项目规矩一"))
    }

    func testTruncatedPrefixNeverSplitsAMultiByteCharacter() {
        // 中文每字 3 字节：预算 4 字节只能留 1 个字（3 字节），不能切出半个字。
        let kept = AgentContextAssembly.prefixBytes(of: "汉汉字", fitting: 4)
        XCTAssertEqual(kept, "汉")
        XCTAssertEqual(kept.utf8.count, 3)
    }

    // MARK: - ③ 技能正文只在按需披露时进提示词

    func testUndisclosedSkillBodyNeverEntersThePrompt() {
        let input = fullInput()
        let out = AgentContextAssembly.assemble(input)

        let disclosed = skill("s1")
        let hidden = skill("s2")
        XCTAssertTrue(out.prompt.contains(AgentSkillLibrary.promptFragment(for: disclosed)),
                      "已披露的技能要带正文")
        XCTAssertFalse(out.prompt.contains(AgentSkillLibrary.promptFragment(for: hidden)),
                       "未披露的技能正文不许进提示词")
        XCTAssertTrue(out.prompt.contains("· 技能「s2」：什么时候用它"), "未披露的只列名称与适用面")
        XCTAssertEqual(out.report.skillNames, ["s1", "s2"])
        XCTAssertEqual(out.report.skillBodies, ["s1"])
        XCTAssertEqual(AgentContextAssembly.diagnose(input: input, output: out), [])
    }

    func testDiagnoseFlagsSkillBodyWithoutDisclosure() {
        let input = fullInput()
        let out = AgentContextAssembly.assemble(input)
        // 负例：把未披露那份的正文硬塞进提示词 ⇒ 判红。
        let leaked = AgentContextAssembly.Output(
            prompt: out.prompt + "\n" + AgentSkillLibrary.promptFragment(for: skill("s2")),
            sections: out.sections, report: out.report)
        XCTAssertTrue(AgentContextAssembly.diagnose(input: input, output: leaked).contains(.skillBodyWithoutDisclosure))
    }

    // MARK: - ④ 记忆固定在记忆段

    func testMemoryIsFixedInItsOwnSection() {
        let input = fullInput()
        let out = AgentContextAssembly.assemble(input)

        guard let memoryHeader = out.prompt.range(of: "【记忆】"),
              let skillHeader = out.prompt.range(of: "【技能】"),
              let memoryLine = out.prompt.range(of: "- 记住：回答用中文") else {
            return XCTFail("记忆段没装出来")
        }
        XCTAssertTrue(memoryHeader.lowerBound < memoryLine.lowerBound && memoryLine.lowerBound < skillHeader.lowerBound,
                      "记忆要在记忆段里（指令链之后、技能之前）")
        XCTAssertEqual(out.prompt.components(separatedBy: "记住：回答用中文").count - 1, 1, "只出现一次")
        XCTAssertEqual(out.report.memoryEntries, 1)
        XCTAssertEqual(AgentContextAssembly.diagnose(input: input, output: out), [])
    }

    func testDiagnoseFlagsMemoryStuffedIntoTheBody() {
        // 负例：把同一条记忆也塞进系统提示（正文）⇒ 判红。
        var input = fullInput()
        input.systemPrompt += "\n记住：回答用中文"
        let out = AgentContextAssembly.assemble(input)
        XCTAssertTrue(AgentContextAssembly.diagnose(input: input, output: out).contains(.memoryOutsideMemorySection))
    }

    // MARK: - ⑤ 纯函数（不读时钟 / 网络 / 盘）

    func testAssemblerIsPureAndNeverTouchesClockNetworkOrDisk() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent("Core/AgentContextAssembly.swift"),
                              encoding: .utf8)
        let code = Self.stripComments(text)
        for forbidden in ["Date()", "URLSession", "FileManager", "ProcessInfo", "UUID()", "Task {"] {
            XCTAssertFalse(code.contains(forbidden), "装配器不许碰 \(forbidden)（判据 ⑤：纯函数、不读时钟 / 网络 / 盘）")
        }
    }

    private static func stripComments(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                guard let range = line.range(of: "//") else { return String(line) }
                return String(line[line.startIndex..<range.lowerBound])
            }
            .joined(separator: "\n")
    }

    // MARK: - 接线：AgentSystemPrompt.build 走装配器、缺省时旧输出不变

    func testSystemPromptBuildDelegatesToTheAssembler() {
        let endpoint = "http://127.0.0.1:11434/v1"
        let legacy = AgentSystemPrompt.build(model: "m", endpoint: endpoint, workspacePath: "/w",
                                             references: [.activeTab(title: "a.sql", kind: "query")])
        XCTAssertTrue(legacy.contains("【工作区】/w"))
        XCTAssertTrue(legacy.contains("【本次上下文】"))
        XCTAssertFalse(legacy.contains("【指令链】"), "缺省参数 ⇒ 不凭空多出段")

        let wired = AgentSystemPrompt.build(model: "m", endpoint: endpoint, workspacePath: "/w",
                                            references: [],
                                            instructions: [rule("AGENTS.md", "项目规矩一")],
                                            memory: ["记住：回答用中文"],
                                            skills: [skill("s1")],
                                            disclosedSkills: [])
        guard let chain = wired.range(of: "【指令链】"),
              let memory = wired.range(of: "【记忆】"),
              let skills = wired.range(of: "【技能】") else { return XCTFail("段没装出来") }
        XCTAssertTrue(chain.lowerBound < memory.lowerBound && memory.lowerBound < skills.lowerBound)
        XCTAssertTrue(wired.contains("项目规矩一"))
        XCTAssertFalse(wired.contains(AgentSkillLibrary.promptFragment(for: skill("s1"))),
                       "没披露 ⇒ 正文不进提示词")
    }

    // MARK: - 生产入口接线（2026-12-27 E1 收口 · 源锚点）

    /// 判据 ③④ 的生产那一半：对话循环真的把指令链 / 记忆 / 技能交给各自那一段。
    /// 只判装配器不判接线，就会出现「Core 全绿、真跑起来还是老样子」（E1 的 🟡 就是这一半）。
    func testChatLoopWiresInstructionsMemoryAndSkills() throws {
        let url = StateSourceScope.url("Plugins/Agent/Sources/AgentFeature+Chat.swift")
        let text = try String(contentsOf: url, encoding: .utf8)
        for needle in ["instructions: promptContext.instructions",
                       "memory: promptContext.memory",
                       "skills: skillBook.skills",
                       "disclosedSkills: Set(disclosed.map(\\.name))",
                       "AgentSkillBook.load(workspacePath: workspacePath)",
                       "AgentProjectRules.load(workspacePath: workspacePath).sources",
                       "AgentMemoryRetrieval.lines("] {
            XCTAssertTrue(text.contains(needle), "生产入口缺 `\(needle)` —— E1 没接到生产那条路上")
        }
        XCTAssertFalse(text.contains("AgentMemoryRetrieval.references("),
                       "记忆不许再走引用块（要固定在【记忆】段）")
        XCTAssertTrue(text.contains("remaining.projectRules = nil"),
                      "指令链只走 instructions 段：facts 里的 projectRules 必须摘掉，否则同一份规矩出现两遍")
    }
}

import Foundation

/// **上下文装配**（`FR-AGT-CORE-CTX-002` · 2026-12-27 主人令 E1）。
///
/// 口径（概设 §18.2 的不变量，一段一名）：
/// `系统提示 → 指令链（工作区 AGENTS.md 级联，总字节预算 64KB，超预算按层级截断并如实报）→ 记忆（小、每轮）`
/// `→ 技能（常驻仅名称与描述，正文按需拉取）→ 会话历史 → 本轮输入 + 引用块`。
///
/// 三条纪律：
/// 1. **纯函数**：不读时钟、不读网络、不读盘 —— 同输入两次装配**逐字节一致**，段序就是 `Section.allCases`；
/// 2. **截断要报**：指令链超过预算时按层截断，`Report.truncations` 逐层写明「截了哪一层、去掉多少字节」；
/// 3. **技能正文按需**：没被披露的技能只列名称与适用面，**正文（`AgentSkillLibrary.promptFragment`）不进提示词**。
public enum AgentContextAssembly {

    /// 段的固定次序（**`allCases` 的顺序就是段序**，改动会立刻被判据抓到）。
    public enum Section: String, CaseIterable, Equatable, Sendable {
        case systemPrompt
        case instructions
        case memory
        case skills
        case history
        case input
    }

    /// 指令链的总字节预算（`UTF-8` 字节，不是字符 —— 中文 3 字节）。
    public static let instructionBudgetBytes = 64 * 1024

    /// 一次装配的输入（全部由调用方注入：这一层不认识任何 IO）。
    public struct Input: Equatable, Sendable {
        /// 系统提示正文（身份 / 工具面 / 数据边界 …）。
        public var systemPrompt: String
        /// 指令链：工作区规则文件（按层级顺序：项目级在前，工具级在后）。
        public var rules: [AgentProjectRuleSource]
        /// 记忆：每轮都带的那几条（小）。
        public var memory: [String]
        /// 技能登记（常驻的只有名称与描述）。
        public var skills: [AgentSkill]
        /// 本轮按需披露了的技能名（只有这些的**正文**才进提示词）。
        public var disclosedSkills: Set<String>
        /// 会话历史（按时间顺序）。
        public var history: [LLMTurn]
        /// 本轮输入（用户原话 + 提及注记）。
        public var userInput: String
        /// 引用块（表结构摘要 / 文件段 / 记忆条 …，走既有 `AgentContextAssembler` 的边界过滤）。
        public var references: [AgentContextReference]
        /// 引用块的预算。
        public var limits: AgentContextLimits

        public init(systemPrompt: String,
                    rules: [AgentProjectRuleSource] = [],
                    memory: [String] = [],
                    skills: [AgentSkill] = [],
                    disclosedSkills: Set<String> = [],
                    history: [LLMTurn] = [],
                    userInput: String = "",
                    references: [AgentContextReference] = [],
                    limits: AgentContextLimits = AgentContextLimits()) {
            self.systemPrompt = systemPrompt
            self.rules = rules
            self.memory = memory
            self.skills = skills
            self.disclosedSkills = disclosedSkills
            self.history = history
            self.userInput = userInput
            self.references = references
            self.limits = limits
        }
    }

    /// 一层指令链被截掉多少（判据 ② 的「哪一层、多少字节」）。
    public struct RuleTruncation: Equatable, Sendable {
        public var layer: String
        public var keptBytes: Int
        public var droppedBytes: Int

        public init(layer: String, keptBytes: Int, droppedBytes: Int) {
            self.layer = layer
            self.keptBytes = keptBytes
            self.droppedBytes = droppedBytes
        }
    }

    /// 装配读数（截断报告 + 哪些技能只列了名、正文有没有进）。
    public struct Report: Equatable, Sendable {
        public var budgetBytes: Int
        public var truncations: [RuleTruncation]
        /// 列进提示词的技能名（按登记顺序）。
        public var skillNames: [String]
        /// 正文进了提示词的技能名（**必须**是已披露的那些）。
        public var skillBodies: [String]
        public var memoryEntries: Int
        public var historyTurns: Int

        public init(budgetBytes: Int, truncations: [RuleTruncation] = [], skillNames: [String] = [],
                    skillBodies: [String] = [], memoryEntries: Int = 0, historyTurns: Int = 0) {
            self.budgetBytes = budgetBytes
            self.truncations = truncations
            self.skillNames = skillNames
            self.skillBodies = skillBodies
            self.memoryEntries = memoryEntries
            self.historyTurns = historyTurns
        }
    }

    /// 一次装配的产物。
    public struct Output: Equatable, Sendable {
        /// 装配好的整段文本（同输入两次逐字节一致）。
        public var prompt: String
        /// 实际出现的段（**按固定段序**）。
        public var sections: [Section]
        public var report: Report

        public init(prompt: String, sections: [Section], report: Report) {
            self.prompt = prompt
            self.sections = sections
            self.report = report
        }
    }

    /// 装配判据（做坏的那几档；正常装配应返回空数组）。
    public enum Violation: String, Equatable, Sendable {
        /// 段序不是「系统提示 → 指令链 → 记忆 → 技能 → 会话历史 → 本轮输入」。
        case sectionOrderBroken
        /// 未披露的技能正文出现在提示词里（判据 ③ 负例）。
        case skillBodyWithoutDisclosure
        /// 记忆被塞进系统提示 / 本轮输入（而不是固定在记忆段，判据 ④ 负例）。
        case memoryOutsideMemorySection
    }

    // MARK: - 装配

    /// 按固定段序装配整段提示词（**纯函数**）。
    public static func assemble(_ input: Input) -> Output {
        var blocks: [String] = []
        var sections: [Section] = []
        var report = Report(budgetBytes: instructionBudgetBytes)

        // ① 系统提示
        if !input.systemPrompt.isEmpty {
            sections.append(.systemPrompt)
            blocks.append(input.systemPrompt)
        }

        // ② 指令链（64KB 字节预算，按层截断并如实报）
        if !input.rules.isEmpty {
            blocks.append(instructionsBlock(of: input.rules, report: &report))
            sections.append(.instructions)
        }

        // ③ 记忆（小、每轮；**固定在这一段**，不混进正文）
        let memoryLines = input.memory
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !memoryLines.isEmpty {
            var lines = ["【记忆】"]
            lines.append(contentsOf: memoryLines.map { "- " + $0 })
            blocks.append(lines.joined(separator: "\n"))
            sections.append(.memory)
            report.memoryEntries = memoryLines.count
        }

        // ④ 技能（常驻仅名称与描述；正文只给已披露的）
        if !input.skills.isEmpty {
            blocks.append(skillsBlock(input: input, report: &report))
            sections.append(.skills)
        }

        // ⑤ 会话历史
        if !input.history.isEmpty {
            var lines = ["【会话历史】"]
            lines.append(contentsOf: input.history.map { "\($0.role): \($0.content)" })
            blocks.append(lines.joined(separator: "\n"))
            sections.append(.history)
            report.historyTurns = input.history.count
        }

        // ⑥ 本轮输入 + 引用块
        var inputLines: [String] = []
        let trimmedInput = input.userInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedInput.isEmpty {
            inputLines.append("【本轮输入】")
            inputLines.append(input.userInput)
        }
        if !input.references.isEmpty {
            let payload = AgentContextAssembler.assemble(input.references, limits: input.limits)
            if !inputLines.isEmpty { inputLines.append("") }
            inputLines.append("【本次上下文】（已按边界过滤；被截断 / 被挡掉的段会如实标注）")
            inputLines.append(payload.promptFragment)
        }
        if !inputLines.isEmpty {
            blocks.append(inputLines.joined(separator: "\n"))
            sections.append(.input)
        }

        return Output(prompt: blocks.joined(separator: "\n\n"), sections: sections, report: report)
    }

    /// 指令链那一段：按层拼，超 64KB 按层截断（UTF-8 边界），逐层记进 `report.truncations`。
    static func instructionsBlock(of rules: [AgentProjectRuleSource], report: inout Report) -> String {
        var lines: [String] = ["【指令链】（工作区规则；总预算 \(instructionBudgetBytes) 字节，按层级顺序）"]
        var remaining = instructionBudgetBytes
        for rule in rules {
            let bytes = rule.text.utf8.count
            let layer = rule.relativePath
            if bytes <= remaining {
                remaining -= bytes
                lines.append("### " + layer)
                lines.append(rule.text)
                continue
            }
            let kept = prefixBytes(of: rule.text, fitting: remaining)
            let keptBytes = kept.utf8.count
            let dropped = bytes - keptBytes
            report.truncations.append(RuleTruncation(layer: layer, keptBytes: keptBytes, droppedBytes: dropped))
            if keptBytes > 0 {
                lines.append("### " + layer)
                lines.append(kept)
            }
            lines.append("（截断：\(layer) 只留 \(keptBytes) 字节，去掉 \(dropped) 字节 —— 指令链超过 \(instructionBudgetBytes) 字节预算）")
            remaining = 0
        }
        return lines.joined(separator: "\n")
    }

    /// 技能那一段：没披露的只写「名称 + 适用面」；披露了的才把正文（`promptFragment`）拼进来。
    static func skillsBlock(input: Input, report: inout Report) -> String {
        var lines: [String] = ["【技能】（常驻只列名称与适用面；正文按需拉取）"]
        for skill in input.skills {
            report.skillNames.append(skill.name)
            if input.disclosedSkills.contains(skill.name) {
                report.skillBodies.append(skill.name)
                lines.append(AgentSkillLibrary.promptFragment(for: skill))
            } else {
                lines.append("· 技能「\(skill.name)」：\(skill.applicability)")
            }
        }
        return lines.joined(separator: "\n")
    }

    /// 取一段文本的前缀，使它的 UTF-8 字节数 ≤ `budget`（不切坏多字节字符）。
    static func prefixBytes(of text: String, fitting budget: Int) -> String {
        guard budget > 0 else { return "" }
        if text.utf8.count <= budget { return text }
        var used = 0
        var end = text.startIndex
        for index in text.indices {
            let size = text[index].utf8.count
            if used + size > budget { break }
            used += size
            end = text.index(after: index)
        }
        return String(text[..<end])
    }

    // MARK: - 判据（做坏的那几档）

    /// 对一次装配结果做**反例判定**（判据 ①③④ 的负例都从这里出）。
    public static func diagnose(input: Input, output: Output) -> [Violation] {
        var violations: [Violation] = []

        // ① 段序必须是固定次序的子序列
        let order = Section.allCases
        let indices = output.sections.compactMap { order.firstIndex(of: $0) }
        if indices != indices.sorted() || Set(output.sections).count != output.sections.count {
            violations.append(.sectionOrderBroken)
        }

        // ③ 未披露的技能正文不许出现在提示词里
        for skill in input.skills where !input.disclosedSkills.contains(skill.name) {
            if output.prompt.contains(AgentSkillLibrary.promptFragment(for: skill)) {
                violations.append(.skillBodyWithoutDisclosure)
                break
            }
        }

        // ④ 记忆必须只出现在记忆段（系统提示 / 本轮输入里不许有）
        let memoryLines = input.memory
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if memoryLines.contains(where: { input.systemPrompt.contains($0) || input.userInput.contains($0) }) {
            violations.append(.memoryOutsideMemorySection)
        }

        return violations
    }
}

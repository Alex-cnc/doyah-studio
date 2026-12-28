import Foundation

/// **技能登记档的生产来源**（`FR-AGT-CORE-CTX-002` 技能段 · 2026-12-27 E1 收口）。
///
/// 落点：`<workspace>/.doyah/skills.json` —— 与 `.doyah/rules`（`AgentProjectRules`）同一个
/// 工作区级配置目录（跟着工作区走，不另开全局表）。
///
/// 形状认两种根：
///   · 数组根 `[ { "name": …, "applicability": …, "triggers": […], "steps": [{"tool": …, "summary": …}], "disclosure": … } ]`
///   · 对象根 `{"skills": [ …同上一项… ]}`
///
/// 本类型只做「读 + 解」（解析是宿主侧的事，见 `AgentSkillLibrary` 的注释）；**校验仍归
/// `AgentSkillLibrary.load`**：字段缺 / 触发引用了注册表里没有的工具 / 重名，一样判红。
/// 文件不存在、读不了、解不出来 ⇒ 空表（不报错、不编一条技能出来）。
public enum AgentSkillBook {

    /// 登记档的相对路径（工作区根下）。
    public static let relativePath = ".doyah/skills.json"

    /// 解析（纯函数）。
    public static func parse(_ data: Data) -> [AgentSkill] {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let items: [[String: Any]]
        if let array = root as? [[String: Any]] {
            items = array
        } else if let object = root as? [String: Any], let array = object["skills"] as? [[String: Any]] {
            items = array
        } else {
            return []
        }
        return items.compactMap(skill(from:))
    }

    /// 一条技能（缺 `name` ⇒ 这条不认，交给 `AgentSkillLibrary` 的校验面判红）。
    static func skill(from item: [String: Any]) -> AgentSkill? {
        guard let name = item["name"] as? String else { return nil }
        let steps: [AgentSkill.Step] = ((item["steps"] as? [[String: Any]]) ?? []).compactMap { step in
            guard let tool = step["tool"] as? String else { return nil }
            return AgentSkill.Step(tool: tool, summary: (step["summary"] as? String) ?? "")
        }
        return AgentSkill(name: name,
                          applicability: (item["applicability"] as? String) ?? "",
                          triggers: (item["triggers"] as? [String]) ?? [],
                          steps: steps,
                          disclosure: (item["disclosure"] as? String) ?? "")
    }

    /// 读工作区登记档并交给 `AgentSkillLibrary.load` 校验。缺文件 / 读不了 ⇒ 空表。
    public static func load(workspacePath: String) -> AgentSkillLibrary.LoadResult {
        let url = URL(fileURLWithPath: workspacePath).appendingPathComponent(relativePath)
        guard let data = try? Data(contentsOf: url) else {
            return AgentSkillLibrary.LoadResult(skills: [], issues: [])
        }
        return AgentSkillLibrary.load(parse(data))
    }
}

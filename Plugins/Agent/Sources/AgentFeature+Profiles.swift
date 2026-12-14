import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers
import DoyahCore
import DoyahPlatform
import DoyahQueryCore

// 端点档、模型配置与 MCP 桥、对话记忆

extension AgentFeature {

    /// 保存智能体配置；`apiKey` 传 `nil` 表示不改动已保存的 Key，传空串表示清除。
    @discardableResult
    public func saveAgentConfiguration(_ incoming: AgentConfiguration, apiKey: String?) async -> Bool {
        // **多档（`FR-AI-32`）不许被"保存一次"吃掉**：面板这一版只编辑**当前档**（多档编辑面在下一笔），
        // 它交上来的是一个"单档形状"的草稿 ⇒ 在这里把**别档原样留住**，只更新当前档那一格，
        // 再取草稿的全局三格（总开关 / 配额 / 护栏）。留住别档是宿主（真值持有者）的责任，不是面板的。
        var configuration = incoming
        if let edited = incoming.activeProfile, let existing = agentConfiguration.activeProfile {
            var merged = existing
            merged.name = edited.name
            merged.presetID = edited.presetID
            merged.endpoint = edited.endpoint
            merged.model = edited.model
            merged.timeoutSeconds = edited.timeoutSeconds
            // **真值源跟着档走**（`FR-AI-25` 信息面）：窗口 / 价目是这一档的属性，
            // 面板交上来的草稿里带着它；不并这一格 = 用户填了价目、保存后**静默消失**。
            merged.pricing = edited.pricing
            configuration = agentConfiguration
            configuration.updateProfile(merged)
            configuration.isEnabled = incoming.isEnabled
            configuration.quota = incoming.quota
            configuration.guardPolicy = incoming.guardPolicy
            // **授权粒度**（`FR-AI-34`）：面板上有这个选择器，从前这里没并 ⇒
            // 选「每个动作都问」保存后等于没选（开关点了不生效，且没有任何提示）。
            configuration.scopeMode = incoming.scopeMode
        }

        do {
            try await agentConfigurationStore.save(configuration)
            agentConfiguration = configuration
        } catch {
            errorMessage = L(.agentSaveFailed, failureText(error))
            return false
        }

        if let apiKey {
            let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            let keyStore = agentKeyStore(forProfile: configuration.activeProfile)
            do {
                if trimmed.isEmpty {
                    try keyStore.deleteAPIKey()
                    agentAPIKey = nil
                    hasAgentAPIKey = false
                } else {
                    try keyStore.setAPIKey(trimmed)
                    agentAPIKey = trimmed
                    hasAgentAPIKey = true
                }
            } catch {
                // 配置已存下、Key 没存下：如实告知，不要把失败吞掉。
                errorMessage = L(.agentSaveFailed, failureText(error))
                return false
            }
        }

        statusMessage = L(.agentSaved)
        return true
    }

    /// 每档一把密钥：条目名 = 档的 `secretKey`（`agent.api-key.<档 id>`），
    /// 老配置那一档仍用 `agent.api-key` —— 迁移过的 key 照旧读得回来。
    public func agentKeyStore(forProfile profile: AgentProfile?) -> AgentKeyStore {
        FileAgentSecretStore(entryKey: profile?.secretKey ?? FileAgentSecretStore.apiKeySlot)
    }

    /// 某一档**已存的密钥**（按这一档自己的条目取，不是「当前档那把」）。
    public func storedAgentKey(for profile: AgentProfile?) -> String? {
        guard let profile else { return nil }
        return (try? agentKeyStore(forProfile: profile).apiKey()) ?? nil
    }

    /// 把「有没有 Key / Key 本体」对齐到**当前档**。切档、增删档之后都要跑一遍，
    /// 否则面板显示的还是上一档的结论（「看着配好了、发出去 401」）。
    public func refreshActiveAgentKey() {
        let key = storedAgentKey(for: agentConfiguration.activeProfile)
        agentAPIKey = key
        hasAgentAPIKey = !(key?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    /// 把界面草稿写回**当前档**（切档 / 保存面板时调，否则改的只是内存里的输入框）。
    ///
    /// 档名与预设 id 也一并写回：档名是这一档的属性，从前草稿里带的是建壳时的 `default`，
    /// 保存一次就把用户起的名字**改回 `default`**（改名功能等于不存在）。
    @discardableResult
    public func updateActiveAgentProfile(endpoint: String, model: String,
                                  timeoutSeconds: TimeInterval,
                                  pricing: AgentModelPricing?,
                                  name: String? = nil,
                                  presetID: String? = nil) async -> Bool {
        guard var profile = agentConfiguration.activeProfile else { return false }
        profile.endpoint = endpoint
        profile.model = model
        profile.timeoutSeconds = timeoutSeconds
        profile.pricing = pricing
        if let name {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { profile.name = trimmed }
        }
        if let presetID { profile.presetID = presetID }
        var configuration = agentConfiguration
        configuration.updateProfile(profile)
        do {
            try await agentConfigurationStore.save(configuration)
        } catch {
            errorMessage = L(.agentSaveFailed, failureText(error))
            return false
        }
        agentConfiguration = configuration
        return true
    }

    /// 切档。落到盘上的是同一份配置 —— 只有 `activeProfileID` 变。
    /// **切完立刻换密钥读数**：下一次请求用的就是这个档的端点 / 模型 / 密钥（不必重启）。
    @discardableResult
    public func selectAgentProfile(id: String) async -> Bool {
        var configuration = agentConfiguration
        guard configuration.setActiveProfile(id: id) else { return false }
        do {
            try await agentConfigurationStore.save(configuration)
        } catch {
            errorMessage = L(.agentSaveFailed, failureText(error))
            return false
        }
        agentConfiguration = configuration
        refreshActiveAgentKey()
        return true
    }

    /// 新增一档（空档：端点 / 模型名留给人填）并切过去。到上限 ⇒ `limitReached`，一档都不加。
    @discardableResult
    public func addAgentProfile(name: String? = nil) async -> AgentProfileActionResult {
        var configuration = agentConfiguration
        guard configuration.canAddProfile else { return .limitReached }
        let profile = AgentProfile(name: name ?? "档 \(configuration.profiles.count + 1)")
        guard configuration.addProfile(profile, makeActive: true) else { return .limitReached }
        return await persistProfileMutation(configuration)
    }

    /// 复制当前档并切到副本。**密钥不复制**：副本有自己的条目键，第一次用要填一把（`FR-AI-32` ③）。
    @discardableResult
    public func duplicateAgentProfile(id: String, name: String? = nil) async -> AgentProfileActionResult {
        var configuration = agentConfiguration
        guard configuration.canAddProfile else { return .limitReached }
        let source = configuration.profiles.first { $0.id == id }
        let copyName = name ?? ((source?.name ?? "档") + " 2")
        guard configuration.duplicateProfile(id: id, name: copyName) != nil else {
            return source == nil ? .notFound : .limitReached
        }
        return await persistProfileMutation(configuration)
    }

    /// 删一档。**最后一档拒绝删**（`refusedLastProfile`）—— 没有档 = 没有可用配置。
    /// 删掉的档如果存过密钥，条目一并清（不留「看不见但还在」的密钥）。
    @discardableResult
    public func deleteAgentProfile(id: String) async -> AgentProfileActionResult {
        var configuration = agentConfiguration
        guard let target = configuration.profiles.first(where: { $0.id == id }) else { return .notFound }
        switch configuration.deleteProfile(id: id) {
        case .refusedLastProfile:
            return .lastProfile
        case .notFound:
            return .notFound
        case .deleted:
            let result = await persistProfileMutation(configuration)
            guard result == .applied else { return result }
            try? agentKeyStore(forProfile: target).deleteAPIKey()
            return .applied
        }
    }

    /// 改档名（空名拒绝）。
    @discardableResult
    public func renameAgentProfile(id: String, name: String) async -> Bool {
        var configuration = agentConfiguration
        guard configuration.renameProfile(id: id, name: name) else { return false }
        do {
            try await agentConfigurationStore.save(configuration)
        } catch {
            errorMessage = L(.agentSaveFailed, failureText(error))
            return false
        }
        agentConfiguration = configuration
        return true
    }

    /// 读配置（**幂等**：读过就返回内存里那份）。
    ///
    /// 读不出来 ⇒ 当没配，但把原因留在 `agentMCPLoadError` 里 —— 面板据此说「配置读不了：…」，
    /// 而不是让用户对着一个「未配置」发呆。
    @discardableResult
    public func loadAgentMCPConfiguration() -> MCPClientConfiguration {
        if agentMCPConfigurationLoaded { return agentMCPConfiguration }
        switch MCPClientConfiguration.load() {
        case .success(let loaded):
            agentMCPConfiguration = loaded ?? MCPClientConfiguration()
            agentMCPLoadError = nil
        case .failure(let error):
            agentMCPConfiguration = MCPClientConfiguration()
            agentMCPLoadError = error.detail
        }
        agentMCPConfigurationLoaded = true
        return agentMCPConfiguration
    }

    /// 存配置（界面那一半的落盘口）：写文件 → 更新内存 → **关掉旧进程**（下次对话按新配置发现）。
    ///
    /// 返回 `nil` = 存成功。写不进去（目录建不出来 / 编码失败）**如实返回原因**，
    /// 不许「看起来存了、其实没写」—— 那会让用户在面板上改半天而配置一动不动。
    @discardableResult
    public func saveAgentMCPConfiguration(_ configuration: MCPClientConfiguration) -> MCPClientConfigurationError? {
        let url = MCPClientConfiguration.defaultFileURL
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                   withIntermediateDirectories: true)
            guard let data = configuration.encoded() else { return .malformed("encode") }
            try data.write(to: url, options: .atomic)
        } catch {
            return .malformed(url.lastPathComponent)
        }
        agentMCPConfiguration = configuration
        agentMCPConfigurationLoaded = true
        agentMCPLoadError = nil
        // 配置变了 ⇒ 旧进程按旧配置起的，必须关掉（否则「改了命令还在用老进程」这种假象没人查得出）。
        resetAgentMCP()
        return nil
    }

    /// 现在就连一次（面板上的「保存并重连」/「重新连接」）：先丢掉旧桥，再按当前配置发现。
    ///
    /// 返回发现结果（每条 server 的状态），面板直接拿它这一轮的读数。
    @discardableResult
    public func connectAgentMCPNow() async -> [MCPClientServerReport] {
        resetAgentMCP()
        _ = await agentMCPReady()
        return agentMCPReports
    }

    /// 连上用户自配的 MCP server，并把远端工具并进**同一张**注册表（`FR-AI-21` ①）。
    ///
    /// 起进程是同步阻塞的 ⇒ 挪进 `detached`：一条慢 server 不许把主 actor（整个窗口）拖住。
    public func agentMCPReady() async -> (registry: AgentToolRegistry, bridge: MCPClientBridge?) {
        if let agentMCPRegistry { return (agentMCPRegistry, agentMCPBridge) }
        let configuration = loadAgentMCPConfiguration()
        let bridge = MCPClientBridge(configuration: configuration,
                                     inheritedEnvironment: ProcessInfo.processInfo.environment) { _, plan in
            MCPStdioTransport(plan: plan)
        }
        let reports = await Task.detached(priority: .userInitiated) { bridge.discover() }.value
        let merged = AgentToolRegistry.standard.merging(bridge.discoveredDefinitions())
        agentMCPBridge = bridge
        agentMCPRegistry = merged.registry
        agentMCPReports = reports
        return (merged.registry, bridge)
    }

    /// 改过 MCP 配置（或想重连）⇒ 关掉旧进程、下次对话重新发现。
    public func resetAgentMCP() {
        agentMCPBridge?.shutdown()
        agentMCPBridge = nil
        agentMCPRegistry = nil
        agentMCPReports = []
        agentMCPLoadError = nil
    }

    /// 重读一次投影（面板打开、以及每次写 / 删之后调）。
    public func refreshAgentMemory(now: Date = Date()) {
        guard let desk = agentMemoryDesk else {
            agentMemorySnapshot = nil
            return
        }
        agentMemorySnapshot = desk.snapshot(now: now)
    }

    public func openAgentMemory() {
        agentMemoryNotice = nil
        refreshAgentMemory()
        isAgentMemoryPresented = true
    }

    /// **写入的唯一入口**：对话里他说了「记住…」。
    ///
    /// 返回值 = 判定结论（`nil` = 这句话不是在让我记东西）；界面与判据读同一个结论。
    /// 放在端点判定之前调 —— 「记住」是人的指令，跟模型在不在线无关；
    /// 脏内容谁要写都拒（触发方式与内容闸都在 `AgentMemoryWriteGate` / `AgentMemoryIntake`）。
    @discardableResult
    public func rememberAgentMemoryFromPrompt(_ prompt: String,
                                       workspacePath: String,
                                       round: Int? = nil,
                                       at date: Date = Date()) -> AgentMemoryNotice? {
        let desk = AgentMemoryDesk(workspace: workspacePath, connection: selectedConnection?.name)
        guard let notice = desk.rememberFromPrompt(prompt, round: round, at: date) else { return nil }
        agentMemoryNotice = notice
        refreshAgentMemory(now: date)
        return notice
    }

    /// 删一条（**真删**：事实源整份重写 + 派生索引重建）。
    public func deleteAgentMemory(id: String) {
        guard let desk = agentMemoryDesk else { return }
        agentMemoryNotice = desk.delete(id: id)
        refreshAgentMemory()
    }

    /// 清空这个工作区的记忆（界面那边先问一次，这里不再问）。
    public func clearAgentMemory() {
        guard let desk = agentMemoryDesk else { return }
        agentMemoryNotice = desk.clear()
        refreshAgentMemory()
    }

    /// 重建派生索引（「索引是可重建的派生缓存」那条的可点动作）。
    public func rebuildAgentMemoryIndex() {
        guard let desk = agentMemoryDesk else { return }
        agentMemoryNotice = desk.rebuildIndex()
        refreshAgentMemory()
    }
}

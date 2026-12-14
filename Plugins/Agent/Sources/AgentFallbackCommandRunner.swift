import Foundation
import DoyahCore

/// 宿主不在时的兜底命令执行器（独立进程那条路，与宿主 `AgentLocalCommandRunner` 的
/// 「没注入 shell」那一支同形）。正常路径永远由宿主注入带 Agent shell 的那一份
/// （`AgentHost.agentCommandRunner(for:limits:)`）。
struct AgentFallbackCommandRunner: AgentCommandRunner {
    var limits = AgentCommandLimits()

    func run(executable: String, arguments: [String], workingDirectory: URL) async -> AgentCommandResult {
        let executor = AgentCommandExecutor()
        do {
            let run = try executor.run(executable: executable, arguments: arguments,
                                       workingDirectory: workingDirectory, limits: limits)
            return AgentCommandResult(
                exitCode: run.exitCode,
                standardOutput: run.standardOutput,
                standardError: run.standardError + (run.terminatedEarly
                    ? (run.timedOut ? "\n[命令超时 \(Int(run.limitsTimeoutHint))s 被终止]" : "\n[命令被取消]")
                    : ""))
        } catch {
            // 起不来就如实说"起不来"，**不要**编一个退出码 0 出来。
            return AgentCommandResult(exitCode: -1, standardOutput: "",
                                      standardError: "起进程失败：\(error)")
        }
    }
}

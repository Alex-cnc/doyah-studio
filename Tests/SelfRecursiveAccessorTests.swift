import XCTest

/// 「自己叫自己」的访问器 / 转发壳 —— 一旦写出来就是**启动即崩**（栈溢出，不是断言失败）。
///
/// 来历（2026-12-14 真机崩溃 `DoyahStudio-2026-12-14-221924.ips`）：
/// 把 Agent 族搬出宿主时，提取脚本把一个计算属性生成成了
/// `public var agentIMLanguage: AppLanguage { agentIMLanguage }` —— 读一下就无限递归，
/// 主线程在 `AgentFeature.agentIMLanguage.getter` 连打 7 帧后 `SIGSEGV / KERN_PROTECTION_FAILURE`。
/// 单测抓不到这类错（编译期合法、只有真跑到那条分支才炸），所以在这里做**源码面判据**。
///
/// 判两种形状（只认「整条体就是自己」这一种，不误伤正常调自己的重载）：
///   ① 计算属性：`var x: T { x }` / `{ self.x }`
///   ② 函数体：`func x(…) { x(…) }` / `{ return self.x(…) }`
final class SelfRecursiveAccessorTests: XCTestCase {

    private static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private static let scanRoots = ["App", "Plugins", "Core", "Platform", "CLI", "Tools"]

    private func swiftFiles() -> [URL] {
        var out: [URL] = []
        for root in Self.scanRoots {
            let base = Self.repoRoot.appendingPathComponent(root)
            guard let e = FileManager.default.enumerator(
                at: base,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }
            for case let url as URL in e where url.pathExtension == "swift" {
                if url.path.contains("/.build") { continue }
                out.append(url)
            }
        }
        return out
    }

    /// ① 计算属性整条体只有自己一个词。
    func testNoSelfRecursiveComputedProperty() throws {
        let pattern = try NSRegularExpression(
            pattern: #"\bvar\s+(\w+)\s*:\s*[^\{=\n]+\{\s*(?:self\.)?\1\s*\}"#
        )
        var hits: [String] = []
        for url in swiftFiles() {
            let text = try String(contentsOf: url, encoding: .utf8)
            let ns = text as NSString
            for m in pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let line = text.prefix(upTo: text.index(text.startIndex, offsetBy: m.range.location))
                    .components(separatedBy: "\n").count
                hits.append("\(url.lastPathComponent):\(line)")
            }
        }
        XCTAssertEqual(
            hits, [],
            "计算属性自己读自己 ⇒ 无限递归、启动即崩：\(hits.joined(separator: "、"))"
        )
    }

    /// ② 函数体只有「用**同一组实参名**调自己」这一句（重载委派不算：`nsColor(_ t:)` 里调
    ///    `nsColor(t.color(...))` 是正常写法，实参不同就不是同一个签名）。
    func testNoSelfRecursiveForwarderFunction() throws {
        let pattern = try NSRegularExpression(
            pattern: #"\bfunc\s+(\w+)\s*(?:<[^>\n]*>)?\(([^)\n]*)\)[^\{\n]*\{\s*(?:return\s+)?(?:self\.)?\1\s*\(([^)\n]*)\)\s*\}"#
        )
        var hits: [String] = []
        for url in swiftFiles() {
            let text = try String(contentsOf: url, encoding: .utf8)
            let ns = text as NSString
            for m in pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let params = ns.substring(with: m.range(at: 2))
                let args = ns.substring(with: m.range(at: 3))
                guard Self.paramNames(params) == Self.argNames(args) else { continue }
                let line = text.prefix(upTo: text.index(text.startIndex, offsetBy: m.range.location))
                    .components(separatedBy: "\n").count
                hits.append("\(url.lastPathComponent):\(line)")
            }
        }
        XCTAssertEqual(
            hits, [],
            "函数体只有一句用同一组实参调自己 ⇒ 无限递归、启动即崩：\(hits.joined(separator: "、"))"
        )
    }

    private static func paramNames(_ params: String) -> [String] {
        params.components(separatedBy: ",").compactMap { part -> String? in
            let head = part.components(separatedBy: ":").first ?? part
            let tokens = head.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            return tokens.last
        }
    }

    private static func argNames(_ args: String) -> [String] {
        // 空实参表（`f()`）要得到 `[]` 而不是 `[""]` —— 否则零参自调用判不出来。
        args.components(separatedBy: ",").compactMap { part -> String? in
            let trimmed = part.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return nil }
            if let colon = trimmed.firstIndex(of: ":") {
                return trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
            return trimmed
        }
    }
}

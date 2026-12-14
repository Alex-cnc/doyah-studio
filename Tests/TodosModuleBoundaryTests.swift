import XCTest

/// 待办族「真的搬出宿主」的判据。
///
/// 来历：`AppState` 里 31 个待办状态 + 35 个操作与 SQL 编辑器、连接、Agent 挤在同一个类里
/// （3,828 有效行 / 602 成员）。把它们搬进 `DoyahTodoCore.TodosFeature` 之后，这里守四件事：
/// 状态归插件、宿主只剩转发、插件不碰界面层、视图没绕过宿主直接摸插件。
///
/// 为什么这些要判：分层最容易被做成「换个文件名还是同一个巨类」——
/// 只要 `@Published` 还在宿主里，插件就拔不掉，判据必须读**源码归属**而不是读注释。
final class TodosModuleBoundaryTests: XCTestCase {

    private static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func text(_ path: String) throws -> String {
        try String(contentsOf: Self.repoRoot.appendingPathComponent(path), encoding: .utf8)
    }

    private static let plugin = "Plugins/Todos/Sources/TodosFeature.swift"
    private static let forwarder = "App/Features/Todos/AppState+Todos.swift"

    /// ① 存储属性归插件：`@Published` 那几份必须写在插件里，宿主一份都不许留。
    func testTodoStateIsDeclaredInThePluginNotTheHost() throws {
        let pluginText = try text(Self.plugin)
        let hostText = try text("App/AppState.swift")

        for name in ["todos", "todoEditorTitle", "todoInlineEditingID", "todoUndoRemoval", "todoNoteLinks"] {
            XCTAssertTrue(
                pluginText.contains("@Published public var \(name)"),
                "`\(name)` 没在插件里声明 ⇒ 状态还在宿主，插件拔不掉"
            )
            XCTAssertFalse(
                hostText.contains("@Published var \(name)"),
                "`\(name)` 仍由宿主声明 ⇒ 搬家没做成（两处各存一份就是两个事实源）"
            )
        }
    }

    /// ② 宿主只转发：同名成员的读写都落在 `todosFeature` 上（不是另存一份）。
    func testHostOnlyForwardsTheTodoState() throws {
        let forwarder = try text(Self.forwarder)

        for name in ["todos", "todoEditorTitle", "todoInlineEditingID"] {
            XCTAssertTrue(
                forwarder.contains("get { todosFeature.\(name) }"),
                "`\(name)` 的读没转发到插件"
            )
            XCTAssertTrue(
                forwarder.contains("set { todosFeature.\(name) = newValue }"),
                "`\(name)` 的写没转发到插件 ⇒ 会写出宿主独有的一份副本"
            )
        }
        XCTAssertFalse(
            forwarder.contains("var todos: [Todo] = ["),
            "转发壳里居然给了初始值 ⇒ 又是一份独立存储"
        )
    }

    /// ③ 插件不碰界面层：不许 `import AppKit` / `import SwiftUI`，文案走宿主协议。
    func testPluginDoesNotDragTheUILayerIn() throws {
        let pluginText = try text(Self.plugin)

        XCTAssertFalse(pluginText.contains("import AppKit"), "插件拖进了 AppKit ⇒ 拔出来还得带着界面层")
        XCTAssertFalse(pluginText.contains("import SwiftUI"), "插件拖进了 SwiftUI ⇒ 同上（Binding 只在宿主转发壳里造）")
        XCTAssertTrue(pluginText.contains("host?.text(key, arguments)"), "文案没走宿主协议 `text(_:_:)`")
        XCTAssertFalse(
            pluginText.contains("LocalizationManager.shared"),
            "插件直接用了宿主的本地化实现（注释里点名不算，实调才算）"
        )
        XCTAssertFalse(pluginText.contains("ErrorPresenter"), "插件直接用了宿主的错误翻译实现")
    }

    /// ④ 视图没绕过宿主：`todosFeature` 只许出现在宿主转发壳里。
    func testViewsOnlyTalkToTheHost() throws {
        let views = ["App/Views/TodoCalendarView.swift", "Plugins/Notes/Views/NotesPanel.swift"]

        for view in views {
            let text = try text(view)
            XCTAssertFalse(
                text.contains("todosFeature"),
                "`\(view)` 直接摸了插件 —— 视图与插件一旦直连，宿主那层门就没有守卫了"
            )
        }
    }

    /// ⑤ 宿主协议不许无限膨胀：待办族向宿主借的能力必须数得清（当前 9 条）。
    func testHostProtocolStaysSmall() throws {
        let pluginText = try text(Self.plugin)
        guard let start = pluginText.range(of: "public protocol TodosHost: AnyObject {"),
              // 协议体结束于紧随其后的 `public extension`（拿第一个 `}` 会被 `{ get }` 提前截断）
              let end = pluginText.range(of: "public extension TodosHost", range: start.upperBound..<pluginText.endIndex) else {
            return XCTFail("找不到 `TodosHost` 协议")
        }
        let body = pluginText[start.upperBound..<end.lowerBound]
        let requirements = body.components(separatedBy: "\n")
            .filter { $0.contains("func ") || $0.contains("var ") }
            .count

        XCTAssertLessThanOrEqual(
            requirements, 12,
            "待办族向宿主借了 \(requirements) 条能力 —— 超过 12 条说明这一族没真拆开，只是在插件里开了个宿主后门"
        )
        XCTAssertGreaterThanOrEqual(requirements, 6, "协议条目少得可疑（\(requirements) 条）")
    }

    /// ⑥ 期号/改期草稿这类**纯值类型**跟族一起搬：不许留在宿主里被插件反着引用。
    func testRescheduleDraftLivesWithTheFeature() throws {
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: Self.repoRoot.appendingPathComponent("Plugins/Todos/Sources/TodoRescheduleDraft.swift").path
            ),
            "`TodoRescheduleDraft` 没跟族搬走 ⇒ 插件要反着引用宿主类型"
        )
        let host = try text("App/AppState.swift")
        XCTAssertFalse(host.contains("struct TodoRescheduleDraft"), "宿主里还留着一份 ⇒ 两个同名类型")
    }
}

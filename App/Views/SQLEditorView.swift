import SwiftUI
import AppKit
import DoyahCore

/// SQL 编辑器：NSTextView 桥接。
///
/// - 关键字自动变成紫色，函数、字符串、注释、数字分别配色
/// - 静态检查（未闭合字符串/注释/括号）以红色下划线和提示条展示
struct SQLEditorView: NSViewRepresentable {
    /// 编辑器要显示的文本。由调用方决定是「编辑器草稿」还是「权威副本」
    /// （`QueryEditorBuffer.displayText(for:authoritative:)`）。
    ///
    /// **刻意不是 `@Binding`**（队列 `L-148`）：绑定写回等于每敲一个键都写全局 `AppState`
    /// ⇒ 整个窗口同步重算 + AppKit 布局，5,000 行实测 **31.74 ms/键**。
    /// 工作区编辑器（`CodeEditorView`）从一开始就是「按值传入 + 回调传出」，所以同一份
    /// 5,000 行 SQL 在工作区跟手、在数据库侧卡 —— 同一屏两个编辑面，两种接法。
    let text: String
    let databaseType: DatabaseType
    let diagnostics: [SQLDiagnostic]
    /// 命令通道只对当前页签生效。
    let tabID: UUID
    /// 每键回调：**只许写 `QueryEditorBuffer`**（重算范围 = 编辑区那一小块），
    /// 不许直接写 `AppState` —— 那是 `L-148` 量出来的 31 ms 的来源。
    var onTextChange: (String) -> Void = { _ in }
    /// 查询记忆索引（FR-AI-13 S4）：默认空索引 —— 无记忆时补全行为与历史版本一致。
    var memoryIndex = QueryMemory.Index()
    /// 记忆的隔离键（连接名）；nil 表示不按连接过滤。
    var memoryConnection: String?

    @ObservedObject private var commandCenter = EditorCommandCenter.shared

    /// 编辑器字体（FR-EDIT-26）：字体族与字号来自用户偏好，由 `FontManager` 统一交付。
    ///
    /// 改成计算属性（原来是一次性 `static let`）：偏好一改，这里必须跟着变 ——
    /// 否则会出现"设置里换了字体、编辑器还是旧字形"。
    static var baseFont: NSFont { Theme.nsFont(.mono) }
    static var keywordFont: NSFont {
        FontManager.shared.monospaceBoldNSFont(size: Theme.nsFont(.mono).pointSize)
    }

    /// 订阅字体偏好：偏好一变，SwiftUI 会重跑 `updateNSView`，编辑器据此换字体（无需父视图转发）。
    @ObservedObject private var fonts = FontManager.shared

    private static let tokenizers: [DatabaseType: SQLTokenizer] = [
        .postgresql: SQLTokenizer.standard(.postgresql),
        .gbase8a: SQLTokenizer.standard(.gbase8a)
    ]

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        // **重建前先把「最近一次选区」取出来**（2026-09-27 人工点验，需求提出者原话：
        // 「选择一段 SQL 执行之后，应该还在被选择态」）。
        //
        // 为什么会重建：执行时结果区先被清空（`showsResult` 变 false）再随结果出现（变 true），
        // 上面那四种 `VSplitView` 分支因此**换两次**，SwiftUI 会重新构造编辑器子树 ——
        // 拿到的是一个全新的 `NSTextView`，光标归 0，用户刚选中的那段 SQL 就"不见了"
        // （而且**焦点**也跟着丢：旧的那个 text view 就是第一响应者）。
        //
        // 选区本身一直在 `EditorCommandCenter` 里（编辑器每次移动光标都会上报），所以这里读出来、稍后放回去。
        // ⚠️ 必须在挂 `delegate` 之前读：新视图一旦挂上 delegate，会立刻上报一次 `(0,0)`，把记录冲掉。
        //
        // ⚠️⚠️ 读出来之后**先验证它还没过期**（位置 / 长度 / **内容**都对得上）：2026-09-27 现场，
        // 这里恢复的是 `21+22`，而那个偏移在文本改动之后已经不指向用户选的那段 —— 放回去等于
        // 把高亮搬到别的语句上，而「选中片段」跑的正是高亮那段 ⇒ 用户点 delete，跑的是别的。
        let reportedSelection = commandCenter.restorableSelection(tabID: tabID, in: text)
        if reportedSelection == nil,
           let recorded = commandCenter.selection(for: tabID),
           recorded.length > 0 {
            StartupLog.write(
                "编辑器重建：选区记录已过期（\(recorded.location)+\(recorded.length)，"
                + "当时是「\(commandCenter.recordedText(tabID: tabID) ?? "")」）⇒ 不恢复（页签 \(tabID.uuidString.prefix(8))）"
            )
        }

        let textView = SQLTextView(frame: .zero)
        textView.isRichText = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = true
        textView.font = Self.baseFont
        // 正文颜色与底色走**主题令牌**（与工作区编辑器同一套；2026-09-30 那次「数据库客户端与工作区
        // 配色差很大」的整改方向）：行号列画的是 `Surface.panel`，正文底色若还是系统
        // `textBackgroundColor`，两者会在列的接缝处对不上。
        textView.textColor = Theme.nsColor(TextTone.primary)
        textView.backgroundColor = Theme.nsSurfaceColor(Surface.content)
        textView.drawsBackground = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.usesFindBar = true
        // 左留白 = **行号列宽**（在文本进去之后由 `reloadLineNumbers()` 定，见 `LineNumberGutter`）：
        // 列就画在这条空档里，所以这里只把上下留白定下来。
        textView.textContainerInset = NSSize(width: 0, height: LineNumberGutter.verticalInset)
        textView.frame = NSRect(x: 0, y: 0, width: 600, height: 300)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.containerSize = NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 4
        textView.string = text
        // 行号列：**必须在文本进去之后算**（列宽由行数位数定，顺序反了会先按空文档算成 1 位）。
        // 与工作区编辑器同一件（`LineNumberGutter`）、同一份 Core 口径（`CodeLines`）。
        textView.reloadLineNumbers()
        // delegate **在这里才挂**：新视图挂上 delegate 后会立刻上报一次 `(0,0)` 选区，
        // 若在设置文本之前就挂上，会把上面刚读出来的「最近一次选区」冲掉（详见 `makeNSView` 顶部说明）。
        textView.delegate = context.coordinator

        // 行内灰字（`FR-EDIT-57`）：候选 = 本方言的关键字 / 内置函数 + 当前连接的查询记忆。
        textView.configureGhost(
            dialect: SQLDialectFactory.make(for: databaseType),
            memory: memoryIndex,
            connection: memoryConnection
        )

        context.coordinator.textView = textView
        // 登记「显示中的编辑器」：**执行时选区的唯一可信来源**（缓存记录会被重建 /
        // 外部文本同步冲掉，见 `EditorCommandCenter.selectionForExecution` 的现场说明）。
        commandCenter.register(textView: textView, for: tabID)
        context.coordinator.applyHighlighting()

        let scrollView = NSScrollView()
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        // **把选区放回去**（见 `makeNSView` 顶部的说明）。
        // 只认**非空**选区：空选区就是光标，强行放回会跟"载入文件 / 切页签后光标归 0"的既有语义打架。
        if let reportedSelection,
           reportedSelection.length > 0,
           NSMaxRange(reportedSelection) <= (textView.string as NSString).length {
            textView.setSelectedRange(reportedSelection)
            // 重建连**焦点**一起丢了（旧的 text view 就是第一响应者），不还回去的话
            // 选区没有高亮 —— 而需求要的正是"还看得见刚选的那段"。窗口此时可能还没挂上，故延后一拍。
            DispatchQueue.main.async {
                guard let window = textView.window, window.firstResponder !== textView else { return }
                window.makeFirstResponder(textView)
            }
            StartupLog.write(
                "编辑器重建：恢复选区 \(reportedSelection.location)+\(reportedSelection.length)（页签 \(tabID.uuidString.prefix(8))）"
            )
        }

        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? SQLTextView else { return }

        context.coordinator.parent = self
        // 方言 / 记忆索引可能跟着数据库类型或连接变了 ⇒ 重接一次候选（顺带重算灰字）。
        textView.configureGhost(
            dialect: SQLDialectFactory.make(for: databaseType),
            memory: memoryIndex,
            connection: memoryConnection
        )
        // 显示中的那个视图才算数（重建之后登记的必须是新的这个）。
        commandCenter.register(textView: textView, for: tabID)

        // 只有「外部改动」（载入文件 / 切换页签 / 工具栏命令）才覆写编辑器内容。
        // 中文输入法组字期间绝不覆写：整段替换会重置 NSTextInputContext，
        // 提交后光标会跳到串首（BUG-005）。
        if context.coordinator.textSync.evaluateUpdate(
            text,
            editorText: textView.string,
            hasMarkedText: textView.hasMarkedText()
        ) {
            context.coordinator.applyExternalText(text, to: textView)
            // 换掉整篇文本 ⇒ 行号列跟着重排（走的是 `isUpdatingFromSwiftUI` 那条路，
            // `textDidChange` 在那里会早退，所以这里必须显式调一次）。
            textView.reloadLineNumbers()
        }

        // 字体偏好变了 → 换字体（含输入法用的 typingAttributes），再重着色一次。
        // 与高亮一样，重设文本属性要避开输入法回调栈，所以也走延后执行。
        if textView.font?.fontName != Self.baseFont.fontName
            || textView.font?.pointSize != Self.baseFont.pointSize {
            context.coordinator.applyFontChange(to: textView)
        }

        // 着色统一延后到下一个 runloop：在 SwiftUI 更新 / 输入法回调栈里重设
        // 文本属性会破坏输入上下文（BUG-005）。
        context.coordinator.scheduleHighlighting()

        if let request = commandCenter.request,
           request.tabID == tabID,
           request.id != context.coordinator.lastCommandID {
            context.coordinator.lastCommandID = request.id
            context.coordinator.perform(request.command)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: SQLEditorView
        weak var textView: SQLTextView?
        var isUpdatingFromSwiftUI = false
        var lastCommandID: UUID?

        /// 编辑器文本 ↔ 绑定 的同步判定（中文输入法缺陷 BUG-005）。
        var textSync = EditorTextSync()
        /// 延后执行的高亮任务：提交回调栈里重设属性会破坏输入法上下文。
        private var highlightWorkItem: DispatchWorkItem?

        init(_ parent: SQLEditorView) {
            self.parent = parent
        }

        /// 字体偏好变化时换字体（FR-EDIT-26）。
        ///
        /// 与高亮一样**延后到下一个 runloop**：在 SwiftUI 更新 / 输入法回调栈里重设
        /// 文本属性会破坏输入上下文（BUG-005 的同一类问题）。
        func applyFontChange(to textView: SQLTextView) {
            let base = SQLEditorView.baseFont
            DispatchQueue.main.async { [weak self, weak textView] in
                guard let self, let textView else { return }
                textView.font = base
                textView.typingAttributes = [
                    .font: base,
                    .foregroundColor: Theme.nsColor(TextTone.primary)
                ]
                self.scheduleHighlighting()
                // 列宽是按数字在**当前等宽字体**下的宽度量出来的 ⇒ 换字体必须重排行号列
                // （与工作区编辑器 `updateNSView` 里同一条）。
                textView.reloadLineNumbers()
            }
        }

        /// 光标 / 选区变化时上报给命令通道（FR-EXEC-14「只跑光标所在语句」要用）。
        /// 连**选中的那段文字**一起上报：重建后"放回选区"之前要拿它验证记录有没有过期
        /// （只看位置和长度不够 —— 文本改动之后偏移就漂了）。
        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView else { return }
            let range = textView.selectedRange()
            let selected = range.length > 0
                ? (textView.string as NSString).substring(with: range)
                : ""
            EditorCommandCenter.shared.reportSelection(
                tabID: parent.tabID,
                range: range,
                text: selected
            )
            // 灰字跟着光标走（`FR-EDIT-57`）：挪了位置就重算，不然会画在旧位置上。
            textView.refreshGhost()
        }

        func textDidChange(_ notification: Notification) {
            guard let textView, !isUpdatingFromSwiftUI, !textView.isApplyingAttributes else { return }

            textSync.notePublished(textView.string)
            // 只写编辑器缓冲（`QueryEditorBuffer`），**不写全局 `AppState`** —— 队列 `L-148`。
            parent.onTextChange(textView.string)
            // 打字 / 粘贴 / 撤销都会走到这里 ⇒ 判「行数（位数）变了没、行起点要不要重算」的
            // **唯一钩子**（与工作区编辑器的 `textDidChange` 同一条）。
            textView.reloadLineNumbers()
            // 灰字：文本变了重算（组字期间那一拍由 `GhostTextOverlay` 自己挡掉）。
            textView.refreshGhost()

            // 组字（marked text）期间不要重设属性，否则会打断输入法。
            guard !textView.hasMarkedText() else { return }

            // 提交后立刻重设属性同样危险：此时仍在输入法回调栈里，
            // 会重置输入上下文导致下次输入插到串首（BUG-005）。
            // 因此延后到下一个 runloop 再着色。
            scheduleHighlighting()
        }

        /// 把外部改动写回编辑器（载入文件 / 切换页签 / 载入已保存查询等）。
        ///
        /// 关键点：用「文本编辑」的方式整段替换，而不是 `textView.string = text`。
        /// 后者是一次性重置：会清空撤销栈，并让 `NSTextInputContext` 失效——
        /// 中文输入法提交后光标会跳到串首（BUG-005）。
        func applyExternalText(_ text: String, to textView: SQLTextView) {
            isUpdatingFromSwiftUI = true
            defer { isUpdatingFromSwiftUI = false }

            let fullRange = NSRange(location: 0, length: (textView.string as NSString).length)
            if textView.shouldChangeText(in: fullRange, replacementString: text),
               let storage = textView.textStorage {
                storage.replaceCharacters(in: fullRange, with: text)
                textView.didChangeText()
            } else {
                textView.string = text
            }

            // 整段替换属于「载入 / 切换」语义，不进撤销栈，
            // 避免 ⌘Z 把页签内容换成上一次的内容。
            textView.undoManager?.removeAllActions()
            // 撤销链从这里不连续：粒度状态也重新起算（否则下一次键入会与上一份文档的动作合并）。
            textView.restartUndoChain()

            textSync.noteAppliedExternal(text)
            textView.setSelectedRange(NSRange(location: 0, length: 0))
            // 外部改动已落地 ⇒ 把编辑器缓冲对齐到它（队列 `L-148`）：不然缓冲里那份旧草稿
            // 会**盖住**刚载入的内容（`displayText` 优先取草稿），表现为"打开已保存查询没反应"。
            parent.onTextChange(textView.string)
        }

        /// 延后一次高亮，避免与输入法 / 文本编辑回调重入。
        ///
        /// **必须是真 debounce，不是「扔到下一个 runloop」**（2026-09-30 队列 `L-143` 实测）：
        /// `DispatchQueue.main.async` 在连续按键（尤其长按删除）时等于**每个键**都全量重新着色
        /// 整篇文本（`apply(tokens:)` 先对全文 `setAttributes`）。本侧实测一次全量着色的代价：
        /// **33 ms（5,000 行 / 414 KB）· 138 ms（5,000 行长行 / 1.75 MB）** —— 表现在用户那儿
        /// 就是「粘 5,000 行后在编辑区打字 / 删除明显卡顿」。
        /// 工作区编辑器在 **2026-09-29** 已按同一口径改成按文档大小分档的 debounce（那里注释写着
        /// 「5,000 行文档上表现为删除时明显卡顿」），**本侧当时漏了** —— 同一屏里两个编辑面
        /// 又长成了两个样子。这里与它逐字对齐。
        ///
        /// 合并窗口按文档大小分档：大文档等更久，代价是高亮比光标慢一档，换来打字跟手。
        /// 尺寸取 `textStorage.length`（**O(1)**）而不是 `string.count` —— 后者每次都把整篇
        /// 文本实体化再数字符，是白付的 O(n)。
        func scheduleHighlighting() {
            highlightWorkItem?.cancel()

            let size = textView?.textStorage?.length ?? 0
            let delay: TimeInterval = size > sqlRealtimeScanLimit ? 0.45 : 0.12
            let item = DispatchWorkItem { [weak self] in
                self?.applyHighlighting()
            }
            highlightWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        }

        func applyHighlighting() {
            guard let textView else { return }
            // 组字期间不重设属性（会打断输入法 / 丢 marked text）。
            guard !textView.hasMarkedText() else { return }
            guard let tokenizer = SQLEditorView.tokenizers[parent.databaseType] else { return }

            let currentText = textView.string
            if currentText == lastHighlightedText && parent.diagnostics == lastDiagnostics {
                return
            }

            let tokens = tokenizer.tokenize(currentText)
            textView.apply(
                tokens: tokens,
                diagnostics: parent.diagnostics,
                baseFont: SQLEditorView.baseFont,
                keywordFont: SQLEditorView.keywordFont
            )
            lastHighlightedText = currentText
            lastDiagnostics = parent.diagnostics
        }


        // MARK: - 补全（FR-EDIT-09）

        /// NSTextView 标准补全回调：F5 / Esc / ⌃Space 触发。
        /// 候选项来自方言层（关键字 + 内置函数，与语法高亮共用同一份定义）；
        /// **接上查询记忆后**，当前连接跑过的语句按前缀排在关键字之后（FR-AI-13 S4）。
        func textView(
            _ textView: NSTextView,
            completions words: [String],
            forPartialWordRange charRange: NSRange,
            indexOfSelectedItem index: UnsafeMutablePointer<Int>?
        ) -> [String] {
            let prefix = (textView.string as NSString).substring(with: charRange)
            let suggestions = SQLCompleter.suggestions(
                for: prefix,
                dialect: SQLDialectFactory.make(for: parent.databaseType),
                memory: parent.memoryIndex,
                connection: parent.memoryConnection
            )
            index?.pointee = suggestions.isEmpty ? -1 : 0
            return suggestions
        }

        // MARK: - 编辑菜单命令

        func perform(_ command: EditorCommand) {
            guard let textView else { return }

            switch command {
            case .showFind:
                showFindPanel(replace: false, in: textView)
            case .showReplace:
                showFindPanel(replace: true, in: textView)
            case .goToLine(let line, let column):
                goTo(line: line, column: column, in: textView)
            case .indent:
                changeIndent(add: true, in: textView)
            case .outdent:
                changeIndent(add: false, in: textView)
            case .clear:
                clear(in: textView)
            case .format:
                format(in: textView)
            case .selectNextOccurrence:
                textView.window?.makeFirstResponder(textView)
                textView.selectNextOccurrence()
            case .addCursorAbove:
                textView.window?.makeFirstResponder(textView)
                textView.addCursorAbove()
            case .addCursorBelow:
                textView.window?.makeFirstResponder(textView)
                textView.addCursorBelow()
            }
        }

        private func showFindPanel(replace: Bool, in textView: NSTextView) {
            textView.window?.makeFirstResponder(textView)
            let action: NSTextFinder.Action = replace ? .showReplaceInterface : .showFindInterface
            let item = NSMenuItem()
            item.tag = Int(action.rawValue)
            textView.performTextFinderAction(item)
        }

        private func goTo(line: Int, column: Int?, in textView: NSTextView) {
            guard line >= 1 else { return }
            let text = textView.string as NSString

            var location = 0
            var currentLine = 1
            while currentLine < line, location < text.length {
                let range = text.lineRange(for: NSRange(location: location, length: 0))
                location = NSMaxRange(range)
                currentLine += 1
            }

            var target = min(location, text.length)
            if let column, column > 1 {
                let lineRange = text.lineRange(for: NSRange(location: target, length: 0))
                let lineEnd = max(NSMaxRange(lineRange) - 1, target)
                target = min(target + column - 1, min(lineEnd, text.length))
            }

            textView.window?.makeFirstResponder(textView)
            textView.setSelectedRange(NSRange(location: target, length: 0))
            textView.scrollRangeToVisible(NSRange(location: target, length: 0))
        }

        private func changeIndent(add: Bool, in textView: NSTextView) {
            let unit = "    "
            let text = textView.string as NSString
            let selection = textView.selectedRange()

            // 无选区：插入 / 删除光标前的缩进。
            if selection.length == 0 {
                if add {
                    textView.insertText(unit, replacementRange: selection)
                } else {
                    let start = max(0, selection.location - unit.count)
                    let length = selection.location - start
                    guard length > 0 else { return }
                    let prefix = text.substring(with: NSRange(location: start, length: length))
                    let removable = prefix.reversed().prefix(while: { $0 == " " }).count
                    guard removable > 0 else { return }
                    textView.insertText(
                        "",
                        replacementRange: NSRange(location: selection.location - removable, length: removable)
                    )
                }
                return
            }

            let lineRange = text.lineRange(for: selection)
            let block = text.substring(with: lineRange)
            let lines = block.components(separatedBy: "\n")
            var newLines: [String] = []

            for (index, line) in lines.enumerated() {
                // 选区结束处的换行会产生一个空尾段，保持原样。
                if index == lines.count - 1, line.isEmpty {
                    newLines.append(line)
                    continue
                }

                if add {
                    newLines.append(unit + line)
                } else if line.hasPrefix(unit) {
                    newLines.append(String(line.dropFirst(unit.count)))
                } else if line.hasPrefix("\t") {
                    newLines.append(String(line.dropFirst(1)))
                } else {
                    let spaces = line.prefix(while: { $0 == " " }).count
                    newLines.append(String(line.dropFirst(min(spaces, unit.count))))
                }
            }

            let replaced = newLines.joined(separator: "\n")
            textView.insertText(replaced, replacementRange: lineRange)
            textView.setSelectedRange(
                NSRange(location: lineRange.location, length: (replaced as NSString).length)
            )
        }

        private func clear(in textView: NSTextView) {
            let length = (textView.string as NSString).length
            guard length > 0 else { return }
            let fullRange = NSRange(location: 0, length: length)
            textView.setSelectedRange(fullRange)
            // 走 insertText 以保留 ⌘Z 撤销能力。
            textView.insertText("", replacementRange: fullRange)
        }

        private func format(in textView: NSTextView) {
            let current = textView.string
            let formatted = SQLFormatter(databaseType: parent.databaseType).format(current)
            guard formatted != current else { return }
            let fullRange = NSRange(location: 0, length: (current as NSString).length)
            textView.setSelectedRange(fullRange)
            textView.insertText(formatted, replacementRange: fullRange)
        }

        private var lastHighlightedText: String?
        private var lastDiagnostics: [SQLDiagnostic] = []
    }
}

/// 只做属性渲染的 NSTextView。
final class SQLTextView: NSTextView, UndoScopedEditor {
    /// 撤销步粒度的状态（`FR-STD-WS-EDIT-014`）：与工作区编辑器同一套判定、各记各的状态。
    var undoGranularity = UndoGranularity()


    // MARK: 行号列（队列 `L-111`；绘制件 = `LineNumberGutter`，与工作区编辑器同一个）
    //
    // 形态与工作区编辑器**逐条一致**（在 `textContainerInset.width` 那条空档里画、不引 `NSRulerView`）：
    // 行号跟着内容纵向滚动、不参与横向滚动，而正文本身不横滚 ⇒ 那条空档天然满足这两条。
    // 「哪一行算第几行」在 `Core/CodeLines`（15 项单测）、列宽与画法在 `LineNumberGutter`（唯一一份）
    // ⇒ 这里只负责把它挂上：`reloadLineNumbers()` + `draw(_:)`。
    /// 行号列的绘制件。
    let gutter = LineNumberGutter()

    // MARK: 行内灰字补全（`FR-EDIT-57` 的 SQL 形态 · 与工作区编辑器共用 `GhostTextOverlay`）

    /// 灰字的状态与画法 —— **画法与工作区编辑器是同一份**（`App/Views/GhostTextOverlay.swift`），
    /// 差别只在候选：这里走 `QueryCompletion`（方言关键字 / 内置函数 + 查询记忆），
    /// 不是代码编辑器那套 `CodeCompletion`。候选接上之前一条都不出（不猜）。
    private(set) lazy var ghostOverlay: GhostTextOverlay = {
        let overlay = GhostTextOverlay(host: self)
        overlay.language = .sql
        overlay.apply = { [weak self] suggestion in
            guard let self else { return false }
            return self.applyGhost(suggestion)
        }
        return overlay
    }()

    /// 接上候选（方言 + 查询记忆）。方言变了、记忆索引换了都要重接一次 ——
    /// 接完立刻重算一次灰字，否则用户会看到"设置改了、灰字还是旧方言的"。
    func configureGhost(dialect: SQLDialect, memory: QueryMemory.Index, connection: String?) {
        ghostOverlay.candidateProvider = { prefix in
            QueryCompletion.ghostCandidates(
                prefix: prefix,
                dialect: dialect,
                memory: memory,
                connection: connection
            )
        }
        ghostOverlay.refresh()
    }

    /// 重算灰字（文本变、光标动、方言换）。
    func refreshGhost() {
        ghostOverlay.refresh()
    }

    /// 接受灰字（`Tab`）：把**已输入的前缀**换成候选的规范形态（例如 `sel` → `SELECT`），光标落到末尾。
    ///
    /// 与工作区编辑器的区别只在落点：那边走 `applyEditPlan`（它还管多光标 / 配对补全），
    /// 这里走单光标替换 —— SQL 编辑器有自己的多光标引擎（`setRangeValues`），灰字只在单个空选区出现。
    @discardableResult
    func applyGhost(_ suggestion: InlineGhostSuggestion) -> Bool {
        guard let storage = textStorage,
              suggestion.range.location >= 0,
              NSMaxRange(suggestion.range) <= storage.length
        else { return false }
        let landed = performUndoable(.completion) {
            guard shouldChangeText(in: suggestion.range, replacementString: suggestion.insertText)
            else { return false }
            storage.replaceCharacters(in: suggestion.range, with: suggestion.insertText)
            didChangeText()
            return true
        }
        guard landed else { return false }
        let caret = min(max(0, suggestion.caretOffset), storage.length)
        setSelectedRange(NSRange(location: caret, length: 0))
        scrollRangeToVisible(NSRange(location: caret, length: 0))
        return true
    }

    /// `Tab`：有片段会话就跳下一格 → 有灰字就**接受** → 触发词命中就插骨架 → 否则照常缩进（不吞正常输入）。
    ///
    /// 次序与工作区编辑器同一套口径（`FR-STD-WS-NAV-005` ②，见 `CodeEditorView.insertTab`）：
    /// 已经在片段里 ⇒ Tab 是「跳下一格」；否则先让灰字落；再试片段；都不成立才缩进。
    override func insertTab(_ sender: Any?) {
        if advanceSnippetStop() { return }
        if ghostOverlay.accept() { return }
        if expandSnippetTrigger() { return }
        super.insertTab(sender)
    }

    // MARK: 片段模板（FR-STD-WS-NAV-005）

    /// SQL 片段：`select` / `join` / `insert` / `ctable` 的骨架 —— **片段表在语言表里**
    /// （`CodeLanguageDefinitions.snippets`），这里只说「这门语言是 SQL」。
    var snippetSession: SnippetSession?

    /// Tab：跳下一格；跳完最后一格 ⇒ 收尾并结束会话（返回 `false` 让调用方继续往下走）。
    @discardableResult
    func advanceSnippetStop() -> Bool {
        guard var session = snippetSession else { return false }
        if session.isFinished {
            snippetSession = nil
            return false
        }
        guard let next = session.advance() else {
            snippetSession = nil
            return false
        }
        snippetSession = session.isFinished ? nil : session
        setSelectedRange(next)
        scrollRangeToVisible(NSRange(location: next.location, length: 0))
        return true
    }

    /// 光标前那个词命中 SQL 片段触发词 ⇒ 换成骨架、光标落到第一个落点。
    @discardableResult
    func expandSnippetTrigger() -> Bool {
        let templates = SnippetCatalog.templates(for: .sql)
        guard let plan = SnippetEngine.expansion(
            in: string,
            caret: selectedRange().location,
            templates: templates,
            language: .sql
        ), let storage = textStorage,
           plan.replaceRange.location >= 0,
           NSMaxRange(plan.replaceRange) <= storage.length
        else { return false }
        snippetSession = nil
        let location = plan.replaceRange.location
        let landed = performUndoable(.snippet) {
            guard shouldChangeText(in: plan.replaceRange, replacementString: plan.insertion) else { return false }
            storage.replaceCharacters(in: plan.replaceRange, with: plan.insertion)
            didChangeText()
            return true
        }
        guard landed else { return false }
        let session = SnippetSession.starting(after: plan, at: location)
        if let range = session.activeRange {
            setSelectedRange(range)
            scrollRangeToVisible(NSRange(location: range.location, length: 0))
        }
        snippetSession = session.isFinished ? nil : session
        return true
    }

    /// 每次编辑都让会话跟着平移；落在「两个落点之间」的改动 ⇒ 会话作废（不猜位置）。
    override func shouldChangeText(in range: NSRange, replacementString: String?) -> Bool {
        guard super.shouldChangeText(in: range, replacementString: replacementString) else { return false }
        if snippetSession != nil {
            let newLength = ((replacementString ?? "") as NSString).length
            if snippetSession?.noteEdit(range: range, replacementLength: newLength) == false {
                snippetSession = nil
            }
        }
        return true
    }

    /// `Esc`：有灰字就忽略它（并记住"这一条我不要"），没有就交还默认实现。
    override func cancelOperation(_ sender: Any?) {
        if ghostOverlay.dismiss() { return }
        super.cancelOperation(sender)
    }

    /// 行号列宽度；`0` 表示还没算过（此时不画）。
    var gutterWidth: CGFloat { gutter.width }

    /// 重算行起点与列宽（文本进去 / 换掉、字体变了、内容改了之后各调一次）。
    func reloadLineNumbers() {
        gutter.reload(self)
    }

    /// 先让 `NSTextView` 画底色与正文，再把行号画上去。
    ///
    /// **`saveGraphicsState` / `restoreGraphicsState` 这一对不是装饰**：`NSTextView.draw(_:)`
    /// 会把裁剪区收窄到文本容器（`textContainerInset` 留出的那条空档整条被裁）且不还回来 ⇒
    /// 行号画不出来（第 45 轮实测：整条列只剩右侧一个像素；AGENT-SPEC §9 第 21 条）。
    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        super.draw(dirtyRect)
        NSGraphicsContext.restoreGraphicsState()
        gutter.draw(in: dirtyRect, of: self)
        // 行内灰字补全：正文画完之后叠一层（它不在文本存储里，`super.draw` 不会画它）
        ghostOverlay.draw(in: dirtyRect)
        // 诊断的悬浮说明同理：不在文本存储里，只能在正文之后补一块（`FR-STD-WS-NAV-012` ②）
        drawDiagnosticTip()
    }

    // MARK: 诊断悬浮（`FR-STD-WS-NAV-012` ②「悬浮给一句可读说明」）
    //
    // 下划线早就有（`apply(...)` 里画），可说明没有 —— 用户只看得到一条虚线，不知道是什么问题。
    // 为什么不用系统 tooltip（`addToolTip` / `.help`）：它的首次延迟是**秒级**，本仓已经为此栽过一次
    // （`HoverHint` 的文档里记着需求提出者的原话「等了好几秒还以为没反应」）。这里用 `NSTrackingArea`
    // + 在 `draw` 里补一块：移上去立刻有、移开立刻没。
    //
    // **命中判定不在这里算**：`DiagnosticMarks.mark(at:in:)`（Core，有单测）与画线吃同一份投影，
    // 于是「有虚线必能悬浮、能悬浮必有虚线」是结构性的，不是靠两处写得一样。
    /// 当前这一篇文本的诊断标记（`apply(...)` 每次重着色时整体换掉）。
    private(set) var diagnosticMarks: [DiagnosticMark] = []
    private var hoveredMark: DiagnosticMark?
    private var hoverTrackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
        // 悬停文档（`FR-STD-WS-NAV-006` ①）：几何一变就重登记 —— tool tip 的矩形是**当时的 bounds**，
        // 换了窗口大小不重登记，右边新露出来的区域不弹提示。
        installSymbolToolTip()
    }

    /// 系统 tooltip 的**动态**文案（`FR-STD-WS-NAV-006` ①）：解析与句子都在
    /// `SymbolHover.swift` 那一份里 —— 与工作区编辑器**同一份实现**，这里只递坐标。
    @objc func view(_ view: NSView,
                    stringForToolTip tag: NSView.ToolTipTag,
                    point: NSPoint,
                    userData data: UnsafeMutableRawPointer?) -> String {
        symbolToolTipText(at: point) ?? ""
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // `mouseMoved` 只有在窗口收了 `acceptsMouseMovedEvents` 时才会派到视图上。
        window?.acceptsMouseMovedEvents = true
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        setHoveredMark(hoveredMark(at: convert(event.locationInWindow, from: nil)))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        setHoveredMark(nil)
    }

    /// 某个视图坐标落在哪条诊断上（空白处 / 没检查出问题 ⇒ `nil`）。
    private func hoveredMark(at point: NSPoint) -> DiagnosticMark? {
        guard !diagnosticMarks.isEmpty else { return nil }
        // 与列选择、光标定位用同一个换算（`characterIndexForInsertion` 吃的是**视图坐标**）。
        let offset = characterIndexForInsertion(at: point)
        return DiagnosticMarks.mark(at: offset, in: diagnosticMarks)
    }

    private func setHoveredMark(_ mark: DiagnosticMark?) {
        guard mark?.id != hoveredMark?.id else { return }
        hoveredMark = mark
        needsDisplay = true
    }

    /// 标记被换掉（用户改了 SQL）后，旧悬浮说明若已无对应标记就撤掉 —— 不留残影。
    private func dropStaleHover() {
        guard let hoveredMark else { return }
        if !diagnosticMarks.contains(where: { $0.id == hoveredMark.id }) {
            self.hoveredMark = nil
        }
    }

    /// 贴着那条虚线画一句说明；下方放不下就翻到线的上方，再夹进可视区。
    private func drawDiagnosticTip() {
        guard let mark = hoveredMark,
              let layoutManager,
              let container = textContainer,
              let storage = textStorage
        else { return }

        let textLength = storage.length
        guard mark.location < textLength else { return }

        let characterRange = NSRange(
            location: mark.location,
            length: min(mark.length, textLength - mark.location)
        )
        let glyphRange = layoutManager.glyphRange(forCharacterRange: characterRange, actualCharacterRange: nil)
        let anchor = layoutManager.boundingRect(forGlyphRange: glyphRange, in: container)
            .offsetBy(dx: textContainerInset.width, dy: textContainerInset.height)

        let attributes: [NSAttributedString.Key: Any] = [
            .font: Theme.nsFont(.caption),
            .foregroundColor: Theme.nsColor(TextTone.primary)
        ]
        let text = mark.hoverText as NSString
        let textSize = text.size(withAttributes: attributes)
        let padding = NSSize(width: 8, height: 5)
        let size = NSSize(
            width: textSize.width + padding.width * 2,
            height: textSize.height + padding.height * 2
        )
        let visible = visibleRect
        var box = NSRect(
            x: min(anchor.minX, max(visible.minX, visible.maxX - size.width - 2)),
            y: anchor.maxY + 4,
            width: size.width,
            height: size.height
        )
        if box.maxY > visible.maxY {
            box.origin.y = anchor.minY - box.height - 4
        }
        box.origin.y = min(
            max(box.origin.y, visible.minY + 2),
            max(visible.minY + 2, visible.maxY - box.height - 2)
        )

        let accent = mark.severity == .error
            ? Theme.nsColor(StatusTone.danger)
            : Theme.nsColor(StatusTone.warning)
        let path = NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5)
        Theme.nsColor(Surface.raised).setFill()
        path.fill()
        accent.withAlphaComponent(0.6).setStroke()
        path.lineWidth = 1
        path.stroke()

        text.draw(
            at: NSPoint(x: box.minX + padding.width, y: box.minY + padding.height),
            withAttributes: attributes
        )
    }

    private(set) var isApplyingAttributes = false
    /// ⌥ 拖拽列选择时的起始文本偏移（nil = 当前不是列选择）。
    private var columnSelectionAnchor: Int?
    /// **AppKit 收不下的那些裸光标**（零长度选区）—— 由本视图自己记住，见 `setRangeValues(_:)`。
    private var rememberedCarets: [NSRange] = []
    /// 设多选区期间置位。
    ///
    /// 为什么需要它：`super.setSelectedRanges` 内部还会唤回 `setSelectedRange`，
    /// 而下面那两处"用户自己动光标就作废裸光标"的清理逻辑正好挂在那里 ——
    /// 没有这个标志，我们自己刚设进去的多光标会被自己抹掉。
    private var isApplyingMultiSelection = false

    /// `NSTextView.selectedRanges` 在 Swift 里是 `[NSValue]`（不是 `[NSRange]`），
    /// 而 Core 的多光标引擎按 `[NSRange]` 工作 —— 两处转换集中在这里，免得散落十几处。
    ///
    /// ⚠️ 必须**并上 `rememberedCarets`**：AppKit 只留得住一条零长度选区（见 `setRangeValues(_:)`），
    /// 光标集合的唯一出处其实是这两份的并集。
    private var rangeValues: [NSRange] {
        MultiCursor.normalized(
            selectedRanges.map(\.rangeValue) + rememberedCarets,
            textLength: (string as NSString).length
        )
    }

    /// 把一批选区设回去。
    ///
    /// ## 为什么不是一句 `selectedRanges = …`（2026-09-29 实测，macOS 27 / AppKit）
    ///
    /// `NSTextView` **只收得下第一个零长度选区**：设 `[{4,0}, {30,0}]` 读回来是 `[{4,0}]`
    /// （`setSelectedRanges(_:affinity:stillSelecting:)`、`stillSelecting: true`、倒序、
    /// 与零长度混着设 —— 各组合都试过，裸光标一律被丢；**非零长度**的多选区则原样收下，
    /// `[{5,3}, {31,3}]` 回来还是两条）。
    ///
    /// 后果很实在：**`⌥⌘↑` / `⌥⌘↓` 加光标在真机上毫无反应** —— `selectedRanges` 恒为一条 ⇒
    /// 打字 / 退格的多光标分支（`selectedRanges.count > 1`）与 `drawInsertionPoint` 里
    /// 画次光标的那段**全是死代码**，而单测（`MultiCursorTests` 21 项，判的是 Core）照样全绿。
    /// 所以零长度的那些由本视图自己记着（`rememberedCarets`）、AppKit 那边留**第一条** ——
    /// `drawInsertionPoint` 的既有画法（`super` 画主光标 + 补画其余）正好与"留第一条"对上。
    private func setRangeValues(_ ranges: [NSRange]) {
        let normalized = MultiCursor.normalized(ranges, textLength: (string as NSString).length)
        let selections = normalized.filter { $0.length > 0 }
        let carets = normalized.filter { $0.length == 0 }
        isApplyingMultiSelection = true
        defer { isApplyingMultiSelection = false }
        rememberedCarets = carets
        super.setSelectedRanges(
            (selections.isEmpty ? Array(carets.prefix(1)) : selections).map { NSValue(range: $0) },
            affinity: .upstream,
            stillSelecting: false
        )
    }

    /// 用户自己动光标（点击 / 方向键 / ⌘A…）⇒ 之前记的裸光标必须作废。
    ///
    /// 否则会退回老毛病「看着只有一个光标、打字却在两处」（FR-EDIT-27 的可用性教训）。
    override func setSelectedRange(_ charRange: NSRange) {
        if !isApplyingMultiSelection { rememberedCarets = [] }
        super.setSelectedRange(charRange)
    }

    override func setSelectedRanges(
        _ ranges: [NSValue],
        affinity: NSSelectionAffinity,
        stillSelecting: Bool
    ) {
        if !isApplyingMultiSelection { rememberedCarets = [] }
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
    }

    /// 当前选区集合（**含 AppKit 收不下的裸光标**）。
    ///
    /// 判据（探针 `MultiCursorProbeTests`）读的就是它 —— 界面上"到底有几个光标"的唯一出处。
    var multiSelection: [NSRange] { rangeValues }

    /// 补全使用「SQL 标识符」范围：字母、数字、下划线，
    /// 这样 `my_table` 这类名字不会被系统按标点切成两段。
    override var rangeForUserCompletion: NSRange {
        let text = string as NSString
        let selection = selectedRange()
        var location = min(selection.location, text.length)
        var length = 0

        while location > 0 {
            let character = text.character(at: location - 1)
            guard let scalar = UnicodeScalar(character),
                  CharacterSet.alphanumerics.contains(scalar) || scalar == "_" else {
                break
            }
            location -= 1
            length += 1
        }

        return NSRange(location: location, length: length)
    }

    /// ⌃Space 主动唤出补全（系统默认只有 F5 / Esc）；⌥⌘ 系列是多光标操作（FR-EDIT-27）。
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49, event.modifierFlags.contains(.control) {
            complete(nil)
            return
        }
        // Esc：**收敛多光标**。这是"我怎么会一次插两行"的出口 ——
        // 需求提出者实测踩到过：有个多余光标在同时打字，而它没被画出来（见 `drawInsertionPoint`）。
        if event.keyCode == 53, rangeValues.count > 1 {
            setRangeValues([selectedRange()])
            needsDisplay = true
            return
        }
        if event.modifierFlags.contains([.command, .option]) {
            switch event.charactersIgnoringModifiers {
            case "d":
                selectNextOccurrence()
                return
            case "\u{F700}":   // ↑
                addCursorAbove()
                return
            case "\u{F701}":   // ↓
                addCursorBelow()
                return
            default:
                break
            }
        }
        super.keyDown(with: event)
    }

    // MARK: - 多光标与列编辑（FR-EDIT-27）

    /// 把**次光标**也画出来。
    ///
    /// 为什么必须画：`NSTextView` 只画主光标，而零长度选区**连高亮都没有** ——
    /// 于是"其实有两个光标在同时打字"在界面上完全看不出来，用户只会觉得
    /// 「我按一下回车怎么换了两行」「我打一个字怎么出来两个」（实测反馈）。
    /// 这里的画法很朴素：在次光标位置补一个 2pt 宽的小竖条，颜色用主光标同色。
    override func drawInsertionPoint(in rect: NSRect, color: NSColor, turnedOn flag: Bool) {
        super.drawInsertionPoint(in: rect, color: color, turnedOn: flag)

        let ranges = rangeValues
        guard ranges.count > 1 else { return }
        color.setFill()
        for range in ranges.dropFirst() {
            // 有选区的那个已经由系统高亮显示，只需要补零长度光标的竖条。
            guard range.length == 0, let caret = caretRect(atCharacterIndex: range.location) else { continue }
            caret.fill()
        }
    }

    /// 某个文本偏移处的光标矩形（零长度：取该处字形位置的竖条）。
    private func caretRect(atCharacterIndex index: Int) -> NSRect? {
        guard let layoutManager, let textContainer else { return nil }
        let text = string as NSString
        let clamped = min(max(0, index), text.length)
        let probeIndex = clamped < text.length ? clamped : max(0, text.length - 1)
        let glyphIndex = layoutManager.glyphIndexForCharacter(at: probeIndex)
        let lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)
        let location = layoutManager.location(forGlyphAt: glyphIndex)
        let origin = textContainerOrigin

        // 行尾（index == length）时，用最后一个字形的推进宽度把竖条挪到行尾之后。
        var x = lineRect.minX + location.x
        if clamped >= text.length, text.length > 0 {
            x = lineRect.maxX
        }
        return NSRect(
            x: origin.x + x,
            y: origin.y + lineRect.minY,
            width: 2,
            height: lineRect.height
        )
    }

    /// ⌥⌘D：选中下一处与当前选区相同的内容。
    ///
    /// **注意键位与需求原文不同**：需求写的是 ⌘D，但 ⌘D 在本产品已绑定「保存查询」
    /// （FR-EDIT-28 的快捷键表），所以这里用 ⌥⌘D，并在帮助面板登记。冲突是实测出来的，
    /// 不静默改需求 —— 已写进需求行的「仍未做 / 已知偏差」。
    func selectNextOccurrence() {
        var cursor = MultiCursor(selections: rangeValues, textLength: string.utf16.count)
        guard cursor.selectNextOccurrence(in: string) else { return }
        setRangeValues(cursor.selections)
        scrollRangeToVisible(cursor.primary)
    }

    /// ⌥⌘↑ / ⌥⌘↓：在相邻行的同列处加一个光标。
    func addCursorAbove() {
        var cursor = MultiCursor(selections: rangeValues, textLength: string.utf16.count)
        guard cursor.addCursorAbove(in: string) else { return }
        setRangeValues(cursor.selections)
    }

    func addCursorBelow() {
        var cursor = MultiCursor(selections: rangeValues, textLength: string.utf16.count)
        guard cursor.addCursorBelow(in: string) else { return }
        setRangeValues(cursor.selections)
    }

    /// 把一批编辑一次性写回去：**一次撤销**、保留输入法上下文。
    private func applyMultiCursor(_ kind: UndoEditKind,
                                  _ transform: (String) -> (text: String, cursors: MultiCursor)) {
        let (newText, cursors) = transform(string)
        guard newText != string else { return }
        let full = NSRange(location: 0, length: (string as NSString).length)
        let landed = performUndoable(kind) {
            guard shouldChangeText(in: full, replacementString: newText) else { return false }
            textStorage?.replaceCharacters(in: full, with: newText)
            didChangeText()
            return true
        }
        guard landed else { return }
        setRangeValues(cursors.selections)
    }

    /// 多选区打字：走引擎统一应用（AppKit 对"多个选区同时输入"的行为不保证，
    /// 自己算能保证语义，也能保证**整批改动是一次撤销**）。
    override func insertText(_ insertString: Any, replacementRange: NSRange) {
        let text = (insertString as? String)
            ?? (insertString as? NSAttributedString)?.string
            ?? ""
        guard rangeValues.count > 1, !text.isEmpty else {
            super.insertText(insertString, replacementRange: replacementRange)
            return
        }
        let cursor = MultiCursor(selections: rangeValues, textLength: string.utf16.count)
        applyMultiCursor(.typing) { cursor.applying(text, to: $0) }
    }

    /// 回车：多光标时**自己应用**（与打字 / 退格同一套 Core 引擎）。
    ///
    /// 为什么必须显式拦：交给 AppKit 的话行为不保证（它对"多个零长度选区"的处理是实现细节），
    /// 而且容易出现"插入了一次但撤销要按两下"。走 Core 引擎则每个光标插一个换行、整批一次撤销 ——
    /// 与打字、退格完全一致。
    override func insertNewline(_ sender: Any?) {
        guard rangeValues.count > 1 else {
            // 自动缩进（`FR-STD-WS-EDIT-021` ① ② ③）：与工作区编辑器**同一份判定**
            // （`Core/AutoIndent`），这里只搬计划；`nil` 就交还系统默认回车。
            if let plan = AutoIndent.newline(in: string, selection: selectedRange()),
               applyAutoIndentPlan(plan, kind: .newline) {
                return
            }
            super.insertNewline(sender)
            return
        }
        let cursor = MultiCursor(selections: rangeValues, textLength: string.utf16.count)
        applyMultiCursor(.newline) { cursor.applying("\n", to: $0) }
    }

    /// 粘贴：多行文本按上下文重排缩进（`FR-STD-WS-EDIT-021` ④）—— 与工作区编辑器同一份判定。
    override func paste(_ sender: Any?) {
        guard rangeValues.count <= 1 else {
            super.paste(sender)
            return
        }
        if let clip = NSPasteboard.general.string(forType: .string),
           let plan = AutoIndent.paste(clip, into: string, selection: selectedRange()),
           applyAutoIndentPlan(plan, kind: .paste) {
            return
        }
        super.paste(sender)
    }

    /// 把 `Core/AutoIndent` 的计划落到 SQL 编辑器上：**一次替换、一步撤销**（与 `applyMultiCursor` 同一条路）。
    private func applyAutoIndentPlan(_ plan: AutoIndentPlan, kind: UndoEditKind) -> Bool {
        guard let storage = textStorage, plan.range.location >= 0,
              plan.range.location + plan.range.length <= storage.length else { return false }
        let landed = performUndoable(kind) {
            guard shouldChangeText(in: plan.range, replacementString: plan.replacement) else { return false }
            storage.replaceCharacters(in: plan.range, with: plan.replacement)
            didChangeText()
            return true
        }
        guard landed else { return false }
        let caret = min(max(0, plan.caret), storage.length)
        setSelectedRange(NSRange(location: caret, length: 0))
        scrollRangeToVisible(NSRange(location: caret, length: 0))
        return true
    }

    /// 多选区退格：每个光标删一个完整字符（emoji 的代理对一起删）。
    override func deleteBackward(_ sender: Any?) {
        guard rangeValues.count > 1 else {
            super.deleteBackward(sender)
            return
        }
        let cursor = MultiCursor(selections: rangeValues, textLength: string.utf16.count)
        applyMultiCursor(.deleting) { cursor.deletingBackward(in: $0) }
    }

    /// ⌥ 拖拽：列选择。
    ///
    /// 用 `characterIndexForInsertion(at:)` 把鼠标位置换算成文本偏移，再交给 Core
    /// 逐行取列（短行夹到行尾、绝不跨换行）—— 换算与语义都在 Core 里，这里只搬坐标。
    override func mouseDown(with event: NSEvent) {
        // ⌘ 点击 = 跳到定义（`FR-STD-WS-NAV-006` ②）：与工作区编辑器**同一份实现**
        // （`SymbolHover.swift` 的 `revealDefinition(at:)`），这里只递坐标。
        // 查不到不吞点击 —— 交还系统做选词，别把一次普通 ⌘ 点击变成「什么都没发生」。
        if event.modifierFlags.contains(.command),
           revealDefinition(at: convert(event.locationInWindow, from: nil)) {
            return
        }
        guard event.modifierFlags.contains(.option) else {
            super.mouseDown(with: event)
            return
        }
        columnSelectionAnchor = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
        updateColumnSelection(to: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let anchor = columnSelectionAnchor else {
            super.mouseDragged(with: event)
            return
        }
        updateColumnSelection(to: event, anchor: anchor)
    }

    override func mouseUp(with event: NSEvent) {
        columnSelectionAnchor = nil
        super.mouseUp(with: event)
    }

    private func updateColumnSelection(to event: NSEvent, anchor: Int? = nil) {
        guard let anchor = anchor ?? columnSelectionAnchor else { return }
        let current = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
        let ranges = MultiCursor.columnSelection(in: string, from: anchor, to: current)
        setRangeValues(MultiCursor.normalized(ranges, textLength: string.utf16.count))
    }

    func apply(
        tokens: [SQLToken],
        diagnostics: [SQLDiagnostic],
        baseFont: NSFont,
        keywordFont: NSFont
    ) {
        guard let storage = textStorage else { return }

        isApplyingAttributes = true
        defer { isApplyingAttributes = false }

        let length = storage.length
        let fullRange = NSRange(location: 0, length: length)
        let baseAttributes: [NSAttributedString.Key: Any] = [
            .font: baseFont,
            .foregroundColor: Theme.nsColor(TextTone.primary)
        ]

        storage.beginEditing()
        storage.setAttributes(baseAttributes, range: fullRange)

        for token in tokens {
            guard isValid(token.range, in: length) else { continue }
            let attributes = Self.attributes(for: token.kind, baseFont: baseFont, keywordFont: keywordFont)
            if !attributes.isEmpty {
                storage.addAttributes(attributes, range: token.range)
            }
        }

        // 下划线范围**只认投影**（`DiagnosticMarks.project`）：画线与「鼠标停在哪条上」共用同一份判定，
        // 否则会出现「画了线的地方悬浮不出说明」这类两套判定才有的不一致（`FR-STD-WS-NAV-012` ③）。
        let marks = DiagnosticMarks.project(diagnostics, textLength: length)
        diagnosticMarks = marks
        dropStaleHover()
        for mark in marks {
            storage.addAttributes(
                [
                    .underlineStyle: NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue,
                    .underlineColor: mark.severity == .error
                        ? Theme.nsColor(StatusTone.danger)
                        : Theme.nsColor(StatusTone.warning)
                ],
                range: mark.range
            )
        }

        storage.endEditing()

        typingAttributes = [
            .font: baseFont,
            .foregroundColor: Theme.nsColor(TextTone.primary)
        ]
    }

    private func isValid(_ range: NSRange, in length: Int) -> Bool {
        range.location >= 0 && range.length > 0 && range.location + range.length <= length
    }

    private static func attributes(
        for kind: SQLToken.Kind,
        baseFont: NSFont,
        keywordFont: NSFont
    ) -> [NSAttributedString.Key: Any] {
        // 语法色一律走令牌（`SyntaxTone`）：深浅两套各有一份，且对比度由单测守着。
        // `quotedIdentifier` 归到 `identifier`：外观方案里标识符就是一档，
        // 引号本身已经把它和普通标识符区分开了，再给一个颜色反而更花。
        switch kind {
        case .keyword:
            return [.foregroundColor: Theme.nsColor(SyntaxTone.keyword), .font: keywordFont]
        case .function:
            return [.foregroundColor: Theme.nsColor(SyntaxTone.function)]
        case .string:
            return [.foregroundColor: Theme.nsColor(SyntaxTone.string)]
        case .quotedIdentifier:
            return [.foregroundColor: Theme.nsColor(SyntaxTone.identifier)]
        case .comment:
            return [.foregroundColor: Theme.nsColor(SyntaxTone.comment)]
        case .number:
            return [.foregroundColor: Theme.nsColor(SyntaxTone.number)]
        case .operatorSymbol:
            return [:]
        }
    }
}

// MARK: 悬停文档与跳转到定义（`FR-STD-WS-NAV-006`）

/// 数据库侧的编辑器固定按 SQL 建符号表（表 / 别名 / 限定列）。
extension SQLTextView: SymbolHoverHost {
    var symbolLanguage: TextLanguage { .sql }
}

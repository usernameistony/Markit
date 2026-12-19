import SwiftUI
import AppKit

/// 基于 TextKit 2 与 `NSTextView` 的纯原生极简编辑器。
public struct NativeEditorView: NSViewRepresentable {
    @Binding public var text: String
    /// 编辑器字号（跟随阅读区字号偏好，略小一号的等宽体）
    public var fontSize: CGFloat
    /// Markdown 源码着色（偏好设置里的开关，默认关）。
    /// `MarkdownSourceHighlighter` + `renderingAttributesValidator` 走显示层属性，
    /// 不进 undo 栈、不打断输入法。
    public var highlighting: Bool
    /// 左侧行号栏（光标所在行加深）
    public var lineNumbers: Bool
    /// 文档在磁盘上的位置（粘贴图片时存到它旁边的 assets/）；未保存为 nil
    public var documentURL: URL?
    /// 分屏时的同步滚动（2.1.5）；单栏时为 nil
    var scrollSync: ScrollSyncController?

    public init(text: Binding<String>, fontSize: CGFloat = 13.5, highlighting: Bool = false,
                lineNumbers: Bool = true, documentURL: URL? = nil) {
        self._text = text
        self.fontSize = fontSize
        self.highlighting = highlighting
        self.lineNumbers = lineNumbers
        self.documentURL = documentURL
    }

    static func editorFont(size: CGFloat) -> NSFont {
        .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    public func makeCoordinator() -> Coordinator { Coordinator(self) }

    public func makeNSView(context: Context) -> NSScrollView {
        let scrollView = MarkdownTextView.scrollableTextView()
        scrollView.drawsBackground = true
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true

        guard let textView = scrollView.documentView as? NSTextView else { return scrollView }

        textView.font = Self.editorFont(size: fontSize)
        textView.textColor = .textColor
        textView.backgroundColor = .textBackgroundColor
        textView.drawsBackground = true
        textView.textContainerInset = NSSize(width: 24, height: 20)

        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false // Markdown 源码里全是误报
        textView.isGrammarCheckingEnabled = false
        textView.usesFindBar = true

        textView.string = text
        textView.delegate = context.coordinator
        context.coordinator.textView = textView
        (textView as? MarkdownTextView)?.documentURL = { [weak coordinator = context.coordinator] in
            coordinator?.parent.documentURL
        }

        context.coordinator.setHighlighting(highlighting)
        context.coordinator.setLineNumbers(lineNumbers, fontSize: fontSize)
        textView.setAccessibilityLabel(L.editorAccessibilityLabel)

        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(context.coordinator,
                                               selector: #selector(Coordinator.didScroll(_:)),
                                               name: NSView.boundsDidChangeNotification,
                                               object: scrollView.contentView)

        return scrollView
    }

    public func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let textView = nsView.documentView as? NSTextView else { return }
        context.coordinator.parent = self
        if let scrollSync, scrollSync.editor !== context.coordinator {
            scrollSync.editor = context.coordinator
        }

        let font = Self.editorFont(size: fontSize)
        if textView.font != font { textView.font = font }
        context.coordinator.setHighlighting(highlighting)
        context.coordinator.setLineNumbers(lineNumbers, fontSize: fontSize)

        // 只在「外部变更」时回灌：正在编辑 / 正在用输入法组字时绝不打断
        guard textView.string != text else { return }
        if context.coordinator.isEditing || textView.hasMarkedText() { return }

        // 只替换变化的那一段，并走可撤销的路径：撤销历史里的位置保持有效，
        // 外部改动（热重载、分屏里勾选任务）本身也能撤销
        let selectedRanges = textView.selectedRanges
        let change = TextDiff.change(from: textView.string, to: text)
        context.coordinator.isApplyingExternalChange = true
        defer { context.coordinator.isApplyingExternalChange = false }
        if textView.shouldChangeText(in: change.range, replacementString: change.replacement) {
            textView.replaceCharacters(in: change.range, with: change.replacement)
            textView.didChangeText()
        } else {
            textView.string = text
            context.coordinator.editorUndoManager.removeAllActions()
        }
        let length = textView.string.utf16.count
        let clamped = selectedRanges.compactMap { value -> NSValue? in
            let r = value.rangeValue
            guard r.location <= length else { return nil }
            return NSValue(range: NSRange(location: r.location, length: min(r.length, length - r.location)))
        }
        if !clamped.isEmpty {
            textView.selectedRanges = clamped
        }
        if highlighting {
            context.coordinator.recomputeTokens(for: text)
        }
        context.coordinator.invalidateSyncLines()
        context.coordinator.ruler?.textDidChange()
    }

    public static func dismantleNSView(_ nsView: NSScrollView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
    }

    @MainActor
    public final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NativeEditorView
        weak var textView: NSTextView?
        private(set) var isEditing = false
        /// 正在把外部改动（热重载、阅读区里勾选任务）灌进编辑器：这不算打字，阅读区不跟光标
        var isApplyingExternalChange = false

        /// 编辑器自己的撤销管理器，与编辑器同生共死。
        ///
        /// 不能用窗口 / 文档共用的那个：切换阅读 / 编辑视图时编辑器会被销毁重建，
        /// 留在共用撤销栈里的记录还指着已释放的文本视图，之后按 ⌘Z 就会崩溃。
        let editorUndoManager = UndoManager()

        public func undoManager(for view: NSTextView) -> UndoManager? {
            editorUndoManager
        }

        private var tokens: [MarkdownSourceHighlighter.Token] = []
        private var rehighlightTask: Task<Void, Never>?

        init(_ parent: NativeEditorView) {
            self.parent = parent
        }

        // MARK: - 编辑事件

        public func textDidBeginEditing(_ notification: Notification) {
            isEditing = true
        }

        public func textDidEndEditing(_ notification: Notification) {
            isEditing = false
        }

        public func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            ruler?.textDidChange()
            invalidateSyncLines()
            // 组字未提交时不写回，避免拼音输入被打断
            if tv.hasMarkedText() { return }
            if let scrollSync = parent.scrollSync, !isApplyingExternalChange, let follow = caretFollow() {
                scrollSync.editorDidType(line: follow.line, offset: follow.offset)
            }
            let newText = tv.string
            if parent.text != newText {
                parent.text = newText
            }
            if highlightingOn {
                scheduleRehighlight(for: newText)
            }
        }

        // MARK: - 回车 / Tab：列表续写与缩进

        public func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            // 输入法组字时回车 / Tab 属于输入法，一律不介入
            guard !textView.hasMarkedText() else { return false }
            let selection = textView.selectedRange()
            let edit: TextEdit?
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                edit = MarkdownEditing.newline(text: textView.string, selection: selection)
            case #selector(NSResponder.insertTab(_:)):
                edit = MarkdownEditing.indent(text: textView.string, selection: selection, outdent: false)
            case #selector(NSResponder.insertBacktab(_:)):
                edit = MarkdownEditing.indent(text: textView.string, selection: selection, outdent: true)
            default:
                edit = nil
            }
            guard let edit else { return false }
            textView.apply(edit)
            return true
        }

        // MARK: - 行号

        private(set) var ruler: LineNumberRulerView?

        func setLineNumbers(_ on: Bool, fontSize: CGFloat) {
            guard let tv = textView, let scrollView = tv.enclosingScrollView else { return }
            if on, ruler == nil {
                let r = LineNumberRulerView(textView: tv)
                scrollView.verticalRulerView = r
                scrollView.hasVerticalRuler = true
                scrollView.rulersVisible = true
                ruler = r
            } else if !on, ruler != nil {
                scrollView.rulersVisible = false
                scrollView.hasVerticalRuler = false
                scrollView.verticalRulerView = nil
                ruler = nil
            }
            ruler?.setFontSize(fontSize)
        }

        public func textViewDidChangeSelection(_ notification: Notification) {
            ruler?.needsDisplay = true
        }

        @objc func didScroll(_ note: Notification) {
            ruler?.needsDisplay = true
            parent.scrollSync?.paneDidScroll(.editor)
        }

        // MARK: - 同步滚动（2.1.5）

        private var cachedLineStarts: [Int]?

        /// 各源码行起点；文本变了就作废
        var syncLineStarts: [Int] {
            if let cachedLineStarts { return cachedLineStarts }
            let starts = ScrollSyncMath.lineStarts(in: textView?.string ?? "")
            cachedLineStarts = starts
            return starts
        }

        func invalidateSyncLines() { cachedLineStarts = nil }

        /// 光标所在行，以及这一行离视口顶部的距离。只看视口里已经排好的段落，不触发整篇排版
        private func caretFollow() -> (line: Double, offset: CGFloat)? {
            guard let tv = textView, let tlm = tv.textLayoutManager, let tcm = tlm.textContentManager,
                  let scrollView = tv.enclosingScrollView else { return nil }
            let caret = tv.selectedRange().location
            let line = ScrollSyncMath.lineIndex(forOffset: caret, lineStarts: syncLineStarts)
            guard let location = tcm.location(tlm.documentRange.location, offsetBy: syncLineStarts[line]),
                  let fragment = tlm.textLayoutFragment(for: location) else { return nil }
            let y = fragment.layoutFragmentFrame.minY + tv.textContainerOrigin.y
            return (Double(line), y - scrollView.syncTop)
        }

        /// 把光标放到某一行开头（不改变焦点）
        func placeCaret(atLine line: Int) {
            guard let tv = textView, !tv.hasMarkedText() else { return }
            let starts = syncLineStarts
            let index = min(max(line, 0), starts.count - 1)
            tv.setSelectedRange(NSRange(location: starts[index], length: 0))
        }

        // MARK: - 源码着色

        private(set) var highlightingOn = false

        /// 开 / 关源码着色：装上或卸下 TextKit 2 的显示层属性验证器
        func setHighlighting(_ on: Bool) {
            guard on != highlightingOn, let tv = textView, let tlm = tv.textLayoutManager else { return }
            highlightingOn = on
            if on {
                tlm.renderingAttributesValidator = { [weak self] tlm, fragment in
                    MainActor.assumeIsolated {
                        self?.applyRenderingAttributes(tlm, fragment)
                    }
                }
                recomputeTokens(for: tv.string)
            } else {
                rehighlightTask?.cancel()
                tlm.renderingAttributesValidator = nil
                tokens = []
                // 清掉已画上的颜色
                tlm.removeRenderingAttribute(.foregroundColor, for: tlm.documentRange)
                tlm.removeRenderingAttribute(.strikethroughStyle, for: tlm.documentRange)
                tv.needsDisplay = true
            }
        }

        func recomputeTokens(for text: String) {
            tokens = MarkdownSourceHighlighter.tokens(in: text)
            invalidateRendering()
        }

        private func scheduleRehighlight(for text: String) {
            rehighlightTask?.cancel()
            rehighlightTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(60))
                guard !Task.isCancelled else { return }
                self?.recomputeTokens(for: text)
            }
        }

        private func invalidateRendering() {
            guard let tlm = textView?.textLayoutManager else { return }
            tlm.invalidateRenderingAttributes(for: tlm.documentRange)
            textView?.needsDisplay = true
        }

        /// `renderingAttributesValidator` 回调：给这个 fragment 覆盖上颜色
        func applyRenderingAttributes(_ tlm: NSTextLayoutManager, _ fragment: NSTextLayoutFragment) {
            guard let tcm = tlm.textContentManager else { return }
            let fragRange = fragment.rangeInElement
            let fragStart = tlm.offset(from: tlm.documentRange.location, to: fragRange.location)
            let fragEnd = tlm.offset(from: tlm.documentRange.location, to: fragRange.endLocation)
            guard fragEnd > fragStart else { return }
            let fragNS = NSRange(location: fragStart, length: fragEnd - fragStart)

            for token in MarkdownSourceHighlighter.tokens(tokens, startingIn: fragNS) {
                guard let hit = token.range.intersection(fragNS), hit.length > 0 else { continue }
                guard let start = tcm.location(tlm.documentRange.location, offsetBy: hit.location),
                      let end = tcm.location(start, offsetBy: hit.length),
                      let range = NSTextRange(location: start, end: end) else { continue }
                tlm.setRenderingAttributes(Self.attributes(for: token.kind), for: range)
            }
        }

        private static func attributes(for kind: MarkdownSourceHighlighter.Kind) -> [NSAttributedString.Key: Any] {
            switch kind {
            case .heading:
                return [.foregroundColor: NSColor.systemBlue]
            case .strong:
                return [.foregroundColor: NSColor.systemPurple]
            case .emphasis:
                return [.foregroundColor: NSColor.systemTeal]
            case .strikethrough:
                return [.foregroundColor: NSColor.tertiaryLabelColor,
                        .strikethroughStyle: NSUnderlineStyle.single.rawValue]
            case .inlineCode, .codeFence:
                return [.foregroundColor: NSColor.systemBrown]
            case .listMarker:
                return [.foregroundColor: NSColor.systemOrange]
            case .blockquote:
                return [.foregroundColor: NSColor.systemGreen]
            case .link:
                return [.foregroundColor: NSColor.linkColor]
            case .thematicBreak:
                return [.foregroundColor: NSColor.tertiaryLabelColor]
            }
        }
    }
}

extension NativeEditorView.Coordinator: ScrollSyncPane {
    var syncScrollView: NSScrollView? { textView?.enclosingScrollView }

    var isComposing: Bool { textView?.hasMarkedText() ?? false }

    /// TextKit 2 里一个排版段落就是一个源码行（以换行分隔），段落内按高度比例取小数
    func syncLine(atY y: CGFloat) -> Double? {
        guard let tv = textView, let tlm = tv.textLayoutManager else { return nil }
        let local = max(0, y - tv.textContainerOrigin.y)
        guard let fragment = tlm.textLayoutFragment(for: CGPoint(x: 0, y: local)) else {
            return Double(syncLineStarts.count - 1)
        }
        let offset = tlm.offset(from: tlm.documentRange.location, to: fragment.rangeInElement.location)
        let line = ScrollSyncMath.lineIndex(forOffset: offset, lineStarts: syncLineStarts)
        let frame = fragment.layoutFragmentFrame
        let fraction = frame.height > 0 ? min(max((local - frame.minY) / frame.height, 0), 1) : 0
        return Double(line) + Double(fraction)
    }

    func syncY(forLine line: Double) -> CGFloat? {
        guard let tv = textView, let tlm = tv.textLayoutManager, let tcm = tlm.textContentManager else { return nil }
        let starts = syncLineStarts
        let clamped = min(max(line, 0), Double(starts.count - 1))  // 先夹住再转 Int，避免溢出
        let index = Int(clamped.rounded(.down))
        let fraction = CGFloat(min(max(line - Double(index), 0), 1))
        let docStart = tlm.documentRange.location
        guard let location = tcm.location(docStart, offsetBy: starts[index]) else { return nil }
        // 先把这一行及以前的内容排好：没排过的段落高度是估算的，y 会不准
        let end = index + 1 < starts.count ? tcm.location(docStart, offsetBy: starts[index + 1]) : nil
        if let range = NSTextRange(location: docStart, end: end ?? tlm.documentRange.endLocation) {
            tlm.ensureLayout(for: range)
        }
        // 文本视图的高度由 TextKit 2 按排版结果（含估算）更新；还没跟上时先撑高，否则滚不到这一行。只增不减
        let needed = tlm.usageBoundsForTextContainer.maxY + tv.textContainerInset.height * 2
        if needed > tv.frame.height {
            tv.setFrameSize(NSSize(width: tv.frame.width, height: needed))
        }
        if let fragment = tlm.textLayoutFragment(for: location),
           tlm.offset(from: docStart, to: fragment.rangeInElement.location) == starts[index] {
            let frame = fragment.layoutFragmentFrame
            return frame.minY + fraction * frame.height + tv.textContainerOrigin.y
        }
        // 文末以换行结尾时的最后一个空行：取最后一段的底边
        var last: NSTextLayoutFragment?
        tlm.enumerateTextLayoutFragments(from: tlm.documentRange.endLocation, options: [.reverse]) {
            last = $0
            return false
        }
        return (last?.layoutFragmentFrame.maxY ?? 0) + tv.textContainerOrigin.y
    }
}

// MARK: - 应用编辑与快捷格式（经响应链到达当前编辑器）

extension NSTextView {

    /// 以一次可撤销的替换应用编辑，并设置选区
    func apply(_ edit: TextEdit) {
        guard shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return }
        replaceCharacters(in: edit.range, with: edit.replacement)
        didChangeText()
        setSelectedRange(edit.selection)
        scrollRangeToVisible(edit.selection)
    }

    /// 只对 Markdown 编辑器生效（阅读区、查找栏等其他文本视图也在响应链上）
    private var isMarkdownEditor: Bool {
        isEditable && delegate is NativeEditorView.Coordinator && !hasMarkedText()
    }

    @objc func mdToggleBold(_ sender: Any?) { applyFormat { MarkdownEditing.toggleInline(.bold, text: $0, selection: $1) } }
    @objc func mdToggleItalic(_ sender: Any?) { applyFormat { MarkdownEditing.toggleInline(.italic, text: $0, selection: $1) } }
    @objc func mdToggleCode(_ sender: Any?) { applyFormat { MarkdownEditing.toggleInline(.code, text: $0, selection: $1) } }
    @objc func mdInsertLink(_ sender: Any?) { applyFormat { MarkdownEditing.insertLink(text: $0, selection: $1) } }

    private func applyFormat(_ make: (String, NSRange) -> TextEdit?) {
        guard isMarkdownEditor, let edit = make(string, selectedRange()) else { NSSound.beep(); return }
        apply(edit)
    }
}

/// 「格式」菜单命令：发给响应链上的第一个编辑器
@MainActor
public enum MarkdownFormatCommand {
    case bold, italic, code, link

    public func send() {
        let selector: Selector
        switch self {
        case .bold: selector = #selector(NSTextView.mdToggleBold(_:))
        case .italic: selector = #selector(NSTextView.mdToggleItalic(_:))
        case .code: selector = #selector(NSTextView.mdToggleCode(_:))
        case .link: selector = #selector(NSTextView.mdInsertLink(_:))
        }
        if !NSApp.sendAction(selector, to: nil, from: nil) { NSSound.beep() }
    }
}

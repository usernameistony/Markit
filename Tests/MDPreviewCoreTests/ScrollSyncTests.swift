import Testing
import AppKit
@testable import MDPreviewCore

@Suite("顶层块源码行号")
struct BlockLinesTests {

    private func lines(_ md: String) -> [SourceLineRange] {
        let doc = MarkdownASTParser.parse(markdown: md)
        #expect(doc.blockLines.count == doc.blocks.count)
        return doc.blockLines
    }

    private func r(_ a: Int, _ b: Int) -> SourceLineRange { SourceLineRange(start: a, end: b) }

    @Test("各种块的起止行（0 基、闭区间）")
    func blockKinds() {
        let md = """
        # H

        para a
        para b

        ```swift
        x
        y
        ```

        Setext
        ======

        - a
          - b
        - c

        > q1
        > q2

        <div>
        hi
        </div>

        ---
        last no newline
        """
        #expect(lines(md) == [r(0, 0), r(2, 3), r(5, 8), r(10, 11), r(13, 15), r(17, 18), r(20, 22), r(24, 24), r(25, 25)])
    }

    @Test("开头空行、末尾换行、空文档")
    func edges() {
        #expect(lines("\n\n# H\n") == [r(2, 2)])
        #expect(lines("a\nb\n") == [r(0, 1)])
        #expect(lines("") == [])
    }

    @Test("表格、只有图片的段落")
    func tableAndImage() {
        #expect(lines("| A | B |\n| - | - |\n| 1 | 2 |\n\n![x](a.png)\n") == [r(0, 2), r(4, 4)])
    }
}

@Suite("同步滚动换算")
struct ScrollSyncMathTests {
    private let ranges = [SourceLineRange(start: 0, end: 0),   // 标题
                          SourceLineRange(start: 2, end: 5),   // 4 行段落
                          SourceLineRange(start: 8, end: 9)]   // 前面隔两个空行

    @Test("行 → 块内位置")
    func spot() {
        #expect(ScrollSyncMath.spot(forLine: 0, in: ranges) == .inBlock(index: 0, fraction: 0))
        #expect(ScrollSyncMath.spot(forLine: 0.5, in: ranges) == .inBlock(index: 0, fraction: 0.5))
        #expect(ScrollSyncMath.spot(forLine: 1, in: ranges) == .after(index: 0))
        #expect(ScrollSyncMath.spot(forLine: 3, in: ranges) == .inBlock(index: 1, fraction: 0.25))
        #expect(ScrollSyncMath.spot(forLine: 6.5, in: ranges) == .after(index: 1))
        #expect(ScrollSyncMath.spot(forLine: 9, in: ranges) == .inBlock(index: 2, fraction: 0.5))
        #expect(ScrollSyncMath.spot(forLine: 40, in: ranges) == .after(index: 2))
        #expect(ScrollSyncMath.spot(forLine: 3, in: []) == nil)
    }

    @Test("开头空行对到第一块顶端")
    func beforeFirst() {
        let r = [SourceLineRange(start: 3, end: 4)]
        #expect(ScrollSyncMath.spot(forLine: 1, in: r) == .inBlock(index: 0, fraction: 0))
    }

    @Test("块内位置 → 行，与上面互逆")
    func roundTrip() {
        for line in stride(from: 0.0, through: 9.75, by: 0.25) {
            guard case .inBlock(let i, let f) = ScrollSyncMath.spot(forLine: line, in: ranges) else { continue }
            #expect(abs(ScrollSyncMath.line(inBlock: i, fraction: f, ranges: ranges) - line) < 1e-9)
        }
    }

    @Test("行起点与行号")
    func lineStarts() {
        let starts = ScrollSyncMath.lineStarts(in: "ab\n\nc\n")
        #expect(starts == [0, 3, 4, 6])
        #expect(ScrollSyncMath.lineIndex(forOffset: 0, lineStarts: starts) == 0)
        #expect(ScrollSyncMath.lineIndex(forOffset: 2, lineStarts: starts) == 0)
        #expect(ScrollSyncMath.lineIndex(forOffset: 3, lineStarts: starts) == 1)
        #expect(ScrollSyncMath.lineIndex(forOffset: 5, lineStarts: starts) == 2)
        #expect(ScrollSyncMath.lineIndex(forOffset: 6, lineStarts: starts) == 3)
    }
}

@Suite("分屏同步滚动")
@MainActor
struct ScrollSyncViewTests {

    /// 约 200 行：标题、多行段落、代码块、列表、表格、引用，块之间空行数不一
    static let sample: String = {
        var parts: [String] = []
        for i in 0..<12 {
            parts.append("## 第 \(i) 节")
            parts.append("这一段有三行源码，\n第二行接着写，\nthird line in English.")
            parts.append("```swift\nlet a = \(i)\nlet b = a + 1\nprint(b)\n```")
            parts.append("- 列表一\n- 列表二\n  - 嵌套\n- 列表三")
            if i % 3 == 0 { parts.append("| A | B |\n| - | - |\n| 1 | 2 |\n| 3 | 4 |") }
            parts.append("> 引用第一行\n> 引用第二行")
        }
        return parts.enumerated().map { $0.offset % 4 == 0 ? $0.element + "\n" : $0.element }
            .joined(separator: "\n\n") + "\n"
    }()

    struct Harness {
        let parsed: ParsedDocument
        let reader: ReaderTextRepresentable.Coordinator
        let readerView: NSScrollView
        let editor: NativeEditorView.Coordinator
        let editorView: NSScrollView
        let editorText: NSTextView
        let controller: ScrollSyncController
    }

    static func makeHarness(_ md: String = sample, defaults: UserDefaults? = nil) -> Harness {
        let parsed = MarkdownASTParser.parse(markdown: md)
        let frame = NSRect(x: 0, y: 0, width: 600, height: 400)

        let readerText = ReaderTextView.make()
        let readerView = NSScrollView(frame: frame)
        readerView.documentView = readerText
        readerText.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        readerText.pieces.update(to: parsed.blocks, renderer: ReaderRenderer(style: .default), storage: readerText.textStorage!)
        readerText.layoutManager!.ensureLayout(for: readerText.textContainer!)
        readerText.sizeToFit()
        let reader = ReaderTextRepresentable.Coordinator()
        reader.textView = readerText
        reader.scrollView = readerView
        reader.blockLines = parsed.blockLines

        let editorView = MarkdownTextView.scrollableTextView()
        editorView.frame = frame
        let editorText = editorView.documentView as! NSTextView
        editorText.font = NativeEditorView.editorFont(size: 13)
        editorText.string = md
        let editor = NativeEditorView.Coordinator(NativeEditorView(text: .constant(md)))
        editor.textView = editorText
        // 没有窗口时 TextKit 2 不会自己更新文本视图高度；换算最后一行会把它撑到全文高度
        _ = editor.syncY(forLine: .greatestFiniteMagnitude)

        let controller = ScrollSyncController()
        if let defaults { controller.defaults = defaults }
        controller.editor = editor
        controller.reader = reader
        return Harness(parsed: parsed, reader: reader, readerView: readerView, editor: editor,
                       editorView: editorView, editorText: editorText, controller: controller)
    }

    @Test("两边的「行 ↔ y」换算互逆")
    func roundTrip() throws {
        let h = Self.makeHarness()
        for range in h.parsed.blockLines {
            for line in [Double(range.start), Double(range.start) + 0.5, Double(range.end) + 0.25] {
                let ry = try #require(h.reader.syncY(forLine: line))
                let rl = try #require(h.reader.syncLine(atY: ry))
                #expect(abs(rl - line) < 0.35, "阅读区 line \(line) → y \(ry) → \(rl)")
                let ey = try #require(h.editor.syncY(forLine: line))
                let el = try #require(h.editor.syncLine(atY: ey))
                #expect(abs(el - line) < 0.05, "编辑区 line \(line) → y \(ey) → \(el)")
            }
        }
    }

    @Test("编辑区往下滚，阅读区单调跟随，块顶端对齐")
    func editorDrivesReader() throws {
        let h = Self.makeHarness()
        var last: CGFloat = -1
        for range in h.parsed.blockLines.dropLast(6) {
            let ey = try #require(h.editor.syncY(forLine: Double(range.start)))
            h.editorView.syncScroll(toTop: ey)
            h.controller.sync(from: .editor)
            let top = h.readerView.syncTop
            let expected = try #require(h.reader.syncY(forLine: Double(range.start)))
            #expect(abs(top - expected) < 2, "块 \(range) 阅读区顶端 \(top)，应为 \(expected)")
            #expect(top >= last)
            last = top
        }
    }

    @Test("阅读区驱动编辑区")
    func readerDrivesEditor() throws {
        let h = Self.makeHarness()
        let line = Double(h.parsed.blockLines[20].start)
        let ry = try #require(h.reader.syncY(forLine: line))
        h.readerView.syncScroll(toTop: ry)
        h.controller.sync(from: .reader)
        let editorLine = try #require(h.editor.syncLine(atY: h.editorView.syncTop))
        #expect(abs(editorLine - line) < 0.5)
    }

    @Test("程序触发的滚动不回传，不来回抖")
    func noFeedback() throws {
        let h = Self.makeHarness()
        let ey = try #require(h.editor.syncY(forLine: 60))
        h.editorView.syncScroll(toTop: ey)
        h.controller.sync(from: .editor)
        let editorTop = h.editorView.syncTop
        // 阅读区自己挪了一下（比如重排后恢复位置），没有用户滚轮：不驱动编辑区
        h.readerView.syncScroll(toTop: h.readerView.syncTop + 300)
        h.controller.paneDidScroll(.reader)
        #expect(h.editorView.syncTop == editorTop)
        #expect(!h.controller.isUserScrolling(.reader))
    }

    @Test("滚到底时另一边也到底")
    func bottom() {
        let h = Self.makeHarness()
        h.editorView.syncScroll(toTop: .greatestFiniteMagnitude)
        h.controller.sync(from: .editor)
        #expect(h.readerView.syncIsAtBottom)
    }

    @Test("关掉开关后不联动")
    func disabled() throws {
        let defaults = try #require(UserDefaults(suiteName: "ScrollSyncViewTests.disabled"))
        defaults.set(false, forKey: PrefKey.syncScroll)
        defer { defaults.removePersistentDomain(forName: "ScrollSyncViewTests.disabled") }
        let h = Self.makeHarness(defaults: defaults)
        let selection = h.editorText.selectedRange()
        h.readerView.syncScroll(toTop: 800)
        h.controller.readerDidJump()
        #expect(h.editorView.syncTop == 0)
        h.controller.readerClicked(line: 50, offset: 0)
        #expect(h.editorText.selectedRange() == selection)
    }

    @Test("输入法组字时不动编辑区")
    func composing() throws {
        let h = Self.makeHarness()
        h.editorText.setSelectedRange(NSRange(location: 0, length: 0))
        h.editorText.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0),
                                   replacementRange: NSRange(location: NSNotFound, length: 0))
        try #require(h.editor.isComposing)
        h.readerView.syncScroll(toTop: 800)
        h.controller.readerDidJump()
        h.controller.readerClicked(line: 50, offset: 0)
        #expect(h.editorView.syncTop == 0)
        h.editorText.unmarkText()
    }

    @Test("点阅读区：编辑区光标到对应行，并滚到同样高度")
    func clickJumps() throws {
        let h = Self.makeHarness()
        let line = Double(h.parsed.blockLines[30].start)
        h.controller.readerClicked(line: line + 0.4, offset: 50)
        let starts = ScrollSyncMath.lineStarts(in: Self.sample)
        #expect(h.editorText.selectedRange().location == starts[Int(line)])
        let ey = try #require(h.editor.syncY(forLine: line))
        #expect(abs(h.editorView.syncTop - (ey - 50)) < 1)
    }

    @Test("打字后阅读区跟到光标所在块")
    func typingFollows() throws {
        let h = Self.makeHarness()
        let line = Double(h.parsed.blockLines[40].start)
        h.controller.editorDidType(line: line, offset: 120)
        h.controller.readerDidUpdate()
        let ry = try #require(h.reader.syncY(forLine: line))
        #expect(abs(h.readerView.syncTop - (ry - 120)) < 1)
    }

    @Test("外部改动灌进编辑器（勾选任务、热重载）不算打字，阅读区不跟光标")
    func externalChangeDoesNotFollow() {
        let h = Self.makeHarness()
        h.editor.parent.scrollSync = h.controller
        h.editorText.setSelectedRange(NSRange(location: (Self.sample as NSString).length - 1, length: 0))
        let note = Notification(name: NSText.didChangeNotification, object: h.editorText)

        h.editor.isApplyingExternalChange = true
        h.editor.textDidChange(note)
        h.editor.isApplyingExternalChange = false
        h.controller.readerDidUpdate()
        #expect(h.readerView.syncTop == 0)

        // 对照：真正打字时会跟到文末的光标
        h.editor.textDidChange(note)
        h.controller.readerDidUpdate()
        #expect(h.readerView.syncTop > 0)
    }
}


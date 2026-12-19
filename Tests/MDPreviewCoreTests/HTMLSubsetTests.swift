import Testing
import AppKit
@testable import MDPreviewCore

@Suite("HTML 子集（2.1.8，D-013）")
@MainActor
struct HTMLSubsetTests {

    private func blocks(_ md: String) -> [MarkdownBlock] { MarkdownASTParser.parse(markdown: md).blocks }

    private func paragraph(_ md: String) -> AttributedString? {
        for block in blocks(md) { if case .paragraph(_, let a) = block { return a } }
        return nil
    }

    private func text(_ a: AttributedString?) -> String? { a.map { String($0.characters) } }

    private func run(_ a: AttributedString, containing needle: String) -> AttributedString.Runs.Run? {
        a.runs.first { String(a[$0.range].characters).contains(needle) }
    }

    // MARK: 标签解析

    @Test("标签解析：属性、自闭合、大小写、子集外")
    func parseTag() {
        #expect(HTMLSubset.parseTag("<!-- note -->") == .comment)
        #expect(HTMLSubset.parseTag("<br>") == .lineBreak)
        #expect(HTMLSubset.parseTag("<BR />") == .lineBreak)
        #expect(HTMLSubset.parseTag(#"<img src="a.png" width="120" alt='Logo'>"#)
                == .image(InlineImage(source: "a.png", alt: "Logo", width: 120)))
        #expect(HTMLSubset.parseTag(#"<img src=a.png width="50%">"#) == .image(InlineImage(source: "a.png", alt: "")))
        #expect(HTMLSubset.parseTag(#"<a href="https://x.example/?a=1&amp;b=2">"#)
                == .open(name: "a", attributes: ["href": "https://x.example/?a=1&b=2"]))
        #expect(HTMLSubset.parseTag("</KBD>") == .close(name: "kbd"))
        #expect(HTMLSubset.parseTag("<span>") == nil)
        #expect(HTMLSubset.parseTag("<p>", allowed: HTMLSubset.inlineNames) == nil)
    }

    @Test("实体解码")
    func entities() {
        #expect(HTMLSubset.decodeEntities("a &amp; b &lt;c&gt; &#20013;&#x6587; &unknown; &") == "a & b <c> 中文 &unknown; &")
    }

    // MARK: 行内 HTML

    @Test("行内：注释隐藏，<br> 换行")
    func inlineCommentAndBreak() {
        #expect(text(paragraph("前<!-- 隐藏 -->后")) == "前后")
        #expect(text(paragraph("第一行<br>第二行")) == "第一行\n第二行")
    }

    @Test("行内：<kbd> 按代码样式带底色，<sup> / <sub> 标记")
    func inlineStyles() throws {
        let a = try #require(paragraph("按 <kbd>⌘</kbd> 键，x<sup>2</sup>，H<sub>2</sub>O"))
        #expect(String(a.characters) == "按 ⌘ 键，x2，H2O")
        let kbd = try #require(run(a, containing: "⌘"))
        #expect(kbd.inlinePresentationIntent?.contains(.code) == true)
        #expect(kbd.appKit.backgroundColor != nil)
        #expect(a.runs.contains { $0[MDScriptKey.self] == 1 })
        #expect(a.runs.contains { $0[MDScriptKey.self] == -1 })
    }

    @Test("行内：<a href> 给中间的内容加链接；<img> 变成行内图片")
    func inlineLinkAndImage() throws {
        let a = try #require(paragraph(#"见 <a href="https://x.example">**文档**</a> 和 <img src="i.png" width="16" alt="图标">"#))
        #expect(try #require(run(a, containing: "文档")).link == URL(string: "https://x.example"))
        #expect(try #require(run(a, containing: " 和 ")).link == nil)
        #expect(a.inlineImages == [InlineImage(source: "i.png", alt: "图标", width: 16)])
    }

    @Test("行内：子集外的标签原样显示")
    func inlineUnsupported() {
        #expect(text(paragraph("a <span>b</span> c")) == "a <span>b</span> c")
    }

    // MARK: HTML 块

    @Test("HTML 块：只有注释时不显示")
    func blockComment() {
        let b = blocks("前\n\n<!--\n多行注释\n-->\n\n后\n")
        #expect(b.count == 2)
        #expect(MarkdownASTParser.parse(markdown: "前\n\n<!-- x -->\n\n后\n").blockLines.count == 2)
    }

    @Test("HTML 块：<p align=center> 居中，图片和链接，空白合并")
    func blockCentered() throws {
        let md = """
        <p align="center">
          <img src="logo.png" width="120" alt="Logo">
          <br>
          <a href="https://x.example">主页</a>  &amp;  说明
        </p>
        """
        let a = try #require(paragraph(md))
        #expect(String(a.characters) == "\u{FFFC}\n主页 & 说明")
        #expect(a.runs.first?[MDAlignmentKey.self] == .center)
        #expect(a.inlineImages == [InlineImage(source: "logo.png", alt: "Logo", width: 120)])
        #expect(try #require(run(a, containing: "主页")).link == URL(string: "https://x.example"))
    }

    @Test("HTML 块：有子集外的标签时整块原样显示")
    func blockUnsupported() {
        guard case .html(_, let raw)? = blocks("<div align=\"center\">\n<b>x</b>\n</div>\n").first else {
            Issue.record("应原样显示"); return
        }
        #expect(raw.contains("<div"))
    }

    @Test("渲染：居中段落、上标抬高、kbd 用等宽字体")
    func render() throws {
        let parsed = MarkdownASTParser.parse(markdown: "<p align=\"center\">居中</p>\n\nx<sup>2</sup> <kbd>Tab</kbd>\n")
        let doc = ReaderRenderer(style: .default).render(parsed.blocks)
        let s = doc.text.string as NSString
        let centered = doc.text.attribute(.paragraphStyle, at: s.range(of: "居中").location, effectiveRange: nil) as? NSParagraphStyle
        #expect(centered?.alignment == .center)
        let sup = s.range(of: "2").location
        #expect((doc.text.attribute(.baselineOffset, at: sup, effectiveRange: nil) as? CGFloat ?? 0) > 0)
        let font = doc.text.attribute(.font, at: s.range(of: "Tab").location, effectiveRange: nil) as? NSFont
        #expect(font?.isFixedPitch == true)
    }

    // MARK: <details>

    private func details(_ md: String) -> (key: String, summary: String, isOpen: Bool, blocks: [MarkdownBlock])? {
        for block in blocks(md) {
            if case .details(_, let key, let summary, let isOpen, let inner) = block {
                return (key, String(summary.characters), isOpen, inner)
            }
        }
        return nil
    }

    static let detailsSample = """
    前文

    <details>
    <summary>点开看 <kbd>更多</kbd></summary>

    隐藏的 **Markdown**

    - [ ] 里面的任务

    </details>

    后文
    """

    @Test("<details> 跨多个顶层块成组，行号覆盖整组")
    func detailsGrouped() throws {
        let d = try #require(details(Self.detailsSample))
        #expect(d.summary == "点开看 更多")
        #expect(!d.isOpen)
        #expect(d.blocks.count == 2)
        let doc = MarkdownASTParser.parse(markdown: Self.detailsSample)
        #expect(doc.blocks.count == 3)
        #expect(doc.blockLines[1] == SourceLineRange(start: 2, end: 9))
    }

    @Test("<details> 写在一个 HTML 块里、带 open、没有 summary")
    func detailsVariants() throws {
        let one = try #require(details("<details open><summary>标题</summary>里面 <a href=\"x\">链接</a></details>\n"))
        #expect(one.isOpen)
        #expect(one.summary == "标题")
        guard case .paragraph(_, let a)? = one.blocks.first else { Issue.record("应有段落"); return }
        #expect(String(a.characters) == "里面 链接")
        let noSummary = try #require(details("<details>\n\n内容\n\n</details>\n"))
        #expect(noSummary.summary == L.detailsDefaultSummary)
    }

    @Test("没有 </details> 时不成组，后面的块照常显示")
    func detailsUnclosed() {
        let b = blocks("<details>\n<summary>x</summary>\n\n正文\n")
        guard case .html? = b.first else { Issue.record("应原样显示"); return }
        #expect(b.count == 2)
    }

    @Test("嵌套 <details>；同名摘要的 key 按出现次序区分")
    func detailsNestedAndKeys() throws {
        let md = "<details>\n<summary>外</summary>\n\n<details>\n<summary>内</summary>\n\n深处\n\n</details>\n\n</details>\n\n<details><summary>外</summary>二</details>\n"
        let b = blocks(md)
        #expect(b.count == 2)
        guard case .details(_, let k1, _, _, let inner)? = b.first, case .details(_, let k2, _, _, _)? = b.last else {
            Issue.record("应为两个折叠块"); return
        }
        #expect(k1 == "外#0" && k2 == "外#1")
        guard case .details(_, let innerKey, _, _, _)? = inner.first else { Issue.record("应有内层折叠块"); return }
        #expect(innerKey == "内#0")
    }

    @Test("折叠块里的标题不进大纲")
    func detailsHeadingsNotInTOC() {
        let doc = MarkdownASTParser.parse(markdown: "# 顶层\n\n<details>\n\n## 里面\n\n</details>\n")
        #expect(doc.tocItems.map(\.title) == ["顶层"])
    }

    @Test("渲染：收起时只有摘要行，展开后显示内容；摘要行可点")
    func detailsRender() throws {
        let parsed = MarkdownASTParser.parse(markdown: Self.detailsSample)
        let collapsed = ReaderRenderer(style: .default).render(parsed.blocks).text
        #expect(collapsed.string.contains("点开看"))
        #expect(!collapsed.string.contains("隐藏的"))
        let at = (collapsed.string as NSString).range(of: "点开看").location
        let key = try #require(collapsed.attribute(.mdDetailsKey, at: at, effectiveRange: nil) as? String)
        #expect(key == "点开看 更多#0")

        let opened = parsed.blocks.map { $0.applyingDetailsToggles([key]) }
        let expanded = ReaderRenderer(style: .default).render(opened).text
        #expect(expanded.string.contains("隐藏的"))
        #expect(opened[1].renderedTaskItems.count == 1)
        #expect(parsed.blocks[1].renderedTaskItems.isEmpty)
    }

    @Test("阅读区：点摘要行展开，再点收起")
    func detailsToggleInReader() throws {
        let parsed = MarkdownASTParser.parse(markdown: Self.detailsSample)
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        let tv = ReaderTextView.make()
        tv.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        scrollView.documentView = tv
        let c = ReaderTextRepresentable.Coordinator()
        c.textView = tv
        c.scrollView = scrollView
        tv.onToggleDetails = { [weak c] key in c?.toggleDetails(key) }
        c.renderIfNeeded(blocks: parsed.blocks, style: .default, baseURL: nil)
        #expect(!tv.string.contains("隐藏的"))

        let location = (tv.string as NSString).range(of: "点开看").location
        let rect = try #require(tv.rect(forCharacterAt: location + 1))
        let point = NSPoint(x: rect.midX, y: rect.midY)
        let key = try #require(tv.detailsKey(at: point))
        tv.onToggleDetails?(key)
        #expect(tv.string.contains("隐藏的"))
        // 文本更新（比如编辑区打字）后展开状态保持
        c.renderIfNeeded(blocks: MarkdownASTParser.parse(markdown: Self.detailsSample + "\n\n新段落\n").blocks,
                         style: .default, baseURL: nil)
        #expect(tv.string.contains("隐藏的"))
        tv.onToggleDetails?(key)
        #expect(!tv.string.contains("隐藏的"))
    }

    @Test("增量更新：改 HTML 块、折叠块里的内容，结果与整篇渲染一致")
    func incremental() {
        let a = "# 标题\n\n<p align=\"center\">一</p>\n\n" + Self.detailsSample + "\n\n尾\n"
        let b = "# 标题\n\n<p align=\"center\">一二</p>\n\n" + Self.detailsSample.replacingOccurrences(of: "隐藏的", with: "藏着的") + "\n\n尾\n"
        let renderer = ReaderRenderer(style: .default)
        let storage = NSTextStorage()
        let pieces = ReaderPieces()
        pieces.update(to: MarkdownASTParser.parse(markdown: a).blocks, renderer: renderer, storage: storage)
        let blocksB = MarkdownASTParser.parse(markdown: b).blocks
        let update = pieces.update(to: blocksB, renderer: renderer, storage: storage)
        #expect(update.renderedBlocks < blocksB.count)
        let full = NSTextStorage(attributedString: renderer.render(blocksB).text)
        #expect(storage.string == full.string)
        func summary(_ s: NSAttributedString) -> [String] {
            var out: [String] = []
            s.enumerateAttributes(in: NSRange(location: 0, length: s.length)) { attrs, range, _ in
                let font = (attrs[.font] as? NSFont).map { "\($0.fontName) \($0.pointSize)" } ?? "-"
                let para = (attrs[.paragraphStyle] as? NSParagraphStyle).map { "\($0.alignment.rawValue)/\($0.headIndent)" } ?? "-"
                out.append("\(range) \(font) \(para) \(attrs[.mdDetailsKey] as? String ?? "-")")
            }
            return out
        }
        #expect(summary(storage) == summary(full))
    }
}


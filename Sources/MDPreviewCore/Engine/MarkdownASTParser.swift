import Foundation
import Markdown

/// 顶层块在源码里占的行（0 基，闭区间）
public struct SourceLineRange: Sendable, Hashable {
    public var start: Int
    public var end: Int

    public init(start: Int, end: Int) {
        self.start = start
        self.end = end
    }
}

/// 解析结果模型
public struct ParsedDocument: Sendable {
    public let blocks: [MarkdownBlock]
    /// 与 `blocks` 一一对应的源码行范围（分屏同步滚动用）。
    /// 不放进 `MarkdownBlock`：块按内容比较，行号一变所有下方的块都会被当成改过
    public let blockLines: [SourceLineRange]
    public let tocItems: [TOCItem]
    public let stats: DocumentStats

    public init(blocks: [MarkdownBlock] = [], blockLines: [SourceLineRange] = [],
                tocItems: [TOCItem] = [], stats: DocumentStats = DocumentStats()) {
        self.blocks = blocks
        self.blockLines = blockLines
        self.tocItems = tocItems
        self.stats = stats
    }
}

/// 基于 Apple swift-markdown 的纯原生 AST 解析引擎（含极速缓存与预热）
public struct MarkdownASTParser: Sendable {

    // 线程安全内存缓存
    nonisolated(unsafe) private static let cache: NSCache<NSString, ParsedDocumentBox> = {
        let c = NSCache<NSString, ParsedDocumentBox>()
        c.countLimit = 32
        return c
    }()

    private final class ParsedDocumentBox: NSObject {
        let value: ParsedDocument
        init(_ value: ParsedDocument) { self.value = value }
    }

    /// 单调递增的稳定 id 生成器（同一文档按遍历序产出一致的 id 序列）
    private final class IDGen {
        private var n = 0
        /// 每段 `<details>` 摘要文字出现的次数（生成折叠状态的 key）
        var detailsCounts: [String: Int] = [:]
        func next(_ prefix: String = "b") -> String {
            defer { n += 1 }
            return "\(prefix)\(n)"
        }
    }

    /// 预热底层 cmark 与解析引擎
    public static func prewarm() {
        Task.detached(priority: .background) {
            _ = parse(markdown: "# Prewarm\n- Item")
        }
    }

    public static func parse(markdown: String) -> ParsedDocument {
        guard !markdown.isEmpty else { return ParsedDocument() }

        let cacheKey = NSString(string: "\(markdown.hashValue)-\(markdown.count)")
        if let cached = cache.object(forKey: cacheKey) {
            return cached.value
        }

        let document = Document(parsing: markdown, options: [.parseBlockDirectives, .parseSymbolLinks])
        let idGen = IDGen()
        var blocks: [MarkdownBlock] = []
        var blockLines: [SourceLineRange] = []
        var rawTOC: [TOCItem] = []
        var headingIndex = 0

        for parsed in parseChildren(Array(document.children), idGen: idGen, headingCounter: &headingIndex,
                                    tocList: &rawTOC, collectTOC: true) {
            blocks.append(parsed.block)
            var range = lineRange(of: parsed.first, after: blockLines.last)
            if let last = parsed.last { range.end = max(range.end, lineRange(of: last, after: nil).end) }
            blockLines.append(range)
        }

        let result = ParsedDocument(
            blocks: blocks,
            blockLines: blockLines,
            tocItems: buildHierarchy(from: rawTOC),
            stats: DocumentStats(text: markdown)
        )
        cache.setObject(ParsedDocumentBox(result), forKey: cacheKey)
        return result
    }

    /// 节点占的源码行（0 基）。swift-markdown 的结束位置在最后一个字符之后：
    /// setext 标题、列表等以换行结尾的块，结束位置落在下一行第 1 列，那一行不算
    static func lineRange(of markup: any Markup, after previous: SourceLineRange?) -> SourceLineRange {
        guard let range = markup.range else {
            let line = (previous?.end ?? -1) + 1
            return SourceLineRange(start: line, end: line)
        }
        let start = range.lowerBound.line - 1
        var end = range.upperBound.line - 1
        if range.upperBound.column == 1 && end > start { end -= 1 }
        return SourceLineRange(start: start, end: max(start, end))
    }

    // MARK: - 块列表（含 `<details>` 成组）

    /// 一个解析出的块和它在源码里的首尾节点（`<details>` 跨好几个顶层节点）
    private struct ParsedChild {
        let block: MarkdownBlock
        let first: any Markup
        let last: (any Markup)?
    }

    /// 解析一组兄弟块。`<details>` 开头的 HTML 块会和后面直到对应 `</details>` 的块合成一个可折叠块（2.1.8）；
    /// 找不到结束标签时不成组，按普通 HTML 块处理
    private static func parseChildren(
        _ children: [any Markup],
        idGen: IDGen,
        headingCounter: inout Int,
        tocList: inout [TOCItem],
        collectTOC: Bool
    ) -> [ParsedChild] {
        var out: [ParsedChild] = []
        var i = 0
        while i < children.count {
            let child = children[i]
            if let html = child as? Markdown.HTMLBlock, let opening = DetailsMarkup.opening(html.rawHTML) {
                var end: Int?
                var innerChildren: [any Markup] = []
                if opening.closedInSameBlock {
                    end = i
                } else if let close = DetailsMarkup.closingIndex(in: children, after: i) {
                    end = close
                    innerChildren = Array(children[(i + 1)..<close])
                }
                if let end {
                    let id = idGen.next()
                    var inner: [MarkdownBlock] = []
                    switch HTMLSubset.convertBlock(opening.remainder, codeBackground: AttributedStringBuilder.applyCodeBackground) {
                    case .hidden: break
                    case .paragraph(let a): inner.append(.paragraph(id: idGen.next(), attributed: a))
                    case .unsupported: inner.append(.html(id: idGen.next(), raw: opening.remainder))
                    }
                    inner += parseChildren(innerChildren, idGen: idGen, headingCounter: &headingCounter,
                                           tocList: &tocList, collectTOC: false).map(\.block)
                    let summary = opening.summary ?? AttributedString(L.detailsDefaultSummary)
                    let title = summary.plainTextReplacingImages
                    let n = idGen.detailsCounts[title, default: 0]
                    idGen.detailsCounts[title] = n + 1
                    out.append(ParsedChild(block: .details(id: id, key: "\(title)#\(n)", summary: summary,
                                                           isOpen: opening.isOpen, blocks: inner),
                                           first: child, last: children[end]))
                    i = end + 1
                    continue
                }
            }
            if let block = parseBlock(child, idGen: idGen, headingCounter: &headingCounter, tocList: &tocList, collectTOC: collectTOC) {
                out.append(ParsedChild(block: block, first: child, last: nil))
            }
            i += 1
        }
        return out
    }

    // MARK: - Block

    private static func parseBlock(
        _ markup: any Markup,
        idGen: IDGen,
        headingCounter: inout Int,
        tocList: inout [TOCItem],
        collectTOC: Bool
    ) -> MarkdownBlock? {
        switch markup {
        case let heading as Markdown.Heading:
            headingCounter += 1
            let anchorId = "heading-\(headingCounter)"
            let attributed = AttributedStringBuilder.build(from: heading)
            // 用渲染后的文字做标题（plainText 会保留行内代码的反引号、==高亮== 标记）；图片换成 alt 文字
            let titleText = attributed.plainTextReplacingImages.trimmingCharacters(in: .whitespacesAndNewlines)
            if collectTOC {
                tocList.append(TOCItem(id: anchorId, level: heading.level, title: titleText))
            }
            return .heading(id: anchorId, level: heading.level, text: titleText, attributed: attributed)

        case let paragraph as Markdown.Paragraph:
            // 仅含图片的段落 → 独立图片块
            if let imageBlock = imageOnlyBlock(paragraph, idGen: idGen) {
                return imageBlock
            }
            return .paragraph(id: idGen.next(), attributed: AttributedStringBuilder.build(from: paragraph))

        case let codeBlock as Markdown.CodeBlock:
            let lang = codeBlock.language?.trimmingCharacters(in: .whitespaces)
            let rawCode = codeBlock.code
            let highlighted = NativeSyntaxHighlighter.highlight(code: rawCode, language: lang)
            return .codeBlock(id: idGen.next(), language: lang, code: rawCode, highlighted: highlighted)

        case let blockQuote as Markdown.BlockQuote:
            let id = idGen.next()
            var inner: [MarkdownBlock] = []
            inner = parseChildren(Array(blockQuote.children), idGen: idGen, headingCounter: &headingCounter,
                                  tocList: &tocList, collectTOC: false).map(\.block)
            return .blockquote(id: id, blocks: inner)

        case let table as Markdown.Table:
            let headers = Array(table.head.cells.map { AttributedStringBuilder.build(from: $0) })
            let alignments: [MarkdownTableAlignment] = table.columnAlignments.map {
                switch $0 {
                case .left: return .left
                case .center: return .center
                case .right: return .right
                case .none: return .none
                }
            }
            let rows: [[AttributedString]] = table.body.rows.map { row in
                Array(row.cells.map { AttributedStringBuilder.build(from: $0) })
            }
            return .table(id: idGen.next(), headers: headers, alignments: alignments, rows: rows)

        case let unordered as Markdown.UnorderedList:
            let id = idGen.next()
            var items: [MarkdownListItem] = []
            var isTask = false
            for case let listItem as Markdown.ListItem in unordered.children {
                let item = parseListItem(listItem, idGen: idGen, headingCounter: &headingCounter, tocList: &tocList)
                if item.checkbox != nil { isTask = true }
                items.append(item)
            }
            return isTask ? .taskList(id: id, items: items) : .unorderedList(id: id, items: items)

        case let ordered as Markdown.OrderedList:
            let id = idGen.next()
            var items: [MarkdownListItem] = []
            for case let listItem as Markdown.ListItem in ordered.children {
                items.append(parseListItem(listItem, idGen: idGen, headingCounter: &headingCounter, tocList: &tocList))
            }
            return .orderedList(id: id, start: Int(ordered.startIndex), items: items)

        case _ as Markdown.ThematicBreak:
            return .thematicBreak(id: idGen.next())

        case let htmlBlock as Markdown.HTMLBlock:
            // HTML 子集（2.1.8，D-013）：只有注释 → 不显示；全在子集里 → 段落；否则原样显示
            switch HTMLSubset.convertBlock(htmlBlock.rawHTML, codeBackground: AttributedStringBuilder.applyCodeBackground) {
            case .hidden:
                return nil
            case .paragraph(let attributed):
                return .paragraph(id: idGen.next(), attributed: attributed)
            case .unsupported:
                return .html(id: idGen.next(), raw: htmlBlock.rawHTML)
            }

        default:
            return nil
        }
    }

    private static func parseListItem(
        _ listItem: Markdown.ListItem,
        idGen: IDGen,
        headingCounter: inout Int,
        tocList: inout [TOCItem]
    ) -> MarkdownListItem {
        let id = idGen.next()
        let checkbox: Bool? = listItem.checkbox.map { $0 == .checked }
        let sourceLine = listItem.range.map { $0.lowerBound.line - 1 } // 转 0 基

        let blocks = parseChildren(Array(listItem.children), idGen: idGen, headingCounter: &headingCounter,
                                   tocList: &tocList, collectTOC: false).map(\.block)
        return MarkdownListItem(id: id, checkbox: checkbox, sourceLine: sourceLine, blocks: blocks)
    }

    /// 段落若仅由图片（及空白）构成，返回图片块
    private static func imageOnlyBlock(_ paragraph: Markdown.Paragraph, idGen: IDGen) -> MarkdownBlock? {
        var image: Markdown.Image?
        for child in paragraph.inlineChildren {
            switch child {
            case let img as Markdown.Image:
                if image != nil { return nil } // 多图暂按普通段落处理（占位）
                image = img
            case let text as Markdown.Text where text.string.trimmingCharacters(in: .whitespaces).isEmpty:
                continue
            case _ as Markdown.SoftBreak, _ as Markdown.LineBreak:
                continue
            default:
                return nil
            }
        }
        guard let image else { return nil }
        let alt = image.plainText.isEmpty ? (image.title ?? "") : image.plainText
        return .image(id: idGen.next(), source: image.source, alt: alt)
    }


    // MARK: - TOC 层级

    private static func buildHierarchy(from items: [TOCItem]) -> [TOCItem] {
        guard !items.isEmpty else { return [] }

        final class Ref {
            let id: String
            let level: Int
            let title: String
            var children: [Ref] = []
            init(_ item: TOCItem) {
                self.id = item.id
                self.level = item.level
                self.title = item.title
            }
            func toItem() -> TOCItem {
                TOCItem(id: id, level: level, title: title, children: children.map { $0.toItem() })
            }
        }

        var roots: [Ref] = []
        var stack: [Ref] = []
        for item in items {
            let node = Ref(item)
            while let last = stack.last, last.level >= node.level { _ = stack.popLast() }
            if let parent = stack.last {
                parent.children.append(node)
            } else {
                roots.append(node)
            }
            stack.append(node)
        }
        return roots.map { $0.toItem() }
    }
}

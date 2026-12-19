import Foundation
import SwiftUI

/// 表格对齐方式
public enum MarkdownTableAlignment: Sendable, Hashable {
    case left
    case center
    case right
    case none
}

/// 列表项（可持有任意子块：段落、嵌套列表、代码块……）
public struct MarkdownListItem: Identifiable, Sendable, Hashable {
    public let id: String
    /// 任务列表复选框状态；非任务项为 nil
    public var checkbox: Bool?
    /// 复选框在源文档中的行号（0 基），用于交互回写
    public var sourceLine: Int?
    public var blocks: [MarkdownBlock]

    public init(id: String, checkbox: Bool? = nil, sourceLine: Int? = nil, blocks: [MarkdownBlock]) {
        self.id = id
        self.checkbox = checkbox
        self.sourceLine = sourceLine
        self.blocks = blocks
    }
}

extension MarkdownListItem {
    func applyingDetailsToggles(_ flipped: Set<String>) -> MarkdownListItem {
        var copy = self
        copy.blocks = blocks.map { $0.applyingDetailsToggles(flipped) }
        return copy
    }
}

/// 纯原生渲染树的块级元素定义
public enum MarkdownBlock: Identifiable, Sendable, Hashable {
    case heading(id: String, level: Int, text: String, attributed: AttributedString)
    case paragraph(id: String, attributed: AttributedString)
    case codeBlock(id: String, language: String?, code: String, highlighted: AttributedString)
    case blockquote(id: String, blocks: [MarkdownBlock])
    case table(id: String, headers: [AttributedString], alignments: [MarkdownTableAlignment], rows: [[AttributedString]])
    case unorderedList(id: String, items: [MarkdownListItem])
    case orderedList(id: String, start: Int, items: [MarkdownListItem])
    case taskList(id: String, items: [MarkdownListItem])
    case thematicBreak(id: String)
    case image(id: String, source: String?, alt: String)
    case html(id: String, raw: String)
    /// `<details><summary>`（2.1.8）：可折叠的一组块。`key` 由摘要文字和它在文档中第几次出现组成，
    /// 阅读区按它记住用户的展开 / 收起（块 id 会随上方增删内容变化）
    case details(id: String, key: String, summary: AttributedString, isOpen: Bool, blocks: [MarkdownBlock])

    public var id: String {
        switch self {
        case .heading(let id, _, _, _),
             .paragraph(let id, _),
             .codeBlock(let id, _, _, _),
             .blockquote(let id, _),
             .table(let id, _, _, _),
             .unorderedList(let id, _),
             .orderedList(let id, _, _),
             .taskList(let id, _),
             .thematicBreak(let id),
             .image(let id, _, _),
             .html(let id, _),
             .details(let id, _, _, _, _):
            return id
        }
    }
}

// MARK: - 阅读区增量更新用

extension MarkdownBlock {
    /// 块内所有标题的 id，顺序与 `ReaderRenderer` 输出标题的顺序一致
    var renderedHeadingIDs: [String] {
        switch self {
        case .heading(let id, _, _, _):
            return [id]
        case .blockquote(_, let blocks):
            return blocks.flatMap(\.renderedHeadingIDs)
        case .unorderedList(_, let items), .orderedList(_, _, let items), .taskList(_, let items):
            return items.flatMap { $0.blocks.flatMap(\.renderedHeadingIDs) }
        case .details(_, _, _, let isOpen, let blocks):
            return isOpen ? blocks.flatMap(\.renderedHeadingIDs) : []
        default:
            return []
        }
    }

    /// 块内渲染成复选框的列表项，顺序与 `.mdTaskOrdinal` 一致
    var renderedTaskItems: [MarkdownListItem] {
        switch self {
        case .blockquote(_, let blocks):
            return blocks.flatMap(\.renderedTaskItems)
        case .taskList(_, let items):
            return items.flatMap { [$0] + $0.blocks.flatMap(\.renderedTaskItems) }
        case .unorderedList(_, let items), .orderedList(_, _, let items):
            return items.flatMap { $0.blocks.flatMap(\.renderedTaskItems) }
        case .details(_, _, _, let isOpen, let blocks):
            return isOpen ? blocks.flatMap(\.renderedTaskItems) : []
        default:
            return []
        }
    }

    /// 段落、标题、表格单元格里的行内图片（2.1.7），不含子块
    private var ownInlineImages: [InlineImage] {
        switch self {
        case .heading(_, _, _, let attributed), .paragraph(_, let attributed):
            return attributed.inlineImages
        case .table(_, let headers, _, let rows):
            return (headers + rows.flatMap { $0 }).flatMap(\.inlineImages)
        case .details(_, _, let summary, _, _):
            return summary.inlineImages
        default:
            return []
        }
    }

    /// 块内有图片（远程图片加载完要重渲染）。行内图片也算，否则它所在的段落不会重渲染
    var containsImage: Bool {
        switch self {
        case .image:
            return true
        case .blockquote(_, let blocks):
            return blocks.contains(where: \.containsImage)
        case .unorderedList(_, let items), .orderedList(_, _, let items), .taskList(_, let items):
            return items.contains { $0.blocks.contains(where: \.containsImage) }
        case .details(_, _, _, _, let blocks):
            return !ownInlineImages.isEmpty || blocks.contains(where: \.containsImage)
        default:
            return !ownInlineImages.isEmpty
        }
    }

    /// 块内有指向本地文件的图片（相对路径、绝对路径或 file://），沙盒里要授权文件夹才能显示
    var containsLocalImage: Bool {
        switch self {
        case .image(_, let source, _):
            guard let source, !source.isEmpty else { return false }
            let scheme = URL(string: source)?.scheme?.lowercased()
            return scheme == nil || scheme == "file"
        case .blockquote(_, let blocks):
            return blocks.contains(where: \.containsLocalImage)
        case .unorderedList(_, let items), .orderedList(_, _, let items), .taskList(_, let items):
            return items.contains { $0.blocks.contains(where: \.containsLocalImage) }
        case .details(_, _, _, _, let blocks):
            return ownInlineImages.contains(where: \.isLocal) || blocks.contains(where: \.containsLocalImage)
        default:
            return ownInlineImages.contains(where: \.isLocal)
        }
    }

    /// 渲染结果是否相同：忽略 id 和列表项的源行号（上方增删内容时它们会变，渲染出来的样子不变）
    func rendersSame(as other: MarkdownBlock) -> Bool {
        switch (self, other) {
        case let (.heading(_, l1, _, a1), .heading(_, l2, _, a2)):
            return l1 == l2 && a1 == a2
        case let (.paragraph(_, a1), .paragraph(_, a2)):
            return a1 == a2
        case let (.codeBlock(_, lang1, c1, h1), .codeBlock(_, lang2, c2, h2)):
            return lang1 == lang2 && c1 == c2 && h1 == h2
        case let (.blockquote(_, b1), .blockquote(_, b2)):
            return Self.rendersSame(b1, b2)
        case let (.table(_, h1, al1, r1), .table(_, h2, al2, r2)):
            return h1 == h2 && al1 == al2 && r1 == r2
        case let (.unorderedList(_, i1), .unorderedList(_, i2)),
             let (.taskList(_, i1), .taskList(_, i2)):
            return Self.rendersSame(i1, i2)
        case let (.orderedList(_, s1, i1), .orderedList(_, s2, i2)):
            return s1 == s2 && Self.rendersSame(i1, i2)
        case (.thematicBreak, .thematicBreak):
            return true
        case let (.image(_, s1, a1), .image(_, s2, a2)):
            return s1 == s2 && a1 == a2
        case let (.html(_, r1), .html(_, r2)):
            return r1 == r2
        case let (.details(_, k1, s1, o1, b1), .details(_, k2, s2, o2, b2)):
            return k1 == k2 && s1 == s2 && o1 == o2 && Self.rendersSame(b1, b2)
        default:
            return false
        }
    }

    /// 应用阅读区里用户点过的展开 / 收起：`flipped` 里的 key 与源码里的状态相反
    func applyingDetailsToggles(_ flipped: Set<String>) -> MarkdownBlock {
        guard !flipped.isEmpty else { return self }
        switch self {
        case let .details(id, key, summary, isOpen, blocks):
            return .details(id: id, key: key, summary: summary, isOpen: flipped.contains(key) ? !isOpen : isOpen,
                            blocks: blocks.map { $0.applyingDetailsToggles(flipped) })
        case let .blockquote(id, blocks):
            return .blockquote(id: id, blocks: blocks.map { $0.applyingDetailsToggles(flipped) })
        case let .unorderedList(id, items):
            return .unorderedList(id: id, items: items.map { $0.applyingDetailsToggles(flipped) })
        case let .orderedList(id, start, items):
            return .orderedList(id: id, start: start, items: items.map { $0.applyingDetailsToggles(flipped) })
        case let .taskList(id, items):
            return .taskList(id: id, items: items.map { $0.applyingDetailsToggles(flipped) })
        default:
            return self
        }
    }

    private static func rendersSame(_ a: [MarkdownBlock], _ b: [MarkdownBlock]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { $0.rendersSame(as: $1) }
    }

    private static func rendersSame(_ a: [MarkdownListItem], _ b: [MarkdownListItem]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy {
            $0.checkbox == $1.checkbox && ($0.sourceLine == nil) == ($1.sourceLine == nil)
                && rendersSame($0.blocks, $1.blocks)
        }
    }
}

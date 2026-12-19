import AppKit
import Markdown

/// 将 swift-markdown 的行内 AST 节点递归转换为 AttributedString。
///
/// 只记录**语义**：强调 / 代码 / 删除线走 `inlinePresentationIntent`，颜色用 AppKit 动态色。
/// 字体、字号、行距不在这里定 —— 由 `ReaderRenderer` 按偏好统一排版。
public struct AttributedStringBuilder: Sendable {

    // 动态颜色按对象比较相等；每次解析都新建的话，内容没变的块也会被当成改过（阅读区增量更新靠比较块内容）
    nonisolated(unsafe) private static let inlineCodeBackground = NSColor.dynamic(light: NSColor(white: 0, alpha: 0.06),
                                                                               dark: NSColor(white: 1, alpha: 0.12))
    nonisolated(unsafe) private static let highlightBackground = NSColor.dynamic(.systemYellow, alpha: 0.38)

    public static func build(from markup: any Markup) -> AttributedString {
        joinInlines(markup.children)
    }

    /// 行内代码 / `<kbd>` 的底色
    static func applyCodeBackground(_ piece: inout AttributedString) {
        piece.appKit.backgroundColor = inlineCodeBackground
    }

    /// 拼接兄弟行内节点。软换行默认是一个空格；前后两个字符都是 CJK 时去掉（D-012），
    /// 前后字符取拼好的文字，所以 `**加粗**↵继续` 这类嵌套也能判断。
    ///
    /// 行内 HTML（2.1.8，D-013）：swift-markdown 把 `<kbd>`、`</kbd>` 各给成一个节点，
    /// 所以成对标签的样式在这里按开 / 关记下来，作用在中间的兄弟节点上。子集外的标签原样显示
    static func joinInlines(_ children: some Sequence<any Markup>) -> AttributedString {
        var result = AttributedString()
        var pendingSoftBreak = false
        var styles = HTMLSubset.StyleStack()
        for child in children {
            if child is Markdown.SoftBreak {
                if pendingSoftBreak { result.append(AttributedString(" ")) }
                pendingSoftBreak = true
                continue
            }
            var piece: AttributedString
            if let html = child as? Markdown.InlineHTML,
               let tag = HTMLSubset.parseTag(html.rawHTML, allowed: HTMLSubset.inlineNames) {
                switch tag {
                case .comment:
                    continue
                case .open(let name, let attributes):
                    styles.push(name, attributes)
                    continue
                case .close(let name):
                    styles.pop(name)
                    continue
                case .lineBreak:
                    piece = AttributedString("\n")
                case .image(let image):
                    piece = .inlineImage(image)
                }
            } else {
                piece = buildSingle(from: child)
            }
            if !styles.isEmpty {
                let wasCode = piece.inlinePresentationIntent?.contains(.code) == true
                styles.apply(to: &piece)
                if !wasCode, piece.inlinePresentationIntent?.contains(.code) == true { applyCodeBackground(&piece) }
            }
            if pendingSoftBreak {
                if !CJKSoftBreak.joins(result.characters.last, piece.characters.first) {
                    result.append(AttributedString(" "))
                }
                pendingSoftBreak = false
            }
            result.append(piece)
        }
        if pendingSoftBreak { result.append(AttributedString(" ")) }
        return result
    }

    public static func buildSingle(from markup: any Markup) -> AttributedString {
        switch markup {
        case let text as Markdown.Text:
            return parseHighlightSyntax(in: text.string)

        case let emphasis as Markdown.Emphasis:
            var inner = build(from: emphasis)
            inner.inlinePresentationIntent = (inner.inlinePresentationIntent ?? []).union(.emphasized)
            return inner

        case let strong as Markdown.Strong:
            var inner = build(from: strong)
            inner.inlinePresentationIntent = (inner.inlinePresentationIntent ?? []).union(.stronglyEmphasized)
            return inner

        case let inlineCode as Markdown.InlineCode:
            var attr = AttributedString(inlineCode.code)
            attr.inlinePresentationIntent = (attr.inlinePresentationIntent ?? []).union(.code)
            attr.appKit.backgroundColor = inlineCodeBackground
            return attr

        case let strikethrough as Markdown.Strikethrough:
            var inner = build(from: strikethrough)
            inner.inlinePresentationIntent = (inner.inlinePresentationIntent ?? []).union(.strikethrough)
            return inner

        case let link as Markdown.Link:
            var inner = build(from: link)
            if let dest = link.destination, let url = URL(string: dest) {
                inner.link = url
            }
            return inner

        case let image as Markdown.Image:
            // 段落里的图片（2.1.7）：占位字符 + 自定义属性，渲染器换成附件
            let alt = image.plainText.isEmpty ? (image.title ?? "") : image.plainText
            return .inlineImage(InlineImage(source: image.source, alt: alt))

        case _ as Markdown.SoftBreak:
            return AttributedString(" ")

        case _ as Markdown.LineBreak:
            return AttributedString("\n")

        case let inlineHTML as Markdown.InlineHTML:
            var attr = AttributedString(inlineHTML.rawHTML)
            attr.appKit.foregroundColor = .secondaryLabelColor
            return attr

        case let symbolLink as Markdown.SymbolLink:
            var attr = AttributedString(symbolLink.destination ?? "")
            attr.inlinePresentationIntent = .code
            return attr

        default:
            let fallback = joinInlines(markup.children)
            if fallback.characters.isEmpty {
                return parseHighlightSyntax(in: markup.format())
            }
            return fallback
        }
    }

    /// 解析 `==文本==` 高亮句法（正则逐段匹配，正文中的 `a == b` 不受影响）
    public static func parseHighlightSyntax(in string: String) -> AttributedString {
        guard string.contains("==") else { return AttributedString(string) }

        let pattern = /==([^=\n]+)==/
        var result = AttributedString()
        var cursor = string.startIndex

        for match in string.matches(of: pattern) {
            if match.range.lowerBound > cursor {
                result.append(AttributedString(String(string[cursor..<match.range.lowerBound])))
            }
            var highlighted = AttributedString(String(match.1))
            highlighted.appKit.backgroundColor = highlightBackground
            result.append(highlighted)
            cursor = match.range.upperBound
        }
        if cursor < string.endIndex {
            result.append(AttributedString(String(string[cursor...])))
        }
        return result
    }
}

/// 软换行两边是否都是 CJK（D-012）：汉字、假名、全角标点，以及中文引号、省略号、破折号。
/// 谚文不算：韩文词之间本来用空格。
enum CJKSoftBreak {
    static func joins(_ before: Character?, _ after: Character?) -> Bool {
        guard let before, let after else { return false }
        return isCJK(before) && isCJK(after)
    }

    static func isCJK(_ character: Character) -> Bool {
        guard let value = character.unicodeScalars.first?.value else { return false }
        switch value {
        case 0x2E80...0x2FDF,     // CJK 部首、康熙部首
             0x3000...0x303F,     // CJK 符号和标点
             0x3040...0x309F,     // 平假名
             0x30A0...0x30FF,     // 片假名
             0x31C0...0x31EF,     // CJK 笔画
             0x31F0...0x31FF,     // 片假名语音扩展
             0x3400...0x4DBF,     // 扩展 A
             0x4E00...0x9FFF,     // 基本区
             0xF900...0xFAFF,     // 兼容汉字
             0xFE30...0xFE4F,     // 竖排兼容标点
             0xFF01...0xFF9F,     // 全角 ASCII、半角 CJK 标点、半角片假名（不含之后的半角谚文）
             0xFFE0...0xFFE6,     // 全角符号
             0x20000...0x3FFFF:   // 扩展 B 及以后、兼容补充
            return true
        case 0x2014, 0x2018, 0x2019, 0x201C, 0x201D, 0x2026:  // — ‘ ’ “ ” …
            return true
        default:
            return false
        }
    }
}

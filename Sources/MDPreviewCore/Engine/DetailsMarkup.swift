import Foundation
import Markdown

/// 识别 `<details>` / `<summary>`（2.1.8，D-013）。
///
/// CommonMark 里 HTML 块到空行为止，所以常见写法会拆成好几个顶层节点：
/// `<details><summary>…</summary>` 一个 HTML 块，中间若干 Markdown 块，最后 `</details>` 一个 HTML 块。
enum DetailsMarkup {

    struct Opening {
        var isOpen: Bool
        /// `<summary>` 里的内容；没有 `<summary>` 时为 nil
        var summary: AttributedString?
        /// 同一个 HTML 块里 `</summary>` 之后（到 `</details>` 为止）的内容
        var remainder: String
        /// `</details>` 也在这个块里
        var closedInSameBlock: Bool
    }

    nonisolated(unsafe) private static let openPattern = /^\s*<details(\s[^<>]*)?>/.ignoresCase()
    nonisolated(unsafe) private static let summaryPattern = /^\s*<summary(?:\s[^<>]*)?>([\s\S]*?)<\/summary>/.ignoresCase()
    nonisolated(unsafe) private static let closePattern = /<\/details\s*>/.ignoresCase()

    static func opening(_ raw: String) -> Opening? {
        guard let open = raw.prefixMatch(of: openPattern) else { return nil }
        let attributes = HTMLSubset.parseAttributes(String(open.1 ?? ""))
        var rest = raw[open.range.upperBound...]
        var summary: AttributedString?
        if let s = rest.prefixMatch(of: summaryPattern) {
            let inner = String(s.1)
            switch HTMLSubset.convertBlock(inner, codeBackground: AttributedStringBuilder.applyCodeBackground) {
            case .paragraph(let a): summary = a
            case .hidden: summary = nil
            case .unsupported:
                summary = AttributedString(inner.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            rest = rest[s.range.upperBound...]
        }
        if let close = rest.firstMatch(of: closePattern) {
            // 结束标签之后还有别的内容时不成组，免得把它吞掉
            guard rest[close.range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return Opening(isOpen: attributes["open"] != nil, summary: summary,
                           remainder: String(rest[..<close.range.lowerBound]), closedInSameBlock: true)
        }
        return Opening(isOpen: attributes["open"] != nil, summary: summary, remainder: String(rest), closedInSameBlock: false)
    }

    /// 从 `start` 之后找对应的 `</details>`：只认整块就是 `</details>` 的 HTML 块，按嵌套层数配对
    static func closingIndex(in children: [any Markup], after start: Int) -> Int? {
        var depth = 1
        var i = start + 1
        while i < children.count {
            if let html = children[i] as? Markdown.HTMLBlock {
                let raw = html.rawHTML
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.wholeMatch(of: closePattern) != nil {
                    depth -= 1
                    if depth == 0 { return i }
                } else if let inner = opening(raw), !inner.closedInSameBlock {
                    depth += 1
                }
            }
            i += 1
        }
        return nil
    }
}

import Foundation

/// 上标 / 下标（`<sup>` / `<sub>`）：+1 上标，-1 下标。字号和基线偏移由渲染器定
enum MDScriptKey: AttributedStringKey {
    typealias Value = Int
    static let name = "MDPreview.script"
}

/// 段落对齐（`<p align="…">`）
enum MDAlignmentKey: AttributedStringKey {
    typealias Value = HTMLAlignment
    static let name = "MDPreview.alignment"
}

public enum HTMLAlignment: String, Hashable, Sendable {
    case left, center, right
}

/// 阅读区支持的 HTML 子集（2.1.8，D-013）。不用 WebView，也不用 `NSAttributedString(html:)`。
///
/// 认得的标签：注释（隐藏）、`<br>`、`<kbd>` / `<sub>` / `<sup>`、`<img src width alt>`、`<a href>`、
/// `<p align>`；`<details>` / `<summary>` 由解析器另外成组。其余标签按原样显示。
enum HTMLSubset {

    enum Tag: Equatable {
        case comment
        case lineBreak
        case image(InlineImage)
        case open(name: String, attributes: [String: String])
        case close(name: String)
    }

    /// 行内可用的成对标签
    static let inlineNames: Set<String> = ["a", "kbd", "sub", "sup"]
    /// HTML 块里还认 `<p>`
    static let blockNames: Set<String> = inlineNames.union(["p"])

    // MARK: 标签

    nonisolated(unsafe) private static let tagPattern =
        /^<(\/?)([A-Za-z][A-Za-z0-9]*)((?:\s+[^<>]*?)?)\s*(\/?)>$/
    nonisolated(unsafe) private static let attributePattern =
        /([A-Za-z_:][-A-Za-z0-9_:.]*)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+)))?/

    /// 解析一个标签。不在子集里（或不是合法标签）时返回 nil
    static func parseTag(_ raw: String, allowed: Set<String> = blockNames) -> Tag? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("<!--") && text.hasSuffix("-->") { return .comment }
        guard let match = text.wholeMatch(of: tagPattern) else { return nil }
        let isClose = !match.1.isEmpty
        let name = match.2.lowercased()
        let attributes = isClose ? [:] : parseAttributes(String(match.3))

        switch name {
        case "br":
            return isClose ? nil : .lineBreak
        case "img":
            guard !isClose else { return nil }
            let width = attributes["width"].flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            return .image(InlineImage(source: attributes["src"], alt: attributes["alt"] ?? "", width: width))
        default:
            guard allowed.contains(name) else { return nil }
            return isClose ? .close(name: name) : .open(name: name, attributes: attributes)
        }
    }

    static func parseAttributes(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for m in text.matches(of: attributePattern) {
            let value = m.2 ?? m.3 ?? m.4
            out[m.1.lowercased()] = value.map { decodeEntities(String($0)) } ?? ""
        }
        return out
    }

    /// 常见实体：`&amp; &lt; &gt; &quot; &#39; &apos; &nbsp;` 和数字实体
    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var out = ""
        var rest = Substring(text)
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            rest = rest[amp...]
            guard let semi = rest.firstIndex(of: ";"), rest.distance(from: rest.startIndex, to: semi) <= 10 else {
                out.append("&")
                rest = rest.dropFirst()
                continue
            }
            let entity = rest[rest.index(after: rest.startIndex)..<semi]
            let decoded: String?
            switch entity {
            case "amp": decoded = "&"
            case "lt": decoded = "<"
            case "gt": decoded = ">"
            case "quot": decoded = "\""
            case "apos", "#39": decoded = "'"
            case "nbsp": decoded = "\u{00A0}"
            default:
                if entity.hasPrefix("#x") || entity.hasPrefix("#X") {
                    decoded = UInt32(entity.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String($0) }
                } else if entity.hasPrefix("#") {
                    decoded = UInt32(entity.dropFirst()).flatMap(Unicode.Scalar.init).map { String($0) }
                } else {
                    decoded = nil
                }
            }
            if let decoded {
                out += decoded
                rest = rest[rest.index(after: semi)...]
            } else {
                out.append("&")
                rest = rest.dropFirst()
            }
        }
        out += rest
        return out
    }

    // MARK: 行内样式

    /// 打开着的成对标签，作用在之后追加的内容上
    struct StyleStack {
        private var open: [(name: String, attributes: [String: String])] = []

        mutating func push(_ name: String, _ attributes: [String: String]) {
            open.append((name, attributes))
        }

        /// 关掉最近一个同名标签；没有对应的开标签时什么也不做
        mutating func pop(_ name: String) {
            if let i = open.lastIndex(where: { $0.name == name }) { open.remove(at: i) }
        }

        var isEmpty: Bool { open.isEmpty }

        func apply(to piece: inout AttributedString) {
            for tag in open {
                switch tag.name {
                case "kbd":
                    piece.inlinePresentationIntent = (piece.inlinePresentationIntent ?? []).union(.code)
                case "sup":
                    piece[MDScriptKey.self] = 1
                case "sub":
                    piece[MDScriptKey.self] = -1
                case "a":
                    if let href = tag.attributes["href"], let url = URL(string: href) { piece.link = url }
                default:
                    break
                }
            }
        }
    }

    // MARK: HTML 块

    enum BlockResult: Equatable {
        /// 整块只有注释和空白：不显示
        case hidden
        /// 全部标签都在子集里：转成的段落文字
        case paragraph(AttributedString)
        /// 有子集外的标签：原样显示
        case unsupported
    }

    nonisolated(unsafe) private static let tokenPattern = /<!--[\s\S]*?-->|<[^<>]+>/

    /// 把一个 HTML 块转成段落文字。HTML 的空白规则：连续空白算一个空格，行首行尾的空白去掉
    static func convertBlock(_ raw: String, codeBackground: @escaping (inout AttributedString) -> Void = { _ in }) -> BlockResult {
        var out = AttributedString()
        var styles = StyleStack()
        var alignment: HTMLAlignment?
        var paragraphOpen = false

        func appendText(_ text: String) {
            var collapsed = decodeEntities(text).replacing(/\s+/, with: " ")
            let atLineStart = out.characters.isEmpty || out.characters.last == "\n"
            if atLineStart { collapsed = String(collapsed.drop(while: { $0 == " " })) }
            if out.characters.last == " " { collapsed = String(collapsed.drop(while: { $0 == " " })) }
            guard !collapsed.isEmpty else { return }
            var piece = AttributedString(collapsed)
            styles.apply(to: &piece)
            if piece.inlinePresentationIntent?.contains(.code) == true { codeBackground(&piece) }
            out.append(piece)
        }

        func newline() {
            while out.characters.last == " " { out.removeSubrange(out.index(beforeCharacter: out.endIndex)...) }
            if !out.characters.isEmpty && out.characters.last != "\n" { out.append(AttributedString("\n")) }
        }

        var cursor = raw.startIndex
        for match in raw.matches(of: tokenPattern) {
            if match.range.lowerBound > cursor { appendText(String(raw[cursor..<match.range.lowerBound])) }
            cursor = match.range.upperBound
            guard let tag = parseTag(String(match.output)) else { return .unsupported }
            switch tag {
            case .comment:
                continue
            case .lineBreak:
                while out.characters.last == " " { out.removeSubrange(out.index(beforeCharacter: out.endIndex)...) }
                out.append(AttributedString("\n"))
            case .image(let image):
                var piece = AttributedString.inlineImage(image)
                styles.apply(to: &piece)
                out.append(piece)
            case .open(let name, let attributes):
                if name == "p" {
                    if paragraphOpen || !out.characters.isEmpty { newline() }
                    paragraphOpen = true
                    if alignment == nil {
                        alignment = attributes["align"].flatMap { HTMLAlignment(rawValue: $0.lowercased()) } ?? .left
                    }
                } else {
                    styles.push(name, attributes)
                }
            case .close(let name):
                if name == "p" {
                    paragraphOpen = false
                    newline()
                } else {
                    styles.pop(name)
                }
            }
        }
        if cursor < raw.endIndex { appendText(String(raw[cursor...])) }

        // 去掉首尾空白和换行
        while let last = out.characters.last, last == " " || last == "\n" {
            out.removeSubrange(out.index(beforeCharacter: out.endIndex)...)
        }
        guard !out.characters.isEmpty else { return .hidden }
        if let alignment, alignment != .left {
            out[MDAlignmentKey.self] = alignment
        }
        return .paragraph(out)
    }
}

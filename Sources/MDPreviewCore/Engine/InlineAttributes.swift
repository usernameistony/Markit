import Foundation

/// 段落里的一张图片（2.1.7）。解析结果里用一个 U+FFFC 字符占位，渲染器换成 `NSTextAttachment`
public struct InlineImage: Hashable, Sendable {
    public var source: String?
    public var alt: String
    /// 指定宽度（点）；nil 时用图片原始大小，超过版心宽度时等比缩小
    public var width: Double?

    public init(source: String?, alt: String, width: Double? = nil) {
        self.source = source
        self.alt = alt
        self.width = width
    }

    /// 指向本地文件（相对路径、绝对路径或 file://）
    var isLocal: Bool {
        guard let source, !source.isEmpty else { return false }
        let scheme = URL(string: source)?.scheme?.lowercased()
        return scheme == nil || scheme == "file"
    }
}

/// 语义 AttributedString 上的自定义属性（解析器写、`ReaderRenderer` 读）
enum MDInlineImageKey: AttributedStringKey {
    typealias Value = InlineImage
    static let name = "MDPreview.inlineImage"
}

extension AttributedString {
    /// 占位字符
    static let imagePlaceholderCharacter: Character = "\u{FFFC}"

    static func inlineImage(_ image: InlineImage) -> AttributedString {
        var s = AttributedString(String(imagePlaceholderCharacter))
        s[MDInlineImageKey.self] = image
        return s
    }

    var inlineImages: [InlineImage] {
        runs.compactMap { $0[MDInlineImageKey.self] }
    }

    /// 纯文字：图片换成它的 alt 文字（大纲标题等用）
    var plainTextReplacingImages: String {
        var out = ""
        for run in runs {
            if let image = run[MDInlineImageKey.self] {
                out += image.alt
            } else {
                out += String(self[run.range].characters)
            }
        }
        return out
    }
}

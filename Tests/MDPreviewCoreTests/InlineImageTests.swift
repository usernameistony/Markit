import Testing
import AppKit
@testable import MDPreviewCore

@Suite("行内图片（2.1.7，D-014）")
@MainActor
struct InlineImageTests {

    /// 临时目录里放一张 200×100 的 PNG
    static let imageDir: URL = {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MDPInlineImageTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 200, pixelsHigh: 100, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("pic.png"))
        return dir
    }()

    final class FakeProvider: ReaderImageProvider {
        var images: [URL: NSImage] = [:]
        var failed: Set<URL> = []
        func image(for url: URL) -> NSImage? { images[url] }
        func hasFailed(_ url: URL) -> Bool { failed.contains(url) }
    }

    private func paragraph(_ md: String) -> AttributedString? {
        for block in MarkdownASTParser.parse(markdown: md).blocks {
            if case .paragraph(_, let a) = block { return a }
        }
        return nil
    }

    private func attachments(in text: NSAttributedString) -> [(Int, FittingImageAttachment)] {
        var found: [(Int, FittingImageAttachment)] = []
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { v, r, _ in
            if let a = v as? FittingImageAttachment { found.append((r.location, a)) }
        }
        return found
    }

    // MARK: 解析

    @Test("段落里的图片：占位字符 + source / alt")
    func parseInline() throws {
        let a = try #require(paragraph("前 ![小图](pic.png) 后"))
        #expect(a.inlineImages == [InlineImage(source: "pic.png", alt: "小图")])
        #expect(String(a.characters) == "前 \u{FFFC} 后")
    }

    @Test("一段多张图按段落处理；只有一张图的段落仍是图片块")
    func multipleAndSingle() throws {
        let a = try #require(paragraph("![a](1.png) ![b](2.png)"))
        #expect(a.inlineImages.map(\.source) == ["1.png", "2.png"])
        let blocks = MarkdownASTParser.parse(markdown: "![only](1.png)\n").blocks
        guard case .image(_, let source, let alt)? = blocks.first else { Issue.record("应为图片块"); return }
        #expect(source == "1.png" && alt == "only")
    }

    @Test("带链接的图片（徽章）保留外层链接")
    func linkedImage() throws {
        let a = try #require(paragraph("[![build](https://img.example/b.svg)](https://ci.example) 文字"))
        let run = try #require(a.runs.first { $0[MDInlineImageKey.self] != nil })
        #expect(run.link == URL(string: "https://ci.example"))
    }

    @Test("标题里的图片：大纲用 alt 文字")
    func headingTitle() {
        let doc = MarkdownASTParser.parse(markdown: "# ![logo](l.png) 项目\n")
        #expect(doc.tocItems.first?.title == "logo 项目")
    }

    @Test("含行内图片的块算 containsImage；本地图片算 containsLocalImage")
    func containsImage() {
        func block(_ md: String) -> MarkdownBlock { MarkdownASTParser.parse(markdown: md).blocks[0] }
        #expect(block("文字 ![a](https://x.example/a.png)").containsImage)
        #expect(!block("文字 ![a](https://x.example/a.png)").containsLocalImage)
        #expect(block("文字 ![a](a.png)").containsLocalImage)
        #expect(block("- 列表 ![a](a.png)").containsImage)
        #expect(block("> 引用 ![a](a.png)").containsLocalImage)
        #expect(block("| A |\n| - |\n| ![a](a.png) |").containsImage)
        #expect(!block("纯文字").containsImage)
    }

    // MARK: 渲染

    @Test("渲染成附件：底边在基线上，宽度不超过行宽，alt 作为无障碍描述")
    func renderAttachment() throws {
        let parsed = MarkdownASTParser.parse(markdown: "前 ![小图](pic.png) 后")
        let doc = ReaderRenderer(style: .default, baseURL: Self.imageDir).render(parsed.blocks)
        let found = attachments(in: doc.text)
        try #require(found.count == 1)
        let attachment = found[0].1
        #expect(attachment.image?.accessibilityDescription == "小图")
        #expect(doc.text.attribute(.toolTip, at: found[0].0, effectiveRange: nil) as? String == "小图")

        let wide = attachment.attachmentBounds(for: nil, proposedLineFragment: NSRect(x: 0, y: 0, width: 800, height: 20),
                                               glyphPosition: .zero, characterIndex: 0)
        #expect(wide == NSRect(x: 0, y: 0, width: 200, height: 100))
        let narrow = attachment.attachmentBounds(for: nil, proposedLineFragment: NSRect(x: 0, y: 0, width: 104, height: 20),
                                                 glyphPosition: .zero, characterIndex: 0)
        #expect(narrow == NSRect(x: 0, y: 0, width: 100, height: 50))
    }

    @Test("同一段里两张图都渲染成附件")
    func twoInOneParagraph() {
        let parsed = MarkdownASTParser.parse(markdown: "![a](pic.png) 和 ![b](pic.png)")
        let doc = ReaderRenderer(style: .default, baseURL: Self.imageDir).render(parsed.blocks)
        #expect(attachments(in: doc.text).count == 2)
    }

    @Test("取不到图时显示占位文字（含 alt）")
    func failure() {
        let parsed = MarkdownASTParser.parse(markdown: "前 ![丢失](missing.png) 后")
        let doc = ReaderRenderer(style: .default, baseURL: Self.imageDir).render(parsed.blocks)
        #expect(attachments(in: doc.text).isEmpty)
        #expect(doc.text.string.contains("丢失"))
        #expect(!doc.text.string.contains("\u{FFFC}"))
    }

    @Test("远程图片加载完只重渲染含图的块")
    func remoteRerender() throws {
        let url = try #require(URL(string: "https://img.example/r.png"))
        let provider = FakeProvider()
        let renderer = ReaderRenderer(style: .default, imageProvider: provider)
        let blocks = MarkdownASTParser.parse(markdown: "# 标题\n\n文字 ![远程](https://img.example/r.png) 文字\n\n另一段\n").blocks
        let storage = NSTextStorage()
        let pieces = ReaderPieces()
        pieces.update(to: blocks, renderer: renderer, storage: storage)
        #expect(attachments(in: storage).isEmpty)

        provider.images[url] = NSImage(contentsOf: Self.imageDir.appendingPathComponent("pic.png"))
        #expect(pieces.rerender(where: \.containsImage, renderer: renderer, storage: storage) == 1)
        #expect(attachments(in: storage).count == 1)
        // 和整篇渲染一致
        #expect(storage.string == renderer.render(blocks).text.string)
    }
}

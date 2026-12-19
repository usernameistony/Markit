import Testing
import AppKit
@testable import MDPreviewCore

@Suite("点图片看大图（2.1.10，D-016）")
@MainActor
struct ImageLightboxTests {

    private func reader(_ md: String) -> ReaderTextView {
        let parsed = MarkdownASTParser.parse(markdown: md)
        var renderer = ReaderRenderer(style: .default, baseURL: InlineImageTests.imageDir)
        renderer.interactiveImages = true
        let tv = ReaderTextView.make()
        tv.frame = NSRect(x: 0, y: 0, width: 800, height: 100)
        tv.pieces.update(to: parsed.blocks, renderer: renderer, storage: tv.textStorage!)
        tv.layoutManager!.ensureLayout(for: tv.textContainer!)
        tv.sizeToFit()
        return tv
    }

    private func imagePoints(_ tv: ReaderTextView) -> [NSPoint] {
        let storage = tv.textStorage!
        var points: [NSPoint] = []
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { v, r, _ in
            guard v is FittingImageAttachment else { return }
            let glyphs = tv.layoutManager!.glyphRange(forCharacterRange: r, actualCharacterRange: nil)
            var rect = tv.layoutManager!.boundingRect(forGlyphRange: glyphs, in: tv.textContainer!)
            rect.origin.x += tv.textContainerOrigin.x
            rect.origin.y += tv.textContainerOrigin.y
            points.append(NSPoint(x: rect.midX, y: rect.midY))
        }
        return points
    }

    @Test("点块级图片、段落里的图片都能命中，返回原图和 alt")
    func hitTest() throws {
        let tv = reader("![块级](pic.png)\n\n文字 ![行内](pic.png) 文字\n")
        let points = imagePoints(tv)
        try #require(points.count == 2)
        let block = try #require(tv.zoomableImage(at: points[0]))
        #expect(block.1 == "块级")
        #expect(block.0.size == NSSize(width: 200, height: 100))
        #expect(try #require(tv.zoomableImage(at: points[1])).1 == "行内")
        // 点在文字上不触发
        let textLoc = (tv.string as NSString).range(of: "文字").location
        let textRect = try #require(tv.rect(forCharacterAt: textLoc))
        #expect(tv.zoomableImage(at: NSPoint(x: textRect.midX, y: textRect.midY)) == nil)
    }

    @Test("链接里的图片（徽章）点了走链接，不看大图")
    func linkedImage() throws {
        let tv = reader("[![徽章](pic.png)](https://example.com) 文字\n")
        let point = try #require(imagePoints(tv).first)
        #expect(tv.zoomableImage(at: point) == nil)
    }

    @Test("只有 App 的阅读区给图片加手形光标")
    func cursorOnlyWhenInteractive() {
        let parsed = MarkdownASTParser.parse(markdown: "![a](pic.png)\n\n文字 ![b](pic.png)\n")
        func cursors(_ interactive: Bool) -> Int {
            var renderer = ReaderRenderer(style: .default, baseURL: InlineImageTests.imageDir)
            renderer.interactiveImages = interactive
            let text = renderer.render(parsed.blocks).text
            var n = 0
            text.enumerateAttribute(.cursor, in: NSRange(location: 0, length: text.length)) { v, _, _ in if v != nil { n += 1 } }
            return n
        }
        #expect(cursors(true) == 2)
        #expect(cursors(false) == 0)
    }

    @Test("默认倍率：放得下按实际大小，放不下缩到适合大小，不放大")
    func fitMagnification() {
        let viewport = NSSize(width: 848, height: 648)
        #expect(LightboxScrollView.fitMagnification(image: NSSize(width: 64, height: 64), viewport: viewport) == 1)
        #expect(LightboxScrollView.fitMagnification(image: NSSize(width: 1600, height: 300), viewport: viewport) == 0.5)
        #expect(LightboxScrollView.fitMagnification(image: NSSize(width: 400, height: 1200), viewport: viewport) == 0.5)
    }

    @Test("浮层：按适合大小打开，Esc / 空格关闭，+ 放大，0 回到适合大小")
    func lightboxKeys() throws {
        let image = try #require(NSImage(contentsOf: InlineImageTests.imageDir.appendingPathComponent("pic.png")))
        let big = NSImage(size: NSSize(width: 1600, height: 800))
        big.addRepresentations(image.representations)
        let view = ZoomableImageView(image: big, alt: "", onClose: {})
        let scrollView = LightboxScrollView()
        scrollView.contentView = CenteringClipView()
        scrollView.allowsMagnification = true
        scrollView.maxMagnification = 8
        scrollView.documentView = NSImageView()
        scrollView.frame = NSRect(x: 0, y: 0, width: 848, height: 648)
        scrollView.show(view.image)
        scrollView.layoutSubtreeIfNeeded()
        #expect(abs(scrollView.magnification - 0.5) < 0.001)

        var closed = 0
        scrollView.onClose = { closed += 1 }
        func key(_ s: String) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                             context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: 0)!
        }
        scrollView.keyDown(with: key("+"))
        #expect(scrollView.magnification > 0.6)
        scrollView.keyDown(with: key("0"))
        #expect(abs(scrollView.magnification - 0.5) < 0.001)
        scrollView.keyDown(with: key("\u{1B}"))
        scrollView.keyDown(with: key(" "))
        #expect(closed == 2)
    }
}

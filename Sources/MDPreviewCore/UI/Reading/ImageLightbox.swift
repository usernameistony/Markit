import SwiftUI
import AppKit

/// 阅读区里正在放大查看的图片（2.1.10，D-016）
struct ZoomedImage: Identifiable {
    let id = UUID()
    let image: NSImage
    let alt: String
}

/// 盖在阅读区上的看大图浮层：几乎不透明的深色底（底下的正文透出来会显得发糊），
/// 大图默认按屏幕像素 1:1 显示，放不下时缩到适合大小；小图按它在正文里的大小。
/// 可以双指缩放、`+` / `-` 键缩放、`0` 键回到适合大小；`Esc`、空格、点图片外的空白或右上角按钮关闭
struct ImageLightbox: View {
    let zoomed: ZoomedImage
    let onClose: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.opacity(0.95)
                .ignoresSafeArea()
            VStack(spacing: 8) {
                ZoomableImageView(image: zoomed.image, alt: zoomed.alt, onClose: onClose)
                if !zoomed.alt.isEmpty {
                    Text(zoomed.alt)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(2)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 12)
                        .accessibilityHidden(true)  // 图片本身已经用 alt 做标签
                }
            }
            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 22))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .white.opacity(0.25))
            }
            .buttonStyle(.plain)
            .padding(14)
            .help(L.dismiss)
            .accessibilityLabel(L.dismiss)
        }
    }
}

/// `NSScrollView` + `NSImageView`：系统自带的双指缩放、拖动、惯性
struct ZoomableImageView: NSViewRepresentable {
    let image: NSImage
    let alt: String
    let onClose: () -> Void

    func makeNSView(context: Context) -> LightboxScrollView {
        let scrollView = LightboxScrollView()
        scrollView.contentView = CenteringClipView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.allowsMagnification = true
        scrollView.minMagnification = 0.05
        scrollView.maxMagnification = 8

        let imageView = NSImageView()
        imageView.imageScaling = .scaleAxesIndependently
        imageView.setAccessibilityLabel(alt.isEmpty ? nil : alt)
        scrollView.documentView = imageView
        scrollView.show(image)
        scrollView.onClose = onClose
        return scrollView
    }

    func updateNSView(_ scrollView: LightboxScrollView, context: Context) {
        scrollView.onClose = onClose
        if (scrollView.documentView as? NSImageView)?.image !== image { scrollView.show(image) }
    }
}

final class LightboxScrollView: NSScrollView {
    var onClose: (() -> Void)?
    private var needsFit = true

    static let padding: CGFloat = 24
    /// 小图至少按这个边长（点）显示；更小的图按 1 像素 = 1 点（和正文里一样）
    static let smallImageSide: CGFloat = 400
    /// 测试用：没有窗口时的屏幕缩放比例
    var backingScaleOverride: CGFloat?

    func show(_ image: NSImage) {
        guard let imageView = documentView as? NSImageView else { return }
        imageView.image = image
        imageView.frame = NSRect(origin: .zero, size: image.size)
        needsFit = true
        needsLayout = true
    }

    /// 默认倍率（相对于图片的点尺寸）。
    ///
    /// `pixelScale` 是按屏幕像素 1:1 显示时的倍率：72 dpi 的图在 Retina 屏上是 0.5。
    /// 按 1 像素 = 1 点显示时，Retina 屏会把每个像素放大成 2×2，看起来发软。所以：
    /// 1. 放不下时缩到适合大小；
    /// 2. 否则按屏幕像素 1:1；
    /// 3. 但不让图小于 `smallImageSide`，也不超过 1 像素 = 1 点（小图不放大，放大会糊）。
    static func fitMagnification(image: NSSize, viewport: NSSize, pixelScale: CGFloat? = nil) -> CGFloat {
        guard image.width > 0, image.height > 0 else { return 1 }
        let w = max(1, viewport.width - padding * 2), h = max(1, viewport.height - padding * 2)
        let fit = min(w / image.width, h / image.height)
        let crisp = pixelScale ?? 1
        let floor = smallImageSide / max(image.width, image.height)
        return min(fit, max(crisp, floor), 1)
    }

    /// 图片最大的位图表示有多少像素；矢量图（PDF、SVG）返回 nil
    static func pixelSize(of image: NSImage) -> NSSize? {
        let best = image.representations.max { $0.pixelsWide < $1.pixelsWide }
        guard let best, best.pixelsWide > 0, best.pixelsHigh > 0 else { return nil }
        return NSSize(width: best.pixelsWide, height: best.pixelsHigh)
    }

    func fitToWindow() {
        guard let imageView = documentView as? NSImageView, let image = imageView.image, bounds.width > 0 else { return }
        let backing = backingScaleOverride ?? window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let pixelScale = Self.pixelSize(of: image).map { $0.width / backing / max(1, image.size.width) }
        magnification = Self.fitMagnification(image: image.size, viewport: bounds.size, pixelScale: pixelScale)
    }

    override func layout() {
        super.layout()
        if needsFit, bounds.width > 0 {
            needsFit = false
            fitToWindow()
        }
    }

    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // 接过焦点，Esc / 空格 / +- 键才会到这里
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            window.makeFirstResponder(self)
        }
    }

    override func keyDown(with event: NSEvent) {
        switch event.charactersIgnoringModifiers {
        case "\u{1B}", " ":
            onClose?()
        case "+", "=":
            setMagnification(min(maxMagnification, magnification * 1.25), centeredAt: visibleCenter)
        case "-", "_":
            setMagnification(max(minMagnification, magnification / 1.25), centeredAt: visibleCenter)
        case "0":
            fitToWindow()
        default:
            super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        onClose?()
    }

    private var visibleCenter: NSPoint {
        let r = contentView.bounds
        return NSPoint(x: r.midX, y: r.midY)
    }
}

/// 图片比视口小时居中；点在图片外的空白处关闭浮层
final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let doc = documentView else { return rect }
        if rect.width > doc.frame.width { rect.origin.x = (doc.frame.width - rect.width) / 2 }
        if rect.height > doc.frame.height { rect.origin.y = (doc.frame.height - rect.height) / 2 }
        return rect
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let doc = documentView, !doc.frame.contains(point) {
            (enclosingScrollView as? LightboxScrollView)?.onClose?()
            return
        }
        super.mouseDown(with: event)
    }
}

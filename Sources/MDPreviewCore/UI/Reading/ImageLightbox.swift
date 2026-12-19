import SwiftUI
import AppKit

/// 阅读区里正在放大查看的图片（2.1.10，D-016）
struct ZoomedImage: Identifiable {
    let id = UUID()
    let image: NSImage
    let alt: String
}

/// 盖在阅读区上的看大图浮层：深色底，图片默认按实际大小显示，放不下时缩到适合大小。
/// 可以双指缩放、`+` / `-` 键缩放、`0` 键回到适合大小；`Esc`、空格、点图片外的空白或右上角按钮关闭
struct ImageLightbox: View {
    let zoomed: ZoomedImage
    let onClose: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.opacity(0.82)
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

    func show(_ image: NSImage) {
        guard let imageView = documentView as? NSImageView else { return }
        imageView.image = image
        imageView.frame = NSRect(origin: .zero, size: image.size)
        needsFit = true
        needsLayout = true
    }

    /// 默认倍率：实际大小，放不下时缩到适合大小（不放大，小图放大会糊）
    static func fitMagnification(image: NSSize, viewport: NSSize) -> CGFloat {
        guard image.width > 0, image.height > 0 else { return 1 }
        let w = max(1, viewport.width - padding * 2), h = max(1, viewport.height - padding * 2)
        return min(1, w / image.width, h / image.height)
    }

    func fitToWindow() {
        guard let size = documentView?.frame.size, bounds.width > 0 else { return }
        magnification = Self.fitMagnification(image: size, viewport: bounds.size)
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

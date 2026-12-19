import SwiftUI
import AppKit

/// 阅读视图：整篇文档渲染成一个只读 `NSTextView`，
/// 可跨段落 / 跨列表连续选择，支持 ⌘F 查找、查词、链接点击、任务勾选回写、TOC 跳转与滚动联动。
public struct NativeReaderView: View {
    public let parsedDoc: ParsedDocument
    @Binding public var targetScrollId: String?
    @Binding public var activeHeadingId: String?
    public var baseURL: URL?
    public var onToggleTask: @Sendable (Int, Bool) -> Void
    /// 分屏时的同步滚动（2.1.5）；单栏时为 nil
    var scrollSync: ScrollSyncController?

    @AppStorage(PrefKey.fontSize) private var fontSize = Double(ReaderStyle.default.fontSize)
    @AppStorage(PrefKey.lineHeight) private var lineHeight = Double(ReaderStyle.default.lineHeight)
    @AppStorage(PrefKey.contentWidth) private var contentWidth = Double(ReaderStyle.default.contentWidth)
    @AppStorage(PrefKey.fontFamily) private var fontFamily = ReaderStyle.default.fontFamily.rawValue
    /// 正在看大图的图片（2.1.10）
    @State private var zoomed: ZoomedImage?

    public init(
        parsedDoc: ParsedDocument,
        targetScrollId: Binding<String?>,
        activeHeadingId: Binding<String?> = .constant(nil),
        baseURL: URL? = nil,
        onToggleTask: @escaping @Sendable (Int, Bool) -> Void = { _, _ in }
    ) {
        self.parsedDoc = parsedDoc
        self._targetScrollId = targetScrollId
        self._activeHeadingId = activeHeadingId
        self.baseURL = baseURL
        self.onToggleTask = onToggleTask
    }

    private var style: ReaderStyle {
        ReaderStyle(fontSize: fontSize, lineHeight: lineHeight, contentWidth: contentWidth,
                    fontFamily: ReaderFontFamily(rawValue: fontFamily) ?? .system)
    }

    public var body: some View {
        ReaderTextRepresentable(
            blocks: parsedDoc.blocks,
            blockLines: parsedDoc.blockLines,
            scrollSync: scrollSync,
            style: style,
            baseURL: baseURL,
            targetScrollId: $targetScrollId,
            activeHeadingId: $activeHeadingId,
            onToggleTask: onToggleTask,
            onShowImage: { [$zoomed] image, alt in
                Self.animate { $zoomed.wrappedValue = ZoomedImage(image: image, alt: alt) }
            }
        )
        .overlay {
            if parsedDoc.blocks.isEmpty { emptyState }
        }
        .overlay {
            if let zoomed {
                ImageLightbox(zoomed: zoomed) { Self.animate { self.zoomed = nil } }
                    .transition(.opacity)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    /// 「减少动态效果」时不做淡入淡出
    private static func animate(_ change: () -> Void) {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            change()
        } else {
            withAnimation(.easeOut(duration: 0.15), change)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 36))
                .foregroundColor(.secondary.opacity(0.6))
                .accessibilityHidden(true)
            Text(L.emptyDocument).font(.system(size: 14)).foregroundColor(.secondary)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - NSViewRepresentable

struct ReaderTextRepresentable: NSViewRepresentable {
    let blocks: [MarkdownBlock]
    var blockLines: [SourceLineRange] = []
    var scrollSync: ScrollSyncController? = nil
    let style: ReaderStyle
    let baseURL: URL?
    @Binding var targetScrollId: String?
    @Binding var activeHeadingId: String?
    let onToggleTask: @Sendable (Int, Bool) -> Void
    /// 点了图片：看大图（2.1.10）
    var onShowImage: ((NSImage, String) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = ReaderTextView.make()
        let scrollView = NSScrollView()
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor
        textView.autoresizingMask = [.width]
        textView.frame = NSRect(origin: .zero, size: scrollView.contentSize)

        let c = context.coordinator
        c.textView = textView
        c.scrollView = scrollView
        textView.delegate = c
        textView.onToggleTask = { line, checked in c.parent?.onToggleTask(line, checked) }
        textView.onPlainClick = { [weak c] point in c?.plainClick(at: point) }
        textView.onToggleDetails = { [weak c] key in c?.toggleDetails(key) }
        textView.onShowImage = { [weak c] image, alt in c?.parent?.onShowImage?(image, alt) }

        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(c, selector: #selector(Coordinator.boundsChanged(_:)),
                                               name: NSView.boundsDidChangeNotification,
                                               object: scrollView.contentView)
        NotificationCenter.default.addObserver(c, selector: #selector(Coordinator.reloadImages(_:)),
                                               name: RemoteImageCache.didLoad, object: nil)
        // 沙盒里新授权了文件夹：本地图片可能能读了
        NotificationCenter.default.addObserver(c, selector: #selector(Coordinator.reloadImages(_:)),
                                               name: FolderAccess.didChange, object: nil)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let c = context.coordinator
        c.parent = self
        if let scrollSync, scrollSync.reader !== c { scrollSync.reader = c }
        let linesChanged = c.blockLines != blockLines
        c.blockLines = blockLines
        let rendered = c.renderIfNeeded(blocks: blocks, style: style, baseURL: baseURL)
        if rendered || linesChanged { scrollSync?.readerDidUpdate() }

        if let target = targetScrollId {
            c.scroll(toHeading: target, animated: true)
            // 复位，让同一个大纲项可以再次点击
            DispatchQueue.main.async { self.targetScrollId = nil }
        }
    }

    static func dismantleNSView(_ nsView: NSScrollView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
    }

    // MARK: Coordinator

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ReaderTextRepresentable?
        weak var textView: ReaderTextView?
        weak var scrollView: NSScrollView?

        private var lastStyle: ReaderStyle?
        private var lastBaseURL: URL?
        private var headings: [(id: String, location: Int)] { textView?.pieces.headings ?? [] }
        private var lastReportedHeading: String?
        /// 与 `textView.pieces.blocks` 对应的源码行范围
        var blockLines: [SourceLineRange] = []
        /// 用户点过的 `<details>`：这些 key 的展开状态与源码相反（2.1.8）
        private(set) var flippedDetails: Set<String> = []
        private var lastBlocks: [MarkdownBlock] = []

        func toggleDetails(_ key: String) {
            flippedDetails.formSymmetricDifference([key])
            guard let style = lastStyle else { return }
            renderIfNeeded(blocks: lastBlocks, style: style, baseURL: lastBaseURL)
        }

        /// 返回这次是否真的更新了文本
        @discardableResult
        func renderIfNeeded(blocks: [MarkdownBlock], style: ReaderStyle, baseURL: URL?, force: Bool = false) -> Bool {
            guard let textView, let storage = textView.textStorage else { return false }
            lastBlocks = blocks
            let blocks = flippedDetails.isEmpty ? blocks : blocks.map { $0.applyingDetailsToggles(flippedDetails) }
            let styleChanged = lastStyle != style
            let rerenderAll = force || styleChanged || lastBaseURL != baseURL
            if !rerenderAll, textView.pieces.blocks == blocks { return false }
            lastStyle = style
            lastBaseURL = baseURL

            // 保持滚动位置：内容更新时视口顶部停在原处
            let origin = scrollView?.contentView.bounds.origin ?? .zero
            let selection = textView.selectedRanges
            textView.contentWidth = style.contentWidth
            var renderer = ReaderRenderer(style: style, baseURL: baseURL, imageProvider: RemoteImageCache.shared)
            renderer.interactiveImages = true
            textView.pieces.update(to: blocks, renderer: renderer, storage: storage, force: rerenderAll)
            if styleChanged { textView.updateInsets() }
            let length = textView.string.utf16.count
            let clamped = selection.compactMap { v -> NSValue? in
                let r = v.rangeValue
                guard r.location <= length else { return nil }
                return NSValue(range: NSRange(location: r.location, length: min(r.length, length - r.location)))
            }
            textView.selectedRanges = clamped.isEmpty ? [NSValue(range: NSRange(location: 0, length: 0))] : clamped
            if let scrollView, let lm = textView.layoutManager, let tc = textView.textContainer {
                // 只排到原视口底部，够恢复滚动位置即可；其余部分交给后台布局
                let needed = NSRect(x: 0, y: 0, width: tc.size.width,
                                    height: origin.y + scrollView.contentView.bounds.height)
                lm.ensureLayout(forBoundingRect: needed, in: tc)
                scrollView.contentView.scroll(to: origin)
                scrollView.reflectScrolledClipView(scrollView.contentView)
            }
            reportActiveHeading()
            return true
        }

        // MARK: TOC 跳转

        func scroll(toHeading id: String, animated: Bool) {
            guard let textView, let scrollView,
                  let location = headings.first(where: { $0.id == id })?.location,
                  let rect = textView.rect(forCharacterAt: location) else { return }
            let clip = scrollView.contentView
            let maxY = max(0, textView.frame.height - clip.bounds.height)
            let target = NSPoint(x: 0, y: min(max(0, rect.minY - 12), maxY))
            if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.25
                    clip.animator().setBoundsOrigin(target)
                } completionHandler: { [weak self] in
                    MainActor.assumeIsolated { self?.parent?.scrollSync?.readerDidJump() }
                }
            } else {
                clip.scroll(to: target)
                parent?.scrollSync?.readerDidJump()
            }
            scrollView.reflectScrolledClipView(clip)
        }

        // MARK: 滚动联动

        @objc func boundsChanged(_ note: Notification) {
            reportActiveHeading()
            parent?.scrollSync?.paneDidScroll(.reader)
        }

        // MARK: 同步滚动（2.1.5）

        /// 点了正文（没有选中文字、不是链接）：让编辑区跳到对应行
        func plainClick(at point: NSPoint) {
            guard let scrollSync = parent?.scrollSync, let scrollView,
                  let line = syncLine(atY: point.y) else { return }
            scrollSync.readerClicked(line: line, offset: point.y - scrollView.syncTop)
        }

        /// 字符所在行的顶端；超出文本时取文末
        private func syncY(forCharacter location: Int) -> CGFloat? {
            guard let textView, let storage = textView.textStorage else { return nil }
            if location >= storage.length {
                guard let lm = textView.layoutManager, let tc = textView.textContainer else { return nil }
                lm.ensureLayout(for: tc)
                return lm.usedRect(for: tc).maxY + textView.textContainerOrigin.y
            }
            return textView.rect(forCharacterAt: location)?.minY
        }

        /// 第 i 块在阅读区的顶端和底端（底端 = 下一块的顶端）
        private func syncBounds(ofBlock index: Int) -> (top: CGFloat, bottom: CGFloat)? {
            guard let starts = textView?.pieces.blockStarts, index + 1 < starts.count,
                  let top = syncY(forCharacter: starts[index]) else { return nil }
            if starts[index + 1] == starts[index] { return (top, top) }
            guard let bottom = syncY(forCharacter: starts[index + 1]) else { return nil }
            return (top, max(top, bottom))
        }

        private var syncReady: Bool {
            guard let textView else { return false }
            return !blockLines.isEmpty && blockLines.count == textView.pieces.blocks.count
        }

        private func reportActiveHeading() {
            guard let textView, let scrollView, !headings.isEmpty else { return }
            let visible = scrollView.contentView.bounds
            // 视口顶部往下 ~80pt 处的字符之前的最后一个标题即当前章节
            let probe = NSPoint(x: textView.textContainerOrigin.x + 1, y: visible.minY + 80)
            let index = textView.characterIndexForInsertion(at: probe)
            var current = headings.first?.id
            for h in headings where h.location <= index { current = h.id }
            guard current != lastReportedHeading else { return }
            lastReportedHeading = current
            // 推到下一轮 runloop，避免在 SwiftUI 视图更新中改状态
            DispatchQueue.main.async { [weak self] in
                guard let self, self.parent?.activeHeadingId != current else { return }
                self.parent?.activeHeadingId = current
            }
        }

        @objc func reloadImages(_ note: Notification) {
            guard let textView, let storage = textView.textStorage, let style = lastStyle else { return }
            let origin = scrollView?.contentView.bounds.origin ?? .zero
            var renderer = ReaderRenderer(style: style, baseURL: lastBaseURL, imageProvider: RemoteImageCache.shared)
            renderer.interactiveImages = true
            guard textView.pieces.rerender(where: \.containsImage, renderer: renderer, storage: storage) > 0 else { return }
            if let scrollView {
                scrollView.contentView.scroll(to: origin)
                scrollView.reflectScrolledClipView(scrollView.contentView)
            }
        }

        // MARK: 链接

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            let url: URL?
            if let u = link as? URL { url = u } else if let s = link as? String { url = URL(string: s) } else { url = nil }
            guard let url else { return false }

            // 页内锚点 #heading
            if url.scheme == nil, let fragment = url.fragment, url.path.isEmpty {
                if let id = headingID(forAnchor: fragment) {
                    scroll(toHeading: id, animated: true)
                }
                return true
            }
            // 相对路径 → 基于文档目录解析
            var resolved = url
            if url.scheme == nil {
                guard let base = parent?.baseURL else { return false }
                let path = url.path.removingPercentEncoding ?? url.path
                resolved = URL(fileURLWithPath: path, relativeTo: base).standardizedFileURL
            }
            let directory = resolved.deletingLastPathComponent()
            if resolved.isFileURL, FolderAccess.shared.needsAccess(to: directory) {
                FolderAccess.shared.requestAccess(to: directory, from: textView.window) { granted in
                    if granted { Self.open(resolved) }
                }
            } else {
                Self.open(resolved)
            }
            return true
        }

        private static func open(_ url: URL) {
            if url.isFileURL, ["md", "markdown", "mdown", "mkd", "mkdn", "mdwn"].contains(url.pathExtension.lowercased()) {
                NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, _ in }
            } else {
                NSWorkspace.shared.open(url)
            }
        }

        /// GitHub 风格锚点：小写、空格变 -、去掉标点
        private func headingID(forAnchor anchor: String) -> String? {
            guard let storage = textView?.textStorage else { return nil }
            let wanted = (anchor.removingPercentEncoding ?? anchor).lowercased()
            for h in headings {
                let range = (storage.string as NSString).paragraphRange(for: NSRange(location: h.location, length: 0))
                let title = (storage.string as NSString).substring(with: range)
                if Self.slug(title) == wanted { return h.id }
            }
            return nil
        }

        static func slug(_ title: String) -> String {
            let lowered = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            var out = ""
            for ch in lowered {
                if ch.isLetter || ch.isNumber || ch == "-" || ch == "_" {
                    out.append(ch)
                } else if ch == " " {
                    out.append("-")
                }
            }
            return out
        }
    }
}

extension ReaderTextRepresentable.Coordinator: ScrollSyncPane {
    var syncScrollView: NSScrollView? { scrollView }

    var isComposing: Bool { false }

    func syncLine(atY y: CGFloat) -> Double? {
        guard syncReady, let textView else { return nil }
        let starts = textView.pieces.blockStarts
        let index = textView.characterIndexForInsertion(at: NSPoint(x: textView.textContainerOrigin.x + 1, y: y))
        // 先按字符位置取块，再按块的上下边界校正：落在块底部留白里的点，
        // 最近的字符可能已经是下一块的；正好在边界上的点算下一块
        var block = min(ScrollSyncMath.lineIndex(forOffset: index, lineStarts: Array(starts.dropLast())),
                        blockLines.count - 1)
        guard var bounds = syncBounds(ofBlock: block) else { return nil }
        while block > 0, y < bounds.top, let previous = syncBounds(ofBlock: block - 1) {
            block -= 1
            bounds = previous
        }
        while block + 1 < blockLines.count, y >= bounds.bottom, let next = syncBounds(ofBlock: block + 1) {
            block += 1
            bounds = next
        }
        let height = bounds.bottom - bounds.top
        let fraction = height > 0 ? Double(min(max((y - bounds.top) / height, 0), 1)) : 0
        return ScrollSyncMath.line(inBlock: block, fraction: fraction, ranges: blockLines)
    }

    func syncY(forLine line: Double) -> CGFloat? {
        guard syncReady, let spot = ScrollSyncMath.spot(forLine: line, in: blockLines) else { return nil }
        switch spot {
        case .inBlock(let index, let fraction):
            guard let bounds = syncBounds(ofBlock: index) else { return nil }
            return bounds.top + CGFloat(fraction) * (bounds.bottom - bounds.top)
        case .after(let index):
            return syncBounds(ofBlock: index)?.bottom
        }
    }
}

// MARK: - 只读文本视图

final class ReaderTextView: NSTextView {
    var onToggleTask: ((Int, Bool) -> Void)?
    /// 单击正文（没有拖出选区、没点在链接上）之后调用，参数是视图坐标里的点
    var onPlainClick: ((NSPoint) -> Void)?
    /// 点了 `<details>` 的摘要行
    var onToggleDetails: ((String) -> Void)?
    /// 点了图片（不在链接里）：参数是原图和 alt 文字
    var onShowImage: ((NSImage, String) -> Void)?
    /// 阅读区按块增量更新的记录；打印、Quick Look 直接整段设置文本，不用它
    let pieces = ReaderPieces()
    /// 版心宽度；视图更宽时左右留白居中
    var contentWidth: CGFloat = ReaderStyle.default.contentWidth
    /// 关掉后不再按版心自动算左右边距（打印时贴满可打印区域）
    var autoInsets = true

    static let minHorizontalInset: CGFloat = 32
    static let verticalInset: CGFloat = 28

    /// 显式搭一套 TextKit 1 栈（NSTextBlock / NSTextTable 需要）
    static func make() -> ReaderTextView {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)

        let tv = ReaderTextView(frame: .zero, textContainer: container)
        tv.isEditable = false
        tv.isSelectable = true
        tv.isRichText = true
        tv.importsGraphics = false
        tv.drawsBackground = true
        tv.backgroundColor = .textBackgroundColor
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.minSize = .zero
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.linkTextAttributes = [
            .foregroundColor: NSColor.linkColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .cursor: NSCursor.pointingHand,
        ]
        tv.textContainerInset = NSSize(width: minHorizontalInset, height: verticalInset)
        tv.setAccessibilityLabel(L.readerAccessibilityLabel)
        return tv
    }

    /// 窗口里还没有焦点时接过焦点，这样打开文档后直接按 ⌘F 就能查找
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window, self.window === window else { return }
            if window.firstResponder === window || window.firstResponder == nil {
                window.makeFirstResponder(self)
            }
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateInsets()
    }

    func updateInsets() {
        guard autoInsets else { return }
        let horizontal = max(Self.minHorizontalInset, ((frame.width - contentWidth) / 2).rounded())
        if textContainerInset.width != horizontal {
            textContainerInset = NSSize(width: horizontal, height: Self.verticalInset)
        }
    }

    /// 某字符所在行在视图坐标系里的矩形
    func rect(forCharacterAt location: Int) -> NSRect? {
        guard let layoutManager, let textContainer, let storage = textStorage, storage.length > 0 else { return nil }
        let loc = min(location, storage.length - 1)
        layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: loc + 1))
        let glyphs = layoutManager.glyphRange(forCharacterRange: NSRange(location: loc, length: 1), actualCharacterRange: nil)
        var rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
        rect.origin.x += textContainerOrigin.x
        rect.origin.y += textContainerOrigin.y
        return rect
    }

    // MARK: 任务复选框点击

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let (line, checked) = taskCheckbox(at: point) {
            onToggleTask?(line, !checked)
            return
        }
        if let key = detailsKey(at: point) {
            onToggleDetails?(key)
            return
        }
        if let onShowImage, event.clickCount == 1, let (image, alt) = zoomableImage(at: point) {
            onShowImage(image, alt)
            return
        }
        super.mouseDown(with: event)  // 文本视图在这里跟踪拖动，松开鼠标才返回
        guard let onPlainClick, event.clickCount == 1, selectedRange().length == 0,
              let storage = textStorage else { return }
        let index = characterIndexForInsertion(at: point)
        if index < storage.length, storage.attribute(.link, at: index, effectiveRange: nil) != nil { return }
        onPlainClick(point)
    }

    /// 点在图片上（不在链接里）时返回原图和 alt 文字
    func zoomableImage(at point: NSPoint) -> (NSImage, String)? {
        guard let layoutManager, let textContainer, let storage = textStorage, storage.length > 0 else { return nil }
        let local = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let glyph = layoutManager.glyphIndex(for: local, in: textContainer)
        let charIndex = layoutManager.characterIndexForGlyph(at: glyph)
        guard charIndex < storage.length,
              let attachment = storage.attribute(.attachment, at: charIndex, effectiveRange: nil) as? FittingImageAttachment,
              let image = attachment.image,
              storage.attribute(.link, at: charIndex, effectiveRange: nil) == nil else { return nil }
        let rect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer)
        guard rect.contains(local) else { return nil }
        return (image, storage.attribute(.toolTip, at: charIndex, effectiveRange: nil) as? String ?? "")
    }

    /// 点在 `<details>` 摘要行的文字上时返回它的 key
    func detailsKey(at point: NSPoint) -> String? {
        guard let layoutManager, let textContainer, let storage = textStorage, storage.length > 0 else { return nil }
        let local = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let glyph = layoutManager.glyphIndex(for: local, in: textContainer)
        let charIndex = layoutManager.characterIndexForGlyph(at: glyph)
        guard charIndex < storage.length,
              let key = storage.attribute(.mdDetailsKey, at: charIndex, effectiveRange: nil) as? String else { return nil }
        var lineRange = NSRange()
        let line = layoutManager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: &lineRange)
        return line.contains(local) ? key : nil
    }

    func taskCheckbox(at point: NSPoint) -> (Int, Bool)? {
        guard let layoutManager, let textContainer, let storage = textStorage, storage.length > 0 else { return nil }
        let local = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        var fraction: CGFloat = 0
        let glyph = layoutManager.glyphIndex(for: local, in: textContainer, fractionOfDistanceThroughGlyph: &fraction)
        let charIndex = layoutManager.characterIndexForGlyph(at: glyph)
        guard charIndex < storage.length,
              let ordinal = storage.attribute(.mdTaskOrdinal, at: charIndex, effectiveRange: nil) as? Int else { return nil }
        // 确认点在复选框图形上，而不只是「最近的字符」
        let rect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer)
        guard rect.insetBy(dx: -3, dy: -3).contains(local) else { return nil }
        return pieces.task(at: charIndex, ordinal: ordinal)
    }
}

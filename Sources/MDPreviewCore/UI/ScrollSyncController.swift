import AppKit

/// 分屏里参与同步滚动的一边（编辑区或阅读区）
@MainActor
protocol ScrollSyncPane: AnyObject {
    var syncScrollView: NSScrollView? { get }
    /// 正在用输入法组字（只有编辑区会是 true）：这时不动它的滚动位置
    var isComposing: Bool { get }
    /// 文档视图坐标里某个 y 处对应的源码行（可带小数）
    func syncLine(atY y: CGFloat) -> Double?
    /// 源码行在文档视图坐标里的 y
    func syncY(forLine line: Double) -> CGFloat?
}

/// 分屏同步滚动（2.1.5）：用户正在滚的一边驱动另一边，按「源码行」对齐。
///
/// 只有用户的滚动（滚轮 / 触控板，含惯性；拖滚动条）才驱动另一边。
/// 程序触发的滚动（阅读区重排后恢复位置、本控制器自己滚另一边）不驱动，避免来回抖。
/// 偏好 `PrefKey.syncScroll` 关掉后两边独立。
@MainActor
final class ScrollSyncController: ObservableObject {
    enum Side { case editor, reader }

    weak var editor: NativeEditorView.Coordinator?
    weak var reader: ReaderTextRepresentable.Coordinator?

    /// 正在由本控制器滚动另一边：这期间的 bounds 变化不算用户滚动
    private var isApplying = false
    private var wheelSide: Side?
    private var wheelTime: TimeInterval = 0
    private var liveSide: Side?
    /// 打字后等阅读区重排完，再让阅读区跟到正在改的行
    private var pendingFollow: (line: Double, offset: CGFloat, time: TimeInterval)?

    nonisolated(unsafe) private var wheelMonitor: Any?
    nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

    /// 滚轮事件之后多久内的 bounds 变化仍算用户滚动（惯性滚动会不断刷新这个时间）
    static let wheelWindow: TimeInterval = 0.3

    init() {
        wheelMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            MainActor.assumeIsolated { self?.noteWheel(event) }
            return event
        }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSScrollView.willStartLiveScrollNotification,
                                            object: nil, queue: .main) { [weak self] note in
            let view = note.object as? NSScrollView
            MainActor.assumeIsolated { self?.liveSide = view.flatMap { self?.side(of: $0) } }
        })
        observers.append(center.addObserver(forName: NSScrollView.didEndLiveScrollNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.liveSide = nil }
        })
    }

    deinit {
        if let wheelMonitor { NSEvent.removeMonitor(wheelMonitor) }
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    /// 读偏好用；测试换成单独的 suite
    var defaults: UserDefaults = .standard

    var isEnabled: Bool {
        defaults.object(forKey: PrefKey.syncScroll) as? Bool ?? true
    }

    private func pane(_ side: Side) -> (any ScrollSyncPane)? {
        side == .editor ? editor : reader
    }

    private func side(of scrollView: NSScrollView) -> Side? {
        if scrollView === editor?.syncScrollView { return .editor }
        if scrollView === reader?.syncScrollView { return .reader }
        return nil
    }

    private func noteWheel(_ event: NSEvent) {
        for side in [Side.editor, .reader] {
            guard let sv = pane(side)?.syncScrollView, sv.window === event.window else { continue }
            if sv.bounds.contains(sv.convert(event.locationInWindow, from: nil)) {
                wheelSide = side
                wheelTime = ProcessInfo.processInfo.systemUptime
                return
            }
        }
    }

    func isUserScrolling(_ side: Side) -> Bool {
        liveSide == side
            || (wheelSide == side && ProcessInfo.processInfo.systemUptime - wheelTime < Self.wheelWindow)
    }

    // MARK: 事件入口

    /// 某一边的剪辑视图 bounds 变了
    func paneDidScroll(_ side: Side) {
        guard !isApplying, isEnabled, isUserScrolling(side) else { return }
        sync(from: side)
    }

    /// 阅读区由 App 自己滚了（大纲跳转、页内锚点），让编辑区跟上
    func readerDidJump() {
        guard isEnabled else { return }
        sync(from: .reader)
    }

    /// 编辑区打了字：记下光标行和它离视口顶部的距离，等阅读区重排后对齐
    func editorDidType(line: Double, offset: CGFloat) {
        wheelSide = nil
        guard isEnabled else { pendingFollow = nil; return }
        pendingFollow = (line, offset, ProcessInfo.processInfo.systemUptime)
    }

    /// 阅读区的块或行号更新了
    func readerDidUpdate() {
        guard let follow = pendingFollow else { return }
        pendingFollow = nil
        guard isEnabled, ProcessInfo.processInfo.systemUptime - follow.time < 2,
              let reader, let sv = reader.syncScrollView,
              let y = reader.syncY(forLine: follow.line) else { return }
        apply { sv.syncScroll(toTop: y - follow.offset) }
    }

    /// 点了阅读区的正文：编辑区光标放到对应行，并把这一行滚到与点击处同样的高度
    func readerClicked(line: Double, offset: CGFloat) {
        guard isEnabled, let editor, !editor.isComposing, let sv = editor.syncScrollView else { return }
        let target = min(max(line, 0), Double(Int32.max)).rounded(.down)
        editor.placeCaret(atLine: Int(target))
        guard let y = editor.syncY(forLine: target) else { return }
        apply { sv.syncScroll(toTop: y - offset) }
    }

    // MARK: 对齐

    func sync(from side: Side) {
        let other: Side = side == .editor ? .reader : .editor
        guard let source = pane(side), let target = pane(other), !target.isComposing,
              let sourceView = source.syncScrollView, let targetView = target.syncScrollView else { return }
        if sourceView.syncIsAtBottom {
            apply { targetView.syncScroll(toTop: .greatestFiniteMagnitude) }
            return
        }
        guard let line = source.syncLine(atY: sourceView.syncTop),
              let y = target.syncY(forLine: line) else { return }
        apply { targetView.syncScroll(toTop: y) }
    }

    private func apply(_ body: () -> Void) {
        isApplying = true
        body()
        isApplying = false
    }
}

extension NSScrollView {
    /// 视口顶部在文档视图坐标里的 y（去掉标题栏 / 工具栏下的内容边距）
    var syncTop: CGFloat {
        contentView.bounds.minY + contentView.contentInsets.top
    }

    private var syncScrollRange: ClosedRange<CGFloat> {
        let clip = contentView
        let insets = clip.contentInsets
        let docHeight = documentView?.frame.height ?? 0
        let minY = -insets.top
        return minY...max(minY, docHeight - clip.bounds.height + insets.bottom)
    }

    var syncIsAtBottom: Bool {
        let range = syncScrollRange
        return range.upperBound > range.lowerBound && contentView.bounds.minY >= range.upperBound - 1
    }

    /// 把视口顶部滚到文档视图里的 y（夹在可滚范围内），不做动画
    func syncScroll(toTop y: CGFloat) {
        let clip = contentView
        let range = syncScrollRange
        let originY = min(max(y - clip.contentInsets.top, range.lowerBound), range.upperBound)
        guard abs(clip.bounds.minY - originY) > 0.5 else { return }
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: originY))
        reflectScrolledClipView(clip)
    }
}

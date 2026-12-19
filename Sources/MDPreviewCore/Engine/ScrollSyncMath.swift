import Foundation

/// 分屏同步滚动里与视图无关的换算：源码行（可带小数）↔「第几块、块内比例」。
///
/// 每个顶层块占源码的 `start...end` 行，在阅读区占 `[顶端, 底端)`。块内按行比例插值；
/// 块之间的空行在阅读区没有高度，都对到前一块的底端（也就是后一块的顶端）。
enum ScrollSyncMath {

    enum Spot: Equatable {
        /// 第 `index` 块内，`fraction` 在 0...1
        case inBlock(index: Int, fraction: Double)
        /// 第 `index` 块之后的空行里（或文末）
        case after(index: Int)
    }

    /// 源码行落在哪。第一块之前的行对到第一块顶端；没有块时返回 nil
    static func spot(forLine line: Double, in ranges: [SourceLineRange]) -> Spot? {
        guard let first = ranges.first else { return nil }
        if line < Double(first.start) { return .inBlock(index: 0, fraction: 0) }
        // 最后一个 start <= line 的块
        var lo = 0, hi = ranges.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if Double(ranges[mid].start) <= line { lo = mid } else { hi = mid - 1 }
        }
        let r = ranges[lo]
        let span = Double(r.end - r.start + 1)
        let offset = line - Double(r.start)
        if offset >= span { return .after(index: lo) }
        return .inBlock(index: lo, fraction: min(max(offset / span, 0), 1))
    }

    /// 第 `index` 块内比例 `fraction` 处的源码行
    static func line(inBlock index: Int, fraction: Double, ranges: [SourceLineRange]) -> Double {
        guard ranges.indices.contains(index) else { return 0 }
        let r = ranges[index]
        return Double(r.start) + min(max(fraction, 0), 1) * Double(r.end - r.start + 1)
    }

    /// 某偏移所在的行（0 基）；`lineStarts` 是各行起点，升序，第一项是 0
    static func lineIndex(forOffset offset: Int, lineStarts: [Int]) -> Int {
        var lo = 0, hi = max(lineStarts.count - 1, 0)
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if lineStarts[mid] <= offset { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    /// 各行起点的 UTF-16 偏移
    static func lineStarts(in text: String) -> [Int] {
        var starts = [0]
        var offset = 0
        for unit in text.utf16 {
            offset += 1
            if unit == 0x0A { starts.append(offset) }
        }
        return starts
    }
}

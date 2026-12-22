import Foundation

/// LRC 歌词解析：支持 [mm:ss.xx]、[mm:ss:xx]、一行多个时间标签
enum LRCParser {

    /// 正则只编一次：以前每解析一首就新建一个 NSRegularExpression
    private static let regex: NSRegularExpression = {
        // 模式固定，编不出来属于代码写错，直接崩在开发期更好排查
        try! NSRegularExpression(pattern: "\\[(\\d{1,3}):(\\d{1,2})(?:[.:](\\d{1,3}))?\\]")
    }()

    /// 带缓存的解析。迷你条和播放页每一帧都会问「现在是哪一句」，
    /// 没有缓存的话等于每秒把整份歌词重解析好几次，滚动手感就是被这里拖死的。
    static func cached(_ text: String) -> [LyricLine] {
        guard !text.isEmpty else { return [] }
        return LRPCache.shared.lines(for: text) { parse($0) }
    }

    static func parse(_ text: String) -> [LyricLine] {
        var lines: [LyricLine] = []
        let regex = Self.regex

        for raw in text.components(separatedBy: .newlines) {
            let ns = raw as NSString
            if ns.length == 0 { continue }
            let matches = regex.matches(in: raw, range: NSRange(location: 0, length: ns.length))
            if matches.isEmpty { continue }

            guard let last = matches.last else { continue }
            let contentStart = last.range.location + last.range.length
            if contentStart >= ns.length { continue }
            let content = ns.substring(from: contentStart).trimmingCharacters(in: .whitespaces)
            if content.isEmpty { continue }

            for match in matches {
                let minStr = ns.substring(with: match.range(at: 1))
                let secStr = ns.substring(with: match.range(at: 2))
                var fractionMilliseconds: Double = 0

                if match.range(at: 3).location != NSNotFound {
                    let frac = ns.substring(with: match.range(at: 3))
                    if let value = Double(frac) {
                        switch frac.count {
                        case 1: fractionMilliseconds = value * 100
                        case 2: fractionMilliseconds = value * 10
                        default: fractionMilliseconds = value
                        }
                    }
                }

                let minutes = Double(minStr) ?? 0
                let seconds = Double(secStr) ?? 0
                let total = minutes * 60 + seconds + fractionMilliseconds / 1000
                lines.append(LyricLine(time: total, text: content))
            }
        }

        return lines.sorted { $0.time < $1.time }
    }

    /// 当前时间对应的歌词行下标（二分查找，返回最后一个 time <= current 的行）
    static func index(at time: Double, in lines: [LyricLine]) -> Int? {
        guard !lines.isEmpty else { return nil }
        var low = 0
        var high = lines.count - 1
        var result: Int?

        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].time <= time {
                result = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return result
    }
}

/// 歌词解析缓存：按歌词全文做 key，最多留 16 首，超出整体清掉。
/// 一首歌词几十 KB，16 首也就几百 KB，换掉每秒多次解析很划算。
private final class LRPCache {
    static let shared = LRPCache()

    private var map: [String: [LyricLine]] = [:]
    private let lock = NSLock()
    private let limit = 16

    func lines(for text: String, parse: (String) -> [LyricLine]) -> [LyricLine] {
        lock.lock()
        if let hit = map[text] {
            lock.unlock()
            return hit
        }
        lock.unlock()

        let parsed = parse(text)

        lock.lock()
        if map.count >= limit { map.removeAll(keepingCapacity: true) }
        map[text] = parsed
        lock.unlock()
        return parsed
    }
}

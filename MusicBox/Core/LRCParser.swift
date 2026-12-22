import Foundation

/// LRC 歌词解析：支持 [mm:ss.xx]、[mm:ss:xx]、一行多个时间标签
enum LRCParser {

    static func parse(_ text: String) -> [LyricLine] {
        var lines: [LyricLine] = []
        let pattern = "\\[(\\d{1,3}):(\\d{1,2})(?:[.:](\\d{1,3}))?\\]"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }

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

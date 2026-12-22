import Foundation

/// 一条评论
struct SongComment: Identifiable, Hashable {
    let id: String
    let nick: String
    let avatar: String?
    let content: String
    let likedCount: Int
    let timeText: String
    let location: String?
    let isHot: Bool
}

/// 网易云评论：只读、不需要登录。
/// 别的平台（QQ / 酷我 / 酷狗）没有公开评论接口，这里就诚实地只做网易云曲库。
enum CommentService {

    /// 能查评论的网易云歌曲 id；查不了就返回 nil，UI 老老实实显示不支持
    static func neteaseID(for song: Song) -> String? {
        let mid = (song.songmid ?? "").trimmingCharacters(in: .whitespaces)
        guard !mid.isEmpty else { return nil }
        // 只认纯数字：洛雪脚本给别的平台也可能塞字符串进 songmid
        guard mid.allSatisfy({ $0.isNumber }) else { return nil }
        let key = song.sourceKey ?? "wy"
        guard key == "wy" else { return nil }
        return mid
    }

    /// offset == 0 时顺便带回热门评论
    static func fetch(songID: String,
                      offset: Int,
                      limit: Int = 20,
                      completion: @escaping (_ total: Int,
                                             _ hot: [SongComment],
                                             _ latest: [SongComment],
                                             _ hasMore: Bool,
                                             _ error: String?) -> Void) {
        guard var comps = URLComponents(string: "https://music.163.com/api/v1/resource/comments/R_SO_4_\(songID)") else {
            completion(0, [], [], false, "评论地址拼不出来")
            return
        }
        comps.queryItems = [
            URLQueryItem(name: "limit", value: "\(limit)"),
            URLQueryItem(name: "offset", value: "\(offset)")
        ]
        guard let url = comps.url else {
            completion(0, [], [], false, "评论地址拼不出来")
            return
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X)", forHTTPHeaderField: "User-Agent")
        request.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")

        Diagnostics.log("评论", "请求 \(songID) offset=\(offset)")

        URLSession.shared.dataTask(with: request) { data, response, error in
            func done(_ total: Int, _ hot: [SongComment], _ latest: [SongComment], _ hasMore: Bool, _ err: String?) {
                DispatchQueue.main.async { completion(total, hot, latest, hasMore, err) }
            }

            if let error {
                Diagnostics.error("评论", "\(songID) 失败：\(error.localizedDescription)")
                done(0, [], [], false, error.localizedDescription)
                return
            }
            guard let data else {
                done(0, [], [], false, "没有拿到数据")
                return
            }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                done(0, [], [], false, "评论数据解不开，接口可能改版")
                return
            }
            if let code = json["code"] as? Int, code != 200 {
                done(0, [], [], false, "网易云回了 code \(code)")
                return
            }

            let total = json["total"] as? Int ?? 0
            let hasMore = json["more"] as? Bool ?? false
            let hot = (json["hotComments"] as? [[String: Any]] ?? []).compactMap { parse($0, hot: true) }
            let latest = (json["comments"] as? [[String: Any]] ?? []).compactMap { parse($0, hot: false) }

            Diagnostics.ok("评论", "\(songID) 拿到 热门 \(hot.count) 条 / 最新 \(latest.count) 条，共 \(total)")
            done(total, hot, latest, hasMore, nil)
        }.resume()
    }

    private static func parse(_ item: [String: Any], hot: Bool) -> SongComment? {
        let content = (item["content"] as? String) ?? ""
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }

        let user = item["user"] as? [String: Any]
        let nick = (user?["nickname"] as? String) ?? "匿名"
        var avatar = user?["avatarUrl"] as? String
        if let a = avatar, a.hasPrefix("http://") {
            avatar = "https://" + a.dropFirst(7)
        }

        let cid: String
        if let number = item["commentId"] as? NSNumber {
            cid = number.stringValue
        } else if let text = item["commentId"] as? String {
            cid = text
        } else {
            cid = UUID().uuidString
        }

        var timeText = (item["timeStr"] as? String) ?? ""
        if timeText.isEmpty, let ms = item["time"] as? Double {
            let date = Date(timeIntervalSince1970: ms / 1000)
            timeText = Self.relative(date)
        }

        return SongComment(
            id: cid,
            nick: nick,
            avatar: avatar,
            content: content,
            likedCount: item["likedCount"] as? Int ?? 0,
            timeText: timeText,
            location: item["ipLocation"] as? String,
            isHot: hot
        )
    }

    static func relative(_ date: Date) -> String {
        let seconds = Date().timeIntervalSince(date)
        if seconds < 60 { return "刚刚" }
        if seconds < 3600 { return "\(Int(seconds / 60)) 分钟前" }
        if seconds < 86400 { return "\(Int(seconds / 3600)) 小时前" }
        if seconds < 86400 * 30 { return "\(Int(seconds / 86400)) 天前" }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// 大数字统一写成「1.9万」
    static func compactCount(_ value: Int) -> String {
        if value >= 100_000_000 {
            return String(format: "%.1f亿", Double(value) / 100_000_000)
        }
        if value >= 10_000 {
            return String(format: "%.1f万", Double(value) / 10_000)
        }
        return "\(value)"
    }
}

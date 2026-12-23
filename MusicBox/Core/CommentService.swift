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
/// 别的平台（QQ / 酷我 / 酷狗）没有公开评论接口，这里就诚实地只做网易云曲库；
/// 但这些平台的歌**在网易云几乎都有同一首**，所以先拿「歌名 + 歌手」换一个网易云 id，
/// 换了再查 —— 播放页那个小气泡按钮才不至于对 QQ 的歌一律变灰。
enum CommentService {

    /// 播放页小气泡按钮的三态
    enum Availability: Equatable {
        case checking          // 正在探测
        case none              // 这首歌在网易云没人评论
        case some(Int)         // 有 N 条
    }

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

        Net.session.dataTask(with: request) { data, response, error in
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

            // 首页留一份短期缓存：面板关掉再点开、或者切走又切回来，
            // 都别再把同一页重新拉一遍（日志里同一首 40 秒内拉了三遍首页）
            if offset == 0 {
                memoLock.lock()
                pageMemo[songID] = (hot: hot, latest: latest, total: total, more: hasMore, at: Date())
                memoLock.unlock()
            }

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

// MARK: - 跨源换 ID 与「有没有评论」轻探测

extension CommentService {

    private static let memoLock = NSLock()
    /// song.id → 网易云 id
    private static var idMemo: [String: String] = [:]
    /// song.id → 探测结果（带时间戳，失败只缓存 3 分钟）
    private static var probeMemo: [String: (value: Availability, at: Date, failed: Bool)] = [:]
    /// 网易云 id → 首页评论（热门 + 最新 + 总数）。评论更新慢，5 分钟内直接复用
    private static var pageMemo: [String: (hot: [SongComment], latest: [SongComment], total: Int, more: Bool, at: Date)] = [:]

    /// 面板打开时先看有没有首页缓存。
    /// 命中就秒开、也不打接口；过期或没有就返回 nil，照常去请求。
    static func cachedFirstPage(songID: String) -> ([SongComment], [SongComment], Int, Bool)? {
        memoLock.lock()
        defer { memoLock.unlock() }
        guard let hit = pageMemo[songID] else { return nil }
        guard Date().timeIntervalSince(hit.at) < 300 else {
            pageMemo.removeValue(forKey: songID)
            return nil
        }
        return (hit.hot, hit.latest, hit.total, hit.more)
    }

    /// 这首歌对应的网易云 id：本来就是网易云的直接给；
    /// 别的平台按「歌名 + 歌手」去网易云搜一个回来，按歌缓存，滚动列表不会反复搜。
    static func resolveNeteaseID(for song: Song,
                                 completion: @escaping (String?) -> Void) {
        // 结果直接决定界面（气泡亮不亮、面板显示评论还是「没对上号」），
        // 统一回主线程 —— 底下几层都说不好自己在哪个队列回调
        func reply(_ value: String?) {
            if Thread.isMainThread { completion(value) }
            else { DispatchQueue.main.async { completion(value) } }
        }

        if let id = neteaseID(for: song) {
            reply(id)
            return
        }

        memoLock.lock()
        let memo = idMemo[song.id]
        memoLock.unlock()
        if let memo {
            reply(memo)
            return
        }

        // requireArtistMatch：评论必须认人。只比歌名会把「同名不同人」认成同一首，
        // QQ 上一首没人评论的歌就会因为网易云有个同名热门翻唱而亮起来
        MusicSearchService.shared.findNeteaseID(title: song.title,
                                                artist: song.artist,
                                                requireArtistMatch: true) { id, _ in
            guard let id, !id.isEmpty, id.allSatisfy({ $0.isNumber }) else {
                reply(nil)
                return
            }
            memoLock.lock()
            idMemo[song.id] = id
            memoLock.unlock()
            reply(id)
        }
    }

    /// 只看「有没有评论、多少条」，不拉正文（limit=1）。
    /// 成功缓存 30 分钟；失败只缓存 3 分钟 —— 网络抖一下不能让按钮一直灰着。
    static func availability(for song: Song,
                             completion: @escaping (Availability) -> Void) {
        // 同上：这个结果直接改 @State，必须在主线程回，否则切歌后按钮会停在上一首的亮度上
        func reply(_ value: Availability) {
            if Thread.isMainThread { completion(value) }
            else { DispatchQueue.main.async { completion(value) } }
        }

        memoLock.lock()
        let hit = probeMemo[song.id]
        memoLock.unlock()

        if let hit {
            let ttl: TimeInterval = hit.failed ? 180 : 1800
            if Date().timeIntervalSince(hit.at) < ttl {
                reply(hit.value)
                return
            }
        }

        resolveNeteaseID(for: song) { id in
            guard let id else {
                remember(song.id, .none, failed: true)
                reply(.none)
                return
            }
            fetch(songID: id, offset: 0, limit: 1) { total, _, _, _, error in
                if error != nil {
                    // 接口抽风：当成未知，短缓存后可以再试
                    remember(song.id, .none, failed: true)
                    reply(.none)
                    return
                }
                let value: Availability = total > 0 ? .some(total) : .none
                remember(song.id, value, failed: false)
                reply(value)
            }
        }
    }

    private static func remember(_ key: String, _ value: Availability, failed: Bool) {
        memoLock.lock()
        probeMemo[key] = (value, Date(), failed)
        memoLock.unlock()
    }

    /// 面板自己没对上号的时候，把这首歌的缓存一起作废，
    /// 免得播放页那个气泡还照着旧结论亮着、点进去又是空的
    static func invalidate(_ songID: String) {
        memoLock.lock()
        probeMemo.removeValue(forKey: songID)
        idMemo.removeValue(forKey: songID)
        memoLock.unlock()
    }
}

extension CommentService.Availability {
    /// 有评论 → 播放页气泡亮成品牌色
    var hasComments: Bool {
        if case .some = self { return true }
        return false
    }
}

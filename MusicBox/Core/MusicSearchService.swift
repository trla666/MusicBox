import Foundation

/// 在线搜索、歌单与歌词。播放地址交给洛雪音源脚本解析。
/// 搜索通道按顺序自动降级：自定义基址 → 网易云官方直连（国内可用）→ wow-origin。
final class MusicSearchService {
    static let shared = MusicSearchService()

    private let defaultsKey = "trla.searchBase"
    static let defaultBase = "https://wow-origin.qq398736530.workers.dev"
    /// 国内直连（不需要中转，无需登录）
    static let neteaseBase = "https://music.163.com"

    private static let mobileUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    struct PlaylistFetch {
        var name: String
        var songs: [Song]
    }

    /// 用户自定义的搜索基址；空串代表不使用自定义通道
    var baseURL: String {
        get { UserDefaults.standard.string(forKey: defaultsKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: defaultsKey) }
    }

    /// wow 风格后端当前地址（自定义优先，否则内置）
    var activeWowBase: String {
        let custom = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return custom.isEmpty ? Self.defaultBase : custom
    }

    // MARK: - QQ 搜索限流记忆
    /// QQ 的搜索接口经常整体挡回来。旧逻辑是每次搜索照撞，老板 2026-12-25 那份日志里
    /// 「QQ音乐 搜索被限流」一口气十四条，全是同一个坑反复撞出来的。
    /// 现在连续挡两次就歇 10 分钟，这期间直接告诉用户切网易云，不再发请求。
    private var qqBlockStreak = 0
    private var qqBlockedUntil: Date?
    private let qqBlockCooldown: TimeInterval = 10 * 60

    private enum Channel {
        case netease          // 网易云官方老接口，GET，国内可直连
        case wow(String)      // wow-origin 风格中转
    }

    /// 按优先级排好的通道列表
    private var channels: [Channel] {
        var list: [Channel] = []
        let custom = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty {
            list.append(.wow(custom))
        }
        list.append(.netease)
        let builtin = Self.defaultBase
        if custom != builtin {
            list.append(.wow(builtin))
        }
        return list
    }

    // MARK: - 搜索

    /// 可选的在线搜索平台。
    /// 2026-12-25 定案：平台层只留网易云 + QQ 两个。
    /// 酷我、酷狗都下掉了——它们的曲库里周杰伦这类歌，能搜到的常常是 KTV 伴奏、
    /// 十几秒片段和别人的 cover，留着就是在递替身。
    /// 注意：这里下掉的是「能搜、能列榜单」这个入口，
    /// 酷我 CDN 作为跨平台取地址的最后一道兜底仍然保留（脚本里带严格核对），
    /// 所以老数据里的酷我歌照样能显示来源、能播。
    enum Platform: String, CaseIterable, Identifiable {
        case netease
        case qq

        var id: String { rawValue }

        var title: String {
            switch self {
            case .netease: return "网易云"
            case .qq: return "QQ音乐"
            }
        }

        var badge: String { "在线 · \(title)" }

        var note: String {
            switch self {
            case .netease: return "曲库全、带封面"
            case .qq: return "中文歌最全、能听无损"
            }
        }

        /// 这个平台在发现页能不能出歌单广场
        /// QQ 没有公开的歌单广场，但有官方榜单（热歌 / 新歌 / 飙升 …），
        /// 一样是「一张张封面 + 点进去整单播放」，所以这里算能用。
        var hasPlaylistSquare: Bool { self == .netease || self == .qq }
    }

    /// completion(结果, 错误说明)
    func search(keyword: String,
                limit: Int = 30,
                completion: @escaping ([Song]?, String?) -> Void) {
        search(keyword: keyword, limit: limit, platform: .netease, completion: completion)
    }

    /// 按选定平台搜索；offset 用于「加载更多」，各家内部换算成页码
    func search(keyword: String,
                limit: Int = 30,
                offset: Int = 0,
                platform: Platform,
                completion: @escaping ([Song]?, String?) -> Void) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            completion([], nil)
            return
        }

        // QQ 的公开接口按页取，实际一页固定 20 条。
        // offset 必须按 20 换算页码：offset=20、limit=30 若算成 offset/limit+1
        // 会落回第 1 页，翻页拿到的全是重复结果（去重后一条不新增，像卡死）
        let perPage = 20
        let page = offset / perPage + 1

        if platform == .qq {
            // 刚被整体挡过就别再撞了，直说人话
            if let until = qqBlockedUntil, until > Date() {
                let mins = max(1, Int(ceil(until.timeIntervalSinceNow / 60)))
                completion(nil, "QQ 搜索刚被限流，约 \(mins) 分钟后可以再试，先切网易云")
                return
            }
            QQMusicService.shared.search(keyword: trimmed, limit: perPage, page: page) { [weak self] songs, error in
                guard let self else { completion(songs, error); return }
                let throttled = error?.contains(QQMusicService.throttleMark) ?? false
                if throttled {
                    self.qqBlockStreak += 1
                    if self.qqBlockStreak >= 2 {
                        self.qqBlockedUntil = Date().addingTimeInterval(self.qqBlockCooldown)
                        Diagnostics.error("QQ音乐", "连续 \(self.qqBlockStreak) 次被限流，10 分钟内不再撞 QQ 搜索")
                    }
                } else if error == nil {
                    if self.qqBlockStreak > 0 { Diagnostics.ok("QQ音乐", "搜索恢复") }
                    self.qqBlockStreak = 0
                    self.qqBlockedUntil = nil
                }
                // 内部限制标记不外泄给 UI，换成能直接念给人听的句子
                let clean = error?.replacingOccurrences(of: QQMusicService.throttleMark + "：", with: "")
                completion(songs, clean)
            }
            return
        }

        let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        attemptSearch(channels, index: 0, query: encoded, limit: limit, offset: offset, failures: [], completion: completion)
    }

    /// 跨源换 ID：QQ 等外站搜到的歌，用它自己的接口取不到播放地址（未登录拿不到 vkey），
    /// 但我们有 100% 跑通的 wy 脚本链路。所以先按「歌名 + 主歌手」查一次网易云，
    /// 拿到网易云 id 再交给 wy 脚本取链。
    /// completion(网易云 id, 封面)
    ///
    /// `requireArtistMatch`：评论那边必须传 true。只比歌名会把「同名不同人」认成同一首，
    /// 于是 QQ 上一首没人评论的歌，会因为网易云有个同名热门翻唱而亮起一串几万条的评论。
    func findNeteaseID(title: String,
                       artist: String,
                       requireArtistMatch: Bool = false,
                       expectedSeconds: Double = 0,
                       completion: @escaping (String?, String?) -> Void) {
        let mainArtist = artist
            .components(separatedBy: CharacterSet(charactersIn: "/&、,;"))
            .first?
            .trimmingCharacters(in: .whitespaces) ?? artist
        let keyword = (mainArtist.isEmpty || mainArtist == "未知歌手") ? title : "\(title) \(mainArtist)"

        guard let encoded = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            completion(nil, nil)
            return
        }

        Diagnostics.log("换ID", "查网易云：\(keyword)")

        requestJSON(channel: .netease,
                    path: "/api/cloudsearch/pc?s=\(encoded)&type=1&limit=30&offset=0",
                    timeout: 8) { root, _ in
            guard let songs = (root?["result"] as? [String: Any])?["songs"] as? [[String: Any]],
                  !songs.isEmpty else {
                Diagnostics.error("换ID", "网易云没有结果：\(keyword)")
                completion(nil, nil)
                return
            }

            let target = Self.matchKey(title)
            var fallback: (String, String?)?
            // 歌手未知就没法认人，只能靠歌名；能认就必须认
            let canCheckArtist = !artist.isEmpty && artist != "未知歌手"

            for item in songs {
                guard let sid = (item["id"] as? NSNumber)?.stringValue else { continue }
                let cover = (item["al"] as? [String: Any])?["picUrl"] as? String
                let rawName = (item["name"] as? String) ?? ""
                let names = Self.artistNames(of: item)

                // 2026-12-25 实锤：QQ 的歌跨源到网易云时，搜「晴天 周杰伦」拿回来的
                // 第一条是「晴天 (原唱 周杰伦) / RyaVocal」—— 标题带「原唱」等于自认翻唱，
                // 歌手又被填成 RyaVocal；而下面那段「近似命中」只比歌名，
                // 于是这条翻唱原样进了播放链，放出来当然不是周杰伦。整类先挡掉。
                guard !SongNoise.isNoisy(title: rawName, artist: names.joined(separator: "/")) else { continue }

                // 时长闸：同名 + 同歌手，也照样可能是片段版 / 剪辑版 / 加速版 / 演唱会切出来的一段。
                // 这类东西标题里往往什么词都没有——SongNoise 一个字都抓不到，只有时长能揭穿。
                // 8 秒的宽容留给「专辑版 vs 单曲版」这种正常差异（前奏长短常差几秒）
                if expectedSeconds > 0 {
                    let seconds = ((item["dt"] as? NSNumber)?.doubleValue ?? 0) / 1000
                    if seconds > 0, abs(seconds - expectedSeconds) > 8 {
                        Diagnostics.log("换ID", "时长不符跳过 \(rawName)：\(Int(seconds))s vs \(Int(expectedSeconds))s")
                        continue
                    }
                }

                // 认人：能认就认，认不上直接跳过 —— 精确同名也一样。
                // 同名不同人（别人的同名单曲）播出来同样是错版，
                // 以前只有评论那边认人，播放链路图省事不认，这就是替身能混进来的入口。
                if canCheckArtist {
                    guard names.contains(where: { Self.artistMatch($0, artist) }) else { continue }
                } else if requireArtistMatch {
                    continue
                }

                let name = Self.matchKey(rawName)
                if name == target {
                    Diagnostics.ok("换ID", "精确命中 id=\(sid)")
                    completion(sid, cover)
                    return
                }
                if fallback == nil, !name.isEmpty, name.contains(target) || target.contains(name) {
                    fallback = (sid, cover)
                }
            }

            if let fallback {
                Diagnostics.ok("换ID", "近似命中 id=\(fallback.0)")
                completion(fallback.0, fallback.1)
            } else {
                Diagnostics.error("换ID", "没有同名歌曲：\(title)")
                completion(nil, nil)
            }
        }
    }

    /// 比对歌名用：去空格、去括号与连字符，避免「稻香 (Live)」vs「稻香」判不中
    private static func matchKey(_ text: String) -> String {
        var s = text.lowercased()
        s = s.replacingOccurrences(of: " ", with: "")
        for mark in ["(", ")", "（", "）", "[", "]", "【", "】", "《", "》", "-", "_", "·"] {
            s = s.replacingOccurrences(of: mark, with: "")
        }
        return s
    }

    /// 搜索结果里的歌手名（新接口叫 ar，老接口叫 artists）
    private static func artistNames(of item: [String: Any]) -> [String] {
        let raw = (item["ar"] as? [[String: Any]]) ?? (item["artists"] as? [[String: Any]]) ?? []
        return raw.compactMap { $0["name"] as? String }
    }

    /// 歌手名归一：只留主歌手，去掉 feat./合唱分隔符、空格和括号后缀
    private static func artistKey(_ text: String) -> String {
        var s = text.lowercased()
        for sep in ["feat.", "feat", "ft.", "ft", "/", "&", "、", ",", "，", ";", "；", "·"] {
            if let range = s.range(of: sep), range.lowerBound > s.startIndex {
                s = String(s[..<range.lowerBound])
            }
        }
        s = s.replacingOccurrences(of: " ", with: "")
        for mark in ["(", ")", "（", "）", "[", "]", "【", "】"] {
            s = s.replacingOccurrences(of: mark, with: "")
        }
        return s
    }

    /// 互相包含才算同一个人：「A / B」能对上 A，但「A」不会对上「A B」
    private static func artistMatch(_ a: String, _ b: String) -> Bool {
        let x = artistKey(a)
        let y = artistKey(b)
        guard !x.isEmpty, !y.isEmpty else { return false }
        return x == y || x.contains(y) || y.contains(x)
    }

    private func attemptSearch(_ list: [Channel],
                               index: Int,
                               query: String,
                               limit: Int,
                               offset: Int = 0,
                               failures: [String],
                               completion: @escaping ([Song]?, String?) -> Void) {
        guard index < list.count else {
            completion(nil, failures.isEmpty ? "搜索失败" : "所有通道不可用：" + failures.joined(separator: " / "))
            return
        }

        let channel = list[index]
        let path: String
        switch channel {
        case .netease:
            // cloudsearch 会直接带封面（picUrl），老 /api/search/get 的 picUrl 为空
            path = "/api/cloudsearch/pc?s=\(query)&type=1&limit=\(limit)&offset=\(offset)"
        case .wow:
            path = "/search?keywords=\(query)&limit=\(limit)&type=1"
        }

        let fire: () -> Void = {
            self.requestJSON(channel: channel, path: path, timeout: 8) { [weak self] root, error in
                guard let self else { return }

                var rawSongs: [[String: Any]] = []
                if let root {
                    if let result = root["result"] as? [String: Any],
                       let songs = result["songs"] as? [[String: Any]] {
                        rawSongs = songs
                    } else if let songs = root["songs"] as? [[String: Any]] {
                        rawSongs = songs
                    }
                }

                // 搜索结果里把翻版沉底：网易云搜「晴天」，排头常常是
                // 「晴天 (原唱 周杰伦) / RyaVocal」这种打扮成原曲的翻唱。
                // 列表是给人看的，先看到的就先被点，原版得浮在前面。
                // 这里只调顺序、不删条目——真想找伴奏版的照样能在后面翻到。
                let songs = rawSongs
                    .compactMap { self.mapSong($0) }
                    .enumerated()
                    .sorted { a, b in
                        let na = SongNoise.isNoisy(title: a.element.title, artist: a.element.artist)
                        let nb = SongNoise.isNoisy(title: b.element.title, artist: b.element.artist)
                        if na != nb { return !na }
                        return a.offset < b.offset
                    }
                    .map { $0.element }
                guard !songs.isEmpty else {
                    var next = failures
                    next.append(error ?? "无结果")
                    self.attemptSearch(list, index: index + 1, query: query, limit: limit,
                                       failures: next, completion: completion)
                    return
                }

                // cloudsearch 一般已带封面，只有缺的才批量补一次
                if case .netease = channel {
                    let needsCover = songs.contains { ($0.coverURL ?? "").isEmpty }
                    if needsCover {
                        self.fillCovers(songs) { filled in completion(filled, nil) }
                    } else {
                        completion(songs, nil)
                    }
                } else {
                    completion(songs, nil)
                }
            }
        }
        if case .netease = channel {
            // 错开发送：一次续歌要打 5 个种子，五个并发一起甩过去同样会被挡。
            // 按序号往后错 0.15 秒一档，峰值并发从 5 压到 1~2 个。
            // 比 QQ 那边轻（QQ 是真串行排队），因为网易云这个接口对并发宽容一些
            let delay = Self.nextSearchStagger()
            DispatchQueue.global().asyncAfter(deadline: .now() + delay) { fire() }
        } else {
            fire()
        }
    }

    /// 用 /api/song/detail 批量补封面（每批 50 个，歌单动辄上百首），失败就原样返回
    private func fillCovers(_ songs: [Song], completion: @escaping ([Song]) -> Void) {
        let missing = songs.filter { ($0.coverURL ?? "").isEmpty }
        var ids = missing.compactMap { $0.songmid }.filter { !$0.isEmpty }
        guard !ids.isEmpty else {
            completion(songs)
            return
        }
        if ids.count > 150 {
            ids = Array(ids.prefix(150))
        }

        let batches = stride(from: 0, to: ids.count, by: 50).map {
            Array(ids[$0..<min($0 + 50, ids.count)])
        }

        var covers: [String: String] = [:]
        let group = DispatchGroup()

        for batch in batches {
            group.enter()
            let bracket = "[" + batch.joined(separator: ",") + "]"
            let encoded = bracket.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
            requestJSON(channel: .netease, path: "/api/song/detail?ids=\(encoded)", timeout: 10) { root, _ in
                if let root, let list = root["songs"] as? [[String: Any]] {
                    for item in list {
                        guard let sid = Self.intValue(item["id"]) else { continue }
                        if let al = item["al"] as? [String: Any],
                           let pic = al["picUrl"] as? String, !pic.isEmpty {
                            covers[String(sid)] = pic
                        }
                    }
                }
                group.leave()
            }
        }

        group.notify(queue: .main) {
            guard !covers.isEmpty else {
                completion(songs)
                return
            }
            let filled = songs.map { song -> Song in
                guard (song.coverURL ?? "").isEmpty,
                      let mid = song.songmid,
                      let pic = covers[mid] else { return song }
                var copy = song
                copy.coverURL = pic
                return copy
            }
            completion(filled)
        }
    }

    // MARK: - 歌单

    /// maxTracks 只取前 N 首就够用时必须传：网易云那边是「n=1000」按需返回，
    /// 拉 1000 首只用 60 首，一张歌单就是一两兆，十二张就是十几兆白烧的流量。
    func fetchPlaylist(id: String,
                       maxTracks: Int? = nil,
                       completion: @escaping (PlaylistFetch?, String?) -> Void) {
        // QQ 歌单（tx-diss-<disstid>）：导入分享链接、点开在线歌单都走这里
        if id.hasPrefix(QQMusicService.playlistPrefix) {
            let disstid = String(id.dropFirst(QQMusicService.playlistPrefix.count))
            QQMusicService.shared.fetchPlaylist(disstid: disstid) { name, songs, error in
                guard let songs, let name else {
                    completion(nil, error ?? "QQ 歌单获取失败")
                    return
                }
                completion(PlaylistFetch(name: name, songs: songs), nil)
            }
            return
        }

        // 先走网易云 v6 直连（实测能拿到完整 1000 首），再退到内置中转
        fetchPlaylistViaNetease(id: id, maxTracks: maxTracks) { [weak self] direct, directError in
            if let direct {
                completion(direct, nil)
                return
            }
            self?.fetchPlaylistViaWow(id: id, maxTracks: maxTracks) { result, error in
                if let result {
                    completion(result, nil)
                } else {
                    completion(nil, directError ?? error ?? "歌单获取失败")
                }
            }
        }
    }

    private func fetchPlaylistViaWow(id: String,
                                     maxTracks: Int?,
                                     completion: @escaping (PlaylistFetch?, String?) -> Void) {
        let channel = Channel.wow(activeWowBase)
        requestJSON(channel: channel, path: "/playlist/detail?id=\(id)", timeout: 8, cacheSeconds: 600) { [weak self] root, error in
            guard let self else { return }
            guard let root else {
                completion(nil, error ?? "歌单信息获取失败")
                return
            }
            let name = (root["playlist"] as? [String: Any])?["name"] as? String ?? "网易云歌单"
            self.requestJSON(channel: channel, path: "/playlist/track/all?id=\(id)&limit=\(maxTracks ?? 1000)&offset=0", timeout: 12, cacheSeconds: 600) { root2, error2 in
                guard let root2 else {
                    completion(nil, error2 ?? "歌曲列表获取失败")
                    return
                }
                let rawSongs = root2["songs"] as? [[String: Any]] ?? []
                let songs = rawSongs.compactMap { self.mapSong($0) }
                if songs.isEmpty {
                    completion(nil, "这个歌单没有取到歌曲")
                    return
                }
                completion(PlaylistFetch(name: name, songs: songs), nil)
            }
        }
    }

    /// 直连：v6 接口才会带完整 tracks（老 /api/playlist/detail 只返 0 首）
    private func fetchPlaylistViaNetease(id: String,
                                         maxTracks: Int?,
                                         completion: @escaping (PlaylistFetch?, String?) -> Void) {
        requestJSON(channel: .netease,
                    path: "/api/v6/playlist/detail?id=\(id)&n=\(maxTracks ?? 1000)&s=8",
                    timeout: 14,
                    cacheSeconds: 600) { [weak self] root, error in
            guard let self else { return }
            guard let root, let playlist = root["playlist"] as? [String: Any] else {
                completion(nil, error ?? "歌单获取失败")
                return
            }
            let name = playlist["name"] as? String ?? "网易云歌单"
            var rawSongs = playlist["tracks"] as? [[String: Any]] ?? []
            if rawSongs.isEmpty {
                rawSongs = playlist["songList"] as? [[String: Any]] ?? []
            }
            let songs = rawSongs.compactMap { self.mapSong($0) }
            guard !songs.isEmpty else {
                completion(nil, "这个歌单没有取到歌曲")
                return
            }
            // v6 的 tracks 常常不带 picUrl，用 song/detail 分批补齐
            if songs.contains(where: { ($0.coverURL ?? "").isEmpty }) {
                self.fillCovers(songs) { filled in
                    completion(PlaylistFetch(name: name, songs: filled), nil)
                }
            } else {
                completion(PlaylistFetch(name: name, songs: songs), nil)
            }
        }
    }

    // MARK: - 首页内容（网易云直连）

    struct PlaylistSummary: Identifiable, Hashable {
        let id: String
        let name: String
        let cover: String
        let playCount: Int
        let trackCount: Int
        /// 创建者昵称
        var creator: String = ""
    }

    /// 推荐歌单
    func fetchRecommendPlaylists(limit: Int = 12,
                                 completion: @escaping ([PlaylistSummary]?, String?) -> Void) {
        requestJSON(channel: .netease,
                    path: "/api/personalized/playlist?limit=\(limit)",
                    timeout: 10) { root, error in
            guard let root, let list = root["result"] as? [[String: Any]] else {
                completion(nil, error ?? "推荐歌单获取失败")
                return
            }
            completion(list.compactMap { Self.summary($0, coverKeys: ["picUrl", "coverImgUrl"]) }, nil)
        }
    }

    /// 热搜词（网易云 /api/hotsearchlist/get）
    func fetchHotSearches(limit: Int = 12, completion: @escaping ([String]) -> Void) {
        requestJSON(channel: .netease, path: "/api/hotsearchlist/get", timeout: 8) { root, error in
            guard let root, let list = root["data"] as? [[String: Any]] else {
                if let error { Diagnostics.error("热搜", error) }
                completion([])
                return
            }
            let words = list.compactMap { $0["searchWord"] as? String }
                .filter { !$0.isEmpty }
            Diagnostics.ok("热搜", "\(words.count) 个词")
            completion(Array(words.prefix(limit)))
        }
    }

    /// 搜索联想（网易云 /api/search/suggest/web）—— 输入时给出候选词
    func suggest(_ keyword: String, completion: @escaping ([String]) -> Void) {
        let trimmed = keyword.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { completion([]); return }
        let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        requestJSON(channel: .netease,
                    path: "/api/search/suggest/web?csrf_token=&s=\(encoded)",
                    timeout: 6) { root, error in
            guard let root,
                  let result = root["result"] as? [String: Any],
                  let matches = result["allMatch"] as? [[String: Any]] else {
                if let error { Diagnostics.error("搜索联想", error) }
                completion([])
                return
            }
            var seen = Set<String>()
            let words = matches.compactMap { $0["keyword"] as? String }
                .filter { !$0.isEmpty && seen.insert($0).inserted }
            completion(Array(words.prefix(8)))
        }
    }

    /// 搜歌单（网易云 /api/cloudsearch/pc?type=1000）—— 只走网易云，各家就它的歌单库够全
    func searchPlaylists(keyword: String,
                         limit: Int = 30,
                         offset: Int = 0,
                         completion: @escaping ([PlaylistSummary]?, Int, String?) -> Void) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { completion([], 0, nil); return }
        let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        requestJSON(channel: .netease,
                    path: "/api/cloudsearch/pc?s=\(encoded)&type=1000&limit=\(limit)&offset=\(offset)",
                    timeout: 12) { root, error in
            guard let root, let result = root["result"] as? [String: Any] else {
                if let error { Diagnostics.error("搜歌单", error) }
                completion(nil, 0, error ?? "歌单搜索失败")
                return
            }
            let list = result["playlists"] as? [[String: Any]] ?? []
            let total = result["playlistCount"] as? Int ?? list.count
            let items = list.compactMap {
                Self.summary($0, coverKeys: ["coverImgUrl", "coverImageUrl", "picUrl"])
            }
            Diagnostics.ok("搜歌单", "\(trimmed) → \(items.count)/\(total)")
            completion(items, total, nil)
        }
    }

    /// 排行榜（飙升榜、新歌榜、热歌榜……）
    func fetchToplists(completion: @escaping ([PlaylistSummary]?, String?) -> Void) {
        requestJSON(channel: .netease, path: "/api/toplist/detail", timeout: 10) { root, error in
            guard let root, let list = root["list"] as? [[String: Any]] else {
                completion(nil, error ?? "排行榜获取失败")
                return
            }
            completion(list.compactMap {
                Self.summary($0, coverKeys: ["coverImgUrl", "coverImageUrl", "iconImageUrl"])
            }, nil)
        }
    }

    /// 歌单广场
    func fetchPlaylistSquare(cat: String = "全部",
                             order: String = "hot",
                             limit: Int = 24,
                             completion: @escaping ([PlaylistSummary]?, String?) -> Void) {
        // 网易云把「最新」这一档关了：order=new 照样回 code 200，但 playlists 是空数组
        // （实测 2026-12：hot 回 24 条 81KB，new 回 0 条 65B）。
        // 所以「最新」改吃每天的推荐池，至少点了有真东西；推荐也空就退回最热，
        // 不让整块广场变成一片空白。
        if order == "new" {
            fetchRecommendPlaylists(limit: limit) { list, error in
                if let list, !list.isEmpty {
                    completion(list, nil)
                } else {
                    self.fetchPlaylistSquare(cat: cat, order: "hot", limit: limit, completion: completion)
                }
            }
            return
        }

        let encodedCat = cat.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? cat
        requestJSON(channel: .netease,
                    path: "/api/playlist/list?cat=\(encodedCat)&order=\(order)&limit=\(limit)",
                    timeout: 10) { root, error in
            guard let root, let list = root["playlists"] as? [[String: Any]] else {
                completion(nil, error ?? "歌单广场获取失败")
                return
            }
            completion(list.compactMap { Self.summary($0, coverKeys: ["coverImgUrl", "picUrl"]) }, nil)
        }
    }

    /// 新歌速递
    func fetchNewSongs(limit: Int = 12, completion: @escaping ([Song]?, String?) -> Void) {
        requestJSON(channel: .netease,
                    path: "/api/personalized/newsong?limit=\(limit)",
                    timeout: 10) { root, error in
            guard let root, let list = root["result"] as? [[String: Any]] else {
                completion(nil, error ?? "新歌获取失败")
                return
            }
            var songs: [Song] = []
            for item in list {
                if let inner = item["song"] as? [String: Any] {
                    if var song = self.mapSong(inner) {
                        if song.coverURL == nil, let pic = item["picUrl"] as? String {
                            song.coverURL = pic
                        }
                        songs.append(song)
                    }
                } else if let song = self.mapSong(item) {
                    songs.append(song)
                }
            }
            completion(songs, songs.isEmpty ? "新歌获取失败" : nil)
        }
    }

    private static func summary(_ dict: [String: Any], coverKeys: [String]) -> PlaylistSummary? {
        guard let id = intValue(dict["id"]) else { return nil }
        let name = (dict["name"] as? String) ?? (dict["title"] as? String) ?? "歌单"
        var cover = ""
        for key in coverKeys {
            if let value = dict[key] as? String, !value.isEmpty {
                cover = value
                break
            }
        }
        var creator = ""
        if let person = dict["creator"] as? [String: Any] {
            creator = (person["nickname"] as? String) ?? (person["name"] as? String) ?? ""
        } else if let person = dict["creator"] as? String {
            creator = person
        }

        return PlaylistSummary(id: String(id),
                               name: name,
                               cover: cover,
                               playCount: intValue(dict["playCount"]) ?? 0,
                               trackCount: intValue(dict["trackCount"]) ?? 0,
                               creator: creator)
    }

    // MARK: - 歌词

    func fetchLyric(songID: String, completion: @escaping (String?) -> Void) {
        attemptLyric(channels, index: 0, songID: songID, completion: completion)
    }

    private func attemptLyric(_ list: [Channel],
                              index: Int,
                              songID: String,
                              completion: @escaping (String?) -> Void) {
        guard index < list.count else {
            completion(nil)
            return
        }
        let channel = list[index]
        let path: String
        switch channel {
        case .netease:
            path = "/api/song/lyric?id=\(songID)&lv=-1&kv=-1&tv=-1"
        case .wow:
            path = "/lyric?id=\(songID)"
        }

        requestJSON(channel: channel, path: path, timeout: 8) { [weak self] root, _ in
            if let text = Self.extractLyric(root), !text.isEmpty {
                completion(text)
                return
            }
            self?.attemptLyric(list, index: index + 1, songID: songID, completion: completion)
        }
    }

    private static func extractLyric(_ root: [String: Any]?) -> String? {
        guard let root else { return nil }
        if let lrc = root["lrc"] as? [String: Any],
           let text = lrc["lyric"] as? String, !text.isEmpty {
            return text
        }
        if let text = root["lyric"] as? String, !text.isEmpty {
            return text
        }
        return nil
    }

    // MARK: - 内部

    /// 接口 JSON 的短期缓存。
    ///
    /// 全局 `Net.session` 的策略是「一律不走缓存」——对取播放地址是对的（地址有时效），
    /// 但对歌单详情这种内容几分钟都不会变的东西，来回切一次歌单就要重下几十上百 KB。
    /// 这里只给显式传了 `cacheSeconds` 的调用吃缓存，其余行为一点不变。
    private static var jsonCache: [String: (savedAt: Date, json: [String: Any])] = [:]
    private static let jsonCacheLock = NSLock()

    private static func jsonCacheGet(_ key: String, maxAge: TimeInterval) -> [String: Any]? {
        guard maxAge > 0 else { return nil }
        jsonCacheLock.lock()
        defer { jsonCacheLock.unlock() }
        guard let hit = jsonCache[key] else { return nil }
        guard Date().timeIntervalSince(hit.savedAt) <= maxAge else {
            jsonCache.removeValue(forKey: key)
            return nil
        }
        return hit.json
    }

    private static func jsonCachePut(_ key: String, _ json: [String: Any]) {
        jsonCacheLock.lock()
        defer { jsonCacheLock.unlock() }
        // 够放几十个歌单就行，别让它悄悄长成内存泄漏
        if jsonCache.count > 120 { jsonCache.removeAll(keepingCapacity: true) }
        jsonCache[key] = (Date(), json)
    }

    // MARK: - 搜索错开

    private static let staggerLock = NSLock()
    private static var staggerSeq = 0

    /// 每次搜索往后错一档（0.15 秒 × 0~5），把一批并发搜索摊成错开的几发。
    /// QQ 那边是真串行排队（那边接口更脆），网易云这边只做错开——它的接口对并发
    /// 宽容一些，但实测连打十几个之后同样会开始回空，全并发没有好处。
    private static func nextSearchStagger() -> Double {
        staggerLock.lock()
        defer { staggerLock.unlock() }
        let value = Double(staggerSeq) * 0.15
        staggerSeq = (staggerSeq + 1) % 6
        return value
    }

    private func requestJSON(channel: Channel,
                             path: String,
                             timeout: TimeInterval,
                             cacheSeconds: TimeInterval = 0,
                             completion: @escaping ([String: Any]?, String?) -> Void) {
        let base: String
        switch channel {
        case .netease:
            base = Self.neteaseBase
        case .wow(let host):
            base = host.hasSuffix("/") ? String(host.dropLast()) : host
        }

        guard let url = URL(string: base + path) else {
            completion(nil, "地址无效")
            return
        }

        // 歌单这类内容十分钟内不会变，命中就直接回，省一次往返
        let cacheKey = base + path
        if let hit = Self.jsonCacheGet(cacheKey, maxAge: cacheSeconds) {
            completion(hit, nil)
            return
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue(Self.mobileUA, forHTTPHeaderField: "User-Agent")
        if case .netease = channel {
            request.setValue(Self.neteaseBase, forHTTPHeaderField: "Referer")
            request.setValue("os=ios; appver=8.10.90;", forHTTPHeaderField: "Cookie")
        }

        Net.session.dataTask(with: request) { data, _, error in
            DispatchQueue.main.async {
                if let error {
                    let ns = error as NSError
                    let text = ns.code == NSURLErrorTimedOut ? "请求超时" : error.localizedDescription
                    completion(nil, "网络错误：\(text)")
                    return
                }
                guard let data,
                      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    completion(nil, "返回内容无法解析")
                    return
                }
                if cacheSeconds > 0 { Self.jsonCachePut(cacheKey, root) }
                completion(root, nil)
            }
        }.resume()
    }

    private func mapSong(_ dict: [String: Any]) -> Song? {
        guard let songID = Self.intValue(dict["id"]) else { return nil }
        let title = dict["name"] as? String ?? "未知歌曲"

        // 新接口用 ar，官方老接口用 artists（数组）
        var artist = ""
        if let ar = dict["ar"] as? [[String: Any]] {
            artist = ar.compactMap { $0["name"] as? String }.joined(separator: " / ")
        } else if let artists = dict["artists"] as? [[String: Any]] {
            artist = artists.compactMap { $0["name"] as? String }.joined(separator: " / ")
        }
        if artist.isEmpty { artist = "未知歌手" }

        // 新接口用 al，老接口用 album
        var albumName = ""
        var picUrl: String?
        if let al = dict["al"] as? [String: Any] {
            albumName = al["name"] as? String ?? ""
            picUrl = al["picUrl"] as? String
        } else if let album = dict["album"] as? [String: Any] {
            albumName = album["name"] as? String ?? ""
            picUrl = album["picUrl"] as? String
        }

        // 新接口 dt，老接口 duration，都是毫秒
        var seconds: Double = 0
        if let dt = Self.intValue(dict["dt"]), dt > 0 {
            seconds = Double(dt) / 1000.0
        } else if let dur = Self.intValue(dict["duration"]), dur > 0 {
            seconds = Double(dur) / 1000.0
        }

        return Song(id: "wy_\(songID)",
                    title: title,
                    artist: artist,
                    album: albumName,
                    duration: seconds,
                    coverURL: picUrl,
                    source: "网易云",
                    sourceKey: "wy",
                    songmid: String(songID))
    }

    // MARK: - 网易云短链

    /// 从一段分享文案里挑出第一个 http(s) 链接。
    /// 老板常常把 App 的整段分享文字直接粘进来，里面除了链接还有一堆中文，
    /// 所以这里只认 ASCII 的链接本体，碰到中文就截断。
    static func firstLink(in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: "https?://[A-Za-z0-9\\.\\-_\\?=&/%#:~\\+]+") else {
            return nil
        }
        let range = NSRange(location: 0, length: (text as NSString).length)
        guard let match = regex.firstMatch(in: text, range: range) else { return nil }
        return (text as NSString).substring(with: match.range)
    }

    /// 网易云分享出来的短链（163cn.tv 那类）本身不带歌单 id，
    /// 得跟一次跳转，从落地地址 /playlist?id=xxx 里把 id 抠回来
    func resolvePlaylistID(fromShortLink link: String, completion: @escaping (String?) -> Void) {
        guard let url = URL(string: link) else {
            completion(nil)
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148",
            forHTTPHeaderField: "User-Agent"
        )
        Net.session.dataTask(with: request) { _, response, _ in
            let landed = response?.url?.absoluteString ?? ""
            let id = LikedView.extractPlaylistID(from: landed)
            DispatchQueue.main.async { completion(id) }
        }.resume()
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let int = value as? Int { return int }
        if let string = value as? String { return Int(string) }
        return nil
    }
}

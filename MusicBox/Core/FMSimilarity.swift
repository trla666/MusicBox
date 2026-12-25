import Foundation

/// 用「公开歌单的同框关系」算歌与歌的相似。
///
/// 原理很朴素：两首歌老是出现在同一批歌单里，它们就算一路货色。
/// 在没有账号、没有平台推荐接口的前提下，这是唯一能拿到
/// **跨歌手但同风格** 候选的办法，比「一直顺着同一个歌手搜」强一个档。
///
/// 索引只在本地：首次进 FM 时拉十几张歌单建一次，之后缓存 7 天。
final class FMSimilarity {
    static let shared = FMSimilarity()

    struct Entry: Codable {
        var id: String
        var title: String
        var artist: String
        var album: String
        var cover: String
        var duration: Double
    }

    struct Snapshot: Codable {
        var builtAt: Double
        /// 歌单 id → 歌 key 列表（保留歌单里的顺序）
        var playlists: [String: [String]]
        /// 歌 key → 歌
        var songs: [String: Entry]
        /// 过滤规则版本。词表一改就 +1，旧缓存自动作废重建——
        /// 不然脏索引会一直躺在磁盘上，改完代码也听不出变化（2026-12-25 加的）
        var filterVersion: Int?
    }

    private var snapshot: Snapshot?
    private var building = false
    private var waiting: [() -> Void] = []
    private let ioQueue = DispatchQueue(label: "trla.fm.similarity")

    /// 7 天过期：歌单会变，但没必要天天拉
    private let ttl: TimeInterval = 7 * 24 * 3600

    var isReady: Bool {
        guard let snapshot else { return false }
        return !snapshot.songs.isEmpty
    }

    var songCount: Int { snapshot?.songs.count ?? 0 }
    var playlistCount: Int { snapshot?.playlists.count ?? 0 }

    var ageInDays: Int {
        guard let built = snapshot?.builtAt else { return -1 }
        return Int((Date().timeIntervalSince1970 - built) / 86400)
    }

    private var cacheURL: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("fm-similarity.json")
    }

    private init() {
        loadCache()
    }

    // MARK: - 建索引

    /// 索引可用就直接回调；过期或没有就后台重建，建完再回调。
    /// 页面不该等它——先按歌手扩散跑着，索引好了下一轮自动用上。
    func prepare(completion: (() -> Void)? = nil) {
        if isReady, let built = snapshot?.builtAt,
           Date().timeIntervalSince1970 - built < ttl {
            completion?()
            return
        }
        if let completion { waiting.append(completion) }
        guard !building else { return }
        building = true

        Diagnostics.log("FM", "开始建相似度索引")
        collectPlaylistIDs { [weak self] ids in
            guard let self else { return }
            guard !ids.isEmpty else {
                self.finishBuild(nil)
                return
            }
            // 12 张歌单 × 60 首就够铺开风格了。原来是 18 × 120，
            // 建索引要连下二十来个歌单、上千首歌的元数据，费流量也费时间。
            self.fetchPlaylists(Array(ids.prefix(12)), at: 0, acc: [])
        }
    }

    /// 先攒歌单 id：官方推荐 + 几个风格词各搜一点，尽量铺开风格
    private func collectPlaylistIDs(_ done: @escaping ([String]) -> Void) {
        var ordered: [String] = []
        var seen = Set<String>()
        let lock = NSLock()
        let group = DispatchGroup()

        func add(_ items: [MusicSearchService.PlaylistSummary]) {
            lock.lock()
            for item in items where seen.insert(item.id).inserted {
                ordered.append(item.id)
            }
            lock.unlock()
        }

        group.enter()
        MusicSearchService.shared.fetchRecommendPlaylists(limit: 10) { list, _ in
            add(list ?? [])
            group.leave()
        }

        // 搜索词不能带「轻音乐」：那一路捞回来的整张歌单都是纯音乐，
        // 建进索引就等着电台一路推纯音乐（2026-12-25 换成摇滚）
        for word in ["华语流行", "电子", "说唱", "摇滚", "民谣", "R&B"] {
            group.enter()
            MusicSearchService.shared.searchPlaylists(keyword: word, limit: 3, offset: 0) { list, _, _ in
                add(Array((list ?? []).prefix(2)))
                group.leave()
            }
        }

        group.notify(queue: .main) {
            done(ordered)
        }
    }

    /// 串行拉歌单，每次隔 0.35 秒：建索引是后台活，不该把接口打急
    private func fetchPlaylists(_ ids: [String],
                                at index: Int,
                                acc: [MusicSearchService.PlaylistFetch]) {
        guard index < ids.count else {
            finishBuild(acc)
            return
        }
        MusicSearchService.shared.fetchPlaylist(id: ids[index], maxTracks: 60) { [weak self] fetch, error in
            guard let self else { return }
            var next = acc
            if let fetch, !fetch.songs.isEmpty {
                next.append(fetch)
            } else if let error {
                Diagnostics.error("FM", "歌单 \(ids[index]) 拉取失败：\(error)")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                self.fetchPlaylists(ids, at: index + 1, acc: next)
            }
        }
    }

    private func finishBuild(_ fetches: [MusicSearchService.PlaylistFetch]?) {
        building = false

        guard let fetches, !fetches.isEmpty else {
            Diagnostics.error("FM", "索引没建起来（歌单全没拉到），先把缓存留着")
            flushWaiting()
            return
        }

        var playlists: [String: [String]] = [:]
        var songs: [String: Entry] = [:]

        for (index, fetch) in fetches.enumerated() {
            // 整张歌单就是「翻唱合集」「纯音乐精选」「车载」「抖音热歌」这种，直接不收：
            // 从里面取出来的歌，一整页都是同类，推荐会自我放大
            if SongNoise.isNoisyPlaylist(fetch.name) {
                Diagnostics.log("FM", "跳过噪声歌单《\(fetch.name)》")
                continue
            }

            var keys: [String] = []
            // 每张歌单最多取 60 首，控制索引体积（60 首已经足够判断同框了）
            for song in fetch.songs.prefix(60) {
                guard !song.title.isEmpty, !song.artist.isEmpty else { continue }
                // 歌名或歌手带「cover / 翻自 / 伴奏 / 纯音乐 / DJ / remix」这类词的不进索引，
                // 进了就会被当成正常候选推出去
                guard !SongNoise.isNoisy(title: song.title, artist: song.artist) else { continue }
                let key = Self.key(title: song.title, artist: song.artist)
                keys.append(key)
                if songs[key] == nil {
                    songs[key] = Entry(id: song.id,
                                       title: song.title,
                                       artist: song.artist,
                                       album: song.album,
                                       cover: song.coverURL ?? "",
                                       duration: song.duration)
                }
            }
            if !keys.isEmpty {
                playlists["p\(index)"] = keys
            }
        }

        let snap = Snapshot(builtAt: Date().timeIntervalSince1970,
                            playlists: playlists,
                            songs: songs,
                            filterVersion: Self.filterVersion)
        snapshot = snap
        persist(snap)
        Diagnostics.ok("FM", "索引就绪：\(playlists.count) 张歌单 / \(songs.count) 首")
        flushWaiting()
    }

    private func flushWaiting() {
        let callbacks = waiting
        waiting.removeAll()
        callbacks.forEach { $0() }
    }

    // MARK: - 查询

    /// 跟这首「同框」的歌：跨歌手、同风格。
    /// 找不到（这首不在索引里）就返回空，调用方自己退回歌手扩散。
    func similar(to song: Song, limit: Int = 24) -> [Song] {
        guard let snapshot else { return [] }
        let key = Self.key(title: song.title, artist: song.artist)

        var hits: [String: Int] = [:]
        for (_, keys) in snapshot.playlists {
            guard keys.contains(key) else { continue }
            for other in keys where other != key {
                hits[other, default: 0] += 1
            }
        }
        guard !hits.isEmpty else { return [] }

        // 以前是「按共现次数取前 N」，同一首种子每次都回同一批歌，
        // 听感就是「翻来覆去就那几首」。现在头一小段最相关的固定住，
        // 其余从一个更大的池子里每次重新抽：相关度还在，但不再每次都一样。
        let sorted = hits.sorted { $0.value > $1.value }
        let window = min(sorted.count, max(limit * 2, 60))
        let head = Array(sorted.prefix(window))
        let anchorCount = max(2, limit / 4)
        let anchors = Array(head.prefix(anchorCount))
        let rest = Array(head.dropFirst(anchorCount)).shuffled()
        let ranked = Array((anchors + rest).prefix(limit))
        return ranked.compactMap { pair -> Song? in
            guard let entry = snapshot.songs[pair.key] else { return nil }
            guard !(entry.title == song.title && entry.artist == song.artist) else { return nil }
            guard !SongNoise.isNoisy(title: entry.title, artist: entry.artist) else { return nil }
            return Song(id: entry.id,
                        title: entry.title,
                        artist: entry.artist,
                        album: entry.album,
                        duration: entry.duration,
                        coverURL: entry.cover.isEmpty ? nil : entry.cover,
                        source: "网易云",
                        sourceKey: "wy")
        }
    }

    /// 冷启动没种子时，直接从索引池里捞一批（按歌手打散）
    func pool(limit: Int = 60) -> [Song] {
        guard let snapshot else { return [] }
        var artistCount: [String: Int] = [:]
        var picks: [Song] = []
        for entry in snapshot.songs.values.shuffled() {
            guard picks.count < limit else { break }
            guard artistCount[entry.artist, default: 0] < 2 else { continue }
            guard !SongNoise.isNoisy(title: entry.title, artist: entry.artist) else { continue }
            artistCount[entry.artist, default: 0] += 1
            picks.append(Song(id: entry.id,
                              title: entry.title,
                              artist: entry.artist,
                              album: entry.album,
                              duration: entry.duration,
                              coverURL: entry.cover.isEmpty ? nil : entry.cover,
                              source: "网易云",
                              sourceKey: "wy"))
        }
        return picks
    }

    // MARK: - 缓存

    private func persist(_ snap: Snapshot) {
        let url = cacheURL
        ioQueue.async {
            guard let data = try? JSONEncoder().encode(snap) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    private func loadCache() {
        guard let data = try? Data(contentsOf: cacheURL),
              let snap = try? JSONDecoder().decode(Snapshot.self, from: data) else { return }
        guard snap.filterVersion == Self.filterVersion else {
            // 旧规则建的索引里全是翻唱和纯音乐，留着只会继续推脏歌
            try? FileManager.default.removeItem(at: cacheURL)
            Diagnostics.log("FM", "旧索引（过滤规则 v\(snap.filterVersion ?? 0)）作废，下次开台重建")
            return
        }
        snapshot = snap
        Diagnostics.log("FM", "索引缓存命中：\(snap.playlists.count) 张 / \(snap.songs.count) 首")
    }

    /// 噪声过滤规则的版本号。改词表就 +1，让旧索引自动作废
    static let filterVersion = 2

    // MARK: - key

    static func key(title: String, artist: String) -> String {
        "\(normalize(title))|\(normalize(artist))"
    }

    private static func normalize(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "　", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// 翻版 / 伴奏 / 纯音乐的识别。
///
/// 词表跟内置音源脚本 v12 的 KUWO_NOISE 同一套口径：那边管「能不能拿来当这首播」，
/// 这边管「能不能进推荐池」，两边判断标准得一致，不然一边拒一边收。
///
/// 老板 2026-12-25 的原话：「听了一首纯音乐就一直给我推纯音乐的，
/// 听了一首歌就一直给我推他的翻版歌，那些翻版的质量是真的差」。
enum SongNoise {

    /// 出现在歌名或歌手名里，基本可以断定是翻版、伴奏或劣质录音
    static let words = ["cover", "翻自", "翻唱", "伴奏", "纯音乐", "钢琴版", "吉他版",
                        "8bit", "dj", "remix", "铃声", "清唱", "片段", "串烧", "合辑",
                        "demo", "抖音", "ktv", "live", "现场", "乐器", "升调", "降调",
                        "加速版", "慢速版", "鬼畜", "恶搞", "搞笑版",
                        // 2026-12-25 实测补的：网易云搜「晴天」「七里香」，前 30 条
                        // 一个周杰伦原版都没有，全是下面这些打扮成原曲的货色 ——
                        // 「晴天 (原唱 周杰伦) / RyaVocal」「七里香 (女声版)」「七里香 (MV版)」
                        // 「晴天 (钢琴版) [原唱: 周杰伦]」「小半 （0.9x）（ll remix）」
                        "原唱", "女声", "男声", "童声", "mv版", "mv ", "交响", "纯享",
                        "器乐", "无人声", "哼唱", "副歌", "剪辑", "拼接", "剪接",
                        "倍速", "0.8x", "0.9x", "1.1x", "1.2x", "slowed", "sped",
                        "nightcore", "tribute", "致敬", "怀旧版", "回忆版", "电音", "舞曲",
                        // 又一批实测撞出来的：搜《稻香》能撞到「稻香(治愈版) / 周杰伦. /
                        // 街道办GDC/欧阳耀莹.」——歌名主体一样、歌手字段里塞着「周杰伦」，
                        // 只有时长差 103 秒才拦得住。时长一样的同类条目就漏过去了
                        "治愈", "助眠", "重制", "电台版", "女版", "男版", "双声道", "环绕", "8d", "hires",
                        // 2026-12-25 拿 QQ 网关实测跨源匹配时撞出来的：`消愁 / 毛不易` 命中
                        // 「消愁 (Live)」、`烟火里的尘埃 / 华晨宇` 命中
                        // 「烟火里的尘埃 (2014北京火星演唱会)」—— 这两条都不含 live/现场，
                        // 偏偏「演唱会」这种写法在词表里没有，就漏过去了
                        "演唱会", "音乐会", "巡演", "音乐节", "不插电", "unplugged",
                        "acoustic", "混音", "medley", "大合唱", "串烧版", "现场版"]

    /// 歌单名里出现这些词，整张不要（拿出来的整页都是同类，会自我放大）
    static let playlistWords = ["翻唱", "翻自", "cover", "纯音乐", "轻音乐", "钢琴",
                                "车载", "抖音", "合辑", "串烧", "dj", "remix", "伴奏",
                                "ktv", "白噪音", "bgm", "8d", "8bit", "助眠", "冥想"]

    /// 纯音乐的标志词。这里只用于「别一路推下去」，不是禁掉纯音乐——
    /// 老板自己点一首钢琴曲当然要能放
    static let instrumentalWords = ["纯音乐", "轻音乐", "钢琴", "吉他", "白噪音", "纯音",
                                    "instrumental", "piano", "guitar", "bgm", "八音盒",
                                    "口琴", "古筝", "二胡", "葫芦丝", "长笛", "大提琴", "小提琴"]

    static func isNoisy(title: String, artist: String) -> Bool {
        let t = title.lowercased()
        let a = artist.lowercased()
        return words.contains { t.contains($0) || a.contains($0) }
    }

    static func isNoisyPlaylist(_ name: String) -> Bool {
        let n = name.lowercased()
        return playlistWords.contains { n.contains($0) }
    }

    static func isInstrumental(title: String, artist: String) -> Bool {
        let t = title.lowercased()
        let a = artist.lowercased()
        return instrumentalWords.contains { t.contains($0) || a.contains($0) }
    }
}

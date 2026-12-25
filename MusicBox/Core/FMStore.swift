import Foundation
import Combine

/// FM 的口味账本。
///
/// 三条底线：
/// 1. **点赞不等于收藏**：这里记的东西不进任何歌单，也不影响「我喜欢」，
///    只喂 FM 的推荐权重。
/// 2. **不喜欢只作用到这一首**，绝不因为一首歌把一个歌手整体压下去——
///    那种做法听两天就把人筛成只剩几首歌了。
/// 3. 全在本地，不上传。
final class FMStore: ObservableObject {
    static let shared = FMStore()

    struct LikeEntry: Codable {
        var title: String
        var artist: String
        /// 被点过几次赞（同一首重复点会累加，越点越重）
        var count: Int
        var at: Double
    }

    struct Ledger: Codable {
        var liked: [String: LikeEntry] = [:]
        /// songID → 点不喜欢的时刻。只排这一首。
        var disliked: [String: Double] = [:]
        /// 歌手权重：只有点赞会加，不喜欢永远不碰它
        var artistBoost: [String: Int] = [:]
    }

    @Published private(set) var liked: [String: LikeEntry] = [:]
    @Published private(set) var disliked: [String: Double] = [:]
    @Published private(set) var artistBoost: [String: Int] = [:]

    private let defaultsKey = "trla.fm.ledger"
    private let ioQueue = DispatchQueue(label: "trla.fm.ledger")

    private init() {
        load()
    }

    // MARK: - 查询

    func isLiked(_ songID: String) -> Bool { liked[songID] != nil }
    func isDisliked(_ songID: String) -> Bool { disliked[songID] != nil }

    /// 歌手的热度：点赞次数，用来决定从谁身上扩散
    func boost(for artist: String) -> Int {
        guard !artist.isEmpty else { return 0 }
        return artistBoost[artist] ?? 0
    }

    var likedCount: Int { liked.count }
    var dislikedCount: Int { disliked.count }

    /// 起播种子：点赞最多的歌手优先
    func seedArtists(limit: Int = 3) -> [String] {
        artistBoost
            .filter { $0.value > 0 && !$0.key.isEmpty }
            .sorted { $0.value > $1.value }
            .prefix(limit)
            .map { $0.key }
    }

    // MARK: - 写入

    /// 点赞 / 取消点赞（再点一次就撤）
    func toggleLike(_ song: Song) {
        if liked[song.id] != nil {
            unreact(song)
            Diagnostics.log("FM", "取消点赞 \(song.title) - \(song.artist)")
        } else {
            like(song)
            Diagnostics.ok("FM", "点赞 \(song.title) - \(song.artist)")
        }
    }

    func like(_ song: Song) {
        var entry = liked[song.id]
            ?? LikeEntry(title: song.title, artist: song.artist, count: 0, at: 0)
        entry.count += 1
        entry.at = Date().timeIntervalSince1970
        entry.title = song.title
        entry.artist = song.artist
        liked[song.id] = entry

        if !song.artist.isEmpty {
            artistBoost[song.artist, default: 0] += 1
        }
        // 人改主意了：之前点过的不喜欢顺带撤掉
        disliked.removeValue(forKey: song.id)
        save()
    }

    /// 不喜欢 / 撤销（再点一次就撤）。统一入口，锁屏和 App 内都走这里。
    func toggleDislike(_ song: Song) {
        if disliked[song.id] != nil {
            unreact(song)
            Diagnostics.log("FM", "撤销不喜欢 \(song.title)")
        } else {
            dislike(song)
            Diagnostics.ok("FM", "不喜欢 \(song.title) - \(song.artist)")
        }
    }

    func dislike(_ song: Song) {
        disliked[song.id] = Date().timeIntervalSince1970
        // 只排这一首。歌手权重一个字都不动。
        liked.removeValue(forKey: song.id)
        save()
    }

    /// 把这首歌从两个名单里都摘掉（点赞→取消、不喜欢→撤销）
    private func unreact(_ song: Song) {
        if let entry = liked.removeValue(forKey: song.id), !entry.artist.isEmpty {
            let left = max(0, (artistBoost[entry.artist] ?? 0) - 1)
            if left == 0 { artistBoost.removeValue(forKey: entry.artist) }
            else { artistBoost[entry.artist] = left }
        }
        disliked.removeValue(forKey: song.id)
        save()
    }

    // MARK: - 排序与过滤

    /// 去掉点过不喜欢的
    func filterDisliked(_ songs: [Song]) -> [Song] {
        songs.filter { disliked[$0.id] == nil }
    }

    /// 按歌手热度加权打散：热度高的歌手往前，
    /// 但同一歌手整体再打一次乱，避免"整段全是同一个人"。
    func ranked(_ songs: [Song]) -> [Song] {
        guard !artistBoost.isEmpty else { return songs.shuffled() }
        var buckets: [String: [Song]] = [:]
        for song in songs {
            buckets[song.artist, default: []].append(song)
        }
        // 桶的顺序按 boost 排，但每位歌手先加一个 0~3 的随机扰动。
        // 完全按 boost 排的话，点赞集中的那几位会永远占住前排（同一位歌手还被
        // artistCap 限到 2 首，剩下的位置全被他们邻居占满），整批听下来就是
        // 「老是这几个人」。扰动分数必须先算好存进字典——直接在 sorted 闭包里
        // 取随机数会违反严格弱序，排序结果不可靠
        var jitter: [String: Int] = [:]
        for key in buckets.keys {
            jitter[key] = boost(for: key) + Int.random(in: 0...3)
        }
        let keys = buckets.keys.sorted { (jitter[$0] ?? 0) > (jitter[$1] ?? 0) }
        var ordered: [Song] = []
        for key in keys {
            ordered.append(contentsOf: (buckets[key] ?? []).shuffled())
        }
        return ordered
    }

    // MARK: - 落盘

    private func save() {
        let ledger = Ledger(liked: liked, disliked: disliked, artistBoost: artistBoost)
        ioQueue.async {
            guard let data = try? JSONEncoder().encode(ledger) else { return }
            UserDefaults.standard.set(data, forKey: self.defaultsKey)
        }
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let ledger = try? JSONDecoder().decode(Ledger.self, from: data) else { return }
        liked = ledger.liked
        disliked = ledger.disliked
        artistBoost = ledger.artistBoost
        Diagnostics.log("FM", "账本读取完毕：赞 \(liked.count) 首，不喜欢 \(disliked.count) 首")
    }
}

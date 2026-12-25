import Foundation

/// GD 音乐台（music.gdstudio.xyz）公开聚合接口。
///
/// 2026-12-24 实测：这套接口现在只放开了三家 —— `netease` / `joox` / `bilibili`；
/// `tencent`、`kuwo`、`kugou`、`migu`、`tidal`、`qobuz`、`apple`、`ytmusic`
/// 一律回 `Value of source is not supported`。所以 **QQ 这条它救不了**，
/// QQ / 酷我 / 酷狗仍然交给洛雪脚本兜底，这里只负责把网易云做成正版源。
///
/// 网易云这一家给的是真货，实测两个数：
/// - 320k：《暗星 (Live)》20,161,965 字节，504 秒 × 320k 分毫不差；
/// - `br=999`：1624kbps 的 FLAC，102,351,692 字节。
///
/// 而且响应里直接带 `size` 和 `br`：拿地址的那一刻就知道它是不是占位音，
/// 比事后用 Content-Range 反推更早一步，也不用多发一次 HEAD。
///
/// 三条纪律都是实测踩出来的：
/// 1. 请求必须串行、留最小间隔 —— 密集打会吃 Cloudflare 1015（真被拦过）；
/// 2. 连续失败就冷却，别让每次播放都先去撞一遍墙再等超时；
/// 3. 直链路径里带时间戳，会过期，缓存只能按分钟级算。
final class GdStudioService {

    static let shared = GdStudioService()

    // MARK: - 对外类型

    struct Track {
        let id: String
        let title: String
        let artist: String
        let album: String
    }

    struct Stream {
        let url: String
        /// 服务端报的码率，1624 表示 FLAC 无损
        let br: Int
        /// 服务端报的字节数，0 表示它没给
        let size: Int
    }

    enum Failure: String {
        case disabled    = "GD 音乐台已关闭"
        case cooling     = "GD 音乐台刚失败过，冷却中"
        case unsupported = "这家平台 GD 音乐台没开"
        case limited     = "GD 音乐台限流"
        case empty       = "GD 音乐台没给地址"
        case broken      = "GD 音乐台返回异常"
        case offline     = "连不上 GD 音乐台"
    }

    // MARK: - 状态

    private static let base = "https://music-api.gdstudio.xyz/api.php"
    private static let enabledKey = "trla.gd.enabled"
    private static let streamTTL: TimeInterval = 20 * 60
    private static let cooldown: TimeInterval = 3 * 60
    private static let minGap: TimeInterval = 0.45

    private let queue = DispatchQueue(label: "trla.gdstudio", qos: .utility)
    private let lock = NSLock()
    private var lastFire = Date.distantPast
    private var failStreak = 0
    private var coolingUntil: Date?
    private var streamCache: [String: (stream: Stream, at: Date)] = [:]

    /// 设置页的开关。关掉就纯走洛雪脚本，一行代码都不碰网络。
    var isEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: Self.enabledKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: Self.enabledKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.enabledKey)
            if newValue { resetCooldown() }
        }
    }

    /// 现在能不能试
    var isReady: Bool {
        guard isEnabled else { return false }
        lock.lock(); defer { lock.unlock() }
        if let until = coolingUntil, until > Date() { return false }
        return true
    }

    /// 设置页那行的副标题
    var statusText: String {
        if !isEnabled { return "已关闭 · 网易云改走音源脚本" }
        lock.lock()
        let until = coolingUntil
        let streak = failStreak
        lock.unlock()
        if let until, until > Date() {
            let mins = max(1, Int(ceil(until.timeIntervalSinceNow / 60)))
            return "刚失败 \(streak) 次，冷却 \(mins) 分钟"
        }
        return "网易云 320k / 无损"
    }

    // MARK: - 搜索

    /// 在网易云里搜。返回的 id 可以直接拿去 `stream(neteaseID:)`。
    func searchNetease(_ keyword: String, limit: Int = 8,
                       completion: @escaping ([Track]) -> Void) {
        let items = ["types": "search", "source": "netease", "name": keyword,
                     "count": "\(limit)", "pages": "1"]
        get(items) { data, failure in
            guard let data,
                  let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]],
                  !list.isEmpty else {
                if let failure { Diagnostics.error("GD", "搜索失败：\(failure.rawValue)") }
                completion([])
                return
            }
            let tracks = list.compactMap { item -> Track? in
                guard let id = Self.stringValue(item["id"]), !id.isEmpty,
                      let name = Self.stringValue(item["name"]), !name.isEmpty else { return nil }
                let artist = (item["artist"] as? [String])?.joined(separator: "/") ?? ""
                return Track(id: id, title: name, artist: artist,
                             album: Self.stringValue(item["album"]) ?? "")
            }
            completion(tracks)
        }
    }

    // MARK: - 取地址

    /// 已知网易云 id，直接换直链。
    func stream(neteaseID id: String, preferFLAC: Bool,
                completion: @escaping (Stream?, Failure?) -> Void) {
        guard !id.isEmpty else { completion(nil, .empty); return }
        let br = preferFLAC ? "999" : "320"
        let key = "netease|\(id)|\(br)"

        lock.lock()
        let hit = streamCache[key]
        lock.unlock()
        if let hit, Date().timeIntervalSince(hit.at) < Self.streamTTL {
            completion(hit.stream, nil)
            return
        }

        let items = ["types": "url", "source": "netease", "id": id, "br": br]
        get(items) { [weak self] data, failure in
            guard let self else { return }
            guard let data,
                  let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let url = Self.stringValue(root["url"]), !url.isEmpty else {
                completion(nil, failure ?? .empty)
                return
            }
            let stream = Stream(url: url,
                                br: (root["br"] as? NSNumber)?.intValue ?? 0,
                                size: (root["size"] as? NSNumber)?.intValue ?? 0)
            self.lock.lock()
            self.streamCache[key] = (stream, Date())
            self.lock.unlock()
            Diagnostics.ok("GD", "网易云 \(id) → \(stream.br)kbps / \(stream.size) 字节")
            completion(stream, nil)
        }
    }

    /// 手里只有歌名歌手（QQ / 酷我 / 酷狗的歌就是这种情况）：先搜再取。
    /// 只有「同名」或「互相包含」才算命中，宁可认不出来也不认错。
    func resolveBySong(title: String, artist: String, preferFLAC: Bool,
                       completion: @escaping (Stream?, String?, Failure?) -> Void) {
        let mainArtist = artist
            .components(separatedBy: CharacterSet(charactersIn: "/&、,;"))
            .first?
            .trimmingCharacters(in: .whitespaces) ?? artist
        let keyword = (mainArtist.isEmpty || mainArtist == "未知歌手") ? title : "\(title) \(mainArtist)"

        searchNetease(keyword) { [weak self] tracks in
            guard let self else { return }
            guard !tracks.isEmpty else { completion(nil, nil, .empty); return }

            let target = Self.matchKey(title)
            var exact: Track?
            var loose: Track?
            var rejected = 0
            for track in tracks {
                // 标题里带「原唱」「伴奏」「女声版」「MV 版」「0.9x」这类字的，
                // 等于自己承认不是原版，直接不收（词表见 SongNoise）。
                // 2026-12-25 实测：网易云搜「晴天」排头的就是「晴天 (原唱 周杰伦)」，
                // 这种条目连歌手字段都可能被填成原唱者，只靠歌手比对挡不住。
                guard !SongNoise.isNoisy(title: track.title, artist: track.artist) else {
                    rejected += 1
                    continue
                }
                // 歌名对上还不够：QQ 的《暗星》和网易云某个同名翻唱在搜索结果里是邻居，
                // 只比歌名就会给你换一个人唱。歌手也得对得上，否则直接跳过。
                guard Self.artistMatch(artist, track.artist) else {
                    rejected += 1
                    continue
                }
                let key = Self.matchKey(track.title)
                if key == target { exact = track; break }
                if loose == nil, !key.isEmpty, key.contains(target) || target.contains(key) {
                    loose = track
                }
            }
            guard let picked = exact ?? loose else {
                if rejected > 0 {
                    Diagnostics.log("GD", "搜到 \(tracks.count) 首，歌手都对不上（挡掉 \(rejected)），不换")
                } else {
                    Diagnostics.log("GD", "搜到了 \(tracks.count) 首，但没有同名的：\(keyword)")
                }
                completion(nil, nil, .empty)
                return
            }

            Diagnostics.log("GD", "换到网易云 id=\(picked.id)《\(picked.title)》")
            self.stream(neteaseID: picked.id, preferFLAC: preferFLAC) { stream, failure in
                if stream == nil { completion(nil, picked.id, failure) }
                else { completion(stream, picked.id, nil) }
            }
        }
    }

    // MARK: - 网络

    private func get(_ items: [String: String], tries: Int = 2,
                     completion: @escaping (Data?, Failure?) -> Void) {
        guard isEnabled else { completion(nil, .disabled); return }
        if !isReady { completion(nil, .cooling); return }

        var comps = URLComponents(string: Self.base)
        comps?.queryItems = items
            .sorted { $0.key < $1.key }
            .map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = comps?.url else { completion(nil, .broken); return }

        let remaining = max(1, tries)
        queue.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let gap = Self.minGap - Date().timeIntervalSince(self.lastFire)
            self.lastFire = Date()
            self.lock.unlock()
            if gap > 0 { Thread.sleep(forTimeInterval: gap) }

            var request = URLRequest(url: url)
            request.timeoutInterval = 9
            request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) "
                             + "AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148",
                             forHTTPHeaderField: "User-Agent")
            request.setValue("https://music.gdstudio.xyz/", forHTTPHeaderField: "Referer")
            request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")

            Net.session.dataTask(with: request) { data, response, error in
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0

                if code == 400 {
                    // `Value of source is not supported`：平台没开，跟网络状况无关，
                    // 不算它的锅，不记失败、不冷却。
                    DispatchQueue.main.async { completion(nil, .unsupported) }
                    return
                }
                if code == 429 {
                    self.noteFailure()
                    if remaining > 1 {
                        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.4) {
                            self.get(items, tries: remaining - 1, completion: completion)
                        }
                    } else {
                        DispatchQueue.main.async { completion(nil, .limited) }
                    }
                    return
                }
                if let error, code == 0 {
                    self.noteFailure()
                    Diagnostics.error("GD", "网络：\(error.localizedDescription)")
                    DispatchQueue.main.async { completion(nil, .offline) }
                    return
                }
                guard code == 200, let data, !data.isEmpty else {
                    self.noteFailure()
                    DispatchQueue.main.async { completion(nil, .broken) }
                    return
                }
                self.noteSuccess()
                DispatchQueue.main.async { completion(data, nil) }
            }.resume()
        }
    }

    // MARK: - 冷却

    private func noteFailure() {
        lock.lock()
        failStreak += 1
        let streak = failStreak
        if streak >= 2 { coolingUntil = Date().addingTimeInterval(Self.cooldown) }
        lock.unlock()
        if streak >= 2 {
            Diagnostics.error("GD", "连续失败 \(streak) 次，冷却 \(Int(Self.cooldown / 60)) 分钟，这段时间走洛雪脚本")
        }
    }

    private func noteSuccess() {
        lock.lock()
        let recovered = failStreak > 0
        failStreak = 0
        coolingUntil = nil
        lock.unlock()
        if recovered { Diagnostics.ok("GD", "已恢复") }
    }

    func resetCooldown() {
        lock.lock()
        failStreak = 0
        coolingUntil = nil
        streamCache.removeAll()
        lock.unlock()
    }

    // MARK: - 小工具

    private static func stringValue(_ any: Any?) -> String? {
        if let text = any as? String { return text }
        if let number = any as? NSNumber { return number.stringValue }
        return nil
    }

    /// 比对歌名：去空格、去括号与连字符，避免「稻香 (Live)」vs「稻香」判不中
    private static func matchKey(_ text: String) -> String {
        var s = text.lowercased()
        s = s.replacingOccurrences(of: " ", with: "")
        for mark in ["(", ")", "（", "）", "[", "]", "【", "】", "《", "》", "-", "_", "·"] {
            s = s.replacingOccurrences(of: mark, with: "")
        }
        return s
    }

    /// 比对歌手：只留字母数字与汉字，去掉合唱分隔符和括号后缀。
    /// 「梦与橙」能对上「梦与橙/catti」，「周杰伦」对不上「周杰伦（翻唱）」这类冒充。
    private static func artistKey(_ text: String) -> String {
        var s = text.lowercased()
        for mark in [" ", "(", ")", "（", "）", "[", "]", "【", "】", "&", "/", "、",
                     ",", "，", "·", "-", "_", "feat", "ft."] {
            s = s.replacingOccurrences(of: mark, with: "")
        }
        return s
    }

    private static func artistMatch(_ want: String, _ got: String) -> Bool {
        let a = artistKey(want)
        let b = artistKey(got)
        guard !a.isEmpty, !b.isEmpty, a != "未知歌手" else { return false }
        return a.contains(b) || b.contains(a)
    }
}

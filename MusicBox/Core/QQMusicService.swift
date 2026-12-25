import Foundation

/// QQ 音乐搜索（公开 web 接口，无需登录）。
/// 实测 2026-12-23：
/// - `c.y.qq.com/soso/fcgi-bin/client_search_cp` 已被收紧，稳定 HTTP 500
/// - `u.y.qq.com/cgi-bin/musicu.fcg` 用 GET + `data=` 走 `DoSearchForQQMusicDesktop`
///   正常返回，一页 20 条，带 mid / 歌手 / 专辑 / 时长 —— 这才是主接口
/// - `smartbox_new.fcg` 只回 4 条，留作最后兜底
final class QQMusicService {

    static let shared = QQMusicService()

    private static let mobileUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    func search(keyword: String,
                limit: Int = 30,
                page: Int = 1,
                completion: @escaping ([Song]?, String?) -> Void) {
        musicuSearch(keyword: keyword, limit: limit, page: page) { [weak self] songs, error in
            guard let self else { return }
            if let songs, !songs.isEmpty {
                completion(songs, nil)
                return
            }

            // 官方搜索空了（多半是被风控，实测同一 IP 连打十几次就会 code=2001）：
            // 先走公共中转，它照样是 QQ 曲库、一页 20 条还带封面，比旧接口和联想接口都全
            self.vkeysSearch(keyword: keyword, limit: limit, page: page) { alt, _ in
                if let alt, !alt.isEmpty {
                    Diagnostics.ok("QQ音乐", "中转搜索拿回 \(alt.count) 首")
                    completion(alt, nil)
                    return
                }
                if let error, error.contains(Self.throttleMark) {
                    completion(nil, error)
                    return
                }
                Diagnostics.error("QQ音乐", "musicu 搜索无结果（\(error ?? "-")），退回旧接口")
                self.legacySearch(keyword: keyword, limit: limit, page: page, completion: completion)
            }
        }
    }

    /// 被限流的标记串，上层据此决定"别换接口重试，直接说人话"
    static let throttleMark = "QQ搜索限流"

    // MARK: - 搜索串行闸

    /// 同一个时刻只让一个 QQ 搜索在飞，前后至少隔 0.25 秒。
    ///
    /// 这道闸是 2026-12-25 实测逼出来的：连着并发打 21 个搜索，网关会直接回**空数组**——
    /// 注意是空数组，不是「没这首歌」，上层拿到的就是"搜不到"。
    /// 而 FM 续歌一次要打 3~4 个种子 × 2 个平台，全部并发甩出去，
    /// 等于自己把自己限流：候选池一空，电台就只能回头推那几首老歌。
    ///
    /// 串行 + 间隔之后，同样的种子能稳定拿回东西，代价是一批续歌从 0.5 秒变成两三秒，
    /// 但续歌本来就在播歌，用户感知不到；而"推来推去就那几首"是能听见的。
    private static let searchGate = DispatchQueue(label: "trla.qq.search.gate")

    private static func throttleOnGate() {
        Thread.sleep(forTimeInterval: 0.25)
    }

    // MARK: - 主接口：musicu.fcg

    private func musicuSearch(keyword: String,
                              limit: Int,
                              page: Int,
                              completion: @escaping ([Song]?, String?) -> Void) {
        let payload: [String: Any] = [
            "comm": ["ct": 19, "cv": 1859, "uin": "0"] as [String: Any],
            "req_1": [
                "method": "DoSearchForQQMusicDesktop",
                "module": "music.search.SearchCgiService",
                "param": [
                    "num_per_page": max(min(limit, 60), 1),
                    "page_num": max(page, 1),
                    "query": keyword,
                    "search_type": 0
                ] as [String: Any]
            ] as [String: Any]
        ]

        guard let payloadData = try? JSONSerialization.data(withJSONObject: payload),
              let payloadJSON = String(data: payloadData, encoding: .utf8),
              let encoded = payloadJSON.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let url = URL(string: "https://u.y.qq.com/cgi-bin/musicu.fcg?data=\(encoded)") else {
            completion(nil, "搜索参数编码失败")
            return
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue(Self.mobileUA, forHTTPHeaderField: "User-Agent")
        request.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
        request.setValue("uin=0", forHTTPHeaderField: "Cookie")

        Diagnostics.log("QQ音乐", "搜索 \(keyword) 第\(page)页")

        Self.searchGate.async {
        Self.throttleOnGate()
        let done = DispatchSemaphore(value: 0)
        Net.session.dataTask(with: request) { data, response, error in
            defer { done.signal() }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0

            guard let data, error == nil else {
                let reason = error?.localizedDescription ?? "HTTP \(code)"
                DispatchQueue.main.async { completion(nil, "QQ 音乐请求失败：\(reason)") }
                return
            }

            var songs: [Song] = []
            var blocked = false

            if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let box = root["req_1"] as? [String: Any] {

                // code=2001 / meta.is_filter<0 都是「这次被挡了」，不是真的没这首歌：
                // 实测同一台机连打十几次就会出现，隔一阵自己恢复
                let reqCode = (box["code"] as? NSNumber)?.intValue ?? 0
                let boxData = box["data"] as? [String: Any]
                let meta = boxData?["meta"] as? [String: Any]
                let filter = (meta?["is_filter"] as? NSNumber)?.intValue ?? 0
                let body = boxData?["body"] as? [String: Any]
                let list = (body?["song"] as? [String: Any])?["list"] as? [[String: Any]] ?? []

                if reqCode == 2001 || filter < 0 {
                    blocked = list.isEmpty
                }

                for item in list {
                    guard let mid = item["mid"] as? String, !mid.isEmpty else { continue }
                    let name = (item["name"] as? String) ?? (item["title"] as? String) ?? ""
                    guard !name.isEmpty else { continue }

                    let singers = (item["singer"] as? [[String: Any]] ?? [])
                        .compactMap { $0["name"] as? String }
                    let album = item["album"] as? [String: Any] ?? [:]
                    let albumMid = (album["mid"] as? String) ?? ""
                    let cover = albumMid.isEmpty
                        ? nil
                        : "https://y.qq.com/music/photo_new/T002R300x300M000\(albumMid).jpg"
                    let duration = Double((item["interval"] as? NSNumber)?.intValue ?? 0)

                    songs.append(Song(id: "tx_\(mid)",
                                      title: name,
                                      artist: singers.isEmpty ? "未知歌手" : singers.joined(separator: " / "),
                                      album: (album["name"] as? String) ?? "",
                                      duration: duration,
                                      coverURL: cover,
                                      source: "QQ音乐",
                                      sourceKey: "tx",
                                      songmid: mid))
                }
            }

            Diagnostics.log("QQ音乐", "musicu 拿回 \(songs.count) 首")
            if songs.isEmpty && blocked {
                Diagnostics.error("QQ音乐", "搜索被限流 code/meta 有挡")
                DispatchQueue.main.async {
                    completion(nil, "\(Self.throttleMark)：接口暂时要登录校验，等几分钟再搜，或先切网易云")
                }
                return
            }
            DispatchQueue.main.async { completion(songs.isEmpty ? nil : songs, nil) }
        }.resume()
        _ = done.wait(timeout: .now() + .seconds(16))
        }
    }

    // MARK: - 备用搜索：公共中转（官方接口被风控时用）

    /// 实测 2026-12-23：`api.vkeys.cn/v2/music/tencent` 走的是 QQ 官方曲库，
    /// 一页 20 条、分页有效、带 800x800 封面和「3分43秒」时长，未登录可用。
    /// 只拿来搜，播放地址还是交给音源脚本（它给的是明文）。
    private func vkeysSearch(keyword: String,
                             limit: Int,
                             page: Int,
                             completion: @escaping ([Song]?, String?) -> Void) {
        let num = max(min(limit, 20), 1)
        guard let encoded = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://api.vkeys.cn/v2/music/tencent?word=\(encoded)&page=\(max(page, 1))&num=\(num)") else {
            completion(nil, "关键词无法编码")
            return
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue(Self.mobileUA, forHTTPHeaderField: "User-Agent")

        Self.searchGate.async {
        Self.throttleOnGate()
        let done = DispatchSemaphore(value: 0)
        Net.session.dataTask(with: request) { data, _, error in
            defer { done.signal() }
            guard let data,
                  error == nil,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let list = root["data"] as? [[String: Any]] else {
                DispatchQueue.main.async { completion(nil, "QQ 搜索中转没响应") }
                return
            }

            var songs: [Song] = []
            for item in list {
                guard let mid = item["mid"] as? String, !mid.isEmpty,
                      let name = item["song"] as? String, !name.isEmpty else { continue }
                songs.append(Song(id: "tx_\(mid)",
                                  title: name,
                                  artist: (item["singer"] as? String) ?? "未知歌手",
                                  album: (item["album"] as? String) ?? "",
                                  duration: Self.seconds(fromIntervalText: item["interval"] as? String),
                                  coverURL: item["cover"] as? String,
                                  source: "QQ音乐",
                                  sourceKey: "tx",
                                  songmid: mid))
            }
            DispatchQueue.main.async { completion(songs.isEmpty ? nil : songs, nil) }
        }.resume()
        _ = done.wait(timeout: .now() + .seconds(16))
        }
    }

    /// 中转给的是「3分43秒」这种中文时长，换算成秒
    static func seconds(fromIntervalText text: String?) -> Double {
        guard let text, !text.isEmpty else { return 0 }
        var minutes = 0.0
        var seconds = 0.0
        if let unit = text.range(of: "分") {
            minutes = Double(text[text.startIndex..<unit.lowerBound]) ?? 0
        }
        if let unit = text.range(of: "秒") {
            let head = text.range(of: "分")?.upperBound ?? text.startIndex
            seconds = Double(text[head..<unit.lowerBound]) ?? 0
        }
        if minutes == 0, seconds == 0 {
            // 别的接口有时给「3:43」或纯秒数，这里顺手兜一下，免得时长显示 0:00
            let parts = text.split(separator: ":")
            if parts.count == 2,
               let m = Double(parts[0].trimmingCharacters(in: .whitespaces)),
               let s = Double(parts[1].trimmingCharacters(in: .whitespaces)) {
                return m * 60 + s
            }
            if let plain = Double(text.trimmingCharacters(in: .whitespaces)) {
                return plain
            }
        }
        return minutes * 60 + seconds
    }

    /// 把 QQ 侧的 http 图升成 https（同一张图两种都能取，https 更稳）
    static func httpsURL(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("//") { return "https:" + trimmed }
        if trimmed.hasPrefix("http://") {
            return "https://" + trimmed.dropFirst("http://".count)
        }
        return trimmed
    }

    // MARK: - 旧接口 + 兜底

    private func legacySearch(keyword: String,
                              limit: Int,
                              page: Int,
                              completion: @escaping ([Song]?, String?) -> Void) {
        guard let encoded = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://c.y.qq.com/soso/fcgi-bin/client_search_cp?p=\(max(page, 1))&n=\(limit)&w=\(encoded)&format=json&aggr=1&cr=1") else {
            completion(nil, "关键词无法编码")
            return
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue(Self.mobileUA, forHTTPHeaderField: "User-Agent")
        request.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")

        Net.session.dataTask(with: request) { data, response, error in
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0

            guard let data, error == nil else {
                Diagnostics.error("QQ音乐", "旧接口失败 \(error?.localizedDescription ?? "HTTP \(code)")")
                DispatchQueue.main.async { self.smartboxSearch(keyword: keyword, completion: completion) }
                return
            }

            var songs: [Song] = []
            if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let dataBox = root["data"] as? [String: Any],
               let songBox = dataBox["song"] as? [String: Any],
               let list = songBox["list"] as? [[String: Any]] {

                for item in list {
                    guard let mid = item["songmid"] as? String ?? item["mid"] as? String, !mid.isEmpty,
                          let name = item["songname"] as? String ?? item["name"] as? String, !name.isEmpty else { continue }

                    let singers = (item["singer"] as? [[String: Any]] ?? [])
                        .compactMap { $0["name"] as? String }
                    let albumMid = item["albummid"] as? String ?? ""
                    let cover = albumMid.isEmpty
                        ? nil
                        : "https://y.qq.com/music/photo_new/T002R300x300M000\(albumMid).jpg"
                    let duration = Double((item["interval"] as? NSNumber)?.intValue ?? 0)

                    songs.append(Song(id: "tx_\(mid)",
                                      title: name,
                                      artist: singers.isEmpty ? "未知歌手" : singers.joined(separator: " / "),
                                      album: item["albumname"] as? String ?? "",
                                      duration: duration,
                                      coverURL: cover,
                                      source: "QQ音乐",
                                      sourceKey: "tx",
                                      songmid: mid))
                }
            }

            DispatchQueue.main.async {
                if songs.isEmpty {
                    self.smartboxSearch(keyword: keyword, completion: completion)
                } else {
                    completion(songs, nil)
                }
            }
        }.resume()
    }

    /// 兜底：搜索建议接口（key=xxx），只回少量结果但没有风控
    private func smartboxSearch(keyword: String,
                                completion: @escaping ([Song]?, String?) -> Void) {
        guard let encoded = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://c.y.qq.com/splcloud/fcgi-bin/smartbox_new.fcg?key=\(encoded)&format=json") else {
            DispatchQueue.main.async { completion(nil, "关键词无法编码") }
            return
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue(Self.mobileUA, forHTTPHeaderField: "User-Agent")
        request.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")

        Net.session.dataTask(with: request) { data, response, error in
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0

            guard let data, error == nil else {
                let reason = error?.localizedDescription ?? "HTTP \(code)"
                Diagnostics.error("QQ音乐", "精简搜索失败 \(reason)")
                DispatchQueue.main.async { completion(nil, "QQ 音乐暂时不可用（\(reason)）") }
                return
            }

            var songs: [Song] = []
            if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let box = root["data"] as? [String: Any],
               let songBox = box["song"] as? [String: Any],
               let list = songBox["itemlist"] as? [[String: Any]] {
                for item in list {
                    guard let mid = item["mid"] as? String, !mid.isEmpty,
                          let name = item["name"] as? String, !name.isEmpty else { continue }
                    let singer = (item["singer"] as? String) ?? "未知歌手"
                    songs.append(Song(id: "tx_\(mid)",
                                      title: name,
                                      artist: singer,
                                      album: "",
                                      duration: 0,
                                      coverURL: nil,
                                      source: "QQ音乐",
                                      sourceKey: "tx",
                                      songmid: mid))
                }
            }

            Diagnostics.log("QQ音乐", "精简搜索 \(songs.count) 首")

            DispatchQueue.main.async {
                if songs.isEmpty {
                    completion(nil, "QQ 音乐接口现在不返回结果了，换网易云试试")
                } else {
                    completion(songs, "QQ 完整搜索被收紧，本地只拿到 \(songs.count) 条精简结果")
                }
            }
        }.resume()
    }

    // MARK: - 歌单

    /// QQ 歌单 id 前缀。分享链接里那个 disstid 拼上它，在线歌单页和导入都能认出来。
    static let playlistPrefix = "tx-diss-"

    /// 歌单详情：名字 + 全部歌曲（实测 30 首的歌单 songnum=30、songlist 同样 30 条）
    func fetchPlaylist(disstid: String,
                       completion: @escaping (String?, [Song]?, String?) -> Void) {
        guard !disstid.isEmpty,
              let url = URL(string: "https://c.y.qq.com/qzone/fcg-bin/fcg_ucc_getcdinfo_byids_cp.fcg?type=1&json=1&utf8=1&onlysong=0&disstid=\(disstid)&format=json&g_tk=5381") else {
            completion(nil, nil, "歌单地址无效")
            return
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue(Self.mobileUA, forHTTPHeaderField: "User-Agent")
        request.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
        request.setValue("uin=0", forHTTPHeaderField: "Cookie")

        Net.session.dataTask(with: request) { data, _, error in
            guard let data, error == nil else {
                let reason = error?.localizedDescription ?? "网络错误"
                DispatchQueue.main.async { completion(nil, nil, "QQ 歌单请求失败：\(reason)") }
                return
            }

            guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let cdlist = root["cdlist"] as? [[String: Any]],
                  let cd = cdlist.first else {
                DispatchQueue.main.async { completion(nil, nil, "QQ 歌单没取到（可能要登录，或分享的不是公开歌单）") }
                return
            }

            let name = (cd["dissname"] as? String) ?? "QQ 音乐歌单"
            let list = cd["songlist"] as? [[String: Any]] ?? []

            var songs: [Song] = []
            for item in list {
                guard let mid = item["songmid"] as? String, !mid.isEmpty,
                      let title = item["songname"] as? String, !title.isEmpty else { continue }
                let singers = (item["singer"] as? [[String: Any]] ?? [])
                    .compactMap { $0["name"] as? String }
                let albumMid = (item["albummid"] as? String) ?? ""
                songs.append(Song(id: "tx_\(mid)",
                                  title: title,
                                  artist: singers.isEmpty ? "未知歌手" : singers.joined(separator: " / "),
                                  album: (item["albumname"] as? String) ?? "",
                                  duration: Double((item["interval"] as? NSNumber)?.intValue ?? 0),
                                  coverURL: albumMid.isEmpty ? nil : "https://y.qq.com/music/photo_new/T002R300x300M000\(albumMid).jpg",
                                  source: "QQ音乐",
                                  sourceKey: "tx",
                                  songmid: mid))
            }

            Diagnostics.log("QQ音乐", "歌单 \(disstid) 《\(name)》\(songs.count) 首")
            DispatchQueue.main.async {
                if songs.isEmpty {
                    completion(name, nil, "这个 QQ 歌单没有可播的歌")
                } else {
                    completion(name, songs, nil)
                }
            }
        }.resume()
    }

    // MARK: - 歌单广场

    /// 歌单广场（按听的人多少 / 最新排）。
    /// 实测 2026-12-23：`categoryId=10000000`（全部）配 `sortId=2` 是「最热」共 30758 张，
    /// `sortId=1` 是「最新」；这个接口回的是 **GBK** 编码，中文得按 GB18030 解，否则全是乱码。
    func fetchSquare(sort: String = "hot",
                     limit: Int = 24,
                     sin: Int = 0,
                     completion: @escaping ([MusicSearchService.PlaylistSummary]?, String?) -> Void) {
        let sortId = sort == "new" ? 1 : 2
        let start = max(sin, 0)
        let end = start + max(limit, 1)
        guard let url = URL(string: "https://c.y.qq.com/splcloud/fcgi-bin/fcg_get_diss_by_tag.fcg?categoryId=10000000&sortId=\(sortId)&sin=\(start)&ein=\(end)&format=json") else {
            completion(nil, "广场地址无效")
            return
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue(Self.mobileUA, forHTTPHeaderField: "User-Agent")
        request.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
        request.setValue("uin=0", forHTTPHeaderField: "Cookie")

        Net.session.dataTask(with: request) { data, _, error in
            guard let data, error == nil else {
                let reason = error?.localizedDescription ?? "网络错误"
                DispatchQueue.main.async { completion(nil, "QQ 歌单广场请求失败：\(reason)") }
                return
            }
            guard let text = Self.decodeGBK(data),
                  let root = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                  let dataBox = root["data"] as? [String: Any],
                  let list = dataBox["list"] as? [[String: Any]] else {
                DispatchQueue.main.async { completion(nil, "QQ 歌单广场没取到") }
                return
            }

            var items: [MusicSearchService.PlaylistSummary] = []
            for item in list {
                let dissid = (item["dissid"] as? String) ?? ""
                let name = (item["dissname"] as? String) ?? ""
                guard !dissid.isEmpty, !name.isEmpty else { continue }
                let creator = (item["creator"] as? [String: Any])?["name"] as? String ?? ""
                items.append(MusicSearchService.PlaylistSummary(
                    id: Self.playlistPrefix + dissid,
                    name: name,
                    cover: Self.httpsURL((item["imgurl"] as? String) ?? "") ?? "",
                    playCount: (item["listennum"] as? NSNumber)?.intValue ?? 0,
                    trackCount: 0,
                    creator: creator
                ))
            }

            Diagnostics.log("QQ音乐", "歌单广场 \(sort) → \(items.count) 张")
            DispatchQueue.main.async { completion(items.isEmpty ? nil : items, nil) }
        }.resume()
    }

    /// QQ 这个接口回 GBK，按 GB18030 解才不是乱码
    static func decodeGBK(_ data: Data) -> String? {
        // 0x0632 = GB18030（CFStringEncodings.GB_18030_2000 的原始值），写数值免得多一层枚举名
        let cf = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(0x0632))
        if let text = String(data: data, encoding: String.Encoding(rawValue: cf)), !text.isEmpty {
            return text
        }
        return String(data: data, encoding: .utf8)
    }

    // MARK: - 榜单

    /// QQ 音乐榜单 id 前缀。歌单广场在 QQ 平台下展示的就是这些榜，
    /// 点进去用同一个在线歌单页取歌，所以 id 用 `tx-top-<榜单id>` 标记来源。
    static let toplistPrefix = "tx-top-"

    /// 榜单列表（巅峰榜热歌/新歌/飙升、说唱榜、国乐榜…实测 25 个）
    func fetchToplists(completion: @escaping ([MusicSearchService.PlaylistSummary]?, String?) -> Void) {
        guard let url = URL(string: "https://c.y.qq.com/v8/fcg-bin/fcg_myqq_toplist.fcg?format=json&g_tk=5381") else {
            completion(nil, "榜单地址无效")
            return
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue(Self.mobileUA, forHTTPHeaderField: "User-Agent")
        request.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")

        Net.session.dataTask(with: request) { data, _, error in
            guard let data, error == nil else {
                let reason = error?.localizedDescription ?? "网络错误"
                DispatchQueue.main.async { completion(nil, "QQ 榜单请求失败：\(reason)") }
                return
            }

            var result: [MusicSearchService.PlaylistSummary] = []
            if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let dataBox = root["data"] as? [String: Any],
               let list = dataBox["topList"] as? [[String: Any]] {
                for item in list {
                    let rawID = (item["id"] as? NSNumber)?.stringValue ?? (item["id"] as? String) ?? ""
                    guard !rawID.isEmpty else { continue }
                    let title = (item["topTitle"] as? String) ?? ""
                    guard !title.isEmpty else { continue }
                    // picUrl 已经是完整地址；老接口字段名也可能叫 pic。
                    // QQ 侧给的常是 http://qpic.y.qq.com/...，同一张图 https 也能取（实测 200），统一升上去
                    let cover = Self.httpsURL((item["picUrl"] as? String) ?? (item["pic"] as? String) ?? "") ?? ""
                    let listen = (item["listenCount"] as? NSNumber)?.intValue ?? 0
                    result.append(MusicSearchService.PlaylistSummary(
                        id: Self.toplistPrefix + rawID,
                        name: title,
                        cover: cover,
                        playCount: listen,
                        trackCount: 0
                    ))
                }
            }

            Diagnostics.log("QQ音乐", "榜单 \(result.count) 个")
            DispatchQueue.main.async { completion(result.isEmpty ? nil : result, nil) }
        }.resume()
    }

    /// 榜单里的歌，songBegin 用于翻页
    func fetchToplist(topicID: String,
                      songBegin: Int = 0,
                      count: Int = 100,
                      completion: @escaping ([Song]?, String?) -> Void) {
        guard !topicID.isEmpty,
              let url = URL(string: "https://c.y.qq.com/v8/fcg-bin/fcg_v8_toplist_cp.fcg?topid=\(topicID)&format=json&page=detail&type=top&song_begin=\(max(songBegin, 0))&song_num=\(max(min(count, 200), 1))&g_tk=5381") else {
            completion(nil, "榜单地址无效")
            return
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue(Self.mobileUA, forHTTPHeaderField: "User-Agent")
        request.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")

        Net.session.dataTask(with: request) { data, _, error in
            guard let data, error == nil else {
                let reason = error?.localizedDescription ?? "网络错误"
                DispatchQueue.main.async { completion(nil, "QQ 榜单请求失败：\(reason)") }
                return
            }

            var songs: [Song] = []
            if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let list = root["songlist"] as? [[String: Any]] {
                for entry in list {
                    guard let item = entry["data"] as? [String: Any],
                          let mid = item["songmid"] as? String, !mid.isEmpty,
                          let name = item["songname"] as? String, !name.isEmpty else { continue }
                    let singers = (item["singer"] as? [[String: Any]] ?? [])
                        .compactMap { $0["name"] as? String }
                    let albumMid = (item["albummid"] as? String) ?? ""
                    songs.append(Song(id: "tx_\(mid)",
                                      title: name,
                                      artist: singers.isEmpty ? "未知歌手" : singers.joined(separator: " / "),
                                      album: (item["albumname"] as? String) ?? "",
                                      duration: Double((item["interval"] as? NSNumber)?.intValue ?? 0),
                                      coverURL: albumMid.isEmpty ? nil : "https://y.qq.com/music/photo_new/T002R300x300M000\(albumMid).jpg",
                                      source: "QQ音乐",
                                      sourceKey: "tx",
                                      songmid: mid))
                }
            }

            Diagnostics.log("QQ音乐", "榜单 \(topicID) 取回 \(songs.count) 首")
            DispatchQueue.main.async { completion(songs.isEmpty ? nil : songs, nil) }
        }.resume()
    }

    // MARK: - 歌词

    /// QQ 音乐歌词。以前 tx 的歌是拿 QQ 的 songmid 去问网易云的歌词接口，
    /// 十首有九首查不到 —— 这也是「QQ 音乐听着像盗版」的一半原因。
    /// 这个接口要带 y.qq.com 的 Referer，不带就回空 lyric。
    func fetchLyric(songmid: String, completion: @escaping (String?) -> Void) {
        guard !songmid.isEmpty,
              let url = URL(string: "https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg?songmid=\(songmid)&format=json&nobase64=1&g_tk=5381") else {
            completion(nil)
            return
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue(Self.mobileUA, forHTTPHeaderField: "User-Agent")
        request.setValue("https://y.qq.com/portal/player.html", forHTTPHeaderField: "Referer")

        Net.session.dataTask(with: request) { data, _, error in
            guard let data, error == nil else {
                DispatchQueue.main.async { completion(nil) }
                return
            }

            // 这个接口有时回 JSONP（callback(...)），先剥壳
            var text = String(data: data, encoding: .utf8) ?? ""
            if let start = text.firstIndex(of: "("), let end = text.lastIndex(of: ")"), start < end {
                let inner = String(text[text.index(after: start)..<end])
                // 剥出来的确实是 JSON 才用（含 lyric 键），否则保留原文
                if inner.contains("\"lyric\"") { text = inner }
            }

            var lyric: String?
            if let root = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
               let value = root["lyric"] as? String, !value.isEmpty {
                lyric = value
            }

            if let lyric {
                Diagnostics.ok("QQ音乐", "歌词 \(lyric.count) 字")
            } else {
                Diagnostics.error("QQ音乐", "没有歌词 mid=\(songmid)")
            }
            DispatchQueue.main.async { completion(lyric) }
        }.resume()
    }
}

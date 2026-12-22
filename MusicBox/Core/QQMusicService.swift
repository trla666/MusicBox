import Foundation

/// QQ 音乐搜索（公开 web 接口，无需登录）。
/// 实测 2026-12-22：`client_search_cp` 正常返回，含 songmid / 歌手 / 专辑封面字段。
/// 播放地址需要 vkey（未登录会被拒），所以这里只负责「搜」，播放交给酷我按歌名换链。
final class QQMusicService {

    static let shared = QQMusicService()

    private static let mobileUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    func search(keyword: String,
                limit: Int = 30,
                page: Int = 1,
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

        Diagnostics.log("QQ音乐", "搜索 \(keyword)")

        URLSession.shared.dataTask(with: request) { data, response, error in
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0

            guard let data, error == nil else {
                let reason = error?.localizedDescription ?? "HTTP \(code)"
                Diagnostics.error("QQ音乐", "请求失败 \(reason)")
                DispatchQueue.main.async { completion(nil, "QQ 音乐请求失败：\(reason)") }
                return
            }

            var songs: [Song] = []
            if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let dataBox = root["data"] as? [String: Any],
               let songBox = dataBox["song"] as? [String: Any],
               let list = songBox["list"] as? [[String: Any]] {

                for item in list {
                    guard let mid = item["songmid"] as? String, !mid.isEmpty,
                          let name = item["songname"] as? String, !name.isEmpty else { continue }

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

            if songs.isEmpty {
                Diagnostics.error("QQ音乐", "主接口无结果 HTTP \(code)，转精简搜索")
                // 2026-12-22 实测：client_search_cp 已被 QQ 收紧，稳定返回 HTTP 500，
                // 这里兜底到 search 建议接口，虽然只回 4~6 条，但至少能用。
                self.smartboxSearch(keyword: keyword, completion: completion)
                return
            }

            Diagnostics.ok("QQ音乐", "\(songs.count) 首")

            DispatchQueue.main.async {
                completion(songs, nil)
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

        URLSession.shared.dataTask(with: request) { data, response, error in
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
}

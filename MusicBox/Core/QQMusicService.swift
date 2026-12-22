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
                Diagnostics.error("QQ音乐", "无结果 HTTP \(code)")
            } else {
                Diagnostics.ok("QQ音乐", "\(songs.count) 首")
            }

            DispatchQueue.main.async {
                completion(songs.isEmpty ? nil : songs,
                           songs.isEmpty ? "QQ 音乐没有搜到结果（HTTP \(code)）" : nil)
            }
        }.resume()
    }
}

import Foundation

/// 酷狗搜索（公开 web 接口，无需登录）。
/// 实测 2026-12-22：`msearchcdn` 正常返回 songname / singername / hash / album_id / duration /
/// 320hash，封面在 `trans_param.union_cover`（把 {size} 换成 240 即可取图）。
/// 取播放地址要签名、还会被版权风控拦（30020 / 20028），所以这里只负责「搜」，
/// 播放交给「跨源换 ID」换成网易云再走 wy 脚本。
final class KugouService {

    static let shared = KugouService()

    private static let mobileUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    func search(keyword: String,
                limit: Int = 30,
                page: Int = 1,
                completion: @escaping ([Song]?, String?) -> Void) {
        guard let encoded = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "http://msearchcdn.kugou.com/api/v3/search/song?keyword=\(encoded)&page=\(max(page, 1))&pagesize=\(limit)&showtype=1") else {
            completion(nil, "关键词无法编码")
            return
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue(Self.mobileUA, forHTTPHeaderField: "User-Agent")

        Diagnostics.log("酷狗", "搜索 \(keyword)")

        URLSession.shared.dataTask(with: request) { data, response, error in
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0

            guard let data, error == nil else {
                let reason = error?.localizedDescription ?? "HTTP \(code)"
                Diagnostics.error("酷狗", "请求失败 \(reason)")
                DispatchQueue.main.async { completion(nil, "酷狗请求失败：\(reason)") }
                return
            }

            var songs: [Song] = []
            if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let dataBox = root["data"] as? [String: Any],
               let info = dataBox["info"] as? [[String: Any]] {

                for item in info {
                    guard let hash = item["hash"] as? String, !hash.isEmpty,
                          let name = Self.clean(item["songname"] as? String) else { continue }

                    let artist = Self.clean(item["singername"] as? String) ?? "未知歌手"
                    let album = Self.clean(item["album_name"] as? String) ?? ""
                    let duration = Double((item["duration"] as? NSNumber)?.intValue ?? 0)

                    songs.append(Song(id: "kg_\(hash)",
                                      title: name,
                                      artist: artist,
                                      album: album,
                                      duration: duration,
                                      coverURL: Self.cover(item),
                                      source: "酷狗",
                                      sourceKey: "kg",
                                      songHash: hash))
                }
            }

            if songs.isEmpty {
                Diagnostics.error("酷狗", "无结果 HTTP \(code)")
            } else {
                Diagnostics.ok("酷狗", "\(songs.count) 首")
            }

            DispatchQueue.main.async {
                completion(songs.isEmpty ? nil : songs,
                           songs.isEmpty ? "酷狗没有搜到结果（HTTP \(code)）" : nil)
            }
        }.resume()
    }

    /// 酷狗歌名里常带 <em> 高亮标签，得先剥掉
    private static func clean(_ text: String?) -> String? {
        guard let text else { return nil }
        var s = text.replacingOccurrences(of: "<em>", with: "")
        s = s.replacingOccurrences(of: "</em>", with: "")
        s = s.replacingOccurrences(of: "&nbsp;", with: " ")
        return s.isEmpty ? nil : s
    }

    /// 封面在 trans_param.union_cover，形如 http://imge.kugou.com/stdmusic/{size}/20241118/xxx.jpg
    private static func cover(_ item: [String: Any]) -> String? {
        guard let trans = item["trans_param"] as? [String: Any],
              let raw = trans["union_cover"] as? String, !raw.isEmpty else { return nil }
        return raw.replacingOccurrences(of: "{size}", with: "240")
    }
}

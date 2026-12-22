import Foundation

/// 在线搜索、歌单与歌词。搜索走 wow-origin（网易云接口），播放地址交给洛雪音源脚本解析。
final class MusicSearchService {
    static let shared = MusicSearchService()

    private let defaultsKey = "trla.searchBase"
    static let defaultBase = "https://wow-origin.qq398736530.workers.dev"

    struct PlaylistFetch {
        var name: String
        var songs: [Song]
    }

    var baseURL: String {
        get { UserDefaults.standard.string(forKey: defaultsKey) ?? Self.defaultBase }
        set { UserDefaults.standard.set(newValue, forKey: defaultsKey) }
    }

    // MARK: - 搜索

    /// completion(结果, 错误说明)
    func search(keyword: String,
                limit: Int = 30,
                completion: @escaping ([Song]?, String?) -> Void) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            completion([], nil)
            return
        }

        let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        requestJSON(path: "/search?keywords=\(encoded)&limit=\(limit)&type=1") { root, error in
            guard let root else {
                completion(nil, error ?? "搜索失败")
                return
            }

            // 兼容两种结构：{ result: { songs: [] } } 与 { songs: [] }
            var rawSongs: [[String: Any]] = []
            if let result = root["result"] as? [String: Any],
               let songs = result["songs"] as? [[String: Any]] {
                rawSongs = songs
            } else if let songs = root["songs"] as? [[String: Any]] {
                rawSongs = songs
            }

            completion(rawSongs.compactMap { self.mapSong($0) }, nil)
        }
    }

    // MARK: - 歌单

    func fetchPlaylist(id: String, completion: @escaping (PlaylistFetch?, String?) -> Void) {
        requestJSON(path: "/playlist/detail?id=\(id)") { [weak self] root, error in
            guard let self else { return }
            guard let root else {
                completion(nil, error ?? "歌单信息获取失败")
                return
            }

            let detail = root["playlist"] as? [String: Any]
            let name = detail?["name"] as? String ?? "网易云歌单"

            self.requestJSON(path: "/playlist/track/all?id=\(id)&limit=1000&offset=0") { root2, error2 in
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

    // MARK: - 歌词

    func fetchLyric(songID: String, completion: @escaping (String?) -> Void) {
        requestJSON(path: "/lyric?id=\(songID)") { root, _ in
            guard let root else {
                completion(nil)
                return
            }
            if let lrc = root["lrc"] as? [String: Any],
               let text = lrc["lyric"] as? String,
               !text.isEmpty {
                completion(text)
                return
            }
            if let text = root["lyric"] as? String, !text.isEmpty {
                completion(text)
                return
            }
            completion(nil)
        }
    }

    // MARK: - 内部

    private func requestJSON(path: String,
                             completion: @escaping ([String: Any]?, String?) -> Void) {
        guard let url = URL(string: baseURL + path) else {
            completion(nil, "地址无效")
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15

        URLSession.shared.dataTask(with: request) { data, _, error in
            DispatchQueue.main.async {
                if let error {
                    completion(nil, "网络错误：\(error.localizedDescription)")
                    return
                }
                guard let data,
                      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    completion(nil, "返回内容无法解析")
                    return
                }
                completion(root, nil)
            }
        }.resume()
    }

    private func mapSong(_ dict: [String: Any]) -> Song? {
        guard let songID = Self.intValue(dict["id"]) else { return nil }
        let title = dict["name"] as? String ?? "未知歌曲"

        let artistsArray = dict["ar"] as? [[String: Any]] ?? []
        var artist = artistsArray.compactMap { $0["name"] as? String }.joined(separator: " / ")
        if artist.isEmpty {
            artist = dict["artists"] as? String ?? "未知歌手"
        }

        let albumDict = dict["al"] as? [String: Any]
        let albumName = albumDict?["name"] as? String ?? ""
        let picUrl = albumDict?["picUrl"] as? String

        var seconds: Double = 0
        if let dt = Self.intValue(dict["dt"]), dt > 0 {
            seconds = Double(dt) / 1000.0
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

    private static func intValue(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let int = value as? Int { return int }
        if let string = value as? String { return Int(string) }
        return nil
    }
}

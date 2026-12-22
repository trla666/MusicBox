import Foundation

/// 在线搜索与歌词。搜索走 wow-origin（网易云接口），播放地址交给洛雪音源脚本解析。
final class MusicSearchService {
    static let shared = MusicSearchService()

    private let defaultsKey = "trla.searchBase"
    static let defaultBase = "https://wow-origin.qq398736530.workers.dev"

    var baseURL: String {
        get { UserDefaults.standard.string(forKey: defaultsKey) ?? Self.defaultBase }
        set { UserDefaults.standard.set(newValue, forKey: defaultsKey) }
    }

    // MARK: - 搜索

    func search(keyword: String,
                limit: Int = 30,
                completion: @escaping (Result<[Song], String>) -> Void) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            completion(.success([]))
            return
        }

        let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        guard let url = URL(string: "\(baseURL)/search?keywords=\(encoded)&limit=\(limit)&type=1") else {
            completion(.failure("搜索地址无效"))
            return
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 12

        URLSession.shared.dataTask(with: request) { data, _, error in
            DispatchQueue.main.async {
                if let error {
                    completion(.failure("网络错误：\(error.localizedDescription)"))
                    return
                }
                guard let data,
                      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    completion(.failure("返回内容无法解析"))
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

                let songs: [Song] = rawSongs.compactMap { dict in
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

                completion(.success(songs))
            }
        }.resume()
    }

    // MARK: - 歌词

    func fetchLyric(songID: String, completion: @escaping (String?) -> Void) {
        guard let url = URL(string: "\(baseURL)/lyric?id=\(songID)") else {
            completion(nil)
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12

        URLSession.shared.dataTask(with: request) { data, _, _ in
            DispatchQueue.main.async {
                guard let data,
                      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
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
        }.resume()
    }

    // MARK: - 工具

    private static func intValue(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let int = value as? Int { return int }
        if let string = value as? String { return Int(string) }
        return nil
    }
}

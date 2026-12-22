import Foundation

/// 酷我原生接口：搜索、播放地址、歌词。
/// 全部走公开 web 接口，不需要登录，也不需要 JavaScriptCore。
/// 实测：搜索命中率与取地址成功率明显高于第三方脚本。
final class KuwoService {
    static let shared = KuwoService()

    private static let mobileUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    // MARK: - 搜索

    /// completion(歌曲列表, 错误说明)
    func search(keyword: String,
                limit: Int = 30,
                page: Int = 1,
                completion: @escaping ([Song]?, String?) -> Void) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            completion([], nil)
            return
        }
        guard let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else {
            completion(nil, "关键词编码失败")
            return
        }
        let urlString = "http://search.kuwo.cn/r.s?all=\(encoded)&ft=music&itemset=web_2013&client=kt&pn=\(max(page - 1, 0))&rn=\(limit)&rformat=json&encoding=utf8"
        perform(urlString, referer: nil, timeout: 12) { data, error in
            guard let data, let raw = String(data: data, encoding: .utf8) else {
                completion(nil, error ?? "酷我搜索无响应")
                return
            }
            let items = Self.parseAbslist(raw)
            guard !items.isEmpty else {
                completion(nil, "酷我搜索返回无法解析")
                return
            }

            var songs: [Song] = []
            for item in items {
                guard let rid = Self.ridString(item["MUSICRID"]),
                      let rawTitle = item["SONGNAME"] as? String else { continue }
                let name = Self.clean(rawTitle)
                let artist = Self.clean((item["ARTIST"] as? String) ?? "未知歌手")
                let album = Self.clean((item["ALBUM"] as? String) ?? "")
                let duration = Double((item["DURATION"] as? String) ?? "") ?? 0
                let cover = Self.coverURL(item)

                songs.append(Song(id: "kw_\(rid)",
                                  title: name,
                                  artist: artist,
                                  album: album,
                                  duration: duration,
                                  coverURL: cover,
                                  source: "酷我",
                                  sourceKey: "kw",
                                  songmid: rid))
            }
            completion(songs, songs.isEmpty ? "酷我没有搜到结果" : nil)
        }
    }

    /// 酷我返回单引号伪 JSON：{'ARTIST':'周杰伦','SONGNAME':'花海','MUSICRID':'MUSIC_474678847',...}
    /// 注意键也被单引号包着，而且键按字母序乱排、值里可能带花括号，用正则切对象一定会漏。
    /// 所以：先保护 \' ，再把双引号转义、单引号统一成双引号，整棵树交给 JSONSerialization。
    /// 真实响应已在本地跑通（TOTAL/abslist 都正确），正则只作兜底。
    private static func parseAbslist(_ raw: String) -> [[String: Any]] {
        let placeholder = "\u{0001}"
        var text = raw.replacingOccurrences(of: "\\'", with: placeholder)
        text = text.replacingOccurrences(of: "\"", with: "\\\"")
        text = text.replacingOccurrences(of: "'", with: "\"")
        text = text.replacingOccurrences(of: placeholder, with: "'")

        if let data = text.data(using: .utf8),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let list = root["abslist"] as? [[String: Any]],
           !list.isEmpty {
            return list
        }

        Diagnostics.error("酷我解析", "JSON 化失败，改用正则兜底")
        return parseAbslistByRegex(raw)
    }

    /// 兜底：键/值都可能带单引号，两边都写成可选
    private static func parseAbslistByRegex(_ raw: String) -> [[String: Any]] {
        let placeholder = "\u{0001}"
        let protected = raw.replacingOccurrences(of: "\\'", with: placeholder)

        guard let objectRegex = try? NSRegularExpression(pattern: #"\{[^{}]*MUSICRID[^{}]*\}"#),
              let fieldRegex = try? NSRegularExpression(pattern: #"'?([A-Za-z_][A-Za-z0-9_]*)'?\s*:\s*'([^']*)'"#) else {
            return []
        }

        var items: [[String: Any]] = []
        let fullRange = NSRange(protected.startIndex..., in: protected)
        for match in objectRegex.matches(in: protected, range: fullRange) {
            guard let objectRange = Range(match.range, in: protected) else { continue }
            let text = String(protected[objectRange])

            var dict: [String: Any] = [:]
            let textRange = NSRange(text.startIndex..., in: text)
            for field in fieldRegex.matches(in: text, range: textRange) {
                guard let keyRange = Range(field.range(at: 1), in: text),
                      let valueRange = Range(field.range(at: 2), in: text) else { continue }
                let key = String(text[keyRange])
                let value = String(text[valueRange]).replacingOccurrences(of: placeholder, with: "'")
                dict[key] = value
            }
            if dict["MUSICRID"] != nil { items.append(dict) }
        }
        return items
    }

    // MARK: - 播放地址

    /// 按酷我 rid 取播放地址
    func resolveByRID(_ rid: String,
                      quality: String = "320k",
                      completion: @escaping (String?, String?) -> Void) {
        let pureRID = rid.replacingOccurrences(of: "MUSIC_", with: "")
        let format = quality == "flac" ? "flac" : "mp3"
        let urlString = "https://antiserver.kuwo.cn/anti.s?type=convert_url&format=\(format)&response=url&rid=MUSIC_\(pureRID)"
        perform(urlString, referer: nil, timeout: 12) { data, error in
            guard let data, let text = String(data: data, encoding: .utf8) else {
                completion(nil, error ?? "酷我没返回地址")
                return
            }
            let address = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if address.hasPrefix("http"), address.contains(".mp3") || address.contains(".m4a") || address.contains(".flac") {
                completion(address, nil)
            } else {
                completion(nil, "酷我没拿到可用地址")
            }
        }
    }

    /// 按歌名 + 歌手搜索后取第一条可播的地址
    /// 用于「其他平台搜到的歌」在本机网络下兜底播放
    func resolveBySong(title: String,
                       artist: String,
                       quality: String = "320k",
                       completion: @escaping (String?, String?) -> Void) {
        let keyword = artist.isEmpty || artist == "未知歌手" ? title : "\(title) \(artist)"
        search(keyword: keyword, limit: 12) { [weak self] songs, error in
            guard let self, let songs, !songs.isEmpty else {
                completion(nil, error ?? "酷我没搜到这首歌")
                return
            }
            let candidates = Self.rank(songs, title: title, artist: artist)
            self.tryResolve(candidates, index: 0, quality: quality, completion: completion)
        }
    }

    private func tryResolve(_ songs: [Song],
                            index: Int,
                            quality: String,
                            completion: @escaping (String?, String?) -> Void) {
        guard index < songs.count, index < 4 else {
            completion(nil, "酷我前几首都取不到地址")
            return
        }
        let song = songs[index]
        guard let rid = song.songmid else {
            tryResolve(songs, index: index + 1, quality: quality, completion: completion)
            return
        }
        resolveByRID(rid, quality: quality) { [weak self] url, error in
            if let url, !url.isEmpty {
                completion(url, nil)
            } else {
                self?.tryResolve(songs, index: index + 1, quality: quality, completion: completion)
            }
        }
    }

    // MARK: - 歌词

    /// completion(LRC 文本)
    func fetchLyric(rid: String, completion: @escaping (String?) -> Void) {
        let pureRID = rid.replacingOccurrences(of: "MUSIC_", with: "")
        let urlString = "https://m.kuwo.cn/newh5/singles/songinfoandlrc?musicId=\(pureRID)"
        perform(urlString, referer: nil, timeout: 10) { data, _ in
            guard let data,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let payload = root["data"] as? [String: Any],
                  let lines = payload["lrclist"] as? [[String: Any]] else {
                completion(nil)
                return
            }
            var output = ""
            for line in lines {
                guard let timeText = line["time"] as? String,
                      let seconds = Double(timeText),
                      let text = line["lineLyric"] as? String else { continue }
                let minutes = Int(seconds) / 60
                let rest = seconds - Double(minutes * 60)
                output += String(format: "[%02d:%05.2f]%@\n", minutes, rest, text)
            }
            completion(output.isEmpty ? nil : output)
        }
    }

    // MARK: - 内部

    private func perform(_ urlString: String,
                         referer: String?,
                         timeout: TimeInterval,
                         completion: @escaping (Data?, String?) -> Void) {
        guard let url = URL(string: urlString) else {
            completion(nil, "地址无效")
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue(Self.mobileUA, forHTTPHeaderField: "User-Agent")
        if let referer {
            request.setValue(referer, forHTTPHeaderField: "Referer")
        }
        URLSession.shared.dataTask(with: request) { data, _, error in
            DispatchQueue.main.async {
                if let error {
                    let ns = error as NSError
                    completion(nil, ns.code == NSURLErrorTimedOut ? "酷我请求超时" : error.localizedDescription)
                } else {
                    completion(data, nil)
                }
            }
        }.resume()
    }

    private static func ridString(_ value: Any?) -> String? {
        if let text = value as? String {
            let pure = text.replacingOccurrences(of: "MUSIC_", with: "")
            return pure.isEmpty ? nil : pure
        }
        if let number = value as? NSNumber {
            return number.stringValue
        }
        return nil
    }

    private static func clean(_ text: String) -> String {
        var s = text
        s = s.replacingOccurrences(of: "&nbsp;", with: " ")
        s = s.replacingOccurrences(of: "\\\\u0026", with: "&")
        s = s.replacingOccurrences(of: "\\u0026", with: "&")
        s = s.replacingOccurrences(of: "&amp;", with: "&")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func coverURL(_ item: [String: Any]) -> String? {
        let short = ((item["web_albumpic_short"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !short.isEmpty {
            return "https://img4.kuwo.cn/star/albumcover/\(short)"
        }
        return nil
    }

    /// 按歌名/歌手相似度排序，减少串歌
    private static func rank(_ songs: [Song], title: String, artist: String) -> [Song] {
        let target = normalize(title)
        let targetArtist = normalize(artist)
        return songs.sorted { lhs, rhs in
            score(lhs, target: target, artist: targetArtist) > score(rhs, target: target, artist: targetArtist)
        }
    }

    private static func score(_ song: Song, target: String, artist: String) -> Int {
        var value = 0
        let name = normalize(song.title)
        if name == target { value += 100 }
        else if name.hasPrefix(target) || target.hasPrefix(name) { value += 60 }
        else if name.contains(target) || target.contains(name) { value += 30 }

        let singer = normalize(song.artist)
        if !artist.isEmpty, singer.contains(artist) || artist.contains(singer) { value += 40 }

        let noise = ["伴奏", "纯音乐", "dj", "翻唱", "铃声", "remix", "cover", "live", "现场"]
        for word in noise where name.contains(word) { value -= 25 }
        return value
    }

    private static func normalize(_ text: String) -> String {
        var s = text.lowercased()
        s = s.replacingOccurrences(of: " ", with: "")
        for mark in ["(", ")", "（", "）", "[", "]", "【", "】", "《", "》", "-", "_"] {
            s = s.replacingOccurrences(of: mark, with: "")
        }
        return s
    }
}

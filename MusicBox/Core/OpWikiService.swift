import Foundation

/// music.op.wiki —— 一个公开的音乐网关，不要 key、不要登录、不要 cookie。
///
/// 2026-12-25 实测它当前的样子：
/// - 活着：网易云、QQ 音乐
/// - 已经下线：酷狗（回「酷狗音乐已下线」）、汽水（回「汽水音乐已下线」）
/// - 文档里还列着 Apple Music / Bilibili / YouTube Music，没测
///
/// 要它的唯一理由：**QQ 音乐的会员歌，我们自己的链路拿不到地址**。
/// QQ 的 vkey 接口不认免费请求，付费歌一律回 result=104003 / 空，
/// 所以我们以前只能拿酷我 CDN 顶上，而酷我的 QQ 歌一半是 KTV 伴奏。
/// 这个网关的服务端能给出真直链，320k / FLAC / Hi-Res 都给。
///
/// 用法上有一条关键实测结论：**把 QQ 的 songmid 当 selected_id 传进去，
/// 别让它自己搜**。它自己的搜索排序不准 —— 搜「晴天 周杰伦」，
/// 网易云那条第一条回的是「晴天 (原唱 周杰伦) / RyaVocal」，一个翻唱。
/// mid 是我们自己搜出来的，准。
///
/// 它是别人的服务器，随时可能挂。所以这里每一次失败都只返回 nil，
/// 调用方必须把它当成「可有可无的加分项」，失败就往下走老链路。
final class OpWikiService {
    static let shared = OpWikiService()

    private let base = "https://music.op.wiki"
    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 8
        c.timeoutIntervalForResource = 12
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    /// 一次解析最多等多久。点歌要立刻出声，等不起。
    private let budget: TimeInterval = 6
    private let pollInterval: TimeInterval = 1.2

    /// 这个网关上一秒是不是刚失败过。挂了的话别让后面每首歌都先撞一遍墙。
    private var coolingUntil: Date?

    var isCooling: Bool {
        guard let coolingUntil else { return false }
        return coolingUntil > Date()
    }

    private func cool(down seconds: TimeInterval) {
        coolingUntil = Date().addingTimeInterval(seconds)
    }

    // MARK: - 对外

    /// QQ 音乐取址。songmid 就是我们 App 的 Song.songmid。
    /// 成功回直链，失败回 nil + 一句人话（会写进日志，不弹给用户看）。
    /// expectedSeconds 是这首歌正片的秒数：网关回来的时长差得远就判不通过——
    /// 宁可这首没声音，也不拿另一个版本顶上（跟跨源校验同一个标准）。
    func resolveTencent(songmid: String,
                        name: String,
                        singer: String,
                        expectedSeconds: Int? = nil,
                        quality: String = "high",
                        completion: @escaping (String?, String?) -> Void) {
        let mid = songmid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !mid.isEmpty else {
            completion(nil, "没有 QQ 的歌 ID，跳不过去")
            return
        }
        if isCooling {
            completion(nil, "这个网关刚失败过，先冷却")
            return
        }

        let started = Date()
        createTask(songmid: mid, name: name, singer: singer,
                   expectedSeconds: expectedSeconds, quality: quality) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failed(let reason):
                self.cool(down: 90)
                completion(nil, reason)
            case .ready(let url):
                completion(url, nil)
            case .pending(let statusURL):
                self.poll(statusURL: statusURL, started: started,
                          expectedSeconds: expectedSeconds, completion: completion)
            }
        }
    }

    // MARK: - 内部

    private enum CreateResult {
        case ready(String)
        case pending(String)   // status_url
        case failed(String)
    }

    private func createTask(songmid: String,
                            name: String,
                            singer: String,
                            expectedSeconds: Int?,
                            quality: String,
                            completion: @escaping (CreateResult) -> Void) {
        guard let url = URL(string: base + "/api/v1/playbacks") else {
            completion(.failed("网关地址拼错了")); return
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let query = [name, singer].filter { !$0.isEmpty }.joined(separator: " ")
        let body: [String: Any] = [
            "platform": "tencent",
            "query": query.isEmpty ? songmid : query,
            "selected_id": songmid,
            "quality": quality,
            "include_cover": false
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        session.dataTask(with: req) { [weak self] data, resp, err in
            guard let self else { return }
            if let err {
                completion(.failed("连不上网关：\(err.localizedDescription)")); return
            }
            guard let http = resp as? HTTPURLResponse else {
                completion(.failed("网关没回状态")); return
            }
            guard let data,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                completion(.failed("网关回的不是 JSON（HTTP \(http.statusCode)）")); return
            }
            if http.statusCode >= 400 {
                let detail = (obj["detail"] as? String) ?? "HTTP \(http.statusCode)"
                completion(.failed("网关拒绝：\(detail)")); return
            }

            let playback = obj["playback"] as? [String: Any] ?? [:]
            let status = (playback["status"] as? String) ?? ""
            if status == "completed" {
                let secs = (playback["duration"] as? NSNumber)?.intValue
                    ?? (obj["duration"] as? NSNumber)?.intValue
                if let bad = self.lengthMismatch(secs, expectedSeconds) {
                    completion(.failed(bad)); return
                }
                if let direct = self.absolute(obj["audio_url"] ?? playback["audio_url"]) {
                    completion(.ready(direct)); return
                }
            }
            guard let statusPath = obj["status_url"] as? String,
                  let statusURL = self.absolute(statusPath) else {
                completion(.failed("网关没给查询地址")); return
            }
            if status == "failed" {
                completion(.failed("网关那边没备出这首")); return
            }
            completion(.pending(statusURL))
        }.resume()
    }

    private func poll(statusURL: String, started: Date, expectedSeconds: Int?,
                      completion: @escaping (String?, String?) -> Void) {
        if Date().timeIntervalSince(started) > budget {
            completion(nil, "网关 \(Int(budget)) 秒内没备好")
            return
        }
        guard let url = URL(string: statusURL) else {
            completion(nil, "查询地址不合法"); return
        }
        var req = URLRequest(url: url)
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        session.dataTask(with: req) { [weak self] data, _, err in
            guard let self else { return }
            func retry(_ reason: String) {
                DispatchQueue.global().asyncAfter(deadline: .now() + self.pollInterval) {
                    self.poll(statusURL: statusURL, started: started,
                              expectedSeconds: expectedSeconds, completion: completion)
                }
            }
            if err != nil { retry("查询失败"); return }
            guard let data,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                retry("查询回的不是 JSON"); return
            }
            let status = (obj["status"] as? String) ?? ""
            switch status {
            case "completed":
                let secs = (obj["duration"] as? NSNumber)?.intValue
                if let bad = self.lengthMismatch(secs, expectedSeconds) {
                    completion(nil, bad); return
                }
                if let direct = self.absolute(obj["audio_url"]) {
                    completion(direct, nil)
                } else {
                    completion(nil, "备好了但没给地址")
                }
            case "failed":
                completion(nil, "网关那边没备出这首")
            default:
                retry(status)   // queued / processing / streaming
            }
        }.resume()
    }

    /// 网关回来的时长跟正片差太远，就当它给错了版本。
    /// 两边都拿不到数值时放行 —— 没有证据就别否掉，也别因为缺字段把歌全卡死。
    private func lengthMismatch(_ seconds: Int?, _ expected: Int?) -> String? {
        guard let seconds, seconds > 0, let expected, expected > 0 else { return nil }
        guard abs(seconds - expected) > 10 else { return nil }
        func mmss(_ s: Int) -> String { String(format: "%d:%02d", s / 60, s % 60) }
        return "网关这条是 \(mmss(seconds))，正片是 \(mmss(expected))，不是同一版"
    }

    /// 网关有时回相对路径，有时回 music.zr.wiki 的绝对地址。都按原样用，别换域名。
    private func absolute(_ any: Any?) -> String? {
        guard let raw = any as? String, !raw.isEmpty else { return nil }
        if raw.hasPrefix("http://") || raw.hasPrefix("https://") { return raw }
        return base + (raw.hasPrefix("/") ? raw : "/" + raw)
    }
}

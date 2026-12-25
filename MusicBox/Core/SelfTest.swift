import Foundation
import SwiftUI

struct ProbeResult: Identifiable {
    let id = UUID()
    let title: String
    let ok: Bool
    let detail: String
    let ms: Int
}

/// 网络与音源自检。一键跑完整条播放链路，把每一步的真实响应摊开。
final class SelfTest: ObservableObject {

    static let shared = SelfTest()

    @Published private(set) var results: [ProbeResult] = []
    @Published private(set) var isRunning = false
    @Published private(set) var summary: String = ""

    private init() {}

    func run() {
        guard !isRunning else { return }
        DispatchQueue.main.async { [weak self] in
            self?.isRunning = true
            self?.results = []
            self?.summary = ""
        }
        Diagnostics.log("自检", "开始")

        Task {
            var collected: [ProbeResult] = []

            // 1 QQ 搜索（库里只留网易云 + QQ 两个平台了）
            let searchStart = Date()
            let songs = await withCheckedContinuation { (cont: CheckedContinuation<[Song]?, Never>) in
                QQMusicService.shared.search(keyword: "周杰伦", limit: 8) { list, error in
                    if let error { Diagnostics.error("自检.QQ搜索", error) }
                    cont.resume(returning: list)
                }
            }
            let searchMS = Int(Date().timeIntervalSince(searchStart) * 1000)
            if let songs, !songs.isEmpty {
                let first = songs[0]
                collected.append(ProbeResult(title: "QQ 搜索接口", ok: true,
                                             detail: "\(songs.count) 首，首条：\(first.title) / \(first.artist)",
                                             ms: searchMS))
                Diagnostics.ok("自检.QQ搜索", "\(songs.count) 首 首条 \(first.title)")
            } else {
                collected.append(ProbeResult(title: "QQ 搜索接口", ok: false,
                                             detail: "没有返回结果，搜索接口可能被拦或返回格式变了",
                                             ms: searchMS))
                Diagnostics.error("自检.QQ搜索", "无结果")
            }
            publish(collected)

            // 2 QQ 取址：走公开网关，酷我、酷狗已彻底退出取址链
            var resolvedURL: String?
            if let song = songs?.first, let mid = song.songmid, !mid.isEmpty {
                let t0 = Date()
                let url = await withCheckedContinuation { (cont: CheckedContinuation<String?, Never>) in
                    OpWikiService.shared.resolveTencent(songmid: mid,
                                                        name: song.title,
                                                        singer: song.artist,
                                                        expectedSeconds: song.duration > 0 ? Int(song.duration.rounded()) : nil,
                                                        quality: "high") { address, error in
                        if let error { Diagnostics.error("自检.QQ取址", error) }
                        cont.resume(returning: address)
                    }
                }
                let ms = Int(Date().timeIntervalSince(t0) * 1000)
                resolvedURL = url
                if let url {
                    collected.append(ProbeResult(title: "QQ 取播放地址", ok: true,
                                                 detail: "《\(song.title)》→ \(url.prefix(72))", ms: ms))
                    Diagnostics.ok("自检.QQ取址", url)
                } else {
                    collected.append(ProbeResult(title: "QQ 取播放地址", ok: false,
                                                 detail: "《\(song.title)》取不到地址", ms: ms))
                }
            } else {
                collected.append(ProbeResult(title: "QQ 取播放地址", ok: false,
                                             detail: "上一步没拿到 QQ 歌 ID，跳过", ms: 0))
            }
            publish(collected)

            // 3 直链实际可播性
            if let resolvedURL {
                let t0 = Date()
                let (code, bytes) = await Self.headProbe(resolvedURL)
                let ms = Int(Date().timeIntervalSince(t0) * 1000)
                let ok = code == 200 || code == 206
                collected.append(ProbeResult(title: "直链实际可下载", ok: ok,
                                             detail: "HTTP \(code)，读到 \(bytes) 字节（200/206 才算能播）",
                                             ms: ms))
                if ok { Diagnostics.ok("自检.直链", "HTTP \(code)") }
                else { Diagnostics.error("自检.直链", "HTTP \(code)") }
            } else {
                collected.append(ProbeResult(title: "直链实际可下载", ok: false,
                                             detail: "没有可测的直链", ms: 0))
            }
            publish(collected)

            // 4 网易云搜索
            let t1 = Date()
            let netease = await Self.json(url: "https://music.163.com/api/cloudsearch/pc?s=%E5%91%A8%E6%9D%B0%E4%BC%A6&type=1&limit=5&offset=0")
            let neteaseMS = Int(Date().timeIntervalSince(t1) * 1000)
            let songCount = ((netease?["result"] as? [String: Any])?["songCount"] as? Int) ?? -1
            collected.append(ProbeResult(title: "网易云搜索接口", ok: songCount > 0,
                                         detail: songCount > 0 ? "搜到 \(songCount) 条" : "无结果或结构变了",
                                         ms: neteaseMS))
            publish(collected)

            // 5 网易云歌单
            let t2 = Date()
            let detail = await Self.json(url: "https://music.163.com/api/v6/playlist/detail?id=3778678&n=5")
            let detailMS = Int(Date().timeIntervalSince(t2) * 1000)
            let tracks = (detail?["playlist"] as? [String: Any])?["tracks"] as? [[String: Any]] ?? []
            let firstCover = (tracks.first?["al"] as? [String: Any])?["picUrl"] as? String ?? ""
            collected.append(ProbeResult(title: "网易云歌单接口", ok: !tracks.isEmpty,
                                         detail: !tracks.isEmpty
                                            ? "取到 \(tracks.count) 首，封面字段\(firstCover.isEmpty ? "为空" : "正常")"
                                            : "tracks 为空",
                                         ms: detailMS))
            publish(collected)

            // 6 音源脚本加载状态
            let engine = SourceEngine.shared
            let caps = engine.capabilities
            let platforms = Set(caps.map { $0.key }).sorted().joined(separator: "/")
            let scriptNames = engine.scripts.map { $0.name }.joined(separator: "、")
            let scriptOK = engine.isLoaded && !caps.isEmpty
            collected.append(ProbeResult(title: "音源脚本加载",
                                         ok: scriptOK,
                                         detail: scriptOK
                                            ? "\(engine.scripts.count) 个脚本（\(scriptNames)），平台 \(platforms)"
                                            : "脚本没加载出可用平台\(engine.lastMessage.map { "：" + $0 } ?? "")",
                                         ms: 0))
            if let msg = engine.lastMessage {
                Diagnostics.log("自检.脚本", "lastMessage: \(msg)")
            }
            publish(collected)

            // 7 脚本实际取链
            let t3 = Date()
            let scriptURL = await withCheckedContinuation { (cont: CheckedContinuation<(String?, String?), Never>) in
                engine.resolveMusicURL(source: "tx",
                                       musicInfo: ["name": "稻香", "singer": "周杰伦", "songmid": "", "source": "tx"],
                                       quality: "320k") { url, error in
                    cont.resume(returning: (url, error))
                }
            }
            let scriptMS = Int(Date().timeIntervalSince(t3) * 1000)
            if let url = scriptURL.0, !url.isEmpty {
                collected.append(ProbeResult(title: "音源脚本取链", ok: true,
                                             detail: String(url.prefix(80)), ms: scriptMS))
                Diagnostics.ok("自检.脚本取链", url)
            } else {
                collected.append(ProbeResult(title: "音源脚本取链", ok: false,
                                             detail: scriptURL.1 ?? "脚本没给地址", ms: scriptMS))
                Diagnostics.error("自检.脚本取链", scriptURL.1 ?? "空")
            }
            publish(collected)

            let failed = collected.filter { !$0.ok }.count
            let text = failed == 0 ? "全链路通，能播" : "\(failed) 项失败，看下面红叉"
            Diagnostics.log("自检", "结束：\(text)")
            DispatchQueue.main.async { [weak self] in
                self?.summary = text
                self?.isRunning = false
            }
        }
    }

    private func publish(_ list: [ProbeResult]) {
        DispatchQueue.main.async { [weak self] in self?.results = list }
    }

    // MARK: - 基础请求

    private static func headProbe(_ urlString: String) async -> (Int, Int) {
        guard let url = URL(string: urlString) else { return (0, 0) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue("bytes=0-1", forHTTPHeaderField: "Range")
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            return ((response as? HTTPURLResponse)?.statusCode ?? 0, data.count)
        } catch {
            Diagnostics.error("自检.probe", error.localizedDescription)
            return (0, 0)
        }
    }

    private static func json(url urlString: String) async -> [String: Any]? {
        guard let url = URL(string: urlString) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        request.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            return try JSONSerialization.jsonObject(with: data) as? [String: Any]
        } catch {
            Diagnostics.error("自检.json", "\(urlString.prefix(48)) → \(error.localizedDescription)")
            return nil
        }
    }
}

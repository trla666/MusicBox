import Foundation
import Combine
import UIKit
import ImageIO
import AVFoundation

/// 离线下载：音频落盘 + 封面 + 歌词 + 元数据入歌库
final class DownloadManager: NSObject, ObservableObject, URLSessionDownloadDelegate {
    static let shared = DownloadManager()

    enum Phase: Equatable {
        case waiting
        case resolving
        case downloading(Double)
        case finished
        case failed(String)

        var isActive: Bool {
            switch self {
            case .waiting, .resolving, .downloading: return true
            case .finished, .failed: return false
            }
        }

        var isFailed: Bool {
            if case .failed = self { return true }
            return false
        }
    }

    struct DownloadItem: Identifiable {
        var id: String { song.id }
        var song: Song
        var phase: Phase
        /// 这次下载打算用的档位（flac / 320k / 128k），来自 `PlayerEngine.effectiveQuality`
        var quality: String = ""
        /// 落盘后实测出来的码率，例「318kbps」。看不出来源和档位的时候就看这个
        var measured: String = ""
    }

    @Published private(set) var items: [DownloadItem] = []

    /// 同时最多跑两个，多了抢带宽还容易被 CDN 限速
    private let maxConcurrentDownloads = 2

    private var session: URLSession!
    private var idByTask: [Int: String] = [:]
    private var pendingFile: [Int: URL] = [:]
    /// 进度刷新节流：URLSession 每收到一小块数据就回调一次，
    /// 直接每次都改 @Published 会让下载页一秒重绘几十遍
    private var lastProgressAt: [String: TimeInterval] = [:]

    private override init() {
        super.init()
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 900
        session = URLSession(configuration: config, delegate: self, delegateQueue: .main)
    }

    // MARK: - 查询

    func phase(for songID: String) -> Phase? {
        items.first(where: { $0.song.id == songID })?.phase
    }

    var activeCount: Int {
        items.filter { $0.phase.isActive }.count
    }

    // MARK: - 入队

    /// 真正占用并发槽位的数量：排队中的不算
    private var runningCount: Int {
        items.reduce(0) { partial, item in
            switch item.phase {
            case .resolving, .downloading: return partial + 1
            default: return partial
            }
        }
    }

    func enqueue(_ song: Song) {
        // 已经在本地
        if let file = song.localFile {
            let path = LibraryStore.shared.musicDir.appendingPathComponent(file)
            if FileManager.default.fileExists(atPath: path.path) { return }
        }

        if items.contains(where: { $0.song.id == song.id && $0.phase.isActive }) { return }

        items.removeAll { $0.song.id == song.id }
        // 记下这次按哪个档位下的：下载页要把它标出来，不然一首歌到底是 320 还是借壳来的 128 没人知道
        items.append(DownloadItem(song: song,
                                  phase: .waiting,
                                  quality: PlayerEngine.shared.effectiveQuality))
        pumpWaiting()
    }

    /// 一次最多跑两首，剩下的排队等前面跑完
    private func pumpWaiting() {
        while runningCount < maxConcurrentDownloads {
            guard let index = items.firstIndex(where: { $0.phase == .waiting }) else { return }
            // 先把槽位占上，否则 while 会一遍遍挑到同一首
            let song = items[index].song
            items[index].phase = .resolving
            kick(song)
        }
    }

    /// 开始下一首：有直链就直接下，没有才去找音源要
    private func kick(_ song: Song) {
        if let remote = song.remoteURL, let url = URL(string: remote) {
            start(song, url: url)
            return
        }

        guard song.sourceKey != nil else {
            update(song.id, phase: .failed("这首歌没有可用地址"))
            return
        }

        update(song.id, phase: .resolving)
        // 跟播放共用同一条四级链路（原源直出 / 酷我 / 换网易云 ID / 脚本），
        // 以前这里直接问音源脚本，QQ 这种靠借壳的源一失败就下载不能
        PlayerEngine.shared.resolveDownloadURL(for: song) { [weak self] url, error in
            guard let self else { return }
            guard let url, let realURL = URL(string: url) else {
                self.update(song.id, phase: .failed(PlayerEngine.friendlyFailure(error ?? "音源没给地址")))
                DispatchQueue.main.async { self.pumpWaiting() }
                return
            }
            var resolved = song
            resolved.remoteURL = url
            self.update(song.id, song: resolved, phase: .resolving)
            self.start(resolved, url: realURL)
        }
    }

    func cancel(_ songID: String) {
        session.getAllTasks { tasks in
            for task in tasks where task.taskDescription == songID {
                task.cancel()
            }
        }
        DispatchQueue.main.async {
            self.items.removeAll { $0.song.id == songID }
            self.pumpWaiting()
        }
    }

    func clearFinished() {
        items.removeAll { !$0.phase.isActive }
    }

    /// 歌从库里删掉时，把它的下载任务（含进行中的）一起清掉
    func forget(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        session.getAllTasks { tasks in
            for task in tasks where ids.contains(task.taskDescription ?? "") {
                task.cancel()
            }
        }
        items.removeAll { ids.contains($0.song.id) }
        pumpWaiting()
    }

    func retry(_ songID: String) {
        guard let item = items.first(where: { $0.song.id == songID }) else { return }
        items.removeAll { $0.song.id == songID }
        enqueue(item.song)
    }

    // MARK: - 下载

    private func start(_ song: Song, url: URL) {
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        let task = session.downloadTask(with: request)
        task.taskDescription = song.id
        idByTask[task.taskIdentifier] = song.id
        update(song.id, song: song, phase: .downloading(0))
        task.resume()
    }

    func urlSession(_ session: URLSession,
                    downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard let songID = idByTask[downloadTask.taskIdentifier],
              totalBytesExpectedToWrite > 0 else { return }

        // 0.25 秒内的多次回调只认一次，进度条照样顺滑，但界面不用几十次/秒地重算
        let now = Date().timeIntervalSince1970
        if let last = lastProgressAt[songID], now - last < 0.25 { return }
        lastProgressAt[songID] = now

        let progress = min(1, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
        update(songID, phase: .downloading(progress))
    }

    func urlSession(_ session: URLSession,
                    downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        // 系统会立刻删除这个临时文件，先搬走
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".part")
        try? FileManager.default.removeItem(at: temp)
        do {
            try FileManager.default.moveItem(at: location, to: temp)
            pendingFile[downloadTask.taskIdentifier] = temp
        } catch {
            pendingFile.removeValue(forKey: downloadTask.taskIdentifier)
        }
    }

    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    didCompleteWithError error: Error?) {
        guard let songID = idByTask[task.taskIdentifier] else { return }
        idByTask.removeValue(forKey: task.taskIdentifier)
        lastProgressAt.removeValue(forKey: songID)

        if let error {
            if let temp = pendingFile.removeValue(forKey: task.taskIdentifier) {
                try? FileManager.default.removeItem(at: temp)
            }
            update(songID, phase: .failed(error.localizedDescription))
            // 让出当前 URLSession 回调栈再排下一个，避免长队列连续失败时递归过深
            DispatchQueue.main.async { [weak self] in self?.pumpWaiting() }
            return
        }

        guard let temp = pendingFile.removeValue(forKey: task.taskIdentifier) else {
            update(songID, phase: .failed("下载文件丢失"))
            DispatchQueue.main.async { [weak self] in self?.pumpWaiting() }
            return
        }
        save(songID: songID, temp: temp)
        DispatchQueue.main.async { [weak self] in self?.pumpWaiting() }
    }

    // MARK: - 落盘

    private func save(songID: String, temp: URL) {
        guard let index = items.firstIndex(where: { $0.song.id == songID }) else {
            try? FileManager.default.removeItem(at: temp)
            return
        }

        var song = items[index].song
        let ext = fileExtension(for: song)
        let fileName = songID + "." + ext
        let dest = LibraryStore.shared.musicDir.appendingPathComponent(fileName)

        do {
            try FileManager.default.createDirectory(at: LibraryStore.shared.musicDir,
                                                    withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: temp, to: dest)
        } catch {
            update(songID, phase: .failed("保存失败：\(error.localizedDescription)"))
            return
        }

        // 成品校验：音源有时候回的不是歌，是十几秒的「酷我音乐登录状态已过期」提示音，
        // 或者一百来 KB 的占位文件——HTTP 200、时长还跟原曲对得上，不查就会一直躺在下载目录里。
        if let reason = Self.validate(file: dest, song: song) {
            try? FileManager.default.removeItem(at: dest)
            Diagnostics.log("下载", "成品校验不过《\(song.title)》\(reason)，已丢弃")
            update(songID, phase: .failed("下到的不是这首歌（\(reason)），已丢弃"))
            return
        }

        song.localFile = fileName
        LibraryStore.shared.upsert(song)
        update(songID, song: song, phase: .finished, measured: Self.measureText(file: dest, song: song))

        fetchCoverIfNeeded(songID: songID)
        fetchLyricIfNeeded(songID: songID)
    }

    /// 落盘后验一遍：字节数、时长、真实码率、跟前端时长对不对得上。
    /// 返回 nil 就是合格，否则返回一句人话原因。
    private static func validate(file: URL, song: Song) -> String? {
        let attrs = try? FileManager.default.attributesOfItem(atPath: file.path)
        let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
        guard size > 30_000 else { return "只有 \(size) 字节，是占位文件" }

        let seconds = CMTimeGetSeconds(AVURLAsset(url: file).duration)
        guard seconds.isFinite, seconds > 1 else { return "读不出时长，文件大概坏了" }
        if seconds < 20 { return "只有 \(Int(seconds)) 秒，是试听片段" }

        let kbps = Double(size) * 8 / seconds / 1000
        guard kbps >= 64 else { return String(format: "码率只有 %.0fkbps，是占位音", kbps) }

        // 平台给的时长和真实时长差太多，说明下到的是别的东西（串歌、剪辑版）
        if song.duration > 30 {
            let diff = abs(seconds - song.duration)
            guard diff < max(15, song.duration * 0.15) else {
                return "时长对不上（\(Int(seconds))s / 应为 \(Int(song.duration))s）"
            }
        }
        return nil
    }

    /// 实测码率，写进下载项里给人看
    private static func measureText(file: URL, song: Song) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: file.path)
        let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
        let seconds = CMTimeGetSeconds(AVURLAsset(url: file).duration)
        guard seconds.isFinite, seconds > 1, size > 0 else { return CacheStore.human(size) }
        let kbps = Int(Double(size) * 8 / seconds / 1000)
        return "\(kbps)kbps"
    }

    private func fileExtension(for song: Song) -> String {
        if let remote = song.remoteURL, let url = URL(string: remote) {
            let ext = url.pathExtension.lowercased()
            if ["mp3", "m4a", "flac", "wav", "aac", "ogg"].contains(ext) { return ext }
        }
        return "mp3"
    }

    // MARK: - 封面与歌词

    /// 下载封面只留 600×600 的 JPEG。
    ///
    /// 以前原样把 1000×1000 的图写盘，一张两三百 KB，攒几百首就是五十多 MB
    /// （老板那台实机「本地封面 51.5 MB」就是这么来的）。
    /// 紧挨着的列表最大 200pt、播放页大图走网络原图那档，本地这份存 600 足够，
    /// 体积能掉到原来的十分之一。
    private static func compressCover(_ data: Data) -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return data }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 600
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return data }
        return UIImage(cgImage: cg).jpegData(compressionQuality: 0.82) ?? data
    }

    private func fetchCoverIfNeeded(songID: String) {
        guard let song = LibraryStore.shared.song(withID: songID),
              song.coverFile == nil else { return }

        if let coverURL = song.coverURL, let url = URL(string: coverURL) {
            fetchCoverData(from: url, songID: songID) { [weak self] ok in
                // 音源那张图拉不动（404 / 防盗链）也别空着，退到 iTunes 兜一张
                if !ok { self?.fetchCoverFromITunes(songID: songID) }
            }
            return
        }
        // 音源压根没给封面：冷门歌、纯音乐、翻唱特别常见
        fetchCoverFromITunes(songID: songID)
    }

    /// 把一张封面写成 600×600 的 JPEG 落到本地
    private func fetchCoverData(from url: URL,
                                songID: String,
                                then done: ((Bool) -> Void)? = nil) {
        URLSession.shared.dataTask(with: url) { data, _, _ in
            guard let data, !data.isEmpty else {
                DispatchQueue.main.async { done?(false) }
                return
            }
            let payload = Self.compressCover(data)
            DispatchQueue.main.async {
                guard var current = LibraryStore.shared.song(withID: songID) else {
                    done?(false)
                    return
                }
                try? FileManager.default.createDirectory(at: AppPaths.coverDir,
                                                        withIntermediateDirectories: true)
                let name = songID + ".jpg"
                let path = AppPaths.coverDir.appendingPathComponent(name)
                do {
                    try payload.write(to: path, options: .atomic)
                } catch {
                    done?(false)
                    return
                }
                current.coverFile = name
                LibraryStore.shared.upsert(current)
                done?(true)
            }
        }.resume()
    }

    /// 兜底封面：按「歌手 + 歌名」问 iTunes。
    ///
    /// 它给的是 100×100 的封面地址，把路径里那段换成 600×600 就是大图，
    /// 正好对上我们落盘的 600 尺寸，不用再压。
    /// 名字必须对得上才用——同名不同人的歌太多了，贴错封面比空着更难看。
    private func fetchCoverFromITunes(songID: String) {
        guard let song = LibraryStore.shared.song(withID: songID), song.coverFile == nil else { return }
        let artist = song.artist.trimmingCharacters(in: .whitespaces)
        guard !artist.isEmpty, artist != "未知歌手" else { return }

        var comps = URLComponents(string: "https://itunes.apple.com/search")
        comps?.queryItems = [
            URLQueryItem(name: "term", value: "\(artist) \(song.title)"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "3"),
            URLQueryItem(name: "country", value: "cn")
        ]
        guard let url = comps?.url else { return }

        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let results = json["results"] as? [[String: Any]] else { return }

            let wantTitle = song.title.lowercased()
            let wantArtist = artist.lowercased()
            for item in results {
                let track = (item["trackName"] as? String ?? "").lowercased()
                let who = (item["artistName"] as? String ?? "").lowercased()
                guard !track.isEmpty, !who.isEmpty else { continue }
                let nameOK = track.contains(wantTitle) || wantTitle.contains(track)
                let whoOK = who.contains(wantArtist) || wantArtist.contains(who)
                guard nameOK, whoOK,
                      let art = item["artworkUrl100"] as? String,
                      let big = URL(string: art.replacingOccurrences(of: "100x100bb", with: "600x600bb"))
                else { continue }
                DispatchQueue.main.async {
                    Diagnostics.log("封面", "iTunes 兜底《\(song.title)》")
                }
                self?.fetchCoverData(from: big, songID: songID)
                return
            }
        }.resume()
    }

    private func fetchLyricIfNeeded(songID: String) {
        guard let song = LibraryStore.shared.song(withID: songID),
              (song.lyric ?? "").isEmpty,
              let songmid = song.songmid, !songmid.isEmpty else { return }

        // 歌词得回各家的接口取：拿 QQ 的 songmid 去问网易云，十首九首是空的
        if song.sourceKey == "tx" {
            QQMusicService.shared.fetchLyric(songmid: songmid) { text in
                guard let text, !text.isEmpty else { return }
                LibraryStore.shared.updateLyric(songID: songID, lyric: text)
            }
            return
        }

        MusicSearchService.shared.fetchLyric(songID: songmid) { text in
            guard let text, !text.isEmpty else { return }
            LibraryStore.shared.updateLyric(songID: songID, lyric: text)
        }
    }

    // MARK: - 状态

    private func update(_ songID: String, song: Song? = nil, phase: Phase, measured: String? = nil) {
        if let index = items.firstIndex(where: { $0.song.id == songID }) {
            if let song { items[index].song = song }
            if let measured { items[index].measured = measured }
            items[index].phase = phase
        } else if let song {
            items.append(DownloadItem(song: song, phase: phase, measured: measured ?? ""))
        }
    }
}

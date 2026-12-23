import Foundation

/// 一首歌。本地文件与在线音源共用同一结构。
struct Song: Identifiable, Codable, Hashable {
    var id: String
    var title: String
    var artist: String
    var album: String
    /// 时长（秒），未知为 0
    var duration: Double
    /// 在线直链（音源解析出来的）
    var remoteURL: String?
    /// 本地音频文件名（存放在 Documents/Music 下）
    var localFile: String?
    /// 封面：本地文件名或远程地址
    var coverFile: String?
    var coverURL: String?
    /// LRC 歌词原文
    var lyric: String?
    /// 来源标记，例如 "本地" / "网易云"
    var source: String

    /// 洛雪源 key：wy / tx / kw / kg / mg
    var sourceKey: String?
    /// 各平台歌曲 ID（网易云、QQ、酷我用这个）
    var songmid: String?
    /// 酷狗 hash
    var songHash: String?
    /// 咪咕 copyrightId
    var copyrightId: String?
    /// 累计播放次数（旧数据读到 nil，按 0 处理）
    var playCount: Int?

    init(id: String = UUID().uuidString,
         title: String,
         artist: String = "未知歌手",
         album: String = "",
         duration: Double = 0,
         remoteURL: String? = nil,
         localFile: String? = nil,
         coverFile: String? = nil,
         coverURL: String? = nil,
         lyric: String? = nil,
         source: String = "本地",
         sourceKey: String? = nil,
         songmid: String? = nil,
         songHash: String? = nil,
         copyrightId: String? = nil,
         playCount: Int? = nil) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.remoteURL = remoteURL
        self.localFile = localFile
        self.coverFile = coverFile
        self.coverURL = coverURL
        self.lyric = lyric
        self.source = source
        self.sourceKey = sourceKey
        self.songmid = songmid
        self.songHash = songHash
        self.copyrightId = copyrightId
        self.playCount = playCount
    }

    /// 是否已经在本地（可离线播放）
    var isDownloaded: Bool { localFile != nil }

    /// 播放地址：优先本地文件
    func playableURL(in musicDir: URL) -> URL? {
        if let localFile {
            let url = musicDir.appendingPathComponent(localFile)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        // 边播边存命中的：同一首听过就用本地文件，秒开也省流量
        if let cached = PlayCache.shared.cachedFile(songID: id) { return cached }
        if let remoteURL, let url = URL(string: remoteURL) { return url }
        return nil
    }

    /// 交给洛雪音源脚本的 musicInfo
    func musicInfo() -> [String: Any] {
        var info: [String: Any] = [
            "name": title,
            "singer": artist,
            "albumName": album,
            "songmid": songmid ?? "",
            "source": sourceKey ?? "wy"
        ]
        if let coverURL, !coverURL.isEmpty { info["img"] = coverURL }
        if duration > 0 {
            let total = Int(duration)
            info["interval"] = String(format: "%02d:%02d", total / 60, total % 60)
        }
        if let songHash, !songHash.isEmpty { info["hash"] = songHash }
        if let copyrightId, !copyrightId.isEmpty { info["copyrightId"] = copyrightId }
        return info
    }
}

/// 歌单
struct Playlist: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    var songIDs: [String]
    var createdAt: Date

    init(id: String = UUID().uuidString,
         name: String,
         songIDs: [String] = [],
         createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.songIDs = songIDs
        self.createdAt = createdAt
    }

    static let liked = Playlist(id: "liked", name: "我喜欢")
}

/// 歌词行
struct LyricLine: Identifiable, Hashable {
    let id = UUID()
    /// 毫秒
    let time: Double
    let text: String
}

import Foundation

/// 边播边存。
///
/// 一首歌只要在线上完整听过一次，就把流落到本地；以后再放同一首直接读文件——
/// 秒开、不耗流量，断网也能听。它和「下载」是两件事：
///
/// - 下载：用户显式点的，存进 `Documents/Music`，进歌库、能按歌管理、算进「已下载」；
/// - 这里：播放的副产物，存进 `Caches/PlayCache`，用户看不到单曲，
///   只按总容量自动淘汰（最久没听过的先走），设置里能一键清空。
///
/// 只在「解析拿到地址之后」触发，所以已下载的歌不会重复存。
final class PlayCache {

    static let shared = PlayCache()

    /// 默认 15GB：手机普遍 256G 起，1GB 只够几十首无损，边听边存很快就顶满，
    /// 顶满之后反反复复淘汰再重下，等于白费流量。15G 能装下上千首。
    static let defaultLimitMB = 15 * 1024
    static let limitKey = "trla.playCache.limitMB"

    /// 低于这个大小基本是错误页 / 试听碎片，存了也是废的
    private static let minValidBytes = 24 * 1024
    /// 同时最多跑两个，别和正在播的那首抢带宽
    private static let maxConcurrent = 2

    private let dir: URL
    private let queue = DispatchQueue(label: "trla.playcache", qos: .utility)
    private let lock = NSLock()

    /// key 一律是 sanitize 过的 songID → 文件地址。
    /// 启动扫一次目录建起来，之后增删都维护它，省得每次取播放地址都遍历目录。
    private var index: [String: URL] = [:]
    private var running = 0

    /// 上限（MB）。0 表示彻底关掉边听边存。
    var limitMB: Int {
        (UserDefaults.standard.object(forKey: Self.limitKey) as? Int) ?? Self.defaultLimitMB
    }

    /// 设置页拖动条改上限：先落盘，再立刻按新上限淘汰一轮，
    /// 不然调小了要等下一首才开始生效，看着像没反应。
    func setLimitMB(_ value: Int) {
        let clamped = max(0, min(value, 30 * 1024))
        UserDefaults.standard.set(clamped, forKey: Self.limitKey)
        if clamped == 0 { return }
        enforceLimit()
    }

    private init() {
        dir = AppPaths.playCacheDir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        rebuildIndex()
    }

    // MARK: - 读

    /// 命中就直接给文件路径。小于有效大小的视为半截，顺手删掉。
    func cachedFile(songID: String) -> URL? {
        guard limitMB > 0 else { return nil }
        let key = Self.sanitize(songID)

        lock.lock()
        let url = index[key]
        lock.unlock()

        guard let url else { return nil }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size >= Self.minValidBytes else {
            remove(songID: songID)
            return nil
        }
        return url
    }

    /// 真的开始播了才记一次访问时间。
    /// 不放在 cachedFile 里是因为它会被列表预取反复调用，每次都写盘太重。
    func touch(songID: String) {
        let key = Self.sanitize(songID)
        lock.lock()
        let url = index[key]
        lock.unlock()
        guard let url else { return }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }

    var bytes: Int { CacheStore.directorySize(dir) }

    var count: Int {
        lock.lock(); defer { lock.unlock() }
        return index.count
    }

    // MARK: - 写

    /// 播放链路拿到地址后调它。已经在缓存里、已下载、或关了这项就直接返回。
    func store(songID: String, remoteURL: String, duration: Double = 0) {
        guard limitMB > 0 else { return }
        guard cachedFile(songID: songID) == nil else { return }
        guard let url = URL(string: remoteURL),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return }

        let cap = Self.sizeCap(duration: duration)
        queue.async { [weak self] in
            guard let self else { return }
            guard self.running < Self.maxConcurrent else { return }
            self.running += 1
            self.download(songID: songID, from: url, capBytes: cap)
        }
    }

    /// 一首歌该有多大：320kbps 约 40KB/s，正常体积不会超过「时长 × 40KB × 2」。
    /// 酷我 CDN 偶尔对某些地址吐几十 MB 的整档或错误体（日志里 4 分钟的歌存了 63MB），
    /// 照存就是白吃存储，还挤掉真正能用的缓存。
    private static func sizeCap(duration: Double) -> Int {
        let hardCap = 64 * 1024 * 1024
        guard duration > 0 else { return hardCap }
        let bytes = Int(duration * 40 * 1024 * 2)
        return min(max(bytes, 4 * 1024 * 1024), hardCap)
    }

    private func download(songID: String, from url: URL, capBytes: Int) {
        let request = URLRequest(url: url, timeoutInterval: 30)
        Net.session.downloadTask(with: request) { [weak self] tmp, response, error in
            guard let self else { return }
            defer {
                self.queue.async { self.running = max(0, self.running - 1) }
            }

            guard error == nil,
                  let tmp,
                  let http = response as? HTTPURLResponse,
                  http.statusCode < 300 else { return }

            let size = (try? tmp.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size >= Self.minValidBytes, size <= capBytes else {
                try? FileManager.default.removeItem(at: tmp)
                if size > capBytes {
                    Diagnostics.error("播放缓存", "体积异常丢弃 \(songID) \(CacheStore.human(size))（上限 \(CacheStore.human(capBytes))）")
                }
                return
            }

            // 扩展名决定 AVPlayer 认不认这个本地文件，必须留对
            let ext = Self.extensionFor(url: url, mime: http.mimeType)
            let key = Self.sanitize(songID)
            let target = self.dir.appendingPathComponent("\(key).\(ext)")

            self.queue.async {
                try? FileManager.default.removeItem(at: target)
                do {
                    try FileManager.default.moveItem(at: tmp, to: target)
                    self.lock.lock()
                    self.index[key] = target
                    self.lock.unlock()
                    Diagnostics.log("播放缓存", "已存 \(songID) \(CacheStore.human(size))")
                    self.enforceLimit()
                } catch {
                    try? FileManager.default.removeItem(at: tmp)
                }
            }
        }.resume()
    }

    // MARK: - 删

    func remove(songID: String) {
        let key = Self.sanitize(songID)
        queue.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let url = self.index.removeValue(forKey: key)
            self.lock.unlock()
            if let url { try? FileManager.default.removeItem(at: url) }
        }
    }

    /// 一键清空：设置页那个按钮走这里
    func clear() {
        queue.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.index.removeAll()
            self.lock.unlock()
            try? FileManager.default.removeItem(at: self.dir)
            try? FileManager.default.createDirectory(at: self.dir, withIntermediateDirectories: true)
        }
    }

    /// 三个月没再播过的边播边存文件直接删掉。
    ///
    /// 这块缓存的上限是 15 GB，靠「满了再淘汰」的话，一堆听一次就没再碰的歌会一直占着位置，
    /// 反倒把最近常听的新曲挤出去。按修改时间清一遍更实在：三个月没碰的，基本就是不会再听了。
    /// 修改时间在每次播放命中时会被 `touch` 更新，所以「常听的」永远不会被误删。
    func pruneStale(days: Int = 90) {
        let cutoff = Date().addingTimeInterval(-Double(days) * 24 * 3600)
        queue.async { [weak self] in
            guard let self else { return }
            let files = (try? FileManager.default.contentsOfDirectory(
                at: self.dir,
                includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
                options: [.skipsHiddenFiles])) ?? []

            var removed = 0
            var freed = 0
            for url in files {
                guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                      let modified = values.contentModificationDate,
                      modified < cutoff else { continue }
                let name = url.deletingPathExtension().lastPathComponent
                self.lock.lock()
                self.index.removeValue(forKey: name)
                self.lock.unlock()
                if (try? FileManager.default.removeItem(at: url)) != nil {
                    removed += 1
                    freed += values.fileSize ?? 0
                }
            }
            guard removed > 0 else { return }
            Diagnostics.log("播放缓存", "清理 \(days) 天没播过的 \(removed) 个，腾出 \(CacheStore.human(freed))")
        }
    }

    /// 超上限就按「最久没听」往后删，删到 80% 为止，避免每存一首都要删一次
    func enforceLimit() {
        let cap = limitMB * 1024 * 1024
        guard cap > 0 else { return }
        let total = CacheStore.directorySize(dir)
        guard total > cap else { return }

        let files = (try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles])) ?? []

        let sorted = files.compactMap { url -> (URL, Int, Date)? in
            guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) else { return nil }
            return (url, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)
        }.sorted { $0.2 < $1.2 }

        let target = Int(Double(cap) * 0.8)
        var current = total
        for (url, size, _) in sorted {
            guard current > target else { break }
            let name = url.deletingPathExtension().lastPathComponent
            lock.lock()
            index.removeValue(forKey: name)
            lock.unlock()
            try? FileManager.default.removeItem(at: url)
            current -= size
        }
        Diagnostics.log("播放缓存", "超上限，已淘汰到 \(CacheStore.human(max(0, current)))")
    }

    // MARK: - 索引

    private func rebuildIndex() {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return }
        lock.lock()
        for url in files {
            index[url.deletingPathExtension().lastPathComponent] = url
        }
        lock.unlock()
    }

    /// 文件名要能落地：songID 里可能带 `/`、`:`、空格，统一换成下划线。
    /// 幂等，所以索引既可以直接用返回值当 key
    static func sanitize(_ songID: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = songID.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        return String(String(cleaned).prefix(120))
    }

    private static func extensionFor(url: URL, mime: String?) -> String {
        let fromPath = url.pathExtension.lowercased()
        let known = ["mp3", "m4a", "aac", "flac", "wav", "ogg", "opus", "mp4", "m4b"]
        if known.contains(fromPath) { return fromPath }

        switch (mime ?? "").lowercased() {
        case "audio/mpeg", "audio/mp3": return "mp3"
        case "audio/mp4", "audio/x-m4a", "audio/m4a": return "m4a"
        case "audio/aac", "audio/x-aac": return "aac"
        case "audio/flac", "audio/x-flac": return "flac"
        case "audio/ogg", "audio/opus": return "ogg"
        case "audio/wav", "audio/x-wav": return "wav"
        default: return "m4a"
        }
    }
}

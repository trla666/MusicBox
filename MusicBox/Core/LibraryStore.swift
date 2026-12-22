import Foundation
import AVFoundation
import Combine

/// 本地歌库：所有数据都存在 App 沙盒的 Documents 里，不联网、不登录。
final class LibraryStore: ObservableObject {
    static let shared = LibraryStore()

    @Published private(set) var songs: [Song] = []
    @Published private(set) var playlists: [Playlist] = [.liked]
    /// 最近播放（最新在前，最多 50 条，含在线歌曲）
    @Published private(set) var historySongs: [Song] = []
    /// 收藏的在线歌单（只存元信息，点进去再拉歌）
    @Published private(set) var savedPlaylists: [SavedPlaylist] = []
    /// 最近一次导入失败的原因，供界面提示
    @Published var lastImportError: String?

    private let fm = FileManager.default

    private init() {
        load()
        rescanFolder()
    }

    // MARK: - 路径

    var documentsDir: URL { AppPaths.documentsDir }
    var musicDir: URL { AppPaths.musicDir }
    var coverDir: URL { AppPaths.coverDir }
    private var indexURL: URL { AppPaths.indexURL }

    // MARK: - 持久化

    private struct Snapshot: Codable {
        var songs: [Song]
        var playlists: [Playlist]
        var historySongs: [Song]?
        var savedPlaylists: [SavedPlaylist]?
    }

    func load() {
        guard let data = try? Data(contentsOf: indexURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let snapshot = try? decoder.decode(Snapshot.self, from: data) else { return }
        songs = snapshot.songs
        playlists = snapshot.playlists.isEmpty ? [.liked] : snapshot.playlists
        historySongs = snapshot.historySongs ?? []
        savedPlaylists = snapshot.savedPlaylists ?? []
    }

    /// 合并写盘：0.5 秒内的多次改动只落一次盘，且编码和写入都在后台线程。
    /// 以前每收藏一首 / 每记一次播放都在主线程全量编码 + 原子写，库一大就掉帧。
    private var saveWork: DispatchWorkItem?

    func save() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.saveWork = nil
            self?.writeNow()
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    /// 必须立刻落盘的场合（App 要进后台、导入/删除刚结束）用它
    func saveImmediately() {
        saveWork?.cancel()
        saveWork = nil
        writeNow()
    }

    private func writeNow() {
        // 快照在主线程取，编码和写文件丢后台，不占 UI 线程
        let snapshot = Snapshot(songs: songs, playlists: playlists,
                                historySongs: historySongs, savedPlaylists: savedPlaylists)
        let url = indexURL
        DispatchQueue.global(qos: .utility).async {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            guard let data = try? encoder.encode(snapshot) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    // MARK: - 收藏的在线歌单

    func isSavedPlaylist(_ id: String) -> Bool {
        savedPlaylists.contains { $0.id == id }
    }

    /// 点一次收藏，再点取消；返回收藏后的状态
    @discardableResult
    func toggleSavePlaylist(id: String,
                            name: String,
                            cover: String,
                            creator: String = "",
                            trackCount: Int = 0) -> Bool {
        if let index = savedPlaylists.firstIndex(where: { $0.id == id }) {
            savedPlaylists.remove(at: index)
            save()
            return false
        }
        savedPlaylists.insert(
            SavedPlaylist(id: id, name: name, cover: cover, creator: creator, trackCount: trackCount),
            at: 0
        )
        save()
        return true
    }

    func removeSavedPlaylist(_ id: String) {
        savedPlaylists.removeAll { $0.id == id }
        save()
    }

    // MARK: - 备份 / 恢复

    /// 把歌单、收藏、播放历史导成一个可读 JSON（不含音频文件本身，音频还在沙盒里）
    func exportBackup() -> URL? {
        let snapshot = Snapshot(songs: songs, playlists: playlists,
                                historySongs: historySongs, savedPlaylists: savedPlaylists)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(snapshot) else {
            Diagnostics.error("备份", "编码失败")
            return nil
        }

        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmm"
        let url = documentsDir.appendingPathComponent("Trla备份-\(f.string(from: Date())).json")
        do {
            try data.write(to: url, options: .atomic)
            Diagnostics.ok("备份", "导出 \(songs.count) 首 / \(playlists.count) 个歌单")
            return url
        } catch {
            Diagnostics.error("备份", "写入失败 \(error.localizedDescription)")
            return nil
        }
    }

    /// 从备份恢复：按 id 去重合并，只增不删，绝不覆盖现有数据和本地音频
    func importBackup(from url: URL) -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        guard let data = try? Data(contentsOf: url) else {
            return "读不到这个文件"
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let snapshot = try? decoder.decode(Snapshot.self, from: data) else {
            return "不像是 Trla 的备份文件"
        }

        var known = Set(songs.map(\.id))
        var addedSongs = 0
        for song in snapshot.songs where !known.contains(song.id) {
            songs.append(song)
            known.insert(song.id)
            addedSongs += 1
        }

        var addedLists = 0
        for list in snapshot.playlists {
            if let idx = playlists.firstIndex(where: { $0.id == list.id }) {
                playlists[idx].songIDs = Array(Set(playlists[idx].songIDs).union(list.songIDs))
            } else {
                playlists.append(list)
                addedLists += 1
            }
        }
        if !playlists.contains(where: { $0.id == "liked" }) {
            playlists.insert(.liked, at: 0)
        }

        if historySongs.isEmpty, let history = snapshot.historySongs {
            historySongs = history
        }

        save()
        Diagnostics.ok("备份", "恢复 \(addedSongs) 首 / 新增 \(addedLists) 个歌单")
        return "合并了 \(addedSongs) 首、\(addedLists) 个歌单"
    }

    // MARK: - 播放历史

    /// 记录一次播放：同一首提到最前，最多留 50 条
    func recordPlay(_ song: Song) {
        guard !song.id.isEmpty else { return }

        var list = historySongs.filter { $0.id != song.id }
        list.insert(song, at: 0)
        historySongs = Array(list.prefix(50))

        // 累计播放次数：先确保这首在库里，否则统计会漏掉在线歌
        if let index = songs.firstIndex(where: { $0.id == song.id }) {
            songs[index].playCount = (songs[index].playCount ?? 0) + 1
        } else {
            var fresh = song
            fresh.playCount = 1
            songs.append(fresh)
        }

        save()
    }

    // MARK: - 最近播放

    func clearHistory() {
        guard !historySongs.isEmpty else { return }
        historySongs = []
        save()
    }

    func removeHistory(_ songID: String) {
        historySongs.removeAll { $0.id == songID }
        save()
    }

    // MARK: - 导入

    /// 从文件 App 或其它 App 拷进来的音频，复制到 Music 目录并入库
    @discardableResult
    func importAudio(from url: URL) -> Song? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        try? fm.createDirectory(at: musicDir, withIntermediateDirectories: true)

        let fileName = url.lastPathComponent
        guard !fileName.isEmpty else {
            lastImportError = "文件没有文件名"
            return nil
        }
        let dest = musicDir.appendingPathComponent(fileName)
        if fm.fileExists(atPath: dest.path) {
            try? fm.removeItem(at: dest)
        }

        // 1) 直接拷贝
        if (try? fm.copyItem(at: url, to: dest)) != nil {
            return finishImport(fileName: fileName)
        }

        // 2) 走文件协调器（iCloud / 第三方文件提供者常用）
        var coordinatorError: NSError?
        var copied = false
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinatorError) { readURL in
            if (try? fm.copyItem(at: readURL, to: dest)) != nil { copied = true }
        }
        if copied { return finishImport(fileName: fileName) }

        // 3) 读进内存再落盘（小文件、受限路径兜底）
        if let data = try? Data(contentsOf: url), !data.isEmpty,
           (try? data.write(to: dest, options: .atomic)) != nil {
            return finishImport(fileName: fileName)
        }

        let reason = coordinatorError?.localizedDescription
            ?? "无法读取文件（若是 iCloud 文件，请先在「文件」App 里下载到本机）"
        lastImportError = "\(fileName)：\(reason)"
        return nil
    }

    private func finishImport(fileName: String) -> Song {
        let title = (fileName as NSString).deletingPathExtension
        let song = Song(title: title, localFile: fileName, source: "本地")
        songs.append(song)
        save()
        refreshMetadata(for: song.id)
        lastImportError = nil
        return song
    }

    /// 扫一遍 Music 目录，把用户手动丢进来的音频补进歌库
    func rescanFolder() {
        try? fm.createDirectory(at: musicDir, withIntermediateDirectories: true)
        guard let files = try? fm.contentsOfDirectory(at: musicDir,
                                                      includingPropertiesForKeys: nil,
                                                      options: [.skipsHiddenFiles]) else { return }
        let audioExts: Set<String> = ["mp3", "m4a", "aac", "flac", "wav", "aiff", "alac", "ogg", "opus"]
        var changed = false
        for file in files where audioExts.contains(file.pathExtension.lowercased()) {
            let name = file.lastPathComponent
            if songs.contains(where: { $0.localFile == name }) { continue }
            let song = Song(title: (name as NSString).deletingPathExtension,
                            localFile: name,
                            source: "本地")
            songs.append(song)
            changed = true
            refreshMetadata(for: song.id)
        }
        if changed { save() }
    }

    /// 异步补时长和内嵌封面
    private func refreshMetadata(for songID: String) {
        guard let index = songs.firstIndex(where: { $0.id == songID }),
              let file = songs[index].localFile else { return }
        let url = musicDir.appendingPathComponent(file)

        Task { @MainActor in
            let asset = AVURLAsset(url: url)
            var seconds: Double = 0
            if let duration = try? await asset.load(.duration) {
                let value = CMTimeGetSeconds(duration)
                if value.isFinite, value > 0 { seconds = value }
            }

            var changed = false
            if seconds > 0, let i = self.songs.firstIndex(where: { $0.id == songID }), self.songs[i].duration == 0 {
                self.songs[i].duration = seconds
                changed = true
            }

            if let meta = try? await asset.load(.commonMetadata) {
                for item in meta {
                    if item.commonKey == .commonKeyArtist {
                        if let artist = try? await item.load(.stringValue),
                           !artist.isEmpty,
                           let i = self.songs.firstIndex(where: { $0.id == songID }),
                           self.songs[i].artist == "未知歌手" {
                            self.songs[i].artist = artist
                            changed = true
                        }
                    }
                    if item.commonKey == .commonKeyArtwork {
                        if let data = try? await item.load(.dataValue),
                           let i = self.songs.firstIndex(where: { $0.id == songID }),
                           self.songs[i].coverFile == nil {
                            try? FileManager.default.createDirectory(at: self.coverDir,
                                                                    withIntermediateDirectories: true)
                            let coverName = songID + ".jpg"
                            let coverURL = self.coverDir.appendingPathComponent(coverName)
                            try? data.write(to: coverURL, options: .atomic)
                            self.songs[i].coverFile = coverName
                            changed = true
                        }
                    }
                }
            }

            if changed { self.save() }
        }
    }

    // MARK: - 在线歌曲

    /// 在线歌曲入库（同一直链只存一次）
    func addRemote(_ song: Song) {
        if let key = song.remoteURL, songs.contains(where: { $0.remoteURL == key }) { return }
        songs.append(song)
        save()
    }

    // MARK: - 删除

    func delete(_ song: Song) {
        if let file = song.localFile {
            try? fm.removeItem(at: musicDir.appendingPathComponent(file))
        }
        songs.removeAll { $0.id == song.id }
        for i in playlists.indices {
            playlists[i].songIDs.removeAll { $0 == song.id }
        }
        save()
    }

    /// 批量删除下载：库里一次性摘掉，本地文件丢到后台删，只写一次盘。
    /// 单曲删除也走这里，省得两套逻辑各写各的
    func deleteDownloads(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        let files = songs.filter { ids.contains($0.id) }.compactMap(\.localFile)
        songs.removeAll { ids.contains($0.id) }
        for i in playlists.indices {
            playlists[i].songIDs.removeAll { ids.contains($0) }
        }
        // 播放队列里还留着的话一起摘掉，不然下一首会去点一个已经没有文件的地址
        PlayerEngine.shared.forgetSongs(ids)
        save()

        guard !files.isEmpty else { return }
        let fm = self.fm
        let dir = musicDir
        DispatchQueue.global(qos: .utility).async {
            for name in files {
                try? fm.removeItem(at: dir.appendingPathComponent(name))
            }
        }
    }

    // MARK: - 喜欢

    var likedSongs: [Song] {
        let ids = playlists.first(where: { $0.id == "liked" })?.songIDs ?? []
        return ids.compactMap { id in songs.first(where: { $0.id == id }) }
    }

    var downloadedSongs: [Song] {
        songs.filter { $0.isDownloaded }
    }

    func isLiked(_ songID: String) -> Bool {
        playlists.first(where: { $0.id == "liked" })?.songIDs.contains(songID) ?? false
    }

    func toggleLike(_ songID: String) {
        guard let index = playlists.firstIndex(where: { $0.id == "liked" }) else { return }
        if let pos = playlists[index].songIDs.firstIndex(of: songID) {
            playlists[index].songIDs.remove(at: pos)
        } else {
            playlists[index].songIDs.insert(songID, at: 0)
        }
        save()
    }

    /// 整体写入一首歌（存在则更新，不存在则追加）
    func upsert(_ song: Song) {
        if let index = songs.firstIndex(where: { $0.id == song.id }) {
            songs[index] = song
        } else {
            songs.append(song)
        }
        save()
    }

    /// 导入歌单：歌曲一并入库，返回新歌单
    @discardableResult
    func addPlaylist(name: String, songs newSongs: [Song]) -> Playlist {
        var ids: [String] = []
        for song in newSongs {
            if !songs.contains(where: { $0.id == song.id }) {
                songs.append(song)
            }
            if !ids.contains(song.id) {
                ids.append(song.id)
            }
        }
        let playlist = Playlist(name: name, songIDs: ids)
        playlists.append(playlist)
        save()
        return playlist
    }

    /// 歌单里实际可用的歌
    func songs(in playlist: Playlist) -> [Song] {
        playlist.songIDs.compactMap { id in songs.first(where: { $0.id == id }) }
    }

    func deletePlaylist(_ playlist: Playlist) {
        playlists.removeAll { $0.id == playlist.id && $0.id != "liked" }
        save()
    }

    /// 改名（"我喜欢"不允许改名）
    func renamePlaylist(_ id: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, id != "liked" else { return }
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[index].name = String(trimmed.prefix(40))
        save()
    }

    /// 把一首歌加进指定歌单（已经在了就不重复加，新加的放最前）
    func addSong(_ songID: String, toPlaylist id: String) {
        guard id != "liked" else { return }
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        guard !playlists[index].songIDs.contains(songID) else { return }
        playlists[index].songIDs.insert(songID, at: 0)
        save()
    }

    /// 把一首歌从歌单里拿掉（歌本身还在歌库里）
    func removeSong(_ songID: String, fromPlaylist id: String) {
        guard id != "liked" else { return }
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[index].songIDs.removeAll { $0 == songID }
        save()
    }

    /// 把一首在线歌确保在歌库里（收藏/下载前调用）
    func ensureSong(_ song: Song) {
        guard !songs.contains(where: { $0.id == song.id }) else { return }
        songs.append(song)
        save()
    }

    /// 歌词拿到后回写
    func updateLyric(songID: String, lyric: String) {
        guard let index = songs.firstIndex(where: { $0.id == songID }) else { return }
        guard songs[index].lyric != lyric else { return }
        songs[index].lyric = lyric
        save()
    }

    func song(withID id: String) -> Song? {
        songs.first(where: { $0.id == id })
    }
}

/// 收藏的在线歌单（不存歌曲列表，只存元信息，避免本地库越来越肿）
struct SavedPlaylist: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var cover: String
    var creator: String
    var trackCount: Int
    var savedAt: Date = Date()
}

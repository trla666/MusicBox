import Foundation
import AVFoundation
import MediaPlayer
import Combine
import UIKit

/// 播放内核：AVPlayer + 后台播放 + 锁屏信息 + 耳机/锁屏控制
final class PlayerEngine: ObservableObject {
    static let shared = PlayerEngine()

    @Published private(set) var currentSong: Song?
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var queue: [Song] = []

    @Published var repeatMode: RepeatMode = .all
    @Published var isShuffle = false

    /// 正在向音源脚本要播放地址
    @Published private(set) var isResolving = false
    /// 解析/播放失败提示
    @Published var errorMessage: String?

    /// 睡眠定时剩余秒数（0 = 未启用）
    @Published private(set) var sleepRemaining: Int = 0

    private var sleepTimer: Timer?

    /// 每次发起播放自增，用于丢弃过期的解析回调（防止连点串音）
    private var resolveToken = 0

    /// 音质偏好：flac / 320k / 128k
    var preferredQuality: String {
        get { UserDefaults.standard.string(forKey: "trla.quality") ?? "320k" }
        set { UserDefaults.standard.set(newValue, forKey: "trla.quality") }
    }

    /// 开启睡眠定时（分钟），到点自动暂停
    func startSleepTimer(minutes: Int) {
        sleepTimer?.invalidate()
        sleepTimer = nil
        guard minutes > 0 else {
            sleepRemaining = 0
            return
        }
        sleepRemaining = minutes * 60
        sleepTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            if self.sleepRemaining > 1 {
                self.sleepRemaining -= 1
            } else {
                timer.invalidate()
                self.sleepTimer = nil
                self.sleepRemaining = 0
                self.pause()
            }
        }
    }

    enum RepeatMode: String, CaseIterable {
        case off, all, one

        var icon: String {
            switch self {
            case .off: return "repeat"
            case .all: return "repeat"
            case .one: return "repeat.1"
            }
        }
    }

    private let player = AVPlayer()
    private var timeObserver: Any?
    private var cancellables = Set<AnyCancellable>()

    private init() {
        configureAudioSession()
        setupRemoteCommands()
        setupObservers()
    }

    // MARK: - 准备

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
    }

    private func setupObservers() {
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self else { return }
            self.currentTime = CMTimeGetSeconds(time)
            if let item = self.player.currentItem {
                let total = CMTimeGetSeconds(item.duration)
                if total.isFinite, total > 0, self.duration == 0 {
                    self.duration = total
                }
            }
        }

        NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.handleItemEnded()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshNowPlaying()
            }
            .store(in: &cancellables)
    }

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.nextTrackCommand.isEnabled = true
        center.previousTrackCommand.isEnabled = true
        center.changePlaybackPositionCommand.isEnabled = true

        center.playCommand.addTarget { [weak self] _ -> MPRemoteCommandHandlerStatus in
            guard let self else { return .commandFailed }
            Task { @MainActor in self.resume() }
            return .success
        }

        center.pauseCommand.addTarget { [weak self] _ -> MPRemoteCommandHandlerStatus in
            guard let self else { return .commandFailed }
            Task { @MainActor in self.pause() }
            return .success
        }

        center.togglePlayPauseCommand.addTarget { [weak self] _ -> MPRemoteCommandHandlerStatus in
            guard let self else { return .commandFailed }
            Task { @MainActor in self.togglePlayPause() }
            return .success
        }

        center.nextTrackCommand.addTarget { [weak self] _ -> MPRemoteCommandHandlerStatus in
            guard let self else { return .commandFailed }
            Task { @MainActor in self.next() }
            return .success
        }

        center.previousTrackCommand.addTarget { [weak self] _ -> MPRemoteCommandHandlerStatus in
            guard let self else { return .commandFailed }
            Task { @MainActor in self.previous() }
            return .success
        }

        center.changePlaybackPositionCommand.addTarget { [weak self] event -> MPRemoteCommandHandlerStatus in
            guard let self, let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let target = e.positionTime
            Task { @MainActor in self.seek(to: target) }
            return .success
        }
    }

    // MARK: - 播放控制

    /// 播放指定歌曲；传入 songs 时会把它设为当前播放队列
    /// 没有直链的在线歌会先向音源脚本要地址，拿到再播
    func play(_ song: Song, queue songs: [Song]? = nil) {
        if let songs, !songs.isEmpty {
            self.queue = songs
        }
        if queue.isEmpty {
            queue = [song]
        }

        if song.playableURL(in: LibraryStore.shared.musicDir) != nil {
            startPlayback(song)
            loadLyricIfNeeded(song)
            return
        }

        guard let sourceKey = song.sourceKey else {
            currentSong = song
            isPlaying = false
            errorMessage = "这首歌没有可播放的地址"
            return
        }

        currentSong = song
        isPlaying = false
        isResolving = true
        errorMessage = nil

        Diagnostics.log("播放", "点歌《\(song.title)》/ \(song.artist)  源=\(sourceKey)  rid=\(song.songmid ?? "-")  音质=\(preferredQuality)")

        resolveToken += 1
        let token = resolveToken

        func finish(_ url: String?, _ error: String?) {
            guard self.resolveToken == token else {
                Diagnostics.log("播放", "丢弃过期回调 token=\(token)")
                return
            }
            self.isResolving = false
            guard let url, !url.isEmpty else {
                let reason = error ?? "没拿到播放地址，换个源试试"
                self.errorMessage = reason
                Diagnostics.error("播放", "三级全失败：\(reason)")
                return
            }
            Diagnostics.ok("播放", "拿到地址 \(url.prefix(72))")
            var resolved = song
            resolved.remoteURL = url
            self.replaceInQueue(resolved)
            self.startPlayback(resolved)
            self.loadLyricIfNeeded(resolved)
        }

        // 走三级链路，每一级都先验证地址真能取到数据
        resolveStep1(song, sourceKey: sourceKey, done: finish)
    }

    /// 第 1 级：酷我 rid 直接换地址
    private func resolveStep1(_ song: Song,
                              sourceKey: String,
                              done: @escaping (String?, String?) -> Void) {
        if sourceKey == "kw", let rid = song.songmid, !rid.isEmpty {
            Diagnostics.log("第1级", "酷我 rid 换址 rid=\(rid)")
            KuwoService.shared.resolveByRID(rid, quality: preferredQuality) { [weak self] url, _ in
                guard let self else { return }
                self.probe(url) { ok in
                    if ok {
                        done(url, nil)
                    } else {
                        self.resolveStep2(song, sourceKey: sourceKey, done: done)
                    }
                }
            }
            return
        }
        resolveStep2(song, sourceKey: sourceKey, done: done)
    }

    /// 第 2 级：按「歌名 + 歌手」在酷我匹配
    private func resolveStep2(_ song: Song,
                              sourceKey: String,
                              done: @escaping (String?, String?) -> Void) {
        Diagnostics.log("第2级", "按「\(song.title) / \(song.artist)」在酷我匹配")
        KuwoService.shared.resolveBySong(title: song.title,
                                         artist: song.artist,
                                         quality: preferredQuality) { [weak self] url, _ in
            guard let self else { return }
            self.probe(url) { ok in
                if ok {
                    done(url, nil)
                } else {
                    self.resolveStep3(song, sourceKey: sourceKey, done: done)
                }
            }
        }
    }

    /// 第 3 级：洛雪音源脚本
    private func resolveStep3(_ song: Song,
                              sourceKey: String,
                              done: @escaping (String?, String?) -> Void) {
        Diagnostics.log("第3级", "交给音源脚本 source=\(sourceKey)")
        SourceEngine.shared.resolveMusicURL(source: sourceKey,
                                            musicInfo: song.musicInfo(),
                                            quality: preferredQuality) { [weak self] url, error in
            guard let self else { return }
            self.probe(url) { ok in
                if ok {
                    done(url, nil)
                } else if let error, !error.isEmpty {
                    done(nil, error)
                } else {
                    done(nil, "音源给的地址已失效（CDN 拒绝）")
                }
            }
        }
    }

    /// 播放前先探一下地址是否真能取到数据
    /// 现实里脚本经常返回已经 410 的签名链接，不验证就会「转圈然后无声」
    private func probe(_ url: String?, completion: @escaping (Bool) -> Void) {
        guard let url, !url.isEmpty, let link = URL(string: url) else {
            completion(false)
            return
        }

        var request = URLRequest(url: link)
        request.httpMethod = "GET"
        request.timeoutInterval = 6
        request.setValue("bytes=0-1", forHTTPHeaderField: "Range")
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X)",
                         forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: request) { _, response, error in
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let ok = error == nil && (code == 200 || code == 206)
            if ok {
                Diagnostics.ok("验链", "HTTP \(code)")
            } else {
                let reason = error?.localizedDescription ?? "非 200/206"
                Diagnostics.error("验链", "HTTP \(code) \(reason)")
            }
            DispatchQueue.main.async { completion(ok) }
        }.resume()
    }

    private func startPlayback(_ song: Song) {
        currentSong = song
        guard let url = song.playableURL(in: LibraryStore.shared.musicDir) else {
            isPlaying = false
            errorMessage = "这个地址打不开，换一首试试"
            return
        }

        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        currentTime = 0
        duration = song.duration
        player.play()
        isPlaying = true
        errorMessage = nil
        LibraryStore.shared.recordPlay(song)
        refreshNowPlaying()
    }

    /// 解析出直链后把队列里的占位替换掉，避免下次播放重复解析
    private func replaceInQueue(_ song: Song) {
        if let index = queue.firstIndex(where: { $0.id == song.id }) {
            queue[index] = song
        }
        currentSong = song
    }

    /// 在线歌没有歌词时拉一份
    private func loadLyricIfNeeded(_ song: Song) {
        guard (song.lyric ?? "").isEmpty, let songmid = song.songmid, !songmid.isEmpty else { return }

        // 酷我来源走酷我歌词，其它走网易云
        if song.sourceKey == "kw" {
            KuwoService.shared.fetchLyric(rid: songmid) { [weak self] text in
                guard let self, let text, !text.isEmpty else { return }
                guard self.currentSong?.id == song.id else { return }
                self.currentSong?.lyric = text
                LibraryStore.shared.updateLyric(songID: song.id, lyric: text)
            }
            return
        }

        MusicSearchService.shared.fetchLyric(songID: songmid) { [weak self] text in
            guard let self, let text, !text.isEmpty else { return }
            guard self.currentSong?.id == song.id else { return }
            self.currentSong?.lyric = text
            LibraryStore.shared.updateLyric(songID: song.id, lyric: text)
        }
    }

    func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            resume()
        }
    }

    func resume() {
        guard currentSong != nil else { return }
        if player.currentItem == nil {
            if let song = currentSong { play(song) }
            return
        }
        player.play()
        isPlaying = true
        refreshNowPlaying()
    }

    func pause() {
        player.pause()
        isPlaying = false
        refreshNowPlaying()
    }

    func seek(to seconds: Double) {
        let target = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        player.seek(to: target)
        currentTime = max(0, seconds)
        refreshNowPlaying()
    }

    func next() {
        guard !queue.isEmpty, let current = currentSong else { return }
        if isShuffle {
            if let random = queue.randomElement(), queue.count > 1 {
                play(random)
                return
            }
        }
        guard let index = queue.firstIndex(where: { $0.id == current.id }) else { return }
        let nextIndex = index + 1
        if nextIndex < queue.count {
            play(queue[nextIndex])
        } else if repeatMode == .all {
            play(queue[0])
        } else {
            pause()
        }
    }

    func previous() {
        guard !queue.isEmpty, let current = currentSong else { return }
        if currentTime > 3 {
            seek(to: 0)
            return
        }
        guard let index = queue.firstIndex(where: { $0.id == current.id }) else { return }
        if index > 0 {
            play(queue[index - 1])
        } else if repeatMode == .all {
            play(queue[queue.count - 1])
        } else {
            seek(to: 0)
        }
    }

    func cycleRepeatMode() {
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
    }

    private func handleItemEnded() {
        if repeatMode == .one {
            seek(to: 0)
            resume()
        } else {
            next()
        }
    }

    // MARK: - 锁屏信息

    private func refreshNowPlaying() {
        guard let song = currentSong else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.title,
            MPMediaItemPropertyArtist: song.artist,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]

        if let image = coverImage(for: song) {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }

        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func coverImage(for song: Song) -> UIImage? {
        guard let file = song.coverFile else { return nil }
        let url = LibraryStore.shared.coverDir.appendingPathComponent(file)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }
}

import Foundation
import AVFoundation
import MediaPlayer
import Combine
import UIKit
import SwiftUI

/// 播放内核：AVPlayer + 后台播放 + 锁屏信息 + 耳机/锁屏控制
final class PlayerEngine: ObservableObject {
    static let shared = PlayerEngine()

    @Published private(set) var currentSong: Song?
    @Published private(set) var isPlaying = false
    /// 注意：故意不加 @Published。进度走 PlaybackProgress 单独广播，
    /// 否则半秒一次的进度会让整个播放页跟着重算（发热、掉帧的老根子）。
    private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var queue: [Song] = []

    @Published var repeatMode: RepeatMode = .all {
        // 只有 FM 模式才让锁屏露出 👍/👎：普通播放时那两颗会让人以为在给歌单打分
        didSet { refreshFeedbackAvailability() }
    }
    @Published var isShuffle = false

    /// 这一次是从哪儿起的。界面上「在不在台里」只认它。
    @Published private(set) var playOrigin: PlayOrigin = .playlist

    /// 当前这首是不是电台给的
    var isStationOn: Bool { playOrigin == .station }

    /// 开台之前手里那份队列，关台时原样退回去（两边队列不能混）
    private var stashedQueue: [Song] = []
    private var stashedRepeatMode: RepeatMode = .all

    /// 用户自己在循环菜单里选了「漫游续歌」：这是他的明确选择，
    /// 不能因为切了首歌就被当成上次开台留下的残留一起清掉。
    private var userPickedRadio = false

    /// 正在向音源脚本要播放地址
    @Published private(set) var isResolving = false
    /// 解析/播放失败提示
    @Published var errorMessage: String?

    /// 睡眠定时剩余秒数（0 = 未启用）
    @Published private(set) var sleepRemaining: Int = 0
    /// 队列最后一首放完，自动按当前歌手再拉一批接着放（"漫游"）
    @Published var autoRadio: Bool = (UserDefaults.standard.object(forKey: "trla.autoRadio") as? Bool) ?? true {
        didSet { UserDefaults.standard.set(autoRadio, forKey: "trla.autoRadio") }
    }
    @Published private(set) var isRadioLoading = false
    @Published private(set) var radioMessage: String?

    /// 这次播放最终是哪个音源给的地址，播出来后显示在歌名下面
    @Published private(set) var resolvedVia: String?

    /// 走 GD 音乐台拿到的地址，标签上要写清是谁给的（不然跟脚本出的网易云地址分不开）
    private var pendingServedBy: String?

    /// 正在跟 GD 并行竞速：这期间降级链里就别再重复打一遍 GD 了
    private var gdRaceActive = false

    /// 等听够了再落边的缓存任务。
    ///
    /// 边播边存是**另一条连接**再下一次整首：播放流一份流量、缓存下载又是一份。
    /// 切歌快的时候，听二十秒就跳走的歌根本没有存的必要，那份就是纯白烧。
    /// 所以先记在这儿，听到一定比例才真正开下；中途切走，这项直接作废。
    private var pendingCache: (songID: String, url: String, duration: Double, need: Double)?

    /// 歌词整体偏移（秒）。LRC 时间轴不准时，用它把歌词整体前后挪
    @Published private(set) var lyricOffset: Double = UserDefaults.standard.double(forKey: "trla.lyricOffset")

    /// 把「切歌 / 播放暂停」这两个低频状态桥到 NowPlayingState，列表行订阅它就不用订阅整个播放器
    private var nowPlayingBridge: Set<AnyCancellable> = []

    private var sleepTimer: Timer?

    /// 每次发起播放自增，用于丢弃过期的解析回调（防止连点串音）
    private var resolveToken = 0

    /// 正在为大图封面（锁屏 / 灵动岛）拉取的那首歌，防止同一首反复请求
    private var artworkFetchingFor: String?

    /// 音质偏好：flac / 320k / 128k
    var preferredQuality: String {
        get { UserDefaults.standard.string(forKey: "trla.quality") ?? "320k" }
        set { UserDefaults.standard.set(newValue, forKey: "trla.quality") }
    }

    /// 蜂窝下省流量：默认开。
    /// 走蜂窝（或个人热点、系统低数据模式）时把码率压到 128k。流量多、不在乎大小的时候可以关掉，
    /// 关了之后蜂窝也按 `preferredQuality` 走，一点不压。
    var saveDataOnCellular: Bool {
        get {
            let defaults = UserDefaults.standard
            // 没存过就按开：老用户升级上来要保住原来「自动省」的行为
            guard defaults.object(forKey: "trla.saveDataCellular") != nil else { return true }
            return defaults.bool(forKey: "trla.saveDataCellular")
        }
        set { UserDefaults.standard.set(newValue, forKey: "trla.saveDataCellular") }
    }

    /// 这一次取地址真正用的码率。
    ///
    /// 省流量开着、又确实在蜂窝 / 个人热点 / 系统低数据模式下，才压到 128k：
    /// 320k 一首 4 分钟 9.6 MB，128k 只有 3.8 MB。走 Wi-Fi 或者省流量关掉了，就按用户选的档位来。
    /// 设置页显示的仍是 `preferredQuality`，别让人以为自己选的档位被改了。
    var effectiveQuality: String {
        guard saveDataOnCellular, NetworkCondition.shared.shouldSaveData else { return preferredQuality }
        return "128k"
    }

    /// 开启睡眠定时（分钟），到点自动暂停
    func setLyricOffset(_ value: Double) {
        let clamped = max(-3, min(3, value))
        lyricOffset = clamped
        UserDefaults.standard.set(clamped, forKey: "trla.lyricOffset")
        Diagnostics.log("歌词", "偏移调到 \(String(format: "%.1f", clamped))s")
    }

    func startSleepTimer(minutes: Int) {
        sleepTimer?.invalidate()
        sleepTimer = nil
        guard minutes > 0 else {
            sleepRemaining = 0
            player.volume = 1          // 取消定时要把渐弱过的音量还回去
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
                // 最后 30 秒慢慢收到几乎听不见再暂停，别在耳朵边啪一下断掉
                if self.sleepRemaining <= 30 {
                    self.player.volume = max(0.02, Float(self.sleepRemaining) / 30.0)
                }
            } else {
                timer.invalidate()
                self.sleepTimer = nil
                self.sleepRemaining = 0
                self.pause()
                self.player.volume = 1
            }
        }
    }

    /// 四种「放完这首之后干什么」。
    /// 以前是三档、而且前两档共用一张 `repeat` 图标，只有颜色不同，用户根本看不出自己在哪一档；
    /// 现在四档四个形状、并且点一下弹菜单而不是逐档轮换，不用背顺序。
    enum RepeatMode: String, CaseIterable, Identifiable {
        case off        // 顺序播放：播完队尾就停
        case all        // 列表循环
        case one        // 单曲循环
        case radio      // 漫游：队尾按这歌的口味接着推

        var id: String { rawValue }

        var icon: String {
            switch self {
            // 顺序播放原来是一根裸箭头，跟「下一首」长得一样，看不出是在讲模式；
            // 换成「箭头撞到一条线」，一眼就是"播到头就停"
            case .off: return "arrow.right.to.line"
            case .all: return "repeat"
            case .one: return "repeat.1"
            case .radio: return "infinity"
            }
        }

        var title: String {
            switch self {
            case .off: return "顺序播放"
            case .all: return "列表循环"
            case .one: return "单曲循环"
            case .radio: return "漫游续歌"
            }
        }

        var hint: String {
            switch self {
            case .off: return "播完就停"
            case .all: return "播完回到第一首"
            case .one: return "这首一直重播"
            case .radio: return "按这歌的口味一直推"
            }
        }
    }

    /// 这一次的声音到底是「从哪儿起的」。
    ///
    /// 以前 FM 页拿 `repeatMode == .radio` 当「在台里」的判据，这是错的：
    /// repeatMode 会被持久化，上次开着台退出，下次开机放一首飙升榜的歌，
    /// FM 页照样写「已开台 / 这首是 FM 推的」，队列放完还会自作主张接着推。
    /// 现在改成显式记录来源，界面上所有「在不在台里」一律只认它。
    enum PlayOrigin: String {
        case station      // 电台推的
        case playlist     // 歌单 / 收藏 / 下载 / 搜索 / 本地，都算「自己的库」
    }

    private let player = AVPlayer()
    private var timeObserver: Any?
    private var cancellables = Set<AnyCancellable>()

    // MARK: 播放状态持久化（杀掉进程也能接着听）

    private struct SavedState: Codable {
        var queue: [Song]
        var currentID: String?
        var position: Double
        var isShuffle: Bool
        var repeatMode: String
        var rate: Float?
    }

    private var saveWork: DispatchWorkItem?
    private var progressTick = 0
    /// 上一次「提前备货」的时间，用来给预取加冷却，别在失败时每 0.5 秒重打一遍
    private var lastPrefetchAt = Date.distantPast
    /// 上一次因为「真实时长跟元数据对不上」被跳掉的歌：同一首不反复跳，免得在几首之间弹跳
    private var lastMismatchSongID: String?
    /// 被打断前是不是正在播，中断结束后靠它决定要不要自己接着播
    private var resumeAfterInterruption = false
    private var pendingSeek: Double = 0
    private var pendingSongID: String?

    // MARK: 无声自愈
    // 「播着播着没声了，进度条还在走」是真机上最常见的一类故障：
    // AVPlayer 的 rate 还是 1、时间轴照样推进，但缓冲早空了（CDN 签名过期、断流），
    // 或者音频会话被系统回收，耳朵里就是死的。光看 isPlaying 完全发现不了，
    // 所以这里用 timeControlStatus 当体征，超时就自己救一次。
    private var stallSeconds: Double = 0
    private var healAttempts = 0
    private var lastHealAt = Date.distantPast
    /// 自愈 / 重连后要给这首歌续上的秒数（跟 pendingSeek 分开，避免和冷启动续播打架）
    private var healResumeTime: Double = 0
    private var healResumeSongID: String?

    private var stateURL: URL {
        AppPaths.documentsDir.appendingPathComponent("player-state.json")
    }

    private init() {
        configureAudioSession()
        setupAudioNotifications()
        setupRemoteCommands()
        setupObservers()
        restoreState()
        bridgeNowPlaying()
    }

    private func bridgeNowPlaying() {
        $currentSong
            .map { $0?.id }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] id in
                NowPlayingState.shared.update(songID: id, playing: PlayerEngine.shared.isPlaying)
                // 切歌后锁屏那两颗的亮灭要跟着换
                self?.syncFeedbackState()
            }
            .store(in: &nowPlayingBridge)

        $isPlaying
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { playing in
                NowPlayingState.shared.update(songID: PlayerEngine.shared.currentSong?.id, playing: playing)
            }
            .store(in: &nowPlayingBridge)
    }

    // MARK: - 准备

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
    }

    /// 来电、闹钟、其他 App 抢音频，以及拔耳机——这些不处理的话，
    /// 用户接完电话回来就得手动点一下播放，耳机一拔还会突然外放。
    private func setupAudioNotifications() {
        let nc = NotificationCenter.default

        nc.addObserver(forName: AVAudioSession.interruptionNotification,
                       object: nil, queue: .main) { [weak self] note in
            guard let self,
                  let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }

            switch type {
            case .began:
                // 被打断的瞬间先记下来当时在不在播，中断结束后才好决定要不要自己恢复
                self.resumeAfterInterruption = self.isPlaying
                if self.isPlaying { self.pause() }
                Diagnostics.log("中断", "音频被打断 wasPlaying=\(self.resumeAfterInterruption)")

            case .ended:
                let optRaw = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0
                let shouldResume = AVAudioSession.InterruptionOptions(rawValue: optRaw).contains(.shouldResume)
                // 被中断后 session 常常是 inactive，不重新激活就直接没声
                try? AVAudioSession.sharedInstance().setActive(true)
                if shouldResume && self.resumeAfterInterruption {
                    self.resume()
                    Diagnostics.ok("中断", "中断结束，已接着播")
                } else {
                    Diagnostics.log("中断", "中断结束，保持暂停 shouldResume=\(shouldResume)")
                }
                self.resumeAfterInterruption = false

            @unknown default:
                break
            }
        }

        nc.addObserver(forName: AVAudioSession.routeChangeNotification,
                       object: nil, queue: .main) { [weak self] note in
            guard let self,
                  let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return }

            switch reason {
            case .oldDeviceUnavailable:
                // 拔耳机：Apple 建议暂停，避免突然从喇叭外放
                if self.isPlaying {
                    self.pause()
                    Diagnostics.log("中断", "耳机已拔出，暂停")
                }
            case .newDeviceAvailable:
                // 插上耳机 / 连上蓝牙后会话可能还是失效状态，重新激活一次
                try? AVAudioSession.sharedInstance().setActive(true)
                Diagnostics.log("中断", "接入了新的音频设备")
            default:
                break
            }
        }

        // 系统把音频服务整个回收重建（后台待久了、内存吃紧时会发生）：
        // 此时所有音频对象都失效，表现就是「还在走时间、但一点声都没有」。
        nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification,
                       object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            Diagnostics.error("播放", "音频服务被系统重置，重建会话")
            self.configureAudioSession()
            self.stallSeconds = 0
            self.healAttempts = 0
            self.lastHealAt = .distantPast
            if self.isPlaying || self.player.currentItem != nil {
                self.healSilentPlayback()
            }
        }
    }

    /// 唯一改进度的入口：既更新内部值，也广播给进度条 / 歌词
    private func setTime(_ value: Double) {
        currentTime = value
        // 屏幕黑着就没人看进度，每秒（现在是每半秒）广播给所有订阅者纯属白耗电。
        // 亮屏时由 didBecomeActive 补一次同步，进度不会停在旧数字上。
        guard UIApplication.shared.applicationState == .active else { return }
        PlaybackProgress.shared.update(value)
    }

    private func setupObservers() {
        // 0.5 秒够用了：歌词按行走，进度条几百毫秒动一格肉眼看不出，
        // 但主线程唤醒次数直接少一半——锁屏听一下午的差别就在这儿。
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self else { return }
            self.setTime(CMTimeGetSeconds(time))
            if let item = self.player.currentItem {
                let total = CMTimeGetSeconds(item.duration)
                if total.isFinite, total > 0, self.duration == 0 {
                    self.duration = total
                    // 拿到真实时长后跟元数据对一下：差 30 秒以上基本不是同一首歌。
                    // 正常版本差异（专辑版 / 单曲版 / 前奏长短）都在十几秒以内。
                    // 这一道拦不住「伴奏和正片时长一样」那种（那种只能靠标题词表和跨源校验），
                    // 但能拦住「源干脆给错了整首歌」——那是最刺耳的一种错版。
                    if let song = self.currentSong, song.duration > 30,
                       abs(total - song.duration) > 30,
                       self.lastMismatchSongID != song.id {
                        self.lastMismatchSongID = song.id
                        Diagnostics.error("对版", "\(song.title) 实际 \(Int(total))s / 元数据 \(Int(song.duration))s → 判为错歌，跳下一首")
                        self.next()
                        return
                    }
                }
            }
            // 每 20 秒把进度落一次盘，不跟着 0.25 秒的节奏写
            self.progressTick += 1
            // 每秒把播放进度同步给锁屏 / 控制中心，否则那边进度条是死的
            if self.progressTick % 4 == 0 { self.syncElapsed() }
            if self.progressTick >= 80 {
                self.progressTick = 0
                if self.isPlaying { self.saveStateNow() }
            }

            // 体检：每 0.25 秒看一次「到底还在不在出声」
            self.checkPlaybackHealth(time)

            // 电台提前备货：队列只剩两三首就先去搜，别等放完最后一首才动。
            // 以前是放到队尾才续，而续歌要打两个平台好几次搜索——那几秒是实打实的静音，
            // 「听歌听得难受」有一份就在这儿。提前在后台备好，用户是听不出来的。
            // 60 秒冷却：预取失败时不能每 0.5 秒重打一遍，那等于自己把自己限流
            if self.isStationOn, !self.isRadioLoading, !self.queue.isEmpty,
               Date().timeIntervalSince(self.lastPrefetchAt) > 60,
               let index = self.queue.firstIndex(where: { $0.id == self.currentSong?.id }),
               self.queue.count - index - 1 <= 2 {
                self.lastPrefetchAt = Date()
                self.continueRadio(prefetch: true)
            }

            // 听够了就把这一首存下来（存过一次 pendingCache 就清空）
            if let pending = self.pendingCache,
               self.currentSong?.id == pending.songID,
               self.currentTime >= pending.need,
               self.duration > 0 || self.currentTime >= 45 {
                self.pendingCache = nil
                PlayCache.shared.store(songID: pending.songID,
                                       remoteURL: pending.url,
                                       duration: pending.duration,
                                       lossless: self.effectiveQuality == "flac")
            }
        }

        NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.handleItemEnded()
            }
            .store(in: &cancellables)

        // 切歌、队列变化都排一次延迟保存
        $currentSong
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.scheduleSave() }
            .store(in: &cancellables)

        $queue
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.scheduleSave() }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshNowPlaying()
                self?.saveStateNow()
            }
            .store(in: &cancellables)

        // 熄屏期间 UI 是不刷的，回到前台立刻补一次，进度条别停在锁屏前的数字上
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                PlaybackProgress.shared.update(self.currentTime)
            }
            .store(in: &cancellables)
    }

    // MARK: - 无声自愈

    /// 跟着进度回调体检一次：「声称在播」和「实际在出声」是不是同一回事。
    /// 只判断不改状态，真出问题交给 healSilentPlayback。
    private func checkPlaybackHealth(_ time: CMTime) {
        guard isPlaying, let item = player.currentItem else {
            stallSeconds = 0
            return
        }

        let end = CMTimeGetSeconds(item.duration)
        let now = CMTimeGetSeconds(time)

        // ① 停在末尾却没触发结束回调（在线歌时长不准时很常见）→ 手动收尾，
        //   否则就是「时间卡在最后、下一首永远不来」。
        if end.isFinite, end > 1, now >= end - 0.6,
           player.timeControlStatus == .paused,
           Date().timeIntervalSince(lastHealAt) > 1 {
            Diagnostics.log("播放", "停在末尾未回调，手动结束 @\(Int(now))/\(Int(end))s")
            handleItemEnded()
            return
        }

        // ② 等数据 / 缓冲空 / item 出错：时间轴可能还在走，耳朵里却是空的
        let starvation = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
            || (item.isPlaybackBufferEmpty && !item.isPlaybackLikelyToKeepUp)
            || item.status == .failed

        if starvation {
            stallSeconds += 0.25
            if stallSeconds >= 5 { healSilentPlayback() }
        } else {
            // 真出声了：这就是「点歌到出声」的终点。
            // 内部自己判「详细诊断开没开、有没有待记的点播」，没开就是空转，不写盘
            DiagnosticsPerf.shared.markFirstSound()
            // 恢复了就往回退，别让偶发的一两帧慢缓冲攒成误判
            stallSeconds = max(0, stallSeconds - 0.5)
            // 连续健康 45 秒，之前的自愈记录可以作废了
            if healAttempts > 0, Date().timeIntervalSince(lastHealAt) > 45 { healAttempts = 0 }
        }
    }

    /// 真机上「播着没声、进度还在走」九成是两件事：
    /// 1) 地址是带签名的临时链，过期后 CDN 只给前面一段数据；
    /// 2) 音频会话被系统回收（后台待久了、别的 App 抢过）。
    /// 处理：先重激活会话，再重走链路拿新地址、从断点续上；
    /// 同一首连着两次都救不回来就明说断了，让用户点一下重试，而不是继续假播。
    private func healSilentPlayback() {
        guard let song = currentSong else { return }
        guard Date().timeIntervalSince(lastHealAt) > 6 else { return }
        lastHealAt = Date()
        stallSeconds = 0

        let at = max(0, CMTimeGetSeconds(player.currentTime()))
        Diagnostics.error("播放", "体检判定无声 第\(healAttempts + 1)次 @\(Int(at))s 源=\(song.sourceKey ?? "-")")

        // 会话先救一次：不花网络，成功概率不低
        do {
            try AVAudioSession.sharedInstance().setActive(true, options: [])
        } catch {
            Diagnostics.error("播放", "会话激活失败 \(error.localizedDescription)")
        }

        guard healAttempts < 2 else {
            healAttempts = 0
            pause()
            errorMessage = "这首歌断流了，点一下重试"
            return
        }
        healAttempts += 1

        // 关键：必须先把这首歌缓存的直链抹掉。
        // 否则 play() 会认为「已经有地址」，直接拿那条过期链再放一遍，
        // 一次网络都不发，等于白救。队列里那份也要一起清。
        var fresh = song
        fresh.remoteURL = nil
        var songs = queue
        if let idx = songs.firstIndex(where: { $0.id == song.id }) {
            songs[idx].remoteURL = nil
        }

        // 边播边存下来的那份也一并删掉：真机上「播着没声」有一半是本地文件本身坏了
        // （下到一半断电、CDN 给了个残缺文件），留着只会让自愈拿到同一个坏文件。
        PlayCache.shared.remove(songID: song.id)

        healResumeSongID = song.id
        healResumeTime = at
        player.replaceCurrentItem(with: nil)
        play(fresh, queue: songs.isEmpty ? nil : songs, origin: playOrigin)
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

        // 锁屏 / 控制中心的反馈位。
        // 图形由 iOS 决定，App 里才能完全自定义，所以这一格实际干什么是我们说了算：
        // 两颗都指「不喜欢」——按下去直接跳下一首并记住这首别再推。
        // 点赞只在 App 内给（喜欢的会一直听完，不用点）。
        center.likeCommand.addTarget { [weak self] _ -> MPRemoteCommandHandlerStatus in
            guard let self else { return .commandFailed }
            Task { @MainActor in self.fmDislikeCurrent() }
            return .success
        }

        center.dislikeCommand.addTarget { [weak self] _ -> MPRemoteCommandHandlerStatus in
            guard let self else { return .commandFailed }
            Task { @MainActor in self.fmDislikeCurrent() }
            return .success
        }

        refreshFeedbackAvailability()
    }

    /// 锁屏那一个反馈位挂在 like 上，但按下等于「不喜欢」。
    ///
    /// 0.86.2 只 enable dislike，实机结果是整格不画（锁屏上什么都不剩），
    /// 因为这条「正在播放」只给一个反馈位，而且那一格是跟着 like 画的。
    /// 所以这里是 like 露面（系统画的那颗星）、handler 走踩：一按就跳歌、永不再推。
    /// 点赞仍然只在 App 内，锁屏不提供——两颗都不代表「赞」时才不会误导。
    private func refreshFeedbackAvailability() {
        let center = MPRemoteCommandCenter.shared()
        center.likeCommand.isEnabled = true
        center.likeCommand.localizedTitle = "不喜欢"
        center.dislikeCommand.isEnabled = false
        syncFeedbackState()
    }

    /// 把当前这首的赞/踩状态同步给锁屏
    private func syncFeedbackState() {
        guard let song = currentSong else { return }
        let center = MPRemoteCommandCenter.shared()
        // 这颗星按下去是「不喜欢」，点亮它会让人以为已经点过赞，所以恒不亮
        center.likeCommand.isActive = false
        center.dislikeCommand.isActive = FMStore.shared.isDisliked(song.id)
    }

    // MARK: - 队列编辑

    func moveQueue(from source: IndexSet, to destination: Int) {
        queue.move(fromOffsets: source, toOffset: destination)
        scheduleSave()
    }

    /// 长按拖排序用：把 `id` 这首挪到 `targetID` 前面。
    ///
    /// 不用系统的编辑态（红色减号 + 三横线），那套是「无间隙行」的样式，
    /// 压在这排带 6pt 空隙的圆角玻璃卡上会显得很脏。拖动走 onDrag/onDrop，
    /// 每次划过一行就实时重排一次，手感跟手。
    func moveQueue(id: String, before targetID: String) {
        guard id != targetID,
              let from = queue.firstIndex(where: { $0.id == id }),
              let to = queue.firstIndex(where: { $0.id == targetID }) else { return }
        let item = queue.remove(at: from)
        // 取出来之后，排在后面那几首的下标都往前挪了一位
        let insertAt = from < to ? to - 1 : to
        guard insertAt >= 0, insertAt <= queue.count else { return }
        queue.insert(item, at: insertAt)
        scheduleSave()
    }

    func removeQueue(atOffsets offsets: IndexSet) {
        for index in offsets.sorted(by: >) where index < queue.count {
            if queue[index].id != currentSong?.id {
                queue.remove(at: index)
            }
        }
        scheduleSave()
    }

    /// 插到当前曲目后面，实现「下一首播放」
    func playNext(_ song: Song) {
        guard song.id != currentSong?.id else { return }
        // 队列里已经有同一条录音（可能是别的平台的同一首）→ 把它挪过来，不再插第二条
        if let same = queue.first(where: { $0.id != currentSong?.id && isSameRecording($0, song) }) {
            queue.removeAll { $0.id == same.id }
            let anchor = queue.firstIndex(where: { $0.id == currentSong?.id }) ?? -1
            queue.insert(same, at: min(anchor + 1, queue.count))
            scheduleSave()
            return
        }
        // 队列里没有这首 → 直接插到下一首（旧逻辑在这里是静默 return，点了没反应）
        insertNext(song)
    }

    func removeFromQueue(_ song: Song) {
        guard song.id != currentSong?.id else { return }
        queue.removeAll { $0.id == song.id }
        scheduleSave()
    }

    /// 下载被删掉后清场：队列里这些歌摘掉，当前这首正在播就跳到下一首。
    /// 不跳的话下一首切过来会去点一个已经没有文件的地址
    func forgetSongs(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        let currentGone = currentSong.map { ids.contains($0.id) } ?? false
        queue.removeAll { ids.contains($0.id) && $0.id != currentSong?.id }
        if currentGone {
            next()
        } else {
            scheduleSave()
        }
    }

    /// 批量塞进队列尾部（搜索结果「加入队列」用），已在队列里的跳过
    /// 插到当前这首后面：下一首就放它，队列其它歌顺延
    func insertNext(_ song: Song) {
        // 同曲（跨源的同一首 / 带版本后缀的同一条）先清掉，否则队列里会出现两个版本，
        // 一会儿播 QQ 的一会儿播酷我的，听起来就是「怎么又放了一遍」
        queue.removeAll { $0.id != currentSong?.id && isSameRecording($0, song) }
        queue.removeAll { $0.id == song.id }
        if let current = currentSong,
           let index = queue.firstIndex(where: { $0.id == current.id }) {
            queue.insert(song, at: min(index + 1, queue.count))
        } else {
            queue.insert(song, at: 0)
        }
        Diagnostics.log("队列", "《\(song.title)》插到下一首，共 \(queue.count) 首")
    }

    func appendToQueue(_ songs: [Song]) {
        guard !songs.isEmpty else { return }
        var added = 0
        for song in songs {
            // 跨源同一首也算重复：同一首歌在网易云和 QQ 各有各的 ID，只比 ID 拦不住
            if queue.contains(where: { isSameRecording($0, song) }) { continue }
            queue.append(song)
            added += 1
        }
        if added > 0 { scheduleSave() }
    }

    // MARK: - 同曲判定（跨源去重）

    /// 判断两首歌是不是「同一条录音」。
    ///
    /// 只比 `song.id` 不够：同一首歌在网易云、QQ、酷我各有各的 ID，
    /// 歌名还会带 `(Single Version)`、`(Live)`、`- Remastered`、`（好运魔法）` 这类后缀。
    /// 老板 2026-12-25 说「电台听着总感觉在重复，有时候歌名又不一样」，就是这里漏的。
    ///
    /// 判据三条：歌名主体相同 + 歌手能对上 + 时长差不超过 6 秒。
    /// 时长是最后一道闸：《晴天》4:29 和《晴天 (Live)》4:52 会被判成两条，各留一份。
    func isSameRecording(_ a: Song, _ b: Song) -> Bool {
        if a.id == b.id { return true }

        let ta = Self.titleCore(a.title)
        let tb = Self.titleCore(b.title)
        guard !ta.isEmpty, ta == tb else { return false }

        let aa = Self.artistCore(a.artist)
        let ab = Self.artistCore(b.artist)
        if !aa.isEmpty, !ab.isEmpty, aa != ab {
            // 一边是「周杰伦」另一边是「周杰伦/费玉清」这种多歌手写法，算同一批人
            guard aa.contains(ab) || ab.contains(aa) else { return false }
        }

        if a.duration > 0, b.duration > 0, abs(a.duration - b.duration) > 6 { return false }
        return true
    }

    /// 歌名「主体」：砍掉括号内容、feat. 之后、常见版本后缀，只留字母数字汉字，转小写
    static func titleCore(_ raw: String) -> String {
        var s = raw
        s = s.replacingOccurrences(of: #"[\(（\[【].*?[\)）\]】]"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\b(feat|ft)\.?\s.*$"#, with: " ", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(
            of: #"\s*[-–—]\s*(single|album|original)?\s*(version|mix|edit|remaster(ed)?|live|demo|acoustic|explicit)\s*$"#,
            with: " ", options: [.regularExpression, .caseInsensitive]
        )
        s = s.replacingOccurrences(of: #"[^\p{L}\p{N}]"#, with: "", options: .regularExpression)
        return s.lowercased()
    }

    static func artistCore(_ raw: String) -> String {
        var s = raw
        s = s.replacingOccurrences(of: #"[\(（\[【].*?[\)）\]】]"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[^\p{L}\p{N}]"#, with: "", options: .regularExpression)
        return s.lowercased()
    }

    /// 自动换源重试：把过期/失效的直链清掉，重新走一遍三级链路
    func retryCurrent() {
        guard let song = currentSong else { return }
        var fresh = song
        if fresh.localFile == nil { fresh.remoteURL = nil }
        Diagnostics.log("播放", "手动换源重试《\(song.title)》")
        play(fresh, origin: playOrigin)
    }

    // MARK: - 播放状态恢复

    /// 队列/当前曲变化后排一次延迟保存，避免连续切歌时反复写盘
    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.saveStateNow()
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    private func saveStateNow() {
        var trimmed = queue
        for i in trimmed.indices {
            // 在线歌的直链是带签名的，几小时后一定失效。
            // 存下来只会让下次启动拿死链去播，所以只保留本地文件歌的地址。
            if trimmed[i].localFile == nil { trimmed[i].remoteURL = nil }
        }
        let state = SavedState(queue: trimmed,
                              currentID: currentSong?.id,
                              position: currentTime,
                              isShuffle: isShuffle,
                              repeatMode: repeatMode.rawValue)
        do {
            let data = try JSONEncoder().encode(state)
            try data.write(to: stateURL, options: .atomic)
        } catch {
            Diagnostics.error("播放", "保存播放状态失败 \(error.localizedDescription)")
        }
    }

    /// 启动时把上次的队列和曲目摆回界面（不出声，等用户自己点播放）
    private func restoreState() {
        guard let data = try? Data(contentsOf: stateURL),
              let state = try? JSONDecoder().decode(SavedState.self, from: data),
              !state.queue.isEmpty else { return }

        queue = state.queue
        isShuffle = state.isShuffle
        // 上次退出时开着台，这次冷启动也不能算「还在台里」：
        // 恢复出来的是上次那份队列，来源一律按自己的歌单算，
        // 否则放一首歌就又被标成「FM 推的」、队尾还会接着推。
        let restoredMode = RepeatMode(rawValue: state.repeatMode) ?? .all
        repeatMode = restoredMode == .radio ? .all : restoredMode
        playOrigin = .playlist

        if let id = state.currentID,
           let song = state.queue.first(where: { $0.id == id }) {
            currentSong = song
            setTime(state.position)
            pendingSongID = id
            pendingSeek = state.position
            Diagnostics.log("启动", "恢复《\(song.title)》进度 \(Int(state.position)) 秒")
        }
    }

    // MARK: - 播放控制

    /// 播放指定歌曲；传入 songs 时会把它设为当前播放队列
    /// 没有直链的在线歌会先向音源脚本要地址，拿到再播
    ///
    /// `origin` 决定这次算「在台里」还是「在自己歌单里」：默认是歌单，
    /// 只有电台自己的起播（开台、队尾续歌）才传 `.station`。
    /// 换了来源会把循环模式从电台拉回列表，不然队尾还会接着推。
    func play(_ song: Song, queue songs: [Song]? = nil, origin: PlayOrigin = .playlist) {
        // 从这里开始掐表，等到真的出声时算「点歌到出声」用了多久（详细诊断开着才记）
        DiagnosticsPerf.shared.markPlayRequested()
        // 换了别的歌，上一首攒的自愈记录不该带过来
        if currentSong?.id != song.id {
            healAttempts = 0
            stallSeconds = 0
        }
        if origin != playOrigin {
            playOrigin = origin
            if origin != .station, repeatMode == .radio, !userPickedRadio {
                repeatMode = stashedRepeatMode
            }
        }
        if let songs, !songs.isEmpty {
            self.queue = songs
        }
        if queue.isEmpty {
            queue = [song]
        }

        resolvedVia = nil
        pendingServedBy = nil
        gdRaceActive = false
        if let playable = song.playableURL(in: LibraryStore.shared.musicDir) {
            // 标签要跟着「这一份声音从哪来」走，不能空着让上一首的名字留在这儿
            if playable.isFileURL {
                // 拿路径后比对，别只看 localFile 有没有值：文件被删掉时会落到缓存那份上
                let downloaded = song.localFile.map { playable.path.hasSuffix($0) } ?? false
                resolvedVia = downloaded ? "本地文件" : "本地缓存"
            } else {
                // 队列里存着上一轮解析好的直链：按真实域名报来源，不编是谁给的
                resolvedVia = SourceAttribution.label(url: playable.absoluteString, servedBy: nil)
            }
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
        resolvedVia = nil

        Diagnostics.log("播放", "点歌《\(song.title)》/ \(song.artist)  源=\(sourceKey)  rid=\(song.songmid ?? "-")  音质=\(effectiveQuality)")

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
                self.errorMessage = Self.friendlyFailure(reason)
                Diagnostics.error("播放", "三级全失败：\(reason)")
                return
            }
            Diagnostics.ok("播放", "拿到地址 \(url.prefix(72))")
            // 标签只认现实：域名是谁的、脚本是谁给的，不再按「请求了哪个平台」编
            self.resolvedVia = SourceAttribution.label(url: url,
                                                       servedBy: self.pendingServedBy
                                                       ?? SourceEngine.shared.lastServedBy)
            var resolved = song
            resolved.remoteURL = url
            self.replaceInQueue(resolved)
            self.startPlayback(resolved)
            self.loadLyricIfNeeded(resolved)
        }

        // 网易云的歌先用 GD 音乐台的正版源（320k / 无损），拿不到再落回脚本链路。
        // 别的平台不从它开局：那等于先播一首同名的再让用户发现串台。
        if sourceKey == "wy" {
            resolveStepGd(song, sourceKey: sourceKey, done: finish)
        } else {
            // 原平台链路与 GD 音乐台同时发，谁先交出验得过的地址就用谁
            resolveStepRace(song, sourceKey: sourceKey, done: finish)
        }
    }

    /// 只取地址、不播放。下载必须跟播放走同一条链路，否则会出现
    /// 「能在线听、点了下载却失败」——下载器以前只问音源脚本，没有酷我兜底、
    /// 也不会换网易云 ID，QQ 这种要靠借壳的源一失败就废。
    func resolveDownloadURL(for song: Song, completion: @escaping (String?, String?) -> Void) {
        let sourceKey = song.sourceKey ?? "wy"
        Diagnostics.log("下载", "取地址 \(song.title) / \(song.artist) source=\(sourceKey)")
        resolveStep0(song, sourceKey: sourceKey, done: completion)
    }

    /// 第 -1 级（只给网易云）：GD 音乐台。
    ///
    /// 在这之前，我们的网易云其实是绕的：脚本只给 `song/media/outer/url` 那条外链，
    /// 那是 128k，会员歌直接 404，然后再去酷我借一首同名的。音质和「是不是原唱」
    /// 两头都不占。GD 音乐台给的是真 320k（`br=999` 是 1624kbps 的 FLAC），
    /// 而且响应直接带 `size`，占位音在发请求前就能判掉。
    ///
    /// 它一挂、或被限流、或这首歌它没有，就原样落回脚本链路，不额外拖时间。
    private func resolveStepGd(_ song: Song,
                               sourceKey: String,
                               done: @escaping (String?, String?) -> Void) {
        guard GdStudioService.shared.isReady,
              let mid = song.songmid, !mid.isEmpty,
              mid.allSatisfy({ $0.isNumber }) else {
            // 关着 / 冷却中 / 这条 ID 不是网易云的纯数字 id：直接按老顺序走
            resolveWyScriptThenGiveUp(song, done: done)
            return
        }

        let wantFLAC = effectiveQuality == "flac"
        Diagnostics.log("GD级", "网易云 id=\(mid)《\(song.title)》要 \(wantFLAC ? "无损" : "320k")")

        var delivered = false

        // 1.8 秒还没回来，就先按老链路出声（128k），GD 到了再原地换成 320k。
        // 日志里最慢那次 4.3 秒，用户就一直等——等不如先响。
        let deadline = DispatchWorkItem { [weak self] in
            guard let self, !delivered else { return }
            delivered = true
            // 老链路里还有一手「再问 GD」，这边已经问过了，别再打一遍
            self.gdRaceActive = true
            Diagnostics.log("GD级", "1.8 秒没回来，先按老链路出声，GD 到了再换")
            self.resolveWyScriptThenGiveUp(song, done: done)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: deadline)

        GdStudioService.shared.stream(neteaseID: mid, preferFLAC: wantFLAC) { [weak self] stream, failure in
            guard let self else { return }
            guard let stream else {
                deadline.cancel()
                guard !delivered else { return }
                delivered = true
                self.gdRaceActive = false
                Diagnostics.log("GD级", "没成（\(failure?.rawValue ?? "-")），退网易云脚本")
                self.resolveWyScriptThenGiveUp(song, done: done)
                return
            }
            self.probe(stream.url, seconds: song.duration, knownSize: stream.size) { ok in
                guard ok else {
                    deadline.cancel()
                    guard !delivered else { return }
                    delivered = true
                    self.gdRaceActive = false
                    Diagnostics.error("GD级", "地址验不过（可能就是占位音），退网易云脚本")
                    self.resolveWyScriptThenGiveUp(song, done: done)
                    return
                }
                Diagnostics.ok("GD级", "命中 \(stream.br)kbps / \(stream.size) 字节")
                self.gdRaceActive = false
                if delivered {
                    // 已经先响了，正版晚到就地换掉
                    self.hotSwapToGd(stream.url, songID: song.id, br: stream.br)
                } else {
                    delivered = true
                    self.pendingServedBy = "GD音乐台"
                    done(stream.url, nil)
                }
            }
        }
    }

    /// 并行竞速：原平台那条老链与 GD 音乐台同时发，谁先交出「验得过」的地址就用谁。
    ///
    /// 快不是重点 —— 原平台手里有现成 ID，通常还是它先回。重点是**它走不通的时候**：
    /// 以前要等原源 4.5 秒并行抢、9 秒超时，再一路降级到换 ID，用户盯着转圈十几秒；
    /// 现在 GD 那一路两三秒就把正版 320k 取回来了，直接开声。
    ///
    /// GD 这一路必须「歌名 + 歌手」都对上才认：宁可不播，也不给你换一个人唱。
    private func resolveStepRace(_ song: Song,
                                 sourceKey: String,
                                 done: @escaping (String?, String?) -> Void) {
        let gdOn = GdStudioService.shared.isReady
        gdRaceActive = gdOn

        var winner = false
        var finished = 0
        var firstError: String?
        let total = gdOn ? 2 : 1

        let settle: (String?, String?) -> Void = { url, error in
            if let url, !url.isEmpty {
                guard !winner else { return }
                winner = true
                self.gdRaceActive = false
                done(url, nil)
                return
            }
            if firstError == nil { firstError = error }
            finished += 1
            if !winner, finished >= total {
                self.gdRaceActive = false
                done(nil, firstError ?? "几个源都没给出来")
            }
        }

        // A 路：原平台完整老链（内部自己会在各档之间降级，这一步是原样的）
        resolveStep0(song, sourceKey: sourceKey, done: settle)

        guard gdOn else { return }

        // B 路：GD 音乐台换网易云
        GdStudioService.shared.resolveBySong(title: song.title, artist: song.artist,
                                             preferFLAC: effectiveQuality == "flac") {
            [weak self] stream, _, failure in
            guard let self else { return }
            guard let stream else {
                Diagnostics.log("竞速", "GD 没成（\(failure?.rawValue ?? "-")）")
                settle(nil, failure?.rawValue)
                return
            }
            self.probe(stream.url, seconds: song.duration, knownSize: stream.size) { ok in
                guard ok else {
                    settle(nil, "GD 给的地址验不过")
                    return
                }
                if !winner {
                    self.pendingServedBy = "GD音乐台"
                    Diagnostics.ok("竞速", "GD 先到《\(song.title)》\(stream.br)kbps / \(stream.size) 字节")
                    settle(stream.url, nil)
                    return
                }
                // 竞速输了，但正版到底还是拿到了。QQ 那些歌「原源直出」给的是酷我借壳的地址，
                // 此时用户已经在听借来的那份 —— 原位换过去，比整首听盗版强。
                Diagnostics.log("竞速", "GD 晚到《\(song.title)》\(stream.br)kbps，尝试热切")
                self.hotSwapToGd(stream.url, songID: song.id, br: stream.br)
            }
        }
    }

    /// 网易云的退路：先让 wy 脚本自己出地址，出不来就认输。
    ///
    /// 2026-12-25 改：以前这里还有一手「转酷我借壳」——按歌名去酷我找同名歌顶上。
    /// 老板把酷我整家砍了，这手也没了。而且这手本身就是错版的主要来源：
    /// 按名借来的常常是伴奏、DJ 版、别人的翻唱，「有声音但是错的」比「没声音」更糟。
    /// GD 音乐台那一路在竞速时已经跑过，这里不再重复撞一遍。
    private func resolveWyScriptThenGiveUp(_ song: Song,
                                           done: @escaping (String?, String?) -> Void) {
        resolveStep3(song, sourceKey: "wy") { url, error in
            if let url, !url.isEmpty {
                done(url, nil)
                return
            }
            Diagnostics.log("第3级", "网易云脚本也没成（\(error ?? "-")），这条链路到此为止")
            done(nil, error ?? "网易云的几个源都没给出来")
        }
    }

    /// 第 0 级：先问原平台自己。
    /// tx / kg / mg / qs 这些源以前一律去酷我、网易云「借」一首同名的再播，
    /// 经常借到翻唱、Live 或者 48k 的码率 —— 这就是 QQ 音乐「听着像盗版」的原因。
    /// 现在先让原平台的音源脚本直出，拿不到（或者只给 .mgg/.mflac 加密档）再降级。
    private func resolveStep0(_ song: Song,
                              sourceKey: String,
                              done: @escaping (String?, String?) -> Void) {
        guard sourceKey != "kw", sourceKey != "wy",
              let mid = song.songmid, !mid.isEmpty,
              !SourceEngine.shared.capabilities(for: sourceKey).isEmpty else {
            resolveStep1(song, sourceKey: sourceKey, done: done)
            return
        }

        Diagnostics.log("第0级", "\(sourceKey) 原源直出 mid=\(mid)")

        var settled = false
        // 只认第一个结果：原源、并行的酷我、兜底的酷我链路三方抢，谁先到用谁
        func settle(_ url: String?, _ error: String?) {
            guard !settled else { return }
            settled = true
            done(url, error)
        }

        // 原源脚本内部要轮询好几个后端，实测首解 0.6~3 秒；慢过 3 秒说明今天这条路不顺，
        // 别让用户盯着转圈 —— 同时让酷我按歌名去抢，原源的更准，它先到就还是它赢
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, !settled else { return }
            Diagnostics.log("第0级", "3 秒没出声，酷我并行开抢")
            self.resolveStep2(song, sourceKey: sourceKey) { url, error in
                if let url, !url.isEmpty {
                    settle(url, nil)
                } else {
                    Diagnostics.log("第0级", "酷我并行也没成（\(error ?? "-")），继续等原源")
                }
            }
        }

        // 总兜底：9 秒还一点动静都没有，直接交给酷我链路（原源回来了也不会再覆盖）
        DispatchQueue.main.asyncAfter(deadline: .now() + 9) { [weak self] in
            guard let self, !settled else { return }
            Diagnostics.log("第0级", "原源 9 秒无回应，走酷我链路")
            self.resolveStep1(song, sourceKey: sourceKey, done: settle)
        }

        resolveStep3(song, sourceKey: sourceKey) { [weak self] url, error in
            guard let self else { return }
            if let url, !url.isEmpty {
                settle(url, nil)
            } else {
                guard !settled else { return }
                Diagnostics.log("第0级", "\(sourceKey) 直出失败（\(error ?? "-")），转酷我")
                self.resolveStep1(song, sourceKey: sourceKey, done: settle)
            }
        }
    }

    /// 漫游该去哪个平台找他同口味的歌 —— 跟着当前这首歌走
    /// 电台续歌去哪个平台搜。
    /// 2026-12-25 起一律用网易云：曲库最全、正版直链最稳，脚本链也是最完整的那条。
    /// 以前跟着当前歌的平台走，一首 QQ 歌会把后面整轮都拖进 QQ 那条又慢又缺地址的链路里，
    /// 老板的要求是「网易云的权重拔到最高」。
    private var radioSearchPlatform: MusicSearchService.Platform {
        .netease
    }

    /// 这一台里已经推过的歌（歌名主体 + 歌手），推过就不再推。
    /// 队列会被裁（只留 10 首已播），光靠队列 + 最近 40 首去重，
    /// 更早推过的歌会被「忘掉」再推回来——这是「翻来覆去就那几首」的正主。
    ///
    /// 2026-12-25 补：这份账以前只在内存里，一开台就清空，退出电台再进来
    /// 又是同一批歌从头推一遍——「每次一放进去就是那首《面试》」有一半是这么来的。
    /// 现在落盘，最近 240 条一直记着，跨开台也躲得开。
    private var stationSeen: Set<String> = []
    private static let stationSeenKey = "trla.fm.stationSeen"
    private static let stationSeenMax = 240

    private static func loadStationSeen() -> Set<String> {
        let list = UserDefaults.standard.stringArray(forKey: stationSeenKey) ?? []
        // 只带最近 120 条进新的一台。全带上（240）会把种子歌手那点候选挡光，
        // 最后变成「没找到新歌」——宁可少记一点，也不能让人晾在静音里
        return Set(list.prefix(120))
    }

    /// 把刚推的一批并进「这台推过」的账。
    ///
    /// 只传新推的那批，老的从盘上读回来合并——以前调用点是
    /// `saveStationSeen(picks + Array(stationSeen))`，挂一天下来这个数组涨到几千条，
    /// 每续一批都要整份写一遍盘。
    private func saveStationSeen(_ keys: [String]) {
        let old = UserDefaults.standard.stringArray(forKey: Self.stationSeenKey) ?? []
        var seen = Set<String>()
        var list: [String] = []
        // 新的在前，老的在后；超上限丢尾部（= 最久以前推的）
        for key in keys + old where seen.insert(key).inserted {
            list.append(key)
        }
        if list.count > Self.stationSeenMax {
            list = Array(list.prefix(Self.stationSeenMax))
        }
        UserDefaults.standard.set(list, forKey: Self.stationSeenKey)

        // 内存里的这份也跟着截断。只写盘不截断的话，听一整天之后
        // 手上这几千条账会把种子歌手那点候选全挡死，最后变成「没找到新歌」然后停住
        if stationSeen.count > Self.stationSeenMax {
            stationSeen = Set(list)
        }
    }

    private func stationKey(_ song: Song) -> String {
        // 歌手这一半要走 artistCore，不能只 lowercase：
        // 同一首在两家平台上的歌手写法常不一样（「周杰伦」/「周杰伦 / 杨瑞代」），
        // 只 lowercase 的话这两条算两首歌，「不要重复推」就在跨平台这一层漏掉了
        Self.titleCore(song.title) + "|" + Self.artistCore(song.artist)
    }

    /// 把音源那一长串技术原因翻成一句人话。    /// 四级链全挂时原始错误是「给的是加密档… / 酷我签名URL已过期(CDN 410) / 无法获取歌曲ID」拼起来的，
    /// 直接甩给用户只会让人以为 App 坏了，所以这里按最常见的几种收口。
    static func friendlyFailure(_ raw: String) -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return "这首没取到播放地址，换一首或换个平台试试" }
        if text.contains("加密档") || text.contains(".mgg") || text.contains(".mflac") {
            return "音源只给了 QQ 的加密格式（.mgg/.mflac），App 播不了。\n换一首，或去「音源管理」换个源再试"
        }
        if text.contains("410") || text.contains("已过期") || text.contains("签名") {
            return "音源的地址过期了，重试一次一般就好"
        }
        if text.contains("无法获取歌曲ID") || text.contains("歌曲ID") {
            return "这首在音源里没对上号（拿不到 ID），换首歌或换个平台搜"
        }
        if text.contains("14 秒") || text.contains("没在") {
            return "音源脚本没响应，去「音源管理」点一下重载再试"
        }
        if text.contains("里没有同一首") || text.contains("里找不到同一首") {
            return "另一个平台上没有这首的正版，只有翻版、伴奏或片段。宁可这首不出声，也没拿它顶上"
        }
        if text.contains("全部音源都失败") || text.contains("三级") {
            return "几个源都没给出来，换一首或换个平台试试"
        }
        // 都不匹配就原样给，但别让一屏全是技术名词
        return text.count > 120 ? String(text.prefix(120)) + "…" : text
    }

    /// 第 1 级：酷我 rid 直接换地址
    ///
    /// 2026-12-25 砍掉。老板原话「把酷我那个什么都砍掉吧，只留 QQ 和网易云了，
    /// 一定要确保那个声音要对」。酷我的库会拿 KTV 伴奏顶正片——搜《晴天》，
    /// 第一条是 4 分 29 秒的「KTV版伴奏」，跟正片一秒不差，时长校验也拦不住。
    /// 「有声音但是错的」比「没声音」更糟，所以这一步只把链路往后传。
    private func resolveStep1(_ song: Song,
                              sourceKey: String,
                              done: @escaping (String?, String?) -> Void) {
        resolveStep2(song, sourceKey: sourceKey, done: done)
    }

    /// 第 2 级：按「歌名 + 歌手」在酷我匹配
    ///
    /// 同样砍掉。按名跨库匹配是「替身」最容易混进来的地方：
    /// 名字搜到的往往是同名的伴奏、DJ 版、别人翻的 cover。
    /// 现在跨源只认一件事——先在目标平台自己搜到那条确定的 ID，
    /// 四条闸（歌名主体 / 歌手 / 时长 5 秒 / 无翻版词）都过了才取址。
    private func resolveStep2(_ song: Song,
                              sourceKey: String,
                              done: @escaping (String?, String?) -> Void) {
        resolveStep2_5(song, sourceKey: sourceKey, done: done)
    }

    /// 第 2.5 级：跨源换 ID
    /// tx / kg / mg 这些源，我们手里没有能直接用的取链接口（要登录或签名），
    /// 但它们搜出来的歌九成在网易云也有；换成网易云 id 再交给 wy 脚本，
    /// 就能复用那条已经 100% 跑通的链路。
    private func resolveStep2_5(_ song: Song,
                                sourceKey: String,
                                done: @escaping (String?, String?) -> Void) {
        guard sourceKey != "wy" else {
            // 网易云自己的脚本在前面那轮已经试过了，这里不再重复撞一遍
            done(nil, "网易云的几个源都没给出来")
            return
        }

        // 先问 GD 音乐台：它一次请求就能搜到网易云 id 并换成 320k / 无损直链，
        // 比「换 id 再交给脚本」少一跳，而且给的是正版源，不是 outer 外链。
        // 正在跟 GD 竞速的时候跳过 —— 那一路已经在跑了，别再打一遍。
        if GdStudioService.shared.isReady, !gdRaceActive {
            GdStudioService.shared.resolveBySong(title: song.title, artist: song.artist,
                                                 preferFLAC: effectiveQuality == "flac") {
                [weak self] stream, _, failure in
                guard let self else { return }
                guard let stream else {
                    Diagnostics.log("第2.5级", "GD 没换成（\(failure?.rawValue ?? "-")），走老路")
                    self.resolveStep2_5Legacy(song, sourceKey: sourceKey, done: done)
                    return
                }
                self.probe(stream.url, seconds: song.duration, knownSize: stream.size) { ok in
                    if ok {
                        Diagnostics.ok("第2.5级", "GD 换源命中 \(stream.br)kbps / \(stream.size) 字节")
                        self.pendingServedBy = "GD音乐台"
                        done(stream.url, nil)
                    } else {
                        self.resolveStep2_5Legacy(song, sourceKey: sourceKey, done: done)
                    }
                }
            }
            return
        }

        resolveStep2_5Legacy(song, sourceKey: sourceKey, done: done)
    }

    /// 老路子：换成网易云 id 再交给 wy 脚本（GD 关着、冷却中，或者它没这首歌时兜底）
    private func resolveStep2_5Legacy(_ song: Song,
                                      sourceKey: String,
                                      done: @escaping (String?, String?) -> Void) {
        if sourceKey == "kw" {
            resolveStep3(song, sourceKey: sourceKey, done: done)
            return
        }

        Diagnostics.log("第2.5级", "跨源换 ID：\(song.title) / \(song.artist) → 网易云")
        MusicSearchService.shared.findNeteaseID(title: song.title,
                                                artist: song.artist,
                                                expectedSeconds: song.duration) { [weak self] id, cover in
            guard let self else { return }
            guard let id, !id.isEmpty else {
                Diagnostics.error("第2.5级", "换不到网易云 id，仍用原源再试一次")
                self.resolveStep3(song, sourceKey: sourceKey, done: done)
                return
            }
            var switched = song
            switched.songmid = id
            switched.sourceKey = "wy"
            if (switched.coverURL ?? "").isEmpty { switched.coverURL = cover }
            // 换到 id 之后先问 GD 音乐台（它一步给 320k/无损），它不行再交给 wy 脚本
            self.resolveStepGd(switched, sourceKey: "wy", done: done)
        }
    }

    /// 第 3 级：洛雪音源脚本
    private func resolveStep3(_ song: Song,
                              sourceKey: String,
                              done: @escaping (String?, String?) -> Void) {
        Diagnostics.log("第3级", "交给音源脚本 source=\(sourceKey)")
        SourceEngine.shared.resolveMusicURL(source: sourceKey,
                                            musicInfo: song.musicInfo(),
                                            quality: effectiveQuality) { [weak self] url, error in
            guard let self else { return }
            self.probe(url, seconds: song.duration) { ok in
                if ok {
                    done(url, nil)
                } else if let error, !error.isEmpty {
                    done(nil, error)
                } else {
                    done(nil, "音源给的地址已失效（CDN 拒绝，或只是一段占位提示音）")
                }
            }
        }
    }

    /// 播放前先探一下地址是否真能取到数据，并且**顺手验一下它是不是歌**。
    ///
    /// 只看状态码没有任何用：酷我对「要会员 / 无版权 / 匿名请求」的歌不报错，
    /// 直接回一段 100 KB 的「登录状态已过期」占位音频，HTTP 照样 200。
    /// 0.80.0 装机日志里《暗星 (Live)》《take your vibes and go》落盘都是 0.10 MB，
    /// 而真正在唱的那几首是 2.51 / 23.6 / 49.2 MB —— 差两百倍，用大小就能判死。
    ///
    /// 判据取码率（总长 ÷ 时长）而不是绝对大小：真歌最低 128k，占位音只有 1~2k，中间留着大余量。
    ///
    /// `knownSize` 是服务端自己报的字节数（GD 音乐台会给），有它就直接用，
    /// 不用再依赖 Content-Range —— 有些 CDN 压根不回这个头。
    private func probe(_ url: String?, seconds: Double, knownSize: Int = 0,
                       completion: @escaping (Bool) -> Void) {
        guard let url, !url.isEmpty, let link = URL(string: url) else {
            completion(false)
            return
        }

        // 先看地址本身合不合法：不是 http/https、或者主机名为空，
        // URLSession 会直接甩 NSURLErrorUnsupportedURL(-1002)。
        // 旧逻辑把它当「验链失败」写进日志，一份日志里三十多条「HTTP 0 不支持的URL」全是这么来的——
        // 看着像音源坏了，其实是我们把一个非法地址递给了播放器。这里提前判掉，只留一行灰日志。
        guard let scheme = link.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = link.host, !host.isEmpty else {
            Diagnostics.log("验链", "地址不是 http(s)，直接判失败：\(url.prefix(60))")
            completion(false)
            return
        }

        var request = URLRequest(url: link)
        request.httpMethod = "GET"
        request.timeoutInterval = 6
        request.setValue("bytes=0-1", forHTTPHeaderField: "Range")
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X)",
                         forHTTPHeaderField: "User-Agent")

        Net.session.dataTask(with: request) { _, response, error in
            let http = response as? HTTPURLResponse
            let code = http?.statusCode ?? 0
            var ok = error == nil && (code == 200 || code == 206)

            let total = knownSize > 0 ? knownSize : Self.totalBytes(in: http)

            // 200 + 不是音频也算失败：有些源挂了会回一个 HTML 错误页或登录页，
            // 状态码是 200、字节数也不小，交给播放器就是「点了没反应」。
            // 白名单放行三种：audio/*、video/*（部分 CDN 这么标 m4a）、
            // 以及 octet-stream / 空值（大量对象存储不给 Content-Type，不能误杀）
            if ok, let raw = http?.value(forHTTPHeaderField: "Content-Type")?.lowercased() {
                let textish = raw.contains("text/") || raw.contains("json") || raw.contains("html")
                let audioish = raw.contains("audio") || raw.contains("video")
                    || raw.contains("octet-stream") || raw.contains("mpegurl") || raw.isEmpty
                if textish || !audioish {
                    ok = false
                    Diagnostics.error("验链", "回的不是音频（\(raw.prefix(40))），丢弃：\(url.prefix(60))")
                }
            }
            if ok, seconds >= 45, let total {
                let kbps = Double(total) * 8 / seconds / 1000
                if kbps < 64 {
                    ok = false
                    Diagnostics.error("验链", "疑似占位音，丢弃：\(Int(kbps))kbps"
                                      + "（\(total) 字节 / \(Int(seconds)) 秒）")
                }
            }

            if ok {
                Diagnostics.ok("验链", "HTTP \(code)")
            } else if error != nil || !(code == 200 || code == 206) {
                let reason = error?.localizedDescription ?? "非 200/206"
                Diagnostics.error("验链", "HTTP \(code) \(reason)")
            }
            DispatchQueue.main.async { completion(ok) }
        }.resume()
    }

    /// 从响应头里抠出文件的真实总长度。
    /// `Range: bytes=0-1` 会回 `Content-Range: bytes 0-1/12345678`，斜杠后面那个就是全长；
    /// 有的 CDN 不理 Range 直接回 200，这时 Content-Length 本身就是全长。
    private static func totalBytes(in http: HTTPURLResponse?) -> Int? {
        guard let http else { return nil }
        if let range = http.value(forHTTPHeaderField: "Content-Range"),
           let slash = range.lastIndex(of: "/") {
            let tail = range[range.index(after: slash)...].trimmingCharacters(in: .whitespaces)
            if let n = Int(tail), n > 0 { return n }
        }
        if http.statusCode == 200 {
            let len = http.expectedContentLength
            if len > 0 { return Int(len) }
        }
        return nil
    }

    private func startPlayback(_ song: Song) {
        currentSong = song
        guard let url = song.playableURL(in: LibraryStore.shared.musicDir) else {
            isPlaying = false
            errorMessage = "这个地址打不开，换一首试试"
            return
        }

        let item = AVPlayerItem(url: url)
        // 只向前缓冲 15 秒：音乐不需要像视频那样屯一大段，
        // 缓少了内存占用、少了后台持续拉流，弱网下也更快起播。
        item.preferredForwardBufferDuration = 15
        player.replaceCurrentItem(with: item)
        setTime(0)
        duration = song.duration
        player.play()
        isPlaying = true
        errorMessage = nil

        // 如果是刚恢复出来的那首，跳到上次听到的位置
        if let pid = pendingSongID, pid == song.id, pendingSeek > 1 {
            let resume = pendingSeek
            player.seek(to: CMTime(seconds: resume, preferredTimescale: 600))
            setTime(resume)
            Diagnostics.log("播放", "续播到 \(Int(resume)) 秒")
            pendingSeek = 0
            pendingSongID = nil
        }

        // 断流自愈后回到断开的位置，别让用户从头再听一遍
        if let hid = healResumeSongID, hid == song.id, healResumeTime > 1 {
            let resume = healResumeTime
            player.seek(to: CMTime(seconds: resume, preferredTimescale: 600))
            setTime(resume)
            Diagnostics.log("播放", "断流自愈，接回 \(Int(resume)) 秒")
        }
        healResumeSongID = nil
        healResumeTime = 0

        LibraryStore.shared.recordPlay(song)
        refreshNowPlaying()

        // 边播边存：命中缓存就记一次访问时间（淘汰按最久没听）；
        // 没命中先记一笔，等听到一定比例再真下——只看开头二十秒就切走的歌不值得存整首。
        // 已下载的歌不走这里——它本来就有本地文件，不该再存一份。
        if song.localFile == nil {
            if PlayCache.shared.cachedFile(songID: song.id) != nil {
                PlayCache.shared.touch(songID: song.id)
                pendingCache = nil
            } else if let remote = song.remoteURL {
                pendingCache = (song.id, remote, song.duration, cacheStoreThreshold(duration: song.duration))
            } else {
                pendingCache = nil
            }
        } else {
            pendingCache = nil
        }
    }

    /// 听到多少秒才值得存整首。
    ///
    /// 缓存是另开一条连接把整首再下一次，播放流已经花过一份流量了。
    /// Wi-Fi 下听一半就算值；蜂窝下要求听到八成，切歌快的人基本就不会触发。
    private func cacheStoreThreshold(duration: Double) -> Double {
        let ratio = NetworkCondition.shared.isExpensive ? 0.8 : 0.5
        guard duration > 0 else { return 45 }
        return max(30, duration * ratio)
    }

    /// 解析出直链后把队列里的占位替换掉，避免下次播放重复解析
    private func replaceInQueue(_ song: Song) {
        if let index = queue.firstIndex(where: { $0.id == song.id }) {
            queue[index] = song
        }
        currentSong = song
    }

    /// GD 正版晚到时在原地换掉「借壳」那份声音。
    ///
    /// 只在三种情况都成立时动：还在播同一首、当前地址确实是酷我 CDN（借来的）、
    /// 而且刚开播不久（90 秒内）。换的时候把进度带过去，不打断队列。
    private func hotSwapToGd(_ url: String, songID: String, br: Int) {
        func run() {
            guard currentSong?.id == songID else {
                Diagnostics.log("热切", "已经换歌，放弃")
                return
            }
            // 只要还在播一首在线流就允许换：以前只认酷我借壳那份，
            // 现在超时兜底先播的 128k 也在同一个位置，一样该被正版替掉
            guard let asset = player.currentItem?.asset as? AVURLAsset, !asset.url.isFileURL else {
                Diagnostics.log("热切", "当前不是在线流，不动")
                return
            }
            let at = currentTime
            guard at < 90 else {
                Diagnostics.log("热切", "已播 \(Int(at)) 秒，太晚不换")
                return
            }
            guard let newURL = URL(string: url) else { return }

            let wasPlaying = isPlaying
            let item = AVPlayerItem(url: newURL)
            item.preferredForwardBufferDuration = 15
            player.replaceCurrentItem(with: item)
            player.seek(to: CMTime(seconds: at, preferredTimescale: 600)) { [weak self] _ in
                guard let self, self.currentSong?.id == songID else { return }
                if wasPlaying { self.player.play() }
            }
            setTime(at)

            if var song = currentSong {
                song.remoteURL = url
                currentSong = song
                replaceInQueue(song)
                // 缓存里那份是借壳的，删掉换成正版，别让下次接着播盗版
                PlayCache.shared.remove(songID: songID)
                PlayCache.shared.store(songID: songID, remoteURL: url,
                                       duration: song.duration,
                                       lossless: effectiveQuality == "flac")
            }

            resolvedVia = "GD音乐台 · 网易云"
            Diagnostics.ok("热切", "酷我借壳 → GD 正版 \(br)kbps，接回 \(Int(at)) 秒")
            refreshNowPlaying()
        }

        if Thread.isMainThread { run() }
        else { DispatchQueue.main.async { run() } }
    }

    /// 在线歌没有歌词时拉一份
    private func loadLyricIfNeeded(_ song: Song) {
        guard (song.lyric ?? "").isEmpty, let songmid = song.songmid, !songmid.isEmpty else { return }

        // 三个平台都会对纯音乐 / 无版权歌回一句占位声明，二十来个字存进库里，
        // 歌词页就是一整屏一句话。这里统一过一道闸，不合格就当没有。
        let accept: (String?) -> Void = { [weak self] text in
            guard let self, let text, !text.isEmpty else { return }
            guard self.currentSong?.id == song.id else { return }
            guard Self.lyricIsUsable(text) else {
                Diagnostics.log("歌词", "丢弃占位/无效 \(song.id) \(text.count) 字")
                return
            }
            self.currentSong?.lyric = text
            LibraryStore.shared.updateLyric(songID: song.id, lyric: text)
        }

        // 各平台走自己的歌词：QQ 用 songmid，其余全走网易云
        // （酷我 2026-12-25 整家下线，不再向它要歌词——要回来的也常是另一首歌的词）
        if song.sourceKey == "tx" {
            QQMusicService.shared.fetchLyric(songmid: songmid, completion: accept)
            return
        }

        MusicSearchService.shared.fetchLyric(songID: songmid, completion: accept)
    }

    /// 歌词值不值得存。
    ///
    /// 判据：剥掉 `[00:12.34]`、`[ar:xx]` 这类方括号标签后，正文至少要有点内容。
    /// 一句「纯音乐，请欣赏」或一整段版权声明，对听歌的人毫无用处，
    /// 存下来反而让人以为歌词坏了。
    static func lyricIsUsable(_ raw: String) -> Bool {
        var body = ""
        var depth = 0
        for ch in raw {
            if ch == "[" { depth += 1; continue }
            if ch == "]" { if depth > 0 { depth -= 1 }; continue }
            if depth == 0 { body.append(ch) }
        }

        let lines = body
            .split(whereSeparator: { $0 == "\n" || $0 == "\r" })
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        let text = lines.joined()
        if text.count < 20 { return false }
        if lines.count <= 1 && text.count < 40 { return false }

        let lower = text.lowercased()
        for bad in ["纯音乐", "请欣赏", "暂无歌词", "没有歌词", "instrumental", "lyrics not available"] {
            if lower.contains(bad) { return false }
        }
        return true
    }

    func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            resume()
        }
    }

    /// 列表行、卡片、详情页「播放」按钮的统一入口。
    ///
    /// 点同一首 = 暂停 / 继续（这就是以前「再点不能停」的根因：所有行只调 `play`，
    /// 第二次点其实是把同一首重新解析、从头再播一遍，听感就是停不下来）。
    /// 点别的歌 = 正常换歌；解析中再点忽略，避免重复起解析；
    /// 上次失败（没有播放项）再点则重试。
    func togglePlay(_ song: Song, queue songs: [Song]? = nil) {
        if currentSong?.id == song.id {
            if player.currentItem != nil {
                if isPlaying { pause() } else { resume() }
                return
            }
            if isResolving { return }
        }
        play(song, queue: songs)
    }

    func resume() {
        guard currentSong != nil else { return }
        if player.currentItem == nil {
            if let song = currentSong { play(song, origin: playOrigin) }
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

    /// 歌词补抓 / 编辑后，把新歌词同步进当前播放歌与队列（currentSong 是 struct 副本）
    func applyLyric(_ text: String, to songID: String) {
        if var song = currentSong, song.id == songID {
            song.lyric = text
            currentSong = song
        }
        for index in queue.indices where queue[index].id == songID {
            queue[index].lyric = text
        }
    }

    func seek(to seconds: Double) {
        let target = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        player.seek(to: target)
        setTime(max(0, seconds))
        refreshNowPlaying()
    }

    func next() {
        guard !queue.isEmpty, let current = currentSong else { return }
        if isShuffle {
            // 随机时从「除当前这首以外」里抽。以前直接用 queue.randomElement()，
            // 有概率抽到自己，用户点了下一首却还在唱同一首，看着像没反应。
            let pool = queue.count > 1 ? queue.filter { $0.id != current.id } : queue
            if let random = pool.randomElement() {
                play(random, origin: playOrigin)
                return
            }
        }
        guard let index = queue.firstIndex(where: { $0.id == current.id }) else { return }
        let nextIndex = index + 1
        if nextIndex < queue.count {
            play(queue[nextIndex], origin: playOrigin)
            return
        }
        // 走到队尾：只按 repeatMode 决定，不再看 autoRadio。
        // 以前 autoRadio 默认开着，导致「顺序播放」永远停不下来，看着像循环关不掉。
        switch repeatMode {
        case .all:
            play(queue[0], origin: playOrigin)
        case .radio:
            // 走到这儿只有两种可能：真在台里，或者用户自己在循环菜单里选了「漫游续歌」。
            // 上一次开着台留下的残留在 play() 和 restoreState() 里已经清掉了，这里不用再防。
            if isRadioLoading { pause() } else { continueRadio() }
        case .off, .one:
            pause()
        }
    }

    /// 队列放完了：按这首的「口味」多路找歌，接在队尾接着放。
    /// 以前只拿歌手一个种子去搜，听两轮就全是同一个人；现在三个来源混着来：
    /// 当前歌手、队列里另一位歌手、歌名里的风格词，各搜一批再打散挑，
    /// 同一歌手最多进两首，尽量别让漫游听成单曲循环。
    /// `prefetch` 是「提前备货」：队列还够听的时候就在后台搜好接上去，不放歌、不打断。
    /// 以前是放到队尾才续，而续歌要打两个平台好几次搜索——那几秒就是实打实的静音。
    private func continueRadio(retriesLeft: Int = 1, prefetch: Bool = false) {
        guard let seed = currentSong else { if !prefetch { pause() }; return }
        let seeds = radioSeeds(for: seed)
        guard !seeds.isEmpty else { if !prefetch { pause() }; return }

        isRadioLoading = true
        if !prefetch { radioMessage = "按「\(seeds[0])」的口味接着找…" }
        Diagnostics.log("漫游", "队尾续歌，种子=\(seeds.joined(separator: " / "))")

        let lock = NSLock()
        var collected: [Song] = []
        let group = DispatchGroup()

        // 老板 2026-12-25 的定调：两个平台一起推、不按歌单推、不重复推。
        // 所以这里不再走「公开歌单同框」那一路——那一路的天花板就是那几张歌单里的歌，
        // 换来换去出不了那个圈。改成网易云 + QQ 各自按种子实搜，候选面靠平台曲库。
        let radioPlatforms: [MusicSearchService.Platform] = [.netease, .qq]
        for platform in radioPlatforms {
            for keyword in seeds {
                // 以前每一轮都只拿搜索结果的第一页（offset 0），同一个种子翻来覆去就是那 20 条，
                // 「放来放去就那几首」有一半是这么来的。现在每轮随机挑一页（0/20/40），
                // 翻页翻空了就退回第一页，既扩大候选面、又不会让某一路白跑。
                let pageOffset = [0, 20, 40].randomElement() ?? 0
                group.enter()
                MusicSearchService.shared.search(keyword: keyword,
                                                limit: 20,
                                                offset: pageOffset,
                                                platform: platform) { results, error in
                    let list = results ?? []
                    if list.isEmpty, pageOffset > 0 {
                        MusicSearchService.shared.search(keyword: keyword,
                                                        limit: 20,
                                                        offset: 0,
                                                        platform: platform) { fallback, _ in
                            lock.lock()
                            collected.append(contentsOf: fallback ?? [])
                            lock.unlock()
                            group.leave()
                        }
                        return
                    }
                    lock.lock()
                    collected.append(contentsOf: list)
                    lock.unlock()
                    if let error {
                        Diagnostics.error("漫游", "\(platform.title) 种子「\(keyword)」没搜到：\(error)")
                    }
                    group.leave()
                }
            }
        }

        // 兜底：QQ 那一路现在是串行排队（见 QQMusicService.searchGate），
        // 万一某个请求卡到超时，整批会把「续歌」拖成十几秒没声。
        // 12 秒还没凑齐就先拿手上这些接着推——宁可候选少几首，不能让人干等。
        var firedOnce = false
        let onceLock = NSLock()
        let body: () -> Void = { [weak self] in
            onceLock.lock()
            if firedOnce { onceLock.unlock(); return }
            firedOnce = true
            onceLock.unlock()
            guard let self else { return }
            self.isRadioLoading = false
            self.radioMessage = nil

            // 同曲判定要跨源比，不能只比 ID：QQ 的《Last Christmas》和酷我的《Last Christmas》
            // ID 完全不同，拿 Set<String> 拦不住，听感就是「怎么又放了一遍」
            let existingSongs = self.queue
            // 刚听过的也别再推：从队列里滑走的歌会重新命中，听感就是「漫游在原地打转」
            let recentSongs = Array(LibraryStore.shared.historySongs.prefix(40))

            func pick(careAboutRecent: Bool, artistCap: Int = 2, looseSeen: Bool = false) -> [Song] {
                // 最后一档才松开的那道闸：只按「最近这 20 首」拦，更早推过的放行。
                // 这台推过的账会落盘，听一整天下来能攒到几百条，而种子歌手就那么几位，
                // 硬拦到底的结果就是「这一轮没找到新歌」然后停住——宁可隔很久再重逢
                let seenGate: Set<String> = looseSeen
                    ? Set((UserDefaults.standard.stringArray(forKey: Self.stationSeenKey) ?? []).prefix(20))
                    : self.stationSeen
                var artistCount: [String: Int] = [:]
                // 同一个歌名一批里只出一次，不看歌手：翻版换个人翻一遍，
                // 在 isSameRecording 眼里是不同的两首（歌手不同），正是「一直推他的翻版」的入口
                var titleCount: [String: Int] = [:]
                var instrumentalCount = 0
                var picks: [Song] = []

                // 队列尾部连着几首纯音乐了
                var trailingInstrumental = 0
                for song in self.queue.reversed() {
                    if SongNoise.isInstrumental(title: song.title, artist: song.artist) {
                        trailingInstrumental += 1
                    } else { break }
                }

                // 按点赞喂出来的歌手热度打散：赞过的歌手整体靠前，但内部还是乱的
                for song in FMStore.shared.ranked(collected) {
                    // 每批 12 首（原来 8 首）：一批越短，续歌越频繁，而每次续歌都从
                    // 同样的几位种子歌手身上搜，听起来就是「老在那一小撮歌里打转」。
                    // 拉长一批，等于让候选面有更多机会散开
                    guard picks.count < 12 else { break }
                    // 这一台里已经推过的一律不再推（队列会被裁，不能只靠队列去重）
                    guard !seenGate.contains(self.stationKey(song)) else { continue }
                    if existingSongs.contains(where: { self.isSameRecording($0, song) }) { continue }
                    if picks.contains(where: { self.isSameRecording($0, song) }) { continue }
                    // 点过不喜欢的这首永远不再推（只排这一首，不碰歌手）
                    guard !FMStore.shared.isDisliked(song.id) else { continue }
                    guard !self.isSameRecording(song, seed) else { continue }
                    if careAboutRecent, recentSongs.contains(where: { self.isSameRecording($0, song) }) { continue }

                    // 翻版、伴奏、纯音乐整类不收（词表见 SongNoise，和音源脚本 v12 同口径）
                    guard !SongNoise.isNoisy(title: song.title, artist: song.artist) else { continue }

                    // 同名只出一次
                    let core = Self.titleCore(song.title)
                    guard titleCount[core, default: 0] < 1 else { continue }

                    // 纯音乐连着两首就够，第三首必须换有人声的
                    let instrumental = SongNoise.isInstrumental(title: song.title, artist: song.artist)
                    if instrumental, trailingInstrumental + instrumentalCount >= 2 { continue }

                    let key = song.artist.isEmpty ? "未知歌手" : song.artist
                    guard artistCount[key, default: 0] < artistCap else { continue }

                    artistCount[key, default: 0] += 1
                    titleCount[core, default: 0] += 1
                    if instrumental { instrumentalCount += 1 }
                    picks.append(song)
                }
                return picks
            }

            // 先按「没听过」挑；挑不够就放宽，别为了去重把人晾在静音里。
            // 四档一档比一档松：最近听过的可以让 → 同一位歌手可以多来几首 → 这台推过的也只拦最近 20 首
            var picks = pick(careAboutRecent: true)
            if picks.isEmpty {
                picks = pick(careAboutRecent: false)
            }
            if picks.isEmpty {
                picks = pick(careAboutRecent: false, artistCap: 6)
            }
            if picks.isEmpty {
                // 第四档：这台推过的账也别全拦了，只拦最近 20 首。
                // 停在静音里比偶尔重逢一首更难听
                picks = pick(careAboutRecent: false, artistCap: 6, looseSeen: true)
            }

            guard !picks.isEmpty else {
                Diagnostics.error("漫游", "多路种子都没找到新歌")
                // 先别停：这批种子没捞到，换一组种子再捞一次。
                // 种子是随机取的，第二遍基本不会是同一批组合；直接 pause 的话，
                // 人听到的就是「电台忽然没声了」，还得自己去点播放键
                if retriesLeft > 0 {
                    if !prefetch { self.radioMessage = "这批没捞到，换个种子再找…" }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                        self?.continueRadio(retriesLeft: retriesLeft - 1, prefetch: prefetch)
                    }
                    return
                }
                // 两遍都没捞到才停，并且说清楚。预取失败不算「电台断了」——
                // 队列里还有歌在放，等真的放到队尾那一轮再报
                if !prefetch {
                    self.radioMessage = "连着两批都没找到新歌，点播放键再试一次"
                    DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                        guard let self, self.radioMessage != nil else { return }
                        self.radioMessage = nil
                    }
                    self.pause()
                }
                return
            }

            // 一批里再打散一次：上面按歌手热度排过序，直接顺着放会「连着三首都是同一档」
            var ordered = picks
            if ordered.count > 3 {
                let head = ordered.removeFirst()
                ordered = [head] + ordered.shuffled()
                picks = ordered
            }

            self.queue.append(contentsOf: picks)
            // 记进「这台里推过」的账，之后永不重复
            for song in picks { self.stationSeen.insert(self.stationKey(song)) }; self.saveStationSeen(picks.map { self.stationKey($0) })
            self.trimRadioBacklog()
            Diagnostics.ok("漫游", "续了 \(picks.count) 首，\(Set(picks.map { $0.artist }).count) 个歌手")
            // 预取只把歌接在队尾，不动正在放的这首
            if prefetch { return }
            self.play(picks[0], origin: .station)
        }
        group.notify(queue: .main) { body() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { body() }
    }

    /// 电台这个队列只进不出：挂一整天能堆到几百首，而且每续一批都整份写一次盘。
    /// 已经播过去的留一小段够「上一首」回退就行，更早的裁掉；
    /// 当前这首和它后面的候选一首都不动。
    private func trimRadioBacklog(keepBacklog: Int = 10) {
        guard isStationOn,
              let index = queue.firstIndex(where: { $0.id == currentSong?.id }) else { return }
        let overflow = index - max(keepBacklog, 0)
        guard overflow > 0 else { return }
        queue.removeFirst(overflow)
        Diagnostics.log("FM", "裁掉 \(overflow) 首已播，队列剩 \(queue.count) 首")
        scheduleSave()
    }

    // MARK: - FM

    /// 开台：从「口味账本」起一批，之后靠队尾续歌一直不停。
    /// 有点赞过的歌手就按他们开；没有就用收藏里的歌手；再没有就从本地索引池捞。
    func startFM() {
        // 开台前先把手上这份队列存起来：关台时要原样退回去。
        // 电台的歌和自己的歌单必须分两条队列，不能混成一条。
        if playOrigin != .station {
            stashedQueue = queue
            stashedRepeatMode = repeatMode == .radio ? .all : repeatMode
        }
        // 开台＝新的一台，上一台推过的账清掉重新记
        stationSeen = Self.loadStationSeen()

        var seeds = fmSeedArtists()
        if seeds.isEmpty {
            // 全新用户还没有口味线索：拿两个风格词直接去搜。
            // 不再「先建一份公开歌单索引再从歌单里挑」——那既费流量，
            // 又注定只能在几张歌单里打转（老板原话：不要按歌单推）。
            let words = ["华语流行", "粤语", "民谣", "摇滚", "R&B", "说唱", "电子", "国风", "情歌"]
            seeds = Array(words.shuffled().prefix(2))
            Diagnostics.log("FM", "没有口味线索，用风格词开台：\(seeds.joined(separator: " / "))")
        }

        isRadioLoading = true
        radioMessage = "按「\(seeds[0])」的口味开台…"
        Diagnostics.log("FM", "开台种子=\(seeds.joined(separator: " / "))")

        let lock = NSLock()
        var collected: [Song] = []
        let group = DispatchGroup()

        // 开台也走两个平台：网易云 + QQ
        for platform in [MusicSearchService.Platform.netease, .qq] {
            for keyword in seeds {
                group.enter()
                MusicSearchService.shared.search(keyword: keyword,
                                                 limit: 25,
                                                 offset: 0,
                                                 platform: platform) { results, _ in
                    lock.lock()
                    collected.append(contentsOf: results ?? [])
                    lock.unlock()
                    group.leave()
                }
            }
        }

        group.notify(queue: .main) { [weak self] in
            guard let self else { return }
            self.isRadioLoading = false
            self.radioMessage = nil

            var artistCount: [String: Int] = [:]
            var titleCount: [String: Int] = [:]
            var picks: [Song] = []

            for song in FMStore.shared.ranked(FMStore.shared.filterDisliked(collected)) {
                guard picks.count < 30 else { break }
                // 开台这批也不能有同一条录音的两个版本（跨源 ID 不同，只比 ID 拦不住）
                if picks.contains(where: { self.isSameRecording($0, song) }) { continue }
                // 开台这批同样不收翻版 / 伴奏 / 纯音乐
                guard !SongNoise.isNoisy(title: song.title, artist: song.artist) else { continue }
                // 同名（不管谁翻的）只留一首
                let core = Self.titleCore(song.title)
                guard titleCount[core, default: 0] < 1 else { continue }
                let key = song.artist.isEmpty ? "未知歌手" : song.artist
                guard artistCount[key, default: 0] < 3 else { continue }
                artistCount[key, default: 0] += 1
                titleCount[core, default: 0] += 1
                picks.append(song)
            }

            // 开台这批也一并记进「这台推过」的账
            for song in picks { self.stationSeen.insert(self.stationKey(song)) }; self.saveStationSeen(picks.map { self.stationKey($0) })

            // 开台第一首原来是固定的 picks[0]——同一批种子每次开台都是同一首歌开场，
            // 听感就是「一进去又是那首」。现在整批打乱，并避开**最近五次**的开场曲：
            // 只避开上一次的话，连开三次台照样会撞回同一首。
            picks.shuffle()
            let recentOpenings = UserDefaults.standard.stringArray(forKey: "trla.fm.recentOpenings") ?? []
            if !recentOpenings.isEmpty {
                let blocked = Set(recentOpenings.map { Self.titleCore($0) })
                if let index = picks.firstIndex(where: { !blocked.contains(Self.titleCore($0.title)) }), index > 0 {
                    let chosen = picks.remove(at: index)
                    picks.insert(chosen, at: 0)
                }
            }

            guard let first = picks.first else {
                self.radioMessage = "没找到歌，过一会儿再试"
                self.clearRadioMessage(after: 5)
                return
            }
            UserDefaults.standard.set(first.title, forKey: "trla.fm.lastOpenFirst")
            var openings = recentOpenings
            openings.insert(first.title, at: 0)
            if openings.count > 5 { openings = Array(openings.prefix(5)) }
            UserDefaults.standard.set(openings, forKey: "trla.fm.recentOpenings")

            self.beginStationPlayback()
            self.play(first, queue: picks, origin: .station)
            Diagnostics.ok("FM", "开台 \(picks.count) 首 / \(artistCount.count) 个歌手")
        }
    }

    /// 真正开始放电台歌的前一刻才切循环模式。
    /// 开台失败（没口味线索 / 一首没搜到）时不能把模式留在电台档，
    /// 否则界面写着「开台」、队尾却仍在按电台逻辑往外续推。
    private func beginStationPlayback() {
        repeatMode = .radio
        autoRadio = true
        // 台里的「漫游」是电台自己续的，不算用户手动选的那种
        userPickedRadio = false
    }

    /// 关台：不再往外推电台的歌，退回开台前手里那份队列。
    ///
    /// 当前这首不打断——人正听着呢，硬切走太粗暴；它放完就按你原来的列表顺序走，
    /// 也不再有「队尾自动续一批」。
    func stopFM() {
        guard playOrigin == .station else { return }
        playOrigin = .playlist
        userPickedRadio = false
        repeatMode = stashedRepeatMode == .radio ? .all : stashedRepeatMode

        if !stashedQueue.isEmpty {
            var restored = stashedQueue
            // 正在放的这首通常不在原队列里；插到队首，放完自然接回原顺序
            if let current = currentSong,
               !restored.contains(where: { $0.id == current.id }) {
                restored.insert(current, at: 0)
            }
            queue = restored
        } else if let current = currentSong {
            // 开台前手里本来就空（比如直接从 FM 页冷开台）：
            // 只留正在放的这首，别把关台后的队列继续挂在电台那批歌上
            queue = [current]
        }
        stashedQueue = []
        scheduleSave()
        Diagnostics.log("FM", "关台，队列退回 \(queue.count) 首")
    }

    /// 起播种子：点赞过的歌手 → 收藏里的歌手
    private func fmSeedArtists() -> [String] {
        // 原来是固定取前 3 个：种子歌手不变 → 搜出来的歌不变 → 每次开台同一批。
        // 现在从更大的候选里每次随机抽 4 个，口味还在，但每次开台换一组。
        var candidates = FMStore.shared.seedArtists(limit: 8)
        // 赞得少的时候账本里可能只有一两位歌手，开台就永远是那一两位的那批歌。
        // 不够 4 位就从收藏的歌手补进来（同一位只补一次），凑够 8 位再随机抽
        if candidates.count < 4 {
            var seen = Set(candidates)
            for singer in LibraryStore.shared.likedSongs.map({ $0.artist })
            where !singer.isEmpty && seen.insert(singer).inserted {
                candidates.append(singer)
                if candidates.count >= 8 { break }
            }
        }
        if candidates.isEmpty {
            var seen = Set<String>()
            candidates = LibraryStore.shared.likedSongs
                .map { $0.artist }
                .filter { !$0.isEmpty && seen.insert($0).inserted }
                .prefix(8)
                .map { $0 }
        }
        let count = min(4, candidates.count)
        return Array(candidates.shuffled().prefix(count))
    }

    private func clearRadioMessage(after seconds: Double) {
        let stamp = radioMessage
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.radioMessage == stamp else { return }
            self.radioMessage = nil
        }
    }

    /// 点赞：只喂推荐权重，不进任何歌单。锁屏和 App 内都走这里。
    func fmLikeCurrent() {
        guard let song = currentSong else { return }
        FMStore.shared.toggleLike(song)
        syncFeedbackState()
    }

    /// 不喜欢：只排这一首，立刻切下一首接着播，不打断
    func fmDislikeCurrent() {
        guard let song = currentSong else { return }
        let wasDisliked = FMStore.shared.isDisliked(song.id)
        FMStore.shared.toggleDislike(song)
        syncFeedbackState()

        // 再点一次是撤销，不切歌
        guard !wasDisliked else { return }

        // 先把「接下来该放的那首」拿到，再把当前这首从队列里摘掉：
        // 直接删了当前再调 next() 会找不到位置，卡住不动
        guard let index = queue.firstIndex(where: { $0.id == song.id }) else {
            next()
            return
        }
        let upcoming = queue.enumerated()
            .filter { $0.offset > index }
            .map { $0.element }
            .first

        queue.remove(at: index)
        if let upcoming {
            play(upcoming, origin: playOrigin)
        } else if isStationOn {
            // 电台里踩到队尾：不暂停，直接续一批接着放
            continueRadio()
        } else {
            // 普通歌单踩到队尾：这儿没有下一首了，也不该擅自把歌单改成漫游，
            // 就停这儿。用户想接着听自己点别的
            pause()
        }
    }

    /// 漫游种子：当前歌手 + 队列里另一位歌手 + 专辑名 + 歌名里的风格词
    private func radioSeeds(for seed: Song) -> [String] {
        var seeds: [String] = []
        if !seed.artist.isEmpty { seeds.append(seed.artist) }

        // 队列里另外两位歌手一起当种子：只抽一个的话，每轮还是围着同一两个人转
        let others = Set(queue.map { $0.artist })
            .filter { !$0.isEmpty && $0 != seed.artist }
        for other in others.shuffled().prefix(2) {
            seeds.append(other)
        }

        // 下一档口味种子：从账本里挑一位还没进来的歌手。
        // 原来这一位给的是专辑名——一搜就是一整张碟，这批候选就高度集中在同一张专辑上，
        // 「放来放去就那几首」有一半是这么来的。账本还空着（刚装的）才退回专辑
        if let taste = FMStore.shared.seedArtists(limit: 8)
            .filter({ !$0.isEmpty && !seeds.contains($0) })
            .randomElement() {
            seeds.append(taste)
        } else if !seed.album.isEmpty,
                  seed.album != "未知专辑",
                  !seeds.contains(seed.album) {
            seeds.append(seed.album)
        }

        if let word = Self.tasteWords.randomElement(), !seeds.contains(word) {
            seeds.append(word)
        }

        if seeds.isEmpty, !seed.title.isEmpty { seeds.append(seed.title) }
        return Array(seeds.prefix(5))
    }

    /// 电台的「往外扩」种子：拿风格词去搜，搜到的是这个风格里被听得最多的那批歌，
    /// 不是当前这位歌手的邻居。
    ///
    /// 这一档原来是拿歌名去搜（`styleKeyword` 从标题剥词）。实测那条路搜出来几乎全是
    /// 同名翻版——几十个版本的《晴天》，过一遍对版闸基本剩不下东西，白占一个种子位，
    /// 而且把「一遍遍搜同一首歌的各种翻唱」变成了候选池的一部分。
    static let tasteWords: [String] = [
        "华语流行", "粤语", "民谣", "摇滚", "R&B", "说唱", "电子", "国风", "情歌", "怀旧",
        "影视原声", "爵士", "轻音乐", "经典老歌", "校园民谣"
    ]

    func previous() {
        guard !queue.isEmpty, let current = currentSong else { return }
        if currentTime > 3 {
            seek(to: 0)
            return
        }
        guard let index = queue.firstIndex(where: { $0.id == current.id }) else { return }
        if index > 0 {
            play(queue[index - 1], origin: playOrigin)
        } else if repeatMode == .all {
            play(queue[queue.count - 1], origin: playOrigin)
        } else {
            seek(to: 0)
        }
    }

    func cycleRepeatMode() {
        let all = RepeatMode.allCases
        let index = all.firstIndex(of: repeatMode) ?? 0
        repeatMode = all[(index + 1) % all.count]
        userPickedRadio = (repeatMode == .radio)
    }

    /// 菜单里直接选档：点哪个是哪个，不用记轮换顺序
    func setRepeatMode(_ mode: RepeatMode) {
        guard mode != repeatMode else { return }
        repeatMode = mode
        userPickedRadio = (repeatMode == .radio)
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
            artworkFetchingFor = nil
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            MPNowPlayingInfoCenter.default().playbackState = .stopped
            return
        }

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.title,
            MPMediaItemPropertyArtist: song.artist,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            // 明确告诉系统这是本地播放的音频，而不是某个直播流：
            // 媒体类型给对了，系统卡片才会按"可点回 App"的音乐卡处理
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyIsLiveStream: false,
            // 谁在放这张卡。配合 Info.plist 里注册的 trla:// ，
            // 锁屏/灵动岛点封面时才找得到回 Trla 的路，而不是当成"没有 App 的音频"
            MPNowPlayingInfoPropertyExternalContentIdentifier: "trla://nowplaying",
            MPNowPlayingInfoPropertyAssetURL: "trla://nowplaying"
        ]
        if !song.album.isEmpty { info[MPMediaItemPropertyAlbumTitle] = song.album }

        if let image = coverImage(for: song) {
            // boundsSize 报大图尺寸，系统自己往下缩；报小图它就真的用小的，锁屏和灵动岛都会糊
            info[MPMediaItemPropertyArtwork] =
                MPMediaItemArtwork(boundsSize: CGSize(width: 1024, height: 1024)) { _ in image }
        } else if let address = song.coverURL, !address.isEmpty {
            // 在线歌的封面在内存 / 网络里，还没到手：先挂上，下完再刷一次
            if let cached = CoverCache.shared.cached(address, tier: "art") {
                info[MPMediaItemPropertyArtwork] =
                    MPMediaItemArtwork(boundsSize: CGSize(width: 1024, height: 1024)) { _ in cached }
            } else {
                fetchArtwork(for: song, address: address)
            }
        }

        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        // 这一行是"点了能不能回到 App"的关键：playbackState 不是 .playing 时，
        // 系统把这张卡当普通媒体卡，点封面只展开，不会打开 App
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
    }

    /// 锁屏 / 灵动岛的封面：本地落盘的优先，其次内存里的大图，最后去网络拿一张高清的
    private func coverImage(for song: Song) -> UIImage? {
        if let file = song.coverFile {
            let url = LibraryStore.shared.coverDir.appendingPathComponent(file)
            if let data = try? Data(contentsOf: url), let image = UIImage(data: data) {
                return image
            }
        }
        guard let address = song.coverURL, !address.isEmpty else { return nil }
        return CoverCache.shared.cached(address, tier: "art")
    }

    /// 在线封面：单独按 700px 拉一张存进内存（tier 隔离，不顶掉列表用的 320 缩略图）
    private func fetchArtwork(for song: Song, address: String) {
        guard artworkFetchingFor != song.id else { return }
        artworkFetchingFor = song.id
        CoverCache.shared.load(address, pixel: 700, tier: "art") { [weak self] image in
            guard let self else { return }
            self.artworkFetchingFor = nil
            guard image != nil, self.currentSong?.id == song.id else { return }
            self.refreshNowPlaying()
        }
    }

    /// 只同步时间戳，不重建整份 nowPlayingInfo（重建会闪封面）
    private func syncElapsed() {
        guard var info = MPNowPlayingInfoCenter.default().nowPlayingInfo else { return }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1.0 : 0.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
    }
}

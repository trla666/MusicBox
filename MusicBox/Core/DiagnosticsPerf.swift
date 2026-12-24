import Foundation
import UIKit
import QuartzCore

/// 诊断期的性能采集。
///
/// **平时不开**：`isRecording` 关着时这里只是一个空壳，不装 CADisplayLink、不占帧、不写盘。
/// 打开之后才开始测这几样——卡顿、帧间隔、手势顺不顺、启动耗时、点歌到出声、内存警告、电量。
/// 关掉时折成一段人话小结（`summaryText()`），原始日志留在 run.log 里备查。
///
/// 为什么要有开关：这套东西本质上属于开发者工具。日常主力机上让它常驻，
/// 既多花电又多写盘，普通用户也不会愿意。所以默认关，要查的时候再开。
final class DiagnosticsPerf: NSObject {

    static let shared = DiagnosticsPerf()
    /// 开关存这个 key，设置页和诊断页读写同一处
    static let recordingKey = "trla.diag.recording"

    /// 卡顿阈值：主线程一次没能刷新超过这个时长就算「卡了」
    private static let hitchMS: Double = 150
    /// 超过这个间隔就不算帧，算「停顿」（锁屏 / 切后台 / 系统弹窗把 display link 停了）
    private static let pauseMS: Double = 1000

    private(set) var isRecording = UserDefaults.standard.bool(forKey: DiagnosticsPerf.recordingKey)
    private(set) var startedAt: Date?

    // —— 帧与卡顿 ——
    private var frames = 0
    private var slowFrames = 0     // > 30ms，掉到 30fps 以内
    private var badFrames = 0      // > 50ms，明显顿一下
    private var hitches = 0        // > 150ms，够得上卡顿
    private var pauses = 0         // > 1000ms，是停下来没采，不算卡顿
    private var worstHitchMS = 0
    private var worstHitchPage = ""

    // —— 手势 ——
    private var gestureCount = 0
    private var worstGestureMS = 0
    private var worstGestureName = ""
    private var gestureDepth = 0
    private var gestureName = ""
    private var gestureWorst = 0
    private var gestureFrames = 0
    private var gestureStart: CFTimeInterval = 0

    // —— 其它 ——
    private var memoryWarnings = 0
    private var batteryStart: Float = -1
    private var batteryEnd: Float = -1
    private var launchMS = 0
    private var lastPlayMS: Int = -1
    private var worstPlayMS = 0
    private var playRequestedAt: Date?
    private var page = "首页"

    private var link: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    private static var launchTick: CFTimeInterval = 0
    private let lock = NSLock()

    private override init() {
        super.init()
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(onMemoryWarning),
                                               name: UIApplication.didReceiveMemoryWarningNotification,
                                               object: nil)
        DispatchQueue.main.async { [weak self] in
            UIDevice.current.isBatteryMonitoringEnabled = true
            guard let self, self.isRecording else { return }
            // 上次退出时开关是开着的：直接接着记，别让用户再点一次
            self.start()
        }
    }

    // MARK: - 开关

    func setRecording(_ on: Bool) {
        guard on != isRecording else { return }
        if on {
            isRecording = true
            UserDefaults.standard.set(true, forKey: Self.recordingKey)
            start()
        } else {
            // 顺序不能反：写盘本身受 isRecording 管，先把它关了小结就落不下来了。
            // 所以先写小结、再关记录、最后才存开关。
            stop()
            isRecording = false
            UserDefaults.standard.set(false, forKey: Self.recordingKey)
        }
    }

    private func start() {
        guard startedAt == nil, link == nil else { return }
        startedAt = Date()
        batteryStart = UIDevice.current.batteryLevel
        lastTick = 0
        let l = CADisplayLink(target: self, selector: #selector(tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
        Diagnostics.shared.beginRecordingSession()
    }

    private func stop() {
        link?.invalidate()
        link = nil
        lastTick = 0
        batteryEnd = UIDevice.current.batteryLevel
        // 小结是这段记录的结论：先写进日志尾部，再画停止分界线
        Diagnostics.log("性能", "停止记录\n" + summaryText())
        Diagnostics.shared.endRecordingSession()
    }

    // MARK: - 每帧

    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        defer { lastTick = now }
        guard lastTick > 0 else { return }
        let ms = (now - lastTick) * 1000
        guard ms > 0 else { return }

        // 锁屏 / 切后台 / 系统弹窗 / 来电时 CADisplayLink 会停下来，
        // 回前台第一帧的间隔可能是几十秒。那是「停顿」，不是「卡顿」——
        // 0.86.4 的实机日志里就这么记出过一次「最重卡顿 80744ms」，纯属误报。
        if ms > Self.pauseMS {
            lock.lock()
            pauses += 1
            lock.unlock()
            return
        }

        lock.lock()
        frames += 1
        if ms > Self.hitchMS {
            hitches += 1
            if Int(ms) > worstHitchMS {
                worstHitchMS = Int(ms)
                worstHitchPage = page
            }
        }
        if ms > 50 {
            badFrames += 1
        } else if ms > 30 {
            slowFrames += 1
        }
        if gestureDepth > 0 {
            gestureFrames += 1
            if Int(ms) > gestureWorst { gestureWorst = Int(ms) }
        }
        lock.unlock()
    }

    // MARK: - 当前在哪一页（卡顿时好归因）

    func setPage(_ name: String) {
        lock.lock()
        page = name
        lock.unlock()
    }

    // MARK: - 手势

    /// 拖动开始。嵌套也没关系（外层 sheet 套内层列表），只在最外层记一次。
    func beginGesture(_ name: String) {
        guard isRecording else { return }
        lock.lock()
        gestureDepth += 1
        if gestureDepth == 1 {
            gestureName = name
            gestureWorst = 0
            gestureFrames = 0
            gestureStart = CACurrentMediaTime()
        }
        lock.unlock()
    }

    /// 拖动结束：把这一把的时长、帧数、最差帧记下来。
    /// 「右滑关弹窗会不会抖」就靠这行数据判，不靠手感。
    @discardableResult
    func endGesture() -> String? {
        guard isRecording else { return nil }
        lock.lock()
        gestureDepth = max(0, gestureDepth - 1)
        guard gestureDepth == 0 else {
            lock.unlock()
            return nil
        }
        let name = gestureName
        let worst = gestureWorst
        let count = gestureFrames
        let span = Int((CACurrentMediaTime() - gestureStart) * 1000)
        gestureCount += 1
        if worst > worstGestureMS {
            worstGestureMS = worst
            worstGestureName = name
        }
        lock.unlock()

        let text = "\(name)：\(span)ms / \(count) 帧，最差帧 \(worst)ms"
        Diagnostics.log("手势", text)
        return text
    }

    // MARK: - 内存与电量

    @objc private func onMemoryWarning() {
        lock.lock()
        memoryWarnings += 1
        let count = memoryWarnings
        lock.unlock()
        Diagnostics.error("内存", "收到内存警告（本次第 \(count) 次）")
    }

    // MARK: - 启动与出声

    /// App 一进来就调（`MusicBoxApp.init`），用来量「进程起来 → 首帧」。
    static func markAppLaunch() {
        launchTick = CACurrentMediaTime()
    }

    /// 首屏真正画出来的时刻（RootView.onAppear）
    func markFirstFrame() {
        guard Self.launchTick > 0, launchMS == 0 else { return }
        launchMS = Int((CACurrentMediaTime() - Self.launchTick) * 1000)
        Diagnostics.log("性能", "冷启动到首帧 \(launchMS)ms")
    }

    /// 点歌那一刻
    func markPlayRequested() {
        guard isRecording else { return }
        lock.lock()
        playRequestedAt = Date()
        lock.unlock()
    }

    /// AVPlayer 真的开始出声时（timeControlStatus == .playing）
    func markFirstSound() {
        guard isRecording else { return }
        lock.lock()
        let requested = playRequestedAt
        playRequestedAt = nil
        lock.unlock()
        guard let requested else { return }
        let ms = Int(Date().timeIntervalSince(requested) * 1000)
        lastPlayMS = ms
        if ms > worstPlayMS { worstPlayMS = ms }
        Diagnostics.log("性能", "点歌到出声 \(ms)ms")
    }

    // MARK: - 小结

    var elapsedMinutes: Int {
        guard let s = startedAt else { return 0 }
        return max(0, Int(Date().timeIntervalSince(s) / 60))
    }

    /// 这一段记录的体检小结：给老板看的，不是给日志看的
    func summaryText() -> String {
        lock.lock()
        let started = startedAt
        let nFrames = frames
        let nSlow = slowFrames
        let nBad = badFrames
        let nHitch = hitches
        let nPause = pauses
        let worstHitch = worstHitchMS
        let worstHitchAt = worstHitchPage
        let nGesture = gestureCount
        let worstGesture = worstGestureMS
        let worstGestureAt = worstGestureName
        let nWarn = memoryWarnings
        let bStart = batteryStart
        let bEnd = batteryEnd
        let launch = launchMS
        let lastPlay = lastPlayMS
        let worstPlay = worstPlayMS
        lock.unlock()

        guard let started else {
            return "还没记录过。打开「详细诊断」才开始采集，平时一个字节都不写。"
        }

        let minutes = Int(Date().timeIntervalSince(started) / 60)
        let span = minutes >= 60
            ? "\(minutes / 60) 小时 \(minutes % 60) 分"
            : "\(max(1, minutes)) 分钟"

        var lines: [String] = ["记录时长 \(span)"]

        if nFrames > 0 {
            let janky = Double(nSlow + nBad) / Double(nFrames) * 100
            lines.append("帧 \(nFrames) 帧 · 卡顿 \(nHitch) 次（最重 \(worstHitch)ms"
                         + (worstHitchAt.isEmpty ? "" : "，在\(worstHitchAt)") + "）· "
                         + "30ms 以上的帧 \(String(format: "%.1f", janky))%"
                         + (nPause > 0 ? " · 停顿 \(nPause) 次（锁屏/切后台，不算卡）" : ""))
        } else {
            lines.append("这一轮没采到帧（打开记录后一次都没到前台）")
        }

        if launch > 0 { lines.append("冷启动到首帧 \(launch)ms") }
        if lastPlay >= 0 {
            lines.append("点歌到出声 最近 \(lastPlay)ms · 最慢 \(worstPlay)ms")
        }
        if nGesture > 0 {
            lines.append("手势 \(nGesture) 次 · 最差一把最慢帧 \(worstGesture)ms（\(worstGestureAt)）")
        }
        if nWarn > 0 { lines.append("收到内存警告 \(nWarn) 次") }
        if bStart >= 0, bEnd >= 0 {
            lines.append(String(format: "电量 %.0f%% → %.0f%%", bStart * 100, bEnd * 100))
        }
        return lines.joined(separator: "\n")
    }

    /// 清空日志时一起清零
    func reset() {
        lock.lock()
        frames = 0
        slowFrames = 0
        badFrames = 0
        hitches = 0
        pauses = 0
        worstHitchMS = 0
        worstHitchPage = ""
        gestureCount = 0
        worstGestureMS = 0
        worstGestureName = ""
        gestureDepth = 0
        gestureWorst = 0
        gestureFrames = 0
        memoryWarnings = 0
        batteryStart = -1
        batteryEnd = -1
        launchMS = 0
        lastPlayMS = -1
        worstPlayMS = 0
        playRequestedAt = nil
        // 正记着的时候清空，就当成从这一刻重新开始，别把总时长也一起抹掉
        startedAt = isRecording ? Date() : nil
        lock.unlock()
    }
}

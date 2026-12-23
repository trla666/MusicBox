import Foundation

/// 启动时的静默自检。
///
/// 它不跑「全链路」（那要发网络请求，费流量也费电，还会和用户正在做的事抢带宽），
/// 只花几百毫秒查本地环境有没有坏：音源脚本在不在、目录还能不能写、
/// 上次的播放状态读不读得出来、磁盘还剩多少。
///
/// 结果只放在这里 —— 设置页和诊断页读它标红，不弹窗、不打断。
/// 等哪天真的播不出来，打开诊断就能直接看到是哪一环先坏的，不用猜。
final class StartupCheck: ObservableObject {

    static let shared = StartupCheck()

    struct Item: Identifiable {
        let id: String
        let title: String
        let ok: Bool
        let detail: String
    }

    @Published private(set) var items: [Item] = []
    @Published private(set) var finished = false
    @Published private(set) var ranAt: Date?

    private init() {}

    var problems: [Item] { items.filter { !$0.ok } }
    var isHealthy: Bool { finished && problems.isEmpty }

    /// 一句话结论，给设置页那行小字用
    var shortLine: String {
        if !finished { return "启动自检中…" }
        if problems.isEmpty { return "启动自检正常" }
        return "启动自检发现 \(problems.count) 项异常"
    }

    /// 启动 1.5 秒后再跑：避开首屏渲染和启动动画，别让自检跟首屏抢线程
    func scheduleQuiet() {
        guard ranAt == nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.run()
        }
    }

    func run() {
        guard !finished else { return }

        var list: [Item] = []

        // ① 音源脚本：一个都没有，等于这个 App 只剩本地播放
        let scriptCount = SourceEngine.shared.scripts.count
        list.append(Item(id: "scripts",
                         title: "音源脚本",
                         ok: scriptCount > 0,
                         detail: scriptCount > 0 ? "已加载 \(scriptCount) 个" : "一个都没加载，在线歌全放不了"))

        // ② 文档目录可写：歌库、歌单、播放记录都落在这儿
        list.append(Item(id: "documents",
                         title: "数据目录",
                         ok: Self.canWrite(AppPaths.documentsDir),
                         detail: Self.canWrite(AppPaths.documentsDir)
                            ? "可读写"
                            : "写不进去，歌单和收藏可能存不下"))

        // ③ 音乐目录可写：下载功能依赖它
        let musicDir = LibraryStore.shared.musicDir
        list.append(Item(id: "music",
                         title: "下载目录",
                         ok: Self.canWrite(musicDir),
                         detail: Self.canWrite(musicDir) ? "可读写" : "写不进去，下载会失败"))

        // ④ 上次的播放状态：坏了说明上一版写到一半被杀，不影响使用但要说一声
        let stateURL = AppPaths.documentsDir.appendingPathComponent("player-state.json")
        if FileManager.default.fileExists(atPath: stateURL.path) {
            var readable = false
            if let data = try? Data(contentsOf: stateURL),
               (try? JSONSerialization.jsonObject(with: data)) != nil {
                readable = true
            }
            list.append(Item(id: "state",
                             title: "上次播放进度",
                             ok: readable,
                             detail: readable ? "可读取" : "文件损坏，这次会从空白开始"))
        }

        // ⑤ 磁盘余量：低于 500MB 就提前说，别等下载到一半失败
        if let free = Self.freeBytes() {
            let ok = free > 500 * 1024 * 1024
            list.append(Item(id: "disk",
                             title: "剩余空间",
                             ok: ok,
                             detail: ok ? CacheStore.human(Int(free)) : "只剩 \(CacheStore.human(Int(free)))，下载可能失败"))
        }

        items = list
        ranAt = Date()
        finished = true

        for item in list where !item.ok {
            Diagnostics.error("启动自检", "\(item.title)：\(item.detail)")
        }
        Diagnostics.log("启动自检", list.isEmpty ? "无检查项" : "\(list.count) 项完成，异常 \(list.filter { !$0.ok }.count) 处")
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "trla.startupCheck.at")
    }

    // MARK: - 小工具

    /// 真写一次再删掉：只查 isWritableFile 在沙盒里经常骗人
    private static func canWrite(_ dir: URL) -> Bool {
        let probe = dir.appendingPathComponent(".trla-health")
        do {
            try Data("ok".utf8).write(to: probe, options: .atomic)
            try? FileManager.default.removeItem(at: probe)
            return true
        } catch {
            return false
        }
    }

    private static func freeBytes() -> Int64? {
        guard let values = try? AppPaths.documentsDir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let bytes = values.volumeAvailableCapacityForImportantUsage else { return nil }
        return Int64(bytes)
    }
}

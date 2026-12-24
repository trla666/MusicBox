import SwiftUI

@main
struct MusicBoxApp: App {

    /// 退到后台就算正常收尾；下次启动若发现上次没走到这一步，诊断页会直接说「上次异常退出」
    @Environment(\.scenePhase) private var scenePhase

    /// 外观：默认深色，设置页可切成浅色或跟随系统
    @AppStorage(TrlaAppearance.defaultsKey) private var appearanceRaw = TrlaAppearance.dark.rawValue

    private var scheme: ColorScheme? {
        (TrlaAppearance(rawValue: appearanceRaw) ?? .dark).scheme
    }

    init() {
        // 启动计时从这一行开始，后面「冷启动到首帧」用得到
        DiagnosticsPerf.markAppLaunch()
        // 先握手一次诊断日志，保证启动就有会话头，崩溃时有地方写
        Diagnostics.log("启动", "App 初始化完成")
        // 网络封面缓存超上限就清一次。只在这里做一次，不设定时任务——省电，也不会听着歌被清。
        CacheStore.enforceLimitIfNeeded()
        // 边播边存里三个月没再播过的，启动清一遍。常听的每次播都会刷新修改时间，不会被误删。
        PlayCache.shared.pruneStale(days: 90)

        // 静默自检：1.5 秒后跑，只查本地环境，不弹窗，结果进诊断页
        StartupCheck.shared.scheduleQuiet()

        // 音源脚本要多数字段是「歌曲 ID」而不是歌名，跨平台时得先换一个出来。
        // 装配在这里，SourceEngine 就不必依赖搜索服务
        SourceEngine.shared.songIDResolver = { source, title, artist, done in
            guard source == "wy" else {
                // 其他平台的换 ID 走播放链路那套（跨源换网易云），检测这里先不硬凑
                done(nil)
                return
            }
            MusicSearchService.shared.findNeteaseID(title: title, artist: artist) { id, _ in
                done(id)
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(LibraryStore.shared)
                .environmentObject(PlayerEngine.shared)
                .preferredColorScheme(scheme)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background {
                        Diagnostics.shared.markCleanExit()
                        // 写盘是节流的，进后台先把攒着的改动落一次，别丢
                        LibraryStore.shared.saveImmediately()
                    }
                }
                // 锁屏 / 灵动岛的卡点回来走 trla://nowplaying：
                // 这里接住，让根视图把播放页掀开，落在"刚才在放的那首"上
                .onOpenURL { url in
                    guard url.scheme == "trla" else { return }
                    Diagnostics.log("外部打开", url.absoluteString)
                    NotificationCenter.default.post(name: .trlaOpenPlayer, object: nil)
                }
        }
    }
}

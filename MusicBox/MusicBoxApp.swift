import SwiftUI

@main
struct MusicBoxApp: App {

    init() {
        // 先握手一次诊断日志，保证启动就有会话头，崩溃时有地方写
        Diagnostics.log("启动", "App 初始化完成")
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(LibraryStore.shared)
                .environmentObject(PlayerEngine.shared)
                .preferredColorScheme(.dark)
        }
    }
}

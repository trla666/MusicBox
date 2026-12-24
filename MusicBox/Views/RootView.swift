import SwiftUI
import UIKit

extension Notification.Name {
    /// 从发现页的引导卡跳到「我的 → 音源管理」
    static let trlaOpenScripts = Notification.Name("trla.openScripts")
    /// 从任何地方跳回「发现」页
    static let trlaOpenDiscover = Notification.Name("trla.openDiscover")
    /// 从设置页的行跳到别的标签页（userInfo["index"] = MainTab.rawValue）
    static let trlaOpenTab = Notification.Name("trla.openTab")
    /// 从锁屏 / 灵动岛点封面回到 App 时，直接把播放页掀起来
    static let trlaOpenPlayer = Notification.Name("trla.openPlayer")
    /// 首页顶部那颗搜索框：把全屏搜索页推上来
    static let trlaOpenSearch = Notification.Name("trla.openSearch")
}

struct RootView: View {
    // 这里故意不观察 player：PlayerEngine 的 currentTime 每 0.25 秒变一次，
    // 一旦这里订阅了，整屏背景渐变 + 所有玻璃卡片每秒要重绘 4次，
    // 看起来就是「闪眼睛」。进度只让 MiniPlayerView / 播放页自己去订阅。
    @EnvironmentObject private var library: LibraryStore

    @State private var tab: MainTab = .home
    /// 访问过的标签页留在视图树里：切回来不重新拉数据、滚动位置也还在。
    /// 没访问过的页面不实例化，首帧只渲染发现页。
    @State private var visited: Set<MainTab> = [.home]
    @Namespace private var tabNamespace
    /// 冷启动从启动屏的底色淡入，避免"啪一下"出现内容
    @State private var appeared = false
    /// 全屏搜索：搜索不是"一个地方"，是一个动作，所以它不该占 tab
    @State private var showSearch = false
    /// 音源脚本：唯一救急入口，从「我的」页和首页引导卡都能到
    @State private var showScripts = false

    /// 底栏三个去处。收藏/下载合进「我的」，设置收进「我的」右上角齿轮。
    enum MainTab: Int, CaseIterable {
        case home, fm, mine

        var title: String {
            switch self {
            case .home: return "首页"
            case .fm: return "FM"
            case .mine: return "我的"
            }
        }

        /// 未选中走描边版、选中走实心版，这是 iOS 自己的做法，比一直是实心更精细
        func icon(selected: Bool) -> String {
            switch self {
            case .home: return selected ? "house.fill" : "house"
            case .fm: return selected ? "radio.fill" : "radio"
            case .mine: return selected ? "person.crop.circle.fill" : "person.crop.circle"
            }
        }
    }

    var body: some View {
        ZStack {
            background

            VStack(spacing: 0) {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                // FM 页自己就是一张大播放卡，再叠一条迷你条就是同一个信息说两遍
                if tab != .fm {
                    MiniPlayerView()
                }

                tabBar
            }
        }
        .opacity(appeared ? 1 : 0)
        .toastLayer()
        .onAppear {
            withAnimation(.easeOut(duration: 0.32)) { appeared = true }
            // 首屏画出来了：这是「冷启动到首帧」的终点（详细诊断开着才记）
            DiagnosticsPerf.shared.markFirstFrame()
            DiagnosticsPerf.shared.setPage(tab.title)
            // 推荐索引是后台慢活：表现在启动时就悄悄开始建，
            // 等用户真进 FM 时同框候选已经躺在内存里了
            FMSimilarity.shared.prepare()
        }
        .onChange(of: tab) { _, newTab in
            // 卡顿归因要看是在哪一页卡的
            DiagnosticsPerf.shared.setPage(newTab.title)
        }
        .fullScreenCover(isPresented: $showSearch) {
            SearchPageView(onClose: { showSearch = false })
                .environmentObject(library)
                .environmentObject(PlayerEngine.shared)
        }
        .sheet(isPresented: $showScripts) {
            SourceScriptsView()
                .swipeBackToDismiss()
        }
        .onReceive(NotificationCenter.default.publisher(for: .trlaOpenSearch)) { _ in
            showSearch = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .trlaOpenScripts)) { _ in
            visited.insert(.mine)
            withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                tab = .mine
            }
            // 等一格再掀 sheet：同一个 runloop 里既切页又弹 sheet，转场会打架
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                showScripts = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .trlaOpenDiscover)) { _ in
            visited.insert(.home)
            withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                tab = .home
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .trlaOpenTab)) { note in
            guard let raw = note.userInfo?["index"] as? Int,
                  let target = MainTab(rawValue: raw) else { return }
            // 没访问过的页面不在视图树里，先登记再切，否则切过去是空白
            visited.insert(target)
            withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                tab = target
            }
        }
    }

    private var background: some View {
        ZStack {
            Trla.backdrop

            // 顶部彩色辉光：以前是 Circle + blur(120)，每帧重算高斯模糊，
            // 内容一滚动就跟着闪。换成 RadialGradient，观感几乎一样，成本接近零。
            RadialGradient(
                colors: [Trla.accent2.opacity(0.20), Trla.accent2.opacity(0.0)],
                center: UnitPoint(x: 0.22, y: 0.06),
                startRadius: 8,
                endRadius: 300
            )

            RadialGradient(
                colors: [Trla.accent.opacity(0.14), Trla.accent.opacity(0.0)],
                center: UnitPoint(x: 0.88, y: 0.10),
                startRadius: 6,
                endRadius: 270
            )
        }
        .ignoresSafeArea()
    }

    @ViewBuilder
    private var content: some View {
        ZStack {
            if visited.contains(.home) {
                DiscoverView().tabPage(tab == .home)
            }
            if visited.contains(.fm) {
                FMView(isActive: tab == .fm).tabPage(tab == .fm)
            }
            if visited.contains(.mine) {
                LikedView().tabPage(tab == .mine)
            }
        }
    }

    private var tabBar: some View {
        HStack(spacing: 2) {
            ForEach(MainTab.allCases, id: \.rawValue) { item in
                let selected = tab == item
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    visited.insert(item)
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.80)) {
                        tab = item
                    }
                } label: {
                    VStack(spacing: 3.5) {
                        Image(systemName: item.icon(selected: selected))
                            .font(.system(size: 18, weight: .semibold))
                            .scaleEffect(selected ? 1.06 : 1.0)
                            .shadow(color: selected ? Trla.accent.opacity(0.28) : .clear,
                                    radius: 5, x: 0, y: 1)
                        Text(item.title)
                            .font(.system(size: 10, weight: selected ? .bold : .semibold))
                    }
                    .foregroundStyle(selected ? Trla.accent : Trla.ink3)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background {
                        if selected {
                            ZStack {
                                // 淡红玻璃胶囊：红色只压在图标上，底色留通透
                                RoundedRectangle(cornerRadius: 17, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: [Trla.accent.opacity(0.20), Trla.accent.opacity(0.08)],
                                            startPoint: .top, endPoint: .bottom
                                        )
                                    )
                                RoundedRectangle(cornerRadius: 17, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            stops: [
                                                .init(color: Color.white.opacity(0.20), location: 0.00),
                                                .init(color: Color.white.opacity(0.00), location: 1.00)
                                            ],
                                            startPoint: .top, endPoint: .bottom
                                        )
                                    )
                                RoundedRectangle(cornerRadius: 17, style: .continuous)
                                    .strokeBorder(Trla.accent.opacity(0.30), lineWidth: 0.9)
                            }
                            .shadow(color: Trla.accent.opacity(0.18), radius: 8, x: 0, y: 3)
                            .matchedGeometryEffect(id: "tabPill", in: tabNamespace)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableIcon(scale: 0.94, dim: 0.8))
            }
        }
        .padding(6)
        // 只剩三个去处，整条撑满反而空旷；收窄到 380 居中，胶囊才像一枚印章
        .frame(maxWidth: 380)
        // 底栏和上面的迷你条统一走真毛玻璃档，两块才像同一套材质
        .glassPanel(radius: 28)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 14)
        .padding(.bottom, 6)
    }
}

private extension View {
    /// 标签页的显示 / 隐藏：隐藏的页面留在内存里保状态，但不吃点击、不响应手势
    func tabPage(_ active: Bool) -> some View {
        self
            .opacity(active ? 1 : 0)
            .allowsHitTesting(active)
            .disabled(!active)
    }
}

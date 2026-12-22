import SwiftUI
import UIKit

extension Notification.Name {
    /// 从发现页的引导卡跳到「设置 → 音源脚本」
    static let trlaOpenScripts = Notification.Name("trla.openScripts")
    /// 从任何地方跳回「发现」页
    static let trlaOpenDiscover = Notification.Name("trla.openDiscover")
}

struct RootView: View {
    // 这里故意不观察 player：PlayerEngine 的 currentTime 每 0.25 秒变一次，
    // 一旦这里订阅了，整屏背景渐变 + 所有玻璃卡片每秒要重绘 4次，
    // 看起来就是「闪眼睛」。进度只让 MiniPlayerView / 播放页自己去订阅。
    @State private var tab: MainTab = .home
    /// 访问过的标签页留在视图树里：切回来不重新拉数据、滚动位置也还在。
    /// 没访问过的页面不实例化，首帧只渲染发现页。
    @State private var visited: Set<MainTab> = [.home]
    @Namespace private var tabNamespace
    /// 冷启动从启动屏的底色淡入，避免"啪一下"出现内容
    @State private var appeared = false

    enum MainTab: Int, CaseIterable {
        case home, search, library, downloads, settings

        var title: String {
            switch self {
            case .home: return "发现"
            case .search: return "搜索"
            case .library: return "收藏"
            case .downloads: return "下载"
            case .settings: return "设置"
            }
        }

        var icon: String {
            switch self {
            case .home: return "square.stack.3d.up.fill"
            case .search: return "magnifyingglass"
            case .library: return "heart.fill"
            case .downloads: return "arrow.down.circle.fill"
            case .settings: return "gearshape.fill"
            }
        }
    }

    var body: some View {
        ZStack {
            background

            VStack(spacing: 0) {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                MiniPlayerView()

                tabBar
            }
        }
        .opacity(appeared ? 1 : 0)
        .toastLayer()
        .onAppear {
            withAnimation(.easeOut(duration: 0.32)) { appeared = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: .trlaOpenScripts)) { _ in
            withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                tab = .settings
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .trlaOpenDiscover)) { _ in
            withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                tab = .home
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
            if visited.contains(.search) {
                SearchPageView().tabPage(tab == .search)
            }
            if visited.contains(.library) {
                LikedView().tabPage(tab == .library)
            }
            if visited.contains(.downloads) {
                DownloadsView().tabPage(tab == .downloads)
            }
            if visited.contains(.settings) {
                SettingsPageView().tabPage(tab == .settings)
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
                        Image(systemName: item.icon)
                            .font(.system(size: 17, weight: .semibold))
                            .scaleEffect(selected ? 1.05 : 1.0)
                        Text(item.title)
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(selected ? Trla.bg0.opacity(0.86) : Trla.w(0.45))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background {
                        if selected {
                            ZStack {
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: [Trla.ink, Trla.ink.opacity(0.88)],
                                            startPoint: .top, endPoint: .bottom
                                        )
                                    )
                                // 选中态带一丝主题色，避免纯白的硬
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(Trla.accent.opacity(0.09))
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(Trla.ink.opacity(0.10), lineWidth: 0.8)
                            }
                            .shadow(color: Color.black.opacity(0.26), radius: 8, x: 0, y: 4)
                            .matchedGeometryEffect(id: "tabPill", in: tabNamespace)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(6)
        // 底栏常驻且上方一直在滚，frosted 的 ultraThinMaterial 每帧都要重算；
        // 换实色档几乎看不出差别，但滚动成本和"透上去发灰"的观感问题一起没了
        .liquidGlass(radius: 26)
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

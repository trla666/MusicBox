import SwiftUI
import UIKit

extension Notification.Name {
    /// 从发现页的引导卡跳到「设置 → 音源脚本」
    static let trlaOpenScripts = Notification.Name("trla.openScripts")
    /// 从任何地方跳回「发现」页
    static let trlaOpenDiscover = Notification.Name("trla.openDiscover")
    /// 从设置页的行跳到别的标签页（userInfo["index"] = MainTab.rawValue）
    static let trlaOpenTab = Notification.Name("trla.openTab")
    /// 从锁屏 / 灵动岛点封面回到 App 时，直接把播放页掀起来
    static let trlaOpenPlayer = Notification.Name("trla.openPlayer")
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
            case .home: return "首页"
            case .search: return "搜索"
            case .library: return "收藏"
            case .downloads: return "下载"
            case .settings: return "设置"
            }
        }

        /// 未选中走描边版、选中走实心版，这是 iOS 自己的做法，比一直是实心更精细
        func icon(selected: Bool) -> String {
            switch self {
            case .home: return selected ? "house.fill" : "house"
            case .search: return "magnifyingglass"
            case .library: return selected ? "heart.fill" : "heart"
            case .downloads: return selected ? "arrow.down.circle.fill" : "arrow.down.circle"
            case .settings: return selected ? "gearshape.fill" : "gearshape"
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
        // 底栏和上面的迷你条统一走真毛玻璃档，两块才像同一套材质
        .glassPanel(radius: 28)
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

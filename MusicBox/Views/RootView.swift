import SwiftUI

extension Notification.Name {
    /// 从发现页的引导卡跳到「设置 → 音源脚本」
    static let trlaOpenScripts = Notification.Name("trla.openScripts")
    /// 从任何地方跳回「发现」页
    static let trlaOpenDiscover = Notification.Name("trla.openDiscover")
}

struct RootView: View {
    @EnvironmentObject private var player: PlayerEngine
    @State private var tab: MainTab = .home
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
                    .id(tab)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .offset(x: 12)),
                        removal: .opacity
                    ))

                MiniPlayerView()
                    .animation(.spring(response: 0.42, dampingFraction: 0.86),
                               value: player.currentSong?.id)

                tabBar
            }
        }
        .opacity(appeared ? 1 : 0)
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
        switch tab {
        case .home:
            DiscoverView()
        case .search:
            SearchPageView()
        case .library:
            LikedView()
        case .downloads:
            DownloadsView()
        case .settings:
            SettingsPageView()
        }
    }

    private var tabBar: some View {
        HStack(spacing: 2) {
            ForEach(MainTab.allCases, id: \.rawValue) { item in
                let selected = tab == item
                Button {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.80)) {
                        tab = item
                    }
                } label: {
                    VStack(spacing: 3.5) {
                        Image(systemName: item.icon)
                            .font(.system(size: 17, weight: .semibold))
                            .scaleEffect(selected ? 1.05 : 1.0)
                        Text(item.title)
                            .font(.system(size: 9.5, weight: .semibold))
                    }
                    .foregroundStyle(selected ? Color.black.opacity(0.86) : Trla.ink3)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background {
                        if selected {
                            ZStack {
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: [Color.white.opacity(0.97), Color.white.opacity(0.82)],
                                            startPoint: .top, endPoint: .bottom
                                        )
                                    )
                                // 选中态带一丝主题色，避免纯白的硬
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(Trla.accent.opacity(0.09))
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.85), lineWidth: 0.8)
                            }
                            .shadow(color: Color.black.opacity(0.30), radius: 9, x: 0, y: 4)
                            .matchedGeometryEffect(id: "tabPill", in: tabNamespace)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(6)
        .liquidGlass(radius: 26, frosted: true)
        .padding(.horizontal, 14)
        .padding(.bottom, 6)
    }
}

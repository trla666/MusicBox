import SwiftUI

struct RootView: View {
    @State private var tab: MainTab = .home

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
            case .home: return "square.stack.fill"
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
    }

    private var background: some View {
        LinearGradient(
            colors: [Color(red: 0.055, green: 0.055, blue: 0.075),
                     Color(red: 0.018, green: 0.018, blue: 0.028)],
            startPoint: .top,
            endPoint: .bottom
        )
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
        HStack(spacing: 0) {
            ForEach(MainTab.allCases, id: \.rawValue) { item in
                Button {
                    withAnimation(.snappy(duration: 0.25)) { tab = item }
                } label: {
                    VStack(spacing: 5) {
                        Image(systemName: item.icon)
                            .font(.system(size: 19, weight: .semibold))
                        Text(item.title)
                            .font(.system(size: 10, weight: .medium))
                    }
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(tab == item ? Color.white : Color.white.opacity(0.38))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 6)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }
}

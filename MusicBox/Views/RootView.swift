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
            PlaceholderView(title: "发现",
                            subtitle: "推荐、歌单广场和最近添加会出现在这里",
                            symbol: "square.stack")
        case .search:
            PlaceholderView(title: "搜索",
                            subtitle: "音源接好之后，这里就能搜歌了",
                            symbol: "magnifyingglass")
        case .library:
            PlaceholderView(title: "收藏",
                            subtitle: "喜欢的歌和自建歌单",
                            symbol: "heart")
        case .downloads:
            PlaceholderView(title: "下载",
                            subtitle: "离线的歌曲、封面和歌词",
                            symbol: "arrow.down.circle")
        case .settings:
            PlaceholderView(title: "设置",
                            subtitle: "音源、缓存与数据备份",
                            symbol: "gearshape")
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

struct PlaceholderView: View {
    let title: String
    let subtitle: String
    let symbol: String

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 46, weight: .light))
                .foregroundStyle(Color.white.opacity(0.22))

            Text(title)
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(.white)

            Text(subtitle)
                .font(.system(size: 14))
                .foregroundStyle(Color.white.opacity(0.4))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

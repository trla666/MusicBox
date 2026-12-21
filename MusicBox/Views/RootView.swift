import SwiftUI

struct RootView: View {
    @State private var tab: MainTab = .home

    enum MainTab: Int, CaseIterable {
        case home, search, library, downloads, settings

        var title: String {
            switch self {
            case .home: return "资料库"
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
            colors: [Color(red: 0.06, green: 0.06, blue: 0.09),
                     Color(red: 0.02, green: 0.02, blue: 0.04)],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
    }

    @ViewBuilder
    private var content: some View {
        switch tab {
        case .home:
            PlaceholderView(title: "资料库",
                            subtitle: "最近播放和你的歌单会出现在这里",
                            symbol: "square.stack.3d.up.fill")
        case .search:
            PlaceholderView(title: "搜索",
                            subtitle: "接入你的音源后即可在线找歌",
                            symbol: "magnifyingglass")
        case .library:
            PlaceholderView(title: "收藏",
                            subtitle: "本地与在线收藏统一管理",
                            symbol: "heart.fill")
        case .downloads:
            PlaceholderView(title: "下载",
                            subtitle: "离线缓存的歌曲都在这里",
                            symbol: "arrow.down.circle.fill")
        case .settings:
            PlaceholderView(title: "设置",
                            subtitle: "音源、缓存与外观",
                            symbol: "gearshape.fill")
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
                            .font(.system(size: 17, weight: .semibold))
                        Text(item.title)
                            .font(.system(size: 10, weight: .medium))
                    }
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(tab == item ? Color.white : Color.white.opacity(0.42))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 11)
        .padding(.horizontal, 10)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
        .padding(.horizontal, 18)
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
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(Color.white.opacity(0.22))
            Text(title)
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(.white)
            Text(subtitle)
                .font(.system(size: 14))
                .foregroundStyle(Color.white.opacity(0.45))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
        }
    }
}

#Preview {
    RootView()
}

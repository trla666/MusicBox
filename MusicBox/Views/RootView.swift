import SwiftUI

struct RootView: View {
    @State private var tab: MainTab = .home
    @State private var showSearch = false

    enum MainTab: Int, CaseIterable {
        case home, mine, settings

        var title: String {
            switch self {
            case .home: return "首页"
            case .mine: return "我的"
            case .settings: return "设置"
            }
        }

        var icon: String {
            switch self {
            case .home: return "house.fill"
            case .mine: return "person.fill"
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

                MiniPlayerBar()

                bottomBar
            }
        }
        .sheet(isPresented: $showSearch) {
            SearchView()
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
            HomeView()
        case .mine:
            MineView()
        case .settings:
            SettingsView()
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 0) {
                ForEach(MainTab.allCases, id: \.rawValue) { item in
                    Button {
                        withAnimation(.snappy(duration: 0.25)) { tab = item }
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: item.icon)
                                .font(.system(size: 18, weight: .semibold))
                            Text(item.title)
                                .font(.system(size: 10, weight: .medium))
                        }
                        .frame(maxWidth: .infinity)
                        .foregroundStyle(tab == item ? Color.white : Color.white.opacity(0.4))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 8)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))

            Button {
                showSearch = true
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 56)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }
}

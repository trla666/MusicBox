import SwiftUI

/// 首页：最近添加、推荐歌单、歌单广场、全部艺人
struct HomeView: View {
    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 26) {
                userBadge
                recentSection
                recommendSection
                squareSection
                artistSection
                Color.clear.frame(height: 12)
            }
            .padding(.top, 8)
        }
    }

    private var userBadge: some View {
        HStack {
            Text("trla")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.9))
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
            Spacer()
        }
        .padding(.horizontal, 18)
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "最近添加歌曲")
            VStack(spacing: 14) {
                SongRow(title: "蓝色骨头", subtitle: "崔健", tag: "QQ")
                SongRow(title: "雄关漫道 主题歌", subtitle: "董立强, 谭晶, 北京环球音像", tag: "QQ")
            }
            .padding(.horizontal, 18)
        }
    }

    private var recommendSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "推荐歌单")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    PosterCard(title: "跑步音乐：运动必备活力节奏", colors: [.green, .teal])
                    PosterCard(title: "2026抖音热歌（爆火神曲）", colors: [.blue, .indigo])
                    PosterCard(title: "抖音DJ热歌：开车必备神曲", colors: [.red, .orange])
                }
                .padding(.horizontal, 18)
            }
        }
    }

    private var squareSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "歌单广场")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    PosterCard(title: "优质男声，一起沉入独特魅力", colors: [.gray, .black])
                    PosterCard(title: "华语潜力新歌，下一首单曲循环", colors: [.pink, .purple])
                    PosterCard(title: "百位才华横溢的原创词曲歌手", colors: [.orange, .brown])
                }
                .padding(.horizontal, 18)
            }
        }
    }

    private var artistSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "全部艺人")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 18) {
                    ArtistBubble(name: "周杰伦", colors: [.brown, .black])
                    ArtistBubble(name: "林俊杰", colors: [.indigo, .black])
                    ArtistBubble(name: "薛之谦", colors: [.gray, .black])
                    ArtistBubble(name: "陈奕迅", colors: [.teal, .black])
                }
                .padding(.horizontal, 18)
            }
        }
    }
}

/// 我的：收藏、已下载、历史、听歌统计
struct MineView: View {
    @State private var segment: Segment = .playlist

    enum Segment: String, CaseIterable {
        case playlist = "歌单"
        case album = "专辑"
        case artist = "艺人"
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 22) {
                header
                grid
                segmentBar
                libraryList
                Color.clear.frame(height: 12)
            }
            .padding(.top, 8)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Spacer()
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(Color.white.opacity(0.55))
                    .padding(.trailing, 18)
            }
            Text("trla")
                .font(.system(size: 38, weight: .bold))
                .foregroundStyle(.white)
                .padding(.leading, 18)
        }
    }

    private var grid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12),
                            GridItem(.flexible(), spacing: 12)],
                  spacing: 12) {
            IconCard(title: "收藏", subtitle: nil, icon: "heart.fill",
                     tint: Color(red: 1.0, green: 0.42, blue: 0.55))
            IconCard(title: "已下载", subtitle: nil, icon: "arrow.down.circle.fill",
                     tint: Color(red: 0.30, green: 0.78, blue: 0.52))
            IconCard(title: "历史", subtitle: nil, icon: "clock.fill",
                     tint: Color(red: 0.30, green: 0.60, blue: 1.0))
            IconCard(title: "听歌统计", subtitle: "今日 0 分钟", icon: "chart.bar.fill",
                     tint: Color(red: 1.0, green: 0.62, blue: 0.30))
        }
        .padding(.horizontal, 18)
    }

    private var segmentBar: some View {
        HStack {
            HStack(spacing: 0) {
                ForEach(Segment.allCases, id: \.self) { item in
                    Button {
                        withAnimation(.snappy(duration: 0.22)) { segment = item }
                    } label: {
                        Text(item.rawValue)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(segment == item ? Color.black : Color.white.opacity(0.6))
                            .padding(.horizontal, 18)
                            .padding(.vertical, 8)
                            .background {
                                if segment == item {
                                    Capsule().fill(.white)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))

            Spacer()

            Button {
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
    }

    private var libraryList: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.08))
                    .frame(width: 54, height: 54)
                    .overlay(
                        Image(systemName: "music.note")
                            .font(.system(size: 20))
                            .foregroundStyle(Color.white.opacity(0.35))
                    )
                VStack(alignment: .leading, spacing: 3) {
                    Text("我的收藏")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.white)
                    Text("0 首歌曲")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.white.opacity(0.45))
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.25))
            }
            .padding(14)
            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .padding(.horizontal, 18)
    }
}

/// 搜索页
struct SearchView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var keyword: String = ""

    var body: some View {
        ZStack {
            Color(red: 0.05, green: 0.05, blue: 0.07).ignoresSafeArea()
            VStack(spacing: 18) {
                HStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(Color.white.opacity(0.4))
                        TextField("", text: $keyword,
                                  prompt: Text("搜索歌曲、歌手").foregroundStyle(Color.white.opacity(0.35)))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(Color.white.opacity(0.07), in: Capsule())

                    Button("取消") { dismiss() }
                        .foregroundStyle(Color.white.opacity(0.7))
                }
                .padding(.horizontal, 18)

                Spacer()

                VStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 40, weight: .light))
                        .foregroundStyle(Color.white.opacity(0.18))
                    Text("音源接好之后，这里就能搜歌了")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.white.opacity(0.4))
                }

                Spacer()
                Spacer()
            }
            .padding(.top, 12)
        }
    }
}

/// 设置页
struct SettingsView: View {
    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 26) {
                Text("设置")
                    .font(.system(size: 38, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.top, 8)

                group(title: "音源") {
                    row(icon: "antenna.radiowaves.left.and.right", title: "自定义源管理", detail: "未导入")
                    row(icon: "globe", title: "在线音源地址", detail: "未设置")
                }

                group(title: "存储") {
                    row(icon: "internaldrive", title: "缓存占用", detail: "0 MB")
                    row(icon: "arrow.down.circle", title: "下载位置", detail: "应用内")
                }

                group(title: "外观") {
                    row(icon: "circle.lefthalf.filled", title: "主题", detail: "深色")
                    row(icon: "textformat.size", title: "歌词字号", detail: "标准")
                }

                group(title: "关于") {
                    row(icon: "info.circle", title: "版本", detail: "0.1.0")
                }

                Color.clear.frame(height: 12)
            }
        }
    }

    @ViewBuilder
    private func group<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.4))
                .padding(.horizontal, 24)
            VStack(spacing: 0) { content() }
                .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .padding(.horizontal, 18)
        }
    }

    private func row(icon: String, title: String, detail: String) -> some View {
        HStack(spacing: 13) {
            Image(systemName: icon)
                .font(.system(size: 16))
                .foregroundStyle(Color.white.opacity(0.55))
                .frame(width: 26)
            Text(title)
                .font(.system(size: 15))
                .foregroundStyle(.white)
            Spacer()
            Text(detail)
                .font(.system(size: 13))
                .foregroundStyle(Color.white.opacity(0.35))
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.2))
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 15)
    }
}

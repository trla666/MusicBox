import SwiftUI

/// 点播放页的歌手名进来：这位歌手的歌。
/// 不新开接口 —— 直接拿歌手名在**当前音源**上搜一遍，
/// 所以 QQ/酷狗搜来的歌也能顺着歌手继续挖。
struct ArtistSheet: View {
    let artist: String
    let sourceKey: String?

    @EnvironmentObject private var player: PlayerEngine
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var songs: [Song] = []
    @State private var isLoading = true
    @State private var message: String?

    private var platform: MusicSearchService.Platform {
        switch sourceKey {
        case "kw": return .kuwo
        case "tx": return .qq
        case "kg": return .kg
        default: return .netease
        }
    }

    var body: some View {
        ZStack {
            Trla.backdrop.ignoresSafeArea()

            VStack(spacing: 0) {
                header

                if isLoading {
                    Spacer()
                    VStack(spacing: 10) {
                        ProgressView().tint(Trla.ink)
                        Text("正在找 \(artist) 的歌…")
                            .font(.system(size: 12))
                            .foregroundStyle(Trla.ink3)
                    }
                    Spacer()
                } else if songs.isEmpty {
                    Spacer()
                    // 搜索一声不响空了，留个再来一次的入口，别让人只能关掉面板重进。
                    // 「这首歌没有歌手信息」那种再点是空转，就不给按钮
                    if canRetry {
                        TrlaEmptyState(icon: "text.magnifyingglass",
                                       title: "没搜到这位歌手的歌",
                                       hint: message,
                                       actionTitle: "再搜一次",
                                       action: {
                                           isLoading = true
                                           message = nil
                                           load()
                                       })
                    } else {
                        TrlaEmptyState(icon: "text.magnifyingglass",
                                       title: "没搜到这位歌手的歌",
                                       hint: message)
                    }
                    Spacer()
                } else {
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 8) {
                                Text("\(songs.count) 首")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Trla.ink3)

                                Text("来自 \(platform.title)")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Trla.ink3)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(Trla.w(0.07)))

                                Spacer()

                                Button {
                                    if !songs.isEmpty {
                                        player.play(songs[0], queue: songs)
                                        dismiss()
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "play.fill")
                                            .font(.system(size: 10, weight: .bold))
                                        Text("全部播放")
                                            .font(.system(size: 12, weight: .semibold))
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(Capsule().fill(Trla.w(0.12)))
                                    .foregroundStyle(Trla.ink)
                                }
                                .buttonStyle(PressableRow(scale: 0.96, dim: 0.9))
                            }
                            .padding(.horizontal, 20)
                            .padding(.top, 4)

                            LazyVStack(spacing: 4) {
                                ForEach(songs) { song in
                                    Button {
                                        player.togglePlay(song, queue: songs)
                                        dismiss()
                                    } label: {
                                        SongRowView(song: song,
                                                    isCurrent: player.currentSong?.id == song.id,
                                                    isPlaying: player.isPlaying && player.currentSong?.id == song.id)
                                    }
                                    .buttonStyle(PressableRow(scale: 0.994, dim: 0.94))
                                }
                            }
                            .padding(.horizontal, 10)

                            Color.clear.frame(height: 16)
                        }
                    }
                }
            }
        }
        .swipeBackToDismiss()
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .task { load() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(artist)
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(Trla.ink)
                    .lineLimit(1)
                Text("歌手")
                    .font(.system(size: 11))
                    .foregroundStyle(Trla.ink3)
                    .tracking(1.2)
            }

            Spacer()

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(Trla.w(0.28))
            }
            .buttonStyle(PressableIcon())
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 12)
    }

    /// 有歌手名才值得再搜；「这首歌没有歌手信息」再点是空转
    private var canRetry: Bool {
        !artist.isEmpty && artist != "未知歌手"
    }

    private func load() {
        guard !artist.isEmpty, artist != "未知歌手" else {
            isLoading = false
            message = "这首歌没有歌手信息"
            return
        }
        MusicSearchService.shared.search(keyword: artist, limit: 30, platform: platform) { list, error in
            isLoading = false
            if let list, !list.isEmpty {
                songs = list
            } else {
                message = error ?? "没搜到这位歌手的歌"
            }
        }
    }
}

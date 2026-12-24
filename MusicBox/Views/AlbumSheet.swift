import SwiftUI

/// 点播放页的专辑名进来：这张专辑的歌。
/// 跟 ArtistSheet 一样不新开接口 —— 拿「歌手 + 专辑」在当前音源上搜，
/// 再把专辑名对得上的排到前面；对不上就退回全部结果，不假装精确。
struct AlbumSheet: View {
    let album: String
    let artist: String
    let sourceKey: String?

    @EnvironmentObject private var player: PlayerEngine
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var songs: [Song] = []
    @State private var isLoading = true
    @State private var message: String?
    @State private var isExact = true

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
                        Text("正在找《\(album)》…")
                            .font(.system(size: 12))
                            .foregroundStyle(Trla.ink3)
                    }
                    Spacer()
                } else if songs.isEmpty {
                    Spacer()
                    // 弱网下这一下搜索常常一声不响就空了，
                    // 空态里留个能再来的入口，别让人只能关掉面板重进
                    if canRetry {
                        TrlaEmptyState(icon: "text.magnifyingglass",
                                       title: "没搜到这张专辑",
                                       hint: message,
                                       actionTitle: "再搜一次",
                                       action: {
                                           isLoading = true
                                           message = nil
                                           load()
                                       })
                    } else {
                        TrlaEmptyState(icon: "text.magnifyingglass",
                                       title: "没搜到这张专辑",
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

                                if !isExact {
                                    Text("模糊匹配")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(Color.orange.opacity(0.8))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .background(Capsule().fill(Color.orange.opacity(0.12)))
                                }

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
                                        Text("按顺序播")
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
                Text(album)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Trla.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(artist.isEmpty ? "专辑" : "\(artist) · 专辑")
                    .font(.system(size: 11))
                    .foregroundStyle(Trla.ink3)
                    .lineLimit(1)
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

    /// 有专辑名才值得再搜；「这首歌没有专辑信息」那种再点是空转，不给按钮
    private var canRetry: Bool {
        let target = album.trimmingCharacters(in: .whitespacesAndNewlines)
        return !target.isEmpty && target != "未知专辑"
    }

    private func load() {
        let target = album.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty, target != "未知专辑" else {
            isLoading = false
            message = "这首歌没有专辑信息"
            return
        }

        let keyword = artist.isEmpty ? target : "\(artist) \(target)"
        MusicSearchService.shared.search(keyword: keyword, limit: 40, platform: platform) { list, error in
            isLoading = false
            guard let list, !list.isEmpty else {
                message = error ?? "没搜到这张专辑"
                return
            }

            let needle = target.lowercased()
            let matched = list.filter { song in
                let name = song.album.lowercased()
                guard !name.isEmpty else { return false }
                return name.contains(needle) || needle.contains(name)
            }

            if matched.count >= 2 {
                songs = matched
                isExact = true
            } else {
                // 专辑字段各平台写法不一致（有的带年份、有的干脆空），
                // 匹配不到就老实退回全部结果，并标「模糊匹配」，不冒充
                songs = list
                isExact = false
                message = "专辑名没完全对上，先显示搜到的 \(list.count) 首"
            }
            Diagnostics.log("专辑", "《\(target)》匹配 \(matched.count) 首 / 共 \(list.count) 首")
        }
    }
}

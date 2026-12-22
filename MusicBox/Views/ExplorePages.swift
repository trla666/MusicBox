import SwiftUI
import UIKit

/// 网络封面图（走 CoverCache：内存 + 磁盘双缓存）
struct RemoteCover: View {
    let url: String
    var size: CGFloat
    var corner: CGFloat = 14

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .stroke(Color.white.opacity(0.06), lineWidth: 0.5)
        )
        .task(id: url) { load() }
    }

    private func load() {
        guard !url.isEmpty else { return }
        if let hit = CoverCache.shared.cached(url) {
            image = hit
            return
        }
        CoverCache.shared.load(url) { loaded in
            if let loaded { image = loaded }
        }
    }

    private var placeholder: some View {
        ZStack {
            Color.white.opacity(0.07)
            Image(systemName: "music.note")
                .font(.system(size: max(size * 0.26, 12), weight: .light))
                .foregroundStyle(Color.white.opacity(0.22))
        }
    }
}

/// 歌单卡片（竖版：封面 + 名称 + 播放量）
struct PlaylistCard: View {
    let playlist: MusicSearchService.PlaylistSummary
    var width: CGFloat = 132

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            RemoteCover(url: playlist.cover, size: width, corner: 16)
                .overlay(alignment: .bottomLeading) {
                    if playlist.playCount > 0 {
                        HStack(spacing: 3) {
                            Image(systemName: "headphones")
                                .font(.system(size: 8, weight: .semibold))
                            Text(playCountText)
                                .font(.system(size: 9.5, weight: .medium))
                                .monospacedDigit()
                        }
                        .foregroundStyle(Color.white.opacity(0.94))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(Color.black.opacity(0.44), in: Capsule())
                        .padding(7)
                    }
                }
            Text(playlist.name)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(2)
                .frame(width: width, alignment: .leading)
        }
    }

    private var playCountText: String {
        if playlist.playCount >= 100_000_000 {
            return String(format: "%.0f亿", Double(playlist.playCount) / 100_000_000)
        }
        if playlist.playCount >= 10_000 {
            return String(format: "%.0f万", Double(playlist.playCount) / 10_000)
        }
        return "\(playlist.playCount)"
    }
}

/// 在线歌单详情：拉取歌单歌曲，整单播放
struct OnlinePlaylistView: View {
    let playlistID: String
    let title: String
    let cover: String

    @EnvironmentObject private var player: PlayerEngine
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var songs: [Song] = []
    @State private var isLoading = true
    @State private var errorText: String?
    @State private var toast: String?

    var body: some View {
        ZStack {
            Trla.backdrop.ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    header

                    if isLoading {
                        loadingView
                    } else if let errorText {
                        errorView(errorText)
                    } else if songs.isEmpty {
                        errorView("这个歌单没有取到歌曲")
                    } else {
                        songList
                    }

                    Color.clear.frame(height: 90)
                }
                .padding(.top, 6)
            }

            VStack {
                topBar
                Spacer()
            }
        }
        .overlay(alignment: .top) {
            if let toast {
                Text(toast)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color(red: 0.09, green: 0.087, blue: 0.108).opacity(0.94), in: Capsule())
                    .padding(.top, 64)
                    .transition(.opacity)
            }
        }
        .task { load() }
    }

    // MARK: - 组件

    private var topBar: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Color(red: 0.09, green: 0.087, blue: 0.108).opacity(0.94), in: Circle())
            }
            .buttonStyle(.plain)

            Spacer()

            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .frame(maxWidth: 200)

            Spacer()

            Color.clear.frame(width: 36, height: 36)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .background(
            LinearGradient(colors: [Color.black.opacity(0.75), Color.black.opacity(0)],
                           startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea(edges: .top)
        )
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            RemoteCover(url: cover, size: 96, corner: 18)

            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)

                Text(songs.isEmpty ? "加载中…" : "\(songs.count) 首")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.white.opacity(0.4))

                HStack(spacing: 8) {
                    Button {
                        playAll()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "play.fill").font(.system(size: 11, weight: .bold))
                            Text("播放全部").font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(
                            LinearGradient(colors: [Trla.accent, Trla.accent.opacity(0.78)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: Capsule()
                        )
                        .overlay(
                            Capsule().strokeBorder(Color.white.opacity(0.20), lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(songs.isEmpty)
                    .opacity(songs.isEmpty ? 0.4 : 1)

                    Button {
                        shuffleAll()
                    } label: {
                        Image(systemName: "shuffle")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(Color.white.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(songs.isEmpty)
                    .opacity(songs.isEmpty ? 0.4 : 1)

                    Button {
                        downloadAll()
                    } label: {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(Color.white.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(songs.isEmpty)
                    .opacity(songs.isEmpty ? 0.4 : 1)

                    Button {
                        let saved = library.toggleSavePlaylist(id: playlistID,
                                                               name: title,
                                                               cover: cover,
                                                               trackCount: songs.count)
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        toast = saved ? "已收藏到「收藏 → 我的歌单」" : "已取消收藏"
                    } label: {
                        Image(systemName: library.isSavedPlaylist(playlistID) ? "heart.fill" : "heart")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(library.isSavedPlaylist(playlistID) ? Trla.accent : .white)
                            .frame(width: 34, height: 34)
                            .background(Color.white.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.top, 56)
    }

    private var loadingView: some View {
        VStack(spacing: 10) {
            ProgressView().tint(.white)
            Text("正在加载歌单…")
                .font(.system(size: 12))
                .foregroundStyle(Color.white.opacity(0.4))
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }

    private func errorView(_ text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.bubble")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(Color.white.opacity(0.2))
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(Color.orange.opacity(0.9))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 30)
            Button {
                isLoading = true
                errorText = nil
                load()
            } label: {
                Text("重试")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)
                    .background(Color.white, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 50)
    }

    private var songList: some View {
        LazyVStack(spacing: 2) {
            ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                Button {
                    player.play(song, queue: songs)
                } label: {
                    HStack(spacing: 10) {
                        Text("\(index + 1)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Color.white.opacity(0.3))
                            .frame(width: 22, alignment: .trailing)

                        SongRowView(song: song,
                                    isCurrent: player.currentSong?.id == song.id,
                                    isPlaying: player.isPlaying && player.currentSong?.id == song.id)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
    }

    // MARK: - 行为

    private func load() {
        MusicSearchService.shared.fetchPlaylist(id: playlistID) { result, error in
            isLoading = false
            if let result {
                songs = result.songs
                errorText = nil
            } else {
                errorText = error ?? "歌单获取失败"
            }
        }
    }

    private func playAll() {
        guard let first = songs.first else { return }
        player.isShuffle = false
        player.play(first, queue: songs)
    }

    private func shuffleAll() {
        guard !songs.isEmpty else { return }
        player.isShuffle = true
        let start = songs.randomElement() ?? songs[0]
        player.play(start, queue: songs)
        showToast("随机播放整个歌单")
    }

    /// 整个歌单排队下载（已有的跳过）
    private func downloadAll() {
        let targets = songs.filter { $0.localFile == nil }
        guard !targets.isEmpty else {
            showToast("这个歌单已经全在本地了")
            return
        }
        for song in targets {
            library.ensureSong(song)
            DownloadManager.shared.enqueue(song)
        }
        showToast("已把 \(targets.count) 首加入下载队列")
    }

    private func showToast(_ text: String) {
        withAnimation(.easeOut(duration: 0.15)) { toast = text }
        Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            withAnimation(.easeIn(duration: 0.2)) { toast = nil }
        }
    }
}

import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 发现页：推荐歌单 / 排行榜 / 歌单广场 + 本地音乐
struct DiscoverView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlayerEngine

    @State private var showImporter = false
    @State private var toast: String?

    @State private var recommends: [MusicSearchService.PlaylistSummary] = []
    @State private var toplists: [MusicSearchService.PlaylistSummary] = []
    @State private var square: [MusicSearchService.PlaylistSummary] = []
    @State private var category = "全部"
    @State private var isLoadingSquare = false
    @State private var hasLoaded = false

    @State private var openedPlaylist: MusicSearchService.PlaylistSummary?

    private let categories = ["全部", "流行", "华语", "欧美", "摇滚", "民谣", "电子", "轻音乐", "影视原声", "粤语"]

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 24) {
                titleBar

                if !recommends.isEmpty {
                    recommendSection
                }

                if !toplists.isEmpty {
                    toplistSection
                }

                squareSection

                localSection

                Color.clear.frame(height: 8)
            }
            .padding(.top, 10)
        }
        .task {
            guard !hasLoaded else { return }
            hasLoaded = true
            loadHome()
        }
        .sheet(isPresented: $showImporter) {
            SystemFilePicker(types: [.audio], allowsMultiple: true) { urls in
                showImporter = false
                guard !urls.isEmpty else { return }
                handleImport(urls)
            }
            .ignoresSafeArea()
        }
        .sheet(item: $openedPlaylist) { item in
            OnlinePlaylistView(playlistID: item.id, title: item.name, cover: item.cover)
                .environmentObject(player)
                .environmentObject(library)
        }
        .overlay(alignment: .top) {
            if let toast {
                Text(toast)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.top, 6)
                    .transition(.opacity)
            }
        }
    }

    // MARK: - 顶部

    private var titleBar: some View {
        HStack(alignment: .center) {
            Text("发现")
                .font(.system(size: 32, weight: .bold))
                .foregroundStyle(.white)

            Spacer()

            Button {
                library.rescanFolder()
                showToast("本地已有 \(library.songs.count) 首")
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.75))
                    .frame(width: 38, height: 38)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .buttonStyle(.plain)

            Button {
                showImporter = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
    }

    // MARK: - 推荐歌单

    private var recommendSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("推荐歌单")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(recommends) { item in
                        Button {
                            openedPlaylist = item
                        } label: {
                            PlaylistCard(playlist: item, width: 132)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 18)
            }
        }
    }

    // MARK: - 排行榜

    private var toplistSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("排行榜")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(toplists) { item in
                        Button {
                            openedPlaylist = item
                        } label: {
                            PlaylistCard(playlist: item, width: 118)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 18)
            }
        }
    }

    // MARK: - 歌单广场

    private var squareSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                sectionTitle("歌单广场")
                Spacer()
                if isLoadingSquare {
                    ProgressView().tint(.white).scaleEffect(0.7)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(categories, id: \.self) { item in
                        Button {
                            guard category != item else { return }
                            category = item
                            loadSquare()
                        } label: {
                            Text(item)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(category == item ? Color.black : Color.white.opacity(0.72))
                                .padding(.horizontal, 13)
                                .padding(.vertical, 7)
                                .background {
                                    if category == item {
                                        Capsule().fill(Color.white)
                                    } else {
                                        Capsule().fill(.ultraThinMaterial)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 18)
            }

            if square.isEmpty && !isLoadingSquare {
                Text("歌单广场暂时没取到内容，稍后下拉重试")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.white.opacity(0.35))
                    .padding(.horizontal, 18)
                    .padding(.top, 4)
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14),
                                    GridItem(.flexible(), spacing: 14)],
                          alignment: .leading,
                          spacing: 18) {
                    ForEach(square) { item in
                        Button {
                            openedPlaylist = item
                        } label: {
                            PlaylistCard(playlist: item, width: gridCardWidth)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 2)
            }
        }
    }

    private var gridCardWidth: CGFloat {
        (UIScreen.main.bounds.width - 36 - 14) / 2
    }

    // MARK: - 我的音乐（本地）

    private var localSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                sectionTitle("我的音乐")
                Spacer()
                Text("\(library.songs.count) 首")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.white.opacity(0.35))
            }

            if library.songs.isEmpty {
                emptyState
            } else {
                if !recentSongs.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(recentSongs) { song in
                                Button {
                                    playSong(song)
                                } label: {
                                    VStack(alignment: .leading, spacing: 8) {
                                        CoverView(song: song, size: 118, corner: 16)
                                        Text(song.title)
                                            .font(.system(size: 12.5, weight: .medium))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                            .frame(width: 118, alignment: .leading)
                                        Text(song.artist)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(Color.white.opacity(0.4))
                                            .lineLimit(1)
                                            .frame(width: 118, alignment: .leading)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 18)
                    }
                }

                VStack(spacing: 4) {
                    ForEach(library.songs) { song in
                        Button {
                            playSong(song)
                        } label: {
                            SongRowView(song: song,
                                        isCurrent: player.currentSong?.id == song.id,
                                        isPlaying: player.isPlaying && player.currentSong?.id == song.id)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Text("还没有本地歌曲")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)

            Text("点右上角 + 从「文件」选歌；\n或把音频放进「文件」→ 我的 iPhone → Trla，再点刷新")
                .font(.system(size: 12))
                .foregroundStyle(Color.white.opacity(0.4))
                .multilineTextAlignment(.center)

            Button {
                showImporter = true
            } label: {
                Text("导入歌曲")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(Color.white, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
        .background(Color.white.opacity(0.035),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 18)
    }

    private var recentSongs: [Song] {
        Array(library.songs.suffix(8).reversed())
    }

    // MARK: - 小组件

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 20, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
    }

    // MARK: - 数据

    private func loadHome() {
        let service = MusicSearchService.shared
        service.fetchRecommendPlaylists { list, _ in
            if let list { recommends = list }
        }
        service.fetchToplists { list, _ in
            if let list { toplists = Array(list.prefix(8)) }
        }
        loadSquare()
    }

    private func loadSquare() {
        isLoadingSquare = true
        MusicSearchService.shared.fetchPlaylistSquare(cat: category) { list, _ in
            isLoadingSquare = false
            if let list, !list.isEmpty {
                square = list
            } else if category == "全部" {
                square = []
            }
        }
    }

    // MARK: - 行为

    private func playSong(_ song: Song) {
        player.play(song, queue: library.songs)
    }

    private func handleImport(_ urls: [URL]) {
        library.lastImportError = nil
        var count = 0
        for url in urls {
            if library.importAudio(from: url) != nil { count += 1 }
        }
        if count > 0 {
            showToast("已导入 \(count) 首")
        } else {
            showToast(library.lastImportError ?? "导入失败")
        }
    }

    private func showToast(_ text: String) {
        withAnimation(.easeOut(duration: 0.15)) { toast = text }
        Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            withAnimation(.easeIn(duration: 0.2)) { toast = nil }
        }
    }
}

/// 歌曲行
struct SongRowView: View {
    let song: Song
    var isCurrent: Bool = false
    var isPlaying: Bool = false

    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlayerEngine

    var body: some View {
        HStack(spacing: 12) {
            CoverView(song: song, size: 50, corner: 11)

            VStack(alignment: .leading, spacing: 3) {
                Text(song.title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(isCurrent ? Color.accentColor : .white)
                    .lineLimit(1)
                Text(song.artist)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.white.opacity(0.42))
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if isPlaying {
                Image(systemName: "waveform")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.accentColor)
            } else {
                Text(durationText)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.white.opacity(0.3))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(isCurrent ? Color.white.opacity(0.05) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contextMenu {
            Button {
                player.play(song)
            } label: {
                Label("播放", systemImage: "play.fill")
            }

            Button {
                library.toggleLike(song.id)
            } label: {
                Label(library.isLiked(song.id) ? "取消收藏" : "收藏",
                      systemImage: library.isLiked(song.id) ? "heart.slash" : "heart")
            }

            if song.localFile == nil {
                Button {
                    DownloadManager.shared.enqueue(song)
                } label: {
                    Label("下载到本地", systemImage: "arrow.down.circle")
                }
            }
        }
    }

    private var durationText: String {
        guard song.duration > 0 else { return "--:--" }
        let total = Int(song.duration)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

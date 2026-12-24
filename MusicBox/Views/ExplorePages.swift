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
                .stroke(Trla.w(0.06), lineWidth: 0.5)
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
            Trla.w(0.07)
            Image(systemName: "music.note")
                .font(.system(size: max(size * 0.26, 12), weight: .light))
                .foregroundStyle(Trla.w(0.22))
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
                        .foregroundStyle(Trla.w(0.94))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(Color.black.opacity(0.44), in: Capsule())
                        .padding(7)
                    }
                }
            Text(playlist.name)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Trla.ink)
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

    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var songs: [Song] = []
    @State private var isLoading = true
    @State private var errorText: String?
    @State private var toast: String?
    /// QQ 榜单的 topic id（形如 26）。有值说明这页是榜单，可以继续往下翻
    @State private var topicID: String?
    @State private var isLoadingMore = false
    @State private var reachedEnd = false
    /// 进页时整体轻轻上浮淡入，别从一张死图上硬切
    @State private var appeared = false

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
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared ? 0 : 14)
                .animation(.easeOut(duration: 0.25), value: songs.count)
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
        .onAppear {
            guard !appeared else { return }
            withAnimation(.spring(response: 0.46, dampingFraction: 0.9)) { appeared = true }
        }
    }

    // MARK: - 组件

    private var topBar: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Trla.ink)
                    .frame(width: 36, height: 36)
                    .background(Trla.bg1, in: Circle())
                    .overlay(Circle().strokeBorder(Trla.w(0.10), lineWidth: 0.8))
            }
            .buttonStyle(PressableIcon())

            Spacer()

            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Trla.ink)
                .lineLimit(1)
                .frame(maxWidth: 200)

            Spacer()

            Color.clear.frame(width: 36, height: 36)
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .background(
            // 浅色下这层不能再用黑：整条状态栏会横着一条黑带
            LinearGradient(colors: [Trla.scrim.opacity(0.75), Trla.scrim.opacity(0)],
                           startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea(edges: .top)
        )
    }

    /// 已经下到本地的首数（按 id 或本地文件判断），用来告诉用户"这单能不能离线听"
    private var downloadedCount: Int {
        let ids = Set(library.downloadedSongs.map { $0.id })
        return songs.filter { $0.localFile != nil || ids.contains($0.id) }.count
    }

    private var headerSubtitle: String {
        if songs.isEmpty { return "加载中…" }
        if topicID != nil {
            return downloadedCount > 0
                ? "榜单 · 已载 \(songs.count) 首 · 本地 \(downloadedCount) 首"
                : "榜单 · 已载 \(songs.count) 首"
        }
        if downloadedCount > 0 { return "\(songs.count) 首 · 已下载 \(downloadedCount) 首" }
        return "\(songs.count) 首"
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                RemoteCover(url: cover, size: 96, corner: 18)

                VStack(alignment: .leading, spacing: 7) {
                    Text(title)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(Trla.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Text(headerSubtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(Trla.w(0.5))
                        .monospacedDigit()
                }

                Spacer(minLength: 0)
            }

            actionRow
        }
        .padding(.horizontal, 18)
        .padding(.top, 56)
    }

    /// 四个操作独立一行。之前挤在标题右边，加了收藏之后在窄屏上会被压扁溢出
    private var actionRow: some View {
        HStack(spacing: 10) {
            Button {
                playAll()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 11, weight: .bold))
                    Text("播放全部")
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(Trla.ink)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(
                    LinearGradient(colors: [Trla.accent, Trla.accent.opacity(0.82)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: Capsule()
                )
                .overlay(Capsule().strokeBorder(Trla.w(0.18), lineWidth: 0.8))
            }
            .buttonStyle(PressableRow())
            .disabled(songs.isEmpty)
            .opacity(songs.isEmpty ? 0.4 : 1)

            roundAction(icon: "shuffle", active: PlayerEngine.shared.isShuffle) {
                shuffleAll()
            }
            .disabled(songs.isEmpty)
            .opacity(songs.isEmpty ? 0.4 : 1)

            roundAction(icon: "arrow.down.circle", active: false) {
                downloadAll()
            }
            .disabled(songs.isEmpty)
            .opacity(songs.isEmpty ? 0.4 : 1)

            roundAction(icon: library.isSavedPlaylist(playlistID) ? "heart.fill" : "heart",
                        active: library.isSavedPlaylist(playlistID),
                        tint: Trla.accent) {
                let saved = library.toggleSavePlaylist(id: playlistID,
                                                       name: title,
                                                       cover: cover,
                                                       trackCount: songs.count)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                toast = saved ? "已收藏到「收藏 → 我的歌单」" : "已取消收藏"
            }
        }
    }

    /// 统一的圆形操作钮：淡底 + 细描边，亮起时用品牌色
    private func roundAction(icon: String,
                             active: Bool,
                             tint: Color = Trla.ink,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(active ? tint : Trla.w(0.88))
                .frame(width: 40, height: 40)
                .background(Trla.w(active ? 0.13 : 0.075), in: Circle())
                .overlay(Circle().strokeBorder(Trla.w(0.10), lineWidth: 0.8))
        }
        .buttonStyle(PressableRow())
    }

    private var loadingView: some View {
        VStack(spacing: 10) {
            ProgressView().tint(Trla.ink)
            Text("正在加载歌单…")
                .font(.system(size: 12))
                .foregroundStyle(Trla.w(0.4))
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }

    private func errorView(_ text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.bubble")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(Trla.w(0.2))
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
                    .foregroundStyle(Trla.bg0)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)
                    .background(Trla.ink, in: Capsule())
            }
            .buttonStyle(PressableRow(scale: 0.96, dim: 0.9))
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 50)
    }

    private var songList: some View {
        LazyVStack(spacing: 2) {
            ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                // 不再用 Button 把整行包起来：Button 会把长按吃掉，
                // 结果只有正在播的那行能弹菜单，别的行长按毫无反应（老板 2026-12-24 指出）
                HStack(spacing: 10) {
                    Text("\(index + 1)")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(Trla.w(0.34))
                        .frame(width: 26, alignment: .trailing)

                    SongRowView(song: song, followPlayer: true)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    PlayerEngine.shared.togglePlay(song, queue: songs)
                }
            }

            if topicID != nil { moreRow }
        }
        .padding(.horizontal, 12)
    }

    /// 榜单有 300 首，一次只拉 60，滚到底再续
    @ViewBuilder
    private var moreRow: some View {
        if reachedEnd {
            Text(songs.count > 0 ? "到底了 · 共 \(songs.count) 首" : "")
                .font(.system(size: 11.5))
                .foregroundStyle(Trla.w(0.3))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
        } else {
            Button {
                loadMore()
            } label: {
                HStack(spacing: 6) {
                    if isLoadingMore {
                        ProgressView().tint(Trla.ink).scaleEffect(0.75)
                    } else {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    Text(isLoadingMore ? "正在取…" : "再加载 60 首")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .foregroundStyle(Trla.ink)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(Trla.w(0.06), in: Capsule())
                .overlay(Capsule().strokeBorder(Trla.w(0.10), lineWidth: 0.8))
                .padding(.vertical, 10)
            }
            .buttonStyle(PressableRow(scale: 0.98, dim: 0.9))
            .disabled(isLoadingMore)
        }
    }

    // MARK: - 行为

    private func load() {
        // QQ 榜单：id 形如 tx-top-26，走榜单接口；其它还是网易云歌单
        if playlistID.hasPrefix(QQMusicService.toplistPrefix) {
            let tid = String(playlistID.dropFirst(QQMusicService.toplistPrefix.count))
            topicID = tid
            reachedEnd = false
            QQMusicService.shared.fetchToplist(topicID: tid, songBegin: 0, count: 60) { result, error in
                isLoading = false
                if let result, !result.isEmpty {
                    songs = result
                    errorText = nil
                    reachedEnd = result.count < 60
                } else {
                    errorText = error ?? "这个榜单没取到歌曲"
                }
            }
            return
        }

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

    /// 榜单续页：接着当前首数往后取 60 首，去重后追加
    private func loadMore() {
        guard let topicID, !isLoadingMore, !reachedEnd else { return }
        isLoadingMore = true
        QQMusicService.shared.fetchToplist(topicID: topicID,
                                           songBegin: songs.count,
                                           count: 60) { list, _ in
            isLoadingMore = false
            guard let list, !list.isEmpty else {
                reachedEnd = true
                return
            }
            let existing = Set(songs.map { $0.id })
            songs += list.filter { !existing.contains($0.id) }
            if list.count < 60 { reachedEnd = true }
        }
    }

    private func playAll() {
        guard let first = songs.first else { return }
        PlayerEngine.shared.isShuffle = false
        PlayerEngine.shared.play(first, queue: songs)
    }

    private func shuffleAll() {
        guard !songs.isEmpty else { return }
        PlayerEngine.shared.isShuffle = true
        let start = songs.randomElement() ?? songs[0]
        PlayerEngine.shared.play(start, queue: songs)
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

import SwiftUI
import UIKit

// MARK: - 迷你播放条

struct MiniPlayerView: View {
    @EnvironmentObject private var player: PlayerEngine
    /// 长按菜单里要收藏 / 删歌，得能碰到歌库
    @EnvironmentObject private var library: LibraryStore
    /// 迷你条上的细进度 + 跟唱那一行只跟这里走，不拖 PlayerEngine 整个刷新
    @ObservedObject private var progress = PlaybackProgress.shared
    @State private var showFullPlayer = false
    /// 迷你条第二行跟着歌词走（Aduoer / 歌一刀 都有这个开关）
    @AppStorage("trla.miniLyric") private var showMiniLyric = true

    /// 手指按住进度条拖动时，本地接管这条进度，别让 0.25 秒一次的播放回调把条子拽回去
    @State private var seeking = false
    @State private var seekRatio: Double = 0

    var body: some View {
        if let song = player.currentSong {
            Button {
                showFullPlayer = true
            } label: {
                VStack(spacing: 0) {
                    // 顶部细进度：可拖。热区放到 12pt，条子还是 2.5pt 那么细
                    GeometryReader { geo in
                        miniSeekBar(width: geo.size.width)
                    }
                    .frame(height: 12)

                    HStack(spacing: 11) {
                        CoverArt(song: song, size: 40, corner: 11)
                            .shadow(color: .black.opacity(0.35), radius: 6, y: 2)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(song.title)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(Trla.ink)
                                .lineLimit(1)
                            Text(miniSubtitle(song))
                                .font(.system(size: 11))
                                .foregroundStyle(player.isResolving ? Trla.accent : Trla.ink3)
                                .lineLimit(1)
                                .animation(.easeOut(duration: 0.18), value: miniSubtitle(song))
                        }

                        Spacer(minLength: 2)

                        Button {
                            player.togglePlayPause()
                        } label: {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 13.5, weight: .heavy))
                                .foregroundStyle(Trla.ink)
                                .frame(width: 34, height: 34)
                                .background(
                                    LinearGradient(colors: [Trla.accent, Trla.accent.opacity(0.78)],
                                                   startPoint: .topLeading,
                                                   endPoint: .bottomTrailing),
                                    in: Circle()
                                )
                                .overlay {
                                    // 玻璃球高光：上亮下透，跟底栏同一套材质语言
                                    Circle()
                                        .fill(
                                            LinearGradient(
                                                stops: [
                                                    .init(color: Color.white.opacity(0.42), location: 0.00),
                                                    .init(color: Color.white.opacity(0.05), location: 0.52),
                                                    .init(color: Color.white.opacity(0.00), location: 1.00)
                                                ],
                                                startPoint: .top, endPoint: .bottom
                                            )
                                        )
                                }
                                .overlay(Circle().strokeBorder(Color.white.opacity(0.36), lineWidth: 0.8))
                                .shadow(color: Trla.accent.opacity(0.42), radius: 10, y: 3)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PressableIcon(scale: 0.94, dim: 0.8))

                        Button {
                            player.next()
                        } label: {
                            Image(systemName: "forward.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Trla.ink2)
                                .frame(width: 30, height: 34)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PressableIcon())
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                }
                .glassPanel(radius: 22)
                .padding(.horizontal, 14)
                .padding(.bottom, 6)
            }
            .buttonStyle(PressableIcon(scale: 0.94, dim: 0.8))
            .contextMenu {
                Button {
                    player.togglePlayPause()
                } label: {
                    Label(player.isPlaying ? "暂停" : "继续播",
                          systemImage: player.isPlaying ? "pause.fill" : "play.fill")
                }
                Button {
                    player.previous()
                } label: {
                    Label("上一首", systemImage: "backward.fill")
                }
                Button {
                    player.next()
                } label: {
                    Label("下一首", systemImage: "forward.fill")
                }
                Button {
                    DownloadManager.shared.enqueue(song)
                } label: {
                    Label("下载这首", systemImage: "arrow.down.circle")
                }
                Button {
                    library.ensureSong(song)
                    library.toggleLike(song.id)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    Label(library.isLiked(song.id) ? "取消收藏" : "收藏",
                          systemImage: library.isLiked(song.id) ? "heart.slash" : "heart")
                }
                Button {
                    showFullPlayer = true
                } label: {
                    Label("打开播放页", systemImage: "arrow.up.left.and.arrow.down.right")
                }
                // 有本地文件的才给删：跟列表里长按菜单是同一套动作
                if song.localFile != nil {
                    Divider()
                    Button(role: .destructive) {
                        let ids: Set<String> = [song.id]
                        library.deleteDownloads(ids)
                        DownloadManager.shared.forget(ids)
                    } label: {
                        Label("删除歌曲", systemImage: "trash")
                    }
                }
                Button {
                    UIPasteboard.general.string = "\(song.title) - \(song.artist)"
                } label: {
                    Label("复制歌名", systemImage: "doc.on.doc")
                }
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .fullScreenCover(isPresented: $showFullPlayer) {
                NowPlayingView()
            }
            // 从锁屏 / 灵动岛点封面回到 Trla：不等用户再点迷你条，直接把播放页掀起来
            .onReceive(NotificationCenter.default.publisher(for: .trlaOpenPlayer)) { _ in
                showFullPlayer = true
            }
        }
    }

    /// 迷你条顶部那条 2.5pt 的进度：能按住拖。
    ///
    /// 以前它只是张图，想跳一段必须点开全屏播放页。现在拖动直接 seek，
    /// 拖动期间由 `seekRatio` 接管，避免播放回调每 0.25 秒把条子拽回去。
    private func miniSeekBar(width: CGFloat) -> some View {
        let ratio = seeking
            ? seekRatio
            : (player.duration > 0 ? min(max(progress.time / player.duration, 0), 1) : 0)

        return ZStack(alignment: .leading) {
            Capsule().fill(Trla.w(0.07))
            Capsule()
                .fill(LinearGradient(colors: [Trla.accent, Trla.accent2],
                                     startPoint: .leading, endPoint: .trailing))
                .frame(width: max(0, width * ratio))
        }
        .frame(height: 2.5)
        // 跟进度条一样补线性动画，不然每 0.25 秒跳一小格；拖动时不要动画，要跟手
        .animation(seeking ? nil : .linear(duration: 0.26), value: progress.time)
        .frame(maxHeight: .infinity)
        .overlay(alignment: .leading) {
            // 按住才露出的抓手：让人一眼知道这条能拖
            if seeking {
                Circle()
                    .fill(Color.white)
                    .frame(width: 9, height: 9)
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                    .offset(x: max(0, width * ratio) - 4.5)
            }
        }
        .contentShape(Rectangle())
        // 高优先级抢在 Button 的点击前面：轻点仍然进播放页，按住横拖才是 seek
        .highPriorityGesture(
            DragGesture(minimumDistance: 4)
                .onChanged { value in
                    guard player.duration > 0 else { return }
                    seeking = true
                    seekRatio = min(max(value.location.x / max(width, 1), 0), 1)
                }
                .onEnded { value in
                    guard player.duration > 0 else {
                        seeking = false
                        return
                    }
                    let ratio = min(max(value.location.x / max(width, 1), 0), 1)
                    seekRatio = ratio
                    player.seek(to: player.duration * ratio)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    // 等播放器的进度回调跟上来再松手，否则条子会先弹回去一下
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        seeking = false
                    }
                }
        )
    }

    /// 迷你条第二行：解析中就提示，开了歌词就显示当前那句，否则歌手
    private func miniSubtitle(_ song: Song) -> String {
        if player.isResolving { return "正在取播放地址…" }
        if showMiniLyric, let line = currentLyricLine() { return line }
        return song.artist
    }

    private func currentLyricLine() -> String? {
        guard let song = player.currentSong,
              let text = song.lyric, !text.isEmpty else { return nil }
        let lines = LRCParser.cached(text)
        guard !lines.isEmpty else { return nil }
        guard let index = LRCParser.index(at: progress.time - player.lyricOffset, in: lines) else { return nil }
        let trimmed = lines[index].text.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }
}

// MARK: - 全屏播放页

struct NowPlayingView: View {
    @EnvironmentObject private var player: PlayerEngine
    @EnvironmentObject private var library: LibraryStore
    @ObservedObject private var downloads = DownloadManager.shared
    @Environment(\.dismiss) private var dismiss

    @AppStorage("trla.visualizerTheme") private var themeRaw = VisualizerTheme.cosmicOcean.rawValue
    @State private var mode: Mode = .cover
    @State private var showQueue = false
    /// 歌评入口：以前只有长按列表 / 歌曲信息面板里能打开，太深，挪到播放页底栏
    @State private var showComments = false
    /// 这首有没有评论（决定底栏气泡是亮还是暗）
    @State private var commentState: CommentService.Availability = .checking
    @State private var showArtist = false
    @State private var showAlbum = false
    /// 用户手动翻歌词期间暂停自动跟随
    /// 下滑收起时跟手的位移
    @State private var dragOffset: CGFloat = 0
    /// 从封面算出来的色板：背景只在「跟着封面」用，封面光晕一直用
    @State private var coverPalette: [Color]?
    @State private var coverSaveMessage: String?
    @State private var lyricRefetching = false
    @State private var lyricRefetchMessage: String?
    @State private var posterRequest: LyricPosterRequest?
    /// 循环模式菜单：点循环按钮弹出，选完即收（不轮换，不用记顺序）
    @State private var showRepeatMenu = false
    /// 主题菜单：系统 Menu 展开会盖住封面右上角一大块，改成自己画的小浮层
    @State private var showThemeMenu = false
    /// 底部一行回执（「已打开随机播放」这种）
    @State private var toastText: String?
    @State private var toastWork: DispatchWorkItem?
    /// 封面 / 歌词切换时内容走的方向：+1 往左推（去歌词），-1 往右回（回封面）
    @State private var stageDirection: CGFloat = 1

    enum Mode { case cover, lyrics }

    private var theme: VisualizerTheme {
        VisualizerTheme(rawValue: themeRaw) ?? .cosmicOcean
    }

    private var song: Song? { player.currentSong }

    private var energy: Double {
        // 不再跟着 currentTime 抖：波浪自己有 20fps 的循环，这里只给一个稳定幅度
        player.isPlaying ? 0.62 : 0.42
    }

    var body: some View {
        ZStack {
            backdrop

            VStack(spacing: 0) {
                header
                Spacer(minLength: 8)

                ZStack {
                    if mode == .cover {
                        coverStage
                            .transition(stageTransition())
                    } else {
                        lyricsStage
                            .transition(stageTransition())
                    }
                }
                .frame(maxHeight: .infinity)
                .animation(.spring(response: 0.44, dampingFraction: 0.90), value: mode)

                Spacer(minLength: 4)

                tasteRow

                controlPanel
                bottomBar

                if let error = player.errorMessage {
                    VStack(spacing: 10) {
                        Text(ErrText.human(error))
                            .font(.system(size: 11.5))
                            .foregroundStyle(Trla.accent.opacity(0.9))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 30)

                        Button {
                            player.retryCurrent()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 11, weight: .semibold))
                                Text("换个源重试")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(Trla.accent.opacity(0.16)))
                            .overlay(Capsule().strokeBorder(Trla.accent.opacity(0.35), lineWidth: 0.6))
                            .foregroundStyle(Trla.accent)
                        }
                        .buttonStyle(PressableRow(scale: 0.96, dim: 0.9))
                    }
                    .padding(.top, 8)
                }
            }
            .padding(.bottom, 12)
            .offset(y: dragOffset)
        }
        .overlay(alignment: .top) {
            if let message = coverSaveMessage {
                Text(message)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Trla.ink)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .liquidGlass(radius: 16)
                    .padding(.top, 96)
                    .transition(.opacity)
                    .task {
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        withAnimation(.easeOut(duration: 0.2)) { coverSaveMessage = nil }
                    }
            }
        }
        .overlay(alignment: .top) {
            // 模式开关的回执，跟封面保存提示同一个位置和质感，避免又多一套样式
            if let toastText {
                Text(toastText)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Trla.ink)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .liquidGlass(radius: 16)
                    .padding(.top, 96)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .topTrailing) {
            // 放在整页这一层而不是 header 里：header 只有 46pt 高，
            // 浮层一旦超出它的边界就点不动了
            if showThemeMenu {
                themeMenuPanel
                    .padding(.trailing, 18)
                    .padding(.top, 52)
                    .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .topTrailing)))
            }
        }
        .preferredColorScheme(.dark)
        .gesture(
            DragGesture(minimumDistance: 14)
                .onChanged { value in
                    // 竖直方向跟手（下拉收起），横向留给封面 / 歌词切换
                    if abs(value.translation.height) > abs(value.translation.width) {
                        dragOffset = max(0, value.translation.height)
                    }
                }
                .onEnded { value in
                    let dy = value.translation.height
                    let dx = value.translation.width

                    if abs(dy) > abs(dx) {
                        if dy > 120 {
                            dismiss()
                        } else {
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                                dragOffset = 0
                            }
                        }
                    } else {
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                            dragOffset = 0
                        }
                        // 左滑看歌词，右滑回封面；已经在那一侧就不再重复切
                        guard abs(dx) > 60 else { return }
                        if dx < 0, mode == .cover {
                            switchMode(to: .lyrics)
                        } else if dx > 0, mode == .lyrics {
                            switchMode(to: .cover)
                        }
                    }
                }
        )
        .sheet(item: $posterRequest) { request in
            LyricPosterSheet(song: request.song, text: request.text)
        }
        .sheet(isPresented: $showQueue) {
            QueueSheet()
                .swipeBackToDismiss()
        }
        .sheet(isPresented: $showComments) {
            if let song {
                CommentSheet(song: song)
                    .swipeBackToDismiss()
            }
        }
        .sheet(isPresented: $showArtist) {
            if let song {
                ArtistSheet(artist: song.artist, sourceKey: song.sourceKey)
                    .environmentObject(player)
                    .environmentObject(library)
            }
        }
        .sheet(isPresented: $showAlbum) {
            if let song {
                AlbumSheet(album: song.album, artist: song.artist, sourceKey: song.sourceKey)
                    .environmentObject(player)
                    .environmentObject(library)
            }
        }
        .onAppear { refreshCoverPalette() }
        .onChange(of: player.currentSong?.id) { _, _ in refreshCoverPalette() }
        .onChange(of: player.currentSong?.id, initial: true) { _, _ in refreshCommentState() }
        .onChange(of: themeRaw) { _, _ in refreshCoverPalette() }
    }

    /// 每次换歌轻探一下「这首有没有评论」，决定播放页那个气泡按钮亮还是暗。
    /// 只取 total（limit=1），结果由 CommentService 缓存 30 分钟，翻来翻去不会一直打接口。
    private func refreshCommentState() {
        guard let song = player.currentSong else {
            commentState = .none
            return
        }
        commentState = .checking
        CommentService.availability(for: song) { state in
            // 探测是异步的，人可能已经切走了，别把上一首的结果盖到这首头上
            guard player.currentSong?.id == song.id else { return }
            commentState = state
        }
    }

    /// 封面 ↔ 歌词。真正的内容切换只有这两个方向，集中在入口里，
    /// 手势、双击、以后的其它入口都走同一条路，不会各切一套动画
    private func switchMode(to target: Mode) {
        guard mode != target else { return }
        closePopups()
        stageDirection = target == .lyrics ? 1 : -1
        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(.spring(response: 0.44, dampingFraction: 0.90)) {
            mode = target
        }
    }

    /// 两个舞台的转场：沿手势方向轻轻推入，反向退出。
    /// 位移只给 34pt——够让眼睛看到「翻了一页」，又不会把整屏甩出去
    private func stageTransition() -> AnyTransition {
        let entering: CGFloat = stageDirection > 0 ? 34 : -34
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(x: entering)),
            removal: .opacity.combined(with: .offset(x: -entering * 0.7))
        )
    }


    // MARK: 封面主色

    /// 只在「跟着封面」模式才去算，别的模式不浪费 CPU
    private func refreshCoverPalette() {
        guard let song else {
            coverPalette = nil
            return
        }

        if let file = song.coverFile,
           let image = CoverCache.shared.image(forFile: file) {
            coverPalette = PaletteExtractor.shared.palette(key: file, image: image)
            return
        }

        if let address = song.coverURL, !address.isEmpty {
            if let cached = CoverCache.shared.cached(address) {
                coverPalette = PaletteExtractor.shared.palette(key: address, image: cached)
            } else {
                // 远程封面还没下过，等它下完再算一次
                CoverCache.shared.load(address) { image in
                    guard let image else { return }
                    let colors = PaletteExtractor.shared.palette(key: address, image: image)
                    DispatchQueue.main.async { coverPalette = colors }
                }
                coverPalette = nil
            }
            return
        }

        coverPalette = nil
    }

    // MARK: 背景

    private var backdrop: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // 每档自己的底色：深海 / 紫夜 / 纯黑，这是三档最根本的差别
            LinearGradient(colors: theme.baseGradient, startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            OceanVisualizer(theme: theme,
                            paletteOverride: theme == .coverMatch ? coverPalette : nil,
                            isAnimating: player.isPlaying,
                            energy: energy)
                .ignoresSafeArea()
                .opacity(theme.visualizerOpacity)

            if let song {
                CoverArt(song: song, size: 460, corner: 60)
                    .blur(radius: 110)
                    .opacity(theme.coverWash)
                    .ignoresSafeArea()
            }

            // 银河绽放的星核：一颗暖白光落在上三分之一，给出"正在爆开"的焦点
            if theme == .galaxyBloom {
                RadialGradient(
                    stops: [
                        .init(color: Color(red: 1.00, green: 0.90, blue: 0.72).opacity(0.26), location: 0.00),
                        .init(color: Color(red: 1.00, green: 0.55, blue: 0.75).opacity(0.10), location: 0.45),
                        .init(color: .clear, location: 1.00)
                    ],
                    center: UnitPoint(x: 0.5, y: 0.34),
                    startRadius: 6, endRadius: 300
                )
                .blendMode(.plusLighter)
                .ignoresSafeArea()
            }

            // 宇宙之海的海面：底部一层冷蓝，越往下越沉，像站在深水边
            if theme == .cosmicOcean {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.45),
                        .init(color: Color(red: 0.02, green: 0.20, blue: 0.52).opacity(0.34), location: 0.80),
                        .init(color: Color(red: 0.01, green: 0.08, blue: 0.26).opacity(0.62), location: 1.00)
                    ],
                    startPoint: .top, endPoint: .bottom
                )
                .ignoresSafeArea()
            }

            LinearGradient(colors: [Color.black.opacity(theme.veilTop),
                                    Color.black.opacity(0.05),
                                    Color.black.opacity(theme.veilBottom)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        }
        .animation(.easeInOut(duration: 0.45), value: themeRaw)
        // 点空白处（两行之间的空隙、封面外的余地）就把弹出的小菜单收回去
        .contentShape(Rectangle())
        .onTapGesture { closePopups() }
    }

    // MARK: 顶栏

    /// 歌词缺失时按「歌名 + 歌手」去网易云搜同款，取到 id 再抓歌词，回写库里和当前播放
    private func refetchLyric() {
        guard let song else { return }
        lyricRefetching = true
        lyricRefetchMessage = nil

        MusicSearchService.shared.search(keyword: "\(song.title) \(song.artist)",
                                         limit: 8,
                                         offset: 0,
                                         platform: .netease) { results, _ in
            guard let hit = results?.first(where: {
                $0.title.contains(song.title) || song.title.contains($0.title)
            }) else {
                DispatchQueue.main.async {
                    lyricRefetching = false
                    lyricRefetchMessage = "没搜到这首歌"
                }
                return
            }

            let remoteID = hit.songmid ?? hit.id

            MusicSearchService.shared.fetchLyric(songID: remoteID) { text in
                DispatchQueue.main.async {
                    lyricRefetching = false
                    guard let text, !text.isEmpty else {
                        lyricRefetchMessage = "那个平台也没歌词"
                        return
                    }
                    library.ensureSong(song)
                    library.updateLyric(songID: song.id, lyric: text)
                    player.applyLyric(text, to: song.id)
                    lyricRefetchMessage = "歌词补上了"
                }
            }
        }
    }

    // MARK: 元信息胶囊（音质 / 实际音源）

    private func qualityBadge(_ grade: String) -> String {
        switch grade {
        case "flac": return "无损"
        case "320k": return "320K"
        default: return "128K"
        }
    }

    /// 来源标签现在长这样：「豆包定制 · 酷我」「墨澜 · 网易云」「酷我」「本地文件」。
    /// 已经是短的，不用再削；兜底把老格式的「音源脚本 · 」前缀去掉。
    private func shortSource(_ via: String) -> String {
        via.replacingOccurrences(of: "音源脚本 · ", with: "")
           .replacingOccurrences(of: "[聚合音源]", with: "")
    }

    private func metaChip(icon: String, text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 8, weight: .semibold))
            Text(text).font(.system(size: 9.5, weight: .medium))
        }
        .foregroundStyle(Trla.ink3)
        .padding(.horizontal, 7)
        .padding(.vertical, 3.5)
        .background(Capsule().fill(Trla.w(0.06)))
        .overlay(Capsule().stroke(Trla.w(0.09), lineWidth: 0.7))
    }

    private var header: some View {
        HStack {
            CircleIconButton(icon: "chevron.down", size: 38, opaque: true) { dismiss() }

            Spacer()

            VStack(spacing: 1) {
                Text("正在播放")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Trla.ink3)
                    .tracking(1.4)
                Text(song?.source ?? "Trla")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Trla.ink2)
            }

            Spacer()

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(.easeOut(duration: 0.16)) {
                    showThemeMenu.toggle()
                    if showThemeMenu { showRepeatMenu = false }
                }
            } label: {
                ZStack {
                    // 同上：压在动画背景上，实色底才不会跟着背景一起呼吸
                    Circle().fill(Trla.bg1)
                        .overlay(
                            Circle().strokeBorder(
                                showThemeMenu ? Trla.accent.opacity(0.48) : Color.white.opacity(0.14),
                                lineWidth: 0.9
                            )
                        )
                    Image(systemName: "sparkles")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(showThemeMenu ? Trla.accent : Trla.ink2)
                }
                .frame(width: 38, height: 38)
            }
            .buttonStyle(PressableIcon())
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
    }

    /// 主题三档的小浮层。原来用系统 Menu，展开会盖住封面右上角一大块；
    /// 自己画就窄得多，只占右上一条
    private var themeMenuPanel: some View {
        VStack(spacing: 0) {
            ForEach(VisualizerTheme.allCases) { item in
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    withAnimation(.easeInOut(duration: 0.4)) { themeRaw = item.rawValue }
                    withAnimation(.easeOut(duration: 0.14)) { showThemeMenu = false }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: item == theme ? "checkmark" : "sparkles")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 16)
                            .foregroundStyle(item == theme ? Trla.accent : Trla.ink3)
                        Text(item.rawValue)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(item == theme ? Trla.accent : Trla.ink2)
                        Spacer(minLength: 4)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 38)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableRow(scale: 0.97, dim: 0.7))
            }
        }
        .padding(.vertical, 6)
        .frame(width: 140)
        .background {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(Trla.bg1)
                .overlay(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .fill(
                            LinearGradient(
                                stops: [
                                    .init(color: Color.white.opacity(0.12), location: 0.00),
                                    .init(color: Color.white.opacity(0.03), location: 0.40),
                                    .init(color: Color.white.opacity(0.00), location: 1.00)
                                ],
                                startPoint: .top, endPoint: .bottom
                            )
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .strokeBorder(
                            LinearGradient(colors: [Color.white.opacity(0.26),
                                                    Color.white.opacity(0.04)],
                                           startPoint: .top, endPoint: .bottom),
                            lineWidth: 0.9
                        )
                )
                .shadow(color: .black.opacity(0.44), radius: 16, y: 8)
        }
    }

    // MARK: 封面

    private var coverStage: some View {
        VStack(spacing: 20) {
            if let song {
                CoverArt(song: song, size: coverSide, corner: 28)
                    .overlay(
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .strokeBorder(Trla.w(0.10), lineWidth: 0.6)
                    )
                    .background(
                        Group {
                            if let glow = coverPalette?.first {
                                Circle()
                                    .fill(
                                        RadialGradient(
                                            colors: [glow.opacity(0.58), glow.opacity(0.18), .clear],
                                            center: .center,
                                            startRadius: 14,
                                            endRadius: coverSide * 0.70
                                        )
                                    )
                                    .frame(width: coverSide * 1.42, height: coverSide * 1.42)
                                    .blur(radius: 36)
                                    .opacity(player.isPlaying ? 0.92 : 0.60)
                                    .animation(.easeInOut(duration: 0.8), value: player.isPlaying)
                                    .allowsHitTesting(false)
                            }
                        }
                    )
                    .shadow(color: .black.opacity(0.55), radius: 34, y: 20)
                    .scaleEffect(player.isPlaying ? 1.0 : 0.965)
                    .animation(.easeInOut(duration: 0.6), value: player.isPlaying)
                    .contextMenu {
                        Button {
                            library.ensureSong(song)
                            library.toggleLike(song.id)
                        } label: {
                            Label(isLiked ? "取消收藏" : "收藏",
                                  systemImage: isLiked ? "heart.slash" : "heart")
                        }

                        Button {
                            player.playNext(song)
                        } label: {
                            Label("下一首播放", systemImage: "text.line.first.and.arrowtriangle.forward")
                        }

                        Button {
                            library.ensureSong(song)
                            DownloadManager.shared.enqueue(song)
                        } label: {
                            Label("下载到本地", systemImage: "arrow.down.circle")
                        }

                        Button {
                            UIPasteboard.general.string = "\(song.title) - \(song.artist)"
                        } label: {
                            Label("复制歌名", systemImage: "doc.on.doc")
                        }

                        Button {
                            saveCoverToAlbum(song)
                        } label: {
                            Label("保存封面到相册", systemImage: "photo.badge.arrow.down")
                        }
                    }
            }

            VStack(spacing: 7) {
                Text(song?.title ?? "未在播放")
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(Trla.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                Button {
                    showArtist = true
                } label: {
                    HStack(spacing: 4) {
                        Text(song?.artist ?? "")
                            .font(.system(size: 13))
                            .foregroundStyle(Trla.ink2)
                            .lineLimit(1)
                        if song != nil {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Trla.ink3)
                        }
                    }
                }
                .buttonStyle(PressableIcon())
                .disabled(song == nil)

                if let album = song?.album, !album.isEmpty, album != "未知专辑" {
                    Button {
                        showAlbum = true
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "square.stack")
                                .font(.system(size: 8.5, weight: .semibold))
                            Text(album)
                                .font(.system(size: 10.5))
                                .lineLimit(1)
                        }
                        .foregroundStyle(Trla.ink4)
                    }
                    .buttonStyle(PressableIcon())
                }

                if song != nil {
                    // 本地文件不谈心质档位：它不经过音源，320K 只是偏好值不是实况，
                    // 两样一起塞就成了「320K / 本地文件 / 本地文件」三条挤在一行
                    HStack(spacing: 6) {
                        if let via = player.resolvedVia, via.hasPrefix("本地") {
                            // 照实写「本地文件」还是「本地缓存」，别把边播边存的那份说成下载过的
                            metaChip(icon: "iphone", text: via)
                        } else {
                            // 标的是「这一次真正用的档位」而不是设置里那个偏好值：
                            // 蜂窝省流量开着时实际走 128k，标签还写 320K 就是骗人，
                            // 听着不对也找不出原因
                            metaChip(icon: "waveform",
                                     text: qualityBadge(player.effectiveQuality)
                                        + (player.effectiveQuality != player.preferredQuality ? " · 省流量" : ""))
                            if let via = player.resolvedVia {
                                metaChip(icon: "dot.radiowaves.left.and.right", text: shortSource(via))
                            }
                        }
                    }
                    .padding(.top, 2)
                }

                if let radio = player.radioMessage {
                    HStack(spacing: 6) {
                        ProgressView().scaleEffect(0.6).tint(.white)
                        Text(radio)
                            .font(.system(size: 11))
                            .foregroundStyle(Trla.ink3)
                    }
                    .padding(.top, 2)
                } else if player.isResolving {
                    HStack(spacing: 6) {
                        ProgressView().scaleEffect(0.6).tint(.white)
                        Text("正在向音源要播放地址…")
                            .font(.system(size: 11))
                            .foregroundStyle(Trla.ink3)
                    }
                    .padding(.top, 2)
                }
            }
            .padding(.horizontal, 34)
        }
    }

    private var coverSide: CGFloat {
        let width = UIScreen.main.bounds.width
        return min(width - 76, 340)
    }

    // MARK: 歌词

    private var lyricLines: [LyricLine] {
        guard let text = song?.lyric, !text.isEmpty else { return [] }
        return LRCParser.cached(text)
    }

    /// 歌词区整个交给 LyricScrollStage 自己订阅播放进度：
    /// 0.25 秒一次的 tick 只重算这一段，不再拖着背景大模糊和封面投影一起重绘
    private var lyricsStage: some View {
        LyricScrollStage(lines: lyricLines,
                         offset: player.lyricOffset,
                         isResolving: player.isResolving,
                         hasSong: song != nil,
                         isRefetching: lyricRefetching,
                         refetchMessage: lyricRefetchMessage,
                         onRefetch: { refetchLyric() },
                         onPoster: { text in
                             if let song { posterRequest = LyricPosterRequest(song: song, text: text) }
                         },
                         onSwipeBack: {
                             switchMode(to: .cover)
                         })
        .overlay(alignment: .topTrailing) {
            if !lyricLines.isEmpty {
                lyricOffsetMenu
                    .padding(.trailing, 22)
            }
        }
    }

    /// 歌词对不齐时手动校准，正数表示把歌词往后推
    private var lyricOffsetMenu: some View {
        Menu {
            ForEach([-1.0, -0.5, -0.3, 0.0, 0.3, 0.5, 1.0], id: \.self) { value in
                Button {
                    player.setLyricOffset(value)
                } label: {
                    Text(abs(player.lyricOffset - value) < 0.01
                         ? "✓ \(offsetText(value))"
                         : offsetText(value))
                }
            }
            Button("恢复默认") { player.setLyricOffset(0) }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "waveform.badge.magnifyingglass")
                    .font(.system(size: 10, weight: .semibold))
                Text(offsetText(player.lyricOffset))
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(Trla.ink2)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Capsule().fill(Trla.w(0.06)))
            .overlay(Capsule().strokeBorder(Trla.w(0.10), lineWidth: 0.7))
        }
    }

    private func offsetText(_ value: Double) -> String {
        abs(value) < 0.01 ? "歌词同步" : String(format: "歌词 %+.1fs", value)
    }


    // MARK: 保存封面

    /// 本地封面文件优先，没有就取远程（走缓存），再存进相册
    private func saveCoverToAlbum(_ song: Song) {
        func finish(_ image: UIImage?) {
            guard let image else {
                coverSaveMessage = "这首没有封面可取"
                return
            }
            UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
            coverSaveMessage = "封面已存进相册"
            Diagnostics.ok("封面", "保存《\(song.title)》封面")
        }

        if let file = song.coverFile,
           let image = CoverCache.shared.image(forFile: file) {
            finish(image)
            return
        }
        if let address = song.coverURL, !address.isEmpty {
            CoverCache.shared.load(address) { image in
                DispatchQueue.main.async { finish(image) }
            }
            return
        }
        finish(nil)
    }

    // MARK: 控制面板

    /// 进度条 + 播放控制装进一块独立玻璃板（参考歌一刀/QQ 音乐那种"底仓"结构）
    private var controlPanel: some View {
        ZStack(alignment: .topTrailing) {
            VStack(spacing: 2) {
                progressArea
                controls
            }
            .padding(.vertical, 14)
            .background {
                RoundedRectangle(cornerRadius: 30, style: .continuous)
                    // 底色必须不透明：这板子压在每秒 20 帧的呼吸背景上，
                    // 半透明会跟着底下的动画一起明暗，看起来就是没停过的闪。
                    // 玻璃的通透感改由下面几层静态高光和边缘光给，观感几乎一样，但只采样一次。
                    .fill(Trla.bg1)
                    .overlay(
                        // 玻璃反光：上亮下透，纯静态，不跟背景走
                        RoundedRectangle(cornerRadius: 30, style: .continuous)
                            .fill(
                                LinearGradient(
                                    stops: [
                                        .init(color: Color.white.opacity(0.12), location: 0.00),
                                        .init(color: Color.white.opacity(0.035), location: 0.38),
                                        .init(color: Color.white.opacity(0.00), location: 1.00)
                                    ],
                                    startPoint: .top, endPoint: .bottom
                                )
                            )
                    )
                    .overlay(
                        // 顶部一层很淡的品牌色，让面板不是纯灰
                        RoundedRectangle(cornerRadius: 30, style: .continuous)
                            .fill(
                                LinearGradient(colors: [Trla.accent.opacity(0.13), Color.clear],
                                               startPoint: .top,
                                               endPoint: .center)
                            )
                    )
                    .overlay(
                        // 顶亮底暗的一条边，玻璃的厚度就是这条线
                        RoundedRectangle(cornerRadius: 30, style: .continuous)
                            .strokeBorder(
                                LinearGradient(colors: [Color.white.opacity(0.28),
                                                        Color.white.opacity(0.035)],
                                               startPoint: .top, endPoint: .bottom),
                                lineWidth: 0.9
                            )
                    )
                    .shadow(color: .black.opacity(0.36), radius: 22, y: 12)
            }

            // 模式菜单：靠 offset 浮到面板上方。offset 不参与布局，所以能画到面板外面
            if showRepeatMenu {
                repeatMenuPanel
                    .padding(.trailing, 8)
                    .offset(y: -206)
                    .zIndex(30)
                    .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .bottomTrailing)))
            }
        }
        .padding(.horizontal, 14)
    }

    /// 四行模式菜单：点哪个是哪个，当前档打勾。不做逐档轮换——四档轮换等于让用户背顺序。
    private var repeatMenuPanel: some View {
        VStack(spacing: 0) {
            ForEach(PlayerEngine.RepeatMode.allCases) { item in
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    player.setRepeatMode(item)
                    withAnimation(.easeOut(duration: 0.14)) { showRepeatMenu = false }
                    showToast(item.hint.isEmpty ? item.title : "\(item.title) · \(item.hint)")
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: item.icon)
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 20)
                            .foregroundStyle(player.repeatMode == item ? Trla.accent : Trla.ink2)
                        Text(item.title)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Trla.ink)
                        Spacer(minLength: 10)
                        if player.repeatMode == item {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Trla.accent)
                        }
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableIcon(scale: 0.94, dim: 0.8))
            }
        }
        .padding(.vertical, 8)
        .frame(width: 190)
        .background {
            // 和下面那块控制面板同一套材质：不透明底 + 静态反光 + 顶亮底暗的边
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Trla.bg1)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(
                            LinearGradient(
                                stops: [
                                    .init(color: Color.white.opacity(0.12), location: 0.00),
                                    .init(color: Color.white.opacity(0.03), location: 0.40),
                                    .init(color: Color.white.opacity(0.00), location: 1.00)
                                ],
                                startPoint: .top, endPoint: .bottom
                            )
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(
                            LinearGradient(colors: [Color.white.opacity(0.26),
                                                    Color.white.opacity(0.04)],
                                           startPoint: .top, endPoint: .bottom),
                            lineWidth: 0.9
                        )
                )
                .shadow(color: .black.opacity(0.44), radius: 18, y: 8)
        }
    }

    /// 一句话回执，1.6 秒自己消失
    private func showToast(_ text: String) {
        toastWork?.cancel()
        withAnimation(.easeOut(duration: 0.16)) { toastText = text }
        let work = DispatchWorkItem {
            withAnimation(.easeIn(duration: 0.2)) { toastText = nil }
        }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: work)
    }

    /// 收回所有弹出的小菜单。放在每个「会离开菜单」的动作里显式调用，
    /// 比在整页挂一个点击手势可靠——那种写法会把按钮自己的点击一起吃掉
    private func closePopups() {
        guard showRepeatMenu || showThemeMenu else { return }
        withAnimation(.easeOut(duration: 0.16)) {
            showRepeatMenu = false
            showThemeMenu = false
        }
    }

    // MARK: 口味反馈

    /// 播放页的赞 / 不喜欢。位置就在元信息行和播控面板之间那片留白里。
    ///
    /// 这里故意不给圆底、不给文字：这一页底部已经排了五颗圆钮，再来两颗圆钮
    /// 就成了「第三排按钮」，页面立刻碎掉。这两颗回答的是「这首歌合不合口味」，
    /// 不是播放控制，弱一档才不会跟播控抢手。
    private var tasteRow: some View {
        // 两颗按 32 排：44 的热区挨着摆只剩 57 的空隙，一眼读成一组；
        // 再宽就散了，像页面上掉下来的两个点
        HStack(spacing: 32) {
            tasteButton(line: "hand.thumbsdown",
                        solid: "hand.thumbsdown.fill",
                        active: song.map { FMStore.shared.isDisliked($0.id) } ?? false,
                        tint: Trla.ink2) {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                player.fmDislikeCurrent()
            }

            tasteButton(line: "hand.thumbsup",
                        solid: "hand.thumbsup.fill",
                        active: song.map { FMStore.shared.isLiked($0.id) } ?? false,
                        tint: Trla.accent) {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                player.fmLikeCurrent()
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 12)
        .opacity(song == nil ? 0 : 1)
        .allowsHitTesting(song != nil)
    }

    private func tasteButton(line: String,
                             solid: String,
                             active: Bool,
                             tint: Color,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: active ? solid : line)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(active ? tint : Trla.ink3.opacity(0.5))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableIcon(scale: 0.88, dim: 0.7))
        .animation(.easeOut(duration: 0.16), value: active)
    }

    // MARK: 进度

    private var progressArea: some View {
        // 排法二：随机放进度条左头、循环放右头。它们是「改播放行为」的开关，
        // 不该跟「上一首/下一首」混在一行里——那种混排让人分不清哪个是切歌哪个是改模式。
        PlaybackProgressArea(
            duration: player.duration,
            onSeek: { ratio in
                closePopups()
                player.seek(to: ratio * max(player.duration, 1))
            },
            isShuffle: player.isShuffle,
            onShuffle: {
                closePopups()
                player.isShuffle.toggle()
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                showToast(player.isShuffle ? "已打开随机播放" : "已关闭随机播放")
            },
            repeatIcon: player.repeatMode.icon,
            repeatActive: player.repeatMode != .off,
            onRepeat: {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(.easeOut(duration: 0.16)) {
                    showRepeatMenu.toggle()
                    // 两个小菜单互斥，开一个就关另一个
                    if showRepeatMenu { showThemeMenu = false }
                }
            }
        )
    }

    // MARK: 控制

    private var controls: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)

            Button {
                closePopups()
                player.previous()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 25))
                    .foregroundStyle(Trla.ink)
                    .frame(width: 56, height: 56)
            }
            .buttonStyle(PressableIcon())

            Spacer(minLength: 0)

            Button {
                closePopups()
                player.togglePlayPause()
            } label: {
                ZStack {
                    Circle()
                        .fill(LinearGradient(colors: [Color.white, Trla.w(0.86)],
                                             startPoint: .top, endPoint: .bottom))
                        .frame(width: 70, height: 70)
                        .shadow(color: .white.opacity(0.22), radius: 18, y: 6)
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 27, weight: .bold))
                        .foregroundStyle(.black)
                        .offset(x: player.isPlaying ? 0 : 1.5)
                }
            }
            .buttonStyle(PressableIcon())

            Spacer(minLength: 0)

            Button {
                closePopups()
                player.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 25))
                    .foregroundStyle(Trla.ink)
                    .frame(width: 56, height: 56)
            }
            .buttonStyle(PressableIcon())

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22)
        .padding(.top, 6)
    }

    // MARK: 底部

    /// 底部小圆钮的底板：压在这块会呼吸的背景上，圆底必须实色，
    /// 激活时换成淡强调色玻璃，描边跟着变色
    @ViewBuilder
    private func barCircle<Content: View>(active: Bool = false,
                                          @ViewBuilder content: () -> Content) -> some View {
        ZStack {
            Circle()
                .fill(active ? Trla.accent.opacity(0.15) : Trla.bg1)
                .overlay(
                    Circle().strokeBorder(
                        active ? Trla.accent.opacity(0.38) : Color.white.opacity(0.12),
                        lineWidth: 0.9
                    )
                )
            content()
        }
        .frame(width: 42, height: 42)
        .contentShape(Circle())
    }

    private var bottomBar: some View {
        HStack(spacing: 0) {
            Button {
                guard let song else { return }
                closePopups()
                library.ensureSong(song)
                library.toggleLike(song.id)
            } label: {
                barCircle(active: isLiked) {
                    Image(systemName: isLiked ? "heart.fill" : "heart")
                        .font(.system(size: 16.5))
                        .foregroundStyle(isLiked ? Trla.accent : Trla.ink3)
                }
            }
            .buttonStyle(PressableIcon())

            Spacer(minLength: 0)

            // 歌评：有评论就亮成品牌色并带条数，没有就压暗。
            // 探测中给个中间态，别一上来就一片黑让人以为坏了。
            Button {
                closePopups()
                showComments = true
            } label: {
                barCircle(active: commentState.hasComments) {
                    commentIcon
                }
            }
            .buttonStyle(PressableIcon())
            .opacity(commentButtonOpacity)

            Spacer(minLength: 0)

            Button {
                guard let song else { return }
                closePopups()
                library.ensureSong(song)
                DownloadManager.shared.enqueue(song)
            } label: {
                barCircle {
                    downloadIcon
                }
            }
            .buttonStyle(PressableIcon(scale: 0.94, dim: 0.8))

            Spacer(minLength: 0)

            // 睡眠定时：后端一直有，就是入口藏在设置页深处，这里挪到手指边上
            Menu {
                if player.sleepRemaining > 0 {
                    Button("关闭定时（剩 \(sleepLabel)）") { player.startSleepTimer(minutes: 0) }
                    Divider()
                }
                ForEach([30, 60, 90, 120], id: \.self) { minutes in
                    Button("\(minutes) 分钟") {
                        player.startSleepTimer(minutes: minutes)
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                }
            } label: {
                barCircle(active: player.sleepRemaining > 0) {
                    Image(systemName: player.sleepRemaining > 0 ? "moon.fill" : "moon")
                        .font(.system(size: 16.5))
                        .foregroundStyle(player.sleepRemaining > 0 ? Trla.accent : Trla.ink3)
                }
            }
            .buttonStyle(PressableIcon())

            Spacer(minLength: 0)

            Button {
                closePopups()
                showQueue = true
            } label: {
                barCircle {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 16.5))
                        .foregroundStyle(Trla.ink3)
                }
            }
            .buttonStyle(PressableIcon())
        }
        .padding(.horizontal, 22)
        .padding(.top, 8)
    }

    @ViewBuilder
    private var commentIcon: some View {
        Image(systemName: commentState.hasComments ? "bubble.left.fill" : "bubble.left")
            .font(.system(size: 16.5))
            .foregroundStyle(commentState.hasComments ? Trla.accent : Trla.ink3)
    }

    /// 歌评按钮的亮度：只有真的探到评论才满亮。
    /// 探测中和没评论都要明显暗下去，否则整首歌下来它一直在发光，看着就像坏了。
    private var commentButtonOpacity: Double {
        switch commentState {
        case .some: return 1
        case .checking: return 0.62
        case .none: return 0.28
        }
    }

    /// 睡眠定时剩余时间的一句话说法（按钮菜单里用）
    private var sleepLabel: String {
        let seconds = max(0, player.sleepRemaining)
        if seconds >= 60 { return "\(seconds / 60) 分钟" }
        return "\(seconds) 秒"
    }

    private var isLiked: Bool {
        guard let song else { return false }
        return library.isLiked(song.id)
    }

    @ViewBuilder
    private var downloadIcon: some View {
        if let song {
            if song.isDownloaded {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(Color.green.opacity(0.75))
            } else if let phase = downloads.phase(for: song.id), phase.isActive {
                ProgressView().scaleEffect(0.6).tint(.white)
            } else if let phase = downloads.phase(for: song.id), phase.isFailed {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 18))
                    .foregroundStyle(Trla.accent.opacity(0.9))
            } else {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 18))
                    .foregroundStyle(Trla.ink3)
            }
        }
    }

}

// MARK: - 进度条（自己订阅进度）

/// 只订阅 PlaybackProgress 的进度块：时间文字和滑块每 0.25 秒跳一次，
/// 但播放页主体不再跟着重算
private struct PlaybackProgressArea: View {

    let duration: Double
    let onSeek: (Double) -> Void
    var isShuffle: Bool = false
    var onShuffle: () -> Void = {}
    var repeatIcon: String = "repeat"
    var repeatActive: Bool = false
    var onRepeat: () -> Void = {}

    @ObservedObject private var progress = PlaybackProgress.shared

    /// 左右两个模式按钮的宽度，时间行要按它缩进才能跟进度条两端对齐
    private let sideWidth: CGFloat = 40
    private let gap: CGFloat = 8

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: gap) {
                modeButton(icon: "shuffle",
                           active: isShuffle,
                           action: onShuffle)
                SeekBar(progress: duration > 0 ? min(max(progress.time / duration, 0), 1) : 0,
                        onSeek: onSeek)
                modeButton(icon: repeatIcon,
                           active: repeatActive,
                           action: onRepeat)
            }
            HStack {
                Text(Self.timeText(progress.time))
                Spacer()
                Text(Self.timeText(duration))
            }
            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
            .foregroundStyle(Trla.ink3)
            .padding(.horizontal, sideWidth + gap)
        }
        .padding(.horizontal, 12)
    }

    private func modeButton(icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(active ? Trla.accent : Trla.ink3)
                .frame(width: sideWidth, height: sideWidth)
                .background {
                    Circle()
                        .fill(active ? Trla.accent.opacity(0.16) : Color.clear)
                }
                .contentShape(Circle())
        }
        .buttonStyle(PressableIcon(scale: 0.94, dim: 0.8))
    }

    static func timeText(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: - 歌词区（自己订阅进度）

/// 歌词单独成一块：只有它随进度重算，背景模糊、封面投影、控制条都不动。
/// 换行时靠 onChange(currentIndex) 滚一次，不跟 0.25 秒的 tick 走。
private struct LyricScrollStage: View {

    let lines: [LyricLine]
    let offset: Double
    let isResolving: Bool
    let hasSong: Bool
    let isRefetching: Bool
    let refetchMessage: String?
    let onRefetch: () -> Void
    let onPoster: (String) -> Void
    /// 右滑回封面。歌词在 ScrollView 里，横向手势得自己接，外层那层的拖拽会被滚动吃掉
    let onSwipeBack: () -> Void

    @ObservedObject private var progress = PlaybackProgress.shared
    @State private var userScrollHold = false
    @State private var holdWork: DispatchWorkItem?

    private var currentIndex: Int? {
        LRCParser.index(at: progress.time - offset, in: lines)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                if lines.isEmpty {
                    emptyHint
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                            // 只是显示，不再可点。点歌词跳进度那个入口一直不稳：
                            // 点任意一行都可能把播放位置冲掉（横滑时还会误触），索性撤掉，
                            // 想快进用进度条。
                            Text(line.text)
                                .font(.system(size: index == currentIndex ? 20 : 15.5,
                                              weight: index == currentIndex ? .bold : .regular))
                                .foregroundStyle(index == currentIndex
                                                 ? Trla.ink
                                                 : Trla.w(0.38))
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .animation(.easeInOut(duration: 0.24), value: currentIndex)
                                .id(index)
                                .contextMenu {
                                    if hasSong, !line.text.trimmingCharacters(in: .whitespaces).isEmpty {
                                        Button {
                                            onPoster(line.text)
                                        } label: {
                                            Label("生成歌词卡片", systemImage: "photo.on.rectangle.angled")
                                        }
                                    }
                                }
                        }
                    }
                    .padding(.vertical, 150)
                    .padding(.horizontal, 28)
                }
            }
            .onChange(of: currentIndex) { _, newValue in
                // 用户正在手动翻歌词时先不抢，停手 2.5 秒后恢复跟随
                guard !userScrollHold else { return }
                if let value = newValue {
                    withAnimation(.easeInOut(duration: 0.34)) {
                        proxy.scrollTo(value, anchor: .center)
                    }
                }
            }
            .onAppear {
                // 刚进歌词页时先跳到正在唱的那句（等布局落定再滚，不然滚空）
                guard let value = currentIndex else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    proxy.scrollTo(value, anchor: .center)
                }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { value in
                        // 只有上下翻歌词才算「手动浏览」，横向是回封面，不能把自动跟随锁掉
                        guard abs(value.translation.width) <= abs(value.translation.height) else { return }
                        userScrollHold = true
                        holdWork?.cancel()
                        let work = DispatchWorkItem { userScrollHold = false }
                        holdWork = work
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
                    }
                    .onEnded { value in
                        let dx = value.translation.width
                        guard abs(dx) > 60, abs(dx) > abs(value.translation.height) else { return }
                        if dx > 0 { onSwipeBack() }
                    }
            )
        }
        .frame(maxHeight: .infinity)
        .mask(
            LinearGradient(colors: [.clear, .white, .white, .clear],
                           startPoint: .top, endPoint: .bottom)
        )
    }

    private var emptyHint: some View {
        VStack(spacing: 12) {
            Image(systemName: "text.alignleft")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(Trla.w(0.16))
            Text(isResolving ? "正在取播放地址…" : "这首歌还没有歌词")
                .font(.system(size: 12.5))
                .foregroundStyle(Trla.ink3)

            if !isResolving, hasSong {
                Button {
                    onRefetch()
                } label: {
                    HStack(spacing: 5) {
                        if isRefetching {
                            ProgressView().scaleEffect(0.55).tint(.white)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        Text(isRefetching ? "正在找歌词…" : "去网上找歌词")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(Trla.accent)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .background(Capsule().stroke(Trla.accent.opacity(0.4), lineWidth: 0.8))
                }
                .buttonStyle(PressableRow(scale: 0.96, dim: 0.9))
                .disabled(isRefetching)

                if let message = refetchMessage {
                    Text(message)
                        .font(.system(size: 11))
                        .foregroundStyle(Trla.ink4)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 130)
    }
}

// MARK: - 播放队列

struct QueueSheet: View {
    @EnvironmentObject private var player: PlayerEngine
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    /// 正在被拖的那首。DropDelegate 拿不到拖拽源，只能从这里读。
    @State private var draggingID: String?

    /// 行内 ⋯ 里的二级页面
    @State private var addingSong: Song?
    @State private var infoSong: Song?
    @State private var commentsSong: Song?
    /// 喜欢 / 不喜欢是 FM 的口味账本，跟「收藏」不是一回事
    @ObservedObject private var fm = FMStore.shared

    var body: some View {
        NavigationStack {
            ZStack {
                Trla.backdrop

                List {
                    ForEach(Array(player.queue.enumerated()), id: \.element.id) { index, song in
                        row(song, number: index + 1)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 3, leading: 12, bottom: 3, trailing: 12))
                            // 左滑直接删，不用先进编辑态
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    remove(song)
                                } label: {
                                    Label("移除", systemImage: "trash")
                                }
                            }
                            // 长按即拖，划过哪一行就重排到哪一行
                            .onDrag {
                                draggingID = song.id
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                return NSItemProvider(object: song.id as NSString)
                            }
                            .onDrop(of: [.text],
                                    delegate: QueueDropDelegate(
                                        targetID: song.id,
                                        dragging: { draggingID },
                                        onEnter: { id in
                                            withAnimation(.easeInOut(duration: 0.16)) {
                                                player.moveQueue(id: id, before: song.id)
                                            }
                                        },
                                        onFinish: { draggingID = nil }
                                    ))
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("播放队列 \(player.queue.count) 首")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("收起") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .sheet(item: $addingSong) { song in
            AddToPlaylistSheet(song: song)
                .environmentObject(library)
                .swipeBackToDismiss()
        }
        .sheet(item: $infoSong) { song in
            SongInfoSheet(song: song)
                .environmentObject(library)
                .environmentObject(player)
                .swipeBackToDismiss()
        }
        .sheet(item: $commentsSong) { song in
            CommentSheet(song: song)
                .swipeBackToDismiss()
        }
    }

    private func remove(_ song: Song) {
        guard song.id != player.currentSong?.id else {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            return
        }
        withAnimation(.easeOut(duration: 0.2)) {
            player.removeFromQueue(song)
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    @ViewBuilder
    private func row(_ song: Song, number: Int) -> some View {
        let isCurrent = song.id == player.currentSong?.id

        HStack(spacing: 2) {
            Button {
                player.togglePlay(song, queue: player.queue)
            } label: {
                HStack(spacing: 10) {
                    // 序号：当前在播那首换成声波，其余显示两位等宽编号
                    Group {
                        if isCurrent {
                            Image(systemName: player.isPlaying ? "waveform" : "pause.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(Trla.accent)
                                .symbolEffect(.variableColor.iterative, isActive: player.isPlaying)
                        } else {
                            Text("\(number)")
                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(Trla.ink4)
                        }
                    }
                    .frame(width: 24)

                    CoverArt(song: song, size: 44, corner: 10)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title)
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(isCurrent ? Trla.accent : Trla.ink)
                            .lineLimit(1)
                        Text(song.artist)
                            .font(.system(size: 11))
                            .foregroundStyle(Trla.ink3)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 6)

                    Text(Self.shortDuration(song.duration))
                        .font(.system(size: 11, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Trla.ink4)
                }
                .padding(.leading, 9)
                .padding(.vertical, 6)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableRow(scale: 0.992, dim: 0.94))

            // 常驻的 ⋯：收藏 / 喜欢 / 下载这些不该只能靠长按猜，
            // 也不该只有正在播的那一行能弹（老板 2026-12-24 指出的问题）
            Menu {
                menuItems(song)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Trla.ink4)
                    .frame(width: 34, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableRow(scale: 0.94, dim: 0.9))
            .padding(.trailing, 4)
        }
        .frame(height: 64)
        .liquidGlass(radius: 16, tint: isCurrent ? Trla.accent : nil)
        .contextMenu {
            menuItems(song)
        }
    }

    /// 队列行的操作：长按和右侧 ⋯ 用的是同一份，改一处两处都变
    @ViewBuilder
    private func menuItems(_ song: Song) -> some View {
        Button {
            player.playNext(song)
        } label: {
            Label("下一首播放", systemImage: "text.line.first.and.arrowtriangle.forward")
        }

        // 喜欢 / 不喜欢是喂 FM 推荐的账本，跟「收藏」不是一回事：
        // 收藏进我的歌单，喜欢只影响以后推什么
        Button {
            fm.toggleLike(song)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } label: {
            Label(fm.isLiked(song.id) ? "取消喜欢" : "喜欢（多推这类）",
                  systemImage: fm.isLiked(song.id) ? "hand.thumbsup.fill" : "hand.thumbsup")
        }
        Button {
            fm.toggleDislike(song)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } label: {
            Label(fm.isDisliked(song.id) ? "取消不喜欢" : "不喜欢（少推这类）",
                  systemImage: fm.isDisliked(song.id) ? "hand.thumbsdown.fill" : "hand.thumbsdown")
        }

        Divider()

        Button {
            library.ensureSong(song)
            library.toggleLike(song.id)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } label: {
            Label(library.isLiked(song.id) ? "取消收藏" : "收藏",
                  systemImage: library.isLiked(song.id) ? "heart.slash" : "heart")
        }
        Button {
            DownloadManager.shared.enqueue(song)
        } label: {
            Label(song.localFile == nil ? "下载这首" : "已下载 · 重新下载",
                  systemImage: "arrow.down.circle")
        }
        Button {
            addingSong = song
        } label: {
            Label("加到歌单", systemImage: "text.badge.plus")
        }
        Button {
            infoSong = song
        } label: {
            Label("歌曲信息", systemImage: "info.circle")
        }
        Button {
            commentsSong = song
        } label: {
            Label("看评论", systemImage: "bubble.left.and.bubble.right")
        }

        Divider()

        Button {
            UIPasteboard.general.string = "\(song.title) - \(song.artist)"
        } label: {
            Label("复制歌名", systemImage: "doc.on.doc")
        }
        Button(role: .destructive) {
            remove(song)
        } label: {
            Label("从队列移除", systemImage: "trash")
        }
    }

    /// 时长：0:00 表示还不知道，就别印一个假的 0:00 上去
    private static func shortDuration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 1 else { return "--:--" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// 队列拖拽的落点代理：划进哪一行，就把手里那首挪到那行前面
private struct QueueDropDelegate: DropDelegate {
    let targetID: String
    let dragging: () -> String?
    let onEnter: (String) -> Void
    let onFinish: () -> Void

    func dropEntered(info: DropInfo) {
        guard let id = dragging(), id != targetID else { return }
        onEnter(id)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        onFinish()
        return true
    }
}

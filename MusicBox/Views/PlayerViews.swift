import SwiftUI
import UIKit

// MARK: - 迷你播放条

struct MiniPlayerView: View {
    @EnvironmentObject private var player: PlayerEngine
    @State private var showFullPlayer = false
    /// 迷你条第二行跟着歌词走（Aduoer / 歌一刀 都有这个开关）
    @AppStorage("trla.miniLyric") private var showMiniLyric = true

    var body: some View {
        if let song = player.currentSong {
            Button {
                showFullPlayer = true
            } label: {
                VStack(spacing: 0) {
                    // 顶部细进度
                    GeometryReader { geo in
                        let ratio = player.duration > 0
                            ? min(max(player.currentTime / player.duration, 0), 1) : 0
                        ZStack(alignment: .leading) {
                            Color.white.opacity(0.07)
                            LinearGradient(colors: [Trla.accent, Trla.accent2],
                                           startPoint: .leading, endPoint: .trailing)
                                .frame(width: geo.size.width * ratio)
                        }
                    }
                    .frame(height: 2.5)
                    .clipShape(Capsule())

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
                                .foregroundStyle(.white)
                                .frame(width: 34, height: 34)
                                .background(
                                    LinearGradient(colors: [Trla.accent, Trla.accent.opacity(0.80)],
                                                   startPoint: .topLeading,
                                                   endPoint: .bottomTrailing),
                                    in: Circle()
                                )
                                .overlay(Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.7))
                                .shadow(color: Trla.accent.opacity(0.38), radius: 9, y: 3)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            player.next()
                        } label: {
                            Image(systemName: "forward.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Trla.ink2)
                                .frame(width: 30, height: 34)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                }
                .glassPanel(radius: 20)
                .padding(.horizontal, 14)
                .padding(.bottom, 5)
            }
            .buttonStyle(.plain)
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
                    UIPasteboard.general.string = "\(song.title) - \(song.artist)"
                } label: {
                    Label("复制歌名", systemImage: "doc.on.doc")
                }
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .fullScreenCover(isPresented: $showFullPlayer) {
                NowPlayingView()
            }
        }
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
        guard let index = LRCParser.index(at: player.currentTime - player.lyricOffset, in: lines) else { return nil }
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
    @State private var showArtist = false
    @State private var showAlbum = false
    /// 用户手动翻歌词期间暂停自动跟随
    @State private var userScrollHold = false
    @State private var holdWork: DispatchWorkItem?
    /// 下滑收起时跟手的位移
    @State private var dragOffset: CGFloat = 0
    /// 从封面算出来的色板：背景只在「跟着封面」用，封面光晕一直用
    @State private var coverPalette: [Color]?
    @State private var coverSaveMessage: String?
    @State private var lyricRefetching = false
    @State private var lyricRefetchMessage: String?
    @State private var posterRequest: LyricPosterRequest?

    enum Mode { case cover, lyrics }

    private var theme: VisualizerTheme {
        VisualizerTheme(rawValue: themeRaw) ?? .cosmicOcean
    }

    private var song: Song? { player.currentSong }

    private var energy: Double {
        guard player.duration > 0 else { return 0.4 }
        // 用秒内的位置做轻微起伏，让画面不是死循环
        return 0.45 + 0.35 * abs(sin(player.currentTime * 0.7))
    }

    var body: some View {
        ZStack {
            backdrop

            VStack(spacing: 0) {
                header
                Spacer(minLength: 8)

                if mode == .cover {
                    coverStage
                } else {
                    lyricsStage
                }

                Spacer(minLength: 10)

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
                        .buttonStyle(.plain)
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
                    .foregroundStyle(.white)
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
        .preferredColorScheme(.dark)
        .gesture(
            DragGesture(minimumDistance: 14)
                .onChanged { value in
                    // 竖直方向跟手，横向留给切歌，避免互相抢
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
                        // 左滑下一首，右滑上一首
                        if abs(dx) > 95 {
                            if dx < 0 { player.next() } else { player.previous() }
                        }
                    }
                }
        )
        .sheet(item: $posterRequest) { request in
            LyricPosterSheet(song: request.song, text: request.text)
        }
        .sheet(isPresented: $showQueue) {
            QueueSheet()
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
        .onChange(of: themeRaw) { _, _ in refreshCoverPalette() }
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

            OceanVisualizer(theme: theme,
                            paletteOverride: theme == .coverMatch ? coverPalette : nil,
                            isAnimating: player.isPlaying,
                            energy: energy)
                .ignoresSafeArea()
                .opacity(0.55)

            if let song {
                CoverArt(song: song, size: 460, corner: 60)
                    .blur(radius: 110)
                    .opacity(0.42)
                    .ignoresSafeArea()
            }

            LinearGradient(colors: [Color.black.opacity(0.30),
                                    Color.black.opacity(0.05),
                                    Color.black.opacity(0.55)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        }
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

    private func shortSource(_ via: String) -> String {
        if via.contains("本地") { return "本地文件" }
        if via.contains("酷我") { return "酷我" }
        if via.contains("网易云") { return "网易云" }
        return via.replacingOccurrences(of: "音源脚本 · ", with: "脚本 ")
    }

    private func metaChip(icon: String, text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 8, weight: .semibold))
            Text(text).font(.system(size: 9.5, weight: .medium))
        }
        .foregroundStyle(Trla.ink3)
        .padding(.horizontal, 7)
        .padding(.vertical, 3.5)
        .background(Capsule().fill(Color.white.opacity(0.06)))
        .overlay(Capsule().stroke(Color.white.opacity(0.09), lineWidth: 0.7))
    }

    private var header: some View {
        HStack {
            CircleIconButton(icon: "chevron.down", size: 38) { dismiss() }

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

            Menu {
                ForEach(VisualizerTheme.allCases) { item in
                    Button {
                        withAnimation(.easeInOut(duration: 0.4)) { themeRaw = item.rawValue }
                    } label: {
                        Label(item.rawValue, systemImage: item == theme ? "checkmark" : "sparkles")
                    }
                }
            } label: {
                ZStack {
                    Circle().fill(Color.white.opacity(0.08))
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.10), lineWidth: 0.8))
                    Image(systemName: "sparkles")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Trla.ink2)
                }
                .frame(width: 38, height: 38)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
    }

    // MARK: 封面

    private var coverStage: some View {
        VStack(spacing: 20) {
            if let song {
                CoverArt(song: song, size: coverSide, corner: 28)
                    .overlay(
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6)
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
                .buttonStyle(.plain)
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
                    .buttonStyle(.plain)
                }

                if song != nil {
                    HStack(spacing: 6) {
                        metaChip(icon: "waveform", text: qualityBadge(player.preferredQuality))
                        if let via = player.resolvedVia {
                            metaChip(icon: "dot.radiowaves.left.and.right", text: shortSource(via))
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
                } else if let via = player.resolvedVia {
                    // 明明白白告诉用户这首歌最后是谁给的地址
                    HStack(spacing: 4) {
                        Image(systemName: "waveform")
                            .font(.system(size: 8.5, weight: .semibold))
                        Text(via)
                            .font(.system(size: 10))
                    }
                    .foregroundStyle(Trla.ink4)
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

    private var currentLyricIndex: Int? {
        LRCParser.index(at: player.currentTime - player.lyricOffset, in: lyricLines)
    }

    private var lyricsStage: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                if lyricLines.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "text.alignleft")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(Color.white.opacity(0.16))
                        Text(player.isResolving ? "正在取播放地址…" : "这首歌还没有歌词")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Trla.ink3)

                        if !player.isResolving, song != nil, lyricLines.isEmpty {
                            Button {
                                refetchLyric()
                            } label: {
                                HStack(spacing: 5) {
                                    if lyricRefetching {
                                        ProgressView().scaleEffect(0.55).tint(.white)
                                    } else {
                                        Image(systemName: "arrow.triangle.2.circlepath")
                                            .font(.system(size: 10, weight: .semibold))
                                    }
                                    Text(lyricRefetching ? "正在找歌词…" : "去网上找歌词")
                                        .font(.system(size: 11.5, weight: .semibold))
                                }
                                .foregroundStyle(Trla.accent)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 7)
                                .background(Capsule().stroke(Trla.accent.opacity(0.4), lineWidth: 0.8))
                            }
                            .buttonStyle(.plain)
                            .disabled(lyricRefetching)

                            if let message = lyricRefetchMessage {
                                Text(message)
                                    .font(.system(size: 11))
                                    .foregroundStyle(Trla.ink4)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 130)
                } else {
                    VStack(spacing: 22) {
                        ForEach(Array(lyricLines.enumerated()), id: \.element.id) { index, line in
                            // 点歌词直接跳到那一句（LyricLine.time 是毫秒）
                            Button {
                                player.seek(to: line.time / 1000 + player.lyricOffset)
                                if !player.isPlaying { player.resume() }
                            } label: {
                                Text(line.text)
                                    .font(.system(size: index == currentLyricIndex ? 20 : 15.5,
                                                  weight: index == currentLyricIndex ? .bold : .regular))
                                    .foregroundStyle(index == currentLyricIndex
                                                     ? Trla.ink
                                                     : Color.white.opacity(0.32))
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: .infinity)
                                    .opacity(index == currentLyricIndex ? 1.0 : 0.84)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .id(index)
                            .contextMenu {
                                if let song, !line.text.trimmingCharacters(in: .whitespaces).isEmpty {
                                    Button {
                                        posterRequest = LyricPosterRequest(song: song, text: line.text)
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
            .onChange(of: currentLyricIndex) { _, newValue in
                // 用户正在手动翻歌词时先不抢，停手 2.5 秒后恢复跟随
                guard !userScrollHold else { return }
                if let value = newValue {
                    withAnimation(.easeInOut(duration: 0.34)) {
                        proxy.scrollTo(value, anchor: .center)
                    }
                }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 6).onChanged { _ in
                    userScrollHold = true
                    holdWork?.cancel()
                    let work = DispatchWorkItem { userScrollHold = false }
                    holdWork = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
                }
            )
        }
        .frame(maxHeight: .infinity)
        .mask(
            LinearGradient(colors: [.clear, .white, .white, .clear],
                           startPoint: .top, endPoint: .bottom)
        )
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
            .background(Capsule().fill(Color.white.opacity(0.06)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 0.7))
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
        VStack(spacing: 2) {
            progressArea
            controls
        }
        .padding(.vertical, 14)
        .background {
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(
                    LinearGradient(colors: [Color.white.opacity(0.085), Color.white.opacity(0.032)],
                                   startPoint: .top, endPoint: .bottom)
                )
                .overlay(
                    // 顶部一层很淡的品牌色，让面板不是纯灰
                    RoundedRectangle(cornerRadius: 30, style: .continuous)
                        .fill(
                            LinearGradient(colors: [Trla.accent.opacity(0.12), Color.clear],
                                           startPoint: .top,
                                           endPoint: .center)
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 30, style: .continuous)
                        .strokeBorder(
                            LinearGradient(colors: [Color.white.opacity(0.20), Color.white.opacity(0.03)],
                                           startPoint: .top, endPoint: .bottom),
                            lineWidth: 0.8
                        )
                )
                .shadow(color: .black.opacity(0.34), radius: 22, y: 12)
        }
        .padding(.horizontal, 14)
    }

    // MARK: 进度

    private var progressArea: some View {
        VStack(spacing: 2) {
            SeekBar(progress: player.duration > 0 ? player.currentTime / player.duration : 0) { ratio in
                player.seek(to: ratio * max(player.duration, 1))
            }
            HStack {
                Text(timeString(player.currentTime))
                Spacer()
                Text(timeString(player.duration))
            }
            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
            .foregroundStyle(Trla.ink3)
        }
        .padding(.horizontal, 26)
    }

    // MARK: 控制

    private var controls: some View {
        HStack(spacing: 0) {
            Button {
                player.isShuffle.toggle()
            } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(player.isShuffle ? Trla.accent : Trla.ink3)
                    .frame(width: 52, height: 44)
            }
            .buttonStyle(.plain)

            Spacer(minLength: 0)

            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 25))
                    .foregroundStyle(Trla.ink)
                    .frame(width: 56, height: 56)
            }
            .buttonStyle(.plain)

            Spacer(minLength: 0)

            Button {
                player.togglePlayPause()
            } label: {
                ZStack {
                    Circle()
                        .fill(LinearGradient(colors: [Color.white, Color.white.opacity(0.86)],
                                             startPoint: .top, endPoint: .bottom))
                        .frame(width: 70, height: 70)
                        .shadow(color: .white.opacity(0.22), radius: 18, y: 6)
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 27, weight: .bold))
                        .foregroundStyle(.black)
                        .offset(x: player.isPlaying ? 0 : 1.5)
                }
            }
            .buttonStyle(.plain)

            Spacer(minLength: 0)

            Button {
                player.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 25))
                    .foregroundStyle(Trla.ink)
                    .frame(width: 56, height: 56)
            }
            .buttonStyle(.plain)

            Spacer(minLength: 0)

            Button {
                player.cycleRepeatMode()
            } label: {
                Image(systemName: player.repeatMode.icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(player.repeatMode == .off ? Trla.ink3 : Trla.accent)
                    .frame(width: 52, height: 44)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 22)
        .padding(.top, 8)
    }

    // MARK: 底部

    private func rateText(_ rate: Float) -> String {
        let whole = rate.truncatingRemainder(dividingBy: 1)
        if abs(whole) < 0.001 { return "\(Int(rate))x" }
        return "\(rate)x"
    }

    private var bottomBar: some View {
        HStack(spacing: 0) {
            Button {
                guard let song else { return }
                library.ensureSong(song)
                library.toggleLike(song.id)
            } label: {
                Image(systemName: isLiked ? "heart.fill" : "heart")
                    .font(.system(size: 18))
                    .foregroundStyle(isLiked ? Trla.accent : Trla.ink3)
                    .frame(width: 46, height: 42)
            }
            .buttonStyle(.plain)

            Spacer(minLength: 0)

            Button {
                withAnimation(.snappy(duration: 0.28)) {
                    mode = (mode == .cover ? .lyrics : .cover)
                }
            } label: {
                Image(systemName: mode == .cover ? "text.alignleft" : "photo")
                    .font(.system(size: 18))
                    .foregroundStyle(mode == .lyrics ? Trla.accent : Trla.ink3)
                    .frame(width: 46, height: 42)
            }
            .buttonStyle(.plain)

            Spacer(minLength: 0)

            Menu {
                ForEach(PlayerEngine.rateOptions, id: \.self) { option in
                    Button {
                        player.setRate(option)
                    } label: {
                        if abs(player.playbackRate - option) < 0.01 {
                            Label(rateText(option), systemImage: "checkmark")
                        } else {
                            Text(rateText(option))
                        }
                    }
                }
                Divider()
                Button("恢复正常 1x") { player.setRate(1.0) }
            } label: {
                Text(rateText(player.playbackRate))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(abs(player.playbackRate - 1.0) < 0.01 ? Trla.ink3 : Trla.accent)
                    .frame(width: 46, height: 42)
                    .contentShape(Rectangle())
            }

            Spacer(minLength: 0)

            Button {
                guard let song else { return }
                library.ensureSong(song)
                DownloadManager.shared.enqueue(song)
            } label: {
                downloadIcon
                    .frame(width: 46, height: 42)
            }
            .buttonStyle(.plain)

            Spacer(minLength: 0)

            Button {
                showQueue = true
            } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 18))
                    .foregroundStyle(Trla.ink3)
                    .frame(width: 46, height: 42)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 32)
        .padding(.top, 6)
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

    private func timeString(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: - 播放队列

struct QueueSheet: View {
    @EnvironmentObject private var player: PlayerEngine
    @Environment(\.dismiss) private var dismiss

    @State private var editMode: EditMode = .inactive

    var body: some View {
        NavigationStack {
            ZStack {
                Trla.backdrop

                List {
                    ForEach(player.queue) { song in
                        row(song)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 2, leading: 10, bottom: 2, trailing: 10))
                    }
                    .onMove { player.moveQueue(from: $0, to: $1) }
                    .onDelete { player.removeQueue(atOffsets: $0) }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .environment(\.editMode, $editMode)
            }
            .navigationTitle("播放队列 \(player.queue.count) 首")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(editMode == .active ? "完成" : "排序") {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            editMode = editMode == .active ? .inactive : .active
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("收起") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private func row(_ song: Song) -> some View {
        let isCurrent = song.id == player.currentSong?.id

        Button {
            player.play(song, queue: player.queue)
        } label: {
            HStack(spacing: 11) {
                CoverArt(song: song, size: 42, corner: 10)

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

                if isCurrent {
                    Image(systemName: player.isPlaying ? "waveform" : "pause.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Trla.accent)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .liquidGlass(radius: 16, tint: isCurrent ? Trla.accent : nil)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                player.playNext(song)
            } label: {
                Label("下一首播放", systemImage: "text.line.first.and.arrowtriangle.forward")
            }
            Button(role: .destructive) {
                player.removeFromQueue(song)
            } label: {
                Label("从队列移除", systemImage: "trash")
            }
        }
    }
}

import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - 本地歌曲

/// 「我的音乐」从发现页搬到这里：本地导入和下载落盘的全部歌曲。
/// 独立成页是因为动辄上百首，直接摊在收藏页会把「我喜欢」挤出屏幕外。
struct LocalSongsView: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var showImporter = false
    @State private var toast: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                summaryBar

                if library.songs.isEmpty {
                    ScrollView { emptyState.padding(.top, 28) }
                } else {
                    ScrollView(showsIndicators: false) {
                        LazyVStack(spacing: 4) {
                            ForEach(library.songs) { song in
                                SongRowView(song: song,
                                            followPlayer: true,
                                            onTap: {
                                                PlayerEngine.shared.togglePlay(song, queue: library.songs)
                                            })
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 10)
                    }
                }
            }
            .background(Trla.bg0)
            .navigationTitle("本地歌曲")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showImporter = true } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 14, weight: .semibold))
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
            }
            .sheet(isPresented: $showImporter) {
                SystemFilePicker(types: [.audio], allowsMultiple: true) { urls in
                    showImporter = false
                    guard !urls.isEmpty else { return }
                    library.lastImportError = nil
                    var count = 0
                    for url in urls {
                        if library.importAudio(from: url) != nil { count += 1 }
                    }
                    showToast(count > 0 ? "已导入 \(count) 首" : (library.lastImportError ?? "导入失败"))
                }
                .ignoresSafeArea()
            }
            .trlaToast(toast, edge: .top)
        }
    }

    private var summaryBar: some View {
        HStack(spacing: 8) {
            Text("\(library.songs.count) 首")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Trla.ink2)
            Spacer()
            Button {
                library.rescanFolder()
                showToast("本地已有 \(library.songs.count) 首")
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Trla.ink2)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Trla.w(0.07), in: Capsule())
            }
            .buttonStyle(PressableIcon(scale: 0.94, dim: 0.8))
        }
        .padding(.horizontal, 18)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }

    private var emptyState: some View {
        TrlaEmptyState(
            icon: "square.and.arrow.down",
            title: "还没有本地歌曲",
            hint: "点右上角 + 从「文件」选歌；\n或把音频放进「文件」→ 我的 iPhone → Trla，再点刷新",
            actionTitle: "导入歌曲",
            action: { showImporter = true }
        )
        .padding(.horizontal, 18)
    }

    private func showToast(_ text: String) {
        withAnimation(.easeOut(duration: 0.15)) { toast = text }
        Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            withAnimation(.easeIn(duration: 0.2)) { toast = nil }
        }
    }
}

// MARK: - 收藏

struct LikedView: View {
    @EnvironmentObject private var library: LibraryStore
    @ObservedObject private var sourceEngine = SourceEngine.shared

    @State private var showImport = false
    @State private var importText = ""
    @State private var isImporting = false
    @State private var importMessage: String?
    @State private var selectedPlaylist: Playlist?
    @State private var showNewPlaylist = false
    @State private var newPlaylistName = ""
    /// 点开的收藏歌单（在线）
    @State private var openedSavedPlaylist: SavedPlaylist?
    /// 本地歌曲全列表（统计条第三格点进来）
    @State private var showLocalSongs = false
    /// 齿轮：设置整块收进这里，谁天天去设置
    @State private var showSettings = false
    /// 下载页不再是 tab，从「我的」一行进来
    @State private var showDownloads = false

    private var userPlaylists: [Playlist] {
        library.playlists.filter { $0.id != "liked" }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                header

                statsStrip

                quickEntries

                if let importMessage {
                    Text(importMessage)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.orange.opacity(0.85))
                        .padding(.horizontal, 18)
                        // 点一下也能自己收掉
                        .onTapGesture {
                            withAnimation(.easeOut(duration: 0.2)) { self.importMessage = nil }
                        }
                }

                SectionHeader(text: "歌单")
                VStack(spacing: 8) {
                    ForEach(userPlaylists) { playlist in
                        playlistRow(playlist)
                    }
                    newPlaylistCard
                }
                .padding(.horizontal, 18)

                if !library.savedPlaylists.isEmpty {
                    HStack(alignment: .firstTextBaseline) {
                        SectionHeader(text: "收藏的歌单")
                        Spacer()
                        Text("\(library.savedPlaylists.count) 个")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Trla.ink4)
                            .padding(.trailing, 18)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(library.savedPlaylists) { item in
                                savedPlaylistCell(item)
                            }
                        }
                        .padding(.horizontal, 18)
                    }
                }

                if !library.historySongs.isEmpty {
                    HStack(alignment: .firstTextBaseline) {
                        SectionHeader(text: "最近播放")
                        Spacer()
                        if library.historySongs.count > 12 {
                            Text("\(library.historySongs.count) 首")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Trla.ink4)
                                .padding(.trailing, 10)
                        }
                        Button {
                            library.clearHistory()
                        } label: {
                            Text("清空")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Trla.ink3)
                        }
                        .buttonStyle(PressableRow(scale: 0.97, dim: 0.7))
                        .padding(.trailing, 18)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(Array(library.historySongs.prefix(12))) { song in
                                Button {
                                    PlayerEngine.shared.togglePlay(song, queue: library.historySongs)
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        CoverView(song: song, size: 96, corner: 14)
                                        Text(song.title)
                                            .font(.system(size: 11.5, weight: .medium))
                                            .foregroundStyle(Trla.ink)
                                            .lineLimit(1)
                                            .frame(width: 96, alignment: .leading)
                                    }
                                }
                                .buttonStyle(PressableRow(scale: 0.97, dim: 0.7))
                                .contextMenu {
                                    Button {
                                        PlayerEngine.shared.togglePlay(song, queue: library.historySongs)
                                    } label: { Label("播放", systemImage: "play.fill") }
                                    Button {
                                        PlayerEngine.shared.insertNext(song)
                                    } label: { Label("下一首播放", systemImage: "text.line.first.and.arrowtriangle.forward") }
                                    Button(role: .destructive) {
                                        library.removeHistory(song.id)
                                    } label: { Label("从最近播放移除", systemImage: "minus.circle") }
                                }
                            }
                        }
                        .padding(.horizontal, 18)
                    }
                }

                HStack(alignment: .firstTextBaseline) {
                    SectionHeader(text: "我喜欢")
                    Spacer()
                    if !library.likedSongs.isEmpty {
                        let pending = library.likedSongs.filter { $0.localFile == nil }.count
                        Button {
                            guard let first = library.likedSongs.randomElement() else { return }
                            PlayerEngine.shared.isShuffle = true
                            PlayerEngine.shared.play(first, queue: library.likedSongs)
                        } label: {
                            Image(systemName: "shuffle")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Trla.ink2)
                        }
                        .buttonStyle(PressableIcon())
                        .padding(.trailing, 12)

                        Button {
                            downloadAllLiked()
                        } label: {
                            Label(pending > 0 ? "全部下载（\(pending)）" : "已全部下载",
                                  systemImage: pending > 0 ? "arrow.down.circle" : "checkmark.circle")
                                .font(.system(size: 11.5))
                                .foregroundStyle(pending > 0 ? Trla.ink2 : Trla.ink3)
                        }
                        .buttonStyle(PressableIcon(scale: 0.94, dim: 0.8))
                        .disabled(pending == 0)
                        .padding(.trailing, 18)
                    }
                }

                if library.likedSongs.isEmpty {
                    emptyState
                        .transition(.opacity.combined(with: .scale(scale: 0.98)))
                } else {
                    LazyVStack(spacing: 4) {
                        ForEach(library.likedSongs) { song in
                            SongRowView(song: song,
                                        followPlayer: true,
                                        onTap: {
                                            PlayerEngine.shared.togglePlay(song, queue: library.likedSongs)
                                        })
                        }
                    }
                    .padding(.horizontal, 10)
                    // 取消收藏、清空、导入之后列表不要整块跳一下
                    .transition(.opacity)
                }

                Color.clear.frame(height: 8)
            }
            .animation(.easeOut(duration: 0.24), value: library.likedSongs.count)
        }
        // 导入结果不留着一行橙字赖在页面上：8 秒自己收，点一下也能收
        .onChange(of: importMessage) { _, newValue in
            guard let newValue else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
                if importMessage == newValue {
                    withAnimation(.easeOut(duration: 0.25)) { importMessage = nil }
                }
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsPageView()
                .environmentObject(library)
                .environmentObject(PlayerEngine.shared)
                .swipeBackToDismiss()
        }
        .sheet(isPresented: $showDownloads) {
            DownloadsView()
                .environmentObject(library)
                .environmentObject(PlayerEngine.shared)
                .swipeBackToDismiss()
        }
        .sheet(item: $selectedPlaylist) { playlist in
            PlaylistDetailView(playlistID: playlist.id)
                .environmentObject(library)
                .environmentObject(PlayerEngine.shared)
                .swipeBackToDismiss()
        }
        .sheet(item: $openedSavedPlaylist) { item in
            OnlinePlaylistView(playlistID: item.id, title: item.name, cover: item.cover)
                .environmentObject(PlayerEngine.shared)
                .environmentObject(library)
                .swipeBackToDismiss()
        }
        .alert("导入网易云歌单", isPresented: $showImport) {
            TextField("歌单链接或 id", text: $importText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("取消", role: .cancel) { importText = "" }
            Button("导入") { importPlaylist() }
        } message: {
            Text("网易云、QQ 音乐的歌单链接都能贴，短链会自动解析")
        }
        .alert("新建歌单", isPresented: $showNewPlaylist) {            TextField("歌单名", text: $newPlaylistName)
            Button("取消", role: .cancel) { newPlaylistName = "" }
            Button("创建") {
                let name = newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return }
                library.addPlaylist(name: name, songs: [])
                importMessage = "已创建歌单「\(name)」"
            }
        } message: {
            Text("建好以后可以在任意歌曲上长按，选「加到歌单」")
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("我的")
                .font(.system(size: 32, weight: .bold))
                .foregroundStyle(Trla.ink)

            Spacer()

            if isImporting {
                HStack(spacing: 6) {
                    ProgressView().scaleEffect(0.6).tint(Trla.ink)
                    Text("导入中…")
                        .font(.system(size: 12))
                        .foregroundStyle(Trla.w(0.45))
                }
            } else {
                Button {
                    showImport = true
                } label: {
                    Label("导入歌单", systemImage: "square.and.arrow.down")
                        .font(.system(size: 12))
                        .foregroundStyle(Trla.w(0.5))
                }
                .buttonStyle(PressableRow(scale: 0.97, dim: 0.7))
            }

            // 设置收进这颗齿轮：最低频的一块，不该占一级入口
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(Trla.ink)
                    .frame(width: 34, height: 34)
                    .background(Trla.bg1, in: Circle())
                    .overlay(Circle().strokeBorder(Trla.w(0.10), lineWidth: 0.8))
            }
            .buttonStyle(PressableIcon())
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
    }

    /// 下载与音源管理：两件不该占 tab、也不能藏进设置第二层的事
    private var quickEntries: some View {
        VStack(spacing: 0) {
            Button {
                showDownloads = true
            } label: {
                quickEntryRow(icon: "arrow.down.circle",
                              title: "已下载",
                              detail: "\(library.downloadedSongs.count) 首")
            }
            .buttonStyle(PressableRow(scale: 0.992, dim: 0.92))

            Rectangle()
                .fill(Trla.w(0.06))
                .frame(height: 0.8)
                .padding(.leading, 52)

            Button {
                NotificationCenter.default.post(name: .trlaOpenScripts, object: nil)
            } label: {
                quickEntryRow(icon: "antenna.radiowaves.left.and.right",
                              title: "音源管理",
                              detail: sourceEngine.isLoaded ? "已就绪" : "未导入")
            }
            .buttonStyle(PressableRow(scale: 0.992, dim: 0.92))
        }
        .liquidGlass(radius: 20)
        .padding(.horizontal, 18)
    }

    private func quickEntryRow(icon: String, title: String, detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Trla.accent)
                .frame(width: 22)

            Text(title)
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(Trla.ink)

            Spacer(minLength: 6)

            Text(detail)
                .font(.system(size: 12))
                .foregroundStyle(Trla.ink3)
                .monospacedDigit()

            Image(systemName: "chevron.right")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Trla.ink4)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .contentShape(Rectangle())
    }

    /// 家底三格：收藏页顶部不该只有一个孤零零的大标题
    private var statsStrip: some View {
        HStack(spacing: 0) {
            statCell(value: "\(library.likedSongs.count)",
                     label: "我喜欢",
                     icon: "heart.fill",
                     tint: Trla.accent)
            statDivider
            statCell(value: "\(userPlaylists.count)",
                     label: "歌单",
                     icon: "music.note.list",
                     tint: Trla.accent2)
            statDivider
            statCell(value: "\(library.songs.count)",
                     label: "本地歌曲",
                     icon: "internaldrive.fill",
                     tint: Color(red: 0.42, green: 0.80, blue: 0.68),
                     action: { showLocalSongs = true })
        }
        .padding(.vertical, 13)
        .liquidGlass(radius: 20)
        .padding(.horizontal, 18)
        .sheet(isPresented: $showLocalSongs) {
            LocalSongsView()
                .environmentObject(library)
                .environmentObject(PlayerEngine.shared)
                .swipeBackToDismiss()
        }
    }

    private var statDivider: some View {
        Rectangle()
            .fill(Trla.w(0.07))
            .frame(width: 0.8, height: 28)
    }

    @ViewBuilder
    private func statCell(value: String, label: String, icon: String, tint: Color,
                          action: (() -> Void)? = nil) -> some View {
        if let action {
            Button(action: action) {
                statCellBody(value: value, label: label, icon: icon, tint: tint)
            }
            .buttonStyle(PressableIcon(scale: 0.94, dim: 0.8))
        } else {
            statCellBody(value: value, label: label, icon: icon, tint: tint)
        }
    }

    private func statCellBody(value: String, label: String, icon: String, tint: Color) -> some View {
        VStack(spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 9.5))
                    .foregroundStyle(tint.opacity(0.9))
                Text(value)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(Trla.ink)
                    .monospacedDigit()
            }
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Trla.w(0.42))
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    

    /// 收藏的在线歌单：只存元信息，点开再拉歌
    private func savedPlaylistCell(_ item: SavedPlaylist) -> some View {
        Button {
            openedSavedPlaylist = item
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                RemoteCover(url: item.cover, size: 96, corner: 14)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(Trla.ink)
                            .padding(4)
                            .background(Color.black.opacity(0.42), in: Circle())
                            .padding(5)
                    }
                Text(item.name)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Trla.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(width: 96, alignment: .leading)

                Text(savedPlaylistMeta(item))
                    .font(.system(size: 9.5))
                    .foregroundStyle(Trla.ink4)
                    .lineLimit(1)
                    .frame(width: 96, alignment: .leading)
            }
        }
        .buttonStyle(PressableRow(scale: 0.97, dim: 0.7))
        .contextMenu {
            Button {
                openedSavedPlaylist = item
            } label: {
                Label("打开", systemImage: "list.bullet")
            }
            Button {
                downloadSavedPlaylist(item)
            } label: {
                Label("下载整单（离线听）", systemImage: "arrow.down.circle")
            }

            Button(role: .destructive) {
                library.removeSavedPlaylist(item.id)
            } label: {
                Label("取消收藏", systemImage: "heart.slash")
            }
        }
    }

    /// 把一个收藏的在线歌单整单排进下载队列 —— 收藏只是地址，真要离线听还得把文件拉下来
    private func downloadSavedPlaylist(_ item: SavedPlaylist) {
        importMessage = "正在取「\(item.name)」的曲目…"
        MusicSearchService.shared.fetchPlaylist(id: item.id) { fetch, message in
            guard let fetch, !fetch.songs.isEmpty else {
                importMessage = message ?? "这个歌单没取到歌曲"
                return
            }
            let targets = fetch.songs.filter { $0.localFile == nil }
            guard !targets.isEmpty else {
                importMessage = "「\(item.name)」里的歌都已经下载过了"
                return
            }
            for song in targets {
                library.ensureSong(song)
                DownloadManager.shared.enqueue(song)
            }
            importMessage = "「\(item.name)」已排入下载 \(targets.count) 首，去「下载」页看进度"
            Diagnostics.ok("整单下载", "\(item.name) → \(targets.count) 首")
        }
    }

    /// 收藏里还没落地的，一次性排进下载队列
    private func savedPlaylistMeta(_ item: SavedPlaylist) -> String {
        var parts: [String] = []
        if item.trackCount > 0 { parts.append("\(item.trackCount) 首") }
        if !item.creator.isEmpty { parts.append(item.creator) }
        return parts.isEmpty ? "歌单" : parts.joined(separator: " · ")
    }

    private func downloadAllLiked() {
        let targets = library.likedSongs.filter { $0.localFile == nil }
        guard !targets.isEmpty else { return }
        for song in targets {
            library.ensureSong(song)
            DownloadManager.shared.enqueue(song)
        }
        importMessage = "已把 \(targets.count) 首加入下载队列，去「下载」页看进度"
    }

    private func playlistRow(_ playlist: Playlist) -> some View {
        Button {
            selectedPlaylist = playlist
        } label: {
            HStack(spacing: 12) {
                PlaylistMosaicCover(songs: library.songs(in: playlist), size: 46, corner: 12)

                VStack(alignment: .leading, spacing: 3) {
                    Text(playlist.name)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Trla.ink)
                        .lineLimit(1)
                    Text("\(playlist.songIDs.count) 首")
                        .font(.system(size: 11))
                        .foregroundStyle(Trla.w(0.35))
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Trla.w(0.2))
            }
            .padding(12)
            .liquidGlass(radius: 18)
        }
        .buttonStyle(PressableIcon())
    }

    /// 空歌单不是问题，给用户一条能立刻走的路，而不是一屏空白
    private var emptyState: some View {
        TrlaEmptyState(
            icon: "heart",
            title: "还没有收藏",
            hint: "播放时点个心，歌就收在这里",
            actionTitle: "去首页找歌",
            secondaryTitle: "导入网易云歌单",
            action: { NotificationCenter.default.post(name: .trlaOpenDiscover, object: nil) },
            secondaryAction: { showImport = true }
        )
        .padding(.top, 6)
    }

    /// 歌单区的「新建」虚线卡：不建歌单也能看到入口
    private var newPlaylistCard: some View {
        Button {
            newPlaylistName = ""
            showNewPlaylist = true
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Trla.w(0.05))
                    Image(systemName: "plus")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Trla.ink3)
                }
                .frame(width: 46, height: 46)

                Text("新建歌单")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Trla.ink2)

                Spacer(minLength: 0)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Trla.w(0.10),
                                  style: StrokeStyle(lineWidth: 0.9, dash: [4, 3]))
            )
        }
        .buttonStyle(PressableIcon(scale: 0.94, dim: 0.8))
    }

    private func importPlaylist() {
        let text = importText
        importText = ""

        if let id = Self.extractPlaylistID(from: text) {
            startImport(id: id)
            return
        }

        // 不带 id 的链接多半是 App 里「分享」出来的短链（163cn.tv 那类），
        // 跟一次跳转就能拿到真正的歌单 id，不用老板自己去网页版翻长链
        if let link = MusicSearchService.firstLink(in: text) {
            isImporting = true
            importMessage = "正在解析分享短链…"
            MusicSearchService.shared.resolvePlaylistID(fromShortLink: link) { resolved in
                guard let resolved else {
                    isImporting = false
                    importMessage = "这条短链没解析出歌单，换成网页版的歌单长链再试一次"
                    return
                }
                startImport(id: resolved)
            }
            return
        }

        importMessage = "链接里没找到歌单 id"
    }

    private func startImport(id: String) {
        isImporting = true
        importMessage = nil

        MusicSearchService.shared.fetchPlaylist(id: id) { result, message in
            isImporting = false
            guard let result else {
                importMessage = message ?? "导入失败"
                return
            }
            library.addPlaylist(name: result.name, songs: result.songs)
            importMessage = "已导入「\(result.name)」，共 \(result.songs.count) 首"
        }
    }

    static func extractPlaylistID(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let pattern = "id=(\\d+)"
        if let regex = try? NSRegularExpression(pattern: pattern) {
            let range = NSRange(location: 0, length: (trimmed as NSString).length)
            if let match = regex.firstMatch(in: trimmed, range: range), match.numberOfRanges > 1 {
                return (trimmed as NSString).substring(with: match.range(at: 1))
            }
        }

        // QQ 音乐的歌单链接是路径式的：y.qq.com/n/ryqq/playlist/<数字>。
        // 拼上 tx-diss- 前缀，后面取歌就知道该去问 QQ 而不是网易云
        if let regex = try? NSRegularExpression(pattern: "/playlist/(\\d+)") {
            let range = NSRange(location: 0, length: (trimmed as NSString).length)
            if let match = regex.firstMatch(in: trimmed, range: range), match.numberOfRanges > 1 {
                return QQMusicService.playlistPrefix + (trimmed as NSString).substring(with: match.range(at: 1))
            }
        }

        if trimmed.allSatisfy({ $0.isNumber }) { return trimmed }
        return nil
    }
}

// MARK: - 歌单详情

struct PlaylistDetailView: View {
    let playlistID: String
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmingDelete = false
    @State private var toast: String?
    @State private var isSelecting = false
    @State private var selection: Set<String> = []
    /// 进页时整体轻轻上浮淡入，跟在线歌单页一个节奏，不再硬切进来
    @State private var entered = false

    private var playlist: Playlist? {
        library.playlists.first(where: { $0.id == playlistID })
    }

    private var songs: [Song] {
        guard let playlist else { return [] }
        return library.songs(in: playlist)
    }

    private var isLikedList: Bool { playlistID == "liked" }

    private var pendingCount: Int {
        songs.filter { $0.localFile == nil }.count
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 4) {
                    if !songs.isEmpty {
                        headerCard
                            .padding(.bottom, 8)
                    }

                    if songs.isEmpty {
                        emptyState
                            .transition(.opacity)
                    } else {
                        ForEach(songs) { song in
                            // 点击交给行自己处理，不用 Button 包——
                            // Button 会把长按吞掉，没在播的行就弹不出菜单了
                            SongRowView(song: song,
                                        removalPlaylistID: isLikedList ? nil : playlistID,
                                        isSelecting: isSelecting,
                                        isSelected: selection.contains(song.id),
                                        followPlayer: true,
                                        onTap: {
                                            if isSelecting {
                                                toggleSelect(song.id)
                                            } else {
                                                PlayerEngine.shared.togglePlay(song, queue: songs)
                                            }
                                        })
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
                .animation(.easeOut(duration: 0.24), value: songs.count)
                .opacity(entered ? 1 : 0)
                .offset(y: entered ? 0 : 12)
            }
            .background(
                Trla.backdrop
                    .ignoresSafeArea()
            )
            .navigationTitle(playlist?.name ?? "歌单")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                guard !entered else { return }
                withAnimation(.easeOut(duration: 0.30)) { entered = true }
            }
            .safeAreaInset(edge: .bottom) {
                if isSelecting {
                    selectionBar
                }
            }
            .overlay(alignment: .bottom) {
                if let toast {
                    Text(toast)
                        .font(.system(size: 12))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color(red: 0.09, green: 0.087, blue: 0.108).opacity(0.94), in: Capsule())
                        .overlay(Capsule().stroke(Trla.w(0.12), lineWidth: 0.5))
                        .padding(.bottom, 26)
                        .transition(.opacity)
                }
            }
            .alert("重命名歌单", isPresented: $renaming) {
                TextField("歌单名", text: $newName)
                Button("取消", role: .cancel) {}
                Button("保存") {
                    library.renamePlaylist(playlistID, to: newName)
                    flash("已重命名")
                }
            }
            .alert("删除这个歌单？", isPresented: $confirmingDelete) {
                Button("取消", role: .cancel) {}
                Button("删除", role: .destructive) {
                    if let playlist { library.deletePlaylist(playlist) }
                    dismiss()
                }
            } message: {
                Text("歌本身不会删，只是这个歌单没了。")
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(isSelecting ? "取消" : "完成") {
                        if isSelecting {
                            withAnimation(.easeOut(duration: 0.16)) {
                                isSelecting = false
                                selection.removeAll()
                            }
                        } else {
                            dismiss()
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        guard let first = songs.first else { return }
                        PlayerEngine.shared.isShuffle = false
                        PlayerEngine.shared.play(first, queue: songs)
                    } label: {
                        Image(systemName: "play.fill")
                    }
                    .disabled(songs.isEmpty)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            PlayerEngine.shared.isShuffle = true
                            if let first = songs.randomElement() { PlayerEngine.shared.play(first, queue: songs) }
                        } label: { Label("随机播放", systemImage: "shuffle") }
                        .disabled(songs.isEmpty)

                        Button {
                            withAnimation(.easeOut(duration: 0.16)) {
                                isSelecting = true
                                selection.removeAll()
                            }
                        } label: { Label("选择歌曲", systemImage: "checkmark.circle") }
                        .disabled(songs.isEmpty)

                        Button {
                            downloadAll()
                        } label: {
                            Label(pendingCount > 0 ? "全部下载（\(pendingCount)）" : "已全部下载",
                                  systemImage: pendingCount > 0 ? "arrow.down.circle" : "checkmark.circle")
                        }
                        .disabled(pendingCount == 0)

                        if !isLikedList {
                            Divider()
                            Button {
                                newName = playlist?.name ?? ""
                                renaming = true
                            } label: { Label("重命名", systemImage: "pencil") }
                            Button(role: .destructive) {
                                confirmingDelete = true
                            } label: { Label("删除歌单", systemImage: "trash") }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
        .preferredColorScheme(TrlaAppearance.storedScheme)
    }

    // MARK: 多选批量

    private var selectionBar: some View {
        HStack(spacing: 10) {
            Button {
                if selection.count == songs.count {
                    selection.removeAll()
                } else {
                    selection = Set(songs.map { $0.id })
                }
            } label: {
                Text(selection.count == songs.count ? "全不选" : "全选")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Trla.ink2)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Capsule().stroke(Trla.w(0.16), lineWidth: 0.8))
            }
            .buttonStyle(PressableRow(scale: 0.96, dim: 0.9))

            Text("已选 \(selection.count)")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Trla.ink3)

            Spacer(minLength: 0)

            Menu {
                if library.playlists.isEmpty {
                    Text("还没有歌单，先去建一个")
                }
                ForEach(library.playlists) { pl in
                    Button(pl.name) { batchAdd(to: pl.id) }
                }
            } label: {
                Image(systemName: "text.badge.plus")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(selection.isEmpty ? Trla.ink4 : Trla.ink2)
                    .frame(width: 36, height: 34)
            }
            .disabled(selection.isEmpty)

            Button {
                batchDownload()
            } label: {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(selection.isEmpty ? Trla.ink4 : Trla.ink2)
                    .frame(width: 36, height: 34)
            }
            .buttonStyle(PressableIcon())
            .disabled(selection.isEmpty)

            if !isLikedList {
                Button {
                    batchRemove()
                } label: {
                    Image(systemName: "minus.circle")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(selection.isEmpty ? Trla.ink4 : Trla.accent)
                        .frame(width: 36, height: 34)
                }
                .buttonStyle(PressableIcon())
                .disabled(selection.isEmpty)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 8)
        .liquidGlass(radius: 22)
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    private func toggleSelect(_ id: String) {
        if selection.contains(id) {
            selection.remove(id)
        } else {
            selection.insert(id)
        }
    }

    private func selectedSongs() -> [Song] {
        songs.filter { selection.contains($0.id) }
    }

    private func finishSelecting() {
        withAnimation(.easeOut(duration: 0.16)) {
            isSelecting = false
            selection.removeAll()
        }
    }

    private func batchAdd(to targetID: String) {
        let picks = selectedSongs()
        guard !picks.isEmpty else { return }
        for song in picks {
            library.ensureSong(song)
            library.addSong(song.id, toPlaylist: targetID)
        }
        finishSelecting()
        flash("已加入 \(picks.count) 首")
    }

    private func batchDownload() {
        let picks = selectedSongs()
        guard !picks.isEmpty else { return }
        var queued = 0
        for song in picks where song.localFile == nil {
            library.ensureSong(song)
            DownloadManager.shared.enqueue(song)
            queued += 1
        }
        finishSelecting()
        flash(queued > 0 ? "已排入下载 \(queued) 首" : "选中的都已在本地")
    }

    private func batchRemove() {
        let picks = selectedSongs()
        guard !picks.isEmpty, !isLikedList else { return }
        for song in picks { library.removeSong(song.id, fromPlaylist: playlistID) }
        finishSelecting()
        flash("已移出 \(picks.count) 首")
    }

    private var headerCard: some View {
        HStack(spacing: 14) {
            PlaylistMosaicCover(songs: songs, size: 92, corner: 18)
                .shadow(color: .black.opacity(0.35), radius: 12, y: 6)

            VStack(alignment: .leading, spacing: 5) {
                Text(playlist?.name ?? "歌单")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Trla.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Text("\(songs.count) 首 · \(totalDurationText)")
                    .font(.system(size: 11))
                    .foregroundStyle(Trla.ink3)

                HStack(spacing: 8) {
                    Button {
                        guard let first = songs.first else { return }
                        PlayerEngine.shared.isShuffle = false
                        PlayerEngine.shared.play(first, queue: songs)
                    } label: {
                        Label("播放全部", systemImage: "play.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Trla.ink)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                LinearGradient(colors: [Trla.accent, Trla.accent.opacity(0.82)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(PressableIcon(scale: 0.94, dim: 0.8))

                    Button {
                        PlayerEngine.shared.isShuffle = true
                        if let first = songs.randomElement() { PlayerEngine.shared.play(first, queue: songs) }
                    } label: {
                        Image(systemName: "shuffle")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Trla.ink2)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(Capsule().stroke(Trla.w(0.16), lineWidth: 0.8))
                    }
                    .buttonStyle(PressableIcon())
                }
                .padding(.top, 2)
            }

            Spacer(minLength: 0)
        }
        .padding(13)
        .liquidGlass(radius: 22)
    }

    private var totalDurationText: String {
        let seconds = songs.reduce(0.0) { $0 + $1.duration }
        guard seconds > 0 else { return "时长未知" }
        let total = Int(seconds.rounded())
        if total >= 3600 {
            return String(format: "%d 小时 %02d 分", total / 3600, (total % 3600) / 60)
        }
        return String(format: "%d 分 %02d 秒", total / 60, total % 60)
    }

    private var emptyState: some View {
        TrlaEmptyState(
            icon: "music.note.list",
            title: "这个歌单还是空的",
            hint: "在歌曲上长按，选「加到歌单」"
        )
        .padding(.top, 56)
    }

    private func downloadAll() {
        let targets = songs.filter { $0.localFile == nil }
        guard !targets.isEmpty else { return }
        for song in targets {
            library.ensureSong(song)
            DownloadManager.shared.enqueue(song)
        }
        flash("已把 \(targets.count) 首加入下载队列")
    }

    private func flash(_ text: String) {
        withAnimation(.easeOut(duration: 0.15)) { toast = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            if toast == text { withAnimation(.easeIn(duration: 0.2)) { toast = nil } }
        }
    }
}

// MARK: - 下载

struct DownloadsView: View {
    @EnvironmentObject private var library: LibraryStore
    @ObservedObject private var downloads = DownloadManager.shared

    /// 多选删除
    @State private var selecting = false
    @State private var selection: Set<String> = []
    @State private var confirmDelete = false
    @State private var toast: String?

    /// 当前看的文件夹（就是自建歌单；nil = 全部已下载）
    @State private var folderID: String?
    /// 本地导入：从首页挪过来的，下载页才是它该待的地方
    @State private var showImporter = false
    @State private var showNewFolder = false
    @State private var newFolderName = ""
    @State private var folderToDelete: Playlist?
    @State private var showAddToPlaylist = false

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    header

                    folderStrip

                    if !downloads.items.isEmpty {
                        LazyVStack(spacing: 10) {
                            ForEach(downloads.items) { item in
                                taskRow(item)
                            }
                        }
                        .padding(.horizontal, 18)
                    }

                    if library.downloadedSongs.isEmpty && downloads.items.isEmpty {
                        emptyState
                    } else if shownSongs.isEmpty && folderID != nil {
                        TrlaEmptyState(icon: "folder",
                                       title: "这个文件夹里还没有下载的歌",
                                       hint: "在上面选「全部」，对着歌单选「加到歌单」放进来")
                            .padding(.top, 48)
                    } else if !shownSongs.isEmpty {
                        LazyVStack(spacing: 4) {
                            ForEach(shownSongs) { song in
                                // 行的长按菜单由 SongRowView 自带（含"删除歌曲"）。
                                // 以前外面套 Button 处理点击，长按就被 Button 吃了；
                                // 现在点击也交给行自己（onTap），长按菜单才留得住
                                SongRowView(song: song,
                                            isSelecting: selecting,
                                            isSelected: selection.contains(song.id),
                                            followPlayer: !selecting,
                                            onTap: {
                                                if selecting {
                                                    toggle(song.id)
                                                } else {
                                                    PlayerEngine.shared.togglePlay(song, queue: shownSongs)
                                                }
                                            })
                            }
                        }
                        .padding(.horizontal, 10)
                    }

                    Color.clear.frame(height: selecting ? 62 : 8)
                }
            }

            if selecting {
                selectionBar
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .trlaToast(toast)
        .sheet(isPresented: $showImporter) {
            SystemFilePicker(types: [.audio], allowsMultiple: true) { urls in
                showImporter = false
                guard !urls.isEmpty else { return }
                library.lastImportError = nil
                var count = 0
                for url in urls {
                    if library.importAudio(from: url) != nil { count += 1 }
                }
                showToast(count > 0 ? "已导入 \(count) 首" : (library.lastImportError ?? "导入失败"))
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showAddToPlaylist) {
            MultiAddToPlaylistSheet(songIDs: Array(selection)) { message in
                showAddToPlaylist = false
                showToast(message)
                withAnimation(.easeOut(duration: 0.18)) {
                    selection.removeAll()
                    selecting = false
                }
            }
            .environmentObject(library)
            .swipeBackToDismiss()
        }
        .alert("新建文件夹", isPresented: $showNewFolder) {
            TextField("文件夹名", text: $newFolderName)
            Button("取消", role: .cancel) { newFolderName = "" }
            Button("创建") { createFolder() }
        } message: {
            Text("文件夹就是自建歌单，建好以后能对着歌曲长按「加到歌单」放进来")
        }
        .confirmationDialog("删除文件夹「\(folderToDelete?.name ?? "")」？",
                            isPresented: Binding(get: { folderToDelete != nil },
                                                 set: { if !$0 { folderToDelete = nil } }),
                            titleVisibility: .visible) {
            Button("删除文件夹", role: .destructive) {
                if let folderToDelete {
                    library.deletePlaylist(folderToDelete)
                    if folderID == folderToDelete.id { folderID = nil }
                    showToast("已删除文件夹，歌还在")
                }
                folderToDelete = nil
            }
            Button("取消", role: .cancel) { folderToDelete = nil }
        } message: {
            Text("只解散这个分组，已下载的歌和文件都不动。")
        }
        .confirmationDialog("删除 \(selection.count) 首已下载歌曲？",
                            isPresented: $confirmDelete,
                            titleVisibility: .visible) {
            Button("删除", role: .destructive) { deleteSelected() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("本地音频文件会被删掉，同时从收藏和歌单里移除。")
        }
    }

    // MARK: - 文件夹（就是自建歌单）

    /// 文件夹不是第二套体系：它就是自建歌单。
    /// 在这儿建一个，收藏页也会多一个歌单；在家那边建的，这儿也能看见。
    private var folders: [Playlist] {
        library.playlists.filter { $0.id != "liked" }
    }

    private var shownSongs: [Song] {
        let base = library.downloadedSongs
        guard let folderID,
              let folder = library.playlists.first(where: { $0.id == folderID }) else { return base }
        let ids = Set(folder.songIDs)
        return base.filter { ids.contains($0.id) }
    }

    private func downloadedCount(in folder: Playlist) -> Int {
        let ids = Set(folder.songIDs)
        return library.downloadedSongs.reduce(0) { $0 + (ids.contains($1.id) ? 1 : 0) }
    }

    private var folderStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                folderChip(title: "全部", count: library.downloadedSongs.count, id: nil)

                ForEach(folders) { folder in
                    folderChip(title: folder.name, count: downloadedCount(in: folder), id: folder.id)
                }

                Button {
                    newFolderName = ""
                    showNewFolder = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("新建")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(Trla.ink2)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Trla.w(0.06), in: Capsule())
                    .overlay(Capsule().strokeBorder(Trla.w(0.08), lineWidth: 0.6))
                }
                .buttonStyle(PressableRow(scale: 0.97, dim: 0.75))
            }
            .padding(.horizontal, 18)
        }
    }

    private func folderChip(title: String, count: Int, id: String?) -> some View {
        let active = folderID == id
        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.easeOut(duration: 0.16)) {
                folderID = id
                // 换了文件夹，之前选中的歌就不在眼前了，别让它们被"顺手"删掉
                selection.removeAll()
            }
        } label: {
            HStack(spacing: 5) {
                if active {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 10))
                }
                Text(title)
                    .font(.system(size: 12, weight: active ? .semibold : .regular))
                    .lineLimit(1)
                Text("\(count)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(active ? Trla.ink2 : Trla.ink4)
            }
            .foregroundStyle(active ? Trla.ink : Trla.ink2)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                Capsule().fill(active ? AnyShapeStyle(Trla.w(0.16)) : AnyShapeStyle(Trla.w(0.06)))
            )
            .overlay(Capsule().strokeBorder(Trla.w(active ? 0.18 : 0.08), lineWidth: 0.6))
        }
        .buttonStyle(PressableRow(scale: 0.97, dim: 0.8))
        // 长按才有管理：点一下是「看」，长按才是「动它」
        .contextMenu {
            if let folderKey = id {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) { folderID = folderKey }
                } label: {
                    Label("只看这个文件夹", systemImage: "folder")
                }
                Button(role: .destructive) {
                    folderToDelete = library.playlists.first(where: { $0.id == folderKey })
                } label: {
                    Label("删除文件夹", systemImage: "trash")
                }
            }
        }
    }

    private func createFolder() {
        let name = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        newFolderName = ""
        guard !name.isEmpty else { return }
        let folder = library.addPlaylist(name: name, songs: [])
        withAnimation(.easeOut(duration: 0.18)) { folderID = folder.id }
        showToast("已新建文件夹「\(folder.name)」")
    }

    // MARK: - 多选

    private var selectionBar: some View {
        HStack(spacing: 14) {
            Button {
                // 只全选眼前这一屏：切了文件夹还去全选「全部」会把看不见的歌也选上
                let all = Set(shownSongs.map(\.id))
                withAnimation(.easeOut(duration: 0.15)) {
                    selection = (selection.count == all.count && !all.isEmpty) ? [] : all
                }
            } label: {
                Text(selection.count == shownSongs.count && !selection.isEmpty ? "全不选" : "全选")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Trla.ink2)
            }
            .buttonStyle(PressableRow(scale: 0.97, dim: 0.7))

            Spacer(minLength: 0)

            Button {
                guard !selection.isEmpty else { return }
                showAddToPlaylist = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "text.badge.plus")
                        .font(.system(size: 12, weight: .semibold))
                    Text("加到歌单")
                        .font(.system(size: 13.5, weight: .semibold))
                }
                .foregroundStyle(selection.isEmpty ? Trla.ink3 : Trla.ink)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(
                    Capsule().fill(selection.isEmpty
                                   ? AnyShapeStyle(Trla.w(0.06))
                                   : AnyShapeStyle(Trla.w(0.12)))
                )
            }
            .buttonStyle(PressableRow())
            .disabled(selection.isEmpty)

            Button {
                guard !selection.isEmpty else { return }
                confirmDelete = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "trash")
                        .font(.system(size: 12, weight: .semibold))
                    Text(selection.isEmpty ? "删除" : "删除 \(selection.count) 首")
                        .font(.system(size: 13.5, weight: .semibold))
                }
                .foregroundStyle(selection.isEmpty ? Trla.ink3 : Color.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(
                    Capsule().fill(selection.isEmpty
                                   ? AnyShapeStyle(Trla.w(0.06))
                                   : AnyShapeStyle(Trla.danger))
                )
            }
            .buttonStyle(PressableRow())
            .disabled(selection.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .liquidGlass(radius: 22)
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }

    private func showToast(_ text: String) {
        withAnimation(.easeOut(duration: 0.15)) { toast = text }
        Task {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if toast == text {
                withAnimation(.easeIn(duration: 0.2)) { toast = nil }
            }
        }
    }

    private func toggle(_ id: String) {
        UISelectionFeedbackGenerator().selectionChanged()
        if selection.contains(id) {
            selection.remove(id)
        } else {
            selection.insert(id)
        }
    }

    private func deleteSelected() {
        let ids = selection
        guard !ids.isEmpty else { return }
        let n = ids.count
        library.deleteDownloads(ids)
        downloads.forget(ids)
        withAnimation(.easeOut(duration: 0.18)) {
            selection.removeAll()
            selecting = false
        }
        showToast("已删除 \(n) 首")
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("下载")
                .font(.system(size: 32, weight: .bold))
                .foregroundStyle(Trla.ink)

            Spacer()

            let failed = downloads.items.filter { $0.phase.isFailed }.count
            if failed > 0 {
                Button {
                    for item in downloads.items where item.phase.isFailed {
                        downloads.retry(item.song.id)
                    }
                } label: {
                    Text("重试失败 \(failed)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Trla.accent)
                }
                .buttonStyle(PressableRow(scale: 0.97, dim: 0.7))
                .padding(.trailing, 10)
            }

            if downloads.activeCount > 0 {
                Text("\(downloads.activeCount) 个进行中")
                    .font(.system(size: 12))
                    .foregroundStyle(Trla.w(0.4))
            } else if !downloads.items.isEmpty {
                Button {
                    downloads.clearFinished()
                } label: {
                    Text("清除记录")
                        .font(.system(size: 12))
                        .foregroundStyle(Trla.w(0.45))
                }
                .buttonStyle(PressableRow(scale: 0.97, dim: 0.7))
            }

            if !library.downloadedSongs.isEmpty {
                Button {
                    withAnimation(.easeOut(duration: 0.18)) {
                        selecting.toggle()
                        if !selecting { selection.removeAll() }
                    }
                } label: {
                    Text(selecting ? "完成" : "选择")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(selecting ? Trla.accent : Trla.ink2)
                }
                .buttonStyle(PressableRow(scale: 0.97, dim: 0.7))
                .padding(.leading, 12)
            }

            // 本地导入搬到这儿：首页右上角那个 + 已经撤了，
            // 「往手机里放歌」和「手机里放着哪些歌」本来就该在同一页
            if !selecting {
                Button {
                    showImporter = true
                } label: {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Trla.ink)
                        .frame(width: 30, height: 30)
                        .background(Trla.w(0.06), in: Circle())
                        .overlay(Circle().strokeBorder(Trla.w(0.08), lineWidth: 0.6))
                }
                .buttonStyle(PressableIcon())
                .padding(.leading, 10)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
    }

    private func taskRow(_ item: DownloadManager.DownloadItem) -> some View {
        HStack(spacing: 12) {
            CoverView(song: item.song, size: 46, corner: 10)

            VStack(alignment: .leading, spacing: 4) {
                Text(item.song.title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Trla.ink)
                    .lineLimit(1)
                Text(item.song.artist)
                    .font(.system(size: 11))
                    .foregroundStyle(Trla.w(0.4))
                    .lineLimit(1)
                statusView(item)
            }

            Spacer(minLength: 8)

            if item.phase.isFailed {
                Button {
                    downloads.retry(item.song.id)
                } label: {
                    Image(systemName: "arrow.clockwise.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(Trla.accent)
                }
                .buttonStyle(PressableIcon())
            }

            Button {
                downloads.cancel(item.song.id)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(Trla.w(0.22))
            }
            .buttonStyle(PressableIcon())
        }
        .padding(12)
        .liquidGlass(radius: 18)
    }

    @ViewBuilder
    private func statusView(_ item: DownloadManager.DownloadItem) -> some View {
        switch item.phase {
        case .waiting:
            statusText(item.quality.isEmpty ? "排队中" : "排队中 · 按 \(item.quality)", color: Trla.w(0.35))
        case .resolving:
            statusText("正在向音源要地址…", color: Trla.w(0.35))
        case .downloading(let progress):
            HStack(spacing: 8) {
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
                    .tint(Trla.w(0.7))
                    .frame(width: 120)
                Text("\(Int(progress * 100))%")
                    .font(.system(size: 10))
                    .foregroundStyle(Trla.w(0.4))
                if !item.quality.isEmpty {
                    Text("· \(item.quality)")
                        .font(.system(size: 10))
                        .foregroundStyle(Trla.w(0.3))
                }
            }
            .padding(.top, 2)
        case .finished:
            HStack(spacing: 6) {
                statusText("已下载", color: Color.green.opacity(0.7))
                // 下完了报一下实测码率：要的是 320k 但实际掉到 128k，一眼就看得出来
                if !item.measured.isEmpty {
                    Text(item.quality.isEmpty || item.quality == "flac"
                         ? "· \(item.measured)"
                         : "· \(item.measured) · 要的是 \(item.quality)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Trla.w(0.35))
                        .lineLimit(1)
                }
            }
        case .failed(let message):
            HStack(spacing: 5) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 9))
                Text(message)
                    .lineLimit(1)
                Text("· 点右侧重试")
                    .foregroundStyle(Trla.w(0.3))
            }
            .font(.system(size: 11))
            .foregroundStyle(Color.orange.opacity(0.9))
        }
    }

    private func statusText(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(color)
            .lineLimit(1)
    }

    private var emptyState: some View {
        TrlaEmptyState(
            icon: "arrow.down.circle",
            title: "还没有下载",
            hint: "在播放页点下载，歌会存到本机"
        )
        .padding(.top, 64)
    }
}

// MARK: - 搜索（在线 + 本地）

struct SearchPageView: View {
    @EnvironmentObject private var library: LibraryStore
    @ObservedObject private var sourceEngine = SourceEngine.shared

    /// 作为全屏页被首页搜索框推开时传进来：右上角就有地方退出去
    var onClose: (() -> Void)? = nil

    /// 显式 init：这里有一堆 private 的 @State / @FocusState，编译器合成的
    /// memberwise init 会跟着降成 private，RootView 在另一个文件里就 new 不出来
    init(onClose: (() -> Void)? = nil) {
        self.onClose = onClose
    }

    @FocusState private var focused: Bool

    @State private var keyword = ""
    @State private var onlineResults: [Song] = []
    @State private var isSearching = false
    @State private var searchError: String?
    /// 当前选中的在线平台（记住上次用的：把 QQ 当主力的人不该每次进来都被换回网易云）
    @State private var platform: MusicSearchService.Platform = SearchPageView.storedPlatform()
    /// 「全部」：两个平台一起搜，结果合并。不往 Platform 枚举里加 case——
    /// 那个枚举被曲库、自检、音源健康页一堆 switch 引用着，加一个 case 会连锁报错
    @State private var searchAll = UserDefaults.standard.bool(forKey: "trla.searchAll")
    /// 最近搜索词（只存本机）
    @State private var searchHistory: [String] = UserDefaults.standard.stringArray(forKey: "trla.searchHistory") ?? []
    @State private var searchWork: DispatchWorkItem?
    /// 还能不能翻下一页
    @State private var hasMore = true
    @State private var isLoadingMore = false
    /// 热搜词
    @State private var hotWords: [String] = []
    @State private var batchMessage: String?
    /// 输入时的联想候选词
    @State private var suggestions: [String] = []
    @State private var suggestWork: DispatchWorkItem?

    /// 搜歌还是搜歌单
    @State private var kind: SearchKind = .songs
    @State private var playlistResults: [MusicSearchService.PlaylistSummary] = []
    @State private var playlistTotal = 0
    @State private var isSearchingPlaylist = false
    @State private var openedPlaylist: MusicSearchService.PlaylistSummary?

    /// 上次用的搜索平台（首次进来是网易云）
    private static let platformKey = "trla.searchPlatform"

    static func storedPlatform() -> MusicSearchService.Platform {
        let raw = UserDefaults.standard.string(forKey: platformKey) ?? ""
        return MusicSearchService.Platform(rawValue: raw) ?? .netease
    }

    static func rememberPlatform(_ platform: MusicSearchService.Platform) {
        UserDefaults.standard.set(platform.rawValue, forKey: platformKey)
    }

    enum SearchKind: CaseIterable {        case songs, playlists
        var title: String {
            switch self {
            case .songs: return "歌曲"
            case .playlists: return "歌单"
            }
        }
    }

    private var trimmedKeyword: String {
        keyword.trimmingCharacters(in: .whitespaces)
    }

    /// 从首页那颗搜索框推上来时直接把键盘抬起来。
    /// 全屏转场要 0.4 秒，立刻设焦点会被系统丢掉，所以压半秒再设。
    private func autoFocus() {
        guard onClose != nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            focused = true
        }
    }

    private var localResults: [Song] {
        guard !trimmedKeyword.isEmpty else { return [] }
        return library.songs.filter {
            $0.title.localizedCaseInsensitiveContains(trimmedKeyword) ||
            $0.artist.localizedCaseInsensitiveContains(trimmedKeyword) ||
            $0.album.localizedCaseInsensitiveContains(trimmedKeyword)
        }
    }

    private var mergedQueue: [Song] {
        onlineResults + localResults
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            searchBar
                .onAppear { autoFocus() }

            if showSuggestions {
                suggestionList
            }

            kindBar

            if kind == .songs {
                platformBar
            }
            statusBar

            if trimmedKeyword.isEmpty {
                // 空态（最近搜索 + 热门搜索好几行胶囊）也必须能滚。
                // 键盘弹起来可用高度少三百多点，内容放不下时 SwiftUI 会按中心向两头溢出，
                // 顶部直接钻过安全区，把搜索框顶到状态栏上（老板 2026-12-25 的截图就是这个问题）。
                ScrollView(showsIndicators: false) {
                    hint
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.interactively)
                .transition(.opacity)
            } else if kind == .playlists {
                playlistResultsSection
                    .transition(.opacity)
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) {
                        if !onlineResults.isEmpty {
                            HStack(spacing: 8) {
                                SectionHeader(text: platform.badge)
                                Spacer()

                                Button {
                                    PlayerEngine.shared.appendToQueue(onlineResults)
                                    batchMessage = "已加入队列 \(onlineResults.count) 首"
                                } label: {
                                    Text("排队")
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(Trla.ink2)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(Capsule().stroke(Trla.w(0.16), lineWidth: 0.8))
                                }
                                .buttonStyle(PressableRow(scale: 0.96, dim: 0.9))

                                Button {
                                    guard let first = onlineResults.first else { return }
                                    PlayerEngine.shared.isShuffle = false
                                    PlayerEngine.shared.play(first, queue: onlineResults)
                                } label: {
                                    Text("全部播放")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(Trla.bg0)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(Capsule().fill(Trla.ink))
                                }
                                .buttonStyle(PressableRow(scale: 0.96, dim: 0.9))
                            }
                            .padding(.trailing, 18)

                            songList(onlineResults)
                            if hasMore {
                                loadMoreButton
                            }
                        }
                        if !localResults.isEmpty {
                            SectionHeader(text: "本地")
                            songList(localResults)
                        }
                        if onlineResults.isEmpty && localResults.isEmpty && isSearching {
                            SkeletonPulse {
                                VStack(spacing: 4) {
                                    ForEach(0..<6, id: \.self) { _ in
                                        SkeletonSongRow()
                                    }
                                }
                            }
                            .padding(.top, 4)
                        }
                        if onlineResults.isEmpty && localResults.isEmpty && !isSearching {
                            emptySearchCard
                        }
                    }
                    .padding(.bottom, 20)
                    // 新一批结果进来时淡入，别整块硬跳出来
                    .animation(.easeOut(duration: 0.22), value: onlineResults.count)
                }
                .transition(.opacity)
            }

            Spacer(minLength: 0)
        }
        // 整页钉在顶部：键盘弹起时宁可下面被挤，也不许整块往上钻安全区
        .frame(maxHeight: .infinity, alignment: .top)
        // 空态提示 / 结果列表之间轻轻淡入淡出，输第一个字时不再整屏跳一下
        .animation(.easeOut(duration: 0.24), value: trimmedKeyword.isEmpty)
        .task {
            guard hotWords.isEmpty else { return }
            MusicSearchService.shared.fetchHotSearches { words in
                hotWords = words
            }
        }
        .overlay(alignment: .top) {
            if let message = batchMessage {
                Text(message)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Trla.ink)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .liquidGlass(radius: 16)
                    .padding(.top, 74)
                    .transition(.opacity)
                    .task {
                        try? await Task.sleep(nanoseconds: 1_600_000_000)
                        withAnimation(.easeOut(duration: 0.2)) { batchMessage = nil }
                    }
            }
        }
        .sheet(item: $openedPlaylist) { item in
            OnlinePlaylistView(playlistID: item.id, title: item.name, cover: item.cover)
                .environmentObject(PlayerEngine.shared)
                .environmentObject(library)
                .swipeBackToDismiss()
        }
    }

    // MARK: 歌曲 / 歌单 切换

    private var kindBar: some View {
        HStack(spacing: 7) {
            ForEach(SearchKind.allCases, id: \.self) { item in
                Button {
                    guard kind != item else { return }
                    kind = item
                    suggestions = []
                    if !trimmedKeyword.isEmpty { runSearch() }
                } label: {
                    Text(item.title)
                        .font(.system(size: 12, weight: kind == item ? .semibold : .medium))
                        .foregroundStyle(kind == item ? Trla.bg0 : Trla.ink2)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 6)
                        .background {
                            if kind == item {
                                Capsule().fill(Trla.ink)
                            } else {
                                Capsule().stroke(Trla.w(0.16), lineWidth: 0.8)
                            }
                        }
                }
                .buttonStyle(PressableIcon(scale: 0.94, dim: 0.8))
            }
            Spacer()
            if kind == .playlists {
                Text("歌单搜索走网易云")
                    .font(.system(size: 10))
                    .foregroundStyle(Trla.ink4)
                    .padding(.trailing, 20)
            }
        }
        .padding(.horizontal, 18)
    }

    private var playlistResultsSection: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                if !playlistResults.isEmpty {
                    HStack(spacing: 8) {
                        SectionHeader(text: "歌单")
                        Spacer()
                        Text("\(playlistTotal) 个")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Trla.ink4)
                            .padding(.trailing, 18)
                    }

                    LazyVStack(spacing: 10) {
                        ForEach(playlistResults) { item in
                            PlaylistRowCard(playlist: item)
                                .contentShape(Rectangle())
                                .onTapGesture { openedPlaylist = item }
                        }
                    }
                    .padding(.horizontal, 18)

                    if playlistResults.count < playlistTotal {
                        Button {
                            loadMorePlaylists()
                        } label: {
                            HStack(spacing: 7) {
                                if isSearchingPlaylist {
                                    ProgressView().scaleEffect(0.6).tint(Trla.ink)
                                }
                                Text(isSearchingPlaylist ? "加载中…" : "加载更多")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(Trla.ink2)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .liquidGlass(radius: 16)
                        }
                        .buttonStyle(PressableRow(scale: 0.96, dim: 0.9))
                        .disabled(isSearchingPlaylist)
                        .padding(.horizontal, 18)
                    }
                } else if isSearchingPlaylist {
                    SkeletonPulse {
                        VStack(spacing: 10) {
                            ForEach(0..<4, id: \.self) { _ in
                                SkeletonPlaylistRow()
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 4)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Image(systemName: "rectangle.stack.badge.questionmark")
                                .font(.system(size: 15))
                                .foregroundStyle(Trla.ink3)
                            Text("没找到「\(trimmedKeyword)」的歌单")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Trla.ink2)
                        }
                        Button {
                            kind = .songs
                            runSearch()
                        } label: {
                            Text("改成搜歌曲")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Trla.bg0)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 7)
                                .background(Capsule().fill(Trla.ink))
                        }
                        .buttonStyle(PressableRow(scale: 0.96, dim: 0.9))
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                }

                Color.clear.frame(height: 8)
            }
            .padding(.bottom, 20)
        }
    }

    /// 搜歌单：只走网易云，按页取（type=1000）
    private func runPlaylistSearch() {
        guard !trimmedKeyword.isEmpty else { return }
        // QQ 没开放歌单搜索（client_search_cp / search_for_qq_cp 都是 500，
        // musicu 桌面协议的 songlist 恒为空），别默默拿网易云的歌单糊弄人
        if platform == .qq {
            isSearchingPlaylist = false
            playlistResults = []
            playlistTotal = 0
            searchError = "QQ 没开放歌单搜索。\n去发现页的「QQ 歌单广场」挑，或者把歌单链接贴到「收藏 → 导入歌单」"
            return
        }
        isSearchingPlaylist = true
        searchError = nil
        MusicSearchService.shared.searchPlaylists(keyword: trimmedKeyword,
                                                 limit: 30,
                                                 offset: 0) { items, total, message in
            isSearchingPlaylist = false
            if let items {
                playlistResults = items
                playlistTotal = total
            } else {
                playlistResults = []
                playlistTotal = 0
                searchError = message ?? "歌单搜索失败"
            }
        }
    }

    private func loadMorePlaylists() {
        guard !isSearchingPlaylist, !trimmedKeyword.isEmpty else { return }
        isSearchingPlaylist = true
        MusicSearchService.shared.searchPlaylists(keyword: trimmedKeyword,
                                                 limit: 30,
                                                 offset: playlistResults.count) { items, total, message in
            isSearchingPlaylist = false
            guard let items, !items.isEmpty else {
                if let message { searchError = message }
                return
            }
            let existing = Set(playlistResults.map { $0.id })
            playlistResults += items.filter { !existing.contains($0.id) }
            playlistTotal = max(playlistTotal, total)
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15))
                .foregroundStyle(Trla.w(0.4))

            TextField("", text: $keyword,
                      prompt: Text("搜歌名、歌手").foregroundStyle(Trla.w(0.35)))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .foregroundStyle(Trla.ink)
                .submitLabel(.search)
                .focused($focused)
                .onSubmit { runSearch(record: true) }
                .onChange(of: keyword) { _, value in
                    scheduleSearch(value)
                    scheduleSuggest(value)
                }
                // 光标别贴着放大镜（老板 2026-12-25 提的）
                .padding(.leading, 2)

            if isSearching {
                ProgressView()
                    .scaleEffect(0.7)
                    .tint(Trla.ink)
            } else if !keyword.isEmpty {
                Button {
                    keyword = ""
                    onlineResults = []
                    searchError = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Trla.w(0.3))
                }
                .buttonStyle(PressableIcon())
            }

            if let onClose {
                Button("取消") {
                    focused = false
                    onClose()
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Trla.ink2)
                .buttonStyle(PressableRow(scale: 0.96, dim: 0.8))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .liquidGlass(radius: 24, frosted: true)
        .padding(.horizontal, 18)
        .padding(.top, 10)
    }

    /// 平台选择胶囊
    private var platformBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // 「全部」：网易云没版权的歌（比如周杰伦）只有 QQ 有，单平台搜的时候
                // 得自己想到切过去，还不一定知道哪家才有。这一档同时问两家，
                // 同曲只留一条（网易云的取址链路更稳，所以它排前面）
                Button {
                    guard !searchAll else { return }
                    searchAll = true
                    UserDefaults.standard.set(true, forKey: "trla.searchAll")
                    onlineResults = []
                    playlistResults = []
                    searchError = nil
                    if !trimmedKeyword.isEmpty {
                        runSearch()
                    }
                } label: {
                    Text("全部")
                        .font(.system(size: 12, weight: searchAll ? .semibold : .regular))
                        .foregroundStyle(searchAll ? Trla.ink : Trla.w(0.70))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background {
                            if searchAll {
                                Capsule().fill(
                                    LinearGradient(colors: [Trla.accent, Trla.accent.opacity(0.76)],
                                                   startPoint: .topLeading,
                                                   endPoint: .bottomTrailing)
                                )
                                .overlay(
                                    Capsule().strokeBorder(Trla.w(0.18), lineWidth: 0.8)
                                )
                            } else {
                                Capsule().fill(Trla.w(0.05))
                                    .overlay(
                                        Capsule().strokeBorder(Trla.w(0.12), lineWidth: 0.8)
                                    )
                            }
                        }
                }
                .buttonStyle(PressableIcon(scale: 0.94, dim: 0.8))

                ForEach(MusicSearchService.Platform.allCases) { item in
                    let selected = item == platform && !searchAll
                    Button {
                        guard item != platform || searchAll else { return }
                        searchAll = false
                        UserDefaults.standard.set(false, forKey: "trla.searchAll")
                        platform = item
                        Self.rememberPlatform(item)
                        onlineResults = []
                        playlistResults = []
                        searchError = nil
                        if !trimmedKeyword.isEmpty {
                            runSearch()
                        }
                    } label: {
                        Text(item.title)
                            .font(.system(size: 12, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Trla.ink : Trla.w(0.70))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background {
                                if selected {
                                    Capsule().fill(
                                        LinearGradient(colors: [Trla.accent, Trla.accent.opacity(0.76)],
                                                       startPoint: .topLeading,
                                                       endPoint: .bottomTrailing)
                                    )
                                    .overlay(
                                        Capsule().strokeBorder(Trla.w(0.18), lineWidth: 0.8)
                                    )
                                } else {
                                    Capsule().fill(Trla.w(0.05))
                                        .overlay(
                                            Capsule().strokeBorder(Trla.w(0.12), lineWidth: 0.8)
                                        )
                                }
                            }
                    }
                    .buttonStyle(PressableIcon(scale: 0.94, dim: 0.8))
                }

                Text(searchAll ? "两家一起搜，同曲只留一条" : platform.note)
                    .font(.system(size: 11))
                    .foregroundStyle(Trla.w(0.32))
                    .padding(.leading, 2)
            }
            .padding(.horizontal, 18)
        }
    }

    @ViewBuilder
    private var statusBar: some View {
        Group {
            if let searchError {
                HStack(spacing: 8) {
                    Image(systemName: "wifi.exclamationmark")
                    Text(ErrText.human(searchError)).lineLimit(3)
                }
                .font(.system(size: 12))
                .foregroundStyle(Color.orange.opacity(0.85))
                .padding(.horizontal, 18)
            } else if kind == .songs && !sourceEngine.isLoaded {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle")
                    Text("没有加载到音源脚本，去设置里开启")
                }
                .font(.system(size: 12))
                .foregroundStyle(Color.orange.opacity(0.7))
                .padding(.horizontal, 18)
            } else {
                // 解析状态跟播放器走，单独成块，搜索页本身不订阅播放器
                PlaybackResolveHint()
            }
        }
    }

    private func songList(_ songs: [Song]) -> some View {
        LazyVStack(spacing: 4) {
            ForEach(songs) { song in
                SongRowView(song: song,
                            followPlayer: true,
                            onTap: {
                                PlayerEngine.shared.togglePlay(song, queue: mergedQueue)
                            })
            }
        }
        .padding(.horizontal, 10)
    }

    /// 搜不到 / 平台报错时，不让人卡死，直接给换平台的路
    private var emptySearchCard: some View {
        VStack(spacing: 14) {
            VStack(spacing: 6) {
                Text(searchError == nil
                     ? "没找到「\(trimmedKeyword)」"
                     : "「\(platform.title)」这边没取到结果")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Trla.ink2)
                    .multilineTextAlignment(.center)

                Text("换个平台再试一次，四家曲库不一样")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Trla.ink4)
            }

            VStack(spacing: 9) {
                // 同一家再搜一次：网络抖一下就换平台，其实本地重搜常常就出来了
                Button {
                    searchError = nil
                    runSearch()
                } label: {
                    Text("再搜一次")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Trla.ink)
                        .padding(.horizontal, 17)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(Trla.accent.opacity(0.18)))
                        .overlay(Capsule().strokeBorder(Trla.accent.opacity(0.35), lineWidth: 0.8))
                }
                .buttonStyle(PressableRow(scale: 0.96, dim: 0.9))

                HStack(spacing: 8) {
                    ForEach(MusicSearchService.Platform.allCases.filter { $0 != platform }) { item in
                        Button {
                            platform = item
                            Self.rememberPlatform(item)
                            onlineResults = []
                            playlistResults = []
                            searchError = nil
                            runSearch(record: true)
                        } label: {
                            Text(item.title)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Trla.ink)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 7)
                                .background(Capsule().fill(Trla.w(0.08)))
                                .overlay(Capsule().strokeBorder(Trla.w(0.14), lineWidth: 0.8))
                        }
                        .buttonStyle(PressableRow(scale: 0.96, dim: 0.9))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
        .padding(.horizontal, 16)
        .liquidGlass(radius: 20)
        .padding(.horizontal, 8)
        .padding(.top, 20)
    }

    private var loadMoreButton: some View {
        Button {
            loadMore()
        } label: {
            HStack(spacing: 7) {
                if isLoadingMore {
                    ProgressView().scaleEffect(0.7).tint(Trla.ink)
                    Text("正在取下一页…")
                } else {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 13))
                    Text("加载更多（已 \(onlineResults.count) 首）")
                }
            }
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(Trla.ink2)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .liquidGlass(radius: 18)
            .padding(.horizontal, 18)
        }
        .buttonStyle(PressableRow(scale: 0.96, dim: 0.9))
        .disabled(isLoadingMore)
    }

    private var hint: some View {
        VStack(spacing: 18) {
            TrlaEmptyState(
                icon: kind == .playlists ? "rectangle.stack" : "magnifyingglass",
                title: kind == .playlists ? "找歌单" : "搜点什么吧",
                hint: kind == .playlists
                    ? "输歌手、风格或场景，比如「周杰伦」「粤语」「通勤」\n结果点开就能整单播"
                    : "输入歌名或歌手，回车搜索\n同时会搜本地歌库",
                tint: kind == .playlists ? Trla.accent : Trla.accent2
            )
            .padding(.top, 4)

            if !searchHistory.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("最近搜索")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Trla.ink2)
                        Spacer()
                        Button("清空") {
                            UserDefaults.standard.removeObject(forKey: "trla.searchHistory")
                            searchHistory = []
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(Trla.ink3)
                        .buttonStyle(PressableRow(scale: 0.97, dim: 0.7))
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(searchHistory, id: \.self) { word in
                                Button {
                                    keyword = word
                                    runSearch()
                                } label: {
                                    Text(word)
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(Trla.w(0.86))
                                        .lineLimit(1)
                                        .padding(.horizontal, 13)
                                        .padding(.vertical, 8)
                                        .liquidGlass(radius: 15)
                                }
                                .buttonStyle(PressableRow(scale: 0.95, dim: 0.9))
                                // 只想删掉某一条的时候不用整片清空
                                .contextMenu {
                                    Button(role: .destructive) {
                                        searchHistory.removeAll { $0 == word }
                                        UserDefaults.standard.set(searchHistory, forKey: "trla.searchHistory")
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    } label: {
                                        Label("从历史里删掉", systemImage: "trash")
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .scrollClipDisabled()
                }
                .padding(.horizontal, 18)
            }

            if !hotWords.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("热门搜索")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Trla.ink2)

                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(Array(stride(from: 0, to: hotWords.count, by: 3)), id: \.self) { start in
                            HStack(spacing: 8) {
                                ForEach(Array(hotWords[start..<min(start + 3, hotWords.count)]), id: \.self) { word in
                                    Button {
                                        keyword = word
                                        runSearch(record: true)
                                    } label: {
                                        Text(word)
                                            .font(.system(size: 12.5))
                                            .foregroundStyle(Trla.w(0.86))
                                            .lineLimit(1)
                                            .padding(.horizontal, 13)
                                            .padding(.vertical, 8)
                                            .liquidGlass(radius: 15)
                                    }
                                    .buttonStyle(PressableRow(scale: 0.95, dim: 0.9))
                                }
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 30)
    }

    private func recordHistory(_ word: String) {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var list = searchHistory.filter { $0 != trimmed }
        list.insert(trimmed, at: 0)
        if list.count > 12 { list = Array(list.prefix(12)) }
        searchHistory = list
        UserDefaults.standard.set(list, forKey: "trla.searchHistory")
    }

    private func runSearch(record: Bool = false) {
        guard !trimmedKeyword.isEmpty else { return }
        if record { recordHistory(trimmedKeyword) }
        if kind == .playlists {
            runPlaylistSearch()
            return
        }
        if searchAll {
            runSearchAll()
            return
        }
        isSearching = true
        searchError = nil
        hasMore = true
        let target = platform
        MusicSearchService.shared.search(keyword: trimmedKeyword, platform: target) { songs, message in
            guard target == platform else { return }
            isSearching = false
            if let songs, !songs.isEmpty {
                onlineResults = songs
                hasMore = songs.count >= 20
            } else if target != .netease {
                // 这个平台现在不通（比如 QQ 被收紧），别把人卡在死路上，自动换网易云重搜
                fallbackToNetease(reason: message)
                return
            } else {
                searchError = message ?? "搜索失败"
                onlineResults = []
                hasMore = false
            }
        }
    }

    /// 两个平台一起搜：并发发两路，回来之后跨平台去重。
    ///
    /// 为什么合并时网易云排前面：它的取址链路是「GD 音乐台 + 内置严格校验脚本」两条腿，
    /// QQ 走公开网关，同一首歌网易云能出声的概率更高。同曲只留一条，留能放的那条。
    private func runSearchAll() {
        isSearching = true
        searchError = nil
        // 合并模式先不做翻页：两家的 offset 语义不一样，混着翻会重样
        hasMore = false
        let keyword = trimmedKeyword

        let lock = NSLock()
        var wySongs: [Song] = []
        var txSongs: [Song] = []
        let group = DispatchGroup()
        for target in [MusicSearchService.Platform.netease, MusicSearchService.Platform.qq] {
            group.enter()
            MusicSearchService.shared.search(keyword: keyword, platform: target) { songs, message in
                if let songs, !songs.isEmpty {
                    lock.lock()
                    if target == .netease { wySongs.append(contentsOf: songs) } else { txSongs.append(contentsOf: songs) }
                    lock.unlock()
                } else if let message {
                    Diagnostics.log("搜索", "\(target.title) 这一路没回：\(message)")
                }
                group.leave()
            }
        }

        group.notify(queue: .main) {
            guard keyword == trimmedKeyword else { return }
            isSearching = false

            // 两家交错插：网易云一条、QQ 一条。
            // 不能整段拼接——搜「周杰伦」时网易云自己前 20 条全是
            // 「晴天 (原唱 周杰伦) / RyaVocal」这类翻唱（实测过），
            // 整段拼在 QQ 前面就等于把正版全压到二十条之后去了
            var interleaved: [Song] = []
            let longest = max(wySongs.count, txSongs.count)
            for index in 0..<longest {
                if index < wySongs.count { interleaved.append(wySongs[index]) }
                if index < txSongs.count { interleaved.append(txSongs[index]) }
            }

            var out: [Song] = []
            for song in interleaved {
                // 同一首在两家平台上 ID 完全不同，只能按歌名主体 + 歌手 + 时长判
                if out.contains(where: { PlayerEngine.shared.isSameRecording($0, song) }) { continue }
                out.append(song)
            }
            onlineResults = out
            if out.isEmpty {
                searchError = "两个平台都没搜到「\(keyword)」"
            } else {
                let wy = out.filter { $0.sourceKey == "wy" }.count
                let tx = out.filter { $0.sourceKey == "tx" }.count
                Diagnostics.ok("搜索", "合并搜「\(keyword)」：网易云 \(wy) / QQ \(tx)，去重后 \(out.count)")
            }
        }
    }

    /// 某个平台失败后的自动兜底：换网易云搜同一词，并说明为什么换
    private func fallbackToNetease(reason: String?) {        platform = .netease
        Self.rememberPlatform(.netease)
        isSearching = true
        MusicSearchService.shared.search(keyword: trimmedKeyword, platform: .netease) { songs, secondMessage in
            isSearching = false
            if let songs, !songs.isEmpty {
                onlineResults = songs
                hasMore = songs.count >= 20
                searchError = "\(reason ?? "原平台不通")，已自动改用网易云"
            } else {
                onlineResults = []
                hasMore = false
                searchError = secondMessage ?? reason ?? "搜索失败"
            }
        }
    }

    /// 加载下一页（各家接口按页取，这里换算成 offset）
    private func loadMore() {
        guard !isLoadingMore, hasMore, !trimmedKeyword.isEmpty else { return }
        isLoadingMore = true
        let target = platform
        let start = onlineResults.count
        MusicSearchService.shared.search(keyword: trimmedKeyword,
                                        limit: 30,
                                        offset: start,
                                        platform: target) { songs, message in
            guard target == platform else { return }
            isLoadingMore = false
            guard let songs, !songs.isEmpty else {
                hasMore = false
                if let message { searchError = message }
                return
            }
            let existing = Set(onlineResults.map { $0.id })
            onlineResults += songs.filter { !existing.contains($0.id) }
            if songs.count < 20 { hasMore = false }
        }
    }

    /// 边打边搜：停手 0.6 秒才真正发请求，避免每敲一个字打一次接口
    private func scheduleSearch(_ text: String) {
        searchWork?.cancel()
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            onlineResults = []
            searchError = nil
            return
        }
        guard trimmed.count >= 2 else { return }
        let work = DispatchWorkItem { runSearch() }
        searchWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    // MARK: 搜索联想

    private var showSuggestions: Bool {
        !suggestions.isEmpty && !isSearching && onlineResults.isEmpty && !trimmedKeyword.isEmpty
    }

    private var suggestionList: some View {
        VStack(spacing: 0) {
            ForEach(Array(suggestions.enumerated()), id: \.offset) { index, word in
                Button {
                    keyword = word
                    suggestions = []
                    runSearch(record: true)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Trla.ink4)

                        Text(word)
                            .font(.system(size: 13.5))
                            .foregroundStyle(Trla.ink)
                            .lineLimit(1)

                        Spacer(minLength: 6)

                        Image(systemName: "arrow.up.left")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Trla.ink4)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10.5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableIcon())

                if index < suggestions.count - 1 {
                    Rectangle()
                        .fill(Trla.w(0.05))
                        .frame(height: 0.6)
                        .padding(.leading, 38)
                }
            }
        }
        .liquidGlass(radius: 18)
        .padding(.horizontal, 18)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    /// 输入停 0.22 秒去拉联想；回来时对一下当前输入，避免手快时旧结果盖新的
    private func scheduleSuggest(_ text: String) {
        suggestWork?.cancel()
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            suggestions = []
            return
        }
        let work = DispatchWorkItem {
            MusicSearchService.shared.suggest(trimmed) { words in
                guard trimmed == keyword.trimmingCharacters(in: .whitespaces) else { return }
                withAnimation(.easeOut(duration: 0.14)) { suggestions = words }
            }
        }
        suggestWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: work)
    }
}

// MARK: - 设置

struct SettingsPageView: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var sourceEngine = SourceEngine.shared
    @ObservedObject private var player = PlayerEngine.shared
    @State private var showScripts = false
    @State private var showHealth = false
    @StateObject private var healthChecker = SourceHealthChecker()
    @State private var showSearchBase = false
    @State private var showDiagnostics = false
    @State private var searchBaseDraft = ""
    @State private var storageMessage: String?
    @State private var backupURL: URL?
    @State private var showBackupPicker = false
    @State private var dataMessage: String?
    @State private var showChangelog = false
    @State private var showStats = false
    /// 设置页里几行"点不动"的入口：这两个是弹自己的页面，另外两个直接切标签页
    @State private var showLocalSongs = false
    @State private var showDownloads = false
    @State private var showRecentPlay = false
    @State private var showStorageDetail = false
    /// 存储一节点开的分页：下载页、缓存与清理（封面、播放缓存、日志都收在这一页里勾选）
    @State private var showCachesPanel = false
    @State private var showVersionInfo = false
    @State private var showPrivacy = false
    @State private var showDisclaimer = false
    @State private var showPlayCacheInfo = false
    @ObservedObject private var startup = StartupCheck.shared
    @AppStorage("trla.visualizerTheme") private var visualizerTheme = VisualizerTheme.cosmicOcean.rawValue
    @AppStorage("trla.miniLyric") private var showMiniLyric = true
    /// 蜂窝下省流量（PlayerEngine.saveDataOnCellular 读同一个 key）
    @AppStorage("trla.saveDataCellular") private var saveDataCellular = true
    /// GD 音乐台开关（网易云正版源），和 GdStudioService.isEnabled 共用同一个 key
    @AppStorage("trla.gd.enabled") private var gdEnabled = true
    @AppStorage(TrlaAppearance.defaultsKey) private var appearanceRaw = TrlaAppearance.dark.rawValue
    /// 当前选中的缓存档位。用 @State 而不是直接读 UserDefaults：
    /// 点完档位要立刻换高亮，靠 UserDefaults 的变更通知不一定能刷新视图。
    @State private var cacheTierMB = CacheStore.limitMB
    /// 播放缓存上限选中的档位，同上：点完立刻换高亮
    @State private var playCacheTierMB = PlayCache.shared.limitMB
    /// 「边播边存」开关的镜像状态。0 档就是关，所以开关直接由 limitMB 推导。
    @State private var playCacheOn = PlayCache.shared.limitMB > 0
    /// 「详细诊断」开关的镜像状态。单例不是 ObservableObject，靠它自己刷新不了视图，
    /// 所以这里放一份 @State，改的时候两边一起改。
    @State private var diagRecording = DiagnosticsPerf.shared.isRecording

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 24) {
                Text("设置")
                    .font(.system(size: 32, weight: .bold))
                    .foregroundStyle(Trla.ink)
                    .padding(.horizontal, 18)
                    .padding(.top, 10)

                brandCard
                    .padding(.horizontal, 18)

                settingsAppearanceSection

                settingsLibrarySection

                settingsDataSection

                settingsPlaybackSection

                settingsSourceSection

                settingsStorageSection

                settingsDiagnosticsSection

                settingsAboutSection

                Color.clear.frame(height: 8)
            }
        }
        .sheet(isPresented: $showDiagnostics) {
            NavigationStack { DiagnosticsView() }
                .swipeBackToDismiss()
        }
        .sheet(isPresented: $showScripts) {
            SourceScriptsView()
                .swipeBackToDismiss()
        }
        .sheet(isPresented: $showHealth) {
            SourceHealthView(checker: healthChecker)
                .swipeBackToDismiss()
        }
        .task {
            guard SourceHealthChecker.isStale, !healthChecker.isRunning else { return }
            try? await Task.sleep(nanoseconds: 800_000_000)
            healthChecker.run()
        }
        .sheet(isPresented: $showChangelog) {
            NavigationStack { ChangelogView() }
                .swipeBackToDismiss()
        }
        .sheet(isPresented: $showStats) {
            ListeningStatsView()
                .environmentObject(library)
                .swipeBackToDismiss()
        }
        .sheet(isPresented: $showLocalSongs) {
            LocalSongsView()
                .environmentObject(library)
                .swipeBackToDismiss()
        }
        .sheet(isPresented: $showDownloads) {
            DownloadsView()
                .environmentObject(library)
                .environmentObject(player)
                .swipeBackToDismiss()
        }
        .sheet(isPresented: $showRecentPlay) {
            RecentPlaySheet()
                .environmentObject(library)
                .environmentObject(player)
        }
        .sheet(isPresented: Binding(get: { backupURL != nil },
                                    set: { if !$0 { backupURL = nil } })) {
            if let url = backupURL {
                ShareSheet(items: [url])
            }
        }
        .sheet(isPresented: $showBackupPicker) {
            SystemFilePicker(types: [.json], allowsMultiple: false) { urls in
                showBackupPicker = false
                guard let url = urls.first else { return }
                dataMessage = library.importBackup(from: url)
            }
        }
        .alert("自定义搜索中转", isPresented: $showSearchBase) {
            TextField("https://你的域名", text: $searchBaseDraft)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("保存") {
                let value = searchBaseDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                MusicSearchService.shared.baseURL = value
            }
            Button("恢复自动", role: .destructive) {
                MusicSearchService.shared.baseURL = ""
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("留空恢复自动：优先网易云直连，不通再走内置 wow-origin。")
        }
        .alert("存储明细", isPresented: $showStorageDetail) {
            Button("清空本地封面", role: .destructive) {
                clearLocalCovers()
            }
            Button("清空网络缓存", role: .destructive) {
                CacheStore.clearCoverCache()
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                storageMessage = "网络缓存已清空"
            }
            Button("知道了", role: .cancel) {}
        } message: {
            Text("""
            已下载音频  \(CacheStore.human(CacheStore.musicBytes))
            本地封面      \(CacheStore.human(CacheStore.localCoverBytes))
            网络封面缓存  \(CacheStore.human(CacheStore.coverCacheBytes))（上限 \(CacheStore.capLabel)）
            播放缓存      \(CacheStore.human(CacheStore.playCacheBytes))

            下载的歌不会被清。本地封面删掉后不再占空间，看歌时封面照常出图。
            """)
        }
        .alert("播放缓存", isPresented: $showPlayCacheInfo) {
            Button("清空播放缓存", role: .destructive) {
                PlayCache.shared.clear()
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                storageMessage = "播放缓存已清空"
            }
            Button("知道了", role: .cancel) {}
        } message: {
            Text("""
            现在占 \(CacheStore.human(CacheStore.playCacheBytes))，共 \(PlayCache.shared.count) 首。

            线上听过的歌会自动存一份在这儿，下次再听直接从本地放——省流量，也快。
            超过 \(playCacheLabel) 会按「最久没听」自动淘汰，上限在下面那排档位里改。
            清空不影响已下载的歌。
            """)
        }
        .sheet(isPresented: $showCachesPanel) {
            CachesStorageSheet()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        // 存储一节的反馈（比如切了「边播边存」开关）走顶部小胶囊，别再用弹窗挡一下
        .trlaToast(storageMessage, edge: .top)
        .onChange(of: storageMessage) { _, value in
            guard value != nil else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.7) {
                withAnimation(.easeOut(duration: 0.2)) { storageMessage = nil }
            }
        }
        .alert("Trla \(appVersion)（构建 \(appBuild)）", isPresented: $showVersionInfo) {            Button("好", role: .cancel) {}
        } message: {
            Text("""
            自签安装版 · 无需登录
            播放引擎 AVPlayer · 音源 JavaScriptCore
            歌曲 \(library.songs.count) 首 · 已下载 \(library.downloadedSongs.count) 首
            """)
        }
        .alert("隐私", isPresented: $showPrivacy) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text("""
            没有账号系统，也就没有上传：歌单、收藏、播放记录只写在这台手机的沙盒里。
            搜索和取流是直接连音源，不经过任何中转服务器；日志只留在本机，方便你自己复制出来报问题。
            """)
        }
        .sheet(isPresented: $showDisclaimer) {
            NavigationStack { DisclaimerView() }
                .swipeBackToDismiss()
        }
    }

    /// 设置页的「外观」一节，从 body 里搬出来：八段叠在一个表达式里，
    /// Swift 的类型推断会在这段上直接超时（CI 实报 unable to type-check）。
    private var settingsAppearanceSection: some View {
        group(title: "外观") {
            HStack(spacing: 8) {
                ForEach(TrlaAppearance.allCases) { item in
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        withAnimation(.easeOut(duration: 0.18)) {
                            appearanceRaw = item.rawValue
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: item.icon)
                                .font(.system(size: 11.5, weight: .medium))
                            Text(item.label)
                                .font(.system(size: 12.5,
                                              weight: appearanceRaw == item.rawValue ? .semibold : .regular))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .foregroundStyle(appearanceRaw == item.rawValue ? Trla.bg0 : Trla.ink2)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(
                            appearanceRaw == item.rawValue
                                ? AnyShapeStyle(Trla.ink)
                                : AnyShapeStyle(Trla.w(0.06)),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(PressableRow())
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
        }
    }
    /// 设置页的「歌库」一节，从 body 里搬出来：八段叠在一个表达式里，
    /// Swift 的类型推断会在这段上直接超时（CI 实报 unable to type-check）。
    private var settingsLibrarySection: some View {
        group(title: "歌库") {
            Button {
                showLocalSongs = true
            } label: {
                row(icon: "music.note.list", title: "本地歌曲", detail: "\(library.songs.count) 首")
            }
            .buttonStyle(PressableRow(scale: 0.992, dim: 0.92))

            Button {
                showDownloads = true
            } label: {
                row(icon: "arrow.down.circle", title: "已下载", detail: "\(library.downloadedSongs.count) 首")
            }
            .buttonStyle(PressableRow(scale: 0.992, dim: 0.92))

            Button {
                // 「收藏」就是外面那张「我的」页本身，关掉设置就回到它
                dismiss()
            } label: {
                row(icon: "heart", title: "收藏", detail: "\(library.likedSongs.count) 首")
            }
            .buttonStyle(PressableRow(scale: 0.992, dim: 0.92))

            Button {
                showRecentPlay = true
            } label: {
                row(icon: "clock.arrow.circlepath", title: "最近播放", detail: "\(library.historySongs.count) 首")
            }
            .buttonStyle(PressableRow(scale: 0.992, dim: 0.92))

            Button {
                showStats = true
            } label: {
                row(icon: "chart.bar.xaxis",
                    title: "聆听统计",
                    detail: "最常听的歌手和歌")
            }
            .buttonStyle(PressableRow(scale: 0.992, dim: 0.92))
        }
    }
    /// 设置页的「数据」一节，从 body 里搬出来：八段叠在一个表达式里，
    /// Swift 的类型推断会在这段上直接超时（CI 实报 unable to type-check）。
    private var settingsDataSection: some View {
        group(title: "数据") {
            Button {
                if let url = library.exportBackup() {
                    backupURL = url
                    dataMessage = "已生成 \(url.lastPathComponent)"
                } else {
                    dataMessage = "导出失败，去诊断看日志"
                }
            } label: {
                row(icon: "square.and.arrow.up",
                    title: "导出备份",
                    detail: dataMessage ?? "歌单/收藏/历史 存成 JSON")
            }
            .buttonStyle(PressableRow(scale: 0.992, dim: 0.92))

            Button {
                showBackupPicker = true
            } label: {
                row(icon: "square.and.arrow.down",
                    title: "从备份恢复",
                    detail: "只增不删，不覆盖现有")
            }
            .buttonStyle(PressableRow(scale: 0.992, dim: 0.92))
        }
    }
    /// 音质那一行的副标题：把「现在这一档在蜂窝下到底用不用得上」说清楚
    private var qualityDetailText: String {
        let base = qualityName(player.preferredQuality)
        guard NetworkCondition.shared.shouldSaveData else { return base }
        return saveDataCellular ? base + " · 蜂窝下 128k" : base + " · 蜂窝也用这档"
    }

    /// 设置页的「播放」一节，从 body 里搬出来：八段叠在一个表达式里，
    /// Swift 的类型推断会在这段上直接超时（CI 实报 unable to type-check）。
    private var settingsPlaybackSection: some View {
        group(title: "播放") {
            Menu {
                ForEach(["flac", "320k", "128k"], id: \.self) { grade in
                    Button {
                        player.preferredQuality = grade
                    } label: {
                        Text(player.preferredQuality == grade ? "✓ \(qualityName(grade))" : qualityName(grade))
                    }
                }
            } label: {
                row(icon: "waveform",
                    title: "音质偏好",
                    // 蜂窝下会自动压到 128k，这里说清楚，免得让人以为设置没生效
                    detail: qualityDetailText)
            }

            // 流量多的月份就把这个关掉：关了之后蜂窝也按上面的音质偏好走，一点不压。
            Toggle(isOn: $saveDataCellular) {
                row(icon: "antenna.radiowaves.left.and.right",
                    title: "蜂窝省流量",
                    detail: saveDataCellular ? "蜂窝下压到 128k，一首省一半" : "不省了，按音质偏好的档位走",
                    chevron: false)
            }
            .tint(Trla.accent)

            Toggle(isOn: $showMiniLyric) {
                row(icon: "text.bubble",
                    title: "迷你条显示歌词",
                    detail: showMiniLyric ? "跟着歌词走" : "只显示歌手",
                    chevron: false)
            }
            .tint(Trla.accent)

            // 和播放页循环按钮共用同一个状态：在哪改都改的是同一件事，
            // 这样设置页这一行不再是"点了没反应"的死行
            Menu {
                ForEach(PlayerEngine.RepeatMode.allCases) { mode in
                    Button {
                        player.repeatMode = mode
                        UISelectionFeedbackGenerator().selectionChanged()
                    } label: {
                        Label(player.repeatMode == mode
                                ? "✓ \(mode.title) · \(mode.hint)"
                                : "\(mode.title) · \(mode.hint)",
                              systemImage: mode.icon)
                    }
                }
            } label: {
                row(icon: "repeat",
                    title: "播完怎么播",
                    detail: player.repeatMode.title)
            }

            Menu {
                if player.sleepRemaining > 0 {
                    Button("关闭定时") { player.startSleepTimer(minutes: 0) }
                    Divider()
                }
                ForEach([30, 60, 90, 120], id: \.self) { minutes in
                    Button("\(minutes) 分钟") { player.startSleepTimer(minutes: minutes) }
                }
            } label: {
                row(icon: "moon.zzz", title: "睡眠定时", detail: sleepText)
            }

            Menu {
                ForEach(VisualizerTheme.allCases) { item in
                    Button {
                        visualizerTheme = item.rawValue
                    } label: {
                        Text(visualizerTheme == item.rawValue ? "✓ \(item.rawValue)" : item.rawValue)
                    }
                }
            } label: {
                row(icon: "sparkles", title: "播放可视化", detail: visualizerTheme)
            }
        }
    }
    /// 设置页的「音源」一节，从 body 里搬出来：八段叠在一个表达式里，
    /// Swift 的类型推断会在这段上直接超时（CI 实报 unable to type-check）。
    private var settingsSourceSection: some View {
        group(title: "音源") {
            Button {
                showScripts = true
            } label: {
                row(icon: "antenna.radiowaves.left.and.right",
                    title: "音源管理",
                    detail: sourceEngine.isLoaded
                        ? "\(sourceEngine.availableSources.count) 个平台可用 · \(sourceEngine.scripts.count) 个脚本（启用 \(sourceEngine.scripts.filter(\.isEnabled).count) 个）"
                        : "未加载")
            }
            .buttonStyle(PressableRow(scale: 0.992, dim: 0.92))

            // 网易云的正版源：320k 与无损都从这儿来，关掉就退回音源脚本
            Toggle(isOn: $gdEnabled) {
                row(icon: "waveform.badge.magnifyingglass",
                    title: "GD 音乐台",
                    detail: GdStudioService.shared.statusText,
                    chevron: false)
            }
            .tint(Trla.accent)
            .onChange(of: gdEnabled) { _, on in
                if on { GdStudioService.shared.resetCooldown() }
            }

            Button {
                searchBaseDraft = MusicSearchService.shared.baseURL
                showSearchBase = true
            } label: {
                row(icon: "server.rack",
                    title: "搜索接口",
                    detail: MusicSearchService.shared.baseURL.isEmpty ? "网易云直连 · 自动" : "自定义中转")
            }
            .buttonStyle(PressableRow(scale: 0.992, dim: 0.92))

            Button {
                showHealth = true
            } label: {
                // 这条查的是「搜索 → 解析 → 出地址」整条链路，
                // 和音源页每条源后面那个闪电（单条源能不能出声）是两件事，
                // 名字得分开，不然会以为是同一个东西
                row(icon: "waveform.path.ecg",
                    title: "链路诊断",
                    detail: healthSummary)
            }
            .buttonStyle(PressableRow(scale: 0.992, dim: 0.92))
        }
    }
    /// 设置页的「存储」一节，从 body 里搬出来：八段叠在一个表达式里，
    /// Swift 的类型推断会在这段上直接超时（CI 实报 unable to type-check）。
    ///
    /// 这里只留四行：封面就一行、缓存就一行。
    /// 本地封面和缩略图缓存都算封面，放在同一页里管；播放缓存归缓存那一行。
    /// 以前为了「能清」在页面上摊了三条清空，同一个数字出现两三遍，一眼看过去像三份东西。
    private var settingsStorageSection: some View {
        group(title: "存储") {
            Button {
                // 下载页不再是底栏的一级 tab，这里直接弹出来
                showDownloads = true
            } label: {
                row(icon: "internaldrive", title: "已下载音频", detail: CacheStore.human(CacheStore.musicBytes))
            }
            .buttonStyle(PressableRow(scale: 0.992, dim: 0.92))

            // 边播边存：0 就等于关，但原来的档位只有 5/10/15/30 GB，压根没有 0 档，
            // 想关也关不掉（老板 2026-12-25 指出来的）。关掉会记住原来那一档，再开还是它。
            Toggle(isOn: $playCacheOn) {
                row(icon: "play.rectangle.on.rectangle",
                    title: "边播边存的歌",
                    detail: playCacheOn
                        ? "\(CacheStore.human(CacheStore.playCacheBytes)) / \(playCacheLabel) · 下次直接本地放"
                        : "已关闭 · 不占空间，也不偷偷下歌",
                    chevron: false)
            }
            .tint(Trla.accent)
            .onChange(of: playCacheOn) { _, on in
                if on {
                    PlayCache.shared.setLimitMB(PlayCache.shared.lastTierMB)
                    storageMessage = "已打开边播边存"
                } else {
                    PlayCache.shared.setLimitMB(0)
                    storageMessage = "已关闭边播边存"
                }
            }

            Button {
                showCachesPanel = true
            } label: {
                row(icon: "trash",
                    title: "缓存与清理",
                    detail: "\(CacheStore.human(CacheStore.localCoverBytes + CacheStore.coverCacheBytes + CacheStore.playCacheBytes)) · 可勾选清理")
            }
            .buttonStyle(PressableRow(scale: 0.992, dim: 0.92))
        }
    }
    /// 设置页的「诊断」一节，从 body 里搬出来：八段叠在一个表达式里，
    /// Swift 的类型推断会在这段上直接超时（CI 实报 unable to type-check）。
    private var settingsDiagnosticsSection: some View {
        group(title: "诊断") {
            Button {
                showDiagnostics = true
            } label: {
                row(icon: "stethoscope",
                    title: "自检与日志",
                    detail: SelfTest.shared.isRunning ? "检测中…" : startup.shortLine)
            }
            .buttonStyle(PressableRow(scale: 0.992, dim: 0.92))

            // 平时关着：不占帧、不写盘。要查卡顿和启动慢的时候再打开，
            // 用两天关掉，诊断页会给一段人话小结。
            Toggle(isOn: $diagRecording) {
                row(icon: "waveform.path.ecg",
                    title: "详细诊断",
                    detail: diagRecording ? "记录中 · 关掉会保存" : "默认关 · 卡顿 / 手势 / 启动耗时")
            }
            .tint(Color(red: 0.98, green: 0.35, blue: 0.42))
            .onChange(of: diagRecording) { _, on in
                DiagnosticsPerf.shared.setRecording(on)
            }

            Button {
                UIPasteboard.general.string = Diagnostics.shared.exportText()
            } label: {
                row(icon: "doc.on.doc",
                    title: "复制日志",
                    detail: "崩溃 \(crashCount) 条")
            }
            .buttonStyle(PressableRow(scale: 0.992, dim: 0.92))
        }
    }
    /// 设置页的「关于」一节，从 body 里搬出来：八段叠在一个表达式里，
    /// Swift 的类型推断会在这段上直接超时（CI 实报 unable to type-check）。
    private var settingsAboutSection: some View {
        group(title: "关于") {
            Button {
                showChangelog = true
            } label: {
                row(icon: "clock.arrow.circlepath",
                    title: "更新记录",
                    detail: "这一版改了什么")
            }
            .buttonStyle(PressableRow(scale: 0.992, dim: 0.92))
            Button {
                showVersionInfo = true
            } label: {
                row(icon: "info.circle", title: "版本", detail: appVersion)
            }
            .buttonStyle(PressableRow(scale: 0.992, dim: 0.92))

            Button {
                showPrivacy = true
            } label: {
                row(icon: "lock.shield", title: "隐私", detail: "无需登录 · 数据仅存本机")
            }
            .buttonStyle(PressableRow(scale: 0.992, dim: 0.92))

            Button {
                showDisclaimer = true
            } label: {
                row(icon: "text.badge.checkmark",
                    title: "免责声明",
                    detail: "学习研究用途 · 下载后 24 小时内卸载")
            }
            .buttonStyle(PressableRow(scale: 0.992, dim: 0.92))
        }
    }

    private var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.0.0"
    }

    private var appBuild: String {
        (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "1"
    }

    /// 缓存上限：四档，不给滑块。
    /// 连续拖动既不好读也不好看，而且手一滑拖到 256 MB，封面就会开始反复淘汰重下——
    /// 看着像「缓存没生效」，实际是自己把上限调得太紧。四档够用，点一下就落。
    private var cacheLimitPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "externaldrive")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Trla.accent)
                    .frame(width: 20)
                Text("网络缓存上限")
                    .font(.system(size: 14.5))
                    .foregroundStyle(Trla.ink)
                Spacer(minLength: 6)
                Text(CacheStore.capLabel)
                    .font(.system(size: 13.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Trla.accent)
            }

            HStack(spacing: 8) {
                ForEach(CacheStore.Limit.allCases) { item in
                    let selected = cacheTierMB == item.rawValue
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        CacheStore.limitMB = item.rawValue
                        cacheTierMB = item.rawValue
                    } label: {
                        Text(item.label)
                            .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? Trla.accent : Trla.ink2)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background {
                                Capsule().fill(selected ? Trla.accent.opacity(0.16) : Trla.w(0.07))
                            }
                            .overlay {
                                Capsule().strokeBorder(selected ? Trla.accent.opacity(0.34) : Trla.w(0.10),
                                                       lineWidth: 0.7)
                            }
                    }
                    .buttonStyle(PressableRow(scale: 0.95, dim: 0.85))
                }
            }

            Text("封面按列表尺寸存缩略图，512 MB 大约装得下两万多张")
                .font(.system(size: 11))
                .foregroundStyle(Trla.ink4)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .onAppear { cacheTierMB = CacheStore.limitMB }
    }

    /// 播放缓存上限的四档（单位 MB）。
    /// 以前写死 15 GB 不给改，可 64G 的机器根本装不下；跟着网络缓存那排一样给档位，
    /// 点一下就落，不给滑块。
    private static let playCacheTiers = [5 * 1024, 10 * 1024, 15 * 1024, 30 * 1024]

    private var playCacheLimitPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "play.rectangle.on.rectangle")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Trla.accent)
                    .frame(width: 20)
                Text("播放缓存上限")
                    .font(.system(size: 14.5))
                    .foregroundStyle(Trla.ink)
                Spacer(minLength: 6)
                Text(playCacheLabel)
                    .font(.system(size: 13.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Trla.accent)
            }

            HStack(spacing: 8) {
                ForEach(Self.playCacheTiers, id: \.self) { mb in
                    let selected = playCacheTierMB == mb
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        PlayCache.shared.setLimitMB(mb)
                        playCacheTierMB = mb
                    } label: {
                        Text(mb >= 1024 ? "\(mb / 1024) GB" : "\(mb) MB")
                            .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? Trla.accent : Trla.ink2)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background {
                                Capsule().fill(selected ? Trla.accent.opacity(0.16) : Trla.w(0.07))
                            }
                            .overlay {
                                Capsule().strokeBorder(selected ? Trla.accent.opacity(0.34) : Trla.w(0.10),
                                                       lineWidth: 0.7)
                            }
                    }
                    .buttonStyle(PressableRow(scale: 0.95, dim: 0.85))
                }
            }

            Text("边听边存的那份最多占这么多，超了按最久没听的先淘汰")
                .font(.system(size: 11))
                .foregroundStyle(Trla.ink4)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .onAppear { playCacheTierMB = PlayCache.shared.limitMB }
    }

    private var playCacheLabel: String {
        let mb = PlayCache.shared.limitMB
        if mb <= 0 { return "已关闭" }
        if mb >= 1024 { return "\(mb / 1024) GB" }
        return "\(mb) MB"
    }

    private var brandCard: some View {        HStack(spacing: 14) {
            Image("BrandMark")
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 60, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Trla.w(0.12), lineWidth: 0.8)
                )

            VStack(alignment: .leading, spacing: 3) {
                Text("Trla")
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(Trla.ink)
                Text("本地歌库 + 自定义音源 · 不需要账号")
                    .font(.system(size: 12))
                    .foregroundStyle(Trla.ink3)
            }

            Spacer(minLength: 0)

            Text("v\(appVersion)")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Trla.ink2)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Capsule().fill(Trla.w(0.08)))
        }
        .padding(14)
        .modifier(GlassPanel(radius: Trla.r18, stroke: true))
    }

    private func qualityName(_ grade: String) -> String {
        switch grade {
        case "flac": return "无损 flac"
        case "320k": return "320k 高品"
        default: return "128k 省流量"
        }
    }

    /// 清空本地封面目录（下载时顺手存下来的那些）。
    /// 和「清理未使用的封面」不一样：那个只删没被引用的，而下载过的歌全都在引用里，
    /// 所以永远清出 0 个，51.5 MB 就一直躺在那儿。这里全删，歌本身不动；
    /// 之后看歌时封面照常从内存/网络出图，只是不再占本地空间。
    private func clearLocalCovers() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: AppPaths.coverDir,
                                                     includingPropertiesForKeys: [.fileSizeKey],
                                                     options: [.skipsHiddenFiles]) else {
            storageMessage = "封面目录还是空的"
            return
        }
        var removed = 0
        var bytes = 0
        for file in files {
            bytes += (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            if (try? fm.removeItem(at: file)) != nil { removed += 1 }
        }
        CoverCache.shared.clearMemory()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        storageMessage = "清掉 \(removed) 个本地封面，\(CacheStore.human(bytes))"
        Diagnostics.log("存储", "清空本地封面 \(removed) 个 / \(bytes) 字节")
    }

    /// 只删没被任何歌曲引用的封面，正在用的一个不动
    private func cleanUnusedCovers() {
        let fm = FileManager.default
        let used = Set(library.songs.compactMap { $0.coverFile })
        guard let files = try? fm.contentsOfDirectory(at: AppPaths.coverDir,
                                                     includingPropertiesForKeys: nil,
                                                     options: [.skipsHiddenFiles]) else {
            storageMessage = "封面目录还是空的"
            return
        }
        var removed = 0
        for file in files where !used.contains(file.lastPathComponent) {
            if (try? fm.removeItem(at: file)) != nil { removed += 1 }
        }
        CoverCache.shared.clearMemory()
        storageMessage = "清掉 \(removed) 个没用的封面"
        Diagnostics.log("存储", "清理封面 \(removed) 个")
    }

    static func directorySize(_ url: URL) -> Int64 {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: url,
                                                     includingPropertiesForKeys: [.fileSizeKey],
                                                     options: [.skipsHiddenFiles]) else { return 0 }
        var total: Int64 = 0
        for item in items {
            if let size = try? item.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    static func humanSize(_ bytes: Int64) -> String {
        let kb = Double(bytes) / 1024
        if kb < 1024 { return String(format: "%.0f KB", kb) }
        let mb = kb / 1024
        if mb < 1024 { return String(format: "%.1f MB", mb) }
        return String(format: "%.2f GB", mb / 1024)
    }

    private var crashCount: Int {
        guard let text = try? String(contentsOf: Diagnostics.shared.crashURL, encoding: .utf8) else { return 0 }
        return max(0, text.components(separatedBy: "[崩溃]").count - 1)
    }

    private var sleepText: String {
        guard player.sleepRemaining > 0 else { return "未开启" }
        return "\(player.sleepRemaining / 60) 分 \(player.sleepRemaining % 60) 秒后暂停"
    }

    private func group<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Trla.ink2)
                .padding(.horizontal, 26)
            VStack(spacing: 0) { content() }
                .liquidGlass(radius: 22)
                .padding(.horizontal, 18)
        }
    }

    private var healthSummary: String {
        if healthChecker.isRunning {
            return "正在自动检测…"
        }
        if let at = healthChecker.finishedAt {
            let stamp = SourceHealthChecker.stamp(at)
            return healthChecker.failCount > 0
                ? "上次 \(stamp) · \(healthChecker.failCount) 项不通"
                : "上次 \(stamp) · 全部正常"
        }
        if let stamp = UserDefaults.standard.string(forKey: "trla.health.stamp") {
            let fail = UserDefaults.standard.integer(forKey: "trla.health.fail")
            return fail > 0 ? "上次 \(stamp) · \(fail) 项不通" : "上次 \(stamp) · 全部正常"
        }
        return "每隔 12 小时自动测一遍"
    }

    /// 每个条目一个颜色：彩色线条图标 + 同色淡底，不再一整页灰
    private static func iconTint(_ icon: String) -> Color {
        switch icon {
        case "music.note.list":                   return Color(red: 0.98, green: 0.36, blue: 0.42)
        case "arrow.down.circle":                 return Color(red: 0.30, green: 0.58, blue: 0.98)
        case "heart":                             return Color(red: 1.00, green: 0.40, blue: 0.60)
        case "clock.arrow.circlepath":            return Color(red: 1.00, green: 0.62, blue: 0.30)
        case "chart.bar.xaxis":                   return Color(red: 0.66, green: 0.48, blue: 0.98)
        case "square.and.arrow.up":               return Color(red: 0.28, green: 0.74, blue: 0.46)
        case "square.and.arrow.down":             return Color(red: 0.22, green: 0.70, blue: 0.72)
        case "waveform":                          return Color(red: 0.42, green: 0.52, blue: 0.96)
        case "text.bubble":                       return Color(red: 0.36, green: 0.62, blue: 0.98)
        case "repeat":                            return Color(red: 0.26, green: 0.70, blue: 0.80)
        case "moon.zzz":                          return Color(red: 0.48, green: 0.50, blue: 0.92)
        case "sparkles":                          return Color(red: 0.98, green: 0.74, blue: 0.28)
        case "antenna.radiowaves.left.and.right": return Color(red: 0.30, green: 0.72, blue: 0.52)
        case "doc.text", "doc.on.doc":            return Color(red: 0.42, green: 0.56, blue: 0.88)
        case "server.rack":                       return Color(red: 0.45, green: 0.55, blue: 0.78)
        case "waveform.path.ecg":                 return Color(red: 0.96, green: 0.42, blue: 0.46)
        case "internaldrive":                     return Color(red: 0.34, green: 0.60, blue: 0.94)
        case "photo":                             return Color(red: 0.24, green: 0.70, blue: 0.76)
        case "square.stack.3d.down.right":        return Color(red: 0.58, green: 0.48, blue: 0.94)
        case "slider.horizontal.3":               return Color(red: 0.98, green: 0.60, blue: 0.34)
        case "trash":                             return Color(red: 0.94, green: 0.36, blue: 0.40)
        case "exclamationmark.triangle":          return Color(red: 0.98, green: 0.68, blue: 0.26)
        case "stethoscope":                       return Color(red: 0.20, green: 0.68, blue: 0.68)
        case "info.circle":                       return Color(red: 0.46, green: 0.56, blue: 0.74)
        case "lock.shield":                       return Color(red: 0.32, green: 0.72, blue: 0.48)
        default:                                  return Trla.accent
        }
    }

    private func row(icon: String, title: String, detail: String, tint: Color? = nil,
                     chevron: Bool = true) -> some View {
        let color = tint ?? Self.iconTint(icon)
        return HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 28, height: 28)
                .background(color.opacity(0.14),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            Text(title)
                .font(.system(size: 14.5))
                .foregroundStyle(Trla.ink)

            Spacer(minLength: 8)

            Text(detail)
                .font(.system(size: 12))
                .foregroundStyle(Trla.ink3)
                .lineLimit(1)

            // 右侧这个小箭头是"这行能点"的通行标记：
            // 设置页以前每行看着一样，哪行有反应全靠试
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Trla.w(0.24))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) {
            // 行间细分隔线，设置页才不会糊成一整块
            Rectangle()
                .fill(Trla.w(0.055))
                .frame(height: 0.6)
                .padding(.leading, 54)
        }
    }
}

// MARK: - 分享

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// 播放地址解析 / 报错提示
/// 单独订阅播放器：搜索页本身不订阅，播放时进度每 0.25 秒更新也不会带着整页重绘
struct PlaybackResolveHint: View {
    @ObservedObject private var player = PlayerEngine.shared

    var body: some View {
        Group {
            if player.isResolving {
                HStack(spacing: 8) {
                    ProgressView().scaleEffect(0.65).tint(Trla.ink)
                    Text("正在向音源要播放地址…")
                }
                .font(.system(size: 12))
                .foregroundStyle(Trla.w(0.5))
                .padding(.horizontal, 18)
            } else if let error = player.errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(ErrText.human(error)).lineLimit(3)
                }
                .font(.system(size: 12))
                .foregroundStyle(Color.orange.opacity(0.85))
                .padding(.horizontal, 18)
            }
        }
    }
}

// MARK: - 存储：封面页 / 缓存页

/// 存储分页共用的小标题栏：标题 + 右上角「完成」。
struct StorageSheetHeader: View {
    let title: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Trla.ink)
            Spacer()
            Button("完成") { dismiss() }
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(Trla.accent)
        }
        .padding(.horizontal, 22)
        .padding(.top, 18)
        .padding(.bottom, 10)
    }
}

/// 上限档位胶囊。封面缩略图和播放缓存都用这一套：点一下就落，不给滑块。
struct StorageTierPills: View {
    let values: [Int]
    let label: (Int) -> String
    let selected: Int
    let onPick: (Int) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(values, id: \.self) { value in
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    onPick(value)
                } label: {
                    Text(label(value))
                        .font(.system(size: 12.5, weight: selected == value ? .semibold : .medium))
                        .foregroundStyle(selected == value ? Trla.accent : Trla.ink2)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background {
                            Capsule().fill(selected == value ? Trla.accent.opacity(0.16) : Trla.w(0.07))
                        }
                        .overlay {
                            Capsule().strokeBorder(selected == value ? Trla.accent.opacity(0.34) : Trla.w(0.10),
                                                   lineWidth: 0.7)
                        }
                }
                .buttonStyle(PressableRow(scale: 0.95, dim: 0.85))
            }
        }
    }
}

/// 分页里的一行：图标 + 名字/说明 + 数值 + 一个小「清空」。
struct StorageAmountRow: View {
    let icon: String
    let title: String
    let hint: String
    let value: String
    let actionTitle: String
    let onAction: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(Trla.accent)
                .frame(width: 32, height: 32)
                .background { Circle().fill(Trla.accent.opacity(0.12)) }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14.5))
                    .foregroundStyle(Trla.ink)
                Text(hint)
                    .font(.system(size: 11))
                    .foregroundStyle(Trla.ink4)
            }

            Spacer(minLength: 8)

            Text(value)
                .font(.system(size: 13, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Trla.ink2)

            Button {
                onAction()
            } label: {
                Text(actionTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Trla.accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background { Capsule().fill(Trla.accent.opacity(0.12)) }
            }
            .buttonStyle(PressableRow(scale: 0.94, dim: 0.8))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }
}

/// 清理清单里的一行：左边勾选框 + 图标 + 标题/说明 + 占用大小。
/// 点整行就切换，不做系统那种 EditMode 红减号（0.80.0 试过，被判丑）。
struct StoragePickRow: View {
    @Binding var on: Bool
    let icon: String
    let title: String
    let detail: String
    let value: String

    var body: some View {
        Button {
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.easeOut(duration: 0.16)) { on.toggle() }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: on ? "checkmark.square.fill" : "square")
                    .font(.system(size: 18))
                    .foregroundStyle(on ? Trla.accent : Trla.w(0.28))
                    .frame(width: 22)

                Image(systemName: icon)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Trla.ink2)
                    .frame(width: 20)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14.5))
                        .foregroundStyle(Trla.ink)
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(Trla.ink4)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 6)

                Text(value)
                    .font(.system(size: 13, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(Trla.ink3)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableRow(scale: 0.99, dim: 0.94))
    }
}

/// 缓存与清理：勾选要清的东西，底部按钮实时算出能腾多少。
/// 清单只有三块——边播边存的歌、封面缓存、临时文件与日志。
/// **已下载的歌永远不在清单里**：那是用户主动要的文件，只能去「已下载音频」逐首删。
/// 老板 2026-12-25 定的：可以勾选清理，但别把下载的歌一起送走。
struct CachesStorageSheet: View {
    @State private var pickPlayCache = true
    @State private var pickCovers = true
    @State private var pickTemp = true

    @State private var playBytes = CacheStore.playCacheBytes
    @State private var coverBytes = CacheStore.localCoverBytes + CacheStore.coverCacheBytes
    @State private var tempBytes = CachesStorageSheet.logBytes()

    @State private var tierMB = PlayCache.shared.limitMB
    @State private var coverTierMB = CacheStore.limitMB
    @State private var toast: String?

    private static let tiers = [5 * 1024, 10 * 1024, 15 * 1024, 30 * 1024]

    private var pickedBytes: Int {
        var total = 0
        if pickPlayCache { total += playBytes }
        if pickCovers { total += coverBytes }
        if pickTemp { total += tempBytes }
        return total
    }

    private var anyPicked: Bool { pickPlayCache || pickCovers || pickTemp }

    var body: some View {
        VStack(spacing: 0) {
            StorageSheetHeader(title: "缓存与清理")

            ScrollView(showsIndicators: false) {
                VStack(spacing: 12) {
                    checklist
                    cleanButton
                    if let toast {
                        Text(toast)
                            .font(.system(size: 12))
                            .foregroundStyle(Trla.accent)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 4)
                    }

                    Text("已下载的歌不会出现在上面，要删去「已下载音频」。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Trla.ink4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)

                    playCacheLimitCard
                    coverLimitCard
                }
                .padding(.horizontal, 18)
                .padding(.top, 4)
                .padding(.bottom, 28)
            }
        }
        .background(Trla.bg0)
        .swipeBackToDismiss()
    }

    private var checklist: some View {
        VStack(spacing: 0) {
            StoragePickRow(on: $pickPlayCache,
                           icon: "play.rectangle.on.rectangle",
                           title: "边播边存的歌",
                           detail: "线上听过的自动存一份，下次直接本地放",
                           value: CacheStore.human(playBytes))
            Divider().opacity(0.35)
            StoragePickRow(on: $pickCovers,
                           icon: "photo",
                           title: "封面缓存",
                           detail: "本地封面 + 网络缩略图，删了再放会重新取",
                           value: CacheStore.human(coverBytes))
            Divider().opacity(0.35)
            StoragePickRow(on: $pickTemp,
                           icon: "doc.text",
                           title: "临时文件与日志",
                           detail: "崩溃记录、运行日志、上一轮日志",
                           value: CacheStore.human(tempBytes))
        }
        .liquidGlass(radius: 20)
    }

    private var cleanButton: some View {
        Button {
            cleanPicked()
        } label: {
            Text(anyPicked ? "清理选中项 · \(CacheStore.human(pickedBytes))" : "先勾选要清的项")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(anyPicked ? Trla.bg0 : Trla.ink4)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background {
                    Capsule().fill(anyPicked ? Trla.ink : Trla.w(0.06))
                }
        }
        .buttonStyle(PressableRow(scale: 0.98, dim: 0.9))
        .disabled(!anyPicked)
    }

    private var playCacheLimitCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "play.rectangle.on.rectangle")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Trla.accent)
                    .frame(width: 20)
                Text("边播边存上限")
                    .font(.system(size: 14))
                    .foregroundStyle(Trla.ink)
                Spacer(minLength: 6)
                Text(Self.tierLabel(tierMB))
                    .font(.system(size: 13.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Trla.accent)
            }

            StorageTierPills(values: Self.tiers,
                             label: { Self.tierLabel($0) },
                             selected: tierMB,
                             onPick: { mb in
                                 PlayCache.shared.setLimitMB(mb)
                                 tierMB = mb
                                 playBytes = CacheStore.playCacheBytes
                             })

            Text(tierMB <= 0
                 ? "现在关着，要开去上一页「边播边存的歌」那个开关"
                 : "最多占这么多，超了按最久没听的先淘汰")
                .font(.system(size: 11))
                .foregroundStyle(Trla.ink4)
        }
        .padding(14)
        .liquidGlass(radius: 20)
    }

    private var coverLimitCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "photo")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Trla.accent)
                    .frame(width: 20)
                Text("网络封面上限")
                    .font(.system(size: 14))
                    .foregroundStyle(Trla.ink)
                Spacer(minLength: 6)
                Text(CacheStore.label(forMB: coverTierMB))
                    .font(.system(size: 13.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Trla.accent)
            }

            StorageTierPills(values: CacheStore.Limit.allCases.map { $0.rawValue },
                             label: { CacheStore.label(forMB: $0) },
                             selected: coverTierMB,
                             onPick: { mb in
                                 CacheStore.limitMB = mb
                                 coverTierMB = mb
                                 coverBytes = CacheStore.localCoverBytes + CacheStore.coverCacheBytes
                             })

            Text("封面按列表尺寸存缩略图，512 MB 大约装得下两万多张")
                .font(.system(size: 11))
                .foregroundStyle(Trla.ink4)
        }
        .padding(14)
        .liquidGlass(radius: 20)
    }

    private func cleanPicked() {
        var parts: [String] = []
        if pickPlayCache {
            parts.append("边播边存")
        }
        if pickCovers {
            parts.append("封面")
        }
        if pickTemp {
            parts.append("临时文件与日志")
        }
        let freed = pickedBytes

        if pickPlayCache { PlayCache.shared.clear() }
        if pickCovers {
            CacheStore.clearCoverCache()
            CacheStore.clearLocalCovers()
        }
        if pickTemp { Diagnostics.shared.clear() }

        toast = "已清理 \(parts.joined(separator: "、"))，腾出约 \(CacheStore.human(freed))"
        UINotificationFeedbackGenerator().notificationOccurred(.success)

        // 播放缓存的删除在后台队列上跑，等它落盘再回读大小，否则数字不降
        refreshBytes()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            refreshBytes()
        }
    }

    private func refreshBytes() {
        playBytes = CacheStore.playCacheBytes
        coverBytes = CacheStore.localCoverBytes + CacheStore.coverCacheBytes
        tempBytes = Self.logBytes()
    }

    /// 临时文件与日志：运行日志 + 崩溃记录 + 上一轮日志，三份加起来
    private static func logBytes() -> Int {
        let fm = FileManager.default
        let urls = [Diagnostics.shared.logURL,
                    Diagnostics.shared.crashURL,
                    Diagnostics.shared.directory.appendingPathComponent("run.old.log")]
        var total = 0
        for url in urls {
            guard let attrs = try? fm.attributesOfItem(atPath: url.path),
                  let size = attrs[.size] as? Int else { continue }
            total += size
        }
        return total
    }

    private static func tierLabel(_ mb: Int) -> String {
        if mb <= 0 { return "已关闭" }
        if mb >= 1024 { return "\(mb / 1024) GB" }
        return "\(mb) MB"
    }
}

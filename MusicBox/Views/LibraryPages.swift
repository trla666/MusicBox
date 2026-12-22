import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - 收藏

struct LikedView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlayerEngine

    @State private var showImport = false
    @State private var importText = ""
    @State private var isImporting = false
    @State private var importMessage: String?
    @State private var selectedPlaylist: Playlist?
    @State private var showNewPlaylist = false
    @State private var newPlaylistName = ""
    /// 点开的收藏歌单（在线）
    @State private var openedSavedPlaylist: SavedPlaylist?

    private var userPlaylists: [Playlist] {
        library.playlists.filter { $0.id != "liked" }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                header

                statsStrip

                if let importMessage {
                    Text(importMessage)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.orange.opacity(0.85))
                        .padding(.horizontal, 20)
                }

                sectionTitle("歌单")
                VStack(spacing: 8) {
                    ForEach(userPlaylists) { playlist in
                        playlistRow(playlist)
                    }
                    newPlaylistCard
                }
                .padding(.horizontal, 18)

                if !library.savedPlaylists.isEmpty {
                    HStack(alignment: .firstTextBaseline) {
                        sectionTitle("收藏的歌单")
                        Spacer()
                        Text("\(library.savedPlaylists.count) 个")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Trla.ink4)
                            .padding(.trailing, 22)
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
                        sectionTitle("最近播放")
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
                        .buttonStyle(.plain)
                        .padding(.trailing, 22)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(Array(library.historySongs.prefix(12))) { song in
                                Button {
                                    player.play(song, queue: library.historySongs)
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        CoverView(song: song, size: 96, corner: 14)
                                        Text(song.title)
                                            .font(.system(size: 11.5, weight: .medium))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                            .frame(width: 96, alignment: .leading)
                                    }
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button {
                                        player.play(song, queue: library.historySongs)
                                    } label: { Label("播放", systemImage: "play.fill") }
                                    Button {
                                        player.insertNext(song)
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
                    sectionTitle("我喜欢")
                    Spacer()
                    if !library.likedSongs.isEmpty {
                        let pending = library.likedSongs.filter { $0.localFile == nil }.count
                        Button {
                            guard let first = library.likedSongs.randomElement() else { return }
                            player.isShuffle = true
                            player.play(first, queue: library.likedSongs)
                        } label: {
                            Image(systemName: "shuffle")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Trla.ink2)
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 12)

                        Button {
                            downloadAllLiked()
                        } label: {
                            Label(pending > 0 ? "全部下载（\(pending)）" : "已全部下载",
                                  systemImage: pending > 0 ? "arrow.down.circle" : "checkmark.circle")
                                .font(.system(size: 11.5))
                                .foregroundStyle(pending > 0 ? Trla.ink2 : Trla.ink3)
                        }
                        .buttonStyle(.plain)
                        .disabled(pending == 0)
                        .padding(.trailing, 22)
                    }
                }

                if library.likedSongs.isEmpty {
                    emptyState
                } else {
                    LazyVStack(spacing: 4) {
                        ForEach(library.likedSongs) { song in
                            Button {
                                player.play(song, queue: library.likedSongs)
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

                Color.clear.frame(height: 8)
            }
        }
        .sheet(item: $selectedPlaylist) { playlist in
            PlaylistDetailView(playlistID: playlist.id)
                .environmentObject(library)
                .environmentObject(player)
        }
        .sheet(item: $openedSavedPlaylist) { item in
            OnlinePlaylistView(playlistID: item.id, title: item.name, cover: item.cover)
                .environmentObject(player)
                .environmentObject(library)
        }
        .alert("导入网易云歌单", isPresented: $showImport) {
            TextField("歌单链接或 id", text: $importText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("取消", role: .cancel) { importText = "" }
            Button("导入") { importPlaylist() }
        } message: {
            Text("粘贴 https://music.163.com/playlist?id=xxx 这样的链接")
        }
        .alert("新建歌单", isPresented: $showNewPlaylist) {
            TextField("歌单名", text: $newPlaylistName)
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
        HStack(alignment: .firstTextBaseline) {
            Text("收藏")
                .font(.system(size: 32, weight: .bold))
                .foregroundStyle(.white)

            Spacer()

            if isImporting {
                HStack(spacing: 6) {
                    ProgressView().scaleEffect(0.6).tint(.white)
                    Text("导入中…")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.white.opacity(0.45))
                }
            } else {
                Button {
                    showImport = true
                } label: {
                    Label("导入歌单", systemImage: "square.and.arrow.down")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.white.opacity(0.5))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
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
            statCell(value: "\(library.likedSongs.filter { $0.localFile != nil }.count)",
                     label: "已下载",
                     icon: "arrow.down.circle.fill",
                     tint: Color(red: 0.42, green: 0.80, blue: 0.68))
        }
        .padding(.vertical, 13)
        .liquidGlass(radius: 20)
        .padding(.horizontal, 18)
    }

    private var statDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.07))
            .frame(width: 0.8, height: 28)
    }

    private func statCell(value: String, label: String, icon: String, tint: Color) -> some View {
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
                .font(.system(size: 10.5))
                .foregroundStyle(Trla.ink4)
        }
        .frame(maxWidth: .infinity)
    }

    private func sectionTitle(_ text: String) -> some View {
        HStack(spacing: 7) {
            Capsule()
                .fill(Trla.accent.opacity(0.85))
                .frame(width: 2.5, height: 11)
            Text(text)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.62))
        }
        .padding(.horizontal, 22)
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
                            .foregroundStyle(.white)
                            .padding(4)
                            .background(Color.black.opacity(0.42), in: Circle())
                            .padding(5)
                    }
                Text(item.name)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(width: 96, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                openedSavedPlaylist = item
            } label: {
                Label("打开", systemImage: "list.bullet")
            }
            Button(role: .destructive) {
                library.removeSavedPlaylist(item.id)
            } label: {
                Label("取消收藏", systemImage: "heart.slash")
            }
        }
    }

    /// 收藏里还没落地的，一次性排进下载队列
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
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text("\(playlist.songIDs.count) 首")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.35))
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.2))
            }
            .padding(12)
            .liquidGlass(radius: 18)
        }
        .buttonStyle(.plain)
    }

    /// 空歌单不是问题，给用户一条能立刻走的路，而不是一屏空白
    private var emptyState: some View {
        TrlaEmptyState(
            icon: "heart",
            title: "还没有收藏",
            hint: "播放时点个心，歌就收在这里",
            actionTitle: "去发现找歌",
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
                        .fill(Color.white.opacity(0.05))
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
                    .strokeBorder(Color.white.opacity(0.10),
                                  style: StrokeStyle(lineWidth: 0.9, dash: [4, 3]))
            )
        }
        .buttonStyle(.plain)
    }

    private func importPlaylist() {
        let text = importText
        importText = ""
        guard let id = Self.extractPlaylistID(from: text) else {
            importMessage = "链接里没找到歌单 id"
            return
        }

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

        if trimmed.allSatisfy({ $0.isNumber }) { return trimmed }
        return nil
    }
}

// MARK: - 歌单详情

struct PlaylistDetailView: View {
    let playlistID: String
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlayerEngine
    @Environment(\.dismiss) private var dismiss

    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmingDelete = false
    @State private var toast: String?
    @State private var isSelecting = false
    @State private var selection: Set<String> = []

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
                    } else {
                        ForEach(songs) { song in
                            Button {
                                if isSelecting {
                                    toggleSelect(song.id)
                                } else {
                                    player.play(song, queue: songs)
                                }
                            } label: {
                                SongRowView(song: song,
                                            isCurrent: player.currentSong?.id == song.id,
                                            isPlaying: player.isPlaying && player.currentSong?.id == song.id,
                                            removalPlaylistID: isLikedList ? nil : playlistID,
                                            isSelecting: isSelecting,
                                            isSelected: selection.contains(song.id))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
            }
            .background(
                LinearGradient(colors: [Color(red: 0.05, green: 0.05, blue: 0.08),
                                        Color(red: 0.10, green: 0.09, blue: 0.14)],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
            )
            .navigationTitle(playlist?.name ?? "歌单")
            .navigationBarTitleDisplayMode(.inline)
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
                        .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.5))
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
                        player.isShuffle = false
                        player.play(first, queue: songs)
                    } label: {
                        Image(systemName: "play.fill")
                    }
                    .disabled(songs.isEmpty)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            player.isShuffle = true
                            if let first = songs.randomElement() { player.play(first, queue: songs) }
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
        .preferredColorScheme(.dark)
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
                    .background(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 0.8))
            }
            .buttonStyle(.plain)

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
            .buttonStyle(.plain)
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
                .buttonStyle(.plain)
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
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Text("\(songs.count) 首 · \(totalDurationText)")
                    .font(.system(size: 11))
                    .foregroundStyle(Trla.ink3)

                HStack(spacing: 8) {
                    Button {
                        guard let first = songs.first else { return }
                        player.isShuffle = false
                        player.play(first, queue: songs)
                    } label: {
                        Label("播放全部", systemImage: "play.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                LinearGradient(colors: [Trla.accent, Trla.accent.opacity(0.82)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)

                    Button {
                        player.isShuffle = true
                        if let first = songs.randomElement() { player.play(first, queue: songs) }
                    } label: {
                        Image(systemName: "shuffle")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Trla.ink2)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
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
    @EnvironmentObject private var player: PlayerEngine
    @ObservedObject private var downloads = DownloadManager.shared

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                header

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
                } else if !library.downloadedSongs.isEmpty {
                    LazyVStack(spacing: 4) {
                        ForEach(library.downloadedSongs) { song in
                            Button {
                                player.play(song, queue: library.downloadedSongs)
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

                Color.clear.frame(height: 8)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("下载")
                .font(.system(size: 32, weight: .bold))
                .foregroundStyle(.white)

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
                .buttonStyle(.plain)
                .padding(.trailing, 10)
            }

            if downloads.activeCount > 0 {
                Text("\(downloads.activeCount) 个进行中")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.white.opacity(0.4))
            } else if !downloads.items.isEmpty {
                Button {
                    downloads.clearFinished()
                } label: {
                    Text("清除记录")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.white.opacity(0.45))
                }
                .buttonStyle(.plain)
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
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(item.song.artist)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.white.opacity(0.4))
                    .lineLimit(1)
                statusView(item.phase)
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
                .buttonStyle(.plain)
            }

            Button {
                downloads.cancel(item.song.id)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(Color.white.opacity(0.22))
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .liquidGlass(radius: 18)
    }

    @ViewBuilder
    private func statusView(_ phase: DownloadManager.Phase) -> some View {
        switch phase {
        case .waiting:
            statusText("排队中", color: Color.white.opacity(0.35))
        case .resolving:
            statusText("正在向音源要地址…", color: Color.white.opacity(0.35))
        case .downloading(let progress):
            HStack(spacing: 8) {
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
                    .tint(.white.opacity(0.7))
                    .frame(width: 120)
                Text("\(Int(progress * 100))%")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.white.opacity(0.4))
            }
            .padding(.top, 2)
        case .finished:
            statusText("已下载", color: Color.green.opacity(0.7))
        case .failed(let message):
            HStack(spacing: 5) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 9))
                Text(message)
                    .lineLimit(1)
                Text("· 点右侧重试")
                    .foregroundStyle(Color.white.opacity(0.3))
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
    @EnvironmentObject private var player: PlayerEngine
    @ObservedObject private var sourceEngine = SourceEngine.shared

    @State private var keyword = ""
    @State private var onlineResults: [Song] = []
    @State private var isSearching = false
    @State private var searchError: String?
    /// 当前选中的在线平台
    @State private var platform: MusicSearchService.Platform = .netease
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

    enum SearchKind: CaseIterable {
        case songs, playlists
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

            if showSuggestions {
                suggestionList
            }

            kindBar

            if kind == .songs {
                platformBar
            }
            statusBar

            if trimmedKeyword.isEmpty {
                hint
            } else if kind == .playlists {
                playlistResultsSection
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) {
                        if !onlineResults.isEmpty {
                            HStack(spacing: 8) {
                                sectionTitle(platform.badge)
                                Spacer()

                                Button {
                                    player.appendToQueue(onlineResults)
                                    batchMessage = "已加入队列 \(onlineResults.count) 首"
                                } label: {
                                    Text("排队")
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(Trla.ink2)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 0.8))
                                }
                                .buttonStyle(.plain)

                                Button {
                                    guard let first = onlineResults.first else { return }
                                    player.isShuffle = false
                                    player.play(first, queue: onlineResults)
                                } label: {
                                    Text("全部播放")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(.black)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(Capsule().fill(Color.white.opacity(0.9)))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.trailing, 22)

                            songList(onlineResults)
                            if hasMore {
                                loadMoreButton
                            }
                        }
                        if !localResults.isEmpty {
                            sectionTitle("本地")
                            songList(localResults)
                        }
                        if onlineResults.isEmpty && localResults.isEmpty && !isSearching {
                            emptySearchCard
                        }
                    }
                    .padding(.bottom, 20)
                }
            }

            Spacer(minLength: 0)
        }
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
                    .foregroundStyle(.white)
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
                .environmentObject(player)
                .environmentObject(library)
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
                        .foregroundStyle(kind == item ? .black : Trla.ink2)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 6)
                        .background {
                            if kind == item {
                                Capsule().fill(Color.white.opacity(0.92))
                            } else {
                                Capsule().stroke(Color.white.opacity(0.16), lineWidth: 0.8)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
            Spacer()
            if kind == .playlists {
                Text("歌单搜索走网易云")
                    .font(.system(size: 10))
                    .foregroundStyle(Trla.ink4)
                    .padding(.trailing, 20)
            }
        }
        .padding(.horizontal, 20)
    }

    private var playlistResultsSection: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                if !playlistResults.isEmpty {
                    HStack(spacing: 8) {
                        sectionTitle("歌单")
                        Spacer()
                        Text("\(playlistTotal) 个")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Trla.ink4)
                            .padding(.trailing, 22)
                    }

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12),
                                        GridItem(.flexible(), spacing: 12)],
                              spacing: 12) {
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
                                    ProgressView().scaleEffect(0.6).tint(.white)
                                }
                                Text(isSearchingPlaylist ? "加载中…" : "加载更多")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(Trla.ink2)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .liquidGlass(radius: 16)
                        }
                        .buttonStyle(.plain)
                        .disabled(isSearchingPlaylist)
                        .padding(.horizontal, 18)
                    }
                } else if isSearchingPlaylist {
                    HStack(spacing: 8) {
                        ProgressView().scaleEffect(0.7).tint(.white)
                        Text("正在找和「\(trimmedKeyword)」有关的歌单…")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.white.opacity(0.5))
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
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
                                .foregroundStyle(.black)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 7)
                                .background(Capsule().fill(Color.white.opacity(0.9)))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 20)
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
                .foregroundStyle(Color.white.opacity(0.4))

            TextField("", text: $keyword,
                      prompt: Text("搜歌名、歌手").foregroundStyle(Color.white.opacity(0.35)))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .foregroundStyle(.white)
                .submitLabel(.search)
                .onSubmit { runSearch(record: true) }
                .onChange(of: keyword) { _, value in
                    scheduleSearch(value)
                    scheduleSuggest(value)
                }

            if isSearching {
                ProgressView()
                    .scaleEffect(0.7)
                    .tint(.white)
            } else if !keyword.isEmpty {
                Button {
                    keyword = ""
                    onlineResults = []
                    searchError = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color.white.opacity(0.3))
                }
                .buttonStyle(.plain)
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
                ForEach(MusicSearchService.Platform.allCases) { item in
                    let selected = item == platform
                    Button {
                        guard item != platform else { return }
                        platform = item
                        onlineResults = []
                        searchError = nil
                        if !trimmedKeyword.isEmpty {
                            runSearch()
                        }
                    } label: {
                        Text(item.title)
                            .font(.system(size: 12, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? .white : Color.white.opacity(0.70))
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
                                        Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8)
                                    )
                                } else {
                                    Capsule().fill(Color.white.opacity(0.05))
                                        .overlay(
                                            Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.8)
                                        )
                                }
                            }
                    }
                    .buttonStyle(.plain)
                }

                Text(platform.note)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.white.opacity(0.32))
                    .padding(.leading, 2)
            }
            .padding(.horizontal, 18)
        }
    }

    @ViewBuilder
    private var statusBar: some View {
        if player.isResolving {
            HStack(spacing: 8) {
                ProgressView().scaleEffect(0.65).tint(.white)
                Text("正在向音源要播放地址…")
            }
            .font(.system(size: 12))
            .foregroundStyle(Color.white.opacity(0.5))
            .padding(.horizontal, 20)
        } else if let error = player.errorMessage {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                Text(ErrText.human(error)).lineLimit(3)
            }
            .font(.system(size: 12))
            .foregroundStyle(Color.orange.opacity(0.85))
            .padding(.horizontal, 20)
        } else if let searchError {
            HStack(spacing: 8) {
                Image(systemName: "wifi.exclamationmark")
                Text(ErrText.human(searchError)).lineLimit(3)
            }
            .font(.system(size: 12))
            .foregroundStyle(Color.orange.opacity(0.85))
            .padding(.horizontal, 20)
        } else if !sourceEngine.isLoaded {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.circle")
                Text("没有加载到音源脚本，去设置里开启")
            }
            .font(.system(size: 12))
            .foregroundStyle(Color.orange.opacity(0.7))
            .padding(.horizontal, 20)
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        HStack(spacing: 7) {
            Capsule()
                .fill(Trla.accent.opacity(0.85))
                .frame(width: 2.5, height: 11)
            Text(text)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.62))
        }
        .padding(.horizontal, 22)
    }

    private func songList(_ songs: [Song]) -> some View {
        LazyVStack(spacing: 4) {
            ForEach(songs) { song in
                Button {
                    player.play(song, queue: mergedQueue)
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

            HStack(spacing: 8) {
                ForEach(MusicSearchService.Platform.allCases.filter { $0 != platform }) { item in
                    Button {
                        platform = item
                        onlineResults = []
                        searchError = nil
                        runSearch(record: true)
                    } label: {
                        Text(item.title)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(Color.white.opacity(0.08)))
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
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
                    ProgressView().scaleEffect(0.7).tint(.white)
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
        .buttonStyle(.plain)
        .disabled(isLoadingMore)
    }

    private var hint: some View {
        VStack(spacing: 18) {
            TrlaEmptyState(
                icon: "magnifyingglass",
                title: "搜点什么吧",
                hint: "输入歌名或歌手，回车搜索\n同时会搜本地歌库",
                tint: Trla.accent2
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
                        .buttonStyle(.plain)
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
                                        .foregroundStyle(.white.opacity(0.86))
                                        .lineLimit(1)
                                        .padding(.horizontal, 13)
                                        .padding(.vertical, 8)
                                        .liquidGlass(radius: 15)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .scrollClipDisabled()
                }
                .padding(.horizontal, 20)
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
                                            .foregroundStyle(.white.opacity(0.86))
                                            .lineLimit(1)
                                            .padding(.horizontal, 13)
                                            .padding(.vertical, 8)
                                            .liquidGlass(radius: 15)
                                    }
                                    .buttonStyle(.plain)
                                }
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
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

    /// 某个平台失败后的自动兜底：换网易云搜同一词，并说明为什么换
    private func fallbackToNetease(reason: String?) {
        platform = .netease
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
                .buttonStyle(.plain)

                if index < suggestions.count - 1 {
                    Rectangle()
                        .fill(Color.white.opacity(0.05))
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
    @AppStorage("trla.visualizerTheme") private var visualizerTheme = VisualizerTheme.cosmicOcean.rawValue
    @AppStorage("trla.miniLyric") private var showMiniLyric = true

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 24) {
                Text("设置")
                    .font(.system(size: 32, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.top, 10)

                brandCard
                    .padding(.horizontal, 18)

                group(title: "歌库") {
                    row(icon: "music.note.list", title: "本地歌曲", detail: "\(library.songs.count) 首")
                    row(icon: "arrow.down.circle", title: "已下载", detail: "\(library.downloadedSongs.count) 首")
                    row(icon: "heart", title: "收藏", detail: "\(library.likedSongs.count) 首")
                    row(icon: "clock.arrow.circlepath", title: "最近播放", detail: "\(library.historySongs.count) 首")
                    Button {
                        showStats = true
                    } label: {
                        row(icon: "chart.bar.xaxis",
                            title: "聆听统计",
                            detail: "最常听的歌手和歌")
                    }
                    .buttonStyle(.plain)
                }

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
                    .buttonStyle(.plain)

                    Button {
                        showBackupPicker = true
                    } label: {
                        row(icon: "square.and.arrow.down",
                            title: "从备份恢复",
                            detail: "只增不删，不覆盖现有")
                    }
                    .buttonStyle(.plain)
                }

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
                        row(icon: "waveform", title: "音质偏好", detail: qualityName(player.preferredQuality))
                    }

                    Toggle(isOn: $showMiniLyric) {
                        row(icon: "text.bubble",
                            title: "迷你条显示歌词",
                            detail: showMiniLyric ? "跟着歌词走" : "只显示歌手")
                    }
                    .tint(Trla.accent)

                    Toggle(isOn: $player.autoRadio) {
                        row(icon: "infinity",
                            title: "队列放完自动续歌",
                            detail: player.autoRadio ? "按当前歌手接着推" : "放完就停")
                    }
                    .tint(Trla.accent)

                    Menu {
                        Button("关闭") { player.startSleepTimer(minutes: 0) }
                        Button("15 分钟") { player.startSleepTimer(minutes: 15) }
                        Button("30 分钟") { player.startSleepTimer(minutes: 30) }
                        Button("60 分钟") { player.startSleepTimer(minutes: 60) }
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

                group(title: "音源") {
                    row(icon: "antenna.radiowaves.left.and.right",
                        title: "在线音源",
                        detail: sourceEngine.isLoaded
                            ? "\(sourceEngine.availableSources.count) 个平台可用"
                            : "未加载")
                    Button {
                        showScripts = true
                    } label: {
                        row(icon: "doc.text",
                            title: "自定义源脚本",
                            detail: "\(sourceEngine.scripts.count) 个 · 启用 \(sourceEngine.scripts.filter(\.isEnabled).count) 个")
                    }
                    .buttonStyle(.plain)
                    Button {
                        searchBaseDraft = MusicSearchService.shared.baseURL
                        showSearchBase = true
                    } label: {
                        row(icon: "server.rack",
                            title: "搜索接口",
                            detail: MusicSearchService.shared.baseURL.isEmpty ? "网易云直连 · 自动" : "自定义中转")
                    }
                    .buttonStyle(.plain)

                    Button {
                        showHealth = true
                    } label: {
                        row(icon: "waveform.path.ecg",
                            title: "音源可用性检测",
                            detail: healthSummary)
                    }
                    .buttonStyle(.plain)
                }

                group(title: "存储") {
                    row(icon: "internaldrive", title: "已下载音频", detail: Self.humanSize(Self.directorySize(AppPaths.musicDir)))
                    row(icon: "photo", title: "封面缓存", detail: Self.humanSize(Self.directorySize(AppPaths.coverDir)))

                    Button {
                        cleanUnusedCovers()
                    } label: {
                        row(icon: "trash", title: "清理未使用的封面", detail: storageMessage ?? "只删没被歌曲引用的")
                    }
                    .buttonStyle(.plain)

                    Button {
                        cleanCrashLog()
                    } label: {
                        row(icon: "exclamationmark.triangle", title: "清除崩溃日志", detail: "崩溃 \(crashCount) 条")
                    }
                    .buttonStyle(.plain)
                }

                group(title: "诊断") {
                    Button {
                        showDiagnostics = true
                    } label: {
                        row(icon: "stethoscope",
                            title: "自检与日志",
                            detail: SelfTest.shared.isRunning ? "检测中…" : "播不了就点这里")
                    }
                    .buttonStyle(.plain)
                    Button {
                        UIPasteboard.general.string = Diagnostics.shared.exportText()
                    } label: {
                        row(icon: "doc.on.doc",
                            title: "复制日志",
                            detail: "崩溃 \(crashCount) 条")
                    }
                    .buttonStyle(.plain)
                }

                group(title: "关于") {
                    Button {
                        showChangelog = true
                    } label: {
                        row(icon: "clock.arrow.circlepath",
                            title: "更新记录",
                            detail: "这一版改了什么")
                    }
                    .buttonStyle(.plain)
                    row(icon: "info.circle", title: "版本", detail: appVersion)
                    row(icon: "lock.shield", title: "隐私", detail: "无需登录 · 数据仅存本机")
                }

                Color.clear.frame(height: 8)
            }
        }
        .sheet(isPresented: $showDiagnostics) {
            NavigationStack { DiagnosticsView() }
        }
        .sheet(isPresented: $showScripts) {
            SourceScriptsView()
        }
        .sheet(isPresented: $showHealth) {
            SourceHealthView(checker: healthChecker)
        }
        .task {
            guard SourceHealthChecker.isStale, !healthChecker.isRunning else { return }
            try? await Task.sleep(nanoseconds: 800_000_000)
            healthChecker.run()
        }
        .sheet(isPresented: $showChangelog) {
            NavigationStack { ChangelogView() }
        }
        .sheet(isPresented: $showStats) {
            ListeningStatsView()
                .environmentObject(library)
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
    }

    private var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.0.0"
    }

    private var brandCard: some View {
        HStack(spacing: 14) {
            Image("BrandMark")
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 60, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.8)
                )

            VStack(alignment: .leading, spacing: 3) {
                Text("Trla")
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(.white)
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
                .background(Capsule().fill(Color.white.opacity(0.08)))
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

    private func cleanCrashLog() {
        let count = crashCount
        guard count > 0 else {
            storageMessage = "没有崩溃日志要清"
            return
        }
        try? FileManager.default.removeItem(at: Diagnostics.shared.crashURL)
        storageMessage = "已清除 \(count) 条崩溃记录"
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
                .foregroundStyle(Color.white.opacity(0.42))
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

    private func row(icon: String, title: String, detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(Trla.ink2)
                .frame(width: 28, height: 28)
                .background(Color.white.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            Text(title)
                .font(.system(size: 14.5))
                .foregroundStyle(.white)

            Spacer(minLength: 8)

            Text(detail)
                .font(.system(size: 12))
                .foregroundStyle(Trla.ink3)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) {
            // 行间细分隔线，设置页才不会糊成一整块
            Rectangle()
                .fill(Color.white.opacity(0.055))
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

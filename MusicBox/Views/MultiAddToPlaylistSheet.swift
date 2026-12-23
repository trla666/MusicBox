import SwiftUI

/// 「加到歌单」批量版：下载页多选之后用。
///
/// 单曲那版（`AddToPlaylistSheet`）是为了「这一首」，这里是为了「这几首」：
/// 文案、计数、完成回调都不一样（这边加完要退出选择态），
/// 硬塞进一个视图会到处是 if，干脆分开。
struct MultiAddToPlaylistSheet: View {
    let songIDs: [String]
    /// 加完把结果说给调用方：它会关面板、弹 toast、退出选择态
    let onDone: (String) -> Void

    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var newName = ""
    @State private var flash: String?

    private var userPlaylists: [Playlist] {
        library.playlists.filter { $0.id != "liked" }
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 12) {
                    summaryCard
                    createRow

                    if userPlaylists.isEmpty {
                        Text("还没有歌单，上面输个名字就能建一个，顺便把这几首放进去")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Trla.ink4)
                            .multilineTextAlignment(.center)
                            .padding(.top, 4)
                    } else {
                        VStack(spacing: 8) {
                            ForEach(userPlaylists) { playlist in
                                playlistRow(playlist)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(Trla.bg0.ignoresSafeArea())
            .navigationTitle("加到歌单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .trlaToast(flash)
        .presentationDetents([.medium, .large])
        .preferredColorScheme(TrlaAppearance.storedScheme)
    }

    // MARK: - 组件

    private var summaryCard: some View {
        HStack(spacing: 11) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 17))
                .foregroundStyle(Trla.accent)

            VStack(alignment: .leading, spacing: 3) {
                Text("已选 \(songIDs.count) 首")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Trla.ink)
                Text("点下面的歌单，一次全加进去")
                    .font(.system(size: 11))
                    .foregroundStyle(Trla.ink3)
            }

            Spacer(minLength: 8)
        }
        .padding(11)
        .background(Trla.w(0.05),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Trla.w(0.07), lineWidth: 0.6)
        )
    }

    private var createRow: some View {
        HStack(spacing: 8) {
            TextField("新建歌单，顺便放进去…", text: $newName)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(Trla.ink)
                .submitLabel(.done)
                .onSubmit { createAndAdd() }
                .padding(.horizontal, 13)
                .padding(.vertical, 10)
                .background(Trla.w(0.06), in: Capsule())
                .overlay(Capsule().strokeBorder(Trla.w(0.07), lineWidth: 0.6))

            Button {
                createAndAdd()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Trla.ink)
                    .frame(width: 37, height: 37)
                    .background(
                        LinearGradient(colors: [Trla.accent, Trla.accent.opacity(0.75)],
                                       startPoint: .topLeading,
                                       endPoint: .bottomTrailing),
                        in: Circle()
                    )
            }
            .buttonStyle(PressableIcon(scale: 0.94, dim: 0.8))
            .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .opacity(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.4 : 1)
        }
    }

    private func playlistRow(_ playlist: Playlist) -> some View {
        let inside = Set(playlist.songIDs)
        let todo = songIDs.filter { !inside.contains($0) }

        return Button {
            guard !todo.isEmpty else {
                flash = "这几首都已经在「\(playlist.name)」里了"
                return
            }
            for id in todo {
                library.addSong(id, toPlaylist: playlist.id)
            }
            onDone("已把 \(todo.count) 首加到「\(playlist.name)」")
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "music.note.list")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Trla.ink3)

                Text(playlist.name)
                    .font(.system(size: 13))
                    .foregroundStyle(Trla.ink)
                    .lineLimit(1)

                Spacer(minLength: 8)

                Text("\(playlist.songIDs.count) 首")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Trla.ink4)

                Image(systemName: todo.isEmpty ? "checkmark.circle.fill" : "plus.circle")
                    .font(.system(size: 13))
                    .foregroundStyle(todo.isEmpty ? Trla.accent : Trla.ink3)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 12)
            .background(Trla.w(0.05),
                        in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(PressableIcon())
    }

    // MARK: - 动作

    private func createAndAdd() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let songs = songIDs.compactMap { id in library.songs.first(where: { $0.id == id }) }
        let playlist = library.addPlaylist(name: name, songs: songs)
        newName = ""
        onDone("已新建「\(playlist.name)」并放进去 \(songs.count) 首")
    }
}

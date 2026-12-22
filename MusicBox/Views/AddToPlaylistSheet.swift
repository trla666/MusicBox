import SwiftUI

/// 「加到歌单」面板：列出自建歌单，点一下就加；也能就地新建一个再顺手放进去
struct AddToPlaylistSheet: View {
    let song: Song

    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var newName = ""
    @State private var toast: String?

    private var userPlaylists: [Playlist] {
        library.playlists.filter { $0.id != "liked" }
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 12) {
                    songCard
                    createRow

                    if userPlaylists.isEmpty {
                        Text("还没有自建歌单，上面输个名字就能建一个")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Trla.ink4)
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
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
        .onAppear {
            // 在线搜来的歌先入库，否则加进歌单后也读不出这首歌
            library.ensureSong(song)
        }
    }

    // MARK: - 组件

    private var songCard: some View {
        HStack(spacing: 11) {
            CoverView(song: song, size: 44, corner: 10)

            VStack(alignment: .leading, spacing: 3) {
                Text(song.title)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(song.artist)
                    .font(.system(size: 11))
                    .foregroundStyle(Trla.ink3)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)
        }
        .padding(11)
        .background(Color.white.opacity(0.05),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.07), lineWidth: 0.6)
        )
    }

    private var createRow: some View {
        HStack(spacing: 8) {
            TextField("新建歌单…", text: $newName)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(.white)
                .submitLabel(.done)
                .onSubmit { createAndAdd() }
                .padding(.horizontal, 13)
                .padding(.vertical, 10)
                .background(Color.white.opacity(0.06), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.07), lineWidth: 0.6))

            Button {
                createAndAdd()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 37, height: 37)
                    .background(
                        LinearGradient(colors: [Trla.accent, Trla.accent.opacity(0.75)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: Circle()
                    )
            }
            .buttonStyle(.plain)
            .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .opacity(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.4 : 1)
        }
    }

    private func playlistRow(_ playlist: Playlist) -> some View {
        let alreadyIn = playlist.songIDs.contains(song.id)

        return Button {
            if alreadyIn {
                flash("已经在「\(playlist.name)」里了")
            } else {
                library.addSong(song.id, toPlaylist: playlist.id)
                flash("已加到「\(playlist.name)」")
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "music.note.list")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Trla.ink3)

                Text(playlist.name)
                    .font(.system(size: 13))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                Spacer(minLength: 8)

                Text("\(playlist.songIDs.count) 首")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Trla.ink4)

                Image(systemName: alreadyIn ? "checkmark.circle.fill" : "plus.circle")
                    .font(.system(size: 13))
                    .foregroundStyle(alreadyIn ? Trla.accent : Trla.ink3)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 12)
            .background(Color.white.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 动作

    private func createAndAdd() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let playlist = library.addPlaylist(name: name, songs: [song])
        newName = ""
        flash("已新建「\(playlist.name)」并放进去")
    }

    private func flash(_ text: String) {
        withAnimation(.easeOut(duration: 0.15)) { toast = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            if toast == text { withAnimation(.easeIn(duration: 0.2)) { toast = nil } }
        }
    }
}

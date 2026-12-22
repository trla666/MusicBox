import SwiftUI
import UniformTypeIdentifiers

/// 发现页：本地歌库入口 + 最近添加 + 全部歌曲
struct DiscoverView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlayerEngine

    @State private var showImporter = false
    @State private var toast: String?

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 22) {
                titleBar

                if library.songs.isEmpty {
                    emptyState
                } else {
                    recentSection
                    allSongsSection
                }

                Color.clear.frame(height: 8)
            }
            .padding(.top, 10)
        }
        .sheet(isPresented: $showImporter) {
            SystemFilePicker(types: [.audio], allowsMultiple: true) { urls in
                showImporter = false
                guard !urls.isEmpty else { return }
                handleImport(.success(urls))
            }
            .ignoresSafeArea()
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
                showToast("已刷新 \(library.songs.count) 首")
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

    // MARK: - 空态

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "square.stack")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(Color.white.opacity(0.2))

            Text("还没有歌")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)

            Text("点右上角 + 从「文件」里选歌；\n也可以把音频放进「文件」App → 我的 iPhone → Trla，\n再点右上角刷新按钮")
                .font(.system(size: 13))
                .foregroundStyle(Color.white.opacity(0.4))
                .multilineTextAlignment(.center)

            Button {
                showImporter = true
            } label: {
                Text("导入歌曲")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 11)
                    .background(Color.white, in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 90)
        .padding(.horizontal, 30)
    }

    // MARK: - 最近添加

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 4) {
                Text("最近添加")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.28))
                Spacer()
            }
            .padding(.horizontal, 18)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(recentSongs) { song in
                        Button {
                            playSong(song)
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                CoverView(song: song, size: 132, corner: 16)
                                Text(song.title)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.white)
                                    .lineLimit(2)
                                    .frame(width: 132, alignment: .leading)
                                Text(song.artist)
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color.white.opacity(0.4))
                                    .lineLimit(1)
                                    .frame(width: 132, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 18)
            }
        }
    }

    private var recentSongs: [Song] {
        Array(library.songs.suffix(8).reversed())
    }

    // MARK: - 全部歌曲

    private var allSongsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("全部歌曲")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white)
                Spacer()
                Text("\(library.songs.count) 首")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.white.opacity(0.35))
            }
            .padding(.horizontal, 18)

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

    // MARK: - 行为

    private func playSong(_ song: Song) {
        player.play(song, queue: library.songs)
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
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
        case .failure(let error):
            showToast("导入失败：\(error.localizedDescription)")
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
    }

    private var durationText: String {
        guard song.duration > 0 else { return "--:--" }
        let total = Int(song.duration)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

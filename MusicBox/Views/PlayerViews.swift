import SwiftUI
import UIKit

// MARK: - 封面

struct CoverView: View {
    let song: Song
    var size: CGFloat = 54
    var corner: CGFloat = 12

    var body: some View {
        ZStack {
            if let image = loadImage() {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(
                        LinearGradient(colors: [Color.white.opacity(0.18), Color.white.opacity(0.05)],
                                       startPoint: .topLeading,
                                       endPoint: .bottomTrailing)
                    )
                    .overlay(
                        Image(systemName: "music.note")
                            .font(.system(size: size * 0.34))
                            .foregroundStyle(Color.white.opacity(0.3))
                    )
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }

    private func loadImage() -> UIImage? {
        guard let file = song.coverFile else { return nil }
        let url = AppPaths.coverDir.appendingPathComponent(file)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }
}

// MARK: - 迷你播放条

struct MiniPlayerView: View {
    @EnvironmentObject private var player: PlayerEngine
    @State private var showFullPlayer = false

    var body: some View {
        if let song = player.currentSong {
            HStack(spacing: 12) {
                Button {
                    showFullPlayer = true
                } label: {
                    HStack(spacing: 12) {
                        CoverView(song: song, size: 42, corner: 10)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(song.title)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(song.artist)
                                .font(.system(size: 11))
                                .foregroundStyle(Color.white.opacity(0.45))
                                .lineLimit(1)
                        }

                        Spacer(minLength: 4)
                    }
                }
                .buttonStyle(.plain)

                Button {
                    player.togglePlayPause()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)

                Button {
                    player.next()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.white.opacity(0.7))
                        .frame(width: 28, height: 32)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
            .padding(.horizontal, 16)
            .padding(.bottom, 6)
            .fullScreenCover(isPresented: $showFullPlayer) {
                NowPlayingView()
            }
        }
    }
}

// MARK: - 全屏播放页

struct NowPlayingView: View {
    @EnvironmentObject private var player: PlayerEngine
    @EnvironmentObject private var library: LibraryStore
    @ObservedObject private var downloads = DownloadManager.shared
    @Environment(\.dismiss) private var dismiss
    @State private var showLyrics = true

    var body: some View {
        ZStack {
            background
            VStack(spacing: 0) {
                header
                if showLyrics {
                    lyricsArea
                    seekArea
                } else {
                    bigCover
                    seekArea
                    lyricsPlaceholder
                }
                controls
                secondaryActions
            }
            .padding(.bottom, 18)
        }
    }

    private var background: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.10, green: 0.09, blue: 0.13),
                                    Color(red: 0.02, green: 0.02, blue: 0.03)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            if let song = player.currentSong {
                CoverView(song: song, size: 320, corner: 40)
                    .blur(radius: 90)
                    .opacity(0.35)
                    .ignoresSafeArea()
            }
        }
    }

    private var header: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.7))
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)

            Spacer()

            VStack(spacing: 2) {
                Text(player.currentSong?.title ?? "未在播放")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(player.currentSong?.artist ?? "")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.white.opacity(0.45))
                    .lineLimit(1)
            }

            Spacer()

            Button {
                withAnimation(.snappy(duration: 0.25)) { showLyrics.toggle() }
            } label: {
                Image(systemName: showLyrics ? "photo" : "text.alignleft")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.7))
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }

    private var bigCover: some View {
        Group {
            if let song = player.currentSong {
                CoverView(song: song, size: 300, corner: 28)
                    .shadow(color: .black.opacity(0.5), radius: 30, y: 18)
                    .padding(.top, 24)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var lyricsPlaceholder: some View {
        Text("点右上角切换歌词")
            .font(.system(size: 12))
            .foregroundStyle(Color.white.opacity(0.3))
            .padding(.top, 12)
            .frame(maxHeight: .infinity)
    }

    private var lyricLines: [LyricLine] {
        guard let text = player.currentSong?.lyric, !text.isEmpty else { return [] }
        return LRCParser.parse(text)
    }

    private var currentLyricIndex: Int? {
        LRCParser.index(at: player.currentTime, in: lyricLines)
    }

    private var lyricsArea: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                if lyricLines.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "text.alignleft")
                            .font(.system(size: 30, weight: .light))
                            .foregroundStyle(Color.white.opacity(0.18))
                        if let error = player.errorMessage {
                            Text(error)
                                .font(.system(size: 12))
                                .foregroundStyle(Color.orange.opacity(0.85))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 24)
                        } else if player.isResolving {
                            Text("正在向音源要播放地址…")
                                .font(.system(size: 13))
                                .foregroundStyle(Color.white.opacity(0.45))
                        } else {
                            Text("这首歌还没有歌词")
                                .font(.system(size: 13))
                                .foregroundStyle(Color.white.opacity(0.35))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 120)
                } else {
                    VStack(spacing: 20) {
                        ForEach(Array(lyricLines.enumerated()), id: \.element.id) { index, line in
                            Text(line.text)
                                .font(.system(size: index == currentLyricIndex ? 19 : 15,
                                              weight: index == currentLyricIndex ? .semibold : .regular))
                                .foregroundStyle(index == currentLyricIndex
                                                 ? Color.white
                                                 : Color.white.opacity(0.38))
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                                .id(index)
                        }
                    }
                    .padding(.vertical, 150)
                    .padding(.horizontal, 26)
                }
            }
            .onChange(of: currentLyricIndex) { _, newValue in
                if let value = newValue {
                    withAnimation(.easeInOut(duration: 0.32)) {
                        proxy.scrollTo(value, anchor: .center)
                    }
                }
            }
        }
    }

    private var seekArea: some View {
        VStack(spacing: 6) {
            Slider(value: Binding(get: { player.currentTime },
                                  set: { player.seek(to: $0) }),
                   in: 0...max(player.duration, 1))
                .tint(Color.white.opacity(0.85))

            HStack {
                Text(timeString(player.currentTime))
                Spacer()
                Text(timeString(player.duration))
            }
            .font(.system(size: 11))
            .foregroundStyle(Color.white.opacity(0.4))
        }
        .padding(.horizontal, 26)
        .padding(.top, 4)
    }

    private var controls: some View {
        HStack(spacing: 34) {
            Button {
                player.isShuffle.toggle()
            } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(player.isShuffle ? Color.accentColor : Color.white.opacity(0.45))
            }
            .buttonStyle(.plain)

            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)

            Button {
                player.togglePlayPause()
            } label: {
                ZStack {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 66, height: 66)
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(.black)
                }
            }
            .buttonStyle(.plain)

            Button {
                player.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)

            Button {
                player.cycleRepeatMode()
            } label: {
                Image(systemName: player.repeatMode.icon)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(player.repeatMode == .off ? Color.white.opacity(0.45) : Color.accentColor)
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 14)
    }

    private var secondaryActions: some View {
        HStack(spacing: 52) {
            Button {
                guard let song = player.currentSong else { return }
                library.ensureSong(song)
                library.toggleLike(song.id)
            } label: {
                Image(systemName: isLiked ? "heart.fill" : "heart")
                    .font(.system(size: 19))
                    .foregroundStyle(isLiked
                                     ? Color(red: 1.0, green: 0.36, blue: 0.45)
                                     : Color.white.opacity(0.45))
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(.plain)

            Button {
                guard let song = player.currentSong else { return }
                library.ensureSong(song)
                DownloadManager.shared.enqueue(song)
            } label: {
                downloadIcon
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 16)
    }

    private var isLiked: Bool {
        guard let song = player.currentSong else { return false }
        return library.isLiked(song.id)
    }

    @ViewBuilder
    private var downloadIcon: some View {
        if let song = player.currentSong {
            if song.isDownloaded {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 19))
                    .foregroundStyle(Color.green.opacity(0.7))
            } else if let phase = downloads.phase(for: song.id), phase.isActive {
                ProgressView()
                    .scaleEffect(0.65)
                    .tint(.white)
            } else if let phase = downloads.phase(for: song.id), phase.isFailed {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 19))
                    .foregroundStyle(Color.orange.opacity(0.85))
            } else {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 19))
                    .foregroundStyle(Color.white.opacity(0.45))
            }
        }
    }

    private func timeString(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

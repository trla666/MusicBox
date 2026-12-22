import SwiftUI

/// 聆听统计：谁被听得最多、哪些歌听了多少遍
struct ListeningStatsView: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    private var playedSongs: [Song] {
        library.songs.filter { ($0.playCount ?? 0) > 0 }
    }

    private var totalPlays: Int {
        playedSongs.reduce(0) { $0 + ($1.playCount ?? 0) }
    }

    private var totalMinutes: Int {
        Int(playedSongs.reduce(0.0) { $0 + $1.duration * Double($1.playCount ?? 0) } / 60)
    }

    private var topSongs: [Song] {
        Array(playedSongs
            .sorted { ($0.playCount ?? 0) > ($1.playCount ?? 0) }
            .prefix(20))
    }

    private var topArtists: [(name: String, plays: Int)] {
        var bucket: [String: Int] = [:]
        for song in playedSongs {
            let name = song.artist.trimmingCharacters(in: .whitespaces).isEmpty ? "未知歌手" : song.artist
            bucket[name, default: 0] += (song.playCount ?? 0)
        }
        return bucket.sorted { $0.value > $1.value }
            .prefix(10)
            .map { (name: $0.key, plays: $0.value) }
    }

    private var maxPlays: Int {
        max(topSongs.first?.playCount ?? 1, 1)
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    summaryCard

                    if playedSongs.isEmpty {
                        emptyState
                    } else {
                        if !topArtists.isEmpty {
                            artistSection
                        }
                        songSection
                    }

                    Text("从 0.36.0 起开始累计，之前听过的不会补记。数据只存在这台手机上，不上传。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Trla.ink4)
                        .padding(.horizontal, 4)

                    Color.clear.frame(height: 14)
                }
                .padding(18)
            }
            .background(Trla.bg0.ignoresSafeArea())
            .navigationTitle("聆听统计")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var summaryCard: some View {
        HStack(spacing: 0) {
            statBlock(value: "\(totalPlays)", label: "总播放次数")
            divider
            statBlock(value: "\(playedSongs.count)", label: "听过的歌")
            divider
            statBlock(value: totalMinutes >= 60
                      ? String(format: "%.1f", Double(totalMinutes) / 60) + " 小时"
                      : "\(totalMinutes) 分钟",
                      label: "累计时长")
        }
        .padding(.vertical, 16)
        .background(Color.white.opacity(0.05),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.07), lineWidth: 0.6)
        )
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.08))
            .frame(width: 0.6, height: 26)
    }

    private func statBlock(value: String, label: String) -> some View {
        VStack(spacing: 5) {
            Text(value)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(Trla.ink4)
        }
        .frame(maxWidth: .infinity)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "chart.bar.xaxis")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(Trla.ink4)
            Text("还没有播放记录")
                .font(.system(size: 13))
                .foregroundStyle(Trla.ink3)
            Text("随便放几首歌，这里就会长出来")
                .font(.system(size: 11))
                .foregroundStyle(Trla.ink4)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 50)
    }

    private var artistSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("最常听的歌手")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 4)

            let top = topArtists.first?.plays ?? 1
            VStack(spacing: 9) {
                ForEach(topArtists, id: \.name) { item in
                    HStack(spacing: 10) {
                        Text(item.name)
                            .font(.system(size: 12))
                            .foregroundStyle(Trla.ink2)
                            .lineLimit(1)
                            .frame(width: 82, alignment: .leading)

                        GeometryReader { geo in
                            let ratio = max(Double(item.plays) / Double(max(top, 1)), 0.04)
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.06))
                                Capsule()
                                    .fill(LinearGradient(colors: [Trla.accent, Trla.accent2],
                                                         startPoint: .leading, endPoint: .trailing))
                                    .frame(width: geo.size.width * ratio)
                            }
                        }
                        .frame(height: 7)

                        Text("\(item.plays)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Trla.ink4)
                            .frame(width: 34, alignment: .trailing)
                    }
                }
            }
            .padding(13)
            .background(Color.white.opacity(0.04),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private var songSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("播放最多")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 4)

            VStack(spacing: 2) {
                ForEach(Array(topSongs.enumerated()), id: \.element.id) { index, song in
                    HStack(spacing: 10) {
                        Text("\(index + 1)")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(index < 3 ? Trla.accent : Trla.ink4)
                            .frame(width: 20, alignment: .leading)

                        CoverView(song: song, size: 36, corner: 8)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(song.title)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(song.artist)
                                .font(.system(size: 10.5))
                                .foregroundStyle(Trla.ink3)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 6)

                        GeometryReader { geo in
                            let ratio = max(Double(song.playCount ?? 0) / Double(maxPlays), 0.05)
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.05))
                                Capsule().fill(Trla.accent.opacity(0.55))
                                    .frame(width: geo.size.width * ratio)
                            }
                        }
                        .frame(width: 46, height: 5)

                        Text("\(song.playCount ?? 0)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Trla.ink4)
                            .frame(width: 26, alignment: .trailing)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                }
            }
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.04),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

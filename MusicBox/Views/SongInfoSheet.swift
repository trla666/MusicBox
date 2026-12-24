import SwiftUI
import UIKit

/// 单曲信息面板：把这首歌的身份、来源、落盘状态一次摊开，
/// 并给一个「复制诊断」——用户报问题时直接粘贴，不用再靠截图猜。
struct SongInfoSheet: View {
    let song: Song

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlayerEngine
    // 下载是在 DownloadManager 里排队跑的，跟着它刷新，
    // 不然点了「下载」胶囊一点变化都没有，还以为没点上
    @ObservedObject private var downloads = DownloadManager.shared

    @State private var copied = false
    @State private var showComments = false

    /// 库里最新的那一份。传进来的 `song` 是点开面板那一刻的快照，
    /// 下载完成的 localFile 写回歌库之后，快照不会变，
    /// 直接用快照会让面板一直显示「下载」——明明已经下好了
    private var liveSong: Song {
        library.songs.first { $0.id == song.id } ?? song
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    headerRow
                    actionsRow
                    infoCard
                    commentButton
                    copyButton
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            .background(
                Trla.backdrop
                    .ignoresSafeArea()
            )
            .navigationTitle("歌曲信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .preferredColorScheme(TrlaAppearance.storedScheme)
        .sheet(isPresented: $showComments) {
            CommentSheet(song: song)
                .swipeBackToDismiss()
        }
    }

    // MARK: 头部

    /// 看完信息常想顺手做点什么，三个最常用的动作直接摆出来，不用退回去长按
    private var actionsRow: some View {
        HStack(spacing: 9) {
            actionChip(title: library.isLiked(song.id) ? "已收藏" : "收藏",
                       icon: library.isLiked(song.id) ? "heart.fill" : "heart",
                       active: library.isLiked(song.id)) {
                library.ensureSong(song)
                library.toggleLike(song.id)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
            actionChip(title: downloadChip.title,
                       icon: downloadChip.icon,
                       active: downloadChip.active) {
                // 已下载 / 正在下都不重复入队，只有没下过或上次失败才真的排一次
                if liveSong.localFile == nil, downloads.phase(for: song.id)?.isActive != true {
                    DownloadManager.shared.enqueue(song)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
            }
            actionChip(title: "下一首插播",
                       icon: "text.line.first.and.arrowtriangle.forward",
                       active: false) {
                player.playNext(song)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        }
    }

    /// 下载胶囊的三态：没下 / 正在下（带百分比）/ 下完了 / 上次失败可重来。
    /// 只写「下载」两个字的话，点完之后界面一点变化都没有，看着像没点上
    private var downloadChip: (title: String, icon: String, active: Bool) {
        if liveSong.localFile != nil {
            return ("已下载", "checkmark.circle.fill", true)
        }
        guard let phase = downloads.phase(for: song.id) else {
            return ("下载", "arrow.down.circle", false)
        }
        switch phase {
        case .waiting, .resolving:
            return ("排队中", "hourglass", true)
        case .downloading(let progress):
            return ("下载中 \(Int(progress * 100))%", "arrow.down.circle", true)
        case .finished:
            return ("已下载", "checkmark.circle.fill", true)
        case .failed:
            return ("重试下载", "arrow.clockwise.circle", false)
        }
    }

    private func actionChip(title: String,
                            icon: String,
                            active: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundStyle(active ? Trla.accent : Trla.ink2)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Trla.w(active ? 0.10 : 0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(Trla.w(active ? 0.24 : 0.10), lineWidth: 0.7)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableRow(scale: 0.97, dim: 0.92))
    }

    private var headerRow: some View {
        HStack(spacing: 13) {
            CoverView(song: song, size: 66, corner: 14)
                .shadow(color: .black.opacity(0.4), radius: 10, y: 4)

            VStack(alignment: .leading, spacing: 4) {
                Text(song.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Trla.ink)
                    .lineLimit(2)
                Text(song.artist)
                    .font(.system(size: 12))
                    .foregroundStyle(Trla.ink3)
                    .lineLimit(1)
                if !song.album.isEmpty, song.album != "未知专辑" {
                    Text(song.album)
                        .font(.system(size: 11))
                        .foregroundStyle(Trla.ink4)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)
        }
    }

    // MARK: 字段表

    private var infoCard: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, item in
                HStack(alignment: .top, spacing: 12) {
                    Text(item.0)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Trla.ink4)
                        .frame(width: 74, alignment: .leading)
                    Text(item.1)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Trla.ink2)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)

                if index < rows.count - 1 {
                    Rectangle()
                        .fill(Trla.w(0.06))
                        .frame(height: 0.6)
                        .padding(.leading, 14)
                }
            }
        }
        .liquidGlass(radius: 18)
    }

    private var rows: [(String, String)] {
        var list: [(String, String)] = []

        list.append(("时长", durationText))
        list.append(("来源", song.source.isEmpty ? "-" : song.source))
        if let key = song.sourceKey, !key.isEmpty {
            list.append(("源标识", key))
        }
        if let mid = song.songmid, !mid.isEmpty {
            list.append(("源曲 ID", mid))
        }
        if let copyright = song.copyrightId, !copyright.isEmpty {
            list.append(("版权 ID", copyright))
        }

        if song.localFile != nil {
            list.append(("本地文件", "已落盘"))
        } else {
            list.append(("本地文件", "未下载（在线播放）"))
        }

        // 在线歌才谈心质：本地文件不经过音源，这里写「320K」只是偏好不是实况。
        // 写的是这一次真正会用的档位——蜂窝省流量开着时它就是 128k，别让人对着 320K 猜为什么不好听
        if song.localFile == nil {
            let used = player.effectiveQuality
            let prefer = player.preferredQuality
            list.append(("音质", used == prefer
                         ? "\(usedText(used))"
                         : "\(usedText(used))（偏好 \(usedText(prefer))，省流量压了）"))
        }

        if song.coverFile != nil || song.coverURL != nil {
            list.append(("封面", song.coverFile != nil ? "已缓存到本地" : "在线封面"))
        } else {
            list.append(("封面", "无"))
        }

        if let text = song.lyric, !text.isEmpty {
            list.append(("歌词", "\(LRCParser.cached(text).count) 行"))
        } else {
            list.append(("歌词", "无"))
        }

        list.append(("收藏", library.isLiked(song.id) ? "已收藏" : "未收藏"))
        list.append(("播放次数", "\(song.playCount ?? 0) 次"))

        if player.currentSong?.id == song.id {
            list.append(("当前播放", "是" + (player.resolvedVia.map { " · \($0)" } ?? "")))
        }

        return list
    }

    /// flac / 320k / 128k → 人话
    private func usedText(_ grade: String) -> String {
        switch grade {
        case "flac": return "无损"
        case "320k": return "320K"
        case "128k": return "128K"
        default: return grade
        }
    }

    private var durationText: String {
        guard song.duration > 0 else { return "未知" }
        let total = Int(song.duration.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    // MARK: 评论

    @ViewBuilder
    private var commentButton: some View {
        let supported = CommentService.neteaseID(for: song) != nil
        Button {
            showComments = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "bubble.left.and.bubble.right")
                    .font(.system(size: 12, weight: .semibold))
                Text(supported ? "看评论" : "看评论（仅网易云曲库）")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Trla.ink4)
            }
            .foregroundStyle(supported ? Trla.ink : Trla.ink4)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .liquidGlass(radius: 16)
        }
        .buttonStyle(PressableIcon())
    }

    // MARK: 复制诊断

    private var copyButton: some View {
        Button {
            UIPasteboard.general.string = diagnosticsText
            withAnimation(.easeOut(duration: 0.16)) { copied = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                withAnimation(.easeOut(duration: 0.2)) { copied = false }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: copied ? "checkmark.circle.fill" : "doc.on.doc")
                    .font(.system(size: 12, weight: .semibold))
                Text(copied ? "已复制，直接发我就行" : "复制诊断信息")
                    .font(.system(size: 12.5, weight: .semibold))
            }
            .foregroundStyle(copied ? Trla.accent2 : Trla.ink2)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 11)
            .background(Capsule().stroke(Trla.w(0.14), lineWidth: 0.8))
        }
        .buttonStyle(PressableRow(scale: 0.96, dim: 0.9))
        .padding(.top, 2)
    }

    private var diagnosticsText: String {
        var lines: [String] = []
        lines.append("【Trla 歌曲信息】")
        lines.append("版本 \(SongInfoSheet.appVersion)")
        lines.append("歌名 \(song.title)")
        lines.append("歌手 \(song.artist)")
        lines.append("专辑 \(song.album.isEmpty ? "-" : song.album)")
        for item in rows {
            lines.append("\(item.0) \(item.1)")
        }
        lines.append("内部 id \(song.id)")
        if let url = song.remoteURL {
            lines.append("远端地址 \(url.prefix(160))")
        }
        return lines.joined(separator: "\n")
    }

    static var appVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(version) (\(build))"
    }
}

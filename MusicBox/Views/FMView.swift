import SwiftUI
import UIKit

/// FM：一直推、一直播，不用挑歌。
///
/// 跟播放页只差两件事——
/// 1. 一颗 👍 和一颗 👎：赞只喂推荐权重（不进歌单、不影响「我喜欢」），
///    踩只排这一首、点完立刻跳下一首接着放；
/// 2. 没有队列、没有歌词，一屏一件事。
///
/// 图标沿用项目现有那套 SF Symbols + `Trla` 两态配色，不用 emoji。
struct FMView: View {
    /// 页面不在前台时别跑计时器：切到别的 tab 还每 0.4 秒重绘一次就是白耗电
    var isActive: Bool = true

    /// 显式给一个 init：下面全是 private 的 @State，编译器合成的 memberwise init
    /// 会跟着降成 private，RootView 在另一个文件里就 new 不出来
    init(isActive: Bool = true) {
        self.isActive = isActive
    }

    @ObservedObject private var player = PlayerEngine.shared
    @ObservedObject private var fm = FMStore.shared

    @State private var tick: Double = 0
    @State private var dragging: Double?
    @State private var engineLine = ""

    // 放进 @State：body 每次重算都新建一个 publisher 的话，
    // .onReceive 会跟着反复重订阅，白白换连接
    @State private var ticker = Timer.publish(every: 0.4, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            Trla.backdrop

            if let song = player.currentSong {
                playerLayout(song)
            } else {
                emptyState
            }
        }
        .onAppear {
            FMSimilarity.shared.prepare { refreshEngineLine() }
            refreshEngineLine()
            tick = player.currentTime
        }
        .onReceive(ticker) { _ in
            guard isActive, player.isPlaying else { return }
            tick = player.currentTime
        }
        .task(id: player.currentSong?.id) {
            tick = 0
            dragging = nil
        }
    }

    // MARK: - 有歌

    private func playerLayout(_ song: Song) -> some View {
        GeometryReader { geo in
            // 首帧 GeometryReader 可能还是 0，扣完边距就是负数，取个下限兜住
            let side = max(min(geo.size.width - 96, 296), 168)
            VStack(spacing: 0) {
                header

                if player.repeatMode != .radio {
                    takeoverBar
                        .padding(.horizontal, 22)
                        .padding(.top, 10)
                }

                Spacer(minLength: 14)

                CoverArt(song: song, size: side, corner: 28)
                    .overlay {
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .strokeBorder(Trla.w(0.10), lineWidth: 0.8)
                    }
                    .shadow(color: .black.opacity(0.34), radius: 26, y: 14)
                    .scaleEffect(player.isPlaying ? 1 : 0.965)
                    .animation(.spring(response: 0.42, dampingFraction: 0.78),
                               value: player.isPlaying)

                Spacer(minLength: 20)

                infoBlock(song)

                Spacer(minLength: 16)

                progressBlock
                    .padding(.horizontal, 26)

                Spacer(minLength: 14)

                controls
                    .padding(.horizontal, 24)

                footer
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, 4)
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text("FM")
                        .font(.system(size: 33, weight: .bold))
                        .foregroundStyle(Trla.ink)

                    if player.isRadioLoading {
                        ProgressView()
                            .controlSize(.small)
                            .tint(Trla.accent)
                    }

                    if fm.likedCount > 0 {
                        Text("赞 \(fm.likedCount)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Trla.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background {
                                Capsule().fill(Trla.accent.opacity(0.14))
                            }
                    }
                }

                Text("一直推，点了赞就更对味")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Trla.ink3)
            }

            Spacer()
        }
        .padding(.horizontal, 22)
        .padding(.top, 6)
    }

    /// 当前在放别的歌单时，不硬抢，给一条明确的「接管」入口
    private var takeoverBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "radio")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Trla.ink2)

            Text("现在放的是别的歌单")
                .font(.system(size: 12.5))
                .foregroundStyle(Trla.ink2)

            Spacer()

            Button {
                UISelectionFeedbackGenerator().selectionChanged()
                player.startFM()
            } label: {
                Text("开台")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Trla.bg0)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background { Capsule().fill(Trla.ink) }
            }
            .buttonStyle(PressableIcon(scale: 0.94))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .modifier(GlassPanel(radius: 14))
    }

    private func infoBlock(_ song: Song) -> some View {
        VStack(spacing: 7) {
            Text(song.title)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Trla.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.72)

            Text(song.artist.isEmpty ? "未知歌手" : song.artist)
                .font(.system(size: 14))
                .foregroundStyle(Trla.ink2)
                .lineLimit(1)
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity)
    }

    private var progressBlock: some View {
        GeometryReader { geo in
            let total = max(player.duration, 1)
            let current = dragging ?? tick
            let ratio = min(max(current / total, 0), 1)

            VStack(spacing: 6) {
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Trla.w(0.10))
                        .frame(height: 3)

                    Capsule()
                        .fill(Trla.ink.opacity(dragging == nil ? 0.82 : 1))
                        .frame(width: max(geo.size.width * ratio, dragging == nil ? 0 : 6),
                               height: dragging == nil ? 3 : 5)
                }
                .frame(height: 18)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let x = min(max(value.location.x / max(geo.size.width, 1), 0), 1)
                            dragging = x * total
                        }
                        .onEnded { _ in
                            if let target = dragging {
                                player.seek(to: target)
                            }
                            dragging = nil
                            tick = player.currentTime
                        }
                )

                HStack {
                    Text(timeText(current))
                    Spacer()
                    Text("-" + timeText(max(total - current, 0)))
                }
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Trla.ink4)
            }
        }
        .frame(height: 38)
    }

    private var controls: some View {
        HStack(spacing: 0) {
            feedbackButton(line: "hand.thumbsdown",
                           solid: "hand.thumbsdown.fill",
                           active: currentSong.map { fm.isDisliked($0.id) } ?? false,
                           tint: Trla.ink2) {
                player.fmDislikeCurrent()
            }

            Spacer(minLength: 0)

            transport(icon: "backward.fill") {
                player.previous()
            }

            Spacer(minLength: 0)

            playButton

            Spacer(minLength: 0)

            transport(icon: "forward.fill") {
                player.next()
            }

            Spacer(minLength: 0)

            feedbackButton(line: "hand.thumbsup",
                           solid: "hand.thumbsup.fill",
                           active: currentSong.map { fm.isLiked($0.id) } ?? false,
                           tint: Trla.accent) {
                player.fmLikeCurrent()
            }
        }
    }

    private var currentSong: Song? { player.currentSong }

    private var playButton: some View {
        Button {
            player.togglePlayPause()
        } label: {
            ZStack {
                Circle().fill(Trla.ink)

                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: player.isPlaying ? 24 : 26, weight: .semibold))
                    .foregroundStyle(Trla.bg0)
                    .offset(x: player.isPlaying ? 0 : 1.6)
            }
            .frame(width: 68, height: 68)
            .shadow(color: .black.opacity(0.30), radius: 14, y: 7)
        }
        .buttonStyle(PressableIcon(scale: 0.92))
    }

    private func transport(icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(Trla.ink2)
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableIcon())
    }

    /// 点赞 / 不喜欢。细线灰 → 实心 + 染色 + 一圈淡底 + 轻放大，
    /// 跟底栏那排圆钮是同一套语言，只是这里承担状态。
    private func feedbackButton(line: String,
                                solid: String,
                                active: Bool,
                                tint: Color,
                                action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: active ? solid : line)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(active ? tint : Trla.ink3)
                .frame(width: 46, height: 46)
                .background {
                    Circle().fill(active ? tint.opacity(0.16) : Color.clear)
                }
                .overlay {
                    Circle().strokeBorder(active ? tint.opacity(0.34) : Trla.w(0.10),
                                          lineWidth: 0.8)
                }
                .scaleEffect(active ? 1.06 : 1)
                .animation(.spring(response: 0.26, dampingFraction: 0.68), value: active)
        }
        .buttonStyle(PressableIcon(scale: 0.86))
    }

    private var footer: some View {
        VStack(spacing: 4) {
            if let message = player.radioMessage, !message.isEmpty {
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(Trla.accent)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            } else if !engineLine.isEmpty {
                Text(engineLine)
                    .font(.system(size: 11))
                    .foregroundStyle(Trla.ink4)
            } else {
                Text(" ")
                    .font(.system(size: 11))
            }
        }
        .frame(height: 36)
        .padding(.horizontal, 28)
        .padding(.top, 10)
    }

    // MARK: - 空态

    private var emptyState: some View {
        VStack(spacing: 0) {
            header

            Spacer()

            ZStack {
                Circle()
                    .fill(Trla.glassStrong)
                    .frame(width: 118, height: 118)
                    .overlay {
                        Circle().strokeBorder(Trla.w(0.10), lineWidth: 0.8)
                    }

                Image(systemName: "radio")
                    .font(.system(size: 42, weight: .light))
                    .foregroundStyle(Trla.accent)
            }

            Text("开个台，让它一直放")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(Trla.ink)
                .padding(.top, 22)

            Text("先听几首、点几个赞，之后它就知道\n该往哪个方向找了")
                .font(.system(size: 13))
                .foregroundStyle(Trla.ink3)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
                .padding(.top, 8)

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                player.startFM()
            } label: {
                Text("开始 FM")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Trla.bg0)
                    .padding(.horizontal, 30)
                    .padding(.vertical, 13)
                    .background { Capsule().fill(Trla.ink) }
            }
            .buttonStyle(PressableIcon(scale: 0.95))
            .padding(.top, 26)

            if !engineLine.isEmpty {
                Text(engineLine)
                    .font(.system(size: 11))
                    .foregroundStyle(Trla.ink4)
                    .padding(.top, 14)
            }

            Spacer()
            Spacer()
        }
    }

    // MARK: - 小工具

    private func refreshEngineLine() {
        let count = FMSimilarity.shared.songCount
        if count > 0 {
            engineLine = "同框索引 \(count) 首 · \(FMSimilarity.shared.playlistCount) 张歌单"
        } else {
            engineLine = ""
        }
    }

    private func timeText(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

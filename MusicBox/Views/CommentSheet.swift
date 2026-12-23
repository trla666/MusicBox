import SwiftUI

/// 歌曲评论：只读，走网易云公开评论接口，不登录也能看。
/// QQ / 酷我 / 酷狗没有公开评论接口，这里就直说不支持，不假装能查。
struct CommentSheet: View {
    let song: Song

    @Environment(\.dismiss) private var dismiss

    @State private var hot: [SongComment] = []
    @State private var latest: [SongComment] = []
    @State private var total = 0
    @State private var hasMore = false
    @State private var segment = 0          // 0 热门 / 1 最新
    @State private var loading = true
    @State private var loadingMore = false
    @State private var error: String?
    @State private var offset = 0
    @State private var asked = false
    /// 跨源换出来的网易云 id；nil 且 resolving 结束后才显示「不支持」
    @State private var resolvedID: String?
    @State private var resolvingID = true

    private var songID: String? { resolvedID }
    private var shown: [SongComment] { segment == 0 ? hot : latest }

    var body: some View {
        NavigationStack {
            ZStack {
                Trla.backdrop

                if resolvingID {
                    loadingCard
                } else if songID == nil {
                    unsupported
                } else {
                    content
                }
            }
            .navigationTitle("评论")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(Trla.ink2)
                }
            }
        }
        .preferredColorScheme(TrlaAppearance.storedScheme)
        .task {
            guard !asked else { return }
            asked = true
            // QQ / 酷我 / 酷狗的歌先换一个网易云 id 再查，换不到才说不支持
            CommentService.resolveNeteaseID(for: song) { id in
                resolvedID = id
                resolvingID = false
                guard id != nil else {
                    // 面板都说没对上号了，播放页那个气泡不该还亮着
                    CommentService.invalidate(song.id)
                    return
                }
                load(reset: true)
            }
        }
    }

    // MARK: 主体

    private var content: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                headCard

                if total > 0 {
                    segmentBar
                }

                if loading {
                    loadingCard
                } else if let error {
                    errorCard(error)
                } else if shown.isEmpty {
                    TrlaEmptyState(icon: "text.bubble",
                                   title: "这首歌还没有评论",
                                   hint: "去当第一个吧")
                        .padding(.top, 20)
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(shown) { comment in
                            row(comment)
                        }
                    }

                    if segment == 1, hasMore {
                        Button {
                            load(reset: false)
                        } label: {
                            HStack(spacing: 6) {
                                if loadingMore {
                                    ProgressView().scaleEffect(0.6).tint(.white)
                                }
                                Text(loadingMore ? "正在捞更多评论…" : "加载更多")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Trla.ink2)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .liquidGlass(radius: 16)
                        }
                        .buttonStyle(PressableRow(scale: 0.96, dim: 0.9))
                        .padding(.top, 4)
                    }
                }

                Color.clear.frame(height: 20)
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
        }
    }

    private var headCard: some View {
        HStack(spacing: 12) {
            CoverArt(song: song, size: 56, corner: 13)
                .shadow(color: .black.opacity(0.4), radius: 8, y: 3)

            VStack(alignment: .leading, spacing: 4) {
                Text(song.title)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(Trla.ink)
                    .lineLimit(1)
                Text(song.artist)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Trla.ink3)
                    .lineLimit(1)
                Text(total > 0 ? "共 \(CommentService.compactCount(total)) 条评论" : "评论来自网易云")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Trla.ink4)
            }

            Spacer(minLength: 0)
        }
        .padding(12)
        .liquidGlass(radius: 18)
    }

    private var segmentBar: some View {
        HStack(spacing: 8) {
            ForEach(["热门", "最新"], id: \.self) { title in
                let index = title == "热门" ? 0 : 1
                let selected = segment == index
                Button {
                    withAnimation(.easeOut(duration: 0.16)) { segment = index }
                } label: {
                    Text(title)
                        .font(.system(size: 12, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Trla.bg0 : Trla.w(0.7))
                        .padding(.horizontal, 15)
                        .padding(.vertical, 6)
                        .background {
                            if selected {
                                Capsule().fill(Trla.ink)
                            } else {
                                Capsule().stroke(Trla.w(0.16), lineWidth: 1)
                            }
                        }
                }
                .buttonStyle(PressableIcon(scale: 0.94, dim: 0.8))
            }
            Spacer(minLength: 0)
        }
    }

    private var loadingCard: some View {
        HStack(spacing: 8) {
            ProgressView().scaleEffect(0.7).tint(.white)
            Text("正在取评论…")
                .font(.system(size: 12))
                .foregroundStyle(Trla.ink3)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 40)
    }

    private func errorCard(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "bubble.left.and.exclamationmark.bubble.right")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(Trla.w(0.30))
            Text(ErrText.human(message))
                .font(.system(size: 12.5))
                .foregroundStyle(Trla.ink3)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            Button {
                load(reset: true)
            } label: {
                Text("重试")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Trla.bg0)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Trla.ink))
            }
            .buttonStyle(PressableRow(scale: 0.96, dim: 0.9))
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 40)
    }

    private var unsupported: some View {
        VStack(spacing: 14) {
            Image(systemName: "bubble.left.and.text.bubble.right")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(Trla.w(0.22))

            Text("这首歌在网易云没对上号")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Trla.ink2)

            Text("这首歌来自「\(song.source)」，那个平台没有公开评论接口。\n已经拿「\(song.title) / \(song.artist)」去网易云找过同名的，没找到——多半是独家的翻唱或者纯音乐。")
                .font(.system(size: 12))
                .foregroundStyle(Trla.ink4)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 34)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 行

    private func row(_ comment: SongComment) -> some View {
        HStack(alignment: .top, spacing: 10) {
            avatar(comment)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(comment.nick)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Trla.ink2)
                        .lineLimit(1)

                    if let location = comment.location, !location.isEmpty {
                        Text(location)
                            .font(.system(size: 9.5))
                            .foregroundStyle(Trla.ink4)
                            .lineLimit(1)
                    }

                    if comment.isHot {
                        Text("热门")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Trla.accent.opacity(0.92)))
                    }

                    Spacer(minLength: 0)
                }

                Text(comment.content)
                    .font(.system(size: 13))
                    .foregroundStyle(Trla.ink)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    Text(comment.timeText)
                        .font(.system(size: 10))
                        .foregroundStyle(Trla.ink4)

                    Spacer(minLength: 0)

                    HStack(spacing: 3) {
                        Image(systemName: "hand.thumbsup")
                        Text(CommentService.compactCount(comment.likedCount))
                    }
                    .font(.system(size: 10))
                    .foregroundStyle(Trla.ink4)
                }
            }
        }
        .padding(12)
        .liquidGlass(radius: 16)
    }

    @ViewBuilder
    private func avatar(_ comment: SongComment) -> some View {
        let fallback = Text(String(comment.nick.prefix(1)))
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Trla.ink2)

        if let address = comment.avatar, let url = URL(string: address) {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    ZStack {
                        Circle().fill(Trla.w(0.08))
                        fallback
                    }
                }
            }
            .frame(width: 34, height: 34)
            .clipShape(Circle())
        } else {
            ZStack {
                Circle().fill(Trla.w(0.08))
                fallback
            }
            .frame(width: 34, height: 34)
        }
    }

    // MARK: 取数

    private func load(reset: Bool) {
        guard let songID else { return }

        if reset {
            loading = true
            error = nil
            offset = 0

            // 5 分钟内看过的首页直接摆出来，别每次开关面板都重新拉一遍
            if let hit = CommentService.cachedFirstPage(songID: songID) {
                hot = hit.0
                latest = hit.1
                total = hit.2
                hasMore = hit.3
                offset = hit.1.count
                if hit.0.isEmpty { segment = 1 }
                loading = false
                return
            }
        } else {
            guard !loadingMore, hasMore else { return }
            loadingMore = true
        }

        CommentService.fetch(songID: songID, offset: offset) { totalValue, hotList, latestList, more, message in
            loading = false
            loadingMore = false

            if let message {
                error = message
                return
            }

            total = totalValue
            hasMore = more

            if reset {
                hot = hotList
                latest = latestList
                offset = latestList.count
                if hotList.isEmpty { segment = 1 }
            } else {
                latest.append(contentsOf: latestList)
                offset += latestList.count
            }
        }
    }
}

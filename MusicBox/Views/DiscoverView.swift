import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 发现页：歌单广场（含音源切换 / 标签选择 / 最热最新）+ 本地音乐
struct DiscoverView: View {
    // 不订阅 player：播放进度每 0.25 秒变一次，
    // 一既订阅就会把整个歌单广场（几十张玻璃卡片）每秒重建 4 次
    @EnvironmentObject private var library: LibraryStore
    @ObservedObject private var sourceEngine = SourceEngine.shared

    @State private var showImporter = false
    @State private var toast: String?

    @State private var square: [MusicSearchService.PlaylistSummary] = []
    @State private var category = "全部"
    @State private var sort = "hot"                 // hot / new
    @State private var sourceName = "网易云音乐"
    @State private var sourcePlatform: MusicSearchService.Platform? = SearchPageView.storedPlatform()
    @State private var isLoadingSquare = false
    @State private var squareError: String?
    @State private var isLoadingMoreSquare = false
    @State private var squareEnd = false
    @State private var hasLoaded = false
    @State private var newSongs: [Song] = []
    @State private var guessSongs: [Song] = []
    @State private var guessArtists: [String] = []
    @State private var isLoadingGuess = false
    @State private var recommend: [MusicSearchService.PlaylistSummary] = []
    @State private var toplists: [MusicSearchService.PlaylistSummary] = []
    /// 每日推荐大卡的封面
    /// 横滑大卡的封面按 URL 各存一份，否则滑到第二张会闪成第一张的图
    @State private var heroImages: [String: UIImage] = [:]

    @State private var showTags = false
    @State private var showHistory = false
    @State private var openedPlaylist: MusicSearchService.PlaylistSummary?

    /// 平台 → 菜单里显示的名字（跟 sourceOptions 里的写法必须一致）
    static func displayName(for platform: MusicSearchService.Platform) -> String {
        switch platform {
        case .netease: return "网易云音乐"
        case .qq: return "QQ音乐"
        case .kg: return "酷狗音乐"
        case .kuwo: return "酷我音乐"
        }
    }

    /// 音源菜单：能用的给点，不能用的灰掉并写清原因，不假装
    struct SourceOption: Identifiable {
        let name: String
        let platform: MusicSearchService.Platform?
        let hint: String
        var id: String { name }
        var isUsable: Bool { platform != nil }
    }

    private let sourceOptions: [SourceOption] = [        .init(name: "网易云音乐", platform: .netease, hint: "曲库全、带封面"),
        .init(name: "QQ音乐", platform: .qq, hint: "中文歌最全、能听无损"),
        .init(name: "酷狗音乐", platform: .kg, hint: "能搜，播放自动换网易云"),
        .init(name: "酷我音乐", platform: .kuwo, hint: "取地址最稳"),
        .init(name: "咪咕音乐", platform: nil, hint: "接口要 App 签名"),
        .init(name: "千千音乐", platform: nil, hint: "接口要签名，暂接不了"),
        .init(name: "Apple Music", platform: nil, hint: "需要 MusicKit 授权")
    ]

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                titleBar
                if !sourceEngine.isLoaded {
                    sourceGuideCard
                }
                dailyHero
                toplistSection
                newSongsSection
                squareSection
                Color.clear.frame(height: 8)
            }
            .padding(.top, 10)
        }
        .task {
            guard !hasLoaded else { return }
            hasLoaded = true
            // 平台是记住的，名字得跟着对上，不然 QQ 的记忆会让广场的 guard 空转
            sourceName = DiscoverView.displayName(for: sourcePlatform ?? .netease)
            loadSquare()
            loadNewSongs()
            loadRecommend()
            loadToplists()
        }
        .sheet(isPresented: $showImporter) {
            SystemFilePicker(types: [.audio], allowsMultiple: true) { urls in
                showImporter = false
                guard !urls.isEmpty else { return }
                handleImport(urls)
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showTags) {
            TagPickerSheet(category: $category) { chosen in
                showTags = false
                guard chosen != category else { return }
                category = chosen
                loadSquare()
            }
        }
        .sheet(isPresented: $showHistory) {
            RecentPlaySheet()
                .environmentObject(PlayerEngine.shared)
                .environmentObject(library)
        }
        .sheet(item: $openedPlaylist) { item in
            OnlinePlaylistView(playlistID: item.id, title: item.name, cover: item.cover)
                .environmentObject(PlayerEngine.shared)
                .environmentObject(library)
                .swipeBackToDismiss()
        }
        .trlaToast(toast, edge: .top)
    }

    // MARK: - 顶部

    /// 没导入音源脚本时给一条明确的活路，而不是让用户点歌后干等报错
    private var sourceGuideCard: some View {
        Button {
            NotificationCenter.default.post(name: .trlaOpenScripts, object: nil)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Trla.ink)
                    .frame(width: 38, height: 38)
                    .background(
                        LinearGradient(colors: [Trla.accent, Trla.accent2],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text("还没导入音源脚本")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Trla.ink)
                    Text("不导也能靠酷我兜底，导了才是完整曲库")
                        .font(.system(size: 11))
                        .foregroundStyle(Trla.ink3)
                        .lineLimit(2)
                }

                Spacer(minLength: 6)

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Trla.ink4)
            }
            .padding(12)
            .liquidGlass(radius: 18)
        }
        .buttonStyle(PressableIcon())
        .padding(.horizontal, 18)
    }

    private var titleBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("首页")
                    .font(.system(size: 33, weight: .bold))
                    .foregroundStyle(Trla.ink)

                Spacer()

                // 最近播放
                Button {
                    showHistory = true
                } label: {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(Trla.ink)
                        .frame(width: 36, height: 36)
                        .background(Trla.bg1, in: Circle())
                        .overlay(Circle().strokeBorder(Trla.w(0.10), lineWidth: 0.8))
                }
                .buttonStyle(PressableIcon())
            }

            Text("一天一换，先从今天这张听起")
                .font(.system(size: 11.5))
                .foregroundStyle(Trla.w(0.34))

            searchEntry
        }
        .padding(.horizontal, 18)
    }

    /// 首页顶部这颗只是「搜索动作」的入口，不是搜索页本身。
    /// 搜索不该是需要被导航到达的地点，点开就推一张全屏页。
    private var searchEntry: some View {
        Button {
            UISelectionFeedbackGenerator().selectionChanged()
            NotificationCenter.default.post(name: .trlaOpenSearch, object: nil)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Trla.w(0.38))

                Text("搜歌名、歌手、歌单")
                    .font(.system(size: 13.5))
                    .foregroundStyle(Trla.w(0.34))

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .liquidGlass(radius: 18)
        }
        .buttonStyle(PressableRow(scale: 0.99, dim: 0.9))
    }

    // MARK: - 每日推荐大卡（发现页主角）

    private struct HeroCard: Identifiable {
        let id: String
        let tag: String
        let item: MusicSearchService.PlaylistSummary
    }

    /// 大卡一平台可以横滑看几张：每日推荐 / 榜单 / 广场各取头一张，去重。
    /// 以前只给一张，进首页永远看到同一张封面，滑不动也就没得挑。
    /// 这里刻意不给不同平台的混排 —— 大卡点开是按当前平台解析 ID 的，
    /// 掺一张别的平台的歌单进去，点开就是一屏空。
    private var heroCards: [HeroCard] {
        var cards: [HeroCard] = []
        var seen = Set<String>()

        func add(_ item: MusicSearchService.PlaylistSummary?, _ tag: String) {
            guard let item, !item.id.isEmpty, !seen.contains(item.id) else { return }
            seen.insert(item.id)
            cards.append(HeroCard(id: item.id, tag: tag, item: item))
        }

        if sourcePlatform == .qq {
            add(square.first, "QQ 歌单广场")
            add(toplists.first, "QQ 巅峰榜")
        } else {
            add(recommend.first, "每日推荐")
            add(toplists.first, "榜单")
            add(square.first, "歌单广场")
        }
        return Array(cards.prefix(3))
    }

    @ViewBuilder
    private var dailyHero: some View {
        let cards = heroCards
        if !cards.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(cards) { card in
                        heroCard(card)
                            // 上下滚动时大卡轻微缩放淡出：首屏主角有呼吸感，不是一张死贴图
                            .scrollTransition(.interactive, axis: .vertical) { content, phase in
                                content
                                    .scaleEffect(phase.isIdentity ? 1 : 0.93)
                                    .opacity(phase.isIdentity ? 1 : 0.75)
                            }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .contentMargins(.horizontal, 18, for: .scrollContent)
        } else if isLoadingSquare || !hasLoaded {
            SkeletonPulse {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(Trla.w(0.06))
                    .frame(height: 380)
                    .padding(.horizontal, 18)
            }
        }
    }

    private func heroCard(_ card: HeroCard) -> some View {
        let item = card.item
        return Button {
            openedPlaylist = item
        } label: {
            ZStack(alignment: .bottomLeading) {
                heroCover(url: item.cover)
                    .frame(maxWidth: .infinity)
                    .frame(height: 380)
                    .clipped()

                LinearGradient(colors: [Color.black.opacity(0.06),
                                        Color.black.opacity(0.20),
                                        Color.black.opacity(0.82)],
                               startPoint: .top, endPoint: .bottom)

                VStack(alignment: .leading, spacing: 11) {
                    Text(card.tag)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.18), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.7))

                    Text(item.name)
                        .font(.system(size: 25, weight: .bold))
                        .foregroundStyle(Color.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .shadow(color: .black.opacity(0.35), radius: 8, y: 2)

                    HStack(spacing: 12) {
                        HStack(spacing: 6) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 10, weight: .bold))
                            Text("播放全部")
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        .foregroundStyle(Color.black.opacity(0.9))
                        .padding(.horizontal, 15)
                        .padding(.vertical, 9.5)
                        .background(Color.white, in: Capsule())

                        VStack(alignment: .leading, spacing: 2) {
                            Text(heroMeta(item))
                                .font(.system(size: 11))
                                .foregroundStyle(Color.white.opacity(0.74))
                            if !item.creator.isEmpty {
                                Text(item.creator)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(Color.white.opacity(0.5))
                                    .lineLimit(1)
                            }
                        }

                        Spacer(minLength: 0)
                    }
                }
                .padding(18)
            }
            .frame(height: 380)
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.8)
            )
        }
        // 这张大卡 380pt 高，缩太多像在晃，轻微压一下给个回执就够
        .buttonStyle(PressableRow(scale: 0.985, dim: 0.96))
        .containerRelativeFrame(.horizontal, count: 1, spacing: 12)
        .task(id: item.cover) { loadHeroCover(item.cover) }
    }

    private func heroCover(url: String) -> some View {
        ZStack {
            Trla.w(0.07)
            if let image = heroImages[url] {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: 46, weight: .light))
                    .foregroundStyle(Trla.w(0.16))
            }
        }
    }

    private func loadHeroCover(_ url: String) {
        guard !url.isEmpty, heroImages[url] == nil else { return }
        if let hit = CoverCache.shared.cached(url) {
            heroImages[url] = hit
            return
        }
        CoverCache.shared.load(url) { loaded in
            if let loaded { heroImages[url] = loaded }
        }
    }

    private func heroMeta(_ item: MusicSearchService.PlaylistSummary) -> String {
        var parts: [String] = []
        if item.trackCount > 0 { parts.append("\(item.trackCount) 首") }
        if item.playCount > 0 { parts.append(formatPlayCount(item.playCount)) }
        return parts.isEmpty ? "歌单" : parts.joined(separator: " · ")
    }

    private func formatPlayCount(_ value: Int) -> String {
        if value >= 100_000_000 {
            return String(format: "%.1f 亿播放", Double(value) / 100_000_000)
        }
        if value >= 10_000 {
            return String(format: "%.1f 万播放", Double(value) / 10_000)
        }
        return "\(value) 播放"
    }

    /// 歌单广场：标题 + 分类/排序 + 列表
    private var squareSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                SectionHeader(text: sourceName == "QQ音乐" ? "QQ 歌单广场" : "歌单广场")
                Spacer()
                Text(squareSubtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Trla.w(0.3))
            }
            .padding(.horizontal, 18)

            filterBar
            squareList
        }
    }

    private var squareSubtitle: String {
        if sourceName == "QQ音乐" {
            return sort == "hot" ? "3 万张 · 听的人最多" : "刚出的新歌单"
        }
        return sort == "hot" ? "\(category) · 最多人听" : "全站推荐 · 每天换一批"
    }

    /// 音源菜单（从顶部沉到筛选行，跟分类并排，顶部腾出空间）
    private var sourceMenu: some View {
        Menu {
            ForEach(sourceOptions) { option in
                if option.isUsable {
                    Button {
                        pick(option)
                    } label: {
                        if option.name == sourceName {
                            Label("\(option.name) · \(option.hint)", systemImage: "checkmark")
                        } else {
                            Text("\(option.name) · \(option.hint)")
                        }
                    }
                } else {
                    Text("\(option.name) · \(option.hint)")
                }
            }
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(Trla.accent)
                    .frame(width: 5, height: 5)
                Text(sourceName)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(Trla.ink3)
            }
            .foregroundStyle(Trla.ink)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(Trla.w(0.07), in: Capsule())
            .fixedSize()
        }
    }

    // MARK: - 筛选行

    private var filterBar: some View {
        HStack(spacing: 8) {
            // 推荐池是全站的，不分类：切到「推荐」时把这个胶囊收起来，
            // 否则用户点了「华语」发现列表没变，会以为坏了。
            // QQ 平台铺的是官方榜单，没有分类也没有排序，这两个都收起来
            if sort == "hot" && sourceName != "QQ音乐" {
                Button {
                    showTags = true
                } label: {
                    HStack(spacing: 5) {
                        Text(category)
                            .font(.system(size: 12.5, weight: .medium))
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(Trla.ink3)
                    }
                    .foregroundStyle(Trla.ink)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(Trla.w(0.07), in: Capsule())
                    .fixedSize()
                }
                .buttonStyle(PressableIcon(scale: 0.94, dim: 0.8))
                .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .leading)))
            }

            sourceMenu

            Spacer(minLength: 4)

            HStack(spacing: 16) {
                ForEach(SortOption.all) { option in
                    Button {
                        guard sort != option.key else { return }
                        withAnimation(.easeOut(duration: 0.18)) {
                            sort = option.key
                        }
                        loadSquare()
                    } label: {
                        Text(option.label)
                            .font(.system(size: 13, weight: sort == option.key ? .semibold : .regular))
                            .foregroundStyle(sort == option.key ? Trla.ink : Trla.w(0.4))
                    }
                    .buttonStyle(PressableRow(scale: 0.97, dim: 0.7))
                }
            }
        }
        .padding(.horizontal, 18)
    }

    // MARK: - 歌单列表

    @ViewBuilder
    private var squareList: some View {
        if let platform = sourcePlatform, !platform.hasPlaylistSquare {
            tipCard("「\(sourceName)」没有公开的歌单接口，歌单广场只在网易云可用。\n想听 \(sourceName) 的歌，去搜索页切到它搜。")
        } else if isLoadingSquare && square.isEmpty {
            // 骨架屏：卡片位置和加载完一样，不会"先转圈再跳出来"
            SkeletonPulse {
                LazyVStack(spacing: 10) {
                    ForEach(0..<5, id: \.self) { _ in
                        SkeletonPlaylistRow()
                    }
                }
                .padding(.horizontal, 18)
            }
            .padding(.top, 2)
        } else if let squareError, square.isEmpty {
            VStack(spacing: 12) {
                Text(squareError)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.orange.opacity(0.85))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 30)
                Button {
                    loadSquare()
                } label: {
                    Text("重试")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Trla.bg0)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 8)
                        .background(Trla.ink, in: Capsule())
                }
                .buttonStyle(PressableRow(scale: 0.96, dim: 0.9))
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 30)
        } else if square.isEmpty {
            tipCard("这个标签下暂时没取到歌单，换个标签试试。")
        } else {
            LazyVStack(spacing: 10) {
                ForEach(square) { item in
                    PlaylistRowCard(playlist: item)
                        .contentShape(Rectangle())
                        .onTapGesture { openedPlaylist = item }
                }

                // QQ 的广场有 3 万张，一次只拿 24 张，末尾给一个「再拿一批」
                if sourceName == "QQ音乐" {
                    if squareEnd {
                        moreRow("到底了 · 共 \(square.count) 张")
                    } else {
                        Button {
                            loadMoreSquare()
                        } label: {
                            moreRow(isLoadingMoreSquare ? "正在取…" : "再加载 24 张")
                        }
                        .buttonStyle(PressableRow(scale: 0.98, dim: 0.8))
                        .disabled(isLoadingMoreSquare)
                    }
                }
            }
            .padding(.horizontal, 18)
        }
    }

    private func moreRow(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(Trla.w(0.42))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Trla.w(0.045), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func loadMoreSquare() {
        guard sourceName == "QQ音乐", !isLoadingMoreSquare, !squareEnd else { return }
        isLoadingMoreSquare = true
        QQMusicService.shared.fetchSquare(sort: sort, limit: 24, sin: square.count) { [self] list, _ in
            isLoadingMoreSquare = false
            guard let list, !list.isEmpty else {
                squareEnd = true
                return
            }
            let existing = Set(square.map(\.id))
            let fresh = list.filter { !existing.contains($0.id) }
            square.append(contentsOf: fresh)
            if fresh.isEmpty { squareEnd = true }
        }
    }

    private func tipCard(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(Trla.w(0.45))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
            .padding(.horizontal, 20)
            .background(Trla.w(0.04),
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .padding(.horizontal, 18)
    }

    // MARK: - 新歌速递

    /// 排行榜（飙升榜 / 新歌榜 / 热歌榜…）
    @ViewBuilder
    private var toplistSection: some View {
        if (sourcePlatform == .netease || sourcePlatform == .qq), !toplists.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(text: sourcePlatform == .qq ? "QQ 巅峰榜" : "排行榜")
                    .padding(.leading, 20)
                    .padding(.trailing, 20)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(toplists) { item in
                            Button {
                                openedPlaylist = item
                            } label: {
                                VStack(alignment: .leading, spacing: 7) {
                                    RemoteCover(url: item.cover, size: 118, corner: 16)
                                    Text(item.name)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(Trla.ink)
                                        .lineLimit(2)
                                        .frame(width: 118, alignment: .leading)
                                }
                            }
                            .buttonStyle(PressableRow(scale: 0.97, dim: 0.7))
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 2)
                }
                .scrollClipDisabled()
            }
        }
    }

    private func loadRecommend() {
        MusicSearchService.shared.fetchRecommendPlaylists(limit: 12) { list, _ in
            if let list, !list.isEmpty { recommend = list }
        }
    }

    private func loadToplists() {
        if sourcePlatform == .qq {
            QQMusicService.shared.fetchToplists { [self] list, _ in
                if let list, !list.isEmpty { toplists = list }
            }
            return
        }
        MusicSearchService.shared.fetchToplists { list, _ in
            if let list, !list.isEmpty { toplists = list }
        }
    }

    // MARK: - 猜你喜欢

    @ViewBuilder
    private var guessSection: some View {
        if !guessSongs.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    SectionHeader(text: "猜你喜欢")
                    if !guessArtists.isEmpty {
                        Text("因为常听 \(guessArtists.joined(separator: "、"))")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Trla.ink4)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        loadGuess(force: true)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Trla.ink3)
                    }
                    .buttonStyle(PressableIcon())
                    .padding(.trailing, 20)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(guessSongs) { song in
                            Button {
                                PlayerEngine.shared.togglePlay(song, queue: guessSongs)
                            } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    CoverArt(song: song, size: 126, corner: 18)
                                        .overlay(alignment: .bottomTrailing) {
                                            Image(systemName: "sparkles")
                                                .font(.system(size: 9, weight: .bold))
                                                .foregroundStyle(Trla.w(0.85))
                                                .padding(5)
                                                .background(Circle().fill(Color.black.opacity(0.35)))
                                                .padding(6)
                                        }
                                    Text(song.title)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(Trla.ink)
                                        .lineLimit(1)
                                    Text(song.artist)
                                        .font(.system(size: 11))
                                        .foregroundStyle(Trla.ink3)
                                        .lineLimit(1)
                                }
                                .frame(width: 126, alignment: .leading)
                            }
                            .buttonStyle(PressableRow(scale: 0.97, dim: 0.7))
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 2)
                }
                .scrollClipDisabled()
            }
        }
    }

    /// 收藏权重 2、历史权重 1，取最爱听的几个歌手去在线源捞歌，
    /// 已经在库里的剔掉，保证看到的基本都是没听过的
    private func loadGuess(force: Bool = false) {
        guard !isLoadingGuess else { return }
        if !force && !guessSongs.isEmpty { return }

        var weight: [String: Int] = [:]
        for song in library.likedSongs where !song.artist.isEmpty {
            weight[song.artist, default: 0] += 2
        }
        for song in library.historySongs where !song.artist.isEmpty {
            weight[song.artist, default: 0] += 1
        }

        let artists = weight.sorted { $0.value > $1.value }.prefix(3).map(\.key)
        guard !artists.isEmpty else {
            guessSongs = []
            guessArtists = []
            return
        }

        isLoadingGuess = true
        guessArtists = Array(artists.prefix(2))
        let platform = sourcePlatform ?? .netease
        var pool: [Song] = []
        var remaining = artists.count

        // 三家回调可能落在不同线程，所有计数和赋值都收进主线程，避免竞态
        for artist in artists {
            MusicSearchService.shared.search(keyword: artist, limit: 10, offset: 0, platform: platform) { songs, _ in
                DispatchQueue.main.async {
                    pool.append(contentsOf: songs ?? [])
                    remaining -= 1
                    guard remaining == 0 else { return }

                    let known = Set(library.songs.map(\.id))
                    var seen = Set<String>()
                    let fresh = pool.filter { song in
                        !known.contains(song.id) && seen.insert(song.id).inserted
                    }
                    guessSongs = Array(fresh.prefix(12))
                    isLoadingGuess = false
                    Diagnostics.log("推荐", "按 \(artists.joined(separator: "/")) 捞出 \(guessSongs.count) 首")
                }
            }
        }
    }

    // MARK: - 新歌速递

    @ViewBuilder
    private var newSongsSection: some View {
        if !newSongs.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    SectionHeader(text: sourcePlatform == .qq ? "新歌榜" : "新歌速递")
                    Spacer()
                    Button {
                        loadNewSongs()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Trla.ink3)
                    }
                    .buttonStyle(PressableIcon())
                    .padding(.trailing, 20)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(newSongs) { song in
                            Button {
                                PlayerEngine.shared.togglePlay(song, queue: newSongs)
                            } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    CoverArt(song: song, size: 126, corner: 18)
                                    Text(song.title)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(Trla.ink)
                                        .lineLimit(1)
                                    Text(song.artist)
                                        .font(.system(size: 11))
                                        .foregroundStyle(Trla.ink3)
                                        .lineLimit(1)
                                }
                                .frame(width: 126, alignment: .leading)
                            }
                            .buttonStyle(PressableRow(scale: 0.97, dim: 0.7))
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 2)
                }
                .scrollClipDisabled()
            }
        }
    }

    private func loadNewSongs() {
        // QQ 平台：用官方「巅峰榜·新歌」(topid 27) 的头 12 首，别把网易云新歌混进来
        if sourcePlatform == .qq {
            QQMusicService.shared.fetchToplist(topicID: "27", songBegin: 0, count: 12) { [self] songs, _ in
                if let songs, !songs.isEmpty { newSongs = songs }
            }
            return
        }
        MusicSearchService.shared.fetchNewSongs(limit: 12) { songs, _ in
            if let songs, !songs.isEmpty {
                newSongs = songs
            }
        }
    }

    // MARK: - 我的音乐（本地）

    private var localSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionHeader(text: "我的音乐")
                Spacer()
                Button {
                    library.rescanFolder()
                    showToast("本地已有 \(library.songs.count) 首")
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Trla.w(0.6))
                        .frame(width: 28, height: 28)
                        .background(Trla.w(0.07), in: Circle())
                }
                .buttonStyle(PressableIcon())

                Text("\(library.songs.count) 首")
                    .font(.system(size: 12))
                    .foregroundStyle(Trla.w(0.35))
                    .padding(.trailing, 18)
            }

            if library.songs.isEmpty {
                emptyState
            } else {
                if !recentSongs.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(recentSongs) { song in
                                Button {
                                    playSong(song)
                                } label: {
                                    VStack(alignment: .leading, spacing: 8) {
                                        CoverView(song: song, size: 118, corner: 16)
                                        Text(song.title)
                                            .font(.system(size: 12.5, weight: .medium))
                                            .foregroundStyle(Trla.ink)
                                            .lineLimit(1)
                                            .frame(width: 118, alignment: .leading)
                                        Text(song.artist)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(Trla.w(0.4))
                                            .lineLimit(1)
                                            .frame(width: 118, alignment: .leading)
                                    }
                                }
                                .buttonStyle(PressableRow(scale: 0.97, dim: 0.7))
                            }
                        }
                        .padding(.horizontal, 18)
                    }
                }

                LazyVStack(spacing: 4) {
                    ForEach(library.songs) { song in
                        SongRowView(song: song,
                                    followPlayer: true,
                                    onTap: { playSong(song) })
                    }
                }
                .padding(.horizontal, 10)
            }
        }
    }

    private var emptyState: some View {
        TrlaEmptyState(
            icon: "square.and.arrow.down",
            title: "还没有本地歌曲",
            hint: "点下面按钮从「文件」选歌；\n也可以在「下载」页右上角导入",
            actionTitle: "导入歌曲",
            action: { showImporter = true }
        )
        .background(Trla.w(0.035),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 18)
    }

    private var recentSongs: [Song] {
        Array(library.songs.suffix(8).reversed())
    }

    // MARK: - 小组件

    

    // MARK: - 数据

    private func pick(_ option: SourceOption) {
        guard let platform = option.platform, platform != sourcePlatform else { return }
        sourcePlatform = platform
        sourceName = option.name
        SearchPageView.rememberPlatform(platform)
        category = "全部"
        square = []
        squareError = nil
        newSongs = []
        // 每日推荐只有网易云有；切到别家清掉，切回来再拉
        if platform == .netease {
            loadRecommend()
        } else {
            recommend = []
        }
        if platform.hasPlaylistSquare {
            loadSquare()
        }
        toplists = []
        loadToplists()
        loadNewSongs()
    }

    private func loadSquare() {
        guard sourceName == "网易云音乐" || sourceName == "QQ音乐" else { return }
        isLoadingSquare = true
        squareError = nil
        squareEnd = false
        isLoadingMoreSquare = false

        if sourceName == "QQ音乐" {
            // QQ 的歌单广场：3 万张公开歌单（实测最热 30758 张），按听的人多少排
            QQMusicService.shared.fetchSquare(sort: sort) { [self] list, error in
                isLoadingSquare = false
                if let list, !list.isEmpty {
                    square = list
                    squareError = nil
                } else {
                    square = []
                    squareError = error ?? "QQ 歌单广场没取到"
                }
            }
            return
        }

        MusicSearchService.shared.fetchPlaylistSquare(cat: category, order: sort) { list, error in
            isLoadingSquare = false
            if let list, !list.isEmpty {
                square = list
                squareError = nil
            } else {
                square = []
                squareError = error ?? "这个标签没取到歌单"
            }
        }
    }

    // MARK: - 行为

    private func playSong(_ song: Song) {
        PlayerEngine.shared.togglePlay(song, queue: library.songs)
    }

    private func handleImport(_ urls: [URL]) {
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
    }

    private func showToast(_ text: String) {
        withAnimation(.easeOut(duration: 0.15)) { toast = text }
        Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            withAnimation(.easeIn(duration: 0.2)) { toast = nil }
        }
    }
}

/// 歌单排序选项
struct SortOption: Identifiable {
    let key: String
    let label: String
    var id: String { key }

    static let all: [SortOption] = [
        SortOption(key: "hot", label: "最热"),
        // 以前叫「最新」：网易云那边这一档的接口已经关了（回 200 但列表为空），
        // 改成吃每天的推荐池，名字也跟着改成「推荐」，不挂一个点开是空的名头
        SortOption(key: "new", label: "推荐")
    ]
}

/// 歌单横版卡片：左封面 + 右标题/作者/曲目数/播放量
struct PlaylistRowCard: View {
    let playlist: MusicSearchService.PlaylistSummary

    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        HStack(spacing: 14) {
            RemoteCover(url: playlist.cover, size: 84, corner: 16)

            VStack(alignment: .leading, spacing: 7) {
                Text(playlist.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Trla.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if !playlist.creator.isEmpty {
                    Text(playlist.creator)
                        .font(.system(size: 12))
                        .foregroundStyle(Trla.w(0.52))
                        .lineLimit(1)
                }

                HStack(spacing: 14) {
                    if playlist.trackCount > 0 {
                        metaItem("music.note", "\(playlist.trackCount)")
                    }
                    if playlist.playCount > 0 {
                        metaItem("headphones", playCountText)
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(12)
        .liquidGlass(radius: 22)
        .overlay(alignment: .bottomTrailing) {
            // 收藏按钮：放在卡片右下角，跟文字不抢位置
            Button {
                let saved = library.toggleSavePlaylist(id: playlist.id,
                                                       name: playlist.name,
                                                       cover: playlist.cover,
                                                       creator: playlist.creator,
                                                       trackCount: playlist.trackCount)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                Diagnostics.ok("歌单收藏", "\(saved ? "收藏" : "取消")：\(playlist.name)")
            } label: {
                Image(systemName: library.isSavedPlaylist(playlist.id) ? "heart.fill" : "heart")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(library.isSavedPlaylist(playlist.id) ? Trla.accent : Trla.w(0.52))
                    .frame(width: 32, height: 32)
                    .background(Trla.w(0.08), in: Circle())
                    .overlay(Circle().strokeBorder(Trla.w(0.12), lineWidth: 0.7))
            }
            .buttonStyle(PressableIcon())
            .padding(12)
        }
    }

    private func metaItem(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 9.5))
            Text(text)
                .font(.system(size: 11))
        }
        .foregroundStyle(Trla.w(0.45))
    }

    private var playCountText: String {
        if playlist.playCount >= 100_000_000 {
            return String(format: "%.0f亿", Double(playlist.playCount) / 100_000_000)
        }
        if playlist.playCount >= 10_000 {
            return String(format: "%.0f万", Double(playlist.playCount) / 10_000)
        }
        return "\(playlist.playCount)"
    }
}

/// 标签选择弹层：默认 / 排行榜 + 热门标签 + 专区 + 主题
struct TagPickerSheet: View {
    @Binding var category: String
    var onPick: (String) -> Void

    @Environment(\.dismiss) private var dismiss

    private let hotTags = ["短视频", "经典", "情歌", "伤感", "怀旧", "古风", "网络", "轻音乐"]
    private let zones = ["经典老歌", "网红", "DJ", "轻音乐", "国风", "影视", "铃声", "动漫",
                         "新歌首发", "K歌", "小说", "佛乐", "儿童", "评书", "综艺", "古典", "Vlog音乐"]
    private let themes = ["短视频", "经典", "情歌", "BGM"]

    private let columns = [GridItem(.flexible(), spacing: 10),
                           GridItem(.flexible(), spacing: 10),
                           GridItem(.flexible(), spacing: 10),
                           GridItem(.flexible(), spacing: 10)]

    var body: some View {
        ZStack {
            // 标签选择是常开的弹层，写死近黑在浅色模式下就是一整块黑屏
            Trla.backdrop

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    HStack {
                        Text("标签选择")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(Trla.ink)
                        Spacer()
                        Button {
                            dismiss()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 24))
                                .foregroundStyle(Trla.w(0.28))
                        }
                        .buttonStyle(PressableIcon())
                    }

                    HStack(spacing: 10) {
                        capsule("默认", value: "全部")
                        capsule("排行榜", value: "排行榜")
                    }

                    group("热门标签", tags: hotTags)
                    group("专区", tags: zones)
                    group("主题", tags: themes)

                    Color.clear.frame(height: 24)
                }
                .padding(.horizontal, 20)
                .padding(.top, 22)
            }
        }
        .swipeBackToDismiss()
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private func capsule(_ title: String, value: String) -> some View {
        let selected = category == value
        return Button {
            onPick(value)
        } label: {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(selected ? Trla.ink : Trla.w(0.7))
                .padding(.horizontal, 18)
                .padding(.vertical, 9)
                .background {
                    if selected {
                        Capsule().fill(Trla.w(0.18))
                    } else {
                        Capsule().fill(Trla.w(0.08))
                    }
                }
        }
        .buttonStyle(PressableIcon(scale: 0.94, dim: 0.8))
    }

    private func group(_ title: String, tags: [String]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Trla.w(0.5))

            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(tags, id: \.self) { tag in
                    let selected = category == tag
                    Button {
                        onPick(tag)
                    } label: {
                        Text(tag)
                            .font(.system(size: 12.5))
                            .foregroundStyle(selected ? Trla.bg0 : Trla.w(0.8))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background {
                                if selected {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(Trla.ink)
                                } else {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(Trla.w(0.07))
                                }
                            }
                    }
                    .buttonStyle(PressableIcon(scale: 0.94, dim: 0.8))
                }
            }
        }
    }
}

/// 最近播放
struct RecentPlaySheet: View {
    @EnvironmentObject private var player: PlayerEngine
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            // 以前写死近黑，浅色模式下这是一整块黑屏；跟主题走才对
            Trla.backdrop

            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("最近播放")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(Trla.ink)
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 24))
                            .foregroundStyle(Trla.w(0.28))
                    }
                    .buttonStyle(PressableIcon())
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)

                if library.historySongs.isEmpty {
                    TrlaEmptyState(icon: "clock.arrow.circlepath",
                                   title: "还没有播放记录",
                                   hint: "听过的歌会自动留在这里")
                        .padding(.top, 22)
                } else {
                    ScrollView(showsIndicators: false) {
                        LazyVStack(spacing: 4) {
                            ForEach(library.historySongs) { song in
                                SongRowView(song: song,
                                            isCurrent: player.currentSong?.id == song.id,
                                            isPlaying: player.isPlaying && player.currentSong?.id == song.id,
                                            onTap: {
                                                player.togglePlay(song, queue: library.historySongs)
                                            })
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.bottom, 20)
                    }
                }
            }
        }
        .swipeBackToDismiss()
        .presentationDetents([.large])
    }
}

/// 歌曲行
struct SongRowView: View {
    let song: Song
    var isCurrent: Bool = false
    var isPlaying: Bool = false
    /// 在某个歌单详情里时传进来，菜单才会出现"从歌单移除"
    var removalPlaylistID: String? = nil
    /// 多选模式：左侧出现勾选圈，点击由外层切换选中
    var isSelecting: Bool = false
    var isSelected: Bool = false
    /// 行自己跟随播放器判断高亮。
    /// 这样外层列表不用订阅 player，播放进度只刷新可见的几行，不再刷整页
    var followPlayer: Bool = false
    /// 行点击。传进来之后由行自己处理，外层不要再包 Button
    /// （包着 Button 的话，行里的 ⋯ 菜单会被外层吞掉点不到）
    var onTap: (() -> Void)? = nil
    /// 右侧常驻的 ⋯：功能不用再靠"猜长按"
    var showsMenu: Bool = true

    @EnvironmentObject private var library: LibraryStore
    /// 只订阅「哪首在播 / 在不在播」，不订阅播放器本身：
    /// 播放进度每 0.25 秒刷新一次，订阅了整个播放器，列表所有可见行都会跟着重算
    @ObservedObject private var nowPlaying = NowPlayingState.shared
    @State private var showAddToPlaylist = false
    @State private var showInfo = false
    @State private var showComments = false
    @State private var confirmDelete = false

    private var currentFlag: Bool {
        followPlayer ? (nowPlaying.currentSongID == song.id) : isCurrent
    }

    private var playingFlag: Bool {
        followPlayer ? (nowPlaying.isPlaying && nowPlaying.currentSongID == song.id) : isPlaying
    }

    var body: some View {
        HStack(spacing: 12) {
            if isSelecting {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(isSelected ? Trla.accent : Trla.w(0.22))
            }

            CoverView(song: song, size: 50, corner: 11)
                .overlay {
                    if currentFlag {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(Trla.accent.opacity(0.55), lineWidth: 1)
                    }
                }

            VStack(alignment: .leading, spacing: 3) {
                Text(song.title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(currentFlag ? Trla.accent : Trla.ink)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(song.artist)
                        .font(.system(size: 12))
                        .foregroundStyle(Trla.w(0.52))
                        .lineLimit(1)
                    if song.localFile == nil {
                        Text(song.source)
                            .font(.system(size: 9))
                            .foregroundStyle(Trla.w(0.36))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Trla.w(0.07), in: Capsule())
                    }
                }
            }

            Spacer(minLength: 8)

            if playingFlag {
                playingBars
            } else {
                Text(durationText)
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(Trla.w(0.36))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background {
            if currentFlag {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Trla.accent.opacity(0.22), Trla.accent.opacity(0.05)],
                            startPoint: .leading, endPoint: .trailing
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .strokeBorder(Trla.accent.opacity(0.28), lineWidth: 0.8)
                    )
            }
        }
        .contextMenu {
            Button {
                playNow()
            } label: {
                Label("播放", systemImage: "play.fill")
            }

            Button {
                PlayerEngine.shared.insertNext(song)
            } label: {
                Label("下一首播放", systemImage: "text.line.first.and.arrowtriangle.forward")
            }

            Button {
                library.ensureSong(song)
                library.toggleLike(song.id)
            } label: {
                Label(library.isLiked(song.id) ? "取消收藏" : "收藏",
                      systemImage: library.isLiked(song.id) ? "heart.slash" : "heart")
            }

            Button {
                showAddToPlaylist = true
            } label: {
                Label("加到歌单", systemImage: "text.badge.plus")
            }

            if song.localFile == nil {
                Button {
                    library.ensureSong(song)
                    DownloadManager.shared.enqueue(song)
                } label: {
                    Label("下载到本地", systemImage: "arrow.down.circle")
                }
            }

            if let playlistID = removalPlaylistID {
                Divider()
                Button(role: .destructive) {
                    library.removeSong(song.id, fromPlaylist: playlistID)
                } label: {
                    Label("从歌单移除", systemImage: "minus.circle")
                }
            }

            // 有本地文件的才给「删除歌曲」：删掉音频文件、从歌库摘掉、顺手从队列里拿走
            if song.localFile != nil {
                Divider()
                Button(role: .destructive) {
                    confirmDelete = true
                } label: {
                    Label("删除歌曲", systemImage: "trash")
                }
            }

            Divider()
            Button {
                showComments = true
            } label: {
                Label("看评论", systemImage: "bubble.left.and.bubble.right")
            }
            Button {
                showInfo = true
            } label: {
                Label("歌曲信息 / 复制诊断", systemImage: "info.circle")
            }
        }
        .sheet(isPresented: $showAddToPlaylist) {
            AddToPlaylistSheet(song: song)
                .environmentObject(library)
                .swipeBackToDismiss()
        }
        .sheet(isPresented: $showInfo) {
            SongInfoSheet(song: song)
                .environmentObject(library)
                .environmentObject(PlayerEngine.shared)
                .swipeBackToDismiss()
        }
        .sheet(isPresented: $showComments) {
            CommentSheet(song: song)
                .swipeBackToDismiss()
        }
        .confirmationDialog("删除《\(song.title)》？",
                            isPresented: $confirmDelete,
                            titleVisibility: .visible) {
            Button("删除歌曲", role: .destructive) { performDelete() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("本地音频文件会被删掉，同时从收藏、歌单和队列里移除。")
        }
        // 只有传了 onTap 才接管轻点：这样列表不用再拿 Button 把整行包起来
        // （外层一包 Button，行里的长按菜单就被吞了，只有正在播的那行还能弹）
        .modifier(TapIfPresent(action: onTap))
    }

    /// 删歌要一处做完：库、文件、队列、下载记录，漏一处下首就会去点一个不存在的地址
    private func performDelete() {
        let ids: Set<String> = [song.id]
        library.deleteDownloads(ids)
        DownloadManager.shared.forget(ids)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    /// 点"播放"时不要破坏当前队列：歌本来在队列里就原地播，否则单曲开一个新队列
    private func playNow() {
        if PlayerEngine.shared.queue.contains(where: { $0.id == song.id }) {
            PlayerEngine.shared.togglePlay(song)
        } else {
            PlayerEngine.shared.togglePlay(song, queue: [song])
        }
    }

    /// 正在播放的那行：三根跟着时间跳动的小柱，比静态波形图有生命感
    private var playingBars: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 12.0, paused: !playingFlag)) { context in
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<3, id: \.self) { index in
                    bar(index: index, time: context.date.timeIntervalSinceReferenceDate)
                }
            }
            .frame(width: 13, height: 14, alignment: .bottom)
        }
    }

    private func bar(index: Int, time: TimeInterval) -> some View {
        let phase = time * (2.6 + Double(index) * 0.75) + Double(index) * 1.9
        let height = 4.0 + (sin(phase) * 0.5 + 0.5) * 9.0
        return Capsule()
            .fill(Trla.accent)
            .frame(width: 2.5, height: height)
    }

    private var durationText: String {
        guard song.duration > 0 else { return "--:--" }
        let total = Int(song.duration)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// 传了点击回调才接管轻点，没传就一点不改。
///
/// 存在的原因：列表以前靠外面套一个 `Button` 处理点击，可 `Button` 会把长按吃掉——
/// 结果只有「正在播」那行能弹出菜单，别的行长按毫无反应。改成行自己处理轻点后，
/// 长按菜单就回到每一行都能用了。
private struct TapIfPresent: ViewModifier {
    let action: (() -> Void)?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let action {
            content
                .contentShape(Rectangle())
                .onTapGesture(perform: action)
        } else {
            content
        }
    }
}

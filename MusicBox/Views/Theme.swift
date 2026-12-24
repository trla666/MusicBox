import SwiftUI
import UIKit
import CoreImage
import ImageIO

// MARK: - 设计令牌

enum Trla {

    // MARK: 深浅两套灰阶

    /// 同一个灰在深浅两种外观下的值。深色沿用原来的配色，浅色是按白底重新配过的
    static func shade(_ dark: Double, _ light: Double) -> Color {
        Color(uiColor: UIColor { traits in
            UIColor(white: traits.userInterfaceStyle == .dark ? dark : light, alpha: 1)
        })
    }

    /// 旧写法 `Color.white.opacity(x)` 的等价物：深色是提亮的白，浅色换成压暗的墨。
    /// 白底上的灰衰减更快，所以浅色的透明度单独给，默认乘 1.45
    static func w(_ darkAlpha: Double, _ lightAlpha: Double? = nil) -> Color {
        let light = lightAlpha ?? min(1, darkAlpha * 1.45)
        return Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(white: 1, alpha: darkAlpha)
                : UIColor(white: 0.03, alpha: light)
        })
    }

    // 底色：深色比纯黑稍暖一点，浅色是略微偏暖的白
    static let bg0 = shade(0.043, 0.965)
    static let bg1 = shade(0.075, 0.925)

    static let ink = w(1.0, 0.94)
    static let ink2 = w(0.62, 0.58)
    static let ink3 = w(0.38, 0.42)
    /// 四级文字：只用于真正的边角信息（计数、来源标注）。
    /// 原来是 0.16，在深色底上基本看不见，统一提到 0.24
    static let ink4 = w(0.24, 0.30)

    static let glass = w(0.055, 0.05)
    static let glassStrong = w(0.10, 0.07)
    static let hairline = w(0.07, 0.075)

    /// 页面顶部渐隐遮罩的底色：深色压黑、浅色提白。
    /// 深色里那层「内容滚到状态栏下面变暗」的黑渐变，浅色下必须换成白的，
    /// 否则浅色页面顶上永远横着一条黑带
    static let scrim = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(white: 0, alpha: 1)
            : UIColor(white: 1, alpha: 1)
    })

    static let accent = Color(red: 1.0, green: 0.42, blue: 0.52)
    static let accent2 = Color(red: 0.52, green: 0.62, blue: 1.0)
    /// 删除这类不可撤销操作
    static let danger = Color(red: 0.90, green: 0.26, blue: 0.32)

    static let r18: CGFloat = 18
    static let r24: CGFloat = 24

    static var backdrop: some View { TrlaBackdrop() }
}

/// 页面底色：深色两块深灰压到近黑，浅色从暖白过渡到浅灰，
/// 切换外观时只换这一层，上层所有卡片/文字自动跟着变
struct TrlaBackdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if scheme == .dark {
                LinearGradient(colors: [Trla.bg1, Trla.bg0, Color.black.opacity(0.98)],
                               startPoint: .top, endPoint: .bottom)
            } else {
                LinearGradient(colors: [Color(white: 0.988), Color(white: 0.955), Color(white: 0.928)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .ignoresSafeArea()
    }
}

// MARK: - 外观

/// 深色 / 浅色 / 跟随系统。默认深色，跟以前的观感一致
enum TrlaAppearance: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var icon: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    /// nil 就是交回系统，iOS 自己按日间/夜间切
    var scheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    static let defaultsKey = "trla.appearance"

    /// sheet / 全屏页是独立呈现，拿不到 App 层的 preferredColorScheme，得自己读一次
    static var stored: TrlaAppearance {
        TrlaAppearance(rawValue: UserDefaults.standard.string(forKey: defaultsKey) ?? "") ?? .dark
    }

    static var storedScheme: ColorScheme? { stored.scheme }
}

// MARK: - 液态玻璃

/// 液态玻璃观感：多层折射 + 环形边缘高光 + 顶部厚度掠光 + 柔性投影。
/// 不依赖 iOS 26 的 glassEffect（那需要 Xcode 26 SDK，云端 runner 不一定有），
/// 纯 SwiftUI 绘制，任何系统都能编译，观感对齐 Liquid Glass。
struct GlassPanel: ViewModifier {
    var radius: CGFloat = Trla.r24
    var stroke: Bool = true
    var tint: Color? = nil
    /// 只有「浮在页面上不动」的元素才开实时毛玻璃（tab 栏 / 迷你条 / 播放控制面板）。
    /// 列表和卡片一律走轻量档：Material 在 ScrollView 里每帧重新采样背景，
    /// 滚动时就会一亮一暗地闪，这是发现页闪烁的主因。
    var frosted: Bool = false

    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let dark = scheme == .dark

        content
            .background {
                ZStack {
                    if frosted {
                        shape.fill(.ultraThinMaterial)
                        shape.fill(dark
                                   ? Color(red: 0.055, green: 0.055, blue: 0.072).opacity(0.30)
                                   : Color.white.opacity(0.40))
                    } else {
                        // 轻量档：完全不透明实色。半透明就要跟身后内容合成，
                        // 而身后是滚动中的图片，每帧都得重算 -> 看起来就是一亮一暗地闪
                        // 浅色下它就是一张干净的白色卡片
                        shape.fill(dark
                                   ? Color(red: 0.082, green: 0.079, blue: 0.100)
                                   : Color(white: 0.998))
                    }

                    // 折射体：上亮下暗，模拟玻璃厚度。白卡上看不出这层，浅色直接不画
                    if dark {
                        shape.fill(
                            LinearGradient(
                                stops: [
                                    .init(color: Color.white.opacity(0.16), location: 0.00),
                                    .init(color: Color.white.opacity(0.050), location: 0.42),
                                    .init(color: Color.white.opacity(0.020), location: 1.00)
                                ],
                                startPoint: .top, endPoint: .bottom
                            )
                        )
                    }

                    if let tint {
                        shape.fill(tint.opacity(dark ? 0.13 : 0.10))
                    }

                    // 左上镜面高光：只给固定元素。径向渐变在滚动列表里要每帧重算
                    if frosted && dark {
                        shape.fill(
                            RadialGradient(
                                colors: [Color.white.opacity(0.20), Color.white.opacity(0.0)],
                                center: UnitPoint(x: 0.16, y: -0.05),
                                startRadius: 0,
                                endRadius: radius * 2.6
                            )
                        )
                    }
                }
            }
            .overlay {
                if stroke {
                    if frosted && dark {
                        // 只有固定元素才用环形高光（角度渐变每帧重算）
                        shape.strokeBorder(
                            AngularGradient(
                                stops: [
                                    .init(color: Color.white.opacity(0.40), location: 0.00),
                                    .init(color: Color.white.opacity(0.055), location: 0.16),
                                    .init(color: Color.white.opacity(0.16), location: 0.36),
                                    .init(color: Color.white.opacity(0.028), location: 0.60),
                                    .init(color: Color.white.opacity(0.26), location: 0.82),
                                    .init(color: Color.white.opacity(0.40), location: 1.00)
                                ],
                                center: .center
                            ),
                            lineWidth: 1
                        )
                    } else {
                        // 浅色下没有白高光可借，靠「顶亮底暗」的一条边做出玻璃厚度
                        shape.strokeBorder(
                            LinearGradient(
                                colors: dark
                                    ? [Color.white.opacity(0.085), Color.white.opacity(0.03)]
                                    : [Color.white.opacity(0.92), Color.black.opacity(0.05)],
                                startPoint: .top, endPoint: .bottom
                            ),
                            lineWidth: 0.9
                        )
                    }
                }
            }
            .overlay(alignment: .top) {
                // 顶部厚度掠光：以前用 plusLighter 混合，会强制离屏合成、跟着滚动一起闪，改成普通白渐变
                if dark {
                    Capsule()
                        .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0), Color.white.opacity(0.34), Color.white.opacity(0)],
                            startPoint: .leading, endPoint: .trailing
                        )
                    )
                    .frame(height: 1)
                    .padding(.horizontal, radius * 0.9)
                    .padding(.top, 0.5)
                    .allowsHitTesting(false)
                }
            }
            .clipShape(shape)
            // 轻量档不做投影：它本来就是实色矩形，
            // compositingGroup + shadow 会让滚动时每帧重新光栅化，
            // 那才是「改了玻璃还在闪」的真凶
            .modifier(GlassShadow(frosted: frosted))
    }
}

/// 只有毛玻璃档（tab 栏 / 迷你条 / 控制面板这类不动的元素）才投影
private struct GlassShadow: ViewModifier {
    let frosted: Bool

    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        if frosted {
            content
                .compositingGroup()
                // 双层投影：近处一道紧的定边，远处一道散的托起来，才有"浮在页面上"的层次
                .shadow(color: Color.black.opacity(scheme == .dark ? 0.42 : 0.10),
                        radius: 20, x: 0, y: 10)
                .shadow(color: Color.black.opacity(scheme == .dark ? 0.30 : 0.06),
                        radius: 4, x: 0, y: 1.5)
        } else {
            content
        }
    }
}

extension View {
    /// 悬浮固定元素用（tab 栏 / 迷你条 / 播放控制面板）：真毛玻璃
    func glassPanel(radius: CGFloat = Trla.r24, stroke: Bool = true) -> some View {
        modifier(GlassPanel(radius: radius, stroke: stroke, tint: nil, frosted: true))
    }

    /// 列表与卡片用：轻量玻璃，滚动不闪。真要毛玻璃就显式传 frosted: true
    func liquidGlass(radius: CGFloat = Trla.r24, tint: Color? = nil, frosted: Bool = false) -> some View {
        modifier(GlassPanel(radius: radius, stroke: true, tint: tint, frosted: frosted))
    }
}

// MARK: - 封面缓存（列表滚动不再反复解码）

/// 封面双缓存：内存 LRU + 磁盘 URLSession 缓存 + 后台降采样。
/// 之前 CoverArt 每次 body 都 `Data(contentsOf:)` + `UIImage(data:)`，
/// 一屏 30 行滚起来就是 30 次主线程同步解码，掉帧都出在这。
/// 现在：命中内存直接给；没命中就去后台线程读盘 + 缩到显示尺寸，再回主线程。
final class CoverCache {
    static let shared = CoverCache()

    private let memory = NSCache<NSString, UIImage>()
    private let session: URLSession
    private static let decodeQueue = DispatchQueue(label: "trla.cover.decode",
                                                   qos: .userInitiated,
                                                   attributes: .concurrent)

    /// 远程封面的磁盘缓存。设置页「缓存管理」直接管这一块：
    /// 容量可改、可清空，和本地数据（Music / Covers）分得清清楚楚。
    /// 容量初值从 UserDefaults 读，之后随时可以 applyDiskLimit 改。
    static let diskCache: URLCache = {
        let cap = CacheStore.capBytes
        return URLCache(memoryCapacity: 32 * 1024 * 1024,
                        diskCapacity: cap,
                        diskPath: "trla_cover")
    }()

    /// 磁盘缓存当前占用（字节）
    var diskUsage: Int { Self.diskCache.currentDiskUsage }

    /// 磁盘缓存容量上限（字节）
    var diskCapacity: Int { Self.diskCache.diskCapacity }

    /// 改上限：URLCache 的 diskCapacity 运行时可改，超出的旧数据由系统自然淘汰
    func applyDiskLimit(_ bytes: Int) {
        Self.diskCache.diskCapacity = max(bytes, 8 * 1024 * 1024)
    }

    /// 清空磁盘缓存（网络封面）
    func clearDisk() {
        Self.diskCache.removeAllCachedResponses()
    }

    private init() {
        memory.countLimit = 320
        memory.totalCostLimit = 80 * 1024 * 1024

        let config = URLSessionConfiguration.default
        config.urlCache = Self.diskCache
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.timeoutIntervalForRequest = 12
        session = URLSession(configuration: config)
    }

    /// 本地封面文件（DownloadManager 落盘的）——同步版，只给弹层这类一次性场景用
    func image(forFile file: String, tier: String = "") -> UIImage? {
        let key = "f:\(file)\(tier)" as NSString
        if let hit = memory.object(forKey: key) { return hit }

        let url = AppPaths.coverDir.appendingPathComponent(file)
        guard let data = try? Data(contentsOf: url), let image = UIImage(data: data) else { return nil }
        memory.setObject(image, forKey: key, cost: cost(of: image))
        return image
    }

    /// 本地封面异步读 + 降采样
    func loadFile(_ file: String, pixel: CGFloat, tier: String = "", completion: @escaping (UIImage?) -> Void) {
        let key = "f:\(file)\(tier)" as NSString
        if let hit = memory.object(forKey: key) {
            completion(hit)
            return
        }
        let url = AppPaths.coverDir.appendingPathComponent(file)
        Self.decodeQueue.async {
            guard let data = try? Data(contentsOf: url),
                  let image = self.downsample(data, pixel: pixel) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            self.memory.setObject(image, forKey: key, cost: self.cost(of: image))
            DispatchQueue.main.async { completion(image) }
        }
    }

    /// 远程封面的缓存键：列表（缩略图）和大图分两档，正好跟 `tier` 一一对应
    private func remoteKey(_ address: String, tier: String) -> NSString {
        "u:\(address)\(tier)\(tier.isEmpty ? "@s" : "@f")" as NSString
    }

    /// 已在内存里的远程封面（同步命中，用于首帧不留白）
    func cached(_ address: String, tier: String = "") -> UIImage? {
        if let hit = memory.object(forKey: remoteKey(address, tier: tier)) { return hit }
        // 加尺寸参数之前存的老键，兜一下，升级后首帧不至于白一下
        return memory.object(forKey: "u:\(address)\(tier)" as NSString)
    }

    /// 列表里的封面只值一张缩略图，别按原图整张拉。
    ///
    /// 网易云图床支持 `?param=边长y边长`，1000×1000 的原图一张一两百 KB，
    /// 列表滚一屏就是好几 MB。播放页那档（`tier` 非空）保留原图，
    /// 不为了省几百 KB 把封面糊掉。
    private func remoteURL(_ address: String, tier: String) -> URL? {
        guard let url = URL(string: address) else { return nil }
        guard tier.isEmpty else { return url }
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = comps.host, host.contains("music.126.net") else { return url }
        var items = comps.queryItems ?? []
        // 已经带了自己的缩放参数就别插手，免得两套参数打架
        guard !items.contains(where: { $0.name == "param" || $0.name == "thumbnail" }) else { return url }
        items.append(URLQueryItem(name: "param", value: "300y300"))
        comps.queryItems = items
        return comps.url ?? url
    }

    /// 拉取远程封面，下完降采样再进内存缓存
    func load(_ address: String, pixel: CGFloat = 320, tier: String = "", completion: @escaping (UIImage?) -> Void) {
        let key = remoteKey(address, tier: tier)
        if let hit = memory.object(forKey: key) {
            completion(hit)
            return
        }
        guard let url = remoteURL(address, tier: tier) else {
            completion(nil)
            return
        }

        var request = URLRequest(url: url)
        request.setValue("image/*", forHTTPHeaderField: "Accept")

        session.dataTask(with: request) { [weak self] data, _, _ in
            guard let self, let data, let image = self.downsample(data, pixel: pixel) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            self.memory.setObject(image, forKey: key, cost: self.cost(of: image))
            DispatchQueue.main.async { completion(image) }
        }.resume()
    }

    /// 缩到显示尺寸再解码，内存和滚动帧率都省
    private func downsample(_ data: Data, pixel: CGFloat) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(pixel, 48)
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return UIImage(data: data)
        }
        return UIImage(cgImage: cg)
    }

    private func cost(of image: UIImage) -> Int {
        Int(image.size.width * image.scale * image.size.height * image.scale * 4)
    }

    /// 清空内存缓存（设置页「清理封面缓存」调用）
    func clearMemory() {
        memory.removeAllObjects()
    }
}

// MARK: - 封面（本地优先，其次远程，最后占位）

struct CoverArt: View {
    let song: Song
    var size: CGFloat = 54
    var corner: CGFloat = 12

    @State private var local: UIImage?
    @State private var remote: UIImage?

    var body: some View {
        ZStack {
            if let image = local ?? remote {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        // 换歌时先把上一张清掉：cacheKey 一变这张图要重新加载，
        // 不清的话新封面到之前会一直挂着上一首的图（没封面的歌尤其明显，
        // 看着就像封面错版）
        .task(id: cacheKey) {
            local = nil
            remote = nil
            await load()
        }
    }

    /// 大图独档：播放页要高清，列表要省内存，别互相污染
    private var tier: String { size >= 200 ? "|lg" : "" }

    private var cacheKey: String {
        "\(song.id)|\(song.coverFile ?? "")|\(song.coverURL ?? "")"
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0.04)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "music.note")
                .font(.system(size: max(size * 0.3, 9), weight: .light))
                .foregroundStyle(Color.white.opacity(0.28))
        }
    }

    private func load() async {
        let pixel = size * 3
        // 大图（播放页 >200pt）单独一档缓存，避免复用到列表里的小缩略图

        // 1. 本地落盘的封面优先
        if let file = song.coverFile {
            if let hit = CoverCache.shared.image(forFile: file, tier: tier) {
                local = hit
                return
            }
            let image = await withCheckedContinuation { (cont: CheckedContinuation<UIImage?, Never>) in
                CoverCache.shared.loadFile(file, pixel: pixel, tier: tier) { cont.resume(returning: $0) }
            }
            if let image {
                local = image
                return
            }
        }

        // 2. 远程封面
        guard let address = song.coverURL, !address.isEmpty else { return }
        if let hit = CoverCache.shared.cached(address, tier: tier) {
            remote = hit
            return
        }
        let image = await withCheckedContinuation { (cont: CheckedContinuation<UIImage?, Never>) in
            CoverCache.shared.load(address, pixel: pixel, tier: tier) { cont.resume(returning: $0) }
        }
        if let image { remote = image }
    }
}

/// 兼容旧调用名的封面组件（DiscoverView / LibraryPages 在用）
struct CoverView: View {
    let song: Song
    var size: CGFloat = 54
    var corner: CGFloat = 12

    var body: some View {
        CoverArt(song: song, size: size, corner: corner)
    }
}

// MARK: - 音乐可视化（宇宙之海 / 银河绽放）

enum VisualizerTheme: String, CaseIterable, Identifiable {
    case cosmicOcean = "宇宙之海"
    case galaxyBloom = "银河绽放"
    case coverMatch = "跟着封面"

    var id: String { rawValue }

    var palette: [Color] {
        switch self {
        case .cosmicOcean:
            // 冷到底：亮蓝 / 靛 / 青 / 深钢蓝，不带一点粉，跟银河拉开
            return [Color(red: 0.05, green: 0.52, blue: 0.98),
                    Color(red: 0.22, green: 0.16, blue: 0.88),
                    Color(red: 0.10, green: 0.78, blue: 0.86),
                    Color(red: 0.16, green: 0.32, blue: 0.72)]
        case .galaxyBloom:
            // 暖到底：金 / 玫红 / 紫 / 暖白，像正在爆开的星云
            return [Color(red: 1.00, green: 0.70, blue: 0.30),
                    Color(red: 0.98, green: 0.26, blue: 0.44),
                    Color(red: 0.60, green: 0.30, blue: 1.00),
                    Color(red: 1.00, green: 0.88, blue: 0.64)]
        case .coverMatch:
            // 真实配色由 PaletteExtractor 从封面算出后覆盖，这里只是没取到封面时的兜底
            return [Color(red: 1.00, green: 0.42, blue: 0.52),
                    Color(red: 0.52, green: 0.62, blue: 1.00),
                    Color(red: 0.62, green: 0.30, blue: 0.86),
                    Color(red: 0.92, green: 0.55, blue: 0.70)]
        }
    }

    /// 最底下的那层底色，决定整屏的"基调"：深海 / 紫夜 / 纯黑
    var baseGradient: [Color] {
        switch self {
        case .cosmicOcean:
            return [Color(red: 0.015, green: 0.055, blue: 0.16),
                    Color(red: 0.008, green: 0.016, blue: 0.05)]
        case .galaxyBloom:
            return [Color(red: 0.115, green: 0.038, blue: 0.135),
                    Color(red: 0.018, green: 0.010, blue: 0.048)]
        case .coverMatch:
            return [Color(red: 0.030, green: 0.028, blue: 0.036),
                    Color(red: 0.006, green: 0.006, blue: 0.008)]
        }
    }

    /// 视觉化层的浓度：宇宙之海、银河绽放自己就是主角；跟着封面要让封面说话
    var visualizerOpacity: Double {
        switch self {
        case .cosmicOcean: return 0.94
        case .galaxyBloom: return 0.88
        case .coverMatch: return 0.60
        }
    }

    /// 封面大模糊层的浓度：跟着封面时它才是色调来源，另外两档只是垫一点底
    var coverWash: Double {
        switch self {
        case .cosmicOcean: return 0.08
        case .galaxyBloom: return 0.14
        case .coverMatch: return 0.50
        }
    }

    /// 上下压暗的强度，保证歌词和白字永远压得住
    var veilTop: Double {
        switch self {
        case .cosmicOcean: return 0.40
        case .galaxyBloom: return 0.28
        case .coverMatch: return 0.30
        }
    }

    var veilBottom: Double {
        switch self {
        case .cosmicOcean: return 0.74
        case .galaxyBloom: return 0.66
        case .coverMatch: return 0.62
        }
    }

    var blobCount: Int {
        switch self {
        case .cosmicOcean: return 5
        case .galaxyBloom: return 8
        case .coverMatch: return 6
        }
    }

    var dotCount: Int {
        switch self {
        case .cosmicOcean: return 40
        case .galaxyBloom: return 80
        case .coverMatch: return 48
        }
    }

    var blurRadius: Double {
        switch self {
        case .cosmicOcean: return 16
        case .galaxyBloom: return 12
        case .coverMatch: return 18
        }
    }
}

/// 纯 Canvas 实现：漂移的色斑 + 上升粒子，跟随播放状态脉动。
struct OceanVisualizer: View {
    var theme: VisualizerTheme = .cosmicOcean
    /// 外部算好的色板（跟着封面时用），为 nil 就用主题自带的
    var paletteOverride: [Color]? = nil
    var isAnimating: Bool = true
    /// 0...1，用来让画面跟着歌走（用播放进度驱动，避免假）
    var energy: Double = 0.5

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 退到后台就停：已经在放歌的时候，后台还在 20fps 重绘这一屏只会白耗电
    @Environment(\.scenePhase) private var scenePhase

    /// 色斑是缓慢漂移，20fps 肉眼看不出差别，GPU 省一半；
    /// 系统开了「减弱动态效果」就降到 4fps，观感趋近静止。
    private var interval: Double {
        reduceMotion ? 1.0 / 4.0 : 1.0 / 20.0
    }

    private var active: Bool {
        isAnimating && scenePhase == .active
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: interval, paused: !active)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                draw(in: &ctx, size: size, time: t)
            }
        }
        .blur(radius: reduceMotion ? 10 : theme.blurRadius)
        .opacity(1.0)
        .allowsHitTesting(false)
    }

    private func draw(in ctx: inout GraphicsContext, size: CGSize, time: Double) {
        let palette = paletteOverride ?? theme.palette
        let radius = max(size.width, size.height)

        // 漂移色斑：数量和时间倍率都吃主题，银河绽放多三颗、更急一点，才有"在爆"的感觉
        for index in 0..<theme.blobCount {
            let phase = time * (0.13 + Double(index) * 0.031) + Double(index) * 1.7
            let cx = size.width * (0.5 + 0.42 * cos(phase * 1.07 + Double(index)))
            let cy = size.height * (0.5 + 0.40 * sin(phase * 0.83 + Double(index) * 1.3))
            let rad = radius * (0.20 + 0.10 * sin(phase * 0.6 + Double(index)))
            let color = palette[index % palette.count]

            let rect = CGRect(x: cx - rad, y: cy - rad, width: rad * 2, height: rad * 2)
            let shading = Gradient(colors: [
                color.opacity(0.42 + 0.22 * energy),
                color.opacity(0.10),
                color.opacity(0)
            ])
            ctx.fill(
                Path(ellipseIn: rect),
                with: .radialGradient(shading,
                                      center: CGPoint(x: cx, y: cy),
                                      startRadius: 0,
                                      endRadius: rad)
            )
        }

        // 上升粒子
        let count = theme.dotCount
        for index in 0..<count {
            let seed = Double(index) * 12.9898
            let baseX = abs(sin(seed)) * Double(size.width)
            let speed = 0.05 + abs(cos(seed * 1.7)) * 0.16
            let progress = (time * speed + abs(sin(seed * 0.7))).truncatingRemainder(dividingBy: 1)
            let y = size.height * (1.05 - progress * 1.1)
            let x = baseX + sin(time * 0.7 + seed) * 18
            let dotSize = 1.2 + abs(sin(seed * 2.3)) * 2.6
            let alpha = (0.55 - progress * 0.5) * (0.5 + energy * 0.7)
            if alpha <= 0.02 { continue }
            let color = palette[index % palette.count].opacity(alpha)
            ctx.fill(
                Path(ellipseIn: CGRect(x: x - dotSize / 2, y: y - dotSize / 2,
                                       width: dotSize, height: dotSize)),
                with: .color(color)
            )
        }
    }
}

// MARK: - 细进度条（可拖）

struct SeekBar: View {
    var progress: Double          // 0...1
    var onSeek: (Double) -> Void
    var height: CGFloat = 4
    @State private var dragging = false
    @State private var draft: Double = 0

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let value = dragging ? draft : min(max(progress, 0), 1)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Trla.w(0.14))
                    .frame(height: height)
                Capsule()
                    .fill(LinearGradient(colors: [Trla.accent, Trla.accent2],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(width * value, 0), height: height)
                Circle()
                    .fill(Trla.ink)
                    .frame(width: dragging ? 13 : 9, height: dragging ? 13 : 9)
                    .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
                    .offset(x: max(width * value - (dragging ? 6.5 : 4.5), 0))
                    .animation(.snappy(duration: 0.15), value: dragging)
            }
            .frame(height: 20)
            .contentShape(Rectangle())
            // 0.25 秒一次的 tick 本来是一格一格跳，补一条线性动画把它连成连续的
            .animation(dragging ? nil : .linear(duration: 0.26), value: progress)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        dragging = true
                        draft = min(max(gesture.location.x / max(width, 1), 0), 1)
                    }
                    .onEnded { gesture in
                        let target = min(max(gesture.location.x / max(width, 1), 0), 1)
                        dragging = false
                        onSeek(target)
                    }
            )
        }
        .frame(height: 20)
    }
}

// MARK: - 区块标题

/// 全站统一的区块标题：品牌色竖条 + 17pt 粗体 + 左右留白 18。
/// 之前发现页、收藏页、搜索页各写了一份，字号和缩进还各不相同；
/// 现在只有一个定义，样式改一处全站跟着变。
struct SectionHeader: View {
    let text: String

    var body: some View {
        HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 1.6, style: .continuous)
                .fill(LinearGradient(colors: [Trla.accent, Trla.accent2],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: 3, height: 14)

            Text(text)
                .font(.system(size: 17, weight: .bold))
                // 原来写死 .white：浅色模式下全站的区块标题白字压白底，等于隐形
                .foregroundStyle(Trla.ink)
                .lineLimit(1)
        }
        .padding(.horizontal, 18)
    }
}

// MARK: - 骨架占位

/// 加载中的骨架容器：外层整体做一次明暗呼吸（只跑一个动画），
/// 内部全是静态块。比满屏转圈体面得多，也几乎不耗电。
struct SkeletonPulse<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dim = false

    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .opacity(dim ? 0.62 : 1)
            .animation(reduceMotion ? nil
                       : .easeInOut(duration: 1.1).repeatForever(autoreverses: true),
                       value: dim)
            .onAppear { dim = true }
            .allowsHitTesting(false)
    }
}

struct SkeletonBlock: View {
    var width: CGFloat? = nil
    var height: CGFloat
    var corner: CGFloat = 8

    var body: some View {
        RoundedRectangle(cornerRadius: corner, style: .continuous)
            .fill(Color.white.opacity(0.075))
            .frame(width: width, height: height)
    }
}

/// 歌单横卡的骨架，尺寸跟 `PlaylistRowCard` 对齐，加载完成不会跳版
struct SkeletonPlaylistRow: View {
    var body: some View {
        HStack(spacing: 14) {
            SkeletonBlock(width: 84, height: 84, corner: 16)

            VStack(alignment: .leading, spacing: 9) {
                SkeletonBlock(height: 13, corner: 5)
                    .frame(maxWidth: 200, alignment: .leading)
                SkeletonBlock(height: 10, corner: 4)
                    .frame(maxWidth: 120, alignment: .leading)
                SkeletonBlock(height: 9, corner: 4)
                    .frame(maxWidth: 150, alignment: .leading)
            }

            Spacer(minLength: 0)
        }
        .padding(12)
        .liquidGlass(radius: 22)
    }
}

/// 歌曲行的骨架，跟 `SongRowView` 的高度对齐
struct SkeletonSongRow: View {
    var body: some View {
        HStack(spacing: 12) {
            SkeletonBlock(width: 48, height: 48, corner: 12)
            VStack(alignment: .leading, spacing: 8) {
                SkeletonBlock(height: 12, corner: 5)
                    .frame(maxWidth: 170, alignment: .leading)
                SkeletonBlock(height: 9, corner: 4)
                    .frame(maxWidth: 110, alignment: .leading)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }
}

// MARK: - 按压手感

/// 统一按压反馈：轻微回弹 + 压暗。
/// 裸 `.buttonStyle(.plain)` 点下去毫无反馈，行和卡片显得"死"；
/// 用这个替换，手感立刻接近系统 App。
struct PressableRow: ButtonStyle {
    var scale: CGFloat = 0.985
    var dim: Double = 0.86

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? dim : 1)
            .animation(.spring(response: 0.26, dampingFraction: 0.86),
                       value: configuration.isPressed)
    }
}

// MARK: - 图标按钮的回执

/// 纯图标按钮（关闭 / 返回 / 播放控制那类）的按下回执。
/// `.plain` 会把系统自带的按下效果吃掉，点下去纹丝不动，看着就像按钮坏了；
/// 这里比整行按钮压得明显一些：缩一点、暗一档，手指立刻知道点到了
struct PressableIcon: ButtonStyle {
    var scale: CGFloat = 0.90
    var dim: Double = 0.72

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? dim : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.72),
                       value: configuration.isPressed)
    }
}

// MARK: - 圆形图标按钮

struct CircleIconButton: View {
    var icon: String
    var size: CGFloat = 42
    /// 以前默认写死白 0.85：哪天把它用在浅色页面上，图标会直接隐形
    var tint: Color = Trla.ink
    var filled: Bool = false
    /// 压在会动的背景上时传 true：底色换成不透明，否则圆钮会跟着背景一起明暗
    var opaque: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if filled {
                    Circle().fill(Trla.ink)
                } else if opaque {
                    Circle().fill(Trla.bg1)
                        .overlay(Circle().strokeBorder(Trla.w(0.14), lineWidth: 0.8))
                } else {
                    Circle().fill(Trla.w(0.08))
                        .overlay(Circle().strokeBorder(Trla.w(0.10), lineWidth: 0.8))
                }
                Image(systemName: icon)
                    .font(.system(size: size * 0.38, weight: .semibold))
                    .foregroundStyle(filled ? Trla.bg0 : tint)
            }
            .frame(width: size, height: size)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 小节标题

// MARK: - 封面主色

/// 取封面平均色，再把饱和度/亮度提上来、错开色相凑成一组色斑。
/// 平均色直接拿来用通常发灰，所以这里必须"提纯"，否则暗封面上完全看不出效果。
final class PaletteExtractor {
    static let shared = PaletteExtractor()

    private let context = CIContext(options: [.workingColorSpace: NSNull()])
    private let cache = NSCache<NSString, PaletteBox>()

    private final class PaletteBox {
        let colors: [Color]
        init(_ colors: [Color]) { self.colors = colors }
    }

    func palette(key: String, image: UIImage?) -> [Color]? {
        if let hit = cache.object(forKey: key as NSString) { return hit.colors }
        guard let image, let average = averageColor(of: image) else { return nil }
        let colors = spread(from: average)
        cache.setObject(PaletteBox(colors), forKey: key as NSString)
        return colors
    }

    private func averageColor(of image: UIImage) -> UIColor? {
        guard let cg = image.cgImage else { return nil }
        let input = CIImage(cgImage: cg)
        guard let filter = CIFilter(name: "CIAreaAverage") else { return nil }
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(CIVector(cgRect: input.extent), forKey: kCIInputExtentKey)
        guard let output = filter.outputImage else { return nil }

        var rgba = [UInt8](repeating: 0, count: 4)
        context.render(output,
                       toBitmap: &rgba,
                       rowBytes: 4,
                       bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBA8,
                       colorSpace: nil)
        return UIColor(red: CGFloat(rgba[0]) / 255,
                       green: CGFloat(rgba[1]) / 255,
                       blue: CGFloat(rgba[2]) / 255,
                       alpha: 1)
    }

    private func spread(from color: UIColor) -> [Color] {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getHue(&h, saturation: &s, brightness: &b, alpha: &a)

        let sat = min(max(s * 1.35, 0.42), 0.92)
        let bri = min(max(b * 1.10, 0.50), 0.95)

        return [0.0, 0.10, -0.10, 0.20].enumerated().map { index, delta in
            let hue = ((h + CGFloat(delta)) + 1).truncatingRemainder(dividingBy: 1)
            let dim = index == 0 ? 1.0 : 0.86
            return Color(hue: Double(hue),
                         saturation: Double(sat),
                         brightness: Double(min(bri * dim, 0.98)))
        }
    }
}

// MARK: - 轻提示

/// 全站统一的轻提示（toast）。
/// 以前发现页、加到歌单、搜索页、诊断页各写一份，底色和圆角都差一点点；
/// 现在只留这一处，改观感只改这里。
private struct TrlaToastModifier: ViewModifier {
    let message: String?
    let edge: VerticalEdge

    func body(content: Content) -> some View {
        content
            .overlay(alignment: edge == .top ? .top : .bottom) {
                if let message {
                    Text(message)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 9)
                        .background(Color(red: 0.09, green: 0.087, blue: 0.108).opacity(0.95),
                                    in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 0.7))
                        .shadow(color: .black.opacity(0.28), radius: 10, y: 4)
                        .padding(edge == .top ? .top : .bottom, edge == .top ? 6 : 22)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                }
            }
            .animation(.spring(response: 0.30, dampingFraction: 0.86), value: message)
    }
}

extension View {
    func trlaToast(_ message: String?, edge: VerticalEdge = .bottom) -> some View {
        modifier(TrlaToastModifier(message: message, edge: edge))
    }
}

// MARK: - 大弹窗右滑关闭

/// 大尺寸底部弹窗（`.sheet` + `.presentationDetents([.large])`）里，列表滚到中间时
/// 想关掉只能先把内容拉回顶部再下拉——手上没那根「返回」，观感就是关不掉。
///
/// 系统那套右滑返回只活在导航栈里，sheet 没有，所以这儿自己补一个：
/// 任意位置右滑过阈值就关，动画仍由 sheet 自己**向下**收回
/// （从下面弹出来的就收回下面，不是横着滑出屏幕）。
///
/// 用 simultaneousGesture 而不是 highPriorityGesture：竖着滚列表时两个手势并存，
/// 只有横向位移占优才接，滚动一点都不受影响。
///
/// **两个坑（0.86.4 修的）**：
/// 1. 原来跟手改 `offset(y:)`，可 sheet 自己本来就带下拉手势，两套位移叠在一起抢同一个位置，
///    一拖就抖。现在完全不跟手位移，只判「过没过阈值」，收回动画交给系统。
/// 2. 原来每帧重判 `abs(w) > abs(h) * 1.6`，手一抖纵向分量变大就 return、下一帧又追上，
///    位移走走停停，看上去就是卡。现在方向**判一次就锁住**，这一把内不再改判。
struct SwipeBackToDismissModifier: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    /// 这一把算横的还是竖的：只在第一次走够距离时判，之后锁住
    @State private var axis: Axis?
    /// 这一把已经在性能采集里登记过（只有登记过才收尾，免得帧数据算到别的手势上）
    @State private var tracking = false

    private enum Axis { case horizontal, vertical }

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(
                DragGesture(minimumDistance: 14, coordinateSpace: .local)
                    .onChanged { value in
                        guard axis == nil else { return }
                        let w = value.translation.width
                        let h = value.translation.height
                        // 走够一段才判，判完这一把就不改了
                        guard abs(w) > 12 || abs(h) > 12 else { return }
                        let horizontal = w > 0 && abs(w) > abs(h)
                        axis = horizontal ? .horizontal : .vertical
                        // 只有横向这一把值得记帧：抖不抖就是它
                        if horizontal {
                            tracking = true
                            DiagnosticsPerf.shared.beginGesture("右滑关弹窗")
                        }
                    }
                    .onEnded { value in
                        let locked = axis
                        axis = nil
                        if tracking {
                            tracking = false
                            DiagnosticsPerf.shared.endGesture()
                        }
                        guard locked == .horizontal else { return }
                        let w = value.translation.width
                        let flick = value.predictedEndTranslation.width
                        guard w > 90 || flick > 240 else { return }
                        dismiss()
                    }
            )
    }
}

extension View {
    /// 大弹窗右滑关闭。只给底部弹窗用；
    /// 本身就有左右滑交互的页面（歌词海报那种）别加，免得误触发。
    func swipeBackToDismiss() -> some View {
        modifier(SwipeBackToDismissModifier())
    }
}

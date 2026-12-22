import SwiftUI
import UIKit
import CoreImage

// MARK: - 设计令牌

enum Trla {

    // 底色：比纯黑稍暖一点，接近 Waca 的深色底
    static let bg0 = Color(red: 0.043, green: 0.043, blue: 0.055)
    static let bg1 = Color(red: 0.075, green: 0.072, blue: 0.092)

    static let ink = Color.white
    static let ink2 = Color.white.opacity(0.62)
    static let ink3 = Color.white.opacity(0.34)
    static let ink4 = Color.white.opacity(0.16)

    static let glass = Color.white.opacity(0.055)
    static let glassStrong = Color.white.opacity(0.10)
    static let hairline = Color.white.opacity(0.07)

    static let accent = Color(red: 1.0, green: 0.42, blue: 0.52)
    static let accent2 = Color(red: 0.52, green: 0.62, blue: 1.0)

    static let r18: CGFloat = 18
    static let r24: CGFloat = 24

    static var backdrop: some View {
        LinearGradient(colors: [bg1, bg0, Color.black.opacity(0.98)],
                       startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
    }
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

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        content
            .background {
                ZStack {
                    if frosted {
                        shape.fill(.ultraThinMaterial)
                        shape.fill(Color(red: 0.055, green: 0.055, blue: 0.072).opacity(0.30))
                    } else {
                        // 轻量档：完全不透明实色。半透明就要跟身后内容合成，
                        // 而身后是滚动中的图片，每帧都得重算 -> 看起来就是一亮一暗地闪
                        shape.fill(Color(red: 0.082, green: 0.079, blue: 0.100))
                    }

                    // 折射体：上亮下暗，模拟玻璃厚度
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

                    if let tint {
                        shape.fill(tint.opacity(0.13))
                    }

                    // 左上镜面高光：只给固定元素。径向渐变在滚动列表里要每帧重算
                    if frosted {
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
                    if frosted {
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
                        shape.strokeBorder(Color.white.opacity(0.085), lineWidth: 0.9)
                    }
                }
            }
            .overlay(alignment: .top) {
                // 顶部厚度掠光：以前用 plusLighter 混合，会强制离屏合成、跟着滚动一起闪，改成普通白渐变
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

    func body(content: Content) -> some View {
        if frosted {
            content
                .compositingGroup()
                .shadow(color: Color.black.opacity(0.38), radius: 16, x: 0, y: 9)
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

/// 封面双缓存：内存 LRU + 磁盘 URLSession 缓存。
/// 之前 CoverArt 每次 body 都 `Data(contentsOf:)` + `UIImage(data:)`，
/// 一屏 30 行滚起来就是 30 次同步解码，掉帧都出在这。
final class CoverCache {
    static let shared = CoverCache()

    private let memory = NSCache<NSString, UIImage>()
    private let session: URLSession

    private init() {
        memory.countLimit = 320
        memory.totalCostLimit = 80 * 1024 * 1024

        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 32 * 1024 * 1024,
                                   diskCapacity: 256 * 1024 * 1024,
                                   diskPath: "trla_cover")
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.timeoutIntervalForRequest = 12
        session = URLSession(configuration: config)
    }

    /// 本地封面文件（DownloadManager 落盘的）
    func image(forFile file: String) -> UIImage? {
        let key = "f:\(file)" as NSString
        if let hit = memory.object(forKey: key) { return hit }

        let url = AppPaths.coverDir.appendingPathComponent(file)
        guard let data = try? Data(contentsOf: url), let image = UIImage(data: data) else { return nil }
        memory.setObject(image, forKey: key, cost: cost(of: image))
        return image
    }

    /// 已在内存里的远程封面（同步命中，用于首帧不留白）
    func cached(_ address: String) -> UIImage? {
        memory.object(forKey: "u:\(address)" as NSString)
    }

    /// 拉取远程封面，下完写进内存缓存
    func load(_ address: String, completion: @escaping (UIImage?) -> Void) {
        let key = "u:\(address)" as NSString
        if let hit = memory.object(forKey: key) {
            completion(hit)
            return
        }
        guard let url = URL(string: address) else {
            completion(nil)
            return
        }

        var request = URLRequest(url: url)
        request.setValue("image/*", forHTTPHeaderField: "Accept")

        session.dataTask(with: request) { [weak self] data, _, _ in
            guard let self, let data, let image = UIImage(data: data) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            self.memory.setObject(image, forKey: key, cost: self.cost(of: image))
            DispatchQueue.main.async { completion(image) }
        }.resume()
    }

    private func cost(of image: UIImage) -> Int {
        Int(image.size.width * image.size.height * 4)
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

    @State private var remote: UIImage?

    var body: some View {
        ZStack {
            if let image = localImage ?? remote {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .task(id: song.coverURL) { loadRemote() }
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

    private var localImage: UIImage? {
        guard let file = song.coverFile else { return nil }
        return CoverCache.shared.image(forFile: file)
    }

    private func loadRemote() {
        guard localImage == nil,
              let address = song.coverURL, !address.isEmpty else { return }

        if let hit = CoverCache.shared.cached(address) {
            remote = hit
            return
        }
        CoverCache.shared.load(address) { image in
            if let image { remote = image }
        }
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
            return [Color(red: 0.10, green: 0.62, blue: 0.98),
                    Color(red: 0.36, green: 0.22, blue: 0.92),
                    Color(red: 0.92, green: 0.24, blue: 0.62),
                    Color(red: 0.16, green: 0.86, blue: 0.78)]
        case .galaxyBloom:
            return [Color(red: 1.00, green: 0.62, blue: 0.26),
                    Color(red: 0.96, green: 0.28, blue: 0.46),
                    Color(red: 0.66, green: 0.38, blue: 1.00),
                    Color(red: 1.00, green: 0.86, blue: 0.44)]
        case .coverMatch:
            // 真实配色由 PaletteExtractor 从封面算出后覆盖，这里只是没取到封面时的兜底
            return [Color(red: 1.00, green: 0.42, blue: 0.52),
                    Color(red: 0.52, green: 0.62, blue: 1.00),
                    Color(red: 0.62, green: 0.30, blue: 0.86),
                    Color(red: 0.92, green: 0.55, blue: 0.70)]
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

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !isAnimating)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                draw(in: &ctx, size: size, time: t)
            }
        }
        .blur(radius: 26)
        .opacity(0.92)
        .allowsHitTesting(false)
    }

    private func draw(in ctx: inout GraphicsContext, size: CGSize, time: Double) {
        let palette = paletteOverride ?? theme.palette
        let radius = max(size.width, size.height)

        // 漂移色斑
        for index in 0..<6 {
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
        let count = 46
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
                    .fill(Color.white.opacity(0.14))
                    .frame(height: height)
                Capsule()
                    .fill(LinearGradient(colors: [Trla.accent, Trla.accent2],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(width * value, 0), height: height)
                Circle()
                    .fill(Color.white)
                    .frame(width: dragging ? 13 : 9, height: dragging ? 13 : 9)
                    .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
                    .offset(x: max(width * value - (dragging ? 6.5 : 4.5), 0))
                    .animation(.snappy(duration: 0.15), value: dragging)
            }
            .frame(height: 20)
            .contentShape(Rectangle())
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

// MARK: - 圆形图标按钮

struct CircleIconButton: View {
    var icon: String
    var size: CGFloat = 42
    var tint: Color = Color.white.opacity(0.85)
    var filled: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if filled {
                    Circle().fill(Color.white)
                } else {
                    Circle().fill(Color.white.opacity(0.08))
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.10), lineWidth: 0.8))
                }
                Image(systemName: icon)
                    .font(.system(size: size * 0.38, weight: .semibold))
                    .foregroundStyle(filled ? Color.black : tint)
            }
            .frame(width: size, height: size)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 小节标题

struct SectionTitle: View {
    let text: String
    var trailing: AnyView? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(text)
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(Trla.ink)
            Spacer()
            if let trailing { trailing }
        }
        .padding(.horizontal, 20)
    }
}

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

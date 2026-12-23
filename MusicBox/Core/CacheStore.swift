import Foundation

/// 缓存与占用：把 App 占的空间拆成三块，用户在设置里一眼看得懂。
///
/// - **已下载音频** `Documents/Music`：这是用户数据，不是缓存。只能去「下载」页删歌。
/// - **本地封面** `Documents/Covers`：跟着歌曲走的封面文件，删歌时一起清。
/// - **网络封面缓存** `URLCache("trla_cover")`：真缓存，可以清、可以限。这一块才是「缓存管理」该管的。
///
/// 以前设置页只显示前两块的大小，网络缓存悄悄长到几百兆谁也不知道；
/// 现在有一行大小 + 一个上限 + 一个清理按钮，超了启动时自己清。
enum CacheStore {

    // MARK: - 上限档位

    /// 常用刻度。设置页是滑块，这些档位只是拖到附近时的手感落点，不再靠「点一下换一档」。
    enum Limit: Int, CaseIterable, Identifiable {
        case mb128 = 128
        case mb256 = 256
        case mb512 = 512
        case gb1 = 1024
        case gb2 = 2048
        case gb5 = 5120
        case gb8 = 8192
        case gb10 = 10240

        var id: Int { rawValue }

        var label: String { CacheStore.label(forMB: rawValue) }

        var bytes: Int { rawValue * 1024 * 1024 }
    }

    static let limitKey = "trla.cacheLimitMB"
    static let defaultLimit: Limit = .mb512

    /// 滑块范围：128 MB 到 10 GB，每格 128 MB（所以 1/2/5/8/10 GB 都能精确落上）
    static let minMB = 128
    static let maxMB = 10 * 1024
    static let stepMB = 128

    static func clampMB(_ mb: Int) -> Int { min(max(mb, minMB), maxMB) }

    /// 当前上限（MB）。旧版本存的值可能不在新档位里，这里一律按范围夹住，不会读回 0。
    static var limitMB: Int {
        get {
            let raw = UserDefaults.standard.integer(forKey: limitKey)
            return raw > 0 ? clampMB(raw) : defaultLimit.rawValue
        }
        set {
            let value = clampMB(newValue)
            UserDefaults.standard.set(value, forKey: limitKey)
            CoverCache.shared.applyDiskLimit(value * 1024 * 1024)
            enforceLimitIfNeeded()
        }
    }

    static var capBytes: Int { limitMB * 1024 * 1024 }

    static var capLabel: String { label(forMB: limitMB) }

    static func label(forMB mb: Int) -> String {
        guard mb >= 1024 else { return "\(mb) MB" }
        let gb = Double(mb) / 1024
        return gb == gb.rounded() ? "\(Int(gb)) GB" : String(format: "%.1f GB", gb)
    }

    /// 兼容旧调用点（返回最接近的一档）
    static var limit: Limit {
        get { Limit(rawValue: limitMB) ?? nearestLimit(toMB: limitMB) }
        set { limitMB = newValue.rawValue }
    }

    static func nearestLimit(toMB mb: Int) -> Limit {
        Limit.allCases.min(by: { abs($0.rawValue - mb) < abs($1.rawValue - mb) }) ?? defaultLimit
    }

    // MARK: - 三块空间

    /// 网络封面缓存（可清、可限）
    static var coverCacheBytes: Int { CoverCache.shared.diskUsage }

    /// 网络封面缓存上限（字节）
    static var coverCacheCapacity: Int { CoverCache.shared.diskCapacity }

    /// 本地封面文件（跟着歌走的，不是缓存）
    static var localCoverBytes: Int { directorySize(AppPaths.coverDir) }

    /// 已下载音频
    static var musicBytes: Int { directorySize(AppPaths.musicDir) }

    /// 边播边存占的空间。和「已下载」分开算：它不是用户要的文件，随时能清。
    static var playCacheBytes: Int { PlayCache.shared.bytes }

    /// 三块加起来
    static var totalBytes: Int { musicBytes + localCoverBytes + coverCacheBytes }

    // MARK: - 清理

    /// 只清网络封面缓存。不动本地封面、不动下载的歌。
    static func clearCoverCache() {
        CoverCache.shared.clearDisk()
        CoverCache.shared.clearMemory()
        Diagnostics.log("缓存", "手动清空网络封面缓存")
    }

    /// 超上限就清。只在启动时调一次，不做定时任务（省电，也避免边听边被清）。
    static func enforceLimitIfNeeded() {
        let cap = capBytes
        let used = CoverCache.shared.diskUsage
        guard used > cap else { return }
        CoverCache.shared.clearDisk()
        Diagnostics.log("缓存", "网络封面缓存 \(human(used)) 超过上限 \(capLabel)，已清空")
    }

    // MARK: - 工具

    static func directorySize(_ url: URL) -> Int {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: url,
                                                      includingPropertiesForKeys: [.fileSizeKey],
                                                      options: [.skipsHiddenFiles]) else { return 0 }
        var total = 0
        for item in items {
            let size = (try? item.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            total += size
        }
        return total
    }

    static func human(_ bytes: Int) -> String {
        guard bytes > 0 else { return "0 MB" }
        let mb = Double(bytes) / 1024 / 1024
        if mb >= 1024 { return String(format: "%.2f GB", mb / 1024) }
        if mb >= 100 { return String(format: "%.0f MB", mb) }
        if mb >= 10 { return String(format: "%.1f MB", mb) }
        return String(format: "%.2f MB", mb)
    }
}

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

    enum Limit: Int, CaseIterable, Identifiable {
        case mb128 = 128
        case mb256 = 256
        case mb512 = 512
        case gb1 = 1024
        case gb2 = 2048

        var id: Int { rawValue }

        var label: String {
            rawValue >= 1024 ? "\(rawValue / 1024) GB" : "\(rawValue) MB"
        }

        var bytes: Int { rawValue * 1024 * 1024 }
    }

    static let limitKey = "trla.cacheLimitMB"
    static let defaultLimit: Limit = .mb256

    static var limit: Limit {
        get {
            let raw = UserDefaults.standard.integer(forKey: limitKey)
            return Limit(rawValue: raw) ?? defaultLimit
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: limitKey)
            CoverCache.shared.applyDiskLimit(newValue.bytes)
            enforceLimitIfNeeded()
        }
    }

    /// 切到下一档（点一下就换，不弹菜单：只有五档，而且按钮上写着当前值）
    static func cycleLimit() {
        let all = Limit.allCases
        let index = all.firstIndex(of: limit) ?? 0
        limit = all[(index + 1) % all.count]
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
        let cap = limit.bytes
        let used = CoverCache.shared.diskUsage
        guard used > cap else { return }
        CoverCache.shared.clearDisk()
        Diagnostics.log("缓存", "网络封面缓存 \(human(used)) 超过上限 \(limit.label)，已清空")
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

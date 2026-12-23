import Foundation

/// 沙盒固定路径。不依赖任何单例，任何上下文都能安全访问。
enum AppPaths {
    static var documentsDir: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static var musicDir: URL {
        documentsDir.appendingPathComponent("Music", isDirectory: true)
    }

    static var coverDir: URL {
        documentsDir.appendingPathComponent("Covers", isDirectory: true)
    }

    static var indexURL: URL {
        documentsDir.appendingPathComponent("library.json")
    }

    /// 边播边存的落地目录。放 Caches 里：系统空间紧张时可以回收，
    /// 也不会被算进「已下载」——它不是用户要的文件。
    static var cachesDir: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    }

    static var playCacheDir: URL {
        cachesDir.appendingPathComponent("PlayCache", isDirectory: true)
    }
}

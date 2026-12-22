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
}

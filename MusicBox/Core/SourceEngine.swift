import Foundation
import Combine

/// 一个音源脚本文件
struct SourceScript: Identifiable, Hashable {
    let id: String          // 文件名
    var name: String        // 脚本 @name
    var isEnabled: Bool
}

/// 脚本声明的一个源能力
struct SourceCapability: Identifiable, Hashable {
    var id: String { scriptID + ":" + key }
    let key: String         // wy / tx / kw / kg / mg
    let name: String        // 网易云音乐 ...
    let qualities: [String]
    let scriptID: String
}

/// 音源引擎：管理洛雪音源脚本，负责加载、上报能力、换源解析播放地址
final class SourceEngine: ObservableObject {
    static let shared = SourceEngine()

    @Published private(set) var scripts: [SourceScript] = []
    @Published private(set) var capabilities: [SourceCapability] = []
    @Published private(set) var isLoaded = false
    @Published var lastMessage: String?

    private var sandboxes: [String: JSSandbox] = [:]
    private var disabledIDs: Set<String> = []

    private let defaultsKey = "trla.disabledSourceScripts"

    var sourcesDir: URL {
        AppPaths.documentsDir.appendingPathComponent("Sources", isDirectory: true)
    }

    private init() {
        if let saved = UserDefaults.standard.array(forKey: defaultsKey) as? [String] {
            disabledIDs = Set(saved)
        }
        // 延后到下一轮 runloop：避免在视图构建期间发布状态变化
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            try? FileManager.default.createDirectory(at: self.sourcesDir, withIntermediateDirectories: true)
            self.installBundledScriptIfNeeded()
            self.reloadAll()
        }
    }

    // MARK: - 内置脚本

    private func installBundledScriptIfNeeded() {
        let target = sourcesDir.appendingPathComponent("doubao-aggregate.js")
        guard !FileManager.default.fileExists(atPath: target.path) else { return }
        guard let bundled = Bundle.main.url(forResource: "bundled-source", withExtension: "js") else { return }
        try? FileManager.default.copyItem(at: bundled, to: target)
    }

    // MARK: - 脚本列表

    func reloadAll() {
        reloadScriptList()
        loadSandboxes()
    }

    private func reloadScriptList() {
        let files = (try? FileManager.default.contentsOfDirectory(at: sourcesDir,
                                                                 includingPropertiesForKeys: nil,
                                                                 options: [.skipsHiddenFiles])) ?? []
        scripts = files
            .filter { $0.pathExtension.lowercased() == "js" }
            .map { url in
                let fileName = url.lastPathComponent
                let name = readScriptName(url) ?? url.deletingPathExtension().lastPathComponent
                return SourceScript(id: fileName,
                                    name: name,
                                    isEnabled: !disabledIDs.contains(fileName))
            }
            .sorted { $0.name < $1.name }
    }

    private func readScriptName(_ url: URL) -> String? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let pattern = "@name\\s+(.+)"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(location: 0, length: (text as NSString).length)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges > 1 else { return nil }
        let value = (text as NSString).substring(with: match.range(at: 1))
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func loadSandboxes() {
        sandboxes.removeAll()
        capabilities = []
        var loadedCount = 0

        for script in scripts where script.isEnabled {
            let url = sourcesDir.appendingPathComponent(script.id)
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            guard let sandbox = JSSandbox() else { continue }

            sandbox.onLog = { line in
                print("[音源][\(script.name)] \(line)")
            }
            sandbox.onError = { [weak self] message in
                self?.lastMessage = message
            }
            sandbox.onInited = { [weak self] sources in
                guard let self else { return }
                for (key, value) in sources {
                    guard let info = value as? [String: Any] else { continue }
                    let displayName = info["name"] as? String ?? key
                    let qualities = info["qualitys"] as? [String] ?? ["128k"]
                    self.capabilities.append(SourceCapability(key: key,
                                                             name: displayName,
                                                             qualities: qualities,
                                                             scriptID: script.id))
                }
            }

            sandbox.load(script: text, name: script.name)
            sandboxes[script.id] = sandbox
            if sandbox.isReady { loadedCount += 1 }
        }

        isLoaded = loadedCount > 0
    }

    // MARK: - 开关与导入

    func setEnabled(_ enabled: Bool, for script: SourceScript) {
        if enabled {
            disabledIDs.remove(script.id)
        } else {
            disabledIDs.insert(script.id)
        }
        UserDefaults.standard.set(Array(disabledIDs), forKey: defaultsKey)
        reloadAll()
    }

    @discardableResult
    func importScript(from url: URL) -> Bool {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        try? FileManager.default.createDirectory(at: sourcesDir, withIntermediateDirectories: true)
        let target = sourcesDir.appendingPathComponent(url.lastPathComponent)
        try? FileManager.default.removeItem(at: target)
        do {
            try FileManager.default.copyItem(at: url, to: target)
        } catch {
            lastMessage = "导入失败：\(error.localizedDescription)"
            return false
        }
        reloadAll()
        return true
    }

    func deleteScript(_ script: SourceScript) {
        try? FileManager.default.removeItem(at: sourcesDir.appendingPathComponent(script.id))
        disabledIDs.remove(script.id)
        UserDefaults.standard.set(Array(disabledIDs), forKey: defaultsKey)
        reloadAll()
    }

    func scriptText(_ script: SourceScript) -> String? {
        try? String(contentsOf: sourcesDir.appendingPathComponent(script.id), encoding: .utf8)
    }

    // MARK: - 解析播放地址

    /// 该源当前有哪些脚本能用
    func capabilities(for sourceKey: String) -> [SourceCapability] {
        capabilities.filter { $0.key == sourceKey }
    }

    var availableSources: [String] {
        Array(Set(capabilities.map { $0.key })).sorted()
    }

    /// 解析播放地址，失败自动换下一个脚本
    func resolveMusicURL(source: String,
                         musicInfo: [String: Any],
                         quality: String = "flac",
                         completion: @escaping (String?, String?) -> Void) {
        resolve(source: source, musicInfo: musicInfo, quality: quality,
                retried: false, completion: completion)
    }

    private func resolve(source: String,
                         musicInfo: [String: Any],
                         quality: String,
                         retried: Bool,
                         completion: @escaping (String?, String?) -> Void) {
        let list = orderedSandboxes(for: source)

        // 脚本初始化是异步的，首次调用如果还没加载完，等一拍再试一次
        if list.isEmpty && !retried && !isLoaded {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.resolve(source: source, musicInfo: musicInfo, quality: quality,
                              retried: true, completion: completion)
            }
            return
        }

        guard !list.isEmpty else {
            completion(nil, "没有可用于「\(source)」的音源脚本")
            return
        }
        attempt(list, index: 0, source: source, musicInfo: musicInfo,
                quality: quality, errors: [], completion: completion)
    }

    private func orderedSandboxes(for source: String) -> [JSSandbox] {
        let ids = capabilities(for: sourceKey: source).map { $0.scriptID }
        var seen = Set<String>()
        var result: [JSSandbox] = []
        for id in ids where !seen.contains(id) {
            seen.insert(id)
            if let sandbox = sandboxes[id] { result.append(sandbox) }
        }
        return result
    }

    private func attempt(_ list: [JSSandbox],
                         index: Int,
                         source: String,
                         musicInfo: [String: Any],
                         quality: String,
                         errors: [String],
                         completion: @escaping (String?, String?) -> Void) {
        if index >= list.count {
            completion(nil, errors.isEmpty ? "全部音源都失败了" : errors.joined(separator: " / "))
            return
        }

        list[index].requestMusicURL(source: source,
                                    musicInfo: musicInfo,
                                    quality: quality) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let url):
                self.lastMessage = nil
                completion(url, nil)
            case .failure(let message):
                self.attempt(list,
                             index: index + 1,
                             source: source,
                             musicInfo: musicInfo,
                             quality: quality,
                             errors: errors + [message],
                             completion: completion)
            }
        }
    }
}

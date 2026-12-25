import Foundation
import Combine

/// 一个音源脚本文件
struct SourceScript: Identifiable, Hashable {
    let id: String          // 文件名
    var name: String        // 脚本 @name
    var isEnabled: Bool
    /// 脚本自报的版本（@version），用来显示和判断「更新」
    var version: String? = nil
    /// 来源直链：从链接导入的、或内置脚本自带仓库地址，有它才谈得上「更新」
    var sourceURL: String? = nil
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

    /// 播放失败时自动换平台重搜（音源页的开关，默认开）
    @Published var autoSwitchSource: Bool = (UserDefaults.standard.object(forKey: "trla.autoSwitchSource") as? Bool) ?? true {
        didSet { UserDefaults.standard.set(autoSwitchSource, forKey: "trla.autoSwitchSource") }
    }
    @Published var lastMessage: String?

    /// 上一次成功取到地址时，到底是**哪个脚本**给的（`@name`，比如「豆包定制」「墨澜」）。
    /// 播放页那个来源标签要显示它，不能再按「请求的是哪个平台」糊一个「原源直出」上去。
    /// 每次 resolveMusicURL 入口清空，只有真出了地址才写。
    private(set) var lastServedBy: String?

    /// 按「平台 + 歌名 + 歌手」换一个该平台可用的歌曲 ID。
    /// 聚合源脚本多数只认 ID、不认歌名，检测和跨平台取链前都得先把它换出来。
    /// 由 App 启动时装配（这里不直接依赖搜索服务，免得 Core 之间互相咬住）
    var songIDResolver: ((_ source: String,
                          _ title: String,
                          _ artist: String,
                          _ completion: @escaping (String?) -> Void) -> Void)?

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

    /// 内置脚本：跟着 App 一起装进沙盒。
    /// 墨澜是官方开源聚合源（github.com/baiji6/molanyinyueyuan，MIT），
    /// 仓库有新版时这里换上新的 js 即可，用户侧不用手动导入。
    private static let bundledScripts: [(resource: String, fileName: String)] = [
        ("molan-source", "molan-source.js"),
        ("bundled-source", "bundled-source.js")
    ]

    /// 内置脚本默认绑定的来源仓库（用于「更新」：去仓库里挑版本号最大的 .js）
    private static let bundledSourceURLs: [String: String] = [
        "molan-source.js": "https://github.com/baiji6/molanyinyueyuan"
    ]

    /// 已经下线的内置脚本：升级时从沙盒里清掉，免得留一个跑不动的源占位
    private static let retiredScriptNames = ["feichangdao.js"]

    /// 内置脚本装过一次的标记。v4：豆包定制聚合源改为随 App 内置
    /// （QQ 音乐要靠它出明文地址，墨澜那边只给 QMC 加密档）
    private static let bundledInstalledKey = "trla.bundledScripts.v4"

    /// 从脚本头部读 @version，读不到就认作 nil（不参与「谁更新」的比较）
    static func version(ofScriptAt url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        // 版本号只在前几行，读 4KB 足够，不用把 200KB 的脚本整个读进来
        let head = handle.readData(ofLength: 4096)
        guard let text = String(data: head, encoding: .utf8) else { return nil }
        return version(inText: text)
    }

    static func version(inText text: String) -> String? {
        let pattern = "@version\\s+([0-9][0-9A-Za-z._-]*)"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let scan = text.count > 4096 ? String(text.prefix(4096)) : text
        let range = NSRange(location: 0, length: (scan as NSString).length)
        guard let match = regex.firstMatch(in: scan, range: range), match.numberOfRanges > 1 else { return nil }
        return (scan as NSString).substring(with: match.range(at: 1))
    }

    /// 版本比较：a 比 b 新返回正数，相等 0，旧负数。按点分段逐段比数字，非数字段按字符串比
    static func compareVersion(_ a: String, _ b: String) -> Int {
        let left = a.split(whereSeparator: { $0 == "." || $0 == "-" || $0 == "_" }).map(String.init)
        let right = b.split(whereSeparator: { $0 == "." || $0 == "-" || $0 == "_" }).map(String.init)
        for i in 0..<max(left.count, right.count) {
            let l = i < left.count ? left[i] : "0"
            let r = i < right.count ? right[i] : "0"
            if let ln = Int(l), let rn = Int(r) {
                if ln != rn { return ln > rn ? 1 : -1 }
            } else if l != r {
                return l > r ? 1 : -1
            }
        }
        return 0
    }

    private func installBundledScriptIfNeeded() {
        // 1. 清掉已下线的内置脚本（非常刀实测全挂，留着只会让人以为有得选）
        for name in Self.retiredScriptNames {
            let target = sourcesDir.appendingPathComponent(name)
            try? FileManager.default.removeItem(at: target)
            disabledIDs.remove(name)
        }

        let installedBefore = UserDefaults.standard.bool(forKey: Self.bundledInstalledKey)

        for item in Self.bundledScripts {
            let target = sourcesDir.appendingPathComponent(item.fileName)
            guard let bundled = Bundle.main.url(forResource: item.resource, withExtension: "js") else { continue }
            let bundleVersion = Self.version(ofScriptAt: bundled)

            if FileManager.default.fileExists(atPath: target.path) {
                // 已经在沙盒里：只有 bundle 明确更新才覆盖。
                // 用户点过「更新」装到比 App 内置更新的版本时，不能被这次启动又打回旧版；
                // 版本读不出来也不动他现有的。
                let localVersion = Self.version(ofScriptAt: target)
                guard let b = bundleVersion,
                      let l = localVersion,
                      Self.compareVersion(b, l) > 0 else { continue }
            } else if installedBefore {
                // 装过一次、沙盒里却没有 = 用户自己删掉了，不再强塞
                continue
            }

            try? FileManager.default.removeItem(at: target)
            try? FileManager.default.copyItem(at: bundled, to: target)
        }

        UserDefaults.standard.set(true, forKey: Self.bundledInstalledKey)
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
        let bound = storedSourceURLs
        scripts = files
            .filter { $0.pathExtension.lowercased() == "js" }
            .map { url in
                let fileName = url.lastPathComponent
                let name = readScriptName(url) ?? url.deletingPathExtension().lastPathComponent
                return SourceScript(id: fileName,
                                    name: name,
                                    isEnabled: !disabledIDs.contains(fileName),
                                    version: Self.version(ofScriptAt: url),
                                    sourceURL: bound[fileName] ?? Self.bundledSourceURLs[fileName])
            }
            .sorted { $0.name < $1.name }
    }

    private func readScriptName(_ url: URL) -> String? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return readScriptName(inText: text)
    }

    /// 直接从脚本文本里读 `@name`：网络导入时手上只有字符串，没有 URL 可传
    private func readScriptName(inText text: String) -> String? {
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
                Diagnostics.error("脚本", "\(script.name)：\(message)")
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
            Diagnostics.log("脚本", "\(script.name) 加载\(sandbox.isReady ? "成功" : "失败")")
        }

        isLoaded = loadedCount > 0
        let platforms = Set(capabilities.map(\.key)).sorted().joined(separator: "/")
        Diagnostics.log("脚本", "可用脚本 \(loadedCount) 个，平台 \(platforms.isEmpty ? "无" : platforms)")
    }

    // MARK: - 来源链接与「更新」

    private static let sourceURLsKey = "trla.script.sourceURLs"

    private var storedSourceURLs: [String: String] {
        (UserDefaults.standard.dictionary(forKey: Self.sourceURLsKey) as? [String: String]) ?? [:]
    }

    func sourceURL(for scriptID: String) -> String? {
        if let stored = storedSourceURLs[scriptID], !stored.isEmpty { return stored }
        return Self.bundledSourceURLs[scriptID]
    }

    /// 绑定 / 解绑来源。粘 GitHub 页面地址也行，会换成 raw。
    @discardableResult
    func bindSourceURL(_ address: String?, for scriptID: String) -> String? {
        var map = storedSourceURLs
        let trimmed = address?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            map.removeValue(forKey: scriptID)
            lastMessage = "已解除链接绑定"
        } else {
            map[scriptID] = Self.normalizeGitHubURL(trimmed)
            lastMessage = "已绑定来源，可以点更新了"
        }
        UserDefaults.standard.set(map, forKey: Self.sourceURLsKey)
        reloadScriptList()
        return map[scriptID]
    }

    /// GitHub 页面地址 → raw 直链。
    /// 从浏览器地址栏复制的基本都是 /blob/ 页面，直接下载只会拿到一整页 HTML。
    static func normalizeGitHubURL(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("github.com/") { text = "https://" + text }
        guard text.contains("github.com") else { return text }
        guard let range = text.range(of: "github.com/") else { return text }
        let body = text[range.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let parts = body.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return text }
        let owner = parts[0]
        let repo = parts[1]
        if parts.count >= 5, parts[2] == "blob" || parts[2] == "raw" {
            let branch = parts[3]
            let path = parts.dropFirst(4).joined(separator: "/")
            return "https://raw.githubusercontent.com/\(owner)/\(repo)/\(branch)/\(path)"
        }
        if parts.count >= 3, parts[2] == "tree" {
            return "https://github.com/\(owner)/\(repo)"
        }
        return text
    }

    private enum SourceTarget {
        case file(URL)
        case repo(owner: String, repo: String, branch: String)
    }

    private static func parseSourceTarget(_ address: String) -> SourceTarget? {
        let normalized = normalizeGitHubURL(address)
        if normalized.lowercased().hasSuffix(".js"), let url = URL(string: normalized) {
            return .file(url)
        }
        if normalized.contains("github.com/"), let range = normalized.range(of: "github.com/") {
            let body = normalized[range.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let parts = body.split(separator: "/").map(String.init)
            if parts.count >= 2 {
                let branch = parts.count >= 4 && parts[2] == "tree" ? parts[3] : "main"
                return .repo(owner: parts[0], repo: parts[1], branch: branch)
            }
        }
        if let url = URL(string: normalized) { return .file(url) }
        return nil
    }

    /// 更新一个脚本：去它绑定的来源拉最新版，只升不降
    func updateScript(_ script: SourceScript, completion: @escaping (Bool, String) -> Void) {
        guard let source = sourceURL(for: script.id), !source.isEmpty else {
            completion(false, "这个源没绑定链接，先点右边的链条填一次")
            return
        }
        guard let target = Self.parseSourceTarget(source) else {
            completion(false, "链接看不懂，需要仓库地址或 .js 直链")
            return
        }
        switch target {
        case .file(let url):
            fetchScript(from: url) { [weak self] text, error in
                guard let self else { return }
                if let error { completion(false, error); return }
                guard let text else { completion(false, "下载到空内容"); return }
                self.applyUpdate(text: text, to: script, completion: completion)
            }
        case .repo(let owner, let repo, let branch):
            fetchNewestFileInRepo(owner: owner, repo: repo, branch: branch) { [weak self] url, error in
                guard let self else { return }
                if let error { completion(false, error); return }
                guard let url else { completion(false, "仓库里没找到 .js"); return }
                self.fetchScript(from: url) { text, error in
                    if let error { completion(false, error); return }
                    guard let text else { completion(false, "下载到空内容"); return }
                    self.applyUpdate(text: text, to: script, completion: completion)
                }
            }
        }
    }

    private func applyUpdate(text: String,
                             to script: SourceScript,
                             completion: @escaping (Bool, String) -> Void) {
        guard let newVersion = Self.version(inText: text) else {
            completion(false, "这份脚本头部没有版本号，不敢直接覆盖")
            return
        }
        if let local = script.version {
            let cmp = Self.compareVersion(newVersion, local)
            if cmp == 0 {
                completion(true, "已经是最新（v\(local)）")
                return
            }
            if cmp < 0 {
                completion(true, "本地 v\(local) 比来源 v\(newVersion) 新，没覆盖")
                return
            }
        }
        guard installScript(text: text, fileName: script.id) else {
            completion(false, lastMessage ?? "写入失败")
            return
        }
        completion(true, "已更新到 v\(newVersion)")
    }

    private func fetchScript(from url: URL, completion: @escaping (String?, String?) -> Void) {
        var request = URLRequest(url: url)
        request.timeoutInterval = 25
        request.setValue("Trla/1.0", forHTTPHeaderField: "User-Agent")
        Net.session.dataTask(with: request) { data, _, error in
            DispatchQueue.main.async {
                if let error {
                    completion(nil, "下载失败：\(error.localizedDescription)")
                    return
                }
                guard let data, let text = String(data: data, encoding: .utf8), !text.isEmpty else {
                    completion(nil, "下载到空内容")
                    return
                }
                guard text.contains("lx.on") || text.contains("globalThis.lx") || text.contains("@name") else {
                    completion(nil, "这不像洛雪音源脚本")
                    return
                }
                completion(text, nil)
            }
        }.resume()
    }

    /// 仓库根地址更新时，去文件列表里挑版本号最大的那个 .js
    private func fetchNewestFileInRepo(owner: String,
                                       repo: String,
                                       branch: String,
                                       completion: @escaping (URL?, String?) -> Void) {
        guard let url = URL(string: "https://api.github.com/repos/\(owner)/\(repo)/contents/?ref=\(branch)") else {
            completion(nil, "仓库地址异常")
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 25
        request.setValue("Trla/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        Net.session.dataTask(with: request) { data, response, error in
            DispatchQueue.main.async {
                if let error {
                    completion(nil, "查仓库失败：\(error.localizedDescription)")
                    return
                }
                if let http = response as? HTTPURLResponse, http.statusCode == 403 {
                    completion(nil, "GitHub 限流了，过一会儿再点")
                    return
                }
                guard let data,
                      let object = try? JSONSerialization.jsonObject(with: data),
                      let list = object as? [[String: Any]] else {
                    completion(nil, "仓库列表解析失败")
                    return
                }
                var bestVersion = ""
                var bestURL: URL?
                for item in list {
                    guard let name = item["name"] as? String, name.lowercased().hasSuffix(".js"),
                          let download = item["download_url"] as? String,
                          let fileURL = URL(string: download) else { continue }
                    let version = Self.versionInName(name) ?? ""
                    if bestURL == nil || Self.compareVersion(version, bestVersion) > 0 {
                        bestVersion = version
                        bestURL = fileURL
                    }
                }
                guard let bestURL else {
                    completion(nil, "仓库里没有 .js 文件")
                    return
                }
                completion(bestURL, nil)
            }
        }.resume()
    }

    /// 从文件名里抽版本号：「墨澜音乐源v2.4.0.js」→ 2.4.0
    static func versionInName(_ name: String) -> String? {
        let pattern = "v?([0-9]+(?:\\.[0-9]+){1,3})"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(location: 0, length: (name as NSString).length)
        guard let match = regex.firstMatch(in: name, range: range), match.numberOfRanges > 1 else { return nil }
        return (name as NSString).substring(with: match.range(at: 1))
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

        var data: Data?
        data = try? Data(contentsOf: url)
        if data == nil || data?.isEmpty == true {
            var coordinatorError: NSError?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinatorError) { readURL in
                data = try? Data(contentsOf: readURL)
            }
        }
        guard let payload = data, !payload.isEmpty else {
            lastMessage = "读取脚本失败：文件不可读（若在 iCloud，请先下载到本机）"
            return false
        }
        guard let text = String(data: payload, encoding: .utf8), !text.isEmpty else {
            lastMessage = "这个文件不是文本，可能不是音源脚本"
            return false
        }

        var fileName = url.lastPathComponent
        if !fileName.lowercased().hasSuffix(".js") {
            fileName = (fileName as NSString).deletingPathExtension + ".js"
        }
        return installScript(text: text, fileName: fileName)
    }

    /// 从网络链接导入脚本。GitHub 页面地址会自动换成 raw；
    /// 给的是仓库根地址时，去仓库里挑版本号最大的那个 .js。
    func importScriptFromURL(_ address: String, completion: @escaping (Bool, String?) -> Void) {
        let raw = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            completion(false, "链接是空的")
            return
        }
        let normalized = Self.normalizeGitHubURL(raw)
        guard let target = Self.parseSourceTarget(normalized) else {
            completion(false, "链接无效，需要仓库地址或 .js 直链")
            return
        }
        switch target {
        case .file(let url):
            downloadAndInstall(url: url, source: normalized, completion: completion)
        case .repo(let owner, let repo, let branch):
            fetchNewestFileInRepo(owner: owner, repo: repo, branch: branch) { [weak self] url, error in
                guard let self else { return }
                guard let url else {
                    completion(false, error ?? "仓库里没有 .js")
                    return
                }
                self.downloadAndInstall(url: url, source: normalized, completion: completion)
            }
        }
    }

    private func downloadAndInstall(url: URL,
                                    source: String,
                                    completion: @escaping (Bool, String?) -> Void) {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
                         forHTTPHeaderField: "User-Agent")

        Net.session.dataTask(with: request) { [weak self] data, _, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let error {
                    let ns = error as NSError
                    let text = ns.code == NSURLErrorTimedOut ? "请求超时" : error.localizedDescription
                    completion(false, "下载失败：\(text)")
                    return
                }
                guard let data, !data.isEmpty,
                      let text = String(data: data, encoding: .utf8), !text.isEmpty else {
                    completion(false, "下载到的内容为空，或者不是文本")
                    return
                }
                guard text.contains("@name") || text.contains("globalThis.lx") || text.contains("lx.on") else {
                    completion(false, "这不像洛雪音源脚本（没有找到 lx 相关代码）")
                    return
                }

                var fileName = (url.lastPathComponent.removingPercentEncoding ?? url.lastPathComponent)
                if fileName.isEmpty || !fileName.lowercased().hasSuffix(".js") {
                    let base = fileName.isEmpty ? "remote-source" : (fileName as NSString).deletingPathExtension
                    fileName = base + ".js"
                }

                // 同一个脚本（@name 相同）已经在库里，就覆盖那一份，不生成第二份
                let incomingName = self.readScriptName(inText: text) ?? ""
                if !incomingName.isEmpty,
                   let existing = self.scripts.first(where: { $0.name == incomingName }) {
                    fileName = existing.id
                }

                if self.installScript(text: text, fileName: fileName) {
                    self.bindSourceURL(source, for: fileName)
                    completion(true, nil)
                } else {
                    completion(false, self.lastMessage ?? "保存失败")
                }
            }
        }.resume()
    }

    private func installScript(text: String, fileName: String) -> Bool {
        try? FileManager.default.createDirectory(at: sourcesDir, withIntermediateDirectories: true)
        let target = sourcesDir.appendingPathComponent(fileName)
        try? FileManager.default.removeItem(at: target)
        guard let data = text.data(using: .utf8) else {
            lastMessage = "脚本编码异常"
            return false
        }
        do {
            try data.write(to: target, options: .atomic)
        } catch {
            lastMessage = "保存失败：\(error.localizedDescription)"
            return false
        }
        reloadAll()
        if !isLoaded {
            lastMessage = "脚本已保存，但没有上报音源（可能格式不兼容）"
        }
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

    /// 解析播放地址。
    /// 自动切换开着时跑满兜底链：原平台 → 原平台降档 → 网易云 → QQ；
    /// 关掉就只试原平台（两个档），不跨源，结果也更「所见即所得」。
    func resolveMusicURL(source: String,
                         musicInfo: [String: Any],
                         quality: String = "320k",
                         completion: @escaping (String?, String?) -> Void) {
        lastServedBy = nil
        // QQ 音乐的明文后端只有两档：flac 给的是真 FLAC（2000kbps），
        // 而「320k」那档反而回 48kbps 的 m4a。所以 tx 一律按 flac 要。
        func grade(_ platform: String) -> String {
            if platform == "tx" { return "flac" }
            return quality == "flac" ? "flac" : "320k"
        }

        let topGrade = grade(source)
        var attempts: [(String, String)] = [(source, topGrade)]
        if autoSwitchSource {
            // 2026-12-25 改：先在本平台内降档，再跨源。
            // 以前是「原平台 320 → 酷我 → 原平台 128」，等于原平台一失手就跑去酷我按歌名找，
            // 拿回来的经常是别人的翻唱或低码率盗录。老板要的是「网易云权重最高」——
            // 网易云自己的 128k 也比在别人曲库里撞名字强。
            if source == "tx" { attempts.append(("tx", "320k")) }
            attempts.append((source, "128k"))

            // 跨源兜底：只认网易云和 QQ 这两家（2026-12-25 老板定调）。
            // 酷我、酷狗彻底退出取址链——它们的库会拿伴奏/翻唱冒充正片，
            // 「有声音但是错的」比「没声音」更糟。
            if source != "wy" { attempts.append(("wy", grade("wy"))) }
            if source != "tx" { attempts.append(("tx", grade("tx"))) }
        } else {
            if source == "tx" { attempts.append(("tx", "320k")) }
            attempts.append((source, "128k"))
        }

        var seen = Set<String>()
        var unique: [(String, String)] = []
        for item in attempts {
            let key = item.0 + "|" + item.1
            if seen.insert(key).inserted { unique.append(item) }
        }

        // 兜底：脚本回调丢失时也不能让界面一直转圈
        var settled = false
        let once: (String?, String?) -> Void = { [weak self] url, message in
            guard !settled else { return }
            settled = true
            // 平台健康度按「整首歌最终成不成」算一次，不按中间每一档算
            if let url, !url.isEmpty {
                self?.notePlatformSuccess(source)
            } else {
                self?.notePlatformFailure(source)
            }
            completion(url, message)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
            once(nil, "音源脚本没在 20 秒内返回结果")
        }

        let runChain: () -> Void = { [weak self] in
            guard let self else { return }
            self.runAttempts(self.demoteFailedPlatforms(unique), index: 0, musicInfo: musicInfo,
                             errors: [], origin: source, completion: once)
        }

        // QQ 音乐先问公开网关（music.op.wiki）。
        // 为什么：QQ 的 vkey 接口不认免费请求，会员歌在我们自己这条链路上基本拿不到地址，
        // 以前只能拿酷我 CDN 顶上，而酷我的 QQ 歌一半是 KTV 伴奏。
        // 网关给的是真直链，320k / FLAC / Hi-Res 都有；传的是我们自己搜出来的 songmid，
        // 不让它自己搜（它自己的搜索排序不准，会回翻唱）。
        // 它是别人的服务：失败、超时、冷却中一律静默往下走老链路，不影响出声。
        if source == "tx", autoSwitchSource,
           let mid = musicInfo["songmid"] as? String, !mid.isEmpty {
            let songName = (musicInfo["name"] as? String) ?? ""
            let singer = (musicInfo["singer"] as? String) ?? ""
            let want = (quality == "flac") ? "lossless" : "high"
            // 正片多长：网关卡里要拿来比对，差太多就判它不是这首
            var expected: Int?
            if let raw = musicInfo["interval"] as? String {
                let parts = raw.split(separator: ":")
                if parts.count == 2, let m = Int(parts[0]), let s = Int(parts[1]) {
                    expected = m * 60 + s
                }
            }
            OpWikiService.shared.resolveTencent(songmid: mid,
                                                name: songName,
                                                singer: singer,
                                                expectedSeconds: expected,
                                                quality: want) { [weak self] url, reason in
                DispatchQueue.main.async {
                    if let url, !url.isEmpty {
                        self?.lastServedBy = "公开网关 · QQ"
                        once(url, nil)
                    } else {
                        if let reason {
                            Diagnostics.error("公开网关", "QQ 取址没成，走老链路：\(reason)")
                        }
                        runChain()
                    }
                }
            }
        } else {
            runChain()
        }
    }

    // MARK: 换源记忆

    /// 每个平台连续失败了几次
    private var platformFailStreak: [String: Int] = [:]
    /// 连续挂到要被「冷却」的平台，到什么时候为止
    private var platformDemotedUntil: [String: Date] = [:]

    /// 某一家整体挂了的时候，别让每次播放都先去撞它一遍墙再等超时。
    /// 连续失败两次就冷却 10 分钟：这段时间它排到最后，其它源先上
    private func demoteFailedPlatforms(_ attempts: [(String, String)]) -> [(String, String)] {
        let now = Date()
        func cooling(_ platform: String) -> Bool {
            guard let until = platformDemotedUntil[platform] else { return false }
            return until > now
        }
        let healthy = attempts.filter { !cooling($0.0) }
        let demoted = attempts.filter { cooling($0.0) }
        return healthy + demoted
    }

    private func notePlatformFailure(_ platform: String) {
        let streak = (platformFailStreak[platform] ?? 0) + 1
        platformFailStreak[platform] = streak
        if streak >= 2 {
            platformDemotedUntil[platform] = Date().addingTimeInterval(10 * 60)
            Diagnostics.error("换源", "\(platform) 连续 \(streak) 次失败，10 分钟内排到最后")
        }
    }

    private func notePlatformSuccess(_ platform: String) {
        if (platformFailStreak[platform] ?? 0) > 0 || platformDemotedUntil[platform] != nil {
            Diagnostics.ok("换源", "\(platform) 又通了，恢复原优先级")
        }
        platformFailStreak[platform] = 0
        platformDemotedUntil[platform] = nil
    }

    /// 单条检测：脚本装载 → 上报平台 → 真能取到地址，三步各打一个勾。
    /// 样本优先用正在播的那一首（老板要的就是「拿我手上这首歌试一下」），
    /// 手上没在播的才退回稻香，免得测出来「通」但自己那首歌其实取不到
    func diagnose(_ script: SourceScript,
                  sample: Song? = nil,
                  completion: @escaping (SourceTestReport) -> Void) {
        let sampleTitle = sample.map { "\($0.title) · \($0.artist)" } ?? "稻香 · 周杰伦"

        guard let sandbox = sandboxes[script.id] else {
            completion(SourceTestReport.make(sample: sampleTitle,
                                             sandboxLoaded: false,
                                             capabilitySummary: "",
                                             url: nil,
                                             message: nil))
            return
        }

        let caps = capabilities.filter { $0.scriptID == script.id }
        guard !caps.isEmpty else {
            completion(SourceTestReport.make(sample: sampleTitle,
                                             sandboxLoaded: true,
                                             capabilitySummary: "",
                                             url: nil,
                                             message: nil))
            return
        }

        let capSummary = caps
            .map { "\($0.key) · \($0.qualities.joined(separator: "/"))" }
            .joined(separator: "，")

        // 候选平台排序：跟样本同源的那家先试 → 网易云 → 其余。
        // 聚合源动不动上报七八个平台，以前只试第一个：碰巧那家挂了，
        // 整条源就被判成「不可用」，可它另外几家明明还能出地址
        var ordered = caps
        if let key = sample?.sourceKey,
           let idx = ordered.firstIndex(where: { $0.key == key }) {
            ordered.insert(ordered.remove(at: idx), at: 0)
        } else if let idx = ordered.firstIndex(where: { $0.key == "wy" }) {
            ordered.insert(ordered.remove(at: idx), at: 0)
        }
        let candidates = Array(ordered.prefix(3))

        let run = DiagnosisRun()

        let finish: (String?, String?) -> Void = { url, message in
            guard !run.settled else { return }
            run.settled = true
            if let url, !url.isEmpty {
                Diagnostics.ok("音源检测", "\(script.name) → 出地址 \(url.prefix(64))")
            } else {
                Diagnostics.error("音源检测", "\(script.name) → \(message ?? "空")")
            }
            completion(SourceTestReport.make(sample: sampleTitle,
                                             sandboxLoaded: true,
                                             capabilitySummary: capSummary,
                                             url: url,
                                             message: message,
                                             trials: run.trials))
        }

        // 总闸：三个平台各给 9 秒，抓一起不超过 26 秒，别让人盯着转圈干等
        DispatchQueue.main.asyncAfter(deadline: .now() + 26) {
            finish(nil, run.trials.isEmpty ? "26 秒没有返回" : "有几个平台到点也没返回")
        }

        var step: ((Int) -> Void)!
        step = { index in
            guard !run.settled else { return }
            guard index < candidates.count else {
                let tail = run.trials.compactMap { $0.message }.suffix(2).joined(separator: " / ")
                finish(nil, tail.isEmpty ? "没有返回播放地址" : tail)
                return
            }

            let cap = candidates[index]
            let grade = cap.qualities.first(where: { $0 == "320k" }) ?? cap.qualities.first ?? "128k"

            // 样本歌的 songmid 只有平台跟它原本来源一致时才有意义；
            // 跨平台就传空，让脚本按「歌名 + 歌手」自己去找
            var info: [String: Any] = [
                "name": sample?.title ?? "稻香",
                "singer": sample?.artist ?? "周杰伦",
                "albumName": sample?.album ?? "魔杰座",
                "songmid": "",
                "source": cap.key,
                "interval": self.sourceInterval(sample?.duration)
            ]
            if let sample, sample.sourceKey == cap.key, let rid = sample.songmid, !rid.isEmpty {
                info["songmid"] = rid
            }

            Diagnostics.log("音源检测", "\(script.name) 试 \(cap.key) 样本=\(sampleTitle) 音质=\(grade)")

            // 真正发请求那一步
            var fire: (([String: Any], String) -> Void)!
            fire = { payload, grade in
                var platformSettled = false
                let once: (String?, String?) -> Void = { url, message in
                    guard !platformSettled, !run.settled else { return }
                    platformSettled = true
                    if let url, !url.isEmpty {
                        run.trials.append(.init(platform: cap.key, ok: true, message: nil))
                        finish(url, nil)
                    } else {
                        // 单家失败不算这条源失败，换下一家接着试
                        run.trials.append(.init(platform: cap.key, ok: false, message: message))
                        step(index + 1)
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 9) {
                    once(nil, "9 秒没有返回")
                }
                sandbox.requestMusicURL(source: cap.key,
                                        musicInfo: payload,
                                        quality: grade,
                                        completion: once)
            }

            // 聚合源（墨澜这类）只认「歌曲 ID」，给歌名它一秒就回「无法获取歌曲ID」；
            // 跨平台检测时手里没有这一家的 ID，先用搜索接口换一个出来再请求，
            // 否则整条源会被一个「缺 ID」判成不可用，可它其实好好的
            let needsID = (info["songmid"] as? String ?? "").isEmpty
            if needsID, let resolver = self.songIDResolver {
                let title = info["name"] as? String ?? "稻香"
                let singer = info["singer"] as? String ?? "周杰伦"
                var idSettled = false
                resolver(cap.key, title, singer) { id in
                    guard !idSettled, !run.settled else { return }
                    idSettled = true
                    if let id, !id.isEmpty {
                        info["songmid"] = id
                        Diagnostics.log("音源检测", "\(script.name) 补到 \(cap.key) 的 id=\(id)")
                    }
                    fire(info, grade)
                }
                // 5 秒补不到 ID 就照原样再试一次，别把检测卡在这儿
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                    guard !idSettled else { return }
                    idSettled = true
                    fire(info, grade)
                }
                return
            }

            fire(info, grade)
        }
        step(0)
    }

    /// 一次检测里跨平台轮询的共享状态：闭包里要能看到「已经出结论了没有」
    private final class DiagnosisRun {
        var trials: [SourceTestReport.PlatformTrial] = []
        var settled = false
    }

    private func sourceInterval(_ seconds: Double?) -> String {
        guard let seconds, seconds > 0 else { return "3:43" }
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private func runAttempts(_ attempts: [(String, String)],
                             index: Int,
                             musicInfo: [String: Any],
                             errors: [String],
                             origin: String,
                             resolved: Set<String> = [],
                             hasWaited: Bool = false,
                             completion: @escaping (String?, String?) -> Void) {
        guard index < attempts.count else {
            let tail = errors.suffix(3).joined(separator: " / ")
            completion(nil, tail.isEmpty ? "所有音源都失败了" : tail)
            return
        }

        let (platform, grade) = attempts[index]
        var info = musicInfo
        info["source"] = platform

        // 跨源档先解决一个前提：手上的 songmid 是原平台的 id，拿去目标平台查必然查不到，
        // 脚本就会退回「按歌名自己搜、自己取第一条」这条最危险的路。
        // 2026-12-25 实测：网易云搜「晴天」前 30 条没有一条周杰伦原版，第一条是
        // 「晴天 (原唱 周杰伦) / RyaVocal」这种打扮成原曲的翻唱；搜「七里香」，
        // 排头是「七里香 (女声版)」「七里香 (MV版)」。脚本取第一条，就是把翻唱当正片放。
        // 所以跨源之前，先用我们自己的搜索把「目标平台上哪一首才是这首」定下来：
        // 歌名主体相等、歌手对得上、时长差 5 秒内、不带翻版词。定不下来就跳过这一档——
        // 宁可这首没声音，也不拿别人的翻版顶上。
        if platform != origin, !resolved.contains(platform) {
            let name = (musicInfo["name"] as? String) ?? ""
            let singer = (musicInfo["singer"] as? String) ?? ""
            crossResolveID(platform: platform,
                           name: name,
                           singer: singer,
                           interval: musicInfo["interval"] as? String) { [weak self] mid in
                guard let self else { return }
                if let mid, !mid.isEmpty {
                    var fixed = musicInfo
                    fixed["songmid"] = mid
                    self.runAttempts(attempts, index: index, musicInfo: fixed,
                                     errors: errors, origin: origin,
                                     resolved: resolved.union([platform]),
                                     hasWaited: hasWaited, completion: completion)
                } else {
                    self.runAttempts(attempts, index: index + 1, musicInfo: musicInfo,
                                     errors: errors + ["\(platform) 里找不到同一首"],
                                     origin: origin, resolved: resolved,
                                     hasWaited: hasWaited, completion: completion)
                }
            }
            return
        }

        let list = orderedSandboxes(for: platform)

        // 脚本加载是异步的，首次还没就绪时等一拍
        if list.isEmpty && !isLoaded && !hasWaited {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.runAttempts(attempts, index: index, musicInfo: musicInfo,
                                  errors: errors, origin: origin, resolved: resolved,
                                  hasWaited: true, completion: completion)
            }
            return
        }

        guard !list.isEmpty else {
            notePlatformFailure(platform)
            runAttempts(attempts, index: index + 1, musicInfo: musicInfo,
                        errors: errors + ["\(platform) 没有可用脚本"],
                        origin: origin, resolved: resolved,
                        hasWaited: hasWaited, completion: completion)
            return
        }

        attempt(list, index: 0, source: platform, musicInfo: info, quality: grade, errors: []) { [weak self] url, message in
            guard let self else { return }
            if let url, !url.isEmpty {
                self.notePlatformSuccess(platform)
                self.lastMessage = nil
                completion(url, nil)
            } else {
                // 失败记账不在这一层：一首歌在 tx 上要走 flac / 320k / 128k 三档，
                // 逐档记的话一首冷门歌就能把整个平台打进 10 分钟冷却，
                // 之后所有 QQ 歌都先去问酷我 —— 那是反的。统一在 resolveMusicURL 的最终结果里记。
                self.runAttempts(attempts, index: index + 1, musicInfo: musicInfo,
                                 errors: errors + ["\(platform)/\(grade)：\(message ?? "失败")"],
                                 origin: origin, resolved: resolved,
                                 hasWaited: hasWaited, completion: completion)
            }
        }
    }

    /// 跨平台兜底前，把「目标平台上到底哪一首是这首」定下来，返回那首的 songmid。
    /// 对不上就返回 nil，让调用方跳过这一档，不许退化成「按歌名取第一条」。
    private func crossResolveID(platform: String,
                                name: String,
                                singer: String,
                                interval: String?,
                                completion: @escaping (String?) -> Void) {
        let target: MusicSearchService.Platform
        switch platform {
        case "wy": target = .netease
        case "tx": target = .qq
        default:
            completion(nil)
            return
        }

        let wantCore = PlayerEngine.titleCore(name)
        let wantSinger = Self.singerKey(singer)
        guard !wantCore.isEmpty, !wantSinger.isEmpty else {
            // 连歌名或歌手都没有，就没法证明是同一首，不跨
            completion(nil)
            return
        }

        var seconds: Int?
        if let interval {
            let parts = interval.split(separator: ":")
            if parts.count == 2, let m = Int(parts[0]), let s = Int(parts[1]) {
                seconds = m * 60 + s
            }
        }

        let keyword = "\(name) \(singer)"
        MusicSearchService.shared.search(keyword: keyword, limit: 30, platform: target) { results, _ in
            var best: (mid: String, delta: Int)?
            for song in results ?? [] {
                guard let mid = song.songmid, !mid.isEmpty else { continue }
                // 翻版、伴奏、纯音乐、倍速、MV 版整类不收（词表见 SongNoise）
                guard !SongNoise.isNoisy(title: song.title, artist: song.artist) else { continue }
                guard PlayerEngine.titleCore(song.title) == wantCore else { continue }
                let gotSinger = Self.singerKey(song.artist)
                guard !gotSinger.isEmpty,
                      gotSinger.contains(wantSinger) || wantSinger.contains(gotSinger) else { continue }

                var delta = 0
                if let seconds, song.duration > 0 {
                    delta = abs(seconds - Int(song.duration.rounded()))
                    // 跨源阈值 5 秒：同一首在两家平台上时长差一般不超过 2 秒，
                    // 差 5 秒以上基本是另一个版本（前奏重制的、剪辑过的）
                    guard delta <= 5 else { continue }
                }
                // 歌手完全相等比「包含」可信得多：「小半 / 冯俊涛 / 张豪 / 陈粒粒」
                // 归一之后也含「陈粒」，但那不是陈粒唱的那一版。
                // 给包含匹配记 3 秒罚分，让完全相等的那条排前面（只影响同分时的取舍）
                if gotSinger != wantSinger { delta += 3 }
                // 原始标题和我们要的字面一致，比「括号抹平后一致」可信得多。
                // QQ 网关的搜索结果不带时长，「消愁 (Live)」「烟火里的尘埃 (2014北京火星演唱会)」
                // 这种抹平后和正版一模一样的条目，只能靠原文差异和词表挡住
                if song.title != name { delta += 2 }
                if best == nil || delta < best!.delta { best = (mid, delta) }
            }
            completion(best?.mid)
        }
    }

    /// 歌手名归一：去掉分隔符和空格，「周杰伦 / 杨瑞代」能和「周杰伦」对上
    private static func singerKey(_ raw: String) -> String {
        var text = raw.lowercased()
        for token in ["/", "&", "、", "，", ",", "feat.", "feat", "ft.", "with", " ", "　"] {
            text = text.replacingOccurrences(of: token, with: "")
        }
        return text
    }

    private func orderedSandboxes(for source: String) -> [JSSandbox] {
        var seen = Set<String>()
        var ids = capabilities(for: source).map { $0.scriptID }
        ids = ids.filter { seen.insert($0).inserted }
        let order = preferredIDs(for: source)
        func rank(_ id: String) -> Int {
            // 撞过加密档（.mgg/.mflac）的脚本往后放：它这一家仍然可能
            // 对别的平台有用，但在这个平台上它给不出能播的地址
            let cipherHits = encryptedScriptHits["\(id)|\(source)"] ?? 0
            let base = order.firstIndex(of: id) ?? order.count
            return cipherHits * 10 + base
        }
        ids.sort { a, b in
            let ra = rank(a)
            let rb = rank(b)
            if ra != rb { return ra < rb }
            return a < b
        }
        return ids.compactMap { sandboxes[$0] }
    }

    /// 某平台先试哪个脚本。
    ///
    /// 2026-12-25 全平台统一：内置严格版排第一，墨澜降兜底。
    /// 以前非 QQ 平台是墨澜在前，而墨澜的做法是「拿歌名去各家第三方解析站搜一圈」，
    /// 既不校验歌手、也不看码率——搜《晴天》能回一首盗录翻唱，App 拿到地址就当成功播了。
    /// 老板的原话是「播的都是什么鬼，根本就不是我想搜的那首，全是噪音」。
    /// 内置 v12 在网易云按歌曲 ID 要正版直链、在酷我按自家 rid 直取，ID 对就不可能换人；
    /// 它三条链路彻底拿不到时才让墨澜试。
    /// （另一条实测：QQ 在内置源上走酷我 CDN 给明文 m4a，本来就该它先。）
    private func preferredIDs(for source: String) -> [String] {
        return ["bundled-source.js", "molan-source.js"]
    }

    /// 「这个脚本在这个平台上给的是加密档」的命中次数
    private var encryptedScriptHits: [String: Int] = [:]

    private func noteEncryptedHit(scriptID: String?, source: String) {
        guard let scriptID, !scriptID.isEmpty else { return }
        let key = "\(scriptID)|\(source)"
        let hits = (encryptedScriptHits[key] ?? 0) + 1
        encryptedScriptHits[key] = hits
        if hits == 1 {
            Diagnostics.error("音源脚本", "\(scriptID) 在 \(source) 上给的是加密档，之后排到最后")
        }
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
                                    quality: quality) { [weak self] url, message in
            guard let self else { return }
            if let url, !url.isEmpty {
                self.lastMessage = nil
                // 记下这一单是谁接的：播放页要显示「豆包定制 · 酷我」而不是「原源直出」
                self.lastServedBy = self.displayName(for: list[index])
                completion(url, nil)
            } else {
                let text = message ?? "未知错误"
                if text.contains("加密档") {
                    self.noteEncryptedHit(scriptID: self.scriptID(for: list[index]), source: source)
                }
                self.attempt(list,
                             index: index + 1,
                             source: source,
                             musicInfo: musicInfo,
                             quality: quality,
                             errors: errors + [text],
                             completion: completion)
            }
        }
    }

    /// 反查某个沙盒是哪个脚本文件（沙盒本身不记文件名，排序表才对得上）
    private func scriptID(for sandbox: JSSandbox) -> String? {
        sandboxes.first { $0.value === sandbox }?.key
    }

    /// 沙盒 → 脚本自报的 `@name`。反查不到就返回 nil，显示层退回只写来源。
    private func displayName(for sandbox: JSSandbox) -> String? {
        guard let id = scriptID(for: sandbox) else { return nil }
        let name = scripts.first { $0.id == id }?.name ?? ""
        return name.isEmpty ? nil : name
    }
}

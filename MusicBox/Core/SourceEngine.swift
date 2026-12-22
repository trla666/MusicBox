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

    /// 内置脚本：首启写入沙盒一次，用户手动删掉后不再强行塞回去
    private static let bundledScripts: [(resource: String, fileName: String)] = [
        ("feichangdao", "feichangdao.js"),
        ("bundled-source", "doubao-aggregate.js")
    ]

    private static let bundledInstalledKey = "trla.bundledScripts.v2"

    private func installBundledScriptIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: Self.bundledInstalledKey) else { return }
        for item in Self.bundledScripts {
            let target = sourcesDir.appendingPathComponent(item.fileName)
            if !FileManager.default.fileExists(atPath: target.path),
               let bundled = Bundle.main.url(forResource: item.resource, withExtension: "js") {
                try? FileManager.default.copyItem(at: bundled, to: target)
            }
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

    /// 从网络链接下载脚本并安装
    func importScriptFromURL(_ address: String, completion: @escaping (Bool, String?) -> Void) {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            completion(false, "链接无效，需要 http/https 开头")
            return
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
                         forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: request) { [weak self] data, _, error in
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

                var fileName = url.lastPathComponent
                if fileName.isEmpty || !fileName.lowercased().hasSuffix(".js") {
                    let base = fileName.isEmpty ? "remote-source" : (fileName as NSString).deletingPathExtension
                    fileName = base + ".js"
                }
                if self.installScript(text: text, fileName: fileName) {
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

    /// 解析播放地址：原平台 → 酷我 → 原平台降档 → 酷我降档 → QQ → 酷狗
    /// 只跑有必要的几次，避免一次点播等太久
    func resolveMusicURL(source: String,
                         musicInfo: [String: Any],
                         quality: String = "320k",
                         completion: @escaping (String?, String?) -> Void) {
        let topGrade = quality == "flac" ? "flac" : "320k"
        var attempts: [(String, String)] = [(source, topGrade), ("kw", topGrade), (source, "128k")]
        for key in ["kw", "tx", "kg"] where key != source {
            attempts.append((key, "128k"))
        }
        if source != "tx" { attempts.append(("tx", topGrade)) }

        var seen = Set<String>()
        var unique: [(String, String)] = []
        for item in attempts {
            let key = item.0 + "|" + item.1
            if seen.insert(key).inserted { unique.append(item) }
        }

        // 兜底：脚本回调丢失时也不能让界面一直转圈
        var settled = false
        let once: (String?, String?) -> Void = { url, message in
            guard !settled else { return }
            settled = true
            completion(url, message)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 14) {
            once(nil, "音源脚本没在 14 秒内返回结果")
        }
        runAttempts(unique, index: 0, musicInfo: musicInfo, errors: [], completion: once)
    }

    /// 只测某一个脚本，用来在音源管理页验证这个源到底还活着没有
    func testScript(_ script: SourceScript,
                    completion: @escaping (String?, String?) -> Void) {
        guard let sandbox = sandboxes[script.id] else {
            completion(nil, "脚本没有加载成功")
            return
        }
        let caps = capabilities.filter { $0.scriptID == script.id }
        guard let cap = caps.first else {
            completion(nil, "这个脚本没有上报可用平台")
            return
        }
        let grade = cap.qualities.first(where: { $0 == "320k" }) ?? cap.qualities.first ?? "128k"
        let info: [String: Any] = [
            "name": "稻香",
            "singer": "周杰伦",
            "albumName": "魔杰座",
            "songmid": "",
            "source": cap.key,
            "interval": "3:43"
        ]
        Diagnostics.log("音源测试", "\(script.name) 平台=\(cap.key) 音质=\(grade)")

        var settled = false
        let once: (String?, String?) -> Void = { url, message in
            guard !settled else { return }
            settled = true
            if let url, !url.isEmpty {
                Diagnostics.ok("音源测试", "\(script.name) → \(url.prefix(64))")
            } else {
                Diagnostics.error("音源测试", "\(script.name) → \(message ?? "空")")
            }
            completion(url, message)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
            once(nil, "12 秒没有返回")
        }
        sandbox.requestMusicURL(source: cap.key,
                                musicInfo: info,
                                quality: grade,
                                completion: once)
    }

    private func runAttempts(_ attempts: [(String, String)],
                             index: Int,
                             musicInfo: [String: Any],
                             errors: [String],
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

        let list = orderedSandboxes(for: platform)

        // 脚本加载是异步的，首次还没就绪时等一拍
        if list.isEmpty && !isLoaded && !hasWaited {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.runAttempts(attempts, index: index, musicInfo: musicInfo,
                                  errors: errors, hasWaited: true, completion: completion)
            }
            return
        }

        guard !list.isEmpty else {
            runAttempts(attempts, index: index + 1, musicInfo: musicInfo,
                        errors: errors + ["\(platform) 没有可用脚本"],
                        hasWaited: hasWaited, completion: completion)
            return
        }

        attempt(list, index: 0, source: platform, musicInfo: info, quality: grade, errors: []) { [weak self] url, message in
            guard let self else { return }
            if let url, !url.isEmpty {
                self.lastMessage = nil
                completion(url, nil)
            } else {
                self.runAttempts(attempts, index: index + 1, musicInfo: musicInfo,
                                 errors: errors + ["\(platform)/\(grade)：\(message ?? "失败")"],
                                 hasWaited: hasWaited, completion: completion)
            }
        }
    }

    private func orderedSandboxes(for source: String) -> [JSSandbox] {
        var seen = Set<String>()
        var ids = capabilities(for: source).map { $0.scriptID }
        ids = ids.filter { seen.insert($0).inserted }
        ids.sort { a, b in
            let ap = preferredIDs.contains(a)
            let bp = preferredIDs.contains(b)
            if ap != bp { return ap }
            return a < b
        }
        return ids.compactMap { sandboxes[$0] }
    }

    /// 实测可用率高的脚本，优先尝试
    private var preferredIDs: Set<String> {
        ["feichangdao.js"]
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
                completion(url, nil)
            } else {
                self.attempt(list,
                             index: index + 1,
                             source: source,
                             musicInfo: musicInfo,
                             quality: quality,
                             errors: errors + [message ?? "未知错误"],
                             completion: completion)
            }
        }
    }
}

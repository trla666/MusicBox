import Foundation
import UIKit

/// 全局诊断日志。
/// 目的：出问题时不用靠截图猜，直接把一条时间线交给开发者。
/// 落盘位置 Documents/diagnostics/run.log，可在「文件」App 里拷出来。
final class Diagnostics {

    static let shared = Diagnostics()

    /// 一次运行的内存缓冲，方便 UI 直接展示
    private(set) var lines: [String] = []
    private let maxLines = 1200
    private let lock = NSLock()

    let directory: URL
    let logURL: URL
    let crashURL: URL
    let stateURL: URL

    private var logHandle: FileHandle?
    private var sessionID = ""

    /// 上一次会话有没有正常收尾。崩了 / 被系统杀掉时这里会是 true，
    /// 用来在诊断页直接告诉用户「上次是不正常退出」，不用他自己回忆。
    private(set) var previousSessionAbnormal = false
    private(set) var previousSessionID = ""

    private init() {
        let docs = AppPaths.documentsDir
        directory = docs.appendingPathComponent("diagnostics", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        logURL = directory.appendingPathComponent("run.log")
        crashURL = directory.appendingPathComponent("crash.log")
        stateURL = directory.appendingPathComponent("state.json")

        sessionID = Self.makeSessionID()
        loadExitState()

        rotateIfNeeded()
        if !FileManager.default.fileExists(atPath: logURL.path) {
            FileManager.default.createFile(atPath: logURL.path, contents: nil)
        }
        logHandle = try? FileHandle(forWritingTo: logURL)
        logHandle?.seekToEndOfFile()

        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let system = UIDevice.current.systemVersion
        let model = UIDevice.current.model

        write("========== 会话 \(sessionID) 开始 ==========")
        write("Trla \(version) (\(build))  iOS \(system)  \(model)  \(Self.nowText())")
        if previousSessionAbnormal {
            write("[启动] ⚠️ 上次会话 \(previousSessionID) 没有正常退出")
        }

        // 先把自己标成「没正常收尾」，正常退到后台时再改成 clean
        saveExitState(clean: false)

        installCrashHandlers()
    }

    // MARK: - 对外记录

    /// 普通日志
    static func log(_ tag: String, _ message: String) {
        shared.write("[\(tag)] \(message)")
    }

    /// 错误日志，带醒目前缀，便于在 UI 里高亮
    static func error(_ tag: String, _ message: String) {
        shared.write("[\(tag)] ❌ \(message)")
    }

    /// 成功日志
    static func ok(_ tag: String, _ message: String) {
        shared.write("[\(tag)] ✅ \(message)")
    }

    private func write(_ text: String) {
        let line = "\(Self.nowText()) \(text)\n"
        // 「详细诊断」没开时只留一小段在内存里（崩了还能看到现场），一个字节都不写盘。
        // 这是刻意的：日常主力机上不该一直在写文件，也不该把歌名、搜索词往磁盘上留。
        let persist = DiagnosticsPerf.shared.isRecording
        lock.lock()
        lines.append(line)
        let cap = persist ? maxLines : 200
        if lines.count > cap {
            lines.removeFirst(lines.count - cap)
        }
        if persist, let data = line.data(using: .utf8) {
            logHandle?.write(data)
        }
        lock.unlock()
    }

    /// 打开「详细诊断」时补一条分界线：把会话头和小结需要的环境信息落进去，
    /// 并把关着的时候攒在内存里的那几行一起补写进文件（不然开完记录看不到刚才是怎么进来的）。
    func beginRecordingSession() {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        lock.lock()
        let pendingCount = min(200, lines.count)
        let pending = lines.suffix(200).joined()
        lock.unlock()

        var head = "========== 开始详细记录 \(Self.nowText()) ==========\n"
        head += "Trla \(version) (\(build))  iOS \(UIDevice.current.systemVersion)  \(UIDevice.current.model)\n"
        if previousSessionAbnormal {
            head += "[启动] ⚠️ 上次会话 \(previousSessionID) 没有正常退出\n"
        }
        if !pending.isEmpty {
            head += "--- 开记录之前的最后 \(pendingCount) 行 ---\n" + pending
        }
        if let data = head.data(using: .utf8) {
            lock.lock()
            logHandle?.write(data)
            lock.unlock()
        }
    }

    func endRecordingSession() {
        lock.lock()
        defer { lock.unlock() }
        logHandle?.write("========== 停止详细记录 \(Self.nowText()) ==========\n".data(using: .utf8) ?? Data())
    }

    /// 崩溃现场：不碰磁盘，只读内存里最近几行。
    /// 用 try() 而不是 lock()：崩在半路时可能正持着锁，这时候不能把主线程再挂死。
    static func recentTextForCrash(_ count: Int) -> String {
        guard shared.lock.try() else { return "" }
        defer { shared.lock.unlock() }
        guard !shared.lines.isEmpty else { return "" }
        return "\n--- 崩溃前最近 \(min(count, shared.lines.count)) 行 ---\n" + shared.lines.suffix(count).joined()
    }

    /// 日志文件当前多大，给设置页显示
    var logBytes: Int {
        let attrs = try? FileManager.default.attributesOfItem(atPath: logURL.path)
        return (attrs?[.size] as? NSNumber)?.intValue ?? 0
    }

    var logSizeText: String {
        let bytes = logBytes
        if bytes < 1024 { return "\(bytes) B" }
        if bytes < 1024 * 1024 { return String(format: "%.1f KB", Double(bytes) / 1024) }
        return String(format: "%.1f MB", Double(bytes) / 1024 / 1024)
    }

    // MARK: - 导出

    /// 本次会话（内存）
    func sessionText() -> String {
        lock.lock()
        defer { lock.unlock() }
        return lines.joined()
    }

    /// 完整导出：上次运行 + 本次运行 + 崩溃记录
    func exportText() -> String {
        var parts: [String] = []
        parts.append("### Trla 诊断导出  \(Self.nowText())")
        parts.append("### 会话 \(sessionID)")
        parts.append("")
        parts.append("--- 崩溃记录 ---")
        if let crash = try? String(contentsOf: crashURL, encoding: .utf8), !crash.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append(String(crash.suffix(6000)))
        } else {
            parts.append("(无崩溃记录)")
        }
        parts.append("")
        parts.append("--- 运行日志 ---")
        if let log = try? String(contentsOf: logURL, encoding: .utf8) {
            parts.append(String(log.suffix(60000)))
        } else {
            parts.append(sessionText())
        }
        return parts.joined(separator: "\n")
    }

    /// 清空：运行日志、上一轮日志、崩溃记录一起删，性能统计也归零。
    /// 老板要的是「一键删干净」，所以不跟用户玩「只清本次」那套。
    func clear() {
        lock.lock()
        lines.removeAll()
        lock.unlock()
        logHandle?.closeFile()
        try? FileManager.default.removeItem(at: logURL)
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("run.old.log"))
        try? FileManager.default.removeItem(at: crashURL)
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        logHandle = (try? FileHandle(forWritingTo: logURL))
        logHandle?.seekToEndOfFile()
        DiagnosticsPerf.shared.reset()
        // 删了 crash.log 之后旧 fd 指向的是已经没名字的 inode，
        // 之后真崩了会写进虚空，所以这里重开一个
        reopenCrashFile()
        write("========== 日志已清空，会话 \(sessionID) ==========")
    }

    private func reopenCrashFile() {
        if crashFD >= 0 {
            _ = Darwin.close(crashFD)
        }
        crashFD = Darwin.open(crashURL.path, O_WRONLY | O_CREAT | O_APPEND, 0o644)
    }

    // MARK: - 退出状态

    private struct ExitState: Codable {
        var session: String
        var clean: Bool
        var startedAt: Double
    }

    private func loadExitState() {
        guard let data = try? Data(contentsOf: stateURL),
              let state = try? JSONDecoder().decode(ExitState.self, from: data) else { return }
        previousSessionID = state.session
        previousSessionAbnormal = !state.clean
    }

    private func saveExitState(clean: Bool) {
        let state = ExitState(session: sessionID, clean: clean, startedAt: Date().timeIntervalSince1970)
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: stateURL)
        }
    }

    /// App 正常退到后台时调，下次启动就不会误报「异常退出」
    func markCleanExit() {
        saveExitState(clean: true)
    }

    // MARK: - 给用户看的摘要（人话，不是日志）

    struct Issue: Identifiable {
        let id: String
        let tag: String
        let message: String
        var count: Int
        var lastAt: String
    }

    struct Health {
        var headline: String
        var detail: String
        var ok: Bool
    }

    /// 把 ❌ 行按「标签 + 消息」聚合。同一条错误刷 50 次只算一条，避免用户被刷屏吓到
    func issues() -> [Issue] {
        lock.lock()
        let snapshot = lines
        lock.unlock()

        var map: [String: Issue] = [:]
        for raw in snapshot {
            guard let errRange = raw.range(of: "❌") else { continue }
            let head = String(raw[..<errRange.lowerBound])
            let tail = String(raw[errRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)

            var tag = "其他"
            if let open = head.lastIndex(of: "["), let close = head.lastIndex(of: "]"), open < close {
                tag = String(head[head.index(after: open)..<close])
            }
            let time = String(head.prefix(18)).trimmingCharacters(in: .whitespaces)
            let key = tag + "|" + tail

            if var item = map[key] {
                item.count += 1
                item.lastAt = time
                map[key] = item
            } else {
                map[key] = Issue(id: key, tag: tag, message: tail, count: 1, lastAt: time)
            }
        }
        return map.values.sorted { $0.count > $1.count }
    }

    var errorCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return lines.filter { $0.contains("❌") }.count
    }

    /// 一句话状态：用户不用懂日志，也能知道现在到底有没有事
    func health() -> Health {
        let list = issues()
        let errors = errorCount

        if previousSessionAbnormal && errors == 0 {
            return Health(headline: "上次没有正常退出",
                          detail: "上次会话 \(previousSessionID) 没来得及收尾，可能是崩溃或被系统杀掉。日志已经在里面了，直接发给我就能查。",
                          ok: false)
        }

        if errors == 0 {
            return Health(headline: "目前没记录到问题",
                          detail: "这次启动到现在没有错误。真出问题时，点下面你现在遇到的情况，我这边就能看到现场。",
                          ok: true)
        }

        let top = list.prefix(2).map { "\($0.tag)：\($0.message)（\($0.count) 次）" }.joined(separator: "；")
        return Health(headline: "记录到 \(errors) 条错误，集中在 \(list.count) 处",
                      detail: top,
                      ok: false)
    }

    /// 用户点一个「我遇到的情况」，这里把现场打包成一段能直接粘出来的文字。
    /// 目标：他不用描述、不用解释术语，我也能拿到该拿的全部上下文。
    func feedbackText(kind: String) -> String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        var parts: [String] = []

        parts.append("【Trla 问题反馈】")
        parts.append("问题：\(kind)")
        parts.append("版本：\(version) (\(build))")
        parts.append("机型：\(UIDevice.current.model)  iOS \(UIDevice.current.systemVersion)")
        let exitText = previousSessionAbnormal ? "异常（\(previousSessionID)）" : "正常"
        parts.append("时间：\(Self.nowText())")
        parts.append("上次退出：\(exitText)")
        parts.append("错误条数：\(errorCount)")

        let top = issues().prefix(5)
        if !top.isEmpty {
            parts.append("")
            parts.append("—— 主要错误（按次数） ——")
            for (index, item) in top.enumerated() {
                parts.append("\(index + 1). [\(item.tag)] \(item.message)  ×\(item.count)  最近 \(item.lastAt)")
            }
        }

        parts.append("")
        parts.append("—— 最近 60 行日志 ——")
        lock.lock()
        let tail = lines.suffix(60).joined()
        lock.unlock()
        parts.append(tail)

        parts.append("")
        parts.append("—— 崩溃记录 ——")
        if let crash = try? String(contentsOf: crashURL, encoding: .utf8),
           !crash.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append(String(crash.suffix(3000)))
        } else {
            parts.append("(无)")
        }

        return parts.joined(separator: "\n")
    }

    // MARK: - 内部

    /// 日志轮转：过了 5 MB 就把旧的挪成 run.old.log（两份留着够回溯），
    /// 上一轮超过 7 天就自动删掉——开详细记录时一天可能几 MB，不设上限会一直涨。
    private func rotateIfNeeded() {
        // ① 上一轮太老就扔
        let old = directory.appendingPathComponent("run.old.log")
        if let attrs = try? FileManager.default.attributesOfItem(atPath: old.path),
           let modified = attrs[.modificationDate] as? Date,
           Date().timeIntervalSince(modified) > 7 * 24 * 3600 {
            try? FileManager.default.removeItem(at: old)
        }

        // ② 本轮太大就轮转
        let attrs = try? FileManager.default.attributesOfItem(atPath: logURL.path)
        let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
        guard size > 5_000_000 else { return }
        try? FileManager.default.removeItem(at: old)
        try? FileManager.default.moveItem(at: logURL, to: old)
    }

    private static func nowText() -> String {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm:ss.SSS"
        return f.string(from: Date())
    }

    private static func makeSessionID() -> String {
        let f = DateFormatter()
        f.dateFormat = "MMdd-HHmmss"
        return f.string(from: Date())
    }

    // MARK: - 崩溃捕获

    private func installCrashHandlers() {
        let fd = open(crashURL.path, O_WRONLY | O_CREAT | O_APPEND, 0o644)
        crashFD = fd

        NSSetUncaughtExceptionHandler { exception in
            let text = "\n[崩溃] \(exception.name.rawValue)\n\(exception.reason ?? "")\n\(exception.callStackSymbols.joined(separator: "\n").prefix(4000))\n"
            Diagnostics.appendCrash(text)
            // 内存里的最后几十行就是现场：详细记录关着的时候磁盘上没有日志，只有这里有
            Diagnostics.appendCrash(Diagnostics.recentTextForCrash(80))
        }

        for sig in [SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGPIPE] {
            signal(sig, trlaSignalHandler)
        }
    }

    static func appendCrash(_ text: String) {
        guard crashFD >= 0 else { return }
        if let data = text.data(using: .utf8) {
            data.withUnsafeBytes { raw in
                if let base = raw.baseAddress {
                    _ = Darwin.write(crashFD, base, raw.count)
                }
            }
        }
    }
}

// 崩溃时只做最安全的事：往已打开的 fd 写常量字符串
nonisolated(unsafe) private var crashFD: Int32 = -1

private func trlaSignalHandler(_ sig: Int32) {
    let text: StaticString
    switch sig {
    case SIGABRT: text = "\n[崩溃] signal SIGABRT\n"
    case SIGSEGV: text = "\n[崩溃] signal SIGSEGV\n"
    case SIGBUS: text = "\n[崩溃] signal SIGBUS\n"
    case SIGILL: text = "\n[崩溃] signal SIGILL\n"
    case SIGFPE: text = "\n[崩溃] signal SIGFPE\n"
    default: text = "\n[崩溃] signal 其它\n"
    }
    if crashFD >= 0 {
        text.withUTF8Buffer { buf in
            if let base = buf.baseAddress {
                _ = Darwin.write(crashFD, base, buf.count)
            }
        }
    }
    signal(sig, SIG_DFL)
    raise(sig)
}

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

    private var logHandle: FileHandle?
    private var sessionID = ""

    private init() {
        let docs = AppPaths.documentsDir
        directory = docs.appendingPathComponent("diagnostics", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        logURL = directory.appendingPathComponent("run.log")
        crashURL = directory.appendingPathComponent("crash.log")

        sessionID = Self.makeSessionID()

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
        lock.lock()
        lines.append(line)
        if lines.count > maxLines {
            lines.removeFirst(lines.count - maxLines)
        }
        if let data = line.data(using: .utf8) {
            logHandle?.write(data)
        }
        lock.unlock()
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

    func clear() {
        lock.lock()
        lines.removeAll()
        lock.unlock()
        try? FileManager.default.removeItem(at: logURL)
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        logHandle?.closeFile()
        logHandle = (try? FileHandle(forWritingTo: logURL))
        logHandle?.seekToEndOfFile()
        write("========== 日志已清空，会话 \(sessionID) ==========")
    }

    // MARK: - 内部

    private func rotateIfNeeded() {
        let attrs = try? FileManager.default.attributesOfItem(atPath: logURL.path)
        let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
        guard size > 900_000 else { return }
        let old = directory.appendingPathComponent("run.old.log")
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

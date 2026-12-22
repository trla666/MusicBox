import SwiftUI
import UIKit

/// 音源可用性检测：把「搜索能不能通、取链能不能出地址、歌词能不能拿」逐个跑一遍，
/// 让用户和我都不用再靠猜「到底是源死了还是我网不好」。
final class SourceHealthChecker: ObservableObject {

    enum Phase {
        case idle, running, ok, warn, fail
    }

    struct Item: Identifiable {
        let id: String
        let name: String
        let note: String
        var phase: Phase = .idle
        var detail: String = "未检测"
        var millis: Int = 0
    }

    @Published private(set) var items: [Item] = [
        Item(id: "wy", name: "网易云 · 搜索", note: "发现页与搜索主力"),
        Item(id: "kw", name: "酷我 · 搜索", note: "跨源换链的基础"),
        Item(id: "kg", name: "酷狗 · 搜索", note: "只搜不播，播放仍换酷我"),
        Item(id: "tx", name: "QQ 音乐 · 搜索", note: "只搜不播，接口可能被收紧"),
        Item(id: "kwurl", name: "酷我 · 直链", note: "能不能真出声，全看这一条"),
        Item(id: "lyric", name: "网易云 · 歌词", note: "滚动歌词与歌词卡"),
    ]

    @Published private(set) var isRunning = false
    @Published private(set) var finishedAt: Date?

    var okCount: Int { items.filter { $0.phase == .ok }.count }
    var failCount: Int { items.filter { $0.phase == .fail }.count }

    private let keyword = "周杰伦"

    func run() {
        guard !isRunning else { return }
        isRunning = true
        finishedAt = nil
        for index in items.indices {
            items[index].phase = .idle
            items[index].detail = "排队中"
            items[index].millis = 0
        }
        step(0, lyricSeed: nil)
    }

    /// 拼成一段纯文本，方便老板直接粘给我
    func report() -> String {
        var lines: [String] = ["【Trla 音源检测】"]
        if let finishedAt {
            lines.append("时间 \(Self.stamp(finishedAt)) · 版本 \(SongInfoSheet.appVersion)")
        }
        for item in items {
            let mark: String
            switch item.phase {
            case .ok: mark = "✅"
            case .warn: mark = "⚠️"
            case .fail: mark = "❌"
            case .running: mark = "…"
            case .idle: mark = "·"
            }
            let ms = item.millis > 0 ? " \(item.millis)ms" : ""
            lines.append("\(mark) \(item.name) — \(item.detail)\(ms)")
        }
        return lines.joined(separator: "\n")
    }

    /// 上次检测距今超过 12 小时才算过期，避免每次进设置都发一轮请求
    static var isStale: Bool {
        let ts = UserDefaults.standard.double(forKey: "trla.health.ts")
        guard ts > 0 else { return true }
        return Date().timeIntervalSince1970 - ts > 12 * 3600
    }

    static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: date)
    }

    // MARK: 逐项跑

    private func step(_ index: Int, lyricSeed: String?) {
        guard index < items.count else {
            isRunning = false
            let now = Date()
            finishedAt = now
            UserDefaults.standard.set(Self.stamp(now), forKey: "trla.health.stamp")
            UserDefaults.standard.set(failCount, forKey: "trla.health.fail")
            UserDefaults.standard.set(now.timeIntervalSince1970, forKey: "trla.health.ts")
            Diagnostics.log("音源检测", "完成：可用 \(okCount) / 失败 \(failCount)")
            return
        }

        let item = items[index]
        items[index].phase = .running
        items[index].detail = "检测中…"
        let start = Date()

        func finish(_ phase: Phase, _ detail: String, seed: String? = nil) {
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            items[index].phase = phase
            items[index].detail = detail
            items[index].millis = ms
            step(index + 1, lyricSeed: seed ?? lyricSeed)
        }

        switch item.id {
        case "wy":
            MusicSearchService.shared.search(keyword: keyword, limit: 5, offset: 0, platform: .netease) { songs, message in
                DispatchQueue.main.async {
                    if let songs, !songs.isEmpty {
                        finish(.ok, "\(songs.count) 首", seed: songs.first?.songmid)
                    } else {
                        finish(.fail, message ?? "没有结果")
                    }
                }
            }

        case "kw":
            MusicSearchService.shared.search(keyword: keyword, limit: 5, offset: 0, platform: .kuwo) { songs, message in
                DispatchQueue.main.async {
                    if let songs, !songs.isEmpty {
                        finish(.ok, "\(songs.count) 首")
                    } else {
                        finish(.fail, message ?? "没有结果")
                    }
                }
            }

        case "kg":
            MusicSearchService.shared.search(keyword: keyword, limit: 5, offset: 0, platform: .kg) { songs, message in
                DispatchQueue.main.async {
                    if let songs, !songs.isEmpty {
                        finish(.ok, "\(songs.count) 首")
                    } else {
                        finish(.fail, message ?? "没有结果")
                    }
                }
            }

        case "tx":
            QQMusicService.shared.search(keyword: keyword, limit: 10) { songs, message in
                DispatchQueue.main.async {
                    if let songs, !songs.isEmpty {
                        let degraded = (message?.contains("精简") ?? false)
                        finish(degraded ? .warn : .ok,
                               degraded ? "\(songs.count) 条（精简接口）" : "\(songs.count) 首")
                    } else {
                        finish(.fail, message ?? "接口不可用")
                    }
                }
            }

        case "kwurl":
            KuwoService.shared.resolveBySong(title: "晴天", artist: "周杰伦", quality: "320k") { url, message in
                DispatchQueue.main.async {
                    if let url, !url.isEmpty {
                        let host = URL(string: url)?.host ?? "已拿到地址"
                        finish(.ok, host)
                    } else {
                        finish(.fail, message ?? "没换到地址")
                    }
                }
            }

        case "lyric":
            let seed = lyricSeed ?? "186016"
            MusicSearchService.shared.fetchLyric(songID: seed) { text in
                DispatchQueue.main.async {
                    if let text, !text.isEmpty {
                        finish(.ok, "\(LRCParser.cached(text).count) 行")
                    } else {
                        finish(.fail, "没取到歌词")
                    }
                }
            }

        default:
            finish(.ok, "跳过")
        }
    }
}

struct SourceHealthView: View {
    @ObservedObject var checker: SourceHealthChecker
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    summaryCard

                    VStack(spacing: 0) {
                        ForEach(Array(checker.items.enumerated()), id: \.element.id) { index, item in
                            row(item)
                            if index < checker.items.count - 1 {
                                Rectangle()
                                    .fill(Trla.w(0.06))
                                    .frame(height: 0.6)
                                    .padding(.leading, 44)
                            }
                        }
                    }
                    .liquidGlass(radius: 18)

                    Text("检测用的是「周杰伦」，每项约 1~3 秒。红色说明这一环现在真的不通，这时候放不出声不是你的问题，是源那边变了。")
                        .font(.system(size: 11))
                        .foregroundStyle(Trla.ink4)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, 4)

                    Button {
                        checker.run()
                    } label: {
                        HStack(spacing: 6) {
                            if checker.isRunning {
                                ProgressView().scaleEffect(0.6).tint(Trla.ink)
                            } else {
                                Image(systemName: "bolt.horizontal.circle")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            Text(checker.isRunning ? "正在检测…" : "重新检测")
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        .foregroundStyle(Trla.ink)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(
                            LinearGradient(colors: [Trla.accent, Trla.accent.opacity(0.82)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(checker.isRunning)

                    Button {
                        UIPasteboard.general.string = checker.report()
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { copied = false }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: copied ? "checkmark.circle.fill" : "doc.on.doc")
                                .font(.system(size: 12, weight: .semibold))
                            Text(copied ? "已复制，直接发我就行" : "复制检测结果")
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        .foregroundStyle(copied ? Trla.accent2 : Trla.ink2)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(Capsule().stroke(Trla.w(0.14), lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                    .disabled(checker.isRunning || checker.finishedAt == nil)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            .background(
                LinearGradient(colors: [Color(red: 0.05, green: 0.05, blue: 0.08),
                                        Color(red: 0.10, green: 0.09, blue: 0.14)],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
            )
            .navigationTitle("音源可用性")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .preferredColorScheme(TrlaAppearance.storedScheme)
        .onAppear {
            if checker.items.allSatisfy({ $0.phase == .idle }) {
                checker.run()
            }
        }
    }

    private var summaryCard: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(badgeColor.opacity(0.16))
                Image(systemName: badgeIcon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(badgeColor)
            }
            .frame(width: 42, height: 42)

            VStack(alignment: .leading, spacing: 3) {
                Text(headline)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Trla.ink)
                Text("可用 \(checker.okCount) · 降级 \(warnCount) · 不通 \(checker.failCount)")
                    .font(.system(size: 11))
                    .foregroundStyle(Trla.ink3)
            }

            Spacer(minLength: 0)
        }
        .padding(13)
        .liquidGlass(radius: 20)
    }

    private var warnCount: Int {
        checker.items.filter { $0.phase == .warn }.count
    }

    private var headline: String {
        if checker.isRunning { return "正在逐个检测…" }
        if checker.finishedAt == nil { return "还没检测" }
        if checker.failCount == 0 { return "音源状态良好" }
        if checker.okCount == 0 { return "所有音源都不通" }
        return "有 \(checker.failCount) 项不通"
    }

    private var badgeColor: Color {
        if checker.isRunning { return Trla.accent2 }
        if checker.finishedAt == nil { return Trla.ink3 }
        if checker.failCount == 0 { return Trla.accent2 }
        return Trla.accent
    }

    private var badgeIcon: String {
        if checker.isRunning { return "arrow.triangle.2.circlepath" }
        if checker.finishedAt == nil { return "questionmark" }
        if checker.failCount == 0 { return "checkmark" }
        return "exclamationmark.triangle.fill"
    }

    private func row(_ item: SourceHealthChecker.Item) -> some View {
        HStack(spacing: 12) {
            statusIcon(item.phase)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Trla.ink)
                Text(item.detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(item.phase == .fail ? Trla.accent : Trla.ink4)
                    .lineLimit(2)
            }

            Spacer(minLength: 6)

            if item.millis > 0 {
                Text("\(item.millis)ms")
                    .font(.system(size: 10))
                    .foregroundStyle(Trla.ink4)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private func statusIcon(_ phase: SourceHealthChecker.Phase) -> some View {
        switch phase {
        case .idle:
            Circle()
                .stroke(Trla.w(0.16), lineWidth: 1)
                .frame(width: 15, height: 15)
        case .running:
            ProgressView().scaleEffect(0.55).frame(width: 15, height: 15)
        case .ok:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 15))
                .foregroundStyle(Trla.accent2)
        case .warn:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 15))
                .foregroundStyle(.orange)
        case .fail:
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 15))
                .foregroundStyle(Trla.accent)
        }
    }
}

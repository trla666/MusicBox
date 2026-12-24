import SwiftUI
import UIKit

/// 诊断中心。
/// 设计目标：用户不用会描述问题 —— 点一下「我现在遇到什么」，这里把版本、机型、
/// 上次退出状态、聚合后的错误、最近日志、崩溃记录全打包好，一键粘给开发者。
struct DiagnosticsView: View {

    @ObservedObject private var tester = SelfTest.shared
    @ObservedObject private var startup = StartupCheck.shared
    @Environment(\.dismiss) private var dismiss

    @State private var health: Diagnostics.Health?
    @State private var pickedKind: String?
    @State private var toastText: String?
    @State private var showLog = false
    @State private var confirmClear = false
    @State private var recording = DiagnosticsPerf.shared.isRecording
    @State private var perfSummary = DiagnosticsPerf.shared.summaryText()

    /// 常见故障，用用户自己的话写，不用术语
    private let problemKinds = [
        "播放不了 / 一直转圈",
        "搜不到歌 / 结果为空",
        "封面不显示",
        "下载失败 / 下不动",
        "闪退 / 突然退出",
        "界面卡顿 / 闪烁",
        "音源脚本报错"
    ]

    var body: some View {
        ZStack {
            Trla.backdrop

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {

                    header

                    statusCard

                    perfBlock

                    startupBlock

                    problemSection

                    selfTestBlock

                    actionBlock

                    footNote

                    Color.clear.frame(height: 20)
                }
                .padding(.top, 8)
            }
        }
        .navigationTitle("诊断")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("完成") { dismiss() }
            }
        }
        .sheet(isPresented: $showLog) {
            NavigationStack { LogTextView() }
        }
        .confirmationDialog("清空所有日志？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清空", role: .destructive) {
                Diagnostics.shared.clear()
                health = Diagnostics.shared.health()
                flash("日志已清空")
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("清掉之后，之前那次崩溃的记录也会一起消失。正常排查时不用清。")
        }
        .trlaToast(toastText)
        .onAppear {
            refreshHealth()
            recording = DiagnosticsPerf.shared.isRecording
            perfSummary = DiagnosticsPerf.shared.summaryText()
        }
        .onChange(of: tester.results.count) { _, _ in refreshHealth() }
        .onChange(of: tester.isRunning) { _, running in
            if !running { refreshHealth() }
        }
    }

    // MARK: - 头部

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("出问题就看这里")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(Trla.ink)
            Text("不用打字描述。下面点一下你遇到的情况，版本、机型、错误、最近日志我全打包好，复制粘给我就行。")
                .font(.system(size: 12.5))
                .foregroundStyle(Trla.w(0.42))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 20)
    }

    // MARK: - 一句话状态

    private var statusCard: some View {
        let item = health ?? Diagnostics.shared.health()
        let tint: Color = item.ok ? Color(red: 0.36, green: 0.86, blue: 0.58) : Color(red: 1.0, green: 0.63, blue: 0.26)

        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: item.ok ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(tint)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 5) {
                Text(item.headline)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(Trla.ink)
                Text(item.detail)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Trla.w(0.52))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(15)
        .background(Trla.w(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(tint.opacity(item.ok ? 0.16 : 0.22), lineWidth: 0.8)
        )
        .padding(.horizontal, 18)
    }

    // MARK: - 详细诊断（卡顿与耗时）

    /// 平时关着：不占帧、不写盘。要查「为什么滑着不顺」的时候才打开。
    /// 关掉之后这儿留的是这一段的小结——不用看日志，看人话就行。
    private var perfBlock: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 6) {
                Text("详细诊断")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Trla.w(0.5))
                Spacer(minLength: 0)
                if recording {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(Color(red: 1.0, green: 0.36, blue: 0.4))
                            .frame(width: 6, height: 6)
                        Text("记录中")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color(red: 1.0, green: 0.36, blue: 0.4))
                    }
                }
            }
            .padding(.horizontal, 20)

            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: $recording) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("记录卡顿、手势与耗时")
                            .font(.system(size: 14.5, weight: .medium))
                            .foregroundStyle(Trla.ink)
                        Text("关着就完全不写盘。用两天再关，小结会出现在这儿。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Trla.w(0.42))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(Color(red: 0.98, green: 0.35, blue: 0.42))
                .onChange(of: recording) { _, on in
                    DiagnosticsPerf.shared.setRecording(on)
                    perfSummary = DiagnosticsPerf.shared.summaryText()
                }

                if recording {
                    Text("开着就别管它，正常听歌就行。关掉时日志会保留，不会清。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Trla.w(0.4))
                        .fixedSize(horizontal: false, vertical: true)
                } else if !perfSummary.isEmpty {
                    Divider().opacity(0.35)
                    Text(perfSummary)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Trla.w(0.62))
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(15)
            .background(Trla.w(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(.horizontal, 18)
        }
    }

    // MARK: - 启动自检

    /// 启动时静默跑的那一遍，结果摊在这儿。
    /// 它不联网、不耗流量，查的是「本地环境有没有坏」——坏了就不用猜为什么播不出来。
    private var startupBlock: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 6) {
                Text("启动自检")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Trla.w(0.5))
                Spacer(minLength: 0)
                if let at = startup.ranAt {
                    Text(at.formatted(date: .omitted, time: .shortened))
                        .font(.system(size: 11))
                        .foregroundStyle(Trla.w(0.3))
                }
            }
            .padding(.horizontal, 20)

            VStack(spacing: 0) {
                if !startup.finished {
                    HStack(spacing: 9) {
                        ProgressView().scaleEffect(0.7)
                        Text("正在查本地环境…")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Trla.w(0.5))
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 13)
                } else {
                    ForEach(Array(startup.items.enumerated()), id: \.element.id) { index, item in
                        HStack(alignment: .top, spacing: 9) {
                            Image(systemName: item.ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(item.ok ? Trla.w(0.32) : Color.orange)
                                .padding(.top, 1)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(Trla.w(0.86))
                                Text(item.detail)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Trla.w(0.46))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 9)

                        if index < startup.items.count - 1 {
                            Divider().overlay(Trla.w(0.06))
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
            .background(Trla.w(0.045), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 18)
        }
    }

    // MARK: - 问题标签

    private var problemSection: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("你现在遇到的是")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Trla.w(0.5))
                .padding(.horizontal, 20)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(problemKinds, id: \.self) { kind in
                    problemChip(kind)
                }
            }
            .padding(.horizontal, 18)
        }
    }

    private func problemChip(_ kind: String) -> some View {
        let active = pickedKind == kind
        return Button {
            pickedKind = kind
            UIPasteboard.general.string = Diagnostics.shared.feedbackText(kind: kind)
            UISelectionFeedbackGenerator().selectionChanged()
            flash("已复制 ✓ 粘给豆包就行")
        } label: {
            HStack(spacing: 7) {
                Image(systemName: active ? "checkmark" : "circle.dashed")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(active ? Trla.bg0.opacity(0.75) : Trla.w(0.34))
                Text(kind)
                    .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                    .foregroundStyle(active ? Trla.bg0.opacity(0.82) : Trla.w(0.86))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                active ? AnyShapeStyle(Trla.ink) : AnyShapeStyle(Trla.w(0.055)),
                in: RoundedRectangle(cornerRadius: 13, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(Trla.w(active ? 0 : 0.08), lineWidth: 0.8)
            )
        }
        .buttonStyle(PressableRow())
    }

    // MARK: - 自检

    private var selfTestBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                tester.run()
            } label: {
                HStack(spacing: 10) {
                    if tester.isRunning {
                        ProgressView().tint(Trla.bg0)
                    } else {
                        Image(systemName: "waveform.path.ecg")
                    }
                    Text(tester.isRunning ? "正在检测…" : "跑一次全链路自检")
                        .font(.system(size: 15.5, weight: .semibold))
                }
                .foregroundStyle(Trla.bg0)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(Trla.ink, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(PressableRow())
            .disabled(tester.isRunning)
            .padding(.horizontal, 18)

            if !tester.summary.isEmpty {
                Text(tester.summary)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(tester.summary.contains("通") ? Color.green : Color.orange)
                    .padding(.horizontal, 20)
            }

            if !tester.results.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(tester.results.enumerated()), id: \.element.id) { index, item in
                        resultRow(item, isLast: index == tester.results.count - 1)
                    }
                }
                .background(Trla.w(0.045), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .padding(.horizontal, 18)
            }
        }
    }

    // MARK: - 操作

    private var actionBlock: some View {
        VStack(spacing: 0) {
            Button {
                let kind = pickedKind ?? "（没选具体问题，只发日志）"
                UIPasteboard.general.string = Diagnostics.shared.feedbackText(kind: kind)
                flash("完整反馈已复制")
            } label: {
                actionRow(icon: "doc.on.doc", title: "复制完整反馈（推荐）")
            }
            .buttonStyle(PressableRow())

            divider

            ShareLink(item: Diagnostics.shared.feedbackText(kind: pickedKind ?? "（未分类）")) {
                actionRow(icon: "square.and.arrow.up", title: "分享 / 发送反馈")
            }

            divider

            Button {
                UIPasteboard.general.string = Diagnostics.shared.exportText()
                flash("原始日志已复制")
            } label: {
                actionRow(icon: "text.alignleft", title: "复制原始日志")
            }
            .buttonStyle(PressableRow())

            divider

            Button { showLog = true } label: {
                actionRow(icon: "magnifyingglass", title: "查看 / 搜索日志")
            }
            .buttonStyle(PressableRow())

            divider

            Button { confirmClear = true } label: {
                actionRow(icon: "trash", title: "清空日志", danger: true)
            }
            .buttonStyle(PressableRow())
        }
        .background(Trla.w(0.045), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 18)
    }

    private var footNote: some View {
        Text("日志在 Documents/diagnostics/，现在 \(Diagnostics.shared.logSizeText)。到 5 MB 自动轮转，上一轮满 7 天自动删。崩溃记录单独存 crash.log，「上次异常退出」也按它判断。")
            .font(.system(size: 11.5))
            .foregroundStyle(Trla.w(0.28))
            .padding(.horizontal, 20)
    }

    // MARK: - 零件

    private var divider: some View {
        Rectangle()
            .fill(Trla.w(0.055))
            .frame(height: 0.5)
            .padding(.leading, 52)
    }

    private func actionRow(icon: String, title: String, danger: Bool = false) -> some View {
        HStack(spacing: 13) {
            Image(systemName: icon)
                .font(.system(size: 15))
                .foregroundStyle(danger ? Color(red: 1, green: 0.42, blue: 0.42) : Trla.w(0.5))
                .frame(width: 24)
            Text(title)
                .font(.system(size: 15))
                .foregroundStyle(danger ? Color(red: 1, green: 0.48, blue: 0.48) : Trla.ink)
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Trla.w(0.2))
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 15)
        .contentShape(Rectangle())
    }

    private func resultRow(_ item: ProbeResult, isLast: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: item.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.system(size: 15))
                .foregroundStyle(item.ok ? Color.green : Color(red: 1, green: 0.35, blue: 0.35))
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(item.title)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Trla.ink)
                    if item.ms > 0 {
                        Text("\(item.ms)ms")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Trla.w(0.3))
                    }
                }
                Text(item.detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Trla.w(item.ok ? 0.42 : 0.6))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 13)
        .overlay(alignment: .bottom) {
            if !isLast {
                Rectangle().fill(Trla.w(0.05)).frame(height: 0.5).padding(.leading, 42)
            }
        }
    }

    // MARK: - 动作

    private func refreshHealth() {
        health = Diagnostics.shared.health()
    }

    private func flash(_ message: String) {
        toastText = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            if toastText == message { toastText = nil }
        }
    }
}

/// 原始日志：可搜索、可只看错误
struct LogTextView: View {

    @Environment(\.dismiss) private var dismiss
    @State private var text: String = ""
    @State private var search = ""
    @State private var onlyErrors = false
    @State private var copied = false

    private var filtered: String {
        guard !text.isEmpty else { return "" }
        var rows = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if onlyErrors {
            rows = rows.filter { $0.contains("❌") || $0.contains("[崩溃]") || $0.contains("⚠️") }
        }
        let query = search.trimmingCharacters(in: .whitespaces)
        if !query.isEmpty {
            rows = rows.filter { $0.localizedCaseInsensitiveContains(query) }
        }
        return rows.joined(separator: "\n")
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $onlyErrors) {
                Text("全部").tag(false)
                Text("只看错误").tag(true)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            ScrollView {
                Text(filtered.isEmpty ? "(没有匹配的行)" : filtered)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Trla.w(0.72))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
        }
        .background(Trla.backdrop)
        .navigationTitle("原始日志")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜关键词，如「播放」「取链」")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: filtered) {
                    Image(systemName: "square.and.arrow.up")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    UIPasteboard.general.string = filtered
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                }
            }
            ToolbarItem(placement: .topBarLeading) {
                Button("完成") { dismiss() }
            }
        }
        .onAppear { text = Diagnostics.shared.exportText() }
    }
}

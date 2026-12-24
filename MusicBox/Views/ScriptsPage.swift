import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 自定义源管理：内置墨澜、在线导入、本地多选导入、按仓库在线更新
struct SourceScriptsView: View {
    @ObservedObject private var engine = SourceEngine.shared
    @Environment(\.dismiss) private var dismiss

    @State private var showImporter = false
    @State private var linkDraft = ""
    @State private var isDownloading = false
    @State private var importError: String?

    /// 展开详情的脚本
    @State private var expanded: Set<String> = []
    /// 正在下载更新的脚本
    @State private var updating: Set<String> = []
    /// 正在测的脚本
    @State private var testing: Set<String> = []
    /// 单条检测的报告：脚本 id → 三步各自的结论
    @State private var testReports: [String: SourceTestReport] = [:]

    @State private var bindingScript: SourceScript?
    @State private var bindDraft = ""
    @State private var pendingDelete: SourceScript?

    @State private var toastText: String?
    @State private var toastWork: DispatchWorkItem?

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    statusCard
                    sourceSection
                    addSection
                    autoSwitchSection
                    footnote
                    Color.clear.frame(height: 24)
                }
                .padding(18)
            }
            .background(background)
            .navigationTitle("自定义源管理")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
            }
            .sheet(isPresented: $showImporter) {
                SystemFilePicker(types: [.data, .plainText, .text, .sourceCode],
                                 allowsMultiple: true) { urls in
                    showImporter = false
                    handleImport(.success(urls))
                }
                .ignoresSafeArea()
            }
            .alert("绑定来源链接", isPresented: Binding(
                get: { bindingScript != nil },
                set: { if !$0 { bindingScript = nil } }
            )) {
                TextField("https://github.com/owner/repo", text: $bindDraft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("绑定") { commitBind() }
                Button("解除绑定", role: .destructive) { commitBind(clear: true) }
                Button("取消", role: .cancel) { bindingScript = nil }
            } message: {
                Text("填仓库地址或 .js 直链都行，GitHub 页面会自动换成 raw。绑定后列表里会出现更新按钮，只会升版本，不会降。")
            }
            .alert("删除这个音源？", isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            )) {
                Button("删除", role: .destructive) {
                    if let script = pendingDelete {
                        engine.deleteScript(script)
                        showToast("已删除 \(script.name)")
                    }
                    pendingDelete = nil
                }
                Button("取消", role: .cancel) { pendingDelete = nil }
            } message: {
                Text(pendingDelete.map { "\($0.name) 会从音源库移除，之后播放会少一个来源。" } ?? "")
            }
            .overlay(alignment: .bottom) {
                if let toastText {
                    Text(toastText)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color(white: 0.12).opacity(0.97), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.7))
                        .shadow(color: .black.opacity(0.3), radius: 12, y: 5)
                        .padding(.bottom, 28)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
        }
        .preferredColorScheme(TrlaAppearance.storedScheme)
    }

    /// 整页底色跟全站一个来源。
    /// 以前这里是硬编码的近黑渐变：浅色模式下正文换成深墨，全压在黑底上，
    /// 整页就只剩绿色「已启用」和蓝色「URL」还能认出来
    private var background: some View {
        Trla.backdrop
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Trla.ink2)
            .padding(.leading, 4)
    }

    // MARK: - 状态

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle()
                    .fill(engine.isLoaded ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
                Text(engine.isLoaded ? "音源已加载" : "没有可用的音源")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Trla.ink)
                Spacer()
                Button {
                    engine.reloadAll()
                    showToast("已重载音源")
                } label: {
                    Label("重载", systemImage: "arrow.clockwise")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Trla.ink2)
                }
                .buttonStyle(PressableRow(scale: 0.97, dim: 0.7))
            }

            if engine.isLoaded {
                Text("可用平台：" + engine.availableSources.map { sourceName($0) }.joined(separator: "、"))
                    .font(.system(size: 12))
                    .foregroundStyle(Trla.ink3)
            }

            if let message = engine.lastMessage {
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.orange.opacity(0.8))
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Trla.w(0.07), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - 已导入源

    private var sourceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("已导入源")

            if engine.scripts.isEmpty {
                TrlaEmptyState(
                    icon: "doc.badge.plus",
                    title: "还没有音源脚本",
                    hint: "在下面粘一个链接，或者从本地挑 .js 文件"
                )
                .padding(.vertical, 20)
            } else {
                VStack(spacing: 10) {
                    ForEach(engine.scripts) { script in
                        sourceCard(script)
                    }
                }
            }
        }
    }

    private func sourceCard(_ script: SourceScript) -> some View {
        let caps = engine.capabilities.filter { $0.scriptID == script.id }
        let sourceCount = Set(caps.map { $0.key }).count
        let isOpen = expanded.contains(script.id)
        let linked = !(script.sourceURL ?? "").isEmpty

        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                Circle()
                    .fill(script.isEnabled ? (caps.isEmpty ? Color.orange : Color.green) : Trla.w(0.18))
                    .frame(width: 7, height: 7)

                VStack(alignment: .leading, spacing: 5) {
                    Text(script.name)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Trla.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    HStack(spacing: 5) {
                        Text(script.version.map { "v\($0)" } ?? "未标版本")
                        Text("·")
                        Text(sourceCount > 0 ? "\(sourceCount) 个音源" : "未上报音源")
                        Text("·")
                        Text(script.isEnabled ? "已启用" : "已关闭")
                            .foregroundStyle(script.isEnabled ? Color.green.opacity(0.95) : Trla.ink3)
                        if linked {
                            Text("URL")
                                .foregroundStyle(Color.blue.opacity(0.95))
                        }
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(Trla.ink3)
                    .lineLimit(1)

                    // 检测结论单独占一行：塞在上一行末尾时，
                    // 「已启用 URL · 不可用」会被挤得换行，看着像排版坏了
                    if let report = testReports[script.id] {
                        HStack(spacing: 4) {
                            Image(systemName: report.ok ? "bolt.fill" : "bolt.slash.fill")
                                .font(.system(size: 9))
                            Text(report.ok
                                 ? (report.hitPlatform.map { "检测通过 · \($0) 出了地址" } ?? "检测通过")
                                 : "检测未通过 · \(report.summary)")
                        }
                        .font(.system(size: 10.5))
                        .foregroundStyle(report.ok
                                         ? Color.green.opacity(0.95)
                                         : Color.orange.opacity(0.95))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    }
                }

                Spacer(minLength: 6)

                HStack(spacing: 15) {
                    // 启用开关放最上面：以前藏在折叠区里，得先点开卡片才看见，
                    // 老板 2026-12-25 说太隐蔽。现在一眼就能关掉一条不靠谱的源。
                    Toggle(isOn: Binding(
                        get: { script.isEnabled },
                        set: {
                            engine.setEnabled($0, for: script)
                            showToast($0 ? "已启用 \(script.name)" : "已关闭 \(script.name)")
                        }
                    )) {
                        EmptyView()
                    }
                    .labelsHidden()
                    .tint(.green)
                    .scaleEffect(0.78)
                    .frame(width: 38, height: 26)
                    .accessibilityLabel(script.isEnabled ? "关闭 \(script.name)" : "启用 \(script.name)")

                    // 一条源配一个闪电：点一下只测这一条能不能出地址。
                    // 不用展开卡片，也不用整页跑一遍再猜是哪一环挂了
                    Button {
                        runTest(script)
                    } label: {
                        Group {
                            if testing.contains(script.id) {
                                ProgressView()
                                    .scaleEffect(0.55)
                                    .frame(width: 16, height: 16)
                            } else {
                                Image(systemName: boltSymbol(for: script.id))
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(boltTint(for: script.id))
                                    .frame(width: 16, height: 16)
                            }
                        }
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableIcon())
                    .disabled(testing.contains(script.id))
                    .accessibilityLabel("检测 \(script.name)")

                    Button {
                        bindDraft = script.sourceURL ?? ""
                        bindingScript = script
                    } label: {
                        Image(systemName: "link")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(linked ? Color.blue.opacity(0.95) : Trla.ink3)
                    }
                    .buttonStyle(PressableIcon())

                    if linked {
                        Button {
                            runUpdate(script)
                        } label: {
                            Group {
                                if updating.contains(script.id) {
                                    ProgressView().scaleEffect(0.55)
                                } else {
                                    Image(systemName: "arrow.triangle.2.circlepath")
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundStyle(Trla.ink2)
                                }
                            }
                            .frame(width: 16, height: 16)
                        }
                        .buttonStyle(PressableIcon())
                        .disabled(updating.contains(script.id))
                    }

                    Button {
                        pendingDelete = script
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Color.red.opacity(0.75))
                    }
                    .buttonStyle(PressableIcon())
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 15)
            .padding(.bottom, isOpen ? 12 : 15)
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    if isOpen { expanded.remove(script.id) } else { expanded.insert(script.id) }
                }
            }

            if isOpen {
                VStack(alignment: .leading, spacing: 12) {
                    if !caps.isEmpty {
                        FlowRow(spacing: 6) {
                            ForEach(caps) { cap in
                                Text("\(sourceName(cap.key)) · \(cap.qualities.joined(separator: "/"))")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(Trla.ink2)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Trla.w(0.07), in: Capsule())
                            }
                        }
                    }

                    HStack(spacing: 14) {
                        Spacer(minLength: 0)

                        // 启用开关已经在卡片顶部那颗 Toggle 上，这里只留检测结果
                        if testing.contains(script.id) {
                            HStack(spacing: 6) {
                                ProgressView().scaleEffect(0.6)
                                Text("检测中…")
                            }
                            .font(.system(size: 12))
                            .foregroundStyle(Trla.ink3)
                        } else if let report = testReports[script.id] {
                            HStack(spacing: 5) {
                                Image(systemName: report.ok ? "bolt.fill" : "bolt.slash.fill")
                                Text(report.headline)
                            }
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(report.ok ? Color.green : Color.orange)
                        }
                    }

                    // 三步一条一条打勾：挂在哪一环一眼就能看见，
                    // 不用再从「取不到地址」往回猜是脚本没加载还是平台没上报
                    if let report = testReports[script.id] {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("刚用《\(report.sample)》试的")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Trla.ink3)

                            // 用下标而不是 enumerated()：元组的 keypath 在 SwiftUI 里不可用
                            ForEach(report.steps.indices, id: \.self) { index in
                                let step = report.steps[index]
                                HStack(alignment: .top, spacing: 6) {
                                    Image(systemName: step.passed
                                          ? "checkmark.circle.fill"
                                          : "xmark.circle.fill")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(step.passed ? Color.green : Color.orange)
                                        .padding(.top, 1)
                                    Text(step.name)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(Trla.ink2)
                                    Text(step.detail)
                                        .font(.system(size: 11))
                                        .foregroundStyle(Trla.ink3)
                                        .lineLimit(2)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            // 聚合源会把试过的平台逐个列出来：
                            // 「wy 通、kw 挂」这种差别是真实的，不该被压成一句「可用」
                            if report.trials.count > 1 {
                                HStack(spacing: 5) {
                                    Text("试过")
                                        .font(.system(size: 10))
                                        .foregroundStyle(Trla.ink4)
                                    ForEach(report.trials.indices, id: \.self) { i in
                                        let trial = report.trials[i]
                                        Text(trial.platform)
                                            .font(.system(size: 9.5, weight: .medium))
                                            .foregroundStyle(trial.ok ? Color.green : Trla.ink4)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(
                                                Capsule().fill(trial.ok
                                                               ? Color.green.opacity(0.14)
                                                               : Trla.w(0.07))
                                            )
                                    }
                                }
                                .padding(.top, 1)
                            }
                        }
                        .padding(.top, 2)
                    }

                    if let url = script.sourceURL, !url.isEmpty {
                        Text(url)
                            .font(.system(size: 10))
                            .foregroundStyle(Trla.ink3)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 15)
                .transition(.opacity)
            }
        }
        .background(Trla.w(0.055), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - 添加新源

    private var addSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("添加新源")

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "link")
                        .font(.system(size: 13))
                        .foregroundStyle(Trla.ink3)
                    TextField("输入脚本 URL（支持 GitHub）", text: $linkDraft)
                        .font(.system(size: 13.5))
                        .foregroundStyle(Trla.ink)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(.go)
                        .onSubmit { importFromLink() }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 13)
                .background(Trla.w(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                HStack(spacing: 10) {
                    Button {
                        importFromLink()
                    } label: {
                        HStack(spacing: 6) {
                            if isDownloading {
                                ProgressView().scaleEffect(0.6)
                            } else {
                                Image(systemName: "arrow.down.circle")
                            }
                            Text(isDownloading ? "下载中…" : "从 URL 导入")
                        }
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Trla.ink)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Trla.w(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(PressableRow(scale: 0.96, dim: 0.9))
                    .disabled(isDownloading || linkDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button {
                        showImporter = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "doc")
                            Text("本地文件")
                        }
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Trla.ink)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Trla.w(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(PressableRow(scale: 0.96, dim: 0.9))
                }

                if let importError {
                    Text(importError)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.orange.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .background(Trla.w(0.07), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    // MARK: - 自动切换

    private var autoSwitchSection: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("自动切换音源")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Trla.ink)
                Text("当前源播不出来时，自动换一个源再解析")
                    .font(.system(size: 11))
                    .foregroundStyle(Trla.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: $engine.autoSwitchSource)
                .labelsHidden()
                .tint(.green)
        }
        .padding(16)
        .background(Trla.w(0.07), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var footnote: some View {
        VStack(alignment: .leading, spacing: 9) {
            noteRow("lightbulb", "内置的墨澜音源是官方开源仓库的脚本，App 已经装好了，不用手动导入。")
            noteRow("link", "粘 GitHub 页面地址也行，会自动换成 raw；给的是仓库地址就去里面挑最新的 .js。")
            noteRow("arrow.triangle.2.circlepath", "带「URL」标记的源，展开后点更新按钮去拉新版，只升不降。")
            noteRow("doc", "本地文件可以一次选多个 .js，全部导入。")
        }
        .padding(.horizontal, 4)
    }

    private func noteRow(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 10))
                .foregroundStyle(Trla.ink4)
                .frame(width: 13)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(Trla.ink3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - 动作

    private func commitBind(clear: Bool = false) {
        guard let script = bindingScript else { return }
        if clear {
            engine.bindSourceURL(nil, for: script.id)
            showToast("已解除链接")
        } else {
            let text = bindDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                showToast("链接是空的")
                bindingScript = nil
                return
            }
            engine.bindSourceURL(text, for: script.id)
            showToast("已绑定，可以点更新了")
        }
        bindingScript = nil
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        importError = nil
        switch result {
        case .success(let urls):
            guard !urls.isEmpty else {
                importError = "没有拿到文件（可能文件还在 iCloud 没下载到本机）"
                return
            }
            var failed: [String] = []
            var okCount = 0
            for url in urls {
                if engine.importScript(from: url) {
                    okCount += 1
                } else {
                    failed.append("\(url.lastPathComponent)：\(engine.lastMessage ?? "导入失败")")
                }
            }
            if failed.isEmpty {
                showToast("已导入 \(okCount) 个音源")
            } else if okCount > 0 {
                showToast("导入 \(okCount) 个，失败 \(failed.count) 个")
                importError = failed.joined(separator: "\n")
            } else {
                importError = failed.joined(separator: "\n")
            }
        case .failure(let error):
            importError = error.localizedDescription
        }
    }

    private func importFromLink() {
        let link = linkDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !link.isEmpty, !isDownloading else { return }
        importError = nil
        isDownloading = true
        engine.importScriptFromURL(link) { ok, message in
            isDownloading = false
            if ok {
                linkDraft = ""
                showToast("已导入，点那一行能看版本和音源数")
            } else {
                importError = message ?? "下载失败"
            }
        }
    }

    private func runUpdate(_ script: SourceScript) {
        guard !updating.contains(script.id) else { return }
        updating.insert(script.id)
        engine.updateScript(script) { _, message in
            updating.remove(script.id)
            showToast(message)
        }
    }

    private func runTest(_ script: SourceScript) {
        testing.insert(script.id)
        testReports[script.id] = nil
        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        // 手上正在播的那首就是最好的样本：它能不能过，比拿稻香试更说明问题
        let sample = PlayerEngine.shared.currentSong

        engine.diagnose(script, sample: sample) { report in
            // 脚本在 JS 线程里回调，收尾统一甩回主线程再碰 @State
            DispatchQueue.main.async {
                testing.remove(script.id)
                testReports[script.id] = report
                UINotificationFeedbackGenerator()
                    .notificationOccurred(report.ok ? .success : .warning)
                showToast("\(script.name)：\(report.headline)")
            }
        }
    }

    private func boltSymbol(for id: String) -> String {
        guard let report = testReports[id] else { return "bolt" }
        return report.ok ? "bolt.fill" : "bolt.slash.fill"
    }

    private func boltTint(for id: String) -> Color {
        guard let report = testReports[id] else { return Trla.ink2 }
        return report.ok ? Color.green : Color.orange
    }

    private func showToast(_ text: String) {
        toastWork?.cancel()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) { toastText = text }
        let work = DispatchWorkItem {
            withAnimation(.easeIn(duration: 0.2)) { toastText = nil }
        }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: work)
    }

    private func sourceName(_ key: String) -> String {
        switch key {
        case "wy": return "网易云"
        case "tx": return "QQ音乐"
        case "kw": return "酷我"
        case "kg": return "酷狗"
        case "mg": return "咪咕"
        case "qs": return "汽水"
        case "sd": return "SD"
        case "joox": return "JOOX"
        case "local": return "本地"
        default: return key
        }
    }
}

/// 简单流式布局，脚本能力标签用
struct FlowRow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var rowWidth: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalHeight: CGFloat = 0
        var totalWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if rowWidth + size.width > maxWidth, rowWidth > 0 {
                totalHeight += rowHeight + spacing
                totalWidth = max(totalWidth, rowWidth - spacing)
                rowWidth = 0
                rowHeight = 0
            }
            rowWidth += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        totalHeight += rowHeight
        totalWidth = max(totalWidth, rowWidth - spacing)
        return CGSize(width: min(totalWidth, maxWidth), height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

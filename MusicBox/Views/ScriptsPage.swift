import SwiftUI
import UniformTypeIdentifiers

/// 音源脚本管理：开关、导入、删除、查看能力
struct SourceScriptsView: View {
    @ObservedObject private var engine = SourceEngine.shared
    @Environment(\.dismiss) private var dismiss

    /// 已验证可用的推荐音源直链（仓库里的「非常刀」脚本）
    static let recommendedLink = "https://raw.githubusercontent.com/Mac-XK/KMusic/main/%E9%9D%9E%E5%B8%B8%E5%88%80.js"

    @State private var showImporter = false
    @State private var showLinkImport = false
    @State private var linkDraft = ""
    @State private var isDownloading = false
    @State private var importError: String?
    /// 正在测的脚本
    @State private var testing: Set<String> = []
    /// 测一首的结果：脚本 id → (能不能出地址, 说明)
    @State private var testResults: [String: (ok: Bool, text: String)] = [:]

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    statusCard

                    if engine.scripts.isEmpty {
                        emptyState
                    } else {
                        VStack(spacing: 10) {
                            ForEach(engine.scripts) { script in
                                scriptCard(script)
                            }
                        }
                    }

                    Text("这里是洛雪音源。脚本按洛雪音乐的自定义源协议执行：先上报可用的平台和音质，播放时把歌曲信息交给脚本换取直链。点「测一首」会拿周杰伦《稻香》当场跑一次，能出地址就说明这个源活着。")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.3))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)

                    Color.clear.frame(height: 20)
                }
                .padding(18)
            }
            .background(background)
            .navigationTitle("音源管理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            showImporter = true
                        } label: {
                            Label("从文件选 .js", systemImage: "doc.badge.plus")
                        }
                        Button {
                            linkDraft = Self.recommendedLink
                            showLinkImport = true
                        } label: {
                            Label("从链接下载", systemImage: "link")
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .sheet(isPresented: $showImporter) {
                SystemFilePicker(types: [.data, .plainText, .text, .sourceCode],
                                 allowsMultiple: false) { urls in
                    showImporter = false
                    guard let url = urls.first else { return }
                    handleImport(.success([url]))
                }
                .ignoresSafeArea()
            }
            .alert("从链接导入音源", isPresented: $showLinkImport) {
                TextField("https://example.com/source.js", text: $linkDraft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("下载") {
                    importFromLink()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("填入洛雪音源脚本的直链，App 会下载并放进音源库。")
            }
        }
        .preferredColorScheme(.dark)
    }

    private var background: some View {
        LinearGradient(colors: [Color(red: 0.05, green: 0.05, blue: 0.08),
                                Color(red: 0.10, green: 0.09, blue: 0.14)],
                       startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle()
                    .fill(engine.isLoaded ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
                Text(engine.isLoaded ? "已加载" : "未加载到可用脚本")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white)
                Spacer()
                Button {
                    engine.reloadAll()
                } label: {
                    Label("重载", systemImage: "arrow.clockwise")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.white.opacity(0.6))
                }
                .buttonStyle(.plain)
            }

            if engine.isLoaded {
                Text("可用平台：" + engine.availableSources.map { sourceName($0) }.joined(separator: "、"))
                    .font(.system(size: 12))
                    .foregroundStyle(Color.white.opacity(0.45))
            }

            if let message = engine.lastMessage {
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.orange.opacity(0.8))
                    .lineLimit(3)
            }

            if isDownloading {
                HStack(spacing: 6) {
                    ProgressView().scaleEffect(0.7)
                    Text("正在下载脚本…")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.5))
                }
            }

            if let importError {
                Text(importError)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.orange.opacity(0.9))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func scriptCard(_ script: SourceScript) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(script.name)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    Text(script.id)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.3))
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Toggle("", isOn: Binding(
                    get: { script.isEnabled },
                    set: { engine.setEnabled($0, for: script) }
                ))
                .labelsHidden()
                .tint(.green)
            }

            let caps = engine.capabilities.filter { $0.scriptID == script.id }
            if !caps.isEmpty {
                FlowRow(spacing: 6) {
                    ForEach(caps) { cap in
                        Text("\(sourceName(cap.key)) · \(cap.qualities.joined(separator: "/"))")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.white.opacity(0.55))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.07), in: Capsule())
                    }
                }
            }

            HStack(spacing: 16) {
                Button {
                    runTest(script)
                } label: {
                    HStack(spacing: 6) {
                        if testing.contains(script.id) {
                            ProgressView().scaleEffect(0.6)
                        } else {
                            Image(systemName: "waveform.path.ecg")
                        }
                        Text(testing.contains(script.id) ? "测试中" : "测一首")
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.85))
                }
                .buttonStyle(.plain)
                .disabled(testing.contains(script.id))

                Button {
                    engine.deleteScript(script)
                } label: {
                    Label("删除", systemImage: "trash")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.red.opacity(0.8))
                }
                .buttonStyle(.plain)
                Spacer()
            }

            if let result = testResults[script.id] {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: result.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(result.ok ? Color.green : Color.orange)
                    Text(result.text)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.6))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(16)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "doc.badge.plus")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(Color.white.opacity(0.2))
            Text("还没有音源脚本")
                .font(.system(size: 14))
                .foregroundStyle(Color.white.opacity(0.5))
            Text("点右上角导入 .js 脚本")
                .font(.system(size: 12))
                .foregroundStyle(Color.white.opacity(0.3))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        importError = nil
        switch result {
        case .success(let urls):
            guard let url = urls.first else {
                importError = "没有拿到文件（可能文件在 iCloud 还没下载到本机）"
                return
            }
            if !engine.importScript(from: url) {
                importError = engine.lastMessage ?? "导入失败"
            }
        case .failure(let error):
            importError = error.localizedDescription
        }
    }

    private func importFromLink() {
        let link = linkDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !link.isEmpty else { return }
        importError = nil
        isDownloading = true
        engine.importScriptFromURL(link) { ok, message in
            isDownloading = false
            if !ok { importError = message ?? "下载失败" }
        }
    }

    private func runTest(_ script: SourceScript) {
        testing.insert(script.id)
        testResults[script.id] = nil
        engine.testScript(script) { url, message in
            testing.remove(script.id)
            if let url, !url.isEmpty {
                testResults[script.id] = (true, "能出地址：" + String(url.prefix(56)))
            } else {
                testResults[script.id] = (false, message ?? "没有返回地址")
            }
        }
    }

    private func sourceName(_ key: String) -> String {
        switch key {
        case "wy": return "网易云"
        case "tx": return "QQ音乐"
        case "kw": return "酷我"
        case "kg": return "酷狗"
        case "mg": return "咪咕"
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

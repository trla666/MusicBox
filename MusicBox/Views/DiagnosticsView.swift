import SwiftUI
import UIKit

/// 诊断中心：一键自检 + 日志查看 / 导出。
struct DiagnosticsView: View {

    @ObservedObject private var tester = SelfTest.shared
    @Environment(\.dismiss) private var dismiss
    @State private var showLog = false
    @State private var copied = false

    var body: some View {
        ZStack {
            Color(red: 0.045, green: 0.05, blue: 0.07).ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {

                    header

                    Button {
                        tester.run()
                    } label: {
                        HStack(spacing: 10) {
                            if tester.isRunning {
                                ProgressView().tint(.black)
                            } else {
                                Image(systemName: "waveform.path.ecg")
                            }
                            Text(tester.isRunning ? "正在检测…" : "跑一次全链路自检")
                                .font(.system(size: 16, weight: .semibold))
                        }
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .disabled(tester.isRunning)
                    .padding(.horizontal, 18)

                    if !tester.summary.isEmpty {
                        Text(tester.summary)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(tester.summary.contains("通") ? Color.green : Color.orange)
                            .padding(.horizontal, 24)
                    }

                    if !tester.results.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(Array(tester.results.enumerated()), id: \.element.id) { index, item in
                                resultRow(item, isLast: index == tester.results.count - 1)
                            }
                        }
                        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .padding(.horizontal, 18)
                    }

                    VStack(spacing: 0) {
                        Button {
                            UIPasteboard.general.string = Diagnostics.shared.exportText()
                            copied = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                        } label: {
                            actionRow(icon: copied ? "checkmark.circle" : "doc.on.doc",
                                      title: copied ? "已复制，去粘贴给我" : "复制全部日志")
                        }
                        .buttonStyle(.plain)

                        Divider().background(Color.white.opacity(0.06)).padding(.leading, 52)

                        ShareLink(item: Diagnostics.shared.exportText()) {
                            actionRow(icon: "square.and.arrow.up", title: "分享 / 发送日志")
                        }

                        Divider().background(Color.white.opacity(0.06)).padding(.leading, 52)

                        Button { showLog = true } label: {
                            actionRow(icon: "text.alignleft", title: "查看原始日志")
                        }
                        .buttonStyle(.plain)
                    }
                    .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .padding(.horizontal, 18)

                    Text("日志在 Documents/diagnostics/run.log，也能在「文件」App → 我的 iPhone → Trla 里直接拿到。崩溃记录单独存 crash.log。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.white.opacity(0.28))
                        .padding(.horizontal, 24)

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
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("出问题就看这里")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(.white)
            Text("自检会把 酷我搜索 → 取地址 → 直链能不能下载 → 网易云接口 → 脚本加载 → 脚本取链 全跑一遍，每一步的真实响应都摊开。")
                .font(.system(size: 12.5))
                .foregroundStyle(Color.white.opacity(0.4))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 24)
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
                        .foregroundStyle(.white)
                    if item.ms > 0 {
                        Text("\(item.ms)ms")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.3))
                    }
                }
                Text(item.detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.white.opacity(item.ok ? 0.42 : 0.6))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 13)
        .overlay(alignment: .bottom) {
            if !isLast {
                Rectangle().fill(Color.white.opacity(0.05)).frame(height: 0.5).padding(.leading, 42)
            }
        }
    }

    private func actionRow(icon: String, title: String) -> some View {
        HStack(spacing: 13) {
            Image(systemName: icon)
                .font(.system(size: 15))
                .foregroundStyle(Color.white.opacity(0.5))
                .frame(width: 24)
            Text(title)
                .font(.system(size: 15))
                .foregroundStyle(.white)
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.2))
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 15)
        .contentShape(Rectangle())
    }
}

/// 原始日志全文
struct LogTextView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text: String = ""

    var body: some View {
        ScrollView {
            Text(text.isEmpty ? "(空)" : text)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.72))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
        }
        .background(Color(red: 0.045, green: 0.05, blue: 0.07).ignoresSafeArea())
        .navigationTitle("原始日志")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: text) {
                    Image(systemName: "square.and.arrow.up")
                }
            }
            ToolbarItem(placement: .topBarLeading) {
                Button("完成") { dismiss() }
            }
        }
        .onAppear { text = Diagnostics.shared.exportText() }
    }
}

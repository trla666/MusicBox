import SwiftUI
import UIKit

/// 分享卡片的负载：一句歌词 + 它属于哪首歌
struct LyricPosterRequest: Identifiable {
    let id = UUID()
    let song: Song
    let text: String
}

/// 1080 × 1440 的歌词卡：模糊封面打底 + 一句歌词 + 歌名歌手 + Trla 标记
struct LyricPosterView: View {
    let song: Song
    let text: String
    let cover: UIImage?

    static let canvas = CGSize(width: 1080, height: 1440)

    var body: some View {
        ZStack {
            background

            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 0)

                Text("\u{201C}\(text)\u{201D}")
                    .font(.system(size: 66, weight: .bold))
                    .foregroundStyle(.white)
                    .lineSpacing(18)
                    .lineLimit(6)
                    .minimumScaleFactor(0.42)
                    .shadow(color: .black.opacity(0.42), radius: 26, y: 12)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer().frame(height: 56)

                HStack(spacing: 22) {
                    coverThumb
                    VStack(alignment: .leading, spacing: 9) {
                        Text(song.title)
                            .font(.system(size: 36, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(song.artist)
                            .font(.system(size: 27))
                            .foregroundStyle(.white.opacity(0.62))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }

                Spacer().frame(height: 46)

                HStack(spacing: 11) {
                    Image(systemName: "waveform")
                        .font(.system(size: 23, weight: .semibold))
                    Text("Trla")
                        .font(.system(size: 25, weight: .semibold))
                    Text("本地音乐库")
                        .font(.system(size: 19))
                        .foregroundStyle(.white.opacity(0.3))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.white.opacity(0.45))
            }
            .padding(80)
            .frame(width: Self.canvas.width, height: Self.canvas.height, alignment: .leading)
        }
        .frame(width: Self.canvas.width, height: Self.canvas.height)
        .clipped()
    }

    private var background: some View {
        ZStack {
            Color.black
            if let cover {
                Image(uiImage: cover)
                    .resizable()
                    .scaledToFill()
                    .frame(width: Self.canvas.width, height: Self.canvas.height)
                    .blur(radius: 110)
                    .overlay(Color.black.opacity(0.52))
            }
            LinearGradient(colors: [Trla.accent.opacity(0.28), .clear, Trla.accent2.opacity(0.22)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            LinearGradient(colors: [.black.opacity(0.05), .black.opacity(0.55)],
                           startPoint: .center, endPoint: .bottom)
        }
        .frame(width: Self.canvas.width, height: Self.canvas.height)
        .clipped()
    }

    private var coverThumb: some View {
        Group {
            if let cover {
                Image(uiImage: cover)
                    .resizable()
                    .scaledToFill()
            } else {
                LinearGradient(colors: [Trla.accent, Trla.accent2],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay(Image(systemName: "music.note")
                        .font(.system(size: 34))
                        .foregroundStyle(.white.opacity(0.85)))
            }
        }
        .frame(width: 132, height: 132)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Color.white.opacity(0.22), lineWidth: 1.5)
        )
        .shadow(color: .black.opacity(0.45), radius: 22, y: 10)
    }

    @MainActor
    func render() -> UIImage? {
        let renderer = ImageRenderer(content: self)
        renderer.scale = 1
        renderer.isOpaque = true
        return renderer.uiImage
    }
}

/// 卡片预览页：先渲染，再存相册或走系统分享
struct LyricPosterSheet: View {
    let song: Song
    let text: String

    @Environment(\.dismiss) private var dismiss

    @State private var image: UIImage?
    @State private var message: String?
    @State private var showShare = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 460)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.1), lineWidth: 0.8)
                        )
                        .shadow(color: .black.opacity(0.5), radius: 26, y: 14)
                        .padding(.horizontal, 24)
                } else {
                    VStack(spacing: 12) {
                        ProgressView().tint(.white)
                        Text("正在画卡片…")
                            .font(.system(size: 12))
                            .foregroundStyle(Trla.ink3)
                    }
                    .frame(height: 460)
                }

                if let message {
                    Text(message)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Trla.ink3)
                }

                HStack(spacing: 12) {
                    Button {
                        saveToAlbum()
                    } label: {
                        Label("存到相册", systemImage: "square.and.arrow.down")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(Color.white.opacity(0.08),
                                        in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    }
                    .buttonStyle(PressableIcon(scale: 0.94, dim: 0.8))
                    .disabled(image == nil)

                    Button {
                        showShare = true
                    } label: {
                        Label("分享", systemImage: "square.and.arrow.up")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(
                                LinearGradient(colors: [Trla.accent, Trla.accent.opacity(0.8)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                            )
                    }
                    .buttonStyle(PressableIcon(scale: 0.94, dim: 0.8))
                    .disabled(image == nil)
                }
                .padding(.horizontal, 24)

                Spacer(minLength: 0)
            }
            .padding(.top, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Trla.bg0.ignoresSafeArea())
            .navigationTitle("歌词卡片")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .task {
                guard image == nil else { return }
                image = LyricPosterView(song: song, text: text, cover: coverImage()).render()
                if image == nil { message = "渲染失败，换个短一点的句子试试" }
            }
            .sheet(isPresented: $showShare) {
                if let image {
                    ShareSheet(items: [image])
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func coverImage() -> UIImage? {
        guard let file = song.coverFile else { return nil }
        let url = AppPaths.coverDir.appendingPathComponent(file)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    private func saveToAlbum() {
        guard let image else { return }
        UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
        message = "已存到相册"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            if message == "已存到相册" { message = nil }
        }
    }
}

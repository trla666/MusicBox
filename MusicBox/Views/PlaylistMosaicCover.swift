import SwiftUI

/// 歌单封面：用前四首歌的封面拼成 2×2，不够就用渐变补
struct PlaylistMosaicCover: View {
    let songs: [Song]
    var size: CGFloat = 46
    var corner: CGFloat = 12

    @State private var covers: [UIImage] = []

    private var taskKey: String {
        songs.prefix(4).map { "\($0.id)|\($0.coverFile ?? "")|\($0.coverURL ?? "")" }.joined(separator: "#")
    }

    var body: some View {
        ZStack {
            if covers.isEmpty {
                placeholder
            } else {
                mosaic
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(Trla.w(0.08), lineWidth: 0.6)
        )
        .task(id: taskKey) { await loadCovers() }
    }

    /// 拼图封面也走后台解码：歌单列表一屏好几张，每张要读 4 个文件，同步读会卡
    private func loadCovers() async {
        let pixel = size * 3
        var result: [UIImage] = []
        for song in songs.prefix(4) {
            if let file = song.coverFile {
                let image = await withCheckedContinuation { (cont: CheckedContinuation<UIImage?, Never>) in
                    if let hit = CoverCache.shared.image(forFile: file) {
                        cont.resume(returning: hit)
                    } else {
                        CoverCache.shared.loadFile(file, pixel: pixel) { cont.resume(returning: $0) }
                    }
                }
                if let image { result.append(image) }
            } else if let address = song.coverURL, let hit = CoverCache.shared.cached(address) {
                result.append(hit)
            }
        }
        covers = result
    }

    private var placeholder: some View {
        LinearGradient(colors: [Trla.accent.opacity(0.30), Trla.accent2.opacity(0.22)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay(
                Image(systemName: "music.note.list")
                    .font(.system(size: size * 0.36))
                    .foregroundStyle(Trla.w(0.62))
            )
    }

    private var mosaic: some View {
        Group {
            if covers.count == 1 {
                tile(covers[0])
            } else {
                VStack(spacing: 0.6) {
                    HStack(spacing: 0.6) {
                        tile(covers.count > 0 ? covers[0] : nil)
                        tile(covers.count > 1 ? covers[1] : nil)
                    }
                    HStack(spacing: 0.6) {
                        tile(covers.count > 2 ? covers[2] : nil)
                        tile(covers.count > 3 ? covers[3] : nil)
                    }
                }
            }
        }
    }

    private func tile(_ image: UIImage?) -> some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Trla.w(0.07)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }
}

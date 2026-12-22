import SwiftUI

/// 歌单封面：用前四首歌的封面拼成 2×2，不够就用渐变补
struct PlaylistMosaicCover: View {
    let songs: [Song]
    var size: CGFloat = 46
    var corner: CGFloat = 12

    private var covers: [UIImage] {
        var result: [UIImage] = []
        for song in songs {
            if let file = song.coverFile, let image = CoverCache.shared.image(forFile: file) {
                result.append(image)
            } else if let address = song.coverURL, let image = CoverCache.shared.cached(address) {
                result.append(image)
            }
            if result.count == 4 { break }
        }
        return result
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
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.6)
        )
    }

    private var placeholder: some View {
        LinearGradient(colors: [Trla.accent.opacity(0.30), Trla.accent2.opacity(0.22)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay(
                Image(systemName: "music.note.list")
                    .font(.system(size: size * 0.36))
                    .foregroundStyle(Color.white.opacity(0.62))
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
                Color.white.opacity(0.07)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }
}

import SwiftUI

/// 小节标题：文字 + 箭头
struct SectionHeader: View {
    let title: String

    var body: some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.white)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.3))
            Spacer()
        }
        .padding(.horizontal, 18)
    }
}

/// 歌曲行
struct SongRow: View {
    let title: String
    let subtitle: String
    var tag: String? = nil

    var body: some View {
        HStack(spacing: 13) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(
                    LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0.06)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                )
                .frame(width: 54, height: 54)
                .overlay(
                    Image(systemName: "music.note")
                        .font(.system(size: 19))
                        .foregroundStyle(Color.white.opacity(0.3))
                )

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.white.opacity(0.42))
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if let tag {
                Text(tag)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.45))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
            }

            Image(systemName: "ellipsis")
                .font(.system(size: 15))
                .foregroundStyle(Color.white.opacity(0.35))
        }
    }
}

/// 竖向海报卡
struct PosterCard: View {
    let title: String
    let colors: [Color]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(
                    LinearGradient(colors: colors.map { $0.opacity(0.75) },
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                )
                .frame(width: 150, height: 150)
                .overlay(
                    Image(systemName: "music.note.list")
                        .font(.system(size: 26))
                        .foregroundStyle(Color.white.opacity(0.35))
                )

            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.9))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(width: 150, alignment: .leading)
        }
    }
}

/// 圆形艺人头像
struct ArtistBubble: View {
    let name: String
    let colors: [Color]

    var body: some View {
        VStack(spacing: 8) {
            Circle()
                .fill(
                    LinearGradient(colors: colors.map { $0.opacity(0.8) },
                                   startPoint: .top, endPoint: .bottom)
                )
                .frame(width: 76, height: 76)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
            Text(name)
                .font(.system(size: 13))
                .foregroundStyle(Color.white.opacity(0.8))
        }
    }
}

/// 「我的」页面的功能卡片
struct IconCard: View {
    let title: String
    let subtitle: String?
    let icon: String
    let tint: Color

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(tint.opacity(0.18))
                    .frame(width: 38, height: 38)
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(tint)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.42))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// 悬浮迷你播放条
struct MiniPlayerBar: View {
    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(
                    LinearGradient(colors: [Color.white.opacity(0.18), Color.white.opacity(0.06)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                )
                .frame(width: 40, height: 40)
                .overlay(
                    Image(systemName: "music.note")
                        .font(.system(size: 15))
                        .foregroundStyle(Color.white.opacity(0.4))
                )

            VStack(alignment: .leading, spacing: 2) {
                Text("未在播放")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.85))
                Text("挑一首歌开始")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.white.opacity(0.4))
            }

            Spacer(minLength: 4)

            Image(systemName: "play.fill")
                .font(.system(size: 16))
                .foregroundStyle(Color.white.opacity(0.55))
                .padding(.trailing, 2)

            Image(systemName: "list.bullet")
                .font(.system(size: 16))
                .foregroundStyle(Color.white.opacity(0.55))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
        .padding(.horizontal, 18)
        .padding(.bottom, 8)
    }
}

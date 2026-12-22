import SwiftUI

/// 全站共用的一条轻提示。
/// 以前每个页面各养一个 @State toast，歌曲行里点收藏根本没地方显示结论，
/// 用户看到的就是"点了一下，红了个心，然后没有然后了"。
/// 现在所有「做完了」的话都走这里，统一挂在 RootView 最上层（tabBar 上面）。
final class ToastCenter: ObservableObject {
    static let shared = ToastCenter()

    @Published private(set) var message: String?

    /// 防止旧提示的定时器把新提示提前关掉
    private var token = 0

    private init() {}

    func show(_ text: String, duration: Double = 1.8) {
        token += 1
        let mine = token
        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
            message = text
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self, self.token == mine else { return }
            withAnimation(.easeIn(duration: 0.22)) { self.message = nil }
        }
    }

    /// 收藏 / 取消收藏的统一说法
    func likeFeedback(_ liked: Bool) {
        show(liked ? "已加入 我喜欢" : "已从 我喜欢 移除")
    }
}

/// 挂在最上层的那条提示。底部留出迷你条 + tabBar 的高度
struct ToastLayer: ViewModifier {
    @ObservedObject private var center = ToastCenter.shared

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let text = center.message {
                    Text(text)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color(white: 0.10).opacity(0.96), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.7))
                        .shadow(color: .black.opacity(0.30), radius: 12, y: 5)
                        .padding(.bottom, 132)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                        .allowsHitTesting(false)
                }
            }
    }
}

extension View {
    /// 只需在 RootView 上调一次
    func toastLayer() -> some View { modifier(ToastLayer()) }
}

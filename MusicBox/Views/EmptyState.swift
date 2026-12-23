import SwiftUI

/// 统一空态：一枚渐变光环图标 + 标题 + 一句提示 + 可选操作按钮。
/// 以前每个页面自己拼 Image + Text，字号 13/14/16、灰度 0.2/0.35/0.5 各写各的，
/// 空态看起来像六个 App 拼起来的。统一到这里，改一处全站生效。
struct TrlaEmptyState: View {
    let icon: String
    let title: String
    var hint: String? = nil
    var actionTitle: String? = nil
    var secondaryTitle: String? = nil
    var action: (() -> Void)? = nil
    var secondaryAction: (() -> Void)? = nil
    var tint: Color = Trla.accent

    @State private var appeared = false
    @State private var breathing = false

    var body: some View {
        VStack(spacing: 13) {
            badge
                .scaleEffect(appeared ? (breathing ? 1.015 : 1.0) : 0.88)
                .opacity(appeared ? 1 : 0)

            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Trla.ink)
                .multilineTextAlignment(.center)

            if let hint {
                Text(hint)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Trla.ink3)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2.5)
                    .padding(.horizontal, 28)
            }

            if let actionTitle, let action {
                HStack(spacing: 9) {
                    Button(action: action) {
                        Text(actionTitle)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Trla.ink)
                            .padding(.horizontal, 17)
                            .padding(.vertical, 8.5)
                            .background(
                                LinearGradient(colors: [tint, tint.opacity(0.78)],
                                               startPoint: .topLeading,
                                               endPoint: .bottomTrailing),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(PressableRow(scale: 0.96, dim: 0.9))

                    if let secondaryTitle, let secondaryAction {
                        Button(action: secondaryAction) {
                            Text(secondaryTitle)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Trla.ink2)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8.5)
                                .background(
                                    Capsule().strokeBorder(Trla.w(0.14), lineWidth: 0.8)
                                )
                        }
                        .buttonStyle(PressableRow(scale: 0.96, dim: 0.9))
                    }
                }
                .padding(.top, 5)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .offset(y: appeared ? 0 : 10)
        .opacity(appeared ? 1 : 0)
        .onAppear {
            guard !appeared else { return }
            withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) {
                appeared = true
            }
            // 光晕极缓地呼吸一次一个来回，静止的空态也不会像一张贴图
            withAnimation(.easeInOut(duration: 2.6).repeatForever(autoreverses: true)) {
                breathing = true
            }
        }
    }

    private var badge: some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(colors: [tint.opacity(0.26), tint.opacity(0.03)],
                                   center: .center,
                                   startRadius: 1,
                                   endRadius: 50)
                )

            Circle()
                .strokeBorder(
                    LinearGradient(colors: [Trla.w(0.15), Trla.w(0.02)],
                                   startPoint: .top,
                                   endPoint: .bottom),
                    lineWidth: 0.8
                )

            Image(systemName: icon)
                .font(.system(size: 25, weight: .light))
                .foregroundStyle(
                    LinearGradient(colors: [Trla.w(0.84), Trla.w(0.32)],
                                   startPoint: .top,
                                   endPoint: .bottom)
                )
        }
        .frame(width: 78, height: 78)
        .padding(.bottom, 1)
    }
}

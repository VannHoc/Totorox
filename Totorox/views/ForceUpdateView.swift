import SwiftUI

/// Màn hình toàn trang khi server yêu cầu cập nhật bắt buộc.
/// Không có nút đóng, không thể vuốt xuống để tắt.
struct ForceUpdateView: View {
    let message: String
    let downloadURL: String

    @ObservedObject private var themeManager = ThemeManager.shared
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark
        ZStack {
            TotoroxTheme.pageBackground
                .ignoresSafeArea()

            VStack(spacing: 0) {
                Spacer()

                VStack(spacing: 20) {
                    ZStack(alignment: .bottomTrailing) {
                        Circle()
                            .fill(TotoroxTheme.mintAccent.opacity(isDark ? 0.22 : 0.16))
                            .frame(width: 126, height: 126)
                            .blur(radius: 26)
                            .accessibilityHidden(true)

                        AppLogo(size: 88)
                            .overlay(
                                RoundedRectangle(cornerRadius: 88 * 0.22, style: .continuous)
                                    .stroke(TotoroxTheme.mintAccent.opacity(0.32), lineWidth: 1.4)
                            )
                            .shadow(color: TotoroxTheme.mintAccent.opacity(0.22), radius: 16, x: 0, y: 8)

                        ZStack {
                            Circle()
                                .fill(TotoroxTheme.mintAccent)
                                .frame(width: 30, height: 30)
                                .overlay(
                                    Circle()
                                        .stroke(TotoroxTheme.cardBackground, lineWidth: 2.5)
                                )
                            Image(systemName: "arrow.down")
                                .font(.system(size: 13, weight: .heavy))
                                .foregroundStyle(.white)
                        }
                        .offset(x: 6, y: 6)
                    }

                    VStack(spacing: 8) {
                        Text("Yêu cầu cập nhật")
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .foregroundStyle(TotoroxTheme.textPrimary)

                        Text(message)
                            .font(.system(size: 14.5))
                            .lineSpacing(3.5)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(TotoroxTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if !downloadURL.isEmpty, let url = URL(string: downloadURL) {
                        TotoroxPrimaryButton(
                            title: "Tải bản mới ngay",
                            icon: "arrow.down.circle.fill"
                        ) {
                            TotoroxHaptics.lightTap()
                            UIApplication.shared.open(url, options: [:], completionHandler: nil)
                        }
                    }
                }
                .padding(24)
                .frame(maxWidth: 360)
                .background(TotoroxTheme.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .strokeBorder(TotoroxTheme.cardBorderColor, lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(isDark ? 0.36 : 0.08), radius: 22, x: 0, y: 10)
                .padding(.horizontal, 20)

                Spacer()

                Text("Liên hệ hỗ trợ nếu bạn gặp vấn đề khi tải.")
                    .font(.caption)
                    .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.72))
                    .padding(.bottom, 24)
            }
        }
        .preferredColorScheme(themeManager.mode.colorScheme)
        .interactiveDismissDisabled(true) // Cấm vuốt xuống để tắt
    }
}

import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - App Theme Mode & Window Style Synchronization

enum AppThemeMode: String, CaseIterable, Identifiable, Sendable {
    case light = "light"
    case dark = "dark"

    static let storageKey = "totorox.appearance.themeMode"

    var id: String { rawValue }

    var colorScheme: ColorScheme {
        switch self {
        case .light: return .light
        case .dark: return .dark
        }
    }

    var uiInterfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .light: return .light
        case .dark: return .dark
        }
    }

    var iconName: String {
        switch self {
        case .light: return "sun.max.fill"
        case .dark: return "moon.stars.fill"
        }
    }

    func displayTitle(for language: AppLanguage) -> String {
        switch self {
        case .light: return language.text("settings.theme_light")
        case .dark: return language.text("settings.theme_dark")
        }
    }
}

/// Quản lý giao diện Sáng / Tối đồng bộ trên toàn bộ `UIWindow` và SwiftUI view tree.
/// Chặn hoàn toàn lỗi iOS bật sẵn Dark Mode làm `TextField` / `Alert` / `Sheet` bị lệch màu chữ.
@MainActor
final class ThemeManager: ObservableObject {
    static let shared = ThemeManager()

    @Published var mode: AppThemeMode {
        didSet {
            guard oldValue != mode else { return }
            defaults.set(mode.rawValue, forKey: AppThemeMode.storageKey)
            if applyToUIKitWindows {
                applyToAllWindows()
            }
        }
    }

    private let defaults: UserDefaults
    private let applyToUIKitWindows: Bool
    private var windowObservers: [NSObjectProtocol] = []

    init(defaults: UserDefaults = .standard, applyToUIKitWindows: Bool = true) {
        self.defaults = defaults
        self.applyToUIKitWindows = applyToUIKitWindows
        let raw = defaults.string(forKey: AppThemeMode.storageKey) ?? AppThemeMode.light.rawValue
        self.mode = AppThemeMode(rawValue: raw) ?? .light

        if applyToUIKitWindows {
            applyToAllWindows()
            registerWindowObservers()
        }
    }

    deinit {
        for observer in windowObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func toggle() {
        withAnimation(.easeInOut(duration: 0.22)) {
            mode = (mode == .light) ? .dark : .light
        }
    }

    func applyToAllWindows() {
        let targetStyle = mode.uiInterfaceStyle
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows where window.overrideUserInterfaceStyle != targetStyle {
                window.overrideUserInterfaceStyle = targetStyle
            }
        }
    }

    private func registerWindowObservers() {
        let names: [Notification.Name] = [
            UIScene.willConnectNotification,
            UIWindow.didBecomeVisibleNotification,
            UIWindow.didBecomeKeyNotification
        ]
        for name in names {
            let token = NotificationCenter.default.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.applyToAllWindows()
                }
            }
            windowObservers.append(token)
        }
    }
}

// MARK: - Totorox Adaptive Design System (Light & Dark)

enum TotoroxTheme {
    private static func dynamicColor(light: UIColor, dark: UIColor) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        })
    }

    /// Mint Green primary accent (#5BB9A8 light / #4EC9B5 dark)
    static let mintAccent = dynamicColor(
        light: UIColor(red: 0.357, green: 0.725, blue: 0.659, alpha: 1.0),
        dark: UIColor(red: 0.306, green: 0.788, blue: 0.710, alpha: 1.0)
    )

    /// Dark ink stays readable on the mint selection pill in either scheme.
    static let onMint = Color(red: 0.03, green: 0.15, blue: 0.13)

    /// Input / Search / Secondary container surface (#F4F3FD light / #212836 dark)
    static let searchBackground = dynamicColor(
        light: UIColor(red: 0.957, green: 0.953, blue: 0.992, alpha: 1.0),
        dark: UIColor(red: 0.129, green: 0.157, blue: 0.212, alpha: 1.0)
    )

    /// Root page canvas (#F9FAFC light / #0D1117 dark)
    static let pageBackground = dynamicColor(
        light: UIColor(red: 0.976, green: 0.980, blue: 0.988, alpha: 1.0),
        dark: UIColor(red: 0.051, green: 0.067, blue: 0.090, alpha: 1.0)
    )

    /// Elevated card surface (#FFFFFF light / #161B24 dark)
    static let cardBackground = dynamicColor(
        light: UIColor(red: 1.000, green: 1.000, blue: 1.000, alpha: 1.0),
        dark: UIColor(red: 0.086, green: 0.106, blue: 0.141, alpha: 1.0)
    )

    /// Peach badge background (#FFEFEA light / #3D211B dark)
    static let badgeBackground = dynamicColor(
        light: UIColor(red: 1.000, green: 0.937, blue: 0.918, alpha: 1.0),
        dark: UIColor(red: 0.239, green: 0.129, blue: 0.106, alpha: 1.0)
    )

    /// Salmon badge text (#FF7A59 light / #FF8F73 dark)
    static let badgeText = dynamicColor(
        light: UIColor(red: 1.000, green: 0.478, blue: 0.349, alpha: 1.0),
        dark: UIColor(red: 1.000, green: 0.561, blue: 0.451, alpha: 1.0)
    )

    /// High-contrast primary text (WCAG AAA)
    static let textPrimary = dynamicColor(
        light: UIColor(red: 0.118, green: 0.141, blue: 0.188, alpha: 1.0),
        dark: UIColor(red: 0.945, green: 0.961, blue: 0.976, alpha: 1.0)
    )

    /// Readable secondary text (WCAG AA+)
    static let textSecondary = dynamicColor(
        light: UIColor(red: 0.431, green: 0.467, blue: 0.529, alpha: 1.0),
        dark: UIColor(red: 0.580, green: 0.639, blue: 0.722, alpha: 1.0)
    )

    /// Hairline divider
    static let dividerColor = dynamicColor(
        light: UIColor(red: 0.918, green: 0.925, blue: 0.949, alpha: 1.0),
        dark: UIColor(red: 0.145, green: 0.180, blue: 0.243, alpha: 1.0)
    )

    /// Subtle card border (crisp edge definition in Dark Mode)
    static let cardBorderColor = dynamicColor(
        light: UIColor(white: 0.0, alpha: 0.04),
        dark: UIColor(red: 0.196, green: 0.247, blue: 0.337, alpha: 0.72)
    )

    /// Disabled CTA button fill & foreground
    static let disabledBackground = dynamicColor(
        light: UIColor(red: 0.906, green: 0.918, blue: 0.949, alpha: 1.0),
        dark: UIColor(red: 0.157, green: 0.192, blue: 0.255, alpha: 1.0)
    )

    static let disabledText = dynamicColor(
        light: UIColor(red: 0.520, green: 0.557, blue: 0.624, alpha: 1.0),
        dark: UIColor(red: 0.451, green: 0.510, blue: 0.600, alpha: 1.0)
    )

    /// Card elevation shadow
    static let shadowColor = dynamicColor(
        light: UIColor(white: 0.0, alpha: 0.04),
        dark: UIColor(white: 0.0, alpha: 0.26)
    )

    static var tabCanvasBackground: Color {
        pageBackground
    }

    static var activeCardBackground: Color {
        cardBackground
    }
}

// MARK: - Card Styling Modifier

struct TotoroxCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 16
    var padding: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(TotoroxTheme.activeCardBackground)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(TotoroxTheme.cardBorderColor, lineWidth: 0.8)
            )
            .shadow(color: TotoroxTheme.shadowColor, radius: 8, x: 0, y: 3)
    }
}

extension View {
    func totoroxCard(cornerRadius: CGFloat = 16, padding: CGFloat = 16) -> some View {
        modifier(TotoroxCardModifier(cornerRadius: cornerRadius, padding: padding))
    }
}

// MARK: - Haptic Feedback Helper

enum TotoroxHaptics {
    @MainActor
    static func lightTap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    @MainActor
    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    @MainActor
    static func error() {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }
}

struct AuroraCommunityPillButton: View {
    var title: String = ""
    var compact: Bool = false
    let action: () -> Void

    @State private var phase: CGFloat = 0
    @State private var pulse: Bool = false

    // Xanh lá cực quang: đậm vừa phải hơn mint (#5BB9A8) nhưng rực và trong như ánh cực quang
    private let deepForest = Color(red: 0.075, green: 0.392, blue: 0.255)   // #136441
    private let emeraldMid = Color(red: 0.114, green: 0.596, blue: 0.388)   // #1D9863
    private let auroraGlow = Color(red: 0.302, green: 0.878, blue: 0.569)   // #4DE091
    private let auroraPale = Color(red: 0.650, green: 0.965, blue: 0.773)   // #A6F6C5

    var body: some View {
        Button {
            TotoroxHaptics.lightTap()
            action()
        } label: {
            HStack(spacing: compact ? 4 : 5) {
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .font(.system(size: compact ? 11.5 : 13, weight: .bold))
                Text("Forum")
                    .font(.system(size: compact ? 12 : 12.5, weight: .bold))
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .shadow(color: Color.black.opacity(0.25), radius: 1.5, x: 0, y: 1)
            .padding(.horizontal, compact ? 9 : 11)
            .frame(height: compact ? 32 : 36)
            .fixedSize()
            .background {
                ZStack {
                    LinearGradient(
                        colors: [deepForest, emeraldMid, deepForest],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )

                    // Dải cực quang xanh lá dịch chuyển mượt (không dùng .blur động để khỏi nghẽn WindowServer)
                    LinearGradient(
                        colors: [
                            .clear,
                            auroraGlow.opacity(0.46),
                            auroraPale.opacity(0.38),
                            emeraldMid.opacity(0.28),
                            .clear
                        ],
                        startPoint: UnitPoint(x: -0.6 + phase * 1.4, y: 0.0),
                        endPoint: UnitPoint(x: 0.4 + phase * 1.4, y: 1.0)
                    )

                    // Lớp ánh sáng phản chiếu nhẹ phía trên viên thuốc
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.24), Color.clear],
                                startPoint: .top,
                                endPoint: .center
                            )
                        )
                }
            }
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                auroraPale.opacity(pulse ? 0.85 : 0.45),
                                auroraGlow.opacity(pulse ? 0.45 : 0.75),
                                auroraPale.opacity(pulse ? 0.85 : 0.45)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        lineWidth: 1.1
                    )
            )
            .shadow(
                color: emeraldMid.opacity(0.32),
                radius: 5,
                x: 0,
                y: 2
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title.isEmpty ? "Forum" : title)
        .repeatingEffect($phase, from: 0, to: 1, animation: .easeInOut(duration: 3.4))
        .repeatingEffect($pulse, from: false, to: true, animation: .easeInOut(duration: 2.2))
    }
}

// MARK: - Reusable Header Component

struct TotoroxTopHeader: View {
    var isOnVibrantBackground: Bool = false
    var showsSettingsBadge: Bool = false
    var unreadNotificationsCount: Int = 0
    var onCommunityTapped: (() -> Void)? = nil
    var onNotificationsTapped: (() -> Void)? = nil
    var onToggleTheme: (() -> Void)? = nil
    var onSettingsTapped: () -> Void

    @ObservedObject private var themeManager = ThemeManager.shared
    @Environment(\.appLanguage) private var language

    private var isDark: Bool {
        themeManager.mode == .dark
    }

    private var useWhiteVibrantInk: Bool {
        isOnVibrantBackground && isDark
    }

    private var useLightVibrantGlass: Bool {
        isOnVibrantBackground && !isDark
    }

    var body: some View {
        let hasFourTrailing = (onNotificationsTapped != nil)
        let logoSize: CGFloat = hasFourTrailing ? 33 : 36
        let circleSize: CGFloat = hasFourTrailing ? 32 : 36

        HStack(alignment: .center, spacing: hasFourTrailing ? 7 : 10) {
            // Official App Logo with standard iOS squircle corner radius
            AppLogo(size: logoSize)
                .overlay(
                    RoundedRectangle(cornerRadius: logoSize * 0.22, style: .continuous)
                        .stroke(
                            useWhiteVibrantInk
                                ? Color.white.opacity(0.42)
                                : Color.black.opacity(useLightVibrantGlass ? 0.12 : 0.08),
                            lineWidth: isOnVibrantBackground ? 1.0 : 0.5
                        )
                )
                .shadow(
                    color: Color.black.opacity(useWhiteVibrantInk ? 0.24 : 0.08),
                    radius: 4,
                    x: 0,
                    y: 2
                )

            // App Title — giữ 1 dòng, thu gọn nhẹ trên màn hình hẹp để không đẩy phình layout gốc
            Text("Totorox")
                .font(.system(size: hasFourTrailing ? 18 : 19.5, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .layoutPriority(0.8)
                .foregroundStyle(useWhiteVibrantInk ? Color.white : TotoroxTheme.textPrimary)
                .shadow(
                    color: useWhiteVibrantInk ? Color.black.opacity(0.28) : Color.clear,
                    radius: 2,
                    x: 0,
                    y: 1
                )

            Spacer(minLength: hasFourTrailing ? 4 : 8)

            HStack(spacing: hasFourTrailing ? 5 : 8) {
                if let onCommunityTapped {
                    AuroraCommunityPillButton(
                        title: language.text("community.button_title"),
                        compact: hasFourTrailing,
                        action: onCommunityTapped
                    )
                }

                if let onNotificationsTapped {
                    Button {
                        TotoroxHaptics.lightTap()
                        onNotificationsTapped()
                    } label: {
                        headerCircleButton(
                            systemName: unreadNotificationsCount > 0 ? "bell.fill" : "bell",
                            size: 14,
                            diameter: circleSize
                        )
                        .overlay(alignment: .topTrailing) {
                            if unreadNotificationsCount > 0 {
                                Text(unreadNotificationsCount > 99 ? "99+" : "\(unreadNotificationsCount)")
                                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, unreadNotificationsCount > 9 ? 4 : 0)
                                    .frame(minWidth: 16, minHeight: 16)
                                    .background(Color.red)
                                    .clipShape(Capsule())
                                    .overlay(
                                        Capsule()
                                            .stroke(TotoroxTheme.pageBackground, lineWidth: 1.4)
                                    )
                                    .offset(x: 3, y: -3)
                            }
                        }
                    }
                    .buttonStyle(TotoroxPressScaleStyle(scale: 0.92))
                    .accessibilityLabel(language.text("notifications.title"))
                }

                if let onToggleTheme {
                    Button {
                        TotoroxHaptics.lightTap()
                        onToggleTheme()
                    } label: {
                        headerCircleButton(
                            systemName: themeManager.mode.iconName,
                            size: 15,
                            diameter: circleSize
                        )
                    }
                    .buttonStyle(TotoroxPressScaleStyle(scale: 0.92))
                    .accessibilityLabel(themeManager.mode.displayTitle(for: language))
                }

                // Settings Gear Button
                Button {
                    TotoroxHaptics.lightTap()
                    onSettingsTapped()
                } label: {
                    headerCircleButton(
                        systemName: "gearshape",
                        size: 15.5,
                        diameter: circleSize
                    )
                    .overlay(alignment: .topTrailing) {
                        if showsSettingsBadge {
                            Circle()
                                .fill(Color.orange)
                                .frame(width: 8, height: 8)
                                .overlay(
                                    Circle()
                                        .stroke(TotoroxTheme.pageBackground, lineWidth: 1.5)
                                )
                                .offset(x: -1, y: 1)
                        }
                    }
                }
                .buttonStyle(TotoroxPressScaleStyle(scale: 0.92))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private func headerCircleButton(systemName: String, size: CGFloat, diameter: CGFloat = 36) -> some View {
        ZStack {
            Circle()
                .fill(
                    useWhiteVibrantInk
                        ? Color.white.opacity(0.20)
                        : (useLightVibrantGlass ? Color.white.opacity(0.84) : TotoroxTheme.searchBackground)
                )
                .frame(width: diameter, height: diameter)
                .overlay(
                    Circle()
                        .strokeBorder(
                            useWhiteVibrantInk
                                ? Color.white.opacity(0.36)
                                : (useLightVibrantGlass ? Color.black.opacity(0.10) : Color.clear),
                            lineWidth: 0.9
                        )
                )
                .shadow(
                    color: useLightVibrantGlass ? Color.black.opacity(0.06) : Color.clear,
                    radius: 4,
                    x: 0,
                    y: 2
                )

            Image(systemName: systemName)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(useWhiteVibrantInk ? Color.white : TotoroxTheme.textPrimary)
        }
    }
}

// MARK: - Account Status Strip

struct AccountStatusBar: View {
    @ObservedObject private var license = LicenseManager.shared
    @Environment(\.appLanguage) private var language

    var onRedeemTapped: () -> Void
    var onLogoutTapped: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            // Username + Expiry + Quota
            HStack(spacing: 6) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(license.hasActivePlan ? TotoroxTheme.mintAccent : Color.orange)

                Text(license.username.isEmpty ? "—" : license.username)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                Text("•")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.6))

                Text(license.formattedExpiry(language: language, short: true))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(license.hasActivePlan ? TotoroxTheme.textSecondary : Color.orange)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                Text(license.formattedRemainingUses(language: language))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(license.hasActivePlan ? TotoroxTheme.mintAccent : Color.orange)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background((license.hasActivePlan ? TotoroxTheme.mintAccent : Color.orange).opacity(0.12))
                    .clipShape(Capsule())
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }

            Spacer(minLength: 4)

            Button(action: onRedeemTapped) {
                HStack(spacing: 3) {
                    Image(systemName: "ticket.fill")
                        .font(.system(size: 10, weight: .semibold))
                    Text(language.text("account.status_redeem"))
                        .font(.system(size: 11, weight: .bold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(TotoroxTheme.mintAccent)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)

            Button(action: onLogoutTapped) {
                Image(systemName: "rectangle.portrait.and.arrow.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.orange)
                    .padding(6)
                    .background(Color.orange.opacity(0.12))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(language.text("account.logout_button"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(TotoroxTheme.activeCardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(TotoroxTheme.dividerColor, lineWidth: 1)
        )
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }
}

// MARK: - Hardware UDID Verification Card

struct DeviceVerificationCard: View {
    @ObservedObject private var license = LicenseManager.shared
    @Environment(\.appLanguage) private var language
    @Environment(\.openURL) private var openURL

    var compact: Bool = false
    var onDismiss: (() -> Void)? = nil

    var body: some View {
        let needsLocalResync = license.isServerUDIDVerifiedMissingLocalDevice
        let isModal = (onDismiss != nil)
        VStack(alignment: .leading, spacing: compact ? 10 : 12) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: needsLocalResync ? "arrow.triangle.2.circlepath.circle.fill" : "exclamationmark.shield.fill")
                    .font(.system(size: compact ? 17 : 19, weight: .semibold))
                    .foregroundStyle(Color.orange)
                    .frame(width: compact ? 32 : 34, height: compact ? 32 : 34)
                    .background(Color.orange.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                Text(language.text(needsLocalResync ? "udid.resync.title" : "udid.verify.title"))
                    .font(.system(size: compact ? 13.5 : 15.5, weight: .bold))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 4)

                if let onDismiss {
                    Button {
                        TotoroxHaptics.lightTap()
                        onDismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.65))
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(language.text("common.close"))
                }
            }

            Text(language.text(needsLocalResync ? "udid.resync.subtitle" : "udid.verify.subtitle"))
                .font(.system(size: compact ? 11.5 : 13))
                .lineSpacing(2)
                .foregroundStyle(TotoroxTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if !compact {
                VStack(alignment: .leading, spacing: 7) {
                    stepRow(number: "1", text: language.text("udid.verify.step1"))
                    stepRow(number: "2", text: language.text("udid.verify.step2"))
                    stepRow(number: "3", text: language.text("udid.verify.step3"))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(TotoroxTheme.searchBackground)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            Button {
                guard let url = license.prepareDeviceProfileURL() else { return }
                openURL(url)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "safari.fill")
                        .font(.system(size: 14, weight: .semibold))
                    Text(language.text(needsLocalResync ? "udid.resync.button" : "udid.verify.button"))
                        .font(.system(size: compact ? 13 : 14, weight: .bold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: compact ? 38 : 44)
                .background(
                    LinearGradient(
                        colors: [Color(red: 0.15, green: 0.39, blue: 0.92), Color(red: 0.23, green: 0.51, blue: 0.96)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(license.deviceProfileURL() == nil)
        }
        .padding(compact ? 12 : (isModal ? 18 : 16))
        .background(TotoroxTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: isModal ? 20 : 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: isModal ? 20 : 16, style: .continuous)
                .stroke(Color.orange.opacity(isModal ? 0.25 : 0.35), lineWidth: 1)
        )
        .shadow(
            color: Color.black.opacity(isModal ? 0.18 : 0.03),
            radius: isModal ? 20 : 6,
            x: 0,
            y: isModal ? 8 : 2
        )
    }

    private func stepRow(number: String, text: String) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Text(number)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(Color.orange)
                .frame(width: 18, height: 18)
                .background(Color.orange.opacity(0.14))
                .clipShape(Circle())
            Text(text)
                .font(.system(size: 12.5))
                .foregroundStyle(TotoroxTheme.textPrimary.opacity(0.86))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct DeviceVerificationCompactStrip: View {
    @ObservedObject private var license = LicenseManager.shared
    @Environment(\.appLanguage) private var language
    var onTap: () -> Void

    var body: some View {
        let needsLocalResync = license.isServerUDIDVerifiedMissingLocalDevice
        Button {
            TotoroxHaptics.lightTap()
            onTap()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: needsLocalResync ? "arrow.triangle.2.circlepath.circle.fill" : "exclamationmark.shield.fill")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Color.orange)

                Text(language.text(needsLocalResync ? "udid.resync.not_verified_short" : "udid.verify.not_verified_short"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 6)

                Text(language.text(needsLocalResync ? "udid.resync.cta_short" : "udid.verify.cta_short"))
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(Color.orange)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color.orange.opacity(0.8))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(TotoroxTheme.activeCardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.orange.opacity(0.35), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Progress Formatting & Unified Progress UI

enum TotoroxProgressFormatter {
    static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }

    static func formatBytesPair(completed: Int64, total: Int64) -> String {
        let done = formatBytes(completed)
        if total > 0 {
            let clamped = min(max(0, completed), total)
            return "\(formatBytes(clamped)) / \(formatBytes(total))"
        }
        return done
    }

    static func formatSpeed(_ bytesPerSecond: Double) -> String {
        guard bytesPerSecond >= 1024, bytesPerSecond.isFinite else { return "" }
        let formatted = ByteCountFormatter.string(
            fromByteCount: Int64(bytesPerSecond.rounded()),
            countStyle: .file
        )
        return "\(formatted)/s"
    }

    static func formatElapsed(_ seconds: Int) -> String {
        let s = max(0, seconds)
        let mins = s / 60
        let secs = s % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}

/// Sleek animated progress track with smooth gradient fill, subtle shimmer sweep,
/// and true gliding indeterminate animation when `fraction == nil`.
struct TotoroxLinearProgressBar: View {
    var fraction: Double?
    var accentColor: Color = TotoroxTheme.mintAccent
    var height: CGFloat = 7

    @State private var indeterminatePhase: CGFloat = 0
    @State private var shimmerPhase: CGFloat = -0.35

    private var clampedFraction: Double? {
        guard let fraction, fraction.isFinite else { return nil }
        return min(max(fraction, 0.0), 1.0)
    }

    var body: some View {
        let isIndeterminate = clampedFraction == nil
        let showShimmer = (clampedFraction ?? 1.0) > 0.01 && (clampedFraction ?? 1.0) < 0.995

        GeometryReader { geo in
            let totalWidth = max(geo.size.width, 1)
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(accentColor.opacity(0.15))
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(accentColor.opacity(0.12), lineWidth: 0.5)
                    )

                if let frac = clampedFraction {
                    let fillWidth = frac > 0.001
                        ? max(height, totalWidth * CGFloat(frac))
                        : 0
                    ZStack(alignment: .leading) {
                        Capsule(style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        accentColor.opacity(0.84),
                                        accentColor
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )

                        if showShimmer {
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.0),
                                    Color.white.opacity(0.38),
                                    Color.white.opacity(0.0)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .frame(width: max(36, fillWidth * 0.42))
                            .offset(x: shimmerPhase * fillWidth)
                        }
                    }
                    .frame(width: fillWidth, height: height)
                    .clipShape(Capsule(style: .continuous))
                    .animation(.easeOut(duration: 0.22), value: frac)
                } else {
                    let pillWidth = max(44, totalWidth * 0.36)
                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    accentColor.opacity(0.32),
                                    accentColor,
                                    accentColor.opacity(0.32)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: pillWidth, height: height)
                        .offset(x: indeterminatePhase * max(0, totalWidth - pillWidth))
                }
            }
        }
        .frame(height: height)
        .repeatingEffect(
            $indeterminatePhase,
            from: 0,
            to: 1,
            animation: .easeInOut(duration: 1.05),
            autoreverses: true,
            enabled: isIndeterminate
        )
        .repeatingEffect(
            $shimmerPhase,
            from: -0.45,
            to: 1.15,
            animation: .linear(duration: 1.45),
            autoreverses: false,
            enabled: !isIndeterminate && showShimmer
        )
    }
}

struct TotoroxProgressCard: View {
    let title: String
    var detailText: String = ""
    var trailingDetailText: String = ""
    var badgeText: String? = nil
    var fraction: Double? = nil
    var showLiveElapsedWhenIndeterminate: Bool = true
    var accentColor: Color = TotoroxTheme.mintAccent
    var titleColor: Color? = nil
    var detailColor: Color? = nil
    var backgroundColor: Color? = nil
    var borderColor: Color? = nil
    var cornerRadius: CGFloat = 15
    var isCancelling: Bool = false
    var onCancel: (() -> Void)? = nil

    @Environment(\.appLanguage) private var language
    @State private var startedAt: Date = Date()

    private var clampedFraction: Double? {
        guard let fraction, fraction.isFinite else { return nil }
        return min(max(fraction, 0.0), 1.0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                    .tint(accentColor)

                Text(title)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(titleColor ?? TotoroxTheme.textPrimary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 6)

                statusBadge

                if let onCancel {
                    Button(action: onCancel) {
                        Text(
                            isCancelling
                                ? language.text("folders.task.cancelling")
                                : language.text("common.cancel")
                        )
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color.red)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.red.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                    .disabled(isCancelling)
                }
            }

            TotoroxLinearProgressBar(
                fraction: clampedFraction,
                accentColor: accentColor,
                height: 7
            )

            if !detailText.isEmpty || !trailingDetailText.isEmpty {
                HStack(alignment: .center, spacing: 8) {
                    if !detailText.isEmpty {
                        Text(detailText)
                            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(detailColor ?? TotoroxTheme.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer(minLength: 6)

                    if !trailingDetailText.isEmpty {
                        Text(trailingDetailText)
                            .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(accentColor)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(backgroundColor ?? TotoroxTheme.activeCardBackground)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(borderColor ?? TotoroxTheme.cardBorderColor, lineWidth: 0.8)
        )
        .shadow(color: backgroundColor == nil ? TotoroxTheme.shadowColor : .clear, radius: 8, x: 0, y: 3)
        .onAppear {
            startedAt = Date()
        }
    }

    @ViewBuilder
    private var statusBadge: some View {
        if let customBadge = badgeText, !customBadge.isEmpty {
            Text(customBadge)
                .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                .foregroundStyle(accentColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(accentColor.opacity(0.13), in: Capsule())
                .fixedSize(horizontal: true, vertical: false)
        } else if let frac = clampedFraction {
            Text("\(Int((frac * 100).rounded()))%")
                .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                .foregroundStyle(accentColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(accentColor.opacity(0.13), in: Capsule())
                .fixedSize(horizontal: true, vertical: false)
        } else if showLiveElapsedWhenIndeterminate {
            TimelineView(.periodic(from: startedAt, by: 1.0)) { context in
                let elapsed = max(0, Int(context.date.timeIntervalSince(startedAt)))
                Text(TotoroxProgressFormatter.formatElapsed(elapsed))
                    .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(accentColor.opacity(0.12), in: Capsule())
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
    }
}

// MARK: - Reusable Tactile Button Style & Sheet Chrome

struct TotoroxPressScaleStyle: ButtonStyle {
    var scale: CGFloat = 0.97
    var pressedOpacity: Double = 0.92
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1.0)
            .opacity(configuration.isPressed ? pressedOpacity : 1.0)
            .animation(
                reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.76),
                value: configuration.isPressed
            )
    }
}

struct TotoroxSheetChromeModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(24)
        } else {
            content
                .presentationDragIndicator(.visible)
        }
    }
}

extension View {
    func totoroxSheetChrome() -> some View {
        modifier(TotoroxSheetChromeModifier())
    }
}

// MARK: - Reusable Search Bar Component

struct TotoroxSearchBar: View {
    @Binding var text: String
    var placeholder: String? = nil
    var onFilterTapped: (() -> Void)? = nil
    var horizontalInset: CGFloat = 16
    var onFocusChange: ((Bool) -> Void)? = nil
    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appLanguage) private var language

    var body: some View {
        let promptText = placeholder ?? language.text("search.default_placeholder")
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15.5, weight: .semibold))
                .foregroundStyle(isFocused ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary)

            TextField(
                "",
                text: $text,
                prompt: Text(promptText).foregroundColor(TotoroxTheme.textSecondary)
            )
            .font(.system(size: 15))
            .foregroundStyle(TotoroxTheme.textPrimary)
            .tint(TotoroxTheme.mintAccent)
            .submitLabel(.search)
            .autocorrectionDisabled()
            .focused($isFocused)
            .onChange(of: isFocused) { focused in
                onFocusChange?(focused)
            }

            if !text.isEmpty {
                Button {
                    TotoroxHaptics.lightTap()
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                        text = ""
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.75))
                        .frame(width: 40, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(TotoroxPressScaleStyle(scale: 0.9))
                .accessibilityLabel(language.text("modstore.search.clear"))
                .transition(.opacity)
            }

            if let onFilter = onFilterTapped {
                Button {
                    TotoroxHaptics.lightTap()
                    onFilter()
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .frame(width: 40, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(TotoroxPressScaleStyle(scale: 0.9))
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, text.isEmpty && onFilterTapped == nil ? 14 : 4)
        .frame(height: 44)
        .background(TotoroxTheme.searchBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isFocused ? TotoroxTheme.mintAccent.opacity(0.72) : TotoroxTheme.cardBorderColor,
                    lineWidth: isFocused ? 1.25 : 0.8
                )
        )
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isFocused)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: text.isEmpty)
        .padding(.horizontal, horizontalInset)
    }
}

struct TotoroxSearchReset: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button {
            TotoroxHaptics.lightTap()
            action()
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(TotoroxTheme.textPrimary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(TotoroxTheme.mintAccent.opacity(0.14), in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(TotoroxPressScaleStyle())
    }
}

// MARK: - Reusable Pill Badge Component

struct TotoroxBadge: View {
    let title: String
    var isAccent: Bool = false

    var body: some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(isAccent ? .white : TotoroxTheme.badgeText)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(isAccent ? TotoroxTheme.mintAccent : TotoroxTheme.badgeBackground)
            .clipShape(Capsule())
    }
}

// MARK: - Reusable Primary Button

struct TotoroxPrimaryButton: View {
    let title: String
    var icon: String? = nil
    var isLoading: Bool = false
    var isEnabled: Bool = true
    let action: () -> Void

    var body: some View {
        let activeAppearance = isEnabled || isLoading
        Button(action: action) {
            HStack(spacing: 8) {
                if isLoading {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: .white))
                        .scaleEffect(0.9)
                } else if let icon = icon {
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(activeAppearance ? TotoroxTheme.mintAccent : TotoroxTheme.disabledBackground)
            .foregroundColor(activeAppearance ? .white : TotoroxTheme.disabledText)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        activeAppearance ? Color.white.opacity(0.18) : Color.clear,
                        lineWidth: 0.8
                    )
            )
            .shadow(color: activeAppearance ? TotoroxTheme.mintAccent.opacity(0.28) : Color.clear, radius: 8, x: 0, y: 4)
        }
        .disabled(!isEnabled || isLoading)
        .buttonStyle(TotoroxPressScaleStyle(scale: 0.97))
    }
}

// MARK: - Reusable Pill Selector

struct TotoroxPillSelector<T: Hashable>: View {
    let items: [T]
    @Binding var selected: T
    let titleProvider: (T) -> String
    @Namespace private var pillNamespace

    var body: some View {
        HStack(spacing: 6) {
            ForEach(items, id: \.self) { item in
                let isSelected = (item == selected)
                Button(action: {
                    TotoroxHaptics.lightTap()
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.80)) {
                        selected = item
                    }
                }) {
                    Text(titleProvider(item))
                        .font(.system(size: 13, weight: isSelected ? .bold : .medium, design: .rounded))
                        .foregroundColor(isSelected ? .white : TotoroxTheme.textSecondary)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 8)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(TotoroxTheme.mintAccent)
                                    .matchedGeometryEffect(id: "totoroxPillHighlight", in: pillNamespace)
                            } else {
                                Capsule()
                                    .fill(TotoroxTheme.searchBackground)
                            }
                        }
                }
                .buttonStyle(TotoroxPressScaleStyle(scale: 0.95))
            }
        }
    }
}

// MARK: - Legacy Compatibility Shims (AppTheme, AppCardBorder, AppRowIcon, AppSearchField, AppLogo)

enum AppTheme {
    static var accent: Color { TotoroxTheme.mintAccent }
    static var pageBackground: Color { TotoroxTheme.pageBackground }
    static var consoleBackground: Color { TotoroxTheme.pageBackground }
    static let pageInset: CGFloat = 16
    static let rowIconSize: CGFloat = 17
    static let rowIconFrame: CGFloat = 28
    static let fileRowIconSize: CGFloat = 17
    static let fileRowIconFrame: CGFloat = 30
    static let fileRowHeight: CGFloat = 60
    static let appIconSize: CGFloat = 32
    static let emptyIconSize: CGFloat = 30
    static let selectionIconSize: CGFloat = 18
    static let contentCardCornerRadius: CGFloat = 20
    static let contentCardInset: CGFloat = 16
    static let contentCardPadding: CGFloat = 16
}

struct AppCardBorder: View {
    var body: some View {
        RoundedRectangle(cornerRadius: AppTheme.contentCardCornerRadius, style: .continuous)
            .strokeBorder(Color(uiColor: .separator).opacity(0.22), lineWidth: 0.5)
            .accessibilityHidden(true)
    }
}

struct AppRowIcon: View {
    let systemName: String
    var tint: Color = AppTheme.accent
    var symbolSize: CGFloat = AppTheme.rowIconSize
    var frameSize: CGFloat = AppTheme.rowIconFrame

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(tint.opacity(0.12))
            Image(systemName: systemName)
                .font(.system(size: symbolSize, weight: .medium))
                .foregroundStyle(tint)
        }
        .frame(width: frameSize, height: frameSize)
        .accessibilityHidden(true)
    }
}

struct AppSearchField: View {
    @Binding var text: String
    var placeholder: String = "Search"
    var clearLabel: String = "Clear search"

    init(text: Binding<String>, placeholder: String = "Search", clearLabel: String = "Clear search") {
        self._text = text
        self.placeholder = placeholder
        self.clearLabel = clearLabel
    }

    init(text: Binding<String>, prompt: String, clearLabel: String = "Clear search") {
        self._text = text
        self.placeholder = prompt
        self.clearLabel = clearLabel
    }

    var body: some View {
        TotoroxSearchBar(text: $text, placeholder: placeholder)
    }
}

struct AppLogo: View {
    var size: CGFloat = 44

    var body: some View {
        Group {
            if let icon = UIImage(named: "AppLogo") ?? UIImage(named: "AppAvatar") ?? UIImage(named: "AppIcon") {
                Image(uiImage: icon)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "app.fill")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(AppTheme.accent)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        .accessibilityHidden(true)
    }
}

// MARK: - Share Sheet Helper

/// Chuẩn bị bản sao/hardlink ổn định trong `Caches/TotoroxShareStaging/` để các Share Extension
/// (đặc biệt Telegram, Zalo, AirDrop, Save to Files) luôn đọc được file trọn vẹn ngay cả khi
/// file gốc nằm trong `tmp/`, `Library/Caches/`, container app khác, hoặc bị caller dọn ở `onDismiss`.
enum TotoroxShareStaging {
    private static let folderName = "TotoroxShareStaging"
    private static let retentionInterval: TimeInterval = 30 * 60

    static var rootDirectory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent(folderName, isDirectory: true)
    }

    static func prepareShareItems(_ rawItems: [Any]) -> [Any] {
        pruneExpiredAsync()
        return rawItems.map { item in
            guard let url = item as? URL, url.isFileURL else {
                return item
            }
            let stagedURL = stageFileIfPossible(from: url)
            return TotoroxShareFileItemSource(fileURL: stagedURL)
        }
    }

    private static func stageFileIfPossible(from sourceURL: URL) -> URL {
        let fm = FileManager.default
        let hasScope = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if hasScope { sourceURL.stopAccessingSecurityScopedResource() }
        }
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: sourceURL.path, isDirectory: &isDir), !isDir.boolValue else {
            return sourceURL
        }

        let stagingDir = rootDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        } catch {
            return sourceURL
        }

        let rawName = sourceURL.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        let invalidChars = CharacterSet(charactersIn: "/\\:\0")
        let cleanName = rawName.components(separatedBy: invalidChars).joined(separator: "_")
        let finalName = cleanName.isEmpty ? "Totorox_File" : cleanName
        let stagedURL = stagingDir.appendingPathComponent(finalName, isDirectory: false)

        // Ưu tiên hardlink O(1) trên APFS: không tốn thêm dung lượng và giữ nguyên inode kể cả khi
        // tệp gốc trong tmp/Caches bị xoá sau khi sheet đóng.
        if (try? fm.linkItem(at: sourceURL, to: stagedURL)) != nil {
            return stagedURL
        }
        if (try? fm.copyItem(at: sourceURL, to: stagedURL)) != nil {
            return stagedURL
        }
        var coordError: NSError?
        var copied = false
        NSFileCoordinator().coordinate(readingItemAt: sourceURL, options: [], error: &coordError) { readableURL in
            try? fm.removeItem(at: stagedURL)
            copied = (try? fm.copyItem(at: readableURL, to: stagedURL)) != nil
        }
        if copied {
            return stagedURL
        }
        try? fm.removeItem(at: stagingDir)
        return sourceURL
    }

    static func pruneExpiredAsync() {
        let root = rootDirectory
        let cutoff = Date().addingTimeInterval(-retentionInterval)
        DispatchQueue.global(qos: .utility).async {
            let fm = FileManager.default
            guard let dirs = try? fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.contentModificationDateKey, .creationDateKey],
                options: [.skipsHiddenFiles]
            ) else { return }
            for dir in dirs {
                let vals = try? dir.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])
                let stamp = vals?.contentModificationDate ?? vals?.creationDate ?? .distantPast
                if stamp < cutoff {
                    try? fm.removeItem(at: dir)
                }
            }
        }
    }
}

final class TotoroxShareFileItemSource: NSObject, UIActivityItemSource {
    let fileURL: URL

    init(fileURL: URL) {
        self.fileURL = fileURL
        super.init()
    }

    func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
        fileURL
    }

    func activityViewController(
        _ activityViewController: UIActivityViewController,
        itemForActivityType activityType: UIActivity.ActivityType?
    ) -> Any? {
        fileURL
    }

    func activityViewController(
        _ activityViewController: UIActivityViewController,
        subjectForActivityType activityType: UIActivity.ActivityType?
    ) -> String {
        fileURL.lastPathComponent
    }

    func activityViewController(
        _ activityViewController: UIActivityViewController,
        dataTypeIdentifierForActivityType activityType: UIActivity.ActivityType?
    ) -> String {
        let ext = fileURL.pathExtension.lowercased()
        switch ext {
        case "zip":
            return UTType.zip.identifier
        case "toto":
            return TotoUTTypes.totoPackage.identifier
        case "3105":
            return TotoUTTypes.patch3105Package.identifier
        default:
            if !ext.isEmpty, let ut = UTType(filenameExtension: ext) {
                return ut.identifier
            }
            return UTType.data.identifier
        }
    }
}

struct ActivityViewControllerWrapper: UIViewControllerRepresentable {
    let activityItems: [Any]
    var applicationActivities: [UIActivity]? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let prepared = context.coordinator.prepareIfNeeded(rawItems: activityItems)
        let vc = UIActivityViewController(activityItems: prepared, applicationActivities: applicationActivities)
        if let popover = vc.popoverPresentationController {
            let bounds = UIScreen.main.bounds
            popover.sourceRect = CGRect(x: bounds.midX, y: bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        vc.completionWithItemsHandler = { _, _, _, _ in
            TotoroxShareStaging.pruneExpiredAsync()
        }
        return vc
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}

    final class Coordinator {
        private var cachedItems: [Any]?

        func prepareIfNeeded(rawItems: [Any]) -> [Any] {
            if let cachedItems {
                return cachedItems
            }
            let prepared = TotoroxShareStaging.prepareShareItems(rawItems)
            cachedItems = prepared
            return prepared
        }
    }
}

// MARK: - Document Picker Helper

struct DocumentPickerWrapper: UIViewControllerRepresentable {
    var allowedContentTypes: [UTType] = [.data, .item]
    var asCopy: Bool = true
    var onPick: (URL) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        // iOS requires `asCopy: false` when picking `.folder` (security-scoped directory access).
        let effectiveAsCopy = allowedContentTypes.contains(.folder) ? false : asCopy
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: allowedContentTypes,
            asCopy: effectiveAsCopy
        )
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void

        init(onPick: @escaping (URL) -> Void) {
            self.onPick = onPick
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let first = urls.first {
                onPick(first)
            }
        }
    }
}

// MARK: - Disk + Memory Image Cache (Hiện ảnh tức thì)

final class TotoroxImageCache: @unchecked Sendable {
    static let shared = TotoroxImageCache()

    private let memoryCache = NSCache<NSString, UIImage>()
    private let cacheDir: URL

    private init() {
        memoryCache.countLimit = 500
        memoryCache.totalCostLimit = 32 * 1024 * 1024
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        cacheDir = base.appendingPathComponent("TotoroxIconCache", isDirectory: true)
    }

    private func fileURL(for url: URL) -> URL {
        let key = url.absoluteString
        let hash = key.utf8.reduce(UInt64(5381)) { ($0 &<< 5) &+ $0 &+ UInt64($1) }
        return cacheDir.appendingPathComponent("\(hash).img")
    }

    // View construction must never touch the file system or decode pixels.
    func cachedImage(for url: URL) -> UIImage? {
        memoryCache.object(forKey: url.absoluteString as NSString)
    }

    private let loader = RemoteImageLoader()

    func loadImage(from url: URL, maxPixelSize: CGFloat = 220) async -> UIImage? {
        if let cached = cachedImage(for: url) { return cached }
        let image = await loader.load(url, diskURL: fileURL(for: url), maxPixelSize: maxPixelSize)
        if let image {
            memoryCache.setObject(image, forKey: url.absoluteString as NSString, cost: image.decodedByteCost)
        }
        return image
    }
}

struct CachedRemoteImage<Placeholder: View>: View {
    let url: URL
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var uiImage: UIImage?
    @State private var loadedURL: URL?

    init(url: URL, @ViewBuilder placeholder: @escaping () -> Placeholder) {
        self.url = url
        self.placeholder = placeholder
        let cached = TotoroxImageCache.shared.cachedImage(for: url)
        _uiImage = State(initialValue: cached)
        _loadedURL = State(initialValue: cached != nil ? url : nil)
    }

    var body: some View {
        Group {
            if let uiImage, loadedURL == url {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
            } else {
                placeholder()
            }
        }
        .task(id: url) {
            if loadedURL == url, uiImage != nil {
                return
            }
            if let cached = TotoroxImageCache.shared.cachedImage(for: url) {
                uiImage = cached
                loadedURL = url
                return
            }
            if loadedURL != url {
                uiImage = nil
                loadedURL = nil
            }
            if let loaded = await TotoroxImageCache.shared.loadImage(from: url), !Task.isCancelled {
                uiImage = loaded
                loadedURL = url
            }
        }
    }
}

// MARK: - Unified Friendly Error Popup & Report Flow

struct AppErrorPresentation: Identifiable, Equatable {
    let id = UUID()
    let message: String
    let rawError: String
    let action: String
    let endpoint: String
    let httpStatus: Int
    let errorCode: String
    let context: [String: String]

    static func == (lhs: AppErrorPresentation, rhs: AppErrorPresentation) -> Bool {
        lhs.id == rhs.id
    }

    static func message(
        _ text: String,
        action: String = "ui_error",
        endpoint: String = "",
        rawError: String? = nil,
        context: [String: String] = [:]
    ) -> AppErrorPresentation {
        let cleaned = sanitizeForDisplay(text)
        return AppErrorPresentation(
            message: cleaned,
            rawError: rawError ?? text,
            action: action,
            endpoint: endpoint,
            httpStatus: 0,
            errorCode: "client_message",
            context: context
        )
    }

    static func from(
        _ error: Error,
        action: String,
        endpoint: String = "",
        context: [String: String] = [:]
    ) -> AppErrorPresentation {
        let lang = AppLanguage.current

        if let apiError = error as? APIServiceError {
            return AppErrorPresentation(
                message: apiError.errorDescription ?? lang.text("api.error.server_internal"),
                rawError: apiError.rawTechnicalDetail,
                action: action,
                endpoint: endpoint,
                httpStatus: apiError.httpStatusCode,
                errorCode: "api_error",
                context: context
            )
        }

        if let urlError = error as? URLError {
            let friendly: String
            switch urlError.code {
            case .timedOut:
                friendly = lang.text("api.error.timeout")
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                friendly = lang.text("api.error.offline")
            default:
                friendly = lang.text("api.error.transport_friendly")
            }
            return AppErrorPresentation(
                message: friendly,
                rawError: "URLError(\(urlError.code.rawValue)): \(urlError.localizedDescription)",
                action: action,
                endpoint: endpoint,
                httpStatus: 0,
                errorCode: "url_error_\(urlError.code.rawValue)",
                context: context
            )
        }

        let raw = error.localizedDescription
        let friendly = sanitizeForDisplay(raw)
        return AppErrorPresentation(
            message: friendly,
            rawError: "\(type(of: error)): \(raw)",
            action: action,
            endpoint: endpoint,
            httpStatus: 0,
            errorCode: String(describing: type(of: error)),
            context: context
        )
    }

    static func sanitizeForDisplay(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return AppLanguage.current.text("api.error.server_internal")
        }
        let low = trimmed.lowercased()
        if low.contains("timed out") || low.contains("timeout") {
            return AppLanguage.current.text("api.error.timeout")
        }
        if low.contains("offline") || low.contains("not connected to the internet") {
            return AppLanguage.current.text("api.error.offline")
        }
        if APIServiceError.containsTechnicalJargon(trimmed) {
            return AppLanguage.current.text("api.error.server_internal")
        }
        return trimmed
    }
}

struct TotoroxErrorModalView: View {
    let presentation: AppErrorPresentation
    let onDismiss: () -> Void

    @Environment(\.appLanguage) private var language
    @ObservedObject private var licenseManager = LicenseManager.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .headline) private var titleSize: CGFloat = 18.5
    @ScaledMetric(relativeTo: .subheadline) private var bodySize: CGFloat = 14

    @State private var isReporting: Bool = false
    @State private var didReport: Bool = false

    private var isDark: Bool { colorScheme == .dark }
    private var errorRed: Color { Color(red: 0.90, green: 0.24, blue: 0.25) }

    var body: some View {
        ZStack {
            Color.black.opacity(isDark ? 0.65 : 0.48)
                .ignoresSafeArea()
                .onTapGesture {
                    if !isReporting {
                        onDismiss()
                    }
                }

            ViewThatFits(in: .vertical) {
                modalCard
                    .fixedSize(horizontal: false, vertical: true)
                ScrollView(showsIndicators: false) {
                    modalCard
                }
            }
            .frame(maxWidth: 360)
            .padding(.horizontal, 22)
            .padding(.vertical, 24)
            .transition(
                reduceMotion
                    ? .opacity
                    : .scale(scale: 0.95).combined(with: .opacity)
            )
        }
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86), value: presentation.id)
        .onAppear {
            TotoroxHaptics.error()
        }
    }

    private var modalCard: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(errorRed.opacity(isDark ? 0.22 : 0.13))
                    .frame(width: 56, height: 56)
                Circle()
                    .strokeBorder(errorRed.opacity(0.26), lineWidth: 1)
                    .frame(width: 56, height: 56)
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(errorRed)
            }

            VStack(spacing: 8) {
                Text(language.text("common.notice"))
                    .font(.system(size: titleSize, weight: .bold, design: .rounded))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                Text(presentation.message)
                    .font(.system(size: bodySize))
                    .foregroundStyle(TotoroxTheme.textPrimary.opacity(0.84))
                    .multilineTextAlignment(.center)
                    .lineSpacing(3.5)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 4)

            HStack(spacing: 10) {
                Button {
                    submitReport()
                } label: {
                    HStack(spacing: 6) {
                        if isReporting {
                            ProgressView()
                                .progressViewStyle(.circular)
                                .tint(.white)
                                .scaleEffect(0.8)
                        } else {
                            Image(systemName: didReport ? "checkmark.circle.fill" : "exclamationmark.bubble.fill")
                                .font(.system(size: 14, weight: .semibold))
                        }
                        Text(didReport ? language.text("error.popup.reported") : language.text("error.popup.report"))
                            .font(.system(size: 14.5, weight: .bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(errorRed, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isReporting || didReport)

                Button {
                    onDismiss()
                } label: {
                    Text(language.text("error.popup.ok"))
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(TotoroxTheme.mintAccent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .shadow(color: TotoroxTheme.mintAccent.opacity(0.24), radius: 6, x: 0, y: 3)
                }
                .buttonStyle(.plain)
                .disabled(isReporting)
            }
        }
        .padding(20)
        .overlay(alignment: .topTrailing) {
            if !isReporting {
                Button {
                    TotoroxHaptics.lightTap()
                    onDismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.65))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(language.text("common.close"))
                .padding(14)
            }
        }
        .background(TotoroxTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(errorRed.opacity(isDark ? 0.34 : 0.22), lineWidth: 1)
        )
        .shadow(color: .black.opacity(isDark ? 0.50 : 0.16), radius: 24, x: 0, y: 10)
    }

    private func submitReport() {
        guard !isReporting, !didReport else { return }
        isReporting = true
        let token = licenseManager.authToken
        let hwid = licenseManager.deviceIdentifier
        Task {
            _ = await APIService.shared.reportError(
                action: presentation.action,
                endpoint: presentation.endpoint,
                httpStatus: presentation.httpStatus,
                errorCode: presentation.errorCode,
                userMessage: presentation.message,
                rawError: presentation.rawError,
                token: token,
                hwid: hwid,
                context: presentation.context
            )
            await MainActor.run {
                isReporting = false
                didReport = true
            }
            try? await Task.sleep(nanoseconds: 700_000_000)
            await MainActor.run {
                onDismiss()
            }
        }
    }
}

// MARK: - Unified App Alert Dialogs (Prominent Soft Mint Clean)

enum TotoroxDialogTone {
    case mint
    case warning
    case destructive

    var color: Color {
        switch self {
        case .mint:
            return TotoroxTheme.mintAccent
        case .warning:
            return Color.orange
        case .destructive:
            return Color(red: 0.90, green: 0.24, blue: 0.25)
        }
    }
}

struct TotoroxDialogAction {
    let title: String
    var isDestructive: Bool = false
    let action: () -> Void
}

struct TotoroxDialogCard<Accessory: View>: View {
    let icon: String
    var tone: TotoroxDialogTone = .mint
    let title: String
    var message: String? = nil
    var highlightText: String? = nil
    var primaryAction: TotoroxDialogAction
    var secondaryAction: TotoroxDialogAction? = nil
    var onDismiss: (() -> Void)? = nil
    @ViewBuilder let accessory: () -> Accessory

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appLanguage) private var language
    @ScaledMetric(relativeTo: .headline) private var titleSize: CGFloat = 18.5
    @ScaledMetric(relativeTo: .subheadline) private var bodySize: CGFloat = 14

    private var isDark: Bool { colorScheme == .dark }

    private var primaryButtonFill: Color {
        if primaryAction.isDestructive {
            return TotoroxDialogTone.destructive.color
        }
        return tone == .warning ? TotoroxTheme.mintAccent : tone.color
    }

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(tone.color.opacity(isDark ? 0.22 : 0.13))
                    .frame(width: 56, height: 56)
                Circle()
                    .strokeBorder(tone.color.opacity(0.25), lineWidth: 1)
                    .frame(width: 56, height: 56)
                Image(systemName: icon)
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(tone.color)
            }

            VStack(spacing: 8) {
                Text(title)
                    .font(.system(size: titleSize, weight: .bold, design: .rounded))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                if let message, !message.isEmpty {
                    Text(message)
                        .font(.system(size: bodySize))
                        .lineSpacing(3.5)
                        .foregroundStyle(TotoroxTheme.textPrimary.opacity(0.84))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 4)

            if let highlightText, !highlightText.isEmpty {
                Text(highlightText)
                    .font(.system(size: 13.5, weight: .bold, design: .rounded))
                    .foregroundStyle(tone == .mint ? TotoroxTheme.mintAccent : TotoroxTheme.textPrimary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity)
                    .background(tone.color.opacity(isDark ? 0.16 : 0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(tone.color.opacity(0.24), lineWidth: 0.8)
                    )
            }

            accessory()

            actionButtons
        }
        .padding(20)
        .overlay(alignment: .topTrailing) {
            if let onDismiss {
                Button {
                    TotoroxHaptics.lightTap()
                    onDismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.65))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(TotoroxPressScaleStyle(scale: 0.90))
                .accessibilityLabel(language.text("common.close"))
                .padding(14)
            }
        }
        .background(TotoroxTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(tone.color.opacity(isDark ? 0.28 : 0.18), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(isDark ? 0.45 : 0.14), radius: 24, x: 0, y: 10)
    }

    @ViewBuilder
    private var actionButtons: some View {
        if let secondary = secondaryAction {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    secondaryButtonView(secondary, fixedLabel: true)
                    primaryButtonView(primaryAction, fixedLabel: true)
                }

                VStack(spacing: 10) {
                    primaryButtonView(primaryAction, fixedLabel: false)
                    secondaryButtonView(secondary, fixedLabel: false)
                }
            }
        } else {
            primaryButtonView(primaryAction, fixedLabel: false)
        }
    }

    private func primaryButtonView(_ actionItem: TotoroxDialogAction, fixedLabel: Bool) -> some View {
        Button {
            TotoroxHaptics.lightTap()
            actionItem.action()
        } label: {
            Text(actionItem.title)
                .font(.system(size: 14.5, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: fixedLabel, vertical: false)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(primaryButtonFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: primaryButtonFill.opacity(0.24), radius: 6, x: 0, y: 3)
        }
        .buttonStyle(TotoroxPressScaleStyle(scale: 0.97))
    }

    private func secondaryButtonView(_ actionItem: TotoroxDialogAction, fixedLabel: Bool) -> some View {
        Button {
            TotoroxHaptics.lightTap()
            actionItem.action()
        } label: {
            Text(actionItem.title)
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(TotoroxTheme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: fixedLabel, vertical: false)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(TotoroxTheme.searchBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(TotoroxTheme.cardBorderColor, lineWidth: 0.8)
                )
        }
        .buttonStyle(TotoroxPressScaleStyle(scale: 0.97))
    }
}

extension TotoroxDialogCard where Accessory == EmptyView {
    init(
        icon: String,
        tone: TotoroxDialogTone = .mint,
        title: String,
        message: String? = nil,
        highlightText: String? = nil,
        primaryAction: TotoroxDialogAction,
        secondaryAction: TotoroxDialogAction? = nil,
        onDismiss: (() -> Void)? = nil
    ) {
        self.icon = icon
        self.tone = tone
        self.title = title
        self.message = message
        self.highlightText = highlightText
        self.primaryAction = primaryAction
        self.secondaryAction = secondaryAction
        self.onDismiss = onDismiss
        self.accessory = { EmptyView() }
    }
}

struct TotoroxDialogInputField: View {
    let placeholder: String
    @Binding var text: String
    var isSecure: Bool = false
    var submitLabel: SubmitLabel = .done
    var onSubmit: (() -> Void)? = nil

    var body: some View {
        Group {
            if isSecure {
                SecureField(
                    "",
                    text: $text,
                    prompt: Text(placeholder).foregroundColor(TotoroxTheme.textSecondary)
                )
            } else {
                TextField(
                    "",
                    text: $text,
                    prompt: Text(placeholder).foregroundColor(TotoroxTheme.textSecondary)
                )
            }
        }
        .font(.system(size: 15))
        .foregroundStyle(TotoroxTheme.textPrimary)
        .tint(TotoroxTheme.mintAccent)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .submitLabel(submitLabel)
        .onSubmit {
            onSubmit?()
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
        .background(TotoroxTheme.searchBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - Centered Notification Modal Overlay

private struct TotoroxCenteredOverlayModifier<ModalContent: View>: ViewModifier {
    let isPresented: Bool
    let maxWidth: CGFloat
    let dismissOnBackdropTap: Bool
    let onDismiss: () -> Void
    @ViewBuilder let modalContent: () -> ModalContent

    @ObservedObject private var themeManager = ThemeManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay {
                if isPresented {
                    ZStack {
                        Color.black.opacity(themeManager.mode == .dark ? 0.62 : 0.45)
                            .ignoresSafeArea()
                            .onTapGesture {
                                guard dismissOnBackdropTap else { return }
                                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                                    onDismiss()
                                }
                            }

                        ViewThatFits(in: .vertical) {
                            modalContent()
                                .fixedSize(horizontal: false, vertical: true)
                            ScrollView(showsIndicators: false) {
                                modalContent()
                            }
                        }
                        .frame(maxWidth: maxWidth)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 24)
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .opacity.combined(with: .scale(scale: 0.96))
                        )
                    }
                    .zIndex(999)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isPresented)
    }
}

private struct TotoroxUDIDAlertModifier: ViewModifier {
    @Binding var alertItem: LicenseManager.UDIDVerificationAlert?
    @Environment(\.appLanguage) private var language

    func body(content: Content) -> some View {
        let isSuccess = alertItem?.title == language.text("udid.verify.alert.success_title")
        content.totoroxCenteredOverlay(
            isPresented: alertItem != nil,
            maxWidth: 360,
            onDismiss: { alertItem = nil }
        ) {
            if let alertItem {
                TotoroxDialogCard(
                    icon: isSuccess ? "checkmark.shield.fill" : "exclamationmark.shield.fill",
                    tone: isSuccess ? .mint : .warning,
                    title: alertItem.title,
                    message: alertItem.message,
                    primaryAction: TotoroxDialogAction(title: language.text("common.ok")) {
                        self.alertItem = nil
                    },
                    onDismiss: { self.alertItem = nil }
                )
            }
        }
    }
}

extension View {
    func totoroxCenteredOverlay<ModalContent: View>(
        isPresented: Bool,
        maxWidth: CGFloat = 380,
        dismissOnBackdropTap: Bool = true,
        onDismiss: @escaping () -> Void,
        @ViewBuilder content: @escaping () -> ModalContent
    ) -> some View {
        modifier(
            TotoroxCenteredOverlayModifier(
                isPresented: isPresented,
                maxWidth: maxWidth,
                dismissOnBackdropTap: dismissOnBackdropTap,
                onDismiss: onDismiss,
                modalContent: content
            )
        )
    }

    func totoroxUDIDAlert(_ binding: Binding<LicenseManager.UDIDVerificationAlert?>) -> some View {
        modifier(TotoroxUDIDAlertModifier(alertItem: binding))
    }

    func totoroxLogoutConfirmDialog(
        isPresented: Binding<Bool>,
        language: AppLanguage,
        onConfirm: @escaping () -> Void
    ) -> some View {
        totoroxCenteredOverlay(
            isPresented: isPresented.wrappedValue,
            maxWidth: 360,
            onDismiss: { isPresented.wrappedValue = false }
        ) {
            TotoroxDialogCard(
                icon: "rectangle.portrait.and.arrow.right",
                tone: .destructive,
                title: language.text("account.logout_confirm_title"),
                message: language.text("account.logout_confirm_msg"),
                primaryAction: TotoroxDialogAction(
                    title: language.text("account.logout_button"),
                    isDestructive: true
                ) {
                    isPresented.wrappedValue = false
                    onConfirm()
                },
                secondaryAction: TotoroxDialogAction(title: language.text("common.cancel")) {
                    isPresented.wrappedValue = false
                },
                onDismiss: { isPresented.wrappedValue = false }
            )
        }
    }
}

private struct TotoroxErrorPopupModifier: ViewModifier {
    @Binding var error: AppErrorPresentation?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.overlay {
            if let presentation = error {
                TotoroxErrorModalView(presentation: presentation) {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                        error = nil
                    }
                }
                .zIndex(999)
            }
        }
    }
}

extension View {
    func totoroxErrorPopup(error: Binding<AppErrorPresentation?>) -> some View {
        modifier(TotoroxErrorPopupModifier(error: error))
    }

    func totoroxErrorPopup(
        message: Binding<String?>,
        action: String,
        endpoint: String = ""
    ) -> some View {
        let binding = Binding<AppErrorPresentation?>(
            get: {
                guard let msg = message.wrappedValue, !msg.isEmpty else { return nil }
                return AppErrorPresentation.message(msg, action: action, endpoint: endpoint)
            },
            set: { next in
                if next == nil {
                    message.wrappedValue = nil
                }
            }
        )
        return modifier(TotoroxErrorPopupModifier(error: binding))
    }
}

// MARK: - Paid Feature Unlock Gate & Wallet Formatter

enum TotoroxCurrency {
    static func formatVND(_ amount: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = "."
        let num = formatter.string(from: NSNumber(value: max(0, amount))) ?? "\(max(0, amount))"
        return "\(num)đ"
    }

    static func formatCompactK(_ amount: Int) -> String {
        if amount <= 0 { return "0đ" }
        if amount % 1000 == 0 { return "\(amount / 1000)k" }
        return formatVND(amount)
    }
}

private enum FeatureDateFormatterCache {
    static let fullFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm dd/MM/yyyy"
        df.locale = Locale(identifier: "en_US_POSIX")
        return df
    }()

    static let compactFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm dd/MM"
        df.locale = Locale(identifier: "en_US_POSIX")
        return df
    }()

    static func formatCountdown(seconds remaining: Int) -> String {
        let clamped = max(0, remaining)
        let days = clamped / 86400
        let hours = (clamped % 86400) / 3600
        let mins = (clamped % 3600) / 60
        let secs = clamped % 60
        if days > 0 {
            return String(format: "%dd %02dh %02dm %02ds", days, hours, mins, secs)
        }
        return String(format: "%02d:%02d:%02d", hours, mins, secs)
    }
}

private struct FeatureCountdownClock<Content: View>: View {
    let running: Bool
    @ViewBuilder let content: (Date) -> Content
    var activity = EffectActivity()
    @State private var tick = Date()

    var body: some View {
        let active = running && activity.isActive
        content(tick)
            .task(id: active) {
                guard active else { return }
                tick = Date()
                while !Task.isCancelled {
                    do { try await Task.sleep(nanoseconds: 1_000_000_000) }
                    catch { return }
                    tick = Date()
                }
            }
    }
}

struct FeatureActiveStatusBanner: View {
    let featureKey: String
    var accentColor: Color = TotoroxTheme.mintAccent

    @ObservedObject private var license = LicenseManager.shared
    @Environment(\.appLanguage) private var language
    @State private var lastExpiredTarget: Int = 0

    private var featureInfo: FeaturePricingItem? {
        license.featurePricing(for: featureKey)
    }

    private var shouldShow: Bool {
        guard let item = featureInfo else { return false }
        let hasQuota = item.effectiveMaxUses > 0
        let hasExpiry = item.effectiveExpiresTimestamp != nil
        return item.isBatchMode || hasQuota || hasExpiry
    }

    var body: some View {
        if shouldShow, let item = featureInfo {
            FeatureCountdownClock(running: (item.effectiveExpiresTimestamp ?? 0) > 0) { _ in
                let nowTs = license.currentServerTimestamp
                let expTs = item.effectiveExpiresTimestamp
                let remSec = expTs.map { max(0, $0 - nowTs) }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: item.isBatchMode ? "clock.badge.checkmark.fill" : "gauge.with.dots.needle.33percent")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(accentColor)

                        if item.isBatchMode {
                            Text((item.batchTitle?.isEmpty == false ? item.batchTitle! : language.text("feature.unlock.batch_badge")))
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(TotoroxTheme.textPrimary)
                        }

                        Spacer(minLength: 4)

                        if item.effectiveMaxUses > 0 {
                            let rem = max(0, item.effectiveRemainingUses)
                            Text(language.text("feature.status.remaining_uses_fmt", rem, item.effectiveMaxUses))
                                .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(rem > 0 ? accentColor : Color.red)
                        } else {
                            Text(language.text("feature.status.unlimited_uses"))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(TotoroxTheme.textSecondary)
                        }
                    }

                    if let expTs, expTs > 0 {
                        let expDate = Date(timeIntervalSince1970: TimeInterval(expTs))
                        HStack(spacing: 8) {
                            Text(language.text("feature.status.expires_at_fmt", FeatureDateFormatterCache.fullFormatter.string(from: expDate)))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(TotoroxTheme.textSecondary)
                            Spacer()
                            if let remSec {
                                Text(language.text("feature.unlock.batch_countdown_fmt", FeatureDateFormatterCache.formatCountdown(seconds: remSec)))
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .foregroundStyle(remSec <= 3600 ? Color.orange : accentColor)
                            }
                        }
                        .onChange(of: remSec == 0) { hitZero in
                            if hitZero && lastExpiredTarget != expTs {
                                lastExpiredTarget = expTs
                                Task { await license.refreshFeatures() }
                            }
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(accentColor.opacity(0.09))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(accentColor.opacity(0.24), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }
}

struct FeatureUnlockGateView: View {
    let featureKey: String
    let fallbackTitle: String
    let fallbackDescription: String
    var accentColor: Color = TotoroxTheme.mintAccent
    var isOnVibrantBackground: Bool = false

    @ObservedObject private var license = LicenseManager.shared
    @Environment(\.appLanguage) private var language
    @Environment(\.openURL) private var openURL
    @State private var isUnlocking: Bool = false
    @State private var feedbackMessage: String? = nil
    @State private var isErrorFeedback: Bool = false
    @State private var showRedeemSheet: Bool = false
    @State private var lastAutoRefreshTargetTs: Int = 0

    private var featureInfo: FeaturePricingItem? {
        license.featurePricing(for: featureKey)
    }

    private var displayTitle: String {
        if let name = featureInfo?.name, !name.isEmpty { return name }
        return fallbackTitle
    }

    private var displayDescription: String {
        if let desc = featureInfo?.description, !desc.isEmpty { return desc }
        return fallbackDescription
    }

    private var priceVnd: Int {
        featureInfo?.priceVnd ?? 10000
    }

    private var realBalanceVnd: Int {
        license.realBalanceVnd
    }

    private var bonusBalanceVnd: Int {
        license.bonusBalanceVnd
    }

    private var isActiveFeature: Bool {
        featureInfo?.isActive ?? true
    }

    private var hasEnoughBalance: Bool {
        realBalanceVnd >= priceVnd
    }

    private var effectiveMaxUses: Int {
        featureInfo?.effectiveMaxUses ?? -1
    }

    private var isBatchClosedWindow: Bool {
        guard let item = featureInfo, item.isBatchMode else { return false }
        if item.batchStatus != "active" { return true }
        let nowTs = license.currentServerTimestamp
        if let s = item.batchStartsAt, nowTs < s { return true }
        if let e = item.batchEndsAt, nowTs >= e { return true }
        return false
    }

    var body: some View {
        FeatureCountdownClock(running: featureInfo?.isBatchMode == true) { _ in
            let nowTs = license.currentServerTimestamp
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(accentColor.opacity(0.15))
                            .frame(width: 48, height: 48)
                        Image(systemName: isActiveFeature ? "lock.fill" : "wrench.and.screwdriver.fill")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(accentColor)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(displayTitle)
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(TotoroxTheme.textPrimary)
                            if featureInfo?.isBatchMode == true {
                                Text(language.text("feature.unlock.batch_badge"))
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(accentColor)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2.5)
                                    .background(accentColor.opacity(0.14))
                                    .clipShape(Capsule())
                            }
                        }
                        if !displayDescription.isEmpty {
                            Text(displayDescription)
                                .font(.system(size: 12.5))
                                .foregroundStyle(TotoroxTheme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                if let item = featureInfo, item.isBatchMode {
                    batchWindowDetailsCard(item: item, nowTs: nowTs)
                }

                if let item = featureInfo, item.isExhausted == true, let maxU = item.maxUses, maxU > 0 {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Color.orange)
                        let used = item.usedCount ?? maxU
                        Text(
                            priceVnd == 0
                                ? language.text("feature.unlock.quota_free_exhausted_fmt", used, maxU)
                                : language.text("feature.unlock.quota_exhausted_fmt", used, maxU)
                        )
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                } else if effectiveMaxUses > 0 {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "number.circle.fill")
                            .foregroundStyle(accentColor)
                        Text(language.text("feature.unlock.quota_limit_fmt", effectiveMaxUses))
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Divider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(language.text("feature.unlock.price_label"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                        Text(priceVnd == 0 ? language.text("feature.unlock.free") : TotoroxCurrency.formatVND(priceVnd))
                            .font(.system(size: 16, weight: .heavy, design: .monospaced))
                            .foregroundStyle(accentColor)
                    }

                    Spacer()

                    VStack(alignment: .trailing, spacing: 2) {
                        Text(language.text("account.real_wallet_balance_label"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                        Text(TotoroxCurrency.formatVND(realBalanceVnd))
                            .font(.system(size: 15, weight: .bold, design: .monospaced))
                            .foregroundStyle(hasEnoughBalance ? TotoroxTheme.mintAccent : Color.orange)
                        if bonusBalanceVnd > 0 {
                            Text(language.text("account.promo_balance_inline_fmt", TotoroxCurrency.formatVND(bonusBalanceVnd)))
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(Color.orange)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                }
                .padding(12)
                .background(TotoroxTheme.searchBackground)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                if !isActiveFeature {
                    Text(language.text("feature.unlock.disabled_notice"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.orange)
                } else if isBatchClosedWindow, let item = featureInfo {
                    batchClosedSection(item: item)
                } else if !license.hasActivePackage {
                    step1ActivateKeyCard
                } else if !license.isDeviceVerified {
                    DeviceVerificationCard(compact: true)
                } else if priceVnd == 0 && (featureInfo?.isExhausted == true) {
                    refreshStatusButton
                } else {
                    if !hasEnoughBalance {
                        let shortage = priceVnd - realBalanceVnd
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "info.circle.fill")
                                    .foregroundStyle(Color.orange)
                                Text(language.text("feature.unlock.insufficient_fmt", TotoroxCurrency.formatVND(shortage)))
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(Color.orange)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if bonusBalanceVnd > 0 {
                                Text(language.text("feature.unlock.promo_only_note_fmt", TotoroxCurrency.formatVND(bonusBalanceVnd)))
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(TotoroxTheme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }

                    if let feedbackMessage {
                        Text(feedbackMessage)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(isErrorFeedback ? Color.red : TotoroxTheme.mintAccent)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if hasEnoughBalance {
                        let ctaTitle: String = {
                            if priceVnd == 0 {
                                return language.text("feature.unlock.activate_free")
                            }
                            if featureInfo?.isExhausted == true {
                                return language.text("feature.unlock.cta_rebuy_fmt", TotoroxCurrency.formatVND(priceVnd))
                            }
                            return language.text("feature.unlock.cta_fmt", TotoroxCurrency.formatVND(priceVnd))
                        }()
                        TotoroxPrimaryButton(
                            title: ctaTitle,
                            icon: "lock.open.fill",
                            isLoading: isUnlocking,
                            isEnabled: !isUnlocking
                        ) {
                            performUnlock()
                        }
                    } else {
                        HStack(spacing: 10) {
                            Button {
                                Task {
                                    await license.refresh()
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 13, weight: .semibold))
                                    Text(language.text("feature.unlock.refresh_balance"))
                                        .font(.system(size: 13.5, weight: .bold))
                                }
                                .foregroundStyle(TotoroxTheme.textPrimary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                                .background(TotoroxTheme.searchBackground)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)

                            if let storeURL = URL(string: "https://totorox.io.vn") {
                                Button {
                                    openURL(storeURL)
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: "creditcard.fill")
                                            .font(.system(size: 13, weight: .semibold))
                                        Text(language.text("feature.unlock.open_store"))
                                            .font(.system(size: 13.5, weight: .bold))
                                    }
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 44)
                                    .background(accentColor)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .totoroxCard(cornerRadius: 18, padding: 16)
        }
        .sheet(isPresented: $showRedeemSheet) {
            RedeemCodeSheet()
        }
        .task {
            await license.refreshFeatures()
        }
    }

    @ViewBuilder
    private func batchWindowDetailsCard(item: FeaturePricingItem, nowTs: Int) -> some View {
        let status = item.batchStatus ?? "no_batch"
        let targetTs: Int? = (status == "upcoming") ? item.batchStartsAt : item.batchEndsAt
        let remaining = targetTs.map { max(0, $0 - nowTs) }

        VStack(alignment: .leading, spacing: 6) {
            if let title = item.batchTitle, !title.isEmpty {
                Text(title)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(TotoroxTheme.textPrimary)
            }
            if status == "upcoming", let startsAt = item.batchStartsAt {
                let startDate = Date(timeIntervalSince1970: TimeInterval(startsAt))
                Text(language.text("feature.unlock.batch_starts_fmt", FeatureDateFormatterCache.fullFormatter.string(from: startDate)))
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(TotoroxTheme.textSecondary)
            }
            if let endsAt = item.batchEndsAt {
                let endDate = Date(timeIntervalSince1970: TimeInterval(endsAt))
                Text(language.text("feature.unlock.batch_expires_fmt", FeatureDateFormatterCache.fullFormatter.string(from: endDate)))
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(TotoroxTheme.textPrimary)
            }
            if let remaining, let targetTs, remaining >= 0 {
                HStack(spacing: 6) {
                    Image(systemName: "timer")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(accentColor)
                    Text(language.text("feature.unlock.batch_countdown_fmt", FeatureDateFormatterCache.formatCountdown(seconds: remaining)))
                        .font(.system(size: 12.5, weight: .heavy, design: .monospaced))
                        .foregroundStyle(accentColor)
                }
                .onChange(of: remaining == 0) { hitZero in
                    if hitZero && lastAutoRefreshTargetTs != targetTs {
                        lastAutoRefreshTargetTs = targetTs
                        Task { await license.refreshFeatures() }
                    }
                }
            }
            Text(language.text("feature.unlock.batch_note"))
                .font(.system(size: 11.5))
                .foregroundStyle(TotoroxTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(accentColor.opacity(0.08))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(accentColor.opacity(0.22), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private func batchClosedSection(item: FeaturePricingItem) -> some View {
        let msgKey: String = {
            switch item.batchStatus ?? "no_batch" {
            case "upcoming": return "feature.unlock.batch_closed_upcoming"
            case "ended": return "feature.unlock.batch_closed_ended"
            case "inactive": return "feature.unlock.batch_closed_inactive"
            default: return "feature.unlock.batch_closed_no_batch"
            }
        }()
        VStack(alignment: .leading, spacing: 10) {
            Text(language.text(msgKey))
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Color.orange)
                .fixedSize(horizontal: false, vertical: true)
            refreshStatusButton
        }
    }

    private var step1ActivateKeyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "key.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color.orange)
                VStack(alignment: .leading, spacing: 3) {
                    Text(language.text("feature.unlock.step1_title"))
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                    Text(language.text("feature.unlock.step1_desc"))
                        .font(.system(size: 12))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            TotoroxPrimaryButton(
                title: language.text("feature.unlock.step1_cta"),
                icon: "key.fill",
                isLoading: false,
                isEnabled: true
            ) {
                showRedeemSheet = true
            }
        }
        .padding(12)
        .background(Color.orange.opacity(0.09))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.orange.opacity(0.25), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var refreshStatusButton: some View {
        Button {
            Task { await license.refreshFeatures() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 13, weight: .semibold))
                Text(language.text("feature.unlock.refresh_status"))
                    .font(.system(size: 13.5, weight: .bold))
            }
            .foregroundStyle(TotoroxTheme.textPrimary)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(TotoroxTheme.searchBackground)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func performUnlock() {
        guard !isUnlocking else { return }
        isUnlocking = true
        feedbackMessage = nil
        isErrorFeedback = false
        Task {
            let result = await license.unlockFeature(featureKey)
            await MainActor.run {
                isUnlocking = false
                switch result {
                case .success(let resp):
                    TotoroxHaptics.success()
                    feedbackMessage = resp.message
                    isErrorFeedback = false
                case .failure(let err):
                    feedbackMessage = err.localizedDescription
                    isErrorFeedback = true
                }
            }
        }
    }
}

// MARK: - Admin-Controlled Popup Card (Part 1)

struct AdminControlledPopupCard: View {
    let active: AppPopupManager.ActivePopup
    let onOK: () -> Void
    let onSnoozeOneHour: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appLanguage) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var mascotAppeared = false
    @State private var headBreathing = false
    @State private var happyBounce = false
    @State private var sparkleBurst = false
    @State private var ctaSheenOffset: CGFloat = -1.3

    private var lines: [String] {
        active.popup.content
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    // Calibrated WCAG AAA palette matching Totorox Mint + Warm Peach Callout
    private let luminousMint = Color(red: 0.424, green: 0.894, blue: 0.745)     // #6CE4BE
    private let richMintLight = Color(red: 0.255, green: 0.710, blue: 0.620)    // #41B59E
    private let deepForestInk = Color(red: 0.047, green: 0.165, blue: 0.133)    // #0C2A22
    private let peachBorder = Color(red: 0.914, green: 0.659, blue: 0.549)      // #E9A88C
    private let starGold = Color(red: 1.000, green: 0.824, blue: 0.349)         // #FFD259
    private let darkCardSurface = Color(red: 0.075, green: 0.102, blue: 0.133)  // #131A22
    private let darkCalloutFill = Color(red: 0.173, green: 0.137, blue: 0.133)  // #2C2322
    private let darkCalloutInk = Color(red: 0.969, green: 0.835, blue: 0.761)   // #F7D5C2
    private let lightCalloutFill = Color(red: 1.000, green: 0.957, blue: 0.937) // #FFF4EF
    private let lightCalloutInk = Color(red: 0.420, green: 0.173, blue: 0.110)  // #6B2C1C

    // Mascot 2.5D registration (512x400 aspect = 1.28; card rim aligns cleanly at 86% down)
    private let mascotWidth: CGFloat = 114
    private let mascotHeight: CGFloat = 89
    private let mascotTrailingInset: CGFloat = 14
    private var rimAnchorOffsetY: CGFloat { -(mascotHeight * 0.86) } // ~ -76.5pt (paws drape ~12.5pt over card rim!)

    private var hasLayeredMascot: Bool {
        UIImage(named: "MascotPeekHead") != nil && UIImage(named: "MascotPeekPaws") != nil
    }

    var body: some View {
        let isDark = colorScheme == .dark
        let cardSurface = isDark ? darkCardSurface : TotoroxTheme.cardBackground
        let rimColor = isDark ? luminousMint.opacity(0.62) : richMintLight.opacity(0.55)
        let ctaFill = isDark ? luminousMint : richMintLight
        let ctaInk = isDark ? deepForestInk : Color.white

        // 3-Layer 2.5D Sandwich:
        // zIndex 0: Mascot Head BEHIND card rim (moves/breathes/tilts freely behind the border)
        // zIndex 1: Card body + luminous rim + warm star bounce light on top border
        // zIndex 2: Mascot Paws + Golden Star IN FRONT OF card rim (clamped onto edge with real contact shadow!)
        ZStack(alignment: .topTrailing) {
            // LAYER 0: Mascot Head behind the card top edge
            // 3 independent composable animation stages (Boop -> Breathing -> Entrance) so they NEVER interrupt or snap!
            if hasLayeredMascot {
                Image("MascotPeekHead")
                    .resizable()
                    .scaledToFit()
                    .frame(width: mascotWidth, height: mascotHeight)
                    // Stage 1: Tap-to-boop (independent spring, never interrupts breathing)
                    .rotationEffect(.degrees(happyBounce ? -5.5 : 0), anchor: .bottom)
                    .offset(y: happyBounce ? -5.5 : 0)
                    .animation(
                        reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.62),
                        value: happyBounce
                    )
                    // Stage 2: Idle breathing (starts at EXACT 0° / 0pt for C1-continuous handoff)
                    .rotationEffect(.degrees(headBreathing ? 1.8 : 0), anchor: .bottom)
                    .offset(y: headBreathing ? -2.4 : 0)
                    .animation(
                        reduceMotion ? nil : .easeInOut(duration: 2.4).repeatForever(autoreverses: true),
                        value: headBreathing
                    )
                    // Stage 3: Smooth single-curve entrance rising from behind the card rim
                    .scaleEffect(mascotAppeared ? 1.0 : 0.93, anchor: .bottom)
                    .offset(
                        x: -mascotTrailingInset,
                        y: rimAnchorOffsetY + (mascotAppeared ? 0 : 28)
                    )
                    .opacity(mascotAppeared ? 1 : 0)
                    .animation(
                        reduceMotion ? nil : .spring(response: 0.54, dampingFraction: 0.82),
                        value: mascotAppeared
                    )
                    .zIndex(0)
                    .accessibilityHidden(true)
            }

            // LAYER 1: Notification Card Body (Physically overlaps chin & sits underneath gripping paws!)
            VStack(alignment: .leading, spacing: 14) {
                // Luminous Pill Badge (HỆ THỐNG)
                Text(language.text("notifications.badge.system").uppercased())
                    .font(.system(size: 11.5, weight: .heavy, design: .rounded))
                    .tracking(0.6)
                    .foregroundStyle(isDark ? deepForestInk : Color(red: 0.071, green: 0.306, blue: 0.247))
                    .padding(.horizontal, 13)
                    .padding(.vertical, 5.5)
                    .background(isDark ? luminousMint : luminousMint.opacity(0.32))
                    .clipShape(Capsule())

                // Crisp Left-Aligned Headline
                Text(active.popup.title)
                    .font(.system(size: 23, weight: .heavy, design: .rounded))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                // High-Contrast Body & Warm Callout Lines
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 11) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            lineView(line, isDark: isDark)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxHeight: 250)

                // Primary & Secondary Controls
                VStack(spacing: 6) {
                    Button {
                        TotoroxHaptics.success()
                        onOK()
                    } label: {
                        Text(language.text("popup.button.ok"))
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                            .foregroundStyle(ctaInk)
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .background(ctaFill)
                            .overlay {
                                if !reduceMotion {
                                    LinearGradient(
                                        colors: [.clear, Color.white.opacity(isDark ? 0.34 : 0.42), .clear],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                    .frame(width: 68)
                                    .offset(x: ctaSheenOffset * 180)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .shadow(
                                color: ctaFill.opacity(isDark ? 0.24 : 0.28),
                                radius: 10,
                                x: 0,
                                y: 4
                            )
                    }
                    .buttonStyle(TotoroxPressScaleStyle(scale: 0.97))

                    Button {
                        TotoroxHaptics.lightTap()
                        onSnoozeOneHour()
                    } label: {
                        Text(language.text("popup.button.hide_1h"))
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(isDark ? Color.white.opacity(0.76) : TotoroxTheme.textSecondary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 40)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(TotoroxPressScaleStyle(scale: 0.96))
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 22)
            .padding(.top, 22)
            .padding(.bottom, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack(alignment: .topTrailing) {
                    cardSurface
                    // Subtle warm golden-mint bounce glow kissing the top-right edge under the mascot's star
                    RadialGradient(
                        colors: [
                            starGold.opacity(isDark ? 0.14 : 0.18),
                            luminousMint.opacity(isDark ? 0.08 : 0.10),
                            Color.clear
                        ],
                        center: .center,
                        startRadius: 2,
                        endRadius: 72
                    )
                    .frame(width: 144, height: 84)
                    .offset(x: -4, y: -32)
                    .allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(rimColor, lineWidth: 1.2)
            )
            .shadow(color: (isDark ? luminousMint : Color.black).opacity(isDark ? 0.14 : 0.10), radius: 22, x: 0, y: 0)
            .shadow(color: Color.black.opacity(isDark ? 0.52 : 0.10), radius: 24, x: 0, y: 12)
            .zIndex(1)

            // LAYER 2: Mascot Paws + Golden Star clamped OVER the front edge of the card + Real Contact Shadow!
            if hasLayeredMascot {
                ZStack {
                    // Ambient tiny sparkles near the golden star (boost on tap)
                    if !reduceMotion {
                        Image(systemName: "sparkle")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(starGold)
                            .shadow(color: starGold.opacity(0.65), radius: 4, x: 0, y: 0)
                            .scaleEffect(sparkleBurst ? 1.32 : 1.0)
                            .offset(x: 42, y: sparkleBurst ? -30 : -18)
                            .animation(.spring(response: 0.24, dampingFraction: 0.62), value: sparkleBurst)
                            .scaleEffect(headBreathing ? 1.06 : 0.78)
                            .opacity(headBreathing ? 0.92 : 0.48)
                            .animation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true), value: headBreathing)
                            .opacity(mascotAppeared ? 1 : 0)
                            .animation(.easeOut(duration: 0.35).delay(0.18), value: mascotAppeared)

                        Image(systemName: "sparkle")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(luminousMint)
                            .scaleEffect(sparkleBurst ? 1.28 : 1.0)
                            .offset(x: -48, y: sparkleBurst ? -24 : -14)
                            .animation(.spring(response: 0.24, dampingFraction: 0.62), value: sparkleBurst)
                            .scaleEffect(headBreathing ? 0.80 : 1.06)
                            .opacity(headBreathing ? 0.50 : 0.88)
                            .animation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true), value: headBreathing)
                            .opacity(mascotAppeared ? 1 : 0)
                            .animation(.easeOut(duration: 0.35).delay(0.22), value: mascotAppeared)
                    }

                    Image("MascotPeekPaws")
                        .resizable()
                        .scaledToFit()
                        .frame(width: mascotWidth, height: mascotHeight)
                        // Stage 1: Tap-to-boop squash (independent)
                        .scaleEffect(
                            x: happyBounce ? 1.035 : 1.0,
                            y: happyBounce ? 0.945 : 1.0,
                            anchor: .bottom
                        )
                        .animation(
                            reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.62),
                            value: happyBounce
                        )
                        // Stage 2: Gentle idle breath sync (starts at EXACT 1.0 for zero snap)
                        .scaleEffect(
                            x: 1.0,
                            y: headBreathing ? 0.985 : 1.0,
                            anchor: .bottom
                        )
                        .animation(
                            reduceMotion ? nil : .easeInOut(duration: 2.4).repeatForever(autoreverses: true),
                            value: headBreathing
                        )
                        // Real contact shadow cast directly onto the card surface under both paws!
                        .shadow(color: Color.black.opacity(isDark ? 0.42 : 0.18), radius: 4, x: 0, y: 3.5)
                        // Stage 3: Smooth entrance rising in sync with head
                        .scaleEffect(mascotAppeared ? 1.0 : 0.94, anchor: .bottom)
                        .offset(y: mascotAppeared ? 0 : 14)
                        .opacity(mascotAppeared ? 1 : 0)
                        .animation(
                            reduceMotion ? nil : .spring(response: 0.50, dampingFraction: 0.84).delay(0.03),
                            value: mascotAppeared
                        )
                }
                .offset(x: -mascotTrailingInset, y: rimAnchorOffsetY)
                .contentShape(Rectangle())
                .onTapGesture {
                    triggerMascotBoop()
                }
                .zIndex(2)
                .accessibilityHidden(true)
            }
        }
        // Reserve space above card so the animated mascot ears never clip inside overlays/scrollviews
        .padding(.top, 78)
        .onAppear {
            startMascotLife()
        }
    }

    private func startMascotLife() {
        guard !mascotAppeared else { return }
        if reduceMotion {
            mascotAppeared = true
            return
        }
        // Trigger entrance cleanly on the next runloop tick so initial hidden frame is committed first
        DispatchQueue.main.async {
            mascotAppeared = true
        }
        // Start C1-continuous breathing only after entrance settles (starts from 0°/0pt -> zero jump)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.62) {
            headBreathing = true
            withAnimation(.easeInOut(duration: 0.85)) {
                ctaSheenOffset = 1.4
            }
        }
    }

    private func triggerMascotBoop() {
        TotoroxHaptics.lightTap()
        guard !reduceMotion else { return }
        happyBounce = true
        withAnimation(.spring(response: 0.24, dampingFraction: 0.60)) {
            sparkleBurst = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) {
            happyBounce = false
            withAnimation(.spring(response: 0.36, dampingFraction: 0.72)) {
                sparkleBurst = false
            }
        }
    }

    @ViewBuilder
    private func lineView(_ line: String, isDark: Bool) -> some View {
        if line.hasPrefix(">") {
            let content = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
            calloutText(content, isDark: isDark)
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .lineSpacing(3.5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(isDark ? darkCalloutFill : lightCalloutFill)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(peachBorder.opacity(isDark ? 0.78 : 0.65), lineWidth: 1)
                )
        } else {
            Text(line)
                .font(.system(size: 15, weight: .medium, design: .rounded))
                .lineSpacing(4.5)
                .foregroundStyle(isDark ? Color.white.opacity(0.90) : TotoroxTheme.textPrimary.opacity(0.88))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func calloutText(_ content: String, isDark: Bool) -> Text {
        let ink = isDark ? darkCalloutInk : lightCalloutInk
        if let colonIdx = content.firstIndex(of: ":") {
            let prefixEnd = content.index(after: colonIdx)
            let prefix = String(content[..<prefixEnd])
            if prefix.count <= 18 {
                let rest = String(content[prefixEnd...])
                return Text(prefix).fontWeight(.bold).foregroundColor(ink)
                    + Text(rest).foregroundColor(ink)
            }
        }
        return Text(content).foregroundColor(ink)
    }
}

// MARK: - In-App Notification Center Sheet (Part 2)

struct InAppNotificationsSheet: View {
    private enum FilterMode: String, CaseIterable {
        case all
        case system
        case forum
    }

    private struct NotificationTargetPost: Identifiable {
        let id: Int
        let summary: ForumPostSummary
        let targetCommentId: Int?
    }

    @ObservedObject private var manager = InAppNotificationManager.shared
    @ObservedObject private var license = LicenseManager.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appLanguage) private var language

    @State private var filter: FilterMode = .all
    @State private var openedPost: NotificationTargetPost? = nil
    @Namespace private var filterPillNamespace

    private func unreadCount(for mode: FilterMode) -> Int {
        switch mode {
        case .all:
            return manager.notifications.filter { !$0.isRead }.count
        case .system:
            return manager.notifications.filter { !$0.isRead && ($0.source == "system" || $0.kind == "system") }.count
        case .forum:
            return manager.notifications.filter { !$0.isRead && !($0.source == "system" || $0.kind == "system") }.count
        }
    }

    private var filteredItems: [APIService.InAppNotificationItem] {
        switch filter {
        case .all:
            return manager.notifications
        case .system:
            return manager.notifications.filter { $0.source == "system" || $0.kind == "system" }
        case .forum:
            return manager.notifications.filter { $0.source != "system" && $0.kind != "system" }
        }
    }

    var body: some View {
        let isDark = colorScheme == .dark
        VStack(spacing: 0) {
            // Sheet Header
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Text(language.text("notifications.title"))
                        .font(.system(size: 19, weight: .bold, design: .rounded))
                        .foregroundStyle(TotoroxTheme.textPrimary)

                    if manager.unreadCount > 0 {
                        Text("\(manager.unreadCount)")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.red)
                            .clipShape(Capsule())
                    }
                }

                Spacer(minLength: 8)

                if manager.unreadCount > 0 {
                    Button {
                        TotoroxHaptics.lightTap()
                        Task { await manager.markAllRead() }
                    } label: {
                        Text(language.text("notifications.mark_all"))
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .foregroundStyle(TotoroxTheme.mintAccent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(TotoroxTheme.mintAccent.opacity(isDark ? 0.16 : 0.10))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    TotoroxHaptics.lightTap()
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                        .frame(width: 32, height: 32)
                        .background(TotoroxTheme.searchBackground)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(language.text("common.close"))
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 12)

            // Filter Pills
            HStack(spacing: 8) {
                filterPill(.all, titleKey: "notifications.filter.all")
                filterPill(.system, titleKey: "notifications.filter.system")
                filterPill(.forum, titleKey: "notifications.filter.forum")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)

            Divider()
                .overlay(TotoroxTheme.dividerColor)

            Group {
                if !license.status.isAuthenticated {
                    emptyStateView(
                        icon: "person.crop.circle.badge.exclamationmark",
                        message: language.text("notifications.login_required")
                    )
                } else if manager.isLoading && manager.notifications.isEmpty {
                    VStack(spacing: 10) {
                        ProgressView()
                            .tint(TotoroxTheme.mintAccent)
                        Text(language.text("common.loading"))
                            .font(.system(size: 12.5))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if filteredItems.isEmpty {
                    emptyStateView(
                        icon: "tray",
                        message: language.text("notifications.empty")
                    )
                } else {
                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVStack(spacing: 10) {
                            ForEach(filteredItems) { item in
                                notificationRow(item)
                            }
                        }
                        .padding(16)
                    }
                    .refreshable {
                        await manager.refreshIfAuthenticated()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.easeInOut(duration: 0.2), value: filter)
        }
        .background(TotoroxTheme.pageBackground.ignoresSafeArea())
        .totoroxSheetChrome()
        .task {
            await manager.refreshIfAuthenticated()
        }
        .fullScreenCover(item: $openedPost) { target in
            ForumPostDetailView(
                summary: target.summary,
                initialCommentId: target.targetCommentId,
                onChanged: { _ in },
                onDeleted: { _ in }
            )
        }
    }

    @ViewBuilder
    private func filterPill(_ mode: FilterMode, titleKey: String) -> some View {
        let selected = filter == mode
        let modeUnread = unreadCount(for: mode)
        Button {
            TotoroxHaptics.lightTap()
            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                filter = mode
            }
        } label: {
            HStack(spacing: 5) {
                Text(language.text(titleKey))
                    .font(.system(size: 12.5, weight: .bold, design: .rounded))
                if modeUnread > 0 && mode != .all {
                    Text("\(modeUnread)")
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(selected ? Color.white.opacity(0.24) : TotoroxTheme.mintAccent.opacity(0.16))
                        .foregroundStyle(selected ? .white : TotoroxTheme.mintAccent)
                        .clipShape(Capsule())
                }
            }
            .foregroundStyle(selected ? .white : TotoroxTheme.textSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6.5)
            .background {
                if selected {
                    Capsule()
                        .fill(TotoroxTheme.mintAccent)
                        .matchedGeometryEffect(id: "notifFilterPill", in: filterPillNamespace)
                } else {
                    Capsule()
                        .fill(TotoroxTheme.searchBackground)
                }
            }
        }
        .buttonStyle(TotoroxPressScaleStyle(scale: 0.95))
    }

    @ViewBuilder
    private func emptyStateView(icon: String, message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 36, weight: .semibold))
                .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.5))
            Text(message)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(TotoroxTheme.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func notificationRow(_ item: APIService.InAppNotificationItem) -> some View {
        if item.source == "system" || item.kind == "system" {
            systemNotificationRow(item)
        } else {
            forumNotificationRow(item)
        }
    }

    @ViewBuilder
    private func systemNotificationRow(_ item: APIService.InAppNotificationItem) -> some View {
        let isDark = colorScheme == .dark
        let sysCoral = TotoroxTheme.badgeText
        let sysAmber = Color(red: 0.96, green: 0.62, blue: 0.24)
        let highlightGradient = LinearGradient(
            colors: [sysCoral, sysAmber],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )

        Button {
            TotoroxHaptics.lightTap()
            if !item.isRead {
                Task { await manager.markRead(item) }
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(language.text("notifications.badge.system").uppercased())
                        .font(.system(size: 10, weight: .heavy, design: .rounded))
                        .tracking(0.5)
                        .foregroundStyle(sysCoral)
                        .padding(.horizontal, 8.5)
                        .padding(.vertical, 3.5)
                        .background(sysCoral.opacity(isDark ? 0.16 : 0.11))
                        .clipShape(Capsule())

                    Spacer(minLength: 4)

                    if !item.createdAtVn.isEmpty {
                        Text(item.createdAtVn)
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.8))
                    }

                    if !item.isRead {
                        Circle()
                            .fill(sysCoral)
                            .frame(width: 8, height: 8)
                    }
                }

                if !item.title.isEmpty {
                    Text(item.title)
                        .font(.system(size: 15, weight: item.isRead ? .semibold : .bold, design: .rounded))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !item.body.isEmpty {
                    Text(item.body)
                        .font(.system(size: 13.5, weight: .regular))
                        .lineSpacing(3.2)
                        .foregroundStyle(TotoroxTheme.textSecondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, 13)
            .padding(.bottom, 13)
            .padding(.trailing, 14)
            .padding(.leading, item.isRead ? 14 : 17)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                item.isRead
                    ? TotoroxTheme.cardBackground
                    : sysCoral.opacity(isDark ? 0.10 : 0.06)
            )
            .overlay(alignment: .leading) {
                if !item.isRead {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(highlightGradient)
                        .frame(width: 3.5)
                        .padding(.vertical, 10)
                        .padding(.leading, 6)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        item.isRead
                            ? TotoroxTheme.cardBorderColor
                            : sysCoral.opacity(isDark ? 0.34 : 0.24),
                        lineWidth: 0.9
                    )
            )
        }
        .buttonStyle(TotoroxPressScaleStyle(scale: 0.985))
    }

    @ViewBuilder
    private func forumNotificationRow(_ item: APIService.InAppNotificationItem) -> some View {
        let isDark = colorScheme == .dark
        let accent: Color = {
            if item.isAccountAlert {
                return item.kind == "skin_revoked" ? .orange : Color(red: 0.12, green: 0.72, blue: 0.45)
            }
            return (item.kind == "forum_like") ? .pink : TotoroxTheme.mintAccent
        }()
        let iconName: String = {
            if item.isAccountAlert {
                return item.kind == "skin_revoked" ? "arrow.uturn.backward.circle.fill" : "banknote.fill"
            }
            return (item.kind == "forum_like") ? "heart.fill" : "bubble.left.and.bubble.right.fill"
        }()

        Button {
            TotoroxHaptics.lightTap()
            if !item.isRead {
                Task { await manager.markRead(item) }
            }
            if let pid = item.postId, pid > 0 {
                let resolvedTitle = (item.postTitle?.isEmpty == false) ? (item.postTitle ?? "") : item.title
                openedPost = NotificationTargetPost(
                    id: pid,
                    summary: ForumPostSummary(stubPostId: pid, title: resolvedTitle),
                    targetCommentId: item.commentId
                )
            }
        } label: {
            HStack(alignment: .top, spacing: 11) {
                ZStack {
                    Circle()
                        .fill(accent.opacity(isDark ? 0.22 : 0.13))
                        .frame(width: 38, height: 38)
                    Image(systemName: iconName)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(accent)
                }

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(item.title)
                            .font(.system(size: 13.5, weight: item.isRead ? .semibold : .bold))
                            .foregroundStyle(TotoroxTheme.textPrimary)
                            .multilineTextAlignment(.leading)

                        Spacer(minLength: 4)

                        if !item.isRead {
                            Circle()
                                .fill(TotoroxTheme.mintAccent)
                                .frame(width: 8, height: 8)
                        }
                    }

                    if !item.body.isEmpty {
                        Text(item.body)
                            .font(.system(size: 12.5))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(4)
                    }

                    if let postTitle = item.postTitle, !postTitle.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "doc.text")
                                .font(.system(size: 10, weight: .semibold))
                            Text(postTitle)
                                .lineLimit(1)
                                .minimumScaleFactor(0.78)
                        }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(TotoroxTheme.mintAccent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(TotoroxTheme.mintAccent.opacity(isDark ? 0.14 : 0.08))
                        .clipShape(Capsule())
                    }

                    Text(item.createdAtVn)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.75))
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                item.isRead
                    ? TotoroxTheme.cardBackground
                    : TotoroxTheme.mintAccent.opacity(isDark ? 0.12 : 0.06)
            )
            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(
                        item.isRead
                            ? TotoroxTheme.cardBorderColor
                            : TotoroxTheme.mintAccent.opacity(isDark ? 0.35 : 0.25),
                        lineWidth: 0.9
                    )
            )
        }
        .buttonStyle(TotoroxPressScaleStyle(scale: 0.985))
    }
}

private struct AdminPopupHostOverlayModifier: ViewModifier {
    let suppressed: Bool
    @ObservedObject private var popupManager = AppPopupManager.shared

    func body(content: Content) -> some View {
        content
            .totoroxCenteredOverlay(
                isPresented: !suppressed && popupManager.activePopup != nil,
                maxWidth: 360,
                dismissOnBackdropTap: false,
                onDismiss: {
                    popupManager.dismissWithOK()
                }
            ) {
                if let active = popupManager.activePopup {
                    AdminControlledPopupCard(
                        active: active,
                        onOK: { popupManager.dismissWithOK() },
                        onSnoozeOneHour: { popupManager.snoozeForOneHour() }
                    )
                }
            }
    }
}

extension View {
    func adminControlledPopupOverlay(suppressed: Bool) -> some View {
        modifier(AdminPopupHostOverlayModifier(suppressed: suppressed))
    }

    func accountAlertPopupOverlay(suppressed: Bool) -> some View {
        modifier(AccountAlertPopupOverlayModifier(suppressed: suppressed))
    }
}

private struct AccountAlertPopupCard: View {
    let alert: APIService.InAppNotificationItem
    let onAcknowledge: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    private struct DisplaySkinRow: Identifiable {
        let id: Int
        let hero: String
        let skin: String
        let targetSummary: String?
        let iconURL: URL?
        let priceVnd: Int?

        var titleText: String {
            if !hero.isEmpty && !skin.lowercased().hasPrefix(hero.lowercased()) {
                return "\(hero) · \(skin)"
            }
            return skin.isEmpty ? hero : skin
        }

        var initials: String {
            let src = !hero.isEmpty ? hero : skin
            let words = src.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            if words.count >= 2 {
                return String(words[0].prefix(1) + words[1].prefix(1)).uppercased()
            }
            return String(src.prefix(2)).uppercased()
        }
    }

    private static func resolveIconURL(_ raw: String?) -> URL? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
            return URL(string: trimmed)
        }
        let base = APIService.shared.baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let path = trimmed.hasPrefix("/") ? trimmed : "/\(trimmed)"
        return URL(string: base + path)
    }

    private var isRevokeOnly: Bool {
        alert.kind == "skin_revoked"
    }

    private var accentColor: Color {
        if isRevokeOnly {
            return Color(red: 0.94, green: 0.54, blue: 0.12)
        }
        return Color(red: 0.09, green: 0.72, blue: 0.46)
    }

    private var iconName: String {
        if isRevokeOnly {
            return "arrow.uturn.backward.circle.fill"
        }
        if alert.kind == "skin_revoke_refund" {
            return "checkmark.seal.fill"
        }
        return "banknote.fill"
    }

    private static func formatDotVND(_ value: Int, prefixPlus: Bool = false) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = "."
        let numStr = formatter.string(from: NSNumber(value: abs(value))) ?? "\(abs(value))"
        return "\(prefixPlus ? "+" : "")\(numStr)đ"
    }

    private var formattedAmount: String? {
        guard let amt = alert.amountVnd, amt > 0 else { return nil }
        return Self.formatDotVND(amt, prefixPlus: true)
    }

    private var walletBadgeText: String? {
        guard let ct = alert.creditType, !ct.isEmpty else { return nil }
        return ct == "bonus" ? "Tiền khuyến mãi" : "Ví nạp thật"
    }

    private var resolvedBalanceAfter: Int? {
        if let bal = alert.details?.balanceAfter, bal >= 0 {
            return bal
        }
        // Fallback parse for legacy alerts created before structured details
        if let range = alert.body.range(of: "Số dư mới:") {
            let tail = alert.body[range.upperBound...]
            let digits = tail.prefix(while: { $0.isNumber || $0 == "," || $0 == "." || $0 == " " })
                .filter(\.isNumber)
            if let val = Int(digits) {
                return val
            }
        }
        return nil
    }

    private var resolvedReason: String? {
        if let r = alert.details?.reason?.trimmingCharacters(in: .whitespacesAndNewlines), !r.isEmpty {
            return r
        }
        for line in alert.body.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("Lý do:") {
                let val = trimmed.dropFirst("Lý do:".count).trimmingCharacters(in: .whitespacesAndNewlines)
                if !val.isEmpty { return val }
            }
        }
        return nil
    }

    private var resolvedRevokedCount: Int {
        if let c = alert.details?.revokedCount, c > 0 {
            return c
        }
        return resolvedRows.count
    }

    private var resolvedRows: [DisplaySkinRow] {
        if let items = alert.details?.items, !items.isEmpty {
            return items.enumerated().map { idx, item in
                let cleanHero = item.hero.trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanSkin = Self.stripTechnicalClutter(item.skin)
                let cleanTarget = item.targetSummary?.trimmingCharacters(in: .whitespacesAndNewlines)
                return DisplaySkinRow(
                    id: idx,
                    hero: cleanHero,
                    skin: cleanSkin.isEmpty ? cleanHero : cleanSkin,
                    targetSummary: (cleanTarget?.isEmpty == false) ? cleanTarget : nil,
                    iconURL: Self.resolveIconURL(item.iconUrl),
                    priceVnd: (item.priceVnd ?? 0) > 0 ? item.priceVnd : nil
                )
            }
        }
        // Fallback parser for legacy raw body text (strips .toto/.zip filenames & #IDs)
        var out: [DisplaySkinRow] = []
        for rawLine in alert.body.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty
                || line.hasPrefix("Đã hoàn ")
                || line.hasPrefix("Đã thu hồi ")
                || line.hasPrefix("Số dư mới:")
                || line.hasPrefix("Lý do:")
                || line.hasPrefix("Cộng +") {
                continue
            }
            let content: String
            if line.hasPrefix("Gói skin:") {
                content = String(line.dropFirst("Gói skin:".count))
            } else if line.hasPrefix("•") {
                content = String(line.dropFirst(1))
            } else {
                content = line
            }
            let parts = content.components(separatedBy: ", ")
            for part in parts {
                let cleaned = Self.stripTechnicalClutter(part)
                guard !cleaned.isEmpty else { continue }
                let (h, s) = Self.splitHeroAndSkin(cleaned)
                out.append(DisplaySkinRow(id: out.count, hero: h, skin: s, targetSummary: nil, iconURL: nil, priceVnd: nil))
            }
        }
        return out
    }

    private static func stripTechnicalClutter(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip leading "Skin tự chọn #466:" or "Mod #45:" or "Mua 1 gói mod:"
        if let regex = try? NSRegularExpression(pattern: #"^(?:(?:Skin tự chọn|Mod)\s*#\d+\s*:\s*|Mua\s+\d+\s+gói\s+mod\s*:\s*)"#, options: [.caseInsensitive]) {
            text = regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        }
        // Strip parenthesized archive filenames like "(Tulen_Satoru_Gojo_Pick1_1.64.1.toto)"
        if let regex = try? NSRegularExpression(pattern: #"\s*\([^)]*\.(?:toto|zip|3105)\)"#, options: [.caseInsensitive]) {
            text = regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        }
        // Strip trailing "(+N mục khác)" if glued on
        if let regex = try? NSRegularExpression(pattern: #"\s*\(\+\d+\s+mục khác\)"#, options: [.caseInsensitive]) {
            text = regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func splitHeroAndSkin(_ cleaned: String) -> (String, String) {
        for sep in [" · ", " - "] {
            if let range = cleaned.range(of: sep) {
                let h = String(cleaned[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                let s = String(cleaned[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !h.isEmpty && !s.isEmpty {
                    return (h, s)
                }
            }
        }
        return ("", cleaned)
    }

    private var subtitleText: String {
        let count = resolvedRevokedCount
        if isRevokeOnly {
            return count > 0 ? "Đã gỡ \(count) gói skin khỏi mục Đã mua" : "Đã cập nhật mục Đã mua của bạn"
        }
        if alert.kind == "skin_revoke_refund", count > 0 {
            return "Đã thu hồi \(count) gói skin lỗi và hoàn tiền ví"
        }
        return "Tiền đã được cộng trực tiếp vào số dư ví"
    }

    var body: some View {
        let isDark = colorScheme == .dark
        let rows = resolvedRows

        VStack(spacing: 16) {
            // 1. Compact Header
            VStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(accentColor.opacity(isDark ? 0.22 : 0.13))
                        .frame(width: 56, height: 56)
                    Image(systemName: iconName)
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(accentColor)
                }

                VStack(spacing: 4) {
                    Text(alert.title.isEmpty ? "Thông báo tài khoản" : alert.title)
                        .font(.system(size: 19, weight: .heavy, design: .rounded))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .multilineTextAlignment(.center)

                    Text(subtitleText)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.top, 2)

            // 2. Hero Amount & New Balance Receipt Box
            if let amountText = formattedAmount {
                VStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Text(amountText)
                            .font(.system(size: 26, weight: .black, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(accentColor)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)

                        if let walletLabel = walletBadgeText {
                            Text(walletLabel)
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(accentColor)
                                .lineLimit(1)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(accentColor.opacity(isDark ? 0.22 : 0.14))
                                .clipShape(Capsule())
                        }
                    }

                    if let bal = resolvedBalanceAfter {
                        Divider()
                            .overlay(accentColor.opacity(0.18))

                        HStack {
                            Text("Số dư ví mới")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(TotoroxTheme.textSecondary)
                            Spacer()
                            Text(Self.formatDotVND(bal))
                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(TotoroxTheme.textPrimary)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(accentColor.opacity(isDark ? 0.11 : 0.06))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(accentColor.opacity(0.28), lineWidth: 1)
                )
            }

            // 3. Clean Scannable Skin Receipt List
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Danh sách skin (\(rows.count))")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                        Spacer()
                        if rows.count > 4 {
                            Text("Cuộn xem hết")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.7))
                        }
                    }
                    .padding(.horizontal, 2)

                    Group {
                        if rows.count <= 3 {
                            skinRowsListView(rows, isDark: isDark)
                        } else {
                            ScrollView(.vertical, showsIndicators: true) {
                                skinRowsListView(rows, isDark: isDark)
                            }
                            .frame(maxHeight: 230)
                        }
                    }
                    .background(TotoroxTheme.pageBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(TotoroxTheme.cardBorderColor, lineWidth: 0.8)
                    )
                }
            }

            // 4. Reason Callout (only if admin provided one)
            if let reason = resolvedReason {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(accentColor)
                        .padding(.top, 1)
                    Text("Lý do: \(reason)")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(TotoroxTheme.pageBackground)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            // 5. Primary CTA
            VStack(spacing: 10) {
                Button {
                    TotoroxHaptics.success()
                    onAcknowledge()
                } label: {
                    Text("Đã hiểu")
                        .font(.system(size: 15.5, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13.5)
                        .background(accentColor)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(TotoroxPressScaleStyle(scale: 0.98))

                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Ví & mục Đã mua đã tự đồng bộ")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.75))
            }
        }
        .padding(20)
        .background(TotoroxTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(accentColor.opacity(isDark ? 0.40 : 0.24), lineWidth: 1.2)
        )
        .shadow(color: Color.black.opacity(isDark ? 0.45 : 0.16), radius: 24, y: 10)
    }

    @ViewBuilder
    private func skinRowsListView(_ rows: [DisplaySkinRow], isDark: Bool) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { idx, row in
                HStack(alignment: .top, spacing: 10) {
                    skinRowAvatar(row, isDark: isDark)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.titleText)
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(TotoroxTheme.textPrimary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)

                        if let sub = row.targetSummary, !sub.isEmpty {
                            Text(sub)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(TotoroxTheme.textSecondary)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if let p = row.priceVnd, p > 0 {
                        Text(Self.formatDotVND(p))
                            .font(.system(size: 12.5, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(TotoroxTheme.textSecondary)
                            .lineLimit(1)
                            .padding(.top, 1)
                    }
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 11)

                if idx < rows.count - 1 {
                    Divider()
                        .padding(.leading, 61)
                }
            }
        }
    }

    @ViewBuilder
    private func skinRowAvatar(_ row: DisplaySkinRow, isDark: Bool) -> some View {
        let fallback = ZStack {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [accentColor.opacity(isDark ? 0.36 : 0.24), accentColor.opacity(isDark ? 0.18 : 0.10)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Text(row.initials.isEmpty ? "SK" : row.initials)
                .font(.system(size: 12, weight: .black, design: .rounded))
                .foregroundStyle(accentColor)
        }

        if let url = row.iconURL {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let img):
                    img
                        .resizable()
                        .scaledToFill()
                default:
                    fallback
                }
            }
            .frame(width: 40, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(TotoroxTheme.cardBorderColor, lineWidth: 0.7)
            )
        } else {
            fallback
                .frame(width: 40, height: 40)
        }
    }
}

private struct AccountAlertPopupOverlayModifier: ViewModifier {
    let suppressed: Bool
    @ObservedObject private var notifManager = InAppNotificationManager.shared

    func body(content: Content) -> some View {
        content
            .totoroxCenteredOverlay(
                isPresented: !suppressed && notifManager.activeAccountAlert != nil,
                maxWidth: 380,
                dismissOnBackdropTap: false,
                onDismiss: {
                    notifManager.dismissActiveAccountAlert()
                }
            ) {
                if let alert = notifManager.activeAccountAlert {
                    AccountAlertPopupCard(
                        alert: alert,
                        onAcknowledge: { notifManager.dismissActiveAccountAlert() }
                    )
                }
            }
    }
}

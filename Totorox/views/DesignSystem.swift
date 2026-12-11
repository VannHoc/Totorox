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
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var isVisible: Bool = false
    @State private var sheenActive: Bool = false

    // Xanh lá cực quang: đậm vừa phải hơn mint (#5BB9A8) nhưng rực và trong như ánh cực quang
    private let deepForest = Color(red: 0.075, green: 0.392, blue: 0.255)   // #136441
    private let emeraldMid = Color(red: 0.114, green: 0.596, blue: 0.388)   // #1D9863
    private let auroraGlow = Color(red: 0.302, green: 0.878, blue: 0.569)   // #4DE091
    private let auroraPale = Color(red: 0.650, green: 0.965, blue: 0.773)   // #A6F6C5

    private var isAnimationActive: Bool {
        isVisible && scenePhase == .active && !reduceMotion
    }

    var body: some View {
        Button {
            TotoroxHaptics.lightTap()
            action()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .font(.system(size: 13, weight: .bold))
                Text("Forum")
                    .font(.system(size: 12.5, weight: .bold))
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 11)
            .frame(height: 36)
            .fixedSize()
            .background {
                ZStack {
                    LinearGradient(
                        colors: [deepForest, emeraldMid, deepForest],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )

                    // Dải cực quang trượt nhẹ bằng GPU offset (không blur, không redraw gradient)
                    if isAnimationActive {
                        LinearGradient(
                            colors: [
                                .clear,
                                auroraGlow.opacity(0.45),
                                auroraPale.opacity(0.38),
                                .clear
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: 44)
                        .rotationEffect(.degrees(-18))
                        .offset(x: sheenActive ? 72 : -72)
                        .allowsHitTesting(false)
                    }

                    // Lớp ánh sáng phản chiếu tĩnh phía trên viên thuốc
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.22), Color.clear],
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
                                auroraPale.opacity(0.70),
                                auroraGlow.opacity(0.55),
                                auroraPale.opacity(0.70)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        lineWidth: 1.0
                    )
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title.isEmpty ? "Forum" : title)
        .onAppear {
            isVisible = true
            syncAnimation()
        }
        .onDisappear {
            isVisible = false
            stopAnimation()
        }
        .onChange(of: isAnimationActive) { active in
            if active {
                syncAnimation()
            } else {
                stopAnimation()
            }
        }
    }

    private func syncAnimation() {
        guard isAnimationActive else {
            stopAnimation()
            return
        }
        withAnimation(.linear(duration: 3.0).repeatForever(autoreverses: false)) {
            sheenActive = true
        }
    }

    private func stopAnimation() {
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            sheenActive = false
        }
    }
}

// MARK: - Reusable Header Component

struct TotoroxTopHeader: View {
    var isOnVibrantBackground: Bool = false
    var showsSettingsBadge: Bool = false
    var onCommunityTapped: (() -> Void)? = nil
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
        HStack(alignment: .center, spacing: 10) {
            // Official App Logo with standard iOS squircle corner radius
            AppLogo(size: 36)
                .overlay(
                    RoundedRectangle(cornerRadius: 36 * 0.22, style: .continuous)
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

            // App Title — khóa 1 dòng, tuyệt đối không gãy "Totoro\nx"
            Text("Totorox")
                .font(.system(size: 19.5, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(useWhiteVibrantInk ? Color.white : TotoroxTheme.textPrimary)
                .shadow(
                    color: useWhiteVibrantInk ? Color.black.opacity(0.28) : Color.clear,
                    radius: 2,
                    x: 0,
                    y: 1
                )

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                if let onCommunityTapped {
                    AuroraCommunityPillButton(
                        title: language.text("community.button_title"),
                        action: onCommunityTapped
                    )
                }

                if let onToggleTheme {
                    Button {
                        TotoroxHaptics.lightTap()
                        onToggleTheme()
                    } label: {
                        headerCircleButton(
                            systemName: themeManager.mode.iconName,
                            size: 15
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(themeManager.mode.displayTitle(for: language))
                }

                // Settings Gear Button
                Button(action: onSettingsTapped) {
                    headerCircleButton(
                        systemName: "gearshape",
                        size: 16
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
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private func headerCircleButton(systemName: String, size: CGFloat) -> some View {
        ZStack {
            Circle()
                .fill(
                    useWhiteVibrantInk
                        ? Color.white.opacity(0.20)
                        : (useLightVibrantGlass ? Color.white.opacity(0.84) : TotoroxTheme.searchBackground)
                )
                .frame(width: 36, height: 36)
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
                    .minimumScaleFactor(0.75)
            }

            Spacer(minLength: 4)

            Button(action: onRedeemTapped) {
                HStack(spacing: 3) {
                    Image(systemName: "ticket.fill")
                        .font(.system(size: 10, weight: .semibold))
                    Text(language.text("account.status_redeem"))
                        .font(.system(size: 11, weight: .bold))
                        .lineLimit(1)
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
                    .lineLimit(1)

                Spacer(minLength: 6)

                Text(language.text(needsLocalResync ? "udid.resync.cta_short" : "udid.verify.cta_short"))
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(Color.orange)
                    .lineLimit(1)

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

// MARK: - Unified Progress Card

struct TotoroxProgressCard: View {
    let title: String
    var detailText: String = ""
    var fraction: Double? = nil
    var accentColor: Color = TotoroxTheme.mintAccent
    var titleColor: Color? = nil
    var detailColor: Color? = nil
    var backgroundColor: Color? = nil
    var borderColor: Color? = nil
    var cornerRadius: CGFloat = 14
    var isCancelling: Bool = false
    var onCancel: (() -> Void)? = nil

    @Environment(\.appLanguage) private var language

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ProgressView()
                    .scaleEffect(0.85)
                    .tint(accentColor)

                Text(title)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(titleColor ?? TotoroxTheme.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: 6)

                if let frac = fraction {
                    Text("\(Int((min(max(frac, 0), 1) * 100).rounded()))%")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(accentColor)
                }

                if let onCancel {
                    Button(action: onCancel) {
                        Text(
                            isCancelling
                                ? language.text("folders.task.cancelling")
                                : language.text("common.cancel")
                        )
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(Color.red)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.red.opacity(0.12))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isCancelling)
                }
            }

            if let frac = fraction {
                ProgressView(value: min(max(frac, 0.02), 1.0), total: 1.0)
                    .tint(accentColor)
            } else {
                ProgressView()
                    .progressViewStyle(.linear)
                    .tint(accentColor)
            }

            if !detailText.isEmpty {
                Text(detailText)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(detailColor ?? TotoroxTheme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(14)
        .background(backgroundColor ?? TotoroxTheme.activeCardBackground)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(borderColor ?? TotoroxTheme.cardBorderColor, lineWidth: 0.8)
        )
        .shadow(color: backgroundColor == nil ? TotoroxTheme.shadowColor : .clear, radius: 8, x: 0, y: 3)
    }
}

// MARK: - Reusable Search Bar Component

struct TotoroxSearchBar: View {
    @Binding var text: String
    var placeholder: String? = nil
    var onFilterTapped: (() -> Void)? = nil
    @Environment(\.appLanguage) private var language

    var body: some View {
        let promptText = placeholder ?? language.text("search.default_placeholder")
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(TotoroxTheme.textSecondary)

            TextField(
                "",
                text: $text,
                prompt: Text(promptText).foregroundColor(TotoroxTheme.textSecondary)
            )
            .font(.system(size: 15))
            .foregroundStyle(TotoroxTheme.textPrimary)
            .tint(TotoroxTheme.mintAccent)

            if !text.isEmpty {
                Button(action: { text = "" }) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                }
            }

            if let onFilter = onFilterTapped {
                Button(action: onFilter) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(TotoroxTheme.searchBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, 16)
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
                    .font(.system(size: 15, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(activeAppearance ? TotoroxTheme.mintAccent : TotoroxTheme.disabledBackground)
            .foregroundColor(activeAppearance ? .white : TotoroxTheme.disabledText)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: activeAppearance ? TotoroxTheme.mintAccent.opacity(0.3) : Color.clear, radius: 8, x: 0, y: 4)
        }
        .disabled(!isEnabled || isLoading)
        .buttonStyle(.plain)
    }
}

// MARK: - Reusable Pill Selector

struct TotoroxPillSelector<T: Hashable>: View {
    let items: [T]
    @Binding var selected: T
    let titleProvider: (T) -> String

    var body: some View {
        HStack(spacing: 8) {
            ForEach(items, id: \.self) { item in
                let isSelected = (item == selected)
                Button(action: {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        selected = item
                    }
                }) {
                    Text(titleProvider(item))
                        .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                        .foregroundColor(isSelected ? .white : TotoroxTheme.textSecondary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(isSelected ? TotoroxTheme.mintAccent : TotoroxTheme.searchBackground)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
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
            if let icon = UIImage(named: "AppAvatar") ?? UIImage(named: "AppIcon") {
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

struct ActivityViewControllerWrapper: UIViewControllerRepresentable {
    let activityItems: [Any]
    var applicationActivities: [UIActivity]? = nil

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: applicationActivities)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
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
        memoryCache.countLimit = 250
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        cacheDir = base.appendingPathComponent("TotoroxIconCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
    }

    private func fileURL(for url: URL) -> URL {
        let key = url.absoluteString
        let hash = key.utf8.reduce(UInt64(5381)) { ($0 &<< 5) &+ $0 &+ UInt64($1) }
        return cacheDir.appendingPathComponent("\(hash).img")
    }

    func cachedImage(for url: URL) -> UIImage? {
        let key = url.absoluteString as NSString
        if let mem = memoryCache.object(forKey: key) {
            return mem
        }
        let diskURL = fileURL(for: url)
        guard let data = try? Data(contentsOf: diskURL),
              let img = UIImage(data: data) else {
            return nil
        }
        memoryCache.setObject(img, forKey: key)
        return img
    }

    func loadImage(from url: URL) async -> UIImage? {
        if let cached = cachedImage(for: url) {
            return cached
        }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let img = UIImage(data: data) else {
                return nil
            }
            memoryCache.setObject(img, forKey: url.absoluteString as NSString)
            try? data.write(to: fileURL(for: url), options: .atomic)
            return img
        } catch {
            return nil
        }
    }
}

struct CachedRemoteImage<Placeholder: View>: View {
    let url: URL
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var uiImage: UIImage?

    init(url: URL, @ViewBuilder placeholder: @escaping () -> Placeholder) {
        self.url = url
        self.placeholder = placeholder
        // Đọc đồng bộ từ RAM/Disk ngay lúc khởi tạo để không bị nháy khung trắng
        _uiImage = State(initialValue: TotoroxImageCache.shared.cachedImage(for: url))
    }

    var body: some View {
        Group {
            if let uiImage {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
            } else {
                placeholder()
            }
        }
        .task(id: url) {
            guard uiImage == nil else { return }
            if let loaded = await TotoroxImageCache.shared.loadImage(from: url) {
                uiImage = loaded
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
                .buttonStyle(.plain)
                .accessibilityLabel(language.text("common.close"))
                .padding(14)
            }
        }
        .background(TotoroxTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(tone.color.opacity(isDark ? 0.34 : 0.22), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(isDark ? 0.50 : 0.16), radius: 24, x: 0, y: 10)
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
        .buttonStyle(.plain)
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
        .buttonStyle(.plain)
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

    private var balanceVnd: Int {
        license.balanceVnd
    }

    private var isActiveFeature: Bool {
        featureInfo?.isActive ?? true
    }

    private var hasEnoughBalance: Bool {
        balanceVnd >= priceVnd
    }

    var body: some View {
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
                    Text(displayTitle)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                    if !displayDescription.isEmpty {
                        Text(displayDescription)
                            .font(.system(size: 12.5))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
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
                    Text(language.text("account.wallet_balance_label"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                    Text(TotoroxCurrency.formatVND(balanceVnd))
                        .font(.system(size: 15, weight: .bold, design: .monospaced))
                        .foregroundStyle(hasEnoughBalance ? TotoroxTheme.mintAccent : Color.orange)
                }
            }
            .padding(12)
            .background(TotoroxTheme.searchBackground)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            if !license.isDeviceVerified {
                DeviceVerificationCard(compact: true)
            } else if !isActiveFeature {
                Text(language.text("feature.unlock.disabled_notice"))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Color.orange)
            } else {
                if !hasEnoughBalance {
                    let shortage = priceVnd - balanceVnd
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(Color.orange)
                        Text(language.text("feature.unlock.insufficient_fmt", TotoroxCurrency.formatVND(shortage)))
                            .font(.system(size: 12.5))
                            .foregroundStyle(Color.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if let feedbackMessage {
                    Text(feedbackMessage)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(isErrorFeedback ? Color.red : TotoroxTheme.mintAccent)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if hasEnoughBalance {
                    TotoroxPrimaryButton(
                        title: priceVnd == 0
                            ? language.text("feature.unlock.activate_free")
                            : language.text("feature.unlock.cta_fmt", TotoroxCurrency.formatVND(priceVnd)),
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
        .task {
            if license.featuresCatalog.isEmpty {
                await license.refreshFeatures()
            }
        }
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

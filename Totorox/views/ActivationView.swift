import SwiftUI
import UIKit

/// Màn hình Đăng nhập / Đăng ký tài khoản — hiện khi `LicenseManager.status.isAuthenticated == false`.
struct ActivationView: View {
    private enum AuthMode: String, CaseIterable, Identifiable {
        case login
        case register

        var id: String { rawValue }
    }

    private enum FocusField: Hashable {
        case username
        case password
        case confirmPassword
    }

    @ObservedObject private var license = LicenseManager.shared
    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var bootstrap = BootstrapManager.shared
    @Environment(\.appLanguage) private var language
    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @Namespace private var authSegmentNamespace
    @FocusState private var focusedField: FocusField?

    @State private var authMode: AuthMode = .login
    @State private var usernameInput: String = ""
    @State private var passwordInput: String = ""
    @State private var confirmPasswordInput: String = ""
    @State private var showPassword: Bool = false
    @State private var localError: String? = nil

    // 2.5D Living Mascot states perched on top-center of auth card
    @State private var mascotAppeared = false
    @State private var headBreathing = false
    @State private var happyBounce = false

    private var isDark: Bool { colorScheme == .dark }

    private var isBusy: Bool {
        if case .authenticating = license.status { return true }
        return false
    }

    private var activeErrorMessage: String? {
        if let localError, !localError.isEmpty {
            return localError
        }
        if case .rejected(let msg) = license.status {
            return msg
        }
        return nil
    }

    private var primaryCTAFill: Color {
        isDark
            ? Color(red: 0.424, green: 0.894, blue: 0.745) // #6CE4BE
            : TotoroxTheme.mintAccent
    }

    private var primaryCTAInk: Color {
        isDark
            ? Color(red: 0.047, green: 0.165, blue: 0.133) // #0C2A22
            : Color.white
    }

    private var hasLayeredMascot: Bool {
        UIImage(named: "MascotPeekHead") != nil && UIImage(named: "MascotPeekPaws") != nil
    }

    private let mascotWidth: CGFloat = 104
    private let mascotHeight: CGFloat = 81
    private var rimAnchorOffsetY: CGFloat { -(mascotHeight * 0.86) }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 18) {
                topThemeBar

                headerSection

                authCardWithMascot

                ActivationSupportLinksSection()
            }
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollIndicators(.hidden)
        .background(TotoroxTheme.pageBackground.ignoresSafeArea())
        .preferredColorScheme(themeManager.mode.colorScheme)
        .onChange(of: authMode) { _ in
            localError = nil
        }
        .onAppear {
            startMascotLife()
        }
    }

    // MARK: - Top Theme Toggle Bar

    private var topThemeBar: some View {
        HStack {
            Spacer()
            Button {
                TotoroxHaptics.lightTap()
                themeManager.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: themeManager.mode.iconName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(TotoroxTheme.mintAccent)
                    Text(themeManager.mode.displayTitle(for: language))
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(TotoroxTheme.cardBackground)
                .overlay(
                    Capsule()
                        .stroke(TotoroxTheme.cardBorderColor, lineWidth: 0.8)
                )
                .clipShape(Capsule())
            }
            .buttonStyle(TotoroxPressScaleStyle(scale: 0.94))
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        VStack(spacing: 7) {
            if !hasLayeredMascot {
                AppLogo(size: 64)
                    .shadow(color: TotoroxTheme.mintAccent.opacity(0.20), radius: 10, x: 0, y: 4)
                    .padding(.bottom, 4)
            }

            Text(authMode == .login ? language.text("auth.title_login") : language.text("auth.title_register"))
                .font(.system(size: 25, weight: .heavy, design: .rounded))
                .foregroundStyle(TotoroxTheme.textPrimary)
                .multilineTextAlignment(.center)

            Text(authMode == .login ? language.text("auth.subtitle_login") : language.text("auth.subtitle_register"))
                .font(.system(size: 13.5, weight: .medium, design: .rounded))
                .foregroundStyle(TotoroxTheme.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 8)
        }
        .padding(.top, 2)
    }

    // MARK: - 3-Layer 2.5D Living Mascot + Login/Register Card

    private var authCardWithMascot: some View {
        ZStack(alignment: .top) {
            // LAYER 0: Mascot Head behind the top-center border of the card
            // 3 independent composable stages (Boop -> Breathing -> Entrance) so there is zero snap or jitter!
            if hasLayeredMascot {
                Image("MascotPeekHead")
                    .resizable()
                    .scaledToFit()
                    .frame(width: mascotWidth, height: mascotHeight)
                    // Stage 1: Tap-to-boop (independent spring, never interrupts breathing)
                    .rotationEffect(.degrees(happyBounce ? -5.5 : 0), anchor: .bottom)
                    .offset(y: happyBounce ? -5 : 0)
                    .animation(
                        reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.62),
                        value: happyBounce
                    )
                    // Stage 2: Idle breathing (starts at EXACT 0° / 0pt for C1-continuous handoff)
                    .rotationEffect(.degrees(headBreathing ? 1.8 : 0), anchor: .bottom)
                    .offset(y: headBreathing ? -2.2 : 0)
                    .animation(
                        reduceMotion ? nil : .easeInOut(duration: 2.4).repeatForever(autoreverses: true),
                        value: headBreathing
                    )
                    // Stage 3: Smooth single-curve entrance rising from behind the card rim
                    .scaleEffect(mascotAppeared ? 1.0 : 0.93, anchor: .bottom)
                    .offset(y: rimAnchorOffsetY + (mascotAppeared ? 0 : 26))
                    .opacity(mascotAppeared ? 1 : 0)
                    .animation(
                        reduceMotion ? nil : .spring(response: 0.54, dampingFraction: 0.82),
                        value: mascotAppeared
                    )
                    .zIndex(0)
                    .accessibilityHidden(true)
            }

            // LAYER 1: Auth Card Body
            authCard
                .zIndex(1)

            // LAYER 2: Mascot Paws + Golden Star clamped OVER the front top-center border
            if hasLayeredMascot {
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
                    .shadow(color: Color.black.opacity(isDark ? 0.42 : 0.18), radius: 4, x: 0, y: 3.5)
                    // Stage 3: Smooth entrance rising in sync with head
                    .scaleEffect(mascotAppeared ? 1.0 : 0.94, anchor: .bottom)
                    .offset(y: rimAnchorOffsetY + (mascotAppeared ? 0 : 13))
                    .opacity(mascotAppeared ? 1 : 0)
                    .animation(
                        reduceMotion ? nil : .spring(response: 0.50, dampingFraction: 0.84).delay(0.03),
                        value: mascotAppeared
                    )
                    .contentShape(Rectangle())
                    .onTapGesture {
                        triggerMascotBoop()
                    }
                    .zIndex(2)
                    .accessibilityHidden(true)
            }
        }
        .padding(.top, hasLayeredMascot ? 66 : 0)
    }

    private var authCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Smooth Sliding Pill Mode Switcher (Đăng nhập | Đăng ký)
            HStack(spacing: 4) {
                ForEach(AuthMode.allCases) { mode in
                    let selected = (authMode == mode)
                    Button {
                        TotoroxHaptics.lightTap()
                        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.80)) {
                            authMode = mode
                        }
                    } label: {
                        Text(mode == .login ? language.text("auth.mode_login") : language.text("auth.mode_register"))
                            .font(.system(size: 14, weight: selected ? .bold : .semibold, design: .rounded))
                            .foregroundStyle(selected ? TotoroxTheme.textPrimary : TotoroxTheme.textSecondary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 38)
                            .background {
                                if selected {
                                    Capsule()
                                        .fill(isDark ? Color(red: 0.18, green: 0.22, blue: 0.29) : TotoroxTheme.cardBackground)
                                        .shadow(color: Color.black.opacity(isDark ? 0.24 : 0.08), radius: 4, x: 0, y: 2)
                                        .matchedGeometryEffect(id: "authModePill", in: authSegmentNamespace)
                                }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(TotoroxPressScaleStyle(scale: 0.97))
                }
            }
            .padding(4)
            .background(TotoroxTheme.searchBackground)
            .clipShape(Capsule())
            .padding(.top, hasLayeredMascot ? 6 : 0)

            // Input Stack
            VStack(spacing: 11) {
                // Username
                authInputContainer(focused: focusedField == .username) {
                    Image(systemName: "person")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(focusedField == .username ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary)
                        .frame(width: 20)

                    TextField(
                        "",
                        text: $usernameInput,
                        prompt: Text(language.text("auth.username_placeholder"))
                            .foregroundColor(TotoroxTheme.textSecondary)
                    )
                    .font(.system(size: 15))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .tint(TotoroxTheme.mintAccent)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.next)
                    .focused($focusedField, equals: .username)
                    .onSubmit {
                        focusedField = .password
                    }
                }

                // Password
                authInputContainer(focused: focusedField == .password) {
                    Image(systemName: "lock")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(focusedField == .password ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary)
                        .frame(width: 20)

                    Group {
                        if showPassword {
                            TextField(
                                "",
                                text: $passwordInput,
                                prompt: Text(language.text("auth.password_placeholder"))
                                    .foregroundColor(TotoroxTheme.textSecondary)
                            )
                        } else {
                            SecureField(
                                "",
                                text: $passwordInput,
                                prompt: Text(language.text("auth.password_placeholder"))
                                    .foregroundColor(TotoroxTheme.textSecondary)
                            )
                        }
                    }
                    .font(.system(size: 15))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .tint(TotoroxTheme.mintAccent)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(authMode == .register ? .next : .go)
                    .focused($focusedField, equals: .password)
                    .onSubmit {
                        if authMode == .register {
                            focusedField = .confirmPassword
                        } else if canSubmit && !isBusy {
                            submitAuth()
                        }
                    }

                    Button {
                        TotoroxHaptics.lightTap()
                        showPassword.toggle()
                    } label: {
                        Image(systemName: showPassword ? "eye.slash" : "eye")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                            .frame(width: 30, height: 30)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(TotoroxPressScaleStyle(scale: 0.9))
                }

                // Confirm Password (Register only)
                if authMode == .register {
                    authInputContainer(focused: focusedField == .confirmPassword) {
                        Image(systemName: "checkmark.shield")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(focusedField == .confirmPassword ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary)
                            .frame(width: 20)

                        Group {
                            if showPassword {
                                TextField(
                                    "",
                                    text: $confirmPasswordInput,
                                    prompt: Text(language.text("auth.confirm_password_placeholder"))
                                        .foregroundColor(TotoroxTheme.textSecondary)
                                )
                            } else {
                                SecureField(
                                    "",
                                    text: $confirmPasswordInput,
                                    prompt: Text(language.text("auth.confirm_password_placeholder"))
                                        .foregroundColor(TotoroxTheme.textSecondary)
                                )
                            }
                        }
                        .font(.system(size: 15))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .tint(TotoroxTheme.mintAccent)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .focused($focusedField, equals: .confirmPassword)
                        .onSubmit {
                            if canSubmit && !isBusy {
                                submitAuth()
                            }
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }

            if let evictionNotice = license.sessionEvictionNotice, !evictionNotice.isEmpty {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "shield.lefthalf.filled.trianglebadge.exclamationmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.orange)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(language.text("auth.session_evicted_title"))
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .foregroundStyle(Color.orange)
                        Text(evictionNotice)
                            .font(.system(size: 12.5))
                            .foregroundStyle(TotoroxTheme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(isDark ? 0.14 : 0.10))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.orange.opacity(0.32), lineWidth: 0.9)
                )
            } else if let errorMessage = activeErrorMessage {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(TotoroxTheme.badgeText)
                        .padding(.top, 1)
                    Text(errorMessage)
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(TotoroxTheme.badgeText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(TotoroxTheme.badgeBackground)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            // Primary Submit CTA
            let activeAppearance = canSubmit || isBusy
            Button {
                TotoroxHaptics.lightTap()
                focusedField = nil
                submitAuth()
            } label: {
                HStack(spacing: 8) {
                    if isBusy {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle(tint: primaryCTAInk))
                            .scaleEffect(0.9)
                    }
                    Text(authMode == .login ? language.text("auth.login_button") : language.text("auth.register_button"))
                        .font(.system(size: 15.5, weight: .bold, design: .rounded))
                }
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(activeAppearance ? primaryCTAFill : TotoroxTheme.disabledBackground)
                .foregroundStyle(activeAppearance ? primaryCTAInk : TotoroxTheme.disabledText)
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                .shadow(
                    color: activeAppearance ? primaryCTAFill.opacity(isDark ? 0.24 : 0.28) : Color.clear,
                    radius: 10,
                    x: 0,
                    y: 4
                )
            }
            .disabled(!canSubmit || isBusy)
            .buttonStyle(TotoroxPressScaleStyle(scale: 0.97))

            if authMode == .login {
                Button {
                    TotoroxHaptics.lightTap()
                    openForgotPasswordBot()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 12, weight: .semibold))
                        Text(language.text("auth.forgot_password_button"))
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(TotoroxTheme.mintAccent)
                    .frame(maxWidth: .infinity)
                    .frame(height: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(TotoroxPressScaleStyle(scale: 0.96))
            }
        }
        .padding(18)
        .background {
            ZStack(alignment: .top) {
                TotoroxTheme.cardBackground
                RadialGradient(
                    colors: [
                        Color(red: 1.0, green: 0.824, blue: 0.349).opacity(isDark ? 0.10 : 0.14),
                        TotoroxTheme.mintAccent.opacity(isDark ? 0.06 : 0.08),
                        Color.clear
                    ],
                    center: .center,
                    startRadius: 2,
                    endRadius: 72
                )
                .frame(width: 150, height: 76)
                .offset(y: -30)
                .allowsHitTesting(false)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(TotoroxTheme.cardBorderColor, lineWidth: 1)
        )
        .shadow(color: TotoroxTheme.shadowColor, radius: 14, x: 0, y: 6)
    }

    private func authInputContainer<Content: View>(
        focused: Bool,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(spacing: 10) {
            content()
        }
        .padding(.horizontal, 14)
        .frame(height: 48)
        .background(TotoroxTheme.searchBackground)
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(
                    focused ? TotoroxTheme.mintAccent.opacity(0.75) : TotoroxTheme.cardBorderColor,
                    lineWidth: focused ? 1.25 : 0.8
                )
        )
        .animation(.easeOut(duration: 0.16), value: focused)
    }

    private var canSubmit: Bool {
        let userOK = !usernameInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let passOK = !passwordInput.isEmpty
        if authMode == .register {
            return userOK && passOK && !confirmPasswordInput.isEmpty
        }
        return userOK && passOK
    }

    // MARK: - Mascot Life Helpers

    private func startMascotLife() {
        guard !mascotAppeared else { return }
        if reduceMotion {
            mascotAppeared = true
            return
        }
        DispatchQueue.main.async {
            mascotAppeared = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.62) {
            headBreathing = true
        }
    }

    private func triggerMascotBoop() {
        TotoroxHaptics.lightTap()
        guard !reduceMotion else { return }
        happyBounce = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) {
            happyBounce = false
        }
    }

    // MARK: - Actions

    private func submitAuth() {
        localError = nil
        let cleanUser = usernameInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanUser.count >= 3 else {
            localError = language.text("auth.error.username_short")
            return
        }
        guard passwordInput.count >= 6 else {
            localError = language.text("auth.error.password_short")
            return
        }
        if authMode == .register && passwordInput != confirmPasswordInput {
            localError = language.text("auth.error.password_mismatch")
            return
        }

        Task {
            if authMode == .login {
                _ = await license.login(username: cleanUser, password: passwordInput)
            } else {
                _ = await license.register(username: cleanUser, password: passwordInput)
            }
        }
    }

    private func openForgotPasswordBot() {
        localError = nil
        if let direct = resolvedTelegramBotURL() {
            openURL(direct)
            return
        }
        Task {
            await bootstrap.checkBootstrap()
            if let fetched = resolvedTelegramBotURL() {
                openURL(fetched)
            } else {
                localError = language.text("auth.forgot_password_unavailable")
            }
        }
    }

    private func resolvedTelegramBotURL() -> URL? {
        let raw = bootstrap.telegramBotURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !raw.isEmpty, let url = URL(string: raw) {
            return url
        }
        let user = bootstrap.telegramBotUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        if !user.isEmpty, let url = URL(string: "https://t.me/\(user)") {
            return url
        }
        return nil
    }
}

/// Thẻ liên kết Web Store & Telegram gọn 2 cột cân đối dùng chung cho Đăng nhập & Modal Kích hoạt gói.
private struct ActivationSupportLinksSection: View {
    @Environment(\.appLanguage) private var language
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var columns: [GridItem] {
        let count = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        return Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: count)
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            supportLinkTile(
                url: URL(string: "https://totorox.io.vn")!,
                icon: "bag.fill",
                accentColor: TotoroxTheme.mintAccent,
                title: language.text("activation.web_store_title"),
                handle: "totorox.io.vn",
                subtitle: language.text("activation.web_store_subtitle")
            )

            supportLinkTile(
                url: URL(string: "https://t.me/milototoro")!,
                icon: "paperplane.fill",
                accentColor: Color(red: 0.34, green: 0.62, blue: 0.96),
                title: language.text("activation.buy_support_title"),
                handle: "@milototoro",
                subtitle: language.text("activation.buy_support_subtitle")
            )
        }
    }

    private func supportLinkTile(
        url: URL,
        icon: String,
        accentColor: Color,
        title: String,
        handle: String,
        subtitle: String
    ) -> some View {
        Link(destination: url) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(accentColor)
                    Text(title)
                        .font(.system(size: 13.5, weight: .bold, design: .rounded))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }

                Text(handle)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(accentColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(TotoroxTheme.textSecondary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
            .totoroxCard(cornerRadius: 16, padding: 13)
        }
        .buttonStyle(TotoroxPressScaleStyle(scale: 0.97))
    }
}

/// Modal Nhập mã kích hoạt (Redeem Code) dùng chung cho thanh trạng thái & SettingsView.
struct RedeemCodeSheet: View {
    @ObservedObject private var license = LicenseManager.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var language

    @State private var codeInput: String = ""
    @State private var isRedeeming: Bool = false
    @State private var errorMessage: String? = nil
    @State private var successMessage: String? = nil

    var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Image(systemName: "ticket.fill")
                                .font(.system(size: 22))
                                .foregroundStyle(TotoroxTheme.mintAccent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(language.text("redeem.title"))
                                    .font(.system(size: 18, weight: .bold, design: .rounded))
                                    .foregroundStyle(TotoroxTheme.textPrimary)
                                Text("@\(license.username)")
                                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(TotoroxTheme.mintAccent)
                            }
                        }

                        Text(language.text("redeem.subtitle"))
                            .font(.system(size: 13))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .totoroxCard()

                    if !license.isDeviceVerified {
                        DeviceVerificationCard(compact: false)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        Text(language.text("redeem.input_label"))
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(TotoroxTheme.textSecondary)

                        TextField(
                            "",
                            text: $codeInput,
                            prompt: Text(language.text("redeem.input_placeholder"))
                                .foregroundColor(TotoroxTheme.textSecondary)
                        )
                        .font(.system(size: 16, weight: .medium, design: .monospaced))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .tint(TotoroxTheme.mintAccent)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(TotoroxTheme.searchBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                        if let errorMessage {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(Color.red)
                                Text(errorMessage)
                                    .font(.system(size: 13))
                                    .foregroundStyle(Color.red)
                            }
                        }

                        if let successMessage {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(TotoroxTheme.mintAccent)
                                Text(successMessage)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(TotoroxTheme.mintAccent)
                            }
                        }

                        TotoroxPrimaryButton(
                            title: language.text("redeem.submit_button"),
                            icon: "bolt.shield.fill",
                            isLoading: isRedeeming,
                            isEnabled: license.isDeviceVerified
                                && !isRedeeming
                                && !codeInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ) {
                            submitRedeem()
                        }
                    }
                    .totoroxCard()

                    ActivationSupportLinksSection()
                }
                .padding(18)
                .animation(.easeInOut(duration: 0.2), value: license.isDeviceVerified)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)
            .background(TotoroxTheme.pageBackground.ignoresSafeArea())
            .navigationTitle(language.text("redeem.nav_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.text("common.close")) { dismiss() }
                }
            }
            .totoroxUDIDAlert($license.udidVerificationAlert)
        }
    }

    private func submitRedeem() {
        let clean = codeInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        isRedeeming = true
        errorMessage = nil
        successMessage = nil
        Task {
            let res = await license.redeem(code: clean)
            isRedeeming = false
            switch res {
            case .success(let payload):
                codeInput = ""
                let days = payload.addedDays ?? 0
                if (payload.addedUses ?? 0) == -1 || license.isUnlimited {
                    successMessage = language.text("redeem.success_unlimited", days)
                } else {
                    successMessage = language.text("redeem.success_finite", days, payload.addedUses ?? 0)
                }
            case .failure(let err):
                errorMessage = err.localizedDescription
            }
        }
    }
}

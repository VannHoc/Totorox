import SwiftUI
import UIKit

private struct ActivationLinkHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Màn hình Đăng nhập / Đăng ký tài khoản — hiện khi `LicenseManager.status.isAuthenticated == false`.
struct ActivationView: View {
    private enum AuthMode: String, CaseIterable, Identifiable {
        case login
        case register

        var id: String { rawValue }

        func title(for language: AppLanguage) -> String {
            switch self {
            case .login: return language.text("auth.mode_login")
            case .register: return language.text("auth.mode_register")
            }
        }
    }

    @ObservedObject private var license = LicenseManager.shared
    @ObservedObject private var themeManager = ThemeManager.shared
    @Environment(\.appLanguage) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var authMode: AuthMode = .login
    @State private var usernameInput: String = ""
    @State private var passwordInput: String = ""
    @State private var confirmPasswordInput: String = ""
    @State private var localError: String? = nil

    @FocusState private var isUsernameFocused: Bool
    @FocusState private var isPasswordFocused: Bool
    @FocusState private var isConfirmFocused: Bool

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

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 18) {
                HStack {
                    Spacer(minLength: 0)
                    themeToggleButton
                }

                headerSection

                authCard

                ActivationSupportLinksSection()
            }
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(TotoroxTheme.pageBackground.ignoresSafeArea())
        .preferredColorScheme(themeManager.mode.colorScheme)
        .tint(NeoStyle.accent)
        .onChange(of: authMode) { newMode in
            localError = nil
            if newMode == .login && isConfirmFocused {
                isConfirmFocused = false
            }
        }
    }

    private var themeToggleButton: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            themeManager.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: themeManager.mode.iconName)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(NeoStyle.accent)
                Text(themeManager.mode.displayTitle(for: language))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(TotoroxTheme.textPrimary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .buttonStyle(NeoPressStyle(density: .compact, padding: 0))
    }

    // MARK: - Header

    private var headerSection: some View {
        VStack(spacing: 10) {
            AppLogo(size: 72)

            Text(authMode == .login ? language.text("auth.title_login") : language.text("auth.title_register"))
                .font(.title2.weight(.bold))
                .foregroundStyle(TotoroxTheme.textPrimary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Text(authMode == .login ? language.text("auth.subtitle_login") : language.text("auth.subtitle_register"))
                .font(.subheadline)
                .foregroundStyle(TotoroxTheme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
        .padding(.top, 2)
    }

    // MARK: - Login / Register Card

    private var authCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            NeoSegmentedControl(
                items: AuthMode.allCases,
                selection: $authMode,
                title: { $0.title(for: language) },
                accentColor: NeoStyle.accent,
                density: .compact
            )

            NeoField(
                label: language.text("auth.username_label"),
                placeholder: language.text("auth.username_placeholder"),
                text: $usernameInput,
                icon: "person.fill",
                textContentType: .username,
                autocapitalization: .never,
                autocorrectionDisabled: true,
                submitLabel: .next,
                focus: $isUsernameFocused
            ) {
                isPasswordFocused = true
            }

            NeoField(
                label: language.text("auth.password_label"),
                placeholder: language.text("auth.password_placeholder"),
                text: $passwordInput,
                icon: "lock.fill",
                isSecure: true,
                textContentType: authMode == .login ? .password : .newPassword,
                autocapitalization: .never,
                autocorrectionDisabled: true,
                submitLabel: authMode == .login ? .go : .next,
                focus: $isPasswordFocused
            ) {
                if authMode == .register {
                    isConfirmFocused = true
                } else if canSubmit && !isBusy {
                    submitAuth()
                }
            }

            if authMode == .register {
                NeoField(
                    label: language.text("auth.confirm_password_label"),
                    placeholder: language.text("auth.confirm_password_placeholder"),
                    text: $confirmPasswordInput,
                    icon: "checkmark.shield.fill",
                    isSecure: true,
                    textContentType: .newPassword,
                    autocapitalization: .never,
                    autocorrectionDisabled: true,
                    submitLabel: .go,
                    focus: $isConfirmFocused
                ) {
                    if canSubmit && !isBusy {
                        submitAuth()
                    }
                }
            }

            if let errorMessage = activeErrorMessage {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Color.red)
                    Text(errorMessage)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.red)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color.red.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: NeoStyle.innerCornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: NeoStyle.innerCornerRadius, style: .continuous)
                        .strokeBorder(Color.red, lineWidth: 1.5)
                )
            }

            NeoPrimaryButton(
                title: authMode == .login ? language.text("auth.login_button") : language.text("auth.register_button"),
                icon: authMode == .login ? "arrow.right.circle.fill" : "person.badge.plus",
                isLoading: isBusy,
                isEnabled: !isBusy && canSubmit
            ) {
                submitAuth()
            }
            .padding(.top, 2)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: NeoStyle.pressDuration), value: authMode)
        .neoCard(
            background: TotoroxTheme.cardBackground,
            density: .regular,
            padding: NeoStyle.cardPadding,
            expandWidth: true,
            alignment: .leading
        )
    }

    private var canSubmit: Bool {
        let userOK = !usernameInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let passOK = !passwordInput.isEmpty
        if authMode == .register {
            return userOK && passOK && !confirmPasswordInput.isEmpty
        }
        return userOK && passOK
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

        isUsernameFocused = false
        isPasswordFocused = false
        isConfirmFocused = false

        Task {
            if authMode == .login {
                _ = await license.login(username: cleanUser, password: passwordInput)
            } else {
                _ = await license.register(username: cleanUser, password: passwordInput)
            }
        }
    }
}

/// Thẻ liên kết Web Store & Telegram dùng chung cho màn hình Đăng nhập và Modal Kích hoạt gói.
private struct ActivationSupportLinksSection: View {
    @Environment(\.appLanguage) private var language
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.openURL) private var openURL
    @State private var cardHeight: CGFloat = 86

    private var columns: [GridItem] {
        let count = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        return Array(
            repeating: GridItem(.flexible(), spacing: NeoStyle.gridSpacing, alignment: .top),
            count: count
        )
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: NeoStyle.gridSpacing) {
            supportLinkCard(
                url: URL(string: "https://totorox.io.vn")!,
                icon: "globe",
                iconTint: NeoStyle.accent,
                title: language.text("activation.web_store_title"),
                subtitle: language.text("activation.web_store_subtitle")
            )

            supportLinkCard(
                url: URL(string: "https://t.me/milototoro")!,
                icon: "paperplane.fill",
                iconTint: TotoroxTheme.textPrimary,
                title: language.text("activation.buy_support_title"),
                subtitle: language.text("activation.buy_support_subtitle")
            )
        }
        .onPreferenceChange(ActivationLinkHeightPreferenceKey.self) { measured in
            let target = max(86, measured)
            if abs(cardHeight - target) > 0.5 {
                cardHeight = target
            }
        }
    }

    private func supportLinkCard(
        url: URL,
        icon: String,
        iconTint: Color,
        title: String,
        subtitle: String
    ) -> some View {
        let iconShape = RoundedRectangle(cornerRadius: NeoStyle.fieldIconCornerRadius, style: .continuous)

        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            openURL(url)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center) {
                    Image(systemName: icon)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(iconTint)
                        .frame(width: 32, height: 32)
                        .background(
                            iconShape.fill(
                                iconTint == NeoStyle.accent
                                    ? NeoStyle.accent.opacity(0.16)
                                    : TotoroxTheme.searchBackground
                            )
                        )
                        .overlay(
                            iconShape.strokeBorder(NeoStyle.borderColor, lineWidth: NeoStyle.innerBorderWidth)
                        )
                        .accessibilityHidden(true)

                    Spacer(minLength: 6)

                    Image(systemName: "arrow.up.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                        .accessibilityHidden(true)
                }

                Text(title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                    .minimumScaleFactor(0.82)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: ActivationLinkHeightPreferenceKey.self,
                        value: proxy.size.height + 24
                    )
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .buttonStyle(
            NeoPressStyle(
                background: TotoroxTheme.cardBackground,
                density: .compact,
                padding: 12,
                minHeight: cardHeight,
                expandWidth: true,
                expandHeight: true,
                alignment: .topLeading
            )
        )
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isLink)
        .accessibilityLabel(title)
        .accessibilityHint(subtitle)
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
    @FocusState private var isCodeFocused: Bool

    private var canRedeem: Bool {
        license.isDeviceVerified
            && !isRedeeming
            && !codeInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        let iconShape = RoundedRectangle(cornerRadius: NeoStyle.innerCornerRadius, style: .continuous)

        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Image(systemName: "ticket.fill")
                                .font(.body.weight(.bold))
                                .foregroundStyle(NeoStyle.accent)
                                .frame(width: 36, height: 36)
                                .background(iconShape.fill(NeoStyle.accent.opacity(0.16)))
                                .overlay(
                                    iconShape.strokeBorder(NeoStyle.borderColor, lineWidth: NeoStyle.innerBorderWidth)
                                )
                                .accessibilityHidden(true)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(language.text("redeem.title"))
                                    .font(.headline.weight(.bold))
                                    .foregroundStyle(TotoroxTheme.textPrimary)
                                Text("@\(license.username)")
                                    .font(.system(.caption, design: .monospaced).weight(.bold))
                                    .foregroundStyle(NeoStyle.accent)
                            }

                            Spacer(minLength: 0)
                        }

                        Text(language.text("redeem.subtitle"))
                            .font(.caption)
                            .foregroundStyle(TotoroxTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .neoCard(
                        background: TotoroxTheme.cardBackground,
                        density: .compact,
                        padding: 14,
                        expandWidth: true,
                        alignment: .leading
                    )

                    if !license.isDeviceVerified {
                        DeviceVerificationCard(compact: false)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    VStack(alignment: .leading, spacing: 14) {
                        NeoField(
                            label: language.text("redeem.input_label"),
                            placeholder: language.text("redeem.input_placeholder"),
                            text: $codeInput,
                            icon: "ticket.fill",
                            autocapitalization: .characters,
                            autocorrectionDisabled: true,
                            submitLabel: .go,
                            inputFont: .system(.body, design: .monospaced).weight(.semibold),
                            focus: $isCodeFocused
                        ) {
                            if canRedeem {
                                submitRedeem()
                            }
                        }

                        if let errorMessage {
                            statusBanner(
                                icon: "exclamationmark.triangle.fill",
                                text: errorMessage,
                                tint: Color.red,
                                textColor: Color.red
                            )
                        }

                        if let successMessage {
                            statusBanner(
                                icon: "checkmark.circle.fill",
                                text: successMessage,
                                tint: NeoStyle.accent,
                                textColor: TotoroxTheme.textPrimary
                            )
                        }

                        NeoPrimaryButton(
                            title: language.text("redeem.submit_button"),
                            icon: "bolt.shield.fill",
                            isLoading: isRedeeming,
                            isEnabled: canRedeem
                        ) {
                            submitRedeem()
                        }
                    }
                    .neoCard(
                        background: TotoroxTheme.cardBackground,
                        density: .regular,
                        padding: NeoStyle.cardPadding,
                        expandWidth: true,
                        alignment: .leading
                    )

                    ActivationSupportLinksSection()
                }
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
                .padding(18)
                .animation(.easeInOut(duration: 0.2), value: license.isDeviceVerified)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(TotoroxTheme.pageBackground.ignoresSafeArea())
            .navigationTitle(language.text("redeem.nav_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.text("common.close")) { dismiss() }
                }
            }
            .alert(item: $license.udidVerificationAlert) { alertItem in
                Alert(
                    title: Text(alertItem.title),
                    message: Text(alertItem.message),
                    dismissButton: .default(Text(language.text("common.ok")))
                )
            }
        }
    }

    private func statusBanner(icon: String, text: String, tint: Color, textColor: Color) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(tint)
            Text(text)
                .font(.caption.weight(.semibold))
                .foregroundStyle(textColor)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(tint.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: NeoStyle.innerCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: NeoStyle.innerCornerRadius, style: .continuous)
                .strokeBorder(tint, lineWidth: 1.5)
        )
    }

    private func submitRedeem() {
        let clean = codeInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        isCodeFocused = false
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

import SwiftUI
import UIKit
import AVFoundation

private enum SettingsTab: String, CaseIterable, Identifiable {
    case app
    case account

    var id: String { rawValue }

    var bundleVideoBaseName: String {
        switch self {
        case .app: return "banner_app"
        case .account: return "banner_account"
        }
    }

    var iconName: String {
        switch self {
        case .app: return "app.badge.fill"
        case .account: return "person.crop.circle.fill"
        }
    }

    func title(for language: AppLanguage) -> String {
        switch self {
        case .app: return language.text("settings.tab_app")
        case .account: return language.text("settings.tab_account")
        }
    }

    var accentColor: Color {
        switch self {
        case .app:
            return TotoroxTheme.mintAccent
        case .account:
            return Color(red: 0.486, green: 0.365, blue: 0.941) // Royal Violet #7C5DF0
        }
    }
}

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    @ObservedObject private var license = LicenseManager.shared
    @ObservedObject private var themeManager = ThemeManager.shared
    @Environment(\.appLanguage) private var language
    @AppStorage(AppLanguage.storageKey) private var languageCode = AppLanguage.systemDefault.rawValue
    @Namespace private var tabSwitchNamespace

    @State private var selectedTab: SettingsTab = .app
    @State private var showLogs = false
    @State private var showClearCacheAlert = false
    @State private var cacheClearedMessage = false
    @State private var didCopyUDID = false
    @State private var showRedeemSheet = false
    @State private var showChangePasswordSheet = false
    @State private var showLogoutConfirm = false

    private var appShortVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "3.1"
    }

    private var appBuildVersion: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "7"
    }

    private var appBundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? "com.apple.mobile.MobileHouseArrest"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    // Live-Wallpaper Hero Banner (tự đổi hình nền động theo tab App / Tài khoản)
                    SettingsHeroLiveBanner(
                        selectedTab: selectedTab,
                        appShortVersion: appShortVersion,
                        appBuildVersion: appBuildVersion,
                        username: license.username,
                        hasActivePackage: license.hasActivePackage,
                        language: language
                    )

                    // Khung chuyển giữa App và Tài khoản
                    settingsTabSwitcher

                    // Nội dung theo tab đã chọn
                    if selectedTab == .app {
                        appTabContent
                            .transition(.opacity)
                    } else {
                        accountTabContent
                            .transition(.opacity)
                    }
                }
                .padding(16)
                .animation(.easeInOut(duration: 0.22), value: selectedTab)
                .animation(.easeInOut(duration: 0.25), value: license.hasActivePackage)
                .animation(.easeInOut(duration: 0.25), value: license.isDeviceVerified)
            }
            .scrollIndicators(.hidden)
            .background(TotoroxTheme.pageBackground)
            .navigationTitle(language.text("settings.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(language.text("common.done")) { dismiss() }
                        .fontWeight(.bold)
                        .foregroundColor(TotoroxTheme.mintAccent)
                }
            }
            .sheet(isPresented: $showLogs) {
                LogView()
                    .preferredColorScheme(themeManager.mode.colorScheme)
            }
            .sheet(isPresented: $showRedeemSheet) {
                RedeemCodeSheet()
                    .preferredColorScheme(themeManager.mode.colorScheme)
            }
            .sheet(isPresented: $showChangePasswordSheet) {
                ChangePasswordSheet()
                    .preferredColorScheme(themeManager.mode.colorScheme)
            }
            .alert(language.text("settings.clear_cache_confirm_title"), isPresented: $showClearCacheAlert) {
                Button(language.text("common.delete"), role: .destructive) {
                    clearTemporaryCache()
                }
                Button(language.text("common.cancel"), role: .cancel) {}
            } message: {
                Text(language.text("settings.clear_cache_confirm_msg"))
            }
            .alert(language.text("settings.clear_cache_success"), isPresented: $cacheClearedMessage) {
                Button(language.text("common.ok"), role: .cancel) {}
            }
            .alert(language.text("account.logout_confirm_title"), isPresented: $showLogoutConfirm) {
                Button(language.text("account.logout_button"), role: .destructive) {
                    dismiss()
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 180_000_000)
                        await license.logout()
                    }
                }
                Button(language.text("common.cancel"), role: .cancel) {}
            } message: {
                Text(language.text("account.logout_confirm_msg"))
            }
            .alert(item: settingsUDIDAlertBinding) { alertItem in
                Alert(
                    title: Text(alertItem.title),
                    message: Text(alertItem.message),
                    dismissButton: .default(Text(language.text("common.ok")))
                )
            }
        }
    }

    private var settingsUDIDAlertBinding: Binding<LicenseManager.UDIDVerificationAlert?> {
        Binding(
            get: { !showRedeemSheet ? license.udidVerificationAlert : nil },
            set: { newValue in
                if newValue == nil {
                    license.udidVerificationAlert = nil
                }
            }
        )
    }

    private var settingsTabSwitcher: some View {
        HStack(spacing: 6) {
            ForEach(SettingsTab.allCases) { tab in
                let isSelected = (selectedTab == tab)
                Button {
                    guard selectedTab != tab else { return }
                    TotoroxHaptics.lightTap()
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                        selectedTab = tab
                    }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: tab.iconName)
                            .font(.system(size: 14, weight: .semibold))
                        Text(tab.title(for: language))
                            .font(.system(size: 14, weight: .bold))
                            .lineLimit(1)

                        if tab == .account && !license.isDeviceVerified {
                            Circle()
                                .fill(isSelected ? Color.white : Color.orange)
                                .frame(width: 6, height: 6)
                        }
                    }
                    .foregroundStyle(isSelected ? .white : TotoroxTheme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(tab.accentColor)
                                .shadow(color: tab.accentColor.opacity(0.32), radius: 6, x: 0, y: 2)
                                .matchedGeometryEffect(id: "settingsTabPill", in: tabSwitchNamespace)
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(5)
        .background(TotoroxTheme.cardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(TotoroxTheme.cardBorderColor, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: TotoroxTheme.shadowColor, radius: 8, x: 0, y: 3)
    }

    private var appTabContent: some View {
        VStack(spacing: 16) {
            // Thông số ứng dụng (Phiên bản, Bundle ID, Hệ điều hành, Thiết bị...)
            VStack(alignment: .leading, spacing: 14) {
                Text(language.text("settings.section_project"))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(TotoroxTheme.textSecondary)

                settingsRow(
                    label: language.text("settings.app_name_label"),
                    value: "Totorox",
                    icon: "app.badge.fill"
                )
                Divider()
                settingsRow(
                    label: language.text("settings.app_version_label"),
                    value: "\(appShortVersion) (Build \(appBuildVersion))",
                    icon: "tag.fill",
                    isAccent: true
                )
                Divider()
                settingsRow(
                    label: language.text("settings.bundle_id_label"),
                    value: appBundleIdentifier,
                    icon: "barcode",
                    isVertical: true
                )
                Divider()
                settingsRow(
                    label: language.text("settings.supported_system"),
                    value: "iOS \(AppInfo.osVersion) (\(AppInfo.osBuild))",
                    icon: "iphone",
                    isVertical: true
                )
                Divider()
                settingsRow(
                    label: language.text("settings.device_model_label"),
                    value: AppInfo.hardwareDisplayName,
                    icon: "cpu"
                )
                Divider()
                settingsRow(
                    label: language.text("settings.founder_label"),
                    value: "VannHoc",
                    icon: "person.crop.circle.fill",
                    isAccent: true
                )
            }
            .totoroxCard()

            // Giao diện (Sáng / Tối) & Ngôn ngữ
            VStack(alignment: .leading, spacing: 14) {
                Text(language.text("settings.section_appearance"))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(TotoroxTheme.textSecondary)

                HStack(spacing: 10) {
                    ForEach(AppThemeMode.allCases) { mode in
                        let isSelected = (themeManager.mode == mode)
                        Button {
                            guard themeManager.mode != mode else { return }
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            withAnimation(.easeInOut(duration: 0.22)) {
                                themeManager.mode = mode
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: mode.iconName)
                                    .font(.system(size: 15, weight: .semibold))
                                Text(mode.displayTitle(for: language))
                                    .font(.system(size: 13.5, weight: .bold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(isSelected ? .white : TotoroxTheme.textPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                            .background(isSelected ? TotoroxTheme.mintAccent : TotoroxTheme.searchBackground)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(
                                        isSelected ? TotoroxTheme.mintAccent : TotoroxTheme.cardBorderColor,
                                        lineWidth: 1
                                    )
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }

                Divider()

                Text(language.text("settings.section_language"))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(TotoroxTheme.textSecondary)

                HStack(spacing: 10) {
                    Image(systemName: "globe")
                        .font(.system(size: 16))
                        .foregroundStyle(TotoroxTheme.mintAccent)
                        .frame(width: 24)

                    Picker("", selection: $languageCode) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.displayName).tag(lang.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }
            .totoroxCard()

            // Bảo trì & Nhật ký hệ thống
            VStack(alignment: .leading, spacing: 12) {
                Text(language.text("settings.section_maintenance"))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(TotoroxTheme.textSecondary)

                Button {
                    showClearCacheAlert = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "trash.fill")
                            .foregroundStyle(Color.orange)
                            .frame(width: 24)
                        Text(language.text("settings.clear_cache_btn"))
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(TotoroxTheme.textPrimary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12))
                            .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.6))
                    }
                    .padding(.vertical, 4)
                }

                Divider()

                Button {
                    showLogs = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "doc.text.magnifyingglass")
                            .foregroundStyle(TotoroxTheme.mintAccent)
                            .frame(width: 24)
                        Text(language.text("settings.view_logs_btn"))
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(TotoroxTheme.textPrimary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12))
                            .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.6))
                    }
                    .padding(.vertical, 4)
                }
            }
            .totoroxCard()

            // Tác giả & Bản quyền
            VStack(alignment: .leading, spacing: 12) {
                Text(language.text("settings.section_credits"))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(TotoroxTheme.textSecondary)

                TotoroxLinkRow(
                    urlString: "https://t.me/milototoro",
                    title: language.text("settings.author_telegram"),
                    subtitle: "Phạm Văn Học"
                )

                Divider()

                Text(language.text("settings.copyright_footer"))
                    .font(.system(size: 11))
                    .foregroundStyle(TotoroxTheme.textSecondary)
            }
            .totoroxCard()
        }
    }

    private var accountTabContent: some View {
        VStack(spacing: 16) {
            if !license.isDeviceVerified {
                DeviceVerificationCard(compact: false)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            licenseAndDeviceCard
        }
    }

    private var licenseAndDeviceCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text(language.text("account.section_title"))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(TotoroxTheme.textSecondary)

                Spacer()

                HStack(spacing: 5) {
                    Circle()
                        .fill(license.hasActivePackage ? TotoroxTheme.mintAccent : Color.orange)
                        .frame(width: 7, height: 7)
                    Text(license.hasActivePackage ? language.text("account.status_active_plan") : language.text("account.status_no_plan"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(license.hasActivePackage ? TotoroxTheme.mintAccent : Color.orange)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background((license.hasActivePackage ? TotoroxTheme.mintAccent : Color.orange).opacity(0.12))
                .clipShape(Capsule())
            }

            settingsRow(
                label: language.text("account.username_label"),
                value: license.username.isEmpty ? "—" : license.username,
                icon: "person.crop.circle.fill",
                isAccent: true
            )

            Divider()

            settingsRow(
                label: language.text("account.wallet_balance_label"),
                value: TotoroxCurrency.formatVND(license.balanceVnd),
                icon: "wallet.pass.fill",
                isAccent: true
            )

            if license.hasActivePackage {
                Divider()

                settingsRow(
                    label: language.text("settings.license_expires_label"),
                    value: license.formattedExpiry(language: language, short: false),
                    icon: "calendar.badge.clock"
                )

                Divider()

                settingsRow(
                    label: language.text("settings.license_remaining_label"),
                    value: license.formattedRemainingUses(language: language),
                    icon: "speedometer",
                    isAccent: true
                )

                if license.isUnlimited,
                   let dailyUsed = license.currentUser?.dailyUsed,
                   let dailyCap = license.currentUser?.dailyCap {
                    Divider()
                    settingsRow(
                        label: language.text("account.daily_usage_label"),
                        value: "\(dailyUsed) / \(dailyCap)",
                        icon: "shield.checkered"
                    )
                }
            }

            Divider()

            // Redeem Code Button
            Button {
                showRedeemSheet = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "ticket.fill")
                        .foregroundStyle(TotoroxTheme.mintAccent)
                        .frame(width: 24)
                    Text(license.hasActivePackage
                         ? language.text("account.redeem_more_button")
                         : language.text("account.redeem_button"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(TotoroxTheme.mintAccent)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12))
                        .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.6))
                }
                .padding(.vertical, 4)
            }

            if license.hasActivePackage {
                Divider()

                if license.isDeviceVerified {
                    // Device Real Hardware UDID
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 10) {
                            Image(systemName: "cpu")
                                .font(.system(size: 16))
                                .foregroundStyle(TotoroxTheme.mintAccent)
                                .frame(width: 24)

                            Text(language.text("activation.device_udid"))
                                .font(.system(size: 14))
                                .foregroundStyle(TotoroxTheme.textPrimary)

                            Spacer()

                            copyBadgeButton(
                                copied: didCopyUDID,
                                copiedLabel: language.text("activation.copied_udid")
                            ) {
                                copyToClipboard(license.deviceIdentifier)
                            }
                        }

                        Text(license.deviceIdentifier)
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundStyle(TotoroxTheme.textPrimary)
                            .padding(.leading, 34)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)

                        Text(language.text("settings.udid_verified_profile"))
                            .font(.system(size: 11))
                            .foregroundStyle(TotoroxTheme.mintAccent)
                            .padding(.leading, 34)
                    }
                    .padding(.vertical, 2)
                } else {
                    HStack(spacing: 10) {
                        Image(systemName: license.isServerUDIDVerifiedMissingLocalDevice ? "arrow.triangle.2.circlepath.circle.fill" : "exclamationmark.shield.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(Color.orange)
                            .frame(width: 24)
                        Text(language.text(license.isServerUDIDVerifiedMissingLocalDevice ? "udid.resync.not_verified_short" : "udid.verify.not_verified_short"))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color.orange)
                        Spacer()
                    }
                    .padding(.vertical, 2)
                }

                Divider()

                Button {
                    Task { await license.refresh() }
                } label: {
                    HStack(spacing: 12) {
                        if license.isRefreshing {
                            ProgressView()
                                .frame(width: 24)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .foregroundStyle(TotoroxTheme.mintAccent)
                                .frame(width: 24)
                        }
                        Text(language.text("settings.license_refresh_btn"))
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(TotoroxTheme.textPrimary)
                        Spacer()
                    }
                    .padding(.vertical, 4)
                }
                .disabled(license.isRefreshing)
            }

            Divider()

            // Change Password Button
            Button {
                showChangePasswordSheet = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "key.fill")
                        .foregroundStyle(TotoroxTheme.mintAccent)
                        .frame(width: 24)
                    Text(language.text("account.change_password_button"))
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12))
                        .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.6))
                }
                .padding(.vertical, 4)
            }

            Divider()

            // Logout row inside Account & Package card
            Button(role: .destructive) {
                showLogoutConfirm = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                        .foregroundStyle(Color.red)
                        .frame(width: 24)
                    Text(language.text("account.logout_button"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.red)
                    Spacer()
                }
                .padding(.vertical, 4)
            }
        }
        .totoroxCard()
    }

    private func copyBadgeButton(copied: Bool, copiedLabel: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: copied ? "checkmark.circle.fill" : "doc.on.doc")
                    .font(.system(size: 11, weight: .semibold))
                Text(copied ? copiedLabel : language.text("logs.copy"))
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(TotoroxTheme.mintAccent)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(TotoroxTheme.mintAccent.opacity(0.12))
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func copyToClipboard(_ value: String) {
        UIPasteboard.general.string = value
        withAnimation(.easeInOut(duration: 0.2)) {
            didCopyUDID = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            withAnimation(.easeInOut(duration: 0.2)) {
                didCopyUDID = false
            }
        }
    }

    private func settingsRow(label: String, value: String, icon: String, isAccent: Bool = false, isVertical: Bool = false) -> some View {
        Group {
            if isVertical {
                // Bố cục 2 tầng cho các dòng có chữ dài (Bundle ID, Hệ thống)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 10) {
                        Image(systemName: icon)
                            .font(.system(size: 16))
                            .foregroundStyle(isAccent ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary)
                            .frame(width: 24)

                        Text(label)
                            .font(.system(size: 14))
                            .foregroundStyle(TotoroxTheme.textPrimary)
                    }

                    Text(value)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(isAccent ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary)
                        .padding(.leading, 34) // Thụt lề thẳng hàng với chữ nhãn
                        .textSelection(.enabled) // Cho phép nhấn giữ sao chép mã nếu cần
                }
                .padding(.vertical, 2)
            } else {
                // Bố cục 1 tầng ngang như cũ cho các dòng ngắn
                HStack(spacing: 10) {
                    Image(systemName: icon)
                        .font(.system(size: 16))
                        .foregroundStyle(isAccent ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary)
                        .frame(width: 24)

                    Text(label)
                        .font(.system(size: 14))
                        .foregroundStyle(TotoroxTheme.textPrimary)

                    Spacer()

                    Text(value)
                        .font(.system(size: 13, weight: isAccent ? .bold : .regular, design: .monospaced))
                        .foregroundStyle(isAccent ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary)
                        .lineLimit(1)
                }
            }
        }
    }

    private func clearTemporaryCache() {
        Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let tempDir = fm.temporaryDirectory
            if let items = try? fm.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil) {
                for item in items {
                    try? fm.removeItem(at: item)
                }
            }
            ContainerMetadataCache.shared.clear()
            ModStoreCache.shared.clearAll()
            await MainActor.run {
                self.cacheClearedMessage = true
            }
        }
    }
}

struct ChangePasswordSheet: View {
    @ObservedObject private var license = LicenseManager.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var language

    @State private var oldPassword: String = ""
    @State private var newPassword: String = ""
    @State private var confirmPassword: String = ""
    @State private var showPasswords: Bool = false
    @State private var isSubmitting: Bool = false
    @State private var errorMessage: String? = nil
    @State private var successMessage: String? = nil

    var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Image(systemName: "key.fill")
                                .font(.system(size: 22))
                                .foregroundStyle(TotoroxTheme.mintAccent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(language.text("change_password.title"))
                                    .font(.system(size: 18, weight: .bold))
                                    .foregroundStyle(TotoroxTheme.textPrimary)
                                Text("@\(license.username)")
                                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(TotoroxTheme.mintAccent)
                            }
                        }

                        Text(language.text("change_password.subtitle"))
                            .font(.system(size: 13))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .totoroxCard()

                    VStack(alignment: .leading, spacing: 14) {
                        passwordField(
                            label: language.text("change_password.old_label"),
                            placeholder: language.text("change_password.old_placeholder"),
                            text: $oldPassword,
                            icon: "lock.fill",
                            showEyeToggle: true
                        )

                        passwordField(
                            label: language.text("change_password.new_label"),
                            placeholder: language.text("change_password.new_placeholder"),
                            text: $newPassword,
                            icon: "lock.rotation",
                            showEyeToggle: false
                        )

                        passwordField(
                            label: language.text("change_password.confirm_label"),
                            placeholder: language.text("change_password.confirm_placeholder"),
                            text: $confirmPassword,
                            icon: "checkmark.shield.fill",
                            showEyeToggle: false
                        )

                        if let errorMessage {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(Color.red)
                                Text(errorMessage)
                                    .font(.system(size: 13))
                                    .foregroundStyle(Color.red)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }

                        if let successMessage {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(TotoroxTheme.mintAccent)
                                Text(successMessage)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(TotoroxTheme.mintAccent)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }

                        TotoroxPrimaryButton(
                            title: language.text("change_password.submit_button"),
                            icon: "checkmark.circle.fill",
                            isLoading: isSubmitting,
                            isEnabled: !isSubmitting
                                && !oldPassword.isEmpty
                                && !newPassword.isEmpty
                                && !confirmPassword.isEmpty
                        ) {
                            submitChangePassword()
                        }
                    }
                    .totoroxCard()
                }
                .padding(18)
            }
            .scrollIndicators(.hidden)
            .background(TotoroxTheme.pageBackground.ignoresSafeArea())
            .navigationTitle(language.text("change_password.nav_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.text("common.close")) { dismiss() }
                }
            }
        }
    }

    private func passwordField(
        label: String,
        placeholder: String,
        text: Binding<String>,
        icon: String,
        showEyeToggle: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(TotoroxTheme.textSecondary)

            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 14))
                    .foregroundStyle(TotoroxTheme.mintAccent)

                Group {
                    if showPasswords {
                        TextField(
                            "",
                            text: text,
                            prompt: Text(placeholder).foregroundColor(TotoroxTheme.textSecondary)
                        )
                    } else {
                        SecureField(
                            "",
                            text: text,
                            prompt: Text(placeholder).foregroundColor(TotoroxTheme.textSecondary)
                        )
                    }
                }
                .font(.system(size: 15))
                .foregroundStyle(TotoroxTheme.textPrimary)
                .tint(TotoroxTheme.mintAccent)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

                if showEyeToggle {
                    Button {
                        showPasswords.toggle()
                    } label: {
                        Image(systemName: showPasswords ? "eye.slash.fill" : "eye.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .background(TotoroxTheme.searchBackground)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func submitChangePassword() {
        errorMessage = nil
        successMessage = nil

        guard newPassword.count >= 6 else {
            errorMessage = language.text("auth.error.password_short")
            return
        }
        guard newPassword != oldPassword else {
            errorMessage = language.text("change_password.error_same")
            return
        }
        guard newPassword == confirmPassword else {
            errorMessage = language.text("auth.error.password_mismatch")
            return
        }

        isSubmitting = true
        Task {
            let result = await license.changePassword(oldPassword: oldPassword, newPassword: newPassword)
            isSubmitting = false
            switch result {
            case .success(let resp):
                oldPassword = ""
                newPassword = ""
                confirmPassword = ""
                successMessage = resp.message ?? language.text("change_password.success")
            case .failure(let err):
                errorMessage = err.localizedDescription
            }
        }
    }
}

struct TotoroxLinkRow: View {
    var urlString: String
    var title: String
    var subtitle: String
    var icon: String? = nil // Thích thì truyền icon, không thì thôi
    
    var body: some View {
        if let validURL = URL(string: urlString) {
            Link(destination: validURL) {
                HStack(spacing: 12) {
                    if let iconName = icon {
                        Image(systemName: iconName)
                            .foregroundStyle(TotoroxTheme.mintAccent)
                            .frame(width: 20)
                    }
                    
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(TotoroxTheme.textPrimary)
                        Text(subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                    }
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 12))
                        .foregroundStyle(TotoroxTheme.mintAccent)
                }
            }
        }
    }
}

// MARK: - Live-Wallpaper Video Hero Banner (App vs Tài khoản)

private enum SettingsBannerVideoResolver {
    private static let supportedExtensions = ["mp4", "mov", "m4v"]
    private static let subdirectories: [String?] = [nil, "Resources", "Wallpapers"]

    static func url(for tab: SettingsTab) -> URL? {
        let name = tab.bundleVideoBaseName
        for subdir in subdirectories {
            for ext in supportedExtensions {
                if let url = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: subdir) {
                    return url
                }
            }
        }
        return nil
    }
}

private struct SettingsHeroLiveBanner: View {
    let selectedTab: SettingsTab
    let appShortVersion: String
    let appBuildVersion: String
    let username: String
    let hasActivePackage: Bool
    let language: AppLanguage

    var body: some View {
        let videoURL = SettingsBannerVideoResolver.url(for: selectedTab)

        Color.clear
            .frame(maxWidth: .infinity)
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .background {
                ZStack {
                    fallbackBackdrop(for: selectedTab)

                    if let videoURL {
                        LoopingBannerVideoView(url: videoURL)
                            .id(videoURL)
                            .transition(.opacity)
                            .allowsHitTesting(false)
                    }

                    // Lớp phủ tối nhẹ giữ chữ & badge sắc nét trên mọi video
                    LinearGradient(
                        colors: [
                            Color.black.opacity(0.16),
                            Color.black.opacity(0.32)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .allowsHitTesting(false)
                }
            }
            .overlay {
                VStack(spacing: 8) {
                    AppLogo(size: 66)
                        .overlay(
                            RoundedRectangle(cornerRadius: 66 * 0.22, style: .continuous)
                                .stroke(Color.white.opacity(0.45), lineWidth: 1.5)
                        )
                        .shadow(color: Color.black.opacity(0.30), radius: 10, x: 0, y: 5)

                    VStack(spacing: 5) {
                        Text("Totorox")
                            .font(.system(size: 23, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .shadow(color: Color.black.opacity(0.35), radius: 4, x: 0, y: 2)

                        bannerBadge
                    }
                }
                .padding(.vertical, 14)
                .padding(.horizontal, 18)
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.34),
                            selectedTab.accentColor.opacity(0.45),
                            Color.white.opacity(0.14)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.2
                )
        )
        .shadow(color: selectedTab.accentColor.opacity(0.26), radius: 14, x: 0, y: 6)
        .animation(.easeInOut(duration: 0.28), value: selectedTab)
    }

    private func fallbackBackdrop(for tab: SettingsTab) -> some View {
        LinearGradient(
            colors: tab == .app
                ? [
                    Color(red: 0.045, green: 0.185, blue: 0.175),
                    Color(red: 0.085, green: 0.365, blue: 0.320)
                ]
                : [
                    Color(red: 0.105, green: 0.075, blue: 0.260),
                    Color(red: 0.235, green: 0.135, blue: 0.490)
                ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private var bannerBadge: some View {
        if selectedTab == .app {
            HStack(spacing: 6) {
                Image(systemName: "app.badge.fill")
                    .font(.system(size: 11.5, weight: .bold))
                Text(language.text("settings.banner_app_badge", appShortVersion, appBuildVersion))
                    .font(.system(size: 12.5, weight: .semibold))
            }
            .foregroundStyle(.white.opacity(0.95))
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Color.white.opacity(0.18))
            .overlay(Capsule().stroke(Color.white.opacity(0.24), lineWidth: 0.8))
            .clipShape(Capsule())
        } else {
            let displayName = username.isEmpty ? "totorox" : username
            HStack(spacing: 6) {
                Circle()
                    .fill(hasActivePackage ? Color(red: 0.32, green: 0.94, blue: 0.68) : Color.orange)
                    .frame(width: 7, height: 7)
                Text("@\(displayName)")
                    .font(.system(size: 12.5, weight: .bold))
                Text("•")
                    .font(.system(size: 11, weight: .bold))
                    .opacity(0.75)
                Text(hasActivePackage ? language.text("account.status_active_plan") : language.text("account.status_no_plan"))
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(.white.opacity(0.96))
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Color.white.opacity(0.18))
            .overlay(Capsule().stroke(Color.white.opacity(0.24), lineWidth: 0.8))
            .clipShape(Capsule())
        }
    }
}

private final class BannerPlayerContainerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer {
        // swiftlint:disable:next force_cast
        layer as! AVPlayerLayer
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        playerLayer.videoGravity = .resizeAspectFill
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// Video lặp vô hạn không tiếng từ bundle, không có bất kỳ thao tác dừng/tua nào.
private struct LoopingBannerVideoView: UIViewRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> BannerPlayerContainerView {
        let view = BannerPlayerContainerView()
        context.coordinator.load(url: url, into: view)
        return view
    }

    func updateUIView(_ uiView: BannerPlayerContainerView, context: Context) {
        context.coordinator.load(url: url, into: uiView)
    }

    static func dismantleUIView(_ uiView: BannerPlayerContainerView, coordinator: Coordinator) {
        coordinator.tearDown(from: uiView)
    }

    final class Coordinator {
        private var currentURL: URL?
        private var player: AVQueuePlayer?
        private var looper: AVPlayerLooper?
        private var activeObserver: NSObjectProtocol?

        func load(url: URL, into view: BannerPlayerContainerView) {
            if currentURL == url, let player {
                view.playerLayer.player = player
                player.play()
                return
            }

            tearDown(from: view)
            currentURL = url

            try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])

            let item = AVPlayerItem(url: url)
            let queuePlayer = AVQueuePlayer()
            queuePlayer.isMuted = true
            queuePlayer.volume = 0
            queuePlayer.allowsExternalPlayback = false
            queuePlayer.preventsDisplaySleepDuringVideoPlayback = false
            queuePlayer.automaticallyWaitsToMinimizeStalling = false

            let playerLooper = AVPlayerLooper(player: queuePlayer, templateItem: item)

            view.playerLayer.player = queuePlayer
            self.player = queuePlayer
            self.looper = playerLooper

            activeObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak queuePlayer] _ in
                queuePlayer?.play()
            }

            queuePlayer.play()
        }

        func tearDown(from view: BannerPlayerContainerView) {
            if let observer = activeObserver {
                NotificationCenter.default.removeObserver(observer)
                activeObserver = nil
            }
            looper?.disableLooping()
            looper = nil
            player?.pause()
            player?.removeAllItems()
            player = nil
            view.playerLayer.player = nil
            currentURL = nil
        }

        deinit {
            if let observer = activeObserver {
                NotificationCenter.default.removeObserver(observer)
            }
            looper?.disableLooping()
            player?.pause()
            player?.removeAllItems()
        }
    }
}
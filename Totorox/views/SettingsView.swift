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
        case .app: return "square.grid.2x2.fill"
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

private enum SettingsPlanActionNotice: Identifiable {
    case udidRequired
    case walletLocked(String)
    case insufficientBalance(planName: String, requiredVnd: Int, shortfallVnd: Int)
    case purchaseFailed(String)

    var id: String {
        switch self {
        case .udidRequired: return "udid_required"
        case .walletLocked: return "wallet_locked"
        case .insufficientBalance: return "insufficient_balance"
        case .purchaseFailed(let msg): return "purchase_failed:\(msg)"
        }
    }
}

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var appState: AppState
    @ObservedObject private var license = LicenseManager.shared
    @ObservedObject private var bootstrap = BootstrapManager.shared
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showChangePasswordSheet = false
    @State private var showTelegramLinkSheet = false
    @State private var showLogoutConfirm = false
    @State private var pendingPlanPurchase: StorePlanOption? = nil
    @State private var isPurchasingPlan = false
    @State private var planActionNotice: SettingsPlanActionNotice? = nil
    @State private var purchaseSuccessMessage: String? = nil

    private var appShortVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "3.1"
    }

    private var appBundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? "com.vannhoc.totorox"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    // Live-Wallpaper Hero Banner thuần (16:9, tự đổi theo tab App / Tài khoản)
                    SettingsHeroLiveBanner(selectedTab: selectedTab)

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
                .padding(14)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: selectedTab)
                .animation(.easeInOut(duration: 0.25), value: license.hasActivePackage)
                .animation(.easeInOut(duration: 0.25), value: license.isDeviceVerified)
            }
            .scrollDismissesKeyboard(.interactively)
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
                    .totoroxSheetChrome()
            }
            .sheet(isPresented: $showRedeemSheet) {
                RedeemCodeSheet()
                    .scrollDismissesKeyboard(.interactively)
                    .preferredColorScheme(themeManager.mode.colorScheme)
                    .totoroxSheetChrome()
            }
            .sheet(isPresented: $showChangePasswordSheet) {
                ChangePasswordSheet()
                    .preferredColorScheme(themeManager.mode.colorScheme)
                    .totoroxSheetChrome()
            }
            .sheet(isPresented: $showTelegramLinkSheet) {
                TelegramLinkSheet()
                    .preferredColorScheme(themeManager.mode.colorScheme)
                    .totoroxSheetChrome()
            }
            .totoroxCenteredOverlay(
                isPresented: showClearCacheAlert,
                maxWidth: 360,
                onDismiss: { showClearCacheAlert = false }
            ) {
                TotoroxDialogCard(
                    icon: "trash.fill",
                    tone: .destructive,
                    title: language.text("settings.clear_cache_confirm_title"),
                    message: language.text("settings.clear_cache_confirm_msg"),
                    primaryAction: TotoroxDialogAction(
                        title: language.text("common.delete"),
                        isDestructive: true
                    ) {
                        showClearCacheAlert = false
                        clearTemporaryCache()
                    },
                    secondaryAction: TotoroxDialogAction(title: language.text("common.cancel")) {
                        showClearCacheAlert = false
                    },
                    onDismiss: { showClearCacheAlert = false }
                )
            }
            .totoroxCenteredOverlay(
                isPresented: cacheClearedMessage,
                maxWidth: 360,
                onDismiss: { cacheClearedMessage = false }
            ) {
                TotoroxDialogCard(
                    icon: "checkmark.circle.fill",
                    tone: .mint,
                    title: language.text("settings.clear_cache_success"),
                    primaryAction: TotoroxDialogAction(title: language.text("common.ok")) {
                        cacheClearedMessage = false
                    },
                    onDismiss: { cacheClearedMessage = false }
                )
            }
            .totoroxLogoutConfirmDialog(isPresented: $showLogoutConfirm, language: language) {
                dismiss()
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 180_000_000)
                    await license.logout()
                }
            }
            .totoroxCenteredOverlay(
                isPresented: pendingPlanPurchase != nil,
                maxWidth: 360,
                onDismiss: {
                    if !isPurchasingPlan {
                        pendingPlanPurchase = nil
                    }
                }
            ) {
                if let plan = pendingPlanPurchase {
                    let confirmBase = language.text(
                        "account.confirm_plan_msg_fmt",
                        localizedPlanName(plan),
                        plan.days,
                        TotoroxCurrency.formatVND(plan.amountVnd),
                        TotoroxCurrency.formatVND(license.realBalanceVnd)
                    )
                    let confirmBonus = plan.resolvedBonusVnd > 0
                        ? "\n" + language.text("account.plan_bonus_line_fmt", TotoroxCurrency.formatVND(plan.resolvedBonusVnd))
                        : ""
                    TotoroxDialogCard(
                        icon: "bag.fill",
                        tone: .mint,
                        title: license.hasActivePackage
                            ? language.text("account.confirm_renew_plan_title")
                            : language.text("account.confirm_buy_plan_title"),
                        message: confirmBase + confirmBonus,
                        primaryAction: TotoroxDialogAction(
                            title: language.text("common.confirm")
                        ) {
                            pendingPlanPurchase = nil
                            Task { await executePlanPurchase(plan) }
                        },
                        secondaryAction: TotoroxDialogAction(
                            title: language.text("common.cancel")
                        ) {
                            pendingPlanPurchase = nil
                        },
                        onDismiss: { pendingPlanPurchase = nil }
                    )
                }
            }
            .totoroxCenteredOverlay(
                isPresented: planActionNotice != nil,
                maxWidth: 360,
                onDismiss: { planActionNotice = nil }
            ) {
                if let notice = planActionNotice {
                    planNoticeDialog(for: notice)
                }
            }
            .totoroxCenteredOverlay(
                isPresented: purchaseSuccessMessage != nil,
                maxWidth: 360,
                onDismiss: { purchaseSuccessMessage = nil }
            ) {
                if let message = purchaseSuccessMessage {
                    TotoroxDialogCard(
                        icon: "checkmark.circle.fill",
                        tone: .mint,
                        title: language.text("account.plan_purchase_success_title"),
                        message: message,
                        primaryAction: TotoroxDialogAction(title: language.text("common.ok")) {
                            purchaseSuccessMessage = nil
                        },
                        onDismiss: { purchaseSuccessMessage = nil }
                    )
                }
            }
            .totoroxUDIDAlert(settingsUDIDAlertBinding)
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
                    withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.84)) {
                        selectedTab = tab
                    }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: tab.iconName)
                            .font(.system(size: 14, weight: .semibold))
                        Text(tab.title(for: language))
                            .font(.system(size: 14, weight: .bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.78)

                        if tab == .account && !license.isDeviceVerified {
                            Circle()
                                .fill(isSelected ? Color.white : Color.orange)
                                .frame(width: 6, height: 6)
                        }
                    }
                    .foregroundStyle(isSelected ? .white : TotoroxTheme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(tab.accentColor)
                                .shadow(color: tab.accentColor.opacity(0.28), radius: 5, x: 0, y: 2)
                                .matchedGeometryEffect(id: "settingsTabPill", in: tabSwitchNamespace)
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(TotoroxPressScaleStyle())
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(4)
        .background(TotoroxTheme.cardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(TotoroxTheme.cardBorderColor, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: TotoroxTheme.shadowColor, radius: 6, x: 0, y: 2)
    }

    private var appTabContent: some View {
        VStack(spacing: 14) {
            // Thông số ứng dụng (Phiên bản, Bundle ID, Hệ điều hành, Thiết bị...)
            VStack(alignment: .leading, spacing: 12) {
                Text(language.text("settings.section_project"))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(TotoroxTheme.textSecondary)

                settingsRow(
                    label: language.text("settings.app_name_label"),
                    value: "Totorox",
                    icon: "app.fill"
                )
                Divider()
                settingsRow(
                    label: language.text("settings.app_version_label"),
                    value: appShortVersion,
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

            // Ngôn ngữ (đã bỏ chuyển đổi theme vì đã có nút ngay trên header)
            VStack(alignment: .leading, spacing: 12) {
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
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(TotoroxPressScaleStyle())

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
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(TotoroxPressScaleStyle())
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

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: "wallet.pass.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(TotoroxTheme.mintAccent)
                        .frame(width: 24)

                    Text(language.text("account.real_wallet_balance_label"))
                        .font(.system(size: 14))
                        .foregroundStyle(TotoroxTheme.textPrimary)

                    Spacer(minLength: 8)

                    Text(TotoroxCurrency.formatVND(license.realBalanceVnd))
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundStyle(TotoroxTheme.mintAccent)

                    if let storeURL = URL(string: "https://totorox.io.vn") {
                        Button {
                            openURL(storeURL)
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "plus.circle.fill")
                                    .font(.system(size: 11, weight: .semibold))
                                Text(language.text("account.wallet_topup_short"))
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .foregroundStyle(TotoroxTheme.mintAccent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(TotoroxTheme.mintAccent.opacity(0.12))
                            .clipShape(Capsule())
                        }
                        .buttonStyle(TotoroxPressScaleStyle())
                    }
                }

                if license.bonusBalanceVnd > 0 {
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: "gift.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(Color.orange)
                            .frame(width: 24)

                        Text(language.text("account.promo_balance_label"))
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)

                        Spacer(minLength: 8)

                        Text(TotoroxCurrency.formatVND(license.bonusBalanceVnd))
                            .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(Color.orange)
                    }
                }
            }

            Divider()

            accountActivationBox

            Divider()

            if license.isDeviceVerified {
                // Device Real Hardware UDID (2 dòng + Sao chép)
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
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(TotoroxPressScaleStyle())
            .disabled(license.isRefreshing)

            Divider()

            if let user = license.currentUser, user.isWalletProtectedLocked {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(Color.orange)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(language.text("account.wallet_lock_title"))
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color.orange)
                        Text(language.text("account.wallet_lock_desc_fmt", Self.formatSecurityTimestamp(user.walletLockedDate)))
                            .font(.system(size: 12))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            // Telegram Recovery Link Button
            Button {
                showTelegramLinkSheet = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "paperplane.circle.fill")
                        .foregroundStyle(TotoroxTheme.mintAccent)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(language.text("account.telegram_button"))
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(TotoroxTheme.textPrimary)
                        Text(telegramStatusText)
                            .font(.system(size: 12))
                            .foregroundStyle(license.currentUser?.isTelegramLinked == true ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12))
                        .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.6))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(TotoroxPressScaleStyle())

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
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(TotoroxPressScaleStyle())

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
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(TotoroxPressScaleStyle())
        }
        .totoroxCard()
    }

    private var primaryPlanOption: StorePlanOption {
        license.storePlans.first
            ?? bootstrap.storePlans.first
            ?? StorePlanOption.fallbackDefault
    }

    private func localizedPlanName(_ plan: StorePlanOption) -> String {
        if plan.id == "plan_30d" {
            return language.text("account.plan_30d_name_fmt", plan.days)
        }
        return plan.name
    }

    private var accountActivationBox: some View {
        let isActive = license.hasActivePackage
        let statusColor: Color = isActive ? TotoroxTheme.mintAccent : Color.orange
        let plan = primaryPlanOption
        let planTitle = localizedPlanName(plan)

        return VStack(alignment: .leading, spacing: 12) {
            // Trạng thái tài khoản (Chưa kích hoạt / Đã kích hoạt)
            HStack(spacing: 10) {
                Image(systemName: isActive ? "checkmark.seal.fill" : "exclamationmark.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(statusColor)
                    .frame(width: 24)

                Text(language.text("account.activation_status_label"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(TotoroxTheme.textPrimary)

                Spacer(minLength: 6)

                HStack(spacing: 5) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 6.5, height: 6.5)
                    Text(language.text(isActive ? "account.status_active_plan" : "account.status_no_plan"))
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(statusColor)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(statusColor.opacity(0.14))
                .clipShape(Capsule())
            }

            if isActive {
                Divider()
                    .opacity(0.6)

                settingsRow(
                    label: language.text("settings.license_expires_label"),
                    value: license.formattedExpiry(language: language, short: false),
                    icon: "calendar.badge.clock",
                    isVertical: true
                )

                settingsRow(
                    label: language.text("settings.license_remaining_label"),
                    value: license.formattedRemainingUses(language: language),
                    icon: "speedometer",
                    isAccent: true
                )

                if license.isUnlimited,
                   let dailyUsed = license.currentUser?.dailyUsed,
                   let dailyCap = license.currentUser?.dailyCap {
                    settingsRow(
                        label: language.text("account.daily_usage_label"),
                        value: "\(dailyUsed) / \(dailyCap)",
                        icon: "shield.checkered"
                    )
                }
            } else {
                Text(language.text("account.activation_inactive_hint"))
                    .font(.system(size: 12.5))
                    .foregroundStyle(TotoroxTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Hai thao tác gộp trực quan: Mua / Gia hạn bằng ví + Nhập mã kích hoạt
            VStack(spacing: 8) {
                Button {
                    triggerPlanPurchaseFlow(plan: plan)
                } label: {
                    HStack(spacing: 10) {
                        if isPurchasingPlan {
                            ProgressView()
                                .tint(.white)
                                .frame(width: 20)
                        } else {
                            Image(systemName: "bag.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .frame(width: 20)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(
                                isActive
                                ? language.text("account.renew_plan_wallet_fmt", planTitle)
                                : language.text("account.buy_plan_wallet_fmt", planTitle)
                            )
                            .font(.system(size: 13.5, weight: .bold))
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                            .fixedSize(horizontal: false, vertical: true)

                            if plan.resolvedBonusVnd > 0 {
                                Text(language.text("account.plan_bonus_short_fmt", TotoroxCurrency.formatVND(plan.resolvedBonusVnd)))
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Color.white.opacity(0.92))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                        }

                        Spacer(minLength: 6)

                        Text(TotoroxCurrency.formatVND(plan.amountVnd))
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.22))
                            .clipShape(Capsule())
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity)
                    .background(TotoroxTheme.mintAccent)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(TotoroxPressScaleStyle(scale: 0.985))
                .disabled(isPurchasingPlan)

                Button {
                    showRedeemSheet = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "ticket.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(TotoroxTheme.mintAccent)
                            .frame(width: 20)

                        Text(isActive
                             ? language.text("account.redeem_more_button")
                             : language.text("account.redeem_button"))
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(TotoroxTheme.mintAccent)

                        Spacer()

                        Image(systemName: "chevron.right")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(TotoroxTheme.mintAccent.opacity(0.7))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity)
                    .background(TotoroxTheme.mintAccent.opacity(0.10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(TotoroxTheme.mintAccent.opacity(0.28), lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(TotoroxPressScaleStyle(scale: 0.985))
            }
        }
        .padding(12)
        .background(statusColor.opacity(0.06))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(statusColor.opacity(0.20), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func triggerPlanPurchaseFlow(plan: StorePlanOption) {
        if !license.isDeviceVerified {
            planActionNotice = .udidRequired
            return
        }
        if let user = license.currentUser, user.isWalletProtectedLocked {
            planActionNotice = .walletLocked(Self.formatSecurityTimestamp(user.walletLockedDate))
            return
        }
        if license.realBalanceVnd < plan.amountVnd {
            planActionNotice = .insufficientBalance(
                planName: localizedPlanName(plan),
                requiredVnd: plan.amountVnd,
                shortfallVnd: plan.amountVnd - license.realBalanceVnd
            )
            return
        }
        pendingPlanPurchase = plan
    }

    private func executePlanPurchase(_ plan: StorePlanOption) async {
        guard !isPurchasingPlan else { return }
        isPurchasingPlan = true
        defer { isPurchasingPlan = false }

        switch await license.purchasePlan(packageId: plan.id) {
        case .success(let resp):
            let baseSuccess = language.text(
                "account.plan_purchase_success_fmt",
                localizedPlanName(plan),
                resp.daysAdded,
                TotoroxCurrency.formatVND(resp.paidVnd)
            )
            let bonusGot = resp.bonusVnd ?? plan.resolvedBonusVnd
            if bonusGot > 0 {
                purchaseSuccessMessage = baseSuccess + "\n" + language.text(
                    "account.plan_bonus_line_fmt",
                    TotoroxCurrency.formatVND(bonusGot)
                )
            } else {
                purchaseSuccessMessage = baseSuccess
            }
        case .failure(let err):
            planActionNotice = .purchaseFailed(err.localizedDescription)
        }
    }

    @ViewBuilder
    private func planNoticeDialog(for notice: SettingsPlanActionNotice) -> some View {
        switch notice {
        case .udidRequired:
            TotoroxDialogCard(
                icon: "exclamationmark.shield.fill",
                tone: .warning,
                title: language.text("account.plan_udid_required_title"),
                message: language.text("account.plan_udid_required_msg"),
                primaryAction: TotoroxDialogAction(title: language.text("common.ok")) {
                    planActionNotice = nil
                },
                onDismiss: { planActionNotice = nil }
            )
        case .walletLocked(let until):
            TotoroxDialogCard(
                icon: "lock.shield.fill",
                tone: .warning,
                title: language.text("account.wallet_lock_title"),
                message: language.text("account.wallet_lock_desc_fmt", until),
                primaryAction: TotoroxDialogAction(title: language.text("common.ok")) {
                    planActionNotice = nil
                },
                onDismiss: { planActionNotice = nil }
            )
        case .insufficientBalance(let planName, let requiredVnd, let shortfallVnd):
            let baseInsuffMsg = language.text(
                "account.insufficient_balance_msg_fmt",
                planName,
                TotoroxCurrency.formatVND(requiredVnd),
                TotoroxCurrency.formatVND(license.realBalanceVnd),
                TotoroxCurrency.formatVND(shortfallVnd)
            )
            let promoInsuffNote = license.bonusBalanceVnd > 0
                ? "\n\n" + language.text("account.promo_balance_inline_fmt", TotoroxCurrency.formatVND(license.bonusBalanceVnd))
                : ""
            TotoroxDialogCard(
                icon: "wallet.pass.fill",
                tone: .warning,
                title: language.text("account.insufficient_balance_title"),
                message: baseInsuffMsg + promoInsuffNote,
                primaryAction: TotoroxDialogAction(title: language.text("account.topup_web_button")) {
                    planActionNotice = nil
                    if let url = URL(string: "https://totorox.io.vn") {
                        openURL(url)
                    }
                },
                secondaryAction: TotoroxDialogAction(title: language.text("common.close")) {
                    planActionNotice = nil
                },
                onDismiss: { planActionNotice = nil }
            )
        case .purchaseFailed(let errMsg):
            TotoroxDialogCard(
                icon: "xmark.octagon.fill",
                tone: .destructive,
                title: language.text("account.plan_purchase_failed_title"),
                message: errMsg,
                primaryAction: TotoroxDialogAction(title: language.text("common.ok")) {
                    planActionNotice = nil
                },
                onDismiss: { planActionNotice = nil }
            )
        }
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
        .buttonStyle(TotoroxPressScaleStyle(scale: 0.985))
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
                        .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(isAccent ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary)
                        .padding(.leading, 34) // Thụt lề thẳng hàng với chữ nhãn
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled) // Cho phép nhấn giữ sao chép mã nếu cần
                }
                .padding(.vertical, 2)
            } else {
                // Bố cục 1 tầng ngang, không cắt chữ bằng ...
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: icon)
                        .font(.system(size: 16))
                        .foregroundStyle(isAccent ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary)
                        .frame(width: 24)

                    Text(label)
                        .font(.system(size: 14))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 8)

                    Text(value)
                        .font(.system(size: 13, weight: isAccent ? .bold : .regular, design: .monospaced))
                        .foregroundStyle(isAccent ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary)
                        .multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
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
            .scrollDismissesKeyboard(.interactively)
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
                    .buttonStyle(TotoroxPressScaleStyle())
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

    var body: some View {
        let videoURL = SettingsBannerVideoResolver.url(for: selectedTab)

        Color.clear
            .frame(maxWidth: .infinity)
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .overlay {
                ZStack {
                    fallbackBackdrop(for: selectedTab)

                    if let videoURL {
                        LoopingBannerVideoView(url: videoURL)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .allowsHitTesting(false)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.32),
                                selectedTab.accentColor.opacity(0.45),
                                Color.white.opacity(0.14)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.1
                    )
            )
            .shadow(color: selectedTab.accentColor.opacity(0.24), radius: 12, x: 0, y: 5)
            .animation(.easeInOut(duration: 0.25), value: selectedTab)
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

    override func layoutSubviews() {
        super.layoutSubviews()
        playerLayer.frame = bounds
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
        private var resignObserver: NSObjectProtocol?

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

            resignObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.willResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak queuePlayer] _ in
                queuePlayer?.pause()
            }

            queuePlayer.play()
        }

        func tearDown(from view: BannerPlayerContainerView) {
            if let observer = activeObserver {
                NotificationCenter.default.removeObserver(observer)
                activeObserver = nil
            }
            if let observer = resignObserver {
                NotificationCenter.default.removeObserver(observer)
                resignObserver = nil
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
            if let observer = resignObserver {
                NotificationCenter.default.removeObserver(observer)
            }
            looper?.disableLooping()
            player?.pause()
            player?.removeAllItems()
        }
    }
}

private extension SettingsView {
    var telegramStatusText: String {
        guard let user = license.currentUser, user.isTelegramLinked else {
            return language.text("account.telegram_unlinked")
        }
        if let tgUser = user.telegramUsername, !tgUser.isEmpty {
            return "@\(tgUser)"
        }
        return language.text("account.telegram_linked")
    }

    static func formatSecurityTimestamp(_ date: Date?) -> String {
        guard let date else { return "—" }
        let df = DateFormatter()
        df.locale = Locale(identifier: "vi_VN")
        df.timeZone = TimeZone(identifier: "Asia/Ho_Chi_Minh")
        df.dateFormat = "HH:mm dd/MM/yyyy"
        return df.string(from: date)
    }
}

struct TelegramLinkSheet: View {
    @ObservedObject private var license = LicenseManager.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.appLanguage) private var language

    @State private var passwordInput: String = ""
    @State private var showPassword: Bool = false
    @State private var isSubmitting: Bool = false
    @State private var generatedURL: URL? = nil
    @State private var errorMessage: String? = nil
    @State private var successMessage: String? = nil

    private var isLinked: Bool {
        license.currentUser?.isTelegramLinked ?? false
    }

    private var isWalletLocked: Bool {
        license.currentUser?.isWalletProtectedLocked ?? false
    }

    var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Image(systemName: "paperplane.circle.fill")
                                .font(.system(size: 24))
                                .foregroundStyle(TotoroxTheme.mintAccent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(isLinked ? language.text("telegram.sheet_unlink_title") : language.text("telegram.sheet_link_title"))
                                    .font(.system(size: 18, weight: .bold))
                                    .foregroundStyle(TotoroxTheme.textPrimary)
                                Text("@\(license.username)")
                                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(TotoroxTheme.mintAccent)
                            }
                        }

                        Text(isLinked ? language.text("telegram.sheet_unlink_desc") : language.text("telegram.sheet_link_desc"))
                            .font(.system(size: 13))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .totoroxCard()

                    if isWalletLocked {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "lock.shield.fill")
                                .foregroundStyle(Color.orange)
                            Text(language.text("account.wallet_lock_title"))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color.orange)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    if let url = generatedURL {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(language.text("telegram.link_ready_note"))
                                .font(.system(size: 13))
                                .foregroundStyle(TotoroxTheme.mintAccent)
                                .fixedSize(horizontal: false, vertical: true)

                            TotoroxPrimaryButton(
                                title: language.text("telegram.open_bot_button"),
                                icon: "arrow.up.right.square.fill",
                                isLoading: false,
                                isEnabled: true
                            ) {
                                openURL(url)
                            }

                            Button {
                                Task {
                                    await license.refresh()
                                    if license.currentUser?.isTelegramLinked == true {
                                        dismiss()
                                    }
                                }
                            } label: {
                                Text(language.text("telegram.check_linked_button"))
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(TotoroxTheme.mintAccent)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                            }
                            .buttonStyle(TotoroxPressScaleStyle())
                        }
                        .totoroxCard()
                    } else {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 10) {
                                Image(systemName: "lock.fill")
                                    .foregroundStyle(TotoroxTheme.textSecondary)
                                Group {
                                    if showPassword {
                                        TextField(language.text("telegram.password_placeholder"), text: $passwordInput)
                                            .textInputAutocapitalization(.never)
                                            .autocorrectionDisabled()
                                    } else {
                                        SecureField(language.text("telegram.password_placeholder"), text: $passwordInput)
                                    }
                                }
                                .font(.system(size: 15))
                                Button {
                                    showPassword.toggle()
                                } label: {
                                    Image(systemName: showPassword ? "eye.slash" : "eye")
                                        .foregroundStyle(TotoroxTheme.textSecondary)
                                }
                                .buttonStyle(TotoroxPressScaleStyle())
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 11)
                            .background(Color.primary.opacity(0.05))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                            if let errorMessage {
                                Text(errorMessage)
                                    .font(.system(size: 13))
                                    .foregroundStyle(Color.red)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if let successMessage {
                                Text(successMessage)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(TotoroxTheme.mintAccent)
                            }

                            TotoroxPrimaryButton(
                                title: isLinked ? language.text("telegram.confirm_unlink_button") : language.text("telegram.create_link_button"),
                                icon: isLinked ? "link.badge.minus" : "paperplane.fill",
                                isLoading: isSubmitting,
                                isEnabled: !isSubmitting && !passwordInput.isEmpty && !isWalletLocked
                            ) {
                                submit()
                            }
                        }
                        .totoroxCard()
                    }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(TotoroxTheme.pageBackground.ignoresSafeArea())
            .navigationTitle(isLinked ? language.text("telegram.sheet_unlink_title") : language.text("telegram.sheet_link_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.text("common.close")) { dismiss() }
                }
            }
        }
    }

    private func submit() {
        errorMessage = nil
        successMessage = nil
        isSubmitting = true
        Task {
            if isLinked {
                let res = await license.unlinkTelegram(password: passwordInput)
                isSubmitting = false
                switch res {
                case .success(let resp):
                    passwordInput = ""
                    successMessage = resp.message ?? language.text("telegram.unlinked_success")
                case .failure(let err):
                    errorMessage = err.localizedDescription
                }
            } else {
                let res = await license.createTelegramLink(password: passwordInput)
                isSubmitting = false
                switch res {
                case .success(let resp):
                    passwordInput = ""
                    if let url = URL(string: resp.deepUrl) {
                        generatedURL = url
                    } else {
                        errorMessage = language.text("api.error.invalid_response")
                    }
                case .failure(let err):
                    errorMessage = err.localizedDescription
                }
            }
        }
    }
}
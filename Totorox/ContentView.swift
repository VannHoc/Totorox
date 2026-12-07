import SwiftUI
import UIKit

struct ContentView: View {
    @ObservedObject private var navCoordinator = AppNavigationCoordinator.shared
    @ObservedObject private var license = LicenseManager.shared
    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var totoCoordinator = TotoInstallCoordinator.shared
    @ObservedObject private var gateManager = CatalogLinkGateManager.shared
    @State private var showSettings: Bool = false
    @State private var showCommunity: Bool = false
    @State private var showLogs: Bool = false
    @State private var showRedeemSheet: Bool = false
    @State private var showLogoutConfirm: Bool = false
    @State private var showDeviceVerifySheet: Bool = false
    @Environment(\.appLanguage) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if license.status.isAuthenticated {
                mainAppBody
            } else {
                activationBody
            }
        }
        .background(TotoroxTheme.pageBackground)
        .preferredColorScheme(themeManager.mode.colorScheme)
    }

    /// Chưa đăng nhập tài khoản thì chỉ hiện màn hình Đăng nhập / Đăng ký.
    private var activationBody: some View {
        ActivationView()
    }

    private var activeFullScreenPalette: CatalogScreenPalette? {
        if navCoordinator.selectedTab == .merge {
            return .blazingGold
        }
        if navCoordinator.selectedTab == .catalog {
            switch navCoordinator.catalogRoute {
            case .aovModSkin:
                return .crimsonRed
            case .aovMerge:
                return .blazingGold
            case .subFeature(let game, let feature) where game == .aov && feature == .hokSkin:
                return .royalViolet
            default:
                return nil
            }
        }
        return nil
    }

    private var effectiveTab: TotoroxTab {
        switch navCoordinator.selectedTab {
        case .overwrite, .mods:
            return .overwrite
        case .folders:
            return .folders
        case .patch:
            return .patch
        case .catalog, .merge:
            return .catalog
        }
    }

    private var mainAppBody: some View {
        let vibrantPalette = activeFullScreenPalette
        let isVibrant = (vibrantPalette != nil)

        return ZStack {
            if let vibrantPalette {
                CatalogAmbientBackground(palette: vibrantPalette)
                    .transition(.opacity)
            } else {
                TotoroxTheme.pageBackground
                    .ignoresSafeArea(.all)
            }

            VStack(spacing: 0) {
                TotoroxTopHeader(
                    isOnVibrantBackground: isVibrant,
                    showsSettingsBadge: !license.isDeviceVerified,
                    onCommunityTapped: { showCommunity = true },
                    onToggleTheme: { themeManager.toggle() },
                    onSettingsTapped: { showSettings = true }
                )

            if !license.hasActivePackage {
                AccountStatusBar(
                    onRedeemTapped: { showRedeemSheet = true },
                    onLogoutTapped: { showLogoutConfirm = true }
                )
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            if !license.isDeviceVerified {
                DeviceVerificationCompactStrip {
                    showDeviceVerifySheet = true
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay {
                    ZStack {
                        tabSlot(.overwrite) {
                            OverwriteFileView()
                        }
                        tabSlot(.folders) {
                            FolderExplorerView()
                        }
                        tabSlot(.patch) {
                            PatchConverterView()
                        }
                        tabSlot(.catalog) {
                            CatalogView()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .clipped()

            TotoroxTabBar(selectedTab: $navCoordinator.selectedTab)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: vibrantPalette)
        .animation(.easeInOut(duration: 0.25), value: license.hasActivePackage)
        .animation(.easeInOut(duration: 0.25), value: license.isDeviceVerified)
        .onChange(of: license.isDeviceVerified) { verified in
            if verified {
                showDeviceVerifySheet = false
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .preferredColorScheme(themeManager.mode.colorScheme)
        }
        .fullScreenCover(isPresented: $showCommunity) {
            CommunityView()
                .preferredColorScheme(themeManager.mode.colorScheme)
        }
        .sheet(isPresented: $showLogs) {
            LogView()
                .preferredColorScheme(themeManager.mode.colorScheme)
        }
        .sheet(isPresented: $showRedeemSheet) {
            RedeemCodeSheet()
                .preferredColorScheme(themeManager.mode.colorScheme)
        }
        .totoroxCenteredOverlay(
            isPresented: showDeviceVerifySheet,
            onDismiss: { showDeviceVerifySheet = false }
        ) {
            DeviceVerificationCard(compact: false, onDismiss: {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                    showDeviceVerifySheet = false
                }
            })
        }
        .totoroxCenteredOverlay(
            isPresented: gateManager.activePrompt != nil,
            onDismiss: { gateManager.cancelActiveGate() }
        ) {
            if let prompt = gateManager.activePrompt {
                CatalogLinkGateSheetView(prompt: prompt)
            }
        }
        .onChange(of: gateManager.activePrompt == nil) { isDismissed in
            if isDismissed {
                gateManager.gateSheetDidDismiss()
            }
        }
        .alert(language.text("account.logout_confirm_title"), isPresented: $showLogoutConfirm) {
            Button(language.text("account.logout_button"), role: .destructive) {
                Task { await license.logout() }
            }
            Button(language.text("common.cancel"), role: .cancel) {}
        } message: {
            Text(language.text("account.logout_confirm_msg"))
        }
        .alert(item: rootUDIDAlertBinding) { alertItem in
            Alert(
                title: Text(alertItem.title),
                message: Text(alertItem.message),
                dismissButton: .default(Text(language.text("common.ok")))
            )
        }
        .alert(
            language.text("toto.recover.rolled_back_title"),
            isPresented: Binding(
                get: { totoCoordinator.startupRollbackNotice != nil },
                set: { if !$0 { totoCoordinator.startupRollbackNotice = nil } }
            )
        ) {
            Button(language.text("common.ok"), role: .cancel) {
                totoCoordinator.startupRollbackNotice = nil
            }
        } message: {
            Text(totoCoordinator.startupRollbackNotice ?? "")
        }
        .onAppear {
            Self.purgeLegacyCustomWallpaperIfNeeded()
            AppContainerScanner.shared.prewarmOnLaunch()
        }
    }

    private static func purgeLegacyCustomWallpaperIfNeeded() {
        let fm = FileManager.default
        if let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let legacyDir = base.appendingPathComponent("TotoroxWallpaper", isDirectory: true)
            if fm.fileExists(atPath: legacyDir.path) {
                try? fm.removeItem(at: legacyDir)
            }
        }
    }

    @ViewBuilder
    private func tabSlot<Content: View>(_ tab: TotoroxTab, @ViewBuilder content: () -> Content) -> some View {
        let isActive = (effectiveTab == tab)
        content()
            .opacity(isActive ? 1 : 0)
            .allowsHitTesting(isActive)
            .accessibilityHidden(!isActive)
            .zIndex(isActive ? 1 : 0)
    }

    private var rootUDIDAlertBinding: Binding<LicenseManager.UDIDVerificationAlert?> {
        Binding(
            get: { (!showSettings && !showRedeemSheet && !showDeviceVerifySheet) ? license.udidVerificationAlert : nil },
            set: { newValue in
                if newValue == nil {
                    license.udidVerificationAlert = nil
                }
            }
        )
    }
}

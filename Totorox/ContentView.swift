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
    @ObservedObject private var notificationManager = InAppNotificationManager.shared
    @State private var showNotifications: Bool = false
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
                CatalogAmbientBackground(
                    palette: vibrantPalette,
                    showSparks: vibrantPalette != .crimsonRed
                )
                    .transition(.opacity)
            } else {
                TotoroxTheme.pageBackground
                    .ignoresSafeArea(.all)
            }

            GeometryReader { screenProxy in
                VStack(spacing: 0) {
                    TotoroxTopHeader(
                        isOnVibrantBackground: isVibrant,
                        showsSettingsBadge: !license.isDeviceVerified,
                        unreadNotificationsCount: notificationManager.unreadCount,
                        onCommunityTapped: { showCommunity = true },
                        onNotificationsTapped: { showNotifications = true },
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
                .frame(
                    width: screenProxy.size.width > 0 ? screenProxy.size.width : nil,
                    height: screenProxy.size.height > 0 ? screenProxy.size.height : nil
                )
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)
        }
        .effectsVisible(
            !showCommunity
                && !navCoordinator.isModStoreModalPresented
                && !showSettings
                && !showNotifications
                && !showLogs
                && !showRedeemSheet
        )
        .animation(.easeInOut(duration: 0.25), value: vibrantPalette)
        .animation(.easeInOut(duration: 0.25), value: license.hasActivePackage)
        .animation(.easeInOut(duration: 0.25), value: license.isDeviceVerified)
        .onChange(of: license.isDeviceVerified) { verified in
            if verified {
                showDeviceVerifySheet = false
            }
        }
        .onChange(of: license.status.isAuthenticated) { authed in
            if authed {
                Task { await InAppNotificationManager.shared.refreshIfAuthenticated() }
            } else {
                InAppNotificationManager.shared.reset()
            }
        }
        .onReceive(AppNavigationCoordinator.shared.$selectedTab.dropFirst()) { tab in
            switch tab {
            case .overwrite:
                AppPopupManager.shared.trigger(placement: "overwrite_file")
            case .patch:
                AppPopupManager.shared.trigger(placement: "patch_converter")
            case .merge:
                AppPopupManager.shared.trigger(placement: "merge_plan")
            case .mods:
                AppPopupManager.shared.trigger(placement: "mod_store")
            case .catalog:
                switch AppNavigationCoordinator.shared.catalogRoute {
                case .aovUpdateModSkin, .subFeature(_, .updateModSkin):
                    AppPopupManager.shared.trigger(placement: "mod_updater")
                case .aovMerge:
                    AppPopupManager.shared.trigger(placement: "merge_plan")
                case .aovModSkin:
                    AppPopupManager.shared.trigger(placement: "mod_store")
                case .root, .game, .subFeature, .allInOneBundle, .aovChromaSkin:
                    break
                }
            case .folders:
                break
            }
        }
        .onReceive(AppNavigationCoordinator.shared.$catalogRoute.dropFirst()) { route in
            guard AppNavigationCoordinator.shared.selectedTab == .catalog else { return }
            switch route {
            case .aovUpdateModSkin, .subFeature(_, .updateModSkin):
                AppPopupManager.shared.trigger(placement: "mod_updater")
            case .aovMerge:
                AppPopupManager.shared.trigger(placement: "merge_plan")
            case .aovModSkin:
                AppPopupManager.shared.trigger(placement: "mod_store")
            case .root, .game, .subFeature, .allInOneBundle, .aovChromaSkin:
                break
            }
        }
        .sheet(isPresented: $showNotifications) {
            InAppNotificationsSheet()
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .preferredColorScheme(themeManager.mode.colorScheme)
                .totoroxSheetChrome()
        }
        .fullScreenCover(isPresented: $showCommunity) {
            CommunityView()
                .environment(\.totoroxEffectsVisible, true)
                .preferredColorScheme(themeManager.mode.colorScheme)
        }
        .sheet(isPresented: $showLogs) {
            LogView()
                .preferredColorScheme(themeManager.mode.colorScheme)
                .totoroxSheetChrome()
        }
        .sheet(isPresented: $showRedeemSheet) {
            RedeemCodeSheet()
                .preferredColorScheme(themeManager.mode.colorScheme)
                .totoroxSheetChrome()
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
        .totoroxLogoutConfirmDialog(isPresented: $showLogoutConfirm, language: language) {
            Task { await license.logout() }
        }
        .totoroxUDIDAlert(rootUDIDAlertBinding)
        .totoroxCenteredOverlay(
            isPresented: totoCoordinator.startupRollbackNotice != nil,
            maxWidth: 360,
            onDismiss: { totoCoordinator.startupRollbackNotice = nil }
        ) {
            TotoroxDialogCard(
                icon: "arrow.uturn.backward.circle.fill",
                tone: .warning,
                title: language.text("toto.recover.rolled_back_title"),
                message: totoCoordinator.startupRollbackNotice ?? "",
                primaryAction: TotoroxDialogAction(title: language.text("common.ok")) {
                    totoCoordinator.startupRollbackNotice = nil
                },
                onDismiss: { totoCoordinator.startupRollbackNotice = nil }
            )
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
            .effectsVisible(isActive)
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

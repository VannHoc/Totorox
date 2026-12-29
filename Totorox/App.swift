import SwiftUI
import UIKit

@main
struct TotoroxApp: App {
    @StateObject private var appState = AppState()
    @StateObject private var themeManager = ThemeManager.shared
    @StateObject private var bootstrapManager = BootstrapManager.shared
    @AppStorage(AppLanguage.storageKey) private var languageCode = AppLanguage.systemDefault.rawValue
    @State private var showOnboarding = OnboardingStore.shouldShow()
    @State private var showLaunchSplash = Self.shouldShowLaunchSplash()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static func shouldShowLaunchSplash() -> Bool {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return false
        }
#if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--skip-splash") {
            return false
        }
#endif
        return true
    }

    init() {
        #if !DEBUG
        totorox_harden_runtime()
        #endif
        setupLogCapture()
        log("app: Totorox launching — iOS \(AppInfo.osVersion) (\(AppInfo.osBuild)) \(AppInfo.machineName)")
        ThemeManager.shared.applyToAllWindows()
        AppState.runEarlyPrivilegeInit()
        Task { await LicenseManager.shared.refresh() } // xác minh license ngay từ đầu
    }

    private var language: AppLanguage {
        AppLanguage(rawValue: languageCode) ?? .systemDefault
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                // ContentView tự chặn cổng: chưa kích hoạt thì chỉ hiện ActivationView.
                ContentView()
                    .environmentObject(appState)
                    .environment(\.appLanguage, language)
                    .environment(\.locale, language.locale)
                    .opacity(showOnboarding ? 0 : 1)
                    .allowsHitTesting(!showOnboarding && !showLaunchSplash)
                    .effectsVisible(!showLaunchSplash && !showOnboarding && !bootstrapManager.mustUpdate)

                if showOnboarding {
                    OnboardingView {
                        Task { await LicenseManager.shared.refresh() }
                        OnboardingStore.markCompleted()
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                            showOnboarding = false
                        }
                        appState.detectSupport()
                    }
                    .environment(\.appLanguage, language)
                    .environment(\.locale, language.locale)
                    .allowsHitTesting(!showLaunchSplash)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .opacity.combined(with: .scale(scale: 0.98))
                    )
                    .zIndex(1)
                }

                if showLaunchSplash {
                    LaunchSplashView {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.28)) {
                            showLaunchSplash = false
                        }
                    }
                    .environment(\.appLanguage, language)
                    .environment(\.locale, language.locale)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .opacity.combined(with: .scale(scale: 1.03))
                    )
                    .zIndex(2)
                }
            }
            .preferredColorScheme(showLaunchSplash ? .light : themeManager.mode.colorScheme)
            .tint(TotoroxTheme.mintAccent)
            // --- Force Update Kill Switch ---
            // Gọi bootstrap ngay khi app xuất hiện; chặn toàn màn hình nếu server yêu cầu.
            .task {
                await bootstrapManager.checkBootstrap()
                if !bootstrapManager.mustUpdate {
                    await AppPopupManager.shared.refreshAndTrigger(
                        placement: (showLaunchSplash || showOnboarding) ? "" : "app_open"
                    )
                    await LiveSyncManager.shared.syncNow(force: true)
                    LiveSyncManager.shared.startForegroundLoop()
                }
            }
            .fullScreenCover(isPresented: $bootstrapManager.mustUpdate) {
                ForceUpdateView(
                    message: bootstrapManager.updateMessage,
                    downloadURL: bootstrapManager.updateURL
                )
            }
            .adminControlledPopupOverlay(suppressed: showLaunchSplash || showOnboarding || bootstrapManager.mustUpdate)
            .accountAlertPopupOverlay(suppressed: showLaunchSplash || showOnboarding || bootstrapManager.mustUpdate)
            // --------------------------------
            .onAppear {
                themeManager.applyToAllWindows()
                if OnboardingStore.shouldShow() {
                    showOnboarding = true
                } else {
                    appState.detectSupport()
                }
            }
            .onChange(of: showLaunchSplash) { splash in
                if !splash, !showOnboarding, !bootstrapManager.mustUpdate {
                    AppPopupManager.shared.trigger(placement: "app_open")
                }
            }
            .onChange(of: showOnboarding) { onboarding in
                if !onboarding, !showLaunchSplash, !bootstrapManager.mustUpdate {
                    AppPopupManager.shared.trigger(placement: "app_open")
                }
            }
            .onChange(of: scenePhase) { phase in
                if phase == .active {
                    themeManager.applyToAllWindows()
                    LiveSyncManager.shared.startForegroundLoop()
                } else {
                    LiveSyncManager.shared.stopForegroundLoop()
                }
                guard phase == .active, !showOnboarding else { return }
                appState.detectSupport()
                Task {
                    await LiveSyncManager.shared.syncNow(force: false)
                    if !bootstrapManager.mustUpdate, !showLaunchSplash {
                        await AppPopupManager.shared.refreshAndTrigger(placement: "app_open")
                    }
                }
            }
            .onOpenURL { url in
                let isUDIDCallback = url.scheme?.lowercased() == "totorox"
                    && url.host?.lowercased() == "udid-verified"
                let hasSession = !LicenseManager.shared.authToken.isEmpty
                    || LicenseManager.shared.status.isAuthenticated
                if isUDIDCallback {
                    guard hasSession else { return }
                    AppNavigationCoordinator.shared.handleIncomingURL(url)
                    return
                }
                // Chưa đăng nhập tài khoản thì không xử lý deep link điều hướng / import file.
                guard LicenseManager.shared.status.isAuthenticated else { return }
                AppNavigationCoordinator.shared.handleIncomingURL(url)
            }
        }
    }
}

class AppState: ObservableObject {
    @Published var exploitStatus: ExploitStatus = .notStarted
    @Published var unsupportedMessage: String?
    @Published var kernelExploitRunning = false

    private var autoRunAttempted = false
    private static var didRunEarlyInit = false
    private static let earlyInitLock = NSLock()

    private static let exploitFinishLock = NSLock()
    private static var kernelExploitDidFinish = false
    static var kernelExploitFinished: Bool {
        exploitFinishLock.lock()
        defer { exploitFinishLock.unlock() }
        return kernelExploitDidFinish
    }
    private static func markKernelExploitFinished() {
        exploitFinishLock.lock()
        kernelExploitDidFinish = true
        exploitFinishLock.unlock()
    }

    static func runEarlyPrivilegeInit() {
        earlyInitLock.lock()
        guard !didRunEarlyInit else {
            earlyInitLock.unlock()
            return
        }
        didRunEarlyInit = true
        earlyInitLock.unlock()

        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else {
            return
        }

        DispatchQueue.global(qos: .userInitiated).async {
            // Repair a stale <AppGroup>/Library/Caches symlink left by a crash
            // in the middle of a worse_query grant, then log what
            // worse_query can actually do on this device.
            WorseQuery.logProbe()
            WorseQuery.recoverAllGroups()
            let hasAccess = KernelExploit.hasSandboxAccess()
            log("app: early sandbox access status: \(hasAccess ? "ACTIVE" : "MHA-C2")")
            // Log-only health check (logic ported from WQHealth); no UI changes.
            // Reports patched builds / missing App Group / dead sandbox access
            // with a reason instead of leaving the user with an empty app list.
            StartupHealthCheck.run()

            // Khi hotd0g khả dụng (iOS 15–18, 27.3 beta 2–27.3 RC) hoặc worse_query (26.0.2–27.3 b1),
            // quét & recover ngay không cần hoãn chờ kernel exploit.
            let v = AppInfo.versionTuple
            let exploitApplicable = KernelExploit.isApplicable(
                major: v.major, minor: v.minor, patch: v.patch, build: AppInfo.osBuild
            )
            if !exploitApplicable || Hotd0g.isActiveRoute || AppState.kernelExploitFinished {
                AppContainerScanner.shared.prewarmOnLaunch()
                Task { @MainActor in
                    TotoInstallCoordinator.shared.recoverOnStartupIfNeeded()
                }
            } else {
                log("app: postpone container scan until kernel exploit finishes")
            }
        }
    }

    init() {
        detectSupport()
    }

    var kernelExploitApplicable: Bool {
        KernelExploit.isApplicable(
            major: AppInfo.versionTuple.major,
            minor: AppInfo.versionTuple.minor,
            patch: AppInfo.versionTuple.patch,
            build: AppInfo.osBuild
        )
    }

    var isSupported: Bool { unsupportedMessage == nil }

    func detectSupport() {
        let v = AppInfo.versionTuple
        let supported = ExploitSupportPolicy.isSupported(
            major: v.major,
            minor: v.minor,
            patch: v.patch,
            build: AppInfo.osBuild
        )
#if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--simulate-access") {
            exploitStatus = .success(method: "Simulator preview")
        }
#endif

        unsupportedMessage = supported ? nil : "iOS \(AppInfo.osVersion) (\(AppInfo.osBuild))"
        if let unsupportedMessage {
            exploitStatus = .unsupported(unsupportedMessage)
            return
        }

        let applicable = KernelExploit.isApplicable(
            major: v.major,
            minor: v.minor,
            patch: v.patch,
            build: AppInfo.osBuild
        )
        guard applicable else {
            if !exploitStatus.isSuccess {
                exploitStatus = .success(method: Hotd0g.isActiveRoute ? "hotd0g" : "MHA-C2")
            }
            return
        }

        refreshKernelExploitStatus()
        maybeAutoRunKernelExploit()
    }

    private func maybeAutoRunKernelExploit() {
        guard !kernelExploitRunning,
              !exploitStatus.isSuccess,
              !exploitStatus.isFailed,
              !autoRunAttempted else { return }
        autoRunAttempted = true
        log("app: starting kernel exploit automatically")
        runKernelExploitIfNeeded()
    }

    private func refreshKernelExploitStatus() {
        guard !kernelExploitRunning else { return }

        if KernelExploit.requiresSandboxEscape {
            if KernelExploit.hasSandboxAccess() {
                if !exploitStatus.isSuccess {
                    exploitStatus = .success(method: "kexploit")
                    log("app: existing sandbox access is still active; skipping kernel exploit")
                }
            } else if exploitStatus.isSuccess {
                exploitStatus = .notStarted
                log("app: sandbox access is no longer active")
            }
        }
    }

    func runKernelExploitIfNeeded() {
        refreshKernelExploitStatus()
        guard !kernelExploitRunning,
              !exploitStatus.isSuccess,
              !exploitStatus.isFailed else { return }
        kernelExploitRunning = true
        exploitStatus = .notStarted
        log("app: running kernel exploit on background...")
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = KernelExploit.run()
            DispatchQueue.main.async {
                AppState.markKernelExploitFinished()
                self.kernelExploitRunning = false
                if ok {
                    SandboxGrantRouter.resetSessionState()
                    self.exploitStatus = .success(method: "kexploit")
                    if KernelExploit.requiresSandboxEscape {
                        log("app: kernel exploit success — sandbox access verified")
                    } else {
                        log("app: kernel exploit success — kernel access active")
                    }
                } else if Hotd0g.isActiveRoute {
                    self.exploitStatus = .success(method: "hotd0g")
                    log("app: kernel exploit failed — falling back to hotd0g sandbox escape")
                } else {
                    self.exploitStatus = .failed(method: "kexploit", code: -1)
                    log("app: kernel exploit failed — relaunch the app before retrying")
                }
                // Giờ kernel R/W đã sẵn sàng — mới quét container (đã hoãn ở early init).
                AppContainerScanner.shared.prewarmOnLaunch()
                TotoInstallCoordinator.shared.recoverOnStartupIfNeeded()
            }
        }
    }
}

import Foundation
import SwiftUI

/// Quản lý phiên tài khoản (Bearer token) và trạng thái gói / lượt dùng.
@MainActor
final class LicenseManager: ObservableObject {
    enum Status: Equatable {
        case signedOut
        case authenticating
        case authenticated(user: UserProfile)
        case rejected(String)

        var isAuthenticated: Bool {
            if case .authenticated = self { return true }
            return false
        }
    }

    struct UDIDVerificationAlert: Identifiable, Equatable {
        let id = UUID()
        let title: String
        let message: String
    }

    private struct CachedSessionSnapshot: Codable, Equatable {
        let token: String
        let deviceIdentifier: String?
        let user: UserProfile
    }

    static let shared = LicenseManager()

    enum Keys {
        static let authToken = "totorox.authToken"
        static let userSnapshot = "totorox.userSnapshot"
        static let installInitialized = "totorox.accountInstallInitialized"
        static let pendingUDIDClaim = "totorox.pendingUDIDClaim"
        // Legacy keys cleaned up on migration/reinstall
        static let legacyLicenseKey = "totorox.licenseKey"
        static let legacySnapshot = "totorox.licenseSnapshot"
    }

    @Published private(set) var status: Status = .signedOut
    @Published private(set) var authToken: String = ""
    @Published private(set) var currentUser: UserProfile?
    @Published private(set) var deviceIdentifier: String
    @Published private(set) var isRefreshing: Bool = false
    @Published private(set) var featuresCatalog: [FeaturePricingItem] = []
    @Published private(set) var isLoadingFeatures: Bool = false
    @Published private(set) var storePlans: [StorePlanOption] = [StorePlanOption.fallbackDefault]
    @Published var udidVerificationAlert: UDIDVerificationAlert?
    @Published private(set) var sessionEvictionNotice: String? = nil
    @Published private(set) var serverNowSnapshot: Int? = nil
    private var serverSyncedUptime: TimeInterval = 0

    private let api: APIService
    private let defaults: UserDefaults
    private let tokenReader: () -> String?
    private let tokenWriter: (String) -> Void
    private let tokenRemover: () -> Void
    private let deviceIdentifierSaver: (String) -> Void
    private let deviceIdentifierClearer: () -> Void
    private var inFlightRefreshTask: Task<Void, Never>?
    private var notificationObservers: [NSObjectProtocol] = []

    init(
        api: APIService = .shared,
        defaults: UserDefaults = .standard,
        keyReader: @escaping () -> String? = { KeychainHelper.string(for: Keys.authToken) },
        keyWriter: @escaping (String) -> Void = { KeychainHelper.set($0, for: Keys.authToken) },
        keyRemover: @escaping () -> Void = { KeychainHelper.remove(Keys.authToken) },
        deviceIdentifierProvider: () -> String = { DeviceIDManager.shared.identifier },
        deviceIdentifierSaver: @escaping (String) -> Void = { DeviceIDManager.shared.saveVerifiedUDID($0) },
        deviceIdentifierClearer: @escaping () -> Void = { DeviceIDManager.shared.clearVerifiedUDID() },
        autoRefresh: Bool = true,
        clearOrphanedKeyOnFreshDefaults: Bool? = nil,
        observeAPINotifications: Bool = true
    ) {
        self.api = api
        self.defaults = defaults
        self.tokenReader = keyReader
        self.tokenWriter = keyWriter
        self.tokenRemover = keyRemover
        self.deviceIdentifierSaver = deviceIdentifierSaver
        self.deviceIdentifierClearer = deviceIdentifierClearer
        self.deviceIdentifier = deviceIdentifierProvider()

        defaults.removeObject(forKey: Keys.legacySnapshot)
        if defaults === UserDefaults.standard {
            KeychainHelper.remove(Keys.legacyLicenseKey)
        }

        let rawStoredToken = (keyReader() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let snapshot = loadSnapshot()
        let hasPriorState = snapshot != nil
            || defaults.bool(forKey: Keys.installInitialized)
            || defaults.object(forKey: "totorox.deviceIdentifier") != nil
            || defaults.object(forKey: "onboarding.completedVersion") != nil
        defaults.set(true, forKey: Keys.installInitialized)

        let shouldPurgeOrphan = clearOrphanedKeyOnFreshDefaults ?? (defaults === UserDefaults.standard)
        if shouldPurgeOrphan && !rawStoredToken.isEmpty && !hasPriorState {
            keyRemover()
            self.authToken = ""
        } else {
            self.authToken = rawStoredToken
        }

        if !self.authToken.isEmpty {
            if let snapshot,
               snapshot.token == self.authToken,
               snapshot.deviceIdentifier == nil || snapshot.deviceIdentifier == self.deviceIdentifier {
                self.currentUser = snapshot.user
                self.status = .authenticated(user: snapshot.user)
            } else {
                self.status = .signedOut
            }
            if autoRefresh {
                Task(priority: .background) { [weak self] in
                    await self?.refresh()
                }
            }
        }

        if observeAPINotifications {
            let unauthObserver = NotificationCenter.default.addObserver(
                forName: APIService.sessionUnauthorizedNotification,
                object: nil,
                queue: .main
            ) { [weak self] note in
                let message = note.object as? String
                let notice = note.userInfo?["notice"] as? String
                Task { @MainActor [weak self] in
                    self?.handleSessionEvicted(message: message, notice: notice)
                }
            }
            let profileObserver = NotificationCenter.default.addObserver(
                forName: APIService.userProfileUpdatedNotification,
                object: nil,
                queue: .main
            ) { [weak self] note in
                guard let user = note.object as? UserProfile else { return }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let hadActiveBefore = self.hasActivePackage
                    self.applyUserProfile(user)
                    if !hadActiveBefore && self.hasActivePackage
                        || self.featuresCatalog.contains(where: { $0.isBatchMode || $0.effectiveMaxUses > 0 }) {
                        await self.refreshFeatures()
                    }
                }
            }
            let deniedObserver = NotificationCenter.default.addObserver(
                forName: APIService.featureAccessDeniedNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    await self?.refreshFeatures()
                }
            }
            let usageChangedObserver = NotificationCenter.default.addObserver(
                forName: APIService.featureUsageChangedNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    await self?.refreshFeatures()
                }
            }
            notificationObservers = [unauthObserver, profileObserver, deniedObserver, usageChangedObserver]
        }
    }

    deinit {
        for observer in notificationObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    var hasStoredSession: Bool {
        !authToken.isEmpty
    }

    var isAuthenticated: Bool {
        !authToken.isEmpty && status.isAuthenticated
    }

    var username: String {
        currentUser?.username ?? ""
    }

    var expiresAt: Date? {
        currentUser?.expiresDate
    }

    var maxUses: Int {
        currentUser?.maxUses ?? 0
    }

    var usedCount: Int {
        currentUser?.usedCount ?? 0
    }

    var remainingUses: Int {
        guard hasActivePlan, let user = currentUser else { return 0 }
        return user.remainingUses
    }

    var isUnlimited: Bool {
        hasActivePackage && (currentUser?.isUnlimited ?? false)
    }

    func syncServerClock(_ serverNow: Int?) {
        guard let serverNow, serverNow > 0 else { return }
        serverNowSnapshot = serverNow
        serverSyncedUptime = ProcessInfo.processInfo.systemUptime
    }

    /// Thời gian hiện tại ước tính theo đồng hồ server, miễn nhiễm với việc user đổi giờ trên máy.
    var currentServerTimestamp: Int {
        if let serverNowSnapshot {
            let elapsed = max(0, ProcessInfo.processInfo.systemUptime - serverSyncedUptime)
            return serverNowSnapshot + Int(elapsed.rounded(.down))
        }
        return Int(Date().timeIntervalSince1970)
    }

    /// Trạng thái kích hoạt gói: chỉ `true` khi tài khoản không bị khóa, gói chưa hết hạn
    /// (`expires_at`) và vẫn còn lượt dùng (`remaining_uses > 0`) hoặc gói vô hạn.
    var hasActivePackage: Bool {
        guard let user = currentUser else { return false }
        if user.isBanned == true { return false }
        guard user.hasActivePlan else { return false }
        guard let expTs = user.expiresAt, expTs >= currentServerTimestamp else { return false }
        if user.maxUses == -1 || user.remainingUses == -1 {
            return true
        }
        return user.remainingUses > 0
    }

    var hasActivePlan: Bool {
        hasActivePackage
    }

    /// `true` khi thiết bị đang giữ UDID phần cứng thật khớp với tài khoản đã xác minh OTA.
    var isDeviceVerified: Bool {
        guard !deviceIdentifier.isEmpty, let user = currentUser else { return false }
        if user.isUdidVerified == false { return false }
        if let serverUDID = user.udid?.trimmingCharacters(in: .whitespacesAndNewlines),
           !serverUDID.isEmpty {
            return serverUDID == deviceIdentifier
        }
        return user.isUdidVerified != true
    }

    /// `true` khi server đã ghi nhận tài khoản xác minh UDID nhưng máy hiện tại chưa lưu UDID trong Keychain
    /// (ví dụ mới ký/cài lại app hoặc đổi Team ID), cần đồng bộ lại nhanh qua Safari OTA.
    var isServerUDIDVerifiedMissingLocalDevice: Bool {
        deviceIdentifier.isEmpty && currentUser?.isUdidVerified == true
    }

    var balanceVnd: Int {
        currentUser?.resolvedBalanceVnd ?? 0
    }

    var bonusBalanceVnd: Int {
        currentUser?.resolvedBonusBalanceVnd ?? 0
    }

    var realBalanceVnd: Int {
        currentUser?.resolvedRealBalanceVnd ?? 0
    }

    var membershipTier: MembershipTierSummary? {
        currentUser?.membershipTier
    }

    var canDownload3sSkins: Bool {
        currentUser?.membershipTier?.allow3sSkins ?? true
    }

    var unlockedFeaturesKey: String {
        let keys = Set(
            featuresCatalog.filter { isFeatureUnlocked($0.featureKey) }.map(\.featureKey)
                + (hasActivePackage ? (currentUser?.unlockedFeatures ?? []) : [])
        )
        let summary = featuresCatalog.map { item in
            "\(item.featureKey):\(item.isUnlocked ? 1 : 0):\(item.remainingUses ?? -1):\(item.batchStatus ?? ""):\(item.batchEndsAt ?? 0)"
        }.joined(separator: "|")
        return "\(hasActivePackage ? 1 : 0)#" + keys.sorted().joined(separator: ",") + "#" + summary
    }

    func featurePricing(for key: String) -> FeaturePricingItem? {
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return featuresCatalog.first(where: { $0.featureKey == clean })
    }

    func isFeatureUnderMaintenance(_ key: String) -> Bool {
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let item = featurePricing(for: clean) else { return false }
        return !item.isActive
    }

    func isFeatureUnlocked(_ key: String, at serverTimestamp: Int? = nil) -> Bool {
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let nowTs = serverTimestamp ?? currentServerTimestamp
        if let item = featurePricing(for: clean) {
            guard item.isActive else { return false }
            if item.isExhausted == true { return false }
            if let maxU = item.maxUses, maxU > 0, (item.remainingUses ?? maxU) <= 0 {
                return false
            }
            if let exp = item.expiresAt, nowTs >= exp {
                return false
            }
            if item.hasPermanentOverride != true && item.isBatchMode {
                guard item.batchStatus == "active" else { return false }
                if let starts = item.batchStartsAt, nowTs < starts { return false }
                if let ends = item.batchEndsAt, nowTs >= ends { return false }
            }
            let isOpenFreeAovStore = (clean == "aov_skin")
                && item.isFree
                && !item.isBatchMode
                && (item.effectiveMaxUses <= 0)
            if isOpenFreeAovStore {
                return true
            }
            // Bước 1: cần có key còn hạn trước khi dùng tính năng (kể cả tính năng 0đ).
            guard hasActivePackage else { return false }
            // Tính năng 0đ đang mở bán: key còn hạn dùng luôn, không cần bấm mở khóa.
            return item.isFree || item.isUnlocked
        }
        if clean == "aov_skin" {
            return true
        }
        guard hasActivePackage else { return false }
        if clean == "merge_plan" || clean == "patch_converter" {
            return true
        }
        return currentUser?.unlockedFeatures?.contains(clean) == true
    }

    func refreshFeatures() async {
        guard !authToken.isEmpty else { return }
        isLoadingFeatures = true
        defer { isLoadingFeatures = false }
        if case .success(let resp) = await api.fetchFeaturesCatalog(token: authToken, hwid: deviceIdentifier) {
            let maxServerNow = resp.serverNow ?? resp.features.compactMap(\.serverNow).max()
            syncServerClock(maxServerNow)
            featuresCatalog = resp.features
        }
    }

    func unlockFeature(_ key: String) async -> Result<UnlockFeatureResponse, APIServiceError> {
        guard !authToken.isEmpty else {
            return .failure(.serverRejected(status: 401, message: AppLanguage.current.text("api.error.unauthorized")))
        }
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let result = await api.unlockFeature(featureKey: clean, token: authToken, hwid: deviceIdentifier)
        if case .success(let resp) = result {
            let maxServerNow = resp.serverNow ?? resp.feature.serverNow ?? resp.user.serverNow
            syncServerClock(maxServerNow)
            featuresCatalog = resp.features
            applyUserProfile(resp.user)
        } else if case .failure(let err) = result, Self.isUnauthorized(err) {
            handleSessionEvicted(message: err.localizedDescription)
        }
        return result
    }

    func deviceProfileURL() -> URL? {
        api.deviceProfileURL(username: username)
    }

    func prepareDeviceProfileURL() -> URL? {
        let claim = UUID().uuidString.lowercased()
        defaults.set(claim, forKey: Keys.pendingUDIDClaim)
        return api.deviceProfileURL(username: username, claim: claim)
    }

    func formattedExpiry(language: AppLanguage, short: Bool = false) -> String {
        guard let user = currentUser else { return "—" }
        guard let exp = user.expiresDate else {
            return language.text("account.no_plan")
        }
        if exp <= Date() {
            return language.text("account.plan_expired")
        }
        if !hasActivePackage {
            return language.text("account.no_plan")
        }
        let formatter = DateFormatter()
        formatter.locale = language.locale
        formatter.dateStyle = short ? .short : .medium
        formatter.timeStyle = .short
        return formatter.string(from: exp)
    }

    func formattedRemainingUses(language: AppLanguage) -> String {
        guard hasActivePlan, let user = currentUser else {
            return language.text("account.uses_none")
        }
        if user.isUnlimited {
            return language.text("account.uses_unlimited")
        }
        let remaining = max(0, user.remainingUses)
        let total = max(0, user.maxUses)
        return language.text("account.uses_remaining_fmt", remaining, total)
    }

    // MARK: - Auth Actions

    func register(username: String, password: String) async -> Bool {
        let cleanUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUser.isEmpty, !password.isEmpty else {
            status = .rejected(AppLanguage.current.text("auth.error.missing_credentials"))
            return false
        }
        cancelRefresh()
        status = .authenticating
        switch await api.register(username: cleanUser, password: password, udid: deviceIdentifier) {
        case .success(let session):
            storeAuthenticatedSession(token: session.token, user: session.user)
            return true
        case .failure(let error):
            status = .rejected(error.localizedDescription)
            return false
        }
    }

    func login(username: String, password: String) async -> Bool {
        let cleanUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUser.isEmpty, !password.isEmpty else {
            status = .rejected(AppLanguage.current.text("auth.error.missing_credentials"))
            return false
        }
        cancelRefresh()
        status = .authenticating
        switch await api.login(username: cleanUser, password: password, udid: deviceIdentifier) {
        case .success(let session):
            storeAuthenticatedSession(token: session.token, user: session.user)
            return true
        case .failure(let error):
            status = .rejected(error.localizedDescription)
            return false
        }
    }

    func redeem(code: String) async -> Result<RedeemCodeResponse, APIServiceError> {
        let cleanCode = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !authToken.isEmpty else {
            return .failure(.serverRejected(status: 401, message: AppLanguage.current.text("api.error.unauthorized")))
        }
        let result = await api.redeem(code: cleanCode, token: authToken, hwid: deviceIdentifier)
        if case .success(let resp) = result {
            applyUserProfile(resp.user)
            await refreshFeatures()
        } else if case .failure(let err) = result, Self.isUnauthorized(err) {
            handleSessionEvicted(message: err.localizedDescription)
        }
        return result
    }

    func purchasePlan(packageId: String = "plan_30d") async -> Result<PurchasePlanResponse, APIServiceError> {
        guard !authToken.isEmpty else {
            return .failure(.serverRejected(status: 401, message: AppLanguage.current.text("api.error.unauthorized")))
        }
        let result = await api.purchasePlan(
            packageId: packageId,
            token: authToken,
            hwid: deviceIdentifier
        )
        if case .success(let resp) = result {
            applyUserProfile(resp.user)
            await refreshFeatures()
        } else if case .failure(let err) = result, Self.isUnauthorized(err) {
            handleSessionEvicted(message: err.localizedDescription)
        }
        return result
    }

    func changePassword(oldPassword: String, newPassword: String) async -> Result<ChangePasswordResponse, APIServiceError> {
        guard !authToken.isEmpty else {
            return .failure(.serverRejected(status: 401, message: AppLanguage.current.text("api.error.unauthorized")))
        }
        let result = await api.changePassword(
            oldPassword: oldPassword,
            newPassword: newPassword,
            token: authToken,
            hwid: deviceIdentifier
        )
        if case .success(let resp) = result {
            if let newToken = resp.token, !newToken.isEmpty {
                storeAuthenticatedSession(token: newToken, user: resp.user)
            } else {
                applyUserProfile(resp.user)
            }
        } else if case .failure(let err) = result, Self.isUnauthorized(err) {
            handleSessionEvicted(message: err.localizedDescription)
        }
        return result
    }

    func createTelegramLink(password: String) async -> Result<TelegramLinkTokenResponse, APIServiceError> {
        guard !authToken.isEmpty else {
            return .failure(.serverRejected(status: 401, message: AppLanguage.current.text("api.error.unauthorized")))
        }
        let result = await api.createTelegramLinkToken(
            password: password,
            token: authToken,
            hwid: deviceIdentifier
        )
        if case .failure(let err) = result, Self.isUnauthorized(err) {
            handleSessionEvicted(message: err.localizedDescription)
        }
        return result
    }

    func unlinkTelegram(password: String) async -> Result<TelegramUnlinkResponse, APIServiceError> {
        guard !authToken.isEmpty else {
            return .failure(.serverRejected(status: 401, message: AppLanguage.current.text("api.error.unauthorized")))
        }
        let result = await api.unlinkTelegram(
            password: password,
            token: authToken,
            hwid: deviceIdentifier
        )
        if case .success(let resp) = result {
            applyUserProfile(resp.user)
            await refreshFeatures()
        } else if case .failure(let err) = result, Self.isUnauthorized(err) {
            handleSessionEvicted(message: err.localizedDescription)
        }
        return result
    }

    func refresh() async {
        if let existing = inFlightRefreshTask {
            await existing.value
            return
        }
        let task = Task<Void, Never> { [weak self] in
            guard let self else { return }
            await self.performRefresh()
        }
        inFlightRefreshTask = task
        isRefreshing = true
        await task.value
        inFlightRefreshTask = nil
        isRefreshing = false
    }

    func logout() async {
        let tokenToRevoke = authToken
        let hwid = deviceIdentifier
        clearLocalSession(status: .signedOut)
        if !tokenToRevoke.isEmpty {
            await api.logout(token: tokenToRevoke, hwid: hwid)
        }
    }

    func deactivate() {
        Task {
            await logout()
        }
    }

    func applyUserProfile(_ user: UserProfile) {
        guard !authToken.isEmpty else { return }
        // Không xóa deviceIdentifier khỏi Keychain khi user.isUdidVerified == false:
        // UDID phần cứng thuộc về máy vật lý, không thuộc riêng một tài khoản nào.
        // Nếu đăng nhập tạm tài khoản chưa xác minh rồi quay lại tài khoản chính đã xác minh,
        // giữ nguyên UDID máy giúp gửi đúng X-HWID để không báo nhầm là chưa xác minh
        // (trong khi isDeviceVerified vẫn trả false cho tài khoản chưa xác minh hoặc vừa bị Reset UDID).
        syncServerClock(user.serverNow)
        currentUser = user
        saveSnapshot(
            CachedSessionSnapshot(
                token: authToken,
                deviceIdentifier: deviceIdentifier,
                user: user
            )
        )
        status = .authenticated(user: user)
    }

    /// Xử lý deep link trả về từ Safari sau khi cài `.mobileconfig`:
    /// `totorox://udid-verified?udid=...&status=...`
    func handleUDIDVerificationCallback(udid: String?, status rawStatus: String?) async {
        let lang = AppLanguage.current
        let cleanStatus = (rawStatus ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cleanUDID = (udid ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        switch cleanStatus {
        case "ok":
            guard !cleanUDID.isEmpty else {
                udidVerificationAlert = UDIDVerificationAlert(
                    title: lang.text("udid.verify.alert.error_title"),
                    message: lang.text("udid.verify.alert.invalid")
                )
                return
            }

            // Hủy refresh nền (ví dụ từ scenePhase == .active) để tránh gửi request cũ thiếu X-HWID.
            cancelRefresh()

            if !authToken.isEmpty {
                let pendingClaim = (defaults.string(forKey: Keys.pendingUDIDClaim) ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !pendingClaim.isEmpty else {
                    udidVerificationAlert = UDIDVerificationAlert(
                        title: lang.text("udid.verify.alert.error_title"),
                        message: lang.text("udid.verify.alert.invalid")
                    )
                    return
                }

                switch await api.claimDeviceUDID(
                    claim: pendingClaim,
                    token: authToken,
                    hwid: deviceIdentifier
                ) {
                case .success(let claimedUDID?) where !claimedUDID.isEmpty:
                    defaults.removeObject(forKey: Keys.pendingUDIDClaim)
                    deviceIdentifierSaver(claimedUDID)
                    deviceIdentifier = claimedUDID

                    if let currentUser {
                        applyUserProfile(currentUser.withVerifiedUDID(claimedUDID))
                    }

                    await refresh()

                    udidVerificationAlert = UDIDVerificationAlert(
                        title: lang.text("udid.verify.alert.success_title"),
                        message: lang.text("udid.verify.alert.success_fmt", claimedUDID)
                    )
                case .success:
                    udidVerificationAlert = UDIDVerificationAlert(
                        title: lang.text("udid.verify.alert.error_title"),
                        message: lang.text("udid.verify.alert.invalid")
                    )
                case .failure(let error):
                    udidVerificationAlert = UDIDVerificationAlert(
                        title: lang.text("udid.verify.alert.error_title"),
                        message: error.localizedDescription
                    )
                }
            } else {
                defaults.removeObject(forKey: Keys.pendingUDIDClaim)
                deviceIdentifierSaver(cleanUDID)
                deviceIdentifier = cleanUDID

                udidVerificationAlert = UDIDVerificationAlert(
                    title: lang.text("udid.verify.alert.success_title"),
                    message: lang.text("udid.verify.alert.success_fmt", cleanUDID)
                )
            }
        case "conflict":
            udidVerificationAlert = UDIDVerificationAlert(
                title: lang.text("udid.verify.alert.error_title"),
                message: lang.text("udid.verify.alert.conflict")
            )
        case "mismatch":
            udidVerificationAlert = UDIDVerificationAlert(
                title: lang.text("udid.verify.alert.error_title"),
                message: lang.text("udid.verify.alert.mismatch")
            )
        default:
            udidVerificationAlert = UDIDVerificationAlert(
                title: lang.text("udid.verify.alert.error_title"),
                message: lang.text("udid.verify.alert.invalid")
            )
        }
    }

    // MARK: - Internal Helpers

    private func storeAuthenticatedSession(token: String, user: UserProfile) {
        sessionEvictionNotice = nil
        authToken = token
        tokenWriter(token)
        defaults.set(true, forKey: Keys.installInitialized)
        applyUserProfile(user)
    }

    private func performRefresh() async {
        let tokenAtStart = authToken
        var hwidAtStart = deviceIdentifier
        guard !tokenAtStart.isEmpty else {
            clearLocalSession(status: .signedOut)
            return
        }

        if hwidAtStart.isEmpty,
           let pendingClaim = defaults.string(forKey: Keys.pendingUDIDClaim),
           !pendingClaim.isEmpty,
           case .success(let claimedUDID?) = await api.claimDeviceUDID(
               claim: pendingClaim,
               token: tokenAtStart,
               hwid: hwidAtStart
           ) {
            guard !Task.isCancelled, authToken == tokenAtStart else { return }
            defaults.removeObject(forKey: Keys.pendingUDIDClaim)
            deviceIdentifierSaver(claimedUDID)
            deviceIdentifier = claimedUDID
            hwidAtStart = claimedUDID
            udidVerificationAlert = UDIDVerificationAlert(
                title: AppLanguage.current.text("udid.verify.alert.success_title"),
                message: AppLanguage.current.text("udid.verify.alert.success_fmt", claimedUDID)
            )
        }

        switch await api.fetchMe(token: tokenAtStart, hwid: hwidAtStart) {
        case .success(let me):
            guard !Task.isCancelled, authToken == tokenAtStart else { return }
            syncServerClock(me.serverNow ?? me.user.serverNow)
            if let plans = me.storePlans, !plans.isEmpty {
                storePlans = plans
            }
            applyUserProfile(me.user)
            await refreshFeatures()
        case .failure(let error):
            guard !Task.isCancelled, authToken == tokenAtStart else { return }
            if Self.isSessionInvalidation(error) {
                let msg = error.localizedDescription
                if case .serverRejected(let code, let rawMsg) = error,
                   code == 401,
                   let rawMsg,
                   (rawMsg.localizedCaseInsensitiveContains("telegram") ||
                    rawMsg.localizedCaseInsensitiveContains("đặt lại mật khẩu")) {
                    sessionEvictionNotice = rawMsg
                    clearLocalSession(status: .rejected(rawMsg))
                } else {
                    clearLocalSession(status: .rejected(msg))
                }
            } else if !status.isAuthenticated {
                status = .rejected(error.localizedDescription)
            }
        }
    }

    private func handleSessionEvicted(message: String?, notice: String? = nil) {
        let msg = (message?.isEmpty == false ? message! : AppLanguage.current.text("api.error.unauthorized"))
        if notice == "password_reset_telegram" {
            sessionEvictionNotice = msg
            clearLocalSession(status: .rejected(msg))
            return
        }
        guard !authToken.isEmpty else { return }
        clearLocalSession(status: .rejected(msg))
    }

    private func clearLocalSession(status nextStatus: Status) {
        cancelRefresh()
        authToken = ""
        currentUser = nil
        featuresCatalog = []
        serverNowSnapshot = nil
        serverSyncedUptime = 0
        tokenRemover()
        clearSnapshot()
        MergeWorkspaceStore.shared.resetForLogout()
        status = nextStatus
    }

    private func cancelRefresh() {
        inFlightRefreshTask?.cancel()
        inFlightRefreshTask = nil
        isRefreshing = false
    }

    private static func isUnauthorized(_ error: APIServiceError) -> Bool {
        if case .serverRejected(let code, _) = error {
            return code == 401
        }
        return false
    }

    private static func isSessionInvalidation(_ error: APIServiceError) -> Bool {
        if case .serverRejected(let statusCode, _) = error {
            // 401: bị đá phiên hoặc token hết hạn; 403 trên /auth/me: tài khoản bị khóa.
            return statusCode == 401 || statusCode == 403
        }
        return false
    }

    private func loadSnapshot() -> CachedSessionSnapshot? {
        guard let data = defaults.data(forKey: Keys.userSnapshot) else { return nil }
        return try? JSONDecoder().decode(CachedSessionSnapshot.self, from: data)
    }

    private func saveSnapshot(_ snapshot: CachedSessionSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults.set(data, forKey: Keys.userSnapshot)
    }

    private func clearSnapshot() {
        defaults.removeObject(forKey: Keys.userSnapshot)
    }
}

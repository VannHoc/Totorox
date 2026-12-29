import Foundation
import SwiftUI

// MARK: - Response Model

struct StorePlanOption: Decodable, Equatable, Sendable, Identifiable {
    let id: String
    let name: String
    let days: Int
    let maxUses: Int
    let amountVnd: Int
    var bonusVnd: Int? = nil

    enum CodingKeys: String, CodingKey {
        case id, name, days
        case maxUses = "max_uses"
        case amountVnd = "amount_vnd"
        case bonusVnd = "bonus_vnd"
    }

    var resolvedBonusVnd: Int {
        max(0, bonusVnd ?? 0)
    }

    static let fallbackDefault = StorePlanOption(
        id: "plan_30d",
        name: "Gói 30 Ngày",
        days: 30,
        maxUses: 250,
        amountVnd: 15000,
        bonusVnd: 5000
    )
}

struct CoreBootstrapConfig: Decodable {
    let cdn_base: String?
    let telegram_bot_url: String?
    let telegram_bot_username: String?
    let store_plans: [StorePlanOption]?
}

struct BootstrapResponse: Decodable {
    let status: String
    let force_update: Bool
    let min_build: Int?
    let download_url: String?
    let message: String?
    let core_config: CoreBootstrapConfig?
}

// MARK: - BootstrapManager

/// Kiểm tra phiên bản build với server khi app khởi động.
/// Nếu server trả về force_update == true → khoá toàn bộ giao diện.
@MainActor
final class BootstrapManager: ObservableObject {
    static let shared = BootstrapManager()
    private init() {}

    // MARK: Published state
    @Published var mustUpdate: Bool = false
    @Published var updateMessage: String = "Phiên bản này đã cũ. Vui lòng tải bản mới để tiếp tục sử dụng."
    @Published var updateURL: String = ""
    @Published var telegramBotURL: String = ""
    @Published var telegramBotUsername: String = ""
    @Published var storePlans: [StorePlanOption] = [StorePlanOption.fallbackDefault]
    /// false → đang chờ kết quả check; true → đã check xong (dù pass hay fail)
    @Published var bootstrapChecked: Bool = false

    // MARK: Build number (CFBundleVersion, integer)
    private var currentBuild: Int {
        let raw = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return Int(raw) ?? 1
    }

    // MARK: - Public API

    /// Gọi một lần duy nhất từ App.swift khi app khởi động.
    func checkBootstrap() async {
        defer { bootstrapChecked = true }

        guard let url = URL(string: "https://api.totorox.io.vn/api/v1/bootstrap") else { return }

        var urlRequest = URLRequest(url: url, timeoutInterval: 10)
        urlRequest.httpMethod = "GET"
        urlRequest.setValue("\(currentBuild)", forHTTPHeaderField: "X-App-Build")

        do {
            let (data, _) = try await URLSession.shared.data(for: urlRequest)
            let res = try JSONDecoder().decode(BootstrapResponse.self, from: data)
            if let cfg = res.core_config {
                if let botURL = cfg.telegram_bot_url, !botURL.isEmpty {
                    telegramBotURL = botURL
                }
                if let botUsername = cfg.telegram_bot_username, !botUsername.isEmpty {
                    telegramBotUsername = botUsername
                }
                if let plans = cfg.store_plans, !plans.isEmpty {
                    storePlans = plans
                }
            }
            if res.force_update {
                updateMessage = res.message ?? updateMessage
                updateURL = res.download_url ?? ""
                mustUpdate = true
            }
        } catch {
            // Nếu không kết nối được server: cho phép tiếp tục (không khoá người dùng offline)
            // Muốn chặn offline: set mustUpdate = true tại đây
            log("bootstrap: check failed — \(error.localizedDescription), allowing offline mode")
        }
    }
}

// MARK: - Phần 1: Popup do Admin điều khiển

@MainActor
final class AppPopupManager: ObservableObject {
    struct ActivePopup: Identifiable, Equatable {
        let popup: APIService.AdminPopupItem
        let placement: String
        var id: String { "\(popup.id):\(popup.contentHash):\(placement)" }
    }

    static let shared = AppPopupManager()

    private static let snoozeDefaultsKey = "totorox.admin_popups.snooze.v1"
    private static let snoozeDurationSeconds: TimeInterval = 3600

    @Published private(set) var popups: [APIService.AdminPopupItem] = []
    @Published var activePopup: ActivePopup? = nil

    private var hasFetchedOnce: Bool = false
    private var sessionDismissedKeys: Set<String> = []
    private var snoozedUntilByKey: [String: TimeInterval] = [:]

    private init() {
        if let raw = UserDefaults.standard.dictionary(forKey: Self.snoozeDefaultsKey) as? [String: TimeInterval] {
            let now = Date().timeIntervalSince1970
            snoozedUntilByKey = raw.filter { $0.value > now }
        }
    }

    /// Gọi khi mở app / quay lại app. Mất mạng hoặc lỗi server vẫn bỏ qua êm ái để app dùng bình thường.
    func refreshAndTrigger(placement: String = "app_open") async {
        switch await APIService.shared.fetchAdminPopups() {
        case .success(let resp):
            hasFetchedOnce = true
            popups = resp.popups.filter { $0.isActive }
            trigger(placement: placement)
        case .failure(let err):
            log("app_popups: fetch failed silently — \(err.localizedDescription)")
        }
    }

    func trigger(placement: String) {
        let clean = placement.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !clean.isEmpty, activePopup == nil else { return }
        if !hasFetchedOnce {
            Task { await refreshAndTrigger(placement: clean) }
            return
        }
        let now = Date().timeIntervalSince1970
        for item in popups where item.isActive && item.placements.contains(clean) {
            let snoozeKey = Self.snoozeKey(for: item)
            if let until = snoozedUntilByKey[snoozeKey], until > now {
                continue
            }
            let sessionKey = "\(item.id):\(item.contentHash):\(clean)"
            if sessionDismissedKeys.contains(sessionKey) {
                continue
            }
            activePopup = ActivePopup(popup: item, placement: clean)
            return
        }
    }

    func dismissWithOK() {
        guard let current = activePopup else { return }
        sessionDismissedKeys.insert(current.id)
        activePopup = nil
    }

    func snoozeForOneHour() {
        guard let current = activePopup else { return }
        let until = Date().timeIntervalSince1970 + Self.snoozeDurationSeconds
        let idPrefix = "\(current.popup.id):"
        snoozedUntilByKey = snoozedUntilByKey.filter { !$0.key.hasPrefix(idPrefix) && $0.value > Date().timeIntervalSince1970 }
        snoozedUntilByKey[Self.snoozeKey(for: current.popup)] = until
        persistSnoozes()
        activePopup = nil
    }

    private static func snoozeKey(for popup: APIService.AdminPopupItem) -> String {
        "\(popup.id):\(popup.contentHash)"
    }

    private func persistSnoozes() {
        let now = Date().timeIntervalSince1970
        let valid = snoozedUntilByKey.filter { $0.value > now }
        snoozedUntilByKey = valid
        UserDefaults.standard.set(valid, forKey: Self.snoozeDefaultsKey)
    }
}

// MARK: - Phần 2: Thông báo trong app + Popup lớn hoàn tiền / thu hồi skin

@MainActor
final class InAppNotificationManager: ObservableObject {
    static let shared = InAppNotificationManager()

    @Published private(set) var notifications: [APIService.InAppNotificationItem] = []
    @Published private(set) var unreadCount: Int = 0
    @Published private(set) var isLoading: Bool = false
    /// Popup lớn ưu tiên cao cho các thông báo quan trọng của tài khoản (hoàn tiền, thu hồi skin).
    @Published var activeAccountAlert: APIService.InAppNotificationItem? = nil

    private var inFlightTask: Task<Void, Never>? = nil
    private var dismissedAlertIds: Set<Int> = []

    private init() {}

    func reset() {
        inFlightTask?.cancel()
        inFlightTask = nil
        notifications = []
        unreadCount = 0
        isLoading = false
        activeAccountAlert = nil
        dismissedAlertIds.removeAll()
    }

    func refreshIfAuthenticated() async {
        let token = LicenseManager.shared.authToken
        let hwid = LicenseManager.shared.deviceIdentifier
        guard !token.isEmpty else {
            reset()
            return
        }
        if let existing = inFlightTask {
            await existing.value
            return
        }
        let task = Task { [weak self] in
            guard let self else { return }
            self.isLoading = true
            defer { self.isLoading = false }
            if case .success(let resp) = await APIService.shared.fetchNotifications(limit: 40, token: token, hwid: hwid) {
                let prevAlertId = self.activeAccountAlert?.itemId
                self.notifications = resp.notifications
                self.unreadCount = max(0, resp.unreadCount)
                self.enqueueNextUnreadAccountAlert(previousAlertId: prevAlertId)
            }
        }
        inFlightTask = task
        await task.value
        inFlightTask = nil
    }

    private func enqueueNextUnreadAccountAlert(previousAlertId: Int? = nil) {
        guard activeAccountAlert == nil else { return }
        if let next = notifications.first(where: {
            $0.isAccountAlert && !$0.isRead && !dismissedAlertIds.contains($0.itemId)
        }) {
            activeAccountAlert = next
            if next.itemId != previousAlertId {
                // Tự động làm mới ví tiền & danh sách skin đã mua ngay khi có thông báo hoàn tiền/thu hồi
                Task {
                    await LicenseManager.shared.refresh()
                    LiveSyncManager.shared.broadcastDataChanged()
                }
            }
        }
    }

    func dismissActiveAccountAlert() {
        guard let current = activeAccountAlert else { return }
        dismissedAlertIds.insert(current.itemId)
        activeAccountAlert = nil
        Task {
            await markRead(current)
            enqueueNextUnreadAccountAlert()
        }
    }

    func markRead(_ item: APIService.InAppNotificationItem) async {
        guard !item.isRead else { return }
        if let idx = notifications.firstIndex(where: { $0.id == item.id }) {
            notifications[idx].isRead = true
            unreadCount = max(0, unreadCount - 1)
        }
        let token = LicenseManager.shared.authToken
        let hwid = LicenseManager.shared.deviceIdentifier
        guard !token.isEmpty else { return }
        if case .success(let resp) = await APIService.shared.markNotificationsRead(
            items: [(source: item.source, id: item.itemId)],
            markAll: false,
            token: token,
            hwid: hwid
        ) {
            unreadCount = max(0, resp.unreadCount)
        }
    }

    func markAllRead() async {
        for idx in notifications.indices {
            notifications[idx].isRead = true
        }
        unreadCount = 0
        activeAccountAlert = nil
        let token = LicenseManager.shared.authToken
        let hwid = LicenseManager.shared.deviceIdentifier
        guard !token.isEmpty else { return }
        if case .success(let resp) = await APIService.shared.markNotificationsRead(
            items: [],
            markAll: true,
            token: token,
            hwid: hwid
        ) {
            unreadCount = max(0, resp.unreadCount)
        }
    }
}

// MARK: - Phần 3: Tự động đồng bộ định kỳ khi đang mở app (Live Sync)

/// Tự động làm mới tài khoản, ví tiền, bảng giá tính năng (gộp/update/skin), thông báo hoàn tiền
/// và bắn tín hiệu cập nhật Kho Mod / Đã mua mỗi 45 giây khi app đang hoạt động.
@MainActor
final class LiveSyncManager: ObservableObject {
    static let shared = LiveSyncManager()
    static let didSyncNotification = Notification.Name("totorox.liveSync.dataDidRefresh")

    /// Chu kỳ tự động làm mới khi app đang mở trên màn hình (45 giây — mượt, tiết kiệm pin & dưới ngưỡng rate limit).
    static let foregroundIntervalSeconds: TimeInterval = 45
    /// Chống spam khi người dùng chuyển qua lại app liên tục (tối thiểu 10 giây giữa 2 lần sync).
    static let minDebounceSeconds: TimeInterval = 10

    @Published private(set) var lastSyncedAt: Date? = nil
    private var loopTask: Task<Void, Never>? = nil
    private var isSyncing: Bool = false

    private init() {}

    func startForegroundLoop() {
        guard loopTask == nil else { return }
        loopTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(Self.foregroundIntervalSeconds * 1_000_000_000))
                guard !Task.isCancelled else { break }
                await self?.syncNow(force: false)
            }
        }
    }

    func stopForegroundLoop() {
        loopTask?.cancel()
        loopTask = nil
    }

    func syncNow(force: Bool = false) async {
        guard LicenseManager.shared.hasStoredSession else { return }
        if !force, let last = lastSyncedAt, Date().timeIntervalSince(last) < Self.minDebounceSeconds {
            return
        }
        guard !isSyncing else { return }
        isSyncing = true
        defer {
            isSyncing = false
            lastSyncedAt = Date()
        }

        async let licenseRefresh: Void = LicenseManager.shared.refresh()
        async let featuresRefresh: Void = LicenseManager.shared.refreshFeatures()
        async let notifRefresh: Void = InAppNotificationManager.shared.refreshIfAuthenticated()
        _ = await (licenseRefresh, featuresRefresh, notifRefresh)

        broadcastDataChanged()
    }

    func broadcastDataChanged() {
        NotificationCenter.default.post(name: Self.didSyncNotification, object: nil)
    }
}

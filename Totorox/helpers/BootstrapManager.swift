import Foundation
import SwiftUI

// MARK: - Response Model

struct StorePlanOption: Decodable, Equatable, Sendable, Identifiable {
    let id: String
    let name: String
    let days: Int
    let maxUses: Int
    let amountVnd: Int

    enum CodingKeys: String, CodingKey {
        case id, name, days
        case maxUses = "max_uses"
        case amountVnd = "amount_vnd"
    }

    static let fallbackDefault = StorePlanOption(
        id: "plan_30d",
        name: "Gói 30 Ngày",
        days: 30,
        maxUses: 250,
        amountVnd: 15000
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

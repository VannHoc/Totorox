import CryptoKit
import Foundation
import Security

enum APIServiceError: Error, Equatable, LocalizedError {
    case invalidConfiguration
    case payloadTooLarge
    case serverRejected(status: Int, message: String?)
    case invalidResponse
    case transport(String)
    case ioFailure(String)
    case serverNotConfigured

    var errorDescription: String? {
        let lang = AppLanguage.current
        switch self {
        case .invalidConfiguration:
            return lang.text("api.error.invalid_configuration")
        case .payloadTooLarge:
            return lang.text("api.error.payload_too_large")
        case .serverRejected(let status, let message):
            if status == 401 {
                if let message, !message.isEmpty,
                   message.localizedCaseInsensitiveContains("telegram") ||
                   message.localizedCaseInsensitiveContains("đặt lại mật khẩu") ||
                   message.localizedCaseInsensitiveContains("sai tên đăng nhập") ||
                   message.localizedCaseInsensitiveContains("mật khẩu hiện tại") ||
                   message.localizedCaseInsensitiveContains("khóa đăng nhập") {
                    return message
                }
                return lang.text("api.error.unauthorized")
            }
            if status == 403 {
                if let message, !message.isEmpty, !Self.containsTechnicalJargon(message) {
                    return message
                }
                return lang.text("api.error.forbidden_plan")
            }
            if status == 429 || status == 503 {
                if let message, !message.isEmpty,
                   message.localizedCaseInsensitiveContains("khóa đăng nhập") ||
                   message.localizedCaseInsensitiveContains("nhập sai") {
                    return message
                }
                return lang.text("api.error.overloaded")
            }
            if status == 504 || status == 408 {
                return lang.text("api.error.timeout")
            }
            if status == 502 {
                return lang.text("api.error.server_busy")
            }
            if status >= 500 {
                if let message, !message.isEmpty, !Self.containsTechnicalJargon(message) {
                    return message
                }
                return lang.text("api.error.server_internal")
            }
            if let message, !message.isEmpty, !Self.containsTechnicalJargon(message) {
                return message
            }
            return lang.text("api.error.server_internal")
        case .invalidResponse:
            return lang.text("api.error.invalid_response")
        case .transport(let detail):
            let low = detail.lowercased()
            if low.contains("timed out") || low.contains("timeout") || low.contains("quá thời gian") {
                return lang.text("api.error.timeout")
            }
            if low.contains("offline") || low.contains("not connected") || low.contains("internet") || low.contains("network connection") {
                return lang.text("api.error.offline")
            }
            return lang.text("api.error.transport_friendly")
        case .ioFailure:
            return lang.text("api.error.io_friendly")
        case .serverNotConfigured:
            return lang.text("api.error.server_not_configured")
        }
    }

    var rawTechnicalDetail: String {
        switch self {
        case .invalidConfiguration:
            return "invalidConfiguration"
        case .payloadTooLarge:
            return "payloadTooLarge"
        case .serverRejected(let status, let message):
            return "HTTP \(status): \(message ?? "(empty)")"
        case .invalidResponse:
            return "invalidResponse (JSON decode failed or non-HTTP response)"
        case .transport(let detail):
            return "transport: \(detail)"
        case .ioFailure(let detail):
            return "ioFailure: \(detail)"
        case .serverNotConfigured:
            return "serverNotConfigured"
        }
    }

    var httpStatusCode: Int {
        if case .serverRejected(let status, _) = self {
            return status
        }
        return 0
    }

    static func containsTechnicalJargon(_ text: String) -> Bool {
        let low = text.lowercased()
        let markers = [
            "traceback", "indexerror", "keyerror", "typeerror", "attributeerror",
            "valueerror", "runtimeerror", "struct.error", "bytearray", "nonetype",
            "exception", "nsurlerror", "http ", "status code", "500", "502", "503", "504", "400",
            "serializedfile", "assetbundle", "pkg.bytes", "resources/", "::",
            "active taunt", "bullet_stone", "btaunt", "unity", "marker", "rver", "rpack"
        ]
        return markers.contains { low.contains($0) }
    }
}

/// Thin client gọi đúng schema API của `main.py` (Totorox-Backend).
///
/// Xác thực bằng `Authorization: Bearer <token>` + `X-HWID`.
///
/// Endpoint mapping:
/// - POST /api/v1/auth/register     (JSON: username, password, udid)
/// - POST /api/v1/auth/login        (JSON: username, password, udid)
/// - POST /api/v1/auth/logout          (Bearer)
/// - POST /api/v1/auth/change-password (Bearer + JSON: old_password, new_password)
/// - POST /api/v1/auth/redeem          (Bearer + JSON: code)
/// - GET  /api/v1/auth/me           (Bearer)
/// - POST /api/v1/overwrite-plan    (Bearer + JSON: source_paths, target_paths, ...)
/// - POST /api/v1/convert-header    (Bearer + multipart/form-data: mode, password?, file?)
/// - POST /api/v1/merge-plan        (Bearer + multipart/form-data: file?, config_json?)
///
/// Timeout mặc định cho request là 60 giây.
final class APIService {
    static let shared = APIService()

    /// Base URL mặc định của Totorox backend (ẩn bằng XOR). Ghi đè khi machine có server riêng.
    static let defaultBaseURL = URL(string: ObfuscatedStrings.baseURL)!

    /// Khoá `UserDefaults` lưu base URL động do người dùng cấu hình.
    static let baseURLDefaultsKey = "totorox.api.baseURL"

    /// Giới hạn tổng kích thước upload cho `convert-header` (khớp mặc định 100 MB của server).
    static let maximumUploadBytes: Int64 = 100 * 1024 * 1024

    /// Giới hạn cho request `merge-plan` đơn lẻ không chia mảnh (dưới trần 100 MB của Cloudflare).
    static let maximumSingleMergeUploadBytes: Int64 = 92 * 1024 * 1024

    /// Tổng giới hạn gói upload khi chia mảnh qua `/api/v1/merge-plan/chunks` (khớp 500 MB của server).
    static let maximumMergeBundleBytes: Int64 = 500 * 1024 * 1024

    /// Kích thước mỗi mảnh khi chia nhỏ upload `config_bundle.zip` (4 MiB: dưới trần 8 MiB của server & 100 MB của Cloudflare).
    static let mergeChunkBytes: Int = 4 * 1024 * 1024

    /// Ngưỡng tối đa ưu tiên upload từ `Data` trong bộ nhớ (tránh bug chậm `fromFile:` trên một số bản CFNetwork).
    private static let directMemoryUploadLimit: Int64 = 16 * 1024 * 1024

    /// Timeout cho request metadata thông thường.
    static let requestTimeout: TimeInterval = 60

    /// Timeout cho `merge-plan` — server phải chạy toàn bộ pipeline UnityFS/MSES/HeroSkin.
    static let mergeTimeout: TimeInterval = 300

    /// Delegate kiểm tra SSL Pinning (SPKI SHA-256) cho `api.totorox.io.vn`.
    private static let pinningDelegate = SSLPinningDelegate()

    /// Session mặc định: timeout theo từng request, bật SSL Pinning cho `api.totorox.io.vn`.
    static let defaultSession: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.timeoutIntervalForResource = mergeTimeout
        return URLSession(configuration: configuration, delegate: pinningDelegate, delegateQueue: nil)
    }()

    private let session: URLSession
    private(set) var baseURL: URL

    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }()

    static func resolveMediaURL(_ raw: String?) -> URL? {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("/") {
            return URL(string: trimmed, relativeTo: shared.baseURL)?.absoluteURL
        }
        if let direct = URL(string: trimmed), direct.scheme != nil {
            return direct
        }
        return URL(string: trimmed, relativeTo: shared.baseURL)?.absoluteURL
    }

    /// - Parameter baseURL: `nil` luôn trỏ cố định về `https://api.totorox.io.vn`.
    init(baseURL: URL? = nil, session: URLSession = APIService.defaultSession) {
        if baseURL == nil {
            UserDefaults.standard.removeObject(forKey: APIService.baseURLDefaultsKey)
        }
        self.baseURL = baseURL ?? APIService.defaultBaseURL
        self.session = session
    }

    /// Chuẩn hoá chuỗi URL: bỏ khoảng trắng, thêm `https://` nếu thiếu scheme
    /// và tự động cắt bỏ mọi dấu `/` thừa ở cuối.
    static func normalizedBaseURL(from raw: String) -> URL? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.contains("://") {
            trimmed = "https://" + trimmed
        }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        guard let url = URL(string: trimmed),
              let host = url.host,
              !host.isEmpty,
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }
        return url
    }

    /// Endpoint cố định luôn dùng `defaultBaseURL` (`https://api.totorox.io.vn`).
    static var storedBaseURL: URL? {
        nil
    }

    /// URL Safari `.mobileconfig` để xác minh UDID phần cứng thật qua Apple OTA.
    func deviceProfileURL(username: String, claim: String? = nil) -> URL? {
        let cleanUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUser.isEmpty,
              var components = URLComponents(
                  url: baseURL.appendingPathComponent(ObfuscatedStrings.deviceProfile),
                  resolvingAgainstBaseURL: false
              ) else {
            return nil
        }
        var items = [URLQueryItem(name: "username", value: cleanUser)]
        if let cleanClaim = claim?.trimmingCharacters(in: .whitespacesAndNewlines), !cleanClaim.isEmpty {
            items.append(URLQueryItem(name: "claim", value: cleanClaim))
        }
        components.queryItems = items
        return components.url
    }

    /// Lấy UDID đã xác minh qua Apple OTA bằng `claim` token một lần (không phụ thuộc URL scheme).
    func claimDeviceUDID(
        claim: String,
        token: String,
        hwid: String
    ) async -> Result<String?, APIServiceError> {
        let cleanClaim = claim.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanClaim.isEmpty,
              var components = URLComponents(
                  url: baseURL.appendingPathComponent("api/v1/device/claim"),
                  resolvingAgainstBaseURL: false
              ) else {
            return .success(nil)
        }
        components.queryItems = [URLQueryItem(name: "claim", value: cleanClaim)]
        guard let url = components.url else { return .success(nil) }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        applyAuthHeaders(to: &request, token: token, hwid: hwid)
        signRequest(&request)

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failure(.invalidResponse)
            }
            guard (200..<300).contains(http.statusCode) else {
                let msg = Self.errorMessage(from: data)
                if http.statusCode == 401 {
                    notifyUnauthorized(msg)
                }
                return .failure(.serverRejected(status: http.statusCode, message: msg))
            }
            struct ClaimResponse: Decodable {
                let ok: Bool
                let udid: String?
            }
            let decoded = try parseJSON(ClaimResponse.self, from: data)
            let cleanUDID = decoded.udid?.trimmingCharacters(in: .whitespacesAndNewlines)
            return .success((decoded.ok && cleanUDID?.isEmpty == false) ? cleanUDID : nil)
        } catch {
            return .failure(Self.failure(from: error))
        }
    }

    /// Giữ API tương thích nội bộ nhưng luôn cố định về `defaultBaseURL`.
    func resetBaseURL() {
        UserDefaults.standard.removeObject(forKey: APIService.baseURLDefaultsKey)
        baseURL = APIService.defaultBaseURL
    }

    // MARK: - License

    static let sessionUnauthorizedNotification = Notification.Name("totorox.api.sessionUnauthorized")
    static let userProfileUpdatedNotification = Notification.Name("totorox.api.userProfileUpdated")
    static let featureAccessDeniedNotification = Notification.Name("totorox.api.featureAccessDenied")
    static let featureUsageChangedNotification = Notification.Name("totorox.api.featureUsageChanged")

    // MARK: - Auth & Redeem Endpoints

    func register(
        username: String,
        password: String,
        udid: String
    ) async -> Result<AuthSessionResponse, APIServiceError> {
        let body = AuthCredentialsRequest(username: username, password: password, udid: udid)
        return await postJSON(ObfuscatedStrings.authRegister, body: body)
    }

    func login(
        username: String,
        password: String,
        udid: String
    ) async -> Result<AuthSessionResponse, APIServiceError> {
        let body = AuthCredentialsRequest(username: username, password: password, udid: udid)
        return await postJSON(ObfuscatedStrings.authLogin, body: body)
    }

    func logout(token: String, hwid: String) async {
        guard !token.isEmpty else { return }
        var request = URLRequest(url: baseURL.appendingPathComponent(ObfuscatedStrings.authLogout))
        request.httpMethod = "POST"
        applyAuthHeaders(to: &request, token: token, hwid: hwid)
        signRequest(&request)
        _ = try? await session.data(for: request)
    }

    func changePassword(
        oldPassword: String,
        newPassword: String,
        token: String,
        hwid: String
    ) async -> Result<ChangePasswordResponse, APIServiceError> {
        let body = ChangePasswordRequest(oldPassword: oldPassword, newPassword: newPassword)
        let result: Result<ChangePasswordResponse, APIServiceError> = await postJSON(
            ObfuscatedStrings.authChangePassword,
            body: body,
            token: token,
            hwid: hwid
        )
        if case .success(let response) = result {
            notifyUserProfileUpdated(response.user)
        }
        return result
    }

    func createTelegramLinkToken(
        password: String,
        token: String,
        hwid: String
    ) async -> Result<TelegramLinkTokenResponse, APIServiceError> {
        let body = TelegramPasswordConfirmRequest(password: password)
        return await postJSON(
            "api/v1/auth/telegram/link-token",
            body: body,
            token: token,
            hwid: hwid
        )
    }

    func unlinkTelegram(
        password: String,
        token: String,
        hwid: String
    ) async -> Result<TelegramUnlinkResponse, APIServiceError> {
        let body = TelegramPasswordConfirmRequest(password: password)
        let result: Result<TelegramUnlinkResponse, APIServiceError> = await postJSON(
            "api/v1/auth/telegram/unlink",
            body: body,
            token: token,
            hwid: hwid
        )
        if case .success(let response) = result {
            notifyUserProfileUpdated(response.user)
        }
        return result
    }

    func redeem(
        code: String,
        token: String,
        hwid: String
    ) async -> Result<RedeemCodeResponse, APIServiceError> {
        let body = RedeemCodeRequest(code: code, udid: hwid.isEmpty ? nil : hwid)
        let result: Result<RedeemCodeResponse, APIServiceError> = await postJSON(
            ObfuscatedStrings.authRedeem,
            body: body,
            token: token,
            hwid: hwid
        )
        if case .success(let response) = result {
            notifyUserProfileUpdated(response.user)
        }
        return result
    }

    func purchasePlan(
        packageId: String = "plan_30d",
        token: String,
        hwid: String
    ) async -> Result<PurchasePlanResponse, APIServiceError> {
        let body = PurchasePlanRequest(
            packageId: packageId,
            udid: hwid.isEmpty ? nil : hwid
        )
        let result: Result<PurchasePlanResponse, APIServiceError> = await postJSON(
            "api/v1/auth/purchase-plan",
            body: body,
            token: token,
            hwid: hwid
        )
        if case .success(let response) = result {
            notifyUserProfileUpdated(response.user)
        }
        return result
    }

    func fetchMe(
        token: String,
        hwid: String
    ) async -> Result<UserMeResponse, APIServiceError> {
        var request = URLRequest(url: baseURL.appendingPathComponent(ObfuscatedStrings.authMe))
        request.httpMethod = "GET"
        applyAuthHeaders(to: &request, token: token, hwid: hwid)
        signRequest(&request)

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failure(.invalidResponse)
            }
            guard (200..<300).contains(http.statusCode) else {
                let msg = Self.errorMessage(from: data)
                if http.statusCode == 401 {
                    notifyUnauthorized(msg, notice: http.value(forHTTPHeaderField: "X-Totorox-Session-Notice"))
                }
                return .failure(.serverRejected(status: http.statusCode, message: msg))
            }
            let decoded = try parseJSON(UserMeResponse.self, from: data)
            notifyUserProfileUpdated(decoded.user)
            return .success(decoded)
        } catch {
            return .failure(Self.failure(from: error))
        }
    }

    // MARK: - Overwrite-plan

    func overwritePlan(
        _ payload: OverwritePlanRequest,
        token: String,
        hwid: String
    ) async -> Result<OverwritePlanResponse, APIServiceError> {
        let effectivePayload = (payload.udid == nil && !hwid.isEmpty)
            ? OverwritePlanRequest(
                sourcePaths: payload.sourcePaths,
                targetPaths: payload.targetPaths,
                targetBundleId: payload.targetBundleId,
                targetSubfolder: payload.targetSubfolder,
                sourceSizes: payload.sourceSizes,
                udid: hwid
            )
            : payload
        let result: Result<OverwritePlanResponse, APIServiceError> = await postJSON(
            ObfuscatedStrings.overwritePlan,
            body: effectivePayload,
            token: token,
            hwid: hwid
        )
        if case .success(let resp) = result, let user = resp.user {
            notifyUserProfileUpdated(user)
        }
        return result
    }

    // MARK: - Convert-header

    func convertHeader(
        fileURL: URL?,
        mode: String,
        password: String?,
        token: String,
        hwid: String,
        intent: String? = nil,
        packageId: String? = nil,
        envelopeJSON: String? = nil
    ) async -> Result<ConvertHeaderResponse, APIServiceError> {
        let path = ObfuscatedStrings.convertHeader
        do {
            var fields = [
                "mode": mode,
                "password": password ?? "",
            ]
            if !hwid.isEmpty {
                fields["udid"] = hwid
            }
            if let intent, !intent.isEmpty {
                fields["intent"] = intent
            }
            if let packageId, !packageId.isEmpty {
                fields["package_id"] = packageId
            }
            if let envelopeJSON, !envelopeJSON.isEmpty {
                fields["envelope_json"] = envelopeJSON
            }
            let body = try buildMultipartBody(
                fields: fields,
                fileURLs: fileURL.map { [$0] } ?? [],
                fileFieldName: "file"
            )

            var request = URLRequest(url: baseURL.appendingPathComponent(path))
            request.httpMethod = "POST"
            request.setValue(
                "multipart/form-data; boundary=\(body.boundary)",
                forHTTPHeaderField: "Content-Type"
            )
            applyAuthHeaders(to: &request, token: token, hwid: hwid)
            signRequest(&request)

            let (data, response) = try await upload(request, body: body)
            guard let http = response as? HTTPURLResponse else {
                return .failure(.invalidResponse)
            }
            guard (200..<300).contains(http.statusCode) else {
                let msg = Self.errorMessage(from: data)
                handleHTTPErrorStatus(http, message: msg)
                return .failure(.serverRejected(status: http.statusCode, message: msg))
            }

            let raw = try parseJSON(ConvertHeaderResponseBody.self, from: data)
            if let user = raw.user {
                notifyUserProfileUpdated(user)
            }
            return .success(ConvertHeaderResponse(
                ok: raw.ok,
                mode: raw.mode,
                passwordProtected: raw.passwordProtected,
                header: raw.header,
                toc: raw.toc,
                note: raw.note,
                acceptedBytes: raw.acceptedBytes,
                contentKeyB64: raw.contentKeyB64,
                keyFingerprint: raw.keyFingerprint,
                keyMode: raw.keyMode,
                isPasswordProtected: raw.isPasswordProtected,
                serverWrappedKeyB64: raw.serverWrappedKeyB64,
                packageBytesB64: raw.packageBytesB64,
                payloadBytesB64: raw.payloadBytesB64,
                zipBytesB64: raw.zipBytesB64,
                packageId: raw.packageId,
                schemaVersion: raw.schemaVersion,
                kdfSaltB64: raw.kdfSaltB64,
                kdfIterations: raw.kdfIterations,
                wrappedContentKeyB64: raw.wrappedContentKeyB64,
                publicContentKeyB64: raw.publicContentKeyB64,
                user: raw.user
            ))
        } catch {
            return .failure(Self.failure(from: error))
        }
    }

    // MARK: - Merge-plan

    func mergePlan(
        fileURL: URL?,
        configJSON: String?,
        token: String,
        hwid: String
    ) async -> Result<MergePlanResponse, APIServiceError> {
        let path = ObfuscatedStrings.mergePlan
        do {
            if let fileURL,
               let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize),
               Int64(size) > APIService.maximumSingleMergeUploadBytes {
                return .failure(.payloadTooLarge)
            }

            var fields = [
                "config_json": configJSON ?? "{}",
            ]
            if !hwid.isEmpty {
                fields["udid"] = hwid
            }
            let body = try buildMultipartBody(
                fields: fields,
                fileURLs: fileURL.map { [$0] } ?? [],
                fileFieldName: "file"
            )

            var request = URLRequest(url: baseURL.appendingPathComponent(path))
            request.httpMethod = "POST"
            request.setValue(
                "multipart/form-data; boundary=\(body.boundary)",
                forHTTPHeaderField: "Content-Type"
            )
            applyAuthHeaders(to: &request, token: token, hwid: hwid)
            request.timeoutInterval = APIService.mergeTimeout
            signRequest(&request)

            let (data, response) = try await upload(request, body: body)
            guard let http = response as? HTTPURLResponse else {
                return .failure(.invalidResponse)
            }
            guard (200..<300).contains(http.statusCode) else {
                let msg = Self.errorMessage(from: data)
                handleHTTPErrorStatus(http, message: msg)
                return .failure(.serverRejected(status: http.statusCode, message: msg))
            }

            let raw = try parseJSON(MergePlanResponseBody.self, from: data)
            if let user = raw.user {
                notifyUserProfileUpdated(user)
            }
            return .success(MergePlanResponse(
                ok: raw.ok,
                acceptedBytes: raw.acceptedBytes,
                mergePlan: raw.mergePlan,
                configFiles: raw.configFiles,
                zipBytesB64: raw.zipBytesB64,
                note: raw.note,
                user: raw.user
            ))
        } catch {
            return .failure(Self.failure(from: error))
        }
    }

    enum MergeQueueStage: Sendable {
        case uploadingChunk(index: Int, total: Int)
        case queued(position: Int, queueLength: Int)
        case processing
        case downloadingResult
    }

    enum MergeTransferProgress: Sendable {
        case uploading(sentBytes: Int64, totalBytes: Int64, chunkIndex: Int?, totalChunks: Int?)
        case downloadingResult(receivedBytes: Int64, expectedBytes: Int64)
    }

    /// Gửi tác vụ gộp vào hàng đợi bất đồng bộ trên server rồi poll trạng thái tới khi xong,
    /// giúp miễn nhiễm hoàn toàn giới hạn timeout 100s của Cloudflare và tải thẳng binary ZIP.
    /// Khi `config_bundle.zip` > 4 MiB, tự động chia thành các mảnh 4 MiB (upload trực tiếp từ Data,
    /// tránh bug `fromFile:` chậm trên iOS) kèm retry từng mảnh.
    func mergePlanWithQueue(
        fileURL: URL?,
        configJSON: String?,
        token: String,
        hwid: String,
        gateID: String? = nil,
        onTransferProgress: (@Sendable (MergeTransferProgress) -> Void)? = nil,
        onStage: @escaping @Sendable (MergeQueueStage) -> Void
    ) async -> Result<MergePlanExecutionResult, APIServiceError> {
        let submitPath = ObfuscatedStrings.mergePlanJobs
        do {
            var fileSize: Int64 = 0
            if let fileURL,
               let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) {
                fileSize = Int64(size)
                if fileSize > APIService.maximumMergeBundleBytes {
                    return .failure(.payloadTooLarge)
                }
            }

            var fields = [
                "config_json": configJSON ?? "{}",
            ]
            if !hwid.isEmpty {
                fields["udid"] = hwid
            }

            var attachedFileURL: URL? = fileURL
            if let fileURL, fileSize > Int64(APIService.mergeChunkBytes) {
                let uploadID = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
                switch await uploadMergeChunks(
                    fileURL: fileURL,
                    fileSize: fileSize,
                    uploadID: uploadID,
                    token: token,
                    hwid: hwid,
                    onByteProgress: { sent, total, chunkIdx, totalChunks in
                        onTransferProgress?(.uploading(
                            sentBytes: sent,
                            totalBytes: total,
                            chunkIndex: chunkIdx,
                            totalChunks: totalChunks
                        ))
                    },
                    onStage: onStage
                ) {
                case .success(let totalChunks):
                    if let totalChunks {
                        fields["upload_id"] = uploadID
                        fields["total_chunks"] = String(totalChunks)
                        attachedFileURL = nil
                    }
                case .failure(let err):
                    return .failure(err)
                }
            }
            if attachedFileURL != nil, fileSize > APIService.maximumSingleMergeUploadBytes {
                return .failure(.payloadTooLarge)
            }

            let body = try buildMultipartBody(
                fields: fields,
                fileURLs: attachedFileURL.map { [$0] } ?? [],
                fileFieldName: "file"
            )

            var submitReq = URLRequest(url: baseURL.appendingPathComponent(submitPath))
            submitReq.httpMethod = "POST"
            submitReq.setValue(
                "multipart/form-data; boundary=\(body.boundary)",
                forHTTPHeaderField: "Content-Type"
            )
            applyAuthHeaders(to: &submitReq, token: token, hwid: hwid)
            if let cleanGate = gateID?.trimmingCharacters(in: .whitespacesAndNewlines), !cleanGate.isEmpty {
                submitReq.setValue(cleanGate, forHTTPHeaderField: "X-Catalog-Gate")
            }
            submitReq.timeoutInterval = APIService.mergeTimeout
            signRequest(&submitReq)

            var trackedSubmitProgress: (@Sendable (Int64, Int64) -> Void)? = nil
            if attachedFileURL != nil, let transferHandler = onTransferProgress {
                let capturedSize = fileSize
                trackedSubmitProgress = { @Sendable sent, total in
                    let effectiveTotal = total > 0 ? total : capturedSize
                    transferHandler(.uploading(
                        sentBytes: sent,
                        totalBytes: effectiveTotal,
                        chunkIndex: nil,
                        totalChunks: nil
                    ))
                }
            }

            let (submitData, submitResp) = try await upload(submitReq, body: body, onProgress: trackedSubmitProgress)
            guard let submitHTTP = submitResp as? HTTPURLResponse else {
                return .failure(.invalidResponse)
            }
            if submitHTTP.statusCode == 404 {
                switch await mergePlan(fileURL: fileURL, configJSON: configJSON, token: token, hwid: hwid) {
                case .success(let legacy):
                    return .success(MergePlanExecutionResult(response: legacy, resultBundleData: nil))
                case .failure(let err):
                    return .failure(err)
                }
            }
            guard (200..<300).contains(submitHTTP.statusCode) else {
                let msg = Self.errorMessage(from: submitData)
                handleHTTPErrorStatus(submitHTTP, message: msg)
                return .failure(.serverRejected(status: submitHTTP.statusCode, message: msg))
            }

            let submitted = try parseJSON(MergeJobSubmitBody.self, from: submitData)
            guard submitted.ok, !submitted.jobId.isEmpty else {
                return .failure(.invalidResponse)
            }

            let initialPos = max(1, submitted.position ?? 1)
            let initialQLen = max(initialPos, submitted.queueLength ?? initialPos)
            if submitted.status == "processing" {
                onStage(.processing)
            } else {
                onStage(.queued(position: initialPos, queueLength: initialQLen))
            }

            let pollIntervalNs = UInt64(max(800, submitted.pollIntervalMs ?? 1500)) * 1_000_000
            let deadline = Date().addingTimeInterval(600)
            var transientFailures = 0

            while Date() < deadline {
                try await Task.sleep(nanoseconds: pollIntervalNs)

                switch await fetchMergeJobStatus(jobID: submitted.jobId, token: token, hwid: hwid) {
                case .success(let statusBody):
                    transientFailures = 0
                    switch statusBody.status {
                    case "queued":
                        onStage(.queued(
                            position: max(1, statusBody.position ?? 1),
                            queueLength: max(1, statusBody.queueLength ?? 1)
                        ))
                    case "processing":
                        onStage(.processing)
                    case "failed":
                        return .failure(.serverRejected(
                            status: statusBody.errorCode ?? 400,
                            message: statusBody.detail
                        ))
                    case "done":
                        var bundleData: Data? = nil
                        if statusBody.hasResultZip == true {
                            onStage(.downloadingResult)
                            switch await downloadMergeJobResult(
                                jobID: submitted.jobId,
                                token: token,
                                hwid: hwid,
                                onProgress: { received, expected in
                                    onTransferProgress?(.downloadingResult(
                                        receivedBytes: received,
                                        expectedBytes: expected
                                    ))
                                }
                            ) {
                            case .success(let raw):
                                bundleData = raw
                            case .failure(let err):
                                return .failure(err)
                            }
                        }
                        if let user = statusBody.user {
                            notifyUserProfileUpdated(user)
                        }
                        let response = MergePlanResponse(
                            ok: statusBody.ok,
                            acceptedBytes: statusBody.acceptedBytes ?? 0,
                            mergePlan: statusBody.mergePlan,
                            configFiles: statusBody.configFiles,
                            zipBytesB64: statusBody.zipBytesB64,
                            note: statusBody.note,
                            user: statusBody.user
                        )
                        return .success(MergePlanExecutionResult(response: response, resultBundleData: bundleData))
                    default:
                        return .failure(.invalidResponse)
                    }
                case .failure(let err):
                    if case .transport = err, transientFailures < 5 {
                        transientFailures += 1
                        continue
                    }
                    return .failure(err)
                }
            }

            return .failure(.transport("Quá thời gian chờ máy chủ xử lý tác vụ gộp."))
        } catch {
            return .failure(Self.failure(from: error))
        }
    }

    private func fetchMergeJobStatus(
        jobID: String,
        token: String,
        hwid: String
    ) async -> Result<MergeJobStatusBody, APIServiceError> {
        var components = URLComponents(
            url: baseURL.appendingPathComponent(ObfuscatedStrings.mergePlanJobs),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [URLQueryItem(name: "job_id", value: jobID)]
        guard let url = components?.url else {
            return .failure(.invalidConfiguration)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        applyAuthHeaders(to: &request, token: token, hwid: hwid)
        signRequest(&request)
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failure(.invalidResponse)
            }
            guard (200..<300).contains(http.statusCode) else {
                let msg = Self.errorMessage(from: data)
                handleHTTPErrorStatus(http, message: msg)
                return .failure(.serverRejected(status: http.statusCode, message: msg))
            }
            return .success(try parseJSON(MergeJobStatusBody.self, from: data))
        } catch {
            return .failure(Self.failure(from: error))
        }
    }

    private func downloadMergeJobResult(
        jobID: String,
        token: String,
        hwid: String,
        onProgress: (@Sendable (Int64, Int64) -> Void)? = nil
    ) async -> Result<Data, APIServiceError> {
        var components = URLComponents(
            url: baseURL.appendingPathComponent(ObfuscatedStrings.mergePlanJobResult),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [URLQueryItem(name: "job_id", value: jobID)]
        guard let url = components?.url else {
            return .failure(.invalidConfiguration)
        }
        var lastError: APIServiceError = .invalidResponse
        for attempt in 0..<2 {
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            applyAuthHeaders(to: &request, token: token, hwid: hwid)
            request.timeoutInterval = APIService.mergeTimeout
            signRequest(&request)
            switch await downloadToTemporaryFile(request: request, expectedBytes: 0, onProgress: onProgress) {
            case .success(let tempURL):
                defer { try? FileManager.default.removeItem(at: tempURL) }
                do {
                    let data = try Data(contentsOf: tempURL)
                    return .success(data)
                } catch {
                    return .failure(.ioFailure(error.localizedDescription))
                }
            case .failure(let err):
                if case .serverRejected = err {
                    return .failure(err)
                }
                lastError = err
                if attempt == 0 {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
            }
        }
        return .failure(lastError)
    }

    private func uploadMergeChunks(
        fileURL: URL,
        fileSize: Int64,
        uploadID: String,
        token: String,
        hwid: String,
        onByteProgress: (@Sendable (_ sentBytes: Int64, _ totalBytes: Int64, _ chunkIndex: Int, _ totalChunks: Int) -> Void)? = nil,
        onStage: @escaping @Sendable (MergeQueueStage) -> Void
    ) async -> Result<Int?, APIServiceError> {
        let chunkSize = APIService.mergeChunkBytes
        let totalChunks = Int((fileSize + Int64(chunkSize) - 1) / Int64(chunkSize))
        guard totalChunks > 0 else { return .success(nil) }

        let hasScope = fileURL.startAccessingSecurityScopedResource()
        defer {
            if hasScope { fileURL.stopAccessingSecurityScopedResource() }
        }

        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: fileURL)
        } catch {
            return .failure(.ioFailure(error.localizedDescription))
        }
        defer { try? handle.close() }

        let chunksPath = ObfuscatedStrings.mergePlanChunks
        var completedBytesBeforeChunk: Int64 = 0
        for index in 0..<totalChunks {
            let chunkData: Data
            do {
                chunkData = try handle.read(upToCount: chunkSize) ?? Data()
            } catch {
                return .failure(.ioFailure(error.localizedDescription))
            }
            guard !chunkData.isEmpty else { break }

            let chunkByteLen = Int64(chunkData.count)
            let baseBytes = completedBytesBeforeChunk
            onStage(.uploadingChunk(index: index + 1, total: totalChunks))
            onByteProgress?(baseBytes, fileSize, index + 1, totalChunks)

            let boundary = "Totorox-\(UUID().uuidString)"
            var payload = Data()
            let fields: [(String, String)] = [
                ("upload_id", uploadID),
                ("chunk_index", String(index)),
                ("total_chunks", String(totalChunks)),
                ("udid", hwid),
            ]
            for (name, value) in fields where !value.isEmpty {
                payload.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
            }
            payload.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"chunk\"; filename=\"part_\(index).bin\"\r\nContent-Type: application/octet-stream\r\n\r\n".utf8))
            payload.append(chunkData)
            payload.append(Data("\r\n--\(boundary)--\r\n".utf8))

            var sent = false
            var lastError: APIServiceError = .invalidResponse
            for attempt in 0..<3 {
                var request = URLRequest(url: baseURL.appendingPathComponent(chunksPath))
                request.httpMethod = "POST"
                request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
                applyAuthHeaders(to: &request, token: token, hwid: hwid)
                request.timeoutInterval = 180
                signRequest(&request)

                var chunkUploadProgress: (@Sendable (Int64, Int64) -> Void)? = nil
                if let reporter = onByteProgress {
                    let capturedChunkIndex = index + 1
                    chunkUploadProgress = { @Sendable chunkSent, chunkExpected in
                        let frac = chunkExpected > 0
                            ? min(max(Double(chunkSent) / Double(chunkExpected), 0.0), 1.0)
                            : 0.0
                        let mapped = min(fileSize, baseBytes + Int64(Double(chunkByteLen) * frac))
                        reporter(mapped, fileSize, capturedChunkIndex, totalChunks)
                    }
                }

                do {
                    let (data, response) = try await upload(
                        request,
                        body: MultipartBody(boundary: boundary, fileURL: nil, data: payload),
                        onProgress: chunkUploadProgress
                    )
                    guard let http = response as? HTTPURLResponse else {
                        lastError = .invalidResponse
                        continue
                    }
                    if http.statusCode == 404 {
                        // Server chưa bật chunked upload -> fallback về luồng gửi thẳng 1 cục.
                        return .success(nil)
                    }
                    guard (200..<300).contains(http.statusCode) else {
                        let msg = Self.errorMessage(from: data)
                        if http.statusCode == 401 {
                            notifyUnauthorized(msg)
                        }
                        return .failure(.serverRejected(status: http.statusCode, message: msg))
                    }
                    sent = true
                    break
                } catch {
                    lastError = Self.failure(from: error)
                    if attempt < 2 {
                        try? await Task.sleep(nanoseconds: 800_000_000)
                    }
                }
            }
            if !sent {
                return .failure(lastError)
            }
            completedBytesBeforeChunk = min(fileSize, baseBytes + chunkByteLen)
            onByteProgress?(completedBytesBeforeChunk, fileSize, index + 1, totalChunks)
        }
        return .success(totalChunks)
    }

    // MARK: - JSON + Auth Helpers

    private func postJSON<Req: Encodable, Res: Decodable>(
        _ path: String,
        body: Req,
        token: String? = nil,
        hwid: String? = nil
    ) async -> Result<Res, APIServiceError> {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token, !token.isEmpty {
            applyAuthHeaders(to: &request, token: token, hwid: hwid ?? "")
        } else {
            request.timeoutInterval = APIService.requestTimeout
            if #available(iOS 14.5, *) {
                request.assumesHTTP3Capable = false
            }
        }
        signRequest(&request)
        do {
            request.httpBody = try JSONEncoder().encode(body)
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failure(.invalidResponse)
            }
            guard (200..<300).contains(http.statusCode) else {
                let msg = Self.errorMessage(from: data)
                if token != nil, http.statusCode == 401 {
                    notifyUnauthorized(msg, notice: http.value(forHTTPHeaderField: "X-Totorox-Session-Notice"))
                }
                return .failure(.serverRejected(status: http.statusCode, message: msg))
            }
            return .success(try parseJSON(Res.self, from: data))
        } catch {
            return .failure(Self.failure(from: error))
        }
    }

    private func sendJSON<Res: Decodable>(
        url: URL,
        method: String,
        token: String,
        hwid: String,
        bodyData: Data? = nil,
        timeout: TimeInterval = APIService.requestTimeout
    ) async -> Result<Res, APIServiceError> {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if bodyData != nil {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        applyAuthHeaders(to: &request, token: token, hwid: hwid)
        signRequest(&request)
        do {
            if let bodyData {
                request.httpBody = bodyData
            }
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failure(.invalidResponse)
            }
            guard (200..<300).contains(http.statusCode) else {
                let msg = Self.errorMessage(from: data)
                handleHTTPErrorStatus(http, message: msg)
                return .failure(.serverRejected(status: http.statusCode, message: msg))
            }
            return .success(try parseJSON(Res.self, from: data))
        } catch {
            return .failure(Self.failure(from: error))
        }
    }

    private func applyAuthHeaders(to request: inout URLRequest, token: String, hwid: String) {
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if !hwid.isEmpty {
            request.setValue(hwid, forHTTPHeaderField: "X-HWID")
        }
        // Build number (CFBundleVersion) để server chặn bản IPA cũ (426).
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        request.setValue(build, forHTTPHeaderField: "X-App-Build")
        request.timeoutInterval = APIService.requestTimeout
        if #available(iOS 14.5, *) {
            request.assumesHTTP3Capable = false
        }
    }

    // MARK: - HMAC-SHA256 Request Signing

    private static let hmacMaskBytes: [UInt8] = [
        0x46, 0xdf, 0xaf, 0x0b, 0x94, 0xcc, 0x07, 0x07, 0x9b, 0x7e, 0x5e, 0x77,
        0x0a, 0x65, 0xff, 0x05, 0xf0, 0x4d, 0x5a, 0x57, 0xbd, 0xe0, 0x86, 0x2c,
        0xfe, 0x4e, 0x3f, 0x19, 0x45, 0x4f, 0x5c, 0x5a, 0xb1, 0x02, 0x89, 0x0e,
        0x05, 0x1e, 0x54, 0xad, 0xa0, 0xc3, 0x4c, 0x77, 0xb2, 0x4b, 0x16, 0x27
    ]

    private static let hmacXordBytes: [UInt8] = [
        0x22, 0xef, 0xcd, 0x39, 0xa0, 0xf8, 0x31, 0x35, 0xa3, 0x1c, 0x6a, 0x13,
        0x69, 0x52, 0xc7, 0x60, 0x94, 0x7d, 0x3c, 0x33, 0x8a, 0xd0, 0xbf, 0x1b,
        0x98, 0x7f, 0x07, 0x21, 0x26, 0x2d, 0x6d, 0x3e, 0xd2, 0x63, 0xbe, 0x6d,
        0x30, 0x7c, 0x6c, 0x9b, 0x94, 0xf7, 0x2f, 0x16, 0x8a, 0x7f, 0x72, 0x15
    ]

    static func hmacSecretData() -> Data {
        var out = [UInt8]()
        out.reserveCapacity(hmacMaskBytes.count)
        for (m, x) in zip(hmacMaskBytes, hmacXordBytes) {
            out.append(m ^ x)
        }
        return Data(out)
    }

    static func computeHMACSignature(
        method: String,
        path: String,
        timestamp: String,
        nonce: String,
        hwid: String = "",
        authorization: String = ""
    ) -> String {
        let canonical = [
            method.uppercased(),
            path,
            timestamp.trimmingCharacters(in: .whitespacesAndNewlines),
            nonce.trimmingCharacters(in: .whitespacesAndNewlines),
            hwid.trimmingCharacters(in: .whitespacesAndNewlines),
            authorization.trimmingCharacters(in: .whitespacesAndNewlines)
        ].joined(separator: "\n")
        let key = SymmetricKey(data: hmacSecretData())
        let mac = HMAC<SHA256>.authenticationCode(for: Data(canonical.utf8), using: key)
        return mac.map { String(format: "%02x", $0) }.joined()
    }

    private func signRequest(
        _ request: inout URLRequest,
        now: Date = Date(),
        nonce: String = UUID().uuidString.lowercased()
    ) {
        let method = (request.httpMethod ?? "GET").uppercased()
        let rawPath = request.url?.path ?? ""
        let path = rawPath.isEmpty ? "/" : rawPath
        let timestamp = String(Int(now.timeIntervalSince1970))
        let hwid = request.value(forHTTPHeaderField: "X-HWID") ?? ""
        let auth = request.value(forHTTPHeaderField: "Authorization") ?? ""
        let signature = Self.computeHMACSignature(
            method: method,
            path: path,
            timestamp: timestamp,
            nonce: nonce,
            hwid: hwid,
            authorization: auth
        )
        // Đảm bảo mọi request ký HMAC đều gửi kèm build number (chặn bản IPA cũ).
        if request.value(forHTTPHeaderField: "X-App-Build") == nil {
            let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
            request.setValue(build, forHTTPHeaderField: "X-App-Build")
        }
        request.setValue(timestamp, forHTTPHeaderField: "X-Timestamp")
        request.setValue(nonce, forHTTPHeaderField: "X-Nonce")
        request.setValue(signature, forHTTPHeaderField: "X-Signature")
    }

    private func handleHTTPErrorStatus(_ http: HTTPURLResponse, message: String?) {
        if http.statusCode == 401 {
            notifyUnauthorized(
                message,
                notice: http.value(forHTTPHeaderField: "X-Totorox-Session-Notice")
            )
            return
        }
        if http.statusCode == 403,
           let lockedKey = http.value(forHTTPHeaderField: "X-Totorox-Feature-Locked"),
           !lockedKey.isEmpty {
            let reason = http.value(forHTTPHeaderField: "X-Totorox-Feature-Reason") ?? ""
            DispatchQueue.main.async {
                NotificationCenter.default.post(
                    name: APIService.featureAccessDeniedNotification,
                    object: lockedKey,
                    userInfo: ["reason": reason, "message": message ?? ""]
                )
            }
        }
    }

    private func notifyUnauthorized(_ message: String?, notice: String? = nil) {
        DispatchQueue.main.async {
            var userInfo: [AnyHashable: Any] = [:]
            if let notice, !notice.isEmpty {
                userInfo["notice"] = notice
            }
            NotificationCenter.default.post(
                name: APIService.sessionUnauthorizedNotification,
                object: message,
                userInfo: userInfo.isEmpty ? nil : userInfo
            )
        }
    }

    private func notifyUserProfileUpdated(_ user: UserProfile) {
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: APIService.userProfileUpdatedNotification,
                object: user
            )
        }
    }

    // MARK: - Multipart builder (nhẹ, dùng cho 1-2 file nhỏ)

    /// Body multipart: `fileURL` là bản ghi tạm dùng cho upload streaming;
    /// nếu ghi tệp thất bại thì `data` giữ body trong bộ nhớ làm phương án dự phòng.
    private struct MultipartBody {
        let boundary: String
        let fileURL: URL?
        let data: Data
    }

    private func writeMultipart(
        fields: [String: String],
        fileURLs: [URL],
        fileFieldName: String,
        boundary: String,
        emit: (Data) throws -> Void,
        emitFile: (URL) throws -> Void
    ) throws {
        for (name, value) in fields {
            try emit(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        for fileURL in fileURLs {
            // URL lấy từ DocumentPicker là security-scoped: phải mở quyền trước khi đọc.
            let hasScope = fileURL.startAccessingSecurityScopedResource()
            defer {
                if hasScope { fileURL.stopAccessingSecurityScopedResource() }
            }
            let filename = fileURL.lastPathComponent
            try emit(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(fileFieldName)\"; filename=\"\(filename)\"\r\nContent-Type: application/octet-stream\r\n\r\n".utf8))
            try emitFile(fileURL)
            try emit(Data("\r\n".utf8))
        }
        try emit(Data("--\(boundary)--\r\n".utf8))
    }

    private func buildMultipartBody(
        fields: [String: String],
        fileURLs: [URL],
        fileFieldName: String
    ) throws -> MultipartBody {
        let boundary = "Totorox-\(UUID().uuidString)"
        let tempDirectory = FileManager.default.temporaryDirectory
        let tempURL = tempDirectory.appendingPathComponent("totorox-\(UUID().uuidString).tmp")

        do {
            try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: tempURL.path, contents: nil)
            let handle = try FileHandle(forWritingTo: tempURL)
            defer { try? handle.close() }

            try writeMultipart(
                fields: fields,
                fileURLs: fileURLs,
                fileFieldName: fileFieldName,
                boundary: boundary,
                emit: { try handle.write(contentsOf: $0) },
                emitFile: { url in
                    let inputHandle = try FileHandle(forReadingFrom: url)
                    defer { try? inputHandle.close() }
                    let chunkSize = 1024 * 1024
                    while true {
                        let chunk = try inputHandle.read(upToCount: chunkSize) ?? Data()
                        if chunk.isEmpty { break }
                        try handle.write(contentsOf: chunk)
                    }
                }
            )
            return MultipartBody(boundary: boundary, fileURL: tempURL, data: Data())
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            var body = Data()
            try writeMultipart(
                fields: fields,
                fileURLs: fileURLs,
                fileFieldName: fileFieldName,
                boundary: boundary,
                emit: { body.append($0) },
                emitFile: { body.append(try Data(contentsOf: $0)) }
            )
            return MultipartBody(boundary: boundary, fileURL: nil, data: body)
        }
    }

    /// Throttles high-frequency CFNetwork byte progress callbacks (~60ms cadence)
    /// while guaranteeing monotonic byte counts and final completion notifications.
    private final class TransferByteThrottle: @unchecked Sendable {
        private let lock = NSLock()
        private var lastEmitNs: UInt64 = 0
        private var maxCompleted: Int64 = 0
        private let minIntervalNs: UInt64 = 65_000_000
        private let callback: @Sendable (Int64, Int64) -> Void

        init(callback: @escaping @Sendable (Int64, Int64) -> Void) {
            self.callback = callback
        }

        func report(completed rawCompleted: Int64, total rawTotal: Int64) {
            let now = DispatchTime.now().uptimeNanoseconds
            let completed = max(0, rawCompleted)
            let total = max(0, rawTotal)

            lock.lock()
            let monotonicCompleted = max(maxCompleted, completed)
            let isDone = total > 0 && monotonicCompleted >= total
            let isFirst = lastEmitNs == 0 && monotonicCompleted > 0
            let elapsedOK = now >= lastEmitNs && (now - lastEmitNs) >= minIntervalNs
            let bytesAdvanced = monotonicCompleted > maxCompleted
            guard isFirst || isDone || (bytesAdvanced && elapsedOK) else {
                if monotonicCompleted > maxCompleted {
                    maxCompleted = monotonicCompleted
                }
                lock.unlock()
                return
            }
            maxCompleted = monotonicCompleted
            lastEmitNs = now
            lock.unlock()

            callback(monotonicCompleted, total)
        }
    }

    /// Lightweight per-task delegate for live upload byte callbacks.
    /// Does not implement authentication challenge methods so SSL pinning on `session.delegate` remains active.
    private final class UploadProgressDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let throttle: TransferByteThrottle

        init(onProgress: @escaping @Sendable (Int64, Int64) -> Void) {
            self.throttle = TransferByteThrottle(callback: onProgress)
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            didSendBodyData bytesSent: Int64,
            totalBytesSent: Int64,
            totalBytesExpectedToSend: Int64
        ) {
            let expected = totalBytesExpectedToSend > 0 ? totalBytesExpectedToSend : 0
            throttle.report(completed: totalBytesSent, total: expected)
        }
    }

    /// Gửi body multipart (stream từ tệp tạm, fallback bộ nhớ).
    /// Tệp tạm chỉ bị xoá trong `defer`, tức sau khi `upload` chạy xong.
    private func upload(
        _ request: URLRequest,
        body: MultipartBody,
        onProgress: (@Sendable (Int64, Int64) -> Void)? = nil
    ) async throws -> (Data, URLResponse) {
        defer {
            if let fileURL = body.fileURL {
                try? FileManager.default.removeItem(at: fileURL)
            }
        }

        var tunedRequest = request
        if #available(iOS 14.5, *) {
            tunedRequest.assumesHTTP3Capable = false
        }

        let taskDelegate: URLSessionTaskDelegate? = onProgress.map { UploadProgressDelegate(onProgress: $0) }

        if let fileURL = body.fileURL {
            let fileSize = Int64((try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            if fileSize > 0, fileSize <= APIService.directMemoryUploadLimit,
               let memData = try? Data(contentsOf: fileURL) {
                return try await session.upload(for: tunedRequest, from: memData, delegate: taskDelegate)
            }
            return try await session.upload(for: tunedRequest, fromFile: fileURL, delegate: taskDelegate)
        }
        return try await session.upload(for: tunedRequest, from: body.data, delegate: taskDelegate)
    }

    // MARK: - Kho Mod Skin Trực Tuyến

    func fetchAOVHeroes(
        token: String,
        hwid: String
    ) async -> Result<[AOVHeroCatalogItem], APIServiceError> {
        guard var components = URLComponents(
            url: baseURL.appendingPathComponent("api/v1/aov-heroes"),
            resolvingAgainstBaseURL: false
        ) else {
            return .failure(.invalidConfiguration)
        }
        let cleanHWID = hwid.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanHWID.isEmpty {
            components.queryItems = [URLQueryItem(name: "udid", value: cleanHWID)]
        }
        guard let url = components.url else {
            return .failure(.invalidConfiguration)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        applyAuthHeaders(to: &request, token: token, hwid: cleanHWID)
        signRequest(&request)

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failure(.invalidResponse)
            }
            guard (200..<300).contains(http.statusCode) else {
                let msg = Self.errorMessage(from: data)
                if http.statusCode == 401 {
                    notifyUnauthorized(msg)
                }
                return .failure(.serverRejected(status: http.statusCode, message: msg))
            }
            let decoded = try parseJSON(AOVHeroCatalogResponse.self, from: data)
            return .success(decoded.heroes)
        } catch {
            return .failure(Self.failure(from: error))
        }
    }

    func fetchModCatalog(
        search: String = "",
        category: String = "",
        token: String,
        hwid: String
    ) async -> Result<[ModCatalogItem], APIServiceError> {
        guard var components = URLComponents(
            url: baseURL.appendingPathComponent(ObfuscatedStrings.modsCatalog),
            resolvingAgainstBaseURL: false
        ) else {
            return .failure(.invalidConfiguration)
        }
        var queryItems: [URLQueryItem] = []
        let trimmedSearch = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSearch.isEmpty {
            queryItems.append(URLQueryItem(name: "search", value: trimmedSearch))
        }
        let trimmedCategory = category.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCategory.isEmpty {
            queryItems.append(URLQueryItem(name: "category", value: trimmedCategory))
        }
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        guard let url = components.url else {
            return .failure(.invalidConfiguration)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        applyAuthHeaders(to: &request, token: token, hwid: hwid)
        signRequest(&request)

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failure(.invalidResponse)
            }
            guard (200..<300).contains(http.statusCode) else {
                let msg = Self.errorMessage(from: data)
                if http.statusCode == 401 {
                    notifyUnauthorized(msg)
                }
                return .failure(.serverRejected(status: http.statusCode, message: msg))
            }
            let decoded = try parseJSON(ModCatalogResponseBody.self, from: data)
            return .success(decoded.mods)
        } catch {
            return .failure(Self.failure(from: error))
        }
    }

    func fetchPurchasedMods(
        category: String = "",
        token: String,
        hwid: String
    ) async -> Result<[ModCatalogItem], APIServiceError> {
        guard var components = URLComponents(
            url: baseURL.appendingPathComponent("api/v1/mods/purchases"),
            resolvingAgainstBaseURL: false
        ) else {
            return .failure(.invalidConfiguration)
        }
        var queryItems: [URLQueryItem] = []
        let cleanHWID = hwid.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanHWID.isEmpty {
            queryItems.append(URLQueryItem(name: "udid", value: cleanHWID))
        }
        let cleanCat = category.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanCat.isEmpty {
            queryItems.append(URLQueryItem(name: "category", value: cleanCat))
        }
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        guard let url = components.url else {
            return .failure(.invalidConfiguration)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        applyAuthHeaders(to: &request, token: token, hwid: cleanHWID)
        signRequest(&request)

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failure(.invalidResponse)
            }
            guard (200..<300).contains(http.statusCode) else {
                let msg = Self.errorMessage(from: data)
                if http.statusCode == 401 {
                    notifyUnauthorized(msg)
                }
                return .failure(.serverRejected(status: http.statusCode, message: msg))
            }
            let decoded = try parseJSON(PurchasedModsResponseBody.self, from: data)
            return .success(decoded.purchases)
        } catch {
            return .failure(Self.failure(from: error))
        }
    }

    func purchaseMods(
        modIDs: [Int],
        token: String,
        hwid: String
    ) async -> Result<ModPurchaseResponseBody, APIServiceError> {
        struct PurchaseBody: Encodable {
            let modIds: [Int]
            let udid: String?
            private enum CodingKeys: String, CodingKey {
                case modIds = "mod_ids"
                case udid
            }
        }
        let cleanHWID = hwid.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = PurchaseBody(modIds: modIDs, udid: cleanHWID.isEmpty ? nil : cleanHWID)
        let res: Result<ModPurchaseResponseBody, APIServiceError> = await postJSON(
            "api/v1/mods/purchase",
            body: body,
            token: token,
            hwid: cleanHWID
        )
        if case .success(let resp) = res {
            notifyUserProfileUpdated(resp.user)
        }
        return res
    }

    private final class DownloadTaskBox: @unchecked Sendable {
        private let lock = NSLock()
        private var task: URLSessionDownloadTask?
        private var observations: [NSKeyValueObservation] = []
        private var isCancelled = false

        func attach(_ newTask: URLSessionDownloadTask, observations obs: [NSKeyValueObservation]) {
            lock.lock()
            self.task = newTask
            self.observations = obs
            let shouldCancel = self.isCancelled
            lock.unlock()
            if shouldCancel {
                obs.forEach { $0.invalidate() }
                newTask.cancel()
            } else {
                newTask.resume()
            }
        }

        func cancel() {
            lock.lock()
            isCancelled = true
            let activeTask = task
            let obs = observations
            observations.removeAll()
            lock.unlock()
            obs.forEach { $0.invalidate() }
            activeTask?.cancel()
        }

        func invalidateObservations() {
            lock.lock()
            let obs = observations
            observations.removeAll()
            lock.unlock()
            obs.forEach { $0.invalidate() }
        }
    }

    func downloadModFile(
        modId: Int,
        fileName: String,
        expectedBytes: Int64 = 0,
        token: String,
        hwid: String,
        gateID: String? = nil,
        onProgress: (@Sendable (Int64, Int64) -> Void)? = nil
    ) async -> Result<URL, APIServiceError> {
        let cleanHWID = hwid.trimmingCharacters(in: .whitespacesAndNewlines)
        var payload: [String: Any] = ["mod_id": modId]
        if !cleanHWID.isEmpty {
            payload["udid"] = cleanHWID
        }
        return await performArchiveDownload(
            path: ObfuscatedStrings.modsDownload,
            payload: payload,
            fileName: fileName,
            expectedBytes: expectedBytes,
            token: token,
            hwid: cleanHWID,
            gateID: gateID,
            onProgress: onProgress
        )
    }

    func downloadCustomSkinPurchase(
        purchaseID: Int,
        fileName: String,
        expectedBytes: Int64 = 0,
        token: String,
        hwid: String,
        onProgress: (@Sendable (Int64, Int64) -> Void)? = nil
    ) async -> Result<URL, APIServiceError> {
        let cleanHWID = hwid.trimmingCharacters(in: .whitespacesAndNewlines)
        var payload: [String: Any] = ["purchase_id": purchaseID]
        if !cleanHWID.isEmpty {
            payload["udid"] = cleanHWID
        }
        return await performArchiveDownload(
            path: "api/v1/custom-skins/download",
            payload: payload,
            fileName: fileName,
            expectedBytes: expectedBytes,
            token: token,
            hwid: cleanHWID,
            gateID: nil,
            onProgress: onProgress
        )
    }

    /// Shared tracked download helper returning a temporary file URL moved out of CFNetwork's ephemeral temp location.
    /// Caller owns and must remove the returned temporary file URL.
    private func downloadToTemporaryFile(
        request: URLRequest,
        expectedBytes: Int64 = 0,
        onProgress: (@Sendable (Int64, Int64) -> Void)? = nil
    ) async -> Result<URL, APIServiceError> {
        let box = DownloadTaskBox()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let task = self.session.downloadTask(with: request) { [weak self] tempURL, response, error in
                    box.invalidateObservations()
                    if let error {
                        if let urlErr = error as? URLError, urlErr.code == .cancelled {
                            continuation.resume(returning: .failure(.transport(AppLanguage.current.text("modstore.cancelled"))))
                        } else {
                            continuation.resume(returning: .failure(Self.failure(from: error)))
                        }
                        return
                    }
                    guard let http = response as? HTTPURLResponse, let tempURL else {
                        if let tempURL { try? FileManager.default.removeItem(at: tempURL) }
                        continuation.resume(returning: .failure(.invalidResponse))
                        return
                    }
                    guard (200..<300).contains(http.statusCode) else {
                        let errData = (try? Data(contentsOf: tempURL, options: .mappedIfSafe)) ?? Data()
                        try? FileManager.default.removeItem(at: tempURL)
                        let msg = errData.count <= 65_536 ? Self.errorMessage(from: errData) : nil
                        self?.handleHTTPErrorStatus(http, message: msg)
                        continuation.resume(returning: .failure(.serverRejected(status: http.statusCode, message: msg)))
                        return
                    }

                    let fm = FileManager.default
                    let stableTemp = fm.temporaryDirectory
                        .appendingPathComponent("totorox-dl-\(UUID().uuidString).tmp")
                    do {
                        try fm.moveItem(at: tempURL, to: stableTemp)
                        let finalSize = Int64((try? stableTemp.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                        if finalSize > 0 {
                            onProgress?(finalSize, finalSize)
                        }
                        continuation.resume(returning: .success(stableTemp))
                    } catch {
                        try? fm.removeItem(at: tempURL)
                        continuation.resume(returning: .failure(.ioFailure(error.localizedDescription)))
                    }
                }

                var obs: [NSKeyValueObservation] = []
                if let onProgress {
                    let throttle = TransferByteThrottle(callback: onProgress)
                    let emitCurrent: @Sendable (URLSessionDownloadTask) -> Void = { t in
                        let completed = max(
                            max(0, t.countOfBytesReceived),
                            max(0, t.progress.completedUnitCount)
                        )
                        let expectedFromTask = t.countOfBytesExpectedToReceive > 0 ? t.countOfBytesExpectedToReceive : 0
                        let expectedFromProgress = t.progress.totalUnitCount > 0 ? t.progress.totalUnitCount : 0
                        let resolvedTotal: Int64
                        if expectedFromTask > 0 {
                            resolvedTotal = expectedFromTask
                        } else if expectedFromProgress > 0 {
                            resolvedTotal = expectedFromProgress
                        } else {
                            resolvedTotal = max(0, expectedBytes)
                        }
                        throttle.report(completed: completed, total: resolvedTotal)
                    }
                    obs.append(task.observe(\.countOfBytesReceived, options: [.new]) { t, _ in
                        emitCurrent(t)
                    })
                    obs.append(task.progress.observe(\.completedUnitCount, options: [.new]) { _, _ in
                        emitCurrent(task)
                    })
                }
                box.attach(task, observations: obs)
            }
        } onCancel: {
            box.cancel()
        }
    }

    private func performArchiveDownload(
        path: String,
        payload: [String: Any],
        fileName: String,
        expectedBytes: Int64 = 0,
        token: String,
        hwid: String,
        gateID: String? = nil,
        onProgress: (@Sendable (Int64, Int64) -> Void)? = nil
    ) async -> Result<URL, APIServiceError> {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/zip, application/octet-stream, application/json", forHTTPHeaderField: "Accept")
        applyAuthHeaders(to: &request, token: token, hwid: hwid)
        if let cleanGate = gateID?.trimmingCharacters(in: .whitespacesAndNewlines), !cleanGate.isEmpty {
            request.setValue(cleanGate, forHTTPHeaderField: "X-Catalog-Gate")
        }
        request.timeoutInterval = APIService.mergeTimeout
        signRequest(&request)

        guard let bodyData = try? JSONSerialization.data(withJSONObject: payload) else {
            return .failure(.invalidConfiguration)
        }
        request.httpBody = bodyData

        switch await downloadToTemporaryFile(
            request: request,
            expectedBytes: expectedBytes,
            onProgress: onProgress
        ) {
        case .success(let tempURL):
            do {
                let destURL = try Self.stageModDownload(from: tempURL, fileName: fileName)
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: APIService.featureUsageChangedNotification, object: nil)
                }
                return .success(destURL)
            } catch {
                try? FileManager.default.removeItem(at: tempURL)
                return .failure(.ioFailure(error.localizedDescription))
            }
        case .failure(let err):
            return .failure(err)
        }
    }

    /// Keep collision protection in the private folder, not in the filename shown by Files/share.
    static func stageModDownload(from temporaryURL: URL, fileName: String) throws -> URL {
        let fm = FileManager.default
        let stagingDir = fm.temporaryDirectory
            .appendingPathComponent("TotoroxModStoreStaging", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let safeName = (fileName.replacingOccurrences(of: "\\", with: "/") as NSString)
            .lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName = safeName.isEmpty || safeName == "." || safeName == ".." ? "Mod.zip" : safeName
        let destination = stagingDir.appendingPathComponent(cleanName, isDirectory: false)
        do {
            try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
            try fm.moveItem(at: temporaryURL, to: destination)
            return destination
        } catch {
            try? fm.removeItem(at: stagingDir)
            throw error
        }
    }

    // MARK: - Parsing helpers

    private func parseJSON<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try JSONDecoder().decode(type, from: data)
    }

    /// Lỗi giải mã JSON có nghĩa là server đã trả 2xx nhưng body không khớp schema —
    /// báo "phản hồi không hợp lệ" thay vì gán nhầm thành lỗi mạng.
    private static func failure(from error: Error) -> APIServiceError {
        if error is DecodingError {
            return .invalidResponse
        }
        return .transport(error.localizedDescription)
    }

    private static func errorMessage(from data: Data) -> String? {
        guard let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        if let detail = payload["detail"] as? String, !detail.isEmpty {
            return detail
        }
        if let message = payload["message"] as? String, !message.isEmpty {
            return message
        }
        return payload["error"] as? String
    }

    // MARK: - User-Initiated Error Reporting

    struct ErrorReportPayload: Encodable {
        let action: String
        let endpoint: String
        let http_status: Int
        let error_code: String
        let user_message: String
        let raw_error: String
        let udid: String?
        let app_version: String?
        let context: [String: String]
    }

    @discardableResult
    func reportError(
        action: String,
        endpoint: String,
        httpStatus: Int,
        errorCode: String,
        userMessage: String,
        rawError: String,
        token: String,
        hwid: String,
        context: [String: String] = [:]
    ) async -> Bool {
        let url = baseURL.appendingPathComponent("api/v1/error-reports")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !token.isEmpty {
            applyAuthHeaders(to: &request, token: token, hwid: hwid)
        } else if !hwid.isEmpty {
            request.setValue(hwid, forHTTPHeaderField: "X-HWID")
        }
        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "3.1"
        let buildNumber = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "7"
        let fullVersion = "\(appVersion) (\(buildNumber))"
        request.setValue(fullVersion, forHTTPHeaderField: "X-App-Version")

        let payload = ErrorReportPayload(
            action: action,
            endpoint: endpoint,
            http_status: httpStatus,
            error_code: errorCode,
            user_message: userMessage,
            raw_error: rawError,
            udid: hwid.isEmpty ? nil : hwid,
            app_version: fullVersion,
            context: context
        )
        guard let bodyData = try? JSONEncoder().encode(payload) else {
            return false
        }
        request.httpBody = bodyData
        signRequest(&request)

        do {
            let (_, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse {
                return (200..<300).contains(http.statusCode)
            }
            return false
        } catch {
            return false
        }
    }
}

// MARK: - String Obfuscation (XOR)

private enum ObfuscatedStrings {
    static func decode(_ encoded: [UInt8], _ mask: [UInt8]) -> String {
        String(decoding: zip(encoded, mask).map(^), as: UTF8.self)
    }

    static var baseURL: String {
        decode(
            [0x06, 0xb8, 0xdb, 0x30, 0x7b, 0x15, 0xf0, 0x1c, 0x5c, 0x20, 0x34, 0xf5, 0xfc, 0x26, 0x1c, 0x50, 0xe9, 0xa2, 0x31, 0x7c, 0xe9, 0xb6, 0x68, 0x7b, 0x85],
            [0x6e, 0xcc, 0xaf, 0x40, 0x08, 0x2f, 0xdf, 0x33, 0x3d, 0x50, 0x5d, 0xdb, 0x88, 0x49, 0x68, 0x3f, 0x9b, 0xcd, 0x49, 0x52, 0x80, 0xd9, 0x46, 0x0d, 0xeb]
        )
    }

    static var pinnedHost: String {
        decode(
            [0x57, 0x95, 0xb9, 0x37, 0x9b, 0x52, 0x0d, 0xf2, 0xa7, 0xb1, 0x28, 0x3f, 0x2b, 0x7e, 0xac, 0x63, 0xcf],
            [0x36, 0xe5, 0xd0, 0x19, 0xef, 0x3d, 0x79, 0x9d, 0xd5, 0xde, 0x50, 0x11, 0x42, 0x11, 0x82, 0x15, 0xa1]
        )
    }

    static var deviceProfile: String {
        decode(
            [0xac, 0x6b, 0x32, 0x30, 0x01, 0x70, 0x83, 0xe0, 0xd2, 0xb2, 0x65, 0x4c, 0xeb, 0xb5, 0x23, 0xe8, 0xca, 0x3d, 0x07, 0xb8, 0xaa],
            [0xcd, 0x1b, 0x5b, 0x1f, 0x77, 0x41, 0xac, 0x84, 0xb7, 0xc4, 0x0c, 0x2f, 0x8e, 0x9a, 0x53, 0x9a, 0xa5, 0x5b, 0x6e, 0xd4, 0xcf]
        )
    }

    static var authRegister: String {
        decode(
            [0xa8, 0x86, 0x16, 0xf0, 0xf9, 0xb4, 0xf4, 0x5b, 0xf1, 0x1c, 0xb6, 0xe2, 0x16, 0x66, 0x8c, 0x51, 0x49, 0xec, 0x04, 0x91],
            [0xc9, 0xf6, 0x7f, 0xdf, 0x8f, 0x85, 0xdb, 0x3a, 0x84, 0x68, 0xde, 0xcd, 0x64, 0x03, 0xeb, 0x38, 0x3a, 0x98, 0x61, 0xe3]
        )
    }

    static var authLogin: String {
        decode(
            [0xf1, 0xdb, 0x8d, 0xdf, 0xbf, 0xe6, 0x23, 0xcc, 0x6b, 0x34, 0x98, 0xa4, 0x6c, 0xba, 0x84, 0x87, 0x00],
            [0x90, 0xab, 0xe4, 0xf0, 0xc9, 0xd7, 0x0c, 0xad, 0x1e, 0x40, 0xf0, 0x8b, 0x00, 0xd5, 0xe3, 0xee, 0x6e]
        )
    }

    static var authLogout: String {
        decode(
            [0x07, 0xef, 0xe2, 0xdc, 0x1c, 0x55, 0xb0, 0x76, 0xf1, 0x9f, 0x98, 0x60, 0xdb, 0xd7, 0x81, 0xac, 0x5c, 0xe4],
            [0x66, 0x9f, 0x8b, 0xf3, 0x6a, 0x64, 0x9f, 0x17, 0x84, 0xeb, 0xf0, 0x4f, 0xb7, 0xb8, 0xe6, 0xc3, 0x29, 0x90]
        )
    }

    static var authChangePassword: String {
        decode(
            [0xe2, 0x1d, 0x36, 0xe5, 0xb7, 0x58, 0x62, 0xe1, 0xae, 0xf1, 0xc3, 0x6e, 0x80, 0xfb, 0x2e, 0x0c, 0x10, 0x53, 0x81, 0x75, 0xd2, 0x06, 0x01, 0x10, 0x91, 0x25, 0x54],
            [0x83, 0x6d, 0x5f, 0xca, 0xc1, 0x69, 0x4d, 0x80, 0xdb, 0x85, 0xab, 0x41, 0xe3, 0x93, 0x4f, 0x62, 0x77, 0x36, 0xac, 0x05, 0xb3, 0x75, 0x72, 0x67, 0xfe, 0x57, 0x30]
        )
    }

    static var authRedeem: String {
        decode(
            [0x27, 0xd8, 0xf1, 0x04, 0x72, 0x2f, 0x5b, 0xad, 0x40, 0x1a, 0xdb, 0x49, 0xc4, 0xa5, 0x7a, 0x13, 0x5b, 0xf0],
            [0x46, 0xa8, 0x98, 0x2b, 0x04, 0x1e, 0x74, 0xcc, 0x35, 0x6e, 0xb3, 0x66, 0xb6, 0xc0, 0x1e, 0x76, 0x3e, 0x9d]
        )
    }

    static var authMe: String {
        decode(
            [0xb4, 0x75, 0xb1, 0x25, 0x77, 0x18, 0x19, 0x92, 0xf8, 0x26, 0x5a, 0xa8, 0x62, 0xe6],
            [0xd5, 0x05, 0xd8, 0x0a, 0x01, 0x29, 0x36, 0xf3, 0x8d, 0x52, 0x32, 0x87, 0x0f, 0x83]
        )
    }

    static var overwritePlan: String {
        decode(
            [0x19, 0x41, 0x4f, 0x0c, 0xbd, 0x13, 0x78, 0xd5, 0xc9, 0xee, 0xef, 0xfa, 0x15, 0xd3, 0x9e, 0xb7, 0x44, 0x46, 0x65, 0xba, 0x3b],
            [0x78, 0x31, 0x26, 0x23, 0xcb, 0x22, 0x57, 0xba, 0xbf, 0x8b, 0x9d, 0x8d, 0x67, 0xba, 0xea, 0xd2, 0x69, 0x36, 0x09, 0xdb, 0x55]
        )
    }

    static var convertHeader: String {
        decode(
            [0xec, 0x39, 0xd0, 0x58, 0xef, 0x56, 0xb2, 0x3b, 0x02, 0x19, 0x26, 0x19, 0x8b, 0xed, 0x18, 0x99, 0x2a, 0x3c, 0x30, 0x1c, 0xee],
            [0x8d, 0x49, 0xb9, 0x77, 0x99, 0x67, 0x9d, 0x58, 0x6d, 0x77, 0x50, 0x7c, 0xf9, 0x99, 0x35, 0xf1, 0x4f, 0x5d, 0x54, 0x79, 0x9c]
        )
    }

    static var mergePlan: String {
        decode(
            [0xb4, 0x4e, 0x2d, 0xe1, 0xa8, 0xb2, 0x73, 0x56, 0x98, 0xe4, 0x31, 0xaa, 0x95, 0x1f, 0xe7, 0x0d, 0xf6],
            [0xd5, 0x3e, 0x44, 0xce, 0xde, 0x83, 0x5c, 0x3b, 0xfd, 0x96, 0x56, 0xcf, 0xb8, 0x6f, 0x8b, 0x6c, 0x98]
        )
    }

    static var mergePlanJobs: String {
        decode(
            [0x5b, 0x33, 0xd2, 0x6a, 0x2d, 0x8b, 0xb8, 0xd6, 0x51, 0xdf, 0x04, 0xf7, 0xb3, 0x64, 0x9d, 0x92, 0xac, 0x34, 0xcc, 0xfb, 0xc0, 0x9d, 0xe3],
            [0x74, 0x52, 0xa2, 0x03, 0x02, 0xfd, 0x89, 0xf9, 0x3c, 0xba, 0x76, 0x90, 0xd6, 0x49, 0xed, 0xfe, 0xcd, 0x5a, 0xe3, 0x91, 0xaf, 0xff, 0x90]
        )
    }

    static var mergePlanJobResult: String {
        decode(
            [0x5c, 0xaa, 0x67, 0x43, 0x83, 0x49, 0x96, 0x0c, 0xf1, 0x7a, 0xa3, 0xda, 0x13, 0xcb, 0xdc, 0xe6, 0xae, 0x73, 0x4c, 0x90, 0xa1, 0x42, 0x52, 0x6d, 0x9b, 0x19, 0x9e, 0xe8, 0x38, 0x03],
            [0x73, 0xcb, 0x17, 0x2a, 0xac, 0x3f, 0xa7, 0x23, 0x9c, 0x1f, 0xd1, 0xbd, 0x76, 0xe6, 0xac, 0x8a, 0xcf, 0x1d, 0x63, 0xfa, 0xce, 0x20, 0x21, 0x42, 0xe9, 0x7c, 0xed, 0x9d, 0x54, 0x77]
        )
    }

    static var mergePlanChunks: String {
        decode(
            [0x7d, 0x41, 0x54, 0x9a, 0x62, 0xdd, 0xc5, 0xe5, 0x3c, 0x59, 0xd4, 0xe4, 0xd9, 0x65, 0x16, 0xf0, 0x8f, 0xbb, 0x09, 0x75, 0xf3, 0x28, 0xfb, 0xc7, 0x34],
            [0x52, 0x20, 0x24, 0xf3, 0x4d, 0xab, 0xf4, 0xca, 0x51, 0x3c, 0xa6, 0x83, 0xbc, 0x48, 0x66, 0x9c, 0xee, 0xd5, 0x26, 0x16, 0x9b, 0x5d, 0x95, 0xac, 0x47]
        )
    }

    static var modsCatalog: String {
        decode(
            [0x2e, 0x39, 0xdb, 0xc9, 0x24, 0xd5, 0x1c, 0x3d, 0x92, 0x81, 0x88],
            [0x4f, 0x49, 0xb2, 0xe6, 0x52, 0xe4, 0x33, 0x50, 0xfd, 0xe5, 0xfb]
        )
    }

    static var modsDownload: String {
        decode(
            [0x9f, 0x51, 0x5a, 0xe3, 0x39, 0x5c, 0x79, 0xeb, 0x1c, 0xf7, 0x3d, 0x38, 0x6a, 0x9c, 0x02, 0xc4, 0x21, 0x3a, 0x43, 0x1f],
            [0xfe, 0x21, 0x33, 0xcc, 0x4f, 0x6d, 0x56, 0x86, 0x73, 0x93, 0x4e, 0x17, 0x0e, 0xf3, 0x75, 0xaa, 0x4d, 0x55, 0x22, 0x7b]
        )
    }

    static var communityLeaderboard: String {
        decode(
            [0x4c, 0x52, 0xf2, 0xf5, 0x95, 0x05, 0xc2, 0xeb, 0xb0, 0x43, 0xb0, 0x2a, 0x4a, 0x25, 0x7c, 0xaa, 0x21, 0xe4, 0xce, 0xa4, 0xac, 0xf3, 0x27, 0x2a, 0xa5, 0xb6, 0x9e, 0xb0],
            [0x2d, 0x22, 0x9b, 0xda, 0xe3, 0x34, 0xed, 0x88, 0xdf, 0x2e, 0xdd, 0x5f, 0x24, 0x4c, 0x08, 0xd3, 0x0e, 0x88, 0xab, 0xc5, 0xc8, 0x96, 0x55, 0x48, 0xca, 0xd7, 0xec, 0xd4]
        )
    }

    static var communityLeaderboardPrivacy: String {
        decode(
            [0x5c, 0x13, 0xc7, 0x28, 0x0d, 0x2d, 0x5e, 0xca, 0xda, 0xf5, 0xc5, 0xc1, 0xcf, 0xf2, 0xa4, 0x61, 0xd9, 0x97, 0x5a, 0xaa, 0x94, 0x88, 0xff, 0x1b, 0x9a, 0xa9, 0xb0, 0x16, 0xf3, 0xee, 0x4d, 0x33, 0xb4, 0x19, 0x72, 0x1e],
            [0x3d, 0x63, 0xae, 0x07, 0x7b, 0x1c, 0x71, 0xa9, 0xb5, 0x98, 0xa8, 0xb4, 0xa1, 0x9b, 0xd0, 0x18, 0xf6, 0xfb, 0x3f, 0xcb, 0xf0, 0xed, 0x8d, 0x79, 0xf5, 0xc8, 0xc2, 0x72, 0xdc, 0x9e, 0x3f, 0x5a, 0xc2, 0x78, 0x11, 0x67]
        )
    }

    static var communityFrames: String {
        decode(
            [0xd6, 0xee, 0x5b, 0x00, 0x31, 0xd4, 0x1b, 0xe8, 0xfc, 0xa4, 0xa8, 0x71, 0xe2, 0x30, 0xe0, 0xf7, 0xf9, 0xd6, 0xbe, 0x13, 0xf3, 0x09, 0xc6],
            [0xb7, 0x9e, 0x32, 0x2f, 0x47, 0xe5, 0x34, 0x8b, 0x93, 0xc9, 0xc5, 0x04, 0x8c, 0x59, 0x94, 0x8e, 0xd6, 0xb0, 0xcc, 0x72, 0x9e, 0x6c, 0xb5]
        )
    }

    static var communityFramesEquip: String {
        decode(
            [0x24, 0xf2, 0x2e, 0x11, 0xd6, 0x1e, 0xc3, 0x74, 0x93, 0x8d, 0xe0, 0x27, 0x48, 0xa8, 0x35, 0x79, 0xa1, 0x8a, 0x80, 0xee, 0x55, 0xe3, 0x03, 0xbe, 0xaf, 0xd0, 0xf3, 0x7d, 0x23],
            [0x45, 0x82, 0x47, 0x3e, 0xa0, 0x2f, 0xec, 0x17, 0xfc, 0xe0, 0x8d, 0x52, 0x26, 0xc1, 0x41, 0x00, 0x8e, 0xec, 0xf2, 0x8f, 0x38, 0x86, 0x70, 0x91, 0xca, 0xa1, 0x86, 0x14, 0x53]
        )
    }

    static var forumPosts: String {
        decode(
            [0x49, 0xee, 0xb5, 0xda, 0x57, 0x21, 0x42, 0xb9, 0x28, 0xe0, 0x5a, 0x5e, 0x2c, 0x8d, 0x56, 0x44, 0x9e, 0xba, 0xab, 0x99, 0x48, 0x63, 0x6d, 0x14, 0xab, 0xc4, 0x54, 0x86],
            [0x28, 0x9e, 0xdc, 0xf5, 0x21, 0x10, 0x6d, 0xda, 0x47, 0x8d, 0x37, 0x2b, 0x42, 0xe4, 0x22, 0x3d, 0xb1, 0xdc, 0xc4, 0xeb, 0x3d, 0x0e, 0x42, 0x64, 0xc4, 0xb7, 0x20, 0xf5]
        )
    }

    static var forumComments: String {
        decode(
            [0x99, 0x96, 0x65, 0x87, 0xa3, 0x4b, 0x74, 0xcf, 0xc6, 0xe2, 0x66, 0xad, 0xdd, 0x90, 0xf6, 0x42, 0x36, 0xc8, 0xf7, 0x46, 0x9f, 0x3d, 0x95, 0x29, 0xb1, 0xe5, 0x92, 0x2f, 0x37, 0xe1, 0x07],
            [0xf8, 0xe6, 0x0c, 0xa8, 0xd5, 0x7a, 0x5b, 0xac, 0xa9, 0x8f, 0x0b, 0xd8, 0xb3, 0xf9, 0x82, 0x3b, 0x19, 0xae, 0x98, 0x34, 0xea, 0x50, 0xba, 0x4a, 0xde, 0x88, 0xff, 0x4a, 0x59, 0x95, 0x74]
        )
    }

    static var featuresCatalog: String {
        decode(
            [0x06, 0x1d, 0xec, 0x17, 0xe0, 0x73, 0xe8, 0x44, 0xf2, 0x5f, 0x01, 0x5a, 0x81, 0xa5, 0x48],
            [0x67, 0x6d, 0x85, 0x38, 0x96, 0x42, 0xc7, 0x22, 0x97, 0x3e, 0x75, 0x2f, 0xf3, 0xc0, 0x3b]
        )
    }

    static var featuresUnlock: String {
        decode(
            [0x64, 0x1e, 0xb6, 0x4a, 0x0d, 0x93, 0x4f, 0xab, 0x36, 0x4b, 0x5c, 0xd9, 0xc1, 0xeb, 0x8b, 0x8e, 0xf1, 0x25, 0xca, 0xdb, 0x9a, 0x8e],
            [0x05, 0x6e, 0xdf, 0x65, 0x7b, 0xa2, 0x60, 0xcd, 0x53, 0x2a, 0x28, 0xac, 0xb3, 0x8e, 0xf8, 0xa1, 0x84, 0x4b, 0xa6, 0xb4, 0xf9, 0xe5]
        )
    }
}

// MARK: - SSL Pinning (SPKI SHA-256 cho api.totorox.io.vn qua Cloudflare)

final class SSLPinningDelegate: NSObject, URLSessionDelegate, URLSessionTaskDelegate {
    static let pinnedHost = ObfuscatedStrings.pinnedHost

    /// Danh sách SPKI SHA-256 (Base64) của Intermediate/Root CA được phép cho `api.totorox.io.vn`
    /// (Let's Encrypt / ISRG, Google Trust Services, SSL.com, DigiCert — hỗ trợ Cloudflare rotation,
    /// đồng thời chặn các MITM Root CA tự ký của Proxyman / Charles / mitmproxy).
    static let pinnedSPKIHashes: Set<String> = [
        // Let's Encrypt / ISRG
        "s/tdAOmUzd8syaTuqfgGvFcn6DzA5Cmb+Vby1ST+U3Y=", // Let's Encrypt YE2
        "sCkq5UWXjg+7mKu9lMhhYF5bGLsy7VI/UNW3tccdR7w=", // ISRG Root YE
        "diGVwiVYbubAI3RW4hB9xU8e/CH2GnkuvVFZE8zmgzI=", // ISRG Root X2
        "C5+lpZ7tcVwmwQIMcRtPbsQtWLABXhQzejna0wHFr8M=", // ISRG Root X1
        // Google Trust Services (Cloudflare Universal SSL)
        "hxqRlPTu1bMS/0DITB1SSu0vd4u/8l8TjPgfaAp63Gc=", // GTS Root R1
        "QXnt2YHvdHR3tJYmQIr0Paosp6t/nggsEGD4QJZ3Q0g=", // GTS Root R3
        "mEflZT5enoR1FuXLgYYGqnVEoZvmf9c2bVBpiOjYQ0c=", // GTS Root R4
        // SSL.com & DigiCert (Cloudflare backup CAs)
        "K89VOmb1cJAN3TK6bf4ezAbJGC1mLcG2Dh97dnwr3VQ=", // SSL.com TLS RSA Root CA 2022
        "G/ANXI8TwJTdF+AFBM8IiIUPEv0Gf6H5LA/b9guG4yE=", // SSL.com TLS ECC Root CA 2022
        "0cRTd+vc1hjNFlHcLgLCHXUeWqn80bNDH/bs9qMTSPo=", // SSL.com Root Certification Authority RSA
        "oyD01TTXvpfBro3QSZc1vIlcMjrdLTiL/M9mLCPX+Zo=", // SSL.com Root Certification Authority ECC
        "i7WTqTvh0OioIruIfFR4kMPnBqrS2rdiVPl/s2uC/CY=", // DigiCert Global Root G2
        "uUwZgwDOxcBXrQcntwu+kYFpkiVkOaezL0WYEZ3anJc="  // DigiCert Global Root G3
    ]

    private static let ecP256SPKIHeader: [UInt8] = [
        0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01,
        0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07, 0x03, 0x42, 0x00
    ]

    private static let ecP384SPKIHeader: [UInt8] = [
        0x30, 0x76, 0x30, 0x10, 0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01,
        0x06, 0x05, 0x2B, 0x81, 0x04, 0x00, 0x22, 0x03, 0x62, 0x00
    ]

    private static let rsaAlgorithmIdentifier: [UInt8] = [
        0x30, 0x0D, 0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01, 0x05, 0x00
    ]

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        handleChallenge(challenge, completionHandler: completionHandler)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        handleChallenge(challenge, completionHandler: completionHandler)
    }

    private func handleChallenge(
        _ challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let host = challenge.protectionSpace.host.lowercased()
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let serverTrust = challenge.protectionSpace.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }

        guard host == Self.pinnedHost else {
            completionHandler(.performDefaultHandling, nil)
            return
        }

        let policy = SecPolicyCreateSSL(true, host as CFString)
        SecTrustSetPolicies(serverTrust, policy)

        var trustError: CFError?
        guard SecTrustEvaluateWithError(serverTrust, &trustError) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }

        guard let chain = SecTrustCopyCertificateChain(serverTrust) as? [SecCertificate],
              !chain.isEmpty else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }

        let chainHashes = chain.compactMap(Self.spkiSHA256Base64(for:))
        guard Self.matchesPinnedHash(chainHashes) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }

        completionHandler(.useCredential, URLCredential(trust: serverTrust))
    }

    static func matchesPinnedHash(_ chainHashes: [String]) -> Bool {
        chainHashes.contains { pinnedSPKIHashes.contains($0) }
    }

    static func spkiSHA256Base64(for certificate: SecCertificate) -> String? {
        guard let publicKey = SecCertificateCopyKey(certificate),
              let attributes = SecKeyCopyAttributes(publicKey) as? [String: Any],
              let keyType = attributes[kSecAttrKeyType as String] as? String,
              let keySizeBits = attributes[kSecAttrKeySizeInBits as String] as? Int,
              let rawKey = SecKeyCopyExternalRepresentation(publicKey, nil) as Data?,
              let spki = spkiData(fromRawKey: rawKey, keyType: keyType, keySizeBits: keySizeBits) else {
            return nil
        }
        let digest = SHA256.hash(data: spki)
        return Data(digest).base64EncodedString()
    }

    static func spkiData(fromRawKey rawKey: Data, keyType: String, keySizeBits: Int) -> Data? {
        if keyType == (kSecAttrKeyTypeECSECPrimeRandom as String) || keyType == (kSecAttrKeyTypeEC as String) {
            if keySizeBits == 256 {
                var data = Data(ecP256SPKIHeader)
                data.append(rawKey)
                return data
            }
            if keySizeBits == 384 {
                var data = Data(ecP384SPKIHeader)
                data.append(rawKey)
                return data
            }
            return nil
        }

        if keyType == (kSecAttrKeyTypeRSA as String) {
            var bitString = Data([0x03])
            bitString.append(derLength(1 + rawKey.count))
            bitString.append(0x00)
            bitString.append(rawKey)

            var spki = Data([0x30])
            spki.append(derLength(rsaAlgorithmIdentifier.count + bitString.count))
            spki.append(contentsOf: rsaAlgorithmIdentifier)
            spki.append(bitString)
            return spki
        }

        return nil
    }

    private static func derLength(_ length: Int) -> Data {
        if length < 0x80 {
            return Data([UInt8(length)])
        }
        var bytes: [UInt8] = []
        var value = length
        while value > 0 {
            bytes.insert(UInt8(value & 0xFF), at: 0)
            value >>= 8
        }
        return Data([0x80 | UInt8(bytes.count)] + bytes)
    }
}

// MARK: - Response models

struct AnyCodable: Codable, Equatable {
    let value: Any
    init(_ value: Any) { self.value = value }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            value = NSNull()
        } else if let bool = try? container.decode(Bool.self) {
            value = bool
        } else if let int = try? container.decode(Int.self) {
            value = int
        } else if let double = try? container.decode(Double.self) {
            value = double
        } else if let string = try? container.decode(String.self) {
            value = string
        } else if let array = try? container.decode([AnyCodable].self) {
            value = array.map(\.value)
        } else if let dict = try? container.decode([String: AnyCodable].self) {
            value = dict.reduce(into: [String: Any]()) { $0[$1.key] = $1.value.value }
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Không giải mã được")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch value {
        case is NSNull:
            try container.encodeNil()
        case let bool as Bool:
            try container.encode(bool)
        case let int as Int:
            try container.encode(int)
        case let double as Double:
            try container.encode(double)
        case let string as String:
            try container.encode(string)
        case let array as [Any]:
            try container.encode(array.map { AnyCodable($0) })
        case let dict as [String: Any]:
            try container.encode(dict.mapValues { AnyCodable($0) })
        default:
            throw EncodingError.invalidValue(value, EncodingError.Context(codingPath: container.codingPath, debugDescription: "Không mã hóa được"))
        }
    }

    var bool: Bool? { value as? Bool }
    var int: Int? { value as? Int }
    var double: Double? {
        if let double = value as? Double { return double }
        return (value as? Int).map(Double.init)
    }
    var string: String? { value as? String }
    var array: [Any]? { value as? [Any] }
    var dictionary: [String: Any]? { value as? [String: Any] }

    /// Timestamp tính bằng giây kể từ 1970 trong JSON thường được giải mã thành
    /// `Int` hoặc `Double`, không bao giờ là `Date`.
    var timestamp: Date? {
        double.map { Date(timeIntervalSince1970: $0) }
    }

    static func == (lhs: AnyCodable, rhs: AnyCodable) -> Bool {
        valuesEqual(lhs.value, rhs.value)
    }

    private static func valuesEqual(_ lhs: Any, _ rhs: Any) -> Bool {
        switch (lhs, rhs) {
        case (is NSNull, is NSNull):
            return true
        case let (left as Bool, right as Bool):
            return left == right
        case let (left as Int, right as Int):
            return left == right
        case let (left as Double, right as Double):
            return left == right
        case let (left as Int, right as Double):
            return Double(left) == right
        case let (left as Double, right as Int):
            return left == Double(right)
        case let (left as String, right as String):
            return left == right
        case let (left as [Any], right as [Any]):
            guard left.count == right.count else { return false }
            return zip(left, right).allSatisfy { pair in
                valuesEqual(pair.0, pair.1)
            }
        case let (left as [String: Any], right as [String: Any]):
            guard left.count == right.count else { return false }
            return left.allSatisfy { pair in
                guard let other = right[pair.key] else { return false }
                return valuesEqual(pair.value, other)
            }
        default:
            return false
        }
    }

    var nestedString: String? { value as? String }
}

struct AuthCredentialsRequest: Encodable, Equatable, Sendable {
    let username: String
    let password: String
    let udid: String
}

struct ChangePasswordRequest: Encodable, Equatable, Sendable {
    let oldPassword: String
    let newPassword: String

    private enum CodingKeys: String, CodingKey {
        case oldPassword = "old_password"
        case newPassword = "new_password"
    }
}

struct ChangePasswordResponse: Decodable, Equatable, Sendable {
    let ok: Bool
    let message: String?
    let token: String?
    let user: UserProfile
}

struct TelegramPasswordConfirmRequest: Encodable, Equatable, Sendable {
    let password: String
}

struct TelegramLinkTokenResponse: Decodable, Equatable, Sendable {
    let ok: Bool
    let message: String?
    let deepUrl: String
    let botUsername: String?
    let expiresAt: Int?
    let expiresIn: Int?

    enum CodingKeys: String, CodingKey {
        case ok, message
        case deepUrl = "deep_url"
        case botUsername = "bot_username"
        case expiresAt = "expires_at"
        case expiresIn = "expires_in"
    }
}

struct TelegramUnlinkResponse: Decodable, Equatable, Sendable {
    let ok: Bool
    let message: String?
    let user: UserProfile
}

struct RedeemCodeRequest: Encodable, Equatable, Sendable {
    let code: String
    let udid: String?

    init(code: String, udid: String? = nil) {
        self.code = code
        self.udid = udid
    }
}

struct NextMembershipTierSummary: Codable, Equatable, Sendable {
    let id: Int
    let name: String
    let minTopupVnd: Int
    let modPriceVnd: Int?
    let modAllPriceVnd: Int?
    let customPickBasePriceVnd: Int?
    let customPickStepPriceVnd: Int?
    let allow3sSkins: Bool
    let remainingTopupVnd: Int

    enum CodingKeys: String, CodingKey {
        case id, name
        case minTopupVnd = "min_topup_vnd"
        case modPriceVnd = "mod_price_vnd"
        case modAllPriceVnd = "mod_all_price_vnd"
        case customPickBasePriceVnd = "custom_pick_base_price_vnd"
        case customPickStepPriceVnd = "custom_pick_step_price_vnd"
        case allow3sSkins = "allow_3s_skins"
        case remainingTopupVnd = "remaining_topup_vnd"
    }
}

struct MembershipTierSummary: Codable, Equatable, Sendable {
    let tierId: Int?
    let tierName: String
    let badgeColor: String
    let totalTopupVnd: Int
    let minTopupVnd: Int
    let modPriceVnd: Int?
    let modAllPriceVnd: Int?
    let customPickBasePriceVnd: Int?
    let customPickStepPriceVnd: Int?
    let allow3sSkins: Bool
    let min3sTopupVnd: Int?
    let nextTier: NextMembershipTierSummary?

    enum CodingKeys: String, CodingKey {
        case tierId = "tier_id"
        case tierName = "tier_name"
        case badgeColor = "badge_color"
        case totalTopupVnd = "total_topup_vnd"
        case minTopupVnd = "min_topup_vnd"
        case modPriceVnd = "mod_price_vnd"
        case modAllPriceVnd = "mod_all_price_vnd"
        case customPickBasePriceVnd = "custom_pick_base_price_vnd"
        case customPickStepPriceVnd = "custom_pick_step_price_vnd"
        case allow3sSkins = "allow_3s_skins"
        case min3sTopupVnd = "min_3s_topup_vnd"
        case nextTier = "next_tier"
    }
}

struct UserProfile: Codable, Equatable, Sendable {
    let id: Int
    let username: String
    let expiresAt: Int?
    let maxUses: Int
    let usedCount: Int
    let remainingUses: Int
    let hasActivePlan: Bool
    let dailyUsed: Int?
    let dailyCap: Int?
    let hwid: String?
    let udid: String?
    let isUdidVerified: Bool?
    let isBanned: Bool?
    let totalTopupVnd: Int?
    let balanceVnd: Int?
    var realBalanceVnd: Int? = nil
    var bonusBalanceVnd: Int? = nil
    let unlockedFeatures: [String]?
    let leaderboardAnonymous: Bool?
    let equippedFrameId: Int?
    let avatarUrl: String?
    let membershipTier: MembershipTierSummary?
    let telegramLinked: Bool?
    let telegramUsername: String?
    let telegramLinkedAt: Int?
    let walletLockedUntil: Int?
    let isWalletLocked: Bool?
    let lastPasswordResetNoticeAt: Int?
    let lastPasswordResetSource: String?
    let serverNow: Int?

    init(
        id: Int,
        username: String,
        expiresAt: Int?,
        maxUses: Int,
        usedCount: Int,
        remainingUses: Int,
        hasActivePlan: Bool,
        dailyUsed: Int?,
        dailyCap: Int?,
        hwid: String?,
        udid: String?,
        isUdidVerified: Bool?,
        isBanned: Bool?,
        totalTopupVnd: Int? = nil,
        balanceVnd: Int? = nil,
        realBalanceVnd: Int? = nil,
        bonusBalanceVnd: Int? = nil,
        unlockedFeatures: [String]? = nil,
        leaderboardAnonymous: Bool? = nil,
        equippedFrameId: Int? = nil,
        avatarUrl: String? = nil,
        membershipTier: MembershipTierSummary? = nil,
        telegramLinked: Bool? = nil,
        telegramUsername: String? = nil,
        telegramLinkedAt: Int? = nil,
        walletLockedUntil: Int? = nil,
        isWalletLocked: Bool? = nil,
        lastPasswordResetNoticeAt: Int? = nil,
        lastPasswordResetSource: String? = nil,
        serverNow: Int? = nil
    ) {
        self.id = id
        self.username = username
        self.expiresAt = expiresAt
        self.maxUses = maxUses
        self.usedCount = usedCount
        self.remainingUses = remainingUses
        self.hasActivePlan = hasActivePlan
        self.dailyUsed = dailyUsed
        self.dailyCap = dailyCap
        self.hwid = hwid
        self.udid = udid
        self.isUdidVerified = isUdidVerified
        self.isBanned = isBanned
        self.totalTopupVnd = totalTopupVnd
        self.balanceVnd = balanceVnd
        self.realBalanceVnd = realBalanceVnd
        self.bonusBalanceVnd = bonusBalanceVnd
        self.unlockedFeatures = unlockedFeatures
        self.leaderboardAnonymous = leaderboardAnonymous
        self.equippedFrameId = equippedFrameId
        self.avatarUrl = avatarUrl
        self.membershipTier = membershipTier
        self.telegramLinked = telegramLinked
        self.telegramUsername = telegramUsername
        self.telegramLinkedAt = telegramLinkedAt
        self.walletLockedUntil = walletLockedUntil
        self.isWalletLocked = isWalletLocked
        self.lastPasswordResetNoticeAt = lastPasswordResetNoticeAt
        self.lastPasswordResetSource = lastPasswordResetSource
        self.serverNow = serverNow
    }

    enum CodingKeys: String, CodingKey {
        case id, username, hwid, udid
        case expiresAt = "expires_at"
        case maxUses = "max_uses"
        case usedCount = "used_count"
        case remainingUses = "remaining_uses"
        case hasActivePlan = "has_active_plan"
        case dailyUsed = "daily_used"
        case dailyCap = "daily_cap"
        case isUdidVerified = "is_udid_verified"
        case isBanned = "is_banned"
        case totalTopupVnd = "total_topup_vnd"
        case balanceVnd = "balance_vnd"
        case realBalanceVnd = "real_balance_vnd"
        case bonusBalanceVnd = "bonus_balance_vnd"
        case unlockedFeatures = "unlocked_features"
        case leaderboardAnonymous = "leaderboard_anonymous"
        case equippedFrameId = "equipped_frame_id"
        case avatarUrl = "avatar_url"
        case membershipTier = "membership_tier"
        case telegramLinked = "telegram_linked"
        case telegramUsername = "telegram_username"
        case telegramLinkedAt = "telegram_linked_at"
        case walletLockedUntil = "wallet_locked_until"
        case isWalletLocked = "is_wallet_locked"
        case lastPasswordResetNoticeAt = "last_password_reset_notice_at"
        case lastPasswordResetSource = "last_password_reset_source"
        case serverNow = "server_now"
    }

    var isTelegramLinked: Bool {
        telegramLinked ?? false
    }

    var isWalletProtectedLocked: Bool {
        if let isWalletLocked { return isWalletLocked }
        if let walletLockedUntil {
            return walletLockedUntil > Int(Date().timeIntervalSince1970)
        }
        return false
    }

    var walletLockedDate: Date? {
        guard let walletLockedUntil, walletLockedUntil > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(walletLockedUntil))
    }

    var lastPasswordResetDate: Date? {
        guard let lastPasswordResetNoticeAt, lastPasswordResetNoticeAt > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(lastPasswordResetNoticeAt))
    }

    var expiresDate: Date? {
        guard let expiresAt else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(expiresAt))
    }

    var isUnlimited: Bool {
        hasActivePlan && (maxUses == -1 || remainingUses == -1)
    }

    var resolvedBalanceVnd: Int {
        max(0, balanceVnd ?? 0)
    }

    var resolvedBonusBalanceVnd: Int {
        max(0, min(resolvedBalanceVnd, bonusBalanceVnd ?? 0))
    }

    var resolvedRealBalanceVnd: Int {
        if let realBalanceVnd {
            return max(0, realBalanceVnd)
        }
        return max(0, resolvedBalanceVnd - resolvedBonusBalanceVnd)
    }

    func withVerifiedUDID(_ verifiedUDID: String) -> UserProfile {
        UserProfile(
            id: id,
            username: username,
            expiresAt: expiresAt,
            maxUses: maxUses,
            usedCount: usedCount,
            remainingUses: remainingUses,
            hasActivePlan: hasActivePlan,
            dailyUsed: dailyUsed,
            dailyCap: dailyCap,
            hwid: verifiedUDID,
            udid: verifiedUDID,
            isUdidVerified: true,
            isBanned: isBanned,
            totalTopupVnd: totalTopupVnd,
            balanceVnd: balanceVnd,
            realBalanceVnd: realBalanceVnd,
            bonusBalanceVnd: bonusBalanceVnd,
            unlockedFeatures: unlockedFeatures,
            leaderboardAnonymous: leaderboardAnonymous,
            equippedFrameId: equippedFrameId,
            avatarUrl: avatarUrl,
            membershipTier: membershipTier,
            telegramLinked: telegramLinked,
            telegramUsername: telegramUsername,
            telegramLinkedAt: telegramLinkedAt,
            walletLockedUntil: walletLockedUntil,
            isWalletLocked: isWalletLocked,
            lastPasswordResetNoticeAt: lastPasswordResetNoticeAt,
            lastPasswordResetSource: lastPasswordResetSource,
            serverNow: serverNow
        )
    }
}

struct FeaturePricingItem: Decodable, Identifiable, Equatable, Sendable {
    var id: String { featureKey }
    let featureKey: String
    let name: String
    let description: String
    let priceVnd: Int
    let basePriceVnd: Int?
    let maxUsesPerPurchase: Int?
    let isActive: Bool
    let isFree: Bool
    let isUnlocked: Bool
    let unlockedAt: Int?
    let saleMode: String?
    let batchId: Int?
    let batchTitle: String?
    let batchStartsAt: Int?
    let batchEndsAt: Int?
    let batchIsActive: Bool?
    let batchStatus: String?
    let expiresAt: Int?
    let maxUses: Int?
    let usedCount: Int?
    let remainingUses: Int?
    let isExhausted: Bool?
    let canPurchase: Bool?
    let lockReason: String?
    let hasPermanentOverride: Bool?
    let sortOrder: Int
    let updatedAt: Int?
    let serverNow: Int?

    var isBatchMode: Bool {
        (saleMode ?? "permanent").lowercased() == "batch"
    }

    var effectiveMaxUses: Int {
        maxUses ?? maxUsesPerPurchase ?? -1
    }

    var effectiveRemainingUses: Int {
        remainingUses ?? effectiveMaxUses
    }

    var effectiveExpiresTimestamp: Int? {
        if hasPermanentOverride == true {
            return expiresAt
        }
        return expiresAt ?? batchEndsAt
    }

    enum CodingKeys: String, CodingKey {
        case name, description
        case featureKey = "feature_key"
        case priceVnd = "price_vnd"
        case basePriceVnd = "base_price_vnd"
        case maxUsesPerPurchase = "max_uses_per_purchase"
        case isActive = "is_active"
        case isFree = "is_free"
        case isUnlocked = "is_unlocked"
        case unlockedAt = "unlocked_at"
        case saleMode = "sale_mode"
        case batchId = "batch_id"
        case batchTitle = "batch_title"
        case batchStartsAt = "batch_starts_at"
        case batchEndsAt = "batch_ends_at"
        case batchIsActive = "batch_is_active"
        case batchStatus = "batch_status"
        case expiresAt = "expires_at"
        case maxUses = "max_uses"
        case usedCount = "used_count"
        case remainingUses = "remaining_uses"
        case isExhausted = "is_exhausted"
        case canPurchase = "can_purchase"
        case lockReason = "lock_reason"
        case hasPermanentOverride = "has_permanent_override"
        case sortOrder = "sort_order"
        case updatedAt = "updated_at"
        case serverNow = "server_now"
    }
}

struct FeaturesCatalogResponse: Decodable, Equatable, Sendable {
    let ok: Bool
    let balanceVnd: Int
    let unlockedFeatures: [String]
    let features: [FeaturePricingItem]
    let serverNow: Int?

    enum CodingKeys: String, CodingKey {
        case ok, features
        case balanceVnd = "balance_vnd"
        case unlockedFeatures = "unlocked_features"
        case serverNow = "server_now"
    }
}

struct UnlockFeatureResponse: Decodable, Equatable, Sendable {
    let ok: Bool
    let message: String?
    let user: UserProfile
    let feature: FeaturePricingItem
    let alreadyUnlocked: Bool?
    let features: [FeaturePricingItem]
    let serverNow: Int?

    enum CodingKeys: String, CodingKey {
        case ok, message, user, feature, features
        case alreadyUnlocked = "already_unlocked"
        case serverNow = "server_now"
    }
}

struct AuthSessionResponse: Decodable, Equatable, Sendable {
    let ok: Bool
    let message: String?
    let token: String
    let user: UserProfile
}

struct UserMeResponse: Decodable, Equatable, Sendable {
    let ok: Bool
    let user: UserProfile
    let storePlans: [StorePlanOption]?
    let serverNow: Int?

    init(ok: Bool, user: UserProfile, storePlans: [StorePlanOption]? = nil, serverNow: Int? = nil) {
        self.ok = ok
        self.user = user
        self.storePlans = storePlans
        self.serverNow = serverNow
    }

    private enum CodingKeys: String, CodingKey {
        case ok, user
        case storePlans = "store_plans"
        case serverNow = "server_now"
    }
}

struct PurchasePlanRequest: Encodable, Equatable, Sendable {
    let packageId: String
    let udid: String?

    private enum CodingKeys: String, CodingKey {
        case packageId = "package_id"
        case udid
    }
}

struct PurchasePlanResponse: Decodable, Equatable, Sendable {
    let ok: Bool
    let message: String?
    let user: UserProfile
    let packageId: String
    let packageName: String
    let paidVnd: Int
    var bonusVnd: Int? = nil
    let daysAdded: Int

    private enum CodingKeys: String, CodingKey {
        case ok, message, user
        case packageId = "package_id"
        case packageName = "package_name"
        case paidVnd = "paid_vnd"
        case bonusVnd = "bonus_vnd"
        case daysAdded = "days_added"
    }
}

struct RedeemCodeResponse: Decodable, Equatable, Sendable {
    let ok: Bool
    let message: String?
    let code: String?
    let addedDays: Int?
    let addedUses: Int?
    let user: UserProfile

    private enum CodingKeys: String, CodingKey {
        case ok, message, code, user
        case addedDays = "added_days"
        case addedUses = "added_uses"
    }
}

struct OverwritePlanRequest: Encodable, Equatable, Sendable {
    let sourcePaths: [String]
    let targetPaths: [String]
    let targetBundleId: String?
    let targetSubfolder: String?
    let sourceSizes: [String: Int]?
    let udid: String?

    init(
        sourcePaths: [String],
        targetPaths: [String],
        targetBundleId: String?,
        targetSubfolder: String?,
        sourceSizes: [String: Int]?,
        udid: String? = nil
    ) {
        self.sourcePaths = sourcePaths
        self.targetPaths = targetPaths
        self.targetBundleId = targetBundleId
        self.targetSubfolder = targetSubfolder
        self.sourceSizes = sourceSizes
        self.udid = udid
    }

    private enum CodingKeys: String, CodingKey {
        case sourcePaths = "source_paths"
        case targetPaths = "target_paths"
        case targetBundleId = "target_bundle_id"
        case targetSubfolder = "target_subfolder"
        case sourceSizes = "source_sizes"
        case udid
    }
}

struct OverwriteMapping: Decodable, Equatable, Sendable {
    let source: String
    let destination: String
}

struct OverwritePlanResponse: Decodable, Equatable, Sendable {
    let ok: Bool
    let mappings: [OverwriteMapping]
    let skipped: [String]?
    let detectedSourceVersion: String?
    let resolvedTargetVersion: String?
    let note: String?
    let user: UserProfile?

    private enum CodingKeys: String, CodingKey {
        case ok, mappings, skipped, note, user
        case detectedSourceVersion = "detected_source_version"
        case resolvedTargetVersion = "resolved_target_version"
    }
}

struct ConvertHeaderResponseBody: Decodable {
    let ok: Bool
    let mode: String
    let passwordProtected: Bool
    let header: [String: AnyCodable]
    let toc: [AnyCodable]
    let note: String?
    let acceptedBytes: Int
    let contentKeyB64: String?
    let keyFingerprint: String?
    let keyMode: String?
    let isPasswordProtected: Bool?
    let serverWrappedKeyB64: String?
    let packageBytesB64: String?
    let payloadBytesB64: String?
    let zipBytesB64: String?
    let packageId: String?
    let schemaVersion: Int?
    let kdfSaltB64: String?
    let kdfIterations: Int?
    let wrappedContentKeyB64: String?
    let publicContentKeyB64: String?
    let user: UserProfile?

    private enum CodingKeys: String, CodingKey {
        case ok
        case mode
        case passwordProtected = "password_protected"
        case header
        case toc
        case note
        case acceptedBytes = "accepted_bytes"
        case contentKeyB64 = "content_key_b64"
        case keyFingerprint = "key_fingerprint"
        case keyMode = "key_mode"
        case isPasswordProtected = "is_password_protected"
        case serverWrappedKeyB64 = "server_wrapped_key_b64"
        case packageBytesB64 = "package_bytes_b64"
        case payloadBytesB64 = "payload_bytes_b64"
        case zipBytesB64 = "zip_bytes_b64"
        case packageId = "package_id"
        case schemaVersion = "schema_version"
        case kdfSaltB64 = "kdf_salt_b64"
        case kdfIterations = "kdf_iterations"
        case wrappedContentKeyB64 = "wrapped_content_key_b64"
        case publicContentKeyB64 = "public_content_key_b64"
        case user
    }
}

struct ConvertHeaderResponse {
    let ok: Bool
    let mode: String
    let passwordProtected: Bool
    let header: [String: AnyCodable]
    let toc: [AnyCodable]
    let note: String?
    let acceptedBytes: Int
    let contentKeyB64: String?
    let keyFingerprint: String?
    let keyMode: String?
    let isPasswordProtected: Bool?
    let serverWrappedKeyB64: String?
    let packageBytesB64: String?
    let payloadBytesB64: String?
    let zipBytesB64: String?
    let packageId: String?
    let schemaVersion: Int?
    let kdfSaltB64: String?
    let kdfIterations: Int?
    let wrappedContentKeyB64: String?
    let publicContentKeyB64: String?
    let user: UserProfile?
}

struct MergePlanResponseBody: Decodable {
    let ok: Bool
    let acceptedBytes: Int
    let mergePlan: MergePlanBody?
    let configFiles: [String]?
    let zipBytesB64: String?
    let note: String?
    let user: UserProfile?

    private enum CodingKeys: String, CodingKey {
        case ok
        case acceptedBytes = "accepted_bytes"
        case mergePlan = "merge_plan"
        case configFiles = "config_files"
        case zipBytesB64 = "zip_bytes_b64"
        case note
        case user
    }
}

struct MergePlanBody: Decodable {
    let outputFilename: String?
    let fileCount: Int?
    let conflicts: Int?
    let files: [MergePlanFile]?
    let loadedMods: [LoadedModBody]?
    let bundleVersions: [BundleVersionBody]?
    let note: String?
    let baseModIndex: Int?
    let isolateHudOnConflict: Bool?

    private enum CodingKeys: String, CodingKey {
        case outputFilename = "output_filename"
        case fileCount = "file_count"
        case conflicts
        case files
        case loadedMods = "loaded_mods"
        case bundleVersions = "bundle_versions"
        case note
        case baseModIndex = "base_mod_index"
        case isolateHudOnConflict = "isolate_hud_on_conflict"
    }
}

struct MergePlanFile: Decodable {
    let path: String
    let size: Int
}

struct LoadedModBody: Decodable {
    let name: String
    let explicitVersion: String?
    let heroIDs: [Int]?
    let skinIDs: [Int]?

    private enum CodingKeys: String, CodingKey {
        case name
        case explicitVersion = "explicit_ver"
        case heroIDs = "hero_ids"
        case skinIDs = "skin_ids"
    }
}

struct BundleVersionBody: Decodable {
    let modName: String?
    let detectedVersion: String?
    let versionTuple: [Int]?
    let buildNumber: Int?

    private enum CodingKeys: String, CodingKey {
        case modName = "mod_name"
        case detectedVersion = "detected_version"
        case versionTuple = "version_tuple"
        case buildNumber = "build_number"
    }
}

struct MergePlanResponse {
    let ok: Bool
    let acceptedBytes: Int
    let mergePlan: MergePlanBody?
    let configFiles: [String]?
    let zipBytesB64: String?
    let note: String?
    let user: UserProfile?
}

struct MergePlanExecutionResult {
    let response: MergePlanResponse
    let resultBundleData: Data?
}

struct MergeJobSubmitBody: Decodable {
    let ok: Bool
    let jobId: String
    let status: String
    let position: Int?
    let queueLength: Int?
    let pollIntervalMs: Int?

    private enum CodingKeys: String, CodingKey {
        case ok
        case jobId = "job_id"
        case status
        case position
        case queueLength = "queue_length"
        case pollIntervalMs = "poll_interval_ms"
    }
}

struct MergeJobStatusBody: Decodable {
    let ok: Bool
    let jobId: String?
    let status: String
    let position: Int?
    let queueLength: Int?
    let errorCode: Int?
    let detail: String?
    let hasResultZip: Bool?
    let acceptedBytes: Int?
    let mergePlan: MergePlanBody?
    let configFiles: [String]?
    let zipBytesB64: String?
    let note: String?
    let user: UserProfile?

    private enum CodingKeys: String, CodingKey {
        case ok
        case jobId = "job_id"
        case status
        case position
        case queueLength = "queue_length"
        case errorCode = "error_code"
        case detail
        case hasResultZip = "has_result_zip"
        case acceptedBytes = "accepted_bytes"
        case mergePlan = "merge_plan"
        case configFiles = "config_files"
        case zipBytesB64 = "zip_bytes_b64"
        case note
        case user
    }
}

struct AOVHeroCatalogItem: Identifiable, Codable, Equatable, Sendable {
    let heroID: Int
    let name: String
    let iconURL: String?
    let modCount: Int

    var id: Int { heroID }

    var resolvedIconURL: URL? {
        APIService.resolveMediaURL(iconURL)
    }

    private enum CodingKeys: String, CodingKey {
        case heroID = "hero_id"
        case name
        case iconURL = "icon_url"
        case modCount = "mod_count"
    }
}

private struct AOVHeroCatalogResponse: Codable {
    let ok: Bool
    let heroes: [AOVHeroCatalogItem]
}

struct ModCatalogItem: Identifiable, Codable, Equatable, Sendable {
    let id: Int
    let name: String
    let heroName: String
    let skinName: String
    let heroID: Int?
    let resourceVersion: String
    let version: String?
    let category: String
    var frameEffect: String? = nil
    var priceVnd: Int? = nil
    var basePriceVnd: Int? = nil
    var protectNoExport: Bool? = nil
    var previewVideoURL: String? = nil
    var description: String? = nil
    var purchaseStorageDays: Int? = nil
    var requires3sTier: Bool? = nil
    var isLockedByTier: Bool? = nil
    var requiredTopupVnd: Int? = nil
    var isPurchased: Bool? = nil
    var purchaseExpiresAt: Int? = nil
    var purchasedAt: Int? = nil
    let skinIconURL: String?
    let heroIconURL: String?
    let fileName: String
    let fileSize: Int64
    let sha256: String
    var downloadCount: Int
    let createdAt: Int
    var purchaseCount: Int? = nil
    var pricePaidVnd: Int? = nil

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case heroName = "hero_name"
        case skinName = "skin_name"
        case heroID = "hero_id"
        case resourceVersion = "resource_version"
        case version
        case category
        case frameEffect = "frame_effect"
        case priceVnd = "price_vnd"
        case basePriceVnd = "base_price_vnd"
        case protectNoExport = "protect_no_export"
        case previewVideoURL = "preview_video_url"
        case description
        case purchaseStorageDays = "purchase_storage_days"
        case requires3sTier = "requires_3s_tier"
        case isLockedByTier = "is_locked_by_tier"
        case requiredTopupVnd = "required_topup_vnd"
        case isPurchased = "is_purchased"
        case purchaseExpiresAt = "purchase_expires_at"
        case purchasedAt = "purchased_at"
        case skinIconURL = "skin_icon_url"
        case heroIconURL = "hero_icon_url"
        case fileName = "file_name"
        case fileSize = "file_size"
        case sha256
        case downloadCount = "download_count"
        case purchaseCount = "purchase_count"
        case pricePaidVnd = "price_paid_vnd"
        case createdAt = "created_at"
    }

    var isProtectedNoExport: Bool {
        protectNoExport == true
    }

    var resolvedPreviewVideoURL: URL? {
        let raw = (previewVideoURL ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty,
              let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }
        return url
    }

    var resolvedDescription: String {
        (description ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var resolvedStorageDays: Int {
        max(0, purchaseStorageDays ?? 3)
    }

    var isPermanentPurchase: Bool {
        guard isPurchased == true else { return false }
        return purchaseExpiresAt == 0
    }

    var resolvedPurchaseCount: Int {
        max(0, max(purchaseCount ?? 0, downloadCount))
    }

    var isTierLocked: Bool {
        isLockedByTier == true
    }

    var resolvedPriceVnd: Int {
        if let p = priceVnd { return max(0, p) }
        let lower = category.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return (lower == "skin" || lower == "bundle") ? 500 : 0
    }

    var isPurchasedActive: Bool {
        guard isPurchased == true else { return false }
        if let exp = purchaseExpiresAt {
            if exp == 0 { return true }
            return Double(exp) > Date().timeIntervalSince1970
        }
        return true
    }

    var purchaseRemainingSeconds: TimeInterval? {
        guard isPurchasedActive, let exp = purchaseExpiresAt, exp > 0 else { return nil }
        return max(0, Double(exp) - Date().timeIntervalSince1970)
    }

    /// URL icon riêng của skin/mod. KHÔNG fallback về hero icon để tránh nhầm lẫn giữa
    /// icon folder tướng và icon skin trong danh sách. Khi nil → UI dùng initial tên skin.
    var effectiveSkinIconURL: String? {
        let primary = skinIconURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return primary.isEmpty ? nil : primary
    }

    var resolvedSkinIconURL: URL? {
        APIService.resolveMediaURL(effectiveSkinIconURL)
    }

    var rawCategoryKey: String {
        category.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    var normalizedCategory: String {
        let lower = category.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower == "button" || lower == "bundle" || lower == "skin" {
            return lower
        }
        return "skin"
    }

    var displayVersion: String {
        let cleanVersion = version?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return cleanVersion.isEmpty ? resourceVersion : cleanVersion
    }

    var originalFileExtension: String {
        let ext = URL(fileURLWithPath: fileName.trimmingCharacters(in: .whitespacesAndNewlines))
            .pathExtension
            .lowercased()
            .filter { $0.isLetter || $0.isNumber }
        return String(ext.prefix(15))
    }

    var isTotoPackage: Bool {
        originalFileExtension == "toto"
    }

    var isGenericFilePack: Bool {
        normalizedCategory == "file_tong_hop"
    }

    var exportFileName: String {
        let hero = heroName.trimmingCharacters(in: .whitespacesAndNewlines)
        let skin = skinName.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title: String
        if !hero.isEmpty && !skin.isEmpty {
            title = "\(hero) - \(skin)"
        } else {
            title = [displayName, hero, skin].first(where: { !$0.isEmpty }) ?? "Mod"
        }
        let forbidden = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\:*?\"<>|"))
        var stem = title.components(separatedBy: forbidden).joined(separator: "_")
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let origExt = originalFileExtension
        let targetExt: String
        if isGenericFilePack && !origExt.isEmpty {
            targetExt = origExt
        } else {
            targetExt = isTotoPackage ? "toto" : "zip"
        }
        if !targetExt.isEmpty && stem.lowercased().hasSuffix(".\(targetExt)") {
            stem = String(stem.dropLast(targetExt.count + 1))
        } else if stem.lowercased().hasSuffix(".zip") {
            stem = String(stem.dropLast(4))
        } else if stem.lowercased().hasSuffix(".toto") {
            stem = String(stem.dropLast(5))
        }
        let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "."))
        stem = stem.trimmingCharacters(in: trim)
        while stem.utf8.count > 240 { stem.removeLast() }
        stem = stem.trimmingCharacters(in: trim)
        let safeStem = stem.isEmpty ? "File" : stem
        return targetExt.isEmpty ? safeStem : "\(safeStem).\(targetExt)"
    }
}

struct ModCatalogResponseBody: Decodable {
    let ok: Bool
    let mods: [ModCatalogItem]
    let purchaseStorageDays: Int?

    private enum CodingKeys: String, CodingKey {
        case ok, mods
        case purchaseStorageDays = "purchase_storage_days"
    }
}

struct PurchasedModsResponseBody: Decodable, Sendable {
    let ok: Bool
    let purchases: [ModCatalogItem]
    let storageDays: Int?

    private enum CodingKeys: String, CodingKey {
        case ok, purchases
        case storageDays = "storage_days"
    }
}

struct PurchasedModReceipt: Decodable, Equatable, Sendable {
    let modId: Int
    let name: String?
    let pricePaidVnd: Int?
    let purchasedAt: Int?
    let expiresAt: Int?
    let alreadyOwned: Bool?

    private enum CodingKeys: String, CodingKey {
        case modId = "mod_id"
        case name
        case pricePaidVnd = "price_paid_vnd"
        case purchasedAt = "purchased_at"
        case expiresAt = "expires_at"
        case alreadyOwned = "already_owned"
    }
}

struct ModPurchaseResponseBody: Decodable, Sendable {
    let ok: Bool
    let message: String?
    let user: UserProfile
    let purchased: [PurchasedModReceipt]
    let alreadyOwnedIds: [Int]?
    let totalPaidVnd: Int
    let storageDays: Int?

    private enum CodingKeys: String, CodingKey {
        case ok, message, user, purchased
        case alreadyOwnedIds = "already_owned_ids"
        case totalPaidVnd = "total_paid_vnd"
        case storageDays = "storage_days"
    }
}

// MARK: - Update Mod Skin (100% Server-Authoritative + SHA-256 Snapshot Cache)

struct ModUpdaterResourcesStatusResponse: Codable, Equatable, Sendable {
    let ok: Bool
    let cached: Bool
    let sha256: String?
    let gameVersion: String?
    let versionTxt: String?

    private enum CodingKeys: String, CodingKey {
        case ok, cached, sha256
        case gameVersion = "game_version"
        case versionTxt = "version_txt"
    }
}

struct ModUpdaterInspectionItem: Codable, Equatable, Sendable, Identifiable {
    let heroID: Int
    let heroName: String
    let sourceSkinID: Int
    let sourceSkinName: String
    let applyToAllSkins: Bool?
    let mappingLabels: [String]?

    var id: String { "\(heroID)-\(sourceSkinID)" }

    private enum CodingKeys: String, CodingKey {
        case heroID = "hero_id"
        case heroName = "hero_name"
        case sourceSkinID = "source_skin_id"
        case sourceSkinName = "source_skin_name"
        case applyToAllSkins = "apply_to_all_skins"
        case mappingLabels = "mapping_labels"
    }
}

struct ModUpdaterInspectionResponse: Codable, Equatable, Sendable {
    let ok: Bool
    let filename: String?
    let inputFormat: String?
    let oldGameVersion: String?
    let oldVersionTxt: String?
    let targetGameVersion: String?
    let targetVersionTxt: String?
    let needsVersionUpgrade: Bool?
    let detectedMode: String?
    let detectedStream: String?
    let cameraPercent: Double?
    let heroCount: Int?
    let skinCount: Int?
    let customAssetbundleCount: Int?
    let customAssetbundlePaths: [String]?
    let items: [ModUpdaterInspectionItem]?
    let user: UserProfile?

    private enum CodingKeys: String, CodingKey {
        case ok, filename, items, user
        case inputFormat = "input_format"
        case oldGameVersion = "old_game_version"
        case oldVersionTxt = "old_version_txt"
        case targetGameVersion = "target_game_version"
        case targetVersionTxt = "target_version_txt"
        case needsVersionUpgrade = "needs_version_upgrade"
        case detectedMode = "detected_mode"
        case detectedStream = "detected_stream"
        case cameraPercent = "camera_percent"
        case heroCount = "hero_count"
        case skinCount = "skin_count"
        case customAssetbundleCount = "custom_assetbundle_count"
        case customAssetbundlePaths = "custom_assetbundle_paths"
    }
}

struct ModUpdaterUpdateResponse: Codable, Equatable, Sendable {
    let ok: Bool
    let resultID: String
    let filename: String
    let outputFormat: String?
    let sizeBytes: Int64
    let sha256: String
    let engineTier: String?
    let targetGameVersion: String?
    let targetVersionTxt: String?
    let clientRepackBundlePaths: [String]?
    let inspection: ModUpdaterInspectionResponse?
    let user: UserProfile?

    private enum CodingKeys: String, CodingKey {
        case ok, filename, sha256, inspection, user
        case resultID = "result_id"
        case outputFormat = "output_format"
        case sizeBytes = "size_bytes"
        case engineTier = "engine_tier"
        case targetGameVersion = "target_game_version"
        case targetVersionTxt = "target_version_txt"
        case clientRepackBundlePaths = "client_repack_bundle_paths"
    }
}

extension APIService {
    private static let modUpdaterChunkThresholdBytes: Int64 = 3 * 1024 * 1024

    func checkModUpdaterResourcesStatus(
        sha256: String,
        token: String,
        hwid: String
    ) async -> Result<ModUpdaterResourcesStatusResponse, APIServiceError> {
        let cleanSHA = sha256.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard cleanSHA.count == 64,
              var components = URLComponents(
                  url: baseURL.appendingPathComponent("api/v1/mod-updater/resources-status"),
                  resolvingAgainstBaseURL: false
              ) else {
            return .failure(.invalidConfiguration)
        }
        components.queryItems = [URLQueryItem(name: "sha256", value: cleanSHA)]
        guard let url = components.url else { return .failure(.invalidConfiguration) }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        applyAuthHeaders(to: &request, token: token, hwid: hwid)
        signRequest(&request)

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failure(.invalidResponse)
            }
            guard (200..<300).contains(http.statusCode) else {
                let msg = Self.errorMessage(from: data)
                handleHTTPErrorStatus(http, message: msg)
                return .failure(.serverRejected(status: http.statusCode, message: msg))
            }
            return .success(try parseJSON(ModUpdaterResourcesStatusResponse.self, from: data))
        } catch {
            return .failure(Self.failure(from: error))
        }
    }

    func uploadModUpdaterResourcesSnapshot(
        fileURL: URL,
        sha256: String,
        token: String,
        hwid: String,
        onUploadBytes: (@Sendable (Int64, Int64) -> Void)? = nil,
        onChunkProgress: (@Sendable (Int, Int) -> Void)? = nil
    ) async -> Result<ModUpdaterResourcesStatusResponse, APIServiceError> {
        let fileSize = Int64((try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        guard fileSize > 0, fileSize <= APIService.maximumMergeBundleBytes else {
            return .failure(.payloadTooLarge)
        }

        var fields: [String: String] = ["sha256": sha256.lowercased()]
        if !hwid.isEmpty { fields["udid"] = hwid }

        var sendFiles: [URL] = [fileURL]
        if fileSize > Self.modUpdaterChunkThresholdBytes {
            let uploadID = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            let chunkRes = await uploadMergeChunks(
                fileURL: fileURL,
                fileSize: fileSize,
                uploadID: uploadID,
                token: token,
                hwid: hwid,
                onByteProgress: { sent, total, _, _ in
                    onUploadBytes?(sent, total)
                }
            ) { stage in
                if case .uploadingChunk(let idx, let total) = stage {
                    onChunkProgress?(idx, total)
                }
            }
            switch chunkRes {
            case .success(let maybeTotal):
                if let totalChunks = maybeTotal {
                    fields["upload_id"] = uploadID
                    fields["total_chunks"] = String(totalChunks)
                    sendFiles = []
                }
            case .failure(let err):
                return .failure(err)
            }
        }
        if !sendFiles.isEmpty, fileSize > APIService.maximumSingleMergeUploadBytes {
            return .failure(.payloadTooLarge)
        }

        do {
            let body = try buildMultipartBody(
                fields: fields,
                fileURLs: sendFiles,
                fileFieldName: "file"
            )
            var request = URLRequest(url: baseURL.appendingPathComponent("api/v1/mod-updater/resources"))
            request.httpMethod = "POST"
            request.setValue("multipart/form-data; boundary=\(body.boundary)", forHTTPHeaderField: "Content-Type")
            applyAuthHeaders(to: &request, token: token, hwid: hwid)
            request.timeoutInterval = APIService.mergeTimeout
            signRequest(&request)

            var directProgress: (@Sendable (Int64, Int64) -> Void)? = nil
            if !sendFiles.isEmpty, let uploadBytesHandler = onUploadBytes {
                let capturedSize = fileSize
                directProgress = { @Sendable sent, total in
                    uploadBytesHandler(sent, total > 0 ? total : capturedSize)
                }
            }

            let (data, response) = try await upload(request, body: body, onProgress: directProgress)
            guard let http = response as? HTTPURLResponse else {
                return .failure(.invalidResponse)
            }
            guard (200..<300).contains(http.statusCode) else {
                let msg = Self.errorMessage(from: data)
                handleHTTPErrorStatus(http, message: msg)
                return .failure(.serverRejected(status: http.statusCode, message: msg))
            }
            return .success(try parseJSON(ModUpdaterResourcesStatusResponse.self, from: data))
        } catch {
            return .failure(Self.failure(from: error))
        }
    }

    func inspectOldModOnServer(
        resourcesSHA256: String,
        fileURL: URL,
        fileName: String,
        inputPassword: String?,
        token: String,
        hwid: String
    ) async -> Result<ModUpdaterInspectionResponse, APIServiceError> {
        let fileSize = Int64((try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        guard fileSize > 0, fileSize <= APIService.maximumMergeBundleBytes else {
            return .failure(.payloadTooLarge)
        }

        var fields: [String: String] = [
            "resources_sha256": resourcesSHA256.lowercased(),
            "filename": fileName,
        ]
        if let pw = inputPassword?.trimmingCharacters(in: .whitespacesAndNewlines), !pw.isEmpty {
            fields["input_password"] = pw
        }
        if !hwid.isEmpty { fields["udid"] = hwid }

        var sendFiles: [URL] = [fileURL]
        if fileSize > Self.modUpdaterChunkThresholdBytes {
            let uploadID = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            let chunkRes = await uploadMergeChunks(
                fileURL: fileURL,
                fileSize: fileSize,
                uploadID: uploadID,
                token: token,
                hwid: hwid
            ) { _ in }
            switch chunkRes {
            case .success(let maybeTotal):
                if let totalChunks = maybeTotal {
                    fields["upload_id"] = uploadID
                    fields["total_chunks"] = String(totalChunks)
                    sendFiles = []
                }
            case .failure(let err):
                return .failure(err)
            }
        }
        if !sendFiles.isEmpty, fileSize > APIService.maximumSingleMergeUploadBytes {
            return .failure(.payloadTooLarge)
        }

        do {
            let body = try buildMultipartBody(fields: fields, fileURLs: sendFiles, fileFieldName: "file")
            var request = URLRequest(url: baseURL.appendingPathComponent("api/v1/mod-updater/inspect"))
            request.httpMethod = "POST"
            request.setValue("multipart/form-data; boundary=\(body.boundary)", forHTTPHeaderField: "Content-Type")
            applyAuthHeaders(to: &request, token: token, hwid: hwid)
            request.timeoutInterval = APIService.mergeTimeout
            signRequest(&request)

            let (data, response) = try await upload(request, body: body)
            guard let http = response as? HTTPURLResponse else {
                return .failure(.invalidResponse)
            }
            guard (200..<300).contains(http.statusCode) else {
                let msg = Self.errorMessage(from: data)
                handleHTTPErrorStatus(http, message: msg)
                return .failure(.serverRejected(status: http.statusCode, message: msg))
            }
            let decoded = try parseJSON(ModUpdaterInspectionResponse.self, from: data)
            if let user = decoded.user {
                notifyUserProfileUpdated(user)
            }
            return .success(decoded)
        } catch {
            return .failure(Self.failure(from: error))
        }
    }

    func updateOldModOnServer(
        resourcesSHA256: String,
        fileURL: URL,
        fileName: String,
        optionsJSON: String,
        destinationURL: URL,
        token: String,
        hwid: String,
        gateID: String? = nil,
        onUploadBytes: (@Sendable (Int64, Int64) -> Void)? = nil,
        onServerCompiling: (@Sendable () -> Void)? = nil,
        onDownloadBytes: (@Sendable (Int64, Int64) -> Void)? = nil,
        onChunkProgress: (@Sendable (Int, Int) -> Void)? = nil
    ) async -> Result<ModUpdaterUpdateResponse, APIServiceError> {
        let fileSize = Int64((try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        guard fileSize > 0, fileSize <= APIService.maximumMergeBundleBytes else {
            return .failure(.payloadTooLarge)
        }

        var fields: [String: String] = [
            "resources_sha256": resourcesSHA256.lowercased(),
            "filename": fileName,
            "options_json": optionsJSON,
        ]
        if !hwid.isEmpty { fields["udid"] = hwid }

        var sendFiles: [URL] = [fileURL]
        if fileSize > Self.modUpdaterChunkThresholdBytes {
            let uploadID = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            let chunkRes = await uploadMergeChunks(
                fileURL: fileURL,
                fileSize: fileSize,
                uploadID: uploadID,
                token: token,
                hwid: hwid,
                onByteProgress: { sent, total, _, _ in
                    onUploadBytes?(sent, total)
                }
            ) { stage in
                if case .uploadingChunk(let idx, let total) = stage {
                    onChunkProgress?(idx, total)
                }
            }
            switch chunkRes {
            case .success(let maybeTotal):
                if let totalChunks = maybeTotal {
                    fields["upload_id"] = uploadID
                    fields["total_chunks"] = String(totalChunks)
                    sendFiles = []
                }
            case .failure(let err):
                return .failure(err)
            }
        }
        if !sendFiles.isEmpty, fileSize > APIService.maximumSingleMergeUploadBytes {
            return .failure(.payloadTooLarge)
        }

        do {
            let body = try buildMultipartBody(fields: fields, fileURLs: sendFiles, fileFieldName: "file")
            var request = URLRequest(url: baseURL.appendingPathComponent("api/v1/mod-updater/update"))
            request.httpMethod = "POST"
            request.setValue("multipart/form-data; boundary=\(body.boundary)", forHTTPHeaderField: "Content-Type")
            applyAuthHeaders(to: &request, token: token, hwid: hwid)
            if let cleanGate = gateID?.trimmingCharacters(in: .whitespacesAndNewlines), !cleanGate.isEmpty {
                request.setValue(cleanGate, forHTTPHeaderField: "X-Catalog-Gate")
            }
            request.timeoutInterval = APIService.mergeTimeout
            signRequest(&request)

            var directProgress: (@Sendable (Int64, Int64) -> Void)? = nil
            if !sendFiles.isEmpty, let uploadBytesHandler = onUploadBytes {
                let capturedSize = fileSize
                let compilingHandler = onServerCompiling
                directProgress = { @Sendable sent, total in
                    uploadBytesHandler(sent, total > 0 ? total : capturedSize)
                    if total > 0 && sent >= total {
                        compilingHandler?()
                    }
                }
            }

            if sendFiles.isEmpty {
                onServerCompiling?()
            }
            let (data, response) = try await upload(request, body: body, onProgress: directProgress)
            guard let http = response as? HTTPURLResponse else {
                return .failure(.invalidResponse)
            }
            guard (200..<300).contains(http.statusCode) else {
                let msg = Self.errorMessage(from: data)
                handleHTTPErrorStatus(http, message: msg)
                return .failure(.serverRejected(status: http.statusCode, message: msg))
            }
            let decoded = try parseJSON(ModUpdaterUpdateResponse.self, from: data)
            if let user = decoded.user {
                notifyUserProfileUpdated(user)
            }

            // Stream result binary from `/api/v1/mod-updater/result?result_id=...`
            guard var dlComps = URLComponents(
                url: baseURL.appendingPathComponent("api/v1/mod-updater/result"),
                resolvingAgainstBaseURL: false
            ) else {
                return .failure(.invalidConfiguration)
            }
            dlComps.queryItems = [URLQueryItem(name: "result_id", value: decoded.resultID)]
            guard let dlURL = dlComps.url else { return .failure(.invalidConfiguration) }

            let fm = FileManager.default
            var downloaded = false
            var lastDLError: APIServiceError = .invalidResponse
            for attempt in 0..<2 {
                var dlReq = URLRequest(url: dlURL)
                dlReq.httpMethod = "GET"
                applyAuthHeaders(to: &dlReq, token: token, hwid: hwid)
                dlReq.timeoutInterval = APIService.mergeTimeout
                signRequest(&dlReq)
                switch await downloadToTemporaryFile(
                    request: dlReq,
                    expectedBytes: decoded.sizeBytes,
                    onProgress: onDownloadBytes
                ) {
                case .success(let tempDLURL):
                    defer { try? fm.removeItem(at: tempDLURL) }
                    do {
                        try? fm.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                        if fm.fileExists(atPath: destinationURL.path) {
                            try? fm.removeItem(at: destinationURL)
                        }
                        try fm.moveItem(at: tempDLURL, to: destinationURL)
                        downloaded = true
                    } catch {
                        return .failure(.ioFailure(error.localizedDescription))
                    }
                case .failure(let err):
                    if case .serverRejected = err {
                        return .failure(err)
                    }
                    lastDLError = err
                    if attempt == 0 {
                        try? await Task.sleep(nanoseconds: 1_000_000_000)
                    }
                }
                if downloaded { break }
            }
            guard downloaded else { return .failure(lastDLError) }

            // Verify SHA-256 integrity on disk
            let actualSHA = try Self.sha256HexOfFile(at: destinationURL)
            guard actualSHA == decoded.sha256.lowercased() else {
                try? fm.removeItem(at: destinationURL)
                return .failure(.ioFailure(AppLanguage.current.text("modstore.error.checksum_mismatch")))
            }

            return .success(decoded)
        } catch {
            return .failure(Self.failure(from: error))
        }
    }

    private static func sha256HexOfFile(at url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1024 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Catalog Link4m Gate (Server-Verified One-Time Action Ticket)

struct CatalogGateStartResponse: Decodable, Equatable, Sendable {
    let ok: Bool
    let required: Bool
    let gateID: String?
    let shortURL: String?
    let provider: String?
    let minWaitSeconds: Int?
    let expiresAt: Int?

    private enum CodingKeys: String, CodingKey {
        case ok, required, provider
        case gateID = "gate_id"
        case shortURL = "short_url"
        case minWaitSeconds = "min_wait_seconds"
        case expiresAt = "expires_at"
    }
}

struct CatalogGateStatusResponse: Decodable, Equatable, Sendable {
    let ok: Bool
    let gateID: String
    let action: String
    let status: String
    let provider: String?

    private enum CodingKeys: String, CodingKey {
        case ok, action, status, provider
        case gateID = "gate_id"
    }
}

extension APIService {
    func startCatalogGate(
        action: String,
        token: String,
        hwid: String
    ) async -> Result<CatalogGateStartResponse, APIServiceError> {
        struct StartBody: Encodable {
            let action: String
            let udid: String?
        }
        let body = StartBody(action: action, udid: hwid.isEmpty ? nil : hwid)
        return await postJSON(
            "api/v1/catalog-gate/start",
            body: body,
            token: token,
            hwid: hwid
        )
    }

    func checkCatalogGateStatus(
        gateID: String,
        token: String,
        hwid: String
    ) async -> Result<CatalogGateStatusResponse, APIServiceError> {
        guard var components = URLComponents(
            url: baseURL.appendingPathComponent("api/v1/catalog-gate/status"),
            resolvingAgainstBaseURL: false
        ) else {
            return .failure(.invalidConfiguration)
        }
        components.queryItems = [URLQueryItem(name: "gate_id", value: gateID)]
        guard let url = components.url else { return .failure(.invalidConfiguration) }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        applyAuthHeaders(to: &request, token: token, hwid: hwid)
        signRequest(&request)

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failure(.invalidResponse)
            }
            guard (200..<300).contains(http.statusCode) else {
                let msg = Self.errorMessage(from: data)
                if http.statusCode == 401 { notifyUnauthorized(msg) }
                return .failure(.serverRejected(status: http.statusCode, message: msg))
            }
            return .success(try parseJSON(CatalogGateStatusResponse.self, from: data))
        } catch {
            return .failure(Self.failure(from: error))
        }
    }
}

// MARK: - Cộng đồng: Chat Realtime, Khung Danh Hiệu & Bảng Xếp Hạng Nạp

struct TitleFrameInfo: Codable, Equatable, Identifiable, Sendable {
    let id: Int
    let slug: String
    let name: String
    let description: String
    let category: String
    let tier: Int
    let unlockThreshold: Int
    let isAnimated: Bool
    let effectStyle: String
    let primaryColor: String
    let secondaryColor: String
    let textColor: String
    let badgeIcon: String
    let hasImage: Bool
    let imageUrl: String?
    let isUnlocked: Bool?
    let isEquipped: Bool?

    private enum CodingKeys: String, CodingKey {
        case id, slug, name, description, category, tier
        case unlockThreshold = "unlock_threshold"
        case isAnimated = "is_animated"
        case effectStyle = "effect_style"
        case primaryColor = "primary_color"
        case secondaryColor = "secondary_color"
        case textColor = "text_color"
        case badgeIcon = "badge_icon"
        case hasImage = "has_image"
        case imageUrl = "image_url"
        case isUnlocked = "is_unlocked"
        case isEquipped = "is_equipped"
    }
}

// MARK: - Diễn đàn (Forum)

struct ForumPostImage: Codable, Equatable, Identifiable, Sendable {
    let id: Int
    let url: String
}

struct ForumPostSummary: Codable, Equatable, Identifiable, Sendable {
    let id: Int
    let userId: Int
    let username: String
    let avatarUrl: String?
    let frame: TitleFrameInfo?
    let title: String
    let content: String?
    let isPinned: Bool
    let isLiked: Bool
    let likeCount: Int
    let commentCount: Int
    let isMine: Bool
    let createdAt: Int
    let createdAtVn: String
    let updatedAt: Int

    private enum CodingKeys: String, CodingKey {
        case id, username, frame, title
        case userId = "user_id"
        case avatarUrl = "avatar_url"
        case content = "content_preview"
        case isPinned = "is_pinned"
        case isLiked = "is_liked"
        case likeCount = "like_count"
        case commentCount = "comment_count"
        case isMine = "is_mine"
        case createdAt = "created_at"
        case createdAtVn = "created_at_vn"
        case updatedAt = "updated_at"
    }
}

extension ForumPostSummary {
    init(stubPostId: Int, title: String) {
        self.init(
            id: stubPostId,
            userId: 0,
            username: "",
            avatarUrl: nil,
            frame: nil,
            title: title,
            content: nil,
            isPinned: false,
            isLiked: false,
            likeCount: 0,
            commentCount: 0,
            isMine: false,
            createdAt: 0,
            createdAtVn: "",
            updatedAt: 0
        )
    }
}

struct ForumComment: Codable, Equatable, Identifiable, Sendable {
    let id: Int
    let postId: Int
    let userId: Int
    let username: String
    let avatarUrl: String?
    let frame: TitleFrameInfo?
    let parentId: Int?
    let content: String
    let isMine: Bool
    let createdAt: Int
    let createdAtVn: String
    let replies: [ForumComment]?

    private enum CodingKeys: String, CodingKey {
        case id, username, frame, content, replies
        case postId = "post_id"
        case userId = "user_id"
        case avatarUrl = "avatar_url"
        case parentId = "parent_id"
        case isMine = "is_mine"
        case createdAt = "created_at"
        case createdAtVn = "created_at_vn"
    }
}

struct ForumPostDetail: Codable, Equatable, Identifiable, Sendable {
    let id: Int
    let userId: Int
    let username: String
    let avatarUrl: String?
    let frame: TitleFrameInfo?
    let title: String
    let content: String
    let images: [ForumPostImage]
    let comments: [ForumComment]
    let isPinned: Bool
    let isLiked: Bool
    let likeCount: Int
    let commentCount: Int
    let isMine: Bool
    let createdAt: Int
    let createdAtVn: String
    let updatedAt: Int

    private enum CodingKeys: String, CodingKey {
        case id, username, frame, title, content, images, comments
        case userId = "user_id"
        case avatarUrl = "avatar_url"
        case isPinned = "is_pinned"
        case isLiked = "is_liked"
        case likeCount = "like_count"
        case commentCount = "comment_count"
        case isMine = "is_mine"
        case createdAt = "created_at"
        case createdAtVn = "created_at_vn"
        case updatedAt = "updated_at"
    }

    var summary: ForumPostSummary {
        ForumPostSummary(
            id: id,
            userId: userId,
            username: username,
            avatarUrl: avatarUrl,
            frame: frame,
            title: title,
            content: String(content.prefix(280)),
            isPinned: isPinned,
            isLiked: isLiked,
            likeCount: likeCount,
            commentCount: commentCount,
            isMine: isMine,
            createdAt: createdAt,
            createdAtVn: createdAtVn,
            updatedAt: updatedAt
        )
    }
}

struct ForumPostsResponse: Decodable, Equatable, Sendable {
    let ok: Bool
    let posts: [ForumPostSummary]
}

struct ForumPostResponse: Decodable, Equatable, Sendable {
    let ok: Bool
    let message: String?
    let post: ForumPostDetail
}

struct ForumCommentsResponse: Decodable, Equatable, Sendable {
    let ok: Bool?
    let message: String?
    let postId: Int?
    let commentId: Int?
    let comments: [ForumComment]

    private enum CodingKeys: String, CodingKey {
        case ok, message, comments
        case postId = "post_id"
        case commentId = "comment_id"
    }
}

struct ForumActionResponse: Decodable, Equatable, Sendable {
    let ok: Bool
    let message: String?
}

struct ForumLikeResponse: Decodable, Equatable, Sendable {
    let ok: Bool
    let liked: Bool
    let likeCount: Int

    private enum CodingKeys: String, CodingKey {
        case ok, liked
        case likeCount = "like_count"
    }
}

struct LeaderboardEntry: Codable, Equatable, Identifiable, Sendable {
    var id: Int { userId }
    let rank: Int
    let userId: Int
    let displayName: String
    let isAnonymous: Bool
    let isMe: Bool
    let totalTopupVnd: Int
    let avatarUrl: String?
    let frame: TitleFrameInfo?

    private enum CodingKeys: String, CodingKey {
        case rank, frame
        case userId = "user_id"
        case displayName = "display_name"
        case isAnonymous = "is_anonymous"
        case isMe = "is_me"
        case totalTopupVnd = "total_topup_vnd"
        case avatarUrl = "avatar_url"
    }
}

struct LeaderboardMeInfo: Codable, Equatable, Sendable {
    let rank: Int?
    let userId: Int
    let username: String
    let maskedPreview: String
    let isAnonymous: Bool
    let totalTopupVnd: Int
    let avatarUrl: String?
    let frame: TitleFrameInfo?

    private enum CodingKeys: String, CodingKey {
        case rank, username, frame
        case userId = "user_id"
        case maskedPreview = "masked_preview"
        case isAnonymous = "is_anonymous"
        case totalTopupVnd = "total_topup_vnd"
        case avatarUrl = "avatar_url"
    }
}

struct LeaderboardResponse: Decodable, Equatable, Sendable {
    let ok: Bool
    let entries: [LeaderboardEntry]
    let me: LeaderboardMeInfo?
    let online: Int?
}

struct LeaderboardPrivacyResponse: Decodable, Equatable, Sendable {
    let ok: Bool
    let message: String?
    let user: UserProfile
}

struct TitleFramesResponse: Decodable, Equatable, Sendable {
    let ok: Bool
    let totalTopupVnd: Int
    let usedCount: Int
    let equippedFrameId: Int?
    let equippedFrame: TitleFrameInfo?
    let frames: [TitleFrameInfo]

    private enum CodingKeys: String, CodingKey {
        case ok, frames
        case totalTopupVnd = "total_topup_vnd"
        case usedCount = "used_count"
        case equippedFrameId = "equipped_frame_id"
        case equippedFrame = "equipped_frame"
    }
}

struct EquipFrameResponse: Decodable, Equatable, Sendable {
    let ok: Bool
    let message: String?
    let user: UserProfile
    let equippedFrame: TitleFrameInfo?

    private enum CodingKeys: String, CodingKey {
        case ok, message, user
        case equippedFrame = "equipped_frame"
    }
}

struct UserAvatarResponse: Decodable, Equatable, Sendable {
    let ok: Bool
    let message: String?
    let user: UserProfile
}

extension APIService {
    func titleFrameImageURL(relativePath: String?) -> URL? {
        guard let raw = relativePath?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        if raw.hasPrefix("http://") || raw.hasPrefix("https://") {
            return URL(string: raw)
        }
        let cleaned = raw.hasPrefix("/") ? String(raw.dropFirst()) : raw
        return baseURL.appendingPathComponent(cleaned)
    }

    func userAvatarURL(relativePath: String?) -> URL? {
        guard let raw = relativePath?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        if raw.hasPrefix("http://") || raw.hasPrefix("https://") {
            return URL(string: raw)
        }
        let cleaned = raw.hasPrefix("/") ? String(raw.dropFirst()) : raw
        guard let base = URLComponents(url: baseURL.appendingPathComponent(cleaned.components(separatedBy: "?").first ?? cleaned), resolvingAgainstBaseURL: false) else {
            return nil
        }
        var components = base
        if let qIdx = cleaned.firstIndex(of: "?") {
            let queryStr = String(cleaned[cleaned.index(after: qIdx)...])
            components.percentEncodedQuery = queryStr
        }
        return components.url
    }

    func uploadCommunityAvatar(
        jpegData: Data,
        token: String,
        hwid: String
    ) async -> Result<UserAvatarResponse, APIServiceError> {
        struct AvatarUploadBody: Encodable {
            let imageBase64: String
            private enum CodingKeys: String, CodingKey { case imageBase64 = "image_base64" }
        }
        let b64 = jpegData.base64EncodedString()
        let res: Result<UserAvatarResponse, APIServiceError> = await postJSON(
            "api/v1/community/avatar",
            body: AvatarUploadBody(imageBase64: b64),
            token: token,
            hwid: hwid
        )
        if case .success(let resp) = res {
            notifyUserProfileUpdated(resp.user)
        }
        return res
    }

    func deleteCommunityAvatar(
        token: String,
        hwid: String
    ) async -> Result<UserAvatarResponse, APIServiceError> {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/v1/community/avatar"))
        request.httpMethod = "DELETE"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        applyAuthHeaders(to: &request, token: token, hwid: hwid)
        signRequest(&request)

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return .failure(.invalidResponse) }
            guard (200..<300).contains(http.statusCode) else {
                let msg = Self.errorMessage(from: data)
                if http.statusCode == 401 { notifyUnauthorized(msg) }
                return .failure(.serverRejected(status: http.statusCode, message: msg))
            }
            let parsed = try parseJSON(UserAvatarResponse.self, from: data)
            notifyUserProfileUpdated(parsed.user)
            return .success(parsed)
        } catch {
            return .failure(Self.failure(from: error))
        }
    }

    func fetchTopupLeaderboard(
        token: String,
        hwid: String
    ) async -> Result<LeaderboardResponse, APIServiceError> {
        let url = baseURL.appendingPathComponent(ObfuscatedStrings.communityLeaderboard)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        applyAuthHeaders(to: &request, token: token, hwid: hwid)
        signRequest(&request)

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return .failure(.invalidResponse) }
            guard (200..<300).contains(http.statusCode) else {
                let msg = Self.errorMessage(from: data)
                if http.statusCode == 401 { notifyUnauthorized(msg) }
                return .failure(.serverRejected(status: http.statusCode, message: msg))
            }
            return .success(try parseJSON(LeaderboardResponse.self, from: data))
        } catch {
            return .failure(Self.failure(from: error))
        }
    }

    func setLeaderboardPrivacy(
        anonymous: Bool,
        token: String,
        hwid: String
    ) async -> Result<LeaderboardPrivacyResponse, APIServiceError> {
        struct PrivacyBody: Encodable { let anonymous: Bool }
        let res: Result<LeaderboardPrivacyResponse, APIServiceError> = await postJSON(
            ObfuscatedStrings.communityLeaderboardPrivacy,
            body: PrivacyBody(anonymous: anonymous),
            token: token,
            hwid: hwid
        )
        if case .success(let resp) = res {
            notifyUserProfileUpdated(resp.user)
        }
        return res
    }

    func fetchTitleFrames(
        token: String,
        hwid: String
    ) async -> Result<TitleFramesResponse, APIServiceError> {
        let url = baseURL.appendingPathComponent(ObfuscatedStrings.communityFrames)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        applyAuthHeaders(to: &request, token: token, hwid: hwid)
        signRequest(&request)

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return .failure(.invalidResponse) }
            guard (200..<300).contains(http.statusCode) else {
                let msg = Self.errorMessage(from: data)
                if http.statusCode == 401 { notifyUnauthorized(msg) }
                return .failure(.serverRejected(status: http.statusCode, message: msg))
            }
            return .success(try parseJSON(TitleFramesResponse.self, from: data))
        } catch {
            return .failure(Self.failure(from: error))
        }
    }

    func equipTitleFrame(
        frameId: Int?,
        token: String,
        hwid: String
    ) async -> Result<EquipFrameResponse, APIServiceError> {
        struct EquipBody: Encodable {
            let frameId: Int?
            private enum CodingKeys: String, CodingKey { case frameId = "frame_id" }
        }
        let res: Result<EquipFrameResponse, APIServiceError> = await postJSON(
            ObfuscatedStrings.communityFramesEquip,
            body: EquipBody(frameId: frameId),
            token: token,
            hwid: hwid
        )
        if case .success(let resp) = res {
            notifyUserProfileUpdated(resp.user)
        }
        return res
    }

    // MARK: - Diễn đàn (Forum)

    func fetchForumPosts(
        token: String,
        hwid: String,
        limit: Int = 20,
        offset: Int = 0,
        query: String = ""
    ) async -> Result<ForumPostsResponse, APIServiceError> {
        guard var components = URLComponents(
            url: baseURL.appendingPathComponent(ObfuscatedStrings.forumPosts),
            resolvingAgainstBaseURL: false
        ) else {
            return .failure(.invalidConfiguration)
        }
        var items = [
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "offset", value: String(max(0, offset)))
        ]
        let cleanQ = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanQ.isEmpty {
            items.append(URLQueryItem(name: "q", value: cleanQ))
        }
        components.queryItems = items
        guard let url = components.url else { return .failure(.invalidConfiguration) }
        return await sendJSON(url: url, method: "GET", token: token, hwid: hwid)
    }

    func fetchForumPost(
        postId: Int,
        token: String,
        hwid: String
    ) async -> Result<ForumPostResponse, APIServiceError> {
        let url = baseURL.appendingPathComponent("\(ObfuscatedStrings.forumPosts)/\(postId)")
        return await sendJSON(url: url, method: "GET", token: token, hwid: hwid)
    }

    func createForumPost(
        title: String,
        content: String,
        imagesBase64: [String],
        token: String,
        hwid: String
    ) async -> Result<ForumPostResponse, APIServiceError> {
        struct CreateBody: Encodable {
            let title: String
            let content: String
            let images: [String]
        }
        return await postJSON(
            ObfuscatedStrings.forumPosts,
            body: CreateBody(title: title, content: content, images: imagesBase64),
            token: token,
            hwid: hwid
        )
    }

    func updateForumPost(
        postId: Int,
        title: String,
        content: String,
        token: String,
        hwid: String
    ) async -> Result<ForumPostResponse, APIServiceError> {
        struct UpdateBody: Encodable {
            let title: String
            let content: String
        }
        let url = baseURL.appendingPathComponent("\(ObfuscatedStrings.forumPosts)/\(postId)")
        let body = try? JSONEncoder().encode(UpdateBody(title: title, content: content))
        return await sendJSON(url: url, method: "PUT", token: token, hwid: hwid, bodyData: body)
    }

    func deleteForumPost(
        postId: Int,
        token: String,
        hwid: String
    ) async -> Result<ForumActionResponse, APIServiceError> {
        let url = baseURL.appendingPathComponent("\(ObfuscatedStrings.forumPosts)/\(postId)")
        return await sendJSON(url: url, method: "DELETE", token: token, hwid: hwid)
    }

    func toggleForumLike(
        postId: Int,
        token: String,
        hwid: String
    ) async -> Result<ForumLikeResponse, APIServiceError> {
        let url = baseURL.appendingPathComponent("\(ObfuscatedStrings.forumPosts)/\(postId)/like")
        return await sendJSON(url: url, method: "POST", token: token, hwid: hwid)
    }

    func addForumComment(
        postId: Int,
        content: String,
        parentId: Int? = nil,
        token: String,
        hwid: String
    ) async -> Result<ForumCommentsResponse, APIServiceError> {
        struct CommentBody: Encodable {
            let content: String
            let parentId: Int?
            private enum CodingKeys: String, CodingKey {
                case content
                case parentId = "parent_id"
            }
        }
        let url = baseURL.appendingPathComponent("\(ObfuscatedStrings.forumPosts)/\(postId)/comments")
        let body = try? JSONEncoder().encode(CommentBody(content: content, parentId: parentId))
        return await sendJSON(url: url, method: "POST", token: token, hwid: hwid, bodyData: body)
    }

    func updateForumComment(
        commentId: Int,
        content: String,
        token: String,
        hwid: String
    ) async -> Result<ForumCommentsResponse, APIServiceError> {
        struct CommentBody: Encodable { let content: String }
        let url = baseURL.appendingPathComponent("\(ObfuscatedStrings.forumComments)/\(commentId)")
        let body = try? JSONEncoder().encode(CommentBody(content: content))
        return await sendJSON(url: url, method: "PUT", token: token, hwid: hwid, bodyData: body)
    }

    func deleteForumComment(
        commentId: Int,
        token: String,
        hwid: String
    ) async -> Result<ForumActionResponse, APIServiceError> {
        let url = baseURL.appendingPathComponent("\(ObfuscatedStrings.forumComments)/\(commentId)")
        return await sendJSON(url: url, method: "DELETE", token: token, hwid: hwid)
    }

    func reportForumPost(
        postId: Int,
        reason: String,
        commentId: Int? = nil,
        token: String,
        hwid: String
    ) async -> Result<ForumActionResponse, APIServiceError> {
        struct ReportBody: Encodable {
            let reason: String
            let commentId: Int?
            private enum CodingKeys: String, CodingKey {
                case reason
                case commentId = "comment_id"
            }
        }
        let url = baseURL.appendingPathComponent("\(ObfuscatedStrings.forumPosts)/\(postId)/report")
        let body = try? JSONEncoder().encode(ReportBody(reason: reason, commentId: commentId))
        return await sendJSON(url: url, method: "POST", token: token, hwid: hwid, bodyData: body)
    }

    // MARK: - Feature Pricing & Wallet Unlock API

    func fetchFeaturesCatalog(
        token: String,
        hwid: String
    ) async -> Result<FeaturesCatalogResponse, APIServiceError> {
        let url = baseURL.appendingPathComponent(ObfuscatedStrings.featuresCatalog)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        applyAuthHeaders(to: &request, token: token, hwid: hwid)
        signRequest(&request)

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return .failure(.invalidResponse) }
            guard (200..<300).contains(http.statusCode) else {
                let msg = Self.errorMessage(from: data)
                handleHTTPErrorStatus(http, message: msg)
                return .failure(.serverRejected(status: http.statusCode, message: msg))
            }
            return .success(try parseJSON(FeaturesCatalogResponse.self, from: data))
        } catch {
            return .failure(Self.failure(from: error))
        }
    }

    func unlockFeature(
        featureKey: String,
        token: String,
        hwid: String
    ) async -> Result<UnlockFeatureResponse, APIServiceError> {
        struct UnlockBody: Encodable {
            let featureKey: String
            let udid: String?
            private enum CodingKeys: String, CodingKey {
                case featureKey = "feature_key"
                case udid
            }
        }
        let body = UnlockBody(featureKey: featureKey, udid: hwid.isEmpty ? nil : hwid)
        let res: Result<UnlockFeatureResponse, APIServiceError> = await postJSON(
            ObfuscatedStrings.featuresUnlock,
            body: body,
            token: token,
            hwid: hwid
        )
        if case .success(let resp) = res {
            notifyUserProfileUpdated(resp.user)
        }
        return res
    }

    // MARK: - Admin Popups & In-App Notifications (Part 1 & Part 2)

    struct AdminPopupItem: Decodable, Identifiable, Equatable, Sendable {
        let id: Int
        let title: String
        let content: String
        let placements: [String]
        let isActive: Bool
        let contentHash: String
        let createdAt: Int?
        let updatedAt: Int?

        private enum CodingKeys: String, CodingKey {
            case id, title, content, placements
            case isActive = "is_active"
            case contentHash = "content_hash"
            case createdAt = "created_at"
            case updatedAt = "updated_at"
        }
    }

    struct AppPopupsResponse: Decodable, Sendable {
        let ok: Bool
        let popups: [AdminPopupItem]
        let serverNow: Int?

        private enum CodingKeys: String, CodingKey {
            case ok, popups
            case serverNow = "server_now"
        }
    }

    struct AccountAlertSkinItem: Decodable, Equatable, Sendable, Identifiable {
        var id: String { "\(hero)|\(skin)|\(targetSummary ?? "")|\(priceVnd ?? 0)" }
        let hero: String
        let skin: String
        let targetSummary: String?
        let iconUrl: String?
        let priceVnd: Int?

        private enum CodingKeys: String, CodingKey {
            case hero, skin
            case targetSummary = "target_summary"
            case iconUrl = "icon_url"
            case priceVnd = "price_vnd"
        }
    }

    struct AccountAlertDetails: Decodable, Equatable, Sendable {
        let revokedCount: Int?
        let balanceAfter: Int?
        let reason: String?
        let items: [AccountAlertSkinItem]?

        private enum CodingKeys: String, CodingKey {
            case reason, items
            case revokedCount = "revoked_count"
            case balanceAfter = "balance_after"
        }
    }

    struct InAppNotificationItem: Decodable, Identifiable, Equatable, Sendable {
        var id: String { "\(source)-\(itemId)" }
        let itemId: Int
        let source: String
        let kind: String
        let title: String
        let body: String
        let amountVnd: Int?
        let creditType: String?
        let details: AccountAlertDetails?
        let actorUsername: String?
        let postId: Int?
        let postTitle: String?
        let commentId: Int?
        var isRead: Bool
        let createdAt: Int
        let createdAtVn: String

        var isAccountAlert: Bool {
            source == "account"
        }

        private enum CodingKeys: String, CodingKey {
            case source, kind, title, body, details
            case itemId = "id"
            case amountVnd = "amount_vnd"
            case creditType = "credit_type"
            case actorUsername = "actor_username"
            case postId = "post_id"
            case postTitle = "post_title"
            case commentId = "comment_id"
            case isRead = "is_read"
            case createdAt = "created_at"
            case createdAtVn = "created_at_vn"
        }
    }

    struct NotificationsListResponse: Decodable, Sendable {
        let ok: Bool
        let notifications: [InAppNotificationItem]
        let unreadCount: Int
        let serverNow: Int?

        private enum CodingKeys: String, CodingKey {
            case ok, notifications
            case unreadCount = "unread_count"
            case serverNow = "server_now"
        }
    }

    struct MarkNotificationsReadResponse: Decodable, Sendable {
        let ok: Bool
        let unreadCount: Int
        let serverNow: Int?

        private enum CodingKeys: String, CodingKey {
            case ok
            case unreadCount = "unread_count"
            case serverNow = "server_now"
        }
    }

    func fetchAdminPopups() async -> Result<AppPopupsResponse, APIServiceError> {
        let url = baseURL.appendingPathComponent("api/v1/app-popups")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 8
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        request.setValue(build, forHTTPHeaderField: "X-App-Build")
        if #available(iOS 14.5, *) {
            request.assumesHTTP3Capable = false
        }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return .failure(.invalidResponse)
            }
            return .success(try parseJSON(AppPopupsResponse.self, from: data))
        } catch {
            return .failure(Self.failure(from: error))
        }
    }

    func fetchNotifications(
        limit: Int = 40,
        token: String,
        hwid: String
    ) async -> Result<NotificationsListResponse, APIServiceError> {
        guard var components = URLComponents(
            url: baseURL.appendingPathComponent("api/v1/notifications"),
            resolvingAgainstBaseURL: false
        ) else {
            return .failure(.invalidConfiguration)
        }
        components.queryItems = [URLQueryItem(name: "limit", value: String(max(1, min(limit, 100))))]
        guard let url = components.url else { return .failure(.invalidConfiguration) }
        return await sendJSON(url: url, method: "GET", token: token, hwid: hwid)
    }

    func markNotificationsRead(
        items: [(source: String, id: Int)] = [],
        markAll: Bool = false,
        token: String,
        hwid: String
    ) async -> Result<MarkNotificationsReadResponse, APIServiceError> {
        struct Entry: Encodable {
            let source: String
            let id: Int
        }
        struct Body: Encodable {
            let items: [Entry]
            let markAll: Bool
            private enum CodingKeys: String, CodingKey {
                case items
                case markAll = "mark_all"
            }
        }
        let body = Body(items: items.map { Entry(source: $0.source, id: $0.id) }, markAll: markAll)
        return await postJSON("api/v1/notifications/read", body: body, token: token, hwid: hwid)
    }

    // MARK: - On-Demand Custom Skin Override

    struct HeroTargetSkinOption: Identifiable, Codable, Equatable, Hashable, Sendable {
        let skinID: Int
        let skinName: String
        let isDefault: Bool
        let iconURL: String?

        var id: Int { skinID }

        var resolvedIconURL: URL? {
            APIService.resolveMediaURL(iconURL)
        }

        private enum CodingKeys: String, CodingKey {
            case skinID = "skin_id"
            case skinName = "skin_name"
            case isDefault = "is_default"
            case iconURL = "icon_url"
        }
    }

    struct CustomSkinPricing: Codable, Equatable, Sendable {
        let modAllPriceVnd: Int
        let customPickBasePriceVnd: Int
        let customPickStepPriceVnd: Int

        private enum CodingKeys: String, CodingKey {
            case modAllPriceVnd = "mod_all_price_vnd"
            case customPickBasePriceVnd = "custom_pick_base_price_vnd"
            case customPickStepPriceVnd = "custom_pick_step_price_vnd"
        }

        func totalPrice(mode: String, targetCount: Int) -> Int {
            if mode == "all" {
                return max(0, modAllPriceVnd)
            }
            return max(0, customPickBasePriceVnd) + max(0, targetCount) * max(0, customPickStepPriceVnd)
        }
    }

    struct CustomSkinResourcesSummary: Codable, Equatable, Sendable {
        let hasActive: Bool
        let gameVersion: String?
        var displayVersion: String? = nil

        var effectiveVersion: String {
            let d = (displayVersion ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !d.isEmpty { return d }
            return (gameVersion ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }

        private enum CodingKeys: String, CodingKey {
            case hasActive = "has_active"
            case gameVersion = "game_version"
            case displayVersion = "display_version"
        }
    }

    struct CustomSkinCatalogItem: Identifiable, Codable, Equatable, Sendable {
        let skinID: Int
        let heroID: Int
        let heroName: String
        let skinName: String
        let frameEffect: String
        let skinIconURL: String?
        let heroIconURL: String?
        let requires3sTier: Bool
        let isLockedByTier: Bool
        let requiredTopupVnd: Int?
        let modAllPriceVnd: Int
        let customPickBasePriceVnd: Int
        let customPickStepPriceVnd: Int
        var purchaseCount: Int? = nil

        var id: Int { skinID }

        var isTierLocked: Bool {
            isLockedByTier
        }

        var resolvedPurchaseCount: Int {
            max(0, purchaseCount ?? 0)
        }

        var effectiveIconURL: String? {
            if let s = skinIconURL?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                return s
            }
            if let h = heroIconURL?.trimmingCharacters(in: .whitespacesAndNewlines), !h.isEmpty {
                return h
            }
            return nil
        }

        var resolvedIconURL: URL? {
            APIService.resolveMediaURL(skinIconURL) ?? APIService.resolveMediaURL(heroIconURL)
        }

        var resolvedHeroIconURL: URL? {
            APIService.resolveMediaURL(heroIconURL)
        }

        private enum CodingKeys: String, CodingKey {
            case skinID = "skin_id"
            case heroID = "hero_id"
            case heroName = "hero_name"
            case skinName = "skin_name"
            case frameEffect = "frame_effect"
            case skinIconURL = "skin_icon_url"
            case heroIconURL = "hero_icon_url"
            case requires3sTier = "requires_3s_tier"
            case isLockedByTier = "is_locked_by_tier"
            case requiredTopupVnd = "required_topup_vnd"
            case modAllPriceVnd = "mod_all_price_vnd"
            case customPickBasePriceVnd = "custom_pick_base_price_vnd"
            case customPickStepPriceVnd = "custom_pick_step_price_vnd"
            case purchaseCount = "purchase_count"
        }
    }

    struct CustomSkinsCatalogResponse: Decodable, Sendable {
        let ok: Bool
        let customSkins: [CustomSkinCatalogItem]
        let heroTargetSkins: [String: [HeroTargetSkinOption]]
        let pricing: CustomSkinPricing
        let membershipTier: MembershipTierSummary?
        let resources: CustomSkinResourcesSummary?
        let storageDays: Int?

        private enum CodingKeys: String, CodingKey {
            case ok
            case customSkins = "custom_skins"
            case heroTargetSkins = "hero_target_skins"
            case pricing
            case membershipTier = "membership_tier"
            case resources
            case storageDays = "storage_days"
        }
    }

    struct CustomSkinPurchaseItem: Identifiable, Codable, Equatable, Sendable {
        let id: Int
        let heroID: Int
        let heroName: String
        let sourceSkinID: Int
        let sourceSkinName: String
        let frameEffect: String?
        let overrideMode: String
        let targetSkinIDs: [Int]
        let targetSummary: String
        let resourceVersion: String
        let pricePaidVnd: Int
        let fileName: String
        let fileSize: Int64
        let sha256: String
        let purchasedAt: Int
        let expiresAt: Int

        var isPurchasedActive: Bool {
            Double(expiresAt) > Date().timeIntervalSince1970
        }

        var purchaseRemainingSeconds: TimeInterval? {
            guard isPurchasedActive else { return nil }
            return max(0, Double(expiresAt) - Date().timeIntervalSince1970)
        }

        var displayTitle: String {
            let h = heroName.trimmingCharacters(in: .whitespacesAndNewlines)
            let s = sourceSkinName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !h.isEmpty && !s.isEmpty {
                return "\(h) - \(s)"
            }
            return s.isEmpty ? (h.isEmpty ? "Custom Mod #\(sourceSkinID)" : h) : s
        }

        var isTotoPackage: Bool {
            fileName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasSuffix(".toto")
        }

        var exportFileName: String {
            let h = heroName.trimmingCharacters(in: .whitespacesAndNewlines)
            let s = sourceSkinName.trimmingCharacters(in: .whitespacesAndNewlines)
            let modeSuffix = overrideMode == "all" ? "ModAll" : "Pick\(max(1, targetSkinIDs.count))"
            let title = (!h.isEmpty && !s.isEmpty) ? "\(h) - \(s) (\(modeSuffix))" : "\(displayTitle) (\(modeSuffix))"
            let forbidden = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\:*?\"<>|"))
            var stem = title.components(separatedBy: forbidden).joined(separator: "_")
                .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            if stem.lowercased().hasSuffix(".zip") || stem.lowercased().hasSuffix(".toto") {
                stem = String(stem.dropLast(stem.lowercased().hasSuffix(".toto") ? 5 : 4))
            }
            let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "."))
            stem = stem.trimmingCharacters(in: trim)
            while stem.utf8.count > 240 { stem.removeLast() }
            stem = stem.trimmingCharacters(in: trim)
            let ext = isTotoPackage ? "toto" : "zip"
            return "\(stem.isEmpty ? "CustomMod" : stem).\(ext)"
        }

        private enum CodingKeys: String, CodingKey {
            case id
            case heroID = "hero_id"
            case heroName = "hero_name"
            case sourceSkinID = "source_skin_id"
            case sourceSkinName = "source_skin_name"
            case frameEffect = "frame_effect"
            case overrideMode = "override_mode"
            case targetSkinIDs = "target_skin_ids"
            case targetSummary = "target_summary"
            case resourceVersion = "resource_version"
            case pricePaidVnd = "price_paid_vnd"
            case fileName = "file_name"
            case fileSize = "file_size"
            case sha256
            case purchasedAt = "purchased_at"
            case expiresAt = "expires_at"
        }
    }

    struct CustomSkinOrderResponse: Decodable, Sendable {
        let ok: Bool
        let jobID: String?
        let status: String
        let alreadyOwned: Bool?
        let purchase: CustomSkinPurchaseItem?
        let user: UserProfile?
        let pricePaidVnd: Int?
        let estimatedPriceVnd: Int?
        let message: String?

        private enum CodingKeys: String, CodingKey {
            case ok
            case jobID = "job_id"
            case status
            case alreadyOwned = "already_owned"
            case purchase
            case user
            case pricePaidVnd = "price_paid_vnd"
            case estimatedPriceVnd = "estimated_price_vnd"
            case message
        }
    }

    struct CustomSkinJobResponse: Decodable, Sendable {
        let ok: Bool
        let jobID: String?
        let status: String
        let error: String?
        let alreadyOwned: Bool?
        let purchase: CustomSkinPurchaseItem?
        let user: UserProfile?
        let pricePaidVnd: Int?
        let message: String?

        private enum CodingKeys: String, CodingKey {
            case ok
            case jobID = "job_id"
            case status
            case error
            case alreadyOwned = "already_owned"
            case purchase
            case user
            case pricePaidVnd = "price_paid_vnd"
            case message
        }
    }

    struct CustomSkinPurchasesResponse: Decodable, Sendable {
        let ok: Bool
        let purchases: [CustomSkinPurchaseItem]
        let storageDays: Int?

        private enum CodingKeys: String, CodingKey {
            case ok, purchases
            case storageDays = "storage_days"
        }
    }

    func fetchCustomSkinsCatalog(
        token: String,
        hwid: String
    ) async -> Result<CustomSkinsCatalogResponse, APIServiceError> {
        guard var components = URLComponents(
            url: baseURL.appendingPathComponent("api/v1/custom-skins"),
            resolvingAgainstBaseURL: false
        ) else {
            return .failure(.invalidConfiguration)
        }
        let cleanHWID = hwid.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanHWID.isEmpty {
            components.queryItems = [URLQueryItem(name: "udid", value: cleanHWID)]
        }
        guard let url = components.url else { return .failure(.invalidConfiguration) }
        return await sendJSON(url: url, method: "GET", token: token, hwid: cleanHWID)
    }

    func submitCustomSkinOrder(
        heroID: Int,
        sourceSkinID: Int,
        overrideMode: String,
        targetSkinIDs: [Int],
        token: String,
        hwid: String
    ) async -> Result<CustomSkinOrderResponse, APIServiceError> {
        struct OrderBody: Encodable {
            let heroID: Int
            let sourceSkinID: Int
            let overrideMode: String
            let targetSkinIDs: [Int]
            let udid: String?

            private enum CodingKeys: String, CodingKey {
                case heroID = "hero_id"
                case sourceSkinID = "source_skin_id"
                case overrideMode = "override_mode"
                case targetSkinIDs = "target_skin_ids"
                case udid
            }
        }
        let cleanHWID = hwid.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = OrderBody(
            heroID: heroID,
            sourceSkinID: sourceSkinID,
            overrideMode: overrideMode,
            targetSkinIDs: targetSkinIDs,
            udid: cleanHWID.isEmpty ? nil : cleanHWID
        )
        guard let bodyData = try? JSONEncoder().encode(body) else {
            return .failure(.invalidConfiguration)
        }
        let url = baseURL.appendingPathComponent("api/v1/custom-skins/order")
        let res: Result<CustomSkinOrderResponse, APIServiceError> = await sendJSON(
            url: url,
            method: "POST",
            token: token,
            hwid: cleanHWID,
            bodyData: bodyData,
            timeout: 35
        )
        if case .success(let resp) = res, let user = resp.user {
            notifyUserProfileUpdated(user)
        }
        return res
    }

    func fetchCustomSkinJob(
        jobID: String,
        token: String,
        hwid: String
    ) async -> Result<CustomSkinJobResponse, APIServiceError> {
        guard var components = URLComponents(
            url: baseURL.appendingPathComponent("api/v1/custom-skins/jobs"),
            resolvingAgainstBaseURL: false
        ) else {
            return .failure(.invalidConfiguration)
        }
        let cleanHWID = hwid.trimmingCharacters(in: .whitespacesAndNewlines)
        var items = [URLQueryItem(name: "job_id", value: jobID)]
        if !cleanHWID.isEmpty {
            items.append(URLQueryItem(name: "udid", value: cleanHWID))
        }
        components.queryItems = items
        guard let url = components.url else { return .failure(.invalidConfiguration) }
        let res: Result<CustomSkinJobResponse, APIServiceError> = await sendJSON(
            url: url,
            method: "GET",
            token: token,
            hwid: cleanHWID
        )
        if case .success(let resp) = res, let user = resp.user {
            notifyUserProfileUpdated(user)
        }
        return res
    }

    func fetchCustomSkinPurchases(
        token: String,
        hwid: String
    ) async -> Result<[CustomSkinPurchaseItem], APIServiceError> {
        guard var components = URLComponents(
            url: baseURL.appendingPathComponent("api/v1/custom-skins/purchases"),
            resolvingAgainstBaseURL: false
        ) else {
            return .failure(.invalidConfiguration)
        }
        let cleanHWID = hwid.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanHWID.isEmpty {
            components.queryItems = [URLQueryItem(name: "udid", value: cleanHWID)]
        }
        guard let url = components.url else { return .failure(.invalidConfiguration) }
        let res: Result<CustomSkinPurchasesResponse, APIServiceError> = await sendJSON(
            url: url,
            method: "GET",
            token: token,
            hwid: cleanHWID
        )
        return res.map(\.purchases)
    }

    struct DeletePurchaseResponse: Decodable, Sendable {
        let ok: Bool
        let message: String?
    }

    func deleteCustomSkinPurchase(
        purchaseID: Int,
        token: String,
        hwid: String
    ) async -> Result<String, APIServiceError> {
        guard var components = URLComponents(
            url: baseURL.appendingPathComponent("api/v1/custom-skins/purchases/\(purchaseID)"),
            resolvingAgainstBaseURL: false
        ) else {
            return .failure(.invalidConfiguration)
        }
        let cleanHWID = hwid.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanHWID.isEmpty {
            components.queryItems = [URLQueryItem(name: "udid", value: cleanHWID)]
        }
        guard let url = components.url else { return .failure(.invalidConfiguration) }
        let res: Result<DeletePurchaseResponse, APIServiceError> = await sendJSON(
            url: url,
            method: "DELETE",
            token: token,
            hwid: cleanHWID
        )
        return res.map { $0.message ?? "" }
    }

    func deletePurchasedMod(
        modID: Int,
        token: String,
        hwid: String
    ) async -> Result<String, APIServiceError> {
        guard var components = URLComponents(
            url: baseURL.appendingPathComponent("api/v1/mods/purchases/\(modID)"),
            resolvingAgainstBaseURL: false
        ) else {
            return .failure(.invalidConfiguration)
        }
        let cleanHWID = hwid.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanHWID.isEmpty {
            components.queryItems = [URLQueryItem(name: "udid", value: cleanHWID)]
        }
        guard let url = components.url else { return .failure(.invalidConfiguration) }
        let res: Result<DeletePurchaseResponse, APIServiceError> = await sendJSON(
            url: url,
            method: "DELETE",
            token: token,
            hwid: cleanHWID
        )
        return res.map { $0.message ?? "" }
    }

    // MARK: - Đa sắc (Skin Color Studio — Free RGB Recolor)

    struct SkinColorSkinSummary: Decodable, Identifiable, Hashable, Sendable {
        let skinId: String
        let heroId: Int?
        let heroName: String?
        let skinName: String?
        let label: String
        let bundleCount: Int
        let hasRecipe: Bool?
        let needsStockBundles: Bool?
        let searchPrefixes: [String]?
        let searchSubdirs: [String]?

        var id: String { skinId }

        enum CodingKeys: String, CodingKey {
            case skinId = "skin_id"
            case heroId = "hero_id"
            case heroName = "hero_name"
            case skinName = "skin_name"
            case label
            case bundleCount = "bundle_count"
            case hasRecipe = "has_recipe"
            case needsStockBundles = "needs_stock_bundles"
            case searchPrefixes = "search_prefixes"
            case searchSubdirs = "search_subdirs"
        }
    }

    struct SkinColorOpenResponse: Decodable, Sendable {
        let ok: Bool
        let sessionId: String
        let filename: String
        let isMultiSkin: Bool
        let skins: [SkinColorSkinSummary]
        let warnings: [String]

        enum CodingKeys: String, CodingKey {
            case ok
            case sessionId = "session_id"
            case filename
            case isMultiSkin = "is_multi_skin"
            case skins
            case warnings
        }
    }

    struct SkinColorTextureItem: Decodable, Identifiable, Hashable, Sendable {
        let name: String
        let width: Int
        let height: Int
        let group: String
        let formatName: String?
        let pngBase64: String?

        var id: String { "\(group)::\(name)::\(width)x\(height)" }

        enum CodingKeys: String, CodingKey {
            case name, width, height, group
            case formatName = "format_name"
            case pngBase64 = "png_base64"
        }
    }

    struct SkinColorInspectResponse: Decodable, Sendable {
        let ok: Bool
        let skinId: String
        let textures: [SkinColorTextureItem]
        let materialsCount: Int
        let particleSystemsCount: Int
        let dominantColors: [String]
        let warnings: [String]

        enum CodingKeys: String, CodingKey {
            case ok
            case skinId = "skin_id"
            case textures
            case materialsCount = "materials_count"
            case particleSystemsCount = "particle_systems_count"
            case dominantColors = "dominant_colors"
            case warnings
        }
    }

    struct SkinColorRangeRule: Codable, Identifiable, Equatable, Sendable {
        var id: String = UUID().uuidString
        var sourceHex: String
        var targetHex: String
        var tolerance: Double
        var strength: Double

        enum CodingKeys: String, CodingKey {
            case sourceHex = "source_hex"
            case targetHex = "target_hex"
            case tolerance
            case strength
        }
    }

    struct SkinColorRecipePayload: Encodable, Equatable, Sendable {
        var enabled: Bool = true
        var globalHex: String?
        var globalStrength: Double = 0.85
        var selectiveOnly: Bool = false
        var preserveNeutral: Bool = true
        var groups: [String] = ["character", "vfx", "ui"]
        var skipShared: Bool = false
        var ranges: [SkinColorRangeRule] = []

        enum CodingKeys: String, CodingKey {
            case enabled
            case globalHex = "global_hex"
            case globalStrength = "global_strength"
            case selectiveOnly = "selective_only"
            case preserveNeutral = "preserve_neutral"
            case groups
            case skipShared = "skip_shared"
            case ranges
        }
    }

    struct SkinColorExportResult: Sendable {
        let fileURL: URL
        let filename: String
        let sha256: String
        let patchedTextures: Int
        let patchedMaterials: Int
        let patchedParticles: Int
        let remainingUses: Int?
        let usedCount: Int?
    }

    func skinColorOpen(
        fileURL: URL,
        token: String,
        hwid: String
    ) async -> Result<SkinColorOpenResponse, APIServiceError> {
        let url = baseURL.appendingPathComponent("api/v1/skin-color/open")
        let cleanHWID = hwid.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let multipart = try buildMultipartBody(
                fields: [:],
                fileURLs: [fileURL],
                fileFieldName: "file"
            )

            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = APIService.mergeTimeout
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("multipart/form-data; boundary=\(multipart.boundary)", forHTTPHeaderField: "Content-Type")
            applyAuthHeaders(to: &request, token: token, hwid: cleanHWID)
            signRequest(&request)

            let (data, response) = try await upload(request, body: multipart)
            guard let http = response as? HTTPURLResponse else {
                return .failure(.invalidResponse)
            }
            if (200...299).contains(http.statusCode) {
                let decoded = try decoder.decode(SkinColorOpenResponse.self, from: data)
                return .success(decoded)
            }
            let detail = Self.parseErrorDetail(from: data) ?? "Không thể mở file để phân tích skin."
            return .failure(.serverRejected(status: http.statusCode, message: detail))
        } catch let err as APIServiceError {
            return .failure(err)
        } catch {
            return .failure(.transport(error.localizedDescription))
        }
    }

    func skinColorAttachBundles(
        sessionId: String,
        zipURL: URL,
        token: String,
        hwid: String
    ) async -> Result<SkinColorOpenResponse, APIServiceError> {
        let url = baseURL.appendingPathComponent("api/v1/skin-color/attach-bundles")
        let cleanHWID = hwid.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let multipart = try buildMultipartBody(
                fields: ["session_id": sessionId],
                fileURLs: [zipURL],
                fileFieldName: "file"
            )

            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = APIService.mergeTimeout
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("multipart/form-data; boundary=\(multipart.boundary)", forHTTPHeaderField: "Content-Type")
            applyAuthHeaders(to: &request, token: token, hwid: cleanHWID)
            signRequest(&request)

            let (data, response) = try await upload(request, body: multipart)
            guard let http = response as? HTTPURLResponse else {
                return .failure(.invalidResponse)
            }
            if (200...299).contains(http.statusCode) {
                let decoded = try decoder.decode(SkinColorOpenResponse.self, from: data)
                return .success(decoded)
            }
            let detail = Self.parseErrorDetail(from: data) ?? "Không thể nạp thêm dữ liệu 3D từ game."
            return .failure(.serverRejected(status: http.statusCode, message: detail))
        } catch let err as APIServiceError {
            return .failure(err)
        } catch {
            return .failure(.transport(error.localizedDescription))
        }
    }

    func skinColorInspect(
        sessionId: String,
        skinId: String,
        token: String,
        hwid: String
    ) async -> Result<SkinColorInspectResponse, APIServiceError> {
        struct InspectReq: Encodable {
            let session_id: String
            let skin_id: String
        }
        let url = baseURL.appendingPathComponent("api/v1/skin-color/inspect")
        guard let bodyData = try? JSONEncoder().encode(InspectReq(session_id: sessionId, skin_id: skinId)) else {
            return .failure(.invalidConfiguration)
        }
        return await sendJSON(
            url: url,
            method: "POST",
            token: token,
            hwid: hwid.trimmingCharacters(in: .whitespacesAndNewlines),
            bodyData: bodyData,
            timeout: 120
        )
    }

    struct SkinColorExportJobStartResponse: Decodable, Sendable {
        let ok: Bool
        let jobId: String
        let status: String

        enum CodingKeys: String, CodingKey {
            case ok
            case jobId = "job_id"
            case status
        }
    }

    struct SkinColorExportJobStatusResponse: Decodable, Sendable {
        let ok: Bool
        let jobId: String
        let status: String
        let error: String?
        let filename: String?
        let elapsedSeconds: Double?

        enum CodingKeys: String, CodingKey {
            case ok
            case jobId = "job_id"
            case status
            case error
            case filename
            case elapsedSeconds = "elapsed_seconds"
        }
    }

    func skinColorExportAsync(
        sessionId: String,
        recipes: [String: SkinColorRecipePayload],
        outputName: String,
        token: String,
        hwid: String,
        onStatus: (@Sendable (String, Double) -> Void)? = nil
    ) async -> Result<SkinColorExportResult, APIServiceError> {
        struct ExportReq: Encodable {
            let session_id: String
            let recipes: [String: SkinColorRecipePayload]
            let output_name: String
        }
        let cleanHWID = hwid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let bodyData = try? JSONEncoder().encode(
            ExportReq(session_id: sessionId, recipes: recipes, output_name: outputName)
        ) else {
            return .failure(.invalidConfiguration)
        }

        // 1. Khởi chạy tác vụ nền trên server (trả về ngay < 1s, tránh Cloudflare 100s timeout)
        let startURL = baseURL.appendingPathComponent("api/v1/skin-color/export-start")
        let startRes: Result<SkinColorExportJobStartResponse, APIServiceError> = await sendJSON(
            url: startURL,
            method: "POST",
            token: token,
            hwid: cleanHWID,
            bodyData: bodyData,
            timeout: 60
        )

        let jobId: String
        switch startRes {
        case .success(let started):
            jobId = started.jobId
            onStatus?(started.status, 0)
        case .failure(let err):
            if err.httpStatusCode == 404 {
                // Fallback cho server bản cũ chưa có export-start
                return await skinColorExport(
                    sessionId: sessionId,
                    recipes: recipes,
                    outputName: outputName,
                    token: token,
                    hwid: cleanHWID
                )
            }
            return .failure(err)
        }

        // 2. Poll trạng thái mỗi 1.5s (tối đa 10 phút)
        let maxPollAttempts = 400
        for _ in 0..<maxPollAttempts {
            if Task.isCancelled {
                return .failure(.transport("Đã hủy tác vụ xuất file."))
            }
            try? await Task.sleep(nanoseconds: 1_500_000_000)

            guard var comp = URLComponents(
                url: baseURL.appendingPathComponent("api/v1/skin-color/export-status"),
                resolvingAgainstBaseURL: false
            ) else {
                return .failure(.invalidConfiguration)
            }
            comp.queryItems = [URLQueryItem(name: "job_id", value: jobId)]
            guard let statusURL = comp.url else {
                return .failure(.invalidConfiguration)
            }

            let stRes: Result<SkinColorExportJobStatusResponse, APIServiceError> = await sendJSON(
                url: statusURL,
                method: "GET",
                token: token,
                hwid: cleanHWID,
                timeout: 30
            )
            switch stRes {
            case .failure(let err):
                // Lỗi mạng thoáng qua khi poll thì bỏ qua thử lại, lỗi HTTP 4xx thì dừng ngay
                if err.httpStatusCode >= 400 && err.httpStatusCode < 500 {
                    return .failure(err)
                }
            case .success(let st):
                onStatus?(st.status, st.elapsedSeconds ?? 0)
                if st.status == "failed" {
                    return .failure(.serverRejected(
                        status: 400,
                        message: st.error ?? "Không thể xuất file đa sắc."
                    ))
                }
                if st.status == "completed" {
                    return await skinColorDownloadExportResult(
                        jobId: jobId,
                        outputName: outputName,
                        token: token,
                        hwid: cleanHWID
                    )
                }
            }
        }
        return .failure(.transport("Quá thời gian chờ máy chủ xử lý file Đa sắc. Vui lòng thử lại."))
    }

    private func skinColorDownloadExportResult(
        jobId: String,
        outputName: String,
        token: String,
        hwid: String
    ) async -> Result<SkinColorExportResult, APIServiceError> {
        guard var comp = URLComponents(
            url: baseURL.appendingPathComponent("api/v1/skin-color/export-result"),
            resolvingAgainstBaseURL: false
        ) else {
            return .failure(.invalidConfiguration)
        }
        comp.queryItems = [URLQueryItem(name: "job_id", value: jobId)]
        guard let url = comp.url else {
            return .failure(.invalidConfiguration)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = APIService.mergeTimeout
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        applyAuthHeaders(to: &request, token: token, hwid: hwid)
        signRequest(&request)

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failure(.invalidResponse)
            }
            guard (200...299).contains(http.statusCode) else {
                let detail = Self.parseErrorDetail(from: data) ?? "Không thể tải file đa sắc."
                return .failure(.serverRejected(status: http.statusCode, message: detail))
            }

            let rawHeaderName = http.value(forHTTPHeaderField: "X-Totorox-Filename")?
                .removingPercentEncoding?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let fallbackName = outputName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "Totorox_DaSac.toto"
                : (outputName.lowercased().hasSuffix(".toto") ? outputName : "\(outputName).toto")
            let finalName = (rawHeaderName?.isEmpty == false) ? rawHeaderName! : fallbackName

            let outDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("TotoroxChromaExports", isDirectory: true)
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
            let destURL = outDir.appendingPathComponent("\(UUID().uuidString.prefix(8))_\(finalName)")
            try data.write(to: destURL, options: .atomic)

            let sha = http.value(forHTTPHeaderField: "X-Totorox-SHA256") ?? ""
            let texCount = Int(http.value(forHTTPHeaderField: "X-Totorox-Patched-Textures") ?? "") ?? 0
            let matCount = Int(http.value(forHTTPHeaderField: "X-Totorox-Patched-Materials") ?? "") ?? 0
            let ptCount = Int(http.value(forHTTPHeaderField: "X-Totorox-Patched-Particles") ?? "") ?? 0
            let remUses = Int(http.value(forHTTPHeaderField: "X-Totorox-Remaining-Uses") ?? "")
            let usedCnt = Int(http.value(forHTTPHeaderField: "X-Totorox-Used-Count") ?? "")

            return .success(SkinColorExportResult(
                fileURL: destURL,
                filename: finalName,
                sha256: sha,
                patchedTextures: texCount,
                patchedMaterials: matCount,
                patchedParticles: ptCount,
                remainingUses: remUses,
                usedCount: usedCnt
            ))
        } catch let err as APIServiceError {
            return .failure(err)
        } catch {
            return .failure(.transport(error.localizedDescription))
        }
    }

    func skinColorExport(
        sessionId: String,
        recipes: [String: SkinColorRecipePayload],
        outputName: String,
        token: String,
        hwid: String
    ) async -> Result<SkinColorExportResult, APIServiceError> {
        struct ExportReq: Encodable {
            let session_id: String
            let recipes: [String: SkinColorRecipePayload]
            let output_name: String
        }
        let url = baseURL.appendingPathComponent("api/v1/skin-color/export")
        let cleanHWID = hwid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let bodyData = try? JSONEncoder().encode(
            ExportReq(session_id: sessionId, recipes: recipes, output_name: outputName)
        ) else {
            return .failure(.invalidConfiguration)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = APIService.mergeTimeout
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = bodyData
        applyAuthHeaders(to: &request, token: token, hwid: cleanHWID)
        signRequest(&request)

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failure(.invalidResponse)
            }
            guard (200...299).contains(http.statusCode) else {
                let detail = Self.parseErrorDetail(from: data) ?? "Không thể xuất file đa sắc."
                return .failure(.serverRejected(status: http.statusCode, message: detail))
            }

            let rawHeaderName = http.value(forHTTPHeaderField: "X-Totorox-Filename")?
                .removingPercentEncoding?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let fallbackName = outputName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "Totorox_DaSac.toto"
                : (outputName.lowercased().hasSuffix(".toto") ? outputName : "\(outputName).toto")
            let finalName = (rawHeaderName?.isEmpty == false) ? rawHeaderName! : fallbackName

            let outDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("TotoroxChromaExports", isDirectory: true)
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
            let destURL = outDir.appendingPathComponent("\(UUID().uuidString.prefix(8))_\(finalName)")
            try data.write(to: destURL, options: .atomic)

            let sha = http.value(forHTTPHeaderField: "X-Totorox-SHA256") ?? ""
            let texCount = Int(http.value(forHTTPHeaderField: "X-Totorox-Patched-Textures") ?? "") ?? 0
            let matCount = Int(http.value(forHTTPHeaderField: "X-Totorox-Patched-Materials") ?? "") ?? 0
            let ptCount = Int(http.value(forHTTPHeaderField: "X-Totorox-Patched-Particles") ?? "") ?? 0
            let remUses = Int(http.value(forHTTPHeaderField: "X-Totorox-Remaining-Uses") ?? "")
            let usedCnt = Int(http.value(forHTTPHeaderField: "X-Totorox-Used-Count") ?? "")

            return .success(SkinColorExportResult(
                fileURL: destURL,
                filename: finalName,
                sha256: sha,
                patchedTextures: texCount,
                patchedMaterials: matCount,
                patchedParticles: ptCount,
                remainingUses: remUses,
                usedCount: usedCnt
            ))
        } catch let err as APIServiceError {
            return .failure(err)
        } catch {
            return .failure(.transport(error.localizedDescription))
        }
    }

    private static func parseErrorDetail(from data: Data) -> String? {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let detail = obj["detail"] as? String,
           !detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return detail
        }
        return nil
    }
}

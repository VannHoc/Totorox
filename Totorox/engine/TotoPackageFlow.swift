import Foundation
import UIKit
import UniformTypeIdentifiers

public enum TotoUTTypes {
    public static var totoPackage: UTType {
        UTType("com.totorox.toto-package") ?? UTType(filenameExtension: "toto") ?? .data
    }

    public static var patch3105Package: UTType {
        UTType("com.totorox.patch-package") ?? UTType(filenameExtension: "3105") ?? .data
    }

    public static var zipPickerTypes: [UTType] {
        [UTType.zip, UTType.archive]
    }

    public static var totoPickerTypes: [UTType] {
        [totoPackage, UTType.data, UTType.content]
    }

    public static var patch3105PickerTypes: [UTType] {
        [patch3105Package, UTType.data, UTType.item]
    }

    public static var modMergePickerTypes: [UTType] {
        [UTType.zip, UTType.archive, totoPackage, UTType.data, UTType.content]
    }

    public static var oldModPickerTypes: [UTType] {
        [UTType.zip, UTType.archive, totoPackage, UTType.data, UTType.content]
    }
}

/// Danh sách Bundle ID trò chơi được app chính thức hỗ trợ cho gói `.toto` chưa ký.
public enum TotoAppWhitelist {
    public static let defaultAllowedBundleIDs: Set<String> = [
        // Liên Quân Mobile / Arena of Valor
        "com.garena.game.kgvn",
        "com.garena.game.kgvn.vn",
        "com.garena.game.kgtw",
        "com.garena.game.kgth",
        "com.garena.game.kgid",
        "com.ngame.allstar.eu",
        "com.tencent.ngame.ch",
        "com.tencent.ngjp",
        // PUBG Mobile
        "com.vng.pubgmobile",
        "com.tencent.ig",
        // Free Fire
        "com.dts.freefireth",
        "com.dts.freefiremax"
    ]
}

/// Ánh xạ toàn bộ mã lỗi `.toto` sang thông báo đa ngôn ngữ (`vi`, `en`, `zh-Hans`).
enum TotoLocalizedErrors {
    static func localizationKey(for code: TotoErrorCode) -> String {
        "toto.error.\(code.rawValue)"
    }

    static func localizedMessage(for error: Error, language: AppLanguage = .current) -> String {
        if let totoError = error as? TotoError {
            if totoError.errorCode == .policyDenied {
                if totoError.message.contains("unsigned/untrusted") {
                    return language.text("toto.error.policy_untrusted_risky")
                }
                if totoError.message.contains("whitelist") {
                    return language.text("toto.error.policy_not_whitelisted")
                }
            }
            return language.text(localizationKey(for: totoError.errorCode))
        }
        return error.localizedDescription
    }

    static func localizedRiskReason(_ rawReason: String, language: AppLanguage = .current) -> String {
        switch rawReason {
        case "wildcard bundle_ids ('*')":
            return language.text("toto.risk.wildcard_bundle")
        case "ContainerRoot anchor":
            return language.text("toto.risk.container_root")
        case "replace_dir install mode":
            return language.text("toto.risk.replace_dir")
        case "delete operations":
            return language.text("toto.risk.delete_ops")
        default:
            return rawReason
        }
    }
}

/// Thông tin xem trước an toàn của gói `.toto` (chỉ đọc header + manifest + TOC).
public struct TotoPackageSummary: Equatable, Sendable {
    public let packageName: String
    public let author: String
    public let createdAt: String
    public let bundleIDs: [String]
    public let fileCount: Int
    public let mkdirCount: Int
    public let deleteCount: Int
    public let totalRawSize: UInt64
    public let trusted: Bool
    public let signedFlag: Bool
    public let usesZstd: Bool
    public let headerEncrypted: Bool
    public let rootAnchor: TotoRootAnchor
    public let installMode: TotoInstallMode
    public let replaceDirs: [String]
    public let appKind: String?
    public let minAppVersion: String?
    public let packageUUID: UUID
    public let security: TotoSecurityMetadata

    public init(
        packageName: String,
        author: String,
        createdAt: String,
        bundleIDs: [String],
        fileCount: Int,
        mkdirCount: Int,
        deleteCount: Int,
        totalRawSize: UInt64,
        trusted: Bool,
        signedFlag: Bool,
        usesZstd: Bool,
        headerEncrypted: Bool,
        rootAnchor: TotoRootAnchor,
        installMode: TotoInstallMode,
        replaceDirs: [String],
        appKind: String? = nil,
        minAppVersion: String? = nil,
        packageUUID: UUID = UUID(),
        security: TotoSecurityMetadata? = nil
    ) {
        self.packageName = packageName
        self.author = author
        self.createdAt = createdAt
        self.bundleIDs = bundleIDs
        self.fileCount = fileCount
        self.mkdirCount = mkdirCount
        self.deleteCount = deleteCount
        self.totalRawSize = totalRawSize
        self.trusted = trusted
        self.signedFlag = signedFlag
        self.usesZstd = usesZstd
        self.headerEncrypted = headerEncrypted
        self.rootAnchor = rootAnchor
        self.installMode = installMode
        self.replaceDirs = replaceDirs
        self.appKind = appKind
        self.minAppVersion = minAppVersion
        self.packageUUID = packageUUID
        self.security = security ?? TotoSecurityMetadata(cipher: headerEncrypted ? "aes-256-gcm-chunked" : "none")
    }

    public var isPlainV1Supported: Bool {
        !headerEncrypted && !usesZstd
    }

    public var isHybridServerEncrypted: Bool {
        headerEncrypted && security.isHybridServerWrapped
    }

    public var requiresPassword: Bool {
        headerEncrypted && security.requiresPassword
    }

    public var isSupportedForInstall: Bool {
        (!headerEncrypted || security.isHybridServerWrapped) && !usesZstd
    }

    public var autoTargetBundleID: String? {
        bundleIDs.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0 != "*" })
    }

    func unsupportedMessage(language: AppLanguage = .current) -> String? {
        if headerEncrypted && !security.isHybridServerWrapped {
            return language.text("toto.error.unsupported_encrypted")
        }
        if usesZstd {
            return language.text("toto.error.unsupported_zstd")
        }
        return nil
    }
}

/// Kết quả đánh giá chính sách tin cậy trước khi ghi vào container đích.
public enum TotoPolicyAssessment: Equatable {
    case ready(TotoPolicyDecision)
    case requiresConfirmation(reasons: [String])
    case denied(message: String)
    case unsupportedVersionFeature(message: String)
}

/// Model đọc xem trước `.toto` dạng streaming và đánh giá chính sách cài đặt.
public enum TotoPreviewModel {
    public static func summary(from reader: TotoReader) -> TotoPackageSummary {
        var fileCount = 0
        var mkdirCount = 0
        var deleteCount = 0
        var usesZstd = false

        for entry in reader.entries {
            switch entry.op {
            case .put:
                fileCount += 1
            case .mkdir:
                mkdirCount += 1
            case .delete:
                deleteCount += 1
            }
            if entry.compression == .zstd {
                usesZstd = true
            }
        }

        return TotoPackageSummary(
            packageName: reader.manifest.meta.name,
            author: reader.manifest.meta.author,
            createdAt: reader.manifest.meta.createdAt,
            bundleIDs: reader.manifest.target.bundleIDs,
            fileCount: fileCount,
            mkdirCount: mkdirCount,
            deleteCount: deleteCount,
            totalRawSize: reader.totalRawSize,
            trusted: reader.trusted,
            signedFlag: reader.header.isSigned,
            usesZstd: usesZstd,
            headerEncrypted: reader.header.isEncrypted,
            rootAnchor: reader.manifest.target.rootAnchor,
            installMode: reader.manifest.target.installMode,
            replaceDirs: reader.manifest.target.replaceDirs,
            appKind: reader.manifest.meta.appKind,
            minAppVersion: reader.manifest.target.minAppVersion,
            packageUUID: reader.header.packageUUIDValue,
            security: reader.manifest.security
        )
    }

    /// Chuyển chuỗi ISO-8601 (`2026-12-06T18:34:57Z`) sang ngày thuần (`dd/MM/yyyy`) để hiển thị gọn.
    static func formattedCreatedDate(
        _ raw: String,
        locale: Locale = .current,
        timeZone: TimeZone = .current
    ) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoPlain = ISO8601DateFormatter()
        isoPlain.formatOptions = [.withInternetDateTime]

        var parsed = isoFrac.date(from: trimmed) ?? isoPlain.date(from: trimmed)
        if parsed == nil {
            let ymd = DateFormatter()
            ymd.locale = Locale(identifier: "en_US_POSIX")
            ymd.timeZone = timeZone
            ymd.dateFormat = "yyyy-MM-dd"
            parsed = ymd.date(from: trimmed)
        }

        if let date = parsed {
            let out = DateFormatter()
            out.locale = locale
            out.timeZone = timeZone
            out.dateFormat = "dd/MM/yyyy"
            return out.string(from: date)
        }

        if let tIdx = trimmed.firstIndex(of: "T") {
            return String(trimmed[..<tIdx])
        }
        return trimmed
    }

    static func versionMismatchWarning(
        summary: TotoPackageSummary,
        installedAovVersion: String?,
        language: AppLanguage = .current
    ) -> String? {
        let kind = summary.appKind?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard kind == "aov" else { return nil }
        guard let pkgVer = summary.minAppVersion?.trimmingCharacters(in: .whitespacesAndNewlines),
              !pkgVer.isEmpty,
              let gameVer = installedAovVersion?.trimmingCharacters(in: .whitespacesAndNewlines),
              !gameVer.isEmpty,
              pkgVer != gameVer else {
            return nil
        }
        return language.text("toto.confirm.version_mismatch_fmt", pkgVer, gameVer)
    }

    public static func inspect(
        url: URL,
        trustedPublicKeys: [Data] = TotoConstants.defaultTrustedPublicKeys
    ) throws -> TotoPackageSummary {
        let reader = try TotoReader.open(url: url, key: nil, trustedPublicKeys: trustedPublicKeys)
        defer { reader.close() }
        return summary(from: reader)
    }

    static func evaluatePolicy(
        reader: TotoReader,
        targetBundleID: String,
        allowedBundleIDs: Set<String> = TotoAppWhitelist.defaultAllowedBundleIDs,
        language: AppLanguage = .current
    ) -> TotoPolicyAssessment {
        let pkgSummary = summary(from: reader)
        if let unsupported = pkgSummary.unsupportedMessage(language: language) {
            return .unsupportedVersionFeature(message: unsupported)
        }
        do {
            let decision = try TotoPolicy.check(
                reader: reader,
                targetBundleID: targetBundleID,
                allowedBundleIDs: allowedBundleIDs
            )
            if decision.needsConfirmation.isEmpty {
                return .ready(decision)
            }
            let localizedReasons = decision.needsConfirmation.map {
                TotoLocalizedErrors.localizedRiskReason($0, language: language)
            }
            return .requiresConfirmation(reasons: localizedReasons)
        } catch {
            return .denied(message: TotoLocalizedErrors.localizedMessage(for: error, language: language))
        }
    }

    static func evaluatePolicy(
        summary: TotoPackageSummary,
        targetBundleID: String,
        allowedBundleIDs: Set<String> = TotoAppWhitelist.defaultAllowedBundleIDs,
        language: AppLanguage = .current
    ) -> TotoPolicyAssessment {
        if let unsupported = summary.unsupportedMessage(language: language) {
            return .unsupportedVersionFeature(message: unsupported)
        }

        let wildcard = summary.bundleIDs.contains("*")
        if !wildcard && !summary.bundleIDs.contains(targetBundleID) {
            return .denied(message: language.text("toto.error.policy_denied"))
        }

        let risky: [(String, Bool)] = [
            ("wildcard bundle_ids ('*')", wildcard),
            ("ContainerRoot anchor", summary.rootAnchor == .containerRoot),
            ("replace_dir install mode", summary.installMode == .replaceDir),
            ("delete operations", summary.deleteCount > 0)
        ]

        if !summary.trusted {
            if risky.contains(where: { $0.1 }) {
                return .denied(message: language.text("toto.error.policy_untrusted_risky"))
            }
            guard allowedBundleIDs.contains(targetBundleID) else {
                return .denied(message: language.text("toto.error.policy_not_whitelisted"))
            }
            return .ready(TotoPolicyDecision(needsConfirmation: []))
        }

        let activeRawReasons = risky.compactMap { $0.1 ? $0.0 : nil }
        if activeRawReasons.isEmpty {
            return .ready(TotoPolicyDecision(needsConfirmation: []))
        }
        let localizedReasons = activeRawReasons.map {
            TotoLocalizedErrors.localizedRiskReason($0, language: language)
        }
        return .requiresConfirmation(reasons: localizedReasons)
    }
}

/// Quản lý thư mục làm việc ổn định cho staging/backup/journal của `.toto`.
/// Bắt buộc đặt dưới `Library/Application Support`, không bao giờ dùng `tmp` hay `Caches`.
public enum TotoInstallWorkDir {
    public static let rootFolderName = "Totorox"
    public static let workFolderName = "TotoInstallWork"

    public static func resolveURL(fileManager: FileManager = .default) throws -> URL {
        guard let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw TotoError(.badJournal, "cannot locate Application Support directory")
        }
        var workDir = appSupport
            .appendingPathComponent(rootFolderName, isDirectory: true)
            .appendingPathComponent(workFolderName, isDirectory: true)
        try fileManager.createDirectory(at: workDir, withIntermediateDirectories: true)

        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? workDir.setResourceValues(values)

        return workDir
    }
}

/// Serializes access to `TotoInstallWorkDir` so startup recovery and an immediate user install never race.
actor TotoWorkDirCoordinator {
    static let shared = TotoWorkDirCoordinator()
    private var inFlight = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func withExclusiveAccess<T: Sendable>(_ operation: @Sendable () async throws -> T) async rethrows -> T {
        while inFlight {
            await withCheckedContinuation { continuation in
                waiters.append(continuation)
            }
        }
        inFlight = true
        defer {
            inFlight = false
            if !waiters.isEmpty {
                waiters.removeFirst().resume()
            }
        }
        return try await operation()
    }
}

/// Điều phối khôi phục lúc khởi động và cài đặt `.toto` an toàn trên nền không khóa UI.
@MainActor
final class TotoInstallCoordinator: ObservableObject {
    static let shared = TotoInstallCoordinator()

    @Published var startupRollbackNotice: String? = nil
    private var didScheduleStartupRecover = false

    private init() {}

    /// Kiểm tra và khôi phục journal dang dở một lần khi khởi động app (sau lớp cấp quyền).
    func recoverOnStartupIfNeeded() {
        guard !didScheduleStartupRecover else { return }
        didScheduleStartupRecover = true

        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else {
            return
        }

        Task.detached(priority: .userInitiated) {
            await TotoWorkDirCoordinator.shared.withExclusiveAccess {
                do {
                    let workDir = try TotoInstallWorkDir.resolveURL()
                    let outcome = try TotoInstaller.recover(workDir: workDir)
                    log("toto: startup recover outcome=\(outcome.rawValue)")
                    if outcome == .rolledBack {
                        let message = AppLanguage.current.text("toto.recover.rolled_back_notice")
                        Task { @MainActor in
                            self.startupRollbackNotice = message
                        }
                    }
                } catch {
                    let codeDesc = (error as? TotoError)?.code ?? "error"
                    log("toto: startup recover failed code=\(codeDesc)")
                }
                let reports = await OverwriteBackupManager.shared.recoverInterruptedTransactions()
                if reports.contains(where: { $0.outcome == "rolled_back" }) {
                    await MainActor.run {
                        self.startupRollbackNotice = AppLanguage.current.text("toto.recover.rolled_back_notice")
                    }
                }
                for report in reports where report.outcome == "failed" {
                    log("overwrite-backup: recovery pending for \(report.sessionID)")
                }
            }
        }
    }

    static func installPackage(
        url: URL,
        targetRootPath: String,
        targetBundleID: String,
        targetAppName: String? = nil,
        patchDisplayName: String? = nil,
        backupsRoot: URL? = OverwriteBackupManager.defaultBackupsRoot(),
        allowedBundleIDs: Set<String> = TotoAppWhitelist.defaultAllowedBundleIDs,
        trustedPublicKeys: [Data] = TotoConstants.defaultTrustedPublicKeys,
        contentKey: Data? = nil,
        policyConfirmed: Bool,
        language: AppLanguage = .current
    ) async throws -> (summary: TotoPackageSummary, installedURLs: [URL], backupSession: OverwriteBackupSession?) {
        final class BackgroundTaskHolder: @unchecked Sendable {
            private let lock = NSLock()
            private var id: UIBackgroundTaskIdentifier = .invalid

            @MainActor
            func begin() {
                UIApplication.shared.isIdleTimerDisabled = true
                let assigned = UIApplication.shared.beginBackgroundTask(withName: "TotoPackageInstall") {
                    self.expire()
                }
                lock.lock()
                id = assigned
                lock.unlock()
            }

            private func expire() {
                lock.lock()
                let current = id
                id = .invalid
                lock.unlock()
                if Thread.isMainThread {
                    UIApplication.shared.isIdleTimerDisabled = false
                } else {
                    DispatchQueue.main.async {
                        UIApplication.shared.isIdleTimerDisabled = false
                    }
                }
                if current != .invalid {
                    UIApplication.shared.endBackgroundTask(current)
                }
            }

            @MainActor
            func end() {
                UIApplication.shared.isIdleTimerDisabled = false
                lock.lock()
                let current = id
                id = .invalid
                lock.unlock()
                if current != .invalid {
                    UIApplication.shared.endBackgroundTask(current)
                }
            }
        }

        let taskHolder = BackgroundTaskHolder()
        await MainActor.run {
            taskHolder.begin()
        }
        defer {
            Task { @MainActor in
                taskHolder.end()
            }
        }

        return try await TotoWorkDirCoordinator.shared.withExclusiveAccess {
            try await Task.detached(priority: .userInitiated) {
                let workDir = try TotoInstallWorkDir.resolveURL()
            let preRecover: TotoRecoverOutcome
            do {
                preRecover = try TotoInstaller.recover(workDir: workDir)
            } catch {
                let codeDesc = (error as? TotoError)?.code ?? "error"
                log("toto: pre-install recover failed code=\(codeDesc)")
                throw error
            }
            if preRecover != .none {
                log("toto: pre-install recover outcome=\(preRecover.rawValue)")
            }

            let reader = try TotoReader.open(url: url, key: contentKey, trustedPublicKeys: trustedPublicKeys)
            defer { reader.close() }

            let summary = TotoPreviewModel.summary(from: reader)
            if summary.headerEncrypted {
                guard summary.isHybridServerEncrypted else {
                    throw TotoError(.unsupportedFeature, "encrypted .toto packages require hybrid server security envelope")
                }
                guard let contentKey, contentKey.count == 32 else {
                    throw TotoError(.keyRequired, "missing 32-byte decryption key for .toto package")
                }
            }
            if summary.usesZstd {
                throw TotoError(.unsupportedFeature, "zstd .toto compression is not supported in v1")
            }

            let decision = try TotoPolicy.check(
                reader: reader,
                targetBundleID: targetBundleID,
                allowedBundleIDs: allowedBundleIDs
            )
            if !decision.needsConfirmation.isEmpty && !policyConfirmed {
                throw TotoError(.policyDenied, "user confirmation required")
            }

            let destRoot = URL(fileURLWithPath: targetRootPath, isDirectory: true)
            var capturedBackupSession: OverwriteBackupSession? = nil
            let shouldCaptureRollback = backupsRoot != nil && reader.manifest.target.backupBeforeWrite
            let effectivePatchName: String = {
                let raw = (patchDisplayName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !raw.isEmpty { return raw }
                let summaryName = summary.packageName.trimmingCharacters(in: .whitespacesAndNewlines)
                return summaryName.isEmpty ? url.lastPathComponent : summaryName
            }()
            let effectiveAppName: String = {
                let raw = (targetAppName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                return raw.isEmpty ? targetBundleID : raw
            }()

            try TotoInstaller.install(
                reader: reader,
                destRoot: destRoot,
                workDir: workDir,
                onPostCommitAdoptBackup: shouldCaptureRollback ? { record in
                    guard let root = backupsRoot else { return }
                    capturedBackupSession = OverwriteBackupManager.adoptTotoBackupAfterCommit(
                        backupsRoot: root,
                        record: record,
                        patchName: effectivePatchName,
                        bundleID: targetBundleID,
                        appName: effectiveAppName
                    )
                } : nil
            )

            let anchorBase = reader.manifest.target.rootAnchor.baseURL(inside: destRoot)
            let installedURLs = reader.entries
                .filter { $0.op == .put }
                .map { anchorBase.appendingPathComponent($0.path, isDirectory: false) }

            log("toto: install succeeded files=\(installedURLs.count) trusted=\(summary.trusted) rollbackReady=\(capturedBackupSession != nil)")
            return (summary: summary, installedURLs: installedURLs, backupSession: capturedBackupSession)
            }.value
        }
    }
}

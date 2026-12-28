import CryptoKit
import Foundation

enum ModStoreCacheError: LocalizedError, Equatable {
    case invalidZipArchive
    case invalidTotoArchive
    case checksumMismatch

    var errorDescription: String? {
        let lang = AppLanguage.current
        switch self {
        case .invalidZipArchive:
            return lang.text("modstore.error.invalid_zip")
        case .invalidTotoArchive:
            return lang.text("modstore.error.invalid_toto")
        case .checksumMismatch:
            return lang.text("modstore.error.checksum_mismatch")
        }
    }
}

/// Quản lý bộ nhớ đệm cục bộ cho các gói Mod (`.zip` / `.toto`) đã tải từ Kho Mod trực tuyến.
///
/// Mỗi gói mod sau khi tải và xác thực SHA-256 sẽ được lưu tại
/// `Caches/TotoroxModStoreCache/<id>_<sha12>/<fileName>`, giúp người dùng gửi lại sang
/// Đè file / Gộp file / Chia sẻ tức thì (0ms) mà không cần tải lại hay tốn thêm lượt.
final class ModStoreCache: @unchecked Sendable {
    static let shared = ModStoreCache()
    static let didChangeNotification = Notification.Name("totorox.modstore.cacheDidChange")
    static let protectedVaultFolderName = ".TotoroxProtectedVault"
    private static let protectedHashesStorageKey = "totorox.protected_mod_hashes.v1"

    let rootDirectory: URL
    let protectedVaultDirectory: URL
    let protectedMergedDirectory: URL
    let protectedMergeQueueDirectory: URL
    let protectedStagingDirectory: URL
    let protectedWorkDirectory: URL
    private let lock = NSLock()
    private var protectedHashes: Set<String>

    init(rootDirectory: URL? = nil) {
        if let rootDirectory {
            self.rootDirectory = rootDirectory
            self.protectedVaultDirectory = rootDirectory.appendingPathComponent(Self.protectedVaultFolderName, isDirectory: true)
        } else {
            let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.rootDirectory = base.appendingPathComponent("TotoroxModStoreCache", isDirectory: true)
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? base
            self.protectedVaultDirectory = appSupport.appendingPathComponent(Self.protectedVaultFolderName, isDirectory: true)
        }
        self.protectedMergedDirectory = self.protectedVaultDirectory.appendingPathComponent("Merged", isDirectory: true)
        self.protectedMergeQueueDirectory = self.protectedVaultDirectory.appendingPathComponent("MergeQueue", isDirectory: true)
        self.protectedStagingDirectory = self.protectedVaultDirectory.appendingPathComponent("Staging", isDirectory: true)
        self.protectedWorkDirectory = self.protectedVaultDirectory.appendingPathComponent("Work", isDirectory: true)
        let saved = UserDefaults.standard.stringArray(forKey: Self.protectedHashesStorageKey) ?? []
        self.protectedHashes = Set(saved.map { $0.lowercased() })
    }

    /// Trả về đường dẫn tệp `.zip`/`.toto` đã lưu trên máy nếu tồn tại và khớp dung lượng.
    /// Tự động tra cứu cả kho kín chống leak khi `item.isProtectedNoExport == true`.
    func cachedFileURL(for item: ModCatalogItem) -> URL? {
        lock.lock()
        defer { lock.unlock() }

        let targetURL = item.isProtectedNoExport
            ? expectedProtectedFileURL(for: item)
            : expectedFileURL(for: item)
        let fm = FileManager.default
        guard fm.fileExists(atPath: targetURL.path) else { return nil }

        if item.fileSize > 0 {
            let diskSize = Int64((try? targetURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            guard diskSize == item.fileSize else { return nil }
        }
        return targetURL
    }

    func cachedModIDs(matching items: [ModCatalogItem]) -> Set<Int> {
        var ids = Set<Int>()
        for item in items where cachedFileURL(for: item) != nil {
            ids.insert(item.id)
        }
        return ids
    }

    /// Kiểm tra chữ ký ZIP/TOTO + SHA-256 của tệp vừa tải rồi lưu nguyên tử vào bộ nhớ đệm (hoặc kho kín chống leak).
    func storeDownloadedFile(from temporaryURL: URL, for item: ModCatalogItem) throws -> URL {
        let fm = FileManager.default
        defer {
            try? fm.removeItem(at: temporaryURL)
        }

        try validateDownloadedFile(at: temporaryURL, for: item)

        let actualHash = Self.sha256Hex(forFileAt: temporaryURL)
        let useProtectedVault = item.isProtectedNoExport

        let destinationURL: URL = try {
            lock.lock()
            defer { lock.unlock() }

            let baseDir = useProtectedVault ? protectedVaultDirectory : rootDirectory
            try fm.createDirectory(at: baseDir, withIntermediateDirectories: true)
            let currentDir = useProtectedVault ? protectedEntryDirectory(for: item) : entryDirectory(for: item)
            pruneStaleDirectoriesLocked(in: baseDir, forModID: item.id, keeping: currentDir.lastPathComponent)

            try fm.createDirectory(at: currentDir, withIntermediateDirectories: true)
            let dest = useProtectedVault ? expectedProtectedFileURL(for: item) : expectedFileURL(for: item)
            try? fm.removeItem(at: dest)
            try fm.moveItem(at: temporaryURL, to: dest)

            if useProtectedVault {
                var excludeValues = URLResourceValues()
                excludeValues.isExcludedFromBackup = true
                var mutableDir = protectedVaultDirectory
                try? mutableDir.setResourceValues(excludeValues)
                if let h = actualHash, h.count == 64 {
                    protectedHashes.insert(h.lowercased())
                    persistProtectedHashesLocked()
                }
                let expectedHash = item.sha256.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if expectedHash.count == 64 {
                    protectedHashes.insert(expectedHash)
                    persistProtectedHashesLocked()
                }
            }
            return dest
        }()

        notifyCacheChanged()
        return destinationURL
    }

    /// Di chuyển kết quả gộp chứa tệp chống leak sang kho kín nội bộ và đăng ký SHA-256 để chặn Chuyển đổi.
    func moveMergedFileToProtectedVault(from sourceURL: URL) throws -> URL {
        let fm = FileManager.default
        let hash = Self.sha256Hex(forFileAt: sourceURL)
        lock.lock()
        defer { lock.unlock() }

        try fm.createDirectory(at: protectedMergedDirectory, withIntermediateDirectories: true)
        excludeProtectedVaultFromBackupLocked()

        let dest = protectedMergedDirectory.appendingPathComponent(sourceURL.lastPathComponent, isDirectory: false)
        if sourceURL.standardizedFileURL != dest.standardizedFileURL {
            try? fm.removeItem(at: dest)
            try fm.moveItem(at: sourceURL, to: dest)
        }
        if let h = hash, h.count == 64 {
            protectedHashes.insert(h.lowercased())
            persistProtectedHashesLocked()
        }
        return dest
    }

    /// Di chuyển tệp tạm chống leak (vd tải từ Kho Mod AOV) vào kho kín nội bộ thay vì để lộ ở `tmp/`.
    func moveStagedFileToProtectedVault(from sourceURL: URL) throws -> URL {
        let fm = FileManager.default
        let hash = Self.sha256Hex(forFileAt: sourceURL)
        let sourceParent = sourceURL.deletingLastPathComponent()
        let sourceGrandParentName = sourceParent.deletingLastPathComponent().lastPathComponent
        lock.lock()
        defer { lock.unlock() }

        let targetDir = protectedStagingDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
        excludeProtectedVaultFromBackupLocked()

        let dest = targetDir.appendingPathComponent(sourceURL.lastPathComponent, isDirectory: false)
        if sourceURL.standardizedFileURL != dest.standardizedFileURL {
            try? fm.removeItem(at: dest)
            try fm.moveItem(at: sourceURL, to: dest)
            if sourceGrandParentName == "TotoroxModStoreStaging" {
                try? fm.removeItem(at: sourceParent)
            }
        }
        if let h = hash, h.count == 64 {
            protectedHashes.insert(h.lowercased())
            persistProtectedHashesLocked()
        }
        return dest
    }

    /// Đăng ký SHA-256 của tệp chống leak đã nằm sẵn trong kho kín và đảm bảo cờ không sao lưu iCloud.
    func registerProtectedFile(at url: URL) {
        let hash = Self.sha256Hex(forFileAt: url)
        lock.lock()
        excludeProtectedVaultFromBackupLocked()
        if let h = hash, h.count == 64 {
            protectedHashes.insert(h.lowercased())
            persistProtectedHashesLocked()
        }
        lock.unlock()
    }

    func excludeProtectedVaultFromBackup() {
        lock.lock()
        excludeProtectedVaultFromBackupLocked()
        lock.unlock()
    }

    private func excludeProtectedVaultFromBackupLocked() {
        var excludeValues = URLResourceValues()
        excludeValues.isExcludedFromBackup = true
        var mutableDir = protectedVaultDirectory
        try? mutableDir.setResourceValues(excludeValues)
    }

    func registerProtectedSHA256(_ hash: String) {
        let clean = hash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard clean.count == 64 else { return }
        lock.lock()
        protectedHashes.insert(clean)
        persistProtectedHashesLocked()
        lock.unlock()
    }

    func isProtectedURL(_ url: URL) -> Bool {
        let stdPath = url.standardizedFileURL.path
        let vaultPath = protectedVaultDirectory.standardizedFileURL.path
        if stdPath == vaultPath || stdPath.hasPrefix(vaultPath + "/") {
            return true
        }
        return stdPath.contains("/\(Self.protectedVaultFolderName)/")
    }

    func isProtectedFile(at url: URL) -> Bool {
        if isProtectedURL(url) {
            return true
        }
        guard let hash = Self.sha256Hex(forFileAt: url)?.lowercased() else {
            return false
        }
        lock.lock()
        let matched = protectedHashes.contains(hash)
        lock.unlock()
        return matched
    }

    /// Validates a freshly downloaded file (`.zip`, `.toto`, hoặc bất kỳ định dạng nào trong `file_tong_hop` như `.ipa`) without retaining it in the app cache.
    func validateDownloadedFile(
        at temporaryURL: URL,
        for item: ModCatalogItem,
        trustedPublicKeys: [Data] = TotoConstants.defaultTrustedPublicKeys
    ) throws {
        let isToto = item.isTotoPackage || temporaryURL.pathExtension.lowercased() == "toto"
        let allowAnyFormat = item.isGenericFilePack && !isToto && item.originalFileExtension != "zip"
        try validateDownloadedArchive(
            at: temporaryURL,
            isToto: isToto,
            expectedSHA256: item.sha256,
            trustedPublicKeys: trustedPublicKeys,
            allowAnyFormat: allowAnyFormat
        )
    }

    /// Shared archive validator for both Kho Mod packages and on-demand custom skin ZIPs.
    func validateDownloadedArchive(
        at temporaryURL: URL,
        isToto: Bool,
        expectedSHA256: String,
        trustedPublicKeys: [Data] = TotoConstants.defaultTrustedPublicKeys,
        allowAnyFormat: Bool = false
    ) throws {
        if allowAnyFormat {
            let attrs = try? FileManager.default.attributesOfItem(atPath: temporaryURL.path)
            let sz = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            guard sz > 0 else {
                throw ModStoreCacheError.invalidZipArchive
            }
        } else if isToto || temporaryURL.pathExtension.lowercased() == "toto" {
            guard Self.hasValidTotoSignature(at: temporaryURL, trustedPublicKeys: trustedPublicKeys) else {
                throw ModStoreCacheError.invalidTotoArchive
            }
        } else {
            guard Self.hasValidZipSignature(at: temporaryURL) else {
                throw ModStoreCacheError.invalidZipArchive
            }
        }

        let cleanExpectedHash = expectedSHA256.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if cleanExpectedHash.count == 64 {
            guard let actualHash = Self.sha256Hex(forFileAt: temporaryURL),
                  actualHash == cleanExpectedHash else {
                throw ModStoreCacheError.checksumMismatch
            }
        }
    }

    func removeCachedFile(for modID: Int) {
        lock.lock()
        pruneStaleDirectoriesLocked(in: rootDirectory, forModID: modID, keeping: nil)
        pruneStaleDirectoriesLocked(in: protectedVaultDirectory, forModID: modID, keeping: nil)
        lock.unlock()
        notifyCacheChanged()
    }

    func clearAll() {
        lock.lock()
        try? FileManager.default.removeItem(at: rootDirectory)
        try? FileManager.default.removeItem(at: protectedVaultDirectory)
        lock.unlock()
        notifyCacheChanged()
    }

    // MARK: - Private Helpers

    private func persistProtectedHashesLocked() {
        let capped = Array(protectedHashes.prefix(500))
        UserDefaults.standard.set(capped, forKey: Self.protectedHashesStorageKey)
    }

    private func entryDirectory(for item: ModCatalogItem) -> URL {
        let hashPrefix = String(
            item.sha256
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
                .prefix(12)
        )
        let folderName = hashPrefix.isEmpty ? "\(item.id)_v1" : "\(item.id)_\(hashPrefix)"
        return rootDirectory.appendingPathComponent(folderName, isDirectory: true)
    }

    private func protectedEntryDirectory(for item: ModCatalogItem) -> URL {
        let hashPrefix = String(
            item.sha256
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
                .prefix(12)
        )
        let folderName = hashPrefix.isEmpty ? "\(item.id)_v1" : "\(item.id)_\(hashPrefix)"
        return protectedVaultDirectory.appendingPathComponent(folderName, isDirectory: true)
    }

    private func expectedFileURL(for item: ModCatalogItem) -> URL {
        let rawName = (item.fileName as NSString).lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = rawName.isEmpty ? "mod_\(item.id).zip" : rawName
        let lower = baseName.lowercased()
        let finalName = (lower.hasSuffix(".zip") || lower.hasSuffix(".toto")) ? baseName : "\(baseName).zip"
        return entryDirectory(for: item).appendingPathComponent(finalName, isDirectory: false)
    }

    private func expectedProtectedFileURL(for item: ModCatalogItem) -> URL {
        let rawName = (item.fileName as NSString).lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = rawName.isEmpty ? "mod_\(item.id).zip" : rawName
        let lower = baseName.lowercased()
        let finalName = (lower.hasSuffix(".zip") || lower.hasSuffix(".toto")) ? baseName : "\(baseName).zip"
        return protectedEntryDirectory(for: item).appendingPathComponent(finalName, isDirectory: false)
    }

    private func pruneStaleDirectoriesLocked(in directory: URL, forModID modID: Int, keeping keepFolderName: String?) {
        let fm = FileManager.default
        let prefix = "\(modID)_"
        guard let children = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
            return
        }
        for child in children where child.lastPathComponent.hasPrefix(prefix) {
            if let keepFolderName, child.lastPathComponent == keepFolderName {
                continue
            }
            try? fm.removeItem(at: child)
        }
    }

    private func notifyCacheChanged() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        }
    }

    private static func hasValidZipSignature(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let magic = try? handle.read(upToCount: 4), magic.count == 4 else { return false }
        return magic == Data([0x50, 0x4B, 0x03, 0x04]) || magic == Data([0x50, 0x4B, 0x05, 0x06])
    }

    static func hasValidTotoSignature(
        at url: URL,
        trustedPublicKeys: [Data] = TotoConstants.defaultTrustedPublicKeys
    ) -> Bool {
        guard let reader = try? TotoReader.open(url: url, key: nil, trustedPublicKeys: trustedPublicKeys) else {
            return false
        }
        defer { reader.close() }
        guard reader.trusted, !reader.header.isEncrypted else {
            return false
        }
        return !reader.entries.contains(where: { $0.compression == .zstd })
    }

    private static func sha256Hex(forFileAt url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            var done = false
            autoreleasepool {
                if let chunk = try? handle.read(upToCount: 1_048_576), !chunk.isEmpty {
                    hasher.update(data: chunk)
                } else {
                    done = true
                }
            }
            if done { break }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

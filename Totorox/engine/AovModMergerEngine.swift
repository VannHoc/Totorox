import Foundation
import CryptoKit

// MARK: - Models & Errors

public struct AovModSummary: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let url: URL
    public let fileName: String
    public let fileSize: Int64
    public let heroID: Int?
    public let skinID: Int?
    public let heroIDs: [Int]
    public let skinIDs: [Int]
    public let resourceVersion: String?
    public let sourceFormat: AovMergeOutputFormat
    public let isEncryptedPackage: Bool
    public let requiresPassword: Bool

    public init(
        id: UUID = UUID(),
        url: URL,
        fileName: String,
        fileSize: Int64,
        heroID: Int?,
        skinID: Int?,
        resourceVersion: String?,
        heroIDs: [Int]? = nil,
        skinIDs: [Int]? = nil,
        sourceFormat: AovMergeOutputFormat = .zip,
        isEncryptedPackage: Bool = false,
        requiresPassword: Bool = false
    ) {
        self.id = id
        self.url = url
        self.fileName = fileName
        self.fileSize = fileSize
        let resolvedHeroes = heroIDs ?? (heroID.map { [$0] } ?? [])
        let resolvedSkins = skinIDs ?? (skinID.map { [$0] } ?? [])
        self.heroIDs = resolvedHeroes
        self.skinIDs = resolvedSkins
        self.heroID = heroID ?? resolvedHeroes.first
        self.skinID = skinID ?? resolvedSkins.first
        self.resourceVersion = resourceVersion
        self.sourceFormat = sourceFormat
        self.isEncryptedPackage = isEncryptedPackage
        self.requiresPassword = requiresPassword
    }

    public var heroBadgeText: String {
        let lang = AppLanguage.current
        if heroIDs.count > 1 {
            let preview = heroIDs.prefix(4).map { "#\($0)" }.joined(separator: ", ")
            let suffix = heroIDs.count > 4 ? "…" : ""
            return lang.text("merge.badge.heroes", heroIDs.count, "\(preview)\(suffix)")
        } else if let h = heroID, let s = skinID {
            return lang.text("merge.badge.hero_skin", h, s)
        } else if let h = heroID {
            return lang.text("merge.badge.hero", h)
        } else {
            return lang.text("merge.badge.generic")
        }
    }
}

public enum AovMergeOutputFormat: String, CaseIterable, Identifiable, Sendable {
    case zip
    case toto

    public var id: String { rawValue }
    public var fileExtension: String { rawValue }
    public var badgeTitle: String {
        switch self {
        case .zip: return ".ZIP"
        case .toto: return ".TOTO"
        }
    }
}

public struct AovMergeResult: Equatable, Sendable {
    public let outputZipURL: URL
    public let outputFileSize: Int64
    public let resourceVersion: String
    public let mergedMods: [AovModSummary]
    public let totalFilesWritten: Int
    public let smartMergedConflicts: Int
    public let logs: [String]
}

public struct AovMergeProgressUpdate: Sendable {
    public let stage: String
    public let detail: String
    public let fraction: Double?

    public init(stage: String, detail: String = "", fraction: Double? = nil) {
        self.stage = stage
        self.detail = detail
        self.fraction = fraction
    }
}

public enum AovModMergerError: LocalizedError {
    case insufficientInputMods
    case invalidArchive(String)
    case missingResourceStructure(String)
    case cryptoFailed(String)
    case assetBundleMergeFailed(String)
    case msesParseFailed(String)
    case ifixPatchFailed(String)
    case zipCreationFailed(String)
    case sizeLimitExceeded

    public var errorDescription: String? {
        let lang = AppLanguage.current
        switch self {
        case .insufficientInputMods:
            return lang.text("merge.error.insufficient_mods")
        case .invalidArchive(let name):
            return lang.text("merge.error.invalid_archive", name)
        case .missingResourceStructure(let name):
            return lang.text("merge.error.missing_resources", name)
        case .cryptoFailed(let detail):
            return lang.text("merge.error.crypto", detail)
        case .assetBundleMergeFailed(let detail):
            return lang.text("merge.error.asset_bundle", detail)
        case .msesParseFailed(let detail):
            return lang.text("merge.error.mses", detail)
        case .ifixPatchFailed(let detail):
            return lang.text("merge.error.ifix", detail)
        case .zipCreationFailed(let detail):
            return lang.text("merge.error.zip_creation", detail)
        case .sizeLimitExceeded:
            return lang.text("merge.error.size_limit")
        }
    }
}

// MARK: - Thin server merger client

/// Client mỏng cho tính năng "Gộp File Mod": toàn bộ pipeline gộp
/// (UnityFS/RP/RV/CommonActions/MSES/HeroSkin) chạy trên `/api/v1/merge-plan`.
/// App chỉ upload gói `.zip` gốc và ghi lại `result.zip` do server trả về.
public final class AovModMergerEngine: @unchecked Sendable {
    public static let shared = AovModMergerEngine()

    private init() {}

    /// Đọc và xác thực chặt chẽ gói mod (`.zip` hoặc `.toto`) trước khi cho phép thêm vào danh sách gộp.
    private static func validatedHeadersAndSummary(at url: URL) throws -> (summary: AovModSummary, headers: [String: PatchZipConverter.ZipArchiveEntryHeader]) {
        guard url.pathExtension.lowercased() != "3105" else {
            throw AovModMergerError.invalidArchive(
                AppLanguage.current.text("merge.error.only_zip_entry", url.lastPathComponent)
            )
        }

        let hasSecurity = url.startAccessingSecurityScopedResource()
        defer {
            if hasSecurity { url.stopAccessingSecurityScopedResource() }
        }

        let fileSize = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        guard !PatchPackageLimits.exceedsExpandedLimit(fileSize) else {
            throw AovModMergerError.sizeLimitExceeded
        }
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            throw AovModMergerError.invalidArchive(
                AppLanguage.current.text("merge.error.open_source_mod", url.lastPathComponent)
            )
        }
        let magic = (try? handle.read(upToCount: 8)) ?? Data()
        try? handle.close()

        if magic == TotoConstants.magic || url.pathExtension.lowercased() == "toto" {
            let reader: TotoReader
            do {
                reader = try TotoReader.open(url: url)
            } catch {
                throw AovModMergerError.invalidArchive("\(url.lastPathComponent): \(error.localizedDescription)")
            }
            defer { reader.close() }
            guard !reader.header.isEncrypted || reader.manifest.security.isHybridServerWrapped else {
                throw AovModMergerError.invalidArchive(
                    AppLanguage.current.text("merge.error.encrypted_zip", url.lastPathComponent)
                )
            }
            let anchor = reader.manifest.target.rootAnchor
            let entryNames: [String] = reader.entries.compactMap { entry in
                guard entry.op == .put else { return nil }
                if anchor == .containerRoot, entry.path.lowercased().hasPrefix("documents/") {
                    return String(entry.path.dropFirst("documents/".count))
                }
                return entry.path
            }
            guard !entryNames.isEmpty else {
                throw AovModMergerError.invalidArchive(
                    AppLanguage.current.text("merge.error.empty_zip", url.lastPathComponent)
                )
            }
            let baseSummary = Self.summary(url: url, fileSize: fileSize, entryNames: entryNames)
            let summary = AovModSummary(
                id: baseSummary.id,
                url: baseSummary.url,
                fileName: baseSummary.fileName,
                fileSize: baseSummary.fileSize,
                heroID: baseSummary.heroID,
                skinID: baseSummary.skinID,
                resourceVersion: baseSummary.resourceVersion,
                heroIDs: baseSummary.heroIDs,
                skinIDs: baseSummary.skinIDs,
                sourceFormat: .toto,
                isEncryptedPackage: reader.header.isEncrypted,
                requiresPassword: reader.header.isEncrypted && reader.manifest.security.requiresPassword
            )
            let fallbackVersion = summary.resourceVersion ?? "0.0.0"
            guard entryNames.contains(where: { Self.normalizeAovPath($0, fallbackVersion: fallbackVersion) != nil }) else {
                throw AovModMergerError.missingResourceStructure(url.lastPathComponent)
            }
            return (summary, [:])
        }

        let isLocalZipMagic = magic.count >= 4 && magic.prefix(4) == Data([0x50, 0x4B, 0x03, 0x04])
        let isEmptyZipMagic = magic.count >= 4 && magic.prefix(4) == Data([0x50, 0x4B, 0x05, 0x06])
        guard isLocalZipMagic || isEmptyZipMagic else {
            throw AovModMergerError.invalidArchive(
                AppLanguage.current.text("merge.error.not_valid_zip_entry", url.lastPathComponent)
            )
        }

        let headers: [String: PatchZipConverter.ZipArchiveEntryHeader]
        do {
            headers = try PatchZipConverter.shared.readZipArchiveHeaders(from: url)
        } catch let err as PatchZipConverterError where err == .sizeLimitExceeded {
            throw AovModMergerError.sizeLimitExceeded
        } catch {
            throw AovModMergerError.invalidArchive(
                AppLanguage.current.text("merge.error.not_valid_zip_entry", url.lastPathComponent)
            )
        }

        guard !headers.isEmpty else {
            throw AovModMergerError.invalidArchive(
                AppLanguage.current.text("merge.error.empty_zip", url.lastPathComponent)
            )
        }
        if headers.values.contains(where: { $0.isEncrypted }) {
            throw AovModMergerError.invalidArchive(
                AppLanguage.current.text("merge.error.encrypted_zip", url.lastPathComponent)
            )
        }
        if headers.values.contains(where: { $0.compressionMethod != 0 && $0.compressionMethod != 8 }) {
            throw AovModMergerError.invalidArchive(
                AppLanguage.current.text("merge.error.not_valid_zip_entry", url.lastPathComponent)
            )
        }

        let summary = Self.summary(
            url: url,
            fileSize: fileSize,
            entryNames: Array(headers.keys)
        )
        let fallbackVersion = summary.resourceVersion ?? "0.0.0"
        let hasValidAovStructure = headers.keys.contains {
            Self.normalizeAovPath($0, fallbackVersion: fallbackVersion) != nil
        }
        guard hasValidAovStructure else {
            throw AovModMergerError.missingResourceStructure(url.lastPathComponent)
        }
        return (summary, headers)
    }

    /// Đọc metadata nhẹ (số tướng, phiên bản Resources) để hiển thị trong danh sách chọn mod.
    public func inspectModArchive(at url: URL) throws -> AovModSummary {
        try Self.validatedHeadersAndSummary(at: url).summary
    }

    /// Giải gói `.toto` thành tệp `.zip` (ZIP_STORED 256 KiB streaming) để nạp đồng nhất vào Merger / Updater.
    public static func materializeTotoAsStoredZip(
        at totoURL: URL,
        into directory: URL,
        key: Data? = nil
    ) throws -> URL {
        let fm = FileManager.default
        let hasScope = totoURL.startAccessingSecurityScopedResource()
        defer {
            if hasScope { totoURL.stopAccessingSecurityScopedResource() }
        }

        let reader = try TotoReader.open(url: totoURL, key: key)
        if reader.header.isEncrypted && (key == nil || key?.count != 32) {
            reader.close()
            throw AovModMergerError.invalidArchive(
                AppLanguage.current.text("merge.error.encrypted_zip", totoURL.lastPathComponent)
            )
        }
        let anchor = reader.manifest.target.rootAnchor
        let putEntries = reader.entries.filter { $0.op == .put }
        let stageDir = directory.appendingPathComponent(".toto-mat-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: stageDir) }
        try reader.extract(to: stageDir)
        reader.close()

        let stem = totoURL.deletingPathExtension().lastPathComponent
        let destZipURL = directory.appendingPathComponent("\(stem.isEmpty ? "mod" : stem)_\(UUID().uuidString.prefix(8)).zip")
        let writer = try PatchZipConverter.ZipArchiveWriter(destinationURL: destZipURL, fileManager: fm)
        defer { writer.cancel() }

        for entry in putEntries {
            let srcFile = try TotoValidator.safeJoin(base: stageDir, relativePath: entry.path)
            let zipPath: String
            if anchor == .containerRoot, entry.path.lowercased().hasPrefix("documents/") {
                zipPath = String(entry.path.dropFirst("documents/".count))
            } else {
                zipPath = entry.path
            }
            guard !zipPath.isEmpty else { continue }
            try writer.addFile(path: zipPath, from: srcFile)
        }
        try writer.finish()
        return destZipURL
    }

    /// Nếu người dùng chọn một file `.zip` bọc ngoài (ví dụ `IOS-Cam xa 20%.zip` chứa `mod_.../Resources.zip`),
    /// tự động giải nén tệp `.zip` AOV bên trong ra `directory` để nạp trực tiếp vào luồng gộp.
    public static func unwrapNestedModArchiveIfNeeded(at url: URL, into directory: URL) throws -> URL {
        do {
            _ = try validatedHeadersAndSummary(at: url)
            return url
        } catch AovModMergerError.missingResourceStructure {
            let headers = try PatchZipConverter.shared.readZipArchiveHeaders(from: url)
            let nestedCandidates = headers.filter { rawPath, header in
                let normalized = rawPath.replacingOccurrences(of: "\\", with: "/")
                let lower = normalized.lowercased()
                let fileName = (normalized as NSString).lastPathComponent.lowercased()
                return !lower.hasPrefix("__macosx/")
                    && !lower.contains("/__macosx/")
                    && !fileName.hasPrefix("._")
                    && fileName.hasSuffix(".zip")
                    && (header.compressionMethod == 0 || header.compressionMethod == 8)
                    && header.uncompressedSize > 0
                    && header.uncompressedSize <= 250 * 1024 * 1024
            }

            let preferred: (key: String, value: PatchZipConverter.ZipArchiveEntryHeader)?
            if let resourcesZip = nestedCandidates.first(where: {
                ($0.key.replacingOccurrences(of: "\\", with: "/") as NSString).lastPathComponent.lowercased() == "resources.zip"
            }) {
                preferred = (resourcesZip.key, resourcesZip.value)
            } else if nestedCandidates.count == 1, let onlyZip = nestedCandidates.first {
                preferred = (onlyZip.key, onlyZip.value)
            } else {
                preferred = nil
            }

            guard let chosen = preferred else {
                throw AovModMergerError.missingResourceStructure(url.lastPathComponent)
            }

            let innerData = try PatchZipConverter.shared.extractZipEntry(header: chosen.value, from: url)
            guard innerData.count >= 4 else {
                throw AovModMergerError.invalidArchive(
                    AppLanguage.current.text("merge.error.not_valid_zip_entry", url.lastPathComponent)
                )
            }
            let magic = innerData.prefix(4)
            guard magic == Data([0x50, 0x4B, 0x03, 0x04]) || magic == Data([0x50, 0x4B, 0x05, 0x06]) else {
                throw AovModMergerError.invalidArchive(
                    AppLanguage.current.text("merge.error.not_valid_zip_entry", url.lastPathComponent)
                )
            }

            let outerStem = url.deletingPathExtension().lastPathComponent
            let innerName = (chosen.key.replacingOccurrences(of: "\\", with: "/") as NSString).lastPathComponent
            var destName = outerStem.isEmpty ? innerName : "\(outerStem)_\(innerName)"
            var destURL = directory.appendingPathComponent(destName)
            if destURL.standardizedFileURL == url.standardizedFileURL {
                destName = "unwrapped_\(innerName)"
                destURL = directory.appendingPathComponent(destName)
            }
            try? FileManager.default.removeItem(at: destURL)
            try innerData.write(to: destURL, options: .atomic)
            _ = try validatedHeadersAndSummary(at: destURL)
            return destURL
        }
    }

    /// Dựng `AovModSummary` từ danh sách đường dẫn đã có sẵn, tránh đọc lại gói mod
    /// (mỗi gói có thể 150 MB nên đọc hai lần là lãng phí I/O và bộ nhớ).
    static func summary(url: URL, fileSize: Int64, entryNames: [String]) -> AovModSummary {
        var primaryHeroIDs = Set<Int>()
        var fallbackHeroIDs = Set<Int>()
        var skinIDs = Set<Int>()
        var resourceVersion: String?

        for name in entryNames {
            if let versioned = Self.normalizeAovPath(name) {
                let parts = versioned.split(separator: "/")
                if resourceVersion == nil,
                   parts.count >= 2,
                   parts[0].caseInsensitiveCompare("Resources") == .orderedSame,
                   Self.isVersionComponent(String(parts[1])) {
                    resourceVersion = String(parts[1])
                }
            }
            guard let normalized = Self.normalizeAovPath(name, fallbackVersion: resourceVersion ?? "0.0.0") else {
                continue
            }
            for id in Self.primaryHeroIDs(inPath: normalized) {
                primaryHeroIDs.insert(id)
            }
            for id in Self.fallbackHeroIDs(inPath: normalized) {
                fallbackHeroIDs.insert(id)
            }
            if normalized.lowercased().contains("/skin") {
                for id in Self.heroIDs(inPath: normalized) {
                    skinIDs.insert(id)
                }
            }
        }

        let sortedHeroes = (primaryHeroIDs.isEmpty ? fallbackHeroIDs : primaryHeroIDs).sorted()
        let sortedSkins = skinIDs.sorted()
        return AovModSummary(
            url: url,
            fileName: url.lastPathComponent,
            fileSize: fileSize,
            heroID: sortedHeroes.first,
            skinID: sortedSkins.first,
            resourceVersion: resourceVersion,
            heroIDs: sortedHeroes,
            skinIDs: sortedSkins
        )
    }

    /// Gộp nhiều gói mod `.zip` theo mô hình tối ưu siêu tốc (Zero-Decompression Streaming).
    ///
    /// - Nhóm toàn bộ entry từ các gói mod theo đường dẫn chuẩn hóa (Resources/<targetVersion>/...).
    /// - Phát hiện Path Collision: Chỉ upload những file cấu hình (XML, MSES, HeroSkin, RP/RV)
    ///   thực sự xuất hiện ở >= 2 gói mod. File cấu hình không đè lên nhau được giữ nguyên ở local.
    /// - Đóng gói kết quả siêu tốc: ghi file đã merge từ server, các file còn lại (cấu hình
    ///   local và toàn bộ assetbundle nặng) được copy thẳng luồng byte đã nén (Deflate/STORE)
    ///   trực tiếp từ file mod gốc sang file zip kết quả mà KHÔNG cần giải nén hay nén lại.
    public func mergeModArchives(
        inputURLs: [URL],
        outputFormat: AovMergeOutputFormat = .zip,
        totoAuthor: String = "Totorox",
        inputPasswordsByURL: [URL: String] = [:],
        outputPassword: String? = nil,
        encryptionContext: TotoPackageWriter.EncryptionContext? = nil,
        gateID: String? = nil,
        outputDirectory: URL? = nil,
        scratchRootDirectory: URL? = nil,
        strictSanitize: Bool = true,
        detailedProgress: (@Sendable (AovMergeProgressUpdate) -> Void)? = nil,
        progress: @escaping @Sendable (String, Double) -> Void = { _, _ in }
    ) async throws -> AovMergeResult {
        guard inputURLs.count >= 2 else {
            throw AovModMergerError.insufficientInputMods
        }

        let formatByteCount: @Sendable (Int64) -> String = { bytes in
            ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
        }
        let formatBytePair: @Sendable (Int64, Int64) -> String = { done, total in
            if total > 0 {
                let clamped = min(max(0, done), total)
                return "\(formatByteCount(clamped)) / \(formatByteCount(total))"
            }
            return formatByteCount(done)
        }
        let emit: @Sendable (String, String, Double?) -> Void = { stage, detail, frac in
            detailedProgress?(AovMergeProgressUpdate(stage: stage, detail: detail, fraction: frac))
            progress(stage, frac ?? 0.55)
        }

        // BƯỚC 1: Đọc nhanh danh mục Central Directory của tất cả các gói mod
        let totalInputCount = max(inputURLs.count, 1)
        emit(
            AppLanguage.current.text("merge.progress.reading_catalog"),
            "1/\(totalInputCount) · \(inputURLs[0].lastPathComponent)",
            0.02
        )

        var totoKeysByURL: [URL: Data] = [:]
        var isTotoFlags: [Bool] = []
        for url in inputURLs {
            let isTotoInput: Bool = {
                let hasScope = url.startAccessingSecurityScopedResource()
                defer { if hasScope { url.stopAccessingSecurityScopedResource() } }
                if url.pathExtension.lowercased() == "toto" { return true }
                guard let h = try? FileHandle(forReadingFrom: url) else { return false }
                let m = (try? h.read(upToCount: 8)) ?? Data()
                try? h.close()
                return m == TotoConstants.magic
            }()
            isTotoFlags.append(isTotoInput)
            if isTotoInput {
                let hasScope = url.startAccessingSecurityScopedResource()
                defer { if hasScope { url.stopAccessingSecurityScopedResource() } }
                let probe = try TotoReader.open(url: url)
                let isEnc = probe.header.isEncrypted
                let pkgUUID = probe.header.packageUUIDValue
                let secMeta = probe.manifest.security
                probe.close()
                if isEnc {
                    let pw = inputPasswordsByURL[url]?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let resolvedKey = try await PatchZipConverter.shared.openTotoHybridKey(
                        packageUUID: pkgUUID,
                        security: secMeta,
                        intent: "install",
                        password: (pw?.isEmpty == false) ? pw : nil
                    )
                    totoKeysByURL[url] = resolvedKey
                }
            }
        }

        let allToto = isTotoFlags.allSatisfy { $0 }
        let allZip = isTotoFlags.allSatisfy { !$0 }
        guard allToto || allZip else {
            throw AovModMergerError.invalidArchive(AppLanguage.current.text("merge.error.mixed_formats"))
        }
        let expectedOutputFormat: AovMergeOutputFormat = allToto ? .toto : .zip
        guard outputFormat == expectedOutputFormat else {
            throw AovModMergerError.invalidArchive(AppLanguage.current.text("merge.error.format_mismatch"))
        }

        let cleanOutputPwd = outputPassword?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTotoEncryption: TotoPackageWriter.EncryptionContext?
        if outputFormat == .toto {
            if let providedEnc = encryptionContext {
                resolvedTotoEncryption = providedEnc
            } else {
                resolvedTotoEncryption = try await PatchZipConverter.shared.sealTotoHybridKey(
                    password: (cleanOutputPwd?.isEmpty == false) ? cleanOutputPwd : nil
                )
            }
        } else {
            resolvedTotoEncryption = nil
        }

        let fmPrepare = FileManager.default
        let scratchBase = scratchRootDirectory ?? fmPrepare.temporaryDirectory
        let materializedDir = scratchBase
            .appendingPathComponent("TotoroxMergeInputs_\(UUID().uuidString)", isDirectory: true)
        try fmPrepare.createDirectory(at: materializedDir, withIntermediateDirectories: true)
        defer { try? fmPrepare.removeItem(at: materializedDir) }

        let capturedTotoKeys = totoKeysByURL
        let preparedInputs: (effectiveURLs: [URL], modMetas: [ModMetadata]) = try await Task.detached(priority: .userInitiated) {
            var effURLs: [URL] = []
            var items: [ModMetadata] = []
            for (idx, url) in inputURLs.enumerated() {
                let isTotoInput = isTotoFlags[idx]
                let stepFrac = 0.02 + 0.14 * (Double(idx) / Double(totalInputCount))
                emit(
                    AppLanguage.current.text("merge.progress.reading_catalog"),
                    "\(idx + 1)/\(totalInputCount) · \(url.lastPathComponent)",
                    stepFrac
                )
                let workingURL = isTotoInput
                    ? try Self.materializeTotoAsStoredZip(at: url, into: materializedDir, key: capturedTotoKeys[url])
                    : url
                let inspected = try Self.validatedHeadersAndSummary(at: workingURL)
                let preservedSummary = isTotoInput
                    ? AovModSummary(
                        url: url,
                        fileName: url.lastPathComponent,
                        fileSize: inspected.summary.fileSize,
                        heroID: inspected.summary.heroID,
                        skinID: inspected.summary.skinID,
                        resourceVersion: inspected.summary.resourceVersion,
                        heroIDs: inspected.summary.heroIDs,
                        skinIDs: inspected.summary.skinIDs,
                        sourceFormat: .toto
                    )
                    : inspected.summary
                effURLs.append(workingURL)
                items.append(ModMetadata(summary: preservedSummary, headers: inspected.headers))
                let doneFrac = 0.02 + 0.14 * (Double(idx + 1) / Double(totalInputCount))
                emit(
                    AppLanguage.current.text("merge.progress.reading_catalog"),
                    "\(idx + 1)/\(totalInputCount) · \(url.lastPathComponent)",
                    doneFrac
                )
            }
            return (effURLs, items)
        }.value

        let effectiveInputURLs = preparedInputs.effectiveURLs
        let modMetas = preparedInputs.modMetas

        let summaries = modMetas.map(\.summary)
        let logs = summaries.map { AppLanguage.current.text("merge.log.read_archive", $0.fileName, $0.fileSize) }

        let targetVersion = Self.resolveTargetVersion(summaries)

        // Xác định các gói mod có thư mục Thanos (HeroSkin_1..4) hoặc bundle RPack Redirect (Vanhoc_Milo/*)
        var hasThanosFile = false
        var hasRPackRedirectFile = false
        for modMeta in modMetas {
            for origPath in modMeta.headers.keys {
                let lower = origPath.replacingOccurrences(of: "\\", with: "/").lowercased()
                if lower.contains("/thanos/") || lower.hasPrefix("thanos/") || lower.hasSuffix("heroskin_1.bytes") {
                    hasThanosFile = true
                }
                if Self.isRPackRedirectPath(lower) {
                    hasRPackRedirectFile = true
                }
                if hasThanosFile && hasRPackRedirectFile { break }
            }
            if hasThanosFile && hasRPackRedirectFile { break }
        }

        // BƯỚC 2: Nhóm toàn bộ entry theo đường dẫn chuẩn hóa (Resources/<targetVersion>/...)
        var pathGroups: [String: [ModHeaderRef]] = [:]
        for (modIdx, modMeta) in modMetas.enumerated() {
            let sourceVersion = modMeta.summary.resourceVersion
            for (origPath, header) in modMeta.headers {
                guard let canonical = Self.normalizeAovPath(origPath, fallbackVersion: targetVersion) else {
                    continue
                }
                let remapped = Self.remapResourceVersion(
                    path: canonical,
                    from: sourceVersion,
                    to: targetVersion
                )
                let normalizedKey = remapped.lowercased()
                guard !Self.isForbiddenTauntResourcePath(normalizedKey) else { continue }

                // Loại bỏ các file Databin rác/watermark (< 32 byte, ví dụ 9 byte chữ ký tác giả)
                // gây crash GameDataMgr và đứng game ở 88%
                if normalizedKey.contains("/databin/") && normalizedKey.hasSuffix(".bytes")
                    && header.uncompressedSize > 0 && header.uncompressedSize < 32 {
                    continue
                }

                let entryRef = ModHeaderRef(
                    modIndex: modIdx,
                    originalPath: origPath,
                    remappedPath: remapped,
                    header: header
                )
                pathGroups[normalizedKey, default: []].append(entryRef)
            }
        }
        guard !pathGroups.isEmpty else {
            throw AovModMergerError.missingResourceStructure(summaries.map(\.fileName).joined(separator: ", "))
        }

        // BƯỚC 3: Chọn lọc file cấu hình cần gửi lên máy chủ để chạy pipeline merge đầy đủ:
        // - Luôn gửi metadata build/version (version.txt, ResourcePackerInfoSetAll, ResourceVerificationInfoSetAll)
        //   và languageMap.txt để server phát hiện build version + chuẩn hóa watermark Totorox.
        // - Luôn gửi /Thanos/ (HeroSkin_1..4) và Lua pkg lõi (KernelLua, HeroInfoLua, StableSystems_*)
        //   cộng với .pkg.bytes khi có Thanos để server giải mã/cập nhật IFix + MD5 + STORE method=0.
        // - Các file cấu hình còn lại (CommonActions, Databin, XML, MSES, ...) chỉ gửi
        //   khi có >= 2 mod chạm cùng đường dẫn với nội dung khác nhau.
        var collidingRefs: [ModHeaderRef] = []
        var detectedConflicts = 0

        for (normalizedKey, refs) in pathGroups {
            guard let first = refs.first else { continue }
            guard Self.isServerConfigPath(first.remappedPath) else { continue }

            let distinctMods = Set(refs.map(\.modIndex))
            let uniqueVariants = Set(refs.map { "\($0.header.crc32):\($0.header.uncompressedSize)" })

            let isBuildMetadata = normalizedKey.hasSuffix("/version.txt")
                || normalizedKey == "version.txt"
                || normalizedKey.hasSuffix("resourcepackerinfosetall.assetbundle")
                || normalizedKey.hasSuffix("resourceverificationinfosetall.assetbundle")
            let isLanguageMap = normalizedKey.hasSuffix("/languagemap.txt")
                || normalizedKey == "languagemap.txt"
                || normalizedKey.hasSuffix("/lanmapincremental.txt")
                || normalizedKey == "lanmapincremental.txt"
            let isCorePkg = normalizedKey.hasSuffix("kernellua.pkg.bytes")
                || normalizedKey.hasSuffix("heroinfolua.pkg.bytes")
                || normalizedKey.hasSuffix("commonactions.pkg.bytes")
                || (normalizedKey.contains("stablesystems_") && normalizedKey.hasSuffix(".pkg.bytes"))
            let isSingleSmallActionPkg = normalizedKey.hasSuffix("_actions.pkg.bytes")
                && normalizedKey.contains("/actor_")
                && refs.allSatisfy { $0.header.uncompressedSize <= 512 * 1024 }
            let isThanosConfig = normalizedKey.contains("/thanos/")
            let isPkgWithThanos = hasThanosFile && normalizedKey.hasSuffix(".pkg.bytes")
            // Databin nhỏ (vd: BattleEffect.bytes ~45KB) dù chỉ 1 mod có vẫn gửi server để kiểm tra & sửa MD5 MSES tránh kẹt 88%
            let isSingleSmallDatabin = normalizedKey.contains("/databin/")
                && normalizedKey.hasSuffix(".bytes")
                && refs.allSatisfy { $0.header.uncompressedSize <= 512 * 1024 }
            let isRPackRedirectBundle = Self.isRPackRedirectPath(normalizedKey)
                && refs.allSatisfy { $0.header.uncompressedSize <= 4 * 1024 * 1024 }
            let isDatabinWithRPack = hasRPackRedirectFile
                && normalizedKey.contains("/databin/")
                && normalizedKey.hasSuffix(".bytes")
            let isEvoProfile = Self.isEvoProfilePath(normalizedKey)

            if isBuildMetadata || isLanguageMap || isCorePkg || isSingleSmallActionPkg || isThanosConfig || isPkgWithThanos || isSingleSmallDatabin || isRPackRedirectBundle || isDatabinWithRPack || isEvoProfile {
                if distinctMods.count >= 2 && uniqueVariants.count >= 2 {
                    detectedConflicts += 1
                } else if isThanosConfig || isCorePkg || isRPackRedirectBundle {
                    detectedConflicts += 1
                }
                collidingRefs.append(contentsOf: refs)
                continue
            }

            guard distinctMods.count >= 2 else { continue }
            guard uniqueVariants.count >= 2 else { continue }

            detectedConflicts += 1
            collidingRefs.append(contentsOf: refs)
        }

        // BƯỚC 4: Chuẩn bị config_bundle.zip gửi lên máy chủ (khử trùng lặp blob bằng blob_aliases)
        var configBundleEntries: [(path: String, data: Data)] = []
        var blobAliases: [[String: Any]] = []
        var firstBlobSourceBySignature: [String: (modIndex: Int, path: String)] = [:]
        var uploadedRelKeysByMod: [Int: Set<String>] = [:]
        if !collidingRefs.isEmpty {
            let totalConfigRefs = collidingRefs.count
            let totalConfigBytes = collidingRefs.reduce(Int64(0)) { $0 + Int64($1.header.uncompressedSize) }
            var processedConfigBytes: Int64 = 0
            var lastConfigEmitNs: UInt64 = 0
            let extractTitle = AppLanguage.current.text("merge.progress.extracting_configs", detectedConflicts)
            emit(extractTitle, "0/\(totalConfigRefs) · \(formatBytePair(0, totalConfigBytes))", 0.16)
            for (refIdx, ref) in collidingRefs.enumerated() {
                let sourceVer = modMetas[ref.modIndex].summary.resourceVersion
                let canonical = Self.normalizeAovPath(ref.originalPath, fallbackVersion: targetVersion) ?? ref.originalPath
                let normalizedForServer = Self.remapResourceVersion(
                    path: canonical,
                    from: sourceVer,
                    to: targetVersion
                )
                let uploadedRelKey = Self.stripResourcesVersionPrefix(normalizedForServer).lowercased()
                uploadedRelKeysByMod[ref.modIndex, default: []].insert(uploadedRelKey)
                let signature = "\(ref.header.crc32):\(ref.header.uncompressedSize)"
                if ref.header.uncompressedSize > 0, let existing = firstBlobSourceBySignature[signature] {
                    if !(existing.modIndex == ref.modIndex && existing.path == normalizedForServer) {
                        blobAliases.append([
                            "source_mod_index": existing.modIndex,
                            "source_path": existing.path,
                            "target_mod_index": ref.modIndex,
                            "target_path": normalizedForServer,
                        ])
                    }
                    processedConfigBytes += Int64(ref.header.uncompressedSize)
                } else {
                    let modURL = effectiveInputURLs[ref.modIndex]
                    let fileData = try PatchZipConverter.shared.extractZipEntry(header: ref.header, from: modURL)
                    firstBlobSourceBySignature[signature] = (modIndex: ref.modIndex, path: normalizedForServer)
                    configBundleEntries.append((path: "mod_\(ref.modIndex)/\(normalizedForServer)", data: fileData))
                    processedConfigBytes += Int64(ref.header.uncompressedSize)
                }
                let nowNs = DispatchTime.now().uptimeNanoseconds
                if refIdx + 1 == totalConfigRefs || lastConfigEmitNs == 0 || (nowNs >= lastConfigEmitNs && nowNs - lastConfigEmitNs >= 75_000_000) {
                    lastConfigEmitNs = nowNs
                    let subFrac = totalConfigBytes > 0
                        ? min(max(Double(processedConfigBytes) / Double(totalConfigBytes), 0), 1)
                        : Double(refIdx + 1) / Double(max(1, totalConfigRefs))
                    emit(
                        extractTitle,
                        "\(refIdx + 1)/\(totalConfigRefs) · \(formatBytePair(processedConfigBytes, totalConfigBytes))",
                        0.16 + 0.14 * subFrac
                    )
                }
            }
        }

        // Nén Deflate riêng cho gói vận chuyển `config_bundle.zip` gửi lên server
        // (file mod thành phẩm & `.pkg.bytes` đầu ra ở Bước 6 vẫn giữ nguyên STORE method 0).
        let configBundleData = try PatchZipConverter.shared.buildZipArchive(
            entries: configBundleEntries,
            compress: true
        )
        let workDir = scratchBase
            .appendingPathComponent("TotoroxMerge_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workDir) }

        let configBundleURL = workDir.appendingPathComponent("config_bundle.zip")
        try configBundleData.write(to: configBundleURL, options: .atomic)

        // Với các mod có Databin/__totorox_evo_profile.json, gửi kèm SHA-256 của các tệp nhẹ
        // thuộc phạm vi inventory EVO nhưng không upload trong config_bundle.zip để server
        // xác thực đủ 100% inventory mà không phải upload lại các tệp không xung đột.
        var modsWithEvoProfile: Set<Int> = []
        for (normalizedKey, refs) in pathGroups where Self.isEvoProfilePath(normalizedKey) {
            for ref in refs {
                modsWithEvoProfile.insert(ref.modIndex)
            }
        }
        var evoInventoryHashesByMod: [Int: [String: String]] = [:]
        if !modsWithEvoProfile.isEmpty {
            for refs in pathGroups.values {
                for ref in refs where modsWithEvoProfile.contains(ref.modIndex) {
                    let relPath = Self.stripResourcesVersionPrefix(ref.remappedPath)
                    guard Self.isEvoProfileInventoryPath(relPath) else { continue }
                    let relKey = relPath.lowercased()
                    if uploadedRelKeysByMod[ref.modIndex]?.contains(relKey) == true { continue }
                    let fileData = try PatchZipConverter.shared.extractZipEntry(
                        header: ref.header,
                        from: effectiveInputURLs[ref.modIndex]
                    )
                    evoInventoryHashesByMod[ref.modIndex, default: [:]][relPath] = Self.sha256Hex(fileData)
                }
            }
        }

        let modPayloads: [[String: Any]] = summaries.enumerated().map { idx, s in
            var dict: [String: Any] = [
                "name": s.fileName,
                "heroIDs": s.heroIDs,
                "skinIDs": s.skinIDs,
            ]
            if let explicitVersion = s.resourceVersion, !explicitVersion.isEmpty {
                dict["explicitVersion"] = explicitVersion
            }
            if let extraHashes = evoInventoryHashesByMod[idx], !extraHashes.isEmpty {
                dict["evo_inventory_hashes"] = extraHashes
            }
            return dict
        }
        var configObject: [String: Any] = [
            "mods": modPayloads,
            "output": [
                "resourcesVersion": targetVersion,
                "isolateHudOnConflict": true,
                "strictSanitize": strictSanitize,
            ],
        ]
        if !blobAliases.isEmpty {
            configObject["blob_aliases"] = blobAliases
        }
        guard let configData = try? JSONSerialization.data(withJSONObject: configObject, options: [.sortedKeys]),
              let configJSON = String(data: configData, encoding: .utf8) else {
            throw AovModMergerError.zipCreationFailed(AppLanguage.current.text("merge.error.build_config"))
        }

        let uploadBundleBytes = Int64(configBundleData.count)
        emit(
            AppLanguage.current.text("merge.progress.uploading_server"),
            formatBytePair(0, uploadBundleBytes),
            0.30
        )

        let planResult = await APIService.shared.mergePlanWithQueue(
            fileURL: configBundleURL,
            configJSON: configJSON,
            token: LicenseManager.shared.authToken,
            hwid: LicenseManager.shared.deviceIdentifier,
            gateID: gateID,
            onTransferProgress: { transfer in
                switch transfer {
                case .uploading(let sent, let total, let chunkIdx, let totalChunks):
                    let effectiveTotal = total > 0 ? total : uploadBundleBytes
                    let stageTitle: String
                    if let chunkIdx, let totalChunks, totalChunks > 1 {
                        stageTitle = AppLanguage.current.text("merge.progress.uploading_chunk", chunkIdx, totalChunks)
                    } else {
                        stageTitle = AppLanguage.current.text("merge.progress.uploading_server")
                    }
                    let frac: Double? = effectiveTotal > 0
                        ? 0.30 + 0.18 * min(max(Double(sent) / Double(effectiveTotal), 0), 1)
                        : nil
                    emit(stageTitle, formatBytePair(sent, effectiveTotal), frac)
                case .downloadingResult(let received, let expected):
                    let frac: Double? = expected > 0
                        ? 0.52 + 0.13 * min(max(Double(received) / Double(expected), 0), 1)
                        : nil
                    emit(
                        AppLanguage.current.text("merge.progress.downloading_result"),
                        formatBytePair(received, expected),
                        frac
                    )
                }
            }
        ) { stage in
            switch stage {
            case .uploadingChunk(let index, let total):
                let frac = 0.30 + (0.18 * Double(max(0, index - 1)) / Double(max(1, total)))
                emit(
                    AppLanguage.current.text("merge.progress.uploading_chunk", index, total),
                    formatBytePair(0, uploadBundleBytes),
                    frac
                )
            case .queued(let position, let queueLength):
                let detail = queueLength > 1 ? "#\(position) / \(queueLength)" : "#\(position)"
                emit(AppLanguage.current.text("merge.progress.queued", position), detail, nil)
            case .processing:
                emit(AppLanguage.current.text("merge.progress.processing"), "", nil)
            case .downloadingResult:
                emit(AppLanguage.current.text("merge.progress.downloading_result"), "", nil)
            }
        }

        let plan: MergePlanResponse
        let downloadedBundleData: Data?
        switch planResult {
        case .success(let executionResult):
            plan = executionResult.response
            downloadedBundleData = executionResult.resultBundleData
        case .failure(let error):
            throw error
        }
        guard plan.ok else {
            throw AovModMergerError.invalidArchive(AppLanguage.current.text("merge.error.invalid_server_response"))
        }

        emit(AppLanguage.current.text("merge.progress.packing_zip"), "", 0.65)

        // BƯỚC 5: Nhận và giải nén các file server đã merge (nếu có)
        var serverMergedEntries: [String: Data] = [:]
        let resolvedBundleData: Data? = {
            if let downloadedBundleData, !downloadedBundleData.isEmpty {
                return downloadedBundleData
            }
            if let encoded = plan.zipBytesB64, let decoded = Data(base64Encoded: encoded), !decoded.isEmpty {
                return decoded
            }
            return nil
        }()
        if let bundle = resolvedBundleData {
            let outerEntries = (try? PatchZipConverter.shared.parseZipArchive(bundle)) ?? [:]
            let rawMergedEntries: [String: Data]
            if let innerResultData = outerEntries["result.zip"]
                ?? outerEntries.first(where: { ($0.key as NSString).lastPathComponent.lowercased() == "result.zip" })?.value,
               !innerResultData.isEmpty,
               let parsedInner = try? PatchZipConverter.shared.parseZipArchive(innerResultData) {
                rawMergedEntries = parsedInner
            } else {
                rawMergedEntries = outerEntries
            }

            for (rawKey, rawData) in rawMergedEntries {
                guard let normalized = Self.normalizeAovPath(rawKey, fallbackVersion: targetVersion) else {
                    continue
                }
                let parts = normalized.split(separator: "/").map(String.init)
                let srcVer = (parts.count >= 2 && parts[0].caseInsensitiveCompare("Resources") == .orderedSame && Self.isVersionComponent(parts[1]))
                    ? parts[1]
                    : nil
                let remapped = Self.remapResourceVersion(
                    path: normalized,
                    from: srcVer,
                    to: targetVersion
                )
                guard !Self.isForbiddenTauntResourcePath(remapped) else { continue }
                serverMergedEntries[remapped] = rawData
            }
        }
        let serverMergedKeys = Set(serverMergedEntries.keys.map { $0.lowercased() })
        let sentToServerKeys = Set(collidingRefs.map { $0.remappedPath.lowercased() })

        // Xây dựng bảng build version cho từng mod theo dữ liệu server (nếu có) hoặc version.txt/summary local
        let buildVersions = plan.mergePlan?.bundleVersions ?? []
        var buildInfoByModIndex: [Int: (tuple: [Int], build: Int)] = [:]
        for modIdx in 0..<modMetas.count {
            let fallbackTuple = Self.parseVersionTupleComponents(summaries[modIdx].resourceVersion ?? "")
            var resolved: (tuple: [Int], build: Int) = (fallbackTuple, 0)
            if modIdx < buildVersions.count, buildVersions[modIdx].modName == summaries[modIdx].fileName {
                let bv = buildVersions[modIdx]
                resolved = (bv.versionTuple ?? fallbackTuple, bv.buildNumber ?? 0)
            } else if let matched = buildVersions.first(where: { $0.modName == summaries[modIdx].fileName }) {
                resolved = (matched.versionTuple ?? fallbackTuple, matched.buildNumber ?? 0)
            }
            buildInfoByModIndex[modIdx] = resolved
        }

        // BƯỚC 6: Tạo file kết quả (.zip hoặc .toto) với tốc độ cao (Streaming Copy)
        let fileManager = FileManager.default
        let outDir = outputDirectory ?? fileManager.temporaryDirectory
            .appendingPathComponent("TotoroxMergedMods", isDirectory: true)
        try fileManager.createDirectory(at: outDir, withIntermediateDirectories: true)

        let serverOutName = plan.mergePlan?.outputFilename.flatMap { raw -> String? in
            let sanitized = (raw as NSString).lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !sanitized.isEmpty else { return nil }
            let stem = URL(fileURLWithPath: sanitized).deletingPathExtension().lastPathComponent
            return stem.isEmpty ? nil : "\(stem).\(outputFormat.fileExtension)"
        }
        let outName = serverOutName ?? Self.makeMergedOutputFilename(
            loadedModsWithHeroes: summaries.map { (heroIDs: $0.heroIDs, fileName: $0.fileName) },
            fileExtension: outputFormat.fileExtension
        )
        let outURL = Self.uniqueOutputURL(in: outDir, preferredName: outName, fileManager: fileManager)

        var modHandles: [FileHandle?] = []
        for url in effectiveInputURLs {
            _ = url.startAccessingSecurityScopedResource()
            let handle = try? FileHandle(forReadingFrom: url)
            modHandles.append(handle)
        }
        defer {
            for (idx, handle) in modHandles.enumerated() {
                try? handle?.close()
                effectiveInputURLs[idx].stopAccessingSecurityScopedResource()
            }
        }

        // Recognize markers within one input only; never join an incomplete map
        // with companions supplied by another mod. Only eight-byte entries are read.
        var mapMarkersByMod: [Set<String>] = []
        for (index, meta) in modMetas.enumerated() {
            var sizes: [String: UInt64] = [:]
            var markers: [String: Data] = [:]
            for (path, header) in meta.headers {
                guard let canonical = Self.normalizeAovPath(path, fallbackVersion: targetVersion) else { continue }
                let remapped = Self.remapResourceVersion(path: canonical, from: meta.summary.resourceVersion, to: targetVersion)
                sizes[remapped] = UInt64(header.uncompressedSize)
                if header.uncompressedSize == 8 && remapped.lowercased().contains("/assetbundle/scene/") {
                    markers[remapped] = try PatchZipConverter.shared.extractZipEntry(
                        header: header, from: effectiveInputURLs[index]
                    )
                }
            }
            mapMarkersByMod.append(Self.completeMapMarkerPaths(entrySizes: sizes, markerPayloads: markers))
        }

        do {
            let zipWriter: PatchZipConverter.ZipArchiveWriter? = outputFormat == .zip
                ? try PatchZipConverter.ZipArchiveWriter(destinationURL: outURL)
                : nil
            let packageTitle = outURL.deletingPathExtension().lastPathComponent
            let totoWriter: TotoPackageWriter? = outputFormat == .toto
                ? try TotoPackageWriter(
                    destinationURL: outURL,
                    options: TotoPackageWriter.Options(
                        name: packageTitle,
                        author: "Totorox",
                        bundleIDs: ["com.garena.game.kgvn"],
                        rootAnchor: .documents,
                        installMode: .mergeOverwrite,
                        backupBeforeWrite: true,
                        minAppVersion: targetVersion,
                        appKind: "aov",
                        encryption: resolvedTotoEncryption
                    )
                )
                : nil
            defer {
                zipWriter?.cancel()
                totoWriter?.cancel()
            }

            // Xác định trước danh sách các tệp local sẽ ghi để tính đúng tổng số tệp & dung lượng
            // cho thanh tiến độ đóng gói thực (tránh đứng cứng tại 75%).
            var modIndicesByPath: [String: Set<Int>] = [:]
            var nonEmptyModsByPath: [String: Set<Int>] = [:]
            for (key, refs) in pathGroups where !serverMergedKeys.contains(key) {
                modIndicesByPath[key] = Set(refs.map(\.modIndex))
                nonEmptyModsByPath[key] = Set(refs.filter { $0.header.uncompressedSize > 0 }.map(\.modIndex))
            }
            let familyResolution = Self.resolveFamilyWinningModByKey(
                pathKeys: Array(modIndicesByPath.keys),
                modIndicesByPath: modIndicesByPath,
                nonEmptyModsByPath: nonEmptyModsByPath,
                buildInfoByModIndex: buildInfoByModIndex
            )
            let isolateHud = plan.mergePlan?.isolateHudOnConflict ?? true
            let dropConflictingGlobalHud = isolateHud && Self.shouldIsolateGlobalHudConflict(
                summaries: summaries,
                modIndicesByPath: modIndicesByPath
            )

            var winningLocalEntries: [(normalizedKey: String, winner: ModHeaderRef)] = []
            winningLocalEntries.reserveCapacity(pathGroups.count)
            for normalizedKey in pathGroups.keys.sorted() {
                guard !Self.isForbiddenTauntResourcePath(normalizedKey) else { continue }
                guard !serverMergedKeys.contains(normalizedKey) else { continue }
                if !serverMergedKeys.isEmpty && (normalizedKey.hasSuffix("heroinfolua.pkg.bytes") || sentToServerKeys.contains(normalizedKey)) {
                    // Server đã xử lý tệp này và chủ động loại bỏ (vd: HeroInfoLua cũ, HeroSkin_1 khi gộp RPack, Databin đã gộp vào Vanhoc_Milo/*, hoặc bundle RPack cấm).
                    continue
                }
                if normalizedKey.contains("/sound/android/") || normalizedKey.contains("/assetbundle/misc/loadingnoticecombined") {
                    // Gói iOS không dùng Sound/Android/* và loại bỏ banner ảnh quảng cáo sảnh `loadingnoticecombined*`.
                    continue
                }
                if dropConflictingGlobalHud && Self.isGlobalHudConflictPath(normalizedKey) {
                    continue
                }
                guard var candidateRefs = pathGroups[normalizedKey] else { continue }
                if normalizedKey.contains("/assetbundle/scene/") && normalizedKey.hasSuffix(".assetbundle") {
                    // Retain recognized map markers with their complete scene family.
                    candidateRefs = candidateRefs.filter {
                        $0.header.uncompressedSize == 0 || $0.header.uncompressedSize >= 64
                            || mapMarkersByMod[$0.modIndex].contains(normalizedKey)
                    }
                    if candidateRefs.isEmpty { continue }
                }
                if let fam = Self.assetBundleFamilyKey(forNormalizedPath: normalizedKey),
                   let allowedMod = familyResolution.familyWinnerByKey[fam] {
                    candidateRefs = candidateRefs.filter { $0.modIndex == allowedMod }
                } else if let hudWinner = familyResolution.hudConflictWinner,
                          Self.isGlobalUISoundBankPath(normalizedKey) {
                    candidateRefs = candidateRefs.filter { $0.modIndex == hudWinner }
                }
                guard let winner = Self.selectWinningLocalRef(candidateRefs, buildInfoByModIndex: buildInfoByModIndex) else {
                    continue
                }
                winningLocalEntries.append((normalizedKey: normalizedKey, winner: winner))
            }

            // Nếu gói đầu ra có Databin/__totorox_evo_profile.json từ server và có thêm tệp nhẹ local
            // thuộc phạm vi inventory EVO, hợp nhất SHA-256 của các tệp local đó vào manifest để gói
            // thành phẩm khớp 100% inventory khi gộp tiếp hoặc chạy Auto-Updater.
            if let evoProfileServerKey = serverMergedEntries.keys.first(where: { Self.isEvoProfilePath($0) }),
               let evoProfileData = serverMergedEntries[evoProfileServerKey] {
                var localEvoHashes: [String: String] = [:]
                for item in winningLocalEntries {
                    let relPath = Self.stripResourcesVersionPrefix(item.winner.remappedPath)
                    guard Self.isEvoProfileInventoryPath(relPath) else { continue }
                    let rawLocal = try PatchZipConverter.shared.extractZipEntry(
                        header: item.winner.header,
                        from: effectiveInputURLs[item.winner.modIndex]
                    )
                    let finalLocalBytes = item.normalizedKey.hasSuffix(".pkg.bytes")
                        ? Self.ensurePkgArchiveStored(rawLocal)
                        : rawLocal
                    localEvoHashes[relPath] = Self.sha256Hex(finalLocalBytes)
                }
                if !localEvoHashes.isEmpty,
                   let updatedProfile = Self.mergeLocalHashesIntoEvoProfile(
                       profileData: evoProfileData,
                       extraHashes: localEvoHashes
                   ) {
                    serverMergedEntries[evoProfileServerKey] = updatedProfile
                }
            }

            let sortedServerKeys = serverMergedEntries.keys.sorted()
            let totalPackEntries = max(1, sortedServerKeys.count + winningLocalEntries.count)
            let serverPackBytes = sortedServerKeys.reduce(Int64(0)) { $0 + Int64(serverMergedEntries[$1]?.count ?? 0) }
            let localPackBytes = winningLocalEntries.reduce(Int64(0)) { acc, item in
                let weight = outputFormat == .zip ? item.winner.header.compressedSize : item.winner.header.uncompressedSize
                return acc + Int64(weight)
            }
            let totalPackBytes = serverPackBytes + localPackBytes
            let packStageTitle = AppLanguage.current.text("merge.progress.packing_zip")
            var writtenPackEntries = 0
            var writtenPackBytes: Int64 = 0
            var lastPackEmitNs: UInt64 = 0

            let emitPackProgress: (Bool) -> Void = { force in
                let nowNs = DispatchTime.now().uptimeNanoseconds
                if !force, lastPackEmitNs != 0, nowNs >= lastPackEmitNs, (nowNs - lastPackEmitNs) < 70_000_000 {
                    return
                }
                lastPackEmitNs = nowNs
                let ratio: Double = totalPackBytes > 0
                    ? min(max(Double(writtenPackBytes) / Double(totalPackBytes), 0), 1)
                    : min(max(Double(writtenPackEntries) / Double(totalPackEntries), 0), 1)
                let frac = 0.65 + 0.34 * ratio
                let detail = "\(writtenPackEntries)/\(totalPackEntries) · \(formatBytePair(writtenPackBytes, totalPackBytes))"
                emit(packStageTitle, detail, frac)
            }

            emitPackProgress(true)

            // 1. Ghi các file cấu hình server đã merge
            for path in sortedServerKeys {
                guard let data = serverMergedEntries[path] else { continue }
                if let zw = zipWriter {
                    try zw.add(path: path, data: data)
                } else if let tw = totoWriter {
                    try tw.add(path: path, data: data)
                }
                writtenPackEntries += 1
                writtenPackBytes += Int64(data.count)
                emitPackProgress(false)
            }

            // 2. Ghi toàn bộ các file còn lại (cấu hình không xung đột + tài nguyên nặng)
            for item in winningLocalEntries {
                let normalizedKey = item.normalizedKey
                let winner = item.winner
                let entryWeight = Int64(outputFormat == .zip ? winner.header.compressedSize : winner.header.uncompressedSize)
                guard let sourceHandle = modHandles[winner.modIndex] else {
                    throw AovModMergerError.invalidArchive(
                        AppLanguage.current.text("merge.error.open_source_mod", summaries[winner.modIndex].fileName)
                    )
                }

                // Các gói .pkg.bytes phải luôn đóng gói ở chế độ STORE (method 0) cả lớp ngoài lẫn entry bên trong
                // để CFileManager của AOV đọc trực tiếp không bị kẹt 88%
                if normalizedKey.hasSuffix(".pkg.bytes") {
                    let rawPkgData = try PatchZipConverter.shared.extractZipEntry(
                        header: winner.header,
                        from: effectiveInputURLs[winner.modIndex]
                    )
                    let normalizedPkgData = Self.ensurePkgArchiveStored(rawPkgData)
                    if let tw = totoWriter {
                        try tw.add(path: winner.remappedPath, data: normalizedPkgData)
                        writtenPackEntries += 1
                        writtenPackBytes += entryWeight
                        emitPackProgress(false)
                        continue
                    }
                    if winner.header.compressionMethod != 0 || normalizedPkgData != rawPkgData {
                        try zipWriter?.add(path: winner.remappedPath, data: normalizedPkgData)
                        writtenPackEntries += 1
                        writtenPackBytes += entryWeight
                        emitPackProgress(false)
                        continue
                    }
                }

                if let zw = zipWriter {
                    try zw.copyRawEntry(
                        destinationPath: winner.remappedPath,
                        from: sourceHandle,
                        payloadOffset: winner.header.payloadOffset,
                        compressedSize: winner.header.compressedSize,
                        uncompressedSize: winner.header.uncompressedSize,
                        compressionMethod: winner.header.compressionMethod,
                        crc32: winner.header.crc32
                    )
                } else if let tw = totoWriter {
                    try tw.addZipEntry(
                        path: winner.remappedPath,
                        header: winner.header,
                        from: sourceHandle,
                        archiveURL: effectiveInputURLs[winner.modIndex]
                    )
                }
                writtenPackEntries += 1
                writtenPackBytes += entryWeight
                emitPackProgress(false)
            }

            emitPackProgress(true)

            let totalFiles: Int
            if let zw = zipWriter {
                try zw.finish()
                totalFiles = zw.totalEntriesWritten
            } else if let tw = totoWriter {
                _ = try tw.finish()
                totalFiles = tw.totalEntriesWritten
            } else {
                totalFiles = 0
            }

            let outputSize = Int64((try? outURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            let mergedConflicts = plan.mergePlan?.conflicts ?? detectedConflicts
            let serverFilesCount = serverMergedEntries.count

            let finalLogs = logs + [AppLanguage.current.text("merge.log.server_merged", serverFilesCount, mergedConflicts)]
            emit(
                AppLanguage.current.text("merge.progress.done"),
                "\(totalFiles) · \(formatByteCount(outputSize))",
                1.0
            )

            return AovMergeResult(
                outputZipURL: outURL,
                outputFileSize: outputSize,
                resourceVersion: targetVersion,
                mergedMods: summaries,
                totalFilesWritten: totalFiles,
                smartMergedConflicts: mergedConflicts,
                logs: finalLogs
            )
        } catch {
            try? fileManager.removeItem(at: outURL)
            throw AovModMergerError.zipCreationFailed(error.localizedDescription)
        }
    }

    // MARK: - Helpers

    private struct ModHeaderRef: Sendable {
        let modIndex: Int
        let originalPath: String
        let remappedPath: String
        let header: PatchZipConverter.ZipArchiveEntryHeader
    }

    private struct ModMetadata: Sendable {
        let summary: AovModSummary
        let headers: [String: PatchZipConverter.ZipArchiveEntryHeader]
    }

    /// Đảm bảo mọi entry bên trong gói `.pkg.bytes` dùng compression method 0 (`STORE`)
    /// để `CFileManager` của AOV đọc trực tiếp không bị treo ở màn hình tải 88%.
    static func ensurePkgArchiveStored(_ rawPkgData: Data) -> Data {
        guard let innerHeaders = try? PatchZipConverter.shared.readZipArchiveHeaders(from: rawPkgData),
              innerHeaders.values.contains(where: { $0.compressionMethod != 0 }) else {
            return rawPkgData
        }
        guard let parsed = try? PatchZipConverter.shared.parseZipArchive(rawPkgData),
              !parsed.isEmpty else {
            return rawPkgData
        }
        let sortedEntries = parsed.keys.sorted().compactMap { key -> (path: String, data: Data)? in
            guard let data = parsed[key] else { return nil }
            return (path: key, data: data)
        }
        return (try? PatchZipConverter.shared.buildZipArchive(entries: sortedEntries)) ?? rawPkgData
    }

    /// Đường dẫn cấu hình mà server thật sự chạy pipeline merge:
    /// `CommonActions` (XML), `Databin` (MSES), `Thanos` (HeroSkin_1/2) và hai assetbundle
    /// metadata `ResourcePackerInfoSetAll` / `ResourceVerificationInfoSetAll` (thêm entry
    /// cho asset mới). Mọi file khác do client giữ nguyên và ghép local.
    private static let aovKnownRootDirectories: Set<String> = [
        "ages", "assetrefs", "databin", "assetbundle", "sound",
        "thanos", "prefab_characters", "behaviac", "lua_signed", "languages", "camera",
        "vanhoc_milo", "totorox_mod", "vannhoc_mod"
    ]

    private static let aovKnownRootFiles: Set<String> = [
        "version.txt", "heroinfolua.pkg.bytes", "kernellua.pkg.bytes", "stablesystems_3.pkg.bytes"
    ]

    /// Chuẩn hóa đường dẫn entry trong gói mod AOV về dạng `Resources/<version>/...`.
    /// Trả về `nil` nếu đây là tệp rác hệ thống (`__MACOSX`, `.DS_Store`, `._*`),
    /// metadata wrapper (`patch.json`, `config.json`, `merge_plan.json`, `result.zip`, `*.3105`)
    /// hoặc tệp ngoài cây tài nguyên AOV.
    public static func normalizeAovPath(_ rawPath: String, fallbackVersion: String? = nil) -> String? {
        var cleaned = rawPath.replacingOccurrences(of: "\\", with: "/").trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasPrefix("./") {
            cleaned.removeFirst(2)
        }
        while cleaned.hasPrefix("/") {
            cleaned.removeFirst()
        }
        guard !cleaned.isEmpty, !cleaned.hasSuffix("/") else { return nil }

        let parts = cleaned
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)
            .filter { $0 != "." && $0 != ".." }
        guard !parts.isEmpty else { return nil }

        let lowerParts = parts.map { $0.lowercased() }
        let fileNameLower = lowerParts.last ?? ""
        if lowerParts.contains("__macosx") || fileNameLower.hasPrefix("._") || fileNameLower == ".ds_store" {
            return nil
        }
        let metadataFiles: Set<String> = [
            "patch.json", "manifest.json", "config.json", "merge_plan.json", "result.zip", "payload.3105"
        ]
        if metadataFiles.contains(fileNameLower) || fileNameLower.hasSuffix(".3105") {
            return nil
        }

        // 1. Đường dẫn có thành phần "Resources" rõ ràng (vd: "Pack/com.garena.game.kgvn/Documents/Resources/1.64.1/...")
        if let resIdx = lowerParts.firstIndex(of: "resources") {
            let tail = Array(parts[(resIdx + 1)...])
            guard !tail.isEmpty else { return nil }
            return (["Resources"] + tail).joined(separator: "/")
        }

        // 2. Bắt đầu ngay bằng số phiên bản (vd: "1.64.1/Ages/...")
        if parts.count >= 2, Self.isVersionComponent(parts[0]) {
            return (["Resources"] + parts).joined(separator: "/")
        }

        // 3. Lồng trong thư mục wrapper/Documents trước số phiên bản (vd: "ModPack/1.64.1/Ages/...")
        if parts.count >= 3 {
            for idx in 1..<(parts.count - 1) {
                let nextLower = lowerParts[idx + 1]
                if Self.isVersionComponent(parts[idx]),
                   Self.aovKnownRootDirectories.contains(nextLower) || Self.aovKnownRootFiles.contains(nextLower) {
                    return (["Resources"] + Array(parts[idx...])).joined(separator: "/")
                }
            }
        }

        // 4. Đường dẫn không có số phiên bản nhưng bắt đầu bằng thư mục/tệp gốc AOV hợp lệ
        if let fallback = fallbackVersion, !fallback.isEmpty {
            var trimmed = parts
            if lowerParts.first == "documents", parts.count >= 2 {
                trimmed = Array(parts.dropFirst())
            } else if lowerParts.first == "payload", parts.count >= 3 {
                trimmed = Array(parts.dropFirst())
                if let firstLower = trimmed.first?.lowercased(), firstLower.hasPrefix("com."), trimmed.count >= 2 {
                    trimmed.removeFirst()
                }
            }
            if let firstLower = trimmed.first?.lowercased() {
                if (Self.aovKnownRootDirectories.contains(firstLower) && trimmed.count >= 2)
                    || (trimmed.count == 1 && Self.aovKnownRootFiles.contains(firstLower)) {
                    return (["Resources", fallback] + trimmed).joined(separator: "/")
                }
            }
        }

        return nil
    }

    private static func isVersionComponent(_ component: String) -> Bool {
        guard component.contains(".") else { return false }
        let parts = component.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count >= 2 && parts.count <= 4 && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
    }

    private static func parseVersionTupleComponents(_ version: String) -> [Int] {
        let cleaned = version.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return [] }
        return cleaned.split(separator: ".").map { part -> Int in
            let digits = part.prefix { $0.isNumber }
            return Int(digits) ?? 0
        }
    }

    private static func compareBuildVersion(
        _ lhs: (tuple: [Int], build: Int),
        _ rhs: (tuple: [Int], build: Int)
    ) -> Int {
        let maxCount = max(lhs.tuple.count, rhs.tuple.count)
        for idx in 0..<maxCount {
            let l = idx < lhs.tuple.count ? lhs.tuple[idx] : 0
            let r = idx < rhs.tuple.count ? rhs.tuple[idx] : 0
            if l != r { return l < r ? -1 : 1 }
        }
        if lhs.build != rhs.build {
            return lhs.build < rhs.build ? -1 : 1
        }
        return 0
    }

    static let mapMarkerSignature = Data("TOTOROX!".utf8)
    static let acceptedMapMarkerPayloads: Set<Data> = [
        Data("TOTOROX!".utf8),
        Data("ZMODSKIN".utf8),
    ]

    static func completeMapMarkerPaths(entrySizes: [String: UInt64], markerPayloads: [String: Data]) -> Set<String> {
        let sizes = Dictionary(entrySizes.map { ($0.key.replacingOccurrences(of: "\\", with: "/").lowercased(), $0.value) },
                               uniquingKeysWith: { first, _ in first })
        let payloads = Dictionary(markerPayloads.map { ($0.key.replacingOccurrences(of: "\\", with: "/").lowercased(), $0.value) },
                                  uniquingKeysWith: { first, _ in first })
        var result = Set<String>()
        let suffix = "/scene_artist_5v5_v4_lv1.assetbundle"
        for path in sizes.keys where path.hasSuffix(suffix) && path.contains("/assetbundle/scene/") {
            let directory = String(path.dropLast(suffix.count))
            let markers = (1...4).map { "\(directory)/scene_artist_5v5_v4_lv\($0).assetbundle" }
            let companions = ["scene_artist_5v5_v4_lv1_raw", "scene_design_pvptest"]
                .map { "\(directory)/\($0).assetbundle" }
            if markers.allSatisfy({ payload in
                guard let data = payloads[payload] else { return false }
                return acceptedMapMarkerPayloads.contains(data)
            })
                && companions.allSatisfy({ (sizes[$0] ?? 0) >= 64 }) {
                result.formUnion(markers)
            }
        }
        return result
    }

    static func assetBundleFamilyKey(forNormalizedPath lowerPath: String) -> String? {
        let unified = lowerPath.replacingOccurrences(of: "\\", with: "/").lowercased()
        guard unified.hasSuffix(".assetbundle") else { return nil }
        if unified.hasSuffix("resourcepackerinfosetall.assetbundle")
            || unified.hasSuffix("resourceverificationinfosetall.assetbundle") {
            return nil
        }
        let dirPart: String
        let fileName: String
        if let slashIdx = unified.lastIndex(of: "/") {
            dirPart = String(unified[..<slashIdx])
            fileName = String(unified[unified.index(after: slashIdx)...])
        } else {
            dirPart = ""
            fileName = unified
        }
        if dirPart.hasSuffix("/assetbundle/scene")
            && fileName.range(of: #"^(?:scene_artist_5v5_v4_lv[1-5](?:_raw)?|scene_design_pvptest)\.assetbundle$"#,
                              options: .regularExpression) != nil {
            return "\(dirPart)/__map_5v5_v4__"
        }
        if dirPart.hasSuffix("/assetbundle/uisystem/battle")
            && (fileName.hasPrefix("battlecommon") || fileName.hasPrefix("battleotherui")) {
            return "\(dirPart)/__battle_hud__"
        }
        var stem = String(fileName.dropLast(".assetbundle".count))
        for rawSuffix in ["_raw_mat", "_raw_h", "_raw"] {
            if stem.hasSuffix(rawSuffix), stem.count > rawSuffix.count {
                stem = String(stem.dropLast(rawSuffix.count))
                break
            }
        }
        return dirPart.isEmpty ? stem : "\(dirPart)/\(stem)"
    }

    static func isGlobalUISoundBankPath(_ lowerPath: String) -> Bool {
        let unified = lowerPath.replacingOccurrences(of: "\\", with: "/").lowercased()
        return unified.hasSuffix("/sound/ios/ui.bnk")
            || unified.hasSuffix("/sound/ios/vietnamese/ui.bnk")
            || unified.hasSuffix("/sound/android/ui.bnk")
            || unified.hasSuffix("/sound/android/vietnamese/ui.bnk")
    }

    static func isGlobalHudConflictPath(_ lowerPath: String) -> Bool {
        let unified = lowerPath.replacingOccurrences(of: "\\", with: "/").lowercased()
        if unified.hasSuffix("/assetbundle/uisystem/atlas/primary/allshared.assetbundle")
            || unified.hasSuffix("/assetbundle/uisystem/atlas/primary/allshared_raw.assetbundle")
            || unified.hasSuffix("/assetbundle/uisystem/allshared.assetbundle")
            || unified.hasSuffix("/assetbundle/uisystem/allshared_raw.assetbundle") {
            return true
        }
        if let slashIdx = unified.lastIndex(of: "/") {
            let dirPart = String(unified[..<slashIdx])
            let fileName = String(unified[unified.index(after: slashIdx)...])
            if (dirPart.hasSuffix("/assetbundle/uisystem") || dirPart.hasSuffix("/assetbundle/uisystem/atlas/primary"))
                && fileName.hasPrefix("allshared")
                && fileName.hasSuffix(".assetbundle") {
                return true
            }
            if dirPart.hasSuffix("/assetbundle/uisystem/battle")
                && (fileName.hasPrefix("battlecommon") || fileName.hasPrefix("battleotherui")) {
                return true
            }
        }
        return Self.isGlobalUISoundBankPath(unified)
    }

    static func shouldIsolateGlobalHudConflict(
        summaries: [AovModSummary],
        modIndicesByPath: [String: Set<Int>]
    ) -> Bool {
        var modsWithGlobalHud = Set<Int>()
        for (key, mods) in modIndicesByPath {
            if Self.isGlobalHudConflictPath(key) {
                modsWithGlobalHud.formUnion(mods)
            }
        }
        guard !modsWithGlobalHud.isEmpty else { return false }
        if modsWithGlobalHud.count >= 2 {
            return true
        }
        let heroModsWithGlobalHud = modsWithGlobalHud.filter {
            $0 < summaries.count && !summaries[$0].heroIDs.isEmpty
        }
        guard !heroModsWithGlobalHud.isEmpty else { return false }
        let heroModsCount = summaries.filter { !$0.heroIDs.isEmpty }.count
        if heroModsCount >= 2 {
            return true
        }
        let distinctHeroSets = Set(summaries.map { $0.heroIDs.sorted() }.filter { !$0.isEmpty })
        return distinctHeroSets.count >= 2
    }

    static func resolveFamilyWinningModByKey(
        pathKeys: [String],
        modIndicesByPath: [String: Set<Int>],
        nonEmptyModsByPath: [String: Set<Int>],
        buildInfoByModIndex: [Int: (tuple: [Int], build: Int)]
    ) -> (familyWinnerByKey: [String: Int], hudConflictWinner: Int?) {
        var familyMods: [String: Set<Int>] = [:]
        var familyNonEmptyMods: [String: Set<Int>] = [:]
        var modsWithAllShared = Set<Int>()

        for key in pathKeys {
            let unified = key.replacingOccurrences(of: "\\", with: "/").lowercased()
            if unified.hasSuffix("/assetbundle/uisystem/atlas/primary/allshared.assetbundle")
                || unified.hasSuffix("/assetbundle/uisystem/allshared.assetbundle")
                || unified.hasSuffix("/assetbundle/uisystem/allshared_raw.assetbundle") {
                if let mods = modIndicesByPath[key] {
                    modsWithAllShared.formUnion(mods)
                }
            }
            guard let fam = Self.assetBundleFamilyKey(forNormalizedPath: unified),
                  let mods = modIndicesByPath[key] else {
                continue
            }
            familyMods[fam, default: []].formUnion(mods)
            if let nonEmpty = nonEmptyModsByPath[key] {
                familyNonEmptyMods[fam, default: []].formUnion(nonEmpty)
            }
        }

        var familyWinnerByKey: [String: Int] = [:]
        var hudConflictWinner: Int?
        for (fam, candidates) in familyMods {
            let isHud = fam.hasSuffix("/__battle_hud__")
            let nonEmptySet = familyNonEmptyMods[fam] ?? []
            guard let winner = candidates.max(by: { lhs, rhs in
                let lBuild = buildInfoByModIndex[lhs] ?? ([], 0)
                let rBuild = buildInfoByModIndex[rhs] ?? ([], 0)
                let cmp = Self.compareBuildVersion(lBuild, rBuild)
                if cmp != 0 { return cmp < 0 }
                if isHud {
                    let lShared = modsWithAllShared.contains(lhs)
                    let rShared = modsWithAllShared.contains(rhs)
                    if lShared != rShared { return !lShared }
                }
                let lHasData = nonEmptySet.contains(lhs)
                let rHasData = nonEmptySet.contains(rhs)
                if lHasData != rHasData { return !lHasData }
                return lhs < rhs
            }) else { continue }
            familyWinnerByKey[fam] = winner
            if isHud && candidates.count >= 2 {
                hudConflictWinner = winner
            }
        }
        return (familyWinnerByKey, hudConflictWinner)
    }

    private static func selectWinningLocalRef(
        _ refs: [ModHeaderRef],
        buildInfoByModIndex: [Int: (tuple: [Int], build: Int)]
    ) -> ModHeaderRef? {
        return refs.max { lhs, rhs in
            let lBuild = buildInfoByModIndex[lhs.modIndex] ?? ([], 0)
            let rBuild = buildInfoByModIndex[rhs.modIndex] ?? ([], 0)
            let cmp = Self.compareBuildVersion(lBuild, rBuild)
            if cmp != 0 {
                return cmp < 0
            }
            let lNonEmpty = lhs.header.uncompressedSize > 0
            let rNonEmpty = rhs.header.uncompressedSize > 0
            if lNonEmpty != rNonEmpty {
                return !lNonEmpty
            }
            return lhs.modIndex < rhs.modIndex
        }
    }

    public static func isRPackRedirectPath(_ lowerPath: String) -> Bool {
        let unified = lowerPath.replacingOccurrences(of: "\\", with: "/").lowercased()
        return unified.contains("/vanhoc_milo/vanhoc_milo_")
            || unified.hasPrefix("vanhoc_milo/vanhoc_milo_")
            || unified.contains("/totorox_mod/totorox_mod_")
            || unified.hasPrefix("totorox_mod/totorox_mod_")
            || unified.contains("/vannhoc_mod/vannhoc_mod_")
            || unified.hasPrefix("vannhoc_mod/vannhoc_mod_")
    }

    public static func isEvoProfilePath(_ path: String) -> Bool {
        let unified = path.replacingOccurrences(of: "\\", with: "/").lowercased()
        return unified == "databin/__totorox_evo_profile.json"
            || unified.hasSuffix("/databin/__totorox_evo_profile.json")
    }

    public static func stripResourcesVersionPrefix(_ path: String) -> String {
        let unified = path.replacingOccurrences(of: "\\", with: "/")
        let parts = unified.split(separator: "/", omittingEmptySubsequences: false)
        if parts.count >= 3,
           parts[0].caseInsensitiveCompare("Resources") == .orderedSame {
            return parts.dropFirst(2).joined(separator: "/")
        }
        return unified
    }

    public static func isEvoProfileInventoryPath(_ relativePath: String) -> Bool {
        let normalized = stripResourcesVersionPrefix(relativePath)
        let parts = normalized.split(separator: "/", omittingEmptySubsequences: false)
        if normalized.isEmpty || normalized.hasPrefix("/") || normalized.contains(":")
            || parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) {
            return false
        }
        let key = normalized.lowercased()
        let heavy = key.hasSuffix(".bnk")
            || (key.hasSuffix(".assetbundle")
                && !key.hasSuffix("resourcepackerinfosetall.assetbundle")
                && !key.hasSuffix("resourceverificationinfosetall.assetbundle")
                && !key.contains("loadingnotice")
                && !key.contains("allshared")
                && !isRPackRedirectPath("/" + key))
        let clientOnly = key.hasPrefix("languages/")
            && !key.hasSuffix("languagemap.txt")
            && !key.hasSuffix("lanmapincremental.txt")
        return key != "databin/__totorox_evo_profile.json"
            && !heavy
            && !clientOnly
            && key != "__totorox_old_mod_bundles.json"
    }

    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func mergeLocalHashesIntoEvoProfile(
        profileData: Data,
        extraHashes: [String: String]
    ) -> Data? {
        guard !extraHashes.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: profileData) as? [String: Any],
              let schema = root["schema"] as? String,
              schema == "totorox.evo-profile/1",
              let items = root["items"] as? [[String: Any]],
              var files = root["files"] as? [String: String] else {
            return nil
        }
        var existingLower = Set(files.keys.map { $0.lowercased() })
        for (path, digest) in extraHashes {
            let relPath = stripResourcesVersionPrefix(path)
            guard isEvoProfileInventoryPath(relPath) else { continue }
            let lower = relPath.lowercased()
            if existingLower.contains(lower) { continue }
            existingLower.insert(lower)
            files[relPath] = digest.lowercased()
        }
        let updated: [String: Any] = [
            "schema": schema,
            "items": items,
            "files": files,
        ]
        return try? JSONSerialization.data(
            withJSONObject: updated,
            options: [.sortedKeys, .withoutEscapingSlashes]
        )
    }

    /// Apply before both server selection and the final local streaming copy.
    /// ACE has a separate runtime validation contract and is not a taunt asset.
    public static func isForbiddenTauntResourcePath(_ path: String) -> Bool {
        let lower = path.replacingOccurrences(of: "\\", with: "/").lowercased()
        if lower.contains("taunt") || lower.contains("tombstone") || lower.contains("chaofeng")
            || lower.contains("/databin/public/") || lower.hasPrefix("databin/public/") {
            return true
        }
        let isACE = lower.range(of: #"(?:^|/)stone/[0-9]+_ace(?:\.xml)?$"#, options: .regularExpression) != nil
        let isStone = lower.split(separator: "/").contains("stone")
            || lower.range(of: #"(?:^|[/_])stone(?:\.xml)?$"#, options: .regularExpression) != nil
        return isStone && !isACE
    }

    public static func isServerConfigPath(_ relativePath: String) -> Bool {
        let lower = relativePath.replacingOccurrences(of: "\\", with: "/").lowercased()
        return lower.contains("commonactions")
            || lower.contains("databin")
            || lower.contains("thanos")
            || Self.isRPackRedirectPath(lower)
            || lower.contains("/assetrefs/")
            || lower.hasSuffix("_assetref.bytes")
            || lower.hasSuffix(".xml")
            || lower.hasSuffix(".mses")
            || lower.hasSuffix(".pkg.bytes")
            || lower.hasSuffix("/version.txt")
            || lower == "version.txt"
            || lower.hasSuffix("/languagemap.txt")
            || lower == "languagemap.txt"
            || lower.hasSuffix("/lanmapincremental.txt")
            || lower == "lanmapincremental.txt"
            || lower.hasSuffix("resourcepackerinfosetall.assetbundle")
            || lower.hasSuffix("resourceverificationinfosetall.assetbundle")
    }

    // MARK: - Universal Client-Side Ad & Notice Sanitizer (Tab Đè file)

    private static let aovBundleIdentifiers: Set<String> = [
        "com.garena.game.kgvn",
        "com.garena.game.kgtw",
        "com.garena.game.kgth",
        "com.garena.game.kgid",
        "com.ngame.allstar.eu",
        "com.tencent.ngjp",
    ]

    private static let vnCleanDialogDefaults: [String: String] = [
        "VersionIsLow": "Đã có phiên bản mới, vui lòng khởi động lại trò chơi để cập nhật.",
        "Puffer_Version_Pause_Tip": "Phiên bản hiện tại đã cũ, vui lòng cập nhật phiên bản mới nhất để vào trận.",
        "MultiGame_Not_Sync_Try": "Kết nối mạng không ổn định, vui lòng thử kết nối lại.",
        "BattleResourceCheckSystem_Restore_Tips": "Phát hiện dữ liệu tài nguyên không đồng bộ, xác nhận khởi động lại?",
        "BattleResourceCheckSystem_Confirm": "Xác nhận",
        "BattleResourceCheckSystem_Cancel": "Hủy",
    ]

    private static let enCleanDialogDefaults: [String: String] = [
        "VersionIsLow": "A new update is available. Please restart the game to update.",
        "Puffer_Version_Pause_Tip": "Current version is outdated. Please update to the latest version to enter a match.",
        "MultiGame_Not_Sync_Try": "Unstable network connection, please reconnect.",
        "BattleResourceCheckSystem_Restore_Tips": "Game resource verification noticed inconsistent data. Confirm restart?",
        "BattleResourceCheckSystem_Confirm": "Confirm",
        "BattleResourceCheckSystem_Cancel": "Cancel",
    ]

    private static let clearPromoLanguageKeys: Set<String> = [
        "83af4a840902c93e",
        "c1c3e2d12e43985a",
    ]

    private static let universalAdSubstrings: [String] = [
        "http://", "https://", "t.me/", "zalo.me/", "discord.gg/", "youtu.be/", "youtube.com/", "tiktok.com/", "fb.com/", "facebook.com/",
        "khám phá mobile", "kham pha mobile", "kamodaov", "bẩn bựa", "ban bua aov",
        "app nox mod", "z mod skin", "mod by ", "ytb:", "ytb -", "tiktok:", "zalo:", "telegram:",
        "vượt link", "vuot link", "donate qua", "3-5k/skin", "mua mod", "mua key", "file mod độc quyền",
        "lluevty", "4t4d", "kianamod", "trong đấu luyện có thể không hiển thị đầy đủ",
    ]

    private static let copyrightTailRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(\\n)+<size=\d+>(?:<i>)?<color=[^>]+>[^<]*(?:File\s*mod|Mod\s*by|Bản\s*quyền).*$"#,
        options: [.caseInsensitive]
    )

    private static func containsUniversalAdText(_ value: String) -> Bool {
        let low = value.lowercased()
        return universalAdSubstrings.contains { low.contains($0) }
    }

    /// Làm sạch bảng thông báo quảng cáo & watermark bên thứ 3 trong `languageMap.txt` thuần văn bản
    /// ngay trên thiết bị khi khách hàng dùng Tab `Đè file` lẻ cho Liên Quân Mobile.
    public static func sanitizePlainLanguageMapData(_ raw: Data) -> Data {
        guard raw.count > 16 else { return raw }
        if raw.count >= 2 && raw[raw.startIndex] == 0x22 && raw[raw.startIndex + 1] == 0x4A {
            return raw
        }
        guard let text = String(data: raw, encoding: .utf8), text.contains("=") else {
            return raw
        }
        let headSample = String(text.prefix(120_000))
        let isEnglish = !headSample.contains("Trang bị")
            && !headSample.contains("Đấu hạng")
            && (text.contains("Common_Confirm = Confirm") || text.contains("Common_Cancel = Cancel"))
        let defaults = isEnglish ? enCleanDialogDefaults : vnCleanDialogDefaults
        let newline = text.prefix(4096).contains("\r\n") ? "\r\n" : "\n"
        let stockUidWatermarkLine = "Tip_WaterMark_Str = UID: {0}"

        var changed = false
        var foundWatermark = false
        let normalizedText = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let rawLines = normalizedText.components(separatedBy: "\n")
        var outLines: [String] = []
        outLines.reserveCapacity(rawLines.count)

        for line in rawLines {
            if let eqIdx = line.firstIndex(of: "=") {
                let key = line[..<eqIdx].trimmingCharacters(in: .whitespaces)
                let val = line[line.index(after: eqIdx)...].trimmingCharacters(in: .whitespaces)
                if key == "Tip_WaterMark_Str" {
                    foundWatermark = true
                    let isThirdPartyAd = Self.containsUniversalAdText(val)
                    if !val.isEmpty && !isThirdPartyAd {
                        outLines.append(line)
                    } else {
                        if line != stockUidWatermarkLine { changed = true }
                        outLines.append(stockUidWatermarkLine)
                    }
                    continue
                }
                if let cleanDefault = defaults[key], containsUniversalAdText(val) {
                    outLines.append("\(key) = \(cleanDefault)")
                    changed = true
                    continue
                }
                if clearPromoLanguageKeys.contains(key.lowercased()), !val.isEmpty {
                    outLines.append("\(key) = ")
                    changed = true
                    continue
                }
                if val.contains("<"),
                   let regex = copyrightTailRegex {
                    let nsVal = val as NSString
                    let fullRange = NSRange(location: 0, length: nsVal.length)
                    if let match = regex.firstMatch(in: val, options: [], range: fullRange),
                       match.range.location != NSNotFound {
                        let trimmedVal = nsVal.substring(to: match.range.location)
                            .trimmingCharacters(in: .whitespaces)
                        outLines.append("\(key) = \(trimmedVal)")
                        changed = true
                        continue
                    }
                }
                if containsUniversalAdText(val) && (
                    val.lowercased().contains("vượt link")
                    || val.lowercased().contains("donate qua")
                    || val.lowercased().contains("3-5k/skin")
                    || val.lowercased().contains("file mod độc quyền")
                    || val.lowercased().contains("khám phá mobile")
                    || val.lowercased().contains("kham pha mobile")
                    || val.lowercased().contains("https://")
                    || val.lowercased().contains("http://")
                ) {
                    outLines.append("\(key) = ")
                    changed = true
                    continue
                }
            }
            outLines.append(line)
        }
        if !foundWatermark {
            outLines.append(stockUidWatermarkLine)
            changed = true
        }
        guard changed else { return raw }
        let rebuilt = outLines.joined(separator: newline)
        return rebuilt.data(using: .utf8) ?? raw
    }

    /// Tự động dọn quảng cáo an toàn trên các tệp giải nén tạm trước khi `OverwriteFileView` ghi đè vào Liên Quân.
    public static func sanitizeExtractedAovFilesIfNeeded(
        mappings: [(source: String, destination: String)],
        rootURL: URL,
        targetBundleID: String
    ) {
        let cleanBundle = targetBundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let hasAovMapping = aovBundleIdentifiers.contains(cleanBundle) || mappings.contains {
            $0.destination.lowercased().contains("resources/")
        }
        guard hasAovMapping else { return }

        for mapping in mappings {
            let destLow = mapping.destination.replacingOccurrences(of: "\\", with: "/").lowercased()
            if destLow.hasSuffix("/languagemap.txt") || destLow == "languagemap.txt" {
                let fileURL = rootURL.appendingPathComponent(mapping.source)
                guard let raw = try? Data(contentsOf: fileURL) else { continue }
                let cleaned = sanitizePlainLanguageMapData(raw)
                if cleaned != raw {
                    try? cleaned.write(to: fileURL, options: .atomic)
                }
            }
        }
    }

    /// Version Resources đích: lấy bản cao nhất trong các mod, fallback `1.64.1`
    /// (mặc định của server khi client không chỉ định).
    static func resolveTargetVersion(_ summaries: [AovModSummary]) -> String {
        summaries
            .compactMap(\.resourceVersion)
            .max { compareVersion($0, $1) < 0 }
            ?? "1.64.1"
    }

    /// So sánh version dạng `1.64.10` theo từng thành phần số (không so chuỗi thô).
    private static func compareVersion(_ lhs: String, _ rhs: String) -> Int {
        let left = lhs.split(separator: ".").map { Int($0) ?? 0 }
        let right = rhs.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(left.count, right.count) {
            let l = index < left.count ? left[index] : 0
            let r = index < right.count ? right[index] : 0
            if l != r { return l < r ? -1 : 1 }
        }
        return 0
    }

    /// Đổi tiền tố `Resources/<ver>/` sang version đích, giống `run_merge` phía server.
    /// Chỉ đổi khi mod có version riêng và khác version đích.
    static func remapResourceVersion(
        path: String,
        from sourceVersion: String?,
        to targetVersion: String
    ) -> String {
        guard let sourceVersion,
              !sourceVersion.isEmpty,
              sourceVersion != targetVersion else {
            return path
        }
        let sourcePrefix = "Resources/\(sourceVersion)/"
        guard path.lowercased().hasPrefix(sourcePrefix.lowercased()) else {
            return path
        }
        return "Resources/\(targetVersion)/" + path.dropFirst(sourcePrefix.count)
    }

    /// Đọc lại entry của một gói mod. Chỉ dùng ở lượt ghép để RAM đỉnh ~1 gói.
    private static func readZipEntries(at url: URL) throws -> [String: Data] {
        let hasSecurity = url.startAccessingSecurityScopedResource()
        defer {
            if hasSecurity { url.stopAccessingSecurityScopedResource() }
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw AovModMergerError.invalidArchive(
                "\(url.lastPathComponent): \(error.localizedDescription)"
            )
        }
        do {
            return try PatchZipConverter.shared.parseZipArchive(data)
        } catch {
            throw AovModMergerError.invalidArchive(
                "\(url.lastPathComponent): \(error.localizedDescription)"
            )
        }
    }

    static func primaryHeroIDs(inPath path: String) -> [Int] {
        let unified = path.replacingOccurrences(of: "\\", with: "/")
        let fileName = (unified as NSString).lastPathComponent
        var found: [Int] = []
        var seen = Set<Int>()

        if fileName.lowercased().hasPrefix("actor_") {
            let parts = fileName.split(separator: "_")
            if parts.count >= 2, let hid = Int(parts[1]), (100...9999).contains(hid), seen.insert(hid).inserted {
                found.append(hid)
            }
        }
        if fileName.lowercased().hasSuffix("_assetref.bytes") {
            let prefix = String(fileName.dropLast("_AssetRef.bytes".count))
            if let hid = Int(prefix), (100...9999).contains(hid), seen.insert(hid).inserted {
                found.append(hid)
            }
        }
        return found
    }

    static func fallbackHeroIDs(inPath path: String) -> [Int] {
        let lower = path.replacingOccurrences(of: "\\", with: "/").lowercased()
        let patterns = [
            "(?:^|/)hero/(\\d{3,4})(?:_|/|\\.|$)",
            "(?:^|/)commercializenotify_(?:blue|red)_(\\d{3,4})(?:_|\\.|$)",
            "(?:^|/)hero[_\\-](\\d{3,4})(?:_|\\.|$)"
        ]
        var found: [Int] = []
        var seen = Set<Int>()
        let nsRange = NSRange(lower.startIndex..<lower.endIndex, in: lower)
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { continue }
            for match in regex.matches(in: lower, options: [], range: nsRange) {
                guard match.numberOfRanges > 1,
                      let idRange = Range(match.range(at: 1), in: lower),
                      let id = Int(lower[idRange]),
                      (100...9999).contains(id),
                      seen.insert(id).inserted else { continue }
                found.append(id)
            }
        }
        return found
    }

    static func heroIDs(inPath path: String) -> [Int] {
        let primary = Self.primaryHeroIDs(inPath: path)
        return primary.isEmpty ? Self.fallbackHeroIDs(inPath: path) : primary
    }

    // MARK: - Output Filename Helper (Short Hash, Max Length Protected)

    /// Tạo tên file ngắn gọn dùng Short Hash (4-6 ký tự) để chống tràn giới hạn 255 ký tự trên APFS:
    /// Format: `AOV_Mod_[Count]Heroes_[ShortHash].zip` (hoặc .3105 tùy loại file)
    /// Ví dụ: `AOV_Mod_6Heroes_a8f2.zip`
    public static func makeMergedOutputFilename(
        loadedMods: [(heroID: Int?, fileName: String)],
        fileExtension: String = "zip"
    ) -> String {
        return makeMergedOutputFilename(
            loadedModsWithHeroes: loadedMods.map { (heroIDs: $0.heroID.map { [$0] } ?? [], fileName: $0.fileName) },
            fileExtension: fileExtension
        )
    }

    public static func makeMergedOutputFilename(
        loadedModsWithHeroes: [(heroIDs: [Int], fileName: String)],
        fileExtension: String = "zip"
    ) -> String {
        var uniqueHeroes = Set<Int>()
        for mod in loadedModsWithHeroes {
            uniqueHeroes.formUnion(mod.heroIDs)
        }

        let countLabel: String
        if !uniqueHeroes.isEmpty {
            let heroCount = max(uniqueHeroes.count, loadedModsWithHeroes.count)
            countLabel = "\(heroCount)Heroes"
        } else {
            countLabel = "\(loadedModsWithHeroes.count)Mods"
        }

        let hashInput = loadedModsWithHeroes.map { mod -> String in
            let heroesPart = mod.heroIDs.isEmpty ? "x" : mod.heroIDs.sorted().map(String.init).joined(separator: ",")
            return "\(heroesPart)_\(mod.fileName)"
        }.joined(separator: "|")
        let digest = Insecure.MD5.hash(data: Data(hashInput.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        let shortHash = String(hex.prefix(4)).lowercased()

        let ext = fileExtension.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return "AOV_Mod_\(countLabel)_\(shortHash).\(ext)"
    }

    static func uniqueOutputURL(
        in directory: URL,
        preferredName: String,
        fileManager: FileManager = .default
    ) -> URL {
        let candidate = directory.appendingPathComponent(preferredName)
        guard fileManager.fileExists(atPath: candidate.path) else {
            return candidate
        }
        let nsName = preferredName as NSString
        let stem = nsName.deletingPathExtension
        let ext = nsName.pathExtension
        for index in 2...999 {
            let suffixedName = ext.isEmpty ? "\(stem)_\(index)" : "\(stem)_\(index).\(ext)"
            let nextCandidate = directory.appendingPathComponent(suffixedName)
            if !fileManager.fileExists(atPath: nextCandidate.path) {
                return nextCandidate
            }
        }
        let fallbackName = ext.isEmpty
            ? "\(stem)_\(UUID().uuidString.prefix(6))"
            : "\(stem)_\(UUID().uuidString.prefix(6)).\(ext)"
        return directory.appendingPathComponent(fallbackName)
    }
}

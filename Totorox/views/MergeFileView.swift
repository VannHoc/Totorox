import SwiftUI
import UniformTypeIdentifiers
import UIKit
import CryptoKit

struct MergeHistoryItem: Identifiable, Codable, Equatable {
    let id: UUID
    let sourceSummary: String
    let targetName: String
    let targetPath: String
    let resourceVersion: String
    let totalFilesWritten: Int
    let smartMergedConflicts: Int
    let fileSizeText: String
    let timestamp: Date
    var isProtected: Bool? = nil

    var isProtectedOutput: Bool {
        isProtected == true || ModStoreCache.shared.isProtectedURL(URL(fileURLWithPath: targetPath))
    }
}

private enum ActiveMergeSheet: Identifiable {
    case multiZipPicker
    case share(URL)

    var id: String {
        switch self {
        case .multiZipPicker:
            return "multiZipPicker"
        case .share(let url):
            return "share:\(url.path)"
        }
    }
}

private struct PersistedMergeQueueEntry: Codable {
    let id: UUID
    let filePath: String
    let fileName: String
    let fileSize: Int64
    let heroID: Int?
    let skinID: Int?
    let heroIDs: [Int]
    let skinIDs: [Int]
    let resourceVersion: String?
    let sourceFormatRaw: String
    let isEncryptedPackage: Bool
    let requiresPassword: Bool
    let sha256: String?
    let isProtected: Bool
}

@MainActor
final class MergeWorkspaceStore: ObservableObject {
    static let shared = MergeWorkspaceStore()

    @Published var selectedMods: [AovModSummary] = []
    @Published var modContentHashes: [URL: String] = [:]
    @Published var protectedModURLs: Set<URL> = []
    @Published var inputPasswordsByURL: [URL: String] = [:]
    @Published var outputPasswordText: String = ""
    @Published var outputFormat: AovMergeOutputFormat = .zip
    @Published var sterilizeMode: Bool = UserDefaults.standard.object(forKey: "totorox.merge.sterilize.v1") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(sterilizeMode, forKey: "totorox.merge.sterilize.v1")
        }
    }

    @Published var isImportingMods: Bool = false
    @Published var importProgressText: String = ""
    @Published var isMerging: Bool = false
    @Published var progressStatus: String = ""
    @Published var progressDetail: String = ""
    @Published var progressValue: Double? = nil
    @Published var mergeResult: AovMergeResult? = nil
    @Published var mergeResultIsProtected: Bool = false
    @Published var errorPresentation: AppErrorPresentation? = nil
    @Published var mergeHistory: [MergeHistoryItem] = []

    private static let maximumRetainedMerges = 10
    private static let historyStorageKey = "totorox.merge.history.v1"
    private static let queueStorageKey = "totorox.merge.queue.v1"
    private nonisolated static let queueFolderName = "TotoroxMergeQueue"
    private nonisolated static let pickedInboxFolderName = "TotoroxPickedInbox"

    private var activeImportCount: Int = 0

    nonisolated static var queueRootDirectory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent(queueFolderName, isDirectory: true)
    }

    nonisolated static var pickedInboxRootDirectory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent(pickedInboxFolderName, isDirectory: true)
    }

    /// Di chuyển/hardlink đồng bộ O(1) các URL mà `UIDocumentPickerViewController(..., asCopy: true)`
    /// trả về trước khi `documentPicker(_:didPickDocumentsAt:)` return, tránh bị iOS xoá tệp Inbox
    /// trước khi `Task.detached` kịp sao chép vào hàng đợi gộp.
    nonisolated static func claimPickedInboxURLsSynchronously(_ urls: [URL]) -> [URL] {
        let fm = FileManager.default
        let inboxRoot = pickedInboxRootDirectory
        return urls.map { url in
            let hasScope = url.startAccessingSecurityScopedResource()
            defer { if hasScope { url.stopAccessingSecurityScopedResource() } }
            let stageDir = inboxRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
            do {
                try fm.createDirectory(at: stageDir, withIntermediateDirectories: true)
                let dest = stageDir.appendingPathComponent(url.lastPathComponent, isDirectory: false)
                if (try? fm.moveItem(at: url, to: dest)) != nil {
                    return dest
                }
                if (try? fm.linkItem(at: url, to: dest)) != nil {
                    return dest
                }
                try? fm.removeItem(at: stageDir)
                return url
            } catch {
                try? fm.removeItem(at: stageDir)
                return url
            }
        }
    }

    nonisolated static func isPickedInboxURL(_ url: URL) -> Bool {
        let grandParent = url.deletingLastPathComponent().deletingLastPathComponent()
        return grandParent.lastPathComponent == pickedInboxFolderName
    }

    nonisolated static var protectedQueueRootDirectory: URL {
        ModStoreCache.shared.protectedMergeQueueDirectory
    }

    init() {
        loadPersistedQueue()
        loadPersistedHistory()
    }

    var queuedModCount: Int {
        selectedMods.count
    }

    nonisolated static func sha256Hex(forFileAt url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            var shouldBreak = false
            autoreleasepool {
                if let chunk = try? handle.read(upToCount: 1_048_576), !chunk.isEmpty {
                    hasher.update(data: chunk)
                } else {
                    shouldBreak = true
                }
            }
            if shouldBreak { break }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func cleanupStagedDirectoryIfNeeded(for stagedURL: URL) {
        let parentDir = stagedURL.deletingLastPathComponent()
        let grandParent = parentDir.deletingLastPathComponent()
        let protectedQueuePath = protectedQueueRootDirectory.standardizedFileURL.path
        let protectedStagingPath = ModStoreCache.shared.protectedStagingDirectory.standardizedFileURL.path
        let grandParentPath = grandParent.standardizedFileURL.path
        guard grandParent.lastPathComponent == "AovModImports"
            || grandParent.lastPathComponent == queueFolderName
            || grandParent.lastPathComponent == pickedInboxFolderName
            || grandParent.lastPathComponent == "TotoroxModStoreStaging"
            || grandParentPath == protectedQueuePath
            || grandParentPath == protectedStagingPath else { return }
        try? FileManager.default.removeItem(at: parentDir)
    }

    nonisolated static func detectArchiveFormat(at url: URL) -> AovMergeOutputFormat? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let magic = try? handle.read(upToCount: 8), magic.count >= 4 else { return nil }
        if magic.count >= TotoConstants.magic.count && magic.prefix(TotoConstants.magic.count) == TotoConstants.magic {
            return .toto
        }
        let m4 = magic.prefix(4)
        if m4 == Data([0x50, 0x4B, 0x03, 0x04]) || m4 == Data([0x50, 0x4B, 0x05, 0x06]) {
            return .zip
        }
        return nil
    }

    nonisolated static func copyPickedFile(
        from url: URL,
        to localCopy: URL,
        fileManager: FileManager,
        byteProgressHandler: FileIOByteProgressHandler? = nil
    ) -> Bool {
        try? fileManager.removeItem(at: localCopy)
        if (try? FileIOEngine.shared.copySingleFile(
            from: url,
            to: localCopy,
            syncAfterWrite: false,
            byteProgressHandler: byteProgressHandler
        )) != nil {
            return true
        }
        try? fileManager.removeItem(at: localCopy)
        if (try? fileManager.copyItem(at: url, to: localCopy)) != nil {
            return true
        }
        // Với tệp nằm trên iCloud Drive mới lưu, kích hoạt tải về cục bộ trước khi đọc qua NSFileCoordinator.
        if fileManager.isUbiquitousItem(at: url) {
            try? fileManager.startDownloadingUbiquitousItem(at: url)
        }
        var coordError: NSError?
        var didCopy = false
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordError) { readableURL in
            try? fileManager.removeItem(at: localCopy)
            do {
                try FileIOEngine.shared.copySingleFile(
                    from: readableURL,
                    to: localCopy,
                    syncAfterWrite: false,
                    byteProgressHandler: byteProgressHandler
                )
                didCopy = true
            } catch {
                try? fileManager.removeItem(at: localCopy)
                didCopy = (try? fileManager.copyItem(at: readableURL, to: localCopy)) != nil
            }
        }
        return didCopy
    }

    private struct ScopedPickedURL: Sendable {
        let url: URL
        let hasAccess: Bool
    }

    func removeMod(_ mod: AovModSummary) {
        selectedMods.removeAll { $0.id == mod.id }
        modContentHashes.removeValue(forKey: mod.url)
        protectedModURLs.remove(mod.url)
        inputPasswordsByURL.removeValue(forKey: mod.url)
        Self.cleanupStagedDirectoryIfNeeded(for: mod.url)
        mergeResult = nil
        mergeResultIsProtected = false
        if let first = selectedMods.first {
            outputFormat = first.sourceFormat
        } else {
            outputFormat = .toto
            outputPasswordText = ""
        }
        savePersistedQueue()
    }

    func clearAllMods() {
        let removed = selectedMods
        selectedMods.removeAll()
        modContentHashes.removeAll()
        protectedModURLs.removeAll()
        inputPasswordsByURL.removeAll()
        outputPasswordText = ""
        outputFormat = .toto
        mergeResult = nil
        mergeResultIsProtected = false
        for mod in removed {
            Self.cleanupStagedDirectoryIfNeeded(for: mod.url)
        }
        savePersistedQueue()
        pruneOrphanedQueueFiles()
    }

    /// Gộp chuyển tiếp: đưa một file đã gộp (từ kết quả vừa xong hoặc từ lịch sử gộp)
    /// lên lại hàng đợi gộp để tiếp tục gộp thêm các đợt mod kế tiếp (tránh ném quá nhiều file một lúc).
    /// Luôn bảo toàn cờ `isProtected` để file chống leak không bị thoát khỏi kho kín.
    func requeueMergedFileForChainedMerge(
        at targetURL: URL,
        isProtected: Bool,
        replaceExistingQueue: Bool,
        language: AppLanguage = AppLanguage.current
    ) {
        guard !isMerging else { return }
        guard FileManager.default.fileExists(atPath: targetURL.path) else {
            loadPersistedHistory()
            return
        }
        if replaceExistingQueue {
            clearAllMods()
        } else {
            mergeResult = nil
            mergeResultIsProtected = false
        }
        let protectedSet: Set<URL> = isProtected ? [targetURL] : []
        importModURLs(
            [targetURL],
            protectedInputURLs: protectedSet,
            deleteSourceAfterCopy: false,
            language: language
        )
    }

    func importModURLs(
        _ urls: [URL],
        protectedInputURLs: Set<URL> = [],
        deleteSourceAfterCopy: Bool = false,
        language: AppLanguage = AppLanguage.current
    ) {
        guard !urls.isEmpty else { return }
        let activeLanguage = language
        let protectedPathSet = Set(protectedInputURLs.map { $0.standardizedFileURL.path })
        let scopedEntries: [ScopedPickedURL] = urls.map { url in
            ScopedPickedURL(url: url, hasAccess: url.startAccessingSecurityScopedResource())
        }
        activeImportCount += 1
        isImportingMods = true
        importProgressText = "1/\(scopedEntries.count) · \(scopedEntries[0].url.lastPathComponent)"

        Task.detached(priority: .userInitiated) {
            struct PickedItem: Sendable {
                let summary: AovModSummary
                let sha256: String?
                let isProtected: Bool
            }

            var newlyInspected: [PickedItem] = []
            var rejectedDetails: [String] = []
            let totalPicked = max(scopedEntries.count, 1)
            let queueRoot = MergeWorkspaceStore.queueRootDirectory
            let protectedQueueRoot = MergeWorkspaceStore.protectedQueueRootDirectory

            for (entryIndex, entry) in scopedEntries.enumerated() {
                let url = entry.url
                let hasSecurity = entry.hasAccess
                let shouldDeleteSource = deleteSourceAfterCopy || Self.isPickedInboxURL(url)
                defer {
                    if hasSecurity { url.stopAccessingSecurityScopedResource() }
                    if shouldDeleteSource {
                        try? FileManager.default.removeItem(at: url)
                        Self.cleanupStagedDirectoryIfNeeded(for: url)
                    }
                }
                let srcIsProtected = protectedPathSet.contains(url.standardizedFileURL.path)
                    || ModStoreCache.shared.isProtectedFile(at: url)

                await MainActor.run {
                    self.importProgressText = "\(entryIndex + 1)/\(totalPicked) · \(url.lastPathComponent)"
                }

                let pickedExt = url.pathExtension.lowercased()
                let is3105Magic: Bool = {
                    guard let h = try? FileHandle(forReadingFrom: url) else { return false }
                    defer { try? h.close() }
                    let head = (try? h.read(upToCount: 10)) ?? Data()
                    return head.starts(with: Data("3105PATCH\0".utf8))
                }()
                if pickedExt == "3105" || is3105Magic {
                    rejectedDetails.append("• \(activeLanguage.text("error.unsupported_3105"))")
                    continue
                }
                if pickedExt != "zip" && pickedExt != "toto" {
                    rejectedDetails.append("• \(activeLanguage.text("merge.error.only_zip_entry", url.lastPathComponent))")
                    continue
                }

                let fm = FileManager.default
                let targetQueueRoot = srcIsProtected ? protectedQueueRoot : queueRoot
                let importDir = targetQueueRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
                try? fm.createDirectory(at: importDir, withIntermediateDirectories: true)
                if srcIsProtected {
                    ModStoreCache.shared.excludeProtectedVaultFromBackup()
                }
                let localCopy = importDir.appendingPathComponent(url.lastPathComponent)
                try? fm.removeItem(at: localCopy)

                let copyOK: Bool
                if shouldDeleteSource, (try? fm.moveItem(at: url, to: localCopy)) != nil {
                    // O(1) instant move from app-internal staging avoids duplicating 30+ MB files.
                    copyOK = true
                } else {
                    copyOK = Self.copyPickedFile(from: url, to: localCopy, fileManager: fm) { copied, totalBytes, _ in
                        let copiedStr = ByteCountFormatter.string(fromByteCount: copied, countStyle: .file)
                        let totalStr = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
                        Task { @MainActor in
                            self.importProgressText = "\(entryIndex + 1)/\(totalPicked) · \(copiedStr) / \(totalStr)"
                        }
                    }
                }
                if copyOK {
                    guard let detectedFmt = Self.detectArchiveFormat(at: localCopy) else {
                        rejectedDetails.append("• \(activeLanguage.text("merge.error.not_valid_zip_entry", url.lastPathComponent))")
                        try? fm.removeItem(at: importDir)
                        continue
                    }
                    var activeStageDir = importDir
                    do {
                        var resolvedURL: URL
                        if detectedFmt == .zip {
                            resolvedURL = try AovModMergerEngine.unwrapNestedModArchiveIfNeeded(
                                at: localCopy,
                                into: importDir
                            )
                            if resolvedURL != localCopy {
                                try? fm.removeItem(at: localCopy)
                            }
                        } else {
                            resolvedURL = localCopy
                        }
                        let finalProtected = srcIsProtected || ModStoreCache.shared.isProtectedFile(at: resolvedURL)
                        if finalProtected && !ModStoreCache.shared.isProtectedURL(resolvedURL) {
                            // Nếu file bên trong gói trùng SHA-256 chống leak, lập tức chuyển vào kho kín và xóa bản ngoài Caches.
                            let vaultDir = protectedQueueRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
                            try fm.createDirectory(at: vaultDir, withIntermediateDirectories: true)
                            ModStoreCache.shared.excludeProtectedVaultFromBackup()
                            let vaultDest = vaultDir.appendingPathComponent(resolvedURL.lastPathComponent, isDirectory: false)
                            try? fm.removeItem(at: vaultDest)
                            try fm.moveItem(at: resolvedURL, to: vaultDest)
                            try? fm.removeItem(at: importDir)
                            activeStageDir = vaultDir
                            resolvedURL = vaultDest
                        }
                        if finalProtected {
                            ModStoreCache.shared.registerProtectedFile(at: resolvedURL)
                        }
                        let summary = try AovModMergerEngine.shared.inspectModArchive(at: resolvedURL)
                        let hash = Self.sha256Hex(forFileAt: resolvedURL)
                        newlyInspected.append(PickedItem(summary: summary, sha256: hash, isProtected: finalProtected))
                    } catch {
                        rejectedDetails.append("• \(error.localizedDescription)")
                        try? fm.removeItem(at: activeStageDir)
                        if activeStageDir != importDir {
                            try? fm.removeItem(at: importDir)
                        }
                    }
                } else {
                    rejectedDetails.append("• \(activeLanguage.text("merge.error.open_source_mod", url.lastPathComponent))")
                    try? fm.removeItem(at: importDir)
                }
            }

            let finalInspected = newlyInspected
            let finalRejected = rejectedDetails

            await MainActor.run {
                self.activeImportCount = max(0, self.activeImportCount - 1)
                if self.activeImportCount == 0 {
                    self.isImportingMods = false
                    self.importProgressText = ""
                }
                var addedHashes = Set(self.modContentHashes.values)
                var expectedBatchFormat: AovMergeOutputFormat? = self.selectedMods.first?.sourceFormat
                var feedbackDetails = finalRejected
                for item in finalInspected {
                    if let expected = expectedBatchFormat, item.summary.sourceFormat != expected {
                        Self.cleanupStagedDirectoryIfNeeded(for: item.summary.url)
                        feedbackDetails.append("• \(item.summary.fileName): \(activeLanguage.text("merge.error.mixed_formats"))")
                        continue
                    }
                    let isDuplicate: Bool
                    if let h = item.sha256 {
                        isDuplicate = addedHashes.contains(h)
                    } else {
                        isDuplicate = self.selectedMods.contains(where: {
                            $0.fileName == item.summary.fileName && $0.fileSize == item.summary.fileSize
                        })
                    }

                    if isDuplicate {
                        // Nếu mục trùng đến từ nguồn chống leak (VD gộp chuyển tiếp file kho kín),
                        // nâng cấp bảo vệ cho mục đang giữ trong hàng đợi để không bao giờ rò rỉ.
                        if item.isProtected {
                            if let h = item.sha256 {
                                for existing in self.selectedMods where self.modContentHashes[existing.url] == h {
                                    self.protectedModURLs.insert(existing.url)
                                }
                            } else {
                                for existing in self.selectedMods where existing.fileName == item.summary.fileName && existing.fileSize == item.summary.fileSize {
                                    self.protectedModURLs.insert(existing.url)
                                }
                            }
                        }
                        Self.cleanupStagedDirectoryIfNeeded(for: item.summary.url)
                        feedbackDetails.append("• \(activeLanguage.text("merge.error.duplicate_mod", item.summary.fileName))")
                    } else {
                        if expectedBatchFormat == nil {
                            expectedBatchFormat = item.summary.sourceFormat
                        }
                        self.selectedMods.append(item.summary)
                        if item.isProtected {
                            self.protectedModURLs.insert(item.summary.url)
                        }
                        if let h = item.sha256 {
                            self.modContentHashes[item.summary.url] = h
                            addedHashes.insert(h)
                        }
                    }
                }
                if let firstFmt = self.selectedMods.first?.sourceFormat {
                    self.outputFormat = firstFmt
                }
                self.savePersistedQueue()
                if !feedbackDetails.isEmpty {
                    let msg = activeLanguage.text(
                        "merge.alert.invalid_mods_skipped",
                        feedbackDetails.count,
                        feedbackDetails.joined(separator: "\n")
                    )
                    self.errorPresentation = AppErrorPresentation.message(
                        msg,
                        action: "import_merge_mods",
                        endpoint: "local/import"
                    )
                }
            }
        }
    }

    func executeSmartMerge(language: AppLanguage, mergeAccent: Color) {
        let urls = selectedMods.map(\.url)
        guard urls.count >= 2 else { return }
        let selectedFormat = selectedMods.first?.sourceFormat ?? outputFormat
        let capturedPasswords = inputPasswordsByURL
        let trimmedOutPwd = outputPasswordText.trimmingCharacters(in: .whitespacesAndNewlines)
        let outPwd = (selectedFormat == .toto && !trimmedOutPwd.isEmpty) ? trimmedOutPwd : nil
        let capturedSterilizeMode = sterilizeMode
        let batchHasProtectedInput = selectedMods.contains {
            protectedModURLs.contains($0.url) || ModStoreCache.shared.isProtectedURL($0.url)
        }

        let activeLanguage = language
        loadPersistedHistory()
        isMerging = true
        mergeResult = nil
        mergeResultIsProtected = false
        progressStatus = activeLanguage.text("merge.progress.initializing")
        progressDetail = ""
        progressValue = nil

        Task {
            do {
                let verifiedGateID = try await CatalogLinkGateManager.shared.requireVerifiedGate(
                    action: .mergePlan,
                    featureTitle: activeLanguage.text("catalog.aov.hero.merge"),
                    accentColor: mergeAccent
                )
                let rawRes = try await AovModMergerEngine.shared.mergeModArchives(
                    inputURLs: urls,
                    outputFormat: selectedFormat,
                    totoAuthor: "Totorox",
                    inputPasswordsByURL: capturedPasswords,
                    outputPassword: outPwd,
                    gateID: verifiedGateID,
                    outputDirectory: batchHasProtectedInput ? ModStoreCache.shared.protectedMergedDirectory : nil,
                    scratchRootDirectory: batchHasProtectedInput ? ModStoreCache.shared.protectedWorkDirectory : nil,
                    strictSanitize: capturedSterilizeMode,
                    detailedProgress: { update in
                        Task { @MainActor in
                            self.progressStatus = update.stage
                            self.progressDetail = update.detail
                            self.progressValue = update.fraction
                        }
                    }
                )
                let finalResult: AovMergeResult
                if batchHasProtectedInput {
                    let protectedURL: URL
                    if ModStoreCache.shared.isProtectedURL(rawRes.outputZipURL) {
                        ModStoreCache.shared.registerProtectedFile(at: rawRes.outputZipURL)
                        protectedURL = rawRes.outputZipURL
                    } else {
                        protectedURL = try ModStoreCache.shared.moveMergedFileToProtectedVault(from: rawRes.outputZipURL)
                    }
                    finalResult = AovMergeResult(
                        outputZipURL: protectedURL,
                        outputFileSize: rawRes.outputFileSize,
                        resourceVersion: rawRes.resourceVersion,
                        mergedMods: rawRes.mergedMods,
                        totalFilesWritten: rawRes.totalFilesWritten,
                        smartMergedConflicts: rawRes.smartMergedConflicts,
                        logs: rawRes.logs
                    )
                } else {
                    finalResult = rawRes
                }
                await MainActor.run {
                    self.isMerging = false
                    self.mergeResult = finalResult
                    self.mergeResultIsProtected = batchHasProtectedInput
                    TotoroxHaptics.success()
                    let modNames = finalResult.mergedMods.map {
                        URL(fileURLWithPath: $0.fileName).deletingPathExtension().lastPathComponent
                    }
                    let sourceSummary: String
                    if modNames.count <= 2 {
                        sourceSummary = modNames.joined(separator: " + ")
                    } else {
                        let firstTwo = modNames.prefix(2).joined(separator: ", ")
                        sourceSummary = activeLanguage.text("merge.history.sources_more", firstTwo, modNames.count - 2)
                    }
                    let sizeStr = ByteCountFormatter.string(fromByteCount: finalResult.outputFileSize, countStyle: .file)
                    let item = MergeHistoryItem(
                        id: UUID(),
                        sourceSummary: sourceSummary,
                        targetName: finalResult.outputZipURL.lastPathComponent,
                        targetPath: finalResult.outputZipURL.path,
                        resourceVersion: finalResult.resourceVersion,
                        totalFilesWritten: finalResult.totalFilesWritten,
                        smartMergedConflicts: finalResult.smartMergedConflicts,
                        fileSizeText: sizeStr,
                        timestamp: Date(),
                        isProtected: batchHasProtectedInput
                    )
                    self.mergeHistory.insert(item, at: 0)
                    if self.mergeHistory.count > Self.maximumRetainedMerges {
                        let activeResultPath = finalResult.outputZipURL.standardizedFileURL.path
                        let overflow = self.mergeHistory.suffix(from: Self.maximumRetainedMerges)
                        for old in overflow {
                            let oldPath = URL(fileURLWithPath: old.targetPath).standardizedFileURL.path
                            if oldPath != activeResultPath {
                                try? FileManager.default.removeItem(atPath: old.targetPath)
                            }
                        }
                        self.mergeHistory.removeLast(self.mergeHistory.count - Self.maximumRetainedMerges)
                    }
                    self.savePersistedHistory()
                    self.pruneOrphanedMergedFiles()
                }
            } catch {
                await MainActor.run {
                    self.isMerging = false
                    self.errorPresentation = AppErrorPresentation.from(
                        error,
                        action: "merge_files",
                        endpoint: "/api/v1/merge-plan/jobs",
                        context: [
                            "mod_count": "\(urls.count)",
                            "mod_names": self.selectedMods.map(\.fileName).prefix(8).joined(separator: ", ")
                        ]
                    )
                }
            }
        }
    }

    func loadPersistedQueue() {
        let fm = FileManager.default
        guard let data = UserDefaults.standard.data(forKey: Self.queueStorageKey),
              let decoded = try? JSONDecoder().decode([PersistedMergeQueueEntry].self, from: data) else {
            pruneOrphanedQueueFiles()
            return
        }
        var restoredMods: [AovModSummary] = []
        var restoredHashes: [URL: String] = [:]
        var restoredProtected: Set<URL> = []
        var didMigrateAny = false
        for entry in decoded {
            guard fm.fileExists(atPath: entry.filePath) else { continue }
            var url = URL(fileURLWithPath: entry.filePath)
            let isEntryProtected = entry.isProtected
                || ModStoreCache.shared.isProtectedURL(url)
                || ModStoreCache.shared.isProtectedFile(at: url)
            if isEntryProtected && !ModStoreCache.shared.isProtectedURL(url) {
                // Tự động di trú tệp chống leak cũ đang nằm lộ ở `Caches/TotoroxMergeQueue` vào kho kín.
                let oldURL = url
                let vaultDir = Self.protectedQueueRootDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                let vaultDest = vaultDir.appendingPathComponent(oldURL.lastPathComponent, isDirectory: false)
                do {
                    try fm.createDirectory(at: vaultDir, withIntermediateDirectories: true)
                    ModStoreCache.shared.excludeProtectedVaultFromBackup()
                    try? fm.removeItem(at: vaultDest)
                    try fm.moveItem(at: oldURL, to: vaultDest)
                    Self.cleanupStagedDirectoryIfNeeded(for: oldURL)
                    url = vaultDest
                    didMigrateAny = true
                } catch {
                    try? fm.removeItem(at: vaultDir)
                }
            }
            let fmt = AovMergeOutputFormat(rawValue: entry.sourceFormatRaw) ?? .zip
            let summary = AovModSummary(
                id: entry.id,
                url: url,
                fileName: entry.fileName,
                fileSize: entry.fileSize,
                heroID: entry.heroID,
                skinID: entry.skinID,
                resourceVersion: entry.resourceVersion,
                heroIDs: entry.heroIDs,
                skinIDs: entry.skinIDs,
                sourceFormat: fmt,
                isEncryptedPackage: entry.isEncryptedPackage,
                requiresPassword: entry.requiresPassword
            )
            restoredMods.append(summary)
            if let h = entry.sha256 {
                restoredHashes[url] = h
            }
            if isEntryProtected {
                restoredProtected.insert(url)
            }
        }
        selectedMods = restoredMods
        modContentHashes = restoredHashes
        protectedModURLs = restoredProtected
        outputFormat = restoredMods.first?.sourceFormat ?? .zip
        if didMigrateAny || restoredMods.count != decoded.count {
            savePersistedQueue()
        }
        pruneOrphanedQueueFiles()
    }

    private func savePersistedQueue() {
        let entries = selectedMods.map { mod in
            PersistedMergeQueueEntry(
                id: mod.id,
                filePath: mod.url.path,
                fileName: mod.fileName,
                fileSize: mod.fileSize,
                heroID: mod.heroID,
                skinID: mod.skinID,
                heroIDs: mod.heroIDs,
                skinIDs: mod.skinIDs,
                resourceVersion: mod.resourceVersion,
                sourceFormatRaw: mod.sourceFormat.rawValue,
                isEncryptedPackage: mod.isEncryptedPackage,
                requiresPassword: mod.requiresPassword,
                sha256: modContentHashes[mod.url],
                isProtected: protectedModURLs.contains(mod.url) || ModStoreCache.shared.isProtectedURL(mod.url)
            )
        }
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: Self.queueStorageKey)
        }
    }

    private func pruneOrphanedQueueFiles() {
        let fm = FileManager.default
        let roots = [Self.queueRootDirectory, Self.protectedQueueRootDirectory]
        let retainedDirs = Set(selectedMods.map { $0.url.deletingLastPathComponent().standardizedFileURL.path })
        for root in roots {
            guard let subdirs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { continue }
            for dir in subdirs where !retainedDirs.contains(dir.standardizedFileURL.path) {
                try? fm.removeItem(at: dir)
            }
        }
    }

    func loadPersistedHistory() {
        let fm = FileManager.default
        if let data = UserDefaults.standard.data(forKey: Self.historyStorageKey),
           let decoded = try? JSONDecoder().decode([MergeHistoryItem].self, from: data) {
            let valid = Array(decoded.filter { fm.fileExists(atPath: $0.targetPath) }.prefix(Self.maximumRetainedMerges))
            mergeHistory = valid
            if valid != decoded {
                savePersistedHistory()
            }
        } else {
            mergeHistory.removeAll { !fm.fileExists(atPath: $0.targetPath) }
        }
        pruneOrphanedMergedFiles()
    }

    func savePersistedHistory() {
        if let data = try? JSONEncoder().encode(mergeHistory) {
            UserDefaults.standard.set(data, forKey: Self.historyStorageKey)
        }
    }

    func removeMergeHistoryItem(_ item: MergeHistoryItem) {
        let itemPath = URL(fileURLWithPath: item.targetPath).standardizedFileURL.path
        mergeHistory.removeAll { $0.id == item.id }
        if mergeResult?.outputZipURL.standardizedFileURL.path == itemPath {
            mergeResult = nil
            mergeResultIsProtected = false
        }
        let stillReferenced = mergeHistory.contains {
            URL(fileURLWithPath: $0.targetPath).standardizedFileURL.path == itemPath
        }
        if !stillReferenced {
            try? FileManager.default.removeItem(atPath: item.targetPath)
        }
        savePersistedHistory()
        pruneOrphanedMergedFiles()
    }

    func clearMergeHistory() {
        let fm = FileManager.default
        let activeResultPath = mergeResult?.outputZipURL.standardizedFileURL.path
        for item in mergeHistory {
            let itemPath = URL(fileURLWithPath: item.targetPath).standardizedFileURL.path
            if itemPath != activeResultPath {
                try? fm.removeItem(atPath: item.targetPath)
            }
        }
        mergeHistory.removeAll()
        savePersistedHistory()
        pruneOrphanedMergedFiles()
    }

    func pruneOrphanedMergedFiles() {
        guard !isMerging else { return }
        let fm = FileManager.default
        let dirs = [
            fm.temporaryDirectory.appendingPathComponent("TotoroxMergedMods", isDirectory: true),
            ModStoreCache.shared.protectedMergedDirectory
        ]
        var retained = Set(mergeHistory.map { URL(fileURLWithPath: $0.targetPath).standardizedFileURL.path })
        if let current = mergeResult?.outputZipURL {
            retained.insert(current.standardizedFileURL.path)
        }
        for dir in dirs {
            guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
            for entry in entries where !retained.contains(entry.standardizedFileURL.path) {
                try? fm.removeItem(at: entry)
            }
        }
    }

    func resetForLogout() {
        inputPasswordsByURL.removeAll()
        outputPasswordText = ""
        selectedMods.removeAll()
        modContentHashes.removeAll()
        protectedModURLs.removeAll()
        mergeResult = nil
        mergeResultIsProtected = false
        errorPresentation = nil
        mergeHistory.removeAll()
        importProgressText = ""
        progressStatus = ""
        progressDetail = ""
        progressValue = nil
        UserDefaults.standard.removeObject(forKey: Self.queueStorageKey)
        UserDefaults.standard.removeObject(forKey: Self.historyStorageKey)
        pruneOrphanedQueueFiles()
        pruneOrphanedMergedFiles()
    }
}

struct MergeFileView: View {
    var isEmbedded: Bool = false
    @Environment(\.appLanguage) private var language
    @ObservedObject private var navCoordinator = AppNavigationCoordinator.shared
    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var store = MergeWorkspaceStore.shared

    private var isDarkMode: Bool { themeManager.mode == .dark }
    private var mergePalette: CatalogScreenPalette { .blazingGold }
    private var mergeAccent: Color {
        mergePalette.accent(isDark: isDarkMode)
    }
    private var cardTextPrimary: Color {
        mergePalette.cardTextPrimary(isDark: isDarkMode)
    }
    private var cardTextSecondary: Color {
        mergePalette.cardTextSecondary(isDark: isDarkMode)
    }
    private var cardInnerSurface: Color {
        mergePalette.cardInnerSurface(isDark: isDarkMode)
    }
    @State private var showOutputPassword: Bool = false
    @State private var activeSheet: ActiveMergeSheet? = nil
    @State private var showLogsDetail: Bool = false

    var body: some View {
        GeometryReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 16) {
                    headerBannerCard
                    FeatureActiveStatusBanner(featureKey: "merge_plan")
                    modSelectionListCard
                    mergeActionCard

                    if let result = store.mergeResult {
                        mergeResultCard(result)
                    }

                    if !store.mergeHistory.isEmpty {
                        mergeHistorySection
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, isEmbedded ? 6 : 12)
                .padding(.bottom, 32)
                .frame(width: proxy.size.width > 0 ? proxy.size.width : nil)
            }
            .scrollDismissesKeyboard(.interactively)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(isEmbedded ? Color.clear : TotoroxTheme.pageBackground)
        .onAppear {
            store.loadPersistedHistory()
            consumePendingMergeModsIfNeeded()
        }
        .onChange(of: navCoordinator.pendingMergeModURLs) { _ in
            consumePendingMergeModsIfNeeded()
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .multiZipPicker:
                MultiZipDocumentPicker { urls in
                    store.importModURLs(urls, language: language)
                }
                .preferredColorScheme(themeManager.mode.colorScheme)
                .totoroxSheetChrome()
            case .share(let url):
                ActivityViewControllerWrapper(activityItems: [url])
                    .preferredColorScheme(themeManager.mode.colorScheme)
            }
        }
        .totoroxErrorPopup(error: $store.errorPresentation)
    }

    // MARK: - Card 1: Header Banner

    private var headerBannerCard: some View {
        VibrantHeroHeaderCard(
            title: language.text("catalog.aov.hero.merge"),
            iconName: "square.stack.3d.up.fill",
            palette: .blazingGold
        ) {
            HStack(spacing: 4.5) {
                Image(systemName: "crown.fill")
                    .font(.system(size: 10, weight: .bold))
                Text("VannHoc")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .lineLimit(1)
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.white.opacity(0.22), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.32), lineWidth: 0.8))
            .fixedSize()
        }
    }

    // MARK: - Card 2: Danh sách gói Mod (.zip)

    private var modSelectionListCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(mergeAccent.opacity(0.16))
                        .frame(width: 28, height: 28)
                    Image(systemName: "doc.zipper")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(mergeAccent)
                }

                Text(language.text("merge.list.title"))
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(cardTextPrimary)

                Spacer()

                Text(language.text("merge.list.file_count", store.selectedMods.count))
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(store.selectedMods.isEmpty ? cardTextSecondary : .white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background {
                        if store.selectedMods.isEmpty {
                            cardInnerSurface
                        } else {
                            mergePalette.primaryButtonGradient
                        }
                    }
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                store.selectedMods.isEmpty
                                    ? mergePalette.glassCardBorder(isDark: isDarkMode)
                                    : Color.clear,
                                lineWidth: 0.8
                            )
                    )
            }

            if store.selectedMods.isEmpty {
                Button {
                    TotoroxHaptics.lightTap()
                    activeSheet = .multiZipPicker
                } label: {
                    VStack(spacing: 10) {
                        if store.isImportingMods {
                            ProgressView()
                                .tint(mergeAccent)
                                .scaleEffect(0.95)
                            Text(store.importProgressText.isEmpty ? language.text("merge.button.importing") : store.importProgressText)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(cardTextPrimary)
                                .lineLimit(2)
                                .truncationMode(.middle)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            ZStack {
                                Circle()
                                    .fill(mergeAccent.opacity(0.14))
                                    .frame(width: 50, height: 50)
                                Image(systemName: "plus.circle.fill")
                                    .font(.system(size: 24))
                                    .foregroundStyle(mergeAccent)
                            }

                            Text(language.text("merge.button.add_first"))
                                .font(.system(size: 14.5, weight: .bold))
                                .foregroundStyle(cardTextPrimary)

                            Text(language.text("merge.list.empty_hint"))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(cardTextSecondary)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 22)
                    .background(cardInnerSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(mergeAccent.opacity(0.50), style: StrokeStyle(lineWidth: 1.4, dash: [6]))
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(TotoroxPressScaleStyle(scale: 0.985))
                .disabled(store.isMerging || store.isImportingMods)
            } else {
                VStack(spacing: 8) {
                    ForEach(Array(store.selectedMods.enumerated()), id: \.element.id) { index, mod in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 10) {
                                Text("\(index + 1)")
                                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.white)
                                    .frame(width: 24, height: 24)
                                    .background(mergePalette.primaryButtonGradient)
                                    .clipShape(Circle())

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(mod.fileName)
                                        .font(.system(size: 13.5, weight: .bold))
                                        .foregroundStyle(cardTextPrimary)
                                        .lineLimit(2)
                                        .truncationMode(.middle)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .frame(maxWidth: .infinity, alignment: .leading)

                                    HStack(spacing: 5) {
                                        Text(mod.heroBadgeText)
                                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(mergeAccent)
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.82)

                                        if let ver = mod.resourceVersion {
                                            Text("• v\(ver)")
                                                .font(.system(size: 11, design: .monospaced))
                                                .foregroundStyle(cardTextSecondary)
                                                .lineLimit(1)
                                                .fixedSize(horizontal: true, vertical: false)
                                        }

                                        Text("• \(ByteCountFormatter.string(fromByteCount: mod.fileSize, countStyle: .file))")
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(cardTextSecondary)
                                            .lineLimit(1)
                                            .fixedSize(horizontal: true, vertical: false)
                                    }

                                    let isProtectedItem = store.protectedModURLs.contains(mod.url)
                                        || ModStoreCache.shared.isProtectedURL(mod.url)
                                    if mod.requiresPassword || isProtectedItem {
                                        HStack(spacing: 6) {
                                            if isProtectedItem {
                                                HStack(spacing: 3) {
                                                    Image(systemName: "shield.lefthalf.filled")
                                                        .font(.system(size: 9, weight: .bold))
                                                    Text(language.text("merge.badge.protected"))
                                                        .font(.system(size: 9.5, weight: .bold))
                                                }
                                                .foregroundStyle(Color.orange)
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 2.5)
                                                .background(Color.orange.opacity(0.14), in: Capsule())
                                                .fixedSize()
                                            }

                                            if mod.requiresPassword {
                                                Image(systemName: "lock.fill")
                                                    .font(.system(size: 10.5, weight: .bold))
                                                    .foregroundStyle(Color.orange)
                                            }
                                        }
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)

                                Button {
                                    TotoroxHaptics.lightTap()
                                    store.removeMod(mod)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 18))
                                        .foregroundStyle(cardTextSecondary.opacity(0.65))
                                        .frame(width: 36, height: 36)
                                }
                                .buttonStyle(TotoroxPressScaleStyle())
                                .disabled(store.isMerging || store.isImportingMods)
                            }

                            if mod.requiresPassword {
                                SecureField(
                                    "",
                                    text: Binding(
                                        get: { store.inputPasswordsByURL[mod.url] ?? "" },
                                        set: { store.inputPasswordsByURL[mod.url] = $0 }
                                    ),
                                    prompt: Text(language.text("converter.placeholder.source_password_toto"))
                                        .foregroundColor(cardTextSecondary)
                                )
                                .font(.system(size: 12.5))
                                .foregroundStyle(cardTextPrimary)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled(true)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(TotoroxTheme.searchBackground)
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .stroke(
                                            (store.inputPasswordsByURL[mod.url] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                                ? Color.orange.opacity(0.65)
                                                : Color.clear,
                                            lineWidth: 1
                                        )
                                )
                            }
                        }
                        .padding(10)
                        .background(cardInnerSurface)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(mergePalette.glassCardBorder(isDark: isDarkMode).opacity(0.85), lineWidth: 0.7)
                        )
                    }
                }

                HStack(spacing: 10) {
                    Button {
                        TotoroxHaptics.lightTap()
                        activeSheet = .multiZipPicker
                    } label: {
                        HStack(spacing: 6) {
                            if store.isImportingMods {
                                ProgressView()
                                    .tint(.white)
                                    .scaleEffect(0.85)
                                Text(store.importProgressText.isEmpty ? language.text("merge.button.importing") : store.importProgressText)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            } else {
                                Image(systemName: "plus.circle.fill")
                                Text(language.text("merge.button.add_more"))
                            }
                        }
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(mergePalette.primaryButtonGradient)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.8)
                        )
                        .shadow(color: mergeAccent.opacity(0.18), radius: 8, y: 4)
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                    .disabled(store.isMerging || store.isImportingMods)

                    Button {
                        TotoroxHaptics.lightTap()
                        store.clearAllMods()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "trash")
                            Text(language.text("merge.button.clear_all"))
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.red.opacity(0.9))
                        .padding(.horizontal, 14)
                        .frame(height: 44)
                        .background(Color.red.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.red.opacity(0.25), lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                    .disabled(store.isMerging || store.isImportingMods)
                }
            }
        }
        .padding(16)
        .glassCardSurface(palette: .blazingGold, isDark: isDarkMode, cornerRadius: 20)
    }

    // MARK: - Card 3: Nút Gộp & Tiến trình

    private var mergeActionCard: some View {
        let lockedFormat = store.selectedMods.first?.sourceFormat
        let effectiveFormat: AovMergeOutputFormat = lockedFormat ?? store.outputFormat
        return VStack(spacing: 12) {
            HStack(spacing: 8) {
                Text(language.text("merge.output_format.title"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(cardTextSecondary)

                Spacer(minLength: 4)

                if let lockedFormat {
                    HStack(spacing: 5) {
                        Image(systemName: lockedFormat == .toto ? "lock.shield.fill" : "doc.zipper")
                            .font(.system(size: 11, weight: .bold))
                        Text(lockedFormat.badgeTitle)
                            .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                        Text("(\(language.text("merge.output_format.locked_by_input")))")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(mergePalette.primaryButtonGradient)
                    .clipShape(Capsule())
                } else {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 10.5, weight: .bold))
                        Text(language.text("merge.output_format.locked_by_input"))
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(mergeAccent)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(mergeAccent.opacity(0.12))
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(mergeAccent.opacity(0.28), lineWidth: 0.8)
                    )
                }
            }

            if effectiveFormat == .toto {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(language.text("converter.label.output_password"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(cardTextSecondary)
                        Spacer()
                        Text("\(language.text("converter.label.toto_author")): Totorox")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(mergeAccent)
                    }

                    HStack(spacing: 8) {
                        Image(systemName: store.outputPasswordText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "lock.open.fill" : "lock.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(cardTextSecondary)

                        Group {
                            if showOutputPassword {
                                TextField(
                                    "",
                                    text: $store.outputPasswordText,
                                    prompt: Text(language.text("converter.placeholder.output_password_toto"))
                                        .foregroundColor(cardTextSecondary)
                                )
                            } else {
                                SecureField(
                                    "",
                                    text: $store.outputPasswordText,
                                    prompt: Text(language.text("converter.placeholder.output_password_toto"))
                                        .foregroundColor(cardTextSecondary)
                                )
                            }
                        }
                        .font(.system(size: 13))
                        .foregroundStyle(cardTextPrimary)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)

                        Button {
                            showOutputPassword.toggle()
                        } label: {
                            Image(systemName: showOutputPassword ? "eye.slash.fill" : "eye.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(cardTextSecondary)
                        }
                        .buttonStyle(TotoroxPressScaleStyle())
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .background(cardInnerSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(mergePalette.glassCardBorder(isDark: isDarkMode).opacity(0.85), lineWidth: 0.7)
                    )
                }
            }

            // Nút bật/tắt "Khử khuẩn" (Mặc định BẬT = chuẩn chặt hiện tại; TẮT = cho gộp file ngoài + backend tự lọc rác)
            sterilizeModeCard

            if store.isMerging {
                TotoroxProgressCard(
                    title: store.progressStatus.isEmpty ? language.text("merge.button.merging") : store.progressStatus,
                    detailText: store.progressDetail,
                    fraction: store.progressValue,
                    accentColor: mergeAccent,
                    titleColor: cardTextPrimary,
                    detailColor: cardTextSecondary,
                    backgroundColor: cardInnerSurface,
                    borderColor: mergePalette.glassCardBorder(isDark: isDarkMode)
                )
            }

            let missingSourcePasswords = store.selectedMods.contains {
                $0.requiresPassword && (store.inputPasswordsByURL[$0.url] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            let canMerge = store.selectedMods.count >= 2 && !missingSourcePasswords && !store.isMerging && !store.isImportingMods
            Button {
                store.executeSmartMerge(language: language, mergeAccent: mergeAccent)
            } label: {
                HStack(spacing: 8) {
                    if store.isMerging {
                        ProgressView()
                            .tint(.white)
                        Text(language.text("merge.button.merging"))
                            .font(.system(size: 15, weight: .bold))
                    } else {
                        Image(systemName: "wand.and.stars")
                            .font(.system(size: 15, weight: .bold))
                        Text(language.text("merge.button.start", store.selectedMods.count))
                            .font(.system(size: 15, weight: .bold))
                    }
                }
                .foregroundStyle((canMerge || store.isMerging) ? .white : cardTextSecondary)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background {
                    if canMerge || store.isMerging {
                        mergePalette.primaryButtonGradient
                    } else {
                        cardInnerSurface
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(
                            (canMerge || store.isMerging)
                                ? Color.white.opacity(0.25)
                                : mergePalette.glassCardBorder(isDark: isDarkMode),
                            lineWidth: 0.9
                        )
                )
                .shadow(color: canMerge ? mergeAccent.opacity(0.2) : Color.clear, radius: 10, y: 5)
            }
            .buttonStyle(TotoroxPressScaleStyle(scale: 0.985))
            .disabled(!canMerge)
        }
        .padding(16)
        .glassCardSurface(palette: .blazingGold, isDark: isDarkMode, cornerRadius: 20)
    }

    // MARK: - Thẻ bật/tắt Khử khuẩn (chế độ lọc mod chuẩn vs cho gộp file ngoài)

    private var sterilizeModeCard: some View {
        let isOn = store.sterilizeMode
        let toneColor: Color = isOn ? TotoroxTheme.mintAccent : Color.orange
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(toneColor.opacity(isDarkMode ? 0.22 : 0.14))
                        .frame(width: 36, height: 36)
                    Image(systemName: isOn ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(toneColor)
                }
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(language.text("merge.sterilize.title"))
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(cardTextPrimary)

                        Text(
                            isOn
                                ? language.text("merge.sterilize.badge_on")
                                : language.text("merge.sterilize.badge_off")
                        )
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(toneColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(toneColor.opacity(isDarkMode ? 0.20 : 0.13), in: Capsule())
                    }

                    Text(
                        isOn
                            ? language.text("merge.sterilize.desc_on")
                            : language.text("merge.sterilize.desc_off")
                    )
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(cardTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Toggle(
                    language.text("merge.sterilize.title"),
                    isOn: Binding(
                        get: { store.sterilizeMode },
                        set: { newValue in
                            TotoroxHaptics.lightTap()
                            withAnimation(.easeInOut(duration: 0.2)) {
                                store.sterilizeMode = newValue
                            }
                        }
                    )
                )
                .labelsHidden()
                .tint(TotoroxTheme.mintAccent)
                .disabled(store.isMerging)
            }

            if !isOn {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.orange)
                        .padding(.top, 1)
                        .accessibilityHidden(true)
                    Text(language.text("merge.sterilize.off_warning"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isDarkMode ? Color(red: 1.0, green: 0.84, blue: 0.62) : Color(red: 0.62, green: 0.31, blue: 0.04))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(isDarkMode ? 0.14 : 0.09))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.orange.opacity(isDarkMode ? 0.30 : 0.22), lineWidth: 0.7)
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(11)
        .background(cardInnerSurface)
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(
                    isOn
                        ? mergePalette.glassCardBorder(isDark: isDarkMode).opacity(0.85)
                        : Color.orange.opacity(isDarkMode ? 0.38 : 0.32),
                    lineWidth: isOn ? 0.7 : 1.0
                )
        )
    }

    // MARK: - Card 4: Kết quả Gộp File

    private func mergeResultCard(_ result: AovMergeResult) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(mergeAccent)

                VStack(alignment: .leading, spacing: 2) {
                    Text(language.text("merge.result.success"))
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(cardTextPrimary)

                    Text(result.outputZipURL.lastPathComponent)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(mergeAccent)
                }

                Spacer()

                Text(ByteCountFormatter.string(fromByteCount: result.outputFileSize, countStyle: .file))
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(cardTextSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(cardInnerSurface)
                    .clipShape(Capsule())
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                resultInfoRow(label: language.text("merge.result.mapped_path"), value: "Resources/\(result.resourceVersion)/...")
                resultInfoRow(label: language.text("merge.result.total_files"), value: language.text("merge.list.file_count", result.totalFilesWritten))
                resultInfoRow(label: language.text("merge.result.merged_conflicts"), value: language.text("merge.result.merged_conflicts_value", result.smartMergedConflicts))
            }

            if !result.logs.isEmpty {
                DisclosureGroup(
                    isExpanded: $showLogsDetail,
                    content: {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(result.logs.enumerated()), id: \.offset) { _, line in
                                Text("• \(line)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(cardTextSecondary)
                            }
                        }
                        .padding(.top, 6)
                    },
                    label: {
                        Text(language.text("merge.result.logs_toggle", result.logs.count))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(mergeAccent)
                    }
                )
            }

            if store.mergeResultIsProtected {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "shield.lefthalf.filled")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color.orange)
                        .padding(.top, 1)
                    Text(language.text("merge.result.protected_notice"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(cardTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            VStack(spacing: 10) {
                Button {
                    AppNavigationCoordinator.shared.navigateToOverwrite(
                        patchURL: result.outputZipURL,
                        bundleID: "com.garena.game.kgvn",
                        isProtected: store.mergeResultIsProtected
                    )
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "bolt.fill")
                        Text(language.text("merge.result.send_to_overwrite"))
                    }
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(mergePalette.primaryButtonGradient)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .shadow(color: mergeAccent.opacity(0.28), radius: 8, y: 4)
                }
                .buttonStyle(TotoroxPressScaleStyle())

                Button {
                    TotoroxHaptics.lightTap()
                    store.requeueMergedFileForChainedMerge(
                        at: result.outputZipURL,
                        isProtected: store.mergeResultIsProtected,
                        replaceExistingQueue: true,
                        language: language
                    )
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.up.circle.fill")
                        Text("Gộp chuyển tiếp (Đưa lên gộp tiếp)")
                    }
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(mergeAccent)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(mergeAccent.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(mergeAccent.opacity(0.35), lineWidth: 1)
                    )
                }
                .buttonStyle(TotoroxPressScaleStyle())
                .disabled(store.isMerging || store.isImportingMods)

                if !store.mergeResultIsProtected {
                    Button {
                        activeSheet = .share(result.outputZipURL)
                    } label: {
                        let isTotoOutput = result.outputZipURL.pathExtension.lowercased() == "toto"
                        HStack(spacing: 8) {
                            Image(systemName: "square.and.arrow.up")
                            Text(
                                isTotoOutput
                                    ? (language == .vietnamese ? "Lưu / Chia sẻ tệp .toto" : "Save / Share .toto File")
                                    : language.text("merge.result.share_output")
                            )
                        }
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(mergeAccent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(cardInnerSurface)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(mergeAccent.opacity(0.35), lineWidth: 1)
                        )
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                }
            }
        }
        .padding(16)
        .glassCardSurface(palette: .blazingGold, isDark: isDarkMode, cornerRadius: 20)
    }

    private var mergeHistorySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(language.text("merge.history.title"))
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(cardTextPrimary)

                Spacer()

                Button(language.text("merge.history.clear")) {
                    store.clearMergeHistory()
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.red.opacity(0.85))
                .buttonStyle(TotoroxPressScaleStyle())
            }

            VStack(spacing: 10) {
                ForEach(store.mergeHistory) { item in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(Self.breakableFileName(item.targetName))
                                    .font(.system(size: 14, weight: .bold, design: .rounded))
                                    .foregroundStyle(cardTextPrimary)
                                    .lineLimit(2)
                                    .truncationMode(.middle)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)

                                Text(item.sourceSummary)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(cardTextSecondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            Text(item.fileSizeText)
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(mergeAccent)
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(mergeAccent.opacity(0.12))
                                .clipShape(Capsule())
                                .fixedSize()
                        }

                        HStack(spacing: 8) {
                            Button {
                                let target = URL(fileURLWithPath: item.targetPath)
                                guard FileManager.default.fileExists(atPath: target.path) else {
                                    store.loadPersistedHistory()
                                    return
                                }
                                AppNavigationCoordinator.shared.navigateToOverwrite(
                                    patchURL: target,
                                    bundleID: "com.garena.game.kgvn",
                                    isProtected: item.isProtectedOutput
                                )
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "bolt.fill")
                                        .font(.system(size: 11, weight: .bold))
                                    Text(language.text("merge.history.send_action"))
                                        .font(.system(size: 12, weight: .bold))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .background(mergePalette.primaryButtonGradient)
                                .clipShape(Capsule())
                                .fixedSize()
                            }
                            .buttonStyle(TotoroxPressScaleStyle(scale: 0.985))

                            Button {
                                TotoroxHaptics.lightTap()
                                let target = URL(fileURLWithPath: item.targetPath)
                                store.requeueMergedFileForChainedMerge(
                                    at: target,
                                    isProtected: item.isProtectedOutput,
                                    replaceExistingQueue: false,
                                    language: language
                                )
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.up.circle.fill")
                                        .font(.system(size: 12, weight: .semibold))
                                    Text(language == .vietnamese ? "Gộp tiếp" : "Chain")
                                        .font(.system(size: 12, weight: .bold))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(mergeAccent)
                                .padding(.horizontal, 10)
                                .frame(height: 32)
                                .background(mergeAccent.opacity(0.14))
                                .clipShape(Capsule())
                                .fixedSize()
                            }
                            .buttonStyle(TotoroxPressScaleStyle())
                            .disabled(store.isMerging || store.isImportingMods)
                            .accessibilityLabel("Ném lên gộp tiếp")

                            Spacer(minLength: 4)

                            if !item.isProtectedOutput {
                                Button {
                                    let target = URL(fileURLWithPath: item.targetPath)
                                    if FileManager.default.fileExists(atPath: target.path) {
                                        activeSheet = .share(target)
                                    } else {
                                        store.loadPersistedHistory()
                                    }
                                } label: {
                                    Image(systemName: "square.and.arrow.up")
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(mergeAccent)
                                        .frame(width: 32, height: 32)
                                        .background(mergeAccent.opacity(0.14))
                                        .clipShape(Circle())
                                }
                                .buttonStyle(TotoroxPressScaleStyle())
                                .accessibilityLabel(language.text("merge.history.share_action"))
                            } else {
                                Image(systemName: "shield.lefthalf.filled")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(Color.orange)
                                    .frame(width: 32, height: 32)
                                    .background(Color.orange.opacity(0.14))
                                    .clipShape(Circle())
                            }

                            Button {
                                TotoroxHaptics.lightTap()
                                store.removeMergeHistoryItem(item)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(Color.red.opacity(0.85))
                                    .frame(width: 32, height: 32)
                                    .background(Color.red.opacity(0.12))
                                    .clipShape(Circle())
                            }
                            .buttonStyle(TotoroxPressScaleStyle())
                            .accessibilityLabel(language.text("folders.action_delete"))
                        }
                    }
                    .padding(12)
                    .background(cardInnerSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        }
        .padding(16)
        .glassCardSurface(palette: .blazingGold, isDark: isDarkMode, cornerRadius: 20)
    }

    private func resultInfoRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(cardTextSecondary)
            Spacer()
            Text(value)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(cardTextPrimary)
        }
    }

    // MARK: - Logic Actions

    private func consumePendingMergeModsIfNeeded() {
        let pending = navCoordinator.pendingMergeModURLs
        guard !pending.isEmpty else { return }
        let pendingProtected = navCoordinator.pendingMergeProtectedURLs
        let deleteSource = navCoordinator.pendingMergeDeleteSourceAfterCopy
        navCoordinator.pendingMergeModURLs = []
        navCoordinator.pendingMergeProtectedURLs = []
        navCoordinator.pendingMergeDeleteSourceAfterCopy = false
        store.importModURLs(
            pending,
            protectedInputURLs: pendingProtected,
            deleteSourceAfterCopy: deleteSource,
            language: language
        )
    }

    private static func breakableFileName(_ name: String) -> String {
        name
            .replacingOccurrences(of: "_", with: "_\u{200B}")
            .replacingOccurrences(of: "-", with: "-\u{200B}")
            .replacingOccurrences(of: ".", with: ".\u{200B}")
    }
}

// MARK: - Multi-file ZIP Document Picker

private struct MultiZipDocumentPicker: UIViewControllerRepresentable {
    var onPick: ([URL]) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: TotoUTTypes.modMergePickerTypes,
            asCopy: true
        )
        picker.allowsMultipleSelection = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: ([URL]) -> Void

        init(onPick: @escaping ([URL]) -> Void) {
            self.onPick = onPick
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            let claimed = MergeWorkspaceStore.claimPickedInboxURLsSynchronously(urls)
            onPick(claimed)
        }
    }
}
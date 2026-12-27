import Foundation
import Darwin

// MARK: - Models

public struct OverwriteBackupEntry: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let relativePath: String
    public let destinationPath: String
    public let backupRelativePath: String?
    public let wasNewFile: Bool
    public let originalSize: Int64?
    public let writtenSize: Int64

    public init(
        id: UUID = UUID(),
        relativePath: String,
        destinationPath: String,
        backupRelativePath: String?,
        wasNewFile: Bool,
        originalSize: Int64?,
        writtenSize: Int64
    ) {
        self.id = id
        self.relativePath = relativePath
        self.destinationPath = destinationPath
        self.backupRelativePath = backupRelativePath
        self.wasNewFile = wasNewFile
        self.originalSize = originalSize
        self.writtenSize = writtenSize
    }

    public var fileName: String {
        (relativePath as NSString).lastPathComponent
    }
}

public struct OverwriteBackupSession: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let patchName: String
    public let bundleID: String
    public let appName: String
    public let targetSubfolder: String
    public let destinationRootPath: String
    public let createdAt: Date
    public var restoredAt: Date?
    public let entries: [OverwriteBackupEntry]
    public let totalBackupBytes: Int64

    public init(
        id: UUID = UUID(),
        patchName: String,
        bundleID: String,
        appName: String,
        targetSubfolder: String,
        destinationRootPath: String,
        createdAt: Date = Date(),
        restoredAt: Date? = nil,
        entries: [OverwriteBackupEntry],
        totalBackupBytes: Int64
    ) {
        self.id = id
        self.patchName = patchName
        self.bundleID = bundleID
        self.appName = appName
        self.targetSubfolder = targetSubfolder
        self.destinationRootPath = destinationRootPath
        self.createdAt = createdAt
        self.restoredAt = restoredAt
        self.entries = entries
        self.totalBackupBytes = totalBackupBytes
    }

    public var totalFilesCount: Int { entries.count }
    public var overwrittenCount: Int { entries.filter { !$0.wasNewFile }.count }
    public var addedCount: Int { entries.filter { $0.wasNewFile }.count }
    public var isRestored: Bool { restoredAt != nil }
}

public struct OverwriteRestoreResult: Sendable {
    public let restoredOriginalCount: Int
    public let deletedNewCount: Int
    public let failedItems: [FileIOFailureRecord]

    public var totalProcessed: Int {
        restoredOriginalCount + deletedNewCount
    }

    public var hasFailures: Bool {
        !failedItems.isEmpty
    }
}

// MARK: - Thread-safe Pre-Overwrite Recorder

public final class OverwriteSessionRecorder: @unchecked Sendable {
    public let sessionID: UUID
    public let sessionDirectory: URL
    private let filesDirectory: URL
    private let patchName: String
    private let bundleID: String
    private let appName: String
    private let targetSubfolder: String
    private let destinationRoot: URL
    private let destinationPrefix: String
    private let fileManager: FileManager
    private let lock = NSLock()

    private struct PendingRecord {
        let relativePath: String
        let destinationPath: String
        let backupRelativePath: String?
        let wasNewFile: Bool
        let originalSize: Int64?
    }

    private var recordsByPath: [String: PendingRecord] = [:]
    private var orderedPaths: [String] = []
    private var nextBackupIndex: Int = 0

    public init(
        sessionID: UUID = UUID(),
        backupsRoot: URL,
        patchName: String,
        bundleID: String,
        appName: String,
        targetSubfolder: String,
        destinationRoot: URL,
        fileManager: FileManager = .default
    ) {
        self.sessionID = sessionID
        self.sessionDirectory = backupsRoot.appendingPathComponent(sessionID.uuidString, isDirectory: true)
        self.filesDirectory = self.sessionDirectory.appendingPathComponent("files", isDirectory: true)
        self.patchName = patchName
        self.bundleID = bundleID
        self.appName = appName
        self.targetSubfolder = targetSubfolder
        let stdDest = destinationRoot.standardizedFileURL
        self.destinationRoot = stdDest
        self.destinationPrefix = stdDest.path.hasSuffix("/") ? stdDest.path : stdDest.path + "/"
        self.fileManager = fileManager
    }

    /// Gọi NGAY TRƯỚC KHI ghi tệp xuống `destinationURL`.
    /// Nếu tệp đã tồn tại (`existedBefore == true`), sao lưu bản gốc vào thư mục snapshot trước khi bị ghi đè.
    /// Nếu tệp chưa tồn tại (`existedBefore == false`), đánh dấu là tệp mới thêm để khi khôi phục sẽ tự xóa bỏ.
    public func recordBeforeWrite(destinationURL: URL, existedBefore: Bool) {
        let stdDest = destinationURL.standardizedFileURL
        let destPath = stdDest.path

        lock.lock()
        if recordsByPath[destPath] != nil {
            // Đã chụp bản gốc trước đó trong cùng phiên ghi đè này — không ghi đè mất bản gốc đầu tiên.
            lock.unlock()
            return
        }
        let assignedIndex = nextBackupIndex
        nextBackupIndex += 1
        lock.unlock()

        let relativePath: String
        if destPath.hasPrefix(destinationPrefix) {
            relativePath = String(destPath.dropFirst(destinationPrefix.count))
        } else {
            relativePath = stdDest.lastPathComponent
        }

        var backupRelativePath: String? = nil
        var originalSize: Int64? = nil
        var effectiveWasNew = !existedBefore

        if existedBefore {
            var st = stat()
            if lstat(destPath, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG {
                originalSize = Int64(st.st_size)
            } else if let attrs = try? fileManager.attributesOfItem(atPath: destPath),
                      let sz = attrs[.size] as? NSNumber {
                originalSize = sz.int64Value
            }

            // Skip backing up a huge file if available disk space is critically low (< fileSize + 128 MB),
            // so automatic pre-overwrite snapshots never exhaust the user's device storage.
            let minimumFreeHeadroom: Int64 = 128 * 1_024 * 1_024
            let freeBytes: Int64? = (try? sessionDirectory.deletingLastPathComponent()
                .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                .volumeAvailableCapacityForImportantUsage)
            if let free = freeBytes, let needed = originalSize, free < needed + minimumFreeHeadroom {
                log("overwrite-backup: skipping snapshot for \(relativePath) (low disk space: \(free)B available)")
                backupRelativePath = nil
            } else {
                let backupFileName = OverwriteBackupManager.safeBackupFileName(index: assignedIndex, relativePath: relativePath)
                let backupURL = filesDirectory.appendingPathComponent(backupFileName, isDirectory: false)
                do {
                    try fileManager.createDirectory(at: filesDirectory, withIntermediateDirectories: true)
                    do {
                        try FileIOEngine.shared.copySingleFile(from: stdDest, to: backupURL, syncAfterWrite: false)
                    } catch {
                        try fileManager.copyItem(at: stdDest, to: backupURL)
                    }
                    backupRelativePath = "files/\(backupFileName)"
                    if originalSize == nil,
                       let attrs = try? fileManager.attributesOfItem(atPath: backupURL.path),
                       let sz = attrs[.size] as? NSNumber {
                        originalSize = sz.int64Value
                    }
                } catch {
                    log("overwrite-backup: failed to snapshot \(relativePath): \(error.localizedDescription)")
                    backupRelativePath = nil
                }
            }
        } else {
            effectiveWasNew = true
        }

        let record = PendingRecord(
            relativePath: relativePath,
            destinationPath: destPath,
            backupRelativePath: backupRelativePath,
            wasNewFile: effectiveWasNew,
            originalSize: originalSize
        )

        lock.lock()
        if recordsByPath[destPath] == nil {
            recordsByPath[destPath] = record
            orderedPaths.append(destPath)
        }
        lock.unlock()
    }

    /// Hoàn tất phiên sau khi `applyMappedFiles` kết thúc: giữ những tệp ghi thành công
    /// và giữ bản sao lưu của các tệp hiện hữu ghi thất bại để không mất dữ liệu khôi phục.
    /// Chỉ dọn bản sao lưu của các tệp bị người dùng bỏ qua.
    public func finalize(
        succeededURLs: [URL],
        failedURLs: [URL] = [],
        wasCancelled: Bool = false
    ) -> OverwriteBackupSession? {
        let succeededPaths = Set(succeededURLs.map { $0.standardizedFileURL.path })
        let failedPaths = Set(failedURLs.map { $0.standardizedFileURL.path })

        lock.lock()
        let snapshotOrder = orderedPaths
        let snapshotRecords = recordsByPath
        lock.unlock()

        var finalEntries: [OverwriteBackupEntry] = []
        var totalBackupBytes: Int64 = 0

        for path in snapshotOrder {
            guard let rec = snapshotRecords[path] else { continue }
            let didSucceed = succeededPaths.contains(path)
            let retainInterruptedSnapshot = (failedPaths.contains(path) || wasCancelled) && !rec.wasNewFile && rec.backupRelativePath != nil
            if !didSucceed && !retainInterruptedSnapshot {
                if let rel = rec.backupRelativePath {
                    let unusedBackup = sessionDirectory.appendingPathComponent(rel)
                    try? fileManager.removeItem(at: unusedBackup)
                }
                continue
            }

            // Chỉ giữ các entry có thể khôi phục (tệp mới thêm hoặc tệp đè đã chụp được bản gốc)
            let writtenSize: Int64 = {
                var st = stat()
                if lstat(path, &st) == 0 {
                    return Int64(st.st_size)
                }
                if let attrs = try? fileManager.attributesOfItem(atPath: path),
                   let sz = attrs[.size] as? NSNumber {
                    return sz.int64Value
                }
                return 0
            }()

            if let rel = rec.backupRelativePath {
                let backupURL = sessionDirectory.appendingPathComponent(rel)
                if let attrs = try? fileManager.attributesOfItem(atPath: backupURL.path),
                   let sz = attrs[.size] as? NSNumber {
                    totalBackupBytes += sz.int64Value
                }
            }

            finalEntries.append(
                OverwriteBackupEntry(
                    relativePath: rec.relativePath,
                    destinationPath: rec.destinationPath,
                    backupRelativePath: rec.backupRelativePath,
                    wasNewFile: rec.wasNewFile,
                    originalSize: rec.originalSize,
                    writtenSize: writtenSize
                )
            )
        }

        guard !finalEntries.isEmpty else {
            try? fileManager.removeItem(at: sessionDirectory)
            return nil
        }

        // Loại trừ thư mục backup khỏi iCloud Backup để không chiếm dung lượng iCloud của người dùng.
        OverwriteBackupManager.excludeFromBackup(directoryURL: sessionDirectory)

        return OverwriteBackupSession(
            id: sessionID,
            patchName: patchName,
            bundleID: bundleID,
            appName: appName,
            targetSubfolder: targetSubfolder,
            destinationRootPath: destinationRoot.path,
            createdAt: Date(),
            restoredAt: nil,
            entries: finalEntries,
            totalBackupBytes: totalBackupBytes
        )
    }
}

// MARK: - OverwriteBackupManager

@MainActor
public final class OverwriteBackupManager: ObservableObject {
    public static let shared = OverwriteBackupManager()

    @Published public private(set) var sessions: [OverwriteBackupSession] = []

    public let backupsRoot: URL
    public let maxRetainedSessions: Int
    public let maxTotalBackupBytes: Int64
    private let metadataURL: URL
    private let fileManager: FileManager
    private var activeRecorderIDs: Set<String> = []

    public nonisolated static func defaultBackupsRoot(fileManager: FileManager = .default) -> URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return appSupport.appendingPathComponent("TotoroxOverwriteBackups", isDirectory: true)
    }

    nonisolated static func safeBackupFileName(index: Int, relativePath: String) -> String {
        let last = (relativePath as NSString).lastPathComponent
        let safeName = (last.isEmpty ? "file" : last).replacingOccurrences(of: "/", with: "_")
        return String(format: "%05d_%@", index, safeName)
    }

    nonisolated static func excludeFromBackup(directoryURL: URL) {
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        var mutableDir = directoryURL
        try? mutableDir.setResourceValues(resourceValues)
    }

    /// Tạo phiên sao lưu `OverwriteBackupSession` từ bản backup của `TotoInstaller.install(...)`.
    /// Ưu tiên `moveItem` (O(1) trên cùng volume APFS) và fallback `copyItem` nếu khác volume.
    public nonisolated static func createSessionFromTotoBackup(
        backupsRoot: URL,
        record: TotoInstallBackupRecord,
        patchName: String,
        bundleID: String,
        appName: String,
        fileManager: FileManager = .default
    ) -> OverwriteBackupSession? {
        guard !record.replacedFiles.isEmpty || !record.createdFiles.isEmpty else {
            return nil
        }

        let sessionID = UUID()
        let sessionDir = backupsRoot.appendingPathComponent(sessionID.uuidString, isDirectory: true)
        let filesDir = sessionDir.appendingPathComponent("files", isDirectory: true)
        let anchorStd = record.anchorBase.standardizedFileURL

        var entries: [OverwriteBackupEntry] = []
        var totalBackupBytes: Int64 = 0
        var nextIndex = 0

        if !record.replacedFiles.isEmpty {
            do {
                try fileManager.createDirectory(at: filesDir, withIntermediateDirectories: true)
            } catch {
                log("overwrite-backup: cannot create .toto backup dir: \(error.localizedDescription)")
                return nil
            }
        }

        for item in record.replacedFiles {
            let backupFileName = safeBackupFileName(index: nextIndex, relativePath: item.relativePath)
            nextIndex += 1
            let dstBackupURL = filesDir.appendingPathComponent(backupFileName, isDirectory: false)
            var storedRelPath: String? = nil

            do {
                // Copy instead of moving so `workDir/backup` stays intact until
                // `TotoInstaller` commits `install_journal.json` state = "committed".
                do {
                    try FileIOEngine.shared.copySingleFile(from: item.backupURL, to: dstBackupURL, syncAfterWrite: false)
                } catch {
                    try fileManager.copyItem(at: item.backupURL, to: dstBackupURL)
                }
                storedRelPath = "files/\(backupFileName)"
            } catch {
                log("overwrite-backup: failed to store .toto snapshot for \(item.relativePath): \(error.localizedDescription)")
                try? fileManager.removeItem(at: sessionDir)
                return nil
            }

            var origSz = item.originalSize
            if let storedRel = storedRelPath {
                let storedURL = sessionDir.appendingPathComponent(storedRel)
                if let attrs = try? fileManager.attributesOfItem(atPath: storedURL.path),
                   let sz = attrs[.size] as? NSNumber {
                    let exactBytes = sz.int64Value
                    totalBackupBytes += exactBytes
                    if origSz == nil { origSz = exactBytes }
                } else if let known = origSz {
                    totalBackupBytes += known
                }
            }

            let targetPath = anchorStd.appendingPathComponent(item.relativePath, isDirectory: false).standardizedFileURL.path
            entries.append(
                OverwriteBackupEntry(
                    relativePath: item.relativePath,
                    destinationPath: targetPath,
                    backupRelativePath: storedRelPath,
                    wasNewFile: false,
                    originalSize: origSz,
                    writtenSize: item.writtenSize
                )
            )
        }

        for item in record.createdFiles {
            let targetPath = anchorStd.appendingPathComponent(item.relativePath, isDirectory: false).standardizedFileURL.path
            entries.append(
                OverwriteBackupEntry(
                    relativePath: item.relativePath,
                    destinationPath: targetPath,
                    backupRelativePath: nil,
                    wasNewFile: true,
                    originalSize: nil,
                    writtenSize: item.writtenSize
                )
            )
        }

        guard !entries.isEmpty else {
            try? fileManager.removeItem(at: sessionDir)
            return nil
        }

        excludeFromBackup(directoryURL: sessionDir)
        return OverwriteBackupSession(
            id: sessionID,
            patchName: patchName,
            bundleID: bundleID,
            appName: appName,
            targetSubfolder: record.rootAnchor.containerRelativePath,
            destinationRootPath: anchorStd.path,
            createdAt: Date(),
            restoredAt: nil,
            entries: entries,
            totalBackupBytes: totalBackupBytes
        )
    }

    public init(
        rootDirectory: URL? = nil,
        maxRetainedSessions: Int = 5,
        maxTotalBackupBytes: Int64 = 600 * 1_024 * 1_024,
        fileManager: FileManager = .default
    ) {
        self.fileManager = fileManager
        self.maxRetainedSessions = max(1, maxRetainedSessions)
        self.maxTotalBackupBytes = max(64 * 1_024 * 1_024, maxTotalBackupBytes)
        let resolvedRoot = rootDirectory ?? Self.defaultBackupsRoot(fileManager: fileManager)
        self.backupsRoot = resolvedRoot
        self.metadataURL = resolvedRoot.appendingPathComponent("sessions.json", isDirectory: false)
        try? fileManager.createDirectory(at: resolvedRoot, withIntermediateDirectories: true)
        var rv = URLResourceValues()
        rv.isExcludedFromBackup = true
        var mutableRoot = resolvedRoot
        try? mutableRoot.setResourceValues(rv)
        loadSessions()
    }

    public func createRecorder(
        patchName: String,
        bundleID: String,
        appName: String,
        targetSubfolder: String,
        destinationRoot: URL
    ) -> OverwriteSessionRecorder {
        try? fileManager.createDirectory(at: backupsRoot, withIntermediateDirectories: true)
        let recorder = OverwriteSessionRecorder(
            backupsRoot: backupsRoot,
            patchName: patchName,
            bundleID: bundleID,
            appName: appName,
            targetSubfolder: targetSubfolder,
            destinationRoot: destinationRoot,
            fileManager: fileManager
        )
        activeRecorderIDs.insert(recorder.sessionID.uuidString)
        return recorder
    }

    public func finishRecorder(id: UUID) {
        activeRecorderIDs.remove(id.uuidString)
    }

    public func saveSession(_ session: OverwriteBackupSession) {
        activeRecorderIDs.remove(session.id.uuidString)
        let previousSessions = sessions
        sessions.removeAll { $0.id == session.id }
        sessions.insert(session, at: 0)
        var dirsToRemove: [URL] = []
        if sessions.count > maxRetainedSessions {
            let overflow = sessions.suffix(from: maxRetainedSessions)
            for old in overflow {
                dirsToRemove.append(backupsRoot.appendingPathComponent(old.id.uuidString, isDirectory: true))
            }
            sessions.removeLast(sessions.count - maxRetainedSessions)
        }
        // Evict oldest sessions when cumulative backup storage exceeds `maxTotalBackupBytes`
        // (always keeping at least the newly saved session at index 0).
        while sessions.count > 1 && totalStoredBackupBytes > maxTotalBackupBytes {
            if let oldest = sessions.popLast() {
                dirsToRemove.append(backupsRoot.appendingPathComponent(oldest.id.uuidString, isDirectory: true))
                log("overwrite-backup: evicted oldest session \(oldest.id.uuidString) to stay under \(maxTotalBackupBytes)B cap")
            }
        }
        if persistSessions() {
            for oldDir in dirsToRemove {
                try? fileManager.removeItem(at: oldDir)
            }
            pruneOrphanedBackupDirectories()
        } else {
            sessions = previousSessions
        }
    }

    public func deleteSession(_ session: OverwriteBackupSession) {
        sessions.removeAll { $0.id == session.id }
        let dir = backupsRoot.appendingPathComponent(session.id.uuidString, isDirectory: true)
        try? fileManager.removeItem(at: dir)
        _ = persistSessions()
    }

    public func clearAllSessions() {
        for s in sessions {
            let dir = backupsRoot.appendingPathComponent(s.id.uuidString, isDirectory: true)
            try? fileManager.removeItem(at: dir)
        }
        sessions.removeAll()
        if persistSessions() {
            pruneOrphanedBackupDirectories()
        }
    }

    public var totalStoredBackupBytes: Int64 {
        sessions.reduce(0) { $0 + $1.totalBackupBytes }
    }

    /// Khôi phục dữ liệu ứng dụng về đúng trạng thái TRƯỚC KHI đè file:
    /// - Các tệp đã ghi đè lên file gốc -> chép trả lại bản gốc đã sao lưu.
    /// - Các tệp mới thêm vào -> xóa bỏ khỏi container và dọn thư mục rỗng mới phát sinh.
    public func restoreSession(
        _ session: OverwriteBackupSession,
        byteProgressHandler: FileIOByteProgressHandler? = nil,
        progressHandler: (@Sendable (_ completed: Int, _ total: Int, _ fileName: String) -> Void)? = nil
    ) async -> OverwriteRestoreResult {
        // Không cho khôi phục lại một phiên đã khôi phục: bản gốc đã được trả về,
        // chạy lại sẽ đè dữ liệu hiện tại bằng bản cũ và xoá file người dùng tạo sau đó.
        if session.restoredAt != nil {
            return OverwriteRestoreResult(
                restoredOriginalCount: 0,
                deletedNewCount: 0,
                failedItems: [FileIOFailureRecord(
                    url: URL(fileURLWithPath: session.destinationRootPath),
                    reason: AppLanguage.current.text("overwrite.backup.already_restored")
                )]
            )
        }
        let rootDir = backupsRoot
        let sessionDir = rootDir.appendingPathComponent(session.id.uuidString, isDirectory: true)
        let fm = fileManager

        let outcome = await Task.detached(priority: .userInitiated) { () -> OverwriteRestoreResult in
            // 1. Kích hoạt hoặc xác minh lại quyền sandbox vào container đích (MCM hoặc worse_query / LaunchServices trên iOS 26+)
            let resolvedDestRoot: URL
            let cacheInvalidationPath: String
            if !session.bundleID.isEmpty || !session.destinationRootPath.isEmpty {
                let canonicalSaved = ContainerDiscoveryMerger.canonicalPath(session.destinationRootPath)
                let savedContainer = ContainerStore.containerRootComponent(in: canonicalSaved)
                let isContainerBacked = !session.bundleID.isEmpty || savedContainer != nil
                if let liveRoot = ContainerStore.resolveLiveContainerRoot(
                    bundleID: session.bundleID,
                    savedDestinationPath: session.destinationRootPath,
                    targetSubfolder: session.targetSubfolder
                ), !liveRoot.isEmpty {
                    _ = ContainerStore.ensureContainerAccess(for: liveRoot, requireWrite: true)
                    let baseURL = URL(fileURLWithPath: liveRoot).resolvingSymlinksInPath().standardizedFileURL
                    let sub = session.targetSubfolder.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    resolvedDestRoot = sub.isEmpty
                        ? baseURL
                        : baseURL.appendingPathComponent(sub, isDirectory: true).standardizedFileURL
                    cacheInvalidationPath = liveRoot
                } else if isContainerBacked {
                    // Session thuộc container thật nhưng không kích hoạt/xác minh được (app bị gỡ hoặc
                    // container không còn tồn tại). Không fallback vào path cũ để tránh ghi vào path mồ côi
                    // và báo thành công giả.
                    return OverwriteRestoreResult(
                        restoredOriginalCount: 0,
                        deletedNewCount: 0,
                        failedItems: [FileIOFailureRecord(
                            url: URL(fileURLWithPath: session.destinationRootPath),
                            reason: AppLanguage.current.text("overwrite.backup.container_activation_failed")
                        )]
                    )
                } else {
                    resolvedDestRoot = URL(fileURLWithPath: session.destinationRootPath).standardizedFileURL
                    cacheInvalidationPath = session.destinationRootPath
                    _ = ContainerStore.ensureContainerAccess(for: session.destinationRootPath, requireWrite: true)
                }
            } else {
                resolvedDestRoot = URL(fileURLWithPath: session.destinationRootPath).standardizedFileURL
                cacheInvalidationPath = session.destinationRootPath
            }

            _ = ContainerStore.ensureContainerAccess(for: resolvedDestRoot.path, requireWrite: true)
            let destPrefix = resolvedDestRoot.path.hasSuffix("/")
                ? resolvedDestRoot.path
                : resolvedDestRoot.path + "/"

            var restoredOriginalCount = 0
            var deletedNewCount = 0
            var failedItems: [FileIOFailureRecord] = []
            var candidateEmptyDirs = Set<String>()

            let total = max(session.entries.count, 1)

            for (idx, entry) in session.entries.enumerated() {
                let relParts = entry.relativePath
                    .replacingOccurrences(of: "\\", with: "/")
                    .split(separator: "/", omittingEmptySubsequences: true)
                    .map(String.init)
                guard !relParts.isEmpty, !relParts.contains(".."), !relParts.contains(".") else {
                    failedItems.append(FileIOFailureRecord(
                        url: URL(fileURLWithPath: entry.destinationPath),
                        reason: FileIOEngineError.invalidDestination.localizedDescription
                    ))
                    progressHandler?(idx + 1, total, entry.fileName)
                    continue
                }

                let targetURL = relParts
                    .reduce(resolvedDestRoot) { $0.appendingPathComponent($1, isDirectory: false) }
                    .standardizedFileURL
                guard targetURL.path.hasPrefix(destPrefix) else {
                    failedItems.append(FileIOFailureRecord(
                        url: targetURL,
                        reason: FileIOEngineError.invalidDestination.localizedDescription
                    ))
                    progressHandler?(idx + 1, total, entry.fileName)
                    continue
                }

                if entry.wasNewFile {
                    // Xóa tệp mới được thêm vào trong lần đè file đó. Chỉ coi là đã sạch khi chắc chắn ENOENT.
                    var st = stat()
                    errno = 0
                    let lstatOK = (lstat(targetURL.path, &st) == 0)
                    let lstatErr = errno
                    let exists = lstatOK || fm.fileExists(atPath: targetURL.path)
                    if exists {
                        do {
                            try await FileIOEngine.shared.deleteItem(at: targetURL)
                            deletedNewCount += 1
                            var parent = targetURL.deletingLastPathComponent().standardizedFileURL
                            while parent.path.hasPrefix(destPrefix) && parent.path != resolvedDestRoot.path {
                                candidateEmptyDirs.insert(parent.path)
                                parent = parent.deletingLastPathComponent().standardizedFileURL
                            }
                        } catch {
                            failedItems.append(FileIOFailureRecord(url: targetURL, reason: error.localizedDescription))
                        }
                    } else if lstatErr == ENOENT {
                        // Tệp mới thêm vốn đã không còn trên đĩa -> coi như đã sạch
                        deletedNewCount += 1
                    } else {
                        let reason = lstatErr != 0
                            ? String(cString: strerror(lstatErr))
                            : AppLanguage.current.text("error.filemanager.cannot_delete")
                        failedItems.append(FileIOFailureRecord(url: targetURL, reason: reason))
                    }
                } else if let backupRel = entry.backupRelativePath {
                    let backupURL = sessionDir.appendingPathComponent(backupRel, isDirectory: false)
                    guard fm.fileExists(atPath: backupURL.path) else {
                        failedItems.append(FileIOFailureRecord(
                            url: targetURL,
                            reason: AppLanguage.current.text("overwrite.backup.missing_snapshot")
                        ))
                        progressHandler?(idx + 1, total, entry.fileName)
                        continue
                    }
                    do {
                        try FileIOEngine.createDirectoryIfNeeded(at: targetURL.deletingLastPathComponent())
                        try FileIOEngine.shared.copySingleFile(
                            from: backupURL,
                            to: targetURL,
                            syncAfterWrite: false,
                            byteProgressHandler: byteProgressHandler
                        )
                        restoredOriginalCount += 1
                    } catch {
                        failedItems.append(FileIOFailureRecord(url: targetURL, reason: error.localizedDescription))
                    }
                } else {
                    failedItems.append(FileIOFailureRecord(
                        url: targetURL,
                        reason: AppLanguage.current.text("overwrite.backup.missing_snapshot")
                    ))
                }

                progressHandler?(idx + 1, total, entry.fileName)
            }

            // Dọn các thư mục con rỗng mới phát sinh (từ sâu nhất lên nông nhất, không bao giờ xóa resolvedDestRoot)
            let sortedEmptyDirs = candidateEmptyDirs.sorted { $0.count > $1.count }
            for dirPath in sortedEmptyDirs {
                if let contents = try? fm.contentsOfDirectory(atPath: dirPath), contents.isEmpty {
                    _ = rmdir(dirPath)
                }
            }

            ContainerMetadataCache.shared.invalidate(path: cacheInvalidationPath)
            return OverwriteRestoreResult(
                restoredOriginalCount: restoredOriginalCount,
                deletedNewCount: deletedNewCount,
                failedItems: failedItems
            )
        }.value

        if let idx = sessions.firstIndex(where: { $0.id == session.id }), !outcome.hasFailures {
            sessions[idx].restoredAt = Date()
            _ = persistSessions()
        }

        return outcome
    }

    // MARK: - Persistence

    private func loadSessions() {
        guard fileManager.fileExists(atPath: metadataURL.path) else {
            sessions = []
            return
        }
        guard let data = try? Data(contentsOf: metadataURL),
              let decoded = try? JSONDecoder().decode([OverwriteBackupSession].self, from: data) else {
            log("overwrite-backup: metadata read/decode failed at \(metadataURL.path); keeping on-disk snapshots intact")
            sessions = []
            return
        }
        // Lọc các phiên vẫn còn dữ liệu hợp lệ (hoặc chỉ gồm tệp mới thêm không cần thư mục files/)
        sessions = decoded.filter { session in
            let dir = backupsRoot.appendingPathComponent(session.id.uuidString, isDirectory: true)
            if session.overwrittenCount == 0 {
                return true
            }
            return fileManager.fileExists(atPath: dir.path)
        }
        pruneOrphanedBackupDirectories()
    }

    @discardableResult
    private func persistSessions() -> Bool {
        do {
            try fileManager.createDirectory(at: backupsRoot, withIntermediateDirectories: true)
            let encoded = try JSONEncoder().encode(sessions)
            try encoded.write(to: metadataURL, options: .atomic)
            return true
        } catch {
            log("overwrite-backup: failed to persist sessions.json: \(error.localizedDescription)")
            return false
        }
    }

    private func pruneOrphanedBackupDirectories() {
        guard let children = try? fileManager.contentsOfDirectory(
            at: backupsRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        let keptIDs = Set(sessions.map { $0.id.uuidString }).union(activeRecorderIDs)
        for child in children {
            let values = try? child.resourceValues(forKeys: [.isDirectoryKey])
            guard values?.isDirectory == true else { continue }
            if !keptIDs.contains(child.lastPathComponent) {
                try? fileManager.removeItem(at: child)
            }
        }
    }
}

import Foundation
import Darwin
import CryptoKit
import Combine

// MARK: - Models

public struct OverwriteBackupEntry: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let relativePath: String
    public let destinationPath: String
    public let backupRelativePath: String?
    public let wasNewFile: Bool
    public let originalSize: Int64?
    public let writtenSize: Int64

    public enum EntryKind: String, Codable, Equatable, Sendable { case file, directory }
    public let entryKind: EntryKind
    public let writtenSHA256: String?

    public init(
        id: UUID = UUID(),
        relativePath: String,
        destinationPath: String,
        backupRelativePath: String?,
        wasNewFile: Bool,
        originalSize: Int64?,
        writtenSize: Int64,
        entryKind: EntryKind = .file,
        writtenSHA256: String? = nil
    ) {
        self.id = id
        self.relativePath = relativePath
        self.destinationPath = destinationPath
        self.backupRelativePath = backupRelativePath
        self.wasNewFile = wasNewFile
        self.originalSize = originalSize
        self.writtenSize = writtenSize
        self.entryKind = entryKind
        self.writtenSHA256 = writtenSHA256
    }

    public var fileName: String {
        (relativePath as NSString).lastPathComponent
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: c.decode(UUID.self, forKey: .id),
            relativePath: c.decode(String.self, forKey: .relativePath),
            destinationPath: c.decode(String.self, forKey: .destinationPath),
            backupRelativePath: c.decodeIfPresent(String.self, forKey: .backupRelativePath),
            wasNewFile: c.decode(Bool.self, forKey: .wasNewFile),
            originalSize: c.decodeIfPresent(Int64.self, forKey: .originalSize),
            writtenSize: c.decode(Int64.self, forKey: .writtenSize),
            entryKind: c.decodeIfPresent(EntryKind.self, forKey: .entryKind) ?? .file,
            writtenSHA256: c.decodeIfPresent(String.self, forKey: .writtenSHA256)
        )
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

    public let createdDirs: [String]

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
        totalBackupBytes: Int64,
        createdDirs: [String] = []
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
        self.createdDirs = BackupDisk.deepest(createdDirs)
    }

    public var totalFilesCount: Int { entries.count }
    public var overwrittenCount: Int { entries.filter { !$0.wasNewFile }.count }
    public var addedCount: Int { entries.filter { $0.wasNewFile }.count }
    public var isRestored: Bool { restoredAt != nil }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: c.decode(UUID.self, forKey: .id),
            patchName: c.decode(String.self, forKey: .patchName),
            bundleID: c.decode(String.self, forKey: .bundleID),
            appName: c.decode(String.self, forKey: .appName),
            targetSubfolder: c.decode(String.self, forKey: .targetSubfolder),
            destinationRootPath: c.decode(String.self, forKey: .destinationRootPath),
            createdAt: c.decode(Date.self, forKey: .createdAt),
            restoredAt: c.decodeIfPresent(Date.self, forKey: .restoredAt),
            entries: c.decode([OverwriteBackupEntry].self, forKey: .entries),
            totalBackupBytes: c.decode(Int64.self, forKey: .totalBackupBytes),
            createdDirs: c.decodeIfPresent([String].self, forKey: .createdDirs) ?? []
        )
    }
}

public struct OverwriteRestoreResult: Sendable {
    public let restoredOriginalCount: Int
    public let deletedNewCount: Int
    public let failedItems: [FileIOFailureRecord]

    public let driftedPaths: [String]

    public init(restoredOriginalCount: Int, deletedNewCount: Int, failedItems: [FileIOFailureRecord], driftedPaths: [String] = []) {
        self.restoredOriginalCount = restoredOriginalCount
        self.deletedNewCount = deletedNewCount
        self.failedItems = failedItems
        self.driftedPaths = driftedPaths
    }

    public var totalProcessed: Int {
        restoredOriginalCount + deletedNewCount
    }

    public var hasFailures: Bool {
        !failedItems.isEmpty
    }
}

public enum OverwriteBackupError: Error, LocalizedError, Equatable, Sendable {
    case insufficientSpace(availableBytes: Int64, requiredBytes: Int64)
    case snapshotFailed(relativePath: String, reason: String)
    case journalWriteFailed(String)

    public var errorDescription: String? {
        switch self {
        case let .insufficientSpace(available, required):
            return "Backup requires \(required) bytes, \(available) available."
        case let .snapshotFailed(path, reason): return "Backup failed for \(path). \(reason)"
        case let .journalWriteFailed(reason): return "Cannot save recovery journal. \(reason)"
        }
    }
}

public struct OverwriteRecoveryReport: Equatable, Sendable {
    public let sessionID: UUID
    public let patchName: String
    public let outcome: String
    public let restoredCount: Int
    public let deletedCount: Int
}

private enum BackupDisk {
    static let journalName = "transaction_journal.json"

    static func deepest(_ paths: [String]) -> [String] {
        Set(paths).sorted {
            let a = $0.split(separator: "/").count
            let b = $1.split(separator: "/").count
            return a == b ? $0 < $1 : a > b
        }
    }

    static func posixError(_ code: Int32 = errno) -> NSError {
        NSError(domain: NSPOSIXErrorDomain, code: Int(code))
    }

    static func info(_ url: URL) throws -> stat? {
        var value = stat()
        guard lstat(url.path, &value) == 0 else {
            if errno == ENOENT { return nil }
            throw posixError()
        }
        let kind = value.st_mode & S_IFMT
        guard kind == S_IFREG || kind == S_IFDIR else { throw posixError(ELOOP) }
        return value
    }

    static func child(_ path: String, of root: URL) throws -> URL {
        var current = root
        _ = try info(root)
        for part in path.components(separatedBy: "/") {
            guard !part.isEmpty, part != ".", part != "..", !part.contains("\0"),
                  !part.contains("\\") else { throw posixError(EINVAL) }
            current.appendPathComponent(part)
            _ = try info(current)
        }
        return current
    }

    static func size(_ url: URL) throws -> Int64 {
        guard let value = try info(url) else { throw posixError(ENOENT) }
        if value.st_mode & S_IFMT == S_IFREG { return Int64(value.st_size) }
        return try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
            .reduce(Int64(0)) { try $0 + size($1) }
    }

    static func copy(_ source: URL, to destination: URL, fm: FileManager = .default,
                     progress: FileIOByteProgressHandler? = nil) throws {
        guard let value = try info(source), try info(destination) == nil else { throw posixError(EINVAL) }
        if Darwin.clonefile(source.path, destination.path, 0) == 0 { return }
        do { try fm.copyItem(at: source, to: destination) }
        catch {
            guard value.st_mode & S_IFMT == S_IFREG, try info(destination) == nil else { throw error }
            try FileIOEngine.shared.copySingleFile(from: source, to: destination,
                                                  syncAfterWrite: false, byteProgressHandler: progress)
        }
    }

    static func digest(_ url: URL) throws -> String {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw posixError() }
        defer { close(fd) }
        var value = stat()
        guard fstat(fd, &value) == 0, value.st_mode & S_IFMT == S_IFREG else { throw posixError(EINVAL) }
        var hash = SHA256()
        var bytes = [UInt8](repeating: 0, count: 256 * 1024)
        while true {
            let count = bytes.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress!, $0.count) }
            if count == 0 { break }
            if count < 0 {
                if errno == EINTR { continue }
                throw posixError()
            }
            bytes.withUnsafeBytes { hash.update(bufferPointer: UnsafeRawBufferPointer(rebasing: $0[..<count])) }
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func write(_ data: Data, to url: URL, flush: Bool) throws {
        let parent = url.deletingLastPathComponent()
        let temp = parent.appendingPathComponent(".journal-\(UUID().uuidString)")
        defer { _ = unlink(temp.path) }
        try data.write(to: temp, options: .withoutOverwriting)
        if flush {
            let handle = try FileHandle(forWritingTo: temp)
            defer { try? handle.close() }
            try handle.synchronize()
        }
        guard Darwin.rename(temp.path, url.path) == 0 else { throw posixError() }
        if flush {
            let fd = open(parent.path, O_RDONLY | O_DIRECTORY)
            if fd >= 0 { _ = fsync(fd); close(fd) }
        }
    }
}

private struct BackupJournal: Codable, Sendable {
    enum State: String, Codable, Sendable { case preparing, applying, committed }
    let sessionID: UUID
    let patchName: String
    let bundleID: String
    let appName: String
    let targetSubfolder: String
    let destinationRootPath: String
    let entries: [OverwriteBackupEntry]
    let createdDirs: [String]
    let state: State
    let finalizedSession: OverwriteBackupSession?

    func save(in directory: URL, flush: Bool) throws {
        do {
            try BackupDisk.write(JSONEncoder().encode(self),
                                 to: directory.appendingPathComponent(BackupDisk.journalName), flush: flush)
        } catch { throw OverwriteBackupError.journalWriteFailed(error.localizedDescription) }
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

    private var entries: [OverwriteBackupEntry] = []
    private var paths = Set<String>()
    private var createdDirs = Set<String>()
    private var remaining: Int64?
    private var started = false
    private var finished = false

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

    public func preflightBackupSpace(estimatedBackupBytes: Int64,
                                     minimumHeadroomBytes: Int64 = 128 * 1_024 * 1_024) throws {
        lock.lock()
        defer { lock.unlock() }
        try checkSpace(estimate: estimatedBackupBytes, reserve: minimumHeadroomBytes)
    }

    private func checkSpace(estimate: Int64, reserve: Int64) throws {
        let root = sessionDirectory.deletingLastPathComponent()
        do {
            try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
            let values = try root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
            let available = values.volumeAvailableCapacityForImportantUsage ?? Int64(values.volumeAvailableCapacity ?? 0)
            let headroom = max(0, reserve)
            let need = min(max(0, estimate), Int64.max - headroom) + headroom
            guard available >= need else {
                throw OverwriteBackupError.insufficientSpace(availableBytes: available, requiredBytes: need)
            }
            remaining = available - headroom
        } catch let error as OverwriteBackupError { throw error }
        catch { throw OverwriteBackupError.journalWriteFailed(error.localizedDescription) }
    }

    private func persist(_ state: BackupJournal.State, session: OverwriteBackupSession? = nil,
                         flush: Bool = true) throws {
        try BackupJournal(sessionID: sessionID, patchName: patchName, bundleID: bundleID,
                          appName: appName, targetSubfolder: targetSubfolder,
                          destinationRootPath: destinationRoot.path, entries: session?.entries ?? entries,
                          createdDirs: BackupDisk.deepest(Array(createdDirs)), state: state,
                          finalizedSession: session).save(in: sessionDirectory, flush: flush)
    }

    public func beginTransaction() throws {
        lock.lock()
        defer { lock.unlock() }
        try startLocked()
    }

    private func startLocked() throws {
        guard !finished else { throw OverwriteBackupError.journalWriteFailed("Already finalized") }
        if started { return }
        do {
            try fileManager.createDirectory(at: sessionDirectory.deletingLastPathComponent(), withIntermediateDirectories: true)
            let staging = sessionDirectory.deletingLastPathComponent().appendingPathComponent(".preparing-\(UUID().uuidString)")
            try fileManager.createDirectory(at: staging, withIntermediateDirectories: false)
            defer { try? fileManager.removeItem(at: staging) }
            OverwriteBackupManager.excludeFromBackup(directoryURL: staging)
            try BackupJournal(sessionID: sessionID, patchName: patchName, bundleID: bundleID,
                appName: appName, targetSubfolder: targetSubfolder, destinationRootPath: destinationRoot.path,
                entries: [], createdDirs: [], state: .preparing, finalizedSession: nil).save(in: staging, flush: true)
            try fileManager.moveItem(at: staging, to: sessionDirectory)
            try fileManager.createDirectory(at: filesDirectory, withIntermediateDirectories: false)
            try persist(.applying)
            started = true
        } catch { throw OverwriteBackupError.journalWriteFailed(error.localizedDescription) }
    }

    public func recordBeforeWrite(destinationURL: URL, existedBefore: Bool) {
        do { try recordBeforeWriteThrowing(destinationURL: destinationURL, existedBefore: existedBefore) }
        catch { log("overwrite-backup: \(error.localizedDescription)") }
    }

    public func recordBeforeWriteThrowing(destinationURL: URL, existedBefore: Bool,
                                          existingIsDirectory: Bool = false) throws {
        lock.lock()
        defer { lock.unlock() }
        try startLocked()
        let path = destinationURL.standardizedFileURL.path
        guard path.hasPrefix(destinationPrefix) else {
            throw OverwriteBackupError.snapshotFailed(relativePath: path, reason: "Outside destination")
        }
        if paths.contains(path) { return }
        let rel = String(path.dropFirst(destinationPrefix.count))
        let oldDirs = createdDirs
        var snapshot: URL?
        do {
            let target = try BackupDisk.child(rel, of: destinationRoot)
            let current = try BackupDisk.info(target)
            guard existedBefore == (current != nil) else { throw BackupDisk.posixError(ESTALE) }
            var bytes: Int64?
            var backup: String?
            if let current {
                guard existingIsDirectory == (current.st_mode & S_IFMT == S_IFDIR) else {
                    throw BackupDisk.posixError(EINVAL)
                }
                let size = try BackupDisk.size(target)
                if remaining == nil { try checkSpace(estimate: size, reserve: 128 * 1_024 * 1_024) }
                guard let budget = remaining, budget >= size else {
                    throw OverwriteBackupError.insufficientSpace(availableBytes: remaining ?? 0, requiredBytes: size)
                }
                let name = OverwriteBackupManager.safeBackupFileName(index: entries.count, relativePath: rel)
                let url = filesDirectory.appendingPathComponent(name)
                snapshot = url
                try BackupDisk.copy(target, to: url, fm: fileManager)
                backup = "files/" + name
                bytes = size
            } else {
                var parent = target.deletingLastPathComponent()
                while parent.path.hasPrefix(destinationPrefix) {
                    if try BackupDisk.info(parent) != nil { break }
                    createdDirs.insert(String(parent.path.dropFirst(destinationPrefix.count)))
                    parent.deleteLastPathComponent()
                }
            }
            entries.append(OverwriteBackupEntry(relativePath: rel, destinationPath: path,
                backupRelativePath: backup, wasNewFile: !existedBefore, originalSize: bytes,
                writtenSize: 0, entryKind: existingIsDirectory ? .directory : .file))
            do { try persist(.applying, flush: false) }
            catch { entries.removeLast(); throw error }
            paths.insert(path)
            if let bytes { remaining? -= bytes }
        } catch {
            createdDirs = oldDirs
            if let snapshot { try? fileManager.removeItem(at: snapshot) }
            if let typed = error as? OverwriteBackupError { throw typed }
            throw OverwriteBackupError.snapshotFailed(relativePath: rel, reason: error.localizedDescription)
        }
    }

    public func finalize(succeededURLs: [URL], failedURLs: [URL] = [],
                         wasCancelled: Bool = false) -> OverwriteBackupSession? {
        lock.lock()
        defer { lock.unlock() }
        guard started, !finished else { return nil }
        let succeeded = Set(succeededURLs.map { $0.standardizedFileURL.path })
        let failed = Set(failedURLs.map { $0.standardizedFileURL.path })
        var finalizedEntries: [OverwriteBackupEntry] = []
        for entry in entries {
            let path = entry.destinationPath
            let success = succeeded.contains(path)
            guard success || (!entry.wasNewFile && (wasCancelled || failed.contains(path))) else { continue }
            let url = URL(fileURLWithPath: path)
            let info = try? BackupDisk.info(url)
            let regular = info.map { $0.st_mode & S_IFMT == S_IFREG } == true
            finalizedEntries.append(OverwriteBackupEntry(id: entry.id, relativePath: entry.relativePath, destinationPath: path,
                backupRelativePath: entry.backupRelativePath, wasNewFile: entry.wasNewFile,
                originalSize: entry.originalSize, writtenSize: Int64(info?.st_size ?? 0),
                entryKind: entry.entryKind, writtenSHA256: success && regular ? (try? BackupDisk.digest(url)) : nil))
        }
        let session = OverwriteBackupSession(id: sessionID, patchName: patchName, bundleID: bundleID,
            appName: appName, targetSubfolder: targetSubfolder, destinationRootPath: destinationRoot.path,
            entries: finalizedEntries, totalBackupBytes: finalizedEntries.reduce(0) { $0 + ($1.originalSize ?? 0) },
            createdDirs: Array(createdDirs))
        do { try persist(.committed, session: session) }
        catch { log("overwrite-backup: \(error.localizedDescription)"); return nil }
        finished = true
        if finalizedEntries.isEmpty {
            try? fileManager.removeItem(at: sessionDirectory)
            return nil
        }
        // Keep the committed journal until sessions.json has been published.
        return session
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

    public nonisolated static func createSessionFromTotoBackup(
        backupsRoot: URL,
        record: TotoInstallBackupRecord,
        patchName: String,
        bundleID: String,
        appName: String,
        fileManager: FileManager = .default
    ) -> OverwriteBackupSession? {
        storeTotoBackup(backupsRoot: backupsRoot, record: record, patchName: patchName,
                        bundleID: bundleID, appName: appName, fileManager: fileManager, adopt: false)
    }

    public nonisolated static func adoptTotoBackupAfterCommit(
        backupsRoot: URL,
        record: TotoInstallBackupRecord,
        patchName: String,
        bundleID: String,
        appName: String,
        fileManager: FileManager = .default
    ) -> OverwriteBackupSession? {
        storeTotoBackup(backupsRoot: backupsRoot, record: record, patchName: patchName,
                        bundleID: bundleID, appName: appName, fileManager: fileManager, adopt: true)
    }

    private nonisolated static func storeTotoBackup(
        backupsRoot: URL,
        record: TotoInstallBackupRecord,
        patchName: String,
        bundleID: String,
        appName: String,
        fileManager: FileManager, adopt: Bool
    ) -> OverwriteBackupSession? {
        guard !record.replacedFiles.isEmpty || !record.createdFiles.isEmpty else {
            return nil
        }

        let sessionID = UUID()
        let published = backupsRoot.appendingPathComponent(sessionID.uuidString, isDirectory: true)
        // Keep partial adoptions outside the orphan sweeper until the manifest is complete.
        let sessionDir = adopt ? backupsRoot.appendingPathComponent(".adopting-\(sessionID.uuidString)") : published
        let filesDir = sessionDir.appendingPathComponent("files", isDirectory: true)
        let anchorStd = record.anchorBase.standardizedFileURL

        var entries: [OverwriteBackupEntry] = []
        var totalBackupBytes: Int64 = 0
        var nextIndex = 0

        if adopt || !record.replacedFiles.isEmpty {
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
                guard let info = try BackupDisk.info(item.backupURL), info.st_mode & S_IFMT == S_IFREG else {
                    throw BackupDisk.posixError(EINVAL)
                }
                if adopt {
                    if Darwin.rename(item.backupURL.path, dstBackupURL.path) != 0 {
                        let code = errno
                        guard TotoInstaller.shouldFallbackCopyAfterRenameFailure(errnoCode: code) else {
                            throw BackupDisk.posixError(code)
                        }
                        try BackupDisk.copy(item.backupURL, to: dstBackupURL, fm: fileManager)
                    }
                } else {
                    try BackupDisk.copy(item.backupURL, to: dstBackupURL, fm: fileManager)
                }
                storedRelPath = "files/\(backupFileName)"
            } catch {
                log("overwrite-backup: failed to store .toto snapshot for \(item.relativePath): \(error.localizedDescription)")
                if !adopt { try? fileManager.removeItem(at: sessionDir) }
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
                    writtenSize: item.writtenSize,
                    writtenSHA256: adopt ? (try? BackupDisk.digest(URL(fileURLWithPath: targetPath))) : nil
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
                    writtenSize: item.writtenSize,
                    writtenSHA256: adopt ? (try? BackupDisk.digest(URL(fileURLWithPath: targetPath))) : nil
                )
            )
        }

        guard !entries.isEmpty else {
            try? fileManager.removeItem(at: sessionDir)
            return nil
        }

        excludeFromBackup(directoryURL: sessionDir)
        let session = OverwriteBackupSession(
            id: sessionID,
            patchName: patchName,
            bundleID: bundleID,
            appName: appName,
            targetSubfolder: record.rootAnchor.containerRelativePath,
            destinationRootPath: anchorStd.path,
            createdAt: Date(),
            restoredAt: nil,
            entries: entries,
            totalBackupBytes: totalBackupBytes, createdDirs: record.createdDirs
        )
        if adopt {
            do {
                try BackupJournal(sessionID: sessionID, patchName: patchName, bundleID: bundleID,
                    appName: appName, targetSubfolder: session.targetSubfolder,
                    destinationRootPath: anchorStd.path, entries: entries, createdDirs: session.createdDirs,
                    state: .committed, finalizedSession: session).save(in: sessionDir, flush: true)
            } catch { log("overwrite-backup: \(error.localizedDescription)") }
            do { try fileManager.moveItem(at: sessionDir, to: published) }
            catch {
                log("overwrite-backup: cannot publish adopted session \(sessionID): \(error.localizedDescription)")
                return nil
            }
        }
        return session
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

    private func insertSession(_ session: OverwriteBackupSession) -> [URL] {
        activeRecorderIDs.remove(session.id.uuidString)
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
        return dirsToRemove
    }

    private let persistenceQueue = DispatchQueue(label: "io.totorox.backup.persistence", qos: .utility)

    public func saveSession(_ session: OverwriteBackupSession) {
        let previous = sessions
        let obsolete = insertSession(session)
        guard persistSessions() else { sessions = previous; return }
        Self.finishSave(root: backupsRoot, id: session.id, obsolete: obsolete)
        pruneOrphanedBackupDirectories()
    }

    private nonisolated static func finishSave(root: URL, id: UUID, obsolete: [URL]) {
        let journal = root.appendingPathComponent(id.uuidString).appendingPathComponent(BackupDisk.journalName)
        if let data = try? Data(contentsOf: journal),
           let record = try? JSONDecoder().decode(BackupJournal.self, from: data),
           record.state == .committed {
            try? FileManager.default.removeItem(at: journal)
        }
        for dir in obsolete where !FileManager.default.fileExists(atPath: dir.appendingPathComponent(BackupDisk.journalName).path) {
            try? FileManager.default.removeItem(at: dir)
        }
    }

    public func saveSessionAsync(_ session: OverwriteBackupSession) async {
        let previous = sessions
        let obsolete = insertSession(session)
        let snapshot = sessions
        let root = backupsRoot
        let metadata = metadataURL
        let kept = Set(snapshot.map { $0.id.uuidString }).union(activeRecorderIDs)
        let saved: Bool = await withCheckedContinuation { continuation in
            persistenceQueue.async {
                let ok = Self.writeSessions(snapshot, to: metadata)
                if ok {
                    Self.finishSave(root: root, id: session.id, obsolete: obsolete)
                    Self.prune(root: root, keeping: kept)
                }
                continuation.resume(returning: ok)
            }
        }
        if !saved && sessions == snapshot { sessions = previous }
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

    private nonisolated static func liveRoot(_ session: OverwriteBackupSession) throws -> (URL, String) {
        let saved = session.destinationRootPath
        let canonical = ContainerDiscoveryMerger.canonicalPath(saved)
        let container = ContainerStore.containerRootComponent(in: canonical)
        if let live = ContainerStore.resolveLiveContainerRoot(bundleID: session.bundleID,
                savedDestinationPath: saved, targetSubfolder: session.targetSubfolder), !live.isEmpty {
            _ = ContainerStore.ensureContainerAccess(for: live, requireWrite: true)
            let base = URL(fileURLWithPath: live).resolvingSymlinksInPath().standardizedFileURL
            let sub = session.targetSubfolder.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let root = sub.isEmpty ? base : try BackupDisk.child(sub, of: base)
            _ = ContainerStore.ensureContainerAccess(for: root.path, requireWrite: true)
            return (root, live)
        }
        guard session.bundleID.isEmpty, container == nil, saved.hasPrefix("/"), saved != "/" else {
            throw NSError(domain: "OverwriteBackup", code: 1, userInfo: [
                NSLocalizedDescriptionKey: AppLanguage.current.text("overwrite.backup.container_activation_failed")
            ])
        }
        _ = ContainerStore.ensureContainerAccess(for: saved, requireWrite: true)
        return (URL(fileURLWithPath: saved).standardizedFileURL, saved)
    }

    private nonisolated static func drift(_ session: OverwriteBackupSession, root: URL) -> [String] {
        session.entries.compactMap { entry in
            guard let expected = entry.writtenSHA256 else { return nil }
            guard let target = try? BackupDisk.child(entry.relativePath, of: root),
                  let value = try? BackupDisk.info(target), value.st_mode & S_IFMT == S_IFREG,
                  value.st_size == entry.writtenSize,
                  (try? BackupDisk.digest(target)) == expected else { return entry.relativePath }
            return nil
        }
    }

    public func detectRestoreDrift(for session: OverwriteBackupSession) async -> [String] {
        await Task.detached(priority: .userInitiated) {
            guard let (root, _) = try? Self.liveRoot(session) else {
                return session.entries.filter { $0.writtenSHA256 != nil }.map(\.relativePath)
            }
            return Self.drift(session, root: root)
        }.value
    }

    private struct RestoreItem: Sendable {
        let entry: OverwriteBackupEntry
        let snapshot: URL?
    }

    private final class RestoreProgress: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        private let total: Int
        private let handler: (@Sendable (Int, Int, String) -> Void)?
        init(total: Int, handler: (@Sendable (Int, Int, String) -> Void)?) {
            self.total = total
            self.handler = handler
        }
        func advance(_ name: String) {
            lock.lock()
            defer { lock.unlock() }
            count += 1
            handler?(count, total, name)
        }
        var completed: Int {
            lock.lock()
            defer { lock.unlock() }
            return count
        }
    }

    private nonisolated static func restoreOriginal(_ item: RestoreItem, root: URL,
                                                    bytes: FileIOByteProgressHandler?) throws {
        guard let source = item.snapshot else { throw BackupDisk.posixError(ENOENT) }
        let target = try BackupDisk.child(item.entry.relativePath, of: root)
        let parent = target.deletingLastPathComponent()
        try FileIOEngine.createDirectoryIfNeeded(at: parent)
        let temp = parent.appendingPathComponent(".restore-\(UUID().uuidString)")
        let fm = FileManager.default
        defer { try? fm.removeItem(at: temp) }
        try BackupDisk.copy(source, to: temp, progress: bytes)
        let directory = item.entry.entryKind == .directory
        if !directory {
            _ = chmod(temp.path, 0o644)
            try? fm.setAttributes([.protectionKey: FileProtectionType.none], ofItemAtPath: temp.path)
        }
        let current = try BackupDisk.info(target)
        if let current, directory || current.st_mode & S_IFMT == S_IFDIR {
            // Swap preserves the displaced tree until the replacement is visible.
            guard renamex_np(temp.path, target.path, UInt32(RENAME_SWAP)) == 0 else {
                throw BackupDisk.posixError()
            }
        } else if Darwin.rename(temp.path, target.path) != 0 {
            throw BackupDisk.posixError()
        }
    }

    private nonisolated static func rollback(_ session: OverwriteBackupSession, directory: URL, force: Bool,
        bytes: FileIOByteProgressHandler?, progress: (@Sendable (Int, Int, String) -> Void)?,
        recovering: Bool = false) -> OverwriteRestoreResult {
        let counter = RestoreProgress(total: session.entries.count, handler: progress)
        var originalCount = 0
        var failureURL = URL(fileURLWithPath: session.destinationRootPath)
        do {
            let (root, cachePath) = try liveRoot(session)
            if !force {
                let changed = drift(session, root: root)
                if !changed.isEmpty {
                    return OverwriteRestoreResult(restoredOriginalCount: 0, deletedNewCount: 0,
                        failedItems: [FileIOFailureRecord(url: root, reason: "Files changed since installation. Confirm before restoring.")],
                        driftedPaths: changed)
                }
            }
            var originals: [RestoreItem] = []
            var additions: [RestoreItem] = []
            var dirs = Set(session.createdDirs)
            var seen = Set<String>()
            for entry in session.entries {
                let target = try BackupDisk.child(entry.relativePath, of: root)
                failureURL = target
                guard seen.insert(target.path).inserted else { throw BackupDisk.posixError(EINVAL) }
                if entry.wasNewFile {
                    additions.append(RestoreItem(entry: entry, snapshot: nil))
                    if !recovering && session.createdDirs.isEmpty {
                        var parts = entry.relativePath.split(separator: "/").dropLast()
                        while !parts.isEmpty {
                            dirs.insert(parts.joined(separator: "/"))
                            parts = parts.dropLast()
                        }
                    }
                } else {
                    guard let rel = entry.backupRelativePath, rel.hasPrefix("files/") else {
                        throw BackupDisk.posixError(ENOENT)
                    }
                    let source = try BackupDisk.child(rel, of: directory)
                    guard let value = try BackupDisk.info(source),
                          (value.st_mode & S_IFMT == S_IFDIR) == (entry.entryKind == .directory) else {
                        throw BackupDisk.posixError(ENOENT)
                    }
                    let size = try BackupDisk.size(source)
                    if let expected = entry.originalSize, expected != size { throw BackupDisk.posixError(EIO) }
                    originals.append(RestoreItem(entry: entry, snapshot: source))
                }
            }
            // Reject overlapping operations before starting concurrent writes.
            for target in seen {
                var parent = (target as NSString).deletingLastPathComponent
                while parent.count > root.path.count {
                    guard !seen.contains(parent) else { throw BackupDisk.posixError(EINVAL) }
                    parent = (parent as NSString).deletingLastPathComponent
                }
            }
            let cleanup = try BackupDisk.deepest(Array(dirs)).map { try BackupDisk.child($0, of: root) }
            defer { ContainerMetadataCache.shared.invalidate(path: cachePath) }
            originalCount = originals.count
            try BackupBatch.run(originals) { item in
                try restoreOriginal(item, root: root, bytes: bytes)
                counter.advance(item.entry.fileName)
            }
            if !originals.isEmpty { Darwin.sync() }
            try BackupBatch.run(additions) { item in
                let target = try BackupDisk.child(item.entry.relativePath, of: root)
                if let existing = try BackupDisk.info(target) {
                    guard existing.st_mode & S_IFMT == S_IFREG else { throw BackupDisk.posixError(EISDIR) }
                    if unlink(target.path) != 0 && errno != ENOENT { throw BackupDisk.posixError() }
                }
                counter.advance(item.entry.fileName)
            }
            for dir in cleanup {
                if rmdir(dir.path) != 0 && errno != ENOENT && errno != ENOTEMPTY && errno != EEXIST {
                    throw BackupDisk.posixError()
                }
            }
            return OverwriteRestoreResult(restoredOriginalCount: originals.count, deletedNewCount: additions.count, failedItems: [])
        } catch {
            let completed = counter.completed
            return OverwriteRestoreResult(restoredOriginalCount: min(completed, originalCount),
                deletedNewCount: max(0, completed - originalCount),
                failedItems: [FileIOFailureRecord(url: failureURL, reason: error.localizedDescription)])
        }
    }

    public func restoreSession(_ session: OverwriteBackupSession, forceOverwriteDrifted: Bool = false,
        byteProgressHandler: FileIOByteProgressHandler? = nil,
        progressHandler: (@Sendable (_ completed: Int, _ total: Int, _ fileName: String) -> Void)? = nil
    ) async -> OverwriteRestoreResult {
        await TotoWorkDirCoordinator.shared.withExclusiveAccess {
            await self.restoreLocked(session, force: forceOverwriteDrifted, bytes: byteProgressHandler, progress: progressHandler)
        }
    }

    private func restoreLocked(_ session: OverwriteBackupSession, force: Bool, bytes: FileIOByteProgressHandler?,
                               progress: (@Sendable (Int, Int, String) -> Void)?) async -> OverwriteRestoreResult {
        if session.isRestored || sessions.contains(where: { $0.id == session.id && $0.isRestored }) {
            return OverwriteRestoreResult(restoredOriginalCount: 0, deletedNewCount: 0, failedItems: [
                FileIOFailureRecord(url: URL(fileURLWithPath: session.destinationRootPath),
                                    reason: AppLanguage.current.text("overwrite.backup.already_restored"))
            ])
        }
        let dir = backupsRoot.appendingPathComponent(session.id.uuidString)
        let result = await Task.detached(priority: .userInitiated) {
            Self.rollback(session, directory: dir, force: force, bytes: bytes, progress: progress)
        }.value
        if !result.hasFailures, let index = sessions.firstIndex(where: { $0.id == session.id }) {
            sessions[index].restoredAt = Date()
            if !persistSessions() {
                return OverwriteRestoreResult(restoredOriginalCount: result.restoredOriginalCount,
                    deletedNewCount: result.deletedNewCount, failedItems: [
                        FileIOFailureRecord(url: metadataURL, reason: "Unable to save restore status")
                    ])
            }
        }
        return result
    }

    public func activeSessions(forBundleID bundleID: String) -> [OverwriteBackupSession] {
        sessions.filter { !$0.isRestored && $0.bundleID == bundleID }.sorted { $0.createdAt > $1.createdAt }
    }

    public func restoreAllActiveSessions(forBundleID bundleID: String, forceOverwriteDrifted: Bool = false,
        byteProgressHandler: FileIOByteProgressHandler? = nil,
        progressHandler: (@Sendable (_ completed: Int, _ total: Int, _ fileName: String) -> Void)? = nil
    ) async -> [OverwriteRestoreResult] {
        await TotoWorkDirCoordinator.shared.withExclusiveAccess {
            var results: [OverwriteRestoreResult] = []
            for session in await self.activeSessions(forBundleID: bundleID) {
                let result = await self.restoreLocked(session, force: forceOverwriteDrifted,
                                                      bytes: byteProgressHandler, progress: progressHandler)
                results.append(result)
                if result.hasFailures { break }
            }
            return results
        }
    }

    // Startup already holds TotoWorkDirCoordinator. Do not re-enter it from here.
    private var recovering = false
    public func recoverInterruptedTransactions() async -> [OverwriteRecoveryReport] {
        guard !recovering else { return [] }
        recovering = true
        defer { recovering = false }
        let root = backupsRoot
        let folders = await Task.detached(priority: .utility) {
            (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        }.value
        var reports: [OverwriteRecoveryReport] = []
        for folder in folders {
            guard let id = UUID(uuidString: folder.lastPathComponent), !activeRecorderIDs.contains(id.uuidString),
                  let info = try? BackupDisk.info(folder), info.st_mode & S_IFMT == S_IFDIR else { continue }
            let url = folder.appendingPathComponent(BackupDisk.journalName)
            var st = stat()
            guard lstat(url.path, &st) == 0, st.st_mode & S_IFMT == S_IFREG else { continue }
            var name = ""
            var outcome = "failed"
            var restored = 0
            var deleted = 0
            do {
                let journal = try await Task.detached(priority: .utility) {
                    try JSONDecoder().decode(BackupJournal.self, from: Data(contentsOf: url))
                }.value
                guard journal.sessionID == id else { throw BackupDisk.posixError(EINVAL) }
                name = journal.patchName
                switch journal.state {
                case .preparing, .committed:
                    if journal.state == .committed, let pending = journal.finalizedSession,
                       !pending.entries.isEmpty, !sessions.contains(where: { $0.id == id }) {
                        guard pending.id == id else { throw BackupDisk.posixError(EINVAL) }
                        await saveSessionAsync(pending)
                        guard sessions.contains(where: { $0.id == id }) else { throw BackupDisk.posixError(EIO) }
                    }
                    outcome = "cleaned"
                case .applying:
                    let session = OverwriteBackupSession(id: id, patchName: name, bundleID: journal.bundleID,
                        appName: journal.appName, targetSubfolder: journal.targetSubfolder,
                        destinationRootPath: journal.destinationRootPath, entries: journal.entries,
                        totalBackupBytes: 0, createdDirs: journal.createdDirs)
                    let result = await Task.detached(priority: .userInitiated) {
                        Self.rollback(session, directory: folder, force: true, bytes: nil, progress: nil, recovering: true)
                    }.value
                    restored = result.restoredOriginalCount
                    deleted = result.deletedNewCount
                    if !result.hasFailures { outcome = "rolled_back" }
                }
                if outcome != "failed" {
                    if fileManager.fileExists(atPath: url.path) { try fileManager.removeItem(at: url) }
                    if !sessions.contains(where: { $0.id == id }) {
                        _ = await Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: folder) }.value
                    }
                }
            } catch {
                outcome = "failed"
                log("overwrite-backup: recovery \(id) failed: \(error.localizedDescription)")
            }
            reports.append(OverwriteRecoveryReport(sessionID: id, patchName: name, outcome: outcome,
                                                    restoredCount: restored, deletedCount: deleted))
        }
        return reports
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
        let snapshot = sessions
        let url = metadataURL
        return persistenceQueue.sync { Self.writeSessions(snapshot, to: url) }
    }

    private nonisolated static func writeSessions(_ snapshot: [OverwriteBackupSession], to url: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try BackupDisk.write(JSONEncoder().encode(snapshot), to: url, flush: true)
            return true
        } catch {
            log("overwrite-backup: failed to persist sessions.json: \(error.localizedDescription)")
            return false
        }
    }

    private func pruneOrphanedBackupDirectories() {
        Self.prune(root: backupsRoot, keeping: Set(sessions.map { $0.id.uuidString }).union(activeRecorderIDs))
    }

    private nonisolated static func prune(root: URL, keeping ids: Set<String>) {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
        for child in children where UUID(uuidString: child.lastPathComponent) != nil && !ids.contains(child.lastPathComponent) {
            guard let value = try? BackupDisk.info(child), value.st_mode & S_IFMT == S_IFDIR else { continue }
            var st = stat()
            guard lstat(child.appendingPathComponent(BackupDisk.journalName).path, &st) != 0, errno == ENOENT else { continue }
            try? fm.removeItem(at: child)
        }
    }
}

import Darwin
import Foundation

public enum TotoRecoverOutcome: String, Equatable, Sendable {
    case none
    case cleaned
    case rolledBack = "rolled_back"
    case finalized
}

public typealias TotoContainerAccessGrantor = (_ containerPath: String, _ requireWrite: Bool) -> Int64
public typealias TotoFileMover = (_ source: URL, _ destination: URL) throws -> Void
public typealias TotoAvailableFreeBytesProvider = (_ url: URL) -> UInt64?
public typealias TotoSameVolumeChecker = (_ workDir: URL, _ destRoot: URL) -> Bool

public struct TotoInstallBackupItem: Sendable {
    public let relativePath: String
    public let backupURL: URL
    public let originalSize: Int64?
    public let writtenSize: Int64

    public init(relativePath: String, backupURL: URL, originalSize: Int64?, writtenSize: Int64) {
        self.relativePath = relativePath
        self.backupURL = backupURL
        self.originalSize = originalSize
        self.writtenSize = writtenSize
    }
}

public struct TotoInstallCreatedItem: Sendable {
    public let relativePath: String
    public let writtenSize: Int64

    public init(relativePath: String, writtenSize: Int64) {
        self.relativePath = relativePath
        self.writtenSize = writtenSize
    }
}

public struct TotoInstallBackupRecord: Sendable {
    public let anchorBase: URL
    public let rootAnchor: TotoRootAnchor
    public let replacedFiles: [TotoInstallBackupItem]
    public let createdFiles: [TotoInstallCreatedItem]
    public let createdDirs: [String]

    public init(
        anchorBase: URL,
        rootAnchor: TotoRootAnchor,
        replacedFiles: [TotoInstallBackupItem],
        createdFiles: [TotoInstallCreatedItem],
        createdDirs: [String] = []
    ) {
        self.anchorBase = anchorBase
        self.rootAnchor = rootAnchor
        self.replacedFiles = replacedFiles
        self.createdFiles = createdFiles
        self.createdDirs = createdDirs
    }
}

/// Bộ cài đặt `.toto` v1 (Phương án B+):
/// - Toàn bộ logic staging / backup / journal / rollback tuân thủ Mục 10 của `TOTO_SPEC_v1.md`.
/// - Mọi thao tác chạm tới container của app đích đều đi qua `ContainerStore.grantContainerAccess`.
public enum TotoInstaller {
    private static let journalFilename = "install_journal.json"
    private static let freeSpaceMarginBytes: UInt64 = 16 * 1024 * 1024

    public static let defaultGrantAccess: TotoContainerAccessGrantor = { path, requireWrite in
        let candidates = accessProbePaths(for: path, requireWrite: requireWrite)
        for candidate in candidates {
            if SandboxGrantRouter.verifyAccess(path: candidate, requireWrite: requireWrite) == 0 {
                return resolveAccess(grantHandle: -1, verifiedOK: true)
            }
        }

        for candidate in candidates {
            _ = ContainerStore.ensureContainerAccess(for: candidate, requireWrite: requireWrite)
            let h = ContainerStore.grantContainerAccess(candidate, requireWrite: requireWrite)
            if h >= 0 {
                return resolveAccess(grantHandle: h, verifiedOK: true)
            }
            if SandboxGrantRouter.verifyAccess(path: candidate, requireWrite: requireWrite) == 0 {
                return resolveAccess(grantHandle: h, verifiedOK: true)
            }
        }
        return resolveAccess(grantHandle: -1, verifiedOK: false)
    }

    /// Trả về danh sách đường dẫn ứng viên để kiểm tra/xin quyền ghi container.
    /// Trên iOS, thư mục gốc `<UUID>` của app container có thể từ chối `W_OK` ở tầng POSIX/MAC
    /// dù đã có lease `MCMActivateContainerPath`, trong khi `Documents` / `Library` bên trong ghi được.
    public static func accessProbePaths(for path: String, requireWrite: Bool) -> [String] {
        guard requireWrite else { return [path] }
        let fm = FileManager.default
        var paths = [path]
        for sub in ["Documents", "Library"] {
            let child = (path as NSString).appendingPathComponent(sub)
            if child != path, fm.fileExists(atPath: child) {
                paths.append(child)
            }
        }
        return paths
    }

    public static func resolveAccess(grantHandle: Int64, verifiedOK: Bool) -> Int64 {
        if grantHandle >= 0 {
            return grantHandle
        }
        return verifiedOK ? 0 : -1
    }

    public static let defaultAvailableFreeBytes: TotoAvailableFreeBytesProvider = { url in
        availableFreeBytes(at: url)
    }

    public static let defaultSameVolume: TotoSameVolumeChecker = { a, b in
        var stA = stat()
        var stB = stat()
        if stat(a.path, &stA) == 0, stat(b.path, &stB) == 0 {
            return stA.st_dev == stB.st_dev
        }
        let idA = try? a.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        let idB = try? b.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        if let idA, let idB {
            return idA.isEqual(idB)
        }
        return true
    }

    private struct InstallJournal: Codable {
        let state: String
        let destRoot: String?
        let base: String?
        let replaceDirs: [String]?
        let replacedExistingDirs: [String]?
        let backups: [String]?
        let createdFiles: [String]?
        let createdDirs: [String]?
    }

    public static let defaultMoveFile: TotoFileMover = { source, destination in
        try moveStagedFile(source, destination, synchronize: true)
    }

    private static func moveStagedFile(_ source: URL, _ destination: URL, synchronize: Bool) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)

        // Bảo toàn quyền truy cập & FileProtection của container game trước khi rename từ staging Totorox
        var preservedMode: mode_t = 0o644
        var dstStat = stat()
        let dstExisted = (lstat(destination.path, &dstStat) == 0)
        if dstExisted {
            let existingPerms = dstStat.st_mode & 0o7777
            if existingPerms != 0 {
                preservedMode = existingPerms | mode_t(S_IWUSR)
            }
        }
        let targetProtection: FileProtectionType = dstExisted
            ? (((try? fm.attributesOfItem(atPath: destination.path))?[.protectionKey] as? FileProtectionType) ?? .none)
            : .none
        _ = chmod(source.path, preservedMode)
        try? fm.setAttributes([.protectionKey: targetProtection], ofItemAtPath: source.path)
        let sfd = synchronize ? open(source.path, O_RDONLY) : -1
        if sfd >= 0 {
            _ = fsync(sfd)
            close(sfd)
        }

        if Darwin.rename(source.path, destination.path) == 0 {
            return
        }
        let err = errno
        if !shouldFallbackCopyAfterRenameFailure(errnoCode: err) {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err), userInfo: [
                NSLocalizedDescriptionKey: "rename failed: \(String(cString: strerror(err)))"
            ])
        }
        let tmp = destination.deletingLastPathComponent().appendingPathComponent(".toto-\(UUID().uuidString).tmp")
        do {
            try fm.copyItem(at: source, to: tmp)
            _ = chmod(tmp.path, preservedMode)
            try? fm.setAttributes([.protectionKey: targetProtection], ofItemAtPath: tmp.path)
            let tfd = synchronize ? open(tmp.path, O_RDONLY) : -1
            if tfd >= 0 {
                _ = fsync(tfd)
                close(tfd)
            }
            if Darwin.rename(tmp.path, destination.path) != 0 {
                let err2 = errno
                try? fm.removeItem(at: tmp)
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(err2), userInfo: [
                    NSLocalizedDescriptionKey: "cross-volume replace failed: \(String(cString: strerror(err2)))"
                ])
            }
        } catch {
            try? fm.removeItem(at: tmp)
            throw error
        }
        try fm.removeItem(at: source)
    }

    public static func shouldFallbackCopyAfterRenameFailure(errnoCode: Int32) -> Bool {
        errnoCode == EXDEV || errnoCode == EPERM || errnoCode == EACCES
    }

    // MARK: - Journal & Filesystem Helpers

    private static func writeJournal(_ journal: InstallJournal, in workDir: URL) throws {
        let fm = FileManager.default
        let tmpURL = workDir.appendingPathComponent(journalFilename + ".tmp")
        let finalURL = workDir.appendingPathComponent(journalFilename)
        let data = try JSONEncoder().encode(journal)
        try? fm.removeItem(at: tmpURL)
        fm.createFile(atPath: tmpURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: tmpURL)
        do {
            try handle.write(contentsOf: data)
            try handle.synchronize()
            try handle.close()
        } catch {
            try? handle.close()
            try? fm.removeItem(at: tmpURL)
            throw error
        }
        if Darwin.rename(tmpURL.path, finalURL.path) != 0 {
            let err = errno
            try? fm.removeItem(at: tmpURL)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err), userInfo: [
                NSLocalizedDescriptionKey: "journal rename failed: \(String(cString: strerror(err)))"
            ])
        }
    }

    private static func readJournal(in workDir: URL) throws -> InstallJournal? {
        let url = workDir.appendingPathComponent(journalFilename)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
            return try JSONDecoder().decode(InstallJournal.self, from: data)
        } catch {
            throw TotoError(.badJournal, "corrupted install_journal.json: \(error.localizedDescription)")
        }
    }

    private static func cleanup(workDir: URL) {
        let fm = FileManager.default
        try? fm.removeItem(at: workDir.appendingPathComponent("staging"))
        try? fm.removeItem(at: workDir.appendingPathComponent("backup"))
        try? fm.removeItem(at: workDir.appendingPathComponent(journalFilename))
        try? fm.removeItem(at: workDir.appendingPathComponent(journalFilename + ".tmp"))
    }

    private static func isInside(_ rel: String, dirs: [String]) -> Bool {
        dirs.contains { rel == $0 || rel.hasPrefix($0 + "/") }
    }

    private static func baseURL(for reader: TotoReader, destRoot: URL) -> URL {
        reader.manifest.target.rootAnchor.baseURL(inside: destRoot)
    }

    private static func regularFileByteSize(at url: URL) -> Int64? {
        var st = stat()
        guard lstat(url.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
            return nil
        }
        return st.st_size >= 0 ? Int64(st.st_size) : 0
    }

    private static func collectRegularFiles(under rootDir: URL, relativePrefix: String) -> [(relativePath: String, url: URL)] {
        var st = stat()
        guard lstat(rootDir.path, &st) == 0 else { return [] }
        if (st.st_mode & S_IFMT) != S_IFDIR {
            return [(relativePrefix, rootDir)]
        }
        var results: [(String, URL)] = []
        let children = (try? FileManager.default.contentsOfDirectory(atPath: rootDir.path)) ?? []
        for name in children.sorted() {
            let childURL = rootDir.appendingPathComponent(name)
            let childRel = relativePrefix.isEmpty ? name : "\(relativePrefix)/\(name)"
            results.append(contentsOf: collectRegularFiles(under: childURL, relativePrefix: childRel))
        }
        return results
    }

    private static func collectBackupRecord(
        base: URL,
        rootAnchor: TotoRootAnchor,
        backupDir: URL,
        replaceDirs: [String],
        backups: [String],
        createdFiles: [String],
        writtenFiles: [String],
        createdDirs: [String]
    ) -> TotoInstallBackupRecord {
        var replacedItems: [TotoInstallBackupItem] = []
        var replacedPaths = Set<String>()

        func appendReplaced(relPath: String, backupURL: URL) {
            guard !replacedPaths.contains(relPath) else { return }
            replacedPaths.insert(relPath)
            let origSz = regularFileByteSize(at: backupURL)
            let targetURL = base.appendingPathComponent(relPath, isDirectory: false)
            let writtenSz = regularFileByteSize(at: targetURL) ?? 0
            replacedItems.append(
                TotoInstallBackupItem(
                    relativePath: relPath,
                    backupURL: backupURL,
                    originalSize: origSz,
                    writtenSize: writtenSz
                )
            )
        }

        for dirRel in replaceDirs {
            if let replaceRoot = try? TotoValidator.safeJoin(base: backupDir.appendingPathComponent("replace"), relativePath: dirRel) {
                for entry in collectRegularFiles(under: replaceRoot, relativePrefix: dirRel) {
                    appendReplaced(relPath: entry.relativePath, backupURL: entry.url)
                }
            }
        }

        for rel in backups {
            if let fileBackup = try? TotoValidator.safeJoin(base: backupDir.appendingPathComponent("files"), relativePath: rel) {
                for entry in collectRegularFiles(under: fileBackup, relativePrefix: rel) {
                    appendReplaced(relPath: entry.relativePath, backupURL: entry.url)
                }
            }
        }

        var createdItems: [TotoInstallCreatedItem] = []
        var createdPaths = Set<String>()
        func appendCreated(relPath: String) {
            guard !replacedPaths.contains(relPath), !createdPaths.contains(relPath) else { return }
            createdPaths.insert(relPath)
            let targetURL = base.appendingPathComponent(relPath, isDirectory: false)
            createdItems.append(
                TotoInstallCreatedItem(
                    relativePath: relPath,
                    writtenSize: regularFileByteSize(at: targetURL) ?? 0
                )
            )
        }

        for rel in createdFiles {
            appendCreated(relPath: rel)
        }
        for rel in writtenFiles where isInside(rel, dirs: replaceDirs) {
            appendCreated(relPath: rel)
        }

        return TotoInstallBackupRecord(
            anchorBase: base,
            rootAnchor: rootAnchor,
            replacedFiles: replacedItems,
            createdFiles: createdItems,
            createdDirs: createdDirs
        )
    }

    private static func availableFreeBytes(at url: URL) -> UInt64? {
        if let vals = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]) {
            if let important = vals.volumeAvailableCapacityForImportantUsage, important > 0 {
                return UInt64(important)
            }
            if let cap = vals.volumeAvailableCapacity, cap > 0 {
                return UInt64(cap)
            }
        }
        if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: url.path),
           let num = attrs[.systemFreeSize] as? NSNumber {
            return num.uint64Value
        }
        return nil
    }

    private static func copyItemEnsuringParent(from src: URL, to dst: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
        if lexists(dst) {
            try fm.removeItem(at: dst)
        }
        var info = stat()
        guard lstat(src.path, &info) == 0, info.st_mode & S_IFMT != S_IFLNK else {
            throw TotoError(.accessDenied, "Invalid snapshot source")
        }
        if Darwin.clonefile(src.path, dst.path, 0) != 0 {
            try fm.copyItem(at: src, to: dst)
        }
    }

    private static func lexists(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0
    }

    /// Kiểm tra tồn tại nghiêm ngặt: CHỈ trả `false` khi chắc chắn `ENOENT` (hoặc `ENOTDIR`).
    /// Nếu gặp `EACCES`/`EPERM`/lỗi sandbox khác sẽ ném lỗi ngay thay vì nhầm file gốc là file mới tạo
    /// (tránh lỗi rollback xóa nhầm file Stock của game!).
    private static func strictExists(_ url: URL) throws -> Bool {
        var st = stat()
        errno = 0
        if lstat(url.path, &st) == 0 {
            return true
        }
        let err = errno
        if err == ENOENT || err == ENOTDIR {
            return false
        }
        throw TotoError(.accessDenied, "lstat failed for '\(url.lastPathComponent)': \(String(cString: strerror(err)))")
    }

    private static func removeItemIfExists(at url: URL) throws {
        var st = stat()
        if lstat(url.path, &st) != 0 {
            if errno == ENOENT { return }
            let err = errno
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err), userInfo: [
                NSLocalizedDescriptionKey: "lstat failed for \(url.lastPathComponent): \(String(cString: strerror(err)))"
            ])
        }
        do {
            try FileManager.default.removeItem(at: url)
        } catch let nsErr as NSError where nsErr.domain == NSCocoaErrorDomain && nsErr.code == NSFileNoSuchFileError {
            return
        }
    }

    private static func checkedAdd(_ a: UInt64, _ b: UInt64) throws -> UInt64 {
        let (sum, overflow) = a.addingReportingOverflow(b)
        guard !overflow else {
            throw TotoError(.noSpace, "required disk space overflows UInt64")
        }
        return sum
    }

    private static func treeSize(at url: URL) -> UInt64 {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return 0 }
        if (st.st_mode & S_IFMT) != S_IFDIR {
            return st.st_size > 0 ? UInt64(st.st_size) : 0
        }
        var total: UInt64 = 0
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: url.path) else {
            return 0
        }
        for name in entries {
            let childSz = treeSize(at: url.appendingPathComponent(name))
            let (next, overflow) = total.addingReportingOverflow(childSz)
            total = overflow ? UInt64.max : next
        }
        return total
    }

    // MARK: - Public Install & Recover (Spec Section 10)

    /// Chạy lúc mở app: dọn dẹp hoặc rollback bản cài bị ngắt giữa chừng.
    @discardableResult
    public static func recover(
        workDir: URL,
        grantAccess: TotoContainerAccessGrantor = defaultGrantAccess
    ) throws -> TotoRecoverOutcome {
        let fm = FileManager.default
        let resolvedWork = workDir.standardizedFileURL
        guard let journal = try readJournal(in: resolvedWork) else {
            try? fm.removeItem(at: resolvedWork.appendingPathComponent("staging"))
            try? fm.removeItem(at: resolvedWork.appendingPathComponent("backup"))
            return .none
        }

        switch journal.state {
        case "staging":
            cleanup(workDir: resolvedWork)
            return .cleaned
        case "committed":
            cleanup(workDir: resolvedWork)
            return .finalized
        case "applying":
            break
        default:
            throw TotoError(.badJournal, "unknown journal state '\(journal.state)'")
        }

        guard let basePath = journal.base else {
            throw TotoError(.badJournal, "missing base path in applying journal")
        }
        let grantTarget = journal.destRoot ?? basePath
        guard grantAccess(grantTarget, true) >= 0 else {
            throw TotoError(.accessDenied, "cannot obtain write access to restore destination container")
        }

        let base = URL(fileURLWithPath: basePath)
        let backup = resolvedWork.appendingPathComponent("backup")
        let mustRestoreDirs = Set(journal.replacedExistingDirs ?? [])
        let unknownOriginalDirState = (journal.replacedExistingDirs == nil)

        // Validate all required backup entries BEFORE removing any live targets.
        var replacePlan: [(rel: String, tgt: URL, src: URL, backupExists: Bool)] = []
        for rel in (journal.replaceDirs ?? []) {
            let tgt = try TotoValidator.safeJoin(base: base, relativePath: rel)
            let src = try TotoValidator.safeJoin(base: backup.appendingPathComponent("replace"), relativePath: rel)
            let backupExists = lexists(src)
            if (mustRestoreDirs.contains(rel) || (unknownOriginalDirState && lexists(tgt))) && !backupExists {
                throw TotoError(.badJournal, "missing replace directory backup for '\(rel)'")
            }
            replacePlan.append((rel, tgt, src, backupExists))
        }

        var fileRestorePlan: [(rel: String, tgt: URL, src: URL)] = []
        for rel in (journal.backups ?? []) {
            let tgt = try TotoValidator.safeJoin(base: base, relativePath: rel)
            let src = try TotoValidator.safeJoin(base: backup.appendingPathComponent("files"), relativePath: rel)
            guard lexists(src) else {
                throw TotoError(.badJournal, "missing backup item for '\(rel)'")
            }
            fileRestorePlan.append((rel, tgt, src))
        }

        for item in replacePlan {
            try removeItemIfExists(at: item.tgt)
            if item.backupExists {
                try copyItemEnsuringParent(from: item.src, to: item.tgt)
            }
        }

        for item in fileRestorePlan {
            try removeItemIfExists(at: item.tgt)
            try copyItemEnsuringParent(from: item.src, to: item.tgt)
        }

        for rel in (journal.createdFiles ?? []) {
            let tgt = try TotoValidator.safeJoin(base: base, relativePath: rel)
            try removeItemIfExists(at: tgt)
        }

        // Xóa các thư mục mới tạo (từ sâu nhất lên nông nhất, chỉ xóa nếu rỗng).
        for rel in (journal.createdDirs ?? []) {
            let tgt = try TotoValidator.safeJoin(base: base, relativePath: rel)
            _ = Darwin.rmdir(tgt.path)
        }

        cleanup(workDir: resolvedWork)
        return .rolledBack
    }

    /// Cài đặt gói `.toto` qua staging -> backup -> applying -> committed.
    public static func install(
        reader: TotoReader,
        destRoot: URL,
        workDir: URL,
        grantAccess: TotoContainerAccessGrantor = defaultGrantAccess,
        moveFile: TotoFileMover? = nil,
        freeBytesProvider: TotoAvailableFreeBytesProvider = defaultAvailableFreeBytes,
        sameVolumeChecker: TotoSameVolumeChecker = defaultSameVolume,
        onCommittedBackup: ((TotoInstallBackupRecord) -> Void)? = nil,
        onPostCommitAdoptBackup: ((TotoInstallBackupRecord) -> Void)? = nil
    ) throws {
        let fm = FileManager.default
        let resolvedDest = destRoot.standardizedFileURL
        let resolvedWork = workDir.standardizedFileURL
        try fm.createDirectory(at: resolvedWork, withIntermediateDirectories: true)

        if fm.fileExists(atPath: resolvedWork.appendingPathComponent(journalFilename).path) {
            throw TotoError(.recoverNeeded, "a previous install was not recovered; call recover() first")
        }

        let base = baseURL(for: reader, destRoot: resolvedDest)
        let replaceDirs = reader.manifest.target.replaceDirs
        guard grantAccess(resolvedDest.path, true) >= 0 else {
            throw TotoError(.accessDenied, "cannot obtain write access to destination container")
        }

        var backupEstimate: UInt64 = 0
        for rel in replaceDirs {
            let tgt = try TotoValidator.safeJoin(base: base, relativePath: rel)
            backupEstimate = try checkedAdd(backupEstimate, treeSize(at: tgt))
        }
        for entry in reader.entries where (entry.op == .put || entry.op == .delete) && !isInside(entry.path, dirs: replaceDirs) {
            let tgt = try TotoValidator.safeJoin(base: base, relativePath: entry.path)
            backupEstimate = try checkedAdd(backupEstimate, treeSize(at: tgt))
        }

        let neededWork = try checkedAdd(try checkedAdd(reader.totalRawSize, backupEstimate), freeSpaceMarginBytes)
        if let freeBytes = freeBytesProvider(resolvedWork), freeBytes < neededWork {
            throw TotoError(.noSpace, "not enough free disk space")
        }
        if !sameVolumeChecker(resolvedWork, resolvedDest) {
            let neededDest = try checkedAdd(reader.totalRawSize, freeSpaceMarginBytes)
            if let destFree = freeBytesProvider(resolvedDest), destFree < neededDest {
                throw TotoError(.noSpace, "not enough free disk space on destination volume")
            }
        }

        let staging = resolvedWork.appendingPathComponent("staging")
        let backup = resolvedWork.appendingPathComponent("backup")

        try writeJournal(
            InstallJournal(state: "staging", destRoot: nil, base: nil, replaceDirs: nil, replacedExistingDirs: nil, backups: nil, createdFiles: nil, createdDirs: nil),
            in: resolvedWork
        )

        do {
            let res = try reader.extract(to: staging)

            // Tự động đồng bộ RVer theo bản gốc trên thiết bị nếu lệch hotfix (VD mod .15 cài lên game .16+)
            _ = AovRVerSyncEngine.rebaseStagedRVerIfNeeded(
                stagingRoot: staging,
                targetBaseRoot: base,
                stagedRelativePaths: res.files
            )

            let touched = (res.files + res.deletes).filter { !isInside($0, dirs: replaceDirs) }
            var replacedExistingDirs: [String] = []
            var backups: [String] = []
            var createdFiles: [String] = []
            var createdDirsSet: Set<String> = []

            for rel in replaceDirs {
                let tgt = try TotoValidator.safeJoin(base: base, relativePath: rel)
                if try strictExists(tgt) {
                    let dst = try TotoValidator.safeJoin(base: backup.appendingPathComponent("replace"), relativePath: rel)
                    try copyItemEnsuringParent(from: tgt, to: dst)
                    replacedExistingDirs.append(rel)
                }
            }

            struct CopyPair: Sendable {
                let source: URL
                let destination: URL
            }
            var backedUpSet = Set<String>()
            var copies: [CopyPair] = []
            for rel in touched {
                let tgt = try TotoValidator.safeJoin(base: base, relativePath: rel)
                if try strictExists(tgt) {
                    let dst = try TotoValidator.safeJoin(base: backup.appendingPathComponent("files"), relativePath: rel)
                    copies.append(CopyPair(source: tgt, destination: dst))
                    backups.append(rel)
                    backedUpSet.insert(rel)
                }
            }

            try BackupBatch.run(copies) { pair in
                try copyItemEnsuringParent(from: pair.source, to: pair.destination)
            }

            for rel in res.files where !isInside(rel, dirs: replaceDirs) {
                if !backedUpSet.contains(rel) {
                    let tgt = try TotoValidator.safeJoin(base: base, relativePath: rel)
                    if !(try strictExists(tgt)) {
                        createdFiles.append(rel)
                    }
                }
            }

            var dirCandidates = Set(res.mkdirs)
            for fileRel in res.files {
                if let slashIdx = fileRel.lastIndex(of: "/") {
                    dirCandidates.insert(String(fileRel[..<slashIdx]))
                }
            }
            for candidate in dirCandidates {
                var cur = candidate
                while !cur.isEmpty {
                    let tgt = try TotoValidator.safeJoin(base: base, relativePath: cur)
                    if lexists(tgt) || isInside(cur, dirs: replaceDirs) {
                        break
                    }
                    createdDirsSet.insert(cur)
                    if let slash = cur.lastIndex(of: "/") {
                        cur = String(cur[..<slash])
                    } else {
                        cur = ""
                    }
                }
            }

            let createdDirs = createdDirsSet.sorted { a, b in
                let da = a.filter { $0 == "/" }.count
                let db = b.filter { $0 == "/" }.count
                if da != db { return da > db }
                return a < b
            }

            try writeJournal(
                InstallJournal(
                    state: "applying",
                    destRoot: resolvedDest.path,
                    base: base.path,
                    replaceDirs: replaceDirs,
                    replacedExistingDirs: replacedExistingDirs,
                    backups: backups,
                    createdFiles: createdFiles,
                    createdDirs: createdDirs
                ),
                in: resolvedWork
            )

            // Áp dụng từng bước vào app đích
            for rel in replaceDirs {
                let tgt = try TotoValidator.safeJoin(base: base, relativePath: rel)
                try removeItemIfExists(at: tgt)
            }
            for rel in res.deletes {
                let tgt = try TotoValidator.safeJoin(base: base, relativePath: rel)
                try removeItemIfExists(at: tgt)
            }
            for rel in res.mkdirs {
                let tgt = try TotoValidator.safeJoin(base: base, relativePath: rel)
                try fm.createDirectory(at: tgt, withIntermediateDirectories: true)
            }
            if let moveFile {
                // Injected movers may maintain mutable state and depend on entry order.
                for rel in res.files {
                    try moveFile(TotoValidator.safeJoin(base: staging, relativePath: rel),
                                 TotoValidator.safeJoin(base: base, relativePath: rel))
                }
            } else {
                try BackupBatch.run(res.files) { rel in
                    let src = try TotoValidator.safeJoin(base: staging, relativePath: rel)
                    let dst = try TotoValidator.safeJoin(base: base, relativePath: rel)
                    try moveStagedFile(src, dst, synchronize: false)
                }
                Darwin.sync()
            }

            var postCommitRecord: TotoInstallBackupRecord?
            if onCommittedBackup != nil || onPostCommitAdoptBackup != nil {
                let record = collectBackupRecord(
                    base: base,
                    rootAnchor: reader.manifest.target.rootAnchor,
                    backupDir: backup,
                    replaceDirs: replaceDirs,
                    backups: backups,
                    createdFiles: createdFiles,
                    writtenFiles: res.files,
                    createdDirs: createdDirs
                )
                postCommitRecord = record
                onCommittedBackup?(record)
            }

            try writeJournal(
                InstallJournal(state: "committed", destRoot: nil, base: nil, replaceDirs: nil, replacedExistingDirs: nil, backups: nil, createdFiles: nil, createdDirs: nil),
                in: resolvedWork
            )
            if let postCommitRecord { onPostCommitAdoptBackup?(postCommitRecord) }
        } catch {
            if let j = try? readJournal(in: resolvedWork), j.state == "applying" {
                _ = try? recover(workDir: resolvedWork, grantAccess: grantAccess)
            } else {
                cleanup(workDir: resolvedWork)
            }
            throw error
        }

        cleanup(workDir: resolvedWork)
    }
}

// The barrier waits for all workers, including after an error, before rollback can start.
enum BackupBatch {
    private final class Failure: @unchecked Sendable {
        private let lock = NSLock()
        private var first: Error?
        var error: Error? {
            lock.lock()
            defer { lock.unlock() }
            return first
        }
        func capture(_ error: Error) {
            lock.lock()
            defer { lock.unlock() }
            if first == nil { first = error }
        }
    }

    static func run<T: Sendable>(_ items: [T], operation: @Sendable (T) throws -> Void) throws {
        guard items.count > 1 else {
            if let only = items.first { try operation(only) }
            return
        }
        let failure = Failure()
        let workers = min(items.count, 4)
        DispatchQueue.concurrentPerform(iterations: workers) { worker in
            for index in stride(from: worker, to: items.count, by: workers) {
                if failure.error != nil { return }
                do { try operation(items[index]) }
                catch { failure.capture(error); return }
            }
        }
        if let error = failure.error { throw error }
    }
}

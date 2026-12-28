import Foundation
import Darwin
#if canImport(UIKit)
import UIKit
#endif

public final class FileIOBackgroundTaskGuard: @unchecked Sendable {
    private let name: String
    private let onExpire: (@Sendable () -> Void)?
#if canImport(UIKit)
    @MainActor private static var activeTaskCount: Int = 0
    @MainActor private static var previousIdleTimerDisabled: Bool = false
    @MainActor private var taskID: UIBackgroundTaskIdentifier = .invalid
    @MainActor private var isActive: Bool = false
#endif

    public init(name: String, onExpire: (@Sendable () -> Void)? = nil) {
        self.name = name
        self.onExpire = onExpire
    }

    @MainActor
    public func begin() {
#if canImport(UIKit)
        guard !isActive else { return }
        isActive = true
        if Self.activeTaskCount == 0 {
            Self.previousIdleTimerDisabled = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
        }
        Self.activeTaskCount += 1
        taskID = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleExpiration()
            }
        }
#endif
    }

    @MainActor
    private func handleExpiration() {
        onExpire?()
        end()
    }

    @MainActor
    public func end() {
#if canImport(UIKit)
        guard isActive else { return }
        isActive = false
        Self.activeTaskCount = max(0, Self.activeTaskCount - 1)
        if Self.activeTaskCount == 0 {
            UIApplication.shared.isIdleTimerDisabled = Self.previousIdleTimerDisabled
        }
        let current = taskID
        taskID = .invalid
        if current != .invalid {
            UIApplication.shared.endBackgroundTask(current)
        }
#endif
    }
}

public enum FileIOConflictKind: Equatable, Sendable {
    case fileExists
    case fileOverwritingFolder
    case folderOverwritingFile
}

public enum FileIOConflictResolution: Equatable, Sendable {
    case replace
    case skip
    case replaceAll
    case cancel
}

public typealias FileIOConflictResolver = @Sendable (
    _ sourceURL: URL,
    _ destinationURL: URL,
    _ conflict: FileIOConflictKind
) async -> FileIOConflictResolution

public struct FileIOFailureRecord: Equatable, Sendable {
    public let url: URL
    public let reason: String

    public init(url: URL, reason: String) {
        self.url = url
        self.reason = reason
    }
}

public enum FileIOMergePolicy: String, CaseIterable, Equatable, Sendable {
    case mergeOverwrite
    case skipExisting
    case smartSync
    case cleanReplace
}

public struct FileIOPreflightSummary: Equatable, Sendable {
    public let totalFiles: Int
    public let newFiles: Int
    public let overwriteFiles: Int
    public let unchangedFiles: Int
    public let totalSourceBytes: Int64
    public let estimatedBackupBytes: Int64

    public init(
        totalFiles: Int,
        newFiles: Int,
        overwriteFiles: Int,
        unchangedFiles: Int,
        totalSourceBytes: Int64,
        estimatedBackupBytes: Int64
    ) {
        self.totalFiles = totalFiles
        self.newFiles = newFiles
        self.overwriteFiles = overwriteFiles
        self.unchangedFiles = unchangedFiles
        self.totalSourceBytes = totalSourceBytes
        self.estimatedBackupBytes = estimatedBackupBytes
    }
}

public typealias FileIOBeforeWriteItemHandler = @Sendable (
    _ destinationURL: URL,
    _ existedBefore: Bool,
    _ existingIsDirectory: Bool
) throws -> Void

public struct FileIOResult: Equatable, Sendable {
    public var succeeded: [URL]
    public var failed: [FileIOFailureRecord]
    public var skipped: [URL]
    public var skippedUnchanged: [URL]
    public var isCancelled: Bool

    public init(
        succeeded: [URL] = [],
        failed: [FileIOFailureRecord] = [],
        skipped: [URL] = [],
        skippedUnchanged: [URL] = [],
        isCancelled: Bool = false
    ) {
        self.succeeded = succeeded
        self.failed = failed
        self.skipped = skipped
        self.skippedUnchanged = skippedUnchanged
        self.isCancelled = isCancelled
    }
}

public enum FileIOEngineError: Error, Equatable, LocalizedError {
    case symbolicLinkUnsupported
    case invalidDestination
    case backupPreparationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .symbolicLinkUnsupported: return AppLanguage.current.text("error.filemanager.symlink_unsupported")
        case .invalidDestination: return AppLanguage.current.text("error.fileio.invalid_destination")
        case .backupPreparationFailed(let reason): return reason
        }
    }
}

private final class FileIOCancellationState: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled || Task.isCancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}

private final class FileIOConflictSession: @unchecked Sendable {
    private let lock = NSLock()
    private var _shouldReplaceAllConflicts = false

    var shouldReplaceAllConflicts: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _shouldReplaceAllConflicts
    }

    func enableReplaceAll() {
        lock.lock()
        _shouldReplaceAllConflicts = true
        lock.unlock()
    }
}

private final class FileIOBatchContext: @unchecked Sendable {
    let bufferSize: Int = 1_024 * 1_024
    let syncEachFile: Bool
    private let lock = NSLock()
    private let maxPooledBuffers = 6
    private var bufferPool: [UnsafeMutablePointer<UInt8>] = []
    private var createdDirectories = Set<String>()
    private var verifiedSafeAncestors = Set<String>()
    private var verifiedReadPaths = Set<String>()
    private var verifiedWritePaths = Set<String>()

    init(syncEachFile: Bool = false) {
        self.syncEachFile = syncEachFile
    }

    deinit {
        lock.lock()
        let remaining = bufferPool
        bufferPool.removeAll()
        lock.unlock()
        for ptr in remaining {
            ptr.deallocate()
        }
    }

    func acquireBuffer() -> UnsafeMutablePointer<UInt8> {
        lock.lock()
        if let reused = bufferPool.popLast() {
            lock.unlock()
            return reused
        }
        lock.unlock()
        return UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
    }

    func releaseBuffer(_ ptr: UnsafeMutablePointer<UInt8>) {
        lock.lock()
        if bufferPool.count < maxPooledBuffers {
            bufferPool.append(ptr)
            lock.unlock()
        } else {
            lock.unlock()
            ptr.deallocate()
        }
    }

    func hasCreatedDirectory(_ path: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return createdDirectories.contains(path)
    }

    func markCreatedDirectory(_ path: String) {
        lock.lock()
        createdDirectories.insert(path)
        lock.unlock()
    }

    func hasSafeAncestor(_ path: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return verifiedSafeAncestors.contains(path)
    }

    func markSafeAncestor(_ path: String) {
        lock.lock()
        verifiedSafeAncestors.insert(path)
        lock.unlock()
    }

    func hasVerifiedReadPath(_ path: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return verifiedReadPaths.contains(path)
    }

    func markVerifiedReadPath(_ path: String) {
        lock.lock()
        verifiedReadPaths.insert(path)
        lock.unlock()
    }

    func hasVerifiedWritePath(_ path: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return verifiedWritePaths.contains(path)
    }

    func markVerifiedWritePath(_ path: String) {
        lock.lock()
        verifiedWritePaths.insert(path)
        lock.unlock()
    }
}

private final class FileIOResultAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private var result: FileIOResult

    init(initial: FileIOResult = FileIOResult()) {
        self.result = initial
    }

    @discardableResult
    func appendSucceeded(_ url: URL) -> Int {
        lock.lock()
        defer { lock.unlock() }
        result.succeeded.append(url)
        return totalDoneUnlocked
    }

    @discardableResult
    func appendFailed(_ record: FileIOFailureRecord) -> Int {
        lock.lock()
        defer { lock.unlock() }
        result.failed.append(record)
        return totalDoneUnlocked
    }

    @discardableResult
    func appendSkipped(_ url: URL) -> Int {
        lock.lock()
        defer { lock.unlock() }
        result.skipped.append(url)
        return totalDoneUnlocked
    }

    @discardableResult
    func appendSkippedUnchanged(_ url: URL) -> Int {
        lock.lock()
        defer { lock.unlock() }
        result.skippedUnchanged.append(url)
        return totalDoneUnlocked
    }

    func markCancelled() {
        lock.lock()
        result.isCancelled = true
        lock.unlock()
    }

    func merge(_ other: FileIOResult) -> Int {
        lock.lock()
        defer { lock.unlock() }
        result.succeeded.append(contentsOf: other.succeeded)
        result.failed.append(contentsOf: other.failed)
        result.skipped.append(contentsOf: other.skipped)
        result.skippedUnchanged.append(contentsOf: other.skippedUnchanged)
        if other.isCancelled {
            result.isCancelled = true
        }
        return totalDoneUnlocked
    }

    func snapshot() -> FileIOResult {
        lock.lock()
        defer { lock.unlock() }
        return result
    }

    private var totalDoneUnlocked: Int {
        result.succeeded.count + result.skipped.count + result.skippedUnchanged.count + result.failed.count
    }
}

public typealias FileIOByteProgressHandler = @Sendable (
    _ bytesCopied: Int64,
    _ totalBytes: Int64,
    _ currentItemName: String
) -> Void

public final class FileIOEngine: @unchecked Sendable {
    public static let shared = FileIOEngine()
    private let fileManager: FileManager
    private let replaceAllLock = NSLock()
    private var _shouldReplaceAllConflicts: Bool = false

    /// Reset to `false` at the beginning of each `copyAndMerge` operation and flipped to `true`
    /// as soon as the user selects `.replaceAll` on any conflict.
    public var shouldReplaceAllConflicts: Bool {
        get {
            replaceAllLock.lock()
            defer { replaceAllLock.unlock() }
            return _shouldReplaceAllConflicts
        }
        set {
            replaceAllLock.lock()
            _shouldReplaceAllConflicts = newValue
            replaceAllLock.unlock()
        }
    }

    public init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
    }

    /// Recursively copies and merges source items into destination on a background thread
    /// according to Windows Merge rules:
    /// 1. Folder -> Folder: Recursive merge. Destination folder is never deleted; recurses inside.
    /// 2. File not existing at destination: Standard copy.
    /// 3. Exact destination file/item already existing on disk:
    ///    - If `shouldReplaceAllConflicts == true`: Overwrites directly without prompting.
    ///    - If `shouldReplaceAllConflicts == false`: Pauses background execution (async/await) and invokes `conflictResolver`:
    ///      - Replace: Overwrite current file, continue.
    ///      - Skip: Do nothing for current item, continue.
    ///      - Replace All: Set `shouldReplaceAllConflicts = true`, overwrite current and all future colliding items without asking.
    public func copyAndMerge(
        from sourceURL: URL,
        to destinationURL: URL,
        mergePolicy: FileIOMergePolicy = .mergeOverwrite,
        preferMoveStagedSource: Bool = false,
        maxConcurrency: Int = 4,
        abortOnBackupFailure: Bool = true,
        progressHandler: (@Sendable (_ completedCount: Int, _ currentItemName: String) -> Void)? = nil,
        byteProgressHandler: FileIOByteProgressHandler? = nil,
        beforeWriteItem: FileIOBeforeWriteItemHandler? = nil,
        conflictResolver: @escaping FileIOConflictResolver
    ) async -> FileIOResult {
        let cancelState = FileIOCancellationState()
        let conflictSession = FileIOConflictSession()
        self.shouldReplaceAllConflicts = false

        if Task.isCancelled {
            cancelState.cancel()
        }

        let workerTask = Task.detached(priority: .userInitiated) { [self] () -> FileIOResult in
            var result = FileIOResult()
            let batchContext = FileIOBatchContext(syncEachFile: false)
            let standardizedSource = sourceURL.standardizedFileURL
            let initialDest = destinationURL.standardizedFileURL

            _ = ContainerStore.ensureContainerAccess(for: standardizedSource.path, requireWrite: false)
            batchContext.markVerifiedReadPath(standardizedSource.path)
            _ = ContainerStore.ensureContainerAccess(for: initialDest.path, requireWrite: true)
            batchContext.markVerifiedWritePath(initialDest.path)

            var isDir: ObjCBool = false
            var st = stat()
            let exists: Bool
            if lstat(standardizedSource.path, &st) == 0 {
                if (st.st_mode & S_IFMT) == S_IFLNK {
                    result.failed.append(FileIOFailureRecord(
                        url: standardizedSource,
                        reason: FileIOEngineError.symbolicLinkUnsupported.localizedDescription
                    ))
                    return result
                }
                exists = true
                isDir = ObjCBool((st.st_mode & S_IFMT) == S_IFDIR)
            } else if self.fileManager.fileExists(atPath: standardizedSource.path, isDirectory: &isDir) {
                if Self.isSymbolicLink(at: standardizedSource) {
                    result.failed.append(FileIOFailureRecord(
                        url: standardizedSource,
                        reason: FileIOEngineError.symbolicLinkUnsupported.localizedDescription
                    ))
                    return result
                }
                exists = true
            } else {
                exists = false
            }

            guard exists else {
                result.failed.append(FileIOFailureRecord(url: standardizedSource, reason: "Source item does not exist."))
                return result
            }

            // Guard against copying a single file into a parent directory path without appending the filename.
            // Only treat it as a type collision (.fileOverwritingFolder) if the names genuinely collide or
            // destination is NOT a different-named parent directory.
            var resolvedDest = initialDest
            if !isDir.boolValue {
                var destSt = stat()
                var destIsDir = false
                if lstat(initialDest.path, &destSt) == 0 {
                    destIsDir = (destSt.st_mode & S_IFMT) == S_IFDIR
                } else {
                    var fmDir: ObjCBool = false
                    if self.fileManager.fileExists(atPath: initialDest.path, isDirectory: &fmDir) {
                        destIsDir = fmDir.boolValue
                    }
                }
                if destIsDir, initialDest.lastPathComponent != standardizedSource.lastPathComponent {
                    resolvedDest = initialDest.appendingPathComponent(standardizedSource.lastPathComponent)
                }
            }

            if standardizedSource == resolvedDest {
                // Copying/moving an item onto itself is a no-op. Never report success here:
                // callers performing a "cut" delete the source when the result looks successful.
                result.skipped.append(standardizedSource)
                return result
            }

            if isDir.boolValue {
                let sourcePath = standardizedSource.resolvingSymlinksInPath().standardizedFileURL.path
                let destPath = resolvedDest.resolvingSymlinksInPath().standardizedFileURL.path
                let sourcePrefix = sourcePath.hasSuffix("/") ? sourcePath : sourcePath + "/"
                let destPrefix = destPath.hasSuffix("/") ? destPath : destPath + "/"
                if destPath.hasPrefix(sourcePrefix) {
                    result.failed.append(FileIOFailureRecord(
                        url: resolvedDest,
                        reason: "A folder cannot be copied or moved into itself."
                    ))
                    return result
                }
                if mergePolicy == .cleanReplace && sourcePath.hasPrefix(destPrefix) {
                    result.failed.append(FileIOFailureRecord(
                        url: resolvedDest,
                        reason: "Cannot cleanly replace a folder using one of its own subfolders."
                    ))
                    return result
                }
            }

            if Self.isSymbolicLink(at: resolvedDest)
                || Self.isSymbolicLink(at: resolvedDest.deletingLastPathComponent()) {
                result.failed.append(FileIOFailureRecord(
                    url: resolvedDest,
                    reason: FileIOEngineError.symbolicLinkUnsupported.localizedDescription
                ))
                return result
            }

            await self.processItem(
                source: standardizedSource,
                sourceIsDir: isDir.boolValue,
                destination: resolvedDest,
                conflictSession: conflictSession,
                result: &result,
                cancelState: cancelState,
                progressHandler: progressHandler,
                byteProgressHandler: byteProgressHandler,
                conflictResolver: conflictResolver,
                batchContext: batchContext,
                beforeWriteFile: nil,
                beforeWriteItem: beforeWriteItem,
                mergePolicy: mergePolicy,
                preferMoveSource: preferMoveStagedSource,
                skipUnchanged: mergePolicy == .smartSync,
                maxConcurrency: max(1, min(maxConcurrency, 4)),
                abortOnBackupFailure: abortOnBackupFailure
            )

            return result
        }

        return await withTaskCancellationHandler {
            await workerTask.value
        } onCancel: {
            cancelState.cancel()
            workerTask.cancel()
        }
    }

    private func invokeBeforeWrite(
        destination: URL,
        existedBefore: Bool,
        existingIsDirectory: Bool,
        beforeWriteItem: FileIOBeforeWriteItemHandler?,
        beforeWriteFile: (@Sendable (_ destinationURL: URL, _ existedBefore: Bool) throws -> Void)?
    ) throws {
        if let beforeWriteItem {
            try beforeWriteItem(destination, existedBefore, existingIsDirectory)
        } else if let beforeWriteFile {
            try beforeWriteFile(destination, existedBefore)
        }
    }

    private func processItem(
        source: URL,
        sourceIsDir: Bool,
        destination: URL,
        conflictSession: FileIOConflictSession,
        result: inout FileIOResult,
        cancelState: FileIOCancellationState,
        progressHandler: (@Sendable (_ completedCount: Int, _ currentItemName: String) -> Void)?,
        byteProgressHandler: FileIOByteProgressHandler? = nil,
        conflictResolver: @escaping FileIOConflictResolver,
        batchContext: FileIOBatchContext? = nil,
        beforeWriteFile: (@Sendable (_ destinationURL: URL, _ existedBefore: Bool) throws -> Void)? = nil,
        beforeWriteItem: FileIOBeforeWriteItemHandler? = nil,
        mergePolicy: FileIOMergePolicy = .mergeOverwrite,
        preferMoveSource: Bool = false,
        skipUnchanged: Bool = false,
        maxConcurrency: Int = 4,
        abortOnBackupFailure: Bool = true
    ) async {
        await Task.yield()
        defer {
            let totalDone = result.succeeded.count + result.skipped.count + result.skippedUnchanged.count + result.failed.count
            progressHandler?(totalDone, source.lastPathComponent)
        }
        if cancelState.isCancelled || result.isCancelled {
            result.isCancelled = true
            result.skipped.append(source)
            return
        }

        if Self.isSymbolicLink(at: source.standardizedFileURL) {
            result.failed.append(FileIOFailureRecord(
                url: source,
                reason: FileIOEngineError.symbolicLinkUnsupported.localizedDescription
            ))
            return
        }

        let exactDestination = destination.standardizedFileURL
        if let ctx = batchContext {
            let parentPath = exactDestination.deletingLastPathComponent().path
            if !ctx.hasVerifiedWritePath(parentPath) {
                _ = ContainerStore.ensureContainerAccess(for: exactDestination.path, requireWrite: true)
                ctx.markVerifiedWritePath(parentPath)
            }
        } else {
            _ = ContainerStore.ensureContainerAccess(for: exactDestination.path, requireWrite: true)
        }

        var destIsDir = false
        var destExists = false
        var destStat = stat()
        if lstat(exactDestination.path, &destStat) == 0 {
            if (destStat.st_mode & S_IFMT) == S_IFLNK {
                result.failed.append(FileIOFailureRecord(
                    url: exactDestination,
                    reason: FileIOEngineError.symbolicLinkUnsupported.localizedDescription
                ))
                return
            }
            destExists = true
            destIsDir = (destStat.st_mode & S_IFMT) == S_IFDIR
        } else {
            var fmDir: ObjCBool = false
            if fileManager.fileExists(atPath: exactDestination.path, isDirectory: &fmDir) {
                if Self.isSymbolicLink(at: exactDestination) {
                    result.failed.append(FileIOFailureRecord(
                        url: exactDestination,
                        reason: FileIOEngineError.symbolicLinkUnsupported.localizedDescription
                    ))
                    return
                }
                destExists = true
                destIsDir = fmDir.boolValue
            }
        }

        let destParent = exactDestination.deletingLastPathComponent()
        if !(batchContext?.hasSafeAncestor(destParent.path) ?? false) {
            if Self.isSymbolicLink(at: destParent) {
                result.failed.append(FileIOFailureRecord(
                    url: exactDestination,
                    reason: FileIOEngineError.symbolicLinkUnsupported.localizedDescription
                ))
                return
            }
        }

        if !destExists {
            // Final destination path does NOT exist on disk -> copy/create directly without any conflict prompt
            if sourceIsDir {
                do {
                    try Self.createDirectoryIfNeeded(at: exactDestination, batchContext: batchContext)
                    result.succeeded.append(exactDestination)
                } catch {
                    result.failed.append(FileIOFailureRecord(url: exactDestination, reason: error.localizedDescription))
                    return
                }

                await copyChildrenRecursively(
                    from: source,
                    to: exactDestination,
                    conflictSession: conflictSession,
                    result: &result,
                    cancelState: cancelState,
                    progressHandler: progressHandler,
                    byteProgressHandler: byteProgressHandler,
                    conflictResolver: conflictResolver,
                    batchContext: batchContext,
                    beforeWriteFile: beforeWriteFile,
                    beforeWriteItem: beforeWriteItem,
                    mergePolicy: mergePolicy,
                    preferMoveSource: preferMoveSource,
                    skipUnchanged: skipUnchanged,
                    maxConcurrency: maxConcurrency,
                    abortOnBackupFailure: abortOnBackupFailure
                )
            } else {
                do {
                    try invokeBeforeWrite(
                        destination: exactDestination,
                        existedBefore: false,
                        existingIsDirectory: false,
                        beforeWriteItem: beforeWriteItem,
                        beforeWriteFile: beforeWriteFile
                    )
                } catch {
                    result.failed.append(FileIOFailureRecord(url: exactDestination, reason: error.localizedDescription))
                    if abortOnBackupFailure {
                        cancelState.cancel()
                        result.isCancelled = true
                    }
                    return
                }
                do {
                    try copySingleFile(
                        from: source,
                        to: exactDestination,
                        batchContext: batchContext,
                        preferMoveSource: preferMoveSource,
                        cancelCheck: { cancelState.isCancelled },
                        byteProgressHandler: byteProgressHandler
                    )
                    // File is already committed on disk — always record in `succeeded` so rollback history never omits it.
                    result.succeeded.append(exactDestination)
                    if cancelState.isCancelled {
                        result.isCancelled = true
                    }
                } catch is CancellationError {
                    result.isCancelled = true
                    result.skipped.append(source)
                } catch {
                    result.failed.append(FileIOFailureRecord(url: exactDestination, reason: error.localizedDescription))
                }
            }
            return
        }

        // Exact destination path EXISTS on disk:
        if sourceIsDir && destIsDir {
            if mergePolicy == .cleanReplace {
                do {
                    try await replaceDirectoryCleanly(
                        source: source,
                        destination: exactDestination,
                        conflictSession: conflictSession,
                        result: &result,
                        cancelState: cancelState,
                        progressHandler: progressHandler,
                        byteProgressHandler: byteProgressHandler,
                        conflictResolver: conflictResolver,
                        batchContext: batchContext,
                        beforeWriteFile: beforeWriteFile,
                        beforeWriteItem: beforeWriteItem,
                        preferMoveSource: preferMoveSource,
                        maxConcurrency: maxConcurrency,
                        abortOnBackupFailure: abortOnBackupFailure
                    )
                } catch is CancellationError {
                    result.isCancelled = true
                    result.skipped.append(source)
                } catch {
                    result.failed.append(FileIOFailureRecord(url: exactDestination, reason: error.localizedDescription))
                }
                return
            }

            // 1. Folder -> Folder: Automatically merge recursively (NEVER prompt for conflict)
            result.succeeded.append(exactDestination)
            await copyChildrenRecursively(
                from: source,
                to: exactDestination,
                conflictSession: conflictSession,
                result: &result,
                cancelState: cancelState,
                progressHandler: progressHandler,
                byteProgressHandler: byteProgressHandler,
                conflictResolver: conflictResolver,
                batchContext: batchContext,
                beforeWriteFile: beforeWriteFile,
                beforeWriteItem: beforeWriteItem,
                mergePolicy: mergePolicy,
                preferMoveSource: preferMoveSource,
                skipUnchanged: skipUnchanged,
                maxConcurrency: maxConcurrency,
                abortOnBackupFailure: abortOnBackupFailure
            )
            return
        }

        if !sourceIsDir && !destIsDir {
            // 2. File -> File collision
            if mergePolicy == .skipExisting {
                result.skipped.append(source)
                return
            }
            if (skipUnchanged || mergePolicy == .smartSync),
               Self.filesHaveIdenticalContent(at: source, and: exactDestination) {
                result.skippedUnchanged.append(source)
                return
            }

            if conflictSession.shouldReplaceAllConflicts || mergePolicy == .smartSync || mergePolicy == .cleanReplace {
                do {
                    try invokeBeforeWrite(
                        destination: exactDestination,
                        existedBefore: true,
                        existingIsDirectory: false,
                        beforeWriteItem: beforeWriteItem,
                        beforeWriteFile: beforeWriteFile
                    )
                } catch {
                    result.failed.append(FileIOFailureRecord(url: exactDestination, reason: error.localizedDescription))
                    if abortOnBackupFailure {
                        cancelState.cancel()
                        result.isCancelled = true
                    }
                    return
                }
                do {
                    try copySingleFile(
                        from: source,
                        to: exactDestination,
                        batchContext: batchContext,
                        preferMoveSource: preferMoveSource,
                        cancelCheck: { cancelState.isCancelled },
                        byteProgressHandler: byteProgressHandler
                    )
                    // File is already committed on disk — always record in `succeeded` so rollback history never omits it.
                    result.succeeded.append(exactDestination)
                    if cancelState.isCancelled {
                        result.isCancelled = true
                    }
                } catch is CancellationError {
                    result.isCancelled = true
                    result.skipped.append(source)
                } catch {
                    result.failed.append(FileIOFailureRecord(url: exactDestination, reason: error.localizedDescription))
                }
                return
            }

            let userChoice = await conflictResolver(source, exactDestination, .fileExists)
            switch userChoice {
            case .replace:
                do {
                    try invokeBeforeWrite(
                        destination: exactDestination,
                        existedBefore: true,
                        existingIsDirectory: false,
                        beforeWriteItem: beforeWriteItem,
                        beforeWriteFile: beforeWriteFile
                    )
                } catch {
                    result.failed.append(FileIOFailureRecord(url: exactDestination, reason: error.localizedDescription))
                    if abortOnBackupFailure {
                        cancelState.cancel()
                        result.isCancelled = true
                    }
                    return
                }
                do {
                    try copySingleFile(
                        from: source,
                        to: exactDestination,
                        batchContext: batchContext,
                        preferMoveSource: preferMoveSource,
                        cancelCheck: { cancelState.isCancelled },
                        byteProgressHandler: byteProgressHandler
                    )
                    // File is already committed on disk — always record in `succeeded` so rollback history never omits it.
                    result.succeeded.append(exactDestination)
                    if cancelState.isCancelled {
                        result.isCancelled = true
                    }
                } catch is CancellationError {
                    result.isCancelled = true
                    result.skipped.append(source)
                } catch {
                    result.failed.append(FileIOFailureRecord(url: exactDestination, reason: error.localizedDescription))
                }
            case .replaceAll:
                conflictSession.enableReplaceAll()
                self.shouldReplaceAllConflicts = true
                do {
                    try invokeBeforeWrite(
                        destination: exactDestination,
                        existedBefore: true,
                        existingIsDirectory: false,
                        beforeWriteItem: beforeWriteItem,
                        beforeWriteFile: beforeWriteFile
                    )
                } catch {
                    result.failed.append(FileIOFailureRecord(url: exactDestination, reason: error.localizedDescription))
                    if abortOnBackupFailure {
                        cancelState.cancel()
                        result.isCancelled = true
                    }
                    return
                }
                do {
                    try copySingleFile(
                        from: source,
                        to: exactDestination,
                        batchContext: batchContext,
                        preferMoveSource: preferMoveSource,
                        cancelCheck: { cancelState.isCancelled },
                        byteProgressHandler: byteProgressHandler
                    )
                    // File is already committed on disk — always record in `succeeded` so rollback history never omits it.
                    result.succeeded.append(exactDestination)
                    if cancelState.isCancelled {
                        result.isCancelled = true
                    }
                } catch is CancellationError {
                    result.isCancelled = true
                    result.skipped.append(source)
                } catch {
                    result.failed.append(FileIOFailureRecord(url: exactDestination, reason: error.localizedDescription))
                }
            case .skip:
                result.skipped.append(source)
            case .cancel:
                result.isCancelled = true
                result.skipped.append(source)
            }
            return
        }

        // 3. Type conflict (File -> Folder or Folder -> File)
        if mergePolicy == .skipExisting {
            result.skipped.append(source)
            return
        }
        if !conflictSession.shouldReplaceAllConflicts {
            let conflictKind: FileIOConflictKind = (!sourceIsDir && destIsDir)
                ? .fileOverwritingFolder
                : .folderOverwritingFile

            let userChoice = await conflictResolver(source, exactDestination, conflictKind)
            switch userChoice {
            case .replace:
                break
            case .replaceAll:
                conflictSession.enableReplaceAll()
                self.shouldReplaceAllConflicts = true
            case .skip:
                result.skipped.append(source)
                return
            case .cancel:
                result.isCancelled = true
                result.skipped.append(source)
                return
            }
        }

        do {
            try await replaceTypeConflict(
                source: source,
                sourceIsDir: sourceIsDir,
                destination: exactDestination,
                conflictSession: conflictSession,
                result: &result,
                cancelState: cancelState,
                progressHandler: progressHandler,
                byteProgressHandler: byteProgressHandler,
                conflictResolver: conflictResolver,
                batchContext: batchContext,
                beforeWriteFile: beforeWriteFile,
                beforeWriteItem: beforeWriteItem,
                preferMoveSource: preferMoveSource,
                maxConcurrency: maxConcurrency,
                abortOnBackupFailure: abortOnBackupFailure
            )
        } catch is CancellationError {
            result.isCancelled = true
            result.skipped.append(source)
        } catch {
            result.failed.append(FileIOFailureRecord(url: exactDestination, reason: error.localizedDescription))
        }
    }

    private func replaceDirectoryCleanly(
        source: URL,
        destination exactDestination: URL,
        conflictSession: FileIOConflictSession,
        result: inout FileIOResult,
        cancelState: FileIOCancellationState,
        progressHandler: (@Sendable (_ completedCount: Int, _ currentItemName: String) -> Void)?,
        byteProgressHandler: FileIOByteProgressHandler?,
        conflictResolver: @escaping FileIOConflictResolver,
        batchContext: FileIOBatchContext?,
        beforeWriteFile: (@Sendable (_ destinationURL: URL, _ existedBefore: Bool) throws -> Void)?,
        beforeWriteItem: FileIOBeforeWriteItemHandler?,
        preferMoveSource: Bool,
        maxConcurrency: Int,
        abortOnBackupFailure: Bool
    ) async throws {
        let parentDir = exactDestination.deletingLastPathComponent()
        let displacedURL = parentDir.appendingPathComponent(".totorox-displaced-\(UUID().uuidString)")
        let stagedDir = parentDir.appendingPathComponent(".totorox-stagedir-\(UUID().uuidString)")
        var stagedDirCommitted = false
        defer {
            if !stagedDirCommitted {
                try? removeExistingItem(at: stagedDir)
            }
        }
        try Self.createDirectoryIfNeeded(at: stagedDir, batchContext: batchContext)
        var stagedResult = FileIOResult()
        await copyChildrenRecursively(
            from: source,
            to: stagedDir,
            conflictSession: conflictSession,
            result: &stagedResult,
            cancelState: cancelState,
            progressHandler: progressHandler,
            byteProgressHandler: byteProgressHandler,
            conflictResolver: conflictResolver,
            batchContext: batchContext,
            beforeWriteFile: nil,
            beforeWriteItem: nil,
            mergePolicy: .mergeOverwrite,
            preferMoveSource: preferMoveSource,
            skipUnchanged: false,
            maxConcurrency: maxConcurrency,
            abortOnBackupFailure: abortOnBackupFailure
        )
        if stagedResult.isCancelled || !stagedResult.failed.isEmpty || cancelState.isCancelled {
            result.failed.append(contentsOf: stagedResult.failed)
            result.skipped.append(contentsOf: stagedResult.skipped)
            if stagedResult.isCancelled || cancelState.isCancelled {
                result.isCancelled = true
            }
            return
        }

        do {
            try invokeBeforeWrite(
                destination: exactDestination,
                existedBefore: true,
                existingIsDirectory: true,
                beforeWriteItem: beforeWriteItem,
                beforeWriteFile: beforeWriteFile
            )
        } catch {
            if abortOnBackupFailure {
                cancelState.cancel()
                result.isCancelled = true
            }
            throw error
        }

        try fileManager.moveItem(at: exactDestination, to: displacedURL)
        do {
            try fileManager.moveItem(at: stagedDir, to: exactDestination)
            stagedDirCommitted = true
        } catch {
            try? fileManager.moveItem(at: displacedURL, to: exactDestination)
            throw error
        }
        try? removeExistingItem(at: displacedURL)
        result.succeeded.append(exactDestination)
        let stagedBasePath = stagedDir.standardizedFileURL.path
        let stagedPrefix = stagedBasePath.hasSuffix("/") ? stagedBasePath : stagedBasePath + "/"
        for childURL in stagedResult.succeeded {
            let childPath = childURL.standardizedFileURL.path
            guard childPath.hasPrefix(stagedPrefix) else { continue }
            let rel = String(childPath.dropFirst(stagedPrefix.count))
            result.succeeded.append(exactDestination.appendingPathComponent(rel))
        }
    }

    private func replaceTypeConflict(
        source: URL,
        sourceIsDir: Bool,
        destination exactDestination: URL,
        conflictSession: FileIOConflictSession,
        result: inout FileIOResult,
        cancelState: FileIOCancellationState,
        progressHandler: (@Sendable (_ completedCount: Int, _ currentItemName: String) -> Void)?,
        byteProgressHandler: FileIOByteProgressHandler?,
        conflictResolver: @escaping FileIOConflictResolver,
        batchContext: FileIOBatchContext?,
        beforeWriteFile: (@Sendable (_ destinationURL: URL, _ existedBefore: Bool) throws -> Void)?,
        beforeWriteItem: FileIOBeforeWriteItemHandler?,
        preferMoveSource: Bool = false,
        maxConcurrency: Int = 4,
        abortOnBackupFailure: Bool = true
    ) async throws {
        let parentDir = exactDestination.deletingLastPathComponent()
        let displacedURL = parentDir.appendingPathComponent(".totorox-displaced-\(UUID().uuidString)")
        if !sourceIsDir {
            let stagedURL = parentDir.appendingPathComponent(".totorox-stage-\(UUID().uuidString).tmp")
            var stagedMoved = false
            defer {
                if !stagedMoved {
                    _ = unlink(stagedURL.path)
                    try? fileManager.removeItem(at: stagedURL)
                }
            }
            try copySingleFile(
                from: source,
                to: stagedURL,
                batchContext: batchContext,
                preferMoveSource: preferMoveSource,
                cancelCheck: { cancelState.isCancelled },
                byteProgressHandler: byteProgressHandler
            )
            if cancelState.isCancelled {
                throw CancellationError()
            }
            // Snapshot displaced directory tree BEFORE displacing & deleting it.
            do {
                try invokeBeforeWrite(
                    destination: exactDestination,
                    existedBefore: true,
                    existingIsDirectory: true,
                    beforeWriteItem: beforeWriteItem,
                    beforeWriteFile: beforeWriteFile
                )
            } catch {
                if abortOnBackupFailure {
                    cancelState.cancel()
                    result.isCancelled = true
                }
                throw error
            }
            try fileManager.moveItem(at: exactDestination, to: displacedURL)
            do {
                if rename(stagedURL.path, exactDestination.path) != 0 {
                    try fileManager.moveItem(at: stagedURL, to: exactDestination)
                }
                stagedMoved = true
            } catch {
                try? fileManager.moveItem(at: displacedURL, to: exactDestination)
                throw error
            }
            try? removeExistingItem(at: displacedURL)
            result.succeeded.append(exactDestination)
            return
        }

        // Folder overwriting file: stage the full directory tree BEFORE displacing the regular file
        // so cancellation or child-copy errors leave the existing file completely untouched.
        let stagedDir = parentDir.appendingPathComponent(".totorox-stagedir-\(UUID().uuidString)")
        var stagedDirCommitted = false
        defer {
            if !stagedDirCommitted {
                try? removeExistingItem(at: stagedDir)
            }
        }
        try Self.createDirectoryIfNeeded(at: stagedDir, batchContext: batchContext)
        var stagedResult = FileIOResult()
        await copyChildrenRecursively(
            from: source,
            to: stagedDir,
            conflictSession: conflictSession,
            result: &stagedResult,
            cancelState: cancelState,
            progressHandler: progressHandler,
            byteProgressHandler: byteProgressHandler,
            conflictResolver: conflictResolver,
            batchContext: batchContext,
            beforeWriteFile: nil,
            beforeWriteItem: nil,
            mergePolicy: .mergeOverwrite,
            preferMoveSource: preferMoveSource,
            skipUnchanged: false,
            maxConcurrency: maxConcurrency,
            abortOnBackupFailure: abortOnBackupFailure
        )
        if stagedResult.isCancelled || !stagedResult.failed.isEmpty || cancelState.isCancelled {
            result.failed.append(contentsOf: stagedResult.failed)
            result.skipped.append(contentsOf: stagedResult.skipped)
            if stagedResult.isCancelled || cancelState.isCancelled {
                result.isCancelled = true
            }
            return
        }

        do {
            try invokeBeforeWrite(
                destination: exactDestination,
                existedBefore: true,
                existingIsDirectory: false,
                beforeWriteItem: beforeWriteItem,
                beforeWriteFile: beforeWriteFile
            )
        } catch {
            if abortOnBackupFailure {
                cancelState.cancel()
                result.isCancelled = true
            }
            throw error
        }
        try fileManager.moveItem(at: exactDestination, to: displacedURL)
        do {
            try fileManager.moveItem(at: stagedDir, to: exactDestination)
            stagedDirCommitted = true
        } catch {
            try? fileManager.moveItem(at: displacedURL, to: exactDestination)
            throw error
        }
        try? removeExistingItem(at: displacedURL)
        result.succeeded.append(exactDestination)
        let stagedBasePath = stagedDir.standardizedFileURL.path
        let stagedPrefix = stagedBasePath.hasSuffix("/") ? stagedBasePath : stagedBasePath + "/"
        for childURL in stagedResult.succeeded {
            let childPath = childURL.standardizedFileURL.path
            guard childPath.hasPrefix(stagedPrefix) else { continue }
            let rel = String(childPath.dropFirst(stagedPrefix.count))
            let committedURL = exactDestination.appendingPathComponent(rel)
            result.succeeded.append(committedURL)
        }
    }

    private func copyChildrenRecursively(
        from sourceDir: URL,
        to destinationDir: URL,
        conflictSession: FileIOConflictSession,
        result: inout FileIOResult,
        cancelState: FileIOCancellationState,
        progressHandler: (@Sendable (_ completedCount: Int, _ currentItemName: String) -> Void)?,
        byteProgressHandler: FileIOByteProgressHandler? = nil,
        conflictResolver: @escaping FileIOConflictResolver,
        batchContext: FileIOBatchContext? = nil,
        beforeWriteFile: (@Sendable (_ destinationURL: URL, _ existedBefore: Bool) throws -> Void)? = nil,
        beforeWriteItem: FileIOBeforeWriteItemHandler? = nil,
        mergePolicy: FileIOMergePolicy = .mergeOverwrite,
        preferMoveSource: Bool = false,
        skipUnchanged: Bool = false,
        maxConcurrency: Int = 4,
        abortOnBackupFailure: Bool = true
    ) async {
        // Fast POSIX opendir/readdir yields child names and d_type in one pass without Foundation URL allocation per attribute.
        var children: [(url: URL, isDir: Bool, isSymlink: Bool)] = []
        if let posixDir = opendir(sourceDir.path) {
            defer { closedir(posixDir) }
            while true {
                errno = 0
                guard let dp = readdir(posixDir) else {
                    let readErr = errno
                    if readErr != 0 {
                        result.failed.append(FileIOFailureRecord(
                            url: sourceDir,
                            reason: String(cString: strerror(readErr))
                        ))
                    }
                    break
                }
                let name = withUnsafePointer(to: &dp.pointee.d_name) { ptr in
                    String(cString: UnsafeRawPointer(ptr).assumingMemoryBound(to: CChar.self))
                }
                if name == "." || name == ".." { continue }
                let childURL = sourceDir.appendingPathComponent(name)
                let dtype = Int32(dp.pointee.d_type)
                if dtype == Int32(DT_LNK) {
                    children.append((childURL, false, true))
                } else if dtype == Int32(DT_DIR) {
                    children.append((childURL, true, false))
                } else if dtype == Int32(DT_REG) {
                    children.append((childURL, false, false))
                } else {
                    var st = stat()
                    if lstat(childURL.path, &st) == 0 {
                        let ftype = st.st_mode & S_IFMT
                        children.append((childURL, ftype == S_IFDIR, ftype == S_IFLNK))
                    } else {
                        var isDirObj: ObjCBool = false
                        if fileManager.fileExists(atPath: childURL.path, isDirectory: &isDirObj) {
                            children.append((childURL, isDirObj.boolValue, Self.isSymbolicLink(at: childURL)))
                        } else {
                            result.failed.append(FileIOFailureRecord(url: childURL, reason: "Source child inaccessible."))
                        }
                    }
                }
            }
        } else if let fmContents = try? fileManager.contentsOfDirectory(
            at: sourceDir,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: []
        ) {
            for childURL in fmContents {
                let rv = try? childURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                let isLink = rv?.isSymbolicLink ?? Self.isSymbolicLink(at: childURL)
                let isDir = rv?.isDirectory ?? false
                children.append((childURL, isDir, isLink))
            }
        } else {
            result.failed.append(FileIOFailureRecord(url: sourceDir, reason: "Unable to read source directory contents."))
            return
        }

        let allowParallelFiles = maxConcurrency > 1
            && (conflictSession.shouldReplaceAllConflicts || mergePolicy == .skipExisting)

        if allowParallelFiles {
            var fileChildren: [(source: URL, dest: URL)] = []
            var dirChildren: [URL] = []
            for child in children {
                if cancelState.isCancelled || result.isCancelled {
                    result.isCancelled = true
                    result.skipped.append(child.url)
                    continue
                }
                if child.isSymlink {
                    result.failed.append(FileIOFailureRecord(
                        url: child.url,
                        reason: FileIOEngineError.symbolicLinkUnsupported.localizedDescription
                    ))
                    continue
                }
                if child.isDir {
                    dirChildren.append(child.url)
                } else {
                    let childDest = destinationDir.appendingPathComponent(child.url.lastPathComponent)
                    fileChildren.append((child.url, childDest))
                }
            }

            if fileChildren.count > 1 && !cancelState.isCancelled && !result.isCancelled {
                let acc = FileIOResultAccumulator(initial: result)
                let workerCount = min(max(1, maxConcurrency), 4, fileChildren.count)
                await withTaskGroup(of: Void.self) { group in
                    var nextIndex = 0
                    for _ in 0..<workerCount {
                        let pair = fileChildren[nextIndex]
                        nextIndex += 1
                        group.addTask { [self] in
                            var localResult = FileIOResult()
                            await self.processItem(
                                source: pair.source,
                                sourceIsDir: false,
                                destination: pair.dest,
                                conflictSession: conflictSession,
                                result: &localResult,
                                cancelState: cancelState,
                                progressHandler: nil,
                                byteProgressHandler: byteProgressHandler,
                                conflictResolver: conflictResolver,
                                batchContext: batchContext,
                                beforeWriteFile: beforeWriteFile,
                                beforeWriteItem: beforeWriteItem,
                                mergePolicy: mergePolicy,
                                preferMoveSource: preferMoveSource,
                                skipUnchanged: skipUnchanged,
                                maxConcurrency: maxConcurrency,
                                abortOnBackupFailure: abortOnBackupFailure
                            )
                            let totalDone = acc.merge(localResult)
                            progressHandler?(totalDone, pair.source.lastPathComponent)
                        }
                    }
                    while await group.next() != nil {
                        guard nextIndex < fileChildren.count else { continue }
                        let pair = fileChildren[nextIndex]
                        nextIndex += 1
                        group.addTask { [self] in
                            var localResult = FileIOResult()
                            await self.processItem(
                                source: pair.source,
                                sourceIsDir: false,
                                destination: pair.dest,
                                conflictSession: conflictSession,
                                result: &localResult,
                                cancelState: cancelState,
                                progressHandler: nil,
                                byteProgressHandler: byteProgressHandler,
                                conflictResolver: conflictResolver,
                                batchContext: batchContext,
                                beforeWriteFile: beforeWriteFile,
                                beforeWriteItem: beforeWriteItem,
                                mergePolicy: mergePolicy,
                                preferMoveSource: preferMoveSource,
                                skipUnchanged: skipUnchanged,
                                maxConcurrency: maxConcurrency,
                                abortOnBackupFailure: abortOnBackupFailure
                            )
                            let totalDone = acc.merge(localResult)
                            progressHandler?(totalDone, pair.source.lastPathComponent)
                        }
                    }
                }
                result = acc.snapshot()
            } else {
                for pair in fileChildren {
                    if cancelState.isCancelled || result.isCancelled {
                        result.isCancelled = true
                        result.skipped.append(pair.source)
                        break
                    }
                    await processItem(
                        source: pair.source,
                        sourceIsDir: false,
                        destination: pair.dest,
                        conflictSession: conflictSession,
                        result: &result,
                        cancelState: cancelState,
                        progressHandler: progressHandler,
                        byteProgressHandler: byteProgressHandler,
                        conflictResolver: conflictResolver,
                        batchContext: batchContext,
                        beforeWriteFile: beforeWriteFile,
                        beforeWriteItem: beforeWriteItem,
                        mergePolicy: mergePolicy,
                        preferMoveSource: preferMoveSource,
                        skipUnchanged: skipUnchanged,
                        maxConcurrency: maxConcurrency,
                        abortOnBackupFailure: abortOnBackupFailure
                    )
                }
            }

            for dirURL in dirChildren {
                if cancelState.isCancelled || result.isCancelled {
                    result.isCancelled = true
                    result.skipped.append(dirURL)
                    break
                }
                let childDest = destinationDir.appendingPathComponent(dirURL.lastPathComponent)
                await processItem(
                    source: dirURL,
                    sourceIsDir: true,
                    destination: childDest,
                    conflictSession: conflictSession,
                    result: &result,
                    cancelState: cancelState,
                    progressHandler: progressHandler,
                    byteProgressHandler: byteProgressHandler,
                    conflictResolver: conflictResolver,
                    batchContext: batchContext,
                    beforeWriteFile: beforeWriteFile,
                    beforeWriteItem: beforeWriteItem,
                    mergePolicy: mergePolicy,
                    preferMoveSource: preferMoveSource,
                    skipUnchanged: skipUnchanged,
                    maxConcurrency: maxConcurrency,
                    abortOnBackupFailure: abortOnBackupFailure
                )
            }
            return
        }

        for child in children {
            if cancelState.isCancelled || result.isCancelled {
                result.isCancelled = true
                result.skipped.append(child.url)
                continue
            }

            if child.isSymlink {
                result.failed.append(FileIOFailureRecord(
                    url: child.url,
                    reason: FileIOEngineError.symbolicLinkUnsupported.localizedDescription
                ))
                continue
            }

            let childDest = destinationDir.appendingPathComponent(child.url.lastPathComponent)
            await processItem(
                source: child.url,
                sourceIsDir: child.isDir,
                destination: childDest,
                conflictSession: conflictSession,
                result: &result,
                cancelState: cancelState,
                progressHandler: progressHandler,
                byteProgressHandler: byteProgressHandler,
                conflictResolver: conflictResolver,
                batchContext: batchContext,
                beforeWriteFile: beforeWriteFile,
                beforeWriteItem: beforeWriteItem,
                mergePolicy: mergePolicy,
                preferMoveSource: preferMoveSource,
                skipUnchanged: skipUnchanged,
                maxConcurrency: maxConcurrency,
                abortOnBackupFailure: abortOnBackupFailure
            )

            if result.isCancelled {
                break
            }
        }
    }

    /// Copies a single file using the 3105 & FilzaSlop POSIX atomic replacement pipeline:
    /// 1. Activates container sandbox lease (`ContainerStore.ensureContainerAccess`).
    /// 2. Preserves existing POSIX file permissions and protection attributes when overwriting.
    /// 3. Streams via low-level POSIX `open`/`read`/`write`/`fsync` into an atomic staging file and commits with `rename`,
    ///    falling back to `FileReplacementService.replace` and direct POSIX overwrite if the container disallows sibling temp files.
    public func copySingleFile(
        from source: URL,
        to destination: URL,
        syncAfterWrite: Bool = true,
        preferMoveSource: Bool = false,
        preferAPFSClone: Bool = true,
        cancelCheck: (() -> Bool)? = nil,
        byteProgressHandler: FileIOByteProgressHandler? = nil
    ) throws {
        try copySingleFile(
            from: source,
            to: destination,
            batchContext: nil,
            syncAfterWrite: syncAfterWrite,
            preferMoveSource: preferMoveSource,
            preferAPFSClone: preferAPFSClone,
            cancelCheck: cancelCheck,
            byteProgressHandler: byteProgressHandler
        )
    }

    /// So sánh nhanh hai tệp thường: kiểm tra `lstat` kích thước trước, chỉ đọc streaming từng khối 64 KiB khi trùng kích thước.
    public static func filesHaveIdenticalContent(at urlA: URL, and urlB: URL) -> Bool {
        var stA = stat()
        var stB = stat()
        guard lstat(urlA.path, &stA) == 0,
              lstat(urlB.path, &stB) == 0,
              (stA.st_mode & S_IFMT) == S_IFREG,
              (stB.st_mode & S_IFMT) == S_IFREG,
              stA.st_size == stB.st_size else {
            return false
        }
        if stA.st_size == 0 {
            return true
        }
        if stA.st_dev == stB.st_dev && stA.st_ino == stB.st_ino {
            return true
        }
        let fdA = open(urlA.path, O_RDONLY | O_CLOEXEC)
        guard fdA >= 0 else { return false }
        defer { close(fdA) }
        let fdB = open(urlB.path, O_RDONLY | O_CLOEXEC)
        guard fdB >= 0 else { return false }
        defer { close(fdB) }

        let chunk = 64 * 1024
        let bufA = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk)
        let bufB = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk)
        defer {
            bufA.deallocate()
            bufB.deallocate()
        }

        while true {
            if Task.isCancelled { return false }
            var readA = 0
            while readA < chunk {
                let n = read(fdA, bufA.advanced(by: readA), chunk - readA)
                if n < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                if n == 0 { break }
                readA += n
            }
            var readB = 0
            while readB < chunk {
                let n = read(fdB, bufB.advanced(by: readB), chunk - readB)
                if n < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                if n == 0 { break }
                readB += n
            }
            if readA != readB { return false }
            if readA == 0 { return true }
            if memcmp(bufA, bufB, readA) != 0 { return false }
        }
    }

    /// Bản sao nhanh ưu tiên APFS Copy-on-Write (`clonefile`) rồi mới fallback sang `copySingleFile`.
    public static func fastCloneOrCopyFile(
        from source: URL,
        to destination: URL,
        syncAfterWrite: Bool = false
    ) throws {
        try FileIOEngine.shared.copySingleFile(
            from: source,
            to: destination,
            syncAfterWrite: syncAfterWrite,
            preferMoveSource: false,
            preferAPFSClone: true
        )
    }

    private func copySingleFile(
        from source: URL,
        to destination: URL,
        batchContext: FileIOBatchContext?,
        syncAfterWrite: Bool = true,
        preferMoveSource: Bool = false,
        preferAPFSClone: Bool = true,
        cancelCheck: (() -> Bool)? = nil,
        byteProgressHandler: FileIOByteProgressHandler? = nil
    ) throws {
        // A copy onto itself must never truncate the source through the staging/overwrite fallbacks.
        guard source.standardizedFileURL != destination.standardizedFileURL else { return }
        if cancelCheck?() == true || Task.isCancelled {
            throw CancellationError()
        }

        let parentDir = destination.deletingLastPathComponent()
        if let ctx = batchContext {
            let srcParentPath = source.deletingLastPathComponent().path
            if !ctx.hasVerifiedReadPath(srcParentPath) {
                _ = ContainerStore.ensureContainerAccess(for: source.path, requireWrite: false)
                ctx.markVerifiedReadPath(srcParentPath)
            }
            if !ctx.hasVerifiedWritePath(parentDir.path) {
                _ = ContainerStore.ensureContainerAccess(for: destination.path, requireWrite: true)
                _ = ContainerStore.ensureContainerAccess(for: parentDir.path, requireWrite: true)
                ctx.markVerifiedWritePath(parentDir.path)
            }
        } else {
            _ = ContainerStore.ensureContainerAccess(for: source.path, requireWrite: false)
            _ = ContainerStore.ensureContainerAccess(for: destination.path, requireWrite: true)
            _ = ContainerStore.ensureContainerAccess(for: parentDir.path, requireWrite: true)
        }

        try Self.validateNoSymbolicLinks(at: source, includeParent: true, batchContext: batchContext)
        try Self.validateNoSymbolicLinks(at: destination, includeParent: true, batchContext: batchContext)
        try Self.createDirectoryIfNeeded(at: parentDir, batchContext: batchContext)

        var preservedMode: mode_t = 0o644
        var targetStat = stat()
        let targetExisted = (lstat(destination.path, &targetStat) == 0)
        var srcStat = stat()
        let srcStatOK = (lstat(source.path, &srcStat) == 0)
        let sourceByteSize: Int64 = (srcStatOK && srcStat.st_size > 0) ? Int64(srcStat.st_size) : 0
        if targetExisted {
            let existingPerms = targetStat.st_mode & 0o7777
            if existingPerms != 0 {
                preservedMode = existingPerms | mode_t(S_IWUSR)
            }
        } else if srcStatOK {
            let sourcePerms = srcStat.st_mode & 0o7777
            if sourcePerms != 0 {
                preservedMode = sourcePerms | mode_t(S_IWUSR)
            }
        }
        let existingProtection: FileProtectionType? = targetExisted
            ? (try? fileManager.attributesOfItem(atPath: destination.path))?[.protectionKey] as? FileProtectionType
            : nil
        let effectiveProtection: FileProtectionType = existingProtection ?? .none
        let itemName = source.lastPathComponent
        let shouldSync = batchContext?.syncEachFile ?? syncAfterWrite

        // 0. Fast O(1) atomic rename directly from ephemeral staging source when on same APFS volume.
        if preferMoveSource {
            _ = chmod(source.path, preservedMode)
            try? fileManager.setAttributes([.protectionKey: effectiveProtection], ofItemAtPath: source.path)
            if shouldSync {
                let sfd = open(source.path, O_RDONLY | O_CLOEXEC)
                if sfd >= 0 {
                    _ = fsync(sfd)
                    close(sfd)
                }
            }
            if cancelCheck?() == true || Task.isCancelled {
                throw CancellationError()
            }
            if Darwin.rename(source.path, destination.path) == 0 {
                if let byteProgressHandler, sourceByteSize >= 4 * 1_024 * 1_024 {
                    byteProgressHandler(sourceByteSize, sourceByteSize, itemName)
                }
                return
            }
        }

        let stagingURL = parentDir.appendingPathComponent(".totorox-\(UUID().uuidString).tmp")
        var stagingCommitted = false
        defer {
            if !stagingCommitted {
                _ = unlink(stagingURL.path)
            }
        }

        // 1. Fast O(1) APFS Copy-on-Write clone into sibling staging file + atomic rename.
        if preferAPFSClone {
            if cancelCheck?() == true || Task.isCancelled {
                throw CancellationError()
            }
            if Darwin.clonefile(source.path, stagingURL.path, UInt32(CLONE_NOFOLLOW)) == 0 {
                _ = chmod(stagingURL.path, preservedMode)
                try? fileManager.setAttributes([.protectionKey: effectiveProtection], ofItemAtPath: stagingURL.path)
                if shouldSync {
                    let sfd = open(stagingURL.path, O_RDONLY | O_CLOEXEC)
                    if sfd >= 0 {
                        _ = fsync(sfd)
                        close(sfd)
                    }
                }
                if cancelCheck?() == true || Task.isCancelled {
                    throw CancellationError()
                }
                if Darwin.rename(stagingURL.path, destination.path) == 0 {
                    stagingCommitted = true
                    if let byteProgressHandler, sourceByteSize >= 4 * 1_024 * 1_024 {
                        byteProgressHandler(sourceByteSize, sourceByteSize, itemName)
                    }
                    return
                }
                _ = unlink(stagingURL.path)
            }
        }

        // 2. Low-level POSIX stream to sibling staging file + atomic rename
        if try posixCopyStream(
            from: source.path,
            to: stagingURL.path,
            mode: preservedMode,
            batchContext: batchContext,
            syncAfterWrite: syncAfterWrite,
            cancelCheck: cancelCheck,
            itemName: itemName,
            byteProgressHandler: byteProgressHandler
        ) {
            try? fileManager.setAttributes([.protectionKey: effectiveProtection], ofItemAtPath: stagingURL.path)
            if rename(stagingURL.path, destination.path) == 0 {
                stagingCommitted = true
                return
            }
        }

        // 3. Original 3105 FileReplacementService engine
        if (try? FileReplacementService.replace(target: destination, with: source)) != nil {
            return
        }

        // 4. Direct POSIX stream in-place to destination (handles directories that block temp sibling creation).
        //    Keep the rollback backup in `temporaryDirectory` so it succeeds even when `parentDir` forbids sibling temps.
        let inPlaceBackupURL = fileManager.temporaryDirectory
            .appendingPathComponent(".totorox-backup-\(UUID().uuidString).tmp")
        var retainInPlaceBackupOnExit = false
        defer {
            if !retainInPlaceBackupOnExit {
                _ = unlink(inPlaceBackupURL.path)
                try? fileManager.removeItem(at: inPlaceBackupURL)
            }
        }
        var destinationStat = stat()
        let destinationExisted = targetExisted
            || fileManager.fileExists(atPath: destination.path)
            || lstat(destination.path, &destinationStat) == 0
        let hasInPlaceBackup = destinationExisted
            && ((try? posixCopyStream(from: destination.path, to: inPlaceBackupURL.path, mode: preservedMode, batchContext: batchContext, syncAfterWrite: false)) ?? false)

        if !destinationExisted || hasInPlaceBackup {
            _ = chmod(destination.path, preservedMode | mode_t(S_IWUSR))
            do {
                if try posixCopyStream(
                    from: source.path,
                    to: destination.path,
                    mode: preservedMode,
                    batchContext: batchContext,
                    syncAfterWrite: syncAfterWrite,
                    cancelCheck: cancelCheck,
                    itemName: itemName,
                    byteProgressHandler: byteProgressHandler
                ) {
                    _ = chmod(destination.path, preservedMode)
                    try? fileManager.setAttributes([.protectionKey: effectiveProtection], ofItemAtPath: destination.path)
                    return
                }
                if hasInPlaceBackup {
                    let restored = (try? posixCopyStream(from: inPlaceBackupURL.path, to: destination.path, mode: preservedMode, batchContext: batchContext, syncAfterWrite: false, allowWhileTaskCancelled: true)) ?? false
                    if !restored {
                        retainInPlaceBackupOnExit = true
                        throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: destination.path])
                    }
                }
            } catch {
                if hasInPlaceBackup {
                    let restored = (try? posixCopyStream(from: inPlaceBackupURL.path, to: destination.path, mode: preservedMode, batchContext: batchContext, syncAfterWrite: false, allowWhileTaskCancelled: true)) ?? false
                    if !restored {
                        retainInPlaceBackupOnExit = true
                    }
                }
                throw error
            }
        } else {
            // Never truncate an existing destination without a verified rollback copy.
            throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: destination.path])
        }

        // 5. Direct bounded Data read + POSIX write fallback (never unbounded in RAM, never destroys destination unbacked)
        var sourceStat = stat()
        let sourceWithinCap = lstat(source.path, &sourceStat) == 0
            && (sourceStat.st_mode & S_IFMT) == S_IFREG
            && sourceStat.st_size >= 0
            && sourceStat.st_size <= 10_000_000
        if sourceWithinCap,
           let data = ContainerStore.readDataDirectly(atPath: source.path, maxBytes: 10_000_000) {
            if posixWriteData(data, to: stagingURL.path, mode: preservedMode),
               rename(stagingURL.path, destination.path) == 0 {
                stagingCommitted = true
                return
            }
            var fallbackStat = stat()
            let fallbackExisted = destinationExisted
                || fileManager.fileExists(atPath: destination.path)
                || lstat(destination.path, &fallbackStat) == 0
            let hasFallbackBackup = fallbackExisted
                && ((try? posixCopyStream(from: destination.path, to: inPlaceBackupURL.path, mode: preservedMode, batchContext: batchContext, syncAfterWrite: false)) ?? false)
            if !fallbackExisted || hasFallbackBackup {
                if posixWriteData(data, to: destination.path, mode: preservedMode) {
                    _ = chmod(destination.path, preservedMode)
                    try? fileManager.setAttributes([.protectionKey: effectiveProtection], ofItemAtPath: destination.path)
                    return
                }
                if hasFallbackBackup {
                    let restored = (try? posixCopyStream(from: inPlaceBackupURL.path, to: destination.path, mode: preservedMode, batchContext: batchContext, syncAfterWrite: false, allowWhileTaskCancelled: true)) ?? false
                    if !restored {
                        retainInPlaceBackupOnExit = true
                        throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: destination.path])
                    }
                }
            }
        }

        // 6. Final Foundation fallback: copy to staging first, then swap without unlinking the destination.
        let foundationStagingURL = parentDir.appendingPathComponent(".totorox-\(UUID().uuidString).tmp")
        defer {
            _ = unlink(foundationStagingURL.path)
            try? fileManager.removeItem(at: foundationStagingURL)
        }
        try fileManager.copyItem(at: source, to: foundationStagingURL)
        if rename(foundationStagingURL.path, destination.path) == 0 {
            return
        }
        if fileManager.fileExists(atPath: destination.path) {
            let backupURL = parentDir.appendingPathComponent(".totorox-backup-\(UUID().uuidString).tmp")
            var retainBackupOnExit = false
            defer {
                if !retainBackupOnExit {
                    try? fileManager.removeItem(at: backupURL)
                }
            }
            try fileManager.moveItem(at: destination, to: backupURL)
            do {
                try fileManager.moveItem(at: foundationStagingURL, to: destination)
                try? fileManager.removeItem(at: backupURL)
            } catch {
                do {
                    try fileManager.moveItem(at: backupURL, to: destination)
                } catch {
                    retainBackupOnExit = true
                }
                throw error
            }
            return
        }
        try fileManager.moveItem(at: foundationStagingURL, to: destination)
    }

    private func posixCopyStream(
        from sourcePath: String,
        to destinationPath: String,
        mode: mode_t = 0o644,
        batchContext: FileIOBatchContext? = nil,
        syncAfterWrite: Bool = true,
        cancelCheck: (() -> Bool)? = nil,
        itemName: String = "",
        byteProgressHandler: FileIOByteProgressHandler? = nil,
        allowWhileTaskCancelled: Bool = false
    ) throws -> Bool {
        if cancelCheck?() == true || (!allowWhileTaskCancelled && Task.isCancelled) {
            throw CancellationError()
        }
        let srcFD = open(sourcePath, O_RDONLY | O_CLOEXEC)
        guard srcFD >= 0 else { return false }
        defer { close(srcFD) }

        var srcStat = stat()
        let totalBytes: Int64 = (fstat(srcFD, &srcStat) == 0 && srcStat.st_size > 0)
            ? Int64(srcStat.st_size)
            : 0

        let dstFD = open(destinationPath, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, mode)
        guard dstFD >= 0 else { return false }
        defer { close(dstFD) }

        let bufferSize: Int
        let buffer: UnsafeMutablePointer<UInt8>
        if let ctx = batchContext {
            bufferSize = ctx.bufferSize
            buffer = ctx.acquireBuffer()
        } else {
            bufferSize = 512 * 1024
            buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        }
        defer {
            if let ctx = batchContext {
                ctx.releaseBuffer(buffer)
            } else {
                buffer.deallocate()
            }
        }

        var copiedBytes: Int64 = 0
        var lastReportedTime = CFAbsoluteTimeGetCurrent()
        // Report initial 0-byte state for large files (>= 4 MB) so the UI immediately shows byte progress.
        if let byteProgressHandler, totalBytes >= 4 * 1_024 * 1_024 {
            byteProgressHandler(0, totalBytes, itemName)
        }

        while true {
            if cancelCheck?() == true || (!allowWhileTaskCancelled && Task.isCancelled) {
                throw CancellationError()
            }
            let bytesRead = read(srcFD, buffer, bufferSize)
            if bytesRead < 0 {
                if errno == EINTR { continue }
                return false
            }
            if bytesRead == 0 {
                break
            }
            var offset = 0
            while offset < bytesRead {
                let bytesWritten = write(dstFD, buffer.advanced(by: offset), bytesRead - offset)
                if bytesWritten < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                if bytesWritten == 0 {
                    return false
                }
                offset += bytesWritten
            }
            copiedBytes += Int64(bytesRead)
            if let byteProgressHandler, totalBytes > 0 {
                let now = CFAbsoluteTimeGetCurrent()
                if now - lastReportedTime >= 0.1 || copiedBytes >= totalBytes {
                    lastReportedTime = now
                    byteProgressHandler(copiedBytes, totalBytes, itemName)
                }
            }
        }
        _ = fchmod(dstFD, mode)
        if batchContext?.syncEachFile ?? syncAfterWrite {
            if fsync(dstFD) != 0 {
                let syncErr = errno
                if syncErr != EINVAL && syncErr != ENOTSUP {
                    return false
                }
            }
        }
        return true
    }

    private static func isSymbolicLink(at url: URL) -> Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return false }
        return (info.st_mode & S_IFMT) == S_IFLNK
    }

    /// Rejects symlinks so a write can never be redirected outside the intended item.
    /// The immediate parent is checked as well, since a symlinked directory would
    /// silently relocate the destination.
    private static func validateNoSymbolicLinks(
        at url: URL,
        includeParent: Bool,
        batchContext: FileIOBatchContext? = nil
    ) throws {
        if isSymbolicLink(at: url) {
            throw FileIOEngineError.symbolicLinkUnsupported
        }
        let parent = url.deletingLastPathComponent()
        if batchContext?.hasSafeAncestor(parent.path) == true {
            return
        }
        if includeParent, isSymbolicLink(at: parent) {
            throw FileIOEngineError.symbolicLinkUnsupported
        }
        try validateContainerAncestors(of: url, batchContext: batchContext)
    }

    /// Walks every path component from the app-container root down to `url` and rejects any
    /// symlink found on the way. Checking only the item and its immediate parent is not enough:
    /// a link placed deeper in the path (e.g. `Documents/a/b` where `Documents/a` is a symlink)
    /// would still redirect the write outside the container.
    ///
    /// Components *above* the container root are deliberately skipped — `/var` is a symlink to
    /// `/private/var` on stock iOS, so inspecting them would reject every container path.
    private static func validateContainerAncestors(of url: URL, batchContext: FileIOBatchContext? = nil) throws {
        let components = url.standardizedFileURL.pathComponents
        guard let applicationIndex = components.firstIndex(of: "Application"),
              applicationIndex >= 2,
              components[applicationIndex - 1] == "Data",
              components[applicationIndex - 2] == "Containers",
              applicationIndex + 1 < components.count else {
            return
        }

        var currentURL = URL(fileURLWithPath: "/", isDirectory: true)
        for (index, component) in components.enumerated() where component != "/" {
            currentURL.appendPathComponent(component)
            guard index >= applicationIndex + 1 else { continue }
            if isSymbolicLink(at: currentURL) {
                throw FileIOEngineError.symbolicLinkUnsupported
            }
        }
        batchContext?.markSafeAncestor(url.deletingLastPathComponent().path)
    }

    private func posixWriteData(_ data: Data, to path: String, mode: mode_t = 0o644) -> Bool {
        let fd = open(path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, mode)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        let ok = data.withUnsafeBytes { buffer in
            guard let baseAddress = buffer.baseAddress else { return true }
            var written = 0
            let total = buffer.count
            while written < total {
                let bytes = write(fd, baseAddress.advanced(by: written), total - written)
                if bytes < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                if bytes == 0 { return false }
                written += bytes
            }
            return true
        }
        if ok {
            if fsync(fd) != 0 {
                let syncErr = errno
                if syncErr != EINVAL && syncErr != ENOTSUP {
                    return false
                }
            }
        }
        return ok
    }

    private func removeExistingItem(at url: URL) throws {
        _ = ContainerStore.ensureContainerAccess(for: url.path, requireWrite: true)
        var st = stat()
        let lstatOK = (lstat(url.path, &st) == 0)
        if lstatOK, (st.st_mode & S_IFMT) == S_IFLNK {
            // Never follow a directory symlink into `removeItem` recursion or `opendir`.
            if unlink(url.path) != 0 {
                try fileManager.removeItem(at: url)
            }
            return
        }

        var isDir: ObjCBool = false
        let exists = lstatOK || fileManager.fileExists(atPath: url.path, isDirectory: &isDir)
        if lstatOK {
            isDir = ObjCBool((st.st_mode & S_IFMT) == S_IFDIR)
        }
        guard exists else { return }

        if isDir.boolValue {
            try? fileManager.removeItem(at: url)
            if lstat(url.path, &st) == 0 {
                posixRemoveDirectoryTree(at: url.path)
            }
        } else {
            _ = unlink(url.path)
            try? fileManager.removeItem(at: url)
        }
    }

    private func posixRemoveDirectoryTree(at path: String) {
        if let dir = opendir(path) {
            while let dp = readdir(dir) {
                let name = withUnsafePointer(to: &dp.pointee.d_name) { ptr in
                    String(cString: UnsafeRawPointer(ptr).assumingMemoryBound(to: CChar.self))
                }
                if name == "." || name == ".." { continue }
                let childPath = (path as NSString).appendingPathComponent(name)
                var st = stat()
                if lstat(childPath, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR {
                    posixRemoveDirectoryTree(at: childPath)
                } else {
                    _ = unlink(childPath)
                }
            }
            closedir(dir)
        }
        _ = rmdir(path)
    }

    public static func createDirectoryIfNeeded(at url: URL) throws {
        try createDirectoryIfNeeded(at: url, batchContext: nil)
    }

    private static func createDirectoryIfNeeded(
        at url: URL,
        batchContext: FileIOBatchContext?
    ) throws {
        let path = url.path
        if let ctx = batchContext, ctx.hasCreatedDirectory(path) {
            return
        }

        if let ctx = batchContext {
            if !ctx.hasVerifiedWritePath(path) {
                _ = ContainerStore.ensureContainerAccess(for: path, requireWrite: true)
                ctx.markVerifiedWritePath(path)
            }
        } else {
            _ = ContainerStore.ensureContainerAccess(for: path, requireWrite: true)
        }

        var st = stat()
        if stat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR {
            batchContext?.markCreatedDirectory(path)
            return
        }

        let fm = FileManager.default
        if fm.fileExists(atPath: path) { return }
        do {
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            batchContext?.markCreatedDirectory(path)
            return
        } catch {
            var currentPath = "/"
            for comp in url.pathComponents.filter({ $0 != "/" && !$0.isEmpty }) {
                currentPath += (currentPath == "/" ? "" : "/") + comp
                var st = stat()
                if stat(currentPath, &st) != 0 {
                    if mkdir(currentPath, 0o755) != 0 && errno != EEXIST {
                        throw error
                    }
                }
            }
            batchContext?.markCreatedDirectory(path)
        }
    }

    // MARK: - Async Background Single-Item Operations (Avoids Main-Thread Blocking)

    public func createFolder(at url: URL) async throws {
        try await Task.detached(priority: .userInitiated) {
            let parent = url.deletingLastPathComponent()
            _ = ContainerStore.ensureContainerAccess(for: parent.path, requireWrite: true)
            try Self.validateNoSymbolicLinks(at: parent, includeParent: false)
            try Self.createDirectoryIfNeeded(at: url)
        }.value
    }

    /// Returns `true` only when every item from a cut operation reached the destination.
    /// A cut must never delete its source when the engine skipped/failed an item, when the
    /// operation was cancelled, or when the source and destination are the same location.
    public func canDeleteCutSource(
        sourceURL: URL,
        destinationURL: URL,
        result: FileIOResult
    ) -> Bool {
        guard !result.isCancelled,
              result.failed.isEmpty,
              result.skipped.isEmpty,
              !result.succeeded.isEmpty else {
            return false
        }

        let source = sourceURL.standardizedFileURL
        let destination = destinationURL.standardizedFileURL
        if source == destination {
            return false
        }

        let sourcePath = source.path
        let sourcePrefix = sourcePath.hasSuffix("/") ? sourcePath : sourcePath + "/"
        if destination.path.hasPrefix(sourcePrefix) {
            return false
        }

        return true
    }

    public func renameItem(at sourceURL: URL, to destinationURL: URL) async throws {
        try await Task.detached(priority: .userInitiated) { [self] in
            _ = ContainerStore.ensureContainerAccess(for: sourceURL.path, requireWrite: true)
            _ = ContainerStore.ensureContainerAccess(for: sourceURL.deletingLastPathComponent().path, requireWrite: true)
            _ = ContainerStore.ensureContainerAccess(for: destinationURL.deletingLastPathComponent().path, requireWrite: true)

            let source = sourceURL.standardizedFileURL
            let destination = destinationURL.standardizedFileURL
            if source == destination {
                return
            }

            try Self.validateNoSymbolicLinks(at: source, includeParent: true)
            try Self.validateNoSymbolicLinks(at: destination, includeParent: true)

            // `rename(2)` silently replaces an existing file on POSIX. Use atomic `RENAME_EXCL`
            // so a race between existence check and rename cannot clobber another file.
            var destinationStat = stat()
            if self.fileManager.fileExists(atPath: destination.path)
                || lstat(destination.path, &destinationStat) == 0 {
                throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: destination.path])
            }

            if Darwin.renamex_np(source.path, destination.path, UInt32(RENAME_EXCL)) == 0 {
                return
            }
            let renameErr = errno
            if renameErr == EEXIST {
                throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: destination.path])
            }
            try self.fileManager.moveItem(at: source, to: destination)
        }.value
    }

    public func deleteItem(at url: URL) async throws {
        try await Task.detached(priority: .userInitiated) { [self] in
            try self.removeExistingItem(at: url)
            var st = stat()
            if self.fileManager.fileExists(atPath: url.path) || lstat(url.path, &st) == 0 {
                throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: url.path])
            }
        }.value
    }

    /// Ước lượng nhanh trước khi đè: số tệp mới, tệp sẽ ghi đè, tệp giống hệt (có thể bỏ qua) và dung lượng backup cần thiết.
    public func preflightMappedFiles(
        _ mappings: [(source: String, destination: String)],
        from sourceRoot: URL,
        to destinationRoot: URL,
        detectUnchanged: Bool = true
    ) async -> FileIOPreflightSummary {
        await Task.detached(priority: .userInitiated) {
            let srcBase = sourceRoot.standardizedFileURL
            let dstBase = destinationRoot.standardizedFileURL
            let srcPrefix = srcBase.path.hasSuffix("/") ? srcBase.path : srcBase.path + "/"
            let dstPrefix = dstBase.path.hasSuffix("/") ? dstBase.path : dstBase.path + "/"

            var totalFiles = 0
            var newFiles = 0
            var overwriteFiles = 0
            var unchangedFiles = 0
            var totalSourceBytes: Int64 = 0
            var estimatedBackupBytes: Int64 = 0

            for mapping in mappings {
                if Task.isCancelled { break }
                let relSrc = mapping.source.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let relDst = mapping.destination.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let srcParts = relSrc.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
                let dstParts = relDst.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
                guard !srcParts.isEmpty, !dstParts.isEmpty,
                      !srcParts.contains(".."), !dstParts.contains(".."),
                      !srcParts.contains("."), !dstParts.contains(".") else {
                    continue
                }
                let sourceFile = srcParts.reduce(srcBase) { $0.appendingPathComponent($1, isDirectory: false) }.standardizedFileURL
                let destFile = dstParts.reduce(dstBase) { $0.appendingPathComponent($1, isDirectory: false) }.standardizedFileURL
                guard sourceFile.path.hasPrefix(srcPrefix), destFile.path.hasPrefix(dstPrefix) else { continue }

                var srcSt = stat()
                guard lstat(sourceFile.path, &srcSt) == 0,
                      (srcSt.st_mode & S_IFMT) == S_IFREG else {
                    continue
                }
                totalFiles += 1
                let srcSize = max(Int64(0), Int64(srcSt.st_size))
                totalSourceBytes += srcSize

                var dstSt = stat()
                if lstat(destFile.path, &dstSt) == 0 {
                    if (dstSt.st_mode & S_IFMT) == S_IFREG {
                        if detectUnchanged, Self.filesHaveIdenticalContent(at: sourceFile, and: destFile) {
                            unchangedFiles += 1
                        } else {
                            overwriteFiles += 1
                            estimatedBackupBytes += max(Int64(0), Int64(dstSt.st_size))
                        }
                    } else {
                        overwriteFiles += 1
                        if (dstSt.st_mode & S_IFMT) == S_IFDIR {
                            estimatedBackupBytes += Self.directoryTreeByteSize(at: destFile)
                        }
                    }
                } else {
                    newFiles += 1
                }
            }

            return FileIOPreflightSummary(
                totalFiles: totalFiles,
                newFiles: newFiles,
                overwriteFiles: overwriteFiles,
                unchangedFiles: unchangedFiles,
                totalSourceBytes: totalSourceBytes,
                estimatedBackupBytes: estimatedBackupBytes
            )
        }.value
    }

    private static func directoryTreeByteSize(at url: URL) -> Int64 {
        var total: Int64 = 0
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
            options: []
        ) else {
            return 0
        }
        for case let child as URL in enumerator {
            if Task.isCancelled { break }
            if let rv = try? child.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
               rv.isSymbolicLink != true,
               rv.isRegularFile == true,
               let sz = rv.fileSize, sz > 0 {
                let (next, overflow) = total.addingReportingOverflow(Int64(sz))
                total = overflow ? Int64.max : next
            }
        }
        return total
    }

    /// Thực hiện copy/ghi đè từng tệp theo danh sách ánh xạ `(source, destination)` từ kế hoạch ghi đè.
    /// Hỗ trợ APFS clone/move O(1) từ thư mục staging, Smart Diff bỏ qua tệp giống hệt,
    /// `beforeWrite` dạng `throws` (chặn ghi đè khi sao lưu lỗi) và thực thi song song có giới hạn.
    public func applyMappedFiles(
        _ mappings: [(source: String, destination: String)],
        from sourceRoot: URL,
        to destinationRoot: URL,
        mergePolicy: FileIOMergePolicy = .mergeOverwrite,
        moveStagedSources: Bool = false,
        skipUnchanged: Bool = false,
        maxConcurrency: Int = 4,
        abortOnBackupFailure: Bool = true,
        progressHandler: (@Sendable (_ completedCount: Int, _ currentItemName: String) -> Void)? = nil,
        byteProgressHandler: FileIOByteProgressHandler? = nil,
        beforeWriteFile: (@Sendable (_ destinationURL: URL, _ existedBefore: Bool) throws -> Void)? = nil,
        beforeWriteItem: FileIOBeforeWriteItemHandler? = nil,
        conflictResolver: @escaping FileIOConflictResolver
    ) async -> FileIOResult {
        let cancelState = FileIOCancellationState()
        let conflictSession = FileIOConflictSession()
        self.shouldReplaceAllConflicts = false

        if Task.isCancelled {
            cancelState.cancel()
        }

        let effectiveSkipUnchanged = skipUnchanged || mergePolicy == .smartSync
        let boundedWorkers = max(1, min(maxConcurrency, 4))

        let workerTask = Task.detached(priority: .userInitiated) { [self] () -> FileIOResult in
            var result = FileIOResult()
            let batchContext = FileIOBatchContext(syncEachFile: false)
            let srcBase = sourceRoot.standardizedFileURL
            let dstBase = destinationRoot.standardizedFileURL
            let srcPrefix = srcBase.path.hasSuffix("/") ? srcBase.path : srcBase.path + "/"
            let dstPrefix = dstBase.path.hasSuffix("/") ? dstBase.path : dstBase.path + "/"

            _ = ContainerStore.ensureContainerAccess(for: srcBase.path, requireWrite: false)
            batchContext.markVerifiedReadPath(srcBase.path)
            _ = ContainerStore.ensureContainerAccess(for: dstBase.path, requireWrite: true)
            batchContext.markVerifiedWritePath(dstBase.path)

            // Bước 1: Kiểm tra tính hợp lệ, chống trùng đích/chồng cha-con & nguồn trùng lặp trước khi chạy song song
            var validatedPairs: [(source: URL, dest: URL)] = []
            validatedPairs.reserveCapacity(mappings.count)
            var seenNormalizedDests = Set<String>()
            var seenSourcePaths = Set<String>()
            var hasDuplicateSource = false
            var hasStructuralMappingError = false

            for mapping in mappings {
                if cancelState.isCancelled || result.isCancelled || Task.isCancelled {
                    result.isCancelled = true
                    break
                }

                let relSrc = mapping.source.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let relDst = mapping.destination.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let srcParts = relSrc.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
                let dstParts = relDst.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
                guard !srcParts.isEmpty, !dstParts.isEmpty else {
                    continue
                }
                if srcParts.contains("..") || dstParts.contains("..") ||
                    srcParts.contains(".") || dstParts.contains(".") {
                    result.failed.append(FileIOFailureRecord(
                        url: dstBase.appendingPathComponent(relDst),
                        reason: FileIOEngineError.invalidDestination.localizedDescription
                    ))
                    continue
                }

                let sourceFile = srcParts.reduce(srcBase) { $0.appendingPathComponent($1, isDirectory: false) }.standardizedFileURL
                let destFile = dstParts.reduce(dstBase) { $0.appendingPathComponent($1, isDirectory: false) }.standardizedFileURL
                guard sourceFile.path.hasPrefix(srcPrefix),
                      destFile.path.hasPrefix(dstPrefix) else {
                    result.failed.append(FileIOFailureRecord(
                        url: destFile,
                        reason: FileIOEngineError.invalidDestination.localizedDescription
                    ))
                    continue
                }

                let normDestKey = destFile.path.lowercased()
                if !seenNormalizedDests.insert(normDestKey).inserted {
                    hasStructuralMappingError = true
                    result.failed.append(FileIOFailureRecord(
                        url: destFile,
                        reason: FileIOEngineError.invalidDestination.localizedDescription
                    ))
                    continue
                }

                var srcSt = stat()
                guard lstat(sourceFile.path, &srcSt) == 0 else {
                    result.failed.append(FileIOFailureRecord(
                        url: sourceFile,
                        reason: "Source file does not exist or is inaccessible."
                    ))
                    continue
                }
                let srcType = srcSt.st_mode & S_IFMT
                if srcType == S_IFLNK {
                    result.failed.append(FileIOFailureRecord(
                        url: sourceFile,
                        reason: FileIOEngineError.symbolicLinkUnsupported.localizedDescription
                    ))
                    continue
                }
                guard srcType == S_IFREG else {
                    if srcType != S_IFDIR {
                        result.failed.append(FileIOFailureRecord(
                            url: sourceFile,
                            reason: "Unsupported source file type."
                        ))
                    }
                    continue
                }

                if !seenSourcePaths.insert(sourceFile.path.lowercased()).inserted {
                    hasDuplicateSource = true
                }
                validatedPairs.append((sourceFile, destFile))
            }

            // Loại các đường dẫn đích chồng cha-con (VD: `a/b` và `a/b/c`) trước khi chạy song song.
            var ancestorConflictDestKeys = Set<String>()
            let dstBaseLower = dstBase.path.lowercased()
            for key in seenNormalizedDests {
                var parent = (key as NSString).deletingLastPathComponent
                while parent.count > dstBaseLower.count {
                    if seenNormalizedDests.contains(parent) {
                        ancestorConflictDestKeys.insert(key)
                        ancestorConflictDestKeys.insert(parent)
                        break
                    }
                    parent = (parent as NSString).deletingLastPathComponent
                }
            }
            if !ancestorConflictDestKeys.isEmpty {
                hasStructuralMappingError = true
                for pair in validatedPairs where ancestorConflictDestKeys.contains(pair.dest.path.lowercased()) {
                    result.failed.append(FileIOFailureRecord(
                        url: pair.dest,
                        reason: FileIOEngineError.invalidDestination.localizedDescription
                    ))
                }
            }
            if hasStructuralMappingError {
                return result
            }
            let effectiveMoveSources = moveStagedSources && !hasDuplicateSource

            // Bước 2: Chạy tuần tự cho tới khi không còn cần hộp thoại hỏi từng tệp (replaceAll / skipExisting),
            // sau đó tăng tốc bằng worker pool song song có giới hạn (tối đa 4 luồng).
            var cursor = 0
            while cursor < validatedPairs.count {
                if cancelState.isCancelled || result.isCancelled || Task.isCancelled {
                    result.isCancelled = true
                    break
                }
                let canFanOutNow = boundedWorkers > 1
                    && (validatedPairs.count - cursor) > 1
                    && (conflictSession.shouldReplaceAllConflicts || mergePolicy == .skipExisting)
                if canFanOutNow {
                    break
                }

                let pair = validatedPairs[cursor]
                cursor += 1
                await self.processItem(
                    source: pair.source,
                    sourceIsDir: false,
                    destination: pair.dest,
                    conflictSession: conflictSession,
                    result: &result,
                    cancelState: cancelState,
                    progressHandler: progressHandler,
                    byteProgressHandler: byteProgressHandler,
                    conflictResolver: conflictResolver,
                    batchContext: batchContext,
                    beforeWriteFile: beforeWriteFile,
                    beforeWriteItem: beforeWriteItem,
                    mergePolicy: mergePolicy,
                    preferMoveSource: effectiveMoveSources,
                    skipUnchanged: effectiveSkipUnchanged,
                    maxConcurrency: boundedWorkers,
                    abortOnBackupFailure: abortOnBackupFailure
                )
            }

            if cursor < validatedPairs.count && !cancelState.isCancelled && !result.isCancelled {
                let remaining = Array(validatedPairs[cursor...])
                let acc = FileIOResultAccumulator(initial: result)
                let workerCount = min(boundedWorkers, remaining.count)

                await withTaskGroup(of: Void.self) { group in
                    var nextIdx = 0
                    for _ in 0..<workerCount {
                        guard nextIdx < remaining.count, !cancelState.isCancelled else { break }
                        let pair = remaining[nextIdx]
                        nextIdx += 1
                        group.addTask { [self] in
                            if cancelState.isCancelled || Task.isCancelled {
                                acc.markCancelled()
                                return
                            }
                            var localResult = FileIOResult()
                            await self.processItem(
                                source: pair.source,
                                sourceIsDir: false,
                                destination: pair.dest,
                                conflictSession: conflictSession,
                                result: &localResult,
                                cancelState: cancelState,
                                progressHandler: nil,
                                byteProgressHandler: byteProgressHandler,
                                conflictResolver: conflictResolver,
                                batchContext: batchContext,
                                beforeWriteFile: beforeWriteFile,
                                beforeWriteItem: beforeWriteItem,
                                mergePolicy: mergePolicy,
                                preferMoveSource: effectiveMoveSources,
                                skipUnchanged: effectiveSkipUnchanged,
                                maxConcurrency: boundedWorkers,
                                abortOnBackupFailure: abortOnBackupFailure
                            )
                            let totalDone = acc.merge(localResult)
                            progressHandler?(totalDone, pair.source.lastPathComponent)
                        }
                    }
                    while await group.next() != nil {
                        guard nextIdx < remaining.count, !cancelState.isCancelled else { continue }
                        let pair = remaining[nextIdx]
                        nextIdx += 1
                        group.addTask { [self] in
                            if cancelState.isCancelled || Task.isCancelled {
                                acc.markCancelled()
                                return
                            }
                            var localResult = FileIOResult()
                            await self.processItem(
                                source: pair.source,
                                sourceIsDir: false,
                                destination: pair.dest,
                                conflictSession: conflictSession,
                                result: &localResult,
                                cancelState: cancelState,
                                progressHandler: nil,
                                byteProgressHandler: byteProgressHandler,
                                conflictResolver: conflictResolver,
                                batchContext: batchContext,
                                beforeWriteFile: beforeWriteFile,
                                beforeWriteItem: beforeWriteItem,
                                mergePolicy: mergePolicy,
                                preferMoveSource: effectiveMoveSources,
                                skipUnchanged: effectiveSkipUnchanged,
                                maxConcurrency: boundedWorkers,
                                abortOnBackupFailure: abortOnBackupFailure
                            )
                            let totalDone = acc.merge(localResult)
                            progressHandler?(totalDone, pair.source.lastPathComponent)
                        }
                    }
                }
                result = acc.snapshot()
            }

            return result
        }

        return await withTaskCancellationHandler {
            await workerTask.value
        } onCancel: {
            cancelState.cancel()
            workerTask.cancel()
        }
    }

    // MARK: - Local Overwrite Plan (100% on-device path mapping)

    private static let overwriteAovBundles: Set<String> = [
        "com.garena.game.kgvn",
        "com.garena.game.kgvn.vn",
        "com.ngame.allstar.eu",
        "com.garena.game.kgtw",
        "com.garena.game.kgth",
        "com.garena.game.kgid",
        "com.tencent.ngame.ch",
    ]

    private static let overwriteContainerRoots: [String: String] = [
        "documents": "Documents",
        "library": "Library",
        "tmp": "tmp",
        "systemdata": "SystemData",
    ]

    private static let overwriteMetadataFiles: Set<String> = [
        "patch.json", "manifest.json", "settings.json",
    ]

    private static let overwriteKnownRootDirs: Set<String> = [
        "ages", "assetrefs", "databin", "assetbundle", "sound", "thanos",
        "prefab_characters", "behaviac", "lua_signed", "languages", "camera",
        "vanhoc_milo", "totorox_mod", "vannhoc_mod",
    ]

    private static let overwriteKnownRootFiles: Set<String> = [
        "version.txt", "heroinfolua.pkg.bytes", "kernellua.pkg.bytes", "stablesystems_3.pkg.bytes",
    ]

    private static let overwriteAovMarkers: Set<String> = {
        var set = overwriteKnownRootDirs.union(overwriteKnownRootFiles)
        set.formUnion(["resources", "commonactions", "sound_vn", "languages", "assetbundles"])
        return set
    }()

    private static let overwriteProtectedWrappers: Set<String> = {
        var set = overwriteAovMarkers
        set.formUnion(overwriteContainerRoots.keys)
        set.formUnion(["application", "appgroup", "systemappgroup", "payload"])
        return set
    }()

    private static let overwriteForbiddenBundleSuffixes: [String] = [
        ".bytes", ".assetbundle", ".bnk", ".xml", ".json", ".plist",
        ".txt", ".png", ".jpg", ".jpeg", ".lua", ".pkg", ".zip",
        ".3105", ".app", ".bundle", ".mses",
    ]

    private static let overwriteMinDatabinBytes = 32

    private static func cleanRelativeParts(_ raw: String) -> [String]? {
        guard !raw.isEmpty, !raw.contains("\0") else { return nil }
        let normalized = raw.replacingOccurrences(of: "\\", with: "/").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.hasPrefix("/") else { return nil }
        let parts = normalized.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard !parts.isEmpty else { return nil }
        if parts.contains(".") || parts.contains("..") { return nil }
        return parts
    }

    private static func isLikelyBundleSegment(_ segment: String) -> Bool {
        let low = segment.lowercased()
        if overwriteForbiddenBundleSuffixes.contains(where: { low.hasSuffix($0) }) {
            return false
        }
        let comps = segment.split(separator: ".", omittingEmptySubsequences: false)
        guard comps.count >= 3 else { return false }
        guard let first = comps.first, let firstChar = first.unicodeScalars.first,
              CharacterSet.letters.contains(firstChar) else {
            return false
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
        return comps.allSatisfy { !$0.isEmpty && $0.unicodeScalars.allSatisfy { allowed.contains($0) } }
    }

    private static func isVersionSegment(_ segment: String) -> Bool {
        let comps = segment.split(separator: ".", omittingEmptySubsequences: false)
        guard comps.count >= 2 else { return false }
        return comps.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
    }

    private static func parseVersionTuple(_ ver: String) -> [Int] {
        ver.split(separator: ".").map { Int($0) ?? 0 }
    }

    private static func compareVersionTuples(_ lhs: String, _ rhs: String) -> Bool {
        let a = parseVersionTuple(lhs)
        let b = parseVersionTuple(rhs)
        let count = max(a.count, b.count)
        for i in 0..<count {
            let va = i < a.count ? a[i] : 0
            let vb = i < b.count ? b[i] : 0
            if va != vb { return va < vb }
        }
        return false
    }

    private static func unwrapOuterWrappers(_ entries: [(String, [String])]) -> [(String, [String])] {
        var current = entries
        for _ in 0..<4 {
            guard let firstParts = current.first?.1, let firstSeg = firstParts.first else { break }
            let firstLow = firstSeg.lowercased()
            if overwriteProtectedWrappers.contains(firstLow)
                || isVersionSegment(firstSeg)
                || isLikelyBundleSegment(firstSeg) {
                break
            }
            guard current.allSatisfy({ $0.1.count > 1 && $0.1[0] == firstSeg }) else { break }
            current = current.map { ($0.0, Array($0.1.dropFirst())) }
        }
        return current
    }

    private static func stripContainerOrBundlePrefix(_ parts: [String]) -> ([String], String?) {
        guard !parts.isEmpty else { return (parts, nil) }
        let firstLow = parts[0].lowercased()
        if parts.count >= 3, ["application", "appgroup", "systemappgroup", "payload"].contains(firstLow) {
            let cand = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
            if !cand.isEmpty && cand != "." && cand != ".." {
                if firstLow != "payload" || isLikelyBundleSegment(cand) || overwriteAovBundles.contains(cand.lowercased()) {
                    return (Array(parts.dropFirst(2)), cand)
                }
            }
        }
        if parts.count >= 2 && (isLikelyBundleSegment(parts[0]) || overwriteAovBundles.contains(firstLow)) {
            return (Array(parts.dropFirst()), parts[0])
        }
        return (parts, nil)
    }

    private static func extractAovTail(_ parts: [String]) -> (isAov: Bool, srcVer: String?, tail: [String]) {
        guard !parts.isEmpty else { return (false, nil, parts) }
        let low = parts.map { $0.lowercased() }

        for (i, segL) in low.enumerated() where segL == "resources" && i + 1 < parts.count {
            let after = Array(parts.dropFirst(i + 1))
            if isVersionSegment(after[0]) {
                if after.count >= 2 {
                    return (true, after[0], Array(after.dropFirst()))
                }
                return (false, after[0], [])
            }
            return (true, nil, after)
        }

        if parts.count >= 2, isVersionSegment(parts[0]), overwriteAovMarkers.contains(parts[1].lowercased()) {
            return (true, parts[0], Array(parts.dropFirst()))
        }

        if parts.count >= 3 {
            for idx in 1..<(parts.count - 1) {
                if isVersionSegment(parts[idx]) && overwriteAovMarkers.contains(parts[idx + 1].lowercased()) {
                    return (true, parts[idx], Array(parts.dropFirst(idx + 1)))
                }
            }
        }

        let fl = low[0]
        if (overwriteKnownRootDirs.contains(fl) && parts.count >= 2)
            || (parts.count == 1 && overwriteKnownRootFiles.contains(fl)) {
            return (true, nil, parts)
        }

        return (false, nil, parts)
    }

    private static func stripMatchingSubfolderPrefix(_ destParts: [String], subParts: [String]) -> [String] {
        guard !destParts.isEmpty, !subParts.isEmpty else { return destParts }
        let dLow = destParts.map { $0.lowercased() }
        let sLow = subParts.map { $0.lowercased() }
        for startIdx in 0..<sLow.count {
            let subSlice = Array(sLow[startIdx...])
            if dLow.count > subSlice.count && Array(dLow.prefix(subSlice.count)) == subSlice {
                return Array(destParts.dropFirst(subSlice.count))
            }
        }
        return destParts
    }

    /// Tính toán kế hoạch ánh xạ 1-1 hoàn toàn trên thiết bị (không cần gửi danh sách path lên server).
    static func computeLocalOverwritePlan(
        sourcePaths: [String],
        targetPaths: [String],
        targetBundleId: String?,
        targetSubfolder: String?,
        sourceSizes: [String: Int]?,
        sourceSmallScenePayloads: [String: Data] = [:]
    ) -> OverwritePlanResponse {
        var skipped: [String] = []
        var validEntries: [(String, [String])] = []

        for orig in sourcePaths {
            guard let parts = cleanRelativeParts(orig) else {
                skipped.append(orig)
                continue
            }
            if parts.contains(where: { $0.lowercased() == "__macosx" }) {
                skipped.append(orig)
                continue
            }
            let base = parts.last ?? ""
            if base == ".DS_Store" || base.hasPrefix("._") {
                skipped.append(orig)
                continue
            }
            if parts.count == 1 && overwriteMetadataFiles.contains(base.lowercased()) {
                skipped.append(orig)
                continue
            }
            validEntries.append((orig, parts))
        }

        let unwrapped = unwrapOuterWrappers(validEntries)
        var stripped: [(String, [String])] = []
        var detectedBundles = Set<String>()
        for (orig, parts) in unwrapped {
            let (inner, bundle) = stripContainerOrBundlePrefix(parts)
            if let bundle { detectedBundles.insert(bundle.lowercased()) }
            stripped.append((orig, inner))
        }
        stripped = unwrapOuterWrappers(stripped)

        let subParts = targetSubfolder.flatMap(cleanRelativeParts) ?? []
        let subLow = subParts.map { $0.lowercased() }
        let parsedTargets = targetPaths.compactMap(cleanRelativeParts)

        let hasDocuments = subLow.contains("documents") || parsedTargets.contains { $0[0].lowercased() == "documents" }
        let hasLibrary = subLow.contains("library") || parsedTargets.contains { $0[0].lowercased() == "library" }
        let hasContainerRoots = hasDocuments || hasLibrary || parsedTargets.contains { $0[0].lowercased() == "tmp" }

        var targetVersions = Set<String>()
        var hasUnversionedResourcesDir = false

        for parts in parsedTargets {
            let combined = subParts + parts
            for i in 0..<combined.count where combined[i].lowercased() == "resources" && i + 1 < combined.count {
                let nxt = combined[i + 1]
                if isVersionSegment(nxt) {
                    targetVersions.insert(nxt)
                } else if overwriteKnownRootDirs.contains(nxt.lowercased()) || overwriteKnownRootFiles.contains(nxt.lowercased()) {
                    hasUnversionedResourcesDir = true
                }
            }
            if subLow.isEmpty || subLow.last == "resources" {
                if isVersionSegment(parts[0]) {
                    targetVersions.insert(parts[0])
                }
            }
        }
        for i in 0..<subParts.count where subParts[i].lowercased() == "resources" && i + 1 < subParts.count {
            if isVersionSegment(subParts[i + 1]) {
                targetVersions.insert(subParts[i + 1])
            }
        }

        let activeTargetVer = targetVersions.max(by: compareVersionTuples)

        let destResourcesBase: [String]?
        let destInsideVersion: String?
        if let lastSub = subParts.last, subLow.last != "resources", isVersionSegment(lastSub) {
            destResourcesBase = []
            destInsideVersion = lastSub
        } else if subLow.last == "resources" {
            destResourcesBase = []
            destInsideVersion = nil
        } else if let docIdx = subLow.firstIndex(of: "documents") {
            let afterDoc = Array(subLow.dropFirst(docIdx + 1))
            if afterDoc == ["resources"] {
                destResourcesBase = []
            } else if afterDoc.isEmpty {
                destResourcesBase = ["Resources"]
            } else {
                destResourcesBase = parsedTargets.contains { $0[0].lowercased() == "resources" } ? ["Resources"] : []
            }
            destInsideVersion = nil
        } else if hasContainerRoots {
            destResourcesBase = ["Documents", "Resources"]
            destInsideVersion = nil
        } else {
            destResourcesBase = nil
            destInsideVersion = nil
        }

        let cleanBundle = (targetBundleId ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let isAovTarget = overwriteAovBundles.contains(cleanBundle)
            || !detectedBundles.intersection(overwriteAovBundles).isEmpty
            || !targetVersions.isEmpty

        // Map VGVD có bốn marker 8 byte. Dùng cùng bộ nhận dạng với luồng gộp,
        // chỉ lấy bằng chứng từ các đường dẫn nguồn đã kiểm tra, trước remap version.
        var canonicalScenePaths: [String: String] = [:]
        var sceneSizes: [String: UInt64] = [:]
        var markerPayloads: [String: Data] = [:]
        if isAovTarget {
            for (orig, parts) in stripped {
                guard let size = sourceSizes?[orig], size >= 0,
                      let canonical = AovModMergerEngine.normalizeAovPath(
                        parts.joined(separator: "/"), fallbackVersion: activeTargetVer ?? "1.64.1"
                      )?.lowercased(),
                      canonical.contains("/assetbundle/scene/") else { continue }
                canonicalScenePaths[orig] = canonical
                sceneSizes[canonical] = UInt64(size)
                if size == 8, let payload = sourceSmallScenePayloads[orig] {
                    markerPayloads[canonical] = payload
                }
            }
        }
        let retainedMapMarkers = AovModMergerEngine.completeMapMarkerPaths(
            entrySizes: sceneSizes, markerPayloads: markerPayloads
        )

        var filtered: [(String, [String])] = []
        for (orig, parts) in stripped {
            let lowParts = parts.map { $0.lowercased() }
            if parts.count == 1 && overwriteMetadataFiles.contains(lowParts[0]) {
                skipped.append(orig)
                continue
            }
            if isAovTarget {
                let joinedLow = lowParts.joined(separator: "/")
                if ("/" + joinedLow).contains("/assetbundle/misc/loadingnoticecombined")
                    || ("/" + joinedLow).contains("/sound/android/") {
                    skipped.append(orig)
                    continue
                }
                if let sizeVal = sourceSizes?[orig] {
                    if sizeVal < overwriteMinDatabinBytes && lowParts.dropLast().contains("databin") {
                        skipped.append(orig)
                        continue
                    }
                    if sizeVal > 0 && sizeVal < 64
                        && ("/" + joinedLow).contains("/assetbundle/scene/")
                        && (lowParts.last?.hasSuffix(".assetbundle") == true)
                        && !retainedMapMarkers.contains(canonicalScenePaths[orig] ?? "") {
                        skipped.append(orig)
                        continue
                    }
                }
            }
            filtered.append((orig, parts))
        }

        guard !filtered.isEmpty else {
            return OverwritePlanResponse(
                ok: true,
                mappings: [],
                skipped: skipped,
                detectedSourceVersion: nil,
                resolvedTargetVersion: activeTargetVer,
                note: "Không có tệp hợp lệ nào để ghi đè sau khi lọc file rác.",
                user: nil
            )
        }

        var parsedAov: [(orig: String, parts: [String], isAov: Bool, srcVer: String?, tail: [String])] = []
        var sourceVersions = Set<String>()
        var hasAnyAov = false
        for (orig, parts) in filtered {
            let (isAov, srcVer, tail) = extractAovTail(parts)
            if isAov { hasAnyAov = true }
            if let srcVer { sourceVersions.insert(srcVer) }
            parsedAov.append((orig, parts, isAov, srcVer, tail))
        }

        let detectedSrcVer = sourceVersions.max(by: compareVersionTuples)
        let resolvedVer = destInsideVersion ?? activeTargetVer ?? detectedSrcVer

        var mappings: [OverwriteMapping] = []
        var seenDests: [String: Int] = [:]

        for item in parsedAov {
            var destParts: [String]
            let firstLow = item.parts[0].lowercased()

            if item.isAov && (!item.tail.isEmpty || overwriteKnownRootFiles.contains(item.parts.last?.lowercased() ?? "")) {
                if destInsideVersion != nil {
                    destParts = item.tail
                } else {
                    var fileVer: String?
                    if let sv = item.srcVer, targetVersions.contains(sv) {
                        fileVer = sv
                    } else if let av = activeTargetVer {
                        fileVer = av
                    } else if let sv = item.srcVer {
                        fileVer = sv
                    } else {
                        fileVer = detectedSrcVer
                    }

                    let basePrefix: [String]
                    if let drb = destResourcesBase {
                        basePrefix = drb
                    } else if let root = overwriteContainerRoots[firstLow] {
                        basePrefix = [root, "Resources"]
                    } else if isAovTarget {
                        basePrefix = ["Documents", "Resources"]
                    } else {
                        basePrefix = firstLow == "resources" ? ["Resources"] : []
                    }

                    if hasUnversionedResourcesDir && item.srcVer == nil && targetVersions.isEmpty {
                        fileVer = nil
                    }

                    if let fv = fileVer {
                        if destResourcesBase != nil || isAovTarget || firstLow == "resources" || item.parts.count > item.tail.count {
                            destParts = basePrefix + [fv] + item.tail
                        } else {
                            destParts = [fv] + item.tail
                        }
                    } else {
                        destParts = basePrefix + item.tail
                    }
                }
            } else {
                if let root = overwriteContainerRoots[firstLow] {
                    destParts = stripMatchingSubfolderPrefix([root] + Array(item.parts.dropFirst()), subParts: subParts)
                } else if hasContainerRoots && subParts.isEmpty {
                    destParts = ["Documents"] + item.parts
                } else {
                    destParts = item.parts
                }
            }

            if destParts.isEmpty || destParts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) {
                skipped.append(item.orig)
                continue
            }

            let destRel = destParts.joined(separator: "/")
            let mapping = OverwriteMapping(source: item.orig, destination: destRel)
            if let existingIdx = seenDests[destRel] {
                mappings[existingIdx] = mapping
            } else {
                seenDests[destRel] = mappings.count
                mappings.append(mapping)
            }
        }

        let note = (hasAnyAov && resolvedVer != nil)
            ? "Đã ánh xạ \(mappings.count) tệp trên máy (phiên bản đích: \(resolvedVer!))."
            : "Đã ánh xạ \(mappings.count) tệp trên máy."

        return OverwritePlanResponse(
            ok: true,
            mappings: mappings,
            skipped: skipped,
            detectedSourceVersion: detectedSrcVer,
            resolvedTargetVersion: resolvedVer,
            note: note,
            user: nil
        )
    }
}

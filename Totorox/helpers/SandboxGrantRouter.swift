import Foundation
import Darwin

/// Routes container path access requests.
///
/// Architecture notes for maintainers / AI agents:
/// - Legacy `bad_query` has been completely removed from Totorox. Do NOT re-introduce it.
/// - iOS 15–18 (`majorVersion < 26`) and iOS 27.3 beta 2 – 27.3 RC (where Apple
///   patched `worse_query`, train `24C` outside `5000..<5049`) use the vendored
///   `hotd0g` sandbox escape (`Hotd0g.swift`, `exploit/hotd0g/`) as primary backend.
/// - iOS 26.0–27.3 beta 1 try `worse_query` first (confirmed via a real
///   `open(2)` probe before any handle is cached in `ContainerStore.activeGrantHandles`),
///   and silently fall back to `hotd0g` if `worse_query` fails or has no App Group.
enum SandboxGrantRouter {

    private static let stateLock = NSLock()
    private static var lastBackendValue: String?
    private static var hasVerifiedGrantThisSession: Bool = false
    private static var consecutiveNoTokenFailures: Int = 0
    private static var noTokenExhaustedForSession: Bool = false
    private static var hotd0gIssuedHandles: Set<Int64> = []

    private struct NegativeEntry {
        let code: Int64
        let expiresAt: Date
    }
    private static var negativeGrants: [String: NegativeEntry] = [:]
    private static let negativeTTL: TimeInterval = 60

    /// System root ancestors that never carry a usable container token.
    private static let unGrantableAncestors: Set<String> = [
        "/", "/private", "/var", "/private/var",
        "/var/mobile", "/private/var/mobile",
        "/var/containers", "/private/var/containers",
        "/var/mobile/Containers", "/private/var/mobile/Containers",
        "/var/mobile/Containers/Data", "/private/var/mobile/Containers/Data",
        "/var/mobile/Containers/Shared", "/private/var/mobile/Containers/Shared",
        "/Applications", "/System", "/usr", "/private/etc", "/etc"
    ]

    // MARK: - Diagnostics

    static var lastBackend: String? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return lastBackendValue
    }

    static var isNoTokenExhaustedForSession: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return noTokenExhaustedForSession
    }

    static func resetSessionState() {
        stateLock.lock()
        negativeGrants.removeAll()
        consecutiveNoTokenFailures = 0
        noTokenExhaustedForSession = false
        stateLock.unlock()
        Hotd0g.resetFallbackState()
    }

    // MARK: - Negative cache

    private static func negativeKey(_ path: String, requireWrite: Bool) -> String {
        let canonical = (path.hasSuffix("/") && path.count > 1) ? String(path.dropLast()) : path
        return requireWrite ? canonical + "|w" : canonical + "|r"
    }

    private static func cachedFailure(path: String, requireWrite: Bool) -> Int64? {
        let key = negativeKey(path, requireWrite: requireWrite)
        stateLock.lock()
        defer { stateLock.unlock() }
        guard let entry = negativeGrants[key] else { return nil }
        if entry.expiresAt > Date() { return entry.code }
        negativeGrants.removeValue(forKey: key)
        return nil
    }

    private static func rememberFailure(_ code: Int64, path: String, requireWrite: Bool) {
        guard code < 0 else { return }
        let key = negativeKey(path, requireWrite: requireWrite)
        stateLock.lock()
        if negativeGrants.count > 4096 {
            let now = Date()
            negativeGrants = negativeGrants.filter { $0.value.expiresAt > now }
        }
        negativeGrants[key] = NegativeEntry(
            code: code,
            expiresAt: Date().addingTimeInterval(
                code == -3 || code == -4
                    || code == Int64(WQ_ERR_NO_RESULT) || code == Int64(WQ_ERR_NO_TOKEN)
                    ? 600 : negativeTTL
            )
        )
        stateLock.unlock()
    }

    private static func targetExists(_ path: String) -> Bool {
        var st = stat()
        errno = 0
        if stat(path, &st) == 0 { return true }
        return errno == EPERM || errno == EACCES
    }

    private static func isGrantableAncestor(_ ancestor: String) -> Bool {
        guard ancestor.count > 1 else { return false }
        return !unGrantableAncestors.contains(ancestor)
    }

    /// Auxiliary system/csstore discovery locations that can legitimately return
    /// `-6 WQ_ERR_NO_TOKEN` on some builds without meaning `worse_query` is broken
    /// for app containers under `/var/mobile/Containers/Data/Application`.
    static func isAuxiliaryDiscoveryPath(_ path: String) -> Bool {
        var clean = (path.hasSuffix("/") && path.count > 1) ? String(path.dropLast()) : path
        if clean.hasPrefix("/private/var/") {
            clean = String(clean.dropFirst("/private".count))
        }
        let prefixes = [
            "/var/mobile/Containers/Data/InternalDaemon",
            "/var/mobile/Containers/Data/System",
            "/var/db/lsd",
            "/var/mobile/Library/Caches"
        ]
        return prefixes.contains { clean == $0 || clean.hasPrefix($0 + "/") }
    }

    static func shouldAffectSessionNoTokenBudget(path: String) -> Bool {
        !isAuxiliaryDiscoveryPath(path)
    }

    // MARK: - Grant

    /// Grants access to `path` via `worse_query`. Returns a handle `>= 0` on success, `< 0` on failure.
    static func grant(path: String, requireWrite: Bool = false) -> Int64 {
        grantImpl(path: path, requireWrite: requireWrite, didRotateGroup: false, didRepairCache: false)
    }

    private static func grantImpl(path: String,
                                  requireWrite: Bool,
                                  didRotateGroup: Bool,
                                  didRepairCache: Bool) -> Int64 {
        guard path.count > 1, path.hasPrefix("/") else { return -1 }

        // iOS 15–18 and iOS 27.3 beta 2 – 27.3 RC: hotd0g is primary.
        if Hotd0g.isActiveRoute {
            return grantViaHotd0g(path: path, requireWrite: requireWrite)
        }

        let exists = targetExists(path)
        if !exists && !requireWrite {
            return -1
        }

        if let cached = cachedFailure(path: path, requireWrite: requireWrite) {
            return cached
        }

        var grantPath = path
        if !exists {
            let ancestor = nearestExistingAncestor(of: path)
            guard isGrantableAncestor(ancestor) else {
                log("grant: skip write target with no grantable ancestor \(path) -> \(ancestor)")
                rememberFailure(-1, path: path, requireWrite: requireWrite)
                return -1
            }
            grantPath = ancestor
        }

        if isNoTokenExhaustedForSession {
            if let fallback = tryHotd0gFallback(path: grantPath, requireWrite: requireWrite) {
                return fallback
            }
            let code = Int64(WQ_ERR_NO_TOKEN)
            rememberFailure(code, path: path, requireWrite: requireWrite)
            return code
        }

        guard let group = WorseQuery.grantGroup else {
            if let fallback = tryHotd0gFallback(path: grantPath, requireWrite: requireWrite) {
                return fallback
            }
            rememberFailure(-1, path: path, requireWrite: requireWrite)
            return -1
        }

        let result: Int64
        switch attemptWorseQuery(path: grantPath,
                                 group: group,
                                 requireWrite: requireWrite) {
        case .granted(let handle):
            stateLock.lock()
            hasVerifiedGrantThisSession = true
            consecutiveNoTokenFailures = 0
            noTokenExhaustedForSession = false
            stateLock.unlock()
            return handle
        case .failed(let code):
            result = code != 0 ? code : -1
        }

        let countAgainstSession = shouldAffectSessionNoTokenBudget(path: grantPath)

        if countAgainstSession,
           result == Int64(WQ_ERR_NO_TOKEN), !didRepairCache,
           let currentGroup = WorseQuery.grantGroup,
           WorseQuery.resetAccessCache(group: currentGroup) {
            return grantImpl(path: path,
                             requireWrite: requireWrite,
                             didRotateGroup: didRotateGroup,
                             didRepairCache: true)
        }

        if countAgainstSession,
           result == Int64(WQ_ERR_NO_TOKEN), !didRotateGroup,
           WorseQuery.rotateGrantGroup() {
            return grantImpl(path: path,
                             requireWrite: requireWrite,
                             didRotateGroup: true,
                             didRepairCache: didRepairCache)
        }

        // Fall back to hotd0g once all worse_query repair/rotation retries fail.
        if let fallback = tryHotd0gFallback(path: grantPath, requireWrite: requireWrite) {
            return fallback
        }

        if countAgainstSession, result == Int64(WQ_ERR_NO_TOKEN) {
            let groupBudget = max(WorseQuery.usableGroups().count, 3)
            var becameExhausted = false
            stateLock.lock()
            if !hasVerifiedGrantThisSession {
                consecutiveNoTokenFailures += 1
                if consecutiveNoTokenFailures >= groupBudget && !noTokenExhaustedForSession {
                    noTokenExhaustedForSession = true
                    becameExhausted = true
                }
            }
            stateLock.unlock()
            if becameExhausted {
                log("grant: worse_query returned WQ_ERR_NO_TOKEN across all usable groups — pausing symlink-swap grants until refresh")
            }
        }

        rememberFailure(result, path: path, requireWrite: requireWrite)
        return result
    }

    private static func tryHotd0gFallback(path: String, requireWrite: Bool) -> Int64? {
        guard Hotd0g.isFallbackSupported else { return nil }
        let handle = grantViaHotd0g(path: path, requireWrite: requireWrite, rememberOnFailure: false)
        return handle >= 0 ? handle : nil
    }

    static func release(_ handle: Int64) {
        // hotd0g extensions are consumed for the process lifetime and are not
        // tracked by worse_query (whether used as primary or fallback).
        stateLock.lock()
        let isHotd0gHandle = hotd0gIssuedHandles.contains(handle)
        stateLock.unlock()
        guard !isHotd0gHandle,
              !Hotd0g.isActiveRoute,
              ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26 else { return }
        WorseQuery.release(handle)
    }

    // MARK: - hotd0g backend (primary on iOS 15–18 & 27.3b2–RC; fallback on 26–27.3b1)

    private static func grantViaHotd0g(path: String,
                                       requireWrite: Bool,
                                       rememberOnFailure: Bool = true) -> Int64 {
        guard Hotd0g.isActiveRoute || Hotd0g.isFallbackSupported else { return -1 }
        if verifyAccess(path: path, requireWrite: requireWrite) == 0 {
            return 1
        }
        if rememberOnFailure, let cached = cachedFailure(path: path, requireWrite: requireWrite) { return cached }

        let result = Hotd0g.grant(path: path, requireWrite: requireWrite)
        guard result.granted else {
            log("grant: hotd0g failed path=\(path) requireWrite=\(requireWrite) detail=\(result.detail)")
            if rememberOnFailure {
                rememberFailure(-1, path: path, requireWrite: requireWrite)
            }
            return -1
        }

        let check = verifyAccess(path: path, requireWrite: requireWrite)
        guard check == 0 else {
            log("grant: hotd0g route=\(result.route) did not cover path=\(path) errno=\(-check)")
            if rememberOnFailure {
                rememberFailure(check, path: path, requireWrite: requireWrite)
            }
            return -1
        }
        let handle = result.handle >= 0 ? result.handle : 1
        stateLock.lock()
        hotd0gIssuedHandles.insert(handle)
        stateLock.unlock()
        let backendLabel = Hotd0g.isActiveRoute ? "hotd0g-" + result.route : "hotd0g-fallback-" + result.route
        record(backend: backendLabel, handle: handle)
        return handle
    }

    // MARK: - Internals

    private enum Attempt {
        case granted(Int64)
        case failed(Int64)
    }

    private static func attemptWorseQuery(path: String,
                                          group: String,
                                          requireWrite: Bool) -> Attempt {
        let majorVersion = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        let variants = WorseQuery.variantOrder(
            majorVersion: majorVersion,
            preferred: WorseQuery.preferredVariant,
            probe: WorseQuery.tokenProbe
        )
        var lastCode = Int64(WQ_ERR_NO_TOKEN)
        var didRepairCacheInAttempt = false

        for (index, variant) in variants.enumerated() {
            var handle = WorseQuery.grantVariant(path: path, group: group, variant: variant)
            if handle == Int64(WQ_ERR_CACHE_UNUSABLE), !didRepairCacheInAttempt {
                didRepairCacheInAttempt = true
                let repaired = WorseQuery.resetAccessCache(group: group)
                log("grant: access cache repaired automatically" +
                    (repaired ? "" : " — FAILED: " + WorseQuery.lastError()))
                if repaired {
                    handle = WorseQuery.grantVariant(path: path, group: group, variant: variant)
                }
            }

            guard handle >= 0 else {
                lastCode = handle
                log("grant: worse_query failed path=\(path) group=\(group) " +
                    "variant=\(variant.label) code=\(handle) \(WorseQuery.errorName(handle)) " +
                    "detail=\(WorseQuery.lastError())")

                if index + 1 < variants.count {
                    let nextVariant = variants[index + 1]
                    if majorVersion >= 27,
                       nextVariant == variant.opposite,
                       !WorseQuery.shouldRetryAnyPath(handle) {
                        return .failed(handle)
                    }
                    continue
                }
                return .failed(handle)
            }

            let accessError = verifyAccess(path: path, requireWrite: requireWrite)
            if accessError == 0 {
                WorseQuery.noteVariant(variant.rawValue)
                record(backend: "worse_query",
                       handle: handle,
                       variant: variant.rawValue,
                       group: group)
                return .granted(handle)
            }

            release(handle)
            lastCode = accessError
            log("grant: worse_query handle=\(handle) variant=\(variant.label) group=\(group) " +
                "does not cover path=\(path) requireWrite=\(requireWrite) " +
                "errno=\(-accessError)")
            if index + 1 < variants.count,
               accessError == -Int64(EPERM) || accessError == -Int64(EACCES) || majorVersion < 27 {
                continue
            }
            return .failed(accessError)
        }

        return .failed(lastCode)
    }

    static func nearestExistingAncestor(of path: String) -> String {
        var current = (path.hasSuffix("/") && path.count > 1) ? String(path.dropLast()) : path
        guard !current.isEmpty else { return "/" }
        var st = stat()
        while current.count > 1 {
            if lstat(current, &st) == 0 {
                return current
            }
            let parent = (current as NSString).deletingLastPathComponent
            if parent.isEmpty || parent == current {
                return "/"
            }
            current = parent
        }
        return "/"
    }

    /// Confirms that a granted extension unlocks `path` with `R_OK` or `R_OK | W_OK`.
    static func verifyAccess(path: String, requireWrite: Bool = false) -> Int64 {
        #if targetEnvironment(simulator)
        return 0
        #else
        let mode: Int32 = requireWrite ? (R_OK | W_OK) : R_OK
        let checkedPath = ContainerDiscoveryMerger.canonicalPath(path)
        var resolvedPath = checkedPath

        errno = 0
        if access(checkedPath, mode) != 0 {
            let initialErrno = errno
            if initialErrno == ENOENT {
                let ancestor = nearestExistingAncestor(of: checkedPath)
                guard ancestor != "/", ancestor != "/private",
                      ancestor != "/var", ancestor != "/private/var" else {
                    return accessDenialError(forErrno: initialErrno)
                }
                errno = 0
                if access(ancestor, mode) != 0 {
                    return accessDenialError(forErrno: errno)
                }
                resolvedPath = ancestor
            } else if requireWrite && (initialErrno == EACCES || initialErrno == EPERM) {
                var st = stat()
                let parent = (checkedPath as NSString).deletingLastPathComponent
                guard lstat(checkedPath, &st) == 0,
                      (st.st_mode & S_IFMT) == S_IFREG,
                      (st.st_mode & 0o222) == 0,
                      access(checkedPath, R_OK) == 0,
                      !parent.isEmpty, parent != "/", parent != "/private",
                      parent != "/var", parent != "/private/var" else {
                    return accessDenialError(forErrno: initialErrno)
                }
                errno = 0
                if access(parent, mode) != 0 {
                    return accessDenialError(forErrno: errno)
                }
                resolvedPath = parent
            } else if !requireWrite && initialErrno == EACCES {
                // WQFiles verifies read grants via open(O_RDONLY) treating only EPERM as
                // sandbox denial; EACCES on POSIX mode can still yield a valid openProbe.
                resolvedPath = checkedPath
            } else {
                return accessDenialError(forErrno: initialErrno)
            }
        }

        return openProbeError(resolvedPath, requireWrite: requireWrite)
        #endif
    }

    private static func openProbeError(_ path: String, requireWrite: Bool = false) -> Int64 {
        var st = stat()
        let isDir = (lstat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR)
        var flags = O_RDONLY | O_CLOEXEC | O_NOFOLLOW
        if isDir {
            flags |= O_DIRECTORY
        } else if requireWrite {
            flags = O_RDWR | O_CLOEXEC | O_NOFOLLOW
        }
        errno = 0
        let fd = open(path, flags)
        if fd >= 0 {
            close(fd)
            return 0
        }
        let code = errno
        if code == EACCES { return 0 }
        return -Int64(code == 0 ? EPERM : code)
    }

    /// Maps a failed `access(2)` errno to a negative code for permission denials, or `0` otherwise.
    static func accessDenialError(forErrno code: Int32) -> Int64 {
        switch code {
        case EPERM, EACCES:
            return -Int64(code)
        default:
            return 0
        }
    }

    private static func record(backend: String,
                               handle: Int64,
                               variant: Int32 = -1,
                               group: String? = nil) {
        stateLock.lock()
        lastBackendValue = backend
        stateLock.unlock()
        log("grant: backend=\(backend) variant=\(variant) group=\(group ?? "-") handle=\(handle)")
    }
}

import XCTest
@testable import Totorox

/// Tests for the `worse_query` path helpers, `SandboxGrantRouter` access checks,
/// and `ExploitSupportPolicy` build-train boundaries on iOS 16–27.3 RC.
///
/// These never touch the private ContainerManager API: the C helpers under test
/// only manipulate a temporary directory, so everything runs on the simulator.
final class WorseQueryTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("wq-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root = root {
            try? FileManager.default.removeItem(at: root)
        }
        try super.tearDownWithError()
    }

    // MARK: - Helpers

    private func cachesPath() -> String {
        root.appendingPathComponent("group/Library/Caches", isDirectory: true).path
    }

    private func makeCachesDirectory() throws {
        try FileManager.default.createDirectory(
            atPath: cachesPath(),
            withIntermediateDirectories: true
        )
    }

    private func makeTarget(_ name: String) throws -> String {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.path
    }

    private func swap(_ caches: String, _ target: String, requireExists: Bool) -> Bool {
        WorseQuery.swapCaches(at: caches, to: target, requireTargetExists: requireExists)
    }

    private func restore(_ caches: String) -> Bool {
        WorseQuery.restoreCaches(at: caches)
    }

    private func recover(_ caches: String) -> Bool {
        WorseQuery.recoverCaches(at: caches)
    }

    private func isSymlink(_ path: String) -> Bool {
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        return (attributes?[.type] as? FileAttributeType) == .typeSymbolicLink
    }

    private func isDirectory(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
        return exists && isDir.boolValue
    }

    // MARK: - Swap

    func testSwapCreatesSymlinkToTarget() throws {
        try makeCachesDirectory()
        let target = try makeTarget("target")

        XCTAssertTrue(swap(cachesPath(), target, requireExists: true))
        XCTAssertTrue(isSymlink(cachesPath()))
        XCTAssertEqual(
            try FileManager.default.destinationOfSymbolicLink(atPath: cachesPath()),
            target
        )
    }

    func testSwapRejectsMissingTargetWhenRequired() throws {
        try makeCachesDirectory()

        let missing = root.appendingPathComponent("does-not-exist").path
        XCTAssertFalse(swap(cachesPath(), missing, requireExists: true))
        XCTAssertTrue(isDirectory(cachesPath()))
        XCTAssertFalse(isSymlink(cachesPath()))
    }

    func testSwapAllowsMissingTargetWhenNotRequired() throws {
        try makeCachesDirectory()
        let missing = root.appendingPathComponent("not-created-yet").path

        XCTAssertTrue(swap(cachesPath(), missing, requireExists: false))
        XCTAssertTrue(isSymlink(cachesPath()))
    }

    func testSwapReplacesStaleSymlink() throws {
        try makeCachesDirectory()
        let first = try makeTarget("first")
        let second = try makeTarget("second")

        XCTAssertTrue(swap(cachesPath(), first, requireExists: true))
        XCTAssertTrue(swap(cachesPath(), second, requireExists: true))
        XCTAssertEqual(
            try FileManager.default.destinationOfSymbolicLink(atPath: cachesPath()),
            second
        )
    }

    func testSwapRejectsRelativePaths() throws {
        XCTAssertFalse(swap("relative/Caches", "/tmp", requireExists: false))
        XCTAssertFalse(swap(cachesPath(), "relative", requireExists: false))
    }

    // MARK: - Restore / recover

    func testRestoreRebuildsRealDirectory() throws {
        try makeCachesDirectory()
        let target = try makeTarget("target")
        XCTAssertTrue(swap(cachesPath(), target, requireExists: true))

        XCTAssertTrue(restore(cachesPath()))
        XCTAssertTrue(isDirectory(cachesPath()))
        XCTAssertFalse(isSymlink(cachesPath()))
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: cachesPath()),
            [String]()
        )
    }

    func testRestoreCreatesMissingDirectory() throws {
        XCTAssertTrue(restore(cachesPath()))
        XCTAssertTrue(isDirectory(cachesPath()))
    }

    func testRecoverIsIdempotentOnHealthyDirectory() throws {
        try makeCachesDirectory()

        XCTAssertTrue(recover(cachesPath()))
        XCTAssertTrue(recover(cachesPath()))
        XCTAssertTrue(recover(cachesPath()))
        XCTAssertTrue(isDirectory(cachesPath()))
    }

    func testRecoverRepairsStaleSymlink() throws {
        try makeCachesDirectory()
        let target = try makeTarget("target")
        XCTAssertTrue(swap(cachesPath(), target, requireExists: true))
        XCTAssertTrue(isSymlink(cachesPath()))

        XCTAssertTrue(recover(cachesPath()))
        XCTAssertTrue(isDirectory(cachesPath()))
        XCTAssertFalse(isSymlink(cachesPath()))
    }

    func testRecoverCreatesMissingDirectory() throws {
        XCTAssertTrue(recover(cachesPath()))
        XCTAssertTrue(isDirectory(cachesPath()))
    }

    // MARK: - Error helpers

    func testErrorNamesAreStable() {
        XCTAssertEqual(WorseQuery.errorName(-1), "WQ_ERR_NO_GROUP_CONTAINER")
        XCTAssertEqual(WorseQuery.errorName(-2), "WQ_ERR_API_UNAVAILABLE")
        XCTAssertEqual(WorseQuery.errorName(-4), "WQ_ERR_SYMLINK")
        XCTAssertEqual(WorseQuery.errorName(0), "OK")
    }

    // MARK: - Eligibility

    func testEligibilityBoundary() {
        XCTAssertFalse(WorseQuery.isEligible(majorVersion: 18))
        XCTAssertFalse(WorseQuery.isEligible(majorVersion: 25))
        XCTAssertTrue(WorseQuery.isEligible(majorVersion: 26))
        XCTAssertTrue(WorseQuery.isEligible(majorVersion: 27))
    }

    // MARK: - Access verification & worse_query-only routing

    func testAccessDenialErrorFlagsOnlyPermissionDenials() {
        XCTAssertEqual(SandboxGrantRouter.accessDenialError(forErrno: EPERM), -Int64(EPERM))
        XCTAssertEqual(SandboxGrantRouter.accessDenialError(forErrno: EACCES), -Int64(EACCES))
        XCTAssertEqual(SandboxGrantRouter.accessDenialError(forErrno: ENOENT), 0)
        XCTAssertEqual(SandboxGrantRouter.accessDenialError(forErrno: ENOTDIR), 0)
        XCTAssertEqual(SandboxGrantRouter.accessDenialError(forErrno: 0), 0)
    }

    func testSupportPolicyAndPatchedBuildTrainAlignment() {
        // 27.0 / 27.1 / 27.2.1 use 24A / 24B build trains (unpatched)
        XCTAssertFalse(ExploitSupportPolicy.isPatchedWorseQueryBuild("24A348"))
        XCTAssertFalse(ExploitSupportPolicy.isPatchedWorseQueryBuild("24B2091"))
        XCTAssertTrue(ExploitSupportPolicy.isSupported(major: 27, minor: 2, patch: 1, build: "24B2091"))

        // 27.3 beta 1 uses 24C5000..<24C5049 (unpatched worse_query — worse_query primary, hotd0g fallback)
        XCTAssertFalse(ExploitSupportPolicy.isPatchedWorseQueryBuild("24C5030a"))
        XCTAssertFalse(ExploitSupportPolicy.supportsHotd0g(major: 27, minor: 3, patch: 0, build: "24C5030a"))
        XCTAssertTrue(ExploitSupportPolicy.supportsHotd0gFallback(major: 27, minor: 3, patch: 0, build: "24C5030a"))
        XCTAssertTrue(ExploitSupportPolicy.isSupported(major: 27, minor: 3, patch: 0, build: "24C5030a"))

        // 27.3 beta 2 – 27.3 RC (any `24C` build outside 5000..<5049):
        // worse_query is patched, so `27.3.0` on train `24C` routes through `hotd0g`.
        XCTAssertTrue(ExploitSupportPolicy.isPatchedWorseQueryBuild("24C5049d"))
        XCTAssertTrue(ExploitSupportPolicy.isPatchedWorseQueryBuild("24C101"))
        XCTAssertTrue(ExploitSupportPolicy.supportsHotd0g(major: 27, minor: 3, patch: 0, build: "24C5049d"))
        XCTAssertTrue(ExploitSupportPolicy.supportsHotd0g(major: 27, minor: 3, patch: 0, build: "24C5065a"))
        XCTAssertTrue(ExploitSupportPolicy.supportsHotd0g(major: 27, minor: 3, patch: 0, build: "24C75"))
        XCTAssertTrue(ExploitSupportPolicy.supportsHotd0g(major: 27, minor: 3, patch: 0, build: "24C101"))
        XCTAssertTrue(ExploitSupportPolicy.supportsHotd0gFallback(major: 27, minor: 3, patch: 0, build: "24C101"))
        XCTAssertTrue(ExploitSupportPolicy.isSupported(major: 27, minor: 3, patch: 0, build: "24C5049d"))
        XCTAssertTrue(ExploitSupportPolicy.isSupported(major: 27, minor: 3, patch: 0, build: "24C5065a"))
        XCTAssertTrue(ExploitSupportPolicy.isSupported(major: 27, minor: 3, patch: 0, build: "24C75"))
        XCTAssertTrue(ExploitSupportPolicy.isSupported(major: 27, minor: 3, patch: 0, build: "24C101"))

        // 26.0–27.2 keep worse_query as primary and allow hotd0g as fallback; 27.3.1 / 24D+ remain unsupported
        XCTAssertFalse(ExploitSupportPolicy.supportsHotd0g(major: 26, minor: 5, patch: 0, build: "23F1"))
        XCTAssertTrue(ExploitSupportPolicy.supportsHotd0gFallback(major: 26, minor: 5, patch: 0, build: "23F1"))
        XCTAssertTrue(ExploitSupportPolicy.supportsHotd0gFallback(major: 27, minor: 0, patch: 0, build: "24A5390f"))
        XCTAssertFalse(ExploitSupportPolicy.supportsHotd0g(major: 27, minor: 2, patch: 1, build: "24C101"))
        XCTAssertFalse(ExploitSupportPolicy.supportsHotd0g(major: 27, minor: 3, patch: 1, build: "24C5055a"))
        XCTAssertFalse(ExploitSupportPolicy.supportsHotd0gFallback(major: 27, minor: 3, patch: 1, build: "24C5055a"))
        XCTAssertFalse(ExploitSupportPolicy.supportsHotd0g(major: 27, minor: 3, patch: 0, build: "24D100"))
        XCTAssertFalse(ExploitSupportPolicy.supportsHotd0gFallback(major: 27, minor: 3, patch: 0, build: "24D100"))
        XCTAssertFalse(ExploitSupportPolicy.supportsHotd0g(major: 27, minor: 4, patch: 0, build: "24D100"))
        XCTAssertFalse(ExploitSupportPolicy.supportsHotd0gFallback(major: 27, minor: 4, patch: 0, build: "24D100"))
        XCTAssertFalse(ExploitSupportPolicy.isSupported(major: 27, minor: 2, patch: 1, build: "24C101"))
        XCTAssertFalse(ExploitSupportPolicy.isSupported(major: 27, minor: 3, patch: 1, build: "24C5055a"))
        XCTAssertFalse(ExploitSupportPolicy.isSupported(major: 27, minor: 3, patch: 0, build: "24D100"))

        // iOS 27.0 beta builds do not have offsets in kexploit/offsets.m (17.0–26.0.1 only)
        XCTAssertFalse(ExploitSupportPolicy.supportsKernelExploit(major: 27, minor: 0, patch: 0, build: "24A5390f"))
        XCTAssertTrue(ExploitSupportPolicy.isSupported(major: 27, minor: 0, patch: 0, build: "24A5390f"))

        // 24D+ and 25A+ are patched
        XCTAssertTrue(ExploitSupportPolicy.isPatchedWorseQueryBuild("24D100"))
        XCTAssertTrue(ExploitSupportPolicy.isPatchedWorseQueryBuild("25A300"))
        XCTAssertFalse(ExploitSupportPolicy.isSupported(major: 27, minor: 4, patch: 0, build: "24D100"))

        // iOS 18 full support (kernel exploit 18.0–18.7.1, hotd0g 18.0–18.7.x)
        XCTAssertTrue(ExploitSupportPolicy.supportsKernelExploit(major: 18, minor: 7, patch: 1))
        XCTAssertFalse(ExploitSupportPolicy.supportsKernelExploit(major: 18, minor: 7, patch: 2))
        XCTAssertTrue(ExploitSupportPolicy.isSupported(major: 18, minor: 0, patch: 0, build: "22A3354"))
        XCTAssertTrue(ExploitSupportPolicy.isSupported(major: 18, minor: 7, patch: 1, build: "22H31"))
        XCTAssertTrue(ExploitSupportPolicy.isSupported(major: 18, minor: 7, patch: 2, build: "22H124"))
        XCTAssertTrue(ExploitSupportPolicy.isSupported(major: 18, minor: 7, patch: 10, build: "22H200"))
        XCTAssertFalse(ExploitSupportPolicy.isSupported(major: 18, minor: 8, patch: 0, build: "22I1"))
        XCTAssertFalse(ExploitSupportPolicy.isSupported(major: 18, minor: -1, patch: 0, build: ""))
        XCTAssertFalse(ExploitSupportPolicy.isSupported(major: 15, minor: 8, patch: 0, build: "19H386"))
    }

    func testHotd0gCanonicalPathAndCandidateRoots() {
        XCTAssertEqual(
            Hotd0g.canonicalPrivatePath("/var/mobile/Containers/Data/Application/"),
            "/private/var/mobile/Containers/Data/Application"
        )
        XCTAssertEqual(
            Hotd0g.candidateRoots(for: "/private/var/mobile/Containers/Data/Application/UUID-1/Documents/file.txt"),
            [
                "/private/var/mobile/Containers/Data/Application",
                "/private/var/mobile/Containers/Data/Application/UUID-1",
                "/private/var/mobile/Containers/Data/Application/UUID-1/Documents/file.txt"
            ]
        )
        XCTAssertEqual(
            Hotd0g.candidateRoots(for: "/private/var/mobile/Media/DCIM"),
            [
                "/private/var/mobile/Media",
                "/private/var/mobile/Media/DCIM"
            ]
        )
        XCTAssertEqual(
            Hotd0g.candidateRoots(for: "/private/var/mobile/Library/Caches"),
            ["/private/var/mobile/Library/Caches"]
        )
    }

    // MARK: - Variant retry policy

    func testRetryPolicyOnlyRetriesMissingTargets() {
        // Retried: a missing target is exactly what the other flags fix.
        XCTAssertTrue(WorseQuery.shouldRetryAnyPath(-255))

        // NOT retried any more. iOS 26/27 device logs show both variants
        // returning -6 for every tree root, so a second attempt only pays for a
        // second filesystem swap + daemon round-trip for the same answer.
        XCTAssertFalse(WorseQuery.shouldRetryAnyPath(-5))
        XCTAssertFalse(WorseQuery.shouldRetryAnyPath(-6))

        // Not retried: flags cannot fix these.
        XCTAssertFalse(WorseQuery.shouldRetryAnyPath(-1))
        XCTAssertFalse(WorseQuery.shouldRetryAnyPath(-2))
        XCTAssertFalse(WorseQuery.shouldRetryAnyPath(-3))
        XCTAssertFalse(WorseQuery.shouldRetryAnyPath(-4))
        XCTAssertFalse(WorseQuery.shouldRetryAnyPath(-7))

        // Unknown negatives are not retried either (fail fast, no double swap).
        XCTAssertFalse(WorseQuery.shouldRetryAnyPath(-42))
        XCTAssertFalse(WorseQuery.shouldRetryAnyPath(0))
    }

    // MARK: - Variant selection

    func testVariantOppositeAndLabels() {
        XCTAssertEqual(WorseQuery.Variant.primary.opposite, .anyPath)
        XCTAssertEqual(WorseQuery.Variant.anyPath.opposite, .primary)
        XCTAssertEqual(WorseQuery.Variant.primary.rawValue, 0)
        XCTAssertEqual(WorseQuery.Variant.anyPath.rawValue, 1)
        XCTAssertEqual(WorseQuery.Variant.primary.label, "primary")
        XCTAssertEqual(WorseQuery.Variant.anyPath.label, "any_path")
    }

    func testVariantOrderIncludesPrimaryOnIOS26EvenWhenStandardProbeWorks() {
        let standardOnly = WorseQuery.TokenProbe(
            primary: false, anyPath: false, standard: true, covered: "", mask: 4
        )
        XCTAssertEqual(
            WorseQuery.variantOrder(majorVersion: 26, preferred: .anyPath, probe: standardOnly),
            [.standard, .primary, .anyPath]
        )

        let bothWork = WorseQuery.TokenProbe(
            primary: true, anyPath: true, standard: true, covered: "", mask: 7
        )
        XCTAssertEqual(
            WorseQuery.variantOrder(majorVersion: 26, preferred: .anyPath, probe: bothWork),
            [.anyPath, .primary, .standard]
        )

        XCTAssertEqual(
            WorseQuery.variantOrder(majorVersion: 26, preferred: .anyPath, probe: nil),
            [.anyPath, .primary, .standard]
        )

        let ios27PrimaryOnly = WorseQuery.TokenProbe(
            primary: true, anyPath: false, standard: false, covered: "", mask: 1
        )
        XCTAssertEqual(
            WorseQuery.variantOrder(majorVersion: 27, preferred: .primary, probe: ios27PrimaryOnly),
            [.primary, .anyPath]
        )
    }

    func testAuxiliaryDiscoveryPathsDoNotExhaustSessionNoTokenBudget() {
        XCTAssertTrue(SandboxGrantRouter.isAuxiliaryDiscoveryPath("/private/var/mobile/Containers/Data/InternalDaemon"))
        XCTAssertTrue(SandboxGrantRouter.isAuxiliaryDiscoveryPath("/var/mobile/Containers/Data/InternalDaemon/34632F6A/Library/Caches"))
        XCTAssertTrue(SandboxGrantRouter.isAuxiliaryDiscoveryPath("/private/var/mobile/Containers/Data/System"))
        XCTAssertTrue(SandboxGrantRouter.isAuxiliaryDiscoveryPath("/private/var/db/lsd"))
        XCTAssertTrue(SandboxGrantRouter.isAuxiliaryDiscoveryPath("/var/mobile/Library/Caches"))

        XCTAssertFalse(SandboxGrantRouter.isAuxiliaryDiscoveryPath("/var/mobile/Containers/Data/Application"))
        XCTAssertFalse(SandboxGrantRouter.isAuxiliaryDiscoveryPath("/private/var/mobile/Containers/Data/Application/12345678-1234-1234-1234-1234567890AB"))

        XCTAssertFalse(SandboxGrantRouter.shouldAffectSessionNoTokenBudget(path: "/private/var/mobile/Containers/Data/InternalDaemon"))
        XCTAssertTrue(SandboxGrantRouter.shouldAffectSessionNoTokenBudget(path: "/private/var/mobile/Containers/Data/Application/12345678-1234-1234-1234-1234567890AB"))
    }

    // MARK: - Ancestor resolution

    func testNearestExistingAncestorWalksUpMissingSubtree() throws {
        let existingDir = root.appendingPathComponent("container/Documents", isDirectory: true)
        try FileManager.default.createDirectory(at: existingDir, withIntermediateDirectories: true)

        let missingLeaf = existingDir
            .appendingPathComponent("Resources/1.64.1/Patch/Hero.bytes")
        XCTAssertEqual(
            URL(fileURLWithPath: SandboxGrantRouter.nearestExistingAncestor(of: missingLeaf.path)).standardizedFileURL.path,
            existingDir.standardizedFileURL.path
        )
        XCTAssertEqual(
            URL(fileURLWithPath: SandboxGrantRouter.nearestExistingAncestor(of: existingDir.path + "/")).standardizedFileURL.path,
            existingDir.standardizedFileURL.path
        )
    }

    // MARK: - Startup health check (pure decisions)

    func testHealthAccessState() {
        XCTAssertEqual(StartupHealthCheck.accessState(opened: 0, sampled: 0), .skipped)
        XCTAssertEqual(StartupHealthCheck.accessState(opened: 0, sampled: 8), .failed)
        XCTAssertEqual(StartupHealthCheck.accessState(opened: 3, sampled: 8), .warning)
        XCTAssertEqual(StartupHealthCheck.accessState(opened: 4, sampled: 8), .ok)
    }

    func testHealthNamesState() {
        XCTAssertEqual(
            StartupHealthCheck.namesState(namesLoaded: false, knownName: false, labeled: 0, sampled: 8),
            .warning
        )
        XCTAssertEqual(
            StartupHealthCheck.namesState(namesLoaded: true, knownName: false, labeled: 8, sampled: 8),
            .warning
        )
        XCTAssertEqual(
            StartupHealthCheck.namesState(namesLoaded: true, knownName: true, labeled: 3, sampled: 8),
            .warning
        )
        XCTAssertEqual(
            StartupHealthCheck.namesState(namesLoaded: true, knownName: true, labeled: 4, sampled: 8),
            .ok
        )
    }

    func testHealthWorstState() {
        let checks = [
            HealthCheck(key: "a", state: .ok, detail: ""),
            HealthCheck(key: "b", state: .warning, detail: ""),
            HealthCheck(key: "c", state: .failed, detail: "")
        ]
        XCTAssertEqual(StartupHealthCheck.worst(checks), .failed)
        XCTAssertEqual(StartupHealthCheck.worst([]), .ok)
    }

    func testHealthSampleExcludesOwnHome() {
        let paths = (0..<20).map { "/private/var/mobile/Containers/Data/Application/\($0)" }
        let sampled = StartupHealthCheck.sample(paths, home: paths[3], count: 5)
        XCTAssertEqual(sampled.count, 5)
        XCTAssertFalse(sampled.contains(paths[3]))

        let symlinkHome = "/var/mobile/Containers/Data/Application/3"
        let sampledWithSymlinkHome = StartupHealthCheck.sample(
            ["/private" + symlinkHome],
            home: symlinkHome,
            count: 5
        )
        XCTAssertTrue(sampledWithSymlinkHome.isEmpty)
    }

    // MARK: - Scan checkpoint / slot decisions (pure)

    func testScanCheckpointFreshness() {
        let now = Date().timeIntervalSince1970
        XCTAssertTrue(ContainerScanCoordinator.isFresh(fullAt: now - 3_600, now: now))
        XCTAssertFalse(ContainerScanCoordinator.isFresh(fullAt: now - 8 * 24 * 3_600, now: now))
        XCTAssertFalse(ContainerScanCoordinator.isFresh(fullAt: now + 10, now: now))
    }

    func testScanProbeAndSlotTTL() {
        XCTAssertFalse(ContainerScanCoordinator.probeIsUsable(0, current: 100))
        XCTAssertFalse(ContainerScanCoordinator.probeIsUsable(200, current: 100))
        XCTAssertTrue(ContainerScanCoordinator.probeIsUsable(50, current: 100))
        let now = Date().timeIntervalSinceReferenceDate
        XCTAssertTrue(ContainerScanCoordinator.slotIsFresh(at: now - 10, now: now))
        XCTAssertFalse(ContainerScanCoordinator.slotIsFresh(at: now - 601, now: now))
    }

    // MARK: - AppScanCache completeness & schema migration

    func testAppScanCacheRejectsDegradedFallbackSnapshots() throws {
        // Degraded 24-app fallback scan when csstore=0 and MCM=1 must NEVER be cached
        XCTAssertFalse(AppScanCache.isCompleteSnapshot(appCount: 24, bundleIDCount: 0, containerUUIDCount: 1))
        XCTAssertFalse(AppScanCache.isCompleteSnapshot(appCount: 2, bundleIDCount: 10, containerUUIDCount: 10))

        // Valid scans via csstore, MCM enumeration, or direct container discovery
        XCTAssertTrue(AppScanCache.isCompleteSnapshot(appCount: 24, bundleIDCount: 120, containerUUIDCount: 1))
        XCTAssertTrue(AppScanCache.isCompleteSnapshot(appCount: 18, bundleIDCount: 0, containerUUIDCount: 18))
        XCTAssertTrue(AppScanCache.isCompleteSnapshot(appCount: 85, bundleIDCount: 0, containerUUIDCount: 0))

        // Legacy v1 JSON without `schemaVersion` decodes as version 1 (< currentSchemaVersion 2)
        let legacyJSON = #"{"apps":[{"appName":"AOV","bundleID":"com.garena.game.kgvn","udid":"DC0C004D-BA0F-4999-9789-B819AE5D3417","dataPath":"/private/var/mobile/Containers/Data/Application/DC0C004D-BA0F-4999-9789-B819AE5D3417"}],"finishedAt":0,"bundleIDs":[]}"#
        let decoded = try JSONDecoder().decode(AppScanSnapshot.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.schemaVersion, 1)
        XCTAssertNotEqual(decoded.schemaVersion, AppScanSnapshot.currentSchemaVersion)
    }
}

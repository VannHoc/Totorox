import XCTest
@testable import Totorox

final class OverwriteBackupManagerTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("OverwriteBackupTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    @MainActor
    func testAutoBackupAndFullRestoreRevertsOriginalAndRemovesNewFiles() async throws {
        let fm = FileManager.default
        let backupRoot = tempRoot.appendingPathComponent("Backups", isDirectory: true)
        let sourceRoot = tempRoot.appendingPathComponent("SourcePatch", isDirectory: true)
        let destRoot = tempRoot.appendingPathComponent("TargetDocuments", isDirectory: true)

        try fm.createDirectory(at: sourceRoot.appendingPathComponent("Resources/1.64.1/NewMod", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: destRoot.appendingPathComponent("Resources/1.64.1", isDirectory: true), withIntermediateDirectories: true)

        let existingRel = "Resources/1.64.1/heroSkin.bytes"
        let addedRel = "Resources/1.64.1/NewMod/extra.bytes"
        let skippedRel = "Resources/1.64.1/keep_me.bytes"

        let origHeroData = Data("ORIGINAL_HERO_SKIN_DATA_12345".utf8)
        let modHeroData = Data("MODDED_HERO_SKIN_PAYLOAD_9999999".utf8)
        let addedModData = Data("BRAND_NEW_MOD_ASSET".utf8)
        let keepOrigData = Data("KEEP_ME_ORIGINAL".utf8)
        let keepModData = Data("KEEP_ME_MODDED".utf8)

        try origHeroData.write(to: destRoot.appendingPathComponent(existingRel))
        try keepOrigData.write(to: destRoot.appendingPathComponent(skippedRel))

        try modHeroData.write(to: sourceRoot.appendingPathComponent(existingRel))
        try addedModData.write(to: sourceRoot.appendingPathComponent(addedRel))
        try keepModData.write(to: sourceRoot.appendingPathComponent(skippedRel))

        let manager = OverwriteBackupManager(rootDirectory: backupRoot, maxRetainedSessions: 5)
        let recorder = manager.createRecorder(
            patchName: "TestMod_20Skins.zip",
            bundleID: "",
            appName: "TestGame",
            targetSubfolder: "Documents",
            destinationRoot: destRoot
        )

        let mappings: [(source: String, destination: String)] = [
            (source: existingRel, destination: existingRel),
            (source: addedRel, destination: addedRel),
            (source: skippedRel, destination: skippedRel)
        ]

        let ioResult = await FileIOEngine.shared.applyMappedFiles(
            mappings,
            from: sourceRoot,
            to: destRoot,
            beforeWriteFile: { destURL, existedBefore in
                recorder.recordBeforeWrite(destinationURL: destURL, existedBefore: existedBefore)
            },
            conflictResolver: { _, destURL, _ in
                if destURL.lastPathComponent == "keep_me.bytes" {
                    return .skip
                }
                return .replace
            }
        )

        XCTAssertEqual(ioResult.succeeded.count, 2)
        XCTAssertEqual(ioResult.skipped.count, 1)
        XCTAssertEqual(try Data(contentsOf: destRoot.appendingPathComponent(existingRel)), modHeroData)
        XCTAssertEqual(try Data(contentsOf: destRoot.appendingPathComponent(addedRel)), addedModData)
        XCTAssertEqual(try Data(contentsOf: destRoot.appendingPathComponent(skippedRel)), keepOrigData)

        let finalized = recorder.finalize(succeededURLs: ioResult.succeeded)
        XCTAssertNotNil(finalized)
        let session = try XCTUnwrap(finalized)
        XCTAssertEqual(session.totalFilesCount, 2)
        XCTAssertEqual(session.overwrittenCount, 1)
        XCTAssertEqual(session.addedCount, 1)
        XCTAssertEqual(session.totalBackupBytes, Int64(origHeroData.count))
        XCTAssertFalse(session.isRestored)

        manager.saveSession(session)
        XCTAssertEqual(manager.sessions.count, 1)

        // Khôi phục về trạng thái trước khi đè file
        let restoreResult = await manager.restoreSession(session)
        XCTAssertFalse(restoreResult.hasFailures)
        XCTAssertEqual(restoreResult.restoredOriginalCount, 1)
        XCTAssertEqual(restoreResult.deletedNewCount, 1)

        // File gốc trở về nguyên vẹn, file mới thêm bị xóa, thư mục con mới rỗng bị dọn, file bị skip không đổi
        XCTAssertEqual(try Data(contentsOf: destRoot.appendingPathComponent(existingRel)), origHeroData)
        XCTAssertFalse(fm.fileExists(atPath: destRoot.appendingPathComponent(addedRel).path))
        XCTAssertFalse(fm.fileExists(atPath: destRoot.appendingPathComponent("Resources/1.64.1/NewMod").path))
        XCTAssertEqual(try Data(contentsOf: destRoot.appendingPathComponent(skippedRel)), keepOrigData)

        // Kiểm tra lưu trữ trạng thái isRestored qua reload
        let reloaded = OverwriteBackupManager(rootDirectory: backupRoot, maxRetainedSessions: 5)
        XCTAssertEqual(reloaded.sessions.count, 1)
        XCTAssertTrue(reloaded.sessions[0].isRestored)
    }

    @MainActor
    func testRetentionLimitPrunesOldestBackupDirectories() throws {
        let fm = FileManager.default
        let backupRoot = tempRoot.appendingPathComponent("RetentionBackups", isDirectory: true)
        let manager = OverwriteBackupManager(rootDirectory: backupRoot, maxRetainedSessions: 2)

        var createdIDs: [UUID] = []
        for idx in 1...3 {
            let sid = UUID()
            createdIDs.append(sid)
            let sDir = backupRoot.appendingPathComponent(sid.uuidString, isDirectory: true)
            try fm.createDirectory(at: sDir, withIntermediateDirectories: true)
            let session = OverwriteBackupSession(
                id: sid,
                patchName: "Mod_\(idx).zip",
                bundleID: "com.example.game",
                appName: "Game",
                targetSubfolder: "Documents",
                destinationRootPath: tempRoot.path,
                entries: [
                    OverwriteBackupEntry(
                        relativePath: "a.bin",
                        destinationPath: tempRoot.appendingPathComponent("a.bin").path,
                        backupRelativePath: nil,
                        wasNewFile: true,
                        originalSize: nil,
                        writtenSize: 10
                    )
                ],
                totalBackupBytes: 0
            )
            manager.saveSession(session)
        }

        XCTAssertEqual(manager.sessions.count, 2)
        XCTAssertEqual(manager.sessions.map(\.patchName), ["Mod_3.zip", "Mod_2.zip"])
        XCTAssertFalse(fm.fileExists(atPath: backupRoot.appendingPathComponent(createdIDs[0].uuidString).path))
    }

    @MainActor
    func testRestoreContainerBackedSessionWorksWithoutMCMAndRejectsDeletedContainer() async throws {
        let fm = FileManager.default
        let backupRoot = tempRoot.appendingPathComponent("ContainerBackups", isDirectory: true)
        let containerUUID = UUID().uuidString
        let fakeContainerRoot = tempRoot
            .appendingPathComponent("Containers/Data/Application/\(containerUUID)", isDirectory: true)
        let docsRoot = fakeContainerRoot.appendingPathComponent("Documents", isDirectory: true)
        let sourceRoot = tempRoot.appendingPathComponent("Source", isDirectory: true)
        try fm.createDirectory(at: docsRoot, withIntermediateDirectories: true)
        try fm.createDirectory(at: sourceRoot, withIntermediateDirectories: true)

        let origData = Data("STOCK_FILE".utf8)
        let modData = Data("MODDED_FILE".utf8)
        try origData.write(to: docsRoot.appendingPathComponent("hero.bytes"))
        try modData.write(to: sourceRoot.appendingPathComponent("hero.bytes"))

        let manager = OverwriteBackupManager(rootDirectory: backupRoot, maxRetainedSessions: 5)
        let recorder = manager.createRecorder(
            patchName: "Fix h.zip",
            bundleID: "com.garena.game.kgvn",
            appName: "Liên Quân Mobile",
            targetSubfolder: "Documents",
            destinationRoot: docsRoot
        )
        let ioResult = await FileIOEngine.shared.applyMappedFiles(
            [(source: "hero.bytes", destination: "hero.bytes")],
            from: sourceRoot,
            to: docsRoot,
            beforeWriteFile: { destURL, existedBefore in
                recorder.recordBeforeWrite(destinationURL: destURL, existedBefore: existedBefore)
            },
            conflictResolver: { _, _, _ in .replace }
        )
        let session = try XCTUnwrap(recorder.finalize(succeededURLs: ioResult.succeeded))
        manager.saveSession(session)

        // Should succeed even when MCMActivateContainerPath returns nil (iOS 26+ worse_query path).
        let restoreOK = await manager.restoreSession(session)
        XCTAssertFalse(restoreOK.hasFailures)
        XCTAssertEqual(restoreOK.restoredOriginalCount, 1)
        XCTAssertEqual(try Data(contentsOf: docsRoot.appendingPathComponent("hero.bytes")), origData)

        // When the target container UUID no longer exists, restore must abort instead of recreating orphan paths.
        try fm.removeItem(at: fakeContainerRoot)
        let missingSession = OverwriteBackupSession(
            patchName: "Stale.zip",
            bundleID: "com.nonexistent.orphan.test",
            appName: "Missing",
            targetSubfolder: "Documents",
            destinationRootPath: docsRoot.path,
            entries: [
                OverwriteBackupEntry(
                    relativePath: "hero.bytes",
                    destinationPath: docsRoot.appendingPathComponent("hero.bytes").path,
                    backupRelativePath: nil,
                    wasNewFile: true,
                    originalSize: nil,
                    writtenSize: 10
                )
            ],
            totalBackupBytes: 0
        )
        let restoreMissing = await manager.restoreSession(missingSession)
        XCTAssertTrue(restoreMissing.hasFailures)
        XCTAssertEqual(
            restoreMissing.failedItems.first?.reason,
            AppLanguage.current.text("overwrite.backup.container_activation_failed")
        )
        XCTAssertFalse(fm.fileExists(atPath: fakeContainerRoot.path))
    }

    @MainActor
    func testActiveRecorderNotPrunedAndFailedSnapshotsRetained() throws {
        let fm = FileManager.default
        let backupRoot = tempRoot.appendingPathComponent("ActivePruneBackups", isDirectory: true)
        let destRoot = tempRoot.appendingPathComponent("ActiveDest", isDirectory: true)
        try fm.createDirectory(at: destRoot, withIntermediateDirectories: true)

        let existingFile = destRoot.appendingPathComponent("hero.bytes")
        try Data("ORIG_HERO".utf8).write(to: existingFile)

        let manager = OverwriteBackupManager(rootDirectory: backupRoot, maxRetainedSessions: 5)
        let recorder = manager.createRecorder(
            patchName: "InProgress.zip",
            bundleID: "",
            appName: "Game",
            targetSubfolder: "Documents",
            destinationRoot: destRoot
        )
        recorder.recordBeforeWrite(destinationURL: existingFile, existedBefore: true)

        // Saving an unrelated completed session must NOT prune the active recorder's folder.
        let otherSession = OverwriteBackupSession(
            id: UUID(),
            patchName: "Completed.zip",
            bundleID: "",
            appName: "Game",
            targetSubfolder: "Documents",
            destinationRootPath: destRoot.path,
            entries: [
                OverwriteBackupEntry(
                    relativePath: "new.bin",
                    destinationPath: destRoot.appendingPathComponent("new.bin").path,
                    backupRelativePath: nil,
                    wasNewFile: true,
                    originalSize: nil,
                    writtenSize: 4
                )
            ],
            totalBackupBytes: 0
        )
        manager.saveSession(otherSession)
        let activeDir = backupRoot.appendingPathComponent(recorder.sessionID.uuidString, isDirectory: true)
        XCTAssertTrue(fm.fileExists(atPath: activeDir.path))

        // Failed overwrites on existing files retain their backup snapshot on finalize.
        let finalized = recorder.finalize(succeededURLs: [], failedURLs: [existingFile])
        XCTAssertEqual(finalized?.overwrittenCount, 1)
        XCTAssertTrue(fm.fileExists(atPath: activeDir.appendingPathComponent("files/00000_hero.bytes").path))

        // Cancelled overwrites on attempted existing files also retain their backup snapshot on finalize.
        let cancelledRecorder = manager.createRecorder(
            patchName: "Cancelled.zip",
            bundleID: "",
            appName: "Game",
            targetSubfolder: "Documents",
            destinationRoot: destRoot
        )
        cancelledRecorder.recordBeforeWrite(destinationURL: existingFile, existedBefore: true)
        let cancelledFinalized = cancelledRecorder.finalize(succeededURLs: [], failedURLs: [], wasCancelled: true)
        XCTAssertEqual(cancelledFinalized?.overwrittenCount, 1)
        let cancelledDir = backupRoot.appendingPathComponent(cancelledRecorder.sessionID.uuidString, isDirectory: true)
        XCTAssertTrue(fm.fileExists(atPath: cancelledDir.appendingPathComponent("files/00000_hero.bytes").path))
        manager.finishRecorder(id: cancelledRecorder.sessionID)
        manager.finishRecorder(id: recorder.sessionID)
    }

    // MARK: - Durable undo and drift

    @MainActor
    private func transactionFixture() throws -> (OverwriteBackupManager, URL) {
        let live = tempRoot.appendingPathComponent("live", isDirectory: true)
        try FileManager.default.createDirectory(at: live, withIntermediateDirectories: true)
        return (OverwriteBackupManager(rootDirectory: tempRoot.appendingPathComponent("history")), live)
    }

    @MainActor
    private func startRecorder(_ manager: OverwriteBackupManager, root: URL,
                               name: String = "fixture.zip") throws -> OverwriteSessionRecorder {
        let recorder = manager.createRecorder(patchName: name, bundleID: "", appName: "Fixture",
                                              targetSubfolder: "", destinationRoot: root)
        try recorder.preflightBackupSpace(estimatedBackupBytes: 0, minimumHeadroomBytes: 0)
        try recorder.beginTransaction()
        return recorder
    }

    @MainActor
    func testInterruptedApplyingJournalRestoresOriginalAndRemovesOnlyCreatedTree() async throws {
        let (writer, live) = try transactionFixture()
        let fm = FileManager.default
        let original = live.appendingPathComponent("stock.bin")
        let sibling = live.appendingPathComponent("empty")
        let added = live.appendingPathComponent("new/nested/added.bin")
        let stock = Data([0, 42, 255, 0])
        try stock.write(to: original)
        try fm.createDirectory(at: sibling, withIntermediateDirectories: true)
        let recorder = try startRecorder(writer, root: live)
        try recorder.recordBeforeWriteThrowing(destinationURL: original, existedBefore: true)
        try Data("mod".utf8).write(to: original)
        try recorder.recordBeforeWriteThrowing(destinationURL: added, existedBefore: false)
        try fm.createDirectory(at: added.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("added".utf8).write(to: added)
        let journal = recorder.sessionDirectory.appendingPathComponent("transaction_journal.json")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: journal)) as? [String: Any])
        XCTAssertEqual(object["state"] as? String, "applying")
        XCTAssertEqual(object["createdDirs"] as? [String], ["new/nested", "new"])
        XCTAssertEqual((object["entries"] as? [[String: Any]])?.count, 2)

        // Simulate a new process. The original recorder is intentionally never finalized.
        let manager = OverwriteBackupManager(rootDirectory: writer.backupsRoot)
        let reports = await manager.recoverInterruptedTransactions()
        XCTAssertEqual(reports.count, 1)
        let report = try XCTUnwrap(reports.first)
        XCTAssertEqual(report.sessionID, recorder.sessionID)
        XCTAssertEqual(report.outcome, "rolled_back")
        XCTAssertEqual(report.restoredCount, 1)
        XCTAssertEqual(report.deletedCount, 1)
        XCTAssertEqual(try Data(contentsOf: original), stock)
        XCTAssertFalse(fm.fileExists(atPath: added.path))
        XCTAssertFalse(fm.fileExists(atPath: live.appendingPathComponent("new").path))
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: sibling.path).isEmpty)
        XCTAssertFalse(fm.fileExists(atPath: journal.path))
        let secondPass = await manager.recoverInterruptedTransactions()
        XCTAssertTrue(secondPass.isEmpty)
    }

    @MainActor
    func testImpossibleHeadroomAndInvalidSnapshotAbortBeforeMutation() throws {
        let (manager, live) = try transactionFixture()
        let file = live.appendingPathComponent("asset")
        let stock = Data("stock".utf8)
        try stock.write(to: file)
        let recorder = manager.createRecorder(patchName: "space.zip", bundleID: "", appName: "Fixture",
                                              targetSubfolder: "", destinationRoot: live)
        XCTAssertThrowsError(try recorder.preflightBackupSpace(estimatedBackupBytes: 0,
                                                               minimumHeadroomBytes: Int64.max)) { error in
            guard let typed = error as? OverwriteBackupError,
                  case let .insufficientSpace(available, required) = typed else {
                return XCTFail("Expected insufficientSpace, got \(error)")
            }
            XCTAssertEqual(required, Int64.max)
            XCTAssertLessThan(available, required)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: recorder.sessionDirectory.path))
        XCTAssertEqual(try Data(contentsOf: file), stock)

        // A stale type observation must fail closed, independently of the capacity check.
        let strict = try startRecorder(manager, root: live)
        XCTAssertThrowsError(try strict.recordBeforeWriteThrowing(destinationURL: file, existedBefore: true,
                                                                  existingIsDirectory: true)) { error in
            guard let typed = error as? OverwriteBackupError, case .snapshotFailed = typed else {
                return XCTFail("Expected snapshotFailed, got \(error)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: file), stock)
    }

    @MainActor
    func testRestoreReversesBothFileAndDirectoryTypeConflicts() async throws {
        let (manager, live) = try transactionFixture()
        let fm = FileManager.default
        let tree = live.appendingPathComponent("tree")
        let leaf = tree.appendingPathComponent("deep/leaf")
        let empty = tree.appendingPathComponent("deep/empty")
        let file = live.appendingPathComponent("file")
        try fm.createDirectory(at: empty, withIntermediateDirectories: true)
        try Data([0, 1, 2]).write(to: leaf)
        try Data("stock".utf8).write(to: file)
        let recorder = try startRecorder(manager, root: live)
        try recorder.recordBeforeWriteThrowing(destinationURL: tree, existedBefore: true, existingIsDirectory: true)
        try recorder.recordBeforeWriteThrowing(destinationURL: file, existedBefore: true)
        try fm.removeItem(at: tree)
        try Data("replacement".utf8).write(to: tree)
        try fm.removeItem(at: file)
        try fm.createDirectory(at: file, withIntermediateDirectories: false)
        try Data("mod".utf8).write(to: file.appendingPathComponent("temporary"))
        let session = try XCTUnwrap(recorder.finalize(succeededURLs: [tree, file]))
        XCTAssertEqual(session.entries.map(\.entryKind), [.directory, .file])
        await manager.saveSessionAsync(session)
        let reloaded = OverwriteBackupManager(rootDirectory: manager.backupsRoot)
        let saved = try XCTUnwrap(reloaded.sessions.first)
        XCTAssertEqual(saved, session)
        let result = await reloaded.restoreSession(saved)
        XCTAssertFalse(result.hasFailures)
        XCTAssertEqual(result.restoredOriginalCount, 2)
        XCTAssertEqual(try Data(contentsOf: leaf), Data([0, 1, 2]))
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: empty.path).isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), Data("stock".utf8))
    }

    @MainActor
    func testSameSizeDriftBlocksWholeRestoreUntilExplicitlyForced() async throws {
        let (manager, live) = try transactionFixture()
        let file = live.appendingPathComponent("asset")
        let added = live.appendingPathComponent("added")
        try Data("stock".utf8).write(to: file)
        let recorder = try startRecorder(manager, root: live)
        try recorder.recordBeforeWriteThrowing(destinationURL: file, existedBefore: true)
        try recorder.recordBeforeWriteThrowing(destinationURL: added, existedBefore: false)
        try Data("abc".utf8).write(to: file)
        try Data("new".utf8).write(to: added)
        let session = try XCTUnwrap(recorder.finalize(succeededURLs: [file, added]))
        manager.saveSession(session)
        XCTAssertEqual(session.entries.first?.writtenSHA256,
                       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        let initial = await manager.detectRestoreDrift(for: session)
        XCTAssertTrue(initial.isEmpty)
        try Data("xyz".utf8).write(to: file)
        let changed = await manager.detectRestoreDrift(for: session)
        XCTAssertEqual(changed, ["asset"])
        let blocked = await manager.restoreSession(session, forceOverwriteDrifted: false)
        XCTAssertTrue(blocked.hasFailures)
        XCTAssertEqual(blocked.driftedPaths, ["asset"])
        XCTAssertEqual(blocked.totalProcessed, 0)
        XCTAssertEqual(try Data(contentsOf: file), Data("xyz".utf8))
        XCTAssertEqual(try Data(contentsOf: added), Data("new".utf8))
        XCTAssertEqual(manager.sessions.first?.isRestored, false)
        let forced = await manager.restoreSession(session, forceOverwriteDrifted: true)
        XCTAssertFalse(forced.hasFailures)
        XCTAssertEqual(try Data(contentsOf: file), Data("stock".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: added.path))
    }

    func testLegacySessionsJSONDecodesWithoutKindDigestOrCreatedDirectories() throws {
        let json = """
        [{
          "id":"E461240A-F4DE-46EA-B232-DAB4F6832217", "patchName":"Legacy.zip",
          "bundleID":"", "appName":"Fixture", "targetSubfolder":"", "destinationRootPath":"/fixture",
          "createdAt":12345, "totalBackupBytes":5,
          "entries":[{"id":"AFBAEE0D-1AAC-4BE3-AE37-12A2867CE693", "relativePath":"hero",
            "destinationPath":"/fixture/hero", "backupRelativePath":"files/00000_hero",
            "wasNewFile":false, "originalSize":5, "writtenSize":3}]
        }]
        """
        let decoded = try JSONDecoder().decode([OverwriteBackupSession].self, from: Data(json.utf8))
        let session = try XCTUnwrap(decoded.first)
        let entry = try XCTUnwrap(session.entries.first)
        XCTAssertEqual(entry.entryKind, .file)
        XCTAssertNil(entry.writtenSHA256)
        XCTAssertTrue(session.createdDirs.isEmpty)
        XCTAssertEqual(entry.backupRelativePath, "files/00000_hero")
        XCTAssertEqual(session.totalBackupBytes, 5)
        XCTAssertEqual(try JSONDecoder().decode(OverwriteBackupSession.self, from: JSONEncoder().encode(session)), session)
    }

    @MainActor
    func testLayeredRollbackRestoresNewestFirstAndStopsOnDrift() async throws {
        let (manager, live) = try transactionFixture()
        let file = live.appendingPathComponent("asset")
        try Data("Stock".utf8).write(to: file)
        for version in ["V1", "V2"] {
            let recorder = try startRecorder(manager, root: live, name: version)
            try recorder.recordBeforeWriteThrowing(destinationURL: file, existedBefore: true)
            try Data(version.utf8).write(to: file)
            let session = try XCTUnwrap(recorder.finalize(succeededURLs: [file]))
            manager.saveSession(session)
        }
        // Empty bundle ID selects the sandbox-local fixture without accessing installed apps.
        XCTAssertEqual(manager.activeSessions(forBundleID: "").map(\.patchName), ["V2", "V1"])
        XCTAssertTrue(manager.activeSessions(forBundleID: "unrelated").isEmpty)
        try Data("XX".utf8).write(to: file)
        let stopped = await manager.restoreAllActiveSessions(forBundleID: "")
        XCTAssertEqual(stopped.count, 1)
        XCTAssertEqual(stopped.first?.driftedPaths, ["asset"])
        XCTAssertEqual(manager.activeSessions(forBundleID: "").count, 2)
        try Data("V2".utf8).write(to: file)
        let results = await manager.restoreAllActiveSessions(forBundleID: "")
        XCTAssertEqual(results.map(\.restoredOriginalCount), [1, 1])
        XCTAssertTrue(results.allSatisfy { !$0.hasFailures })
        XCTAssertTrue(manager.activeSessions(forBundleID: "").isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), Data("Stock".utf8))
    }
}

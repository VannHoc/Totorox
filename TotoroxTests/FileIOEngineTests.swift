import XCTest
@testable import Totorox

final class FileIOEngineTests: XCTestCase {
    func testLocalOverwritePlanMapsIntoSelectedDocumentsUsingTargetHotfix() {
        let source = "Resources/1.63.1/AssetBundle/Characters/hero.assetbundle"
        let plan = FileIOEngine.computeLocalOverwritePlan(
            sourcePaths: [source],
            targetPaths: ["Resources/1.64.1.14/AssetBundle/Characters/stock.assetbundle"],
            targetBundleId: "com.garena.game.kgvn",
            targetSubfolder: "Documents",
            sourceSizes: nil
        )

        XCTAssertTrue(plan.ok)
        XCTAssertEqual(plan.mappings, [OverwriteMapping(
            source: source,
            destination: "Resources/1.64.1.14/AssetBundle/Characters/hero.assetbundle"
        )])
        XCTAssertEqual(plan.detectedSourceVersion, "1.63.1")
        XCTAssertEqual(plan.resolvedTargetVersion, "1.64.1.14")
        XCTAssertNil(plan.user)
    }

    func testLocalOverwritePlanSkipsUnsafePathsAndArchiveMetadata() {
        let sources = ["../escape.bytes", "/absolute.bytes", "__MACOSX/._hero", ".DS_Store", "manifest.json"]
        let plan = FileIOEngine.computeLocalOverwritePlan(
            sourcePaths: sources,
            targetPaths: [],
            targetBundleId: "com.garena.game.kgvn",
            targetSubfolder: "Documents",
            sourceSizes: nil
        )

        XCTAssertTrue(plan.ok)
        XCTAssertTrue(plan.mappings.isEmpty)
        XCTAssertEqual(plan.skipped, sources)
        XCTAssertNil(plan.user)
    }

    private func vgvdOverwriteFixture(
        prefix pathPrefix: String = "Resources/1.64.1/assetbundle/scene/",
        full: Bool = false
    ) -> (paths: [String], sizes: [String: Int], payloads: [String: Data]) {
        let markers = (1...4).map { pathPrefix + "scene_artist_5v5_v4_lv\($0).assetbundle" }
        let bundles = (["scene_artist_5v5_v4_lv1_raw", "scene_design_pvptest"]
            + (full ? ["scene_artist_5v5_v4_lv2_raw", "scene_artist_5v5_v4_lv5"] : []))
            .map { pathPrefix + $0 + ".assetbundle" }
        return (
            markers + bundles,
            Dictionary(uniqueKeysWithValues: markers.map { ($0, 8) } + bundles.map { ($0, 1024) }),
            Dictionary(uniqueKeysWithValues: markers.map { ($0, Data("ZMODSKIN".utf8)) })
        )
    }

    private func vgvdOverwritePlan(
        _ fixture: (paths: [String], sizes: [String: Int], payloads: [String: Data])
    ) -> OverwritePlanResponse {
        FileIOEngine.computeLocalOverwritePlan(
            sourcePaths: fixture.paths,
            targetPaths: ["Resources/1.64.1.15/AssetBundle/Scene/stock.assetbundle"],
            targetBundleId: "com.garena.game.kgvn",
            targetSubfolder: "Documents",
            sourceSizes: fixture.sizes,
            sourceSmallScenePayloads: fixture.payloads
        )
    }

    func testLocalOverwritePlanRetainsLightMapWithoutLuaOrVersionFile() {
        let fixture = vgvdOverwriteFixture()
        let plan = vgvdOverwritePlan(fixture)
        XCTAssertEqual(Set(plan.mappings.map(\.source)), Set(fixture.paths))
        XCTAssertEqual(plan.mappings.count, 6)
        XCTAssertTrue(plan.skipped?.isEmpty == true)
        XCTAssertTrue(plan.mappings.allSatisfy { $0.destination.hasPrefix("Resources/1.64.1.15/") })
    }

    func testLocalOverwritePlanRetainsFullWrappedMapAndRemapsVersion() {
        let prefix = "Pack/com.garena.game.kgvn/Documents/Resources/1.63.1/AssetBundle/Scene/"
            .replacingOccurrences(of: "/", with: "\\")
        let fixture = vgvdOverwriteFixture(prefix: prefix, full: true)
        let plan = vgvdOverwritePlan(fixture)
        XCTAssertEqual(Set(plan.mappings.map(\.source)), Set(fixture.paths))
        XCTAssertEqual(plan.mappings.count, 8)
        XCTAssertTrue(plan.mappings.contains { $0.destination == "Resources/1.64.1.15/AssetBundle/Scene/scene_artist_5v5_v4_lv1.assetbundle" })
    }

    func testLocalOverwritePlanRetainsUnversionedMapScenes() {
        let fixture = vgvdOverwriteFixture(prefix: "assetbundle/scene/")
        let plan = vgvdOverwritePlan(fixture)
        XCTAssertEqual(Set(plan.mappings.map(\.source)), Set(fixture.paths))
        XCTAssertTrue(plan.mappings.allSatisfy { $0.destination.hasPrefix("Resources/1.64.1.15/assetbundle/scene/") })
    }

    func testLocalOverwritePlanRejectsMapWithWrongMarkerBytes() {
        var fixture = vgvdOverwriteFixture()
        fixture.payloads[fixture.paths[0]] = Data("BADBYTES".utf8)
        let plan = vgvdOverwritePlan(fixture)
        XCTAssertEqual(plan.mappings.count, 2)
        XCTAssertEqual(Set(plan.skipped ?? []), Set(fixture.payloads.keys))
    }

    func testLocalOverwritePlanRejectsMapWithoutRequiredCompanion() {
        for name in ["scene_artist_5v5_v4_lv1_raw", "scene_design_pvptest"] {
            var fixture = vgvdOverwriteFixture()
            let missing = fixture.paths.first { $0.hasSuffix(name + ".assetbundle") }!
            fixture.paths.removeAll { $0 == missing }
            fixture.sizes.removeValue(forKey: missing)
            let plan = vgvdOverwritePlan(fixture)
            XCTAssertEqual(plan.mappings.count, 1)
            XCTAssertEqual(Set(plan.skipped ?? []), Set(fixture.payloads.keys))
        }
    }

    func testLocalOverwritePlanDoesNotAcceptPayloadForAbsentSourceMarker() {
        var fixture = vgvdOverwriteFixture()
        let absent = fixture.paths.removeFirst()
        fixture.sizes.removeValue(forKey: absent)
        let plan = vgvdOverwritePlan(fixture)
        XCTAssertEqual(plan.mappings.count, 2)
        XCTAssertEqual(Set(plan.skipped ?? []), Set(fixture.payloads.keys).subtracting([absent]))
    }

    func testLocalOverwritePlanDoesNotCombineMapCompanionsAcrossVersions() {
        var fixture = vgvdOverwriteFixture()
        let original = fixture.paths.removeLast()
        let otherVersion = original.replacingOccurrences(of: "1.64.1/", with: "1.63.1/")
        fixture.paths.append(otherVersion)
        fixture.sizes[otherVersion] = fixture.sizes.removeValue(forKey: original)
        let plan = vgvdOverwritePlan(fixture)
        XCTAssertEqual(plan.mappings.count, 2)
        XCTAssertEqual(Set(plan.skipped ?? []), Set(fixture.payloads.keys))
    }

    func testLocalOverwritePlanStillSkipsUnrelatedSmallScenesBesideValidMap() {
        var fixture = vgvdOverwriteFixture()
        let garbage = "Resources/1.64.1/assetbundle/scene/unrelated.assetbundle"
        fixture.paths.append(garbage)
        fixture.sizes[garbage] = 8
        fixture.payloads[garbage] = Data("ZMODSKIN".utf8)
        let plan = vgvdOverwritePlan(fixture)
        XCTAssertEqual(Set(plan.mappings.map(\.source)), Set(fixture.paths).subtracting([garbage]))
        XCTAssertEqual(plan.skipped, [garbage])
    }

    var tempDirectory: URL!
    var engine: FileIOEngine!
    var fileManager: FileManager!

    override func setUp() {
        super.setUp()
        fileManager = FileManager.default
        tempDirectory = fileManager.temporaryDirectory
            .appendingPathComponent("TotoroxTest_\(UUID().uuidString)")
        try? fileManager.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        engine = FileIOEngine(fileManager: fileManager)
    }

    override func tearDown() {
        if let temp = tempDirectory {
            try? fileManager.removeItem(at: temp)
        }
        super.tearDown()
    }

    // MARK: - 1. Test Copy File Trùng Tên (Ghi đè hoàn toàn, không diff/hash)
    func testCopyFileOverwritingSameName() async throws {
        let srcDir = tempDirectory.appendingPathComponent("Src1")
        let destDir = tempDirectory.appendingPathComponent("Dest1")
        try fileManager.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: destDir, withIntermediateDirectories: true)

        let srcFile = srcDir.appendingPathComponent("test_file.txt")
        let destFile = destDir.appendingPathComponent("test_file.txt")

        let sourceData = "BRAND_NEW_SOURCE_DATA_123456789".data(using: .utf8)!
        let oldDestData = "OLD_EXISTING_DEST_DATA_OLD".data(using: .utf8)!

        try sourceData.write(to: srcFile)
        try oldDestData.write(to: destFile)

        let result = await engine.copyAndMerge(
            from: srcFile,
            to: destFile,
            conflictResolver: { _, _, _ in .replace }
        )

        XCTAssertTrue(result.failed.isEmpty, "Failed records should be empty: \(result.failed)")
        XCTAssertFalse(result.isCancelled, "Operation should not be cancelled")
        XCTAssertTrue(result.succeeded.contains(destFile.standardizedFileURL))

        let readData = try Data(contentsOf: destFile)
        XCTAssertEqual(readData, sourceData, "Destination file must be completely overwritten with source content")
    }

    // MARK: - 2. Test Copy Folder Trùng Tên (Merge đệ quy nhiều cấp)
    func testRecursiveFolderMerge() async throws {
        let srcFolder = tempDirectory.appendingPathComponent("SourceDir2")
        let destFolder = tempDirectory.appendingPathComponent("DestDir2")

        let srcSub1 = srcFolder.appendingPathComponent("sub1")
        let srcSub2Deep = srcFolder.appendingPathComponent("sub2/deep")
        try fileManager.createDirectory(at: srcSub1, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: srcSub2Deep, withIntermediateDirectories: true)

        try "Source Shared".data(using: .utf8)!.write(to: srcSub1.appendingPathComponent("shared.txt"))
        try "Source Only".data(using: .utf8)!.write(to: srcSub1.appendingPathComponent("source_only.txt"))
        try "Deep Leaf".data(using: .utf8)!.write(to: srcSub2Deep.appendingPathComponent("leaf.txt"))

        let destSub1 = destFolder.appendingPathComponent("sub1")
        let destPreserved = destFolder.appendingPathComponent("preserved_folder")
        try fileManager.createDirectory(at: destSub1, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: destPreserved, withIntermediateDirectories: true)

        try "Old Dest Shared".data(using: .utf8)!.write(to: destSub1.appendingPathComponent("shared.txt"))
        try "Preserved Dest File".data(using: .utf8)!.write(to: destSub1.appendingPathComponent("dest_only.txt"))
        try "Untouched".data(using: .utf8)!.write(to: destPreserved.appendingPathComponent("untouched.txt"))

        let result = await engine.copyAndMerge(
            from: srcFolder,
            to: destFolder,
            conflictResolver: { _, _, _ in .replace }
        )

        XCTAssertTrue(result.failed.isEmpty, "No errors expected during merge: \(result.failed)")
        XCTAssertFalse(result.isCancelled)

        // 1. Shared file overwritten
        let sharedContent = try String(contentsOf: destSub1.appendingPathComponent("shared.txt"))
        XCTAssertEqual(sharedContent, "Source Shared", "Overwritten file must match source")

        // 2. Source-only file added
        let sourceOnlyContent = try String(contentsOf: destSub1.appendingPathComponent("source_only.txt"))
        XCTAssertEqual(sourceOnlyContent, "Source Only")

        // 3. Deep folder and file created
        let deepLeafContent = try String(contentsOf: destFolder.appendingPathComponent("sub2/deep/leaf.txt"))
        XCTAssertEqual(deepLeafContent, "Deep Leaf")

        // 4. Destination-only items preserved
        let destOnlyContent = try String(contentsOf: destSub1.appendingPathComponent("dest_only.txt"))
        XCTAssertEqual(destOnlyContent, "Preserved Dest File")

        let untouchedContent = try String(contentsOf: destPreserved.appendingPathComponent("untouched.txt"))
        XCTAssertEqual(untouchedContent, "Untouched")
    }

    // MARK: - 3. Test Xung Đột Loại (File vs Folder) - Mock 3 trạng thái Replace / Skip / Cancel
    func testTypeConflict_FileOverwritingFolder_Skip() async throws {
        let srcDir = tempDirectory.appendingPathComponent("SrcSkip3")
        let destDir = tempDirectory.appendingPathComponent("DestSkip3")
        try fileManager.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: destDir, withIntermediateDirectories: true)

        let srcFile = srcDir.appendingPathComponent("conflict_target")
        let destFolder = destDir.appendingPathComponent("conflict_target")

        try "File Data".data(using: .utf8)!.write(to: srcFile)
        try fileManager.createDirectory(at: destFolder, withIntermediateDirectories: true)
        let insideDest = destFolder.appendingPathComponent("inside.txt")
        try "Inside Folder".data(using: .utf8)!.write(to: insideDest)

        var promptCalled = false
        let result = await engine.copyAndMerge(
            from: srcFile,
            to: destFolder,
            conflictResolver: { src, dst, kind in
                promptCalled = true
                XCTAssertEqual(kind, .fileOverwritingFolder)
                return .skip
            }
        )

        XCTAssertTrue(promptCalled, "Conflict resolver must be triggered")
        XCTAssertTrue(fileManager.fileExists(atPath: insideDest.path), "Destination folder must NOT be deleted when skipped")
        XCTAssertTrue(result.skipped.contains(srcFile.standardizedFileURL))
    }

    func testTypeConflict_FileOverwritingFolder_Cancel() async throws {
        let srcDir = tempDirectory.appendingPathComponent("SrcCancel3")
        let destDir = tempDirectory.appendingPathComponent("DestCancel3")
        try fileManager.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: destDir, withIntermediateDirectories: true)

        let srcFile = srcDir.appendingPathComponent("conflict_target_cancel")
        let destFolder = destDir.appendingPathComponent("conflict_target_cancel")

        try "File Data".data(using: .utf8)!.write(to: srcFile)
        try fileManager.createDirectory(at: destFolder, withIntermediateDirectories: true)
        let insideDest = destFolder.appendingPathComponent("important.txt")
        try "Important Data".data(using: .utf8)!.write(to: insideDest)

        let result = await engine.copyAndMerge(
            from: srcFile,
            to: destFolder,
            conflictResolver: { _, _, kind in
                XCTAssertEqual(kind, .fileOverwritingFolder)
                return .cancel
            }
        )

        XCTAssertTrue(result.isCancelled, "Result must indicate cancellation")
        XCTAssertTrue(fileManager.fileExists(atPath: insideDest.path), "Destination folder must NOT be deleted on cancel")
    }

    func testTypeConflict_FileOverwritingFolder_Replace() async throws {
        let srcDir = tempDirectory.appendingPathComponent("SrcReplace3")
        let destDir = tempDirectory.appendingPathComponent("DestReplace3")
        try fileManager.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: destDir, withIntermediateDirectories: true)

        let srcFile = srcDir.appendingPathComponent("conflict_replace")
        let destFolder = destDir.appendingPathComponent("conflict_replace")

        try "Replacement File".data(using: .utf8)!.write(to: srcFile)
        try fileManager.createDirectory(at: destFolder, withIntermediateDirectories: true)
        try "Old Nested".data(using: .utf8)!.write(to: destFolder.appendingPathComponent("nested.txt"))

        let result = await engine.copyAndMerge(
            from: srcFile,
            to: destFolder,
            conflictResolver: { _, _, kind in
                XCTAssertEqual(kind, .fileOverwritingFolder)
                return .replace
            }
        )

        XCTAssertFalse(result.isCancelled)
        XCTAssertTrue(result.failed.isEmpty, "Failed records should be empty: \(result.failed)")
        var isDir: ObjCBool = false
        XCTAssertTrue(fileManager.fileExists(atPath: destFolder.path, isDirectory: &isDir))
        XCTAssertFalse(isDir.boolValue, "Destination should now be a regular file after Replace")
        let content = try String(contentsOf: destFolder)
        XCTAssertEqual(content, "Replacement File")
    }

    func testTypeConflict_FolderOverwritingFile_SkipAndReplace() async throws {
        let srcDir = tempDirectory.appendingPathComponent("SrcFolderConflict3")
        let destDir = tempDirectory.appendingPathComponent("DestFolderConflict3")
        try fileManager.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: destDir, withIntermediateDirectories: true)

        let srcFolder = srcDir.appendingPathComponent("conflict_folder")
        let destFile = destDir.appendingPathComponent("conflict_folder")

        try fileManager.createDirectory(at: srcFolder, withIntermediateDirectories: true)
        try "Nested in src".data(using: .utf8)!.write(to: srcFolder.appendingPathComponent("item.txt"))
        try "Existing file at dest".data(using: .utf8)!.write(to: destFile)

        // 1. Skip
        let skipResult = await engine.copyAndMerge(
            from: srcFolder,
            to: destFile,
            conflictResolver: { _, _, kind in
                XCTAssertEqual(kind, .folderOverwritingFile)
                return .skip
            }
        )
        XCTAssertTrue(skipResult.skipped.contains(srcFolder.standardizedFileURL))
        var isDir: ObjCBool = false
        XCTAssertTrue(fileManager.fileExists(atPath: destFile.path, isDirectory: &isDir))
        XCTAssertFalse(isDir.boolValue, "Destination file must still remain a file")

        // 2. Replace
        let replaceResult = await engine.copyAndMerge(
            from: srcFolder,
            to: destFile,
            conflictResolver: { _, _, kind in
                XCTAssertEqual(kind, .folderOverwritingFile)
                return .replace
            }
        )
        XCTAssertFalse(replaceResult.isCancelled)
        XCTAssertTrue(replaceResult.failed.isEmpty, "Failed records should be empty: \(replaceResult.failed)")
        XCTAssertTrue(fileManager.fileExists(atPath: destFile.path, isDirectory: &isDir))
        XCTAssertTrue(isDir.boolValue, "Destination must now be a directory")
        XCTAssertTrue(fileManager.fileExists(atPath: destFile.appendingPathComponent("item.txt").path))
    }

    // MARK: - 4. Test Hủy thao tác & Báo cáo kết quả I/O chính xác
    func testCancellationAndFailureReporting() async throws {
        let srcFolder = tempDirectory.appendingPathComponent("CancelTestSrc4")
        let destFolder = tempDirectory.appendingPathComponent("CancelTestDst4")

        try fileManager.createDirectory(at: srcFolder, withIntermediateDirectories: true)
        for i in 1...5 {
            try "Data \(i)".data(using: .utf8)!.write(to: srcFolder.appendingPathComponent("file\(i).txt"))
        }

        let task = Task {
            await engine.copyAndMerge(
                from: srcFolder,
                to: destFolder,
                conflictResolver: { _, _, _ in .replace }
            )
        }
        task.cancel()
        let result = await task.value

        XCTAssertTrue(result.isCancelled, "Operation should be marked as cancelled")
        XCTAssertTrue(result.succeeded.count + result.failed.count + result.skipped.count > 0, "Reporting must track items accurately")
    }

    // MARK: - 5. Test Windows Conflict Prompt: Replace All & Skip
    func testWindowsFileCollision_WithReplaceAll_OverwritesAllSubsequentFiles() async throws {
        let srcDir = tempDirectory.appendingPathComponent("Src5")
        let destDir = tempDirectory.appendingPathComponent("Dest5")
        try fileManager.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: destDir, withIntermediateDirectories: true)

        try "New 1".data(using: .utf8)!.write(to: srcDir.appendingPathComponent("f1.txt"))
        try "New 2".data(using: .utf8)!.write(to: srcDir.appendingPathComponent("f2.txt"))

        try "Old 1".data(using: .utf8)!.write(to: destDir.appendingPathComponent("f1.txt"))
        try "Old 2".data(using: .utf8)!.write(to: destDir.appendingPathComponent("f2.txt"))

        var promptCount = 0
        let result = await engine.copyAndMerge(
            from: srcDir,
            to: destDir,
            conflictResolver: { _, _, _ in
                promptCount += 1
                return .replaceAll
            }
        )

        XCTAssertTrue(result.failed.isEmpty)
        XCTAssertEqual(promptCount, 1, "ReplaceAll should only prompt once and auto-overwrite subsequent colliding files")
        XCTAssertEqual(try String(contentsOf: destDir.appendingPathComponent("f1.txt")), "New 1")
        XCTAssertEqual(try String(contentsOf: destDir.appendingPathComponent("f2.txt")), "New 2")
    }

    func testWindowsFileCollision_WithSkip_PreservesDestinationFile() async throws {
        let srcFile = tempDirectory.appendingPathComponent("src_skip.txt")
        let destFile = tempDirectory.appendingPathComponent("dst_skip.txt")
        try "New Data".data(using: .utf8)!.write(to: srcFile)
        try "Old Data".data(using: .utf8)!.write(to: destFile)

        let result = await engine.copyAndMerge(
            from: srcFile,
            to: destFile,
            conflictResolver: { _, _, _ in .skip }
        )

        XCTAssertTrue(result.skipped.contains(srcFile.standardizedFileURL))
        XCTAssertEqual(try String(contentsOf: destFile), "Old Data", "Destination must remain untouched on Skip")
    }

    // MARK: - 6. Regression Test Bug 1: Không Hijack sang danh sách App khi thư mục con rỗng hoặc có tên giống Bundle ID
    func testSubfolderInsideContainer_DoesNotHijackToAppListWhenEmptyOrBundleIDNamed() throws {
        // Seed a fake app in ContainerMetadataCache to ensure the cache is non-empty
        ContainerMetadataCache.shared.store(
            app: AppContainerMetadata(
                uuid: UUID().uuidString,
                containerPath: "/var/mobile/Containers/Data/Application/\(UUID().uuidString)",
                bundleID: "ai.x.GrokApp",
                appName: "ai.x.GrokApp",
                icon: nil,
                isUserApp: true,
                modificationDate: nil
            )
        )
        ContainerMetadataCache.shared.rebuildApplicationDirectoryListCache()

        let fakeContainerSubdir = tempDirectory
            .appendingPathComponent("Containers/Data/Application/\(UUID().uuidString)/Documents/Patches/Patch1", isDirectory: true)
        let bundleNamedFolder = fakeContainerSubdir.appendingPathComponent("com.apple.AAUIViewService", isDirectory: true)
        try fileManager.createDirectory(at: bundleNamedFolder, withIntermediateDirectories: true)

        let beforeDelete = ContainerStore.listFiles(at: fakeContainerSubdir.path)
        XCTAssertEqual(beforeDelete.count, 1)
        XCTAssertEqual(beforeDelete.first?.name, "com.apple.AAUIViewService")
        XCTAssertFalse(beforeDelete.first?.isAppContainer ?? true, "Regular subfolder must never be marked as an App Container")

        // Delete the subfolder so Patch1 is now empty
        try fileManager.removeItem(at: bundleNamedFolder)
        let afterDelete = ContainerStore.listFiles(at: fakeContainerSubdir.path)
        XCTAssertTrue(afterDelete.isEmpty, "Empty subfolder inside container must return [] and NEVER hijack into the installed apps list")
    }

    // MARK: - 8. Regression Test: Không báo xung đột giả khi copy vào thư mục đích hoặc thư mục rỗng
    func testCopySingleFile_IntoParentDirectoryWithoutFilename_DoesNotFalseConflict() async throws {
        let patchesDir = tempDirectory.appendingPathComponent("Patches", isDirectory: true)
        try fileManager.createDirectory(at: patchesDir, withIntermediateDirectories: true)

        let srcZip = tempDirectory.appendingPathComponent("NgoKhongVoTuong.zip")
        try "ZIP_BYTES".data(using: .utf8)!.write(to: srcZip)

        var promptCount = 0
        let result = await engine.copyAndMerge(
            from: srcZip,
            to: patchesDir,
            conflictResolver: { _, _, _ in
                promptCount += 1
                return .cancel
            }
        )

        XCTAssertEqual(promptCount, 0, "Copying a new file into parent directory must NEVER prompt for fileOverwritingFolder conflict")
        XCTAssertTrue(result.failed.isEmpty)
        XCTAssertTrue(fileManager.fileExists(atPath: patchesDir.appendingPathComponent("NgoKhongVoTuong.zip").path))
    }

    func testCopyDirectory_IntoExistingNonCollidingFolder_AutoMergesWithoutPrompt() async throws {
        let stagingDir = tempDirectory.appendingPathComponent("ExtractStaging", isDirectory: true)
        let patchesDir = tempDirectory.appendingPathComponent("PatchesExisting", isDirectory: true)
        try fileManager.createDirectory(at: stagingDir.appendingPathComponent("files/sub"), withIntermediateDirectories: true)
        try fileManager.createDirectory(at: patchesDir.appendingPathComponent("files"), withIntermediateDirectories: true)
        try "NEW_CONTENT".data(using: .utf8)!.write(to: stagingDir.appendingPathComponent("files/sub/hero.bytes"))
        try "EXISTING_OTHER".data(using: .utf8)!.write(to: patchesDir.appendingPathComponent("files/keep.txt"))

        var promptCount = 0
        let result = await engine.copyAndMerge(
            from: stagingDir,
            to: patchesDir,
            conflictResolver: { _, _, _ in
                promptCount += 1
                return .cancel
            }
        )

        XCTAssertEqual(promptCount, 0, "Directory-over-directory merge with non-colliding children must NEVER prompt")
        XCTAssertTrue(result.failed.isEmpty)
        XCTAssertEqual(try String(contentsOf: patchesDir.appendingPathComponent("files/sub/hero.bytes")), "NEW_CONTENT")
        XCTAssertEqual(try String(contentsOf: patchesDir.appendingPathComponent("files/keep.txt")), "EXISTING_OTHER")
    }

    // MARK: - 9. Regression Test: Replace All phải triệt tiêu mọi popup tiếp theo (cả File-vs-File và Type Conflict)
    func testReplaceAllConflicts_SuppressesAllSubsequentPrompts_IncludingTypeConflicts() async throws {
        let srcDir = tempDirectory.appendingPathComponent("SrcReplaceAll", isDirectory: true)
        let destDir = tempDirectory.appendingPathComponent("DestReplaceAll", isDirectory: true)
        try fileManager.createDirectory(at: srcDir.appendingPathComponent("a_nested"), withIntermediateDirectories: true)
        try fileManager.createDirectory(at: destDir, withIntermediateDirectories: true)

        // Multiple colliding items: file-vs-file AND folder-vs-file AND file-vs-folder
        try "new_a".data(using: .utf8)!.write(to: srcDir.appendingPathComponent("file1.txt"))
        try "new_b".data(using: .utf8)!.write(to: srcDir.appendingPathComponent("file2.txt"))
        try "new_nested".data(using: .utf8)!.write(to: srcDir.appendingPathComponent("a_nested/inner.txt"))
        try "new_type".data(using: .utf8)!.write(to: srcDir.appendingPathComponent("type_item"))

        try "old_a".data(using: .utf8)!.write(to: destDir.appendingPathComponent("file1.txt"))
        try "old_b".data(using: .utf8)!.write(to: destDir.appendingPathComponent("file2.txt"))
        try "old_file_where_folder_goes".data(using: .utf8)!.write(to: destDir.appendingPathComponent("a_nested"))
        try fileManager.createDirectory(at: destDir.appendingPathComponent("type_item"), withIntermediateDirectories: true)
        try "inside_old_dir".data(using: .utf8)!.write(to: destDir.appendingPathComponent("type_item/stale.txt"))

        var promptCount = 0
        let result = await engine.copyAndMerge(
            from: srcDir,
            to: destDir,
            conflictResolver: { _, _, _ in
                promptCount += 1
                return .replaceAll
            }
        )

        XCTAssertTrue(result.failed.isEmpty, "Errors: \(result.failed)")
        XCTAssertEqual(promptCount, 1, "Selecting Replace All on the first conflict must suppress ALL subsequent prompts including type conflicts")
        XCTAssertTrue(engine.shouldReplaceAllConflicts)
        XCTAssertEqual(try String(contentsOf: destDir.appendingPathComponent("file1.txt")), "new_a")
        XCTAssertEqual(try String(contentsOf: destDir.appendingPathComponent("file2.txt")), "new_b")
        XCTAssertEqual(try String(contentsOf: destDir.appendingPathComponent("a_nested/inner.txt")), "new_nested")
        XCTAssertEqual(try String(contentsOf: destDir.appendingPathComponent("type_item")), "new_type")
    }

    // MARK: - 10. P0: Copy lên chính nó phải là no-op, không được báo thành công
    func testCopySamePathIsNoOpAndKeepsSource() async throws {
        let file = tempDirectory.appendingPathComponent("same_path.txt")
        try "KEEP_ME".data(using: .utf8)!.write(to: file)

        let result = await engine.copyAndMerge(
            from: file,
            to: file,
            conflictResolver: { _, _, _ in .replace }
        )

        XCTAssertTrue(result.succeeded.isEmpty, "Copying a file onto itself must not report success")
        XCTAssertEqual(result.skipped, [file.standardizedFileURL])
        XCTAssertTrue(fileManager.fileExists(atPath: file.path))
        XCTAssertEqual(try String(contentsOf: file), "KEEP_ME")
    }

    // MARK: - 11. P0: Không được copy folder vào chính folder con của nó
    func testCopyFolderIntoOwnSubfolderIsRejected() async throws {
        let sourceFolder = tempDirectory.appendingPathComponent("RecursiveSource")
        try fileManager.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
        try "payload".data(using: .utf8)!.write(to: sourceFolder.appendingPathComponent("file.txt"))

        let nestedDestination = sourceFolder.appendingPathComponent("Nested/Child")
        let result = await engine.copyAndMerge(
            from: sourceFolder,
            to: nestedDestination,
            conflictResolver: { _, _, _ in .replace }
        )

        XCTAssertFalse(result.failed.isEmpty, "Copying a folder into its own subfolder must fail")
        XCTAssertTrue(result.succeeded.isEmpty)
        XCTAssertFalse(fileManager.fileExists(atPath: nestedDestination.path))
        XCTAssertTrue(fileManager.fileExists(atPath: sourceFolder.appendingPathComponent("file.txt").path))
    }

    // MARK: - 12. P0: Cut chỉ được xoá nguồn khi mọi mục đều copy thành công
    func testCanDeleteCutSourceRequiresCompleteSuccess() {
        let source = tempDirectory.appendingPathComponent("CutSource")
        let destination = tempDirectory.appendingPathComponent("CutDestination")
        let successfulResult = FileIOResult(succeeded: [destination])

        XCTAssertTrue(engine.canDeleteCutSource(
            sourceURL: source,
            destinationURL: destination,
            result: successfulResult
        ))

        var skippedResult = successfulResult
        skippedResult.skipped = [source.appendingPathComponent("skipped.txt")]
        XCTAssertFalse(engine.canDeleteCutSource(
            sourceURL: source,
            destinationURL: destination,
            result: skippedResult
        ), "A cut must keep its source when any item was skipped")

        var failedResult = successfulResult
        failedResult.failed = [FileIOFailureRecord(url: destination, reason: "test failure")]
        XCTAssertFalse(engine.canDeleteCutSource(
            sourceURL: source,
            destinationURL: destination,
            result: failedResult
        ))

        var cancelledResult = successfulResult
        cancelledResult.isCancelled = true
        XCTAssertFalse(engine.canDeleteCutSource(
            sourceURL: source,
            destinationURL: destination,
            result: cancelledResult
        ))

        XCTAssertFalse(engine.canDeleteCutSource(
            sourceURL: source,
            destinationURL: source,
            result: successfulResult
        ), "Cut + paste in the same directory must never delete the source")

        XCTAssertFalse(engine.canDeleteCutSource(
            sourceURL: source,
            destinationURL: source.appendingPathComponent("Nested"),
            result: successfulResult
        ))
    }

    // MARK: - 13. P0: Rename không được ghi đè file đích đã tồn tại
    func testRenameRefusesToOverwriteExistingDestination() async throws {
        let firstName = tempDirectory.appendingPathComponent("rename_a.txt")
        let secondName = tempDirectory.appendingPathComponent("rename_b.txt")
        try "A".data(using: .utf8)!.write(to: firstName)
        try "B".data(using: .utf8)!.write(to: secondName)

        do {
            try await engine.renameItem(at: firstName, to: secondName)
            XCTFail("Renaming onto an existing file must throw instead of overwriting it")
        } catch {
            // expected
        }

        XCTAssertEqual(try String(contentsOf: firstName), "A")
        XCTAssertEqual(try String(contentsOf: secondName), "B")

        let thirdName = tempDirectory.appendingPathComponent("rename_c.txt")
        try await engine.renameItem(at: firstName, to: thirdName)
        XCTAssertFalse(fileManager.fileExists(atPath: firstName.path))
        XCTAssertEqual(try String(contentsOf: thirdName), "A")
    }

    // MARK: - 14. P1: Từ chối symlink khi ghi/đổi tên/tạo thư mục
    func testCopySingleFileRejectsSymbolicLinkSource() throws {
        let realFile = tempDirectory.appendingPathComponent("symlink_real.txt")
        try "REAL".data(using: .utf8)!.write(to: realFile)
        let link = tempDirectory.appendingPathComponent("symlink_source.txt")
        try fileManager.createSymbolicLink(at: link, withDestinationURL: realFile)

        let destination = tempDirectory.appendingPathComponent("symlink_dest.txt")
        XCTAssertThrowsError(try engine.copySingleFile(from: link, to: destination)) { error in
            XCTAssertEqual(error as? FileIOEngineError, .symbolicLinkUnsupported)
        }
        XCTAssertFalse(fileManager.fileExists(atPath: destination.path))
        XCTAssertEqual(try String(contentsOf: realFile), "REAL")
    }

    func testRenameRejectsSymbolicLinkSource() async throws {
        let realFile = tempDirectory.appendingPathComponent("rename_symlink_real.txt")
        try "REAL".data(using: .utf8)!.write(to: realFile)
        let link = tempDirectory.appendingPathComponent("rename_symlink_source.txt")
        try fileManager.createSymbolicLink(at: link, withDestinationURL: realFile)

        let destination = tempDirectory.appendingPathComponent("rename_symlink_dest.txt")
        do {
            try await engine.renameItem(at: link, to: destination)
            XCTFail("Renaming a symbolic link must throw")
        } catch {
            XCTAssertEqual(error as? FileIOEngineError, .symbolicLinkUnsupported)
        }

        XCTAssertTrue(fileManager.fileExists(atPath: link.path))
        XCTAssertEqual(try String(contentsOf: realFile), "REAL")
        XCTAssertFalse(fileManager.fileExists(atPath: destination.path))
    }

    func testRenameRejectsSymbolicLinkDestinationParent() async throws {
        let realDirectory = tempDirectory.appendingPathComponent("symlink_real_dir", isDirectory: true)
        try fileManager.createDirectory(at: realDirectory, withIntermediateDirectories: true)
        let linkDirectory = tempDirectory.appendingPathComponent("symlink_dir", isDirectory: true)
        try fileManager.createSymbolicLink(at: linkDirectory, withDestinationURL: realDirectory)

        let source = tempDirectory.appendingPathComponent("rename_into_symlink.txt")
        try "PAYLOAD".data(using: .utf8)!.write(to: source)

        do {
            try await engine.renameItem(
                at: source,
                to: linkDirectory.appendingPathComponent("rename_into_symlink.txt")
            )
            XCTFail("Renaming through a symlinked directory must throw")
        } catch {
            XCTAssertEqual(error as? FileIOEngineError, .symbolicLinkUnsupported)
        }
        XCTAssertTrue(fileManager.fileExists(atPath: source.path))
        XCTAssertFalse(fileManager.fileExists(atPath: realDirectory.appendingPathComponent("rename_into_symlink.txt").path))
    }

    func testCreateFolderRejectsSymbolicLinkParent() async throws {
        let realDirectory = tempDirectory.appendingPathComponent("create_symlink_real_dir", isDirectory: true)
        try fileManager.createDirectory(at: realDirectory, withIntermediateDirectories: true)
        let linkDirectory = tempDirectory.appendingPathComponent("create_symlink_dir", isDirectory: true)
        try fileManager.createSymbolicLink(at: linkDirectory, withDestinationURL: realDirectory)

        do {
            try await engine.createFolder(at: linkDirectory.appendingPathComponent("NewFolder", isDirectory: true))
            XCTFail("Creating a folder through a symlinked directory must throw")
        } catch {
            XCTAssertEqual(error as? FileIOEngineError, .symbolicLinkUnsupported)
        }
        XCTAssertFalse(fileManager.fileExists(atPath: realDirectory.appendingPathComponent("NewFolder").path))
    }

    // MARK: - 15. Server Overwrite Mapping Execution & Traversal Guard
    func testApplyMappedFiles_CopiesCreatesParentsAndRejectsTraversal() async throws {
        let sourceRoot = tempDirectory.appendingPathComponent("MappedSource", isDirectory: true)
        let destinationRoot = tempDirectory.appendingPathComponent("MappedDest", isDirectory: true)
        try fileManager.createDirectory(at: sourceRoot.appendingPathComponent("1.64.1/Databin/Client", isDirectory: true), withIntermediateDirectories: true)
        try fileManager.createDirectory(at: destinationRoot.appendingPathComponent("Resources/1.64.1/Databin/Client", isDirectory: true), withIntermediateDirectories: true)

        let srcFile = sourceRoot.appendingPathComponent("1.64.1/Databin/Client/HeroSkin.bytes")
        try Data("NEW_SKIN_DATA".utf8).write(to: srcFile)
        try Data("IGNORED_EXTRA".utf8).write(to: sourceRoot.appendingPathComponent("ignored.txt"))
        try Data("UNSAFE".utf8).write(to: sourceRoot.appendingPathComponent("unsafe_src.bin"))

        let existingDestFile = destinationRoot.appendingPathComponent("Resources/1.64.1/Databin/Client/HeroSkin.bytes")
        try Data("OLD_SKIN".utf8).write(to: existingDestFile)

        let mappings: [(source: String, destination: String)] = [
            (source: "1.64.1/Databin/Client/HeroSkin.bytes", destination: "Resources/1.64.1/Databin/Client/HeroSkin.bytes"),
            (source: "unsafe_src.bin", destination: "../../escape.txt"),
        ]

        let result = await engine.applyMappedFiles(
            mappings,
            from: sourceRoot,
            to: destinationRoot,
            conflictResolver: { _, _, _ in .replace }
        )

        XCTAssertEqual(result.succeeded.count, 1)
        XCTAssertEqual(result.failed.count, 1, "Path traversal destination must be rejected")
        XCTAssertEqual(try Data(contentsOf: existingDestFile), Data("NEW_SKIN_DATA".utf8))
        XCTAssertFalse(fileManager.fileExists(atPath: destinationRoot.appendingPathComponent("ignored.txt").path))
        XCTAssertFalse(fileManager.fileExists(atPath: tempDirectory.deletingLastPathComponent().appendingPathComponent("escape.txt").path))
    }

    // MARK: - 16. Direct Read, Shallow Child Count & Bulk Sibling Batch Context
    func testReadDataDirectlyAndShallowChildCount() throws {
        let emptyFile = tempDirectory.appendingPathComponent("empty.bin")
        try Data().write(to: emptyFile)
        XCTAssertEqual(ContainerStore.readDataDirectly(atPath: emptyFile.path), Data())

        let payload = Data([0x00, 0x54, 0x4F, 0x54, 0xFF])
        let normalFile = tempDirectory.appendingPathComponent("sample.bin")
        try payload.write(to: normalFile)
        XCTAssertEqual(ContainerStore.readDataDirectly(atPath: normalFile.path), payload)

        let missingFile = tempDirectory.appendingPathComponent("does_not_exist.bin")
        XCTAssertNil(ContainerStore.readDataDirectly(atPath: missingFile.path))

        let hiddenFile = tempDirectory.appendingPathComponent(".DS_Store")
        try Data([0x01]).write(to: hiddenFile)
        // `tempDirectory` currently has: empty.bin, sample.bin, .DS_Store -> shallow count should ignore dotfiles (= 2)
        XCTAssertEqual(ContainerStore.shallowChildCount(atPath: tempDirectory.path), 2)
    }

    func testBulkApplyMappedFilesPreservesSiblingFilesAndEmptyFiles() async throws {
        let sourceRoot = tempDirectory.appendingPathComponent("BulkSource", isDirectory: true)
        let destinationRoot = tempDirectory.appendingPathComponent("BulkDest", isDirectory: true)
        let nestedSrc = sourceRoot.appendingPathComponent("Resources/1.64.1/Sub", isDirectory: true)
        try fileManager.createDirectory(at: nestedSrc, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: destinationRoot, withIntermediateDirectories: true)

        var mappings: [(source: String, destination: String)] = []
        for idx in 0..<25 {
            let name = "file_\(idx).bytes"
            let content = idx == 0 ? Data() : Data(repeating: UInt8(idx & 0xFF), count: 1024 + idx)
            try content.write(to: nestedSrc.appendingPathComponent(name))
            mappings.append((
                source: "Resources/1.64.1/Sub/\(name)",
                destination: "Resources/1.64.1/Sub/\(name)"
            ))
        }

        let result = await engine.applyMappedFiles(
            mappings,
            from: sourceRoot,
            to: destinationRoot,
            conflictResolver: { _, _, _ in .replaceAll }
        )

        XCTAssertEqual(result.succeeded.count, 25)
        XCTAssertTrue(result.failed.isEmpty)
        for idx in 0..<25 {
            let destFile = destinationRoot.appendingPathComponent("Resources/1.64.1/Sub/file_\(idx).bytes")
            let expected = idx == 0 ? Data() : Data(repeating: UInt8(idx & 0xFF), count: 1024 + idx)
            XCTAssertEqual(try Data(contentsOf: destFile), expected)
        }
    }

    // MARK: - 17. Mapped Progress Reporting, Security-Scoped Bookmarks & Fast ZIP Extractor
    func testApplyMappedFilesReportsProgress() async throws {
        let sourceRoot = tempDirectory.appendingPathComponent("ProgressSource", isDirectory: true)
        let destinationRoot = tempDirectory.appendingPathComponent("ProgressDest", isDirectory: true)
        try fileManager.createDirectory(at: sourceRoot, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: destinationRoot, withIntermediateDirectories: true)

        var mappings: [(source: String, destination: String)] = []
        for idx in 1...6 {
            let name = "item_\(idx).bin"
            try Data("payload_\(idx)".utf8).write(to: sourceRoot.appendingPathComponent(name))
            mappings.append((source: name, destination: name))
        }

        final class ProgressRecorder: @unchecked Sendable {
            private let lock = NSLock()
            private var counts: [Int] = []

            func record(_ count: Int) {
                lock.lock()
                counts.append(count)
                lock.unlock()
            }

            var snapshot: [Int] {
                lock.lock()
                defer { lock.unlock() }
                return counts
            }
        }

        let recorder = ProgressRecorder()
        let result = await engine.applyMappedFiles(
            mappings,
            from: sourceRoot,
            to: destinationRoot,
            progressHandler: { completed, _ in
                recorder.record(completed)
            },
            conflictResolver: { _, _, _ in .replaceAll }
        )

        let reportedCounts = recorder.snapshot
        XCTAssertEqual(result.succeeded.count, 6)
        XCTAssertTrue(result.failed.isEmpty)
        XCTAssertEqual(reportedCounts.last, 6)
        XCTAssertEqual(reportedCounts.count, 6)
    }

    func testSecurityScopedFolderManagerBookmarksDeduplicationAndPathMatching() throws {
        let suiteName = "totorox.test.bookmarks.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let folderA = tempDirectory.appendingPathComponent("FolderA", isDirectory: true)
        let folderA2 = tempDirectory.appendingPathComponent("FolderA2", isDirectory: true)
        let folderB = tempDirectory.appendingPathComponent("FolderB", isDirectory: true)
        try fileManager.createDirectory(at: folderA, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: folderA2, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: folderB, withIntermediateDirectories: true)

        let manager = SecurityScopedFolderManager(defaults: defaults, storageKey: "test.bookmarks")
        let entryA = manager.addFolder(url: folderA)
        _ = manager.addFolder(url: folderB)
        XCTAssertEqual(manager.folders.count, 2)
        XCTAssertEqual(manager.folders.first?.displayName, "FolderB")

        // Re-adding FolderA deduplicates and promotes it to the front
        _ = manager.addFolder(url: folderA)
        XCTAssertEqual(manager.folders.count, 2)
        XCTAssertEqual(manager.folders.first?.id, entryA.id)

        // Subpath matching accepts nested paths and rejects sibling prefix collisions
        let nestedPath = folderA.appendingPathComponent("Sub/file.txt").path
        XCTAssertEqual(manager.matchingFolder(forPath: nestedPath)?.id, entryA.id)
        XCTAssertNil(manager.matchingFolder(forPath: folderA2.path))

        // Persistence across fresh manager instance
        let restored = SecurityScopedFolderManager(defaults: defaults, storageKey: "test.bookmarks")
        XCTAssertEqual(restored.folders.count, 2)
        XCTAssertEqual(restored.folders.first?.id, entryA.id)

        restored.removeFolder(id: entryA.id)
        XCTAssertEqual(restored.folders.count, 1)

        restored.clearAll()
        XCTAssertTrue(restored.folders.isEmpty)
    }

    func testZIPArchiveExtractorFlatContentsProgressCancellationAndSymlinkRejection() throws {
        let converter = PatchZipConverter()
        let zipData = try converter.buildZipArchive(entries: [
            ("Resources/alpha.txt", Data("ALPHA".utf8)),
            ("Resources/Sub/beta.bin", Data([0x01, 0x02, 0x03, 0x04]))
        ])
        let zipURL = tempDirectory.appendingPathComponent("sample_flat.zip")
        try zipData.write(to: zipURL)

        let extractDir = tempDirectory.appendingPathComponent("FlatOut", isDirectory: true)
        var progressEvents: [(Int, Int)] = []
        let count = try ZIPArchiveExtractor.extractFlatContents(
            archiveURL: zipURL,
            into: extractDir,
            progressHandler: { extracted, total, _ in
                progressEvents.append((extracted, total))
            }
        )

        XCTAssertEqual(count, 2)
        XCTAssertFalse(progressEvents.isEmpty)
        XCTAssertEqual(progressEvents.last?.0, 2)
        XCTAssertEqual(progressEvents.last?.1, 2)
        XCTAssertEqual(try String(contentsOf: extractDir.appendingPathComponent("Resources/alpha.txt")), "ALPHA")
        XCTAssertEqual(try Data(contentsOf: extractDir.appendingPathComponent("Resources/Sub/beta.bin")), Data([0x01, 0x02, 0x03, 0x04]))

        // Immediate cancellation must throw CancellationError
        let cancelDir = tempDirectory.appendingPathComponent("FlatCancelled", isDirectory: true)
        XCTAssertThrowsError(
            try ZIPArchiveExtractor.extractFlatContents(
                archiveURL: zipURL,
                into: cancelDir,
                shouldCancel: { true }
            )
        ) { error in
            XCTAssertTrue(error is CancellationError)
        }

        // Symlink entry inside ZIP must be rejected with symbolicLinkUnsupported
        let symlinkZipURL = tempDirectory.appendingPathComponent("symlink_entry.zip")
        var symArchive = Data()
        func appendU16(_ v: UInt16, to d: inout Data) {
            d.append(UInt8(v & 0xFF))
            d.append(UInt8((v >> 8) & 0xFF))
        }
        func appendU32(_ v: UInt32, to d: inout Data) {
            d.append(UInt8(v & 0xFF))
            d.append(UInt8((v >> 8) & 0xFF))
            d.append(UInt8((v >> 16) & 0xFF))
            d.append(UInt8((v >> 24) & 0xFF))
        }
        let nameBytes = Data("link.txt".utf8)
        let targetBytes = Data("/etc/passwd".utf8)
        appendU32(0x0403_4b50, to: &symArchive)
        appendU16(20, to: &symArchive)
        appendU16(0, to: &symArchive)
        appendU16(0, to: &symArchive)
        appendU16(0, to: &symArchive)
        appendU16(0, to: &symArchive)
        appendU32(0, to: &symArchive)
        appendU32(UInt32(targetBytes.count), to: &symArchive)
        appendU32(UInt32(targetBytes.count), to: &symArchive)
        appendU16(UInt16(nameBytes.count), to: &symArchive)
        appendU16(0, to: &symArchive)
        symArchive.append(nameBytes)
        symArchive.append(targetBytes)

        let cdOffset = UInt32(symArchive.count)
        var cd = Data()
        appendU32(0x0201_4b50, to: &cd)
        appendU16(0x0314, to: &cd) // Unix
        appendU16(20, to: &cd)
        appendU16(0, to: &cd)
        appendU16(0, to: &cd)
        appendU16(0, to: &cd)
        appendU16(0, to: &cd)
        appendU32(0, to: &cd)
        appendU32(UInt32(targetBytes.count), to: &cd)
        appendU32(UInt32(targetBytes.count), to: &cd)
        appendU16(UInt16(nameBytes.count), to: &cd)
        appendU16(0, to: &cd)
        appendU16(0, to: &cd)
        appendU16(0, to: &cd)
        appendU16(0, to: &cd)
        appendU32(UInt32(0o120777) << 16, to: &cd) // S_IFLNK
        appendU32(0, to: &cd)
        cd.append(nameBytes)
        symArchive.append(cd)

        appendU32(0x0605_4b50, to: &symArchive)
        appendU16(0, to: &symArchive)
        appendU16(0, to: &symArchive)
        appendU16(1, to: &symArchive)
        appendU16(1, to: &symArchive)
        appendU32(UInt32(cd.count), to: &symArchive)
        appendU32(cdOffset, to: &symArchive)
        appendU16(0, to: &symArchive)
        try symArchive.write(to: symlinkZipURL)

        let symOut = tempDirectory.appendingPathComponent("SymOut", isDirectory: true)
        XCTAssertThrowsError(
            try ZIPArchiveExtractor.extractFlatContents(archiveURL: symlinkZipURL, into: symOut)
        ) { error in
            XCTAssertEqual(error as? ZIPArchiveExtractorError, .symbolicLinkUnsupported)
        }
    }

    func testDirectorySizeServiceCountsAndCalculatesAccurately() throws {
        let root = tempDirectory.appendingPathComponent("DirSizeRoot", isDirectory: true)
        let child = root.appendingPathComponent("Child", isDirectory: true)
        try fileManager.createDirectory(at: child, withIntermediateDirectories: true)
        try Data(repeating: 0xAA, count: 120).write(to: root.appendingPathComponent("a.bin"))
        try Data(repeating: 0xBB, count: 380).write(to: child.appendingPathComponent("b.bin"))
        try Data().write(to: child.appendingPathComponent("empty.bin"))

        let result = DirectorySizeService.calculateSizeSync(at: root.path)
        XCTAssertEqual(result.totalBytes, 500)
        XCTAssertEqual(result.fileCount, 3)
        XCTAssertEqual(result.folderCount, 1)
        XCTAssertEqual(DirectorySizeService.countImmediateChildren(at: root.path), 2)
        XCTAssertEqual(DirectorySizeService.countImmediateChildren(at: child.path), 2)
    }

    func testDeleteItemUnlinksDirectorySymlinkWithoutTouchingTargetAndReadCapEnforced() async throws {
        let externalDir = tempDirectory.appendingPathComponent("ExternalTarget", isDirectory: true)
        try fileManager.createDirectory(at: externalDir, withIntermediateDirectories: true)
        let keptFile = externalDir.appendingPathComponent("must_keep.txt")
        try Data("SAFE".utf8).write(to: keptFile)

        let linkDir = tempDirectory.appendingPathComponent("DirSymlink")
        try fileManager.createSymbolicLink(at: linkDir, withDestinationURL: externalDir)

        try await engine.deleteItem(at: linkDir)
        XCTAssertFalse(fileManager.fileExists(atPath: linkDir.path))
        XCTAssertEqual(try Data(contentsOf: keptFile), Data("SAFE".utf8))

        let capFile = tempDirectory.appendingPathComponent("capped.bin")
        try Data(repeating: 0x55, count: 64).write(to: capFile)
        XCTAssertNil(ContainerStore.readDataDirectly(atPath: capFile.path, maxBytes: 32))
        XCTAssertEqual(ContainerStore.readDataDirectly(atPath: capFile.path, maxBytes: 64)?.count, 64)
    }

    func testCancelledCopyDoesNotTruncateExistingDestination() async throws {
        let srcDir = tempDirectory.appendingPathComponent("CancelSrc", isDirectory: true)
        let dstDir = tempDirectory.appendingPathComponent("CancelDst", isDirectory: true)
        try fileManager.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: dstDir, withIntermediateDirectories: true)

        let srcFile = srcDir.appendingPathComponent("mod.bin")
        let dstFile = dstDir.appendingPathComponent("mod.bin")
        let original = Data("STOCK_ORIGINAL_CONTENT".utf8)
        try Data("NEW_MOD_PAYLOAD".utf8).write(to: srcFile)
        try original.write(to: dstFile)

        let opTask = Task { () -> Bool in
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                try FileIOEngine.shared.copySingleFile(from: srcFile, to: dstFile)
                return false
            } catch is CancellationError {
                return true
            } catch {
                return false
            }
        }
        let cancelled = await opTask.value
        XCTAssertTrue(cancelled)
        XCTAssertEqual(try Data(contentsOf: dstFile), original)
    }

    func testTypeConflictPreservesExistingItemsOnFailureAndCommitsValidReplacement() async throws {
        let srcDir = tempDirectory.appendingPathComponent("ConflictSrc", isDirectory: true)
        let dstDir = tempDirectory.appendingPathComponent("ConflictDst", isDirectory: true)
        let existingFolder = dstDir.appendingPathComponent("Item")
        let existingChild = existingFolder.appendingPathComponent("keep.txt")
        try fileManager.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: existingFolder, withIntermediateDirectories: true)
        try Data("KEEP_FOLDER_FILE".utf8).write(to: existingChild)

        // Regular file source replacing folder destination cleanly removes displaced folder once staged file commits.
        let srcFile = srcDir.appendingPathComponent("Item")
        let newData = Data("FILE_REPLACEMENT".utf8)
        try newData.write(to: srcFile)

        let result = await engine.applyMappedFiles(
            [(source: "Item", destination: "Item")],
            from: srcDir,
            to: dstDir,
            conflictResolver: { _, _, kind in
                XCTAssertEqual(kind, .fileOverwritingFolder)
                return .replace
            }
        )
        XCTAssertTrue(result.failed.isEmpty)
        XCTAssertEqual(result.succeeded.count, 1)
        XCTAssertEqual(try Data(contentsOf: existingFolder), newData)

        // Folder containing a disallowed symlink child overwriting an existing regular file
        // must fail safely WITHOUT deleting or corrupting the existing regular file.
        let targetFile = dstDir.appendingPathComponent("ProtectedTarget")
        let originalFileData = Data("ORIGINAL_TARGET_FILE".utf8)
        try originalFileData.write(to: targetFile)

        let folderSrc = srcDir.appendingPathComponent("FolderWithSymlink", isDirectory: true)
        let symlinkTarget = tempDirectory.appendingPathComponent("sym_target.txt")
        try fileManager.createDirectory(at: folderSrc, withIntermediateDirectories: true)
        try Data("OK".utf8).write(to: folderSrc.appendingPathComponent("good.txt"))
        try Data("EXTERNAL".utf8).write(to: symlinkTarget)
        try fileManager.createSymbolicLink(at: folderSrc.appendingPathComponent("bad_link.txt"), withDestinationURL: symlinkTarget)

        let renamedSrc = srcDir.appendingPathComponent("ProtectedTarget", isDirectory: true)
        try fileManager.moveItem(at: folderSrc, to: renamedSrc)

        let conflictsSrcRoot = tempDirectory.appendingPathComponent("ConflictsSrcRoot", isDirectory: true)
        try fileManager.createDirectory(at: conflictsSrcRoot, withIntermediateDirectories: true)
        try fileManager.moveItem(at: renamedSrc, to: conflictsSrcRoot.appendingPathComponent("ProtectedTarget", isDirectory: true))

        let dirConflictResult = await engine.copyAndMerge(
            from: conflictsSrcRoot,
            to: dstDir,
            conflictResolver: { _, _, kind in
                XCTAssertEqual(kind, .folderOverwritingFile)
                return .replace
            }
        )
        XCTAssertFalse(dirConflictResult.failed.isEmpty)
        XCTAssertEqual(try Data(contentsOf: targetFile), originalFileData)
    }

    // MARK: - Transactional transfers

    private final class WriteLog: @unchecked Sendable {
        private let lock = NSLock()
        private var names: [String] = []

        func record(_ url: URL) {
            lock.lock()
            defer { lock.unlock() }
            names.append(url.lastPathComponent)
        }

        var recorded: [String] {
            lock.lock()
            defer { lock.unlock() }
            return names.sorted()
        }
    }

    private func transferRoots() throws -> (URL, URL) {
        let staging = tempDirectory.appendingPathComponent("stage", isDirectory: true)
        let live = tempDirectory.appendingPathComponent("live", isDirectory: true)
        for root in [staging, live] {
            try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        }
        return (staging, live)
    }

    private func inode(_ file: URL) throws -> UInt64 {
        let attributes = try fileManager.attributesOfItem(atPath: file.path)
        return try XCTUnwrap(attributes[.systemFileNumber] as? NSNumber).uint64Value
    }

    func testSmartSyncSkipsIdenticalContentAndSnapshotsOnlyChangedFiles() async throws {
        let (stage, live) = try transferRoots()
        for policy in [FileIOMergePolicy.mergeOverwrite, .smartSync] {
            let same = live.appendingPathComponent("same")
            let changed = live.appendingPathComponent("changed")
            try Data("same".utf8).write(to: same)
            try Data("same".utf8).write(to: stage.appendingPathComponent("same"))
            try Data("OLD".utf8).write(to: changed)
            try Data("NEW".utf8).write(to: stage.appendingPathComponent("changed"))
            let oldDate = Date(timeIntervalSince1970: 1_600_000_000)
            try fileManager.setAttributes([.modificationDate: oldDate], ofItemAtPath: same.path)
            let identity = try inode(same)
            let calls = WriteLog()
            let result = await engine.applyMappedFiles(
                [("same", "same"), ("changed", "changed")], from: stage, to: live,
                mergePolicy: policy, skipUnchanged: policy == .mergeOverwrite,
                beforeWriteItem: { url, existed, directory in
                    calls.record(url)
                    XCTAssertTrue(existed)
                    XCTAssertFalse(directory)
                    XCTAssertEqual(try Data(contentsOf: url), Data("OLD".utf8))
                }, conflictResolver: { _, _, _ in .replace })
            XCTAssertTrue(result.failed.isEmpty)
            XCTAssertEqual(result.skippedUnchanged.map(\.lastPathComponent), ["same"])
            XCTAssertEqual(result.succeeded.map(\.lastPathComponent), ["changed"])
            XCTAssertEqual(calls.recorded, ["changed"])
            XCTAssertEqual(try inode(same), identity)
            XCTAssertEqual(try fileManager.attributesOfItem(atPath: same.path)[.modificationDate] as? Date, oldDate)
            XCTAssertEqual(try Data(contentsOf: same), Data("same".utf8))
            XCTAssertEqual(try Data(contentsOf: changed), Data("NEW".utf8))
        }
    }

    func testMappedMovePreservesStagedInodeAndRecordsBeforeParentCreation() async throws {
        let (stage, live) = try transferRoots()
        let source = stage.appendingPathComponent("asset")
        let target = live.appendingPathComponent("new/asset")
        let payload = Data([0, 255, 42])
        try payload.write(to: source)
        let identity = try inode(source)
        let calls = WriteLog()
        let result = await engine.applyMappedFiles(
            [("asset", "new/asset")], from: stage, to: live, moveStagedSources: true,
            beforeWriteItem: { url, existed, directory in
                calls.record(url)
                XCTAssertFalse(existed)
                XCTAssertFalse(directory)
                XCTAssertFalse(FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path))
            }, conflictResolver: { _, _, _ in .cancel })
        XCTAssertEqual(calls.recorded, ["asset"])
        XCTAssertTrue(result.failed.isEmpty)
        XCTAssertFalse(fileManager.fileExists(atPath: source.path))
        XCTAssertEqual(try inode(target), identity)
        XCTAssertEqual(try Data(contentsOf: target), payload)
    }

    func testThrowingBackupStopsMappedBatchBeforeAnyWrite() async throws {
        let (stage, live) = try transferRoots()
        let names = ["first", "second", "third"]
        for name in names {
            try Data("new".utf8).write(to: stage.appendingPathComponent(name))
            try Data("stock".utf8).write(to: live.appendingPathComponent(name))
        }
        let calls = WriteLog()
        let result = await engine.applyMappedFiles(
            names.map { (source: $0, destination: $0) }, from: stage, to: live,
            maxConcurrency: 4, abortOnBackupFailure: true,
            beforeWriteItem: { url, _, _ in
                calls.record(url)
                throw OverwriteBackupError.snapshotFailed(relativePath: url.lastPathComponent, reason: "fixture")
            }, conflictResolver: { _, _, _ in .replaceAll })
        XCTAssertEqual(calls.recorded, ["first"])
        XCTAssertEqual(result.failed.map { $0.url.lastPathComponent }, ["first"])
        XCTAssertTrue(result.isCancelled)
        XCTAssertTrue(result.succeeded.isEmpty)
        for name in names {
            XCTAssertEqual(try Data(contentsOf: live.appendingPathComponent(name)), Data("stock".utf8))
        }
    }

    func testSkipExistingAndCleanReplaceSnapshotFolderBeforeDisplacement() async throws {
        let (stage, live) = try transferRoots()
        let old = live.appendingPathComponent("old")
        let shared = live.appendingPathComponent("shared")
        try Data("stock".utf8).write(to: old)
        try Data("old".utf8).write(to: shared)
        try Data("new".utf8).write(to: stage.appendingPathComponent("shared"))
        let skipped = await engine.copyAndMerge(from: stage, to: live, mergePolicy: .skipExisting,
            beforeWriteItem: { _, _, _ in XCTFail("Skipped files must not be backed up") },
            conflictResolver: { _, _, _ in .cancel })
        XCTAssertTrue(skipped.failed.isEmpty)
        XCTAssertEqual(skipped.skipped.map(\.lastPathComponent), ["shared"])
        XCTAssertEqual(try Data(contentsOf: shared), Data("old".utf8))
        let calls = WriteLog()
        let replaced = await engine.copyAndMerge(from: stage, to: live, mergePolicy: .cleanReplace,
            beforeWriteItem: { url, existed, directory in
                calls.record(url)
                XCTAssertTrue(existed && directory)
                XCTAssertEqual(try Data(contentsOf: old), Data("stock".utf8))
                XCTAssertEqual(try Data(contentsOf: shared), Data("old".utf8))
            }, conflictResolver: { _, _, _ in .cancel })
        XCTAssertTrue(replaced.failed.isEmpty)
        XCTAssertEqual(calls.recorded, ["live"])
        XCTAssertFalse(fileManager.fileExists(atPath: old.path))
        XCTAssertEqual(try Data(contentsOf: shared), Data("new".utf8))
    }

    func testFileOverwritingFolderRecordsIntactDirectoryBeforeDisplacement() async throws {
        let (stage, live) = try transferRoots()
        let folder = live.appendingPathComponent("item", isDirectory: true)
        let child = folder.appendingPathComponent("stock")
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: child)
        try Data("new".utf8).write(to: stage.appendingPathComponent("item"))
        let calls = WriteLog()
        let result = await engine.applyMappedFiles([("item", "item")], from: stage, to: live,
            beforeWriteItem: { url, existed, directory in
                calls.record(url)
                XCTAssertTrue(existed && directory)
                XCTAssertEqual(try Data(contentsOf: child), Data("old".utf8))
            }, conflictResolver: { _, _, kind in
                XCTAssertEqual(kind, .fileOverwritingFolder)
                return .replace
            })
        XCTAssertEqual(calls.recorded, ["item"])
        XCTAssertTrue(result.failed.isEmpty)
        XCTAssertEqual(try Data(contentsOf: live.appendingPathComponent("item")), Data("new".utf8))
    }

    func testMappedPreflightCountsOnlyChangedOriginalBytes() async throws {
        let (stage, live) = try transferRoots()
        try Data("abc".utf8).write(to: stage.appendingPathComponent("same"))
        try Data("abc".utf8).write(to: live.appendingPathComponent("same"))
        try Data("12345".utf8).write(to: stage.appendingPathComponent("changed"))
        try Data("original".utf8).write(to: live.appendingPathComponent("changed"))
        try Data("xy".utf8).write(to: stage.appendingPathComponent("added"))
        let summary = await engine.preflightMappedFiles(
            [("same", "same"), ("changed", "changed"), ("added", "nested/added")],
            from: stage, to: live, detectUnchanged: true)
        XCTAssertEqual(summary.totalFiles, 3)
        XCTAssertEqual(summary.newFiles, 1)
        XCTAssertEqual(summary.overwriteFiles, 1)
        XCTAssertEqual(summary.unchangedFiles, 1)
        XCTAssertEqual(summary.totalSourceBytes, 10)
        XCTAssertEqual(summary.estimatedBackupBytes, 8)
        XCTAssertFalse(fileManager.fileExists(atPath: live.appendingPathComponent("nested").path))
    }

    func testFourWorkerReplaceAllInstallsEveryMappedPayloadExactlyOnce() async throws {
        let (stage, live) = try transferRoots()
        let names = (0..<20).map { "asset-\($0)" }
        for (index, name) in names.enumerated() {
            try Data(repeating: UInt8(index), count: 4097 + index).write(to: stage.appendingPathComponent(name))
            try Data("old".utf8).write(to: live.appendingPathComponent(name))
        }
        let calls = WriteLog()
        let prompts = WriteLog()
        let result = await engine.applyMappedFiles(
            names.map { (source: $0, destination: $0) }, from: stage, to: live, maxConcurrency: 4,
            beforeWriteItem: { url, _, _ in calls.record(url) },
            conflictResolver: { _, url, _ in prompts.record(url); return .replaceAll })
        XCTAssertEqual(prompts.recorded.count, 1)
        XCTAssertEqual(calls.recorded, names.sorted())
        XCTAssertFalse(result.isCancelled)
        XCTAssertTrue(result.failed.isEmpty)
        XCTAssertEqual(result.succeeded.map(\.lastPathComponent).sorted(), names.sorted())
        for (index, name) in names.enumerated() {
            XCTAssertEqual(try Data(contentsOf: live.appendingPathComponent(name)),
                           Data(repeating: UInt8(index), count: 4097 + index))
        }
    }

    func testNativeCRC32KnownVectorAndMultiChunkZIPRoundTrip() throws {
        let (stage, live) = try transferRoots()
        let vector = stage.appendingPathComponent("vector.bin")
        let large = stage.appendingPathComponent("large.bin")
        let zip = tempDirectory.appendingPathComponent("crc.zip")
        let reference = Data("123456789".utf8)
        var payload = Data(repeating: 0xA5, count: 1_048_576)
        payload.append(reference)
        try reference.write(to: vector)
        try payload.write(to: large)
        _ = try ZIPArchiveWriter.write(items: [vector, large], to: zip)
        let archive = try Data(contentsOf: zip)
        // CRC-32/ISO-HDLC check value 0xCBF43926, little-endian in the first local header.
        XCTAssertEqual(Array(archive.dropFirst(14).prefix(4)), [0x26, 0x39, 0xF4, 0xCB])
        XCTAssertEqual(try ZIPArchiveExtractor.extractFlatContents(archiveURL: zip, into: live), 2)
        XCTAssertEqual(try Data(contentsOf: live.appendingPathComponent("vector.bin")), reference)
        XCTAssertEqual(try Data(contentsOf: live.appendingPathComponent("large.bin")), payload)
    }
}

import CryptoKit
import XCTest
@testable import Totorox

final class TotoFlowTests: XCTestCase {

    private var repoTestVectorsDir: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("toto_v1/testvectors", isDirectory: true)
    }

    private func testVectorURL(_ filename: String) throws -> URL {
        let bundle = Bundle(for: Self.self)
        let name = (filename as NSString).deletingPathExtension
        let ext = (filename as NSString).pathExtension
        if let url = bundle.url(forResource: name, withExtension: ext, subdirectory: "testvectors") ??
            bundle.url(forResource: name, withExtension: ext) {
            return url
        }
        let candidate = repoTestVectorsDir.appendingPathComponent(filename)
        if FileManager.default.fileExists(atPath: candidate.path) {
            return candidate
        }
        XCTFail("Missing test vector resource: \(filename)")
        throw TotoError(.badManifest, "missing testvectors: \(filename)")
    }

    func testAllErrorCodesHaveLocalizedStringsInAllLanguages() {
        for language in AppLanguage.allCases {
            for code in TotoErrorCode.allCases {
                let key = TotoLocalizedErrors.localizationKey(for: code)
                let localized = TotoLocalizedErrors.localizedMessage(
                    for: TotoError(code, "fallback"),
                    language: language
                )
                XCTAssertFalse(localized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty message for \(code.rawValue) in \(language.rawValue)")
                XCTAssertNotEqual(localized, key, "Missing localization key \(key) in \(language.rawValue)")
            }
        }
    }

    private static func dataFromHex(_ hex: String) -> Data {
        var bytes = Data()
        var idx = hex.startIndex
        while idx < hex.endIndex {
            let next = hex.index(idx, offsetBy: 2)
            let byte = UInt8(hex[idx..<next], radix: 16)!
            bytes.append(byte)
            idx = next
        }
        return bytes
    }

    private static let vectorEdPub = TotoFlowTests.dataFromHex(
        "cd14b37f956e953194ff7fb73b3d81dcc561d61a7538094b7c3e1a643ee5f3aa"
    )

    func testPreviewInspectReadsPlainFullAndEncryptedMetadataWithoutFullExtract() throws {
        let plainURL = try testVectorURL("v1_plain.toto")
        let plainSummary = try TotoPreviewModel.inspect(url: plainURL)
        XCTAssertTrue(plainSummary.isPlainV1Supported)
        XCTAssertFalse(plainSummary.headerEncrypted)
        XCTAssertFalse(plainSummary.usesZstd)
        XCTAssertFalse(plainSummary.trusted)
        XCTAssertGreaterThan(plainSummary.fileCount, 0)

        let fullURL = try testVectorURL("v1_full.toto")
        XCTAssertThrowsError(try TotoPreviewModel.inspect(url: fullURL)) { error in
            XCTAssertEqual((error as? TotoError)?.errorCode, .badSignature)
        }
        let fullSummary = try TotoPreviewModel.inspect(url: fullURL, trustedPublicKeys: [Self.vectorEdPub])
        XCTAssertTrue(fullSummary.headerEncrypted)
        XCTAssertFalse(fullSummary.isPlainV1Supported)
        XCTAssertTrue(fullSummary.trusted)
        XCTAssertTrue(fullSummary.signedFlag)
        XCTAssertGreaterThan(fullSummary.fileCount, 0)
        XCTAssertGreaterThan(fullSummary.deleteCount, 0)
        XCTAssertGreaterThan(fullSummary.mkdirCount, 0)

        let encURL = try testVectorURL("v1_encrypted.toto")
        let encSummary = try TotoPreviewModel.inspect(url: encURL)
        XCTAssertTrue(encSummary.headerEncrypted)
        XCTAssertFalse(encSummary.isPlainV1Supported)
        XCTAssertNotNil(encSummary.unsupportedMessage(language: .english))
        XCTAssertNotNil(encSummary.unsupportedMessage(language: .vietnamese))
    }

    func testPolicyEvaluationRefusesEncryptedZstdAndEvaluatesRiskyOperations() throws {
        let baseSummary = TotoPackageSummary(
            packageName: "TestMod",
            author: "Tester",
            createdAt: "2026-12-06T00:00:00Z",
            bundleIDs: ["com.garena.game.kgvn"],
            fileCount: 1,
            mkdirCount: 0,
            deleteCount: 0,
            totalRawSize: 128,
            trusted: false,
            signedFlag: false,
            usesZstd: false,
            headerEncrypted: false,
            rootAnchor: .documents,
            installMode: .mergeOverwrite,
            replaceDirs: []
        )

        // Unsupported encrypted v1
        let encryptedSummary = TotoPackageSummary(
            packageName: baseSummary.packageName,
            author: baseSummary.author,
            createdAt: baseSummary.createdAt,
            bundleIDs: baseSummary.bundleIDs,
            fileCount: 1,
            mkdirCount: 0,
            deleteCount: 0,
            totalRawSize: 128,
            trusted: true,
            signedFlag: true,
            usesZstd: false,
            headerEncrypted: true,
            rootAnchor: .documents,
            installMode: .mergeOverwrite,
            replaceDirs: []
        )
        if case .unsupportedVersionFeature = TotoPreviewModel.evaluatePolicy(summary: encryptedSummary, targetBundleID: "com.garena.game.kgvn") {
        } else {
            XCTFail("Expected encrypted package to be refused cleanly")
        }

        // Unsupported zstd v1
        let zstdSummary = TotoPackageSummary(
            packageName: baseSummary.packageName,
            author: baseSummary.author,
            createdAt: baseSummary.createdAt,
            bundleIDs: baseSummary.bundleIDs,
            fileCount: 1,
            mkdirCount: 0,
            deleteCount: 0,
            totalRawSize: 128,
            trusted: true,
            signedFlag: true,
            usesZstd: true,
            headerEncrypted: false,
            rootAnchor: .documents,
            installMode: .mergeOverwrite,
            replaceDirs: []
        )
        if case .unsupportedVersionFeature = TotoPreviewModel.evaluatePolicy(summary: zstdSummary, targetBundleID: "com.garena.game.kgvn") {
        } else {
            XCTFail("Expected zstd package to be refused cleanly")
        }

        // Untrusted + whitelisted AOV + safe operations -> ready
        if case .ready = TotoPreviewModel.evaluatePolicy(summary: baseSummary, targetBundleID: "com.garena.game.kgvn") {
        } else {
            XCTFail("Expected unsigned whitelisted package with safe options to be ready")
        }

        // Untrusted + non-whitelisted app -> denied
        let customSummary = TotoPackageSummary(
            packageName: "Other",
            author: "Tester",
            createdAt: "2026-12-06T00:00:00Z",
            bundleIDs: ["com.example.other"],
            fileCount: 1,
            mkdirCount: 0,
            deleteCount: 0,
            totalRawSize: 128,
            trusted: false,
            signedFlag: false,
            usesZstd: false,
            headerEncrypted: false,
            rootAnchor: .documents,
            installMode: .mergeOverwrite,
            replaceDirs: []
        )
        if case .denied = TotoPreviewModel.evaluatePolicy(summary: customSummary, targetBundleID: "com.example.other") {
        } else {
            XCTFail("Expected unsigned package targeting non-whitelisted app to be denied")
        }

        // Signed + ContainerRoot + delete ops -> requiresConfirmation with localized reasons
        let riskySigned = TotoPackageSummary(
            packageName: "RiskySigned",
            author: "Official",
            createdAt: "2026-12-06T00:00:00Z",
            bundleIDs: ["*"],
            fileCount: 1,
            mkdirCount: 0,
            deleteCount: 2,
            totalRawSize: 128,
            trusted: true,
            signedFlag: true,
            usesZstd: false,
            headerEncrypted: false,
            rootAnchor: .containerRoot,
            installMode: .replaceDir,
            replaceDirs: ["Resources"]
        )
        switch TotoPreviewModel.evaluatePolicy(summary: riskySigned, targetBundleID: "com.garena.game.kgvn", language: .vietnamese) {
        case .requiresConfirmation(let reasons):
            XCTAssertEqual(reasons.count, 4)
        default:
            XCTFail("Expected signed risky package to require user confirmation")
        }
    }

    func testWorkDirUsesApplicationSupportAndExcludesFromBackup() throws {
        let workDir = try TotoInstallWorkDir.resolveURL()
        XCTAssertTrue(workDir.path.contains("Application Support"))
        XCTAssertFalse(workDir.path.contains("/Caches"))
        XCTAssertFalse(workDir.path.contains("/tmp"))
        let values = try workDir.resourceValues(forKeys: [.isExcludedFromBackupKey, .isDirectoryKey])
        XCTAssertEqual(values.isDirectory, true)
        XCTAssertEqual(values.isExcludedFromBackup, true)
    }

    func testShouldDeleteImportedCopyRules() {
        XCTAssertTrue(AppNavigationCoordinator.shouldDeleteImportedCopy(pathExtension: "toto", didCopy: true))
        XCTAssertTrue(AppNavigationCoordinator.shouldDeleteImportedCopy(pathExtension: "TOTO", didCopy: true))
        XCTAssertFalse(AppNavigationCoordinator.shouldDeleteImportedCopy(pathExtension: "toto", didCopy: false))
        XCTAssertFalse(AppNavigationCoordinator.shouldDeleteImportedCopy(pathExtension: "3105", didCopy: true))
        XCTAssertFalse(AppNavigationCoordinator.shouldDeleteImportedCopy(pathExtension: "zip", didCopy: true))
        XCTAssertFalse(AppNavigationCoordinator.shouldDeleteImportedCopy(pathExtension: "txt", didCopy: true))
    }

    func testVersionMismatchWarningLogic() {
        let aovPkg = TotoPackageSummary(
            packageName: "AOVMod",
            author: "Studio",
            createdAt: "2026-12-06T00:00:00Z",
            bundleIDs: ["com.garena.game.kgvn"],
            fileCount: 1,
            mkdirCount: 0,
            deleteCount: 0,
            totalRawSize: 64,
            trusted: true,
            signedFlag: true,
            usesZstd: false,
            headerEncrypted: false,
            rootAnchor: .documents,
            installMode: .mergeOverwrite,
            replaceDirs: [],
            appKind: "aov",
            minAppVersion: "1.64.1.14"
        )
        let warn = TotoPreviewModel.versionMismatchWarning(summary: aovPkg, installedAovVersion: "1.64.2.1", language: .vietnamese)
        XCTAssertNotNil(warn)
        XCTAssertTrue(warn?.contains("1.64.1.14") == true)
        XCTAssertTrue(warn?.contains("1.64.2.1") == true)

        XCTAssertNil(TotoPreviewModel.versionMismatchWarning(summary: aovPkg, installedAovVersion: "1.64.1.14", language: .vietnamese))
        XCTAssertNil(TotoPreviewModel.versionMismatchWarning(summary: aovPkg, installedAovVersion: nil, language: .vietnamese))
        XCTAssertNil(TotoPreviewModel.versionMismatchWarning(summary: aovPkg, installedAovVersion: "", language: .vietnamese))

        let otherPkg = TotoPackageSummary(
            packageName: "Other",
            author: "Studio",
            createdAt: "2026-12-06T00:00:00Z",
            bundleIDs: ["com.tencent.ig"],
            fileCount: 1,
            mkdirCount: 0,
            deleteCount: 0,
            totalRawSize: 64,
            trusted: true,
            signedFlag: true,
            usesZstd: false,
            headerEncrypted: false,
            rootAnchor: .documents,
            installMode: .mergeOverwrite,
            replaceDirs: [],
            appKind: "pubg",
            minAppVersion: "3.5.0"
        )
        XCTAssertNil(TotoPreviewModel.versionMismatchWarning(summary: otherPkg, installedAovVersion: "1.64.2.1", language: .english))
    }

    func testEncryptedTestVectorRefusalWithReaderPolicyEvaluation() throws {
        let encURL = try testVectorURL("v1_encrypted.toto")
        let reader = try TotoReader.open(url: encURL)
        defer { reader.close() }
        switch TotoPreviewModel.evaluatePolicy(reader: reader, targetBundleID: "com.garena.game.kgvn") {
        case .unsupportedVersionFeature(let message):
            XCTAssertFalse(message.isEmpty)
        default:
            XCTFail("Expected v1_encrypted.toto to be refused cleanly without key")
        }
    }

    func testFormattedCreatedDateStripsTimeAndFormatsAsDateOnly() {
        let vnTZ = TimeZone(secondsFromGMT: 7 * 3600)!
        let formatted = TotoPreviewModel.formattedCreatedDate(
            "2026-12-06T18:34:57Z",
            locale: Locale(identifier: "vi_VN"),
            timeZone: vnTZ
        )
        XCTAssertEqual(formatted, "07/12/2026")
        XCTAssertFalse(formatted.contains("T"))
        XCTAssertFalse(formatted.contains("Z"))

        let fractional = TotoPreviewModel.formattedCreatedDate(
            "2026-12-06T01:02:03.456Z",
            locale: Locale(identifier: "en_US"),
            timeZone: TimeZone(secondsFromGMT: 0)!
        )
        XCTAssertEqual(fractional, "06/12/2026")
        XCTAssertEqual(TotoPreviewModel.formattedCreatedDate("   "), "")
    }

    func testModStoreCacheValidatesTotoCryptographicallyAndRejectsFakeOrUntrusted() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ModStoreCacheTotoTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let cache = ModStoreCache(rootDirectory: tmpDir.appendingPathComponent("cache", isDirectory: true))
        let item = ModCatalogItem(
            id: 99,
            name: "Airi TOTO",
            heroName: "Airi",
            skinName: "Thứ nguyên",
            heroID: 130,
            resourceVersion: "1.64.1",
            version: nil,
            category: "skin",
            skinIconURL: nil,
            heroIconURL: nil,
            fileName: "Airi.toto",
            fileSize: 0,
            sha256: "",
            downloadCount: 0,
            createdAt: 0
        )

        // 1. Fake file starting with 8-byte TOTO1\0\0\0 magic must be rejected.
        let fakeURL = tmpDir.appendingPathComponent("fake.toto")
        try (Data("TOTO1\0\0\0".utf8) + Data("corrupted_garbage".utf8)).write(to: fakeURL)
        XCTAssertThrowsError(try cache.validateDownloadedFile(at: fakeURL, for: item, trustedPublicKeys: [Self.vectorEdPub])) { err in
            XCTAssertEqual(err as? ModStoreCacheError, .invalidTotoArchive)
        }

        // 2. Unsigned v1_plain.toto must be rejected (reader.trusted == false).
        let plainURL = try testVectorURL("v1_plain.toto")
        XCTAssertThrowsError(try cache.validateDownloadedFile(at: plainURL, for: item, trustedPublicKeys: [Self.vectorEdPub])) { err in
            XCTAssertEqual(err as? ModStoreCacheError, .invalidTotoArchive)
        }

        // 3. Encrypted v1_full.toto must be rejected even when signed (unsupported in v1).
        let fullURL = try testVectorURL("v1_full.toto")
        XCTAssertThrowsError(try cache.validateDownloadedFile(at: fullURL, for: item, trustedPublicKeys: [Self.vectorEdPub])) { err in
            XCTAssertEqual(err as? ModStoreCacheError, .invalidTotoArchive)
        }

        // 4. Signed plain v1 .toto matches trustedPublicKeys and fails when untrusted.
        let signingKey = Curve25519.Signing.PrivateKey()
        let pubKeyData = signingKey.publicKey.rawRepresentation
        let payload = Data("hello-toto-cache".utf8)
        let payloadHex = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let manifestData = Data(
            """
            {"format":"toto","meta":{"author":"Totorox","created_at":"2026-12-07T00:00:00Z","name":"ValidToto"},"security":{"cipher":"none"},"target":{"backup_before_write":true,"bundle_ids":["com.garena.game.kgvn"],"install_mode":"merge_overwrite","root_anchor":"Documents"},"version":1}
            """.utf8
        )
        let tocData = Data(
            """
            {"entries":[{"compression":"none","offset":0,"op":"put","path":"Resources/1.64.1/test.txt","raw_size":\(payload.count),"sha256":"\(payloadHex)","stored_size":\(payload.count)}]}
            """.utf8
        )
        func le16(_ v: UInt16) -> Data { var x = v.littleEndian; return Data(bytes: &x, count: 2) }
        func le32(_ v: UInt32) -> Data { var x = v.littleEndian; return Data(bytes: &x, count: 4) }
        func le64(_ v: UInt64) -> Data { var x = v.littleEndian; return Data(bytes: &x, count: 8) }

        var headerBody = Data()
        headerBody.append(TotoConstants.magic)
        headerBody.append(le16(1))
        headerBody.append(le16(1))
        headerBody.append(le16(TotoConstants.flagSigned))
        headerBody.append(le16(0))
        headerBody.append(Data(repeating: 0x33, count: 16))
        headerBody.append(le32(TotoConstants.minChunkSize))
        headerBody.append(Data(repeating: 0, count: 4))
        headerBody.append(le64(1))
        headerBody.append(le32(UInt32(manifestData.count)))
        headerBody.append(le32(UInt32(tocData.count)))
        headerBody.append(le64(UInt64(payload.count)))
        let header = headerBody + le64(TotoPrimitives.crc64WE(headerBody))
        let signedBytes = header + manifestData + tocData
        let signature = try signingKey.signature(for: signedBytes)

        let signedURL = tmpDir.appendingPathComponent("valid_signed_plain.toto")
        try (signedBytes + signature + payload).write(to: signedURL)

        XCTAssertThrowsError(try cache.validateDownloadedFile(at: signedURL, for: item, trustedPublicKeys: [])) { err in
            XCTAssertEqual(err as? ModStoreCacheError, .invalidTotoArchive)
        }
        XCTAssertNoThrow(try cache.validateDownloadedFile(at: signedURL, for: item, trustedPublicKeys: [pubKeyData]))
    }

    func testTotoPackageWriterRoundTripAndPolicyCompliance() throws {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("TotoWriterTest_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpDir) }

        let largePayload = Data(repeating: 0x5A, count: 3 * 1024 * 1024 + 137) // spans > 1 default 2 MiB chunk
        let diskSourceURL = tmpDir.appendingPathComponent("source_blob.bin")
        try largePayload.write(to: diskSourceURL)

        let textPayload = Data("1.64.1.14|1810130\n".utf8)
        let unicodeRel = "Resources/1.64.1/Tiếng Việt/data.bin"
        let outTotoURL = tmpDir.appendingPathComponent("export_check.toto")

        let writer = try TotoPackageWriter(
            destinationURL: outTotoURL,
            options: TotoPackageWriter.Options(
                name: "Writer Test Pack",
                author: "Totorox Tester",
                bundleIDs: ["com.garena.game.kgvn"],
                rootAnchor: .documents,
                installMode: .mergeOverwrite,
                backupBeforeWrite: true,
                minAppVersion: "1.64.1",
                appKind: "aov"
            )
        )
        defer { writer.cancel() }

        try writer.add(path: "Resources/1.64.1/version.txt", data: textPayload)
        try writer.add(path: "Resources/1.64.1/empty.flag", data: Data())
        try writer.addFile(path: unicodeRel, from: diskSourceURL)
        let writtenBytes = try writer.finish()
        XCTAssertGreaterThan(writtenBytes, Int64(largePayload.count))

        let reader = try TotoReader.open(url: outTotoURL)
        defer { reader.close() }
        XCTAssertFalse(reader.trusted)
        XCTAssertFalse(reader.header.isEncrypted)
        XCTAssertEqual(reader.manifest.meta.name, "Writer Test Pack")
        XCTAssertEqual(reader.manifest.meta.author, "Totorox Tester")
        XCTAssertEqual(reader.manifest.target.rootAnchor, .documents)
        XCTAssertEqual(reader.manifest.target.installMode, .mergeOverwrite)
        XCTAssertEqual(reader.manifest.target.minAppVersion, "1.64.1")
        XCTAssertEqual(reader.entries.count, 3)

        let decision = try TotoPolicy.check(
            reader: reader,
            targetBundleID: "com.garena.game.kgvn",
            allowedBundleIDs: TotoAppWhitelist.defaultAllowedBundleIDs
        )
        XCTAssertTrue(decision.needsConfirmation.isEmpty)

        let extractDir = tmpDir.appendingPathComponent("extracted", isDirectory: true)
        let extractResult = try reader.extract(to: extractDir)
        XCTAssertEqual(extractResult.files.count, 3)
        XCTAssertEqual(
            try Data(contentsOf: extractDir.appendingPathComponent("Resources/1.64.1/version.txt")),
            textPayload
        )
        XCTAssertEqual(
            try Data(contentsOf: extractDir.appendingPathComponent("Resources/1.64.1/empty.flag")),
            Data()
        )
        XCTAssertEqual(
            try Data(contentsOf: extractDir.appendingPathComponent(unicodeRel)),
            largePayload
        )
    }

    func testPatchZipConverterZipTotoRoundTripAndAovMaterialization() async throws {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("ZipTotoRoundTrip_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpDir) }

        let versionBytes = Data("1.64.1.14|1810130\n".utf8)
        let bundleBytes = Data("UnityFS_fake_stream_payload_".utf8) + Data(repeating: 0x3C, count: 64 * 1024)
        let pkgBytes = try PatchZipConverter.shared.buildZipArchive(
            entries: [("PassiveResource/junglemark.xml", Data("<Project/>".utf8))],
            compress: false
        )

        let srcZipURL = tmpDir.appendingPathComponent("Wrapped_AOV_Mod.zip")
        let srcZipData = try PatchZipConverter.shared.buildZipArchive(
            entries: [
                ("ModWrapper/Resources/1.64.1/Ages/Prefab_Characters/Prefab_Hero/CommonActions.pkg.bytes", pkgBytes),
                ("ModWrapper/Resources/1.64.1/AssetBundle/custom_test.assetbundle", bundleBytes),
                ("ModWrapper/Resources/1.64.1/version.txt", versionBytes),
            ],
            compress: true
        )
        try srcZipData.write(to: srcZipURL)

        let testKey = Data(repeating: 0x4A, count: 32)
        let testPkgUUID = UUID()
        let mockEnc = TotoPackageWriter.EncryptionContext(
            packageUUID: testPkgUUID,
            contentKey: testKey,
            keyMode: "toto-hybrid-a-v1",
            requiresPassword: true,
            kdfSaltB64: Data(repeating: 0x11, count: 16).base64EncodedString(),
            kdfIterations: 100_000,
            serverWrappedKeyB64: Data(repeating: 0x22, count: 48).base64EncodedString(),
            keyFingerprint: SHA256.hash(data: testKey).map { String(format: "%02x", $0) }.joined()
        )

        let totoURL = tmpDir.appendingPathComponent("Converted_Mod.toto")
        try await PatchZipConverter.shared.convertZipToToto(
            zipURL: srcZipURL,
            destinationTotoURL: totoURL,
            customName: "Nakroth Export Test",
            encryptionContext: mockEnc
        )

        let probeReader = try TotoReader.open(url: totoURL)
        XCTAssertTrue(probeReader.header.isEncrypted)
        XCTAssertEqual(probeReader.manifest.meta.name, "Nakroth Export Test")
        XCTAssertEqual(probeReader.manifest.meta.author, "Totorox")
        XCTAssertEqual(probeReader.manifest.target.minAppVersion, "1.64.1")
        XCTAssertEqual(probeReader.manifest.meta.appKind, "aov")
        XCTAssertEqual(probeReader.manifest.target.bundleIDs, ["com.garena.game.kgvn"])
        XCTAssertTrue(probeReader.manifest.security.isHybridServerWrapped)
        XCTAssertTrue(probeReader.manifest.security.requiresPassword)
        let summary = TotoPreviewModel.summary(from: probeReader)
        XCTAssertTrue(summary.isSupportedForInstall)
        XCTAssertTrue(summary.requiresPassword)
        XCTAssertNil(summary.unsupportedMessage())
        XCTAssertThrowsError(try probeReader.extract(to: tmpDir.appendingPathComponent("fail_no_key"))) { err in
            XCTAssertEqual((err as? TotoError)?.errorCode, .keyRequired)
        }
        probeReader.close()

        let unlockedReader = try TotoReader.open(url: totoURL, key: testKey)
        let extractDir = tmpDir.appendingPathComponent("unlocked_extract")
        let extracted = try unlockedReader.extract(to: extractDir)
        unlockedReader.close()
        XCTAssertEqual(extracted.files.count, 3)
        XCTAssertEqual(try Data(contentsOf: extractDir.appendingPathComponent("Resources/1.64.1/version.txt")), versionBytes)
        XCTAssertEqual(try Data(contentsOf: extractDir.appendingPathComponent("Resources/1.64.1/AssetBundle/custom_test.assetbundle")), bundleBytes)

        let wrongKey = Data(repeating: 0x99, count: 32)
        let wrongReader = try TotoReader.open(url: totoURL, key: wrongKey)
        XCTAssertThrowsError(try wrongReader.extract(to: tmpDir.appendingPathComponent("fail_wrong_key"))) { err in
            XCTAssertEqual((err as? TotoError)?.errorCode, .authFailed)
        }
        wrongReader.close()

        let materializedZipURL = try AovModMergerEngine.materializeTotoAsStoredZip(at: totoURL, into: tmpDir, key: testKey)
        let matHeaders = try PatchZipConverter.shared.readZipArchiveHeaders(from: materializedZipURL)
        XCTAssertEqual(matHeaders.count, 3)
        XCTAssertTrue(matHeaders.values.allSatisfy { $0.compressionMethod == 0 })
    }

    func testSameFormatMergeRejectionAndMembershipTierDecoding() async throws {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("SameFormatMergeTest_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpDir) }

        let zipURL = tmpDir.appendingPathComponent("modA.zip")
        try PatchZipConverter.shared.buildZipArchive(
            entries: [("Resources/1.64.1/version.txt", Data("1.64.1.14|1810130\n".utf8))],
            compress: true
        ).write(to: zipURL)

        let totoURL = tmpDir.appendingPathComponent("modB.toto")
        let tw = try TotoPackageWriter(
            destinationURL: totoURL,
            options: TotoPackageWriter.Options(name: "ModB", author: "Totorox", bundleIDs: ["com.garena.game.kgvn"])
        )
        try tw.add(path: "Resources/1.64.1/version.txt", data: Data("1.64.1.14|1810130\n".utf8))
        _ = try tw.finish()

        do {
            _ = try await AovModMergerEngine.shared.mergeModArchives(
                inputURLs: [zipURL, totoURL],
                outputFormat: .zip
            ) { _, _ in }
            XCTFail("Expected mixed format merge to fail")
        } catch {
            // Expected mixed format rejection
        }

        do {
            _ = try await AovModMergerEngine.shared.mergeModArchives(
                inputURLs: [zipURL, zipURL],
                outputFormat: .toto
            ) { _, _ in }
            XCTFail("Expected format mismatch to fail")
        } catch {
            // Expected zip -> toto mismatch rejection
        }

        let profileJSON = Data(
            """
            {
              "id": 7,
              "username": "vip_tester",
              "expires_at": null,
              "max_uses": 10,
              "used_count": 0,
              "remaining_uses": 10,
              "has_active_plan": true,
              "membership_tier": {
                "tier_id": 1,
                "tier_name": "Thành viên 20K",
                "badge_color": "#64748B",
                "total_topup_vnd": 20000,
                "min_topup_vnd": 20000,
                "mod_price_vnd": 700,
                "allow_3s_skins": false,
                "min_3s_topup_vnd": 30000,
                "next_tier": {
                  "id": 2,
                  "name": "VIP 3S 30K",
                  "min_topup_vnd": 30000,
                  "mod_price_vnd": 500,
                  "allow_3s_skins": true,
                  "remaining_topup_vnd": 10000
                }
              }
            }
            """.utf8
        )
        let profile = try JSONDecoder().decode(UserProfile.self, from: profileJSON)
        XCTAssertEqual(profile.membershipTier?.tierName, "Thành viên 20K")
        XCTAssertEqual(profile.membershipTier?.modPriceVnd, 700)
        XCTAssertEqual(profile.membershipTier?.allow3sSkins, false)
        XCTAssertEqual(profile.membershipTier?.nextTier?.remainingTopupVnd, 10000)

        let lockedModJSON = Data(
            """
            {
              "id": 42,
              "name": "Nakroth 3S",
              "hero_name": "Nakroth",
              "skin_name": "Thứ Nguyên",
              "hero_id": 150,
              "resource_version": "1.64.1",
              "version": "1.64.1.14",
              "category": "skin",
              "frame_effect": "3s",
              "price_vnd": 700,
              "base_price_vnd": 500,
              "requires_3s_tier": true,
              "is_locked_by_tier": true,
              "required_topup_vnd": 30000,
              "is_purchased": false,
              "skin_icon_url": null,
              "hero_icon_url": null,
              "file_name": "nak.zip",
              "file_size": 1024,
              "sha256": "abc",
              "download_count": 1,
              "created_at": 1700000000
            }
            """.utf8
        )
        let item = try JSONDecoder().decode(ModCatalogItem.self, from: lockedModJSON)
        XCTAssertTrue(item.isTierLocked)
        XCTAssertEqual(item.resolvedPriceVnd, 700)
        XCTAssertEqual(item.requiredTopupVnd, 30000)
    }

    func testTelegramRecoveryModelsAndResetEvictionNoticeDecoding() throws {
        let userJSON = Data(
            """
            {
              "id": 9,
              "username": "tg_alice",
              "expires_at": null,
              "max_uses": 0,
              "used_count": 0,
              "remaining_uses": 0,
              "has_active_plan": false,
              "daily_used": 0,
              "daily_cap": 300,
              "hwid": null,
              "udid": null,
              "is_udid_verified": false,
              "is_banned": false,
              "telegram_linked": true,
              "telegram_username": "alice_tg",
              "telegram_linked_at": 1796600000,
              "wallet_locked_until": 1896600000,
              "is_wallet_locked": true,
              "last_password_reset_notice_at": 1796513600,
              "last_password_reset_source": "telegram_a"
            }
            """.utf8
        )
        let profile = try JSONDecoder().decode(UserProfile.self, from: userJSON)
        XCTAssertTrue(profile.isTelegramLinked)
        XCTAssertEqual(profile.telegramUsername, "alice_tg")
        XCTAssertTrue(profile.isWalletProtectedLocked)
        XCTAssertNotNil(profile.walletLockedDate)
        XCTAssertEqual(profile.lastPasswordResetSource, "telegram_a")

        let linkJSON = Data(
            """
            {
              "ok": true,
              "message": "OK",
              "deep_url": "https://t.me/TotoroxBot?start=link_abc123",
              "bot_username": "TotoroxBot",
              "expires_at": 1796600600,
              "expires_in": 600
            }
            """.utf8
        )
        let linkResp = try JSONDecoder().decode(TelegramLinkTokenResponse.self, from: linkJSON)
        XCTAssertTrue(linkResp.ok)
        XCTAssertEqual(linkResp.deepUrl, "https://t.me/TotoroxBot?start=link_abc123")
        XCTAssertEqual(linkResp.expiresIn, 600)

        let bootJSON = Data(
            """
            {
              "status": "ok",
              "force_update": false,
              "min_build": 7,
              "download_url": null,
              "message": null,
              "core_config": {
                "cdn_base": "https://api.totorox.io.vn",
                "telegram_bot_url": "https://t.me/TotoroxBot",
                "telegram_bot_username": "TotoroxBot"
              }
            }
            """.utf8
        )
        let boot = try JSONDecoder().decode(BootstrapResponse.self, from: bootJSON)
        XCTAssertEqual(boot.core_config?.telegram_bot_url, "https://t.me/TotoroxBot")
        XCTAssertEqual(boot.core_config?.telegram_bot_username, "TotoroxBot")

        let evictedErr = APIServiceError.serverRejected(
            status: 401,
            message: "Tài khoản vừa đặt lại mật khẩu qua Telegram lúc 12:00 08/12/2026."
        )
        XCTAssertTrue(evictedErr.localizedDescription.contains("Telegram"))
    }

    func testStorePlanOptionAndPurchasePlanDecoding() throws {
        let meJSON = Data(
            """
            {
              "ok": true,
              "user": {
                "id": 1,
                "username": "alice",
                "expires_at": null,
                "max_uses": 0,
                "used_count": 0,
                "remaining_uses": 0,
                "has_active_plan": false,
                "is_udid_verified": true,
                "is_banned": false,
                "total_topup_vnd": 20000,
                "balance_vnd": 20000
              },
              "store_plans": [
                {
                  "id": "plan_30d",
                  "name": "Gói 30 Ngày",
                  "days": 30,
                  "max_uses": 250,
                  "amount_vnd": 15000
                }
              ]
            }
            """.utf8
        )
        let me = try JSONDecoder().decode(UserMeResponse.self, from: meJSON)
        XCTAssertTrue(me.ok)
        XCTAssertEqual(me.user.balanceVnd, 20000)
        XCTAssertEqual(me.storePlans?.count, 1)
        XCTAssertEqual(me.storePlans?.first?.id, "plan_30d")
        XCTAssertEqual(me.storePlans?.first?.amountVnd, 15000)

        let purchaseJSON = Data(
            """
            {
              "ok": true,
              "message": "Đã mua Gói 30 Ngày (+30 ngày) bằng ví thành công.",
              "package_id": "plan_30d",
              "package_name": "Gói 30 Ngày",
              "paid_vnd": 15000,
              "days_added": 30,
              "user": {
                "id": 1,
                "username": "alice",
                "expires_at": 1799280000,
                "max_uses": 250,
                "used_count": 0,
                "remaining_uses": 250,
                "has_active_plan": true,
                "is_udid_verified": true,
                "is_banned": false,
                "total_topup_vnd": 20000,
                "balance_vnd": 5000
              }
            }
            """.utf8
        )
        let resp = try JSONDecoder().decode(PurchasePlanResponse.self, from: purchaseJSON)
        XCTAssertTrue(resp.ok)
        XCTAssertEqual(resp.packageId, "plan_30d")
        XCTAssertEqual(resp.paidVnd, 15000)
        XCTAssertEqual(resp.daysAdded, 30)
        XCTAssertTrue(resp.user.hasActivePlan)
        XCTAssertEqual(resp.user.balanceVnd, 5000)
    }
}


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
}

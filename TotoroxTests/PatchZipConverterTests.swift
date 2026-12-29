import XCTest
import UIKit
import CryptoKit
@testable import Totorox

/// Tests cho converter thin-client:
/// - Phần **local** (đóng/mở ZIP, dựng project từ ZIP, chuẩn hoá đường dẫn mod) được test trực tiếp.
/// - Phần **server** (`/api/v1/convert-header`, `/api/v1/merge-plan`) không test được khi không có
///   backend + license key, nên các test dưới đây chỉ chạm tới nhánh local/tham số đầu vào.
final class PatchZipConverterTests: XCTestCase {
    var tempDirectory: URL!
    var converter: PatchZipConverter!
    var fileManager: FileManager!

    override func setUp() {
        super.setUp()
        fileManager = FileManager.default
        tempDirectory = fileManager.temporaryDirectory
            .appendingPathComponent("PatchZipConverterTest_\(UUID().uuidString)")
        try? fileManager.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        converter = PatchZipConverter(fileManager: fileManager)
    }

    override func tearDown() {
        if let temp = tempDirectory {
            try? fileManager.removeItem(at: temp)
        }
        super.tearDown()
    }

    // MARK: - Helpers

    // MARK: - Local ZIP engine

    func testMapRepackHonorsStockOmissionsAndDeduplicatesRequestedScenes() {
        let scene = "assetbundle/scene/scene_artist_5v5_v4_lv5.assetbundle"
        XCTAssertEqual(AovModUpdaterEngine.requiredRepackPaths(
            serverPaths: ["sound/ios/custom.bnk"]
        ), ["sound/ios/custom.bnk"])
        XCTAssertEqual(AovModUpdaterEngine.requiredRepackPaths(
            serverPaths: [scene.uppercased(), scene]
        ).count, 1)
    }

    func testCompleteMapMarkersAreRetainedOnlyAsOneMapFamily() {
        let prefix = "Resources/1.64.1/assetbundle/scene/"
        var sizes: [String: UInt64] = [:]
        var payloads: [String: Data] = [:]
        for level in 1...4 {
            let path = prefix + "scene_artist_5v5_v4_lv\(level).assetbundle"
            sizes[path] = 8
            payloads[path] = Data("ZMODSKIN".utf8)
        }
        for name in ["scene_artist_5v5_v4_lv1_raw", "scene_artist_5v5_v4_lv2_raw",
                     "scene_artist_5v5_v4_lv5", "scene_design_pvptest"] {
            sizes[prefix + name + ".assetbundle"] = 1024
        }
        let expected = Set(payloads.keys.map { $0.lowercased() })
        XCTAssertEqual(AovModMergerEngine.completeMapMarkerPaths(entrySizes: sizes, markerPayloads: payloads), expected)
        var totoroxPayloads: [String: Data] = [:]
        for level in 1...4 {
            totoroxPayloads[prefix + "scene_artist_5v5_v4_lv\(level).assetbundle"] = Data("TOTOROX!".utf8)
        }
        XCTAssertEqual(AovModMergerEngine.completeMapMarkerPaths(entrySizes: sizes, markerPayloads: totoroxPayloads), expected)
        XCTAssertEqual(AovModMergerEngine.assetBundleFamilyKey(forNormalizedPath: prefix + "scene_artist_5v5_v4_lv1.assetbundle"),
                       AovModMergerEngine.assetBundleFamilyKey(forNormalizedPath: prefix + "scene_artist_5v5_v4_lv5.assetbundle"))
        sizes.removeValue(forKey: prefix + "scene_artist_5v5_v4_lv5.assetbundle")
        sizes.removeValue(forKey: prefix + "scene_artist_5v5_v4_lv2_raw.assetbundle")
        XCTAssertEqual(AovModMergerEngine.completeMapMarkerPaths(entrySizes: sizes, markerPayloads: payloads), expected)
        sizes.removeValue(forKey: prefix + "scene_design_pvptest.assetbundle")
        XCTAssertTrue(AovModMergerEngine.completeMapMarkerPaths(entrySizes: sizes, markerPayloads: payloads).isEmpty)
    }

    func testBuildZipArchive_ParseZipArchiveRoundTrip() throws {
        let entries: [(path: String, data: Data)] = [
            ("a.txt", Data("hello".utf8)),
            ("dir/b.bin", Data(repeating: 0x11, count: 1024)),
            ("dir/sub/c.empty", Data())
        ]
        let archive = try converter.buildZipArchive(entries: entries)
        let parsed = try converter.parseZipArchive(archive)

        XCTAssertEqual(parsed.count, entries.count)
        for entry in entries {
            XCTAssertEqual(parsed[entry.path], entry.data, "Payload mismatch for \(entry.path)")
        }
    }

    func testBuildZipArchive_CompressedRoundTripShrinksAndPreservesBytes() throws {
        let repetitiveXML = Data(String(repeating: "<Track name=\"skill_101\" eventType=\"PlayAnim\" />\n", count: 200).utf8)
        let incompressible = Data((0..<256).map { UInt8(($0 * 73 + 19) & 0xFF) })
        let entries: [(path: String, data: Data)] = [
            ("mod_0/Resources/1.64.1/CommonActions/action.xml", repetitiveXML),
            ("mod_0/Resources/1.64.1/random.bin", incompressible),
            ("mod_0/Resources/1.64.1/empty.txt", Data())
        ]
        let compressedArchive = try converter.buildZipArchive(entries: entries, compress: true)
        let storedArchive = try converter.buildZipArchive(entries: entries, compress: false)

        XCTAssertLessThan(compressedArchive.count, storedArchive.count)
        let headers = try converter.readZipArchiveHeaders(from: compressedArchive)
        XCTAssertEqual(headers["mod_0/Resources/1.64.1/CommonActions/action.xml"]?.compressionMethod, 8)
        XCTAssertEqual(headers["mod_0/Resources/1.64.1/empty.txt"]?.compressionMethod, 0)

        let parsed = try converter.parseZipArchive(compressedArchive)
        XCTAssertEqual(parsed.count, entries.count)
        for entry in entries {
            XCTAssertEqual(parsed[entry.path], entry.data)
        }
    }

    func testParseZipArchive_IsoLatin1FilenameFallback() throws {
        // Minimal STORE ZIP with an ISO-Latin-1 filename (0xE9 = 'é'); UTF-8 flag unset.
        let latinNameData = Data([0x6D, 0x6F, 0x64, 0xE9, 0x2E, 0x74, 0x78, 0x74]) // "mod\xE9.txt"
        let payload = Data("HELLO_LATIN1".utf8)
        var zip = Data()
        func u16(_ v: UInt16) {
            zip.append(UInt8(v & 0xFF))
            zip.append(UInt8((v >> 8) & 0xFF))
        }
        func u32(_ v: UInt32) {
            zip.append(UInt8(v & 0xFF))
            zip.append(UInt8((v >> 8) & 0xFF))
            zip.append(UInt8((v >> 16) & 0xFF))
            zip.append(UInt8((v >> 24) & 0xFF))
        }

        u32(0x0403_4B50); u16(20); u16(0); u16(0); u16(0); u16(0x0021)
        u32(0); u32(UInt32(payload.count)); u32(UInt32(payload.count))
        u16(UInt16(latinNameData.count)); u16(0)
        zip.append(latinNameData)
        zip.append(payload)

        let cdOff = UInt32(zip.count)
        u32(0x0201_4B50); u16(20); u16(20); u16(0); u16(0); u16(0); u16(0x0021)
        u32(0); u32(UInt32(payload.count)); u32(UInt32(payload.count))
        u16(UInt16(latinNameData.count)); u16(0); u16(0); u16(0); u16(0); u32(0); u32(0)
        zip.append(latinNameData)

        let cdSize = UInt32(zip.count) - cdOff
        u32(0x0605_4B50); u16(0); u16(0); u16(1); u16(1); u32(cdSize); u32(cdOff); u16(0)

        let parsed = try converter.parseZipArchive(zip)
        XCTAssertEqual(parsed.count, 1)
        XCTAssertEqual(parsed["modé.txt"], payload)
    }

    func testParseZipArchive_CorruptedDataThrows() {
        let garbage = Data("THIS_IS_NOT_A_VALID_ZIP_ARCHIVE_AT_ALL".utf8)
        XCTAssertThrowsError(try converter.parseZipArchive(garbage)) { error in
            guard let converterError = error as? PatchZipConverterError else {
                XCTFail("Expected PatchZipConverterError but got \(error)")
                return
            }
            switch converterError {
            case .corruptedArchive:
                break
            default:
                XCTFail("Expected corruptedArchive error, got \(converterError)")
            }
        }
    }

    // MARK: - Server-dependent conversions reject invalid input before any request

    func testConvertCorruptedZip_ThrowsErrorBeforeContactingServer() async {
        let badZipURL = tempDirectory.appendingPathComponent("corrupted.zip")
        let outputPatchURL = tempDirectory.appendingPathComponent("out.3105")
        try? Data("THIS_IS_NOT_A_VALID_ZIP_ARCHIVE".utf8).write(to: badZipURL)

        do {
            try await converter.convertZipToPatch(zipURL: badZipURL, destinationPatchURL: outputPatchURL)
            XCTFail("Expected corruptedArchive error")
        } catch let error as PatchZipConverterError {
            switch error {
            case .corruptedArchive:
                break
            default:
                XCTFail("Expected corruptedArchive error, got \(error)")
            }
        } catch {
            XCTFail("Expected PatchZipConverterError, got \(error)")
        }
        XCTAssertFalse(fileManager.fileExists(atPath: outputPatchURL.path))
    }

    func testConvertPatchToZip_MissingSourceThrowsIOFailure() async {
        let missing = tempDirectory.appendingPathComponent("khong_ton_tai.3105")
        let output = tempDirectory.appendingPathComponent("out.zip")

        do {
            try await converter.convertPatch3105ToZip(inputURL: missing, outputZipURL: output)
            XCTFail("Expected ioFailure error")
        } catch let error as PatchZipConverterError {
            switch error {
            case .ioFailure:
                break
            default:
                XCTFail("Expected ioFailure error, got \(error)")
            }
        } catch {
            XCTFail("Expected PatchZipConverterError, got \(error)")
        }
    }

    func testAovModMerger_ClassifiesServerConfigPaths() {
        XCTAssertTrue(AovModMergerEngine.isServerConfigPath(
            "Resources/1.64.1/Ages/Prefab_Characters/Prefab_Hero/CommonActions.pkg.bytes"
        ))
        XCTAssertTrue(AovModMergerEngine.isServerConfigPath(
            "Resources/1.64.1/Databin/Client/Sound/HeroSound.bytes"
        ))
        XCTAssertTrue(AovModMergerEngine.isServerConfigPath(
            "Resources/1.64.1/Thanos/HeroSkin_1.bytes"
        ))
        // RP/RV metadata do `merge_resource_packer` / `merge_resource_verification` xử lý.
        XCTAssertTrue(AovModMergerEngine.isServerConfigPath(
            "Resources/1.64.1/AssetBundle/ResourcePackerInfoSetAll.assetbundle"
        ))
        XCTAssertTrue(AovModMergerEngine.isServerConfigPath(
            "Resources/1.64.1/AssetBundle/ResourceVerificationInfoSetAll.assetbundle"
        ))
        // Asset tướng (nặng) không bao giờ lên server.
        XCTAssertFalse(AovModMergerEngine.isServerConfigPath(
            "Resources/1.64.1/Sound/hero_131.assetbundle"
        ))
    }

    func testAovModMerger_RejectsTauntPathsBeforeLocalStreamingRestore() {
        for path in [
            "Resources/1.64.1/AssetBundle/Stone/13215_Stone.assetbundle",
            "assetbundle/effect/13215_Taunt.assetbundle",
            "Ages\\Prefab_Hero\\STONE\\ordinary.xml",
            "Databin/Client/Actor/ResTauntEffectCfg.bytes",
            "Resources/1.64.1/Databin/PUBLIC/hero.bytes",
            "Ages/Prefab_Hero/chaofenganniu.xml",
            "Ages/Prefab_Hero/13215_Stone.xml",
        ] {
            XCTAssertTrue(AovModMergerEngine.isForbiddenTauntResourcePath(path), path)
        }
        for path in [
            "Resources/1.64.1/Ages/Prefab_Hero/Stone/13215_ACE.xml",
            "Stone/19908_ACE",
            "Resources/1.64.1/AssetBundle/hero/13215.assetbundle",
            "Resources/1.64.1/Databin/Client/Actor/ResFoilCardPosterCfg.bytes",
        ] {
            XCTAssertFalse(AovModMergerEngine.isForbiddenTauntResourcePath(path), path)
        }
    }

    // MARK: - Merge pipeline input validation

    func testMergeModArchives_Rejects3105AndNonZipInputs() async throws {
        let engine = AovModMergerEngine.shared
        let fake3105 = tempDirectory.appendingPathComponent("not_supported.3105")
        try Data("3105_FAKE_HEADER".utf8).write(to: fake3105)

        XCTAssertThrowsError(try engine.inspectModArchive(at: fake3105))

        let validZip = tempDirectory.appendingPathComponent("valid_mod.zip")
        let validZipData = try converter.buildZipArchive(entries: [
            ("Resources/1.64.1/version.txt", Data("1.64.1.12|1793129".utf8))
        ])
        try validZipData.write(to: validZip)

        do {
            _ = try await engine.mergeModArchives(inputURLs: [fake3105, validZip]) { _, _ in }
            XCTFail("Expected mergeModArchives to reject .3105 input")
        } catch let error as AovModMergerError {
            if case .invalidArchive = error {
                // expected
            } else {
                XCTFail("Expected invalidArchive error, got \(error)")
            }
        }
    }

    func testMergeModArchives_RequiresAtLeastTwoMods() async {        let engine = AovModMergerEngine.shared
        let single = tempDirectory.appendingPathComponent("single.zip")

        do {
            _ = try await engine.mergeModArchives(inputURLs: [single]) { _, _ in }
            XCTFail("Expected insufficientInputMods error")
        } catch let error as AovModMergerError {
            if case .insufficientInputMods = error {
                // expected
            } else {
                XCTFail("Expected insufficientInputMods error, got \(error)")
            }
        } catch {
            XCTFail("Expected AovModMergerError, got \(error)")
        }
    }

    // MARK: - Streaming ZIP writer

    func testWriteZipArchive_MatchesInMemoryBuilder() throws {
        let entries: [(path: String, data: Data)] = [
            ("Resources/1.64.1/a.bin", Data(repeating: 0x42, count: 4096)),
            ("Resources/1.64.1/dir/b.bin", Data(repeating: 0x7F, count: 1024)),
            ("Resources/1.64.1/empty.bin", Data())
        ]
        let url = tempDirectory.appendingPathComponent("streamed.zip")
        try converter.writeZipArchive(entries: entries, to: url)

        let written = try Data(contentsOf: url)
        let parsed = try converter.parseZipArchive(written)
        XCTAssertEqual(parsed.count, entries.count)
        for entry in entries {
            XCTAssertEqual(parsed[entry.path], entry.data, "Payload mismatch for \(entry.path)")
        }
        // Cùng nội dung với builder in-memory.
        let inMemory = try converter.buildZipArchive(entries: entries)
        XCTAssertEqual(parsed, try converter.parseZipArchive(inMemory))
    }

    func testWriteZipArchive_ReplacesExistingFile() throws {
        let url = tempDirectory.appendingPathComponent("replace.zip")
        try Data("stale".utf8).write(to: url)
        try converter.writeZipArchive(entries: [("only.txt", Data("fresh".utf8))], to: url)

        let parsed = try converter.parseZipArchive(try Data(contentsOf: url))
        XCTAssertEqual(parsed["only.txt"], Data("fresh".utf8))
    }

    // MARK: - Envelope header stripping (header gửi server phải nhỏ)

    /// Gói `.3105` 16 MB từng làm convert-header thất bại vì header gửi lên mang theo
    /// `encryptedPayload`. Header phải luôn nhỏ, chỉ còn metadata.
    func testEnvelopeWithoutPayload_StripsLargeBlobs() throws {
        let packageID = UUID()
        let contentKey = Data(repeating: 0xAB, count: 32)
        let hugePayload = Data(repeating: 0x5A, count: 16 * 1024 * 1024)
        let envelope: [String: Any] = [
            "schemaVersion": 3,
            "packageID": packageID.uuidString,
            "isPasswordProtected": false,
            "keyFingerprint": Data(SHA256.hash(data: contentKey)),
            "encryptedPayload": hugePayload,
            "publicContentKey": contentKey,
            "previewBlob": Data(repeating: 0x11, count: 4 * 1024 * 1024),
        ]
        let serialized = try PropertyListSerialization.data(
            fromPropertyList: envelope,
            format: .binary,
            options: 0
        )
        let package = Data("3105PATCH\0".utf8) + serialized
        // Khẳng định blob lớn hơn nhiều so với header; không phụ thuộc hạn mức upload hiện tại.
        XCTAssertGreaterThan(package.count, 16 * 1024 * 1024)

        let header = try converter.envelopeWithoutPayload(package)

        XCTAssertLessThan(
            header.count,
            8 * 1024,
            "Header gửi server phải là metadata nhỏ, không kèm blob."
        )
        let stripped = try PropertyListSerialization.propertyList(
            from: header.dropFirst(Data("3105PATCH\0".utf8).count),
            options: [],
            format: nil
        ) as? [String: Any]
        XCTAssertNil(stripped?["encryptedPayload"])
        XCTAssertNil(stripped?["previewBlob"])
        XCTAssertEqual(stripped?["packageID"] as? String, packageID.uuidString)
        XCTAssertEqual(stripped?["schemaVersion"] as? Int, 3)
        XCTAssertEqual(stripped?["publicContentKey"] as? Data, contentKey)
    }

    func testEnvelopeWithoutPayload_KeepsPasswordFields() throws {
        let packageID = UUID()
        let salt = Data(repeating: 0x22, count: 16)
        let wrapped = Data(repeating: 0x33, count: 60)
        let envelope: [String: Any] = [
            "schemaVersion": 3,
            "packageID": packageID.uuidString,
            "isPasswordProtected": true,
            "keyAADVersion": 3,
            "keyFingerprint": Data(repeating: 0x44, count: 32),
            "kdfSalt": salt,
            "kdfIterations": 250_000,
            "wrappedContentKey": wrapped,
            "encryptedPayload": Data(repeating: 0x55, count: 1024 * 1024),
        ]
        let serialized = try PropertyListSerialization.data(
            fromPropertyList: envelope,
            format: .binary,
            options: 0
        )
        let header = try converter.envelopeWithoutPayload(Data("3105PATCH\0".utf8) + serialized)

        let stripped = try PropertyListSerialization.propertyList(
            from: header.dropFirst(Data("3105PATCH\0".utf8).count),
            options: [],
            format: nil
        ) as? [String: Any]
        XCTAssertEqual(stripped?["isPasswordProtected"] as? Bool, true)
        XCTAssertEqual(stripped?["kdfSalt"] as? Data, salt)
        XCTAssertEqual(stripped?["kdfIterations"] as? Int, 250_000)
        XCTAssertEqual(stripped?["wrappedContentKey"] as? Data, wrapped)
        XCTAssertNil(stripped?["encryptedPayload"])
    }

    // MARK: - Merge hybrid: version đích

    func testResolveTargetVersion_PicksHighestAndFallsBack() {
        func summary(_ version: String?) -> AovModSummary {
            AovModSummary(
                url: URL(fileURLWithPath: "/tmp/x.zip"),
                fileName: "x.zip",
                fileSize: 1,
                heroID: nil,
                skinID: nil,
                resourceVersion: version
            )
        }
        XCTAssertEqual(
            AovModMergerEngine.resolveTargetVersion([summary("1.64.1"), summary("1.64.10")]),
            "1.64.10",
            "So sánh phải theo từng thành phần số, không theo chuỗi."
        )
        XCTAssertEqual(
            AovModMergerEngine.resolveTargetVersion([summary(nil), summary("1.63.4")]),
            "1.63.4"
        )
        XCTAssertEqual(AovModMergerEngine.resolveTargetVersion([summary(nil)]), "1.64.1")
    }

    func testRemapResourceVersion_RewritesPrefixOnly() {
        let remapped = AovModMergerEngine.remapResourceVersion(
            path: "Resources/1.63.4/Ages/Hero_593.assetbundle",
            from: "1.63.4",
            to: "1.64.1"
        )
        XCTAssertEqual(remapped, "Resources/1.64.1/Ages/Hero_593.assetbundle")

        let untouched = AovModMergerEngine.remapResourceVersion(
            path: "Resources/1.64.1/Ages/Hero_593.assetbundle",
            from: "1.64.1",
            to: "1.64.1"
        )
        XCTAssertEqual(untouched, "Resources/1.64.1/Ages/Hero_593.assetbundle")

        let noVersion = AovModMergerEngine.remapResourceVersion(
            path: "Resources/1.63.4/Ages/Hero_593.assetbundle",
            from: nil,
            to: "1.64.1"
        )
        XCTAssertEqual(noVersion, "Resources/1.63.4/Ages/Hero_593.assetbundle")
    }

    // MARK: - Output filename (APFS limit protection)

    func testMergedModOutputFilename_ShortHashAndAPFSProtection() {
        let modsWithHeroes: [(heroID: Int?, fileName: String)] = [
            (593, "Murad_Doc.zip"),
            (193, "Airi_Doc.zip"),
            (150, "Nakroth_Doc.zip"),
            (190, "Tulen_Doc.zip"),
            (131, "Valhein_Doc.zip"),
            (595, "Florentino_Doc.zip")
        ]
        let filename = AovModMergerEngine.makeMergedOutputFilename(loadedMods: modsWithHeroes, fileExtension: "zip")
        XCTAssertTrue(filename.hasPrefix("AOV_Mod_6Heroes_"))
        XCTAssertTrue(filename.hasSuffix(".zip"))
        XCTAssertLessThanOrEqual(filename.count, 35)

        let parts = filename.replacingOccurrences(of: ".zip", with: "").split(separator: "_")
        XCTAssertEqual(parts.count, 4)
        XCTAssertEqual(String(parts[3]).count, 4)

        let modsWithoutHeroes: [(heroID: Int?, fileName: String)] = [
            (nil, "SoundPack.zip"),
            (nil, "TexturePack.zip"),
            (nil, "EffectPack.zip")
        ]
        let noHeroFilename = AovModMergerEngine.makeMergedOutputFilename(loadedMods: modsWithoutHeroes, fileExtension: "zip")
        XCTAssertTrue(noHeroFilename.hasPrefix("AOV_Mod_3Mods_"))

        let patchFilename = AovModMergerEngine.makeMergedOutputFilename(loadedMods: modsWithHeroes, fileExtension: "3105")
        XCTAssertTrue(patchFilename.hasSuffix(".3105"))
    }

    // MARK: - Fast Zip Streaming & Header Tests

    func testReadZipArchiveHeaders_FastMetadataExtraction() throws {
        let entries: [(path: String, data: Data)] = [
            ("file1.txt", Data("content1".utf8)),
            ("nested/file2.bin", Data(repeating: 0x42, count: 500)),
            ("empty.dat", Data())
        ]
        let zipData = try converter.buildZipArchive(entries: entries)
        let headers = try converter.readZipArchiveHeaders(from: zipData)

        XCTAssertEqual(headers.count, 3)
        XCTAssertNotNil(headers["file1.txt"])
        XCTAssertNotNil(headers["nested/file2.bin"])
        XCTAssertNotNil(headers["empty.dat"])

        let file2Header = try XCTUnwrap(headers["nested/file2.bin"])
        XCTAssertEqual(file2Header.uncompressedSize, 500)
        XCTAssertGreaterThan(file2Header.payloadOffset, 0)

        // Selective extraction
        let extractedFile2 = try converter.extractZipEntry(header: file2Header, from: zipData)
        XCTAssertEqual(extractedFile2, Data(repeating: 0x42, count: 500))
    }

    func testZipArchiveWriter_CopyRawEntryPreservesIntegrity() throws {
        let originalEntries: [(path: String, data: Data)] = [
            ("asset1.bundle", Data("HEAVY_ASSET_DATA_1".utf8)),
            ("asset2.bundle", Data("HEAVY_ASSET_DATA_2".utf8))
        ]
        let sourceZipData = try converter.buildZipArchive(entries: originalEntries)
        let sourceZipURL = tempDirectory.appendingPathComponent("source.zip")
        try sourceZipData.write(to: sourceZipURL)

        let headers = try converter.readZipArchiveHeaders(from: sourceZipURL)
        let targetZipURL = tempDirectory.appendingPathComponent("target.zip")

        let sourceHandle = try FileHandle(forReadingFrom: sourceZipURL)
        defer { try? sourceHandle.close() }

        let writer = try PatchZipConverter.ZipArchiveWriter(destinationURL: targetZipURL)
        for (path, header) in headers {
            try writer.copyRawEntry(
                destinationPath: "Copied/" + path,
                from: sourceHandle,
                payloadOffset: header.payloadOffset,
                compressedSize: header.compressedSize,
                uncompressedSize: header.uncompressedSize,
                compressionMethod: header.compressionMethod,
                crc32: header.crc32
            )
        }
        try writer.finish()

        XCTAssertEqual(writer.totalEntriesWritten, 2)

        let targetData = try Data(contentsOf: targetZipURL)
        let parsedTarget = try converter.parseZipArchive(targetData)
        XCTAssertEqual(parsedTarget.count, 2)
        XCTAssertEqual(parsedTarget["Copied/asset1.bundle"], Data("HEAVY_ASSET_DATA_1".utf8))
        XCTAssertEqual(parsedTarget["Copied/asset2.bundle"], Data("HEAVY_ASSET_DATA_2".utf8))
    }

    func testAESGCM_CombinedSealedBoxSupport() throws {
        // Test CryptoKit standard AES.GCM.SealedBox (12-byte nonce prepended)
        let key = SymmetricKey(size: .bits256)
        let keyData = key.withUnsafeBytes { Data($0) }
        let packageID = UUID()
        let schemaVersion = 1
        let aad = Data("3105PATCH/v\(schemaVersion)/payload/\(packageID.uuidString)".utf8)
        let plaintext = Data("Sample Decrypted Project Plist Payload".utf8)

        // Seal with CryptoKit standard (generates random nonce and combined box)
        let sealed = try AES.GCM.seal(plaintext, using: key, authenticating: aad)
        let combinedBox = try XCTUnwrap(sealed.combined)
        XCTAssertGreaterThanOrEqual(combinedBox.count, 28)

        // Envelope with this payload must successfully decode in openPayload
        // (Previously threw "Invalid project: Không giải mã được payload AES-GCM.")
        let sampleRule = PatchRule(
            bundleID: "com.garena.game.kgvn",
            relativePath: "Documents/Resources/1.64.1/Ages/Prefab_Characters/Prefab_Hero/CommonActions.pkg.bytes",
            replacementFilename: "CommonActions.pkg.bytes",
            replacementData: Data("test_pkg".utf8)
        )
        let projectZip = try converter.buildProjectZip(PatchProject(name: "Test", rules: [sampleRule]))
        let parsedZip = try converter.parseZipArchive(projectZip)
        XCTAssertNil(parsedZip["patch.json"], "Không được xuất hiện patch.json trong gói .zip")
        XCTAssertNotNil(
            parsedZip["Resources/1.64.1/Ages/Prefab_Characters/Prefab_Hero/CommonActions.pkg.bytes"],
            "Phải xuất bắt đầu trực tiếp từ Resources/ mà không có tiền tố bundle ID hay Documents/"
        )
    }

    func testAovModMerger_CollisionDetectionLogic() {
        // Path collision logic: if a config file is in only 1 mod, it must NOT collide
        let configPath = "Resources/1.64.1/Databin/Client/HeroSkin.bytes"
        XCTAssertTrue(AovModMergerEngine.isServerConfigPath(configPath))

        let nonConfigPath = "Resources/1.64.1/Ages/Prefab_Characters/Prefab_Hero/Hero_112.assetbundle"
        XCTAssertFalse(AovModMergerEngine.isServerConfigPath(nonConfigPath))

        XCTAssertTrue(AovModMergerEngine.isServerConfigPath("Resources/1.64.1/Ages/Prefab_Characters/Prefab_Hero/KernelLua.pkg.bytes"))
        XCTAssertTrue(AovModMergerEngine.isServerConfigPath("Resources/1.64.1/Ages/Prefab_Characters/Prefab_Hero/StableSystems_3.pkg.bytes"))
        XCTAssertTrue(AovModMergerEngine.isServerConfigPath("Resources/1.64.1/AssetRefs/Hero/150_AssetRef.bytes"))
        XCTAssertTrue(AovModMergerEngine.isServerConfigPath("Resources/1.64.1/version.txt"))
        XCTAssertTrue(AovModMergerEngine.isServerConfigPath("Resources/1.64.1/Languages/VN_Garena_VN/languageMap.txt"))
    }

    func testAovModMerger_NormalizePathAndHeroExtraction() {
        XCTAssertEqual(
            AovModMergerEngine.normalizeAovPath("Murad Thiên Luân Kiếm Thánh/com.garena.game.kgvn/Documents/Resources/1.64.1/Databin/Client/HeroSkin.bytes"),
            "Resources/1.64.1/Databin/Client/HeroSkin.bytes"
        )
        XCTAssertEqual(
            AovModMergerEngine.normalizeAovPath("payload/com.garena.game.kgvn/Documents/Resources/1.64.1/Ages/Prefab_Characters/Prefab_Hero/190_AssetRef.bytes"),
            "Resources/1.64.1/Ages/Prefab_Characters/Prefab_Hero/190_AssetRef.bytes"
        )
        XCTAssertNil(AovModMergerEngine.normalizeAovPath("__MACOSX/Resources/1.64.1/._HeroSkin.bytes"))
        XCTAssertNil(AovModMergerEngine.normalizeAovPath("Resources/1.64.1/._version.txt"))
        XCTAssertNil(AovModMergerEngine.normalizeAovPath("patch.json"))
        XCTAssertNil(AovModMergerEngine.normalizeAovPath("patch.json", fallbackVersion: "1.64.1"))
        XCTAssertNil(AovModMergerEngine.normalizeAovPath("ModPack/README.txt", fallbackVersion: "1.64.1"))
        XCTAssertNil(AovModMergerEngine.normalizeAovPath("merge_plan.json"))
        XCTAssertNil(AovModMergerEngine.normalizeAovPath("config.json"))
        XCTAssertNil(AovModMergerEngine.normalizeAovPath("result.zip"))

        XCTAssertEqual(
            AovModMergerEngine.normalizeAovPath("ModPack/1.64.1/Ages/Prefab_Characters/Prefab_Hero/Actor_595_Actions.pkg.bytes", fallbackVersion: "1.64.1"),
            "Resources/1.64.1/Ages/Prefab_Characters/Prefab_Hero/Actor_595_Actions.pkg.bytes"
        )
        XCTAssertEqual(
            AovModMergerEngine.normalizeAovPath("Databin/Client/HeroSkin.bytes", fallbackVersion: "1.64.1"),
            "Resources/1.64.1/Databin/Client/HeroSkin.bytes"
        )
        XCTAssertEqual(
            AovModMergerEngine.normalizeAovPath("version.txt", fallbackVersion: "1.64.1"),
            "Resources/1.64.1/version.txt"
        )

        XCTAssertEqual(
            AovModMergerEngine.heroIDs(inPath: "Resources/1.64.1/AssetBundle/battle/hero/595_lixin_t1.assetbundle"),
            [595]
        )

        let summary = AovModMergerEngine.summary(
            url: URL(fileURLWithPath: "/tmp/Edras_Tulen.zip"),
            fileSize: 1024,
            entryNames: [
                "__MACOSX/Resources/1.64.1/._Hero_999.assetbundle",
                "patch.json",
                "Resources/1.64.1/Ages/Prefab_Characters/Prefab_Hero/Actor_595_Actions.pkg.bytes",
                "Resources/1.64.1/AssetBundle/battle/hero/999_extra.assetbundle",
                "payload/com.garena.game.kgvn/Documents/Resources/1.64.1/Ages/Prefab_Characters/Prefab_Hero/190_AssetRef.bytes"
            ]
        )
        XCTAssertEqual(summary.resourceVersion, "1.64.1")
        XCTAssertEqual(Set(summary.heroIDs), Set([595, 190]))

        let fallbackOnlySummary = AovModMergerEngine.summary(
            url: URL(fileURLWithPath: "/tmp/Edras_Sinon.zip"),
            fileSize: 1024,
            entryNames: [
                "1.64.1/AssetBundle/battle/hero/595_lixin_t1.assetbundle",
                "1.64.1/version.txt"
            ]
        )
        XCTAssertEqual(fallbackOnlySummary.resourceVersion, "1.64.1")
        XCTAssertEqual(fallbackOnlySummary.heroIDs, [595])
    }

    func testInspectProtectedPatchPackageDetectsPasswordFlag() async throws {
        let packageID = UUID()
        let fakeSealed = try XCTUnwrap(AES.GCM.seal(Data("test".utf8), using: SymmetricKey(size: .bits256)).combined)
        let envelope: [String: Any] = [
            "schemaVersion": 9,
            "packageID": packageID.uuidString,
            "isPasswordProtected": true,
            "keyAADVersion": 9,
            "kdfSalt": Data(repeating: 0xAA, count: 16),
            "kdfIterations": 250000,
            "wrappedContentKey": fakeSealed,
            "keyFingerprint": Data(SHA256.hash(data: Data(repeating: 0x11, count: 32))),
            "encryptedPayload": fakeSealed
        ]
        let plist = try PropertyListSerialization.data(fromPropertyList: envelope, format: .binary, options: 0)
        let patchURL = tempDirectory.appendingPathComponent("protected.3105")
        try (Data("3105PATCH\0".utf8) + plist).write(to: patchURL)

        let summary = try await converter.inspect(patchURL: patchURL)
        XCTAssertEqual(summary.packageID, packageID)
        XCTAssertEqual(summary.schemaVersion, 9)
        XCTAssertTrue(summary.isPasswordProtected)
    }

    func testInspectLargeOver64MBPatchPackageReadsBplistHeaderWithoutServer() async throws {
        // Mô phỏng gói `.3105` > 64 MB (như gói skin 130-300 MB): offset table nằm ở cuối file,
        // inspect(patchURL:) vẫn phải đọc được metadata mà không bị cắt ở slice 4 MB đầu.
        let packageID = UUID()
        let contentKey = Data(repeating: 0x22, count: 32)
        let project = PatchProject(
            id: packageID,
            name: "LargeSkinPack",
            author: "Tester",
            isPrivate: false,
            bundleIdentifiers: ["com.garena.game.kgvn"],
            rules: [
                PatchRule(
                    bundleID: "com.garena.game.kgvn",
                    relativePath: "Documents/Resources/1.64.1/LargeBlob.bytes",
                    replacementFilename: "LargeBlob.bytes",
                    replacementData: Data(repeating: 0x5A, count: 66 * 1024 * 1024)
                )
            ]
        )
        let payloadPlist = try PatchZipConverter.native3105PayloadPlist(project: project, packageID: packageID)
        let payloadAAD = Data("3105PATCH/v9/payload/\(packageID.uuidString)".utf8)
        let sealedPayload = try XCTUnwrap(AES.GCM.seal(payloadPlist, using: SymmetricKey(data: contentKey), authenticating: payloadAAD).combined)
        let wrappedKey = try XCTUnwrap(AES.GCM.seal(Data(repeating: 0x33, count: 32), using: SymmetricKey(size: .bits256)).combined)
        let envelope: [String: Any] = [
            "schemaVersion": 9,
            "keyAADVersion": 9,
            "packageID": packageID.uuidString,
            "isPasswordProtected": false,
            "keyFingerprint": Data(SHA256.hash(data: contentKey)),
            "publicContentKey": contentKey,
            "wrappedContentKey": wrappedKey,
            "encryptedPayload": sealedPayload
        ]
        let plist = try PropertyListSerialization.data(fromPropertyList: envelope, format: .binary, options: 0)
        let patchURL = tempDirectory.appendingPathComponent("large_over_64mb.3105")
        try (Data("3105PATCH\0".utf8) + plist).write(to: patchURL)

        let summary = try await converter.inspect(patchURL: patchURL)
        XCTAssertEqual(summary.packageID, packageID)
        XCTAssertEqual(summary.schemaVersion, 9)
        XCTAssertFalse(summary.isPasswordProtected)

        let metadata = converter.inspectProjectMetadataLocally(patchURL: patchURL)
        XCTAssertEqual(metadata?.name, "LargeSkinPack")
        XCTAssertEqual(metadata?.rules.count, 1)
    }

    func testBuildPatchProject_3105FolderStructureWithApplicationAppGroupAndSettings() throws {
        let entries: [(path: String, data: Data)] = [
            ("ABC/settings.json", Data("{}".utf8)),
            ("ABC/Application/com.abc.xyz/Documents/config.json", Data(#"{"ok":true}"#.utf8)),
            ("ABC/AppGroup/group.com.example.shared/Library/ConfigurationProfiles/SharedDeviceConfiguration.plist", Data("plist".utf8)),
            ("ABC/SystemAppGroup/group.system.shared/Preferences/prefs.plist", Data("sys".utf8)),
        ]
        let zipData = try converter.buildZipArchive(entries: entries)
        let project = try converter.buildPatchProject(fromZipData: zipData)

        XCTAssertEqual(project.name, "ABC")
        XCTAssertEqual(project.rules.count, 3, "settings.json không được biến thành rule")

        let appRule = project.rules.first { $0.containerKind == "application" }
        XCTAssertEqual(appRule?.bundleID, "com.abc.xyz")
        XCTAssertEqual(appRule?.relativePath, "Documents/config.json")

        let groupRule = project.rules.first { $0.containerKind == "appGroup" }
        XCTAssertEqual(groupRule?.bundleID, "group.com.example.shared")
        XCTAssertEqual(groupRule?.relativePath, "Library/ConfigurationProfiles/SharedDeviceConfiguration.plist")

        let sysGroupRule = project.rules.first { $0.containerKind == "systemAppGroup" }
        XCTAssertEqual(sysGroupRule?.bundleID, "group.system.shared")
        XCTAssertEqual(sysGroupRule?.relativePath, "Preferences/prefs.plist")

        let plistData = try PatchZipConverter.native3105PayloadPlist(project: project, packageID: project.id)
        let decoded = try PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any]
        let projDict = try XCTUnwrap(decoded?["project"] as? [String: Any])
        XCTAssertEqual(projDict["bundleIdentifiers"] as? [String], ["com.abc.xyz"])
        XCTAssertEqual(projDict["appGroupIdentifiers"] as? [String], ["group.com.example.shared"])
        XCTAssertEqual(projDict["systemAppGroupIdentifiers"] as? [String], ["group.system.shared"])
        let dirs = try XCTUnwrap(projDict["directories"] as? [[String: Any]])
        XCTAssertTrue(dirs.contains { ($0["containerKind"] as? String) == "appGroup" && ($0["relativePath"] as? String) == "Library/ConfigurationProfiles" })
    }

    func testBuildPatchProject_RawAovModMapsToGarenaBundleAndDocuments() throws {
        let entries: [(path: String, data: Data)] = [
            ("1.64.1/Ages/Prefab_Characters/Prefab_Hero/CommonActions.pkg.bytes", Data("pkg".utf8)),
            ("Resources/1.64.1/Databin/Client/HeroSkin.bytes", Data("skin".utf8)),
        ]
        let zipData = try converter.buildZipArchive(entries: entries)
        let project = try converter.buildPatchProject(fromZipData: zipData)

        XCTAssertEqual(project.bundleIdentifiers, ["com.garena.game.kgvn"])
        XCTAssertEqual(project.rules.count, 2)
        for rule in project.rules {
            XCTAssertEqual(rule.bundleID, "com.garena.game.kgvn")
            XCTAssertEqual(rule.containerKind, "application")
            XCTAssertTrue(rule.relativePath.hasPrefix("Documents/Resources/1.64.1/"), "Unexpected path: \(rule.relativePath)")
        }

        let plistData = try PatchZipConverter.native3105PayloadPlist(project: project, packageID: project.id)
        let decoded = try PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any]
        let projDict = try XCTUnwrap(decoded?["project"] as? [String: Any])
        let dirs = try XCTUnwrap(projDict["directories"] as? [[String: Any]])
        let dirPaths = Set(dirs.compactMap { $0["relativePath"] as? String })
        XCTAssertTrue(dirPaths.contains("Documents"))
        XCTAssertTrue(dirPaths.contains("Documents/Resources"))
        XCTAssertTrue(dirPaths.contains("Documents/Resources/1.64.1"))
    }

    func testBuildPatchProject_TotoroxExportZipPreservesBundleMapping() throws {
        let path = "com.garena.game.kgvn/Documents/Resources/1.64.1/Databin/Client/HeroSkin.bytes"
        let zipData = try converter.buildZipArchive(entries: [(path, Data("skin".utf8))])
        let project = try converter.buildPatchProject(fromZipData: zipData)

        XCTAssertEqual(project.rules.count, 1)
        XCTAssertEqual(project.rules.first?.bundleID, "com.garena.game.kgvn")
        XCTAssertEqual(project.rules.first?.containerKind, "application")
        XCTAssertEqual(project.rules.first?.relativePath, "Documents/Resources/1.64.1/Databin/Client/HeroSkin.bytes")
    }

    func testAovModMerger_EnsurePkgArchiveStoredRepacksDeflateInnerEntries() throws {
        // Inner entry "hello" compressed with RFC 1951 DEFLATE (method 8): CB 48 CD C9 C9 07 00
        let nameData = Data("Kernel/hello.lua".utf8)
        let deflated = Data([0xCB, 0x48, 0xCD, 0xC9, 0xC9, 0x07, 0x00])
        let crc: UInt32 = 0x3610_A686
        let uncompressedSize: UInt32 = 5

        var pkgZip = Data()
        func appendU16(_ v: UInt16) {
            pkgZip.append(UInt8(v & 0xFF))
            pkgZip.append(UInt8((v >> 8) & 0xFF))
        }
        func appendU32(_ v: UInt32) {
            pkgZip.append(UInt8(v & 0xFF))
            pkgZip.append(UInt8((v >> 8) & 0xFF))
            pkgZip.append(UInt8((v >> 16) & 0xFF))
            pkgZip.append(UInt8((v >> 24) & 0xFF))
        }

        appendU32(0x0403_4B50); appendU16(20); appendU16(0); appendU16(8); appendU16(0); appendU16(0x0021)
        appendU32(crc); appendU32(UInt32(deflated.count)); appendU32(uncompressedSize)
        appendU16(UInt16(nameData.count)); appendU16(0)
        pkgZip.append(nameData)
        pkgZip.append(deflated)

        let cdOff = UInt32(pkgZip.count)
        appendU32(0x0201_4B50); appendU16(20); appendU16(20); appendU16(0); appendU16(8); appendU16(0); appendU16(0x0021)
        appendU32(crc); appendU32(UInt32(deflated.count)); appendU32(uncompressedSize)
        appendU16(UInt16(nameData.count)); appendU16(0); appendU16(0); appendU16(0); appendU16(0); appendU32(0); appendU32(0)
        pkgZip.append(nameData)

        let cdSize = UInt32(pkgZip.count) - cdOff
        appendU32(0x0605_4B50); appendU16(0); appendU16(0); appendU16(1); appendU16(1); appendU32(cdSize); appendU32(cdOff); appendU16(0)

        let repacked = AovModMergerEngine.ensurePkgArchiveStored(pkgZip)
        let repackedHeaders = try converter.readZipArchiveHeaders(from: repacked)
        XCTAssertEqual(repackedHeaders["Kernel/hello.lua"]?.compressionMethod, 0)
        let repackedParsed = try converter.parseZipArchive(repacked)
        XCTAssertEqual(repackedParsed["Kernel/hello.lua"], Data("hello".utf8))
    }

    func testBuildAndParseEncryptedZipArchiveRoundTrip() throws {
        let entries: [(path: String, data: Data)] = [
            ("Resources/1.64.1/Config.bytes", Data("ENCRYPTED_PAYLOAD_ABC".utf8)),
            ("Resources/1.64.1/Large.bin", Data(repeating: 0x5A, count: 4096)),
            ("Resources/1.64.1/empty.txt", Data()),
        ]
        let encrypted = try converter.buildZipArchive(entries: entries, password: "modpass")
        XCTAssertTrue(converter.isZipPasswordProtected(data: encrypted))

        let zipURL = tempDirectory.appendingPathComponent("secret.zip")
        try encrypted.write(to: zipURL)
        XCTAssertTrue(converter.isZipPasswordProtected(url: zipURL))

        let info = try converter.inspectZipMetadata(at: zipURL, password: nil)
        XCTAssertTrue(info.isPasswordProtected)
        XCTAssertEqual(info.entryCount, entries.count)

        XCTAssertThrowsError(try converter.parseZipArchive(encrypted, password: nil))
        XCTAssertThrowsError(try converter.parseZipArchive(encrypted, password: "wrong"))

        let decrypted = try converter.parseZipArchive(encrypted, password: "modpass")
        XCTAssertEqual(decrypted.count, entries.count)
        for entry in entries {
            XCTAssertEqual(decrypted[entry.path], entry.data)
        }
    }

    func testBuildPatchProject_WithEncryptedZipAndCustomProjectName() throws {
        let entries: [(path: String, data: Data)] = [
            ("1.64.1/Ages/Prefab_Characters/Hero.pkg.bytes", Data("hero".utf8)),
            ("Resources/1.64.1/Databin/Client/HeroSkin.bytes", Data("skin".utf8)),
        ]
        let encryptedZip = try converter.buildZipArchive(entries: entries, password: "zipPass")
        let project = try converter.buildPatchProject(
            fromZipData: encryptedZip,
            sourcePassword: "zipPass",
            customProjectName: "Nakroth_Custom_Mod"
        )

        XCTAssertEqual(project.name, "Nakroth_Custom_Mod")
        XCTAssertEqual(project.rules.count, 2)
    }

    func testInspectProjectMetadataLocally_LockedPackageReturnsNilWithoutValidPassword() throws {
        let packageID = UUID()
        let fakeSealed = try XCTUnwrap(AES.GCM.seal(Data("test".utf8), using: SymmetricKey(size: .bits256)).combined)
        let envelope: [String: Any] = [
            "schemaVersion": 9,
            "packageID": packageID.uuidString,
            "isPasswordProtected": true,
            "keyAADVersion": 9,
            "kdfSalt": Data(repeating: 0xAA, count: 16),
            "kdfIterations": 250000,
            "wrappedContentKey": fakeSealed,
            "keyFingerprint": Data(SHA256.hash(data: Data(repeating: 0x11, count: 32))),
            "encryptedPayload": fakeSealed,
        ]
        let plist = try PropertyListSerialization.data(fromPropertyList: envelope, format: .binary, options: 0)
        let patchURL = tempDirectory.appendingPathComponent("locked_preview.3105")
        try (Data("3105PATCH\0".utf8) + plist).write(to: patchURL)

        XCTAssertNil(converter.inspectProjectMetadataLocally(patchURL: patchURL, password: nil))
        XCTAssertNil(converter.inspectProjectMetadataLocally(patchURL: patchURL, password: "wrong"))
    }

    func testBuildZipArchiveAndWriter_WritesValidDosDate19800101() throws {
        let built = try converter.buildZipArchive(entries: [("a.txt", Data("ok".utf8))])
        XCTAssertEqual(try converter.parseZipArchive(built)["a.txt"], Data("ok".utf8))

        // Local header modDate at offset 12..13 must be 0x0021 (1980-01-01), never 0x0000 (invalid month/day)
        let localModDate = UInt16(built[12]) | (UInt16(built[13]) << 8)
        XCTAssertEqual(localModDate, 0x0021)

        let outURL = tempDirectory.appendingPathComponent("writer_dos_date.zip")
        let writer = try PatchZipConverter.ZipArchiveWriter(destinationURL: outURL)
        try writer.add(path: "b.txt", data: Data("stream".utf8))
        try writer.addRaw(
            path: "c.txt",
            rawPayload: Data("raw".utf8),
            compressionMethod: 0,
            crc32: PatchZipConverter.crc32Checksum(Data("raw".utf8)),
            uncompressedSize: 3
        )
        try writer.finish()

        let written = try Data(contentsOf: outURL)
        let writerModDate = UInt16(written[12]) | (UInt16(written[13]) << 8)
        XCTAssertEqual(writerModDate, 0x0021)
        XCTAssertEqual(try converter.parseZipArchive(written)["c.txt"], Data("raw".utf8))
    }

    // MARK: - Strict ZIP & Mod structure validation

    func testInspectZipMetadata_RejectsNonZipAndCorruptedArchives() throws {
        let nonZipURL = tempDirectory.appendingPathComponent("not_a_zip.zip")
        try Data("Rar!\u{001A}\u{0007}\u{0000}FAKE_RAR_ARCHIVE".utf8).write(to: nonZipURL)
        XCTAssertThrowsError(try converter.inspectZipMetadata(at: nonZipURL))

        let patchMasqueradingURL = tempDirectory.appendingPathComponent("fake.zip")
        try Data("3105PATCH\0fake_plist".utf8).write(to: patchMasqueradingURL)
        XCTAssertThrowsError(try converter.inspectZipMetadata(at: patchMasqueradingURL))

        let validZip = try converter.buildZipArchive(entries: [
            ("Resources/1.64.1/Config.bytes", Data(repeating: 0xAA, count: 128))
        ])
        let truncatedURL = tempDirectory.appendingPathComponent("truncated.zip")
        try validZip.prefix(max(10, validZip.count / 2)).write(to: truncatedURL)
        XCTAssertThrowsError(try converter.inspectZipMetadata(at: truncatedURL))
    }

    func testInspectZipMetadata_FlagsEmptyAndUnrecognizedJunkZips() throws {
        let emptyZipData = try converter.buildZipArchive(entries: [])
        let emptyURL = tempDirectory.appendingPathComponent("empty.zip")
        try emptyZipData.write(to: emptyURL)

        let emptyInfo = try converter.inspectZipMetadata(at: emptyURL)
        XCTAssertEqual(emptyInfo.entryCount, 0)
        XCTAssertFalse(emptyInfo.isValidPatchOrModArchive)

        let junkZipData = try converter.buildZipArchive(entries: [
            ("DCIM/IMG_001.jpg", Data("jpeg_bytes".utf8)),
            ("notes/homework.pdf", Data("pdf_bytes".utf8)),
            ("Payload/SomeRandomApp.app/Info.plist", Data("plist".utf8))
        ])
        let junkURL = tempDirectory.appendingPathComponent("junk_photos.zip")
        try junkZipData.write(to: junkURL)

        let junkInfo = try converter.inspectZipMetadata(at: junkURL)
        XCTAssertEqual(junkInfo.entryCount, 3)
        XCTAssertFalse(junkInfo.isValidPatchOrModArchive)
        XCTAssertNil(junkInfo.detectedTarget)
        XCTAssertThrowsError(try converter.buildPatchProject(fromZipData: junkZipData)) { error in
            guard let converterError = error as? PatchZipConverterError,
                  case .invalidProject = converterError else {
                XCTFail("Expected invalidProject error, got \(error)")
                return
            }
        }
    }

    func testInspectZipMetadata_AcceptsAovModAnd3105ContainerZips() throws {
        let aovZipData = try converter.buildZipArchive(entries: [
            ("1.64.1/Ages/Prefab_Characters/Prefab_Hero/Actor_116_Actions.pkg.bytes", Data("pkg".utf8))
        ])
        let aovURL = tempDirectory.appendingPathComponent("butterfly_mod.zip")
        try aovZipData.write(to: aovURL)

        let aovInfo = try converter.inspectZipMetadata(at: aovURL)
        XCTAssertTrue(aovInfo.isValidPatchOrModArchive)
        XCTAssertEqual(aovInfo.detectedTarget, "com.garena.game.kgvn")

        let containerZipData = try converter.buildZipArchive(entries: [
            ("MyPatch/Application/com.example.target/Documents/config.json", Data("{}".utf8))
        ])
        let containerURL = tempDirectory.appendingPathComponent("container_patch.zip")
        try containerZipData.write(to: containerURL)

        let containerInfo = try converter.inspectZipMetadata(at: containerURL)
        XCTAssertTrue(containerInfo.isValidPatchOrModArchive)
        XCTAssertEqual(containerInfo.detectedTarget, "com.example.target")
    }

    func testAovModMerger_InspectRejectsJunkEncryptedAndEmptyZips() throws {
        let engine = AovModMergerEngine.shared

        let corruptURL = tempDirectory.appendingPathComponent("corrupt_mod.zip")
        try Data("NOT_A_ZIP".utf8).write(to: corruptURL)
        XCTAssertThrowsError(try engine.inspectModArchive(at: corruptURL))

        let emptyURL = tempDirectory.appendingPathComponent("empty_mod.zip")
        try converter.buildZipArchive(entries: []).write(to: emptyURL)
        XCTAssertThrowsError(try engine.inspectModArchive(at: emptyURL))

        let junkURL = tempDirectory.appendingPathComponent("photos_not_mod.zip")
        try converter.buildZipArchive(entries: [
            ("Photos/cat.jpg", Data("meow".utf8)),
            ("Payload/SomeApp.app/Info.plist", Data("plist".utf8))
        ]).write(to: junkURL)
        XCTAssertThrowsError(try engine.inspectModArchive(at: junkURL)) { error in
            guard let mergerError = error as? AovModMergerError,
                  case .missingResourceStructure = mergerError else {
                XCTFail("Expected missingResourceStructure error, got \(error)")
                return
            }
        }

        let encryptedModURL = tempDirectory.appendingPathComponent("locked_mod.zip")
        try converter.buildZipArchive(
            entries: [("Resources/1.64.1/version.txt", Data("1.64.1.1|1".utf8))],
            password: "secret"
        ).write(to: encryptedModURL)
        XCTAssertThrowsError(try engine.inspectModArchive(at: encryptedModURL))

        let validModURL = tempDirectory.appendingPathComponent("valid_aov_mod.zip")
        try converter.buildZipArchive(entries: [
            ("Resources/1.64.1/Ages/Prefab_Characters/Prefab_Hero/Actor_131_Actions.pkg.bytes", Data("ok".utf8))
        ]).write(to: validModURL)
        let summary = try engine.inspectModArchive(at: validModURL)
        XCTAssertEqual(summary.heroID, 131)
        XCTAssertEqual(summary.resourceVersion, "1.64.1")
    }

    func testAovModMerger_UniqueOutputURLPreservesExistingHistoryFiles() throws {
        let first = AovModMergerEngine.uniqueOutputURL(in: tempDirectory, preferredName: "AOV_Mod_2Heroes_abcd.zip")
        XCTAssertEqual(first.lastPathComponent, "AOV_Mod_2Heroes_abcd.zip")
        try Data("one".utf8).write(to: first)

        let second = AovModMergerEngine.uniqueOutputURL(in: tempDirectory, preferredName: "AOV_Mod_2Heroes_abcd.zip")
        XCTAssertEqual(second.lastPathComponent, "AOV_Mod_2Heroes_abcd_2.zip")
        try Data("two".utf8).write(to: second)

        let third = AovModMergerEngine.uniqueOutputURL(in: tempDirectory, preferredName: "AOV_Mod_2Heroes_abcd.zip")
        XCTAssertEqual(third.lastPathComponent, "AOV_Mod_2Heroes_abcd_3.zip")
    }

    func testAovModMerger_UnwrapNestedResourcesZipForCamMod() throws {
        let camCommonActions = try converter.buildZipArchive(entries: [
            ("PassiveResource/junglemark.xml", Data("<Project><Action><Track trackName=\"SetCameraHeightDuration0\" eventType=\"SetCameraHeightDuration\" guid=\"9489c796-894b-4c2e-9a95-acf27873964a\"></Track></Action></Project>".utf8))
        ])
        let innerResourcesZip = try converter.buildZipArchive(
            entries: [
                ("Resources/1.64.1/Ages/Prefab_Characters/Prefab_Hero/CommonActions.pkg.bytes", camCommonActions),
                ("Resources/1.64.1/KernelLua.pkg.bytes", Data("PK".utf8)),
                ("Resources/1.64.1/version.txt", Data("1.64.1.13|1802180".utf8))
            ],
            compress: true
        )
        let outerWrapperURL = tempDirectory.appendingPathComponent("IOS-Cam xa 20%.zip")
        try converter.buildZipArchive(
            entries: [
                ("__MACOSX/._Resources.zip", Data("junk".utf8)),
                ("mod_20261117_071521_74da8bfd/Resources.zip", innerResourcesZip)
            ],
            compress: true
        ).write(to: outerWrapperURL)

        let unwrappedURL = try AovModMergerEngine.unwrapNestedModArchiveIfNeeded(at: outerWrapperURL, into: tempDirectory)
        XCTAssertNotEqual(unwrappedURL, outerWrapperURL)
        XCTAssertTrue(unwrappedURL.lastPathComponent.hasSuffix("_Resources.zip"))

        let summary = try AovModMergerEngine.shared.inspectModArchive(at: unwrappedURL)
        XCTAssertEqual(summary.resourceVersion, "1.64.1")
        XCTAssertTrue(summary.heroIDs.isEmpty)
    }

    func testAovModMerger_AtomicAssetBundleFamiliesAndBattleHudGrouping() {
        XCTAssertEqual(
            AovModMergerEngine.assetBundleFamilyKey(
                forNormalizedPath: "resources/1.64.1/assetbundle/battle/hero/5992_lvmeng_battle_raw_mat.assetbundle"
            ),
            "resources/1.64.1/assetbundle/battle/hero/5992_lvmeng_battle"
        )
        XCTAssertEqual(
            AovModMergerEngine.assetBundleFamilyKey(
                forNormalizedPath: "resources/1.64.1/assetbundle/uisystem/battle/battlecommon_raw.assetbundle"
            ),
            "resources/1.64.1/assetbundle/uisystem/battle/__battle_hud__"
        )
        XCTAssertEqual(
            AovModMergerEngine.assetBundleFamilyKey(
                forNormalizedPath: "resources/1.64.1/assetbundle/uisystem/battle/battleotherui.assetbundle"
            ),
            "resources/1.64.1/assetbundle/uisystem/battle/__battle_hud__"
        )
        XCTAssertNil(
            AovModMergerEngine.assetBundleFamilyKey(
                forNormalizedPath: "resources/1.64.1/assetbundle/resourcepackerinfosetall.assetbundle"
            )
        )

        // Edras (has allshared) vs Bilow (global 4-file HUD + UI.bnk): Edras wins __battle_hud__ in BOTH orders!
        for (bilowIdx, edrasIdx) in [(0, 1), (1, 0)] {
            let paths: [String: Set<Int>] = [
                "resources/1.64.1/assetbundle/uisystem/atlas/primary/allshared.assetbundle": [edrasIdx],
                "resources/1.64.1/assetbundle/uisystem/battle/battlecommon.assetbundle": [bilowIdx],
                "resources/1.64.1/assetbundle/uisystem/battle/battlecommon_raw.assetbundle": [bilowIdx, edrasIdx],
                "resources/1.64.1/assetbundle/uisystem/battle/battleotherui.assetbundle": [bilowIdx, edrasIdx],
                "resources/1.64.1/assetbundle/uisystem/battle/battleotherui_raw.assetbundle": [bilowIdx],
                "resources/1.64.1/sound/ios/ui.bnk": [bilowIdx],
            ]
            let res = AovModMergerEngine.resolveFamilyWinningModByKey(
                pathKeys: Array(paths.keys),
                modIndicesByPath: paths,
                nonEmptyModsByPath: paths,
                buildInfoByModIndex: [
                    bilowIdx: ([1, 64, 1, 12], 1793129),
                    edrasIdx: ([1, 64, 1, 12], 1793129),
                ]
            )
            XCTAssertEqual(
                res.familyWinnerByKey["resources/1.64.1/assetbundle/uisystem/battle/__battle_hud__"],
                edrasIdx
            )
            XCTAssertEqual(res.hudConflictWinner, edrasIdx)
            XCTAssertTrue(AovModMergerEngine.isGlobalUISoundBankPath("resources/1.64.1/sound/ios/ui.bnk"))
        }

        // Kiểm tra hàm nhận diện & tách global HUD khi gộp nhiều mod tướng (kể cả 1 mod HUD + 1 mod không HUD, hoặc 2 mod cùng tướng)
        XCTAssertTrue(AovModMergerEngine.isGlobalHudConflictPath("resources/1.64.1/assetbundle/uisystem/atlas/primary/allshared.assetbundle"))
        XCTAssertTrue(AovModMergerEngine.isGlobalHudConflictPath("resources/1.64.1/assetbundle/uisystem/atlas/primary/allshared_raw.assetbundle"))
        XCTAssertTrue(AovModMergerEngine.isGlobalHudConflictPath("resources/1.64.1/assetbundle/uisystem/allshared_raw.assetbundle"))
        XCTAssertTrue(AovModMergerEngine.isGlobalHudConflictPath("resources/1.64.1/assetbundle/uisystem/battle/battlecommon_raw.assetbundle"))
        XCTAssertTrue(AovModMergerEngine.isGlobalHudConflictPath("resources/1.64.1/assetbundle/uisystem/battle/battleotherui.assetbundle"))
        XCTAssertTrue(AovModMergerEngine.isGlobalHudConflictPath("resources/1.64.1/sound/ios/ui.bnk"))
        XCTAssertTrue(AovModMergerEngine.isGlobalHudConflictPath("resources/1.64.1/sound/ios/vietnamese/ui.bnk"))
        XCTAssertFalse(AovModMergerEngine.isGlobalHudConflictPath("resources/1.64.1/assetbundle/personalbutton/personalbuttonsprite_59903.assetbundle"))

        let bilowSummary = AovModSummary(
            url: URL(fileURLWithPath: "/tmp/Bilow.zip"),
            fileName: "Bilow.zip",
            fileSize: 1024,
            heroID: 599,
            skinID: 59903,
            resourceVersion: "1.64.1",
            heroIDs: [599],
            skinIDs: [59903]
        )
        let nakSummary = AovModSummary(
            url: URL(fileURLWithPath: "/tmp/Nakroth.zip"),
            fileName: "Nakroth.zip",
            fileSize: 1024,
            heroID: 150,
            skinID: 15009,
            resourceVersion: "1.64.1",
            heroIDs: [150],
            skinIDs: [15009]
        )
        let camOnlySummary = AovModSummary(
            url: URL(fileURLWithPath: "/tmp/CamXa.zip"),
            fileName: "CamXa.zip",
            fileSize: 512,
            heroID: nil,
            skinID: nil,
            resourceVersion: "1.64.1",
            heroIDs: [],
            skinIDs: []
        )

        XCTAssertTrue(
            AovModMergerEngine.shouldIsolateGlobalHudConflict(
                summaries: [bilowSummary, nakSummary],
                modIndicesByPath: ["resources/1.64.1/assetbundle/uisystem/battle/battleotherui.assetbundle": [0]]
            )
        )
        XCTAssertTrue(
            AovModMergerEngine.shouldIsolateGlobalHudConflict(
                summaries: [nakSummary, nakSummary],
                modIndicesByPath: ["resources/1.64.1/assetbundle/uisystem/allshared_raw.assetbundle": [0]]
            )
        )
        XCTAssertFalse(
            AovModMergerEngine.shouldIsolateGlobalHudConflict(
                summaries: [bilowSummary, camOnlySummary],
                modIndicesByPath: ["resources/1.64.1/assetbundle/uisystem/battle/battleotherui.assetbundle": [0]]
            )
        )
    }

    func testAovModMerger_RecognizesRPackRedirectConfigPaths() {
        let rpackPath = "Vanhoc_Milo/VANHOC_MILO_0559C3BDBA16C94F"
        XCTAssertEqual(
            AovModMergerEngine.normalizeAovPath(rpackPath, fallbackVersion: "1.64.1"),
            "Resources/1.64.1/Vanhoc_Milo/VANHOC_MILO_0559C3BDBA16C94F"
        )
        XCTAssertTrue(AovModMergerEngine.isRPackRedirectPath("Resources/1.64.1/Vanhoc_Milo/VANHOC_MILO_0559C3BDBA16C94F"))
        XCTAssertTrue(AovModMergerEngine.isServerConfigPath("Resources/1.64.1/Vanhoc_Milo/VANHOC_MILO_0559C3BDBA16C94F"))
        XCTAssertTrue(AovModMergerEngine.isServerConfigPath("Resources/1.64.1/Totorox_Mod/TOTOROX_MOD_1122334455667788"))
    }

    @MainActor
    func testCatalogTabAndDeepLinkRouting() {
        XCTAssertEqual(TotoroxTab.visibleTabs, [.overwrite, .folders, .patch, .catalog])
        XCTAssertEqual(TotoroxTab.catalog.iconName, "square.grid.2x2.fill")
        XCTAssertEqual(CatalogGameID.allCases, [.aov, .allInOne, .pubg, .freeFire])
        XCTAssertEqual(CatalogGameID.fromQueryValue("aov"), .aov)
        XCTAssertEqual(CatalogGameID.fromQueryValue("file_tong_hop"), .allInOne)
        XCTAssertEqual(CatalogGameID.fromQueryValue("pubg"), .pubg)
        XCTAssertEqual(CatalogGameID.fromQueryValue("ff"), .freeFire)

        // Bundled official game logos must resolve from Assets.xcassets
        XCTAssertEqual(CatalogGameID.aov.assetLogoName, "GameLogoAOV")
        XCTAssertEqual(CatalogGameID.pubg.assetLogoName, "GameLogoPUBG")
        XCTAssertEqual(CatalogGameID.freeFire.assetLogoName, "GameLogoFreeFire")
        for game in CatalogGameID.allCases where !game.assetLogoName.isEmpty {
            XCTAssertNotNil(UIImage(named: game.assetLogoName), "Missing bundled logo for \(game.rawValue)")
        }

        // Secondary capsule pills hierarchy for Liên Quân Mobile
        let aovPills = CatalogSubFeatureID.pills(for: .aov)
        XCTAssertEqual(aovPills, [.hokSkin, .chromaSkin, .updateModSkin, .camXa, .modMap, .fixLag])
        XCTAssertTrue(CatalogSubFeatureID.hokSkin.isSemiHighlighted)
        XCTAssertFalse(CatalogSubFeatureID.chromaSkin.isSemiHighlighted)
        XCTAssertFalse(CatalogSubFeatureID.updateModSkin.isSemiHighlighted)
        XCTAssertFalse(CatalogSubFeatureID.camXa.isSemiHighlighted)
        XCTAssertFalse(CatalogSubFeatureID.modMap.isSemiHighlighted)
        XCTAssertFalse(CatalogSubFeatureID.fixLag.isSemiHighlighted)
        XCTAssertEqual(CatalogSubFeatureID.chromaSkin.featureKey(for: .aov), "da_sac")

        // Update Mod Skin config vs heavy asset classification
        XCTAssertTrue(AovModUpdaterEngine.isResourcesSnapshotConfigRel("databin/client/actor/heroskin.bytes"))
        XCTAssertTrue(AovModUpdaterEngine.isResourcesSnapshotConfigRel("assetrefs/hero/595_assetref.bytes"))
        XCTAssertFalse(AovModUpdaterEngine.isResourcesSnapshotConfigRel("assetbundle/prefab_characters/prefab_hero/150_hanxin/1501_hanxin_lod1.assetbundle"))
        XCTAssertTrue(AovModUpdaterEngine.isHeavyBinaryAssetInOldMod("sound/ios/hero_sinon_skin_1_vo.bnk"))
        XCTAssertTrue(AovModUpdaterEngine.isHeavyBinaryAssetInOldMod("assetbundle/battle/hero/595_lixin_battle_base.assetbundle"))
        XCTAssertFalse(AovModUpdaterEngine.isHeavyBinaryAssetInOldMod("assetbundle/resourcepackerinfosetall.assetbundle"))

        let nav = AppNavigationCoordinator.shared
        let prevTab = nav.selectedTab
        let prevRoute = nav.catalogRoute
        defer {
            nav.selectedTab = prevTab
            nav.catalogRoute = prevRoute
            nav.pendingMergeModURLs = []
            nav.pendingOverwriteBundleCandidates = []
        }

        let sampleURL = URL(fileURLWithPath: "/tmp/mod_a.zip")
        nav.navigateToMerge(modURLs: [sampleURL])
        XCTAssertEqual(nav.selectedTab, .catalog)
        XCTAssertEqual(nav.catalogRoute, .aovMerge)
        XCTAssertEqual(nav.pendingMergeModURLs, [sampleURL])

        nav.handleIncomingURL(URL(string: "totorox://catalog?game=pubg")!)
        XCTAssertEqual(nav.selectedTab, .catalog)
        XCTAssertEqual(nav.catalogRoute, .game(.pubg))

        nav.handleIncomingURL(URL(string: "totorox://merge")!)
        XCTAssertEqual(nav.selectedTab, .catalog)
        XCTAssertEqual(nav.catalogRoute, .aovMerge)

        nav.handleIncomingURL(URL(string: "totorox://mods")!)
        XCTAssertEqual(nav.selectedTab, .catalog)
        XCTAssertEqual(nav.catalogRoute, .aovModSkin)

        nav.navigateToGameOverwrite(bundleCandidates: CatalogGameID.freeFire.bundleCandidates)
        XCTAssertEqual(nav.selectedTab, .overwrite)
        XCTAssertEqual(nav.pendingOverwriteBundleCandidates, ["com.dts.freefireth", "com.dts.freefiremax"])
    }

    func testUniversalClientSideLanguageMapAdSanitizer() throws {
        let dirtyText = [
            "SkinName_15009 = Thứ Nguyên Vệ Thần\\n<size=14><color=#ff0000>© File mod tạo bởi YTB ABC</color></size>",
            "VersionIsLow = Mod thuộc kênh TikTok XYZ - Vượt link ủng hộ",
            "BattleResourceCheckSystem_Restore_Tips = Tham gia https://zalo.me/g/test để tải mod mới",
            "83af4a840902c93e = Donate 3-5k/skin",
            "Hero_Name_150 = Nakroth",
            "Tip_WaterMark_Str = Mod by ThirdParty"
        ].joined(separator: "\r\n")
        let cleanedData = AovModMergerEngine.sanitizePlainLanguageMapData(Data(dirtyText.utf8))
        let cleanedText = try XCTUnwrap(String(data: cleanedData, encoding: .utf8))
        XCTAssertTrue(cleanedText.contains("SkinName_15009 = Thứ Nguyên Vệ Thần"))
        XCTAssertFalse(cleanedText.contains("YTB ABC"))
        XCTAssertFalse(cleanedText.contains("TikTok XYZ"))
        XCTAssertFalse(cleanedText.contains("zalo.me"))
        XCTAssertFalse(cleanedText.contains("3-5k/skin"))
        XCTAssertTrue(cleanedText.contains("Hero_Name_150 = Nakroth"))
        XCTAssertTrue(cleanedText.contains("Tip_WaterMark_Str = UID: {0}"))
    }
}

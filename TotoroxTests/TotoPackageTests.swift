import CryptoKit
import Foundation
import XCTest
@testable import Totorox

final class TotoPackageTests: XCTestCase {
    private var tempDir: URL!

    // Test vector constants from toto_v1/testvectors/VECTORS.md (test-only; never used in production app)
    private let vectorMasterKey = Data(0..<32)
    private let vectorUUIDAB = TotoPackageTests.dataFromHex("112233445566778899aabbccddeeff00")
    private let vectorNonceAB = TotoPackageTests.dataFromHex("a1b2c3d4")
    private let vectorEdPub = TotoPackageTests.dataFromHex("cd14b37f956e953194ff7fb73b3d81dcc561d61a7538094b7c3e1a643ee5f3aa")

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TotoPackageTests_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let dir = tempDir {
            try? FileManager.default.removeItem(at: dir)
        }
        try super.tearDownWithError()
    }

    // MARK: - Helpers

    private static func dataFromHex(_ hex: String) -> Data {
        var out = Data(capacity: hex.count / 2)
        var i = hex.startIndex
        while i < hex.endIndex {
            let next = hex.index(i, offsetBy: 2)
            out.append(UInt8(hex[i..<next], radix: 16)!)
            i = next
        }
        return out
    }

    private func testVectorsDirectory() throws -> URL {
        let bundle = Bundle(for: Self.self)
        if let expectedURL = bundle.url(forResource: "expected", withExtension: "json", subdirectory: "testvectors") {
            return expectedURL.deletingLastPathComponent()
        }
        if let expectedURL = bundle.url(forResource: "expected", withExtension: "json") {
            return expectedURL.deletingLastPathComponent()
        }
        // Fallback when running from Xcode on macOS with source tree mounted
        var cur = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<5 {
            let candidate = cur.appendingPathComponent("toto_v1/testvectors")
            if FileManager.default.fileExists(atPath: candidate.appendingPathComponent("expected.json").path) {
                return candidate
            }
            cur.deleteLastPathComponent()
        }
        XCTFail("Could not locate testvectors/expected.json in test bundle or source tree")
        throw TotoError(.badManifest, "missing testvectors")
    }

    private struct ExpectedEntry: Decodable {
        let stage: String
        let code: String?
    }

    private func assertTotoErrorCode(_ expectedCode: String, _ file: String, _ block: () throws -> Void) {
        do {
            try block()
            XCTFail("\(file): expected TotoError(\(expectedCode)), but succeeded")
        } catch let err as TotoError {
            XCTAssertEqual(err.code, expectedCode, "\(file): actual code '\(err.code)' != expected '\(expectedCode)' (\(err.message))")
        } catch {
            XCTFail("\(file): expected TotoError(\(expectedCode)), got \(error)")
        }
    }

    private func snapshotTree(at root: URL) throws -> [String: Data] {
        let fm = FileManager.default
        var out: [String: Data] = [:]
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return out
        }
        let basePath = root.standardizedFileURL.path
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.isDirectoryKey])
            if values.isDirectory == true { continue }
            let fullPath = url.standardizedFileURL.path
            let rel = String(fullPath.dropFirst(basePath.count + 1))
            out[rel] = try Data(contentsOf: url)
        }
        return out
    }

    // MARK: - Primitives & Embedded Public Key

    func testDefaultEmbeddedPublicKeyIsValid32Bytes() {
        XCTAssertEqual(TotoConstants.defaultTrustedPublicKeys.count, 1)
        XCTAssertEqual(TotoConstants.defaultTrustedPublicKeys.first?.count, 32)
    }

    func testPrimitivesMatchVectorsMD() throws {
        // CRC-64/WE("123456789") == 0x62EC59E3F1A4F00A
        XCTAssertEqual(TotoPrimitives.crc64WE(Data("123456789".utf8)), 0x62EC59E3F1A4F00A)

        // HKDF-SHA256 chunk key
        let ck = TotoPrimitives.deriveChunkKey(masterKey: vectorMasterKey, packageUUID: vectorUUIDAB)
        let ckHex = ck.withUnsafeBytes { Data($0).map { String(format: "%02x", $0) }.joined() }
        XCTAssertEqual(ckHex, "152ee0ff14bf141e90afa6d3e828e330153fe2552914543960027388fe709c79")

        // Nonce & AAD
        let nonceHex = TotoPrimitives.chunkNonce(noncePrefix: vectorNonceAB, chunkIndex: 0)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(nonceHex, "a1b2c3d40000000000000000")

        let aadHex = TotoPrimitives.chunkAAD(packageUUID: vectorUUIDAB, chunkIndex: 0, isLast: true)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(aadHex, "544f544f31112233445566778899aabbccddeeff00000000000000000001")

        // Decrypt known vector B chunk 0 (ciphertext || tag, NO combined 12-byte nonce prefix)
        let ct0 = Self.dataFromHex("8a44652d9879cadbb4bb2f001d9003384793990fa1a27ed86fb7334614")
        let plain = try TotoPrimitives.decryptChunk(
            chunkKey: ck,
            noncePrefix: vectorNonceAB,
            packageUUID: vectorUUIDAB,
            chunkIndex: 0,
            isLast: true,
            blob: ct0
        )
        XCTAssertEqual(plain, Data("HELLO_TOTO_V1".utf8))
    }

    // MARK: - Conformance against all 22 testvectors/expected.json

    func testAll22ExpectedJsonVectors() throws {
        let dir = try testVectorsDirectory()
        let expectedData = try Data(contentsOf: dir.appendingPathComponent("expected.json"))
        let expected = try JSONDecoder().decode([String: ExpectedEntry].self, from: expectedData)
        XCTAssertEqual(expected.count, 22, "expected.json must cover 3 valid + 19 negative vectors")

        for (name, exp) in expected.sorted(by: { $0.key < $1.key }) {
            let pkgURL = dir.appendingPathComponent(name)
            XCTAssertTrue(FileManager.default.fileExists(atPath: pkgURL.path), "Missing vector file \(name)")

            if exp.stage == "open" {
                let code = try XCTUnwrap(exp.code, "\(name) missing expected error code")
                assertTotoErrorCode(code, name) {
                    _ = try TotoReader.open(url: pkgURL, key: vectorMasterKey, trustedPublicKeys: [vectorEdPub])
                }
                continue
            }

            let reader = try TotoReader.open(url: pkgURL, key: vectorMasterKey, trustedPublicKeys: [vectorEdPub])
            defer { reader.close() }

            let staging = tempDir.appendingPathComponent("out_\(name)")
            switch exp.stage {
            case "ok":
                _ = try reader.extract(to: staging)
            case "extract":
                let code = try XCTUnwrap(exp.code, "\(name) missing expected error code")
                assertTotoErrorCode(code, name) {
                    _ = try reader.extract(to: staging)
                }
            case "policy":
                let code = try XCTUnwrap(exp.code, "\(name) missing expected error code")
                assertTotoErrorCode(code, name) {
                    _ = try TotoPolicy.check(
                        reader: reader,
                        targetBundleID: "com.example.app",
                        allowedBundleIDs: ["com.example.app"]
                    )
                }
            default:
                XCTFail("Unknown stage '\(exp.stage)' in expected.json for \(name)")
            }
        }
    }

    // MARK: - RoundTrips, Validation & Policy

    func testFullVectorExtractedContentsMatchExpected() throws {
        let dir = try testVectorsDirectory()
        let fullURL = dir.appendingPathComponent("v1_full.toto")
        let reader = try TotoReader.open(url: fullURL, key: vectorMasterKey, trustedPublicKeys: [vectorEdPub])
        defer { reader.close() }

        XCTAssertTrue(reader.trusted)
        XCTAssertEqual(reader.header.totalChunks, 3)

        let outDir = tempDir.appendingPathComponent("full_out")
        let res = try reader.extract(to: outDir)
        XCTAssertEqual(res.deletes, ["old/stale.bin"])

        let tree = try snapshotTree(at: outDir)
        let big = Data((0..<150_000).map { UInt8(($0 * 7 + 3) % 256) })
        XCTAssertEqual(tree["Mods/hello.txt"], Data("HELLO_TOTO_V1".utf8))
        XCTAssertEqual(tree["Mods/big.bin"], big)
        XCTAssertEqual(tree["Mods/empty.dat"], Data())
        XCTAssertEqual(tree.count, 3)
    }

    func testWrongKeyAndMissingKey() throws {
        let dir = try testVectorsDirectory()
        let encURL = dir.appendingPathComponent("v1_encrypted.toto")

        let rWrong = try TotoReader.open(url: encURL, key: Data(repeating: 0, count: 32), trustedPublicKeys: [])
        defer { rWrong.close() }
        assertTotoErrorCode("auth_failed", "wrong_key") {
            _ = try rWrong.extract(to: tempDir.appendingPathComponent("wrong_k"))
        }

        let rMissing = try TotoReader.open(url: encURL, key: nil, trustedPublicKeys: [])
        defer { rMissing.close() }
        assertTotoErrorCode("key_required", "missing_key") {
            _ = try rMissing.extract(to: tempDir.appendingPathComponent("missing_k"))
        }
    }

    func testValidationGuardsNFDAndDuplicateJSONKeys() throws {
        // NFD decomposed path must be rejected even though Swift String == matches NFC
        assertTotoErrorCode("bad_path", "nfd") {
            _ = try TotoValidator.validateRelativePath("e\u{0301}")
        }
        XCTAssertEqual(try TotoValidator.validateRelativePath("ti\u{1EBF}ng_vi\u{1EC7}t/file.bin"), "ti\u{1EBF}ng_vi\u{1EC7}t/file.bin")

        // Duplicate JSON keys must be rejected
        assertTotoErrorCode("bad_toc", "dup_json_key") {
            _ = try TotoValidator.parseTOC(Data("{\"entries\":[],\"entries\":[]}".utf8))
        }
        // NaN must be rejected
        assertTotoErrorCode("bad_toc", "nan_json") {
            _ = try TotoValidator.parseTOC(Data("{\"entries\":NaN}".utf8))
        }
    }

    // MARK: - Installer (Option B+: Spec Section 10 + ContainerStore Grant)

    func testInstallerAppliesAndRecoversOnCrashAndKill() throws {
        let dir = try testVectorsDirectory()
        let fullURL = dir.appendingPathComponent("v1_full.toto")

        func makeContainer() throws -> (root: URL, work: URL) {
            let root = tempDir.appendingPathComponent("container_\(UUID().uuidString)")
            let work = tempDir.appendingPathComponent("work_\(UUID().uuidString)")
            let fm = FileManager.default
            try fm.createDirectory(at: root.appendingPathComponent("Documents/Mods"), withIntermediateDirectories: true)
            try fm.createDirectory(at: root.appendingPathComponent("Documents/old"), withIntermediateDirectories: true)
            try Data("ORIGINAL".utf8).write(to: root.appendingPathComponent("Documents/Mods/hello.txt"))
            try Data("KEEP".utf8).write(to: root.appendingPathComponent("Documents/Mods/keep.txt"))
            try Data("STALE".utf8).write(to: root.appendingPathComponent("Documents/old/stale.bin"))
            return (root, work)
        }

        // 1. Clean install via ContainerStore-style grantor callback
        let (root1, work1) = try makeContainer()
        var grantedPaths: [(String, Bool)] = []
        let mockGrant: TotoContainerAccessGrantor = { path, write in
            grantedPaths.append((path, write))
            return 1
        }
        let r1 = try TotoReader.open(url: fullURL, key: vectorMasterKey, trustedPublicKeys: [vectorEdPub])
        defer { r1.close() }
        try TotoInstaller.install(reader: r1, destRoot: root1, workDir: work1, grantAccess: mockGrant)
        XCTAssertTrue(grantedPaths.contains { $0.0 == root1.standardizedFileURL.path && $0.1 == true })

        let snap1 = try snapshotTree(at: root1)
        XCTAssertEqual(snap1["Documents/Mods/hello.txt"], Data("HELLO_TOTO_V1".utf8))
        XCTAssertEqual(snap1["Documents/Mods/keep.txt"], Data("KEEP".utf8))
        XCTAssertNil(snap1["Documents/old/stale.bin"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: work1.appendingPathComponent("install_journal.json").path))

        // 2. Crash on 2nd file move rolls back identically to before snapshot
        let (root2, work2) = try makeContainer()
        let before2 = try snapshotTree(at: root2)
        var moveCount = 0
        let flakyMove: TotoFileMover = { src, dst in
            moveCount += 1
            if moveCount == 2 {
                throw NSError(domain: "TestCrash", code: 99)
            }
            try TotoInstaller.defaultMoveFile(src, dst)
        }
        let r2 = try TotoReader.open(url: fullURL, key: vectorMasterKey, trustedPublicKeys: [vectorEdPub])
        defer { r2.close() }
        XCTAssertThrowsError(try TotoInstaller.install(reader: r2, destRoot: root2, workDir: work2, grantAccess: mockGrant, moveFile: flakyMove))
        XCTAssertEqual(try snapshotTree(at: root2), before2)
        XCTAssertEqual(try TotoInstaller.recover(workDir: work2, grantAccess: mockGrant), .none)
    }
}

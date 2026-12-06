import Foundation
import XCTest
@testable import Totorox

final class TotoSafetyTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TotoSafetyTests_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let dir = tempDir {
            try? FileManager.default.removeItem(at: dir)
        }
        try super.tearDownWithError()
    }

    private func testVectorsDirectory() throws -> URL {
        let bundle = Bundle(for: Self.self)
        if let expectedURL = bundle.url(forResource: "expected", withExtension: "json", subdirectory: "testvectors") {
            return expectedURL.deletingLastPathComponent()
        }
        if let expectedURL = bundle.url(forResource: "expected", withExtension: "json") {
            return expectedURL.deletingLastPathComponent()
        }
        var cur = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<5 {
            let candidate = cur.appendingPathComponent("toto_v1/testvectors")
            if FileManager.default.fileExists(atPath: candidate.appendingPathComponent("expected.json").path) {
                return candidate
            }
            cur.deleteLastPathComponent()
        }
        XCTFail("Could not locate testvectors/expected.json")
        throw TotoError(.badManifest, "missing testvectors")
    }

    private func assertThrowsTotoError(_ expected: TotoErrorCode, _ block: () throws -> Void) {
        do {
            try block()
            XCTFail("Expected TotoError.\(expected.rawValue), succeeded")
        } catch let err as TotoError {
            XCTAssertEqual(err.errorCode, expected, "Got \(err.code) (\(err.message))")
        } catch {
            XCTFail("Expected TotoError.\(expected.rawValue), got \(error)")
        }
    }

    // MARK: - P3.A: Overflow-safe expectedSize in TotoReader.open

    func testPayloadStoredLenOverflowThrowsSizeMismatchWithoutCrash() throws {
        let dir = try testVectorsDirectory()
        let plainData = try Data(contentsOf: dir.appendingPathComponent("v1_plain.toto"))
        XCTAssertGreaterThanOrEqual(plainData.count, 72)

        for badLen in [UInt64.max, UInt64.max - 100] {
            var mutated = plainData
            var leLen = badLen.littleEndian
            Swift.withUnsafeBytes(of: &leLen) { bytes in
                mutated.replaceSubrange(0x38..<0x40, with: bytes)
            }
            let crc = TotoPrimitives.crc64WE(Data(mutated[0..<64]))
            var leCRC = crc.littleEndian
            Swift.withUnsafeBytes(of: &leCRC) { bytes in
                mutated.replaceSubrange(0x40..<0x48, with: bytes)
            }

            let tmpFile = tempDir.appendingPathComponent("overflow_\(badLen).toto")
            try mutated.write(to: tmpFile)

            assertThrowsTotoError(.sizeMismatch) {
                _ = try TotoReader.open(url: tmpFile)
            }
        }
    }

    // MARK: - P3.E: Symlink rejection in TotoValidator.safeJoin

    func testSafeJoinRejectsSymlinkComponentAndAllowsNormalPaths() throws {
        let fm = FileManager.default
        let base = tempDir.appendingPathComponent("container")
        let outside = tempDir.appendingPathComponent("outside")
        try fm.createDirectory(at: base.appendingPathComponent("Normal/sub"), withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("secret".utf8).write(to: outside.appendingPathComponent("escape.txt"))

        // 1. Directory symlink at intermediate segment
        let symDir = base.appendingPathComponent("LinkedMods")
        try fm.createSymbolicLink(at: symDir, withDestinationURL: outside)
        assertThrowsTotoError(.badPath) {
            _ = try TotoValidator.safeJoin(base: base, relativePath: "LinkedMods/escape.txt")
        }
        assertThrowsTotoError(.badPath) {
            _ = try TotoValidator.safeJoin(base: base, relativePath: "LinkedMods")
        }

        // 2. File symlink at leaf segment
        let symLeaf = base.appendingPathComponent("Normal/leaf_link.txt")
        try fm.createSymbolicLink(at: symLeaf, withDestinationURL: outside.appendingPathComponent("escape.txt"))
        assertThrowsTotoError(.badPath) {
            _ = try TotoValidator.safeJoin(base: base, relativePath: "Normal/leaf_link.txt")
        }

        // 3. Normal existing & non-existing nested paths still succeed
        let normalExisting = try TotoValidator.safeJoin(base: base, relativePath: "Normal/sub")
        XCTAssertEqual(normalExisting.lastPathComponent, "sub")
        let normalNew = try TotoValidator.safeJoin(base: base, relativePath: "Normal/sub/new_mod.bin")
        XCTAssertEqual(normalNew.lastPathComponent, "new_mod.bin")
        let deepNonExistent = try TotoValidator.safeJoin(base: base, relativePath: "UncreatedDir/NestedDir/new_mod.bin")
        XCTAssertTrue(deepNonExistent.path.hasSuffix("/UncreatedDir/NestedDir/new_mod.bin"))
    }

    func testSafeJoinNormalizesEquivalentAliasBasesConsistently() throws {
        let fm = FileManager.default
        let realBase = tempDir.appendingPathComponent("real_base", isDirectory: true)
        let aliasBase = tempDir.appendingPathComponent("alias_base", isDirectory: true)
        try fm.createDirectory(at: realBase, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: aliasBase, withDestinationURL: realBase)

        let joinedFromReal = try TotoValidator.safeJoin(base: realBase, relativePath: "FutureDir/mod_asset.bin")
        let joinedFromAlias = try TotoValidator.safeJoin(base: aliasBase, relativePath: "FutureDir/mod_asset.bin")
        XCTAssertEqual(joinedFromReal.path, joinedFromAlias.path)
    }
}

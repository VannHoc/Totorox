import CryptoKit
import Foundation
import XCTest
@testable import Totorox

final class TotoInstallerTests: XCTestCase {
    private var tempDir: URL!

    // Vector B/C public test constants from toto_v1/testvectors/VECTORS.md
    private let vectorMasterKey = Data(0..<32)
    private let vectorEdPub = TotoInstallerTests.dataFromHex("cd14b37f956e953194ff7fb73b3d81dcc561d61a7538094b7c3e1a643ee5f3aa")

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TotoInstallerTests_\(UUID().uuidString)")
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

    private func appendUInt16LE(_ v: UInt16, to d: inout Data) {
        var le = v.littleEndian
        Swift.withUnsafeBytes(of: &le) { d.append(contentsOf: $0) }
    }

    private func appendUInt32LE(_ v: UInt32, to d: inout Data) {
        var le = v.littleEndian
        Swift.withUnsafeBytes(of: &le) { d.append(contentsOf: $0) }
    }

    private func appendUInt64LE(_ v: UInt64, to d: inout Data) {
        var le = v.littleEndian
        Swift.withUnsafeBytes(of: &le) { d.append(contentsOf: $0) }
    }

    private struct EncManifest: Encodable {
        struct Meta: Encodable { let name: String; let author: String; let created_at: String }
        struct Target: Encodable {
            let bundle_ids: [String]
            let root_anchor: String
            let install_mode: String
            let replace_dirs: [String]
            let backup_before_write: Bool
        }
        struct Security: Encodable { let cipher: String }
        let format: String
        let version: Int
        let meta: Meta
        let target: Target
        let security: Security
    }

    private struct EncPutEntry: Encodable {
        let path: String
        let op: String
        let compression: String
        let offset: UInt64
        let raw_size: UInt64
        let stored_size: UInt64
        let sha256: String
    }

    private struct EncOtherEntry: Encodable {
        let path: String
        let op: String
    }

    private enum EncTOCItem: Encodable {
        case put(EncPutEntry)
        case other(EncOtherEntry)

        func encode(to encoder: Encoder) throws {
            switch self {
            case .put(let e): try e.encode(to: encoder)
            case .other(let e): try e.encode(to: encoder)
            }
        }
    }

    private struct EncTOC: Encodable { let entries: [EncTOCItem] }

    private func writeUnsignedPlainToto(
        to url: URL,
        bundleIDs: [String] = ["com.example.app"],
        rootAnchor: TotoRootAnchor = .documents,
        installMode: TotoInstallMode = .mergeOverwrite,
        replaceDirs: [String] = [],
        puts: [(path: String, data: Data)] = [],
        mkdirs: [String] = [],
        deletes: [String] = []
    ) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]

        let manifestObj = EncManifest(
            format: "toto",
            version: 1,
            meta: .init(name: "TestPkg", author: "Totorox", created_at: "2026-12-06T00:00:00Z"),
            target: .init(
                bundle_ids: bundleIDs,
                root_anchor: rootAnchor.rawValue,
                install_mode: installMode.rawValue,
                replace_dirs: replaceDirs,
                backup_before_write: true
            ),
            security: .init(cipher: "none")
        )
        let manifestData = try encoder.encode(manifestObj)

        var tocItems: [EncTOCItem] = []
        var payload = Data()
        for dir in mkdirs {
            tocItems.append(.other(.init(path: dir, op: "mkdir")))
        }
        for p in puts {
            let offset = UInt64(payload.count)
            let digest = SHA256.hash(data: p.data).map { String(format: "%02x", $0) }.joined()
            payload.append(p.data)
            tocItems.append(.put(.init(
                path: p.path,
                op: "put",
                compression: "none",
                offset: offset,
                raw_size: UInt64(p.data.count),
                stored_size: UInt64(p.data.count),
                sha256: digest
            )))
        }
        for del in deletes {
            tocItems.append(.other(.init(path: del, op: "delete")))
        }
        let tocData = try encoder.encode(EncTOC(entries: tocItems))

        let chunkSize: UInt32 = TotoConstants.minChunkSize
        let totalChunks: UInt64 = payload.isEmpty ? 0 : UInt64((payload.count + Int(chunkSize) - 1) / Int(chunkSize))

        var hdr = Data()
        hdr.append(TotoConstants.magic)
        appendUInt16LE(1, to: &hdr) // format_version
        appendUInt16LE(1, to: &hdr) // min_reader_version
        appendUInt16LE(0, to: &hdr) // flags (unsigned, unencrypted)
        appendUInt16LE(0, to: &hdr) // reserved
        hdr.append(Data(repeating: 0xAA, count: 16)) // uuid
        appendUInt32LE(chunkSize, to: &hdr)
        hdr.append(Data(repeating: 0, count: 4)) // nonce_prefix
        appendUInt64LE(totalChunks, to: &hdr)
        appendUInt32LE(UInt32(manifestData.count), to: &hdr)
        appendUInt32LE(UInt32(tocData.count), to: &hdr)
        appendUInt64LE(UInt64(payload.count), to: &hdr)
        let crc = TotoPrimitives.crc64WE(hdr)
        appendUInt64LE(crc, to: &hdr)

        var full = Data()
        full.append(hdr)
        full.append(manifestData)
        full.append(tocData)
        full.append(payload)
        try full.write(to: url)
    }

    private let alwaysGrant: TotoContainerAccessGrantor = { _, _ in 1 }

    // MARK: - (1) Full v1_full.toto install & exact content check

    func testFullVectorInstallMatchesExpectedContents() throws {
        let dir = try testVectorsDirectory()
        let fullURL = dir.appendingPathComponent("v1_full.toto")

        let root = tempDir.appendingPathComponent("container1")
        let work = tempDir.appendingPathComponent("work1")
        let fm = FileManager.default
        try fm.createDirectory(at: root.appendingPathComponent("Documents/Mods"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("Documents/old"), withIntermediateDirectories: true)
        try Data("OLD_HELLO".utf8).write(to: root.appendingPathComponent("Documents/Mods/hello.txt"))
        try Data("KEEP_ME".utf8).write(to: root.appendingPathComponent("Documents/Mods/keep.txt"))
        try Data("STALE".utf8).write(to: root.appendingPathComponent("Documents/old/stale.bin"))

        let reader = try TotoReader.open(url: fullURL, key: vectorMasterKey, trustedPublicKeys: [vectorEdPub])
        defer { reader.close() }
        try TotoInstaller.install(reader: reader, destRoot: root, workDir: work, grantAccess: alwaysGrant)

        let snap = try snapshotTree(at: root)
        let big = Data((0..<150_000).map { UInt8(($0 * 7 + 3) % 256) })
        XCTAssertEqual(snap["Documents/Mods/hello.txt"], Data("HELLO_TOTO_V1".utf8))
        XCTAssertEqual(snap["Documents/Mods/big.bin"], big)
        XCTAssertEqual(snap["Documents/Mods/empty.dat"], Data())
        XCTAssertEqual(snap["Documents/Mods/keep.txt"], Data("KEEP_ME".utf8))
        XCTAssertNil(snap["Documents/old/stale.bin"])
    }

    // MARK: - (2) Leftover journal throws recoverNeeded

    func testLeftoverJournalThrowsRecoverNeeded() throws {
        let pkgURL = tempDir.appendingPathComponent("plain.toto")
        try writeUnsignedPlainToto(to: pkgURL, puts: [("Mods/a.txt", Data("A".utf8))])

        let root = tempDir.appendingPathComponent("container2")
        let work = tempDir.appendingPathComponent("work2")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Documents"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        try Data("{\"state\":\"staging\"}".utf8).write(to: work.appendingPathComponent("install_journal.json"))

        let reader = try TotoReader.open(url: pkgURL, trustedPublicKeys: [])
        defer { reader.close() }

        assertThrowsTotoError(.recoverNeeded) {
            try TotoInstaller.install(reader: reader, destRoot: root, workDir: work, grantAccess: alwaysGrant)
        }
    }

    // MARK: - (3) Disk free-space check (backup size + dest volume)

    func testNoSpaceIncludesBackupEstimateAndDestVolume() throws {
        let pkgURL = tempDir.appendingPathComponent("space.toto")
        let newData = Data(repeating: 0x41, count: 1_000)
        try writeUnsignedPlainToto(to: pkgURL, puts: [("Mods/target.bin", newData)])

        let root = tempDir.appendingPathComponent("container3")
        let work = tempDir.appendingPathComponent("work3")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Documents/Mods"), withIntermediateDirectories: true)
        let existingSize = 20_000
        try Data(repeating: 0x5A, count: existingSize).write(to: root.appendingPathComponent("Documents/Mods/target.bin"))

        let reader = try TotoReader.open(url: pkgURL, trustedPublicKeys: [])
        defer { reader.close() }

        let margin: UInt64 = 16 * 1024 * 1024
        // Enough for raw + 16 MiB, but NOT enough for raw + backup(20_000) + 16 MiB
        let tooLittleForBackup = UInt64(newData.count) + margin + 5_000
        assertThrowsTotoError(.noSpace) {
            try TotoInstaller.install(
                reader: reader,
                destRoot: root,
                workDir: work,
                grantAccess: alwaysGrant,
                freeBytesProvider: { _ in tooLittleForBackup }
            )
        }

        // Cross-volume: work volume has plenty, dest volume lacks raw + 16 MiB
        let workStd = work.standardizedFileURL.path
        assertThrowsTotoError(.noSpace) {
            try TotoInstaller.install(
                reader: reader,
                destRoot: root,
                workDir: work,
                grantAccess: alwaysGrant,
                freeBytesProvider: { url in
                    if url.standardizedFileURL.path == workStd {
                        return UInt64(newData.count + existingSize) + margin + 1024
                    }
                    return UInt64(newData.count) + margin - 1
                },
                sameVolumeChecker: { _, _ in false }
            )
        }
    }

    // MARK: - (4) moveFile error on 2nd move rolls back identically

    func testMoveFileFailureOnSecondMoveRollsBackIdentically() throws {
        let pkgURL = tempDir.appendingPathComponent("fail2.toto")
        try writeUnsignedPlainToto(
            to: pkgURL,
            puts: [
                ("Mods/first.txt", Data("NEW_1".utf8)),
                ("Mods/second.txt", Data("NEW_2".utf8)),
            ]
        )

        let root = tempDir.appendingPathComponent("container4")
        let work = tempDir.appendingPathComponent("work4")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Documents/Mods"), withIntermediateDirectories: true)
        try Data("OLD_1".utf8).write(to: root.appendingPathComponent("Documents/Mods/first.txt"))
        try Data("OLD_2".utf8).write(to: root.appendingPathComponent("Documents/Mods/second.txt"))

        let before = try snapshotTree(at: root)
        let reader = try TotoReader.open(url: pkgURL, trustedPublicKeys: [])
        defer { reader.close() }

        var moveCount = 0
        XCTAssertThrowsError(try TotoInstaller.install(
            reader: reader,
            destRoot: root,
            workDir: work,
            grantAccess: alwaysGrant,
            moveFile: { src, dst in
                moveCount += 1
                if moveCount == 2 {
                    throw NSError(domain: "TestCrash", code: 2)
                }
                try TotoInstaller.defaultMoveFile(src, dst)
            }
        ))
        XCTAssertEqual(try snapshotTree(at: root), before)
    }

    // MARK: - (5) Direct recover() tests: staging, committed, applying, bad_journal, restore failure

    func testRecoverAllStatesDirectly() throws {
        let fm = FileManager.default

        // 5a. staging -> .cleaned
        let wStaging = tempDir.appendingPathComponent("w_staging")
        try fm.createDirectory(at: wStaging.appendingPathComponent("staging"), withIntermediateDirectories: true)
        try Data("{\"state\":\"staging\"}".utf8).write(to: wStaging.appendingPathComponent("install_journal.json"))
        XCTAssertEqual(try TotoInstaller.recover(workDir: wStaging, grantAccess: alwaysGrant), .cleaned)
        XCTAssertFalse(fm.fileExists(atPath: wStaging.appendingPathComponent("install_journal.json").path))
        XCTAssertFalse(fm.fileExists(atPath: wStaging.appendingPathComponent("staging").path))

        // 5b. committed -> .finalized
        let wCommitted = tempDir.appendingPathComponent("w_committed")
        try fm.createDirectory(at: wCommitted.appendingPathComponent("backup"), withIntermediateDirectories: true)
        try Data("{\"state\":\"committed\"}".utf8).write(to: wCommitted.appendingPathComponent("install_journal.json"))
        XCTAssertEqual(try TotoInstaller.recover(workDir: wCommitted, grantAccess: alwaysGrant), .finalized)
        XCTAssertFalse(fm.fileExists(atPath: wCommitted.appendingPathComponent("install_journal.json").path))

        // 5c. applying -> .rolledBack, restores target, passes destRoot to grantAccess
        let rootApp = tempDir.appendingPathComponent("container_apply")
        let baseDocs = rootApp.appendingPathComponent("Documents")
        let wApplying = tempDir.appendingPathComponent("w_applying")
        try fm.createDirectory(at: baseDocs.appendingPathComponent("Mods/NewEmpty"), withIntermediateDirectories: true)
        try fm.createDirectory(at: wApplying.appendingPathComponent("backup/files/Mods"), withIntermediateDirectories: true)
        try Data("CORRUPT_NEW".utf8).write(to: baseDocs.appendingPathComponent("Mods/existing.txt"))
        try Data("CREATED_NEW".utf8).write(to: baseDocs.appendingPathComponent("Mods/NewEmpty/created.txt"))
        try Data("BACKUP_ORIG".utf8).write(to: wApplying.appendingPathComponent("backup/files/Mods/existing.txt"))

        let journalDict: [String: Any] = [
            "state": "applying",
            "destRoot": rootApp.standardizedFileURL.path,
            "base": baseDocs.standardizedFileURL.path,
            "replaceDirs": [] as [String],
            "backups": ["Mods/existing.txt"],
            "createdFiles": ["Mods/NewEmpty/created.txt"],
            "createdDirs": ["Mods/NewEmpty"],
        ]
        let jData = try JSONSerialization.data(withJSONObject: journalDict)
        try jData.write(to: wApplying.appendingPathComponent("install_journal.json"))

        var grantPaths: [String] = []
        let outcome = try TotoInstaller.recover(workDir: wApplying) { path, _ in
            grantPaths.append(path)
            return 1
        }
        XCTAssertEqual(outcome, .rolledBack)
        XCTAssertEqual(grantPaths, [rootApp.standardizedFileURL.path])
        XCTAssertEqual(try Data(contentsOf: baseDocs.appendingPathComponent("Mods/existing.txt")), Data("BACKUP_ORIG".utf8))
        XCTAssertFalse(fm.fileExists(atPath: baseDocs.appendingPathComponent("Mods/NewEmpty").path))
        XCTAssertFalse(fm.fileExists(atPath: wApplying.appendingPathComponent("install_journal.json").path))

        // 5d. Unknown journal state -> badJournal
        let wUnknown = tempDir.appendingPathComponent("w_unknown")
        try fm.createDirectory(at: wUnknown, withIntermediateDirectories: true)
        try Data("{\"state\":\"weird\"}".utf8).write(to: wUnknown.appendingPathComponent("install_journal.json"))
        assertThrowsTotoError(.badJournal) {
            _ = try TotoInstaller.recover(workDir: wUnknown, grantAccess: alwaysGrant)
        }

        // 5e. Restore failure preserves backup/ and install_journal.json
        let wBroken = tempDir.appendingPathComponent("w_broken_backup")
        try fm.createDirectory(at: wBroken.appendingPathComponent("backup"), withIntermediateDirectories: true)
        let brokenJournal: [String: Any] = [
            "state": "applying",
            "destRoot": rootApp.standardizedFileURL.path,
            "base": baseDocs.standardizedFileURL.path,
            "replaceDirs": [] as [String],
            "backups": ["Mods/missing_in_backup.txt"],
            "createdFiles": [] as [String],
            "createdDirs": [] as [String],
        ]
        try JSONSerialization.data(withJSONObject: brokenJournal)
            .write(to: wBroken.appendingPathComponent("install_journal.json"))
        assertThrowsTotoError(.badJournal) {
            _ = try TotoInstaller.recover(workDir: wBroken, grantAccess: alwaysGrant)
        }
        XCTAssertTrue(fm.fileExists(atPath: wBroken.appendingPathComponent("install_journal.json").path))
        XCTAssertTrue(fm.fileExists(atPath: wBroken.appendingPathComponent("backup").path))
    }

    // MARK: - (6) replace_dir backup & rollback using Swift-built .toto package

    func testReplaceDirInstallsAndRollsBackOnFailure() throws {
        let pkgURL = tempDir.appendingPathComponent("replacedir.toto")
        try writeUnsignedPlainToto(
            to: pkgURL,
            installMode: .replaceDir,
            replaceDirs: ["Mods/Pack"],
            puts: [
                ("Mods/Pack/new1.txt", Data("PACK_NEW_1".utf8)),
                ("Mods/Pack/new2.txt", Data("PACK_NEW_2".utf8)),
            ]
        )

        let fm = FileManager.default
        let rootOK = tempDir.appendingPathComponent("container_rd_ok")
        let workOK = tempDir.appendingPathComponent("work_rd_ok")
        try fm.createDirectory(at: rootOK.appendingPathComponent("Documents/Mods/Pack/sub"), withIntermediateDirectories: true)
        try fm.createDirectory(at: rootOK.appendingPathComponent("Documents/Mods/Other"), withIntermediateDirectories: true)
        try Data("OLD_SUB".utf8).write(to: rootOK.appendingPathComponent("Documents/Mods/Pack/sub/old.bin"))
        try Data("STAY".utf8).write(to: rootOK.appendingPathComponent("Documents/Mods/Other/stay.txt"))

        let readerOK = try TotoReader.open(url: pkgURL, trustedPublicKeys: [])
        defer { readerOK.close() }
        try TotoInstaller.install(reader: readerOK, destRoot: rootOK, workDir: workOK, grantAccess: alwaysGrant)

        let snapOK = try snapshotTree(at: rootOK)
        XCTAssertEqual(snapOK["Documents/Mods/Pack/new1.txt"], Data("PACK_NEW_1".utf8))
        XCTAssertEqual(snapOK["Documents/Mods/Pack/new2.txt"], Data("PACK_NEW_2".utf8))
        XCTAssertNil(snapOK["Documents/Mods/Pack/sub/old.bin"])
        XCTAssertEqual(snapOK["Documents/Mods/Other/stay.txt"], Data("STAY".utf8))

        // Failure on 2nd file restores the entire replaced directory
        let rootFail = tempDir.appendingPathComponent("container_rd_fail")
        let workFail = tempDir.appendingPathComponent("work_rd_fail")
        try fm.createDirectory(at: rootFail.appendingPathComponent("Documents/Mods/Pack/sub"), withIntermediateDirectories: true)
        try Data("OLD_SUB".utf8).write(to: rootFail.appendingPathComponent("Documents/Mods/Pack/sub/old.bin"))
        let beforeFail = try snapshotTree(at: rootFail)

        let readerFail = try TotoReader.open(url: pkgURL, trustedPublicKeys: [])
        defer { readerFail.close() }
        var moves = 0
        XCTAssertThrowsError(try TotoInstaller.install(
            reader: readerFail,
            destRoot: rootFail,
            workDir: workFail,
            grantAccess: alwaysGrant,
            moveFile: { src, dst in
                moves += 1
                if moves == 2 { throw NSError(domain: "TestCrash", code: 2) }
                try TotoInstaller.defaultMoveFile(src, dst)
            }
        ))
        XCTAssertEqual(try snapshotTree(at: rootFail), beforeFail)
    }

    // MARK: - (7) grantAccess failure throws access_denied in install & recover

    func testGrantAccessFailureThrowsAccessDenied() throws {
        let pkgURL = tempDir.appendingPathComponent("grant.toto")
        try writeUnsignedPlainToto(to: pkgURL, puts: [("Mods/a.txt", Data("A".utf8))])

        let root = tempDir.appendingPathComponent("container_grant")
        let work = tempDir.appendingPathComponent("work_grant")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Documents"), withIntermediateDirectories: true)

        let reader = try TotoReader.open(url: pkgURL, trustedPublicKeys: [])
        defer { reader.close() }

        let denyGrant: TotoContainerAccessGrantor = { _, _ in -1 }
        assertThrowsTotoError(.accessDenied) {
            try TotoInstaller.install(reader: reader, destRoot: root, workDir: work, grantAccess: denyGrant)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: work.appendingPathComponent("install_journal.json").path))

        // recover() also throws access_denied and keeps backup + journal intact
        let wApply = tempDir.appendingPathComponent("work_grant_recover")
        try FileManager.default.createDirectory(at: wApply.appendingPathComponent("backup"), withIntermediateDirectories: true)
        let jDict: [String: Any] = [
            "state": "applying",
            "destRoot": root.standardizedFileURL.path,
            "base": root.appendingPathComponent("Documents").standardizedFileURL.path,
            "replaceDirs": [] as [String],
            "backups": [] as [String],
            "createdFiles": [] as [String],
            "createdDirs": [] as [String],
        ]
        try JSONSerialization.data(withJSONObject: jDict)
            .write(to: wApply.appendingPathComponent("install_journal.json"))

        assertThrowsTotoError(.accessDenied) {
            _ = try TotoInstaller.recover(workDir: wApply, grantAccess: denyGrant)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: wApply.appendingPathComponent("install_journal.json").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: wApply.appendingPathComponent("backup").path))
    }

    func testResolveAccessDecisionTable() {
        let handles: [Int64] = [0, 5, -1, -2, -6, -13]
        for h in handles {
            if h >= 0 {
                XCTAssertEqual(TotoInstaller.resolveAccess(grantHandle: h, verifiedOK: true), h)
                XCTAssertEqual(TotoInstaller.resolveAccess(grantHandle: h, verifiedOK: false), h)
            } else {
                XCTAssertEqual(TotoInstaller.resolveAccess(grantHandle: h, verifiedOK: true), 0)
                XCTAssertEqual(TotoInstaller.resolveAccess(grantHandle: h, verifiedOK: false), -1)
            }
        }
    }

    func testAccessProbePathsAndMoveFallbackRules() throws {
        let fm = FileManager.default
        let container = tempDir.appendingPathComponent("container_probe")
        let docs = container.appendingPathComponent("Documents")
        let lib = container.appendingPathComponent("Library")
        try fm.createDirectory(at: docs, withIntermediateDirectories: true)
        try fm.createDirectory(at: lib, withIntermediateDirectories: true)

        XCTAssertEqual(TotoInstaller.accessProbePaths(for: container.path, requireWrite: false), [container.path])
        XCTAssertEqual(
            TotoInstaller.accessProbePaths(for: container.path, requireWrite: true),
            [container.path, docs.path, lib.path]
        )

        XCTAssertTrue(TotoInstaller.shouldFallbackCopyAfterRenameFailure(errnoCode: EXDEV))
        XCTAssertTrue(TotoInstaller.shouldFallbackCopyAfterRenameFailure(errnoCode: EPERM))
        XCTAssertTrue(TotoInstaller.shouldFallbackCopyAfterRenameFailure(errnoCode: EACCES))
        XCTAssertFalse(TotoInstaller.shouldFallbackCopyAfterRenameFailure(errnoCode: ENOENT))
        XCTAssertFalse(TotoInstaller.shouldFallbackCopyAfterRenameFailure(errnoCode: ENOSPC))
    }

    // MARK: - (8) Rollback removes newly created files & empty dirs, preserves non-empty dirs

    func testRollbackRemovesCreatedFilesAndEmptyDirsWhileKeepingNonEmptyParent() throws {
        let pkgURL = tempDir.appendingPathComponent("created_dirs.toto")
        try writeUnsignedPlainToto(
            to: pkgURL,
            puts: [
                ("ExistingDir/NewSub/Deep/new.bin", Data("NEW".utf8)),
                ("ExistingDir/fail_here.bin", Data("FAIL".utf8)),
            ]
        )

        let fm = FileManager.default
        let root = tempDir.appendingPathComponent("container_dirs")
        let work = tempDir.appendingPathComponent("work_dirs")
        try fm.createDirectory(at: root.appendingPathComponent("Documents/ExistingDir"), withIntermediateDirectories: true)
        try Data("KEEP_UNRELATED".utf8).write(to: root.appendingPathComponent("Documents/ExistingDir/keep.txt"))
        let before = try snapshotTree(at: root)

        let reader = try TotoReader.open(url: pkgURL, trustedPublicKeys: [])
        defer { reader.close() }

        var moves = 0
        XCTAssertThrowsError(try TotoInstaller.install(
            reader: reader,
            destRoot: root,
            workDir: work,
            grantAccess: alwaysGrant,
            moveFile: { src, dst in
                moves += 1
                if moves == 2 { throw NSError(domain: "TestCrash", code: 2) }
                try TotoInstaller.defaultMoveFile(src, dst)
            }
        ))

        XCTAssertEqual(try snapshotTree(at: root), before)
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("Documents/ExistingDir/NewSub").path))
        XCTAssertTrue(fm.fileExists(atPath: root.appendingPathComponent("Documents/ExistingDir").path))
    }

    // MARK: - (9) Post-commit persistent rollback via OverwriteBackupManager

    @MainActor
    func testPersistentBackupSessionAndRestoreRevertsPutDeleteAndNewFiles() async throws {
        let pkgURL = tempDir.appendingPathComponent("persistent_rollback.toto")
        try writeUnsignedPlainToto(
            to: pkgURL,
            rootAnchor: .documents,
            puts: [
                ("Existing/old.bytes", Data("MODDED_PAYLOAD".utf8)),
                ("Added/Sub/new.bytes", Data("NEW_ADDED_FILE".utf8)),
            ],
            deletes: ["Removed/bye.bytes"]
        )

        let fm = FileManager.default
        let root = tempDir.appendingPathComponent("container_persist")
        let work = tempDir.appendingPathComponent("work_persist")
        let backupRoot = tempDir.appendingPathComponent("overwrite_backups")
        try fm.createDirectory(at: root.appendingPathComponent("Documents/Existing"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("Documents/Removed"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("Documents/Unrelated"), withIntermediateDirectories: true)

        try Data("ORIGINAL_BYTES_12345".utf8).write(to: root.appendingPathComponent("Documents/Existing/old.bytes"))
        try Data("TO_BE_DELETED_67890".utf8).write(to: root.appendingPathComponent("Documents/Removed/bye.bytes"))
        try Data("KEEP_UNTOUCHED".utf8).write(to: root.appendingPathComponent("Documents/Unrelated/keep.txt"))

        let before = try snapshotTree(at: root)
        let manager = OverwriteBackupManager(rootDirectory: backupRoot, maxRetainedSessions: 5)
        var captured: OverwriteBackupSession? = nil

        let reader = try TotoReader.open(url: pkgURL, trustedPublicKeys: [])
        defer { reader.close() }
        try TotoInstaller.install(
            reader: reader,
            destRoot: root,
            workDir: work,
            grantAccess: alwaysGrant,
            onCommittedBackup: { record in
                captured = OverwriteBackupManager.createSessionFromTotoBackup(
                    backupsRoot: backupRoot,
                    record: record,
                    patchName: "ModTest.toto",
                    bundleID: "",
                    appName: "TestApp"
                )
            }
        )

        let session = try XCTUnwrap(captured)
        XCTAssertEqual(session.targetSubfolder, "Documents")
        XCTAssertEqual(session.overwrittenCount, 2)
        XCTAssertEqual(session.addedCount, 1)
        XCTAssertEqual(session.totalBackupBytes, Int64("ORIGINAL_BYTES_12345".utf8.count + "TO_BE_DELETED_67890".utf8.count))
        XCTAssertFalse(fm.fileExists(atPath: work.appendingPathComponent("backup").path))

        manager.saveSession(session)
        let restore = await manager.restoreSession(session)
        XCTAssertFalse(restore.hasFailures)
        XCTAssertEqual(restore.restoredOriginalCount, 2)
        XCTAssertEqual(restore.deletedNewCount, 1)
        XCTAssertEqual(try snapshotTree(at: root), before)
        XCTAssertTrue(manager.sessions.first?.isRestored == true)
    }

    @MainActor
    func testPersistentBackupSessionAndRestoreWithReplaceDirAndContainerRootAnchor() async throws {
        let pkgURL = tempDir.appendingPathComponent("replace_dir_rollback.toto")
        try writeUnsignedPlainToto(
            to: pkgURL,
            rootAnchor: .containerRoot,
            installMode: .replaceDir,
            replaceDirs: ["Documents/CustomPack"],
            puts: [
                ("Documents/CustomPack/orig.bin", Data("NEW_ORIG".utf8)),
                ("Documents/CustomPack/brand_new.bin", Data("ADDED_IN_REPLACE".utf8)),
            ]
        )

        let fm = FileManager.default
        let root = tempDir.appendingPathComponent("container_replace_persist")
        let work = tempDir.appendingPathComponent("work_replace_persist")
        let backupRoot = tempDir.appendingPathComponent("overwrite_backups_replace")
        try fm.createDirectory(at: root.appendingPathComponent("Documents/CustomPack/Sub"), withIntermediateDirectories: true)
        try Data("OLD_ORIG_CONTENT".utf8).write(to: root.appendingPathComponent("Documents/CustomPack/orig.bin"))
        try Data("OLD_ONLY_CONTENT".utf8).write(to: root.appendingPathComponent("Documents/CustomPack/Sub/old_only.bin"))

        let before = try snapshotTree(at: root)
        let manager = OverwriteBackupManager(rootDirectory: backupRoot, maxRetainedSessions: 5)
        var captured: OverwriteBackupSession? = nil

        let reader = try TotoReader.open(url: pkgURL, trustedPublicKeys: [])
        defer { reader.close() }
        try TotoInstaller.install(
            reader: reader,
            destRoot: root,
            workDir: work,
            grantAccess: alwaysGrant,
            onCommittedBackup: { record in
                captured = OverwriteBackupManager.createSessionFromTotoBackup(
                    backupsRoot: backupRoot,
                    record: record,
                    patchName: "ReplaceDir.toto",
                    bundleID: "",
                    appName: "TestApp"
                )
            }
        )

        let session = try XCTUnwrap(captured)
        XCTAssertEqual(session.targetSubfolder, "")
        XCTAssertEqual(session.overwrittenCount, 2)
        XCTAssertEqual(session.addedCount, 1)

        manager.saveSession(session)
        let restore = await manager.restoreSession(session)
        XCTAssertFalse(restore.hasFailures)
        XCTAssertEqual(restore.restoredOriginalCount, 2)
        XCTAssertEqual(restore.deletedNewCount, 1)
        XCTAssertEqual(try snapshotTree(at: root), before)
    }

    func testRecoverValidatesBackupsBeforeRemovingLiveTargets() throws {
        let fm = FileManager.default
        let rootApp = tempDir.appendingPathComponent("container_validate_first")
        let baseDocs = rootApp.appendingPathComponent("Documents")
        let liveFile = baseDocs.appendingPathComponent("Mods/keep_me.bin")
        let liveReplaceDir = baseDocs.appendingPathComponent("Mods/ReplacePack")
        let liveReplaceFile = liveReplaceDir.appendingPathComponent("stock.bin")
        try fm.createDirectory(at: liveFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: liveReplaceDir, withIntermediateDirectories: true)
        try Data("LIVE_KEEP".utf8).write(to: liveFile)
        try Data("LIVE_REPLACE".utf8).write(to: liveReplaceFile)

        // Case 1: missing file backup must throw before deleting liveFile
        let wFileMissing = tempDir.appendingPathComponent("work_file_missing")
        try fm.createDirectory(at: wFileMissing.appendingPathComponent("backup"), withIntermediateDirectories: true)
        let j1: [String: Any] = [
            "state": "applying",
            "destRoot": rootApp.standardizedFileURL.path,
            "base": baseDocs.standardizedFileURL.path,
            "replaceDirs": [] as [String],
            "backups": ["Mods/keep_me.bin"],
            "createdFiles": [] as [String],
            "createdDirs": [] as [String],
        ]
        try JSONSerialization.data(withJSONObject: j1)
            .write(to: wFileMissing.appendingPathComponent("install_journal.json"))
        assertThrowsTotoError(.badJournal) {
            _ = try TotoInstaller.recover(workDir: wFileMissing, grantAccess: alwaysGrant)
        }
        XCTAssertEqual(try Data(contentsOf: liveFile), Data("LIVE_KEEP".utf8))

        // Case 2: missing replaceDir backup when replacedExistingDirs marks it must throw before deleting liveReplaceDir
        let wDirMissing = tempDir.appendingPathComponent("work_dir_missing")
        try fm.createDirectory(at: wDirMissing.appendingPathComponent("backup"), withIntermediateDirectories: true)
        let j2: [String: Any] = [
            "state": "applying",
            "destRoot": rootApp.standardizedFileURL.path,
            "base": baseDocs.standardizedFileURL.path,
            "replaceDirs": ["Mods/ReplacePack"],
            "replacedExistingDirs": ["Mods/ReplacePack"],
            "backups": [] as [String],
            "createdFiles": [] as [String],
            "createdDirs": [] as [String],
        ]
        try JSONSerialization.data(withJSONObject: j2)
            .write(to: wDirMissing.appendingPathComponent("install_journal.json"))
        assertThrowsTotoError(.badJournal) {
            _ = try TotoInstaller.recover(workDir: wDirMissing, grantAccess: alwaysGrant)
        }
        XCTAssertEqual(try Data(contentsOf: liveReplaceFile), Data("LIVE_REPLACE".utf8))

        // Case 3: legacy journal without replacedExistingDirs must NOT delete existing liveReplaceDir when backup is absent
        let wLegacyDirMissing = tempDir.appendingPathComponent("work_legacy_dir_missing")
        try fm.createDirectory(at: wLegacyDirMissing.appendingPathComponent("backup"), withIntermediateDirectories: true)
        let j3: [String: Any] = [
            "state": "applying",
            "destRoot": rootApp.standardizedFileURL.path,
            "base": baseDocs.standardizedFileURL.path,
            "replaceDirs": ["Mods/ReplacePack"],
            "backups": [] as [String],
            "createdFiles": [] as [String],
            "createdDirs": [] as [String],
        ]
        try JSONSerialization.data(withJSONObject: j3)
            .write(to: wLegacyDirMissing.appendingPathComponent("install_journal.json"))
        assertThrowsTotoError(.badJournal) {
            _ = try TotoInstaller.recover(workDir: wLegacyDirMissing, grantAccess: alwaysGrant)
        }
        XCTAssertEqual(try Data(contentsOf: liveReplaceFile), Data("LIVE_REPLACE".utf8))
    }

    @MainActor
    func testPostCommitAdoptionMovesOriginalAfterJournalCommitAndRestoresStock() async throws {
        let fm = FileManager.default
        let root = tempDir.appendingPathComponent("adopt-container")
        let docs = root.appendingPathComponent("Documents")
        let work = tempDir.appendingPathComponent("work")
        let history = tempDir.appendingPathComponent("history")
        let package = tempDir.appendingPathComponent("adopt.toto")
        let journal = work.appendingPathComponent("install_journal.json")
        let original = docs.appendingPathComponent("stock.bin")
        let added = docs.appendingPathComponent("new/nested/added.bin")
        try fm.createDirectory(at: docs, withIntermediateDirectories: true)
        try Data("original".utf8).write(to: original)
        let before = try snapshotTree(at: root)
        try writeUnsignedPlainToto(to: package, puts: [
            ("stock.bin", Data("abc".utf8)), ("new/nested/added.bin", Data("xyz".utf8))
        ])
        let manager = OverwriteBackupManager(rootDirectory: history)
        let reader = try TotoReader.open(url: package, trustedPublicKeys: [])
        defer { reader.close() }
        var captured: OverwriteBackupSession?
        var states: [String] = []
        func state() throws -> String {
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: journal)) as? [String: Any])
            return try XCTUnwrap(json["state"] as? String)
        }
        func inode(_ url: URL) throws -> UInt64 {
            let attributes = try fm.attributesOfItem(atPath: url.path)
            return try XCTUnwrap(attributes[.systemFileNumber] as? NSNumber).uint64Value
        }
        try TotoInstaller.install(reader: reader, destRoot: root, workDir: work, grantAccess: alwaysGrant,
            onCommittedBackup: { record in
                do {
                    states.append(try state())
                    let backup = try XCTUnwrap(record.replacedFiles.first)
                    XCTAssertEqual(try Data(contentsOf: backup.backupURL), Data("original".utf8))
                } catch { XCTFail("Pre-commit snapshot unavailable: \(error)") }
            },
            onPostCommitAdoptBackup: { record in
                do {
                    states.append(try state())
                    XCTAssertEqual(states.last, "committed")
                    XCTAssertEqual(record.createdDirs, ["new/nested", "new"])
                    let source = try XCTUnwrap(record.replacedFiles.first).backupURL
                    let originalInode = try inode(source)
                    let session = try XCTUnwrap(OverwriteBackupManager.adoptTotoBackupAfterCommit(
                        backupsRoot: history, record: record, patchName: "adopt.toto",
                        bundleID: "", appName: "Fixture"))
                    captured = session
                    let relative = try XCTUnwrap(session.entries.first { !$0.wasNewFile }?.backupRelativePath)
                    let saved = history.appendingPathComponent(session.id.uuidString).appendingPathComponent(relative)
                    XCTAssertFalse(fm.fileExists(atPath: source.path))
                    XCTAssertEqual(try inode(saved), originalInode)
                    XCTAssertEqual(try Data(contentsOf: saved), Data("original".utf8))
                } catch { XCTFail("Post-commit adoption failed: \(error)") }
            })
        XCTAssertEqual(states, ["applying", "committed"])
        XCTAssertFalse(fm.fileExists(atPath: journal.path))
        XCTAssertFalse(fm.fileExists(atPath: work.appendingPathComponent("backup").path))
        XCTAssertEqual(try Data(contentsOf: original), Data("abc".utf8))
        XCTAssertEqual(try Data(contentsOf: added), Data("xyz".utf8))
        let session = try XCTUnwrap(captured)
        XCTAssertEqual(session.createdDirs, ["new/nested", "new"])
        XCTAssertEqual(session.overwrittenCount, 1)
        XCTAssertEqual(session.addedCount, 1)
        for entry in session.entries {
            let expected = Data((entry.wasNewFile ? "xyz" : "abc").utf8)
            let digest = SHA256.hash(data: expected).map { String(format: "%02x", $0) }.joined()
            XCTAssertEqual(entry.writtenSHA256, digest)
        }
        await manager.saveSessionAsync(session)
        let reloaded = OverwriteBackupManager(rootDirectory: history)
        let persisted = try XCTUnwrap(reloaded.sessions.first)
        let result = await reloaded.restoreSession(persisted)
        XCTAssertFalse(result.hasFailures)
        XCTAssertEqual(result.restoredOriginalCount, 1)
        XCTAssertEqual(result.deletedNewCount, 1)
        XCTAssertEqual(try snapshotTree(at: root), before)
        XCTAssertFalse(fm.fileExists(atPath: docs.appendingPathComponent("new").path))
    }

    func testTwelveFileBatchRollsBackInjectedFailureThenInstallsWithDefaultWorkers() throws {
        let fm = FileManager.default
        let root = tempDir.appendingPathComponent("batch-container")
        let docs = root.appendingPathComponent("Documents")
        let work = tempDir.appendingPathComponent("batch-work")
        let package = tempDir.appendingPathComponent("batch.toto")
        try fm.createDirectory(at: docs.appendingPathComponent("existing"), withIntermediateDirectories: true)
        var puts: [(path: String, data: Data)] = []
        var existing = Set<String>()
        var additions = Set<String>()
        for index in 0..<12 {
            let path = index.isMultiple(of: 2) ? "existing/\(index).bin" : "new/deep/\(index).bin"
            if index.isMultiple(of: 2) {
                try Data("stock-\(index)".utf8).write(to: docs.appendingPathComponent(path))
                existing.insert(path)
            } else {
                additions.insert(path)
            }
            puts.append((path, Data(repeating: UInt8(index + 1), count: 8192 + index)))
        }
        try Data("keep".utf8).write(to: docs.appendingPathComponent("unrelated"))
        let stock = try snapshotTree(at: root)
        try writeUnsignedPlainToto(to: package, puts: puts)
        let interrupted = try TotoReader.open(url: package, trustedPublicKeys: [])
        defer { interrupted.close() }
        var moved = 0
        XCTAssertThrowsError(try TotoInstaller.install(reader: interrupted, destRoot: root, workDir: work,
            grantAccess: alwaysGrant, moveFile: { source, destination in
                moved += 1
                if moved == 9 { throw NSError(domain: "BatchInterruption", code: 9) }
                try TotoInstaller.defaultMoveFile(source, destination)
            })) { error in
                XCTAssertEqual((error as NSError).domain, "BatchInterruption")
            }
        XCTAssertEqual(moved, 9)
        XCTAssertEqual(try snapshotTree(at: root), stock)
        XCTAssertFalse(fm.fileExists(atPath: docs.appendingPathComponent("new").path))
        XCTAssertEqual(try TotoInstaller.recover(workDir: work, grantAccess: alwaysGrant), .none)

        let reader = try TotoReader.open(url: package, trustedPublicKeys: [])
        defer { reader.close() }
        var committed: TotoInstallBackupRecord?
        try TotoInstaller.install(reader: reader, destRoot: root, workDir: work, grantAccess: alwaysGrant,
                                  onPostCommitAdoptBackup: { committed = $0 })
        let record = try XCTUnwrap(committed)
        XCTAssertEqual(Set(record.replacedFiles.map(\.relativePath)), existing)
        XCTAssertEqual(Set(record.createdFiles.map(\.relativePath)), additions)
        XCTAssertEqual(record.createdDirs, ["new/deep", "new"])
        var expected = stock
        for item in puts { expected["Documents/" + item.path] = item.data }
        XCTAssertEqual(try snapshotTree(at: root), expected)
        XCTAssertEqual(try TotoInstaller.recover(workDir: work, grantAccess: alwaysGrant), .none)
    }
}

import XCTest
@testable import Totorox

final class AovRVerSyncEngineTests: XCTestCase {

    // MARK: - Synthetic UnityFS v8 RVer Builder

    private func makeAlignedString(_ text: String) -> Data {
        let raw = Data(text.utf8)
        let pad = (4 - (raw.count % 4)) % 4
        var out = Data()
        var len = UInt32(raw.count).littleEndian
        withUnsafeBytes(of: &len) { out.append(contentsOf: $0) }
        out.append(raw)
        if pad > 0 { out.append(Data(count: pad)) }
        return out
    }

    private func makeSyntheticRVerBundle(
        version: String,
        build: String,
        list1: [(String, UInt64)],
        list2: [(String, UInt32)],
        leadingInfo: Bool = false
    ) throws -> Data {
        var payload = Data(count: 64)
        payload.append(Data([0x1E, 0x00, 0x00, 0x00]))
        payload.append(Data("ResourceVerificationInfoSetXML".utf8))
        payload.append(Data(count: 2)) // 4-byte alignment after 34-byte marker
        payload.append(makeAlignedString(version))
        payload.append(makeAlignedString(build))

        var cnt1 = UInt32(list1.count).littleEndian
        withUnsafeBytes(of: &cnt1) { payload.append(contentsOf: $0) }
        for (path, h64) in list1 {
            payload.append(makeAlignedString(path))
            var v = h64.littleEndian
            withUnsafeBytes(of: &v) { payload.append(contentsOf: $0) }
        }

        var cnt2 = UInt32(list2.count).littleEndian
        withUnsafeBytes(of: &cnt2) { payload.append(contentsOf: $0) }
        for (path, crc32) in list2 {
            payload.append(makeAlignedString(path))
            payload.append(AovRVerSyncEngine.signExtendedCRC32Bytes(crc32))
        }
        payload.append(Data(count: 16))

        let compPayload = try AovRVerSyncEngine.lz4CompressRaw(payload)

        var infoRaw = Data(count: 16)
        func appendU16BE(_ d: inout Data, _ v: UInt16) {
            var b = v.bigEndian; withUnsafeBytes(of: &b) { d.append(contentsOf: $0) }
        }
        func appendU32BE(_ d: inout Data, _ v: UInt32) {
            var b = v.bigEndian; withUnsafeBytes(of: &b) { d.append(contentsOf: $0) }
        }
        func appendU64BE(_ d: inout Data, _ v: UInt64) {
            var b = v.bigEndian; withUnsafeBytes(of: &b) { d.append(contentsOf: $0) }
        }

        appendU32BE(&infoRaw, 1) // num_blocks
        appendU16BE(&infoRaw, 2) // LZ4
        appendU16BE(&infoRaw, 0) // pad
        appendU32BE(&infoRaw, UInt32(compPayload.count))
        appendU32BE(&infoRaw, UInt32(payload.count))
        appendU32BE(&infoRaw, 1) // num_nodes
        appendU64BE(&infoRaw, UInt64(payload.count)) // AoV node size
        appendU64BE(&infoRaw, 0) // AoV node offset
        appendU32BE(&infoRaw, 4) // node flags
        infoRaw.append(Data("CAB-68b0bbe99f8cd458f903253b4d5c3694".utf8))
        infoRaw.append(0)

        let compInfo = try AovRVerSyncEngine.lz4CompressRaw(infoRaw)

        var hdr = Data("UnityFS\0".utf8)
        appendU32BE(&hdr, 8)
        hdr.append(Data("5.x.x\0".utf8))
        hdr.append(Data("2022.3.5f1\0".utf8))
        let sizePos = hdr.count
        hdr.append(Data(count: 20))
        let padHdr = ((sizePos + 20 + 15) & ~15) - hdr.count
        if padHdr > 0 { hdr.append(Data(count: padHdr)) }

        var out = Data()
        if leadingInfo {
            let padAfterInfo = ((hdr.count + compInfo.count + 15) & ~15) - (hdr.count + compInfo.count)
            let total = UInt64(hdr.count + compInfo.count + padAfterInfo + compPayload.count)
            var tBE = total.bigEndian
            var cBE = UInt32(compInfo.count).bigEndian
            var uBE = UInt32(infoRaw.count).bigEndian
            var fBE = UInt32(0x0243).bigEndian
            withUnsafeBytes(of: &tBE) { hdr.replaceSubrange(sizePos..<(sizePos + 8), with: $0) }
            withUnsafeBytes(of: &cBE) { hdr.replaceSubrange((sizePos + 8)..<(sizePos + 12), with: $0) }
            withUnsafeBytes(of: &uBE) { hdr.replaceSubrange((sizePos + 12)..<(sizePos + 16), with: $0) }
            withUnsafeBytes(of: &fBE) { hdr.replaceSubrange((sizePos + 16)..<(sizePos + 20), with: $0) }
            out.append(hdr)
            out.append(compInfo)
            if padAfterInfo > 0 { out.append(Data(count: padAfterInfo)) }
            out.append(compPayload)
        } else {
            let total = UInt64(hdr.count + compPayload.count + compInfo.count)
            var tBE = total.bigEndian
            var cBE = UInt32(compInfo.count).bigEndian
            var uBE = UInt32(infoRaw.count).bigEndian
            var fBE = UInt32(0x00C2).bigEndian
            withUnsafeBytes(of: &tBE) { hdr.replaceSubrange(sizePos..<(sizePos + 8), with: $0) }
            withUnsafeBytes(of: &cBE) { hdr.replaceSubrange((sizePos + 8)..<(sizePos + 12), with: $0) }
            withUnsafeBytes(of: &uBE) { hdr.replaceSubrange((sizePos + 12)..<(sizePos + 16), with: $0) }
            withUnsafeBytes(of: &fBE) { hdr.replaceSubrange((sizePos + 16)..<(sizePos + 20), with: $0) }
            out.append(hdr)
            out.append(compPayload)
            out.append(compInfo)
        }
        return out
    }

    private func makeStoredZip(filename: String, content: Data) -> Data {
        let crc = PatchZipConverter.crc32Checksum(content)
        let nameData = Data(filename.utf8)
        let size = UInt32(content.count)

        func appendU16LE(_ d: inout Data, _ v: UInt16) {
            var b = v.littleEndian; withUnsafeBytes(of: &b) { d.append(contentsOf: $0) }
        }
        func appendU32LE(_ d: inout Data, _ v: UInt32) {
            var b = v.littleEndian; withUnsafeBytes(of: &b) { d.append(contentsOf: $0) }
        }

        var zip = Data()
        // Local File Header
        appendU32LE(&zip, 0x04034B50)
        appendU16LE(&zip, 20)
        appendU16LE(&zip, 0)
        appendU16LE(&zip, 0) // ZIP_STORED
        appendU16LE(&zip, 0)
        appendU16LE(&zip, 0)
        appendU32LE(&zip, crc)
        appendU32LE(&zip, size)
        appendU32LE(&zip, size)
        appendU16LE(&zip, UInt16(nameData.count))
        appendU16LE(&zip, 0)
        zip.append(nameData)
        zip.append(content)

        // Central Directory Header
        let cdOffset = UInt32(zip.count)
        appendU32LE(&zip, 0x02014B50)
        appendU16LE(&zip, 20)
        appendU16LE(&zip, 20)
        appendU16LE(&zip, 0)
        appendU16LE(&zip, 0)
        appendU16LE(&zip, 0)
        appendU16LE(&zip, 0)
        appendU32LE(&zip, crc)
        appendU32LE(&zip, size)
        appendU32LE(&zip, size)
        appendU16LE(&zip, UInt16(nameData.count))
        appendU16LE(&zip, 0)
        appendU16LE(&zip, 0)
        appendU16LE(&zip, 0)
        appendU16LE(&zip, 0)
        appendU32LE(&zip, 0)
        appendU32LE(&zip, 0) // local header offset
        zip.append(nameData)
        let cdSize = UInt32(zip.count) - cdOffset

        // End of Central Directory
        appendU32LE(&zip, 0x06054B50)
        appendU16LE(&zip, 0)
        appendU16LE(&zip, 0)
        appendU16LE(&zip, 1)
        appendU16LE(&zip, 1)
        appendU32LE(&zip, cdSize)
        appendU32LE(&zip, cdOffset)
        appendU16LE(&zip, 0)
        return zip
    }

    // MARK: - Tests

    func testSignExtendedCRC32MatchesInt64SignExtension() {
        let pos = AovRVerSyncEngine.signExtendedCRC32Bytes(0x12345678)
        XCTAssertEqual(pos, Data([0x78, 0x56, 0x34, 0x12, 0x00, 0x00, 0x00, 0x00]))

        let neg = AovRVerSyncEngine.signExtendedCRC32Bytes(0xDAF61256)
        XCTAssertEqual(neg, Data([0x56, 0x12, 0xF6, 0xDA, 0xFF, 0xFF, 0xFF, 0xFF]))
    }

    func testRebaseDirectDatabinFrom15Onto16DevicePreservesStockSceneParticle() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("RVerSyncDirect_\(UUID().uuidString)", isDirectory: true)
        let staging = tmp.appendingPathComponent("staging", isDirectory: true)
        let device = tmp.appendingPathComponent("device", isDirectory: true)
        defer {
            if fm.fileExists(atPath: tmp.path) {
                try? fm.removeItem(at: tmp)
            }
        }

        let rvRel = "Resources/1.64.1/assetbundle/resourceverificationinfosetall.assetbundle"
        let heroSkinRel = "Resources/1.64.1/Databin/Client/Actor/heroSkin.bytes"

        let modHeroSkinBytes = Data("MODDED_HOK_HEROSKIN_BYTES_V1".utf8)
        let modHeroSkinCRC = PatchZipConverter.crc32Checksum(modHeroSkinBytes)

        let deviceRV = try makeSyntheticRVerBundle(
            version: "1.64.1.16",
            build: "1838511",
            list1: [("Ages/Prefab_Characters/Prefab_Hero/CommonActions.pkg.bytes", 0x16DA56091F7E8C59)],
            list2: [
                ("Databin/Client/Actor/heroSkin.bytes", 0x0D78202E),
                ("Databin/Client/Level/ResSceneParticle.bytes", 0xAABBCCDD) // .16 Stock CRC (high bit set)
            ],
            leadingInfo: true
        )
        let modRV = try makeSyntheticRVerBundle(
            version: "1.64.1.15",
            build: "1823833",
            list1: [("Ages/Prefab_Characters/Prefab_Hero/CommonActions.pkg.bytes", 0x16DA56091F7E8C59)],
            list2: [
                ("Databin/Client/Actor/heroSkin.bytes", modHeroSkinCRC),
                ("Databin/Client/Level/ResSceneParticle.bytes", 0x11223344) // stale .15 CRC
            ],
            leadingInfo: false
        )

        let deviceRVURL = device.appendingPathComponent(rvRel)
        let stagedRVURL = staging.appendingPathComponent(rvRel)
        let stagedHeroSkinURL = staging.appendingPathComponent(heroSkinRel)

        try fm.createDirectory(at: deviceRVURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: stagedRVURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: stagedHeroSkinURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        try deviceRV.write(to: deviceRVURL)
        try modRV.write(to: stagedRVURL)
        try modHeroSkinBytes.write(to: stagedHeroSkinURL)

        let outcome = AovRVerSyncEngine.rebaseStagedRVerIfNeeded(
            stagingRoot: staging,
            targetBaseRoot: device,
            stagedRelativePaths: [rvRel, heroSkinRel]
        )

        XCTAssertEqual(outcome?.didRebase, true)
        XCTAssertEqual(outcome?.deviceVersion, "1.64.1.16|1838511")
        XCTAssertEqual(outcome?.modVersion, "1.64.1.15|1823833")
        XCTAssertEqual(outcome?.updatedList2Count, 1)

        let finalRV = try AovRVerSyncEngine.parseRVer(from: try Data(contentsOf: stagedRVURL))
        XCTAssertEqual(finalRV.versionStr, "1.64.1.16")
        XCTAssertEqual(finalRV.buildStr, "1838511")
        XCTAssertEqual(finalRV.list1.count, 1)
        XCTAssertEqual(finalRV.list2.count, 2)

        let l2ByPath = Dictionary(uniqueKeysWithValues: finalRV.list2.map { ($0.pathLower, $0) })
        XCTAssertEqual(l2ByPath["databin/client/actor/heroskin.bytes"]?.rawHash8,
                       AovRVerSyncEngine.signExtendedCRC32Bytes(modHeroSkinCRC))
        XCTAssertEqual(l2ByPath["databin/client/level/ressceneparticle.bytes"]?.rawHash8,
                       AovRVerSyncEngine.signExtendedCRC32Bytes(0xAABBCCDD))
    }

    func testRebaseRedirectMiloDatabinFrom15Onto16Device() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("RVerSyncMilo_\(UUID().uuidString)", isDirectory: true)
        let staging = tmp.appendingPathComponent("staging", isDirectory: true)
        let device = tmp.appendingPathComponent("device", isDirectory: true)
        defer {
            if fm.fileExists(atPath: tmp.path) {
                try? fm.removeItem(at: tmp)
            }
        }

        let rvRel = "Resources/1.64.1/assetbundle/resourceverificationinfosetall.assetbundle"
        let miloRel = "Resources/1.64.1/Vanhoc_Milo/VANHOC_MILO_3183B6A3DB2A2877"

        let modHeroSkinBytes = Data("MODDED_AOV_REDIRECT_HEROSKIN_BYTES".utf8)
        let modHeroSkinCRC = PatchZipConverter.crc32Checksum(modHeroSkinBytes)
        let miloZip = makeStoredZip(filename: "heroskin.bytes", content: modHeroSkinBytes)

        let deviceRV = try makeSyntheticRVerBundle(
            version: "1.64.1.16",
            build: "1838511",
            list1: [("Behaviac.pkg.bytes", 0x68FA67C2CD5FCF0F)],
            list2: [
                ("Databin/Client/Actor/heroSkin.bytes", 0x0D78202E),
                ("Databin/Client/Level/ResSceneParticle.bytes", 0x99887766)
            ],
            leadingInfo: true
        )
        let modRV = try makeSyntheticRVerBundle(
            version: "1.64.1.15",
            build: "1823833",
            list1: [("Behaviac.pkg.bytes", 0x68FA67C2CD5FCF0F)],
            list2: [
                ("Databin/Client/Actor/heroSkin.bytes", modHeroSkinCRC),
                ("Databin/Client/Level/ResSceneParticle.bytes", 0x11223344)
            ],
            leadingInfo: false
        )

        let deviceRVURL = device.appendingPathComponent(rvRel)
        let stagedRVURL = staging.appendingPathComponent(rvRel)
        let stagedMiloURL = staging.appendingPathComponent(miloRel)

        try fm.createDirectory(at: deviceRVURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: stagedRVURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: stagedMiloURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        try deviceRV.write(to: deviceRVURL)
        try modRV.write(to: stagedRVURL)
        try miloZip.write(to: stagedMiloURL)

        let outcome = AovRVerSyncEngine.rebaseStagedRVerIfNeeded(
            stagingRoot: staging,
            targetBaseRoot: device,
            stagedRelativePaths: [rvRel, miloRel]
        )

        XCTAssertEqual(outcome?.didRebase, true)
        XCTAssertEqual(outcome?.updatedList2Count, 1)

        let finalRV = try AovRVerSyncEngine.parseRVer(from: try Data(contentsOf: stagedRVURL))
        let l2ByPath = Dictionary(uniqueKeysWithValues: finalRV.list2.map { ($0.pathLower, $0) })
        XCTAssertEqual(l2ByPath["databin/client/actor/heroskin.bytes"]?.rawHash8,
                       AovRVerSyncEngine.signExtendedCRC32Bytes(modHeroSkinCRC))
        XCTAssertEqual(l2ByPath["databin/client/level/ressceneparticle.bytes"]?.rawHash8,
                       AovRVerSyncEngine.signExtendedCRC32Bytes(0x99887766))
    }

    func testSkipsRebaseWhenVersionsMatch() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("RVerSyncSame_\(UUID().uuidString)", isDirectory: true)
        let staging = tmp.appendingPathComponent("staging", isDirectory: true)
        let device = tmp.appendingPathComponent("device", isDirectory: true)
        defer {
            if fm.fileExists(atPath: tmp.path) {
                try? fm.removeItem(at: tmp)
            }
        }

        let rvRel = "Resources/1.64.1/assetbundle/resourceverificationinfosetall.assetbundle"
        let deviceRV = try makeSyntheticRVerBundle(
            version: "1.64.1.16",
            build: "1838511",
            list1: [("Behaviac.pkg.bytes", 0x68FA67C2CD5FCF0F)],
            list2: [("Databin/Client/Actor/heroSkin.bytes", 0x0D78202E)],
            leadingInfo: true
        )
        let modRV = try makeSyntheticRVerBundle(
            version: "1.64.1.16",
            build: "1838511",
            list1: [("Behaviac.pkg.bytes", 0x68FA67C2CD5FCF0F)],
            list2: [("Databin/Client/Actor/heroSkin.bytes", 0x55667788)],
            leadingInfo: false
        )

        let deviceRVURL = device.appendingPathComponent(rvRel)
        let stagedRVURL = staging.appendingPathComponent(rvRel)
        try fm.createDirectory(at: deviceRVURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: stagedRVURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try deviceRV.write(to: deviceRVURL)
        try modRV.write(to: stagedRVURL)

        let outcome = AovRVerSyncEngine.rebaseStagedRVerIfNeeded(
            stagingRoot: staging,
            targetBaseRoot: device,
            stagedRelativePaths: [rvRel]
        )

        XCTAssertEqual(outcome?.didRebase, false)
        XCTAssertEqual(outcome?.skippedReason, "same_version")
        XCTAssertEqual(try Data(contentsOf: stagedRVURL), modRV)
    }
}

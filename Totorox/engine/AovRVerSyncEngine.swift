import Foundation
import Compression

/// Tự động đồng bộ `ResourceVerificationInfoSetAll.assetbundle` (`RVer`) của gói mod
/// theo đúng bản `RVer` gốc đang có trên thiết bị ngay trước khi ghi đè.
///
/// Khi Garena ra hotfix nhỏ (VD `.15 -> .16` đổi `ResSceneParticle.bytes`), gói mod cũ
/// vẫn giữ `RVer` cũ dẫn đến popup `BattleResourceCheckSystem_Restore_Tips` ngoài sảnh
/// và ép tải lại tài nguyên. Engine này giữ nguyên `versionStr`, `buildStr`, toàn bộ
/// `list1` (303 file `.pkg.bytes`) và các bảng `list2` không bị mod từ `RVer` gốc trên máy,
/// chỉ cập nhật `int64` sign-extended CRC32 cho đúng các bảng `Databin/**/*.bytes`
/// mà gói mod thực sự mang theo (cả file trực tiếp lẫn gói `Vanhoc_Milo/*` ZIP_STORED).
public enum AovRVerSyncEngine {

    public struct RVerEntry: Equatable, Sendable {
        public let path: String
        public let hashOffset: Int
        public let rawHash8: Data

        public var pathLower: String {
            path.replacingOccurrences(of: "\\", with: "/")
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                .lowercased()
        }

        public var basenameLower: String {
            (pathLower as NSString).lastPathComponent
        }

        public var crc32Low: UInt32 {
            guard rawHash8.count >= 4 else { return 0 }
            return rawHash8.withUnsafeBytes { ptr in
                ptr.loadUnaligned(fromByteOffset: 0, as: UInt32.self).littleEndian
            }
        }
    }

    public struct ParsedRVer: Sendable {
        public let unityFS: UnpackedUnityFS
        public let versionStr: String
        public let buildStr: String
        public let list1: [RVerEntry]
        public let list2: [RVerEntry]
    }

    public struct UnpackedUnityFS: Sendable {
        public let sizePos: Int
        public let header: Data
        public let infoRaw: Data
        public var payload: Data
    }

    public struct RebaseOutcome: Equatable, Sendable {
        public let didRebase: Bool
        public let deviceVersion: String
        public let modVersion: String
        public let updatedList2Count: Int
        public let skippedReason: String?
    }

    private static let rverFilenameLower = "resourceverificationinfosetall.assetbundle"
    private static let rvMarker: Data = Data([0x1E, 0x00, 0x00, 0x00]) + Data("ResourceVerificationInfoSetXML".utf8)
    private static let canonicalRVCab: Data = Data("CAB-72882a238a8526bf421e70d668f63511".utf8) + Data([0x00])

    // MARK: - High-level Staging Hooks

    /// Đồng bộ `RVer` trong thư mục `stagingRoot` của `.toto` trước khi commit vào `targetBaseRoot`.
    /// An toàn fail-open: nếu gói không có `RVer`, máy chưa có `RVer` gốc, hoặc cùng phiên bản/build
    /// thì giữ nguyên `RVer` của gói mod và không làm gián đoạn quá trình cài đặt.
    @discardableResult
    public static func rebaseStagedRVerIfNeeded(
        stagingRoot: URL,
        targetBaseRoot: URL,
        stagedRelativePaths: [String],
        log: ((String) -> Void)? = nil
    ) -> RebaseOutcome? {
        let mappings = stagedRelativePaths.map { (source: $0, destination: $0) }
        return rebaseStagedRVerIfNeeded(
            stagingRoot: stagingRoot,
            targetBaseRoot: targetBaseRoot,
            mappings: mappings,
            log: log
        )
    }

    /// Đồng bộ `RVer` trong thư mục staging của luồng ghi đè `.zip`/`.3105`/thư mục.
    @discardableResult
    public static func rebaseStagedRVerIfNeeded(
        stagingRoot: URL,
        targetBaseRoot: URL,
        mappings: [(source: String, destination: String)],
        log: ((String) -> Void)? = nil
    ) -> RebaseOutcome? {
        guard let rvPair = mappings.first(where: {
            normalizeRelativePath($0.destination).lowercased().hasSuffix(rverFilenameLower)
        }) else {
            return nil
        }

        let stagedRVerURL = stagingRoot.appendingPathComponent(rvPair.source, isDirectory: false)
        let deviceRVerURL = targetBaseRoot.appendingPathComponent(rvPair.destination, isDirectory: false)
        let fm = FileManager.default
        guard fm.fileExists(atPath: stagedRVerURL.path),
              fm.fileExists(atPath: deviceRVerURL.path) else {
            return nil
        }

        do {
            let deviceData = try Data(contentsOf: deviceRVerURL)
            let modData = try Data(contentsOf: stagedRVerURL)

            guard let deviceRV = try? parseRVer(from: deviceData),
                  let modRV = try? parseRVer(from: modData) else {
                log?("rver-sync: skip (unsupported or encrypted UnityFS format)")
                return RebaseOutcome(
                    didRebase: false,
                    deviceVersion: "",
                    modVersion: "",
                    updatedList2Count: 0,
                    skippedReason: "parse_unsupported"
                )
            }

            let deviceTag = "\(deviceRV.versionStr)|\(deviceRV.buildStr)"
            let modTag = "\(modRV.versionStr)|\(modRV.buildStr)"
            if deviceRV.versionStr == modRV.versionStr && deviceRV.buildStr == modRV.buildStr {
                return RebaseOutcome(
                    didRebase: false,
                    deviceVersion: deviceTag,
                    modVersion: modTag,
                    updatedList2Count: 0,
                    skippedReason: "same_version"
                )
            }

            let crcByRelLower = collectModDatabinCRC32(
                stagingRoot: stagingRoot,
                mappings: mappings,
                modRV: modRV,
                deviceRV: deviceRV
            )

            let (rebasedBytes, updatedCount) = try rebaseRVerData(
                deviceRVerData: deviceData,
                modDatabinCRCByRelLower: crcByRelLower
            )
            try rebasedBytes.write(to: stagedRVerURL, options: .atomic)
            log?("rver-sync: rebased RVer \(modTag) -> \(deviceTag) (updatedList2=\(updatedCount), collectedDatabins=\(crcByRelLower.count))")
            return RebaseOutcome(
                didRebase: true,
                deviceVersion: deviceTag,
                modVersion: modTag,
                updatedList2Count: updatedCount,
                skippedReason: nil
            )
        } catch {
            log?("rver-sync: skipped due to error: \(error.localizedDescription)")
            return RebaseOutcome(
                didRebase: false,
                deviceVersion: "",
                modVersion: "",
                updatedList2Count: 0,
                skippedReason: error.localizedDescription
            )
        }
    }

    // MARK: - Core RVer Rebase Logic

    /// Lấy `deviceRVerData` làm nền (bảo toàn 100% `versionStr`, `buildStr`, `list1` và các bảng `list2` Stock),
    /// chỉ ghi đè 8 byte `int64` sign-extended CRC32 cho đúng các đường dẫn trong `modDatabinCRCByRelLower`.
    public static func rebaseRVerData(
        deviceRVerData: Data,
        modDatabinCRCByRelLower: [String: UInt32]
    ) throws -> (data: Data, updatedCount: Int) {
        let parsed = try parseRVer(from: deviceRVerData)
        var payload = parsed.unityFS.payload
        var updatedCount = 0

        for entry in parsed.list2 {
            let hashBytes: Data
            if let newCRC = modDatabinCRCByRelLower[entry.pathLower] {
                hashBytes = signExtendedCRC32Bytes(newCRC)
                updatedCount += 1
            } else {
                hashBytes = signExtendedCRC32Bytes(entry.crc32Low)
            }
            guard entry.hashOffset >= 0, entry.hashOffset + 8 <= payload.count else {
                throw RVerError.corruptedLayout("list2 hash offset out of bounds")
            }
            payload.replaceSubrange(entry.hashOffset..<(entry.hashOffset + 8), with: hashBytes)
        }

        let packed = try packUnityFS(parsed.unityFS, payload: payload)
        return (packed, updatedCount)
    }

    /// Chuẩn `(Int64)(Int32(bitPattern: crc32))` little-endian 8 byte khớp `core_processor.patch_rver_list2_crc32`.
    public static func signExtendedCRC32Bytes(_ crc32: UInt32) -> Data {
        let signed32 = Int32(bitPattern: crc32)
        var signed64 = Int64(signed32).littleEndian
        return Data(bytes: &signed64, count: 8)
    }

    // MARK: - Databin CRC32 Collection (Direct + Vanhoc_Milo Redirect)

    private static func collectModDatabinCRC32(
        stagingRoot: URL,
        mappings: [(source: String, destination: String)],
        modRV: ParsedRVer,
        deviceRV: ParsedRVer
    ) -> [String: UInt32] {
        var result: [String: UInt32] = [:]
        let fm = FileManager.default

        // Lập chỉ mục tra cứu nhanh cho redirect Databin:
        // 1) (basenameLower, crc32) -> [pathLower] từ modRV.list2 (chính xác tuyệt đối)
        // 2) basenameLower -> [pathLower] từ deviceRV.list2 (fallback khi duy nhất)
        var modByBaseAndCRC: [String: Set<String>] = [:]
        for entry in modRV.list2 {
            let key = "\(entry.basenameLower)#\(entry.crc32Low)"
            modByBaseAndCRC[key, default: []].insert(entry.pathLower)
        }
        var deviceByBase: [String: Set<String>] = [:]
        for entry in deviceRV.list2 {
            deviceByBase[entry.basenameLower, default: []].insert(entry.pathLower)
        }

        for pair in mappings {
            let destNorm = normalizeRelativePath(pair.destination)
            let stripped = stripResourcesVersionPrefix(destNorm)
            let strippedLower = stripped.lowercased()
            let srcURL = stagingRoot.appendingPathComponent(pair.source, isDirectory: false)
            guard fm.fileExists(atPath: srcURL.path) else { continue }

            // 1) Direct Databin/**/*.bytes (VD bản HoK hoặc Pipeline Nhẹ)
            if strippedLower.hasPrefix("databin/") && strippedLower.hasSuffix(".bytes") {
                if let stats = try? PatchZipConverter.crc32Checksum(streamFrom: srcURL) {
                    result[strippedLower] = stats.crc32
                }
                continue
            }

            // 2) Redirect bundle Vanhoc_Milo/VANHOC_MILO_* (VD bản AoV RPack Redirect)
            if isRedirectBundlePath(strippedLower) {
                guard let zipData = try? Data(contentsOf: srcURL),
                      zipData.count >= 30 else { continue }
                let members = parseZipMemberCRC32s(zipData)
                for member in members {
                    let baseLower = (member.filename.replacingOccurrences(of: "\\", with: "/") as NSString)
                        .lastPathComponent
                        .lowercased()
                    guard baseLower.hasSuffix(".bytes") else { continue }

                    let exactKey = "\(baseLower)#\(member.crc32)"
                    if let matchedPaths = modByBaseAndCRC[exactKey], matchedPaths.count == 1,
                       let pathLower = matchedPaths.first {
                        result[pathLower] = member.crc32
                    } else if let devicePaths = deviceByBase[baseLower], devicePaths.count == 1,
                              let pathLower = devicePaths.first {
                        result[pathLower] = member.crc32
                    }
                }
            }
        }

        return result
    }

    private static func isRedirectBundlePath(_ relLower: String) -> Bool {
        relLower.hasPrefix("vanhoc_milo/")
            || relLower.contains("/vanhoc_milo/")
            || relLower.hasPrefix("totorox_mod/")
            || relLower.contains("/totorox_mod/")
            || relLower.hasPrefix("vannhoc_mod/")
            || relLower.contains("/vannhoc_mod/")
    }

    private static func normalizeRelativePath(_ path: String) -> String {
        path.replacingOccurrences(of: "\\", with: "/")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private static func stripResourcesVersionPrefix(_ normalizedPath: String) -> String {
        let lower = normalizedPath.lowercased()
        guard lower.hasPrefix("resources/") else { return normalizedPath }
        let parts = normalizedPath.split(separator: "/", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3 else { return normalizedPath }
        return String(parts[2])
    }

    private struct ZipMemberSummary {
        let filename: String
        let crc32: UInt32
    }

    /// Đọc nhanh `(filename, crc32)` từ Central Directory (hoặc Local File Header) của gói ZIP_STORED nhỏ.
    private static func parseZipMemberCRC32s(_ data: Data) -> [ZipMemberSummary] {
        // Thử đọc End of Central Directory (PK\x05\x06) để lấy CRC32 chuẩn kể cả khi có Data Descriptor
        if let eocdPos = findEOCD(in: data), eocdPos + 22 <= data.count {
            let entryCount = Int(readUInt16LE(data, at: eocdPos + 10))
            let cdSize = Int(readUInt32LE(data, at: eocdPos + 12))
            let cdOffset = Int(readUInt32LE(data, at: eocdPos + 16))
            if cdOffset >= 0, cdSize >= 0, cdOffset + cdSize <= data.count {
                var out: [ZipMemberSummary] = []
                var pos = cdOffset
                for _ in 0..<entryCount {
                    guard pos + 46 <= cdOffset + cdSize,
                          readUInt32LE(data, at: pos) == 0x02014B50 else { break }
                    let crc32 = readUInt32LE(data, at: pos + 16)
                    let nameLen = Int(readUInt16LE(data, at: pos + 28))
                    let extraLen = Int(readUInt16LE(data, at: pos + 30))
                    let commentLen = Int(readUInt16LE(data, at: pos + 32))
                    let nameStart = pos + 46
                    guard nameStart + nameLen <= data.count else { break }
                    let nameData = data.subdata(in: nameStart..<(nameStart + nameLen))
                    if let name = String(data: nameData, encoding: .utf8) ?? String(data: nameData, encoding: .isoLatin1) {
                        out.append(ZipMemberSummary(filename: name, crc32: crc32))
                    }
                    pos = nameStart + nameLen + extraLen + commentLen
                }
                if !out.isEmpty {
                    return out
                }
            }
        }

        // Fallback: đọc Local File Header đầu tiên (PK\x03\x04)
        guard data.count >= 30, readUInt32LE(data, at: 0) == 0x04034B50 else { return [] }
        let crc32 = readUInt32LE(data, at: 14)
        let nameLen = Int(readUInt16LE(data, at: 26))
        guard 30 + nameLen <= data.count else { return [] }
        let nameData = data.subdata(in: 30..<(30 + nameLen))
        guard let name = String(data: nameData, encoding: .utf8) else { return [] }
        return [ZipMemberSummary(filename: name, crc32: crc32)]
    }

    private static func findEOCD(in data: Data) -> Int? {
        guard data.count >= 22 else { return nil }
        let minPos = max(0, data.count - 65557)
        var pos = data.count - 22
        while pos >= minPos {
            if readUInt32LE(data, at: pos) == 0x06054B50 {
                return pos
            }
            pos -= 1
        }
        return nil
    }

    // MARK: - UnityFS v8 Unpack / Pack & RVer Parser

    public enum RVerError: Error, LocalizedError {
        case invalidUnityFS(String)
        case unsupportedFormat(String)
        case lz4Failed(String)
        case corruptedLayout(String)

        public var errorDescription: String? {
            switch self {
            case .invalidUnityFS(let msg): return "Invalid UnityFS: \(msg)"
            case .unsupportedFormat(let msg): return "Unsupported UnityFS: \(msg)"
            case .lz4Failed(let msg): return "LZ4 error: \(msg)"
            case .corruptedLayout(let msg): return "Corrupted RVer layout: \(msg)"
            }
        }
    }

    public static func parseRVer(from data: Data) throws -> ParsedRVer {
        let ufs = try unpackUnityFS(data)
        let p = ufs.payload
        guard let markerRange = p.range(of: rvMarker) else {
            throw RVerError.corruptedLayout("missing ResourceVerificationInfoSetXML marker")
        }

        // Marker 4 + 30 = 34 byte -> +2 byte căn 4-byte
        var pos = markerRange.upperBound + 2
        let versionStr = try readAlignedString(p, pos: &pos)
        let buildStr = try readAlignedString(p, pos: &pos)

        guard pos + 4 <= p.count else {
            throw RVerError.corruptedLayout("truncated list1 count")
        }
        let cnt1 = Int(readUInt32LE(p, at: pos))
        pos += 4
        guard cnt1 >= 0 && cnt1 <= 50_000 else {
            throw RVerError.corruptedLayout("invalid list1 count \(cnt1)")
        }
        var list1: [RVerEntry] = []
        list1.reserveCapacity(cnt1)
        for _ in 0..<cnt1 {
            let path = try readAlignedString(p, pos: &pos)
            guard pos + 8 <= p.count else {
                throw RVerError.corruptedLayout("truncated list1 hash")
            }
            let h8 = p.subdata(in: pos..<(pos + 8))
            list1.append(RVerEntry(path: path, hashOffset: pos, rawHash8: h8))
            pos += 8
        }

        guard pos + 4 <= p.count else {
            throw RVerError.corruptedLayout("truncated list2 count")
        }
        let cnt2 = Int(readUInt32LE(p, at: pos))
        pos += 4
        guard cnt2 >= 0 && cnt2 <= 50_000 else {
            throw RVerError.corruptedLayout("invalid list2 count \(cnt2)")
        }
        var list2: [RVerEntry] = []
        list2.reserveCapacity(cnt2)
        for _ in 0..<cnt2 {
            let path = try readAlignedString(p, pos: &pos)
            guard pos + 8 <= p.count else {
                throw RVerError.corruptedLayout("truncated list2 hash")
            }
            let h8 = p.subdata(in: pos..<(pos + 8))
            list2.append(RVerEntry(path: path, hashOffset: pos, rawHash8: h8))
            pos += 8
        }

        return ParsedRVer(
            unityFS: ufs,
            versionStr: versionStr,
            buildStr: buildStr,
            list1: list1,
            list2: list2
        )
    }

    public static func unpackUnityFS(_ data: Data) throws -> UnpackedUnityFS {
        let magic = Data("UnityFS\0".utf8)
        guard data.count >= 32, data.prefix(8) == magic else {
            throw RVerError.invalidUnityFS("missing UnityFS magic")
        }

        var pos = 12 // skip "UnityFS\0" + uint32 formatVersion
        for _ in 0..<2 {
            guard let nulIdx = data[pos...].firstIndex(of: 0) else {
                throw RVerError.invalidUnityFS("truncated version string")
            }
            pos = nulIdx + 1
        }
        guard pos + 20 <= data.count else {
            throw RVerError.invalidUnityFS("truncated header sizes")
        }

        let sizePos = pos
        let compInfoSz = Int(readUInt32BE(data, at: sizePos + 8))
        let uncompInfoSz = Int(readUInt32BE(data, at: sizePos + 12))
        let flags = readUInt32BE(data, at: sizePos + 16)

        if (flags & 0x400) != 0 {
            throw RVerError.unsupportedFormat("encrypted UnityFS flags=0x\(String(flags, radix: 16))")
        }
        let compType = flags & 0x3F
        if compType == 1 {
            throw RVerError.unsupportedFormat("LZMA UnityFS not supported for RVer sync")
        }

        let baseHdrEnd = (sizePos + 20 + 15) & ~15
        guard baseHdrEnd <= data.count else {
            throw RVerError.invalidUnityFS("header exceeds file length")
        }

        let infoAtEnd = (flags & 0x80) != 0
        let infoComp: Data
        let dataStart: Int
        let availEnd: Int
        if infoAtEnd {
            guard compInfoSz >= 0, compInfoSz <= data.count else {
                throw RVerError.invalidUnityFS("invalid trailing info size")
            }
            infoComp = data.subdata(in: (data.count - compInfoSz)..<data.count)
            dataStart = baseHdrEnd
            availEnd = data.count - compInfoSz
        } else {
            guard compInfoSz >= 0, baseHdrEnd + compInfoSz <= data.count else {
                throw RVerError.invalidUnityFS("invalid leading info size")
            }
            infoComp = data.subdata(in: baseHdrEnd..<(baseHdrEnd + compInfoSz))
            dataStart = (baseHdrEnd + compInfoSz + 15) & ~15
            availEnd = data.count
        }

        let infoRaw: Data
        if compType == 2 || compType == 3 {
            infoRaw = try lz4DecompressRaw(infoComp, uncompressedSize: uncompInfoSz)
        } else if compType == 0 {
            infoRaw = infoComp
        } else {
            throw RVerError.unsupportedFormat("unknown compression type \(compType)")
        }

        guard infoRaw.count >= 32 else {
            throw RVerError.invalidUnityFS("info_raw too short (\(infoRaw.count))")
        }

        let numBlocks = Int(readUInt32BE(infoRaw, at: 16))
        guard numBlocks >= 1, 20 + numBlocks * 12 <= infoRaw.count else {
            throw RVerError.invalidUnityFS("invalid block count \(numBlocks)")
        }

        var payload = Data()
        var cur = dataStart
        for bi in 0..<numBlocks {
            let bOff = 20 + bi * 12
            let bCompType = readUInt16BE(infoRaw, at: bOff) & 0x3F
            let bComp = Int(readUInt32BE(infoRaw, at: bOff + 4))
            let bU28 = Int(readUInt32BE(infoRaw, at: bOff + 8))
            let bUncomp = (bU28 > 0 && bU28 < 50_000_000) ? bU28 : bComp
            guard cur >= 0, bComp >= 0, cur + bComp <= availEnd else {
                throw RVerError.invalidUnityFS("block \(bi) out of range")
            }
            let blkData = data.subdata(in: cur..<(cur + bComp))
            cur += bComp

            var decBlk: Data
            if bCompType == 2 || bCompType == 3 {
                decBlk = try lz4DecompressRaw(blkData, uncompressedSize: bUncomp)
            } else if bCompType == 0 {
                decBlk = blkData.prefix(bUncomp)
            } else {
                throw RVerError.unsupportedFormat("unsupported block compType \(bCompType)")
            }

            if decBlk.count < bUncomp {
                decBlk.append(Data(count: bUncomp - decBlk.count))
            } else if decBlk.count > bUncomp {
                decBlk = decBlk.prefix(bUncomp)
            }
            payload.append(decBlk)
        }

        let normalizedInfoRaw: Data
        if numBlocks > 1 {
            let cab = extractCabName(from: infoRaw, numBlocks: numBlocks) ?? canonicalRVCab
            normalizedInfoRaw = synthSingleBlockInfoRaw(payloadSize: payload.count, cabWithNul: cab)
        } else {
            normalizedInfoRaw = infoRaw
        }

        return UnpackedUnityFS(
            sizePos: sizePos,
            header: data.subdata(in: 0..<baseHdrEnd),
            infoRaw: normalizedInfoRaw,
            payload: payload
        )
    }

    public static func packUnityFS(_ ufs: UnpackedUnityFS, payload: Data) throws -> Data {
        let compPayload = try lz4CompressRaw(payload)
        var ir = ufs.infoRaw
        guard ir.count >= 32 else {
            throw RVerError.invalidUnityFS("infoRaw too short to repack")
        }

        let prevUncomp = Int(readUInt32BE(ir, at: 28))
        writeUInt16BE(&ir, value: 2, at: 20)
        writeUInt32BE(&ir, value: UInt32(compPayload.count), at: 24)
        writeUInt32BE(&ir, value: UInt32(payload.count), at: 28)
        if ir.count >= 44 && payload.count != prevUncomp {
            writeUInt64BE(&ir, value: UInt64(payload.count), at: 36)
        }

        let newTail = try lz4CompressRaw(ir)
        var newHdr = ufs.header
        let totalSize = UInt64(newHdr.count + compPayload.count + newTail.count)
        writeUInt64BE(&newHdr, value: totalSize, at: ufs.sizePos)
        writeUInt32BE(&newHdr, value: UInt32(newTail.count), at: ufs.sizePos + 8)
        writeUInt32BE(&newHdr, value: UInt32(ir.count), at: ufs.sizePos + 12)
        writeUInt32BE(&newHdr, value: 0x00C2, at: ufs.sizePos + 16)

        var out = Data(capacity: Int(totalSize))
        out.append(newHdr)
        out.append(compPayload)
        out.append(newTail)
        return out
    }

    private static func extractCabName(from infoRaw: Data, numBlocks: Int) -> Data? {
        let nodesPos = 20 + numBlocks * 12
        guard nodesPos + 24 < infoRaw.count,
              readUInt32BE(infoRaw, at: nodesPos) >= 1 else {
            return nil
        }
        let cabStart = nodesPos + 24
        guard let cabEnd = infoRaw[cabStart...].firstIndex(of: 0), cabEnd > cabStart else {
            return nil
        }
        return infoRaw.subdata(in: cabStart..<(cabEnd + 1))
    }

    private static func synthSingleBlockInfoRaw(payloadSize: Int, cabWithNul: Data) -> Data {
        var ir = Data(count: 16) // 16-byte hash
        appendUInt32BE(&ir, 1) // num_blocks = 1
        appendUInt16BE(&ir, 2) // block flags = LZ4
        appendUInt16BE(&ir, 0) // padding
        appendUInt32BE(&ir, UInt32(payloadSize)) // comp placeholder
        appendUInt32BE(&ir, UInt32(payloadSize)) // uncomp
        appendUInt32BE(&ir, 1) // num_nodes = 1
        appendUInt64BE(&ir, UInt64(payloadSize)) // AoV node size (+36)
        appendUInt64BE(&ir, 0) // AoV node offset (+44)
        appendUInt32BE(&ir, 4) // node flags (+52)
        ir.append(cabWithNul)
        return ir
    }

    // MARK: - Raw LZ4 Block Codec (Apple Compression framework)

    public static func lz4DecompressRaw(_ compressed: Data, uncompressedSize: Int) throws -> Data {
        guard uncompressedSize > 0, uncompressedSize < 50_000_000 else {
            throw RVerError.lz4Failed("invalid uncompressedSize \(uncompressedSize)")
        }
        // Cấp dư 64 byte tránh quirk của Apple libcompression khi output vừa khít dst_size.
        let dstCapacity = uncompressedSize + 64
        var output = Data(count: dstCapacity)
        let decodedSize = output.withUnsafeMutableBytes { dstPtr -> Int in
            compressed.withUnsafeBytes { srcPtr -> Int in
                guard let dst = dstPtr.bindMemory(to: UInt8.self).baseAddress,
                      let src = srcPtr.bindMemory(to: UInt8.self).baseAddress else {
                    return 0
                }
                return compression_decode_buffer(
                    dst,
                    dstCapacity,
                    src,
                    compressed.count,
                    nil,
                    COMPRESSION_LZ4_RAW
                )
            }
        }
        guard decodedSize > 0 else {
            throw RVerError.lz4Failed("compression_decode_buffer returned 0")
        }
        output.count = min(decodedSize, uncompressedSize)
        return output
    }

    public static func lz4CompressRaw(_ raw: Data) throws -> Data {
        guard !raw.isEmpty else { return Data() }
        let maxDst = max(4096, raw.count * 2 + 256)
        var output = Data(count: maxDst)
        let encodedSize = output.withUnsafeMutableBytes { dstPtr -> Int in
            raw.withUnsafeBytes { srcPtr -> Int in
                guard let dst = dstPtr.bindMemory(to: UInt8.self).baseAddress,
                      let src = srcPtr.bindMemory(to: UInt8.self).baseAddress else {
                    return 0
                }
                return compression_encode_buffer(
                    dst,
                    maxDst,
                    src,
                    raw.count,
                    nil,
                    COMPRESSION_LZ4_RAW
                )
            }
        }
        if encodedSize > 0 {
            output.count = encodedSize
            return output
        }
        // Apple libcompression trả về 0 cho COMPRESSION_LZ4_RAW với dữ liệu ngắn/khó nén
        // (VD UnityFS infoRaw ~91 byte). Fallback sang LZ4 raw literal-only block chuẩn
        // 100% tương thích UnityFS LZ4_decompress_safe & compression_decode_buffer.
        return encodeLZ4LiteralOnlyBlock(raw)
    }

    private static func encodeLZ4LiteralOnlyBlock(_ raw: Data) -> Data {
        let count = raw.count
        var out = Data(capacity: count + (count / 255) + 4)
        if count < 15 {
            out.append(UInt8(count << 4))
        } else {
            out.append(0xF0)
            var rem = count - 15
            while rem >= 255 {
                out.append(255)
                rem -= 255
            }
            out.append(UInt8(rem))
        }
        out.append(raw)
        return out
    }

    // MARK: - Binary Helpers

    private static func readAlignedString(_ data: Data, pos: inout Int) throws -> String {
        guard pos + 4 <= data.count else {
            throw RVerError.corruptedLayout("truncated string length at \(pos)")
        }
        let len = Int(readUInt32LE(data, at: pos))
        pos += 4
        let aligned = (len + 3) & ~3
        guard len >= 0, len <= 4096, pos + aligned <= data.count else {
            throw RVerError.corruptedLayout("invalid string length \(len) at \(pos)")
        }
        let strData = data.subdata(in: pos..<(pos + len))
        pos += aligned
        return String(data: strData, encoding: .utf8) ?? ""
    }

    private static func readUInt16LE(_ data: Data, at offset: Int) -> UInt16 {
        data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt16.self).littleEndian }
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self).littleEndian }
    }

    private static func readUInt16BE(_ data: Data, at offset: Int) -> UInt16 {
        data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt16.self).bigEndian }
    }

    private static func readUInt32BE(_ data: Data, at offset: Int) -> UInt32 {
        data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self).bigEndian }
    }

    private static func writeUInt16BE(_ data: inout Data, value: UInt16, at offset: Int) {
        var v = value.bigEndian
        withUnsafeBytes(of: &v) { data.replaceSubrange(offset..<(offset + 2), with: $0) }
    }

    private static func writeUInt32BE(_ data: inout Data, value: UInt32, at offset: Int) {
        var v = value.bigEndian
        withUnsafeBytes(of: &v) { data.replaceSubrange(offset..<(offset + 4), with: $0) }
    }

    private static func writeUInt64BE(_ data: inout Data, value: UInt64, at offset: Int) {
        var v = value.bigEndian
        withUnsafeBytes(of: &v) { data.replaceSubrange(offset..<(offset + 8), with: $0) }
    }

    private static func appendUInt16BE(_ data: inout Data, _ value: UInt16) {
        var v = value.bigEndian
        withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
    }

    private static func appendUInt32BE(_ data: inout Data, _ value: UInt32) {
        var v = value.bigEndian
        withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
    }

    private static func appendUInt64BE(_ data: inout Data, _ value: UInt64) {
        var v = value.bigEndian
        withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
    }
}

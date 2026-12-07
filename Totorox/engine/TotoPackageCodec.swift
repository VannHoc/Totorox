import CryptoKit
import Darwin
import Foundation

// MARK: - Error Model (TOTO_SPEC_v1.md Section 8)

public enum TotoErrorCode: String, Equatable, CaseIterable, Sendable {
    case badMagic = "bad_magic"
    case badHeaderCRC = "bad_header_crc"
    case badHeader = "bad_header"
    case unsupportedVersion = "unsupported_version"
    case unsupportedFeature = "unsupported_feature"
    case sizeMismatch = "size_mismatch"
    case inconsistentHeader = "inconsistent_header"
    case limitExceeded = "limit_exceeded"
    case badSignature = "bad_signature"
    case badManifest = "bad_manifest"
    case badTOC = "bad_toc"
    case badPath = "bad_path"
    case keyRequired = "key_required"
    case authFailed = "auth_failed"
    case hashMismatch = "hash_mismatch"
    case policyDenied = "policy_denied"
    case noSpace = "no_space"
    case recoverNeeded = "recover_needed"
    case badJournal = "bad_journal"
    case accessDenied = "access_denied"
}

public struct TotoError: Error, LocalizedError, Equatable, Sendable {
    public let errorCode: TotoErrorCode
    public let message: String

    public var code: String { errorCode.rawValue }
    public var errorDescription: String? { message }

    public init(_ errorCode: TotoErrorCode, _ message: String) {
        self.errorCode = errorCode
        self.message = message
    }
}

// MARK: - Constants & Models

public enum TotoConstants {
    public static let magic = Data([0x54, 0x4F, 0x54, 0x4F, 0x31, 0x00, 0x00, 0x00]) // "TOTO1\0\0\0"
    public static let headerLength = 72
    public static let formatVersion: UInt16 = 1
    public static let readerVersion: UInt16 = 1

    public static let flagEncrypted: UInt16 = 0x01
    public static let flagServerKey: UInt16 = 0x02
    public static let flagPassphraseKey: UInt16 = 0x04
    public static let flagSigned: UInt16 = 0x08
    public static let supportedFlags: UInt16 = flagEncrypted | flagSigned

    public static let signatureLength = 64
    public static let tagLength = 16
    public static let noncePrefixLength = 4

    public static let maxManifestLength = 256 * 1024
    public static let maxTOCLength = 16 * 1024 * 1024
    public static let maxTOCEntries = 50_000
    public static let minChunkSize: UInt32 = 64 * 1024
    public static let defaultChunkSize: UInt32 = 2 * 1024 * 1024
    public static let maxChunkSize: UInt32 = 8 * 1024 * 1024
    public static let maxFileRawSize: UInt64 = 1 << 34 // 16 GiB
    public static let maxPathChars = 1024
    public static let emptySHA256 = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"

    /// Khóa công khai Ed25519 chính chủ của Totorox (chỉ khóa công khai được nhúng trong app).
    public static let defaultTrustedPublicKeysHex: [String] = [
        "b92ec9465aa92d8c21593c7bb61a6476eb8efce4e69ea645522df5b7078daa15"
    ]

    public static var defaultTrustedPublicKeys: [Data] {
        defaultTrustedPublicKeysHex.compactMap { Data(totoHexString: $0) }
    }
}

public enum TotoRootAnchor: String, Equatable, Sendable {
    case documents = "Documents"
    case libraryCaches = "Library/Caches"
    case libraryApplicationSupport = "Library/Application Support"
    case containerRoot = "ContainerRoot"

    public var containerRelativePath: String {
        switch self {
        case .documents:
            return "Documents"
        case .libraryCaches:
            return "Library/Caches"
        case .libraryApplicationSupport:
            return "Library/Application Support"
        case .containerRoot:
            return ""
        }
    }

    public func baseURL(inside destRoot: URL) -> URL {
        let rel = containerRelativePath
        guard !rel.isEmpty else { return destRoot }
        return rel.split(separator: "/").reduce(destRoot) { $0.appendingPathComponent(String($1), isDirectory: true) }
    }
}

public enum TotoInstallMode: String, Equatable, Sendable {
    case mergeOverwrite = "merge_overwrite"
    case replaceDir = "replace_dir"
}

public enum TotoEntryOp: String, Equatable, Sendable {
    case put
    case delete
    case mkdir
}

public enum TotoCompression: String, Equatable, Sendable {
    case none
    case zstd
}

public struct TotoHeader: Equatable, Sendable {
    public let formatVersion: UInt16
    public let minReaderVersion: UInt16
    public let flags: UInt16
    public let reserved: UInt16
    public let packageUUID: Data
    public let chunkSize: UInt32
    public let noncePrefix: Data
    public let totalChunks: UInt64
    public let manifestLen: UInt32
    public let tocLen: UInt32
    public let payloadStoredLen: UInt64
    public let headerCRC64: UInt64

    public var isEncrypted: Bool { (flags & TotoConstants.flagEncrypted) != 0 }
    public var isSigned: Bool { (flags & TotoConstants.flagSigned) != 0 }

    public var packageUUIDValue: UUID {
        guard packageUUID.count == 16 else { return UUID() }
        return packageUUID.withUnsafeBytes { raw -> UUID in
            let bytes = raw.bindMemory(to: UInt8.self)
            return UUID(uuid: (
                bytes[0], bytes[1], bytes[2], bytes[3],
                bytes[4], bytes[5], bytes[6], bytes[7],
                bytes[8], bytes[9], bytes[10], bytes[11],
                bytes[12], bytes[13], bytes[14], bytes[15]
            ))
        }
    }
}

public struct TotoMeta: Equatable, Sendable {
    public let name: String
    public let author: String
    public let createdAt: String
    public let appKind: String?
}

public struct TotoTarget: Equatable, Sendable {
    public let bundleIDs: [String]
    public let rootAnchor: TotoRootAnchor
    public let installMode: TotoInstallMode
    public let replaceDirs: [String]
    public let backupBeforeWrite: Bool
    public let minAppVersion: String?
}

public struct TotoSecurityMetadata: Equatable, Sendable {
    public let cipher: String
    public let keyMode: String?
    public let requiresPassword: Bool
    public let kdfSaltB64: String?
    public let kdfIterations: Int?
    public let serverWrappedKeyB64: String?
    public let keyFingerprint: String?

    public init(
        cipher: String,
        keyMode: String? = nil,
        requiresPassword: Bool = false,
        kdfSaltB64: String? = nil,
        kdfIterations: Int? = nil,
        serverWrappedKeyB64: String? = nil,
        keyFingerprint: String? = nil
    ) {
        self.cipher = cipher
        self.keyMode = keyMode
        self.requiresPassword = requiresPassword
        self.kdfSaltB64 = kdfSaltB64
        self.kdfIterations = kdfIterations
        self.serverWrappedKeyB64 = serverWrappedKeyB64
        self.keyFingerprint = keyFingerprint
    }

    public var isHybridServerWrapped: Bool {
        keyMode == "toto-hybrid-a-v1" && (serverWrappedKeyB64?.isEmpty == false)
    }

    public func toEnvelopeJSON(packageID: String) throws -> String {
        var obj: [String: Any] = [
            "package_id": packageID.lowercased(),
            "cipher": cipher,
            "requires_password": requiresPassword,
        ]
        if let km = keyMode, !km.isEmpty { obj["key_mode"] = km }
        if let swk = serverWrappedKeyB64, !swk.isEmpty { obj["server_wrapped_key_b64"] = swk }
        if let salt = kdfSaltB64, !salt.isEmpty { obj["kdf_salt_b64"] = salt }
        if let iter = kdfIterations { obj["kdf_iterations"] = iter }
        if let fp = keyFingerprint, !fp.isEmpty { obj["key_fingerprint"] = fp }
        let data = try JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys, .withoutEscapingSlashes])
        return String(data: data, encoding: .utf8) ?? "{}"
    }
}

public struct TotoManifest: Equatable, Sendable {
    public let format: String
    public let version: Int
    public let meta: TotoMeta
    public let target: TotoTarget
    public let cipher: String
    public let security: TotoSecurityMetadata

    public init(
        format: String,
        version: Int,
        meta: TotoMeta,
        target: TotoTarget,
        cipher: String,
        security: TotoSecurityMetadata? = nil
    ) {
        self.format = format
        self.version = version
        self.meta = meta
        self.target = target
        self.cipher = cipher
        self.security = security ?? TotoSecurityMetadata(cipher: cipher)
    }
}

public struct TotoEntry: Equatable, Sendable {
    public let path: String
    public let op: TotoEntryOp
    public let compression: TotoCompression
    public let offset: UInt64
    public let rawSize: UInt64
    public let storedSize: UInt64
    public let sha256: String
}

public struct TotoExtractResult: Equatable, Sendable {
    public let files: [String]
    public let mkdirs: [String]
    public let deletes: [String]
    public let totalRawSize: UInt64
}

public struct TotoPolicyDecision: Equatable, Sendable {
    public let needsConfirmation: [String]
}

// MARK: - Strict RFC 8259 JSON Parser (Rejects Duplicate Keys, BOM, NaN/Infinity)

private enum StrictJSONValue {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([StrictJSONValue])
    case object([String: StrictJSONValue])
}

private struct StrictJSONParser {
    private let bytes: [UInt8]
    private var idx: Int = 0
    private let errorCode: TotoErrorCode
    private let label: String

    static func parse(_ data: Data, label: String, errorCode: TotoErrorCode) throws -> StrictJSONValue {
        // Spec section 1: UTF-8 without BOM
        if data.count >= 3, data[data.startIndex] == 0xEF, data[data.startIndex + 1] == 0xBB, data[data.startIndex + 2] == 0xBF {
            throw TotoError(errorCode, "\(label): UTF-8 BOM is not allowed")
        }
        guard String(data: data, encoding: .utf8) != nil else {
            throw TotoError(errorCode, "\(label): not valid UTF-8")
        }
        var parser = StrictJSONParser(bytes: Array(data), label: label, errorCode: errorCode)
        parser.skipWhitespace()
        let val = try parser.parseValue(depth: 0)
        parser.skipWhitespace()
        if parser.idx != parser.bytes.count {
            throw TotoError(errorCode, "\(label): trailing data after JSON")
        }
        return val
    }

    private init(bytes: [UInt8], label: String, errorCode: TotoErrorCode) {
        self.bytes = bytes
        self.label = label
        self.errorCode = errorCode
    }

    private mutating func skipWhitespace() {
        while idx < bytes.count {
            switch bytes[idx] {
            case 0x20, 0x09, 0x0A, 0x0D:
                idx += 1
            default:
                return
            }
        }
    }

    private mutating func parseValue(depth: Int) throws -> StrictJSONValue {
        guard depth <= 64 else {
            throw TotoError(errorCode, "\(label): JSON nesting too deep")
        }
        skipWhitespace()
        guard idx < bytes.count else {
            throw TotoError(errorCode, "\(label): unexpected end of JSON")
        }
        switch bytes[idx] {
        case 0x7B: // '{'
            return try parseObject(depth: depth + 1)
        case 0x5B: // '['
            return try parseArray(depth: depth + 1)
        case 0x22: // '"'
            return .string(try parseString())
        case 0x74: // 't'
            try expectLiteral([0x74, 0x72, 0x75, 0x65]) // true
            return .bool(true)
        case 0x66: // 'f'
            try expectLiteral([0x66, 0x61, 0x6C, 0x73, 0x65]) // false
            return .bool(false)
        case 0x6E: // 'n'
            try expectLiteral([0x6E, 0x75, 0x6C, 0x6C]) // null
            return .null
        case 0x2D, 0x30...0x39:
            return try parseNumber()
        default:
            throw TotoError(errorCode, "\(label): invalid JSON token at byte \(idx)")
        }
    }

    private mutating func expectLiteral(_ lit: [UInt8]) throws {
        guard idx + lit.count <= bytes.count else {
            throw TotoError(errorCode, "\(label): unexpected end of JSON")
        }
        for i in 0..<lit.count where bytes[idx + i] != lit[i] {
            throw TotoError(errorCode, "\(label): invalid JSON literal")
        }
        idx += lit.count
    }

    private mutating func parseObject(depth: Int) throws -> StrictJSONValue {
        idx += 1 // skip '{'
        skipWhitespace()
        var dict: [String: StrictJSONValue] = [:]
        if idx < bytes.count && bytes[idx] == 0x7D {
            idx += 1
            return .object(dict)
        }
        while true {
            skipWhitespace()
            guard idx < bytes.count && bytes[idx] == 0x22 else {
                throw TotoError(errorCode, "\(label): expected string key in object")
            }
            let key = try parseString()
            skipWhitespace()
            guard idx < bytes.count && bytes[idx] == 0x3A else { // ':'
                throw TotoError(errorCode, "\(label): expected ':' after key")
            }
            idx += 1
            let value = try parseValue(depth: depth)
            if dict[key] != nil {
                throw TotoError(errorCode, "\(label): duplicate JSON key '\(key)'")
            }
            dict[key] = value
            skipWhitespace()
            guard idx < bytes.count else {
                throw TotoError(errorCode, "\(label): unterminated object")
            }
            if bytes[idx] == 0x7D { // '}'
                idx += 1
                return .object(dict)
            }
            guard bytes[idx] == 0x2C else { // ','
                throw TotoError(errorCode, "\(label): expected ',' or '}' in object")
            }
            idx += 1
        }
    }

    private mutating func parseArray(depth: Int) throws -> StrictJSONValue {
        idx += 1 // skip '['
        skipWhitespace()
        var arr: [StrictJSONValue] = []
        if idx < bytes.count && bytes[idx] == 0x5D {
            idx += 1
            return .array(arr)
        }
        while true {
            let val = try parseValue(depth: depth)
            arr.append(val)
            skipWhitespace()
            guard idx < bytes.count else {
                throw TotoError(errorCode, "\(label): unterminated array")
            }
            if bytes[idx] == 0x5D { // ']'
                idx += 1
                return .array(arr)
            }
            guard bytes[idx] == 0x2C else {
                throw TotoError(errorCode, "\(label): expected ',' or ']' in array")
            }
            idx += 1
        }
    }

    private mutating func parseString() throws -> String {
        idx += 1 // skip '"'
        var scalars: [Unicode.Scalar] = []
        while idx < bytes.count {
            let b = bytes[idx]
            if b == 0x22 { // '"'
                idx += 1
                var result = ""
                result.unicodeScalars.append(contentsOf: scalars)
                return result
            }
            if b < 0x20 {
                throw TotoError(errorCode, "\(label): unescaped control character in string")
            }
            if b == 0x5C { // '\'
                idx += 1
                guard idx < bytes.count else {
                    throw TotoError(errorCode, "\(label): unterminated escape sequence")
                }
                let esc = bytes[idx]
                idx += 1
                switch esc {
                case 0x22: scalars.append("\"")
                case 0x5C: scalars.append("\\")
                case 0x2F: scalars.append("/")
                case 0x62: scalars.append("\u{08}")
                case 0x66: scalars.append("\u{0C}")
                case 0x6E: scalars.append("\n")
                case 0x72: scalars.append("\r")
                case 0x74: scalars.append("\t")
                case 0x75: // 'uXXXX'
                    let unit1 = try readHex4()
                    if (0xD800...0xDBFF).contains(unit1) {
                        guard idx + 6 <= bytes.count, bytes[idx] == 0x5C, bytes[idx + 1] == 0x75 else {
                            throw TotoError(errorCode, "\(label): unpaired high surrogate")
                        }
                        idx += 2
                        let unit2 = try readHex4()
                        guard (0xDC00...0xDFFF).contains(unit2) else {
                            throw TotoError(errorCode, "\(label): invalid low surrogate")
                        }
                        let cp = 0x10000 + ((UInt32(unit1) - 0xD800) << 10) + (UInt32(unit2) - 0xDC00)
                        guard let scalar = Unicode.Scalar(cp) else {
                            throw TotoError(errorCode, "\(label): invalid surrogate pair")
                        }
                        scalars.append(scalar)
                    } else if (0xDC00...0xDFFF).contains(unit1) {
                        throw TotoError(errorCode, "\(label): unexpected low surrogate")
                    } else if let scalar = Unicode.Scalar(unit1) {
                        scalars.append(scalar)
                    } else {
                        throw TotoError(errorCode, "\(label): invalid unicode scalar")
                    }
                default:
                    throw TotoError(errorCode, "\(label): invalid JSON escape")
                }
                continue
            }
            // Decode UTF-8 multi-byte sequence
            let seqLen: Int
            if b < 0x80 {
                seqLen = 1
            } else if (b & 0xE0) == 0xC0 {
                seqLen = 2
            } else if (b & 0xF0) == 0xE0 {
                seqLen = 3
            } else if (b & 0xF8) == 0xF0 {
                seqLen = 4
            } else {
                throw TotoError(errorCode, "\(label): invalid UTF-8 byte in string")
            }
            guard idx + seqLen <= bytes.count else {
                throw TotoError(errorCode, "\(label): truncated UTF-8 sequence")
            }
            let slice = bytes[idx..<(idx + seqLen)]
            guard let chunkStr = String(bytes: slice, encoding: .utf8), chunkStr.unicodeScalars.count == 1 else {
                throw TotoError(errorCode, "\(label): invalid UTF-8 sequence in string")
            }
            scalars.append(contentsOf: chunkStr.unicodeScalars)
            idx += seqLen
        }
        throw TotoError(errorCode, "\(label): unterminated string")
    }

    private mutating func readHex4() throws -> UInt16 {
        guard idx + 4 <= bytes.count else {
            throw TotoError(errorCode, "\(label): truncated \\uXXXX escape")
        }
        var v: UInt16 = 0
        for i in 0..<4 {
            let b = bytes[idx + i]
            let digit: UInt16
            if (0x30...0x39).contains(b) {
                digit = UInt16(b - 0x30)
            } else if (0x41...0x46).contains(b) {
                digit = UInt16(b - 0x41 + 10)
            } else if (0x61...0x66).contains(b) {
                digit = UInt16(b - 0x61 + 10)
            } else {
                throw TotoError(errorCode, "\(label): invalid hex in \\uXXXX escape")
            }
            v = (v << 4) | digit
        }
        idx += 4
        return v
    }

    private mutating func parseNumber() throws -> StrictJSONValue {
        let start = idx
        if bytes[idx] == 0x2D { idx += 1 } // '-'
        guard idx < bytes.count, (0x30...0x39).contains(bytes[idx]) else {
            throw TotoError(errorCode, "\(label): invalid JSON number")
        }
        if bytes[idx] == 0x30 {
            idx += 1
        } else {
            while idx < bytes.count && (0x30...0x39).contains(bytes[idx]) { idx += 1 }
        }
        var isFloat = false
        if idx < bytes.count && bytes[idx] == 0x2E { // '.'
            isFloat = true
            idx += 1
            guard idx < bytes.count, (0x30...0x39).contains(bytes[idx]) else {
                throw TotoError(errorCode, "\(label): invalid fraction in JSON number")
            }
            while idx < bytes.count && (0x30...0x39).contains(bytes[idx]) { idx += 1 }
        }
        if idx < bytes.count && (bytes[idx] == 0x65 || bytes[idx] == 0x45) { // 'e' / 'E'
            isFloat = true
            idx += 1
            if idx < bytes.count && (bytes[idx] == 0x2B || bytes[idx] == 0x2D) { idx += 1 }
            guard idx < bytes.count, (0x30...0x39).contains(bytes[idx]) else {
                throw TotoError(errorCode, "\(label): invalid exponent in JSON number")
            }
            while idx < bytes.count && (0x30...0x39).contains(bytes[idx]) { idx += 1 }
        }
        let numStr = String(bytes: bytes[start..<idx], encoding: .ascii)!
        if !isFloat, let intVal = Int64(numStr) {
            return .int(intVal)
        }
        guard let dblVal = Double(numStr), dblVal.isFinite else {
            throw TotoError(errorCode, "\(label): non-finite or overflow JSON number")
        }
        return .double(dblVal)
    }
}

// MARK: - Helpers (Endianness, Hex, Primitives)

private extension Data {
    init?(totoHexString hex: String) {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count % 2 == 0 else { return nil }
        var out = Data(capacity: cleaned.count / 2)
        var i = cleaned.startIndex
        while i < cleaned.endIndex {
            let next = cleaned.index(i, offsetBy: 2)
            guard let byte = UInt8(cleaned[i..<next], radix: 16) else { return nil }
            out.append(byte)
            i = next
        }
        self = out
    }

    func totoHexString() -> String {
        map { String(format: "%02x", $0) }.joined()
    }

    func readUInt16LE(at offset: Int) -> UInt16 {
        UInt16(self[startIndex + offset])
            | (UInt16(self[startIndex + offset + 1]) << 8)
    }

    func readUInt32LE(at offset: Int) -> UInt32 {
        UInt32(self[startIndex + offset])
            | (UInt32(self[startIndex + offset + 1]) << 8)
            | (UInt32(self[startIndex + offset + 2]) << 16)
            | (UInt32(self[startIndex + offset + 3]) << 24)
    }

    func readUInt64LE(at offset: Int) -> UInt64 {
        var val: UInt64 = 0
        for i in 0..<8 {
            val |= UInt64(self[startIndex + offset + i]) << (8 * i)
        }
        return val
    }

    mutating func appendUInt16LE(_ value: UInt16) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    mutating func appendUInt32LE(_ value: UInt32) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    mutating func appendUInt64LE(_ value: UInt64) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }
}

private func fileHandleReadExact(_ handle: FileHandle, count: Int) throws -> Data {
    if count == 0 { return Data() }
    var out = Data()
    out.reserveCapacity(count)
    while out.count < count {
        let chunk = try handle.read(upToCount: count - out.count) ?? Data()
        if chunk.isEmpty { break }
        out.append(chunk)
    }
    return out
}

// MARK: - Cryptographic & Checksum Primitives

public enum TotoPrimitives {
    private static let crc64Poly: UInt64 = 0x42F0E1EBA9EA3693
    private static let chunkKeyInfo = Data("TOTO1 chunk key".utf8)
    private static let aadPrefix = Data("TOTO1".utf8)

    public static func crc64WE(_ data: Data) -> UInt64 {
        var crc: UInt64 = 0xFFFFFFFFFFFFFFFF
        for byte in data {
            crc ^= UInt64(byte) << 56
            for _ in 0..<8 {
                if (crc & 0x8000000000000000) != 0 {
                    crc = (crc << 1) ^ crc64Poly
                } else {
                    crc <<= 1
                }
            }
        }
        return crc ^ 0xFFFFFFFFFFFFFFFF
    }

    public static func deriveChunkKey(masterKey: Data, packageUUID: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: masterKey),
            salt: packageUUID,
            info: chunkKeyInfo,
            outputByteCount: 32
        )
    }

    public static func chunkNonce(noncePrefix: Data, chunkIndex: UInt64) -> Data {
        var nonce = Data(capacity: 12)
        nonce.append(noncePrefix)
        nonce.appendUInt64LE(chunkIndex)
        return nonce
    }

    public static func chunkAAD(packageUUID: Data, chunkIndex: UInt64, isLast: Bool) -> Data {
        var aad = Data(capacity: 30)
        aad.append(aadPrefix)
        aad.append(packageUUID)
        aad.appendUInt64LE(chunkIndex)
        aad.append(isLast ? 0x01 : 0x00)
        return aad
    }

    public static func decryptChunk(
        chunkKey: SymmetricKey,
        noncePrefix: Data,
        packageUUID: Data,
        chunkIndex: UInt64,
        isLast: Bool,
        blob: Data
    ) throws -> Data {
        guard blob.count >= TotoConstants.tagLength else {
            throw TotoError(.authFailed, "chunk \(chunkIndex) shorter than GCM tag")
        }
        let nonceData = chunkNonce(noncePrefix: noncePrefix, chunkIndex: chunkIndex)
        guard let nonce = try? AES.GCM.Nonce(data: nonceData) else {
            throw TotoError(.authFailed, "invalid GCM nonce for chunk \(chunkIndex)")
        }
        let ciphertext = blob.prefix(blob.count - TotoConstants.tagLength)
        let tag = blob.suffix(TotoConstants.tagLength)
        let aad = chunkAAD(packageUUID: packageUUID, chunkIndex: chunkIndex, isLast: isLast)
        do {
            let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
            return try AES.GCM.open(box, using: chunkKey, authenticating: aad)
        } catch {
            throw TotoError(.authFailed, "chunk \(chunkIndex) failed authentication")
        }
    }

    public static func encryptChunk(
        chunkKey: SymmetricKey,
        noncePrefix: Data,
        packageUUID: Data,
        chunkIndex: UInt64,
        isLast: Bool,
        plaintext: Data
    ) throws -> Data {
        let nonceData = chunkNonce(noncePrefix: noncePrefix, chunkIndex: chunkIndex)
        guard let nonce = try? AES.GCM.Nonce(data: nonceData) else {
            throw TotoError(.authFailed, "invalid GCM nonce for chunk \(chunkIndex)")
        }
        let aad = chunkAAD(packageUUID: packageUUID, chunkIndex: chunkIndex, isLast: isLast)
        let box = try AES.GCM.seal(plaintext, using: chunkKey, nonce: nonce, authenticating: aad)
        return Data(box.ciphertext) + Data(box.tag)
    }
}

// MARK: - Path & Metadata Validation

public enum TotoValidator {
    public static func validateRelativePath(_ path: String) throws -> String {
        guard !path.isEmpty else {
            throw TotoError(.badPath, "path must be non-empty")
        }
        guard path.unicodeScalars.count <= TotoConstants.maxPathChars else {
            throw TotoError(.badPath, "path exceeds max length")
        }
        for scalar in path.unicodeScalars {
            if scalar.value <= 0x1F || scalar.value == 0x7F {
                throw TotoError(.badPath, "path contains control character")
            }
        }
        if path.contains("\\") {
            throw TotoError(.badPath, "backslash not allowed in path")
        }
        if path.hasPrefix("/") {
            throw TotoError(.badPath, "absolute path not allowed")
        }
        // CRITICAL: compare raw UTF-8 bytes because Swift String.== performs canonical equivalence!
        let nfc = path.precomposedStringWithCanonicalMapping
        if !path.utf8.elementsEqual(nfc.utf8) {
            throw TotoError(.badPath, "path must be NFC-normalized")
        }
        let segments = path.split(separator: "/", omittingEmptySubsequences: false)
        for seg in segments {
            if seg.isEmpty || seg == "." || seg == ".." {
                throw TotoError(.badPath, "illegal path segment in '\(path)'")
            }
            if seg.utf8.count > 255 {
                throw TotoError(.badPath, "path segment exceeds 255 UTF-8 bytes")
            }
        }
        return path
    }

    /// Chuẩn hóa URL qua `realpath(3)` trên tổ tiên sâu nhất đã tồn tại, rồi nối lại phần đường dẫn chưa tạo.
    private static func realpathNormalizedURL(for url: URL) -> URL {
        let std = url.standardizedFileURL
        var cur = std
        var missingTail: [String] = []
        while true {
            var st = stat()
            if lstat(cur.path, &st) == 0, let rp = Darwin.realpath(cur.path, nil) {
                defer { free(rp) }
                var out = URL(fileURLWithPath: String(cString: rp)).standardizedFileURL
                for seg in missingTail.reversed() {
                    out.appendPathComponent(seg)
                }
                return out.standardizedFileURL
            }
            if cur.path == "/" || cur.path.isEmpty {
                return std
            }
            let name = cur.lastPathComponent
            if name.isEmpty || name == "/" {
                return std
            }
            missingTail.append(name)
            cur = cur.deletingLastPathComponent().standardizedFileURL
        }
    }

    public static func safeJoin(base: URL, relativePath: String) throws -> URL {
        _ = try validateRelativePath(relativePath)
        let resolvedBase = realpathNormalizedURL(for: base)
        var target = resolvedBase
        for seg in relativePath.split(separator: "/") {
            target.appendPathComponent(String(seg))
            var st = stat()
            if lstat(target.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFLNK {
                throw TotoError(.badPath, "symlink not allowed in path: '\(relativePath)'")
            }
        }
        let resolvedTarget = realpathNormalizedURL(for: target)
        let baseStr = resolvedBase.path.hasSuffix("/") ? resolvedBase.path : resolvedBase.path + "/"
        guard resolvedTarget.path == resolvedBase.path || resolvedTarget.path.hasPrefix(baseStr) else {
            throw TotoError(.badPath, "path escapes target folder: '\(relativePath)'")
        }
        return resolvedTarget
    }

    private static func isValidBundleID(_ id: String) -> Bool {
        if id == "*" { return true }
        let scalars = Array(id.unicodeScalars)
        guard scalars.count >= 1, scalars.count <= 127 else { return false }
        let first = scalars[0].value
        let isAlnum = (0x30...0x39).contains(first) || (0x41...0x5A).contains(first) || (0x61...0x7A).contains(first)
        guard isAlnum else { return false }
        for s in scalars.dropFirst() {
            let v = s.value
            let ok = (0x30...0x39).contains(v)
                || (0x41...0x5A).contains(v)
                || (0x61...0x7A).contains(v)
                || v == 0x2E // '.'
                || v == 0x2D // '-'
            if !ok { return false }
        }
        return true
    }

    private static func isLowerHex64(_ str: String) -> Bool {
        guard str.utf8.count == 64 else { return false }
        for b in str.utf8 {
            let ok = (0x30...0x39).contains(b) || (0x61...0x66).contains(b)
            if !ok { return false }
        }
        return true
    }

    public static func parseHeader(_ data: Data) throws -> TotoHeader {
        // Exact spec section 3 check order:
        // 1. length < 72 -> size_mismatch
        guard data.count >= TotoConstants.headerLength else {
            throw TotoError(.sizeMismatch, "file shorter than 72-byte header")
        }
        let raw = Data(data.prefix(TotoConstants.headerLength))
        // 2. magic != MAGIC -> bad_magic
        let magic = raw.prefix(8)
        guard magic == TotoConstants.magic else {
            throw TotoError(.badMagic, "not a .toto file (bad magic)")
        }
        let fmtVer = raw.readUInt16LE(at: 0x08)
        let minReader = raw.readUInt16LE(at: 0x0A)
        let flags = raw.readUInt16LE(at: 0x0C)
        let reserved = raw.readUInt16LE(at: 0x0E)
        let pkgUUID = Data(raw[0x10..<0x20])
        let chunkSize = raw.readUInt32LE(at: 0x20)
        let noncePrefix = Data(raw[0x24..<0x28])
        let totalChunks = raw.readUInt64LE(at: 0x28)
        let manifestLen = raw.readUInt32LE(at: 0x30)
        let tocLen = raw.readUInt32LE(at: 0x34)
        let payloadStoredLen = raw.readUInt64LE(at: 0x38)
        let headerCRC = raw.readUInt64LE(at: 0x40)

        // 3. min_reader_version > READER_VERSION -> unsupported_version
        guard minReader <= TotoConstants.readerVersion else {
            throw TotoError(
                .unsupportedVersion,
                "package needs reader version \(minReader); supported up to \(TotoConstants.readerVersion)"
            )
        }
        // 4. CRC64/WE over first 64 bytes -> bad_header_crc
        let computedCRC = TotoPrimitives.crc64WE(Data(raw.prefix(64)))
        guard computedCRC == headerCRC else {
            throw TotoError(.badHeaderCRC, "header CRC mismatch")
        }
        // 5. min_reader_version < 1 or format_version < min_reader_version -> bad_header
        guard minReader >= 1 && fmtVer >= minReader else {
            throw TotoError(.badHeader, "invalid version fields")
        }
        // 6. unsupported flags -> unsupported_feature
        guard (flags & ~TotoConstants.supportedFlags) == 0 else {
            throw TotoError(.unsupportedFeature, "unsupported header flags")
        }
        // 7. reserved != 0 -> bad_header
        guard reserved == 0 else {
            throw TotoError(.badHeader, "reserved field must be 0")
        }
        // 8. chunk_size out of range -> bad_header
        guard chunkSize >= TotoConstants.minChunkSize && chunkSize <= TotoConstants.maxChunkSize else {
            throw TotoError(.badHeader, "chunk_size out of range")
        }
        // 9. manifest_len / toc_len limits -> limit_exceeded; zero -> bad_header
        if Int(manifestLen) > TotoConstants.maxManifestLength {
            throw TotoError(.limitExceeded, "manifest exceeds max length")
        }
        if Int(tocLen) > TotoConstants.maxTOCLength {
            throw TotoError(.limitExceeded, "TOC exceeds max length")
        }
        if manifestLen == 0 || tocLen == 0 {
            throw TotoError(.badHeader, "manifest/TOC cannot be empty")
        }

        return TotoHeader(
            formatVersion: fmtVer,
            minReaderVersion: minReader,
            flags: flags,
            reserved: reserved,
            packageUUID: pkgUUID,
            chunkSize: chunkSize,
            noncePrefix: noncePrefix,
            totalChunks: totalChunks,
            manifestLen: manifestLen,
            tocLen: tocLen,
            payloadStoredLen: payloadStoredLen,
            headerCRC64: headerCRC
        )
    }

    public static func parseManifest(_ data: Data, header: TotoHeader) throws -> TotoManifest {
        let rootVal = try StrictJSONParser.parse(data, label: "manifest", errorCode: .badManifest)
        guard case .object(let m) = rootVal else {
            throw TotoError(.badManifest, "manifest must be a JSON object")
        }
        guard case .string("toto") = m["format"] else {
            throw TotoError(.badManifest, "manifest.format must be 'toto'")
        }
        guard case .int(let ver) = m["version"], ver == Int64(header.formatVersion) else {
            throw TotoError(.badManifest, "manifest.version must equal header format_version")
        }

        // meta
        guard case .object(let metaObj) = m["meta"] else {
            throw TotoError(.badManifest, "manifest.meta missing")
        }
        guard case .string(let name) = metaObj["name"],
              (1...200).contains(name.unicodeScalars.count) else {
            throw TotoError(.badManifest, "meta.name invalid")
        }
        let author: String
        if let aVal = metaObj["author"] {
            guard case .string(let aStr) = aVal, aStr.unicodeScalars.count <= 200 else {
                throw TotoError(.badManifest, "meta.author invalid")
            }
            author = aStr
        } else {
            author = ""
        }
        let createdAt: String
        if let cVal = metaObj["created_at"] {
            guard case .string(let cStr) = cVal else {
                throw TotoError(.badManifest, "meta.created_at invalid")
            }
            createdAt = cStr
        } else {
            createdAt = ""
        }
        var appKind: String? = nil
        if let akVal = metaObj["app_kind"], case .string(let akStr) = akVal {
            appKind = akStr
        }

        // target
        guard case .object(let tObj) = m["target"] else {
            throw TotoError(.badManifest, "manifest.target missing")
        }
        guard case .array(let rawIDs) = tObj["bundle_ids"],
              (1...32).contains(rawIDs.count) else {
            throw TotoError(.badManifest, "target.bundle_ids invalid")
        }
        var bundleIDs: [String] = []
        bundleIDs.reserveCapacity(rawIDs.count)
        for item in rawIDs {
            guard case .string(let bid) = item, isValidBundleID(bid) else {
                throw TotoError(.badManifest, "invalid bundle_id entry")
            }
            bundleIDs.append(bid)
        }
        guard Set(bundleIDs).count == bundleIDs.count else {
            throw TotoError(.badManifest, "duplicate bundle_ids")
        }
        guard case .string(let anchorRaw) = tObj["root_anchor"],
              let rootAnchor = TotoRootAnchor(rawValue: anchorRaw) else {
            throw TotoError(.badManifest, "target.root_anchor invalid")
        }
        guard case .string(let modeRaw) = tObj["install_mode"],
              let installMode = TotoInstallMode(rawValue: modeRaw) else {
            throw TotoError(.badManifest, "target.install_mode invalid")
        }
        let backupBeforeWrite: Bool
        if let bbw = tObj["backup_before_write"] {
            guard case .bool(let b) = bbw else {
                throw TotoError(.badManifest, "backup_before_write must be boolean")
            }
            backupBeforeWrite = b
        } else {
            backupBeforeWrite = true
        }
        var minAppVersion: String? = nil
        if let mav = tObj["min_app_version"] {
            switch mav {
            case .null: minAppVersion = nil
            case .string(let s): minAppVersion = s
            default: throw TotoError(.badManifest, "min_app_version must be string")
            }
        }
        var replaceDirs: [String] = []
        if let rdVal = tObj["replace_dirs"] {
            guard case .array(let rdArr) = rdVal else {
                throw TotoError(.badManifest, "replace_dirs must be array")
            }
            for elem in rdArr {
                guard case .string(let dStr) = elem else {
                    throw TotoError(.badManifest, "replace_dirs item must be string")
                }
                do {
                    replaceDirs.append(try validateRelativePath(dStr))
                } catch {
                    throw TotoError(.badManifest, "replace_dirs invalid path: \(dStr)")
                }
            }
        }
        if installMode == .replaceDir {
            guard !replaceDirs.isEmpty else {
                throw TotoError(.badManifest, "install_mode replace_dir needs replace_dirs")
            }
        } else {
            guard replaceDirs.isEmpty else {
                throw TotoError(.badManifest, "replace_dirs only allowed with replace_dir")
            }
        }

        // security
        guard case .object(let sObj) = m["security"] else {
            throw TotoError(.badManifest, "manifest.security missing")
        }
        guard case .string(let cipher) = sObj["cipher"],
              cipher == "none" || cipher == "aes-256-gcm-chunked" else {
            throw TotoError(.badManifest, "security.cipher invalid")
        }
        guard (cipher != "none") == header.isEncrypted else {
            throw TotoError(.badManifest, "security.cipher does not match ENCRYPTED flag")
        }

        let keyMode: String? = {
            if case .string(let s) = sObj["key_mode"] { return s }
            return nil
        }()
        let requiresPassword: Bool = {
            if case .bool(let b) = sObj["requires_password"] { return b }
            return false
        }()
        let kdfSaltB64: String? = {
            if case .string(let s) = sObj["kdf_salt_b64"] { return s }
            return nil
        }()
        let kdfIterations: Int? = {
            if case .int(let n) = sObj["kdf_iterations"] { return Int(n) }
            return nil
        }()
        let serverWrappedKeyB64: String? = {
            if case .string(let s) = sObj["server_wrapped_key_b64"] { return s }
            return nil
        }()
        let keyFingerprint: String? = {
            if case .string(let s) = sObj["key_fingerprint"] { return s }
            return nil
        }()
        let secMeta = TotoSecurityMetadata(
            cipher: cipher,
            keyMode: keyMode,
            requiresPassword: requiresPassword,
            kdfSaltB64: kdfSaltB64,
            kdfIterations: kdfIterations,
            serverWrappedKeyB64: serverWrappedKeyB64,
            keyFingerprint: keyFingerprint
        )

        return TotoManifest(
            format: "toto",
            version: Int(ver),
            meta: TotoMeta(name: name, author: author, createdAt: createdAt, appKind: appKind),
            target: TotoTarget(
                bundleIDs: bundleIDs,
                rootAnchor: rootAnchor,
                installMode: installMode,
                replaceDirs: replaceDirs,
                backupBeforeWrite: backupBeforeWrite,
                minAppVersion: minAppVersion
            ),
            cipher: cipher,
            security: secMeta
        )
    }

    public static func parseTOC(_ data: Data) throws -> [TotoEntry] {
        let rootVal = try StrictJSONParser.parse(data, label: "TOC", errorCode: .badTOC)
        guard case .object(let tocObj) = rootVal,
              Set(tocObj.keys) == ["entries"],
              case .array(let rawEntries) = tocObj["entries"] else {
            throw TotoError(.badTOC, "TOC must be {'entries': [...]}")
        }
        if rawEntries.count > TotoConstants.maxTOCEntries {
            throw TotoError(.limitExceeded, "too many TOC entries")
        }

        let putKeys: Set<String> = ["path", "op", "compression", "offset", "raw_size", "stored_size", "sha256"]
        let otherKeys: Set<String> = ["path", "op"]

        var entries: [TotoEntry] = []
        entries.reserveCapacity(rawEntries.count)
        var runningOffset: UInt64 = 0

        for item in rawEntries {
            guard case .object(let obj) = item else {
                throw TotoError(.badTOC, "TOC entry must be an object")
            }
            guard case .string(let opStr) = obj["op"],
                  let op = TotoEntryOp(rawValue: opStr) else {
                throw TotoError(.badTOC, "TOC entry op invalid")
            }
            let keys = Set(obj.keys)
            guard keys == (op == .put ? putKeys : otherKeys) else {
                throw TotoError(.badTOC, "TOC entry for op '\(opStr)' has wrong fields")
            }
            guard case .string(let rawPath) = obj["path"] else {
                throw TotoError(.badPath, "path must be string")
            }
            let path = try validateRelativePath(rawPath)

            if op != .put {
                entries.append(TotoEntry(path: path, op: op, compression: .none, offset: 0, rawSize: 0, storedSize: 0, sha256: ""))
                continue
            }

            guard case .string(let compStr) = obj["compression"],
                  let comp = TotoCompression(rawValue: compStr) else {
                throw TotoError(.badTOC, "compression invalid")
            }
            guard case .int(let offI) = obj["offset"], offI >= 0, UInt64(offI) <= TotoConstants.maxFileRawSize,
                  case .int(let rawI) = obj["raw_size"], rawI >= 0, UInt64(rawI) <= TotoConstants.maxFileRawSize,
                  case .int(let stoI) = obj["stored_size"], stoI >= 0, UInt64(stoI) <= TotoConstants.maxFileRawSize else {
                throw TotoError(.badTOC, "size/offset field invalid")
            }
            let off = UInt64(offI)
            let rawSz = UInt64(rawI)
            let stoSz = UInt64(stoI)

            guard case .string(let sha) = obj["sha256"], isLowerHex64(sha) else {
                throw TotoError(.badTOC, "sha256 must be 64 lowercase hex")
            }
            guard off == runningOffset else {
                throw TotoError(.badTOC, "TOC offsets must be contiguous in entry order")
            }
            if comp == .none {
                guard rawSz == stoSz else {
                    throw TotoError(.badTOC, "raw_size must equal stored_size when compression is none")
                }
            }
            if stoSz == 0 {
                guard comp == .none && rawSz == 0 else {
                    throw TotoError(.badTOC, "empty file must be compression none")
                }
            }
            if rawSz == 0 {
                guard sha == TotoConstants.emptySHA256 else {
                    throw TotoError(.badTOC, "sha256 of empty file is fixed")
                }
            }
            runningOffset += stoSz
            entries.append(TotoEntry(path: path, op: .put, compression: comp, offset: off, rawSize: rawSz, storedSize: stoSz, sha256: sha))
        }

        try checkPathConflicts(entries)
        return entries
    }

    public static func checkPathConflicts(_ entries: [TotoEntry]) throws {
        var byFold: [String: TotoEntry] = [:]
        byFold.reserveCapacity(entries.count)
        for entry in entries {
            let folded = entry.path.folding(options: .caseInsensitive, locale: nil)
            if byFold[folded] != nil {
                throw TotoError(.badPath, "duplicate path (case-insensitive): '\(entry.path)'")
            }
            byFold[folded] = entry
        }
        for entry in entries {
            let segs = entry.path.folding(options: .caseInsensitive, locale: nil).split(separator: "/")
            if segs.count <= 1 { continue }
            for i in 1..<segs.count {
                let prefix = segs[0..<i].joined(separator: "/")
                if let parent = byFold[prefix], parent.op != .mkdir {
                    throw TotoError(.badPath, "'\(entry.path)' is inside '\(parent.path)' which is a file or deleted")
                }
            }
        }
    }

    public static func checkAnchorPaths(manifest: TotoManifest, entries: [TotoEntry]) throws {
        guard manifest.target.rootAnchor == .containerRoot else { return }
        for entry in entries {
            let top = entry.path.split(separator: "/").first.map(String.init) ?? ""
            guard top == "Documents" || top == "Library" else {
                throw TotoError(.badPath, "ContainerRoot paths must start with Documents/ or Library/: '\(entry.path)'")
            }
            if entry.op == .delete && !entry.path.contains("/") {
                throw TotoError(.badPath, "cannot delete a whole top-level folder")
            }
        }
        for dir in manifest.target.replaceDirs {
            let top = dir.split(separator: "/").first.map(String.init) ?? ""
            guard (top == "Documents" || top == "Library") && dir.contains("/") else {
                throw TotoError(.badPath, "bad replace_dirs entry for ContainerRoot: '\(dir)'")
            }
        }
    }
}

// MARK: - Trust Policy (Spec Section 9)

public enum TotoPolicy {
    public static func check(
        reader: TotoReader,
        targetBundleID: String,
        allowedBundleIDs: Set<String>
    ) throws -> TotoPolicyDecision {
        let target = reader.manifest.target
        let wildcard = target.bundleIDs.contains("*")
        if !wildcard && !target.bundleIDs.contains(targetBundleID) {
            throw TotoError(.policyDenied, "this package is not meant for the selected app")
        }

        let risky: [(String, Bool)] = [
            ("wildcard bundle_ids ('*')", wildcard),
            ("ContainerRoot anchor", target.rootAnchor == .containerRoot),
            ("replace_dir install mode", target.installMode == .replaceDir),
            ("delete operations", reader.entries.contains { $0.op == .delete }),
        ]

        if !reader.trusted {
            for (reason, active) in risky where active {
                throw TotoError(.policyDenied, "unsigned/untrusted packages may not use: \(reason)")
            }
            guard allowedBundleIDs.contains(targetBundleID) else {
                throw TotoError(.policyDenied, "app is not in this application's whitelist")
            }
            return TotoPolicyDecision(needsConfirmation: [])
        }
        return TotoPolicyDecision(needsConfirmation: risky.compactMap { $0.1 ? $0.0 : nil })
    }
}

// MARK: - Streaming Reader

public final class TotoReader {
    public let header: TotoHeader
    public let manifest: TotoManifest
    public let entries: [TotoEntry]
    public let trusted: Bool
    public let totalRawSize: UInt64
    public let streamLength: UInt64

    private let fileHandle: FileHandle
    private let payloadStart: UInt64
    private let key: Data?
    private var isClosed = false

    private init(
        fileHandle: FileHandle,
        header: TotoHeader,
        manifest: TotoManifest,
        entries: [TotoEntry],
        trusted: Bool,
        key: Data?,
        payloadStart: UInt64,
        streamLength: UInt64
    ) {
        self.fileHandle = fileHandle
        self.header = header
        self.manifest = manifest
        self.entries = entries
        self.trusted = trusted
        self.key = key
        self.payloadStart = payloadStart
        self.streamLength = streamLength
        self.totalRawSize = entries.reduce(0) { $0 + ($1.op == .put ? $1.rawSize : 0) }
    }

    deinit {
        close()
    }

    public func close() {
        if !isClosed {
            try? fileHandle.close()
            isClosed = true
        }
    }

    /// Mở và kiểm tra toàn bộ metadata + chữ ký (chưa đụng payload, chưa cần key).
    public static func open(
        url: URL,
        key: Data? = nil,
        trustedPublicKeys: [Data] = TotoConstants.defaultTrustedPublicKeys
    ) throws -> TotoReader {
        let fh: FileHandle
        do {
            fh = try FileHandle(forReadingFrom: url)
        } catch {
            throw TotoError(.sizeMismatch, "cannot open .toto file: \(error.localizedDescription)")
        }

        var shouldCloseOnError = true
        defer {
            if shouldCloseOnError {
                try? fh.close()
            }
        }

        let fileSize = try fh.seekToEnd()
        try fh.seek(toOffset: 0)

        let rawHeader = try fileHandleReadExact(fh, count: TotoConstants.headerLength)
        let header = try TotoValidator.parseHeader(rawHeader)

        let sigLen = UInt64(header.isSigned ? TotoConstants.signatureLength : 0)
        var expectedSize = UInt64(TotoConstants.headerLength)
        for part in [UInt64(header.manifestLen), UInt64(header.tocLen), sigLen, header.payloadStoredLen] {
            let (next, overflow) = expectedSize.addingReportingOverflow(part)
            guard !overflow else {
                throw TotoError(.sizeMismatch, "declared package size overflows UInt64")
            }
            expectedSize = next
        }
        guard fileSize == expectedSize else {
            throw TotoError(.sizeMismatch, "file size \(fileSize) != expected \(expectedSize)")
        }

        let manifestData = try fileHandleReadExact(fh, count: Int(header.manifestLen))
        let tocData = try fileHandleReadExact(fh, count: Int(header.tocLen))
        guard manifestData.count == Int(header.manifestLen), tocData.count == Int(header.tocLen) else {
            throw TotoError(.sizeMismatch, "truncated manifest or TOC")
        }

        var trusted = false
        if header.isSigned {
            let sigData = try fileHandleReadExact(fh, count: TotoConstants.signatureLength)
            guard sigData.count == TotoConstants.signatureLength else {
                throw TotoError(.sizeMismatch, "truncated signature")
            }
            var signedMessage = Data(capacity: rawHeader.count + manifestData.count + tocData.count)
            signedMessage.append(rawHeader)
            signedMessage.append(manifestData)
            signedMessage.append(tocData)

            for pkRaw in trustedPublicKeys where pkRaw.count == 32 {
                if let pubKey = try? Curve25519.Signing.PublicKey(rawRepresentation: pkRaw),
                   pubKey.isValidSignature(sigData, for: signedMessage) {
                    trusted = true
                    break
                }
            }
            if !trusted {
                throw TotoError(.badSignature, "signature invalid or signer not trusted")
            }
        }

        let payloadStart = try fh.offset()
        let manifest = try TotoValidator.parseManifest(manifestData, header: header)
        let entries = try TotoValidator.parseTOC(tocData)
        try TotoValidator.checkAnchorPaths(manifest: manifest, entries: entries)

        let streamLen = entries.reduce(UInt64(0)) { $0 + ($1.op == .put ? $1.storedSize : 0) }
        let cs = UInt64(header.chunkSize)
        let expectedChunks: UInt64 = streamLen == 0 ? 0 : (streamLen + cs - 1) / cs
        guard header.totalChunks == expectedChunks else {
            throw TotoError(.inconsistentHeader, "total_chunks does not match TOC")
        }
        let expectedPayload = streamLen + (header.isEncrypted ? UInt64(TotoConstants.tagLength) * expectedChunks : 0)
        guard header.payloadStoredLen == expectedPayload else {
            throw TotoError(.inconsistentHeader, "payload_stored_len does not match TOC")
        }

        shouldCloseOnError = false
        return TotoReader(
            fileHandle: fh,
            header: header,
            manifest: manifest,
            entries: entries,
            trusted: trusted,
            key: key,
            payloadStart: payloadStart,
            streamLength: streamLen
        )
    }

    /// Giải nén dạng stream từng chunk vào `stagingDirectory` và kiểm tra SHA-256 từng file.
    /// Nếu có bất kỳ lỗi nào xảy ra, thư mục `stagingDirectory` sẽ bị xóa sạch.
    public func extract(to stagingDirectory: URL) throws -> TotoExtractResult {
        let fm = FileManager.default
        if fm.fileExists(atPath: stagingDirectory.path) {
            let existing = (try? fm.contentsOfDirectory(atPath: stagingDirectory.path)) ?? []
            if !existing.isEmpty {
                throw TotoError(.badJournal, "staging directory must be empty")
            }
        }
        try fm.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)

        var chunkKey: SymmetricKey? = nil
        if header.isEncrypted {
            guard let k = key, k.count == 32 else {
                try? fm.removeItem(at: stagingDirectory)
                throw TotoError(.keyRequired, "this package is encrypted: a 32-byte key is required")
            }
            chunkKey = TotoPrimitives.deriveChunkKey(masterKey: k, packageUUID: header.packageUUID)
        }

        let putQueue = entries.filter { $0.op == .put && $0.storedSize > 0 }
        var queueIndex = 0
        var activeEntry: TotoEntry? = nil
        var activeHandle: FileHandle? = nil
        var activeHasher: SHA256? = nil
        var activeRemaining: UInt64 = 0
        var activeRawWritten: UInt64 = 0

        func closeActiveHandle() {
            if let h = activeHandle {
                try? h.close()
                activeHandle = nil
            }
        }

        do {
            try fileHandle.seek(toOffset: payloadStart)

            for chunkIdx in 0..<header.totalChunks {
                let offsetInStream = chunkIdx * UInt64(header.chunkSize)
                let plainLen = min(UInt64(header.chunkSize), streamLength - offsetInStream)
                let storedLen = plainLen + UInt64(header.isEncrypted ? TotoConstants.tagLength : 0)

                let rawBlob = try fileHandleReadExact(fileHandle, count: Int(storedLen))
                guard rawBlob.count == Int(storedLen) else {
                    throw TotoError(.sizeMismatch, "payload truncated at chunk \(chunkIdx)")
                }

                let plainChunk: Data
                if let ck = chunkKey {
                    plainChunk = try TotoPrimitives.decryptChunk(
                        chunkKey: ck,
                        noncePrefix: header.noncePrefix,
                        packageUUID: header.packageUUID,
                        chunkIndex: chunkIdx,
                        isLast: chunkIdx == (header.totalChunks - 1),
                        blob: rawBlob
                    )
                } else {
                    plainChunk = rawBlob
                }

                var pos = 0
                while pos < plainChunk.count {
                    if activeEntry == nil {
                        guard queueIndex < putQueue.count else {
                            throw TotoError(.sizeMismatch, "payload longer than TOC describes")
                        }
                        let entry = putQueue[queueIndex]
                        if entry.compression == .zstd {
                            throw TotoError(.unsupportedFeature, "compression 'zstd' is not supported in Swift v1")
                        }
                        let destURL = try TotoValidator.safeJoin(base: stagingDirectory, relativePath: entry.path)
                        try fm.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                        fm.createFile(atPath: destURL.path, contents: nil)
                        let outHandle = try FileHandle(forWritingTo: destURL)
                        activeEntry = entry
                        activeHandle = outHandle
                        activeHasher = SHA256()
                        activeRemaining = entry.storedSize
                        activeRawWritten = 0
                    }

                    let take = min(UInt64(plainChunk.count - pos), activeRemaining)
                    let slice = plainChunk[plainChunk.index(plainChunk.startIndex, offsetBy: pos)..<plainChunk.index(plainChunk.startIndex, offsetBy: pos + Int(take))]
                    let sliceData = Data(slice)

                    activeRawWritten += take
                    if let cur = activeEntry, activeRawWritten > cur.rawSize {
                        throw TotoError(.sizeMismatch, "\(cur.path): output larger than raw_size")
                    }
                    try activeHandle?.write(contentsOf: sliceData)
                    activeHasher?.update(data: sliceData)

                    pos += Int(take)
                    activeRemaining -= take

                    if activeRemaining == 0, let finishedEntry = activeEntry {
                        closeActiveHandle()
                        if activeRawWritten != finishedEntry.rawSize {
                            throw TotoError(.sizeMismatch, "\(finishedEntry.path): size differs from raw_size")
                        }
                        let digestHex = activeHasher?.finalize().map { String(format: "%02x", $0) }.joined() ?? ""
                        if digestHex != finishedEntry.sha256 {
                            throw TotoError(.hashMismatch, "\(finishedEntry.path): sha256 mismatch")
                        }
                        activeEntry = nil
                        activeHasher = nil
                        queueIndex += 1
                    }
                }
            }

            if activeEntry != nil || queueIndex < putQueue.count {
                throw TotoError(.sizeMismatch, "payload shorter than TOC describes")
            }

            var files: [String] = []
            var mkdirs: [String] = []
            var deletes: [String] = []

            for entry in entries {
                switch entry.op {
                case .put:
                    files.append(entry.path)
                    if entry.storedSize == 0 {
                        let emptyURL = try TotoValidator.safeJoin(base: stagingDirectory, relativePath: entry.path)
                        try fm.createDirectory(at: emptyURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                        fm.createFile(atPath: emptyURL.path, contents: Data())
                    }
                case .mkdir:
                    mkdirs.append(entry.path)
                    let dirURL = try TotoValidator.safeJoin(base: stagingDirectory, relativePath: entry.path)
                    try fm.createDirectory(at: dirURL, withIntermediateDirectories: true)
                case .delete:
                    deletes.append(entry.path)
                }
            }

            return TotoExtractResult(files: files, mkdirs: mkdirs, deletes: deletes, totalRawSize: totalRawSize)
        } catch {
            closeActiveHandle()
            try? fm.removeItem(at: stagingDirectory)
            throw error
        }
    }
}

// MARK: - Streaming Writer (v1 Plain / Unsigned On-Device)

public final class TotoPackageWriter {
    public struct EncryptionContext: Sendable {
        public let packageUUID: UUID
        public let contentKey: Data
        public let keyMode: String
        public let requiresPassword: Bool
        public let kdfSaltB64: String?
        public let kdfIterations: Int?
        public let serverWrappedKeyB64: String
        public let keyFingerprint: String

        public init(
            packageUUID: UUID,
            contentKey: Data,
            keyMode: String = "toto-hybrid-a-v1",
            requiresPassword: Bool,
            kdfSaltB64: String? = nil,
            kdfIterations: Int? = nil,
            serverWrappedKeyB64: String,
            keyFingerprint: String
        ) {
            self.packageUUID = packageUUID
            self.contentKey = contentKey
            self.keyMode = keyMode
            self.requiresPassword = requiresPassword
            self.kdfSaltB64 = kdfSaltB64
            self.kdfIterations = kdfIterations
            self.serverWrappedKeyB64 = serverWrappedKeyB64
            self.keyFingerprint = keyFingerprint
        }
    }

    public struct Options: Sendable {
        public let name: String
        public let author: String
        public let bundleIDs: [String]
        public let rootAnchor: TotoRootAnchor
        public let installMode: TotoInstallMode
        public let replaceDirs: [String]
        public let backupBeforeWrite: Bool
        public let minAppVersion: String?
        public let appKind: String?
        public let createdAt: String?
        public let chunkSize: UInt32
        public let encryption: EncryptionContext?

        public init(
            name: String,
            author: String = "Totorox",
            bundleIDs: [String] = ["com.garena.game.kgvn"],
            rootAnchor: TotoRootAnchor = .documents,
            installMode: TotoInstallMode = .mergeOverwrite,
            replaceDirs: [String] = [],
            backupBeforeWrite: Bool = true,
            minAppVersion: String? = nil,
            appKind: String? = nil,
            createdAt: String? = nil,
            chunkSize: UInt32 = TotoConstants.defaultChunkSize,
            encryption: EncryptionContext? = nil
        ) {
            self.name = name
            self.author = author
            self.bundleIDs = bundleIDs
            self.rootAnchor = rootAnchor
            self.installMode = installMode
            self.replaceDirs = replaceDirs
            self.backupBeforeWrite = backupBeforeWrite
            self.minAppVersion = minAppVersion
            self.appKind = appKind
            self.createdAt = createdAt
            self.chunkSize = chunkSize
            self.encryption = encryption
        }
    }

    private let destinationURL: URL
    private let options: Options
    private let fileManager: FileManager
    private let spoolURL: URL
    private var spoolHandle: FileHandle?
    private var recordedEntries: [TotoEntry] = []
    private var seenFoldedPaths = Set<String>()
    private var runningOffset: UInt64 = 0
    private var finished = false

    public var totalEntriesWritten: Int {
        recordedEntries.count
    }

    public init(destinationURL: URL, options: Options, fileManager: FileManager = .default) throws {
        guard options.chunkSize >= TotoConstants.minChunkSize && options.chunkSize <= TotoConstants.maxChunkSize else {
            throw TotoError(.badHeader, "chunk_size out of range")
        }
        let parentDir = destinationURL.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: parentDir.path) {
            try fileManager.createDirectory(at: parentDir, withIntermediateDirectories: true)
        }
        let spool = parentDir.appendingPathComponent(".toto-spool-\(UUID().uuidString).tmp")
        if fileManager.fileExists(atPath: spool.path) {
            try? fileManager.removeItem(at: spool)
        }
        guard fileManager.createFile(atPath: spool.path, contents: nil) else {
            throw TotoError(.noSpace, "unable to create temporary .toto payload spool file")
        }
        do {
            self.spoolHandle = try FileHandle(forWritingTo: spool)
        } catch {
            try? fileManager.removeItem(at: spool)
            throw error
        }
        self.destinationURL = destinationURL
        self.options = options
        self.fileManager = fileManager
        self.spoolURL = spool
    }

    deinit {
        cancel()
    }

    public static func normalizeRelativePath(_ rawPath: String) -> String {
        let stripped = rawPath
            .replacingOccurrences(of: "\\", with: "/")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let cleaned = stripped
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)
            .joined(separator: "/")
        return cleaned.precomposedStringWithCanonicalMapping
    }

    public func add(path rawPath: String, data: Data) throws {
        try appendStreamedEntry(path: rawPath, expectedBytes: UInt64(data.count)) { consume in
            if !data.isEmpty {
                try consume(data)
            }
        }
    }

    public func addFile(path rawPath: String, from fileURL: URL) throws {
        let attrs = try fileManager.attributesOfItem(atPath: fileURL.path)
        let byteCount = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        let srcHandle = try FileHandle(forReadingFrom: fileURL)
        defer { try? srcHandle.close() }

        try appendStreamedEntry(path: rawPath, expectedBytes: byteCount) { consume in
            var remaining = byteCount
            let bufSize = 256 * 1024
            while remaining > 0 {
                let toRead = Int(min(remaining, UInt64(bufSize)))
                let chunk = try srcHandle.read(upToCount: toRead) ?? Data()
                if chunk.isEmpty { break }
                try consume(chunk)
                remaining -= UInt64(chunk.count)
            }
        }
    }

    public func addZipEntry(
        path rawPath: String,
        header: PatchZipConverter.ZipArchiveEntryHeader,
        from archiveHandle: FileHandle,
        archiveURL: URL,
        password: String? = nil
    ) throws {
        let expected = UInt64(header.uncompressedSize)
        if !header.isEncrypted && header.compressionMethod == 0 {
            try archiveHandle.seek(toOffset: header.payloadOffset)
            try appendStreamedEntry(path: rawPath, expectedBytes: expected) { consume in
                var remaining = expected
                let bufSize = 256 * 1024
                while remaining > 0 {
                    let toRead = Int(min(remaining, UInt64(bufSize)))
                    let chunk = try archiveHandle.read(upToCount: toRead) ?? Data()
                    if chunk.isEmpty {
                        throw TotoError(.sizeMismatch, "truncated stored ZIP entry: \(rawPath)")
                    }
                    try consume(chunk)
                    remaining -= UInt64(chunk.count)
                }
            }
            return
        }

        if !header.isEncrypted && header.compressionMethod == 8 {
            if expected == 0 && header.compressedSize == 0 {
                try add(path: rawPath, data: Data())
                return
            }
            let tmpEntryURL = spoolURL.deletingLastPathComponent()
                .appendingPathComponent(".toto-zentry-\(UUID().uuidString).tmp")
            defer { try? fileManager.removeItem(at: tmpEntryURL) }
            if ZIPArchiveExtractor.extractSingleEntry(
                archiveURL: archiveURL,
                payloadOffset: header.payloadOffset,
                compressedSize: UInt64(header.compressedSize),
                compressionMethod: header.compressionMethod,
                expectedSize: expected,
                expectedCRC32: header.crc32,
                to: tmpEntryURL
            ) {
                try addFile(path: rawPath, from: tmpEntryURL)
                return
            }
        }

        let extractedData: Data = try autoreleasepool {
            try PatchZipConverter.shared.extractZipEntry(
                header: header,
                from: archiveURL,
                password: password
            )
        }
        try add(path: rawPath, data: extractedData)
    }

    private func appendStreamedEntry(
        path rawPath: String,
        expectedBytes: UInt64,
        producer: ((Data) throws -> Void) throws -> Void
    ) throws {
        guard !finished, let outHandle = spoolHandle else {
            throw TotoError(.badJournal, "TotoPackageWriter already finished or cancelled")
        }
        guard recordedEntries.count < TotoConstants.maxTOCEntries else {
            throw TotoError(.limitExceeded, "too many TOC entries")
        }
        guard expectedBytes <= TotoConstants.maxFileRawSize else {
            throw TotoError(.limitExceeded, "entry exceeds max_file_raw_size")
        }

        let normPath = Self.normalizeRelativePath(rawPath)
        let cleanPath = try TotoValidator.validateRelativePath(normPath)
        let folded = cleanPath.folding(options: .caseInsensitive, locale: nil)
        guard seenFoldedPaths.insert(folded).inserted else {
            throw TotoError(.badPath, "duplicate path (case-insensitive): '\(cleanPath)'")
        }

        var hasher = SHA256()
        var actualWritten: UInt64 = 0
        try producer { chunk in
            guard !chunk.isEmpty else { return }
            let nextTotal = actualWritten + UInt64(chunk.count)
            guard nextTotal <= expectedBytes else {
                throw TotoError(.sizeMismatch, "\(cleanPath): streamed payload larger than expected")
            }
            try outHandle.write(contentsOf: chunk)
            hasher.update(data: chunk)
            actualWritten = nextTotal
        }
        guard actualWritten == expectedBytes else {
            throw TotoError(.sizeMismatch, "\(cleanPath): streamed payload truncated")
        }

        let digestHex: String = actualWritten == 0
            ? TotoConstants.emptySHA256
            : hasher.finalize().map { String(format: "%02x", $0) }.joined()
        let entry = TotoEntry(
            path: cleanPath,
            op: .put,
            compression: .none,
            offset: runningOffset,
            rawSize: actualWritten,
            storedSize: actualWritten,
            sha256: digestHex
        )
        recordedEntries.append(entry)
        runningOffset += actualWritten
    }

    @discardableResult
    public func finish() throws -> Int64 {
        guard !finished else {
            let sz = (try? destinationURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return Int64(sz)
        }
        guard let outSpool = spoolHandle else {
            throw TotoError(.badJournal, "TotoPackageWriter already cancelled")
        }
        try outSpool.synchronize()
        try outSpool.close()
        spoolHandle = nil

        try TotoValidator.checkPathConflicts(recordedEntries)

        let trimmedName = String(
            (options.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "Totorox Mod"
                : options.name.trimmingCharacters(in: .whitespacesAndNewlines)
            ).unicodeScalars.prefix(200)
        )
        let trimmedAuthor = String(
            options.author.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.prefix(200)
        )
        let cleanBundles: [String] = {
            var unique: [String] = []
            var seen = Set<String>()
            for raw in options.bundleIDs {
                let bid = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !bid.isEmpty, bid != "*", seen.insert(bid).inserted {
                    unique.append(bid)
                }
            }
            return Array((unique.isEmpty ? ["com.garena.game.kgvn"] : unique).prefix(32))
        }()
        let cleanCreatedAt: String = {
            if let existing = options.createdAt?.trimmingCharacters(in: .whitespacesAndNewlines), !existing.isEmpty {
                return existing
            }
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier: "en_US_POSIX")
            fmt.timeZone = TimeZone(secondsFromGMT: 0)
            fmt.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'"
            return fmt.string(from: Date())
        }()

        var metaDict: [String: Any] = [
            "name": trimmedName,
            "author": trimmedAuthor,
            "created_at": cleanCreatedAt,
        ]
        if let appKind = options.appKind?.trimmingCharacters(in: .whitespacesAndNewlines), !appKind.isEmpty {
            metaDict["app_kind"] = appKind
        }

        var targetDict: [String: Any] = [
            "bundle_ids": cleanBundles,
            "root_anchor": options.rootAnchor.rawValue,
            "install_mode": options.installMode.rawValue,
            "backup_before_write": options.backupBeforeWrite,
        ]
        if options.installMode == .replaceDir && !options.replaceDirs.isEmpty {
            targetDict["replace_dirs"] = options.replaceDirs
        }
        if let minVer = options.minAppVersion?.trimmingCharacters(in: .whitespacesAndNewlines), !minVer.isEmpty {
            targetDict["min_app_version"] = minVer
        }

        let cs = UInt64(options.chunkSize)
        let totalChunks: UInt64 = runningOffset == 0 ? 0 : (runningOffset + cs - 1) / cs

        let pkgUUIDObj = options.encryption?.packageUUID ?? UUID()
        let pkgUUID: Data = withUnsafeBytes(of: pkgUUIDObj.uuid) { Data($0) }

        var noncePrefix = Data(count: TotoConstants.noncePrefixLength)
        var flags: UInt16 = 0
        var securityDict: [String: Any] = ["cipher": "none"]
        let payloadStoredLen: UInt64
        var chunkKey: SymmetricKey? = nil

        if let enc = options.encryption {
            guard enc.contentKey.count == 32 else {
                throw TotoError(.badHeader, "encryption content key must be 32 bytes")
            }
            var npBytes = [UInt8](repeating: 0, count: TotoConstants.noncePrefixLength)
            let rndStatus = SecRandomCopyBytes(kSecRandomDefault, npBytes.count, &npBytes)
            guard rndStatus == errSecSuccess else {
                throw TotoError(.authFailed, "failed to generate random nonce prefix")
            }
            noncePrefix = Data(npBytes)
            flags = TotoConstants.flagEncrypted
            payloadStoredLen = runningOffset + totalChunks * UInt64(TotoConstants.tagLength)
            chunkKey = TotoPrimitives.deriveChunkKey(masterKey: enc.contentKey, packageUUID: pkgUUID)

            var encSec: [String: Any] = [
                "cipher": "aes-256-gcm-chunked",
                "nonce_prefix_b64": noncePrefix.base64EncodedString(),
                "chunk_size": options.chunkSize,
                "chunk_count": totalChunks,
                "key_mode": enc.keyMode,
                "requires_password": enc.requiresPassword,
                "server_wrapped_key_b64": enc.serverWrappedKeyB64,
                "key_fingerprint": enc.keyFingerprint,
            ]
            if let salt = enc.kdfSaltB64, !salt.isEmpty {
                encSec["kdf_salt_b64"] = salt
            }
            if let iter = enc.kdfIterations {
                encSec["kdf_iterations"] = iter
            }
            securityDict = encSec
        } else {
            payloadStoredLen = runningOffset
        }

        let manifestDict: [String: Any] = [
            "format": "toto",
            "version": 1,
            "meta": metaDict,
            "target": targetDict,
            "security": securityDict,
        ]
        let manifestData = try JSONSerialization.data(
            withJSONObject: manifestDict,
            options: [.sortedKeys, .withoutEscapingSlashes]
        )
        guard manifestData.count <= TotoConstants.maxManifestLength else {
            throw TotoError(.limitExceeded, "manifest exceeds max length")
        }

        let parsedManifest = try TotoValidator.parseManifest(
            manifestData,
            header: TotoHeader(
                formatVersion: 1,
                minReaderVersion: 1,
                flags: flags,
                reserved: 0,
                packageUUID: pkgUUID,
                chunkSize: options.chunkSize,
                noncePrefix: noncePrefix,
                totalChunks: totalChunks,
                manifestLen: UInt32(manifestData.count),
                tocLen: 1,
                payloadStoredLen: payloadStoredLen,
                headerCRC64: 0
            )
        )
        try TotoValidator.checkAnchorPaths(manifest: parsedManifest, entries: recordedEntries)

        let tocEntriesArray: [[String: Any]] = recordedEntries.map { entry in
            [
                "path": entry.path,
                "op": entry.op.rawValue,
                "compression": entry.compression.rawValue,
                "offset": entry.offset,
                "raw_size": entry.rawSize,
                "stored_size": entry.storedSize,
                "sha256": entry.sha256,
            ]
        }
        let tocData = try JSONSerialization.data(
            withJSONObject: ["entries": tocEntriesArray],
            options: [.sortedKeys, .withoutEscapingSlashes]
        )
        guard tocData.count <= TotoConstants.maxTOCLength else {
            throw TotoError(.limitExceeded, "TOC exceeds max length")
        }

        var headerPrefix = Data()
        headerPrefix.reserveCapacity(TotoConstants.headerLength)
        headerPrefix.append(TotoConstants.magic)
        headerPrefix.appendUInt16LE(TotoConstants.formatVersion)
        headerPrefix.appendUInt16LE(TotoConstants.readerVersion)
        headerPrefix.appendUInt16LE(flags)
        headerPrefix.appendUInt16LE(0) // reserved
        headerPrefix.append(pkgUUID)
        headerPrefix.appendUInt32LE(options.chunkSize)
        headerPrefix.append(noncePrefix)
        headerPrefix.appendUInt64LE(totalChunks)
        headerPrefix.appendUInt32LE(UInt32(manifestData.count))
        headerPrefix.appendUInt32LE(UInt32(tocData.count))
        headerPrefix.appendUInt64LE(payloadStoredLen)
        let crc64 = TotoPrimitives.crc64WE(headerPrefix)
        var fullHeader = headerPrefix
        fullHeader.appendUInt64LE(crc64)

        let stagingURL = destinationURL.deletingLastPathComponent()
            .appendingPathComponent(".toto-stage-\(UUID().uuidString).tmp")
        if fileManager.fileExists(atPath: stagingURL.path) {
            try? fileManager.removeItem(at: stagingURL)
        }
        guard fileManager.createFile(atPath: stagingURL.path, contents: nil) else {
            throw TotoError(.noSpace, "unable to create .toto staging output file")
        }
        defer { try? fileManager.removeItem(at: stagingURL) }

        do {
            let finalHandle = try FileHandle(forWritingTo: stagingURL)
            var finalClosed = false
            defer {
                if !finalClosed { try? finalHandle.close() }
            }
            try finalHandle.write(contentsOf: fullHeader)
            try finalHandle.write(contentsOf: manifestData)
            try finalHandle.write(contentsOf: tocData)

            if runningOffset > 0 {
                let spoolRead = try FileHandle(forReadingFrom: spoolURL)
                defer { try? spoolRead.close() }
                if let activeChunkKey = chunkKey {
                    for chunkIdx in 0..<totalChunks {
                        let offsetInStream = chunkIdx * cs
                        let plainLen = Int(min(cs, runningOffset - offsetInStream))
                        var plainChunk = Data()
                        plainChunk.reserveCapacity(plainLen)
                        while plainChunk.count < plainLen {
                            let part = try spoolRead.read(upToCount: plainLen - plainChunk.count) ?? Data()
                            if part.isEmpty { break }
                            plainChunk.append(part)
                        }
                        guard plainChunk.count == plainLen else {
                            throw TotoError(.sizeMismatch, "spool truncated while encrypting chunk \(chunkIdx)")
                        }
                        let encryptedBlob = try TotoPrimitives.encryptChunk(
                            chunkKey: activeChunkKey,
                            noncePrefix: noncePrefix,
                            packageUUID: pkgUUID,
                            chunkIndex: chunkIdx,
                            isLast: (chunkIdx + 1) == totalChunks,
                            plaintext: plainChunk
                        )
                        try finalHandle.write(contentsOf: encryptedBlob)
                    }
                } else {
                    while true {
                        let chunk = try spoolRead.read(upToCount: 1024 * 1024) ?? Data()
                        if chunk.isEmpty { break }
                        try finalHandle.write(contentsOf: chunk)
                    }
                }
            }
            try finalHandle.synchronize()
            try finalHandle.close()
            finalClosed = true

            try? fileManager.removeItem(at: spoolURL)
            if fileManager.fileExists(atPath: destinationURL.path) {
                try fileManager.removeItem(at: destinationURL)
            }
            try fileManager.moveItem(at: stagingURL, to: destinationURL)
            finished = true

            let finalSize = (try? destinationURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return Int64(finalSize)
        } catch {
            try? fileManager.removeItem(at: stagingURL)
            throw error
        }
    }

    public func cancel() {
        guard !finished else { return }
        if let h = spoolHandle {
            try? h.close()
            spoolHandle = nil
        }
        try? fileManager.removeItem(at: spoolURL)
        finished = true
    }
}

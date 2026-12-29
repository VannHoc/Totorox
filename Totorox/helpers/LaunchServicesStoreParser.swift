import Foundation
import Darwin

/// Kết quả giải mã một file LaunchServices `*.csstore`, port từ
/// WQFiles 0.9.19 (`WQLaunchServices.m`).
///
/// Khác với bộ lọc byte cũ trong `LaunchServicesCandidateExtractor` (chỉ tìm
/// chuỗi bundle-id), snapshot này đọc đúng cấu trúc record/string của store:
///  - `bundleIDByContainerPath`: `<private container> -> bundle id` (map trực tiếp UUID → app)
///  - `displayNameByBundleID` / `bundleNameByBundleID`: tên app đã lọc ký tự điều khiển
///  - `bundlePathByBundleID`: đường dẫn `.app`
///  - `groupIDByContainerPath`: `<private AppGroup UUID> -> group id`
///
/// Không có tác dụng phụ lên UI; caller quyết định dùng map hay fallback.
struct LSStoreSnapshot {
    let identifiers: [String]
    let bundleIDByContainerPath: [String: String]
    let pathByBundleID: [String: String]
    let displayNameByBundleID: [String: String]
    let bundleNameByBundleID: [String: String]
    let bundlePathByBundleID: [String: String]
    let groupIDByContainerPath: [String: String]
    let layout: String
    let containerPathCount: Int
}

enum LaunchServicesStoreParser {

    // MARK: - Giới hạn (theo reference, tránh store lỗi làm treo/tốn RAM)
    private static let minStoreBytes = 0x1000
    private static let maxStoreBytes = 64 * 1024 * 1024
    private static let maxStringID: UInt32 = 0x0100_0000
    private static let maxBundleRecords = 100_000
    private static let maxDecodedStrings = 200_000
    private static let maxDecodedStringBytes = 8 * 1024 * 1024
    private static let maxRecordSize = 0x25c
    private static let maxVoteMatches = 32_768
    private static let maxVoteSteps = 1 << 23
    private static let maxVoteKeys = 1 << 16
    private static let autoLayoutDefaultsKey = "WQLaunchServicesWorkedOutLayout"

    private struct Layout {
        let label: String
        let bundleSize: UInt32
        let bundleID: UInt32
        let container: UInt32
        let name: UInt32
        let displayName: UInt32
        let bundlePath: UInt32
        let pluginSize: UInt32
        let pluginBundleID: UInt32
        let pluginContainer: UInt32
    }

    /// Bảng layout của reference (offset tính từ thân record, sau header 8 byte).
    private static let layouts: [Layout] = [
        Layout(label: "27.0",  bundleSize: 0x250, bundleID: 0x0c, container: 0x68, name: 0x6c, displayName: 0x74, bundlePath: 0x00, pluginSize: 0x118, pluginBundleID: 0x00, pluginContainer: 0x54),
        Layout(label: "26",    bundleSize: 0x23c, bundleID: 0x0c, container: 0x64, name: 0x68, displayName: 0x70, bundlePath: 0x00, pluginSize: 0x104, pluginBundleID: 0x00, pluginContainer: 0x50),
        Layout(label: "26.5",  bundleSize: 0x23c, bundleID: 0x0c, container: 0x60, name: 0x64, displayName: 0x6c, bundlePath: 0x00, pluginSize: 0x104, pluginBundleID: 0x00, pluginContainer: 0x4c),
        Layout(label: "26.5b", bundleSize: 0x23c, bundleID: 0x08, container: 0x60, name: 0x64, displayName: 0x6c, bundlePath: 0x00, pluginSize: 0x104, pluginBundleID: 0x00, pluginContainer: 0x4c),
        Layout(label: "27.2",  bundleSize: 0x25c, bundleID: 0x0c, container: 0x6c, name: 0x70, displayName: 0x78, bundlePath: 0x00, pluginSize: 0x120, pluginBundleID: 0x00, pluginContainer: 0x58),
        Layout(label: "27.2b", bundleSize: 0x25c, bundleID: 0x10, container: 0x6c, name: 0x70, displayName: 0x78, bundlePath: 0x00, pluginSize: 0x120, pluginBundleID: 0x04, pluginContainer: 0x58),
        Layout(label: "27.2c", bundleSize: 0x25c, bundleID: 0x0c, container: 0x6c, name: 0x70, displayName: 0x78, bundlePath: 0x00, pluginSize: 0x120, pluginBundleID: 0x04, pluginContainer: 0x58),
        Layout(label: "27.2d", bundleSize: 0x25c, bundleID: 0x10, container: 0x6c, name: 0x70, displayName: 0x78, bundlePath: 0x00, pluginSize: 0x120, pluginBundleID: 0x00, pluginContainer: 0x58),
        Layout(label: "27.3",  bundleSize: 0x25c, bundleID: 0x0c, container: 0x6c, name: 0x70, displayName: 0x78, bundlePath: 0x00, pluginSize: 0x134, pluginBundleID: 0x00, pluginContainer: 0x58),
        Layout(label: "27.3b", bundleSize: 0x25c, bundleID: 0x0c, container: 0x6c, name: 0x70, displayName: 0x78, bundlePath: 0x00, pluginSize: 0x134, pluginBundleID: 0x04, pluginContainer: 0x58),
        Layout(label: "27.3c", bundleSize: 0x25c, bundleID: 0x0c, container: 0x6c, name: 0x70, displayName: 0x78, bundlePath: 0x00, pluginSize: 0x0f0, pluginBundleID: 0x00, pluginContainer: 0x6c),
        Layout(label: "27.3d", bundleSize: 0x25c, bundleID: 0x0c, container: 0x6c, name: 0x70, displayName: 0x78, bundlePath: 0x00, pluginSize: 0x0f0, pluginBundleID: 0x04, pluginContainer: 0x6c),
    ]

    private struct Record {
        let bid: UInt32
        let name: UInt32
        let display: UInt32
        let container: UInt32
        let bundlePath: UInt32
    }

    // MARK: - Primitive helpers

    private static func u32(_ b: [UInt8], _ offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= b.count else { return nil }
        return UInt32(b[offset])
            | (UInt32(b[offset + 1]) << 8)
            | (UInt32(b[offset + 2]) << 16)
            | (UInt32(b[offset + 3]) << 24)
    }

    private static func be64(_ b: [UInt8], _ offset: Int) -> UInt64? {
        guard offset >= 0, offset + 8 <= b.count else { return nil }
        var value: UInt64 = 0
        for i in 0..<8 { value = (value << 8) | UInt64(b[offset + i]) }
        return value
    }

    /// Chuỗi chiều dài 4 byte, padding về bội của 4 — đúng `wq_cs_string`.
    private static func csString(_ b: [UInt8], _ offset: Int) -> String? {
        guard offset >= 0, offset + 8 <= b.count else { return nil }
        guard let length32 = u32(b, offset + 4) else { return nil }
        let length = Int(length32)
        guard length > 0, length < 0x800, length < b.count - offset - 8 else { return nil }
        if length % 4 != 0 && b[offset + 8 + length] != 0 { return nil }
        let start = offset + 8
        for i in start..<(start + length) where b[i] == 0 { return nil }
        return String(bytes: b[start..<(start + length)], encoding: .utf8)
    }

    private static func looksLikeBundleID(_ value: String?) -> Bool {
        guard let s = value, s.count > 2, s.contains("."), !s.hasPrefix(".") else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_"))
        return s.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private static func isDataContainerPath(_ path: String) -> Bool {
        let prefixes = [
            "/private/var/mobile/Containers/Data/Application/",
            "/private/var/mobile/Containers/Data/PluginKitPlugin/"
        ]
        for prefix in prefixes where path.hasPrefix(prefix) && path.count == prefix.count + 36 {
            if UUID(uuidString: String(path.dropFirst(prefix.count))) != nil { return true }
        }
        return false
    }

    private static func cleanPath(_ raw: String) -> String {
        var path = raw
        if path.hasSuffix("/") { path.removeLast() }
        if path.hasPrefix("/var/") { path = "/private" + path }
        return path
    }

    /// Lọc scalar ẩn và scalar đảo chiều ở đầu/cuối tên — `wq_safe_name`.
    private static func safeName(_ value: String?) -> String? {
        guard let s = value, !s.isEmpty else { return nil }
        var scalars: [UInt32] = []
        for scalar in s.unicodeScalars {
            let c = scalar.value
            if c == 0x00ad || (c >= 0x0600 && c <= 0x0605) || c == 0x061c || c == 0x06dd ||
               c == 0x070f || (c >= 0x0890 && c <= 0x0891) || c == 0x08e2 || c == 0x180e ||
               c == 0x200b || c == 0x200e || c == 0x200f || (c >= 0x2060 && c <= 0x2064) ||
               (c >= 0x206a && c <= 0x206f) || c == 0xfeff {
                continue
            }
            scalars.append(c)
        }
        func reordering(_ c: UInt32) -> Bool {
            return (c >= 0x202a && c <= 0x202e) || (c >= 0x2066 && c <= 0x2069)
        }
        var first = 0
        var end = scalars.count
        while first < end && reordering(scalars[first]) { first += 1 }
        while end > first && reordering(scalars[end - 1]) { end -= 1 }
        guard end > first else { return nil }
        var out = ""
        for i in first..<end {
            guard let scalar = UnicodeScalar(scalars[i]) else { return nil }
            out.unicodeScalars.append(scalar)
        }
        return out.isEmpty ? nil : out
    }

    /// Tên Apple đa ngôn ngữ (EN/VI/ZH/JA) để nhận diện offset của field tên trong auto-layout
    /// ngay cả khi thiết bị đang đặt Tiếng Việt hoặc ngôn ngữ khác Tiếng Anh.
    private static let builtinNames: [String: Set<String>] = [
        "com.apple.mobilesafari": ["Safari"],
        "com.apple.Preferences": ["Settings", "Cài đặt", "设置", "設定"],
        "com.apple.camera": ["Camera", "Máy ảnh", "相机", "相機", "カメラ"],
        "com.apple.mobilenotes": ["Notes", "Ghi chú", "备忘录", "備忘錄", "メモ"],
        "com.apple.MobileSMS": ["Messages", "Tin nhắn", "信息", "訊息", "メッセージ"],
        "com.apple.mobilemail": ["Mail", "Thư", "邮件", "郵件", "メール"],
        "com.apple.weather": ["Weather", "Thời tiết", "天气", "天氣", "天気"],
        "com.apple.calculator": ["Calculator", "Máy tính", "计算器", "計算機", "計算機"],
        "com.apple.Photos": ["Photos", "Ảnh", "照片", "写真"],
        "com.apple.AppStore": ["App Store"],
        "com.apple.Music": ["Music", "Nhạc", "音乐", "音樂", "ミュージック"],
        "com.apple.Clock": ["Clock", "Đồng hồ", "时钟", "時鐘", "時計"],
        "com.apple.facetime": ["FaceTime"],
        "com.apple.Maps": ["Maps", "Bản đồ", "地图", "地圖", "マップ"],
        "com.apple.Passbook": ["Wallet", "Ví", "钱包", "錢包", "ウォレット"],
        "com.apple.Health": ["Health", "Sức khỏe", "健康", "ヘルスケア"],
        "com.apple.podcasts": ["Podcasts", "Podcast", "播客"]
    ]

    private static let builtinNamesLower: [String: Set<String>] = {
        var map: [String: Set<String>] = [:]
        for (bid, names) in builtinNames {
            map[bid.lowercased()] = names
        }
        return map
    }()

    // MARK: - Entry point

    /// Chống re-enter: log/NSLog từ parser có thể bị log-capture gọi ngược vào
    /// luồng scan; nếu parse được gọi lại chồng lên chính nó, stack sẽ vỡ.
    private static let parseGate = NSLock()
    private static var parsing = false

    static func parse(_ data: Data) -> LSStoreSnapshot? {
        parseGate.lock()
        if parsing {
            parseGate.unlock()
            return nil
        }
        parsing = true
        parseGate.unlock()
        defer {
            parseGate.lock()
            parsing = false
            parseGate.unlock()
        }

        guard data.count >= minStoreBytes, data.count <= maxStoreBytes else { return nil }
        let b = [UInt8](data)
        let n = b.count
        guard n >= 4, b[0] == 0x62, b[1] == 0x64, b[2] == 0x73, b[3] == 0x6c else { return nil } // "bdsl"

        let heapRange = data.range(of: Data("<string>".utf8))
        let heap = heapRange?.lowerBound ?? 0

        let pass = passOne(b, n)
        let decoded = passTwo(b, n, pass.need, heap)
        let refs = containerPathRefs(data, b, n)
        let storePathCount = refs.count

        // Pass 3: chọn layout map được nhiều container nhất.
        var bestContainers: [String: String] = [:]
        var bestDisplay: [String: String] = [:]
        var bestBundleName: [String: String] = [:]
        var bestBundlePaths: [String: String] = [:]
        var bestLayout = layouts[0].label

        for (index, layout) in layouts.enumerated() {
            var containers: [String: String] = [:]
            var display: [String: String] = [:]
            var bundleName: [String: String] = [:]
            var bundlePaths: [String: String] = [:]

            for pair in pass.plugins[index] {
                guard let path = pathFor(pair.container,
                                         strings: decoded.strings,
                                         pathStrings: decoded.pathStrings,
                                         appPathStrings: decoded.appPathStrings),
                      let bid = decoded.strings[NSNumber(value: pair.bid >> 2)] else { continue }
                claim(path: path, bid: bid, kind: "/Data/PluginKitPlugin/", into: &containers)
            }

            for record in pass.records[index] {
                guard let bid = decoded.strings[NSNumber(value: record.bid >> 2)],
                      looksLikeBundleID(bid) else { continue }
                var containerPath: String?
                if record.container != 0, record.container & 3 == 0 {
                    containerPath = pathFor(record.container,
                                            strings: decoded.strings,
                                            pathStrings: decoded.pathStrings,
                                            appPathStrings: decoded.appPathStrings)
                }
                if let path = containerPath {
                    claim(path: path, bid: bid, kind: "/Data/Application/", into: &containers)
                }
                let appPath = record.bundlePath != 0 && record.bundlePath & 3 == 0
                    ? decoded.appPathStrings[NSNumber(value: record.bundlePath >> 2)] as? String
                    : nil
                // WQ Files lấy tên từ MỌI record có bundle ID hợp lệ. Sideloaded
                // apps (vd Liên Quân mod) thường không có container path / .app
                // path trong csstore — lọc theo isAppRecord khiến tên của chúng
                // bị bỏ và browser phải hiện thô bundle ID.
                if record.name & 3 == 0,
                   let name = safeName(decoded.strings[NSNumber(value: record.name >> 2)]),
                   bundleName[bid] == nil { bundleName[bid] = name }
                if record.display & 3 == 0,
                   let displayName = safeName(decoded.strings[NSNumber(value: record.display >> 2)]),
                   display[bid] == nil { display[bid] = displayName }
                if let path = appPath, bundlePaths[bid] == nil {
                    bundlePaths[bid] = cleanPath(path)
                }
            }

            containers = containers.filter { $0.value != "__CONFLICT__" }

            if containers.count > bestContainers.count ||
                (containers.count == bestContainers.count && display.count > bestDisplay.count) {
                bestContainers = containers
                bestDisplay = display
                bestBundleName = bundleName
                bestBundlePaths = bundlePaths
                bestLayout = layout.label
            }
        }

        // Chạy autoLayout khi layout biết trước map thiếu đáng kể path (VD iOS 16–18 hoặc 26.5.x
        // có kích thước record khác bảng cứng), hoặc khi layout cứng map được container nhưng sai
        // offset field tên (display quá ít).
        let missingPaths = storePathCount - bestContainers.count
        let namesSeverelyMissing = bestContainers.count >= 20 && bestDisplay.count * 4 < bestContainers.count
        let knownFails = storePathCount >= 20 && (bestContainers.count * 2 < storePathCount || missingPaths >= 10 || namesSeverelyMissing)
        var finalContainers = bestContainers
        var finalDisplay = bestDisplay
        var finalBundleName = bestBundleName
        var finalBundlePaths = bestBundlePaths
        var finalLayout = bestLayout
        if bestContainers.isEmpty || knownFails {
            if let auto = autoLayout(data, b, n, heap, refs) {
                if bestContainers.isEmpty || auto.containers.count > bestContainers.count {
                    var mergedContainers = auto.containers
                    for (path, bid) in bestContainers where mergedContainers[path] == nil && !auto.conflictedPaths.contains(path) {
                        mergedContainers[path] = bid
                    }
                    finalContainers = mergedContainers
                    var mergedDisplay = auto.display
                    for (k, v) in bestDisplay where mergedDisplay[k] == nil {
                        mergedDisplay[k] = v
                    }
                    finalDisplay = mergedDisplay
                    var mergedBundleName = auto.bundleName
                    for (k, v) in bestBundleName where mergedBundleName[k] == nil {
                        mergedBundleName[k] = v
                    }
                    finalBundleName = mergedBundleName
                    var mergedBundlePaths = auto.bundlePaths
                    for (k, v) in bestBundlePaths where mergedBundlePaths[k] == nil {
                        mergedBundlePaths[k] = v
                    }
                    finalBundlePaths = mergedBundlePaths
                    finalLayout = auto.layout
                } else if namesSeverelyMissing && auto.display.count > bestDisplay.count {
                    var mergedDisplay = auto.display
                    for (k, v) in bestDisplay where mergedDisplay[k] == nil {
                        mergedDisplay[k] = v
                    }
                    finalDisplay = mergedDisplay
                    for (k, v) in auto.bundleName where finalBundleName[k] == nil {
                        finalBundleName[k] = v
                    }
                    for (k, v) in auto.bundlePaths where finalBundlePaths[k] == nil {
                        finalBundlePaths[k] = v
                    }
                }
            }
        }

        // Fallback neo theo bundle ID Apple chuẩn khi store không nhúng trực tiếp path container
        // vào record Bundle (một số bản iOS 16–18 lưu Container unit ID thay vì string path)
        // hoặc khi autoLayout chưa giải mã được tên hiển thị.
        if finalContainers.isEmpty || finalDisplay.count < 10 {
            if let nameOnly = nameOnlyAutoLayout(data, b, n, heap) {
                if finalContainers.isEmpty {
                    finalContainers = nameOnly.containers
                    finalDisplay = nameOnly.display
                    finalBundleName = nameOnly.bundleName
                    finalBundlePaths = nameOnly.bundlePaths
                    finalLayout = nameOnly.layout
                } else {
                    if nameOnly.display.count > finalDisplay.count {
                        var mergedDisplay = nameOnly.display
                        for (k, v) in finalDisplay where mergedDisplay[k] == nil {
                            mergedDisplay[k] = v
                        }
                        finalDisplay = mergedDisplay
                    } else {
                        for (k, v) in nameOnly.display where finalDisplay[k] == nil {
                            finalDisplay[k] = v
                        }
                    }
                    for (k, v) in nameOnly.bundleName where finalBundleName[k] == nil {
                        finalBundleName[k] = v
                    }
                    for (k, v) in nameOnly.bundlePaths where finalBundlePaths[k] == nil {
                        finalBundlePaths[k] = v
                    }
                }
            }
        }

        if finalContainers.isEmpty && finalDisplay.isEmpty && finalBundleName.isEmpty && finalBundlePaths.isEmpty {
            return nil
        }

        var identifiersSet = Set<String>(finalContainers.values)
        identifiersSet.formUnion(finalDisplay.keys)
        identifiersSet.formUnion(finalBundleName.keys)
        identifiersSet.formUnion(finalBundlePaths.keys)
        let identifiers = identifiersSet.sorted()

        var pathByBundleID: [String: String] = [:]
        for (path, bid) in finalContainers where pathByBundleID[bid] == nil {
            pathByBundleID[bid] = path
        }

        let groupIDs = groupIDsFromStore(data, b)
        logOnce("launchservices: layout=\(finalLayout) paths=\(storePathCount) mapped=\(finalContainers.count) " +
                "names=\(finalDisplay.count) bundleNames=\(finalBundleName.count) " +
                "appPaths=\(finalBundlePaths.count) groups=\(groupIDs.count)")

        return LSStoreSnapshot(
            identifiers: identifiers,
            bundleIDByContainerPath: finalContainers,
            pathByBundleID: pathByBundleID,
            displayNameByBundleID: finalDisplay,
            bundleNameByBundleID: finalBundleName,
            bundlePathByBundleID: finalBundlePaths,
            groupIDByContainerPath: groupIDs,
            layout: finalLayout,
            containerPathCount: storePathCount
        )
    }

    // MARK: - Pass 1: records

    private static func passOne(_ b: [UInt8], _ n: Int)
        -> (records: [[Record]], plugins: [[(bid: UInt32, container: UInt32)]], need: [UInt8]) {
        var records = [[Record]](repeating: [], count: layouts.count)
        var plugins = [[(bid: UInt32, container: UInt32)]](repeating: [], count: layouts.count)
        var need = [UInt8](repeating: 0, count: Int(maxStringID / 8))
        var tooMany = false

        var offset = 0
        while offset + 8 + maxRecordSize <= n, !tooMany {
            guard let size = u32(b, offset + 4) else { break }
            let body = offset + 8
            for (index, layout) in layouts.enumerated() {
                if size == layout.pluginSize {
                    guard let rawBid = u32(b, body + Int(layout.pluginBundleID)),
                          let rawContainer = u32(b, body + Int(layout.pluginContainer)) else { continue }
                    let valid = { (v: UInt32) -> Bool in v != 0 && v & 3 == 0 && (v >> 2) < maxStringID }
                    if valid(rawBid), valid(rawContainer),
                       plugins[index].count < maxBundleRecords {
                        plugins[index].append((rawBid, rawContainer))
                        markNeed(rawBid, &need)
                        markNeed(rawContainer, &need)
                    }
                }
                guard size == layout.bundleSize else { continue }
                if records[index].count >= maxBundleRecords {
                    tooMany = true
                    break
                }
                guard let refBid = u32(b, body + Int(layout.bundleID)),
                      let refName = u32(b, body + Int(layout.name)),
                      let refDisplay = u32(b, body + Int(layout.displayName)),
                      let refContainer = u32(b, body + Int(layout.container)),
                      let refBundlePath = u32(b, body + Int(layout.bundlePath)) else { continue }
                guard refBid != 0, refBid & 3 == 0, (refBid >> 2) < maxStringID else { continue }
                records[index].append(Record(bid: refBid, name: refName,
                                             display: refDisplay, container: refContainer,
                                             bundlePath: refBundlePath))
                markNeed(refBid, &need)
                markNeed(refName, &need)
                markNeed(refDisplay, &need)
                markNeed(refContainer, &need)
                markNeed(refBundlePath, &need)
            }
            offset += 4
        }
        return (records, plugins, need)
    }

    /// Bitset 1 byte = 8 string id. `need.count` là SỐ BYTE, không phải số id:
    /// index bằng id trực tiếp (tới 16,7 triệu) sẽ vượt mảng 2 triệu phần tử
    /// và gây Swift trap ngay lúc khởi động — chính là lỗi crash 2026-11-21.
    private static func markNeed(_ ref: UInt32, _ need: inout [UInt8]) {
        guard ref != 0, ref & 3 == 0 else { return }
        let id = Int(ref >> 2)
        guard id / 8 < need.count else { return }
        need[id / 8] |= UInt8(1 << (id % 8))
    }

    private static func bitGet(_ bits: [UInt8], _ id: Int) -> Bool {
        guard id >= 0, id / 8 < bits.count else { return false }
        return bits[id / 8] & UInt8(1 << (id % 8)) != 0
    }

    private static func bitSet(_ bits: inout [UInt8], _ id: Int) {
        guard id >= 0, id / 8 < bits.count else { return }
        bits[id / 8] |= UInt8(1 << (id % 8))
    }

    // MARK: - Pass 2: strings

    private static func passTwo(_ b: [UInt8], _ n: Int, _ need: [UInt8], _ heap: Int)
        -> (strings: [NSNumber: String],
            pathStrings: [NSNumber: Any],
            appPathStrings: [NSNumber: Any]) {
        var strings: [NSNumber: String] = [:]
        var pathStrings: [NSNumber: Any] = [:]
        var appPathStrings: [NSNumber: Any] = [:]
        var inHeap = [UInt8](repeating: 0, count: need.count)
        var pathInHeap = [UInt8](repeating: 0, count: need.count)
        var appPathInHeap = [UInt8](repeating: 0, count: need.count)
        var decodedBytes = 0
        var tooMany = false

        var offset = 0
        while offset <= n - 8, !tooMany {
            guard let sid = u32(b, offset), sid != 0, sid < maxStringID else {
                offset += 4
                continue
            }
            let id = Int(sid)
            guard bitGet(need, id) else {
                offset += 4
                continue
            }
            let here = offset >= heap
            let had = strings[NSNumber(value: id)] != nil
            let keepGeneral = !had || (here && !bitGet(inHeap, id))
            let peek = u32(b, offset + 4) ?? 0
            let maybePath = peek >= 6 && peek < 0x400 && offset + 8 < n && b[offset + 8] == 0x2f
            if !keepGeneral && !maybePath {
                offset += 4
                continue
            }
            guard let string = csString(b, offset) else {
                offset += 4
                continue
            }
            if maybePath {
                let table: Bool = string.contains("/mobile/Containers/Data/")
                let appTable: Bool = string.hasSuffix(".app") || string.hasSuffix(".app/")
                if table || appTable {
                    let key = NSNumber(value: id)
                    if table {
                        storePath(string, key: key, id: id, here: here, inHeap: &pathInHeap, in: &pathStrings)
                    } else if appTable {
                        storePath(string, key: key, id: id, here: here, inHeap: &appPathInHeap, in: &appPathStrings)
                    }
                }
            }
            if keepGeneral {
                let key = NSNumber(value: id)
                if !had {
                    guard strings.count < maxDecodedStrings,
                          string.utf8.count <= maxDecodedStringBytes - decodedBytes else {
                        tooMany = true
                        break
                    }
                    decodedBytes += string.utf8.count
                }
                strings[key] = string
                if here { bitSet(&inHeap, id) }
            }
            offset += 4
        }
        return (strings, pathStrings, appPathStrings)
    }

    /// Ưu tiên chuỗi trong `<string>` heap so với chuỗi cũ trước heap; chỉ đánh dấu
    /// `NSNull` khi hai chuỗi khác nhau cùng nằm trong heap (hoặc cùng ngoài heap).
    private static func storePath(_ string: String, key: NSNumber, id: Int, here: Bool,
                                  inHeap: inout [UInt8], in table: inout [NSNumber: Any]) {
        let alreadyHeap = bitGet(inHeap, id)
        if here && !alreadyHeap {
            table[key] = string
            bitSet(&inHeap, id)
            return
        }
        if !here && alreadyHeap {
            return
        }
        if let previous = table[key] as? String {
            if previous != string { table[key] = NSNull() }
        } else if table[key] == nil {
            table[key] = string
            if here { bitSet(&inHeap, id) }
        }
    }

    private static func pathFor(_ ref: UInt32,
                                strings: [NSNumber: String],
                                pathStrings: [NSNumber: Any],
                                appPathStrings: [NSNumber: Any]) -> String? {
        guard ref != 0, ref & 3 == 0 else { return nil }
        let key = NSNumber(value: ref >> 2)
        if let path = pathStrings[key] as? String { return path }
        if pathStrings[key] is NSNull { return nil }
        return strings[key]
    }

    private static func areRelatedBundleIDs(_ lhs: String, _ rhs: String) -> Bool {
        let a = lhs.lowercased()
        let b = rhs.lowercased()
        return a == b || a.hasPrefix(b + ".") || b.hasPrefix(a + ".")
    }

    private static func preferredBundleID(_ existing: String, _ incoming: String) -> String {
        if existing == "__CONFLICT__" || incoming == "__CONFLICT__" {
            return "__CONFLICT__"
        }
        let existingApple = existing.hasPrefix("com.apple.")
        let incomingApple = incoming.hasPrefix("com.apple.")
        if existingApple != incomingApple {
            return incomingApple ? existing : incoming
        }
        if areRelatedBundleIDs(existing, incoming) {
            let existingDots = existing.filter { $0 == "." }.count
            let incomingDots = incoming.filter { $0 == "." }.count
            if incomingDots != existingDots {
                return incomingDots < existingDots ? incoming : existing
            }
            return existing
        }
        return "__CONFLICT__"
    }

    private static func claim(path raw: String?, bid: String, kind: String,
                              into containers: inout [String: String]) {
        guard let raw else { return }
        let path = cleanPath(raw)
        guard isDataContainerPath(path), path.contains(kind), looksLikeBundleID(bid) else { return }
        if let known = containers[path], known != bid {
            containers[path] = preferredBundleID(known, bid)
        } else {
            containers[path] = bid
        }
    }

    // MARK: - Layout-independent path refs

    private static func containerPathRefs(_ data: Data, _ b: [UInt8], _ n: Int) -> [UInt32] {
        let needle = Data("/var/mobile/Containers/Data/".utf8)
        var refs: Set<UInt32> = []
        var searchStart = data.startIndex
        while let range = data.range(of: needle, options: [], in: searchStart..<data.endIndex) {
            searchStart = range.upperBound
            let hit = range.lowerBound
            var start = hit
            if hit >= 8, Data(b[hit - 8..<hit]) == Data("/private".utf8) { start = hit - 8 }
            let offset = start
            guard offset >= 8, offset % 4 == 0 else { continue }
            guard let length = u32(b, offset - 4) else { continue }
            guard length >= UInt32(needle.count), length <= 0x100, Int(length) <= n - offset else { continue }
            guard let sid = u32(b, offset - 8) else { continue }
            let ref = sid << 2
            if ref != 0, refs.count < 20_000 { refs.insert(ref) }
        }
        return refs.sorted()
    }

    // MARK: - Auto layout (iOS mới, layout chưa biết)

    private struct AutoResult {
        let containers: [String: String]
        let display: [String: String]
        let bundleName: [String: String]
        let bundlePaths: [String: String]
        let layout: String
        let conflictedPaths: Set<String>
    }

    private struct DetectedOffsets {
        let displayOffset: UInt32?
        let displayMatches: Int
        let bundleNameOffset: UInt32?
        let appPathOffset: UInt32?
        let appPathHits: Int
    }

    private static func detectNameAndAppPathOffsets(
        _ b: [UInt8],
        _ n: Int,
        bodies: [Int],
        recordSize: UInt32,
        bundleOffset: UInt32,
        excludedOffsets: Set<UInt32>,
        strings: [NSNumber: String],
        appPaths: [NSNumber: Any]
    ) -> DetectedOffsets {
        struct NameCandidate {
            let offset: UInt32
            let builtinMatches: Int
            let validNames: Int
        }
        var nameCandidates: [NameCandidate] = []
        var bestAppPathOff: UInt32?
        var bestAppPathHits = 0

        var off: UInt32 = 0
        while off + 4 <= recordSize {
            defer { off += 4 }
            if off == bundleOffset || excludedOffsets.contains(off) { continue }
            var matchedBuiltins = Set<String>()
            var distinctNamedApps = Set<String>()
            var pathHits = 0
            for body in bodies {
                guard body + Int(bundleOffset) + 4 <= n,
                      body + Int(off) + 4 <= n,
                      let bref = u32(b, body + Int(bundleOffset)),
                      let vref = u32(b, body + Int(off)),
                      bref != 0, bref & 3 == 0,
                      vref != 0, vref & 3 == 0 else { continue }
                let vKey = NSNumber(value: vref >> 2)
                if appPaths[vKey] is String {
                    pathHits += 1
                }
                guard let bid = strings[NSNumber(value: bref >> 2)],
                      looksLikeBundleID(bid) else { continue }
                let lowerBid = bid.lowercased()
                if let candidate = safeName(strings[vKey]),
                   !candidate.hasPrefix("/"),
                   candidate.caseInsensitiveCompare(bid) != .orderedSame {
                    distinctNamedApps.insert(lowerBid)
                    if let knownSet = builtinNamesLower[lowerBid],
                       knownSet.contains(candidate) {
                        matchedBuiltins.insert(lowerBid)
                    }
                }
            }
            if matchedBuiltins.count >= 2 {
                nameCandidates.append(NameCandidate(
                    offset: off,
                    builtinMatches: matchedBuiltins.count,
                    validNames: distinctNamedApps.count
                ))
            }
            if pathHits > bestAppPathHits {
                bestAppPathHits = pathHits
                bestAppPathOff = off
            }
        }

        nameCandidates.sort { lhs, rhs in
            if lhs.builtinMatches != rhs.builtinMatches {
                return lhs.builtinMatches > rhs.builtinMatches
            }
            if lhs.validNames != rhs.validNames {
                return lhs.validNames > rhs.validNames
            }
            // Trong LSBundleData chuẩn (iOS 16–27), CFBundleDisplayName luôn đứng sau CFBundleName.
            return lhs.offset > rhs.offset
        }

        let primary = nameCandidates.first
        let secondary = nameCandidates.dropFirst().first
        return DetectedOffsets(
            displayOffset: primary?.offset,
            displayMatches: primary?.builtinMatches ?? 0,
            bundleNameOffset: secondary?.offset,
            appPathOffset: bestAppPathOff,
            appPathHits: bestAppPathHits
        )
    }

    /// Quét toàn bộ record có kích thước `recordSize` và `bundleOffset` trỏ tới string ref hợp lệ
    /// (kể cả app sideload / app hệ thống không mang path container `/Data/Application/` trực tiếp)
    /// rồi chỉ giải mã các field tên và đường dẫn `.app` đã xác minh.
    private static func extractAllRecordMetadata(
        _ b: [UInt8],
        _ n: Int,
        _ heap: Int,
        recordSize: UInt32,
        bundleOffset: UInt32,
        displayOffset: UInt32?,
        bundleNameOffset: UInt32?,
        appPathOffset: UInt32?,
        display: inout [String: String],
        bundleName: inout [String: String],
        bundlePaths: inout [String: String]
    ) {
        guard displayOffset != nil || bundleNameOffset != nil || appPathOffset != nil else { return }
        var bodies: [Int] = []
        var need = [UInt8](repeating: 0, count: Int(maxStringID / 8))
        var offset = 0
        while offset + 8 + Int(recordSize) <= n, bodies.count < maxBundleRecords {
            defer { offset += 4 }
            guard let size = u32(b, offset + 4), size == recordSize else { continue }
            let body = offset + 8
            guard let bref = u32(b, body + Int(bundleOffset)),
                  bref != 0, bref & 3 == 0, (bref >> 2) < maxStringID else { continue }
            bodies.append(body)
            markNeed(bref, &need)
            if let dOff = displayOffset, let ref = u32(b, body + Int(dOff)) { markNeed(ref, &need) }
            if let nOff = bundleNameOffset, let ref = u32(b, body + Int(nOff)) { markNeed(ref, &need) }
            if let pOff = appPathOffset, let ref = u32(b, body + Int(pOff)) { markNeed(ref, &need) }
        }
        guard !bodies.isEmpty else { return }
        let decoded = passTwo(b, n, need, heap)
        for body in bodies {
            guard let bref = u32(b, body + Int(bundleOffset)),
                  bref & 3 == 0,
                  let bid = decoded.strings[NSNumber(value: bref >> 2)],
                  looksLikeBundleID(bid) else { continue }
            if let dOff = displayOffset,
               display[bid] == nil,
               let dref = u32(b, body + Int(dOff)),
               dref != 0, dref & 3 == 0,
               let name = safeName(decoded.strings[NSNumber(value: dref >> 2)]),
               !name.hasPrefix("/") {
                display[bid] = name
            }
            if let nOff = bundleNameOffset,
               bundleName[bid] == nil,
               let nref = u32(b, body + Int(nOff)),
               nref != 0, nref & 3 == 0,
               let name = safeName(decoded.strings[NSNumber(value: nref >> 2)]),
               !name.hasPrefix("/") {
                bundleName[bid] = name
            }
            if let pOff = appPathOffset,
               bundlePaths[bid] == nil,
               let pref = u32(b, body + Int(pOff)),
               pref != 0, pref & 3 == 0,
               let appPath = decoded.appPathStrings[NSNumber(value: pref >> 2)] as? String {
                bundlePaths[bid] = cleanPath(appPath)
            }
        }
    }

    private static func autoLayout(_ data: Data, _ b: [UInt8], _ n: Int, _ heap: Int,
                                   _ refs: [UInt32]) -> AutoResult? {
        let pathCount = refs.count
        guard pathCount >= 20 else { return nil }
        let minVotes = max(8, pathCount / 120)
        let refSet = Set(refs)

        let build = osBuild()
        let defaults = UserDefaults.standard
        struct RememberedType {
            let size: UInt32
            let container: UInt32
            let bundle: UInt32
        }
        var rememberedSpecs: [RememberedType]?
        if let saved = defaults.dictionary(forKey: autoLayoutDefaultsKey),
           saved["build"] as? String == build,
           (saved["version"] as? Int) == 2,
           let rawTypes = saved["types"] as? [[String: Any]], !rawTypes.isEmpty {
            let valid: [RememberedType] = rawTypes.compactMap { type in
                guard let sizeNum = type["size"] as? NSNumber,
                      let containerNum = type["container"] as? NSNumber,
                      let bundleNum = type["bundle"] as? NSNumber else { return nil }
                let sizeVal = sizeNum.int64Value
                let containerVal = containerNum.int64Value
                let bundleVal = bundleNum.int64Value
                guard sizeVal >= 0x40, sizeVal <= 0x800, sizeVal % 4 == 0,
                      containerVal >= 0, containerVal % 4 == 0, containerVal <= sizeVal - 4,
                      bundleVal >= 0, bundleVal % 4 == 0, bundleVal <= sizeVal - 4,
                      bundleVal != containerVal else { return nil }
                return RememberedType(
                    size: UInt32(sizeVal),
                    container: UInt32(containerVal),
                    bundle: UInt32(bundleVal)
                )
            }
            if valid.count == rawTypes.count && valid.count <= 10 {
                rememberedSpecs = valid
            }
        }

        let types: [(size: UInt32, container: UInt32)]
        if let specs = rememberedSpecs {
            types = specs.map { (size: $0.size, container: $0.container) }
        } else {
            var votes: [UInt64: Int] = [:]
            var matches = 0
            var steps = 0
            var cutOff = false
            var q = 0
            outer: while q + 4 <= n, !cutOff {
                defer { q += 4 }
                guard let value = u32(b, q), value != 0, value & 3 == 0, refSet.contains(value) else { continue }
                matches += 1
                if matches > maxVoteMatches { cutOff = true; break }
                var k = 0
                while k < 0x400 && q >= 8 + k {
                    steps += 1
                    if steps > maxVoteSteps { cutOff = true; break outer }
                    guard let size = u32(b, q - 8 - k + 4) else { break }
                    if size >= 0x40, size <= 0x800, size % 4 == 0, UInt32(k) < size {
                        let key = UInt64(size) << 16 | UInt64(k)
                        let count = (votes[key] ?? 0) + 1
                        if votes.count < maxVoteKeys || votes[key] != nil { votes[key] = count }
                    }
                    k += 4
                }
            }
            var ranked = votes.filter { $0.value >= minVotes }
                .sorted { $0.value > $1.value || ($0.value == $1.value && $0.key > $1.key) }
                .map { $0.key }
            if ranked.count > 10 { ranked = Array(ranked.prefix(10)) }
            guard !ranked.isEmpty else { return nil }
            types = ranked.map { (size: UInt32($0 >> 16), container: UInt32($0 & 0xffff)) }
        }
        let collected = autoCollect(b, n, heap, refSet, types)
        guard collected.count == types.count else { return nil }

        var needed = [UInt8](repeating: 0, count: Int(maxStringID / 8))
        for (offsets, type) in zip(collected, types) where !offsets.isEmpty {
            for body in offsets {
                var k: UInt32 = 0
                while k + 4 <= type.size, body + Int(k) + 4 <= n {
                    if let ref = u32(b, body + Int(k)) { markNeed(ref, &needed) }
                    k += 4
                }
            }
        }
        let decoded = passTwo(b, n, needed, heap)
        let strings = decoded.strings
        let paths = decoded.pathStrings

        func containerPath(_ ref: UInt32) -> String? {
            guard let value = paths[NSNumber(value: ref >> 2)] as? String else { return nil }
            let clean = cleanPath(value)
            return isDataContainerPath(clean) ? clean : nil
        }

        func mapFor(_ typeIndex: Int, _ containerOffset: UInt32, _ bundleOffset: UInt32) -> (map: [String: String], conflictedPaths: Set<String>) {
            var map: [String: String] = [:]
            var conflictedPaths: Set<String> = []
            for body in collected[typeIndex] {
                guard body + Int(containerOffset) + 4 <= n, body + Int(bundleOffset) + 4 <= n else { continue }
                guard let bref = u32(b, body + Int(bundleOffset)),
                      let cref = u32(b, body + Int(containerOffset)) else { continue }
                guard bref != 0, bref & 3 == 0 else { continue }
                guard let bid = strings[NSNumber(value: bref >> 2)],
                      let path = containerPath(cref), looksLikeBundleID(bid) else { continue }
                if let known = map[path], known != bid {
                    let resolved = preferredBundleID(known, bid)
                    if resolved == "__CONFLICT__" {
                        conflictedPaths.insert(path)
                    }
                    map[path] = resolved
                } else {
                    map[path] = bid
                }
            }
            let cleanMap = map.filter { $0.value != "__CONFLICT__" }
            return (cleanMap, conflictedPaths)
        }

        struct Candidate {
            let map: [String: String]
            let conflictedPaths: Set<String>
            let distinct: Int
            let size: UInt32
            let containerOffset: UInt32
            let bundleOffset: UInt32
            let index: Int
        }
        var results: [Candidate] = []
        for (index, type) in types.enumerated() {
            var best: Candidate?
            if let specs = rememberedSpecs {
                let spec = specs[index]
                let mapped = mapFor(index, type.container, spec.bundle)
                best = Candidate(map: mapped.map, conflictedPaths: mapped.conflictedPaths,
                                 distinct: Set(mapped.map.values).count, size: type.size,
                                 containerOffset: type.container, bundleOffset: spec.bundle, index: index)
            } else {
                var bundleOffset: UInt32 = 0
                while bundleOffset + 4 <= type.size {
                    defer { bundleOffset += 4 }
                    if bundleOffset == type.container { continue }
                    let mapped = mapFor(index, type.container, bundleOffset)
                    let distinct = Set(mapped.map.values).count
                    if distinct * 10 < mapped.map.count * 9 { continue }
                    if best == nil || distinct > best!.distinct {
                        best = Candidate(map: mapped.map, conflictedPaths: mapped.conflictedPaths,
                                         distinct: distinct, size: type.size,
                                         containerOffset: type.container, bundleOffset: bundleOffset, index: index)
                    }
                }
            }
            if let best, best.map.count >= minVotes { results.append(best) }
        }
        guard !results.isEmpty else { return nil }
        results.sort { $0.map.count > $1.map.count }

        var containers = results[0].map
        var allConflicted = results[0].conflictedPaths
        for candidate in results.dropFirst() {
            guard candidate.size != results[0].size else { continue }
            var added = 0
            var conflicts = 0
            var newConflicted: Set<String> = []
            for (path, bid) in candidate.map {
                if let known = containers[path] {
                    if known != bid, preferredBundleID(known, bid) == "__CONFLICT__" {
                        conflicts += 1
                        newConflicted.insert(path)
                    }
                } else if !allConflicted.contains(path) {
                    added += 1
                }
            }
            if conflicts * 20 > candidate.map.count || added == 0 { continue }
            allConflicted.formUnion(candidate.conflictedPaths)
            allConflicted.formUnion(newConflicted)
            for path in newConflicted {
                containers.removeValue(forKey: path)
            }
            for (path, bid) in candidate.map where containers[path] == nil && !allConflicted.contains(path) {
                containers[path] = bid
            }
        }
        guard containers.count * 2 >= pathCount else { return nil }

        var display: [String: String] = [:]
        var autoBundleName: [String: String] = [:]
        var autoBundlePaths: [String: String] = [:]
        let appPaths = decoded.appPathStrings
        var scannedMetadataSizes = Set<UInt64>()
        for result in results {
            let detected = detectNameAndAppPathOffsets(
                b, n,
                bodies: collected[result.index],
                recordSize: result.size,
                bundleOffset: result.bundleOffset,
                excludedOffsets: [result.containerOffset],
                strings: strings,
                appPaths: appPaths
            )
            let chosenDisplay = detected.displayMatches >= 2 ? detected.displayOffset : nil
            let chosenBundleName = detected.displayMatches >= 2 ? detected.bundleNameOffset : nil
            let chosenPathOff = detected.appPathHits >= 3 ? detected.appPathOffset : nil

            for body in collected[result.index] {
                guard let bref = u32(b, body + Int(result.bundleOffset)),
                      bref & 3 == 0,
                      let bid = strings[NSNumber(value: bref >> 2)],
                      looksLikeBundleID(bid) else { continue }
                if let dOff = chosenDisplay,
                   display[bid] == nil,
                   let dref = u32(b, body + Int(dOff)),
                   dref != 0, dref & 3 == 0,
                   let name = safeName(strings[NSNumber(value: dref >> 2)]),
                   !name.hasPrefix("/") {
                    display[bid] = name
                }
                if let nOff = chosenBundleName,
                   autoBundleName[bid] == nil,
                   let nref = u32(b, body + Int(nOff)),
                   nref != 0, nref & 3 == 0,
                   let name = safeName(strings[NSNumber(value: nref >> 2)]),
                   !name.hasPrefix("/") {
                    autoBundleName[bid] = name
                }
                if let pOff = chosenPathOff,
                   autoBundlePaths[bid] == nil,
                   let pref = u32(b, body + Int(pOff)),
                   pref != 0, pref & 3 == 0,
                   let appPath = appPaths[NSNumber(value: pref >> 2)] as? String {
                    autoBundlePaths[bid] = cleanPath(appPath)
                }
            }

            // Bổ sung tên và đường dẫn `.app` từ mọi record cùng kích thước (kể cả app
            // sideload/hệ thống không mang container path trực tiếp trong record Bundle).
            let key = (UInt64(result.size) << 16) | UInt64(result.bundleOffset)
            if (chosenDisplay != nil || chosenBundleName != nil || chosenPathOff != nil),
               scannedMetadataSizes.insert(key).inserted {
                extractAllRecordMetadata(
                    b, n, heap,
                    recordSize: result.size,
                    bundleOffset: result.bundleOffset,
                    displayOffset: chosenDisplay,
                    bundleNameOffset: chosenBundleName,
                    appPathOffset: chosenPathOff,
                    display: &display,
                    bundleName: &autoBundleName,
                    bundlePaths: &autoBundlePaths
                )
            }
        }

        if rememberedSpecs == nil {
            let stored = results.map { result -> [String: Any] in
                ["size": NSNumber(value: result.size),
                 "container": NSNumber(value: result.containerOffset),
                 "bundle": NSNumber(value: result.bundleOffset)]
            }
            defaults.set(["build": build, "version": 2, "types": stored], forKey: autoLayoutDefaultsKey)
        }

        var listed = containers
        for value in paths.values {
            guard let raw = value as? String else { continue }
            let clean = cleanPath(raw)
            if isDataContainerPath(clean), listed[clean] == nil { listed[clean] = "__UNLABELED__" }
        }
        listed = listed.filter { $0.value != "__UNLABELED__" }

        let parts = results.map { "0x\(String($0.size, radix: 16))@0x\(String($0.containerOffset, radix: 16))" }
        return AutoResult(
            containers: listed,
            display: display,
            bundleName: autoBundleName,
            bundlePaths: autoBundlePaths,
            layout: "auto[\(parts.joined(separator: ","))]",
            conflictedPaths: allConflicted
        )
    }

    /// Fallback nhận diện layout theo nhóm bundle ID Apple chuẩn (`builtinNames`) khi
    /// record Bundle không chứa trực tiếp `<string>` path container (vd một số bản iOS 16–18).
    private static func nameOnlyAutoLayout(
        _ data: Data,
        _ b: [UInt8],
        _ n: Int,
        _ heap: Int
    ) -> AutoResult? {
        var anchorRefs = Set<UInt32>()
        var pos = 0
        while pos <= n - 8, anchorRefs.count < 64 {
            if let sid = u32(b, pos), sid > 0, sid < maxStringID,
               let len = u32(b, pos + 4), len >= 12, len <= 64,
               let text = csString(b, pos),
               builtinNamesLower[text.lowercased()] != nil {
                anchorRefs.insert(sid << 2)
            }
            pos += 4
        }
        guard anchorRefs.count >= 3 else { return nil }

        var votes: [UInt64: Int] = [:]
        var q = 0
        var matches = 0
        while q + 4 <= n, matches < 4_096 {
            defer { q += 4 }
            guard let val = u32(b, q), val != 0, val & 3 == 0, anchorRefs.contains(val) else { continue }
            matches += 1
            var k = 0
            while k < 0x80 && q >= 8 + k {
                let hdr = q - 8 - k
                if let size = u32(b, hdr + 4),
                   size >= 0x80, size <= 0x800, size % 4 == 0,
                   UInt32(k) < size, hdr + 8 + Int(size) <= n {
                    let key = (UInt64(size) << 16) | UInt64(k)
                    votes[key, default: 0] += 1
                }
                k += 4
            }
        }

        let ranked = votes
            .filter { $0.value >= 3 }
            .sorted { $0.value > $1.value || ($0.value == $1.value && $0.key > $1.key) }
            .prefix(6)
        guard !ranked.isEmpty else { return nil }

        var bestDisplay: [String: String] = [:]
        var bestBundleName: [String: String] = [:]
        var bestBundlePaths: [String: String] = [:]
        var bestLabel = ""

        for entry in ranked {
            let recordSize = UInt32(entry.key >> 16)
            let bundleOffset = UInt32(entry.key & 0xffff)

            var anchorBodies: [Int] = []
            var offset = 0
            while offset + 8 + Int(recordSize) <= n, anchorBodies.count < 256 {
                defer { offset += 4 }
                guard let size = u32(b, offset + 4), size == recordSize else { continue }
                let body = offset + 8
                guard let bref = u32(b, body + Int(bundleOffset)),
                      anchorRefs.contains(bref) else { continue }
                anchorBodies.append(body)
            }
            guard anchorBodies.count >= 3 else { continue }

            var anchorNeed = [UInt8](repeating: 0, count: Int(maxStringID / 8))
            for body in anchorBodies {
                var f: UInt32 = 0
                while f + 4 <= recordSize, body + Int(f) + 4 <= n {
                    if let ref = u32(b, body + Int(f)) { markNeed(ref, &anchorNeed) }
                    f += 4
                }
            }
            let anchorDecoded = passTwo(b, n, anchorNeed, heap)
            let detected = detectNameAndAppPathOffsets(
                b, n,
                bodies: anchorBodies,
                recordSize: recordSize,
                bundleOffset: bundleOffset,
                excludedOffsets: [],
                strings: anchorDecoded.strings,
                appPaths: anchorDecoded.appPathStrings
            )
            let validDisplay = detected.displayMatches >= 3
                || (detected.displayMatches >= 2 && detected.appPathHits >= 3)
            let validAppPaths = detected.appPathHits >= 3
            guard validDisplay || detected.appPathHits >= 4 else { continue }

            var display: [String: String] = [:]
            var bundleName: [String: String] = [:]
            var bundlePaths: [String: String] = [:]
            extractAllRecordMetadata(
                b, n, heap,
                recordSize: recordSize,
                bundleOffset: bundleOffset,
                displayOffset: validDisplay ? detected.displayOffset : nil,
                bundleNameOffset: validDisplay ? detected.bundleNameOffset : nil,
                appPathOffset: validAppPaths ? detected.appPathOffset : nil,
                display: &display,
                bundleName: &bundleName,
                bundlePaths: &bundlePaths
            )

            let candidateScore = display.count * 2 + bundlePaths.count
            let bestScore = bestDisplay.count * 2 + bestBundlePaths.count
            if candidateScore > bestScore {
                bestDisplay = display
                bestBundleName = bundleName
                bestBundlePaths = bundlePaths
                bestLabel = "0x\(String(recordSize, radix: 16))@0x\(String(bundleOffset, radix: 16))"
            }
        }

        guard !bestDisplay.isEmpty || !bestBundlePaths.isEmpty else { return nil }
        return AutoResult(
            containers: [:],
            display: bestDisplay,
            bundleName: bestBundleName,
            bundlePaths: bestBundlePaths,
            layout: "auto-names[\(bestLabel)]",
            conflictedPaths: []
        )
    }

    private static func autoCollect(_ b: [UInt8], _ n: Int, _ heap: Int,
                                    _ refs: Set<UInt32>,
                                    _ types: [(size: UInt32, container: UInt32)]) -> [[Int]] {
        var result = [[Int]](repeating: [], count: types.count)
        var total = 0
        var offset = 0
        while offset + 8 <= n, total < 200_000 {
            defer { offset += 4 }
            guard let size = u32(b, offset + 4) else { continue }
            for (index, type) in types.enumerated() {
                guard size == type.size, offset + 8 + Int(size) <= n,
                      type.container + 4 <= size else { continue }
                guard let ref = u32(b, offset + 8 + Int(type.container)),
                      ref != 0, ref & 3 == 0, refs.contains(ref) else { continue }
                result[index].append(offset + 8)
                total += 1
            }
        }
        return result
    }

    private static func osBuild() -> String {
        var size = 0
        sysctlbyname("kern.osversion", nil, &size, nil, 0)
        guard size > 0 else { return "" }
        var buffer = [CChar](repeating: 0, count: size + 1)
        let status = buffer.withUnsafeMutableBufferPointer { ptr -> Int32 in
            var len = size
            return sysctlbyname("kern.osversion", ptr.baseAddress, &len, nil, 0)
        }
        guard status == 0 else { return "" }
        return String(cString: buffer)
    }

    // MARK: - App Group IDs từ plist nhúng

    private static func groupIDsFromStore(_ data: Data, _ bytes: [UInt8]) -> [String: String] {
        let needle = Data("/mobile/Containers/Shared/AppGroup/".utf8)
        let magic = Data("bplist00".utf8)
        var parsedOffsets: Set<Int> = []
        var byPath: [String: Set<String>] = [:]
        var searchStart = data.startIndex

        while let range = data.range(of: needle, options: [], in: searchStart..<data.endIndex) {
            searchStart = range.upperBound
            let hit = range.lowerBound
            let from = max(0, hit - 16_384)
            var plistStart: Int?
            var candidate = hit - magic.count
            while candidate >= from {
                if Data(data[candidate..<(candidate + magic.count)]) == magic { plistStart = candidate; break }
                if candidate == 0 { break }
                candidate -= 1
            }
            guard let start = plistStart, !parsedOffsets.contains(start) else { continue }
            parsedOffsets.insert(start)
            var minimum = (hit - start) + needle.count
            for _ in 0..<8 {
                guard let length = bplistLength(data, bytes, start, minimum) else { break }
                guard start + length <= data.count else { break }
                let slice = data.subdata(in: start..<(start + length))
                if let plist = try? PropertyListSerialization.propertyList(from: slice, options: [], format: nil) {
                    collectGroupPairs(plist, into: &byPath, depth: 0)
                    break
                }
                minimum = length + 1
            }
        }

        var result: [String: String] = [:]
        for (path, ids) in byPath where ids.count == 1 { result[path] = ids.first! }
        return result
    }

    private static func bplistLength(_ data: Data, _ bytes: [UInt8], _ start: Int, _ minimum: Int) -> Int? {
        let upperBound = min(65_536, data.count - start)
        var length = Swift.max(minimum, 40)
        while length <= upperBound {
            let trailer = start + length - 32
            if trailer < start { return nil }
            if bytes[trailer] != 0 || bytes[trailer + 1] != 0 || bytes[trailer + 2] != 0 ||
               bytes[trailer + 3] != 0 || bytes[trailer + 4] != 0 {
                length += 1
                continue
            }
            let offsetSize = Int(bytes[trailer + 6])
            let refSize = Int(bytes[trailer + 7])
            guard offsetSize >= 1, offsetSize <= 8, refSize >= 1, refSize <= 8 else {
                length += 1
                continue
            }
            guard let objects = be64(bytes, trailer + 8),
                  let top = be64(bytes, trailer + 16),
                  let table = be64(bytes, trailer + 24) else { return nil }
            guard objects > 0, objects <= 100_000, top < objects, table >= 8, table <= UInt64(upperBound) else {
                length += 1
                continue
            }
            let tableBytes = objects * UInt64(offsetSize)
            let (sum1, overflow1) = tableBytes.addingReportingOverflow(table)
            guard !overflow1 else {
                length += 1
                continue
            }
            let (expectedLength, overflow2) = sum1.addingReportingOverflow(32)
            guard !overflow2 else {
                length += 1
                continue
            }
            if expectedLength == UInt64(length) { return length }
            length += 1
        }
        return nil
    }

    private static let groupRoot = "/private/var/mobile/Containers/Shared/AppGroup/"

    private static func groupKey(_ value: Any?) -> String? {
        guard let path = value as? String else { return nil }
        var clean = path
        if clean.hasPrefix("/var/") { clean = "/private" + clean }
        while clean.hasSuffix("/") { clean.removeLast() }
        guard clean.hasPrefix(groupRoot) else { return nil }
        let uuid = String(clean.dropFirst(groupRoot.count))
        guard uuid.count == 36, UUID(uuidString: uuid) != nil else { return nil }
        return groupRoot + uuid.uppercased()
    }

    private static func plausibleGroupID(_ value: Any?) -> Bool {
        guard let id = value as? String, id.count >= 3, id.count <= 255 else { return false }
        return !id.hasPrefix(".") && !id.hasSuffix(".") && !id.contains("/") && id.contains(".")
    }

    private static func collectGroupPairs(_ object: Any?, into byPath: inout [String: Set<String>], depth: Int) {
        guard depth <= 6 else { return }
        if let dict = object as? [AnyHashable: Any] {
            for (key, value) in dict {
                if let path = groupKey(value), plausibleGroupID(key) {
                    let identifier = String(describing: key)
                    byPath[path, default: []].insert(identifier)
                } else {
                    collectGroupPairs(value, into: &byPath, depth: depth + 1)
                }
            }
        } else if let array = object as? [Any] {
            for item in array { collectGroupPairs(item, into: &byPath, depth: depth + 1) }
        }
    }

    // MARK: - Diagnostics

    /// Compact `.csstore` record trace for a specific bundle ID when `path` is missing (`path=-`).
    static func diagnosticLines(for bundleID: String, in data: Data) -> [String] {
        let needle = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty, data.count >= minStoreBytes, data.count <= maxStoreBytes else { return [] }
        let b = [UInt8](data)
        let n = b.count
        guard n >= 4, b[0] == 0x62, b[1] == 0x64, b[2] == 0x73, b[3] == 0x6c else { return [] }
        let heap = data.range(of: Data("<string>".utf8))?.lowerBound ?? 0

        var hitRefs: Set<UInt32> = []
        var refText: [UInt32: String] = [:]
        var pos = 0
        while pos <= n - 8, hitRefs.count < 8 {
            if let sid = u32(b, pos), sid > 0, sid < maxStringID,
               let len = u32(b, pos + 4), len > 0, len < 0x400,
               let s = csString(b, pos), s.lowercased() == needle {
                let ref = sid << 2
                hitRefs.insert(ref)
                refText[ref] = "sid=0x\(String(sid, radix: 16))@0x\(String(pos, radix: 16))(heap=\(pos >= heap))"
            }
            pos += 4
        }
        guard !hitRefs.isEmpty else {
            let rawHits = data.range(of: Data(bundleID.utf8)) != nil
            return ["launchservices: diag[\(bundleID)] no exact csString hit (rawUtf8=\(rawHits))"]
        }

        struct CandidateRec {
            let body: Int
            let size: UInt32
            let hitOff: UInt32
            let hitRef: UInt32
        }
        var candidates: [CandidateRec] = []
        var seenBodies = Set<Int>()
        var q = 0
        while q + 4 <= n, candidates.count < 12 {
            if let val = u32(b, q), val != 0, val & 3 == 0, hitRefs.contains(val) {
                var k = 0
                while k < 0x400 && q >= 8 + k {
                    let recHdr = q - 8 - k
                    if let sz = u32(b, recHdr + 4),
                       sz >= 0x80, sz <= 0x800, sz % 4 == 0,
                       UInt32(k) < sz, recHdr + 8 + Int(sz) <= n {
                        let body = recHdr + 8
                        if seenBodies.insert(body).inserted {
                            candidates.append(CandidateRec(body: body, size: sz, hitOff: UInt32(k), hitRef: val))
                        }
                    }
                    k += 4
                }
            }
            q += 4
        }

        var dumpNeed = [UInt8](repeating: 0, count: Int(maxStringID / 8))
        let top = candidates.prefix(6)
        for c in top {
            var f = 0
            while f + 4 <= Int(c.size), f < 0x300, c.body + f + 4 <= n {
                if let ref = u32(b, c.body + f), ref != 0, ref & 3 == 0, (ref >> 2) < maxStringID {
                    markNeed(ref, &dumpNeed)
                }
                f += 4
            }
        }
        let dumpStrings = passTwo(b, n, dumpNeed, heap).strings
        var out = ["launchservices: diag[\(bundleID)] refs=[\(refText.values.sorted().joined(separator: ", "))] recs=\(candidates.count)"]
        for c in top {
            var fields: [String] = []
            var f = 0
            while f + 4 <= Int(c.size), f < 0x300, c.body + f + 4 <= n {
                if let ref = u32(b, c.body + f), ref != 0, ref & 3 == 0,
                   let val = dumpStrings[NSNumber(value: ref >> 2)] {
                    let clipped = val.count > 80 ? String(val.prefix(80)) + "..." : val
                    fields.append("+0x\(String(f, radix: 16))=\"\(clipped)\"")
                    if fields.count >= 12 { break }
                }
                f += 4
            }
            out.append("launchservices: diag[\(bundleID)] sz=0x\(String(c.size, radix: 16)) hit=+0x\(String(c.hitOff, radix: 16)) [\(fields.joined(separator: ", "))]")
        }
        return out
    }

    private static var lastLog = ""
    private static let logLock = NSLock()
    private static func logOnce(_ text: String) {
        logLock.lock()
        defer { logLock.unlock() }
        guard text != lastLog else { return }
        lastLog = text
        NSLog("[Totorox] %@", text)
    }
}

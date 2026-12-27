import Foundation

/// Startup health-check, port phần logic của WQFiles 0.9.19 (`WQHealth.m`).
///
/// Không có giao diện: chỉ trả danh sách check và ghi log. Mục đích là biến
/// những ca "danh sách app rỗng / iOS đã vá / thiếu App Group" thành một dòng
/// log có lý do cụ thể, thay vì để người dùng đoán.
///
/// Các hàm `accessState`, `namesState`, `worst`, `sample` là thuần dữ liệu để
/// unit test mà không cần thiết bị thật.
enum HealthState: Int {
    case ok = 0
    case skipped = 1
    case warning = 2
    case failed = 3

    var label: String {
        switch self {
        case .ok: return "ok"
        case .skipped: return "skipped"
        case .warning: return "warning"
        case .failed: return "FAILED"
        }
    }
}

struct HealthCheck {
    let key: String
    let state: HealthState
    let detail: String
}

enum StartupHealthCheck {

    // MARK: - Pure decisions

    static func worst(_ checks: [HealthCheck]) -> HealthState {
        checks.reduce(HealthState.ok) { current, check in
            check.state.rawValue > current.rawValue ? check.state : current
        }
    }

    /// Một vài folder của app khác có thể bị từ chối vì lý do riêng; đa số phải mở được.
    static func accessState(opened: Int, sampled: Int) -> HealthState {
        guard sampled > 0 else { return .skipped }
        if opened == 0 { return .failed }
        return opened * 2 >= sampled ? .ok : .warning
    }

    static func namesState(namesLoaded: Bool, knownName: Bool, labeled: Int, sampled: Int) -> HealthState {
        guard namesLoaded, knownName else { return .warning }
        if sampled > 0, labeled * 2 < sampled { return .warning }
        return .ok
    }

    /// Lấy tối đa `count` folder rải đều, bỏ folder của chính app.
    static func sample(_ containers: [String], home: String, count: Int = 8) -> [String] {
        guard count > 0 else { return [] }
        func normalize(_ raw: String) -> String {
            var p = raw.hasSuffix("/") ? String(raw.dropLast()) : raw
            if p.hasPrefix("/private/var/") {
                p = String(p.dropFirst("/private".count))
            }
            return p
        }
        let own = normalize(home)
        let others = containers.filter { normalize($0) != own }
        guard others.count > count else { return others }
        return (0..<count).map { others[$0 * others.count / count] }
    }

    // MARK: - Run

    @discardableResult
    static func run() -> [HealthCheck] {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let osText = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        let patchHint = WorseQuery.isPatchedBuild
        let group = WorseQuery.grantGroup
        // worse_query chỉ áp dụng trên iOS 26.0–27.3 beta 1 (khi chưa bị vá).
        // iOS 16–18 và 27.3 beta 2–27.3 RC dùng hotd0g / DarkSword / MHA-C2;
        // thiếu App Group ở đây KHÔNG phải lỗi.
        let hotd0gActive = Hotd0g.isActiveRoute
        let worseQueryExpected = os.majorVersion >= 26 && !hotd0gActive
        let kernelApplicable = KernelExploit.isApplicable(
            major: os.majorVersion,
            minor: os.minorVersion,
            patch: os.patchVersion,
            build: AppInfo.osBuild
        )
        let legacyBackendDesc = hotd0gActive
            ? (kernelApplicable ? "kernel exploit / hotd0g" : "hotd0g")
            : (kernelApplicable ? "kernel exploit / MHA-C2" : "MHA-C2")
        var checks: [HealthCheck] = []

        // 1. App Group — chỉ đánh giá bắt buộc khi worse_query dùng mà không có hotd0g fallback.
        let canFallbackHotd0g = Hotd0g.isFallbackSupported
        let groupState: HealthState = !worseQueryExpected ? .skipped
            : group != nil ? .ok
            : canFallbackHotd0g ? .warning
            : .failed
        let groupDetail: String = !worseQueryExpected
            ? "worse_query chỉ dùng 26.0.2–27.3 beta 1; iOS \(osText) dùng \(legacyBackendDesc)"
            : group ?? (canFallbackHotd0g
                ? "thiếu App Group — fallback qua hotd0g"
                : "thiếu: bản ký đã bỏ entitlement/provisioning group")
        checks.append(HealthCheck(key: "App Group", state: groupState, detail: groupDetail))

        // 2. Folder của app khác — lấy từ CM class 1…14 (không cần token).
        let allPaths = Array(ContainerStore.containerManagerPairs().values)
        let home = (NSHomeDirectory() as NSString).resolvingSymlinksInPath
        let sample = Self.sample(allPaths, home: home, count: 8)
        let needsAppGroupOnly = group == nil && !canFallbackHotd0g
        let foldersState: HealthState = !worseQueryExpected ? .skipped
            : needsAppGroupOnly ? .skipped
            : allPaths.isEmpty ? .failed
            : sample.isEmpty ? .failed
            : .ok
        let foldersDetail = !worseQueryExpected
            ? "iOS \(osText): dùng \(legacyBackendDesc) (\(allPaths.count) container từ MCM)"
            : needsAppGroupOnly ? "cần App Group"
            : allPaths.isEmpty ? "không tìm thấy container nào trên thiết bị"
            : "\(allPaths.count) container"
        checks.append(HealthCheck(key: "Other apps' folders",
                                  state: foldersState, detail: foldersDetail))

        // 3. Sandbox access — thử mở thật từng folder mẫu (trên iOS < 26 hotd0g cấp
        //    quyền lười khi quét/truy cập nên tại thời điểm early-init có thể chưa mở).
        var opened = 0
        for path in sample where SandboxGrantRouter.verifyAccess(path: path) == 0 {
            opened += 1
        }
        let access: HealthState = !worseQueryExpected && opened == 0
            ? .skipped
            : Self.accessState(opened: opened, sampled: sample.count)
        let accessDetail: String
        if access == .skipped {
            accessDetail = !worseQueryExpected
                ? "iOS \(osText) cấp quyền khi quét qua \(legacyBackendDesc)"
                : "không có folder để thử"
        } else if access == .failed && patchHint {
            accessDetail = "\(opened)/\(sample.count) mở được; iOS \(osText) đã vá worse_query từ 27.3 beta 2"
        } else if access == .failed {
            accessDetail = "\(opened)/\(sample.count) mở được; kiểm tra access cache / App Group dùng chung"
        } else {
            accessDetail = "\(opened)/\(sample.count) folder mẫu mở được"
        }
        checks.append(HealthCheck(key: "Sandbox access", state: access, detail: accessDetail))

        // 4. App names — dùng cache csstore có sẵn, không tải mới ở đây.
        let store = ContainerMetadataCache.shared.cachedLSStore
        let namesLoaded = store != nil
        let knownName = store?.displayNameByBundleID["com.apple.mobilesafari"] != nil
        let labeled = sample.filter { store?.bundleIDByContainerPath[$0] != nil }.count
        let names: HealthState = (!worseQueryExpected || access == .failed || needsAppGroupOnly || !namesLoaded) ? .skipped
            : Self.namesState(namesLoaded: namesLoaded, knownName: knownName,
                              labeled: labeled, sampled: sample.count)
        let namesDetail = !namesLoaded && worseQueryExpected && access != .failed && !needsAppGroupOnly
            ? "chưa nạp cache csstore — chờ quét"
            : names == .skipped
                ? (!worseQueryExpected ? "chờ quét csstore qua \(legacyBackendDesc)" : "cần sandbox access")
                : names == .ok ? "\(labeled)/\(sample.count) folder mẫu có tên"
                : "csstore layout chưa nhận diện (\(labeled)/\(sample.count))"
        checks.append(HealthCheck(key: "App names", state: names, detail: namesDetail))

        // 5. Phiên bản iOS.
        let supportedVersion = ExploitSupportPolicy.isSupported(
            major: os.majorVersion,
            minor: os.minorVersion,
            patch: os.patchVersion,
            build: AppInfo.osBuild
        ) && (!patchHint || hotd0gActive)
        let versionDetail = (patchHint && !hotd0gActive)
            ? "iOS \(osText): Apple đã vá worse_query ở 27.3 beta 2"
            : (!kernelApplicable && hotd0gActive)
                ? (patchHint
                    ? "iOS \(osText): hỗ trợ qua hotd0g (worse_query đã vá từ 27.3 beta 2)"
                    : "iOS \(osText): hỗ trợ qua hotd0g (kernel exploit không áp dụng)")
                : supportedVersion ? osText
                : "iOS \(osText) chưa được xác minh với bản này"
        checks.append(HealthCheck(key: "iOS version",
                                  state: supportedVersion ? .ok : .warning,
                                  detail: versionDetail))

        let summary = checks.map { "\($0.key)=\($0.state.label)" }.joined(separator: ", ")
        log("health: iOS \(osText): \(summary) [worst=\(worst(checks).label)]")
        for check in checks where check.state == .failed || check.state == .warning {
            log("health: \(check.key) — \(check.detail)")
        }
        return checks
    }
}

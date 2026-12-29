import Foundation
import UIKit
import SwiftUI

// MARK: - App Container Info Model

struct AppContainerInfo: Identifiable, Hashable, Sendable {
    let id: String
    let appName: String
    let bundleID: String
    let udid: String
    let dataPath: String
    let bundlePath: String?
    let appIcon: UIImage?

    var containerPath: String { dataPath }

    init(
        appName: String,
        bundleID: String,
        udid: String,
        dataPath: String,
        bundlePath: String? = nil,
        appIcon: UIImage? = nil
    ) {
        self.id = bundleID.isEmpty ? udid : bundleID
        self.appName = appName
        self.bundleID = bundleID
        self.udid = udid
        self.dataPath = dataPath
        self.bundlePath = bundlePath
        self.appIcon = appIcon
    }

    var shortUDID: String {
        if udid.count >= 16 {
            return "\(udid.prefix(8))-\(udid.dropFirst(8).prefix(4))-...\(udid.suffix(4))"
        }
        return udid
    }

    var shortDataPath: String {
        let prefix = "/private/v..."
        if udid.count >= 12 {
            return "\(prefix)\(udid.suffix(16))/"
        }
        return dataPath
    }

    var shortBundlePath: String? {
        guard let b = bundlePath, !b.isEmpty else { return nil }
        if b.count > 36 {
            let last = (b as NSString).lastPathComponent
            return "/.../\(last)"
        }
        return b
    }

    var initialLetter: String {
        let clean = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = clean.first, first.isLetter {
            return String(first).uppercased()
        }
        let bid = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = bid.first, first.isLetter {
            return String(first).uppercased()
        }
        return "A"
    }

    static func == (lhs: AppContainerInfo, rhs: AppContainerInfo) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

// MARK: - App Icon Avatar View (Used for App Selection Sheet)

/// App picker avatar. Displays the real app icon when available, falls back to
/// bundled game artwork for supported titles, and otherwise renders a calm,
/// deterministic pastel monogram badge instead of a placeholder flag.
struct AppIconAvatarView: View {
    let icon: UIImage?
    let title: String
    let bundleID: String
    let size: CGFloat

    init(info: AppContainerInfo, size: CGFloat = 48) {
        self.icon = info.appIcon
        self.title = info.appName
        self.bundleID = info.bundleID
        self.size = size
    }

    init(icon: UIImage?, title: String, bundleID: String = "", size: CGFloat = 48) {
        self.icon = icon
        self.title = title
        self.bundleID = bundleID
        self.size = size
    }

    private var knownGameAssetName: String? {
        let key = "\(bundleID) \(title)".lowercased()
        if key.contains("kgvn") || key.contains("kgtw") || key.contains("allstar")
            || key.contains("liên quân") || key.contains("lien quan") || key.contains("aov") {
            return "GameLogoAOV"
        }
        if key.contains("pubg") || key.contains("tencent.ig") {
            return "GameLogoPUBG"
        }
        if key.contains("freefire") || key.contains("free fire") {
            return "GameLogoFreeFire"
        }
        return nil
    }

    private var monogramText: String {
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = cleaned.split(whereSeparator: { $0.isWhitespace || $0 == "-" || $0 == "_" })
        if words.count >= 2,
           let first = words[0].first, first.isLetter,
           let second = words[1].first, second.isLetter {
            return "\(first)\(second)".uppercased()
        }
        if let first = cleaned.first, first.isLetter || first.isNumber {
            return String(first).uppercased()
        }
        let bidPart = bundleID.split(separator: ".").last.map(String.init) ?? bundleID
        if let first = bidPart.first, first.isLetter || first.isNumber {
            return String(first).uppercased()
        }
        return ""
    }

    private var isLikelyGame: Bool {
        let key = "\(bundleID) \(title)".lowercased()
        return key.contains("game") || key.contains("garena") || key.contains("mihoyo")
            || key.contains("hoyoverse") || key.contains("tencent") || key.contains("riot")
            || key.contains("supercell") || key.contains("moonton") || key.contains("vng")
    }

    private var palettePair: (Color, Color) {
        let palettes: [(Color, Color)] = [
            (Color(red: 0.34, green: 0.75, blue: 0.67), Color(red: 0.21, green: 0.59, blue: 0.55)), // Mint
            (Color(red: 0.38, green: 0.65, blue: 0.94), Color(red: 0.24, green: 0.47, blue: 0.84)), // Sky
            (Color(red: 0.53, green: 0.51, blue: 0.93), Color(red: 0.39, green: 0.36, blue: 0.82)), // Indigo
            (Color(red: 0.96, green: 0.54, blue: 0.43), Color(red: 0.85, green: 0.39, blue: 0.31)), // Peach
            (Color(red: 0.93, green: 0.67, blue: 0.33), Color(red: 0.80, green: 0.51, blue: 0.20)), // Amber
            (Color(red: 0.36, green: 0.72, blue: 0.53), Color(red: 0.22, green: 0.57, blue: 0.41)), // Sage
        ]
        let seedString = bundleID.isEmpty ? title : bundleID
        var hash: UInt64 = 5381
        for byte in seedString.utf8 {
            hash = ((hash &<< 5) &+ hash) &+ UInt64(byte)
        }
        return palettes[Int(hash % UInt64(palettes.count))]
    }

    var body: some View {
        let radius = size * 0.22
        Group {
            if let icon {
                Image(uiImage: icon)
                    .resizable()
                    .scaledToFill()
            } else if let assetName = knownGameAssetName, UIImage(named: assetName) != nil {
                Image(assetName)
                    .resizable()
                    .scaledToFill()
            } else {
                let colors = palettePair
                ZStack {
                    LinearGradient(
                        colors: [colors.0, colors.1],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )

                    Circle()
                        .fill(Color.white.opacity(0.18))
                        .frame(width: size * 0.92, height: size * 0.92)
                        .offset(x: -size * 0.28, y: -size * 0.34)

                    if !monogramText.isEmpty {
                        Text(monogramText)
                            .font(.system(
                                size: monogramText.count > 1 ? size * 0.34 : size * 0.42,
                                weight: .bold,
                                design: .rounded
                            ))
                            .foregroundStyle(.white)
                            .shadow(color: Color.black.opacity(0.14), radius: 1.5, x: 0, y: 1)
                    } else {
                        Image(systemName: isLikelyGame ? "gamecontroller.fill" : "app.fill")
                            .font(.system(size: size * 0.42, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .stroke(Color.white.opacity(0.22), lineWidth: 0.6)
        )
        .overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .stroke(Color.black.opacity(0.08), lineWidth: 0.5)
        )
        .accessibilityHidden(true)
    }
}

// MARK: - Persistent scan snapshot (WQ Files AppScanCache equivalent)

struct CachedAppEntry: Codable {
    let appName: String
    let bundleID: String
    let udid: String
    let dataPath: String
    let bundlePath: String?
}

struct AppScanSnapshot: Codable {
    static let currentSchemaVersion: Int = 4

    let schemaVersion: Int
    let apps: [CachedAppEntry]
    let finishedAt: Date
    /// Bundle IDs recorded from csstore when the snapshot was saved. Compared
    /// on next launch in the background; if the set changed (new app installed),
    /// drop the cache and rescan automatically.
    let bundleIDs: [String]
    /// Container UUIDs recorded from MCM / scan when the snapshot was saved.
    /// Acts as a secondary fast detector for newly installed or removed apps
    /// even when csstore is unavailable.
    let containerUUIDs: [String]

    enum CodingKeys: String, CodingKey { case schemaVersion, apps, finishedAt, bundleIDs, containerUUIDs }

    init(
        schemaVersion: Int = AppScanSnapshot.currentSchemaVersion,
        apps: [CachedAppEntry],
        finishedAt: Date,
        bundleIDs: [String],
        containerUUIDs: [String] = []
    ) {
        self.schemaVersion = schemaVersion
        self.apps = apps
        self.finishedAt = finishedAt
        self.bundleIDs = bundleIDs
        self.containerUUIDs = containerUUIDs
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        apps = try c.decode([CachedAppEntry].self, forKey: .apps)
        finishedAt = try c.decode(Date.self, forKey: .finishedAt)
        bundleIDs = try c.decodeIfPresent([String].self, forKey: .bundleIDs) ?? []
        containerUUIDs = try c.decodeIfPresent([String].self, forKey: .containerUUIDs) ?? []
    }
}

/// Persistent app scan snapshot: once the app has completed a full scan, later
/// launches restore the cached app list immediately (<10ms) and only rescan in
/// the background when a new/removed app is detected (or the user pulls to refresh).
enum AppScanCache {
    /// Long safety TTL (30 days); invalidation is driven by new-app detection
    /// (`bundleIDs` / `containerUUIDs` diff) or manual refresh rather than a short timer.
    static let ttl: TimeInterval = 30 * 24 * 3600

    /// Rejects partial fallback-only scans (e.g. when both csstore and MCM enumeration
    /// were empty so only the ~24 built-in research identifiers resolved).
    static func isCompleteSnapshot(appCount: Int, bundleIDCount: Int, containerUUIDCount: Int) -> Bool {
        guard appCount > 2 else { return false }
        return bundleIDCount > 0 || containerUUIDCount >= 5 || appCount >= 40
    }

    /// True when most cached apps only have raw bundle IDs instead of real display names
    /// (for example after restoring a snapshot produced before `.csstore` parsing was available).
    static func needsDisplayNameRefresh(apps: [CachedAppEntry]) -> Bool {
        guard apps.count >= 10 else { return false }
        let rawCount = apps.reduce(into: 0) { count, entry in
            let name = entry.appName.trimmingCharacters(in: .whitespacesAndNewlines)
            let bid = entry.bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty || name.caseInsensitiveCompare(bid) == .orderedSame {
                count += 1
            }
        }
        return rawCount * 5 >= apps.count * 3
    }

    private static var fileURL: URL? {
        guard let base = try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ) else { return nil }
        return base.appendingPathComponent("TotoroxAppScanCache.json")
    }

    static func load() -> AppScanSnapshot? {
        guard let url = fileURL,
              let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(AppScanSnapshot.self, from: data) else { return nil }
        guard snapshot.schemaVersion == AppScanSnapshot.currentSchemaVersion,
              Date().timeIntervalSince(snapshot.finishedAt) < ttl,
              isCompleteSnapshot(
                  appCount: snapshot.apps.count,
                  bundleIDCount: snapshot.bundleIDs.count,
                  containerUUIDCount: snapshot.containerUUIDs.count
              ) else {
            invalidate()
            return nil
        }
        return snapshot
    }

    static func store(_ apps: [AppContainerInfo], bundleIDs: [String], containerUUIDs: [String] = []) {
        let uniqueBundleIDs = Array(Set(bundleIDs)).sorted()
        let uniqueUUIDs = Array(Set(containerUUIDs.map { $0.uppercased() })).sorted()
        guard let url = fileURL,
              isCompleteSnapshot(
                  appCount: apps.count,
                  bundleIDCount: uniqueBundleIDs.count,
                  containerUUIDCount: uniqueUUIDs.count
              ) else { return }
        let entries = apps.map {
            CachedAppEntry(appName: $0.appName,
                           bundleID: $0.bundleID,
                           udid: $0.udid,
                           dataPath: $0.dataPath,
                           bundlePath: $0.bundlePath)
        }
        let snapshot = AppScanSnapshot(apps: entries,
                                       finishedAt: Date(),
                                       bundleIDs: uniqueBundleIDs,
                                       containerUUIDs: uniqueUUIDs)
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func invalidate() {
        guard let url = fileURL else { return }
        try? FileManager.default.removeItem(at: url)
    }
}

// MARK: - App Container Scanner Engine

final class AppContainerScanner: ObservableObject, @unchecked Sendable {
    static let shared = AppContainerScanner()

    @Published private(set) var apps: [AppContainerInfo] = []
    var scannedApps: [AppContainerInfo] {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return _cachedAppsSnapshot.isEmpty ? apps : _cachedAppsSnapshot
    }
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var statusMessage: String = ""
    /// Tiến độ quét container, dùng cho thanh progress ở tab 1 và tab 2.
    @Published private(set) var isScanning: Bool = false
    @Published private(set) var scanCompleted: Int = 0
    @Published private(set) var scanTotal: Int = 0

    /// iOS 16–18: UI có thể gọi scan/validation ngay cả khi early-init đã hoãn
    /// prewarm. Chờ kernel exploit hoàn tất trước khi đọc root/csstore.
    /// Khi `hotd0g` khả dụng (iOS 15–18 và 27.3 beta 2–27.3 RC) không cần chờ kernel exploit.
    private func waitForPrivilegesIfNeeded() async {
        let v = AppInfo.versionTuple
        guard v.major < 26,
              !Hotd0g.isActiveRoute,
              KernelExploit.isApplicable(major: v.major, minor: v.minor,
                                         patch: v.patch, build: AppInfo.osBuild) else { return }
        let deadline = Date().addingTimeInterval(45)
        while !AppState.kernelExploitFinished, Date() < deadline {
            if Task.isCancelled { return }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        log("browser: waited for kernel exploit before scanning finished=\(AppState.kernelExploitFinished)")
    }

    /// So sánh danh sách bundle ID (csstore) và container UUID (MCM) hiện tại với
    /// snapshot đã lưu; nếu có app mới cài hoặc vừa gỡ thì tự invalidate cache và
    /// quét full lại ở nền, trong khi danh sách cũ vẫn hiển thị ngay lập tức.
    private func validateSnapshotAndRescanIfNeeded(_ snapshot: AppScanSnapshot) {
        Task.detached(priority: .utility) { [weak self] in
            guard let self = self else { return }
            if !AppScanCache.isCompleteSnapshot(
                appCount: snapshot.apps.count,
                bundleIDCount: snapshot.bundleIDs.count,
                containerUUIDCount: snapshot.containerUUIDs.count
            ) {
                AppScanCache.invalidate()
                _ = await self.scanAllContainers(forceRefresh: true)
                return
            }
            await self.waitForPrivilegesIfNeeded()

            let needsNames = AppScanCache.needsDisplayNameRefresh(apps: snapshot.apps)

            // 1. Primary check: LaunchServices csstore bundle ID set
            if !snapshot.bundleIDs.isEmpty || needsNames {
                let current = ContainerStore.launchServicesStoreIdentifiers()
                if !snapshot.bundleIDs.isEmpty, !current.isEmpty {
                    let savedSet = Set(snapshot.bundleIDs)
                    let currentSet = Set(ContainerMetadataCache.shared.rawLaunchServicesIDs ?? current)
                    if savedSet != currentSet {
                        log("browser: installed app set changed (csstore) \(savedSet.count) -> \(currentSet.count), rescanning")
                        AppScanCache.invalidate()
                        _ = await self.scanAllContainers(forceRefresh: true)
                        return
                    }
                }
            }

            // 1b. Enrich restored snapshot names if csstore or bundle Info.plist can now resolve them
            if needsNames || ContainerMetadataCache.shared.cachedLSStore != nil {
                let enriched = self.enrichCachedAppsWithDisplayNames(allowBundleRootScan: needsNames)
                if enriched > 0 {
                    let refreshed = self.buildSortedSnapshotFromCache()
                    let lsIDs = ContainerMetadataCache.shared.rawLaunchServicesIDs
                        ?? ContainerMetadataCache.shared.cachedLaunchServicesIDs
                        ?? snapshot.bundleIDs
                    AppScanCache.store(refreshed,
                                       bundleIDs: lsIDs,
                                       containerUUIDs: snapshot.containerUUIDs)
                    log("browser: enriched \(enriched) restored app names in background")
                    await MainActor.run {
                        self.apps = refreshed
                        NotificationCenter.default.post(name: .totoroxContainersDidUpdate, object: nil)
                    }
                }
            }

            // 2. Secondary check: MCM container UUIDs (fast, works even when csstore is unavailable)
            if snapshot.containerUUIDs.count >= 5 {
                var detail: NSString? = nil
                let records = MCMEnumerateApplicationContainers(4_096, &detail)
                let currentUUIDs: [String] = records.compactMap { rec in
                    guard let path = rec["path"] as? String,
                          ContainerStore.isApplicationContainerPath(path) else { return nil }
                    let uuid = (path as NSString).lastPathComponent.uppercased()
                    return UUID(uuidString: uuid) != nil ? uuid : nil
                }
                if currentUUIDs.count >= 5 {
                    let savedUUIDSet = Set(snapshot.containerUUIDs.map { $0.uppercased() })
                    let currentUUIDSet = Set(currentUUIDs)
                    if savedUUIDSet != currentUUIDSet {
                        log("browser: container UUID set changed (MCM) \(savedUUIDSet.count) -> \(currentUUIDSet.count), rescanning")
                        AppScanCache.invalidate()
                        _ = await self.scanAllContainers(forceRefresh: true)
                        return
                    }
                }
            }
        }
    }

    private func publishScanProgress(completed: Int, total: Int) {
        Task { @MainActor in
            self.scanCompleted = completed
            self.scanTotal = total
        }
    }

    private let cacheLock = NSRecursiveLock()
    private var cacheByBundleID: [String: AppContainerInfo] = [:]
    private var cacheByUDID: [String: AppContainerInfo] = [:]
    private var _cachedAppsSnapshot: [AppContainerInfo] = []
    private var mcmContainerPaths: [String] = []
    private(set) var hasCompletedFullScan: Bool = false
    private var hasCompletedFastPass: Bool = false
    private var activeScanTask: Task<[AppContainerInfo], Never>? = nil
    private var scanGeneration: UInt64 = 0
    private var pendingForceRefresh: Bool = false

    private func withCacheLock<T>(_ body: () -> T) -> T {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return body()
    }

    private init() {}

    func getCachedInfo(forUDID udid: String) -> AppContainerInfo? {
        let clean = udid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        cacheLock.lock()
        defer { cacheLock.unlock() }
        guard let found = cacheByUDID[clean.uppercased()] ?? cacheByUDID[clean.lowercased()] ?? cacheByUDID[clean] else {
            return nil
        }
        guard ContainerStore.isValidAppBundleID(found.bundleID, uuid: clean) else {
            return nil
        }
        return found
    }

    func getCachedInfo(forBundleID bundleID: String) -> AppContainerInfo? {
        let clean = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ContainerStore.isValidAppBundleID(clean) else { return nil }
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return cacheByBundleID[clean] ?? cacheByBundleID[clean.lowercased()]
    }

    func allCachedApps() -> [AppContainerInfo] {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return _cachedAppsSnapshot
    }

    @discardableResult
    private func registerResolvedApp(
        bundleID: String,
        containerPath: String,
        preferredName: String? = nil,
        preferredBundlePath: String? = nil,
        preferredIcon: UIImage? = nil,
        bundleCatalog: [String: ApplicationBundleMetadata] = [:]
    ) -> AppContainerInfo? {
        let cleanBundleID = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let canonicalPath = ContainerDiscoveryMerger.canonicalPath(containerPath)
        let finalPath = canonicalPath.isEmpty ? containerPath : canonicalPath
        guard !finalPath.isEmpty else { return nil }

        let udid = (finalPath as NSString).lastPathComponent
        guard ContainerStore.isValidAppBundleID(cleanBundleID, uuid: udid) else {
            return nil
        }

        let proxyInfo = appInfoForBundleID(cleanBundleID) as? [String: Any] ?? [:]
        let proxyName = proxyInfo["name"] as? String
        let catalogMeta = bundleCatalog[cleanBundleID]
        let bPath = preferredBundlePath
            ?? (proxyInfo["bundlePath"] as? String)
            ?? ContainerStore.launchServicesBundlePath(for: cleanBundleID)
        let lsDisplayName = ContainerStore.launchServicesDisplayName(for: cleanBundleID)

        var resolvedName = AppDisplayNamePolicy.resolve(
            bundleID: cleanBundleID,
            // Metadata plist thường trả displayName = "" (rỗng, không phải nil):
            // `??` ở các call site không fallback sang tên csstore. Đưa tên
            // csstore vào đây để mọi luồng đăng ký đều có ứng viên cuối cùng.
            candidates: [preferredName, catalogMeta?.displayName, proxyName, lsDisplayName]
        )
        if resolvedName.caseInsensitiveCompare(cleanBundleID) == .orderedSame,
           let plistName = ContainerStore.readBundleDisplayName(at: bPath, bundleID: cleanBundleID) {
            resolvedName = AppDisplayNamePolicy.resolve(
                bundleID: cleanBundleID,
                candidates: [plistName]
            )
        }
        let icon = preferredIcon
            ?? (proxyInfo["icon"] as? UIImage)
            ?? ContainerMetadataCache.shared.cachedIcon(for: cleanBundleID)
            ?? iconForBundleID(cleanBundleID)
            ?? (bPath.flatMap { iconForBundlePath($0) })

        let info = AppContainerInfo(
            appName: resolvedName,
            bundleID: cleanBundleID,
            udid: udid,
            dataPath: finalPath,
            bundlePath: bPath,
            appIcon: icon
        )
        storeInCache(info)
        return info
    }

    private func storeInCache(_ app: AppContainerInfo) {
        guard ContainerStore.isValidAppBundleID(app.bundleID, uuid: app.udid) else {
            return
        }
        cacheLock.lock()
        cacheByBundleID[app.bundleID] = app
        cacheByBundleID[app.bundleID.lowercased()] = app
        if !app.udid.isEmpty {
            cacheByUDID[app.udid.uppercased()] = app
            cacheByUDID[app.udid.lowercased()] = app
            cacheByUDID[app.udid] = app
        }
        cacheLock.unlock()

        if !app.udid.isEmpty {
            let meta = AppContainerMetadata(
                uuid: app.udid,
                containerPath: app.dataPath,
                bundleID: app.bundleID,
                appName: app.appName,
                icon: app.appIcon,
                isUserApp: !app.bundleID.hasPrefix("com.apple."),
                modificationDate: nil
            )
            ContainerMetadataCache.shared.store(app: meta)
            ContainerStore.setCachedMapping(uuid: app.udid, bundleID: app.bundleID)
        }
    }

    private func buildSortedSnapshotFromCache() -> [AppContainerInfo] {
        cacheLock.lock()
        var uniqueByBundleID: [String: AppContainerInfo] = [:]
        for (k, v) in cacheByBundleID where k == v.bundleID {
            uniqueByBundleID[v.bundleID.lowercased()] = v
        }
        if uniqueByBundleID.isEmpty {
            for v in cacheByBundleID.values {
                uniqueByBundleID[v.bundleID.lowercased()] = v
            }
        }
        let sorted = Array(uniqueByBundleID.values).sorted { a, b in
            let aIsSystem = a.bundleID.hasPrefix("com.apple.")
            let bIsSystem = b.bundleID.hasPrefix("com.apple.")
            if aIsSystem != bIsSystem {
                return !aIsSystem
            }
            let cmp = a.appName.localizedCaseInsensitiveCompare(b.appName)
            if cmp != .orderedSame {
                return cmp == .orderedAscending
            }
            return a.bundleID.localizedCaseInsensitiveCompare(b.bundleID) == .orderedAscending
        }
        _cachedAppsSnapshot = sorted
        cacheLock.unlock()
        ContainerMetadataCache.shared.rebuildApplicationDirectoryListCache()
        return sorted
    }

    /// Bổ sung lại tên hiển thị, đường dẫn `.app` và icon cho các app đã đăng ký từ Stage 1
    /// trước khi `.csstore` được đọc ở Stage 2, và fallback sang quét `Info.plist` trong thư mục
    /// `.app` (đặc biệt trên iOS 16–18 hoặc bản iOS mới khi `.csstore` thiếu tên).
    @discardableResult
    private func enrichCachedAppsWithDisplayNames(allowBundleRootScan: Bool) -> Int {
        let currentApps: [AppContainerInfo] = withCacheLock {
            var unique: [String: AppContainerInfo] = [:]
            for (k, v) in cacheByBundleID where k == v.bundleID {
                unique[v.bundleID.lowercased()] = v
            }
            return Array(unique.values)
        }
        guard !currentApps.isEmpty else { return 0 }

        var renamedCount = 0
        var stillMissingName = 0
        for app in currentApps {
            let needsName = app.appName.caseInsensitiveCompare(app.bundleID) == .orderedSame
            let needsPath = (app.bundlePath ?? "").isEmpty
            let needsIcon = app.appIcon == nil
            guard needsName || needsPath || needsIcon else { continue }

            let bPath = app.bundlePath ?? ContainerStore.launchServicesBundlePath(for: app.bundleID)
            let newName: String
            if needsName {
                let lsName = ContainerStore.launchServicesDisplayName(for: app.bundleID)
                let plistName = ContainerStore.readBundleDisplayName(at: bPath, bundleID: app.bundleID)
                newName = AppDisplayNamePolicy.resolve(
                    bundleID: app.bundleID,
                    candidates: [lsName, plistName, app.appName]
                )
            } else {
                newName = app.appName
            }
            let newIcon = app.appIcon ?? bPath.flatMap { iconForBundlePath($0) }
            if newName != app.appName || bPath != app.bundlePath || (app.appIcon == nil && newIcon != nil) {
                if newName != app.appName {
                    renamedCount += 1
                }
                storeInCache(AppContainerInfo(
                    appName: newName,
                    bundleID: app.bundleID,
                    udid: app.udid,
                    dataPath: app.dataPath,
                    bundlePath: bPath,
                    appIcon: newIcon
                ))
            }
            if newName.caseInsensitiveCompare(app.bundleID) == .orderedSame {
                stillMissingName += 1
            }
        }

        // Nếu vẫn còn app bị tên = bundle ID (ví dụ layout mới chưa nhận diện được tên),
        // quét Info.plist ở `/var/containers/Bundle/Application`, `/Applications`, `/System/Applications`.
        guard allowBundleRootScan, stillMissingName > 0 else { return renamedCount }
        let bundleCatalog = ContainerStore.applicationBundleMetadataCatalog()
        guard !bundleCatalog.isEmpty else { return renamedCount }

        var upgraded = 0
        for app in currentApps where app.appName.caseInsensitiveCompare(app.bundleID) == .orderedSame {
            guard let latest = getCachedInfo(forBundleID: app.bundleID),
                  latest.appName.caseInsensitiveCompare(latest.bundleID) == .orderedSame,
                  let meta = bundleCatalog[latest.bundleID] else { continue }
            let resolved = AppDisplayNamePolicy.resolve(
                bundleID: latest.bundleID,
                candidates: [meta.displayName]
            )
            if resolved.caseInsensitiveCompare(latest.bundleID) != .orderedSame {
                storeInCache(AppContainerInfo(
                    appName: resolved,
                    bundleID: latest.bundleID,
                    udid: latest.udid,
                    dataPath: latest.dataPath,
                    bundlePath: latest.bundlePath,
                    appIcon: latest.appIcon
                ))
                upgraded += 1
            }
        }
        if upgraded > 0 {
            log("browser: enriched \(upgraded) app names from application bundle Info.plist")
        }
        return renamedCount + upgraded
    }

    /// Starts a non-blocking background container scan if not already running or completed.
    func prewarmOnLaunch() {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return
        }
        #if targetEnvironment(simulator)
        return
        #else
        cacheLock.lock()
        if hasCompletedFullScan || activeScanTask != nil {
            cacheLock.unlock()
            return
        }
        cacheLock.unlock()
        Task.detached(priority: .userInitiated) {
            _ = await self.scanAllContainers(forceRefresh: false)
        }
        #endif
    }

    /// Fast synchronous pass (<100ms) for immediate container resolution without running
    /// 2,000,000-inode brute-force or 12 MB .csstore scans. Must be called from a background thread.
    func performFastPassSync() {
        cacheLock.lock()
        if hasCompletedFastPass && !_cachedAppsSnapshot.isEmpty {
            cacheLock.unlock()
            return
        }
        hasCompletedFastPass = true
        cacheLock.unlock()

        // 1. Direct POSIX opendir of /var/mobile/Containers/Data/Application (if accessible without inode scan)
        for root in ["/var/mobile/Containers/Data/Application", "/private/var/mobile/Containers/Data/Application"] {
            if let dir = opendir(root) {
                defer { closedir(dir) }
                while let dp = readdir(dir) {
                    let name = withUnsafePointer(to: &dp.pointee.d_name) { ptr in
                        String(cString: UnsafeRawPointer(ptr).assumingMemoryBound(to: CChar.self))
                    }
                    guard UUID(uuidString: name) != nil else { continue }
                    let full = (root as NSString).appendingPathComponent(name)
                    if let meta = ContainerStore.readContainerMetadata(containerPath: full),
                       ContainerStore.isValidAppBundleID(meta.bundleID, uuid: name) {
                        _ = registerResolvedApp(
                            bundleID: meta.bundleID,
                            containerPath: full,
                            preferredName: meta.displayName
                        )
                    }
                }
            }
        }

        // 2. Container-manager enumeration: identifier+path pairs for every app
        //    container, with no sandbox extension. One class is not enough on
        //    iOS 27 (27.0.1 answered a class-2 query with a single container and
        //    that emptied the browser), so the bridge walks the classes the
        //    reference app walks and keeps what lives under the app-data root.
        var mcmDetail: NSString? = nil
        let mcmRecords = MCMEnumerateApplicationContainers(4_096, &mcmDetail)
        log("browser: MCM app containers=\(mcmRecords.count) " +
            "classes=\(mcmDetail.map(String.init) ?? "none")")
        // SandboxGrantRouter uses worse_query exclusively on iOS 26+.
        _ = mcmRecords
        var containerManagerPaths: [String] = []
        containerManagerPaths.reserveCapacity(mcmRecords.count)
        var mcmActivationFailures = 0
        var mcmActivationAttempts = 0
        for record in mcmRecords {
            guard let containerPath = record["path"] as? String,
                  let identifier = record["identifier"] as? String,
                  ContainerStore.isApplicationContainerPath(containerPath) else { continue }
            let containerClass = (record["class"] as? NSNumber)?.uint64Value ?? 2
            let udid = (containerPath as NSString).lastPathComponent
            containerManagerPaths.append(containerPath)
            if getCachedInfo(forUDID: udid) != nil { continue }

            // Activate the container lease with the identifier the daemon itself
            // reported: on iOS 27 a container is registered under its UUID, and
            // the lease token is what makes its files readable. When the daemon
            // hands out no token at all, stop after a few probes instead of
            // paying one round-trip per container on every scan.
            if mcmActivationAttempts < 3 || mcmActivationFailures < mcmActivationAttempts {
                mcmActivationAttempts += 1
                var activateError: NSString?
                if MCMActivateContainerPath(containerClass, identifier, false, &activateError) == nil {
                    mcmActivationFailures += 1
                }
            }

            // Older builds report the bundle id as the class-2 identifier: no
            // metadata read, no grant, straight into the list.
            if ContainerStore.isValidAppBundleID(identifier, uuid: udid) {
                _ = registerResolvedApp(bundleID: identifier, containerPath: containerPath)
                continue
            }

            // Newer builds report the container UUID, so the name only exists in
            // the container's metadata plist. One lease here; the result is
            // cached by UUID afterwards, so this is a first-scan cost only.
            if let meta = ContainerStore.readContainerMetadata(containerPath: containerPath),
               ContainerStore.isValidAppBundleID(meta.bundleID, uuid: udid) {
                _ = registerResolvedApp(
                    bundleID: meta.bundleID,
                    containerPath: containerPath,
                    preferredName: meta.displayName
                )
            }
            // Deliberately not `markUnresolved` here: a missing token is
            // transient, and the unresolved set has no TTL, so a poisoned entry
            // would hide the app for the rest of the session.
        }
        if mcmActivationFailures > 0 {
            log("browser: MCM lease activation failed for \(mcmActivationFailures)/\(mcmActivationAttempts) probes")
        }
        cacheLock.lock()
        mcmContainerPaths = containerManagerPaths
        cacheLock.unlock()

        // 3. LaunchServices / MobileInstallation API
        let lsInfo = installedAppInfo() as? [String: [String: Any]] ?? [:]
        for (bundleID, info) in lsInfo where ContainerStore.isValidAppBundleID(bundleID) {
            if getCachedInfo(forBundleID: bundleID) != nil { continue }
            var dataPath = info["container"] as? String ?? ""
            if dataPath.isEmpty {
                var lookupError: NSString?
                if let mcmPath = MCMActivateContainerPath(2, bundleID, false, &lookupError)
                    ?? MCMContainerPathForIdentifier(2, bundleID, false, &lookupError) {
                    dataPath = mcmPath
                    ContainerMetadataCache.shared.markBundleActivated(bundleID)
                }
            }
            guard !dataPath.isEmpty else { continue }
            let meta = ContainerStore.readContainerMetadata(containerPath: dataPath)
            _ = registerResolvedApp(
                bundleID: meta?.bundleID ?? bundleID,
                containerPath: dataPath,
                preferredName: meta?.displayName ?? (info["name"] as? String),
                preferredBundlePath: info["bundlePath"] as? String,
                preferredIcon: info["icon"] as? UIImage
            )
        }

        // 4. Built-in Research / Common iOS App Identifiers via MCM
        for candidateID in ContainerStore.researchAppIdentifiers where ContainerStore.isValidAppBundleID(candidateID) {
            if getCachedInfo(forBundleID: candidateID) != nil { continue }
            var actError: NSString? = nil
            if let path = MCMActivateContainerPath(2, candidateID, false, &actError),
               ContainerStore.isApplicationContainerPath(path) {
                ContainerMetadataCache.shared.markBundleActivated(candidateID)
                let meta = ContainerStore.readDirectMetadataIfAvailable(containerPath: path)
                _ = registerResolvedApp(
                    bundleID: meta?.bundleID ?? candidateID,
                    containerPath: path,
                    preferredName: meta?.displayName
                )
            }
        }

        _ = buildSortedSnapshotFromCache()
    }

    /// Scans all application containers on a background thread using a deduplicated two-stage pipeline.
    func scanAllContainers(forceRefresh: Bool = false) async -> [AppContainerInfo] {
        enum PrecheckDecision {
            case awaitTask(Task<[AppContainerInfo], Never>)
            case returnCached([AppContainerInfo])
            case tryDiskSnapshot(UInt64)
            case startLiveScan
        }

        var shouldForce = forceRefresh
        while true {
            let decision: PrecheckDecision = withCacheLock {
                if let inFlight = activeScanTask {
                    if shouldForce {
                        pendingForceRefresh = true
                    }
                    return .awaitTask(inFlight)
                }
                if !shouldForce && !pendingForceRefresh && hasCompletedFullScan && !_cachedAppsSnapshot.isEmpty {
                    return .returnCached(_cachedAppsSnapshot)
                }
                if !shouldForce && !pendingForceRefresh {
                    return .tryDiskSnapshot(scanGeneration)
                }
                return .startLiveScan
            }

            switch decision {
            case .awaitTask(let inFlight):
                let result = await inFlight.value
                if shouldForce {
                    continue
                }
                return result
            case .returnCached(let existing):
                await MainActor.run {
                    if self.apps.isEmpty {
                        self.apps = existing
                    }
                }
                return existing
            case .tryDiskSnapshot(let snapshotGen):
                if let snapshot = AppScanCache.load() {
                    let entries = snapshot.apps.map {
                        AppContainerInfo(
                            appName: $0.appName,
                            bundleID: $0.bundleID,
                            udid: $0.udid,
                            dataPath: $0.dataPath,
                            bundlePath: $0.bundlePath
                        )
                    }
                    let restored: [AppContainerInfo]? = withCacheLock {
                        guard scanGeneration == snapshotGen,
                              activeScanTask == nil,
                              !pendingForceRefresh else {
                            return nil
                        }
                        for info in entries where ContainerStore.isValidAppBundleID(info.bundleID, uuid: info.udid) {
                            cacheByBundleID[info.bundleID] = info
                            cacheByBundleID[info.bundleID.lowercased()] = info
                            if !info.udid.isEmpty {
                                cacheByUDID[info.udid.uppercased()] = info
                                cacheByUDID[info.udid.lowercased()] = info
                                cacheByUDID[info.udid] = info
                            }
                        }
                        var uniqueByBundleID: [String: AppContainerInfo] = [:]
                        for (k, v) in cacheByBundleID where k == v.bundleID {
                            uniqueByBundleID[v.bundleID.lowercased()] = v
                        }
                        let sorted = Array(uniqueByBundleID.values).sorted { a, b in
                            let aIsSystem = a.bundleID.hasPrefix("com.apple.")
                            let bIsSystem = b.bundleID.hasPrefix("com.apple.")
                            if aIsSystem != bIsSystem { return !aIsSystem }
                            let cmp = a.appName.localizedCaseInsensitiveCompare(b.appName)
                            if cmp != .orderedSame { return cmp == .orderedAscending }
                            return a.bundleID.localizedCaseInsensitiveCompare(b.bundleID) == .orderedAscending
                        }
                        _cachedAppsSnapshot = sorted
                        hasCompletedFullScan = true
                        for info in sorted where !info.udid.isEmpty {
                            let meta = AppContainerMetadata(
                                uuid: info.udid,
                                containerPath: info.dataPath,
                                bundleID: info.bundleID,
                                appName: info.appName,
                                icon: info.appIcon,
                                isUserApp: !info.bundleID.hasPrefix("com.apple."),
                                modificationDate: nil
                            )
                            ContainerMetadataCache.shared.store(app: meta)
                            ContainerStore.setCachedMapping(uuid: info.udid, bundleID: info.bundleID)
                        }
                        return sorted
                    }
                    guard let restored else { continue }
                    if withCacheLock({ scanGeneration == snapshotGen }) {
                        ContainerMetadataCache.shared.rebuildApplicationDirectoryListCache()
                    }
                    log("browser: restored \(restored.count) apps from persistent scan snapshot")
                    await MainActor.run {
                        guard self.withCacheLock({ self.scanGeneration == snapshotGen }) else { return }
                        self.apps = restored
                        self.scanCompleted = self.scanTotal
                        self.isScanning = false
                        self.isLoading = false
                        self.statusMessage = AppLanguage.current.text("scanner.found_apps", restored.count)
                        NotificationCenter.default.post(name: .totoroxContainersDidUpdate, object: nil)
                    }
                    validateSnapshotAndRescanIfNeeded(snapshot)
                    return restored
                }
            case .startLiveScan:
                break
            }

            let launchResult: (task: Task<[AppContainerInfo], Never>, waited: Bool) = withCacheLock {
                if let inFlight = activeScanTask {
                    if shouldForce {
                        pendingForceRefresh = true
                    }
                    return (inFlight, true)
                }
                let performForced = shouldForce || pendingForceRefresh
                pendingForceRefresh = false
                shouldForce = false
                scanGeneration &+= 1
                let myGeneration = scanGeneration
                if performForced {
                    cacheByBundleID.removeAll()
                    cacheByUDID.removeAll()
                    _cachedAppsSnapshot.removeAll()
                    hasCompletedFastPass = false
                    hasCompletedFullScan = false
                    // Retry the containers a previous pass could not name, so a
                    // transient token failure does not hide an app for the session.
                    ContainerMetadataCache.shared.clear()
                    ContainerStore.clearUUIDMap()
                    // Xóa cache csstore trong RAM để refresh thủ công luôn đọc lại app mới cài.
                    ContainerMetadataCache.shared.cachedLaunchServicesIDs = nil
                    ContainerMetadataCache.shared.rawLaunchServicesIDs = nil
                    ContainerMetadataCache.shared.cachedLSStore = nil
                    // Bỏ checkpoint + slot scan của lần trước (port WQFiles enumerate_invalidate).
                    ContainerScanCoordinator.invalidate()
                    SandboxGrantRouter.resetSessionState()
                    AppScanCache.invalidate()
                }

                let task = Task.detached(priority: .userInitiated) { [weak self] () -> [AppContainerInfo] in
                    guard let self = self else { return [] }

                    await MainActor.run {
                        self.isLoading = true
                        self.isScanning = true
                        self.scanCompleted = 0
                        self.scanTotal = 0
                        self.statusMessage = AppLanguage.current.text("scanner.scanning")
                    }

                    await self.waitForPrivilegesIfNeeded()

            // STAGE 1: Fast Pass (<100ms) — MCM + LaunchServices + Direct POSIX.
            // Không publish snapshot ở đây: chỉ hiện danh sách app khi quét full xong.
            self.performFastPassSync()

            // STAGE 2: Progressive MHA-C2 Discovery via LaunchServices Store (.csstore)
            #if !targetEnvironment(simulator)
            let lsStoreCandidates = ContainerStore.launchServicesStoreIdentifiers()
            // Cập nhật ngay tên app từ `.csstore` cho các app đã đăng ký sớm ở Stage 1
            // (lúc Stage 1 chạy thì `cachedLSStore` chưa được nạp nên dễ bị tên = bundle ID).
            self.enrichCachedAppsWithDisplayNames(allowBundleRootScan: false)
            let prioritizedCandidates = MHAIdentifierCatalog.identifiers(
                dynamic: [],
                installed: [],
                research: ContainerStore.researchAppIdentifiers,
                custom: [],
                launchServices: lsStoreCandidates
            )

            var newlyResolvedInStage2 = 0
            var directPathCount = 0
            await MainActor.run { self.scanTotal = prioritizedCandidates.count }
            for (candidateIndex, candidateID) in prioritizedCandidates.enumerated() {
                if candidateIndex.isMultiple(of: 25) || candidateIndex == prioritizedCandidates.count - 1 {
                    self.publishScanProgress(completed: candidateIndex + 1,
                                             total: prioritizedCandidates.count)
                }
                guard ContainerStore.isValidAppBundleID(candidateID) else { continue }
                if self.getCachedInfo(forBundleID: candidateID) != nil { continue }

                // WQFiles csstore map: UUID/identifier → path trực tiếp. Chỉ gọi
                // MCM activate cho candidate mà csstore không trả đường dẫn, hoặc
                // khi csstore ghi nhận nhiều UUID lịch sử (app từng gỡ rồi cài lại).
                var resolvedPath: String?
                var cameFromCsstore = false
                var didActivateViaMCM = false
                let csstorePaths = ContainerStore.launchServicesContainerPaths(for: candidateID)
                if csstorePaths.count > 1 {
                    var actError: NSString? = nil
                    if let activated = MCMActivateContainerPath(2, candidateID, false, &actError),
                       ContainerStore.isApplicationContainerPath(activated) {
                        resolvedPath = activated
                        didActivateViaMCM = true
                    }
                }
                if resolvedPath == nil,
                   let direct = ContainerStore.launchServicesExistingContainerPath(for: candidateID),
                   ContainerStore.isApplicationContainerPath(direct) {
                    resolvedPath = direct
                    cameFromCsstore = true
                }
                if resolvedPath == nil {
                    var actError: NSString? = nil
                    if let activated = MCMActivateContainerPath(2, candidateID, false, &actError),
                       ContainerStore.isApplicationContainerPath(activated) {
                        resolvedPath = activated
                        didActivateViaMCM = true
                    }
                    // Chỉ bỏ entry csstore khi MỌI path của bundle này đã biến mất
                    // và MCM activate cũng không cứu được — tránh mất app vì trúng
                    // một UUID cũ trong số nhiều path lịch sử.
                    if resolvedPath == nil && !csstorePaths.isEmpty {
                        log("browser: stale csstore container skipped bundleID=\(candidateID) " +
                            "paths=\(csstorePaths.count)")
                        ContainerMetadataCache.shared.removeLaunchServicesPath(forBundleID: candidateID)
                    }
                }

                if let path = resolvedPath {
                    if didActivateViaMCM {
                        ContainerMetadataCache.shared.markBundleActivated(candidateID)
                    }
                    let meta = ContainerStore.readDirectMetadataIfAvailable(containerPath: path)
                    let actualBundleID = (meta != nil && ContainerStore.isValidAppBundleID(meta!.bundleID))
                        ? meta!.bundleID
                        : candidateID
                    if self.registerResolvedApp(
                        bundleID: actualBundleID,
                        containerPath: path,
                        preferredName: meta?.displayName ?? ContainerStore.launchServicesDisplayName(for: actualBundleID)
                    ) != nil {
                        newlyResolvedInStage2 += 1
                        if cameFromCsstore { directPathCount += 1 }
                        // Không publish snapshot tạm — chỉ cập nhật tiến độ.
                    }
                }
            }

            log("browser: stage2 resolved=\(newlyResolvedInStage2) direct_csstore=\(directPathCount) " +
                "candidates=\(prioritizedCandidates.count)")

            // STAGE 3: Filesystem Container Discovery (when raw UUID paths are
            // reachable: iOS < 26, active kernel access, a directly readable root,
            // or worse_query with a valid App Group on iOS 26+ sideloads)
            let canOpenRootDirectly: Bool = {
                if let d = opendir(ContainerStore.appDataRoot) {
                    closedir(d)
                    return true
                }
                return false
            }()
            let canReadRawUUIDContainers = ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 26
                || KernelExploit.hasSandboxAccess()
                || canOpenRootDirectly
                || Hotd0g.isActiveRoute
                || Hotd0g.isFallbackSupported
                // worse_query grants traversal of the app-data root when an App Group
                // is available, keeping raw UUID containers reachable on iOS 26+.
                || (WorseQuery.grantGroup != nil)
            let containerManagerDirs = self.withCacheLock { self.mcmContainerPaths }
            // Guaranteed resolution for required apps: try direct MCM lookup
            // before the traversal pass, so an app like com.garena.game.kgvn is
            // named even if its container's metadata plist is denied.
            for bid in ContainerStore.requiredAppIdentifiers where self.getCachedInfo(forBundleID: bid) == nil {
                var resolved = false
                var actErr: NSString?
                if let path = MCMActivateContainerPath(2, bid, false, &actErr)
                    ?? MCMContainerPathForIdentifier(2, bid, false, &actErr),
                   ContainerStore.isApplicationContainerPath(path) {
                    ContainerMetadataCache.shared.markBundleActivated(bid)
                    if let meta = ContainerStore.readContainerMetadata(containerPath: path),
                       ContainerStore.isValidAppBundleID(meta.bundleID) {
                        _ = self.registerResolvedApp(
                            bundleID: meta.bundleID,
                            containerPath: path,
                            preferredName: meta.displayName
                        )
                    } else {
                        _ = self.registerResolvedApp(
                            bundleID: bid,
                            containerPath: path
                        )
                    }
                    resolved = true
                }
                // Fallback: MCM direct lookup can return nil on iOS 26+ even
                // when the container is among the enumerated UUIDs. Search those
                // by metadata/content so the required app still shows up labeled.
                if !resolved {
                    for dir in containerManagerDirs {
                        guard let meta = ContainerStore.readContainerMetadata(containerPath: dir),
                              meta.bundleID == bid else { continue }
                        _ = self.registerResolvedApp(
                            bundleID: meta.bundleID,
                            containerPath: dir,
                            preferredName: meta.displayName
                        )
                        resolved = true
                        break
                    }
                }
            }

            if canReadRawUUIDContainers || !containerManagerDirs.isEmpty {
                // Prefer the container manager's list: it costs no grant and skips
                // the 2,000,000-inode `fsgetpath` walk that made this scan look
                // frozen. It is only preferred while it actually holds the
                // device's containers though — iOS 27.0.1 answered the query with
                // a single container for a device full of apps, and trusting that
                // left the browser empty, so a short list falls back to the
                // traversal listing instead of showing nothing.
                var dirs = containerManagerDirs
                if dirs.count < 5 {
                    let traversal = ContainerStore.enumerateDirectoriesWithTraversalGrant(
                        path: ContainerStore.appDataRoot
                    )
                    let known = Set(dirs)
                    dirs.append(contentsOf: traversal.filter { !known.contains($0) })
                    log("browser: MCM list short (\(containerManagerDirs.count)); " +
                        "traversal found \(dirs.count) containers")
                }
                let lsSet = Set(lsStoreCandidates)
                let stage3Started = Date()
                let stage2Total = prioritizedCandidates.count
                let stage3Total = dirs.count
                await MainActor.run { self.scanTotal = stage2Total + stage3Total }
                var stage3Inspected = 0
                for dirPath in dirs {
                    let udid = (dirPath as NSString).lastPathComponent
                    guard UUID(uuidString: udid) != nil else { continue }

                    // Each container costs one Tier-4 grant (symlink swap + daemon
                    // round-trip). Update progress only — the app list is published
                    // once, after the whole scan finishes.
                    stage3Inspected += 1
                    if stage3Inspected.isMultiple(of: 25) || stage3Inspected == dirs.count {
                        let elapsed = String(format: "%.1f", Date().timeIntervalSince(stage3Started))
                        log("browser: inventory progress \(stage3Inspected)/\(dirs.count) elapsed=\(elapsed)s")
                        self.publishScanProgress(completed: stage2Total + stage3Inspected,
                                                 total: stage2Total + dirs.count)
                    }
                    if self.getCachedInfo(forUDID: udid) != nil { continue }
                    if ContainerMetadataCache.shared.isUnresolved(uuid: udid) { continue }

                    if let meta = ContainerStore.readContainerMetadata(containerPath: dirPath),
                       ContainerStore.isValidAppBundleID(meta.bundleID, uuid: udid) {
                        _ = self.registerResolvedApp(
                            bundleID: meta.bundleID,
                            containerPath: dirPath,
                            preferredName: meta.displayName
                        )
                        continue
                    }

                    let fallback = InstalledApp(
                        bundleID: udid,
                        name: udid,
                        containerPath: dirPath,
                        version: "",
                        icon: nil
                    )
                    if !lsSet.isEmpty,
                       let inferred = ContainerStore.inferredApp(
                        for: fallback,
                        knownAppsByBundleID: [:],
                        launchServicesIdentifiers: lsSet
                    ),
                       ContainerStore.isValidAppBundleID(inferred.bundleID, uuid: udid) {
                        _ = self.registerResolvedApp(
                            bundleID: inferred.bundleID,
                            containerPath: dirPath,
                            preferredName: inferred.name,
                            preferredIcon: inferred.icon
                        )
                    } else {
                        // Still list the container when its metadata cannot be
                        // read. Dropping it is what made a pass that found 276
                        // containers show only 274 entries, and on a build whose
                        // tier hands out no token it emptied the browser even
                        // though the UUIDs had been enumerated.
                        ContainerMetadataCache.shared.markUnresolved(uuid: udid)
                        ContainerMetadataCache.shared.storeUnresolvedContainer(
                            uuid: udid,
                            containerPath: dirPath
                        )
                    }
                }
            }
            #endif

            log("browser: unresolved containers: " +
                ContainerMetadataCache.shared.unresolvedContainerUUIDList().sorted().joined(separator: ","))
            for bid in ContainerStore.requiredAppIdentifiers {
                if self.getCachedInfo(forBundleID: bid) == nil {
                    log("browser: REQUIRED \(bid) NOT resolved")
                } else {
                    log("browser: required \(bid) resolved")
                }
            }
            // Lần bổ sung tên cuối cùng (bao gồm đọc Info.plist từ .app bundle nếu vẫn còn app
            // bị fallback về bundle ID — đặc biệt hữu ích trên iOS 16–18 và các bản iOS mới).
            self.enrichCachedAppsWithDisplayNames(allowBundleRootScan: true)
            let finalSorted = self.buildSortedSnapshotFromCache()
            log("browser: inventory scan done apps=\(finalSorted.count) " +
                "unresolved=\(ContainerMetadataCache.shared.unresolvedContainerCount) " +
                "tier=\(SandboxGrantRouter.lastBackend ?? "none")")
                let publishState = self.withCacheLock { () -> (isCurrent: Bool, shouldPersist: Bool, mcmUUIDs: [String]) in
                    let isCurrent = (self.scanGeneration == myGeneration)
                    if isCurrent {
                        self.hasCompletedFullScan = true
                    }
                    let shouldPersist = isCurrent && !self.pendingForceRefresh
                    let mcmUUIDs = self.mcmContainerPaths.compactMap { path -> String? in
                        let uuid = (path as NSString).lastPathComponent.uppercased()
                        return UUID(uuidString: uuid) != nil ? uuid : nil
                    }
                    return (isCurrent, shouldPersist, mcmUUIDs)
                }
                if publishState.shouldPersist {
                    let lsSnapshotIDs = ContainerMetadataCache.shared.rawLaunchServicesIDs
                        ?? ContainerMetadataCache.shared.cachedLaunchServicesIDs
                        ?? []
                    AppScanCache.store(finalSorted,
                                       bundleIDs: lsSnapshotIDs,
                                       containerUUIDs: publishState.mcmUUIDs)
                }

                if publishState.isCurrent {
                    await MainActor.run {
                        guard self.withCacheLock({ self.scanGeneration == myGeneration }) else { return }
                        self.apps = finalSorted
                        self.scanCompleted = self.scanTotal
                        self.isScanning = false
                        self.isLoading = false
                        self.statusMessage = AppLanguage.current.text("scanner.found_apps", finalSorted.count)
                        NotificationCenter.default.post(name: .totoroxContainersDidUpdate, object: nil)
                    }
                }
                self.withCacheLock {
                    if self.scanGeneration == myGeneration {
                        self.activeScanTask = nil
                    }
                }
                return finalSorted
            }

            activeScanTask = task
            return (task, false)
            }
            let result = await launchResult.task.value
            if launchResult.waited && shouldForce {
                continue
            }
            return result
        }
    }

    /// Resolves a container by Bundle ID strictly on a background thread (never blocking Main Thread).
    func resolveContainer(bundleID: String) async -> AppContainerInfo? {
        let clean = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ContainerStore.isValidAppBundleID(clean) else { return nil }

        if let cached = getCachedInfo(forBundleID: clean) {
            return cached
        }

        let directResolved = await Task.detached(priority: .userInitiated) { [weak self] () -> AppContainerInfo? in
            var lookupError: NSString?
            let resolvedPath = MCMActivateContainerPath(2, clean, false, &lookupError)
                ?? MCMContainerPathForIdentifier(2, clean, false, &lookupError)
                ?? ContainerStore.resolveAppContainerPath(bundleID: clean)

            guard let mcmPath = resolvedPath, !mcmPath.isEmpty else {
                return nil
            }

            ContainerMetadataCache.shared.markBundleActivated(clean)
            _ = ContainerStore.ensureContainerAccess(for: mcmPath)
            let meta = ContainerStore.readContainerMetadata(containerPath: mcmPath)
            let actualBundleID = (meta != nil && ContainerStore.isValidAppBundleID(meta!.bundleID))
                ? meta!.bundleID
                : clean
            return self?.registerResolvedApp(
                bundleID: actualBundleID,
                containerPath: mcmPath,
                preferredName: meta?.displayName
            )
        }.value

        if let directResolved {
            return directResolved
        }

        let list = await scanAllContainers(forceRefresh: false)
        return list.first { $0.bundleID.caseInsensitiveCompare(clean) == .orderedSame }
    }

    /// Scans available subdirectories inside a container on a background thread for destination selection.
    func scanContainerSubdirectories(for app: AppContainerInfo) async -> [String] {
        await Task.detached(priority: .userInitiated) {
            let root = ContainerStore.ensureContainerAccess(for: app.dataPath)
            let defaults = ["Documents", "Library", "Library/Caches", "Library/Preferences", "tmp"]
            var discovered = OrderedSubdirectorySet(defaults)

            let topEntries = ContainerStore.enumerateDirectoryNames(path: root)
            for entry in topEntries {
                let full = (root as NSString).appendingPathComponent(entry)
                var st = stat()
                if lstat(full, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR {
                    discovered.append(entry)
                    let subEntries = ContainerStore.enumerateDirectoryNames(path: full)
                    for sub in subEntries.prefix(24) {
                        let subFull = (full as NSString).appendingPathComponent(sub)
                        var subSt = stat()
                        if lstat(subFull, &subSt) == 0, (subSt.st_mode & S_IFMT) == S_IFDIR {
                            discovered.append("\(entry)/\(sub)")
                        }
                    }
                }
            }
            return discovered.values
        }.value
    }
}

private struct OrderedSubdirectorySet {
    private var set = Set<String>()
    private(set) var values: [String] = []

    init(_ initial: [String]) {
        for item in initial {
            append(item)
        }
    }

    mutating func append(_ item: String) {
        let clean = item.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !clean.isEmpty, set.insert(clean).inserted else { return }
        values.append(clean)
    }
}

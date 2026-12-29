import SwiftUI
import UIKit

// MARK: - Filter & Sort Models

enum ModCategoryFilter: String, CaseIterable, Identifiable {
    case all
    case skin
    case button
    case bundle
    case cached

    var id: String { rawValue }

    var iconName: String {
        switch self {
        case .all: return "square.grid.2x2.fill"
        case .skin: return "person.crop.square.fill"
        case .button: return "gamecontroller.fill"
        case .bundle: return "square.stack.3d.up.fill"
        case .cached: return "checkmark.seal.fill"
        }
    }

    func title(for language: AppLanguage) -> String {
        switch self {
        case .all: return language.text("modstore.filter.all")
        case .skin: return language.text("modstore.filter.skin")
        case .button: return language.text("modstore.filter.button")
        case .bundle: return language.text("modstore.filter.bundle")
        case .cached: return language.text("modstore.filter.cached")
        }
    }
}

enum ModSortOption: String, CaseIterable, Identifiable {
    case newest
    case popular
    case nameAsc
    case sizeAsc

    var id: String { rawValue }

    func title(for language: AppLanguage) -> String {
        switch self {
        case .newest: return language.text("modstore.sort.newest")
        case .popular: return language.text("modstore.sort.popular")
        case .nameAsc: return language.text("modstore.sort.name_asc")
        case .sizeAsc: return language.text("modstore.sort.size_asc")
        }
    }
}

private enum AOVHeroFilter: String, CaseIterable, Identifiable {
    case all
    case withMods

    var id: String { rawValue }
}

private struct ModShareItem: Identifiable {
    let id = UUID()
    let urls: [URL]
}

private struct CustomSkinCartItem: Identifiable, Equatable, Codable {
    let skin: APIService.CustomSkinCatalogItem
    let overrideMode: String
    let targetSkinIDs: [Int]
    let targetSummary: String
    let priceVnd: Int

    var id: String {
        let sorted = targetSkinIDs.sorted().map(String.init).joined(separator: ",")
        return "\(skin.heroID)_\(skin.skinID)_\(overrideMode)_\(sorted)"
    }
}

private struct PersistedModStoreCart: Codable {
    var cartIDs: [Int]
    var customCartItems: [CustomSkinCartItem]
    var updatedAt: TimeInterval
}

private enum ModStoreCartStorage {
    private static let keyPrefix = "totorox.modstore.cart.v1."

    static func storageKey(account: String, section: String) -> String {
        let cleanAcc = account
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "_")
        let cleanSec = section
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return "\(keyPrefix)\(cleanAcc.isEmpty ? "guest" : cleanAcc).\(cleanSec.isEmpty ? "default" : cleanSec)"
    }

    static func load(forKey key: String) -> PersistedModStoreCart {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode(PersistedModStoreCart.self, from: data) else {
            return PersistedModStoreCart(cartIDs: [], customCartItems: [], updatedAt: 0)
        }
        var seenModIDs: Set<Int> = []
        let dedupModIDs = decoded.cartIDs.filter { seenModIDs.insert($0).inserted }
        var seenCustomIDs: Set<String> = []
        let dedupCustom = decoded.customCartItems.filter { seenCustomIDs.insert($0.id).inserted }
        return PersistedModStoreCart(
            cartIDs: dedupModIDs,
            customCartItems: dedupCustom,
            updatedAt: decoded.updatedAt
        )
    }

    static func save(cartIDs: [Int], customCartItems: [CustomSkinCartItem], forKey key: String) {
        if cartIDs.isEmpty && customCartItems.isEmpty {
            UserDefaults.standard.removeObject(forKey: key)
            return
        }
        var seenModIDs: Set<Int> = []
        let dedupModIDs = cartIDs.filter { seenModIDs.insert($0).inserted }
        var seenCustomIDs: Set<String> = []
        let dedupCustom = customCartItems.filter { seenCustomIDs.insert($0.id).inserted }
        let payload = PersistedModStoreCart(
            cartIDs: dedupModIDs,
            customCartItems: dedupCustom,
            updatedAt: Date().timeIntervalSince1970
        )
        if let data = try? JSONEncoder().encode(payload) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

private enum ModStoreDownloadEntry: Identifiable, Hashable {
    case catalog(ModCatalogItem)
    case custom(APIService.CustomSkinPurchaseItem)

    var id: String {
        switch self {
        case .catalog(let item): return "mod:\(item.id)"
        case .custom(let item): return "custom:\(item.id)"
        }
    }

    static func == (lhs: ModStoreDownloadEntry, rhs: ModStoreDownloadEntry) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    var displayName: String {
        switch self {
        case .catalog(let item): return item.name
        case .custom(let item): return item.displayTitle
        }
    }

    var fileSize: Int64 {
        switch self {
        case .catalog(let item): return item.fileSize
        case .custom(let item): return item.fileSize
        }
    }

    var isTotoPackage: Bool {
        switch self {
        case .catalog(let item): return item.isTotoPackage
        case .custom(let item): return item.isTotoPackage
        }
    }

    var isProtectedNoExport: Bool {
        switch self {
        case .catalog(let item): return item.isProtectedNoExport
        case .custom: return false
        }
    }

    var isPermanentPurchase: Bool {
        switch self {
        case .catalog(let item): return item.isPermanentPurchase
        case .custom: return false
        }
    }

    var purchasedAt: Int {
        switch self {
        case .catalog(let item): return item.purchasedAt ?? 0
        case .custom(let item): return item.purchasedAt
        }
    }

    var numericID: Int {
        switch self {
        case .catalog(let item): return item.id
        case .custom(let item): return item.id
        }
    }
}

private struct DownloadedCatalogMod: Identifiable {
    let id = UUID()
    let url: URL?
    let name: String
    let isSuccess: Bool
    let errorMessage: String?
    let retryEntries: [ModStoreDownloadEntry]
    let retryDestination: ModDestinationAction
    let isProtectedNoExport: Bool
}

private struct PendingModPurchase: Identifiable {
    let id = UUID()
    let items: [ModCatalogItem]
    var customItems: [CustomSkinCartItem] = []
    let autoDownloadAfterPurchase: Bool

    var totalCount: Int {
        items.count + customItems.count
    }

    var totalPriceVnd: Int {
        items.reduce(0) { $0 + $1.resolvedPriceVnd } + customItems.reduce(0) { $0 + $1.priceVnd }
    }
}

private struct ModStoreNoticePrompt: Identifiable {
    let id = UUID()
    let icon: String
    let tone: TotoroxDialogTone
    let title: String
    let message: String
}

private enum ModDestinationAction {
    case download
    case overwrite
    case merge
    case share
}

// MARK: - ModStoreView (Kho Mod Skin Trực Tuyến)

/// Thread-safe exponential moving average transfer speed estimator for live download UI.
private final class DownloadSpeedEstimator: @unchecked Sendable {
    private let lock = NSLock()
    private var lastSampleTimeNs: UInt64 = 0
    private var lastSampleBytes: Int64 = 0
    private var smoothedBytesPerSec: Double = 0

    func reset() {
        lock.lock()
        lastSampleTimeNs = DispatchTime.now().uptimeNanoseconds
        lastSampleBytes = 0
        smoothedBytesPerSec = 0
        lock.unlock()
    }

    func sample(totalBytes: Int64) -> Double {
        let now = DispatchTime.now().uptimeNanoseconds
        lock.lock()
        defer { lock.unlock() }
        if lastSampleTimeNs == 0 {
            lastSampleTimeNs = now
            lastSampleBytes = max(0, totalBytes)
            return 0
        }
        let dtNs = now > lastSampleTimeNs ? (now - lastSampleTimeNs) : 0
        guard dtNs >= 200_000_000 else {
            return smoothedBytesPerSec
        }
        let deltaBytes = max(Int64(0), totalBytes - lastSampleBytes)
        let instantRate = Double(deltaBytes) / (Double(dtNs) / 1_000_000_000.0)
        if smoothedBytesPerSec <= 0 {
            smoothedBytesPerSec = instantRate
        } else {
            smoothedBytesPerSec = smoothedBytesPerSec * 0.65 + instantRate * 0.35
        }
        lastSampleTimeNs = now
        lastSampleBytes = max(lastSampleBytes, totalBytes)
        return smoothedBytesPerSec
    }
}

struct ModStoreView: View {
    var isEmbedded: Bool = false
    var config: ModStoreSectionConfig = .aovModSkin
    @Environment(\.appLanguage) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var license = LicenseManager.shared
    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var mergeStore = MergeWorkspaceStore.shared

    private var isDarkMode: Bool { themeManager.mode == .dark }

    private var accentColor: Color {
        config.palette.accent(isDark: isDarkMode)
    }

    private var cardTextPrimary: Color {
        config.palette.cardTextPrimary(isDark: isDarkMode)
    }

    private var cardTextSecondary: Color {
        config.palette.cardTextSecondary(isDark: isDarkMode)
    }

    private var cardInnerSurface: Color {
        config.palette.cardInnerSurface(isDark: isDarkMode)
    }

    private var isAOVCatalog: Bool { config.isAOVSkinCatalog }

    @State private var mods: [ModCatalogItem] = []
    @State private var aovHeroes: [AOVHeroCatalogItem] = []
    @State private var selectedHero: AOVHeroCatalogItem? = nil
    @State private var cachedIDs: Set<Int> = []
    @State private var searchText: String = ""
    @State private var isSearchFieldFocused: Bool = false
    @State private var categoryFilter: ModCategoryFilter = .all
    @State private var aovHeroFilter: AOVHeroFilter = .all
    @State private var sortOption: ModSortOption = .newest
    @State private var selectedIDs: Set<Int> = []

    // Cart & 3-Day Purchased Storage (AOV Mod Skin)
    @State private var cartIDs: [Int] = []
    @State private var customCartItems: [CustomSkinCartItem] = []
    @State private var loadedCartStorageKey: String = ""
    @State private var cartBuildProgressText: String? = nil
    @State private var purchasedMods: [ModCatalogItem] = []
    @State private var showCartSheet: Bool = false
    @State private var cartSheetInitialTab: Int = 0
    @State private var pendingPurchase: PendingModPurchase? = nil
    @State private var noticePrompt: ModStoreNoticePrompt? = nil
    @State private var isPurchasing: Bool = false

    // Custom On-Demand Skin Overrides (Resources.zip) & 3-Day Custom History
    @State private var customSkins: [APIService.CustomSkinCatalogItem] = []
    @State private var heroTargetSkins: [Int: [APIService.HeroTargetSkinOption]] = [:]
    @State private var customPricing = APIService.CustomSkinPricing(
        modAllPriceVnd: 500,
        customPickBasePriceVnd: 300,
        customPickStepPriceVnd: 100
    )
    @State private var customPurchases: [APIService.CustomSkinPurchaseItem] = []
    @State private var customResourceVersion: String = ""
    @State private var activeCustomOverrideSkin: APIService.CustomSkinCatalogItem? = nil

    @State private var isLoading: Bool = false
    @State private var isSilentRefreshing: Bool = false
    @State private var errorMessage: String? = nil
    @State private var alertMessage: String? = nil
    @State private var activeShareItem: ModShareItem? = nil
    @State private var selectedDetailMod: ModCatalogItem? = nil
    @State private var downloadedMod: DownloadedCatalogMod? = nil
    @State private var pendingDownloadedFileURL: URL? = nil
    @State private var pendingDownloadedIsProtected: Bool = false
    @State private var overwriteDownloadedFile = false

    // Download Progress State
    @State private var isDownloading: Bool = false
    @State private var downloadTitle: String = ""
    @State private var downloadByteSummary: String = ""
    @State private var downloadSpeedText: String = ""
    @State private var downloadFraction: Double? = nil
    @State private var activeDownloadTask: Task<Void, Never>? = nil
    @State private var cachedMergedHeroes: [AOVHeroCatalogItem] = []
    @State private var cachedHeroIconLookup: [Int: URL] = [:]

    private func rebuildHeroCatalogCache() {
        var counts: [Int: Int] = [:]
        var customHeroIcons: [Int: String] = [:]
        for item in customSkins {
            counts[item.heroID, default: 0] += 1
            if customHeroIcons[item.heroID] == nil, let hIcon = item.heroIconURL, !hIcon.isEmpty {
                customHeroIcons[item.heroID] = hIcon
            }
        }

        var seenHeroIDs = Set<Int>()
        var orderedHeroes: [AOVHeroCatalogItem] = []
        orderedHeroes.reserveCapacity(aovHeroes.count + counts.count)

        for hero in aovHeroes {
            let combinedCount = hero.modCount + (counts[hero.heroID] ?? 0)
            let updated = AOVHeroCatalogItem(
                heroID: hero.heroID,
                name: hero.name,
                iconURL: hero.iconURL ?? customHeroIcons[hero.heroID],
                modCount: combinedCount
            )
            seenHeroIDs.insert(hero.heroID)
            orderedHeroes.append(updated)
        }
        for cSkin in customSkins where !seenHeroIDs.contains(cSkin.heroID) {
            let fallbackName = cSkin.heroName.trimmingCharacters(in: .whitespacesAndNewlines)
            let synth = AOVHeroCatalogItem(
                heroID: cSkin.heroID,
                name: fallbackName.isEmpty ? "Hero \(cSkin.heroID)" : fallbackName,
                iconURL: cSkin.heroIconURL ?? customHeroIcons[cSkin.heroID],
                modCount: counts[cSkin.heroID] ?? 1
            )
            seenHeroIDs.insert(cSkin.heroID)
            orderedHeroes.append(synth)
        }

        orderedHeroes.sort { lhs, rhs in
            if (lhs.modCount > 0) != (rhs.modCount > 0) {
                return lhs.modCount > 0
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        var iconLookup: [Int: URL] = [:]
        iconLookup.reserveCapacity(orderedHeroes.count)
        for hero in orderedHeroes {
            if let url = hero.resolvedIconURL {
                iconLookup[hero.heroID] = url
            }
        }

        cachedMergedHeroes = orderedHeroes
        cachedHeroIconLookup = iconLookup
    }

    private var filteredHeroes: [AOVHeroCatalogItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if aovHeroFilter == .all && query.isEmpty {
            return cachedMergedHeroes
        }
        return cachedMergedHeroes.filter { hero in
            if aovHeroFilter == .withMods, hero.modCount == 0 {
                return false
            }
            guard !query.isEmpty else { return true }
            return hero.name.lowercased().contains(query) || String(hero.heroID).contains(query)
        }
    }

    private var filteredCustomSkins: [APIService.CustomSkinCatalogItem] {
        guard isAOVCatalog else { return [] }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return customSkins.filter { item in
            if let selectedHero {
                guard item.heroID == selectedHero.heroID else { return false }
            }
            guard !query.isEmpty else { return true }
            return item.skinName.lowercased().contains(query)
                || item.heroName.lowercased().contains(query)
                || "\(item.skinID)".contains(query)
                || "#\(item.skinID)".contains(query)
                || "\(item.heroID)" == query
                || "#\(item.heroID)" == query
        }
        .sorted { lhs, rhs in
            if lhs.skinID != rhs.skinID { return lhs.skinID < rhs.skinID }
            return lhs.skinName.localizedCaseInsensitiveCompare(rhs.skinName) == .orderedAscending
        }
    }

    private var filteredMods: [ModCatalogItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let matched = mods.filter { item in
            if isAOVCatalog, let selectedHero {
                guard item.heroID == selectedHero.heroID else { return false }
            }
            switch categoryFilter {
            case .all:
                break
            case .skin:
                guard item.normalizedCategory == "skin" else { return false }
            case .button:
                guard item.normalizedCategory == "button" else { return false }
            case .bundle:
                guard item.normalizedCategory == "bundle" else { return false }
            case .cached:
                guard cachedIDs.contains(item.id) else { return false }
            }

            guard !query.isEmpty else { return true }
            if item.name.lowercased().contains(query) { return true }
            if item.heroName.lowercased().contains(query) { return true }
            if item.skinName.lowercased().contains(query) { return true }
            if item.fileName.lowercased().contains(query) { return true }
            if item.resourceVersion.lowercased().contains(query) { return true }
            if let hid = item.heroID, ("\(hid)" == query || "#\(hid)" == query) {
                return true
            }
            return false
        }

        switch sortOption {
        case .newest:
            return matched.sorted { lhs, rhs in
                if lhs.createdAt != rhs.createdAt { return lhs.createdAt > rhs.createdAt }
                return lhs.id > rhs.id
            }
        case .popular:
            return matched.sorted { lhs, rhs in
                if lhs.downloadCount != rhs.downloadCount { return lhs.downloadCount > rhs.downloadCount }
                return lhs.createdAt > rhs.createdAt
            }
        case .nameAsc:
            return matched.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        case .sizeAsc:
            return matched.sorted { lhs, rhs in
                if lhs.fileSize != rhs.fileSize { return lhs.fileSize < rhs.fileSize }
                return lhs.id > rhs.id
            }
        }
    }

    private var selectedModsList: [ModCatalogItem] {
        mods.filter { selectedIDs.contains($0.id) }
    }

    private var currentCartStorageKey: String {
        let acct = license.username.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = license.deviceIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        return ModStoreCartStorage.storageKey(
            account: acct.isEmpty ? fallback : acct,
            section: config.featureKey
        )
    }

    private func restorePersistedCartIfNeeded() {
        let key = currentCartStorageKey
        guard loadedCartStorageKey != key else { return }
        let saved = ModStoreCartStorage.load(forKey: key)
        cartIDs = saved.cartIDs
        customCartItems = saved.customCartItems
        loadedCartStorageKey = key
    }

    private func persistCurrentCart() {
        let key = currentCartStorageKey
        guard loadedCartStorageKey == key else { return }
        ModStoreCartStorage.save(cartIDs: cartIDs, customCartItems: customCartItems, forKey: key)
    }

    private func reconcileCustomCartWithCatalog() {
        guard !customCartItems.isEmpty else { return }
        let skinMap = Dictionary(uniqueKeysWithValues: customSkins.map { ($0.skinID, $0) })
        if !skinMap.isEmpty {
            var refreshed: [CustomSkinCartItem] = []
            for item in customCartItems {
                guard let latestSkin = skinMap[item.skin.skinID] else { continue }
                let updatedPrice: Int
                if item.overrideMode == "all" {
                    updatedPrice = latestSkin.modAllPriceVnd
                } else {
                    let cnt = max(1, item.targetSkinIDs.count)
                    updatedPrice = latestSkin.customPickBasePriceVnd + max(0, cnt - 1) * latestSkin.customPickStepPriceVnd
                }
                refreshed.append(
                    CustomSkinCartItem(
                        skin: latestSkin,
                        overrideMode: item.overrideMode,
                        targetSkinIDs: item.targetSkinIDs,
                        targetSummary: item.targetSummary,
                        priceVnd: updatedPrice
                    )
                )
            }
            if refreshed != customCartItems {
                customCartItems = refreshed
            }
        }
        if !customPurchases.isEmpty {
            let ownedExactIDs: Set<String> = Set(
                customPurchases.filter(\.isPurchasedActive).map { p in
                    let sorted = (p.overrideMode == "pick" ? p.targetSkinIDs.sorted() : [])
                        .map(String.init)
                        .joined(separator: ",")
                    return "\(p.heroID)_\(p.sourceSkinID)_\(p.overrideMode)_\(sorted)"
                }
            )
            let filtered = customCartItems.filter { !ownedExactIDs.contains($0.id) }
            if filtered != customCartItems {
                customCartItems = filtered
            }
        }
    }

    private var cartMods: [ModCatalogItem] {
        let map = Dictionary(uniqueKeysWithValues: mods.map { ($0.id, $0) })
        return cartIDs.compactMap { map[$0] }.filter { !$0.isPurchasedActive && $0.resolvedPriceVnd > 0 }
    }

    private var uncachedSelectedCount: Int {
        selectedModsList.filter { !cachedIDs.contains($0.id) }.count
    }

    private var showBottomDock: Bool {
        isDownloading || (!isAOVCatalog && !selectedIDs.isEmpty)
    }

    private var supportsCartOrPurchasesInSection: Bool {
        isAOVCatalog
            || !purchasedMods.isEmpty
            || !cartMods.isEmpty
            || mods.contains(where: { $0.resolvedPriceVnd > 0 || $0.isProtectedNoExport })
    }

    var body: some View {
        GeometryReader { proxy in
            catalogContent(width: proxy.size.width)
        }
        .background(isEmbedded ? Color.clear : TotoroxTheme.pageBackground)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if showBottomDock {
                bottomActionDock
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: showBottomDock)
        .onAppear {
            restorePersistedCartIfNeeded()
            if isAOVCatalog {
                selectedIDs.removeAll()
                categoryFilter = .all
                aovHeroFilter = .all
            }
            refreshCachedState()
            if mods.isEmpty && customSkins.isEmpty && !isLoading {
                loadMods()
            } else if !isLoading && !isSilentRefreshing {
                Task {
                    await fetchCatalogAsync(silent: true)
                }
            }
        }
        .onChange(of: cartIDs) { _ in persistCurrentCart() }
        .onChange(of: customCartItems) { _ in persistCurrentCart() }
        .onChange(of: license.username) { _ in restorePersistedCartIfNeeded() }
        .onReceive(NotificationCenter.default.publisher(for: ModStoreCache.didChangeNotification)) { _ in
            refreshCachedState()
        }
        .onReceive(NotificationCenter.default.publisher(for: LiveSyncManager.didSyncNotification)) { _ in
            guard !isDownloading, !isPurchasing, !isLoading else { return }
            Task {
                await fetchCatalogAsync(silent: true)
            }
        }
        .onChange(of: showCartSheet) { _ in syncModalEffectsPause() }
        .onChange(of: selectedDetailMod != nil) { _ in syncModalEffectsPause() }
        .onChange(of: activeCustomOverrideSkin != nil) { _ in syncModalEffectsPause() }
        .onChange(of: pendingPurchase != nil) { _ in syncModalEffectsPause() }
        .onChange(of: downloadedMod != nil) { _ in syncModalEffectsPause() }
        .onChange(of: activeShareItem != nil) { _ in syncModalEffectsPause() }
        .onDisappear {
            AppNavigationCoordinator.shared.isModStoreModalPresented = false
        }
        .sheet(item: $selectedDetailMod) { detailItem in
            let latestItem = mods.first(where: { $0.id == detailItem.id }) ?? detailItem
            ModDetailSheet(
                item: latestItem,
                palette: config.palette,
                isDark: isDarkMode,
                isInCart: cartIDs.contains(latestItem.id),
                isCached: cachedIDs.contains(latestItem.id),
                isBusy: isDownloading || isPurchasing,
                queuedMergeCount: mergeStore.queuedModCount,
                onToggleCart: {
                    toggleCartItem(latestItem)
                },
                onBuyNow: {
                    selectedDetailMod = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        handlePrimaryModAction(latestItem)
                    }
                },
                onOverwrite: {
                    selectedDetailMod = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        executeBatch(items: [latestItem], destination: .overwrite)
                    }
                },
                onMerge: {
                    selectedDetailMod = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        executeBatch(items: [latestItem], destination: .merge)
                    }
                },
                onShare: {
                    selectedDetailMod = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        executeBatch(items: [latestItem], destination: .share)
                    }
                },
                onDeleteCached: {
                    ModStoreCache.shared.removeCachedFile(for: latestItem.id)
                    refreshCachedState()
                }
            )
            .preferredColorScheme(themeManager.mode.colorScheme)
            .totoroxSheetChrome()
        }
        .sheet(item: $activeShareItem, onDismiss: cleanupActiveShareFile) { item in
            ActivityViewControllerWrapper(activityItems: item.urls)
                .preferredColorScheme(themeManager.mode.colorScheme)
        }
        .sheet(isPresented: $showCartSheet) {
            AOVModCartSheet(
                cartMods: cartMods,
                customCartItems: customCartItems,
                purchasedMods: purchasedMods,
                customPurchases: customPurchases,
                heroIconLookup: cachedHeroIconLookup,
                customSkinIconLookup: Dictionary(
                    customSkins.compactMap { skin in
                        skin.resolvedIconURL.map { (skin.skinID, $0) }
                    },
                    uniquingKeysWith: { first, _ in first }
                ),
                balanceVnd: license.balanceVnd,
                realBalanceVnd: license.realBalanceVnd,
                bonusBalanceVnd: license.bonusBalanceVnd,
                palette: config.palette,
                isDark: isDarkMode,
                isBusy: isPurchasing || isDownloading,
                cartBuildProgressText: cartBuildProgressText,
                initialTab: cartSheetInitialTab,
                queuedMergeCount: mergeStore.queuedModCount,
                pendingPurchase: $pendingPurchase,
                noticePrompt: $noticePrompt,
                errorMessage: $alertMessage,
                onRemoveFromCart: { id in
                    cartIDs.removeAll { $0 == id }
                },
                onRemoveCustomFromCart: { cid in
                    customCartItems.removeAll { $0.id == cid }
                },
                onClearCart: {
                    cartIDs.removeAll()
                    customCartItems.removeAll()
                },
                onCheckoutCart: {
                    initiateBatchPurchase(items: cartMods, customItems: customCartItems)
                },
                onConfirmPurchase: { req in
                    performPurchase(
                        items: req.items,
                        customItems: req.customItems,
                        autoDownload: req.autoDownloadAfterPurchase
                    )
                },
                onDownloadEntry: { entry in
                    showCartSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        executeBatch(entries: [entry], destination: .download)
                    }
                },
                onOverwriteEntry: { entry in
                    showCartSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        executeBatch(entries: [entry], destination: .overwrite)
                    }
                },
                onMergeEntries: { entries in
                    showCartSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        executeBatch(entries: entries, destination: .merge)
                    }
                },
                onShareEntries: { entries in
                    showCartSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        executeBatch(entries: entries, destination: .share)
                    }
                },
                onRefreshPurchased: {
                    Task { await refreshPurchasedOnly() }
                },
                onDeletePurchasedEntry: { entry in
                    Task {
                        let res: Result<String, APIServiceError>
                        switch entry {
                        case .custom(let cItem):
                            res = await APIService.shared.deleteCustomSkinPurchase(
                                purchaseID: cItem.id,
                                token: license.authToken,
                                hwid: license.deviceIdentifier
                            )
                        case .catalog(let mItem):
                            res = await APIService.shared.deletePurchasedMod(
                                modID: mItem.id,
                                token: license.authToken,
                                hwid: license.deviceIdentifier
                            )
                        }
                        await MainActor.run {
                            switch res {
                            case .success:
                                switch entry {
                                case .custom(let cItem):
                                    customPurchases.removeAll { $0.id == cItem.id }
                                case .catalog(let mItem):
                                    purchasedMods.removeAll { $0.id == mItem.id }
                                }
                            case .failure(let err):
                                alertMessage = err.localizedDescription
                            }
                        }
                        await refreshPurchasedOnly()
                    }
                }
            )
            .preferredColorScheme(themeManager.mode.colorScheme)
            .totoroxSheetChrome()
        }
        .sheet(item: $activeCustomOverrideSkin) { skin in
            CustomSkinOverrideSheet(
                skin: skin,
                targetSkins: heroTargetSkins[skin.heroID] ?? [],
                pricing: APIService.CustomSkinPricing(
                    modAllPriceVnd: skin.modAllPriceVnd,
                    customPickBasePriceVnd: skin.customPickBasePriceVnd,
                    customPickStepPriceVnd: skin.customPickStepPriceVnd
                ),
                balanceVnd: license.balanceVnd,
                realBalanceVnd: license.realBalanceVnd,
                bonusBalanceVnd: license.bonusBalanceVnd,
                existingPurchases: customPurchases,
                existingCartItemIDs: Set(customCartItems.map(\.id)),
                palette: config.palette,
                isDark: isDarkMode,
                token: license.authToken,
                hwid: license.deviceIdentifier,
                onAddToCart: { newCartItem in
                    customCartItems.removeAll { $0.id == newCartItem.id }
                    customCartItems.append(newCartItem)
                    activeCustomOverrideSkin = nil
                    TotoroxHaptics.success()
                },
                onOpenHistory: {
                    activeCustomOverrideSkin = nil
                    cartSheetInitialTab = 1
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                        showCartSheet = true
                    }
                },
                onPurchaseCompleted: { newPurchase in
                    customPurchases.removeAll { $0.id == newPurchase.id }
                    customPurchases.insert(newPurchase, at: 0)
                    customCartItems.removeAll {
                        $0.skin.heroID == newPurchase.heroID && $0.skin.skinID == newPurchase.sourceSkinID
                    }
                    activeCustomOverrideSkin = nil
                    cartSheetInitialTab = 1
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                        showCartSheet = true
                    }
                    Task {
                        await LicenseManager.shared.refresh()
                        await refreshPurchasedOnly()
                    }
                }
            )
            .preferredColorScheme(themeManager.mode.colorScheme)
            .totoroxSheetChrome()
        }
        .totoroxCenteredOverlay(
            isPresented: !showCartSheet && pendingPurchase != nil,
            maxWidth: 360,
            dismissOnBackdropTap: false,
            onDismiss: { pendingPurchase = nil }
        ) {
            if let req = pendingPurchase {
                ModPurchaseConfirmDialogCard(
                    request: req,
                    onConfirm: {
                        performPurchase(
                            items: req.items,
                            customItems: req.customItems,
                            autoDownload: req.autoDownloadAfterPurchase
                        )
                    },
                    onCancel: {
                        pendingPurchase = nil
                    }
                )
            }
        }
        .totoroxCenteredOverlay(
            isPresented: !showCartSheet && noticePrompt != nil,
            maxWidth: 360,
            onDismiss: { noticePrompt = nil }
        ) {
            if let notice = noticePrompt {
                TotoroxDialogCard(
                    icon: notice.icon,
                    tone: notice.tone,
                    title: notice.title,
                    message: notice.message,
                    primaryAction: TotoroxDialogAction(title: language.text("common.ok")) {
                        noticePrompt = nil
                    },
                    onDismiss: { noticePrompt = nil }
                )
            }
        }
        .totoroxCenteredOverlay(
            isPresented: !showCartSheet && downloadedMod != nil,
            maxWidth: 356,
            onDismiss: { dismissDownloadResult(overwrite: false) }
        ) {
            if let resultItem = downloadedMod {
                CatalogDownloadResultCard(
                    item: resultItem,
                    onOverwrite: {
                        dismissDownloadResult(overwrite: true)
                    },
                    onMerge: resultItem.isSuccess ? {
                        if let fileURL = resultItem.url {
                            let isProt = resultItem.isProtectedNoExport
                            pendingDownloadedFileURL = nil
                            pendingDownloadedIsProtected = false
                            overwriteDownloadedFile = false
                            downloadedMod = nil
                            AppNavigationCoordinator.shared.navigateToMerge(
                                modURLs: [fileURL],
                                protectedURLs: isProt ? [fileURL] : [],
                                deleteSourceAfterCopy: isAOVCatalog
                            )
                        }
                    } : nil,
                    onShare: {
                        if let fileURL = resultItem.url {
                            activeShareItem = ModShareItem(urls: [fileURL])
                        }
                    },
                    onRetry: {
                        let retryEntries = resultItem.retryEntries
                        let retryDest = resultItem.retryDestination
                        dismissDownloadResult(overwrite: false)
                        executeBatch(entries: retryEntries, destination: retryDest)
                    },
                    onClose: {
                        dismissDownloadResult(overwrite: false)
                    }
                )
            }
        }
        .totoroxErrorPopup(
            message: Binding(
                get: { showCartSheet ? nil : alertMessage },
                set: { if $0 == nil { alertMessage = nil } }
            ),
            action: "mod_store",
            endpoint: "/api/v1/mods/download"
        )
    }

    private var isSearchCompactMode: Bool {
        isSearchFieldFocused || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @ViewBuilder
    private func catalogContent(width: CGFloat) -> some View {
        VStack(spacing: 0) {
            // Thanh Tìm kiếm + Sắp xếp + Load lại + Lọc/Giỏ hàng KHÓA CỨNG ở mọi tab
            stickyStoreToolbar
                .padding(.horizontal, 16)
                .padding(.top, isEmbedded ? 2 : 6)
                .padding(.bottom, 8)

            if isAOVCatalog {
                ZStack {
                    // Keep the hero grid ScrollView mounted so returning from a hero restores exact scroll position.
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 10) {
                            if !isSearchCompactMode {
                                scrollableTopBanners
                            }
                            catalogListContent(forceHeroGrid: true)
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 2)
                        .padding(.bottom, showBottomDock ? 16 : (isSearchFieldFocused ? 280 : 32))
                        .frame(width: width > 0 ? width : nil)
                        .clipped()
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .refreshable {
                        await Task {
                            await fetchCatalogAsync()
                        }.value
                    }
                    .opacity(selectedHero == nil ? 1 : 0)
                    .allowsHitTesting(selectedHero == nil)
                    .accessibilityHidden(selectedHero != nil)

                    if let hero = selectedHero {
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(spacing: 10) {
                                if !isSearchCompactMode {
                                    FeatureActiveStatusBanner(featureKey: config.featureKey, accentColor: accentColor)
                                }
                                catalogListContent(forceHeroGrid: false)
                            }
                            .padding(.horizontal, 16)
                            .padding(.top, 2)
                            .padding(.bottom, showBottomDock ? 16 : (isSearchFieldFocused ? 280 : 32))
                            .frame(width: width > 0 ? width : nil)
                            .clipped()
                        }
                        .scrollDismissesKeyboard(.interactively)
                        .id(hero.heroID)
                        .refreshable {
                            await Task {
                                await fetchCatalogAsync()
                            }.value
                        }
                    }
                }
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 10) {
                        if !isSearchCompactMode {
                            scrollableTopBanners
                        }
                        catalogListContent(forceHeroGrid: false)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 2)
                    .padding(.bottom, showBottomDock ? 16 : (isSearchFieldFocused ? 280 : 32))
                    .frame(width: width > 0 ? width : nil)
                    .clipped()
                }
                .scrollDismissesKeyboard(.interactively)
                .refreshable {
                    await Task {
                        await fetchCatalogAsync()
                    }.value
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Các thẻ giới thiệu & VIP cuộn theo danh sách (tự thu gọn khi bấm tìm kiếm để không bị bàn phím che danh sách).
    @ViewBuilder
    private var scrollableTopBanners: some View {
        catalogHeader
        FeatureActiveStatusBanner(featureKey: config.featureKey, accentColor: accentColor)
        if isAOVCatalog {
            if let tier = license.membershipTier {
                aovMembershipTierBanner(tier)
            }
            if mergeStore.queuedModCount > 0 {
                mergeQueueShortcutBar
            }
        }
    }

    private var catalogHeader: some View {
        ModStoreHeaderCard(
            title: language.text(config.titleKey),
            iconName: config.iconName,
            palette: config.palette,
            totalCount: isAOVCatalog ? (mods.count + customSkins.count) : mods.count,
            cachedCount: cachedIDs.count
        )
    }

    // MARK: - Sticky Top Bar (Khóa cứng Tìm kiếm + Sắp xếp + Load lại + Lọc/Giỏ hàng)

    private var stickyStoreToolbar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TotoroxSearchBar(
                    text: $searchText,
                    placeholder: language.text("modstore.search.placeholder"),
                    horizontalInset: 0,
                    onFocusChange: { focused in
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                            isSearchFieldFocused = focused
                        }
                    }
                )
                .textInputAutocapitalization(.never)

                Menu {
                    Picker(language.text("folders.sort_by"), selection: $sortOption) {
                        ForEach(ModSortOption.allCases) { option in
                            Text(option.title(for: language)).tag(option)
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(sortOption == .newest ? cardTextPrimary : accentColor)
                        .frame(width: 42, height: 42)
                        .background(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(config.palette.glassCardFill(isDark: isDarkMode))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .strokeBorder(config.palette.glassCardBorder(isDark: isDarkMode), lineWidth: 0.9)
                        )
                }
                .buttonStyle(TotoroxPressScaleStyle())
                .accessibilityLabel(language.text("folders.sort_by"))
                .accessibilityValue(sortOption.title(for: language))
                .disabled(isDownloading)

                Button {
                    loadMods()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(accentColor)
                        .frame(width: 42, height: 42)
                        .background(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(config.palette.glassCardFill(isDark: isDarkMode))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .strokeBorder(config.palette.glassCardBorder(isDark: isDarkMode), lineWidth: 0.9)
                        )
                }
                .buttonStyle(TotoroxPressScaleStyle())
                .disabled(isLoading || isDownloading)
                .accessibilityLabel(language.text("folders.refresh"))
            }

            if isAOVCatalog {
                HStack(spacing: 8) {
                    if let hero = selectedHero {
                        Button {
                            TotoroxHaptics.lightTap()
                            selectedHero = nil
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 11, weight: .bold))
                                Text(language == .vietnamese ? "Tướng" : "Heroes")
                                    .font(.system(size: 12, weight: .bold))
                            }
                            .padding(.horizontal, 11)
                            .frame(height: 34)
                            .background(config.palette.glassCardFill(isDark: isDarkMode), in: Capsule())
                            .overlay(
                                Capsule()
                                    .strokeBorder(config.palette.glassCardBorder(isDark: isDarkMode), lineWidth: 0.9)
                            )
                            .foregroundStyle(accentColor)
                        }
                        .buttonStyle(TotoroxPressScaleStyle())

                        Text(hero.name)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(cardTextPrimary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    } else {
                        ForEach(AOVHeroFilter.allCases) { filter in
                            let isSelected = aovHeroFilter == filter
                            Button {
                                TotoroxHaptics.lightTap()
                                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                                    aovHeroFilter = filter
                                }
                            } label: {
                                Text(filter == .all
                                    ? (language == .vietnamese ? "Tất cả" : language.text("modstore.filter.all"))
                                    : language.text("modstore.filter.with_mods"))
                                    .font(.system(size: 12, weight: isSelected ? .bold : .semibold))
                                    .foregroundStyle(isSelected ? .white : cardTextPrimary)
                                    .padding(.horizontal, 11)
                                    .frame(height: 34)
                                    .background {
                                        if isSelected {
                                            config.palette.primaryButtonGradient
                                        } else {
                                            config.palette.glassCardFill(isDark: isDarkMode)
                                        }
                                    }
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(
                                                isSelected ? Color.white.opacity(0.26) : config.palette.glassCardBorder(isDark: isDarkMode),
                                                lineWidth: 0.85
                                            )
                                    )
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(TotoroxPressScaleStyle())
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                    }

                    Spacer(minLength: 4)

                    // Cart Button on the exact same compact row
                    let totalCartCount = cartMods.count + customCartItems.count
                    let hasCartItems = totalCartCount > 0
                    let totalOwnedCount = purchasedMods.count + customPurchases.count
                    let badgeCount = hasCartItems ? totalCartCount : totalOwnedCount
                    Button {
                        TotoroxHaptics.lightTap()
                        cartSheetInitialTab = (!hasCartItems && totalOwnedCount > 0) ? 1 : 0
                        showCartSheet = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "cart.fill")
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(hasCartItems ? Color.white : cardTextPrimary)
                            Text(language.text("modstore.cart.button"))
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(hasCartItems ? Color.white : cardTextPrimary)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                            if badgeCount > 0 {
                                Text(verbatim: "\(badgeCount)")
                                    .font(.system(size: 10.5, weight: .heavy, design: .rounded))
                                    .foregroundColor(hasCartItems ? accentColor : .white)
                                    .lineLimit(1)
                                    .fixedSize()
                                    .padding(.horizontal, 5.5)
                                    .frame(minWidth: 18, minHeight: 18)
                                    .background(
                                        Capsule()
                                            .fill(hasCartItems ? Color.white : accentColor)
                                    )
                            }
                        }
                        .padding(.horizontal, 11)
                        .frame(height: 34)
                        .background {
                            if hasCartItems {
                                config.palette.primaryButtonGradient
                            } else {
                                config.palette.glassCardFill(isDark: isDarkMode)
                            }
                        }
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    hasCartItems ? Color.white.opacity(0.26) : config.palette.glassCardBorder(isDark: isDarkMode),
                                    lineWidth: 0.85
                                )
                        )
                        .clipShape(Capsule())
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                }
            } else if supportsCartOrPurchasesInSection || mergeStore.queuedModCount > 0 {
                HStack(spacing: 8) {
                    if mergeStore.queuedModCount > 0 {
                        mergeQueuePillButton
                    }

                    Spacer(minLength: 0)

                    if supportsCartOrPurchasesInSection {
                        let totalCartCount = cartMods.count
                        let hasCartItems = totalCartCount > 0
                        let totalOwnedCount = purchasedMods.count
                        let badgeCount = hasCartItems ? totalCartCount : totalOwnedCount
                        Button {
                            TotoroxHaptics.lightTap()
                            cartSheetInitialTab = (!hasCartItems && totalOwnedCount > 0) ? 1 : 0
                            showCartSheet = true
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "cart.fill")
                                    .font(.system(size: 11.5, weight: .bold))
                                    .foregroundStyle(hasCartItems ? Color.white : cardTextPrimary)
                                Text(language.text("modstore.cart.button"))
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(hasCartItems ? Color.white : cardTextPrimary)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                if badgeCount > 0 {
                                    Text(verbatim: "\(badgeCount)")
                                        .font(.system(size: 10.5, weight: .heavy, design: .rounded))
                                        .foregroundColor(hasCartItems ? accentColor : .white)
                                        .lineLimit(1)
                                        .fixedSize()
                                        .padding(.horizontal, 5.5)
                                        .frame(minWidth: 18, minHeight: 18)
                                        .background(
                                            Capsule()
                                                .fill(hasCartItems ? Color.white : accentColor)
                                        )
                                }
                            }
                            .padding(.horizontal, 11)
                            .frame(height: 34)
                            .background {
                                if hasCartItems {
                                    config.palette.primaryButtonGradient
                                } else {
                                    config.palette.glassCardFill(isDark: isDarkMode)
                                }
                            }
                            .overlay(
                                Capsule()
                                    .strokeBorder(
                                        hasCartItems ? Color.white.opacity(0.26) : config.palette.glassCardBorder(isDark: isDarkMode),
                                        lineWidth: 0.85
                                    )
                            )
                            .clipShape(Capsule())
                        }
                        .buttonStyle(TotoroxPressScaleStyle())
                    }
                }
            }
        }
    }

    // MARK: - Catalog List Content (Inside ScrollView)

    private func catalogListContent(forceHeroGrid: Bool) -> some View {
        let showHeroDetail = isAOVCatalog && !forceHeroGrid && selectedHero != nil
        // Reuse one filtered snapshot per render while the hero grid stays mounted.
        let showHeroGrid = isAOVCatalog && !showHeroDetail
        let visibleHeroes = showHeroGrid ? filteredHeroes : []
        let visibleMods = showHeroGrid ? [] : filteredMods
        let visibleSkins = showHeroDetail ? filteredCustomSkins : []
        return VStack(alignment: .leading, spacing: 10) {
            if config.showCategoryFilterPills && !isAOVCatalog {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(ModCategoryFilter.allCases) { filter in
                            if filter != .cached || !cachedIDs.isEmpty || categoryFilter == .cached {
                                let isSelected = (categoryFilter == filter)
                                let count = countForFilter(filter)
                                Button {
                                    TotoroxHaptics.lightTap()
                                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                                        categoryFilter = filter
                                    }
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: filter.iconName)
                                            .font(.system(size: 11, weight: .semibold))
                                        Text(filter.title(for: language))
                                            .font(.system(size: 12, weight: isSelected ? .bold : .medium))
                                        Text("\(count)")
                                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(
                                                isSelected
                                                    ? Color.white.opacity(0.24)
                                                    : accentColor.opacity(0.14)
                                            )
                                            .foregroundStyle(isSelected ? .white : accentColor)
                                            .clipShape(Capsule())
                                    }
                                    .foregroundStyle(isSelected ? .white : cardTextPrimary)
                                    .padding(.horizontal, 11)
                                    .frame(height: 34)
                                    .background {
                                        if isSelected {
                                            config.palette.primaryButtonGradient
                                        } else {
                                            config.palette.glassCardFill(isDark: isDarkMode)
                                        }
                                    }
                                    .clipShape(Capsule())
                                }
                                .buttonStyle(TotoroxPressScaleStyle())
                                .accessibilityAddTraits(isSelected ? .isSelected : [])
                            }
                        }
                    }
                }
            }

            if isLoading && mods.isEmpty && customSkins.isEmpty && aovHeroes.isEmpty {
                loadingSkeletonState
            } else if let errorMessage, mods.isEmpty && customSkins.isEmpty && aovHeroes.isEmpty {
                errorStateView(message: errorMessage)
            } else if showHeroGrid {
                if visibleHeroes.isEmpty {
                    emptyStateView
                } else {
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 10),
                            GridItem(.flexible(), spacing: 10)
                        ],
                        spacing: 10
                    ) {
                        ForEach(visibleHeroes) { hero in
                            Button {
                                TotoroxHaptics.lightTap()
                                selectedHero = hero
                            } label: {
                                AOVHeroCatalogCard(
                                    hero: hero,
                                    palette: config.palette,
                                    isDark: isDarkMode,
                                    language: language
                                )
                            }
                            .buttonStyle(TotoroxPressScaleStyle(scale: 0.985))
                        }
                    }
                }
            } else if visibleMods.isEmpty && (!isAOVCatalog || visibleSkins.isEmpty) {
                emptyStateView
            } else {
                LazyVStack(spacing: 14) {
                    if isAOVCatalog && !visibleMods.isEmpty && !visibleSkins.isEmpty {
                        Text(language.text("modstore.custom.section_kho"))
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(isDarkMode ? Color.white.opacity(0.88) : cardTextSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 2)
                    }

                    ForEach(visibleMods) { item in
                        let cardEffect = isAOVCatalog ? SkinFrameEffect.resolve(for: item) : .standard
                        ModStoreItemRow(
                            item: item,
                            isAOVCatalog: isAOVCatalog,
                            showCategoryBadge: config.showCategoryFilterPills,
                            palette: config.palette,
                            isDark: isDarkMode,
                            isSelected: selectedIDs.contains(item.id),
                            isCached: cachedIDs.contains(item.id),
                            isInCart: cartIDs.contains(item.id),
                            isDisabled: isDownloading || isPurchasing,
                            onToggleSelect: {
                                toggleSelection(item.id)
                            },
                            onOpenDetail: {
                                selectedDetailMod = item
                            },
                            onToggleCart: {
                                toggleCartItem(item)
                            },
                            onDownload: {
                                handlePrimaryModAction(item)
                            },
                            onQuickOverwrite: {
                                if !item.isPurchasedActive && item.resolvedPriceVnd > 0 {
                                    handlePrimaryModAction(item)
                                } else {
                                    executeBatch(items: [item], destination: .overwrite)
                                }
                            },
                            onQuickMerge: {
                                if !item.isPurchasedActive && item.resolvedPriceVnd > 0 {
                                    handlePrimaryModAction(item)
                                } else {
                                    executeBatch(items: [item], destination: .merge)
                                }
                            },
                            onQuickShare: {
                                guard !item.isProtectedNoExport else { return }
                                if !item.isPurchasedActive && item.resolvedPriceVnd > 0 {
                                    handlePrimaryModAction(item)
                                } else {
                                    executeBatch(items: [item], destination: .share)
                                }
                            },
                            onDeleteCached: {
                                ModStoreCache.shared.removeCachedFile(for: item.id)
                                refreshCachedState()
                            }
                        )
                        .padding(.vertical, cardEffect == .tierEVO ? 5 : 0)
                        .padding(.horizontal, cardEffect == .tierEVO ? 3 : 0)
                    }

                    if isAOVCatalog && !visibleSkins.isEmpty {
                        if !visibleMods.isEmpty {
                            Text(language.text("modstore.custom.section_auto"))
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(isDarkMode ? Color.white.opacity(0.88) : cardTextSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 6)
                        }

                        let activePurchasesBySkinID = Dictionary(
                            grouping: customPurchases.filter(\.isPurchasedActive),
                            by: { "\($0.heroID)_\($0.sourceSkinID)" }
                        )
                        ForEach(visibleSkins) { cSkin in
                            let cardEffect = SkinFrameEffect.resolve(forRaw: cSkin.frameEffect)
                            let customInCartCount = customCartItems.filter {
                                $0.skin.heroID == cSkin.heroID && $0.skin.skinID == cSkin.skinID
                            }.count
                            let activePurchasesForSkin = activePurchasesBySkinID["\(cSkin.heroID)_\(cSkin.skinID)"] ?? []
                            let isCustomPurchased = !activePurchasesForSkin.isEmpty
                            let activeAllPurchase = activePurchasesForSkin.first { $0.overrideMode == "all" }
                            CustomSkinCatalogRow(
                                item: cSkin,
                                resourceVersion: customResourceVersion,
                                fallbackHeroIconURL: cachedHeroIconLookup[cSkin.heroID],
                                inCartCount: customInCartCount,
                                isPurchased: isCustomPurchased,
                                purchasedAllOrder: activeAllPurchase,
                                palette: config.palette,
                                isDark: isDarkMode,
                                isDisabled: isDownloading || isPurchasing,
                                onBuy: {
                                    if cSkin.isTierLocked {
                                        presentTierLockedAlert(
                                            frameEffect: cSkin.frameEffect,
                                            requiredTopupVnd: cSkin.requiredTopupVnd
                                        )
                                    } else {
                                        activeCustomOverrideSkin = cSkin
                                    }
                                },
                                onDownloadPurchased: { order in
                                    executeBatch(entries: [.custom(order)], destination: .download)
                                }
                            )
                            .padding(.vertical, cardEffect == .tierEVO ? 5 : 0)
                            .padding(.horizontal, cardEffect == .tierEVO ? 3 : 0)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var loadingSkeletonState: some View {
        VStack(spacing: 10) {
            ForEach(0..<3, id: \.self) { _ in
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(cardInnerSurface)
                        .frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 6) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(cardInnerSurface)
                            .frame(width: 150, height: 13)
                        RoundedRectangle(cornerRadius: 4)
                            .fill(cardInnerSurface)
                            .frame(width: 100, height: 10)
                    }
                    Spacer()
                }
                .padding(10)
                .background(config.palette.glassCardFill(isDark: isDarkMode))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            HStack(spacing: 8) {
                ProgressView()
                    .tint(accentColor)
                    .scaleEffect(0.85)
                Text(language.text("modstore.loading"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(cardTextSecondary)
            }
            .padding(.top, 4)
        }
        .padding(.vertical, 8)
    }

    private func errorStateView(message: String) -> some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(accentColor.opacity(0.14))
                    .frame(width: 48, height: 48)
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(accentColor)
            }

            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(cardTextSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                loadMods()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.clockwise")
                    Text(language.text("modstore.retry"))
                }
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 9)
                .background(config.palette.primaryButtonGradient)
                .clipShape(Capsule())
            }
            .buttonStyle(TotoroxPressScaleStyle())
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .glassCardSurface(palette: config.palette, isDark: isDarkMode, cornerRadius: 18)
    }

    private var emptyStateView: some View {
        VStack(spacing: 8) {
            Image(systemName: searchText.isEmpty ? "shippingbox" : "magnifyingglass")
                .font(.system(size: 30))
                .foregroundStyle(cardTextSecondary.opacity(0.6))
            Text(language.text("modstore.empty"))
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(cardTextSecondary)
                .multilineTextAlignment(.center)

            if !searchText.isEmpty || categoryFilter != .all || aovHeroFilter != .all {
                TotoroxSearchReset(title: language.text("modstore.reset_filter")) {
                    searchText = ""
                    categoryFilter = .all
                    aovHeroFilter = .all
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .glassCardSurface(palette: config.palette, isDark: isDarkMode, cornerRadius: 18)
    }

    // MARK: - Sticky Bottom Action Dock

    private var bottomActionDock: some View {
        VStack(spacing: 10) {
            if isDownloading {
                TotoroxProgressCard(
                    title: downloadTitle,
                    detailText: downloadByteSummary,
                    trailingDetailText: downloadSpeedText,
                    fraction: downloadFraction,
                    accentColor: accentColor,
                    titleColor: cardTextPrimary,
                    detailColor: cardTextSecondary,
                    backgroundColor: Color.clear,
                    borderColor: Color.clear,
                    cornerRadius: 12,
                    onCancel: {
                        cancelActiveDownload()
                    }
                )
                .padding(.horizontal, -14)
                .padding(.vertical, -10)
            } else {
                let selectedItems = selectedModsList
                let count = selectedItems.count
                let newCost = uncachedSelectedCount
                let hasProtected = selectedItems.contains(where: \.isProtectedNoExport)
                let unpaidItems = selectedItems.filter { !$0.isPurchasedActive && $0.resolvedPriceVnd > 0 }
                let unpaidTotalVnd = unpaidItems.reduce(0) { $0 + $1.resolvedPriceVnd }

                HStack(spacing: 8) {
                    Text(language.text("modstore.selected_summary", count))
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(cardTextPrimary)

                    Text("•")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(cardTextSecondary)

                    if !unpaidItems.isEmpty {
                        Text(TotoroxCurrency.formatVND(unpaidTotalVnd))
                            .font(.system(size: 11.5, weight: .heavy, design: .monospaced))
                            .foregroundStyle(accentColor)
                    } else if hasProtected {
                        Text(language.text("modstore.badge.protected"))
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(Color.orange)
                    } else {
                        Text(
                            newCost == 0
                                ? language.text("modstore.quota_cached_free")
                                : language.text("modstore.quota_cost_count", newCost)
                        )
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(accentColor)
                    }

                    Spacer()

                    Button(language.text("modstore.clear_selection")) {
                        selectedIDs.removeAll()
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(cardTextSecondary)
                    .buttonStyle(TotoroxPressScaleStyle())
                }

                if !unpaidItems.isEmpty {
                    Button {
                        initiateBatchPurchase(items: unpaidItems)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "bag.fill")
                                .font(.system(size: 14, weight: .bold))
                            Text(language.text("modstore.cart.checkout_fmt", Int64(unpaidItems.count), TotoroxCurrency.formatVND(unpaidTotalVnd)))
                                .font(.system(size: 14.5, weight: .bold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(config.palette.primaryButtonGradient)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .shadow(color: accentColor.opacity(0.28), radius: 6, y: 3)
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                } else if count == 1, let single = selectedItems.first {
                    let isAlreadyCached = cachedIDs.contains(single.id)
                    if single.isProtectedNoExport {
                        Button {
                            executeBatch(items: [single], destination: .overwrite)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: 14, weight: .bold))
                                Text(
                                    language.text(
                                        isAlreadyCached
                                            ? "modstore.action.cached_overwrite"
                                            : "modstore.action.download_overwrite"
                                    )
                                )
                                .font(.system(size: 14.5, weight: .bold))
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(config.palette.primaryButtonGradient)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .shadow(color: accentColor.opacity(0.28), radius: 6, y: 3)
                        }
                        .buttonStyle(TotoroxPressScaleStyle())

                        Button {
                            executeBatch(items: [single], destination: .merge)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "square.stack.3d.up.fill")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text(language.text("modstore.action.send_to_merge_short"))
                                    .font(.system(size: 12.5, weight: .bold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(cardTextPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(cardInnerSurface)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(TotoroxPressScaleStyle())
                    } else {
                        Button {
                            executeBatch(items: [single], destination: .share)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "arrow.down.doc.fill")
                                    .font(.system(size: 14, weight: .bold))
                                Text(
                                    language.text(
                                        isAlreadyCached
                                            ? "modstore.action.cached_save"
                                            : "modstore.action.download_save"
                                    )
                                )
                                .font(.system(size: 14.5, weight: .bold))
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(config.palette.primaryButtonGradient)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .shadow(color: accentColor.opacity(0.28), radius: 6, y: 3)
                        }
                        .buttonStyle(TotoroxPressScaleStyle())

                        HStack(spacing: 8) {
                            Button {
                                executeBatch(items: [single], destination: .overwrite)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "bolt.fill")
                                        .font(.system(size: 12.5, weight: .semibold))
                                    Text(
                                        language.text(
                                            isAlreadyCached
                                                ? "modstore.action.cached_overwrite"
                                                : "modstore.action.overwrite_short"
                                        )
                                    )
                                    .font(.system(size: 12.5, weight: .bold))
                                    .lineLimit(1)
                                }
                                .foregroundStyle(accentColor)
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                                .background(accentColor.opacity(0.13))
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(TotoroxPressScaleStyle())

                            Button {
                                executeBatch(items: [single], destination: .merge)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "square.stack.3d.up.fill")
                                        .font(.system(size: 12.5, weight: .semibold))
                                    Text(language.text("modstore.action.send_to_merge_short"))
                                        .font(.system(size: 12.5, weight: .bold))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(cardTextPrimary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                                .background(cardInnerSurface)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(TotoroxPressScaleStyle())
                        }
                    }
                } else if count >= 2 {
                    let hasToto = selectedItems.contains(where: \.isTotoPackage)
                    let hasZip = selectedItems.contains(where: { !$0.isTotoPackage })
                    if !hasProtected {
                        Button {
                            executeBatch(items: selectedItems, destination: .share)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "arrow.down.doc.fill")
                                    .font(.system(size: 14, weight: .bold))
                                Text(language.text("modstore.action.download_n_files", Int64(count)))
                                    .font(.system(size: 14.5, weight: .bold))
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(config.palette.primaryButtonGradient)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .shadow(color: accentColor.opacity(0.28), radius: 6, y: 3)
                        }
                        .buttonStyle(TotoroxPressScaleStyle())
                    }

                    if !(hasToto && hasZip) {
                        Button {
                            executeBatch(items: selectedItems, destination: .merge)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "square.stack.3d.up.fill")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text(language.text("modstore.action.download_merge", Int64(count)))
                                    .font(.system(size: 13.5, weight: .bold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(hasProtected ? Color.white : accentColor)
                            .frame(maxWidth: .infinity)
                            .frame(height: hasProtected ? 46 : 38)
                            .background {
                                if hasProtected {
                                    config.palette.primaryButtonGradient
                                } else {
                                    accentColor.opacity(0.13)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: hasProtected ? 12 : 10, style: .continuous))
                        }
                        .buttonStyle(TotoroxPressScaleStyle())
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(config.palette.glassCardFill(isDark: isDarkMode))
        .overlay(alignment: .top) {
            Divider().overlay(config.palette.glassCardBorder(isDark: isDarkMode))
        }
        .shadow(color: Color.black.opacity(isDarkMode ? 0.35 : 0.12), radius: 10, x: 0, y: -3)
    }

    // MARK: - Actions

    private func countForFilter(_ filter: ModCategoryFilter) -> Int {
        switch filter {
        case .all:
            return mods.count
        case .skin:
            return mods.filter { $0.normalizedCategory == "skin" }.count
        case .button:
            return mods.filter { $0.normalizedCategory == "button" }.count
        case .bundle:
            return mods.filter { $0.normalizedCategory == "bundle" }.count
        case .cached:
            return mods.filter { cachedIDs.contains($0.id) }.count
        }
    }

    private func syncModalEffectsPause() {
        let hasModal = showCartSheet
            || selectedDetailMod != nil
            || activeCustomOverrideSkin != nil
            || pendingPurchase != nil
            || downloadedMod != nil
            || activeShareItem != nil
        if AppNavigationCoordinator.shared.isModStoreModalPresented != hasModal {
            AppNavigationCoordinator.shared.isModStoreModalPresented = hasModal
        }
    }

    private func refreshCachedState() {
        if isAOVCatalog {
            for modID in ModStoreCache.shared.cachedModIDs(matching: mods) {
                ModStoreCache.shared.removeCachedFile(for: modID)
            }
            cachedIDs = []
        } else {
            cachedIDs = ModStoreCache.shared.cachedModIDs(matching: mods)
        }
    }

    private func toggleSelection(_ id: Int) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
        }
    }

    private func loadMods() {
        Task {
            await fetchCatalogAsync()
        }
    }

    @MainActor
    private func fetchCatalogAsync(silent: Bool = false) async {
        if silent {
            guard !isLoading, !isSilentRefreshing else { return }
            isSilentRefreshing = true
        } else {
            guard !isLoading else { return }
            isLoading = true
            errorMessage = nil
        }

        async let catalogTask = APIService.shared.fetchModCatalog(
            search: "",
            category: config.serverCategoryQuery,
            token: license.authToken,
            hwid: license.deviceIdentifier
        )

        async let purchasedFetch = APIService.shared.fetchPurchasedMods(
            category: config.serverCategoryQuery,
            token: license.authToken,
            hwid: license.deviceIdentifier
        )

        var heroesResult: Result<[AOVHeroCatalogItem], APIServiceError>? = nil
        var customCatalogResult: Result<APIService.CustomSkinsCatalogResponse, APIServiceError>? = nil
        var customPurchasedResult: Result<[APIService.CustomSkinPurchaseItem], APIServiceError>? = nil
        if isAOVCatalog {
            async let heroesFetch = APIService.shared.fetchAOVHeroes(
                token: license.authToken,
                hwid: license.deviceIdentifier
            )
            async let customCatalogFetch = APIService.shared.fetchCustomSkinsCatalog(
                token: license.authToken,
                hwid: license.deviceIdentifier
            )
            async let customPurchasedFetch = APIService.shared.fetchCustomSkinPurchases(
                token: license.authToken,
                hwid: license.deviceIdentifier
            )
            heroesResult = await heroesFetch
            customCatalogResult = await customCatalogFetch
            customPurchasedResult = await customPurchasedFetch
        }
        let purchasedResult: Result<[ModCatalogItem], APIServiceError>? = await purchasedFetch
        let result = await catalogTask

        if silent {
            isSilentRefreshing = false
        } else {
            isLoading = false
        }
        switch result {
        case .success(let items):
            mods = items
            let validIDs = Set(items.map(\.id))
            selectedIDs = selectedIDs.intersection(validIDs)
            cartIDs = cartIDs.filter { validIDs.contains($0) }
            refreshCachedState()
        case .failure(let error):
            let desc = error.localizedDescription.lowercased()
            if Task.isCancelled || desc.contains("cancelled") || desc.contains("đã hủy") {
                return
            }
            if !silent {
                errorMessage = error.localizedDescription
                if !mods.isEmpty {
                    alertMessage = error.localizedDescription
                }
            }
        }

        if isAOVCatalog, let customCatalogResult, case .success(let customCat) = customCatalogResult {
            customSkins = customCat.customSkins
            customPricing = customCat.pricing
            customResourceVersion = customCat.resources?.effectiveVersion ?? ""
            var parsedTargets: [Int: [APIService.HeroTargetSkinOption]] = [:]
            for (hidStr, opts) in customCat.heroTargetSkins {
                if let hid = Int(hidStr) {
                    parsedTargets[hid] = opts.sorted { lhs, rhs in
                        if lhs.isDefault != rhs.isDefault { return lhs.isDefault }
                        return lhs.skinID < rhs.skinID
                    }
                }
            }
            heroTargetSkins = parsedTargets
            if !customCat.customSkins.isEmpty {
                errorMessage = nil
            }
            reconcileCustomCartWithCatalog()
        }

        if isAOVCatalog, let customPurchasedResult, case .success(let customOwned) = customPurchasedResult {
            customPurchases = customOwned
            reconcileCustomCartWithCatalog()
        }

        if let purchasedResult, case .success(let owned) = purchasedResult {
            purchasedMods = owned
            let ownedSet = Set(owned.map(\.id))
            cartIDs.removeAll { ownedSet.contains($0) }
        }

        if isAOVCatalog, let heroesResult {
            switch heroesResult {
            case .success(let heroes):
                aovHeroes = heroes
            case .failure(let heroError):
                let desc = heroError.localizedDescription.lowercased()
                if Task.isCancelled || desc.contains("cancelled") || desc.contains("đã hủy") {
                    rebuildHeroCatalogCache()
                    return
                }
                if aovHeroes.isEmpty {
                    let synthesized = Self.synthesizeHeroes(from: mods)
                    if !synthesized.isEmpty {
                        aovHeroes = synthesized
                    } else if errorMessage == nil {
                        errorMessage = heroError.localizedDescription
                    }
                }
            }
            rebuildHeroCatalogCache()
        } else if isAOVCatalog {
            rebuildHeroCatalogCache()
        }
    }

    private static func synthesizeHeroes(from items: [ModCatalogItem]) -> [AOVHeroCatalogItem] {
        var grouped: [Int: (name: String, iconURL: String?, count: Int)] = [:]
        for item in items {
            guard let hid = item.heroID, hid > 0 else { continue }
            let cleanName = item.heroName.trimmingCharacters(in: .whitespacesAndNewlines)
            let existing = grouped[hid]
            let resolvedName = (existing?.name.isEmpty == false) ? existing!.name : (cleanName.isEmpty ? "Hero \(hid)" : cleanName)
            let resolvedIcon = existing?.iconURL ?? item.heroIconURL
            grouped[hid] = (resolvedName, resolvedIcon, (existing?.count ?? 0) + 1)
        }
        return grouped.map { hid, info in
            AOVHeroCatalogItem(heroID: hid, name: info.name, iconURL: info.iconURL, modCount: info.count)
        }
    }

    private func cancelActiveDownload() {
        activeDownloadTask?.cancel()
        CatalogLinkGateManager.shared.cancelActiveGate()
        activeDownloadTask = nil
        isDownloading = false
        downloadTitle = ""
        downloadByteSummary = ""
        downloadSpeedText = ""
        downloadFraction = nil
    }

    private var mergeQueuePillButton: some View {
        let count = mergeStore.queuedModCount
        let goldAccent = CatalogScreenPalette.blazingGold.accent(isDark: isDarkMode)
        return Button {
            TotoroxHaptics.lightTap()
            AppNavigationCoordinator.shared.openMergeWorkspace()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(goldAccent)
                Text(language.text("modstore.merge_queue.pill"))
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(cardTextPrimary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Text(verbatim: "\(count)")
                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 6)
                    .frame(minWidth: 19, minHeight: 19)
                    .background(CatalogScreenPalette.blazingGold.primaryButtonGradient, in: Capsule())
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(config.palette.glassCardFill(isDark: isDarkMode), in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(goldAccent.opacity(0.45), lineWidth: 0.9)
            )
        }
        .buttonStyle(TotoroxPressScaleStyle())
    }

    private var mergeQueueShortcutBar: some View {
        let count = mergeStore.queuedModCount
        let goldAccent = CatalogScreenPalette.blazingGold.accent(isDark: isDarkMode)
        return Button {
            TotoroxHaptics.lightTap()
            AppNavigationCoordinator.shared.openMergeWorkspace()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(goldAccent)
                Text(language.text("modstore.merge_queue.banner_fmt", Int64(count)))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(cardTextPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 4)
                Text(language.text("modstore.merge_queue.open"))
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(goldAccent)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(goldAccent)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(config.palette.glassCardFill(isDark: isDarkMode), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(goldAccent.opacity(0.42), lineWidth: 0.9)
            )
        }
        .buttonStyle(TotoroxPressScaleStyle())
    }

    private func aovMembershipTierBanner(_ tier: MembershipTierSummary) -> some View {
        let tierTint = Color(hexString: tier.badgeColor, fallback: accentColor)
        var r: CGFloat = 0.96
        var g: CGFloat = 0.62
        var b: CGFloat = 0.04
        var a: CGFloat = 1.0
        _ = UIColor(tierTint).getRed(&r, green: &g, blue: &b, alpha: &a)
        let luminance = 0.299 * r + 0.587 * g + 0.114 * b
        let pillFg: Color = (!isDarkMode && luminance > 0.45)
            ? Color(red: max(0.28, r * 0.46), green: max(0.14, g * 0.36), blue: max(0.02, b * 0.25))
            : (isDarkMode ? (luminance <= 0.45 ? .white : tierTint) : .white)
        let pillBg: Color = (!isDarkMode && luminance <= 0.45)
            ? tierTint
            : (isDarkMode && luminance <= 0.45 ? tierTint.opacity(0.55) : tierTint.opacity(isDarkMode ? 0.22 : 0.24))
        let pillBorder: Color = tierTint.opacity(isDarkMode ? 0.65 : 0.62)

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: "crown.fill")
                        .font(.system(size: 10.5, weight: .bold))
                    Text(tier.tierName)
                        .font(.system(size: 11.5, weight: .heavy))
                }
                .foregroundStyle(pillFg)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(pillBg, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(pillBorder, lineWidth: 0.9)
                )

                Spacer(minLength: 4)

                HStack(spacing: 4) {
                    Image(systemName: tier.allow3sSkins ? "checkmark.seal.fill" : "lock.fill")
                        .font(.system(size: 10, weight: .bold))
                    Text(language.text(tier.allow3sSkins ? "modstore.tier.3s_unlocked" : "modstore.tier.3s_locked"))
                        .font(.system(size: 10.5, weight: .bold))
                }
                .foregroundStyle(tier.allow3sSkins ? Color.green : Color.orange)
            }

            if let next = tier.nextTier {
                let remStr = TotoroxCurrency.formatVND(next.remainingTopupVnd)
                Text(language.text("modstore.tier.next_hint_fmt", remStr, next.name))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(cardTextSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(config.palette.glassCardFill(isDark: isDarkMode), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(tierTint.opacity(0.28), lineWidth: 0.8)
        )
    }

    private func toggleCartItem(_ item: ModCatalogItem) {
        if isAOVCatalog && item.isTierLocked {
            presentTierLockedAlert(for: item)
            return
        }
        if let idx = cartIDs.firstIndex(of: item.id) {
            cartIDs.remove(at: idx)
        } else {
            cartIDs.append(item.id)
        }
    }

    private func presentTierLockedAlert(for item: ModCatalogItem) {
        presentTierLockedAlert(frameEffect: item.frameEffect, requiredTopupVnd: item.requiredTopupVnd)
    }

    private func presentTierLockedAlert(frameEffect: String?, requiredTopupVnd: Int?) {
        let tierName = license.membershipTier?.tierName ?? language.text("modstore.tier.basic")
        let cleanEffect = (frameEffect ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let frameLabel = cleanEffect.isEmpty ? "3S" : cleanEffect
        let msg: String
        if let minTopup = requiredTopupVnd ?? license.membershipTier?.min3sTopupVnd {
            msg = language.text(
                "modstore.tier.locked_3s_fmt",
                tierName,
                frameLabel,
                TotoroxCurrency.formatVND(minTopup)
            )
        } else {
            msg = language.text("modstore.tier.locked_3s_generic", tierName, frameLabel)
        }
        noticePrompt = ModStoreNoticePrompt(
            icon: "crown.fill",
            tone: .warning,
            title: language.text("modstore.tier.3s_locked"),
            message: msg
        )
    }

    private func handlePrimaryModAction(_ item: ModCatalogItem) {
        if item.isTierLocked {
            presentTierLockedAlert(for: item)
            return
        }
        if item.isPurchasedActive || item.resolvedPriceVnd <= 0 {
            if item.isProtectedNoExport {
                selectedDetailMod = item
            } else {
                executeBatch(items: [item], destination: .download)
            }
        } else {
            let need = item.resolvedPriceVnd
            if license.balanceVnd < need {
                noticePrompt = ModStoreNoticePrompt(
                    icon: "wallet.pass.fill",
                    tone: .warning,
                    title: language.text("account.wallet_balance_label"),
                    message: language.text(
                        "modstore.purchase.insufficient_fmt",
                        TotoroxCurrency.formatVND(need - license.balanceVnd)
                    )
                )
                return
            }
            pendingPurchase = PendingModPurchase(
                items: [item],
                autoDownloadAfterPurchase: !item.isProtectedNoExport
            )
        }
    }

    private func initiateBatchPurchase(items: [ModCatalogItem], customItems: [CustomSkinCartItem] = []) {
        guard (!items.isEmpty || !customItems.isEmpty), !isPurchasing else { return }
        let need = items.reduce(0) { $0 + $1.resolvedPriceVnd } + customItems.reduce(0) { $0 + $1.priceVnd }
        if license.balanceVnd < need {
            noticePrompt = ModStoreNoticePrompt(
                icon: "wallet.pass.fill",
                tone: .warning,
                title: language.text("account.wallet_balance_label"),
                message: language.text(
                    "modstore.purchase.insufficient_fmt",
                    TotoroxCurrency.formatVND(need - license.balanceVnd)
                )
            )
            return
        }
        pendingPurchase = PendingModPurchase(
            items: items,
            customItems: customItems,
            autoDownloadAfterPurchase: false
        )
    }

    private func performPurchase(
        items: [ModCatalogItem],
        customItems: [CustomSkinCartItem] = [],
        autoDownload: Bool
    ) {
        guard (!items.isEmpty || !customItems.isEmpty), !isPurchasing else { return }
        isPurchasing = true
        pendingPurchase = nil
        let targetIDs = items.map(\.id)

        Task {
            if !targetIDs.isEmpty {
                let res = await APIService.shared.purchaseMods(
                    modIDs: targetIDs,
                    token: license.authToken,
                    hwid: license.deviceIdentifier
                )
                if case .failure(let err) = res {
                    await refreshPurchasedOnly()
                    await MainActor.run {
                        self.isPurchasing = false
                        self.cartBuildProgressText = nil
                        self.alertMessage = err.localizedDescription
                    }
                    return
                }
                await MainActor.run {
                    let boughtSet = Set(targetIDs)
                    self.cartIDs.removeAll { boughtSet.contains($0) }
                }
            }

            var customFailureMsg: String? = nil
            for (idx, cItem) in customItems.enumerated() {
                await MainActor.run {
                    self.cartBuildProgressText = language.text(
                        "modstore.custom.building_cart_item_fmt",
                        Int64(idx + 1),
                        Int64(customItems.count),
                        cItem.skin.skinName
                    )
                }
                let buildResult = await submitAndPollCustomSkinItem(cItem)
                switch buildResult {
                case .success(let newPurchase):
                    await MainActor.run {
                        self.customPurchases.removeAll { $0.id == newPurchase.id }
                        self.customPurchases.insert(newPurchase, at: 0)
                        self.customCartItems.removeAll { $0.id == cItem.id }
                    }
                case .failure(let msg):
                    customFailureMsg = msg
                }
                if customFailureMsg != nil {
                    break
                }
            }

            await LicenseManager.shared.refresh()
            await refreshPurchasedOnly()
            let updatedCatalog = await APIService.shared.fetchModCatalog(
                search: "",
                category: config.serverCategoryQuery,
                token: license.authToken,
                hwid: license.deviceIdentifier
            )
            await MainActor.run {
                self.isPurchasing = false
                self.cartBuildProgressText = nil
                if case .success(let catalogItems) = updatedCatalog {
                    self.mods = catalogItems
                } else {
                    let purchasedIDs = Set(items.map(\.id))
                    let nowTs = Int(Date().timeIntervalSince1970)
                    for idx in self.mods.indices where purchasedIDs.contains(self.mods[idx].id) {
                        self.mods[idx].isPurchased = true
                        if self.mods[idx].purchasedAt == nil {
                            self.mods[idx].purchasedAt = nowTs
                        }
                    }
                }
                let resolvedSingle: (ModCatalogItem) -> ModCatalogItem = { single in
                    if let updated = self.mods.first(where: { $0.id == single.id }), updated.isPurchased == true {
                        return updated
                    }
                    if let owned = self.purchasedMods.first(where: { $0.id == single.id }) {
                        return owned
                    }
                    var fallback = self.mods.first(where: { $0.id == single.id }) ?? single
                    fallback.isPurchased = true
                    if fallback.purchasedAt == nil {
                        fallback.purchasedAt = Int(Date().timeIntervalSince1970)
                    }
                    return fallback
                }
                if let customFailureMsg {
                    self.noticePrompt = ModStoreNoticePrompt(
                        icon: "exclamationmark.triangle.fill",
                        tone: .warning,
                        title: language.text("modstore.download_failed"),
                        message: customFailureMsg
                    )
                } else if autoDownload, customItems.isEmpty, let single = items.first {
                    let latest = resolvedSingle(single)
                    if latest.isProtectedNoExport {
                        TotoroxHaptics.success()
                        self.selectedDetailMod = latest
                    } else {
                        self.executeBatch(items: [latest], destination: .download)
                    }
                } else if !self.showCartSheet, customItems.isEmpty, items.count == 1, let single = items.first {
                    let latest = resolvedSingle(single)
                    TotoroxHaptics.success()
                    self.selectedDetailMod = latest
                } else {
                    self.cartSheetInitialTab = 1
                    self.showCartSheet = true
                }
            }
        }
    }

    private enum CustomSkinCartBuildOutcome {
        case success(APIService.CustomSkinPurchaseItem)
        case failure(String)
    }

    private func submitAndPollCustomSkinItem(
        _ cartItem: CustomSkinCartItem
    ) async -> CustomSkinCartBuildOutcome {
        let orderRes = await APIService.shared.submitCustomSkinOrder(
            heroID: cartItem.skin.heroID,
            sourceSkinID: cartItem.skin.skinID,
            overrideMode: cartItem.overrideMode,
            targetSkinIDs: cartItem.overrideMode == "pick" ? cartItem.targetSkinIDs : [],
            token: license.authToken,
            hwid: license.deviceIdentifier
        )
        switch orderRes {
        case .failure(let err):
            return .failure(err.localizedDescription)
        case .success(let resp):
            if resp.status == "completed", let purchase = resp.purchase {
                return .success(purchase)
            }
            guard let jobID = resp.jobID, !jobID.isEmpty else {
                return .failure(resp.message ?? language.text("modstore.custom.timeout_error"))
            }
            for _ in 0..<100 {
                if Task.isCancelled {
                    return .failure(language.text("modstore.cancelled"))
                }
                try? await Task.sleep(nanoseconds: 900_000_000)
                let jobRes = await APIService.shared.fetchCustomSkinJob(
                    jobID: jobID,
                    token: license.authToken,
                    hwid: license.deviceIdentifier
                )
                if case .success(let job) = jobRes {
                    if job.status == "completed", let purchase = job.purchase {
                        return .success(purchase)
                    } else if job.status == "failed" {
                        return .failure(job.error ?? job.message ?? language.text("modstore.custom.timeout_error"))
                    }
                }
            }
            return .failure(language.text("modstore.custom.timeout_error"))
        }
    }

    private func refreshPurchasedOnly() async {
        async let modsFetch = APIService.shared.fetchPurchasedMods(
            category: config.serverCategoryQuery,
            token: license.authToken,
            hwid: license.deviceIdentifier
        )
        let res = await modsFetch
        if isAOVCatalog {
            let customRes = await APIService.shared.fetchCustomSkinPurchases(
                token: license.authToken,
                hwid: license.deviceIdentifier
            )
            await MainActor.run {
                if case .success(let owned) = res {
                    self.purchasedMods = owned
                }
                if case .success(let customOwned) = customRes {
                    self.customPurchases = customOwned
                }
            }
        } else {
            await MainActor.run {
                if case .success(let owned) = res {
                    self.purchasedMods = owned
                }
            }
        }
    }

    private func resolvedDisplayName(for item: ModCatalogItem) -> String {
        let hero = item.heroName.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !hero.isEmpty, !name.lowercased().contains(hero.lowercased()) else {
            return name
        }
        return "\(hero) - \(name)"
    }

    private func resolvedDisplayName(for entry: ModStoreDownloadEntry) -> String {
        switch entry {
        case .catalog(let item):
            return resolvedDisplayName(for: item)
        case .custom(let custom):
            return custom.displayTitle
        }
    }

    private func resolvedDownloadFileName(for item: ModCatalogItem) -> String {
        guard isAOVCatalog else { return item.fileName }
        let baseName = resolvedDisplayName(for: item)
        let ext = URL(fileURLWithPath: item.exportFileName).pathExtension
        let finalExt = ext.isEmpty ? "zip" : ext
        return "\(baseName).\(finalExt)"
    }

    private func executeBatch(items: [ModCatalogItem], destination: ModDestinationAction) {
        executeBatch(entries: items.map(ModStoreDownloadEntry.catalog), destination: destination)
    }

    private func executeBatch(entries: [ModStoreDownloadEntry], destination: ModDestinationAction) {
        guard !entries.isEmpty, !isDownloading else { return }
        let anyProtected = entries.contains(where: \.isProtectedNoExport)
        if destination == .share && anyProtected {
            return
        }
        let hasToto = entries.contains(where: \.isTotoPackage)
        let hasZip = entries.contains(where: { !$0.isTotoPackage })
        if destination == .merge, hasToto, hasZip {
            noticePrompt = ModStoreNoticePrompt(
                icon: "info.circle.fill",
                tone: .warning,
                title: language.text("popup.badge_label"),
                message: language.text("modstore.error.toto_merge_unsupported")
            )
            return
        }

        let activeLanguage = language
        isDownloading = true
        downloadFraction = nil
        downloadByteSummary = entries[0].fileSize > 0
            ? TotoroxProgressFormatter.formatBytesPair(completed: 0, total: entries[0].fileSize)
            : ""
        downloadSpeedText = ""
        downloadTitle = activeLanguage.text("modstore.downloading_item", 1, entries.count, entries[0].displayName)

        let task = Task {
            var resolvedURLs: [URL] = []
            var protectedURLs = Set<URL>()
            var didConsumeRemoteQuota = false
            var preserveAOVStagedFiles = false
            let speedEstimator = DownloadSpeedEstimator()
            defer {
                if isAOVCatalog && !preserveAOVStagedFiles {
                    resolvedURLs.forEach { try? FileManager.default.removeItem(at: $0) }
                }
            }

            for (index, entry) in entries.enumerated() {
                if Task.isCancelled { return }

                if case .catalog(let item) = entry, !isAOVCatalog, let localURL = ModStoreCache.shared.cachedFileURL(for: item) {
                    resolvedURLs.append(localURL)
                    if item.isProtectedNoExport {
                        protectedURLs.insert(localURL)
                    }
                    await MainActor.run {
                        self.downloadFraction = Double(index + 1) / Double(entries.count)
                        self.downloadByteSummary = TotoroxProgressFormatter.formatBytesPair(
                            completed: entry.fileSize,
                            total: entry.fileSize
                        )
                        self.downloadSpeedText = ""
                    }
                    continue
                }

                speedEstimator.reset()
                let knownItemTotal = entry.fileSize > 0 ? entry.fileSize : 0
                await MainActor.run {
                    self.downloadTitle = activeLanguage.text(
                        "modstore.downloading_item",
                        index + 1,
                        entries.count,
                        entry.displayName
                    )
                    if knownItemTotal > 0 {
                        self.downloadFraction = Double(index) / Double(entries.count)
                        self.downloadByteSummary = TotoroxProgressFormatter.formatBytesPair(
                            completed: 0,
                            total: knownItemTotal
                        )
                    } else {
                        self.downloadFraction = nil
                        self.downloadByteSummary = ""
                    }
                    self.downloadSpeedText = ""
                }

                let totalCount = entries.count
                let itemIndex = index

                let skipGate: Bool = {
                    if isAOVCatalog { return true }
                    if case .catalog(let item) = entry {
                        return item.isPurchasedActive || item.resolvedPriceVnd > 0
                    }
                    return true
                }()

                let verifiedGateID: String?
                if skipGate {
                    verifiedGateID = nil
                } else {
                    do {
                        verifiedGateID = try await CatalogLinkGateManager.shared.requireVerifiedGate(
                            action: .modDownload,
                            featureTitle: entry.displayName,
                            accentColor: accentColor
                        )
                    } catch CatalogGateError.cancelled {
                        guard !Task.isCancelled else { return }
                        await MainActor.run {
                            self.finishDownloadFlow()
                        }
                        return
                    } catch {
                        guard !Task.isCancelled else { return }
                        await MainActor.run {
                            self.finishDownloadFlow()
                            self.presentDownloadFailure(
                                entries: entries,
                                failedEntry: entry,
                                destination: destination,
                                message: error.localizedDescription
                            )
                        }
                        return
                    }
                }

                guard !Task.isCancelled else { return }
                let progressHandler: @Sendable (Int64, Int64) -> Void = { completed, expected in
                    let effectiveTotal = expected > 0 ? expected : knownItemTotal
                    let overallPct: Double?
                    if effectiveTotal > 0 {
                        let itemPct = min(max(Double(completed) / Double(effectiveTotal), 0.0), 1.0)
                        overallPct = (Double(itemIndex) + itemPct) / Double(max(1, totalCount))
                    } else {
                        overallPct = nil
                    }
                    let summary = TotoroxProgressFormatter.formatBytesPair(
                        completed: completed,
                        total: effectiveTotal
                    )
                    let rate = speedEstimator.sample(totalBytes: completed)
                    let speedText = TotoroxProgressFormatter.formatSpeed(rate)
                    Task { @MainActor in
                        guard self.isDownloading else { return }
                        self.downloadFraction = overallPct
                        self.downloadByteSummary = summary
                        self.downloadSpeedText = speedText
                    }
                }

                let downloadResult: Result<URL, APIServiceError>
                switch entry {
                case .catalog(let item):
                    downloadResult = await APIService.shared.downloadModFile(
                        modId: item.id,
                        fileName: resolvedDownloadFileName(for: item),
                        expectedBytes: item.fileSize,
                        token: license.authToken,
                        hwid: license.deviceIdentifier,
                        gateID: verifiedGateID,
                        onProgress: progressHandler
                    )
                case .custom(let customItem):
                    downloadResult = await APIService.shared.downloadCustomSkinPurchase(
                        purchaseID: customItem.id,
                        fileName: customItem.exportFileName,
                        expectedBytes: customItem.fileSize,
                        token: license.authToken,
                        hwid: license.deviceIdentifier,
                        onProgress: progressHandler
                    )
                }

                if Task.isCancelled {
                    if case .success(let stagedURL) = downloadResult, isAOVCatalog {
                        try? FileManager.default.removeItem(at: stagedURL)
                    }
                    return
                }

                switch downloadResult {
                case .success(let stagedURL):
                    switch entry {
                    case .catalog(let item):
                        if isAOVCatalog {
                            didConsumeRemoteQuota = true
                            do {
                                let finalURL: URL = try await Task.detached(priority: .userInitiated) {
                                    try ModStoreCache.shared.validateDownloadedFile(at: stagedURL, for: item)
                                    if item.isProtectedNoExport {
                                        ModStoreCache.shared.registerProtectedSHA256(item.sha256)
                                        return try ModStoreCache.shared.moveStagedFileToProtectedVault(from: stagedURL)
                                    }
                                    return stagedURL
                                }.value
                                if item.isProtectedNoExport {
                                    protectedURLs.insert(finalURL)
                                }
                                resolvedURLs.append(finalURL)
                            } catch {
                                try? FileManager.default.removeItem(at: stagedURL)
                                Task { await LicenseManager.shared.refresh() }
                                await MainActor.run {
                                    self.finishDownloadFlow()
                                    self.presentDownloadFailure(
                                        entries: entries,
                                        failedEntry: entry,
                                        destination: destination,
                                        message: error.localizedDescription
                                    )
                                }
                                return
                            }
                            await MainActor.run {
                                if let idx = self.mods.firstIndex(where: { $0.id == item.id }) {
                                    self.mods[idx].downloadCount += 1
                                }
                            }
                        } else {
                            do {
                                let cachedURL = try await Task.detached(priority: .userInitiated) {
                                    try ModStoreCache.shared.storeDownloadedFile(from: stagedURL, for: item)
                                }.value
                                resolvedURLs.append(cachedURL)
                                if item.isProtectedNoExport {
                                    protectedURLs.insert(cachedURL)
                                }
                                didConsumeRemoteQuota = true
                                await MainActor.run {
                                    if let idx = self.mods.firstIndex(where: { $0.id == item.id }) {
                                        self.mods[idx].downloadCount += 1
                                    }
                                    self.refreshCachedState()
                                }
                            } catch {
                                if didConsumeRemoteQuota {
                                    Task { await LicenseManager.shared.refresh() }
                                }
                                await MainActor.run {
                                    self.finishDownloadFlow()
                                    self.presentDownloadFailure(
                                        entries: entries,
                                        failedEntry: entry,
                                        destination: destination,
                                        message: error.localizedDescription
                                    )
                                }
                                return
                            }
                        }
                    case .custom(let customItem):
                        didConsumeRemoteQuota = true
                        var verifiedURL = stagedURL
                        do {
                            do {
                                let urlToCheck = verifiedURL
                                let isToto = customItem.isTotoPackage
                                let expectedSHA = customItem.sha256
                                try await Task.detached(priority: .userInitiated) {
                                    try ModStoreCache.shared.validateDownloadedArchive(
                                        at: urlToCheck,
                                        isToto: isToto,
                                        expectedSHA256: expectedSHA
                                    )
                                }.value
                            } catch let firstError as ModStoreCacheError {
                                // Server may have auto-rebuilt this owned custom skin after an engine/Resources update.
                                // Re-fetch the authoritative purchase metadata once and re-verify the downloaded file.
                                let freshResult = await APIService.shared.fetchCustomSkinPurchases(
                                    token: license.authToken,
                                    hwid: license.deviceIdentifier
                                )
                                guard case .success(let freshPurchases) = freshResult else {
                                    throw firstError
                                }
                                await MainActor.run {
                                    self.customPurchases = freshPurchases
                                }
                                guard let refreshedItem = freshPurchases.first(where: { $0.id == customItem.id }) else {
                                    throw firstError
                                }
                                // Keep staged filename extension aligned if rebuild switched format (.zip <-> .toto).
                                let expectedExt = refreshedItem.isTotoPackage ? "toto" : "zip"
                                if verifiedURL.pathExtension.lowercased() != expectedExt {
                                    let renamedURL = verifiedURL
                                        .deletingPathExtension()
                                        .appendingPathExtension(expectedExt)
                                    try? FileManager.default.removeItem(at: renamedURL)
                                    if (try? FileManager.default.moveItem(at: verifiedURL, to: renamedURL)) != nil {
                                        verifiedURL = renamedURL
                                    }
                                }
                                let urlToRecheck = verifiedURL
                                let refreshedIsToto = refreshedItem.isTotoPackage
                                let refreshedSHA = refreshedItem.sha256
                                try await Task.detached(priority: .userInitiated) {
                                    try ModStoreCache.shared.validateDownloadedArchive(
                                        at: urlToRecheck,
                                        isToto: refreshedIsToto,
                                        expectedSHA256: refreshedSHA
                                    )
                                }.value
                            }
                            resolvedURLs.append(verifiedURL)
                        } catch {
                            try? FileManager.default.removeItem(at: verifiedURL)
                            try? FileManager.default.removeItem(at: stagedURL)
                            Task { await LicenseManager.shared.refresh() }
                            await MainActor.run {
                                self.finishDownloadFlow()
                                self.presentDownloadFailure(
                                    entries: entries,
                                    failedEntry: entry,
                                    destination: destination,
                                    message: error.localizedDescription
                                )
                            }
                            return
                        }
                    }

                case .failure(let error):
                    Task { await LicenseManager.shared.refresh() }
                    await MainActor.run {
                        let wasCancelled = Task.isCancelled
                        self.finishDownloadFlow()
                        if !wasCancelled {
                            self.presentDownloadFailure(
                                entries: entries,
                                failedEntry: entry,
                                destination: destination,
                                message: error.localizedDescription
                            )
                        }
                    }
                    return
                }
            }

            if didConsumeRemoteQuota {
                // Refresh user profile/quota asynchronously so navigation to Merge/Overwrite never stalls.
                Task { await LicenseManager.shared.refresh() }
            }
            guard !Task.isCancelled else { return }

            if isAOVCatalog {
                preserveAOVStagedFiles = true
            }
            await MainActor.run {
                self.finishDownloadFlow()
                self.selectedIDs.removeAll()
                switch destination {
                case .download:
                    if let first = resolvedURLs.first {
                        self.pendingDownloadedFileURL = first
                        self.pendingDownloadedIsProtected = anyProtected
                        self.overwriteDownloadedFile = false
                        self.downloadedMod = DownloadedCatalogMod(
                            url: first,
                            name: self.resolvedDisplayName(for: entries[0]),
                            isSuccess: true,
                            errorMessage: nil,
                            retryEntries: entries,
                            retryDestination: destination,
                            isProtectedNoExport: anyProtected
                        )
                    }
                case .overwrite:
                    if let first = resolvedURLs.first {
                        AppNavigationCoordinator.shared.navigateToOverwrite(
                            patchURL: first,
                            bundleID: self.config.targetBundleID,
                            deletePatchAfterUse: self.isAOVCatalog,
                            isProtected: anyProtected
                        )
                    }
                case .merge:
                    AppNavigationCoordinator.shared.navigateToMerge(
                        modURLs: resolvedURLs,
                        protectedURLs: protectedURLs,
                        deleteSourceAfterCopy: self.isAOVCatalog
                    )
                case .share:
                    if !anyProtected, !resolvedURLs.isEmpty {
                        self.activeShareItem = ModShareItem(urls: resolvedURLs)
                    }
                }
            }
        }
        activeDownloadTask = task
    }

    @MainActor
    private func finishDownloadFlow() {
        isDownloading = false
        activeDownloadTask = nil
        downloadTitle = ""
        downloadByteSummary = ""
        downloadSpeedText = ""
        downloadFraction = nil
    }

    @MainActor
    private func cleanupActiveShareFile() {
        activeShareItem = nil
    }

    @MainActor
    private func presentDownloadFailure(
        entries: [ModStoreDownloadEntry],
        failedEntry: ModStoreDownloadEntry,
        destination: ModDestinationAction,
        message: String
    ) {
        pendingDownloadedFileURL = nil
        pendingDownloadedIsProtected = false
        overwriteDownloadedFile = false
        downloadedMod = DownloadedCatalogMod(
            url: nil,
            name: resolvedDisplayName(for: failedEntry),
            isSuccess: false,
            errorMessage: message,
            retryEntries: entries,
            retryDestination: destination,
            isProtectedNoExport: entries.contains(where: \.isProtectedNoExport)
        )
    }

    @MainActor
    private func dismissDownloadResult(overwrite: Bool) {
        overwriteDownloadedFile = overwrite
        downloadedMod = nil
        finishDownloadedFile()
    }

    @MainActor
    private func finishDownloadedFile() {
        guard let url = pendingDownloadedFileURL else { return }
        let isProtected = pendingDownloadedIsProtected
        pendingDownloadedFileURL = nil
        pendingDownloadedIsProtected = false
        if overwriteDownloadedFile {
            AppNavigationCoordinator.shared.navigateToOverwrite(
                patchURL: url,
                bundleID: config.targetBundleID,
                deletePatchAfterUse: isAOVCatalog,
                isProtected: isProtected
            )
        } else if isAOVCatalog {
            try? FileManager.default.removeItem(at: url)
            MergeWorkspaceStore.cleanupStagedDirectoryIfNeeded(for: url)
        }
        overwriteDownloadedFile = false
    }
}

private struct ModPurchaseConfirmDialogCard: View {
    let request: PendingModPurchase
    let onConfirm: () -> Void
    let onCancel: () -> Void
    @Environment(\.appLanguage) private var language

    private var storageNoticeText: String {
        let daySet = Set(request.items.map(\.resolvedStorageDays))
        if request.customItems.isEmpty, daySet.count == 1, let days = daySet.first, days != 3 {
            return days == 0
                ? language.text("modstore.detail.storage_permanent")
                : language.text("modstore.detail.storage_days_fmt", Int64(days))
        }
        return language.text("modstore.purchase.storage_notice")
    }

    var body: some View {
        let total = request.totalPriceVnd
        TotoroxDialogCard(
            icon: "bag.fill",
            tone: .mint,
            title: language.text("modstore.purchase.confirm_title"),
            message: storageNoticeText,
            highlightText: language.text(
                "modstore.purchase.total_summary_fmt",
                Int64(request.totalCount),
                TotoroxCurrency.formatVND(total)
            ),
            primaryAction: TotoroxDialogAction(title: language.text("modstore.purchase.confirm_action")) {
                onConfirm()
            },
            secondaryAction: TotoroxDialogAction(title: language.text("common.cancel")) {
                onCancel()
            },
            onDismiss: onCancel
        )
    }
}

private struct CatalogDownloadResultCard: View {
    let item: DownloadedCatalogMod
    let onOverwrite: () -> Void
    var onMerge: (() -> Void)? = nil
    let onShare: () -> Void
    let onRetry: () -> Void
    let onClose: () -> Void

    @Environment(\.appLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .headline) private var titleSize: CGFloat = 19.5
    @ScaledMetric(relativeTo: .subheadline) private var fileNameSize: CGFloat = 14

    private var isDark: Bool { colorScheme == .dark }
    private var statusColor: Color {
        item.isSuccess
            ? TotoroxTheme.mintAccent
            : Color(red: 0.90, green: 0.24, blue: 0.25)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Tầng 1: Tích V xanh / Tích X đỏ + Trạng thái + Nút đóng góc phải
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(statusColor.opacity(isDark ? 0.22 : 0.14))
                        .frame(width: 36, height: 36)
                    Circle()
                        .strokeBorder(statusColor.opacity(0.26), lineWidth: 1)
                        .frame(width: 36, height: 36)
                    Image(systemName: item.isSuccess ? "checkmark" : "xmark")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(statusColor)
                }
                .accessibilityHidden(true)

                Text(language.text(item.isSuccess ? "modstore.download_complete" : "modstore.download_failed"))
                    .font(.system(size: titleSize, weight: .bold, design: .rounded))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .accessibilityAddTraits(.isHeader)

                Spacer(minLength: 6)

                Button {
                    TotoroxHaptics.lightTap()
                    onClose()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.65))
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(TotoroxPressScaleStyle())
                .accessibilityLabel(language.text("common.close"))
            }

            // Tầng 2: Tên file (kèm lý do ngắn nếu tải lỗi)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 9) {
                    Image(systemName: "doc.zipper")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(statusColor)
                    Text(item.name)
                        .font(.system(size: fileNameSize, weight: .semibold))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(TotoroxTheme.searchBackground)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(TotoroxTheme.cardBorderColor, lineWidth: 0.8)
                )

                if !item.isSuccess, let errorMessage = item.errorMessage, !errorMessage.isEmpty {
                    Text(errorMessage)
                        .font(.system(size: 12.5))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                        .multilineTextAlignment(.leading)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 2)
                }
            }

            // Tầng 3: Đè file & Lưu/Chia sẻ (hoặc Đóng & Thử tải lại)
            actionRow
        }
        .padding(18)
        .background(TotoroxTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(statusColor.opacity(isDark ? 0.34 : 0.22), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(isDark ? 0.50 : 0.16), radius: 24, x: 0, y: 10)
        .onAppear {
            if item.isSuccess {
                TotoroxHaptics.success()
            } else {
                TotoroxHaptics.error()
            }
        }
    }

    @ViewBuilder
    private var actionRow: some View {
        if item.isSuccess {
            if item.isProtectedNoExport {
                HStack(spacing: 10) {
                    if let onMerge {
                        secondaryPill(
                            title: language.text("modstore.action.send_to_merge_short"),
                            icon: "square.stack.3d.up.fill",
                            fixedLabel: true,
                            action: onMerge
                        )
                    } else {
                        secondaryPill(
                            title: language.text("common.close"),
                            icon: nil,
                            fixedLabel: true,
                            action: onClose
                        )
                    }
                    primaryPill(
                        title: language.text("modstore.action.overwrite_short"),
                        icon: "bolt.fill",
                        fixedLabel: true,
                        action: onOverwrite
                    )
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        secondaryPill(
                            title: language.text("modstore.action.save_share"),
                            icon: "square.and.arrow.up",
                            fixedLabel: true,
                            action: onShare
                        )
                        primaryPill(
                            title: language.text("modstore.action.overwrite_short"),
                            icon: "bolt.fill",
                            fixedLabel: true,
                            action: onOverwrite
                        )
                    }

                    VStack(spacing: 10) {
                        primaryPill(
                            title: language.text("modstore.action.overwrite_short"),
                            icon: "bolt.fill",
                            fixedLabel: false,
                            action: onOverwrite
                        )
                        secondaryPill(
                            title: language.text("modstore.action.save_share"),
                            icon: "square.and.arrow.up",
                            fixedLabel: false,
                            action: onShare
                        )
                    }
                }
            }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    secondaryPill(
                        title: language.text("common.close"),
                        icon: nil,
                        fixedLabel: true,
                        action: onClose
                    )
                    primaryPill(
                        title: language.text("modstore.retry"),
                        icon: "arrow.clockwise",
                        fixedLabel: true,
                        action: onRetry
                    )
                }

                VStack(spacing: 10) {
                    primaryPill(
                        title: language.text("modstore.retry"),
                        icon: "arrow.clockwise",
                        fixedLabel: false,
                        action: onRetry
                    )
                    secondaryPill(
                        title: language.text("common.close"),
                        icon: nil,
                        fixedLabel: false,
                        action: onClose
                    )
                }
            }
        }
    }

    private func primaryPill(
        title: String,
        icon: String?,
        fixedLabel: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            TotoroxHaptics.lightTap()
            action()
        } label: {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 13.5, weight: .bold))
                }
                Text(title)
                    .font(.system(size: 14.5, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: fixedLabel, vertical: false)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .background(TotoroxTheme.mintAccent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: TotoroxTheme.mintAccent.opacity(0.24), radius: 6, x: 0, y: 3)
        }
        .buttonStyle(TotoroxPressScaleStyle())
    }

    private func secondaryPill(
        title: String,
        icon: String?,
        fixedLabel: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            TotoroxHaptics.lightTap()
            action()
        } label: {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 13.5, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 14.5, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: fixedLabel, vertical: false)
            }
            .foregroundStyle(TotoroxTheme.textPrimary)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .background(TotoroxTheme.searchBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(TotoroxTheme.cardBorderColor, lineWidth: 0.8)
            )
        }
        .buttonStyle(TotoroxPressScaleStyle())
    }
}

// MARK: - Header Banner Card

private struct ModStoreHeaderCard: View {
    @Environment(\.appLanguage) private var language
    let title: String
    let iconName: String
    let palette: CatalogScreenPalette
    let totalCount: Int
    let cachedCount: Int

    private var summarySubtitle: String {
        let totalText = language.text("modstore.badge.total_mods", totalCount)
        guard cachedCount > 0 else { return totalText }
        let cachedText = language.text("modstore.badge.cached_count", cachedCount)
        return "\(totalText) · \(cachedText)"
    }

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(0.18))
                    .frame(width: 34, height: 34)
                Image(systemName: iconName)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
            }
            .accessibilityHidden(true)

            Text(title)
                .font(.system(size: 15.5, weight: .heavy))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.85)

            Spacer(minLength: 6)

            Text(summarySubtitle)
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(.white.opacity(0.92))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Color.black.opacity(0.18), in: Capsule())
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity)
        .background(palette.primaryButtonGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.8)
        )
        .shadow(color: palette.accent(isDark: false).opacity(0.18), radius: 6, y: 2)
    }
}

// MARK: - Individual Mod Row Card

private struct ModStoreItemRow: View {
    @Environment(\.appLanguage) private var language

    let item: ModCatalogItem
    let isAOVCatalog: Bool
    var showCategoryBadge: Bool = false
    let palette: CatalogScreenPalette
    let isDark: Bool
    let isSelected: Bool
    let isCached: Bool
    let isInCart: Bool
    let isDisabled: Bool
    let onToggleSelect: () -> Void
    let onOpenDetail: () -> Void
    let onToggleCart: () -> Void
    let onDownload: () -> Void
    let onQuickOverwrite: () -> Void
    let onQuickMerge: () -> Void
    let onQuickShare: () -> Void
    let onDeleteCached: () -> Void

    private var accentColor: Color { palette.accent(isDark: isDark) }
    private var primaryTextColor: Color { palette.cardTextPrimary(isDark: isDark) }
    private var secondaryTextColor: Color { palette.cardTextSecondary(isDark: isDark) }
    private var innerSurfaceColor: Color { palette.cardInnerSurface(isDark: isDark) }

    private var heroSkinSubtitle: String? {
        let hero = item.heroName.trimmingCharacters(in: .whitespacesAndNewlines)
        let skin = item.skinName.trimmingCharacters(in: .whitespacesAndNewlines)
        let combined = [hero, skin].filter { !$0.isEmpty }.joined(separator: " • ")
        guard !combined.isEmpty else { return nil }
        if combined.caseInsensitiveCompare(item.name) == .orderedSame {
            return nil
        }
        return combined
    }

    private var categoryBadgeTitle: String {
        switch item.rawCategoryKey {
        case "button":
            return language.text("modstore.category.button")
        case "bundle":
            return language.text("modstore.category.bundle")
        case "cam_xa":
            return "Cam xa"
        case "mod_map":
            return "Mod Map"
        case "fix_lag":
            return "Fix Lag"
        case "da_sac":
            return "Đa sắc"
        case "file_tong_hop":
            return "File Tổng Hợp"
        case "hok_skin":
            return "Skin HoK"
        case "pubg_skin":
            return "PUBG Skin"
        case "pubg_fix_lag":
            return "PUBG Fix Lag"
        case "ff_skin":
            return "FF Skin"
        case "ff_fix_lag":
            return "FF Fix Lag"
        case "skin", "":
            return language.text("modstore.category.skin")
        default:
            return item.category.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    private var avatarSymbolOrInitial: (symbol: String?, initial: String) {
        switch item.normalizedCategory {
        case "button":
            return ("gamecontroller.fill", "")
        case "bundle":
            return ("square.stack.3d.up.fill", "")
        default:
            let source = item.skinName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? item.name.trimmingCharacters(in: .whitespacesAndNewlines)
                : item.skinName.trimmingCharacters(in: .whitespacesAndNewlines)
            let first = source.first.map { String($0).uppercased() } ?? "S"
            return (nil, first)
        }
    }

    private static let sharedByteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    @ViewBuilder
    private var compactStatusPill: some View {
        if item.isPurchasedActive {
            HStack(spacing: 3.5) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 10, weight: .bold))
                Text(language.text("modstore.purchased_badge"))
                    .font(.system(size: 11, weight: .bold))
                    .lineLimit(1)
            }
            .foregroundStyle(TotoroxTheme.mintAccent)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(TotoroxTheme.mintAccent.opacity(0.14), in: Capsule())
            .fixedSize(horizontal: true, vertical: false)
        } else if item.resolvedPriceVnd > 0 {
            Text(TotoroxCurrency.formatVND(item.resolvedPriceVnd))
                .font(.system(size: 11.5, weight: .heavy, design: .monospaced))
                .lineLimit(1)
                .foregroundStyle(accentColor)
                .padding(.horizontal, 8.5)
                .padding(.vertical, 4)
                .background(accentColor.opacity(0.14), in: Capsule())
                .fixedSize(horizontal: true, vertical: false)
        } else {
            Text(language.text("feature.unlock.free"))
                .font(.system(size: 11, weight: .bold))
                .lineLimit(1)
                .foregroundStyle(TotoroxTheme.mintAccent)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(TotoroxTheme.mintAccent.opacity(0.14), in: Capsule())
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    @ViewBuilder
    private var cleanModRowContent: some View {
        let verText = "v\(item.displayVersion)"
        let sizeText = Self.sharedByteFormatter.string(fromByteCount: item.fileSize)

        HStack(alignment: .center, spacing: 11) {
            if item.resolvedSkinIconURL != nil {
                avatarBadge(size: 54, cornerRadius: 12)
            }

            VStack(alignment: .leading, spacing: 6) {
                Button {
                    TotoroxHaptics.lightTap()
                    onOpenDetail()
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.name)
                            .font(.system(size: 14.5, weight: .bold))
                            .foregroundStyle(primaryTextColor)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)

                        HStack(spacing: 6) {
                            if showCategoryBadge {
                                Text(categoryBadgeTitle)
                                    .font(.system(size: 10, weight: .bold))
                                    .lineLimit(1)
                                    .foregroundStyle(accentColor)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(accentColor.opacity(0.14), in: Capsule())
                                    .fixedSize(horizontal: true, vertical: false)
                            }

                            Text("\(verText) · \(sizeText)")
                                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(secondaryTextColor)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(TotoroxPressScaleStyle(scale: 0.985))
                .disabled(isDisabled)

                HStack(spacing: 6) {
                    compactStatusPill

                    Spacer(minLength: 4)

                    Button {
                        TotoroxHaptics.lightTap()
                        onOpenDetail()
                    } label: {
                        HStack(spacing: 3.5) {
                            Image(systemName: "info.circle")
                                .font(.system(size: 11, weight: .semibold))
                            Text(language.text("modstore.action.detail_short"))
                                .font(.system(size: 11, weight: .bold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 8.5)
                        .frame(height: 36)
                        .background(accentColor.opacity(0.12), in: Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(accentColor.opacity(0.28), lineWidth: 0.8)
                        )
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                    .disabled(isDisabled)
                    .accessibilityLabel(language.text("modstore.detail.title"))

                    Button {
                        onToggleSelect()
                    } label: {
                        HStack(spacing: 3.5) {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 12.5, weight: .bold))
                            Text(language.text(isSelected ? "modstore.action.selected_short" : "modstore.action.quick_select_short"))
                                .font(.system(size: 11, weight: .bold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(isSelected ? .white : primaryTextColor)
                        .padding(.horizontal, 8.5)
                        .frame(height: 36)
                        .background {
                            if isSelected {
                                palette.primaryButtonGradient
                            } else {
                                Color.primary.opacity(isDark ? 0.10 : 0.06)
                            }
                        }
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    isSelected ? Color.white.opacity(0.22) : secondaryTextColor.opacity(0.24),
                                    lineWidth: 0.8
                                )
                        )
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                    .disabled(isDisabled)
                    .accessibilityLabel(language.text("modstore.action.quick_select_a11y"))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var aovSkinInformation: some View {
        HStack(alignment: .center, spacing: 12) {
            avatarBadge(size: 68, cornerRadius: 14)

            VStack(alignment: .leading, spacing: 6) {
                Text(item.name)
                    .font(.system(size: 15.5, weight: .bold))
                    .foregroundStyle(primaryTextColor)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity, alignment: .leading)

                HStack(alignment: .center, spacing: 5) {
                    aovHeaderPriceOrStatusPill
                        .fixedSize(horizontal: true, vertical: false)

                    Text(Self.sharedByteFormatter.string(fromByteCount: item.fileSize))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .skinCardPillSurface(.neutral(secondaryText: secondaryTextColor), accent: accentColor, isDark: isDark)
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .fixedSize(horizontal: true, vertical: false)

                    if item.isProtectedNoExport {
                        Image(systemName: "shield.lefthalf.filled")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color.orange)
                    }
                    if item.resolvedPreviewVideoURL != nil {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Color.red)
                    }

                    Spacer(minLength: 0)
                }

                HStack(spacing: 5) {
                    Text("v\(item.displayVersion)")
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .skinCardPillSurface(.version, accent: accentColor, isDark: isDark)
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .fixedSize(horizontal: true, vertical: false)

                    HStack(spacing: 3) {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 10, weight: .bold))
                        Text("\(item.resolvedPurchaseCount)")
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .skinCardPillSurface(.neutral(secondaryText: secondaryTextColor), accent: accentColor, isDark: isDark)
                    .fixedSize(horizontal: true, vertical: false)

                    Spacer(minLength: 4)

                    aovActionButtons
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var aovHeaderPriceOrStatusPill: some View {
        if item.isTierLocked {
            HStack(spacing: 3) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 9.5, weight: .bold))
                Text(language.text("modstore.tier.3s_badge"))
                    .font(.system(size: 10.5, weight: .bold))
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .skinCardPillSurface(.tierLocked, accent: accentColor, isDark: isDark)
        } else if item.isPurchasedActive {
            HStack(spacing: 3) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 9.5, weight: .bold))
                Text(language.text("modstore.purchased_badge"))
                    .font(.system(size: 10.5, weight: .bold))
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .skinCardPillSurface(.purchased, accent: accentColor, isDark: isDark)
        } else {
            let price = item.resolvedPriceVnd
            Text(price == 0 ? language.text("feature.unlock.free") : TotoroxCurrency.formatVND(price))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .skinCardPillSurface(.price, accent: accentColor, isDark: isDark)
                .font(.system(size: 11, weight: .heavy, design: .monospaced))
        }
    }

    @ViewBuilder
    private var aovActionButtons: some View {
        if item.isTierLocked {
            aovPrimaryButton(
                title: language.text("modstore.tier.locked_action"),
                symbol: "lock.fill",
                action: onDownload
            )
        } else if !item.isPurchasedActive && item.resolvedPriceVnd > 0 {
            HStack(spacing: 5) {
                Button {
                    TotoroxHaptics.lightTap()
                    onToggleCart()
                } label: {
                    Image(systemName: isInCart ? "checkmark.circle.fill" : "cart.badge.plus")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(isInCart ? .white : accentColor)
                        .frame(width: 32, height: 32)
                        .background(
                            isInCart
                                ? AnyShapeStyle(palette.primaryButtonGradient)
                                : AnyShapeStyle(innerSurfaceColor)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(accentColor.opacity(0.35), lineWidth: 0.9)
                        )
                        .frame(minWidth: 34, minHeight: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(TotoroxPressScaleStyle())
                .disabled(isDisabled)
                .accessibilityLabel(language.text("modstore.cart.button"))

                aovPrimaryButton(
                    title: language.text("modstore.action.buy_short"),
                    symbol: "bag.fill",
                    action: onDownload
                )
            }
        } else {
            aovPrimaryButton(
                title: language.text("modstore.action.download_short"),
                symbol: "arrow.down.to.line",
                action: onDownload
            )
        }
    }

    var body: some View {
        Group {
            if isAOVCatalog {
                aovSkinInformation
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard !isDisabled else { return }
                        TotoroxHaptics.lightTap()
                        onOpenDetail()
                    }
            } else {
                cleanModRowContent
            }
        }
        .padding(14)
        .modifier(
            AnimatedSkinCardFrame(
                effect: isAOVCatalog ? SkinFrameEffect.resolve(for: item) : .standard,
                baseFill: isSelected && !isAOVCatalog
                    ? accentColor.opacity(0.12)
                    : (isAOVCatalog ? palette.opaqueCardFill(isDark: isDark) : innerSurfaceColor),
                baseStroke: isSelected && !isAOVCatalog
                    ? accentColor.opacity(0.55)
                    : (isAOVCatalog ? accentColor.opacity(0.28) : (isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.05))),
                baseStrokeWidth: isSelected && !isAOVCatalog ? 1.3 : (isAOVCatalog ? 1.0 : 0.7),
                cornerRadius: 18,
                isDark: isDark
            )
        )
    }

    private func aovPrimaryButton(
        title: String,
        symbol: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 3.5) {
                Image(systemName: symbol)
                    .font(.system(size: 10.5, weight: .bold))
                Text(title)
                    .font(.system(size: 11, weight: .bold))
                    .lineLimit(1)
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 9)
            .frame(height: 32)
            .background(palette.primaryButtonGradient)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color.white.opacity(0.24), lineWidth: 0.8)
            )
            .shadow(color: accentColor.opacity(0.24), radius: 4, y: 2)
            .frame(minHeight: 36)
            .contentShape(Rectangle())
        }
        .fixedSize(horizontal: true, vertical: false)
        .buttonStyle(TotoroxPressScaleStyle())
        .disabled(isDisabled)
    }

    private func aovSecondaryButton(
        title: String,
        symbol: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 12.5, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .foregroundStyle(accentColor)
                .frame(maxWidth: .infinity)
                .frame(height: 42)
                .background(innerSurfaceColor)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(accentColor.opacity(0.35), lineWidth: 1)
                )
        }
        .buttonStyle(TotoroxPressScaleStyle())
        .disabled(isDisabled)
    }

    private func avatarBadge(size: CGFloat = 46, cornerRadius: CGFloat = 12) -> some View {
        let info = avatarSymbolOrInitial
        return ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(accentColor.opacity(0.15))
                .frame(width: size, height: size)

            if let iconURL = item.resolvedSkinIconURL {
                CachedRemoteImage(url: iconURL) {
                    fallbackAvatar(info: info)
                }
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            } else {
                fallbackAvatar(info: info)
                    .frame(width: size, height: size)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(isDark ? 0.28 : 0.84), lineWidth: 0.8)
        )
    }

    @ViewBuilder
    private func fallbackAvatar(info: (symbol: String?, initial: String)) -> some View {
        VStack(spacing: 1) {
            if let symbol = info.symbol {
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(accentColor)
            } else {
                Text(info.initial)
                    .font(.system(size: item.heroID != nil ? 16 : 19, weight: .bold, design: .rounded))
                    .foregroundStyle(accentColor)
            }
        }
    }
}

// MARK: - Skin Card Pill High-Contrast Surface

private enum SkinCardPillKind {
    case neutral(secondaryText: Color)
    case version
    case price
    case tierLocked
    case purchased
    case tierBadge(SkinFrameEffect)

    func colors(accent: Color, isDark: Bool) -> (fg: Color, bg: Color, border: Color) {
        let lightSurface = Color.white.opacity(0.95)
        switch self {
        case .neutral(let secondaryText):
            if isDark {
                return (
                    Color(red: 0.88, green: 0.91, blue: 0.96),
                    Color(red: 0.11, green: 0.125, blue: 0.175).opacity(0.92),
                    Color.white.opacity(0.14)
                )
            }
            return (secondaryText, lightSurface, Color.black.opacity(0.12))

        case .version:
            if isDark {
                return (
                    Color(red: 0.95, green: 0.96, blue: 0.99),
                    Color(red: 0.11, green: 0.125, blue: 0.175).opacity(0.92),
                    accent.opacity(0.42)
                )
            }
            return (accent, lightSurface, accent.opacity(0.36))

        case .price:
            if isDark {
                return (
                    Color(red: 1.00, green: 0.64, blue: 0.58),
                    Color(red: 0.22, green: 0.09, blue: 0.11).opacity(0.94),
                    accent.opacity(0.45)
                )
            }
            return (accent, lightSurface, accent.opacity(0.42))

        case .tierLocked:
            if isDark {
                return (
                    Color(red: 1.00, green: 0.74, blue: 0.34),
                    Color(red: 0.22, green: 0.14, blue: 0.06).opacity(0.94),
                    Color.orange.opacity(0.45)
                )
            }
            let lightAmber = Color(red: 0.72, green: 0.36, blue: 0.02)
            return (lightAmber, lightSurface, lightAmber.opacity(0.42))

        case .purchased:
            if isDark {
                return (
                    Color(red: 0.40, green: 0.94, blue: 0.80),
                    Color(red: 0.07, green: 0.20, blue: 0.18).opacity(0.94),
                    TotoroxTheme.mintAccent.opacity(0.45)
                )
            }
            let lightMint = Color(red: 0.04, green: 0.48, blue: 0.38)
            return (lightMint, lightSurface, lightMint.opacity(0.42))

        case .tierBadge(let effect):
            let fg: Color = {
                switch effect {
                case .tierEVO:
                    return isDark ? Color(red: 1.00, green: 0.54, blue: 0.42) : Color(red: 0.78, green: 0.08, blue: 0.10)
                case .tier3SPlus:
                    return isDark ? Color(red: 1.00, green: 0.62, blue: 0.78) : Color(red: 0.74, green: 0.10, blue: 0.38)
                case .tier3S:
                    return isDark ? Color(red: 0.54, green: 0.86, blue: 1.00) : Color(red: 0.18, green: 0.30, blue: 0.82)
                case .tier2S:
                    return isDark ? Color(red: 1.00, green: 0.84, blue: 0.36) : Color(red: 0.66, green: 0.36, blue: 0.02)
                case .standard:
                    return accent
                }
            }()
            let bg = isDark ? Color(red: 0.11, green: 0.125, blue: 0.175).opacity(0.92) : lightSurface
            return (fg, bg, fg.opacity(isDark ? 0.45 : 0.42))
        }
    }
}

private extension View {
    func skinCardPillSurface(_ kind: SkinCardPillKind, accent: Color, isDark: Bool) -> some View {
        let style = kind.colors(accent: accent, isDark: isDark)
        return self
            .background(style.bg, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(style.border, lineWidth: isDark ? 0.8 : 0.9)
            )
            .foregroundStyle(style.fg)
    }
}

// MARK: - Skin Tier Animated Sunlight & Water Ripple Frame (3S+, 3S, 2S)

enum SkinFrameEffect: String, CaseIterable {
    case tierEVO    = "evo"   // Lửa ngoài viền + Sóng tia nắng Đỏ - Hồng nâng cấp (duy nhất có chuyển động)
    case tier3SPlus = "3s+"   // Đỏ - Hồng (Tĩnh)
    case tier3S     = "3s"    // Tím - Xanh (Tĩnh)
    case tier2S     = "2s"    // Vàng - Cam (Tĩnh)
    case standard   = ""      // Không hiệu ứng

    static func resolve(for item: ModCatalogItem) -> SkinFrameEffect {
        resolve(forRaw: item.frameEffect)
    }

    static func resolve(forRaw rawEffect: String?) -> SkinFrameEffect {
        let raw = (rawEffect ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        switch raw {
        case "evo":
            return .tierEVO
        case "3s+", "sss+", "3s_plus", "sss_plus":
            return .tier3SPlus
        case "3s", "sss":
            return .tier3S
        case "2s", "ss":
            return .tier2S
        default:
            return .standard
        }
    }

    var rimColors: [Color] {
        switch self {
        case .tierEVO:
            return [
                Color(red: 0.54, green: 0.00, blue: 0.02),
                Color(red: 0.92, green: 0.08, blue: 0.14),
                Color(red: 1.00, green: 0.28, blue: 0.44),
                Color(red: 0.96, green: 0.14, blue: 0.06),
                Color(red: 0.54, green: 0.00, blue: 0.02)
            ]
        case .tier3SPlus:
            return [
                Color(red: 0.98, green: 0.16, blue: 0.26),
                Color(red: 1.00, green: 0.48, blue: 0.76),
                Color(red: 0.82, green: 0.08, blue: 0.26),
                Color(red: 1.00, green: 0.34, blue: 0.56),
                Color(red: 0.98, green: 0.16, blue: 0.26)
            ]
        case .tier3S:
            return [
                Color(red: 0.48, green: 0.24, blue: 1.00),
                Color(red: 0.20, green: 0.86, blue: 1.00),
                Color(red: 0.72, green: 0.36, blue: 1.00),
                Color(red: 0.24, green: 0.64, blue: 1.00),
                Color(red: 0.48, green: 0.24, blue: 1.00)
            ]
        case .tier2S:
            return [
                Color(red: 1.00, green: 0.80, blue: 0.14),
                Color(red: 1.00, green: 0.44, blue: 0.08),
                Color(red: 1.00, green: 0.94, blue: 0.48),
                Color(red: 0.96, green: 0.56, blue: 0.06),
                Color(red: 1.00, green: 0.80, blue: 0.14)
            ]
        case .standard:
            return []
        }
    }

    /// Màu sóng nước chủ đạo
    var wavePrimary: Color {
        switch self {
        case .tierEVO:    return Color(red: 0.98, green: 0.24, blue: 0.44)
        case .tier3SPlus: return Color(red: 0.98, green: 0.24, blue: 0.44)
        case .tier3S:     return Color(red: 0.34, green: 0.52, blue: 1.00)
        case .tier2S:     return Color(red: 1.00, green: 0.62, blue: 0.10)
        case .standard:   return .clear
        }
    }

    var waveSecondary: Color {
        switch self {
        case .tierEVO:    return Color(red: 1.00, green: 0.54, blue: 0.76)
        case .tier3SPlus: return Color(red: 1.00, green: 0.54, blue: 0.76)
        case .tier3S:     return Color(red: 0.18, green: 0.84, blue: 1.00)
        case .tier2S:     return Color(red: 1.00, green: 0.86, blue: 0.30)
        case .standard:   return .clear
        }
    }

    /// Màu ánh nắng chiếu xiên
    var sunRayColor: Color {
        switch self {
        case .tierEVO:    return Color(red: 1.00, green: 0.88, blue: 0.92)
        case .tier3SPlus: return Color(red: 1.00, green: 0.88, blue: 0.92)
        case .tier3S:     return Color(red: 0.82, green: 0.94, blue: 1.00)
        case .tier2S:     return Color(red: 1.00, green: 0.96, blue: 0.76)
        case .standard:   return .clear
        }
    }

    var glowColor: Color { wavePrimary }

    var spinSpeed: Double {
        switch self {
        case .tierEVO:    return 84
        case .tier3SPlus: return 0
        case .tier3S:     return 0
        case .tier2S:     return 0
        case .standard:   return 0
        }
    }
}

private struct AnimatedSkinCardFrame: ViewModifier {
    let effect: SkinFrameEffect
    let baseFill: Color
    let baseStroke: Color
    let baseStrokeWidth: CGFloat
    let cornerRadius: CGFloat
    let isDark: Bool

    func body(content: Content) -> some View {
        if effect == .standard {
            content
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(baseFill)
                        .shadow(color: Color.black.opacity(isDark ? 0.20 : 0.07), radius: 6, y: 3)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(baseStroke, lineWidth: baseStrokeWidth)
                )
        } else {
            // 2S/3S/3S+ tĩnh hoàn toàn; chỉ riêng EVO chạy hiệu ứng động nâng cấp.
            content
                .background(
                    AnimatedSkinCardBackdrop(
                        effect: effect,
                        baseFill: baseFill,
                        cornerRadius: cornerRadius,
                        isDark: isDark
                    )
                )
        }
    }
}

private struct AnimatedSkinCardBackdrop: View {
    let effect: SkinFrameEffect
    let baseFill: Color
    let cornerRadius: CGFloat
    let isDark: Bool

    var activity = EffectActivity()

    var body: some View {
        if effect == .tierEVO {
            ZStack {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(baseFill)
                    .shadow(
                        color: Color(red: 0.72, green: 0.02, blue: 0.04).opacity(isDark ? 0.44 : 0.26),
                        radius: 8,
                        x: 0,
                        y: 3
                    )

                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !activity.shouldAnimate)) { context in
                    let t = activity.reduceMotion ? 0.8 : context.date.timeIntervalSinceReferenceDate
                    let angle = (t * effect.spinSpeed).truncatingRemainder(dividingBy: 360.0)

                    ZStack {
                        OuterCardFireAuraView(
                            cornerRadius: cornerRadius,
                            time: t,
                            isDark: isDark
                        )
                        .padding(-14)

                        // Light Mode: mask fire aura inside card bounds so flames blaze outward while title/pills sit on clean white + waves.
                        if !isDark {
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .fill(baseFill)
                        }

                        SunlightWaterRippleBackground(
                            effect: .tierEVO,
                            time: t,
                            isDark: isDark,
                            enhancedEVO: true
                        )
                        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))

                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(
                                AngularGradient(
                                    gradient: Gradient(colors: effect.rimColors),
                                    center: .center,
                                    angle: .degrees(angle)
                                ),
                                lineWidth: 2.4
                            )
                    }
                }
            }
            .allowsHitTesting(false)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(baseFill)
                    .shadow(
                        color: effect.glowColor.opacity(isDark ? 0.30 : 0.20),
                        radius: 8,
                        x: 0,
                        y: 3
                    )

                SunlightWaterRippleBackground(
                    effect: effect,
                    time: 0.8,
                    isDark: isDark,
                    enhancedEVO: false
                )
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))

                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        AngularGradient(
                            gradient: Gradient(colors: effect.rimColors),
                            center: .center,
                            angle: .degrees(35)
                        ),
                        lineWidth: 2.0
                    )
            }
            .allowsHitTesting(false)
        }
    }
}

/// Hào quang lửa đỏ đậm tỏa mượt ra ngoài viền khung EVO (chỉ chạy riêng trên thẻ EVO).
private struct OuterCardFireAuraView: View {
    let cornerRadius: CGFloat
    let time: Double
    let isDark: Bool

    var body: some View {
        Canvas { ctx, size in
            let pad: CGFloat = 14
            let rw = size.width - pad * 2
            let rh = size.height - pad * 2
            guard rw > 20, rh > 20 else { return }

            let cr = min(cornerRadius, min(rw, rh) * 0.5)
            let cardRect = CGRect(x: pad, y: pad, width: rw, height: rh)
            let borderPath = RoundedRectangle(cornerRadius: cr, style: .continuous).path(in: cardRect)

            let topLen = max(0, rw - 2 * cr)
            let sideLen = max(0, rh - 2 * cr)
            let arcLen = CGFloat.pi * 0.5 * cr
            let totalLen = 2 * topLen + 2 * sideLen + 4 * arcLen
            guard totalLen > 0 else { return }

            func samplePerimeter(_ dist: CGFloat) -> (point: CGPoint, normal: CGPoint) {
                var d = dist.truncatingRemainder(dividingBy: totalLen)
                if d < 0 { d += totalLen }

                if d < topLen {
                    return (CGPoint(x: pad + cr + d, y: pad), CGPoint(x: 0, y: -1))
                }
                d -= topLen
                if d < arcLen {
                    let a = -CGFloat.pi * 0.5 + (d / max(1, cr))
                    let cx = pad + rw - cr
                    let cy = pad + cr
                    let nx = cos(a), ny = sin(a)
                    return (CGPoint(x: cx + cr * nx, y: cy + cr * ny), CGPoint(x: nx, y: ny))
                }
                d -= arcLen
                if d < sideLen {
                    return (CGPoint(x: pad + rw, y: pad + cr + d), CGPoint(x: 1, y: 0))
                }
                d -= sideLen
                if d < arcLen {
                    let a = d / max(1, cr)
                    let cx = pad + rw - cr
                    let cy = pad + rh - cr
                    let nx = cos(a), ny = sin(a)
                    return (CGPoint(x: cx + cr * nx, y: cy + cr * ny), CGPoint(x: nx, y: ny))
                }
                d -= arcLen
                if d < topLen {
                    return (CGPoint(x: pad + rw - cr - d, y: pad + rh), CGPoint(x: 0, y: 1))
                }
                d -= topLen
                if d < arcLen {
                    let a = CGFloat.pi * 0.5 + (d / max(1, cr))
                    let cx = pad + cr
                    let cy = pad + rh - cr
                    let nx = cos(a), ny = sin(a)
                    return (CGPoint(x: cx + cr * nx, y: cy + cr * ny), CGPoint(x: nx, y: ny))
                }
                d -= arcLen
                if d < sideLen {
                    return (CGPoint(x: pad, y: pad + rh - cr - d), CGPoint(x: -1, y: 0))
                }
                d -= sideLen
                let a = CGFloat.pi + (d / max(1, cr))
                let cx = pad + cr
                let cy = pad + cr
                let nx = cos(a), ny = sin(a)
                return (CGPoint(x: cx + cr * nx, y: cy + cr * ny), CGPoint(x: nx, y: ny))
            }

            func buildFireEnvelope(baseReach: CGFloat, amp: CGFloat, speedScale: Double, phaseShift: Double) -> Path {
                let steps = 48
                var pts: [CGPoint] = []
                pts.reserveCapacity(steps)
                for i in 0..<steps {
                    let frac = CGFloat(i) / CGFloat(steps)
                    let theta = Double(frac) * .pi * 2.0
                    let sample = samplePerimeter(frac * totalLen)
                    let upwardBias: CGFloat = sample.normal.y < 0 ? 1.32 : (sample.normal.y > 0 ? 0.72 : 0.95)
                    let wave =
                        0.45 * sin(theta * 5.0 + time * 3.1 * speedScale + phaseShift)
                        + 0.35 * sin(theta * 9.0 - time * 4.4 * speedScale + phaseShift * 1.7)
                        + 0.20 * cos(theta * 14.0 + time * 5.8 * speedScale - phaseShift * 0.9)
                    let reach = max(1.0, (baseReach + amp * CGFloat(0.5 + 0.5 * wave)) * upwardBias)
                    let liftY: CGFloat = sample.normal.y < 0 ? -1.4 : -0.4
                    pts.append(
                        CGPoint(
                            x: sample.point.x + sample.normal.x * reach,
                            y: sample.point.y + sample.normal.y * reach + liftY
                        )
                    )
                }
                var path = Path()
                guard pts.count >= 3 else { return path }
                let firstMid = CGPoint(
                    x: (pts[pts.count - 1].x + pts[0].x) * 0.5,
                    y: (pts[pts.count - 1].y + pts[0].y) * 0.5
                )
                path.move(to: firstMid)
                for i in 0..<pts.count {
                    let curr = pts[i]
                    let next = pts[(i + 1) % pts.count]
                    let mid = CGPoint(x: (curr.x + next.x) * 0.5, y: (curr.y + next.y) * 0.5)
                    path.addQuadCurve(to: mid, control: curr)
                }
                path.closeSubpath()
                return path
            }

            let pulse = 0.5 + 0.5 * sin(time * 2.4)

            // Lớp 1: Quầng nhiệt đỏ thẫm tỏa mềm ngoài viền
            let outerPath = buildFireEnvelope(baseReach: 5.2, amp: 4.4, speedScale: 0.85, phaseShift: 0.0)
            let outerGrad = Gradient(colors: [
                Color(red: 0.78, green: 0.02, blue: 0.03).opacity((isDark ? 0.56 : 0.40) + 0.10 * pulse),
                Color(red: 0.52, green: 0.00, blue: 0.02).opacity(isDark ? 0.44 : 0.30),
                Color(red: 0.86, green: 0.06, blue: 0.04).opacity((isDark ? 0.50 : 0.36) + 0.08 * pulse)
            ])
            ctx.fill(
                outerPath,
                with: .linearGradient(
                    outerGrad,
                    startPoint: CGPoint(x: 0, y: 0),
                    endPoint: CGPoint(x: size.width, y: size.height)
                )
            )

            // Lớp 2: Dải lửa đỏ rực chuyển cam uốn lượn mềm sát viền
            let midPath = buildFireEnvelope(baseReach: 2.6, amp: 3.4, speedScale: 1.15, phaseShift: 2.1)
            let midGrad = Gradient(stops: [
                .init(color: Color(red: 1.00, green: 0.42, blue: 0.08).opacity(isDark ? 0.76 : 0.60), location: 0.0),
                .init(color: Color(red: 0.88, green: 0.05, blue: 0.05).opacity(isDark ? 0.70 : 0.56), location: 0.5),
                .init(color: Color(red: 0.68, green: 0.01, blue: 0.03).opacity(isDark ? 0.64 : 0.50), location: 1.0)
            ])
            ctx.fill(
                midPath,
                with: .linearGradient(
                    midGrad,
                    startPoint: CGPoint(x: size.width * 0.5, y: 0),
                    endPoint: CGPoint(x: size.width * 0.5, y: size.height)
                )
            )

            // Lớp 3: Viền lõi lửa rực sát mép thẻ
            ctx.stroke(
                borderPath,
                with: .color(Color(red: 1.00, green: 0.52, blue: 0.14).opacity(isDark ? 0.84 : 0.68)),
                lineWidth: 2.4
            )

            // Lớp 4: Tàn lửa vàng-cam bay lên mềm mại quanh viền
            let emberCount = 14
            for idx in 0..<emberCount {
                let baseDist = (CGFloat(idx) + 0.37) / CGFloat(emberCount) * totalLen
                let cycle = 2.6 + Double(idx % 3) * 0.7
                let prog = (time * 0.85 + Double(idx) * 0.43).truncatingRemainder(dividingBy: cycle) / cycle
                let sample = samplePerimeter(baseDist)
                let outDist: CGFloat = 2.0 + CGFloat(prog) * 7.5
                let swayX = CGFloat(sin(prog * .pi * 2.0 + Double(idx))) * 2.2
                let radius: CGFloat = 1.75 * (1.0 - CGFloat(prog) * 0.55)
                let alpha = sin(prog * .pi) * (isDark ? 0.92 : 0.78)
                let c = CGPoint(
                    x: sample.point.x + sample.normal.x * outDist + swayX,
                    y: sample.point.y + sample.normal.y * outDist - CGFloat(prog) * 5.0
                )
                let rect = CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2)
                ctx.fill(
                    Path(ellipseIn: rect),
                    with: .color(Color(red: 1.00, green: 0.78, blue: 0.28).opacity(alpha))
                )
            }
        }
        .blur(radius: 2.4)
        .allowsHitTesting(false)
    }
}

private struct SunlightWaterRippleBackground: View {
    let effect: SkinFrameEffect
    let time: Double
    let isDark: Bool
    var enhancedEVO: Bool = false

    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            guard w > 0, h > 0 else { return }

            // 1. Nền ánh sáng dịu từ góc trên trái xuống
            let ambientGrad = Gradient(colors: [
                effect.waveSecondary.opacity(isDark ? (enhancedEVO ? 0.22 : 0.16) : (enhancedEVO ? 0.14 : 0.12)),
                effect.wavePrimary.opacity(isDark ? (enhancedEVO ? 0.12 : 0.08) : (enhancedEVO ? 0.07 : 0.05)),
                .clear
            ])
            ctx.fill(
                Path(CGRect(origin: .zero, size: size)),
                with: .linearGradient(
                    ambientGrad,
                    startPoint: CGPoint(x: 0, y: 0),
                    endPoint: CGPoint(x: w, y: h)
                )
            )

            // 2. Các chùm tia nắng chiếu xiên đung đưa nhẹ từ trên xuống
            let rays: [(xRatio: CGFloat, width: CGFloat, sway: CGFloat, speed: Double, phase: Double, alpha: Double)] = [
                (0.18, w * 0.22, 18, 0.85, 0.0, enhancedEVO ? 0.48 : 0.42),
                (0.46, w * 0.26, 22, 0.65, 1.7, enhancedEVO ? 0.40 : 0.34),
                (0.76, w * 0.20, 16, 0.95, 3.1, enhancedEVO ? 0.36 : 0.30)
            ]

            for ray in rays {
                let offset = CGFloat(sin(time * ray.speed + ray.phase)) * ray.sway
                let topX = w * ray.xRatio + offset
                let slant = h * 0.58
                let beamAlpha = ray.alpha * (0.75 + 0.25 * sin(time * 1.4 + ray.phase))

                var beam = Path()
                beam.move(to: CGPoint(x: topX - ray.width * 0.45, y: -6))
                beam.addLine(to: CGPoint(x: topX + ray.width * 0.45, y: -6))
                beam.addLine(to: CGPoint(x: topX + slant + ray.width * 0.65, y: h + 6))
                beam.addLine(to: CGPoint(x: topX + slant - ray.width * 0.35, y: h + 6))
                beam.closeSubpath()

                let beamGrad = Gradient(stops: [
                    .init(color: effect.sunRayColor.opacity(isDark ? beamAlpha * 0.60 : beamAlpha * 0.95), location: 0.0),
                    .init(color: effect.waveSecondary.opacity(isDark ? beamAlpha * 0.28 : beamAlpha * 0.34), location: 0.55),
                    .init(color: .clear, location: 1.0)
                ])
                ctx.fill(
                    beam,
                    with: .linearGradient(
                        beamGrad,
                        startPoint: CGPoint(x: topX, y: 0),
                        endPoint: CGPoint(x: topX + slant, y: h)
                    )
                )
            }

            // 3. Ba lớp sóng nước gập ghềnh hai tần số ở nửa dưới thẻ
            let waveConfigs: [(baseY: CGFloat, amp1: CGFloat, amp2: CGFloat, freq1: CGFloat, freq2: CGFloat, speed1: Double, speed2: Double, color: Color, opacity: Double, crestGlow: Bool)] = [
                (0.58, 5.8, 3.0, 0.022, 0.048, 2.1, -1.5, effect.waveSecondary, isDark ? (enhancedEVO ? 0.24 : 0.18) : (enhancedEVO ? 0.24 : 0.20), false),
                (0.69, 6.4, 3.4, 0.018, 0.041, -1.7, 2.4, effect.wavePrimary, isDark ? (enhancedEVO ? 0.28 : 0.22) : (enhancedEVO ? 0.26 : 0.22), false),
                (0.79, 5.2, 2.6, 0.026, 0.055, 2.8, 1.9, effect.waveSecondary, isDark ? (enhancedEVO ? 0.32 : 0.25) : (enhancedEVO ? 0.30 : 0.26), true)
            ]

            let step: CGFloat = enhancedEVO ? 10 : 14
            for cfg in waveConfigs {
                var wavePath = Path()
                var crestPath = Path()
                let yBase = h * cfg.baseY

                var x: CGFloat = 0
                var first = true
                while x <= w + step {
                    let y = yBase
                        + CGFloat(sin(Double(x * cfg.freq1) + time * cfg.speed1)) * cfg.amp1
                        + CGFloat(sin(Double(x * cfg.freq2) + time * cfg.speed2)) * cfg.amp2
                    if first {
                        wavePath.move(to: CGPoint(x: x, y: y))
                        crestPath.move(to: CGPoint(x: x, y: y))
                        first = false
                    } else {
                        wavePath.addLine(to: CGPoint(x: x, y: y))
                        crestPath.addLine(to: CGPoint(x: x, y: y))
                    }
                    x += step
                }

                wavePath.addLine(to: CGPoint(x: w + step, y: h + 4))
                wavePath.addLine(to: CGPoint(x: 0, y: h + 4))
                wavePath.closeSubpath()

                let waveGrad = Gradient(colors: [
                    cfg.color.opacity(cfg.opacity),
                    cfg.color.opacity(cfg.opacity * 0.25)
                ])
                ctx.fill(
                    wavePath,
                    with: .linearGradient(
                        waveGrad,
                        startPoint: CGPoint(x: 0, y: yBase - cfg.amp1),
                        endPoint: CGPoint(x: 0, y: h)
                    )
                )

                // Viền sáng phản quang trên đỉnh sóng trên cùng
                if cfg.crestGlow {
                    ctx.stroke(
                        crestPath,
                        with: .color(Color.white.opacity(isDark ? (enhancedEVO ? 0.50 : 0.38) : (enhancedEVO ? 0.65 : 0.55))),
                        lineWidth: enhancedEVO ? 1.35 : 1.2
                    )
                }
            }

            // 4. Hạt sáng lấp lánh trôi nhẹ theo mặt nước
            let motes: [(CGFloat, CGFloat, Double, CGFloat)] = enhancedEVO
                ? [
                    (0.18, 0.36, 0.4, 2.3),
                    (0.32, 0.54, 1.3, 1.9),
                    (0.49, 0.28, 2.2, 2.5),
                    (0.64, 0.48, 3.1, 2.1),
                    (0.78, 0.32, 4.2, 2.4),
                    (0.90, 0.52, 5.1, 1.8)
                ]
                : [
                    (0.28, 0.42, 0.4, 2.2),
                    (0.54, 0.30, 1.9, 1.8),
                    (0.72, 0.48, 3.2, 2.4),
                    (0.86, 0.32, 4.7, 1.9)
                ]
            for (rx, ry, phase, radius) in motes {
                let bob = CGFloat(sin(time * 2.0 + phase)) * 4.2
                let alpha = (enhancedEVO ? 0.32 : 0.25) + 0.55 * (0.5 + 0.5 * sin(time * 2.6 + phase))
                let center = CGPoint(x: rx * w, y: ry * h + bob)
                if enhancedEVO {
                    let haloRect = CGRect(x: center.x - radius * 2.0, y: center.y - radius * 2.0, width: radius * 4.0, height: radius * 4.0)
                    ctx.fill(Path(ellipseIn: haloRect), with: .color(effect.sunRayColor.opacity(alpha * 0.35)))
                }
                let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                ctx.fill(Path(ellipseIn: rect), with: .color(Color.white.opacity(alpha)))
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Giỏ hàng & File đã mua (Lưu theo acc 3 ngày)

private struct AOVModCartSheet: View {
    let cartMods: [ModCatalogItem]
    let customCartItems: [CustomSkinCartItem]
    let purchasedMods: [ModCatalogItem]
    let customPurchases: [APIService.CustomSkinPurchaseItem]
    var heroIconLookup: [Int: URL] = [:]
    var customSkinIconLookup: [Int: URL] = [:]
    let balanceVnd: Int
    var realBalanceVnd: Int = 0
    var bonusBalanceVnd: Int = 0
    let palette: CatalogScreenPalette
    let isDark: Bool
    let isBusy: Bool
    let cartBuildProgressText: String?
    let initialTab: Int
    var queuedMergeCount: Int = 0
    @Binding var pendingPurchase: PendingModPurchase?
    @Binding var noticePrompt: ModStoreNoticePrompt?
    @Binding var errorMessage: String?
    let onRemoveFromCart: (Int) -> Void
    let onRemoveCustomFromCart: (String) -> Void
    let onClearCart: () -> Void
    let onCheckoutCart: () -> Void
    let onConfirmPurchase: (PendingModPurchase) -> Void
    let onDownloadEntry: (ModStoreDownloadEntry) -> Void
    let onOverwriteEntry: (ModStoreDownloadEntry) -> Void
    let onMergeEntries: ([ModStoreDownloadEntry]) -> Void
    let onShareEntries: ([ModStoreDownloadEntry]) -> Void
    let onRefreshPurchased: () -> Void
    let onDeletePurchasedEntry: (ModStoreDownloadEntry) -> Void

    @Environment(\.appLanguage) private var language
    @Environment(\.dismiss) private var dismiss
    @State private var selectedTab: Int = 0
    @State private var selectedPurchasedForMerge: Set<String> = []
    @State private var purchasedSearchText: String = ""
    @State private var pendingDeleteEntry: ModStoreDownloadEntry? = nil

    private var accentColor: Color { palette.accent(isDark: isDark) }
    private var totalCartCount: Int {
        cartMods.count + customCartItems.count
    }
    private var totalCartVnd: Int {
        cartMods.reduce(0) { $0 + $1.resolvedPriceVnd } + customCartItems.reduce(0) { $0 + $1.priceVnd }
    }
    private var totalPurchasedCount: Int {
        purchasedMods.count + customPurchases.count
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 12) {
                // Storage 3-day notice + Wallet balance header
                if selectedTab == 0 {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label(language.text("account.wallet_balance_label"), systemImage: "wallet.pass.fill")
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(TotoroxTheme.textSecondary)
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(TotoroxCurrency.formatVND(balanceVnd))
                                    .font(.system(size: 14, weight: .heavy, design: .monospaced))
                                    .foregroundStyle(accentColor)
                                if bonusBalanceVnd > 0 {
                                    Text(
                                        language.text(
                                            "account.wallet_breakdown_fmt",
                                            TotoroxCurrency.formatVND(realBalanceVnd),
                                            TotoroxCurrency.formatVND(bonusBalanceVnd)
                                        )
                                    )
                                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(Color.orange)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                }
                            }
                        }

                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "clock.badge.exclamationmark.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(Color.orange)
                                .padding(.top, 1)
                            Text({
                                let daySet = Set((cartMods + purchasedMods).map(\.resolvedStorageDays))
                                if customCartItems.isEmpty && customPurchases.isEmpty, daySet.count == 1, let days = daySet.first, days != 3 {
                                    return days == 0
                                        ? language.text("modstore.detail.storage_permanent")
                                        : language.text("modstore.detail.storage_days_fmt", Int64(days))
                                }
                                return language.text("modstore.purchase.storage_notice")
                            }())
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(TotoroxTheme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(12)
                    .background(TotoroxTheme.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                }

                // Segmented Switch: Cart vs Purchased (3 days)
                Picker("", selection: $selectedTab) {
                    Text(language.text("modstore.cart.tab_cart_fmt", Int64(totalCartCount))).tag(0)
                    Text(language.text("modstore.cart.tab_purchased_fmt", Int64(totalPurchasedCount))).tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, selectedTab == 1 ? 8 : 0)

                if selectedTab == 0 {
                    cartContent
                } else {
                    purchasedContent
                }
            }
            .background(TotoroxTheme.pageBackground.ignoresSafeArea())
            .navigationTitle(language.text("modstore.cart.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if selectedTab == 0 && totalCartCount > 0 {
                        Button(language.text("merge.button.clear_all")) {
                            onClearCart()
                        }
                        .foregroundStyle(Color.red)
                        .disabled(isBusy)
                    } else if selectedTab == 1 {
                        Button {
                            onRefreshPurchased()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(language.text("common.done")) {
                        dismiss()
                    }
                    .font(.system(size: 14, weight: .bold))
                }
            }
            .onAppear {
                selectedTab = initialTab
                onRefreshPurchased()
            }
        }
        .totoroxCenteredOverlay(
            isPresented: pendingPurchase != nil,
            maxWidth: 360,
            dismissOnBackdropTap: false,
            onDismiss: { pendingPurchase = nil }
        ) {
            if let req = pendingPurchase {
                ModPurchaseConfirmDialogCard(
                    request: req,
                    onConfirm: {
                        onConfirmPurchase(req)
                    },
                    onCancel: {
                        pendingPurchase = nil
                    }
                )
            }
        }
        .totoroxCenteredOverlay(
            isPresented: noticePrompt != nil,
            maxWidth: 360,
            onDismiss: { noticePrompt = nil }
        ) {
            if let notice = noticePrompt {
                TotoroxDialogCard(
                    icon: notice.icon,
                    tone: notice.tone,
                    title: notice.title,
                    message: notice.message,
                    primaryAction: TotoroxDialogAction(title: language.text("common.ok")) {
                        noticePrompt = nil
                    },
                    onDismiss: { noticePrompt = nil }
                )
            }
        }
        .totoroxErrorPopup(
            message: $errorMessage,
            action: "mod_store_cart",
            endpoint: "/api/v1/mods/purchase"
        )
        .totoroxCenteredOverlay(
            isPresented: pendingDeleteEntry != nil,
            maxWidth: 340,
            onDismiss: { pendingDeleteEntry = nil }
        ) {
            if let target = pendingDeleteEntry {
                TotoroxDialogCard(
                    icon: "trash.fill",
                    tone: .destructive,
                    title: language.text("common.delete"),
                    message: target.displayName,
                    primaryAction: TotoroxDialogAction(title: language.text("common.delete")) {
                        selectedPurchasedForMerge.remove(target.id)
                        pendingDeleteEntry = nil
                        onDeletePurchasedEntry(target)
                    },
                    secondaryAction: TotoroxDialogAction(title: language.text("common.cancel")) {
                        pendingDeleteEntry = nil
                    },
                    onDismiss: { pendingDeleteEntry = nil }
                )
            }
        }
    }

    @ViewBuilder
    private var cartContent: some View {
        if cartMods.isEmpty && customCartItems.isEmpty {
            Spacer()
            VStack(spacing: 12) {
                Image(systemName: "cart")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.6))
                Text(language.text("modstore.cart.empty"))
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(TotoroxTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
            Spacer()
        } else {
            ScrollView {
                LazyVStack(spacing: 10) {
                    if !customCartItems.isEmpty {
                        Text(language.text("modstore.cart.section_custom"))
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 2)

                        ForEach(customCartItems) { cItem in
                            HStack(spacing: 10) {
                                sheetItemAvatar(
                                    iconURL: cItem.skin.resolvedIconURL ?? heroIconLookup[cItem.skin.heroID],
                                    fallbackTitle: cItem.skin.skinName,
                                    isProtected: false
                                )

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(cItem.skin.skinName)
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(TotoroxTheme.textPrimary)
                                        .lineLimit(2)
                                        .fixedSize(horizontal: false, vertical: true)

                                    HStack(spacing: 6) {
                                        if !cItem.skin.heroName.isEmpty {
                                            Text(cItem.skin.heroName)
                                                .font(.system(size: 11.5, weight: .semibold))
                                                .foregroundStyle(accentColor)
                                        }
                                        Text(
                                            cItem.overrideMode == "all"
                                                ? language.text("modstore.custom.mode_all")
                                                : language.text("modstore.custom.mode_pick")
                                        )
                                        .font(.system(size: 9.5, weight: .heavy))
                                        .foregroundStyle(accentColor)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(accentColor.opacity(0.14), in: Capsule())

                                        Text(
                                            cItem.priceVnd == 0
                                                ? language.text("modstore.custom.free_price")
                                                : TotoroxCurrency.formatVND(cItem.priceVnd)
                                        )
                                        .font(.system(size: 11.5, weight: .heavy, design: .monospaced))
                                        .foregroundStyle(TotoroxTheme.textSecondary)
                                    }

                                    if !cItem.targetSummary.isEmpty {
                                        Text(cItem.targetSummary)
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(TotoroxTheme.textSecondary)
                                            .lineLimit(2)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                Spacer()
                                Button {
                                    onRemoveCustomFromCart(cItem.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(Color.red)
                                        .frame(width: 34, height: 34)
                                        .background(Color.red.opacity(0.10))
                                        .clipShape(Circle())
                                }
                                .buttonStyle(TotoroxPressScaleStyle())
                                .disabled(isBusy)
                            }
                            .padding(12)
                            .background(TotoroxTheme.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }

                    if !cartMods.isEmpty {
                        if !customCartItems.isEmpty {
                            Text(language.text("modstore.cart.section_catalog"))
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(TotoroxTheme.textSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 4)
                        }

                        ForEach(cartMods) { item in
                            HStack(spacing: 10) {
                                sheetItemAvatar(
                                    iconURL: item.resolvedSkinIconURL
                                        ?? APIService.resolveMediaURL(item.heroIconURL)
                                        ?? item.heroID.flatMap { heroIconLookup[$0] },
                                    fallbackTitle: item.name,
                                    isProtected: item.isProtectedNoExport
                                )

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.name)
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(TotoroxTheme.textPrimary)
                                        .lineLimit(2)
                                        .fixedSize(horizontal: false, vertical: true)
                                    HStack(spacing: 6) {
                                        if !item.heroName.isEmpty {
                                            Text(item.heroName)
                                                .font(.system(size: 11.5, weight: .semibold))
                                                .foregroundStyle(accentColor)
                                        }
                                        Text(TotoroxCurrency.formatVND(item.resolvedPriceVnd))
                                            .font(.system(size: 11.5, weight: .heavy, design: .monospaced))
                                            .foregroundStyle(TotoroxTheme.textSecondary)
                                    }
                                }
                                Spacer()
                                Button {
                                    onRemoveFromCart(item.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(Color.red)
                                        .frame(width: 34, height: 34)
                                        .background(Color.red.opacity(0.10))
                                        .clipShape(Circle())
                                }
                                .buttonStyle(TotoroxPressScaleStyle())
                                .disabled(isBusy)
                            }
                            .padding(12)
                            .background(TotoroxTheme.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 20)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .scrollDismissesKeyboard(.interactively)

            VStack(spacing: 10) {
                if let progressMsg = cartBuildProgressText, !progressMsg.isEmpty {
                    TotoroxProgressCard(
                        title: progressMsg,
                        fraction: nil,
                        accentColor: accentColor,
                        backgroundColor: accentColor.opacity(0.08),
                        borderColor: accentColor.opacity(0.24),
                        cornerRadius: 12
                    )
                }

                HStack {
                    Text(language.text("modstore.cart.total_label"))
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                    Spacer()
                    Text(totalCartVnd == 0 ? language.text("modstore.custom.free_price") : TotoroxCurrency.formatVND(totalCartVnd))
                        .font(.system(size: 17, weight: .black, design: .monospaced))
                        .foregroundStyle(accentColor)
                }

                Button {
                    onCheckoutCart()
                } label: {
                    HStack(spacing: 8) {
                        if isBusy {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Image(systemName: "bag.fill")
                        }
                        Text(language.text(
                            "modstore.cart.checkout_fmt",
                            Int64(totalCartCount),
                            totalCartVnd == 0 ? language.text("modstore.custom.free_price") : TotoroxCurrency.formatVND(totalCartVnd)
                        ))
                    }
                    .font(.system(size: 14.5, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(palette.primaryButtonGradient)
                    .opacity(isBusy ? 0.65 : 1.0)
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(TotoroxPressScaleStyle())
                .disabled(isBusy)
            }
            .padding(16)
            .background(TotoroxTheme.cardBackground)
        }
    }

    @ViewBuilder
    private var purchasedContent: some View {
        if purchasedMods.isEmpty && customPurchases.isEmpty {
            Spacer()
            VStack(spacing: 12) {
                Image(systemName: "tray")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.6))
                Text(language.text("modstore.purchased.empty"))
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(TotoroxTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
            Spacer()
        } else {
            // Gộp chung custom + catalog thành 1 danh sách duy nhất, xếp mới mua nhất lên đầu
            let sortedEntries: [ModStoreDownloadEntry] = (
                customPurchases.map(ModStoreDownloadEntry.custom)
                + purchasedMods.map(ModStoreDownloadEntry.catalog)
            ).sorted { lhs, rhs in
                if lhs.purchasedAt != rhs.purchasedAt {
                    return lhs.purchasedAt > rhs.purchasedAt
                }
                if lhs.numericID != rhs.numericID {
                    return lhs.numericID > rhs.numericID
                }
                return lhs.id > rhs.id
            }

            let trimmedQuery = purchasedSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
            let foldedQuery = trimmedQuery.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            let filteredEntries: [ModStoreDownloadEntry] = foldedQuery.isEmpty
                ? sortedEntries
                : sortedEntries.filter { entry in
                    let haystack = purchasedSearchableText(for: entry)
                        .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
                    return haystack.contains(foldedQuery)
                }
            let visibleIDs = Set(filteredEntries.map(\.id))
            let allVisibleSelected = !filteredEntries.isEmpty && visibleIDs.isSubset(of: selectedPurchasedForMerge)

            // Thanh Tìm kiếm + Chọn tất cả ở tab Đã mua
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                        .accessibilityHidden(true)

                    TextField(
                        "",
                        text: $purchasedSearchText,
                        prompt: Text(language.text("modstore.purchased.search_placeholder"))
                            .foregroundColor(TotoroxTheme.textSecondary)
                    )
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .submitLabel(.search)

                    if !purchasedSearchText.isEmpty {
                        Button {
                            TotoroxHaptics.lightTap()
                            withAnimation(.easeInOut(duration: 0.16)) {
                                purchasedSearchText = ""
                            }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.8))
                                .frame(width: 34, height: 36)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(language.text("common.clear"))
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 40)
                .background(TotoroxTheme.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(TotoroxTheme.cardBorderColor, lineWidth: 0.8)
                )

                HStack(spacing: 8) {
                    if !selectedPurchasedForMerge.isEmpty {
                        Text(
                            language.text(
                                "modstore.purchased.selected_count_fmt",
                                Int64(selectedPurchasedForMerge.count),
                                Int64(sortedEntries.count)
                            )
                        )
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(accentColor)
                    } else if !foldedQuery.isEmpty {
                        Text(
                            language.text(
                                "modstore.purchased.filtered_count_fmt",
                                Int64(filteredEntries.count),
                                Int64(sortedEntries.count)
                            )
                        )
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                    } else {
                        Text(language.text("modstore.purchased.total_count_fmt", Int64(sortedEntries.count)))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                    }

                    Spacer(minLength: 6)

                    if !filteredEntries.isEmpty {
                        Button {
                            TotoroxHaptics.lightTap()
                            withAnimation(.easeInOut(duration: 0.16)) {
                                if allVisibleSelected {
                                    selectedPurchasedForMerge.subtract(visibleIDs)
                                } else {
                                    selectedPurchasedForMerge.formUnion(visibleIDs)
                                }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: allVisibleSelected ? "checkmark.circle.fill" : "checklist")
                                    .font(.system(size: 12, weight: .bold))
                                Text(
                                    allVisibleSelected
                                        ? language.text("modstore.purchased.deselect_all")
                                        : language.text("modstore.purchased.select_all")
                                )
                                .font(.system(size: 12, weight: .bold))
                                .lineLimit(1)
                            }
                            .foregroundStyle(allVisibleSelected ? .white : accentColor)
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .background(
                                Capsule().fill(
                                    allVisibleSelected
                                        ? accentColor
                                        : accentColor.opacity(isDark ? 0.18 : 0.12)
                                )
                            )
                            .overlay(
                                Capsule().strokeBorder(
                                    accentColor.opacity(allVisibleSelected ? 0.0 : 0.30),
                                    lineWidth: 0.8
                                )
                            )
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(TotoroxPressScaleStyle(scale: 0.96))
                        .padding(.vertical, -6)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 2)
            .padding(.bottom, 2)

            if filteredEntries.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 32, weight: .light))
                        .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.6))
                    Text(language.text("modstore.purchased.search_empty"))
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                    Button {
                        TotoroxHaptics.lightTap()
                        withAnimation(.easeInOut(duration: 0.16)) {
                            purchasedSearchText = ""
                        }
                    } label: {
                        Text(language.text("modstore.purchased.clear_search"))
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(accentColor)
                            .padding(.horizontal, 14)
                            .frame(height: 34)
                            .background(accentColor.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                }
                Spacer()
            } else {
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(filteredEntries) { entry in
                        let checked = selectedPurchasedForMerge.contains(entry.id)
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .center, spacing: 10) {
                                Button {
                                    TotoroxHaptics.lightTap()
                                    if checked {
                                        selectedPurchasedForMerge.remove(entry.id)
                                    } else {
                                        selectedPurchasedForMerge.insert(entry.id)
                                    }
                                } label: {
                                    Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 19, weight: .semibold))
                                        .foregroundStyle(checked ? accentColor : TotoroxTheme.textSecondary.opacity(0.45))
                                        .frame(width: 34, height: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(TotoroxPressScaleStyle(scale: 0.94))
                                .padding(.leading, -6)

                                sheetItemAvatar(
                                    iconURL: resolvedAvatarURL(for: entry),
                                    fallbackTitle: entry.displayName,
                                    isProtected: entry.isProtectedNoExport
                                )

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.displayName)
                                        .font(.system(size: 13.5, weight: .bold))
                                        .foregroundStyle(TotoroxTheme.textPrimary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                        .fixedSize(horizontal: false, vertical: true)

                                    Text(purchasedSubtitle(for: entry))
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(TotoroxTheme.textSecondary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)

                                Spacer(minLength: 4)

                                Button {
                                    TotoroxHaptics.lightTap()
                                    pendingDeleteEntry = entry
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(Color.red.opacity(0.8))
                                        .frame(width: 32, height: 32)
                                        .background(Color.red.opacity(0.10), in: Circle())
                                        .frame(width: 44, height: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(TotoroxPressScaleStyle(scale: 0.92))
                                .padding(.trailing, -6)
                                .accessibilityLabel(language.text("common.delete"))
                            }

                            purchasedActionButtons(for: entry)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(TotoroxTheme.cardBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 20)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .scrollDismissesKeyboard(.interactively)
            }

            if !selectedPurchasedForMerge.isEmpty {
                let selectedEntries = sortedEntries.filter { selectedPurchasedForMerge.contains($0.id) }
                let hasProtectedSelection = selectedEntries.contains(where: \.isProtectedNoExport)
                if !selectedEntries.isEmpty {
                    HStack(spacing: 8) {
                        if !hasProtectedSelection {
                            Button {
                                onShareEntries(selectedEntries)
                            } label: {
                                Label(
                                    language.text("modstore.purchased.share_selected_fmt", Int64(selectedEntries.count)),
                                    systemImage: "square.and.arrow.up"
                                )
                                .font(.system(size: 13, weight: .bold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.82)
                                .foregroundStyle(accentColor)
                                .frame(maxWidth: .infinity)
                                .frame(height: 40)
                                .background(accentColor.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .strokeBorder(accentColor.opacity(0.28), lineWidth: 0.9)
                                )
                            }
                            .buttonStyle(TotoroxPressScaleStyle())
                        } else if selectedEntries.count == 1, let onlyOne = selectedEntries.first {
                            Button {
                                onOverwriteEntry(onlyOne)
                            } label: {
                                Label(
                                    language.text("modstore.action.overwrite_short"),
                                    systemImage: "bolt.fill"
                                )
                                .font(.system(size: 13, weight: .bold))
                                .lineLimit(1)
                                .foregroundStyle(accentColor)
                                .frame(maxWidth: .infinity)
                                .frame(height: 40)
                                .background(accentColor.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .strokeBorder(accentColor.opacity(0.28), lineWidth: 0.9)
                                )
                            }
                            .buttonStyle(TotoroxPressScaleStyle())
                        }

                        Button {
                            onMergeEntries(selectedEntries)
                        } label: {
                            Label(
                                language.text("modstore.purchased.merge_selected_fmt", Int64(selectedEntries.count)),
                                systemImage: "square.stack.3d.up.fill"
                            )
                            .font(.system(size: 13, weight: .bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 40)
                            .background(palette.primaryButtonGradient)
                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }
                        .buttonStyle(TotoroxPressScaleStyle())
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(TotoroxTheme.cardBackground)
                }
            }
        }
    }

    private func purchasedSearchableText(for entry: ModStoreDownloadEntry) -> String {
        switch entry {
        case .catalog(let item):
            return [item.name, item.heroName, item.skinName, item.fileName, item.description ?? ""]
                .filter { !$0.isEmpty }
                .joined(separator: " ")
        case .custom(let cItem):
            return [cItem.displayTitle, cItem.heroName, cItem.sourceSkinName, cItem.targetSummary, cItem.fileName]
                .filter { !$0.isEmpty }
                .joined(separator: " ")
        }
    }

    private func resolvedAvatarURL(for entry: ModStoreDownloadEntry) -> URL? {
        switch entry {
        case .catalog(let item):
            return item.resolvedSkinIconURL
                ?? APIService.resolveMediaURL(item.heroIconURL)
                ?? item.heroID.flatMap { heroIconLookup[$0] }
        case .custom(let cItem):
            return customSkinIconLookup[cItem.sourceSkinID] ?? heroIconLookup[cItem.heroID]
        }
    }

    private func sheetItemAvatar(iconURL: URL?, fallbackTitle: String, isProtected: Bool) -> some View {
        let initial = fallbackTitle
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .first
            .map { String($0).uppercased() } ?? "M"

        return ZStack(alignment: .bottomTrailing) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(accentColor.opacity(0.14))
                    .frame(width: 44, height: 44)

                if let iconURL {
                    CachedRemoteImage(url: iconURL) {
                        Text(initial)
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                            .foregroundStyle(accentColor)
                    }
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                } else {
                    Text(initial)
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundStyle(accentColor)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.white.opacity(isDark ? 0.18 : 0.72), lineWidth: 0.8)
            )

            if isProtected {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(3)
                    .background(Color.orange, in: Circle())
                    .overlay(
                        Circle()
                            .stroke(TotoroxTheme.cardBackground, lineWidth: 1.2)
                    )
                    .offset(x: 3, y: 3)
            }
        }
        .frame(width: 44, height: 44)
    }

    private func purchasedSubtitle(for entry: ModStoreDownloadEntry) -> String {
        switch entry {
        case .custom(let cItem):
            let modeText = cItem.overrideMode == "all"
                ? language.text("modstore.custom.mode_all")
                : (cItem.targetSummary.isEmpty ? language.text("modstore.custom.mode_pick") : cItem.targetSummary)
            let expiry = remainingExpiryLabel(forRemaining: cItem.purchaseRemainingSeconds, isPermanent: false)
            return "\(modeText) · \(expiry)"
        case .catalog(let item):
            let expiry = remainingExpiryLabel(
                forRemaining: item.purchaseRemainingSeconds,
                isPermanent: item.isPermanentPurchase
            )
            if !item.heroName.isEmpty {
                return "\(item.heroName) · \(expiry)"
            }
            return expiry
        }
    }

    private func purchasedActionButtons(for entry: ModStoreDownloadEntry) -> some View {
        HStack(spacing: 7) {
            if entry.isProtectedNoExport {
                Button {
                    onOverwriteEntry(entry)
                } label: {
                    Label(language.text("modstore.action.overwrite_short"), systemImage: "bolt.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(palette.primaryButtonGradient)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(TotoroxPressScaleStyle())

                Button {
                    onMergeEntries([entry])
                } label: {
                    Label(language.text("modstore.action.send_to_merge_short"), systemImage: "square.stack.3d.up.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .foregroundStyle(accentColor)
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(accentColor.opacity(0.11))
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(accentColor.opacity(0.22), lineWidth: 0.75)
                        )
                }
                .buttonStyle(TotoroxPressScaleStyle())
            } else {
                Button {
                    onDownloadEntry(entry)
                } label: {
                    Label(language.text("modstore.action.download_short"), systemImage: "arrow.down.to.line")
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(palette.primaryButtonGradient)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(TotoroxPressScaleStyle())

                Button {
                    onOverwriteEntry(entry)
                } label: {
                    Label(language.text("modstore.action.overwrite_short"), systemImage: "bolt.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                        .foregroundStyle(accentColor)
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(accentColor.opacity(0.11))
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(accentColor.opacity(0.22), lineWidth: 0.75)
                        )
                }
                .buttonStyle(TotoroxPressScaleStyle())

                Button {
                    onMergeEntries([entry])
                } label: {
                    Label(language.text("modstore.action.merge_tiny"), systemImage: "square.stack.3d.up.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(TotoroxTheme.searchBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(TotoroxTheme.cardBorderColor.opacity(0.75), lineWidth: 0.75)
                        )
                }
                .buttonStyle(TotoroxPressScaleStyle())
            }
        }
    }

    private func remainingExpiryLabel(forRemaining rem: TimeInterval?, isPermanent: Bool) -> String {
        if isPermanent {
            return language.text("modstore.purchased.permanent")
        }
        guard let rem, rem > 0 else {
            return language.text("modstore.purchased.expires_soon")
        }
        let totalHours = Int(rem / 3600)
        let days = totalHours / 24
        let hours = totalHours % 24
        if days > 0 {
            return language.text("modstore.purchased.expires_days_hours", Int64(days), Int64(hours))
        }
        if hours > 0 {
            return language.text("modstore.purchased.expires_hours", Int64(hours))
        }
        return language.text("modstore.purchased.expires_soon")
    }
}

// MARK: - Bảng Chi Tiết Gói Mod (Xem Video Review, Mua, Đè, Gộp, Chống Leak)

private struct ModDetailSheet: View {
    let item: ModCatalogItem
    let palette: CatalogScreenPalette
    let isDark: Bool
    let isInCart: Bool
    let isCached: Bool
    let isBusy: Bool
    var queuedMergeCount: Int = 0
    let onToggleCart: () -> Void
    let onBuyNow: () -> Void
    let onOverwrite: () -> Void
    let onMerge: () -> Void
    let onShare: () -> Void
    var onDeleteCached: (() -> Void)? = nil

    @Environment(\.appLanguage) private var language
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private var accentColor: Color { palette.accent(isDark: isDark) }
    private var needsPurchase: Bool { !item.isPurchasedActive && item.resolvedPriceVnd > 0 }

    private var heroSkinSubtitle: String? {
        let hero = item.heroName.trimmingCharacters(in: .whitespacesAndNewlines)
        let skin = item.skinName.trimmingCharacters(in: .whitespacesAndNewlines)
        let combined = [hero, skin].filter { !$0.isEmpty }.joined(separator: " • ")
        guard !combined.isEmpty else { return nil }
        if combined.caseInsensitiveCompare(item.name) == .orderedSame {
            return nil
        }
        return combined
    }

    private var storageDurationText: String {
        let days = item.resolvedStorageDays
        if days == 0 {
            return language.text("modstore.detail.storage_permanent")
        }
        return language.text("modstore.detail.storage_days_fmt", Int64(days))
    }

    var body: some View {
        NavigationView {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    // Header Card: Icon + Title + Badges
                    HStack(alignment: .top, spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(accentColor.opacity(0.15))
                                .frame(width: 64, height: 64)
                            if let iconURL = item.resolvedSkinIconURL {
                                CachedRemoteImage(url: iconURL) {
                                    Image(systemName: "shippingbox.fill")
                                        .font(.system(size: 24, weight: .semibold))
                                        .foregroundStyle(accentColor)
                                }
                                .frame(width: 64, height: 64)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            } else {
                                Image(systemName: item.isProtectedNoExport ? "shield.lefthalf.filled" : "shippingbox.fill")
                                    .font(.system(size: 24, weight: .semibold))
                                    .foregroundStyle(accentColor)
                            }
                        }
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Color.white.opacity(isDark ? 0.22 : 0.7), lineWidth: 0.8)
                        )

                        VStack(alignment: .leading, spacing: 6) {
                            Text(item.name)
                                .font(.system(size: 16.5, weight: .bold))
                                .foregroundStyle(TotoroxTheme.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)

                            if let sub = heroSkinSubtitle {
                                Text(sub)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(accentColor)
                                    .fixedSize(horizontal: false, vertical: true)
                            }

                            HStack(spacing: 6) {
                                Text("v\(item.displayVersion)")
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .lineLimit(1)
                                    .foregroundStyle(TotoroxTheme.textSecondary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(TotoroxTheme.searchBackground, in: Capsule())
                                    .fixedSize(horizontal: true, vertical: false)

                                Text(ByteCountFormatter.string(fromByteCount: item.fileSize, countStyle: .file))
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .lineLimit(1)
                                    .foregroundStyle(TotoroxTheme.textSecondary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(TotoroxTheme.searchBackground, in: Capsule())
                                    .fixedSize(horizontal: true, vertical: false)

                                HStack(spacing: 3) {
                                    Image(systemName: "arrow.down.circle")
                                        .font(.system(size: 10, weight: .bold))
                                    Text("\(item.downloadCount)")
                                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                                }
                                .lineLimit(1)
                                .foregroundStyle(TotoroxTheme.textSecondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(TotoroxTheme.searchBackground, in: Capsule())
                                .fixedSize(horizontal: true, vertical: false)
                            }

                            HStack(spacing: 6) {
                                if item.isPurchasedActive {
                                    HStack(spacing: 4) {
                                        Image(systemName: "checkmark.seal.fill")
                                            .font(.system(size: 10, weight: .bold))
                                        Text(language.text("modstore.purchased_badge"))
                                            .font(.system(size: 11, weight: .bold))
                                            .lineLimit(1)
                                    }
                                    .foregroundStyle(TotoroxTheme.mintAccent)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3.5)
                                    .background(TotoroxTheme.mintAccent.opacity(0.15), in: Capsule())
                                    .fixedSize(horizontal: true, vertical: false)
                                } else {
                                    let price = item.resolvedPriceVnd
                                    Text(price == 0 ? language.text("feature.unlock.free") : TotoroxCurrency.formatVND(price))
                                        .font(.system(size: 11.5, weight: .heavy, design: .monospaced))
                                        .lineLimit(1)
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 3.5)
                                        .background(palette.primaryButtonGradient, in: Capsule())
                                        .fixedSize(horizontal: true, vertical: false)
                                }

                                if item.isProtectedNoExport {
                                    HStack(spacing: 4) {
                                        Image(systemName: "shield.lefthalf.filled")
                                            .font(.system(size: 10, weight: .bold))
                                        Text(language.text("modstore.badge.protected"))
                                            .font(.system(size: 11, weight: .bold))
                                            .lineLimit(1)
                                    }
                                    .foregroundStyle(Color.orange)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3.5)
                                    .background(Color.orange.opacity(0.15), in: Capsule())
                                    .fixedSize(horizontal: true, vertical: false)
                                }
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(14)
                    .background(TotoroxTheme.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                    // Preview Video CTA Button (chuyển tiếp thẳng sang YouTube / TikTok / Safari)
                    if let videoURL = item.resolvedPreviewVideoURL {
                        Button {
                            TotoroxHaptics.lightTap()
                            openURL(videoURL)
                        } label: {
                            HStack(spacing: 10) {
                                ZStack {
                                    Circle()
                                        .fill(Color.white.opacity(0.22))
                                        .frame(width: 34, height: 34)
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(.white)
                                }

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(language.text("modstore.detail.watch_video"))
                                        .font(.system(size: 14.5, weight: .bold))
                                        .foregroundStyle(.white)
                                    Text(videoURL.host ?? videoURL.absoluteString)
                                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                                        .foregroundStyle(Color.white.opacity(0.84))
                                        .lineLimit(1)
                                }

                                Spacer()

                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 13.5, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.90, green: 0.16, blue: 0.22),
                                        Color(red: 0.96, green: 0.34, blue: 0.20)
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                ),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                            .shadow(color: Color.red.opacity(0.25), radius: 8, y: 3)
                        }
                        .buttonStyle(TotoroxPressScaleStyle())
                    }

                    // Description
                    if !item.resolvedDescription.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(language.text("modstore.detail.description_title"))
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(TotoroxTheme.textSecondary)
                            Text(item.resolvedDescription)
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(TotoroxTheme.textPrimary)
                                .lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(TotoroxTheme.cardBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    // Storage duration + Cached status + Anti-leak policy notices
                    if item.resolvedPriceVnd > 0 || item.isPurchasedActive || isCached || item.isProtectedNoExport {
                        VStack(alignment: .leading, spacing: 10) {
                            if isCached {
                                HStack(alignment: .center, spacing: 8) {
                                    Image(systemName: "checkmark.seal.fill")
                                        .font(.system(size: 13.5, weight: .bold))
                                        .foregroundStyle(accentColor)
                                    Text(language.text("modstore.cached_badge"))
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(TotoroxTheme.textPrimary)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 6)
                                    if let onDeleteCached {
                                        Button {
                                            TotoroxHaptics.lightTap()
                                            onDeleteCached()
                                        } label: {
                                            Image(systemName: "trash")
                                                .font(.system(size: 12.5, weight: .semibold))
                                                .foregroundStyle(Color.red)
                                                .frame(width: 28, height: 28)
                                                .background(Color.red.opacity(0.10), in: Circle())
                                        }
                                        .buttonStyle(TotoroxPressScaleStyle())
                                        .accessibilityLabel(language.text("modstore.action.delete_cached"))
                                    }
                                }
                            }

                            if item.resolvedPriceVnd > 0 || item.isPurchasedActive {
                                HStack(spacing: 8) {
                                    Image(systemName: "clock.arrow.circlepath")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(accentColor)
                                    Text(storageDurationText)
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(TotoroxTheme.textPrimary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }

                            if item.isProtectedNoExport {
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: "shield.lefthalf.filled")
                                        .font(.system(size: 13.5, weight: .bold))
                                        .foregroundStyle(Color.orange)
                                        .padding(.top, 1)
                                    Text(language.text("modstore.detail.protected_notice"))
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(TotoroxTheme.textSecondary)
                                        .lineSpacing(2.5)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(TotoroxTheme.cardBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    // Action Buttons (Mua / Đè / Gộp — Lưu/Chia sẻ chỉ hiện khi KHÔNG chống leak)
                    VStack(spacing: 10) {
                        if needsPurchase {
                            Button {
                                TotoroxHaptics.lightTap()
                                onBuyNow()
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "bag.fill")
                                        .font(.system(size: 14.5, weight: .bold))
                                    Text(language.text("modstore.detail.buy_now_fmt", TotoroxCurrency.formatVND(item.resolvedPriceVnd)))
                                        .font(.system(size: 15, weight: .bold))
                                }
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 48)
                                .background(palette.primaryButtonGradient)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .shadow(color: accentColor.opacity(0.26), radius: 8, y: 3)
                            }
                            .buttonStyle(TotoroxPressScaleStyle())
                            .disabled(isBusy)

                            Button {
                                TotoroxHaptics.lightTap()
                                onToggleCart()
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: isInCart ? "checkmark.circle.fill" : "cart.badge.plus")
                                        .font(.system(size: 14, weight: .bold))
                                    Text(language.text(isInCart ? "modstore.detail.in_cart" : "modstore.detail.add_to_cart"))
                                        .font(.system(size: 14, weight: .bold))
                                }
                                .foregroundStyle(isInCart ? TotoroxTheme.mintAccent : accentColor)
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                                .background((isInCart ? TotoroxTheme.mintAccent : accentColor).opacity(0.13))
                                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                            }
                            .buttonStyle(TotoroxPressScaleStyle())
                            .disabled(isBusy)
                        } else {
                            Button {
                                TotoroxHaptics.lightTap()
                                onOverwrite()
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "bolt.fill")
                                        .font(.system(size: 14.5, weight: .bold))
                                    Text(language.text("modstore.detail.overwrite_now"))
                                        .font(.system(size: 15, weight: .bold))
                                }
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 48)
                                .background(palette.primaryButtonGradient)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .shadow(color: accentColor.opacity(0.26), radius: 8, y: 3)
                            }
                            .buttonStyle(TotoroxPressScaleStyle())
                            .disabled(isBusy)

                            Button {
                                TotoroxHaptics.lightTap()
                                onMerge()
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "square.stack.3d.up.fill")
                                        .font(.system(size: 14, weight: .bold))
                                    Text(
                                        queuedMergeCount > 0
                                            ? language.text("modstore.detail.send_merge_with_count_fmt", Int64(queuedMergeCount))
                                            : language.text("modstore.detail.send_merge")
                                    )
                                    .font(.system(size: 14, weight: .bold))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                                }
                                .foregroundStyle(accentColor)
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                                .background(accentColor.opacity(0.13))
                                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                            }
                            .buttonStyle(TotoroxPressScaleStyle())
                            .disabled(isBusy)

                            if !item.isProtectedNoExport {
                                Button {
                                    TotoroxHaptics.lightTap()
                                    onShare()
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "square.and.arrow.up")
                                            .font(.system(size: 14, weight: .semibold))
                                        Text(language.text("modstore.detail.save_share"))
                                            .font(.system(size: 14, weight: .semibold))
                                    }
                                    .foregroundStyle(TotoroxTheme.textPrimary)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 44)
                                    .background(TotoroxTheme.cardBackground)
                                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                                            .strokeBorder(TotoroxTheme.cardBorderColor, lineWidth: 0.9)
                                    )
                                }
                                .buttonStyle(TotoroxPressScaleStyle())
                                .disabled(isBusy)
                            }
                        }
                    }
                    .padding(.top, 2)
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(TotoroxTheme.pageBackground.ignoresSafeArea())
            .navigationTitle(language.text("modstore.detail.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(language.text("common.done")) {
                        dismiss()
                    }
                    .font(.system(size: 14, weight: .bold))
                }
            }
        }
    }
}

// MARK: - Thẻ Custom Skin & Hộp thoại chọn Mod tất cả / Mod tự chọn

private struct CustomSkinCatalogRow: View {
    @Environment(\.appLanguage) private var language

    let item: APIService.CustomSkinCatalogItem
    var resourceVersion: String = ""
    var fallbackHeroIconURL: URL? = nil
    var inCartCount: Int = 0
    var isPurchased: Bool = false
    var purchasedAllOrder: APIService.CustomSkinPurchaseItem? = nil
    let palette: CatalogScreenPalette
    let isDark: Bool
    let isDisabled: Bool
    let onBuy: () -> Void
    var onDownloadPurchased: ((APIService.CustomSkinPurchaseItem) -> Void)? = nil

    private var accentColor: Color { palette.accent(isDark: isDark) }
    private var primaryTextColor: Color { palette.cardTextPrimary(isDark: isDark) }
    private var secondaryTextColor: Color { palette.cardTextSecondary(isDark: isDark) }
    private var innerSurfaceColor: Color { palette.cardInnerSurface(isDark: isDark) }
    private var frameEffect: SkinFrameEffect { SkinFrameEffect.resolve(forRaw: item.frameEffect) }

    private var initialLetter: String {
        let s = item.skinName.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.first.map { String($0).uppercased() } ?? "S"
    }

    var body: some View {
        let showStackedBuyAndDownload = !item.isTierLocked && purchasedAllOrder != nil && onDownloadPurchased != nil
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(accentColor.opacity(0.16))
                    .frame(width: 68, height: 68)
                if let iconURL = item.resolvedIconURL ?? fallbackHeroIconURL {
                    CachedRemoteImage(url: iconURL) {
                        Text(initialLetter)
                            .font(.system(size: 23, weight: .bold, design: .rounded))
                            .foregroundStyle(accentColor)
                    }
                    .frame(width: 68, height: 68)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                } else {
                    Text(initialLetter)
                        .font(.system(size: 23, weight: .bold, design: .rounded))
                        .foregroundStyle(accentColor)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.white.opacity(isDark ? 0.24 : 0.78), lineWidth: 0.8)
            )

            VStack(alignment: .leading, spacing: 6) {
                Text(item.skinName)
                    .font(.system(size: 15.5, weight: .bold))
                    .foregroundStyle(primaryTextColor)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity, alignment: .leading)

                HStack(alignment: .center, spacing: 5) {
                    if item.isTierLocked {
                        HStack(spacing: 3) {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 9.5, weight: .bold))
                            Text(language.text(frameEffect == .tierEVO ? "modstore.tier.evo_badge" : "modstore.tier.3s_badge"))
                                .font(.system(size: 10.5, weight: .bold))
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .skinCardPillSurface(.tierLocked, accent: accentColor, isDark: isDark)
                        .fixedSize(horizontal: true, vertical: false)
                    } else if isPurchased {
                        HStack(spacing: 3) {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.system(size: 9.5, weight: .bold))
                            Text(language.text("modstore.purchased_badge"))
                                .font(.system(size: 10.5, weight: .bold))
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .skinCardPillSurface(.purchased, accent: accentColor, isDark: isDark)
                        .fixedSize(horizontal: true, vertical: false)
                    } else {
                        Text(item.modAllPriceVnd == 0 ? language.text("modstore.custom.free_price") : TotoroxCurrency.formatVND(item.modAllPriceVnd))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .skinCardPillSurface(.price, accent: accentColor, isDark: isDark)
                            .font(.system(size: 11, weight: .heavy, design: .monospaced))
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    if frameEffect != .standard {
                        Text(frameEffect.rawValue.uppercased())
                            .font(.system(size: 9.5, weight: .heavy, design: .monospaced))
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 3)
                            .skinCardPillSurface(.tierBadge(frameEffect), accent: accentColor, isDark: isDark)
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    if inCartCount > 0 {
                        Text(language.text("modstore.custom.in_cart_badge"))
                            .font(.system(size: 9.5, weight: .heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(TotoroxTheme.mintAccent, in: Capsule())
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    Spacer(minLength: 0)
                }

                HStack(spacing: 5) {
                    let cleanVer = resourceVersion.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleanVer.isEmpty {
                        Text("v\(cleanVer)")
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .skinCardPillSurface(.version, accent: accentColor, isDark: isDark)
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    HStack(spacing: 3) {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 10, weight: .bold))
                        Text("\(item.resolvedPurchaseCount)")
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .skinCardPillSurface(.neutral(secondaryText: secondaryTextColor), accent: accentColor, isDark: isDark)
                    .fixedSize(horizontal: true, vertical: false)

                    Spacer(minLength: 4)

                    if !showStackedBuyAndDownload {
                        Button {
                            onBuy()
                        } label: {
                            HStack(spacing: 3.5) {
                                Image(systemName: item.isTierLocked ? "lock.fill" : "bag.fill")
                                    .font(.system(size: 10.5, weight: .bold))
                                Text(language.text(item.isTierLocked ? "modstore.tier.locked_action" : "modstore.action.buy_short"))
                                    .font(.system(size: 11, weight: .bold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                            .background(palette.primaryButtonGradient)
                            .clipShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
                            .frame(minHeight: 38)
                            .contentShape(Rectangle())
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .buttonStyle(TotoroxPressScaleStyle())
                        .disabled(isDisabled)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if showStackedBuyAndDownload, let order = purchasedAllOrder, let onDownloadPurchased {
                VStack(spacing: 5) {
                    Button {
                        onBuy()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "bag.fill")
                                .font(.system(size: 9.5, weight: .bold))
                            Text(language.text("modstore.action.buy_short"))
                                .font(.system(size: 10.5, weight: .bold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 9)
                        .frame(minWidth: 64, minHeight: 27, maxHeight: 27)
                        .background(accentColor.opacity(isDark ? 0.22 : 0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                                .strokeBorder(accentColor.opacity(0.42), lineWidth: 0.9)
                        )
                        .contentShape(Rectangle())
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .buttonStyle(TotoroxPressScaleStyle())
                    .disabled(isDisabled)

                    Button {
                        onDownloadPurchased(order)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.down.to.line")
                                .font(.system(size: 9.5, weight: .bold))
                            Text(language.text("modstore.action.download_short"))
                                .font(.system(size: 10.5, weight: .bold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .frame(minWidth: 64, minHeight: 27, maxHeight: 27)
                        .background(palette.primaryButtonGradient)
                        .clipShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .buttonStyle(TotoroxPressScaleStyle())
                    .disabled(isDisabled)
                }
            }
        }
        .padding(14)
        .modifier(
            AnimatedSkinCardFrame(
                effect: frameEffect,
                baseFill: palette.opaqueCardFill(isDark: isDark),
                baseStroke: accentColor.opacity(0.28),
                baseStrokeWidth: 1.0,
                cornerRadius: 18,
                isDark: isDark
            )
        )
    }
}

private struct CustomSkinOverrideSheet: View {
    let skin: APIService.CustomSkinCatalogItem
    let targetSkins: [APIService.HeroTargetSkinOption]
    let pricing: APIService.CustomSkinPricing
    let balanceVnd: Int
    var realBalanceVnd: Int = 0
    var bonusBalanceVnd: Int = 0
    let existingPurchases: [APIService.CustomSkinPurchaseItem]
    var existingCartItemIDs: Set<String> = []
    let palette: CatalogScreenPalette
    let isDark: Bool
    let token: String
    let hwid: String
    let onAddToCart: (CustomSkinCartItem) -> Void
    let onOpenHistory: () -> Void
    let onPurchaseCompleted: (APIService.CustomSkinPurchaseItem) -> Void

    @Environment(\.appLanguage) private var language
    @Environment(\.dismiss) private var dismiss

    @State private var selectedMode: String = "all"
    @State private var selectedTargetIDs: Set<Int> = []
    @State private var isSubmitting: Bool = false
    @State private var statusText: String = ""
    @State private var errorMessage: String? = nil
    @State private var buildTask: Task<Void, Never>? = nil
    @State private var cachedTargets: [APIService.HeroTargetSkinOption] = []
    @State private var cachedHeroIconURL: URL? = nil

    private var accentColor: Color { palette.accent(isDark: isDark) }
    private static func isPlaceholderTargetName(_ name: String, heroName: String = "") -> Bool {
        let low = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if low.isEmpty { return true }
        if low == "ex" || low == "default" || low == "none" || low == "null" { return true }
        if low.contains("[ex]") || low.contains("[dnt]") || low.contains("未命名") { return true }
        if low.hasPrefix("ex ") || low.hasPrefix("ex_") || low.hasPrefix("ex-") { return true }
        if low.hasPrefix("skin #") { return true }
        if low.allSatisfy(\.isNumber) { return true }
        let heroLow = heroName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !heroLow.isEmpty && low == heroLow { return true }
        return false
    }

    private func computeSelectableTargets() -> [APIService.HeroTargetSkinOption] {
        var seenIDs = Set<Int>()
        let cleaned = targetSkins.filter { opt in
            guard opt.skinID != skin.skinID else { return false }
            guard seenIDs.insert(opt.skinID).inserted else { return false }
            return opt.isDefault || !Self.isPlaceholderTargetName(opt.skinName, heroName: skin.heroName)
        }
        return cleaned
    }

    private var selectableTargets: [APIService.HeroTargetSkinOption] {
        cachedTargets.isEmpty ? computeSelectableTargets() : cachedTargets
    }

    private var estimatedPriceVnd: Int {
        pricing.totalPrice(mode: selectedMode, targetCount: selectedTargetIDs.count)
    }

    private var matchingActivePurchase: APIService.CustomSkinPurchaseItem? {
        existingPurchases.first { item in
            guard item.isPurchasedActive,
                  item.heroID == skin.heroID,
                  item.sourceSkinID == skin.skinID,
                  item.overrideMode == selectedMode else {
                return false
            }
            if selectedMode == "all" {
                return true
            }
            return Set(item.targetSkinIDs) == selectedTargetIDs
        }
    }

    private var currentCartCandidate: CustomSkinCartItem {
        let sortedTargets = selectedMode == "pick" ? selectedTargetIDs.sorted() : []
        let targetNames = targetSkins
            .filter { sortedTargets.contains($0.skinID) }
            .map(\.skinName)
        let summaryText: String
        if selectedMode == "all" {
            summaryText = language.text("modstore.custom.all_targets_short")
        } else if targetNames.count <= 2 {
            summaryText = targetNames.joined(separator: ", ")
        } else {
            summaryText = "\(targetNames.prefix(2).joined(separator: ", ")) +\(targetNames.count - 2)"
        }
        return CustomSkinCartItem(
            skin: skin,
            overrideMode: selectedMode,
            targetSkinIDs: sortedTargets,
            targetSummary: summaryText,
            priceVnd: estimatedPriceVnd
        )
    }

    private var isAlreadyInCart: Bool {
        existingCartItemIDs.contains(currentCartCandidate.id)
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 12) {
                // Header: Skin nguồn + Số dư ví (tách hàng rõ ràng, không ép chữ tên skin)
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .center, spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(accentColor.opacity(0.14))
                                .frame(width: 48, height: 48)
                            if let iconURL = skin.resolvedIconURL {
                                CachedRemoteImage(url: iconURL) {
                                    Text(String(skin.skinName.prefix(1)).uppercased())
                                        .font(.system(size: 17, weight: .bold, design: .rounded))
                                        .foregroundStyle(accentColor)
                                }
                                .frame(width: 48, height: 48)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            } else {
                                Text(String(skin.skinName.prefix(1)).uppercased())
                                    .font(.system(size: 17, weight: .bold, design: .rounded))
                                    .foregroundStyle(accentColor)
                            }
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            Text(skin.skinName)
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(TotoroxTheme.textPrimary)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                            if !skin.heroName.isEmpty {
                                Text(skin.heroName)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(accentColor)
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    // Dải số dư ví riêng toàn chiều ngang để số tiền lớn không đè tên skin
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Label(language.text("account.wallet_balance_label"), systemImage: "wallet.pass.fill")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(TotoroxTheme.textSecondary)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Text(TotoroxCurrency.formatVND(balanceVnd))
                                .font(.system(size: 14, weight: .heavy, design: .monospaced))
                                .foregroundStyle(accentColor)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        if bonusBalanceVnd > 0 {
                            Text(
                                language.text(
                                    "account.wallet_breakdown_fmt",
                                    TotoroxCurrency.formatVND(realBalanceVnd),
                                    TotoroxCurrency.formatVND(bonusBalanceVnd)
                                )
                            )
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Color.orange)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(TotoroxTheme.searchBackground.opacity(0.65))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    Text(language.text("modstore.purchase.storage_notice"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .background(TotoroxTheme.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, 16)
                .padding(.top, 8)

                Picker("", selection: $selectedMode) {
                    Text(language.text("modstore.custom.mode_all")).tag("all")
                    Text(language.text("modstore.custom.mode_pick")).tag("pick")
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .disabled(isSubmitting)

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if selectedMode == "all" {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Label(language.text("modstore.custom.mode_all"), systemImage: "square.stack.3d.up.fill")
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(TotoroxTheme.textPrimary)
                                    Spacer()
                                    Text(
                                        pricing.modAllPriceVnd == 0
                                            ? language.text("modstore.custom.free_price")
                                            : TotoroxCurrency.formatVND(pricing.modAllPriceVnd)
                                    )
                                    .font(.system(size: 14.5, weight: .heavy, design: .monospaced))
                                    .foregroundStyle(accentColor)
                                }

                                Text(language.text("modstore.custom.mode_all_desc", skin.heroName))
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(TotoroxTheme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(14)
                            .background(TotoroxTheme.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        } else {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(language.text("modstore.custom.mode_pick_desc"))
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(TotoroxTheme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)

                                ViewThatFits(in: .horizontal) {
                                    HStack(spacing: 8) {
                                        Text("\(language.text("modstore.custom.entry_fee_label")): \(TotoroxCurrency.formatVND(pricing.customPickBasePriceVnd))")
                                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                                            .foregroundStyle(TotoroxTheme.textPrimary)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(accentColor.opacity(0.12), in: Capsule())
                                            .fixedSize(horizontal: true, vertical: false)

                                        Text(language.text("modstore.custom.step_fee_fmt", TotoroxCurrency.formatVND(pricing.customPickStepPriceVnd)))
                                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                                            .foregroundStyle(accentColor)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(accentColor.opacity(0.12), in: Capsule())
                                            .fixedSize(horizontal: true, vertical: false)
                                    }

                                    VStack(alignment: .leading, spacing: 6) {
                                        Text("\(language.text("modstore.custom.entry_fee_label")): \(TotoroxCurrency.formatVND(pricing.customPickBasePriceVnd))")
                                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                                            .foregroundStyle(TotoroxTheme.textPrimary)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(accentColor.opacity(0.12), in: Capsule())
                                            .fixedSize(horizontal: true, vertical: false)

                                        Text(language.text("modstore.custom.step_fee_fmt", TotoroxCurrency.formatVND(pricing.customPickStepPriceVnd)))
                                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                                            .foregroundStyle(accentColor)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(accentColor.opacity(0.12), in: Capsule())
                                            .fixedSize(horizontal: true, vertical: false)
                                    }
                                }

                                Text(language.text("modstore.custom.selected_count_fmt", Int64(selectedTargetIDs.count)))
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(accentColor)

                                LazyVStack(spacing: 8) {
                                    ForEach(selectableTargets) { target in
                                        let isChecked = selectedTargetIDs.contains(target.skinID)
                                        Button {
                                            toggleTargetSkin(target.skinID)
                                        } label: {
                                            HStack(spacing: 10) {
                                                Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                                                    .font(.system(size: 19, weight: .semibold))
                                                    .foregroundStyle(isChecked ? accentColor : TotoroxTheme.textSecondary.opacity(0.45))

                                                if let targetIconURL = target.resolvedIconURL ?? cachedHeroIconURL ?? skin.resolvedHeroIconURL {
                                                    CachedRemoteImage(url: targetIconURL) {
                                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                            .fill(accentColor.opacity(0.12))
                                                    }
                                                    .frame(width: 34, height: 34)
                                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                                }

                                                Text(target.skinName)
                                                    .font(.system(size: 13.5, weight: .bold))
                                                    .foregroundStyle(TotoroxTheme.textPrimary)
                                                    .lineLimit(2)
                                                    .fixedSize(horizontal: false, vertical: true)
                                                    .multilineTextAlignment(.leading)

                                                Spacer(minLength: 4)
                                                if target.isDefault {
                                                    Text(language.text("modstore.custom.default_slot_tag"))
                                                        .font(.system(size: 10, weight: .bold))
                                                        .foregroundStyle(accentColor)
                                                        .padding(.horizontal, 7)
                                                        .padding(.vertical, 3)
                                                        .background(accentColor.opacity(0.14), in: Capsule())
                                                        .fixedSize(horizontal: true, vertical: false)
                                                }
                                            }
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 9)
                                            .background(isChecked ? accentColor.opacity(0.08) : TotoroxTheme.pageBackground)
                                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                        }
                                        .buttonStyle(TotoroxPressScaleStyle())
                                        .disabled(isSubmitting)
                                    }
                                }
                            }
                            .padding(14)
                            .background(TotoroxTheme.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }

                        if isSubmitting {
                            HStack(spacing: 10) {
                                ProgressView()
                                    .tint(accentColor)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(statusText.isEmpty ? language.text("modstore.custom.building_status") : statusText)
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(TotoroxTheme.textPrimary)
                                    Text(language.text("modstore.custom.no_charge_note"))
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(TotoroxTheme.textSecondary)
                                }
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(accentColor.opacity(0.10))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 2)
                    .padding(.bottom, 8)
                }
                .scrollDismissesKeyboard(.interactively)

                if let err = errorMessage {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Color.red)
                        Text(err)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Color.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(.horizontal, 16)
                }

                // Footer CTA
                VStack(spacing: 10) {
                    if matchingActivePurchase != nil {
                        Text(language.text("modstore.custom.already_owned_note"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(TotoroxTheme.mintAccent)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        Button {
                            onOpenHistory()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "clock.arrow.circlepath")
                                Text(language.text("modstore.custom.open_from_history"))
                            }
                            .font(.system(size: 14.5, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(palette.primaryButtonGradient)
                            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                        }
                        .buttonStyle(TotoroxPressScaleStyle())
                    } else {
                        let pickInvalid = selectedMode == "pick" && selectedTargetIDs.isEmpty
                        let shortAmount = max(0, estimatedPriceVnd - balanceVnd)

                        HStack {
                            Text(language.text("modstore.custom.total_label"))
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(TotoroxTheme.textSecondary)
                            Spacer()
                            Text(estimatedPriceVnd == 0 ? language.text("modstore.custom.free_price") : TotoroxCurrency.formatVND(estimatedPriceVnd))
                                .font(.system(size: 17, weight: .black, design: .monospaced))
                                .foregroundStyle(accentColor)
                        }

                        if shortAmount > 0 {
                            Text(language.text("modstore.purchase.insufficient_fmt", TotoroxCurrency.formatVND(shortAmount)))
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(Color.red)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        HStack(spacing: 10) {
                            Button {
                                if pickInvalid {
                                    errorMessage = language.text("modstore.custom.pick_empty_error")
                                    return
                                }
                                onAddToCart(currentCartCandidate)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: isAlreadyInCart ? "checkmark.circle.fill" : "cart.badge.plus")
                                        .font(.system(size: 13, weight: .bold))
                                    Text(language.text(isAlreadyInCart ? "modstore.custom.in_cart_badge" : "modstore.custom.add_to_cart"))
                                        .font(.system(size: 13.5, weight: .bold))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.85)
                                }
                                .foregroundStyle(isAlreadyInCart ? TotoroxTheme.mintAccent : accentColor)
                                .frame(maxWidth: .infinity)
                                .frame(height: 46)
                                .background((isAlreadyInCart ? TotoroxTheme.mintAccent : accentColor).opacity(0.13))
                                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .strokeBorder((isAlreadyInCart ? TotoroxTheme.mintAccent : accentColor).opacity(0.35), lineWidth: 1)
                                )
                            }
                            .buttonStyle(TotoroxPressScaleStyle())
                            .disabled(isSubmitting || pickInvalid)

                            Button {
                                submitOrder()
                            } label: {
                                HStack(spacing: 6) {
                                    if isSubmitting {
                                        ProgressView()
                                            .tint(.white)
                                    } else {
                                        Image(systemName: "wand.and.stars")
                                    }
                                    Text(
                                        estimatedPriceVnd == 0
                                            ? language.text("modstore.custom.build_now_free")
                                            : language.text("modstore.custom.build_now_fmt", TotoroxCurrency.formatVND(estimatedPriceVnd))
                                    )
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.82)
                                }
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 46)
                                .background(palette.primaryButtonGradient)
                                .opacity((isSubmitting || pickInvalid || shortAmount > 0) ? 0.55 : 1.0)
                                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                            }
                            .buttonStyle(TotoroxPressScaleStyle())
                            .disabled(isSubmitting || pickInvalid || shortAmount > 0)
                        }
                    }
                }
                .padding(16)
                .background(TotoroxTheme.cardBackground)
            }
            .background(TotoroxTheme.pageBackground.ignoresSafeArea())
            .navigationTitle(language.text("modstore.custom.sheet_title"))
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(isSubmitting)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(language.text("common.cancel")) {
                        buildTask?.cancel()
                        dismiss()
                    }
                    .disabled(isSubmitting)
                }
            }
            .onAppear {
                if cachedTargets.isEmpty {
                    cachedTargets = computeSelectableTargets()
                }
                if cachedHeroIconURL == nil {
                    cachedHeroIconURL = skin.resolvedHeroIconURL
                }
                if selectedTargetIDs.isEmpty {
                    if let def = selectableTargets.first(where: \.isDefault) ?? selectableTargets.first {
                        selectedTargetIDs = [def.skinID]
                    }
                }
                let hasActiveAll = existingPurchases.contains {
                    $0.isPurchasedActive
                        && $0.heroID == skin.heroID
                        && $0.sourceSkinID == skin.skinID
                        && $0.overrideMode == "all"
                }
                if hasActiveAll {
                    selectedMode = "pick"
                }
            }
            .onDisappear {
                buildTask?.cancel()
            }
        }
    }

    private func toggleTargetSkin(_ skinID: Int) {
        if selectedTargetIDs.contains(skinID) {
            if selectedTargetIDs.count <= 1 {
                errorMessage = language.text("modstore.custom.pick_empty_error")
                return
            }
            selectedTargetIDs.remove(skinID)
            errorMessage = nil
        } else {
            selectedTargetIDs.insert(skinID)
            errorMessage = nil
        }
    }

    private func submitOrder() {
        guard !isSubmitting else { return }
        if selectedMode == "pick" && selectedTargetIDs.isEmpty {
            errorMessage = language.text("modstore.custom.pick_empty_error")
            return
        }
        errorMessage = nil
        isSubmitting = true
        statusText = language.text("modstore.custom.building_status")
        let targetIDs = selectedMode == "pick" ? selectedTargetIDs.sorted() : []

        buildTask?.cancel()
        buildTask = Task {
            let orderRes = await APIService.shared.submitCustomSkinOrder(
                heroID: skin.heroID,
                sourceSkinID: skin.skinID,
                overrideMode: selectedMode,
                targetSkinIDs: targetIDs,
                token: token,
                hwid: hwid
            )
            if Task.isCancelled { return }

            switch orderRes {
            case .failure(let err):
                await MainActor.run {
                    isSubmitting = false
                    errorMessage = err.localizedDescription
                }
            case .success(let resp):
                if resp.status == "completed", let purchase = resp.purchase {
                    await MainActor.run {
                        isSubmitting = false
                        onPurchaseCompleted(purchase)
                    }
                    return
                }
                guard let jobID = resp.jobID, !jobID.isEmpty else {
                    await MainActor.run {
                        isSubmitting = false
                        errorMessage = resp.message ?? language.text("modstore.custom.timeout_error")
                    }
                    return
                }

                for _ in 0..<100 {
                    if Task.isCancelled { return }
                    try? await Task.sleep(nanoseconds: 900_000_000)
                    if Task.isCancelled { return }
                    let jobRes = await APIService.shared.fetchCustomSkinJob(
                        jobID: jobID,
                        token: token,
                        hwid: hwid
                    )
                    switch jobRes {
                    case .success(let job):
                        if job.status == "completed", let purchase = job.purchase {
                            await MainActor.run {
                                isSubmitting = false
                                onPurchaseCompleted(purchase)
                            }
                            return
                        } else if job.status == "failed" {
                            await MainActor.run {
                                isSubmitting = false
                                errorMessage = job.error ?? job.message ?? language.text("modstore.custom.timeout_error")
                            }
                            return
                        }
                    case .failure:
                        continue
                    }
                }

                await MainActor.run {
                    isSubmitting = false
                    errorMessage = language.text("modstore.custom.timeout_error")
                }
            }
        }
    }
}
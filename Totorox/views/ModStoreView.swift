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
    let url: URL
}

private struct DownloadedCatalogMod: Identifiable {
    let id = UUID()
    let url: URL?
    let name: String
    let isSuccess: Bool
    let errorMessage: String?
    let retryItems: [ModCatalogItem]
    let retryDestination: ModDestinationAction
}

private struct PendingModPurchase: Identifiable {
    let id = UUID()
    let items: [ModCatalogItem]
    let autoDownloadAfterPurchase: Bool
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

struct ModStoreView: View {
    var isEmbedded: Bool = false
    var config: ModStoreSectionConfig = .aovModSkin
    @Environment(\.appLanguage) private var language
    @ObservedObject private var license = LicenseManager.shared
    @ObservedObject private var themeManager = ThemeManager.shared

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
    @State private var categoryFilter: ModCategoryFilter = .all
    @State private var aovHeroFilter: AOVHeroFilter = .all
    @State private var sortOption: ModSortOption = .newest
    @State private var selectedIDs: Set<Int> = []

    // Cart & 3-Day Purchased Storage (AOV Mod Skin)
    @State private var cartIDs: [Int] = []
    @State private var purchasedMods: [ModCatalogItem] = []
    @State private var showCartSheet: Bool = false
    @State private var cartSheetInitialTab: Int = 0
    @State private var pendingPurchase: PendingModPurchase? = nil
    @State private var noticePrompt: ModStoreNoticePrompt? = nil
    @State private var isPurchasing: Bool = false

    @State private var isLoading: Bool = false
    @State private var errorMessage: String? = nil
    @State private var alertMessage: String? = nil
    @State private var activeShareItem: ModShareItem? = nil
    @State private var downloadedMod: DownloadedCatalogMod? = nil
    @State private var pendingDownloadedFileURL: URL? = nil
    @State private var overwriteDownloadedFile = false

    // Download Progress State
    @State private var isDownloading: Bool = false
    @State private var downloadTitle: String = ""
    @State private var downloadByteSummary: String = ""
    @State private var downloadFraction: Double = 0.0
    @State private var activeDownloadTask: Task<Void, Never>? = nil

    private var filteredHeroes: [AOVHeroCatalogItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matched = aovHeroes.filter { hero in
            if aovHeroFilter == .withMods, hero.modCount == 0 {
                return false
            }
            guard !query.isEmpty else { return true }
            return hero.name.lowercased().contains(query) || String(hero.heroID).contains(query)
        }
        return matched.sorted { lhs, rhs in
            if (lhs.modCount > 0) != (rhs.modCount > 0) {
                return lhs.modCount > 0
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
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
            if isAOVCatalog {
                selectedIDs.removeAll()
                categoryFilter = .all
                aovHeroFilter = .all
            }
            refreshCachedState()
            if mods.isEmpty && !isLoading {
                loadMods()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: ModStoreCache.didChangeNotification)) { _ in
            refreshCachedState()
        }
        .sheet(item: $activeShareItem, onDismiss: cleanupActiveShareFile) { item in
            ActivityViewControllerWrapper(activityItems: [item.url])
                .preferredColorScheme(themeManager.mode.colorScheme)
        }
        .sheet(isPresented: $showCartSheet) {
            AOVModCartSheet(
                cartMods: cartMods,
                purchasedMods: purchasedMods,
                balanceVnd: license.balanceVnd,
                palette: config.palette,
                isDark: isDarkMode,
                isBusy: isPurchasing || isDownloading,
                initialTab: cartSheetInitialTab,
                pendingPurchase: $pendingPurchase,
                noticePrompt: $noticePrompt,
                errorMessage: $alertMessage,
                onRemoveFromCart: { id in
                    cartIDs.removeAll { $0 == id }
                },
                onClearCart: {
                    cartIDs.removeAll()
                },
                onCheckoutCart: {
                    initiateBatchPurchase(items: cartMods)
                },
                onConfirmPurchase: { req in
                    performPurchase(items: req.items, autoDownload: req.autoDownloadAfterPurchase)
                },
                onDownloadMod: { mod in
                    showCartSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        executeBatch(items: [mod], destination: .download)
                    }
                },
                onOverwriteMod: { mod in
                    showCartSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        executeBatch(items: [mod], destination: .overwrite)
                    }
                },
                onMergeMods: { items in
                    showCartSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        executeBatch(items: items, destination: .merge)
                    }
                },
                onRefreshPurchased: {
                    Task { await refreshPurchasedOnly() }
                }
            )
            .preferredColorScheme(themeManager.mode.colorScheme)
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
                        performPurchase(items: req.items, autoDownload: req.autoDownloadAfterPurchase)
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
                    onShare: {
                        if let fileURL = resultItem.url {
                            activeShareItem = ModShareItem(url: fileURL)
                        }
                    },
                    onRetry: {
                        let retryItems = resultItem.retryItems
                        let retryDest = resultItem.retryDestination
                        dismissDownloadResult(overwrite: false)
                        executeBatch(items: retryItems, destination: retryDest)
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

    @ViewBuilder
    private func catalogContent(width: CGFloat) -> some View {
        if isAOVCatalog {
            VStack(spacing: 0) {
                catalogHeader
                    .padding(.horizontal, 16)
                    .padding(.top, isEmbedded ? 4 : 10)
                    .padding(.bottom, 12)

                ScrollView(.vertical, showsIndicators: false) {
                    filterAndCatalogCard
                        .padding(.horizontal, 16)
                        .padding(.bottom, showBottomDock ? 16 : 32)
                        .frame(width: width > 0 ? width : nil)
                }
                .refreshable {
                    await Task {
                        await fetchCatalogAsync()
                    }.value
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 16) {
                    catalogHeader
                    filterAndCatalogCard
                }
                .padding(.horizontal, 16)
                .padding(.top, isEmbedded ? 4 : 10)
                .padding(.bottom, showBottomDock ? 16 : 32)
                .frame(width: width > 0 ? width : nil)
            }
            .refreshable {
                await Task {
                    await fetchCatalogAsync()
                }.value
            }
        }
    }

    private var catalogHeader: some View {
        ModStoreHeaderCard(
            title: language.text(config.titleKey),
            iconName: config.iconName,
            palette: config.palette,
            totalCount: mods.count,
            cachedCount: cachedIDs.count
        )
    }

    // MARK: - Search, Category Filter & Catalog List Card

    private var filterAndCatalogCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(cardTextSecondary)

                    TextField(
                        "",
                        text: $searchText,
                        prompt: Text(language.text("modstore.search.placeholder"))
                            .foregroundColor(cardTextSecondary)
                    )
                    .font(.system(size: 14))
                    .foregroundStyle(cardTextPrimary)
                    .tint(accentColor)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 15))
                                .foregroundStyle(cardTextSecondary)
                                .frame(width: 36, height: 36)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(language.text("modstore.search.clear"))
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 44)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(config.palette.glassCardFill(isDark: isDarkMode))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(config.palette.glassCardBorder(isDark: isDarkMode), lineWidth: 0.9)
                )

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
                        .frame(width: 44, height: 44)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(config.palette.glassCardFill(isDark: isDarkMode))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(config.palette.glassCardBorder(isDark: isDarkMode), lineWidth: 0.9)
                        )
                }
                .disabled(isDownloading)

                Button {
                    loadMods()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(accentColor)
                        .frame(width: 44, height: 44)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(config.palette.glassCardFill(isDark: isDarkMode))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(config.palette.glassCardBorder(isDark: isDarkMode), lineWidth: 0.9)
                        )
                }
                .buttonStyle(.plain)
                .disabled(isLoading || isDownloading)
                .accessibilityLabel(language.text("folders.refresh"))
            }

            if isAOVCatalog {
                HStack(spacing: 8) {
                    ForEach(AOVHeroFilter.allCases) { filter in
                        let isSelected = aovHeroFilter == filter
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                aovHeroFilter = filter
                            }
                        } label: {
                            Text(filter == .all
                                ? (language == .vietnamese ? "Tất cả" : language.text("modstore.filter.all"))
                                : language.text("modstore.filter.with_mods"))
                                .font(.system(size: 12.5, weight: isSelected ? .bold : .semibold))
                                .foregroundStyle(isSelected ? .white : cardTextPrimary)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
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
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                    Spacer(minLength: 0)

                    // Cart Button on the exact same row as Tất cả & Có mod
                    Button {
                        cartSheetInitialTab = (cartMods.isEmpty && !purchasedMods.isEmpty) ? 1 : 0
                        showCartSheet = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "cart.fill")
                                .font(.system(size: 11.5, weight: .bold))
                            Text(language.text("modstore.cart.button"))
                                .font(.system(size: 12.5, weight: .bold))
                                .lineLimit(1)
                            if !cartMods.isEmpty {
                                Text("\(cartMods.count)")
                                    .font(.system(size: 10.5, weight: .heavy, design: .monospaced))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(Color.white.opacity(0.26))
                                    .clipShape(Capsule())
                            } else if !purchasedMods.isEmpty {
                                Text("\(purchasedMods.count)")
                                    .font(.system(size: 10.5, weight: .heavy, design: .monospaced))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(accentColor.opacity(0.18))
                                    .foregroundStyle(accentColor)
                                    .clipShape(Capsule())
                            }
                        }
                        .foregroundStyle(!cartMods.isEmpty ? .white : cardTextPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background {
                            if !cartMods.isEmpty {
                                config.palette.primaryButtonGradient
                            } else {
                                config.palette.glassCardFill(isDark: isDarkMode)
                            }
                        }
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    !cartMods.isEmpty ? Color.white.opacity(0.26) : config.palette.glassCardBorder(isDark: isDarkMode),
                                    lineWidth: 0.85
                                )
                        )
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                if let tier = license.membershipTier {
                    aovMembershipTierBanner(tier)
                }
            }

            if config.showCategoryFilterPills && !isAOVCatalog {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(ModCategoryFilter.allCases) { filter in
                            if filter != .cached || !cachedIDs.isEmpty || categoryFilter == .cached {
                                let isSelected = (categoryFilter == filter)
                                let count = countForFilter(filter)
                                Button {
                                    withAnimation(.easeInOut(duration: 0.18)) {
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
                                    .padding(.vertical, 7)
                                    .background {
                                        if isSelected {
                                            config.palette.primaryButtonGradient
                                        } else {
                                            config.palette.glassCardFill(isDark: isDarkMode)
                                        }
                                    }
                                    .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            Divider()
                .overlay(TotoroxTheme.dividerColor)

            if isAOVCatalog, let hero = selectedHero {
                HStack(spacing: 10) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            selectedHero = nil
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 11.5, weight: .bold))
                            Text(language == .vietnamese ? "Danh sách tướng" : "Heroes")
                                .font(.system(size: 12.5, weight: .bold))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(config.palette.glassCardFill(isDark: isDarkMode), in: Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(config.palette.glassCardBorder(isDark: isDarkMode), lineWidth: 1.0)
                        )
                        .foregroundStyle(accentColor)
                    }
                    .buttonStyle(.plain)

                    Text(hero.name)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(cardTextPrimary)

                    Spacer()
                }
            }

            if isLoading && mods.isEmpty && aovHeroes.isEmpty {
                loadingSkeletonState
            } else if let errorMessage, mods.isEmpty && aovHeroes.isEmpty {
                errorStateView(message: errorMessage)
            } else if isAOVCatalog && selectedHero == nil {
                if filteredHeroes.isEmpty {
                    emptyStateView
                } else {
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 10),
                            GridItem(.flexible(), spacing: 10)
                        ],
                        spacing: 10
                    ) {
                        ForEach(filteredHeroes) { hero in
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    selectedHero = hero
                                }
                            } label: {
                                AOVHeroCatalogCard(
                                    hero: hero,
                                    palette: config.palette,
                                    isDark: isDarkMode,
                                    language: language
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            } else if filteredMods.isEmpty {
                emptyStateView
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(filteredMods) { item in
                        ModStoreItemRow(
                            item: item,
                            isAOVCatalog: isAOVCatalog,
                            palette: config.palette,
                            isDark: isDarkMode,
                            isSelected: selectedIDs.contains(item.id),
                            isCached: cachedIDs.contains(item.id),
                            isInCart: cartIDs.contains(item.id),
                            isDisabled: isDownloading || isPurchasing,
                            onToggleSelect: {
                                toggleSelection(item.id)
                            },
                            onToggleCart: {
                                toggleCartItem(item)
                            },
                            onDownload: {
                                handlePrimaryModAction(item)
                            },
                            onQuickOverwrite: {
                                executeBatch(items: [item], destination: .overwrite)
                            },
                            onQuickMerge: {
                                executeBatch(items: [item], destination: .merge)
                            },
                            onQuickShare: {
                                executeBatch(items: [item], destination: .share)
                            },
                            onDeleteCached: {
                                ModStoreCache.shared.removeCachedFile(for: item.id)
                                refreshCachedState()
                            }
                        )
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
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .glassCardSurface(palette: config.palette, isDark: isDarkMode, cornerRadius: 18)
    }

    private var emptyStateView: some View {
        VStack(spacing: 8) {
            Image(systemName: "shippingbox")
                .font(.system(size: 30))
                .foregroundStyle(cardTextSecondary.opacity(0.6))
            Text(language.text("modstore.empty"))
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(cardTextSecondary)
                .multilineTextAlignment(.center)

            if !searchText.isEmpty || categoryFilter != .all || aovHeroFilter != .all {
                Button(language.text("modstore.reset_filter")) {
                    searchText = ""
                    categoryFilter = .all
                    aovHeroFilter = .all
                }
                .font(.system(size: 12.5, weight: .bold))
                .foregroundStyle(accentColor)
                .padding(.top, 2)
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
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        ProgressView()
                            .tint(accentColor)
                            .scaleEffect(0.85)
                        Text(downloadTitle)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(cardTextPrimary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Button(language.text("common.cancel")) {
                            cancelActiveDownload()
                        }
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color.red)
                    }

                    ProgressView(value: min(max(downloadFraction, 0.03), 1.0), total: 1.0)
                        .tint(accentColor)

                    if !downloadByteSummary.isEmpty {
                        HStack {
                            Text(downloadByteSummary)
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundStyle(cardTextSecondary)
                            Spacer()
                            Text("\(Int(min(max(downloadFraction, 0.0), 1.0) * 100))%")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(accentColor)
                        }
                    }
                }
            } else {
                let selectedItems = selectedModsList
                let count = selectedItems.count
                let newCost = uncachedSelectedCount

                HStack(spacing: 8) {
                    Text(language.text("modstore.selected_summary", count))
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(cardTextPrimary)

                    Text("•")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(cardTextSecondary)

                    Text(
                        newCost == 0
                            ? language.text("modstore.quota_cached_free")
                            : language.text("modstore.quota_cost_count", newCost)
                    )
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(accentColor)

                    Spacer()

                    Button(language.text("modstore.clear_selection")) {
                        selectedIDs.removeAll()
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(cardTextSecondary)
                    .buttonStyle(.plain)
                }

                if count == 1, let single = selectedItems.first {
                    let isAlreadyCached = cachedIDs.contains(single.id)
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
                    .buttonStyle(.plain)

                    HStack(spacing: 8) {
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
                            .foregroundStyle(accentColor)
                            .frame(maxWidth: .infinity)
                            .frame(height: 38)
                            .background(accentColor.opacity(0.13))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button {
                            executeBatch(items: [single], destination: .share)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text(language.text("modstore.action.share_zip_short"))
                                    .font(.system(size: 12.5, weight: .bold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(cardTextPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 38)
                            .background(cardInnerSurface)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                } else if count >= 2 {
                    Button {
                        executeBatch(items: selectedItems, destination: .merge)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "square.stack.3d.up.fill")
                                .font(.system(size: 14, weight: .bold))
                            Text(
                                language.text(
                                    newCost == 0
                                        ? "modstore.action.cached_merge"
                                        : "modstore.action.download_merge",
                                    count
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
                    .buttonStyle(.plain)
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
    private func fetchCatalogAsync() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil

        async let catalogTask = APIService.shared.fetchModCatalog(
            search: "",
            category: config.serverCategoryQuery,
            token: license.authToken,
            hwid: license.deviceIdentifier
        )

        var heroesResult: Result<[AOVHeroCatalogItem], APIServiceError>? = nil
        var purchasedResult: Result<[ModCatalogItem], APIServiceError>? = nil
        if isAOVCatalog {
            async let heroesFetch = APIService.shared.fetchAOVHeroes(
                token: license.authToken,
                hwid: license.deviceIdentifier
            )
            async let purchasedFetch = APIService.shared.fetchPurchasedMods(
                token: license.authToken,
                hwid: license.deviceIdentifier
            )
            heroesResult = await heroesFetch
            purchasedResult = await purchasedFetch
        }
        let result = await catalogTask

        isLoading = false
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
            errorMessage = error.localizedDescription
            if !mods.isEmpty {
                alertMessage = error.localizedDescription
            }
        }

        if isAOVCatalog, let purchasedResult, case .success(let owned) = purchasedResult {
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
        }
    }

    private static func synthesizeHeroes(from items: [ModCatalogItem]) -> [AOVHeroCatalogItem] {
        var grouped: [Int: (name: String, iconURL: String?, count: Int)] = [:]
        for item in items {
            guard let hid = item.heroID, hid > 0 else { continue }
            let cleanName = item.heroName.trimmingCharacters(in: .whitespacesAndNewlines)
            let existing = grouped[hid]
            let resolvedName = (existing?.name.isEmpty == false) ? existing!.name : (cleanName.isEmpty ? "#\(hid)" : cleanName)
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
        downloadFraction = 0.0
    }

    private func aovMembershipTierBanner(_ tier: MembershipTierSummary) -> some View {
        let tierTint = Color(hexString: tier.badgeColor, fallback: accentColor)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: "crown.fill")
                        .font(.system(size: 10.5, weight: .bold))
                    Text(tier.tierName)
                        .font(.system(size: 11.5, weight: .heavy))
                }
                .foregroundStyle(tierTint)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(tierTint.opacity(0.15), in: Capsule())

                if let price = tier.modPriceVnd {
                    Text(language.text("modstore.tier.price_fmt", TotoroxCurrency.formatVND(price)))
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(cardTextPrimary)
                }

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
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(cardTextSecondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(config.palette.glassCardFill(isDark: isDarkMode), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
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
        let tierName = license.membershipTier?.tierName ?? language.text("modstore.tier.basic")
        let frameLabel = (item.frameEffect ?? "3S").uppercased()
        let msg: String
        if let minTopup = item.requiredTopupVnd ?? license.membershipTier?.min3sTopupVnd {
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
        guard isAOVCatalog else {
            executeBatch(items: [item], destination: .download)
            return
        }
        if item.isTierLocked {
            presentTierLockedAlert(for: item)
            return
        }
        if item.isPurchasedActive || item.resolvedPriceVnd <= 0 {
            executeBatch(items: [item], destination: .download)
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
            pendingPurchase = PendingModPurchase(items: [item], autoDownloadAfterPurchase: true)
        }
    }

    private func initiateBatchPurchase(items: [ModCatalogItem]) {
        guard !items.isEmpty, !isPurchasing else { return }
        let need = items.reduce(0) { $0 + $1.resolvedPriceVnd }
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
        pendingPurchase = PendingModPurchase(items: items, autoDownloadAfterPurchase: false)
    }

    private func performPurchase(items: [ModCatalogItem], autoDownload: Bool) {
        guard !items.isEmpty, !isPurchasing else { return }
        isPurchasing = true
        pendingPurchase = nil
        let targetIDs = items.map(\.id)

        Task {
            let res = await APIService.shared.purchaseMods(
                modIDs: targetIDs,
                token: license.authToken,
                hwid: license.deviceIdentifier
            )
            await refreshPurchasedOnly()
            let updatedCatalog = await APIService.shared.fetchModCatalog(
                search: "",
                category: config.serverCategoryQuery,
                token: license.authToken,
                hwid: license.deviceIdentifier
            )
            await MainActor.run {
                self.isPurchasing = false
                if case .success(let catalogItems) = updatedCatalog {
                    self.mods = catalogItems
                }
                switch res {
                case .success:
                    let boughtSet = Set(targetIDs)
                    self.cartIDs.removeAll { boughtSet.contains($0) }
                    if autoDownload, let single = items.first {
                        self.executeBatch(items: [single], destination: .download)
                    } else {
                        self.cartSheetInitialTab = 1
                        self.showCartSheet = true
                    }
                case .failure(let err):
                    self.alertMessage = err.localizedDescription
                }
            }
        }
    }

    private func refreshPurchasedOnly() async {
        let res = await APIService.shared.fetchPurchasedMods(
            token: license.authToken,
            hwid: license.deviceIdentifier
        )
        if case .success(let owned) = res {
            await MainActor.run {
                self.purchasedMods = owned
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

    private func resolvedDownloadFileName(for item: ModCatalogItem) -> String {
        guard isAOVCatalog else { return item.fileName }
        let baseName = resolvedDisplayName(for: item)
        let ext = URL(fileURLWithPath: item.exportFileName).pathExtension
        let finalExt = ext.isEmpty ? "zip" : ext
        return "\(baseName).\(finalExt)"
    }

    private func executeBatch(items: [ModCatalogItem], destination: ModDestinationAction) {
        guard !items.isEmpty, !isDownloading else { return }
        if destination == .merge, items.contains(where: \.isTotoPackage) {
            alertMessage = language.text("modstore.error.toto_merge_unsupported")
            return
        }

        let activeLanguage = language
        isDownloading = true
        downloadFraction = 0.02
        downloadByteSummary = ""
        downloadTitle = activeLanguage.text("modstore.downloading_item", 1, items.count, items[0].name)

        let task = Task {
            var resolvedURLs: [URL] = []
            var didConsumeRemoteQuota = false
            var preserveAOVStagedFiles = false
            defer {
                if isAOVCatalog && !preserveAOVStagedFiles {
                    resolvedURLs.forEach { try? FileManager.default.removeItem(at: $0) }
                }
            }

            for (index, item) in items.enumerated() {
                if Task.isCancelled { return }

                if !isAOVCatalog, let localURL = ModStoreCache.shared.cachedFileURL(for: item) {
                    resolvedURLs.append(localURL)
                    await MainActor.run {
                        self.downloadFraction = Double(index + 1) / Double(items.count)
                    }
                    continue
                }

                await MainActor.run {
                    self.downloadTitle = activeLanguage.text(
                        "modstore.downloading_item",
                        index + 1,
                        items.count,
                        item.name
                    )
                    let baseFrac = Double(index) / Double(items.count)
                    self.downloadFraction = max(0.03, baseFrac)
                    self.downloadByteSummary = ByteCountFormatter.string(fromByteCount: item.fileSize, countStyle: .file)
                }

                let itemTotal = max(Int64(1), item.fileSize)
                let totalCount = items.count
                let itemIndex = index

                let verifiedGateID: String?
                if isAOVCatalog {
                    // Mod Skin AOV không yêu cầu vượt link lấy file
                    verifiedGateID = nil
                } else {
                    do {
                        verifiedGateID = try await CatalogLinkGateManager.shared.requireVerifiedGate(
                            action: .modDownload,
                            featureTitle: item.name,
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
                                items: items,
                                failedItem: item,
                                destination: destination,
                                message: error.localizedDescription
                            )
                        }
                        return
                    }
                }

                guard !Task.isCancelled else { return }
                let downloadResult = await APIService.shared.downloadModFile(
                    modId: item.id,
                    fileName: resolvedDownloadFileName(for: item),
                    expectedBytes: item.fileSize,
                    token: license.authToken,
                    hwid: license.deviceIdentifier,
                    gateID: verifiedGateID
                ) { completed, expected in
                    let effectiveTotal = expected > 0 ? expected : itemTotal
                    let itemPct = min(max(Double(completed) / Double(max(1, effectiveTotal)), 0.0), 1.0)
                    let overallPct = (Double(itemIndex) + itemPct) / Double(max(1, totalCount))
                    let doneText = ByteCountFormatter.string(fromByteCount: completed, countStyle: .file)
                    let totalText = ByteCountFormatter.string(fromByteCount: effectiveTotal, countStyle: .file)
                    Task { @MainActor in
                        guard self.isDownloading else { return }
                        self.downloadFraction = overallPct
                        self.downloadByteSummary = "\(doneText) / \(totalText)"
                    }
                }

                if Task.isCancelled {
                    if case .success(let stagedURL) = downloadResult, isAOVCatalog {
                        try? FileManager.default.removeItem(at: stagedURL)
                    }
                    return
                }

                switch downloadResult {
                case .success(let stagedURL):
                    if isAOVCatalog {
                        didConsumeRemoteQuota = true
                        do {
                            try ModStoreCache.shared.validateDownloadedFile(at: stagedURL, for: item)
                            resolvedURLs.append(stagedURL)
                        } catch {
                            try? FileManager.default.removeItem(at: stagedURL)
                            await LicenseManager.shared.refresh()
                            await MainActor.run {
                                self.finishDownloadFlow()
                                self.presentDownloadFailure(
                                    items: items,
                                    failedItem: item,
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
                            let cachedURL = try ModStoreCache.shared.storeDownloadedFile(from: stagedURL, for: item)
                            resolvedURLs.append(cachedURL)
                            didConsumeRemoteQuota = true
                            await MainActor.run {
                                if let idx = self.mods.firstIndex(where: { $0.id == item.id }) {
                                    self.mods[idx].downloadCount += 1
                                }
                                self.refreshCachedState()
                            }
                        } catch {
                            if didConsumeRemoteQuota {
                                await LicenseManager.shared.refresh()
                            }
                            await MainActor.run {
                                self.finishDownloadFlow()
                                self.presentDownloadFailure(
                                    items: items,
                                    failedItem: item,
                                    destination: destination,
                                    message: error.localizedDescription
                                )
                            }
                            return
                        }
                    }

                case .failure(let error):
                    await LicenseManager.shared.refresh()
                    await MainActor.run {
                        let wasCancelled = Task.isCancelled
                        self.finishDownloadFlow()
                        if !wasCancelled {
                            self.presentDownloadFailure(
                                items: items,
                                failedItem: item,
                                destination: destination,
                                message: error.localizedDescription
                            )
                        }
                    }
                    return
                }
            }

            if didConsumeRemoteQuota {
                await LicenseManager.shared.refresh()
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
                        self.overwriteDownloadedFile = false
                        self.downloadedMod = DownloadedCatalogMod(
                            url: first,
                            name: self.resolvedDisplayName(for: items[0]),
                            isSuccess: true,
                            errorMessage: nil,
                            retryItems: items,
                            retryDestination: destination
                        )
                    }
                case .overwrite:
                    if let first = resolvedURLs.first {
                        AppNavigationCoordinator.shared.navigateToOverwrite(
                            patchURL: first,
                            bundleID: self.config.targetBundleID,
                            deletePatchAfterUse: self.isAOVCatalog
                        )
                    }
                case .merge:
                    AppNavigationCoordinator.shared.navigateToMerge(modURLs: resolvedURLs)
                case .share:
                    if let first = resolvedURLs.first {
                        self.activeShareItem = ModShareItem(url: first)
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
        downloadFraction = 0.0
    }

    @MainActor
    private func cleanupActiveShareFile() {
        activeShareItem = nil
    }

    @MainActor
    private func presentDownloadFailure(
        items: [ModCatalogItem],
        failedItem: ModCatalogItem,
        destination: ModDestinationAction,
        message: String
    ) {
        pendingDownloadedFileURL = nil
        overwriteDownloadedFile = false
        downloadedMod = DownloadedCatalogMod(
            url: nil,
            name: resolvedDisplayName(for: failedItem),
            isSuccess: false,
            errorMessage: message,
            retryItems: items,
            retryDestination: destination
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
        pendingDownloadedFileURL = nil
        if overwriteDownloadedFile {
            AppNavigationCoordinator.shared.navigateToOverwrite(
                patchURL: url,
                bundleID: config.targetBundleID,
                deletePatchAfterUse: true
            )
        } else {
            try? FileManager.default.removeItem(at: url)
        }
        overwriteDownloadedFile = false
    }
}

private struct ModPurchaseConfirmDialogCard: View {
    let request: PendingModPurchase
    let onConfirm: () -> Void
    let onCancel: () -> Void
    @Environment(\.appLanguage) private var language

    var body: some View {
        let total = request.items.reduce(0) { $0 + $1.resolvedPriceVnd }
        TotoroxDialogCard(
            icon: "bag.fill",
            tone: .mint,
            title: language.text("modstore.purchase.confirm_title"),
            message: language.text("modstore.purchase.storage_notice"),
            highlightText: language.text(
                "modstore.purchase.total_summary_fmt",
                Int64(request.items.count),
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
                .buttonStyle(.plain)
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
        .buttonStyle(.plain)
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
        .buttonStyle(.plain)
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

    var body: some View {
        VibrantHeroHeaderCard(title: title, iconName: iconName, palette: palette) {
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: "doc.zipper")
                        .font(.system(size: 10.5, weight: .bold))
                    Text(language.text("modstore.badge.total_mods", totalCount))
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.22), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.32), lineWidth: 0.8))

                if cachedCount > 0 {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(language.text("modstore.badge.cached_count", cachedCount))
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.22), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.32), lineWidth: 0.8))
                }
            }
        }
    }
}

// MARK: - Individual Mod Row Card

private struct ModStoreItemRow: View {
    @Environment(\.appLanguage) private var language

    let item: ModCatalogItem
    let isAOVCatalog: Bool
    let palette: CatalogScreenPalette
    let isDark: Bool
    let isSelected: Bool
    let isCached: Bool
    let isInCart: Bool
    let isDisabled: Bool
    let onToggleSelect: () -> Void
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
        switch item.normalizedCategory {
        case "button":
            return language.text("modstore.category.button")
        case "bundle":
            return language.text("modstore.category.bundle")
        default:
            return language.text("modstore.category.skin")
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

    @ViewBuilder
    private var rowInformation: some View {
        HStack(spacing: 12) {
            avatarBadge()

            VStack(alignment: .leading, spacing: 4) {
                Text(item.name)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(primaryTextColor)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if isAOVCatalog {
                    if !item.heroName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(item.heroName)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(accentColor)
                            .lineLimit(1)
                    }
                } else if let sub = heroSkinSubtitle {
                    Text(sub)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(accentColor)
                        .lineLimit(1)
                }

                HStack(spacing: 6) {
                    if !isAOVCatalog {
                        Text(categoryBadgeTitle)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(accentColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(accentColor.opacity(0.14))
                            .clipShape(Capsule())
                    }

                    Text("v\(isAOVCatalog ? item.displayVersion : item.resourceVersion)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(secondaryTextColor)

                    if item.isTotoPackage {
                        Text("TOTO")
                            .font(.system(size: 9.5, weight: .heavy, design: .monospaced))
                            .foregroundStyle(accentColor)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(accentColor.opacity(0.14), in: Capsule())
                    }

                    Text("• \(ByteCountFormatter.string(fromByteCount: item.fileSize, countStyle: .file))")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(secondaryTextColor)

                    if !isAOVCatalog {
                        HStack(spacing: 2) {
                            Image(systemName: "arrow.down.circle")
                                .font(.system(size: 10))
                            Text("\(item.downloadCount)")
                                .font(.system(size: 11, design: .monospaced))
                        }
                        .foregroundStyle(secondaryTextColor)
                    }
                }
                .lineLimit(1)

                if !isAOVCatalog && isCached {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 10, weight: .semibold))
                        Text(language.text("modstore.cached_badge"))
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(accentColor)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
    }

    private var aovSkinInformation: some View {
        HStack(alignment: .center, spacing: 12) {
            avatarBadge(size: 72, cornerRadius: 14)

            VStack(alignment: .leading, spacing: 6) {
                Text(item.name)
                    .font(.system(size: 15.5, weight: .bold))
                    .foregroundStyle(primaryTextColor)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity, alignment: .leading)

                HStack(alignment: .center, spacing: 6) {
                    if !item.heroName.isEmpty {
                        Text(item.heroName)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(accentColor)
                            .lineLimit(1)
                    }

                    if item.isTotoPackage {
                        Text("TOTO")
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(accentColor.opacity(0.16), in: Capsule())
                            .foregroundStyle(accentColor)
                            .font(.system(size: 9.5, weight: .heavy, design: .monospaced))
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    aovHeaderPriceOrStatusPill
                        .fixedSize(horizontal: true, vertical: false)

                    Spacer(minLength: 0)
                }

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        aovMetadataChips
                        Spacer(minLength: 4)
                        aovActionButtons
                    }

                    VStack(alignment: .leading, spacing: 7) {
                        aovMetadataChips
                        HStack(spacing: 6) {
                            Spacer(minLength: 0)
                            aovActionButtons
                        }
                    }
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
            .background(Color.orange.opacity(0.16), in: Capsule())
            .foregroundStyle(Color.orange)
        } else if item.isPurchasedActive {
            HStack(spacing: 3) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 9.5, weight: .bold))
                Text(language.text("modstore.purchased_badge"))
                    .font(.system(size: 10.5, weight: .bold))
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(TotoroxTheme.mintAccent.opacity(0.15), in: Capsule())
            .foregroundStyle(TotoroxTheme.mintAccent)
        } else {
            let price = item.resolvedPriceVnd
            Text(price == 0 ? language.text("feature.unlock.free") : TotoroxCurrency.formatVND(price))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(accentColor.opacity(0.14), in: Capsule())
                .foregroundStyle(accentColor)
                .font(.system(size: 11, weight: .heavy, design: .monospaced))
        }
    }

    private var aovMetadataChips: some View {
        HStack(spacing: 5) {
            Text("v\(item.displayVersion)")
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(accentColor.opacity(0.12), in: Capsule())
                .foregroundStyle(accentColor)
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .fixedSize(horizontal: true, vertical: false)

            Text(ByteCountFormatter.string(fromByteCount: item.fileSize, countStyle: .file))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(innerSurfaceColor, in: Capsule())
                .foregroundStyle(secondaryTextColor)
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .fixedSize(horizontal: true, vertical: false)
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
            HStack(spacing: 6) {
                Button {
                    TotoroxHaptics.lightTap()
                    onToggleCart()
                } label: {
                    Image(systemName: isInCart ? "checkmark.circle.fill" : "cart.badge.plus")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(isInCart ? .white : accentColor)
                        .frame(width: 34, height: 30)
                        .background(
                            isInCart
                                ? AnyShapeStyle(palette.primaryButtonGradient)
                                : AnyShapeStyle(innerSurfaceColor)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .stroke(accentColor.opacity(0.35), lineWidth: 0.9)
                        )
                }
                .buttonStyle(AOVActionPressStyle())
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
            } else {
                HStack(spacing: 12) {
                    Button(action: onToggleSelect) {
                        rowInformation
                    }
                    .buttonStyle(.plain)
                    .disabled(isDisabled)
                    legacyActions
                }
            }
        }
        .padding(isAOVCatalog ? 14 : 12)
        .modifier(
            AnimatedSkinCardFrame(
                effect: isAOVCatalog ? SkinFrameEffect.resolve(for: item) : .standard,
                baseFill: isSelected && !isAOVCatalog
                    ? accentColor.opacity(0.12)
                    : (isAOVCatalog ? palette.glassCardFill(isDark: isDark) : innerSurfaceColor),
                baseStroke: isSelected && !isAOVCatalog
                    ? accentColor.opacity(0.55)
                    : (isAOVCatalog ? accentColor.opacity(0.28) : (isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.05))),
                baseStrokeWidth: isSelected && !isAOVCatalog ? 1.3 : (isAOVCatalog ? 1.0 : 0.7),
                cornerRadius: 16,
                isDark: isDark
            )
        )
        .shadow(color: Color.black.opacity(isDark ? 0.24 : 0.09), radius: 10, y: 4)
    }

    private var legacyActions: some View {
        HStack(spacing: 6) {
            Menu {
                Button(action: onQuickOverwrite) {
                    Label(
                        language.text(isCached ? "modstore.action.cached_overwrite" : "modstore.action.download_overwrite"),
                        systemImage: "bolt.fill"
                    )
                }
                Button(action: onQuickMerge) {
                    Label(language.text("modstore.action.send_to_merge_one"), systemImage: "square.stack.3d.up.fill")
                }
                Button(action: onQuickShare) {
                    Label(language.text("modstore.action.share_zip"), systemImage: "square.and.arrow.up")
                }
                if isCached {
                    Divider()
                    Button(role: .destructive, action: onDeleteCached) {
                        Label(language.text("modstore.action.delete_cached"), systemImage: "trash")
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(secondaryTextColor)
                    .frame(width: 28, height: 34)
            }
            .disabled(isDisabled)

            Button(action: onToggleSelect) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(isSelected ? accentColor : secondaryTextColor.opacity(0.45))
                    .frame(width: 28, height: 34)
            }
            .buttonStyle(.plain)
            .disabled(isDisabled)
        }
    }

    private func aovPrimaryButton(
        title: String,
        symbol: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .bold))
                Text(title)
                    .font(.system(size: 11.5, weight: .bold))
                    .lineLimit(1)
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(palette.primaryButtonGradient)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(Color.white.opacity(0.24), lineWidth: 0.8)
            )
            .shadow(color: accentColor.opacity(0.24), radius: 4, y: 2)
        }
        .fixedSize(horizontal: true, vertical: false)
        .buttonStyle(AOVActionPressStyle())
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
        .buttonStyle(AOVActionPressStyle())
        .disabled(isDisabled)
    }

    private func avatarBadge(size: CGFloat = 46, cornerRadius: CGFloat = 12) -> some View {
        let info = avatarSymbolOrInitial
        return ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(accentColor.opacity(0.15))
                .frame(width: size, height: size)

            if let iconString = item.effectiveSkinIconURL,
            let iconURL = URL(string: iconString) {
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

            if !isAOVCatalog, let hid = item.heroID {
                Text("#\(hid)")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(secondaryTextColor)
                    .lineLimit(1)
            }
        }
    }
}

private struct AOVActionPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.78 : 1.0)
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - Skin Tier Animated Sunlight & Water Ripple Frame (3S+, 3S, 2S)

enum SkinFrameEffect: String, CaseIterable {
    case tier3SPlus = "3s+"   // Tím - Xanh
    case tier3S     = "3s"    // Đỏ - Hồng
    case tier2S     = "2s"    // Vàng - Cam
    case standard   = ""      // Không hiệu ứng

    static func resolve(for item: ModCatalogItem) -> SkinFrameEffect {
        let raw = (item.frameEffect ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        switch raw {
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
        case .tier3SPlus:
            return [
                Color(red: 0.48, green: 0.24, blue: 1.00),
                Color(red: 0.20, green: 0.86, blue: 1.00),
                Color(red: 0.72, green: 0.36, blue: 1.00),
                Color(red: 0.24, green: 0.64, blue: 1.00),
                Color(red: 0.48, green: 0.24, blue: 1.00)
            ]
        case .tier3S:
            return [
                Color(red: 0.98, green: 0.16, blue: 0.26),
                Color(red: 1.00, green: 0.48, blue: 0.76),
                Color(red: 0.82, green: 0.08, blue: 0.26),
                Color(red: 1.00, green: 0.34, blue: 0.56),
                Color(red: 0.98, green: 0.16, blue: 0.26)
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

    /// Màu sóng nước chủ đạo (3 lớp đậm -> nhạt)
    var wavePrimary: Color {
        switch self {
        case .tier3SPlus: return Color(red: 0.34, green: 0.52, blue: 1.00)
        case .tier3S:     return Color(red: 0.98, green: 0.24, blue: 0.44)
        case .tier2S:     return Color(red: 1.00, green: 0.62, blue: 0.10)
        case .standard:   return .clear
        }
    }

    var waveSecondary: Color {
        switch self {
        case .tier3SPlus: return Color(red: 0.18, green: 0.84, blue: 1.00)
        case .tier3S:     return Color(red: 1.00, green: 0.54, blue: 0.76)
        case .tier2S:     return Color(red: 1.00, green: 0.86, blue: 0.30)
        case .standard:   return .clear
        }
    }

    /// Màu ánh nắng chiếu xiên
    var sunRayColor: Color {
        switch self {
        case .tier3SPlus: return Color(red: 0.82, green: 0.94, blue: 1.00)
        case .tier3S:     return Color(red: 1.00, green: 0.88, blue: 0.92)
        case .tier2S:     return Color(red: 1.00, green: 0.96, blue: 0.76)
        case .standard:   return .clear
        }
    }

    var glowColor: Color { wavePrimary }

    var spinSpeed: Double {
        switch self {
        case .tier3SPlus: return 90
        case .tier3S:     return 75
        case .tier2S:     return 60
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

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if effect == .standard {
            content
                .background(baseFill)
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .stroke(baseStroke, lineWidth: baseStrokeWidth)
                )
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { context in
                let t = reduceMotion ? 0.0 : context.date.timeIntervalSinceReferenceDate
                let angle = (t * effect.spinSpeed).truncatingRemainder(dividingBy: 360.0)
                let pulse = 0.5 + 0.5 * sin(t * 2.2)

                content
                    .background(
                        ZStack {
                            baseFill
                            SunlightWaterRippleBackground(
                                effect: effect,
                                time: t,
                                isDark: isDark
                            )
                        }
                    )
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(
                                AngularGradient(
                                    gradient: Gradient(colors: effect.rimColors),
                                    center: .center,
                                    angle: .degrees(angle)
                                ),
                                lineWidth: 2.0
                            )
                    )
                    .shadow(
                        color: effect.glowColor.opacity((isDark ? 0.36 : 0.24) + 0.16 * pulse),
                        radius: 7 + 5 * pulse,
                        x: 0,
                        y: 3
                    )
            }
        }
    }
}

private struct SunlightWaterRippleBackground: View {
    let effect: SkinFrameEffect
    let time: Double
    let isDark: Bool

    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            guard w > 0, h > 0 else { return }

            // 1. Nền ánh sáng dịu từ góc trên trái xuống
            let ambientGrad = Gradient(colors: [
                effect.waveSecondary.opacity(isDark ? 0.20 : 0.16),
                effect.wavePrimary.opacity(isDark ? 0.10 : 0.07),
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
                (0.18, w * 0.22, 18, 0.85, 0.0, 0.42),
                (0.46, w * 0.26, 22, 0.65, 1.7, 0.34),
                (0.76, w * 0.20, 16, 0.95, 3.1, 0.30)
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
                    .init(color: effect.sunRayColor.opacity(isDark ? beamAlpha * 0.55 : beamAlpha * 0.95), location: 0.0),
                    .init(color: effect.waveSecondary.opacity(isDark ? beamAlpha * 0.24 : beamAlpha * 0.32), location: 0.55),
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

            // 3. Ba lớp sóng nước gập ghềnh liên tục ở nửa dưới thẻ
            let waveConfigs: [(baseY: CGFloat, amp1: CGFloat, amp2: CGFloat, freq1: CGFloat, freq2: CGFloat, speed1: Double, speed2: Double, color: Color, opacity: Double, crestGlow: Bool)] = [
                (0.60, 5.5, 2.8, 0.022, 0.048, 2.1, -1.5, effect.waveSecondary, isDark ? 0.22 : 0.20, false),
                (0.70, 6.2, 3.2, 0.018, 0.041, -1.7, 2.4, effect.wavePrimary, isDark ? 0.26 : 0.22, false),
                (0.79, 5.0, 2.5, 0.026, 0.055, 2.8, 1.9, effect.waveSecondary, isDark ? 0.30 : 0.26, true)
            ]

            let step: CGFloat = 6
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
                        with: .color(Color.white.opacity(isDark ? 0.38 : 0.55)),
                        lineWidth: 1.2
                    )
                }
            }

            // 4. Vài hạt sáng tròn nhỏ trôi nhẹ theo mặt nước
            let motes: [(CGFloat, CGFloat, Double, CGFloat)] = [
                (0.28, 0.42, 0.4, 2.2),
                (0.54, 0.30, 1.9, 1.8),
                (0.72, 0.48, 3.2, 2.4),
                (0.86, 0.32, 4.7, 1.9)
            ]
            for (rx, ry, phase, radius) in motes {
                let bob = CGFloat(sin(time * 2.0 + phase)) * 4.0
                let alpha = 0.25 + 0.55 * (0.5 + 0.5 * sin(time * 2.6 + phase))
                let center = CGPoint(x: rx * w, y: ry * h + bob)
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
    let purchasedMods: [ModCatalogItem]
    let balanceVnd: Int
    let palette: CatalogScreenPalette
    let isDark: Bool
    let isBusy: Bool
    let initialTab: Int
    @Binding var pendingPurchase: PendingModPurchase?
    @Binding var noticePrompt: ModStoreNoticePrompt?
    @Binding var errorMessage: String?
    let onRemoveFromCart: (Int) -> Void
    let onClearCart: () -> Void
    let onCheckoutCart: () -> Void
    let onConfirmPurchase: (PendingModPurchase) -> Void
    let onDownloadMod: (ModCatalogItem) -> Void
    let onOverwriteMod: (ModCatalogItem) -> Void
    let onMergeMods: ([ModCatalogItem]) -> Void
    let onRefreshPurchased: () -> Void

    @Environment(\.appLanguage) private var language
    @Environment(\.dismiss) private var dismiss
    @State private var selectedTab: Int = 0
    @State private var selectedPurchasedForMerge: Set<Int> = []

    private var accentColor: Color { palette.accent(isDark: isDark) }
    private var totalCartVnd: Int {
        cartMods.reduce(0) { $0 + $1.resolvedPriceVnd }
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 12) {
                // Storage 3-day notice + Wallet balance header
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label(language.text("account.wallet_balance_label"), systemImage: "wallet.pass.fill")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                        Spacer()
                        Text(TotoroxCurrency.formatVND(balanceVnd))
                            .font(.system(size: 14, weight: .heavy, design: .monospaced))
                            .foregroundStyle(accentColor)
                    }

                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "clock.badge.exclamationmark.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(Color.orange)
                            .padding(.top, 1)
                        Text(language.text("modstore.purchase.storage_notice"))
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

                // Segmented Switch: Cart vs Purchased (3 days)
                Picker("", selection: $selectedTab) {
                    Text(language.text("modstore.cart.tab_cart_fmt", Int64(cartMods.count))).tag(0)
                    Text(language.text("modstore.cart.tab_purchased_fmt", Int64(purchasedMods.count))).tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)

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
                ToolbarItem(placement: .topBarLeading) {
                    if selectedTab == 0 && !cartMods.isEmpty {
                        Button(language.text("merge.button.clear_all")) {
                            onClearCart()
                        }
                        .foregroundStyle(Color.red)
                    } else if selectedTab == 1 {
                        Button {
                            onRefreshPurchased()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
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
                    onShare: {
                        if let fileURL = resultItem.url {
                            activeShareItem = ModShareItem(url: fileURL)
                        }
                    },
                    onRetry: {
                        let retryItems = resultItem.retryItems
                        let retryDest = resultItem.retryDestination
                        dismissDownloadResult(overwrite: false)
                        executeBatch(items: retryItems, destination: retryDest)
                    },
                    onClose: {
                        dismissDownloadResult(overwrite: false)
                    }
                )
            }
        }
        .totoroxErrorPopup(
            message: $errorMessage,
            action: "mod_store_cart",
            endpoint: "/api/v1/mods/purchase"
        )
    }

    @ViewBuilder
    private var cartContent: some View {
        if cartMods.isEmpty {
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
                    ForEach(cartMods) { item in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.name)
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(TotoroxTheme.textPrimary)
                                    .lineLimit(2)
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
                            .buttonStyle(.plain)
                        }
                        .padding(12)
                        .background(TotoroxTheme.cardBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            }

            VStack(spacing: 10) {
                HStack {
                    Text(language.text("modstore.cart.total_label"))
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                    Spacer()
                    Text(TotoroxCurrency.formatVND(totalCartVnd))
                        .font(.system(size: 17, weight: .black, design: .monospaced))
                        .foregroundStyle(accentColor)
                }

                Button {
                    onCheckoutCart()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "bag.fill")
                        Text(language.text(
                            "modstore.cart.checkout_fmt",
                            Int64(cartMods.count),
                            TotoroxCurrency.formatVND(totalCartVnd)
                        ))
                    }
                    .font(.system(size: 14.5, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(palette.primaryButtonGradient)
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isBusy)
            }
            .padding(16)
            .background(TotoroxTheme.cardBackground)
        }
    }

    @ViewBuilder
    private var purchasedContent: some View {
        if purchasedMods.isEmpty {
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
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(purchasedMods) { item in
                        let checked = selectedPurchasedForMerge.contains(item.id)
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 10) {
                                Button {
                                    guard !item.isTotoPackage else { return }
                                    if checked {
                                        selectedPurchasedForMerge.remove(item.id)
                                    } else {
                                        selectedPurchasedForMerge.insert(item.id)
                                    }
                                } label: {
                                    Image(systemName: item.isTotoPackage
                                        ? "lock.shield.fill"
                                        : (checked ? "checkmark.circle.fill" : "circle"))
                                        .font(.system(size: item.isTotoPackage ? 18 : 20, weight: .semibold))
                                        .foregroundStyle(
                                            item.isTotoPackage
                                                ? accentColor.opacity(0.65)
                                                : (checked ? accentColor : TotoroxTheme.textSecondary.opacity(0.45))
                                        )
                                }
                                .buttonStyle(.plain)
                                .disabled(item.isTotoPackage)

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.name)
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(TotoroxTheme.textPrimary)
                                        .lineLimit(2)

                                    HStack(spacing: 6) {
                                        if !item.heroName.isEmpty {
                                            Text(item.heroName)
                                                .font(.system(size: 11.5, weight: .semibold))
                                                .foregroundStyle(accentColor)
                                        }
                                        if item.isTotoPackage {
                                            Text("TOTO")
                                                .font(.system(size: 9.5, weight: .heavy, design: .monospaced))
                                                .foregroundStyle(accentColor)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1.5)
                                                .background(accentColor.opacity(0.14), in: Capsule())
                                        }
                                        Text(remainingExpiryLabel(for: item))
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundStyle(Color.orange)
                                    }
                                }
                                Spacer()
                            }

                            HStack(spacing: 8) {
                                Button {
                                    onDownloadMod(item)
                                } label: {
                                    Label(language.text("modstore.action.download_short"), systemImage: "arrow.down.to.line")
                                        .font(.system(size: 12.5, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 36)
                                        .background(palette.primaryButtonGradient)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)

                                Button {
                                    onOverwriteMod(item)
                                } label: {
                                    Label(language.text("modstore.action.overwrite_short"), systemImage: "bolt.fill")
                                        .font(.system(size: 12.5, weight: .bold))
                                        .foregroundStyle(accentColor)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 36)
                                        .background(accentColor.opacity(0.12))
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(12)
                        .background(TotoroxTheme.cardBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            }

            if selectedPurchasedForMerge.count >= 2 {
                let mergeItems = purchasedMods.filter { selectedPurchasedForMerge.contains($0.id) }
                Button {
                    onMergeMods(mergeItems)
                } label: {
                    Label(
                        language.text("modstore.purchased.merge_selected_fmt", Int64(mergeItems.count)),
                        systemImage: "square.stack.3d.up.fill"
                    )
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(palette.primaryButtonGradient)
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(16)
                .background(TotoroxTheme.cardBackground)
            }
        }
    }

    private func remainingExpiryLabel(for item: ModCatalogItem) -> String {
        guard let rem = item.purchaseRemainingSeconds, rem > 0 else {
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
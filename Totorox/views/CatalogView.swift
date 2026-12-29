import SwiftUI
import UIKit

// MARK: - Catalog Domain Models

enum CatalogGenre: String, CaseIterable, Identifiable, Sendable {
    case all
    case moba
    case battleRoyale

    var id: String { rawValue }

    func title(for language: AppLanguage) -> String {
        switch self {
        case .all: return language.text("catalog.genre.all")
        case .moba: return language.text("catalog.genre.moba")
        case .battleRoyale: return language.text("catalog.genre.br")
        }
    }
}

enum CatalogGameID: String, CaseIterable, Identifiable, Hashable, Sendable {
    case aov
    case allInOne
    case pubg
    case freeFire

    var id: String { rawValue }

    var genre: CatalogGenre {
        switch self {
        case .aov, .allInOne: return .moba
        case .pubg, .freeFire: return .battleRoyale
        }
    }

    var assetLogoName: String {
        switch self {
        case .aov: return "GameLogoAOV"
        case .allInOne: return ""
        case .pubg: return "GameLogoPUBG"
        case .freeFire: return "GameLogoFreeFire"
        }
    }

    var bundleCandidates: [String] {
        switch self {
        case .aov, .allInOne:
            return ["com.garena.game.kgvn", "com.garena.game.kgtw", "com.ngame.allstar.eu"]
        case .pubg:
            return ["com.vng.pubgmobile", "com.tencent.ig"]
        case .freeFire:
            return ["com.dts.freefireth", "com.dts.freefiremax"]
        }
    }

    var fallbackSymbol: String {
        switch self {
        case .aov: return "shield.lefthalf.filled"
        case .allInOne: return "shippingbox.fill"
        case .pubg: return "scope"
        case .freeFire: return "flame.fill"
        }
    }

    var symbolTint: Color {
        switch self {
        case .aov: return TotoroxTheme.mintAccent
        case .allInOne: return Color(red: 0.14, green: 0.72, blue: 0.62)
        case .pubg: return Color(red: 0.91, green: 0.62, blue: 0.18)
        case .freeFire: return Color(red: 0.94, green: 0.39, blue: 0.31)
        }
    }

    var hasDedicatedTools: Bool {
        switch self {
        case .aov, .allInOne: return true
        case .pubg, .freeFire: return false
        }
    }

    func title(for language: AppLanguage) -> String {
        switch self {
        case .aov: return language.text("catalog.game.aov")
        case .allInOne: return language == .vietnamese ? "File Tổng Hợp" : "All-in-One Packs"
        case .pubg: return language.text("catalog.game.pubg")
        case .freeFire: return language.text("catalog.game.freefire")
        }
    }

    static func fromQueryValue(_ raw: String?) -> CatalogGameID? {
        guard let cleaned = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !cleaned.isEmpty else {
            return nil
        }
        switch cleaned {
        case "aov", "lienquan", "kgvn": return .aov
        case "allinone", "file_tong_hop", "tonghop": return .allInOne
        case "pubg", "pubgm": return .pubg
        case "freefire", "ff": return .freeFire
        default: return nil
        }
    }
}

enum CatalogSubFeatureID: String, CaseIterable, Identifiable, Hashable, Sendable {
    // Liên Quân Mobile secondary pills
    case hokSkin
    case chromaSkin
    case updateModSkin
    case camXa
    case modMap
    case fixLag

    // PUBG / Free Fire upcoming pills
    case brModSkin
    case brFixLag

    var id: String { rawValue }

    var iconName: String {
        switch self {
        case .hokSkin: return "crown.fill"
        case .chromaSkin: return "sparkles"
        case .updateModSkin: return "arrow.triangle.2.circlepath.circle.fill"
        case .camXa: return "viewfinder"
        case .modMap: return "map.fill"
        case .fixLag, .brFixLag: return "bolt.shield.fill"
        case .brModSkin: return "sparkles"
        }
    }

    /// Only `Skin Vương Giả` gets elevated semi-highlight styling among secondary pills.
    var isSemiHighlighted: Bool {
        self == .hokSkin
    }

    var accentColor: Color {
        switch self {
        case .hokSkin:
            return Color(red: 0.56, green: 0.30, blue: 0.94)
        case .chromaSkin:
            return Color(red: 0.90, green: 0.30, blue: 0.58)
        case .updateModSkin:
            return Color(red: 0.24, green: 0.44, blue: 0.96)
        case .camXa:
            return Color(red: 0.04, green: 0.62, blue: 0.86)
        case .modMap:
            return Color(red: 0.92, green: 0.40, blue: 0.12)
        case .fixLag, .brFixLag:
            return Color(red: 0.08, green: 0.68, blue: 0.44)
        case .brModSkin:
            return Color(red: 0.94, green: 0.44, blue: 0.16)
        }
    }

    var badgeGradientColors: [Color] {
        switch self {
        case .hokSkin:
            return [Color(red: 0.62, green: 0.32, blue: 0.98), Color(red: 0.44, green: 0.18, blue: 0.86)]
        case .chromaSkin:
            return [Color(red: 0.11, green: 0.13, blue: 0.22), Color(red: 0.22, green: 0.13, blue: 0.32)]
        case .updateModSkin:
            return [Color(red: 0.22, green: 0.48, blue: 0.98), Color(red: 0.34, green: 0.28, blue: 0.92)]
        case .camXa:
            return [Color(red: 0.04, green: 0.72, blue: 0.90), Color(red: 0.04, green: 0.48, blue: 0.84)]
        case .modMap:
            return [Color(red: 0.98, green: 0.50, blue: 0.16), Color(red: 0.88, green: 0.28, blue: 0.14)]
        case .fixLag, .brFixLag:
            return [Color(red: 0.10, green: 0.78, blue: 0.50), Color(red: 0.04, green: 0.58, blue: 0.38)]
        case .brModSkin:
            return [Color(red: 0.98, green: 0.52, blue: 0.18), Color(red: 0.88, green: 0.28, blue: 0.16)]
        }
    }

    func titleTintColor(isDark: Bool) -> Color {
        switch self {
        case .hokSkin:
            return isDark ? Color(red: 0.86, green: 0.77, blue: 1.00) : Color(red: 0.36, green: 0.14, blue: 0.68)
        case .chromaSkin:
            return isDark ? Color(red: 0.86, green: 0.77, blue: 1.00) : Color(red: 0.44, green: 0.18, blue: 0.84)
        case .updateModSkin:
            return isDark ? Color(red: 0.68, green: 0.82, blue: 1.00) : Color(red: 0.14, green: 0.28, blue: 0.72)
        case .camXa:
            return isDark ? Color(red: 0.56, green: 0.90, blue: 1.00) : Color(red: 0.02, green: 0.42, blue: 0.64)
        case .modMap:
            return isDark ? Color(red: 1.00, green: 0.78, blue: 0.60) : Color(red: 0.68, green: 0.24, blue: 0.06)
        case .fixLag, .brFixLag:
            return isDark ? Color(red: 0.56, green: 0.95, blue: 0.76) : Color(red: 0.04, green: 0.46, blue: 0.28)
        case .brModSkin:
            return isDark ? Color(red: 1.00, green: 0.80, blue: 0.62) : Color(red: 0.70, green: 0.26, blue: 0.08)
        }
    }

    func title(for language: AppLanguage) -> String {
        switch self {
        case .hokSkin: return language.text("catalog.sub.hok_skin")
        case .chromaSkin: return language == .vietnamese ? "Đa sắc" : "Chroma Skins"
        case .updateModSkin: return language.text("catalog.sub.update_mod")
        case .camXa: return language.text("catalog.sub.cam_xa")
        case .modMap: return language.text("catalog.sub.mod_map")
        case .fixLag, .brFixLag: return language.text("catalog.sub.fix_lag")
        case .brModSkin: return language.text("catalog.sub.br_mod_skin")
        }
    }

    static func pills(for game: CatalogGameID) -> [CatalogSubFeatureID] {
        switch selfGame(game) {
        case .aov:
            return [.hokSkin, .chromaSkin, .updateModSkin, .camXa, .modMap, .fixLag]
        case .allInOne:
            return []
        case .pubg, .freeFire:
            return [.brModSkin, .brFixLag]
        }
    }

    private static func selfGame(_ game: CatalogGameID) -> CatalogGameID { game }

    func featureKey(for game: CatalogGameID) -> String {
        switch self {
        case .hokSkin: return "hok_skin"
        case .chromaSkin: return "da_sac"
        case .updateModSkin: return "mod_updater"
        case .camXa: return "cam_xa"
        case .modMap: return "mod_map"
        case .fixLag: return "fix_lag"
        case .brModSkin: return game == .pubg ? "pubg_skin" : "ff_skin"
        case .brFixLag: return game == .pubg ? "pubg_fix_lag" : "ff_fix_lag"
        }
    }
}

enum CatalogRoute: Equatable, Hashable, Sendable {
    case root
    case game(CatalogGameID)
    case allInOneBundle
    case aovModSkin
    case aovMerge
    case aovChromaSkin
    case aovUpdateModSkin
    case subFeature(game: CatalogGameID, feature: CatalogSubFeatureID)
}

// MARK: - Fiery Hero Card Style (Opaque Solid + Medium Animated Fire Glow)

private enum FieryHeroPalette {
    case crimsonRed   // Mod Skin AOV (Đỏ rực lửa)
    case blazingGold  // Gộp File (Vàng rực lửa)

    var phaseOffset: Double {
        switch self {
        case .crimsonRed: return 0.0
        case .blazingGold: return 1.65
        }
    }

    var solidBackingColor: Color {
        switch self {
        case .crimsonRed:
            return Color(red: 0.42, green: 0.05, blue: 0.08)
        case .blazingGold:
            return Color(red: 0.46, green: 0.22, blue: 0.02)
        }
    }

    var baseGradient: [Color] {
        switch self {
        case .crimsonRed:
            return [
                Color(red: 0.50, green: 0.05, blue: 0.09),
                Color(red: 0.85, green: 0.14, blue: 0.13),
                Color(red: 0.98, green: 0.30, blue: 0.14)
            ]
        case .blazingGold:
            return [
                Color(red: 0.54, green: 0.26, blue: 0.02),
                Color(red: 0.89, green: 0.52, blue: 0.04),
                Color(red: 1.00, green: 0.78, blue: 0.10)
            ]
        }
    }

    var emberGlowColor: Color {
        switch self {
        case .crimsonRed:
            return Color(red: 1.00, green: 0.50, blue: 0.20)
        case .blazingGold:
            return Color(red: 1.00, green: 0.92, blue: 0.42)
        }
    }

    var rimColors: [Color] {
        switch self {
        case .crimsonRed:
            return [
                Color(red: 1.00, green: 0.30, blue: 0.20),
                Color(red: 1.00, green: 0.70, blue: 0.24),
                Color(red: 0.72, green: 0.09, blue: 0.11),
                Color(red: 1.00, green: 0.44, blue: 0.16),
                Color(red: 1.00, green: 0.30, blue: 0.20)
            ]
        case .blazingGold:
            return [
                Color(red: 1.00, green: 0.76, blue: 0.12),
                Color(red: 1.00, green: 0.96, blue: 0.56),
                Color(red: 0.82, green: 0.44, blue: 0.04),
                Color(red: 1.00, green: 0.84, blue: 0.20),
                Color(red: 1.00, green: 0.76, blue: 0.12)
            ]
        }
    }

    var shadowColor: Color {
        switch self {
        case .crimsonRed:
            return Color(red: 0.94, green: 0.18, blue: 0.14)
        case .blazingGold:
            return Color(red: 0.96, green: 0.62, blue: 0.06)
        }
    }
}

private struct MaintenanceFeatureAlert: Identifiable, Equatable {
    let id = UUID()
    let title: String
}

private enum CatalogDateFormatterCache {
    static let dayFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "dd/MM/yyyy"
        df.locale = Locale(identifier: "en_US_POSIX")
        return df
    }()
}

private enum CatalogTabStatusBadge {
    case maintenance
    case unlockedFree
    case unlockedPaid
    case needsKey
    case batchUpcoming
    case batchClosed
    case locked(priceVnd: Int)
}

private struct FieryHeroCardButton: View {
    let title: String
    let icon: String
    let palette: FieryHeroPalette
    var isMaintenance: Bool = false
    let action: () -> Void

    var activity = EffectActivity()
    private var reduceMotion: Bool { activity.reduceMotion }

    var body: some View {
        Button(action: action) {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !activity.shouldAnimate)) { context in
                let t = reduceMotion ? 0.0 : context.date.timeIntervalSinceReferenceDate
                let wave = 0.5 + 0.5 * sin(t * 2.35 + palette.phaseOffset)
                let spinAngle = (t * 78.0 + palette.phaseOffset * 55.0)
                    .truncatingRemainder(dividingBy: 360.0)
                let spark1Progress = ((t * 0.42 + palette.phaseOffset * 0.23)
                    .truncatingRemainder(dividingBy: 1.0))
                let spark2Progress = ((t * 0.34 + 0.52 + palette.phaseOffset * 0.17)
                    .truncatingRemainder(dividingBy: 1.0))

                ZStack(alignment: .bottomLeading) {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(palette.solidBackingColor)

                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: palette.baseGradient,
                                startPoint: .bottomLeading,
                                endPoint: .topTrailing
                            )
                        )

                    GeometryReader { geo in
                        ZStack {
                            Circle()
                                .fill(
                                    RadialGradient(
                                        colors: [
                                            palette.emberGlowColor.opacity(0.26 + 0.28 * wave),
                                            palette.emberGlowColor.opacity(0.0)
                                        ],
                                        center: .center,
                                        startRadius: 4,
                                        endRadius: max(geo.size.width, geo.size.height) * 0.74
                                    )
                                )
                                .frame(width: geo.size.width * 1.15, height: geo.size.width * 1.15)
                                .offset(
                                    x: geo.size.width * (0.06 + 0.18 * wave),
                                    y: -geo.size.height * (0.08 + 0.16 * wave)
                                )

                            Image(systemName: "flame.fill")
                                .font(.system(size: 62, weight: .black))
                                .foregroundStyle(Color.white.opacity(0.08 + 0.06 * wave))
                                .rotationEffect(.degrees(-5.0 + 9.0 * wave))
                                .scaleEffect(0.96 + 0.10 * wave)
                                .position(x: geo.size.width - 26, y: 34)

                            Circle()
                                .fill(palette.emberGlowColor.opacity(0.65 * (1.0 - spark1Progress)))
                                .frame(width: 5, height: 5)
                                .blur(radius: 0.6)
                                .position(
                                    x: geo.size.width * 0.68 + CGFloat(sin(t * 2.8)) * 7,
                                    y: geo.size.height * (0.86 - 0.64 * spark1Progress)
                                )

                            Circle()
                                .fill(Color.white.opacity(0.55 * (1.0 - spark2Progress)))
                                .frame(width: 3.8, height: 3.8)
                                .blur(radius: 0.4)
                                .position(
                                    x: geo.size.width * 0.83 - CGFloat(cos(t * 2.2)) * 6,
                                    y: geo.size.height * (0.82 - 0.60 * spark2Progress)
                                )

                            LinearGradient(
                                colors: [
                                    Color.clear,
                                    Color.black.opacity(0.24)
                                ],
                                startPoint: .center,
                                endPoint: .bottom
                            )
                        }
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .allowsHitTesting(false)

                    VStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .top) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(Color.black.opacity(0.26))
                                    .frame(width: 36, height: 36)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .stroke(Color.white.opacity(0.34), lineWidth: 0.9)
                                    )

                                Image(systemName: isMaintenance ? "wrench.and.screwdriver.fill" : icon)
                                    .font(.system(size: 16.5, weight: .bold))
                                    .foregroundStyle(.white)
                                    .shadow(color: Color.black.opacity(0.28), radius: 2, x: 0, y: 1)
                            }

                            Spacer(minLength: 4)

                            Image(systemName: "chevron.right")
                                .font(.system(size: 11.5, weight: .heavy))
                                .foregroundStyle(Color.white.opacity(0.90))
                                .padding(6)
                                .background(Color.black.opacity(0.22))
                                .clipShape(Circle())
                        }

                        Spacer(minLength: 10)

                        Text(title)
                            .font(.system(size: 15.5, weight: .heavy))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.80)
                            .shadow(color: Color.black.opacity(0.38), radius: 3, x: 0, y: 1)
                    }
                    .padding(12)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 98)
                .opacity(isMaintenance ? 0.65 : 1.0)
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(
                            AngularGradient(
                                gradient: Gradient(colors: palette.rimColors),
                                center: .center,
                                angle: .degrees(spinAngle)
                            ),
                            lineWidth: 2.2
                        )
                )
                .shadow(
                    color: palette.shadowColor.opacity(0.26 + 0.18 * wave),
                    radius: 7 + 5 * wave,
                    x: 0,
                    y: 5
                )
                .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
        }
        .buttonStyle(TotoroxPressScaleStyle(scale: 0.985))
    }
}

// MARK: - CatalogView (Tab Danh mục)

struct CatalogView: View {
    @Environment(\.appLanguage) private var language
    @ObservedObject private var navCoordinator = AppNavigationCoordinator.shared
    @ObservedObject private var license = LicenseManager.shared
    @ObservedObject private var themeManager = ThemeManager.shared
    @State private var selectedGenre: CatalogGenre = .all
    @Namespace private var genreNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var maintenanceAlert: MaintenanceFeatureAlert? = nil

    private var filteredGames: [CatalogGameID] {
        guard selectedGenre != .all else { return CatalogGameID.allCases }
        return CatalogGameID.allCases.filter { $0.genre == selectedGenre }
    }

    private var activeAuroraPalette: CatalogScreenPalette? {
        switch navCoordinator.catalogRoute {
        case .aovModSkin:
            return .crimsonRed
        case .aovMerge:
            return .blazingGold
        case .subFeature(let game, let feature) where game == .aov && feature == .hokSkin:
            return .royalViolet
        default:
            return nil
        }
    }

    var body: some View {
        ZStack {
            switch navCoordinator.catalogRoute {
            case .root:
                catalogRootContent
                    .transition(.opacity)
            case .game(let game):
                gameDetailContent(for: game)
                    .transition(.opacity)
            case .allInOneBundle:
                allInOneBundleContent
                    .transition(.opacity)
            case .aovModSkin:
                aovModSkinContent
                    .transition(.opacity)
            case .aovMerge:
                aovMergeContent
                    .transition(.opacity)
            case .aovChromaSkin:
                aovChromaSkinContent
                    .transition(.opacity)
            case .aovUpdateModSkin:
                aovUpdateModSkinContent
                    .transition(.opacity)
            case .subFeature(let game, let feature):
                subFeatureDetailContent(game: game, feature: feature)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            activeAuroraPalette == nil
                ? AnyShapeStyle(TotoroxTheme.tabCanvasBackground)
                : AnyShapeStyle(Color.clear)
        )
        .onAppear {
            if navCoordinator.selectedTab == .merge {
                navCoordinator.catalogRoute = .aovMerge
                navCoordinator.selectedTab = .catalog
            }
            Task { await license.refreshFeatures() }
        }
        .onChange(of: navCoordinator.selectedTab) { newTab in
            if newTab == .merge {
                navCoordinator.catalogRoute = .aovMerge
                navCoordinator.selectedTab = .catalog
            }
        }
        .totoroxCenteredOverlay(
            isPresented: maintenanceAlert != nil,
            maxWidth: 360,
            onDismiss: { maintenanceAlert = nil }
        ) {
            if let alert = maintenanceAlert {
                TotoroxDialogCard(
                    icon: "wrench.and.screwdriver.fill",
                    tone: .warning,
                    title: language.text("catalog.maintenance.title"),
                    message: language.text("catalog.maintenance.message", alert.title),
                    primaryAction: TotoroxDialogAction(title: language.text("common.close")) {
                        maintenanceAlert = nil
                    },
                    onDismiss: { maintenanceAlert = nil }
                )
            }
        }
    }

    // MARK: - 1. Root Game List

    @ViewBuilder
    private func verticalConstrainedScroll<Content: View>(
        topPadding: CGFloat = 10,
        bottomPadding: CGFloat = 28,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let builtContent = content()
        GeometryReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                builtContent
                    .padding(.horizontal, 16)
                    .padding(.top, topPadding)
                    .padding(.bottom, bottomPadding)
                    .frame(width: proxy.size.width > 0 ? proxy.size.width : nil)
                    .clipped()
            }
            .scrollDismissesKeyboard(.interactively)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var catalogRootContent: some View {
        verticalConstrainedScroll(topPadding: 12, bottomPadding: 28) {
            VStack(alignment: .leading, spacing: 14) {
                genreFilterStrip

                VStack(spacing: 14) {
                    ForEach(filteredGames) { game in
                        gameRowButton(for: game)
                    }
                }
            }
        }
    }

    private var genreFilterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(CatalogGenre.allCases) { genre in
                    let isSelected = (selectedGenre == genre)
                    Button {
                        TotoroxHaptics.lightTap()
                        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.85)) {
                            selectedGenre = genre
                        }
                    } label: {
                        Text(genre.title(for: language))
                            .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? TotoroxTheme.onMint : TotoroxTheme.textSecondary)
                            .padding(.horizontal, 15)
                            .padding(.vertical, 10)
                            .background {
                                if isSelected {
                                    Capsule()
                                        .fill(TotoroxTheme.mintAccent)
                                        .matchedGeometryEffect(id: "genre", in: genreNamespace)
                                } else {
                                    Capsule().fill(TotoroxTheme.searchBackground)
                                }
                            }
                            .frame(minHeight: 44)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
    }

    private func gameRowButton(for game: CatalogGameID) -> some View {
        Button {
            if game == .allInOne {
                openFeatureOrMaintenance(featureKey: "file_tong_hop", title: game.title(for: language)) {
                    navCoordinator.catalogRoute = .allInOneBundle
                }
            } else {
                TotoroxHaptics.lightTap()
                withAnimation(.easeInOut(duration: 0.2)) {
                    navCoordinator.catalogRoute = .game(game)
                }
            }
        } label: {
            HStack(spacing: 12) {
                gameIconView(for: game, size: 46)

                Text(game.title(for: language))
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 6)

                statusPill(for: game)
                    .fixedSize()

                Image(systemName: "chevron.right")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.55))
            }
            .totoroxCard(cornerRadius: 18, padding: 15)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(TotoroxPressScaleStyle(scale: 0.985))
    }

    @ViewBuilder
    private func statusPill(for game: CatalogGameID) -> some View {
        if game == .allInOne {
            HStack(spacing: 4) {
                Image(systemName: "shippingbox.fill")
                    .font(.system(size: 10, weight: .bold))
                Text(language == .vietnamese ? "Tổng hợp" : "Packs")
                    .font(.system(size: 10.5, weight: .bold))
                    .lineLimit(1)
            }
            .foregroundStyle(game.symbolTint)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(game.symbolTint.opacity(0.14))
            .clipShape(Capsule())
        } else if game.hasDedicatedTools {
            HStack(spacing: 4) {
                Image(systemName: "flame.fill")
                    .font(.system(size: 10, weight: .bold))
                Text(language.text("catalog.badge.aov_hub"))
                    .font(.system(size: 10.5, weight: .bold))
                    .lineLimit(1)
            }
            .foregroundStyle(TotoroxTheme.mintAccent)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(TotoroxTheme.mintAccent.opacity(0.14))
            .clipShape(Capsule())
        } else {
            Text(language.text("catalog.badge.soon"))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(TotoroxTheme.textSecondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(TotoroxTheme.searchBackground)
                .clipShape(Capsule())
        }
    }

    // MARK: - 2. Per-Game Hub

    private func featureStatusBadge(for featureKey: String) -> CatalogTabStatusBadge {
        if license.isFeatureUnderMaintenance(featureKey) {
            return .maintenance
        }
        let item = license.featurePricing(for: featureKey)
        if license.isFeatureUnlocked(featureKey) {
            let isFree = item?.isFree ?? (featureKey == "aov_skin" || featureKey == "merge_plan")
            return isFree ? .unlockedFree : .unlockedPaid
        }
        if let item, item.isBatchMode, item.batchStatus != "active" {
            return item.batchStatus == "upcoming" ? .batchUpcoming : .batchClosed
        }
        if let item, item.isFree, !license.hasActivePackage, featureKey != "aov_skin" {
            return .needsKey
        }
        let lockedPrice = item?.priceVnd ?? 10000
        return .locked(priceVnd: lockedPrice)
    }

    private func featureUpdatedSubtitle(for featureKey: String) -> String {
        if let ts = license.featurePricing(for: featureKey)?.updatedAt, ts > 0 {
            let dateStr = CatalogDateFormatterCache.dayFormatter.string(
                from: Date(timeIntervalSince1970: TimeInterval(ts))
            )
            return language.text("catalog.updated_at", dateStr)
        }
        return language.text("catalog.ready_hint")
    }

    private func openFeatureOrMaintenance(
        featureKey: String,
        title: String,
        onOpen: () -> Void
    ) {
        TotoroxHaptics.lightTap()
        if license.isFeatureUnderMaintenance(featureKey) {
            maintenanceAlert = MaintenanceFeatureAlert(title: title)
            return
        }
        withAnimation(.easeInOut(duration: 0.2)) {
            onOpen()
        }
    }

    private func gameDetailContent(for game: CatalogGameID) -> some View {
        VStack(spacing: 0) {
            compactSubheader(
                backTitle: language.text("tab.catalog"),
                trailingGame: game
            ) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    navCoordinator.catalogRoute = .root
                }
            }

            verticalConstrainedScroll(topPadding: 10, bottomPadding: 28) {
                VStack(alignment: .leading, spacing: 12) {
                    if game == .aov {
                        let modSkinTitle = language.text("catalog.aov.hero.mod_skin")
                        let mergeTitle = language.text("catalog.aov.hero.merge")
                        HStack(spacing: 12) {
                            FieryHeroCardButton(
                                title: modSkinTitle,
                                icon: "flame.fill",
                                palette: .crimsonRed,
                                isMaintenance: license.isFeatureUnderMaintenance("aov_skin")
                            ) {
                                openFeatureOrMaintenance(featureKey: "aov_skin", title: modSkinTitle) {
                                    navCoordinator.catalogRoute = .aovModSkin
                                }
                            }

                            FieryHeroCardButton(
                                title: mergeTitle,
                                icon: "square.stack.3d.up.fill",
                                palette: .blazingGold,
                                isMaintenance: license.isFeatureUnderMaintenance("merge_plan")
                            ) {
                                openFeatureOrMaintenance(featureKey: "merge_plan", title: mergeTitle) {
                                    navCoordinator.catalogRoute = .aovMerge
                                }
                            }
                        }
                    }

                    ForEach(CatalogSubFeatureID.pills(for: game)) { subItem in
                        let fKey = subItem.featureKey(for: game)
                        let subTitle = subItem.title(for: language)
                        secondaryTabRowCard(for: subItem, game: game) {
                            openFeatureOrMaintenance(featureKey: fKey, title: subTitle) {
                                if game == .aov && subItem == .updateModSkin {
                                    navCoordinator.catalogRoute = .aovUpdateModSkin
                                } else if game == .aov && subItem == .chromaSkin {
                                    navCoordinator.catalogRoute = .aovChromaSkin
                                } else {
                                    navCoordinator.catalogRoute = .subFeature(game: game, feature: subItem)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func secondaryTabRowCard(
        for item: CatalogSubFeatureID,
        game: CatalogGameID,
        action: @escaping () -> Void
    ) -> some View {
        let isHighlighted = item.isSemiHighlighted
        let isChroma = (item == .chromaSkin)
        let isDark = (themeManager.mode == .dark)
        let fKey = item.featureKey(for: game)
        let badge = featureStatusBadge(for: fKey)
        let isMaintenance: Bool = {
            if case .maintenance = badge { return true }
            return false
        }()

        let rainbowColors: [Color] = [
            Color(red: 0.00, green: 0.88, blue: 1.00), // Cyan băng
            Color(red: 0.31, green: 0.42, blue: 1.00), // Xanh điện
            Color(red: 0.62, green: 0.30, blue: 1.00), // Tím hoàng gia
            Color(red: 1.00, green: 0.24, blue: 0.67), // Hồng neon
            Color(red: 1.00, green: 0.70, blue: 0.28), // Vàng hổ phách
            Color(red: 0.00, green: 0.88, blue: 1.00)  // Khép vòng holographic
        ]
        let rainbowTextColors: [Color] = isDark
            ? [
                Color(red: 0.45, green: 0.94, blue: 1.00),
                Color(red: 0.72, green: 0.56, blue: 1.00),
                Color(red: 1.00, green: 0.54, blue: 0.82)
            ]
            : [
                Color(red: 0.04, green: 0.44, blue: 0.82),
                Color(red: 0.44, green: 0.18, blue: 0.84),
                Color(red: 0.82, green: 0.14, blue: 0.48)
            ]
        let chromaSoftFill = LinearGradient(
            colors: isDark
                ? [
                    Color(red: 0.10, green: 0.12, blue: 0.20).opacity(0.96),
                    Color(red: 0.15, green: 0.11, blue: 0.24).opacity(0.96)
                ]
                : [
                    Color(red: 0.96, green: 0.97, blue: 1.00).opacity(0.98),
                    Color(red: 0.97, green: 0.95, blue: 1.00).opacity(0.98)
                ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )

        let royalFill = LinearGradient(
            colors: isDark
                ? [
                    Color(red: 0.21, green: 0.12, blue: 0.34).opacity(0.95),
                    Color(red: 0.14, green: 0.10, blue: 0.24).opacity(0.95)
                ]
                : [
                    Color(red: 0.96, green: 0.93, blue: 1.00).opacity(0.96),
                    Color(red: 0.91, green: 0.87, blue: 1.00).opacity(0.96)
                ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )

        let effectiveAccent = isMaintenance ? Color.orange : item.accentColor
        let effectiveBadgeColors: [Color] = isMaintenance
            ? [Color(red: 0.98, green: 0.62, blue: 0.16), Color(red: 0.90, green: 0.42, blue: 0.08)]
            : item.badgeGradientColors
        let effectiveTitleColor: Color = isMaintenance
            ? (isDark ? Color(red: 1.00, green: 0.82, blue: 0.58) : Color(red: 0.66, green: 0.32, blue: 0.04))
            : item.titleTintColor(isDark: isDark)

        let tintedCardFill = LinearGradient(
            colors: isDark
                ? [
                    effectiveAccent.opacity(isHighlighted ? 0.26 : 0.18),
                    effectiveAccent.opacity(isHighlighted ? 0.12 : 0.07)
                ]
                : [
                    effectiveAccent.opacity(isHighlighted ? 0.13 : 0.09),
                    effectiveAccent.opacity(isHighlighted ? 0.06 : 0.03)
                ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )

        return Button(action: action) {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isChroma || reduceMotion)) { timeline in
                let spinDeg = isChroma && !reduceMotion
                    ? (timeline.date.timeIntervalSinceReferenceDate * 42.0).truncatingRemainder(dividingBy: 360.0)
                    : 0.0

                HStack(spacing: 13) {
                    ZStack {
                        if isChroma && !isMaintenance {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: isDark
                                            ? [Color(red: 0.12, green: 0.14, blue: 0.24), Color(red: 0.20, green: 0.12, blue: 0.30)]
                                            : [Color(red: 0.11, green: 0.13, blue: 0.22), Color(red: 0.22, green: 0.13, blue: 0.32)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 42, height: 42)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(
                                            LinearGradient(
                                                colors: Array(rainbowColors.dropLast()),
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            ),
                                            lineWidth: 1.25
                                        )
                                )
                                .shadow(color: Color(red: 0.45, green: 0.35, blue: 1.00).opacity(0.30), radius: 6, y: 2)

                            Image(systemName: item.iconName)
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(
                                    LinearGradient(
                                        colors: [
                                            Color(red: 0.30, green: 0.94, blue: 1.00),
                                            Color(red: 0.78, green: 0.56, blue: 1.00),
                                            Color(red: 1.00, green: 0.46, blue: 0.80)
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                        } else {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: effectiveBadgeColors,
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 42, height: 42)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(Color.white.opacity(isDark ? 0.22 : 0.38), lineWidth: 0.8)
                                )
                                .shadow(color: effectiveAccent.opacity(isDark ? 0.34 : 0.28), radius: 5, y: 2)

                            Image(systemName: isMaintenance ? "wrench.and.screwdriver.fill" : item.iconName)
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        if isChroma && !isMaintenance {
                            Text(item.title(for: language))
                                .font(.system(size: 15.5, weight: .heavy))
                                .foregroundStyle(
                                    LinearGradient(
                                        colors: rainbowTextColors,
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .lineLimit(2)
                                .minimumScaleFactor(0.82)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            Text(item.title(for: language))
                                .font(.system(size: 15.5, weight: .bold))
                                .foregroundStyle(effectiveTitleColor)
                                .lineLimit(2)
                                .minimumScaleFactor(0.82)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        HStack(spacing: 3.5) {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(featureUpdatedSubtitle(for: fKey))
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .foregroundStyle(TotoroxTheme.textSecondary)
                    }

                    Spacer(minLength: 4)

                    secondaryStatusBadgeView(badge)
                        .fixedSize()

                    Image(systemName: "chevron.right")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(
                            isChroma && !isMaintenance
                                ? Color(red: 0.86, green: 0.30, blue: 0.64).opacity(0.85)
                                : effectiveAccent.opacity(0.80)
                        )
                        .fixedSize()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity)
                .background {
                    if isChroma && !isMaintenance {
                        RoundedRectangle(cornerRadius: 16, style: .continuous).fill(chromaSoftFill)
                    } else if isHighlighted && !isMaintenance {
                        RoundedRectangle(cornerRadius: 16, style: .continuous).fill(royalFill)
                    } else {
                        ZStack {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(TotoroxTheme.activeCardBackground)
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(tintedCardFill)
                        }
                    }
                }
                .overlay {
                    if isChroma && !isMaintenance {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(
                                AngularGradient(
                                    gradient: Gradient(colors: rainbowColors),
                                    center: .center,
                                    angle: .degrees(spinDeg)
                                ),
                                lineWidth: 1.5
                            )
                    } else {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(
                                effectiveAccent.opacity(isDark ? (isHighlighted ? 0.44 : 0.36) : (isHighlighted ? 0.34 : 0.28)),
                                lineWidth: isHighlighted ? 1.15 : 1.0
                            )
                    }
                }
                .shadow(
                    color: isChroma && !isMaintenance
                        ? Color(red: 0.72, green: 0.32, blue: 0.98).opacity(isDark ? 0.24 : 0.15)
                        : effectiveAccent.opacity(isDark ? 0.18 : (isHighlighted ? 0.14 : 0.10)),
                    radius: isChroma ? 7 : 6,
                    x: 0,
                    y: 2
                )
                .opacity(isMaintenance ? 0.90 : 1.0)
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
        .buttonStyle(TotoroxPressScaleStyle(scale: 0.985))
    }

    @ViewBuilder
    private func secondaryStatusBadgeView(_ badge: CatalogTabStatusBadge) -> some View {
        switch badge {
        case .maintenance:
            HStack(spacing: 3.5) {
                Image(systemName: "wrench.and.screwdriver.fill")
                    .font(.system(size: 9, weight: .bold))
                Text(language.text("catalog.status.maintenance"))
                    .font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(Color.orange)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.orange.opacity(0.14))
            .clipShape(Capsule())

        case .unlockedFree:
            HStack(spacing: 3.5) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 9, weight: .bold))
                Text(language.text("catalog.status.free"))
                    .font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(TotoroxTheme.mintAccent)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(TotoroxTheme.mintAccent.opacity(0.13))
            .clipShape(Capsule())

        case .unlockedPaid:
            HStack(spacing: 3.5) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 9, weight: .bold))
                Text(language.text("catalog.status.purchased"))
                    .font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(TotoroxTheme.mintAccent)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(TotoroxTheme.mintAccent.opacity(0.13))
            .clipShape(Capsule())

        case .needsKey:
            HStack(spacing: 3.5) {
                Image(systemName: "key.fill")
                    .font(.system(size: 9, weight: .bold))
                Text(language.text("catalog.status.needs_key"))
                    .font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(Color.orange)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.orange.opacity(0.14))
            .clipShape(Capsule())

        case .batchUpcoming:
            HStack(spacing: 3.5) {
                Image(systemName: "clock.fill")
                    .font(.system(size: 9, weight: .bold))
                Text(language.text("catalog.status.batch_upcoming"))
                    .font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(Color.blue)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.blue.opacity(0.13))
            .clipShape(Capsule())

        case .batchClosed:
            HStack(spacing: 3.5) {
                Image(systemName: "clock.badge.xmark.fill")
                    .font(.system(size: 9, weight: .bold))
                Text(language.text("catalog.status.batch_closed"))
                    .font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(Color.orange)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.orange.opacity(0.14))
            .clipShape(Capsule())

        case .locked(let priceVnd):
            HStack(spacing: 3.5) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 9, weight: .bold))
                Text(TotoroxCurrency.formatCompactK(priceVnd))
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
            }
            .foregroundStyle(Color.orange)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.orange.opacity(0.14))
            .clipShape(Capsule())
        }
    }

    // MARK: - 3. Embedded Feature Screens

    private var aovModSkinContent: some View {
        let isDark = (themeManager.mode == .dark)
        return VStack(spacing: 0) {
            compactSubheader(
                backTitle: CatalogGameID.aov.title(for: language),
                trailingGame: .aov,
                isOnVibrantBackground: true,
                vibrantLightAccent: CatalogScreenPalette.crimsonRed.accent(isDark: isDark)
            ) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    navCoordinator.catalogRoute = .game(.aov)
                }
            }

            if license.isFeatureUnlocked("aov_skin") {
                ModStoreView(isEmbedded: true, config: .aovModSkin)
            } else {
                verticalConstrainedScroll(topPadding: 10, bottomPadding: 32) {
                    FeatureUnlockGateView(
                        featureKey: "aov_skin",
                        fallbackTitle: language.text("catalog.aov.hero.mod_skin"),
                        fallbackDescription: language.text("modstore.header.subtitle"),
                        accentColor: CatalogScreenPalette.crimsonRed.accent(isDark: isDark),
                        isOnVibrantBackground: true
                    )
                }
            }
        }
    }

    private var aovMergeContent: some View {
        let isDark = (themeManager.mode == .dark)
        return VStack(spacing: 0) {
            compactSubheader(
                backTitle: CatalogGameID.aov.title(for: language),
                trailingGame: nil,
                isOnVibrantBackground: true,
                vibrantLightAccent: CatalogScreenPalette.blazingGold.accent(isDark: isDark)
            ) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    navCoordinator.catalogRoute = .game(.aov)
                }
            }

            if license.isFeatureUnlocked("merge_plan") {
                MergeFileView(isEmbedded: true)
            } else {
                verticalConstrainedScroll(topPadding: 10, bottomPadding: 32) {
                    FeatureUnlockGateView(
                        featureKey: "merge_plan",
                        fallbackTitle: language.text("catalog.aov.hero.merge"),
                        fallbackDescription: language.text("merge.header.subtitle"),
                        accentColor: CatalogScreenPalette.blazingGold.accent(isDark: isDark),
                        isOnVibrantBackground: true
                    )
                }
            }
        }
    }

    private var aovChromaSkinContent: some View {
        VStack(spacing: 0) {
            compactSubheader(
                backTitle: CatalogGameID.aov.title(for: language),
                trailingGame: .aov
            ) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    navCoordinator.catalogRoute = .game(.aov)
                }
            }

            if license.isFeatureUnlocked("da_sac") {
                ChromaSkinView(isEmbedded: true)
            } else {
                verticalConstrainedScroll(topPadding: 10, bottomPadding: 32) {
                    FeatureUnlockGateView(
                        featureKey: "da_sac",
                        fallbackTitle: CatalogSubFeatureID.chromaSkin.title(for: language),
                        fallbackDescription: language == .vietnamese
                            ? "Ném file .toto / .zip vào để đổi màu skin theo dải RGB tự do."
                            : "Drop a .toto or .zip mod to customize skin colors with free RGB.",
                        accentColor: CatalogSubFeatureID.chromaSkin.accentColor,
                        isOnVibrantBackground: false
                    )
                }
            }
        }
    }

    private var aovUpdateModSkinContent: some View {
        VStack(spacing: 0) {
            compactSubheader(
                backTitle: CatalogGameID.aov.title(for: language),
                trailingGame: .aov
            ) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    navCoordinator.catalogRoute = .game(.aov)
                }
            }

            UpdateModSkinView(isEmbedded: true)
        }
    }

    private var allInOneBundleContent: some View {
        VStack(spacing: 0) {
            compactSubheader(
                backTitle: language.text("tab.catalog"),
                trailingGame: .allInOne
            ) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    navCoordinator.catalogRoute = .root
                }
            }

            if license.isFeatureUnlocked("file_tong_hop") {
                ModStoreView(isEmbedded: true, config: .allInOneBundle)
            } else {
                verticalConstrainedScroll(topPadding: 10, bottomPadding: 32) {
                    FeatureUnlockGateView(
                        featureKey: "file_tong_hop",
                        fallbackTitle: CatalogGameID.allInOne.title(for: language),
                        fallbackDescription: language == .vietnamese
                            ? "Kho gói mod tổng hợp sẵn nhiều tướng, cài nhanh 1 chạm."
                            : "Curated multi-hero mod packs ready for 1-tap install.",
                        accentColor: CatalogGameID.allInOne.symbolTint,
                        isOnVibrantBackground: false
                    )
                }
            }
        }
    }

    private func subFeatureDetailContent(
        game: CatalogGameID,
        feature: CatalogSubFeatureID
    ) -> some View {
        let isDark = (themeManager.mode == .dark)
        let isHokSkin = (game == .aov && feature == .hokSkin)
        let storeConfig: ModStoreSectionConfig = {
            if game == .aov {
                switch feature {
                case .hokSkin: return .hokSkin
                case .chromaSkin: return .chromaSkin
                case .camXa: return .camXa
                case .modMap: return .modMap
                case .fixLag: return .fixLag
                default: return .aovModSkin
                }
            }
            return .battleRoyale(game: game, feature: feature)
        }()

        return VStack(spacing: 0) {
            compactSubheader(
                backTitle: game.title(for: language),
                trailingGame: isHokSkin ? nil : game,
                isOnVibrantBackground: isHokSkin,
                vibrantLightAccent: isHokSkin ? CatalogScreenPalette.royalViolet.accent(isDark: isDark) : nil
            ) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    navCoordinator.catalogRoute = .game(game)
                }
            }

            let featureKey = feature.featureKey(for: game)
            if license.isFeatureUnlocked(featureKey) {
                ModStoreView(isEmbedded: true, config: storeConfig)
            } else {
                verticalConstrainedScroll(topPadding: 10, bottomPadding: 32) {
                    FeatureUnlockGateView(
                        featureKey: featureKey,
                        fallbackTitle: feature.title(for: language),
                        fallbackDescription: "",
                        accentColor: feature.accentColor,
                        isOnVibrantBackground: isHokSkin
                    )
                }
            }
        }
    }

    // MARK: - Shared Header & Bundled Game Icon View

    private func compactSubheader(
        backTitle: String,
        trailingGame: CatalogGameID?,
        isOnVibrantBackground: Bool = false,
        vibrantLightAccent: Color? = nil,
        onBack: @escaping () -> Void
    ) -> some View {
        let isDark = (themeManager.mode == .dark)
        let useWhiteVibrantInk = isOnVibrantBackground && isDark
        let useLightVibrantGlass = isOnVibrantBackground && !isDark
        let lightVibrantTint = vibrantLightAccent ?? TotoroxTheme.textPrimary

        return HStack(spacing: 10) {
            Button(action: onBack) {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 13.5, weight: .bold))
                    Text(backTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.78)
                        .layoutPriority(1)
                }
                .foregroundStyle(
                    useWhiteVibrantInk
                        ? Color.white
                        : (useLightVibrantGlass ? lightVibrantTint : TotoroxTheme.mintAccent)
                )
                .padding(.horizontal, isOnVibrantBackground ? 12 : 0)
                .padding(.vertical, 6)
                .background {
                    if useWhiteVibrantInk {
                        Capsule()
                            .fill(Color.white.opacity(0.20))
                            .overlay(
                                Capsule()
                                    .strokeBorder(Color.white.opacity(0.36), lineWidth: 0.9)
                            )
                    } else if useLightVibrantGlass {
                        Capsule()
                            .fill(Color.white.opacity(0.84))
                            .overlay(
                                Capsule()
                                    .strokeBorder(lightVibrantTint.opacity(0.26), lineWidth: 0.9)
                            )
                            .shadow(color: Color.black.opacity(0.05), radius: 3, x: 0, y: 1.5)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(TotoroxPressScaleStyle())

            Spacer(minLength: 8)

            if let game = trailingGame {
                HStack(spacing: 7) {
                    gameIconView(for: game, size: 24)
                    Text(game.title(for: language))
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(useWhiteVibrantInk ? Color.white : TotoroxTheme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .padding(.horizontal, isOnVibrantBackground ? 10 : 0)
                .padding(.vertical, isOnVibrantBackground ? 4.5 : 0)
                .background {
                    if useWhiteVibrantInk {
                        Capsule()
                            .fill(Color.white.opacity(0.18))
                            .overlay(
                                Capsule()
                                    .strokeBorder(Color.white.opacity(0.32), lineWidth: 0.9)
                            )
                    } else if useLightVibrantGlass {
                        Capsule()
                            .fill(Color.white.opacity(0.84))
                            .overlay(
                                Capsule()
                                    .strokeBorder(Color.black.opacity(0.10), lineWidth: 0.9)
                            )
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private func gameIconView(for game: CatalogGameID, size: CGFloat) -> some View {
        let radius = size * 0.225
        if let bundled = UIImage(named: game.assetLogoName) {
            Image(uiImage: bundled)
                .resizable()
                .interpolation(.high)
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .stroke(Color.white.opacity(0.18), lineWidth: 0.7)
                )
                .shadow(color: Color.black.opacity(0.12), radius: 3, x: 0, y: 1.5)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(game.symbolTint.opacity(0.14))
                Image(systemName: game.fallbackSymbol)
                    .font(.system(size: size * 0.43, weight: .semibold))
                    .foregroundStyle(game.symbolTint)
            }
            .frame(width: size, height: size)
        }
    }
}
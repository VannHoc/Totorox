import SwiftUI
import UIKit

/// Bảng màu đồng bộ Light/Dark cho từng màn hình con trong Tab Danh mục:
/// giữ banner rực rỡ ở đỉnh và viền card/nút màu nhấn trên nền cực quang động.
enum CatalogScreenPalette: Equatable, Sendable {
    case crimsonRed    // Mod Skin AOV
    case blazingGold   // Gộp File
    case royalViolet   // Skin Vương Giả
    case oceanBlue     // Cam xa / Update Mod Skin
    case emeraldMint   // Mod map / Fix lag
    case sunsetOrange  // PUBG / Free Fire

    func accent(isDark: Bool) -> Color {
        switch self {
        case .crimsonRed:
            return isDark
                ? Color(red: 0.98, green: 0.38, blue: 0.34)
                : Color(red: 0.82, green: 0.12, blue: 0.14)
        case .blazingGold:
            return isDark
                ? Color(red: 0.99, green: 0.72, blue: 0.18)
                : Color(red: 0.76, green: 0.42, blue: 0.02)
        case .royalViolet:
            return isDark
                ? Color(red: 0.71, green: 0.53, blue: 0.99)
                : Color(red: 0.45, green: 0.18, blue: 0.84)
        case .oceanBlue:
            return isDark
                ? Color(red: 0.36, green: 0.70, blue: 0.99)
                : Color(red: 0.11, green: 0.45, blue: 0.86)
        case .emeraldMint:
            return TotoroxTheme.mintAccent
        case .sunsetOrange:
            return isDark
                ? Color(red: 0.97, green: 0.54, blue: 0.25)
                : Color(red: 0.82, green: 0.36, blue: 0.08)
        }
    }

    var primaryButtonGradient: LinearGradient {
        let colors: [Color]
        switch self {
        case .crimsonRed:
            colors = [Color(red: 0.77, green: 0.12, blue: 0.16), Color(red: 0.94, green: 0.25, blue: 0.16)]
        case .blazingGold:
            colors = [Color(red: 0.78, green: 0.42, blue: 0.03), Color(red: 0.95, green: 0.60, blue: 0.06)]
        case .royalViolet:
            colors = [Color(red: 0.44, green: 0.17, blue: 0.82), Color(red: 0.60, green: 0.26, blue: 0.91)]
        case .oceanBlue:
            colors = [Color(red: 0.11, green: 0.46, blue: 0.88), Color(red: 0.18, green: 0.62, blue: 0.95)]
        case .emeraldMint:
            colors = [TotoroxTheme.mintAccent, Color(red: 0.10, green: 0.66, blue: 0.54)]
        case .sunsetOrange:
            colors = [Color(red: 0.82, green: 0.35, blue: 0.08), Color(red: 0.93, green: 0.48, blue: 0.16)]
        }
        return LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
    }

    var heroGradientColors: [Color] {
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
        case .royalViolet:
            return [Color(red: 0.38, green: 0.12, blue: 0.78), Color(red: 0.64, green: 0.25, blue: 0.94)]
        case .oceanBlue:
            return [Color(red: 0.08, green: 0.38, blue: 0.84), Color(red: 0.18, green: 0.64, blue: 0.96)]
        case .emeraldMint:
            return [Color(red: 0.05, green: 0.56, blue: 0.48), TotoroxTheme.mintAccent]
        case .sunsetOrange:
            return [Color(red: 0.78, green: 0.28, blue: 0.05), Color(red: 0.96, green: 0.49, blue: 0.14)]
        }
    }

    var heroGradient: LinearGradient {
        LinearGradient(colors: heroGradientColors, startPoint: .bottomLeading, endPoint: .topTrailing)
    }

    var emberGlowColor: Color {
        switch self {
        case .crimsonRed:
            return Color(red: 1.00, green: 0.50, blue: 0.20)
        case .blazingGold:
            return Color(red: 1.00, green: 0.92, blue: 0.42)
        case .royalViolet:
            return Color(red: 0.78, green: 0.56, blue: 1.00)
        case .oceanBlue:
            return Color(red: 0.42, green: 0.78, blue: 1.00)
        case .emeraldMint:
            return Color(red: 0.36, green: 0.90, blue: 0.78)
        case .sunsetOrange:
            return Color(red: 1.00, green: 0.62, blue: 0.30)
        }
    }

    func glassCardFill(isDark: Bool) -> Color {
        isDark
            ? Color(red: 0.106, green: 0.122, blue: 0.162).opacity(0.92)
            : Color(red: 1.000, green: 1.000, blue: 1.000).opacity(0.94)
    }

    func opaqueCardFill(isDark: Bool) -> Color {
        isDark
            ? Color(red: 0.106, green: 0.122, blue: 0.162)
            : Color.white
    }

    func glassCardBorder(isDark: Bool) -> Color {
        accent(isDark: isDark).opacity(isDark ? 0.38 : 0.28)
    }

    func cardTextPrimary(isDark: Bool) -> Color {
        isDark
            ? Color(red: 0.976, green: 0.980, blue: 0.984)
            : Color(red: 0.067, green: 0.094, blue: 0.153)
    }

    func cardTextSecondary(isDark: Bool) -> Color {
        isDark
            ? Color(red: 0.710, green: 0.753, blue: 0.816)
            : Color(red: 0.294, green: 0.333, blue: 0.388)
    }

    func cardInnerSurface(isDark: Bool) -> Color {
        isDark
            ? Color(red: 0.125, green: 0.148, blue: 0.202).opacity(0.92)
            : Color(red: 0.945, green: 0.953, blue: 0.972).opacity(0.94)
    }
}

struct CatalogAmbientBackground: View {
    let palette: CatalogScreenPalette
    var showSparks: Bool = true

    @ObservedObject private var themeManager = ThemeManager.shared
    var activity = EffectActivity()
    private var reduceMotion: Bool { activity.reduceMotion }

    var body: some View {
        let isDark = (themeManager.mode == .dark)
        let frameInterval = showSparks ? (1.0 / 30.0) : (1.0 / 12.0)

        TimelineView(.animation(minimumInterval: frameInterval, paused: !activity.shouldAnimate)) { context in
            let t = reduceMotion ? 0.0 : context.date.timeIntervalSinceReferenceDate

            ZStack {
                baseBackdrop(isDark: isDark)

                Canvas { ctx, size in
                    drawAuroraOrbs(in: &ctx, size: size, time: t, isDark: isDark)
                    if showSparks {
                        drawFloatingSparks(in: &ctx, size: size, time: t, isDark: isDark)
                    }
                }
            }
            .drawingGroup(opaque: true)
        }
        .ignoresSafeArea(.all)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func baseBackdrop(isDark: Bool) -> some View {
        let primary = palette.accent(isDark: isDark)
        let secondary = palette.emberGlowColor

        ZStack {
            TotoroxTheme.pageBackground
            LinearGradient(
                colors: isDark
                    ? [
                        Color(red: 0.055, green: 0.065, blue: 0.095),
                        primary.opacity(0.18),
                        Color(red: 0.048, green: 0.058, blue: 0.086)
                    ]
                    : [
                        primary.opacity(0.15),
                        secondary.opacity(0.10),
                        Color(red: 0.976, green: 0.982, blue: 0.994)
                    ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    private func drawAuroraOrbs(
        in ctx: inout GraphicsContext,
        size: CGSize,
        time: Double,
        isDark: Bool
    ) {
        let primary = palette.accent(isDark: isDark)
        let ember = palette.emberGlowColor
        let baseAlpha = isDark ? 0.30 : 0.22

        let orb1Center = CGPoint(
            x: size.width * (0.22 + 0.14 * sin(time * 0.55)),
            y: size.height * (0.14 + 0.07 * cos(time * 0.42))
        )
        let orb1Radius = max(size.width, size.height) * 0.54
        ctx.fill(
            Path(ellipseIn: CGRect(
                x: orb1Center.x - orb1Radius,
                y: orb1Center.y - orb1Radius,
                width: orb1Radius * 2,
                height: orb1Radius * 2
            )),
            with: .radialGradient(
                Gradient(colors: [
                    primary.opacity(baseAlpha * 1.15),
                    ember.opacity(baseAlpha * 0.45),
                    Color.clear
                ]),
                center: orb1Center,
                startRadius: 8,
                endRadius: orb1Radius
            )
        )

        let orb2Center = CGPoint(
            x: size.width * (0.80 + 0.12 * cos(time * 0.48 + 1.2)),
            y: size.height * (0.38 + 0.10 * sin(time * 0.38 + 0.8))
        )
        let orb2Radius = max(size.width, size.height) * 0.48
        ctx.fill(
            Path(ellipseIn: CGRect(
                x: orb2Center.x - orb2Radius,
                y: orb2Center.y - orb2Radius,
                width: orb2Radius * 2,
                height: orb2Radius * 2
            )),
            with: .radialGradient(
                Gradient(colors: [
                    ember.opacity(baseAlpha * 0.95),
                    primary.opacity(baseAlpha * 0.35),
                    Color.clear
                ]),
                center: orb2Center,
                startRadius: 6,
                endRadius: orb2Radius
            )
        )

        let orb3Center = CGPoint(
            x: size.width * (0.45 + 0.18 * sin(time * 0.35 + 2.4)),
            y: size.height * (0.82 + 0.08 * cos(time * 0.44 + 1.9))
        )
        let orb3Radius = max(size.width, size.height) * 0.50
        ctx.fill(
            Path(ellipseIn: CGRect(
                x: orb3Center.x - orb3Radius,
                y: orb3Center.y - orb3Radius,
                width: orb3Radius * 2,
                height: orb3Radius * 2
            )),
            with: .radialGradient(
                Gradient(colors: [
                    primary.opacity(baseAlpha * 0.85),
                    Color.clear
                ]),
                center: orb3Center,
                startRadius: 6,
                endRadius: orb3Radius
            )
        )
    }

    private func drawFloatingSparks(
        in ctx: inout GraphicsContext,
        size: CGSize,
        time: Double,
        isDark: Bool
    ) {
        let particleCount = 18
        let primary = palette.accent(isDark: isDark)
        let ember = palette.emberGlowColor

        for i in 0..<particleCount {
            let seed = Double(i) * 1.6180339
            let speed = 0.055 + Double(i % 5) * 0.014
            let progress = (time * speed + seed).truncatingRemainder(dividingBy: 1.0)

            let baseX = (Double((i * 53 + 17) % 100) / 100.0) * size.width
            let sway = sin(time * (1.1 + Double(i % 3) * 0.35) + seed * 4.0) * 14.0
            let x = baseX + sway
            let y = size.height * (1.04 - 1.08 * progress)

            let fadeEdge = sin(progress * .pi)
            let alpha = fadeEdge * (isDark ? 0.68 : 0.52)
            let radius = CGFloat(1.8 + Double(i % 4) * 0.85)
            let sparkColor = (i % 2 == 0) ? ember : primary

            let glowRadius = radius * 3.0
            let center = CGPoint(x: x, y: y)
            ctx.fill(
                Path(ellipseIn: CGRect(
                    x: center.x - glowRadius,
                    y: center.y - glowRadius,
                    width: glowRadius * 2,
                    height: glowRadius * 2
                )),
                with: .radialGradient(
                    Gradient(colors: [
                        sparkColor.opacity(alpha),
                        Color.clear
                    ]),
                    center: center,
                    startRadius: 0,
                    endRadius: glowRadius
                )
            )

            ctx.fill(
                Path(ellipseIn: CGRect(
                    x: center.x - radius,
                    y: center.y - radius,
                    width: radius * 2,
                    height: radius * 2
                )),
                with: .color((isDark ? Color.white : sparkColor).opacity(alpha * 0.9))
            )
        }
    }
}

extension View {
    func glassCardSurface(palette: CatalogScreenPalette, isDark: Bool, cornerRadius: CGFloat = 20) -> some View {
        self
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(palette.glassCardFill(isDark: isDark))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(palette.glassCardBorder(isDark: isDark), lineWidth: isDark ? 1.1 : 0.95)
            )
            .shadow(
                color: isDark ? Color.black.opacity(0.32) : Color.black.opacity(0.06),
                radius: 10,
                x: 0,
                y: 4
            )
    }
}

/// Thẻ tiêu đề ngang gọn gàng (chiều cao cố định 66pt), viền sáng mảnh và quầng sáng dịu.
struct VibrantHeroHeaderCard<TrailingContent: View>: View {
    let title: String
    var subtitle: String? = nil
    let iconName: String
    let palette: CatalogScreenPalette
    @ViewBuilder let trailingContent: () -> TrailingContent

    @ObservedObject private var themeManager = ThemeManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isBreathing: Bool = false

    var body: some View {
        let isDark = (themeManager.mode == .dark)

        ZStack {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(palette.heroGradient)

            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: isDark
                            ? [Color.black.opacity(0.28), Color.white.opacity(0.08)]
                            : [Color.white.opacity(0.22), Color.black.opacity(0.10)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            GeometryReader { geo in
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    palette.emberGlowColor.opacity(isDark ? 0.36 : 0.44),
                                    Color.clear
                                ],
                                center: .center,
                                startRadius: 4,
                                endRadius: max(geo.size.width, geo.size.height) * 0.55
                            )
                        )
                        .frame(width: geo.size.width * 0.75, height: geo.size.width * 0.75)
                        .scaleEffect(isBreathing ? 1.12 : 0.92)
                        .opacity(isBreathing ? 0.92 : 0.55)
                        .position(x: geo.size.width * 0.18, y: geo.size.height * 0.35)

                    Image(systemName: iconName)
                        .font(.system(size: 64, weight: .black))
                        .foregroundStyle(Color.white.opacity(0.14))
                        .rotationEffect(.degrees(-10))
                        .position(x: geo.size.width - 30, y: geo.size.height * 0.55)

                    LinearGradient(
                        colors: [Color.clear, Color.black.opacity(isDark ? 0.28 : 0.16)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .allowsHitTesting(false)

            HStack(alignment: .center, spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.white.opacity(0.22))
                        .frame(width: 38, height: 38)
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.45), lineWidth: 1.0)
                        )

                    Image(systemName: iconName)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Color.white)
                        .shadow(color: Color.black.opacity(0.25), radius: 2, x: 0, y: 1)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 16.5, weight: .heavy))
                        .foregroundStyle(Color.white)
                        .shadow(color: Color.black.opacity(0.28), radius: 3, x: 0, y: 1)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)

                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.86))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                }

                Spacer(minLength: 6)

                trailingContent()
            }
            .padding(.horizontal, 13)
        }
        .frame(height: 66)
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isDark ? 0.58 : 0.82),
                            Color.white.opacity(isDark ? 0.16 : 0.28)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.4
                )
        )
        .shadow(
            color: Color.black.opacity(isDark ? 0.35 : 0.16),
            radius: 10,
            x: 0,
            y: 5
        )
        .repeatingEffect($isBreathing, from: false, to: true, animation: .easeInOut(duration: 3.2))
    }
}

struct ModStoreSectionConfig: Equatable, Sendable {
    let titleKey: String
    let iconName: String
    let serverCategoryQuery: String
    let showCategoryFilterPills: Bool
    let isAOVSkinCatalog: Bool
    let palette: CatalogScreenPalette
    let targetBundleID: String

    var featureKey: String {
        isAOVSkinCatalog ? "aov_skin" : serverCategoryQuery
    }

    static let aovModSkin = ModStoreSectionConfig(
        titleKey: "catalog.aov.hero.mod_skin",
        iconName: "flame.fill",
        serverCategoryQuery: "skin,bundle",
        showCategoryFilterPills: false,
        isAOVSkinCatalog: true,
        palette: .crimsonRed,
        targetBundleID: "com.garena.game.kgvn"
    )

    static let hokSkin = ModStoreSectionConfig(
        titleKey: "catalog.sub.hok_skin",
        iconName: "crown.fill",
        serverCategoryQuery: "hok_skin",
        showCategoryFilterPills: false,
        isAOVSkinCatalog: false,
        palette: .royalViolet,
        targetBundleID: "com.garena.game.kgvn"
    )

    static let camXa = ModStoreSectionConfig(
        titleKey: "catalog.sub.cam_xa",
        iconName: "viewfinder",
        serverCategoryQuery: "cam_xa",
        showCategoryFilterPills: false,
        isAOVSkinCatalog: false,
        palette: .oceanBlue,
        targetBundleID: "com.garena.game.kgvn"
    )

    static let modMap = ModStoreSectionConfig(
        titleKey: "catalog.sub.mod_map",
        iconName: "map.fill",
        serverCategoryQuery: "mod_map",
        showCategoryFilterPills: false,
        isAOVSkinCatalog: false,
        palette: .emeraldMint,
        targetBundleID: "com.garena.game.kgvn"
    )

    static let fixLag = ModStoreSectionConfig(
        titleKey: "catalog.sub.fix_lag",
        iconName: "bolt.shield.fill",
        serverCategoryQuery: "fix_lag",
        showCategoryFilterPills: false,
        isAOVSkinCatalog: false,
        palette: .emeraldMint,
        targetBundleID: "com.garena.game.kgvn"
    )

    static let chromaSkin = ModStoreSectionConfig(
        titleKey: "catalog.sub.chroma_skin",
        iconName: "sparkles",
        serverCategoryQuery: "da_sac",
        showCategoryFilterPills: false,
        isAOVSkinCatalog: false,
        palette: .royalViolet,
        targetBundleID: "com.garena.game.kgvn"
    )

    static let allInOneBundle = ModStoreSectionConfig(
        titleKey: "catalog.game.all_in_one",
        iconName: "shippingbox.fill",
        serverCategoryQuery: "file_tong_hop",
        showCategoryFilterPills: false,
        isAOVSkinCatalog: false,
        palette: .emeraldMint,
        targetBundleID: "com.garena.game.kgvn"
    )

    static func battleRoyale(game: CatalogGameID, feature: CatalogSubFeatureID) -> ModStoreSectionConfig {
        let isPUBG = (game == .pubg)
        let cat: String
        if feature == .brModSkin {
            cat = isPUBG ? "pubg_skin" : "ff_skin"
        } else {
            cat = isPUBG ? "pubg_fix_lag" : "ff_fix_lag"
        }
        return ModStoreSectionConfig(
            titleKey: feature == .brModSkin ? "catalog.sub.br_mod_skin" : "catalog.sub.fix_lag",
            iconName: feature.iconName,
            serverCategoryQuery: cat,
            showCategoryFilterPills: false,
            isAOVSkinCatalog: false,
            palette: .sunsetOrange,
            targetBundleID: game.bundleCandidates.first ?? "com.garena.game.kgvn"
        )
    }
}

enum CatalogGateAction: String, Sendable {
    case modDownload = "mod_download"
    case mergePlan = "merge_plan"
    case modUpdate = "mod_update"
}

enum CatalogGateError: LocalizedError {
    case cancelled
    case notAuthenticated
    case failed(String)

    var errorDescription: String? {
        let lang = AppLanguage.current
        switch self {
        case .cancelled:
            return lang.text("gate.error.cancelled")
        case .notAuthenticated:
            return lang.text("modupdater.error.not_authenticated")
        case .failed(let msg):
            return msg
        }
    }
}

struct ActiveCatalogGatePrompt: Identifiable {
    let id: String
    let action: CatalogGateAction
    let featureTitle: String
    let shortURL: URL
    let providerName: String
    let accentColor: Color
}

@MainActor
final class CatalogLinkGateManager: ObservableObject {
    static let shared = CatalogLinkGateManager()

    @Published var activePrompt: ActiveCatalogGatePrompt? = nil
    @Published var isCheckingStatus: Bool = false
    @Published var statusHint: String? = nil

    private var continuation: CheckedContinuation<String?, Error>? = nil
    private var pendingResolution: Result<String?, Error>? = nil
    private let api: APIService
    private let credentials: () -> (token: String, hwid: String)

    init(api: APIService = .shared, credentials: (() -> (token: String, hwid: String))? = nil) {
        self.api = api
        self.credentials = credentials ?? {
            (LicenseManager.shared.authToken, LicenseManager.shared.deviceIdentifier)
        }
    }

    func requireVerifiedGate(
        action: CatalogGateAction,
        featureTitle: String,
        accentColor: Color = TotoroxTheme.mintAccent
    ) async throws -> String? {
        let account = credentials()
        let token = account.token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            throw CatalogGateError.notAuthenticated
        }
        let hwid = account.hwid

        let startResult = await api.startCatalogGate(
            action: action.rawValue,
            token: token,
            hwid: hwid
        )
        try Task.checkCancellation()
        switch startResult {
        case .failure(let err):
            if case .serverRejected(_, let serverMsg) = err, let serverMsg, !serverMsg.isEmpty {
                throw CatalogGateError.failed(serverMsg)
            }
            throw CatalogGateError.failed(err.localizedDescription)
        case .success(let resp):
            guard resp.ok else {
                throw CatalogGateError.failed(AppLanguage.current.text("gate.error.create_failed"))
            }
            if !resp.required {
                return nil
            }
            guard let gateID = resp.gateID, !gateID.isEmpty,
                  let rawURL = resp.shortURL, let shortURL = URL(string: rawURL) else {
                throw CatalogGateError.failed(AppLanguage.current.text("gate.error.create_failed"))
            }

            cancelActiveGate()

            let prompt = ActiveCatalogGatePrompt(
                id: gateID,
                action: action,
                featureTitle: featureTitle,
                shortURL: shortURL,
                providerName: (resp.provider ?? "Link4m").capitalized,
                accentColor: accentColor
            )
            self.statusHint = nil
            self.isCheckingStatus = false
            self.activePrompt = prompt

            return try await withCheckedThrowingContinuation { cont in
                self.continuation = cont
            }
        }
    }

    func openShortURLInBrowser() {
        guard let url = activePrompt?.shortURL else { return }
        statusHint = AppLanguage.current.text("gate.hint.waiting_browser")
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
    }

    func handleDeepLinkVerified(gateID: String?) {
        guard let prompt = activePrompt else { return }
        if let incoming = gateID?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !incoming.isEmpty,
           incoming != prompt.id.lowercased() {
            return
        }
        Task {
            await checkVerificationNow(silentPending: false)
        }
    }

    func checkVerificationNow(silentPending: Bool = true) async {
        guard let prompt = activePrompt, !isCheckingStatus else { return }
        let account = credentials()
        let token = account.token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        let hwid = account.hwid

        isCheckingStatus = true
        defer { isCheckingStatus = false }

        let res = await api.checkCatalogGateStatus(
            gateID: prompt.id,
            token: token,
            hwid: hwid
        )
        guard activePrompt?.id == prompt.id else { return }
        switch res {
        case .success(let st):
            switch st.status {
            case "verified":
                pendingResolution = .success(prompt.id)
                activePrompt = nil
                statusHint = nil
            case "expired", "consumed":
                pendingResolution = .failure(CatalogGateError.failed(AppLanguage.current.text("gate.error.expired")))
                activePrompt = nil
                statusHint = nil
            default:
                if !silentPending {
                    statusHint = AppLanguage.current.text("gate.hint.not_completed_yet")
                }
            }
        case .failure(let err):
            if !silentPending {
                statusHint = err.localizedDescription
            }
        }
    }

    func gateSheetDidDismiss() {
        let result = pendingResolution ?? .failure(CatalogGateError.cancelled)
        pendingResolution = nil
        let cont = continuation
        continuation = nil
        activePrompt = nil
        statusHint = nil
        cont?.resume(with: result)
    }

    func cancelActiveGate() {
        let cont = continuation
        continuation = nil
        pendingResolution = nil
        activePrompt = nil
        statusHint = nil
        isCheckingStatus = false
        cont?.resume(throwing: CatalogGateError.cancelled)
    }
}

// MARK: - Link4m Gate Modal Sheet

struct CatalogLinkGateSheetView: View {
    let prompt: ActiveCatalogGatePrompt
    @ObservedObject var manager = CatalogLinkGateManager.shared
    @Environment(\.appLanguage) private var language

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(prompt.accentColor.opacity(0.16))
                    .frame(width: 54, height: 54)
                Image(systemName: "link.badge.plus")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(prompt.accentColor)
            }

            VStack(spacing: 6) {
                Text(language.text("gate.sheet.title"))
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .multilineTextAlignment(.center)

                Text(prompt.featureTitle)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(prompt.accentColor)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(prompt.accentColor.opacity(0.13))
                    .clipShape(Capsule())
            }

            Text(language.text("gate.sheet.subtitle", prompt.providerName))
                .font(.system(size: 13.5))
                .lineSpacing(3.5)
                .foregroundStyle(TotoroxTheme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 6)

            if let hint = manager.statusHint {
                HStack(spacing: 8) {
                    if manager.isCheckingStatus {
                        ProgressView().scaleEffect(0.8)
                    } else {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(prompt.accentColor)
                    }
                    Text(hint)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .padding(11)
                .background(TotoroxTheme.searchBackground)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            VStack(spacing: 10) {
                Button {
                    manager.openShortURLInBrowser()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "safari.fill")
                            .font(.system(size: 16, weight: .bold))
                        Text(language.text("gate.sheet.open_btn", prompt.providerName))
                            .font(.system(size: 15, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(prompt.accentColor)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    Task {
                        await manager.checkVerificationNow(silentPending: false)
                    }
                } label: {
                    HStack(spacing: 7) {
                        if manager.isCheckingStatus {
                            ProgressView().scaleEffect(0.8)
                        } else {
                            Image(systemName: "checkmark.shield.fill")
                                .font(.system(size: 14, weight: .bold))
                        }
                        Text(language.text("gate.sheet.verify_btn"))
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(TotoroxTheme.searchBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(manager.isCheckingStatus)

                Button {
                    manager.cancelActiveGate()
                } label: {
                    Text(language.text("common.cancel"))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
            }

        }
        .padding(18)
        .overlay(alignment: .topTrailing) {
            Button {
                manager.cancelActiveGate()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.65))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(language.text("common.close"))
            .padding(14)
        }
        .background(TotoroxTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(prompt.accentColor.opacity(0.25), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.18), radius: 20, x: 0, y: 8)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            Task {
                await manager.checkVerificationNow(silentPending: true)
            }
        }
    }
}
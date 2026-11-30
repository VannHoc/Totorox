import SwiftUI
import UIKit

/// Bảng màu đồng bộ Light/Dark cho từng màn hình con trong Tab Danh mục:
/// phủ nền cực quang rực rỡ giống TabButton và card nổi tương phản cao.
enum CatalogScreenPalette: Equatable, Sendable {
    case crimsonRed    // Mod Skin AOV (Đỏ cam / Đỏ thẫm giống TabButton)
    case blazingGold   // Gộp File (Vàng hổ phách / Cam cháy giống TabButton)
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

    /// Dải màu cực quang đồng bộ 100% sắc lửa của FieryHeroCardButton.
    var auroraColors: [Color] {
        switch self {
        case .crimsonRed:
            return [
                Color(red: 0.48, green: 0.05, blue: 0.08), // Đỏ thẫm sâu
                Color(red: 0.88, green: 0.15, blue: 0.14), // Đỏ rực lửa
                Color(red: 0.99, green: 0.34, blue: 0.16), // Đỏ cam cháy
                Color(red: 1.00, green: 0.56, blue: 0.24)  // Ánh cam hổ phách
            ]
        case .blazingGold:
            return [
                Color(red: 0.50, green: 0.23, blue: 0.02), // Nâu hổ phách đậm
                Color(red: 0.90, green: 0.52, blue: 0.04), // Vàng cam cháy
                Color(red: 1.00, green: 0.78, blue: 0.10), // Vàng kim rực
                Color(red: 1.00, green: 0.90, blue: 0.36)  // Ánh vàng sáng
            ]
        default:
            let colors = heroGradientColors
            let first = colors.first ?? emberGlowColor
            let second = colors.dropFirst().first ?? first
            return [first, second, emberGlowColor, second]
        }
    }

    func auroraBase(isDark: Bool) -> Color {
        if isDark {
            switch self {
            case .crimsonRed:
                return Color(red: 0.09, green: 0.02, blue: 0.03)
            case .blazingGold:
                return Color(red: 0.09, green: 0.05, blue: 0.01)
            default:
                return Color(red: 0.035, green: 0.043, blue: 0.063)
            }
        }
        return auroraColors.first ?? Color.black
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
        switch self {
        case .crimsonRed, .blazingGold:
            return isDark
                ? Color(red: 0.078, green: 0.090, blue: 0.122).opacity(0.90) // #14171F @ 0.90
                : Color.white.opacity(0.93)
        default:
            return isDark
                ? Color(red: 0.078, green: 0.090, blue: 0.122).opacity(0.92)
                : Color.white.opacity(0.94)
        }
    }

    func glassCardBorder(isDark: Bool) -> Color {
        isDark
            ? accent(isDark: true).opacity(0.50)
            : Color.white.opacity(0.95)
    }

    func cardTextPrimary(isDark: Bool) -> Color {
        isDark
            ? Color(red: 0.976, green: 0.980, blue: 0.984) // #F9FAFB
            : Color(red: 0.067, green: 0.094, blue: 0.153) // #111827
    }

    func cardTextSecondary(isDark: Bool) -> Color {
        isDark
            ? Color(red: 0.710, green: 0.753, blue: 0.816) // #B5C0D0
            : Color(red: 0.294, green: 0.333, blue: 0.388) // #4B5563
    }

    func cardInnerSurface(isDark: Bool) -> Color {
        isDark
            ? Color(red: 0.118, green: 0.141, blue: 0.192) // #1E2431
            : Color(red: 0.945, green: 0.953, blue: 0.969) // #F1F3F7
    }
}

/// Nền cực quang chuyển động mượt mà phủ kín toàn bộ màn hình.
struct CatalogAmbientBackground: View {
    let palette: CatalogScreenPalette

    @ObservedObject private var themeManager = ThemeManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isDark = (themeManager.mode == .dark)
        ZStack {
            palette.auroraBase(isDark: isDark)

            if #available(iOS 18.0, *) {
                CatalogMeshAurora(palette: palette, isDark: isDark, reduceMotion: reduceMotion)
            } else {
                CatalogFallbackAurora(palette: palette, isDark: isDark, reduceMotion: reduceMotion)
            }

            // Lớp bóng kính chéo nhẹ giống bề mặt TabButton
            LinearGradient(
                colors: [
                    Color.white.opacity(isDark ? 0.03 : 0.14),
                    Color.clear,
                    palette.emberGlowColor.opacity(isDark ? 0.06 : 0.12),
                    Color.clear
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .blendMode(.screen)
            .allowsHitTesting(false)
        }
        .ignoresSafeArea(.all)
        .allowsHitTesting(false)
    }
}

@available(iOS 18.0, *)
private struct CatalogMeshAurora: View {
    let palette: CatalogScreenPalette
    let isDark: Bool
    let reduceMotion: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 1.0 : 1.0 / 60.0, paused: reduceMotion)) { timeline in
            let time = reduceMotion ? 0.0 : timeline.date.timeIntervalSinceReferenceDate
            let driftX = Float(sin(time * 0.85) * 0.22)
            let driftY = Float(cos(time * 0.72) * 0.18)
            let waveMidX = Float(0.5 + sin(time * 0.95) * 0.24)
            let waveMidY = Float(0.46 + cos(time * 0.80) * 0.20)
            let aurora = palette.auroraColors
            let opacityScale = isDark ? 0.58 : 0.96

            let colors = [
                aurora[1], aurora[2], aurora[3],
                aurora[0], aurora[3], aurora[2],
                aurora[0], aurora[1], aurora[2]
            ].map { $0.opacity(opacityScale) }

            let points: [SIMD2<Float>] = [
                .init(0.0, 0.0), .init(0.5 + driftX, 0.0), .init(1.0, 0.0),
                .init(0.0, 0.5 + driftY), .init(waveMidX, waveMidY), .init(1.0, 0.5 - driftY),
                .init(0.0, 1.0), .init(0.5 - driftX, 1.0), .init(1.0, 1.0)
            ]

            MeshGradient(
                width: 3,
                height: 3,
                points: points,
                colors: colors,
                background: palette.auroraBase(isDark: isDark),
                smoothsColors: true
            )
            .ignoresSafeArea(.all)
        }
        .allowsHitTesting(false)
    }
}

private struct CatalogFallbackAurora: View {
    let palette: CatalogScreenPalette
    let isDark: Bool
    let reduceMotion: Bool

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: reduceMotion ? 1.0 : 1.0 / 30.0, paused: reduceMotion)) { timeline in
                let time = reduceMotion ? 0.0 : timeline.date.timeIntervalSinceReferenceDate
                let w = max(geo.size.width, 1)
                let h = max(geo.size.height, 1)
                let size = max(w, h) * 0.82
                let phase = time * 0.78
                let colors = palette.auroraColors

                ZStack {
                    LinearGradient(
                        colors: isDark
                            ? [palette.auroraBase(isDark: true), colors[0].opacity(0.65), colors[1].opacity(0.45)]
                            : [colors[0], colors[1], colors[2]],
                        startPoint: .bottomLeading,
                        endPoint: .topTrailing
                    )

                    ForEach(Array(colors.enumerated()), id: \.offset) { index, color in
                        let angle = phase + Double(index) * 1.55
                        let x = w * (0.12 + CGFloat((sin(angle) + 1.0) * 0.38))
                        let y = h * (0.10 + CGFloat((cos(angle * 0.85) + 1.0) * 0.40))

                        Ellipse()
                            .fill(
                                RadialGradient(
                                    colors: [color.opacity(isDark ? 0.52 : 0.76), color.opacity(0.0)],
                                    center: .center,
                                    startRadius: 10,
                                    endRadius: size * 0.62
                                )
                            )
                            .frame(width: size * (1.28 + CGFloat(index) * 0.08), height: size * 0.68)
                            .blur(radius: 68)
                            .rotationEffect(.degrees(Double(index) * 26.0 + sin(angle) * 18.0))
                            .position(x: x, y: y)
                            .blendMode(.plusLighter)
                    }
                }
                .ignoresSafeArea(.all)
            }
        }
        .allowsHitTesting(false)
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
                    .strokeBorder(palette.glassCardBorder(isDark: isDark), lineWidth: isDark ? 1.15 : 1.0)
            )
            .shadow(
                color: isDark ? Color.black.opacity(0.42) : Color.black.opacity(0.16),
                radius: 16,
                x: 0,
                y: 8
            )
    }
}

/// Thẻ tiêu đề ngang gọn gàng (chiều cao cố định 78pt), viền sáng mảnh và quầng sáng dịu.
struct VibrantHeroHeaderCard<TrailingContent: View>: View {
    let title: String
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
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .allowsHitTesting(false)

            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(Color.white.opacity(0.22))
                        .frame(width: 44, height: 44)
                        .overlay(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.45), lineWidth: 1.1)
                        )

                    Image(systemName: iconName)
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(Color.white)
                        .shadow(color: Color.black.opacity(0.25), radius: 2, x: 0, y: 1)
                }

                Text(title)
                    .font(.system(size: 18, weight: .heavy))
                    .foregroundStyle(Color.white)
                    .shadow(color: Color.black.opacity(0.28), radius: 3, x: 0, y: 1)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)

                Spacer(minLength: 6)

                trailingContent()
            }
            .padding(.horizontal, 14)
        }
        .frame(height: 78)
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
            color: Color.black.opacity(isDark ? 0.40 : 0.22),
            radius: 12,
            x: 0,
            y: 6
        )
        .onAppear {
            guard !reduceMotion else {
                isBreathing = false
                return
            }
            isBreathing = false
            withAnimation(.easeInOut(duration: 3.2).repeatForever(autoreverses: true)) {
                isBreathing = true
            }
        }
        .onChange(of: reduceMotion) { disabled in
            if disabled {
                withAnimation(.default) {
                    isBreathing = false
                }
            } else {
                isBreathing = false
                withAnimation(.easeInOut(duration: 3.2).repeatForever(autoreverses: true)) {
                    isBreathing = true
                }
            }
        }
    }
}

struct ModStoreSectionConfig: Equatable, Sendable {
    let titleKey: String
    let subtitleKey: String
    let iconName: String
    let serverCategoryQuery: String
    let showCategoryFilterPills: Bool
    let isAOVSkinCatalog: Bool
    let palette: CatalogScreenPalette
    let targetBundleID: String

    static let aovModSkin = ModStoreSectionConfig(
        titleKey: "catalog.aov.hero.mod_skin",
        subtitleKey: "modstore.header.subtitle",
        iconName: "flame.fill",
        serverCategoryQuery: "skin,bundle",
        showCategoryFilterPills: false,
        isAOVSkinCatalog: true,
        palette: .crimsonRed,
        targetBundleID: "com.garena.game.kgvn"
    )

    static let hokSkin = ModStoreSectionConfig(
        titleKey: "catalog.sub.hok_skin",
        subtitleKey: "catalog.sub.hok_skin.desc",
        iconName: "crown.fill",
        serverCategoryQuery: "hok_skin",
        showCategoryFilterPills: false,
        isAOVSkinCatalog: false,
        palette: .royalViolet,
        targetBundleID: "com.garena.game.kgvn"
    )

    static let camXa = ModStoreSectionConfig(
        titleKey: "catalog.sub.cam_xa",
        subtitleKey: "catalog.sub.cam_xa.desc",
        iconName: "viewfinder",
        serverCategoryQuery: "cam_xa",
        showCategoryFilterPills: false,
        isAOVSkinCatalog: false,
        palette: .oceanBlue,
        targetBundleID: "com.garena.game.kgvn"
    )

    static let modMap = ModStoreSectionConfig(
        titleKey: "catalog.sub.mod_map",
        subtitleKey: "catalog.sub.mod_map.desc",
        iconName: "map.fill",
        serverCategoryQuery: "mod_map",
        showCategoryFilterPills: false,
        isAOVSkinCatalog: false,
        palette: .emeraldMint,
        targetBundleID: "com.garena.game.kgvn"
    )

    static let fixLag = ModStoreSectionConfig(
        titleKey: "catalog.sub.fix_lag",
        subtitleKey: "catalog.sub.fix_lag.desc",
        iconName: "bolt.shield.fill",
        serverCategoryQuery: "fix_lag",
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
            subtitleKey: feature == .brModSkin ? "catalog.sub.br_mod_skin.desc" : "catalog.sub.fix_lag.desc",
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
        VStack(spacing: 18) {
            Capsule()
                .fill(TotoroxTheme.textSecondary.opacity(0.28))
                .frame(width: 40, height: 5)
                .padding(.top, 10)

            ZStack {
                Circle()
                    .fill(prompt.accentColor.opacity(0.16))
                    .frame(width: 62, height: 62)
                Image(systemName: "link.badge.plus")
                    .font(.system(size: 27, weight: .bold))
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

            Spacer(minLength: 8)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
        .background(TotoroxTheme.cardBackground.ignoresSafeArea())
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            Task {
                await manager.checkVerificationNow(silentPending: true)
            }
        }
    }
}
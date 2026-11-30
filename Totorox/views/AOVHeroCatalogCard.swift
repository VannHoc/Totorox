import SwiftUI

struct AOVHeroCatalogCard: View {
    let hero: AOVHeroCatalogItem
    let palette: CatalogScreenPalette
    let isDark: Bool
    let language: AppLanguage

    private var hasMods: Bool { hero.modCount > 0 }
    private var accent: Color { palette.accent(isDark: isDark) }
    private var primaryText: Color { palette.cardTextPrimary(isDark: isDark) }
    private var secondaryText: Color { palette.cardTextSecondary(isDark: isDark) }

    private var initials: String {
        let words = hero.name
            .split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "_" })
            .map(String.init)
        let letters = words.prefix(2).compactMap { $0.first.map(String.init) }
        if letters.count == 2 { return letters.joined().uppercased() }
        return String(hero.name.prefix(2)).uppercased()
    }

    private var accessibilityStatus: String {
        if hasMods {
            return language == .vietnamese ? "\(hero.modCount) skin" : "\(hero.modCount) mods"
        }
        return language.text("modstore.hero.no_mods")
    }

    private var fallbackGradientColors: [Color] {
        if hasMods {
            return [
                Color(red: 0.45, green: 0.05, blue: 0.08),
                Color(red: 0.85, green: 0.16, blue: 0.14)
            ]
        }
        let palettes: [[Color]] = [
            [Color(red: 0.36, green: 0.45, blue: 0.62), Color(red: 0.24, green: 0.31, blue: 0.46)],
            [Color(red: 0.48, green: 0.38, blue: 0.60), Color(red: 0.33, green: 0.25, blue: 0.45)],
            [Color(red: 0.32, green: 0.52, blue: 0.55), Color(red: 0.21, green: 0.37, blue: 0.40)],
            [Color(red: 0.58, green: 0.42, blue: 0.36), Color(red: 0.42, green: 0.28, blue: 0.24)],
            [Color(red: 0.38, green: 0.50, blue: 0.42), Color(red: 0.25, green: 0.36, blue: 0.29)]
        ]
        let idx = abs(hero.heroID) % palettes.count
        return palettes[idx].map { $0.opacity(isDark ? 0.55 : 0.72) }
    }

    var body: some View {
        HStack(spacing: 11) {
            avatar

            VStack(alignment: .leading, spacing: 4) {
                Text(hero.name)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(hasMods ? primaryText : secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)

                if hasMods {
                    Text(language == .vietnamese ? "\(hero.modCount) skin" : "\(hero.modCount) mod")
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(palette.primaryButtonGradient, in: Capsule())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(palette.glassCardFill(isDark: isDark))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    hasMods ? accent.opacity(0.70) : palette.glassCardBorder(isDark: isDark),
                    lineWidth: hasMods ? 1.3 : 0.8
                )
        )
        .opacity(hasMods ? 1.0 : 0.74)
        .shadow(
            color: hasMods ? accent.opacity(isDark ? 0.22 : 0.14) : Color.black.opacity(isDark ? 0.20 : 0.06),
            radius: hasMods ? 8 : 5,
            y: 3
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(hero.name), \(accessibilityStatus)")
    }

    @ViewBuilder
    private var avatar: some View {
        if let raw = hero.iconURL, let url = URL(string: raw) {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    monogram
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(
                        hasMods ? accent.opacity(0.55) : Color.white.opacity(isDark ? 0.22 : 0.72),
                        lineWidth: hasMods ? 1.1 : 0.8
                    )
            )
        } else {
            monogram
        }
    }

    private var monogram: some View {
        Text(initials)
            .font(.system(size: 16, weight: .heavy, design: .rounded))
            .foregroundStyle(.white.opacity(hasMods ? 0.95 : 0.88))
            .frame(width: 48, height: 48)
            .background(
                LinearGradient(
                    colors: fallbackGradientColors,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.white.opacity(isDark ? 0.22 : 0.65), lineWidth: 0.8)
            )
    }
}
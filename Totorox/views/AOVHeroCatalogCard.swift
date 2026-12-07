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

    private var neutralCardBorder: Color {
        TotoroxTheme.textPrimary.opacity(isDark ? 0.16 : 0.12)
    }

    private var neutralAvatarBorder: Color {
        TotoroxTheme.textPrimary.opacity(isDark ? 0.18 : 0.12)
    }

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

    private var flatFallbackColor: Color {
        if hasMods {
            return accent
        }
        let neutralTones: [Color] = isDark
            ? [
                Color(red: 0.25, green: 0.29, blue: 0.36),
                Color(red: 0.29, green: 0.27, blue: 0.35),
                Color(red: 0.24, green: 0.31, blue: 0.33),
                Color(red: 0.31, green: 0.28, blue: 0.27),
                Color(red: 0.26, green: 0.31, blue: 0.29)
            ]
            : [
                Color(red: 0.43, green: 0.48, blue: 0.56),
                Color(red: 0.49, green: 0.45, blue: 0.56),
                Color(red: 0.40, green: 0.50, blue: 0.52),
                Color(red: 0.54, green: 0.47, blue: 0.44),
                Color(red: 0.43, green: 0.51, blue: 0.46)
            ]
        return neutralTones[abs(hero.heroID) % neutralTones.count]
    }

    var body: some View {
        let cardShape = RoundedRectangle(cornerRadius: 16, style: .continuous)

        HStack(spacing: 11) {
            avatar

            VStack(alignment: .leading, spacing: 3) {
                Text(hero.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(hasMods ? primaryText : secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                if hasMods {
                    Text(language == .vietnamese ? "\(hero.modCount) skin" : "\(hero.modCount) mod")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(accent, in: Capsule())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
        .background(
            cardShape.fill(palette.glassCardFill(isDark: isDark))
        )
        .overlay(
            cardShape.strokeBorder(
                hasMods ? accent : neutralCardBorder,
                lineWidth: hasMods ? 1.5 : 1.0
            )
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(hero.name), \(accessibilityStatus)")
    }

    @ViewBuilder
    private var avatar: some View {
        let avatarShape = RoundedRectangle(cornerRadius: 10, style: .continuous)

        if let raw = hero.iconURL, let url = URL(string: raw) {
            CachedRemoteImage(url: url) {
                monogram
            }
            .frame(width: 42, height: 42)
            .clipShape(avatarShape)
            .overlay(
                avatarShape.strokeBorder(neutralAvatarBorder, lineWidth: 1)
            )
        } else {
            monogram
        }
    }

    private var monogram: some View {
        let avatarShape = RoundedRectangle(cornerRadius: 10, style: .continuous)

        return Text(initials)
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: 42, height: 42)
            .background(flatFallbackColor, in: avatarShape)
            .overlay(
                avatarShape.strokeBorder(neutralAvatarBorder, lineWidth: 1)
            )
    }
}

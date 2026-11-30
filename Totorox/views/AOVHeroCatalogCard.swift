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

    var body: some View {
        HStack(spacing: 10) {
            avatar

            VStack(alignment: .leading, spacing: 4) {
                Text(hero.name)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                if hasMods {
                    Text(language == .vietnamese ? "\(hero.modCount) skin" : "\(hero.modCount) mod")
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(palette.primaryButtonGradient, in: Capsule())
                } else {
                    Text(language.text("modstore.hero.no_mods"))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(secondaryText.opacity(0.85))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(hasMods ? accent : secondaryText.opacity(0.5))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(palette.glassCardFill(isDark: isDark))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    hasMods ? accent.opacity(0.65) : palette.glassCardBorder(isDark: isDark),
                    lineWidth: hasMods ? 1.2 : 0.85
                )
        )
        .opacity(hasMods ? 1.0 : 0.82)
        .shadow(color: Color.black.opacity(isDark ? 0.24 : 0.09), radius: 8, y: 4)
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
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.white.opacity(isDark ? 0.28 : 0.72), lineWidth: 0.8)
            )
        } else {
            monogram
        }
    }

    private var monogram: some View {
        Text(initials)
            .font(.system(size: 15, weight: .heavy, design: .rounded))
            .foregroundStyle(hasMods ? .white : secondaryText)
            .frame(width: 44, height: 44)
            .background(
                LinearGradient(
                    colors: hasMods
                        ? [Color(red: 0.42, green: 0.04, blue: 0.07), Color(red: 0.82, green: 0.14, blue: 0.13)]
                        : [Color.gray.opacity(isDark ? 0.25 : 0.16), Color.gray.opacity(isDark ? 0.14 : 0.08)],
                    startPoint: .bottomLeading,
                    endPoint: .topTrailing
                )
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.white.opacity(isDark ? 0.22 : 0.65), lineWidth: 0.8)
            )
    }
}
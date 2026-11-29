import SwiftUI

struct AOVHeroCatalogCard: View {
    let hero: AOVHeroCatalogItem
    let palette: CatalogScreenPalette
    let isDark: Bool
    let language: AppLanguage

    private var accent: Color { palette.accent(isDark: isDark) }
    private var initials: String {
        let words = hero.name
            .split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "_" })
            .map(String.init)
        let letters = words.prefix(2).compactMap { $0.first.map(String.init) }
        if letters.count == 2 { return letters.joined().uppercased() }
        return String(hero.name.prefix(2)).uppercased()
    }

    private var accessibilityStatus: String {
        if hero.modCount > 0 {
            return language == .vietnamese ? "\(hero.modCount) skin" : "\(hero.modCount) mods"
        }
        return language.text("modstore.hero.no_mods")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                avatar
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(accent.opacity(0.72))
                    .padding(.top, 3)
            }

            Text(hero.name)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(palette.cardTextPrimary(isDark: isDark))
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            HStack(spacing: 6) {
                if hero.modCount > 0 {
                    Text("\(hero.modCount) skin")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(
                            LinearGradient(
                                colors: [Color(red: 0.80, green: 0.10, blue: 0.08), Color(red: 1.00, green: 0.36, blue: 0.14)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .clipShape(Capsule())
                } else {
                    Text(language.text("modstore.hero.no_mods"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.cardTextSecondary(isDark: isDark))
                }
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 148, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(palette.glassCardFill(isDark: isDark))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    hero.modCount > 0 ? accent.opacity(0.72) : palette.glassCardBorder(isDark: isDark),
                    lineWidth: hero.modCount > 0 ? 1.25 : 0.85
                )
        )
        .opacity(hero.modCount > 0 ? 1.0 : 0.75)
        .shadow(color: Color.black.opacity(isDark ? 0.26 : 0.10), radius: 10, y: 5)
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
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.white.opacity(0.38), lineWidth: 0.8)
            )
        } else {
            monogram
        }
    }

    private var monogram: some View {
        Text(initials)
            .font(.system(size: 19, weight: .heavy, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: 52, height: 52)
            .background(
                LinearGradient(
                    colors: [Color(red: 0.28, green: 0.02, blue: 0.04), Color(red: 0.68, green: 0.10, blue: 0.09)],
                    startPoint: .bottomLeading,
                    endPoint: .topTrailing
                )
            )
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.white.opacity(0.34), lineWidth: 0.8)
            )
    }
}

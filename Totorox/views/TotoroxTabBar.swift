import SwiftUI

enum TotoroxTab: Int, CaseIterable, Identifiable {
    case overwrite = 0
    case folders = 1
    case patch = 2
    case merge = 3
    case mods = 4
    case catalog = 5

    static let visibleTabs: [TotoroxTab] = [.overwrite, .folders, .patch, .catalog]

    var id: Int { rawValue }

    func title(for language: AppLanguage) -> String {
        switch self {
        case .overwrite: return language.text("tab.overwrite")
        case .folders: return language.text("tab.folders")
        case .patch: return language.text("tab.patch")
        case .merge: return language.text("tab.merge")
        case .mods: return language.text("tab.mods")
        case .catalog: return language.text("tab.catalog")
        }
    }

    var title: String {
        title(for: .vietnamese)
    }

    var iconName: String {
        switch self {
        case .overwrite: return "bolt.fill"
        case .folders: return "folder.fill"
        case .patch: return "arrow.triangle.2.circlepath"
        case .merge: return "square.stack.3d.up.fill"
        case .mods: return "shippingbox.fill"
        case .catalog: return "square.grid.2x2.fill"
        }
    }
}

struct TotoroxTabBar: View {
    @Binding var selectedTab: TotoroxTab
    @Environment(\.appLanguage) private var language
    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var navCoordinator = AppNavigationCoordinator.shared

    var body: some View {
        HStack(spacing: 0) {
            ForEach(TotoroxTab.visibleTabs) { tab in
                let isSelected = (selectedTab == tab) || (tab == .catalog && selectedTab == .merge)

                Button {
                    if tab == .folders {
                        AppNavigationCoordinator.shared.folderExplorerTargetURL = URL(fileURLWithPath: ContainerStore.appDataRoot)
                    } else if tab == .catalog && (selectedTab == .catalog || selectedTab == .merge) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            AppNavigationCoordinator.shared.catalogRoute = .root
                        }
                    }
                    withAnimation(.easeInOut(duration: 0.2)) {
                        selectedTab = tab
                    }
                } label: {
                    VStack(spacing: 4) {
                        ZStack {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(selectedColor(for: tab))
                                    .frame(width: 28, height: 3)
                            } else {
                                Color.clear
                                    .frame(width: 28, height: 3)
                            }
                        }
                        .frame(height: 3)
                        .padding(.bottom, 4)

                        Image(systemName: tab.iconName)
                            .font(.system(size: 19, weight: isSelected ? .bold : .medium))
                            .foregroundColor(isSelected ? selectedColor(for: tab) : inactiveColor)

                        Text(tab.title(for: language))
                            .font(.system(size: 10.5, weight: isSelected ? .bold : .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .foregroundColor(isSelected ? selectedColor(for: tab) : inactiveColor)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 2)
                    .padding(.bottom, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(height: 58)
        .background {
            Rectangle()
                .fill(.ultraThinMaterial)
                .ignoresSafeArea(edges: .bottom)
        }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.white.opacity(themeManagerIsDark ? 0.14 : 0.42))
                .frame(height: 0.7)
        }
        .shadow(color: Color.black.opacity(0.16), radius: 12, x: 0, y: -4)
    }

    private var themeManagerIsDark: Bool {
        themeManager.mode == .dark
    }

    private var inactiveColor: Color {
        if activeAuroraPalette != nil {
            return themeManagerIsDark
                ? Color.white.opacity(0.65)
                : Color(red: 0.12, green: 0.14, blue: 0.19).opacity(0.72)
        }
        return TotoroxTheme.textSecondary
    }

    private func selectedColor(for tab: TotoroxTab) -> Color {
        guard tab == .catalog else { return TotoroxTheme.textPrimary }
        guard let palette = activeAuroraPalette else {
            return TotoroxTheme.mintAccent
        }

        switch (palette, themeManagerIsDark) {
        case (.crimsonRed, true):
            return .white
        case (.crimsonRed, false):
            return Color(red: 0.56, green: 0.08, blue: 0.10)
        case (.blazingGold, true):
            return Color(red: 0.99, green: 0.80, blue: 0.12)
        case (.blazingGold, false):
            return Color(red: 0.50, green: 0.22, blue: 0.03)
        default:
            return palette.accent(isDark: themeManagerIsDark)
        }
    }

    private var activeAuroraPalette: CatalogScreenPalette? {
        if selectedTab == .merge { return .blazingGold }
        guard selectedTab == .catalog else { return nil }
        switch navCoordinator.catalogRoute {
        case .aovModSkin:
            return .crimsonRed
        case .aovMerge:
            return .blazingGold
        default:
            return nil
        }
    }
}
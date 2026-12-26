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
    @Namespace private var tabIndicatorNamespace

    var body: some View {
        HStack(spacing: 0) {
            ForEach(TotoroxTab.visibleTabs) { tab in
                let isSelected = (selectedTab == tab) || (tab == .catalog && selectedTab == .merge)

                Button {
                    TotoroxHaptics.lightTap()
                    if tab == .folders && selectedTab == .folders {
                        AppNavigationCoordinator.shared.folderExplorerTargetURL = URL(fileURLWithPath: ContainerStore.appDataRoot)
                    } else if tab == .catalog && (selectedTab == .catalog || selectedTab == .merge) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            AppNavigationCoordinator.shared.catalogRoute = .root
                        }
                    }
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                        selectedTab = tab
                    }
                } label: {
                    VStack(spacing: 3) {
                        ZStack {
                            if isSelected {
                                Capsule()
                                    .fill(selectedColor(for: tab).opacity(themeManagerIsDark ? 0.18 : 0.12))
                                    .frame(width: 48, height: 28)
                                    .matchedGeometryEffect(id: "totoroxTabPill", in: tabIndicatorNamespace)
                            }

                            Image(systemName: tab.iconName)
                                .font(.system(size: 16.5, weight: isSelected ? .bold : .medium))
                                .foregroundColor(isSelected ? selectedColor(for: tab) : TotoroxTheme.textSecondary)
                                .scaleEffect(isSelected ? 1.05 : 1.0)
                                .animation(.spring(response: 0.26, dampingFraction: 0.72), value: isSelected)
                        }
                        .frame(height: 28)

                        Text(tab.title(for: language))
                            .font(.system(size: 10.5, weight: isSelected ? .bold : .medium, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .foregroundColor(isSelected ? selectedColor(for: tab) : TotoroxTheme.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 2)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(TotoroxPressScaleStyle(scale: 0.94))
            }
        }
        .frame(height: 58)
        .background {
            ZStack {
                Rectangle()
                    .fill(.ultraThinMaterial)

                if let palette = activeAuroraPalette {
                    palette.accent(isDark: themeManagerIsDark)
                        .opacity(themeManagerIsDark ? 0.08 : 0.05)
                }
            }
            .ignoresSafeArea(edges: .bottom)
        }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(
                    activeAuroraPalette?.accent(isDark: themeManagerIsDark).opacity(0.28)
                        ?? TotoroxTheme.dividerColor
                )
                .frame(height: 0.7)
        }
    }

    private var themeManagerIsDark: Bool {
        themeManager.mode == .dark
    }

    private func selectedColor(for tab: TotoroxTab) -> Color {
        if tab == .catalog, let palette = activeAuroraPalette {
            return palette.accent(isDark: themeManagerIsDark)
        }
        return TotoroxTheme.mintAccent
    }

    private var activeAuroraPalette: CatalogScreenPalette? {
        if selectedTab == .merge { return .blazingGold }
        guard selectedTab == .catalog else { return nil }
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
}
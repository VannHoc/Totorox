import SwiftUI
import UIKit
import PhotosUI

private enum CommunitySubTab: Int, CaseIterable, Identifiable {
    case forum = 0
    case leaderboard = 1
    case frames = 2

    var id: Int { rawValue }

    var iconName: String {
        switch self {
        case .forum: return "text.bubble.fill"
        case .leaderboard: return "trophy.fill"
        case .frames: return "crown.fill"
        }
    }

    func title(for language: AppLanguage) -> String {
        switch self {
        case .forum: return language.text("community.tab.forum")
        case .leaderboard: return language.text("community.tab.leaderboard")
        case .frames: return language.text("community.tab.frames")
        }
    }
}

private enum FrameFilterOption: Int, CaseIterable, Identifiable {
    case all = 0
    case unlocked = 1
    case locked = 2

    var id: Int { rawValue }

    func title(isVietnamese: Bool) -> String {
        switch self {
        case .all: return isVietnamese ? "Tất cả" : "All"
        case .unlocked: return isVietnamese ? "Đã khai mở" : "Unlocked"
        case .locked: return isVietnamese ? "Chưa mở" : "Locked"
        }
    }
}

@MainActor
private final class CommunityViewModel: ObservableObject {
    @Published var leaderboardEntries: [LeaderboardEntry] = []
    @Published private(set) var topThreeEntries: [LeaderboardEntry] = []
    @Published private(set) var restEntries: [LeaderboardEntry] = []
    @Published var leaderboardMe: LeaderboardMeInfo? = nil
    @Published var isLoadingLeaderboard: Bool = false
    @Published var onlineCount: Int = 0
    @Published var isUpdatingPrivacy: Bool = false

    @Published var framesStatus: TitleFramesResponse? = nil
    @Published var isLoadingFrames: Bool = false
    @Published var isEquippingFrameId: Int? = nil

    private var token: String { LicenseManager.shared.authToken }
    private var hwid: String { LicenseManager.shared.deviceIdentifier }

    func loadLeaderboard() async {
        guard !token.isEmpty else { return }
        isLoadingLeaderboard = true
        let res = await APIService.shared.fetchTopupLeaderboard(token: token, hwid: hwid)
        isLoadingLeaderboard = false
        if case .success(let resp) = res {
            leaderboardEntries = resp.entries
            topThreeEntries = resp.entries
                .filter { $0.rank <= 3 }
                .sorted { $0.rank < $1.rank }
            restEntries = resp.entries.filter { $0.rank > 3 }
            leaderboardMe = resp.me
            onlineCount = resp.online ?? 0
        }
    }

    func toggleAnonymous(_ anonymous: Bool) async {
        guard !token.isEmpty else { return }
        isUpdatingPrivacy = true
        let res = await APIService.shared.setLeaderboardPrivacy(
            anonymous: anonymous,
            token: token,
            hwid: hwid
        )
        isUpdatingPrivacy = false
        if case .success = res {
            await loadLeaderboard()
        }
    }

    func loadFrames() async {
        guard !token.isEmpty else { return }
        isLoadingFrames = true
        let res = await APIService.shared.fetchTitleFrames(token: token, hwid: hwid)
        isLoadingFrames = false
        if case .success(let resp) = res {
            framesStatus = resp
        }
    }

    func equipFrame(_ frameId: Int?) async {
        guard !token.isEmpty else { return }
        isEquippingFrameId = frameId ?? -1
        let res = await APIService.shared.equipTitleFrame(
            frameId: frameId,
            token: token,
            hwid: hwid
        )
        isEquippingFrameId = nil
        if case .success = res {
            TotoroxHaptics.success()
            await loadFrames()
            await loadLeaderboard()
        }
    }

}

private enum CommunityFormatters {
    static let chatTime: DateFormatter = {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "hh:mm a"
        return fmt
    }()

    static let vndNumber: NumberFormatter = {
        let fmt = NumberFormatter()
        fmt.numberStyle = .decimal
        fmt.groupingSeparator = "."
        return fmt
    }()

    private static let dayFormatters: [AppLanguage: DateFormatter] = {
        var map: [AppLanguage: DateFormatter] = [:]
        for lang in AppLanguage.allCases {
            let fmt = DateFormatter()
            fmt.locale = lang.locale
            fmt.dateStyle = .medium
            fmt.timeStyle = .none
            fmt.doesRelativeDateFormatting = true
            map[lang] = fmt
        }
        return map
    }()

    static func chatDay(from timestamp: Int, language: AppLanguage) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(timestamp))
        return (dayFormatters[language] ?? dayFormatters[.english]!).string(from: date)
    }
}

private struct LeaderboardMedalBadge: View {
    @Environment(\.colorScheme) private var colorScheme
    let rank: Int

    private var iconName: String? {
        switch rank {
        case 1: return "crown.fill"
        case 2: return "star.fill"
        case 3: return "flame.fill"
        default: return nil
        }
    }

    private var pillBackground: Color {
        switch rank {
        case 1: return XianxiaPalette.imperialGoldSoft
        case 2: return XianxiaPalette.silverJadeSoft
        case 3: return XianxiaPalette.bronzeFlameSoft
        default: return TotoroxTheme.badgeBackground
        }
    }

    private var pillForeground: Color {
        switch rank {
        case 1: return XianxiaPalette.imperialGold
        case 2: return XianxiaPalette.silverJade
        case 3: return XianxiaPalette.bronzeFlame
        default: return TotoroxTheme.badgeText
        }
    }

    var body: some View {
        HStack(spacing: 3.5) {
            if let iconName {
                Image(systemName: iconName)
                    .font(.system(size: 9.5, weight: .bold))
            }
            Text("#\(rank)")
                .font(.system(size: 11.5, weight: .heavy, design: .rounded))
        }
        .foregroundStyle(colorScheme == .dark ? pillForeground : TotoroxTheme.textPrimary)
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(pillBackground)
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .strokeBorder(pillForeground.opacity(rank <= 3 ? 0.38 : 0.15), lineWidth: 0.8)
        )
    }
}

struct CommunityView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject private var license = LicenseManager.shared
    @ObservedObject private var avatarStore = CustomAvatarStore.shared
    @StateObject private var vm = CommunityViewModel()

    @Namespace private var tabNamespace

    @State private var selectedTab: CommunitySubTab = .forum
    @State private var mountedTabs: Set<CommunitySubTab> = [.forum]
    @State private var forumComposeRequested: Bool = false
    @State private var frameFilter: FrameFilterOption = .all
    @State private var showAvatarSheet: Bool = false
    @State private var previewingFrame: TitleFrameInfo? = nil
    @State private var previewGlowActive: Bool = false
    @State private var selectedAvatarPhoto: PhotosPickerItem? = nil

    @ScaledMetric(relativeTo: .headline) private var headerTitleSize: CGFloat = 19.5
    @ScaledMetric(relativeTo: .subheadline) private var rowTitleSize: CGFloat = 14

    private var isDark: Bool { colorScheme == .dark }

    private var isVietnamese: Bool {
        language.locale.identifier.lowercased().hasPrefix("vi")
    }

    private var motionAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.82)
    }

    var body: some View {
        ZStack(alignment: .top) {
            TotoroxTheme.pageBackground.ignoresSafeArea()

            // Dải sáng cực quang xanh ngọc dịu phía đầu màn hình — nối liền vibe với nút Aurora Chat
            ambientAuroraBackdrop

            VStack(spacing: 0) {
                communityHeader
                subTabBar

                ZStack {
                    if mountedTabs.contains(.forum) {
                        ForumBoardView(composeRequested: $forumComposeRequested)
                            .opacity(selectedTab == .forum ? 1 : 0)
                            .allowsHitTesting(selectedTab == .forum)
                            .accessibilityHidden(selectedTab != .forum)
                            .effectsVisible(selectedTab == .forum)
                    }
                    if mountedTabs.contains(.leaderboard) {
                        leaderboardBody
                            .opacity(selectedTab == .leaderboard ? 1 : 0)
                            .allowsHitTesting(selectedTab == .leaderboard)
                            .accessibilityHidden(selectedTab != .leaderboard)
                            .effectsVisible(selectedTab == .leaderboard)
                    }
                    if mountedTabs.contains(.frames) {
                        framesBody
                            .opacity(selectedTab == .frames ? 1 : 0)
                            .allowsHitTesting(selectedTab == .frames)
                            .accessibilityHidden(selectedTab != .frames)
                            .effectsVisible(selectedTab == .frames)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .effectsVisible(!showAvatarSheet && previewingFrame == nil)
            }
        }
        .onChange(of: selectedTab) { newTab in
            if !mountedTabs.contains(newTab) {
                mountedTabs.insert(newTab)
            }
        }
        .tint(TotoroxTheme.mintAccent)
        .sheet(isPresented: $showAvatarSheet) {
            customAvatarSheet
                .presentationDetents([.medium, .large])
                .totoroxSheetChrome()
        }
        .sheet(item: $previewingFrame) { frame in
            framePreviewSheet(for: frame)
                .presentationDetents([.large])
                .totoroxSheetChrome()
        }
        .onChange(of: selectedAvatarPhoto) { newItem in
            guard let newItem else { return }
            let uid = license.currentUser?.id
            let token = license.authToken
            let hwid = license.deviceIdentifier
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    let ok = await avatarStore.uploadAvatar(data: data, userId: uid, token: token, hwid: hwid)
                    if ok {
                        TotoroxHaptics.success()
                        await vm.loadLeaderboard()
                    }
                }
                await MainActor.run {
                    selectedAvatarPhoto = nil
                }
            }
        }
        .onAppear {
            RegaliaPrewarmer.warmUpIfNeeded()
            Task {
                await vm.loadLeaderboard()
                await vm.loadFrames()
            }
        }
    }

    // MARK: - Ambient Aurora Backdrop

    private var ambientAuroraBackdrop: some View {
        VStack(spacing: 0) {
            ZStack {
                LinearGradient(
                    colors: [
                        XianxiaPalette.emeraldMid.opacity(isDark ? 0.24 : 0.13),
                        TotoroxTheme.mintAccent.opacity(isDark ? 0.12 : 0.06),
                        .clear
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                RadialGradient(
                    colors: [
                        XianxiaPalette.auroraGlow.opacity(isDark ? 0.18 : 0.12),
                        .clear
                    ],
                    center: .topTrailing,
                    startRadius: 10,
                    endRadius: 240
                )
            }
            .frame(height: 170)
            .drawingGroup()
            .ignoresSafeArea(edges: .top)

            Spacer()
        }
        .allowsHitTesting(false)
    }

    // MARK: - Header & Segmented Jade Sub-tabs

    private var communityHeader: some View {
        HStack(spacing: 12) {
            Button {
                TotoroxHaptics.lightTap()
                dismiss()
            } label: {
                headerCircleIcon("arrow.left", isHighlighted: false)
            }
            .buttonStyle(TotoroxPressScaleStyle())
            .accessibilityLabel(language.text("common.back"))

            Spacer(minLength: 8)

            VStack(spacing: 2) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(XianxiaPalette.auroraGlow)
                        .frame(width: 7, height: 7)
                        .shadow(color: XianxiaPalette.auroraGlow.opacity(0.8), radius: 4)

                    Text(language.text("community.title"))
                        .font(.system(size: headerTitleSize, weight: .bold, design: .rounded))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }

                Text(language.text("community.online_fmt", vm.onlineCount))
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(TotoroxTheme.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            Spacer(minLength: 8)

            Button {
                TotoroxHaptics.lightTap()
                if selectedTab == .forum {
                    forumComposeRequested = true
                } else if selectedTab == .leaderboard {
                    Task { await vm.loadLeaderboard() }
                } else {
                    Task { await vm.loadFrames() }
                }
            } label: {
                headerCircleIcon(
                    selectedTab == .forum ? "square.and.pencil" : "arrow.clockwise",
                    isHighlighted: false
                )
            }
            .buttonStyle(TotoroxPressScaleStyle())
            .accessibilityLabel(language.text(selectedTab == .forum ? "forum.new_post" : "folders.refresh"))
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 10)
    }

    private func headerCircleIcon(_ systemName: String, isHighlighted: Bool) -> some View {
        ZStack {
            Circle()
                .fill(
                    isHighlighted
                        ? TotoroxTheme.mintAccent.opacity(0.18)
                        : TotoroxTheme.cardBackground.opacity(isDark ? 0.85 : 0.92)
                )
                .frame(width: 36, height: 36)
                .overlay(
                    Circle()
                        .strokeBorder(
                            isHighlighted
                                ? TotoroxTheme.mintAccent.opacity(0.55)
                                : TotoroxTheme.cardBorderColor,
                            lineWidth: 0.9
                        )
                )
            Image(systemName: systemName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(isHighlighted ? TotoroxTheme.mintAccent : TotoroxTheme.textPrimary)
        }
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
    }

    private var subTabBar: some View {
        HStack(spacing: 4) {
            ForEach(CommunitySubTab.allCases) { tab in
                let isSelected = (selectedTab == tab)
                Button {
                    TotoroxHaptics.lightTap()
                    if selectedTab == .forum && tab != .forum {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                    if !mountedTabs.contains(tab) {
                        mountedTabs.insert(tab)
                    }
                    selectedTab = tab
                    if tab == .leaderboard {
                        if vm.leaderboardEntries.isEmpty {
                            Task { await vm.loadLeaderboard() }
                        }
                    } else if tab == .frames {
                        if vm.framesStatus == nil {
                            Task { await vm.loadFrames() }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tab.iconName)
                            .font(.system(size: 11.5, weight: .bold))
                        Text(tab.title(for: language))
                            .font(.system(size: 12.5, weight: isSelected ? .bold : .medium, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .foregroundStyle(isSelected ? TotoroxTheme.onMint : TotoroxTheme.textSecondary)
                    .padding(.horizontal, 4)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Capsule())
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(TotoroxTheme.mintAccent)
                                .matchedGeometryEffect(id: "community_tab_pill", in: tabNamespace)
                        }
                    }
                }
                .buttonStyle(TotoroxPressScaleStyle())
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(4)
        .background(TotoroxTheme.cardBackground.opacity(isDark ? 0.88 : 0.94))
        .clipShape(Capsule())
        .animation(motionAnimation, value: selectedTab)
        .shadow(color: TotoroxTheme.shadowColor, radius: 4, y: 2)
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    @ViewBuilder
    private func centeredStatusState(icon: String?, message: String?, isLoading: Bool) -> some View {
        VStack(spacing: 10) {
            if isLoading {
                ProgressView()
                    .tint(TotoroxTheme.mintAccent)
            } else if let icon {
                AppRowIcon(
                    systemName: icon,
                    tint: TotoroxTheme.mintAccent,
                    symbolSize: 22,
                    frameSize: 48
                )
            }

            if let message, !message.isEmpty {
                Text(message)
                    .font(.system(size: 14))
                    .foregroundStyle(TotoroxTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
    }

    // MARK: - Tab 2: BXH Nạp Tiền (Tiên Bảng)

    private var leaderboardBody: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 14) {
                if let me = vm.leaderboardMe {
                    myLeaderboardCard(me)
                }

                if vm.isLoadingLeaderboard && vm.leaderboardEntries.isEmpty {
                    centeredStatusState(icon: nil, message: nil, isLoading: true)
                        .padding(.top, 36)
                } else if vm.leaderboardEntries.isEmpty {
                    centeredStatusState(
                        icon: "trophy.fill",
                        message: language.text("community.leaderboard.empty"),
                        isLoading: false
                    )
                    .padding(.top, 44)
                } else {
                    if !vm.topThreeEntries.isEmpty {
                        topThreePodiumSection(vm.topThreeEntries)
                    }

                    if !vm.restEntries.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 6) {
                                Image(systemName: "list.number")
                                    .font(.system(size: 11.5, weight: .bold))
                                    .foregroundStyle(TotoroxTheme.mintAccent)
                                Text(isVietnamese ? "Xếp hạng tiếp theo" : "Other Rankings")
                                    .font(.system(size: 12, weight: .bold, design: .rounded))
                                    .foregroundStyle(TotoroxTheme.textSecondary)
                                Spacer()
                            }
                            .padding(.horizontal, 14)
                            .padding(.top, 11)
                            .padding(.bottom, 7)

                            Divider().opacity(0.55).padding(.horizontal, 14)

                            LazyVStack(spacing: 0) {
                                ForEach(Array(vm.restEntries.enumerated()), id: \.element.id) { index, entry in
                                    if index > 0 {
                                        Divider().opacity(0.55).padding(.horizontal, 14)
                                    }
                                    leaderboardFlatRow(for: entry)
                                }
                            }
                        }
                        .totoroxCard(cornerRadius: 18, padding: 0)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func myLeaderboardCard(_ me: LeaderboardMeInfo) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                TitleAvatarFrameView(
                    username: me.username,
                    frame: me.frame,
                    size: 46,
                    customImage: me.isAnonymous ? nil : avatarStore.avatarImage(for: me.userId),
                    avatarUrl: me.isAnonymous ? nil : me.avatarUrl,
                    isAnonymous: me.isAnonymous,
                    animate: true
                )
                .frame(width: 52, height: 52)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(me.isAnonymous ? (isVietnamese ? "Ẩn danh" : "Anonymous") : me.username)
                            .font(.system(size: 16.5, weight: .bold, design: .rounded))
                            .foregroundStyle(TotoroxTheme.textPrimary)
                            .lineLimit(1)
                            .allowsTightening(true)
                            .minimumScaleFactor(0.75)

                        if let rank = me.rank {
                            LeaderboardMedalBadge(rank: rank)
                        }
                    }

                    if let frame = me.frame {
                        TitleBadgePillView(
                            frame: frame,
                            compact: true,
                            animate: true,
                            sizeScale: 0.76,
                            maxWidth: 172
                        )
                    }

                    Text(
                        me.rank.map { language.text("community.leaderboard.my_rank_fmt", $0, formatVND(me.totalTopupVnd)) }
                            ?? language.text("community.leaderboard.unranked_fmt", formatVND(me.totalTopupVnd))
                    )
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(TotoroxTheme.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.80)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider().overlay(TotoroxTheme.dividerColor)

            Toggle(isOn: Binding(
                get: { me.isAnonymous },
                set: { newValue in
                    Task { await vm.toggleAnonymous(newValue) }
                }
            )) {
                Text(language.text("community.leaderboard.hide_name_title"))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(TotoroxTheme.textPrimary)
            }
            .tint(TotoroxTheme.mintAccent)
            .disabled(vm.isUpdatingPrivacy)
        }
        .padding(15)
        .background {
            TitleEffectCardBackdrop(frame: me.frame, isDark: isDark)
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(TitleEffectCardBackdrop.borderColor(for: me.frame, isDark: isDark), lineWidth: 1.05)
        )
        .shadow(color: TotoroxTheme.shadowColor, radius: 10, x: 0, y: 4)
    }

    @ViewBuilder
    private func topThreePodiumSection(_ sortedTopThree: [LeaderboardEntry]) -> some View {
        let stageContent = Group {
            if dynamicTypeSize >= .xxLarge {
                VStack(spacing: 10) {
                    ForEach(sortedTopThree) { entry in
                        podiumCard(for: entry, isCenterChampion: entry.rank == 1)
                    }
                }
            } else {
                // Sắp xếp chuẩn Tiên Đài Podium: #2 (trái) — #1 (giữa, cao nhất) — #3 (phải)
                let ordered: [LeaderboardEntry] = {
                    if sortedTopThree.count == 3 {
                        return [sortedTopThree[1], sortedTopThree[0], sortedTopThree[2]]
                    }
                    return sortedTopThree
                }()

                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(ordered) { entry in
                        podiumCard(for: entry, isCenterChampion: entry.rank == 1)
                    }
                }
            }
        }

        VStack(spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "crown.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(XianxiaPalette.imperialGold)
                Text(isVietnamese ? "BẢNG VÀNG VINH DANH" : "HALL OF FAME")
                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                    .tracking(0.8)
                    .foregroundStyle(
                        isDark
                            ? Color(red: 0.99, green: 0.87, blue: 0.56)
                            : Color(red: 0.52, green: 0.34, blue: 0.04)
                    )
                Image(systemName: "crown.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(XianxiaPalette.imperialGold)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(XianxiaPalette.imperialGold.opacity(isDark ? 0.16 : 0.12))
                    .overlay(
                        Capsule()
                            .strokeBorder(XianxiaPalette.imperialGold.opacity(isDark ? 0.34 : 0.28), lineWidth: 0.8)
                    )
            )

            stageContent
        }
        .padding(.horizontal, 10)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .background {
            ZStack {
                LinearGradient(
                    colors: isDark
                        ? [
                            Color(red: 0.14, green: 0.13, blue: 0.10),
                            Color(red: 0.08, green: 0.12, blue: 0.11),
                            Color(red: 0.09, green: 0.10, blue: 0.13)
                        ]
                        : [
                            Color(red: 0.99, green: 0.96, blue: 0.89),
                            Color(red: 0.94, green: 0.98, blue: 0.96),
                            Color(red: 0.96, green: 0.97, blue: 0.99)
                        ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                RadialGradient(
                    colors: [
                        XianxiaPalette.imperialGold.opacity(isDark ? 0.24 : 0.20),
                        XianxiaPalette.auroraGlow.opacity(isDark ? 0.08 : 0.06),
                        .clear
                    ],
                    center: .top,
                    startRadius: 12,
                    endRadius: 210
                )
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            XianxiaPalette.imperialGold.opacity(isDark ? 0.42 : 0.36),
                            TotoroxTheme.mintAccent.opacity(isDark ? 0.22 : 0.18),
                            XianxiaPalette.bronzeFlame.opacity(isDark ? 0.24 : 0.18)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.0
                )
        )
        .shadow(
            color: XianxiaPalette.imperialGold.opacity(isDark ? 0.14 : 0.10),
            radius: 14,
            x: 0,
            y: 6
        )
    }

    private func podiumPalette(for rank: Int) -> (
        accent: Color,
        bgColors: [Color],
        halo: Color,
        borderColors: [Color],
        amountBg: Color,
        pedestalColors: [Color]
    ) {
        switch rank {
        case 1:
            return (
                accent: XianxiaPalette.imperialGold,
                bgColors: isDark
                    ? [Color(red: 0.27, green: 0.19, blue: 0.05), Color(red: 0.16, green: 0.12, blue: 0.04), Color(red: 0.11, green: 0.09, blue: 0.05)]
                    : [Color(red: 1.00, green: 0.95, blue: 0.77), Color(red: 1.00, green: 0.91, blue: 0.67), Color(red: 1.00, green: 0.98, blue: 0.91)],
                halo: Color(red: 1.00, green: 0.78, blue: 0.22),
                borderColors: [Color(red: 0.98, green: 0.78, blue: 0.22), Color(red: 0.86, green: 0.56, blue: 0.06), Color(red: 0.99, green: 0.84, blue: 0.36)],
                amountBg: isDark ? Color(red: 0.36, green: 0.26, blue: 0.06) : Color(red: 0.98, green: 0.86, blue: 0.52).opacity(0.65),
                pedestalColors: [Color(red: 0.88, green: 0.60, blue: 0.08), Color(red: 0.99, green: 0.82, blue: 0.30), Color(red: 0.85, green: 0.56, blue: 0.06)]
            )
        case 2:
            return (
                accent: XianxiaPalette.silverJade,
                bgColors: isDark
                    ? [Color(red: 0.16, green: 0.20, blue: 0.28), Color(red: 0.11, green: 0.14, blue: 0.20), Color(red: 0.09, green: 0.11, blue: 0.16)]
                    : [Color(red: 0.91, green: 0.94, blue: 0.99), Color(red: 0.84, green: 0.89, blue: 0.97), Color(red: 0.97, green: 0.98, blue: 1.00)],
                halo: Color(red: 0.62, green: 0.74, blue: 0.92),
                borderColors: [Color(red: 0.74, green: 0.81, blue: 0.92), Color(red: 0.50, green: 0.58, blue: 0.70), Color(red: 0.78, green: 0.85, blue: 0.95)],
                amountBg: isDark ? Color(red: 0.20, green: 0.25, blue: 0.34) : Color(red: 0.79, green: 0.85, blue: 0.94).opacity(0.65),
                pedestalColors: [Color(red: 0.56, green: 0.64, blue: 0.76), Color(red: 0.82, green: 0.87, blue: 0.95), Color(red: 0.52, green: 0.60, blue: 0.72)]
            )
        default:
            return (
                accent: XianxiaPalette.bronzeFlame,
                bgColors: isDark
                    ? [Color(red: 0.23, green: 0.14, blue: 0.08), Color(red: 0.15, green: 0.10, blue: 0.06), Color(red: 0.11, green: 0.08, blue: 0.06)]
                    : [Color(red: 0.99, green: 0.92, blue: 0.85), Color(red: 0.96, green: 0.85, blue: 0.74), Color(red: 1.00, green: 0.97, blue: 0.94)],
                halo: Color(red: 0.92, green: 0.58, blue: 0.32),
                borderColors: [Color(red: 0.90, green: 0.60, blue: 0.35), Color(red: 0.70, green: 0.38, blue: 0.16), Color(red: 0.94, green: 0.68, blue: 0.44)],
                amountBg: isDark ? Color(red: 0.30, green: 0.17, blue: 0.09) : Color(red: 0.94, green: 0.78, blue: 0.64).opacity(0.60),
                pedestalColors: [Color(red: 0.72, green: 0.38, blue: 0.14), Color(red: 0.92, green: 0.62, blue: 0.36), Color(red: 0.68, green: 0.35, blue: 0.12)]
            )
        }
    }

    private func podiumCard(for entry: LeaderboardEntry, isCenterChampion: Bool) -> some View {
        let pal = podiumPalette(for: entry.rank)
        let cardHeight: CGFloat = {
            switch entry.rank {
            case 1: return 222
            case 2: return 198
            default: return 188
            }
        }()

        return VStack(spacing: isCenterChampion ? 8 : 7) {
            LeaderboardMedalBadge(rank: entry.rank)

            VStack(spacing: entry.frame != nil ? 0 : 4) {
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [pal.halo.opacity(isDark ? 0.38 : 0.32), .clear],
                                center: .center,
                                startRadius: 8,
                                endRadius: isCenterChampion ? 45 : 39
                            )
                        )
                        .frame(width: isCenterChampion ? 76 : 68, height: isCenterChampion ? 76 : 68)

                    TitleAvatarFrameView(
                        username: entry.displayName,
                        frame: entry.frame,
                        size: isCenterChampion ? 46 : 44,
                        customImage: (entry.isMe && !entry.isAnonymous) ? avatarStore.avatarImage(for: entry.userId) : nil,
                        avatarUrl: entry.isAnonymous ? nil : entry.avatarUrl,
                        isAnonymous: entry.isAnonymous,
                        animate: true
                    )
                }

                if let frame = entry.frame {
                    TitleBadgePillView(
                        frame: frame,
                        compact: true,
                        animate: true,
                        sizeScale: isCenterChampion ? 0.82 : 0.78,
                        maxWidth: 96
                    )
                } else {
                    Text(isVietnamese ? "Tân Thủ" : "Member")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(pal.accent.opacity(isDark ? 0.16 : 0.12))
                        .clipShape(Capsule())
                }
            }

            Text(entry.isAnonymous ? (isVietnamese ? "Ẩn danh" : "Anonymous") : entry.displayName)
                .font(.system(size: isCenterChampion ? 13.5 : 12.5, weight: .bold, design: .rounded))
                .foregroundStyle(TotoroxTheme.textPrimary)
                .lineLimit(1)
                .allowsTightening(true)
                .minimumScaleFactor(0.68)

            Spacer(minLength: 2)

            Text(formatVND(entry.totalTopupVnd))
                .font(.system(size: isCenterChampion ? 12.5 : 11.5, weight: .heavy, design: .monospaced))
                .foregroundStyle(isCenterChampion && isDark ? XianxiaPalette.imperialGold : TotoroxTheme.textPrimary)
                .lineLimit(1)
                .allowsTightening(true)
                .minimumScaleFactor(0.65)
                .padding(.horizontal, 5)
                .padding(.vertical, 4)
                .background(pal.amountBg)
                .clipShape(Capsule())
        }
        .padding(.horizontal, 5)
        .padding(.top, isCenterChampion ? 12 : 10)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity)
        .frame(minHeight: cardHeight, alignment: .top)
        .background {
            ZStack {
                LinearGradient(
                    colors: pal.bgColors,
                    startPoint: .top,
                    endPoint: .bottom
                )

                // Ánh sáng chéo nhẹ tạo cảm giác kim loại trên bục vinh danh
                LinearGradient(
                    colors: [
                        Color.white.opacity(isDark ? 0.10 : 0.48),
                        .clear,
                        pal.accent.opacity(isDark ? 0.12 : 0.08)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
        .overlay(alignment: .bottom) {
            LinearGradient(
                colors: pal.pedestalColors,
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(height: isCenterChampion ? 4.5 : 3.5)
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: pal.borderColors,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: isCenterChampion ? 1 : 0.65
                )
        )
        .shadow(
            color: pal.accent.opacity(isCenterChampion ? 0.14 : 0.06),
            radius: isCenterChampion ? 7 : 4,
            x: 0,
            y: 4
        )
    }

    private func leaderboardFlatRow(for entry: LeaderboardEntry) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text("#\(entry.rank)")
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundStyle(entry.isMe ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary)
                .frame(width: 32, alignment: .leading)

            TitleAvatarFrameView(
                username: entry.displayName,
                frame: entry.frame,
                size: 36,
                customImage: (entry.isMe && !entry.isAnonymous) ? avatarStore.avatarImage(for: entry.userId) : nil,
                avatarUrl: entry.isAnonymous ? nil : entry.avatarUrl,
                isAnonymous: entry.isAnonymous,
                animate: true
            )
            .frame(width: 42, height: 42)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(entry.isAnonymous ? (isVietnamese ? "Ẩn danh" : "Anonymous") : entry.displayName)
                        .font(.system(size: rowTitleSize, weight: .semibold))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .lineLimit(1)
                        .allowsTightening(true)
                        .minimumScaleFactor(0.78)

                    if entry.isMe {
                        Text(language.text("community.leaderboard.you_tag"))
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(TotoroxTheme.mintAccent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(TotoroxTheme.mintAccent.opacity(isDark ? 0.18 : 0.12))
                            .clipShape(Capsule())
                    }
                }

                if let frame = entry.frame {
                    TitleBadgePillView(
                        frame: frame,
                        compact: true,
                        animate: true,
                        sizeScale: 0.72,
                        maxWidth: 156
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(formatVND(entry.totalTopupVnd))
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundStyle(TotoroxTheme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(entry.isMe ? TotoroxTheme.mintAccent.opacity(isDark ? 0.16 : 0.10) : Color.clear)
        .overlay(alignment: .leading) {
            if entry.isMe {
                Rectangle()
                    .fill(TotoroxTheme.mintAccent)
                    .frame(width: 3)
            }
        }
    }

    // MARK: - Tab 3: Khung Danh Hiệu (Danh sách gọn, 1 component danh hiệu cỡ nhỏ)

    private var framesBody: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                if let status = vm.framesStatus {
                    framesProgressHeader(status)

                    frameFilterStrip(status)

                    let filteredFrames = filteredFramesList(from: status.frames)

                    if filteredFrames.isEmpty {
                        centeredStatusState(
                            icon: "crown.fill",
                            message: isVietnamese ? "Chưa có linh khung nào trong mục này." : "No title frames in this filter.",
                            isLoading: false
                        )
                        .padding(.top, 28)
                    } else {
                        LazyVStack(spacing: 12) {
                            ForEach(filteredFrames) { frame in
                                frameCompactRow(for: frame)
                            }
                        }
                    }
                } else if vm.isLoadingFrames {
                    centeredStatusState(icon: nil, message: nil, isLoading: true)
                        .padding(.top, 44)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func filteredFramesList(from frames: [TitleFrameInfo]) -> [TitleFrameInfo] {
        switch frameFilter {
        case .all:
            return frames
        case .unlocked:
            return frames.filter { $0.isUnlocked ?? false }
        case .locked:
            return frames.filter { !($0.isUnlocked ?? false) }
        }
    }

    private func framesProgressHeader(_ status: TitleFramesResponse) -> some View {
        let total = max(1, status.frames.count)
        let unlockedCount = status.frames.filter { $0.isUnlocked ?? false }.count
        let progress = Double(unlockedCount) / Double(total)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(XianxiaPalette.auroraGradient)
                        .frame(width: 40, height: 40)
                        .shadow(color: XianxiaPalette.emeraldMid.opacity(0.32), radius: 6, x: 0, y: 2)
                    Image(systemName: "crown.fill")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(language.text("community.frames.your_progress"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(TotoroxTheme.textSecondary)

                        Text("\(unlockedCount)/\(status.frames.count)")
                            .font(.system(size: 11, weight: .heavy, design: .monospaced))
                            .foregroundStyle(TotoroxTheme.mintAccent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(TotoroxTheme.mintAccent.opacity(0.14))
                            .clipShape(Capsule())
                    }

                    Text("\(formatVND(status.totalTopupVnd)) · \(status.usedCount) \(language.text("community.frames.uses_unit"))")
                        .font(.system(size: 14.5, weight: .bold, design: .rounded))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 6)

                if status.equippedFrame != nil {
                    Button {
                        TotoroxHaptics.lightTap()
                        Task { await vm.equipFrame(nil) }
                    } label: {
                        Text(language.text("community.frames.unequip"))
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(TotoroxTheme.badgeText)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(TotoroxTheme.badgeBackground)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                    .disabled(vm.isEquippingFrameId != nil)
                }
            }

            if !status.frames.isEmpty {
                GeometryReader { geo in
                    let fillWidth = max(12, geo.size.width * min(max(progress, 0.03), 1.0))
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(TotoroxTheme.searchBackground)
                            .frame(height: 8)

                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [
                                        XianxiaPalette.emeraldMid,
                                        XianxiaPalette.auroraGlow,
                                        XianxiaPalette.imperialGold
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: fillWidth, height: 8)
                            .shadow(color: XianxiaPalette.auroraGlow.opacity(0.4), radius: 4, x: 0, y: 0)
                    }
                }
                .frame(height: 8)
            }
        }
        .padding(16)
        .background {
            ZStack {
                TotoroxTheme.activeCardBackground
                LinearGradient(
                    colors: [XianxiaPalette.emeraldMid.opacity(isDark ? 0.16 : 0.08), .clear],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(TotoroxTheme.mintAccent.opacity(isDark ? 0.34 : 0.24), lineWidth: 1)
        )
        .shadow(color: TotoroxTheme.shadowColor, radius: 8, x: 0, y: 3)
    }

    private func frameFilterStrip(_ status: TitleFramesResponse) -> some View {
        let unlockedCount = status.frames.filter { $0.isUnlocked ?? false }.count
        let lockedCount = status.frames.count - unlockedCount

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(FrameFilterOption.allCases) { option in
                    let isSelected = (frameFilter == option)
                    let count: Int = {
                        switch option {
                        case .all: return status.frames.count
                        case .unlocked: return unlockedCount
                        case .locked: return lockedCount
                        }
                    }()

                    Button {
                        TotoroxHaptics.lightTap()
                        withAnimation(motionAnimation) {
                            frameFilter = option
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(option.title(isVietnamese: isVietnamese))
                                .font(.system(size: 12.5, weight: isSelected ? .bold : .medium, design: .rounded))
                            Text("\(count)")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .opacity(isSelected ? 1 : 0.9)
                        }
                        .foregroundStyle(isSelected ? TotoroxTheme.onMint : TotoroxTheme.textSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background {
                            if isSelected {
                                Capsule().fill(TotoroxTheme.mintAccent)
                                    .matchedGeometryEffect(id: "frameFilter", in: tabNamespace)
                            } else {
                                Capsule().fill(TotoroxTheme.cardBackground)
                            }
                        }
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    isSelected ? Color.clear : TotoroxTheme.cardBorderColor,
                                    lineWidth: 0.8
                                )
                        )
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
    }

    private func frameCompactRow(for frame: TitleFrameInfo) -> some View {
        let unlocked = frame.isUnlocked ?? false
        let equipped = frame.isEquipped ?? false
        let cardShape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let adminDescription = resolvedAdminDescription(for: frame)

        return VStack(alignment: .leading, spacing: 10) {
            // Hàng 1: Danh hiệu chiếm trọn bề ngang để tên dài không bị cắt chữ (...)
            Button {
                TotoroxHaptics.lightTap()
                previewingFrame = frame
            } label: {
                HStack(alignment: .center, spacing: 8) {
                    TitleBadgePillView(frame: frame, compact: true, animate: unlocked)
                        .opacity(unlocked ? 1 : 0.85)
                        .layoutPriority(1)

                    Spacer(minLength: 4)

                    if frame.isAnimated {
                        HStack(spacing: 3.5) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 9.5, weight: .bold))
                            Text(isVietnamese ? "Động" : "Animated")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                        }
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .padding(.horizontal, 7.5)
                        .padding(.vertical, 3)
                        .background(XianxiaPalette.primaryColor(for: frame).opacity(isDark ? 0.16 : 0.10))
                        .clipShape(Capsule())
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(TotoroxPressScaleStyle(scale: 0.985))

            // Hàng 2: Điều kiện mở khóa bên trái + nút xem trước & Trang bị bên phải
            HStack(alignment: .center, spacing: 10) {
                Button {
                    TotoroxHaptics.lightTap()
                    previewingFrame = frame
                } label: {
                    HStack(alignment: .center, spacing: 5) {
                        Image(systemName: unlocked ? "checkmark.seal.fill" : "lock.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(unlocked ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary)

                        Text(adminDescription)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(TotoroxPressScaleStyle(scale: 0.985))

                HStack(spacing: 7) {
                    Button {
                        TotoroxHaptics.lightTap()
                        previewingFrame = frame
                    } label: {
                        Image(systemName: "eye.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(TotoroxTheme.mintAccent)
                            .frame(width: 36, height: 36)
                            .background(TotoroxTheme.mintAccent.opacity(isDark ? 0.16 : 0.10))
                            .clipShape(Circle())
                            .overlay(
                                Circle()
                                    .strokeBorder(TotoroxTheme.mintAccent.opacity(0.30), lineWidth: 0.8)
                            )
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                    .accessibilityLabel(isVietnamese ? "Xem trước danh hiệu" : "Preview frame")

                    framePrimaryActionButton(frame: frame, unlocked: unlocked, equipped: equipped)
                }
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 14)
        .background {
            ZStack {
                TotoroxTheme.activeCardBackground
                if equipped {
                    XianxiaPalette.primaryColor(for: frame).opacity(isDark ? 0.12 : 0.06)
                }
            }
            .clipShape(cardShape)
        }
        .overlay(
            cardShape.strokeBorder(
                equipped ? XianxiaPalette.imperialGold.opacity(0.45) : TotoroxTheme.cardBorderColor,
                lineWidth: equipped ? 0.9 : 0.6
            )
        )
    }

    /// Ưu tiên tuyệt đối chuỗi mô tả/điều kiện do Admin thiết đặt (`frame.description`).
    private func resolvedAdminDescription(for frame: TitleFrameInfo) -> String {
        let rawDesc = frame.description.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rawDesc.isEmpty {
            return rawDesc
        }
        return formattedThresholdBadge(for: frame)
    }

    // MARK: - Frame Preview Sheet (Khung Avatar & Khung Chat)

    private func framePreviewSheet(for frame: TitleFrameInfo) -> some View {
        let displayUser = license.username.isEmpty ? "Totorox" : license.username
        let myUserId = license.currentUser?.id
        let myLocalAvatar = avatarStore.avatarImage(for: myUserId)
        let accent = XianxiaPalette.primaryColor(for: frame)
        let unlocked = frame.isUnlocked ?? false
        let equipped = frame.isEquipped ?? false
        let adminDescription = resolvedAdminDescription(for: frame)

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 16) {
                VStack(spacing: 6) {
                    Text(isVietnamese ? "Xem trước danh hiệu" : "Title Frame Preview")
                        .font(.system(size: 17.5, weight: .bold, design: .rounded))
                        .foregroundStyle(TotoroxTheme.textPrimary)

                    HStack(spacing: 8) {
                        TitleBadgePillView(frame: frame, compact: false, animate: true)

                        Text(
                            frame.isAnimated
                                ? (isVietnamese ? "Hiệu ứng động" : "Animated")
                                : (isVietnamese ? "Khung tĩnh" : "Static")
                        )
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(accent.opacity(isDark ? 0.18 : 0.11))
                        .clipShape(Capsule())
                    }
                }
                .padding(.top, 8)

                // 1. Xem trước HIỆU ỨNG KHUNG AVATAR
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "person.crop.circle.badge.checkmark")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(accent)
                        Text(isVietnamese ? "Hiệu ứng Khung Avatar" : "Avatar Frame Effect")
                            .font(.system(size: 12.5, weight: .bold, design: .rounded))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                        Spacer()
                    }

                    HStack(alignment: .center, spacing: 14) {
                        VStack(spacing: -2) {
                            ZStack {
                                if frame.isAnimated {
                                    Circle()
                                        .fill(
                                            RadialGradient(
                                                colors: [accent.opacity(isDark ? 0.42 : 0.26), accent.opacity(0.08), .clear],
                                                center: .center,
                                                startRadius: 22,
                                                endRadius: 50
                                            )
                                        )
                                        .frame(width: 96, height: 96)
                                        .scaleEffect(previewGlowActive ? 1.08 : 0.94)
                                        .opacity(previewGlowActive ? 0.92 : 0.45)
                                        .allowsHitTesting(false)
                                }

                                TitleAvatarFrameView(
                                    username: displayUser,
                                    frame: frame,
                                    size: 68,
                                    showAuraHalo: true,
                                    customImage: myLocalAvatar,
                                    avatarUrl: license.currentUser?.avatarUrl,
                                    animate: true
                                )
                            }

                            TitleBadgePillView(
                                frame: frame,
                                compact: true,
                                animate: true,
                                sizeScale: 0.88,
                                maxWidth: 148
                            )
                        }

                        VStack(alignment: .leading, spacing: 5) {
                            Text(displayUser)
                                .font(.system(size: 16, weight: .bold, design: .rounded))
                                .foregroundStyle(TotoroxTheme.textPrimary)

                            Text(
                                unlocked
                                    ? (isVietnamese ? "Đã đủ điều kiện kích hoạt" : "Unlocked & ready")
                                    : (isVietnamese ? "Đang xem thử (chưa mở khoá)" : "Preview only (locked)")
                            )
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(unlocked ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary)
                        }

                        Spacer(minLength: 0)
                    }
                }
                .padding(14)
                .background {
                    TitleEffectCardBackdrop(frame: frame, isDark: isDark)
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(TitleEffectCardBackdrop.borderColor(for: frame, isDark: isDark), lineWidth: 1)
                )

                // 2. Xem trước HIỆU ỨNG KHUNG CHAT
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "bubble.left.and.text.bubble.right.fill")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(accent)
                        Text(isVietnamese ? "Hiệu ứng Khung Chat" : "Chat Bubble Effect")
                            .font(.system(size: 12.5, weight: .bold, design: .rounded))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                        Spacer()
                    }

                    HStack(alignment: .top, spacing: 10) {
                        TitleAvatarFrameView(
                            username: displayUser,
                            frame: frame,
                            size: 36,
                            customImage: myLocalAvatar,
                            avatarUrl: license.currentUser?.avatarUrl,
                            animate: true
                        )

                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                Text(displayUser)
                                    .font(.system(size: 12.5, weight: .bold))
                                    .foregroundStyle(TotoroxTheme.textPrimary)
                                TitleBadgePillView(frame: frame, compact: true, animate: true)
                                Spacer(minLength: 0)
                                Text(CommunityFormatters.chatTime.string(from: Date()))
                                    .font(.system(size: 10))
                                    .foregroundStyle(TotoroxTheme.textSecondary)
                            }

                            Text(
                                isVietnamese
                                    ? "Xin chào các đạo hữu! Đây là hiệu ứng khung chat khi trang bị danh hiệu \(frame.name)."
                                    : "Hello! This is how your chat bubble looks with the \(frame.name) title frame."
                            )
                            .font(.system(size: 13.5))
                            .foregroundStyle(TotoroxTheme.textPrimary)
                            .lineSpacing(3)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background {
                                ZStack {
                                    TotoroxTheme.activeCardBackground
                                    LinearGradient(
                                        colors: [
                                            accent.opacity(isDark ? 0.22 : 0.12),
                                            accent.opacity(isDark ? 0.05 : 0.02)
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(
                                        LinearGradient(
                                            colors: [
                                                accent.opacity(frame.isAnimated && previewGlowActive ? 0.85 : 0.55),
                                                accent.opacity(0.22)
                                            ],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        ),
                                        lineWidth: frame.isAnimated ? 1.3 : 1.0
                                    )
                            )
                            .shadow(
                                color: frame.isAnimated
                                    ? accent.opacity(previewGlowActive ? 0.30 : 0.12)
                                    : .clear,
                                radius: 8, x: 0, y: 2
                            )
                        }
                    }
                }
                .padding(14)
                .background(TotoroxTheme.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(TotoroxTheme.cardBorderColor, lineWidth: 0.9)
                )

                // 3. Điều kiện kích hoạt từ Admin
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: unlocked ? "checkmark.seal.fill" : "info.circle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(unlocked ? TotoroxTheme.mintAccent : accent)
                        .padding(.top, 1)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(isVietnamese ? "Điều kiện kích hoạt" : "Activation Requirement")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(TotoroxTheme.textSecondary)

                        Text(adminDescription)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(TotoroxTheme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 0)
                }
                .padding(13)
                .background(TotoroxTheme.searchBackground)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                // 4. Nút hành động ngay trong Preview
                if equipped {
                    Button {
                        TotoroxHaptics.lightTap()
                        Task {
                            await vm.equipFrame(nil)
                            previewingFrame = nil
                        }
                    } label: {
                        Text(language.text("community.frames.unequip"))
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .foregroundStyle(TotoroxTheme.badgeText)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(TotoroxTheme.badgeBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                    .disabled(vm.isEquippingFrameId != nil)
                } else if unlocked {
                    Button {
                        TotoroxHaptics.lightTap()
                        Task {
                            await vm.equipFrame(frame.id)
                            previewingFrame = nil
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if vm.isEquippingFrameId == frame.id {
                                ProgressView()
                                    .progressViewStyle(CircularProgressViewStyle(tint: .white))
                                    .scaleEffect(0.8)
                            }
                            Text(language.text("community.frames.equip"))
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(XianxiaPalette.auroraGradient)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                    .disabled(vm.isEquippingFrameId != nil)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(TotoroxTheme.pageBackground.ignoresSafeArea())
        .repeatingEffect($previewGlowActive, from: false, to: true, animation: .easeInOut(duration: 1.5), enabled: frame.isAnimated)
    }

    @ViewBuilder
    private func framePrimaryActionButton(
        frame: TitleFrameInfo,
        unlocked: Bool,
        equipped: Bool
    ) -> some View {
        if equipped {
            HStack(spacing: 4) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 11.5, weight: .bold))
                Text(language.text("community.frames.equipped"))
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .lineLimit(1)
            }
            .foregroundStyle(isDark ? XianxiaPalette.imperialGold : TotoroxTheme.textPrimary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(XianxiaPalette.imperialGoldSoft)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(XianxiaPalette.imperialGold.opacity(0.45), lineWidth: 0.85)
            )
        } else if unlocked {
            Button {
                TotoroxHaptics.lightTap()
                Task { await vm.equipFrame(frame.id) }
            } label: {
                HStack(spacing: 5) {
                    if vm.isEquippingFrameId == frame.id {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle(tint: .white))
                            .scaleEffect(0.7)
                    }
                    Text(language.text("community.frames.equip"))
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .lineLimit(1)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(XianxiaPalette.auroraGradient)
                .clipShape(Capsule())
                .shadow(color: XianxiaPalette.emeraldMid.opacity(0.15), radius: 4, x: 0, y: 1.5)
                .frame(minHeight: 44)
                .contentShape(Capsule())
            }
            .buttonStyle(TotoroxPressScaleStyle())
            .disabled(vm.isEquippingFrameId != nil)
        } else {
            HStack(spacing: 4) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                Text(isVietnamese ? "Chưa mở" : "Locked")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .lineLimit(1)
            }
            .foregroundStyle(TotoroxTheme.textSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(TotoroxTheme.searchBackground)
            .clipShape(Capsule())
        }
    }

    /// Phân biệt chuẩn điều kiện theo lượt sử dụng vs mốc tổng nạp (tránh hiển thị nhầm 50đ / 200đ).
    private func isUsageBasedRequirement(_ frame: TitleFrameInfo) -> Bool {
        let combined = "\(frame.name) \(frame.description)".lowercased()
        if combined.contains("lượt") || combined.contains("sử dụng") || combined.contains("use") {
            return true
        }
        return frame.unlockThreshold > 0 && frame.unlockThreshold < 1_000
    }

    private func formattedThresholdBadge(for frame: TitleFrameInfo) -> String {
        guard frame.unlockThreshold > 0 else {
            return isVietnamese ? "Đặc biệt" : "Special"
        }
        if isUsageBasedRequirement(frame) {
            return "\(frame.unlockThreshold) \(language.text("community.frames.uses_unit"))"
        }
        return formatVND(frame.unlockThreshold)
    }

    // MARK: - Custom Avatar Sheet

    private var customAvatarSheet: some View {
        let displayUser = license.username.isEmpty ? "T" : license.username
        let equippedFrame = vm.framesStatus?.equippedFrame
        let myUserId = license.currentUser?.id
        let myLocalAvatar = avatarStore.avatarImage(for: myUserId)
        let hasAvatar = myLocalAvatar != nil || !(license.currentUser?.avatarUrl ?? "").isEmpty

        return VStack(spacing: 18) {
            VStack(spacing: 4) {
                Text(isVietnamese ? "Ảnh đại diện của bạn" : "Your Avatar")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundStyle(TotoroxTheme.textPrimary)

                Text(
                    isVietnamese
                        ? "Đồng bộ theo tài khoản — hiển thị ở Phòng Chat & BXH"
                        : "Synced to your account — shown in Chat & Leaderboard"
                )
                .font(.system(size: 12.5))
                .foregroundStyle(TotoroxTheme.textSecondary)
                .multilineTextAlignment(.center)
            }
            .padding(.top, 8)

            VStack(spacing: 10) {
                TitleAvatarFrameView(
                    username: displayUser,
                    frame: equippedFrame,
                    size: 80,
                    showAuraHalo: true,
                    customImage: myLocalAvatar,
                    avatarUrl: license.currentUser?.avatarUrl,
                    animate: true
                )

                Text(displayUser)
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(TotoroxTheme.textPrimary)

                if let equippedFrame {
                    TitleBadgePillView(frame: equippedFrame, compact: false, animate: true)
                }

                if let err = avatarStore.errorMessage, !err.isEmpty {
                    Text(err)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.vertical, 6)

            VStack(spacing: 10) {
                PhotosPicker(selection: $selectedAvatarPhoto, matching: .images) {
                    HStack(spacing: 8) {
                        if avatarStore.isSyncing {
                            ProgressView()
                                .progressViewStyle(CircularProgressViewStyle(tint: .white))
                                .scaleEffect(0.85)
                        } else {
                            Image(systemName: "photo.on.rectangle.angled")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        Text(
                            avatarStore.isSyncing
                                ? (isVietnamese ? "Đang tải lên..." : "Uploading...")
                                : (isVietnamese ? "Chọn ảnh từ thư viện" : "Choose Photo from Library")
                        )
                        .font(.system(size: 15, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(XianxiaPalette.auroraGradient)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .disabled(avatarStore.isSyncing)
                .buttonStyle(TotoroxPressScaleStyle())

                HStack(spacing: 10) {
                    if hasAvatar {
                        Button {
                            TotoroxHaptics.lightTap()
                            Task {
                                let ok = await avatarStore.resetAvatar(
                                    userId: myUserId,
                                    token: license.authToken,
                                    hwid: license.deviceIdentifier
                                )
                                if ok {
                                    await vm.loadLeaderboard()
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.counterclockwise")
                                    .font(.system(size: 13.5, weight: .semibold))
                                Text(isVietnamese ? "Mặc định" : "Reset")
                                    .font(.system(size: 14, weight: .semibold))
                            }
                            .foregroundStyle(TotoroxTheme.textPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                            .background(TotoroxTheme.searchBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .disabled(avatarStore.isSyncing)
                        .buttonStyle(TotoroxPressScaleStyle())
                    }

                    Button {
                        TotoroxHaptics.lightTap()
                        showAvatarSheet = false
                        withAnimation(motionAnimation) {
                            mountedTabs.insert(.frames)
                            selectedTab = .frames
                        }
                        Task { await vm.loadFrames() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "crown.fill")
                                .font(.system(size: 13.5, weight: .semibold))
                            Text(isVietnamese ? "Đổi khung danh hiệu" : "Change Title Frame")
                                .font(.system(size: 14, weight: .semibold))
                        }
                        .foregroundStyle(TotoroxTheme.mintAccent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(TotoroxTheme.mintAccent.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .background(TotoroxTheme.pageBackground.ignoresSafeArea())
    }

    // MARK: - Formatters

    private func formatChatTime(_ ts: Int, fallback: String) -> String {
        guard ts > 0 else { return fallback }
        let date = Date(timeIntervalSince1970: TimeInterval(ts))
        return CommunityFormatters.chatTime.string(from: date)
    }

    private func formatVND(_ amount: Int) -> String {
        let num = CommunityFormatters.vndNumber.string(from: NSNumber(value: amount)) ?? "\(amount)"
        return "\(num)đ"
    }
}
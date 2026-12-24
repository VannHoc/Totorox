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
        .foregroundStyle(pillForeground)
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

                Group {
                    switch selectedTab {
                    case .forum:
                        ForumBoardView(composeRequested: $forumComposeRequested)
                    case .leaderboard:
                        leaderboardBody
                    case .frames:
                        framesBody
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .effectsVisible(!showAvatarSheet && previewingFrame == nil)
            }
        }
        .tint(TotoroxTheme.mintAccent)
        .sheet(isPresented: $showAvatarSheet) {
            customAvatarSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $previewingFrame) { frame in
            framePreviewSheet(for: frame)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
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
            .buttonStyle(.plain)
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
            .buttonStyle(.plain)
            .accessibilityLabel(language.text("forum.new_post"))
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
    }

    private var subTabBar: some View {
        HStack(spacing: 4) {
            ForEach(CommunitySubTab.allCases) { tab in
                let isSelected = (selectedTab == tab)
                Button {
                    TotoroxHaptics.lightTap()
                    withAnimation(motionAnimation) {
                        selectedTab = tab
                    }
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
                    .foregroundStyle(isSelected ? .white : TotoroxTheme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 8.5)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(XianxiaPalette.auroraGradient)
                                .overlay(
                                    Capsule()
                                        .strokeBorder(XianxiaPalette.auroraPale.opacity(0.45), lineWidth: 0.8)
                                )
                                .shadow(color: XianxiaPalette.emeraldMid.opacity(0.32), radius: 6, x: 0, y: 2)
                                .matchedGeometryEffect(id: "community_tab_pill", in: tabNamespace)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(TotoroxTheme.cardBackground.opacity(isDark ? 0.88 : 0.94))
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .strokeBorder(
                    TotoroxTheme.mintAccent.opacity(isDark ? 0.25 : 0.18),
                    lineWidth: 0.9
                )
        )
        .shadow(color: TotoroxTheme.shadowColor, radius: 6, x: 0, y: 2)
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
            VStack(spacing: 14) {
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
                    let topThree = vm.leaderboardEntries
                        .filter { $0.rank <= 3 }
                        .sorted { $0.rank < $1.rank }
                    let restEntries = vm.leaderboardEntries.filter { $0.rank > 3 }

                    if !topThree.isEmpty {
                        topThreePodiumSection(topThree)
                    }

                    if !restEntries.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(Array(restEntries.enumerated()), id: \.element.id) { index, entry in
                                if index > 0 {
                                    Divider().overlay(TotoroxTheme.dividerColor)
                                }
                                leaderboardFlatRow(for: entry)
                            }
                        }
                        .totoroxCard(cornerRadius: 18, padding: 0)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    private func myLeaderboardCard(_ me: LeaderboardMeInfo) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                TitleAvatarFrameView(
                    username: me.username,
                    frame: me.frame,
                    size: 42,
                    customImage: me.isAnonymous ? nil : avatarStore.avatarImage(for: me.userId),
                    avatarUrl: me.isAnonymous ? nil : me.avatarUrl,
                    isAnonymous: me.isAnonymous,
                    animate: true
                )

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(me.isAnonymous ? (isVietnamese ? "Ẩn danh" : "Anonymous") : me.username)
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .foregroundStyle(TotoroxTheme.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        if let frame = me.frame {
                            TitleBadgePillView(frame: frame, compact: true, animate: true)
                        }
                    }

                    Text(
                        me.rank.map { language.text("community.leaderboard.my_rank_fmt", $0, formatVND(me.totalTopupVnd)) }
                            ?? language.text("community.leaderboard.unranked_fmt", formatVND(me.totalTopupVnd))
                    )
                    .font(.system(size: 12.5))
                    .foregroundStyle(TotoroxTheme.textSecondary)
                }

                Spacer(minLength: 4)

                if let rank = me.rank {
                    LeaderboardMedalBadge(rank: rank)
                }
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
        .padding(16)
        .background {
            ZStack(alignment: .top) {
                TotoroxTheme.activeCardBackground
                LinearGradient(
                    colors: [TotoroxTheme.mintAccent.opacity(isDark ? 0.14 : 0.08), .clear],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(TotoroxTheme.mintAccent.opacity(isDark ? 0.34 : 0.24), lineWidth: 1)
        )
        .shadow(color: TotoroxTheme.shadowColor, radius: 10, x: 0, y: 4)
    }

    @ViewBuilder
    private func topThreePodiumSection(_ sortedTopThree: [LeaderboardEntry]) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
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
            .padding(.top, 6)
        }
    }

    private func podiumCard(for entry: LeaderboardEntry, isCenterChampion: Bool) -> some View {
        let rankAccent: Color = {
            switch entry.rank {
            case 1: return XianxiaPalette.imperialGold
            case 2: return XianxiaPalette.silverJade
            case 3: return XianxiaPalette.bronzeFlame
            default: return TotoroxTheme.mintAccent
            }
        }()

        return VStack(spacing: isCenterChampion ? 9 : 7) {
            LeaderboardMedalBadge(rank: entry.rank)

            TitleAvatarFrameView(
                username: entry.displayName,
                frame: entry.frame,
                size: isCenterChampion ? 46 : 36,
                customImage: (entry.isMe && !entry.isAnonymous) ? avatarStore.avatarImage(for: entry.userId) : nil,
                avatarUrl: entry.isAnonymous ? nil : entry.avatarUrl,
                isAnonymous: entry.isAnonymous,
                animate: true
            )

            VStack(spacing: 3) {
                Text(entry.isAnonymous ? (isVietnamese ? "Ẩn danh" : "Anonymous") : entry.displayName)
                    .font(.system(size: isCenterChampion ? 13.5 : 12.5, weight: .bold, design: .rounded))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)

                if let frame = entry.frame {
                    TitleBadgePillView(frame: frame, compact: true, animate: true)
                }
            }

            Text(formatVND(entry.totalTopupVnd))
                .font(.system(size: isCenterChampion ? 12.5 : 11.5, weight: .heavy, design: .monospaced))
                .foregroundStyle(isCenterChampion ? XianxiaPalette.imperialGold : TotoroxTheme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(rankAccent.opacity(isDark ? 0.16 : 0.10))
                .clipShape(Capsule())
        }
        .padding(.horizontal, 8)
        .padding(.top, isCenterChampion ? 16 : 12)
        .padding(.bottom, isCenterChampion ? 16 : 12)
        .frame(maxWidth: .infinity)
        .frame(minHeight: isCenterChampion ? 168 : 146, alignment: .top)
        .background {
            ZStack {
                TotoroxTheme.activeCardBackground
                LinearGradient(
                    colors: [
                        rankAccent.opacity(isCenterChampion ? (isDark ? 0.22 : 0.13) : (isDark ? 0.10 : 0.06)),
                        .clear
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    entry.isMe
                        ? TotoroxTheme.mintAccent
                        : rankAccent.opacity(isCenterChampion ? 0.65 : 0.28),
                    lineWidth: isCenterChampion || entry.isMe ? 1.3 : 0.9
                )
        )
        .shadow(
            color: isCenterChampion
                ? XianxiaPalette.imperialGold.opacity(isDark ? 0.24 : 0.18)
                : TotoroxTheme.shadowColor,
            radius: isCenterChampion ? 12 : 6,
            x: 0,
            y: 4
        )
    }

    private func leaderboardFlatRow(for entry: LeaderboardEntry) -> some View {
        HStack(spacing: 10) {
            Text("#\(entry.rank)")
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundStyle(entry.isMe ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary)
                .frame(minWidth: 32, alignment: .leading)

            TitleAvatarFrameView(
                username: entry.displayName,
                frame: entry.frame,
                size: 34,
                customImage: (entry.isMe && !entry.isAnonymous) ? avatarStore.avatarImage(for: entry.userId) : nil,
                avatarUrl: entry.isAnonymous ? nil : entry.avatarUrl,
                isAnonymous: entry.isAnonymous,
                animate: true
            )

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(entry.isAnonymous ? (isVietnamese ? "Ẩn danh" : "Anonymous") : entry.displayName)
                        .font(.system(size: rowTitleSize, weight: .semibold))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    if let frame = entry.frame {
                        TitleBadgePillView(frame: frame, compact: true, animate: true)
                    }
                }
                if entry.isMe {
                    Text(language.text("community.leaderboard.you_tag"))
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(TotoroxTheme.mintAccent)
                }
            }

            Spacer(minLength: 6)

            Text(formatVND(entry.totalTopupVnd))
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundStyle(TotoroxTheme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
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
                        LazyVStack(spacing: 8) {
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
                    .buttonStyle(.plain)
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
                                .opacity(isSelected ? 0.92 : 0.7)
                        }
                        .foregroundStyle(isSelected ? .white : TotoroxTheme.textSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6.5)
                        .background {
                            if isSelected {
                                Capsule().fill(XianxiaPalette.auroraGradient)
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
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func frameCompactRow(for frame: TitleFrameInfo) -> some View {
        let unlocked = frame.isUnlocked ?? false
        let equipped = frame.isEquipped ?? false
        let cardShape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        let adminDescription = resolvedAdminDescription(for: frame)

        return VStack(alignment: .leading, spacing: 10) {
            // Hàng 1: Danh hiệu chiếm trọn bề ngang để tên dài không bị cắt chữ (...)
            Button {
                TotoroxHaptics.lightTap()
                previewingFrame = frame
            } label: {
                HStack(alignment: .center, spacing: 8) {
                    TitleBadgePillView(frame: frame, compact: true, animate: unlocked)
                        .fixedSize(horizontal: true, vertical: false)
                        .opacity(unlocked ? 1 : 0.70)
                        .layoutPriority(1)

                    Spacer(minLength: 4)

                    if frame.isAnimated {
                        HStack(spacing: 3.5) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 9.5, weight: .bold))
                            Text(isVietnamese ? "Động" : "Animated")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                        }
                        .foregroundStyle(XianxiaPalette.primaryColor(for: frame))
                        .padding(.horizontal, 7.5)
                        .padding(.vertical, 3)
                        .background(XianxiaPalette.primaryColor(for: frame).opacity(isDark ? 0.16 : 0.10))
                        .clipShape(Capsule())
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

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
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                HStack(spacing: 7) {
                    Button {
                        TotoroxHaptics.lightTap()
                        previewingFrame = frame
                    } label: {
                        Image(systemName: "eye.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(TotoroxTheme.mintAccent)
                            .frame(width: 32, height: 32)
                            .background(TotoroxTheme.mintAccent.opacity(isDark ? 0.16 : 0.10))
                            .clipShape(Circle())
                            .overlay(
                                Circle()
                                    .strokeBorder(TotoroxTheme.mintAccent.opacity(0.30), lineWidth: 0.8)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isVietnamese ? "Xem trước danh hiệu" : "Preview frame")

                    framePrimaryActionButton(frame: frame, unlocked: unlocked, equipped: equipped)
                }
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 12)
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
                lineWidth: equipped ? 1.1 : 0.8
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

                    HStack(spacing: 14) {
                        ZStack {
                            if frame.isAnimated {
                                Circle()
                                    .fill(
                                        RadialGradient(
                                            colors: [accent.opacity(isDark ? 0.42 : 0.26), accent.opacity(0.08), .clear],
                                            center: .center,
                                            startRadius: 22,
                                            endRadius: 48
                                        )
                                    )
                                    .frame(width: 92, height: 92)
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

                        VStack(alignment: .leading, spacing: 5) {
                            Text(displayUser)
                                .font(.system(size: 16, weight: .bold, design: .rounded))
                                .foregroundStyle(TotoroxTheme.textPrimary)

                            TitleBadgePillView(frame: frame, compact: true, animate: true)

                            Text(
                                unlocked
                                    ? (isVietnamese ? "Đã đủ điều kiện kích hoạt" : "Unlocked & ready")
                                    : (isVietnamese ? "Đang xem thử (chưa mở khoá)" : "Preview only (locked)")
                            )
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(unlocked ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary)
                        }

                        Spacer(minLength: 0)
                    }
                }
                .padding(14)
                .background(TotoroxTheme.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(accent.opacity(0.32), lineWidth: 1)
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
                    .buttonStyle(.plain)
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
                    .buttonStyle(.plain)
                    .disabled(vm.isEquippingFrameId != nil)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
        }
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
            .foregroundStyle(XianxiaPalette.imperialGold)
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
                .shadow(color: XianxiaPalette.emeraldMid.opacity(0.30), radius: 4, x: 0, y: 1.5)
            }
            .buttonStyle(.plain)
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
                .buttonStyle(.plain)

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
                        .buttonStyle(.plain)
                    }

                    Button {
                        TotoroxHaptics.lightTap()
                        showAvatarSheet = false
                        withAnimation(motionAnimation) {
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
                    .buttonStyle(.plain)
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
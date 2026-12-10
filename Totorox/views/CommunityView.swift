import SwiftUI
import UIKit
import PhotosUI

private enum CommunitySubTab: Int, CaseIterable, Identifiable {
    case chat = 0
    case leaderboard = 1
    case frames = 2

    var id: Int { rawValue }

    var iconName: String {
        switch self {
        case .chat: return "bubble.left.and.bubble.right.fill"
        case .leaderboard: return "trophy.fill"
        case .frames: return "crown.fill"
        }
    }

    func title(for language: AppLanguage) -> String {
        switch self {
        case .chat: return language.text("community.tab.chat")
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

/// Hình bong bóng chat bo góc bất đối xứng theo đúng thiết kế Figma (tương thích iOS 16.0+).
private struct AsymmetricBubbleShape: InsettableShape {
    var topLeading: CGFloat
    var topTrailing: CGFloat
    var bottomLeading: CGFloat
    var bottomTrailing: CGFloat
    var insetAmount: CGFloat = 0

    func inset(by amount: CGFloat) -> Self {
        var shape = self
        shape.insetAmount += amount
        return shape
    }

    func path(in rect: CGRect) -> Path {
        let insetRect = rect.insetBy(dx: insetAmount, dy: insetAmount)
        guard insetRect.width > 0, insetRect.height > 0 else { return Path() }

        let w = insetRect.width
        let h = insetRect.height
        let tl = max(0, min(min(topLeading - insetAmount, w / 2), h / 2))
        let tr = max(0, min(min(topTrailing - insetAmount, w / 2), h / 2))
        let bl = max(0, min(min(bottomLeading - insetAmount, w / 2), h / 2))
        let br = max(0, min(min(bottomTrailing - insetAmount, w / 2), h / 2))

        var path = Path()
        path.move(to: CGPoint(x: insetRect.minX + tl, y: insetRect.minY))
        path.addLine(to: CGPoint(x: insetRect.maxX - tr, y: insetRect.minY))
        path.addArc(
            center: CGPoint(x: insetRect.maxX - tr, y: insetRect.minY + tr),
            radius: tr,
            startAngle: .degrees(-90),
            endAngle: .degrees(0),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: insetRect.maxX, y: insetRect.maxY - br))
        path.addArc(
            center: CGPoint(x: insetRect.maxX - br, y: insetRect.maxY - br),
            radius: br,
            startAngle: .degrees(0),
            endAngle: .degrees(90),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: insetRect.minX + bl, y: insetRect.maxY))
        path.addArc(
            center: CGPoint(x: insetRect.minX + bl, y: insetRect.maxY - bl),
            radius: bl,
            startAngle: .degrees(90),
            endAngle: .degrees(180),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: insetRect.minX, y: insetRect.minY + tl))
        path.addArc(
            center: CGPoint(x: insetRect.minX + tl, y: insetRect.minY + tl),
            radius: tl,
            startAngle: .degrees(180),
            endAngle: .degrees(270),
            clockwise: false
        )
        path.closeSubpath()
        return path
    }
}

@MainActor
private final class CommunityViewModel: ObservableObject {
    @Published var messages: [ChatMessageItem] = []
    @Published var isLoadingMessages: Bool = false
    @Published var isSending: Bool = false
    @Published var chatError: String? = nil

    @Published var leaderboardEntries: [LeaderboardEntry] = []
    @Published var leaderboardMe: LeaderboardMeInfo? = nil
    @Published var isLoadingLeaderboard: Bool = false
    @Published var isUpdatingPrivacy: Bool = false

    @Published var framesStatus: TitleFramesResponse? = nil
    @Published var isLoadingFrames: Bool = false
    @Published var isEquippingFrameId: Int? = nil

    private var wsTask: URLSessionWebSocketTask? = nil
    private var wsReceiveTask: Task<Void, Never>? = nil
    private var pollTask: Task<Void, Never>? = nil

    private var token: String { LicenseManager.shared.authToken }
    private var hwid: String { LicenseManager.shared.deviceIdentifier }

    func startRealtime() {
        Task {
            await loadMessages(search: "")
        }
        connectWebSocket()
        startFallbackPolling()
    }

    func stopRealtime() {
        wsReceiveTask?.cancel()
        wsReceiveTask = nil
        wsTask?.cancel(with: .goingAway, reason: nil)
        wsTask = nil
        pollTask?.cancel()
        pollTask = nil
    }

    func loadMessages(search: String) async {
        guard !token.isEmpty else { return }
        if messages.isEmpty { isLoadingMessages = true }
        let res = await APIService.shared.fetchCommunityMessages(
            token: token,
            hwid: hwid,
            limit: 20,
            query: search
        )
        isLoadingMessages = false
        switch res {
        case .success(let resp):
            messages = resp.messages
            chatError = nil
        case .failure(let err):
            chatError = err.localizedDescription
        }
    }

    func sendMessage(text: String) async -> Bool {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !token.isEmpty else { return false }
        isSending = true
        chatError = nil
        let res = await APIService.shared.sendCommunityMessage(
            content: clean,
            token: token,
            hwid: hwid
        )
        isSending = false
        switch res {
        case .success(let resp):
            appendMessageIfNeeded(resp.message)
            return true
        case .failure(let err):
            chatError = err.localizedDescription
            return false
        }
    }

    func loadLeaderboard() async {
        guard !token.isEmpty else { return }
        isLoadingLeaderboard = true
        let res = await APIService.shared.fetchTopupLeaderboard(token: token, hwid: hwid)
        isLoadingLeaderboard = false
        if case .success(let resp) = res {
            leaderboardEntries = resp.entries
            leaderboardMe = resp.me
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
            await loadMessages(search: "")
            await loadLeaderboard()
        }
    }

    private func appendMessageIfNeeded(_ item: ChatMessageItem) {
        if !messages.contains(where: { $0.id == item.id }) {
            messages.append(item)
            // Giới hạn bộ nhớ: chỉ giữ 20 tin mới nhất trên máy.
            if messages.count > 20 {
                messages.removeFirst(messages.count - 20)
            }
        }
    }

    private func connectWebSocket() {
        wsReceiveTask?.cancel()
        wsTask?.cancel(with: .goingAway, reason: nil)
        guard !token.isEmpty,
              let task = APIService.shared.makeCommunityWebSocketTask(token: token, hwid: hwid) else {
            return
        }
        wsTask = task
        task.resume()
        wsReceiveTask = Task { [weak self] in
            await self?.listenWebSocket(task: task)
        }
    }

    private func listenWebSocket(task: URLSessionWebSocketTask) async {
        let decoder = JSONDecoder()
        while !Task.isCancelled {
            do {
                let wsMsg = try await task.receive()
                let rawData: Data?
                switch wsMsg {
                case .string(let text): rawData = text.data(using: .utf8)
                case .data(let data): rawData = data
                @unknown default: rawData = nil
                }
                guard let rawData else { continue }
                struct Envelope: Decodable {
                    let type: String
                    let message: ChatMessageItem?
                    let messageId: Int?
                    private enum CodingKeys: String, CodingKey {
                        case type, message
                        case messageId = "message_id"
                    }
                }
                if let ev = try? decoder.decode(Envelope.self, from: rawData) {
                    if ev.type == "message", let item = ev.message {
                        appendMessageIfNeeded(item)
                    } else if ev.type == "delete", let mid = ev.messageId {
                        messages.removeAll { $0.id == mid }
                    }
                }
            } catch {
                break
            }
        }
    }

    private func startFallbackPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                guard !Task.isCancelled, let self else { break }
                let afterId = self.messages.last?.id
                let res = await APIService.shared.fetchCommunityMessages(
                    token: self.token,
                    hwid: self.hwid,
                    limit: 50,
                    afterId: afterId
                )
                if case .success(let resp) = res, !resp.messages.isEmpty {
                    for item in resp.messages {
                        self.appendMessageIfNeeded(item)
                    }
                }
            }
        }
    }
}

private struct ChatDisplayRow: Identifiable {
    let message: ChatMessageItem
    let isGroupStart: Bool
    let isGroupEnd: Bool
    let showDaySeparator: Bool

    var id: Int { message.id }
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

    @State private var selectedTab: CommunitySubTab = .chat
    @State private var showSearchBar: Bool = false
    @State private var searchQuery: String = ""
    @State private var draftMessage: String = ""
    @State private var showQuickStickers: Bool = false
    @State private var frameFilter: FrameFilterOption = .all
    @State private var previewFrame: TitleFrameInfo? = nil
    @State private var showAvatarSheet: Bool = false
    @State private var selectedAvatarPhoto: PhotosPickerItem? = nil

    @ScaledMetric(relativeTo: .headline) private var headerTitleSize: CGFloat = 19.5
    @ScaledMetric(relativeTo: .subheadline) private var chatBodySize: CGFloat = 14.5
    @ScaledMetric(relativeTo: .caption2) private var chatTimestampSize: CGFloat = 11
    @ScaledMetric(relativeTo: .subheadline) private var rowTitleSize: CGFloat = 14
    @ScaledMetric(relativeTo: .caption) private var frameDescSize: CGFloat = 12

    private var isDark: Bool { colorScheme == .dark }

    private var isVietnamese: Bool {
        language.locale.identifier.lowercased().hasPrefix("vi")
    }

    private var motionAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.82)
    }

    private var quickPhrases: [String] {
        if isVietnamese {
            return ["Bái kiến tiền bối 🙏", "Đa tạ đạo hữu ✨", "Độ kiếp thành công! 🔥", "Linh khí tràn đầy 🌿"]
        } else {
            return ["Greetings, senior 🙏", "Many thanks! ✨", "Breakthrough achieved! 🔥", "Pure jade aura 🌿"]
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            TotoroxTheme.pageBackground.ignoresSafeArea()

            // Dải sáng cực quang xanh ngọc dịu phía đầu màn hình — nối liền vibe với nút Aurora Chat
            ambientAuroraBackdrop

            VStack(spacing: 0) {
                communityHeader
                subTabBar

                if showSearchBar && selectedTab == .chat {
                    chatSearchBar
                }

                Group {
                    switch selectedTab {
                    case .chat:
                        chatBody
                    case .leaderboard:
                        leaderboardBody
                    case .frames:
                        framesBody
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .tint(TotoroxTheme.mintAccent)
        .totoroxCenteredOverlay(
            isPresented: previewFrame != nil,
            maxWidth: 360,
            onDismiss: { previewFrame = nil }
        ) {
            if let frame = previewFrame {
                framePreviewModal(for: frame)
            }
        }
        .sheet(isPresented: $showAvatarSheet) {
            customAvatarSheet
                .presentationDetents([.medium])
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
                        await vm.loadMessages(search: "")
                        await vm.loadLeaderboard()
                    }
                }
                await MainActor.run {
                    selectedAvatarPhoto = nil
                }
            }
        }
        .onAppear {
            vm.startRealtime()
            Task {
                await vm.loadLeaderboard()
                await vm.loadFrames()
            }
        }
        .onDisappear {
            vm.stopRealtime()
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

                if let equipped = vm.framesStatus?.equippedFrame {
                    Text("【\(equipped.name)】")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(XianxiaPalette.primaryColor(for: equipped))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            Button {
                TotoroxHaptics.lightTap()
                if selectedTab == .chat {
                    withAnimation(motionAnimation) {
                        showSearchBar.toggle()
                        if !showSearchBar && !searchQuery.isEmpty {
                            searchQuery = ""
                            Task { await vm.loadMessages(search: "") }
                        }
                    }
                } else if selectedTab == .leaderboard {
                    Task { await vm.loadLeaderboard() }
                } else {
                    Task { await vm.loadFrames() }
                }
            } label: {
                headerCircleIcon(
                    selectedTab == .chat ? "magnifyingglass" : "arrow.clockwise",
                    isHighlighted: selectedTab == .chat && showSearchBar
                )
            }
            .buttonStyle(.plain)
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

    private var chatSearchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(TotoroxTheme.mintAccent)

            TextField(
                "",
                text: $searchQuery,
                prompt: Text(language.text("community.chat.search_placeholder"))
                    .foregroundColor(TotoroxTheme.textSecondary)
            )
            .font(.system(size: 14))
            .foregroundStyle(TotoroxTheme.textPrimary)
            .tint(TotoroxTheme.mintAccent)
            .submitLabel(.search)
            .onSubmit {
                Task { await vm.loadMessages(search: searchQuery) }
            }

            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                    Task { await vm.loadMessages(search: "") }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(TotoroxTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(TotoroxTheme.mintAccent.opacity(0.28), lineWidth: 0.9)
        )
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    // MARK: - Tab 1: Phòng Chat (Đạo Đàn)

    private var chatBody: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    let rows = buildChatRows(from: vm.messages)

                    LazyVStack(spacing: 0) {
                        if vm.isLoadingMessages && rows.isEmpty {
                            centeredStatusState(
                                icon: nil,
                                message: nil,
                                isLoading: true
                            )
                            .padding(.top, 52)
                        } else if rows.isEmpty {
                            centeredStatusState(
                                icon: "bubble.left.and.bubble.right",
                                message: language.text("community.chat.empty"),
                                isLoading: false
                            )
                            .padding(.top, 60)
                        } else {
                            ForEach(rows) { row in
                                chatRow(for: row)
                                    .id(row.id)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 16)
                }
                .onChange(of: vm.messages.count) { _ in
                    if let last = vm.messages.last {
                        if reduceMotion {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        } else {
                            withAnimation(.easeOut(duration: 0.2)) {
                                proxy.scrollTo(last.id, anchor: .bottom)
                            }
                        }
                    }
                }
                .onAppear {
                    if let last = vm.messages.last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }

            if let err = vm.chatError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(TotoroxTheme.mintAccent)
                    Text(err)
                        .font(.system(size: 12.5))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
            }

            if showQuickStickers {
                quickStickerStrip
            }

            composerBar
        }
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

    private func buildChatRows(from messages: [ChatMessageItem]) -> [ChatDisplayRow] {
        guard !messages.isEmpty else { return [] }
        let calendar = Calendar.current

        return messages.indices.map { i in
            let current = messages[i]
            let prev = i > 0 ? messages[i - 1] : nil
            let next = i + 1 < messages.count ? messages[i + 1] : nil

            let showDaySeparator: Bool = {
                guard let prev, prev.createdAt > 0, current.createdAt > 0 else { return false }
                let prevDate = Date(timeIntervalSince1970: TimeInterval(prev.createdAt))
                let currDate = Date(timeIntervalSince1970: TimeInterval(current.createdAt))
                return !calendar.isDate(prevDate, inSameDayAs: currDate)
            }()

            let groupedWithPrev = prev.map { canGroupMessages($0, current, calendar: calendar) } ?? false
            let groupedWithNext = next.map { canGroupMessages(current, $0, calendar: calendar) } ?? false

            return ChatDisplayRow(
                message: current,
                isGroupStart: !groupedWithPrev,
                isGroupEnd: !groupedWithNext,
                showDaySeparator: showDaySeparator
            )
        }
    }

    private func canGroupMessages(
        _ first: ChatMessageItem,
        _ second: ChatMessageItem,
        calendar: Calendar
    ) -> Bool {
        guard first.userId == second.userId else { return false }
        guard first.createdAt > 0, second.createdAt > 0 else { return false }
        guard abs(second.createdAt - first.createdAt) <= 300 else { return false }
        let d1 = Date(timeIntervalSince1970: TimeInterval(first.createdAt))
        let d2 = Date(timeIntervalSince1970: TimeInterval(second.createdAt))
        return calendar.isDate(d1, inSameDayAs: d2)
    }

    private func hasHighTierAura(_ frame: TitleFrameInfo?) -> Bool {
        guard let frame else { return false }
        return frame.tier >= 3 || frame.isAnimated
    }

    @ViewBuilder
    private func chatRow(for row: ChatDisplayRow) -> some View {
        let msg = row.message
        let isMe = (msg.userId == license.currentUser?.id)
        let topSpacing: CGFloat = row.showDaySeparator ? 14 : (row.isGroupStart ? 12 : 3)

        VStack(spacing: 10) {
            if row.showDaySeparator && msg.createdAt > 0 {
                HStack(spacing: 10) {
                    Rectangle()
                        .fill(TotoroxTheme.dividerColor)
                        .frame(height: 0.8)

                    Text(CommunityFormatters.chatDay(from: msg.createdAt, language: language))
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .background(TotoroxTheme.cardBackground)
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(TotoroxTheme.mintAccent.opacity(0.22), lineWidth: 0.8)
                        )
                        .fixedSize()

                    Rectangle()
                        .fill(TotoroxTheme.dividerColor)
                        .frame(height: 0.8)
                }
                .frame(maxWidth: .infinity)
            }

            if isMe {
                myChatBubbleRow(row: row)
            } else {
                otherChatBubbleRow(row: row)
            }
        }
        .padding(.top, topSpacing)
    }

    private func myChatBubbleRow(row: ChatDisplayRow) -> some View {
        let msg = row.message
        let hasAura = hasHighTierAura(msg.frame)
        let auraColor = XianxiaPalette.primaryColor(for: msg.frame)
        let bubbleShape = AsymmetricBubbleShape(
            topLeading: 19,
            topTrailing: 19,
            bottomLeading: 19,
            bottomTrailing: row.isGroupEnd ? 4 : 10
        )

        return HStack {
            Spacer(minLength: 52)
            VStack(alignment: .trailing, spacing: 4) {
                if row.isGroupStart {
                    HStack(spacing: 6) {
                        if let frame = msg.frame {
                            TitleBadgePillView(frame: frame, compact: true, animate: true)
                        }
                        Text(msg.username)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                    }
                    .padding(.trailing, 4)
                }

                Text(msg.content)
                    .font(.system(size: chatBodySize))
                    .lineSpacing(3)
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        LinearGradient(
                            colors: [
                                (hasAura ? auraColor : TotoroxTheme.mintAccent).opacity(isDark ? 0.24 : 0.16),
                                TotoroxTheme.mintAccent.opacity(isDark ? 0.16 : 0.10)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .clipShape(bubbleShape)
                    .overlay(
                        bubbleShape.strokeBorder(
                            (hasAura ? auraColor : TotoroxTheme.mintAccent).opacity(hasAura ? 0.55 : 0.26),
                            lineWidth: hasAura ? 1.1 : 0.8
                        )
                    )
                    .shadow(
                        color: hasAura ? auraColor.opacity(isDark ? 0.22 : 0.14) : .clear,
                        radius: 6,
                        x: 0,
                        y: 2
                    )

                if row.isGroupEnd {
                    Text(formatChatTime(msg.createdAt, fallback: msg.createdAtVn))
                        .font(.system(size: chatTimestampSize))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                        .padding(.trailing, 6)
                }
            }
        }
    }

    private func otherChatBubbleRow(row: ChatDisplayRow) -> some View {
        let msg = row.message
        let hasAura = hasHighTierAura(msg.frame)
        let auraColor = XianxiaPalette.primaryColor(for: msg.frame)
        let bubbleShape = AsymmetricBubbleShape(
            topLeading: 19,
            topTrailing: 19,
            bottomLeading: row.isGroupEnd ? 4 : 10,
            bottomTrailing: 19
        )

        return VStack(alignment: .leading, spacing: 4) {
            if row.isGroupStart {
                HStack(spacing: 6) {
                    Text(msg.username)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                    if let frame = msg.frame {
                        TitleBadgePillView(frame: frame, compact: true, animate: true)
                    }
                }
                .padding(.leading, 56 + 4)
            }

            HStack(alignment: .bottom, spacing: 10) {
                if row.isGroupEnd {
                    TitleAvatarFrameView(
                        username: msg.username,
                        frame: msg.frame,
                        size: 36,
                        avatarUrl: msg.avatarUrl,
                        animate: true
                    )
                } else {
                    Color.clear
                        .frame(width: 46, height: 1)
                }

                Text(msg.content)
                    .font(.system(size: chatBodySize))
                    .lineSpacing(3)
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background {
                        ZStack {
                            TotoroxTheme.cardBackground
                            if hasAura {
                                LinearGradient(
                                    colors: [auraColor.opacity(isDark ? 0.12 : 0.06), .clear],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            }
                        }
                    }
                    .clipShape(bubbleShape)
                    .overlay(
                        bubbleShape.strokeBorder(
                            hasAura ? auraColor.opacity(isDark ? 0.55 : 0.42) : TotoroxTheme.cardBorderColor,
                            lineWidth: hasAura ? 1.1 : 0.8
                        )
                    )
                    .shadow(
                        color: hasAura ? auraColor.opacity(isDark ? 0.20 : 0.12) : TotoroxTheme.shadowColor,
                        radius: hasAura ? 6 : 3,
                        x: 0,
                        y: 2
                    )

                Spacer(minLength: 36)
            }

            if row.isGroupEnd {
                Text(formatChatTime(msg.createdAt, fallback: msg.createdAtVn))
                    .font(.system(size: chatTimestampSize))
                    .foregroundStyle(TotoroxTheme.textSecondary)
                    .padding(.leading, 56 + 6)
            }
        }
    }

    private var quickStickerStrip: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(quickPhrases, id: \.self) { phrase in
                        Button {
                            TotoroxHaptics.lightTap()
                            if draftMessage.isEmpty {
                                draftMessage = phrase
                            } else {
                                draftMessage += " " + phrase
                            }
                        } label: {
                            Text(phrase)
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(TotoroxTheme.textPrimary)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(TotoroxTheme.mintAccent.opacity(isDark ? 0.16 : 0.11))
                                .clipShape(Capsule())
                                .overlay(
                                    Capsule()
                                        .strokeBorder(TotoroxTheme.mintAccent.opacity(0.32), lineWidth: 0.8)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 9) {
                    ForEach(["👋", "🔥", "⚡", "🌿", "✨", "🏆", "💎", "🙏", "😂", "❤️"], id: \.self) { emoji in
                        Button {
                            TotoroxHaptics.lightTap()
                            draftMessage += emoji
                        } label: {
                            Text(emoji)
                                .font(.system(size: 19))
                                .padding(6)
                                .background(TotoroxTheme.searchBackground)
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        .padding(.vertical, 9)
        .background(TotoroxTheme.cardBackground)
        .overlay(alignment: .top) {
            Divider().overlay(TotoroxTheme.dividerColor)
        }
    }

    private var composerBar: some View {
        let canSend = !draftMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !vm.isSending
        let displayUser = license.username.isEmpty ? "T" : license.username
        let myUserId = license.currentUser?.id

        return HStack(spacing: 8) {
            Button {
                TotoroxHaptics.lightTap()
                showAvatarSheet = true
            } label: {
                ZStack(alignment: .bottomTrailing) {
                    TitleAvatarFrameView(
                        username: displayUser,
                        frame: vm.framesStatus?.equippedFrame,
                        size: 32,
                        showAuraHalo: false,
                        customImage: avatarStore.avatarImage(for: myUserId),
                        avatarUrl: license.currentUser?.avatarUrl,
                        animate: true
                    )

                    Circle()
                        .fill(TotoroxTheme.mintAccent)
                        .frame(width: 14, height: 14)
                        .overlay(
                            Image(systemName: "camera.fill")
                                .font(.system(size: 7.5, weight: .bold))
                                .foregroundStyle(.white)
                        )
                        .overlay(
                            Circle()
                                .strokeBorder(TotoroxTheme.cardBackground, lineWidth: 1.3)
                        )
                        .offset(x: 1, y: 1)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isVietnamese ? "Tùy chỉnh ảnh đại diện" : "Customize Avatar")

            HStack(spacing: 8) {
                TextField(
                    "",
                    text: $draftMessage,
                    prompt: Text(language.text("community.chat.input_placeholder"))
                        .foregroundColor(TotoroxTheme.textSecondary)
                )
                .font(.system(size: 14.5))
                .foregroundStyle(TotoroxTheme.textPrimary)
                .tint(TotoroxTheme.mintAccent)
                .submitLabel(.send)
                .onSubmit {
                    submitChatMessage()
                }

                Button {
                    TotoroxHaptics.lightTap()
                    withAnimation(motionAnimation) {
                        showQuickStickers.toggle()
                    }
                } label: {
                    Image(systemName: showQuickStickers ? "sparkles" : "face.smiling")
                        .font(.system(size: 18))
                        .foregroundStyle(
                            showQuickStickers ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary
                        )
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 40)
            .background(TotoroxTheme.searchBackground)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(TotoroxTheme.cardBorderColor, lineWidth: 0.8)
            )

            Button {
                submitChatMessage()
            } label: {
                ZStack {
                    if canSend || vm.isSending {
                        Circle()
                            .fill(XianxiaPalette.auroraGradient)
                            .frame(width: 38, height: 38)
                            .shadow(color: XianxiaPalette.emeraldMid.opacity(0.35), radius: 5, x: 0, y: 2)
                    } else {
                        Circle()
                            .fill(TotoroxTheme.disabledBackground)
                            .frame(width: 38, height: 38)
                    }

                    if vm.isSending {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle(tint: .white))
                            .scaleEffect(0.75)
                    } else {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(canSend ? .white : TotoroxTheme.disabledText)
                    }
                }
            }
            .disabled(!canSend)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            TotoroxTheme.cardBackground
                .ignoresSafeArea(edges: .bottom)
        )
        .overlay(alignment: .top) {
            Divider().overlay(TotoroxTheme.dividerColor)
        }
    }

    private func submitChatMessage() {
        let content = draftMessage
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !vm.isSending else { return }
        TotoroxHaptics.lightTap()
        draftMessage = ""
        showQuickStickers = false
        Task {
            let sent = await vm.sendMessage(text: content)
            if !sent && draftMessage.isEmpty {
                draftMessage = content
            }
        }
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
                    Text("【\(frame.name)】")
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(XianxiaPalette.primaryColor(for: frame))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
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

    // MARK: - Tab 3: Khung Danh Hiệu (Full-Width Effect Plate — Không Avatar, Không Tier)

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
                        LazyVStack(spacing: 14) {
                            ForEach(filteredFrames) { frame in
                                frameShowcaseCard(for: frame)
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

    private func frameShowcaseCard(for frame: TitleFrameInfo) -> some View {
        let unlocked = frame.isUnlocked ?? false
        let equipped = frame.isEquipped ?? false
        let frameAccent = XianxiaPalette.primaryColor(for: frame)
        let cardShape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let requirementText = frameRequirementDisplay(for: frame)

        return VStack(alignment: .leading, spacing: 10) {
            // TẦNG 1: Tên danh hiệu đúng 1 dòng full-width + hiệu ứng tràn viền (chạm vào để Thử)
            Button {
                TotoroxHaptics.lightTap()
                previewFrame = frame
            } label: {
                TitleNameEffectPlateView(
                    frame: frame,
                    isUnlocked: unlocked,
                    height: 56,
                    animate: true
                )
            }
            .buttonStyle(.plain)
            .zIndex(2)

            // TẦNG 2: Yêu cầu khai mở đầy đủ từ server (không nhầm giữa mốc nạp và lượt dùng)
            if !requirementText.isEmpty {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: unlocked ? "checkmark.seal.fill" : "lock.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(unlocked ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary)
                        .padding(.top, 1.5)

                    Text(requirementText)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(unlocked ? TotoroxTheme.textPrimary : TotoroxTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 2)
            }

            // TẦNG 3: Nhãn hiệu ứng bên trái + cụm nút Thử / Trang bị bên phải
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Image(systemName: frame.isAnimated ? "sparkles" : "seal")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text(
                        frame.isAnimated
                            ? (isVietnamese ? "Hiệu ứng động" : "Animated")
                            : (isVietnamese ? "Linh khung tĩnh" : "Static")
                    )
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(frame.isAnimated ? frameAccent : TotoroxTheme.textSecondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background((frame.isAnimated ? frameAccent : TotoroxTheme.textSecondary).opacity(isDark ? 0.14 : 0.09))
                .clipShape(Capsule())

                Spacer(minLength: 6)

                // Nút Xem thử (bung toàn bộ Avatar + Khung + Chat preview)
                Button {
                    TotoroxHaptics.lightTap()
                    previewFrame = frame
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "eye.fill")
                            .font(.system(size: 11, weight: .semibold))
                        Text(isVietnamese ? "Thử" : "Try")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(TotoroxTheme.searchBackground)
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(TotoroxTheme.cardBorderColor, lineWidth: 0.8)
                    )
                }
                .buttonStyle(.plain)

                framePrimaryActionButton(frame: frame, unlocked: unlocked, equipped: equipped)
            }
        }
        .padding(13)
        // Clip nền riêng thay vì clip toàn bộ VStack để hiệu ứng lửa/hào quang tràn viền không bị cắt!
        .background {
            ZStack {
                TotoroxTheme.activeCardBackground
                if equipped {
                    LinearGradient(
                        colors: [
                            frameAccent.opacity(isDark ? 0.16 : 0.09),
                            XianxiaPalette.imperialGold.opacity(isDark ? 0.08 : 0.04),
                            .clear
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                } else if unlocked {
                    LinearGradient(
                        colors: [frameAccent.opacity(isDark ? 0.07 : 0.03), .clear],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
            }
            .clipShape(cardShape)
        }
        .overlay(
            cardShape
                .strokeBorder(
                    equipped
                        ? LinearGradient(
                            colors: [XianxiaPalette.imperialGold, frameAccent],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        : LinearGradient(
                            colors: [
                                unlocked ? frameAccent.opacity(isDark ? 0.30 : 0.20) : TotoroxTheme.cardBorderColor,
                                TotoroxTheme.cardBorderColor
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                    lineWidth: equipped ? 1.4 : 0.9
                )
        )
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

    private func frameRequirementDisplay(for frame: TitleFrameInfo) -> String {
        let trimmed = frame.description.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }
        guard frame.unlockThreshold > 0 else { return "" }
        if isUsageBasedRequirement(frame) {
            return isVietnamese
                ? "Sử dụng dịch vụ đạt \(frame.unlockThreshold) \(language.text("community.frames.uses_unit"))"
                : "Reach \(frame.unlockThreshold) \(language.text("community.frames.uses_unit"))"
        }
        return isVietnamese
            ? "Đạt mốc tổng nạp \(formatVND(frame.unlockThreshold))"
            : "Reach total top-up \(formatVND(frame.unlockThreshold))"
    }

    // MARK: - Live Preview Modal (Bấm "Thử" hiển thị đầy đủ Avatar + Khung + Danh hiệu + Chat)

    private func framePreviewModal(for frame: TitleFrameInfo) -> some View {
        let unlocked = frame.isUnlocked ?? false
        let equipped = frame.isEquipped ?? false
        let accent = XianxiaPalette.primaryColor(for: frame)
        let displayUser = license.username.isEmpty ? "Totorox" : license.username
        let previewShape = AsymmetricBubbleShape(
            topLeading: 18,
            topTrailing: 18,
            bottomLeading: 4,
            bottomTrailing: 18
        )

        return VStack(spacing: 15) {
            // Hiển thị toàn bộ hiệu ứng danh hiệu + khung avatar lớn
            VStack(spacing: 12) {
                TitleAvatarFrameView(
                    username: displayUser,
                    frame: frame,
                    size: 64,
                    customImage: avatarStore.avatarImage(for: license.currentUser?.id),
                    avatarUrl: license.currentUser?.avatarUrl
                )

                TitleNameEffectPlateView(frame: frame, isUnlocked: true, height: 50)

                if !frameRequirementDisplay(for: frame).isEmpty {
                    Text(frameRequirementDisplay(for: frame))
                        .font(.system(size: 12.5))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.top, 4)

            // Xem trước thực tế khi nhắn tin trong Phòng Chat
            VStack(alignment: .leading, spacing: 8) {
                Text(isVietnamese ? "Hiển thị trong Phòng Chat" : "Chat Appearance Preview")
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(TotoroxTheme.textSecondary)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(displayUser)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(TotoroxTheme.textPrimary)
                        TitleBadgePillView(frame: frame, compact: true)
                    }
                    .padding(.leading, 50)

                    HStack(alignment: .bottom, spacing: 8) {
                        TitleAvatarFrameView(
                            username: displayUser,
                            frame: frame,
                            size: 34,
                            customImage: avatarStore.avatarImage(for: license.currentUser?.id),
                            avatarUrl: license.currentUser?.avatarUrl
                        )

                        Text(
                            isVietnamese
                                ? "Bái kiến các vị đạo hữu! Linh khí hôm nay thật dồi dào ✨"
                                : "Greetings everyone! Loving this new title aura ✨"
                        )
                        .font(.system(size: 13.5))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(
                            LinearGradient(
                                colors: [accent.opacity(isDark ? 0.18 : 0.10), TotoroxTheme.cardBackground],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .clipShape(previewShape)
                        .overlay(
                            previewShape.strokeBorder(accent.opacity(0.55), lineWidth: 1.1)
                        )
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(TotoroxTheme.searchBackground)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

            // Hành động dưới cùng
            HStack(spacing: 10) {
                Button {
                    TotoroxHaptics.lightTap()
                    previewFrame = nil
                } label: {
                    Text(language.text("common.close"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(TotoroxTheme.searchBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(.plain)

                if unlocked && !equipped {
                    Button {
                        TotoroxHaptics.lightTap()
                        let idToEquip = frame.id
                        previewFrame = nil
                        Task { await vm.equipFrame(idToEquip) }
                    } label: {
                        Text(language.text("community.frames.equip"))
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(XianxiaPalette.auroraGradient)
                            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    }
                    .buttonStyle(.plain)
                } else if !unlocked {
                    HStack(spacing: 4) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 12, weight: .bold))
                        Text(formattedThresholdBadge(for: frame))
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                    }
                    .foregroundStyle(XianxiaPalette.imperialGold)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(XianxiaPalette.imperialGoldSoft)
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
            }
        }
        .padding(18)
        .background(
            TotoroxTheme.cardBackground
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(accent.opacity(isDark ? 0.45 : 0.30), lineWidth: 1.1)
        )
        .shadow(color: Color.black.opacity(isDark ? 0.55 : 0.18), radius: 24, x: 0, y: 10)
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
                                    await vm.loadMessages(search: "")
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
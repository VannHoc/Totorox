import SwiftUI
import UIKit

private enum CommunitySubTab: Int, CaseIterable, Identifiable {
    case chat = 0
    case leaderboard = 1
    case frames = 2

    var id: Int { rawValue }

    func title(for language: AppLanguage) -> String {
        switch self {
        case .chat: return language.text("community.tab.chat")
        case .leaderboard: return language.text("community.tab.leaderboard")
        case .frames: return language.text("community.tab.frames")
        }
    }
}

/// Hình bong bóng chat bo góc bất đối xứng theo đúng thiết kế Figma (tương thích iOS 16.0+).
private struct AsymmetricBubbleShape: Shape {
    var topLeading: CGFloat
    var topTrailing: CGFloat
    var bottomLeading: CGFloat
    var bottomTrailing: CGFloat

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let tl = min(min(topLeading, w / 2), h / 2)
        let tr = min(min(topTrailing, w / 2), h / 2)
        let bl = min(min(bottomLeading, w / 2), h / 2)
        let br = min(min(bottomTrailing, w / 2), h / 2)

        var path = Path()
        path.move(to: CGPoint(x: rect.minX + tl, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - tr, y: rect.minY))
        path.addArc(
            center: CGPoint(x: rect.maxX - tr, y: rect.minY + tr),
            radius: tr,
            startAngle: .degrees(-90),
            endAngle: .degrees(0),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - br))
        path.addArc(
            center: CGPoint(x: rect.maxX - br, y: rect.maxY - br),
            radius: br,
            startAngle: .degrees(0),
            endAngle: .degrees(90),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: rect.minX + bl, y: rect.maxY))
        path.addArc(
            center: CGPoint(x: rect.minX + bl, y: rect.maxY - bl),
            radius: bl,
            startAngle: .degrees(90),
            endAngle: .degrees(180),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + tl))
        path.addArc(
            center: CGPoint(x: rect.minX + tl, y: rect.minY + tl),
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
            limit: 80,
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
            await loadFrames()
            await loadMessages(search: "")
        }
    }

    private func appendMessageIfNeeded(_ item: ChatMessageItem) {
        if !messages.contains(where: { $0.id == item.id }) {
            messages.append(item)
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

private struct EqualHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct FrameGridHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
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

    private static func dynamicColor(light: UIColor, dark: UIColor) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        })
    }

    private var pillBackground: Color {
        switch rank {
        case 1:
            return Self.dynamicColor(
                light: UIColor(red: 0.996, green: 0.953, blue: 0.780, alpha: 1.0),
                dark: UIColor(red: 0.255, green: 0.200, blue: 0.055, alpha: 1.0)
            )
        case 2:
            return Self.dynamicColor(
                light: UIColor(red: 0.933, green: 0.945, blue: 0.961, alpha: 1.0),
                dark: UIColor(red: 0.180, green: 0.208, blue: 0.251, alpha: 1.0)
            )
        case 3:
            return Self.dynamicColor(
                light: UIColor(red: 0.984, green: 0.925, blue: 0.867, alpha: 1.0),
                dark: UIColor(red: 0.251, green: 0.145, blue: 0.075, alpha: 1.0)
            )
        default:
            return TotoroxTheme.badgeBackground
        }
    }

    private var pillForeground: Color {
        switch rank {
        case 1:
            return Self.dynamicColor(
                light: UIColor(red: 0.706, green: 0.455, blue: 0.020, alpha: 1.0),
                dark: UIColor(red: 0.988, green: 0.788, blue: 0.263, alpha: 1.0)
            )
        case 2:
            return Self.dynamicColor(
                light: UIColor(red: 0.369, green: 0.416, blue: 0.486, alpha: 1.0),
                dark: UIColor(red: 0.796, green: 0.835, blue: 0.886, alpha: 1.0)
            )
        case 3:
            return Self.dynamicColor(
                light: UIColor(red: 0.678, green: 0.345, blue: 0.118, alpha: 1.0),
                dark: UIColor(red: 0.949, green: 0.635, blue: 0.376, alpha: 1.0)
            )
        default:
            return TotoroxTheme.badgeText
        }
    }

    var body: some View {
        Text("#\(rank)")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(pillForeground)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(pillBackground)
            .clipShape(Capsule())
    }
}

struct CommunityView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject private var license = LicenseManager.shared
    @StateObject private var vm = CommunityViewModel()

    @State private var selectedTab: CommunitySubTab = .chat
    @State private var showSearchBar: Bool = false
    @State private var searchQuery: String = ""
    @State private var draftMessage: String = ""
    @State private var showQuickStickers: Bool = false
    @State private var topThreeContentHeight: CGFloat = 0
    @State private var frameCardContentHeight: CGFloat = 0

    @ScaledMetric(relativeTo: .headline) private var headerTitleSize: CGFloat = 19.5
    @ScaledMetric(relativeTo: .subheadline) private var chatBodySize: CGFloat = 14.5
    @ScaledMetric(relativeTo: .caption2) private var chatTimestampSize: CGFloat = 11
    @ScaledMetric(relativeTo: .subheadline) private var rowTitleSize: CGFloat = 14
    @ScaledMetric(relativeTo: .caption) private var frameDescSize: CGFloat = 12.5

    private var motionAnimation: Animation? {
        reduceMotion ? nil : .easeInOut(duration: 0.2)
    }

    private var frameGridColumns: [GridItem] {
        let count = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        return Array(
            repeating: GridItem(.flexible(), spacing: 12, alignment: .top),
            count: count
        )
    }

    var body: some View {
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
        .background(TotoroxTheme.pageBackground.ignoresSafeArea())
        .tint(TotoroxTheme.mintAccent)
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
        .onChange(of: dynamicTypeSize) { _ in
            topThreeContentHeight = 0
            frameCardContentHeight = 0
        }
        .onChange(of: language) { _ in
            topThreeContentHeight = 0
            frameCardContentHeight = 0
        }
    }

    // MARK: - Header & Sub-tabs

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

            Text(language.text("community.title"))
                .font(.system(size: headerTitleSize, weight: .bold, design: .rounded))
                .foregroundStyle(TotoroxTheme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)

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
                        ? TotoroxTheme.mintAccent.opacity(0.14)
                        : TotoroxTheme.searchBackground
                )
                .frame(width: 36, height: 36)
            Image(systemName: systemName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(isHighlighted ? TotoroxTheme.mintAccent : TotoroxTheme.textPrimary)
        }
    }

    private var subTabBar: some View {
        HStack(spacing: 8) {
            ForEach(CommunitySubTab.allCases) { tab in
                let isSelected = (selectedTab == tab)
                Button {
                    TotoroxHaptics.lightTap()
                    withAnimation(motionAnimation) {
                        selectedTab = tab
                    }
                    if tab == .leaderboard {
                        Task { await vm.loadLeaderboard() }
                    } else if tab == .frames {
                        Task { await vm.loadFrames() }
                    }
                } label: {
                    Text(tab.title(for: language))
                        .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? .white : TotoroxTheme.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(isSelected ? TotoroxTheme.mintAccent : TotoroxTheme.searchBackground)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private var chatSearchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(TotoroxTheme.textSecondary)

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
        .background(TotoroxTheme.searchBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    // MARK: - Tab 1: Phòng Chat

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

    @ViewBuilder
    private func chatRow(for row: ChatDisplayRow) -> some View {
        let msg = row.message
        let isMe = (msg.userId == license.currentUser?.id)
        let topSpacing: CGFloat = row.showDaySeparator ? 14 : (row.isGroupStart ? 12 : 3)

        VStack(spacing: 10) {
            if row.showDaySeparator && msg.createdAt > 0 {
                Text(CommunityFormatters.chatDay(from: msg.createdAt, language: language))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(TotoroxTheme.textSecondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(TotoroxTheme.searchBackground)
                    .clipShape(Capsule())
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
        let bubbleShape = AsymmetricBubbleShape(
            topLeading: 20,
            topTrailing: 20,
            bottomLeading: 20,
            bottomTrailing: row.isGroupEnd ? 4 : 10
        )

        return HStack {
            Spacer(minLength: 56)
            VStack(alignment: .trailing, spacing: 4) {
                if row.isGroupStart {
                    HStack(spacing: 6) {
                        if let frame = msg.frame {
                            TitleBadgePillView(frame: frame, compact: true)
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
                    .background(TotoroxTheme.mintAccent.opacity(0.16))
                    .clipShape(bubbleShape)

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
        let bubbleShape = AsymmetricBubbleShape(
            topLeading: 20,
            topTrailing: 20,
            bottomLeading: row.isGroupEnd ? 4 : 10,
            bottomTrailing: 20
        )

        return VStack(alignment: .leading, spacing: 4) {
            if row.isGroupStart {
                HStack(spacing: 6) {
                    Text(msg.username)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                    if let frame = msg.frame {
                        TitleBadgePillView(frame: frame, compact: true)
                    }
                }
                .padding(.leading, 56 + 4)
            }

            HStack(alignment: .bottom, spacing: 10) {
                if row.isGroupEnd {
                    TitleAvatarFrameView(username: msg.username, frame: msg.frame, size: 36)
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
                    .background(TotoroxTheme.cardBackground)
                    .clipShape(bubbleShape)
                    .overlay(
                        bubbleShape.stroke(TotoroxTheme.cardBorderColor, lineWidth: 0.8)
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
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(["👋", "🔥", "❤️", "😂", "👍", "✨", "🎉", "💎", "🏆"], id: \.self) { emoji in
                    Button {
                        draftMessage += emoji
                    } label: {
                        Text(emoji)
                            .font(.system(size: 20))
                            .padding(6)
                            .background(TotoroxTheme.searchBackground)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .background(TotoroxTheme.cardBackground)
        .overlay(alignment: .top) {
            Divider().overlay(TotoroxTheme.dividerColor)
        }
    }

    private var composerBar: some View {
        let canSend = !draftMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !vm.isSending

        return HStack(spacing: 8) {
            Button {
                TotoroxHaptics.lightTap()
                withAnimation(motionAnimation) {
                    selectedTab = .frames
                }
                Task { await vm.loadFrames() }
            } label: {
                Image(systemName: "crown.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(TotoroxTheme.textSecondary)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)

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
                    Image(systemName: "face.smiling")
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

            Button {
                submitChatMessage()
            } label: {
                ZStack {
                    Circle()
                        .fill(
                            (canSend || vm.isSending)
                                ? TotoroxTheme.mintAccent
                                : TotoroxTheme.disabledBackground
                        )
                        .frame(width: 38, height: 38)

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

    // MARK: - Tab 2: BXH Nạp Tiền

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
                    let topThree = vm.leaderboardEntries.filter { $0.rank <= 3 }
                    let restEntries = vm.leaderboardEntries.filter { $0.rank > 3 }

                    if !topThree.isEmpty {
                        topThreeSection(topThree)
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
                        .totoroxCard(cornerRadius: 16, padding: 0)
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
                TitleAvatarFrameView(username: me.username, frame: me.frame, size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(me.isAnonymous ? me.maskedPreview : me.username)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(TotoroxTheme.textPrimary)
                            .lineLimit(1)
                        if let frame = me.frame {
                            TitleBadgePillView(frame: frame, compact: true)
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
            }

            Divider().overlay(TotoroxTheme.dividerColor)

            Toggle(isOn: Binding(
                get: { me.isAnonymous },
                set: { newValue in
                    Task { await vm.toggleAnonymous(newValue) }
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(language.text("community.leaderboard.hide_name_title"))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                    Text(language.text("community.leaderboard.hide_name_preview", me.maskedPreview))
                        .font(.system(size: 11.5))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                }
            }
            .tint(TotoroxTheme.mintAccent)
            .disabled(vm.isUpdatingPrivacy)
        }
        .totoroxCard()
    }

    @ViewBuilder
    private func topThreeSection(_ entries: [LeaderboardEntry]) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 10) {
                    ForEach(entries) { entry in
                        topThreeCard(for: entry)
                    }
                }
            } else {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(entries) { entry in
                        topThreeCard(for: entry)
                    }
                }
            }
        }
        .onPreferenceChange(EqualHeightPreferenceKey.self) { measured in
            if abs(topThreeContentHeight - measured) > 0.5 {
                topThreeContentHeight = measured
            }
        }
    }

    private func topThreeCard(for entry: LeaderboardEntry) -> some View {
        VStack(spacing: 8) {
            LeaderboardMedalBadge(rank: entry.rank)

            TitleAvatarFrameView(username: entry.displayName, frame: entry.frame, size: 38)

            Text(entry.displayName)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(TotoroxTheme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            Text(formatVND(entry.totalTopupVnd))
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundStyle(TotoroxTheme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: EqualHeightPreferenceKey.self,
                    value: proxy.size.height
                )
            }
        )
        .padding(.horizontal, 10)
        .padding(.vertical, 12)
        .frame(
            maxWidth: .infinity,
            minHeight: max(124, topThreeContentHeight + 24),
            alignment: .top
        )
        .background(entry.isMe ? TotoroxTheme.mintAccent.opacity(0.10) : Color.clear)
        .totoroxCard(cornerRadius: 16, padding: 0)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(entry.isMe ? TotoroxTheme.mintAccent : Color.clear, lineWidth: 1.2)
        )
    }

    private func leaderboardFlatRow(for entry: LeaderboardEntry) -> some View {
        HStack(spacing: 10) {
            Text("#\(entry.rank)")
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundStyle(TotoroxTheme.textSecondary)
                .frame(minWidth: 32, alignment: .leading)

            TitleAvatarFrameView(username: entry.displayName, frame: entry.frame, size: 34)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(entry.displayName)
                        .font(.system(size: rowTitleSize, weight: .semibold))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .lineLimit(1)
                    if let frame = entry.frame {
                        TitleBadgePillView(frame: frame, compact: true)
                    }
                }
                if entry.isMe {
                    Text(language.text("community.leaderboard.you_tag"))
                        .font(.system(size: 11, weight: .semibold))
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
        .background(entry.isMe ? TotoroxTheme.mintAccent.opacity(0.12) : Color.clear)
    }

    // MARK: - Tab 3: Khung Danh Hiệu

    private var framesBody: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                if let status = vm.framesStatus {
                    framesProgressHeader(status)

                    LazyVGrid(columns: frameGridColumns, spacing: 12) {
                        ForEach(status.frames) { frame in
                            frameGridCard(for: frame)
                        }
                    }
                    .onPreferenceChange(FrameGridHeightPreferenceKey.self) { measured in
                        if abs(frameCardContentHeight - measured) > 0.5 {
                            frameCardContentHeight = measured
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

    private func framesProgressHeader(_ status: TitleFramesResponse) -> some View {
        let total = max(1, status.frames.count)
        let unlockedCount = status.frames.filter { $0.isUnlocked ?? false }.count
        let progress = Double(unlockedCount) / Double(total)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                AppRowIcon(
                    systemName: "crown.fill",
                    tint: TotoroxTheme.mintAccent,
                    symbolSize: 16,
                    frameSize: 34
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text(language.text("community.frames.your_progress"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                    Text("\(formatVND(status.totalTopupVnd)) · \(status.usedCount) \(language.text("community.frames.uses_unit"))")
                        .font(.system(size: 14.5, weight: .bold))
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
                            .font(.system(size: 12, weight: .semibold))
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
                ProgressView(value: min(max(progress, 0.02), 1.0), total: 1.0)
                    .tint(TotoroxTheme.mintAccent)
            }
        }
        .totoroxCard()
    }

    private func frameGridCard(for frame: TitleFrameInfo) -> some View {
        let unlocked = frame.isUnlocked ?? false
        let equipped = frame.isEquipped ?? false

        return VStack(spacing: 8) {
            TitleAvatarFrameView(
                username: license.username.isEmpty ? "T" : license.username,
                frame: frame,
                size: 52
            )

            TitleBadgePillView(frame: frame, compact: false)

            Text("Tier \(frame.tier)")
                .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                .foregroundStyle(TotoroxTheme.textSecondary)

            if !frame.description.isEmpty {
                Text(frame.description)
                    .font(.system(size: frameDescSize))
                    .foregroundStyle(TotoroxTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 2)

            frameStatusFooter(frame: frame, unlocked: unlocked, equipped: equipped)
        }
        .background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: FrameGridHeightPreferenceKey.self,
                    value: proxy.size.height
                )
            }
        )
        .padding(14)
        .frame(
            maxWidth: .infinity,
            minHeight: max(184, frameCardContentHeight + 28),
            alignment: .top
        )
        .background(equipped ? TotoroxTheme.mintAccent.opacity(0.08) : Color.clear)
        .totoroxCard(cornerRadius: 16, padding: 0)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(equipped ? TotoroxTheme.mintAccent : Color.clear, lineWidth: 1.2)
        )
    }

    @ViewBuilder
    private func frameStatusFooter(frame: TitleFrameInfo, unlocked: Bool, equipped: Bool) -> some View {
        if equipped {
            TotoroxBadge(
                title: language.text("community.frames.equipped"),
                isAccent: true
            )
        } else if unlocked {
            Button {
                TotoroxHaptics.lightTap()
                Task { await vm.equipFrame(frame.id) }
            } label: {
                HStack(spacing: 4) {
                    if vm.isEquippingFrameId == frame.id {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle(tint: .white))
                            .scaleEffect(0.7)
                    }
                    Text(language.text("community.frames.equip"))
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(TotoroxTheme.mintAccent)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(vm.isEquippingFrameId != nil)
        } else {
            HStack(spacing: 4) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 11, weight: .semibold))
                if frame.unlockThreshold > 0 {
                    Text(formatVND(frame.unlockThreshold))
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .foregroundStyle(TotoroxTheme.textSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(TotoroxTheme.searchBackground)
            .clipShape(Capsule())
        }
    }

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

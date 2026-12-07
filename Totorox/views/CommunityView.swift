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

// MARK: - Cached Formatters & Chat Grouping Helpers

private enum CommunityFormatter {
    static let chatTime: DateFormatter = {
        let fmt = DateFormatter()
        fmt.dateFormat = "hh:mm a"
        return fmt
    }()

    static let vndNumber: NumberFormatter = {
        let fmt = NumberFormatter()
        fmt.numberStyle = .decimal
        fmt.groupingSeparator = "."
        return fmt
    }()

    private static let cacheLock = NSLock()
    private static var relativeDayFormatters: [String: DateFormatter] = [:]

    static func dayLabel(for date: Date, language: AppLanguage) -> String {
        let key = language.rawValue
        cacheLock.lock()
        defer { cacheLock.unlock() }
        let formatter: DateFormatter
        if let existing = relativeDayFormatters[key] {
            formatter = existing
        } else {
            let fmt = DateFormatter()
            fmt.locale = language.locale
            fmt.dateStyle = .medium
            fmt.timeStyle = .none
            fmt.doesRelativeDateFormatting = true
            relativeDayFormatters[key] = fmt
            formatter = fmt
        }
        return formatter.string(from: date)
    }
}

private struct CommunityChatRowModel: Identifiable {
    let message: ChatMessageItem
    let isFirstInGroup: Bool
    let isLastInGroup: Bool
    let dayDividerText: String?

    var id: Int { message.id }
}

private struct CommunityHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct CommunityView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.appLanguage) private var language
    @ObservedObject private var license = LicenseManager.shared
    @StateObject private var vm = CommunityViewModel()

    @State private var selectedTab: CommunitySubTab = .chat
    @State private var showSearchBar: Bool = false
    @State private var searchQuery: String = ""
    @State private var draftMessage: String = ""
    @State private var showQuickStickers: Bool = false
    @State private var topThreeRowHeight: CGFloat = 148
    @State private var frameTileHeight: CGFloat = 196
    @FocusState private var isSearchFocused: Bool
    @FocusState private var isComposerFocused: Bool

    private var isDark: Bool { colorScheme == .dark }
    private var motionAnimation: Animation? {
        reduceMotion ? nil : .easeOut(duration: NeoStyle.pressDuration)
    }

    private var renderedChatRows: [CommunityChatRowModel] {
        Self.buildChatRows(from: vm.messages, language: language)
    }

    private var topThreeEntries: [LeaderboardEntry] {
        Array(vm.leaderboardEntries.prefix(3))
    }

    private var lowerRankEntries: [LeaderboardEntry] {
        Array(vm.leaderboardEntries.dropFirst(3))
    }

    private var frameGridColumns: [GridItem] {
        let count = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        return Array(
            repeating: GridItem(.flexible(), spacing: NeoStyle.gridSpacing, alignment: .top),
            count: count
        )
    }

    private var topThreeColumns: [GridItem] {
        let count = dynamicTypeSize.isAccessibilitySize ? 1 : max(1, min(3, topThreeEntries.count))
        return Array(
            repeating: GridItem(.flexible(), spacing: 10, alignment: .top),
            count: count
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            neoHeader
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
        .tint(NeoStyle.accent)
        .onChange(of: selectedTab) { newTab in
            if newTab == .leaderboard {
                Task { await vm.loadLeaderboard() }
            } else if newTab == .frames {
                Task { await vm.loadFrames() }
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

    // MARK: - Neo Header

    private var neoHeader: some View {
        HStack(spacing: 12) {
            Button {
                TotoroxHaptics.lightTap()
                dismiss()
            } label: {
                Image(systemName: "arrow.left")
                    .font(.body.weight(.bold))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .frame(width: 38, height: 38)
            }
            .buttonStyle(NeoPressStyle(density: .compact, padding: 0))

            Spacer(minLength: 8)

            Text(language.text("community.title"))
                .font(.title3.weight(.bold))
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
                Image(systemName: selectedTab == .chat ? "magnifyingglass" : "arrow.clockwise")
                    .font(.body.weight(.bold))
                    .foregroundStyle(
                        (selectedTab == .chat && showSearchBar)
                            ? NeoStyle.accentForeground(for: colorScheme)
                            : TotoroxTheme.textPrimary
                    )
                    .frame(width: 38, height: 38)
            }
            .buttonStyle(
                NeoPressStyle(
                    background: (selectedTab == .chat && showSearchBar) ? NeoStyle.accent : TotoroxTheme.cardBackground,
                    density: .compact,
                    padding: 0
                )
            )
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 10)
    }

    private var subTabBar: some View {
        NeoSegmentedControl(
            items: CommunitySubTab.allCases,
            selection: $selectedTab,
            title: { $0.title(for: language) },
            accentColor: NeoStyle.accent,
            density: .compact
        )
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private var chatSearchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(isSearchFocused ? NeoStyle.accent : TotoroxTheme.textSecondary)
                .accessibilityHidden(true)

            TextField(
                "",
                text: $searchQuery,
                prompt: Text(language.text("community.chat.search_placeholder"))
                    .foregroundColor(TotoroxTheme.textSecondary)
            )
            .font(.subheadline)
            .foregroundStyle(TotoroxTheme.textPrimary)
            .focused($isSearchFocused)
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
                        .font(.subheadline)
                        .foregroundStyle(TotoroxTheme.textSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(TotoroxTheme.searchBackground)
        .clipShape(RoundedRectangle(cornerRadius: NeoStyle.cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: NeoStyle.cornerRadius, style: .continuous)
                .strokeBorder(
                    isSearchFocused ? NeoStyle.accent : NeoStyle.borderColor,
                    lineWidth: NeoStyle.borderWidth
                )
        )
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .animation(motionAnimation, value: isSearchFocused)
    }

    // MARK: - Tab 1: Phòng Chat

    private var chatBody: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 0) {
                        if vm.isLoadingMessages && vm.messages.isEmpty {
                            ProgressView()
                                .padding(.top, 48)
                        } else if vm.messages.isEmpty {
                            emptyStateCard(
                                icon: "bubble.left.and.bubble.right.fill",
                                message: language.text("community.chat.empty")
                            )
                            .padding(.top, 36)
                        } else {
                            ForEach(renderedChatRows) { row in
                                chatRow(for: row)
                                    .id(row.id)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 14)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: vm.messages.count) { _ in
                    if let last = vm.messages.last {
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
                .onAppear {
                    if let last = vm.messages.last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }

            if let err = vm.chatError, !err.isEmpty {
                errorBanner(err)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }

            if showQuickStickers {
                quickStickerStrip
            }

            neoComposerBar
        }
    }

    @ViewBuilder
    private func chatRow(for row: CommunityChatRowModel) -> some View {
        let msg = row.message
        let isMe = (msg.userId == license.currentUser?.id)
        let bubbleShape = AsymmetricBubbleShape(
            topLeading: 18,
            topTrailing: 18,
            bottomLeading: (!isMe && row.isLastInGroup) ? 4 : 18,
            bottomTrailing: (isMe && row.isLastInGroup) ? 4 : 18
        )
        let topSpacing: CGFloat = row.dayDividerText != nil ? 14 : (row.isFirstInGroup ? 12 : 4)

        VStack(spacing: 8) {
            if let dayLabel = row.dayDividerText {
                daySeparator(dayLabel)
            }

            if isMe {
                HStack {
                    Spacer(minLength: 56)

                    VStack(alignment: .trailing, spacing: 4) {
                        if row.isFirstInGroup {
                            HStack(spacing: 6) {
                                if let frame = msg.frame {
                                    TitleBadgePillView(frame: frame, compact: true)
                                }
                                Text(msg.username)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(TotoroxTheme.textSecondary)
                            }
                            .padding(.trailing, 4)
                        }

                        Text(msg.content)
                            .font(.subheadline)
                            .lineSpacing(3)
                            .foregroundStyle(TotoroxTheme.textPrimary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(NeoStyle.accent.opacity(0.18))
                            .clipShape(bubbleShape)
                            .overlay(
                                bubbleShape.strokeBorder(NeoStyle.borderColor, lineWidth: 1.5)
                            )

                        if row.isLastInGroup {
                            Text(formatChatTime(msg.createdAt, fallback: msg.createdAtVn))
                                .font(.caption2)
                                .foregroundStyle(TotoroxTheme.textSecondary)
                                .padding(.trailing, 6)
                        }
                    }
                }
            } else {
                HStack(alignment: .bottom, spacing: 10) {
                    if row.isLastInGroup {
                        TitleAvatarFrameView(username: msg.username, frame: msg.frame, size: 40)
                    } else {
                        Color.clear
                            .frame(width: 50, height: 1)
                            .accessibilityHidden(true)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        if row.isFirstInGroup {
                            HStack(spacing: 6) {
                                Text(msg.username)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(TotoroxTheme.textPrimary)
                                if let frame = msg.frame {
                                    TitleBadgePillView(frame: frame, compact: true)
                                }
                            }
                            .padding(.leading, 4)
                        }

                        Text(msg.content)
                            .font(.subheadline)
                            .lineSpacing(3)
                            .foregroundStyle(TotoroxTheme.textPrimary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(TotoroxTheme.cardBackground)
                            .clipShape(bubbleShape)
                            .overlay(
                                bubbleShape.strokeBorder(NeoStyle.borderColor, lineWidth: 1.5)
                            )

                        if row.isLastInGroup {
                            Text(formatChatTime(msg.createdAt, fallback: msg.createdAtVn))
                                .font(.caption2)
                                .foregroundStyle(TotoroxTheme.textSecondary)
                                .padding(.leading, 6)
                        }
                    }

                    Spacer(minLength: 36)
                }
            }
        }
        .padding(.top, topSpacing)
    }

    private func daySeparator(_ label: String) -> some View {
        HStack(spacing: 10) {
            Rectangle()
                .fill(TotoroxTheme.dividerColor)
                .frame(height: 1)

            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(TotoroxTheme.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(TotoroxTheme.searchBackground)
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(TotoroxTheme.dividerColor, lineWidth: 1)
                )

            Rectangle()
                .fill(TotoroxTheme.dividerColor)
                .frame(height: 1)
        }
        .padding(.vertical, 2)
    }

    private func emptyStateCard(icon: String, message: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.title2.weight(.semibold))
                .foregroundStyle(NeoStyle.accent)
                .accessibilityHidden(true)

            Text(message)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(TotoroxTheme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .neoCard(
            background: TotoroxTheme.cardBackground,
            density: .compact,
            padding: 20,
            expandWidth: true
        )
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Color.red)
            Text(message)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.red)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.red.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: NeoStyle.innerCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: NeoStyle.innerCornerRadius, style: .continuous)
                .strokeBorder(Color.red, lineWidth: 1.5)
        )
    }

    private var quickStickerStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(["👋", "🔥", "❤️", "😂", "👍", "✨", "🎉", "💎", "🏆"], id: \.self) { emoji in
                    Button {
                        draftMessage += emoji
                    } label: {
                        Text(emoji)
                            .font(.title3)
                            .frame(width: 38, height: 38)
                            .background(TotoroxTheme.searchBackground)
                            .clipShape(Circle())
                            .overlay(
                                Circle()
                                    .strokeBorder(NeoStyle.borderColor, lineWidth: 1.5)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .background(TotoroxTheme.cardBackground)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(TotoroxTheme.dividerColor)
                .frame(height: 1)
        }
    }

    private var neoComposerBar: some View {
        let canSend = !draftMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !vm.isSending
        let sendForeground = canSend
            ? NeoStyle.accentForeground(for: colorScheme)
            : TotoroxTheme.disabledText

        return HStack(spacing: 10) {
            Button {
                TotoroxHaptics.lightTap()
                withAnimation(motionAnimation) {
                    selectedTab = .frames
                }
                Task { await vm.loadFrames() }
            } label: {
                Image(systemName: "crown.fill")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(TotoroxTheme.textSecondary)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)

            HStack(spacing: 8) {
                TextField(
                    "",
                    text: $draftMessage,
                    prompt: Text(language.text("community.chat.input_placeholder"))
                        .foregroundColor(TotoroxTheme.textSecondary)
                )
                .font(.subheadline)
                .foregroundStyle(TotoroxTheme.textPrimary)
                .tint(NeoStyle.accent)
                .focused($isComposerFocused)
                .submitLabel(.send)
                .onSubmit {
                    submitChatMessage()
                }

                Button {
                    withAnimation(motionAnimation) {
                        showQuickStickers.toggle()
                    }
                } label: {
                    Image(systemName: "face.smiling")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(showQuickStickers ? NeoStyle.accent : TotoroxTheme.textSecondary)
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
            }
            .padding(.leading, 14)
            .padding(.trailing, 8)
            .frame(height: 42)
            .background(TotoroxTheme.searchBackground)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(
                        isComposerFocused ? NeoStyle.accent : NeoStyle.borderColor,
                        lineWidth: NeoStyle.borderWidth
                    )
            )
            .animation(motionAnimation, value: isComposerFocused)

            Button {
                submitChatMessage()
            } label: {
                Group {
                    if vm.isSending {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .tint(NeoStyle.accentForeground(for: colorScheme))
                            .scaleEffect(0.82)
                    } else {
                        Image(systemName: "paperplane.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(sendForeground)
                    }
                }
                .frame(width: 42, height: 42)
            }
            .buttonStyle(
                NeoPressStyle(
                    background: (canSend || vm.isSending) ? NeoStyle.accent : TotoroxTheme.disabledBackground,
                    borderColor: (canSend || vm.isSending) ? NeoStyle.borderColor : TotoroxTheme.disabledText,
                    density: .compact,
                    showShadow: canSend || vm.isSending,
                    padding: 0
                )
            )
            .disabled(!canSend)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            TotoroxTheme.cardBackground
                .ignoresSafeArea(edges: .bottom)
        )
        .overlay(alignment: .top) {
            Rectangle()
                .fill(NeoStyle.borderColor)
                .frame(height: NeoStyle.borderWidth)
        }
    }

    private func submitChatMessage() {
        let content = draftMessage
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !vm.isSending else { return }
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
            VStack(spacing: 16) {
                if let me = vm.leaderboardMe {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            TitleAvatarFrameView(username: me.username, frame: me.frame, size: 42)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(me.isAnonymous ? me.maskedPreview : me.username)
                                        .font(.subheadline.weight(.bold))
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
                                .font(.caption)
                                .foregroundStyle(TotoroxTheme.textSecondary)
                            }
                            Spacer()
                        }

                        Rectangle()
                            .fill(TotoroxTheme.dividerColor)
                            .frame(height: 1)

                        Toggle(isOn: Binding(
                            get: { me.isAnonymous },
                            set: { newValue in
                                Task { await vm.toggleAnonymous(newValue) }
                            }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(language.text("community.leaderboard.hide_name_title"))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(TotoroxTheme.textPrimary)
                                Text(language.text("community.leaderboard.hide_name_preview", me.maskedPreview))
                                    .font(.caption)
                                    .foregroundStyle(TotoroxTheme.textSecondary)
                            }
                        }
                        .tint(NeoStyle.accent)
                        .disabled(vm.isUpdatingPrivacy)
                    }
                    .neoCard(
                        background: TotoroxTheme.cardBackground,
                        density: .regular,
                        padding: NeoStyle.cardPadding,
                        expandWidth: true,
                        alignment: .leading
                    )
                }

                if vm.isLoadingLeaderboard && vm.leaderboardEntries.isEmpty {
                    ProgressView().padding(.top, 30)
                } else if vm.leaderboardEntries.isEmpty {
                    emptyStateCard(
                        icon: "trophy.fill",
                        message: language.text("community.leaderboard.empty")
                    )
                    .padding(.top, 12)
                } else {
                    if !topThreeEntries.isEmpty {
                        LazyVGrid(columns: topThreeColumns, spacing: 10) {
                            ForEach(topThreeEntries) { entry in
                                leaderboardPodiumTile(entry)
                            }
                        }
                        .onPreferenceChange(CommunityHeightPreferenceKey.self) { measured in
                            let target = max(148, measured)
                            if abs(topThreeRowHeight - target) > 0.5 {
                                topThreeRowHeight = target
                            }
                        }
                    }

                    if !lowerRankEntries.isEmpty {
                        VStack(spacing: 8) {
                            ForEach(lowerRankEntries) { entry in
                                leaderboardListRow(entry)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    private func leaderboardPodiumTile(_ entry: LeaderboardEntry) -> some View {
        let medal = medalColor(for: entry.rank)
        let cardShape = RoundedRectangle(cornerRadius: NeoStyle.cornerRadius, style: .continuous)
        let isMe = entry.isMe

        return VStack(spacing: 8) {
            Text("#\(entry.rank)")
                .font(.system(.caption, design: .monospaced).weight(.heavy))
                .foregroundStyle(medal)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(medal.opacity(0.16), in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(medal, lineWidth: 1.5)
                )

            TitleAvatarFrameView(username: entry.displayName, frame: entry.frame, size: 42)

            VStack(spacing: 3) {
                Text(entry.displayName)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)

                if isMe {
                    Text(language.text("community.leaderboard.you_tag"))
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(NeoStyle.accentForeground(for: colorScheme))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(NeoStyle.accent, in: Capsule())
                }
            }

            Spacer(minLength: 0)

            Text(formatVND(entry.totalTopupVnd))
                .font(.system(.caption, design: .monospaced).weight(.bold))
                .foregroundStyle(medal)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: CommunityHeightPreferenceKey.self,
                    value: proxy.size.height
                )
            }
        )
        .frame(maxWidth: .infinity, minHeight: topThreeRowHeight, maxHeight: .infinity, alignment: .top)
        .background(
            ZStack {
                TotoroxTheme.cardBackground
                if isMe {
                    NeoStyle.accent.opacity(0.14)
                }
            }
        )
        .clipShape(cardShape)
        .overlay(
            cardShape.strokeBorder(isMe ? NeoStyle.accent : medal, lineWidth: NeoStyle.borderWidth)
        )
        .background(
            cardShape
                .fill(isMe ? NeoStyle.accent : NeoStyle.shadowColor)
                .offset(x: NeoStyle.compactShadowOffset, y: NeoStyle.compactShadowOffset)
        )
    }

    private func leaderboardListRow(_ entry: LeaderboardEntry) -> some View {
        let rowShape = RoundedRectangle(cornerRadius: NeoStyle.cornerRadius, style: .continuous)

        return HStack(spacing: 10) {
            Text("#\(entry.rank)")
                .font(.system(.caption, design: .monospaced).weight(.heavy))
                .foregroundStyle(entry.isMe ? NeoStyle.accent : TotoroxTheme.textSecondary)
                .frame(minWidth: 32, alignment: .leading)

            TitleAvatarFrameView(username: entry.displayName, frame: entry.frame, size: 36)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(entry.displayName)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .lineLimit(1)
                    if let frame = entry.frame {
                        TitleBadgePillView(frame: frame, compact: true)
                    }
                }
                if entry.isMe {
                    Text(language.text("community.leaderboard.you_tag"))
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(NeoStyle.accent)
                }
            }

            Spacer(minLength: 8)

            Text(formatVND(entry.totalTopupVnd))
                .font(.system(.caption, design: .monospaced).weight(.bold))
                .foregroundStyle(TotoroxTheme.textPrimary)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            ZStack {
                TotoroxTheme.cardBackground
                if entry.isMe {
                    NeoStyle.accent.opacity(0.14)
                }
            }
        )
        .clipShape(rowShape)
        .overlay(
            rowShape.strokeBorder(
                entry.isMe ? NeoStyle.accent : TotoroxTheme.textPrimary.opacity(0.22),
                lineWidth: entry.isMe ? NeoStyle.borderWidth : 1
            )
        )
    }

    private func medalColor(for rank: Int) -> Color {
        switch rank {
        case 1:
            return isDark ? Color(red: 0.98, green: 0.78, blue: 0.24) : Color(red: 0.72, green: 0.49, blue: 0.02)
        case 2:
            return isDark ? Color(red: 0.80, green: 0.84, blue: 0.90) : Color(red: 0.38, green: 0.44, blue: 0.52)
        case 3:
            return isDark ? Color(red: 0.94, green: 0.58, blue: 0.28) : Color(red: 0.67, green: 0.34, blue: 0.08)
        default:
            return TotoroxTheme.textSecondary
        }
    }

    // MARK: - Tab 3: Khung Danh Hiệu

    private var framesBody: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                if let status = vm.framesStatus {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(language.text("community.frames.your_progress"))
                                .font(.caption.weight(.bold))
                                .foregroundStyle(TotoroxTheme.textSecondary)
                            Text("\(formatVND(status.totalTopupVnd)) · \(status.usedCount) \(language.text("community.frames.uses_unit"))")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(TotoroxTheme.textPrimary)
                        }
                        Spacer()
                        if status.equippedFrame != nil {
                            Button {
                                Task { await vm.equipFrame(nil) }
                            } label: {
                                Text(language.text("community.frames.unequip"))
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(Color.red)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color.red.opacity(0.10), in: Capsule())
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(Color.red, lineWidth: 1.5)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .neoCard(
                        background: TotoroxTheme.cardBackground,
                        density: .regular,
                        padding: NeoStyle.cardPadding,
                        expandWidth: true,
                        alignment: .leading
                    )

                    LazyVGrid(columns: frameGridColumns, spacing: NeoStyle.gridSpacing) {
                        ForEach(status.frames) { frame in
                            frameGridCard(for: frame)
                        }
                    }
                    .onPreferenceChange(CommunityHeightPreferenceKey.self) { measured in
                        let target = max(196, measured)
                        if abs(frameTileHeight - target) > 0.5 {
                            frameTileHeight = target
                        }
                    }
                } else if vm.isLoadingFrames {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    private func frameGridCard(for frame: TitleFrameInfo) -> some View {
        let unlocked = frame.isUnlocked ?? false
        let equipped = frame.isEquipped ?? false
        let cardShape = RoundedRectangle(cornerRadius: NeoStyle.cornerRadius, style: .continuous)

        return VStack(spacing: 10) {
            TitleAvatarFrameView(
                username: license.username.isEmpty ? "T" : license.username,
                frame: frame,
                size: 52
            )

            VStack(spacing: 4) {
                TitleBadgePillView(frame: frame, compact: false)

                Text("Tier \(frame.tier)")
                    .font(.system(.caption2, design: .monospaced).weight(.bold))
                    .foregroundStyle(unlocked ? TotoroxTheme.textPrimary : TotoroxTheme.textSecondary)
            }

            if !frame.description.isEmpty {
                Text(frame.description)
                    .font(.caption)
                    .foregroundStyle(TotoroxTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 2)

            frameStatusFooter(for: frame, unlocked: unlocked, equipped: equipped)
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: CommunityHeightPreferenceKey.self,
                    value: proxy.size.height
                )
            }
        )
        .frame(maxWidth: .infinity, minHeight: frameTileHeight, maxHeight: .infinity, alignment: .top)
        .background(
            ZStack {
                unlocked ? TotoroxTheme.cardBackground : TotoroxTheme.searchBackground
                if equipped {
                    NeoStyle.accent.opacity(0.14)
                }
            }
        )
        .clipShape(cardShape)
        .overlay {
            if unlocked {
                cardShape.strokeBorder(
                    equipped ? NeoStyle.accent : NeoStyle.borderColor,
                    lineWidth: NeoStyle.borderWidth
                )
            } else {
                cardShape.strokeBorder(
                    TotoroxTheme.textSecondary.opacity(0.75),
                    style: StrokeStyle(lineWidth: 1.8, dash: [6, 4])
                )
            }
        }
        .background {
            if unlocked {
                cardShape
                    .fill(equipped ? NeoStyle.accent : NeoStyle.shadowColor)
                    .offset(x: NeoStyle.compactShadowOffset, y: NeoStyle.compactShadowOffset)
            }
        }
    }

    @ViewBuilder
    private func frameStatusFooter(for frame: TitleFrameInfo, unlocked: Bool, equipped: Bool) -> some View {
        if equipped {
            HStack(spacing: 5) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(NeoStyle.accent)
                Text(language.text("community.frames.equipped"))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(NeoStyle.accent.opacity(0.18), in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(NeoStyle.accent, lineWidth: 1.5)
            )
        } else if unlocked {
            Button {
                Task { await vm.equipFrame(frame.id) }
            } label: {
                Text(language.text("community.frames.equip"))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(NeoStyle.accentForeground(for: colorScheme))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(
                NeoPressStyle(
                    background: NeoStyle.accent,
                    density: .compact,
                    padding: 8,
                    expandWidth: true
                )
            )
            .disabled(vm.isEquippingFrameId != nil)
        } else {
            HStack(spacing: 5) {
                Image(systemName: "lock.fill")
                    .font(.caption.weight(.bold))
                Text("Tier \(frame.tier)")
                    .font(.system(.caption, design: .monospaced).weight(.bold))
                    .lineLimit(1)
            }
            .foregroundStyle(TotoroxTheme.textSecondary)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(TotoroxTheme.cardBackground, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(
                        TotoroxTheme.textSecondary.opacity(0.75),
                        style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])
                    )
            )
        }
    }

    private static func buildChatRows(
        from messages: [ChatMessageItem],
        language: AppLanguage
    ) -> [CommunityChatRowModel] {
        guard !messages.isEmpty else { return [] }
        let calendar = Calendar.current

        return messages.indices.map { idx in
            let current = messages[idx]
            let prev = idx > 0 ? messages[idx - 1] : nil
            let next = idx + 1 < messages.count ? messages[idx + 1] : nil

            let first = prev.map { !canGroup($0, current, calendar: calendar) } ?? true
            let last = next.map { !canGroup(current, $0, calendar: calendar) } ?? true

            var dividerText: String? = nil
            if current.createdAt > 0 {
                let currentDate = Date(timeIntervalSince1970: TimeInterval(current.createdAt))
                if let prev, prev.createdAt > 0 {
                    let prevDate = Date(timeIntervalSince1970: TimeInterval(prev.createdAt))
                    if !calendar.isDate(prevDate, inSameDayAs: currentDate) {
                        dividerText = CommunityFormatter.dayLabel(for: currentDate, language: language)
                    }
                } else if idx == 0 {
                    dividerText = CommunityFormatter.dayLabel(for: currentDate, language: language)
                }
            }

            return CommunityChatRowModel(
                message: current,
                isFirstInGroup: first,
                isLastInGroup: last,
                dayDividerText: dividerText
            )
        }
    }

    private static func canGroup(
        _ earlier: ChatMessageItem,
        _ later: ChatMessageItem,
        calendar: Calendar
    ) -> Bool {
        guard earlier.userId == later.userId,
              earlier.createdAt > 0,
              later.createdAt > 0 else {
            return false
        }
        let delta = later.createdAt - earlier.createdAt
        guard delta >= 0 && delta <= 300 else { return false }
        let d1 = Date(timeIntervalSince1970: TimeInterval(earlier.createdAt))
        let d2 = Date(timeIntervalSince1970: TimeInterval(later.createdAt))
        return calendar.isDate(d1, inSameDayAs: d2)
    }

    private func formatChatTime(_ ts: Int, fallback: String) -> String {
        guard ts > 0 else { return fallback }
        let date = Date(timeIntervalSince1970: TimeInterval(ts))
        return CommunityFormatter.chatTime.string(from: date)
    }

    private func formatVND(_ amount: Int) -> String {
        let num = CommunityFormatter.vndNumber.string(from: NSNumber(value: amount)) ?? "\(amount)"
        return "\(num)đ"
    }
}

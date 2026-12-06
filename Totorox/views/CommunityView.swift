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

struct CommunityView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appLanguage) private var language
    @ObservedObject private var license = LicenseManager.shared
    @StateObject private var vm = CommunityViewModel()

    @State private var selectedTab: CommunitySubTab = .chat
    @State private var showSearchBar: Bool = false
    @State private var searchQuery: String = ""
    @State private var draftMessage: String = ""
    @State private var showQuickStickers: Bool = false

    private var isDark: Bool { colorScheme == .dark }

    // Figma color tokens (701:3835 Light & 701:4050 Dark)
    private var canvasBg: Color {
        isDark ? Color(hexString: "#202020") : Color(hexString: "#FFFFFF")
    }
    private var primaryInk: Color {
        isDark ? Color(hexString: "#FEFEFE") : Color(hexString: "#000000")
    }
    private var secondaryInk: Color {
        isDark ? Color(hexString: "#DADADA") : Color(hexString: "#757575")
    }
    private var otherBubbleBg: Color {
        isDark ? Color(hexString: "#434343") : Color(hexString: "#F5F5F5")
    }
    private var otherBubbleText: Color {
        isDark ? Color(hexString: "#FEFEFE") : Color(hexString: "#000000")
    }
    private var myBubbleBg: Color {
        isDark ? Color(hexString: "#490517") : Color(hexString: "#FFECEF")
    }
    private var myBubbleText: Color {
        isDark ? Color(hexString: "#FEFEFE") : Color(hexString: "#DF1525")
    }
    private var composerSurfaceBg: Color {
        isDark ? Color(hexString: "#434343") : Color(hexString: "#FFFFFF")
    }
    private var composerPillBg: Color {
        isDark ? Color(hexString: "#202020") : Color(hexString: "#F5F5F5")
    }

    var body: some View {
        VStack(spacing: 0) {
            figmaHeader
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
        .background(canvasBg.ignoresSafeArea())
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

    // MARK: - Figma Header

    private var figmaHeader: some View {
        HStack {
            Button {
                TotoroxHaptics.lightTap()
                dismiss()
            } label: {
                Image(systemName: "arrow.left")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(primaryInk)
                    .frame(width: 40, height: 40, alignment: .leading)
            }
            .buttonStyle(.plain)

            Spacer()

            Text(language.text("community.title"))
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(primaryInk)

            Spacer()

            Button {
                TotoroxHaptics.lightTap()
                if selectedTab == .chat {
                    withAnimation(.easeInOut(duration: 0.2)) {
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
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(primaryInk)
                    .frame(width: 40, height: 40, alignment: .trailing)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 10)
    }

    private var subTabBar: some View {
        HStack(spacing: 8) {
            ForEach(CommunitySubTab.allCases) { tab in
                let isSelected = (selectedTab == tab)
                Button {
                    TotoroxHaptics.lightTap()
                    withAnimation(.easeInOut(duration: 0.18)) {
                        selectedTab = tab
                    }
                    if tab == .leaderboard {
                        Task { await vm.loadLeaderboard() }
                    } else if tab == .frames {
                        Task { await vm.loadFrames() }
                    }
                } label: {
                    Text(tab.title(for: language))
                        .font(.system(size: 12.5, weight: isSelected ? .bold : .medium))
                        .foregroundStyle(isSelected ? .white : secondaryInk)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(
                            isSelected
                                ? AnyShapeStyle(
                                    LinearGradient(
                                        colors: [
                                            Color(hexString: "#136441"),
                                            Color(hexString: "#1D9863")
                                        ],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                : AnyShapeStyle(otherBubbleBg)
                        )
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 10)
    }

    private var chatSearchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14))
                .foregroundStyle(secondaryInk)
            TextField(
                "",
                text: $searchQuery,
                prompt: Text(language.text("community.chat.search_placeholder"))
                    .foregroundColor(secondaryInk)
            )
            .font(.system(size: 14))
            .foregroundStyle(primaryInk)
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
                        .foregroundStyle(secondaryInk)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(otherBubbleBg)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }

    // MARK: - Tab 1: Phòng Chat (Figma 701:3835 / 701:4050)

    private var chatBody: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 18) {
                        if vm.isLoadingMessages && vm.messages.isEmpty {
                            ProgressView()
                                .padding(.top, 40)
                        } else if vm.messages.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: "bubble.left.and.bubble.right")
                                    .font(.system(size: 36))
                                    .foregroundStyle(secondaryInk.opacity(0.6))
                                Text(language.text("community.chat.empty"))
                                    .font(.system(size: 14))
                                    .foregroundStyle(secondaryInk)
                            }
                            .padding(.top, 60)
                        } else {
                            ForEach(vm.messages) { msg in
                                chatRow(for: msg)
                                    .id(msg.id)
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 10)
                    .padding(.bottom, 16)
                }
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

            if let err = vm.chatError {
                Text(err)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.red)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 4)
            }

            if showQuickStickers {
                quickStickerStrip
            }

            figmaComposerBar
        }
    }

    @ViewBuilder
    private func chatRow(for msg: ChatMessageItem) -> some View {
        let isMe = (msg.userId == license.currentUser?.id)
        if isMe {
            HStack {
                Spacer(minLength: 56)
                VStack(alignment: .trailing, spacing: 6) {
                    HStack(spacing: 6) {
                        if let frame = msg.frame {
                            TitleBadgePillView(frame: frame, compact: true)
                        }
                        Text(msg.username)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(secondaryInk)
                    }

                    Text(msg.content)
                        .font(.system(size: 14))
                        .lineSpacing(3)
                        .foregroundStyle(myBubbleText)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(myBubbleBg)
                        .clipShape(
                            AsymmetricBubbleShape(
                                topLeading: 24,
                                topTrailing: 24,
                                bottomLeading: 24,
                                bottomTrailing: 4
                            )
                        )

                    Text(formatChatTime(msg.createdAt, fallback: msg.createdAtVn))
                        .font(.system(size: 12))
                        .foregroundStyle(secondaryInk)
                        .padding(.trailing, 8)
                }
            }
        } else {
            HStack(alignment: .bottom, spacing: 12) {
                TitleAvatarFrameView(username: msg.username, frame: msg.frame, size: 44)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(msg.username)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(primaryInk)
                        if let frame = msg.frame {
                            TitleBadgePillView(frame: frame, compact: true)
                        }
                    }
                    .padding(.leading, 4)

                    Text(msg.content)
                        .font(.system(size: 14))
                        .lineSpacing(3)
                        .foregroundStyle(otherBubbleText)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(otherBubbleBg)
                        .clipShape(
                            AsymmetricBubbleShape(
                                topLeading: 24,
                                topTrailing: 24,
                                bottomLeading: 4,
                                bottomTrailing: 24
                            )
                        )

                    Text(formatChatTime(msg.createdAt, fallback: msg.createdAtVn))
                        .font(.system(size: 12))
                        .foregroundStyle(secondaryInk)
                        .padding(.leading, 8)
                }

                Spacer(minLength: 36)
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
                            .background(otherBubbleBg)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
        .background(composerSurfaceBg)
    }

    private var figmaComposerBar: some View {
        HStack(spacing: 12) {
            Button {
                TotoroxHaptics.lightTap()
                withAnimation(.easeInOut(duration: 0.16)) {
                    selectedTab = .frames
                }
                Task { await vm.loadFrames() }
            } label: {
                Image(systemName: "crown.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(primaryInk.opacity(0.85))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)

            HStack(spacing: 8) {
                TextField(
                    "",
                    text: $draftMessage,
                    prompt: Text(language.text("community.chat.input_placeholder"))
                        .foregroundColor(secondaryInk)
                )
                .font(.system(size: 14))
                .foregroundStyle(primaryInk)
                .submitLabel(.send)
                .onSubmit {
                    submitChatMessage()
                }

                Button {
                    if draftMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            showQuickStickers.toggle()
                        }
                    } else {
                        submitChatMessage()
                    }
                } label: {
                    if vm.isSending {
                        ProgressView()
                            .scaleEffect(0.8)
                    } else if draftMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Image(systemName: "face.smiling")
                            .font(.system(size: 20))
                            .foregroundStyle(secondaryInk)
                    } else {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Color(hexString: "#1D9863"))
                    }
                }
                .disabled(vm.isSending)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .frame(height: 42)
            .background(composerPillBg)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(
            composerSurfaceBg
                .shadow(color: Color.black.opacity(0.10), radius: 1, x: 0, y: -1)
                .ignoresSafeArea(edges: .bottom)
        )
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
            VStack(spacing: 14) {
                if let me = vm.leaderboardMe {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            TitleAvatarFrameView(username: me.username, frame: me.frame, size: 42)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(me.isAnonymous ? me.maskedPreview : me.username)
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundStyle(primaryInk)
                                    if let frame = me.frame {
                                        TitleBadgePillView(frame: frame, compact: true)
                                    }
                                }
                                Text(
                                    me.rank.map { language.text("community.leaderboard.my_rank_fmt", $0, formatVND(me.totalTopupVnd)) }
                                        ?? language.text("community.leaderboard.unranked_fmt", formatVND(me.totalTopupVnd))
                                )
                                .font(.system(size: 12.5))
                                .foregroundStyle(secondaryInk)
                            }
                            Spacer()
                        }

                        Divider()

                        Toggle(isOn: Binding(
                            get: { me.isAnonymous },
                            set: { newValue in
                                Task { await vm.toggleAnonymous(newValue) }
                            }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(language.text("community.leaderboard.hide_name_title"))
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(primaryInk)
                                Text(language.text("community.leaderboard.hide_name_preview", me.maskedPreview))
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(secondaryInk)
                            }
                        }
                        .tint(Color(hexString: "#1D9863"))
                        .disabled(vm.isUpdatingPrivacy)
                    }
                    .padding(16)
                    .background(otherBubbleBg)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }

                if vm.isLoadingLeaderboard && vm.leaderboardEntries.isEmpty {
                    ProgressView().padding(.top, 30)
                } else if vm.leaderboardEntries.isEmpty {
                    Text(language.text("community.leaderboard.empty"))
                        .font(.system(size: 14))
                        .foregroundStyle(secondaryInk)
                        .padding(.top, 40)
                } else {
                    ForEach(vm.leaderboardEntries) { entry in
                        HStack(spacing: 12) {
                            rankBadge(rank: entry.rank)
                            TitleAvatarFrameView(username: entry.displayName, frame: entry.frame, size: 40)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(entry.displayName)
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(primaryInk)
                                        .lineLimit(1)
                                    if let frame = entry.frame {
                                        TitleBadgePillView(frame: frame, compact: true)
                                    }
                                }
                                if entry.isMe {
                                    Text(language.text("community.leaderboard.you_tag"))
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Color(hexString: "#1D9863"))
                                }
                            }
                            Spacer()
                            Text(formatVND(entry.totalTopupVnd))
                                .font(.system(size: 13.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(entry.rank <= 3 ? Color(hexString: "#F59E0B") : primaryInk)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(entry.isMe ? Color(hexString: "#1D9863").opacity(0.12) : otherBubbleBg)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
        }
    }

    @ViewBuilder
    private func rankBadge(rank: Int) -> some View {
        let color: Color = {
            switch rank {
            case 1: return Color(hexString: "#F59E0B")
            case 2: return Color(hexString: "#9CA3AF")
            case 3: return Color(hexString: "#D97706")
            default: return secondaryInk
            }
        }()
        Text("#\(rank)")
            .font(.system(size: rank <= 3 ? 14 : 13, weight: .heavy, design: .monospaced))
            .foregroundStyle(color)
            .frame(width: 34, alignment: .center)
    }

    // MARK: - Tab 3: Khung Danh Hiệu

    private var framesBody: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                if let status = vm.framesStatus {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(language.text("community.frames.your_progress"))
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(secondaryInk)
                            Text("\(formatVND(status.totalTopupVnd)) · \(status.usedCount) \(language.text("community.frames.uses_unit"))")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(primaryInk)
                        }
                        Spacer()
                        if status.equippedFrame != nil {
                            Button(language.text("community.frames.unequip")) {
                                Task { await vm.equipFrame(nil) }
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.red)
                        }
                    }
                    .padding(14)
                    .background(otherBubbleBg)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                    ForEach(status.frames) { frame in
                        let unlocked = frame.isUnlocked ?? false
                        let equipped = frame.isEquipped ?? false
                        HStack(spacing: 12) {
                            TitleAvatarFrameView(
                                username: license.username.isEmpty ? "T" : license.username,
                                frame: frame,
                                size: 44
                            )
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    TitleBadgePillView(frame: frame, compact: false)
                                    Text("Tier \(frame.tier)")
                                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                                        .foregroundStyle(secondaryInk)
                                }
                                if !frame.description.isEmpty {
                                    Text(frame.description)
                                        .font(.system(size: 12))
                                        .foregroundStyle(secondaryInk)
                                }
                            }
                            Spacer()
                            if equipped {
                                Text(language.text("community.frames.equipped"))
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(Color(hexString: "#1D9863"))
                            } else if unlocked {
                                Button {
                                    Task { await vm.equipFrame(frame.id) }
                                } label: {
                                    Text(language.text("community.frames.equip"))
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(Color(hexString: "#1D9863"))
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                                .disabled(vm.isEquippingFrameId != nil)
                            } else {
                                Image(systemName: "lock.fill")
                                    .font(.system(size: 14))
                                    .foregroundStyle(secondaryInk.opacity(0.6))
                            }
                        }
                        .opacity(unlocked ? 1.0 : 0.7)
                        .padding(14)
                        .background(otherBubbleBg)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                } else if vm.isLoadingFrames {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
        }
    }

    private func formatChatTime(_ ts: Int, fallback: String) -> String {
        guard ts > 0 else { return fallback }
        let date = Date(timeIntervalSince1970: TimeInterval(ts))
        let fmt = DateFormatter()
        fmt.dateFormat = "hh:mm a"
        return fmt.string(from: date)
    }

    private func formatVND(_ amount: Int) -> String {
        let fmt = NumberFormatter()
        fmt.numberStyle = .decimal
        fmt.groupingSeparator = "."
        let num = fmt.string(from: NSNumber(value: amount)) ?? "\(amount)"
        return "\(num)đ"
    }
}

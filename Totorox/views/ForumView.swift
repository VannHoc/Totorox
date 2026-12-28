import SwiftUI
import UIKit
import PhotosUI

// MARK: - Nén ảnh & Cache ảnh hỗ trợ Fit/Fill + Zoom

enum ForumImageTool {
    nonisolated static func compressedJPEG(from data: Data, maxSide: CGFloat = 1600) async -> Data? {
        guard !Task.isCancelled else { return nil }
        guard let image = UIImage(data: data) else { return nil }
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(1, maxSide / max(size.width, size.height))
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return resized.jpegData(compressionQuality: 0.72)
    }
}

private final class ForumImageCache: @unchecked Sendable {
    static let shared = ForumImageCache()
    private let cache = NSCache<NSURL, UIImage>()
    private let loader = RemoteImageLoader()

    private init() {
        cache.countLimit = 120
        cache.totalCostLimit = 48 * 1024 * 1024
    }

    func image(for url: URL) -> UIImage? {
        cache.object(forKey: url as NSURL)
    }

    func load(url: URL) async -> UIImage? {
        if let existing = image(for: url) { return existing }
        guard let image = await loader.load(url) else { return nil }
        cache.setObject(image, forKey: url as NSURL, cost: image.decodedByteCost)
        return image
    }
}

/// Ảnh dùng riêng cho Diễn đàn: hỗ trợ chính xác `.fit` (hiện trọn ảnh) hoặc `.fill` (grid nhiều ảnh)
private struct ForumRemoteImageView: View {
    let url: URL
    var contentMode: ContentMode = .fit

    @State private var uiImage: UIImage? = nil
    @State private var failed: Bool = false
    @State private var loadedURL: URL?

    var body: some View {
        Group {
            if loadedURL == url, let uiImage {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else if loadedURL == url, failed {
                ZStack {
                    TotoroxTheme.searchBackground
                    Image(systemName: "photo")
                        .font(.system(size: 20))
                        .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.6))
                }
            } else {
                ZStack {
                    TotoroxTheme.searchBackground
                    ProgressView()
                        .tint(TotoroxTheme.mintAccent)
                }
            }
        }
        .task(id: url) {
            if loadedURL != url {
                uiImage = nil
                failed = false
            }
            let result = await ForumImageCache.shared.load(url: url)
            guard !Task.isCancelled else { return }
            uiImage = result
            failed = result == nil
            loadedURL = url
        }
    }
}

// MARK: - ViewModel Diễn đàn

@MainActor
final class ForumBoardViewModel: ObservableObject {
    @Published var posts: [ForumPostSummary] = []
    @Published var isLoading: Bool = false
    @Published var isLoadingMore: Bool = false
    @Published var errorMessage: String? = nil
    @Published var hasMore: Bool = true

    private var offset: Int = 0
    private let pageSize = 20

    private var token: String { LicenseManager.shared.authToken }
    private var hwid: String { LicenseManager.shared.deviceIdentifier }

    func loadFirstIfNeeded() async {
        guard posts.isEmpty, !isLoading else { return }
        await loadFirst()
    }

    func loadFirst() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        let res = await APIService.shared.fetchForumPosts(
            token: token,
            hwid: hwid,
            limit: pageSize,
            offset: 0
        )
        switch res {
        case .success(let resp):
            posts = resp.posts
            offset = resp.posts.count
            hasMore = resp.posts.count >= pageSize
        case .failure(let err):
            errorMessage = err.localizedDescription
        }
        isLoading = false
    }

    func refresh() async {
        let res = await APIService.shared.fetchForumPosts(
            token: token,
            hwid: hwid,
            limit: pageSize,
            offset: 0
        )
        switch res {
        case .success(let resp):
            posts = resp.posts
            offset = resp.posts.count
            hasMore = resp.posts.count >= pageSize
            errorMessage = nil
        case .failure(let err):
            if posts.isEmpty { errorMessage = err.localizedDescription }
        }
    }

    func loadMore() async {
        guard hasMore, !isLoading, !isLoadingMore else { return }
        isLoadingMore = true
        let res = await APIService.shared.fetchForumPosts(
            token: token,
            hwid: hwid,
            limit: pageSize,
            offset: offset
        )
        if case .success(let resp) = res {
            let existing = Set(posts.map { $0.id })
            let fresh = resp.posts.filter { !existing.contains($0.id) }
            posts.append(contentsOf: fresh)
            offset += resp.posts.count
            hasMore = resp.posts.count >= pageSize
        }
        isLoadingMore = false
    }

    func apply(_ post: ForumPostDetail) {
        guard let idx = posts.firstIndex(where: { $0.id == post.id }) else { return }
        posts[idx] = post.summary
    }

    func remove(postId: Int) {
        posts.removeAll { $0.id == postId }
    }
}

// MARK: - Danh sách bài viết (ForumBoardView)

struct ForumBoardView: View {
    @Binding var composeRequested: Bool

    @Environment(\.appLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var license = LicenseManager.shared
    @StateObject private var vm = ForumBoardViewModel()

    @State private var openPost: ForumPostSummary? = nil
    @State private var showCompose: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var searchText: String = ""
    @FocusState private var searchFocused: Bool

    private var isDark: Bool { colorScheme == .dark }
    private var isVietnamese: Bool {
        language.locale.identifier.lowercased().hasPrefix("vi")
    }
    private var likeHeartColor: Color {
        Color(red: 0.95, green: 0.24, blue: 0.35)
    }

    private var searchQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredPosts: [ForumPostSummary] {
        let query = searchQuery
        guard !query.isEmpty else { return vm.posts }
        return vm.posts.filter { post in
            post.title.localizedStandardContains(query)
                || post.username.localizedStandardContains(query)
                || (post.content?.localizedStandardContains(query) ?? false)
        }
    }

    var body: some View {
        let matches = filteredPosts
        VStack(spacing: 0) {
            searchHeaderBar
                .padding(.horizontal, 16)
                .padding(.top, 2)
                .padding(.bottom, 8)

            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 14) {
                    if vm.isLoading && vm.posts.isEmpty {
                        statusState(icon: nil, message: nil, loading: true)
                            .padding(.top, 52)
                    } else if let err = vm.errorMessage, vm.posts.isEmpty {
                        VStack(spacing: 12) {
                            statusState(icon: "wifi.exclamationmark", message: err, loading: false)
                            Button {
                                TotoroxHaptics.lightTap()
                                Task { await vm.loadFirst() }
                            } label: {
                                Text(isVietnamese ? "Thử lại" : "Retry")
                                    .font(.system(size: 13, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 9)
                                    .background(TotoroxTheme.mintAccent)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(TotoroxPressScaleStyle())
                        }
                        .padding(.top, 40)
                    } else if vm.posts.isEmpty {
                        statusState(
                            icon: "text.bubble",
                            message: language.text("forum.empty"),
                            loading: false
                        )
                        .padding(.top, 56)
                    } else if matches.isEmpty {
                        VStack(spacing: 10) {
                            statusState(
                                icon: "magnifyingglass",
                                message: language.text("forum.no_matches"),
                                loading: false
                            )
                            TotoroxSearchReset(title: language.text("modstore.search.clear")) {
                                searchText = ""
                                searchFocused = false
                            }
                        }
                        .padding(.top, 48)
                    } else {
                        ForEach(matches) { post in
                            Button {
                                TotoroxHaptics.lightTap()
                                searchFocused = false
                                openPost = post
                            } label: {
                                forumCard(post)
                            }
                            .buttonStyle(TotoroxPressScaleStyle(scale: 0.985))
                            .onAppear {
                                if searchQuery.isEmpty && post.id == vm.posts.last?.id {
                                    Task { await vm.loadMore() }
                                }
                            }
                        }

                        if vm.isLoadingMore && searchQuery.isEmpty {
                            ProgressView()
                                .tint(TotoroxTheme.mintAccent)
                                .padding(.vertical, 14)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 2)
                .padding(.bottom, 28)
            }
            .scrollDismissesKeyboard(.interactively)
            .refreshable {
                await vm.refresh()
            }
            .effectsVisible(openPost == nil && !showCompose)
        }
        .task {
            await vm.loadFirstIfNeeded()
        }
        .onChange(of: composeRequested) { requested in
            if requested {
                searchFocused = false
                composeRequested = false
                showCompose = true
            }
        }
        .fullScreenCover(item: $openPost) { summary in
            ForumPostDetailView(summary: summary) { updated in
                vm.apply(updated)
            } onDeleted: { postId in
                vm.remove(postId: postId)
            }
        }
        .sheet(isPresented: $showCompose) {
            ForumComposeView(editingPost: nil) { created in
                Task { await vm.refresh() }
                _ = created
            }
            .totoroxSheetChrome()
        }
    }

    private var searchHeaderBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(searchFocused || !searchText.isEmpty ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary)

                TextField(
                    language.text("forum.search"),
                    text: $searchText
                )
                .font(.system(size: 15))
                .foregroundStyle(TotoroxTheme.textPrimary)
                .tint(TotoroxTheme.mintAccent)
                .focused($searchFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)

                if !searchText.isEmpty {
                    Button {
                        TotoroxHaptics.lightTap()
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                            .frame(width: 40, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                    .accessibilityLabel(language.text("modstore.search.clear"))
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, searchText.isEmpty ? 14 : 3)
            .frame(height: 44)
            .background(TotoroxTheme.cardBackground)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(
                        searchFocused
                            ? TotoroxTheme.mintAccent.opacity(0.55)
                            : TotoroxTheme.cardBorderColor,
                        lineWidth: 0.9
                    )
            )

            if searchFocused || !searchText.isEmpty {
                Button {
                    TotoroxHaptics.lightTap()
                    searchText = ""
                    searchFocused = false
                } label: {
                    Text(language.text("common.cancel"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(TotoroxTheme.mintAccent)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(TotoroxPressScaleStyle())
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: searchFocused || !searchText.isEmpty)
    }

    private func forumCard(_ post: ForumPostSummary) -> some View {
        let previewText = (post.content ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 0) {
            // VÙNG 1: THÔNG TIN NGƯỜI ĐĂNG (Avatar cố định trục trái, Danh hiệu gọn ngay dưới tên)
            HStack(alignment: .center, spacing: 11) {
                TitleAvatarFrameView(
                    username: post.username,
                    frame: post.frame,
                    size: 40,
                    avatarUrl: post.avatarUrl,
                    animate: true
                )
                .frame(width: 44, height: 44)

                VStack(alignment: .leading, spacing: 3) {
                    Text(post.username)
                        .font(.system(size: 14.5, weight: .bold, design: .rounded))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .lineLimit(1)
                        .allowsTightening(true)
                        .minimumScaleFactor(0.78)

                    if let frame = post.frame {
                        TitleBadgePillView(
                            frame: frame,
                            compact: true,
                            animate: true,
                            sizeScale: 0.76,
                            maxWidth: 168
                        )
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .trailing, spacing: 4) {
                    Text(post.createdAtVn)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                        .fixedSize(horizontal: true, vertical: false)

                    if post.isPinned {
                        HStack(spacing: 3) {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 9, weight: .bold))
                            Text(isVietnamese ? "Ghim" : "Pinned")
                                .font(.system(size: 9.5, weight: .bold))
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .foregroundStyle(TotoroxTheme.mintAccent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(TotoroxTheme.mintAccent.opacity(isDark ? 0.20 : 0.14))
                        .clipShape(Capsule())
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background {
                if post.frame != nil {
                    TitleEffectCardBackdrop(frame: post.frame, isDark: isDark)
                } else {
                    TotoroxTheme.searchBackground.opacity(0.35)
                }
            }

            // VÙNG 2: NỘI DUNG BÀI VIẾT (Tiêu đề nổi bật + 2 dòng xem trước)
            VStack(alignment: .leading, spacing: 7) {
                Text(post.title)
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                if !previewText.isEmpty {
                    Text(previewText)
                        .font(.system(size: 14))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                        .lineSpacing(2.5)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // VÙNG 3: THANH TƯƠNG TÁC (Tim đỏ + Bình luận)
                HStack(spacing: 14) {
                    HStack(spacing: 4) {
                        Image(systemName: post.isLiked ? "heart.fill" : "heart")
                            .font(.system(size: 12.5, weight: .bold))
                        Text("\(post.likeCount)")
                            .font(.system(size: 12.5, weight: .bold, design: .rounded))
                    }
                    .foregroundStyle(post.isLiked ? likeHeartColor : TotoroxTheme.textSecondary)

                    HStack(spacing: 4) {
                        Image(systemName: "text.bubble.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(
                                post.commentCount > 0 ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary
                            )
                        Text("\(post.commentCount)")
                            .font(.system(size: 12.5, weight: .bold, design: .rounded))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                    }

                    Spacer(minLength: 0)

                    HStack(spacing: 3) {
                        Text(isVietnamese ? "Xem bài" : "Read")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(TotoroxTheme.textSecondary)
                }
                .padding(.top, 5)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TotoroxTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(post.isPinned ? TotoroxTheme.mintAccent.opacity(0.45) : TotoroxTheme.cardBorderColor,
                              lineWidth: post.isPinned ? 1 : 0.6)
        )
        .shadow(color: TotoroxTheme.shadowColor, radius: 5, y: 2)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func statusState(icon: String?, message: String?, loading: Bool) -> some View {
        VStack(spacing: 10) {
            if loading {
                ProgressView().tint(TotoroxTheme.mintAccent)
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
}

// MARK: - Chi tiết bài viết

struct ForumPostDetailView: View {
    let summary: ForumPostSummary
    var initialCommentId: Int? = nil
    var onChanged: (ForumPostDetail) -> Void
    var onDeleted: (Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme

    @State private var post: ForumPostDetail? = nil
    @State private var isLoading: Bool = true
    @State private var errorText: String? = nil
    @State private var highlightedCommentId: Int? = nil
    @State private var didScrollToInitialComment: Bool = false

    @State private var likeBusy: Bool = false
    @State private var commentDraft: String = ""
    @State private var replyTarget: ForumComment? = nil
    @State private var isSendingComment: Bool = false
    @State private var composeError: String? = nil

    @State private var showEdit: Bool = false
    @State private var showDeleteConfirm: Bool = false
    @State private var showReportDialog: Bool = false
    @State private var reportCommentTarget: ForumComment? = nil

    @State private var gallerySelection: ForumGallerySelection? = nil
    @State private var editingComment: ForumComment? = nil
    @State private var editingCommentText: String = ""
    @State private var deletingComment: ForumComment? = nil
    @FocusState private var isCommentFocused: Bool

    private func dismissKeyboard() {
        isCommentFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private var isDark: Bool { colorScheme == .dark }
    private var isVietnamese: Bool {
        language.locale.identifier.lowercased().hasPrefix("vi")
    }
    private var likeHeartColor: Color {
        Color(red: 0.95, green: 0.24, blue: 0.35)
    }
    private var token: String { LicenseManager.shared.authToken }
    private var hwid: String { LicenseManager.shared.deviceIdentifier }

    var body: some View {
        ZStack(alignment: .top) {
            TotoroxTheme.pageBackground.ignoresSafeArea()

            VStack(spacing: 0) {
                header
                Divider().opacity(0.55)

                Group {
                    if isLoading && post == nil {
                        ProgressView()
                            .tint(TotoroxTheme.mintAccent)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if let errorText, post == nil {
                        VStack(spacing: 12) {
                            Text(errorText)
                                .font(.system(size: 14))
                                .foregroundStyle(TotoroxTheme.textSecondary)
                                .multilineTextAlignment(.center)
                            Button {
                                TotoroxHaptics.lightTap()
                                Task { await load() }
                            } label: {
                                Text(isVietnamese ? "Thử lại" : "Retry")
                                    .font(.system(size: 13, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 9)
                                    .background(TotoroxTheme.mintAccent)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(TotoroxPressScaleStyle())
                        }
                        .padding(24)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if let post {
                        content(post)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if post != nil {
                    commentComposer
                }
            }
        }
        .task { await load() }
        .sheet(isPresented: $showEdit) {
            if let current = post {
                ForumComposeView(
                    editingPost: current
                ) { updated in
                    post = updated
                    onChanged(updated)
                }
                .totoroxSheetChrome()
            }
        }
        .alert(language.text("forum.delete_post"), isPresented: $showDeleteConfirm) {
            Button(language.text("common.cancel"), role: .cancel) {}
            Button(language.text("common.delete"), role: .destructive) {
                Task { await deletePost() }
            }
        } message: {
            Text(isVietnamese ? "Bạn có chắc muốn xoá bài này?" : "Delete this post?")
        }
        .confirmationDialog(
            language.text("forum.report"),
            isPresented: $showReportDialog,
            titleVisibility: .visible
        ) {
            Button(isVietnamese ? "Spam / Quảng cáo" : "Spam") { sendReport(reason: "Spam") }
            Button(isVietnamese ? "Nội dung xấu" : "Bad content") { sendReport(reason: "Nội dung xấu") }
            Button(isVietnamese ? "Khác" : "Other") { sendReport(reason: "Khác") }
            Button(language.text("common.cancel"), role: .cancel) {}
        }
        .alert(
            isVietnamese ? "Sửa bình luận" : "Edit comment",
            isPresented: Binding(
                get: { editingComment != nil },
                set: { if !$0 { editingComment = nil } }
            )
        ) {
            TextField(language.text("forum.comment_placeholder"), text: $editingCommentText)
            Button(language.text("common.cancel"), role: .cancel) { editingComment = nil }
            Button(language.text("common.save")) {
                if let target = editingComment {
                    Task { await saveCommentEdit(target) }
                }
            }
        }
        .alert(
            isVietnamese ? "Xoá bình luận?" : "Delete comment?",
            isPresented: Binding(
                get: { deletingComment != nil },
                set: { if !$0 { deletingComment = nil } }
            )
        ) {
            Button(language.text("common.cancel"), role: .cancel) { deletingComment = nil }
            Button(language.text("common.delete"), role: .destructive) {
                if let target = deletingComment {
                    Task { await deleteComment(target) }
                }
            }
        }
        .fullScreenCover(item: $gallerySelection) { selection in
            ForumImageGallerySheet(
                urls: selection.urls,
                initialIndex: selection.initialIndex
            )
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button {
                TotoroxHaptics.lightTap()
                dismiss()
            } label: {
                Image(systemName: "arrow.left")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .frame(width: 36, height: 36)
                    .background(TotoroxTheme.cardBackground)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(TotoroxTheme.cardBorderColor, lineWidth: 0.9))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(TotoroxPressScaleStyle())
            .accessibilityLabel(language.text("common.back"))

            Text(language.text("forum.detail_title"))
                .font(.system(size: 16.5, weight: .bold, design: .rounded))
                .foregroundStyle(TotoroxTheme.textPrimary)
                .lineLimit(1)

            Spacer(minLength: 6)

            if let post {
                Menu {
                    if post.isMine {
                        Button(language.text("forum.edit")) { showEdit = true }
                        Button(language.text("forum.delete_post"), role: .destructive) {
                            showDeleteConfirm = true
                        }
                    }
                    Button(language.text("forum.report")) {
                        reportCommentTarget = nil
                        showReportDialog = true
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .frame(width: 36, height: 36)
                        .background(TotoroxTheme.cardBackground)
                        .clipShape(Circle())
                        .overlay(Circle().strokeBorder(TotoroxTheme.cardBorderColor, lineWidth: 0.9))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(TotoroxTheme.cardBackground.opacity(0.96))
        .contentShape(Rectangle())
        .onTapGesture {
            dismissKeyboard()
        }
    }

    private func content(_ post: ForumPostDetail) -> some View {
        ScrollViewReader { scrollProxy in
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                // Thẻ tác giả đóng khung riêng biệt (Avatar cố định trái, danh hiệu gọn dưới tên)
                HStack(alignment: .center, spacing: 11) {
                    TitleAvatarFrameView(
                        username: post.username,
                        frame: post.frame,
                        size: 42,
                        avatarUrl: post.avatarUrl,
                        animate: true
                    )
                    .frame(width: 46, height: 46)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(post.username)
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .foregroundStyle(TotoroxTheme.textPrimary)
                            .lineLimit(1)
                            .allowsTightening(true)
                            .minimumScaleFactor(0.78)

                        if let frame = post.frame {
                            TitleBadgePillView(
                                frame: frame,
                                compact: true,
                                animate: true,
                                sizeScale: 0.78,
                                maxWidth: 174
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(alignment: .trailing, spacing: 4) {
                        Text(post.createdAtVn)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                            .fixedSize(horizontal: true, vertical: false)

                        if post.isPinned {
                            HStack(spacing: 3) {
                                Image(systemName: "pin.fill")
                                    .font(.system(size: 10, weight: .bold))
                                Text(isVietnamese ? "Ghim" : "Pinned")
                                    .font(.system(size: 10.5, weight: .bold))
                            }
                            .foregroundStyle(TotoroxTheme.mintAccent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(TotoroxTheme.mintAccent.opacity(isDark ? 0.18 : 0.12))
                            .clipShape(Capsule())
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background {
                    if post.frame != nil {
                        TitleEffectCardBackdrop(frame: post.frame, isDark: isDark)
                    } else {
                        TotoroxTheme.cardBackground
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(
                            post.frame != nil
                                ? TitleEffectCardBackdrop.borderColor(for: post.frame, isDark: isDark)
                                : TotoroxTheme.cardBorderColor,
                            lineWidth: post.frame != nil ? 1.0 : 0.8
                        )
                )

                // Khối tiêu đề & nội dung bài viết tách riêng
                VStack(alignment: .leading, spacing: 10) {
                    Text(post.title)
                        .font(.system(size: 19.5, weight: .bold, design: .rounded))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(post.content)
                        .font(.system(size: 14.5))
                        .foregroundStyle(TotoroxTheme.textPrimary.opacity(0.92))
                        .lineSpacing(4.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 2)

                if !post.images.isEmpty {
                    let allUrls = post.images.compactMap {
                        APIService.shared.titleFrameImageURL(relativePath: $0.url)
                    }
                    ForumImageGrid(urls: allUrls) { tappedIndex in
                        gallerySelection = ForumGallerySelection(
                            urls: allUrls,
                            initialIndex: tappedIndex
                        )
                    }
                }

                postActions(post)

                Divider().opacity(0.55)

                HStack(spacing: 6) {
                    Image(systemName: "bubble.left.and.bubble.right.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(TotoroxTheme.mintAccent)
                    Text(language.text("forum.comments"))
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                    Text("\(post.commentCount)")
                        .font(.system(size: 12, weight: .heavy, design: .monospaced))
                        .foregroundStyle(TotoroxTheme.mintAccent)
                }

                if post.comments.isEmpty {
                    Text(language.text("forum.comments_empty"))
                        .font(.system(size: 13))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                        .padding(.vertical, 6)
                } else {
                    LazyVStack(spacing: 6) {
                        ForEach(post.comments) { comment in
                            commentRow(comment, isReply: false)
                                .id("comment-\(comment.id)")
                            ForEach(comment.replies ?? []) { reply in
                                commentRow(reply, isReply: true)
                                    .id("comment-\(reply.id)")
                            }
                        }
                    }
                }

                if let composeError {
                    Text(composeError)
                        .font(.system(size: 12))
                        .foregroundStyle(likeHeartColor)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                dismissKeyboard()
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear {
            scrollToTargetCommentIfNeeded(proxy: scrollProxy, post: post)
        }
        .onChange(of: post.comments.count) { _ in
            scrollToTargetCommentIfNeeded(proxy: scrollProxy, post: post)
        }
        }
    }

    private func scrollToTargetCommentIfNeeded(proxy: ScrollViewProxy, post: ForumPostDetail) {
        guard let targetId = initialCommentId, targetId > 0, !didScrollToInitialComment else { return }
        let exists = post.comments.contains(where: { c in
            c.id == targetId || (c.replies ?? []).contains(where: { $0.id == targetId })
        })
        guard exists else { return }
        didScrollToInitialComment = true
        highlightedCommentId = targetId
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
            withAnimation(.easeInOut(duration: 0.35)) {
                proxy.scrollTo("comment-\(targetId)", anchor: .center)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
            if highlightedCommentId == targetId {
                withAnimation(.easeOut(duration: 0.35)) {
                    highlightedCommentId = nil
                }
            }
        }
    }

    private func postActions(_ post: ForumPostDetail) -> some View {
        HStack(spacing: 10) {
            Button {
                TotoroxHaptics.lightTap()
                Task { await toggleLike() }
            } label: {
                Label("\(post.likeCount)", systemImage: post.isLiked ? "heart.fill" : "heart")
                    .foregroundStyle(post.isLiked ? likeHeartColor : TotoroxTheme.textSecondary)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(post.isLiked ? likeHeartColor.opacity(0.12) : TotoroxTheme.searchBackground, in: Capsule())
            }
            .disabled(likeBusy)
            .accessibilityLabel(language.text("forum.like"))
            .accessibilityValue(String(post.likeCount))
            .accessibilityAddTraits(post.isLiked ? .isSelected : [])

            Button {
                TotoroxHaptics.lightTap()
                isCommentFocused = true
            } label: {
                Label("\(post.commentCount)", systemImage: "bubble.left")
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(TotoroxTheme.searchBackground, in: Capsule())
            }
            .accessibilityLabel(language.text("forum.comments"))
            .accessibilityValue(String(post.commentCount))

            Button {
                TotoroxHaptics.lightTap()
                reportCommentTarget = nil
                showReportDialog = true
            } label: {
                Image(systemName: "flag")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(language.text("forum.report"))

            Spacer(minLength: 0)
            ShareLink(item: "\(post.title)\n\n\(post.content)") {
                Image(systemName: "square.and.arrow.up")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(language.text("forum.share"))
        }
        .font(.subheadline.weight(.semibold))
        .monospacedDigit()
        .foregroundStyle(TotoroxTheme.textSecondary)
        .buttonStyle(TotoroxPressScaleStyle())
    }

    private func commentRow(_ comment: ForumComment, isReply: Bool) -> some View {
        let isReplyingToThis = replyTarget?.id == comment.id
        let isHighlighted = highlightedCommentId == comment.id
        let avatarSz: CGFloat = isReply ? 26 : 30
        let avatarSlot: CGFloat = isReply ? 28 : 32

        return HStack(alignment: .top, spacing: 8) {
            if isReply {
                RoundedRectangle(cornerRadius: 1)
                    .fill(TotoroxTheme.mintAccent.opacity(0.32))
                    .frame(width: 2)
                    .padding(.vertical, 2)
            }

            TitleAvatarFrameView(
                username: comment.username,
                frame: comment.frame,
                size: avatarSz,
                avatarUrl: comment.avatarUrl,
                animate: true
            )
            .frame(width: avatarSlot, height: avatarSlot)

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .center, spacing: 6) {
                    Text(comment.username)
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .lineLimit(1)
                        .allowsTightening(true)
                        .minimumScaleFactor(0.8)

                    Spacer(minLength: 4)

                    Text(comment.createdAtVn)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.85))
                        .fixedSize(horizontal: true, vertical: false)

                    Menu {
                        Button(language.text("forum.reply")) {
                            replyTarget = comment
                            isCommentFocused = true
                        }
                        Button(language.text("forum.report")) {
                            reportCommentTarget = comment
                            showReportDialog = true
                        }
                        if comment.isMine {
                            Button(language.text("forum.edit")) {
                                editingCommentText = comment.content
                                editingComment = comment
                            }
                            Button(language.text("common.delete"), role: .destructive) {
                                deletingComment = comment
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                            .frame(width: 26, height: 22)
                            .contentShape(Rectangle())
                    }
                }

                if let frame = comment.frame {
                    TitleBadgePillView(
                        frame: frame,
                        compact: true,
                        animate: true,
                        sizeScale: 0.62,
                        maxWidth: 136
                    )
                }

                Text(comment.content)
                    .font(.system(size: 13.5))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 1)

                Button {
                    TotoroxHaptics.lightTap()
                    replyTarget = comment
                    isCommentFocused = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrowshape.turn.up.left.fill")
                            .font(.system(size: 10, weight: .semibold))
                        Text(language.text("forum.reply"))
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(isReplyingToThis ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary)
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(TotoroxPressScaleStyle())
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            isHighlighted
                ? TotoroxTheme.mintAccent.opacity(isDark ? 0.24 : 0.16)
                : (isReplyingToThis
                    ? TotoroxTheme.mintAccent.opacity(isDark ? 0.14 : 0.08)
                    : TotoroxTheme.cardBackground.opacity(0.68))
        )
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(
                    isHighlighted
                        ? TotoroxTheme.mintAccent
                        : (isReplyingToThis ? TotoroxTheme.mintAccent.opacity(0.45) : TotoroxTheme.cardBorderColor.opacity(0.5)),
                    lineWidth: isHighlighted ? 1.4 : (isReplyingToThis ? 1.0 : 0.5)
                )
        )
        .padding(.leading, isReply ? 16 : 0)
    }

    private var commentComposer: some View {
        VStack(spacing: 8) {
            if let replyTarget {
                HStack(alignment: .center, spacing: 10) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(TotoroxTheme.mintAccent)
                        .frame(width: 3, height: 34)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(language.text("forum.reply")) @\(replyTarget.username)")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(TotoroxTheme.mintAccent)
                            .lineLimit(1)

                        Text(replyTarget.content)
                            .font(.system(size: 12))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 4)

                    Button {
                        TotoroxHaptics.lightTap()
                        self.replyTarget = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                            .frame(width: 32, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(TotoroxTheme.searchBackground.opacity(0.8))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, 16)
            }

            HStack(spacing: 8) {
                let canSendComment = !isSendingComment && !commentDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                TextField(
                    language.text("forum.comment_placeholder"),
                    text: $commentDraft,
                    axis: .vertical
                )
                .font(.system(size: 15))
                .lineLimit(1...4)
                .foregroundStyle(TotoroxTheme.textPrimary)
                .tint(TotoroxTheme.mintAccent)
                .focused($isCommentFocused)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(minHeight: 44)
                .background(TotoroxTheme.searchBackground)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(isCommentFocused ? TotoroxTheme.mintAccent : .clear, lineWidth: 1)
                )

                Button {
                    TotoroxHaptics.lightTap()
                    Task { await sendComment() }
                } label: {
                    if isSendingComment {
                        ProgressView().tint(.white).scaleEffect(0.8)
                            .frame(width: 44, height: 44)
                            .background(TotoroxTheme.mintAccent)
                            .clipShape(Circle())
                    } else {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(
                                canSendComment
                                    ? TotoroxTheme.mintAccent
                                    : TotoroxTheme.textSecondary.opacity(0.38)
                            )
                            .clipShape(Circle())
                    }
                }
                .buttonStyle(TotoroxPressScaleStyle())
                .accessibilityLabel(language.text("forum.send"))
                .disabled(!canSendComment)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
        .padding(.top, 6)
        .background(
            TotoroxTheme.cardBackground
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(TotoroxTheme.dividerColor)
                        .frame(height: 0.8)
                }
        )
    }

    // MARK: - Actions

    private func load() async {
        isLoading = true
        errorText = nil
        let res = await APIService.shared.fetchForumPost(postId: summary.id, token: token, hwid: hwid)
        switch res {
        case .success(let resp):
            post = resp.post
            onChanged(resp.post)
        case .failure(let err):
            errorText = err.localizedDescription
        }
        isLoading = false
    }

    private func toggleLike() async {
        guard let current = post, !likeBusy else { return }
        likeBusy = true
        let res = await APIService.shared.toggleForumLike(postId: current.id, token: token, hwid: hwid)
        if case .success(let resp) = res {
            let updated = ForumPostDetail(
                id: current.id,
                userId: current.userId,
                username: current.username,
                avatarUrl: current.avatarUrl,
                frame: current.frame,
                title: current.title,
                content: current.content,
                images: current.images,
                comments: current.comments,
                isPinned: current.isPinned,
                isLiked: resp.liked,
                likeCount: resp.likeCount,
                commentCount: current.commentCount,
                isMine: current.isMine,
                createdAt: current.createdAt,
                createdAtVn: current.createdAtVn,
                updatedAt: current.updatedAt
            )
            post = updated
            onChanged(updated)
            TotoroxHaptics.lightTap()
        }
        likeBusy = false
    }

    private func sendComment() async {
        guard let current = post else { return }
        let text = commentDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        isSendingComment = true
        composeError = nil
        let res = await APIService.shared.addForumComment(
            postId: current.id,
            content: text,
            parentId: replyTarget?.parentId ?? replyTarget?.id,
            token: token,
            hwid: hwid
        )
        switch res {
        case .success(let resp):
            applyComments(resp.comments)
            commentDraft = ""
            replyTarget = nil
            dismissKeyboard()
            TotoroxHaptics.success()
        case .failure(let err):
            composeError = err.localizedDescription
        }
        isSendingComment = false
    }

    private func saveCommentEdit(_ target: ForumComment) async {
        let text = editingCommentText.trimmingCharacters(in: .whitespacesAndNewlines)
        editingComment = nil
        guard !text.isEmpty else { return }
        let res = await APIService.shared.updateForumComment(
            commentId: target.id,
            content: text,
            token: token,
            hwid: hwid
        )
        if case .success(let resp) = res {
            applyComments(resp.comments)
        }
    }

    private func deleteComment(_ target: ForumComment) async {
        deletingComment = nil
        let res = await APIService.shared.deleteForumComment(commentId: target.id, token: token, hwid: hwid)
        if case .success = res {
            await load()
        }
    }

    private func applyComments(_ comments: [ForumComment]) {
        guard let current = post else { return }
        let count = comments.reduce(0) { $0 + 1 + ($1.replies?.count ?? 0) }
        let updated = ForumPostDetail(
            id: current.id,
            userId: current.userId,
            username: current.username,
            avatarUrl: current.avatarUrl,
            frame: current.frame,
            title: current.title,
            content: current.content,
            images: current.images,
            comments: comments,
            isPinned: current.isPinned,
            isLiked: current.isLiked,
            likeCount: current.likeCount,
            commentCount: count,
            isMine: current.isMine,
            createdAt: current.createdAt,
            createdAtVn: current.createdAtVn,
            updatedAt: current.updatedAt
        )
        post = updated
        onChanged(updated)
    }

    private func deletePost() async {
        let res = await APIService.shared.deleteForumPost(postId: summary.id, token: token, hwid: hwid)
        if case .success = res {
            TotoroxHaptics.success()
            onDeleted(summary.id)
            dismiss()
        }
    }

    private func sendReport(reason: String) {
        let commentId = reportCommentTarget?.id
        reportCommentTarget = nil
        Task {
            _ = await APIService.shared.reportForumPost(
                postId: summary.id,
                reason: reason,
                commentId: commentId,
                token: token,
                hwid: hwid
            )
            TotoroxHaptics.success()
        }
    }
}

// MARK: - Lưới ảnh trong bài viết (Hiển thị đủ ảnh, không cắt méo)

private struct ForumImageGrid: View {
    let urls: [URL]
    var onTap: (Int) -> Void

    var body: some View {
        if urls.count == 1, let single = urls.first {
            Button {
                TotoroxHaptics.lightTap()
                onTap(0)
            } label: {
                ForumRemoteImageView(url: single, contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: 380)
                    .background(TotoroxTheme.searchBackground.opacity(0.45))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(TotoroxTheme.cardBorderColor, lineWidth: 0.5)
                    )
            }
            .buttonStyle(TotoroxPressScaleStyle(scale: 0.985))
        } else if urls.count == 3 {
            VStack(spacing: 8) {
                gridTile(url: urls[0], index: 0, height: 190)
                HStack(spacing: 8) {
                    gridTile(url: urls[1], index: 1, height: 145)
                    gridTile(url: urls[2], index: 2, height: 145)
                }
            }
        } else {
            let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 2)
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(Array(urls.enumerated()), id: \.offset) { index, url in
                    gridTile(url: url, index: index, height: urls.count == 2 ? 175 : 148)
                }
            }
        }
    }

    private func gridTile(url: URL, index: Int, height: CGFloat) -> some View {
        Button {
            TotoroxHaptics.lightTap()
            onTap(index)
        } label: {
            Color.clear
                .frame(height: height)
                .frame(maxWidth: .infinity)
                .overlay {
                    ForumRemoteImageView(url: url, contentMode: .fill)
                }
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(TotoroxTheme.cardBorderColor, lineWidth: 0.5)
                )
        }
        .buttonStyle(TotoroxPressScaleStyle(scale: 0.985))
    }
}

// MARK: - Trình xem ảnh toàn màn hình (Zoom In/Out + Double Tap + Vuốt xem nhiều ảnh)

private struct ForumGallerySelection: Identifiable {
    let id = UUID()
    let urls: [URL]
    let initialIndex: Int
}

private struct ForumImageGallerySheet: View {
    let urls: [URL]
    let initialIndex: Int

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var language
    @State private var currentIndex: Int = 0

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            TabView(selection: $currentIndex) {
                ForEach(Array(urls.enumerated()), id: \.offset) { index, url in
                    ZoomableGalleryPage(url: url)
                        .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()

            VStack(spacing: 0) {
                LinearGradient(
                    colors: [Color.black.opacity(0.68), Color.black.opacity(0.28), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 120)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)

                Spacer()
            }

            VStack {
                HStack {
                    if urls.count > 1 {
                        Text("\(currentIndex + 1) / \(urls.count)")
                            .font(.system(size: 13.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 7)
                            .background(Color.black.opacity(0.74))
                            .clipShape(Capsule())
                            .overlay(
                                Capsule()
                                    .strokeBorder(Color.white.opacity(0.38), lineWidth: 1.0)
                            )
                            .shadow(color: Color.black.opacity(0.45), radius: 6, y: 2)
                    }

                    Spacer()

                    Button {
                        TotoroxHaptics.lightTap()
                        dismiss()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "xmark")
                                .font(.system(size: 13.5, weight: .heavy))
                            Text(language.text("common.close"))
                                .font(.system(size: 13.5, weight: .bold, design: .rounded))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .frame(height: 40)
                        .background(Color.black.opacity(0.78))
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(Color.white.opacity(0.48), lineWidth: 1.15)
                        )
                        .shadow(color: Color.black.opacity(0.5), radius: 8, y: 2)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                    .accessibilityLabel(language.text("common.close"))
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)

                Spacer()
            }
        }
        .onAppear {
            currentIndex = min(max(0, initialIndex), max(0, urls.count - 1))
        }
    }
}

private struct ZoomableGalleryPage: View {
    let url: URL
    @State private var uiImage: UIImage? = nil
    @State private var failed: Bool = false
    @State private var loadedURL: URL?

    var body: some View {
        ZStack {
            Color.black
            if loadedURL == url, let uiImage {
                ZoomableImageScrollView(image: uiImage)
            } else if loadedURL == url, failed {
                Image(systemName: "photo")
                    .font(.system(size: 32))
                    .foregroundStyle(.white.opacity(0.6))
            } else {
                ProgressView()
                    .tint(.white)
            }
        }
        .task(id: url) {
            if loadedURL != url {
                uiImage = nil
                failed = false
            }
            let result = await ForumImageCache.shared.load(url: url)
            guard !Task.isCancelled else { return }
            uiImage = result
            failed = result == nil
            loadedURL = url
        }
    }
}

private final class ZoomContainerScrollView: UIScrollView {
    weak var zoomView: UIImageView?

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let zoomView else { return }
        if zoomScale <= minimumZoomScale + 0.01 {
            fitAndCenterImage(zoomView)
        } else {
            centerContent()
        }
    }

    func fitAndCenterImage(_ imageView: UIImageView) {
        let boundsSize = bounds.size
        guard boundsSize.width > 0, boundsSize.height > 0,
              let imgSize = imageView.image?.size,
              imgSize.width > 0, imgSize.height > 0 else {
            return
        }
        let ratio = min(boundsSize.width / imgSize.width, boundsSize.height / imgSize.height)
        let fitted = CGSize(width: imgSize.width * ratio, height: imgSize.height * ratio)
        imageView.frame = CGRect(origin: .zero, size: fitted)
        contentSize = fitted
        centerContent()
    }

    func centerContent() {
        let offsetX = max((bounds.width - contentSize.width) * 0.5, 0)
        let offsetY = max((bounds.height - contentSize.height) * 0.5, 0)
        contentInset = UIEdgeInsets(top: offsetY, left: offsetX, bottom: offsetY, right: offsetX)
    }
}

private struct ZoomableImageScrollView: UIViewRepresentable {
    let image: UIImage

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> ZoomContainerScrollView {
        let scrollView = ZoomContainerScrollView()
        scrollView.backgroundColor = .black
        scrollView.delegate = context.coordinator
        scrollView.minimumZoomScale = 1.0
        scrollView.maximumZoomScale = 4.0
        scrollView.bouncesZoom = true
        scrollView.bounces = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.isScrollEnabled = false

        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = true
        scrollView.addSubview(imageView)
        scrollView.zoomView = imageView

        let doubleTap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleDoubleTap(_:))
        )
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)

        context.coordinator.scrollView = scrollView
        context.coordinator.imageView = imageView
        return scrollView
    }

    func updateUIView(_ uiView: ZoomContainerScrollView, context: Context) {
        if uiView.zoomView?.image !== image {
            uiView.zoomView?.image = image
            uiView.setZoomScale(1.0, animated: false)
            uiView.setNeedsLayout()
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var scrollView: ZoomContainerScrollView?
        weak var imageView: UIImageView?

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            imageView
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            guard let zoomScroll = scrollView as? ZoomContainerScrollView else { return }
            zoomScroll.centerContent()
            // Ở mức 1x tắt scroll ngang của UIScrollView để vuốt qua lại giữa các ảnh trong TabView mượt hơn
            zoomScroll.isScrollEnabled = zoomScroll.zoomScale > 1.02
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let scrollView, let imageView else { return }
            if scrollView.zoomScale > 1.05 {
                scrollView.setZoomScale(1.0, animated: true)
            } else {
                let point = gesture.location(in: imageView)
                let targetScale: CGFloat = 2.5
                let width = scrollView.bounds.width / targetScale
                let height = scrollView.bounds.height / targetScale
                let rect = CGRect(
                    x: point.x - width * 0.5,
                    y: point.y - height * 0.5,
                    width: width,
                    height: height
                )
                scrollView.zoom(to: rect, animated: true)
            }
        }
    }
}

// MARK: - Đăng / sửa bài viết (Giao diện nâng cấp)

struct ForumComposeView: View {
    var editingPost: ForumPostDetail?
    var onSaved: (ForumPostDetail) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var license = LicenseManager.shared

    @State private var title: String = ""
    @State private var content: String = ""
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var pickedImages: [Data] = []
    @State private var isSubmitting: Bool = false
    @State private var errorText: String? = nil

    @FocusState private var activeField: ComposeField?

    private enum ComposeField {
        case title, content
    }

    private var isDark: Bool { colorScheme == .dark }
    private var isVietnamese: Bool {
        language.locale.identifier.lowercased().hasPrefix("vi")
    }
    private var token: String { license.authToken }
    private var hwid: String { license.deviceIdentifier }
    private var isEditing: Bool { editingPost != nil }

    private var cleanTitleCount: Int {
        title.trimmingCharacters(in: .whitespacesAndNewlines).count
    }

    private var canSubmit: Bool {
        !isSubmitting
            && cleanTitleCount >= 4
            && !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ZStack(alignment: .top) {
            TotoroxTheme.pageBackground.ignoresSafeArea()

            VStack(spacing: 0) {
                composeHeader

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) {
                        authorStrip

                        editorCard

                        if !isEditing {
                            imagePickerCard
                        }

                        if let errorText {
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 12))
                                Text(errorText)
                                    .font(.system(size: 12.5))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .foregroundStyle(Color(red: 0.95, green: 0.24, blue: 0.35))
                            .padding(.horizontal, 4)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 32)
                }
                .scrollDismissesKeyboard(.interactively)
                .onTapGesture {
                    activeField = nil
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            }
        }
        .interactiveDismissDisabled(
            isSubmitting || !pickedImages.isEmpty
                || title != (editingPost?.title ?? "")
                || content != (editingPost?.content ?? "")
        )
        .onAppear {
            if let editingPost {
                title = editingPost.title
                content = editingPost.content
            }
        }
        .onChange(of: pickerItems) { items in
            guard !items.isEmpty else { return }
            Task { await appendPickedImages(items) }
        }
    }

    private var composeHeader: some View {
        HStack(spacing: 12) {
            Button {
                TotoroxHaptics.lightTap()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .frame(width: 36, height: 36)
                    .background(TotoroxTheme.cardBackground)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(TotoroxTheme.cardBorderColor, lineWidth: 0.9))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(TotoroxPressScaleStyle())
            .accessibilityLabel(language.text("common.close"))

            Text(isEditing ? language.text("forum.edit_post") : language.text("forum.new_post"))
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(TotoroxTheme.textPrimary)

            Spacer(minLength: 6)

            Button {
                TotoroxHaptics.lightTap()
                activeField = nil
                Task { await submit() }
            } label: {
                HStack(spacing: 5) {
                    if isSubmitting {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(0.75)
                    } else {
                        Image(systemName: isEditing ? "checkmark" : "paperplane.fill")
                            .font(.system(size: 12, weight: .bold))
                    }
                    Text(
                        isEditing
                            ? language.text("common.save")
                            : (isVietnamese ? "Đăng bài" : "Post")
                    )
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8.5)
                .background(
                    canSubmit
                        ? AnyShapeStyle(XianxiaPalette.auroraGradient)
                        : AnyShapeStyle(TotoroxTheme.mintAccent.opacity(0.45))
                )
                .clipShape(Capsule())
                .shadow(
                    color: canSubmit ? XianxiaPalette.emeraldMid.opacity(0.32) : .clear,
                    radius: 6, x: 0, y: 2
                )
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(TotoroxPressScaleStyle())
            .disabled(!canSubmit)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var authorStrip: some View {
        let displayUser = license.username.isEmpty ? "User" : license.username
        return HStack(spacing: 10) {
            TitleAvatarFrameView(
                username: displayUser,
                frame: nil,
                size: 38,
                customImage: CustomAvatarStore.shared.avatarImage(for: license.currentUser?.id),
                avatarUrl: license.currentUser?.avatarUrl,
                animate: true
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(displayUser)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(TotoroxTheme.textPrimary)

                HStack(spacing: 4) {
                    Image(systemName: "globe.asia.australia.fill")
                        .font(.system(size: 10))
                    Text(isVietnamese ? "Hiển thị công khai trên Diễn đàn" : "Visible publicly on Forum")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(TotoroxTheme.mintAccent)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
    }

    private var editorCard: some View {
        let isFocused = activeField != nil
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                TextField(language.text("forum.title_placeholder"), text: $title)
                    .font(.system(size: 16.5, weight: .bold, design: .rounded))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .tint(TotoroxTheme.mintAccent)
                    .focused($activeField, equals: .title)
                    .submitLabel(.next)
                    .onSubmit { activeField = .content }

                HStack {
                    if !title.isEmpty && cleanTitleCount < 4 {
                        Text(isVietnamese ? "Tiêu đề cần tối thiểu 4 ký tự" : "Title requires at least 4 chars")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color(red: 0.95, green: 0.24, blue: 0.35))
                    }
                    Spacer()
                    Text("\(cleanTitleCount)")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(
                            cleanTitleCount >= 4 ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary
                        )
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 10)

            Divider()
                .overlay(TotoroxTheme.dividerColor)
                .padding(.horizontal, 14)

            ZStack(alignment: .topLeading) {
                if content.isEmpty {
                    Text(language.text("forum.content_placeholder"))
                        .font(.system(size: 14.5))
                        .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.65))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 14)
                        .allowsHitTesting(false)
                }

                TextEditor(text: $content)
                    .font(.system(size: 14.5))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .tint(TotoroxTheme.mintAccent)
                    .focused($activeField, equals: .content)
                    .frame(minHeight: 190)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
            }
        }
        .background(TotoroxTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    isFocused
                        ? TotoroxTheme.mintAccent.opacity(0.55)
                        : TotoroxTheme.cardBorderColor,
                    lineWidth: isFocused ? 1.1 : 0.9
                )
        )
        .shadow(color: TotoroxTheme.shadowColor, radius: 6, x: 0, y: 2)
    }

    private var imagePickerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(TotoroxTheme.mintAccent)

                Text(language.text("forum.photos"))
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(TotoroxTheme.textPrimary)

                Spacer(minLength: 0)

                Text("\(pickedImages.count)/4")
                    .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(TotoroxTheme.mintAccent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(TotoroxTheme.mintAccent.opacity(isDark ? 0.16 : 0.10))
                    .clipShape(Capsule())
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(pickedImages.enumerated()), id: \.offset) { index, data in
                        ZStack(alignment: .topTrailing) {
                            if let img = UIImage(data: data) {
                                Image(uiImage: img)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 78, height: 78)
                                    .clipped()
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            Button {
                                TotoroxHaptics.lightTap()
                                pickedImages.remove(at: index)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 17))
                                    .foregroundStyle(.white, Color.black.opacity(0.65))
                            }
                            .buttonStyle(TotoroxPressScaleStyle())
                            .offset(x: 5, y: -5)
                        }
                        .padding(.top, 5)
                        .padding(.trailing, 5)
                    }

                    if pickedImages.count < 4 {
                        PhotosPicker(
                            selection: $pickerItems,
                            maxSelectionCount: max(1, 4 - pickedImages.count),
                            matching: .images
                        ) {
                            VStack(spacing: 5) {
                                Image(systemName: "photo.badge.plus")
                                    .font(.system(size: 20, weight: .semibold))
                                Text(isVietnamese ? "Thêm ảnh" : "Add")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            .foregroundStyle(TotoroxTheme.mintAccent)
                            .frame(width: 78, height: 78)
                            .background(TotoroxTheme.searchBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(
                                        TotoroxTheme.mintAccent.opacity(0.45),
                                        style: StrokeStyle(lineWidth: 1.1, dash: [5, 3])
                                    )
                            )
                        }
                        .buttonStyle(TotoroxPressScaleStyle())
                        .padding(.top, 5)
                    }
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
    }

    private func appendPickedImages(_ items: [PhotosPickerItem]) async {
        let remaining = max(0, 4 - pickedImages.count)
        guard remaining > 0 else {
            await MainActor.run { pickerItems = [] }
            return
        }

        var newlyAdded: [Data] = []
        for item in items.prefix(remaining) {
            guard let raw = try? await item.loadTransferable(type: Data.self) else { continue }
            if let compressed = await ForumImageTool.compressedJPEG(from: raw), !Task.isCancelled {
                newlyAdded.append(compressed)
            }
        }

        await MainActor.run {
            pickedImages.append(contentsOf: newlyAdded)
            pickerItems = []
        }
    }

    private func submit() async {
        guard canSubmit else { return }
        isSubmitting = true
        errorText = nil
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanContent = content.trimmingCharacters(in: .whitespacesAndNewlines)

        if let editingPost {
            let res = await APIService.shared.updateForumPost(
                postId: editingPost.id,
                title: cleanTitle,
                content: cleanContent,
                token: token,
                hwid: hwid
            )
            switch res {
            case .success(let resp):
                TotoroxHaptics.success()
                onSaved(resp.post)
                dismiss()
            case .failure(let err):
                errorText = err.localizedDescription
            }
        } else {
            let base64Images = pickedImages.map { $0.base64EncodedString() }
            let res = await APIService.shared.createForumPost(
                title: cleanTitle,
                content: cleanContent,
                imagesBase64: base64Images,
                token: token,
                hwid: hwid
            )
            switch res {
            case .success(let resp):
                TotoroxHaptics.success()
                onSaved(resp.post)
                dismiss()
            case .failure(let err):
                errorText = err.localizedDescription
            }
        }
        isSubmitting = false
    }
}

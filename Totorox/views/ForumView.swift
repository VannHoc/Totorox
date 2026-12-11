import SwiftUI
import UIKit
import PhotosUI

// MARK: - Diễn đàn: danh sách bài, chi tiết, đăng bài

/// Nén ảnh trước khi tải lên (giới hạn cạnh dài + JPEG) để nhẹ băng thông.
enum ForumImageTool {
    static func compressedJPEG(from data: Data, maxSide: CGFloat = 1600) -> Data? {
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

struct ForumBoardView: View {
    @Binding var composeRequested: Bool

    @Environment(\.appLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var license = LicenseManager.shared
    @StateObject private var vm = ForumBoardViewModel()

    @State private var openPost: ForumPostSummary? = nil
    @State private var showCompose: Bool = false

    private var isDark: Bool { colorScheme == .dark }

    private var likeHeartColor: Color {
        Color(red: 0.95, green: 0.24, blue: 0.35)
    }
    private var isVietnamese: Bool {
        language.locale.identifier.lowercased().hasPrefix("vi")
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 10) {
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
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 40)
                } else if vm.posts.isEmpty {
                    statusState(
                        icon: "text.bubble",
                        message: language.text("forum.empty"),
                        loading: false
                    )
                    .padding(.top, 56)
                } else {
                    ForEach(vm.posts) { post in
                        Button {
                            TotoroxHaptics.lightTap()
                            openPost = post
                        } label: {
                            forumCard(post)
                        }
                        .buttonStyle(.plain)
                        .onAppear {
                            if post.id == vm.posts.last?.id {
                                Task { await vm.loadMore() }
                            }
                        }
                    }

                    if vm.isLoadingMore {
                        ProgressView()
                            .tint(TotoroxTheme.mintAccent)
                            .padding(.vertical, 14)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 28)
        }
        .refreshable {
            await vm.refresh()
        }
        .task {
            await vm.loadFirstIfNeeded()
        }
        .onChange(of: composeRequested) { requested in
            if requested {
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
        .fullScreenCover(isPresented: $showCompose) {
            ForumComposeView(editingPost: nil) { created in
                Task { await vm.refresh() }
                _ = created
            }
        }
    }

    private func forumCard(_ post: ForumPostSummary) -> some View {
        HStack(alignment: .top, spacing: 10) {
            TitleAvatarFrameView(
                username: post.username,
                frame: post.frame,
                size: 34,
                avatarUrl: post.avatarUrl,
                animate: true
            )

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(post.username)
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .lineLimit(1)

                    if let frame = post.frame {
                        TitleBadgePillView(frame: frame, compact: true, animate: true)
                    }

                    Spacer(minLength: 4)

                    if post.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(TotoroxTheme.mintAccent)
                    }
                }

                Text(post.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Divider()
                    .overlay(TotoroxTheme.dividerColor)
                    .padding(.top, 2)

                HStack(spacing: 8) {
                    HStack(spacing: 4) {
                        Image(systemName: post.isLiked ? "heart.fill" : "heart")
                            .font(.system(size: 11.5, weight: .bold))
                        Text("\(post.likeCount)")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                    }
                    .foregroundStyle(post.isLiked ? likeHeartColor : TotoroxTheme.textSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        post.isLiked
                            ? likeHeartColor.opacity(isDark ? 0.20 : 0.11)
                            : TotoroxTheme.searchBackground
                    )
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                post.isLiked ? likeHeartColor.opacity(0.35) : Color.clear,
                                lineWidth: 0.8
                            )
                    )

                    HStack(spacing: 4) {
                        Image(systemName: "text.bubble.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(
                                post.commentCount > 0 ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary
                            )
                        Text("\(post.commentCount)")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(TotoroxTheme.searchBackground)
                    .clipShape(Capsule())

                    Spacer(minLength: 0)

                    Text(post.createdAtVn)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(TotoroxTheme.cardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    post.isPinned
                        ? TotoroxTheme.mintAccent.opacity(isDark ? 0.40 : 0.26)
                        : TotoroxTheme.cardBorderColor,
                    lineWidth: post.isPinned ? 1 : 0.8
                )
        )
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

// MARK: - Chi tiết bài

struct ForumPostDetailView: View {
    let summary: ForumPostSummary
    var onChanged: (ForumPostDetail) -> Void
    var onDeleted: (Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme

    @State private var post: ForumPostDetail? = nil
    @State private var isLoading: Bool = true
    @State private var errorText: String? = nil

    @State private var likeBusy: Bool = false
    @State private var commentDraft: String = ""
    @State private var replyTarget: ForumComment? = nil
    @State private var isSendingComment: Bool = false
    @State private var composeError: String? = nil

    @State private var showEdit: Bool = false
    @State private var showDeleteConfirm: Bool = false
    @State private var showReportDialog: Bool = false
    @State private var reportCommentTarget: ForumComment? = nil

    @State private var previewImage: ForumImagePreview? = nil
    @State private var editingComment: ForumComment? = nil
    @State private var editingCommentText: String = ""
    @State private var deletingComment: ForumComment? = nil

    private var isDark: Bool { colorScheme == .dark }

    private var likeHeartColor: Color {
        Color(red: 0.95, green: 0.24, blue: 0.35)
    }
    private var isVietnamese: Bool {
        language.locale.identifier.lowercased().hasPrefix("vi")
    }
    private var token: String { LicenseManager.shared.authToken }
    private var hwid: String { LicenseManager.shared.deviceIdentifier }

    var body: some View {
        ZStack(alignment: .top) {
            TotoroxTheme.pageBackground.ignoresSafeArea()

            VStack(spacing: 0) {
                header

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
                            .buttonStyle(.plain)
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
        .fullScreenCover(isPresented: $showEdit) {
            if let current = post {
                ForumComposeView(
                    editingPost: current
                ) { updated in
                    post = updated
                    onChanged(updated)
                }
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
        .sheet(item: $previewImage) { preview in
            ZStack {
                Color.black.ignoresSafeArea()
                CachedRemoteImage(url: preview.url) {
                    ProgressView().tint(.white)
                }
                .padding(.vertical, 24)
            }
            .overlay(alignment: .topTrailing) {
                Button {
                    previewImage = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(16)
                }
                .buttonStyle(.plain)
            }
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
            }
            .buttonStyle(.plain)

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
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func content(_ post: ForumPostDetail) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    TitleAvatarFrameView(
                        username: post.username,
                        frame: post.frame,
                        size: 38,
                        avatarUrl: post.avatarUrl,
                        animate: true
                    )
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(post.username)
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundStyle(TotoroxTheme.textPrimary)
                                .lineLimit(1)
                            if let frame = post.frame {
                                TitleBadgePillView(frame: frame, compact: true, animate: true)
                            }
                        }
                        Text(post.createdAtVn)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                    }
                    Spacer(minLength: 4)
                    if post.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(TotoroxTheme.mintAccent)
                    }
                }

                Text(post.title)
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(post.content)
                    .font(.system(size: 14.5))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)

                if !post.images.isEmpty {
                    ForumImageGrid(images: post.images) { url in
                        previewImage = ForumImagePreview(url: url)
                    }
                }

                HStack(spacing: 10) {
                    Button {
                        TotoroxHaptics.lightTap()
                        Task { await toggleLike() }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: post.isLiked ? "heart.fill" : "heart")
                                .font(.system(size: 13.5, weight: .bold))
                            Text("\(post.likeCount)")
                                .font(.system(size: 13, weight: .bold, design: .rounded))
                        }
                        .foregroundStyle(post.isLiked ? likeHeartColor : TotoroxTheme.textSecondary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .background(
                            post.isLiked
                                ? likeHeartColor.opacity(isDark ? 0.22 : 0.12)
                                : TotoroxTheme.searchBackground
                        )
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    post.isLiked ? likeHeartColor.opacity(0.40) : Color.clear,
                                    lineWidth: 0.9
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(likeBusy)

                    HStack(spacing: 5) {
                        Image(systemName: "text.bubble.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(TotoroxTheme.mintAccent)
                        Text("\(post.commentCount)")
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .foregroundStyle(TotoroxTheme.textPrimary)
                    }
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
                    .background(TotoroxTheme.searchBackground)
                    .clipShape(Capsule())

                    Button {
                        TotoroxHaptics.lightTap()
                        reportCommentTarget = nil
                        showReportDialog = true
                    } label: {
                        Image(systemName: "flag")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .background(TotoroxTheme.searchBackground)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Spacer(minLength: 0)
                }

                Divider().background(TotoroxTheme.dividerColor)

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
                        .padding(.vertical, 8)
                } else {
                    VStack(spacing: 10) {
                        ForEach(post.comments) { comment in
                            commentRow(comment, isReply: false)
                            ForEach(comment.replies ?? []) { reply in
                                commentRow(reply, isReply: true)
                            }
                        }
                    }
                }

                if let composeError {
                    Text(composeError)
                        .font(.system(size: 12))
                        .foregroundStyle(TotoroxTheme.badgeText)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 20)
        }
    }

    private func commentRow(_ comment: ForumComment, isReply: Bool) -> some View {
        HStack(alignment: .top, spacing: 9) {
            TitleAvatarFrameView(
                username: comment.username,
                frame: comment.frame,
                size: isReply ? 24 : 28,
                avatarUrl: comment.avatarUrl,
                animate: true
            )
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(comment.username)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .lineLimit(1)
                    if let frame = comment.frame {
                        TitleBadgePillView(frame: frame, compact: true, animate: true)
                    }
                    Spacer(minLength: 0)
                    Text(comment.createdAtVn)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                    Menu {
                        Button(language.text("forum.reply")) {
                            replyTarget = comment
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
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                            .padding(.leading, 4)
                    }
                }

                Text(comment.content)
                    .font(.system(size: 13))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.leading, isReply ? 26 : 0)
        .padding(.vertical, 4)
    }

    private var commentComposer: some View {
        VStack(spacing: 6) {
            if let replyTarget {
                HStack(spacing: 6) {
                    Text("\(language.text("forum.reply")) @\(replyTarget.username)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(TotoroxTheme.mintAccent)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Button {
                        self.replyTarget = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
            }

            HStack(spacing: 8) {
                TextField(
                    language.text("forum.comment_placeholder"),
                    text: $commentDraft,
                    axis: .vertical
                )
                .font(.system(size: 13.5))
                .lineLimit(1...4)
                .foregroundStyle(TotoroxTheme.textPrimary)
                .tint(TotoroxTheme.mintAccent)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(TotoroxTheme.searchBackground)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                Button {
                    TotoroxHaptics.lightTap()
                    Task { await sendComment() }
                } label: {
                    if isSendingComment {
                        ProgressView().tint(.white).scaleEffect(0.8)
                            .frame(width: 34, height: 34)
                            .background(TotoroxTheme.mintAccent)
                            .clipShape(Circle())
                    } else {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(TotoroxTheme.mintAccent)
                            .clipShape(Circle())
                    }
                }
                .buttonStyle(.plain)
                .disabled(isSendingComment || commentDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .opacity(commentDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.55 : 1)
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

private struct ForumImageGrid: View {
    let images: [ForumPostImage]
    var onTap: (URL) -> Void

    private var columns: [GridItem] {
        let count = images.count == 1 ? 1 : 2
        return Array(repeating: GridItem(.flexible(), spacing: 6), count: count)
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 6) {
            ForEach(images) { image in
                if let url = APIService.shared.titleFrameImageURL(relativePath: image.url) {
                    Button {
                        TotoroxHaptics.lightTap()
                        onTap(url)
                    } label: {
                        CachedRemoteImage(url: url) {
                            Rectangle().fill(TotoroxTheme.searchBackground)
                        }
                        .frame(height: images.count == 1 ? 220 : 132)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - Đăng / sửa bài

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

    private var isVietnamese: Bool {
        language.locale.identifier.lowercased().hasPrefix("vi")
    }
    private var token: String { license.authToken }
    private var hwid: String { license.deviceIdentifier }
    private var isEditing: Bool { editingPost != nil }

    private var canSubmit: Bool {
        !isSubmitting
            && title.trimmingCharacters(in: .whitespacesAndNewlines).count >= 4
            && !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ZStack(alignment: .top) {
            TotoroxTheme.pageBackground.ignoresSafeArea()

            VStack(spacing: 0) {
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
                    }
                    .buttonStyle(.plain)

                    Text(isEditing ? language.text("forum.edit_post") : language.text("forum.new_post"))
                        .font(.system(size: 16.5, weight: .bold, design: .rounded))
                        .foregroundStyle(TotoroxTheme.textPrimary)

                    Spacer(minLength: 6)

                    Button {
                        TotoroxHaptics.lightTap()
                        Task { await submit() }
                    } label: {
                        if isSubmitting {
                            ProgressView().tint(.white).scaleEffect(0.8)
                                .frame(width: 34, height: 34)
                                .background(TotoroxTheme.mintAccent)
                                .clipShape(Circle())
                        } else {
                            Image(systemName: "paperplane.fill")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 34, height: 34)
                                .background(TotoroxTheme.mintAccent)
                                .clipShape(Circle())
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSubmit)
                    .opacity(canSubmit ? 1 : 0.55)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) {
                        TextField(language.text("forum.title_placeholder"), text: $title)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(TotoroxTheme.textPrimary)
                            .tint(TotoroxTheme.mintAccent)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 12)
                            .background(TotoroxTheme.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(TotoroxTheme.cardBorderColor, lineWidth: 0.9)
                            )

                        TextEditor(text: $content)
                            .font(.system(size: 14.5))
                            .foregroundStyle(TotoroxTheme.textPrimary)
                            .tint(TotoroxTheme.mintAccent)
                            .frame(minHeight: 180)
                            .scrollContentBackground(.hidden)
                            .padding(9)
                            .background(TotoroxTheme.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(TotoroxTheme.cardBorderColor, lineWidth: 0.9)
                            )
                            .overlay(alignment: .topLeading) {
                                if content.isEmpty {
                                    Text(language.text("forum.content_placeholder"))
                                        .font(.system(size: 14.5))
                                        .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.7))
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 17)
                                        .allowsHitTesting(false)
                                }
                            }

                        if !isEditing {
                            imagePickerSection
                        }

                        if let errorText {
                            Text(errorText)
                                .font(.system(size: 12.5))
                                .foregroundStyle(TotoroxTheme.badgeText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 30)
                }
            }
        }
        .onAppear {
            if let editingPost {
                title = editingPost.title
                content = editingPost.content
            }
        }
        .onChange(of: pickerItems) { items in
            Task { await loadPickedImages(items) }
        }
    }

    private var imagePickerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(language.text("forum.photos"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(TotoroxTheme.textSecondary)
                Text("\(pickedImages.count)/4")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(TotoroxTheme.mintAccent)
                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                ForEach(Array(pickedImages.enumerated()), id: \.offset) { index, data in
                    ZStack(alignment: .topTrailing) {
                        if let img = UIImage(data: data) {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 66, height: 66)
                                .clipped()
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        Button {
                            pickedImages.remove(at: index)
                            if index < pickerItems.count {
                                pickerItems.remove(at: index)
                            }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 15))
                                .foregroundStyle(.white, Color.black.opacity(0.55))
                        }
                        .buttonStyle(.plain)
                        .offset(x: 5, y: -5)
                    }
                }

                if pickedImages.count < 4 {
                    PhotosPicker(
                        selection: $pickerItems,
                        maxSelectionCount: 4,
                        matching: .images
                    ) {
                        VStack(spacing: 3) {
                            Image(systemName: "photo.badge.plus")
                                .font(.system(size: 17, weight: .semibold))
                            Text(isVietnamese ? "Thêm ảnh" : "Add")
                                .font(.system(size: 9.5, weight: .semibold))
                        }
                        .foregroundStyle(TotoroxTheme.mintAccent)
                        .frame(width: 66, height: 66)
                        .background(TotoroxTheme.searchBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(
                                    TotoroxTheme.mintAccent.opacity(0.35),
                                    style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                                )
                        )
                    }
                }
            }
        }
    }

    private func loadPickedImages(_ items: [PhotosPickerItem]) async {
        var result: [Data] = []
        for item in items.prefix(4) {
            guard let raw = try? await item.loadTransferable(type: Data.self) else { continue }
            if let compressed = ForumImageTool.compressedJPEG(from: raw) {
                result.append(compressed)
            }
        }
        await MainActor.run {
            pickedImages = result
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

private struct ForumImagePreview: Identifiable {
    let id = UUID()
    let url: URL
}

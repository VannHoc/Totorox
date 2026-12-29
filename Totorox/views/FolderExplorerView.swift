import SwiftUI
import UniformTypeIdentifiers

struct ClipboardItem {
    let urls: [URL]
    let isCut: Bool

    init(url: URL, isCut: Bool) {
        self.urls = [url]
        self.isCut = isCut
    }

    init(urls: [URL], isCut: Bool) {
        self.urls = urls
        self.isCut = isCut
    }
}

enum FolderSortOption: String, CaseIterable, Identifiable {
    case nameAsc = "Tên (A → Z)"
    case nameDesc = "Tên (Z → A)"
    case userAppsFirst = "Ứng dụng ngoài trước"
    case dateDesc = "Ngày sửa đổi (Mới nhất)"

    var id: String { rawValue }

    func displayTitle(language: AppLanguage) -> String {
        switch self {
        case .nameAsc: return language.text("folders.sort.name_asc")
        case .nameDesc: return language.text("folders.sort.name_desc")
        case .userAppsFirst: return language.text("folders.sort.user_apps_first")
        case .dateDesc: return language.text("folders.sort.date_desc")
        }
    }
}

// MARK: - DirectoryViewModel (Pure Read-Only Disk Directory Browser by Absolute Path)

@MainActor
final class DirectoryViewModel: ObservableObject {
    @Published private(set) var entries: [FileEntry] = []
    @Published var isLoading: Bool = false
    /// True khi lần đọc cuối bị sandbox denial. Khác với "thư mục rỗng thật".
    @Published private(set) var readDenied: Bool = false
    private(set) var activeCanonicalPath: String = ""
    private var loadTask: Task<Void, Never>? = nil

    func cancelPendingLoad() {
        loadTask?.cancel()
        loadTask = nil
    }

    /// Strictly Read-Only directory loader. Never executes mkdir/copyItem/moveItem
    /// and never invokes AppContainerScanner. Cancels stale loads when navigating rapidly
    /// and clears old entries before assigning fresh results from disk.
    func loadDirectory(at url: URL, forceRefresh: Bool = false) {
        let path = url.path
        let canonPath = ContainerMetadataCache.canonicalPath(path)

        loadTask?.cancel()
        loadTask = nil

        if activeCanonicalPath != canonPath {
            entries.removeAll()
            activeCanonicalPath = canonPath
        }

        // 0ms Instant Cache Hit (including valid empty directories `[]`)
        if !forceRefresh, let cached = ContainerMetadataCache.shared.cachedList(for: canonPath) {
            entries.removeAll()
            entries = cached
            readDenied = false
            isLoading = false

            // Background read-only verification
            loadTask = Task.detached(priority: .utility) {
                guard !Task.isCancelled else { return }
                let outcome = SecurityScopedFolderManager.shared.withScopedAccess(for: url) {
                    ContainerStore.readDirectoryOutcome(at: path)
                }
                guard !Task.isCancelled else { return }
                switch outcome {
                case .entries(let loaded):
                    ContainerMetadataCache.shared.storeList(loaded, for: canonPath)
                    if loaded != cached {
                        await MainActor.run {
                            guard !Task.isCancelled, self.activeCanonicalPath == canonPath else { return }
                            self.entries.removeAll()
                            self.entries = loaded
                            self.readDenied = false
                        }
                    }
                case .denied(_):
                    // Không cache danh sách rỗng sinh ra bởi lỗi grant.
                    ContainerMetadataCache.shared.removeList(for: canonPath)
                    await MainActor.run {
                        guard !Task.isCancelled, self.activeCanonicalPath == canonPath else { return }
                        self.readDenied = true
                    }
                }
            }
            return
        }

        entries.removeAll()
        readDenied = false
        isLoading = true

        loadTask = Task.detached(priority: .userInitiated) {
            guard !Task.isCancelled else { return }
            let outcome = SecurityScopedFolderManager.shared.withScopedAccess(for: url) {
                ContainerStore.readDirectoryOutcome(at: path)
            }
            guard !Task.isCancelled else { return }
            switch outcome {
            case .entries(let loaded):
                ContainerMetadataCache.shared.storeList(loaded, for: canonPath)
                await MainActor.run {
                    guard !Task.isCancelled, self.activeCanonicalPath == canonPath else { return }
                    self.entries.removeAll()
                    self.entries = loaded
                    self.readDenied = false
                    self.isLoading = false
                }
            case .denied(_):
                ContainerMetadataCache.shared.removeList(for: canonPath)
                await MainActor.run {
                    guard !Task.isCancelled, self.activeCanonicalPath == canonPath else { return }
                    self.entries.removeAll()
                    self.readDenied = true
                    self.isLoading = false
                }
            }
        }
    }
}

/// Isolated observable model for file-operation progress so rapid progress ticks
/// only re-render the progress banner instead of re-evaluating the entire file list.
@MainActor
final class FolderTaskProgressModel: ObservableObject {
    @Published var title: String? = nil
    @Published var subtitle: String = ""
    @Published var completedCount: Int = 0
    @Published var totalCount: Int = 0
    @Published var currentFileBytesCopied: Int64 = 0
    @Published var currentFileTotalBytes: Int64 = 0
    @Published var isCancelling: Bool = false

    private var activeTask: Task<Void, Never>? = nil

    var isRunning: Bool {
        title != nil
    }

    func begin(title: String, subtitle: String, totalCount: Int = 0) {
        self.title = title
        self.subtitle = subtitle
        self.completedCount = 0
        self.totalCount = totalCount
        self.currentFileBytesCopied = 0
        self.currentFileTotalBytes = 0
        self.isCancelling = false
    }

    func attach(_ task: Task<Void, Never>) {
        activeTask = task
    }

    func update(completed: Int, total: Int? = nil, subtitle: String? = nil) {
        self.completedCount = completed
        self.currentFileBytesCopied = 0
        self.currentFileTotalBytes = 0
        if let total {
            self.totalCount = total
        }
        if let subtitle {
            self.subtitle = subtitle
        }
    }

    func updateBytes(copied: Int64, total: Int64, fileName: String) {
        self.currentFileBytesCopied = copied
        self.currentFileTotalBytes = total
        if total > 0 {
            let copiedStr = ByteCountFormatter.string(fromByteCount: copied, countStyle: .file)
            let totalStr = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
            if totalCount > 1 {
                self.subtitle = "\(completedCount)/\(totalCount) · \(copiedStr) / \(totalStr) — \(fileName)"
            } else {
                self.subtitle = "\(copiedStr) / \(totalStr) — \(fileName)"
            }
        }
    }

    func cancelCurrentTask() {
        isCancelling = true
        activeTask?.cancel()
    }

    func finish() {
        activeTask = nil
        title = nil
        subtitle = ""
        completedCount = 0
        totalCount = 0
        currentFileBytesCopied = 0
        currentFileTotalBytes = 0
        isCancelling = false
    }
}

private struct FolderTaskProgressBanner: View {
    @ObservedObject var progress: FolderTaskProgressModel
    let language: AppLanguage

    var body: some View {
        if let title = progress.title {
            let fraction: Double? = {
                if progress.totalCount > 0 {
                    let fileFrac: Double = progress.currentFileTotalBytes > 0
                        ? min(max(Double(progress.currentFileBytesCopied) / Double(progress.currentFileTotalBytes), 0), 1)
                        : 0
                    let effective = (Double(progress.completedCount) + fileFrac) / Double(progress.totalCount)
                    return min(max(effective, 0.02), 1.0)
                }
                if progress.currentFileTotalBytes > 0 {
                    let f = Double(progress.currentFileBytesCopied) / Double(progress.currentFileTotalBytes)
                    return min(max(f, 0.02), 1.0)
                }
                return nil
            }()

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    ProgressView()
                        .scaleEffect(0.85)
                        .tint(TotoroxTheme.mintAccent)

                    Text(title)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer()

                    if let frac = fraction {
                        Text("\(Int(frac * 100))%")
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundStyle(TotoroxTheme.mintAccent)
                    } else if progress.completedCount > 0 {
                        Text(language.text("common.items_count", progress.completedCount))
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundStyle(TotoroxTheme.mintAccent)
                    }

                    Button {
                        progress.cancelCurrentTask()
                    } label: {
                        Text(progress.isCancelling
                             ? language.text("folders.task.cancelling")
                             : language.text("common.cancel"))
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Color.red)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.red.opacity(0.12))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                    .disabled(progress.isCancelling)
                }

                TotoroxLinearProgressBar(
                    fraction: fraction,
                    accentColor: TotoroxTheme.mintAccent,
                    height: 6
                )

                if !progress.subtitle.isEmpty {
                    Text(progress.subtitle)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(TotoroxTheme.mintAccent.opacity(0.10))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(TotoroxTheme.mintAccent.opacity(0.35), lineWidth: 1)
            )
            .padding(.horizontal, 14)
            .padding(.top, 2)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

/// Progress bar for the full container scan. Shown on both the folder tab and
/// the installed-app picker; hidden as soon as the scan finishes or when the
/// result came from the in-memory cache.
struct ContainerScanProgressBanner: View {
    @ObservedObject private var scanner = AppContainerScanner.shared
    let language: AppLanguage

    private var fraction: Double? {
        guard scanner.scanTotal > 0 else { return nil }
        return min(max(Double(scanner.scanCompleted) / Double(scanner.scanTotal), 0.02), 1.0)
    }

    var body: some View {
        if scanner.isScanning {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(TotoroxTheme.mintAccent)

                    Text(language.text("scanner.scanning"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 8)

                    if let fraction {
                        HStack(spacing: 4) {
                            Text("\(scanner.scanCompleted)/\(scanner.scanTotal)")
                                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(TotoroxTheme.textSecondary)
                            Text("·")
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.6))
                            Text("\(Int(fraction * 100))%")
                                .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(TotoroxTheme.mintAccent)
                        }
                    }
                }

                TotoroxLinearProgressBar(
                    fraction: fraction,
                    accentColor: TotoroxTheme.mintAccent,
                    height: 5
                )
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(TotoroxTheme.mintAccent.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(TotoroxTheme.mintAccent.opacity(0.25), lineWidth: 0.8)
            )
            .padding(.horizontal, 14)
            .padding(.vertical, 2)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

// MARK: - AppListViewModel (Dedicated App Container List ViewModel for /var/mobile/Containers/Data/Application)

@MainActor
final class AppListViewModel: ObservableObject {
    @Published private(set) var entries: [FileEntry] = []
    @Published var isLoading: Bool = false

    static func fileEntries(from apps: [AppContainerInfo]) -> [FileEntry] {
        let mapped = apps.map { app in
            FileEntry(
                name: app.udid,
                path: app.dataPath,
                isDirectory: true,
                size: -1,
                modifiedAt: nil,
                createdAt: nil,
                isSymlink: false,
                posixPermissions: 0o755,
                childCount: nil,
                appName: app.appName,
                bundleID: app.bundleID,
                appIcon: app.appIcon,
                isAppContainer: true,
                shortUUID: app.shortUDID
            )
        }
        return ContainerStore.sortedEntries(mapped)
    }

    func loadAppContainers(forceRefresh: Bool = false) {
        let canonRoot = "/var/mobile/Containers/Data/Application"

        // 1. If full scan is already complete and apps are available, use them immediately
        if !forceRefresh && AppContainerScanner.shared.hasCompletedFullScan && !AppContainerScanner.shared.apps.isEmpty {
            self.entries = Self.fileEntries(from: AppContainerScanner.shared.apps)
            self.isLoading = false
            return
        }

        // 2. Full scan đã xong trước đó trong cùng phiên: dùng cache, không quét lại.
        if !forceRefresh,
           AppContainerScanner.shared.hasCompletedFullScan,
           let cached = ContainerMetadataCache.shared.cachedList(for: canonRoot),
           !cached.isEmpty {
            self.entries = cached
            self.isLoading = false
            return
        }

        // 3. Chưa quét full (hoặc force): giữ danh sách rỗng, hiện progress,
        //    chỉ gán entries sau khi scanAllContainers trả về kết quả cuối.
        self.entries = []
        self.isLoading = true
        Task.detached(priority: .userInitiated) {
            let apps = await AppContainerScanner.shared.scanAllContainers(forceRefresh: forceRefresh)
            let finalEntries = ContainerMetadataCache.shared.rebuildApplicationDirectoryListCache()
            await MainActor.run {
                if !finalEntries.isEmpty {
                    self.entries = finalEntries
                } else if !apps.isEmpty {
                    self.entries = Self.fileEntries(from: apps)
                }
                self.isLoading = false
            }
        }
    }

    func applyUpdatedCacheIfNeeded() {
        // Không đổ snapshot tạm vào UI — chỉ áp dụng sau khi quét full xong.
        guard AppContainerScanner.shared.hasCompletedFullScan else { return }
        let updated = ContainerMetadataCache.shared.rebuildApplicationDirectoryListCache()
        if !updated.isEmpty {
            if updated != entries {
                entries = updated
            }
        } else if !AppContainerScanner.shared.apps.isEmpty {
            let mapped = Self.fileEntries(from: AppContainerScanner.shared.apps)
            if mapped != entries {
                entries = mapped
            }
        }
        if AppContainerScanner.shared.hasCompletedFullScan {
            isLoading = false
        }
    }
}

struct FolderExplorerView: View {
    @Environment(\.appLanguage) private var language
    @ObservedObject private var themeManager = ThemeManager.shared
    @StateObject private var directoryVM = DirectoryViewModel()
    @StateObject private var appListVM = AppListViewModel()
    @StateObject private var taskProgress = FolderTaskProgressModel()
    @State private var currentURL: URL
    @State private var searchText: String = ""
    @State private var sortOption: FolderSortOption = .nameAsc

    // Multi-select state (strictly restricted to inside an app's container directory)
    @State private var isSelectionMode: Bool = false
    @State private var selectedPaths: Set<String> = []
    @State private var showBatchDeleteConfirmation: Bool = false

    private var isAtAppContainersRoot: Bool {
        ContainerMetadataCache.isApplicationContainersRoot(currentURL.path)
    }

    private var canMultiSelectHere: Bool {
        ContainerMetadataCache.isInsideApplicationContainer(currentURL.path)
    }

    private var entries: [FileEntry] {
        isAtAppContainersRoot ? appListVM.entries : directoryVM.entries
    }

    private var isLoading: Bool {
        isAtAppContainersRoot ? appListVM.isLoading : directoryVM.isLoading
    }

    // Clipboard state
    @State private var clipboardItem: ClipboardItem? = nil
    @State private var pasteMergePolicy: FileIOMergePolicy = .mergeOverwrite

    // Scroll restoration & indicators (keyed by canonical directory path)
    @State private var savedScrollItemID: [String: String] = [:]
    @State private var pendingScrollToID: String? = nil

    // Dialogs & Modals
    @State private var showNewFolderDialog = false
    @State private var newFolderName: String = ""
    @State private var showRenameDialog = false
    @State private var itemToRename: FileEntry? = nil
    @State private var newRenameName: String = ""
    @State private var showDeleteConfirmation = false
    @State private var itemToDelete: FileEntry? = nil
    @State private var showOperationError = false
    @State private var operationErrorMessage: String = ""
    @State private var showShareSheet = false
    @State private var shareItems: [URL] = []
    @State private var showImportPicker = false

    // Inspector & Archive Extraction
    @State private var inspectingEntry: FileEntry? = nil
    @State private var selectedArchiveForExtraction: FileEntry? = nil

    // Conflict & Outcome modals
    @State private var activeConflict: FileConflictInfo? = nil
    @State private var outcomeResult: FileIOResultWrapper? = nil

    private var canGoBack: Bool {
        ContainerMetadataCache.canonicalPath(currentURL.path) != "/"
    }

    private func dismissSearchKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    init(initialURL: URL? = nil) {
        let baseDir: URL
        if let initial = initialURL {
            baseDir = initial
        } else {
            baseDir = URL(fileURLWithPath: ContainerStore.appDataRoot)
        }
        _currentURL = State(initialValue: baseDir)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top Action & Breadcrumb Header
            VStack(spacing: 8) {
                // Top controls
                HStack(spacing: 5) {
                    // Backward Button
                    Button {
                        if canGoBack {
                            navigateBack()
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 12, weight: .bold))
                            Text(language.text("folders.nav_back"))
                                .font(.system(size: 12.5, weight: .semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .foregroundStyle(canGoBack ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary.opacity(0.35))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(TotoroxTheme.searchBackground)
                        .clipShape(Capsule())
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                    .disabled(!canGoBack)

                    // Quick location shortcuts (chỉ giữ Documents & Containers AppData)
                    Menu {
                        Button {
                            navigateTo(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!)
                        } label: {
                            Label(language.text("folders.quick.documents"), systemImage: "doc.fill")
                        }
                        Button {
                            let containers = URL(fileURLWithPath: ContainerStore.appDataRoot)
                            navigateTo(containers)
                        } label: {
                            Label(language.text("folders.quick.containers"), systemImage: "app.dashed")
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "folder.badge.gearshape")
                                .font(.system(size: 12))
                                .foregroundStyle(TotoroxTheme.mintAccent)
                            Text(language.text("folders.quick_locations"))
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(TotoroxTheme.textPrimary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.78)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(TotoroxTheme.textSecondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(TotoroxTheme.searchBackground)
                        .clipShape(Capsule())
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(TotoroxPressScaleStyle())

                    Spacer(minLength: 2)

                    // Sort Menu Button
                    Menu {
                        Picker(language.text("folders.sort_by"), selection: $sortOption) {
                            ForEach(FolderSortOption.allCases) { option in
                                Text(option.displayTitle(language: language)).tag(option)
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(sortOption == .nameAsc ? TotoroxTheme.textPrimary : TotoroxTheme.mintAccent)
                            .frame(width: 31, height: 31)
                            .background(TotoroxTheme.searchBackground)
                            .clipShape(Circle())
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                    .accessibilityLabel(language.text("folders.sort_by"))

                    // New Folder Button
                    Button {
                        newFolderName = ""
                        showNewFolderDialog = true
                    } label: {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(TotoroxTheme.textPrimary)
                            .frame(width: 31, height: 31)
                            .background(TotoroxTheme.searchBackground)
                            .clipShape(Circle())
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                    .accessibilityLabel(language.text("folders.new_folder.title"))

                    // Import File Button
                    Button {
                        showImportPicker = true
                    } label: {
                        Image(systemName: "square.and.arrow.down")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(TotoroxTheme.textPrimary)
                            .frame(width: 31, height: 31)
                            .background(TotoroxTheme.searchBackground)
                            .clipShape(Circle())
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                    .accessibilityLabel(language.text("folders.import_file"))

                    // Multi-select toggle (ONLY inside an app container)
                    if canMultiSelectHere {
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                isSelectionMode.toggle()
                                if !isSelectionMode {
                                    selectedPaths.removeAll()
                                }
                            }
                        } label: {
                            Image(systemName: isSelectionMode ? "checkmark.circle.fill" : "checkmark.circle")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(isSelectionMode ? .white : TotoroxTheme.textPrimary)
                                .frame(width: 31, height: 31)
                                .background(isSelectionMode ? TotoroxTheme.mintAccent : TotoroxTheme.searchBackground)
                                .clipShape(Circle())
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(TotoroxPressScaleStyle())
                        .accessibilityLabel(language.text("folders.multi.enter_selection"))
                        .accessibilityAddTraits(isSelectionMode ? .isSelected : [])
                    }

                    // Refresh Button
                    Button {
                        loadCurrentDirectory(forceRefresh: true)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(TotoroxTheme.textPrimary)
                            .frame(width: 31, height: 31)
                            .background(TotoroxTheme.searchBackground)
                            .clipShape(Circle())
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                    .accessibilityLabel(language.text("folders.refresh"))
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)

                if isSelectionMode && canMultiSelectHere {
                    HStack(spacing: 10) {
                        Text(language.text("folders.multi.selected_count", Int64(selectedPaths.count)))
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(TotoroxTheme.mintAccent)

                        Spacer()

                        Button {
                            let allVisible = Set(displayedEntries.map { ContainerMetadataCache.canonicalPath($0.path) })
                            if !allVisible.isEmpty && allVisible.isSubset(of: selectedPaths) {
                                selectedPaths.subtract(allVisible)
                            } else {
                                selectedPaths.formUnion(allVisible)
                            }
                        } label: {
                            let allVisible = Set(displayedEntries.map { ContainerMetadataCache.canonicalPath($0.path) })
                            let allSelected = !allVisible.isEmpty && allVisible.isSubset(of: selectedPaths)
                            Text(language.text(allSelected ? "folders.multi.deselect_all" : "folders.multi.select_all"))
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(TotoroxTheme.mintAccent)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(TotoroxTheme.mintAccent.opacity(0.12))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(TotoroxPressScaleStyle())

                        Button {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                isSelectionMode = false
                                selectedPaths.removeAll()
                            }
                        } label: {
                            Text(language.text("common.done"))
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(TotoroxTheme.textSecondary)
                        }
                        .buttonStyle(TotoroxPressScaleStyle())
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 2)
                }

                // Filter search
                TotoroxSearchBar(
                    text: $searchText,
                    placeholder: ContainerMetadataCache.isApplicationContainersRoot(currentURL.path)
                        ? language.text("overwrite.search_apps_placeholder")
                        : language.text("folders.search_in_folder")
                )
                .textInputAutocapitalization(.never)

                // Thanh tiến trình quét container (chỉ hiện khi quét full chưa xong)
                ContainerScanProgressBanner(language: language)

                // Thanh hiển thị tiến trình tác vụ tệp (Copy/Paste, Giải nén, Nhập, Xóa...)
                FolderTaskProgressBanner(progress: taskProgress, language: language)
            }
            .padding(.bottom, 8)
            .background(TotoroxTheme.cardBackground)
            .shadow(color: Color.black.opacity(0.02), radius: 4, x: 0, y: 2)

            // Content List (ScrollView + LazyVStack with stable IDs for 60-120fps)
            ScrollViewReader { scrollProxy in
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 8) {
                        let visibleEntries = displayedEntries
                        if visibleEntries.isEmpty {
                            VStack(spacing: 12) {
                                if isLoading {
                                    ProgressView()
                                        .scaleEffect(1.2)
                                        .padding(.bottom, 4)
                                    Text(language.text("folders.loading_content"))
                                        .font(.system(size: 14))
                                        .foregroundStyle(TotoroxTheme.textSecondary)
                                } else if !isAtAppContainersRoot && directoryVM.readDenied && searchText.isEmpty {
                                    Image(systemName: "lock")
                                        .font(.system(size: 44))
                                        .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.4))
                                    Text(language.text("folders.permission_denied"))
                                        .font(.system(size: 14))
                                        .foregroundStyle(TotoroxTheme.textSecondary)
                                } else {
                                    Image(systemName: searchText.isEmpty ? "folder" : "magnifyingglass")
                                        .font(.system(size: 44))
                                        .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.4))
                                    Text(searchText.isEmpty ? language.text("folders.empty_or_unreadable") : language.text("overwrite.folder.no_match"))
                                        .font(.system(size: 14))
                                        .foregroundStyle(TotoroxTheme.textSecondary)
                                    if !searchText.isEmpty {
                                        TotoroxSearchReset(title: language.text("modstore.search.clear")) {
                                            searchText = ""
                                            dismissSearchKeyboard()
                                        }
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 60)
                        } else {
                            ForEach(visibleEntries, id: \.id) { entry in
                                fileEntryCard(entry)
                                    .id(entry.id)
                            }

                            let fileCount = visibleEntries.filter { !$0.isDirectory }.count
                            let dirCount = visibleEntries.filter { $0.isDirectory }.count
                            Text(language.text("folders.summary_status", visibleEntries.count, fileCount, dirCount))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(TotoroxTheme.textSecondary)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.vertical, 14)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, clipboardItem != nil ? 80 : 20)
                }
                .scrollDismissesKeyboard(.interactively)
                .scrollIndicators(.visible)
                .onChange(of: currentURL) { _ in
                    restoreScrollIfNeeded(using: scrollProxy)
                }
                .onChange(of: entries) { _ in
                    restoreScrollIfNeeded(using: scrollProxy)
                }
                .safeAreaInset(edge: .bottom) {
                    Color.clear.frame(height: 80)
                }
                .background(TotoroxTheme.tabCanvasBackground)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .gesture(
            DragGesture(minimumDistance: 25, coordinateSpace: .local)
                .onEnded { value in
                    if value.startLocation.x < 60 && value.translation.width > 80 && abs(value.translation.height) < 60 {
                        if canGoBack {
                            navigateBack()
                        }
                    }
                }
        )
        .overlay(alignment: .bottom) {
            if isSelectionMode && canMultiSelectHere {
                floatingMultiSelectBar
            } else if let clip = clipboardItem {
                floatingClipboardBar(clip)
            }
        }
        .onAppear {
            let appDataURL = URL(fileURLWithPath: ContainerStore.appDataRoot)
            if AppNavigationCoordinator.shared.folderExplorerTargetURL == nil && currentURL.path != appDataURL.path {
                currentURL = appDataURL
            }
            if !canMultiSelectHere {
                isSelectionMode = false
                selectedPaths.removeAll()
            }
            loadCurrentDirectory()
        }
        .onDisappear {
            directoryVM.cancelPendingLoad()
        }
        .onReceive(NotificationCenter.default.publisher(for: .totoroxContainersDidUpdate)) { _ in
            guard isAtAppContainersRoot else { return }
            appListVM.applyUpdatedCacheIfNeeded()
        }
        .onReceive(AppNavigationCoordinator.shared.$folderExplorerTargetURL) { targetURL in
            if let url = targetURL {
                AppNavigationCoordinator.shared.folderExplorerTargetURL = nil
                navigateTo(url)
            }
        }
        .totoroxCenteredOverlay(
            isPresented: showNewFolderDialog,
            maxWidth: 360,
            dismissOnBackdropTap: false,
            onDismiss: { showNewFolderDialog = false }
        ) {
            TotoroxDialogCard(
                icon: "folder.badge.plus",
                tone: .mint,
                title: language.text("folders.new_folder.title"),
                primaryAction: TotoroxDialogAction(title: language.text("folders.new_folder.create_btn")) {
                    showNewFolderDialog = false
                    createNewFolder()
                },
                secondaryAction: TotoroxDialogAction(title: language.text("common.cancel")) {
                    showNewFolderDialog = false
                },
                onDismiss: { showNewFolderDialog = false }
            ) {
                TotoroxDialogInputField(
                    placeholder: language.text("folders.new_folder.placeholder"),
                    text: $newFolderName,
                    submitLabel: .done
                ) {
                    showNewFolderDialog = false
                    createNewFolder()
                }
            }
        }
        .totoroxCenteredOverlay(
            isPresented: showRenameDialog,
            maxWidth: 360,
            dismissOnBackdropTap: false,
            onDismiss: { showRenameDialog = false }
        ) {
            TotoroxDialogCard(
                icon: "pencil",
                tone: .mint,
                title: language.text("folders.rename.title"),
                primaryAction: TotoroxDialogAction(title: language.text("folders.rename.save_btn")) {
                    showRenameDialog = false
                    applyRename()
                },
                secondaryAction: TotoroxDialogAction(title: language.text("common.cancel")) {
                    showRenameDialog = false
                },
                onDismiss: { showRenameDialog = false }
            ) {
                TotoroxDialogInputField(
                    placeholder: language.text("folders.rename.placeholder"),
                    text: $newRenameName,
                    submitLabel: .done
                ) {
                    showRenameDialog = false
                    applyRename()
                }
            }
        }
        .totoroxCenteredOverlay(
            isPresented: showDeleteConfirmation,
            maxWidth: 360,
            onDismiss: { showDeleteConfirmation = false }
        ) {
            TotoroxDialogCard(
                icon: "trash.fill",
                tone: .destructive,
                title: language.text("folders.delete_confirm_title"),
                message: language.text("folders.delete_confirm_message", itemToDelete?.name ?? ""),
                primaryAction: TotoroxDialogAction(
                    title: language.text("folders.delete_forever_btn"),
                    isDestructive: true
                ) {
                    showDeleteConfirmation = false
                    applyDelete()
                },
                secondaryAction: TotoroxDialogAction(title: language.text("common.cancel")) {
                    showDeleteConfirmation = false
                },
                onDismiss: { showDeleteConfirmation = false }
            )
        }
        .totoroxCenteredOverlay(
            isPresented: showBatchDeleteConfirmation,
            maxWidth: 360,
            onDismiss: { showBatchDeleteConfirmation = false }
        ) {
            TotoroxDialogCard(
                icon: "trash.fill",
                tone: .destructive,
                title: language.text("folders.multi.delete_confirm_title", Int64(selectedPaths.count)),
                message: language.text("folders.multi.delete_confirm_message", Int64(selectedPaths.count)),
                primaryAction: TotoroxDialogAction(
                    title: language.text("folders.delete_forever_btn"),
                    isDestructive: true
                ) {
                    showBatchDeleteConfirmation = false
                    applyBatchDelete()
                },
                secondaryAction: TotoroxDialogAction(title: language.text("common.cancel")) {
                    showBatchDeleteConfirmation = false
                },
                onDismiss: { showBatchDeleteConfirmation = false }
            )
        }
        .totoroxErrorPopup(
            message: Binding(
                get: { showOperationError ? operationErrorMessage : nil },
                set: { if $0 == nil { showOperationError = false } }
            ),
            action: "folder_explorer",
            endpoint: "local/filesystem"
        )
        .sheet(isPresented: $showShareSheet) {
            if !shareItems.isEmpty {
                ActivityViewControllerWrapper(activityItems: shareItems)
                    .preferredColorScheme(themeManager.mode.colorScheme)
            }
        }
        .sheet(isPresented: $showImportPicker) {
            DocumentPickerWrapper { pickedURL in
                importFileIntoCurrentDirectory(pickedURL)
            }
            .preferredColorScheme(themeManager.mode.colorScheme)
            .totoroxSheetChrome()
        }
        .sheet(item: $inspectingEntry) { entry in
            FileInfoInspectorSheet(entry: entry)
                .preferredColorScheme(themeManager.mode.colorScheme)
                .totoroxSheetChrome()
        }
        .totoroxCenteredOverlay(
            isPresented: selectedArchiveForExtraction != nil,
            maxWidth: 360,
            onDismiss: { selectedArchiveForExtraction = nil }
        ) {
            if let entry = selectedArchiveForExtraction {
                TotoroxDialogCard(
                    icon: "doc.zipper",
                    tone: .mint,
                    title: language.text("folders.extract.title", entry.name),
                    primaryAction: TotoroxDialogAction(title: language.text("folders.extract.here")) {
                        selectedArchiveForExtraction = nil
                        extractArchive(entry: entry, intoNewFolder: false)
                    },
                    secondaryAction: TotoroxDialogAction(title: language.text("common.cancel")) {
                        selectedArchiveForExtraction = nil
                    },
                    onDismiss: { selectedArchiveForExtraction = nil }
                ) {
                    Button {
                        TotoroxHaptics.lightTap()
                        selectedArchiveForExtraction = nil
                        extractArchive(entry: entry, intoNewFolder: true)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "folder.badge.plus")
                                .font(.system(size: 14, weight: .semibold))
                            Text(language.text("folders.extract.into_new_folder"))
                                .font(.system(size: 14.5, weight: .semibold))
                        }
                        .foregroundStyle(TotoroxTheme.mintAccent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(TotoroxTheme.mintAccent.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(TotoroxTheme.mintAccent.opacity(0.28), lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                }
            }
        }
        .totoroxCenteredOverlay(
            isPresented: outcomeResult != nil,
            maxWidth: 360,
            onDismiss: {
                outcomeResult = nil
                ContainerMetadataCache.shared.invalidate(path: currentURL.path)
                loadCurrentDirectory(forceRefresh: true)
            }
        ) {
            if let wrapper = outcomeResult {
                OverwriteOutcomeView(result: wrapper.result) {
                    outcomeResult = nil
                    ContainerMetadataCache.shared.invalidate(path: currentURL.path)
                    loadCurrentDirectory(forceRefresh: true)
                }
            }
        }
        .overlay {
            if let conflict = activeConflict {
                ZStack {
                    Color.black.opacity(0.35)
                        .ignoresSafeArea()
                    WindowsConflictDialog(conflict: conflict)
                }
                .zIndex(999)
                .transition(.opacity)
            }
        }
    }

    private func toggleSelection(for entry: FileEntry) {
        let key = ContainerMetadataCache.canonicalPath(entry.path)
        if selectedPaths.contains(key) {
            selectedPaths.remove(key)
        } else {
            selectedPaths.insert(key)
        }
    }

    private func isEntrySelected(_ entry: FileEntry) -> Bool {
        selectedPaths.contains(ContainerMetadataCache.canonicalPath(entry.path))
    }

    // MARK: - File & Folder Card View (Zero Main Thread I/O, Clean 3105 Layout, No UDID)
    private func fileEntryCard(_ entry: FileEntry) -> some View {
        let selected = isSelectionMode && canMultiSelectHere && isEntrySelected(entry)
        return Button {
            dismissSearchKeyboard()
            if isSelectionMode && canMultiSelectHere {
                toggleSelection(for: entry)
                return
            }
            if entry.isDirectory {
                let canonCurrent = ContainerMetadataCache.canonicalPath(currentURL.path)
                savedScrollItemID[canonCurrent] = entry.id
                let nextURL: URL
                if entry.isAppContainer {
                    nextURL = URL(fileURLWithPath: entry.path)
                } else {
                    nextURL = currentURL.appendingPathComponent(entry.name)
                }
                navigateTo(nextURL)
            } else {
                let lower = entry.name.lowercased()
                if lower.hasSuffix(".zip") {
                    selectedArchiveForExtraction = entry
                }
            }
        } label: {
            HStack(spacing: 10) {
                if isSelectionMode && canMultiSelectHere {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(selected ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary.opacity(0.45))
                }

                // Uniform lightweight vector icon for 120fps scrolling
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(iconBackgroundColor(for: entry))
                        .frame(width: 40, height: 40)

                    Image(systemName: iconName(for: entry))
                        .font(.system(size: 18))
                        .foregroundStyle(iconForegroundColor(for: entry))
                }
                .fixedSize()

                // Text Column: Full folder/app title + Bundle ID (no UDID or raw path clutter)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.displayTitle)
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .minimumScaleFactor(0.82)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if entry.isAppContainer {
                        if let bid = entry.bundleID,
                           !bid.isEmpty,
                           entry.displayTitle.caseInsensitiveCompare(bid) != .orderedSame {
                            Text(bid)
                                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(TotoroxTheme.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .minimumScaleFactor(0.85)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        // Regular folder/file metadata HStack
                        HStack(spacing: 6) {
                            if entry.isDirectory {
                                HStack(spacing: 4) {
                                    Text(language.text("folders.folder_type"))
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(TotoroxTheme.mintAccent)
                                    if let count = entry.childCount {
                                        Text(language.text("common.files_paren_count", count))
                                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(TotoroxTheme.mintAccent)
                                    }
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(TotoroxTheme.mintAccent.opacity(0.12))
                                .clipShape(Capsule())
                                .lineLimit(1)
                                .layoutPriority(1)
                            } else {
                                Text(entry.sizeText)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(TotoroxTheme.textSecondary)
                                    .lineLimit(1)
                                    .layoutPriority(1)

                                if !entry.extensionBadge.isEmpty {
                                    Text(entry.extensionBadge)
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(TotoroxTheme.mintAccent)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1.5)
                                        .background(TotoroxTheme.mintAccent.opacity(0.12))
                                        .clipShape(Capsule())
                                        .lineLimit(1)
                                        .layoutPriority(1)
                                }
                            }

                            if let mod = entry.formattedModifiedDate {
                                Text("•")
                                    .font(.system(size: 9))
                                    .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.4))
                                Text(mod)
                                    .font(.system(size: 11))
                                    .foregroundStyle(TotoroxTheme.textSecondary)
                                    .lineLimit(1)
                            }
                        }
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if !(isSelectionMode && canMultiSelectHere) {
                    // Info (i) Button
                    Button {
                        inspectingEntry = entry
                    } label: {
                        Image(systemName: "info.circle")
                            .font(.system(size: 17))
                            .foregroundStyle(TotoroxTheme.mintAccent)
                            .frame(width: 34, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                    .fixedSize()

                    // Context Menu trigger
                    Menu {
                        entryMenuItems(for: entry)
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                            .frame(width: 34, height: 44)
                            .contentShape(Rectangle())
                    }
                    .fixedSize()
                }
            }
            .totoroxCard(cornerRadius: 14, padding: 12)
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(selected ? TotoroxTheme.mintAccent : Color.clear, lineWidth: 1.5)
            )
        }
        .buttonStyle(TotoroxPressScaleStyle(scale: 0.985))
        .contextMenu {
            entryMenuItems(for: entry)
        }
    }

    @ViewBuilder
    private func entryMenuItems(for entry: FileEntry) -> some View {
        Button {
            inspectingEntry = entry
        } label: {
            Label(language.text("folders.menu.get_info"), systemImage: "info.circle")
        }

        if canMultiSelectHere {
            Button {
                isSelectionMode = true
                selectedPaths.insert(ContainerMetadataCache.canonicalPath(entry.path))
            } label: {
                Label(language.text("folders.multi.enter_selection"), systemImage: "checkmark.circle")
            }
        }

        let lower = entry.name.lowercased()
        if lower.hasSuffix(".zip") {
            Divider()
            Button {
                extractArchive(entry: entry, intoNewFolder: false)
            } label: {
                Label(language.text("folders.extract.here"), systemImage: "archivebox")
            }
            Button {
                extractArchive(entry: entry, intoNewFolder: true)
            } label: {
                Label(language.text("folders.extract.into_new_folder"), systemImage: "folder.badge.plus")
            }
        }

        Divider()

        Button {
            let itemURL = URL(fileURLWithPath: entry.path)
            clipboardItem = ClipboardItem(url: itemURL, isCut: false)
        } label: {
            Label(language.text("folders.menu.copy"), systemImage: "doc.on.doc")
        }

        Button {
            let itemURL = URL(fileURLWithPath: entry.path)
            clipboardItem = ClipboardItem(url: itemURL, isCut: true)
        } label: {
            Label(language.text("folders.menu.cut"), systemImage: "scissors")
        }

        Button {
            itemToRename = entry
            newRenameName = entry.name
            showRenameDialog = true
        } label: {
            Label(language.text("folders.menu.rename"), systemImage: "pencil")
        }

        Button {
            let url = URL(fileURLWithPath: entry.path)
            guard !ModStoreCache.shared.isProtectedURL(url) else { return }
            shareItems = [url]
            showShareSheet = true
        } label: {
            Label(language.text("folders.action_share"), systemImage: "square.and.arrow.up")
        }

        Divider()

        Button(role: .destructive) {
            itemToDelete = entry
            showDeleteConfirmation = true
        } label: {
            Label(language.text("folders.action_delete"), systemImage: "trash")
        }
    }

    // MARK: - Floating Clipboard Bar
    private func floatingClipboardBar(_ clip: ClipboardItem) -> some View {
        HStack(spacing: 12) {
            Image(systemName: clip.isCut ? "scissors" : "doc.on.doc.fill")
                .font(.system(size: 18))
                .foregroundStyle(TotoroxTheme.mintAccent)

            VStack(alignment: .leading, spacing: 2) {
                Text(clip.isCut ? language.text("folders.clipboard.cutting") : language.text("folders.clipboard.copying"))
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(TotoroxTheme.textSecondary)
                Text(clip.urls.count == 1
                     ? (clip.urls.first?.lastPathComponent ?? "")
                     : language.text("folders.multi.items_count", Int64(clip.urls.count)))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .lineLimit(1)
            }

            Spacer()

            Menu {
                Button {
                    pasteMergePolicy = .mergeOverwrite
                } label: {
                    Label(
                        language.text("folders.paste_policy.merge"),
                        systemImage: pasteMergePolicy == .mergeOverwrite ? "checkmark" : "square.stack.3d.down.right"
                    )
                }
                Button {
                    pasteMergePolicy = .smartSync
                } label: {
                    Label(
                        language.text("folders.paste_policy.smart_sync"),
                        systemImage: pasteMergePolicy == .smartSync ? "checkmark" : "bolt.horizontal.circle"
                    )
                }
                Button {
                    pasteMergePolicy = .skipExisting
                } label: {
                    Label(
                        language.text("folders.paste_policy.skip_existing"),
                        systemImage: pasteMergePolicy == .skipExisting ? "checkmark" : "forward.end"
                    )
                }
                Button {
                    pasteMergePolicy = .cleanReplace
                } label: {
                    Label(
                        language.text("folders.paste_policy.clean_replace"),
                        systemImage: pasteMergePolicy == .cleanReplace ? "checkmark" : "arrow.triangle.2.circlepath"
                    )
                }
            } label: {
                Image(systemName: pasteMergePolicy == .cleanReplace ? "exclamationmark.triangle.fill" : (pasteMergePolicy == .mergeOverwrite ? "slider.horizontal.3" : "bolt.badge.checkmark"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(pasteMergePolicy == .cleanReplace ? Color.orange : TotoroxTheme.mintAccent)
                    .frame(width: 32, height: 32)
                    .background((pasteMergePolicy == .cleanReplace ? Color.orange : TotoroxTheme.mintAccent).opacity(0.12))
                    .clipShape(Circle())
            }

            Button {
                executePasteAction(clip)
            } label: {
                Text(language.text("folders.clipboard.paste_here"))
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(TotoroxTheme.mintAccent)
                    .clipShape(Capsule())
            }

            Button {
                clipboardItem = nil
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(TotoroxTheme.textSecondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(TotoroxTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: Color.black.opacity(0.12), radius: 12, x: 0, y: 4)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    // MARK: - Floating Multi-Select Batch Action Dock
    /// Tất cả tệp/thư mục đã chọn trong thư mục hiện tại (KHÔNG bị cắt theo `searchText`),
    /// đảm bảo khi đang lọc tìm kiếm mà bấm Sao chép / Cắt / Chia sẻ / Xóa vẫn giữ đủ toàn bộ tệp đã chọn.
    private var selectedEntriesList: [FileEntry] {
        let matched = visibleEntries.filter {
            selectedPaths.contains(ContainerMetadataCache.canonicalPath($0.path))
        }
        return sortEntries(matched)
    }

    private var floatingMultiSelectBar: some View {
        let count = selectedPaths.count
        let disabled = count == 0
        return HStack(spacing: 8) {
            Button {
                let urls = selectedEntriesList.map { URL(fileURLWithPath: $0.path) }
                guard !urls.isEmpty else { return }
                clipboardItem = ClipboardItem(urls: urls, isCut: false)
                isSelectionMode = false
                selectedPaths.removeAll()
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 15, weight: .semibold))
                    Text(language.text("folders.menu.copy"))
                        .font(.system(size: 10.5, weight: .bold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(TotoroxPressScaleStyle())
            .disabled(disabled)

            Button {
                let urls = selectedEntriesList.map { URL(fileURLWithPath: $0.path) }
                guard !urls.isEmpty else { return }
                clipboardItem = ClipboardItem(urls: urls, isCut: true)
                isSelectionMode = false
                selectedPaths.removeAll()
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "scissors")
                        .font(.system(size: 15, weight: .semibold))
                    Text(language.text("folders.menu.cut"))
                        .font(.system(size: 10.5, weight: .bold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(TotoroxPressScaleStyle())
            .disabled(disabled)

            Button {
                let urls = selectedEntriesList
                    .map { URL(fileURLWithPath: $0.path) }
                    .filter { !ModStoreCache.shared.isProtectedURL($0) }
                guard !urls.isEmpty else { return }
                shareItems = urls
                showShareSheet = true
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 15, weight: .semibold))
                    Text(language.text("folders.action_share"))
                        .font(.system(size: 10.5, weight: .bold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(TotoroxPressScaleStyle())
            .disabled(disabled)

            Button(role: .destructive) {
                if !disabled {
                    showBatchDeleteConfirmation = true
                }
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "trash")
                        .font(.system(size: 15, weight: .semibold))
                    Text(language.text("folders.action_delete"))
                        .font(.system(size: 10.5, weight: .bold))
                }
                .foregroundStyle(disabled ? TotoroxTheme.textSecondary.opacity(0.4) : Color.red)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(TotoroxPressScaleStyle())
            .disabled(disabled)
        }
        .foregroundStyle(disabled ? TotoroxTheme.textSecondary.opacity(0.4) : TotoroxTheme.mintAccent)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(TotoroxTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: Color.black.opacity(0.14), radius: 12, x: 0, y: 4)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    // MARK: - Search & Sort Filtering
    private var visibleEntries: [FileEntry] {
        entries.filter { entry in
            entry.name != ModStoreCache.protectedVaultFolderName
                && entry.name != "TotoroxModStoreStaging"
                && !entry.path.contains("/\(ModStoreCache.protectedVaultFolderName)/")
                && !entry.path.hasSuffix("/\(ModStoreCache.protectedVaultFolderName)")
                && !entry.path.contains("/TotoroxModStoreStaging/")
                && !entry.path.hasSuffix("/TotoroxModStoreStaging")
        }
    }

    private var displayedEntries: [FileEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered: [FileEntry]
        if query.isEmpty {
            filtered = visibleEntries
        } else {
            filtered = visibleEntries.filter { entry in
                if entry.displayTitle.localizedCaseInsensitiveContains(query) { return true }
                if let bid = entry.bundleID, bid.localizedCaseInsensitiveContains(query) { return true }
                if let appName = entry.appName, appName.localizedCaseInsensitiveContains(query) { return true }
                if !entry.isAppContainer && entry.name.localizedCaseInsensitiveContains(query) { return true }
                return false
            }
        }

        return sortEntries(filtered)
    }

    private func sortEntries(_ list: [FileEntry]) -> [FileEntry] {
        switch sortOption {
        case .nameAsc:
            return list.sorted { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
                let cmp = lhs.displayTitle.localizedCaseInsensitiveCompare(rhs.displayTitle)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return (lhs.bundleID ?? lhs.name).localizedCaseInsensitiveCompare(rhs.bundleID ?? rhs.name) == .orderedAscending
            }
        case .nameDesc:
            return list.sorted { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
                let cmp = lhs.displayTitle.localizedCaseInsensitiveCompare(rhs.displayTitle)
                if cmp != .orderedSame { return cmp == .orderedDescending }
                return (lhs.bundleID ?? lhs.name).localizedCaseInsensitiveCompare(rhs.bundleID ?? rhs.name) == .orderedDescending
            }
        case .userAppsFirst:
            return list.sorted { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
                if lhs.isAppContainer || rhs.isAppContainer {
                    let lhsUser = !(lhs.bundleID ?? "").hasPrefix("com.apple.")
                    let rhsUser = !(rhs.bundleID ?? "").hasPrefix("com.apple.")
                    if lhsUser != rhsUser { return lhsUser }
                }
                let cmp = lhs.displayTitle.localizedCaseInsensitiveCompare(rhs.displayTitle)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return (lhs.bundleID ?? lhs.name).localizedCaseInsensitiveCompare(rhs.bundleID ?? rhs.name) == .orderedAscending
            }
        case .dateDesc:
            return list.sorted { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
                let d1 = lhs.modifiedAt ?? .distantPast
                let d2 = rhs.modifiedAt ?? .distantPast
                if d1 != d2 { return d1 > d2 }
                return lhs.displayTitle.localizedCaseInsensitiveCompare(rhs.displayTitle) == .orderedAscending
            }
        }
    }

    // MARK: - Navigation & 0ms Cache-Backed Loading
    private func navigateBack() {
        let childURL = currentURL
        let parent = childURL.deletingLastPathComponent()
        let canonParent = ContainerMetadataCache.canonicalPath(parent.path)

        // Ensure savedScrollItemID points to the folder we are backing out of
        if savedScrollItemID[canonParent] == nil {
            let childName = childURL.lastPathComponent
            if let cachedParentList = ContainerMetadataCache.shared.cachedList(for: parent.path),
               let matchingEntry = cachedParentList.first(where: {
                   $0.name.caseInsensitiveCompare(childName) == .orderedSame ||
                   ContainerMetadataCache.canonicalPath($0.path) == ContainerMetadataCache.canonicalPath(childURL.path)
               }) {
                savedScrollItemID[canonParent] = matchingEntry.id
            }
        }

        navigateTo(parent)
    }

    private func navigateTo(_ url: URL) {
        dismissSearchKeyboard()
        let canonDest = ContainerMetadataCache.canonicalPath(url.path)
        searchText = ""
        isSelectionMode = false
        selectedPaths.removeAll()
        pendingScrollToID = savedScrollItemID[canonDest]
        currentURL = url
        loadCurrentDirectory(forceRefresh: false)
    }

    private nonisolated static func countItemsRecursively(at url: URL) -> Int {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            return 1
        }
        guard isDir.boolValue else { return 1 }
        var total = 1
        if let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: nil,
            options: []
        ) {
            for _ in enumerator {
                total += 1
            }
        }
        return max(total, 1)
    }

    private func restoreScrollIfNeeded(using scrollProxy: ScrollViewProxy) {
        guard let targetID = pendingScrollToID else { return }
        guard entries.contains(where: { $0.id == targetID }) else { return }
        pendingScrollToID = nil
        DispatchQueue.main.async {
            scrollProxy.scrollTo(targetID, anchor: .center)
        }
    }

    private func loadCurrentDirectory(forceRefresh: Bool = false) {
        if isAtAppContainersRoot {
            appListVM.loadAppContainers(forceRefresh: forceRefresh)
        } else {
            directoryVM.loadDirectory(at: currentURL, forceRefresh: forceRefresh)
        }
    }

    // MARK: - File Actions (All executed on Background Thread via FileIOEngine / Task.detached)
    private func presentOperationError(_ message: String) {
        operationErrorMessage = message
        showOperationError = true
    }

    private func createNewFolder() {
        let baseDir = currentURL
        let folderName: String
        do {
            folderName = try FileManagerService.validatedName(newFolderName)
        } catch {
            presentOperationError(language.text("folders.error.invalid_folder_name"))
            return
        }

        let target = baseDir.appendingPathComponent(folderName, isDirectory: true)
        if FileManager.default.fileExists(atPath: target.path) {
            presentOperationError(language.text("folders.error.folder_exists", folderName))
            return
        }

        let activeLanguage = language
        Task.detached(priority: .userInitiated) {
            do {
                try await FileIOEngine.shared.createFolder(at: target)
            } catch {
                await MainActor.run {
                    self.presentOperationError(activeLanguage.text("folders.error.create_folder_failed", error.localizedDescription))
                }
                return
            }
            ContainerMetadataCache.shared.invalidate(path: baseDir.path)
            await MainActor.run {
                self.loadCurrentDirectory(forceRefresh: true)
            }
        }
    }

    private func applyRename() {
        guard let item = itemToRename else { return }
        let baseDir = currentURL
        let src = URL(fileURLWithPath: item.path).standardizedFileURL
        let newName: String
        do {
            newName = try FileManagerService.validatedName(newRenameName)
        } catch {
            presentOperationError(language.text("folders.error.invalid_new_name"))
            return
        }

        let dst = src.deletingLastPathComponent()
            .appendingPathComponent(newName, isDirectory: item.isDirectory)
            .standardizedFileURL
        if dst == src {
            return
        }
        if FileManager.default.fileExists(atPath: dst.path) {
            presentOperationError(language.text("folders.error.name_exists", newName))
            return
        }

        let activeLanguage = language
        Task.detached(priority: .userInitiated) {
            do {
                try await FileIOEngine.shared.renameItem(at: src, to: dst)
            } catch {
                await MainActor.run {
                    self.presentOperationError(activeLanguage.text("folders.error.rename_failed", error.localizedDescription))
                }
                return
            }
            ContainerMetadataCache.shared.invalidate(path: baseDir.path)
            await MainActor.run {
                self.loadCurrentDirectory(forceRefresh: true)
            }
        }
    }

    private func applyDelete() {
        guard let item = itemToDelete else { return }
        guard !taskProgress.isRunning else {
            presentOperationError(language.text("folders.error.task_already_running"))
            return
        }
        let baseDir = currentURL
        let src = URL(fileURLWithPath: item.path)
        let activeLanguage = language
        let progressModel = taskProgress
        progressModel.begin(
            title: activeLanguage.text("folders.task.deleting", item.name),
            subtitle: item.name
        )

        let worker = Task.detached(priority: .userInitiated) {
            let accessToken = SecurityScopedFolderManager.shared.beginAsyncAccess(for: baseDir)
            defer { SecurityScopedFolderManager.shared.endAsyncAccess(accessToken) }
            do {
                try await FileIOEngine.shared.deleteItem(at: src)
            } catch {
                await MainActor.run {
                    progressModel.finish()
                    self.presentOperationError(activeLanguage.text("folders.error.delete_failed", error.localizedDescription))
                }
                return
            }
            ContainerMetadataCache.shared.invalidate(path: baseDir.path)
            await MainActor.run {
                progressModel.finish()
                self.loadCurrentDirectory(forceRefresh: true)
            }
        }
        progressModel.attach(worker)
    }

    private func applyBatchDelete() {
        guard canMultiSelectHere else { return }
        let targets = selectedEntriesList
        guard !targets.isEmpty else { return }
        guard !taskProgress.isRunning else {
            presentOperationError(language.text("folders.error.task_already_running"))
            return
        }
        let baseDir = currentURL
        let activeLanguage = language
        let progressModel = taskProgress
        let totalCount = targets.count
        progressModel.begin(
            title: activeLanguage.text("folders.multi.deleting", Int64(totalCount)),
            subtitle: activeLanguage.text("folders.task.preparing")
        )

        let worker = Task.detached(priority: .userInitiated) {
            let accessToken = SecurityScopedFolderManager.shared.beginAsyncAccess(for: baseDir)
            defer { SecurityScopedFolderManager.shared.endAsyncAccess(accessToken) }

            var failures = 0
            for (idx, item) in targets.enumerated() {
                await MainActor.run {
                    progressModel.update(
                        completed: idx,
                        total: totalCount,
                        subtitle: activeLanguage.text("folders.task.processed_progress", idx, totalCount, item.name)
                    )
                }
                do {
                    try await FileIOEngine.shared.deleteItem(at: URL(fileURLWithPath: item.path))
                } catch {
                    failures += 1
                }
            }
            ContainerMetadataCache.shared.invalidate(path: baseDir.path)
            await MainActor.run {
                progressModel.finish()
                self.isSelectionMode = false
                self.selectedPaths.removeAll()
                self.loadCurrentDirectory(forceRefresh: true)
                if failures > 0 {
                    self.presentOperationError(activeLanguage.text("folders.multi.delete_partial_error", Int64(failures)))
                }
            }
        }
        progressModel.attach(worker)
    }

    private func makeConflictResolver(
        using coordinator: ConflictPromptCoordinator
    ) -> FileIOConflictResolver {
        { source, destination, kind in
            await coordinator.resolveConflict(
                source: source,
                destination: destination,
                kind: kind,
                presentModal: { info in
                    self.activeConflict = info
                },
                dismissModal: {
                    self.activeConflict = nil
                }
            )
        }
    }

    private func importFileIntoCurrentDirectory(_ src: URL) {
        guard !taskProgress.isRunning else {
            presentOperationError(language.text("folders.error.task_already_running"))
            return
        }
        let baseDir = currentURL.standardizedFileURL
        let fileName = src.lastPathComponent
        guard !fileName.isEmpty, fileName != "/", fileName != "." else { return }
        let dst = baseDir.appendingPathComponent(fileName, isDirectory: false)
        let hasSecurityAccess = src.startAccessingSecurityScopedResource()
        let promptCoordinator = ConflictPromptCoordinator()
        let resolver = makeConflictResolver(using: promptCoordinator)

        let activeLanguage = language
        let progressModel = taskProgress
        progressModel.begin(
            title: activeLanguage.text("folders.task.importing", fileName),
            subtitle: fileName,
            totalCount: 1
        )

        let bgGuard = FileIOBackgroundTaskGuard(name: "TotoroxFolderImport") {
            Task { @MainActor in
                progressModel.cancelCurrentTask()
            }
        }
        bgGuard.begin()

        let worker = Task.detached(priority: .userInitiated) {
            defer {
                if hasSecurityAccess { src.stopAccessingSecurityScopedResource() }
                Task { @MainActor in bgGuard.end() }
            }
            _ = ContainerStore.ensureContainerAccess(for: baseDir.path, requireWrite: true)
            let totalItems = Self.countItemsRecursively(at: src)
            await MainActor.run {
                progressModel.update(completed: 0, total: totalItems)
            }
            let result = await FileIOEngine.shared.copyAndMerge(
                from: src,
                to: dst,
                maxConcurrency: 4,
                progressHandler: { [throttle = FileProgressThrottle()] completed, currentName in
                    if throttle.shouldPublish(completed: completed, total: totalItems) {
                        Task { @MainActor in
                            progressModel.update(
                                completed: completed,
                                subtitle: activeLanguage.text("folders.task.processed_progress", completed, totalItems, currentName)
                            )
                        }
                    }
                },
                byteProgressHandler: { copied, total, name in
                    Task { @MainActor in
                        progressModel.updateBytes(copied: copied, total: total, fileName: name)
                    }
                },
                conflictResolver: resolver
            )
            ContainerMetadataCache.shared.invalidate(path: baseDir.path)
            await MainActor.run {
                progressModel.finish()
                self.outcomeResult = FileIOResultWrapper(result: result)
                self.loadCurrentDirectory(forceRefresh: true)
            }
        }
        progressModel.attach(worker)
    }

    private func executePasteAction(_ clip: ClipboardItem) {
        guard !taskProgress.isRunning else {
            presentOperationError(language.text("folders.error.task_already_running"))
            return
        }
        guard !clip.urls.isEmpty else { return }
        let baseDir = currentURL.standardizedFileURL

        for rawURL in clip.urls {
            let destName = rawURL.lastPathComponent
            guard !destName.isEmpty, destName != "/", destName != "." else { continue }
            let source = rawURL.standardizedFileURL
            let dest = baseDir.appendingPathComponent(destName).standardizedFileURL

            var sourceIsDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: source.path, isDirectory: &sourceIsDirectory),
               sourceIsDirectory.boolValue {
                let sourcePath = source.resolvingSymlinksInPath().standardizedFileURL.path
                let destPath = dest.resolvingSymlinksInPath().standardizedFileURL.path
                let sourcePrefix = sourcePath.hasSuffix("/") ? sourcePath : sourcePath + "/"
                let destPrefix = destPath.hasSuffix("/") ? destPath : destPath + "/"
                if destPath == sourcePath || destPath.hasPrefix(sourcePrefix) || (pasteMergePolicy == .cleanReplace && sourcePath.hasPrefix(destPrefix)) {
                    presentOperationError(language.text("folders.error.paste_into_self"))
                    return
                }
            }

            if clip.isCut && source == dest {
                presentOperationError(language.text("folders.error.cut_same_folder"))
                return
            }
        }

        let promptCoordinator = ConflictPromptCoordinator()
        let resolver = makeConflictResolver(using: promptCoordinator)
        let activeLanguage = language
        let progressModel = taskProgress
        let displayLabel = clip.urls.count == 1
            ? (clip.urls.first?.lastPathComponent ?? "")
            : activeLanguage.text("folders.multi.items_count", Int64(clip.urls.count))

        progressModel.begin(
            title: clip.isCut
                ? activeLanguage.text("folders.task.moving", displayLabel)
                : activeLanguage.text("folders.task.copying", displayLabel),
            subtitle: activeLanguage.text("folders.task.preparing")
        )

        let activePolicy = pasteMergePolicy
        let bgGuard = FileIOBackgroundTaskGuard(name: "TotoroxFolderPaste") {
            Task { @MainActor in
                progressModel.cancelCurrentTask()
            }
        }
        bgGuard.begin()

        let worker = Task.detached(priority: .userInitiated) {
            defer {
                Task { @MainActor in bgGuard.end() }
            }
            _ = ContainerStore.ensureContainerAccess(for: baseDir.path, requireWrite: true)
            let sources = clip.urls.map { $0.standardizedFileURL }
            let itemCounts = sources.map { Self.countItemsRecursively(at: $0) }
            let totalItems = max(1, itemCounts.reduce(0, +))
            await MainActor.run {
                progressModel.update(
                    completed: 0,
                    total: totalItems,
                    subtitle: activeLanguage.text("folders.task.item_progress_init", totalItems, displayLabel)
                )
            }

            var combinedSucceeded: [URL] = []
            var combinedSkipped: [URL] = []
            var combinedSkippedUnchanged: [URL] = []
            var combinedFailed: [FileIOFailureRecord] = []
            var failedCutSources: [URL] = []
            var cancelled = false
            var doneOffset = 0
            let throttle = FileProgressThrottle()

            for (source, subTotal) in zip(sources, itemCounts) {
                let destName = source.lastPathComponent
                guard !destName.isEmpty, destName != "/", destName != "." else { continue }
                let dest = baseDir.appendingPathComponent(destName).standardizedFileURL
                let baseCompleted = doneOffset
                let result = await FileIOEngine.shared.copyAndMerge(
                    from: source,
                    to: dest,
                    mergePolicy: activePolicy,
                    maxConcurrency: 4,
                    progressHandler: { completed, currentName in
                        let overall = baseCompleted + completed
                        if throttle.shouldPublish(completed: overall, total: totalItems) {
                            Task { @MainActor in
                                progressModel.update(
                                    completed: overall,
                                    subtitle: activeLanguage.text("folders.task.processed_progress", overall, totalItems, currentName)
                                )
                            }
                        }
                    },
                    byteProgressHandler: { copied, total, name in
                        Task { @MainActor in
                            progressModel.updateBytes(copied: copied, total: total, fileName: name)
                        }
                    },
                    conflictResolver: resolver
                )
                combinedSucceeded.append(contentsOf: result.succeeded)
                combinedSkipped.append(contentsOf: result.skipped)
                combinedSkippedUnchanged.append(contentsOf: result.skippedUnchanged)
                combinedFailed.append(contentsOf: result.failed)
                if result.isCancelled { cancelled = true }

                if clip.isCut && !result.isCancelled {
                    if FileIOEngine.shared.canDeleteCutSource(
                        sourceURL: source,
                        destinationURL: dest,
                        result: result
                    ) {
                        await MainActor.run {
                            progressModel.update(
                                completed: min(totalItems, baseCompleted + subTotal),
                                subtitle: activeLanguage.text("folders.task.cleaning_cut_source")
                            )
                        }
                        do {
                            try await FileIOEngine.shared.deleteItem(at: source)
                            ContainerMetadataCache.shared.invalidate(path: source.deletingLastPathComponent().path)
                        } catch {
                            log("paste: cut completed but could not remove source: \(error.localizedDescription)")
                            combinedFailed.append(FileIOFailureRecord(url: source, reason: error.localizedDescription))
                            failedCutSources.append(source)
                        }
                    } else {
                        log("paste: keeping cut source because not every item was copied")
                        failedCutSources.append(source)
                    }
                } else if clip.isCut {
                    failedCutSources.append(source)
                }
                doneOffset += subTotal
                if cancelled { break }
            }

            let mergedResult = FileIOResult(
                succeeded: combinedSucceeded,
                failed: combinedFailed,
                skipped: combinedSkipped,
                skippedUnchanged: combinedSkippedUnchanged,
                isCancelled: cancelled
            )
            ContainerMetadataCache.shared.invalidate(path: baseDir.path)
            await MainActor.run {
                progressModel.finish()
                self.clipboardItem = (clip.isCut && !failedCutSources.isEmpty)
                    ? ClipboardItem(urls: failedCutSources, isCut: true)
                    : nil
                if activePolicy == .cleanReplace {
                    self.pasteMergePolicy = .mergeOverwrite
                }
                self.outcomeResult = FileIOResultWrapper(result: mergedResult)
                self.loadCurrentDirectory(forceRefresh: true)
            }
        }
        progressModel.attach(worker)
    }

    private func extractArchive(entry: FileEntry, intoNewFolder: Bool) {
        guard entry.name.lowercased().hasSuffix(".zip") else { return }
        guard !taskProgress.isRunning else {
            presentOperationError(language.text("folders.error.task_already_running"))
            return
        }
        let srcURL = URL(fileURLWithPath: entry.path)
        let baseDir = currentURL.standardizedFileURL
        let destinationDir: URL
        if intoNewFolder {
            let baseName = srcURL.deletingPathExtension().lastPathComponent
            destinationDir = baseDir.appendingPathComponent(baseName, isDirectory: true)
        } else {
            destinationDir = baseDir
        }

        let promptCoordinator = ConflictPromptCoordinator()
        let resolver = makeConflictResolver(using: promptCoordinator)

        let activeLanguage = language
        let progressModel = taskProgress
        progressModel.begin(
            title: activeLanguage.text("folders.task.extracting", entry.name),
            subtitle: activeLanguage.text("folders.task.unpacking_archive")
        )

        let bgGuard = FileIOBackgroundTaskGuard(name: "TotoroxArchiveExtract") {
            Task { @MainActor in
                progressModel.cancelCurrentTask()
            }
        }
        bgGuard.begin()

        let worker = Task.detached(priority: .userInitiated) {
            _ = ContainerStore.ensureContainerAccess(for: destinationDir.path, requireWrite: true)
            let tempStaging = FileManager.default.temporaryDirectory
                .appendingPathComponent("Extract_\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: tempStaging, withIntermediateDirectories: true)
            defer {
                try? FileManager.default.removeItem(at: tempStaging)
                Task { @MainActor in bgGuard.end() }
            }

            do {
                var extractedFileCount = 0
                let ext = srcURL.pathExtension.lowercased()
                if ext == "zip" {
                    // Prefer low-memory C streaming extractor so multi-hundred-MB ZIPs never bloat RAM;
                    // fallback to PatchZipConverter for ZIP64 archives.
                    do {
                        extractedFileCount = try ZIPArchiveExtractor.extractFlatContents(
                            archiveURL: srcURL,
                            into: tempStaging,
                            shouldCancel: { Task.isCancelled },
                            progressHandler: { [throttle = FileProgressThrottle()] extracted, total, entryName in
                                guard throttle.shouldPublish(completed: extracted, total: total) else { return }
                                Task { @MainActor in
                                    progressModel.update(
                                        completed: extracted,
                                        total: total,
                                        subtitle: activeLanguage.text("folders.task.processed_progress", extracted, total, entryName)
                                    )
                                }
                            }
                        )
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch ZIPArchiveExtractorError.expandedTooLarge {
                        throw ZIPArchiveExtractorError.expandedTooLarge
                    } catch ZIPArchiveExtractorError.symbolicLinkUnsupported {
                        throw ZIPArchiveExtractorError.symbolicLinkUnsupported
                    } catch {
                        do {
                            extractedFileCount = try PatchZipConverter.shared.extractZipArchiveToDirectory(
                                at: srcURL,
                                into: tempStaging,
                                stripMetadataEntries: true,
                                shouldCancel: { Task.isCancelled },
                                progressHandler: { [throttle = FileProgressThrottle()] extracted, total, entryName in
                                    guard throttle.shouldPublish(completed: extracted, total: total) else { return }
                                    Task { @MainActor in
                                        progressModel.update(
                                            completed: extracted,
                                            total: total,
                                            subtitle: activeLanguage.text("folders.task.processed_progress", extracted, total, entryName)
                                        )
                                    }
                                }
                            )
                        } catch PatchZipConverterError.sizeLimitExceeded {
                            throw ZIPArchiveExtractorError.expandedTooLarge
                        }
                    }
                    // Strip stray patch.json if present at archive root
                    let strayPatchJSON = tempStaging.appendingPathComponent("patch.json")
                    if FileManager.default.fileExists(atPath: strayPatchJSON.path) {
                        try? FileManager.default.removeItem(at: strayPatchJSON)
                    }
                }

                if Task.isCancelled { throw CancellationError() }

                let totalItems = extractedFileCount > 0 ? extractedFileCount : Self.countItemsRecursively(at: tempStaging)
                await MainActor.run {
                    progressModel.update(
                        completed: 0,
                        total: totalItems,
                        subtitle: activeLanguage.text("folders.task.copying_extracted", totalItems)
                    )
                }

                try FileIOEngine.createDirectoryIfNeeded(at: destinationDir)
                let result = await FileIOEngine.shared.copyAndMerge(
                    from: tempStaging,
                    to: destinationDir,
                    preferMoveStagedSource: true,
                    maxConcurrency: 4,
                    progressHandler: { [throttle = FileProgressThrottle()] completed, currentName in
                        if throttle.shouldPublish(completed: completed, total: totalItems) {
                            Task { @MainActor in
                                progressModel.update(
                                    completed: min(completed, totalItems),
                                    subtitle: activeLanguage.text("folders.task.copied_progress", completed, totalItems, currentName)
                                )
                            }
                        }
                    },
                    byteProgressHandler: { copied, total, name in
                        Task { @MainActor in
                            progressModel.updateBytes(copied: copied, total: total, fileName: name)
                        }
                    },
                    conflictResolver: resolver
                )

                ContainerMetadataCache.shared.invalidate(path: baseDir.path)
                await MainActor.run {
                    progressModel.finish()
                    self.selectedArchiveForExtraction = nil
                    self.outcomeResult = FileIOResultWrapper(result: result)
                    self.loadCurrentDirectory(forceRefresh: true)
                }
            } catch is CancellationError {
                await MainActor.run {
                    progressModel.finish()
                    self.selectedArchiveForExtraction = nil
                    self.loadCurrentDirectory(forceRefresh: true)
                }
            } catch {
                await MainActor.run {
                    progressModel.finish()
                    self.selectedArchiveForExtraction = nil
                    if let extractorError = error as? ZIPArchiveExtractorError,
                       extractorError == .expandedTooLarge {
                        self.presentOperationError(activeLanguage.text("folders.error.zip_size_limit"))
                    } else if let extractorError = error as? ZIPArchiveExtractorError,
                              extractorError == .symbolicLinkUnsupported {
                        self.presentOperationError(activeLanguage.text("error.filemanager.symlink_unsupported"))
                    } else {
                        self.presentOperationError(activeLanguage.text("folders.error.extract_failed", error.localizedDescription))
                    }
                    log("extraction failed: \(error.localizedDescription)")
                }
            }
        }
        progressModel.attach(worker)
    }

    // MARK: - Icon Helpers
    private func iconName(for entry: FileEntry) -> String {
        if entry.isDirectory { return "folder.fill" }
        let ext = entry.name.split(separator: ".").last?.lowercased() ?? ""
        switch ext {
        case "zip", "3105": return "archivebox.fill"
        case "json", "plist", "xml": return "doc.text.fill"
        case "png", "jpg", "jpeg": return "photo.fill"
        case "mp3", "wav", "m4a": return "music.note"
        case "mp4", "mov": return "film.fill"
        default: return "doc.fill"
        }
    }

    private func iconBackgroundColor(for entry: FileEntry) -> Color {
        if entry.isDirectory { return TotoroxTheme.mintAccent.opacity(0.12) }
        let ext = entry.name.split(separator: ".").last?.lowercased() ?? ""
        switch ext {
        case "zip", "3105": return Color.purple.opacity(0.12)
        case "json", "plist": return Color.blue.opacity(0.12)
        case "png", "jpg": return Color.pink.opacity(0.12)
        default: return TotoroxTheme.searchBackground
        }
    }

    private func iconForegroundColor(for entry: FileEntry) -> Color {
        if entry.isDirectory { return TotoroxTheme.mintAccent }
        let ext = entry.name.split(separator: ".").last?.lowercased() ?? ""
        switch ext {
        case "zip", "3105": return Color.purple
        case "json", "plist": return Color.blue
        case "png", "jpg": return Color.pink
        default: return TotoroxTheme.textSecondary
        }
    }
}

// MARK: - File Info Inspector Sheet

struct FileInfoInspectorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var language
    let entry: FileEntry
    @State private var copiedPath = false
    @State private var directorySizeText: String? = nil
    @State private var isCalculatingDirSize = false
    @State private var dirCalculationTask: Task<Void, Never>? = nil

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    // Header Card
                    VStack(spacing: 12) {
                        if let appIcon = entry.appIcon {
                            Image(uiImage: appIcon)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: 64, height: 64)
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .stroke(Color.black.opacity(0.08), lineWidth: 0.5)
                                )
                        } else {
                            ZStack {
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(TotoroxTheme.mintAccent.opacity(0.12))
                                    .frame(width: 64, height: 64)
                                Image(systemName: entry.isDirectory ? "folder.fill" : (entry.isSymlink ? "link" : "doc.fill"))
                                    .font(.system(size: 32))
                                    .foregroundStyle(TotoroxTheme.mintAccent)
                            }
                        }

                        Text(entry.displayTitle)
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(TotoroxTheme.textPrimary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)

                        if entry.isAppContainer, let bid = entry.bundleID {
                            Text(bid)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(TotoroxTheme.mintAccent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(TotoroxTheme.mintAccent.opacity(0.12))
                                .clipShape(Capsule())
                        } else {
                            Text(entry.typeDescription)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(TotoroxTheme.textSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .totoroxCard()

                    // Details Card
                    VStack(alignment: .leading, spacing: 14) {
                        Text(language.text("folders.info.section_title"))
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(TotoroxTheme.textSecondary)

                        // Full path with copy button
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(language.text("folders.info.full_path"))
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(TotoroxTheme.textSecondary)
                                Spacer()
                                Button {
                                    UIPasteboard.general.string = entry.path
                                    copiedPath = true
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                                        copiedPath = false
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: copiedPath ? "checkmark" : "doc.on.doc")
                                        Text(copiedPath ? language.text("folders.info.copied") : language.text("folders.info.copy"))
                                    }
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(TotoroxTheme.mintAccent)
                                }
                                .buttonStyle(TotoroxPressScaleStyle())
                            }

                            Text(entry.path)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(TotoroxTheme.textPrimary)
                                .textSelection(.enabled)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(TotoroxTheme.searchBackground)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }

                        Divider()

                        // Size row: for directories calculate recursively, for files show exact bytes
                        if entry.isDirectory {
                            HStack(alignment: .top) {
                                Text(language.text("folders.info.folder_size"))
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(TotoroxTheme.textSecondary)
                                Spacer()
                                if isCalculatingDirSize {
                                    HStack(spacing: 6) {
                                        ProgressView()
                                            .scaleEffect(0.8)
                                        Text(language.text("folders.info.calculating"))
                                            .font(.system(size: 12))
                                            .foregroundStyle(TotoroxTheme.textSecondary)
                                    }
                                } else if let sizeText = directorySizeText {
                                    Text(sizeText)
                                        .font(.system(size: 12, design: .monospaced))
                                        .foregroundStyle(TotoroxTheme.textPrimary)
                                        .multilineTextAlignment(.trailing)
                                } else {
                                    Text(entry.childCountText)
                                        .font(.system(size: 13, design: .monospaced))
                                        .foregroundStyle(TotoroxTheme.textPrimary)
                                }
                            }
                        } else {
                            inspectorRow(label: language.text("folders.info.exact_size"), value: entry.exactBytesText)
                        }

                        Divider()
                        inspectorRow(label: language.text("folders.info.created_at"), value: entry.formattedCreatedDate ?? language.text("folders.info.unavailable"))
                        Divider()
                        inspectorRow(label: language.text("folders.info.modified_at"), value: entry.formattedModifiedDate ?? language.text("folders.info.unavailable"))
                        Divider()
                        inspectorRow(
                            label: language.text("folders.info.posix_permissions"),
                            value: language.text("folders.info.permissions_value", entry.symbolicPermissions, entry.octalPermissions)
                        )
                    }
                    .totoroxCard()
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(TotoroxTheme.pageBackground)
            .navigationTitle(language.text("folders.info.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(language.text("common.done")) { dismiss() }
                        .fontWeight(.bold)
                }
            }
            .onAppear {
                if entry.isDirectory {
                    if let cached = ContainerMetadataCache.shared.cachedDirectorySize(for: entry.path) {
                        self.directorySizeText = cached.formattedText
                    } else {
                        isCalculatingDirSize = true
                        dirCalculationTask = Task.detached(priority: .userInitiated) {
                            let result = await DirectorySizeService.calculateSize(at: entry.path)
                            guard !Task.isCancelled else { return }
                            await MainActor.run {
                                self.directorySizeText = result.formattedText
                                self.isCalculatingDirSize = false
                            }
                        }
                    }
                }
            }
            .onDisappear {
                dirCalculationTask?.cancel()
            }
        }
    }

    private func inspectorRow(label: String, value: String) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(TotoroxTheme.textSecondary)
            Spacer()
            Text(value)
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(TotoroxTheme.textPrimary)
                .multilineTextAlignment(.trailing)
        }
    }
}

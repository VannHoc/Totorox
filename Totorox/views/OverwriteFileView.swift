import SwiftUI
import UniformTypeIdentifiers

// MARK: - Isolated Execution Progress Model (prevents full-form re-renders on progress ticks)

@MainActor
private final class OverwriteExecutionProgress: ObservableObject {
    @Published var stageText: String = ""
    @Published var detailText: String = ""
    @Published var completedCount: Int = 0
    @Published var totalCount: Int = 0
    @Published var currentFileBytesCopied: Int64 = 0
    @Published var currentFileTotalBytes: Int64 = 0
    @Published var isCancelling: Bool = false
    @Published var allowCancel: Bool = true

    private var activeTask: Task<Void, Never>? = nil

    func begin(stage: String, detail: String = "", allowCancel: Bool = true) {
        stageText = stage
        detailText = detail
        completedCount = 0
        totalCount = 0
        currentFileBytesCopied = 0
        currentFileTotalBytes = 0
        isCancelling = false
        self.allowCancel = allowCancel
    }

    func attach(_ task: Task<Void, Never>) {
        activeTask = task
    }

    func update(stage: String? = nil, detail: String? = nil, completed: Int? = nil, total: Int? = nil) {
        if let stage { stageText = stage }
        if let detail { detailText = detail }
        if let completed {
            completedCount = completed
            currentFileBytesCopied = 0
            currentFileTotalBytes = 0
        }
        if let total { totalCount = total }
    }

    func updateBytes(copied: Int64, total: Int64, fileName: String) {
        currentFileBytesCopied = copied
        currentFileTotalBytes = total
        if total > 0 {
            let copiedStr = ByteCountFormatter.string(fromByteCount: copied, countStyle: .file)
            let totalStr = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
            if totalCount > 1 {
                detailText = "\(completedCount)/\(totalCount) · \(copiedStr) / \(totalStr) — \(fileName)"
            } else {
                detailText = "\(copiedStr) / \(totalStr) — \(fileName)"
            }
        }
    }

    func cancel() {
        isCancelling = true
        activeTask?.cancel()
    }

    func finish() {
        activeTask = nil
        stageText = ""
        detailText = ""
        completedCount = 0
        totalCount = 0
        currentFileBytesCopied = 0
        currentFileTotalBytes = 0
        isCancelling = false
        allowCancel = true
    }
}

private struct OverwriteProgressCard: View {
    @ObservedObject var progress: OverwriteExecutionProgress
    let language: AppLanguage

    var body: some View {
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

        TotoroxProgressCard(
            title: progress.stageText.isEmpty ? language.text("overwrite.execute.running") : progress.stageText,
            detailText: progress.detailText,
            fraction: fraction,
            isCancelling: progress.isCancelling,
            onCancel: progress.allowCancel ? { progress.cancel() } : nil
        )
    }
}

// MARK: - OverwriteFileView (Giao diện chuẩn UI Dự án Totorox)

struct OverwriteFileView: View {
    @Environment(\.appLanguage) private var language

    // Selection State
    @State private var selectedApp: AppContainerInfo? = nil
    @State private var targetBundleIDInput: String = ""
    @State private var selectedTargetFolder: String = "Documents"
    @State private var selectedPatchURL: URL? = nil
    @State private var transientPatchURL: URL? = nil
    @State private var isPatchAntiLeakProtected: Bool = false
    @State private var patchFileSizeText: String = ""
    @State private var patchPassword: String = ""
    @State private var isPatchPasswordProtected: Bool = false
    @State private var isShowPassword: Bool = false
    @State private var showPasswordPromptDialog: Bool = false
    @State private var passwordDetectTask: Task<Void, Never>? = nil
    @State private var totoPreview: TotoPackageSummary? = nil
    @State private var totoInspectError: String? = nil
    @State private var totoPendingRiskReasons: [String] = []
    @State private var totoConfirmHasElevatedPolicy: Bool = false
    @State private var showTotoConfirmDialog: Bool = false
    
    // Custom folder dialog
    @State private var showCustomFolderSheet: Bool = false
    @State private var showCustomPathInput: Bool = false
    @State private var customFolderInput: String = ""
    @State private var pendingTargetFolder: String = "Documents"
    @State private var currentBrowsingSubpath: String = ""
    @State private var folderSearchQuery: String = ""
    @State private var browsingFolders: [DestinationFolderOption] = []
    @State private var isLoadingFolders: Bool = false
    @State private var folderBrowseError: String? = nil
    
    // Modal Sheets
    @State private var showInstalledAppsSheet: Bool = false
    @State private var showDocumentPicker: Bool = false
    @State private var appSearchQuery: String = ""
    @State private var selectedHistorySession: OverwriteBackupSession? = nil
    @State private var showClearAllBackupsConfirm: Bool = false
    
    // Execution State
    @State private var isExecuting: Bool = false
    @State private var enableSmartDiff: Bool = true
    @State private var showRestoreAllConfirm: Bool = false
    @State private var restoreAllTargetBundleID: String = ""
    @State private var restoreAllTargetAppName: String = ""
    @State private var restoreAllActiveCount: Int = 0
    @State private var isRestoringAll: Bool = false
    @State private var showRestoreAllDriftConfirm: Bool = false
    @State private var restoreAllDriftCount: Int = 0
    @StateObject private var executionProgress = OverwriteExecutionProgress()
    @State private var activeConflict: FileConflictInfo? = nil
    @State private var outcomeResult: FileIOResultWrapper? = nil
    @State private var alertMessage: String? = nil
    
    // Scanner, Backup Manager & Navigation Coordinator
    @ObservedObject private var scanner = AppContainerScanner.shared
    @ObservedObject private var backupManager = OverwriteBackupManager.shared
    @ObservedObject private var navCoordinator = AppNavigationCoordinator.shared
    @ObservedObject private var themeManager = ThemeManager.shared
    
    // Form validation
    private var hasDestinationTarget: Bool {
        selectedApp != nil
    }

    private var isSelectedPatchToto: Bool {
        selectedPatchURL?.pathExtension.lowercased() == "toto"
    }

    private var isReadyToExecute: Bool {
        guard selectedPatchURL != nil && !isExecuting else { return false }
        if isSelectedPatchToto {
            guard let preview = totoPreview, totoInspectError == nil, preview.isSupportedForInstall else {
                return false
            }
            if preview.requiresPassword && patchPassword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return false
            }
            return selectedApp != nil
        }
        return selectedApp != nil && !selectedTargetFolder.isEmpty
    }
    
    var body: some View {
        ZStack {
            GeometryReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 16) {
                        // MARK: - Khối 1: Chọn ứng dụng mục tiêu
                        targetAppCard
                        
                        // MARK: - Khối 2: Thư mục đích (Mặc định Documents & Library, ấn Đổi để tùy chọn)
                        destinationFolderCard
                        
                        // MARK: - Khối 3: Gói tệp bản vá
                        patchPackageCard

                        // MARK: - Tùy chọn tăng tốc Smart Diff & Cảnh báo chồng phiên mod
                        if selectedPatchURL?.pathExtension.lowercased() != "toto" {
                            smartDiffOptionsCard
                        }

                        if let app = selectedApp {
                            let activeCount = backupManager.activeSessions(forBundleID: app.bundleID).count
                            if activeCount > 0 {
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: "square.stack.3d.up.fill")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(Color.orange)
                                        .padding(.top, 1)
                                    Text(language.text("overwrite.backup.stacked_warning", Int64(activeCount)))
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(TotoroxTheme.textSecondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(11)
                                .background(Color.orange.opacity(0.09))
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(Color.orange.opacity(0.24), lineWidth: 0.8)
                                )
                            }
                        }

                        // MARK: - Thanh tiến trình thực thi & nút Hủy
                        if isExecuting {
                            OverwriteProgressCard(progress: executionProgress, language: language)
                                .transition(.opacity)
                        }
                        
                        // MARK: - Nút Thực thi
                        executeButton

                        // MARK: - Lịch sử ghi đè & Khôi phục về trước khi đè
                        if !backupManager.sessions.isEmpty {
                            overwriteHistorySection
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 32)
                    .frame(width: proxy.size.width > 0 ? proxy.size.width : nil)
                    .clipped()
                }
                .scrollDismissesKeyboard(.interactively)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(TotoroxTheme.tabCanvasBackground)
            
            // MARK: - Lớp Conflict Dialog (Nổi trên cùng, không bị che khuất)
            if let conflict = activeConflict {
                ZStack {
                    Color.black.opacity(0.35)
                        .ignoresSafeArea()
                        .onTapGesture { }

                    WindowsConflictDialog(conflict: conflict)
                }
                .zIndex(999)
                .transition(.opacity)
            }
        }
        .sheet(isPresented: $showInstalledAppsSheet) {
            installedAppsPickerSheet
                .preferredColorScheme(themeManager.mode.colorScheme)
                .totoroxSheetChrome()
        }
        .sheet(isPresented: $showCustomFolderSheet) {
            customFolderPickerSheet
                .preferredColorScheme(themeManager.mode.colorScheme)
                .totoroxSheetChrome()
        }
        .sheet(isPresented: $showDocumentPicker) {
            DocumentPickerWrapper(
                allowedContentTypes: [
                    UTType(filenameExtension: "toto") ?? .data,
                    UTType.zip,
                    UTType(filenameExtension: "3105") ?? .data,
                    UTType.data,
                    UTType.content
                ]
            ) { url in
                handleSelectedPatch(url: url)
            }
            .preferredColorScheme(themeManager.mode.colorScheme)
            .totoroxSheetChrome()
        }
        .totoroxCenteredOverlay(
            isPresented: showTotoConfirmDialog,
            maxWidth: 360,
            dismissOnBackdropTap: false,
            onDismiss: {
                showTotoConfirmDialog = false
                totoPendingRiskReasons = []
                totoConfirmHasElevatedPolicy = false
            }
        ) {
            TotoroxDialogCard(
                icon: "exclamationmark.shield.fill",
                tone: .destructive,
                title: language.text("toto.confirm.title"),
                message: totoConfirmHasElevatedPolicy
                    ? language.text("toto.confirm.message_fmt", totoPendingRiskReasons.map { "• \($0)" }.joined(separator: "\n"))
                    : totoPendingRiskReasons.joined(separator: "\n"),
                primaryAction: TotoroxDialogAction(
                    title: language.text("toto.confirm.continue"),
                    isDestructive: true
                ) {
                    showTotoConfirmDialog = false
                    executeTotoInstall(policyConfirmed: true)
                },
                secondaryAction: TotoroxDialogAction(title: language.text("common.cancel")) {
                    showTotoConfirmDialog = false
                    totoPendingRiskReasons = []
                    totoConfirmHasElevatedPolicy = false
                },
                onDismiss: {
                    showTotoConfirmDialog = false
                    totoPendingRiskReasons = []
                    totoConfirmHasElevatedPolicy = false
                }
            )
        }
        .totoroxCenteredOverlay(
            isPresented: outcomeResult != nil,
            maxWidth: 360,
            onDismiss: {
                outcomeResult = nil
            }
        ) {
            if let wrapper = outcomeResult {
                OverwriteOutcomeView(result: wrapper.result) {
                    outcomeResult = nil
                }
            }
        }
        .totoroxCenteredOverlay(
            isPresented: showRestoreAllConfirm,
            maxWidth: 360,
            onDismiss: { showRestoreAllConfirm = false }
        ) {
            TotoroxDialogCard(
                icon: "arrow.uturn.backward.circle.fill",
                tone: .destructive,
                title: language.text("overwrite.backup.restore_all_confirm_title"),
                message: language.text(
                    "overwrite.backup.restore_all_confirm_message",
                    Int64(restoreAllActiveCount),
                    restoreAllTargetAppName
                ),
                primaryAction: TotoroxDialogAction(
                    title: language.text("overwrite.backup.restore_confirm_action"),
                    isDestructive: true
                ) {
                    showRestoreAllConfirm = false
                    executeRestoreAllActiveSessions()
                },
                secondaryAction: TotoroxDialogAction(title: language.text("common.cancel")) {
                    showRestoreAllConfirm = false
                },
                onDismiss: { showRestoreAllConfirm = false }
            )
        }
        .totoroxCenteredOverlay(
            isPresented: showRestoreAllDriftConfirm,
            maxWidth: 360,
            onDismiss: { showRestoreAllDriftConfirm = false }
        ) {
            TotoroxDialogCard(
                icon: "exclamationmark.triangle.fill",
                tone: .destructive,
                title: language.text("overwrite.backup.drift_title"),
                message: language.text("overwrite.backup.drift_message", Int64(restoreAllDriftCount)),
                primaryAction: TotoroxDialogAction(
                    title: language.text("overwrite.backup.drift_force_action"),
                    isDestructive: true
                ) {
                    showRestoreAllDriftConfirm = false
                    executeRestoreAllActiveSessions(forceOverwriteDrifted: true)
                },
                secondaryAction: TotoroxDialogAction(title: language.text("common.cancel")) {
                    showRestoreAllDriftConfirm = false
                },
                onDismiss: { showRestoreAllDriftConfirm = false }
            )
        }
        .sheet(item: $selectedHistorySession) { session in
            OverwriteBackupDetailSheet(
                session: session,
                backupManager: backupManager
            ) {
                selectedHistorySession = nil
            }
            .preferredColorScheme(themeManager.mode.colorScheme)
            .totoroxSheetChrome()
        }
        .totoroxCenteredOverlay(
            isPresented: showClearAllBackupsConfirm,
            maxWidth: 360,
            onDismiss: { showClearAllBackupsConfirm = false }
        ) {
            TotoroxDialogCard(
                icon: "trash.fill",
                tone: .destructive,
                title: language.text("overwrite.backup.clear_all_title"),
                message: language.text("overwrite.backup.clear_all_message"),
                primaryAction: TotoroxDialogAction(
                    title: language.text("common.delete"),
                    isDestructive: true
                ) {
                    showClearAllBackupsConfirm = false
                    backupManager.clearAllSessions()
                },
                secondaryAction: TotoroxDialogAction(title: language.text("common.cancel")) {
                    showClearAllBackupsConfirm = false
                },
                onDismiss: { showClearAllBackupsConfirm = false }
            )
        }
        .totoroxErrorPopup(
            message: $alertMessage,
            action: "overwrite_file",
            endpoint: "/api/v1/overwrite-plan"
        )
        .totoroxCenteredOverlay(
            isPresented: showPasswordPromptDialog,
            maxWidth: 360,
            dismissOnBackdropTap: false,
            onDismiss: { showPasswordPromptDialog = false }
        ) {
            TotoroxDialogCard(
                icon: "lock.fill",
                tone: .mint,
                title: language.text("overwrite.alert.password_title"),
                message: language.text("overwrite.alert.password_message"),
                primaryAction: TotoroxDialogAction(title: language.text("overwrite.alert.password_confirm")) {
                    showPasswordPromptDialog = false
                    executePatch()
                },
                secondaryAction: TotoroxDialogAction(title: language.text("common.cancel")) {
                    showPasswordPromptDialog = false
                },
                onDismiss: { showPasswordPromptDialog = false }
            ) {
                TotoroxDialogInputField(
                    placeholder: language.text("overwrite.alert.password_placeholder"),
                    text: $patchPassword,
                    isSecure: true,
                    submitLabel: .done
                ) {
                    showPasswordPromptDialog = false
                    executePatch()
                }
            }
        }
        .task {
            if scanner.apps.isEmpty {
                scanner.prewarmOnLaunch()
            }
            consumePendingNavigationIfNeeded()
        }
        .onChange(of: navCoordinator.pendingOverwritePatchURL) { _ in
            consumePendingNavigationIfNeeded()
        }
        .onChange(of: navCoordinator.pendingOverwriteBundleCandidates) { _ in
            consumePendingNavigationIfNeeded()
        }
        .onDisappear {
            if !isExecuting, let transientPatchURL {
                try? FileManager.default.removeItem(at: transientPatchURL)
                self.transientPatchURL = nil
                if selectedPatchURL == transientPatchURL { selectedPatchURL = nil }
            }
        }
    }
    
    // MARK: - Card 1: Chọn ứng dụng mục tiêu
    private var targetAppCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "app.dashed")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(TotoroxTheme.mintAccent)
                
                Text(language.text("overwrite.target_app.title"))
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                
                Spacer()
                
                if hasDestinationTarget {
                    Text(language.text("overwrite.target_app.selected"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(TotoroxTheme.mintAccent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(TotoroxTheme.mintAccent.opacity(0.12))
                        .clipShape(Capsule())
                }
            }
            
            if let app = selectedApp {
                // Đã chọn app
                HStack(spacing: 12) {
                    AppIconAvatarView(info: app, size: 48)
                    
                    VStack(alignment: .leading, spacing: 3) {
                        Text(app.appName)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(TotoroxTheme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        
                        if app.appName.caseInsensitiveCompare(app.bundleID) != .orderedSame {
                            Text(app.bundleID)
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                .foregroundStyle(TotoroxTheme.mintAccent)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        
                        Text(app.shortDataPath)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    
                    Spacer(minLength: 0)
                }
                .padding(12)
                .background(TotoroxTheme.searchBackground.opacity(0.6))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                
                HStack(spacing: 10) {
                    Button {
                        showInstalledAppsSheet = true
                        Task {
                            _ = await scanner.scanAllContainers(forceRefresh: false)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                            Text(language.text("overwrite.target_app.change"))
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(TotoroxTheme.mintAccent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(TotoroxTheme.mintAccent.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                    
                    Button {
                        selectedApp = nil
                        targetBundleIDInput = ""
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                            .frame(width: 44, height: 44)
                            .background(TotoroxTheme.searchBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                }
            } else {
                // Chưa chọn app
                VStack(spacing: 12) {
                    Button {
                        showInstalledAppsSheet = true
                        Task {
                            _ = await scanner.scanAllContainers(forceRefresh: false)
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "list.bullet")
                                .font(.system(size: 14, weight: .bold))
                            Text(language.text("overwrite.target_app.choose_installed"))
                                .font(.system(size: 14, weight: .bold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(TotoroxTheme.mintAccent)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .shadow(color: TotoroxTheme.mintAccent.opacity(0.25), radius: 6, y: 3)
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                    
                    // Quick manual Bundle ID input
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                        
                        TextField(
                            "",
                            text: $targetBundleIDInput,
                            prompt: Text(language.text("overwrite.target_app.bundle_placeholder"))
                                .foregroundColor(TotoroxTheme.textSecondary)
                        )
                        .font(.system(size: 13))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .tint(TotoroxTheme.mintAccent)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        
                        if !targetBundleIDInput.isEmpty {
                            Button(language.text("overwrite.target_app.find")) {
                                resolveManualBundleID()
                            }
                            .buttonStyle(TotoroxPressScaleStyle())
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(TotoroxTheme.mintAccent)
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .background(TotoroxTheme.searchBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
        .modifier(TotoroxCardModifier(cornerRadius: 16, padding: 16))
    }
    
    // MARK: - Card 2: Thư mục đích (Mặc định Documents & Library, ấn Đổi để tùy chọn)
    private var destinationFolderCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "folder.badge.gearshape")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(TotoroxTheme.mintAccent)
                
                Text(language.text("overwrite.dest_folder.title"))
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                
                Spacer()
                
                Text(isSelectedPatchToto ? (totoPreview?.rootAnchor.rawValue ?? "Documents") : selectedTargetFolder)
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(TotoroxTheme.mintAccent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(TotoroxTheme.mintAccent.opacity(0.12))
                    .clipShape(Capsule())
            }

            if isSelectedPatchToto {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(TotoroxTheme.mintAccent)
                    Text(language.text("toto.preview.anchor_note_fmt", totoPreview?.rootAnchor.rawValue ?? "Documents"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                }
                .padding(.vertical, 4)
            } else {
            // Selector Pills (Documents / Library / Chọn thư mục)
            HStack(spacing: 8) {
                // Button 1: Documents
                Button {
                    selectedTargetFolder = "Documents"
                } label: {
                    HStack(spacing: 4) {
                        if selectedTargetFolder == "Documents" {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                        }
                        Text("Documents")
                            .font(.system(size: 12.5, weight: .bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                    }
                    .foregroundStyle(selectedTargetFolder == "Documents" ? .white : TotoroxTheme.textPrimary)
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
                    .background(selectedTargetFolder == "Documents" ? TotoroxTheme.mintAccent : TotoroxTheme.searchBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(TotoroxPressScaleStyle())
                
                // Button 2: Library
                Button {
                    selectedTargetFolder = "Library"
                } label: {
                    HStack(spacing: 4) {
                        if selectedTargetFolder == "Library" {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                        }
                        Text("Library")
                            .font(.system(size: 12.5, weight: .bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                    }
                    .foregroundStyle(selectedTargetFolder == "Library" ? .white : TotoroxTheme.textPrimary)
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
                    .background(selectedTargetFolder == "Library" ? TotoroxTheme.mintAccent : TotoroxTheme.searchBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(TotoroxPressScaleStyle())
                
                // Button 3: Chọn thư mục (Tuỳ chọn thư mục khác)
                Button {
                    openCustomFolderPicker()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 11, weight: .bold))
                        Text(language.text("overwrite.dest_folder.change"))
                            .font(.system(size: 12.5, weight: .bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                    }
                    .foregroundStyle(selectedTargetFolder != "Documents" && selectedTargetFolder != "Library" ? .white : TotoroxTheme.mintAccent)
                    .padding(.horizontal, 10)
                    .frame(height: 38)
                    .fixedSize(horizontal: true, vertical: false)
                    .background(
                        selectedTargetFolder != "Documents" && selectedTargetFolder != "Library"
                            ? TotoroxTheme.mintAccent
                            : TotoroxTheme.mintAccent.opacity(0.12)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(TotoroxPressScaleStyle())
                .layoutPriority(1)
            }
            }
            
            // Path preview
            let previewFolder = isSelectedPatchToto ? (totoPreview?.rootAnchor.rawValue ?? "Documents") : selectedTargetFolder
            HStack(spacing: 6) {
                Image(systemName: "arrow.turn.down.right")
                    .font(.system(size: 11))
                    .foregroundStyle(TotoroxTheme.textSecondary)
                
                if let app = selectedApp {
                    Text("\(app.bundleID)/\(previewFolder)/")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(language.text("overwrite.dest_folder.app_container_placeholder", previewFolder))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .modifier(TotoroxCardModifier(cornerRadius: 16, padding: 16))
    }
    
    // MARK: - Card 3: Gói tệp bản vá
    private var patchPackageCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "archivebox.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(TotoroxTheme.mintAccent)
                
                Text(language.text("overwrite.patch.title"))
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                
                Spacer()
                
                if let patch = selectedPatchURL {
                    HStack(spacing: 4) {
                        if isPatchPasswordProtected {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 9))
                            Text(language.text("overwrite.patch.has_password"))
                                .font(.system(size: 11, weight: .bold))
                        } else {
                            Text(patch.pathExtension.uppercased())
                                .font(.system(size: 11, weight: .bold))
                        }
                    }
                    .foregroundStyle(isPatchPasswordProtected ? Color.orange : TotoroxTheme.mintAccent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background((isPatchPasswordProtected ? Color.orange : TotoroxTheme.mintAccent).opacity(0.12))
                    .clipShape(Capsule())
                }
            }
            
            if let patch = selectedPatchURL {
                // Đã chọn tệp
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill((isPatchPasswordProtected ? Color.orange : TotoroxTheme.mintAccent).opacity(0.15))
                            .frame(width: 44, height: 44)
                        
                        Image(systemName: isPatchPasswordProtected ? "lock.doc.fill" : "doc.zipper")
                            .font(.system(size: 20))
                            .foregroundStyle(isPatchPasswordProtected ? Color.orange : TotoroxTheme.mintAccent)
                    }
                    
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(Self.breakableFileName(patch.lastPathComponent))
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(TotoroxTheme.textPrimary)
                                .lineLimit(2)
                                .truncationMode(.middle)
                                .minimumScaleFactor(0.88)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            
                            if isPatchAntiLeakProtected {
                                HStack(spacing: 3) {
                                    Image(systemName: "shield.lefthalf.filled")
                                        .font(.system(size: 9))
                                    Text(language.text("overwrite.patch.protected_badge"))
                                        .font(.system(size: 10, weight: .bold))
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.orange.opacity(0.15))
                                .foregroundStyle(Color.orange)
                                .clipShape(Capsule())
                                .fixedSize()
                            }

                            if isPatchPasswordProtected {
                                HStack(spacing: 3) {
                                    Image(systemName: "lock.fill")
                                        .font(.system(size: 9))
                                    Text(language.text("overwrite.patch.locked_badge"))
                                        .font(.system(size: 10, weight: .bold))
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.orange.opacity(0.15))
                                .foregroundStyle(Color.orange)
                                .clipShape(Capsule())
                                .fixedSize()
                            }
                        }
                        
                        Text(patchFileSizeText.isEmpty ? language.text("overwrite.patch.valid_format") : patchFileSizeText)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    
                    Spacer(minLength: 0)
                }
                .padding(10)
                .background(TotoroxTheme.searchBackground.opacity(0.6))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                
                if isSelectedPatchToto {
                    if let preview = totoPreview {
                        totoPreviewSection(preview)
                    } else if let inspectErr = totoInspectError {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(Color.red)
                            Text(inspectErr)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Color.red)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.red.opacity(0.10))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
                if !isSelectedPatchToto || isPatchPasswordProtected {
                // MARK: Ô nhập mật khẩu gói (Hỗ trợ giải mã gói .3105 / zip / .toto mã hóa)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: isPatchPasswordProtected ? "lock.fill" : "lock")
                            .font(.system(size: 14))
                            .foregroundStyle(isPatchPasswordProtected ? Color.orange : TotoroxTheme.textSecondary)
                        
                        let pwdPlaceholder = language.text(
                            isPatchPasswordProtected
                                ? "overwrite.patch.password_required_placeholder"
                                : "overwrite.patch.password_optional_placeholder"
                        )
                        if isShowPassword {
                            TextField(
                                "",
                                text: $patchPassword,
                                prompt: Text(pwdPlaceholder).foregroundColor(TotoroxTheme.textSecondary)
                            )
                            .font(.system(size: 13))
                            .foregroundStyle(TotoroxTheme.textPrimary)
                            .tint(TotoroxTheme.mintAccent)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                            .onChange(of: patchPassword) { newPass in
                                tryAutoDetectBundleID(password: newPass)
                            }
                        } else {
                            SecureField(
                                "",
                                text: $patchPassword,
                                prompt: Text(pwdPlaceholder).foregroundColor(TotoroxTheme.textSecondary)
                            )
                            .font(.system(size: 13))
                            .foregroundStyle(TotoroxTheme.textPrimary)
                            .tint(TotoroxTheme.mintAccent)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                            .onChange(of: patchPassword) { newPass in
                                tryAutoDetectBundleID(password: newPass)
                            }
                        }
                        
                        Button {
                            isShowPassword.toggle()
                        } label: {
                            Image(systemName: isShowPassword ? "eye.slash.fill" : "eye.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(TotoroxTheme.textSecondary)
                        }
                        .buttonStyle(TotoroxPressScaleStyle())
                        
                        if !patchPassword.isEmpty {
                            Button {
                                patchPassword = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 13))
                                    .foregroundStyle(TotoroxTheme.textSecondary)
                            }
                            .buttonStyle(TotoroxPressScaleStyle())
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 42)
                    .background(TotoroxTheme.searchBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(
                                isPatchPasswordProtected && patchPassword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    ? Color.orange.opacity(0.6)
                                    : Color.clear,
                                lineWidth: 1.2
                            )
                    )
                    
                    if isPatchPasswordProtected {
                        HStack(spacing: 4) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .font(.system(size: 11))
                            Text(language.text("overwrite.patch.password_hint"))
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(Color.orange)
                        .padding(.leading, 4)
                    }
                }
                }
                
                HStack(spacing: 10) {
                    Button {
                        showDocumentPicker = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                            Text(language.text("overwrite.patch.change_file"))
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(TotoroxTheme.mintAccent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 38)
                        .background(TotoroxTheme.mintAccent.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                    
                    Button {
                        passwordDetectTask?.cancel()
                        passwordDetectTask = nil
                        selectedPatchURL = nil
                        patchFileSizeText = ""
                        patchPassword = ""
                        isPatchPasswordProtected = false
                        isShowPassword = false
                        totoPreview = nil
                        totoInspectError = nil
                        totoPendingRiskReasons = []
                        showTotoConfirmDialog = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                            .frame(width: 38, height: 38)
                            .background(TotoroxTheme.searchBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                }
            } else {
                // Chưa chọn tệp
                Button {
                    showDocumentPicker = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 15, weight: .bold))
                        Text(language.text("overwrite.patch.choose_file"))
                            .font(.system(size: 14, weight: .bold))
                    }
                    .foregroundStyle(TotoroxTheme.mintAccent)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(TotoroxTheme.mintAccent.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(TotoroxPressScaleStyle())
            }
        }
        .modifier(TotoroxCardModifier(cornerRadius: 16, padding: 16))
    }

    @ViewBuilder
    private func totoPreviewSection(_ summary: TotoPackageSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Image(systemName: summary.trusted ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 11, weight: .bold))
                    Text(language.text(summary.trusted ? "toto.preview.badge_verified" : "toto.preview.badge_unverified"))
                        .font(.system(size: 11, weight: .bold))
                }
                .foregroundStyle(summary.trusted ? TotoroxTheme.mintAccent : Color.orange)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background((summary.trusted ? TotoroxTheme.mintAccent : Color.orange).opacity(0.14))
                .clipShape(Capsule())

                Spacer()

                let rawSizeText = ByteCountFormatter.string(
                    fromByteCount: Int64(min(summary.totalRawSize, UInt64(Int64.max))),
                    countStyle: .file
                )
                Text(language.text("toto.preview.files_count_fmt", Int64(summary.fileCount), rawSizeText))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(TotoroxTheme.textSecondary)
            }

            if !summary.packageName.isEmpty {
                Text(summary.packageName)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .lineLimit(2)
            }

            VStack(alignment: .leading, spacing: 4) {
                if !summary.author.isEmpty {
                    Text("\(language.text("toto.preview.author_label")): \(summary.author)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                }
                if !summary.createdAt.isEmpty {
                    Text("\(language.text("toto.preview.created_label")): \(TotoPreviewModel.formattedCreatedDate(summary.createdAt, locale: language.locale))")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                }
                if !summary.bundleIDs.isEmpty {
                    Text("\(language.text("toto.preview.target_label")): \(summary.bundleIDs.joined(separator: ", "))")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                        .lineLimit(2)
                }
            }

            if let unsupported = summary.unsupportedMessage(language: language) {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "xmark.octagon.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.red)
                    Text(unsupported)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.red)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .padding(10)
        .background(TotoroxTheme.searchBackground.opacity(0.6))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
    
    // MARK: - Tùy chọn Smart Diff (Bỏ qua tệp giống hệt)
    private var smartDiffOptionsCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "bolt.horizontal.circle.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(TotoroxTheme.mintAccent)

            VStack(alignment: .leading, spacing: 2) {
                Text(language.text("overwrite.options.smart_diff"))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                Text(language.text("overwrite.options.smart_diff_hint"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(TotoroxTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Toggle("", isOn: $enableSmartDiff)
                .labelsHidden()
                .tint(TotoroxTheme.mintAccent)
                .disabled(isExecuting)
        }
        .modifier(TotoroxCardModifier(cornerRadius: 14, padding: 12))
    }

    // MARK: - Nút Thực thi Đè File
    private var executeButton: some View {
        Button {
            executePatch()
        } label: {
            HStack(spacing: 8) {
                if isExecuting {
                    ProgressView()
                        .tint(.white)
                    Text(language.text("overwrite.execute.running"))
                        .font(.system(size: 15, weight: .bold))
                } else {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 15, weight: .bold))
                    Text(language.text("overwrite.execute.button"))
                        .font(.system(size: 15, weight: .bold))
                }
            }
            .foregroundStyle((isReadyToExecute || isExecuting) ? .white : TotoroxTheme.disabledText)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background((isReadyToExecute || isExecuting) ? TotoroxTheme.mintAccent : TotoroxTheme.disabledBackground)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: isReadyToExecute ? TotoroxTheme.mintAccent.opacity(0.3) : Color.clear, radius: 8, y: 4)
        }
        .buttonStyle(TotoroxPressScaleStyle())
        .disabled(!isReadyToExecute)
    }

    // MARK: - Lịch sử ghi đè & Khôi phục dữ liệu
    private var overwriteHistorySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                HStack(spacing: 6) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(TotoroxTheme.mintAccent)
                    Text(language.text("overwrite.backup.history_title"))
                        .font(.system(size: 15.5, weight: .bold))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                }

                Spacer()

                if backupManager.totalStoredBackupBytes > 0 {
                    Text(ByteCountFormatter.string(fromByteCount: backupManager.totalStoredBackupBytes, countStyle: .file))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(TotoroxTheme.searchBackground)
                        .clipShape(Capsule())
                }

                Button(language.text("overwrite.backup.clear_all")) {
                    showClearAllBackupsConfirm = true
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.red.opacity(0.85))
                .buttonStyle(TotoroxPressScaleStyle())
                .disabled(isRestoringAll)
            }

            if let primaryActiveBundle = primaryStackedBundleInfo {
                Button {
                    restoreAllTargetBundleID = primaryActiveBundle.bundleID
                    restoreAllTargetAppName = primaryActiveBundle.appName
                    restoreAllActiveCount = primaryActiveBundle.count
                    showRestoreAllConfirm = true
                } label: {
                    HStack(spacing: 7) {
                        if isRestoringAll {
                            ProgressView()
                                .tint(TotoroxTheme.mintAccent)
                                .scaleEffect(0.8)
                        } else {
                            Image(systemName: "arrow.counterclockwise.circle.fill")
                                .font(.system(size: 14, weight: .bold))
                        }
                        Text(language.text("overwrite.backup.restore_all_stock", Int64(primaryActiveBundle.count)))
                            .font(.system(size: 13, weight: .bold))
                        Spacer()
                        Text(primaryActiveBundle.appName)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                            .lineLimit(1)
                    }
                    .foregroundStyle(TotoroxTheme.mintAccent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(TotoroxTheme.mintAccent.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(TotoroxTheme.mintAccent.opacity(0.25), lineWidth: 0.8)
                    )
                }
                .buttonStyle(TotoroxPressScaleStyle(scale: 0.985))
                .disabled(isRestoringAll || isExecuting)
            }

            VStack(spacing: 8) {
                ForEach(backupManager.sessions) { session in
                    let backupText = ByteCountFormatter.string(fromByteCount: session.totalBackupBytes, countStyle: .file)
                    let accent = session.isRestored ? Color.blue : TotoroxTheme.mintAccent
                    Button {
                        selectedHistorySession = session
                    } label: {
                        HStack(alignment: .center, spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(accent.opacity(0.14))
                                    .frame(width: 42, height: 42)
                                Image(systemName: session.isRestored ? "checkmark.circle.fill" : "arrow.uturn.backward.circle.fill")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(accent)
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                Text(Self.breakableFileName(session.patchName))
                                    .font(.system(size: 14, weight: .bold, design: .rounded))
                                    .foregroundStyle(TotoroxTheme.textPrimary)
                                    .lineLimit(2)
                                    .truncationMode(.middle)
                                    .minimumScaleFactor(0.88)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)

                                Text(session.appName)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(TotoroxTheme.textSecondary)
                                    .lineLimit(1)

                                HStack(spacing: 6) {
                                    Text(backupText)
                                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(accent)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 2.5)
                                        .background(accent.opacity(0.11))
                                        .clipShape(Capsule())

                                    if session.isRestored {
                                        Text(language.text("overwrite.backup.badge_restored"))
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(Color.blue)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2.5)
                                            .background(Color.blue.opacity(0.12))
                                            .clipShape(Capsule())
                                    }
                                }
                                .padding(.top, 1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.55))
                        }
                        .modifier(TotoroxCardModifier(cornerRadius: 14, padding: 13))
                    }
                    .buttonStyle(TotoroxPressScaleStyle(scale: 0.985))
                }
            }
        }
    }

    private var primaryStackedBundleInfo: (bundleID: String, appName: String, count: Int)? {
        guard let app = selectedApp, !app.bundleID.isEmpty else { return nil }
        let active = backupManager.activeSessions(forBundleID: app.bundleID)
        guard active.count >= 2 else { return nil }
        return (app.bundleID, app.appName, active.count)
    }

    private func executeRestoreAllActiveSessions(forceOverwriteDrifted: Bool = false) {
        let bundleID = restoreAllTargetBundleID
        guard !bundleID.isEmpty, !isRestoringAll else { return }
        let activeLanguage = language
        let backupManagerRef = backupManager
        let bgGuard = FileIOBackgroundTaskGuard(name: "TotoroxRestoreAllStock")
        bgGuard.begin()
        isRestoringAll = true

        Task {
            defer {
                Task { @MainActor in
                    bgGuard.end()
                    self.isRestoringAll = false
                }
            }
            let results = await backupManagerRef.restoreAllActiveSessions(
                forBundleID: bundleID,
                forceOverwriteDrifted: forceOverwriteDrifted
            )
            let totalRestored = results.reduce(0) { $0 + $1.restoredOriginalCount }
            let totalDeleted = results.reduce(0) { $0 + $1.deletedNewCount }
            let totalFailed = results.reduce(0) { $0 + $1.failedItems.count }
            let firstDriftCount = results.first(where: { !$0.driftedPaths.isEmpty })?.driftedPaths.count ?? 0

            await MainActor.run {
                if !forceOverwriteDrifted && firstDriftCount > 0 {
                    self.restoreAllDriftCount = firstDriftCount
                    self.showRestoreAllDriftConfirm = true
                    TotoroxHaptics.error()
                } else if totalFailed > 0 {
                    self.alertMessage = activeLanguage.text(
                        "overwrite.backup.restore_partial",
                        Int64(totalRestored),
                        Int64(totalDeleted),
                        Int64(totalFailed)
                    )
                    TotoroxHaptics.error()
                } else if results.isEmpty {
                    self.alertMessage = activeLanguage.text("overwrite.backup.already_restored")
                } else {
                    self.alertMessage = activeLanguage.text(
                        "overwrite.backup.restore_all_success",
                        Int64(results.count),
                        Int64(totalRestored),
                        Int64(totalDeleted)
                    )
                    TotoroxHaptics.success()
                }
            }
        }
    }

    /// Cho phép xuống dòng mượt sau dấu `_`, `-`, `.` để tên tệp dài không có dấu cách vẫn hiển thị đủ 2 dòng.
    private static func breakableFileName(_ name: String) -> String {
        name
            .replacingOccurrences(of: "_", with: "_\u{200B}")
            .replacingOccurrences(of: "-", with: "-\u{200B}")
            .replacingOccurrences(of: ".", with: ".\u{200B}")
    }
    
    // MARK: - Modal Sheet: Chọn ứng dụng đã cài đặt
    private var installedAppsPickerSheet: some View {
        NavigationView {
            VStack(spacing: 0) {
                TotoroxSearchBar(
                    text: $appSearchQuery,
                    placeholder: language.text("overwrite.apps_sheet.search_placeholder")
                )
                .textInputAutocapitalization(.never)
                .padding(.vertical, 10)

                ContainerScanProgressBanner(language: language)

                Divider()
                
                // Apps List
                let filteredApps = filteredInstalledApps
                if filteredApps.isEmpty {
                    ScrollView {
                        VStack(spacing: 12) {
                            if scanner.isLoading {
                                ProgressView()
                                    .tint(TotoroxTheme.mintAccent)
                                Text(language.text("overwrite.apps_sheet.scanning"))
                                    .font(.system(size: 14))
                                    .foregroundStyle(TotoroxTheme.textSecondary)
                            } else {
                                Image(systemName: "app.badge.questionmark")
                                    .font(.system(size: 40))
                                    .foregroundStyle(TotoroxTheme.textSecondary)
                                Text(language.text("overwrite.apps_sheet.empty"))
                                    .font(.system(size: 14))
                                    .foregroundStyle(TotoroxTheme.textSecondary)
                                if !appSearchQuery.isEmpty {
                                    TotoroxSearchReset(title: language.text("modstore.search.clear")) {
                                        appSearchQuery = ""
                                        dismissPickerKeyboard()
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 48)
                    }
                    .scrollDismissesKeyboard(.interactively)
                } else {
                    List {
                        ForEach(filteredApps) { app in
                            Button {
                                selectApp(app)
                                showInstalledAppsSheet = false
                            } label: {
                                HStack(spacing: 12) {
                                    AppIconAvatarView(info: app, size: 44)
                                    
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(app.appName)
                                            .font(.system(size: 14.5, weight: .bold))
                                            .foregroundStyle(TotoroxTheme.textPrimary)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                            .minimumScaleFactor(0.82)
                                        
                                        if app.appName.caseInsensitiveCompare(app.bundleID) != .orderedSame {
                                            Text(app.bundleID)
                                                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                                .foregroundStyle(TotoroxTheme.mintAccent)
                                                .lineLimit(1)
                                                .truncationMode(.tail)
                                                .minimumScaleFactor(0.85)
                                        }
                                    }
                                    
                                    Spacer()
                                    
                                    if selectedApp?.bundleID == app.bundleID {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 18))
                                            .foregroundStyle(TotoroxTheme.mintAccent)
                                    }
                                }
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(TotoroxPressScaleStyle(scale: 0.985))
                            .listRowBackground(TotoroxTheme.cardBackground)
                            .listRowSeparatorTint(TotoroxTheme.dividerColor)
                        }
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .background(TotoroxTheme.pageBackground)
                }
            }
            .background(TotoroxTheme.pageBackground)
            .navigationTitle(language.text("overwrite.apps_sheet.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.text("common.close")) {
                        showInstalledAppsSheet = false
                    }
                    .foregroundColor(TotoroxTheme.mintAccent)
                }
                
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task {
                            _ = await scanner.scanAllContainers(forceRefresh: true)
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .foregroundColor(TotoroxTheme.mintAccent)
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                }
            }
            .onAppear {
                if scanner.apps.isEmpty {
                    Task {
                        _ = await scanner.scanAllContainers(forceRefresh: false)
                    }
                }
            }
        }
    }
    
    // MARK: - Modal Sheet: Tùy chọn thư mục đích
    private struct DestinationFolderOption: Identifiable, Hashable {
        var id: String { relativePath }
        let title: String
        let relativePath: String
        let childCount: Int?
        let isVirtualSuggestion: Bool
    }

    private var filteredBrowsingFolders: [DestinationFolderOption] {
        let query = folderSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return browsingFolders }
        return browsingFolders.filter {
            $0.title.lowercased().contains(query) || $0.relativePath.lowercased().contains(query)
        }
    }

    private func dismissPickerKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private var customFolderPickerSheet: some View {
        NavigationView {
            VStack(spacing: 0) {
                // Header điều hướng & tìm kiếm đồng bộ với tab Thư mục
                VStack(spacing: 8) {
                    // Hàng nút Lùi + Thanh Breadcrumb dạng Pill cuộn ngang
                    if let app = selectedApp {
                        let canNavigateBack = !currentBrowsingSubpath.isEmpty
                        let segments = currentBrowsingSubpath.split(separator: "/").map(String.init)
                        HStack(spacing: 8) {
                            Button {
                                dismissPickerKeyboard()
                                if canNavigateBack {
                                    navigateUpContainerFolder()
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "chevron.left")
                                        .font(.system(size: 13, weight: .bold))
                                    Text(language.text("folders.nav_back"))
                                        .font(.system(size: 13, weight: .semibold))
                                        .lineLimit(1)
                                }
                                .fixedSize(horizontal: true, vertical: false)
                                .foregroundStyle(canNavigateBack ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary.opacity(0.35))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(TotoroxTheme.searchBackground)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(TotoroxPressScaleStyle())
                            .disabled(!canNavigateBack)

                            ScrollViewReader { crumbProxy in
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 6) {
                                        Button {
                                            dismissPickerKeyboard()
                                            browseContainerSubpath("")
                                        } label: {
                                            HStack(spacing: 4) {
                                                Image(systemName: "internaldrive.fill")
                                                    .font(.system(size: 12))
                                                Text(app.bundleID)
                                                    .font(.system(size: 12, weight: segments.isEmpty ? .bold : .medium))
                                                    .lineLimit(1)
                                                    .truncationMode(.tail)
                                            }
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(segments.isEmpty ? TotoroxTheme.mintAccent : TotoroxTheme.searchBackground)
                                            .foregroundColor(segments.isEmpty ? .white : TotoroxTheme.textPrimary)
                                            .clipShape(Capsule())
                                        }
                                        .buttonStyle(TotoroxPressScaleStyle())
                                        .id(0)

                                        ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 10, weight: .bold))
                                                .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.5))

                                            let partialPath = segments.prefix(index + 1).joined(separator: "/")
                                            let isLast = (index == segments.count - 1)
                                            Button {
                                                dismissPickerKeyboard()
                                                pendingTargetFolder = partialPath
                                                customFolderInput = partialPath
                                                browseContainerSubpath(partialPath)
                                            } label: {
                                                Text(segment)
                                                    .font(.system(size: 12, weight: isLast ? .bold : .medium))
                                                    .lineLimit(1)
                                                    .truncationMode(.tail)
                                                    .padding(.horizontal, 10)
                                                    .padding(.vertical, 5)
                                                    .background(isLast ? TotoroxTheme.mintAccent : TotoroxTheme.searchBackground)
                                                    .foregroundColor(isLast ? .white : TotoroxTheme.textPrimary)
                                                    .clipShape(Capsule())
                                            }
                                            .buttonStyle(TotoroxPressScaleStyle())
                                            .id(index + 1)
                                        }
                                    }
                                    .padding(.trailing, 4)
                                }
                                .onChange(of: currentBrowsingSubpath) { _ in
                                    withAnimation(.easeOut(duration: 0.15)) {
                                        crumbProxy.scrollTo(segments.count, anchor: .trailing)
                                    }
                                }
                                .onAppear {
                                    crumbProxy.scrollTo(segments.count, anchor: .trailing)
                                }
                            }

                            if isLoadingFolders {
                                ProgressView()
                                    .scaleEffect(0.8)
                                    .tint(TotoroxTheme.mintAccent)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.top, 8)
                    } else {
                        HStack(spacing: 6) {
                            Image(systemName: "info.circle")
                                .font(.system(size: 12))
                                .foregroundColor(.orange)
                            Text(language.text("overwrite.folder.no_app_hint"))
                                .font(.system(size: 12))
                                .foregroundColor(TotoroxTheme.textSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.top, 8)
                    }

                    // Hàng Thanh tìm kiếm + Nút bật/tắt nhập đường dẫn tùy chỉnh (icon bút chì)
                    HStack(spacing: 8) {
                        TotoroxSearchBar(
                            text: $folderSearchQuery,
                            placeholder: selectedApp.map { language.text("overwrite.folder.search_in_app", $0.bundleID) }
                                ?? language.text("overwrite.folder.search_placeholder"),
                            horizontalInset: 0
                        )
                        .textInputAutocapitalization(.never)

                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                showCustomPathInput.toggle()
                            }
                        } label: {
                            Image(systemName: "pencil")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(showCustomPathInput ? .white : TotoroxTheme.mintAccent)
                                .frame(width: 44, height: 44)
                                .background(showCustomPathInput ? TotoroxTheme.mintAccent : TotoroxTheme.searchBackground)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(TotoroxPressScaleStyle())
                        .accessibilityLabel(language.text("overwrite.folder.custom_input_a11y"))
                    }
                    .padding(.horizontal, 14)

                    // Ô nhập đường dẫn tùy chỉnh thu gọn (chỉ hiện khi bấm nút bút chì)
                    if showCustomPathInput {
                        HStack(spacing: 8) {
                            Image(systemName: "folder.badge.gearshape")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(TotoroxTheme.mintAccent)

                            TextField(language.text("overwrite.folder.custom_example"), text: $customFolderInput)
                                .font(.system(size: 13.5, design: .monospaced))
                                .foregroundStyle(TotoroxTheme.textPrimary)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled(true)
                                .onChange(of: customFolderInput) { newVal in
                                    let trimmed = newVal.trimmingCharacters(in: .whitespacesAndNewlines)
                                    if !trimmed.isEmpty {
                                        pendingTargetFolder = trimmed
                                    }
                                }

                            if !customFolderInput.isEmpty {
                                Button {
                                    customFolderInput = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 14))
                                        .foregroundStyle(TotoroxTheme.textSecondary)
                                }
                                .buttonStyle(TotoroxPressScaleStyle())
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(TotoroxTheme.searchBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(TotoroxTheme.mintAccent.opacity(0.45), lineWidth: 1)
                        )
                        .padding(.horizontal, 14)
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .padding(.bottom, 10)
                .background(TotoroxTheme.cardBackground)
                .shadow(color: Color.black.opacity(0.02), radius: 4, x: 0, y: 2)

                // Danh sách thư mục dạng Card trắng đồng bộ với tab Thư mục
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 8) {
                        if let err = folderBrowseError, !err.isEmpty {
                            Text(err)
                                .font(.system(size: 12))
                                .foregroundColor(.orange)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 4)
                        }

                        if !isLoadingFolders && filteredBrowsingFolders.isEmpty {
                            VStack(spacing: 12) {
                                Image(systemName: "folder")
                                    .font(.system(size: 42))
                                    .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.4))
                                Text(folderSearchQuery.isEmpty
                                     ? language.text("overwrite.folder.empty_subfolders")
                                     : language.text("overwrite.folder.no_match"))
                                    .font(.system(size: 14))
                                    .foregroundStyle(TotoroxTheme.textSecondary)
                                    .multilineTextAlignment(.center)
                                if !folderSearchQuery.isEmpty {
                                    TotoroxSearchReset(title: language.text("modstore.search.clear")) {
                                        folderSearchQuery = ""
                                        dismissPickerKeyboard()
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 52)
                        } else {
                            ForEach(filteredBrowsingFolders) { folder in
                                let isSelected = (pendingTargetFolder == folder.relativePath)
                                HStack(spacing: 10) {
                                    Button {
                                        dismissPickerKeyboard()
                                        pendingTargetFolder = folder.relativePath
                                        customFolderInput = folder.relativePath
                                        if !folder.isVirtualSuggestion {
                                            browseContainerSubpath(folder.relativePath)
                                        }
                                    } label: {
                                        HStack(spacing: 10) {
                                            ZStack {
                                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                    .fill(TotoroxTheme.mintAccent.opacity(0.12))
                                                    .frame(width: 40, height: 40)

                                                Image(systemName: "folder.fill")
                                                    .font(.system(size: 18))
                                                    .foregroundStyle(TotoroxTheme.mintAccent)
                                            }

                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(folder.title)
                                                    .font(.system(size: 14.5, weight: .bold))
                                                    .foregroundStyle(TotoroxTheme.textPrimary)
                                                    .lineLimit(2)
                                                    .fixedSize(horizontal: false, vertical: true)

                                                HStack(spacing: 4) {
                                                    Text(language.text("folders.folder_type"))
                                                        .font(.system(size: 11, weight: .medium))
                                                        .foregroundStyle(TotoroxTheme.mintAccent)
                                                    if let count = folder.childCount {
                                                        Text(language.text("common.items_paren_count", count))
                                                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                                            .foregroundStyle(TotoroxTheme.mintAccent)
                                                    }
                                                }
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(TotoroxTheme.mintAccent.opacity(0.12))
                                                .clipShape(Capsule())
                                            }

                                            Spacer(minLength: 4)
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(TotoroxPressScaleStyle(scale: 0.985))

                                    Button {
                                        dismissPickerKeyboard()
                                        pendingTargetFolder = folder.relativePath
                                        customFolderInput = folder.relativePath
                                    } label: {
                                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 20))
                                            .foregroundStyle(isSelected ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary.opacity(0.35))
                                            .frame(width: 30, height: 30)
                                    }
                                    .buttonStyle(TotoroxPressScaleStyle())
                                }
                                .totoroxCard(cornerRadius: 14, padding: 12)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .stroke(isSelected ? TotoroxTheme.mintAccent : Color.clear, lineWidth: 1.5)
                                )
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 10)
                    .padding(.bottom, 20)
                }
                .scrollDismissesKeyboard(.interactively)
                .background(TotoroxTheme.pageBackground)

                // Nút Xác nhận màu xanh ghim dưới cùng (chỉ hiển thị tên ngắn gọn của thư mục)
                VStack(spacing: 8) {
                    Divider()
                    let candidatePath = validatedTargetSubfolder(customFolderInput.isEmpty ? pendingTargetFolder : customFolderInput)
                    let shortFolderTitle: String = {
                        guard let clean = candidatePath else { return language.text("overwrite.folder.confirm_btn") }
                        let last = (clean as NSString).lastPathComponent
                        return language.text("overwrite.folder.confirm_with_name", last.isEmpty ? clean : last)
                    }()
                    Button {
                        dismissPickerKeyboard()
                        guard let clean = candidatePath else {
                            folderBrowseError = language.text("overwrite.folder.invalid_subpath")
                            return
                        }
                        selectedTargetFolder = clean
                        showCustomFolderSheet = false
                        log("overwrite: target folder -> \(clean)")
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 16, weight: .bold))
                            Text(shortFolderTitle)
                                .font(.system(size: 15, weight: .bold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.76)
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(candidatePath != nil ? TotoroxTheme.mintAccent : TotoroxTheme.mintAccent.opacity(0.45))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(TotoroxPressScaleStyle())
                    .disabled(candidatePath == nil)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                }
                .background(TotoroxTheme.cardBackground)
            }
            .background(TotoroxTheme.pageBackground)
            .navigationTitle(language.text("overwrite.custom_folder_sheet_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.text("common.cancel")) {
                        dismissPickerKeyboard()
                        showCustomFolderSheet = false
                    }
                    .foregroundColor(TotoroxTheme.mintAccent)
                }
            }
            .onAppear {
                browseContainerSubpath(currentBrowsingSubpath)
            }
        }
    }

    private func openCustomFolderPicker() {
        pendingTargetFolder = selectedTargetFolder
        customFolderInput = selectedTargetFolder
        currentBrowsingSubpath = ""
        folderSearchQuery = ""
        folderBrowseError = nil
        showCustomPathInput = false
        showCustomFolderSheet = true
    }

    private func navigateUpContainerFolder() {
        let components = currentBrowsingSubpath.split(separator: "/").dropLast().map(String.init)
        let parent = components.joined(separator: "/")
        if !parent.isEmpty {
            pendingTargetFolder = parent
            customFolderInput = parent
        }
        browseContainerSubpath(parent)
    }

    private func browseContainerSubpath(_ subpath: String) {
        currentBrowsingSubpath = subpath
        folderSearchQuery = ""
        folderBrowseError = nil

        let defaultSuggestions: [DestinationFolderOption] = [
            "Documents", "Library", "Library/Caches", "Library/Preferences", "tmp"
        ].map {
            DestinationFolderOption(
                title: ($0 as NSString).lastPathComponent,
                relativePath: $0,
                childCount: nil,
                isVirtualSuggestion: true
            )
        }

        guard let app = selectedApp else {
            browsingFolders = defaultSuggestions
            isLoadingFolders = false
            return
        }

        isLoadingFolders = true
        Task.detached(priority: .userInitiated) {
            var actError: NSString? = nil
            let knownClass = MCMContainerClassForPath(app.dataPath)
            let actClass = knownClass != 0 ? knownClass : 2
            let activatedPath = (UUID(uuidString: app.udid) != nil ? MCMActivateContainerPath(actClass, app.udid, false, &actError) : nil)
                ?? MCMActivateContainerPath(2, app.bundleID, false, &actError)
            let baseRoot = (activatedPath != nil && !activatedPath!.isEmpty) ? activatedPath! : app.dataPath
            let securedRoot = ContainerStore.ensureContainerAccess(for: baseRoot)

            let targetDir = subpath.isEmpty
                ? securedRoot
                : (securedRoot as NSString).appendingPathComponent(subpath)
            _ = ContainerStore.ensureContainerAccess(for: targetDir)

            let entries = ContainerStore.sortedEntries(ContainerStore.listFiles(at: targetDir))
            let dirEntries = entries.filter { $0.isDirectory && $0.name != "." && $0.name != ".." }

            var mapped: [DestinationFolderOption] = dirEntries.map { entry in
                let rel = subpath.isEmpty ? entry.name : "\(subpath)/\(entry.name)"
                return DestinationFolderOption(
                    title: entry.name,
                    relativePath: rel,
                    childCount: entry.childCount,
                    isVirtualSuggestion: false
                )
            }

            if subpath.isEmpty {
                let existing = Set(mapped.map { $0.relativePath.lowercased() })
                for suggestion in defaultSuggestions where !existing.contains(suggestion.relativePath.lowercased()) {
                    mapped.append(suggestion)
                }
            }

            await MainActor.run {
                self.browsingFolders = mapped
                self.isLoadingFolders = false
                if let err = actError as String?, mapped.isEmpty && !err.isEmpty {
                    self.folderBrowseError = AppLanguage.current.text("overwrite.folder.container_open_error", err)
                }
            }
        }
    }
    
    // MARK: - Helpers & Actions
    
    private var filteredInstalledApps: [AppContainerInfo] {
        // Chỉ hiện app khi bản quét full đã chốt — tránh danh sách nhảy từng phần.
        guard AppContainerScanner.shared.hasCompletedFullScan else { return [] }
        if appSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return scanner.apps
        }
        let query = appSearchQuery.lowercased()
        return scanner.apps.filter {
            $0.appName.lowercased().contains(query) ||
            $0.bundleID.lowercased().contains(query) ||
            $0.udid.lowercased().contains(query)
        }
    }
    
    private func selectApp(_ app: AppContainerInfo) {
        selectedApp = app
        targetBundleIDInput = app.bundleID
        log("overwrite: selected app \(app.appName) (\(app.bundleID))")
    }

    private func consumePendingNavigationIfNeeded() {
        let candidates = navCoordinator.pendingOverwriteBundleCandidates
        if !candidates.isEmpty {
            navCoordinator.pendingOverwriteBundleCandidates = []
            selectedTargetFolder = "Documents"
            if let existing = scanner.apps.first(where: { candidates.contains($0.bundleID) }) {
                selectApp(existing)
            } else if let primary = candidates.first {
                targetBundleIDInput = primary
                Task {
                    for candidate in candidates {
                        if let resolved = await scanner.resolveContainer(bundleID: candidate) {
                            await MainActor.run {
                                self.selectApp(resolved)
                            }
                            return
                        }
                    }
                }
            }
        }

        guard let pendingURL = navCoordinator.pendingOverwritePatchURL else { return }
        let targetBundle = navCoordinator.pendingOverwriteBundleID
        let isTransient = navCoordinator.pendingOverwritePatchIsTransient
        let isProtected = navCoordinator.pendingOverwritePatchIsProtected
        navCoordinator.pendingOverwritePatchURL = nil
        navCoordinator.pendingOverwritePatchIsTransient = false
        navCoordinator.pendingOverwritePatchIsProtected = false
        navCoordinator.pendingOverwriteBundleID = nil

        selectedTargetFolder = "Documents"
        handleSelectedPatch(url: pendingURL, transient: isTransient, isAntiLeakProtected: isProtected)

        if let bid = targetBundle, !bid.isEmpty {
            targetBundleIDInput = bid
            if let existing = scanner.apps.first(where: { $0.bundleID == bid }) {
                selectApp(existing)
            } else {
                Task {
                    if let resolved = await scanner.resolveContainer(bundleID: bid) {
                        await MainActor.run {
                            self.selectApp(resolved)
                        }
                    }
                }
            }
        }
    }

    private func handleSelectedPatch(url: URL, transient: Bool = false, isAntiLeakProtected: Bool = false) {
        if let previousTransient = transientPatchURL, previousTransient != url {
            try? FileManager.default.removeItem(at: previousTransient)
        }
        transientPatchURL = transient ? url : nil
        selectedPatchURL = url
        isPatchAntiLeakProtected = isAntiLeakProtected || ModStoreCache.shared.isProtectedURL(url)
        patchPassword = ""
        isPatchPasswordProtected = false
        isShowPassword = false
        totoPreview = nil
        totoInspectError = nil
        totoPendingRiskReasons = []
        showTotoConfirmDialog = false
        let hasSecurityAccess = url.startAccessingSecurityScopedResource()
        let activeLanguage = language
        Task.detached(priority: .userInitiated) {
            defer {
                if hasSecurityAccess { url.stopAccessingSecurityScopedResource() }
            }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            let sizeText = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
            var autoBundleID: String? = nil
            var isProtected = false
            var inspectedToto: TotoPackageSummary? = nil
            var inspectedTotoError: String? = nil
            let ext = url.pathExtension.lowercased()
            if ext == "toto" {
                do {
                    let pkgSummary = try TotoPreviewModel.inspect(url: url)
                    inspectedToto = pkgSummary
                    isProtected = pkgSummary.requiresPassword
                    autoBundleID = pkgSummary.autoTargetBundleID
                } catch {
                    inspectedTotoError = TotoLocalizedErrors.localizedMessage(for: error, language: activeLanguage)
                }
            } else if ext == "3105",
               !PatchPackageLimits.exceedsExpandedLimit(Int64(size)) {
                let converter = PatchZipConverter.shared
                if let summary = try? await converter.inspect(patchURL: url) {
                    isProtected = summary.isPasswordProtected
                }
                if let project = converter.inspectProjectMetadataLocally(patchURL: url),
                   let bid = project.allBundleIdentifiers.first?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !bid.isEmpty {
                    autoBundleID = bid
                }
            } else if ext == "zip",
                      !PatchPackageLimits.exceedsExpandedLimit(Int64(size)) {
                isProtected = PatchZipConverter.shared.isZipPasswordProtected(url: url)
            }
            await MainActor.run {
                guard self.selectedPatchURL == url else { return }
                self.patchFileSizeText = sizeText
                self.isPatchPasswordProtected = isProtected
                self.totoPreview = inspectedToto
                self.totoInspectError = inspectedTotoError
                log("overwrite: selected patch \(url.lastPathComponent) (\(sizeText)) isProtected=\(isProtected)")
            }
            if let bid = autoBundleID {
                let isStillSelected = await MainActor.run { self.selectedPatchURL == url && self.selectedApp == nil }
                if isStillSelected, let resolved = await self.scanner.resolveContainer(bundleID: bid) {
                    await MainActor.run {
                        guard self.selectedPatchURL == url && self.selectedApp == nil else { return }
                        self.selectApp(resolved)
                    }
                }
            }
        }
    }

    private func tryAutoDetectBundleID(password: String) {
        passwordDetectTask?.cancel()
        passwordDetectTask = nil

        guard let url = selectedPatchURL,
              url.pathExtension.lowercased() == "3105",
              !password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

        passwordDetectTask = Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }

            let hasSecurityAccess = url.startAccessingSecurityScopedResource()
            defer {
                if hasSecurityAccess { url.stopAccessingSecurityScopedResource() }
            }
            guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
                  !PatchPackageLimits.exceedsExpandedLimit(Int64(size)) else { return }
            guard !Task.isCancelled else { return }
            guard let project = PatchZipConverter.shared.inspectProjectMetadataLocally(patchURL: url, password: password),
                  let bid = project.allBundleIdentifiers.first?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !bid.isEmpty else {
                return
            }
            guard !Task.isCancelled else { return }
            let isStillValid = await MainActor.run {
                self.selectedPatchURL == url && self.selectedApp == nil
            }
            if isStillValid, let resolved = await self.scanner.resolveContainer(bundleID: bid) {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard self.selectedPatchURL == url && self.selectedApp == nil else { return }
                    self.selectApp(resolved)
                    log("overwrite: auto-detected app \(bid) after unlocking with password")
                }
            }
        }
    }

    private func resolveManualBundleID() {
        let clean = targetBundleIDInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }

        Task {
            if let resolved = await scanner.resolveContainer(bundleID: clean) {
                await MainActor.run {
                    self.selectApp(resolved)
                }
            } else {
                await MainActor.run {
                    self.alertMessage = AppLanguage.current.text("overwrite.not_found_bundle", clean)
                }
            }
        }
    }
    
    /// Only relative paths inside the target app container are valid. Rejecting absolute
    /// paths and `..` components prevents a custom destination from escaping the container.
    /// Pure helper — never mutates `@State` so it is safe to call during SwiftUI body evaluation.
    private func validatedTargetSubfolder(_ rawValue: String) -> String? {
        // Accept a trailing slash from manual input ("Documents/") but keep leading
        // slashes rejected as absolute paths.
        var candidate = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        while candidate.hasSuffix("/") {
            candidate.removeLast()
        }
        return try? PatchPathValidator.canonicalRelativePath(candidate)
    }

    private func executeTotoInstall(policyConfirmed: Bool) {
        guard let patchURL = selectedPatchURL, !isExecuting, let targetApp = selectedApp else {
            return
        }

        let hasSecurityAccess = patchURL.startAccessingSecurityScopedResource()
        let activeLanguage = language
        let progressModel = executionProgress
        let patchDisplayName = patchURL.lastPathComponent
        let deleteTransientPatch = transientPatchURL == patchURL
        let cacheInvalidationPath = targetApp.dataPath
        let backupManagerRef = backupManager
        let backupsRoot = backupManager.backupsRoot
        let targetAppName = targetApp.appName
        let capturedSummary = totoPreview
        let capturedPassword = patchPassword.trimmingCharacters(in: .whitespacesAndNewlines)

        isExecuting = true
        progressModel.begin(
            stage: activeLanguage.text("toto.progress.installing"),
            detail: patchDisplayName,
            allowCancel: false
        )

        let worker = Task.detached(priority: .userInitiated) {
            defer {
                if hasSecurityAccess { patchURL.stopAccessingSecurityScopedResource() }
            }

            var actError: NSString? = nil
            let knownClass = MCMContainerClassForPath(targetApp.dataPath)
            let actClass = knownClass != 0 ? knownClass : 2
            let activatedPath = (UUID(uuidString: targetApp.udid) != nil ? MCMActivateContainerPath(actClass, targetApp.udid, false, &actError) : nil)
                ?? MCMActivateContainerPath(2, targetApp.bundleID, false, &actError)
            let rootPath = (activatedPath != nil && !activatedPath!.isEmpty) ? activatedPath! : targetApp.dataPath

            do {
                let resolvedKey: Data?
                if let summary = capturedSummary, summary.headerEncrypted {
                    resolvedKey = try await PatchZipConverter.shared.openTotoHybridKey(
                        packageUUID: summary.packageUUID,
                        security: summary.security,
                        intent: "install",
                        password: capturedPassword.isEmpty ? nil : capturedPassword
                    )
                } else {
                    resolvedKey = nil
                }
                let outcome = try await TotoInstallCoordinator.installPackage(
                    url: patchURL,
                    targetRootPath: rootPath,
                    targetBundleID: targetApp.bundleID,
                    targetAppName: targetAppName,
                    patchDisplayName: patchDisplayName,
                    backupsRoot: backupsRoot,
                    contentKey: resolvedKey,
                    policyConfirmed: policyConfirmed,
                    language: activeLanguage
                )
                if deleteTransientPatch {
                    try? FileManager.default.removeItem(at: patchURL)
                }
                if let session = outcome.backupSession {
                    await backupManagerRef.saveSessionAsync(session)
                    log("overwrite-backup: saved .toto session \(session.id.uuidString) files=\(session.totalFilesCount) overwritten=\(session.overwrittenCount) added=\(session.addedCount) backupBytes=\(session.totalBackupBytes)")
                }
                await MainActor.run {
                    if deleteTransientPatch && self.transientPatchURL == patchURL {
                        self.transientPatchURL = nil
                    }
                    progressModel.finish()
                    self.isExecuting = false
                    ContainerMetadataCache.shared.invalidate(path: cacheInvalidationPath)
                    let result = FileIOResult(succeeded: outcome.installedURLs, failed: [], skipped: [])
                    self.outcomeResult = FileIOResultWrapper(result: result)
                    TotoroxHaptics.success()
                }
            } catch {
                let codeDesc = (error as? TotoError)?.code ?? "error"
                log("toto: install failed code=\(codeDesc)")
                let message = TotoLocalizedErrors.localizedMessage(for: error, language: activeLanguage)
                await MainActor.run {
                    progressModel.finish()
                    self.isExecuting = false
                    self.alertMessage = message
                    TotoroxHaptics.error()
                }
            }
        }
        progressModel.attach(worker)
    }

    // MARK: - Thực thi Ghi đè Tệp
    private func executePatch() {
        guard let patchURL = selectedPatchURL else { return }
        guard !isExecuting else { return }
        guard let targetApp = selectedApp else { return }

        if patchURL.pathExtension.lowercased() == "toto" {
            if let inspectErr = totoInspectError {
                alertMessage = inspectErr
                return
            }
            guard let summary = totoPreview else { return }
            let assessment = TotoPreviewModel.evaluatePolicy(
                summary: summary,
                targetBundleID: targetApp.bundleID,
                language: language
            )
            let policyReasons: [String]
            let policyNeedsConfirm: Bool
            switch assessment {
            case .ready:
                policyReasons = []
                policyNeedsConfirm = false
            case .requiresConfirmation(let reasons):
                policyReasons = reasons
                policyNeedsConfirm = true
            case .denied(let msg), .unsupportedVersionFeature(let msg):
                alertMessage = msg
                return
            }

            let activeLang = language
            let needsVersionProbe = summary.appKind?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "aov"
                && !(summary.minAppVersion?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            if !needsVersionProbe {
                if !policyReasons.isEmpty {
                    totoConfirmHasElevatedPolicy = true
                    totoPendingRiskReasons = policyReasons
                    showTotoConfirmDialog = true
                } else {
                    executeTotoInstall(policyConfirmed: policyNeedsConfirm)
                }
                return
            }

            Task.detached(priority: .userInitiated) {
                var actError: NSString? = nil
                let knownClass = MCMContainerClassForPath(targetApp.dataPath)
                let actClass = knownClass != 0 ? knownClass : 2
                let activatedPath = (UUID(uuidString: targetApp.udid) != nil ? MCMActivateContainerPath(actClass, targetApp.udid, false, &actError) : nil)
                    ?? MCMActivateContainerPath(2, targetApp.bundleID, false, &actError)
                let rootPath = (activatedPath != nil && !activatedPath!.isEmpty) ? activatedPath! : targetApp.dataPath
                let docsPath = ContainerStore.ensureContainerAccess(
                    for: (rootPath as NSString).appendingPathComponent("Documents"),
                    requireWrite: false
                )
                let targetPaths = Self.collectTargetStructurePaths(at: URL(fileURLWithPath: docsPath, isDirectory: true))
                let installedVer = FileIOEngine.computeLocalOverwritePlan(
                    sourcePaths: [],
                    targetPaths: targetPaths,
                    targetBundleId: targetApp.bundleID,
                    targetSubfolder: "Documents",
                    sourceSizes: nil
                ).resolvedTargetVersion
                let versionWarning = TotoPreviewModel.versionMismatchWarning(
                    summary: summary,
                    installedAovVersion: installedVer,
                    language: activeLang
                )
                var allReasons = policyReasons
                if let versionWarning {
                    allReasons.append(versionWarning)
                }
                await MainActor.run {
                    guard self.selectedPatchURL == patchURL,
                          self.selectedApp?.bundleID == targetApp.bundleID,
                          !self.isExecuting else {
                        return
                    }
                    if !allReasons.isEmpty {
                        self.totoConfirmHasElevatedPolicy = !policyReasons.isEmpty
                        self.totoPendingRiskReasons = allReasons
                        self.showTotoConfirmDialog = true
                    } else {
                        self.executeTotoInstall(policyConfirmed: policyNeedsConfirm)
                    }
                }
            }
            return
        }

        guard let targetSubfolder = validatedTargetSubfolder(selectedTargetFolder) else {
            alertMessage = language.text("overwrite.error.invalid_target_subfolder")
            return
        }

        let is3105 = patchURL.pathExtension.lowercased() == "3105"

        if isPatchPasswordProtected && patchPassword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            showPasswordPromptDialog = true
            return
        }

        let promptCoordinator = ConflictPromptCoordinator()
        let hasSecurityAccess = patchURL.startAccessingSecurityScopedResource()
        let currentPassword = patchPassword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : patchPassword
        let activeLanguage = language
        let progressModel = executionProgress
        let patchDisplayName = patchURL.lastPathComponent
        let deleteTransientPatch = transientPatchURL == patchURL
        let backupManagerRef = backupManager
        let smartDiffEnabled = enableSmartDiff
        let bgGuard = FileIOBackgroundTaskGuard(name: "TotoroxOverwritePatch") {
            Task { @MainActor in
                progressModel.cancel()
            }
        }
        bgGuard.begin()

        isExecuting = true
        progressModel.begin(
            stage: activeLanguage.text("overwrite.progress.extracting"),
            detail: patchDisplayName
        )
        log("overwrite: starting patch into \(targetApp.bundleID) target=\(targetSubfolder) file=\(patchDisplayName) smartDiff=\(smartDiffEnabled)")

        let worker = Task.detached(priority: .userInitiated) {
            defer {
                if hasSecurityAccess { patchURL.stopAccessingSecurityScopedResource() }
                if deleteTransientPatch {
                    try? FileManager.default.removeItem(at: patchURL)
                    Task { @MainActor in
                        if self.transientPatchURL == patchURL {
                            self.transientPatchURL = nil
                        }
                    }
                }
                Task { @MainActor in bgGuard.end() }
            }

            // 0. Activate container permissions via MCM & worse_query (retained lease)
            var actError: NSString? = nil
            let knownClass = MCMContainerClassForPath(targetApp.dataPath)
            let actClass = knownClass != 0 ? knownClass : 2
            let activatedPath = (UUID(uuidString: targetApp.udid) != nil ? MCMActivateContainerPath(actClass, targetApp.udid, false, &actError) : nil)
                ?? MCMActivateContainerPath(2, targetApp.bundleID, false, &actError)
            let rootPath = (activatedPath != nil && !activatedPath!.isEmpty) ? activatedPath! : targetApp.dataPath
            _ = ContainerStore.ensureContainerAccess(for: rootPath, requireWrite: true)

            let containerBase = URL(fileURLWithPath: rootPath).resolvingSymlinksInPath().standardizedFileURL
            let candidateDest = containerBase
                .appendingPathComponent(targetSubfolder, isDirectory: true)
                .standardizedFileURL
            let containerPrefix = containerBase.path.hasSuffix("/") ? containerBase.path : containerBase.path + "/"
            guard candidateDest.path == containerBase.path || candidateDest.path.hasPrefix(containerPrefix) else {
                await MainActor.run {
                    progressModel.finish()
                    self.alertMessage = activeLanguage.text("overwrite.error.outside_container")
                    self.isExecuting = false
                }
                return
            }
            _ = ContainerStore.ensureContainerAccess(for: candidateDest.path, requireWrite: true)
            let destinationDir = candidateDest
            let cacheInvalidationPath = targetApp.dataPath

            // Đảm bảo thư mục đích tồn tại
            do {
                try FileIOEngine.createDirectoryIfNeeded(at: destinationDir)
            } catch {
                await MainActor.run {
                    progressModel.finish()
                    self.alertMessage = activeLanguage.text("overwrite.error.create_dest_failed", error.localizedDescription)
                    self.isExecuting = false
                }
                return
            }

            // 1. Thư mục tạm staging
            let stagingDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("TotoroxPatch_\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)

            defer {
                try? FileManager.default.removeItem(at: stagingDir)
            }

            var rawExtractedRoot: URL = stagingDir
            var extractedFileCount = 0
            var isEphemeralStaging = true

            if is3105 {
                do {
                    if Task.isCancelled { throw CancellationError() }
                    let converter = PatchZipConverter()
                    let payloadDir = stagingDir.appendingPathComponent("extracted", isDirectory: true)
                    try FileManager.default.createDirectory(at: payloadDir, withIntermediateDirectories: true)
                    extractedFileCount = try await converter.extractPatch3105ToDirectory(
                        inputURL: patchURL,
                        destinationDirectory: payloadDir,
                        password: currentPassword,
                        progressHandler: { stage, frac in
                            Task { @MainActor in
                                progressModel.update(
                                    stage: activeLanguage.text("overwrite.progress.extracting"),
                                    detail: stage,
                                    completed: frac >= 0 ? Int(frac * 100) : 0,
                                    total: frac >= 0 ? 100 : 0
                                )
                            }
                        }
                    )
                    rawExtractedRoot = payloadDir
                } catch is CancellationError {
                    await MainActor.run {
                        progressModel.finish()
                        self.isExecuting = false
                    }
                    return
                } catch {
                    await MainActor.run {
                        progressModel.finish()
                        if let converterError = error as? PatchZipConverterError {
                            switch converterError {
                            case .cryptoFailed:
                                self.alertMessage = activeLanguage.text("overwrite.error.decrypt_wrong_password")
                            default:
                                self.alertMessage = activeLanguage.text("overwrite.error.decrypt_failed", error.localizedDescription)
                            }
                        } else {
                            let errText = error.localizedDescription
                            if errText.contains("Mật khẩu") || errText.contains("Password") || errText.contains("password") || errText.contains("密码") {
                                self.alertMessage = activeLanguage.text("overwrite.error.decrypt_wrong_password")
                            } else {
                                self.alertMessage = activeLanguage.text("overwrite.error.decrypt_failed", errText)
                            }
                        }
                        self.isExecuting = false
                    }
                    return
                }
            } else {
                var patchIsDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: patchURL.path, isDirectory: &patchIsDir), patchIsDir.boolValue {
                    rawExtractedRoot = patchURL
                    isEphemeralStaging = false
                } else if patchURL.pathExtension.lowercased() == "zip" {
                    do {
                        let extractedDir = stagingDir.appendingPathComponent("extracted", isDirectory: true)
                        try FileManager.default.createDirectory(at: extractedDir, withIntermediateDirectories: true)
                        let parseZipStreaming = { () throws -> Int in
                            do {
                                return try PatchZipConverter.shared.extractZipArchiveToDirectory(
                                    at: patchURL,
                                    into: extractedDir,
                                    password: currentPassword,
                                    stripMetadataEntries: false,
                                    shouldCancel: { Task.isCancelled },
                                    progressHandler: { [throttle = FileProgressThrottle()] extracted, total, lastName in
                                        guard throttle.shouldPublish(completed: extracted, total: total) else { return }
                                        Task { @MainActor in
                                            progressModel.update(
                                                stage: activeLanguage.text("overwrite.progress.extracting"),
                                                detail: activeLanguage.text("folders.task.processed_progress", extracted, total, lastName),
                                                completed: extracted,
                                                total: total
                                            )
                                        }
                                    }
                                )
                            } catch PatchZipConverterError.sizeLimitExceeded {
                                throw ZIPArchiveExtractorError.expandedTooLarge
                            }
                        }
                        if isPatchPasswordProtected || currentPassword != nil {
                            extractedFileCount = try parseZipStreaming()
                        } else {
                            do {
                                extractedFileCount = try ZIPArchiveExtractor.extractFlatContents(
                                    archiveURL: patchURL,
                                    into: extractedDir,
                                    shouldCancel: { Task.isCancelled },
                                    progressHandler: { [throttle = FileProgressThrottle()] extracted, total, entryName in
                                        guard throttle.shouldPublish(completed: extracted, total: total) else { return }
                                        Task { @MainActor in
                                            progressModel.update(
                                                stage: activeLanguage.text("overwrite.progress.extracting"),
                                                detail: activeLanguage.text("folders.task.processed_progress", extracted, total, entryName),
                                                completed: extracted,
                                                total: total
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
                                extractedFileCount = try parseZipStreaming()
                            }
                        }
                        rawExtractedRoot = extractedDir
                    } catch is CancellationError {
                        await MainActor.run {
                            progressModel.finish()
                            self.isExecuting = false
                        }
                        return
                    } catch {
                        let message: String
                        if let extractorError = error as? ZIPArchiveExtractorError,
                           extractorError == .expandedTooLarge {
                            message = activeLanguage.text("overwrite.error.size_limit")
                        } else if let extractorError = error as? ZIPArchiveExtractorError,
                                  extractorError == .symbolicLinkUnsupported {
                            message = activeLanguage.text("error.filemanager.symlink_unsupported")
                        } else if let converterError = error as? PatchZipConverterError {
                            switch converterError {
                            case .sizeLimitExceeded:
                                message = activeLanguage.text("overwrite.error.size_limit")
                            case .cryptoFailed:
                                message = activeLanguage.text("overwrite.error_wrong_password")
                            default:
                                message = activeLanguage.text("overwrite.error.unzip_failed", error.localizedDescription)
                            }
                        } else {
                            message = activeLanguage.text("overwrite.error.unzip_failed", error.localizedDescription)
                        }
                        await MainActor.run {
                            progressModel.finish()
                            self.alertMessage = message
                            self.isExecuting = false
                        }
                        return
                    }
                } else {
                    do {
                        let extractedDir = stagingDir.appendingPathComponent("extracted", isDirectory: true)
                        try FileManager.default.createDirectory(at: extractedDir, withIntermediateDirectories: true)
                        let stagedFile = extractedDir.appendingPathComponent(patchURL.lastPathComponent)
                        try FileIOEngine.shared.copySingleFile(
                            from: patchURL,
                            to: stagedFile,
                            syncAfterWrite: false,
                            cancelCheck: { Task.isCancelled },
                            byteProgressHandler: { copied, total, name in
                                Task { @MainActor in
                                    progressModel.updateBytes(copied: copied, total: total, fileName: name)
                                }
                            }
                        )
                        rawExtractedRoot = extractedDir
                        extractedFileCount = 1
                    } catch {
                        let lang = AppLanguage.current
                        await MainActor.run {
                            progressModel.finish()
                            self.alertMessage = lang.text("overwrite.error.unzip_failed", error.localizedDescription)
                            self.isExecuting = false
                        }
                        return
                    }
                }
            }

            if Task.isCancelled {
                await MainActor.run {
                    progressModel.finish()
                    self.isExecuting = false
                }
                return
            }

            let engine = FileIOEngine.shared

            // 2. Quét nguồn và cấu trúc đích để lập kế hoạch ngay trên máy.
            await MainActor.run {
                progressModel.update(
                    stage: activeLanguage.text("overwrite.progress.planning"),
                    detail: targetApp.bundleID,
                    completed: 0,
                    total: 0
                )
            }

            let (sourcePaths, sourceSizes, smallScenePayloads) = Self.collectRelativeSourcePaths(at: rawExtractedRoot)
            let targetPaths = Self.collectTargetStructurePaths(at: destinationDir)
            log("overwrite: extracted=\(extractedFileCount) sourcePaths=\(sourcePaths.count) targetDirs=\(targetPaths.count)")

            if Task.isCancelled {
                await MainActor.run {
                    progressModel.finish()
                    self.isExecuting = false
                }
                return
            }

            // Kiểm tra key/UDID còn hạn trên server (không gửi danh sách path lên server)
            let authCheckRequest = OverwritePlanRequest(
                sourcePaths: [],
                targetPaths: [],
                targetBundleId: targetApp.bundleID,
                targetSubfolder: targetSubfolder,
                sourceSizes: nil
            )

            switch await APIService.shared.overwritePlan(
                authCheckRequest,
                token: LicenseManager.shared.authToken,
                hwid: LicenseManager.shared.deviceIdentifier
            ) {
            case .success:
                break
            case .failure(let error):
                await MainActor.run {
                    progressModel.finish()
                    self.alertMessage = error.localizedDescription
                    self.isExecuting = false
                }
                return
            }

            if Task.isCancelled {
                await MainActor.run {
                    progressModel.finish()
                    self.isExecuting = false
                }
                return
            }

            // Ánh xạ đường dẫn 100% trên máy iPhone
            let planResponse = FileIOEngine.computeLocalOverwritePlan(
                sourcePaths: sourcePaths,
                targetPaths: targetPaths,
                targetBundleId: targetApp.bundleID,
                targetSubfolder: targetSubfolder,
                sourceSizes: sourceSizes,
                sourceSmallScenePayloads: smallScenePayloads
            )

            if let note = planResponse.note, !note.isEmpty {
                log("overwrite: local plan note=\(note) mapped=\(planResponse.mappings.count) skipped=\(planResponse.skipped?.count ?? 0)")
            }

            // 3. Preflight dung lượng & khởi tạo Transaction Journal bền vững trước khi chạm vào tệp đích đầu tiên
            let mappings = planResponse.mappings.map { (source: $0.source, destination: $0.destination) }
            if isEphemeralStaging {
                AovModMergerEngine.sanitizeExtractedAovFilesIfNeeded(
                    mappings: mappings,
                    rootURL: rawExtractedRoot,
                    targetBundleID: targetApp.bundleID
                )
            }
            let preflight = await engine.preflightMappedFiles(
                mappings,
                from: rawExtractedRoot,
                to: destinationDir,
                detectUnchanged: smartDiffEnabled
            )
            log("overwrite: preflight total=\(preflight.totalFiles) new=\(preflight.newFiles) overwrite=\(preflight.overwriteFiles) unchanged=\(preflight.unchangedFiles) backupEst=\(preflight.estimatedBackupBytes)B")

            let recorder = await MainActor.run {
                backupManagerRef.createRecorder(
                    patchName: patchDisplayName,
                    bundleID: targetApp.bundleID,
                    appName: targetApp.appName,
                    targetSubfolder: targetSubfolder,
                    destinationRoot: destinationDir
                )
            }

            do {
                try recorder.preflightBackupSpace(estimatedBackupBytes: preflight.estimatedBackupBytes)
                try recorder.beginTransaction()
            } catch {
                await MainActor.run {
                    backupManagerRef.finishRecorder(id: recorder.sessionID)
                    progressModel.finish()
                    self.isExecuting = false
                    if case OverwriteBackupError.insufficientSpace = error {
                        self.alertMessage = activeLanguage.text("overwrite.backup.preflight_space_error")
                    } else {
                        self.alertMessage = error.localizedDescription
                    }
                    TotoroxHaptics.error()
                }
                return
            }

            // 4. Thực hiện ghi đè (O(1) rename từ staging / APFS clone + Smart Diff + bounded concurrency + throwing backup)
            let totalMappings = max(mappings.count, 1)
            await MainActor.run {
                progressModel.update(
                    stage: activeLanguage.text("overwrite.progress.writing"),
                    detail: activeLanguage.text("folders.task.copying_extracted", totalMappings),
                    completed: 0,
                    total: totalMappings
                )
            }

            let result = await engine.applyMappedFiles(
                mappings,
                from: rawExtractedRoot,
                to: destinationDir,
                moveStagedSources: isEphemeralStaging,
                skipUnchanged: smartDiffEnabled,
                maxConcurrency: 4,
                abortOnBackupFailure: true,
                progressHandler: { [throttle = FileProgressThrottle()] completed, currentName in
                    if throttle.shouldPublish(completed: completed, total: totalMappings) {
                        Task { @MainActor in
                            progressModel.update(
                                stage: activeLanguage.text("overwrite.progress.writing"),
                                detail: activeLanguage.text("folders.task.copied_progress", completed, totalMappings, currentName),
                                completed: min(completed, totalMappings),
                                total: totalMappings
                            )
                        }
                    }
                },
                byteProgressHandler: { copied, total, name in
                    Task { @MainActor in
                        progressModel.updateBytes(copied: copied, total: total, fileName: name)
                    }
                },
                beforeWriteItem: { destURL, existedBefore, existingIsDir in
                    try recorder.recordBeforeWriteThrowing(
                        destinationURL: destURL,
                        existedBefore: existedBefore,
                        existingIsDirectory: existingIsDir
                    )
                }
            ) { s, d, k in
                await promptCoordinator.resolveConflict(
                    source: s,
                    destination: d,
                    kind: k,
                    presentModal: { info in
                        self.activeConflict = info
                    },
                    dismissModal: {
                        self.activeConflict = nil
                    }
                )
            }

            // Nếu batch bị hủy vì lỗi sao lưu/ghi bắt buộc: giữ nguyên transaction_journal trạng thái "applying"
            // và kích hoạt tự động rollback ngay để container game không bao giờ ở trạng thái dở dang.
            if result.isCancelled && !result.failed.isEmpty {
                await MainActor.run {
                    backupManagerRef.finishRecorder(id: recorder.sessionID)
                }
                let recoveryReports = await backupManagerRef.recoverInterruptedTransactions()
                log("overwrite-backup: auto-rollback after aborted failure reports=\(recoveryReports.count)")
            } else {
                let recordedSession = recorder.finalize(
                    succeededURLs: result.succeeded,
                    failedURLs: result.failed.map(\.url),
                    wasCancelled: result.isCancelled
                )

                if let session = recordedSession {
                    await backupManagerRef.saveSessionAsync(session)
                    log("overwrite-backup: saved session \(session.id.uuidString) files=\(session.totalFilesCount) overwritten=\(session.overwrittenCount) added=\(session.addedCount) backupBytes=\(session.totalBackupBytes)")
                } else {
                    await MainActor.run {
                        backupManagerRef.finishRecorder(id: recorder.sessionID)
                    }
                }
            }

            await MainActor.run {
                progressModel.finish()
                self.isExecuting = false
                ContainerMetadataCache.shared.invalidate(path: cacheInvalidationPath)
                self.outcomeResult = FileIOResultWrapper(result: result)
                if !result.isCancelled {
                    if result.failed.isEmpty {
                        TotoroxHaptics.success()
                    } else {
                        TotoroxHaptics.error()
                    }
                }
                log("overwrite: completed succeeded=\(result.succeeded.count) skipped=\(result.skipped.count) unchanged=\(result.skippedUnchanged.count) failed=\(result.failed.count) cancelled=\(result.isCancelled)")
            }
        }
        progressModel.attach(worker)
    }

    private static func collectRelativeSourcePaths(at rootURL: URL) -> (
        paths: [String], sizes: [String: Int], smallScenePayloads: [String: Data]
    ) {
        let fm = FileManager.default
        let base = rootURL.standardizedFileURL
        let baseComponents = base.pathComponents
        guard let enumerator = fm.enumerator(
            at: base,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
            options: []
        ) else {
            return ([], [:], [:])
        }

        var paths: [String] = []
        var sizes: [String: Int] = [:]
        var smallScenePayloads: [String: Data] = [:]
        for case let itemURL as URL in enumerator {
            let values = try? itemURL.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            if values?.isDirectory == true { continue }
            let itemComponents = itemURL.standardizedFileURL.pathComponents
            guard itemComponents.count > baseComponents.count else { continue }
            let rel = itemComponents.dropFirst(baseComponents.count).joined(separator: "/")
            paths.append(rel)
            if let fileSize = values?.fileSize {
                sizes[rel] = fileSize
                let lower = "/" + rel.lowercased()
                if fileSize == 8, lower.contains("/assetbundle/scene/"), lower.hasSuffix(".assetbundle"),
                   let handle = try? FileHandle(forReadingFrom: itemURL) {
                    defer { try? handle.close() }
                    // Giới hạn đọc kể cả khi file đổi kích thước sau lần stat.
                    if let bytes = try? handle.read(upToCount: 9), bytes.count == 8 {
                        smallScenePayloads[rel] = bytes
                    }
                }
            }
        }
        return (paths, sizes, smallScenePayloads)
    }

    private static func collectTargetStructurePaths(
        at destinationRoot: URL,
        maxDepth: Int = 4,
        limit: Int = 500
    ) -> [String] {
        let fm = FileManager.default
        let base = destinationRoot.standardizedFileURL
        let baseComponents = base.pathComponents
        guard let enumerator = fm.enumerator(
            at: base,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var paths: [String] = []
        for case let itemURL as URL in enumerator {
            let level = enumerator.level
            let values = try? itemURL.resourceValues(forKeys: [.isDirectoryKey])
            if values?.isDirectory == true {
                let comps = itemURL.standardizedFileURL.pathComponents
                if comps.count > baseComponents.count {
                    let rel = comps.dropFirst(baseComponents.count).joined(separator: "/")
                    paths.append(rel)
                    if paths.count >= limit { break }
                }
                if level >= maxDepth {
                    enumerator.skipDescendants()
                }
            }
        }
        return paths
    }
}

// MARK: - Sheet Chi tiết Phiên Sao lưu & Khôi phục Lịch sử Ghi đè (Bảo mật - Không lộ danh sách file)

private struct OverwriteBackupDetailSheet: View {
    @Environment(\.appLanguage) private var language
    let session: OverwriteBackupSession
    @ObservedObject var backupManager: OverwriteBackupManager
    let onDismiss: () -> Void

    @State private var showRestoreConfirm: Bool = false
    @State private var showDeleteConfirm: Bool = false
    @State private var showDriftConfirm: Bool = false
    @State private var pendingDriftCount: Int = 0
    @State private var isRestoring: Bool = false
    @State private var restoreCompleted: Int = 0
    @State private var restoreTotal: Int = 0
    @State private var restoreCurrentName: String = ""
    @State private var restoreResultMessage: String? = nil

    private var liveSession: OverwriteBackupSession {
        backupManager.sessions.first(where: { $0.id == session.id }) ?? session
    }

    private var formattedDate: String {
        let formatter = DateFormatter()
        formatter.locale = language.locale
        formatter.dateFormat = "HH:mm • dd/MM/yyyy"
        return formatter.string(from: liveSession.createdAt)
    }

    var body: some View {
        NavigationView {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 16) {
                    // MARK: - Card Thông tin Tóm tắt Phiên Sao lưu
                    VStack(spacing: 16) {
                        // Icon trạng thái lớn + Tên gói bản vá
                        VStack(spacing: 10) {
                            ZStack {
                                Circle()
                                    .fill((liveSession.isRestored ? Color.blue : TotoroxTheme.mintAccent).opacity(0.14))
                                    .frame(width: 64, height: 64)
                                Image(systemName: liveSession.isRestored ? "checkmark.circle.fill" : "archivebox.fill")
                                    .font(.system(size: 30, weight: .semibold))
                                    .foregroundStyle(liveSession.isRestored ? Color.blue : TotoroxTheme.mintAccent)
                            }

                            Text(liveSession.patchName)
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(TotoroxTheme.textPrimary)
                                .multilineTextAlignment(.center)
                                .lineLimit(2)

                            // Badge trạng thái
                            Text(liveSession.isRestored ? language.text("overwrite.backup.badge_restored") : language.text("overwrite.backup.badge_ready"))
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(liveSession.isRestored ? Color.blue : TotoroxTheme.mintAccent)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 4)
                                .background((liveSession.isRestored ? Color.blue : TotoroxTheme.mintAccent).opacity(0.12))
                                .clipShape(Capsule())
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 4)

                        Divider()
                            .overlay(TotoroxTheme.dividerColor)

                        // Bảng thuộc tính chi tiết phiên
                        VStack(spacing: 12) {
                            detailRow(
                                title: language.text("overwrite.target_app"),
                                value: liveSession.appName,
                                icon: "app.dashed"
                            )
                            detailRow(
                                title: "Bundle ID",
                                value: liveSession.bundleID,
                                icon: "barcode"
                            )
                            detailRow(
                                title: language.text("folders.folder_type"),
                                value: liveSession.targetSubfolder.isEmpty ? "Container" : liveSession.targetSubfolder,
                                icon: "folder.fill"
                            )
                            detailRow(
                                title: "Thời gian",
                                value: formattedDate,
                                icon: "clock.fill"
                            )
                            detailRow(
                                title: language.text("overwrite.backup.filter_overwritten", liveSession.overwrittenCount),
                                value: "\(liveSession.overwrittenCount) tệp",
                                icon: "arrow.counterclockwise.circle.fill"
                            )
                            detailRow(
                                title: language.text("overwrite.backup.filter_added", liveSession.addedCount),
                                value: "\(liveSession.addedCount) tệp",
                                icon: "plus.circle.fill"
                            )
                            detailRow(
                                title: "Dung lượng sao lưu",
                                value: ByteCountFormatter.string(fromByteCount: liveSession.totalBackupBytes, countStyle: .file),
                                icon: "internaldrive.fill"
                            )
                        }
                    }
                    .padding(18)
                    .background(TotoroxTheme.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(TotoroxTheme.cardBorderColor, lineWidth: 0.8)
                    )
                    .shadow(color: TotoroxTheme.shadowColor, radius: 8, x: 0, y: 3)

                    // MARK: - Card Hành động: Khôi phục & Xóa bản sao lưu
                    VStack(spacing: 12) {
                        if isRestoring {
                            let restoreFraction: Double? = restoreTotal > 0
                                ? min(max(Double(restoreCompleted) / Double(restoreTotal), 0), 1)
                                : nil
                            TotoroxProgressCard(
                                title: language.text("overwrite.backup.restoring_progress", restoreCompleted, max(restoreTotal, 1)),
                                detailText: restoreCurrentName,
                                fraction: restoreFraction,
                                backgroundColor: TotoroxTheme.searchBackground,
                                borderColor: TotoroxTheme.mintAccent.opacity(0.25),
                                cornerRadius: 13
                            )
                        }

                        // Nút Khôi phục về trước khi đè
                        Button {
                            showRestoreConfirm = true
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "arrow.uturn.backward.circle.fill")
                                    .font(.system(size: 16, weight: .bold))
                                Text(language.text("overwrite.backup.restore_button"))
                                    .font(.system(size: 15, weight: .bold))
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(isRestoring ? TotoroxTheme.disabledBackground : TotoroxTheme.mintAccent)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(TotoroxPressScaleStyle())
                        .disabled(isRestoring || liveSession.isRestored)

                        // Nút Xóa bản sao lưu này
                        Button {
                            showDeleteConfirm = true
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "trash")
                                    .font(.system(size: 13, weight: .semibold))
                                Text(language.text("overwrite.backup.delete_session"))
                                    .font(.system(size: 13.5, weight: .semibold))
                            }
                            .foregroundStyle(Color.red)
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                            .background(Color.red.opacity(0.10))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(TotoroxPressScaleStyle())
                        .disabled(isRestoring)
                    }
                    .padding(16)
                    .background(TotoroxTheme.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(TotoroxTheme.cardBorderColor, lineWidth: 0.8)
                    )
                    .shadow(color: TotoroxTheme.shadowColor, radius: 8, x: 0, y: 3)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(TotoroxTheme.pageBackground)
            .navigationTitle(language.text("overwrite.backup.detail_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(language.text("common.close")) {
                        onDismiss()
                    }
                    .font(.system(size: 15, weight: .medium))
                    .disabled(isRestoring)
                }
            }
        }
        .totoroxCenteredOverlay(
            isPresented: showRestoreConfirm,
            maxWidth: 360,
            onDismiss: { showRestoreConfirm = false }
        ) {
            TotoroxDialogCard(
                icon: "arrow.counterclockwise.circle.fill",
                tone: .destructive,
                title: language.text("overwrite.backup.restore_confirm_title"),
                message: language.text(
                    "overwrite.backup.restore_confirm_message",
                    liveSession.appName,
                    liveSession.overwrittenCount,
                    liveSession.addedCount
                ),
                primaryAction: TotoroxDialogAction(
                    title: language.text("overwrite.backup.restore_confirm_action"),
                    isDestructive: true
                ) {
                    showRestoreConfirm = false
                    runRestore()
                },
                secondaryAction: TotoroxDialogAction(title: language.text("common.cancel")) {
                    showRestoreConfirm = false
                },
                onDismiss: { showRestoreConfirm = false }
            )
        }
        .totoroxCenteredOverlay(
            isPresented: showDeleteConfirm,
            maxWidth: 360,
            onDismiss: { showDeleteConfirm = false }
        ) {
            TotoroxDialogCard(
                icon: "trash.fill",
                tone: .destructive,
                title: language.text("overwrite.backup.delete_confirm_title"),
                message: language.text("overwrite.backup.delete_confirm_message"),
                primaryAction: TotoroxDialogAction(
                    title: language.text("common.delete"),
                    isDestructive: true
                ) {
                    showDeleteConfirm = false
                    backupManager.deleteSession(liveSession)
                    onDismiss()
                },
                secondaryAction: TotoroxDialogAction(title: language.text("common.cancel")) {
                    showDeleteConfirm = false
                },
                onDismiss: { showDeleteConfirm = false }
            )
        }
        .totoroxCenteredOverlay(
            isPresented: showDriftConfirm,
            maxWidth: 360,
            onDismiss: { showDriftConfirm = false }
        ) {
            TotoroxDialogCard(
                icon: "exclamationmark.triangle.fill",
                tone: .destructive,
                title: language.text("overwrite.backup.drift_title"),
                message: language.text("overwrite.backup.drift_message", Int64(pendingDriftCount)),
                primaryAction: TotoroxDialogAction(
                    title: language.text("overwrite.backup.drift_force_action"),
                    isDestructive: true
                ) {
                    showDriftConfirm = false
                    runRestore(forceOverwriteDrifted: true)
                },
                secondaryAction: TotoroxDialogAction(title: language.text("common.cancel")) {
                    showDriftConfirm = false
                },
                onDismiss: { showDriftConfirm = false }
            )
        }
        .totoroxCenteredOverlay(
            isPresented: restoreResultMessage != nil,
            maxWidth: 360,
            onDismiss: { restoreResultMessage = nil }
        ) {
            TotoroxDialogCard(
                icon: "checkmark.circle.fill",
                tone: .mint,
                title: language.text("common.notice"),
                message: restoreResultMessage ?? "",
                primaryAction: TotoroxDialogAction(title: language.text("common.ok")) {
                    restoreResultMessage = nil
                },
                onDismiss: { restoreResultMessage = nil }
            )
        }
    }

    private func detailRow(title: String, value: String, icon: String) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(TotoroxTheme.mintAccent)
                .frame(width: 20)

            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(TotoroxTheme.textSecondary)

            Spacer()

            Text(value)
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(TotoroxTheme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private func runRestore(forceOverwriteDrifted: Bool = false) {
        let target = liveSession
        let bgGuard = FileIOBackgroundTaskGuard(name: "TotoroxRestoreBackup")
        bgGuard.begin()
        isRestoring = true
        restoreCompleted = 0
        restoreTotal = target.totalFilesCount
        restoreCurrentName = ""

        Task {
            defer {
                Task { @MainActor in bgGuard.end() }
            }
            let res = await backupManager.restoreSession(
                target,
                forceOverwriteDrifted: forceOverwriteDrifted,
                byteProgressHandler: { copied, totalBytes, fileName in
                    Task { @MainActor in
                        let copiedStr = ByteCountFormatter.string(fromByteCount: copied, countStyle: .file)
                        let totalStr = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
                        self.restoreCurrentName = "\(copiedStr) / \(totalStr) — \(fileName)"
                    }
                }
            ) { completed, total, name in
                Task { @MainActor in
                    self.restoreCompleted = completed
                    self.restoreTotal = total
                    self.restoreCurrentName = name
                }
            }
            await MainActor.run {
                self.isRestoring = false
                if !forceOverwriteDrifted && !res.driftedPaths.isEmpty {
                    self.pendingDriftCount = res.driftedPaths.count
                    self.showDriftConfirm = true
                    return
                }
                if res.hasFailures {
                    var message = language.text(
                        "overwrite.backup.restore_partial",
                        res.restoredOriginalCount,
                        res.deletedNewCount,
                        res.failedItems.count
                    )
                    if res.failedItems.count == 1,
                       let reason = res.failedItems.first?.reason,
                       !reason.isEmpty {
                        message += "\n\(reason)"
                    }
                    self.restoreResultMessage = message
                } else {
                    self.restoreResultMessage = language.text(
                        "overwrite.backup.restore_success",
                        res.restoredOriginalCount,
                        res.deletedNewCount
                    )
                }
                log("overwrite-backup: restored=\(res.restoredOriginalCount) deletedNew=\(res.deletedNewCount) drifted=\(res.driftedPaths.count) failed=\(res.failedItems.count)")
            }
        }
    }
}

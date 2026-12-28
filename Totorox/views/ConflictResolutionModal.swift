import SwiftUI

// MARK: - Windows-Style Conflict Resolution State & View

struct FileConflictInfo: Identifiable {
    let id = UUID()
    let sourceURL: URL
    let destinationURL: URL
    let conflictKind: FileIOConflictKind
    let continuation: @Sendable (FileIOConflictResolution) -> Void
}

struct FileIOResultWrapper: Identifiable {
    let id = UUID()
    let result: FileIOResult
}

/// Thread-safe per-operation coordinator preventing any duplicate conflict popup once
/// "Ghi đè tất cả (Replace All)" or "Hủy (Cancel)" has been selected in the current session.
final class ConflictPromptCoordinator: @unchecked Sendable {
    private let lock = NSLock()
    private var shouldReplaceAllConflicts = false
    private var isCancelled = false

    func resolveConflict(
        source: URL,
        destination: URL,
        kind: FileIOConflictKind,
        presentModal: @escaping @Sendable @MainActor (FileConflictInfo) -> Void,
        dismissModal: @escaping @Sendable @MainActor () -> Void
    ) async -> FileIOConflictResolution {
        lock.lock()
        if isCancelled {
            lock.unlock()
            return .cancel
        }
        if shouldReplaceAllConflicts {
            lock.unlock()
            return .replace
        }
        lock.unlock()

        return await withCheckedContinuation { cont in
            Task { @MainActor in
                let info = FileConflictInfo(
                    sourceURL: source,
                    destinationURL: destination,
                    conflictKind: kind,
                    continuation: { choice in
                        self.lock.lock()
                        if choice == .replaceAll {
                            self.shouldReplaceAllConflicts = true
                        } else if choice == .cancel {
                            self.isCancelled = true
                        }
                        self.lock.unlock()
                        Task { @MainActor in
                            dismissModal()
                            cont.resume(returning: choice)
                        }
                    }
                )
                presentModal(info)
            }
        }
    }
}

struct WindowsConflictDialog: View {
    let conflict: FileConflictInfo
    @Environment(\.appLanguage) private var language

    private static let pastelRed = Color(red: 1.0, green: 107.0 / 255.0, blue: 107.0 / 255.0)
    private static let pastelRedBorder = Color(red: 224.0 / 255.0, green: 68.0 / 255.0, blue: 68.0 / 255.0)
    private static let mintColor = Color(red: 91.0 / 255.0, green: 185.0 / 255.0, blue: 168.0 / 255.0)

    private var dialogTitle: String {
        switch conflict.conflictKind {
        case .fileExists:
            return language.text("conflict.title_file_exists")
        case .fileOverwritingFolder, .folderOverwritingFile:
            return language.text("conflict.title_type_conflict")
        }
    }

    private var dialogSubtitle: String {
        switch conflict.conflictKind {
        case .fileExists:
            return language.text("conflict.msg_file_exists")
        case .fileOverwritingFolder:
            return language.text("conflict.msg_file_overwrites_folder")
        case .folderOverwritingFile:
            return language.text("conflict.msg_folder_overwrites_file")
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            // Compact Header
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Self.pastelRed.opacity(0.14))
                        .frame(width: 40, height: 40)
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(Self.pastelRed)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(dialogTitle)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .lineLimit(1)

                    Text(dialogSubtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }

            // Compact Path Summary (single-line middle truncation so paths never overflow)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(language.text("conflict.source_label"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                        .frame(width: 48, alignment: .leading)
                    Text(conflict.sourceURL.lastPathComponent)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                HStack(spacing: 8) {
                    Text(language.text("conflict.dest_label"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                        .frame(width: 48, alignment: .leading)
                    Text(conflict.destinationURL.path)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(TotoroxTheme.searchBackground)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            // Clean Compact Action Buttons
            VStack(spacing: 8) {
                // 1. Replace All (Ghi đè tất cả) - Primary highlighted action
                Button {
                    TotoroxHaptics.lightTap()
                    conflict.continuation(.replaceAll)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "square.stack.3d.up.fill")
                            .font(.system(size: 13.5, weight: .bold))
                        Text(language.text("conflict.action_replace_all"))
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(Self.pastelRed)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .shadow(color: Self.pastelRed.opacity(0.24), radius: 6, y: 3)
                }
                .buttonStyle(TotoroxPressScaleStyle(scale: 0.97))

                // 2. Replace (Ghi đè) & Skip (Bỏ qua) side-by-side for calmer hierarchy
                HStack(spacing: 8) {
                    Button {
                        TotoroxHaptics.lightTap()
                        conflict.continuation(.replace)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 12.5, weight: .semibold))
                            Text(language.text("conflict.action_replace"))
                                .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(Self.pastelRed.opacity(0.14))
                        .foregroundStyle(Self.pastelRed)
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .strokeBorder(Self.pastelRed.opacity(0.28), lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(TotoroxPressScaleStyle(scale: 0.97))

                    Button {
                        TotoroxHaptics.lightTap()
                        conflict.continuation(.skip)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "forward.fill")
                                .font(.system(size: 12.5, weight: .semibold))
                            Text(language.text("conflict.action_skip"))
                                .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(Self.mintColor.opacity(0.15))
                        .foregroundStyle(TotoroxTheme.mintAccent)
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .strokeBorder(TotoroxTheme.mintAccent.opacity(0.28), lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(TotoroxPressScaleStyle(scale: 0.97))
                }

                // 3. Cancel (Hủy) - Calm secondary text action
                Button {
                    TotoroxHaptics.lightTap()
                    conflict.continuation(.cancel)
                } label: {
                    Text(language.text("conflict.action_cancel"))
                        .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(TotoroxPressScaleStyle(scale: 0.96))
            }
        }
        .padding(20)
        .frame(maxWidth: 348)
        .background(TotoroxTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(TotoroxTheme.cardBorderColor, lineWidth: 1)
        )
        .shadow(color: TotoroxTheme.shadowColor, radius: 22, y: 10)
        .padding(.horizontal, 20)
        .totoroxSheetChrome()
        .presentationDetents([.fraction(0.55), .medium])
    }
}

// MARK: - Overwrite Outcome Report Card

struct OverwriteOutcomeView: View {
    @Environment(\.appLanguage) private var language
    let result: FileIOResult
    var onDismiss: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(result.failed.isEmpty ? TotoroxTheme.mintAccent.opacity(0.15) : Color.orange.opacity(0.15))
                    .frame(width: 68, height: 68)
                Image(systemName: result.failed.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(result.failed.isEmpty ? TotoroxTheme.mintAccent : Color.orange)
            }

            VStack(spacing: 6) {
                Text(
                    result.isCancelled
                        ? language.text("overwrite.outcome.cancelled")
                        : (result.failed.isEmpty
                            ? language.text("overwrite.outcome.success")
                            : language.text("overwrite.outcome.partial"))
                )
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(TotoroxTheme.textPrimary)
                .multilineTextAlignment(.center)

                Text(language.text("overwrite.outcome.summary", result.succeeded.count, result.failed.count, result.skipped.count))
                    .font(.system(size: 14))
                    .foregroundStyle(TotoroxTheme.textSecondary)
                    .multilineTextAlignment(.center)

                if !result.skippedUnchanged.isEmpty {
                    HStack(spacing: 5) {
                        Image(systemName: "bolt.horizontal.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                        Text(language.text("overwrite.outcome.skipped_unchanged", Int64(result.skippedUnchanged.count)))
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(TotoroxTheme.mintAccent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(TotoroxTheme.mintAccent.opacity(0.12))
                    .clipShape(Capsule())
                }
            }

            if !result.failed.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(result.failed.prefix(5), id: \.url) { record in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(record.url.lastPathComponent)
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Color.red)
                                .lineLimit(1)
                            Text(record.reason)
                                .font(.system(size: 11.5))
                                .foregroundStyle(TotoroxTheme.textSecondary)
                                .lineLimit(2)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(TotoroxTheme.searchBackground)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            Button(action: onDismiss) {
                Text(language.text("overwrite.outcome.done"))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(result.failed.isEmpty ? TotoroxTheme.mintAccent : Color.orange)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
        .padding(24)
        .totoroxCard(cornerRadius: 22, padding: 0)
    }
}

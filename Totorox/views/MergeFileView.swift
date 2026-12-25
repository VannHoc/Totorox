import SwiftUI
import UniformTypeIdentifiers
import UIKit
import CryptoKit

struct MergeHistoryItem: Identifiable, Codable, Equatable {
    let id: UUID
    let sourceSummary: String
    let targetName: String
    let targetPath: String
    let resourceVersion: String
    let totalFilesWritten: Int
    let smartMergedConflicts: Int
    let fileSizeText: String
    let timestamp: Date
    var isProtected: Bool? = nil

    var isProtectedOutput: Bool {
        isProtected == true || ModStoreCache.shared.isProtectedURL(URL(fileURLWithPath: targetPath))
    }
}

private enum ActiveMergeSheet: Identifiable {
    case multiZipPicker
    case share(URL)

    var id: String {
        switch self {
        case .multiZipPicker:
            return "multiZipPicker"
        case .share(let url):
            return "share:\(url.path)"
        }
    }
}

struct MergeFileView: View {
    var isEmbedded: Bool = false
    @Environment(\.appLanguage) private var language
    @ObservedObject private var navCoordinator = AppNavigationCoordinator.shared
    @ObservedObject private var themeManager = ThemeManager.shared

    private var isDarkMode: Bool { themeManager.mode == .dark }
    private var mergePalette: CatalogScreenPalette { .blazingGold }
    private var mergeAccent: Color {
        mergePalette.accent(isDark: isDarkMode)
    }
    private var cardTextPrimary: Color {
        mergePalette.cardTextPrimary(isDark: isDarkMode)
    }
    private var cardTextSecondary: Color {
        mergePalette.cardTextSecondary(isDark: isDarkMode)
    }
    private var cardInnerSurface: Color {
        mergePalette.cardInnerSurface(isDark: isDarkMode)
    }
    @State private var selectedMods: [AovModSummary] = []
    @State private var modContentHashes: [URL: String] = [:]
    @State private var protectedModURLs: Set<URL> = []
    @State private var inputPasswordsByURL: [URL: String] = [:]
    @State private var outputPasswordText: String = ""
    @State private var showOutputPassword: Bool = false

    @State private var activeSheet: ActiveMergeSheet? = nil
    @State private var isImportingMods: Bool = false
    @State private var importProgressText: String = ""
    @State private var isMerging: Bool = false
    @State private var progressStatus: String = ""
    @State private var progressValue: Double = 0.0
    @State private var mergeResult: AovMergeResult? = nil
    @State private var mergeResultIsProtected: Bool = false
    @State private var showLogsDetail: Bool = false
    @State private var errorPresentation: AppErrorPresentation? = nil
    @State private var mergeHistory: [MergeHistoryItem] = []
    @State private var outputFormat: AovMergeOutputFormat = .zip

    private static let maximumRetainedMerges = 10
    private static let historyStorageKey = "totorox.merge.history.v1"

    var body: some View {
        GeometryReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 14) {
                    headerBannerCard
                    FeatureActiveStatusBanner(featureKey: "merge_plan")
                    modSelectionListCard
                    mergeActionCard

                    if let result = mergeResult {
                        mergeResultCard(result)
                    }

                    if !mergeHistory.isEmpty {
                        mergeHistorySection
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, isEmbedded ? 6 : 12)
                .padding(.bottom, 32)
                .frame(width: proxy.size.width > 0 ? proxy.size.width : nil)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(isEmbedded ? Color.clear : TotoroxTheme.pageBackground)
        .onAppear {
            loadPersistedHistory()
            consumePendingMergeModsIfNeeded()
        }
        .onChange(of: navCoordinator.pendingMergeModURLs) { _ in
            consumePendingMergeModsIfNeeded()
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .multiZipPicker:
                MultiZipDocumentPicker { urls in
                    handlePickedModURLs(urls)
                }
                .preferredColorScheme(themeManager.mode.colorScheme)
            case .share(let url):
                ActivityShareSheet(items: [url])
                    .preferredColorScheme(themeManager.mode.colorScheme)
            }
        }
        .totoroxErrorPopup(error: $errorPresentation)
    }

    // MARK: - Card 1: Header Banner

    private var headerBannerCard: some View {
        VibrantHeroHeaderCard(
            title: language.text("catalog.aov.hero.merge"),
            iconName: "square.stack.3d.up.fill",
            palette: .blazingGold
        ) {
            HStack(spacing: 4.5) {
                Image(systemName: "crown.fill")
                    .font(.system(size: 10, weight: .bold))
                Text("VannHoc")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .lineLimit(1)
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.white.opacity(0.22), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.32), lineWidth: 0.8))
            .fixedSize()
        }
    }

    // MARK: - Card 2: Danh sách gói Mod (.zip)

    private var modSelectionListCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(mergeAccent.opacity(0.16))
                        .frame(width: 28, height: 28)
                    Image(systemName: "doc.zipper")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(mergeAccent)
                }

                Text(language.text("merge.list.title"))
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(cardTextPrimary)

                Spacer()

                Text(language.text("merge.list.file_count", selectedMods.count))
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(selectedMods.isEmpty ? cardTextSecondary : .white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background {
                        if selectedMods.isEmpty {
                            cardInnerSurface
                        } else {
                            mergePalette.primaryButtonGradient
                        }
                    }
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                selectedMods.isEmpty
                                    ? mergePalette.glassCardBorder(isDark: isDarkMode)
                                    : Color.clear,
                                lineWidth: 0.8
                            )
                    )
            }

            if selectedMods.isEmpty {
                Button {
                    TotoroxHaptics.lightTap()
                    activeSheet = .multiZipPicker
                } label: {
                    VStack(spacing: 10) {
                        if isImportingMods {
                            ProgressView()
                                .tint(mergeAccent)
                                .scaleEffect(0.95)
                            Text(importProgressText.isEmpty ? language.text("merge.button.importing") : importProgressText)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(cardTextPrimary)
                                .lineLimit(2)
                                .truncationMode(.middle)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            ZStack {
                                Circle()
                                    .fill(mergeAccent.opacity(0.14))
                                    .frame(width: 50, height: 50)
                                Image(systemName: "plus.circle.fill")
                                    .font(.system(size: 24))
                                    .foregroundStyle(mergeAccent)
                            }

                            Text(language.text("merge.button.add_first"))
                                .font(.system(size: 14.5, weight: .bold))
                                .foregroundStyle(cardTextPrimary)

                            Text(language.text("merge.list.empty_hint"))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(cardTextSecondary)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 22)
                    .background(cardInnerSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(mergeAccent.opacity(0.50), style: StrokeStyle(lineWidth: 1.4, dash: [6]))
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isMerging || isImportingMods)
            } else {
                VStack(spacing: 8) {
                    ForEach(Array(selectedMods.enumerated()), id: \.element.id) { index, mod in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 10) {
                                Text("\(index + 1)")
                                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.white)
                                    .frame(width: 24, height: 24)
                                    .background(mergePalette.primaryButtonGradient)
                                    .clipShape(Circle())

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(mod.fileName)
                                            .font(.system(size: 13.5, weight: .bold))
                                            .foregroundStyle(cardTextPrimary)
                                            .lineLimit(2)
                                            .truncationMode(.middle)
                                            .fixedSize(horizontal: false, vertical: true)

                                        if mod.requiresPassword {
                                            Image(systemName: "lock.fill")
                                                .font(.system(size: 10.5, weight: .bold))
                                                .foregroundStyle(Color.orange)
                                        }

                                        if protectedModURLs.contains(mod.url) || ModStoreCache.shared.isProtectedURL(mod.url) {
                                            HStack(spacing: 3) {
                                                Image(systemName: "shield.lefthalf.filled")
                                                    .font(.system(size: 9, weight: .bold))
                                                Text(language.text("merge.badge.protected"))
                                                    .font(.system(size: 9.5, weight: .bold))
                                            }
                                            .foregroundStyle(Color.orange)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.orange.opacity(0.14), in: Capsule())
                                            .fixedSize()
                                        }
                                    }

                                    HStack(spacing: 6) {
                                        Text(mod.heroBadgeText)
                                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(mergeAccent)

                                        if let ver = mod.resourceVersion {
                                            Text("• v\(ver)")
                                                .font(.system(size: 11, design: .monospaced))
                                                .foregroundStyle(cardTextSecondary)
                                        }

                                        Text("• \(ByteCountFormatter.string(fromByteCount: mod.fileSize, countStyle: .file))")
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(cardTextSecondary)
                                    }
                                }

                                Spacer()

                                Button {
                                    TotoroxHaptics.lightTap()
                                    removeMod(mod)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 18))
                                        .foregroundStyle(cardTextSecondary.opacity(0.65))
                                        .frame(width: 36, height: 36)
                                }
                                .buttonStyle(.plain)
                                .disabled(isMerging || isImportingMods)
                            }

                            if mod.requiresPassword {
                                SecureField(
                                    "",
                                    text: Binding(
                                        get: { inputPasswordsByURL[mod.url] ?? "" },
                                        set: { inputPasswordsByURL[mod.url] = $0 }
                                    ),
                                    prompt: Text(language.text("converter.placeholder.source_password_toto"))
                                        .foregroundColor(cardTextSecondary)
                                )
                                .font(.system(size: 12.5))
                                .foregroundStyle(cardTextPrimary)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled(true)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(TotoroxTheme.searchBackground)
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .stroke(
                                            (inputPasswordsByURL[mod.url] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                                ? Color.orange.opacity(0.65)
                                                : Color.clear,
                                            lineWidth: 1
                                        )
                                )
                            }
                        }
                        .padding(10)
                        .background(cardInnerSurface)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(mergePalette.glassCardBorder(isDark: isDarkMode).opacity(0.85), lineWidth: 0.7)
                        )
                    }
                }

                HStack(spacing: 10) {
                    Button {
                        TotoroxHaptics.lightTap()
                        activeSheet = .multiZipPicker
                    } label: {
                        HStack(spacing: 6) {
                            if isImportingMods {
                                ProgressView()
                                    .tint(.white)
                                    .scaleEffect(0.85)
                                Text(importProgressText.isEmpty ? language.text("merge.button.importing") : importProgressText)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            } else {
                                Image(systemName: "plus.circle.fill")
                                Text(language.text("merge.button.add_more"))
                            }
                        }
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(mergePalette.primaryButtonGradient)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.8)
                        )
                        .shadow(color: mergeAccent.opacity(0.28), radius: 8, y: 4)
                    }
                    .buttonStyle(.plain)
                    .disabled(isMerging || isImportingMods)

                    Button {
                        TotoroxHaptics.lightTap()
                        clearAllMods()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "trash")
                            Text(language.text("merge.button.clear_all"))
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.red.opacity(0.9))
                        .padding(.horizontal, 14)
                        .frame(height: 44)
                        .background(Color.red.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.red.opacity(0.25), lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(isMerging || isImportingMods)
                }
            }
        }
        .padding(16)
        .glassCardSurface(palette: .blazingGold, isDark: isDarkMode, cornerRadius: 20)
    }

    // MARK: - Card 3: Nút Gộp & Tiến trình

    private var mergeActionCard: some View {
        let lockedFormat = selectedMods.first?.sourceFormat
        let effectiveFormat: AovMergeOutputFormat = lockedFormat ?? outputFormat
        return VStack(spacing: 12) {
            HStack(spacing: 8) {
                Text(language.text("merge.output_format.title"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(cardTextSecondary)

                Spacer(minLength: 4)

                if let lockedFormat {
                    HStack(spacing: 5) {
                        Image(systemName: lockedFormat == .toto ? "lock.shield.fill" : "doc.zipper")
                            .font(.system(size: 11, weight: .bold))
                        Text(lockedFormat.badgeTitle)
                            .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                        Text("(\(language.text("merge.output_format.locked_by_input")))")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(mergePalette.primaryButtonGradient)
                    .clipShape(Capsule())
                } else {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 10.5, weight: .bold))
                        Text(language.text("merge.output_format.locked_by_input"))
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(mergeAccent)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(mergeAccent.opacity(0.12))
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(mergeAccent.opacity(0.28), lineWidth: 0.8)
                    )
                }
            }

            if effectiveFormat == .toto {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(language.text("converter.label.output_password"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(cardTextSecondary)
                        Spacer()
                        Text("\(language.text("converter.label.toto_author")): Totorox")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(mergeAccent)
                    }

                    HStack(spacing: 8) {
                        Image(systemName: outputPasswordText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "lock.open.fill" : "lock.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(cardTextSecondary)

                        Group {
                            if showOutputPassword {
                                TextField(
                                    "",
                                    text: $outputPasswordText,
                                    prompt: Text(language.text("converter.placeholder.output_password_toto"))
                                        .foregroundColor(cardTextSecondary)
                                )
                            } else {
                                SecureField(
                                    "",
                                    text: $outputPasswordText,
                                    prompt: Text(language.text("converter.placeholder.output_password_toto"))
                                        .foregroundColor(cardTextSecondary)
                                )
                            }
                        }
                        .font(.system(size: 13))
                        .foregroundStyle(cardTextPrimary)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)

                        Button {
                            showOutputPassword.toggle()
                        } label: {
                            Image(systemName: showOutputPassword ? "eye.slash.fill" : "eye.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(cardTextSecondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .background(cardInnerSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(mergePalette.glassCardBorder(isDark: isDarkMode).opacity(0.85), lineWidth: 0.7)
                    )
                }
            }

            if isMerging {
                TotoroxProgressCard(
                    title: progressStatus.isEmpty ? language.text("merge.button.merging") : progressStatus,
                    fraction: progressValue,
                    accentColor: mergeAccent,
                    titleColor: cardTextPrimary,
                    detailColor: cardTextSecondary,
                    backgroundColor: cardInnerSurface,
                    borderColor: mergePalette.glassCardBorder(isDark: isDarkMode)
                )
            }

            let missingSourcePasswords = selectedMods.contains {
                $0.requiresPassword && (inputPasswordsByURL[$0.url] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            let canMerge = selectedMods.count >= 2 && !missingSourcePasswords && !isMerging && !isImportingMods
            Button {
                executeSmartMerge()
            } label: {
                HStack(spacing: 8) {
                    if isMerging {
                        ProgressView()
                            .tint(.white)
                        Text(language.text("merge.button.merging"))
                            .font(.system(size: 15, weight: .bold))
                    } else {
                        Image(systemName: "wand.and.stars")
                            .font(.system(size: 15, weight: .bold))
                        Text(language.text("merge.button.start", selectedMods.count))
                            .font(.system(size: 15, weight: .bold))
                    }
                }
                .foregroundStyle((canMerge || isMerging) ? .white : cardTextSecondary)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background {
                    if canMerge || isMerging {
                        mergePalette.primaryButtonGradient
                    } else {
                        cardInnerSurface
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(
                            (canMerge || isMerging)
                                ? Color.white.opacity(0.25)
                                : mergePalette.glassCardBorder(isDark: isDarkMode),
                            lineWidth: 0.9
                        )
                )
                .shadow(color: canMerge ? mergeAccent.opacity(0.32) : Color.clear, radius: 10, y: 5)
            }
            .buttonStyle(.plain)
            .disabled(!canMerge)
        }
        .padding(16)
        .glassCardSurface(palette: .blazingGold, isDark: isDarkMode, cornerRadius: 20)
    }

    // MARK: - Card 4: Kết quả Gộp File

    private func mergeResultCard(_ result: AovMergeResult) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(mergeAccent)

                VStack(alignment: .leading, spacing: 2) {
                    Text(language.text("merge.result.success"))
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(cardTextPrimary)

                    Text(result.outputZipURL.lastPathComponent)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(mergeAccent)
                }

                Spacer()

                Text(ByteCountFormatter.string(fromByteCount: result.outputFileSize, countStyle: .file))
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(cardTextSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(cardInnerSurface)
                    .clipShape(Capsule())
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                resultInfoRow(label: language.text("merge.result.mapped_path"), value: "Resources/\(result.resourceVersion)/...")
                resultInfoRow(label: language.text("merge.result.total_files"), value: language.text("merge.list.file_count", result.totalFilesWritten))
                resultInfoRow(label: language.text("merge.result.merged_conflicts"), value: language.text("merge.result.merged_conflicts_value", result.smartMergedConflicts))
            }

            if !result.logs.isEmpty {
                DisclosureGroup(
                    isExpanded: $showLogsDetail,
                    content: {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(result.logs.enumerated()), id: \.offset) { _, line in
                                Text("• \(line)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(cardTextSecondary)
                            }
                        }
                        .padding(.top, 6)
                    },
                    label: {
                        Text(language.text("merge.result.logs_toggle", result.logs.count))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(mergeAccent)
                    }
                )
            }

            if mergeResultIsProtected {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "shield.lefthalf.filled")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color.orange)
                        .padding(.top, 1)
                    Text(language.text("merge.result.protected_notice"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(cardTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            VStack(spacing: 10) {
                Button {
                    AppNavigationCoordinator.shared.navigateToOverwrite(
                        patchURL: result.outputZipURL,
                        bundleID: "com.garena.game.kgvn",
                        isProtected: mergeResultIsProtected
                    )
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "bolt.fill")
                        Text(language.text("merge.result.send_to_overwrite"))
                    }
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(mergePalette.primaryButtonGradient)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .shadow(color: mergeAccent.opacity(0.28), radius: 8, y: 4)
                }
                .buttonStyle(.plain)

                if !mergeResultIsProtected {
                    Button {
                        activeSheet = .share(result.outputZipURL)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "square.and.arrow.up")
                            Text(language.text("merge.result.share_output"))
                        }
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(mergeAccent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(cardInnerSurface)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(mergeAccent.opacity(0.35), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .glassCardSurface(palette: .blazingGold, isDark: isDarkMode, cornerRadius: 20)
    }

    private var mergeHistorySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(language.text("merge.history.title"))
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(cardTextPrimary)

                Spacer()

                Button(language.text("merge.history.clear")) {
                    clearMergeHistory()
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.red.opacity(0.85))
                .buttonStyle(.plain)
            }

            VStack(spacing: 8) {
                ForEach(mergeHistory) { item in
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(Self.breakableFileName(item.targetName))
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                                .foregroundStyle(cardTextPrimary)
                                .lineLimit(2)
                                .truncationMode(.middle)
                                .minimumScaleFactor(0.88)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)

                            Text(item.sourceSummary)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(cardTextSecondary)
                                .lineLimit(1)
                                .truncationMode(.tail)

                            Text(item.fileSizeText)
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(mergeAccent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2.5)
                                .background(mergeAccent.opacity(0.12))
                                .clipShape(Capsule())
                                .padding(.top, 1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        HStack(spacing: 8) {
                            Button {
                                let target = URL(fileURLWithPath: item.targetPath)
                                guard FileManager.default.fileExists(atPath: target.path) else {
                                    loadPersistedHistory()
                                    return
                                }
                                AppNavigationCoordinator.shared.navigateToOverwrite(
                                    patchURL: target,
                                    bundleID: "com.garena.game.kgvn",
                                    isProtected: item.isProtectedOutput
                                )
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "bolt.fill")
                                        .font(.system(size: 11, weight: .semibold))
                                    Text(language.text("merge.history.send_action"))
                                        .font(.system(size: 11.5, weight: .bold))
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(mergePalette.primaryButtonGradient)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)

                            if !item.isProtectedOutput {
                                Button {
                                    let target = URL(fileURLWithPath: item.targetPath)
                                    if FileManager.default.fileExists(atPath: target.path) {
                                        activeSheet = .share(target)
                                    } else {
                                        loadPersistedHistory()
                                    }
                                } label: {
                                    Image(systemName: "square.and.arrow.up")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(mergeAccent)
                                        .padding(7)
                                        .background(mergeAccent.opacity(0.14))
                                        .clipShape(Circle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(language.text("merge.history.share_action"))
                            } else {
                                Image(systemName: "shield.lefthalf.filled")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(Color.orange)
                                    .padding(7)
                                    .background(Color.orange.opacity(0.14))
                                    .clipShape(Circle())
                            }
                        }
                    }
                    .padding(12)
                    .background(cardInnerSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        }
        .padding(16)
        .glassCardSurface(palette: .blazingGold, isDark: isDarkMode, cornerRadius: 20)
    }

    private func resultInfoRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(cardTextSecondary)
            Spacer()
            Text(value)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(cardTextPrimary)
        }
    }

    // MARK: - Logic Actions

    private static func sha256Hex(forFileAt url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            var shouldBreak = false
            autoreleasepool {
                if let chunk = try? handle.read(upToCount: 1_048_576), !chunk.isEmpty {
                    hasher.update(data: chunk)
                } else {
                    shouldBreak = true
                }
            }
            if shouldBreak { break }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func cleanupStagedDirectoryIfNeeded(for stagedURL: URL) {
        let parentDir = stagedURL.deletingLastPathComponent()
        let grandParent = parentDir.deletingLastPathComponent()
        guard grandParent.lastPathComponent == "AovModImports" else { return }
        try? FileManager.default.removeItem(at: parentDir)
    }

    private func removeMod(_ mod: AovModSummary) {
        selectedMods.removeAll { $0.id == mod.id }
        modContentHashes.removeValue(forKey: mod.url)
        protectedModURLs.remove(mod.url)
        inputPasswordsByURL.removeValue(forKey: mod.url)
        Self.cleanupStagedDirectoryIfNeeded(for: mod.url)
        mergeResult = nil
        mergeResultIsProtected = false
        if let first = selectedMods.first {
            outputFormat = first.sourceFormat
        } else {
            outputFormat = .zip
            outputPasswordText = ""
        }
    }

    private func clearAllMods() {
        let removed = selectedMods
        selectedMods.removeAll()
        modContentHashes.removeAll()
        protectedModURLs.removeAll()
        inputPasswordsByURL.removeAll()
        outputPasswordText = ""
        outputFormat = .zip
        mergeResult = nil
        mergeResultIsProtected = false
        for mod in removed {
            Self.cleanupStagedDirectoryIfNeeded(for: mod.url)
        }
    }

    private static func detectArchiveFormat(at url: URL) -> AovMergeOutputFormat? {
        if url.pathExtension.lowercased() == "3105" {
            return nil
        }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let magic = try? handle.read(upToCount: 8), magic.count >= 4 else { return nil }
        if magic.count >= TotoConstants.magic.count && magic.prefix(TotoConstants.magic.count) == TotoConstants.magic {
            return .toto
        }
        let m4 = magic.prefix(4)
        if m4 == Data([0x50, 0x4B, 0x03, 0x04]) || m4 == Data([0x50, 0x4B, 0x05, 0x06]) {
            return .zip
        }
        return nil
    }

    private static func copyPickedFile(
        from url: URL,
        to localCopy: URL,
        fileManager: FileManager,
        byteProgressHandler: FileIOByteProgressHandler? = nil
    ) -> Bool {
        if (try? FileIOEngine.shared.copySingleFile(
            from: url,
            to: localCopy,
            syncAfterWrite: false,
            byteProgressHandler: byteProgressHandler
        )) != nil {
            return true
        }
        if (try? fileManager.copyItem(at: url, to: localCopy)) != nil {
            return true
        }
        var coordError: NSError?
        var didCopy = false
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordError) { readableURL in
            do {
                try FileIOEngine.shared.copySingleFile(
                    from: readableURL,
                    to: localCopy,
                    syncAfterWrite: false,
                    byteProgressHandler: byteProgressHandler
                )
                didCopy = true
            } catch {
                didCopy = (try? fileManager.copyItem(at: readableURL, to: localCopy)) != nil
            }
        }
        return didCopy
    }

    private struct ScopedPickedURL: Sendable {
        let url: URL
        let hasAccess: Bool
    }

    private func consumePendingMergeModsIfNeeded() {
        let pending = navCoordinator.pendingMergeModURLs
        guard !pending.isEmpty else { return }
        let pendingProtected = navCoordinator.pendingMergeProtectedURLs
        navCoordinator.pendingMergeModURLs = []
        navCoordinator.pendingMergeProtectedURLs = []
        handlePickedModURLs(pending, protectedInputURLs: pendingProtected)
    }

    private func handlePickedModURLs(_ urls: [URL], protectedInputURLs: Set<URL> = []) {
        guard !urls.isEmpty else { return }
        let activeLanguage = language
        let protectedPathSet = Set(protectedInputURLs.map { $0.standardizedFileURL.path })
        let scopedEntries: [ScopedPickedURL] = urls.map { url in
            ScopedPickedURL(url: url, hasAccess: url.startAccessingSecurityScopedResource())
        }
        isImportingMods = true
        importProgressText = "1/\(scopedEntries.count) · \(scopedEntries[0].url.lastPathComponent)"

        Task.detached(priority: .userInitiated) {
            struct PickedItem: Sendable {
                let summary: AovModSummary
                let sha256: String?
                let isProtected: Bool
            }

            var newlyInspected: [PickedItem] = []
            var rejectedDetails: [String] = []
            let totalPicked = max(scopedEntries.count, 1)
            for (entryIndex, entry) in scopedEntries.enumerated() {
                let url = entry.url
                let hasSecurity = entry.hasAccess
                defer {
                    if hasSecurity { url.stopAccessingSecurityScopedResource() }
                }
                let srcIsProtected = protectedPathSet.contains(url.standardizedFileURL.path)
                    || ModStoreCache.shared.isProtectedFile(at: url)

                await MainActor.run {
                    self.importProgressText = "\(entryIndex + 1)/\(totalPicked) · \(url.lastPathComponent)"
                }

                if url.pathExtension.lowercased() == "3105" {
                    rejectedDetails.append("• \(activeLanguage.text("merge.error.only_zip_entry", url.lastPathComponent))")
                    continue
                }

                let fm = FileManager.default
                let importDir = fm.temporaryDirectory
                    .appendingPathComponent("AovModImports", isDirectory: true)
                    .appendingPathComponent(UUID().uuidString, isDirectory: true)
                try? fm.createDirectory(at: importDir, withIntermediateDirectories: true)
                let localCopy = importDir.appendingPathComponent(url.lastPathComponent)
                try? fm.removeItem(at: localCopy)

                let copyOK = Self.copyPickedFile(from: url, to: localCopy, fileManager: fm) { copied, totalBytes, _ in
                    let copiedStr = ByteCountFormatter.string(fromByteCount: copied, countStyle: .file)
                    let totalStr = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
                    Task { @MainActor in
                        self.importProgressText = "\(entryIndex + 1)/\(totalPicked) · \(copiedStr) / \(totalStr)"
                    }
                }
                if copyOK {
                    guard let detectedFmt = Self.detectArchiveFormat(at: localCopy) else {
                        rejectedDetails.append("• \(activeLanguage.text("merge.error.not_valid_zip_entry", url.lastPathComponent))")
                        try? fm.removeItem(at: importDir)
                        continue
                    }
                    do {
                        let resolvedURL: URL
                        if detectedFmt == .zip {
                            resolvedURL = try AovModMergerEngine.unwrapNestedModArchiveIfNeeded(
                                at: localCopy,
                                into: importDir
                            )
                            if resolvedURL != localCopy {
                                try? fm.removeItem(at: localCopy)
                            }
                        } else {
                            resolvedURL = localCopy
                        }
                        let summary = try AovModMergerEngine.shared.inspectModArchive(at: resolvedURL)
                        let hash = Self.sha256Hex(forFileAt: resolvedURL)
                        let finalProtected = srcIsProtected || ModStoreCache.shared.isProtectedFile(at: resolvedURL)
                        newlyInspected.append(PickedItem(summary: summary, sha256: hash, isProtected: finalProtected))
                    } catch {
                        rejectedDetails.append("• \(error.localizedDescription)")
                        try? fm.removeItem(at: importDir)
                    }
                } else {
                    rejectedDetails.append("• \(activeLanguage.text("merge.error.open_source_mod", url.lastPathComponent))")
                    try? fm.removeItem(at: importDir)
                }
            }

            await MainActor.run {
                self.isImportingMods = false
                self.importProgressText = ""
                var addedHashes = Set(self.modContentHashes.values)
                var expectedBatchFormat: AovMergeOutputFormat? = self.selectedMods.first?.sourceFormat
                var feedbackDetails = rejectedDetails
                for item in newlyInspected {
                    if let expected = expectedBatchFormat, item.summary.sourceFormat != expected {
                        Self.cleanupStagedDirectoryIfNeeded(for: item.summary.url)
                        feedbackDetails.append("• \(item.summary.fileName): \(activeLanguage.text("merge.error.mixed_formats"))")
                        continue
                    }
                    let isDuplicate: Bool
                    if let h = item.sha256 {
                        isDuplicate = addedHashes.contains(h)
                    } else {
                        isDuplicate = self.selectedMods.contains(where: {
                            $0.fileName == item.summary.fileName && $0.fileSize == item.summary.fileSize
                        })
                    }

                    if isDuplicate {
                        Self.cleanupStagedDirectoryIfNeeded(for: item.summary.url)
                        feedbackDetails.append("• \(activeLanguage.text("merge.error.duplicate_mod", item.summary.fileName))")
                    } else {
                        if expectedBatchFormat == nil {
                            expectedBatchFormat = item.summary.sourceFormat
                        }
                        self.selectedMods.append(item.summary)
                        if item.isProtected {
                            self.protectedModURLs.insert(item.summary.url)
                        }
                        if let h = item.sha256 {
                            self.modContentHashes[item.summary.url] = h
                            addedHashes.insert(h)
                        }
                    }
                }
                if let firstFmt = self.selectedMods.first?.sourceFormat {
                    self.outputFormat = firstFmt
                }
                if !feedbackDetails.isEmpty {
                    let msg = self.language.text(
                        "merge.alert.invalid_mods_skipped",
                        feedbackDetails.count,
                        feedbackDetails.joined(separator: "\n")
                    )
                    self.errorPresentation = AppErrorPresentation.message(
                        msg,
                        action: "import_merge_mods",
                        endpoint: "local/import"
                    )
                }
            }
        }
    }

    private func executeSmartMerge() {
        let urls = selectedMods.map(\.url)
        guard urls.count >= 2 else { return }
        let selectedFormat = selectedMods.first?.sourceFormat ?? outputFormat
        let capturedPasswords = inputPasswordsByURL
        let trimmedOutPwd = outputPasswordText.trimmingCharacters(in: .whitespacesAndNewlines)
        let outPwd = (selectedFormat == .toto && !trimmedOutPwd.isEmpty) ? trimmedOutPwd : nil
        let batchHasProtectedInput = selectedMods.contains {
            protectedModURLs.contains($0.url) || ModStoreCache.shared.isProtectedURL($0.url)
        }

        let activeLanguage = language
        loadPersistedHistory()
        isMerging = true
        mergeResult = nil
        mergeResultIsProtected = false
        progressStatus = activeLanguage.text("merge.progress.initializing")
        progressValue = 0.02

        Task {
            do {
                let verifiedGateID = try await CatalogLinkGateManager.shared.requireVerifiedGate(
                    action: .mergePlan,
                    featureTitle: activeLanguage.text("catalog.aov.hero.merge"),
                    accentColor: mergeAccent
                )
                let rawRes = try await AovModMergerEngine.shared.mergeModArchives(
                    inputURLs: urls,
                    outputFormat: selectedFormat,
                    totoAuthor: "Totorox",
                    inputPasswordsByURL: capturedPasswords,
                    outputPassword: outPwd,
                    gateID: verifiedGateID
                ) { status, pct in
                    Task { @MainActor in
                        self.progressStatus = status
                        self.progressValue = pct
                    }
                }
                let finalResult: AovMergeResult
                if batchHasProtectedInput,
                   let protectedURL = try? ModStoreCache.shared.moveMergedFileToProtectedVault(from: rawRes.outputZipURL) {
                    finalResult = AovMergeResult(
                        outputZipURL: protectedURL,
                        outputFileSize: rawRes.outputFileSize,
                        resourceVersion: rawRes.resourceVersion,
                        mergedMods: rawRes.mergedMods,
                        totalFilesWritten: rawRes.totalFilesWritten,
                        smartMergedConflicts: rawRes.smartMergedConflicts,
                        logs: rawRes.logs
                    )
                } else {
                    finalResult = rawRes
                }
                await MainActor.run {
                    self.isMerging = false
                    self.mergeResult = finalResult
                    self.mergeResultIsProtected = batchHasProtectedInput
                    TotoroxHaptics.success()
                    let modNames = finalResult.mergedMods.map {
                        URL(fileURLWithPath: $0.fileName).deletingPathExtension().lastPathComponent
                    }
                    let sourceSummary: String
                    if modNames.count <= 2 {
                        sourceSummary = modNames.joined(separator: " + ")
                    } else {
                        let firstTwo = modNames.prefix(2).joined(separator: ", ")
                        sourceSummary = activeLanguage.text("merge.history.sources_more", firstTwo, modNames.count - 2)
                    }
                    let sizeStr = ByteCountFormatter.string(fromByteCount: finalResult.outputFileSize, countStyle: .file)
                    let item = MergeHistoryItem(
                        id: UUID(),
                        sourceSummary: sourceSummary,
                        targetName: finalResult.outputZipURL.lastPathComponent,
                        targetPath: finalResult.outputZipURL.path,
                        resourceVersion: finalResult.resourceVersion,
                        totalFilesWritten: finalResult.totalFilesWritten,
                        smartMergedConflicts: finalResult.smartMergedConflicts,
                        fileSizeText: sizeStr,
                        timestamp: Date(),
                        isProtected: batchHasProtectedInput
                    )
                    self.mergeHistory.insert(item, at: 0)
                    if self.mergeHistory.count > Self.maximumRetainedMerges {
                        let activeResultPath = finalResult.outputZipURL.standardizedFileURL.path
                        let overflow = self.mergeHistory.suffix(from: Self.maximumRetainedMerges)
                        for old in overflow {
                            let oldPath = URL(fileURLWithPath: old.targetPath).standardizedFileURL.path
                            if oldPath != activeResultPath {
                                try? FileManager.default.removeItem(atPath: old.targetPath)
                            }
                        }
                        self.mergeHistory.removeLast(self.mergeHistory.count - Self.maximumRetainedMerges)
                    }
                    self.savePersistedHistory()
                    self.pruneOrphanedMergedFiles()
                }
            } catch {
                await MainActor.run {
                    self.isMerging = false
                    self.errorPresentation = AppErrorPresentation.from(
                        error,
                        action: "merge_files",
                        endpoint: "/api/v1/merge-plan/jobs",
                        context: [
                            "mod_count": "\(urls.count)",
                            "mod_names": self.selectedMods.map(\.fileName).prefix(8).joined(separator: ", ")
                        ]
                    )
                }
            }
        }
    }

    private func loadPersistedHistory() {
        let fm = FileManager.default
        if let data = UserDefaults.standard.data(forKey: Self.historyStorageKey),
           let decoded = try? JSONDecoder().decode([MergeHistoryItem].self, from: data) {
            let valid = Array(decoded.filter { fm.fileExists(atPath: $0.targetPath) }.prefix(Self.maximumRetainedMerges))
            mergeHistory = valid
            if valid != decoded {
                savePersistedHistory()
            }
        } else {
            mergeHistory.removeAll { !fm.fileExists(atPath: $0.targetPath) }
        }
        pruneOrphanedMergedFiles()
    }

    private func savePersistedHistory() {
        if let data = try? JSONEncoder().encode(mergeHistory) {
            UserDefaults.standard.set(data, forKey: Self.historyStorageKey)
        }
    }

    private func clearMergeHistory() {
        let fm = FileManager.default
        let activeResultPath = mergeResult?.outputZipURL.standardizedFileURL.path
        for item in mergeHistory {
            let itemPath = URL(fileURLWithPath: item.targetPath).standardizedFileURL.path
            if itemPath != activeResultPath {
                try? fm.removeItem(atPath: item.targetPath)
            }
        }
        mergeHistory.removeAll()
        savePersistedHistory()
        pruneOrphanedMergedFiles()
    }

    private func pruneOrphanedMergedFiles() {
        let fm = FileManager.default
        let dirs = [
            fm.temporaryDirectory.appendingPathComponent("TotoroxMergedMods", isDirectory: true),
            ModStoreCache.shared.protectedMergedDirectory
        ]
        var retained = Set(mergeHistory.map { URL(fileURLWithPath: $0.targetPath).standardizedFileURL.path })
        if let current = mergeResult?.outputZipURL {
            retained.insert(current.standardizedFileURL.path)
        }
        for dir in dirs {
            guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
            for entry in entries where !retained.contains(entry.standardizedFileURL.path) {
                try? fm.removeItem(at: entry)
            }
        }
    }

    private static func breakableFileName(_ name: String) -> String {
        name
            .replacingOccurrences(of: "_", with: "_\u{200B}")
            .replacingOccurrences(of: "-", with: "-\u{200B}")
            .replacingOccurrences(of: ".", with: ".\u{200B}")
    }
}

// MARK: - Multi-file ZIP Document Picker

private struct MultiZipDocumentPicker: UIViewControllerRepresentable {
    var onPick: ([URL]) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: TotoUTTypes.modMergePickerTypes,
            asCopy: true
        )
        picker.allowsMultipleSelection = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: ([URL]) -> Void

        init(onPick: @escaping ([URL]) -> Void) {
            self.onPick = onPick
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onPick(urls)
        }
    }
}

// MARK: - Share Sheet

private struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
import SwiftUI
import UniformTypeIdentifiers

enum ConverterFormat: String, CaseIterable, Identifiable {
    case zip
    case patch3105 = "3105"
    case toto

    var id: String { rawValue }
    var fileExtension: String { rawValue }

    var label: String {
        switch self {
        case .zip: return ".zip"
        case .patch3105: return ".3105"
        case .toto: return ".toto"
        }
    }

    var badgeKey: String {
        switch self {
        case .zip: return "converter.badge.zip_source"
        case .patch3105: return "converter.badge.3105_source"
        case .toto: return "converter.badge.toto_source"
        }
    }

    var pickPromptKey: String {
        switch self {
        case .zip: return "converter.dropzone.pick_zip"
        case .patch3105: return "converter.dropzone.pick_3105"
        case .toto: return "converter.dropzone.pick_toto"
        }
    }

    var sourceIcon: String {
        switch self {
        case .zip: return "doc.zipper"
        case .patch3105: return "archivebox.fill"
        case .toto: return "checkmark.shield.fill"
        }
    }

    var allowedContentTypes: [UTType] {
        switch self {
        case .zip: return TotoUTTypes.zipPickerTypes
        case .patch3105: return TotoUTTypes.patch3105PickerTypes
        case .toto: return TotoUTTypes.totoPickerTypes
        }
    }
}

enum ConverterTargetFormat: String, CaseIterable, Identifiable {
    case zip
    case patch3105 = "3105"

    var id: String { rawValue }
    var fileExtension: String { rawValue }
    var label: String {
        switch self {
        case .zip: return ".zip"
        case .patch3105: return ".3105"
        }
    }
}

struct ConversionHistoryItem: Identifiable, Codable, Equatable {
    let id: UUID
    let sourceName: String
    let targetName: String
    let targetPath: String
    let timestamp: Date
    let fileSizeText: String
}

private struct ConverterShareURLItem: Identifiable {
    let id = UUID()
    let url: URL
}

struct PatchConverterView: View {
    @Environment(\.appLanguage) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var license = LicenseManager.shared
    @ObservedObject private var themeManager = ThemeManager.shared
    @State private var sourceFormat: ConverterFormat = .zip
    @State private var targetFormat: ConverterTargetFormat = .patch3105
    @State private var selectedSourceURL: URL? = nil
    @State private var sourceFileSizeText: String = ""
    @State private var sourceMetadataSummary: String? = nil
    @State private var isSourceValid: Bool = false
    @State private var isSourcePasswordProtected: Bool = false
    @State private var inspectGeneration: UUID = UUID()
    @State private var sourcePasswordText: String = ""
    @State private var showSourcePassword: Bool = false

    // Output customization
    @State private var outputFileNameText: String = ""
    @State private var outputPasswordText: String = ""
    @State private var showOutputPassword: Bool = false

    // Processing state
    @State private var isConverting: Bool = false
    @State private var isCancellingConversion: Bool = false
    @State private var conversionProgressText: String = ""
    @State private var conversionProgressFraction: Double? = nil
    @State private var conversionTask: Task<Void, Never>? = nil
    @State private var errorPresentation: AppErrorPresentation? = nil
    @State private var convertedFileURL: URL? = nil
    @State private var convertedFileSizeText: String = ""
    @Namespace private var sourcePillNamespace
    @Namespace private var targetPillNamespace

    // UI sheets
    @State private var showFilePicker: Bool = false
    @State private var showTotoUnlockSheet: Bool = false
    @State private var activeShareItem: ConverterShareURLItem? = nil

    // History
    @State private var history: [ConversionHistoryItem] = []

    /// Converted outputs live in the temp folder. Keep only a small window so the folder cannot
    /// grow without bound while the history entries that reference them stay usable.
    private static let maximumRetainedConversions = 10
    private static let historyStorageKey = "totorox.patch.history.v1"

    var body: some View {
        GeometryReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 18) {
                    // Header description
                    Text(language.text("converter.header.title"))
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .multilineTextAlignment(.center)

                    if license.isFeatureUnlocked(sourceFormat == .toto ? "toto_converter" : "patch_converter") {
                        FeatureActiveStatusBanner(
                            featureKey: sourceFormat == .toto ? "toto_converter" : "patch_converter"
                        )
                    }

                    // Source ➔ Target Format Switcher (.zip ⇄ .3105, và .toto ➔ .zip / .3105)
                    VStack(spacing: 10) {
                        HStack(spacing: 8) {
                            Text(language.text("converter.label.source_format"))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(TotoroxTheme.textSecondary)
                                .frame(width: 68, alignment: .leading)

                            ForEach(ConverterFormat.allCases) { fmt in
                                let isSelected = (sourceFormat == fmt)
                                let totoUnlocked = license.isFeatureUnlocked("toto_converter")
                                Button {
                                    TotoroxHaptics.lightTap()
                                    if fmt == .toto && !totoUnlocked {
                                        showTotoUnlockSheet = true
                                        return
                                    }
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84)) {
                                        if sourceFormat != fmt {
                                            sourceFormat = fmt
                                            switch fmt {
                                            case .zip:
                                                targetFormat = .patch3105
                                            case .patch3105:
                                                targetFormat = .zip
                                            case .toto:
                                                break
                                            }
                                            inspectGeneration = UUID()
                                            selectedSourceURL = nil
                                            sourceMetadataSummary = nil
                                            isSourceValid = false
                                            isSourcePasswordProtected = false
                                            sourcePasswordText = ""
                                            outputFileNameText = ""
                                            outputPasswordText = ""
                                            convertedFileURL = nil
                                            errorPresentation = nil
                                        }
                                    }
                                } label: {
                                    Group {
                                        if fmt == .toto {
                                            DynamicGoldTotoPill(
                                                label: fmt.label,
                                                isSelected: isSelected,
                                                isLocked: !totoUnlocked
                                            )
                                        } else {
                                            Text(fmt.label)
                                                .font(.system(size: 13, weight: isSelected ? .bold : .medium, design: .monospaced))
                                                .foregroundColor(isSelected ? .white : TotoroxTheme.textSecondary)
                                                .frame(maxWidth: .infinity)
                                                .padding(.vertical, 8)
                                                .background {
                                                    if isSelected {
                                                        Capsule()
                                                            .fill(TotoroxTheme.mintAccent)
                                                            .matchedGeometryEffect(id: "converterSourcePill", in: sourcePillNamespace)
                                                    } else {
                                                        Capsule()
                                                            .fill(TotoroxTheme.searchBackground)
                                                    }
                                                }
                                        }
                                    }
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(TotoroxPressScaleStyle())
                                .accessibilityAddTraits(isSelected ? .isSelected : [])
                            }
                        }

                        HStack(spacing: 8) {
                            Text(language.text("converter.label.target_format"))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(TotoroxTheme.textSecondary)
                                .frame(width: 68, alignment: .leading)

                            ForEach(ConverterTargetFormat.allCases) { fmt in
                                let isSelected = (targetFormat == fmt)
                                Button {
                                    TotoroxHaptics.lightTap()
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84)) {
                                        if sourceFormat == .toto {
                                            targetFormat = fmt
                                        } else if (sourceFormat == .zip && fmt == .zip) || (sourceFormat == .patch3105 && fmt == .patch3105) {
                                            sourceFormat = (fmt == .zip) ? .patch3105 : .zip
                                            targetFormat = fmt
                                            inspectGeneration = UUID()
                                            selectedSourceURL = nil
                                            sourceMetadataSummary = nil
                                            isSourceValid = false
                                            isSourcePasswordProtected = false
                                            sourcePasswordText = ""
                                            outputFileNameText = ""
                                        } else {
                                            targetFormat = fmt
                                        }
                                        outputPasswordText = ""
                                        convertedFileURL = nil
                                        errorPresentation = nil
                                    }
                                } label: {
                                    Text(fmt.label)
                                        .font(.system(size: 13, weight: isSelected ? .bold : .medium, design: .monospaced))
                                        .foregroundColor(isSelected ? .white : TotoroxTheme.textSecondary)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                        .background {
                                            if isSelected {
                                                Capsule()
                                                    .fill(TotoroxTheme.mintAccent)
                                                    .matchedGeometryEffect(id: "converterTargetPill", in: targetPillNamespace)
                                            } else {
                                                Capsule()
                                                    .fill(TotoroxTheme.searchBackground)
                                            }
                                        }
                                        .frame(minHeight: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(TotoroxPressScaleStyle())
                                .accessibilityAddTraits(isSelected ? .isSelected : [])
                            }
                        }
                    }
                    .totoroxCard(cornerRadius: 16, padding: 12)

                    // Dropzone / File Picker Card
                    if let source = selectedSourceURL {
                        VStack(spacing: 12) {
                            HStack(spacing: 14) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(TotoroxTheme.mintAccent.opacity(0.12))
                                        .frame(width: 48, height: 48)
                                    Image(systemName: sourceFormat.sourceIcon)
                                        .font(.system(size: 22))
                                        .foregroundStyle(TotoroxTheme.mintAccent)
                                }

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(source.lastPathComponent)
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundStyle(TotoroxTheme.textPrimary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)

                                    HStack(spacing: 8) {
                                        Text(sourceFileSizeText)
                                            .font(.system(size: 12, design: .monospaced))
                                            .foregroundStyle(TotoroxTheme.textSecondary)
                                            .lineLimit(1)
                                            .fixedSize(horizontal: true, vertical: false)

                                        TotoroxBadge(
                                            title: language.text(sourceFormat.badgeKey),
                                            isAccent: true
                                        )
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)

                                Button(language.text("converter.button.change_file")) {
                                    showFilePicker = true
                                }
                                .buttonStyle(TotoroxPressScaleStyle())
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(TotoroxTheme.mintAccent)
                                .fixedSize(horizontal: true, vertical: false)
                            }

                            if let summary = sourceMetadataSummary {
                                Divider()
                                let summaryIcon: String = isSourceValid
                                    ? "info.circle"
                                    : (isSourcePasswordProtected ? "lock.circle" : "exclamationmark.triangle.fill")
                                let summaryColor: Color = isSourceValid
                                    ? TotoroxTheme.mintAccent
                                    : (isSourcePasswordProtected ? Color.orange : Color.red)
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: summaryIcon)
                                        .foregroundStyle(summaryColor)
                                    Text(summary)
                                        .font(.system(size: 12))
                                        .foregroundStyle(isSourceValid || isSourcePasswordProtected ? TotoroxTheme.textSecondary : Color.red)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 0)
                                }
                            }
                        }
                        .totoroxCard()
                    } else {
                        // Empty Dropzone
                        Button {
                            TotoroxHaptics.lightTap()
                            showFilePicker = true
                        } label: {
                            VStack(spacing: 12) {
                                ZStack {
                                    Circle()
                                        .fill(TotoroxTheme.searchBackground)
                                        .frame(width: 60, height: 60)
                                    Image(systemName: "arrow.down.doc.fill")
                                        .font(.system(size: 26))
                                        .foregroundStyle(TotoroxTheme.mintAccent)
                                }

                                Text(language.text(sourceFormat.pickPromptKey))
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(TotoroxTheme.textPrimary)
                                    .multilineTextAlignment(.center)

                                Text(language.text("converter.dropzone.subtitle"))
                                    .font(.system(size: 12))
                                    .foregroundStyle(TotoroxTheme.textSecondary)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 28)
                            .background(TotoroxTheme.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(TotoroxTheme.mintAccent.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, dash: [6]))
                            )
                            .shadow(color: TotoroxTheme.shadowColor, radius: 8, x: 0, y: 3)
                        }
                        .buttonStyle(TotoroxPressScaleStyle(scale: 0.985))
                    }

                    // Source Unlock Password Field (only shown when input file is password-protected)
                    if isSourcePasswordProtected {
                        let trimmedSourcePwd = sourcePasswordText.trimmingCharacters(in: .whitespacesAndNewlines)
                        let needsRequiredPassword = trimmedSourcePwd.isEmpty
                        let srcPwdPrompt = language.text(
                            sourceFormat == .patch3105
                                ? "converter.placeholder.source_password_3105"
                                : (sourceFormat == .toto
                                    ? "converter.placeholder.source_password_toto"
                                    : "converter.placeholder.source_password_zip")
                        )
                        VStack(alignment: .leading, spacing: 8) {
                            Text(language.text("converter.section.source_password"))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(TotoroxTheme.textPrimary)

                            HStack(spacing: 8) {
                                Image(systemName: "lock.shield.fill")
                                    .foregroundStyle(needsRequiredPassword ? Color.orange : TotoroxTheme.mintAccent)

                                Group {
                                    if showSourcePassword {
                                        TextField(
                                            "",
                                            text: $sourcePasswordText,
                                            prompt: Text(srcPwdPrompt).foregroundColor(TotoroxTheme.textSecondary)
                                        )
                                    } else {
                                        SecureField(
                                            "",
                                            text: $sourcePasswordText,
                                            prompt: Text(srcPwdPrompt).foregroundColor(TotoroxTheme.textSecondary)
                                        )
                                    }
                                }
                                .font(.system(size: 14))
                                .foregroundStyle(TotoroxTheme.textPrimary)
                                .tint(TotoroxTheme.mintAccent)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled(true)
                                .onSubmit {
                                    if let source = selectedSourceURL {
                                        inspectSourceFile(source, keepCustomInputs: true)
                                    }
                                }

                                if needsRequiredPassword {
                                    Text(language.text("converter.badge.required"))
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundColor(.orange)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Color.orange.opacity(0.14))
                                        .clipShape(Capsule())
                                } else if let source = selectedSourceURL {
                                    Button(language.text("converter.button.unlock_preview")) {
                                        inspectSourceFile(source, keepCustomInputs: true)
                                    }
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(TotoroxTheme.mintAccent)
                                    .buttonStyle(TotoroxPressScaleStyle())
                                }

                                Button {
                                    showSourcePassword.toggle()
                                } label: {
                                    Image(systemName: showSourcePassword ? "eye.slash.fill" : "eye.fill")
                                        .font(.system(size: 14))
                                        .foregroundStyle(TotoroxTheme.textSecondary)
                                }
                                .buttonStyle(TotoroxPressScaleStyle())
                            }
                            .padding(.horizontal, 14)
                            .frame(height: 44)
                            .background(TotoroxTheme.searchBackground)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(needsRequiredPassword ? Color.orange.opacity(0.75) : Color.clear, lineWidth: 1.2)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .totoroxCard()
                    }

                    // Output Customization Card (Filename + Output Password)
                    let canCustomizeAndConvert = isSourceValid
                        || (isSourcePasswordProtected && !sourcePasswordText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if selectedSourceURL != nil && canCustomizeAndConvert {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack(spacing: 8) {
                                Image(systemName: "slider.horizontal.3")
                                    .foregroundStyle(TotoroxTheme.mintAccent)
                                Text(language.text("converter.section.output_config"))
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(TotoroxTheme.textPrimary)
                            }

                            // Output File Name
                            VStack(alignment: .leading, spacing: 6) {
                                Text(language.text("converter.label.output_filename"))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(TotoroxTheme.textSecondary)

                                HStack(spacing: 8) {
                                    Image(systemName: "doc.text.fill")
                                        .font(.system(size: 14))
                                        .foregroundStyle(TotoroxTheme.mintAccent)

                                    TextField(
                                        "",
                                        text: $outputFileNameText,
                                        prompt: Text(language.text("converter.placeholder.output_filename"))
                                            .foregroundColor(TotoroxTheme.textSecondary)
                                    )
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(TotoroxTheme.textPrimary)
                                    .tint(TotoroxTheme.mintAccent)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled(true)

                                    if !outputFileNameText.isEmpty {
                                        Button {
                                            outputFileNameText = ""
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.system(size: 14))
                                                .foregroundStyle(TotoroxTheme.textSecondary)
                                        }
                                        .buttonStyle(TotoroxPressScaleStyle())
                                    }

                                    Text(".\(targetFormat.fileExtension)")
                                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                                        .foregroundStyle(TotoroxTheme.mintAccent)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(TotoroxTheme.mintAccent.opacity(0.12))
                                        .clipShape(RoundedRectangle(cornerRadius: 7))
                                }
                                .padding(.horizontal, 12)
                                .frame(height: 44)
                                .background(TotoroxTheme.searchBackground)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                            }

                            let outPwdPrompt = language.text(
                                targetFormat == .patch3105
                                    ? "converter.placeholder.output_password_3105"
                                    : "converter.placeholder.output_password_zip"
                            )
                            VStack(alignment: .leading, spacing: 6) {
                                Text(language.text("converter.label.output_password"))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(TotoroxTheme.textSecondary)

                                HStack(spacing: 8) {
                                    Image(systemName: outputPasswordText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "lock.open.fill" : "lock.fill")
                                        .font(.system(size: 14))
                                        .foregroundStyle(TotoroxTheme.textSecondary)

                                    Group {
                                        if showOutputPassword {
                                            TextField(
                                                "",
                                                text: $outputPasswordText,
                                                prompt: Text(outPwdPrompt).foregroundColor(TotoroxTheme.textSecondary)
                                            )
                                        } else {
                                            SecureField(
                                                "",
                                                text: $outputPasswordText,
                                                prompt: Text(outPwdPrompt).foregroundColor(TotoroxTheme.textSecondary)
                                            )
                                        }
                                    }
                                    .font(.system(size: 14))
                                    .foregroundStyle(TotoroxTheme.textPrimary)
                                    .tint(TotoroxTheme.mintAccent)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled(true)

                                    Button {
                                        showOutputPassword.toggle()
                                    } label: {
                                        Image(systemName: showOutputPassword ? "eye.slash.fill" : "eye.fill")
                                            .font(.system(size: 14))
                                            .foregroundStyle(TotoroxTheme.textSecondary)
                                    }
                                    .buttonStyle(TotoroxPressScaleStyle())
                                }
                                .padding(.horizontal, 12)
                                .frame(height: 44)
                                .background(TotoroxTheme.searchBackground)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                            }
                        }
                        .totoroxCard()
                    }

                    // Live Conversion Progress & Cancel Banner
                    if isConverting {
                        TotoroxProgressCard(
                            title: language.text("converter.button.start"),
                            detailText: conversionProgressText,
                            fraction: conversionProgressFraction,
                            isCancelling: isCancellingConversion,
                            onCancel: {
                                isCancellingConversion = true
                                conversionTask?.cancel()
                            }
                        )
                    }

                    // Convert Button (or Paid Feature Unlock Gate)
                    if !license.isFeatureUnlocked("patch_converter") {
                        FeatureUnlockGateView(
                            featureKey: "patch_converter",
                            fallbackTitle: language.text("converter.header.title"),
                            fallbackDescription: "",
                            accentColor: TotoroxTheme.mintAccent
                        )
                    } else {
                        TotoroxPrimaryButton(
                            title: language.text("converter.button.start"),
                            icon: "arrow.triangle.2.circlepath",
                            isLoading: isConverting,
                            isEnabled: selectedSourceURL != nil && canCustomizeAndConvert && !isConverting
                        ) {
                            performConversion()
                        }
                    }

                    // Converted Result Banner
                    if let converted = convertedFileURL {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack(spacing: 12) {
                                ZStack {
                                    Circle()
                                        .fill(TotoroxTheme.mintAccent.opacity(0.15))
                                        .frame(width: 44, height: 44)
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 22))
                                        .foregroundStyle(TotoroxTheme.mintAccent)
                                }

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(language.text("converter.result.success"))
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundStyle(TotoroxTheme.textPrimary)

                                    Text("\(converted.lastPathComponent) (\(convertedFileSizeText))")
                                        .font(.system(size: 12, design: .monospaced))
                                        .foregroundStyle(TotoroxTheme.textSecondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }

                            Button {
                                activeShareItem = ConverterShareURLItem(url: converted)
                            } label: {
                                HStack {
                                    Image(systemName: "square.and.arrow.up")
                                    Text(language.text("converter.button.share_output"))
                                        .fontWeight(.bold)
                                }
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                                .background(TotoroxTheme.mintAccent)
                                .foregroundColor(.white)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(TotoroxPressScaleStyle())
                        }
                        .totoroxCard()
                    }

                    // Recent History
                    if !history.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text(language.text("converter.history.title"))
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(TotoroxTheme.textPrimary)

                                Spacer()

                                Button(language.text("merge.history.clear")) {
                                    TotoroxHaptics.lightTap()
                                    clearHistory()
                                }
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.red.opacity(0.85))
                                .buttonStyle(TotoroxPressScaleStyle())
                            }

                            VStack(spacing: 8) {
                                ForEach(history) { item in
                                    HStack(alignment: .center, spacing: 10) {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(Self.breakableFileName(item.targetName))
                                                .font(.system(size: 14, weight: .bold, design: .rounded))
                                                .foregroundStyle(TotoroxTheme.textPrimary)
                                                .lineLimit(2)
                                                .truncationMode(.middle)
                                                .minimumScaleFactor(0.88)
                                                .multilineTextAlignment(.leading)
                                                .fixedSize(horizontal: false, vertical: true)

                                            Text(item.sourceName)
                                                .font(.system(size: 12, weight: .medium))
                                                .foregroundStyle(TotoroxTheme.textSecondary)
                                                .lineLimit(1)
                                                .truncationMode(.middle)

                                            Text(item.fileSizeText)
                                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                                .foregroundStyle(TotoroxTheme.mintAccent)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 2.5)
                                                .background(TotoroxTheme.mintAccent.opacity(0.11))
                                                .clipShape(Capsule())
                                                .padding(.top, 1)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)

                                        HStack(spacing: 8) {
                                            Button {
                                                let target = URL(fileURLWithPath: item.targetPath)
                                                if FileManager.default.fileExists(atPath: target.path) {
                                                    activeShareItem = ConverterShareURLItem(url: target)
                                                } else {
                                                    loadPersistedHistory()
                                                }
                                            } label: {
                                                Image(systemName: "square.and.arrow.up")
                                                    .font(.system(size: 14, weight: .semibold))
                                                    .foregroundStyle(TotoroxTheme.mintAccent)
                                                    .padding(8)
                                                    .background(TotoroxTheme.mintAccent.opacity(0.12))
                                                    .clipShape(Circle())
                                            }
                                            .buttonStyle(TotoroxPressScaleStyle())

                                            Button {
                                                TotoroxHaptics.lightTap()
                                                deleteHistoryItem(item)
                                            } label: {
                                                Image(systemName: "trash")
                                                    .font(.system(size: 13.5, weight: .semibold))
                                                    .foregroundStyle(Color.red.opacity(0.85))
                                                    .padding(8)
                                                    .background(Color.red.opacity(0.12))
                                                    .clipShape(Circle())
                                            }
                                            .buttonStyle(TotoroxPressScaleStyle())
                                            .accessibilityLabel(language.text("folders.action_delete"))
                                        }
                                    }
                                    .totoroxCard(cornerRadius: 14, padding: 12)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 28)
                .frame(width: proxy.size.width > 0 ? proxy.size.width : nil)
            }
            .scrollDismissesKeyboard(.interactively)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(TotoroxTheme.tabCanvasBackground)
        .onAppear {
            loadPersistedHistory()
            Task { await license.refreshFeatures() }
        }
        .sheet(isPresented: $showFilePicker) {
            DocumentPickerWrapper(
                allowedContentTypes: sourceFormat.allowedContentTypes
            ) { picked in
                inspectSourceFile(picked, keepCustomInputs: false)
            }
            .preferredColorScheme(themeManager.mode.colorScheme)
            .totoroxSheetChrome()
        }
        .sheet(isPresented: $showTotoUnlockSheet) {
            NavigationStack {
                ScrollView {
                    FeatureUnlockGateView(
                        featureKey: "toto_converter",
                        fallbackTitle: language.text("converter.toto_unlock.title"),
                        fallbackDescription: language.text("converter.toto_unlock.desc"),
                        accentColor: Color(red: 0.90, green: 0.65, blue: 0.14)
                    )
                    .padding(16)
                }
                .scrollDismissesKeyboard(.interactively)
                .background(TotoroxTheme.tabCanvasBackground.ignoresSafeArea())
                .navigationTitle(language.text("converter.toto_unlock.title"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button(language.text("common.done")) {
                            showTotoUnlockSheet = false
                        }
                    }
                }
            }
            .onChange(of: license.unlockedFeaturesKey) { _ in
                if license.isFeatureUnlocked("toto_converter") && showTotoUnlockSheet {
                    showTotoUnlockSheet = false
                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84)) {
                        sourceFormat = .toto
                        inspectGeneration = UUID()
                        selectedSourceURL = nil
                        sourceMetadataSummary = nil
                        isSourceValid = false
                        isSourcePasswordProtected = false
                        sourcePasswordText = ""
                        outputFileNameText = ""
                        outputPasswordText = ""
                        convertedFileURL = nil
                    }
                }
            }
            .preferredColorScheme(themeManager.mode.colorScheme)
            .totoroxSheetChrome()
        }
        .sheet(item: $activeShareItem) { item in
            ActivityViewControllerWrapper(activityItems: [item.url])
                .preferredColorScheme(themeManager.mode.colorScheme)
        }
        .totoroxErrorPopup(error: $errorPresentation)
    }

    private static func sanitizedOutputStem(from rawText: String, fallback: String) -> String {
        var stem = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        for ext in [".3105", ".zip", ".ZIP", ".toto", ".TOTO"] where stem.hasSuffix(ext) {
            stem = String(stem.dropLast(ext.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let invalidChars = CharacterSet(charactersIn: "/\\:*?\"<>|\0")
        stem = stem.components(separatedBy: invalidChars).joined(separator: "_")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        if stem.isEmpty || stem == "." || stem == ".." {
            return fallback.isEmpty ? "ConvertedPatch" : fallback
        }
        return stem
    }

    private func inspectSourceFile(_ url: URL, keepCustomInputs: Bool) {
        let initialStem = Self.sanitizedOutputStem(
            from: url.deletingPathExtension().lastPathComponent,
            fallback: "ConvertedPatch"
        )
        let inspectionToken = UUID()
        inspectGeneration = inspectionToken
        selectedSourceURL = url
        convertedFileURL = nil
        errorPresentation = nil
        isSourceValid = false
        if !keepCustomInputs {
            isSourcePasswordProtected = false
            sourcePasswordText = ""
            outputPasswordText = ""
            outputFileNameText = initialStem
        }

        let currentSourceFormat = sourceFormat
        let trimmedSourcePwd = keepCustomInputs
            ? sourcePasswordText.trimmingCharacters(in: .whitespacesAndNewlines)
            : ""
        let currentSourcePassword = trimmedSourcePwd.isEmpty ? nil : trimmedSourcePwd
        let activeLanguage = language

        Task.detached(priority: .userInitiated) {
            let hasScope = url.startAccessingSecurityScopedResource()
            defer {
                if hasScope { url.stopAccessingSecurityScopedResource() }
            }

            let fm = FileManager.default
            let attrs = (try? fm.attributesOfItem(atPath: url.path)) ?? [:]
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            let sizeStr = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)

            if ModStoreCache.shared.isProtectedFile(at: url) {
                await MainActor.run {
                    guard self.inspectGeneration == inspectionToken,
                          self.selectedSourceURL == url,
                          self.sourceFormat == currentSourceFormat else { return }
                    self.sourceFileSizeText = sizeStr
                    self.sourceMetadataSummary = activeLanguage.text("converter.error.protected_no_convert")
                    self.isSourceValid = false
                    self.isSourcePasswordProtected = false
                }
                return
            }

            var detectedProtected = false
            var detectedValid = false
            var suggestedStem: String? = nil
            var detectedAuthor: String? = nil
            let summary: String
            switch currentSourceFormat {
            case .zip:
                if PatchPackageLimits.exceedsExpandedLimit(size) {
                    summary = activeLanguage.text("converter.summary.zip_too_large")
                } else {
                    do {
                        let zipInfo = try PatchZipConverter.shared.inspectZipMetadata(at: url, password: currentSourcePassword)
                        if let name = zipInfo.suggestedName, !name.isEmpty {
                            suggestedStem = Self.sanitizedOutputStem(from: name, fallback: initialStem)
                        }
                        if zipInfo.entryCount == 0 {
                            summary = activeLanguage.text("converter.summary.zip_empty")
                        } else if zipInfo.hasUnsupportedCompression {
                            summary = activeLanguage.text("converter.summary.zip_unsupported_compression")
                        } else if !zipInfo.isValidPatchOrModArchive {
                            summary = activeLanguage.text("converter.summary.zip_unrecognized_structure")
                        } else if zipInfo.isPasswordProtected && currentSourcePassword == nil {
                            detectedProtected = true
                            summary = activeLanguage.text("converter.summary.zip_protected", zipInfo.entryCount)
                        } else if zipInfo.isPasswordProtected && !zipInfo.isUnlocked {
                            detectedProtected = true
                            summary = activeLanguage.text("converter.summary.zip_wrong_unlock_preview")
                        } else {
                            detectedProtected = zipInfo.isPasswordProtected
                            detectedValid = true
                            let detectedTarget = zipInfo.detectedTarget ?? "com.garena.game.kgvn"
                            summary = activeLanguage.text("converter.summary.zip_valid", zipInfo.entryCount, detectedTarget)
                        }
                    } catch {
                        summary = activeLanguage.text("converter.summary.zip_invalid", error.localizedDescription)
                    }
                }
            case .patch3105:
                if PatchPackageLimits.exceedsExpandedLimit(size) {
                    summary = activeLanguage.text("converter.summary.3105_too_large")
                } else if let pkgSummary = try? await PatchZipConverter.shared.inspect(patchURL: url) {
                    detectedProtected = pkgSummary.isPasswordProtected
                    if pkgSummary.isPasswordProtected && currentSourcePassword == nil {
                        summary = activeLanguage.text("converter.summary.3105_protected", pkgSummary.schemaVersion)
                    } else if let project = PatchZipConverter.shared.inspectProjectMetadataLocally(
                        patchURL: url,
                        password: currentSourcePassword
                    ) {
                        detectedValid = true
                        if !project.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            suggestedStem = Self.sanitizedOutputStem(from: project.name, fallback: initialStem)
                        }
                        if !project.author.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            detectedAuthor = project.author
                        }
                        summary = activeLanguage.text(
                            "converter.summary.3105_project",
                            project.name,
                            project.author,
                            project.rules.count,
                            project.bundleIdentifiers.joined(separator: ", ")
                        )
                    } else if pkgSummary.isPasswordProtected {
                        summary = activeLanguage.text("converter.summary.3105_protected_retry", pkgSummary.schemaVersion)
                    } else {
                        detectedValid = true
                        summary = activeLanguage.text("converter.summary.3105_valid", pkgSummary.schemaVersion)
                    }
                } else {
                    summary = activeLanguage.text("converter.summary.3105_invalid_header")
                }
            case .toto:
                do {
                    let reader = try TotoReader.open(url: url)
                    defer { reader.close() }
                    let manifest = reader.manifest
                    let fileCount = reader.entries.filter { $0.op == .put }.count
                    let trustLabel = activeLanguage.text(reader.trusted ? "converter.summary.toto_signed" : "converter.summary.toto_unsigned")
                    let requiresPwd = reader.header.isEncrypted && manifest.security.requiresPassword
                    detectedProtected = requiresPwd
                    detectedValid = !reader.header.isEncrypted || manifest.security.isHybridServerWrapped
                    if !manifest.meta.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        suggestedStem = Self.sanitizedOutputStem(from: manifest.meta.name, fallback: initialStem)
                    }
                    summary = activeLanguage.text(
                        "converter.summary.toto_valid",
                        manifest.meta.name,
                        "Totorox",
                        fileCount,
                        trustLabel,
                        manifest.target.bundleIDs.joined(separator: ", ")
                    )
                } catch {
                    summary = activeLanguage.text("converter.summary.toto_invalid", error.localizedDescription)
                }
            }

            await MainActor.run {
                guard self.inspectGeneration == inspectionToken,
                      self.selectedSourceURL == url,
                      self.sourceFormat == currentSourceFormat else { return }
                self.sourceFileSizeText = sizeStr
                self.sourceMetadataSummary = summary
                self.isSourceValid = detectedValid
                self.isSourcePasswordProtected = detectedProtected
                if let suggested = suggestedStem, !suggested.isEmpty,
                   (!keepCustomInputs || self.outputFileNameText == initialStem) {
                    self.outputFileNameText = suggested
                }
            }
        }
    }

    private func performConversion() {
        guard let source = selectedSourceURL else { return }
        let srcFormat = sourceFormat
        let dstFormat = targetFormat
        guard srcFormat.rawValue != dstFormat.rawValue else { return }
        let trimmedSourcePwd = sourcePasswordText.trimmingCharacters(in: .whitespacesAndNewlines)
        let sourcePassword = trimmedSourcePwd.isEmpty ? nil : trimmedSourcePwd
        guard isSourceValid || (isSourcePasswordProtected && sourcePassword != nil) else {
            errorPresentation = AppErrorPresentation.message(
                language.text("converter.error.invalid_source_file"),
                action: "patch_convert",
                endpoint: "local/converter"
            )
            return
        }
        if ModStoreCache.shared.isProtectedFile(at: source) {
            errorPresentation = AppErrorPresentation.message(
                language.text("converter.error.protected_no_convert"),
                action: "patch_convert",
                endpoint: "local/converter"
            )
            return
        }
        if srcFormat == .toto && !license.isFeatureUnlocked("toto_converter") {
            showTotoUnlockSheet = true
            return
        }
        if isSourcePasswordProtected && sourcePassword == nil {
            errorPresentation = AppErrorPresentation.message(
                language.text(
                    srcFormat == .patch3105
                        ? "converter.error.source_password_required_3105"
                        : (srcFormat == .toto
                            ? "converter.error.source_password_required_toto"
                            : "converter.error.source_password_required_zip")
                ),
                action: "patch_convert",
                endpoint: "local/converter"
            )
            return
        }

        let trimmedOutputPwd = outputPasswordText.trimmingCharacters(in: .whitespacesAndNewlines)
        let outputPassword = trimmedOutputPwd.isEmpty ? nil : trimmedOutputPwd
        let fallbackStem = Self.sanitizedOutputStem(
            from: source.deletingPathExtension().lastPathComponent,
            fallback: "ConvertedPatch"
        )
        let outputStem = Self.sanitizedOutputStem(from: outputFileNameText, fallback: fallbackStem)

        isConverting = true
        isCancellingConversion = false
        conversionProgressText = source.lastPathComponent
        conversionProgressFraction = nil
        errorPresentation = nil
        convertedFileURL = nil

        history.removeAll { !FileManager.default.fileExists(atPath: $0.targetPath) }
        let retainedPaths = Set(history.map { URL(fileURLWithPath: $0.targetPath).standardizedFileURL.path })

        let worker = Task.detached(priority: .userInitiated) {
            let converter = PatchZipConverter()
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("ConvertedPatches", isDirectory: true)
            try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

            // Prune outputs that no history entry points at anymore.
            if let existingItems = try? FileManager.default.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil) {
                for item in existingItems where !retainedPaths.contains(item.standardizedFileURL.path) {
                    try? FileManager.default.removeItem(at: item)
                }
            }

            let outURL = AovModMergerEngine.uniqueOutputURL(
                in: tempDir,
                preferredName: "\(outputStem).\(dstFormat.fileExtension)"
            )

            do {
                let onProgress: @Sendable (String, Double) -> Void = { stage, frac in
                    Task { @MainActor in
                        self.conversionProgressText = stage
                        self.conversionProgressFraction = frac >= 0 ? frac : nil
                    }
                }
                switch (srcFormat, dstFormat) {
                case (.zip, .patch3105):
                    try await converter.convertZipToPatch(
                        zipURL: source,
                        destinationPatchURL: outURL,
                        password: outputPassword,
                        sourcePassword: sourcePassword,
                        customProjectName: outputStem,
                        progressHandler: onProgress
                    )
                case (.patch3105, .zip):
                    try await converter.convertPatchToZip(
                        patchURL: source,
                        destinationZipURL: outURL,
                        password: sourcePassword,
                        outputPassword: outputPassword,
                        progressHandler: onProgress
                    )
                case (.toto, .zip):
                    try await converter.convertTotoToZip(
                        totoURL: source,
                        destinationZipURL: outURL,
                        sourcePassword: sourcePassword,
                        outputPassword: outputPassword,
                        progressHandler: onProgress
                    )
                case (.toto, .patch3105):
                    try await converter.convertTotoToPatch(
                        totoURL: source,
                        destinationPatchURL: outURL,
                        sourcePassword: sourcePassword,
                        password: outputPassword,
                        customProjectName: outputStem,
                        progressHandler: onProgress
                    )
                case (.zip, .zip), (.patch3105, .patch3105):
                    break
                }
                let attrs = try FileManager.default.attributesOfItem(atPath: outURL.path)
                let outSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
                let sizeStr = ByteCountFormatter.string(fromByteCount: outSize, countStyle: .file)

                await MainActor.run {
                    self.convertedFileURL = outURL
                    self.convertedFileSizeText = sizeStr
                    self.isConverting = false
                    self.isCancellingConversion = false
                    self.conversionTask = nil
                    TotoroxHaptics.success()
                    self.history.insert(ConversionHistoryItem(
                        id: UUID(),
                        sourceName: source.lastPathComponent,
                        targetName: outURL.lastPathComponent,
                        targetPath: outURL.path,
                        timestamp: Date(),
                        fileSizeText: sizeStr
                    ), at: 0)
                    if self.history.count > Self.maximumRetainedConversions {
                        let overflow = self.history.suffix(from: Self.maximumRetainedConversions)
                        for old in overflow {
                            try? FileManager.default.removeItem(atPath: old.targetPath)
                        }
                        self.history.removeLast(self.history.count - Self.maximumRetainedConversions)
                    }
                    self.savePersistedHistory()
                }
            } catch is CancellationError {
                try? FileManager.default.removeItem(at: outURL)
                await MainActor.run {
                    self.isConverting = false
                    self.isCancellingConversion = false
                    self.conversionTask = nil
                }
            } catch {
                try? FileManager.default.removeItem(at: outURL)
                await MainActor.run {
                    self.errorPresentation = AppErrorPresentation.from(
                        error,
                        action: "patch_convert",
                        endpoint: "local/converter",
                        context: [
                            "direction": "\(srcFormat.rawValue)_to_\(dstFormat.rawValue)",
                            "file": source.lastPathComponent
                        ]
                    )
                    self.isConverting = false
                    self.isCancellingConversion = false
                    self.conversionTask = nil
                }
            }
        }
        conversionTask = worker
    }

    private func loadPersistedHistory() {
        let fm = FileManager.default
        if let data = UserDefaults.standard.data(forKey: Self.historyStorageKey),
           let decoded = try? JSONDecoder().decode([ConversionHistoryItem].self, from: data) {
            let valid = Array(decoded.filter { fm.fileExists(atPath: $0.targetPath) }.prefix(Self.maximumRetainedConversions))
            history = valid
            if valid != decoded {
                savePersistedHistory()
            }
        } else {
            history.removeAll { !fm.fileExists(atPath: $0.targetPath) }
        }
    }

    private func savePersistedHistory() {
        if let data = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(data, forKey: Self.historyStorageKey)
        }
    }

    private func deleteHistoryItem(_ item: ConversionHistoryItem) {
        let itemPath = URL(fileURLWithPath: item.targetPath).standardizedFileURL.path
        history.removeAll { $0.id == item.id }
        if convertedFileURL?.standardizedFileURL.path == itemPath {
            convertedFileURL = nil
            convertedFileSizeText = ""
        }
        let stillReferenced = history.contains {
            URL(fileURLWithPath: $0.targetPath).standardizedFileURL.path == itemPath
        }
        if !stillReferenced {
            try? FileManager.default.removeItem(atPath: item.targetPath)
        }
        savePersistedHistory()
    }

    private func clearHistory() {
        let activeResultPath = convertedFileURL?.standardizedFileURL.path
        for item in history {
            let itemPath = URL(fileURLWithPath: item.targetPath).standardizedFileURL.path
            if itemPath != activeResultPath {
                try? FileManager.default.removeItem(atPath: item.targetPath)
            }
        }
        history.removeAll()
        savePersistedHistory()
    }

    private static func breakableFileName(_ name: String) -> String {
        name
            .replacingOccurrences(of: "_", with: "_\u{200B}")
            .replacingOccurrences(of: "-", with: "-\u{200B}")
            .replacingOccurrences(of: ".", with: ".\u{200B}")
    }
}

private struct DynamicGoldTotoPill: View {
    let label: String
    let isSelected: Bool
    let isLocked: Bool

    @State private var shimmerPhase: CGFloat = 0

    private let darkGold = Color(red: 0.56, green: 0.36, blue: 0.04)
    private let midGold = Color(red: 0.88, green: 0.63, blue: 0.12)
    private let brightGold = Color(red: 1.00, green: 0.87, blue: 0.38)

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: isLocked ? "lock.fill" : "sparkles")
                .font(.system(size: 10.5, weight: .bold))
            Text(label)
                .font(.system(size: 13, weight: .heavy, design: .monospaced))
        }
        .foregroundStyle(Color.white)
        .shadow(color: Color.black.opacity(0.32), radius: 1.5, x: 0, y: 1)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background {
            ZStack {
                LinearGradient(
                    colors: [darkGold, midGold, darkGold],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                LinearGradient(
                    colors: [
                        .clear,
                        brightGold.opacity(isSelected ? 0.66 : 0.42),
                        Color.white.opacity(isSelected ? 0.30 : 0.18),
                        .clear
                    ],
                    startPoint: UnitPoint(x: -0.7 + shimmerPhase * 1.6, y: 0.0),
                    endPoint: UnitPoint(x: 0.3 + shimmerPhase * 1.6, y: 1.0)
                )
            }
            .clipShape(Capsule())
        }
        .overlay(
            Capsule()
                .strokeBorder(
                    LinearGradient(
                        colors: [brightGold.opacity(isSelected ? 0.95 : 0.65), midGold.opacity(0.45)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: isSelected ? 1.5 : 1.0
                )
        )
        .shadow(color: midGold.opacity(isSelected ? 0.45 : 0.22), radius: isSelected ? 7 : 3, x: 0, y: 2)
        .repeatingEffect($shimmerPhase, from: 0, to: 1, animation: .linear(duration: 2.2), autoreverses: false)
    }
}

import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Sheet Mode

private enum ChromaSkinSheetMode: Identifiable {
    case pickFile
    case share(URL)

    var id: String {
        switch self {
        case .pickFile: return "pickFile"
        case .share(let url): return "share:\(url.path)"
        }
    }
}

// MARK: - Quick Esports Chroma Presets

private struct ChromaPreset: Identifiable {
    let id: String
    let nameVi: String
    let nameEn: String
    let hex: String

    var color: Color { Color(chromaHex: hex) }
}

private let chromaPresets: [ChromaPreset] = [
    ChromaPreset(id: "ruby", nameVi: "Đỏ Ruby", nameEn: "Ruby", hex: "#E11D48"),
    ChromaPreset(id: "ice", nameVi: "Xanh Băng", nameEn: "Frost", hex: "#06B6D4"),
    ChromaPreset(id: "thunder", nameVi: "Tím Lôi", nameEn: "Violet", hex: "#8B5CF6"),
    ChromaPreset(id: "gold", nameVi: "Hoàng Kim", nameEn: "Gold", hex: "#F59E0B"),
    ChromaPreset(id: "sakura", nameVi: "Hồng Neon", nameEn: "Neon Pink", hex: "#EC4899"),
    ChromaPreset(id: "emerald", nameVi: "Lục Bảo", nameEn: "Emerald", hex: "#10B981"),
    ChromaPreset(id: "cobalt", nameVi: "Xanh Lam", nameEn: "Cobalt", hex: "#2563EB"),
    ChromaPreset(id: "crimson", nameVi: "Cam Lửa", nameEn: "Blaze", hex: "#F97316"),
    ChromaPreset(id: "platinum", nameVi: "Bạch Kim", nameEn: "Platinum", hex: "#CBD5E1"),
]

// MARK: - Persistent Saved Chroma History Model

private struct ChromaHistoryItem: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let filename: String
    let filePath: String
    let skinCount: Int
    let fileSizeBytes: Int64
    let createdAt: Date
    let patchedTextures: Int
    let patchedMaterials: Int
    let patchedParticles: Int

    var fileURL: URL { URL(fileURLWithPath: filePath) }
}

// MARK: - Local Recipe State per Skin

private struct SkinChromaDraft: Equatable {
    var enabled: Bool = true
    var globalHex: String = "#06B6D4"
    var globalStrength: Double = 0.85
    var selectiveOnly: Bool = false
    var preserveNeutral: Bool = true
    var applyCharacter: Bool = true
    var applyVfx: Bool = true
    var applyUI: Bool = true
    var ranges: [APIService.SkinColorRangeRule] = []

    func toPayload() -> APIService.SkinColorRecipePayload {
        var groups: [String] = []
        if applyCharacter { groups.append("character") }
        if applyVfx { groups.append("vfx") }
        if applyUI { groups.append("ui") }
        if groups.isEmpty { groups = ["character", "vfx"] }
        return APIService.SkinColorRecipePayload(
            enabled: enabled,
            globalHex: selectiveOnly ? nil : globalHex,
            globalStrength: globalStrength,
            selectiveOnly: selectiveOnly,
            preserveNeutral: preserveNeutral,
            groups: groups,
            skipShared: false,
            ranges: ranges
        )
    }
}

// MARK: - ChromaSkinView (Đa sắc — Đổi màu Skin RGB Tự Do)

struct ChromaSkinView: View {
    var isEmbedded: Bool = false

    @Environment(\.appLanguage) private var language
    @ObservedObject private var license = LicenseManager.shared
    @ObservedObject private var navCoordinator = AppNavigationCoordinator.shared
    @ObservedObject private var themeManager = ThemeManager.shared

    // Session & Discovery state
    @State private var activeSheet: ChromaSkinSheetMode? = nil
    @State private var sessionId: String? = nil
    @State private var sourceFilename: String = ""
    @State private var skins: [APIService.SkinColorSkinSummary] = []
    @State private var selectedSkinId: String? = nil
    @State private var inspectDataBySkin: [String: APIService.SkinColorInspectResponse] = [:]
    @State private var draftsBySkin: [String: SkinChromaDraft] = [:]

    // Current skin editing state
    @State private var showAdvancedRanges: Bool = false
    @State private var outputName: String = ""
    @FocusState private var isOutputNameFocused: Bool

    // Async state
    @State private var isOpening: Bool = false
    @State private var openingMessage: String = ""
    @State private var isExporting: Bool = false
    @State private var statusBanner: String? = nil
    @State private var errorEndpoint = "/api/v1/skin-color/open"
    @State private var alertMessage: String? = nil
    @State private var exportResult: APIService.SkinColorExportResult? = nil
    @State private var savedHistory: [ChromaHistoryItem] = []
    @State private var inspectTask: Task<Void, Never>? = nil

    private static let historyStorageKey = "totorox.chroma.history.v1"
    private static let maxSavedHistoryCount = 25

    private var isVi: Bool { language == .vietnamese }
    private var isDark: Bool { themeManager.mode == .dark }

    private var currentInspect: APIService.SkinColorInspectResponse? {
        guard let sid = selectedSkinId else { return nil }
        return inspectDataBySkin[sid]
    }

    private var currentDraftBinding: Binding<SkinChromaDraft> {
        Binding(
            get: {
                guard let sid = selectedSkinId else { return SkinChromaDraft() }
                return draftsBySkin[sid] ?? SkinChromaDraft()
            },
            set: { newValue in
                guard let sid = selectedSkinId else { return }
                draftsBySkin[sid] = newValue
            }
        )
    }

    private var currentDraft: SkinChromaDraft {
        guard let sid = selectedSkinId else { return SkinChromaDraft() }
        return draftsBySkin[sid] ?? SkinChromaDraft()
    }

    private var activeConfiguredSkinCount: Int {
        draftsBySkin.values.filter(\.enabled).count
    }

    private let prismGradient = LinearGradient(
        colors: [
            Color(red: 0.22, green: 0.85, blue: 0.98),
            Color(red: 0.56, green: 0.36, blue: 0.98),
            Color(red: 0.94, green: 0.32, blue: 0.66)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    var body: some View {
        ScrollViewReader { scrollProxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    headerCard
                    step1PickFileCard

                    if sessionId != nil {
                        if skins.count > 1 {
                            multiSkinStripCard
                        }
                        step2EditorCard
                        step3ExportCard
                            .id("step3_export_card")
                    }

                    if let result = exportResult {
                        exportResultCard(result)
                            .id("export_result_card")
                    }

                    if !savedHistory.isEmpty {
                        savedHistorySection
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, isEmbedded ? 10 : 14)
                .padding(.bottom, isOutputNameFocused ? 290 : 36)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: isOutputNameFocused) { focused in
                if focused {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                        withAnimation(.easeOut(duration: 0.25)) {
                            scrollProxy.scrollTo("step3_export_card", anchor: .center)
                        }
                    }
                }
            }
            .onChange(of: exportResult?.fileURL) { newURL in
                if newURL != nil {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                        withAnimation(.easeOut(duration: 0.25)) {
                            scrollProxy.scrollTo("export_result_card", anchor: .bottom)
                        }
                    }
                }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button(isVi ? "Xong" : "Done") {
                    isOutputNameFocused = false
                }
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(TotoroxTheme.mintAccent)
            }
        }
        .sheet(item: $activeSheet) { mode in
            switch mode {
            case .pickFile:
                DocumentPickerWrapper(
                    allowedContentTypes: TotoUTTypes.modMergePickerTypes,
                    asCopy: true
                ) { url in
                    openPickedFile(url)
                }
                .preferredColorScheme(themeManager.mode.colorScheme)
            case .share(let url):
                ActivityViewControllerWrapper(activityItems: [url])
                    .preferredColorScheme(themeManager.mode.colorScheme)
            }
        }
        .totoroxErrorPopup(
            message: $alertMessage,
            action: "skin_color",
            endpoint: errorEndpoint
        )
        .onAppear {
            loadSavedHistory()
        }
        .onDisappear {
            inspectTask?.cancel()
        }
    }

    // MARK: - Header

    private var headerCard: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.11, green: 0.13, blue: 0.22),
                                Color(red: 0.22, green: 0.13, blue: 0.32)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 46, height: 46)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(prismGradient, lineWidth: 1.3)
                    )

                Image(systemName: "sparkles")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(prismGradient)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(isVi ? "Đa sắc — Đổi màu Skin" : "Chroma Studio")
                    .font(.system(size: 17, weight: .heavy))
                    .foregroundStyle(TotoroxTheme.textPrimary)

                Text(
                    isVi
                        ? "Ném file .toto hoặc .zip vào, chọn màu RGB tự do và xuất file mới."
                        : "Pick a .toto or .zip mod, customize RGB colors, and export."
                )
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(TotoroxTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(TotoroxTheme.activeCardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(TotoroxTheme.cardBorderColor, lineWidth: 0.7)
        )
    }

    // MARK: - Step 1: Pick File

    private var step1PickFileCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                stepBadge(1, title: isVi ? "Chọn gói Skin (.toto / .zip)" : "Select Mod File (.toto / .zip)")
                Spacer()
                if sessionId != nil {
                    Button {
                        TotoroxHaptics.lightTap()
                        activeSheet = .pickFile
                    } label: {
                        Text(isVi ? "Đổi file" : "Change")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(TotoroxTheme.mintAccent)
                    }
                    .disabled(isOpening || isExporting)
                }
            }

            if isOpening {
                HStack(spacing: 10) {
                    ProgressView()
                        .tint(TotoroxTheme.mintAccent)
                    Text(
                        openingMessage.isEmpty
                            ? (isVi ? "Đang tải & phân tích skin trong gói..." : "Uploading & scanning skins...")
                            : openingMessage
                    )
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 10)
            } else if sessionId != nil {
                HStack(spacing: 10) {
                    Image(systemName: "doc.zipper")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(TotoroxTheme.mintAccent)
                        .frame(width: 34, height: 34)
                        .background(TotoroxTheme.mintAccent.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    VStack(alignment: .leading, spacing: 2) {
                        Text(sourceFilename)
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(TotoroxTheme.textPrimary)
                            .lineLimit(1)
                        Text(
                            isVi
                                ? "Phát hiện \(skins.count) skin trong gói"
                                : "Detected \(skins.count) skin(s) in package"
                        )
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                    }
                    Spacer()
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(TotoroxTheme.mintAccent)
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(TotoroxTheme.mintAccent.opacity(isDark ? 0.12 : 0.07))
                )
            } else {
                Button {
                    TotoroxHaptics.lightTap()
                    activeSheet = .pickFile
                } label: {
                    VStack(spacing: 8) {
                        Image(systemName: "square.and.arrow.down.on.square.fill")
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(prismGradient)

                        Text(isVi ? "Chọn file .toto hoặc .zip" : "Choose .toto or .zip file")
                            .font(.system(size: 14.5, weight: .bold))
                            .foregroundStyle(TotoroxTheme.textPrimary)

                        Text(
                            isVi
                                ? "Hỗ trợ cả gói 1 skin lẫn gói đã gộp nhiều skin"
                                : "Supports single-skin and merged multi-skin packs"
                        )
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(isDark ? Color.white.opacity(0.04) : Color.black.opacity(0.025))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(
                                style: StrokeStyle(lineWidth: 1.2, dash: [6, 4])
                            )
                            .foregroundStyle(TotoroxTheme.mintAccent.opacity(0.55))
                    )
                }
                .buttonStyle(TotoroxPressScaleStyle(scale: 0.985))
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(TotoroxTheme.activeCardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(TotoroxTheme.cardBorderColor, lineWidth: 0.7)
        )
    }

    // MARK: - Multi-Skin Selector Card (Vertical List, Full Names)

    private var multiSkinStripCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(isVi ? "Danh sách Skin trong gói (\(skins.count))" : "Skins in Package (\(skins.count))")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                Spacer()
                Text(
                    isVi
                        ? "Đã chọn màu: \(activeConfiguredSkinCount)/\(skins.count)"
                        : "Colored: \(activeConfiguredSkinCount)/\(skins.count)"
                )
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(activeConfiguredSkinCount > 0 ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary)
            }

            let listContent = VStack(spacing: 7) {
                ForEach(skins) { skin in
                    let isSelected = (selectedSkinId == skin.skinId)
                    let skinDraft = draftsBySkin[skin.skinId]
                    let isColored = skinDraft?.enabled == true
                    let swatchHex = skinDraft?.globalHex ?? "#06B6D4"

                    Button {
                        TotoroxHaptics.lightTap()
                        selectSkin(skin.skinId)
                    } label: {
                        HStack(spacing: 10) {
                            if isColored {
                                Circle()
                                    .fill(Color(chromaHex: swatchHex))
                                    .frame(width: 14, height: 14)
                                    .overlay(Circle().strokeBorder(Color.white.opacity(0.7), lineWidth: 1))
                            } else {
                                Circle()
                                    .strokeBorder(TotoroxTheme.textSecondary.opacity(0.4), lineWidth: 1.5)
                                    .frame(width: 14, height: 14)
                            }

                            Text(skin.label)
                                .font(.system(size: 13, weight: isSelected ? .bold : .semibold))
                                .foregroundStyle(TotoroxTheme.textPrimary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            if isColored {
                                HStack(spacing: 5) {
                                    Text(isVi ? "Đổi màu" : "Colored")
                                        .font(.system(size: 10.5, weight: .bold))
                                        .foregroundStyle(Color(chromaHex: swatchHex))
                                    Button {
                                        TotoroxHaptics.lightTap()
                                        draftsBySkin[skin.skinId]?.enabled = false
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 13))
                                            .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.75))
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    Capsule()
                                        .fill(Color(chromaHex: swatchHex).opacity(isDark ? 0.22 : 0.12))
                                )
                            } else {
                                Text(isVi ? "Giữ gốc" : "Original")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(TotoroxTheme.textSecondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(
                                        Capsule()
                                            .fill(isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.045))
                                    )
                            }
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(
                                    isSelected
                                        ? (isDark ? Color.white.opacity(0.08) : TotoroxTheme.mintAccent.opacity(0.08))
                                        : (isDark ? Color.white.opacity(0.03) : Color.black.opacity(0.02))
                                )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(
                                    isSelected ? TotoroxTheme.mintAccent.opacity(0.75) : Color.clear,
                                    lineWidth: 1.3
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            if skins.count > 5 {
                ScrollView(.vertical, showsIndicators: true) {
                    listContent
                }
                .frame(maxHeight: 240)
            } else {
                listContent
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(TotoroxTheme.activeCardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(TotoroxTheme.cardBorderColor, lineWidth: 0.7)
        )
    }

    // MARK: - Step 2: Live Preview & Color Picker

    private var selectedSkinLabel: String {
        guard let sid = selectedSkinId,
              let item = skins.first(where: { $0.skinId == sid }) else {
            return ""
        }
        return item.label
    }

    private var step2EditorCard: some View {
        let draft = currentDraft
        let hasDominantColors = !(currentInspect?.dominantColors.isEmpty ?? true)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    stepBadge(2, title: isVi ? "Chọn màu sắc" : "Pick Colors")
                    if skins.count > 1 && !selectedSkinLabel.isEmpty {
                        Text(selectedSkinLabel)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                            .lineLimit(1)
                            .padding(.leading, 27)
                    }
                }
                Spacer(minLength: 4)
                if skins.count > 1 {
                    if draft.enabled {
                        Button {
                            TotoroxHaptics.lightTap()
                            var next = currentDraft
                            next.enabled = false
                            currentDraftBinding.wrappedValue = next
                        } label: {
                            Text(isVi ? "Giữ gốc" : "Reset")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(Color.red.opacity(0.85))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(Color.red.opacity(0.10)))
                        }
                        .buttonStyle(.plain)
                    } else {
                        Text(isVi ? "Chưa đổi màu" : "Unchanged")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.045)))
                    }
                }
            }

            // Preset swatches
            VStack(alignment: .leading, spacing: 8) {
                Text(isVi ? "Màu gợi ý nhanh" : "Quick Presets")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(TotoroxTheme.textSecondary)

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(chromaPresets) { preset in
                        let isChosen = draft.enabled && !draft.selectiveOnly && draft.globalHex.uppercased() == preset.hex.uppercased()
                        Button {
                            TotoroxHaptics.lightTap()
                            var next = currentDraft
                            next.enabled = true
                            next.selectiveOnly = false
                            next.globalHex = preset.hex
                            currentDraftBinding.wrappedValue = next
                        } label: {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(preset.color)
                                    .frame(width: 13, height: 13)
                                    .overlay(Circle().strokeBorder(Color.white.opacity(0.6), lineWidth: 1))
                                Text(isVi ? preset.nameVi : preset.nameEn)
                                    .font(.system(size: 11.5, weight: isChosen ? .bold : .semibold))
                                    .foregroundStyle(TotoroxTheme.textPrimary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.82)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .padding(.horizontal, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(isChosen ? preset.color.opacity(isDark ? 0.25 : 0.14) : (isDark ? Color.white.opacity(0.05) : Color.black.opacity(0.03)))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .strokeBorder(isChosen ? preset.color : Color.clear, lineWidth: 1.4)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Custom RGB ColorPicker + Strength Slider
            VStack(spacing: 10) {
                HStack {
                    ColorPicker(
                        isVi ? "Chọn màu RGB tự do" : "Custom RGB Color",
                        selection: Binding(
                            get: { Color(chromaHex: currentDraft.globalHex) },
                            set: { newColor in
                                var next = currentDraft
                                next.enabled = true
                                next.selectiveOnly = false
                                next.globalHex = newColor.toChromaHex()
                                currentDraftBinding.wrappedValue = next
                            }
                        ),
                        supportsOpacity: false
                    )
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(isVi ? "Độ đậm màu" : "Intensity")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                        Spacer()
                        Text("\(Int(round(draft.globalStrength * 100)))%")
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundStyle(TotoroxTheme.textPrimary)
                    }
                    Slider(
                        value: currentDraftBinding.globalStrength,
                        in: 0.15...1.0,
                        step: 0.05
                    )
                    .tint(Color(chromaHex: draft.globalHex))
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isDark ? Color.white.opacity(0.04) : Color.black.opacity(0.025))
            )

            // Quick scope toggles with clear caption
            VStack(alignment: .leading, spacing: 6) {
                Text(isVi ? "Áp dụng đổi màu khi xuất file cho:" : "Apply color on export to:")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(TotoroxTheme.textSecondary)

                HStack(spacing: 7) {
                    scopeTogglePill(
                        title: isVi ? "Tướng" : "Model",
                        isOn: currentDraftBinding.applyCharacter
                    )
                    scopeTogglePill(
                        title: isVi ? "Hiệu ứng" : "VFX",
                        isOn: currentDraftBinding.applyVfx
                    )
                    scopeTogglePill(
                        title: isVi ? "Giữ trắng/đen" : "Keep B/W",
                        isOn: currentDraftBinding.preserveNeutral
                    )
                }
            }

            // Collapsible Advanced Selective RGB Ranges — only show when palette data exists
            if hasDominantColors || !draft.ranges.isEmpty {
                DisclosureGroup(
                    isExpanded: $showAdvancedRanges,
                    content: {
                        advancedRangesSection
                            .padding(.top, 8)
                    },
                    label: {
                        HStack(spacing: 6) {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(TotoroxTheme.textSecondary)
                            Text(
                                isVi
                                    ? "Nâng cao: Đổi riêng từng vùng màu (\(draft.ranges.count))"
                                    : "Advanced: Selective Color Ranges (\(draft.ranges.count))"
                            )
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                        }
                    }
                )
                .tint(TotoroxTheme.textSecondary)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(TotoroxTheme.activeCardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(TotoroxTheme.cardBorderColor, lineWidth: 0.7)
        )
    }

    private var advancedRangesSection: some View {
        let draft = currentDraft
        let dominant = currentInspect?.dominantColors ?? []
        return VStack(alignment: .leading, spacing: 10) {
            Toggle(
                isVi ? "Chỉ đổi các vùng màu chọn bên dưới" : "Only recolor selected ranges below",
                isOn: currentDraftBinding.selectiveOnly
            )
            .font(.system(size: 12.5, weight: .medium))
            .tint(TotoroxTheme.mintAccent)

            if !dominant.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(isVi ? "Chạm màu gốc trên skin để thêm dải đổi màu:" : "Tap a detected skin color to remap:")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(TotoroxTheme.textSecondary)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(dominant, id: \.self) { hex in
                                Button {
                                    TotoroxHaptics.lightTap()
                                    var next = currentDraft
                                    next.enabled = true
                                    next.ranges.append(
                                        APIService.SkinColorRangeRule(
                                            sourceHex: hex,
                                            targetHex: next.globalHex,
                                            tolerance: 0.22,
                                            strength: 0.90
                                        )
                                    )
                                    currentDraftBinding.wrappedValue = next
                                } label: {
                                    Circle()
                                        .fill(Color(chromaHex: hex))
                                        .frame(width: 28, height: 28)
                                        .overlay(
                                            Image(systemName: "plus")
                                                .font(.system(size: 10, weight: .heavy))
                                                .foregroundStyle(.white)
                                                .shadow(color: .black.opacity(0.6), radius: 1)
                                        )
                                        .overlay(Circle().strokeBorder(Color.white.opacity(0.5), lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            ForEach(Array(draft.ranges.enumerated()), id: \.element.id) { idx, rule in
                HStack(spacing: 8) {
                    ColorPicker("", selection: Binding(
                        get: { Color(chromaHex: rule.sourceHex) },
                        set: { col in
                            var next = currentDraft
                            if idx < next.ranges.count {
                                next.ranges[idx].sourceHex = col.toChromaHex()
                                currentDraftBinding.wrappedValue = next
                            }
                        }
                    ), supportsOpacity: false)
                    .labelsHidden()

                    Image(systemName: "arrow.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(TotoroxTheme.textSecondary)

                    ColorPicker("", selection: Binding(
                        get: { Color(chromaHex: rule.targetHex) },
                        set: { col in
                            var next = currentDraft
                            if idx < next.ranges.count {
                                next.ranges[idx].targetHex = col.toChromaHex()
                                currentDraftBinding.wrappedValue = next
                            }
                        }
                    ), supportsOpacity: false)
                    .labelsHidden()

                    Slider(
                        value: Binding(
                            get: { rule.tolerance },
                            set: { val in
                                var next = currentDraft
                                if idx < next.ranges.count {
                                    next.ranges[idx].tolerance = val
                                    currentDraftBinding.wrappedValue = next
                                }
                            }
                        ),
                        in: 0.05...0.50
                    )
                    .tint(TotoroxTheme.mintAccent)

                    Button {
                        var next = currentDraft
                        if idx < next.ranges.count {
                            next.ranges.remove(at: idx)
                            currentDraftBinding.wrappedValue = next
                        }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Color.red.opacity(0.75))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 4)
            }
        }
    }

    // MARK: - Step 3: Export

    private var step3ExportCard: some View {
        let configuredSkins = skins.filter { draftsBySkin[$0.skinId]?.enabled == true }
        return VStack(alignment: .leading, spacing: 10) {
            stepBadge(3, title: isVi ? "Xuất file Đa sắc (.toto)" : "Export Chroma (.toto)")

            if skins.count > 1 {
                if configuredSkins.isEmpty {
                    Text(
                        isVi
                            ? "Chạm chọn 1 màu bất kỳ ở Bước 2 cho skin bạn muốn đổi. Các skin không chọn sẽ giữ nguyên bản gốc 100%."
                            : "Pick a color in Step 2 for any skin you want to recolor. Untouched skins remain 100% original."
                    )
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(TotoroxTheme.textSecondary)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(configuredSkins) { skin in
                                let hex = draftsBySkin[skin.skinId]?.globalHex ?? "#06B6D4"
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(Color(chromaHex: hex))
                                        .frame(width: 9, height: 9)
                                    Text(skin.label)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(TotoroxTheme.textPrimary)
                                        .lineLimit(1)
                                    Button {
                                        TotoroxHaptics.lightTap()
                                        draftsBySkin[skin.skinId]?.enabled = false
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 12))
                                            .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.75))
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(
                                    Capsule()
                                        .fill(isDark ? Color.white.opacity(0.07) : Color.black.opacity(0.045))
                                )
                            }
                        }
                    }
                }
            }

            TextField(
                isVi ? "Tên file xuất ra..." : "Output filename...",
                text: $outputName
            )
            .focused($isOutputNameFocused)
            .submitLabel(.done)
            .onSubmit {
                isOutputNameFocused = false
            }
            .font(.system(size: 13.5, weight: .medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(isDark ? Color.white.opacity(0.05) : Color.black.opacity(0.035))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(
                        isOutputNameFocused ? TotoroxTheme.mintAccent.opacity(0.8) : Color.clear,
                        lineWidth: 1.2
                    )
            )

            Button {
                TotoroxHaptics.lightTap()
                isOutputNameFocused = false
                exportChromaPackage()
            } label: {
                HStack(spacing: 8) {
                    if isExporting {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "sparkles")
                            .font(.system(size: 15, weight: .bold))
                    }
                    Text(
                        isExporting
                            ? (isVi ? "Đang đóng gói file Đa sắc..." : "Building Chroma pack...")
                            : (
                                skins.count > 1
                                    ? (isVi ? "Xuất file Đa sắc (\(activeConfiguredSkinCount)/\(skins.count) skin)" : "Export Chroma (\(activeConfiguredSkinCount)/\(skins.count) skins)")
                                    : (isVi ? "Xuất file Đa sắc (.toto)" : "Export Chroma (.toto)")
                            )
                    )
                    .font(.system(size: 14.5, weight: .heavy))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(prismGradient)
                )
                .shadow(color: Color(red: 0.56, green: 0.36, blue: 0.98).opacity(0.32), radius: 8, y: 3)
            }
            .disabled(isExporting || isOpening || activeConfiguredSkinCount == 0)
            .opacity((isExporting || activeConfiguredSkinCount == 0) ? 0.65 : 1.0)
            .buttonStyle(TotoroxPressScaleStyle(scale: 0.985))

            if let banner = statusBanner {
                Text(banner)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(TotoroxTheme.textSecondary)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(TotoroxTheme.activeCardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(TotoroxTheme.cardBorderColor, lineWidth: 0.7)
        )
    }

    // MARK: - Result Card

    private func exportResultCard(_ result: APIService.SkinColorExportResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(TotoroxTheme.mintAccent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isVi ? "Xuất file Đa sắc thành công!" : "Chroma Pack Ready!")
                        .font(.system(size: 14.5, weight: .heavy))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                    Text(result.filename)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                        .lineLimit(1)
                    Text(isVi ? "Đã tự động lưu vào mục Bản Đa sắc đã lưu bên dưới" : "Automatically saved to Saved Chroma list below")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(TotoroxTheme.mintAccent)
                }
                Spacer()
            }

            HStack(spacing: 10) {
                Button {
                    TotoroxHaptics.lightTap()
                    navCoordinator.navigateToOverwrite(
                        patchURL: result.fileURL,
                        bundleID: "com.garena.game.kgvn"
                    )
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 13, weight: .bold))
                        Text(isVi ? "Đè vào game ngay" : "Install Now")
                            .font(.system(size: 13.5, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(TotoroxTheme.mintAccent))
                }
                .buttonStyle(TotoroxPressScaleStyle(scale: 0.98))

                Button {
                    TotoroxHaptics.lightTap()
                    activeSheet = .share(result.fileURL)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 13, weight: .bold))
                        Text(isVi ? "Lưu / Chia sẻ" : "Save / Share")
                            .font(.system(size: 13.5, weight: .bold))
                    }
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.05))
                    )
                }
                .buttonStyle(TotoroxPressScaleStyle(scale: 0.98))
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(TotoroxTheme.mintAccent.opacity(isDark ? 0.14 : 0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(TotoroxTheme.mintAccent.opacity(0.45), lineWidth: 1)
        )
    }

    // MARK: - Saved Chroma History Section

    private var savedHistorySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "folder.fill.badge.plus")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(TotoroxTheme.mintAccent)
                    Text(isVi ? "Bản Đa sắc đã lưu (\(savedHistory.count))" : "Saved Chroma Packs (\(savedHistory.count))")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                }
                Spacer()
                Button {
                    TotoroxHaptics.lightTap()
                    clearAllSavedHistory()
                } label: {
                    Text(isVi ? "Xóa tất cả" : "Clear all")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.red.opacity(0.85))
                }
                .buttonStyle(.plain)
            }

            VStack(spacing: 8) {
                ForEach(savedHistory) { item in
                    HStack(spacing: 10) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(prismGradient))

                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.filename)
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(TotoroxTheme.textPrimary)
                                .lineLimit(1)
                            Text(
                                "\(item.skinCount) skin · \(ByteCountFormatter.string(fromByteCount: item.fileSizeBytes, countStyle: .file)) · \(item.createdAt.formatted(date: .numeric, time: .shortened))"
                            )
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                            .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        HStack(spacing: 6) {
                            Button {
                                TotoroxHaptics.lightTap()
                                navCoordinator.navigateToOverwrite(
                                    patchURL: item.fileURL,
                                    bundleID: "com.garena.game.kgvn"
                                )
                            } label: {
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 30, height: 30)
                                    .background(Circle().fill(TotoroxTheme.mintAccent))
                            }
                            .buttonStyle(.plain)

                            Button {
                                TotoroxHaptics.lightTap()
                                activeSheet = .share(item.fileURL)
                            } label: {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(TotoroxTheme.textPrimary)
                                    .frame(width: 30, height: 30)
                                    .background(Circle().fill(isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.06)))
                            }
                            .buttonStyle(.plain)

                            Button {
                                TotoroxHaptics.lightTap()
                                deleteSavedHistoryItem(item)
                            } label: {
                                Image(systemName: "trash.fill")
                                    .font(.system(size: 11.5, weight: .bold))
                                    .foregroundStyle(Color.red.opacity(0.85))
                                    .frame(width: 30, height: 30)
                                    .background(Circle().fill(Color.red.opacity(0.12)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(isDark ? Color.white.opacity(0.04) : Color.black.opacity(0.025))
                    )
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(TotoroxTheme.activeCardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(TotoroxTheme.cardBorderColor, lineWidth: 0.7)
        )
    }

    // MARK: - Small UI Helpers

    private func stepBadge(_ num: Int, title: String) -> some View {
        HStack(spacing: 7) {
            Text("\(num)")
                .font(.system(size: 11, weight: .heavy))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Circle().fill(prismGradient))
            Text(title)
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(TotoroxTheme.textPrimary)
        }
    }

    private func scopeTogglePill(title: String, isOn: Binding<Bool>) -> some View {
        Button {
            TotoroxHaptics.lightTap()
            isOn.wrappedValue.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: isOn.wrappedValue ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 12, weight: .bold))
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
            }
            .foregroundStyle(isOn.wrappedValue ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .padding(.horizontal, 6)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isOn.wrappedValue ? TotoroxTheme.mintAccent.opacity(isDark ? 0.18 : 0.10) : (isDark ? Color.white.opacity(0.04) : Color.black.opacity(0.03)))
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Actions & Networking

    private func openPickedFile(_ url: URL) {
        let token = license.authToken
        let hwid = license.deviceIdentifier
        guard !token.isEmpty else {
            errorEndpoint = "/api/v1/skin-color/open"
            alertMessage = isVi ? "Vui lòng đăng nhập trước khi sử dụng Đa sắc." : "Please log in first."
            return
        }

        let is3105Input: Bool = {
            if url.pathExtension.lowercased() == "3105" { return true }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let h = try? FileHandle(forReadingFrom: url) else { return false }
            defer { try? h.close() }
            let head = (try? h.read(upToCount: 10)) ?? Data()
            return head.starts(with: Data("3105PATCH\0".utf8))
        }()
        if is3105Input {
            errorEndpoint = "/api/v1/skin-color/open"
            alertMessage = AppLanguage.current.text("error.unsupported_3105")
            return
        }

        isOpening = true
        openingMessage = isVi ? "Đang tải & phân tích skin trong gói..." : "Uploading & scanning skins..."
        exportResult = nil
        statusBanner = nil
        inspectDataBySkin = [:]
        draftsBySkin = [:]

        Task {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            let openRes = await APIService.shared.skinColorOpen(fileURL: url, token: token, hwid: hwid)
            switch openRes {
            case .failure(let err):
                await MainActor.run {
                    isOpening = false
                    openingMessage = ""
                    errorEndpoint = "/api/v1/skin-color/open"
                    alertMessage = err.localizedDescription
                }
            case .success(let info):
                // Mở nhanh ngay lập tức (kể cả gói 20+ tướng); chỉ lấy & gửi bundle 3D của đúng
                // những skin khách thực sự chọn đổi màu ở bước Xuất (chia từng đợt <= 20 MB).
                await MainActor.run {
                    isOpening = false
                    openingMessage = ""
                    sessionId = info.sessionId
                    sourceFilename = info.filename
                    skins = info.skins
                    let stem = (info.filename as NSString).deletingPathExtension
                    outputName = "\(stem)_DaSac"
                    if let first = info.skins.first {
                        draftsBySkin[first.skinId] = SkinChromaDraft(enabled: info.skins.count == 1)
                        selectSkin(first.skinId)
                    }
                }
            }
        }
    }

    private func selectSkin(_ skinId: String) {
        selectedSkinId = skinId
        if draftsBySkin[skinId] == nil {
            draftsBySkin[skinId] = SkinChromaDraft(enabled: skins.count == 1)
        }

        if inspectDataBySkin[skinId] != nil {
            return
        }

        guard let sid = sessionId else { return }
        let token = license.authToken
        let hwid = license.deviceIdentifier
        inspectTask?.cancel()
        inspectTask = Task {
            let res = await APIService.shared.skinColorInspect(
                sessionId: sid,
                skinId: skinId,
                token: token,
                hwid: hwid
            )
            if Task.isCancelled { return }
            await MainActor.run {
                if case .success(let insp) = res {
                    inspectDataBySkin[skinId] = insp
                }
            }
        }
    }

    private func exportChromaPackage() {
        guard let sid = sessionId else { return }
        let token = license.authToken
        let hwid = license.deviceIdentifier

        var payloads: [String: APIService.SkinColorRecipePayload] = [:]
        for (skinId, draft) in draftsBySkin where draft.enabled {
            payloads[skinId] = draft.toPayload()
        }
        if payloads.isEmpty {
            if skins.count == 1, let cur = selectedSkinId {
                var fallback = currentDraft
                fallback.enabled = true
                payloads[cur] = fallback.toPayload()
            } else {
                errorEndpoint = "/api/v1/skin-color/export-start"
                alertMessage = isVi
                    ? "Bạn chưa chọn màu cho skin nào trong gói."
                    : "Please pick a color for at least one skin first."
                return
            }
        }

        isExporting = true
        statusBanner = isVi ? "Đang chuẩn bị dữ liệu đổi màu..." : "Preparing chroma assets..."

        let selectedSkinsSnapshot = skins.filter { payloads[$0.skinId] != nil }
        let skinsNeedingStock = selectedSkinsSnapshot.filter {
            ($0.needsStockBundles == true) || ($0.bundleCount == 0)
        }

        Task {
            // Bước A: Nếu các skin đã chọn là bản mod nhẹ chưa có bundle 3D, chỉ lấy đúng bundle
            // của những skin đó từ game trên iPhone và gửi theo từng đợt <= 20 MB (tránh chạm trần 100 MB).
            if !skinsNeedingStock.isEmpty {
                await MainActor.run {
                    self.statusBanner = self.isVi
                        ? "Đang lấy dữ liệu 3D của \(skinsNeedingStock.count) skin từ game trên máy..."
                        : "Reading 3D assets for \(skinsNeedingStock.count) skin(s) from game..."
                }
                let batches = await LocalGameBundleFetcher.collectBundleZipBatches(for: skinsNeedingStock)
                defer {
                    for b in batches {
                        try? FileManager.default.removeItem(at: b.zipURL)
                    }
                }

                if batches.isEmpty {
                    let anyHasZero = skinsNeedingStock.contains { $0.bundleCount == 0 }
                    if anyHasZero {
                        await MainActor.run {
                            self.isExporting = false
                            self.statusBanner = nil
                            self.errorEndpoint = "/api/v1/skin-color/attach-bundles"
                            self.alertMessage = self.isVi
                                ? "Chưa tìm thấy tệp 3D/ảnh của skin đã chọn trong game trên máy. Hãy mở Liên Quân tải đủ gói tài nguyên skin rồi thử lại."
                                : "Could not find 3D/texture bundles for the selected skin(s) in the installed game. Please download skin resources in-game first."
                        }
                        return
                    }
                } else {
                    for (idx, batch) in batches.enumerated() {
                        await MainActor.run {
                            self.statusBanner = self.isVi
                                ? "Đang gửi dữ liệu 3D lên máy chủ (đợt \(idx + 1)/\(batches.count) · \(batch.count) tệp)..."
                                : "Uploading 3D assets (batch \(idx + 1)/\(batches.count))..."
                        }
                        let attachRes = await APIService.shared.skinColorAttachBundles(
                            sessionId: sid,
                            zipURL: batch.zipURL,
                            token: token,
                            hwid: hwid
                        )
                        switch attachRes {
                        case .success(let refreshed):
                            await MainActor.run {
                                self.skins = refreshed.skins
                            }
                        case .failure(let err):
                            await MainActor.run {
                                self.isExporting = false
                                self.statusBanner = nil
                                self.errorEndpoint = "/api/v1/skin-color/attach-bundles"
                                self.alertMessage = err.localizedDescription
                            }
                            return
                        }
                    }
                }
            }

            await MainActor.run {
                self.statusBanner = self.isVi
                    ? "Đang gửi yêu cầu đổi màu lên máy chủ..."
                    : "Starting chroma export..."
            }

            let res = await APIService.shared.skinColorExportAsync(
                sessionId: sid,
                recipes: payloads,
                outputName: outputName,
                token: token,
                hwid: hwid
            ) { status, elapsed in
                Task { @MainActor in
                    let sec = Int(round(elapsed))
                    if status == "queued" {
                        self.statusBanner = self.isVi
                            ? "Đang xếp hàng xử lý trên máy chủ... (\(sec)s)"
                            : "Queued on server... (\(sec)s)"
                    } else if status == "running" {
                        self.statusBanner = self.isVi
                            ? "Đang đổi màu & nén lại file .toto... (\(sec)s)"
                            : "Recoloring & packing .toto... (\(sec)s)"
                    } else if status == "completed" {
                        self.statusBanner = self.isVi
                            ? "Đang tải file Đa sắc về máy..."
                            : "Downloading Chroma file..."
                    }
                }
            }
            await MainActor.run {
                isExporting = false
                switch res {
                case .success(let out):
                    let persisted = persistExportedChromaFile(out, skinCount: payloads.count)
                    exportResult = persisted
                    statusBanner = isVi
                        ? "Đã đổi \(persisted.patchedTextures) ảnh · \(persisted.patchedMaterials) chất liệu · \(persisted.patchedParticles) hiệu ứng."
                        : "Patched \(persisted.patchedTextures) textures · \(persisted.patchedMaterials) materials · \(persisted.patchedParticles) VFX."
                    TotoroxHaptics.success()
                case .failure(let err):
                    statusBanner = nil
                    errorEndpoint = "/api/v1/skin-color/export-start"
                    alertMessage = err.localizedDescription
                }
            }
        }
    }

    // MARK: - Persistent Saved Chroma Storage (Documents/TotoroxChromaSaved)

    private static func savedChromaDirectoryURL() -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return docs.appendingPathComponent("TotoroxChromaSaved", isDirectory: true)
    }

    private func persistExportedChromaFile(
        _ rawResult: APIService.SkinColorExportResult,
        skinCount: Int
    ) -> APIService.SkinColorExportResult {
        let fm = FileManager.default
        let dir = Self.savedChromaDirectoryURL()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let baseName = rawResult.filename.isEmpty ? "Totorox_DaSac.toto" : rawResult.filename
        var destURL = dir.appendingPathComponent(baseName)
        if fm.fileExists(atPath: destURL.path) {
            let stem = (baseName as NSString).deletingPathExtension
            let ext = (baseName as NSString).pathExtension
            let ts = Int(Date().timeIntervalSince1970)
            let uniqueName = ext.isEmpty ? "\(stem)_\(ts)" : "\(stem)_\(ts).\(ext)"
            destURL = dir.appendingPathComponent(uniqueName)
        }

        var finalURL = rawResult.fileURL
        do {
            try fm.copyItem(at: rawResult.fileURL, to: destURL)
            try? fm.removeItem(at: rawResult.fileURL)
            finalURL = destURL
        } catch {
            // Giữ file tạm nếu copy thất bại
        }

        let fileSize = (try? fm.attributesOfItem(atPath: finalURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        let entry = ChromaHistoryItem(
            id: UUID().uuidString,
            filename: finalURL.lastPathComponent,
            filePath: finalURL.path,
            skinCount: max(1, skinCount),
            fileSizeBytes: fileSize,
            createdAt: Date(),
            patchedTextures: rawResult.patchedTextures,
            patchedMaterials: rawResult.patchedMaterials,
            patchedParticles: rawResult.patchedParticles
        )

        savedHistory.insert(entry, at: 0)
        if savedHistory.count > Self.maxSavedHistoryCount {
            let overflow = savedHistory.suffix(from: Self.maxSavedHistoryCount)
            for old in overflow {
                try? fm.removeItem(atPath: old.filePath)
            }
            savedHistory.removeLast(savedHistory.count - Self.maxSavedHistoryCount)
        }
        savePersistedHistory()

        return APIService.SkinColorExportResult(
            fileURL: finalURL,
            filename: finalURL.lastPathComponent,
            sha256: rawResult.sha256,
            patchedTextures: rawResult.patchedTextures,
            patchedMaterials: rawResult.patchedMaterials,
            patchedParticles: rawResult.patchedParticles,
            remainingUses: rawResult.remainingUses,
            usedCount: rawResult.usedCount
        )
    }

    private func loadSavedHistory() {
        guard let data = UserDefaults.standard.data(forKey: Self.historyStorageKey),
              let decoded = try? JSONDecoder().decode([ChromaHistoryItem].self, from: data) else {
            return
        }
        let existing = decoded.filter { FileManager.default.fileExists(atPath: $0.filePath) }
        savedHistory = existing
        if existing.count != decoded.count {
            savePersistedHistory()
        }
    }

    private func savePersistedHistory() {
        if let data = try? JSONEncoder().encode(savedHistory) {
            UserDefaults.standard.set(data, forKey: Self.historyStorageKey)
        }
    }

    private func deleteSavedHistoryItem(_ item: ChromaHistoryItem) {
        savedHistory.removeAll { $0.id == item.id }
        if !savedHistory.contains(where: { $0.filePath == item.filePath }) {
            try? FileManager.default.removeItem(atPath: item.filePath)
        }
        if exportResult?.fileURL.path == item.filePath {
            exportResult = nil
        }
        savePersistedHistory()
    }

    private func clearAllSavedHistory() {
        let fm = FileManager.default
        for item in savedHistory {
            try? fm.removeItem(atPath: item.filePath)
        }
        savedHistory.removeAll()
        exportResult = nil
        savePersistedHistory()
    }
}

// MARK: - Local Game Container Bundle Fetcher (Auto-Supplement Light .toto Mods)

private enum LocalGameBundleFetcher {
    struct CollectedResult: Sendable {
        let zipURL: URL
        let count: Int
    }

    /// Chia nhỏ từng đợt tối đa 20 MB để gửi gói 20+ tướng không bao giờ chạm trần 100 MB của Cloudflare.
    private static let maxBatchBytes: Int64 = 20 * 1024 * 1024

    static func collectBundleZipBatches(for skins: [APIService.SkinColorSkinSummary]) async -> [CollectedResult] {
        let targets: [(prefixes: [String], subdirs: [String])] = skins.compactMap { sk in
            let pfs = (sk.searchPrefixes ?? []).map { $0.lowercased() }.filter { !$0.isEmpty }
            let sds = (sk.searchSubdirs ?? []).map { $0.lowercased() }.filter { !$0.isEmpty }
            guard !pfs.isEmpty, !sds.isEmpty else { return nil }
            return (pfs, sds)
        }
        guard !targets.isEmpty else { return [] }

        return await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            var docsPath: String?
            for bid in CatalogGameID.aov.bundleCandidates {
                if let path = ContainerStore.resolveAppContainerPath(bundleID: bid)
                    ?? ContainerStore.launchServicesExistingContainerPath(for: bid) {
                    _ = ContainerStore.grantContainerAccess(path, requireWrite: false)
                    let docs = (path as NSString).appendingPathComponent("Documents")
                    var isDir: ObjCBool = false
                    if fm.fileExists(atPath: docs, isDirectory: &isDir), isDir.boolValue {
                        docsPath = docs
                        break
                    }
                }
            }
            guard let docs = docsPath else { return [] }

            var versionRoots: [URL] = []
            for parentName in ["Extra", "Resources"] {
                let parentURL = URL(fileURLWithPath: docs, isDirectory: true)
                    .appendingPathComponent(parentName, isDirectory: true)
                if let subDirs = try? fm.contentsOfDirectory(
                    at: parentURL,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles]
                ) {
                    for sub in subDirs.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                        let abDir = sub.appendingPathComponent("assetbundle", isDirectory: true)
                        var isD: ObjCBool = false
                        if fm.fileExists(atPath: abDir.path, isDirectory: &isD), isD.boolValue {
                            versionRoots.append(sub)
                        }
                    }
                }
            }
            guard !versionRoots.isEmpty else { return [] }

            var seenRel = Set<String>()
            var matchedFiles: [(rel: String, url: URL, size: Int64)] = []

            for root in versionRoots {
                for target in targets {
                    for sub in target.subdirs {
                        let dirURL = root.appendingPathComponent(sub, isDirectory: true)
                        guard let entries = try? fm.contentsOfDirectory(
                            at: dirURL,
                            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
                            options: [.skipsHiddenFiles]
                        ) else {
                            continue
                        }
                        for fileURL in entries {
                            let fname = fileURL.lastPathComponent
                            let lowName = fname.lowercased()
                            guard lowName.hasSuffix(".assetbundle") else { continue }
                            guard target.prefixes.contains(where: { lowName.hasPrefix($0) }) else { continue }
                            let rel = "\(sub)/\(fname)"
                            let relKey = rel.lowercased()
                            if seenRel.contains(relKey) { continue }
                            let sz = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) } ?? 0
                            guard sz > 0 else { continue }
                            seenRel.insert(relKey)
                            matchedFiles.append((rel, fileURL, sz))
                        }
                    }
                }
            }

            guard !matchedFiles.isEmpty else { return [] }

            // Gom thành các batch ZIP <= 20 MB
            var fileBatches: [[(rel: String, url: URL, size: Int64)]] = []
            var currentBatch: [(rel: String, url: URL, size: Int64)] = []
            var currentBytes: Int64 = 0
            for item in matchedFiles {
                if !currentBatch.isEmpty && currentBytes + item.size > maxBatchBytes {
                    fileBatches.append(currentBatch)
                    currentBatch = []
                    currentBytes = 0
                }
                currentBatch.append(item)
                currentBytes += item.size
            }
            if !currentBatch.isEmpty {
                fileBatches.append(currentBatch)
            }

            var results: [CollectedResult] = []
            for (idx, batch) in fileBatches.enumerated() {
                let tempZip = fm.temporaryDirectory
                    .appendingPathComponent("totorox_chroma_b\(idx)_\(UUID().uuidString.prefix(8)).zip")
                do {
                    let writer = try PatchZipConverter.ZipArchiveWriter(destinationURL: tempZip)
                    for item in batch {
                        try writer.addFile(path: item.rel, from: item.url)
                    }
                    try writer.finish()
                    results.append(CollectedResult(zipURL: tempZip, count: batch.count))
                } catch {
                    try? fm.removeItem(at: tempZip)
                }
            }
            return results
        }.value
    }
}

// MARK: - Color Hex Helpers

private extension Color {
    init(chromaHex: String) {
        let cleaned = chromaHex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        var val: UInt64 = 0
        if Scanner(string: cleaned).scanHexInt64(&val), cleaned.count == 6 {
            let r = Double((val >> 16) & 0xFF) / 255.0
            let g = Double((val >> 8) & 0xFF) / 255.0
            let b = Double(val & 0xFF) / 255.0
            self.init(red: r, green: g, blue: b)
        } else {
            self.init(red: 0.02, green: 0.71, blue: 0.83)
        }
    }

    func toChromaHex() -> String {
        let ui = UIColor(self)
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(
            format: "#%02X%02X%02X",
            Int(round(min(1, max(0, r)) * 255)),
            Int(round(min(1, max(0, g)) * 255)),
            Int(round(min(1, max(0, b)) * 255))
        )
    }
}

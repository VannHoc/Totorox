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
    @State private var selectedTextureIndex: Int = 0
    @State private var originalPreviewImage: UIImage? = nil
    @State private var recoloredPreviewImage: UIImage? = nil
    @State private var showAdvancedRanges: Bool = false
    @State private var outputName: String = ""

    // Async state
    @State private var isOpening: Bool = false
    @State private var openingMessage: String = ""
    @State private var isInspecting: Bool = false
    @State private var isExporting: Bool = false
    @State private var statusBanner: String? = nil
    @State private var errorEndpoint = "/api/v1/skin-color/open"
    @State private var alertMessage: String? = nil
    @State private var exportResult: APIService.SkinColorExportResult? = nil
    @State private var previewTask: Task<Void, Never>? = nil
    @State private var inspectTask: Task<Void, Never>? = nil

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
                scheduleLivePreview()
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
                }

                if let result = exportResult {
                    exportResultCard(result)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, isEmbedded ? 10 : 14)
            .padding(.bottom, 32)
        }
        .scrollDismissesKeyboard(.interactively)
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
        .onDisappear {
            previewTask?.cancel()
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
                                        if selectedSkinId == skin.skinId {
                                            scheduleLivePreview()
                                        }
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

            // Preview area
            if isInspecting {
                HStack(spacing: 10) {
                    ProgressView().tint(TotoroxTheme.mintAccent)
                    Text(isVi ? "Đang tải hình ảnh skin..." : "Loading skin textures...")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            } else if let insp = currentInspect {
                if !insp.textures.isEmpty {
                    HStack(spacing: 10) {
                        previewBox(
                            title: isVi ? "Màu gốc" : "Original",
                            image: originalPreviewImage
                        )
                        previewBox(
                            title: isVi ? "Sau khi đổi" : "Recolored",
                            image: draft.enabled ? (recoloredPreviewImage ?? originalPreviewImage) : originalPreviewImage
                        )
                    }

                    if insp.textures.count > 1 {
                        HStack {
                            Text(isVi ? "Xem ảnh khác (\(selectedTextureIndex + 1)/\(insp.textures.count))" : "Texture (\(selectedTextureIndex + 1)/\(insp.textures.count))")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(TotoroxTheme.textSecondary)
                            Spacer()
                            Button {
                                TotoroxHaptics.lightTap()
                                selectedTextureIndex = (selectedTextureIndex + 1) % insp.textures.count
                                loadSelectedTexture()
                            } label: {
                                Label(isVi ? "Đổi ảnh xem" : "Next preview", systemImage: "photo.on.rectangle")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(TotoroxTheme.mintAccent)
                            }
                        }
                    }
                } else {
                    let curBundleCount = skins.first(where: { $0.skinId == selectedSkinId })?.bundleCount ?? 0
                    Text(
                        curBundleCount == 0
                            ? (isVi
                                ? "Chưa tìm thấy tệp 3D/ảnh của skin này trên máy. Hãy mở Liên Quân tải đủ gói tài nguyên của skin rồi chọn lại file."
                                : "Skin 3D/texture bundles were not found on this device. Download skin resources in-game first, then re-open.")
                            : (isVi
                                ? "Skin này chỉ chứa hiệu ứng/chất liệu (không có ảnh xem trước), vẫn đổi màu đầy đủ khi xuất."
                                : "This skin contains effects/materials only and will still be recolored on export.")
                    )
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(TotoroxTheme.textSecondary)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.08)))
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
                                        if selectedSkinId == skin.skinId {
                                            scheduleLivePreview()
                                        }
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
            .font(.system(size: 13.5, weight: .medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(isDark ? Color.white.opacity(0.05) : Color.black.opacity(0.035))
            )

            Button {
                TotoroxHaptics.lightTap()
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
            .disabled(isExporting || isOpening || isInspecting || activeConfiguredSkinCount == 0)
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
                        Text(isVi ? "Chia sẻ" : "Share")
                            .font(.system(size: 13.5, weight: .bold))
                    }
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .padding(.horizontal, 16)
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

    private func previewBox(title: String, image: UIImage?) -> some View {
        VStack(spacing: 5) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isDark ? Color.black.opacity(0.35) : Color.black.opacity(0.06))
                if let img = image {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFit()
                        .padding(6)
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 22))
                        .foregroundStyle(TotoroxTheme.textSecondary.opacity(0.4))
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 136)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(TotoroxTheme.cardBorderColor, lineWidth: 0.6)
            )

            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(TotoroxTheme.textSecondary)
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

        isOpening = true
        openingMessage = isVi ? "Đang tải & phân tích skin trong gói..." : "Uploading & scanning skins..."
        exportResult = nil
        statusBanner = nil
        inspectDataBySkin = [:]
        draftsBySkin = [:]
        originalPreviewImage = nil
        recoloredPreviewImage = nil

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
            case .success(var info):
                // Nếu gói là mod nhẹ (không chứa sẵn .assetbundle 3D/texture), tự động lấy đúng các
                // bundle gốc của skin đó từ Documents/Extra & Documents/Resources của game trên iPhone.
                let skinsNeedingAssets = info.skins.filter {
                    ($0.needsStockBundles == true) || ($0.bundleCount == 0)
                }
                if !skinsNeedingAssets.isEmpty {
                    await MainActor.run {
                        openingMessage = isVi
                            ? "Đang lấy dữ liệu 3D & ảnh gốc của skin từ game trên máy..."
                            : "Fetching original skin textures from installed game..."
                    }
                    if let collected = await LocalGameBundleFetcher.collectBundlesZip(for: skinsNeedingAssets) {
                        defer { try? FileManager.default.removeItem(at: collected.zipURL) }
                        if collected.count > 0 {
                            await MainActor.run {
                                openingMessage = isVi
                                    ? "Đang gửi \(collected.count) tệp ảnh/hiệu ứng gốc để đổi màu..."
                                    : "Uploading \(collected.count) skin asset bundle(s)..."
                            }
                            let attachRes = await APIService.shared.skinColorAttachBundles(
                                sessionId: info.sessionId,
                                zipURL: collected.zipURL,
                                token: token,
                                hwid: hwid
                            )
                            if case .success(let refreshed) = attachRes {
                                info = refreshed
                            }
                        }
                    }
                }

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
        selectedTextureIndex = 0
        if draftsBySkin[skinId] == nil {
            draftsBySkin[skinId] = SkinChromaDraft(enabled: skins.count == 1)
        }

        if inspectDataBySkin[skinId] != nil {
            loadSelectedTexture()
            return
        }

        guard let sid = sessionId else { return }
        let token = license.authToken
        let hwid = license.deviceIdentifier
        isInspecting = true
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
                guard selectedSkinId == skinId else { return }
                isInspecting = false
                switch res {
                case .success(let insp):
                    inspectDataBySkin[skinId] = insp
                    loadSelectedTexture()
                case .failure(let err):
                    errorEndpoint = "/api/v1/skin-color/inspect"
                    alertMessage = err.localizedDescription
                }
            }
        }
    }

    private func loadSelectedTexture() {
        guard let insp = currentInspect,
              selectedTextureIndex >= 0,
              selectedTextureIndex < insp.textures.count,
              let b64 = insp.textures[selectedTextureIndex].pngBase64,
              let data = Data(base64Encoded: b64),
              let img = UIImage(data: data) else {
            originalPreviewImage = nil
            recoloredPreviewImage = nil
            return
        }
        originalPreviewImage = img
        scheduleLivePreview()
    }

    private func scheduleLivePreview() {
        guard let src = originalPreviewImage else { return }
        let draft = currentDraft
        previewTask?.cancel()
        previewTask = Task.detached(priority: .userInitiated) {
            try? await Task.sleep(nanoseconds: 25_000_000)
            if Task.isCancelled { return }
            let rendered = ChromaPixelPreview.apply(to: src, draft: draft)
            if Task.isCancelled { return }
            await MainActor.run {
                self.recoloredPreviewImage = rendered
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
                errorEndpoint = "/api/v1/skin-color/export"
                alertMessage = isVi
                    ? "Bạn chưa chọn màu cho skin nào trong gói."
                    : "Please pick a color for at least one skin first."
                return
            }
        }

        isExporting = true
        statusBanner = isVi ? "Đang nén lại texture & hiệu ứng trên máy chủ..." : "Processing textures & effects..."

        Task {
            let res = await APIService.shared.skinColorExport(
                sessionId: sid,
                recipes: payloads,
                outputName: outputName,
                token: token,
                hwid: hwid
            )
            await MainActor.run {
                isExporting = false
                switch res {
                case .success(let out):
                    exportResult = out
                    statusBanner = isVi
                        ? "Đã đổi \(out.patchedTextures) ảnh · \(out.patchedMaterials) chất liệu · \(out.patchedParticles) hiệu ứng."
                        : "Patched \(out.patchedTextures) textures · \(out.patchedMaterials) materials · \(out.patchedParticles) VFX."
                    TotoroxHaptics.success()
                case .failure(let err):
                    statusBanner = nil
                    errorEndpoint = "/api/v1/skin-color/export"
                    alertMessage = err.localizedDescription
                }
            }
        }
    }
}

// MARK: - Local Game Container Bundle Fetcher (Auto-Supplement Light .toto Mods)

private enum LocalGameBundleFetcher {
    struct CollectedResult: Sendable {
        let zipURL: URL
        let count: Int
    }

    private static let maxUploadBytes: Int64 = 85 * 1024 * 1024

    static func collectBundlesZip(for skins: [APIService.SkinColorSkinSummary]) async -> CollectedResult? {
        let targets: [(prefixes: [String], subdirs: [String])] = skins.compactMap { sk in
            let pfs = (sk.searchPrefixes ?? []).map { $0.lowercased() }.filter { !$0.isEmpty }
            let sds = (sk.searchSubdirs ?? []).map { $0.lowercased() }.filter { !$0.isEmpty }
            guard !pfs.isEmpty, !sds.isEmpty else { return nil }
            return (pfs, sds)
        }
        guard !targets.isEmpty else { return nil }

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
            guard let docs = docsPath else { return nil }

            // Quét Documents/Extra/<ver> trước (nơi chứa skin 3D & _raw_h/_raw_mat), sau đó Documents/Resources/<ver>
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
            guard !versionRoots.isEmpty else { return nil }

            var seenRel = Set<String>()
            var matchedFiles: [(rel: String, url: URL, size: Int64)] = []
            var totalBytes: Int64 = 0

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
                            if totalBytes + sz > maxUploadBytes { continue }
                            seenRel.insert(relKey)
                            matchedFiles.append((rel, fileURL, sz))
                            totalBytes += sz
                        }
                    }
                }
            }

            guard !matchedFiles.isEmpty else { return nil }

            let tempZip = fm.temporaryDirectory
                .appendingPathComponent("totorox_chroma_stock_\(UUID().uuidString.prefix(8)).zip")
            do {
                let writer = try PatchZipConverter.ZipArchiveWriter(destinationURL: tempZip)
                for item in matchedFiles {
                    try writer.addFile(path: item.rel, from: item.url)
                }
                try writer.finish()
                return CollectedResult(zipURL: tempZip, count: matchedFiles.count)
            } catch {
                try? fm.removeItem(at: tempZip)
                return nil
            }
        }.value
    }
}

// MARK: - On-Device Fast Pixel Preview (Matches skin_color_engine.py RGB Transform)

private enum ChromaPixelPreview {
    static func apply(to image: UIImage, draft: SkinChromaDraft) -> UIImage {
        guard draft.enabled, let cg = image.cgImage else { return image }
        let w = cg.width
        let h = cg.height
        guard w > 0, h > 0 else { return image }

        let bytesPerRow = w * 4
        var buf = [UInt8](repeating: 0, count: h * bytesPerRow)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &buf,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return image
        }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

        let gRGB = hexToRGB(draft.globalHex)
        let gStrength = Float(draft.globalStrength)
        let parsedRanges: [(sr: Float, sg: Float, sb: Float, tr: Float, tg: Float, tb: Float, tol: Float, str: Float)] =
            draft.ranges.map { r in
                let s = hexToRGB(r.sourceHex)
                let t = hexToRGB(r.targetHex)
                return (s.0, s.1, s.2, t.0, t.1, t.2, Float(max(0.02, r.tolerance)), Float(r.strength))
            }

        let pixelCount = w * h
        for i in 0..<pixelCount {
            let idx = i * 4
            let a = buf[idx + 3]
            if a == 0 { continue }

            let af = Float(a) / 255.0
            let r = min(1.0, (Float(buf[idx]) / 255.0) / af)
            let g = min(1.0, (Float(buf[idx + 1]) / 255.0) / af)
            let b = min(1.0, (Float(buf[idx + 2]) / 255.0) / af)

            let lum = 0.299 * r + 0.587 * g + 0.114 * b
            let maxC = max(r, max(g, b))
            let minC = min(r, min(g, b))
            let sat = maxC > 0.0001 ? (maxC - minC) / maxC : 0.0

            var outR = r
            var outG = g
            var outB = b

            if !draft.selectiveOnly {
                var weight = gStrength
                if draft.preserveNeutral {
                    let satW = min(1.0, max(0.0, (sat - 0.06) / 0.16))
                    let lumW = (lum < 0.08 || lum > 0.94) ? Float(0.25) : Float(1.0)
                    weight *= satW * lumW
                }
                let tgtR = min(1.0, gRGB.0 * (0.28 + 1.15 * lum))
                let tgtG = min(1.0, gRGB.1 * (0.28 + 1.15 * lum))
                let tgtB = min(1.0, gRGB.2 * (0.28 + 1.15 * lum))
                outR = outR * (1.0 - weight) + tgtR * weight
                outG = outG * (1.0 - weight) + tgtG * weight
                outB = outB * (1.0 - weight) + tgtB * weight
            }

            for rng in parsedRanges {
                let dr = r - rng.sr
                let dg = g - rng.sg
                let db = b - rng.sb
                let dist = sqrt(dr * dr + dg * dg + db * db) / 1.7320508
                if dist < rng.tol {
                    let falloff = (1.0 - dist / rng.tol) * rng.str
                    let tgtR = min(1.0, rng.tr * (0.28 + 1.15 * lum))
                    let tgtG = min(1.0, rng.tg * (0.28 + 1.15 * lum))
                    let tgtB = min(1.0, rng.tb * (0.28 + 1.15 * lum))
                    outR = outR * (1.0 - falloff) + tgtR * falloff
                    outG = outG * (1.0 - falloff) + tgtG * falloff
                    outB = outB * (1.0 - falloff) + tgtB * falloff
                }
            }

            buf[idx] = UInt8(min(255, max(0, Int(outR * af * 255.0))))
            buf[idx + 1] = UInt8(min(255, max(0, Int(outG * af * 255.0))))
            buf[idx + 2] = UInt8(min(255, max(0, Int(outB * af * 255.0))))
        }

        guard let outCG = ctx.makeImage() else { return image }
        return UIImage(cgImage: outCG, scale: image.scale, orientation: image.imageOrientation)
    }

    private static func hexToRGB(_ hex: String) -> (Float, Float, Float) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        var val: UInt64 = 0
        guard Scanner(string: cleaned).scanHexInt64(&val), cleaned.count == 6 else {
            return (0.02, 0.71, 0.83)
        }
        let r = Float((val >> 16) & 0xFF) / 255.0
        let g = Float((val >> 8) & 0xFF) / 255.0
        let b = Float(val & 0xFF) / 255.0
        return (r, g, b)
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
